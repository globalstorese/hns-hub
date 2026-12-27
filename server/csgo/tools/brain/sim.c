// A small copy of Hide'n'Seek for the bots: only the spots, the ways between them and how long they take. Two sides that
// learn against each other which place is dangerous for whom (r[t][c]: hider in zone t, seeker in zone c), over some
// hundred thousand chases. Writes <map>.brain for kaytos_bot. What came of it on the real server: see server/csgo/README.md.
// gcc -O3 -march=native -ffast-math -pthread sim.c -o sim -lm ; ./sim <map.ktb> moves.txt bad.txt <out.brain> <hours>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <time.h>
#define MAXZ 2600
#define NBZ 14
#define FAR 1e9f
#define GAMMA 0.955f                       // what is worth a second
static int H[7], N, NX, NY, L; static float OX, OY;
static float *Z; static int *Info, (*Nb)[8];
static int *WA, *WB; static float *WC; static int *First, *Next;
static int *Zone, *Mid, ZN; static float *ZX, *ZY, *ZZ;
static float *D; static uint16_t *Hop;            // zone to zone: seconds, and the next zone on the way
static int (*ZB)[NBZ], *ZBn; static float (*ZC)[NBZ];
static float *R;                            // danger
static float Free[40000];
static float airt(float z, float vz, float t) { float q = vz * vz + 1600.f * (z - t); return q < 0 ? 1.f : (vz + sqrtf(q)) / 800.f; }
typedef struct { uint64_t s; } Rng;
static inline float rnd(Rng *r) { r->s ^= r->s << 13; r->s ^= r->s >> 7; r->s ^= r->s << 17; return (r->s >> 40) / 16777216.f; }
static int XI(int n) { return Info[n] & 1023; } static int YI(int n) { return (Info[n] >> 10) & 1023; }
typedef struct { float k; int n; } HE;
static uint16_t *Pre, *Ord; static float Deg[MAXZ];
static void dijkstra(int src, float *d, HE *h) {
	for (int i = 0; i < N; i++) d[i] = FAR;
	int hn = 0; d[src] = 0; h[hn++] = (HE){ 0, src };
	while (hn) {
		HE t = h[0], x = h[--hn]; int i = 0;
		for (;;) { int c = i * 2 + 1; if (c >= hn) break; if (c + 1 < hn && h[c + 1].k < h[c].k) c++; if (h[c].k >= x.k) break; h[i] = h[c]; i = c; } if (hn) h[i] = x;
		if (t.k > d[t.n]) continue;
		#define RELAX(m, c) { float nd = t.k + (c); if (nd < d[m]) { d[m] = nd; int j = hn++; while (j && h[(j - 1) / 2].k > nd) { h[j] = h[(j - 1) / 2]; j = (j - 1) / 2; } h[j] = (HE){ nd, m }; } }
		for (int k = 0; k < 8; k++) { int m = Nb[t.n][k]; if (m < 0) continue; float c = (k & 1 ? 0.0905f : 0.064f) * Free[m]; RELAX(m, c) }
		for (int l = First[t.n]; l >= 0; l = Next[l]) RELAX(WB[l], WC[l])
	}
}
static int byk(const void *a, const void *b) { float x = ((HE *)a)->k, y = ((HE *)b)->k; return x < y ? -1 : x > y; }
static void load(const char *ktb, const char *mv, const char *bad) {
	FILE *f = fopen(ktb, "rb"); float o[2];
	if (!f || fread(H, 4, 7, f) != 7 || fread(o, 4, 2, f) != 2) { puts("no map"); exit(1); }
	NX = H[2]; NY = H[3]; N = H[4]; int fl = H[5]; OX = o[0]; OY = o[1];
	Z = calloc(N, 4); Info = calloc(N, 4); Nb = calloc(N, 32); First = malloc(N * 4); for (int i = 0; i < N; i++) First[i] = -1;
	for (int i = 0; i < N; i++) { int r[11]; if (fread(r, 4, 11, f) != 11) exit(1); memcpy(&Z[i], r, 4); Info[i] = r[1]; memcpy(Nb[i], r + 3, 32); }
	for (int n = 0; n < N; n++) { int c = 0; for (int k = 0; k < 8; k++) c += Nb[n][k] >= 0; Free[n] = Info[n] & (1 << 21) ? 2.5f : c < 5 ? 1.8f : c < 8 ? 1.35f : 1.f; }
	int cap = fl + 3000; WA = malloc(cap * 4); WB = malloc(cap * 4); WC = malloc(cap * 4); Next = malloc(cap * 4);
	char *no = calloc(cap, 1); FILE *b = fopen(bad, "r"); int x; while (b && fscanf(b, "%d", &x) == 1) no[x] = 1;
	for (int l = 0; l < fl; l++) {
		int r[5]; float v; if (fread(r, 4, 5, f) != 5) exit(1); memcpy(&v, r + 4, 4);
		int a = r[0], q = r[1], t = r[2]; float dz = Z[q] - Z[a], c = 1;
		if (t < 2) { c = airt(Z[a], t ? 302.f : 0, Z[q]) + (t ? v > 200 ? 0.5f : 0.15f : 0) + 0.3f; if (dz < -190) c += 2 + (-190 - dz) * 0.02f; if (dz < -430) continue; }
		else if (t == 2) c = 0.8f + dz / 235.f; else c = 1.f - dz / 260.f;
		if (no[l]) continue;
		WA[L] = a; WB[L] = q; WC[L] = c; Next[L] = First[a]; First[a] = L++;
	}
	FILE *m = fopen(mv, "r"); int a, q; float c; while (m && fscanf(m, "%d %d %f", &a, &q, &c) == 3 && L < cap) { WA[L] = a; WB[L] = q; WC[L] = c + 0.1f; Next[L] = First[a]; First[a] = L++; }
	// zones: what hangs together on foot within 96 x 96 units
	Zone = malloc(N * 4); for (int i = 0; i < N; i++) Zone[i] = -1;
	Mid = malloc(20000 * 4); int *st = malloc(N * 4), zn = 0, *cnt = calloc(20000, 4);
	for (int i = 0; i < N; i++) {
		if (Zone[i] >= 0) continue;
		int cx = XI(i) / 6, cy = YI(i) / 6, s = 0, e = 0; st[e++] = i; Zone[i] = zn; double sx = 0, sy = 0, sz = 0;
		while (s < e) { int n = st[s++]; sx += XI(n); sy += YI(n); sz += Z[n]; for (int k = 0; k < 8; k++) { int g = Nb[n][k]; if (g >= 0 && Zone[g] < 0 && XI(g) / 6 == cx && YI(g) / 6 == cy) { Zone[g] = zn; st[e++] = g; } } }
		float bs = FAR; for (int k = 0; k < e; k++) { int n = st[k]; float d = hypotf(XI(n) - sx / e, YI(n) - sy / e) + Free[n] * 1.5f; if (d < bs) { bs = d; Mid[zn] = n; } }
		cnt[zn++] = e;
	}
	printf("%d spots, %d ways, %d raw zones\n", N, L, zn);
	// only what the big part of the map reaches and comes back from
	float *d0 = malloc(N * 4), *d1 = malloc(N * 4); HE *h = malloc(sizeof(HE) * (N * 12 + L * 2)); 
	int best = 0; char *good = calloc(zn, 1); int hub = -1;
	for (int t = 0; t < 12; t++) { int z = (t * 7919 + 13) % zn, c = 0; dijkstra(Mid[z], d0, h); for (int i = 0; i < zn; i++) c += d0[Mid[i]] < FAR; if (c > 0 && (hub < 0 || c < best) && c > zn / 3) { best = c; hub = z; } }
	dijkstra(Mid[hub], d0, h);
	int kept = 0;
	for (int i = 0; i < zn; i++) { if (d0[Mid[i]] >= FAR) continue; dijkstra(Mid[i], d1, h); if (d1[Mid[hub]] < FAR) good[i] = 1, kept++; }
	// small ones join a neighbour
	int *to = malloc(zn * 4), k = 0; int *mid2 = malloc(zn * 4);
	for (int i = 0; i < zn; i++) { to[i] = -1; if (good[i] && cnt[i] >= 4 && k < MAXZ) { to[i] = k; mid2[k++] = Mid[i]; } }
	for (int r = 0; r < 4; r++) for (int i = 0; i < N; i++) if (to[Zone[i]] < 0) for (int q = 0; q < 8; q++) { int g = Nb[i][q]; if (g >= 0 && to[Zone[g]] >= 0) { to[Zone[i]] = to[Zone[g]]; break; } }
	for (int i = 0; i < N; i++) Zone[i] = to[Zone[i]];
	ZN = k; memcpy(Mid, mid2, k * 4);
	printf("%d zones reachable, %d used\n", kept, ZN);
	ZX = malloc(ZN * 4); ZY = malloc(ZN * 4); ZZ = malloc(ZN * 4); for (int i = 0; i < ZN; i++) { ZX[i] = XI(Mid[i]) * 16; ZY[i] = YI(Mid[i]) * 16; ZZ[i] = Z[Mid[i]]; }
	D = malloc((size_t)ZN * ZN * 4); Hop = malloc((size_t)ZN * ZN * 2);
	for (int i = 0; i < ZN; i++) { dijkstra(Mid[i], d0, h); for (int j = 0; j < ZN; j++) D[(size_t)i * ZN + j] = d0[Mid[j]]; }
	// neighbours: zones that touch, and where the ways lead
	ZB = malloc(ZN * sizeof *ZB); ZC = malloc(ZN * sizeof *ZC); ZBn = calloc(ZN, 4);
	char *adj = calloc((size_t)ZN * ZN, 1);
	for (int i = 0; i < N; i++) if (Zone[i] >= 0) for (int q = 0; q < 8; q++) { int g = Nb[i][q]; if (g >= 0 && Zone[g] >= 0 && Zone[g] != Zone[i]) adj[(size_t)Zone[i] * ZN + Zone[g]] = 1; }
	for (int l = 0; l < L; l++) if (Zone[WA[l]] >= 0 && Zone[WB[l]] >= 0 && Zone[WA[l]] != Zone[WB[l]]) adj[(size_t)Zone[WA[l]] * ZN + Zone[WB[l]]] = 1;
	int cut = 0;
	for (int i = 0; i < ZN; i++) for (int j = 0; j < ZN; j++) if (adj[(size_t)i * ZN + j]) {
		float c = D[(size_t)i * ZN + j]; if (c > 6) continue;
		if (ZBn[i] < NBZ) { ZB[i][ZBn[i]] = j; ZC[i][ZBn[i]++] = c; }
		else { int w = 0; for (int q = 1; q < NBZ; q++) if (ZC[i][q] > ZC[i][w]) w = q; cut++; if (c < ZC[i][w]) { ZB[i][w] = j; ZC[i][w] = c; } }
	}
	for (int i = 0; i < ZN; i++) for (int j = 0; j < ZN; j++) { float bs = FAR; int bn = i; for (int q = 0; q < ZBn[i]; q++) { float c = ZC[i][q] + D[(size_t)ZB[i][q] * ZN + j]; if (c < bs) { bs = c; bn = ZB[i][q]; } } Hop[(size_t)i * ZN + j] = i == j ? i : bn; }
	printf("%d neighbour links left out\n", cut);
	Pre = calloc((size_t)ZN * ZN, 2); Ord = malloc((size_t)ZN * ZN * 2);
	for (int i = 0; i < ZN; i++) for (int j = 0; j < ZN; j++) { int k = i, g = 0; while (k != j && g++ < 200) { int q = Hop[(size_t)k * ZN + j]; if (q == j || q == k) break; k = q; } Pre[(size_t)i * ZN + j] = k; }
	HE *so = malloc(ZN * sizeof(HE)); for (int i = 0; i < ZN; i++) { for (int j = 0; j < ZN; j++) so[j] = (HE){ D[(size_t)i * ZN + j], j }; qsort(so, ZN, sizeof(HE), byk); for (int j = 0; j < ZN; j++) Ord[(size_t)i * ZN + j] = so[j].n; }
	for (int i = 0; i < ZN; i++) { int c = 0; for (int j = 0; j < ZN && D[(size_t)i * ZN + Ord[(size_t)i * ZN + j]] < 1.5f; j++) c++; Deg[i] = (c > 40 ? 40 : c) / 20.f; }
	free(adj);
}

// ---- one chase
#define SEEK 4
typedef struct { int at, to; float left, px, py; } Man;
typedef struct { int t, c[SEEK]; } St;
static inline float *RP(int t, int c) { return &R[(size_t)t * ZN + c]; }
static inline float dang(int t, const int *c, int n) { float s = 0; for (int i = 0; i < n; i++) s += *RP(t, c[i]); return 1.f - expf(-s); }
static inline float turn(const Man *m, int b) {
	float x = ZX[b] - ZX[m->at], y = ZY[b] - ZY[m->at], l = sqrtf(x * x + y * y), p = sqrtf(m->px * m->px + m->py * m->py);
	if (l < 1 || p < 0.1f) return 0; float d = (x * m->px + y * m->py) / (l * p); return d < -0.5f ? 0.35f : d < 0.2f ? 0.18f : d < 0.6f ? 0.05f : 0;
}
static int along(int a, int b, float t) { for (int k = 0; k < 6 && a != b; k++) { int n = Hop[(size_t)a * ZN + b]; float c = D[(size_t)a * ZN + n]; if (n == a || t < c * 0.5f) break; t -= c; a = n; } return a; }
#define PT 13
#define PC 14
//                        far  lead  me    head  soon  under  crowd  danger  free  known  noise mate cap
static const float T0[PT] = { 1.f, 1.2f, 0.35f, 1.6f, 2.2f, 8.f, 0.f, 0.f, 0.f, 0.f, 0.8f, 3.f, 9.f };
static const float TS[PT] = { .3f, .4f, .2f, .5f, .7f, 2.f, .3f, 2.f, .4f, 1.f, .2f, .8f, 1.5f };
//                        exits side  late0 late  t0     head  keep  danger cover hold near  far  way  depth
static const float C0[PC] = { 1.5f, 0.8f, 0.1f, 1.f, 0.05f, 0.12f, 0.2f, 0.f, 0.68f, 6.f, 0.9f, 2.8f, 0.7f, 5.5f };
static const float CS[PC] = { .5f, .3f, .1f, .4f, .08f, .1f, .1f, 2.f, .15f, 2.f, .25f, .8f, .3f, 1.f };
typedef struct { float t[PT], c[PC]; float eps; } Cfg;

static int moveT(const Man *t, const Man *c, int n, const Cfg *g, Rng *r) {
	int a = t->at, best = a; const float *w = g->t; float bs = -FAR, afar = -FAR; int any = a;
	if (rnd(r) < g->eps) return ZB[a][(int)(rnd(r) * ZBn[a])];
	const float *da = D + (size_t)a * ZN; float th[NBZ]; for (int q = 0; q < ZBn[a]; q++) th[q] = turn(t, ZB[a][q]);
	const uint16_t *hp = Hop + (size_t)a * ZN, *od = Ord + (size_t)a * ZN;
	for (int q = 1 + (int)(rnd(r) * 3); q < ZN; q += 3) {
		int m = od[q]; float me = da[m], he = FAR; if (me > 9) break;
		int who = 0; for (int i = 0; i < n; i++) { float d = c[i].left + D[(size_t)c[i].to * ZN + m]; if (d < he) he = d, who = i; }
		float head = 0; for (int k = 0; k < ZBn[a]; k++) if (ZB[a][k] == hp[m]) head = th[k] * 4; 
		float lead = he - me, x = he - me * 0.8f - head * 0.3f; if (me > 0.5f && x > afar) { afar = x; any = m; }
		float s = (he > w[12] ? w[12] : he) * w[0] + (lead > w[11] ? w[11] : lead) * w[1] - me * w[2] - head * w[3] + Deg[m] * w[8] + rnd(r) * w[10];
		if (me < 1.6f) s -= (1.6f - me) * w[4];
		if (lead < 0.35f) s -= w[5];
		if (n > 1) { float o = FAR; for (int i = 0; i < n; i++) if (i != who) { float d = c[i].left + D[(size_t)c[i].to * ZN + m]; if (d < o) o = d; } s += (o > 6 ? 6 : o) * w[6]; }
		if (w[7] != 0 || w[9] != 0) { float k = 0, e = 0; for (int i = 0; i < n; i++) { e += *RP(m, along(c[i].to, m, me - c[i].left)); k += *RP(hp[m], c[i].to); } s -= w[7] * (1 - expf(-e)) + w[9] * (1 - expf(-k)); }
		if (s > bs) { bs = s; best = m; }
	}
	if (bs < -FAR / 2) best = any;
	return hp[best];
}
typedef struct { float hold, press, cover; int cut[SEEK]; } Team;
static int moveC(const Man *c, int me, int n, const Man *t, const Cfg *g, Rng *r, Team *tm, float now) {
	int a = c[me].at, e = t->to; const float *w = g->c;
	if (rnd(r) < g->eps) return ZB[a][(int)(rnd(r) * ZBn[a])];
	int near = me; float nd = FAR; for (int i = 0; i < n; i++) { float d = c[i].left + D[(size_t)c[i].to * ZN + e]; if (d < nd) { nd = d; near = i; } }
	const uint16_t *hp = Hop + (size_t)a * ZN, *od = Ord + (size_t)e * ZN, *pr = Pre + (size_t)e * ZN; const float *d1 = D + (size_t)e * ZN, *d0 = D + (size_t)a * ZN;
	float ex = ZX[e], ey = ZY[e];
	if (near == me) {
		tm->cut[me] = -1;
		if (n == 1 || d0[e] < w[10] || d0[e] > w[11] || now < tm->press) return hp[e];
		if (tm->hold <= 0 || now - tm->hold > 12) tm->hold = now;
		if (tm->cover > w[8] || now - tm->hold > w[9]) { tm->press = now + 4; tm->hold = 0; return hp[e]; }
		float hx = ZX[a] - ex, hy = ZY[a] - ey, hl = sqrtf(hx * hx + hy * hy) + 1, bs = FAR; int go = e;
		for (int k = 1; k < ZN; k++) { int m = od[k]; if (d1[m] > 2) break; if (d1[m] < 1 || d0[m] > 1.6f || d0[m] < 0.3f) continue; float x = ZX[m] - ex, y = ZY[m] - ey, l = sqrtf(x * x + y * y) + 1, s = fabsf(d1[m] - 1.4f) + fabsf(d0[m] - 0.8f) * 0.5f - (x * hx + y * hy) / (l * hl) * 0.7f + rnd(r) * 0.15f; if (s < bs) { bs = s; go = m; } }
		return hp[go];
	}
	static __thread float Ex[MAXZ]; static __thread char Sh[MAXZ];
	float hx = ex - ZX[c[near].to], hy = ey - ZY[c[near].to], hl = sqrtf(hx * hx + hy * hy) + 1, total = 0, all = 0, shut = 0; hx /= hl; hy /= hl;
	int cnt = 0;
	for (int k = 0; k < ZN; k++) {
		int m = od[k], f = pr[m]; float t1 = d1[m]; if (t1 > w[13]) break; cnt++;
		Ex[m] = 0; Sh[m] = k && Sh[f];
		for (int i = 0; i < n && !Sh[m]; i++) if (i != me) { if (i == near || tm->cut[i] < 0) { if (c[i].left + D[(size_t)c[i].to * ZN + m] < t1 - 0.1f) Sh[m] = 1; } else { float x = ZX[m] - ZX[tm->cut[i]], y = ZY[m] - ZY[tm->cut[i]]; if (x * x + y * y < 130 * 130 && fabsf(ZZ[m] - ZZ[tm->cut[i]]) < 90) Sh[m] = 1; } }
		if (t1 < 0.8f) continue;
		float x = ZX[m] - ex, y = ZY[m] - ey, l = sqrtf(x * x + y * y) + 1, v = 1 + w[12] * (x * hx + y * hy) / l; if (v < 0) v = 0;
		all += v; if (Sh[m] || d0[m] < t1 - 0.1f) shut += v; if (Sh[m]) continue; Ex[m] = v; total += v;
	}
	tm->cover = all > 0 ? shut / all : 0;
	if (total <= 0) return hp[e];
	for (int k = cnt - 1; k > 0; k--) Ex[pr[od[k]]] += Ex[od[k]];
	int go = -1; float bs = -FAR;
	for (int k = 0; k < cnt; k++) {
		int m = od[k]; float t0 = d0[m], t1 = d1[m], late = t0 - t1 + 0.1f; if (Sh[m] || t1 < 0.3f || late > 2.6f) continue;
		float x = ZX[m] - ex, y = ZY[m] - ey, l = sqrtf(x * x + y * y);
		float s = sqrtf(Ex[m] / total) * w[0] + (l > 60 ? (x * hx + y * hy) / l * w[1] : -0.4f) - (late > 0 ? w[2] + late * w[3] : 0) - t0 * w[4] - turn(&c[me], hp[m]) * 4 * w[5];
		if (w[7] != 0) s += w[7] * (1 - expf(-*RP(e, m)));
		if (tm->cut[me] >= 0) { float ox = ZX[tm->cut[me]] - ZX[m], oy = ZY[tm->cut[me]] - ZY[m]; if (ox * ox + oy * oy < 130 * 130) s += w[6]; }
		if (s > bs) { bs = s; go = m; }
	}
	tm->cut[me] = go;
	return go < 0 || d0[go] < 0.25f ? hp[e] : hp[go];
}
static void set(Man *m, int b, Rng *r) {
	if (b == m->at) { m->to = b; m->left = 0.25f; m->px = m->py = 0; return; }
	float c = D[(size_t)m->at * ZN + b] + turn(m, b); c *= 0.94f + 0.12f * rnd(r); if (rnd(r) < 0.02f) c += 0.8f;          // now and then something goes wrong
	m->px = ZX[b] - ZX[m->at]; m->py = ZY[b] - ZY[m->at]; m->to = b; m->left = c;
}
// how long it took; max if he got away
static float chase(int n, const Cfg *g, Rng *r, float alpha, float max) {
	Man t = { 0 }, c[SEEK]; memset(c, 0, sizeof c);
	t.at = t.to = rnd(r) * ZN;
	for (int i = 0; i < n; i++) { int k = 0; do c[i].at = c[i].to = rnd(r) * ZN; while (k++ < 200 && (D[(size_t)c[i].at * ZN + t.at] < 1.5f || D[(size_t)c[i].at * ZN + t.at] > 6)); }
	Team tm = { 0 }; for (int i = 0; i < SEEK; i++) tm.cut[i] = -1;
	float now = 0, last = 0; int have = 0, ot = 0, oc[SEEK]; 
	while (now < max) {
		float dt = t.left; for (int i = 0; i < n; i++) if (c[i].left < dt) dt = c[i].left; if (dt < 0) dt = 0;
		now += dt; t.left -= dt; for (int i = 0; i < n; i++) c[i].left -= dt;
		int caught = 0;
		for (int i = 0; i < n; i++) if (c[i].left <= 1e-4f) { 
			c[i].at = c[i].to; 
			if (c[i].at == t.to && t.left < 0.45f || c[i].at == t.at && t.left > 0 && D[(size_t)t.at * ZN + t.to] - t.left < 0.2f) { if (rnd(r) < 0.7f) caught = 1; }
		}
		if (t.left <= 1e-4f) { t.at = t.to; for (int i = 0; i < n; i++) if (c[i].to == t.at && c[i].left < 0.3f && rnd(r) < 0.7f) caught = 1; }
		if (caught || t.left <= 1e-4f) {
			if (have && alpha > 0) {
				int cc[SEEK]; for (int i = 0; i < n; i++) cc[i] = c[i].to;
				float y = powf(GAMMA, now - last) * (caught ? 1.f : dang(t.at, cc, n)), e = alpha * (y - dang(ot, oc, n)), sum = 1e-3f;
				for (int i = 0; i < n; i++) sum += *RP(ot, oc[i]) + 0.02f;
				for (int i = 0; i < n; i++) { float *p = RP(ot, oc[i]), v = *p + e * (n == 1 ? 1 : (*p + 0.02f) / sum * 1.5f); *p = v < 0 ? 0 : v > 5 ? 5 : v; }
			}
			if (caught) return now;
			ot = t.at; for (int i = 0; i < n; i++) oc[i] = c[i].to; have = 1; last = now;
			set(&t, moveT(&t, c, n, g, r), r);
		}
		for (int i = 0; i < n; i++) if (c[i].left <= 1e-4f) set(&c[i], moveC(c, i, n, &t, g, r, &tm, now), r);
	}
	return max;
}
static Cfg Now; static long Games;
typedef struct { int seed; long n; float alpha; double sum; Cfg g; } Job;
static void *run(void *a) { Job *j = a; Rng r = { 88172645463325252ull * (2ull * j->seed + 3) + 77 }; for (int i = 0; i < 10; i++) rnd(&r); j->sum = 0;
	for (long i = 0; i < j->n; i++) { int n = i % 4 == 0 ? 1 : i % 4 == 1 ? 2 : 3; float max = n == 1 ? 60 : 60; j->sum += log(1 + chase(n, &j->g, &r, j->alpha, max)); } return 0; }
static double play(const Cfg *g, long n, float alpha, int seed) { Job j[2]; pthread_t t[2]; for (int i = 0; i < 2; i++) { j[i] = (Job){ seed * 2 + i, n / 2, alpha, 0, *g }; pthread_create(&t[i], 0, run, &j[i]); } double s = 0; for (int i = 0; i < 2; i++) { pthread_join(t[i], 0); s += j[i].sum; } Games += n; return s / (n / 2 * 2); }
static float gauss(Rng *r) { return sqrtf(-2 * logf(rnd(r) + 1e-7f)) * cosf(6.2831853f * rnd(r)); }
// one side gets better against the other as it is now
static void evolve(int side, int gens, float sig, int games, Rng *r, int seed) {
	int P = side ? PC : PT, pop = 14; float *x = side ? Now.c : Now.t; const float *sc = side ? CS : TS;
	for (int it = 0; it < gens; it++) {
		float z[14][PC], step[PC] = { 0 }; double f[14]; int o[14];
		for (int k = 0; k < pop; k += 2) for (int i = 0; i < P; i++) { z[k][i] = gauss(r); z[k + 1][i] = -z[k][i]; }
		for (int k = 0; k < pop; k++) { Cfg g = Now; float *y = side ? g.c : g.t; for (int i = 0; i < P; i++) y[i] = x[i] + sig * sc[i] * z[k][i]; f[k] = play(&g, games, 0, seed + it) * (side ? -1 : 1); o[k] = k; }
		for (int i = 0; i < pop; i++) for (int j = i + 1; j < pop; j++) if (f[o[j]] > f[o[i]]) { int q = o[i]; o[i] = o[j]; o[j] = q; }
		for (int k = 0; k < pop; k++) { float u = 0.5f - (float)k / (pop - 1); for (int i = 0; i < P; i++) step[i] += u * z[o[k]][i]; }
		for (int i = 0; i < P; i++) x[i] += sig * sc[i] * step[i] * 0.35f;
	}
}
static int cmpf(const void *a, const void *b) { float x = *(float *)a, y = *(float *)b; return x < y ? -1 : x > y; }
static void test(const char *what) {
	printf("%s\n", what);
	for (int n = 1; n <= 3; n++) { printf("  %d seekers:", n); for (int bt = 0; bt < 2; bt++) for (int bc = 0; bc < 2; bc++) {
		Rng r = { 1234567 }; Cfg g; memcpy(g.t, bt ? Now.t : T0, sizeof g.t); memcpy(g.c, bc ? Now.c : C0, sizeof g.c); g.eps = 0; static float v[3000]; int got = 0; for (int i = 0; i < 3000; i++) { v[i] = chase(n, &g, &r, 0, 90); got += v[i] < 90; }
		qsort(v, 3000, 4, cmpf); printf("  T %s CT %s %.1fs %d%%", bt ? "NEW" : "old", bc ? "NEW" : "old", v[1500], got * 100 / 3000); } puts(""); }
	fflush(stdout);
}
static void save(const char *out) {
	FILE *f = fopen("R.bin", "wb"); fwrite(R, 4, (size_t)ZN * ZN, f); fclose(f);
	// for the plugin: zones, their neighbours, and the danger in 0 - 255
	f = fopen(out, "wb"); int hd[4] = { 0x3352424B, N * 100000 + H[5], N, ZN }; fwrite(hd, 4, 4, f); fwrite(Now.t, 4, PT, f); fwrite(Now.c, 4, PC, f); fwrite(Zone, 4, N, f); fwrite(Mid, 4, ZN, f); fwrite(Deg, 4, ZN, f);
	size_t q = (size_t)ZN * ZN;
	for (size_t i = 0; i < q; i++) { float v = R[i] * 80; fputc(v > 255 ? 255 : (int)v, f); }
	for (size_t i = 0; i < q; i++) { float v = D[i] * 25 + 0.5f; fputc(v > 255 ? 255 : (int)v, f); }
	fwrite(Hop, 2, q, f); if (q & 1) fwrite("\0", 1, 2, f); fclose(f);
}
int main(int ac, char **av) {
	load(av[1], av[2], av[3]);
	R = malloc((size_t)ZN * ZN * 4);
	for (int t = 0; t < ZN; t++) for (int c = 0; c < ZN; c++) { float d = D[(size_t)c * ZN + t]; *RP(t, c) = d > 30 ? 0.02f : 1.2f * expf(-d * 0.45f) + 0.05f; }
	if (getenv("RESUME")) { FILE *f = fopen(getenv("RESUME"), "rb"); if (f) { if (fread(R, 4, (size_t)ZN * ZN, f)) {} fclose(f); } }
	if (getenv("PARAMS")) { FILE *f = fopen(getenv("PARAMS"), "r"); for (int i = 0; i < PT; i++) if (fscanf(f, "%f", &Now.t[i]) != 1) exit(1); for (int i = 0; i < PC; i++) if (fscanf(f, "%f", &Now.c[i]) != 1) exit(1); fclose(f); test("given"); save(av[4]); return 0; }
	double hours = atof(av[5]); struct timespec a, b; clock_gettime(CLOCK_MONOTONIC, &a); Rng r = { 424242 }; Now.eps = 0;
	memcpy(Now.t, T0, sizeof Now.t); memcpy(Now.c, C0, sizeof Now.c);
	test("before");
	for (int round = 0;; round++) {
		Cfg g = Now; g.eps = 0.04f; play(&g, 30000, round < 3 ? 0.2f : 0.08f, 1000 + round); 
		float sig = round < 4 ? 0.5f : round < 12 ? 0.35f : 0.22f; int gm = round < 6 ? 800 : 1600;
		evolve(1, 10, sig, gm, &r, 5000 + round * 100); evolve(0, 10, sig, gm, &r, 900000 + round * 100);
		clock_gettime(CLOCK_MONOTONIC, &b); double sec = b.tv_sec - a.tv_sec;
		printf("round %d, %ld chases, %.0f s\n  T ", round, Games, sec); for (int i = 0; i < PT; i++) printf(" %.2f", Now.t[i]); printf("\n  CT"); for (int i = 0; i < PC; i++) printf(" %.2f", Now.c[i]); puts(""); fflush(stdout);
		save(av[4]);
		if (round % 5 == 0) test("now");
		if (sec > hours * 3600) break;
	}
	test("after");
	save(av[4]);
	return 0;
}
