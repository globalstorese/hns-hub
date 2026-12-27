// CS:GO's player movement at 128 ticks with this server's settings
#include "world.h"
#define DT 0.0078125f
#define FRICTION 4.5f
#define ACCEL 6.f
#define AIRACCEL 300.f
#define STOPSPEED 80.f
#define GRAV 800.f
#define JUMPV 301.993377f
#define MAXRUN 250.f
#define PRECAP 287.f
enum { ON_AIR, ON_GROUND, ON_LADDER };
typedef struct { V p, v; float duck; int state, ducked, held, lad, water; float gsAt, t; float fell; V ln; float ladOff;  int gt; float ladT; } Pm;
static const V HMN = { -16, -16, 0 }; static V HMX(const Pm *m) { return v3(16, 16, m->ducked ? 54 : 72); }
static void accel(Pm *m, V wd, float ws, float a) { float add_ = ws - dot(m->v, wd); if (add_ <= 0) return; float k = a * DT * (ws > MAXRUN ? ws : MAXRUN); if (k > add_) k = add_; m->v = add(m->v, mul(wd, k)); }
static V clipv(V v, V n) { float b = dot(v, n); V r = sub(v, mul(n, b)); float ad = dot(r, n); if (ad < 0) r = sub(r, mul(n, ad)); return r; }
static int slide(Pm *m, float time) {
	V planes[5]; int np = 0, hitw = 0; V orig = m->v, prim = m->v; float left = time, all = 0; V mx = HMX(m);
	for (int b = 0; b < 4; b++) {
		if (dot(m->v, m->v) == 0) break; V e = add(m->p, mul(m->v, left)); Tr t = trace(m->p, e, HMN, mx); all += t.f;
		if (t.start) { m->v = v3(0, 0, 0); return 4; }
		if (t.f > 0) { m->p = t.end; orig = m->v; np = 0; }
		if (t.f == 1) break; if (t.n.z > 0.7f) hitw |= 1; if (t.n.z == 0) hitw |= 2;
		left -= left * t.f; if (np >= 5) { m->v = v3(0, 0, 0); break; } planes[np++] = t.n;
		if (np == 1 && m->state != ON_GROUND) { V nv = clipv(orig, planes[0]); m->v = nv; orig = nv; }
		else { int i, j; for (i = 0; i < np; i++) { m->v = clipv(orig, planes[i]); for (j = 0; j < np; j++) if (j != i && dot(m->v, planes[j]) < 0) break; if (j == np) break; }
			if (i == np) { if (np != 2) { m->v = v3(0, 0, 0); break; } V d = v3(planes[0].y * planes[1].z - planes[0].z * planes[1].y, planes[0].z * planes[1].x - planes[0].x * planes[1].z, planes[0].x * planes[1].y - planes[0].y * planes[1].x); float l = len(d); if (l < 1e-6f) { m->v = v3(0, 0, 0); break; } d = mul(d, 1 / l); m->v = mul(d, dot(d, m->v)); }
			if (dot(m->v, prim) <= 0) { m->v = v3(0, 0, 0); break; } }
	}
	if (all == 0) m->v = v3(0, 0, 0); return hitw;
}
static void stepmove(Pm *m) {
	V p0 = m->p, v0 = m->v, mx = HMX(m); slide(m, DT); V p1 = m->p, v1 = m->v; m->p = p0; m->v = v0;
	Tr t = trace(m->p, add(m->p, v3(0, 0, 18 + EPS)), HMN, mx); if (!t.start) m->p = t.end; slide(m, DT); t = trace(m->p, add(m->p, v3(0, 0, -18 - EPS)), HMN, mx);
	if (t.n.z < 0.7f || !t.hit) { m->p = p1; m->v = v1; return; } if (!t.start) m->p = t.end;
	float a = (p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y), b = (m->p.x - p0.x) * (m->p.x - p0.x) + (m->p.y - p0.y) * (m->p.y - p0.y);
	if (a > b) { m->p = p1; m->v = v1; } else m->v.z = v1.z;
}
static void ground(Pm *m) {
	if (m->v.z > 140.f || m->state == ON_LADDER && m->v.z > 0) { if (m->state != ON_LADDER) m->state = ON_AIR; return; }
	V mx = HMX(m), e = add(m->p, v3(0, 0, -2)); Tr t = trace(m->p, e, HMN, mx);
	int ok = t.hit && t.n.z >= 0.7f;
	if (!ok && t.hit) { for (int q = 0; q < 4 && !ok; q++) { V a = q & 1 ? v3(0, -16, 0) : v3(-16, -16, 0), b = q & 1 ? v3(16, 0, mx.z) : v3(0, 0, mx.z); if (q == 2) a = v3(-16, 0, 0), b = v3(0, 16, mx.z); if (q == 3) a = v3(0, 0, 0), b = v3(16, 16, mx.z); Tr r = trace(m->p, e, a, b); ok = r.hit && r.n.z >= 0.7f; } }
	if (ok) { if (m->state == ON_AIR) m->fell = m->v.z; m->state = ON_GROUND; m->v.z = 0; } else if (m->state != ON_LADDER) m->state = ON_AIR;
}
static int touchlad(Pm *m, V wd, V *n) {
	V mx = HMX(m); V d = m->state == ON_LADDER ? mul(m->ln, -1) : wd; if (dot(d, d) < .01f) return 0; V a = add(m->p, HMN), b = add(m->p, mx); int near_ = 0;
	for (int i = 0; i < LadN; i++) { Br *q = B + LadB[i]; if (q->lo.x < b.x + 3 && q->hi.x > a.x - 3 && q->lo.y < b.y + 3 && q->hi.y > a.y - 3 && q->lo.z < b.z && q->hi.z > a.z) near_ = 1; }
	if (!near_) return 0; Tr t = trace(m->p, add(m->p, mul(d, 2)), HMN, mx); if (t.f == 1 || t.br < 0 || !(B[t.br].contents & 0x20000000)) return 0; *n = t.n; return 1;
}
// one command: view, keys -1 0 1, jump held, duck held, gs = tap duck and let go (gstrafe.smx, 36 up and a little faster)
static void tick(Pm *m, float yaw, float pitch, float f, float s, int jump, int duck, int gs) {
	float cy = cosf(yaw), sy = sinf(yaw), cp = cosf(pitch), sp = sinf(pitch); m->t += DT; int gs0 = m->state;
	if (gs && m->state == ON_GROUND && m->t - m->gsAt >= 0.25f) {
		m->gsAt = m->t; V mx = HMX(m); Tr t = trace(m->p, add(m->p, v3(0, 0, 36)), HMN, mx); float up = t.start ? 0 : 36 * t.f - .1f, v = len2(m->v);
		if (up > 2) m->p.z += up; if (v >= 140) { float g = 1.02f, l = 430.f / v; if (l < g) g = l < .945f ? .945f : l; m->v.x *= g; m->v.y *= g; } if (up > 2) m->state = ON_AIR; }
	// duck
	if (duck) { m->duck += DT * 6.4f; if (m->duck >= 1) { m->duck = 1; if (!m->ducked) { m->ducked = 1; if (m->state != ON_GROUND) m->p.z += 9; } } }
	else if (m->duck > 0 && !(m->ducked && m->state == ON_AIR)) { if (m->ducked) { V q = m->p; if (m->state != ON_GROUND) q.z -= 9; Tr t = trace(q, q, HMN, v3(16, 16, 72)); if (!t.start) { m->ducked = 0; m->p = q; } } if (!m->ducked) { m->duck -= DT * 6.4f; if (m->duck < 0) m->duck = 0; } }
	V fw = v3(cy, sy, 0), rt = v3(sy, -cy, 0), wd = add(mul(fw, f), mul(rt, s)); float l = len2(wd), ws = l > 0 ? MAXRUN : 0; if (l > 0) wd = mul(wd, 1 / l); if (m->ducked && m->state == ON_GROUND) ws *= .34f;
	V n; int lad = m->t > m->ladOff && touchlad(m, wd, &n);
	if (lad) { m->state = ON_LADDER; m->ln = n; m->ladT = m->t; } else if (m->state == ON_LADDER) m->state = ON_AIR;
	int press = jump && !m->held; m->held = jump;
	if (m->state == ON_LADDER) {
		if (press) { m->v = mul(m->ln, 270); m->state = ON_AIR; m->ladOff = m->t + .2f; }
		else if (f != 0 || s != 0) { V vf = v3(cp * cy, cp * sy, -sp), v = add(mul(vf, f * 200), mul(rt, s * 200)); V pe = v3(-m->ln.y, m->ln.x, 0); float pl = len(pe); pe = mul(pe, 1 / (pl > 0 ? pl : 1)); float nc = dot(v, m->ln); V cr = mul(m->ln, nc), lat = sub(v, cr); V up = v3(m->ln.y * pe.z - m->ln.z * pe.y, m->ln.z * pe.x - m->ln.x * pe.z, m->ln.x * pe.y - m->ln.y * pe.x); m->v = sub(lat, mul(up, nc)); if (nc > 0 && trace(m->p, add(m->p, v3(0, 0, -2)), HMN, HMX(m)).hit) m->v = add(m->v, mul(m->ln, 200)); }
		else m->v = v3(0, 0, 0);
		if (m->state == ON_LADDER) { slide(m, DT); return; }
	}
	for (int i = 0; i < WatN; i++) { Br *q = B + WatB[i]; m->water = m->p.x > q->lo.x && m->p.x < q->hi.x && m->p.y > q->lo.y && m->p.y < q->hi.y && m->p.z + 36 < q->hi.z && m->p.z > q->lo.z - 4; if (m->water) break; }
	if (m->water) { V w = mul(wd, 200); w.z = jump ? 200 : -60; m->v = add(mul(m->v, 1 - 4 * DT), mul(sub(w, m->v), 8 * DT)); m->state = ON_AIR; slide(m, DT); ground(m); return; }
	m->v.z -= .5f * GRAV * DT;
	if (press && m->state == ON_GROUND) { m->state = ON_AIR; float v = len2(m->v); if (v > PRECAP) { m->v.x *= PRECAP / v; m->v.y *= PRECAP / v; } m->v.z = JUMPV - .5f * GRAV * DT; }
	if (m->state == ON_GROUND) {
		m->v.z = 0; float v = len(m->v); if (v >= .1f) { float drop = (v < STOPSPEED ? STOPSPEED : v) * FRICTION * DT, nv = v - drop; if (nv < 0) nv = 0; m->v = mul(m->v, nv / v); }
		accel(m, wd, ws, ACCEL); m->v.z = 0; float sp2 = len2(m->v); if (sp2 < 1) { m->v = v3(0, 0, 0); } else { V e = add(m->p, mul(m->v, DT)); Tr t = trace(m->p, e, HMN, HMX(m)); if (t.f == 1) m->p = t.end; else stepmove(m);
			// stay on the ground going down
			V u = add(m->p, v3(0, 0, 2)), d = add(m->p, v3(0, 0, -18)); Tr a = trace(m->p, u, HMN, HMX(m)); a = trace(a.end, d, HMN, HMX(m)); if (a.f > 0 && a.f < 1 && !a.start && a.n.z >= .7f) { if (fabsf(m->p.z - a.end.z) > .5f * EPS) m->p = a.end; } }
	} else { float w30 = ws > 30 ? 30 : ws, ad = w30 - dot(m->v, wd); if (ad > 0) { float k = AIRACCEL * ws * DT; if (k > ad) k = ad; m->v = add(m->v, mul(wd, k)); } slide(m, DT); }
	// two ticks on the floor: the server cuts him to walking speed
	if (gs0 == ON_GROUND && m->state == ON_GROUND && m->gt == 2) { float c = len2(m->v); if (c > 250) { m->v.x *= 250 / c; m->v.y *= 250 / c; } }
	ground(m); m->v.z -= .5f * GRAV * DT; if (m->state == ON_GROUND) { m->v.z = 0; m->gt++; } else m->gt = 0;
}
