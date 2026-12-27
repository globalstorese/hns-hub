// KAYTOS bot tuning: games of five against five in the copy, other numbers every time, the better ones stay. Seekers and
// hiders take turns; each side is measured against several versions of the other, so that it does not learn one opponent only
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
#define POOL 6
#define DIRS 12
#define EACH 8
static int NT = 2; static double Hours = 1e9; static volatile int Stop; static double T0;
static double now_(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static Parm Mean[2], Pool[2][POOL]; static int NPo[2] = { 1, 1 }, Gen; static double Games;
static const signed char SIDE[NPV] = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 2, 2 };   // whose number it is
typedef struct { const Parm *c, *t; uint64_t seed; Res r; } Job; static Job *J; static int JN, JI; static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER; static pthread_cond_t go = PTHREAD_COND_INITIALIZER, fin = PTHREAD_COND_INITIALIZER; static int Left;
static void *work(void *q) { (void)q; for (;;) { pthread_mutex_lock(&mu); while (JI >= JN) pthread_cond_wait(&go, &mu); int i = JI++; pthread_mutex_unlock(&mu); J[i].r = game(J[i].c, J[i].t, J[i].seed, 32); pthread_mutex_lock(&mu); if (--Left == 0) pthread_cond_signal(&fin); pthread_mutex_unlock(&mu); } return 0; }
static void run(int n) { pthread_mutex_lock(&mu); JN = Left = n; JI = 0; pthread_cond_broadcast(&go); while (Left) pthread_cond_wait(&fin, &mu); JN = JI = 0; pthread_mutex_unlock(&mu); Games += n; FILE *f = fopen("stop.txt", "r"); if (f) { fclose(f); Stop = 1; } if (now_() - T0 > Hours * 3600) Stop = 1; }
static void say(const char *s) { puts(s); fflush(stdout); FILE *f = fopen("tuning.txt", "a"); if (f) { fprintf(f, "%s\n", s); fclose(f); } }
static void save(void) { parm_save(&Mean[0], "best_ct.par"); parm_save(&Mean[1], "best_t.par"); FILE *f = fopen("tune.tmp", "wb"); if (!f) return; int h[4] = { 0x4B545533, NPV, Gen, POOL }; fwrite(h, 4, 4, f); fwrite(Mean, sizeof Mean, 1, f); fwrite(Pool, sizeof Pool, 1, f); fwrite(NPo, sizeof NPo, 1, f); fwrite(&Games, 8, 1, f); fclose(f); remove("tune.state"); rename("tune.tmp", "tune.state"); }
static int load(void) { FILE *f = fopen("tune.state", "rb"); int h[4]; if (!f) return 0; int ok = fread(h, 4, 4, f) == 4 && h[0] == 0x4B545533 && h[1] == NPV && h[3] == POOL && fread(Mean, sizeof Mean, 1, f) && fread(Pool, sizeof Pool, 1, f) && fread(NPo, sizeof NPo, 1, f) && fread(&Games, 8, 1, f); fclose(f); if (ok) Gen = h[2]; return ok; }
static float gauss(Rng *r) { return sqrtf(-2 * logf(rnd(r) + 1e-7f)) * cosf(2 * PI * rnd(r)); }
static double mean(int a, int n, double *se) { double s = 0, q = 0; for (int i = a; i < a + n; i++) { s += J[i].r.secs; q += J[i].r.secs * J[i].r.secs; } s /= n; if (se) *se = sqrt((q / n - s * s) / n); return s; }
int main(int ac, char **av) {
#ifdef _WIN32
	char p[MAX_PATH]; GetModuleFileNameA(0, p, MAX_PATH); *strrchr(p, '\\') = 0; SetCurrentDirectoryA(p); SYSTEM_INFO si; GetSystemInfo(&si); NT = si.dwNumberOfProcessors > 3 ? si.dwNumberOfProcessors - 2 : 1; SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS); SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED); SetConsoleTitleA("KAYTOS bots learning"); CreateMutexA(0, 0, "KAYTOS_learning"); if (GetLastError() == ERROR_ALREADY_EXISTS) return 0;
#endif
	if (ac > 1) Hours = atof(av[1]); if (ac > 2) NT = atoi(av[2]); int dirs = ac > 3 ? atoi(av[3]) : DIRS, each = ac > 4 ? atoi(av[4]) : EACH, check = ac > 5 ? atoi(av[5]) : 120;
	remove("stop.txt"); puts("The KAYTOS bots play five against five and keep what works. Closing this window stops it; nothing is lost."); bsp_load(0); if (!nav_load("nav.bin")) { puts("nav.bin is missing"); return 1; } HardT = 1; TPlans = 48; spawns(); printf("%d tricks known\n", tricks_ready("tricks.csgo"));
	Parm def; parm_default(&def); for (int k = 0; k < 2; k++) { Mean[k] = def; Pool[k][0] = def; } int res = load(); char b[600]; snprintf(b, sizeof b, "--- start: %s, %d threads, %.0f games so far", res ? "going on" : "from the hand-made numbers", NT, Games); say(b);
	J = calloc(8192, sizeof(Job)); T0 = now_(); pthread_t th; for (int i = 0; i < NT; i++) pthread_create(&th, 0, work, 0); Rng r = { (uint64_t)time(0) * 2654435761u + 77 }; static Parm V[2 * DIRS + 2]; static float N[DIRS + 1][NPV];
	while (!Stop) {
		int s = Gen & 1; float sig = .22f; for (int d = 0; d < dirs; d++) { for (int k = 0; k < NPV; k++) { N[d][k] = SIDE[k] == s ? gauss(&r) : 0; V[2 * d].v[k] = Mean[s].v[k] * expf(sig * N[d][k]); V[2 * d + 1].v[k] = Mean[s].v[k] * expf(-sig * N[d][k]); } }
		int n = 0; uint64_t sd = r.s; rnd(&r); for (int d = 0; d < dirs * 2; d++) for (int e = 0; e < each; e++) { int o = 1 - s, w = e % 3 == 0 && NPo[o] ? (int)((e / 3) % NPo[o]) : -1; const Parm *op = w < 0 ? &Mean[o] : &Pool[o][w]; J[n].c = s ? op : &V[d]; J[n].t = s ? &V[d] : op; J[n++].seed = sd + e * 7919 + 1; }
		run(n); if (Stop) break; double g[NPV] = { 0 }, sum = 0, sq = 0; double df[DIRS]; for (int d = 0; d < dirs; d++) { df[d] = mean(2 * d * each, each, 0) - mean((2 * d + 1) * each, each, 0); if (!s) df[d] = -df[d]; sum += fabs(df[d]); sq += df[d] * df[d]; } double sdv = sqrt(sq / dirs) + 1e-6;
		for (int k = 0; k < NPV; k++) { for (int d = 0; d < dirs; d++) g[k] += N[d][k] * df[d] / sdv / dirs; float st = cl(.10f * (float)g[k], -.12f, .12f); if (SIDE[k] == s) { float v = Mean[s].v[k] * expf(st), lo = PD[k] / 12, hi = PD[k] * 12; if (k == 3) lo = 120, hi = 700; if (k == 20) hi = .9f; if (k == 9) hi = 1; Mean[s].v[k] = cl(v, lo, hi); } }
		Gen++; if (Gen % 10 == 0) { int m = 0; for (int q = 0; q < 3; q++) for (int e = 0; e < check; e++) { J[m].c = q == 1 ? &Mean[0] : &def; J[m].t = q == 2 ? &Mean[1] : &def; J[m++].seed = 5000000 + e; } run(m); if (Stop) break; double a, c, d2, sa, sc, sd2; a = mean(0, check, &sa); c = mean(check, check, &sc); d2 = mean(2 * check, check, &sd2);
			snprintf(b, sizeof b, "%6.1f min | round %d, %.0f games | seconds to catch five: old CT-old T %.1f (+-%.1f) | learned CT-old T %.1f (+-%.1f) | old CT-learned T %.1f (+-%.1f)", (now_() - T0) / 60, Gen, Games, a, sa, c, sc, d2, sd2); say(b); for (int k = 0; k < 2; k++) { int w = NPo[k] < POOL ? NPo[k]++ : 1 + (Gen / 10) % (POOL - 1); Pool[k][w] = Mean[k]; } save(); }
		else if (Gen % 4 == 0) save(); }
	save(); say("--- stopped"); return 0; }
