// the teacher: plays plans (one choice, then another) forward in the copied movement; good choices get the weight
#define THOR 26
static float roll(const Ag *a, const int *c0, const int *c1, int sw, const V *W, int g, const Pm *en) {
	Pm m = a->m; float yaw = a->yaw, bad = 0, early = 0; int side = a->side, z = a->z;
	for (int k = 0; k < THOR; k++) { const int *c = k < sw ? c0 : c1; for (int q = 0; q < SKIP; q++) { float v0 = len2(m.v); int g0 = m.state; Keys K = hands(&m, yaw, &side, W, c); yaw += K.turn * PI / 180; if (yaw > PI) yaw -= 2 * PI; if (yaw < -PI) yaw += 2 * PI; tick(&m, yaw, m.state == ON_LADDER ? -.7f : 0, K.f, K.s, K.j, K.d, K.g); float l = v0 - len2(m.v); if (l > 55 && v0 > 150 && g0 != ON_LADDER && m.state != ON_LADDER && !(g0 == ON_GROUND && m.state == ON_AIR)) bad += .22f * (1 - k * .6f / THOR); if (m.fell < -620) bad += .5f; m.fell = 0; }
		if (m.water) bad += .05f; int zz = zone_at(m.p); if (zz >= 0) z = zz;
		if (en) { V d = sub(add(en->p, mul(v3(en->v.x, en->v.y, 0), (k + 1) * SKIP * DT * .8f)), m.p); if (len2(d) < 52 && fabsf(d.z) < 60) { early = (THOR - k) * SKIP * DT * 1.6f + .5f; break; } } else if (z == g && len2(sub(m.p, ZP[g])) < 90) { early = (THOR - k) * SKIP * DT * 1.2f; break; } }
	float pt = tpot(&m, z, g); if (en) { V d = sub(add(en->p, mul(v3(en->v.x, en->v.y, 0), THOR * SKIP * DT * .6f)), m.p); float q = len2(d) / 260 + fabsf(d.z) / 120; if (q < 1.3f && q < pt) pt = q; }
	return -pt + early - bad + .0012f * len2(m.v); }
#define TMAX 80
static int teach(const Env *e, int i, Rng *r, int *act, float *soft, int N) {
	const Ag *a = &e->a[i]; V W[4]; int g; ways(e, i, W, &g); const Pm *en = !e->nav && i < e->nc ? &e->a[a->tgt].m : 0; int C[TMAX][4]; float S[TMAX], bs = -1e9; int b = 0; int lad = W[3].z > -9000;
	for (int n = 0; n < N; n++) { int *c = C[n], d[4] = { 0, 0, 0, 0 }; c[3] = 0; if (n < 9) { c[0] = 0; c[1] = n % 3; c[2] = n / 3 == 0 ? 0 : n / 3; } else { float u = rnd(r); c[0] = u < .5f ? (int)(rnd(r) * 7) : u < .53f ? 7 : u < .7f ? 8 : u < .85f || !lad ? 9 : 10; c[1] = (int)(rnd(r) * 3); u = rnd(r); c[2] = u < .22f ? 0 : u < .45f ? 1 : u < .65f ? 2 : u < .92f ? 3 : 4; }
		int sw = n < 9 ? THOR : 1 + (int)(rnd(r) * 12); memcpy(d, c, 16); if (n >= 9) { float u = rnd(r); d[0] = u < .55f ? 0 : u < .8f ? 8 : u < .95f || !lad ? 9 : 10; if (rnd(r) < .4f) d[1] = (int)(rnd(r) * 3); if (rnd(r) < .4f) d[2] = (int)(rnd(r) * 4); } if (lad && n >= 9 && n < 13) { c[0] = d[0] = 10; c[2] = n & 1; d[2] = 0; if (n > 10) { c[0] = 0; c[1] = 1 + (n & 1); } }
		S[n] = roll(a, c, d, sw, W, g, en); if (S[n] > bs) { bs = S[n]; b = n; } }
	if (soft) { memset(soft, 0, NACT * 4); float t = 0; for (int n = 0; n < N; n++) { float w = expf((S[n] - bs) / .035f); t += w; soft[C[n][0]] += w; soft[11 + C[n][1]] += w; soft[14 + C[n][2]] += w; } for (int k = 0; k < NACT; k++) soft[k] /= t; soft[19] = 1; }
	memcpy(act, C[b], 16); return b; }
