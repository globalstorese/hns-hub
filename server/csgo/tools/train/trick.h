// doing a trick: follow the way of the player, with the keys the planner finds best for the next moment
typedef struct { signed char st, jm, st2, jm2, sw; float ahead, off; } TkPlan;
static int TkMade, TkMiss; _Static_assert(sizeof(TkPlan) <= 16, "plan");
static int tkprog(const Trick *t, int k, V p) { int b = k; float bd = 1e9; for (int i = k; i < t->n && i < k + 14; i++) { V d = sub(t->p[i], p); float q = len2(d) + fabsf(d.z) * .7f + (i - k) * 1.5f; if (q < bd) { bd = q; b = i; } } return b; }
static float tkroll(const Pm *m0, float yaw, int side, const Trick *t, int k0, const TkPlan *q, int hor, Keys *first) {
	Pm m = *m0; float bad = 0; int kp = k0; for (int h = 0; h < hor; h++) { kp = tkprog(t, kp, m.p); V W[4]; float ah = q->ahead; int i = kp; float L = 0; while (i < t->n - 1 && L < ah) { L += len(sub(t->p[i + 1], t->p[i])); i++; } W[0] = W[1] = W[2] = t->p[i]; W[3] = v3(0, 0, -9999); int a[4] = { 0, h < q->sw ? q->st : q->st2, h < q->sw ? q->jm : q->jm2, 0 }; if (h < 8 && q->off != 0) { float th = atan2f(W[0].y - m.p.y, W[0].x - m.p.x) + q->off, r = len2(sub(W[0], m.p)); W[0].x = m.p.x + cosf(th) * r; W[0].y = m.p.y + sinf(th) * r; W[1] = W[2] = W[0]; }
		for (int s = 0; s < SKIP; s++) { float v0 = len2(m.v); int g0 = m.state; Keys K = hands(&m, yaw, &side, W, a); if (first && !h && !s) *first = K; yaw = wrap(yaw + K.turn * PI / 180); tick(&m, yaw, ladpitch(&m), K.f, K.s, K.j, K.d, K.g); float v1 = len2(m.v); if (v0 - v1 > 55 && v0 > 150 && g0 != ON_LADDER && m.state != ON_LADDER) bad += .15f; } if (m.fell < -800) bad += 1; m.fell = 0; if (kp >= t->n - 2 && m.state == ON_GROUND) break; }
	kp = tkprog(t, kp, m.p); V d = sub(m.p, t->p[kp]); float below = t->p[kp].z - m.p.z; float s = t->t[kp] - bad - len2(d) / 260 + .0006f * len2(m.v); if (below > 24) s -= (below - 24) / 70; else if (below < -90) s -= (-below - 90) / 300; if (below > 40 && m.state == ON_GROUND && !(t->st[kp] & 2)) s -= 1.5f; return s; }
static void tkplan(const Ag *a, const Trick *t, int k0, TkPlan *best, int *has, Rng *r, int N, int hor) {
	float bs = -1e9; TkPlan bp = *best; V rn; int onr = ramp(&a->m, &rn); for (int n = 0; n < N; n++) { TkPlan q; if (n == 0 && *has) { q = *best; if (q.sw > 0) q.sw--; } else if (*has && n < N / 3) { q = bp; float u = rnd(r); if (u < .3f) q.off += (rnd(r) - .5f) * .5f; else if (u < .5f) q.ahead *= .6f + rnd(r) * .9f; else if (u < .65f) q.jm = (int)(rnd(r) * 5); else if (u < .8f) q.st = (int)(rnd(r) * 3); else q.sw = 1 + (int)(rnd(r) * 16); }
		else { float u = rnd(r); q.st = onr && u < .6f ? 4 : u < .3f ? 0 : u < .6f ? 1 : u < .85f ? 2 : 4; q.st2 = rnd(r) < .3f ? 4 : (int)(rnd(r) * 3); q.jm = (int)(rnd(r) * 5); q.jm2 = (int)(rnd(r) * 5); q.sw = 1 + (int)(rnd(r) * 18); q.ahead = 60 + rnd(r) * 220; q.off = rnd(r) < .5f ? 0 : (rnd(r) - .5f) * 1.4f; } if (q.ahead < 40) q.ahead = 40;
		float s = tkroll(&a->m, a->yaw, a->side, t, k0, &q, hor, 0) + (n == 0 && *has ? .02f : 0); if (s > bs) { bs = s; bp = q; } } *best = bp; *has = 1; }
// one decision of the plan, four ticks
static void tkaim(const Pm *m, const Trick *t, int k, const TkPlan *q, V *W, int *ac) { int i = k; float L = 0; while (i < t->n - 1 && L < q->ahead) { L += len(sub(t->p[i + 1], t->p[i])); i++; } W[0] = t->p[i]; if (q->off != 0) { float th = atan2f(W[0].y - m->p.y, W[0].x - m->p.x) + q->off, r = len2(sub(W[0], m->p)); W[0].x = m->p.x + cosf(th) * r; W[0].y = m->p.y + sinf(th) * r; } W[1] = W[2] = W[0]; W[3] = v3(0, 0, -9999); ac[0] = 0; ac[1] = q->sw > 0 ? q->st : q->st2; ac[2] = q->sw > 0 ? q->jm : q->jm2; ac[3] = 0; }
static void tkdo(Ag *a, const Trick *t, int k, const TkPlan *q) { V W[4]; int ac[4]; tkaim(&a->m, t, k, q, W, ac); for (int s = 0; s < SKIP; s++) { Keys K = hands(&a->m, a->yaw, &a->side, W, ac); a->yaw = wrap(a->yaw + K.turn * PI / 180); tick(&a->m, a->yaw, ladpitch(&a->m), K.f, K.s, K.j, K.d, K.g); } }
// in a game: begin the trick the way leads over, go on with it, or give it up. 1 = he is doing one (act and W are set)
static int tkgame(Ag *a, int g, float now, Rng *r, int N, V *W, int *act, int think) {
	if (!ZTr) return 0; if (a->tkbad > 0 && now > a->tkbad) a->tkbad = 0; Pm *m = &a->m;
	if (a->trk < 0) { if (a->tkbad > 0 || g < 0 || a->z < 0 || m->state != ON_GROUND) return 0; int i = ZTr[(size_t)a->z * ZN + g] - 1; if (i < 0) return 0; Trick *t = Tk + i; V d = sub(t->p[0], m->p); if (len2(d) > 46 || fabsf(d.z) > 20) return 0; 
#ifdef TKDBG
		printf("begin %d v %.0f off %.0f (his start speed %.0f)\n", t->id, len2(m->v), len2(d), len2(sub(t->p[3], t->p[0])) / (t->t[3] - t->t[0]));
#endif
		a->trk = i; a->tkk = 0; a->tkt = now; a->tkhas = 0; }
	Trick *t = Tk + a->trk; int k = a->tkk = tkprog(t, a->tkk, m->p); V d = sub(m->p, t->p[k]), e = sub(m->p, t->p[t->n - 1]);
	if (k >= t->n - 4 && len2(e) < 110 && m->state != ON_AIR) { a->trk = -1; a->tkhas = 0; TkMade++; return 0; }
	if ((m->state == ON_GROUND && t->p[k].z - m->p.z > 70) || len2(d) > 190 || now - a->tkt > t->secs * 1.8f + 1 || now < a->tkt - .5f) {
#ifdef TKDBG
		printf("miss trick %d team %d at %.2f of %.2f after %.2fs: ground %d below %.0f off %.0f v %.0f\n", t->id, a->team, t->t[k], t->secs, now - a->tkt, m->state, t->p[k].z - m->p.z, len2(d), len2(m->v));
#endif
		a->trk = -1; a->tkhas = 0; a->tkbad = now + 5; TkMiss++; return 0; }
	TkPlan q; memcpy(&q, a->tkp, sizeof q); if (think || !a->tkhas) { tkplan(a, t, k, &q, &a->tkhas, r, N, 30); memcpy(a->tkp, &q, sizeof q); } else if (q.sw > 0) { q.sw--; memcpy(a->tkp, &q, sizeof q); } tkaim(m, t, k, &q, W, act); return 1; }
