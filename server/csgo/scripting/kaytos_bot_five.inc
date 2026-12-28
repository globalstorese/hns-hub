// ---------------------------------------------------------------------------
// Five against five. Among themselves when nobody is here: who is caught is out until the game is over (all five, or
// 100 seconds); with people !5v5 fills both teams up with bots. Never in a real match. Part of kaytos_bot.sp.
// ---------------------------------------------------------------------------

bool g_FiveTime, g_Match;
float g_MtFrom, g_MtThird, g_MtWait;
int g_MtLeft;
bool g_WasFive;
ConVar g_cvFive;

public Action Cmd_Five(int c, int args)
{
	char a[8];
	GetCmdArg(1, a, sizeof(a));
	if (!g_Ready) { ReplyToCommand(c, " \x04[KAYTOS]\x01 The bots do not know this map yet. They play on queue_brick-world2."); return Plugin_Handled; }
	if (Blocked()) { ReplyToCommand(c, " \x04[KAYTOS]\x01 No bots during a match."); return Plugin_Handled; }
	g_FiveOn = !StrEqual(a, "off", false) && !StrEqual(a, "0");
	g_Want = 0;
	PrintToChatAll(g_FiveOn ? " \x04[KAYTOS]\x01 5v5 with bots: both teams are filled up. \x03!5v5 off\x01 ends it." : " \x04[KAYTOS]\x01 5v5 with bots is over.");
	return Plugin_Handled;
}

int FiveWant()
{
	if (Blocked() || !g_People) { g_FiveOn = false; return 0; }
	int people;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) >= 2) people++;
	return people > 10 ? 0 : 10 - people;
}

// both teams to five
void FiveTeams()
{
	int t, ct;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) { if (GetClientTeam(i) == CS_TEAM_T) t++; else if (GetClientTeam(i) == CS_TEAM_CT) ct++; }
	for (int i = 1; i <= MaxClients && (t > 5 || ct > 5); i++) if (IsMine(i)) {
		if (GetClientTeam(i) == CS_TEAM_T && t > 5) { CS_SwitchTeam(i, CS_TEAM_CT); CS_RespawnPlayer(i); t--; ct++; }
		else if (GetClientTeam(i) == CS_TEAM_CT && ct > 5) { CS_SwitchTeam(i, CS_TEAM_T); CS_RespawnPlayer(i); ct--; t++; }
	}
}

// The plans they choose from: groups of two or three, the hunter waits for the exits to close or not, and how the
// others weigh the ways out (0 as always, 1 from the simulation: closer in, more in his way). Every game is a try; the
// quickest plan is played most, and against people only that one. Kept in data/kt_bots/<map>.plans
#define PLANS 8
float g_PlSum[PLANS], g_PlN[PLANS];
int g_Plan = 2;
float g_PlC[13] = { 3.15, 1.29, -0.12, 0.47, -0.10, 0.16, 0.0, 0.0, 0.05, 5.79, 1.23, 4.07, -0.11 };

int BestPlan()
{
	int best = 2;                                      // pairs, waiting, as always
	for (int k = 0; k < PLANS; k++) if (g_PlN[k] >= 12.0 && g_PlN[best] >= 12.0 && g_PlSum[k] / g_PlN[k] < g_PlSum[best] / g_PlN[best] - (best == 2 ? 1.5 : 0.0)) best = k;
	return best;
}

void SetPlan(int k)
{
	g_Plan = k;
	g_Split = k & 1 ? 3 : 2;
	g_BoxOn = k & 2 ? 1 : 0;
	if (k & 4) { for (int i = 0; i < 13; i++) g_BrC[i] = g_PlC[i]; g_BrC[13] = 5.5; } else TuneSet(2, false, false);
}

void NextPlan()
{
	int k = BestPlan();
	float total;
	for (int i = 0; i < PLANS; i++) total += g_PlN[i];
	if (GetURandomFloat() < 0.25) k = GetRandomInt(0, PLANS - 1);
	else {
		// the one that may still be the quickest
		float bs = FAR;
		for (int i = 0; i < PLANS; i++) { float v = g_PlN[i] < 1.0 ? -1.0 : g_PlSum[i] / g_PlN[i] - 11.0 * SquareRoot(Logarithm(total + 2.0, 2.7182818) / g_PlN[i]); v += GetURandomFloat() * 0.01; if (v < bs) { bs = v; k = i; } }
	}
	SetPlan(k);
}

void PlanDone(int left, float secs)
{
	if (!g_cvLearn.BoolValue) return;
	g_PlSum[g_Plan] += secs + left * 12.0; g_PlN[g_Plan] += 1.0;
	if (g_PlN[g_Plan] > 300.0) { g_PlSum[g_Plan] *= 0.5; g_PlN[g_Plan] *= 0.5; }       // they get better: newer games count more
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "plans");
	File f = OpenFile(path, "wb");
	if (f == null) return;
	int h[1];
	h[0] = 0x3150544B;
	f.Write(h, 1, 4); f.Write(view_as<int>(g_PlSum), PLANS, 4); f.Write(view_as<int>(g_PlN), PLANS, 4);
	delete f;
}

void LoadPlans()
{
	for (int k = 0; k < PLANS; k++) g_PlSum[k] = g_PlN[k] = 0.0;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "plans");
	File f = OpenFile(path, "rb");
	if (f != null) { int h[1]; if (f.Read(h, 1, 4) == 1 && h[0] == 0x3150544B) { f.Read(view_as<int>(g_PlSum), PLANS, 4); f.Read(view_as<int>(g_PlN), PLANS, 4); } delete f; }
	SetPlan(BestPlan());
}

bool Plays(int i) { return IsClientInGame(i) && GetClientTeam(i) >= CS_TEAM_T; }

// one respawn a tick: all ten at once made one tick take 17 ms
int g_RsQ[MAXPLAYERS + 1], g_RsN; bool g_RsOn;
void Respawn(int c)
{
	int id = GetClientUserId(c);
	for (int i = 0; i < g_RsN; i++) if (g_RsQ[i] == id) return;
	if (g_RsN < sizeof(g_RsQ)) g_RsQ[g_RsN++] = id;
	if (!g_RsOn) { g_RsOn = true; RequestFrame(Frame_Respawn); }
}
public void Frame_Respawn(any none)
{
	if (g_RsN > 0) {
		int c = GetClientOfUserId(g_RsQ[--g_RsN]);
		if (c && Plays(c)) CS_RespawnPlayer(c);
	}
	if (g_RsN > 0) RequestFrame(Frame_Respawn); else g_RsOn = false;
}

// once a second
void FiveKeep(bool on)
{
	float now = GetGameTime();
	if (g_FiveOn) FiveTeams();
	g_FiveTime = on;
	g_cvFive.IntValue = on;
	if (!on) { g_Match = false; g_MtWait = 0.0; if (g_WasFive) { g_WasFive = false; SetPlan(BestPlan()); } if (g_cvSplit.IntValue >= 0) g_Split = g_cvSplit.IntValue; return; }
	g_WasFive = true;
	int t, ct, all;
	for (int i = 1; i <= MaxClients; i++) if (Plays(i)) { all++; if (IsPlayerAlive(i)) { if (GetClientTeam(i) == CS_TEAM_T) t++; else ct++; } }
	if (g_Match) {
		if (t > 0 && now - g_MtFrom < 100.0 && now >= g_MtFrom) return;
		if (!g_People) { PlanDone(t, now - g_MtFrom); LogToFileEx("addons/sourcemod/logs/kt_five.log", "GAME plan %d split %d box %d left %d secs %.0f third %.0f", g_Plan, g_Split, g_BoxOn, t, now - g_MtFrom, g_MtThird); }
		else PrintToChatAll(t ? " \x04[KAYTOS]\x01 Time is up: \x03%d\x01 T still alive. Sides change." : " \x04[KAYTOS]\x01 All five caught in \x03%d\x01 seconds. Sides change.", t ? t : RoundFloat(now - g_MtFrom));
		g_Match = false;
		g_MtWait = now + 2.0;
		for (int i = 1; i <= MaxClients; i++) if (Plays(i)) { if (g_People) CS_SwitchTeam(i, 5 - GetClientTeam(i)); Respawn(i); }
		return;
	}
	if (all < 10) return;
	FiveTeams();
	if (now < g_MtWait && g_MtWait - now < 5.0) return;
	if (t != 5 || ct != 5) { for (int i = 1; i <= MaxClients; i++) if (Plays(i) && !IsPlayerAlive(i)) Respawn(i); return; }
	if (!g_People) NextPlan(); else SetPlan(BestPlan());
	g_Match = true; g_MtFrom = now; g_MtThird = 100.0; g_MtLeft = 5;
}

void FiveDeath(int c)
{
	if (!g_Match || GetClientTeam(c) != CS_TEAM_T) return;
	if (--g_MtLeft == 2) g_MtThird = GetGameTime() - g_MtFrom;
}
