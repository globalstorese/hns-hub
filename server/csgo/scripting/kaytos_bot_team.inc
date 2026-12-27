// ---------------------------------------------------------------------------
// Seekers as a team: one hider at a time, one hunts him, the others close his ways out (the box gets smaller by
// itself, because the best spots are the ones nearest to him that they still reach before he does). Where he is
// likely to run comes from the routes players take, from the way he moves now, and from his own habits.
// Part of kaytos_bot.sp. Habits are kept in data/kt_bots/<map>.habits
// ---------------------------------------------------------------------------

#define HABITS 4096
#define PEOPLE 64

int g_Order[MAXN], g_OrderN, g_From1[MAXN];     // the search round the hider: spots in the order he reaches them
float g_Exit[MAXN];                              // how much of what he can do goes through this spot
bool g_Shut[MAXN];
float g_CoverAt, g_CoverSum, g_PressTill, g_HoldFrom;
int g_CoverN, g_Holds;
ConVar g_cvBox;
float g_Cover;                                  // how much of his ways out is closed, 0 - 1
int g_Target, g_Hunter, g_BoxedN;
float g_TargetAt;
int g_HabAcc[PEOPLE], g_HabCount;
int g_Hab[PEOPLE][HABITS];

int HabitBox(const float p[3])
{
	int i = RoundToFloor((p[0] - g_OX) / 128.0), j = RoundToFloor((p[1] - g_OY) / 128.0), k = RoundToFloor((p[2] + 768.0) / 128.0);
	return ((i & 31) | (j & 31) << 5 | (k & 7) << 10) & (HABITS - 1);
}

int HabitOf(int acc, bool make = false)
{
	if (!acc) return -1;
	for (int i = 0; i < g_HabCount; i++) if (g_HabAcc[i] == acc) return i;
	if (!make) return -1;
	int i = g_HabCount;
	if (i < PEOPLE) g_HabCount++;
	else {
		// full: the one who was here least
		int low = 0x7FFFFFFF;
		for (int k = 0; k < PEOPLE; k++) { int s; for (int b = 0; b < HABITS; b++) s += g_Hab[k][b]; if (s < low) { low = s; i = k; } }
	}
	g_HabAcc[i] = acc;
	for (int b = 0; b < HABITS; b++) g_Hab[i][b] = 0;
	return i;
}

void HabitAdd(int acc, const float p[3])
{
	int i = HabitOf(acc, true);
	if (i < 0) return;
	int b = HabitBox(p);
	if (++g_Hab[i][b] > 20000) for (int k = 0; k < HABITS; k++) g_Hab[i][k] /= 2;
}

public Action Timer_Habit(Handle t)
{
	if (!g_Ready || !g_cvLearn.BoolValue) return Plugin_Continue;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsPlayerAlive(i)) continue;
		float v[3], p[3];
		GetEntPropVector(i, Prop_Data, "m_vecAbsVelocity", v);
		if (v[0] * v[0] + v[1] * v[1] < 14400.0) continue;
		GetClientAbsOrigin(i, p);
		HabitAdd(GetSteamAccountID(i), p);
		g_Dirty = true;
	}
	return Plugin_Continue;
}

void SaveHabits()
{
	if (!g_HabCount) return;
	char path[PLATFORM_MAX_PATH], tmp[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "habits");
	Format(tmp, sizeof(tmp), "%s.tmp", path);
	File f = OpenFile(tmp, "wb");
	if (f == null) return;
	int h[2];
	h[0] = 0x3148544B; h[1] = g_HabCount;
	f.Write(h, 2, 4);
	static int b[HABITS * 2];
	for (int i = 0; i < g_HabCount; i++) {
		int n;
		for (int k = 0; k < HABITS; k++) if (g_Hab[i][k]) { b[n++] = k; b[n++] = g_Hab[i][k]; }
		h[0] = g_HabAcc[i]; h[1] = n;
		f.Write(h, 2, 4);
		if (n) f.Write(b, n, 4);
	}
	delete f;
	DeleteFile(path);
	RenameFile(path, tmp);
}

void LoadHabits()
{
	g_HabCount = 0;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "habits");
	File f = OpenFile(path, "rb");
	if (f == null) return;
	int h[2];
	static int b[HABITS * 2];
	f.Read(h, 2, 4);
	int n = h[0] == 0x3148544B ? h[1] : 0;
	for (int i = 0; i < n && i < PEOPLE; i++) {
		if (f.Read(h, 2, 4) != 2 || h[1] < 0 || h[1] > HABITS * 2 || (h[1] && f.Read(b, h[1], 4) != h[1])) break;
		int q = HabitOf(h[0], true);
		if (q < 0) continue;
		for (int k = 0; k < h[1]; k += 2) if (b[k] >= 0 && b[k] < HABITS) g_Hab[q][b[k]] = b[k + 1];
	}
	delete f;
}

// The hider they all go for now: the one they reach soonest together. They stay on him until he is caught or it
// has taken too long.
void PickTarget()
{
	float now = GetGameTime(), bs = FAR, p[3], q[3];
	int best;
	static float next;
	if (now < next && now > next - 1.0 && g_Target && IsClientInGame(g_Target) && IsPlayerAlive(g_Target) && GetClientTeam(g_Target) == CS_TEAM_T) return;
	next = now + 0.4;
	for (int t = 1; t <= MaxClients; t++) {
		if (!IsClientInGame(t) || !IsPlayerAlive(t) || GetClientTeam(t) != CS_TEAM_T) continue;
		GetClientAbsOrigin(t, q);
		float near = FAR, sum;
		int n;
		for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT) {
			GetClientAbsOrigin(i, p);
			float d = Flat(p, q) + FloatAbs(p[2] - q[2]) * 1.5;
			if (d < near) near = d;
			sum += d; n++;
		}
		if (!n) continue;
		float s = near + sum / n * 0.5;
		if (t == g_Target && now - g_TargetAt < 20.0) s = s * 0.5 - 100.0;
		if (s < bs) { bs = s; best = t; }
	}
	if (best != g_Target || now - g_TargetAt > 20.0) { g_Target = best; g_TargetAt = now; g_Hunter = 0; }
	if (!best) return;
	// the nearest hunts; no swapping back and forth
	GetClientAbsOrigin(best, q);
	bs = FAR;
	int h;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT) {
		GetClientAbsOrigin(i, p);
		float d = Flat(p, q) + FloatAbs(p[2] - q[2]) * 1.5;
		if (i == g_Hunter) d *= 0.7;
		if (d < bs) { bs = d; h = i; }
	}
	g_Hunter = h;
	if (g_cvDebug.IntValue) {
		static float said;
		if (now - said > 1.0 || now < said) {
			said = now;
			float x[3];
			GetClientAbsOrigin(h, x);
			for (int i = 1; i <= MaxClients; i++) if (i != h && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT) {
				GetClientAbsOrigin(i, p);
				float a1 = RadToDeg(ArcTangent2(x[1] - q[1], x[0] - q[0])), a2 = RadToDeg(ArcTangent2(p[1] - q[1], p[0] - q[0]));
				LogToFileEx("addons/sourcemod/logs/kt_bot.log", "BOX hunter %.0f blocker %.0f angle %.0f", Flat(x, q), Flat(p, q), FloatAbs(Norm(a1 - a2)));
			}
		}
	}
}

// Both searches are done (his own, and the one round the hider): the way out that is worth most to close, of those
// nobody else closes. -1 if there is none he can reach in time.
int CloseExit(int bot, int e)
{
	float ep[3], q[3], pos[8][3];
	bool hunts[8];
	int mates;
	GetClientAbsOrigin(e, ep);
	for (int i = 1; i <= MaxClients && mates < 8; i++) if (i != bot && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT) {
		hunts[mates] = i == g_Hunter || !IsMine(i);
		if (!hunts[mates] && g_CutTo[i] >= 0) NodePos(g_CutTo[i], pos[mates++]); else { hunts[mates] = true; GetClientAbsOrigin(i, pos[mates++]); }
	}
	float hx, hy, hl;
	if (g_Hunter && IsClientInGame(g_Hunter)) { GetClientAbsOrigin(g_Hunter, q); hx = ep[0] - q[0]; hy = ep[1] - q[1]; hl = SquareRoot(hx * hx + hy * hy); if (hl > 1.0) { hx /= hl; hy /= hl; } }
	int hab = IsFakeClient(e) ? -1 : HabitOf(GetSteamAccountID(e));
	float total, all, shut;
	float w0 = 1.5, w1 = 0.8, w2 = 0.1, w3 = 1.0, w4 = 0.05, w5 = 0.12, w6 = 0.2, w12 = 0.7;
	int ez = -1;
	if (Brain(2)) { w0 = g_BrC[0]; w1 = g_BrC[1]; w2 = g_BrC[2]; w3 = g_BrC[3]; w4 = g_BrC[4]; w5 = g_BrC[5]; w6 = g_BrC[6]; w12 = g_BrC[12]; ez = BrZone(e); g_BrUsed[1]++; }
	for (int i = 0; i < g_OrderN; i++) {
		int n = g_Order[i], f = g_From1[n];
		float t1 = g_D[1][n];
		g_Exit[n] = 0.0;
		g_Shut[n] = f >= 0 && g_Shut[f];
		NodePos(n, q);
		for (int m = 0; m < mates && !g_Shut[n]; m++) {
			float d = Flat(q, pos[m]), dz = FloatAbs(q[2] - pos[m][2]);
			if (hunts[m] ? (d + dz * 2.0) / 265.0 < t1 - 0.1 : d < 130.0 && dz < 90.0) g_Shut[n] = true;
		}
		if (t1 < 0.8) continue;
		// how likely he goes there
		float x = q[0] - ep[0], y = q[1] - ep[1], l = SquareRoot(x * x + y * y), w = g_Heat[n] > 40 ? 2.0 : g_Heat[n] > 5 ? 1.4 : 1.0;
		if (l > 1.0) { float dir = 1.0 + w12 * (x * hx + y * hy) / l; w *= dir > 0.05 ? dir : 0.05; }
		if (hab >= 0) { int k = g_Hab[hab][HabitBox(q)]; w *= 1.0 + (k > 40 ? 40 : k) * 0.075; }
		all += w;
		if (g_Shut[n] || g_D[0][n] < t1 - 0.1) shut += w;
		if (g_Shut[n]) continue;
		g_Exit[n] = w;
		total += w;
	}
	if (all > 0.0) { g_Cover = shut / all; g_CoverAt = GetGameTime(); g_CoverSum += g_Cover; g_CoverN++; }
	if (total <= 0.0) return -1;
	for (int i = g_OrderN - 1; i > 0; i--) { int f = g_From1[g_Order[i]]; if (f >= 0) g_Exit[f] += g_Exit[g_Order[i]]; }
	int best = -1;
	float bs = -FAR;
	for (int i = 0; i < g_OrderN; i++) {
		int n = g_Order[i];
		float t0 = g_D[0][n], t1 = g_D[1][n], late = t0 - t1 + 0.1;
		if (g_Shut[n] || t1 < 0.3 || late > 2.6 || g_Info[n] & (3 << 21)) continue;
		// he comes too late for the trunk of the tree: then the branches on the far side, seen from the hunter
		NodePos(n, q);
		float x = q[0] - ep[0], y = q[1] - ep[1], l = SquareRoot(x * x + y * y);
		float s = SquareRoot(g_Exit[n] / total) * w0 + (l > 60.0 ? (x * hx + y * hy) / l * w1 : -0.4) - (late > 0.0 ? w2 + late * w3 : 0.0) - t0 * w4 - (1.0 - g_Head[n]) * w5;
		if (ez >= 0 && g_BrOf[n] >= 0) s += g_BrC[7] * (1.0 - Exponential(-BrR(ez, g_BrOf[n])));
		if (g_CutTo[bot] >= 0) { float o[3]; NodePos(g_CutTo[bot], o); if (Flat(o, q) < 130.0) s += w6; }
		if (s > bs) { bs = s; best = n; }
	}
	if (best >= 0 && g_D[0][best] <= g_D[1][best]) g_BoxedN++;
	return best;
}

// The hunter of a team does not rush in while the ways out are open: that only drives the hider away. He comes along
// at a distance, always moving, on his side - and goes in as soon as most of them are closed, or it takes too long.
int Shadow(int bot, int e)
{
	float now = GetGameTime(), T0 = g_Far0[bot];
	bool brain = Brain(2);
	if (!g_cvBox.BoolValue || T0 < (brain ? g_BrC[10] : 0.9) || T0 > (brain ? g_BrC[11] : 2.8) || now < g_PressTill || now - g_CoverAt > 1.5) return -1;
	if (g_HoldFrom <= 0.0 || now - g_HoldFrom > 12.0) g_HoldFrom = now;
	if (g_Cover > (brain ? g_BrC[8] : 0.68) || now - g_HoldFrom > (brain ? g_BrC[9] : 6.0)) { g_PressTill = now + 4.0; g_HoldFrom = 0.0; return -1; }
	float ep[3], bp[3], q[3], hx, hy, hl;
	GetClientAbsOrigin(e, ep); GetClientAbsOrigin(bot, bp);
	hx = bp[0] - ep[0]; hy = bp[1] - ep[1]; hl = SquareRoot(hx * hx + hy * hy);
	if (hl < 1.0) return -1;
	int best = -1;
	float bs = FAR;
	for (int i = 0; i < g_OrderN; i += 2) {
		int n = g_Order[i];
		float t1 = g_D[1][n], t0 = g_D[0][n];
		if (t1 < 1.0 || t1 > 2.0 || t0 > 1.6 || t0 < 0.35 || g_Free[n] < 2 || g_Info[n] & (3 << 21)) continue;
		NodePos(n, q);
		float x = q[0] - ep[0], y = q[1] - ep[1], l = SquareRoot(x * x + y * y);
		if (l < 1.0) continue;
		float s = FloatAbs(t1 - 1.4) + FloatAbs(t0 - 0.8) * 0.5 - (x * hx + y * hy) / (l * hl) * 0.7 + (1.0 - g_Head[n]) * 0.6 + GetURandomFloat() * 0.15;
		if (s < bs) { bs = s; best = n; }
	}
	if (best >= 0) g_Holds++;
	return best;
}
