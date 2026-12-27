// ---------------------------------------------------------------------------
// What they learned in a few million chases against themselves outside the game (tools/brain): how dangerous a zone is
// for a hider with a seeker in another one, and the numbers both sides weigh places with. Part of kaytos_bot.sp.
// data/kt_bots/<map>.brain; kt_bot_brain: 1 hiders, 2 seekers, 3 both, 0 off
// ---------------------------------------------------------------------------

#define BRZ 1300
int g_BrN, g_BrOf[MAXN], g_BrMid[BRZ];
float g_BrT[13], g_BrC[14], g_BrDeg[BRZ], g_BrHe[BRZ], g_BrBad[BRZ];
char g_BrR[BRZ * BRZ], g_BrD[BRZ * BRZ];       // danger in 1/80, seconds in 1/25
int g_BrHop[BRZ * BRZ / 2 + 1];                 // two to a cell
int g_BrUsed[2];
ConVar g_cvBrain, g_cvBrTest;
int g_BrNow;                                    // tests: another setting every life
float g_BrLife;

bool Brain(int side) { return g_BrN > 0 && ((g_cvBrTest.BoolValue && g_Self ? g_BrNow : g_cvBrain.IntValue) & side) != 0; }

// tests: how long a hider lasts with every setting, by turns, so that nothing else can make the difference
void BrTest(bool caught)
{
	if (!g_cvBrTest.BoolValue || !g_Self) { g_BrLife = 0.0; return; }
	float now = GetGameTime();
	if (!caught && g_BrLife > 0.0 && now >= g_BrLife && now - g_BrLife < 90.0) return;
	if (g_BrLife > 0.0 && now >= g_BrLife) LogToFileEx("addons/sourcemod/logs/kt_brain.log", "LIFE %d %.1f %d", g_BrNow, now - g_BrLife, caught);
	g_BrLife = now;
	g_BrNow = GetRandomInt(0, 3);
}
float BrR(int t, int c) { return (g_BrR[t * g_BrN + c] & 255) / 80.0; }
float BrD(int a, int b) { return (g_BrD[a * g_BrN + b] & 255) / 25.0; }
int BrHop(int a, int b) { int i = a * g_BrN + b; return (g_BrHop[i >> 1] >> ((i & 1) * 16)) & 0xFFFF; }

void LoadBrain()
{
	g_BrN = 0;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "brain");
	File f = OpenFile(path, "rb");
	if (f == null) return;
	int h[4];
	if (f.Read(h, 4, 4) != 4 || h[0] != 0x3352424B || h[1] != g_FileSize || h[2] != g_N || h[3] < 1 || h[3] > BRZ) { delete f; LogError("%s does not fit this map.", path); return; }
	int z = h[3], q = z * z;
	bool ok = f.Read(view_as<int>(g_BrT), 13, 4) == 13 && f.Read(view_as<int>(g_BrC), 14, 4) == 14 && f.Read(g_BrOf, g_N, 4) == g_N && f.Read(g_BrMid, z, 4) == z && f.Read(view_as<int>(g_BrDeg), z, 4) == z;
	static int b[4096];
	for (int at = 0; ok && at < q; ) { int n = q - at > 4096 ? 4096 : q - at; if (f.Read(b, n, 1) != n) ok = false; for (int i = 0; i < n; i++) g_BrR[at + i] = view_as<char>(b[i]); at += n; }
	for (int at = 0; ok && at < q; ) { int n = q - at > 4096 ? 4096 : q - at; if (f.Read(b, n, 1) != n) ok = false; for (int i = 0; i < n; i++) g_BrD[at + i] = view_as<char>(b[i]); at += n; }
	if (ok && f.Read(g_BrHop, (q + 1) / 2, 4) != (q + 1) / 2) ok = false;
	delete f;
	if (ok) g_BrN = z; else LogError("%s is cut off.", path);
	PrintToServer("[kt_bot] brain: %d zones", g_BrN);
}

int BrZone(int c)
{
	float p[3];
	GetClientAbsOrigin(c, p);
	int n = NodeAt(p, 20.0, 400.0);
	return n < 0 ? -1 : g_BrOf[n];
}

// where somebody in zone a on his way to b is after so many seconds
int BrAlong(int a, int b, float t)
{
	for (int k = 0; k < 6 && a != b; k++) {
		int n = BrHop(a, b);
		float c = BrD(a, n);
		if (n == a || t < c * 0.5) break;
		t -= c; a = n;
	}
	return a;
}

// Every zone for this hider: how soon a seeker is there (g_BrHe), and what speaks against it (g_BrBad)
bool BrLook(int bot)
{
	int me = BrZone(bot), at[4], n;
	if (me < 0) return false;
	for (int i = 1; i <= MaxClients && n < 4; i++) if (IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT) { int z = BrZone(i); if (z >= 0) at[n++] = z; }
	if (!n) return false;
	g_BrUsed[0]++;
	float first[BRZ];
	for (int z = 0; z < g_BrN; z++) first[z] = -1.0;
	for (int z = 0; z < g_BrN; z++) {
		float t = BrD(me, z), he = 30.0, o = 30.0, e, k;
		for (int i = 0; i < n; i++) { float d = BrD(at[i], z); if (d > 10.0) d = 30.0; if (d < he) { o = he; he = d; } else if (d < o) o = d; }
		g_BrHe[z] = he;
		g_BrBad[z] = 0.0;
		if (t > 9.5) continue;
		for (int i = 0; i < n; i++) e += BrR(z, BrAlong(at[i], z, t));
		int hop = BrHop(me, z);
		if (first[hop] < 0.0) { for (int i = 0; i < n; i++) k += BrR(hop, at[i]); first[hop] = 1.0 - Exponential(-k); }
		g_BrBad[z] = g_BrT[7] * (1.0 - Exponential(-e)) + g_BrT[9] * first[hop] - g_BrDeg[z] * g_BrT[8] - (n > 1 ? (o > 6.0 ? 6.0 : o) * g_BrT[6] : 0.0);
	}
	return true;
}
