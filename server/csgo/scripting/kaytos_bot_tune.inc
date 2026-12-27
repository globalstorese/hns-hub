// ---------------------------------------------------------------------------
// Learning tactics on the server itself: alone, three against one, both sides weigh places a little differently every
// life. What makes a hider last longer stays with the hiders, what catches him sooner with the seekers. Every fourth
// life compares the learned numbers with the old ones; against people only what has won that. Part of kaytos_bot.sp.
// data/kt_bots/<map>.tuned
// ---------------------------------------------------------------------------

#define TUNE_T 13
#define TUNE_C 13
float g_TuBaseT[TUNE_T] = { 1.0, 1.2, 0.35, 1.6, 2.2, 8.0, 0.0, 0.0, 0.0, 0.0, 0.8, 3.0, 9.0 };
float g_TuSizeT[TUNE_T] = { 0.3, 0.4, 0.2, 0.0, 0.0, 0.0, 0.3, 1.5, 0.5, 1.0, 0.0, 0.8, 1.5 };
float g_TuBaseC[TUNE_C] = { 1.5, 0.8, 0.1, 1.0, 0.05, 0.12, 0.2, 0.0, 0.68, 6.0, 0.9, 2.8, 0.7 };
float g_TuSizeC[TUNE_C] = { 0.5, 0.3, 0.1, 0.4, 0.06, 0.12, 0.15, 1.5, 0.2, 2.0, 0.25, 0.7, 0.3 };
float g_TuT[TUNE_T], g_TuC[TUNE_C], g_TuZT[TUNE_T], g_TuZC[TUNE_C];      // learned, and what is tried in this life
float g_TuMean = 2.3, g_TuSum[4], g_TuN[4];                              // comparisons: 1 = learned hider, 2 = learned seekers
int g_TuLives, g_TuKind = -1;                                             // -1 no life, 0 - 3 comparison, 4 trying
float g_TuFrom;
ConVar g_cvTune;

// better than the old numbers for sure? side 1 hiders, 2 seekers
bool TuneWon(int side)
{
	if (g_TuN[0] < 60.0 || g_TuN[side] < 60.0) return false;
	float a = g_TuSum[0] / g_TuN[0], b = g_TuSum[side] / g_TuN[side];
	return side == 1 ? b > a + 0.1 : b < a - 0.1;
}

void TuneSet(int side, bool learned, bool trying)
{
	if (side == 1) for (int i = 0; i < TUNE_T; i++) g_BrT[i] = g_TuBaseT[i] + (learned ? g_TuT[i] + (trying ? g_TuZT[i] * 0.6 : 0.0) : 0.0) * g_TuSizeT[i];
	else {
		for (int i = 0; i < TUNE_C; i++) g_BrC[i] = g_TuBaseC[i] + (learned ? g_TuC[i] + (trying ? g_TuZC[i] * 0.6 : 0.0) : 0.0) * g_TuSizeC[i];
		if (g_BrC[8] < 0.05) g_BrC[8] = 0.05;
		if (g_BrC[9] < 0.5) g_BrC[9] = 0.5;
		g_BrC[13] = 5.5;
	}
}

float TuneGauss() { return SquareRoot(-2.0 * Logarithm(GetURandomFloat() + 0.0000001, 2.7182818)) * Cosine(6.2831853 * GetURandomFloat()); }

// once a second
void TuneKeep()
{
	if (!g_BrN) return;
	int t, ts, cts;
	for (int i = 1; i <= MaxClients; i++) if (IsMine(i) && IsPlayerAlive(i)) { if (GetClientTeam(i) == CS_TEAM_T) { t = i; ts++; } else cts++; }
	if (!g_cvTune.BoolValue || !g_Self || g_People || g_FiveTime) {
		if (g_TuKind != -2) { g_TuKind = -2; TuneSet(1, TuneWon(1), false); SetPlan(BestPlan()); }
		return;
	}
	float now = GetGameTime();
	if (g_TuKind >= 0) { if (now - g_TuFrom > 90.0 || now < g_TuFrom) TuneEnd(true); return; }
	if (ts != 1 || cts < 2) return;
	// a new life, somewhere all of them need a few seconds to
	int at[4], n;
	for (int i = 1; i <= MaxClients && n < 4; i++) if (i != t && IsMine(i) && IsPlayerAlive(i)) { int z = BrZone(i); if (z >= 0) at[n++] = z; }
	for (int k = 0; k < 200; k++) {
		int z = GetRandomInt(0, g_BrN - 1);
		float near = 99.0;
		for (int i = 0; i < n; i++) { float d = BrD(at[i], z); if (d < near) near = d; }
		if (near < 2.5 || near > 6.0 || g_Free[g_BrMid[z]] < 2 || g_Info[g_BrMid[z]] & (3 << 21)) continue;
		float a[3], stop[3];
		NodePos(g_BrMid[z], a);
		a[2] += 1.0;
		ResetBot(t);
		TeleportEntity(t, a, NULL_VECTOR, stop);
		break;
	}
	g_TuFrom = now;
	g_TuKind = GetRandomInt(0, 2) ? 4 : GetRandomInt(0, 3);
	for (int i = 0; i < TUNE_T; i++) g_TuZT[i] = TuneGauss();
	for (int i = 0; i < TUNE_C; i++) g_TuZC[i] = TuneGauss();
	TuneSet(1, g_TuKind == 4 || (g_TuKind & 1) != 0, g_TuKind == 4);
	TuneSet(2, g_TuKind == 4 || (g_TuKind & 2) != 0, g_TuKind == 4);
}

void TuneEnd(bool away = false)
{
	if (g_TuKind < 0) return;
	float secs = GetGameTime() - g_TuFrom, y = Logarithm(1.0 + (secs > 0.0 ? secs : 0.0), 2.7182818);
	g_TuLives++;
	if (g_TuKind < 4) {
		if (g_TuN[g_TuKind] > 400.0) { g_TuSum[g_TuKind] *= 0.995; g_TuN[g_TuKind] *= 0.995; }
		g_TuSum[g_TuKind] += y; g_TuN[g_TuKind] += 1.0;
	} else {
		float adv = y - g_TuMean;
		g_TuMean += adv * 0.02;
		adv = adv > 1.5 ? 1.5 : adv < -1.5 ? -1.5 : adv;
		for (int i = 0; i < TUNE_T; i++) if (g_TuSizeT[i] > 0.0) g_TuT[i] = Lim(g_TuT[i] * 0.9997 + 0.02 * adv * g_TuZT[i]);
		for (int i = 0; i < TUNE_C; i++) g_TuC[i] = Lim(g_TuC[i] * 0.9997 - 0.02 * adv * g_TuZC[i]);
	}
	g_TuKind = -1;
	g_Dirty = true;
	if (g_TuLives % 100 == 0) {
		char s[256], c[256];
		for (int i = 0; i < TUNE_T; i++) Format(s, sizeof(s), "%s %.2f", s, g_TuT[i]);
		for (int i = 0; i < TUNE_C; i++) Format(c, sizeof(c), "%s %.2f", c, g_TuC[i]);
		LogToFileEx("addons/sourcemod/logs/kt_tune.log", "%d lives | old/old %.1f s (%.0f), learned T %.1f s (%.0f), learned CT %.1f s (%.0f), both %.1f s (%.0f) | used T %d CT %d | T%s | CT%s", g_TuLives, TuneSecs(0), g_TuN[0], TuneSecs(1), g_TuN[1], TuneSecs(2), g_TuN[2], TuneSecs(3), g_TuN[3], TuneWon(1), TuneWon(2), s, c);
	}
	if (away) for (int i = 1; i <= MaxClients; i++) if (IsMine(i) && GetClientTeam(i) == CS_TEAM_T) CS_RespawnPlayer(i);
}

float Lim(float x) { return x > 3.0 ? 3.0 : x < -3.0 ? -3.0 : x; }
float TuneSecs(int k) { return g_TuN[k] > 0.0 ? Exponential(g_TuSum[k] / g_TuN[k]) - 1.0 : 0.0; }

void SaveTune()
{
	if (!g_TuLives) return;
	char path[PLATFORM_MAX_PATH], tmp[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "tuned");
	Format(tmp, sizeof(tmp), "%s.tmp", path);
	File f = OpenFile(tmp, "wb");
	if (f == null) return;
	int h[2];
	h[0] = 0x3154544B; h[1] = g_TuLives;
	f.Write(h, 2, 4);
	f.Write(view_as<int>(g_TuT), TUNE_T, 4); f.Write(view_as<int>(g_TuC), TUNE_C, 4);
	f.Write(view_as<int>(g_TuSum), 4, 4); f.Write(view_as<int>(g_TuN), 4, 4);
	delete f;
	DeleteFile(path);
	RenameFile(path, tmp);
}

void LoadTune()
{
	g_TuKind = -1; g_TuLives = 0;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "tuned");
	File f = OpenFile(path, "rb");
	if (f != null) {
		int h[2];
		if (f.Read(h, 2, 4) == 2 && h[0] == 0x3154544B) {
			g_TuLives = h[1];
			f.Read(view_as<int>(g_TuT), TUNE_T, 4); f.Read(view_as<int>(g_TuC), TUNE_C, 4);
			f.Read(view_as<int>(g_TuSum), 4, 4); f.Read(view_as<int>(g_TuN), 4, 4);
		}
		delete f;
	}
	TuneSet(1, TuneWon(1), false); TuneSet(2, TuneWon(2), false);
}
