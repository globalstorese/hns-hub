// KAYTOS PC scan (CS:GO) - !scan on the server for KAYTOS Scan on kaytos.xyz.
//
//   !scan <name>   admins: asks a player to scan his PC. He sees where to get it, the admins see when he starts and the result.
//   !scan          everybody: where to get it, and your own last result.
//
// He has kt_scan_minutes to start; the admins are told when he does not. When he is asked, the last minutes of everybody on the
// server are saved (kt_scan_proof), so the admins can watch them next to the result. A code is written into every player's
// game console (KTSCAN-...): the scan has to find it, or it did not look at the game that is on this server.
//
// Nobody is kicked or banned by it. The asking is kept in kt_scan_ask, the results are in kt_scan (both also used by the site).
// Server console: kt_scan_rule "<line>" puts one line on the private list of what to look for, kt_scan_rules_clear empties it.

#include <sourcemod>
#include <sdktools>
#include <cstrike>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS PC scan (CS:GO)", author = "KAYTOS", description = "!scan: ask a player to scan his PC for cheats", version = "1.1.0", url = "https://kaytos.xyz" };

#define SITE "kaytos.xyz/scan"

Database g_Db;
char g_Id[MAXPLAYERS + 1][32];
int g_Asked[MAXPLAYERS + 1];       // when he was asked, 0 = not
bool g_Begun[MAXPLAYERS + 1];
int g_Told[MAXPLAYERS + 1];
bool g_Late[MAXPLAYERS + 1];
char g_Code[MAXPLAYERS + 1][9];
ConVar g_cvMinutes;

// the last minutes of every player: ms, x, y, z, pitch, yaw, state (the same numbers as in the round replays), as a ring
#define KEEP_SECS  240
#define RATE       0.05
#define CELLS      7
#define FRAMES     (KEEP_SECS * 20)
#define CHUNK      58000
ArrayList g_Ring[MAXPLAYERS + 1];
int g_Head[MAXPLAYERS + 1];
float g_Last[MAXPLAYERS + 1];
// one proof is written at a time, a little every tenth of a second
ArrayList g_Save[MAXPLAYERS + 1];
int g_SaveHead[MAXPLAYERS + 1], g_SaveN[MAXPLAYERS + 1], g_SaveAt, g_SaveKey, g_SaveChunk, g_SavePos;
char g_SaveId[MAXPLAYERS + 1][32];
bool g_Saving;
int g_SaveBase;
char g_Buf[CHUNK + 1200];

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	RegConsoleCmd("sm_scan", Cmd_Scan, "Scan your PC for cheats, admins: !scan <name>");
	RegServerCmd("kt_scan_rule", Cmd_Rule, "Add a line to the list of what the scan looks for");
	RegServerCmd("kt_scan_prooftest", Cmd_ProofTest, "Save the last minutes once without asking anybody, and say how big they are");
	RegServerCmd("kt_scan_rules_clear", Cmd_Clear, "Empty that list");
	RegServerCmd("kt_scan_rules_count", Cmd_Count, "How many lines there are");
	g_cvMinutes = CreateConVar("kt_scan_minutes", "5", "Minutes a player has to start his scan after !scan", _, true, 1.0, true, 60.0);
	CreateTimer(8.0, Timer_Look, _, TIMER_REPEAT);
	CreateTimer(30.0, Timer_Here, _, TIMER_REPEAT);
	CreateTimer(0.1, Timer_Save, _, TIMER_REPEAT);
	if (SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
}

public void OnDb(Database db, const char[] error, any data)
{
	if (db == null) { LogError("PC scan: %s", error); return; }
	g_Db = db;
	g_Db.SetCharset("utf8mb4");
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS kt_scan_ask (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', by_name VARCHAR(64) NOT NULL DEFAULT '', by_id VARCHAR(32) NOT NULL DEFAULT '', at INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS kt_scan_here (steamid VARCHAR(32) NOT NULL PRIMARY KEY, code CHAR(8) NOT NULL DEFAULT '', ip CHAR(64) NOT NULL DEFAULT '', seen INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS kt_scan_proof (id INT UNSIGNED NOT NULL PRIMARY KEY, steamid VARCHAR(32) NOT NULL, at INT UNSIGNED NOT NULL, map VARCHAR(64) NOT NULL DEFAULT '', length_ms INT UNSIGNED NOT NULL DEFAULT 0, players TEXT NOT NULL, done TINYINT NOT NULL DEFAULT 0, KEY steamid (steamid, at)) DEFAULT CHARSET=utf8mb4");
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS kt_scan_frames (proof INT UNSIGNED NOT NULL, steamid VARCHAR(35) NOT NULL, chunk SMALLINT UNSIGNED NOT NULL, data MEDIUMTEXT NOT NULL, PRIMARY KEY (proof, steamid, chunk)) DEFAULT CHARSET=ascii");
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsClientAuthorized(i)) OnClientPostAdminCheck(i);
}
public void Q_Done(Database db, DBResultSet rs, const char[] error, any data) { if (error[0]) LogError("PC scan: %s", error); }

void Say(int client, const char[] fmt, any ...)
{
	char msg[256];
	VFormat(msg, sizeof(msg), fmt, 3);
	if (client == 0) { char plain[256]; int k; for (int i = 0; msg[i]; i++) if (msg[i] >= 32 || msg[i] < 0) plain[k++] = msg[i]; PrintToServer("[KAYTOS] %s", plain); return; }
	if (IsClientInGame(client)) PrintToChat(client, " \x01[\x0BKAYTOS\x01] %s", msg);
}
bool IsAdmin(int client) { return (GetUserFlagBits(client) & (ADMFLAG_GENERIC | ADMFLAG_KICK | ADMFLAG_BAN | ADMFLAG_ROOT)) != 0; }
void Admins(int but, const char[] fmt, any ...)
{
	char msg[256];
	VFormat(msg, sizeof(msg), fmt, 3);
	for (int i = 1; i <= MaxClients; i++) if (i != but && IsClientInGame(i) && !IsFakeClient(i) && IsAdmin(i)) Say(i, "%s", msg);
}

// what the site calls the results, with a color for the chat
void Label(const char[] result, char[] out, int len)
{
	if (StrEqual(result, "clean")) strcopy(out, len, "\x04Clean\x01");
	else if (StrEqual(result, "part")) strcopy(out, len, "\x08Clean, game closed\x01");
	else if (StrEqual(result, "cheat")) strcopy(out, len, "\x07Cheat found\x01");
	else if (StrEqual(result, "broken")) strcopy(out, len, "\x08Not finished\x01");
	else strcopy(out, len, "\x09Needs a look\x01");
}
void Ago(int at, char[] out, int len)
{
	int m = (GetTime() - at) / 60;
	if (m < 1) strcopy(out, len, "just now");
	else if (m < 90) FormatEx(out, len, "%d min ago", m);
	else if (m < 2880) FormatEx(out, len, "%d hours ago", m / 60);
	else FormatEx(out, len, "%d days ago", m / 1440);
}

public void OnClientDisconnect(int client)
{
	if (g_Asked[client] && IsClientInGame(client)) Admins(client, "\x07%N\x01 left %s.", client, g_Begun[client] ? "while his PC was being scanned" : "without scanning his PC");
	g_Asked[client] = 0; g_Begun[client] = false; g_Id[client][0] = 0; g_Told[client] = 0; g_Late[client] = false; g_Code[client][0] = 0;
	delete g_Ring[client]; g_Head[client] = 0;
}

public void OnClientPostAdminCheck(int client)
{
	g_Asked[client] = 0; g_Begun[client] = false; g_Id[client][0] = 0;
	if (IsFakeClient(client) || !GetClientAuthId(client, AuthId_Steam2, g_Id[client], 32)) return;
	g_Id[client][6] = '0';
	if (g_Db == null) return;
	char q[400];
	NewCode(client);
	FormatEx(q, sizeof(q), "SELECT a.at FROM kt_scan_ask a WHERE a.steamid = '%s' AND a.at > %d AND NOT EXISTS (SELECT 1 FROM kt_scan s WHERE s.steamid = a.steamid AND s.ended >= a.at)", g_Id[client], GetTime() - 86400);
	g_Db.Query(Q_Open, q, GetClientUserId(client));
	FormatEx(q, sizeof(q), "SELECT result, ended FROM kt_scan WHERE steamid = '%s' AND ended > 0 ORDER BY ended DESC LIMIT 1", g_Id[client]);
	g_Db.Query(Q_Join, q, GetClientUserId(client));
}
public void Q_Open(Database db, DBResultSet rs, const char[] error, any user)
{
	int c = GetClientOfUserId(user);
	if (rs == null) { LogError("PC scan: %s", error); return; }
	if (c && rs.FetchRow()) g_Asked[c] = rs.FetchInt(0);
}
public void Q_Join(Database db, DBResultSet rs, const char[] error, any user)
{
	int c = GetClientOfUserId(user);
	if (rs == null || !c || !rs.FetchRow()) return;
	char r[12], l[40], w[24];
	rs.FetchString(0, r, sizeof(r));
	if (!StrEqual(r, "cheat")) return;
	Label(r, l, sizeof(l)); Ago(rs.FetchInt(1), w, sizeof(w));
	Admins(c, "%N joined. His last PC scan, %s: %s", c, w, l);
}

// the code that only the game on this server has, and what his connection looks like (hashed)
void NewCode(int client)
{
	static const char AB[] = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
	for (int i = 0; i < 8; i++) g_Code[client][i] = AB[GetURandomInt() % 32];
	g_Code[client][8] = 0;
	char ip[40], q[400];
	GetClientIP(client, ip, sizeof(ip));
	FormatEx(q, sizeof(q), "REPLACE INTO kt_scan_here (steamid, code, ip, seen) VALUES ('%s', '%s', SHA2('kaytos-ip|%s', 256), %d)", g_Id[client], g_Code[client], ip, GetTime());
	g_Db.Query(Q_Done, q);
	ShowCode(client);
}
void ShowCode(int client) { if (g_Code[client][0] && IsClientInGame(client)) PrintToConsole(client, "KTSCAN-%s", g_Code[client]); }
public Action Timer_Here(Handle timer)
{
	if (g_Db == null) return Plugin_Continue;
	char q[2400]; int n = FormatEx(q, sizeof(q), "UPDATE kt_scan_here SET seen = %d WHERE steamid IN (", GetTime()), k;
	for (int i = 1; i <= MaxClients; i++) if (g_Code[i][0] && IsClientInGame(i)) { n += FormatEx(q[n], sizeof(q) - n, "%s'%s'", k++ ? "," : "", g_Id[i]); if (g_Asked[i]) ShowCode(i); }
	if (!k) return Plugin_Continue;
	StrCat(q, sizeof(q), ")");
	g_Db.Query(Q_Done, q);
	return Plugin_Continue;
}

// ---- the last minutes
public void OnGameFrame()
{
	float now = GetGameTime();
	for (int i = 1; i <= MaxClients; i++) {
		if (now - g_Last[i] < RATE && now >= g_Last[i]) continue;
		if (!IsClientInGame(i) || !IsPlayerAlive(i)) continue;
		g_Last[i] = now;
		int f[CELLS]; float o[3], a[3];
		GetClientAbsOrigin(i, o); GetClientEyeAngles(i, a);
		int fl = GetEntityFlags(i), side = GetClientTeam(i) == CS_TEAM_T ? 1 : 2;
		o[2] += (fl & FL_DUCKING) ? 18.0 : 36.0;
		f[0] = RoundToFloor(now * 1000.0); f[1] = RoundFloat(o[0] * 10.0); f[2] = RoundFloat(o[1] * 10.0); f[3] = RoundFloat(o[2] * 10.0);
		f[4] = RoundFloat(a[0] * 10.0); f[5] = RoundFloat(a[1] * 10.0);
		f[6] = ((fl & FL_DUCKING) ? 1 : 0) | ((fl & FL_ONGROUND) ? 2 : 0) | (Weapon(i) << 2) | (side << 5);
		if (g_Ring[i] == null) { g_Ring[i] = new ArrayList(CELLS); g_Head[i] = 0; }
		if (g_Ring[i].Length < FRAMES) g_Ring[i].PushArray(f); else { g_Ring[i].SetArray(g_Head[i], f); g_Head[i] = (g_Head[i] + 1) % FRAMES; }
	}
}
int Weapon(int client)
{
	int w = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon"); char c[32];
	if (w <= 0 || !GetEntityClassname(w, c, sizeof(c))) return 0;
	if (StrContains(c, "flash") >= 0 || StrContains(c, "decoy") >= 0) return 1;
	if (StrContains(c, "smoke") >= 0) return 2;
	if (StrContains(c, "hegren") >= 0) return 3;
	return 0;
}
public void OnMapStart() { for (int i = 1; i <= MaxClients; i++) { delete g_Ring[i]; g_Head[i] = 0; g_Last[i] = 0.0; } }

void SaveProof(int who)
{
	if (g_Saving || g_Db == null || g_Ring[who] == null || g_Ring[who].Length < 100) return;
	g_SaveKey = GetTime(); g_SaveBase = RoundToFloor(GetGameTime() * 1000.0) - KEEP_SECS * 1000;
	if (g_SaveBase < 0) g_SaveBase = 0;
	static char pl[6000]; int n; char name[MAX_NAME_LENGTH], en[MAX_NAME_LENGTH * 2 + 1], map[64];
	pl[0] = 0;
	for (int i = 1; i <= MaxClients; i++) {
		delete g_Save[i];
		if (!IsClientInGame(i) || g_Ring[i] == null || GetClientTeam(i) < 2) continue;
		g_Save[i] = g_Ring[i].Clone(); g_SaveHead[i] = g_Ring[i].Length < FRAMES ? 0 : g_Head[i]; g_SaveN[i] = g_Save[i].Length;
		if (IsFakeClient(i)) FormatEx(g_SaveId[i], 32, "BOT%d", i); else strcopy(g_SaveId[i], 32, g_Id[i]);
		GetClientName(i, name, sizeof(name)); ReplaceString(name, sizeof(name), "|", "/"); ReplaceString(name, sizeof(name), "\n", " ");
		g_Db.Escape(name, en, sizeof(en));
		n += FormatEx(pl[n], sizeof(pl) - n, "%s%s|%s|%d|0|0|0|0|1", n ? "\n" : "", g_SaveId[i], en, GetClientTeam(i) == CS_TEAM_T ? 1 : 2);
	}
	GetCurrentMap(map, sizeof(map)); GetMapDisplayName(map, map, sizeof(map));
	static char q[7000];
	FormatEx(q, sizeof(q), "REPLACE INTO kt_scan_proof (id, steamid, at, map, length_ms, players) VALUES (%d, '%s', %d, '%s', %d, '%s')", g_SaveKey, g_Id[who], g_SaveKey, map, RoundToFloor(GetGameTime() * 1000.0) - g_SaveBase, pl);
	g_Db.Query(Q_Done, q);
	// kept for two weeks
	FormatEx(q, sizeof(q), "DELETE f, p FROM kt_scan_proof p LEFT JOIN kt_scan_frames f ON f.proof = p.id WHERE p.at < %d", g_SaveKey - 14 * 86400);
	g_Db.Query(Q_Done, q);
	g_Saving = true; g_SaveAt = 1; g_SaveChunk = 0; g_SavePos = 0;
}
public Action Timer_Save(Handle timer)
{
	if (!g_Saving) return Plugin_Continue;
	while (g_SaveAt <= MaxClients && (g_Save[g_SaveAt] == null || g_SavePos >= g_SaveN[g_SaveAt])) { delete g_Save[g_SaveAt]; g_SaveAt++; g_SaveChunk = 0; g_SavePos = 0; }
	if (g_SaveAt > MaxClients) { char q[96]; FormatEx(q, sizeof(q), "UPDATE kt_scan_proof SET done = 1 WHERE id = %d", g_SaveKey); g_Db.Query(Q_Done, q); g_Saving = false; return Plugin_Continue; }
	int i = g_SaveAt, n = FormatEx(g_Buf, sizeof(g_Buf), "REPLACE INTO kt_scan_frames (proof, steamid, chunk, data) VALUES (%d, '%s', %d, '", g_SaveKey, g_SaveId[i], g_SaveChunk++), f[CELLS];
	for (int k = 0; k < 900 && g_SavePos < g_SaveN[i] && n < CHUNK; k++, g_SavePos++) {
		g_Save[i].GetArray((g_SaveHead[i] + g_SavePos) % g_SaveN[i], f);
		if (f[0] < g_SaveBase) continue;
		n += FormatEx(g_Buf[n], sizeof(g_Buf) - n, "%d,%d,%d,%d,%d,%d,%d;", f[0] - g_SaveBase, f[1], f[2], f[3], f[4], f[5], f[6]);
	}
	strcopy(g_Buf[n], sizeof(g_Buf) - n, "')");
	g_Db.Query(Q_Done, g_Buf);
	return Plugin_Continue;
}

public Action Cmd_Scan(int client, int args)
{
	if (g_Db == null) { Say(client, "The scan is not connected right now."); return Plugin_Handled; }
	if (args < 1 || (client && !IsAdmin(client))) {
		if (!client) { Say(0, "sm_scan <name>"); return Plugin_Handled; }
		Say(client, "Scan your PC at \x04%s\x01, signed in with Steam.", SITE);
		if (IsAdmin(client)) Say(client, "Admins: \x04!scan <name>\x01 asks a player to do it.");
		Last(client, client);
		return Plugin_Handled;
	}
	char arg[64];
	GetCmdArgString(arg, sizeof(arg)); StripQuotes(arg); TrimString(arg);
	int t = FindTarget(client, arg, true, false);
	if (t <= 0) return Plugin_Handled;
	if (!g_Id[t][0]) { Say(client, "Steam does not know %N yet. Try again in a moment.", t); return Plugin_Handled; }
	char name[MAX_NAME_LENGTH], by[MAX_NAME_LENGTH] = "the server", en[MAX_NAME_LENGTH * 2 + 1], eb[MAX_NAME_LENGTH * 2 + 1], q[512];
	GetClientName(t, name, sizeof(name)); if (client) GetClientName(client, by, sizeof(by));
	g_Db.Escape(name, en, sizeof(en)); g_Db.Escape(by, eb, sizeof(eb));
	g_Asked[t] = GetTime(); g_Begun[t] = false; g_Told[t] = 0;
	FormatEx(q, sizeof(q), "REPLACE INTO kt_scan_ask (steamid, name, by_name, by_id, at) VALUES ('%s', '%s', '%s', '%s', %d)", g_Id[t], en, eb, client ? g_Id[client] : "", g_Asked[t]);
	g_Db.Query(Q_Done, q);
	g_Late[t] = false; ShowCode(t); SaveProof(t);
	Last(client, t);
	Say(client, "\x04%N\x01 is asked to scan his PC. You see the result here.", t);
	Admins(client, "%s asked \x04%N\x01 to scan his PC.", by, t);
	Remind(t);
	return Plugin_Handled;
}
void Remind(int t)
{
	g_Told[t] = GetTime();
	Say(t, "\x09An admin asks you to scan your PC for cheats.");
	int left = g_cvMinutes.IntValue - (GetTime() - g_Asked[t]) / 60;
	if (left > 0) Say(t, "Stay in the game and open \x04%s\x01 in your browser. You have \x04%d min\x01 to start it.", SITE, left);
	else Say(t, "Stay in the game and open \x04%s\x01 in your browser. You are \x07late\x01, and the admins see that.", SITE);
}
void Last(int to, int who)
{
	char q[256];
	FormatEx(q, sizeof(q), "SELECT result, ended FROM kt_scan WHERE steamid = '%s' AND ended > 0 ORDER BY ended DESC LIMIT 1", g_Id[who]);
	DataPack p = new DataPack(); p.WriteCell(to ? GetClientUserId(to) : 0); p.WriteCell(GetClientUserId(who)); p.WriteCell(to == who);
	g_Db.Query(Q_Last, q, p);
}
public void Q_Last(Database db, DBResultSet rs, const char[] error, DataPack p)
{
	p.Reset(); int u = p.ReadCell(), to = u ? GetClientOfUserId(u) : 0, who = GetClientOfUserId(p.ReadCell()); bool own = p.ReadCell() != 0; delete p;
	if (rs == null || !who || (u && !to) || !rs.FetchRow()) return;
	char r[12], l[40], w[24];
	rs.FetchString(0, r, sizeof(r)); Label(r, l, sizeof(l)); Ago(rs.FetchInt(1), w, sizeof(w));
	if (own) Say(to, "Your last scan, %s: %s", w, l); else Say(to, "Last scan of %N, %s: %s", who, w, l);
}

// asked players: has he started, is it done
public Action Timer_Look(Handle timer)
{
	if (g_Db == null) return Plugin_Continue;
	int now = GetTime();
	for (int i = 1; i <= MaxClients; i++) if (g_Asked[i] && IsClientInGame(i)) {
		if (now - g_Asked[i] > 86400) { g_Asked[i] = 0; continue; }
		if (!g_Begun[i] && now - g_Told[i] >= 120 && now - g_Asked[i] < 1800 && !IsPlayerAlive(i)) Remind(i);
		if (!g_Begun[i] && !g_Late[i] && now - g_Asked[i] >= g_cvMinutes.IntValue * 60) { g_Late[i] = true; Admins(i, "\x07%N\x01 has not started his PC scan after %d min.", i, g_cvMinutes.IntValue); Remind(i); }
		char q[320];
		FormatEx(q, sizeof(q), "SELECT ended, result, game FROM kt_scan WHERE steamid = '%s' AND (ended >= %d OR (ended = 0 AND begun >= %d)) ORDER BY ended DESC, id DESC LIMIT 1", g_Id[i], g_Asked[i], g_Asked[i]);
		g_Db.Query(Q_Look, q, GetClientUserId(i));
	}
	return Plugin_Continue;
}
public void Q_Look(Database db, DBResultSet rs, const char[] error, any user)
{
	int c = GetClientOfUserId(user);
	if (rs == null) { LogError("PC scan: %s", error); return; }
	if (!c || !g_Asked[c] || !rs.FetchRow()) return;
	if (rs.FetchInt(0) == 0) {
		if (!g_Begun[c]) { g_Begun[c] = true; Admins(c, "\x04%N\x01 has started the scan, %d min after he was asked.", c, (GetTime() - g_Asked[c]) / 60); }
		return;
	}
	char r[12], l[40];
	rs.FetchString(1, r, sizeof(r)); Label(r, l, sizeof(l));
	g_Asked[c] = 0; g_Begun[c] = false;
	Admins(c, "PC scan of \x04%N\x01: %s. Details: \x04%s", c, l, SITE);
	Say(c, "Your PC scan is done: %s", l);
}

public Action Cmd_Rule(int args)
{
	char line[101], e[210], q[320];
	GetCmdArg(1, line, sizeof(line));
	if (g_Db == null || args != 1 || strlen(line) < 4 || line[1] != '|') { PrintToServer("kt_scan_rule: not added"); return Plugin_Handled; }
	g_Db.Escape(line, e, sizeof(e));
	FormatEx(q, sizeof(q), "INSERT INTO kt_scan_rules (line) SELECT '%s' FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM kt_scan_rules WHERE line = '%s')", e, e);
	g_Db.Query(Q_Done, q);
	return Plugin_Handled;
}
public Action Cmd_Clear(int args) { if (g_Db != null) g_Db.Query(Q_Done, "DELETE FROM kt_scan_rules"); return Plugin_Handled; }
public Action Cmd_Count(int args) { if (g_Db != null) g_Db.Query(Q_Count, "SELECT COUNT(*), (SELECT COUNT(*) FROM kt_scan_files) FROM kt_scan_rules"); return Plugin_Handled; }
public void Q_Count(Database db, DBResultSet rs, const char[] error, any data) { if (rs != null && rs.FetchRow()) PrintToServer("kt_scan_rules: %d lines, %d files", rs.FetchInt(0), rs.FetchInt(1)); else PrintToServer("kt_scan_rules: %s", error); }
public Action Cmd_ProofTest(int args)
{
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i) && g_Ring[i] != null) {
		char was[32]; strcopy(was, sizeof(was), g_Id[i]); strcopy(g_Id[i], 32, "TEST"); float t = GetEngineTime(); SaveProof(i); PrintToServer("proof: started in %.1f ms", (GetEngineTime() - t) * 1000.0); strcopy(g_Id[i], 32, was);
		CreateTimer(20.0, Timer_ProofTest); break;
	}
	return Plugin_Handled;
}
public Action Timer_ProofTest(Handle t) { if (g_Db != null) g_Db.Query(Q_ProofTest, "SELECT p.id, p.done, p.length_ms, LENGTH(p.players), COUNT(*), COUNT(DISTINCT f.steamid), SUM(LENGTH(f.data)) FROM kt_scan_proof p JOIN kt_scan_frames f ON f.proof = p.id WHERE p.steamid = 'TEST' GROUP BY p.id ORDER BY p.id DESC LIMIT 1"); return Plugin_Stop; }
public void Q_ProofTest(Database db, DBResultSet rs, const char[] error, any data)
{
	if (rs == null || !rs.FetchRow()) { PrintToServer("proof: nothing saved %s", error); return; }
	PrintToServer("proof: done %d, %d ms, players %d, %d rows of %d players, %d bytes", rs.FetchInt(1), rs.FetchInt(2), rs.FetchInt(3), rs.FetchInt(4), rs.FetchInt(5), rs.FetchInt(6));
	db.Query(Q_Done, "DELETE f, p FROM kt_scan_proof p LEFT JOIN kt_scan_frames f ON f.proof = p.id WHERE p.steamid = 'TEST'");
}
