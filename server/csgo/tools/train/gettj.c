// fetches the trick jump replays of brick world from kaytos.xyz (public) into tricks.txt, next to itself
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <wininet.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main() { char p[MAX_PATH]; GetModuleFileNameA(0, p, MAX_PATH); *strrchr(p, '\\') = 0; SetCurrentDirectoryA(p); HINTERNET n = InternetOpenA("KAYTOS", INTERNET_OPEN_TYPE_PRECONFIG, 0, 0, 0); FILE *o = fopen("tricks.txt", "wb"); static char b[4000000]; int got = 0;
 for (int id = 1; id <= 230; id++) { char u[200]; snprintf(u, sizeof u, "https://kaytos.xyz/api/tj/replay/%d", id); HINTERNET h = InternetOpenUrlA(n, u, 0, 0, INTERNET_FLAG_SECURE | INTERNET_FLAG_NO_UI | INTERNET_FLAG_RELOAD, 0); if (!h) continue; DWORD l = 0, r; while (l < sizeof b - 1 && InternetReadFile(h, b + l, sizeof b - 1 - l, &r) && r) l += r; b[l] = 0; InternetCloseHandle(h); if (!strstr(b, "brick-world") || !strstr(b, "\"frames\":\"")) { Sleep(60); continue; } for (DWORD i = 0; i < l; i++) if (b[i] == '\n') b[i] = ' '; fprintf(o, "%d %s\n", id, b); got++; printf("%d tricks\n", got); Sleep(60); }
 fprintf(o, "end %d\n", got); fclose(o); return 0; }
