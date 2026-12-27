// ---------------------------------------------------------------------------
// The planner (extension kaytos_planner, source in tools/train): plays dozens of short plans forward in a copy of the
// game's movement and takes the best. The plugin tells it where everybody is and presses the keys it asks for.
// Without the extension or its map file (data/kt_bots/<map>.kpn) everything stays as it was. Part of kaytos_bot.sp.
// ---------------------------------------------------------------------------

native bool KPlan_Load(const char[] path);
native void KPlan_State(int client, int team, const float p[3], const float v[3], float yaw, int flags, const float ladder[3], float now);
native int KPlan_Run(int client, int every, int plans, float o[8]);
native void KPlan_Gone(int client);
native bool KPlan_Info(int client, float o[8]);
native void KPlan_Who(int client, int account);
native int KPlan_WhoSave(const char[] path);
native int KPlan_WhoLoad(const char[] path);
native void KPlan_Set(int number, float value);
native int KPlan_Diag(int which, char[] out, int len);
native bool KPlan_WhoInfo(int client, float o[4]);

ConVar g_cvPlan, g_cvPlanN, g_cvGroup, g_cvHunters;
bool g_PlanOk, g_PlanWho, g_PlHold[MAXPLAYERS + 1];
int g_WhoN;
int g_PlanTk, g_PlanUsed[2], g_PlanNot;
float g_PlanSum, g_PlanMax, g_PlSp[4];
int g_PlSpN[4], g_PlBump[4];

void PlanStart()
{
	g_cvPlan = CreateConVar("kt_bot_plan", "3", "Bots that plan ahead: 1 hiders, 2 seekers, 3 both, 0 off", _, true, 0.0, true, 3.0);
	g_cvPlanN = CreateConVar("kt_bot_plans", "32", "How many plans a bot tries, 16 times a second", _, true, 4.0, true, 200.0);
	g_cvGroup = CreateConVar("kt_bot_group", "5", "How many seekers agree on one hider before the next one gets a group: 5 = all on one, 2 = pairs", _, true, 1.0, true, 5.0);
	g_cvHunters = CreateConVar("kt_bot_hunters", "3", "How many of a group chase; the others cut him off", _, true, 1.0, true, 5.0);
	g_cvGroup.AddChangeHook(PlanTeam); g_cvHunters.AddChangeHook(PlanTeam);
	RegServerCmd("kt_planwho", Cmd_PlanWho, "Who goes for whom");
	RegServerCmd("kt_plandiag", Cmd_PlanDiag, "Tests: the copy against the real thing");
	RegServerCmd("kt_planinfo", Cmd_PlanInfo, "What the planner costs and does");
}

public void PlanTeam(ConVar c, const char[] a, const char[] b)
{
	if (!g_PlanOk || GetFeatureStatus(FeatureType_Native, "KPlan_Set") != FeatureStatus_Available) return;
	KPlan_Set(29, g_cvGroup.FloatValue); KPlan_Set(30, g_cvHunters.FloatValue);
}

void PlanMap()
{
	g_PlanOk = false;
	if (GetFeatureStatus(FeatureType_Native, "KPlan_Load") != FeatureStatus_Available) return;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "kpn");
	if (!FileExists(path)) return;
	g_PlanOk = KPlan_Load(path);
	PlanTeam(null, "", "");
	// what each player does (kept on the server only)
	g_PlanWho = GetFeatureStatus(FeatureType_Native, "KPlan_Who") == FeatureStatus_Available;
	if (g_PlanWho) { DataPath(path, sizeof(path), "who"); g_WhoN = KPlan_WhoLoad(path); }
}

void PlanSave()
{
	if (!g_PlanOk || !g_PlanWho) return;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "who");
	g_WhoN = KPlan_WhoSave(path);
}

public Action Cmd_PlanInfo(int args)
{
	if (args) PlanMap();
	int hold; for (int i = 1; i <= MaxClients; i++) if (g_PlHold[i] && IsClientInGame(i)) hold++;
	PrintToServer("holding a way out now %d | players known %d", hold, g_WhoN);
	for (int i = 1; g_PlanWho && i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) { float w[4]; if (KPlan_WhoInfo(i, w)) PrintToServer("  %N: %.0f habits, near %.0f, turned back %.0f", i, w[1], w[2], w[3]); }
	PrintToServer("planner ok %d on %d | plans %d not %d | %.2f ms a tick, most %.1f | speed old T %.0f CT %.0f, planner T %.0f CT %.0f | bumps/min old %.1f %.1f planner %.1f %.1f", g_PlanOk, g_cvPlan.IntValue, g_PlanUsed[0] + g_PlanUsed[1], g_PlanNot, g_PlanTk ? g_PlanSum * 1000.0 / g_PlanTk : 0.0, g_PlanMax * 1000.0,
		PSp(0), PSp(1), PSp(2), PSp(3), PBu(0), PBu(1), PBu(2), PBu(3));
	g_PlanUsed[0] = g_PlanUsed[1] = g_PlanNot = g_PlanTk = 0; g_PlanSum = g_PlanMax = 0.0;
	for (int k = 0; k < 4; k++) { g_PlSp[k] = 0.0; g_PlSpN[k] = g_PlBump[k] = 0; }
	return Plugin_Handled;
}
public Action Cmd_PlanDiag(int args)
{
	if (GetFeatureStatus(FeatureType_Native, "KPlan_Diag") != FeatureStatus_Available) return Plugin_Handled;
	char b[1000];
	int n = KPlan_Diag(-1, b, sizeof(b));
	PrintToServer("DIAG %s", b);
	for (int i = 0; i < n; i++) { KPlan_Diag(i, b, sizeof(b)); PrintToServer("DX %s", b); }
	return Plugin_Handled;
}
float PSp(int k) { return g_PlSpN[k] ? g_PlSp[k] / g_PlSpN[k] : 0.0; }
float PBu(int k) { return g_PlSpN[k] ? g_PlBump[k] * 60.0 / (g_PlSpN[k] * g_Dt) : 0.0; }

public Action Cmd_PlanWho(int args)
{
	float o[8];
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT && KPlan_Info(i, o)) { int t = RoundFloat(o[5]); PrintToServer("CT %d on %d %s", i, t, g_PlHold[i] ? "cuts off" : "chases"); }
	return Plugin_Handled;
}
bool PlanFor(int c) { return g_PlanOk && g_cvPlan.IntValue & (GetClientTeam(c) == CS_TEAM_CT ? 2 : 1) && g_Gs2 && !g_Practice[c] && !Blocked(); }

// every tick: where everybody is
void PlanFrame()
{
	if (!g_PlanOk || !g_cvPlan.IntValue || Blocked()) return;
	bool any;
	for (int i = 1; i <= MaxClients && !any; i++) if (g_Bot[i] && IsClientInGame(i)) any = true;
	if (!any) return;
	g_PlanTk++;
	float p[3], v[3], a[3], l[3], now = GetGameTime();
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || GetClientTeam(i) < 2) continue;
		if (!IsPlayerAlive(i) || g_Practice[i]) { KPlan_Gone(i); continue; }
		if (g_PlanWho) KPlan_Who(i, IsFakeClient(i) ? 0 : GetSteamAccountID(i));
		MoveType mt = GetEntityMoveType(i);
		GetClientAbsOrigin(i, p); GetEntPropVector(i, Prop_Data, "m_vecAbsVelocity", v);
		if (g_Bot[i]) a[1] = g_Yaw[i]; else GetClientEyeAngles(i, a);
		int f = GetEntityFlags(i), fl = (f & FL_ONGROUND ? 1 : 0) | (f & FL_DUCKING ? 4 : 0) | (g_JumpHeld[i] ? 8 : 0) | ((1 + RoundFloat(GetEntPropFloat(i, Prop_Send, "m_flDuckAmount") * 1000.0)) << 8);
		if (mt == MOVETYPE_LADDER) { fl = (fl & ~1) | 2; GetEntPropVector(i, Prop_Send, "m_vecLadderNormal", l); }
		KPlan_State(i, GetClientTeam(i) == CS_TEAM_CT ? 0 : 1, p, v, a[1], fl, l, now);
	}
}

// how fast and how clean they are, old way and new
void PlanCount(int c, bool planned)
{
	static float was[MAXPLAYERS + 1]; static bool gr[MAXPLAYERS + 1];
	float v[3]; GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
	float s = SquareRoot(v[0] * v[0] + v[1] * v[1]); bool g = !!(GetEntityFlags(c) & FL_ONGROUND), lad = GetEntityMoveType(c) == MOVETYPE_LADDER;
	int k = (planned ? 2 : 0) + (GetClientTeam(c) == CS_TEAM_CT ? 1 : 0);
	g_PlSp[k] += s; g_PlSpN[k]++;
	if (was[c] - s > 55.0 && was[c] > 150.0 && !lad && !(gr[c] && !g)) g_PlBump[k]++;
	was[c] = lad ? 0.0 : s; gr[c] = g;
}

bool PlanRun(int c, int &buttons, float vel[3])
{
	float o[8], t = GetEngineTime();
	int ok = KPlan_Run(c, 2, g_cvPlanN.IntValue, o);
	t = GetEngineTime() - t;
	g_PlanSum += t; if (t > g_PlanMax) g_PlanMax = t;
	g_PlHold[c] = ok == 2;
	if (!ok) { g_PlanNot++; return false; }
	g_PlanUsed[GetClientTeam(c) == CS_TEAM_CT ? 1 : 0]++;
	// he presses what the planner says; the old way of thinking starts afresh when it is needed again
	g_Way[c] = -1; g_PathN[c] = 0; g_HopTo[c] = -1; g_NextPlan[c] = 0.0; g_TkOn[c] = false; g_GsLeft[c] = 0;
	g_Yaw[c] = Norm(g_Yaw[c] + o[0]);
	float d = o[6] - g_Pitch[c], m = 500.0 * g_Dt;
	g_Pitch[c] += d > m ? m : d < -m ? -m : d;
	vel[0] = o[1] * 450.0; vel[1] = o[2] * 450.0;
	if (o[1] > 0.0) buttons |= IN_FORWARD; else if (o[1] < 0.0) buttons |= IN_BACK;
	if (o[2] > 0.0) buttons |= IN_MOVERIGHT; else if (o[2] < 0.0) buttons |= IN_MOVELEFT;
	if (o[3] > 0.0) buttons |= IN_JUMP;
	if (o[4] > 0.0) buttons |= IN_DUCK;
	if (o[5] > 0.0) { float p[3], v[3]; GetClientAbsOrigin(c, p); GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v); g_GsAt[c] = GetGameTime(); g_GsHops++; GsHop(c, p, v); }
	int e = RoundToNearest(o[7]);
	if (e > 0 && e <= MaxClients && IsClientInGame(e) && IsPlayerAlive(e)) {
		// somebody else within reach is as good
		float a[3], b[3], bd; GetClientAbsOrigin(c, a); GetClientAbsOrigin(e, b); bd = GetVectorDistance(a, b);
		if (bd > 120.0) for (int i = 1; i <= MaxClients; i++) if (i != e && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_T) { GetClientAbsOrigin(i, b); float q = GetVectorDistance(a, b); if (q < 120.0 && q < bd) { bd = q; e = i; } }
		g_Enemy[c] = e;
	} else if (GetClientTeam(c) == CS_TEAM_T) g_Enemy[c] = 0;
	return true;
}
