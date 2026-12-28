// KAYTOS Lag (CS:GO): notes every tick that came late, so that a lag in a real match can be looked up afterwards instead of guessed at.
// Costs nothing worth measuring: one subtraction a tick, and nothing is written while people play.
//   kt_lag          server console: summary of this map and the last late ticks
//   logs/kt_lag.log one line per map, plus its worst moments; written when the map ends

#include <sourcemod>
#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS Lag (CS:GO)", author = "KAYTOS", description = "Notes late ticks", version = "1.1.0", url = "https://kaytos.xyz" };

#define KEEP 64
float g_At, g_Dt, g_Start, g_Max[2];           // 0 = nobody or only bots here, 1 = with players
int g_N[2], g_Late[2][4];                        // more than 1.5, 2, 3 and 5 ticks between two ticks
int g_Head, g_ENum, g_EAt[KEEP], g_EHumans[KEEP], g_EBots[KEEP], g_EKind[KEEP];
float g_EGap[KEEP];
int g_Humans, g_Bots, g_Kind;                    // what just happened: 1 spawn, 2 round start, 4 round end, 8 somebody joined, 16 somebody left
int g_KindTick;
char g_Map[64];

public void OnPluginStart()
{
	RegServerCmd("kt_lag", Cmd_Lag, "Late ticks of this map; kt_lag reset");
	HookEvent("player_spawn", E1); HookEvent("round_start", E2); HookEvent("round_end", E4);
	CreateTimer(1.0, Timer_Count, _, TIMER_REPEAT);
	Reset();
}

public void OnMapStart() { GetCurrentMap(g_Map, sizeof(g_Map)); Reset(); }
// Packing the data for a player who joins took 55 ms in one tick, for everybody (measured 28 Dec 2026). Sent unpacked it costs
// some more bytes and no time.
public void OnConfigsExecuted() { ConVar c = FindConVar("net_compresspackets"); if (c != null) c.IntValue = 0; }

void Reset()
{
	g_Dt = GetTickInterval(); g_Start = GetEngineTime(); g_At = 0.0; g_Head = g_ENum = 0;
	for (int k = 0; k < 2; k++) { g_N[k] = 0; g_Max[k] = 0.0; for (int i = 0; i < 4; i++) g_Late[k][i] = 0; }
}

void Mark(int k) { int t = GetGameTickCount(); if (t - g_KindTick > 4) g_Kind = 0; g_Kind |= k; g_KindTick = t; }
public void E1(Event e, const char[] n, bool d) { Mark(1); }
public void E2(Event e, const char[] n, bool d) { Mark(2); }
public void E4(Event e, const char[] n, bool d) { Mark(4); }
public void OnClientConnected(int c) { Mark(8); }
public void OnClientPutInServer(int c) { Mark(8); }
public void OnClientDisconnect(int c) { Mark(16); }

public Action Timer_Count(Handle t)
{
	g_Humans = g_Bots = 0;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) { if (IsFakeClient(i)) g_Bots++; else g_Humans++; }
	return Plugin_Continue;
}

public void OnGameFrame()
{
	float now = GetEngineTime(), gap = now - g_At;
	bool first = g_At == 0.0;
	g_At = now;
	if (first || now - g_Start < 5.0) return;              // the map has just been loaded
	int k = g_Humans > 0 ? 1 : 0;
	g_N[k]++;
	if (gap > g_Max[k]) g_Max[k] = gap;
	if (gap < g_Dt * 1.5) return;
	g_Late[k][0]++;
	if (gap > g_Dt * 2.0) g_Late[k][1]++;
	if (gap > g_Dt * 3.0) g_Late[k][2]++;
	if (gap > g_Dt * 5.0) g_Late[k][3]++;
	if (gap < g_Dt * 1.8) return;
	g_EAt[g_Head] = GetTime(); g_EGap[g_Head] = gap; g_EHumans[g_Head] = g_Humans; g_EBots[g_Head] = g_Bots;
	g_EKind[g_Head] = GetGameTickCount() - g_KindTick < 5 ? g_Kind : 0;
	g_Head = (g_Head + 1) % KEEP; if (g_ENum < KEEP) g_ENum++;
}

void Line(int k, char[] s, int len)
{
	FormatEx(s, len, "%s: %d ticks (%.1f min), late >12 ms: %d, >16: %d, >23: %d, >39: %d, worst %.1f ms", k ? "with players" : "without players", g_N[k], g_N[k] * g_Dt / 60.0, g_Late[k][0], g_Late[k][1], g_Late[k][2], g_Late[k][3], g_Max[k] * 1000.0);
}

void EventLine(int i, char[] s, int len)
{
	char t[16];
	FormatTime(t, sizeof(t), "%H:%M:%S", g_EAt[i]);
	FormatEx(s, len, "%s %.1f ms, %d players %d bots%s%s%s%s%s", t, g_EGap[i] * 1000.0, g_EHumans[i], g_EBots[i], g_EKind[i] & 1 ? " spawn" : "", g_EKind[i] & 2 ? " round-start" : "", g_EKind[i] & 4 ? " round-end" : "", g_EKind[i] & 8 ? " join" : "", g_EKind[i] & 16 ? " leave" : "");
}

public Action Cmd_Lag(int args)
{
	char s[256];
	if (args) { Reset(); PrintToServer("lag: counting from now"); return Plugin_Handled; }
	for (int k = 0; k < 2; k++) { Line(k, s, sizeof(s)); PrintToServer("lag %s", s); }
	for (int j = 0; j < g_ENum && j < 20; j++) { EventLine((g_Head - 1 - j + KEEP) % KEEP, s, sizeof(s)); PrintToServer("lag %s", s); }
	return Plugin_Handled;
}

public void OnMapEnd()
{
	if (!g_N[1]) return;
	char p[PLATFORM_MAX_PATH], s[256];
	BuildPath(Path_SM, p, sizeof(p), "logs/kt_lag.log");
	Line(1, s, sizeof(s));
	LogToFileEx(p, "%s, %s", g_Map, s);
	for (int j = 0; j < g_ENum; j++) { int i = (g_Head - g_ENum + j + KEEP) % KEEP; if (g_EHumans[i]) { EventLine(i, s, sizeof(s)); LogToFileEx(p, "   %s", s); } }
}
