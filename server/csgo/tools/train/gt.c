#define TUNE
#include "env.h"
#include "plan.h"
#include "trick.h"
#include "game.h"
#include <pthread.h>
#include <time.h>
static Parm C, T_; static int G; static Res Rs[4096]; static int nx; static pthread_mutex_t mu = PTHREAD_MUTEX_INITIALIZER;
static void *w(void *q) { (void)q; for (;;) { pthread_mutex_lock(&mu); int i = nx++; pthread_mutex_unlock(&mu); if (i >= G) return 0; Rs[i] = game(&C, &T_, 1000 + i, 32); } }
int main(int c, char **v) { bsp_load(0); nav_load("nav.bin"); spawns(); if (getenv("TRICKS")) printf("tricks as ways: %d | ", tricks_ready(getenv("TRICKS"))); parm_default(&C); T_ = C; G = atoi(v[1]); HumanT = getenv("HUMAN") != 0; TPlans = getenv("TP") ? atoi(getenv("TP")) : 0; HardT = getenv("HARD") != 0; if (getenv("NT")) GameT = atoi(getenv("NT")); for (int i = 2; i + 1 < c; i += 2) { int k = atoi(v[i]); C.v[k] = T_.v[k] = atof(v[i + 1]); } clock_t t0 = clock(); pthread_t t[2]; for (int i = 0; i < 2; i++) pthread_create(t + i, 0, w, 0); for (int i = 0; i < 2; i++) pthread_join(t[i], 0); double s = 0, s2 = 0, l = 0, b = 0, x = 0, y = 0; for (int i = 0; i < G; i++) { s += Rs[i].secs; s2 += Rs[i].secs * Rs[i].secs; l += Rs[i].left; b += Rs[i].bump; x += Rs[i].spc; y += Rs[i].spt; } printf("%d games: %.1f s +- %.1f, left %.2f, bumps %.1f, speed %.0f %.0f, %.1f cpu s a game |", G, s / G, sqrt((s2 / G - s * s / G / G) / G), l / G, b / G, x / G, y / G, (double)(clock() - t0) / CLOCKS_PER_SEC / G); for (int i = 2; i < c; i++) printf(" %s", v[i]); printf(" made %d missed %d\n", TkMade, TkMiss); }
