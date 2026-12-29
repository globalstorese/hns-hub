// KAYTOS Demo (CS:GO): everything that is played is sent to kaytos.xyz as GOTV (tv_broadcast), for the page Demos. CS:GO plays
// it from there again. A new one begins with the map, with a mix, after a mix, and otherwise every half hour. Without people
// on the server nothing is sent. The address holds a key made for that one recording; the site finds it in cg_casts.
//
// Besides, GOTV writes a file of every mix on the server itself, as a second copy:
//   - Starts with the knife round (or the mix, when there is none) and stops a few seconds after the end.
//   - !demo (admins): record right now, outside a mix; !demo again stops it.
//   - Files: data/demos/DATE_TIME_MAP.dem, the newest kt_demo_keep stay, older ones are deleted.
// Nobody can watch live over GOTV (tv_maxclients 0), so nobody can tell a hider's place to his friends. GOTV is a client of the
// server and takes one slot; it only comes with a map change after tv_enable was set.

#include <sourcemod>
#include <kaytos_mix>
#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS Demo (CS:GO)", author = "KAYTOS", description = "A demo of every match", version = "2.0.1", url = "https://kaytos.xyz" };

#define DIR "addons/sourcemod/data/demos"     // the only place that the panel shows too
ConVar g_cvOn, g_cvKeep;
bool g_Rec, g_ByHand;
char g_File[PLATFORM_MAX_PATH];
int g_Since;
Handle g_hStop;

// ---- to the site
#define SITE "https://kaytos.xyz/api/csgo/cast/in"
#define FREE_MAX 1800
#define PEOPLE 32
Database g_Db;
int g_Cast, g_CastMix, g_NextTry, g_Names, g_Empty;    // g_Cast: the number of the running one (the time it began), 0 = none
bool g_Going;
char g_Who[PEOPLE][35], g_WhoName[PEOPLE][MAX_NAME_LENGTH];
ConVar g_cvSend;

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	g_cvOn = CreateConVar("kt_demo", "1", "1 = record every mix", _, true, 0.0, true, 1.0);
	g_cvKeep = CreateConVar("kt_demo_keep", "30", "How many demos stay on the server", _, true, 1.0, true, 500.0);
	CreateConVar("kt_demo_rate", "64", "Pictures a second in a demo (32, 64 or 128): more is smoother, bigger and more work for the server", _, true, 16.0, true, 128.0);
	RegAdminCmd("sm_demo", Cmd_Demo, ADMFLAG_GENERIC, "Record a demo now, or stop it");
	RegServerCmd("kt_demo_info", Cmd_Info);
	g_cvSend = CreateConVar("kt_demo_send", "1", "1 = send everything that is played to the page Demos", _, true, 0.0, true, 1.0);
	Settings();
	Set("tv_broadcast", 0);
	if (SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
	CreateTimer(2.0, Timer_Cast, _, TIMER_REPEAT);
}
public void OnPluginEnd() { CastEnd(""); Set("tv_broadcast", 0); }

public void OnDb(Database db, const char[] error, any data)
{
	if (db == null) { LogError("database: %s", error); CreateTimer(60.0, Timer_Db); return; }
	g_Db = db;
	g_Db.SetCharset("utf8mb4");
	Sql("CREATE TABLE IF NOT EXISTS cg_casts (id INT UNSIGNED NOT NULL PRIMARY KEY, ckey VARCHAR(40) NOT NULL, map VARCHAR(64) NOT NULL DEFAULT '', kind TINYINT NOT NULL DEFAULT 0, ended INT UNSIGNED NOT NULL DEFAULT 0, result VARCHAR(64) NOT NULL DEFAULT '', players TEXT NOT NULL, bytes BIGINT UNSIGNED NOT NULL DEFAULT 0, secs INT UNSIGNED NOT NULL DEFAULT 0, step FLOAT NOT NULL DEFAULT 3, firstn INT UNSIGNED NOT NULL DEFAULT 0, checked TINYINT NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
}
public Action Timer_Db(Handle t) { if (g_Db == null) Database.Connect(OnDb, "kaytos"); return Plugin_Stop; }
void Sql(const char[] q) { if (g_Db != null) g_Db.Query(Q_Done, q, _, DBPrio_Low); }
public void Q_Done(Database db, DBResultSet rs, const char[] error, any data) { if (error[0]) LogError("SQL: %s", error); }

int People() { int n; for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) n++; return n; }

public Action Timer_Cast(Handle t)
{
	int people = People();
	g_Empty = people ? 0 : g_Empty + 1;
	if (g_Cast && (g_Empty > 5 || !g_cvSend.BoolValue)) CastEnd("");
	if (g_Cast && !g_CastMix && GetTime() - g_Cast > FREE_MAX) CastEnd("");
	if (g_Cast) Note();
	else if (people && g_cvSend.BoolValue && !g_Going && g_Db != null && GetTime() >= g_NextTry && Tv()) CastBegin();
	return Plugin_Continue;
}

void CastBegin()
{
	g_Going = true; g_Names = 0;
	char key[33], map[64], q[400];
	for (int i = 0; i < 32; i++) { int h = GetURandomInt() & 15; key[i] = h < 10 ? '0' + h : 'a' + h - 10; }
	GetCurrentMap(map, sizeof(map));
	GetMapDisplayName(map, map, sizeof(map));
	DataPack p = new DataPack();
	int id = GetTime();
	p.WriteCell(id); p.WriteString(key);
	g_CastMix = KMix_GetMode() == KMODE_MIX || KMix_GetMode() == KMODE_KNIFE ? 1 : 0;
	FormatEx(q, sizeof(q), "INSERT INTO cg_casts (id, ckey, map, kind, players) VALUES (%d, '%s', '%s', %d, '')", id, key, map, g_CastMix);
	g_Db.Query(Q_Begin, q, p);
}

// the site knows the key now: send
public void Q_Begin(Database db, DBResultSet rs, const char[] error, DataPack p)
{
	p.Reset();
	int id = p.ReadCell();
	char key[33];
	p.ReadString(key, sizeof(key));
	delete p;
	g_Going = false;
	if (rs == null) { LogError("no demo for the site: %s", error); g_NextTry = GetTime() + 30; return; }
	if (!Tv()) { g_NextTry = GetTime() + 10; return; }
	char url[160];
	FormatEx(url, sizeof(url), "%s/%d/%s", SITE, id, key);
	FindConVar("tv_broadcast_url").SetString(url);
	Set("tv_broadcast", 1);
	g_Cast = id;
	Note();
}

// who played in it
void Note()
{
	bool more;
	char s[35];
	for (int i = 1; i <= MaxClients && g_Names < PEOPLE; i++) {
		if (!IsClientInGame(i) || IsFakeClient(i) || GetClientTeam(i) < 2 || !GetClientAuthId(i, AuthId_Steam2, s, sizeof(s))) continue;
		if (strncmp(s, "STEAM_1:", 8) == 0) s[6] = '0';
		bool known;
		for (int k = 0; k < g_Names && !known; k++) known = StrEqual(g_Who[k], s);
		if (known) continue;
		strcopy(g_Who[g_Names], sizeof(g_Who[]), s);
		GetClientName(i, g_WhoName[g_Names], sizeof(g_WhoName[]));
		g_Names++; more = true;
	}
	if (!more || g_Db == null) return;
	static char list[4600], q[4800];
	int n; char e[160];
	list[0] = 0;
	for (int k = 0; k < g_Names; k++) { g_Db.Escape(g_WhoName[k], e, sizeof(e)); n += FormatEx(list[n], sizeof(list) - n, "%s%s|%s", k ? "\n" : "", g_Who[k], e); }
	FormatEx(q, sizeof(q), "UPDATE cg_casts SET players = '%s' WHERE id = %d", list, g_Cast);
	Sql(q);
}

void CastEnd(const char[] result)
{
	if (!g_Cast) return;
	Set("tv_broadcast", 0);
	char q[200];
	FormatEx(q, sizeof(q), "UPDATE cg_casts SET ended = %d, result = '%s' WHERE id = %d", GetTime(), result, g_Cast);
	Sql(q);
	g_Cast = g_CastMix = 0;
	g_NextTry = GetTime() + 2;
}

void Settings()
{
	Set("tv_enable", g_cvOn.IntValue);
	Set("tv_maxclients", 0);
	Set("tv_delay", 0);                       // nobody watches live; with a delay the end of a demo would be missing
	Set("tv_autorecord", 0);
	Set("tv_transmitall", 1);
	Set("tv_relayvoice", 0);                  // what people say to each other is not kept
	Set("tv_relaytextchat", 1);
	Set("tv_snapshotrate", FindConVar("kt_demo_rate").IntValue);
	Set("tv_advertise_watchable", 0);
	Set("spec_replay_enable", 0);             // with GOTV on, the game would show killer replays
	ConVar c = FindConVar("tv_title"); if (c != null) c.SetString("KAYTOS");
	c = FindConVar("tv_name"); if (c != null) c.SetString("KAYTOS TV");
}
void Set(const char[] name, int v) { ConVar c = FindConVar(name); if (c != null && c.IntValue != v) c.IntValue = v; }

public void OnMapStart() { g_Rec = g_ByHand = false; g_hStop = null; Settings(); }
public void OnConfigsExecuted() { Settings(); }
public void OnMapEnd() { if (g_Rec) End("map change"); CastEnd(""); Set("tv_broadcast", 0); g_NextTry = GetTime() + 8; }

int Tv() { for (int i = 1; i <= MaxClients; i++) if (IsClientConnected(i) && IsClientSourceTV(i)) return i; return 0; }

bool Begin(bool hand)
{
	if (g_hStop != null) { delete g_hStop; End("the next one begins"); }
	if (g_Rec) return true;
	if (!Tv()) { LogMessage("no demo: GOTV is not on yet (it comes with the next map)"); return false; }
	if (!DirExists(DIR)) CreateDirectory(DIR, 509);
	Clean();
	char t[32], map[64];
	FormatTime(t, sizeof(t), "%Y-%m-%d_%H-%M");
	GetCurrentMap(map, sizeof(map));
	int cut = FindCharInString(map, '/', true);
	FormatEx(g_File, sizeof(g_File), "%s/%s_%s", DIR, t, map[cut + 1]);
	ServerCommand("tv_record \"%s\"", g_File);
	g_Rec = true; g_ByHand = hand; g_Since = GetTime();
	LogMessage("demo starts: %s.dem", g_File);
	return true;
}

void End(const char[] why)
{
	if (!g_Rec) return;
	ServerCommand("tv_stoprecord");
	g_Rec = g_ByHand = false;
	LogMessage("demo ends (%s): %s.dem, %d seconds", why, g_File, GetTime() - g_Since);
}

// the newest ones stay
void Clean()
{
	ArrayList list = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	DirectoryListing d = OpenDirectory(DIR);
	if (d == null) { delete list; return; }
	char f[PLATFORM_MAX_PATH];
	FileType kind;
	while (d.GetNext(f, sizeof(f), kind)) { int n = strlen(f); if (kind == FileType_File && n > 4 && StrEqual(f[n - 4], ".dem") && f[0] == '2') list.PushString(f); }
	delete d;
	list.Sort(Sort_Ascending, Sort_String);       // the name begins with the date
	while (list.Length >= g_cvKeep.IntValue) { list.GetString(0, f, sizeof(f)); Format(f, sizeof(f), "%s/%s", DIR, f); DeleteFile(f); list.Erase(0); }
	delete list;
}

public void KMix_OnKnifeRoundStart() { CastEnd(""); if (g_cvOn.BoolValue) Begin(false); }
public void KMix_OnMatchStarted() { if (g_Cast && !g_CastMix) CastEnd(""); if (g_cvOn.BoolValue) { if (g_Rec) { delete g_hStop; g_ByHand = false; } else Begin(false); } }
char g_Result[64];
public void KMix_OnMatchFinished(int side)
{
	float a = KMix_GetScore(KTEAM_A), b = KMix_GetScore(KTEAM_B);
	FormatEx(g_Result, sizeof(g_Result), "%s won, %d:%02d to %d:%02d survived", side == 1 ? "T" : "CT", RoundToFloor(a) / 60, RoundToFloor(a) % 60, RoundToFloor(b) / 60, RoundToFloor(b) % 60);
	CreateTimer(6.0, Timer_CastMixEnd, _, TIMER_FLAG_NO_MAPCHANGE);
	Later();
}
public void KMix_OnMatchCanceled() { strcopy(g_Result, sizeof(g_Result), "Stopped"); CreateTimer(6.0, Timer_CastMixEnd, _, TIMER_FLAG_NO_MAPCHANGE); Later(); }
public Action Timer_CastMixEnd(Handle t) { if (g_CastMix) CastEnd(g_Result); return Plugin_Stop; }
void Later()
{
	if (!g_Rec || g_ByHand) return;
	delete g_hStop;
	g_hStop = CreateTimer(6.0, Timer_Stop, _, TIMER_FLAG_NO_MAPCHANGE);
}
public Action Timer_Stop(Handle t) { g_hStop = null; PrintToChatAll(" \x04[KAYTOS]\x01 The demo of this match is saved."); End("match over"); return Plugin_Stop; }

public Action Cmd_Demo(int client, int args)
{
	if (g_Rec && !g_ByHand) { ReplyToCommand(client, "[KAYTOS] This match is being recorded already."); return Plugin_Handled; }
	if (g_Rec) { End("by hand"); ReplyToCommand(client, "[KAYTOS] Demo saved: %s.dem", g_File); return Plugin_Handled; }
	if (Begin(true)) ReplyToCommand(client, "[KAYTOS] Recording. !demo again stops it.");
	else ReplyToCommand(client, "[KAYTOS] GOTV comes with the next map change.");
	return Plugin_Handled;
}

public Action Cmd_Info(int args)
{
	PrintToServer("demo: GOTV %s, recording %d %s", Tv() ? "is here" : "is NOT here", g_Rec, g_Rec ? g_File : "");
	PrintToServer("demo: to the site %d (%d s), mix %d, people %d, database %d", g_Cast, g_Cast ? GetTime() - g_Cast : 0, g_CastMix, g_Names, g_Db != null);
	DirectoryListing d = OpenDirectory(DIR);
	if (d == null) return Plugin_Handled;
	char f[PLATFORM_MAX_PATH], p[PLATFORM_MAX_PATH];
	FileType kind;
	while (d.GetNext(f, sizeof(f), kind)) if (kind == FileType_File) { FormatEx(p, sizeof(p), "%s/%s", DIR, f); PrintToServer("demo: %s %.1f MB", f, FileSize(p) / 1048576.0); }
	delete d;
	return Plugin_Handled;
}
