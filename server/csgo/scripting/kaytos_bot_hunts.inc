// ---------------------------------------------------------------------------
// Rounds against real players: how long each hider lived, how he was caught and what was going on, one line each in
// logs/kt_hunts_YYYYMM.csv. What works against people is used more: dodges and fakes by how close the seeker is, and
// from how far a stab still hits. Also !hunt: three bots after one player. Part of kaytos_bot.sp.
// Kept in data/kt_bots/lessons.txt (one line of numbers)
// ---------------------------------------------------------------------------

float g_HnFrom[MAXPLAYERS + 1], g_HnNear[MAXPLAYERS + 1], g_HnClose[MAXPLAYERS + 1], g_HnCover[MAXPLAYERS + 1];
int g_HnMost[MAXPLAYERS + 1], g_HnJukes[MAXPLAYERS + 1], g_HnSaved;
int g_HuntT;                           // userid of the player three bots hunt
ConVar g_cvHunt;

// 0 dodge, 1 fake; by distance; tried and lived
#define NEAR 4
int g_TrTry[2][NEAR], g_TrOk[2][NEAR], g_TrBin[MAXPLAYERS + 1];
float g_TrAt[MAXPLAYERS + 1];
int g_TrWhat[MAXPLAYERS + 1];
// stabs: standing or moving across, he on the ground or in the air
float g_Reach[4] = { 45.5, ... };
int g_StTry[4], g_StOk[4], g_StBin[MAXPLAYERS + 1];
float g_StAt[MAXPLAYERS + 1];

bool Person(int c) { return c > 0 && c <= MaxClients && IsClientInGame(c) && !IsFakeClient(c); }

int TrickBin(float d) { int b = RoundToFloor(d / 160.0); return b >= NEAR ? NEAR - 1 : b; }

// does it work against people at this distance? what mostly fails is only tried now and then
bool Works(int what, int e, float d)
{
	if (!Person(e)) return true;
	int b = TrickBin(d);
	float r = (g_TrOk[what][b] + 2.0) / (g_TrTry[what][b] + 3.0);
	return r > 0.5 || GetURandomFloat() < r * 0.6;
}

void Tricked(int c, int e, int what, float d)
{
	g_HnJukes[c]++;
	if (!Person(e)) return;
	g_TrWhat[c] = what; g_TrBin[c] = TrickBin(d); g_TrAt[c] = GetGameTime();
	g_TrTry[what][g_TrBin[c]]++;
}

void HuntStart(int c) { g_HnFrom[c] = GetGameTime(); g_HnNear[c] = 9999.0; g_HnClose[c] = g_HnCover[c] = 0.0; g_HnMost[c] = g_HnJukes[c] = 0; g_TrAt[c] = 0.0; }

public Action Timer_Hunts(Handle t)
{
	if (!g_Ready) return Plugin_Continue;
	float now = GetGameTime(), p[3], q[3];
	for (int c = 1; c <= MaxClients; c++) {
		// he lived through the trick
		if (g_TrAt[c] > 0.0 && now - g_TrAt[c] > 2.5) { if (IsClientInGame(c) && IsPlayerAlive(c)) g_TrOk[g_TrWhat[c]][g_TrBin[c]]++; g_TrAt[c] = 0.0; g_Dirty = true; }
		if (g_StAt[c] > 0.0 && now - g_StAt[c] > 0.25) { Stabbed(c, false); }
		if (!IsClientInGame(c) || !IsPlayerAlive(c) || GetClientTeam(c) != CS_TEAM_T) continue;
		GetClientAbsOrigin(c, p);
		int n;
		float d = 9999.0;
		for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT) { n++; GetClientAbsOrigin(i, q); float x = GetVectorDistance(p, q); if (x < d) d = x; }
		if (n > g_HnMost[c]) g_HnMost[c] = n;
		if (d < g_HnNear[c]) g_HnNear[c] = d;
		if (d < 400.0) g_HnClose[c] += 0.25;
	}
	return Plugin_Continue;
}

void Stabbed(int c, bool hit)
{
	int b = g_StBin[c];
	g_StAt[c] = 0.0;
	g_StTry[b]++;
	if (hit) { g_StOk[b]++; g_Reach[b] += 0.12; } else g_Reach[b] -= 0.9;           // steady at about nine of ten
	g_Reach[b] = g_Reach[b] > 48.0 ? 48.0 : g_Reach[b] < 42.0 ? 42.0 : g_Reach[b];
	g_Dirty = true;
}

public void Event_Hurt(Event e, const char[] n, bool d)
{
	int a = GetClientOfUserId(e.GetInt("attacker"));
	if (IsMine(a) && g_StAt[a] > 0.0) Stabbed(a, true);
}

// what a bot was doing, for the list
void Doing(int c, char[] out, int len)
{
	if (!IsMine(c)) { strcopy(out, len, "-"); return; }
	static char kind[6][] = { "drop", "jump", "ladder up", "ladder down", "copied jump", "water" };
	if (g_Way[c] >= 0) strcopy(out, len, kind[g_WT[g_Way[c]]]);
	else if (g_HopTo[c] >= 0) strcopy(out, len, "hop");
	else strcopy(out, len, g_PathN[c] > 0 ? g_RouteOf[c] >= 0 ? "route" : "path" : "no path");
}

void HuntEnd(int c, int by)
{
	if (!g_HnFrom[c] || !g_Ready) return;
	float now = GetGameTime(), secs = now - g_HnFrom[c];
	g_HnFrom[c] = 0.0;
	g_TrAt[c] = 0.0;
	if (secs < 1.0 || g_Practice[c] || !by || (!Person(c) && !Person(by))) return;
	char path[PLATFORM_MAX_PATH], day[8], what[16], his[16], line[400];
	FormatTime(day, sizeof(day), "%Y%m");
	BuildPath(Path_SM, path, sizeof(path), "logs/kt_hunts_%s.csv", day);
	bool fresh = !FileExists(path);
	File f = OpenFile(path, "a");
	if (f == null) return;
	if (fresh) f.WriteLine("time,map,hider,seeker,seconds,seekers,nearest_before,seconds_close,tricks,x,y,z,hider_speed,seeker_speed,hider_air,hider_doing,seeker_doing,boxed_in,on_ladder");
	float p[3], v[3], w[3];
	GetClientAbsOrigin(c, p);
	GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
	GetEntPropVector(by, Prop_Data, "m_vecAbsVelocity", w);
	Doing(c, what, sizeof(what)); Doing(by, his, sizeof(his));
	FormatEx(line, sizeof(line), "%d,%s,%s,%s,%.1f,%d,%.0f,%.1f,%d,%.0f,%.0f,%.0f,%.0f,%.0f,%d,%s,%s,%.2f,%d", GetTime(), g_Map, Person(c) ? "player" : "bot", Person(by) ? "player" : "bot", secs, g_HnMost[c], g_HnNear[c], g_HnClose[c], g_HnJukes[c], p[0], p[1], p[2],
		SquareRoot(v[0] * v[0] + v[1] * v[1]), SquareRoot(w[0] * w[0] + w[1] * w[1]), !(GetEntityFlags(c) & FL_ONGROUND), what, his, g_TmCover[c], GetEntityMoveType(c) == MOVETYPE_LADDER);
	f.WriteLine("%s", line);
	delete f;
	g_HnSaved++;
	// caught there by a person: not a good way out
	if (Person(by)) { int n = NodeAt(p, 20.0, 120.0); if (n >= 0) { g_Bad[n] += 3; g_Dirty = true; } }
}

void SaveLessons()
{
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/kt_bots/lessons.txt");
	File f = OpenFile(path, "w");
	if (f == null) return;
	char line[400];
	int n;
	for (int k = 0; k < 2; k++) for (int b = 0; b < NEAR; b++) n += FormatEx(line[n], sizeof(line) - n, "%d %d ", g_TrTry[k][b], g_TrOk[k][b]);
	for (int b = 0; b < 4; b++) n += FormatEx(line[n], sizeof(line) - n, "%.2f %d %d ", g_Reach[b], g_StTry[b], g_StOk[b]);
	f.WriteLine("%s", line);
	delete f;
}

void LoadLessons()
{
	char path[PLATFORM_MAX_PATH], line[400], part[32][12];
	BuildPath(Path_SM, path, sizeof(path), "data/kt_bots/lessons.txt");
	File f = OpenFile(path, "r");
	if (f == null) return;
	f.ReadLine(line, sizeof(line));
	delete f;
	if (ExplodeString(line, " ", part, sizeof(part), sizeof(part[])) < 28) return;
	int n;
	for (int k = 0; k < 2; k++) for (int b = 0; b < NEAR; b++) { g_TrTry[k][b] = StringToInt(part[n++]); g_TrOk[k][b] = StringToInt(part[n++]); }
	for (int b = 0; b < 4; b++) { float r = StringToFloat(part[n++]); if (r >= 43.0 && r <= 48.0) g_Reach[b] = r; g_StTry[b] = StringToInt(part[n++]); g_StOk[b] = StringToInt(part[n++]); }
}

// ---- !hunt: he is T, three bots are CT, and it stays that way
void HuntOff(bool say)
{
	if (!g_HuntT) return;
	g_HuntT = 0;
	g_cvHunt.IntValue = 0;
	if (say) PrintToChatAll(" \x04[KAYTOS]\x01 The hunt is over.");
}

public Action Cmd_Hunt(int c, int args)
{
	if (!c) return Plugin_Handled;
	char a[8];
	GetCmdArg(1, a, sizeof(a));
	if (!g_Ready) { ReplyToCommand(c, " \x04[KAYTOS]\x01 The bots do not know this map yet. They play on queue_brick-world2."); return Plugin_Handled; }
	if (Blocked()) { ReplyToCommand(c, " \x04[KAYTOS]\x01 No bots during a match."); return Plugin_Handled; }
	if (!g_cvOn.BoolValue) { ReplyToCommand(c, " \x04[KAYTOS]\x01 The bots are switched off."); return Plugin_Handled; }
	int now = GetClientOfUserId(g_HuntT);
	if (StrEqual(a, "off", false) || now == c) { HuntOff(true); g_Want = 0; return Plugin_Handled; }
	if (now && IsClientInGame(now)) { ReplyToCommand(c, " \x04[KAYTOS]\x01 They are after \x03%N\x01 already.", now); return Plugin_Handled; }
	g_HuntT = GetClientUserId(c);
	g_cvHunt.IntValue = g_HuntT;
	g_Want = 3;
	if (GetClientTeam(c) != CS_TEAM_T) { if (GetClientTeam(c) < 2) ChangeClientTeam(c, CS_TEAM_T); else CS_SwitchTeam(c, CS_TEAM_T); CS_RespawnPlayer(c); }
	PrintToChatAll(" \x04[KAYTOS]\x01 Three bots hunt \x03%N\x01. Stop: \x03!hunt off", c);
	return Plugin_Handled;
}

// once a second: everybody where he belongs
void HuntKeep()
{
	if (!g_HuntT) return;
	int c = GetClientOfUserId(g_HuntT);
	if (!c || !IsClientInGame(c) || GetClientTeam(c) < 2 || Blocked() || g_Want == 0) { HuntOff(true); g_Want = 0; return; }
	if (GetClientTeam(c) != CS_TEAM_T) { CS_SwitchTeam(c, CS_TEAM_T); CS_RespawnPlayer(c); }
	for (int i = 1; i <= MaxClients; i++) if (IsMine(i) && GetClientTeam(i) != CS_TEAM_CT) { CS_SwitchTeam(i, CS_TEAM_CT); CS_RespawnPlayer(i); }
}
