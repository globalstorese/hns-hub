// queue_brick-world2 as the game's player sees it: brushes only, a box swept through them. Reads the .bsp itself.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <stdint.h>
typedef struct { float x, y, z; } V;
static inline V v3(float x, float y, float z) { V r = { x, y, z }; return r; }
static inline V add(V a, V b) { return v3(a.x + b.x, a.y + b.y, a.z + b.z); }
static inline V sub(V a, V b) { return v3(a.x - b.x, a.y - b.y, a.z - b.z); }
static inline V mul(V a, float k) { return v3(a.x * k, a.y * k, a.z * k); }
static inline float dot(V a, V b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static inline float len(V a) { return sqrtf(dot(a, a)); }
static inline float len2(V a) { return sqrtf(a.x * a.x + a.y * a.y); }
#define MAXBR 1600
#define MAXSD 16000
typedef struct { V n; float d; } Pl;
typedef struct { V lo, hi; int first, count, contents; } Br;
static Br B[MAXBR]; static Pl S[MAXSD]; static int BN, SN;
#define GX 21
#define GY 22
#define GZ 7
#define CELL 128.f
static V WLO = { -1240, -1816, -600 };
static int CellAt[GX * GY * GZ + 1]; static short *CellBr;
static int LadB[64], LadN, WatB[8], WatN;
#define SOLIDS (1 | 2 | 8 | 0x10000 | 0x4000)
#ifdef BUILTIN
#include "world_data.h"
static int bsp_load(const char *path) { (void)path; BN = W_BN; SN = W_SN; LadN = W_LN; WatN = W_WN; memcpy(B, W_B, sizeof(Br) * BN); memcpy(S, W_S, sizeof(Pl) * SN); memcpy(CellAt, W_C, sizeof CellAt); CellBr = (short *)W_I; memcpy(LadB, W_L, sizeof LadB); memcpy(WatB, W_W, sizeof WatB); return BN; }
#else
static int bsp_load(const char *path) {
	FILE *f = fopen(path, "rb"); if (!f) return 0; fseek(f, 0, SEEK_END); long n = ftell(f); rewind(f); unsigned char *d = malloc(n); if (fread(d, 1, n, f) != (size_t)n) return 0; fclose(f);
	int *h = (int *)(d + 8);
	#define LU(i) (d + h[4 * (i)])
	#define LL(i) (h[4 * (i) + 1])
	float *pl = (float *)LU(1); int *br = (int *)LU(18); unsigned char *sd = LU(19), *nodes = LU(5), *leafs = LU(10); unsigned short *lb = (unsigned short *)LU(17); int *mod = (int *)LU(14);
	char *use = calloc(LL(18) / 12, 1);
	int models[] = { 0, 3 };                     // the world and the map's own func_brush; the arena above is out of reach
	for (int m = 0; m < 2; m++) { int st[4096], sn = 0; st[sn++] = mod[models[m] * 12 + 9]; while (sn) { int k = st[--sn]; if (k < 0) { unsigned char *l = leafs + 32 * (-1 - k); int a = *(unsigned short *)(l + 24), c = *(unsigned short *)(l + 26); for (int i = 0; i < c; i++) use[lb[a + i]] = 1; } else { int *c = (int *)(nodes + 32 * k + 4); st[sn++] = c[0]; st[sn++] = c[1]; } } }
	BN = SN = LadN = WatN = 0;
	for (int i = 0; i < LL(18) / 12; i++) {
		if (!use[i]) continue; int a = br[i * 3], c = br[i * 3 + 1], co = br[i * 3 + 2]; if (!(co & (SOLIDS | 0x20))) continue;
		Br q; q.lo = v3(-1e9, -1e9, -1e9); q.hi = v3(1e9, 1e9, 1e9); q.first = SN; q.count = 0; q.contents = co; int s0 = SN;
		for (int k = 0; k < c; k++) { float *p = pl + 5 * *(unsigned short *)(sd + 8 * (a + k)); V nn = { p[0], p[1], p[2] }; float D = p[3];
			if (nn.x > .9999f) q.hi.x = fminf(q.hi.x, D); else if (nn.x < -.9999f) q.lo.x = fmaxf(q.lo.x, -D); else if (nn.y > .9999f) q.hi.y = fminf(q.hi.y, D); else if (nn.y < -.9999f) q.lo.y = fmaxf(q.lo.y, -D); else if (nn.z > .9999f) q.hi.z = fminf(q.hi.z, D); else if (nn.z < -.9999f) q.lo.z = fmaxf(q.lo.z, -D);
			S[SN++] = (Pl){ nn, D }; q.count++; }
		if (q.hi.x < WLO.x || q.lo.x > WLO.x + GX * CELL || q.hi.y < WLO.y || q.lo.y > WLO.y + GY * CELL || q.hi.z < WLO.z || q.lo.z > WLO.z + GZ * CELL) { SN = s0; continue; }
		if (co & 0x20) { WatB[WatN++] = BN; } if (co & 0x20000000) LadB[LadN++] = BN; B[BN++] = q; }
	int tot = 0; CellBr = NULL;
	for (int pass = 0; pass < 2; pass++) { tot = 0; for (int z = 0; z < GZ; z++) for (int y = 0; y < GY; y++) for (int x = 0; x < GX; x++) { int c = x + GX * (y + GY * z); if (pass) CellAt[c] = tot; V lo = v3(WLO.x + x * CELL - 1, WLO.y + y * CELL - 1, WLO.z + z * CELL - 1), hi = v3(lo.x + CELL + 2, lo.y + CELL + 2, lo.z + CELL + 2);
		for (int i = 0; i < BN; i++) if ((B[i].contents & SOLIDS) && B[i].lo.x <= hi.x && B[i].hi.x >= lo.x && B[i].lo.y <= hi.y && B[i].hi.y >= lo.y && B[i].lo.z <= hi.z && B[i].hi.z >= lo.z) { if (pass) CellBr[tot] = i; tot++; } } if (!pass) CellBr = malloc(tot * 2); else CellAt[GX * GY * GZ] = tot; }
	free(use); free(d); return BN;
}
#endif
typedef struct { float f; V n, end; int start, hit, br; } Tr;
#ifdef __wasm__
#define THREAD
#else
#define THREAD __thread
#endif
#define EPS 0.03125f
static inline int ci(float v, float lo, int m) { int i = (int)((v - lo) / CELL); return i < 0 ? 0 : i >= m ? m - 1 : i; }
static inline void clip(const Br *b, int bi, V a, V d, V mn, V mx, Tr *t) {
	float en = -1, le = 1; int so = 0, ge = 0; V nn = { 0, 0, 0 };
	const Pl *s = S + b->first;
	for (int i = 0; i < b->count; i++) { V n = s[i].n; float D = s[i].d - (n.x < 0 ? n.x * mx.x : n.x * mn.x) - (n.y < 0 ? n.y * mx.y : n.y * mn.y) - (n.z < 0 ? n.z * mx.z : n.z * mn.z);
		float d1 = dot(a, n) - D, d2 = d1 + dot(d, n); if (d1 > 0) so = 1; if (d2 > 0) ge = 1;
		if (d1 > 0 && (d2 >= EPS || d2 >= d1)) return; if (d1 <= 0 && d2 <= 0) continue;
		if (d1 > d2) { float f = (d1 - EPS) / (d1 - d2); if (f < 0) f = 0; if (f > en) { en = f; nn = n; } } else { float f = (d1 + EPS) / (d1 - d2); if (f > 1) f = 1; if (f < le) le = f; } }
	if (!so) { t->start = 1; if (!ge) { t->f = 0; t->hit = 1; } return; }
	if (en < le && en > -1 && en < t->f) { t->f = en < 0 ? 0 : en; t->n = nn; t->hit = 1; t->br = bi; }
}
static THREAD unsigned Mark[MAXBR], MarkN;
static Tr trace(V a, V b, V mn, V mx) {
	Tr t = { 1, { 0, 0, 0 }, b, 0, 0, -1 }; V d = sub(b, a);
	V lo = v3(fminf(a.x, b.x) + mn.x - 1, fminf(a.y, b.y) + mn.y - 1, fminf(a.z, b.z) + mn.z - 1), hi = v3(fmaxf(a.x, b.x) + mx.x + 1, fmaxf(a.y, b.y) + mx.y + 1, fmaxf(a.z, b.z) + mx.z + 1);
	int x0 = ci(lo.x, WLO.x, GX), x1 = ci(hi.x, WLO.x, GX), y0 = ci(lo.y, WLO.y, GY), y1 = ci(hi.y, WLO.y, GY), z0 = ci(lo.z, WLO.z, GZ), z1 = ci(hi.z, WLO.z, GZ);
	unsigned m = ++MarkN;
	for (int z = z0; z <= z1; z++) for (int y = y0; y <= y1; y++) for (int x = x0; x <= x1; x++) { int c = x + GX * (y + GY * z); for (int k = CellAt[c]; k < CellAt[c + 1]; k++) { int i = CellBr[k]; if (Mark[i] == m) continue; Mark[i] = m; const Br *q = B + i; if (q->lo.x > hi.x || q->hi.x < lo.x || q->lo.y > hi.y || q->hi.y < lo.y || q->lo.z > hi.z || q->hi.z < lo.z) continue; clip(q, i, a, d, mn, mx, &t); } }
	t.end = add(a, mul(d, t.f)); return t;
}
