#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif
#include "env.h"
#include "plan.h"
#include "trick.h"
#include "prac.h"
#include <pthread.h>
#include <time.h>
// prac rounds tries plans ahead threads
static int NT = 2, TR = 12, N = 64, H = 30; static Run (*Rb)[8]; static int *ok, *tot; static float *tsum, *fr; static int nx, Rn; static uint64_t Sd; static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER; static float *Cur; static Trick *Nw;
static float test(const Trick *t, int n, uint64_t sd, float *secs) { int k = 0; float s = 0; Run o; for (int i = 0; i < n; i++) if (tkrun(t, sd + i * 31, N / 2, H, 1, &o, 0)) { k++; s += o.secs; } *secs = k ? s / k : 99; return (float)k / n; }
static void trim(Trick *t, const Run *o, const Trick *old) { *t = *old; t->n = o->n; memcpy(t->t, o->t, sizeof o->t); memcpy(t->p, o->p, sizeof o->p); memcpy(t->st, o->st, sizeof o->st); }
static void *w(void *q) { (void)q; Trick *c = malloc(sizeof(Trick)); Run *o = malloc(sizeof(Run)); for (;;) { pthread_mutex_lock(&mu); int i = nx++; pthread_mutex_unlock(&mu); if (i >= TkN) break; Trick *t = Tk + i; Rng r = { Sd + i * 77777 + 1 }; for (int k = 0; k < 5; k++) rnd(&r); float sec, base = Rn == 0 ? (t->ok = test(t, TR, Sd + i, &sec), t->secs = sec, t->ok) : t->ok; if (base >= .97f && rnd(&r) < .7f) continue;
	for (int a = 0; a < 3; a++) { if (!tkrun(t, r.s + a * 991, base < .1f ? N * 3 : N, base < .1f ? H + 8 : H, .5f, o, 0)) continue; trim(c, o, t); c->p[0] = t->p[0]; float s2, k2 = test(c, TR, Sd + 5555 + i + a * 100, &s2); if (k2 * 1.0f - s2 * .03f > t->ok - t->secs * .03f + .02f) { float s3, k3 = test(c, TR * 2, Sd + 99999 + i + a, &s3); if (k3 - s3 * .03f > t->ok - t->secs * .03f + .01f) { c->ok = k3; c->secs = s3; *t = *c; } } } } free(c); free(o); return 0; }
static void save(const char *p) { FILE *f = fopen("tk.tmp", "wb"); if (!f) return; int h[2] = { 0x324B5254, TkN }; fwrite(h, 4, 2, f); fwrite(Tk, sizeof(Trick), TkN, f); fclose(f); remove(p); rename("tk.tmp", p); }
int main(int c, char **v) { int R = 1000000;
#ifdef _WIN32
	char p[MAX_PATH]; GetModuleFileNameA(0, p, MAX_PATH); *strrchr(p, '\\') = 0; SetCurrentDirectoryA(p); SYSTEM_INFO si; GetSystemInfo(&si); NT = si.dwNumberOfProcessors > 3 ? si.dwNumberOfProcessors - 2 : 1; SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS); SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED); SetConsoleTitleA("KAYTOS bots practise tricks"); TR = 20; N = 96; R = 14;
#endif
	remove("stop.txt"); if (c > 1) R = atoi(v[1]); if (c > 2) TR = atoi(v[2]); if (c > 3) N = atoi(v[3]); if (c > 4) H = atoi(v[4]); bsp_load(0); if (!nav_load("nav.bin")) return 1; if (!tricks_load("tricks.bin")) return puts("tricks.bin is missing"); 
	for (Rn = 0; Rn < R; Rn++) { Sd = 1 + Rn * 1000003ull; nx = 0; pthread_t t[64]; for (int i = 0; i < NT; i++) pthread_create(t + i, 0, w, 0); for (int i = 0; i < NT; i++) pthread_join(t[i], 0); int a = 0, b = 0, d = 0; for (int i = 0; i < TkN; i++) { a += Tk[i].ok >= .9f; b += Tk[i].ok >= .5f; d += Tk[i].ok > 0; } char s[200]; snprintf(s, sizeof s, "round %d: %d tricks almost always, %d at least half the time, %d sometimes, of %d", Rn + 1, a, b, d, TkN); puts(s); fflush(stdout); FILE *f = fopen("practice.txt", "a"); if (f) { fprintf(f, "%s\n", s); fclose(f); } save("tricks.csgo"); f = fopen("stop.txt", "r"); if (f) { fclose(f); break; } }
	FILE *f = fopen("practice.txt", "a"); for (int i = 0; i < TkN && f; i++) fprintf(f, "%d t%d %.0f%% %.2fs\n", Tk[i].id, Tk[i].tier, Tk[i].ok * 100, Tk[i].secs); if (f) fclose(f); return 0; }
