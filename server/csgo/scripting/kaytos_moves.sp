// KAYTOS Moves (CS:GO) - records how players move, for the learning bot.
//
// Every command of every living player: position, view angles, keys, on ground / crouched / ladder /
// water. One file per map in addons/sourcemod/data/kt_moves/, nothing is ever deleted or overwritten;
// recording pauses when the folder reaches kt_rec_maxmb. Standing still for 3 s is not recorded.
// Reader: tools/ktmoves.js (the format is described there).

#include <sourcemod>
#include <sdktools>
#include <cstrike>
#undef REQUIRE_PLUGIN
#include <kaytos_mix>

#include <kaytos_io>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS Moves (CS:GO)",
	author = "KAYTOS",
	description = "Movement recordings for the learning bot",
	version = "1.1.0",
	url = "https://kaytos.xyz"
};

#define DIR "data/kt_moves"
#define CHUNK 128              // ticks per chunk
#define BUF (CHUNK * 16 + 64)
#define IDLE_TICKS 192

#define F_GROUND  (1 << 10)
#define F_DUCKED  (1 << 11)
#define F_LADDER  (1 << 12)
#define F_WATER   (1 << 13)

char g_Path[PLATFORM_MAX_PATH];          // file of this map, empty = none yet
ConVar g_cvOn, g_cvBots, g_cvMax;
bool g_Mix;
char g_Map[64];
int g_Bytes, g_Ticks;
float g_FolderMB;

int g_Buf[MAXPLAYERS + 1][BUF];
int g_Len[MAXPLAYERS + 1], g_Count[MAXPLAYERS + 1], g_Start[MAXPLAYERS + 1], g_LastTick[MAXPLAYERS + 1];
int g_Pos[MAXPLAYERS + 1][3], g_Ang[MAXPLAYERS + 1][2], g_Keys[MAXPLAYERS + 1], g_Idle[MAXPLAYERS + 1];
int g_FirstPos[MAXPLAYERS + 1][3], g_FirstAng[MAXPLAYERS + 1][2], g_FirstKeys[MAXPLAYERS + 1], g_Team[MAXPLAYERS + 1];

public APLRes AskPluginLoad2(Handle self, bool late, char[] error, int len)
{
	KIo_Optional();
	MarkNativeAsOptional("KMix_GetMode");
	MarkNativeAsOptional("KMix_GetState");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvOn = CreateConVar("kt_rec", "0", "1 = record how players move for the learning bot", _, true, 0.0, true, 1.0);
	g_cvBots = CreateConVar("kt_rec_bots", "2", "0 = never record bots, 1 = always (tests), 2 = while a real player is on the server", _, true, 0.0, true, 2.0);
	g_cvBots.SetBounds(ConVarBound_Upper, true, 2.0);
	g_cvMax = CreateConVar("kt_rec_maxmb", "1500", "Pause recording when all recordings together are this big (MB)", _, true, 1.0);
	RegAdminCmd("sm_moves", Cmd_Info, ADMFLAG_GENERIC, "How much movement has been recorded");
	RegServerCmd("kt_movesinfo", Cmd_InfoServer, "How much movement has been recorded");
	HookEvent("player_death", Event_Death);
	HookEvent("player_spawn", Event_Spawn);
	HookEvent("round_start", Event_Round, EventHookMode_PostNoCopy);
	HookEvent("round_end", Event_RoundEnd);
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), DIR);
	if (!DirExists(path)) CreateDirectory(path, 511);
	g_Mix = LibraryExists("kaytos_mix") || GetFeatureStatus(FeatureType_Native, "KMix_GetMode") == FeatureStatus_Available;
}

public void OnAllPluginsLoaded() { g_Mix = GetFeatureStatus(FeatureType_Native, "KMix_GetMode") == FeatureStatus_Available; }

public void OnMapStart()
{
	GetCurrentMap(g_Map, sizeof(g_Map));
	g_Bytes = g_Ticks = 0;
	g_FolderMB = FolderMB();
}

float FolderMB()
{
	char dir[PLATFORM_MAX_PATH], f[PLATFORM_MAX_PATH], p[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, dir, sizeof(dir), DIR);
	DirectoryListing d = OpenDirectory(dir);
	float mb;
	if (d == null) return 0.0;
	FileType ft;
	while (d.GetNext(f, sizeof(f), ft)) if (ft == FileType_File) {
		FormatEx(p, sizeof(p), "%s/%s", dir, f);
		int s = FileSize(p);
		if (s > 0) mb += s / 1048576.0;
	}
	delete d;
	return mb;
}

public void OnMapEnd() { Close(); }
public void OnPluginEnd() { Close(); }

void Close()
{
	for (int i = 1; i <= MaxClients; i++) EndChunk(i);
	if (g_Path[0]) {
		g_Path[0] = 0;
		LogMessage("[KAYTOS] Moves: %.1f player minutes on %s, %.2f MB.", g_Ticks * GetTickInterval() / 60.0, g_Map, g_Bytes / 1048576.0);
	}
}

// opened with the first thing worth writing, so an empty server makes no files
bool Open()
{
	if (g_Path[0]) return true;
	if (!KIo_There()) return false;                 // never write straight to the disk here: that can stop the server for a second
	if (g_FolderMB + g_Bytes / 1048576.0 >= g_cvMax.FloatValue) return false;
	char path[PLATFORM_MAX_PATH], map[64], when[32];
	GetCurrentMap(map, sizeof(map));
	strcopy(g_Map, sizeof(g_Map), map);
	ReplaceString(map, sizeof(map), "/", "_");
	FormatTime(when, sizeof(when), "%Y%m%d_%H%M%S");
	BuildPath(Path_SM, path, sizeof(path), DIR ... "/%s_%s.ktm", map, when);
	strcopy(g_Path, sizeof(g_Path), path);
	int h[96], n;
	h[n++] = 'K'; h[n++] = 'T'; h[n++] = 'M'; h[n++] = 1;
	n = Put32(h, n, RoundToNearest(1.0 / GetTickInterval()));
	n = Put32(h, n, GetTime());
	n = Put32(h, n, GetGameTickCount());
	int len = strlen(map);
	h[n++] = len;
	for (int i = 0; i < len; i++) h[n++] = map[i];
	KIo_Bytes(g_Path, h, n);
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) Who(i);
	return true;
}

int Put16(int[] b, int n, int v) { b[n++] = v & 255; b[n++] = (v >> 8) & 255; return n; }
int Put32(int[] b, int n, int v) { b[n++] = v & 255; b[n++] = (v >> 8) & 255; b[n++] = (v >> 16) & 255; b[n++] = (v >> 24) & 255; return n; }

// 2: who is in which slot
void Who(int client)
{
	if (!g_Path[0] || (IsFakeClient(client) && !Bots()) || IsClientSourceTV(client)) return;
	int h[12], n;
	h[n++] = 2;
	h[n++] = client;
	n = Put32(h, n, IsFakeClient(client) ? 0 : GetSteamAccountID(client));
	KIo_Bytes(g_Path, h, n);
}

// 3: something happened
void Mark(int kind, int a, int b, int c)
{
	if (!g_Path[0]) return;
	int h[12], n;
	h[n++] = 3;
	n = Put32(h, n, GetGameTickCount());
	h[n++] = kind; h[n++] = a; h[n++] = b; h[n++] = c;
	KIo_Bytes(g_Path, h, n);
}

public void OnClientPutInServer(int client) { g_Len[client] = g_Count[client] = g_Idle[client] = 0; g_Keys[client] = -1; }
public void OnClientPostAdminCheck(int client) { Who(client); }
public void OnClientDisconnect(int client) { EndChunk(client); }

public void Event_Death(Event e, const char[] name, bool dontBroadcast)
{
	int v = GetClientOfUserId(e.GetInt("userid")), k = GetClientOfUserId(e.GetInt("attacker"));
	char w[32];
	e.GetString("weapon", w, sizeof(w));
	if (v) EndChunk(v);
	Mark(1, v, k, StrContains(w, "knife") != -1 || StrContains(w, "bayonet") != -1);
}
public void Event_Spawn(Event e, const char[] name, bool dontBroadcast)
{
	int c = GetClientOfUserId(e.GetInt("userid"));
	if (c && IsClientInGame(c)) { EndChunk(c); Mark(2, c, GetClientTeam(c), 0); }
}
public void Event_Round(Event e, const char[] name, bool dontBroadcast) { Mark(3, Mode(), 0, 0); }
public void Event_RoundEnd(Event e, const char[] name, bool dontBroadcast) { Mark(4, e.GetInt("winner"), 0, 0); }

bool Bots()
{
	if (g_cvBots.IntValue != 2) return g_cvBots.BoolValue;
	static int at;
	static bool some;
	int now = GetGameTickCount();
	if (now - at > 128 || now < at) { at = now; some = false; for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) > 1) some = true; }
	return some;
}

int Mode()
{
	return g_Mix && GetFeatureStatus(FeatureType_Native, "KMix_GetMode") == FeatureStatus_Available ? view_as<int>(KMix_GetMode()) : 255;
}

public void OnPlayerRunCmdPost(int client, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2])
{
	if (!g_cvOn.BoolValue || !IsPlayerAlive(client) || (IsFakeClient(client) && !Bots())) { if (g_Count[client]) EndChunk(client); return; }
	int team = GetClientTeam(client);
	if (team < 2) return;

	float o[3];
	GetClientAbsOrigin(client, o);
	int pos[3], ang[2], keys = Keys(client, buttons), now = GetGameTickCount();
	for (int k = 0; k < 3; k++) pos[k] = RoundToNearest(o[k] * 16.0);
	for (int k = 0; k < 2; k++) ang[k] = RoundToNearest(angles[k] * 65536.0 / 360.0) & 0xFFFF;

	bool same = keys == g_Keys[client] && pos[0] == g_Pos[client][0] && pos[1] == g_Pos[client][1] && pos[2] == g_Pos[client][2]
		&& ang[0] == g_Ang[client][0] && ang[1] == g_Ang[client][1];
	g_Idle[client] = same ? g_Idle[client] + 1 : 0;
	if (g_Idle[client] > IDLE_TICKS) { EndChunk(client); return; }

	int d[3];
	bool big, far;
	for (int k = 0; k < 3; k++) {
		d[k] = pos[k] - g_Pos[client][k];
		if (d[k] > 127 || d[k] < -127) big = true;
		if (d[k] > 32000 || d[k] < -32000) far = true;
	}
	// a new chunk after a gap, a team change or a jump across the map
	if (g_Count[client] && (g_Count[client] >= CHUNK || now - g_LastTick[client] > 2 || team != g_Team[client] || far)) EndChunk(client);
	if (!g_Count[client]) {
		if (!Open()) return;
		g_Start[client] = now;
		g_Team[client] = team;
		g_FirstPos[client] = pos; g_FirstAng[client] = ang; g_FirstKeys[client] = keys;
		g_Len[client] = 0;
	} else {
		int n = g_Len[client], at = n++, bits;
		if (d[0] || d[1] || d[2]) {
			if (big) { bits |= 2; for (int k = 0; k < 3; k++) { g_Buf[client][n++] = d[k] & 255; g_Buf[client][n++] = (d[k] >> 8) & 255; } }
			else { bits |= 1; for (int k = 0; k < 3; k++) g_Buf[client][n++] = d[k] & 255; }
		}
		if (ang[0] != g_Ang[client][0] || ang[1] != g_Ang[client][1]) { bits |= 4; for (int k = 0; k < 2; k++) { g_Buf[client][n++] = ang[k] & 255; g_Buf[client][n++] = ang[k] >> 8; } }
		if (keys != g_Keys[client]) { bits |= 8; g_Buf[client][n++] = keys & 255; g_Buf[client][n++] = keys >> 8; }
		// commands that came late or doubled up: ticks since the last one, if not 1
		int gap = now - g_LastTick[client];
		bits |= (gap & 3) << 4;
		g_Buf[client][at] = bits;
		g_Len[client] = n;
	}
	g_Pos[client] = pos; g_Ang[client] = ang; g_Keys[client] = keys;
	g_LastTick[client] = now;
	g_Count[client]++;
}

int Keys(int client, int b)
{
	int k, f = GetEntityFlags(client);
	if (b & IN_FORWARD) k |= 1;
	if (b & IN_BACK) k |= 2;
	if (b & IN_MOVELEFT) k |= 4;
	if (b & IN_MOVERIGHT) k |= 8;
	if (b & IN_JUMP) k |= 16;
	if (b & IN_DUCK) k |= 32;
	if (b & IN_USE) k |= 64;
	if (b & IN_ATTACK) k |= 128;
	if (b & IN_ATTACK2) k |= 256;
	if (b & IN_SPEED) k |= 512;
	if (f & FL_ONGROUND) k |= F_GROUND;
	if (f & FL_DUCKING) k |= F_DUCKED;
	if (GetEntityMoveType(client) == MOVETYPE_LADDER) k |= F_LADDER;
	if (GetEntProp(client, Prop_Data, "m_nWaterLevel") > 1) k |= F_WATER;
	return k;
}

// 1: up to CHUNK commands of one player; can be read without any other chunk of him
void EndChunk(int client)
{
	int count = g_Count[client];
	g_Count[client] = 0;
	if (count < 2 || !g_Path[0]) return;
	int h[40], n;
	h[n++] = 1;
	h[n++] = client;
	h[n++] = g_Team[client];
	h[n++] = Mode();
	h[n++] = count;
	n = Put16(h, n, g_Len[client]);
	n = Put32(h, n, g_Start[client]);
	for (int k = 0; k < 3; k++) n = Put32(h, n, g_FirstPos[client][k]);
	for (int k = 0; k < 2; k++) n = Put16(h, n, g_FirstAng[client][k]);
	n = Put16(h, n, g_FirstKeys[client]);
	KIo_Bytes(g_Path, h, n);
	KIo_Bytes(g_Path, g_Buf[client], g_Len[client]);
	g_Bytes += n + g_Len[client];
	g_Ticks += count;
}

public Action Cmd_InfoServer(int args) { return Cmd_Info(0, args); }

public Action Cmd_Info(int client, int args)
{
	g_FolderMB = FolderMB();
	ReplyToCommand(client, "[KAYTOS] Moves: recording %s%s", g_cvOn.BoolValue ? "on" : "off", g_FolderMB >= g_cvMax.FloatValue ? " (paused, folder full)" : "");
	ReplyToCommand(client, "[KAYTOS] This map: %.1f player minutes, %.2f MB. All recordings: %.2f MB", g_Ticks * GetTickInterval() / 60.0, g_Bytes / 1048576.0, g_FolderMB);
	int io[3];
	if (KIo_There()) { KIo_Info(io); ReplyToCommand(client, "[KAYTOS] Written by the second thread: %d bytes, waiting %d, lost %d", io[1], io[0], io[2]); }
	else ReplyToCommand(client, "[KAYTOS] The planner extension is not there: nothing is recorded");
	return Plugin_Handled;
}
