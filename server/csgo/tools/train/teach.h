// the teacher: plays many short plans forward in the copied movement and takes the first move of the best
#define THOR 26
typedef struct { signed char fam, tgt, side, jm, w; float off, rate; } Plan;  // fam 0 run, 1 strafe, 2 ladder
typedef struct { Plan p; int has; } Mem;
static inline float wrap(float a) { while (a > PI) a -= 2 * PI; while (a < -PI) a += 2 * PI; return a; }
static int nturn(float deg) { int b = 0; float bd = 1e9; for (int i = 0; i < 9; i++) { float d = fabsf(TURN[i] - deg); if (d < bd) { bd = d; b = i; } } return b; }
static void ctl(const Pm *m, float yaw, Plan *p, const V *W, int k, int *a) {
	if (p->fam == 2 && m->p.z < W[3].z + 8 && m->state != ON_LADDER) { float ly = atan2f(W[3].y - m->p.y, W[3].x - m->p.x); a[0] = nturn(wrap(ly - yaw) * 180 / PI / SKIP); a[1] = 1; a[2] = p->jm == 1 && m->state == ON_GROUND && len2(sub(W[3], m->p)) < 150 && len2(m->v) > 150; a[3] = 0; return; }
	float th = atan2f(W[p->tgt].y - m->p.y, W[p->tgt].x - m->p.x) + (k < 9 ? p->off * (1 - k / 9.f) : 0), v = len2(m->v); a[2] = 0; a[3] = 0; int gr = m->state == ON_GROUND;
	if (m->state == ON_LADDER) { float fy = atan2f(-m->ln.y, -m->ln.x); a[0] = nturn(wrap(fy - yaw) * 180 / PI / SKIP); a[1] = 1; if (p->jm == 1 && p->fam != 2) a[2] = 1; return; }
	int can = m->t - m->gsAt >= .25f - SKIP * DT * .5f;
	if (p->jm == 1) a[2] = gr && !m->held; else if (p->jm == 2) { if (gr && v > 130) a[3] = 2; } else if (p->jm == 3) { if (gr && v > 130) { if (can) a[3] = 2; else a[2] = !m->held; } } else if (p->jm == 4) { a[2] = gr && !m->held; if (!gr) a[3] = 1; }
	if (p->jm == 1 && gr && v < 170 && k > 0) a[2] = 0; if (p->jm && !gr && k > 0 && m->v.z < -80 && !a[3] && p->jm != 1) a[3] = 2;
	if (p->fam == 0 || (gr && v < 170)) { a[0] = nturn(wrap(th - yaw) * 180 / PI / SKIP); a[1] = gr || v < 60 ? 1 : 0; if (!gr) { float dv = wrap(th - atan2f(m->v.y, m->v.x)); if (fabsf(dv) > .1f) a[1] = dv > 0 ? 2 : 3; } return; }
	float va = atan2f(m->v.y, m->v.x), dv = wrap(va - th); float w = p->w * PI / 180; if (dv * p->side > w) p->side = -p->side; float vy = wrap(yaw - va) * 180 / PI; // the view a little ahead of the way he goes
	float t = p->side * p->rate; float lead = vy * p->side; if (lead > 25) t = p->side * .3f; else if (lead < -12) t = p->side * 4; a[0] = nturn(t); a[1] = gr ? (p->side > 0 ? 4 : 5) : (p->side > 0 ? 2 : 3); }
static float roll(const Ag *a, Plan *pp, const V *W, int g, int *first, const Pm *en) {
	Pm m = a->m; float yaw = a->yaw, bad = 0; Plan p = *pp; int z = a->z; float early = 0; 
	for (int k = 0; k < THOR; k++) { int c[4]; ctl(&m, yaw, &p, W, k, c); if (!k) memcpy(first, c, 16); float t = TURN[c[0]];
		for (int q = 0; q < SKIP; q++) { float v0 = len2(m.v); int g0 = m.state; yaw += t * PI / 180; tick(&m, yaw, m.state == ON_LADDER ? -.7f : 0, MF[c[1]], MS[c[1]], c[2] && !m.held, c[3] == 1, c[3] == 2 && q == 0); float l = v0 - len2(m.v); if (l > 55 && v0 > 150 && g0 != ON_LADDER && m.state != ON_LADDER && !(g0 == ON_GROUND && m.state == ON_AIR)) bad += .22f * (1 - k * .6f / THOR); if (m.fell < -620) bad += .5f; m.fell = 0; }
		if (k == 0) { Pm keep = m; (void)keep; } if (m.water) bad += .05f; if (yaw > PI) yaw -= 2 * PI; if (yaw < -PI) yaw += 2 * PI;
		int zz = zone_at(m.p); if (zz >= 0) z = zz; if (en) { V d = sub(add(en->p, mul(v3(en->v.x, en->v.y, 0), (k + 1) * SKIP * DT * .8f)), m.p); if (len2(d) < 52 && fabsf(d.z) < 60) { early = (THOR - k) * SKIP * DT * 1.6f + .5f; break; } } else if (z == g && len2(sub(m.p, ZP[g])) < 90) { early = (THOR - k) * SKIP * DT * 1.2f; break; } }
	pp->side = pp->side; float pt = tpot(&m, z, g); if (en) { V d = sub(add(en->p, mul(v3(en->v.x, en->v.y, 0), THOR * SKIP * DT * .6f)), m.p); float q = len2(d) / 260 + fabsf(d.z) / 120; if (q < 1.3f && q < pt) pt = q; } float s = -pt + early - bad + .0012f * len2(m.v); return s; }
static void teach(const Ag *a, int g, V G, const Pm *en, Mem *mem, Rng *r, int *act, int N) {
	int z = a->z, w1 = -1, w2 = -1; V p = a->m.p; for (int k = 0; k < 14 && z != g; k++) { z = ZH[(size_t)z * ZN + g]; float d = len2(sub(ZP[z], p)) + fabsf(ZP[z].z - p.z); if (w1 < 0 && d > 110) w1 = z; else if (w1 >= 0 && d > 260) { w2 = z; break; } }
	V W[4] = { w1 < 0 ? G : ZP[w1], w2 < 0 ? G : ZP[w2], G, v3(0, 0, -9999) }; { int h = a->z, prev = h; float bl = 1e9; for (int k = 0; k < 6 && h != g; k++) { prev = h; h = ZH[(size_t)h * ZN + g]; if (ZP[h].z > ZP[prev].z + 70) { for (int q = 0; q < LadN; q++) { Br *l = B + LadB[q]; float cx = (l->lo.x + l->hi.x) * .5f, cy = (l->lo.y + l->hi.y) * .5f; if (l->hi.z < ZP[h].z - 90 || l->lo.z > ZP[prev].z + 100) continue; float d = fabsf(cx - ZP[h].x) + fabsf(cy - ZP[h].y) + fabsf(cx - ZP[prev].x) + fabsf(cy - ZP[prev].y); if (d < bl) { bl = d; W[3] = v3(cx, cy, l->hi.z); } } break; } } if (bl > 500) W[3].z = -9999; } float bs = -1e9; Plan bp = { 0 }; int f[4];
	for (int i = 0; i < N; i++) { Plan q; if (i == 0 && mem->has) q = mem->p; else if (i < 4) { q = (Plan){ 0, i & 1, 1, 0, 0, 0, 0 }; if (i == 3) q.tgt = 2; } else if (i < 7 && W[3].z > -9000) q = (Plan){ 2, 0, 1, i & 1, 0, 0, 0 }; else { q.fam = rnd(r) < .3f ? 0 : 1; q.tgt = rnd(r) < .45f ? 0 : rnd(r) < .75f ? 1 : 2; q.side = rnd(r) < .5f ? 1 : -1; float u = rnd(r); q.jm = u < .2f ? 0 : u < .4f ? 1 : u < .65f ? 2 : u < .93f ? 3 : 4; q.w = 4 + rnd(r) * 24; q.off = rnd(r) < .4f ? 0 : (rnd(r) - .5f) * 2.4f; q.rate = rnd(r) < .3f ? .8f : rnd(r) < .8f ? 1.8f : 4; }
		float s = roll(a, &q, W, g, f, en); if (i == 0 && mem->has) s += .03f; if (s > bs) { bs = s; bp = q; memcpy(act, f, 16); } }
	Plan np = bp; int c[4]; ctl(&a->m, a->yaw, &np, W, 0, c); np.off *= 8 / 9.f; mem->p = np; mem->has = 1; }
