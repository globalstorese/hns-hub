// The game for the learning bots: seekers and hiders in the copied map, 32 decisions a second.
#define BUILTIN
#include "move.h"
#define NOBS 108
#define NACT 20
#define PI 3.14159265f
#define SKIP 4
static int NN, ZN; static V *NP, *ZP; static int *NI, *NZ, *ZM; static float *ZD; static uint16_t *ZH; static short *ZO;
static int NX = 152, NY = 164; static int *GCell; static short *GNode;
// tricks of players: the way through the air, point by point
#define TKP 260
typedef struct { int id, tier, n; float t[TKP]; V p[TKP]; int st[TKP]; float ok, secs; int za, zb; } Trick; static Trick *Tk; static int TkN;
static int tricks_load(const char *p) { FILE *f = fopen(p, "rb"); int h[2]; if (!f) return 0; if (fread(h, 4, 2, f) != 2 || h[0] != 0x314B5254 || h[1] < 0 || h[1] > 500) { fclose(f); return 0; } Tk = calloc(h[1] + 1, sizeof(Trick)); TkN = 0; for (int i = 0; i < h[1]; i++) { int q[3]; if (fread(q, 4, 3, f) != 3) break; Trick *t = Tk + TkN; t->id = q[0]; t->tier = q[1]; t->ok = 1; for (int k = 0; k < q[2]; k++) { float v[4]; int s; if (fread(v, 4, 4, f) != 4 || fread(&s, 4, 1, f) != 1) { fclose(f); return TkN; } if (k < TKP) { t->t[k] = v[0]; t->p[k] = v3(v[1], v[2], v[3]); t->st[k] = s; t->n = k + 1; } } TkN++; } fclose(f); return TkN; }
typedef struct { uint64_t s; } Rng;
static inline float rnd(Rng *r) { r->s ^= r->s << 13; r->s ^= r->s >> 7; r->s ^= r->s << 17; return (r->s >> 40) / 16777216.f; }
static float *SortD; static int cmpz(const void *a, const void *b) { float x = SortD[*(short *)a], y = SortD[*(short *)b]; return x < y ? -1 : x > y; }
static int nav_load(const char *p) {
	FILE *f = fopen(p, "rb"); int h[4]; if (!f || fread(h, 4, 4, f) != 4) return 0; NN = h[1]; ZN = h[2]; float *t = malloc(NN * 4);
	NP = malloc(NN * 12); NI = malloc(NN * 4); NZ = malloc(NN * 4); ZM = malloc(ZN * 4); ZP = malloc(ZN * 12); ZD = malloc((size_t)ZN * ZN * 4); ZH = malloc((size_t)ZN * ZN * 2); ZO = malloc((size_t)ZN * ZN * 2);
	if (fread(NP, 12, NN, f) != (size_t)NN || fread(NI, 4, NN, f) != (size_t)NN || fread(t, 4, NN, f) != (size_t)NN || fread(NZ, 4, NN, f) != (size_t)NN || fread(ZM, 4, ZN, f) != (size_t)ZN || fread(ZD, 4, (size_t)ZN * ZN, f) != (size_t)ZN * ZN || fread(ZH, 2, (size_t)ZN * ZN, f) != (size_t)ZN * ZN) return 0; fclose(f); free(t);
	for (int i = 0; i < ZN; i++) ZP[i] = NP[ZM[i]];
	for (int i = 0; i < ZN; i++) { short *o = ZO + (size_t)i * ZN; for (int j = 0; j < ZN; j++) o[j] = j; SortD = ZD + (size_t)i * ZN; qsort(o, ZN, 2, cmpz); }
	GCell = calloc(NX * NY + 1, 4); GNode = malloc(NN * 2); for (int i = 0; i < NN; i++) GCell[(NI[i] & 1023) + NX * ((NI[i] >> 10) & 1023) + 1]++; for (int i = 0; i < NX * NY; i++) GCell[i + 1] += GCell[i]; int *c = malloc(NX * NY * 4); memcpy(c, GCell, NX * NY * 4); for (int i = 0; i < NN; i++) GNode[c[(NI[i] & 1023) + NX * ((NI[i] >> 10) & 1023)]++] = i; free(c); return 1;
}
#define DD(a, b) ZD[(size_t)(a) * ZN + (b)]
static uint8_t *ZTr; static float *ZD0; static uint16_t *ZH0;      // tricks as ways: ZTr[from][to] = trick to begin there; the map without them
static int zone_at(V p) {                    // the spot under him, or one beside it
	int x = (int)floorf((p.x + 1152) / 16 + .5f), y = (int)floorf((p.y + 1728) / 16 + .5f); int best = -1; float bs = 1e9;
	for (int r = 0; r < 3 && best < 0; r++) for (int dy = -r; dy <= r; dy++) for (int dx = -r; dx <= r; dx++) { if (abs(dx) != r && abs(dy) != r) continue; int cx = x + dx, cy = y + dy; if (cx < 0 || cy < 0 || cx >= NX || cy >= NY) continue; int c = cx + NX * cy; for (int k = GCell[c]; k < GCell[c + 1]; k++) { int n = GNode[k]; float d = p.z + 20 - NP[n].z; if (d < 0 || NZ[n] < 0) continue; if (d < bs) { bs = d; best = n; } } }
	return best < 0 ? -1 : NZ[best];
}
#define MAXA 10
typedef struct { Pm m; float yaw, turn; int z, team, tgt, hits, still, side, blk, role, hum, gz, hz, trk, tkk, tkhas; float tkt, tkbad, trap; signed char tkp[16]; uint32_t taste; float cd; V sp; float pot, spd; int lastgood; float life; } Ag;
typedef struct { int nc, nt, n, nav; Ag a[MAXA]; float lead[MAXA][8]; float t, plan; int group[MAXA]; } Env;
typedef struct { double reach, reachT, bump, steps, speed, catches, lifes, lifeSum, caughtBy2, falls; } Stat;
static float Shape = 1;
static const float TURN[9] = { -4, -1.8f, -.8f, -.3f, 0, .3f, .8f, 1.8f, 4 };
static const signed char MF[7] = { 0, 1, 0, 0, 1, 1, -1 }, MS[7] = { 0, 0, -1, 1, -1, 1, 0 };
static int tricks_ready(const char *p) {     // practised tricks (tricks.csgo): the ones that work become ways of the map
	FILE *f = fopen(p, "rb"); int h[2]; if (!f) return 0; if (fread(h, 4, 2, f) != 2 || h[0] != 0x324B5254 || h[1] < 1 || h[1] > 250) { fclose(f); return 0; } Tk = calloc(h[1], sizeof(Trick)); TkN = fread(Tk, sizeof(Trick), h[1], f); fclose(f);
	size_t S = (size_t)ZN * ZN; if (!ZD0) { ZD0 = malloc(S * 4); ZH0 = malloc(S * 2); memcpy(ZD0, ZD, S * 4); memcpy(ZH0, ZH, S * 2); ZTr = calloc(S, 1); } else { memcpy(ZD, ZD0, S * 4); memcpy(ZH, ZH0, S * 2); memset(ZTr, 0, S); } int used = 0;
	for (int i = 0; i < TkN; i++) { Trick *t = Tk + i; t->za = t->zb = -1; if (t->n < 4 || t->n > TKP || !(t->ok >= .6f)) continue; t->za = zone_at(t->p[0]); t->zb = zone_at(t->p[t->n - 1]); if (t->za < 0 || t->zb < 0 || t->za == t->zb || !(t->st[0] & 2)) { t->za = -1; continue; } float c = t->secs / t->ok + .25f; if (c > ZD0[(size_t)t->za * ZN + t->zb] - .2f) { t->za = -1; continue; } used++;
		for (int a = 0; a < ZN; a++) { float da = ZD[(size_t)a * ZN + t->za]; if (da > 50) continue; float *D = ZD + (size_t)a * ZN; const float *B_ = ZD + (size_t)t->zb * ZN; uint16_t *Hh = ZH + (size_t)a * ZN; for (int b = 0; b < ZN; b++) { float q = da + c + B_[b]; if (q < D[b] - .02f) { D[b] = q; if (a == t->za) { Hh[b] = t->zb; ZTr[(size_t)a * ZN + b] = i + 1; } else { Hh[b] = Hh[t->za]; ZTr[(size_t)a * ZN + b] = ZTr[(size_t)a * ZN + t->za]; } } } } }
	for (int i = 0; i < ZN; i++) { SortD = ZD + (size_t)i * ZN; qsort(ZO + (size_t)i * ZN, ZN, 2, cmpz); } return used; }
static inline float cl(float x, float a, float b) { return x < a ? a : x > b ? b : x; }
// what a bot chooses: where to aim for (11), how to move (3), what to do on the ground (5); the hands do the rest every tick
static const float AIMO[8] = { 0, .25f, -.25f, .6f, -.6f, 1.3f, -1.3f, PI };
typedef struct { float turn; int f, s, j, d, g; } Keys;
static float RATE = 1.8f;
#define LPITCH -.87f
#define LSIDE 1.0f             // on a ladder: 50 up, 57 to the side, forward and the side key: 390 a second instead of 280
static inline float wrap(float a) { while (a > PI) a -= 2 * PI; while (a < -PI) a += 2 * PI; return a; }
// a ramp too steep to stand on, right under him
static inline int ramp(const Pm *m, V *n) { if (m->state != ON_AIR) return 0; Tr t = trace(m->p, v3(m->p.x, m->p.y, m->p.z - 5), HMN, HMX(m)); if (!t.hit || t.start || t.n.z <= .08f || t.n.z >= .7f) return 0; *n = t.n; return 1; }
static float ladtop(const Pm *m) { float b = 1e9, top = 1e9; for (int i = 0; i < LadN; i++) { Br *q = B + LadB[i]; if (m->p.z > q->hi.z + 8 || m->p.z + 72 < q->lo.z) continue; float dx = m->p.x < q->lo.x ? q->lo.x - m->p.x : m->p.x > q->hi.x ? m->p.x - q->hi.x : 0, dy = m->p.y < q->lo.y ? q->lo.y - m->p.y : m->p.y > q->hi.y ? m->p.y - q->hi.y : 0; if (dx + dy < b) { b = dx + dy; top = q->hi.z; } } return b < 40 ? top : 1e9; }
static float LadA = 42, LadB_ = 1.5f, LadP = .5f;
// how he looks on a ladder: 50 degrees up, and down again just before the edge, so that he steps over it and does not fly
static float ladpitch(const Pm *m) { if (m->state != ON_LADDER) return 0; float l = ladtop(m) - m->p.z; if (l > LadA) return LPITCH; float f = (LadA - l) / (LadA - LadB_); if (f > 1) f = 1; return LPITCH + (LadP - LPITCH) * f; }
static inline Keys hands(const Pm *m, float yaw, int *side, const V *W, const int *a) {
	Keys k = { 0, 0, 0, 0, 0, 0 }; int gr = m->state == ON_GROUND, jm = a[2]; float v = len2(m->v);
	if (m->state == ON_LADDER) { float fy = atan2f(-m->ln.y, -m->ln.x), d0 = wrap(yaw - fy); int sd = d0 >= 0 ? 1 : -1; k.f = 1; k.j = jm == 1 && !m->held;
		if (ladtop(m) - m->p.z < LadA) { k.turn = cl(d0 * -180 / PI, -8, 8); return k; }       // nearly up: turn to the wall and walk straight over the edge
		k.turn = cl(wrap(fy + sd * LSIDE - yaw) * 180 / PI, -6, 6); if (fabsf(d0) > .45f && fabsf(d0) < 1.5f) k.s = sd; return k; }
	if (!gr && m->t < m->ladOff && m->ladOff < m->t + 1) { float th0 = atan2f(W[0].y - m->p.y, W[0].x - m->p.x); k.turn = cl(wrap(th0 - yaw) * 180 / PI, -6, 6); return k; }      // jumped off a ladder: no key, or he has it again
	if (!gr && m->t - m->ladT < .3f && m->ladT > 0 && m->v.z > -120 && jm != 1) { float fy = atan2f(-m->ln.y, -m->ln.x); k.turn = cl(wrap(fy - yaw) * 180 / PI, -8, 8); k.f = 1; return k; }      // just over the edge: on, forwards
	if (a[0] == 10 && W[3].z > -9000 && m->p.z < W[3].z + 8) { k.turn = cl(wrap(atan2f(W[3].y - m->p.y, W[3].x - m->p.x) - yaw) * 180 / PI, -4, 4); k.f = 1; k.j = jm == 1 && gr && !m->held; return k; }
	const V *q = a[0] == 8 ? W + 1 : a[0] == 9 ? W + 2 : W; float th = atan2f(q->y - m->p.y, q->x - m->p.x) + (a[0] < 8 ? AIMO[a[0]] : 0);
	if (gr) { int can = m->t - m->gsAt >= .25f - DT * 1.5f; if (jm == 1) k.j = !m->held; else if (jm == 2) k.g = 1; else if (jm == 3) { if (can) k.g = 1; else k.j = !m->held; } else if (jm == 4) k.j = !m->held; } else if (jm == 4) k.d = 1;
	if (a[1] == 3) { float e = wrap(atan2f(W[2].y - m->p.y, W[2].x - m->p.x) - yaw); k.turn = cl(e * 180 / PI, -3, 3); k.j = k.g = 0; return k; }          // wait, facing him
	if (a[1] == 4 && !gr) { V n; if (ramp(m, &n)) {          // surfing: look along the ramp, hold the key into it as long as he should not sink
		float h = sqrtf(n.x * n.x + n.y * n.y), ux = -n.y / h, uy = n.x / h, ax = q->x - m->p.x, ay = q->y - m->p.y, al = sqrtf(ax * ax + ay * ay) + 1; if (ux * (m->v.x + ax / al * 120) + uy * (m->v.y + ay / al * 120) < 0) { ux = -ux; uy = -uy; }
		k.turn = cl(wrap(atan2f(uy, ux) - yaw) * 180 / PI, -5, 5); float along = m->v.x * ux + m->v.y * uy, T = al / (along > 120 ? along : 120), want = cl((q->z + 24 - m->p.z) / T + 200 * T, -500, 260); int into = -n.x * sinf(yaw) + n.y * cosf(yaw) > 0 ? 1 : -1; if (m->v.z < want) k.s = into; return k; } }
	if (a[1] == 0 || a[1] == 4 || v < 150) { float e = wrap(th - yaw); k.turn = cl(e * 180 / PI, -4, 4); if (gr || v < 60) k.f = 1; else { float dv = wrap(th - atan2f(m->v.y, m->v.x)); if (dv > .06f) k.s = -1; else if (dv < -.06f) k.s = 1; } return k; }
	float va = atan2f(m->v.y, m->v.x), dv = wrap(va - th), w = a[1] == 1 ? .12f : .32f; if (dv * *side > w) *side = -*side; float lead = wrap(yaw - va) * 180 / PI * *side, t = RATE; if (lead > 14) t = .3f; else if (lead < -4) t = 4; k.turn = *side * t; k.s = -*side; k.f = gr; return k;
}
static int hop_ladder(int z, int g, V *o) { int h = z, prev; float bl = 1e9; o->z = -9999; for (int k = 0; k < 6 && h != g; k++) { prev = h; h = ZH[(size_t)h * ZN + g]; if (ZP[h].z > ZP[prev].z + 70) { for (int q = 0; q < LadN; q++) { Br *l = B + LadB[q]; float cx = (l->lo.x + l->hi.x) * .5f, cy = (l->lo.y + l->hi.y) * .5f; if (l->hi.z < ZP[h].z - 90 || l->lo.z > ZP[prev].z + 100) continue; float d = fabsf(cx - ZP[h].x) + fabsf(cy - ZP[h].y) + fabsf(cx - ZP[prev].x) + fabsf(cy - ZP[prev].y); if (d < bl) { bl = d; *o = v3(cx, cy, l->hi.z); } } break; } } if (bl > 500) o->z = -9999; return bl < 500; }
// in the air over a drop: does he get to the spot he left the ground for? Then that is where he is going, not the pit
static float airpot(const Pm *m, int gz, int h, int g) {
	if (h < 0 || gz < 0 || h == gz || m->state != ON_AIR) return 1e9f; V n, H = ZP[h]; float d = len2(sub(H, m->p)), sp = len2(m->v), dz = m->p.z - H.z, t; if (d > 1500) return 1e9f; int on = ramp(m, &n);
	if (on) { if (dz < -160) return 1e9f; t = d / (sp > 200 ? sp : 200); return DD(h, g) + t + (dz < 0 ? -dz / 200 : 0) + .1f; }
	float q = m->v.z * m->v.z + 2 * GRAV * (dz + 12); if (q < 0) return 1e9f; t = (m->v.z + sqrtf(q)) / GRAV; if (d > sp * t * 1.04f + 45) return 1e9f; if (d > 60 && (H.x - m->p.x) * m->v.x + (H.y - m->p.y) * m->v.y < .7f * d * sp) return 1e9f; return DD(h, g) + (t > d / (sp + 60) ? t : d / (sp + 60)) * .8f; }
static void newzone(Ag *a, int g) {
	int z = zone_at(a->m.p); if (a->m.state != ON_AIR) { if (z >= 0) a->z = a->gz = z; if (g >= 0 && a->gz >= 0) a->hz = ZH[(size_t)a->gz * ZN + g]; return; }
	if (z < 0) return; if (a->m.p.z - ZP[z].z > 130 && airpot(&a->m, a->gz, a->hz, a->hz >= 0 ? a->hz : 0) < 100) { a->z = a->gz; return; } a->z = z; }
static int goalof(const Ag *A, int nc, int i) { const Ag *a = A + i; return i >= nc ? a->tgt : a->role == 1 && a->blk >= 0 ? a->blk : A[a->tgt].z; }
static void ways(const Env *e, int i, V *W, int *gz) {
	const Ag *a = &e->a[i]; int ct = !e->nav && i < e->nc, g = ct ? e->a[a->tgt].z : a->tgt, z = a->z, w1 = -1, w2 = -1; V p = a->m.p, G = ZP[g]; if (ct) { const Pm *b = &e->a[a->tgt].m; float t = cl(len2(sub(b->p, p)) / 500, .1f, .8f); G = add(b->p, v3(b->v.x * t, b->v.y * t, 0)); }
	int bl = ct && a->role == 1 && a->blk >= 0; if (bl) g = a->blk; V H = bl ? ZP[g] : G;
	const uint16_t *HH = ZTr && a->tkbad > 0 ? ZH0 : ZH; V S0; int s0 = 0;
	for (int k = 0; k < 14 && z != g; k++) { if (HH == ZH && ZTr && ZTr[(size_t)z * ZN + g]) { s0 = w1 < 0 ? 1 : 2; S0 = Tk[ZTr[(size_t)z * ZN + g] - 1].p[0]; break; } z = HH[(size_t)z * ZN + g]; float d = len2(sub(ZP[z], p)) + fabsf(ZP[z].z - p.z); if (w1 < 0 && d > 110) w1 = z; else if (w1 >= 0 && d > 260) { w2 = z; break; } }
	W[0] = w1 < 0 ? H : ZP[w1]; W[1] = w2 < 0 ? H : ZP[w2]; W[2] = G; if (s0 == 1) W[0] = W[1] = S0; else if (s0 == 2) W[1] = S0; hop_ladder(a->z, g, W + 3); *gz = g; }
static float way(const Ag *a, int b) { return DD(a->z, b); }
static void place(Ag *a, int z, Rng *r) {
	memset(&a->m, 0, sizeof a->m); a->m.p = ZP[z]; a->m.p.z += .1f; a->m.gsAt = -9; a->m.state = ON_GROUND; a->yaw = rnd(r) * 2 * PI; a->turn = 0; a->side = rnd(r) < .5f ? 1 : -1; a->blk = -1; a->role = 0; a->gz = z; a->hz = -1; a->trk = -1; a->tkbad = 0; a->tkhas = 0; a->trap = 0; a->taste = (uint32_t)(rnd(r) * 16777215) + 1; a->z = a->lastgood = z; a->hits = 0; a->still = 0; a->cd = 0; a->sp = a->m.p; a->life = 0; a->spd = 0;
	for (int k = 0; k < 10; k++) { Tr t = trace(a->m.p, a->m.p, HMN, v3(16, 16, 72)); if (!t.start) break; a->m.p.z += 2; } }
static char *ZG; static int NG;               // spots where somebody can stand up
static void spawns(void) { Rng r = { 5 }; Ag a; ZG = calloc(ZN, 1); for (int z = 0; z < ZN; z++) { ZG[z] = 1; place(&a, z, &r); if (trace(a.m.p, a.m.p, HMN, v3(16, 16, 72)).start) ZG[z] = 0; else { for (int k = 0; k < 40; k++) tick(&a.m, 0, 0, 0, 0, 0, 0, 0); if (a.m.p.z < ZP[z].z - 30 || a.m.water) ZG[z] = 0; } NG += ZG[z]; } }
static int rzone(Rng *r) { for (;;) { int z = (int)(rnd(r) * ZN) % ZN; if (!ZG) spawns(); if (ZG[z]) return z; } }
static int *ZReg;                          // which corner of the map a spot belongs to (about 300 units): the taste goes by these
#define ZO2(z) (uint32_t)((int)((ZP[z].x + 4096) / 300) * 73 + (int)((ZP[z].y + 4096) / 300) * 1009 + (int)((ZP[z].z + 4096) / 200) * 31)
static void openings(Env *e, int j) {        // for every direction round a hider: how much earlier he is there than any seeker
	float *L = e->lead[j]; Ag *t = &e->a[j]; for (int k = 0; k < 8; k++) L[k] = -2; const short *o = ZO + (size_t)t->z * ZN; const float *d = ZD + (size_t)t->z * ZN;
	for (int k = 1; k < ZN; k++) { int z = o[k]; float dt = d[z]; if (dt > 2.2f) break; if (dt < .7f) continue; float he = 9; for (int i = 0; i < e->nc; i++) { float q = DD(e->a[i].z, z); if (q < he) he = q; } float l = cl(he - dt, -2, 3); int b = (int)((atan2f(ZP[z].y - t->m.p.y, ZP[z].x - t->m.p.x) + PI) / (2 * PI) * 8); b &= 7; if (l > L[b]) L[b] = l; }
}
// time from here to spot g, smooth; on a ladder the height counts
static float tpot(const Pm *m, int z, int g) {
	V p = m->p; float b = DD(z, g) + len2(sub(p, ZP[z])) / 250.f; const short *o = ZO + (size_t)z * ZN; for (int k = 1; k < 9; k++) { int y = o[k]; float q = DD(y, g) + len(sub(p, ZP[y])) / 250.f; if (q < b) b = q; }
	if (z != g) { int h = ZH[(size_t)z * ZN + g]; if (h != z && ZP[h].z > ZP[z].z + 70) { float up = ZP[h].z - p.z, all = ZP[h].z - ZP[z].z, q = DD(h, g) + (DD(z, h) - .25f) * cl(up / all, 0, 1) + len2(sub(p, ZP[h])) / 400.f; if (m->state == ON_LADDER || up < all * .6f) if (q < b) b = q; } }
	return b; }
static float potc(Env *e, int i) {          // seekers: time to their hider, smooth between the zones
	Ag *a = &e->a[i]; int g = e->nav ? a->tgt : e->a[a->tgt].z; float b = tpot(&a->m, a->z, g); return b > 12 ? 12 : b; }
static float pott(Env *e, int j) { float m = 4; for (int i = 0; i < e->nc; i++) { float q = DD(e->a[i].z, e->a[j].z); if (q < m) m = q; } float s = 0; for (int k = 0; k < 8; k++) s += cl(e->lead[j][k], 0, 2); return m * .5f + s * .12f; }
static float TMix = .6f, BlV = .35f, BlIn = .7f, BlN = 1, GrN = 2, HuN = 0, TrW = 0, TrD = .9f, HiW = 0, HdW = 0, BxL = 0, BxR = 0, BxT = 6, BxA = 0, BxD = .3f, BxH = .7f, BxF = 3.2f, BxM = .5f, AsK = .6f, AsP = .25f, RfA = 1.2f, RfW = .35f;
#ifdef TUNE
static __thread float tAsK, tAsP, tRfA, tRfW, tTMix, tBlV, tBlIn, tBlN, tGrN, tHuN, tTrW, tTrD, tHiW, tHdW, tBxL, tBxR, tBxT, tBxA, tBxD, tBxH, tBxF, tBxM;
#define AsK tAsK
#define AsP tAsP
#define RfA tRfA
#define RfW tRfW
#define TMix tTMix
#define BlV tBlV
#define BlIn tBlIn
#define BlN tBlN
#define TrW tTrW
#define GrN tGrN
#define HuN tHuN
#define TrD tTrD
#define HiW tHiW
#define HdW tHdW
#define BxL tBxL
#define BxR tBxR
#define BxT tBxT
#define BxA tBxA
#define BxD tBxD
#define BxH tBxH
#define BxF tBxF
#define BxM tBxM
#endif
static void assign(Env *e) {                 // they agree: GrN of them on one hider, the next GrN on the next one. 2 = pairs, 5 = all on one
	int tk[MAXA] = { 0 }, used[MAXA] = { 0 }, left = e->nc, K = (int)(GrN + .5f), last = -1; if (K < 1) K = 1;
	while (left > 0) { if (last >= 0 && left < K && (K < 4 ? left < 2 : 1)) { for (int i = 0; i < e->nc; i++) if (!tk[i]) { tk[i] = 1; e->group[i] = last; } break; }
		int open = 0; for (int j = e->nc; j < e->n; j++) if (!used[j]) open = 1; float bs = 1e9; int bj = -1, bp[MAXA], bn = 0;
		for (int j = e->nc; j < e->n; j++) { if (open && used[j]) continue; int p[MAXA], n = 0; float d[MAXA]; int on = 0; for (int i = 0; i < e->nc; i++) if (!tk[i]) { float x = DD(e->a[i].z, e->a[j].z); on += e->group[i] == j; x *= e->group[i] == j ? AsK : 1; int q = n++; while (q > 0 && d[q - 1] > x) { d[q] = d[q - 1]; p[q] = p[q - 1]; q--; } d[q] = x; p[q] = i; }
			if (n > K) n = K; float s = d[0]; if (n > 1) { float m = 0; for (int q = 0; q < n; q++) m += d[q]; s += m * AsP * 2 / n; } else s += d[0] * .5f; if (K > 2 && on * 2 > n) s -= 2.5f; if (K > 2) for (int i = 0; i < e->nc; i++) if (e->a[i].hum && e->group[i] == j) s -= .7f; /* help the player in the team */ s -= .25f * e->a[j].hits; if (s < bs) { bs = s; bj = j; bn = n; memcpy(bp, p, sizeof p); } }
		for (int q = 0; q < bn; q++) { tk[bp[q]] = 1; e->group[bp[q]] = bj; left--; } used[bj]++; last = bj; }
	// somebody else right in front of him: take him along
	if (K > 2) for (int i = 0; i < e->nc; i++) { int g = e->group[i]; float own = DD(e->a[i].z, e->a[g].z); if (own < .5f) continue; for (int j = e->nc; j < e->n; j++) if (j != g) { V d = sub(e->a[j].m.p, e->a[i].m.p); if (len2(d) < 130 && fabsf(d.z) < 70) { e->group[i] = j; break; } } }
	for (int i = 0; i < e->nc; i++) e->a[i].tgt = e->group[i];
}

static float (*HabitP)(int j, int z);        // how likely this hider goes to spot z from here (0..1), when he is known
// Seekers together. For every hider: the closest hunts, the others take places that shut his ways out before he is there,
// each one what the others leave open. A high place he will pass under is worth more (jump down on him), and one he does
// not see. TrW > 0: until they stand there (or TrW seconds are over) the hunter does not storm in but takes the side
// that is still open; then all of them go.
static float (*PlaceP)(int j, int z);        // how often players who seek stand there when he is here (0..1)
static int hidden(const Ag *t, int z) { V a = t->m.p, b = ZP[z]; a.z += 60; b.z += 46; return trace(a, b, v3(-1, -1, -1), v3(1, 1, 1)).f < 1; }
static int place_for(Env *e, int j, const Ag *c, const short *o, const float *d, int lim, int step, const int *E, const float *w, int ne, float all, float nearest, float *got) {
	const Ag *t = &e->a[j]; int bz[6], n = 0; float bv[6]; for (int k = 0; k < lim; k += (step > 2 ? 2 : 1)) { int z = o[k]; float dt = d[z], me = DD(c->z, z); float lt = me - dt - .15f; if (dt < nearest || lt > BxL || me > 3.5f + BxL) continue; if (lt < 0) lt = 0; float s = 0, hi = 0; const float *dz = ZD + (size_t)z * ZN;
		for (int q = 0; q < ne; q++) { float g = d[E[q]] - dz[E[q]] - lt; if (g > 0) s += w[q] * (g > .4f ? 1 : g * 2.5f); if (HiW > 0) { float dh = ZP[z].z - ZP[E[q]].z; if (dh > 80 && dh < 430) { float x = ZP[z].x - ZP[E[q]].x, y = ZP[z].y - ZP[E[q]].y; if (x * x + y * y < 230 * 230) hi += w[q]; } } }
		s = (s + (HiW > 0 ? HiW * hi : 0)) / (all + .01f) - me * .06f - dt * .04f - lt * .12f + (z == c->blk ? .10f : 0); if (PlaceP) s += .22f * PlaceP(j, z); int p; if (n < 6) p = n++; else { if (s <= bv[5]) continue; p = 5; } while (p > 0 && bv[p - 1] < s) { bv[p] = bv[p - 1]; bz[p] = bz[p - 1]; p--; } bv[p] = s; bz[p] = z; }
	int b = -1; float bs = -1e9; for (int k = 0; k < n; k++) { float s = bv[k] + (HdW > 0 && hidden(t, bz[k]) ? HdW : 0); if (s > bs) { bs = s; b = bz[k]; } } *got = bs; return b; }
// the box: whoever can shut nothing any more does not run after him but goes to the side where nobody is yet
static int flank(Env *e, int j, const Ag *c, const short *o, const float *d, int lim, int step) { const Ag *t = &e->a[j]; int b = -1; float bs = -1e9; for (int k = 1; k < lim; k += step) { int z = o[k]; float dt = d[z]; if (dt < .7f || dt > 2.6f) continue; float me = DD(c->z, z); if (me > 4) continue; float ax = ZP[z].x - t->m.p.x, ay = ZP[z].y - t->m.p.y, l = sqrtf(ax * ax + ay * ay) + 1, s = -me * .35f - fabsf(dt - 1.3f) * .3f + (z == c->blk ? .3f : 0); float vl = len2(t->m.v) + 60; s += .5f * (ax * t->m.v.x + ay * t->m.v.y) / (l * vl);
		for (int i = 0; i < e->nc; i++) { const Ag *q = &e->a[i]; if (q == c || q->tgt != j) continue; V p = q->role == 1 && q->blk >= 0 ? ZP[q->blk] : q->m.p; float bx = p.x - t->m.p.x, by = p.y - t->m.p.y, m = sqrtf(bx * bx + by * by) + 1, co = (ax * bx + ay * by) / (l * m); if (co > .2f) s -= (co - .2f) * 1.1f; } if (s > bs) { bs = s; b = z; } } return b; }
// BxR > 0, the box: as long as nobody is close they do not run at him. Everybody takes his own side of him, BxR seconds away,
// the way there not past him. When he is shut in (or BxT seconds are over) all of them go in together.
static float biggap(Env *e, int j, const int *id, int n) { float an[MAXA]; int m = 0; for (int a = 0; a < n; a++) { V d = sub(e->a[id[a]].m.p, e->a[j].m.p); float x = atan2f(d.y, d.x); int q = m++; while (q > 0 && an[q - 1] > x) { an[q] = an[q - 1]; q--; } an[q] = x; } if (m < 2) return 6.28f; float g = an[0] + 2 * PI - an[m - 1]; for (int q = 1; q < m; q++) if (an[q] - an[q - 1] > g) g = an[q] - an[q - 1]; return g; }
static int ring(Env *e, int j, const int *id, int n) {
	Ag *t = &e->a[j]; if (n > 5) n = 5; if (n < 3) return 0; const short *o = ZO + (size_t)t->z * ZN; const float *d = ZD + (size_t)t->z * ZN; float near = 9; for (int a = 0; a < n; a++) { float q = DD(e->a[id[a]].z, t->z); if (q < near) near = q; }
	if (t->trap > e->t + 30 || t->trap < -e->t - 30) t->trap = 0; if (t->trap < 0 && -t->trap < e->t) t->trap = 0; if (t->trap < 0) return 0;
	float gap = biggap(e, j, id, n), far = 0; for (int a = 0; a < n; a++) { float q = DD(e->a[id[a]].z, t->z); if (q > far) far = q; }
	if (t->trap == 0) { if (near < BxR * .55f) return 0; t->trap = e->t + .001f; }
	if (gap < 2.5f && far < BxR * 1.7f || near < BxR * .45f || e->t - t->trap > BxT) { t->trap = -(e->t + 3.5f); return 0; }
	V c0 = sub(e->a[id[0]].m.p, t->m.p); float base = atan2f(c0.y, c0.x), S[5][5]; int Z[5][5]; for (int a = 0; a < n; a++) for (int k = 0; k < n; k++) S[a][k] = -1e9f, Z[a][k] = -1;
	int lim = 1; while (lim < ZN && d[o[lim]] < BxR * 1.5f) lim++; int st = lim / 90 + 1; for (int q = 1; q < lim; q += st) { int z = o[q]; float dt = d[z]; if (dt < BxR * .65f) continue; float an = atan2f(ZP[z].y - t->m.p.y, ZP[z].x - t->m.p.x);
		for (int a = 0; a < n; a++) { const Ag *c = &e->a[id[a]]; float me = DD(c->z, z), via = DD(c->z, t->z) + dt - me, b = -me * .45f - fabsf(dt - BxR) * .3f - (via < .5f ? (.5f - via) * 2.f : 0) + (z == c->blk ? .12f : 0); for (int k = 0; k < n; k++) { float x = fabsf(wrap(an - base - k * 2 * PI / n)), v = b - (x > .25f ? x - .25f : 0) * 1.5f; if (v > S[a][k]) { S[a][k] = v; Z[a][k] = z; } } } }
	int p[5] = { 0, 1, 2, 3, 4 }, bp[5] = { 0, 1, 2, 3, 4 }, c[5] = { 0 }; float bs = -1e9f; for (int i = 0;;) { float v = 0, w = 0; for (int a = 0; a < n; a++) { v += S[a][p[a]]; if (S[a][p[a]] < w) w = S[a][p[a]]; } v += w; if (v > bs) { bs = v; memcpy(bp, p, sizeof p); } while (i < n && c[i] >= i) c[i++] = 0; if (i >= n) break; int x = i & 1 ? c[i] : 0, y = p[x]; p[x] = p[i]; p[i] = y; c[i]++; i = 0; }
	for (int a = 0; a < n; a++) { Ag *q = &e->a[id[a]]; if (Z[a][bp[a]] < 0) return 0; q->role = 1; q->blk = Z[a][bp[a]]; } return 1; }
// BxA > 0: some chase, the others make his area smaller. His area is every place he reaches before any of them. Those who do
// not chase share it out: each takes the piece where he shuts most of it, not past him and not where a mate goes. What is
// left gets smaller all the time, and when nothing is left they all go in.
static int areaof(const Env *e, int j, const int *id, int n, short *F, float *w, int max, float *part) { const Ag *t = &e->a[j]; const short *o = ZO + (size_t)t->z * ZN; const float *d = ZD + (size_t)t->z * ZN; int lim = 1; while (lim < ZN && d[o[lim]] < 8) lim++; int st = lim / max + 1, m = 0, all = 0; float vl = len2(t->m.v) + 60;
	for (int q = st / 2; q < lim; q += st) { int z = o[q]; float dt = d[z], h = 9; all++; for (int a = 0; a < n; a++) { float x = DD(e->a[id[a]].z, z); if (x < h) h = x; } if (h <= dt || m >= max) continue; float ax = ZP[z].x - t->m.p.x, ay = ZP[z].y - t->m.p.y, l = sqrtf(ax * ax + ay * ay) + 60; F[m] = z; w[m++] = expf(-BxD * dt) * (1 + BxH * (ax * t->m.v.x + ay * t->m.v.y) / (l * vl)); } if (part) *part = all ? (float)m / all : 0; return m; }
static int squeeze(Env *e, int j, const int *id, int n, int hn) {
	Ag *t = &e->a[j]; const float *d = ZD + (size_t)t->z * ZN; short F[96]; float w[96]; int m = areaof(e, j, id, n, F, w, 90, 0); if (m < 3) return 0; int done[MAXA] = { 0 };
	for (int a = 0; a < hn; a++) { e->a[id[a]].role = 0; e->a[id[a]].blk = -1; done[a] = 1; }
	for (int a = hn; a < n; a++) { Ag *c = &e->a[id[a]]; if (DD(c->z, t->z) < BlIn) { c->role = 0; c->blk = -1; done[a] = 1; } }
	for (int k = hn; k < n; k++) { int ba = -1, bz = -1; float bs = -1e9f; for (int q = 0; q < m; q++) { int z = F[q]; float dt = d[z]; if (dt < .5f || dt > BxF) continue; const float *dz = ZD + (size_t)z * ZN; float cov = 0; for (int i = 0; i < m; i++) { float x = 1 - dz[F[i]] / BxA; if (x > 0) cov += w[i] * x; }
			for (int a = hn; a < n; a++) if (!done[a]) { const Ag *c = &e->a[id[a]]; float me = DD(c->z, z), via = DD(c->z, t->z) + dt - me, late = me - dt, v = cov - me * BxM - (late > 0 ? late * BxM : 0) - (via < .35f ? (.35f - via) * 5 : 0) + (z == c->blk ? .5f : c->blk >= 0 && DD(c->blk, z) < .5f ? .3f : 0); if (v > bs) { bs = v; ba = a; bz = z; } } }
		if (ba < 0) break; done[ba] = 1; Ag *c = &e->a[id[ba]]; c->role = 1; c->blk = bz; const float *dz = ZD + (size_t)bz * ZN; for (int i = 0; i < m; i++) { float x = 1 - dz[F[i]] / BxA; if (x > 0) w[i] *= 1 - x; } }
	for (int a = hn; a < n; a++) if (!done[a]) { e->a[id[a]].role = 0; e->a[id[a]].blk = -1; }
	return 1; }
static void roles(Env *e) {
	for (int j = e->nc; j < e->n; j++) {
		int id[MAXA], n = 0; for (int i = 0; i < e->nc; i++) if (e->a[i].tgt == j) id[n++] = i; for (int a = 0; a < n; a++) for (int b = a + 1; b < n; b++) if (DD(e->a[id[b]].z, e->a[j].z) - (e->a[id[b]].role ? 0 : .25f) < DD(e->a[id[a]].z, e->a[j].z) - (e->a[id[a]].role ? 0 : .25f)) { int t = id[a]; id[a] = id[b]; id[b] = t; }
		if (BxR > 0 && ring(e, j, id, n)) continue;
		int hn = HuN > .5f ? (int)(HuN + .5f) : n > 3 ? 2 : 1; for (int a = 0; a < n && a < hn; a++) e->a[id[a]].role = 0; if (n <= hn) { for (int a = 0; a < n; a++) e->a[id[a]].blk = -1; continue; }
		if (BxA > 0 && n > hn) { if (!squeeze(e, j, id, n, hn)) for (int a = 0; a < n; a++) { e->a[id[a]].role = 0; e->a[id[a]].blk = -1; } continue; }
		Ag *t = &e->a[j]; const short *o = ZO + (size_t)t->z * ZN; const float *d = ZD + (size_t)t->z * ZN; int E[64], ne = 0; float w[64]; float vx = t->m.v.x, vy = t->m.v.y, sp = len2(t->m.v) + 60;
		int lim = 1; while (lim < ZN && d[o[lim]] < 4.f) lim++; int step = lim / 60 + 1;
		for (int k = 1 + (step > 1 ? 1 : 0); k < lim && ne < 64; k += step) { int z = o[k]; float dt = d[z]; if (dt < 1.f) continue; float h = 9; for (int c = 0; c < e->nc; c++) { if (e->a[c].tgt == j) { int in = 0; for (int a = TrW > 0 ? 0 : hn; a < n; a++) in |= id[a] == c; if (in) continue; } float q = DD(e->a[c].z, z); if (q < h) h = q; } if (h < dt) continue; float dx = ZP[z].x - t->m.p.x, dy = ZP[z].y - t->m.p.y, r = sqrtf(dx * dx + dy * dy) + 1; E[ne] = z; w[ne] = 1 + .7f * (dx * vx + dy * vy) / (r * sp); if (HabitP) w[ne] *= 1 + 5 * HabitP(j, z); ne++; }
		float all = 0; for (int k = 0; k < ne; k++) all += w[k]; float all0 = all + .01f; int blocks = 0, there = 1;
		if (TrW > 0) { const Ag *h = &e->a[id[0]]; const float *dh = ZD + (size_t)h->z * ZN; int m = 0; for (int q = 0; q < ne; q++) if (dh[E[q]] >= d[E[q]]) { E[m] = E[q]; w[m++] = w[q]; } if (m > 2) { ne = m; all = 0; for (int q = 0; q < ne; q++) all += w[q]; } }      // what the hunter himself shuts from where he is
		for (int a = hn; a < n; a++) { Ag *c = &e->a[id[a]]; float own = DD(c->z, t->z), dx = c->m.p.x - t->m.p.x, dy = c->m.p.y - t->m.p.y, up = c->m.p.z - t->m.p.z; if (own < BlIn || ne < 3 || (HiW > 0 && up > 60 && up < 460 && dx * dx + dy * dy < 270 * 270)) { c->role = 0; c->blk = -1; continue; }
			float s; int b = place_for(e, j, c, o, d, lim, step, E, w, ne, all, .55f, &s); if (b < 0 || s < BlV) { int f = BxL > 0 && own > .8f ? flank(e, j, c, o, d, lim, step) : -1; if (f < 0) { c->role = 0; c->blk = -1; continue; } c->role = 1; c->blk = f; continue; }
			c->role = 1; c->blk = b; blocks++; there &= DD(c->z, b) < .5f; int m = 0; for (int q = 0; q < ne; q++) if (DD(b, E[q]) >= d[E[q]]) { E[m] = E[q]; w[m++] = w[q]; } ne = m; all = 0; for (int q = 0; q < ne; q++) all += w[q]; }
		if (TrW <= 0 || BxR > 0) continue; if (t->trap > e->t + 30 || t->trap < -e->t - 30) t->trap = 0;
		// trap: 0 none, > 0 since when they build it, < 0 all in until -trap
		if (t->trap < 0 && -t->trap < e->t) t->trap = 0; if (!blocks) { if (t->trap > 0) t->trap = 0; continue; } Ag *h = &e->a[id[0]]; float hd = DD(h->z, t->z); if (t->trap < 0) continue; if (t->trap == 0) t->trap = e->t + .001f;
		if (hd < TrD || there || all / all0 < .12f || e->t - t->trap > TrW) { t->trap = -(e->t + 4); continue; }
		for (int a = 0; a < hn; a++) { h = &e->a[id[a]]; if (DD(h->z, t->z) > 2.6f) continue; float s; int b = ne > 2 ? place_for(e, j, h, o, d, lim, step, E, w, ne, all, TrD, &s) : -1; if (b >= 0 && s > .1f) { h->role = 1; h->blk = b; } }
	}
	(void)BlN;
}
static int refuge(Env *e, int j) {          // hiders: a place worth running to
	Ag *t = &e->a[j]; const short *o = ZO + (size_t)t->z * ZN; const float *d = ZD + (size_t)t->z * ZN; float bs = -1e9; int b = o[1];
	for (int k = 1; k < ZN; k += 3) { int z = o[k]; float me = d[z]; if (me > 6) break; if (me < 1) continue; float he = 9; for (int i = 0; i < e->nc; i++) { float q = DD(e->a[i].z, z); if (q < he) he = q; } float l = he - me, s = he + cl(l, -3, 3) * RfA - me * RfW - (l < .35f ? 8 : 0); if (z == t->tgt) s += 1; if (TMix > .01f) { uint32_t h = (t->taste ^ (uint32_t)(ZO2(z) * 2654435761u)); h ^= h >> 15; h *= 2246822519u; h ^= h >> 13; s += TMix * (h & 1023) / 512.f; for (int q = e->nc; q < e->n; q++) if (q != j && DD(e->a[q].tgt, z) < .8f) s -= TMix; } if (s > bs) { bs = s; b = z; } }
	return b;
}
static void env_reset(Env *e, int nc, int nt, int nav, Rng *r) {
	memset(e, 0, sizeof *e); e->nc = nc; e->nt = nt; e->n = nc + nt; e->nav = nav; int b = rzone(r);
	for (int i = 0; i < e->n; i++) { Ag *a = &e->a[i]; int z = rzone(r), k = 0; if (!nav) while (k++ < 300 && (i < nc ? DD(z, b) > 3 : DD(b, z) < 3 || DD(b, z) > 8)) z = rzone(r); a->team = i >= nc; e->group[i] = nc; place(a, z, r); a->tgt = nav ? rzone(r) : 0; }
	for (int i = 0; i < nc; i++) e->group[i] = nc; if (!nav) assign(e); for (int j = nc; j < e->n; j++) if (!nav) { openings(e, j); e->a[j].tgt = refuge(e, j); }
	for (int i = 0; i < e->n; i++) e->a[i].pot = nav || i < nc ? potc(e, i) : pott(e, i);
}
static inline void loc(V d, float c, float s, float k, float m, float *o) { o[0] = cl((d.x * c + d.y * s) / k, -m, m); o[1] = cl((-d.x * s + d.y * c) / k, -m, m); }
static void observe(Env *e, int i, float *o) {
	Ag *a = &e->a[i]; Pm *m = &a->m; float c = cosf(a->yaw), s = sinf(a->yaw); memset(o, 0, NOBS * 4); V p = m->p;
	loc(m->v, c, s, 300, 3, o); o[2] = cl(m->v.z / 400, -3, 3); o[3] = len2(m->v) / 300; o[4] = m->state == ON_GROUND; o[5] = m->state == ON_LADDER; o[6] = m->ducked; o[7] = m->t - m->gsAt >= .25f; o[8] = a->side; o[9] = a->turn / 4;
	static const float CC[12] = { 1, .8660254f, .5f, 0, -.5f, -.8660254f, -1, -.8660254f, -.5f, 0, .5f, .8660254f }, SS[12] = { 0, .5f, .8660254f, 1, .8660254f, .5f, 0, -.5f, -.8660254f, -1, -.8660254f, -.5f };
	V lo = v3(-4, -4, 0), hi = v3(4, 4, 2);
	for (int k = 0; k < 12; k++) { float x = c * CC[k] - s * SS[k], y = s * CC[k] + c * SS[k]; V q = v3(p.x, p.y, p.z + 19); o[10 + k] = trace(q, v3(q.x + x * 320, q.y + y * 320, q.z), lo, hi).f; q.z = p.z + 46; o[22 + k] = trace(q, v3(q.x + x * 320, q.y + y * 320, q.z), lo, hi).f; }
	static const float FD[4] = { 48, 110, 190, 290 }, FC[3] = { 1, .64278761f, .64278761f }, FS[3] = { 0, .76604444f, -.76604444f }; lo = v3(-2, -2, 0); hi = v3(2, 2, 1);
	for (int k = 0; k < 3; k++) for (int q = 0; q < 4; q++) { float x = (c * FC[k] - s * FS[k]) * FD[q], y = (s * FC[k] + c * FS[k]) * FD[q]; V u = v3(p.x + x, p.y + y, p.z + 40); Tr t = trace(u, v3(u.x, u.y, p.z - 220), lo, hi); o[34 + k * 4 + q] = t.start ? .8f : (t.end.z - p.z) / 100; }
	if (m->state == ON_AIR) { Tr t = trace(p, v3(p.x, p.y, p.z - 5), HMN, HMX(m)); if (t.hit && !t.start && t.n.z > .05f && t.n.z < .7f) { loc(t.n, c, s, 1, 1, o + 46); o[48] = t.n.z; } }
	int g; V Wy[4]; ways(e, i, Wy, &g); V G = e->nav || i >= e->nc ? Wy[2] : e->a[a->tgt].m.p, W1 = Wy[0], W2 = Wy[1];
	loc(sub(W1, p), c, s, 200, 2, o + 49); o[51] = cl((W1.z - p.z) / 150, -2, 2); o[52] = cl(len2(sub(W1, p)) / 300, 0, 3); loc(sub(W2, p), c, s, 200, 3, o + 53); o[55] = cl((W2.z - p.z) / 150, -3, 3); o[56] = cl(len2(sub(W2, p)) / 300, 0, 3);
	o[57] = cl(DD(a->z, g) / 4, 0, 2.5f); o[58] = i >= e->nc;
	int bi = 0;
	if (Wy[3].z > -9000) { loc(sub(Wy[3], p), c, s, 200, 2, o + 59); o[61] = cl((Wy[3].z - p.z) / 300, -1, 2); } else if (0) { Br *q = B + LadB[bi]; loc(v3((q->lo.x + q->hi.x) * .5f - p.x, (q->lo.y + q->hi.y) * .5f - p.y, 0), c, s, 200, 2, o + 59); o[61] = cl((q->hi.z - p.z) / 300, -1, 2); }
	if (e->nav) { loc(sub(G, p), c, s, 300, 4, o + 62); o[64] = cl((G.z - p.z) / 150, -3, 3); o[67] = o[57]; o[68] = 1; o[69] = 1; return; }
	int isT = i >= e->nc, f = isT ? 0 : e->nc, l = isT ? e->nc : e->n; int id[3] = { -1, -1, -1 }; float dd[3] = { 1e9, 1e9, 1e9 };
	for (int k = f; k < l; k++) { float d = isT ? DD(e->a[k].z, a->z) : k == a->tgt ? -1 : DD(a->z, e->a[k].z); for (int q = 0; q < 3; q++) if (d < dd[q]) { for (int w = 2; w > q; w--) { dd[w] = dd[w - 1]; id[w] = id[w - 1]; } dd[q] = d; id[q] = k; break; } }
	for (int q = 0; q < 3; q++) if (id[q] >= 0) { Ag *b = &e->a[id[q]]; float *O = o + 62 + q * 8; loc(sub(b->m.p, p), c, s, 300, 4, O); O[2] = cl((b->m.p.z - p.z) / 150, -3, 3); loc(b->m.v, c, s, 300, 3, O + 3); O[5] = cl((isT ? DD(b->z, a->z) : DD(a->z, b->z)) / 4, 0, 2.5f); O[6] = b->m.state == ON_GROUND; O[7] = 1; }
	id[0] = id[1] = -1; dd[0] = dd[1] = 1e9; f = isT ? e->nc : 0; l = isT ? e->n : e->nc; int same = 0, first = 1;
	for (int k = f; k < l; k++) if (k != i) { float d = isT ? DD(a->z, e->a[k].z) : DD(e->a[k].z, e->a[a->tgt].z) + (e->a[k].tgt != a->tgt ? 20 : 0); if (!isT && e->a[k].tgt == a->tgt) { same++; if (d < DD(a->z, e->a[a->tgt].z)) first = 0; } if (d < dd[0]) { dd[1] = dd[0]; id[1] = id[0]; dd[0] = d; id[0] = k; } else if (d < dd[1]) { dd[1] = d; id[1] = k; } }
	for (int q = 0; q < 2; q++) if (id[q] >= 0) { Ag *b = &e->a[id[q]]; float *O = o + 86 + q * 6; loc(sub(b->m.p, p), c, s, 300, 4, O); O[2] = cl((b->m.p.z - p.z) / 150, -3, 3); loc(b->m.v, c, s, 300, 3, O + 3); O[5] = 1; }
	const float *L = e->lead[isT ? i : a->tgt]; for (int k = 0; k < 8; k++) { float x = (a->yaw + k * PI / 4 + PI) / (2 * PI) * 8 - .5f; x -= floorf(x / 8) * 8; int q = (int)x; float w = x - q; o[98 + k] = (L[q & 7] * (1 - w) + L[(q + 1) & 7] * w) / 2; }
	o[106] = first; o[107] = same / 3.f;
}
// all of them do one decision (4 ticks); rewards and who begins anew
static void env_step(Env *e, const int (*act)[4], float *rw, char *done, Rng *r, Stat *st) {
	for (int i = 0; i < e->n; i++) { rw[i] = 0; done[i] = 0; } V WW[MAXA][4]; for (int i = 0; i < e->n; i++) { int g; ways(e, i, WW[i], &g); }
	for (int k = 0; k < SKIP; k++) for (int i = 0; i < e->n; i++) { Ag *a = &e->a[i]; Pm *m = &a->m; float v0 = len2(m->v); int g0 = m->state; Keys K = hands(m, a->yaw, &a->side, WW[i], act[i]); a->turn = K.turn; a->yaw += K.turn * (PI / 180); tick(m, a->yaw, ladpitch(m), K.f, K.s, K.j, K.d, K.g); a->cd -= DT;
		float lost = v0 - len2(m->v); if (lost > 55 && v0 > 150 && g0 != ON_LADDER && m->state != ON_LADDER && !(g0 == ON_GROUND && m->state == ON_AIR)) { rw[i] -= .25f; st->bump++; }
		if (m->fell < -620) { rw[i] -= .6f; st->falls++; } m->fell = 0; }
	e->t += SKIP * DT;
	for (int i = 0; i < e->n; i++) { Ag *a = &e->a[i]; newzone(a, goalof(e->a, e->nav ? 0 : e->nc, i)); a->lastgood = a->z; st->steps++; st->speed += len2(a->m.v); a->life += SKIP * DT;
		if (a->yaw > PI) a->yaw -= 2 * PI; if (a->yaw < -PI) a->yaw += 2 * PI; if (a->m.water) rw[i] -= .03f; if (len(sub(a->m.p, a->sp)) > 60) { a->sp = a->m.p; a->still = 0; } else a->still++;
		if (a->m.p.z < -600 || a->m.p.z > 400 || a->still > 32 * 6) { rw[i] -= 1; done[i] = 2; } }
	if (e->nav) { for (int i = 0; i < e->n; i++) { Ag *a = &e->a[i]; if (done[i]) { place(a, rzone(r), r); a->tgt = rzone(r); a->pot = potc(e, i); continue; } float q = potc(e, i); rw[i] += (a->pot - q) * .5f - .01f; a->pot = q; if (q < .35f) { rw[i] += 1; st->reach++; st->reachT += a->life; a->life = 0; a->tgt = rzone(r); a->pot = potc(e, i); } } return; }
	// knives: within reach and roughly in view, twice
	for (int i = 0; i < e->nc; i++) { Ag *a = &e->a[i]; if (done[i] || a->cd > 0) continue; for (int j = e->nc; j < e->n; j++) { Ag *b = &e->a[j]; if (done[j]) continue; V d = sub(b->m.p, a->m.p); float h = len2(d); if (h > 64 || fabsf(d.z) > 66) continue; Tr t = trace(v3(a->m.p.x, a->m.p.y, a->m.p.z + 60), v3(b->m.p.x, b->m.p.y, b->m.p.z + 40), v3(-1, -1, -1), v3(1, 1, 1)); if (t.f < 1) continue;
			a->cd = .5f; b->hits++; rw[i] += 1; rw[j] -= 1; if (b->hits < 2) break; done[j] = 1; rw[j] -= 5; rw[i] += 3; int hlp = 0; for (int k = 0; k < e->nc; k++) if (e->a[k].tgt == j) { rw[k] += 4; if (k != i && DD(e->a[k].z, b->z) < 1.5f) hlp = 1; } st->catches++; st->caughtBy2 += hlp; break; } }
	for (int j = e->nc; j < e->n; j++) { if (done[j]) { Ag *b = &e->a[j]; st->lifes++; st->lifeSum += b->life; int z, k = 0; float m; do { z = rzone(r); m = 99; for (int i = 0; i < e->nc; i++) { float q = DD(e->a[i].z, z); if (q < m) m = q; } } while (k++ < 300 && (m < 2.5f || m > 7)); place(b, z, r); } }
	for (int i = 0; i < e->nc; i++) if (done[i]) place(&e->a[i], rzone(r), r);
	int re = e->t >= e->plan; for (int j = e->nc; j < e->n; j++) if (done[j]) re = 1; int ot[MAXA]; for (int i = 0; i < e->nc; i++) ot[i] = e->a[i].tgt; if (re) { assign(e); e->plan = e->t + .4f; }
	for (int j = e->nc; j < e->n; j++) { openings(e, j); if (re || done[j]) e->a[j].tgt = refuge(e, j); }
	for (int i = 0; i < e->n; i++) { Ag *a = &e->a[i]; float q = i < e->nc ? potc(e, i) : pott(e, i); if (i < e->nc) { int nw = done[i] || done[ot[i]] || ot[i] != a->tgt; if (!nw) rw[i] += (a->pot - q) * .35f * Shape; rw[i] -= .008f; } else { if (!done[i]) rw[i] += (q - a->pot) * .3f * Shape + .01f; } a->pot = q; }
}
