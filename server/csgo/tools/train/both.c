#include <windows.h>
#include <stdio.h>
#include <cpuid.h>
int main_new(int, char **); int main_old(int, char **);
int main(int c, char **v) { unsigned a, b, d, e; int ok = 0; if (__get_cpuid(1, &a, &b, &e, &d) && (e >> 27 & 1) && (e >> 12 & 1)) { unsigned lo, hi; __asm__("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0)); if ((lo & 6) == 6 && __get_cpuid_count(7, 0, &a, &b, &e, &d) && (b >> 5 & 1) && (b >> 8 & 1)) ok = 1; } printf("fast processor code: %s\n", ok ? "yes" : "no"); return ok ? main_new(c, v) : main_old(c, v); }
