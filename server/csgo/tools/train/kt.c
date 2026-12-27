#include "kp.c"
#include <time.h>
#include <sys/prctl.h>
int main(int c, char **v) { int n = atoi(v[1]), ev = atoi(v[2]); if (!kp_load("nav.bin")) return puts("no nav"); static Env S; Rng r = { 777 }; spawns(); env_reset(&S, 5, 5, 0, &r); Stat st = { 0 }; double cpu = 0, mx = 0, spd[2] = { 0 }; int T = 128 * 60, cat = 0, bump = 0, fails = 0; float life = 0; int nl = 0;
 for (int t = 0; t < T; t++) { float now = 100 + t * DT; for (int i = 0; i < 10; i++) { Ag *a = &S.a[i]; Pm *m = &a->m; kp_state(i + 1, i >= 5, &m->p.x, &m->v.x, a->yaw * 180 / PI, (m->state == ON_GROUND) | (m->state == ON_LADDER) * 2 | m->ducked * 4 | m->held * 8, &m->ln.x, now); }
  clock_t t0 = clock(); static float o[10][8]; for (int i = 0; i < 10; i++) if (!kp_run(i + 1, ev, n, o[i])) { fails++; memset(o[i], 0, 32); } double q = clock() - t0; cpu += q; if (q > mx) mx = q;
  for (int i = 0; i < 10; i++) { Ag *a = &S.a[i]; Pm *m = &a->m; float v0 = len2(m->v); int g0 = m->state; a->yaw += o[i][0] * PI / 180; tick(m, a->yaw, o[i][6] ? -.7f : 0, o[i][1], o[i][2], o[i][3] && !m->held, o[i][4], o[i][5]); bump += bumps_(v0, len2(m->v), g0, m->state); spd[i >= 5] += len2(m->v); a->life += DT; a->cd -= DT; }
  for (int i = 0; i < 5; i++) for (int j = 5; j < 10; j++) { Ag *a = &S.a[i], *b = &S.a[j]; V d = sub(b->m.p, a->m.p); if (a->cd > 0 || len2(d) > 64 || fabsf(d.z) > 66) continue; a->cd = .5f; if (++b->hits >= 2) { cat++; life += b->life; nl++; int z, k = 0; do z = rzone(&r); while (k++ < 200 && DD(a->z >= 0 ? a->z : 0, z) < 3); place(b, z, &r); } } }
 printf("n %d every %d: %.0f%% of a core, worst tick %.1f ms, speed ct %.0f t %.0f bumps/min %.1f catches %d lives %.1f fails %d\n", n, ev, cpu / 1e4 / 60, mx / 1000, spd[0] / T / 5, spd[1] / T / 5, bump / 10., cat, nl ? life / nl : 0, fails); }
