// compares settings of the seekers over many games on the PC: compare.txt has one line per setting (number value ...), results in compared.txt
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif
#define TUNE
#include "env.h"
#include "plan.h"
#include "trick.h"
#include "game.h"
#include <pthread.h>
#include <time.h>
static int NT = 2, G = 300, nx, LN; static Parm Cs[64], D0; static char Ls[64][200]; static float *R_; static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static void *w(void *q) { (void)q; for (;;) { pthread_mutex_lock(&mu); int i = nx++; pthread_mutex_unlock(&mu); if (i >= G * LN) return 0; int l = i % LN, g = i / LN; R_[g * LN + l] = game(&Cs[l], &D0, 70000 + g, 32).secs; } }
int main(int c, char **v) {
#ifdef _WIN32
	char p[MAX_PATH]; GetModuleFileNameA(0, p, MAX_PATH); *strrchr(p, '\\') = 0; SetCurrentDirectoryA(p); SYSTEM_INFO si; GetSystemInfo(&si); NT = si.dwNumberOfProcessors > 3 ? si.dwNumberOfProcessors - 2 : 1; SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS); SetConsoleTitleA("KAYTOS bots compare tactics");
#endif
	FILE *f = fopen("compare.txt", "r"); if (!f) return puts("compare.txt is missing"); char b[200]; if (fgets(b, 200, f)) sscanf(b, "%d %d %d %d", &G, &HumanT, &TPlans, &HardT); parm_default(&D0); while (fgets(b, 200, f) && LN < 64) { if (b[0] < ' ') continue; b[strcspn(b, "\r\n")] = 0; strcpy(Ls[LN], b); Cs[LN] = D0; char *s = b; int k, n; float x; while (sscanf(s, "%d %f%n", &k, &x, &n) == 2) { if (k >= 0 && k < NPV) Cs[LN].v[k] = x; s += n; } LN++; } fclose(f);
	bsp_load(0); if (!nav_load("nav.bin")) return 1; spawns(); tricks_ready("tricks.csgo"); R_ = calloc(G * LN, 4); printf("%d settings, %d games each\n", LN, G); time_t t0 = time(0); pthread_t t[64]; for (int i = 0; i < NT; i++) pthread_create(t + i, 0, w, 0); for (int i = 0; i < NT; i++) pthread_join(t[i], 0);
	f = fopen("compared.txt", "a"); fprintf(f, "--- %d games each, hiders %s, plans %d, hard %d, %.0f s\n", G, HumanT ? "who only see and hear" : "who know everything", TPlans, HardT, difftime(time(0), t0)); for (int l = 0; l < LN; l++) { double s = 0, d = 0, d2 = 0; for (int g = 0; g < G; g++) { float x = R_[g * LN + l], y = x - R_[g * LN]; s += x; d += y; d2 += y * y; } d /= G; fprintf(f, "%-40s %.2f s | against the first %+.2f +- %.2f\n", Ls[l], s / G, d, sqrt((d2 / G - d * d) / G)); } fclose(f); return 0; }
