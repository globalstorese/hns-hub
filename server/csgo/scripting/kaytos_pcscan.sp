// KAYTOS PC scan (CS:GO) - !scan on the server for KAYTOS Scan on kaytos.xyz.
//
//   !scan <name>   admins: asks a player to scan his PC. He sees where to get it, the admins see when he starts and the result.
//   !scan          everybody: where to get it, and your own last result.
//
// Nobody is kicked or banned by it. The asking is kept in kt_scan_ask, the results are in kt_scan (both also used by the site).
// Server console: kt_scan_rule "<line>" puts one line on the private list of what to look for, kt_scan_rules_clear empties it.

#include <sourcemod>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS PC scan (CS:GO)", author = "KAYTOS", description = "!scan: ask a player to scan his PC for cheats", version = "1.0.0", url = "https://kaytos.xyz" };

#define SITE "kaytos.xyz/scan"

Database g_Db;
char g_Id[MAXPLAYERS + 1][32];
int g_Asked[MAXPLAYERS + 1];       // when he was asked, 0 = not
bool g_Begun[MAXPLAYERS + 1];
int g_Told[MAXPLAYERS + 1];

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	RegConsoleCmd("sm_scan", Cmd_Scan, "Scan your PC for cheats, admins: !scan <name>");
	RegServerCmd("kt_scan_rule", Cmd_Rule, "Add a line to the list of what the scan looks for");
	RegServerCmd("kt_scan_rules_clear", Cmd_Clear, "Empty that list");
	RegServerCmd("kt_scan_rules_count", Cmd_Count, "How many lines there are");
	CreateTimer(8.0, Timer_Look, _, TIMER_REPEAT);
	if (SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
}

public void OnDb(Database db, const char[] error, any data)
{
	if (db == null) { LogError("PC scan: %s", error); return; }
	g_Db = db;
	g_Db.SetCharset("utf8mb4");
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS kt_scan_ask (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', by_name VARCHAR(64) NOT NULL DEFAULT '', by_id VARCHAR(32) NOT NULL DEFAULT '', at INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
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
	g_Asked[client] = 0; g_Begun[client] = false; g_Id[client][0] = 0; g_Told[client] = 0;
}

public void OnClientPostAdminCheck(int client)
{
	g_Asked[client] = 0; g_Begun[client] = false; g_Id[client][0] = 0;
	if (IsFakeClient(client) || !GetClientAuthId(client, AuthId_Steam2, g_Id[client], 32)) return;
	g_Id[client][6] = '0';
	if (g_Db == null) return;
	char q[400];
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
	Say(t, "Stay in the game and open \x04%s\x01 in your browser. It takes a few minutes.", SITE);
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
	if (rs.FetchInt(0) == 0) { if (!g_Begun[c]) { g_Begun[c] = true; Admins(c, "\x04%N\x01 has started the scan.", c); } return; }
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
