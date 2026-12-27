// a game of five against five in the copy: how long until all five are caught (at most CAP seconds)
#define CAP 60.f
static void use(const Parm *c, const Parm *t) { AsK = c->v[9]; AsP = c->v[10]; RfA = t->v[16]; RfW = t->v[17]; TMix = t->v[22]; BlV = c->v[23]; BlIn = c->v[24]; }
typedef struct { float left, secs, bump, spc, spt; } Res;
static Res game(const Parm *pc, const Parm *pt, uint64_t seed, int N) {
	static __thread Env e; Rng r = { seed * 0x9E3779B97F4A7C15ull | 1 }; for (int i = 0; i < 5; i++) rnd(&r); use(pc, pt); env_reset(&e, 5, 5, 0, &r); Mem mm[MAXA]; memset(mm, 0, sizeof mm); int act[MAXA][4]; float at[MAXA] = { 0 }; Res R = { 0 }; int nb = 0; float t = 0, asn = 0; int s = 0; double sc = 0, st = 0; int nsc = 0, nst = 0;
	for (; t < CAP && e.nt > 0; s++, t += SKIP * DT) {
		if (t >= asn) { for (int i = 0; i < e.nc; i++) e.group[i] = e.a[i].tgt; assign(&e); asn = t + .35f; } if (s % 6 == 0) roles(&e);
		V W[MAXA][4]; for (int i = 0; i < e.n; i++) { Ag *a = &e.a[i]; if (i >= e.nc && s % 480 == 479) a->taste = (uint32_t)(rnd(&r) * 16777215) + 1; if (i >= e.nc && (t >= at[i] || DD(a->z, a->tgt) < .3f)) { a->tgt = refuge(&e, i); at[i] = t + .3f; } int gz = goalof(e.a, e.nc, i); if (tkgame(a, gz, t + 1, &r, N, W[i], act[i], (s + i) % 2 == 0)) { mm[i].has = 0; continue; } if ((s + i) % 2 == 0 || !mm[i].has) plan(&e, i, &r, act[i], mm + i, N, 2, i < e.nc ? pc : pt); else memcpy(act[i], 1 < mm[i].sw ? mm[i].c0 : mm[i].c1, 16); int g; ways(&e, i, W[i], &g); }
		for (int k = 0; k < SKIP; k++) for (int i = 0; i < e.n; i++) { Ag *a = &e.a[i]; Pm *m = &a->m; float v0 = len2(m->v); int g0 = m->state; Keys K = hands(m, a->yaw, &a->side, W[i], act[i]); a->yaw = wrap(a->yaw + K.turn * PI / 180); tick(m, a->yaw, m->state == ON_LADDER ? -.7f : 0, K.f, K.s, K.j, K.d, K.g); a->cd -= DT; float v1 = len2(m->v); nb += bumps_(v0, v1, g0, m->state); if (i < e.nc) { sc += v1; nsc++; } else { st += v1; nst++; } }
		for (int i = 0; i < e.n; i++) newzone(&e.a[i], goalof(e.a, e.nc, i));
		for (int i = 0; i < e.nc; i++) { Ag *a = &e.a[i]; if (a->cd > 0) continue; for (int j = e.nc; j < e.n; j++) { Ag *b = &e.a[j]; V d = sub(b->m.p, a->m.p); if (len2(d) > 62 || fabsf(d.z) > 60) continue; if (trace(v3(a->m.p.x, a->m.p.y, a->m.p.z + 60), v3(b->m.p.x, b->m.p.y, b->m.p.z + 40), v3(-1, -1, -1), v3(1, 1, 1)).f < 1) continue; a->cd = .9f; if (++b->hits < 2) break;
				int l = e.n - 1; if (j != l) { e.a[j] = e.a[l]; mm[j] = mm[l]; memcpy(act[j], act[l], 16); at[j] = at[l]; } e.n--; e.nt--; R.left = 0; for (int q = 0; q < e.nc; q++) e.group[q] = e.a[q].tgt == j ? -1 : e.a[q].tgt == l ? j : e.a[q].tgt; if (e.nt) { for (int q = 0; q < e.nc; q++) e.a[q].tgt = e.group[q]; assign(&e); roles(&e); } R.secs += t; break; } }
	}
	R.left = e.nt; R.secs = t + e.nt * 12; R.bump = nb / ((nsc + nst) * DT / 60); R.spc = sc / nsc; R.spt = nst ? st / nst : 0; return R; }
