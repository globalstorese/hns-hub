// the server side of the planner: real players and bots in, keys out
#include "env.h"
#include "plan.h"
#define MC 66
typedef struct { Ag a; Mem m; int on, act[4], prevLad; float seen, next; int tick, tgt; } Man;
static Man P[MC]; static int Loaded; static float Now, AsAt[MC]; static Rng R = { 0x9E3779B97F4A7C15ull };
int kp_load(const char *p) { if (!Loaded) { bsp_load(0); Loaded = nav_load(p); if (!Loaded) { char q[600]; snprintf(q, sizeof q, "csgo/%s", p); Loaded = nav_load(q); } } memset(P, 0, sizeof P); return Loaded; }
void kp_gone(int c) { if (c > 0 && c < MC) P[c].on = 0; }
void kp_state(int c, int team, const float *p, const float *v, float yaw, int fl, const float *ln, float t) {
	if (c < 1 || c >= MC || !Loaded) return; Man *q = P + c; Ag *a = &q->a; Pm *m = &a->m; if (!q->on || a->team != team || t - q->seen > .5f || t < q->seen) { memset(q, 0, sizeof *q); q->on = 1; a->side = 1; m->gsAt = -9; m->ladOff = -9; a->team = team; q->tgt = -1; a->z = -1; }
	V np = v3(p[0], p[1], p[2]); if (len(sub(np, m->p)) > 200) { q->m.has = 0; q->tgt = -1; } m->p = np; m->v = v3(v[0], v[1], v[2]); m->t = t; if (m->gsAt > t) m->gsAt = t - 9; if (m->ladOff > t + 1) m->ladOff = t - 9; a->yaw = wrap(yaw * PI / 180); Now = q->seen = t;
	m->state = fl & 2 ? ON_LADDER : fl & 1 ? ON_GROUND : ON_AIR; if (fl & 2) m->ln = v3(ln[0], ln[1], ln[2]); m->ducked = !!(fl & 4); m->duck = m->ducked ? 1 : 0; m->held = !!(fl & 8); if (q->tick++ % 4 == 0 || a->z < 0) { int z = zone_at(np); if (z >= 0) a->z = z; } }
static int fresh(int c) { return P[c].on && Now - P[c].seen < .15f && P[c].a.z >= 0; }
static Env E; static int Id[MAXA], Slot[MC];
static int gather(int c) {               // everybody who plays, the ones near him first when there are more than ten
	int T = P[c].a.team; int ids[2][MC], n[2] = { 0 }; for (int i = 1; i < MC; i++) { Slot[i] = -1; if (fresh(i)) ids[P[i].a.team][n[P[i].a.team]++] = i; } if (!n[0] || !n[1]) return 0;
	for (int k = 0; k < 2; k++) if (n[k] > 5) { for (int i = 0; i < 5; i++) for (int j = i + 1; j < n[k]; j++) { float a = ids[k][i] == c ? -1 : DD(P[c].a.z, P[ids[k][i]].a.z), b = ids[k][j] == c ? -1 : DD(P[c].a.z, P[ids[k][j]].a.z); if (b < a) { int x = ids[k][i]; ids[k][i] = ids[k][j]; ids[k][j] = x; } } n[k] = 5; }
	(void)T; E.nc = n[0]; E.nt = n[1]; E.n = n[0] + n[1]; E.nav = 0; int s = 0; for (int k = 0; k < 2; k++) for (int i = 0; i < n[k]; i++) { Id[s] = ids[k][i]; Slot[ids[k][i]] = s; E.a[s] = P[ids[k][i]].a; s++; } return 1; }
int kp_run(int c, int every, int n, float *o) {
	if (c < 1 || c >= MC || !Loaded || !fresh(c)) return 0; Man *q = P + c; int think = !q->m.has || q->tick % (every * SKIP) == (c * 3) % (every * SKIP);
	static V W[MC][4]; if (think || q->tick % SKIP == 0) { if (!gather(c)) { q->m.has = 0; return 0; } int s = Slot[c]; if (s < 0) return 0;
		if (q->a.team == 0) { for (int i = 0; i < E.nc; i++) { int t = P[Id[i]].tgt; E.group[i] = t > 0 && Slot[t] >= E.nc ? Slot[t] : -1; } if (q->tgt < 1 || !fresh(q->tgt) || Slot[q->tgt] < E.nc || Now > AsAt[c]) { assign(&E); q->tgt = Id[E.group[s]]; AsAt[c] = Now + .35f; } E.a[s].tgt = Slot[q->tgt]; }
		else { E.a[s].tgt = q->a.tgt; if (Now > AsAt[c] || !q->m.has || DD(q->a.z, q->a.tgt) < .3f || AsAt[c] > Now + 2) { q->a.tgt = E.a[s].tgt = refuge(&E, s); AsAt[c] = Now + .3f; } }
		if (think) { plan(&E, s, &R, q->act, &q->m, n < 4 ? 4 : n > 200 ? 200 : n, every); q->next = 0; } int g; ways(&E, s, W[c], &g); }
	if (!think && q->tick % SKIP == (c * 3) % SKIP) { q->next++; memcpy(q->act, q->next < q->m.sw ? q->m.c0 : q->m.c1, 16); }
	Keys K = hands(&q->a.m, q->a.yaw, &q->a.side, W[c], q->act); if (K.j && q->prevLad && q->a.m.state == ON_LADDER) q->a.m.ladOff = Now + .2f; q->prevLad = q->a.m.state == ON_LADDER; if (K.g && q->a.m.state == ON_GROUND && Now - q->a.m.gsAt >= .25f) q->a.m.gsAt = Now; else K.g = 0;
	o[0] = K.turn; o[1] = K.f; o[2] = K.s; o[3] = K.j; o[4] = K.d; o[5] = K.g; o[6] = q->a.m.state == ON_LADDER ? -40 : 0; o[7] = q->a.team == 0 ? q->tgt : 0; return 1; }
int kp_info(int c, float *o) { if (c < 1 || c >= MC) return 0; Man *q = P + c; o[0] = q->a.z; o[1] = q->act[0]; o[2] = q->act[1]; o[3] = q->act[2]; o[4] = q->m.s; o[5] = q->a.team ? q->a.tgt : q->tgt; if (Loaded && q->a.team && q->a.tgt >= 0) { V g = ZP[q->a.tgt]; o[6] = g.x; o[7] = g.y; } return q->on; }
