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
#include <kaytos_mix>
#include <kaytos_cg_schema>

#pragma semicolon 1
#pragma newdecls required

#define VERSION "1.0.0"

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
	g_cvWhitelist = CreateConVar("kt_whitelist", "0", "1: only whitelisted players and admins may join", _, true, 0.0, true, 1.0);
	g_cvDbConfig = CreateConVar("kt_db_config", "kaytos", "Entry in databases.cfg to use");
	AutoExecConfig(true, "kaytos_core");

	g_White = new StringMap();
	g_Admins = new StringMap();
	g_BanExp = new StringMap();
	g_BanReason = new StringMap();
	g_QTeam = new StringMap();
	g_QSpec = new StringMap();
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
	if (g_DbReady) SyncMaps();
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
		if (g_QTeam.GetValue(steam, team)) return;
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
		now, e1, e2, players, MaxClients, mix ? 1 : 0, mix ? (g_MixRound > 0 ? g_MixRound : 1) : 0, rounds, view_as<int>(rules),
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
	g_Db.Query(Q_QMatch, "SELECT id, state, map, t_team, cap_a, cap_b FROM cg_qmatch WHERE state IN ('server', 'playing') ORDER BY id DESC LIMIT 1");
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
	rs.FetchString(4, g_QCap[0], sizeof(g_QCap[]));
	rs.FetchString(5, g_QCap[1], sizeof(g_QCap[]));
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
	ChatAll("Queue mix \x0B#%d\x01 on \x0B%s\x01. Captains: type \x0B/ready\x01 when everyone is here.", g_QId, map);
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
		return Plugin_Continue;   // a running mix puts him back on his team itself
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
	if (StrEqual(text, "/ready", false) || StrEqual(text, ".ready", false)) QReady(client);
	else if (StrEqual(text, "/unready", false) || StrEqual(text, ".unready", false)) QUnready(client);
	else if (StrEqual(text, "/qmix", false) || StrEqual(text, ".qmix", false)) QInfo(client);
	return Plugin_Continue;
}

public Action Cmd_Ready(int client, int args) { if (client) QReady(client); return Plugin_Handled; }
public Action Cmd_Unready(int client, int args) { if (client) QUnready(client); return Plugin_Handled; }
public Action Cmd_QInfo(int client, int args) { if (client) QInfo(client); return Plugin_Handled; }

void QReady(int client) {
	if (!g_QId || !g_QLoaded) return;
	if (g_QStarted) { Chat(client, "The mix is already running."); return; }
	int c = QCaptain(client);
	if (c < 0) { Chat(client, "Only the two captains can type /ready."); return; }
	if (g_QReady[c]) return;
	g_QReady[c] = true;
	QSaveReady();
	int missing = QMissing();
	if (g_QReady[0] && g_QReady[1]) {
		if (missing) ChatAll("Both captains are ready - the mix starts in \x0B3\x01 seconds! (\x0B%d\x01 picked player%s not here)", missing, missing == 1 ? " is" : "s are");
		else ChatAll("Both captains are ready - the mix starts in \x0B3\x01 seconds!");
		delete g_hQStart;
		g_hQStart = CreateTimer(3.0, Timer_QStart, _, TIMER_FLAG_NO_MAPCHANGE);
	} else {
		if (missing) ChatAll("Captain \x0B%N\x01 is ready. Waiting for the other captain. \x0B%d\x01 player%s still missing.", client, missing, missing == 1 ? "" : "s");
		else ChatAll("Captain \x0B%N\x01 is ready. Waiting for the other captain.", client);
	}
}

void QUnready(int client) {
	if (!g_QId || g_QStarted) return;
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
	if (!starter) {
		ChatAll("No captain is on the server - the mix cannot start.");
		g_QReady[0] = g_QReady[1] = false;
		QSaveReady();
		return Plugin_Stop;
	}
	// Queue mixes are always a timer mix: survive QMIX_WINTIME minutes as T in total to win.
	KMix_SetTimerRules(QMIX_WINTIME);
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
	CreateDataTimer(LEAVE_GRACE, Timer_QLeaveExpire, dp, TIMER_FLAG_NO_MAPCHANGE);
	dp.WriteString(steam);
	ChatAll("\x0B%s\x01 left the mix. They have \x042 minutes\x01 to come back, or they get banned.", name);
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
	QLeaveBan(steam, name);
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
	if (!MixRunning() || g_Phase != PH_RUNNING) return;
	int client = GetClientOfUserId(e.GetInt("userid"));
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
	if (g_QId && g_QStarted) {
		QSetState("done", a > b ? "Team A won" : b > a ? "Team B won" : "Draw");
		QClear("The queue mix is over - thanks for playing! The server is open again.");
	}
}

public void KMix_OnMatchCanceled() {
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
	if (!g_DbReady || !MixRunning()) return Plugin_Continue;
	int now = GetTime();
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
