#define TUNE
#include "env.h"
#include "plan.h"
#include "trick.h"
#include "game.h"
int main(int c, char **v) { int G = atoi(v[1]); GameT = atoi(v[2]); HumanT = atoi(v[3]); int off = atoi(v[4]); Parm C, D; parm_default(&D); if (!parm_load(&C, "/mnt/user-data/uploads/Downloads/KAYTOS_training/best_ct.par")) return puts("no par"); for (int i = 5; i + 1 < c; i += 2) C.v[atoi(v[i])] = atof(v[i + 1]); bsp_load(0); if (!nav_load("nav.bin")) return 1; spawns(); tricks_ready("tricks.csgo"); double s = 0, q = 0; for (int g = 0; g < G; g++) { float x = game(&C, &D, 91000 + off + g, 24).secs; s += x; q += x * x; } s /= G; printf("%6.2f +-%.2f s | his area %2.0f%% | gap %3.0f deg | all on one side %2.0f%% | cutting %.2f |", s, sqrt((q / G - s * s) / G), 100 * BxArea / BxAn, BxGap / BxN, 100 * BxSame / BxN, BxRole / BxN); for (int i = 5; i + 1 < c; i += 2) printf(" %s=%s", PN[atoi(v[i])], v[i + 1]); puts(""); }
