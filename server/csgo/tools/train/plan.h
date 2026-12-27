// the planner that plays: keeps its best plan and looks for a better one
typedef struct { int c0[4], c1[4], sw, has; float s; } Mem;
static float bumps_(float v0, float v1, int g0, int g1) { return v0 - v1 > 55 && v0 > 150 && g0 != ON_LADDER && g1 != ON_LADDER && !(g0 == ON_GROUND && g1 == ON_AIR); }
typedef struct { int n; const Pm *m[MAXA]; float w; } Foes;
static float PWv = .0012f, PWb = .22f, PWt = .35f; static int HOR = 26;
static float proll(const Ag *a, const int *c0, const int *c1, int sw, const V *W, int g, const Pm *en, const Foes *fo, float worst) {
	Pm m = a->m; float yaw = a->yaw, bad = 0, early = 0; int side = a->side, z = a->z; (void)worst;
	for (int k = 0; k < HOR; k++) { const int *c = k < sw ? c0 : c1; for (int q = 0; q < SKIP; q++) { float v0 = len2(m.v); int g0 = m.state; Keys K = hands(&m, yaw, &side, W, c); yaw += K.turn * PI / 180; if (yaw > PI) yaw -= 2 * PI; if (yaw < -PI) yaw += 2 * PI; tick(&m, yaw, m.state == ON_LADDER ? -.7f : 0, K.f, K.s, K.j, K.d, K.g); if (bumps_(v0, len2(m.v), g0, m.state)) bad += PWb * (1 - k * .6f / HOR); if (m.fell < -620) bad += .5f; m.fell = 0; }
		if (m.water) bad += .05f; if (k % 3 == 2 || en) { int zz = zone_at(m.p); if (zz >= 0) z = zz; }
		if (en) { V d = sub(add(en->p, mul(v3(en->v.x, en->v.y, 0), (k + 1) * SKIP * DT * .8f)), m.p); if (len2(d) < 52 && fabsf(d.z) < 60) { early = (HOR - k) * SKIP * DT * 1.6f + .5f; break; } }
		else if (fo && fo->n) { for (int i = 0; i < fo->n; i++) { const Pm *f = fo->m[i]; float t = (k + 1) * SKIP * DT; V d = sub(m.p, add(f->p, mul(v3(f->v.x, f->v.y, 0), t * .7f))); float r = len2(d) + fabsf(d.z) * .7f - t * 60; if (r < 150) bad += fo->w * (150 - (r < 0 ? 0 : r)) / 150 * (1 - k * .5f / HOR); } }
		else if (z == g && len2(sub(m.p, ZP[g])) < 90) { early = (HOR - k) * SKIP * DT * 1.2f; break; } }
	{ int zz = zone_at(m.p); if (zz >= 0) z = zz; } float pt = tpot(&m, z, g); if (en) { V d = sub(add(en->p, mul(v3(en->v.x, en->v.y, 0), HOR * SKIP * DT * .6f)), m.p); float q = len2(d) / 260 + fabsf(d.z) / 120; if (q < 1.3f && q < pt) pt = q; }
	float s = -pt + early - bad + PWv * len2(m.v); if (fo && fo->n) { float mn = 3; for (int i = 0; i < fo->n; i++) { const Pm *f = fo->m[i]; int fz = zone_at(f->p); if (fz >= 0) { float q = DD(fz, z); if (q < mn) mn = q; } } s = -pt * PWt - bad + PWv * len2(m.v) + mn * .5f; } return s; }
static void plan(const Env *e, int i, Rng *r, int *act, Mem *mm, int N, int step) {
	const Ag *a = &e->a[i]; V W[4]; int g; ways(e, i, W, &g); const Pm *en = !e->nav && i < e->nc ? &e->a[a->tgt].m : 0; Foes fo = { 0 }; if (!e->nav && i >= e->nc) { fo.w = .12f; for (int k = 0; k < e->nc; k++) if (len2(sub(e->a[k].m.p, a->m.p)) < 1100) fo.m[fo.n++] = &e->a[k].m; }
	float bs = -1e9; Mem best = { 0 }; int lad = W[3].z > -9000;
	for (int n = 0; n < N; n++) { Mem q = { 0 }; float u = rnd(r);
		if (n == 0 && mm->has) { q = *mm; q.sw -= step; if (q.sw <= 0) { memcpy(q.c0, q.c1, 16); q.sw = HOR; } }
		else if (n < 5) { q.c0[1] = n % 3 == 0 ? 1 : n % 3 == 1 ? 2 : 0; q.c0[2] = n < 3 ? 3 : n == 3 ? 0 : 1; memcpy(q.c1, q.c0, 16); q.sw = HOR; }
		else if (mm->has && u < .4f) { q = best; if (!best.has) q = *mm; float w = rnd(r); if (w < .3f) q.c0[0] = (int)(rnd(r) * 7); else if (w < .45f) q.c0[1] = (int)(rnd(r) * 3); else if (w < .6f) q.c0[2] = (int)(rnd(r) * 5); else if (w < .75f) q.sw = 1 + (int)(rnd(r) * 14); else if (w < .9f) q.c1[0] = rnd(r) < .5f ? (int)(rnd(r) * 7) : 8 + (int)(rnd(r) * 2); else q.c1[2] = (int)(rnd(r) * 4); }
		else { u = rnd(r); q.c0[0] = u < .5f ? (int)(rnd(r) * 7) : u < .53f ? 7 : u < .7f ? 8 : u < .85f || !lad ? 9 : 10; q.c0[1] = (int)(rnd(r) * 3); u = rnd(r); q.c0[2] = u < .22f ? 0 : u < .45f ? 1 : u < .65f ? 2 : u < .92f ? 3 : 4; q.sw = 1 + (int)(rnd(r) * 12); memcpy(q.c1, q.c0, 16); u = rnd(r); q.c1[0] = u < .55f ? 0 : u < .8f ? 8 : u < .95f || !lad ? 9 : 10; if (rnd(r) < .4f) q.c1[1] = (int)(rnd(r) * 3); if (rnd(r) < .4f) q.c1[2] = (int)(rnd(r) * 4); if (lad && n < 9) { q.c0[0] = q.c1[0] = 10; q.c0[2] = n & 1; q.c1[2] = 0; if (n > 7) { q.c0[0] = 0; q.c0[1] = 1; } } }
		q.has = 1; q.s = proll(a, q.c0, q.c1, q.sw, W, g, en, fo.n ? &fo : 0, bs) + (n == 0 && mm->has ? .02f : 0); if (q.s > bs) { bs = q.s; best = q; } }
	*mm = best; memcpy(act, best.c0, 16); }
