#include "world.h"
int main() { bsp_load("queue_brick-world2.bsp"); FILE *f = fopen("world_data.h", "w"); int nc = CellAt[GX*GY*GZ];
 #define D(n, p, bytes) { fprintf(f, "static const unsigned " n "[] = {"); const unsigned *q = (const unsigned *)(p); for (size_t i = 0; i < ((bytes) + 3) / 4; i++) fprintf(f, "%u%s,", q[i], i % 16 == 15 ? "\n" : ""); fprintf(f, "};\n"); }
 CellBr = realloc(CellBr, nc * 2 + 4);
 fprintf(f, "static const int W_BN = %d, W_SN = %d, W_LN = %d, W_WN = %d, W_NC = %d;\n", BN, SN, LadN, WatN, nc);
 D("W_B", B, sizeof(Br) * BN) D("W_S", S, sizeof(Pl) * SN) D("W_C", CellAt, sizeof CellAt) D("W_I", CellBr, nc * 2) D("W_L", LadB, sizeof LadB) D("W_W", WatB, sizeof WatB) fclose(f); }
