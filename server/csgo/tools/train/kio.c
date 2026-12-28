// writing files without the game waiting for the disk (which now and then takes over a second on the host): a queue and a thread
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct Node { struct Node *next; int n; char path[260], head[400]; char d[1]; } Node;
static Node *A, *B; static pthread_t Th; static int On, Stop; static long Q, Lost, Done; static pthread_mutex_t Mx = PTHREAD_MUTEX_INITIALIZER; static pthread_cond_t Cv = PTHREAD_COND_INITIALIZER;
static FILE *op(const char *p) { FILE *f = fopen(p, "ab"); if (!f) { char q[300]; snprintf(q, sizeof q, "csgo/%s", p); f = fopen(q, "ab"); } return f; }
static void *run(void *u) { (void)u; pthread_mutex_lock(&Mx); for (;;) { while (!A && !Stop) pthread_cond_wait(&Cv, &Mx); if (!A) break; Node *x = A; A = x->next; if (!A) B = 0; pthread_mutex_unlock(&Mx);
	FILE *f = op(x->path); int ok = 0; if (f) { fseek(f, 0, SEEK_END); if (x->head[0] && ftell(f) == 0) fputs(x->head, f); ok = (int)fwrite(x->d, 1, x->n, f) == x->n; fclose(f); }
	pthread_mutex_lock(&Mx); Q -= x->n; if (ok) Done += x->n; else Lost += x->n; free(x); } pthread_mutex_unlock(&Mx); return 0; }
static int put(const char *p, const char *head, Node *x) { snprintf(x->path, sizeof x->path, "%s", p); snprintf(x->head, sizeof x->head, "%s", head ? head : ""); x->next = 0; pthread_mutex_lock(&Mx);
	if (!On) { Stop = 0; On = !pthread_create(&Th, 0, run, 0); } if (!On || Q > 32000000) { Lost += x->n; pthread_mutex_unlock(&Mx); free(x); return 0; }
	if (B) B->next = x; else A = x; B = x; Q += x->n; pthread_cond_signal(&Cv); pthread_mutex_unlock(&Mx); return 1; }
int kio_bytes(const char *p, const int *b, int n) { if (n < 1 || n > 1000000) return 0; Node *x = malloc(sizeof(Node) + n); if (!x) return 0; x->n = n; for (int i = 0; i < n; i++) x->d[i] = (char)b[i]; return put(p, 0, x); }
int kio_line(const char *p, const char *head, const char *t) { int n = strlen(t); Node *x = malloc(sizeof(Node) + n + 1); if (!x) return 0; memcpy(x->d, t, n); x->d[n] = '\n'; x->n = n + 1; char h[400]; h[0] = 0; if (head && head[0]) snprintf(h, sizeof h, "%s\n", head); return put(p, h, x); }
void kio_info(long *o) { pthread_mutex_lock(&Mx); o[0] = Q; o[1] = Done; o[2] = Lost; pthread_mutex_unlock(&Mx); }
void kio_stop(void) { if (!On) return; pthread_mutex_lock(&Mx); Stop = 1; pthread_cond_signal(&Cv); pthread_mutex_unlock(&Mx); pthread_join(Th, 0); On = 0; }
#ifdef TEST
int main() { int b[5] = { 65, 66, 200, 10, 0 }; remove("/tmp/kio.t"); kio_bytes("/tmp/kio.t", b, 4); kio_line("/tmp/kio.t", "head", "a line"); for (int i = 0; i < 20000; i++) kio_line("/tmp/kio.t", 0, "x"); kio_stop(); kio_line("/tmp/kio.t", 0, "after stop"); kio_stop(); long o[3]; kio_info(o); printf("%ld %ld %ld\n", o[0], o[1], o[2]); return 0; }
#endif
