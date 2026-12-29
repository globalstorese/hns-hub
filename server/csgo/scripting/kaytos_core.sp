// KAYTOS Core (CS:GO) - the CS:GO server's link to the KAYTOS site.
// A port of KaytosCore (CS 1.6): database, admins / bans / whitelist, live status, queue mixes
// from kaytos.xyz (only picked players play, captains /ready, 10 minute timer mix), leave bans,
// help for a team that is a player short, and the mix upload (match history, ranked).
//
// Everything goes to the CS:GO copies of the KAYTOS tables (cg_*), so CS:GO keeps its own
// queue, matches and ratings. Steam sign-ins on the site are shared with CS 1.6.
//
// Needs kaytos_mix.smx and a "kaytos" entry in addons/sourcemod/configs/databases.cfg.

#include <sourcemod>
#include <sdktools>
#include <cstrike>
#include <sdkhooks>
#include <kaytos_mix>
#include <kaytos_cg_schema>
#include "kaytos_arena.sp"

#pragma semicolon 1
#pragma newdecls required

#define VERSION "1.3.1"

public Plugin myinfo = {
	name = "KAYTOS Core (CS:GO)",
	author = "KAYTOS",
	description = "Database, queue mixes, bans and stats for kaytos.xyz",
	version = VERSION,
	url = "https://kaytos.xyz"
};

#define QPOLL_EVERY      3.0
#define LIVE_EVERY       10.0
#define LISTS_EVERY      60.0
#define QMIX_WINTIME     10.0      // minutes to survive in a queue mix
// Leaving a running queue mix: 2 minutes to come back, then a ban that doubles each time
// (30 min, 1 h, 2 h ... up to 7 days) and starts over after 7 days without leaving.
#define LEAVE_GRACE      120.0
#define LEAVE_BASE_MIN   30
#define LEAVE_MAX_MIN    10080
#define LEAVE_RESET_DAYS 7
// Prize matches (Cash / Scramble money matches from the site)
#define PRIZE_WINTIME    15.0      // minutes
#define PRIZE_GRACE      300.0     // 5 minutes to come back, then a prize match ban
#define LJ_ROUND_TIME    30        // the long jump round that decides who starts as T
#define LJ_MIN           200.0     // shorter jumps are hops and do not count
#define LJ_MAX           280.0     // longer is not a clean long jump (boost, bug)
#define COMMAND_MAX_AGE  120       // commands from the admin page older than this are dropped

#define PH_NONE    0
#define PH_FREEZE  1
#define PH_RUNNING 2
#define PH_OVER    3

Database g_Db;
bool g_DbReady;
ConVar g_cvWhitelist, g_cvDbConfig;

// Lists from the site (cached on disk for when the database is away)
StringMap g_White, g_Admins, g_BanExp, g_BanReason;
bool g_ListsLoaded;
char g_CacheFile[PLATFORM_MAX_PATH];

// Queue mix
int g_QId;
char g_QMap[64];
int g_QTTeam;                  // queue team (1/2) that starts as T
char g_QCap[2][32];
StringMap g_QTeam;             // SteamID -> queue team 1/2
StringMap g_QSpec;             // SteamIDs that pressed Spectate on the site
int g_QDone;                   // the queue mix that ended last: a late answer of the database must not bring it back
bool g_QLoaded, g_QStarted, g_QPolling, g_QSpecPolling;
bool g_QReady[2];
Handle g_hQStart;
Handle g_hMapChange;
char g_NextMap[64];

// Leaving a queue mix
ArrayList g_QLeave;            // "STEAM|name"
int g_QShort[3];               // queue team -> players gone for good
int g_QLifeTeam;               // queue team whose first T death this round gets an extra life
bool g_QAutoUnpause;

bool g_QKnife;                 // the knife battle still has to decide who starts as T

// Prize match (a queue mix the site marks "Cash match #12" / "Scramble money match #12")
int g_QPrize;
char g_QPrizeKind[12];
char g_QTeamName[3][32];
char g_QPrizeText[32];
StringMap g_QReadyP;           // prize match: every player types /ready
bool g_LJRound;
int g_LJLeft;
StringMap g_LJRoundJumps;      // SteamID -> distance in the long jump round
Handle g_hLJTick;

// Long jumps (warm-up and the prize match LJ round)
bool g_LJAir[MAXPLAYERS + 1], g_LJOk[MAXPLAYERS + 1], g_LJLastGround[MAXPLAYERS + 1], g_LJMsg[MAXPLAYERS + 1] = { true, ... };
float g_LJFrom[MAXPLAYERS + 1][3], g_LJLast[MAXPLAYERS + 1][3], g_LJLastVel[MAXPLAYERS + 1][3];
float g_LJPre[MAXPLAYERS + 1], g_LJAirAt[MAXPLAYERS + 1], g_LJGroundAt[MAXPLAYERS + 1];

// Commands from the admin page
bool g_CmdPolling;
bool g_LiveMixShown;
float g_FallAt[MAXPLAYERS + 1];

// Live and stats
int g_Phase = PH_NONE;
int g_MixRound;
float g_DeathAt[MAXPLAYERS + 1];
int g_RoundKills[MAXPLAYERS + 1];
StringMap g_LiveTotal;         // SteamID -> [kills, deaths, total surv]

// Per-round stats of the running mix (one entry per player per round)
enum {
	RS_SURV = 0, RS_KILLS, RS_DEATHS, RS_ASSISTS, RS_STABS, RS_DMG, RS_FALL,
	RS_FLASHTIME, RS_FLASHES, RS_BLINDED, RS_OWNAGES, RS_LASTTT, RS_COUNT
};
float g_Stat[MAXPLAYERS + 1][RS_COUNT];
float g_LastTStart[MAXPLAYERS + 1];
bool g_MixOn;
int g_MixStart;
char g_MixMapName[64];
ArrayList g_MPlayers;          // [steam(32), name(64), team] as strings "steam\tname\tteam"
StringMap g_MPlayerIndex;      // steam -> index in g_MPlayers
ArrayList g_MRounds;           // round rows: "tt\ta\tb"
ArrayList g_MStats;            // stat rows: "round\tplayer\tside\t12 stats"
int g_PendingRound = -1;       // round whose scores are filled in after the mix plugin counted it

public void OnPluginStart() {
	LoadTranslations("common.phrases");
	g_cvWhitelist = CreateConVar("kt_whitelist", "0", "1: only whitelisted players and admins may join", _, true, 0.0, true, 1.0);
	g_cvDbConfig = CreateConVar("kt_db_config", "kaytos", "Entry in databases.cfg to use");
	AutoExecConfig(true, "kaytos_core");

	g_White = new StringMap();
	g_Admins = new StringMap();
	g_BanExp = new StringMap();
	g_BanReason = new StringMap();
	g_QTeam = new StringMap();
	g_QSpec = new StringMap();
	g_QReadyP = new StringMap();
	g_LJRoundJumps = new StringMap();
	g_QLeave = new ArrayList(ByteCountToCells(100));
	g_LiveTotal = new StringMap();
	g_MPlayers = new ArrayList(ByteCountToCells(128));
	g_MPlayerIndex = new StringMap();
	g_MRounds = new ArrayList(ByteCountToCells(64));
	g_MStats = new ArrayList(ByteCountToCells(256));

	BuildPath(Path_SM, g_CacheFile, sizeof(g_CacheFile), "data/kaytos_cache.txt");
	LoadCache();

	RegConsoleCmd("sm_ready", Cmd_Ready, "Queue mix captains: start the mix");
	RegConsoleCmd("sm_unready", Cmd_Unready);
	RegConsoleCmd("sm_qmix", Cmd_QInfo);
	RegConsoleCmd("sm_lj", Cmd_LJToggle, "Long jump messages on/off");
	RegAdminCmd("sm_arena", Cmd_Arena, ADMFLAG_GENERIC, "Build or remove the sky knife arena");
	ArenaInit();
	RegConsoleCmd("sm_ljtop", Cmd_LJTop, "The 5 longest jumps");
	RegConsoleCmd("sm_mylj", Cmd_LJMine, "Your best long jump");
	// In-game admin commands go into the site's history (and bans into the ban list).
	AddCommandListener(Cmd_AdminHook, "sm_kick");
	AddCommandListener(Cmd_AdminHook, "sm_ban");
	AddCommandListener(Cmd_AdminHook, "sm_slay");
	AddCommandListener(Cmd_AdminHook, "sm_slap");
	AddCommandListener(Cmd_AdminHook, "sm_map");
	HookEvent("player_spawn", Event_PlayerSpawn);
	CreateTimer(2.0, Timer_Commands, _, TIMER_REPEAT);
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) SDKHook(i, SDKHook_OnTakeDamage, OnTakeDamage);
	AddCommandListener(Cmd_Say, "say");
	AddCommandListener(Cmd_Say, "say_team");

	HookEvent("player_death", Event_PlayerDeath);
	HookEvent("player_hurt", Event_PlayerHurt);
	HookEvent("player_falldamage", Event_FallDamage);
	HookEvent("player_blind", Event_PlayerBlind);
	HookEvent("weapon_fire", Event_WeaponFire);

	CreateTimer(QPOLL_EVERY, Timer_QPoll, _, TIMER_REPEAT);
	CreateTimer(LIVE_EVERY, Timer_Live, _, TIMER_REPEAT);
	CreateTimer(LISTS_EVERY, Timer_Lists, _, TIMER_REPEAT);
	CreateTimer(2.0, Timer_LiveMix, _, TIMER_REPEAT);

	ConnectDb();
}

public void OnMapStart() {
	g_hQStart = null;
	g_hMapChange = null;
	// the map was changed in the middle of a mix: the captains can start it again with /ready
	if (g_QId && g_QStarted) { g_QStarted = false; g_QReady[0] = g_QReady[1] = false; g_QLeave.Clear(); g_QShort[1] = g_QShort[2] = 0; g_QAutoUnpause = false; }
	g_MixOn = false; g_MixRound = 0; g_Phase = PH_NONE;
	if (g_DbReady) SyncMaps();
	ArenaMapStart();
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// The site keeps SteamIDs as STEAM_0:Y:Z; CS:GO reports STEAM_1:Y:Z.
bool GetSteam(int client, char[] out, int len) {
	if (!GetClientAuthId(client, AuthId_Steam2, out, len)) return false;
	if (strncmp(out, "STEAM_1:", 8) == 0) out[6] = '0';
	return strncmp(out, "STEAM_0:", 8) == 0;
}

bool IsRealPlayer(int client) {
	return client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client) && !IsClientSourceTV(client);
}

int FindBySteam(const char[] steam) {
	char s[32];
	for (int i = 1; i <= MaxClients; i++) {
		if (IsRealPlayer(i) && GetSteam(i, s, sizeof(s)) && StrEqual(s, steam)) return i;
	}
	return 0;
}

void ChatAll(const char[] fmt, any ...) {
	char msg[256];
	VFormat(msg, sizeof(msg), fmt, 2);
	PrintToChatAll(" \x01[\x04KAYTOS\x01] %s", msg);
}

void Chat(int client, const char[] fmt, any ...) {
	if (!IsRealPlayer(client)) return;
	char msg[256];
	SetGlobalTransTarget(client);
	VFormat(msg, sizeof(msg), fmt, 3);
	PrintToChat(client, " \x01[\x04KAYTOS\x01] %s", msg);
}

void Esc(const char[] input, char[] out, int len) {
	if (g_Db != null) g_Db.Escape(input, out, len);
	else strcopy(out, len, input);
}

void Query(const char[] sql) {
	if (g_Db != null) g_Db.Query(Q_Ignore, sql);
}

public void Q_Ignore(Database db, DBResultSet rs, const char[] error, any data) {
	if (error[0]) LogError("[KAYTOS] SQL: %s", error);
}

bool IsAdminClient(int client) {
	char steam[32], flags[32];
	if (GetSteam(client, steam, sizeof(steam)) && g_Admins.GetString(steam, flags, sizeof(flags))) return true;
	return (GetUserFlagBits(client) & (ADMFLAG_GENERIC | ADMFLAG_KICK | ADMFLAG_BAN | ADMFLAG_ROOT)) != 0;
}

bool MixRunning() {
	return KMix_GetMode() == KMODE_MIX && KMix_GetStatus() == KSTATUS_STARTED;
}

// Mix team (1 = A, 2 = B) and side (1 = T, 2 = CT) of a player now.
int LiveTeam(int client, int &side) {
	side = 0;
	int t = GetClientTeam(client);
	int tt = KMix_GetTeamTT();
	if (!tt) tt = KTEAM_A;
	if (t == CS_TEAM_T) { side = 1; return tt; }
	if (t == CS_TEAM_CT) { side = 2; return tt == KTEAM_A ? KTEAM_B : KTEAM_A; }
	return 0;
}

// ---------------------------------------------------------------------------
// Database
// ---------------------------------------------------------------------------

void ConnectDb() {
	char cfg[64];
	g_cvDbConfig.GetString(cfg, sizeof(cfg));
	if (!SQL_CheckConfig(cfg)) {
		LogError("[KAYTOS] No \"%s\" entry in databases.cfg - the site link is off.", cfg);
		return;
	}
	Database.Connect(OnDbConnect, cfg);
}

public void OnDbConnect(Database db, const char[] error, any data) {
	if (db == null) {
		LogError("[KAYTOS] Could not connect to the database: %s (retrying in 60 s)", error);
		CreateTimer(60.0, Timer_Reconnect);
		return;
	}
	g_Db = db;
	g_Db.SetCharset("utf8mb4");
	Transaction txn = new Transaction();
	for (int i = 0; i < sizeof(g_CgSchema); i++) txn.AddQuery(g_CgSchema[i]);
	g_Db.Execute(txn, OnSchemaReady, OnSchemaFailed);
}

public Action Timer_Reconnect(Handle t) {
	if (g_Db == null) ConnectDb();
	return Plugin_Stop;
}

public void OnSchemaReady(Database db, any data, int numQueries, DBResultSet[] results, any[] queryData) {
	g_DbReady = true;
	LogMessage("[KAYTOS] Connected to the KAYTOS database (CS:GO tables ready).");
	RefreshLists();
	SyncMaps();
}

public void OnSchemaFailed(Database db, any data, int numQueries, const char[] error, int failIndex, any[] queryData) {
	LogError("[KAYTOS] Could not create the CS:GO tables (%d): %s", failIndex, error);
	g_DbReady = true;   // the tables may exist already (made by the site); go on
	RefreshLists();
	SyncMaps();
}

// Maps the site's queue may pick: configs/kaytos/maps.ini ([category] then one map per line),
// or every map in mapcycle.txt as "skill".
void SyncMaps() {
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "configs/kaytos/maps.ini");
	File f = OpenFile(path, "rt");
	bool fromCycle = false;
	if (f == null) {
		f = OpenFile("mapcycle.txt", "rt");
		fromCycle = true;
	}
	if (f == null) return;
	char sql[8192] = "INSERT IGNORE INTO cg_maps (name, category) VALUES ";
	int rows;
	char line[160], cat[32] = "skill", e1[140], e2[70];
	while (f.ReadLine(line, sizeof(line))) {
		TrimString(line);
		if (!line[0] || line[0] == ';' || line[0] == '/') continue;
		if (line[0] == '[' && !fromCycle) {
			int end = FindCharInString(line, ']');
			if (end > 1) {
				line[end] = '\0';
				strcopy(cat, sizeof(cat), line[1]);
			}
			continue;
		}
		int sp = FindCharInString(line, ' ');
		if (sp > 0) line[sp] = '\0';
		if (!IsMapValid(line)) continue;
		Esc(line, e1, sizeof(e1));
		Esc(cat, e2, sizeof(e2));
		if (strlen(sql) > sizeof(sql) - 300) break;
		Format(sql, sizeof(sql), "%s%s('%s', '%s')", sql, rows ? ", " : "", e1, e2);
		rows++;
	}
	delete f;
	Query("DELETE FROM cg_maps");
	if (rows) Query(sql);
}

// ---------------------------------------------------------------------------
// Whitelist, admins and bans
// ---------------------------------------------------------------------------

public Action Timer_Lists(Handle t) {
	RefreshLists();
	return Plugin_Continue;
}

void RefreshLists() {
	if (!g_DbReady || g_Db == null) return;
	Transaction txn = new Transaction();
	txn.AddQuery("SELECT steamid FROM cg_whitelist");
	txn.AddQuery("SELECT steamid, flags FROM cg_admins");
	txn.AddQuery("SELECT steamid, expires, reason FROM cg_bans WHERE active = 1 AND (expires = 0 OR expires > UNIX_TIMESTAMP())");
	g_Db.Execute(txn, OnListsLoaded, OnListsFailed);
}

public void OnListsLoaded(Database db, any data, int numQueries, DBResultSet[] results, any[] queryData) {
	g_White.Clear();
	g_Admins.Clear();
	g_BanExp.Clear();
	g_BanReason.Clear();
	char steam[32], text[130];
	while (results[0].FetchRow()) {
		results[0].FetchString(0, steam, sizeof(steam));
		g_White.SetValue(steam, 1);
	}
	while (results[1].FetchRow()) {
		results[1].FetchString(0, steam, sizeof(steam));
		results[1].FetchString(1, text, sizeof(text));
		g_Admins.SetString(steam, text);
	}
	while (results[2].FetchRow()) {
		results[2].FetchString(0, steam, sizeof(steam));
		g_BanExp.SetValue(steam, results[2].FetchInt(1));
		results[2].FetchString(2, text, sizeof(text));
		g_BanReason.SetString(steam, text);
	}
	g_ListsLoaded = true;
	SaveCache();
	for (int i = 1; i <= MaxClients; i++) {
		if (IsRealPlayer(i)) {
			ApplyAdmin(i);
			CheckBan(i);
		}
	}
}

public void OnListsFailed(Database db, any data, int numQueries, const char[] error, int failIndex, any[] queryData) {
	LogError("[KAYTOS] Could not load the lists: %s", error);
}

void SaveCache() {
	File f = OpenFile(g_CacheFile, "wt");
	if (f == null) return;
	StringMapSnapshot snap = g_White.Snapshot();
	char key[32], text[130];
	for (int i = 0; i < snap.Length; i++) {
		snap.GetKey(i, key, sizeof(key));
		f.WriteLine("w %s", key);
	}
	delete snap;
	snap = g_Admins.Snapshot();
	for (int i = 0; i < snap.Length; i++) {
		snap.GetKey(i, key, sizeof(key));
		g_Admins.GetString(key, text, sizeof(text));
		f.WriteLine("a %s %s", key, text);
	}
	delete snap;
	snap = g_BanExp.Snapshot();
	for (int i = 0; i < snap.Length; i++) {
		int exp;
		snap.GetKey(i, key, sizeof(key));
		g_BanExp.GetValue(key, exp);
		text[0] = '\0';
		g_BanReason.GetString(key, text, sizeof(text));
		f.WriteLine("b %s %d %s", key, exp, text);
	}
	delete snap;
	delete f;
}

void LoadCache() {
	File f = OpenFile(g_CacheFile, "rt");
	if (f == null) return;
	char line[256], parts[4][130];
	while (f.ReadLine(line, sizeof(line))) {
		TrimString(line);
		if (!line[0]) continue;
		int n = ExplodeString(line, " ", parts, sizeof(parts), sizeof(parts[]), true);
		if (n < 2) continue;
		switch (parts[0][0]) {
			case 'w': g_White.SetValue(parts[1], 1);
			case 'a': g_Admins.SetString(parts[1], n > 2 ? parts[2] : "");
			case 'b': {
				g_BanExp.SetValue(parts[1], n > 2 ? StringToInt(parts[2]) : 0);
				g_BanReason.SetString(parts[1], n > 3 ? parts[3] : "");
			}
		}
	}
	delete f;
	g_ListsLoaded = true;
}

bool IsBanned(const char[] steam) {
	int exp;
	if (!g_BanExp.GetValue(steam, exp)) return false;
	return exp == 0 || exp > GetTime();
}

bool CheckBan(int client) {
	char steam[32];
	if (!GetSteam(client, steam, sizeof(steam)) || !IsBanned(steam)) return false;
	char reason[130];
	g_BanReason.GetString(steam, reason, sizeof(reason));
	KickClient(client, "You are banned from this server%s%s", reason[0] ? ": " : "", reason);
	return true;
}

// In-game admins from the site get their SourceMod flags (same letters as on 1.6).
void ApplyAdmin(int client) {
	char steam[32], flags[32];
	if (!GetSteam(client, steam, sizeof(steam)) || !g_Admins.GetString(steam, flags, sizeof(flags)) || !flags[0]) return;
	AdminId admin = GetUserAdmin(client);
	if (admin == INVALID_ADMIN_ID) {
		admin = CreateAdmin("KAYTOS");
		SetUserAdmin(client, admin, true);
	}
	int bits = ReadFlagString(flags);
	AdminFlag list[AdminFlags_TOTAL];
	int n = FlagBitsToArray(bits, list, sizeof(list));
	for (int i = 0; i < n; i++) admin.SetFlag(list[i], true);
}

public void OnClientPostAdminCheck(int client) {
	if (!IsRealPlayer(client)) return;
	g_DeathAt[client] = 0.0;
	g_RoundKills[client] = 0;
	ResetPlayerStats(client);
	if (CheckBan(client)) return;
	ApplyAdmin(client);
	char steam[32];
	if (!GetSteam(client, steam, sizeof(steam))) return;
	// A queue mix: picked players play, Spectate-from-the-site players watch, admins watch.
	if (g_QId && g_QLoaded) {
		int team;
		if (g_QTeam.GetValue(steam, team)) {
			if (g_QPrize) PrizeHere(steam);
			return;
		}
		if (g_QSpec.GetValue(steam, team)) return;
		if (!IsAdminClient(client)) {
			// Someone who just pressed Spectate may not be on our list yet: look again shortly.
			CreateTimer(QPOLL_EVERY + 2.5, Timer_QGrace, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
			return;
		}
	}
	if (g_cvWhitelist.BoolValue && g_ListsLoaded) {
		int v;
		if (!g_White.GetValue(steam, v) && !IsAdminClient(client)) {
			KickClient(client, "This server is invite only. Ask an admin to add your SteamID: %s", steam);
		}
	}
}

// ---------------------------------------------------------------------------
// Live status (the Live page and the queue's "on the server" marks)
// ---------------------------------------------------------------------------

public Action Timer_Live(Handle t) {
	if (!g_DbReady) return Plugin_Continue;
	int now = GetTime();
	char host[64], map[64], e1[140], e2[140];
	FindConVar("hostname").GetString(host, sizeof(host));
	GetCurrentMap(map, sizeof(map));
	Esc(host, e1, sizeof(e1));
	Esc(map, e2, sizeof(e2));
	bool mix = MixRunning();
	KMixRules rules = KMix_GetRules();
	int rounds = (mix && rules == KRULES_MR) ? FindConVar("hns_rounds").IntValue * 2 : 0;
	int players;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientConnected(i) && !IsFakeClient(i)) players++;
	}
	char sql[1024];
	Format(sql, sizeof(sql),
		"REPLACE INTO cg_live (id, updated, hostname, map, players, max_players, mix_active, mix_round, mix_rounds, rules, score_a, score_b) VALUES (1, %d, '%s', '%s', %d, %d, %d, %d, %d, %d, %.1f, %.1f)",
		now, e1, e2, players, GetMaxHumanPlayers(), mix ? 1 : 0, mix ? (g_MixRound > 0 ? g_MixRound : 1) : 0, rounds, view_as<int>(rules),
		mix ? KMix_GetScore(KTEAM_A) : 0.0, mix ? KMix_GetScore(KTEAM_B) : 0.0);
	Query(sql);

	char big[8192] = "REPLACE INTO cg_live_players (steamid, userid, name, team, updated) VALUES ";
	int n;
	char steam[32], name[MAX_NAME_LENGTH], es[70], en[140];
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsRealPlayer(i) || !GetSteam(i, steam, sizeof(steam))) continue;
		GetClientName(i, name, sizeof(name));
		Esc(steam, es, sizeof(es));
		Esc(name, en, sizeof(en));
		int side;
		int team = LiveTeam(i, side);
		Format(big, sizeof(big), "%s%s('%s', %d, '%s', %d, %d)", big, n ? ", " : "", es, GetClientUserId(i), en, team, now);
		n++;
	}
	if (n) Query(big);
	Format(sql, sizeof(sql), "DELETE FROM cg_live_players WHERE updated < %d", now);
	Query(sql);
	return Plugin_Continue;
}

// ---------------------------------------------------------------------------
// Queue mixes from kaytos.xyz
// ---------------------------------------------------------------------------

public Action Timer_QPoll(Handle t) {
	if (!g_DbReady || g_QPolling || g_Db == null) return Plugin_Continue;
	g_QPolling = true;
	g_Db.Query(Q_QMatch, "SELECT id, state, map, t_team, cap_a, cap_b, note FROM cg_qmatch WHERE state IN ('server', 'playing') ORDER BY id DESC LIMIT 1");
	return Plugin_Continue;
}

public void Q_QMatch(Database db, DBResultSet rs, const char[] error, any data) {
	g_QPolling = false;
	if (rs == null) {
		LogError("[KAYTOS] Could not read the queue mix: %s", error);
		return;
	}
	if (!rs.FetchRow()) {
		if (g_QId) QClear("The queue mix was canceled. The server is open again.");
		return;
	}
	int id = rs.FetchInt(0);
	if (id == g_QDone) return;
	if (id == g_QId) {
		if (g_QLoaded) QLoadSpec();
		return;
	}
	g_QId = id;
	g_QLoaded = false;
	g_QReady[0] = g_QReady[1] = false;
	g_QStarted = false;
	rs.FetchString(2, g_QMap, sizeof(g_QMap));
	g_QTTeam = rs.FetchInt(3);
	// t_team 0: a 5v5 knife battle on the sky arena decides who starts as T. Until then team A plays T.
	g_QKnife = (g_QTTeam == 0);
	if (g_QKnife) g_QTTeam = 1;
	rs.FetchString(4, g_QCap[0], sizeof(g_QCap[]));
	rs.FetchString(5, g_QCap[1], sizeof(g_QCap[]));
	char note[130];
	rs.FetchString(6, note, sizeof(note));
	PrizeFromNote(note);
	char sql[160];
	Format(sql, sizeof(sql), "SELECT steamid, team FROM cg_qmatch_players WHERE match_id = %d", id);
	g_Db.Query(Q_QRoster, sql, id);
}

public void Q_QRoster(Database db, DBResultSet rs, const char[] error, int id) {
	if (id != g_QId) return;
	if (rs == null) {
		LogError("[KAYTOS] Could not read the queue mix players: %s", error);
		g_QId = 0;   // again on the next poll
		return;
	}
	g_QTeam.Clear();
	char steam[32];
	while (rs.FetchRow()) {
		rs.FetchString(0, steam, sizeof(steam));
		g_QTeam.SetValue(steam, rs.FetchInt(1));
	}
	g_QLoaded = true;
	QLoadSpec();
	char map[64];
	GetCurrentMap(map, sizeof(map));
	if (g_QMap[0] && !StrEqual(map, g_QMap, false)) {
		if (IsMapValid(g_QMap)) {
			strcopy(g_NextMap, sizeof(g_NextMap), g_QMap);
			ChatAll("Queue mix \x0B#%d\x01 is ready: changing map to \x0B%s\x01 in 5 seconds.", g_QId, g_QMap);
			delete g_hMapChange;
			g_hMapChange = CreateTimer(5.0, Timer_ChangeMap, _, TIMER_FLAG_NO_MAPCHANGE);
		} else {
			LogError("[KAYTOS] Queue mix #%d: map %s is not on the server.", g_QId, g_QMap);
			ChatAll("Queue mix \x0B#%d\x01: map \x0B%s\x01 is missing on the server - ask an admin.", g_QId, g_QMap);
		}
		return;
	}
	LogMessage("[KAYTOS] Queue mix #%d loaded on %s.", g_QId, map);
	QEnforceAll();
	if (g_QPrize) {
		PrizeLoadInfo();
		ChatAll("\x04Prize match\x01 on \x0B%s\x01. Everyone types \x0B/ready\x01 - then a \x04long jump round\x01 decides who starts as T.", map);
	} else {
		ChatAll("Queue mix \x0B#%d\x01 on \x0B%s\x01. Captains: type \x0B/ready\x01 when everyone is here.", g_QId, map);
	}
}

public Action Timer_ChangeMap(Handle t) {
	g_hMapChange = null;
	if (g_NextMap[0]) ForceChangeLevel(g_NextMap, "KAYTOS queue mix");
	return Plugin_Stop;
}

void QEnforceAll() {
	char steam[32];
	int v;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsRealPlayer(i) || !GetSteam(i, steam, sizeof(steam))) continue;
		if (g_QTeam.GetValue(steam, v)) {
			QPlace(i);
		} else if (g_QSpec.GetValue(steam, v)) {
			QToSpec(i, true);
		} else if (!IsAdminClient(i)) {
			KickClient(i, "A KAYTOS queue mix is starting. Only the picked players can stay - to watch, press Spectate on the Live page at kaytos.xyz.");
		} else if (GetClientTeam(i) == CS_TEAM_T || GetClientTeam(i) == CS_TEAM_CT) {
			QToSpec(i, false);
			Chat(i, "A queue mix is on - you watch as an admin.");
		}
	}
}

int QSide(int client) {
	char steam[32];
	int team;
	if (!GetSteam(client, steam, sizeof(steam)) || !g_QTeam.GetValue(steam, team) || !team) return CS_TEAM_NONE;
	return team == g_QTTeam ? CS_TEAM_T : CS_TEAM_CT;
}

bool QIsSpec(int client) {
	char steam[32];
	int v;
	return GetSteam(client, steam, sizeof(steam)) && g_QSpec.GetValue(steam, v) && !g_QTeam.GetValue(steam, v);
}

void QPlace(int client) {
	if (!g_QId || !g_QLoaded || g_QStarted || !IsRealPlayer(client)) return;
	int side = QSide(client);
	if (side == CS_TEAM_NONE) return;
	if (GetClientTeam(client) != side) {
		if (GetClientTeam(client) <= CS_TEAM_SPECTATOR) ChangeClientTeam(client, side);
		else CS_SwitchTeam(client, side);
	}
	if (!IsPlayerAlive(client)) CreateTimer(0.3, Timer_QRespawn, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_QRespawn(Handle t, int userid) {
	int client = GetClientOfUserId(userid);
	if (IsRealPlayer(client) && !IsPlayerAlive(client)) {
		int team = GetClientTeam(client);
		if (team == CS_TEAM_T || team == CS_TEAM_CT) CS_RespawnPlayer(client);
	}
	return Plugin_Stop;
}

void QToSpec(int client, bool tell) {
	if (!IsRealPlayer(client)) return;
	if (GetClientTeam(client) != CS_TEAM_SPECTATOR) {
		if (IsPlayerAlive(client)) ForcePlayerSuicide(client);
		ChangeClientTeam(client, CS_TEAM_SPECTATOR);
	}
	if (tell) Chat(client, "You are watching queue mix \x0B#%d\x01 as a spectator.", g_QId);
}

public Action Timer_QGrace(Handle t, int userid) {
	int client = GetClientOfUserId(userid);
	if (!IsRealPlayer(client) || !g_QId) return Plugin_Stop;
	char steam[32];
	int v;
	if (!GetSteam(client, steam, sizeof(steam))) return Plugin_Stop;
	if (g_QTeam.GetValue(steam, v)) QPlace(client);
	else if (g_QSpec.GetValue(steam, v)) QToSpec(client, true);
	else if (!IsAdminClient(client)) {
		KickClient(client, "A KAYTOS queue mix is being played. Only the picked players can join - to watch, press Spectate on the Live page at kaytos.xyz.");
	}
	return Plugin_Stop;
}

// kaytos_mix asks where a joining player goes: the queue mix decides while it is loaded.
public Action KMix_OnPlayerJoin(int client, int &team) {
	if (!g_QId || !g_QLoaded || !IsRealPlayer(client)) return Plugin_Continue;
	if (QIsSpec(client)) {
		team = CS_TEAM_SPECTATOR;
		CreateTimer(1.0, Timer_TellSpec, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
		return Plugin_Changed;
	}
	int side = QSide(client);
	if (side != CS_TEAM_NONE) {
		if (!g_QStarted) {
			team = side;
			CreateTimer(1.0, Timer_TellSide, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
			return Plugin_Changed;
		}
		// A running mix puts a player who left back on his team itself. A picked player who was not here when it started is
		// unknown to it and would only watch: he goes to his own team when a place is free there.
		if (team == CS_TEAM_SPECTATOR) {
			int mine = QTeamOf(client), size, here;
			int now = (mine == g_QTTeam) == (KMix_GetTeamTT() == KTEAM_A) ? CS_TEAM_T : CS_TEAM_CT;
			StringMapSnapshot snap = g_QTeam.Snapshot();
			char s[32];
			for (int i = 0; i < snap.Length; i++) { snap.GetKey(i, s, sizeof(s)); int t; if (g_QTeam.GetValue(s, t) && t == mine) size++; }
			delete snap;
			for (int i = 1; i <= MaxClients; i++) if (i != client && IsRealPlayer(i) && GetClientTeam(i) == now) here++;
			if (here < size) {
				team = now;
				ChatAll("\x0B%N\x01 is here now and plays for his team from the next round.", client);
				return Plugin_Changed;
			}
		}
		return Plugin_Continue;
	}
	team = CS_TEAM_SPECTATOR;
	return Plugin_Changed;
}

public Action Timer_TellSpec(Handle t, int userid) {
	int client = GetClientOfUserId(userid);
	if (IsRealPlayer(client)) Chat(client, "You are watching queue mix \x0B#%d\x01 as a spectator.", g_QId);
	return Plugin_Stop;
}

public Action Timer_TellSide(Handle t, int userid) {
	int client = GetClientOfUserId(userid);
	if (IsRealPlayer(client) && !g_QStarted) {
		Chat(client, "Queue mix \x0B#%d\x01: you play on the %s side first. Captains start with \x0B/ready\x01.", g_QId, QSide(client) == CS_TEAM_T ? "T" : "CT");
	}
	return Plugin_Stop;
}

int QCaptain(int client) {
	char steam[32];
	if (!GetSteam(client, steam, sizeof(steam))) return -1;
	if (StrEqual(steam, g_QCap[0])) return 0;
	if (StrEqual(steam, g_QCap[1])) return 1;
	return -1;
}

int QMissing() {
	int missing;
	StringMapSnapshot snap = g_QTeam.Snapshot();
	char steam[32];
	for (int i = 0; i < snap.Length; i++) {
		snap.GetKey(i, steam, sizeof(steam));
		if (!FindBySteam(steam)) missing++;
	}
	delete snap;
	return missing;
}

public Action Cmd_Say(int client, const char[] command, int argc) {
	if (!IsRealPlayer(client)) return Plugin_Continue;
	char text[64];
	GetCmdArgString(text, sizeof(text));
	StripQuotes(text);
	TrimString(text);
	// "/ready" and "!ready" already run sm_ready (SourceMod chat triggers); ".ready" is handled here.
	if (StrEqual(text, ".ready", false)) QReady(client);
	else if (StrEqual(text, ".unready", false)) QUnready(client);
	else if (StrEqual(text, ".qmix", false)) QInfo(client);
	else if (StrEqual(text, ".lj", false)) Cmd_LJToggle(client, 0);
	else if (StrEqual(text, ".ljtop", false)) Cmd_LJTop(client, 0);
	else if (StrEqual(text, ".mylj", false)) Cmd_LJMine(client, 0);
	return Plugin_Continue;
}

public Action Cmd_Ready(int client, int args) { if (client) QReady(client); return Plugin_Handled; }
public Action Cmd_Unready(int client, int args) { if (client) QUnready(client); return Plugin_Handled; }
public Action Cmd_QInfo(int client, int args) { if (client) QInfo(client); return Plugin_Handled; }

void QReady(int client) {
	if (!g_QId || !g_QLoaded) return;
	if (g_QStarted) { Chat(client, "The mix is already running."); return; }
	if (g_QPrize) { PrizeReady(client, true); return; }
	int c = QCaptain(client);
	if (c < 0) { Chat(client, "Only the two captains can type /ready."); return; }
	// both ready, but nothing runs (somebody stopped the knife round): /ready starts it again
	bool again = g_QReady[0] && g_QReady[1] && g_hQStart == null && KMix_GetMode() != KMODE_KNIFE;
	if (g_QReady[c] && !again) return;
	g_QReady[c] = true;
	QSaveReady();
	int missing = QMissing();
	if (g_QReady[0] && g_QReady[1]) {
		if (missing) ChatAll("Both captains are ready - %s in \x0B3\x01 seconds! (\x0B%d\x01 picked player%s not here)", g_QKnife ? "the knife battle starts" : "the mix starts", missing, missing == 1 ? " is" : "s are");
		else ChatAll("Both captains are ready - %s in \x0B3\x01 seconds!", g_QKnife ? "the knife battle starts" : "the mix starts");
		delete g_hQStart;
		g_hQStart = CreateTimer(3.0, Timer_QStart, _, TIMER_FLAG_NO_MAPCHANGE);
	} else {
		if (missing) ChatAll("Captain \x0B%N\x01 is ready. Waiting for the other captain. \x0B%d\x01 player%s still missing.", client, missing, missing == 1 ? "" : "s");
		else ChatAll("Captain \x0B%N\x01 is ready. Waiting for the other captain.", client);
	}
}

void QUnready(int client) {
	if (!g_QId || g_QStarted) return;
	if (g_QPrize) { PrizeReady(client, false); return; }
	int c = QCaptain(client);
	if (c >= 0 && g_QReady[c]) {
		g_QReady[c] = false;
		delete g_hQStart;
		QSaveReady();
		ChatAll("Captain \x0B%N\x01 is no longer ready.", client);
	}
}

void QInfo(int client) {
	if (!g_QId) { Chat(client, "No queue mix right now."); return; }
	if (g_QPrize) {
		int total, here, ready;
		PrizeCounts(total, here, ready);
		Chat(client, "Prize match \x0B#%d\x01: \x04%s\x01 vs \x04%s\x01 for \x0B%s\x01 · ready %d/%d · on the server %d/%d", g_QPrize, g_QTeamName[1], g_QTeamName[2], g_QPrizeText, ready, total, here, total);
		return;
	}
	Chat(client, "Queue mix \x0B#%d\x01 · captains ready: %d/2 · missing players: %d", g_QId, view_as<int>(g_QReady[0]) + view_as<int>(g_QReady[1]), QMissing());
}

public Action Timer_QStart(Handle t) {
	g_hQStart = null;
	if (!g_QId || g_QStarted || !g_QReady[0] || !g_QReady[1]) return Plugin_Stop;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsRealPlayer(i)) QPlace(i);
	}
	int starter;
	for (int c = 0; c < 2 && !starter; c++) starter = FindBySteam(g_QCap[c]);
	if (!starter && g_QPrize) {
		for (int i = 1; i <= MaxClients && !starter; i++) if (IsRealPlayer(i) && QSide(i) != CS_TEAM_NONE) starter = i;
	}
	if (!starter) {
		ChatAll("No captain is on the server - the mix cannot start.");
		g_QReady[0] = g_QReady[1] = false;
		QSaveReady();
		return Plugin_Stop;
	}
	// First the knife battle on the sky arena; the mix starts when it is decided (Arena_KnifeDecided).
	if (g_QKnife && !g_QPrize) {
		if (!KMix_StartKnifeRound(starter)) LogError("[KAYTOS] Queue mix: the knife round could not start.");
		else ChatAll("\x04KNIFE BATTLE\x01 in the sky arena! The winning team starts as \x0BT\x01.");
		return Plugin_Stop;
	}
	// Queue mixes are always a timer mix: survive 10 minutes as T in total to win (prize matches: 15).
	KMix_SetTimerRules(g_QPrize ? PRIZE_WINTIME : QMIX_WINTIME);
	if (!KMix_StartMatch(starter)) LogError("[KAYTOS] Queue mix: the mix plugin could not start the match.");
	if (!g_QStarted && KMix_GetStatus() == KSTATUS_STARTED) {
		g_QStarted = true;
		QSetState("playing", "");
	}
	return Plugin_Stop;
}

void QSaveReady() {
	if (!g_DbReady || !g_QId) return;
	char sql[160];
	Format(sql, sizeof(sql), "UPDATE cg_qmatch SET ready_a = %d, ready_b = %d, updated = %d WHERE id = %d",
		view_as<int>(g_QReady[0]), view_as<int>(g_QReady[1]), GetTime(), g_QId);
	Query(sql);
}

void QSetState(const char[] state, const char[] note) {
	if (!g_DbReady || !g_QId) return;
	char e1[40], e2[140], sql[400];
	Esc(state, e1, sizeof(e1));
	Esc(note, e2, sizeof(e2));
	Format(sql, sizeof(sql), "UPDATE cg_qmatch SET state = '%s', note = IF('%s' = '', note, '%s'), updated = %d WHERE id = %d AND state IN ('server', 'playing')",
		e1, e2, e2, GetTime(), g_QId);
	Query(sql);
}

void QLoadSpec() {
	if (!g_DbReady || g_QSpecPolling || !g_QId || g_Db == null) return;
	g_QSpecPolling = true;
	char sql[128];
	Format(sql, sizeof(sql), "SELECT steamid FROM cg_qmatch_spec WHERE match_id = %d", g_QId);
	g_Db.Query(Q_QSpec, sql, g_QId);
}

public void Q_QSpec(Database db, DBResultSet rs, const char[] error, int id) {
	g_QSpecPolling = false;
	if (id != g_QId || rs == null) return;
	g_QSpec.Clear();
	char steam[32];
	while (rs.FetchRow()) {
		rs.FetchString(0, steam, sizeof(steam));
		g_QSpec.SetValue(steam, 1);
	}
}

void QClear(const char[] msg) {
	if (g_QId) g_QDone = g_QId;
	g_QId = 0;
	g_QLoaded = false;
	g_QStarted = false;
	g_QReady[0] = g_QReady[1] = false;
	g_QTeam.Clear();
	g_QSpec.Clear();
	g_QShort[1] = g_QShort[2] = 0;
	g_QLifeTeam = 0;
	g_QAutoUnpause = false;
	delete g_hQStart;
	g_QPrize = 0;
	g_QKnife = false;
	g_QReadyP.Clear();
	LJRoundStop();
	ChatAll("%s", msg);
}

// ---------------------------------------------------------------------------
// Leaving a queue mix, and help for the team that is a player short
// ---------------------------------------------------------------------------

int QTeamOf(int client) {
	char steam[32];
	int team;
	if (!GetSteam(client, steam, sizeof(steam)) || !g_QTeam.GetValue(steam, team)) return 0;
	return team;
}

int QLeaveFind(const char[] steam) {
	char e[100];
	int len = strlen(steam);
	for (int i = 0; i < g_QLeave.Length; i++) {
		g_QLeave.GetString(i, e, sizeof(e));
		if (strncmp(e, steam, len) == 0 && e[len] == '|') return i;
	}
	return -1;
}

void FormatBanTime(int minutes, char[] out, int len) {
	if (minutes >= 1440 && minutes % 1440 == 0) Format(out, len, "%d day%s", minutes / 1440, minutes == 1440 ? "" : "s");
	else if (minutes >= 60 && minutes % 60 == 0) Format(out, len, "%d hour%s", minutes / 60, minutes == 60 ? "" : "s");
	else Format(out, len, "%d minutes", minutes);
}

public void KMix_OnPlayerLeaveInMatch(int client) {
	if (!g_QId || !g_QStarted || !IsRealPlayer(client)) return;
	int team = QTeamOf(client);
	if (!team) return;
	char steam[32], name[MAX_NAME_LENGTH], e[100];
	GetSteam(client, steam, sizeof(steam));
	GetClientName(client, name, sizeof(name));
	if (QLeaveFind(steam) >= 0) return;
	Format(e, sizeof(e), "%s|%s", steam, name);
	g_QLeave.PushString(e);
	DataPack dp;
	CreateDataTimer(g_QPrize ? PRIZE_GRACE : LEAVE_GRACE, Timer_QLeaveExpire, dp, TIMER_FLAG_NO_MAPCHANGE);
	dp.WriteString(steam);
	if (g_QPrize) ChatAll("\x0B%s\x01 left the prize match. They have \x045 minutes\x01 to come back, or they are banned from prize matches.", name);
	else ChatAll("\x0B%s\x01 left the mix. They have \x042 minutes\x01 to come back, or they get banned.", name);
}

// Back in time: kaytos_mix puts him back on his team.
public void KMix_OnPlayerJoinInMatch(int client, bool replaced) {
	if (!g_QId) return;
	char steam[32];
	if (!GetSteam(client, steam, sizeof(steam))) return;
	int i = QLeaveFind(steam);
	if (i < 0) return;
	g_QLeave.Erase(i);
	ChatAll("\x0B%N\x01 is back in the mix.", client);
	if (!g_QLeave.Length && KMix_GetState() == KSTATE_PAUSED) {
		ChatAll("Everyone is back - the mix goes on in \x043 seconds\x01.");
		CreateTimer(3.0, Timer_QUnpause, _, TIMER_FLAG_NO_MAPCHANGE);
	}
}

public Action Timer_QUnpause(Handle t) {
	if (MixRunning() && KMix_GetState() == KSTATE_PAUSED) KMix_Unpause();
	return Plugin_Stop;
}

public Action Timer_QLeaveExpire(Handle t, DataPack dp) {
	dp.Reset();
	char steam[32];
	dp.ReadString(steam, sizeof(steam));
	int i = QLeaveFind(steam);
	if (i < 0) return Plugin_Stop;   // came back, or the mix was stopped
	char e[100], name[64];
	g_QLeave.GetString(i, e, sizeof(e));
	strcopy(name, sizeof(name), e[strlen(steam) + 1]);
	g_QLeave.Erase(i);
	int team;
	if (g_QId && g_QTeam.GetValue(steam, team) && team) {
		g_QShort[team]++;
		ChatAll("\x0B%s\x01 did not come back. \x0BTeam %s\x01 plays a player short and gets help: an extra life on T, flashbangs on CT.", name, team == 1 ? "A" : "B");
		// Go on without him: unpausing makes kaytos_mix count the smaller team.
		if (MixRunning()) {
			if (KMix_GetState() == KSTATE_PAUSED) CreateTimer(2.0, Timer_QUnpause, _, TIMER_FLAG_NO_MAPCHANGE);
			else g_QAutoUnpause = true;
		}
	}
	if (g_QPrize) PrizeStrike(steam, name);
	else QLeaveBan(steam, name);
	return Plugin_Stop;
}

void QLeaveBan(const char[] steam, const char[] name) {
	if (!g_DbReady || g_Db == null) return;
	char es[70], sql[200];
	Esc(steam, es, sizeof(es));
	Format(sql, sizeof(sql), "SELECT strikes, last_at FROM cg_leave_strikes WHERE steamid = '%s'", es);
	DataPack dp = new DataPack();
	dp.WriteCell(g_QId);
	dp.WriteString(steam);
	dp.WriteString(name);
	g_Db.Query(Q_LeaveStrikes, sql, dp);
}

public void Q_LeaveStrikes(Database db, DBResultSet rs, const char[] error, DataPack dp) {
	dp.Reset();
	int qid = dp.ReadCell();
	char steam[32], name[64];
	dp.ReadString(steam, sizeof(steam));
	dp.ReadString(name, sizeof(name));
	delete dp;
	if (rs == null) {
		LogError("[KAYTOS] leave strikes: %s", error);
		return;
	}
	int now = GetTime(), strikes = 0;
	if (rs.FetchRow()) {
		int last = rs.FetchInt(1);
		strikes = (now - last > LEAVE_RESET_DAYS * 86400) ? 0 : rs.FetchInt(0);
	}
	strikes++;
	int minutes = LEAVE_BASE_MIN;
	for (int i = 1; i < strikes && minutes < LEAVE_MAX_MIN; i++) minutes *= 2;
	if (minutes > LEAVE_MAX_MIN) minutes = LEAVE_MAX_MIN;
	char es[70], en[140], sql[512], timeText[24], reason[128], er[260];
	Esc(steam, es, sizeof(es));
	Esc(name, en, sizeof(en));
	Format(sql, sizeof(sql),
		"INSERT INTO cg_leave_strikes (steamid, strikes, last_at) VALUES ('%s', %d, %d) ON DUPLICATE KEY UPDATE strikes = VALUES(strikes), last_at = VALUES(last_at)",
		es, strikes, now);
	Query(sql);
	FormatBanTime(minutes, timeText, sizeof(timeText));
	Format(reason, sizeof(reason), "Left queue mix #%d (leave %d in a row): %s", qid, strikes, timeText);
	Esc(reason, er, sizeof(er));
	Format(sql, sizeof(sql),
		"INSERT INTO cg_bans (steamid, name, reason, admin, created, expires, active) VALUES ('%s', '%s', '%s', 'KAYTOS', %d, %d, 1)",
		es, en, er, now, now + minutes * 60);
	Query(sql);
	g_BanExp.SetValue(steam, now + minutes * 60);
	g_BanReason.SetString(steam, reason);
	ChatAll("\x0B%s\x01 is banned for \x04%s\x01 for leaving the mix.", name, timeText);
}

// Current side of a queue team, from its players on the server.
int QTeamSide(int team) {
	for (int i = 1; i <= MaxClients; i++) {
		if (IsRealPlayer(i) && QTeamOf(i) == team) {
			int t = GetClientTeam(i);
			if (t == CS_TEAM_T || t == CS_TEAM_CT) return t;
		}
	}
	return CS_TEAM_NONE;
}

// Each round of a running queue mix: the team that is a player short gets its help.
void QRoundBonus() {
	g_QLifeTeam = 0;
	if (!g_QId || !g_QStarted) return;
	if (g_QAutoUnpause) CreateTimer(2.5, Timer_QAutoUnpause, _, TIMER_FLAG_NO_MAPCHANGE);
	for (int team = 1; team <= 2; team++) {
		if (g_QShort[team] <= 0) continue;
		int side = QTeamSide(team);
		if (side == CS_TEAM_T) {
			g_QLifeTeam = team;
			ChatAll("\x0BTeam %s\x01 is a player short: the first of them to die this round gets an \x04extra life\x01.", team == 1 ? "A" : "B");
		} else if (side == CS_TEAM_CT) {
			CreateTimer(0.5, Timer_QFlashes, team, TIMER_FLAG_NO_MAPCHANGE);
		}
	}
}

public Action Timer_QAutoUnpause(Handle t) {
	if (g_QAutoUnpause && KMix_GetState() == KSTATE_PAUSED) {
		g_QAutoUnpause = false;
		KMix_Unpause();
	}
	return Plugin_Stop;
}

public Action Timer_QFlashes(Handle t, int team) {
	if (!MixRunning()) return Plugin_Stop;
	int pool[MAXPLAYERS], n;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsRealPlayer(i) && IsPlayerAlive(i) && QTeamOf(i) == team && GetClientTeam(i) == CS_TEAM_CT) pool[n++] = i;
	}
	for (int g = 0; g < 2 && n > 0; g++) {
		int k = GetRandomInt(0, n - 1);
		int client = pool[k];
		pool[k] = pool[--n];
		GivePlayerItem(client, "weapon_flashbang");
		Chat(client, "Your team is a player short: you get a \x04flashbang\x01 this round.");
	}
	ChatAll("\x0BTeam %s\x01 is a player short: two of their CTs got a flashbang this round.", team == 1 ? "A" : "B");
	return Plugin_Stop;
}

public Action Timer_QExtraLife(Handle t, int userid) {
	int client = GetClientOfUserId(userid);
	if (!IsRealPlayer(client) || IsPlayerAlive(client) || !MixRunning() || GetClientTeam(client) != CS_TEAM_T) return Plugin_Stop;
	CS_RespawnPlayer(client);
	ChatAll("\x0B%N\x01 gets an \x04extra life\x01 - their team is a player short.", client);
	return Plugin_Stop;
}

// ---------------------------------------------------------------------------
// The mix: rounds, live view and stats
// ---------------------------------------------------------------------------

void ResetPlayerStats(int client) {
	for (int s = 0; s < RS_COUNT; s++) g_Stat[client][s] = 0.0;
	g_LastTStart[client] = 0.0;
}

public void KMix_OnMatchStarted() {
	g_MixRound = 1;
	g_MixOn = true;
	g_MixStart = GetTime();
	GetCurrentMap(g_MixMapName, sizeof(g_MixMapName));
	g_MPlayers.Clear();
	g_MPlayerIndex.Clear();
	g_MRounds.Clear();
	g_MStats.Clear();
	g_LiveTotal.Clear();
	g_PendingRound = -1;
	g_Phase = PH_FREEZE;
	for (int i = 1; i <= MaxClients; i++) ResetPlayerStats(i);
	char sql[128];
	Format(sql, sizeof(sql), "DELETE FROM cg_live_events WHERE at < %d", GetTime() - 6 * 3600);
	Query(sql);
	LiveEvent("mix_start", 0, 0, "");
	if (g_QId && !g_QStarted) {
		g_QStarted = true;
		QSetState("playing", "");
	}
}

public void KMix_OnRoundStart() {
	g_Phase = PH_FREEZE;
	for (int i = 1; i <= MaxClients; i++) {
		g_DeathAt[i] = 0.0;
		g_RoundKills[i] = 0;
		ResetPlayerStats(i);
	}
}

public void KMix_OnFreezeEnd() {
	if (!MixRunning()) return;
	g_Phase = PH_RUNNING;
	QRoundBonus();
	UpdateLastT(0);
}

// A pause or restart: this round does not count.
public void KMix_OnMatchResetRound() {
	for (int i = 1; i <= MaxClients; i++) ResetPlayerStats(i);
	g_Phase = PH_FREEZE;
}

float RoundSurv(int client) {
	if (g_Phase != PH_RUNNING && g_Phase != PH_OVER) return 0.0;
	if (g_DeathAt[client] > 0.0) return g_DeathAt[client];
	if (IsPlayerAlive(client)) return KMix_GetRoundTime();
	return 0.0;
}

// The last T alive collects "time as last T".
void UpdateLastT(int ignore) {
	int last = 0, alive = 0;
	for (int i = 1; i <= MaxClients; i++) {
		if (i != ignore && IsRealPlayer(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_T) {
			alive++;
			last = i;
		}
	}
	if (alive == 1 && g_LastTStart[last] == 0.0) g_LastTStart[last] = KMix_GetRoundTime() + 0.001;
}

void CloseLastT(int client) {
	if (g_LastTStart[client] > 0.0) {
		g_Stat[client][RS_LASTTT] += KMix_GetRoundTime() - (g_LastTStart[client] - 0.001);
		g_LastTStart[client] = 0.0;
	}
}

public void Event_PlayerDeath(Event e, const char[] name, bool dontBroadcast) {
	int victim = GetClientOfUserId(e.GetInt("userid"));
	int attacker = GetClientOfUserId(e.GetInt("attacker"));
	int assister = GetClientOfUserId(e.GetInt("assister"));
	if (!IsRealPlayer(victim)) return;
	// Extra life for the short team's first T death.
	if (g_QLifeTeam && MixRunning() && GetClientTeam(victim) == CS_TEAM_T && QTeamOf(victim) == g_QLifeTeam) {
		g_QLifeTeam = 0;
		CreateTimer(1.5, Timer_QExtraLife, GetClientUserId(victim), TIMER_FLAG_NO_MAPCHANGE);
	}
	if (!MixRunning() || g_Phase != PH_RUNNING) return;
	if (IsRealPlayer(attacker) && attacker != victim) LiveEvent("kill", attacker, victim, "");
	else if (GetGameTime() - g_FallAt[victim] < 0.25) LiveEvent("fall", 0, victim, "");
	else LiveEvent("died", 0, victim, "");
	if (GetClientTeam(victim) == CS_TEAM_T) {
		g_DeathAt[victim] = KMix_GetRoundTime();
		CloseLastT(victim);
		UpdateLastT(victim);
	} else if (GetClientTeam(victim) == CS_TEAM_CT) {
		g_Stat[victim][RS_DEATHS] += 1.0;
	}
	if (IsRealPlayer(attacker) && attacker != victim && GetClientTeam(attacker) == CS_TEAM_CT) {
		g_Stat[attacker][RS_KILLS] += 1.0;
		g_RoundKills[attacker]++;
	}
	if (IsRealPlayer(assister) && GetClientTeam(assister) == CS_TEAM_CT) g_Stat[assister][RS_ASSISTS] += 1.0;
}

public void Event_PlayerHurt(Event e, const char[] name, bool dontBroadcast) {
	if (!MixRunning() || g_Phase != PH_RUNNING) return;
	int victim = GetClientOfUserId(e.GetInt("userid"));
	int attacker = GetClientOfUserId(e.GetInt("attacker"));
	if (!IsRealPlayer(attacker) || attacker == victim || GetClientTeam(attacker) != CS_TEAM_CT) return;
	char weapon[32];
	e.GetString("weapon", weapon, sizeof(weapon));
	if (StrContains(weapon, "knife") != -1 || StrContains(weapon, "bayonet") != -1) {
		g_Stat[attacker][RS_STABS] += 1.0;
		g_Stat[attacker][RS_DMG] += float(e.GetInt("dmg_health"));
	}
}

public void Event_FallDamage(Event e, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(e.GetInt("userid"));
	if (client > 0) g_FallAt[client] = GetGameTime();
	if (!MixRunning() || g_Phase != PH_RUNNING) return;
	if (IsRealPlayer(client)) g_Stat[client][RS_FALL] += e.GetFloat("damage");
}

public void Event_PlayerBlind(Event e, const char[] name, bool dontBroadcast) {
	if (!MixRunning() || g_Phase != PH_RUNNING) return;
	int victim = GetClientOfUserId(e.GetInt("userid"));
	int attacker = GetClientOfUserId(e.GetInt("attacker"));
	if (!IsRealPlayer(victim) || !IsRealPlayer(attacker) || GetClientTeam(victim) != CS_TEAM_CT || GetClientTeam(attacker) != CS_TEAM_T) return;
	g_Stat[attacker][RS_BLINDED] += 1.0;
	g_Stat[attacker][RS_FLASHTIME] += e.GetFloat("blind_duration");
}

public void Event_WeaponFire(Event e, const char[] name, bool dontBroadcast) {
	if (!MixRunning() || g_Phase != PH_RUNNING) return;
	int client = GetClientOfUserId(e.GetInt("userid"));
	char weapon[32];
	e.GetString("weapon", weapon, sizeof(weapon));
	if (IsRealPlayer(client) && GetClientTeam(client) == CS_TEAM_T && StrContains(weapon, "flashbang") != -1) g_Stat[client][RS_FLASHES] += 1.0;
}

int MatchPlayerIndex(int client, int team) {
	char steam[32], name[MAX_NAME_LENGTH], row[128];
	if (!GetSteam(client, steam, sizeof(steam))) return -1;
	int idx;
	if (g_MPlayerIndex.GetValue(steam, idx)) return idx;
	GetClientName(client, name, sizeof(name));
	ReplaceString(name, sizeof(name), "\t", " ");
	Format(row, sizeof(row), "%s\t%s\t%d", steam, name, team);
	idx = g_MPlayers.PushString(row);
	g_MPlayerIndex.SetValue(steam, idx);
	return idx;
}

// Round over (before kaytos_mix counts it): write down who played and how.
public void KMix_OnRoundEnd(bool ctWin) {
	bool count = MixRunning() && KMix_GetState() == KSTATE_ENABLED && g_Phase == PH_RUNNING;
	g_Phase = PH_OVER;
	if (!count) return;
	RecordRound();
	RequestFrame(Frame_ApplyScore);
}

void RecordRound() {
	int tt = KMix_GetTeamTT();
	char row[64];
	Format(row, sizeof(row), "%d\t0\t0", tt);
	int round = g_MRounds.PushString(row);
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsRealPlayer(i)) continue;
		int side;
		int team = LiveTeam(i, side);
		if (!team) continue;
		if (side == 1) {
			g_Stat[i][RS_SURV] = RoundSurv(i);
			CloseLastT(i);
		}
		int idx = MatchPlayerIndex(i, team);
		if (idx < 0) continue;
		char stats[256];
		Format(stats, sizeof(stats), "%d\t%d\t%d", round, idx, side);
		for (int s = 0; s < RS_COUNT; s++) Format(stats, sizeof(stats), "%s\t%.2f", stats, g_Stat[i][s]);
		g_MStats.PushString(stats);
		// Live totals for the Live page.
		char steam[32];
		GetSteam(i, steam, sizeof(steam));
		float tot[3];
		g_LiveTotal.GetArray(steam, tot, 3);
		tot[0] += g_Stat[i][RS_KILLS];
		tot[1] += g_Stat[i][RS_DEATHS];
		tot[2] += g_Stat[i][RS_SURV];
		g_LiveTotal.SetArray(steam, tot, 3);
	}
	g_PendingRound = round;
	int tAll, tAlive;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsRealPlayer(i) && GetClientTeam(i) == CS_TEAM_T) {
			tAll++;
			if (IsPlayerAlive(i)) tAlive++;
		}
	}
	char detail[64];
	Format(detail, sizeof(detail), "%d of %d Ts survived", tAlive, tAll);
	LiveEvent("round_end", 0, 0, detail);
	g_MixRound++;
}

// After kaytos_mix counted the round: the scores after it.
public void Frame_ApplyScore(any data) {
	ApplyPendingScore();
}

void ApplyPendingScore() {
	if (g_PendingRound < 0 || g_PendingRound >= g_MRounds.Length) return;
	char row[64], parts[3][16];
	g_MRounds.GetString(g_PendingRound, row, sizeof(row));
	ExplodeString(row, "\t", parts, sizeof(parts), sizeof(parts[]));
	Format(row, sizeof(row), "%s\t%.2f\t%.2f", parts[0], KMix_GetScore(KTEAM_A), KMix_GetScore(KTEAM_B));
	g_MRounds.SetString(g_PendingRound, row);
	g_PendingRound = -1;
}

public void KMix_OnMatchFinished(int winnerSide) {
	// A timer mix ends in the middle of a round: that round counts too.
	if (g_Phase == PH_RUNNING) {
		g_Phase = PH_OVER;
		RecordRound();
	}
	ApplyPendingScore();
	float a = KMix_GetScore(KTEAM_A), b = KMix_GetScore(KTEAM_B);
	int tt = KMix_GetTeamTT();
	// winnerSide: 1 = the side playing T won, 2 = CT won (like the 1.6 parses).
	int winner = winnerSide == 1 ? tt : (tt == KTEAM_A ? KTEAM_B : KTEAM_A);
	UploadMix("finished", winner, a, b);
	g_MixRound = 0;
	g_MixOn = false;
	g_Phase = PH_NONE;
	LiveEvent("mix_end", 0, 0, winner == KTEAM_A ? "Team A won" : "Team B won");
	if (g_QId && g_QStarted && g_QPrize) {
		// "a" is the team that started as T, and that can be team 2: the prize goes to the team that really won
		// (by "winner", not by the clocks: a team that gives up loses, also when its clock was ahead)
		PrizeFinish(winner == KTEAM_A ? g_QTTeam : 3 - g_QTTeam);
		QClear("The prize match is over - thanks for playing! The server is open again.");
	} else if (g_QId && g_QStarted) {
		// the mix calls the team that started as T "A"; on the site A and B are the teams the captains picked
		QSetState("done", (winner == KTEAM_A) == (g_QTTeam == 1) ? "Team A won" : "Team B won");
		QClear("The queue mix is over - thanks for playing! The server is open again.");
	}
}

public void KMix_OnMatchCanceled() {
	if (g_Phase != PH_NONE) LiveEvent("mix_end", 0, 0, "Stopped");
	// A stopped mix bans nobody who was still on the clock.
	g_QLeave.Clear();
	if (g_MixOn && g_MRounds.Length > 0) {
		ApplyPendingScore();
		UploadMix("stopped", 0, KMix_GetScore(KTEAM_A), KMix_GetScore(KTEAM_B));
	}
	g_MixRound = 0;
	g_MixOn = false;
	g_Phase = PH_NONE;
	if (g_QId && g_QStarted) {
		QSetState("canceled", "The mix was stopped in game");
		QClear("The queue mix was stopped. The server is open again.");
	}
}

// Live mix table for the site (scores, who is alive, survive times).
public Action Timer_LiveMix(Handle t) {
	if (!g_DbReady) return Plugin_Continue;
	int now = GetTime();
	if (!MixRunning() || g_Phase == PH_NONE) {
		if (g_LiveMixShown) {
			Query("DELETE FROM cg_live_mix");
			char q[200];
			Format(q, sizeof(q), "REPLACE INTO cg_live_round (id, round_no, phase, elapsed, round_time, tt_team, updated) VALUES (1, 0, 0, 0, 0, 0, %d)", now);
			Query(q);
			g_LiveMixShown = false;
		}
		return Plugin_Continue;
	}
	g_LiveMixShown = true;
	char big[8192] = "REPLACE INTO cg_live_mix (steamid, name, team, side, alive, kills, deaths, rkills, surv, total_surv, updated) VALUES ";
	int n;
	char steam[32], name[MAX_NAME_LENGTH], es[70], en[140];
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsRealPlayer(i) || !GetSteam(i, steam, sizeof(steam))) continue;
		int side;
		int team = LiveTeam(i, side);
		if (!team) continue;
		float tot[3];
		g_LiveTotal.GetArray(steam, tot, 3);
		GetClientName(i, name, sizeof(name));
		Esc(steam, es, sizeof(es));
		Esc(name, en, sizeof(en));
		float surv = side == 1 ? RoundSurv(i) : 0.0;
		Format(big, sizeof(big), "%s%s('%s', '%s', %d, %d, %d, %d, %d, %d, %.1f, %.1f, %d)", big, n ? ", " : "", es, en, team, side,
			IsPlayerAlive(i) ? 1 : 0, RoundToFloor(tot[0] + g_Stat[i][RS_KILLS]), RoundToFloor(tot[1] + g_Stat[i][RS_DEATHS]),
			g_RoundKills[i], surv, tot[2] + surv, now);
		n++;
	}
	if (n) Query(big);
	char sql[256];
	Format(sql, sizeof(sql), "DELETE FROM cg_live_mix WHERE updated < %d", now - 6);
	Query(sql);
	Format(sql, sizeof(sql), "REPLACE INTO cg_live_round (id, round_no, phase, elapsed, round_time, tt_team, updated) VALUES (1, %d, %d, %.1f, %.0f, %d, %d)",
		g_MixRound, g_Phase, KMix_GetRoundTime(), KMix_GetRoundLength(), KMix_GetTeamTT(), now);
	Query(sql);
	return Plugin_Continue;
}

// ---------------------------------------------------------------------------
// Mix upload: match history, round stats (ranked is worked out by the site)
// ---------------------------------------------------------------------------

void UploadMix(const char[] result, int winner, float a, float b) {
	if (!g_DbReady || g_Db == null || g_MRounds.Length == 0) return;
	char file[48], em[140], er[40], sql[600];
	Format(file, sizeof(file), "csgo_%d.json", g_MixStart);
	Esc(g_MixMapName, em, sizeof(em));
	Esc(result, er, sizeof(er));
	Format(sql, sizeof(sql),
		"INSERT IGNORE INTO cg_matches (file, started, map, rules, result, winner, score_a, score_b, rounds) VALUES ('%s', %d, '%s', %d, '%s', %d, %.2f, %.2f, %d)",
		file, g_MixStart, em, view_as<int>(KMix_GetRules()), er, winner, a, b, g_MRounds.Length);
	// The rows go with the query: the mix data is cleared when the next one starts.
	DataPack dp = new DataPack();
	dp.WriteCell(g_MPlayers.Clone());
	dp.WriteCell(g_MRounds.Clone());
	dp.WriteCell(g_MStats.Clone());
	dp.WriteCell(FindConVar("hns_boost").BoolValue);
	g_Db.Query(Q_UploadMatch, sql, dp);
}

public void Q_UploadMatch(Database db, DBResultSet rs, const char[] error, DataPack dp) {
	dp.Reset();
	ArrayList players = dp.ReadCell();
	ArrayList rounds = dp.ReadCell();
	ArrayList stats = dp.ReadCell();
	bool boost = dp.ReadCell();
	delete dp;
	if (rs == null || rs.AffectedRows == 0) {
		if (rs == null) LogError("[KAYTOS] Could not upload the mix: %s", error);
		delete players; delete rounds; delete stats;
		return;
	}
	int matchId = rs.InsertId;
	int now = GetTime();
	char row[256], parts[16][64], e1[70], e2[140];
	char q1[12000] = "INSERT IGNORE INTO cg_match_players (match_id, steamid, name, team) VALUES ";
	char q2[12000] = "INSERT INTO cg_players (steamid, name, first_seen, last_seen) VALUES ";
	for (int p = 0; p < players.Length; p++) {
		players.GetString(p, row, sizeof(row));
		ExplodeString(row, "\t", parts, 3, sizeof(parts[]));
		Esc(parts[0], e1, sizeof(e1));
		Esc(parts[1], e2, sizeof(e2));
		Format(q1, sizeof(q1), "%s%s(%d, '%s', '%s', %d)", q1, p ? ", " : "", matchId, e1, e2, StringToInt(parts[2]));
		Format(q2, sizeof(q2), "%s%s('%s', '%s', %d, %d)", q2, p ? ", " : "", e1, e2, now, now);
	}
	if (players.Length) {
		Query(q1);
		StrCat(q2, sizeof(q2), " ON DUPLICATE KEY UPDATE name = VALUES(name), last_seen = VALUES(last_seen)");
		Query(q2);
	}
	char q3[8192] = "INSERT IGNORE INTO cg_rounds (match_id, round_no, tt, score_a, score_b) VALUES ";
	for (int r = 0; r < rounds.Length; r++) {
		rounds.GetString(r, row, sizeof(row));
		ExplodeString(row, "\t", parts, 3, sizeof(parts[]));
		Format(q3, sizeof(q3), "%s%s(%d, %d, %d, %s, %s)", q3, r ? ", " : "", matchId, r + 1, StringToInt(parts[0]), parts[1], parts[2]);
	}
	if (rounds.Length) Query(q3);
	char head[] = "INSERT IGNORE INTO cg_round_stats (match_id, round_no, steamid, side, surv, kills, deaths, assists, stabs, dmg, fall, flashtime, flashes, blinded, ownages, lasttt) VALUES ";
	char q4[12000];
	strcopy(q4, sizeof(q4), head);
	int n;
	char prow[128], pparts[3][64];
	for (int s = 0; s < stats.Length; s++) {
		stats.GetString(s, row, sizeof(row));
		int cnt = ExplodeString(row, "\t", parts, sizeof(parts), sizeof(parts[]));
		if (cnt < 3 + RS_COUNT) continue;
		int pidx = StringToInt(parts[1]);
		if (pidx < 0 || pidx >= players.Length) continue;
		players.GetString(pidx, prow, sizeof(prow));
		ExplodeString(prow, "\t", pparts, 3, sizeof(pparts[]));
		Esc(pparts[0], e1, sizeof(e1));
		Format(q4, sizeof(q4), "%s%s(%d, %d, '%s', %d, %.2f, %d, %d, %d, %d, %d, %d, %.2f, %d, %d, %d, %.2f)", q4, n ? ", " : "",
			matchId, StringToInt(parts[0]) + 1, e1, StringToInt(parts[2]),
			StringToFloat(parts[3 + RS_SURV]),
			RoundFloat(StringToFloat(parts[3 + RS_KILLS])), RoundFloat(StringToFloat(parts[3 + RS_DEATHS])),
			RoundFloat(StringToFloat(parts[3 + RS_ASSISTS])), RoundFloat(StringToFloat(parts[3 + RS_STABS])),
			RoundFloat(StringToFloat(parts[3 + RS_DMG])), RoundFloat(StringToFloat(parts[3 + RS_FALL])),
			StringToFloat(parts[3 + RS_FLASHTIME]),
			RoundFloat(StringToFloat(parts[3 + RS_FLASHES])), RoundFloat(StringToFloat(parts[3 + RS_BLINDED])),
			RoundFloat(StringToFloat(parts[3 + RS_OWNAGES])), StringToFloat(parts[3 + RS_LASTTT]));
		n++;
		if (n >= 40) {
			Query(q4);
			strcopy(q4, sizeof(q4), head);
			n = 0;
		}
	}
	if (n) Query(q4);
	char sql[160];
	Format(sql, sizeof(sql), "REPLACE INTO cg_match_mode (match_id, mode) VALUES (%d, '%s')", matchId, boost ? "boost" : "skill");
	Query(sql);
	LogMessage("[KAYTOS] Mix uploaded as CS:GO match #%d (%d rounds).", matchId, rounds.Length);
	delete players; delete rounds; delete stats;
}

// ---------------------------------------------------------------------------
// Prize matches (Cash / Scramble money matches from the site)
// ---------------------------------------------------------------------------

void PrizeFromNote(const char[] note) {
	g_QPrize = 0;
	g_QPrizeKind[0] = '\0';
	g_QReadyP.Clear();
	strcopy(g_QTeamName[1], sizeof(g_QTeamName[]), "Team A");
	strcopy(g_QTeamName[2], sizeof(g_QTeamName[]), "Team B");
	strcopy(g_QPrizeText, sizeof(g_QPrizeText), "the prize");
	int at = -1;
	if (strncmp(note, "Cash match #", 12) == 0) {
		at = 12;
		strcopy(g_QPrizeKind, sizeof(g_QPrizeKind), "cash");
	} else if (strncmp(note, "Scramble money match #", 22) == 0) {
		at = 22;
		strcopy(g_QPrizeKind, sizeof(g_QPrizeKind), "scramble");
	}
	if (at > 0) g_QPrize = StringToInt(note[at]);
}

void PrizeLoadInfo() {
	if (!g_DbReady || !g_QPrize || g_Db == null) return;
	char sql[400];
	// Teams are shared by both games (kt_teams); the prize match itself is a CS:GO one (cg_prize).
	Format(sql, sizeof(sql), "SELECT IFNULL(ta.name, ''), IFNULL(tb.name, ''), p.prize_cents, p.currency FROM cg_prize p LEFT JOIN kt_teams ta ON ta.id = p.team_a LEFT JOIN kt_teams tb ON tb.id = p.team_b WHERE p.id = %d", g_QPrize);
	g_Db.Query(Q_PrizeInfo, sql, g_QPrize);
}

public void Q_PrizeInfo(Database db, DBResultSet rs, const char[] error, int prize) {
	if (rs == null || prize != g_QPrize || !rs.FetchRow()) return;
	char a[32], b[32], cur[8];
	rs.FetchString(0, a, sizeof(a));
	rs.FetchString(1, b, sizeof(b));
	int cents = rs.FetchInt(2);
	rs.FetchString(3, cur, sizeof(cur));
	if (a[0]) strcopy(g_QTeamName[1], sizeof(g_QTeamName[]), a);
	if (b[0]) strcopy(g_QTeamName[2], sizeof(g_QTeamName[]), b);
	if (StrEqual(cur, "SEK")) Format(g_QPrizeText, sizeof(g_QPrizeText), "%d kr", cents / 100);
	else Format(g_QPrizeText, sizeof(g_QPrizeText), "%s%d", StrEqual(cur, "EUR") ? "EUR " : StrEqual(cur, "GBP") ? "GBP " : "$", cents / 100);
	ChatAll("\x04%s\x01 vs \x04%s\x01 - playing for \x0B%s\x01.", g_QTeamName[1], g_QTeamName[2], g_QPrizeText);
}

void PrizeHere(const char[] steam) {
	if (!g_DbReady || !g_QPrize) return;
	char e[70], sql[200];
	Esc(steam, e, sizeof(e));
	Format(sql, sizeof(sql), "UPDATE cg_prize_players SET here = 1 WHERE prize_id = %d AND steamid = '%s'", g_QPrize, e);
	Query(sql);
}

// Players of the match: how many there are, how many are on the server, how many are ready.
void PrizeCounts(int &total, int &here, int &ready) {
	total = here = ready = 0;
	StringMapSnapshot snap = g_QTeam.Snapshot();
	char steam[32];
	int v;
	for (int i = 0; i < snap.Length; i++) {
		snap.GetKey(i, steam, sizeof(steam));
		total++;
		if (FindBySteam(steam)) {
			here++;
			if (g_QReadyP.GetValue(steam, v)) ready++;
		}
	}
	delete snap;
}

void PrizeSaveReady() {
	if (!g_DbReady || !g_QId) return;
	int r[3], team;
	StringMapSnapshot snap = g_QReadyP.Snapshot();
	char steam[32];
	for (int i = 0; i < snap.Length; i++) {
		snap.GetKey(i, steam, sizeof(steam));
		if (g_QTeam.GetValue(steam, team) && team >= 1 && team <= 2 && FindBySteam(steam)) r[team]++;
	}
	delete snap;
	char sql[160];
	Format(sql, sizeof(sql), "UPDATE cg_qmatch SET ready_a = %d, ready_b = %d, updated = %d WHERE id = %d", r[1], r[2], GetTime(), g_QId);
	Query(sql);
}

void PrizeReady(int client, bool on) {
	if (QSide(client) == CS_TEAM_NONE) {
		Chat(client, "Only the players of this prize match can ready up.");
		return;
	}
	if (g_LJRound) {
		Chat(client, "The long jump round is on - jump!");
		return;
	}
	char steam[32];
	GetSteam(client, steam, sizeof(steam));
	int v;
	if (on == g_QReadyP.GetValue(steam, v)) return;
	if (on) g_QReadyP.SetValue(steam, 1);
	else {
		g_QReadyP.Remove(steam);
		delete g_hQStart;
	}
	PrizeSaveReady();
	int total, here, ready;
	PrizeCounts(total, here, ready);
	if (on && ready == total && total > 0) {
		ChatAll("All \x0B%d\x01 players are ready! The \x04long jump round\x01 starts in 3 seconds.", total);
		delete g_hQStart;
		g_hQStart = CreateTimer(3.0, Timer_LJRoundStart, _, TIMER_FLAG_NO_MAPCHANGE);
	} else if (on) {
		ChatAll("\x0B%N\x01 is ready (\x0B%d/%d\x01)%s", client, ready, total, here < total ? " - waiting for everyone to join." : ".");
	} else {
		ChatAll("\x0B%N\x01 is no longer ready (\x0B%d/%d\x01).", client, ready, total);
	}
}

// The long jump round: one try each, the team with the best LJ starts as T.
public Action Timer_LJRoundStart(Handle t) {
	g_hQStart = null;
	if (!g_QId || !g_QPrize || g_QStarted || g_LJRound) return Plugin_Stop;
	int total, here, ready;
	PrizeCounts(total, here, ready);
	if (ready < total) {
		ChatAll("Not everyone is ready any more (\x0B%d/%d\x01) - type \x0B/ready\x01 again.", ready, total);
		return Plugin_Stop;
	}
	g_LJRound = true;
	g_LJLeft = LJ_ROUND_TIME;
	g_LJRoundJumps.Clear();
	for (int i = 1; i <= MaxClients; i++) {
		g_LJAir[i] = false;
		if (IsRealPlayer(i) && QSide(i) != CS_TEAM_NONE) QPlace(i);
	}
	ChatAll("\x04LONG JUMP ROUND\x01 - \x0B%d seconds\x01. Your first clean long jump over \x0B%.0f\x01 counts, one try each!", LJ_ROUND_TIME, LJ_MIN);
	ChatAll("The team with the \x04longest LJ\x01 starts as \x0BT\x01. No damage during the round.");
	delete g_hLJTick;
	g_hLJTick = CreateTimer(1.0, Timer_LJTick, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	LJHud();
	return Plugin_Stop;
}

float LJTeamBest(int team) {
	float best = 0.0, f;
	int tm;
	StringMapSnapshot snap = g_LJRoundJumps.Snapshot();
	char steam[32];
	for (int i = 0; i < snap.Length; i++) {
		snap.GetKey(i, steam, sizeof(steam));
		g_LJRoundJumps.GetValue(steam, f);
		if (g_QTeam.GetValue(steam, tm) && tm == team && f > best) best = f;
	}
	delete snap;
	return best;
}

void LJHud() {
	PrintHintTextToAll("LONG JUMP ROUND - %d s\n%s  %.2f  |  %.2f  %s\nOne try each: first clean LJ over %.0f counts",
		g_LJLeft, g_QTeamName[1], LJTeamBest(1), LJTeamBest(2), g_QTeamName[2], LJ_MIN);
}

public Action Timer_LJTick(Handle t) {
	if (!g_LJRound) {
		g_hLJTick = null;
		return Plugin_Stop;
	}
	g_LJLeft--;
	// everyone on the server has jumped: no need to wait
	int here, done;
	float f;
	StringMapSnapshot snap = g_QTeam.Snapshot();
	char steam[32];
	for (int i = 0; i < snap.Length; i++) {
		snap.GetKey(i, steam, sizeof(steam));
		if (FindBySteam(steam)) {
			here++;
			if (g_LJRoundJumps.GetValue(steam, f)) done++;
		}
	}
	delete snap;
	LJHud();
	if (g_LJLeft <= 0 || (here > 0 && done >= here)) {
		g_hLJTick = null;
		LJRoundEnd();
		return Plugin_Stop;
	}
	return Plugin_Continue;
}

void LJRoundStop() {
	g_LJRound = false;
	delete g_hLJTick;
}

void LJRoundEnd() {
	g_LJRound = false;
	float a = LJTeamBest(1), b = LJTeamBest(2);
	int win = a > b ? 1 : b > a ? 2 : GetRandomInt(1, 2);
	if (a == 0.0 && b == 0.0) ChatAll("Nobody landed a clean long jump - a coin flip decides: \x0B%s\x01 starts as T.", g_QTeamName[win]);
	else if (a == b) ChatAll("A tie at \x04%.2f\x01 - a coin flip decides: \x0B%s\x01 starts as T.", a, g_QTeamName[win]);
	else ChatAll("\x0B%s\x01 had the longest jump (\x04%.2f\x01 vs %.2f) and starts as \x0BT\x01!", g_QTeamName[win], a > b ? a : b, a > b ? b : a);
	g_QTTeam = win;
	if (g_DbReady) {
		char sql[200], steam[32], e[70];
		Format(sql, sizeof(sql), "UPDATE cg_qmatch SET t_team = %d WHERE id = %d", win, g_QId); Query(sql);
		Format(sql, sizeof(sql), "UPDATE cg_prize SET t_team = %d WHERE id = %d", win, g_QPrize); Query(sql);
		StringMapSnapshot snap = g_LJRoundJumps.Snapshot();
		float f;
		for (int i = 0; i < snap.Length; i++) {
			snap.GetKey(i, steam, sizeof(steam));
			g_LJRoundJumps.GetValue(steam, f);
			Esc(steam, e, sizeof(e));
			Format(sql, sizeof(sql), "UPDATE cg_prize_players SET lj = %.2f WHERE prize_id = %d AND steamid = '%s'", f, g_QPrize, e);
			Query(sql);
		}
		delete snap;
	}
	for (int i = 1; i <= MaxClients; i++) if (IsRealPlayer(i) && QSide(i) != CS_TEAM_NONE) QPlace(i);
	ChatAll("The \x04%d minute\x01 mix starts in \x0B5 seconds\x01. Good luck!", RoundFloat(PRIZE_WINTIME));
	g_QReady[0] = g_QReady[1] = true;
	delete g_hQStart;
	g_hQStart = CreateTimer(5.0, Timer_QStart, _, TIMER_FLAG_NO_MAPCHANGE);
}

public void OnClientPutInServer(int client) {
	SDKHook(client, SDKHook_OnTakeDamage, OnTakeDamage);
	g_LJAir[client] = false;
	g_LJMsg[client] = true;
}

public Action OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype) {
	if (g_LJRound) {
		damage = 0.0;
		return Plugin_Changed;
	}
	return Plugin_Continue;
}

void PrizeStrike(const char[] steam, const char[] name) {
	if (!g_DbReady) return;
	char e[70], r[96], re[200], sql[800];
	int t = GetTime();
	Esc(steam, e, sizeof(e));
	Format(r, sizeof(r), "left CS:GO prize match #%d", g_QPrize);
	Esc(r, re, sizeof(re));
	// Prize match bans count for both games (kt_prize_strikes). until_at is set from the old strikes first.
	Format(sql, sizeof(sql),
		"INSERT INTO kt_prize_strikes (steamid, strikes, last_at, until_at, reason) VALUES ('%s', 1, %d, %d, '%s') ON DUPLICATE KEY UPDATE until_at = %d + LEAST(768, 24 * POW(2, IF(last_at < %d, 0, strikes))) * 3600, strikes = IF(last_at < %d, 1, strikes + 1), last_at = %d, reason = VALUES(reason)",
		e, t, t + 86400, re, t, t - 60 * 86400, t - 60 * 86400, t);
	Query(sql);
	Format(sql, sizeof(sql), "UPDATE cg_prize_players SET left_game = 1 WHERE prize_id = %d AND steamid = '%s'", g_QPrize, e);
	Query(sql);
	LogAction2("KAYTOS", "prize_leave", steam, name, r);
	ChatAll("\x0B%s\x01 did not come back and is \x04banned from prize matches\x01 (24 hours, doubling every time) and gets no share of the prize.", name);
}

void PrizeFinish(int win) {
	if (!g_DbReady || !g_QId) return;
	char note[64], e[140], sql[400];
	if (win) Format(note, sizeof(note), "%s won", g_QTeamName[win]);
	else strcopy(note, sizeof(note), "Draw");
	Esc(note, e, sizeof(e));
	// Winner and "done" in one statement, so the site never sees one without the other.
	Format(sql, sizeof(sql),
		"UPDATE cg_prize p JOIN cg_qmatch q ON q.id = p.qmatch_id SET p.winner = %d, q.state = 'done', q.note = '%s', q.updated = %d WHERE q.id = %d AND q.state IN ('server', 'playing')",
		win, e, GetTime(), g_QId);
	Query(sql);
	if (win) ChatAll("\x04%s\x01 wins \x0B%s\x01! Winners: send your PayPal on the match page at \x04kaytos.xyz\x01 to get your share.", g_QTeamName[win], g_QPrizeText);
	else ChatAll("The prize match ended in a draw.");
}

// Solid team colours in prize matches: blue CTs, red Ts.
public void Event_PlayerSpawn(Event e, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(e.GetInt("userid"));
	if (!IsRealPlayer(client)) return;
	RequestFrame(Frame_PrizeColour, GetClientUserId(client));
}

public void Frame_PrizeColour(int userid) {
	int client = GetClientOfUserId(userid);
	if (!IsRealPlayer(client) || !IsPlayerAlive(client)) return;
	if (!g_QPrize) {
		SetEntityRenderColor(client, 255, 255, 255, 255);
		return;
	}
	if (GetClientTeam(client) == CS_TEAM_CT) SetEntityRenderColor(client, 70, 130, 255, 255);
	else if (GetClientTeam(client) == CS_TEAM_T) SetEntityRenderColor(client, 255, 70, 70, 255);
}

// ---------------------------------------------------------------------------
// Long jumps: measured in warm-up and in the prize match LJ round
// ---------------------------------------------------------------------------

public void OnPlayerRunCmdPost(int client, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2]) {
	if (!IsRealPlayer(client) || !IsPlayerAlive(client)) {
		g_LJAir[client] = false;
		return;
	}
	float o[3], v[3];
	GetClientAbsOrigin(client, o);   // the feet in CS:GO
	GetEntPropVector(client, Prop_Data, "m_vecVelocity", v);
	bool ground = (GetEntityFlags(client) & FL_ONGROUND) != 0;
	float t = GetGameTime();
	bool active = g_LJRound || !MixRunning();
	MoveType mt = GetEntityMoveType(client);
	int water = GetEntProp(client, Prop_Data, "m_nWaterLevel");

	if (!active) {
		g_LJAir[client] = false;
	} else if (g_LJLastGround[client] && !ground) {
		// left the ground: a jump if going up, walking, not in water and normal gravity
		if (v[2] > 0.0 && mt == MOVETYPE_WALK && water == 0 && LJGravity(client) == 1.0) {
			g_LJAir[client] = true;
			g_LJOk[client] = (t - g_LJGroundAt[client]) >= 0.08;   // a bunny hop is not a long jump
			g_LJFrom[client] = g_LJLast[client];
			g_LJPre[client] = SquareRoot(g_LJLastVel[client][0] * g_LJLastVel[client][0] + g_LJLastVel[client][1] * g_LJLastVel[client][1]);
			g_LJAirAt[client] = t;
		}
	} else if (g_LJAir[client] && !ground) {
		float bv[3];
		GetEntPropVector(client, Prop_Data, "m_vecBaseVelocity", bv);
		if (mt != MOVETYPE_WALK || water > 0 || bv[0] != 0.0 || bv[1] != 0.0 || bv[2] != 0.0 || GetVectorDistance(o, g_LJLast[client]) > 40.0) {
			g_LJOk[client] = false;
		}
		if (t - g_LJAirAt[client] > 1.2) g_LJAir[client] = false;
	} else if (g_LJAir[client] && ground) {
		g_LJAir[client] = false;
		if (g_LJOk[client]) LJLanded(client, o, t);
	}
	if (ground && !g_LJLastGround[client]) g_LJGroundAt[client] = t;
	g_LJLast[client] = o;
	g_LJLastVel[client] = v;
	g_LJLastGround[client] = ground;
}

float LJGravity(int client) {
	float g = GetEntityGravity(client);
	return g == 0.0 ? 1.0 : g;
}

void LJLanded(int client, const float now[3], float t) {
	float z0 = g_LJFrom[client][2];
	if (FloatAbs(now[2] - z0) > 1.0) return;   // landed higher or lower: not a long jump
	float air = t - g_LJAirAt[client];
	if (air < 0.5 || air > 0.95) return;
	// where the feet crossed the take-off height, between the last air frame and now
	float p[3], v[3];
	p = g_LJLast[client];
	v = g_LJLastVel[client];
	float g = FindConVar("sv_gravity").FloatValue * LJGravity(client);
	float c = p[2] - z0;
	float disc = v[2] * v[2] + 2.0 * g * (c > 0.0 ? c : 0.0);
	float dt = (v[2] + SquareRoot(disc)) / g;
	if (dt < 0.0 || dt > 0.03) dt = 0.0;
	float dx = p[0] + v[0] * dt - g_LJFrom[client][0];
	float dy = p[1] + v[1] * dt - g_LJFrom[client][1];
	float dist = SquareRoot(dx * dx + dy * dy) + 32.0;
	if (dist < LJ_MIN || dist > LJ_MAX) return;
	LJCount(client, dist, g_LJPre[client]);
}

void LJCount(int client, float dist, float pre) {
	char steam[32];
	if (!GetSteam(client, steam, sizeof(steam))) return;
	int prize = 0;
	float f;
	if (g_LJRound && QSide(client) != CS_TEAM_NONE) {
		if (g_LJRoundJumps.GetValue(steam, f)) {
			Chat(client, "LJ \x04%.2f\x01 - but your round jump is already in.", dist);
			return;
		}
		g_LJRoundJumps.SetValue(steam, dist);
		prize = g_QPrize;
		int team;
		g_QTeam.GetValue(steam, team);
		ChatAll("\x0B%N\x01 (%s): \x04%.2f\x01 LJ  (pre %.0f)", client, g_QTeamName[team == 2 ? 2 : 1], dist, pre);
		LJHud();
	} else {
		if (g_LJMsg[client]) Chat(client, "LJ \x04%.2f\x01 units (pre %.0f). \x0B/lj\x01 turns these off.", dist, pre);
		if (dist >= 250.0) ChatAll("\x0B%N\x01 landed a \x04%.2f\x01 long jump!", client, dist);
	}
	if (!g_DbReady) return;
	char name[MAX_NAME_LENGTH], es[70], en[140], sql[700];
	int t = GetTime();
	GetClientName(client, name, sizeof(name));
	Esc(steam, es, sizeof(es));
	Esc(name, en, sizeof(en));
	Format(sql, sizeof(sql), "INSERT INTO cg_lj_jumps (steamid, name, dist, pre, prize_id, at) VALUES ('%s', '%s', %.2f, %.1f, %d, %d)", es, en, dist, pre, prize, t);
	Query(sql);
	Format(sql, sizeof(sql),
		"INSERT INTO cg_lj (steamid, name, best, best_pre, best_at, jumps) VALUES ('%s', '%s', %.2f, %.1f, %d, 1) ON DUPLICATE KEY UPDATE best_pre = IF(%.2f > best, %.1f, best_pre), best_at = IF(%.2f > best, %d, best_at), best = GREATEST(best, %.2f), jumps = jumps + 1, name = VALUES(name)",
		es, en, dist, pre, t, dist, pre, dist, t, dist);
	Query(sql);
}

public Action Cmd_LJToggle(int client, int args) {
	if (!client) return Plugin_Handled;
	g_LJMsg[client] = !g_LJMsg[client];
	Chat(client, "Long jump messages are now \x0B%s\x01.", g_LJMsg[client] ? "on" : "off");
	return Plugin_Handled;
}

public Action Cmd_LJMine(int client, int args) {
	if (!client || !g_DbReady || g_Db == null) return Plugin_Handled;
	char steam[32], e[70], sql[200];
	if (!GetSteam(client, steam, sizeof(steam))) return Plugin_Handled;
	Esc(steam, e, sizeof(e));
	Format(sql, sizeof(sql), "SELECT best, best_pre, jumps FROM cg_lj WHERE steamid = '%s'", e);
	g_Db.Query(Q_LJMine, sql, GetClientUserId(client));
	return Plugin_Handled;
}

public void Q_LJMine(Database db, DBResultSet rs, const char[] error, int userid) {
	int client = GetClientOfUserId(userid);
	if (!client || rs == null) return;
	if (!rs.FetchRow()) {
		Chat(client, "No long jumps yet - jump over %.0f units in warm-up.", LJ_MIN);
		return;
	}
	Chat(client, "Your best LJ: \x04%.2f\x01 (pre %.0f) - %d long jumps.", rs.FetchFloat(0), rs.FetchFloat(1), rs.FetchInt(2));
}

public Action Cmd_LJTop(int client, int args) {
	if (!client || !g_DbReady || g_Db == null) return Plugin_Handled;
	g_Db.Query(Q_LJTop, "SELECT name, best FROM cg_lj WHERE best > 0 ORDER BY best DESC LIMIT 5", GetClientUserId(client));
	return Plugin_Handled;
}

public void Q_LJTop(Database db, DBResultSet rs, const char[] error, int userid) {
	int client = GetClientOfUserId(userid);
	if (!client || rs == null) return;
	char line[256], name[32];
	int n = 1;
	strcopy(line, sizeof(line), "Top LJ:");
	while (rs.FetchRow() && n <= 5) {
		rs.FetchString(0, name, sizeof(name));
		Format(line, sizeof(line), "%s \x0B%d.\x01 %s \x04%.1f\x01", line, n++, name, rs.FetchFloat(1));
	}
	Chat(client, "%s", n == 1 ? "No long jumps yet." : line);
}

// ---------------------------------------------------------------------------
// Live events (the kill feed on the site's Live page)
// ---------------------------------------------------------------------------

void LiveEvent(const char[] kind, int actor, int target, const char[] detail) {
	if (!g_DbReady) return;
	char s[2][32], n[2][MAX_NAME_LENGTH], es[2][70], en[2][140], ed[140], ek[40];
	int team[2], ids[2], side;
	ids[0] = actor;
	ids[1] = target;
	for (int i = 0; i < 2; i++) {
		if (IsRealPlayer(ids[i])) {
			GetSteam(ids[i], s[i], sizeof(s[]));
			GetClientName(ids[i], n[i], sizeof(n[]));
			team[i] = LiveTeam(ids[i], side);
		}
		Esc(s[i], es[i], sizeof(es[]));
		Esc(n[i], en[i], sizeof(en[]));
	}
	Esc(detail, ed, sizeof(ed));
	Esc(kind, ek, sizeof(ek));
	char sql[900];
	Format(sql, sizeof(sql),
		"INSERT INTO cg_live_events (at, round_no, elapsed, kind, actor, actor_name, actor_team, target, target_name, target_team, detail) VALUES (%d, %d, %.1f, '%s', '%s', '%s', %d, '%s', '%s', %d, '%s')",
		GetTime(), g_MixRound > 1 ? g_MixRound : 1, KMix_GetRoundTime(), ek, es[0], en[0], team[0], es[1], en[1], team[1], ed);
	Query(sql);
}

// ---------------------------------------------------------------------------
// Commands from the admin page (kick, slay, ban, unban, map, reload)
// ---------------------------------------------------------------------------

public Action Timer_Commands(Handle t) {
	if (!g_DbReady || g_CmdPolling || g_Db == null) return Plugin_Continue;
	g_CmdPolling = true;
	g_Db.Query(Q_Commands, "SELECT id, action, steamid, arg, admin, created FROM cg_commands WHERE status = 'pending' ORDER BY id LIMIT 10");
	return Plugin_Continue;
}

public void Q_Commands(Database db, DBResultSet rs, const char[] error, any data) {
	g_CmdPolling = false;
	if (rs == null) {
		LogError("[KAYTOS] Could not read the admin page commands: %s", error);
		return;
	}
	char action[20], steam[32], arg[130], admin[70], result[128], status[12], e1[40], e2[300], sql[600];
	int t = GetTime();
	bool reload;
	while (rs.FetchRow()) {
		int id = rs.FetchInt(0);
		rs.FetchString(1, action, sizeof(action));
		rs.FetchString(2, steam, sizeof(steam));
		rs.FetchString(3, arg, sizeof(arg));
		rs.FetchString(4, admin, sizeof(admin));
		int created = rs.FetchInt(5);
		if (StrEqual(action, "reload") || StrEqual(action, "ban") || StrEqual(action, "unban")) reload = true;
		if (!StrEqual(action, "reload") && created < t - COMMAND_MAX_AGE) {
			strcopy(status, sizeof(status), "expired");
			strcopy(result, sizeof(result), "Too old - the server was not reachable in time");
		} else {
			RunCommand(action, steam, arg, admin, status, sizeof(status), result, sizeof(result));
		}
		Esc(status, e1, sizeof(e1));
		Esc(result, e2, sizeof(e2));
		Format(sql, sizeof(sql), "UPDATE cg_commands SET status = '%s', result = '%s', done_at = %d WHERE id = %d", e1, e2, t, id);
		Query(sql);
	}
	if (reload) RefreshLists();
}

void RunCommand(const char[] action, const char[] steam, const char[] arg, const char[] admin, char[] status, int slen, char[] result, int rlen) {
	strcopy(status, slen, "done");
	int client = FindBySteam(steam);
	if (StrEqual(action, "kick")) {
		if (!client) { strcopy(status, slen, "failed"); strcopy(result, rlen, "Player is not on the server"); return; }
		ChatAll("\x0B%N\x01 was kicked by \x0B%s\x01.", client, admin);
		KickClient(client, "%s", arg[0] ? arg : "Kicked by an admin");
		strcopy(result, rlen, "Kicked");
	} else if (StrEqual(action, "slay")) {
		if (!client || !IsPlayerAlive(client)) {
			strcopy(status, slen, "failed");
			strcopy(result, rlen, client ? "Player is not alive" : "Player is not on the server");
			return;
		}
		ForcePlayerSuicide(client);
		ChatAll("\x0B%N\x01 was slain by \x0B%s\x01.", client, admin);
		strcopy(result, rlen, "Slain");
	} else if (StrEqual(action, "ban")) {
		if (client) {
			ChatAll("\x0B%N\x01 was banned by \x0B%s\x01.", client, admin);
			KickClient(client, "You are banned from this server%s%s", arg[0] ? ": " : "", arg);
			strcopy(result, rlen, "Banned and kicked");
		} else {
			strcopy(result, rlen, "Banned (player was not on the server)");
		}
		g_BanExp.SetValue(steam, 0);   // the ban list reloads right after this
	} else if (StrEqual(action, "unban")) {
		g_BanExp.Remove(steam);
		strcopy(result, rlen, "Unbanned");
	} else if (StrEqual(action, "map")) {
		if (!IsMapValid(arg)) { strcopy(status, slen, "failed"); strcopy(result, rlen, "Map file not found on the server"); return; }
		strcopy(g_NextMap, sizeof(g_NextMap), arg);
		ChatAll("Changing map to \x0B%s\x01 in 3 seconds (\x0B%s\x01).", arg, admin);
		delete g_hMapChange;
		g_hMapChange = CreateTimer(3.0, Timer_ChangeMap, _, TIMER_FLAG_NO_MAPCHANGE);
		strcopy(result, rlen, "Changing map");
	} else if (StrEqual(action, "reload")) {
		strcopy(result, rlen, "Lists reloaded");
	} else {
		strcopy(status, slen, "failed");
		strcopy(result, rlen, "Unknown action");
	}
}

// In-game admin commands -> the site's history; in-game bans also go into the ban list.
public Action Cmd_AdminHook(int client, const char[] command, int argc) {
	if (!g_DbReady || argc < 1) return Plugin_Continue;
	if (client && !CheckCommandAccess(client, command, ADMFLAG_GENERIC)) return Plugin_Continue;
	char target[64], arg2[64], admin[MAX_NAME_LENGTH], details[200];
	GetCmdArg(1, target, sizeof(target));
	GetCmdArg(2, arg2, sizeof(arg2));
	if (client) GetClientName(client, admin, sizeof(admin));
	else strcopy(admin, sizeof(admin), "Server console");
	if (StrEqual(command, "sm_map")) {
		LogAction2(admin, "map", "", "", target);
		return Plugin_Continue;
	}
	int t = FindTarget(client, target, true, false);
	if (t <= 0) return Plugin_Continue;
	char tsteam[32], tname[MAX_NAME_LENGTH];
	GetSteam(t, tsteam, sizeof(tsteam));
	GetClientName(t, tname, sizeof(tname));
	if (StrEqual(command, "sm_kick")) {
		ArgsFrom(2, details, sizeof(details));
		LogAction2(admin, "kick", tsteam, tname, details);
	} else if (StrEqual(command, "sm_ban")) {
		int minutes = StringToInt(arg2);
		char reason[128];
		ArgsFrom(3, reason, sizeof(reason));
		if (minutes) Format(details, sizeof(details), "%d min: %s", minutes, reason[0] ? reason : "No reason");
		else Format(details, sizeof(details), "Permanent: %s", reason[0] ? reason : "No reason");
		MirrorBan(tsteam, tname, reason, admin, minutes);
		LogAction2(admin, "ban", tsteam, tname, details);
	} else if (StrEqual(command, "sm_slay")) {
		LogAction2(admin, "slay", tsteam, tname, "");
	} else if (StrEqual(command, "sm_slap")) {
		if (arg2[0]) Format(details, sizeof(details), "%s damage", arg2);
		LogAction2(admin, "slap", tsteam, tname, details);
	}
	return Plugin_Continue;
}

void ArgsFrom(int first, char[] out, int len) {
	out[0] = '\0';
	char a[128];
	for (int i = first; i <= GetCmdArgs(); i++) {
		GetCmdArg(i, a, sizeof(a));
		if (out[0]) StrCat(out, len, " ");
		StrCat(out, len, a);
	}
}

void MirrorBan(const char[] steam, const char[] name, const char[] reason, const char[] admin, int minutes) {
	char e[4][160], sql[800];
	Esc(steam, e[0], sizeof(e[]));
	Esc(name, e[1], sizeof(e[]));
	Esc(reason, e[2], sizeof(e[]));
	Esc(admin, e[3], sizeof(e[]));
	int t = GetTime();
	Format(sql, sizeof(sql), "INSERT INTO cg_bans (steamid, name, reason, admin, created, expires, active) VALUES ('%s', '%s', '%s', '%s', %d, %d, 1)",
		e[0], e[1], e[2], e[3], t, minutes > 0 ? t + minutes * 60 : 0);
	Query(sql);
	CreateTimer(2.0, Timer_Lists);
}

// History is shared by both servers (kt_actions); CS:GO actions say so in the details.
void LogAction2(const char[] admin, const char[] action, const char[] tid, const char[] tname, const char[] details) {
	char e[5][420], d[220], sql[2400];
	Format(d, sizeof(d), "CS:GO%s%s", details[0] ? ": " : "", details);
	Esc(admin, e[0], 140);
	Esc(action, e[1], 60);
	Esc(tid, e[2], 80);
	Esc(tname, e[3], 140);
	Esc(d, e[4], sizeof(e[]));
	Format(sql, sizeof(sql), "INSERT INTO kt_actions (at, source, admin, action, target_id, target_name, details) VALUES (%d, 'game', '%s', '%s', '%s', '%s', '%s')",
		GetTime(), e[0], e[1], e[2], e[3], e[4]);
	Query(sql);
}

// The sky arena knife battle is over (the mix plugin already moved the winners to T):
// remember which queue team won, tell the site, and start the mix.
void Arena_KnifeDecided() {
	if (!g_QId || !g_QKnife || g_QStarted) return;
	int win = 0;
	for (int i = 1; i <= MaxClients && !win; i++) {
		if (IsRealPlayer(i) && GetClientTeam(i) == CS_TEAM_T) win = QTeamOf(i);
	}
	if (!win) win = g_QTTeam;
	g_QTTeam = win;
	g_QKnife = false;
	if (g_DbReady) {
		char sql[160];
		Format(sql, sizeof(sql), "UPDATE cg_qmatch SET t_team = %d, updated = %d WHERE id = %d", win, GetTime(), g_QId);
		Query(sql);
	}
	ChatAll("\x0BTeam %s\x01 won the knife battle and starts as \x0BT\x01! The \x04%d minute\x01 mix starts in \x0B5\x01 seconds.", win == 1 ? "A" : "B", RoundFloat(QMIX_WINTIME));
	delete g_hQStart;
	g_hQStart = CreateTimer(5.0, Timer_QStart, _, TIMER_FLAG_NO_MAPCHANGE);
}
