// KAYTOS bot training: seekers and hiders learn to move and to play against each other (PPO, plain C, no GPU)
// train [hours] ; stop: a file called stop.txt ; goes on from brain.ckpt when that is there
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif
#include "env.h"
#include "teach.h"
#include <pthread.h>
#include <time.h>
#define HID 128
#define TT 128                  // decisions per round of learning
#define ENVS 8
#define L1 (HID * (NOBS + 1))
#define L2 (HID * (HID + 1))
#define PSZ (L1 + L2 + NACT * (HID + 1))
#define VSZ (L1 + L2 + 1 * (HID + 1))
#define NPAR (PSZ + VSZ)
#define GAMMA .995f
#define LAM .95f
static const int HEAD[4] = { 9, 7, 2, 3 };
static float *Par[2], *Mo[2], *Ve[2]; static long AdamT[2];
static int NT = 2, Phase = 2; static double Steps, Labels; static float LR = 3e-4f, Ent = .01f;
static inline float dotp(const float *a, const float *b, int n) { float s = 0; for (int i = 0; i < n; i++) s += a[i] * b[i]; return s; }
static inline void axpy(float *a, const float *b, float k, int n) { for (int i = 0; i < n; i++) a[i] += b[i] * k; }
static inline float act_(float x) { return x > 0 ? x : .05f * x; }
static void fwd(const float *w, const float *x, float *h1, float *h2, float *o, int no) {
	for (int i = 0; i < HID; i++) h1[i] = act_(dotp(w + i * (NOBS + 1), x, NOBS) + w[i * (NOBS + 1) + NOBS]); w += L1;
	for (int i = 0; i < HID; i++) h2[i] = act_(dotp(w + i * (HID + 1), h1, HID) + w[i * (HID + 1) + HID]); w += L2;
	for (int i = 0; i < no; i++) o[i] = dotp(w + i * (HID + 1), h2, HID) + w[i * (HID + 1) + HID]; }
static void bwd(const float *w, float *g, const float *x, const float *h1, const float *h2, const float *d, int no) {
	float d2[HID] = { 0 }, d1[HID] = { 0 }; const float *w3 = w + L1 + L2, *w2 = w + L1; float *g3 = g + L1 + L2, *g2 = g + L1;
	for (int i = 0; i < no; i++) if (d[i] != 0) { axpy(g3 + i * (HID + 1), h2, d[i], HID); g3[i * (HID + 1) + HID] += d[i]; axpy(d2, w3 + i * (HID + 1), d[i], HID); }
	for (int i = 0; i < HID; i++) { d2[i] *= h2[i] > 0 ? 1 : .05f; axpy(g2 + i * (HID + 1), h1, d2[i], HID); g2[i * (HID + 1) + HID] += d2[i]; axpy(d1, w2 + i * (HID + 1), d2[i], HID); }
	for (int i = 0; i < HID; i++) { d1[i] *= h1[i] > 0 ? 1 : .05f; axpy(g + i * (NOBS + 1), x, d1[i], NOBS); g[i * (NOBS + 1) + NOBS] += d1[i]; } }
static float logp(const float *lo, const int *a, float *pr, float *ent) { float lp = 0, en = 0; int o = 0; for (int h = 0; h < 4; h++) { float m = -1e9; for (int i = 0; i < HEAD[h]; i++) if (lo[o + i] > m) m = lo[o + i]; float s = 0; for (int i = 0; i < HEAD[h]; i++) { pr[o + i] = expf(lo[o + i] - m); s += pr[o + i]; } float e = 0; for (int i = 0; i < HEAD[h]; i++) { pr[o + i] /= s; e -= pr[o + i] * logf(pr[o + i] + 1e-9f); } lp += logf(pr[o + a[h]] + 1e-9f); en += e; o += HEAD[h]; } *ent = en; return lp; }
static void pick(const float *lo, int *a, Rng *r, float *lp) { float pr[NACT], e; int o = 0; int z[4] = { 0 }; logp(lo, z, pr, &e); float l = 0; for (int h = 0; h < 4; h++) { float u = rnd(r), c = 0; int k = HEAD[h] - 1; for (int i = 0; i < HEAD[h]; i++) { c += pr[o + i]; if (u < c) { k = i; break; } } a[h] = k; l += logf(pr[o + k] + 1e-9f); o += HEAD[h]; } *lp = l; }
#define AMAX (ENVS * MAXA)
#define RB 90000
typedef struct { float *so; signed char (*sa)[4]; float *sv; char *sr; int sn_, sp_; Mem mem[ENVS][MAXA]; char own[ENVS][MAXA]; double hit, tot; float *to; int *ta; } Sch;
typedef struct { Sch s; Rng r; Env e[ENVS]; int na; int ae[AMAX], ai[AMAX], ro[AMAX]; float *ob; int (*ac)[4]; float *lp, *va, *rw, *ad, *re; char *dn; int *ix[2]; int cnt[2]; float *gr[2]; Stat st, sn; double loss; int id; } Th;
static Th *T; static pthread_mutex_t mx = PTHREAD_MUTEX_INITIALIZER; static pthread_cond_t cv = PTHREAD_COND_INITIALIZER; static int bc, bg;
static void barrier(void) { pthread_mutex_lock(&mx); int g = bg; if (++bc == NT) { bc = 0; bg++; pthread_cond_broadcast(&cv); } else while (g == bg) pthread_cond_wait(&cv, &mx); pthread_mutex_unlock(&mx); }
static volatile int Stop; static double T0; static double now_(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec * 1e-9; }
static double Agree; static float AdM[2], AdS[2]; static double Hours = 1, SchoolN = 3e7; static Stat Al, An; static double LastS, LastT; static long It; static double SelfFrom = -1;
static void setup(Th *t) {
	static const signed char MIX[8][2] = { { 5, 5 }, { 1, 1 }, { 2, 1 }, { 5, 5 }, { 3, 2 }, { 3, 1 }, { 4, 4 }, { 4, 4 } };
	t->na = 0; for (int k = 0; k < ENVS; k++) { int nav = Phase == 0 || k >= 6; memset(t->s.mem, 0, sizeof t->s.mem); env_reset(&t->e[k], Phase ? MIX[k][0] : 4, Phase ? MIX[k][1] : 4, nav, &t->r); for (int i = 0; i < t->e[k].n; i++) { t->ae[t->na] = k; t->ai[t->na] = i; t->ro[t->na++] = i >= t->e[k].nc; } } }
static void save(const char *p) { FILE *f = fopen("brain.tmp", "wb"); if (!f) return; int h[4] = { 0x4B4E5332, NOBS, HID, Phase }; fwrite(h, 4, 4, f); fwrite(&Steps, 8, 1, f); double sf = Phase == 2 ? Labels : SelfFrom; fwrite(&sf, 8, 1, f); for (int k = 0; k < 2; k++) { fwrite(Par[k], 4, NPAR, f); fwrite(Mo[k], 4, NPAR, f); fwrite(Ve[k], 4, NPAR, f); fwrite(&AdamT[k], sizeof(int), 1, f); } fclose(f); remove(p); rename("brain.tmp", p); }
static int load(const char *p) { FILE *f = fopen(p, "rb"); int h[4]; if (!f) return 0; if (fread(h, 4, 4, f) != 4 || h[0] != 0x4B4E5332 || h[1] != NOBS || h[2] != HID) { fclose(f); return 0; } Phase = h[3]; int ok = fread(&Steps, 8, 1, f) == 1 && fread(&SelfFrom, 8, 1, f) == 1; for (int k = 0; k < 2 && ok; k++) { int t = 0; ok = fread(Par[k], 4, NPAR, f) == NPAR && fread(Mo[k], 4, NPAR, f) == NPAR && fread(Ve[k], 4, NPAR, f) == NPAR && fread(&t, 4, 1, f) == 1; AdamT[k] = t; } fclose(f); if (Phase == 2) { Labels = SelfFrom; SelfFrom = -1; } return ok; }
static void addst(Stat *a, const Stat *b) { double *x = (double *)a; const double *y = (const double *)b; for (size_t i = 0; i < sizeof(Stat) / 8; i++) x[i] += y[i]; }
static void report(void) {
	double n = now_(), s = Steps - LastS; char b[512]; double na = An.steps + 1, mi = na / 32 / 60;
	int p = snprintf(b, sizeof b, "%6.1f min | %7.1fM steps %5.0fk/s | go: %.1f places/min, %.1f s each, speed %.0f, bumps/min %.1f", (n - T0) / 60, Steps / 1e6, s / (n - LastT) / 1000, An.reach / mi, An.reach ? An.reachT / An.reach : 0, An.speed / na, An.bump / mi);
	if (Al.steps > 0) { double q = Al.steps + 1, m2 = q / 32 / 60; snprintf(b + p, sizeof b - p, " | chase: hider lives %.1f s, caught %.0f, with help %.0f%%, speed %.0f, bumps/min %.1f", Al.lifes ? Al.lifeSum / Al.lifes : 0, Al.catches, Al.catches ? 100 * Al.caughtBy2 / Al.catches : 0, Al.speed / q, Al.bump / m2); }
	if (Phase == 2) { p = strlen(b); snprintf(b + p, sizeof b - p, " | school: %.1fM lessons, same choice %.0f%%", Labels / 1e6, Agree * 100); }
	puts(b); fflush(stdout); FILE *f = fopen("training.txt", "a"); if (f) { fprintf(f, "%s\n", b); fclose(f); }
	if (Phase == 2 && Labels > SchoolN) { Phase = 1; SelfFrom = Steps; for (int k = 0; k < 2; k++) { memset(Mo[k], 0, NPAR * 4); memset(Ve[k], 0, NPAR * 4); AdamT[k] = 0; } save("school.ckpt"); if ((f = fopen("training.txt", "a"))) { fprintf(f, "--- school is over: now they learn by playing against each other\n"); fclose(f); } }
	memset(&Al, 0, sizeof Al); memset(&An, 0, sizeof An); LastS = Steps; LastT = n; }
static void adam(int k, float *g, long cnt) {
	float *p = Par[k], *m = Mo[k], *v = Ve[k]; double nr = 0; for (int i = 0; i < NPAR; i++) { g[i] /= cnt; nr += g[i] * g[i]; } float sc = nr > .25 ? .5f / sqrtf(nr) : 1; AdamT[k]++; double t = AdamT[k] < 200000 ? AdamT[k] : 200000; float b1 = 1 - pow(.9, t), b2 = 1 - pow(.999, t), lr = LR * sqrtf(b2) / b1;
	for (int i = 0; i < NPAR; i++) { float q = g[i] * sc; m[i] = .9f * m[i] + .1f * q; v[i] = .999f * v[i] + .001f * q * q; p[i] -= lr * m[i] / (sqrtf(v[i]) + 1e-5f); g[i] = 0; } }

// school: the planner shows the way, the nets copy it (their own runs get corrected too)
static float TeachP = .8f;
static void school(Th *t) {
	Sch *S = &t->s; int A = t->na; float h1[HID], h2[HID], lo[NACT], *o = t->ob; int H = 32; if (!S->so) { S->so = malloc((size_t)RB * NOBS * 4); S->sa = malloc(RB * 4); S->sv = malloc(RB * 4); S->sr = malloc(RB); }
	memset(&t->st, 0, sizeof(Stat)); memset(&t->sn, 0, sizeof(Stat)); S->hit = S->tot = 0; int base = S->sp_; Stat junk;
	for (int s = 0; s < H; s++) { int ac[ENVS][MAXA][4]; float rw[ENVS][MAXA]; char dn[ENVS][MAXA];
		for (int k = 0; k < A; k++) { int e = t->ae[k], i = t->ai[k]; Env *E = &t->e[e]; Ag *a = &E->a[i]; int j = (base + s * A + k) % RB; float *x = S->so + (size_t)j * NOBS; observe(E, i, x); int ct = !E->nav && i < E->nc, g = ct ? E->a[a->tgt].z : a->tgt, lb[4]; teach(a, g, ct ? E->a[a->tgt].m.p : ZP[g], ct ? &E->a[a->tgt].m : 0, &S->mem[e][i], &t->r, lb, 28);
			for (int h = 0; h < 4; h++) S->sa[j][h] = lb[h]; S->sr[j] = t->ro[k]; if (rnd(&t->r) < 1 / 48.f || s == 0) S->own[e][i] = e == 0 || e == 7 || rnd(&t->r) > TeachP;
			const float *w = Par[t->ro[k]]; fwd(w, x, h1, h2, lo, NACT); float lp; int pk[4]; int q = 0; for (int h = 0; h < 4; h++) { int b = 0; for (int z = 1; z < HEAD[h]; z++) if (lo[q + z] > lo[q + b]) b = z; S->hit += b == lb[h]; q += HEAD[h]; } S->tot += 4; for (int z = 0; z < NACT; z++) lo[z] *= 2; pick(lo, pk, &t->r, &lp); memcpy(ac[e][i], S->own[e][i] ? pk : lb, 16); fwd(w + PSZ, x, h1, h2, lo, 1); t->va[s * A + k] = lo[0]; }
		for (int e = 0; e < ENVS; e++) env_step(&t->e[e], (const int (*)[4])ac[e], rw[e], dn[e], &t->r, e == 0 ? &t->st : e == 7 ? &t->sn : (memset(&junk, 0, sizeof junk), &junk));
		for (int k = 0; k < A; k++) { int j = s * A + k; t->rw[j] = rw[t->ae[k]][t->ai[k]]; t->dn[j] = dn[t->ae[k]][t->ai[k]] != 0; if (t->dn[j]) S->mem[t->ae[k]][t->ai[k]].has = 0; } }
	for (int k = 0; k < A; k++) { observe(&t->e[t->ae[k]], t->ai[k], o); float nv; fwd(Par[t->ro[k]] + PSZ, o, h1, h2, &nv, 1); float g = 0; for (int s = H - 1; s >= 0; s--) { int j = s * A + k; float nd = !t->dn[j], d = t->rw[j] + GAMMA * nv * nd - t->va[j]; g = d + GAMMA * LAM * nd * g; S->sv[(base + j) % RB] = g + t->va[j]; nv = t->va[j]; } }
	S->sp_ = (base + H * A) % RB; S->sn_ += H * A; if (S->sn_ > RB) S->sn_ = RB; barrier();
	int per = 4096 / NT; for (int u = 0; u < 90; u++) { static __thread long cn[2]; cn[0] = cn[1] = 0;
		for (int z = 0; z < per; z++) { int j = (int)(rnd(&t->r) * S->sn_); if (j >= S->sn_) j = 0; int k = S->sr[j]; const float *x = S->so + (size_t)j * NOBS, *w = Par[k]; float *g = t->gr[k], pr[NACT], en; int a[4] = { S->sa[j][0], S->sa[j][1], S->sa[j][2], S->sa[j][3] }; fwd(w, x, h1, h2, lo, NACT); logp(lo, a, pr, &en); float d[NACT]; int q = 0; for (int h = 0; h < 4; h++) { for (int i = 0; i < HEAD[h]; i++) d[q + i] = pr[q + i] - (i == a[h]); q += HEAD[h]; } bwd(w, g, x, h1, h2, d, NACT); float v; fwd(w + PSZ, x, h1, h2, &v, 1); float dv = cl(v - S->sv[j], -5, 5) * .3f; bwd(w + PSZ, g + PSZ, x, h1, h2, &dv, 1); cn[k]++; }
		t->cnt[0] = cn[0]; t->cnt[1] = cn[1]; barrier();
		for (int k = 0; k < 2; k++) { int a = (long)NPAR * t->id / NT, b = (long)NPAR * (t->id + 1) / NT; for (int i = 1; i < NT; i++) { axpy(T[0].gr[k] + a, T[i].gr[k] + a, 1, b - a); memset(T[i].gr[k] + a, 0, (b - a) * 4); } } barrier();
		if (t->id < 2) for (int k = t->id; k < 2; k += NT > 1 ? 2 : 1) { long c = 0; for (int i = 0; i < NT; i++) c += T[i].cnt[k]; adam(k, T[0].gr[k], c > 0 ? c : 1); } barrier(); }
	if (t->id == 0) { double h = 0, n = 0; for (int i = 0; i < NT; i++) { h += T[i].s.hit; n += T[i].s.tot; Labels += (double)H * T[i].na; } Agree = Agree * .8 + .2 * h / n; TeachP = cl(.8f - (float)(Labels / 6e6) * .6f, .2f, .8f); LR = Labels < 1e7 ? 7e-4f : 3e-4f; }
}
static void *work(void *q) {
	Th *t = q; float h1[HID], h2[HID], lo[NACT]; int ph = -1; float *o1 = malloc(AMAX * NOBS * 4);
	while (!Stop) {
		if (ph != Phase) { ph = Phase; setup(t); }
		if (Phase == 2) { school(t); goto tail; }
		memset(&t->st, 0, sizeof(Stat)); memset(&t->sn, 0, sizeof(Stat)); int A = t->na;
		for (int k = 0; k < A; k++) observe(&t->e[t->ae[k]], t->ai[k], o1 + k * NOBS);
		for (int s = 0; s < TT; s++) {
			int ac[ENVS][MAXA][4]; float rw[ENVS][MAXA]; char dn[ENVS][MAXA];
			for (int k = 0; k < A; k++) { int j = s * A + k; memcpy(t->ob + (size_t)j * NOBS, o1 + k * NOBS, NOBS * 4); const float *w = Par[t->ro[k]]; fwd(w, o1 + k * NOBS, h1, h2, lo, NACT); pick(lo, t->ac[j], &t->r, &t->lp[j]); fwd(w + PSZ, o1 + k * NOBS, h1, h2, lo, 1); t->va[j] = lo[0]; memcpy(ac[t->ae[k]][t->ai[k]], t->ac[j], 16); }
			for (int e = 0; e < ENVS; e++) env_step(&t->e[e], (const int (*)[4])ac[e], rw[e], dn[e], &t->r, t->e[e].nav ? &t->sn : &t->st);
			for (int k = 0; k < A; k++) { int j = s * A + k; t->rw[j] = rw[t->ae[k]][t->ai[k]]; t->dn[j] = dn[t->ae[k]][t->ai[k]] != 0; observe(&t->e[t->ae[k]], t->ai[k], o1 + k * NOBS); }
		}
		t->cnt[0] = t->cnt[1] = 0;
		for (int k = 0; k < A; k++) { float nv; fwd(Par[t->ro[k]] + PSZ, o1 + k * NOBS, h1, h2, &nv, 1); float g = 0; for (int s = TT - 1; s >= 0; s--) { int j = s * A + k; float nd = !t->dn[j], d = t->rw[j] + GAMMA * nv * nd - t->va[j]; g = d + GAMMA * LAM * nd * g; t->ad[j] = g; t->re[j] = g + t->va[j]; nv = t->va[j]; t->ix[t->ro[k]][t->cnt[t->ro[k]]++] = j; } }
		barrier();
		if (t->id == 0) for (int k = 0; k < 2; k++) { double s = 0, s2 = 0; long n = 0; for (int i = 0; i < NT; i++) for (int z = 0; z < T[i].cnt[k]; z++) { double a = T[i].ad[T[i].ix[k][z]]; s += a; s2 += a * a; n++; } AdM[k] = s / n; AdS[k] = sqrt(s2 / n - AdM[k] * AdM[k]) + 1e-6; }
		barrier();
		const int MB = NT * 3 < 6 ? 6 : NT * 3;
		for (int ep = 0; ep < 3; ep++) {
			for (int k = 0; k < 2; k++) for (int i = t->cnt[k] - 1; i > 0; i--) { int j = (int)(rnd(&t->r) * (i + 1)); int x = t->ix[k][i]; t->ix[k][i] = t->ix[k][j]; t->ix[k][j] = x; }
			for (int mb = 0; mb < MB; mb++) {
				for (int k = 0; k < 2; k++) { const float *w = Par[k]; float *g = t->gr[k]; for (int z = t->cnt[k] * mb / MB; z < t->cnt[k] * (mb + 1) / MB; z++) {
					int j = t->ix[k][z]; const float *x = t->ob + (size_t)j * NOBS; fwd(w, x, h1, h2, lo, NACT); float pr[NACT], en, l = logp(lo, t->ac[j], pr, &en), ra = expf(cl(l - t->lp[j], -8, 8)), a = cl((t->ad[j] - AdM[k]) / AdS[k], -5, 5); float dl = -a * ra; if ((a > 0 && ra > 1.2f) || (a < 0 && ra < .8f)) dl = 0;
					float d[NACT]; int o = 0; for (int h = 0; h < 4; h++) { float e = 0; for (int i = 0; i < HEAD[h]; i++) e -= pr[o + i] * logf(pr[o + i] + 1e-9f); for (int i = 0; i < HEAD[h]; i++) d[o + i] = dl * ((i == t->ac[j][h]) - pr[o + i]) + Ent * pr[o + i] * (logf(pr[o + i] + 1e-9f) + e); o += HEAD[h]; } bwd(w, g, x, h1, h2, d, NACT);
					float v; fwd(w + PSZ, x, h1, h2, &v, 1); float dv = cl(v - t->re[j], -5, 5) * .5f; bwd(w + PSZ, g + PSZ, x, h1, h2, &dv, 1); } }
				barrier();
				// everybody adds up a part of the sum
				for (int k = 0; k < 2; k++) { int a = (long)NPAR * t->id / NT, b = (long)NPAR * (t->id + 1) / NT; for (int i = 1; i < NT; i++) { axpy(T[0].gr[k] + a, T[i].gr[k] + a, 1, b - a); memset(T[i].gr[k] + a, 0, (b - a) * 4); } }
				barrier();
				if (t->id < 2 && t->id < NT) for (int k = t->id; k < 2; k += NT > 1 ? 2 : 1) { long c = 0; for (int i = 0; i < NT; i++) c += T[i].cnt[k] * (mb + 1) / MB - T[i].cnt[k] * mb / MB; adam(k, T[0].gr[k], c > 0 ? c : 1); }
				barrier();
			}
		}
		tail:
		if (t->id == 0) { for (int i = 0; i < NT; i++) { Steps += (double)(Phase == 2 ? 32 : TT) * T[i].na; addst(&Al, &T[i].st); addst(&An, &T[i].sn); } It++;
			double el = now_() - T0; Ent = .0015f; if (Phase != 2) LR = 1.5e-4f; if (SelfFrom >= 0) Shape = cl(1 - (float)((Steps - SelfFrom) / 2e9) * .6f, .4f, 1);
			if (now_() - LastT > 60) report(); static double ls; if (el - ls > 300) { ls = el; save("brain.ckpt"); } static double lk; if (Steps - lk > 1e9) { lk = Steps; char n[64]; snprintf(n, sizeof n, "brain_%.0fM.ckpt", Steps / 1e6); save(n); }
			FILE *f = fopen("stop.txt", "r"); if (f) { fclose(f); Stop = 1; } if (el > Hours * 3600) Stop = 1; }
		barrier();
	}
	return 0;
}
int main(int ac, char **av) {
#ifdef _WIN32
	char p[MAX_PATH]; GetModuleFileNameA(0, p, MAX_PATH); *strrchr(p, '\\') = 0; SetCurrentDirectoryA(p); SYSTEM_INFO si; GetSystemInfo(&si); NT = si.dwNumberOfProcessors > 2 ? si.dwNumberOfProcessors - 1 : 1; SetPriorityClass(GetCurrentProcess(), BELOW_NORMAL_PRIORITY_CLASS); SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED); SetConsoleTitleA("KAYTOS bot training"); Hours = 20;
	CreateMutexA(0, 0, "KAYTOS_training"); if (GetLastError() == ERROR_ALREADY_EXISTS) return 0;
#endif
	if (ac > 1) Hours = atof(av[1]); if (ac > 2) NT = atoi(av[2]);
	printf("KAYTOS bot training. Leave this window open; closing it stops the training (nothing is lost).\n"); bsp_load(0); if (!nav_load("nav.bin")) { puts("nav.bin is missing"); return 1; }
	Rng r = { 9871236547ull }; for (int k = 0; k < 2; k++) { Par[k] = calloc(NPAR, 4); Mo[k] = calloc(NPAR, 4); Ve[k] = calloc(NPAR, 4); int o = 0; for (int n = 0; n < 2; n++) { int in[3] = { NOBS, HID, HID }, ou[3] = { HID, HID, n ? 1 : NACT }; for (int l = 0; l < 3; l++) for (int i = 0; i < ou[l]; i++) { for (int j = 0; j < in[l]; j++) { float g = sqrtf(-2 * logf(rnd(&r) + 1e-7f)) * cosf(2 * PI * rnd(&r)); Par[k][o++] = g * (l == 2 ? (n ? .1f : .01f) : 1.3f) / sqrtf(in[l]); } o++; } } }
	remove("stop.txt"); int res = load("brain.ckpt"); printf("%s, %d threads\n", res ? "going on from the last time" : "from zero", NT); { FILE *f = fopen("training.txt", "a"); if (f) { fprintf(f, "--- start: %s, %d threads, %.0fM steps so far\n", res ? "going on" : "from zero", NT, Steps / 1e6); fclose(f); } } T = calloc(NT, sizeof(Th)); int M = TT * AMAX; pthread_t *th = malloc(NT * sizeof(pthread_t)); T0 = LastT = now_(); LastS = Steps;
	for (int i = 0; i < NT; i++) { Th *t = T + i; t->id = i; t->r.s = 88172645463325252ull ^ ((uint64_t)(i + 1) * 0x9E3779B97F4A7C15ull) ^ (uint64_t)time(0) * 7919; t->ob = malloc((size_t)M * NOBS * 4); t->ac = malloc((size_t)M * 16); t->lp = malloc(M * 4); t->va = malloc(M * 4); t->rw = malloc(M * 4); t->ad = malloc(M * 4); t->re = malloc(M * 4); t->dn = malloc(M); for (int k = 0; k < 2; k++) { t->ix[k] = malloc(M * 4); t->gr[k] = calloc(NPAR, 4); } }
	for (int i = 0; i < NT; i++) pthread_create(&th[i], 0, work, T + i); for (int i = 0; i < NT; i++) pthread_join(th[i], 0); report(); save("brain.ckpt"); return 0;
}
