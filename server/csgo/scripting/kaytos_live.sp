// KAYTOS Live (CS:GO) - 3D live gameplay and round replays for kaytos.xyz.
// A port of KaytosLive (CS 1.6). It writes the same data, so the site's 3D viewer works unchanged:
//  - Live: every player's position about 30 times a second, written as rows (cg_mixlive_feed)
//    every half second with the last 2 seconds in them, plus the latest kills, knife swings,
//    hits, flashes and grenade flights.
//  - Replays: every mix round recorded for all players (20 positions a second) and saved when
//    the round ends (cg_rec_mixes, cg_rec_rounds, cg_rec_frames). The last 15 mixes are kept.
//
// Uses the "kaytos" entry in databases.cfg (like kaytos_core). Needs kaytos_mix.

#include <sourcemod>
#include <sdktools>
#include <cstrike>
#include <kaytos_mix>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS Live (CS:GO)",
	author = "KAYTOS",
	description = "3D live view and round replays for kaytos.xyz",
	version = "1.0.1",
	url = "https://kaytos.xyz"
};

#define FEED_EVERY    0.5
#define FEED_RATE     0.032
#define FEED_MAX      80
#define FEED_WINDOW   2.0
#define EV_MAX        96
#define EV_KEEP       15.0
#define EV_KEEP_SWING 4.0
#define GN_MAX        16
#define GN_SAMPLES    160
#define GN_RATE       0.03
#define REC_RATE      0.048
#define REC_CELLS     7
#define CHUNK_CHARS   60000
#define FEED_ROW      15000
#define FEED_ROWS     8
#define KEEP_MIXES    15
#define ST_DUCK       1
#define ST_GROUND     2
#define ST_WSHIFT     4

#define PH_NONE    0
#define PH_FREEZE  1
#define PH_RUNNING 2
#define PH_OVER    3

#define EVK_KILL    1
#define EVK_FALL    2
#define EVK_DIED    3
#define EVK_SWING   4
#define EVK_STAB    5
#define EVK_HIT     6
#define EVK_FLASHED 7
#define EVK_THROW   8
#define EVK_POP     9

#define NK_FLASH    1
#define NK_SMOKE    2
#define NK_HE       3
#define SMOKE_KEEP  24.0

#define RS_MAX 40

Database g_Db;
char g_Map[64];

// live feed
float g_lvS[MAXPLAYERS + 1][FEED_MAX][REC_CELLS];
int g_lvN[MAXPLAYERS + 1], g_lvHead[MAXPLAYERS + 1];
float g_lvLast[MAXPLAYERS + 1];
float g_evAt[EV_MAX];
int g_evKind[EV_MAX], g_evActor[EV_MAX], g_evTarget[EV_MAX], g_evV1[EV_MAX], g_evV2[EV_MAX], g_evHead, g_evCount;
int g_gnKind[GN_MAX], g_gnEnt[GN_MAX], g_gnNo[GN_MAX], g_gnThrower[GN_MAX], g_gnRs[GN_MAX], g_gnN[GN_MAX];
float g_gnS[GN_MAX][GN_SAMPLES][4], g_gnPop[GN_MAX], g_gnThrown[GN_MAX];
int g_gnCounter;
float g_gnLast;
bool g_feedEmpty;
float g_feedBeat;
char g_Head[160];
int g_Row;
float g_FallAt[MAXPLAYERS + 1];

// mix and round
int g_Phase, g_Round, g_MixKey;
float g_RoundStart, g_FreezeEnd;

// round recording ("rec slots" keep the recording of a player who leaves mid-round)
ArrayList g_rsFrames[RS_MAX];
char g_rsSteam[RS_MAX][35], g_rsName[RS_MAX][MAX_NAME_LENGTH];
int g_rsSide[RS_MAX], g_rsTeam[RS_MAX], g_rsKills[RS_MAX], g_rsDeaths[RS_MAX], g_rsDeathMs[RS_MAX];
bool g_rsUsed[RS_MAX];
int g_slotRs[MAXPLAYERS + 1] = { -1, ... };
float g_recLast[MAXPLAYERS + 1];
ArrayList g_rEvents;     // [ms, kind, actor rs, target rs, v1, v2]
ArrayList g_rNades;      // [number, thrower rs, frames handle, kind]

public void OnPluginStart() {
	g_rEvents = new ArrayList(6);
	g_rNades = new ArrayList(4);
	HookEvent("player_death", Event_Death);
	HookEvent("player_hurt", Event_Hurt);
	HookEvent("player_falldamage", Event_FallDamage);
	HookEvent("player_blind", Event_Blind);
	HookEvent("weapon_fire", Event_WeaponFire);
	HookEvent("flashbang_detonate", Event_NadePop);
	HookEvent("smokegrenade_detonate", Event_NadePop);
	HookEvent("hegrenade_detonate", Event_NadePop);
	CreateTimer(FEED_EVERY, Timer_Feed, _, TIMER_REPEAT);
	if (SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
	else LogError("[KaytosLive] No \"kaytos\" entry in databases.cfg - live view and replays are off.");
}

public void OnMapStart() {
	char map[PLATFORM_MAX_PATH];
	GetCurrentMap(map, sizeof(map));
	GetMapDisplayName(map, g_Map, sizeof(g_Map));
	for (int i = 0; g_Map[i]; i++) g_Map[i] = CharToLower(g_Map[i]);
	for (int g = 0; g < GN_MAX; g++) g_gnNo[g] = 0;
	g_evCount = 0;
	g_Phase = PH_NONE;
}

public void OnDb(Database db, const char[] error, any data) {
	if (db == null) {
		LogError("[KaytosLive] Could not connect to the database: %s", error);
		CreateTimer(60.0, Timer_Reconnect);
		return;
	}
	g_Db = db;
	g_Db.SetCharset("utf8mb4");
	Query("CREATE TABLE IF NOT EXISTS cg_mixlive_feed (id TINYINT NOT NULL PRIMARY KEY, updated INT UNSIGNED NOT NULL DEFAULT 0, map VARCHAR(64) NOT NULL DEFAULT '', data MEDIUMTEXT NOT NULL) DEFAULT CHARSET=utf8mb4");
	Query("CREATE TABLE IF NOT EXISTS cg_rec_mixes (mix_key INT UNSIGNED NOT NULL PRIMARY KEY, map VARCHAR(64) NOT NULL DEFAULT '', started INT UNSIGNED NOT NULL DEFAULT 0, ended INT UNSIGNED NOT NULL DEFAULT 0, result VARCHAR(32) NOT NULL DEFAULT '', score_a FLOAT NOT NULL DEFAULT 0, score_b FLOAT NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
	Query("CREATE TABLE IF NOT EXISTS cg_rec_rounds (mix_key INT UNSIGNED NOT NULL, round_no SMALLINT UNSIGNED NOT NULL, started INT UNSIGNED NOT NULL DEFAULT 0, freeze_ms INT UNSIGNED NOT NULL DEFAULT 0, length_ms INT UNSIGNED NOT NULL DEFAULT 0, tt_team TINYINT NOT NULL DEFAULT 0, result VARCHAR(64) NOT NULL DEFAULT '', players TEXT NOT NULL, events TEXT NOT NULL, PRIMARY KEY (mix_key, round_no)) DEFAULT CHARSET=utf8mb4");
	Query("CREATE TABLE IF NOT EXISTS cg_rec_frames (mix_key INT UNSIGNED NOT NULL, round_no SMALLINT UNSIGNED NOT NULL, steamid VARCHAR(35) NOT NULL, chunk SMALLINT UNSIGNED NOT NULL, data MEDIUMTEXT NOT NULL, PRIMARY KEY (mix_key, round_no, steamid, chunk)) DEFAULT CHARSET=ascii");
}

public Action Timer_Reconnect(Handle t) {
	if (g_Db == null && SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
	return Plugin_Stop;
}

void Query(const char[] sql) {
	if (g_Db != null) g_Db.Query(Q_Ignore, sql, _, DBPrio_Low);
}

public void Q_Ignore(Database db, DBResultSet rs, const char[] error, any data) {
	if (error[0]) LogError("[KaytosLive] SQL: %s", error);
}

// ---------------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------------

bool IsReal(int client) {
	return client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client) && !IsClientSourceTV(client);
}

// Live view: bots show too, but never in a mix.
bool IsShown(int client) {
	return IsReal(client) || (client > 0 && client <= MaxClients && IsClientInGame(client) && !IsClientSourceTV(client) && !MixRunning());
}

bool MixRunning() {
	return KMix_GetMode() == KMODE_MIX && KMix_GetStatus() == KSTATUS_STARTED;
}

// The site keeps SteamIDs as STEAM_0:Y:Z; CS:GO reports STEAM_1:Y:Z.
bool GetSteam(int client, char[] out, int len) {
	if (!GetClientAuthId(client, AuthId_Steam2, out, len)) return false;
	if (strncmp(out, "STEAM_1:", 8) == 0) out[6] = '0';
	return true;
}

// side: 1 = T, 2 = CT. Returns the mix team (1 = A, 2 = B).
int TeamOf(int client, int &side) {
	side = 0;
	int t = GetClientTeam(client);
	int tt = KMix_GetTeamTT();
	if (!tt) tt = KTEAM_A;
	if (t == CS_TEAM_T) { side = 1; return tt == KTEAM_A ? 1 : 2; }
	if (t == CS_TEAM_CT) { side = 2; return tt == KTEAM_A ? 2 : 1; }
	return 0;
}

// Names go between | ; , in the feed: swap those out, then escape for SQL.
void FeedText(const char[] src, char[] dest, int len) {
	char clean[72];
	strcopy(clean, sizeof(clean), src);
	for (int i = 0; clean[i]; i++) {
		if (clean[i] == '|' || clean[i] == ';' || clean[i] == ',' || clean[i] < 32) clean[i] = ' ';
	}
	if (g_Db != null) g_Db.Escape(clean, dest, len);
	else strcopy(dest, len, clean);
}

int UserIdOf(int client) {
	return (client > 0 && client <= MaxClients && IsClientInGame(client)) ? GetClientUserId(client) : 0;
}

int WeaponCode(int client) {
	int w = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (w <= MaxClients || !IsValidEntity(w)) return 4;
	char cls[32];
	GetEntityClassname(w, cls, sizeof(cls));
	if (StrContains(cls, "knife") != -1 || StrContains(cls, "bayonet") != -1) return 0;
	if (StrEqual(cls, "weapon_flashbang")) return 1;
	if (StrEqual(cls, "weapon_smokegrenade")) return 2;
	if (StrEqual(cls, "weapon_hegrenade")) return 3;
	return 4;
}

// ---------------------------------------------------------------------------
// positions every frame (live and recording), grenade flights
// ---------------------------------------------------------------------------

public void OnGameFrame() {
	float now = GetGameTime();
	for (int id = 1; id <= MaxClients; id++) {
		if (!IsShown(id) || !IsPlayerAlive(id)) continue;
		bool live = now - g_lvLast[id] >= FEED_RATE - 0.004;
		bool rec = g_Phase != PH_NONE && g_slotRs[id] >= 0 && now - g_recLast[id] >= REC_RATE - 0.004;
		if (!live && !rec) continue;
		float o[3], a[3];
		GetClientAbsOrigin(id, o);
		GetClientEyeAngles(id, a);
		int flags = GetEntityFlags(id);
		o[2] += (flags & FL_DUCKING) ? 18.0 : 36.0;      // the site draws from the middle of the body, like CS 1.6
		float st = float(((flags & FL_DUCKING) ? ST_DUCK : 0) | ((flags & FL_ONGROUND) ? ST_GROUND : 0) | (WeaponCode(id) * ST_WSHIFT));
		if (live) {
			g_lvLast[id] = now;
			int n = g_lvHead[id];
			g_lvS[id][n][0] = now;
			g_lvS[id][n][1] = o[0]; g_lvS[id][n][2] = o[1]; g_lvS[id][n][3] = o[2];
			g_lvS[id][n][4] = a[0]; g_lvS[id][n][5] = a[1]; g_lvS[id][n][6] = st;
			g_lvHead[id] = (n + 1) % FEED_MAX;
			if (g_lvN[id] < FEED_MAX) g_lvN[id]++;
		}
		if (rec) {
			g_recLast[id] = now;
			int rs = g_slotRs[id];
			if (rs >= 0 && g_rsFrames[rs] != null) {
				float fr[REC_CELLS];
				fr[0] = (now - g_RoundStart) * 1000.0;
				fr[1] = o[0]; fr[2] = o[1]; fr[3] = o[2];
				fr[4] = a[0]; fr[5] = a[1]; fr[6] = st;
				g_rsFrames[rs].PushArray(fr);
			}
		}
	}

	if (now - g_gnLast < GN_RATE) return;
	g_gnLast = now;
	float o[3];
	for (int g = 0; g < GN_MAX; g++) {
		if (!g_gnNo[g] || g_gnPop[g] > 0.0) continue;
		int ent = EntRefToEntIndex(g_gnEnt[g]);
		if (ent == INVALID_ENT_REFERENCE) {
			g_gnPop[g] = now;
			g_gnEnt[g] = 0;
			NadeStore(g);
			continue;
		}
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", o);
		NadeSample(g, o);
	}
	for (int g = 0; g < GN_MAX; g++) {
		if (g_gnNo[g] && g_gnPop[g] > 0.0 && now - g_gnPop[g] > (g_gnKind[g] == NK_SMOKE ? SMOKE_KEEP + 2.0 : 8.0)) g_gnNo[g] = 0;
	}
}

public void OnClientPutInServer(int client) {
	g_lvN[client] = 0; g_lvHead[client] = 0; g_lvLast[client] = 0.0;
	g_slotRs[client] = -1;
}

public void OnClientDisconnect(int client) {
	g_lvN[client] = 0; g_lvHead[client] = 0; g_lvLast[client] = 0.0;
	g_slotRs[client] = -1;   // the recording stays in its rec slot until the round is saved
}

// ---------------------------------------------------------------------------
// live feed: rows every half second (header line, P players, E events, G grenades)
// ---------------------------------------------------------------------------

char g_Feed[FEED_ROW + 1200];

public Action Timer_Feed(Handle t) {
	if (g_Db == null) return Plugin_Continue;
	float now = GetGameTime();
	bool mix = MixRunning();
	float a = mix ? KMix_GetScore(KTEAM_A) : 0.0, b = mix ? KMix_GetScore(KTEAM_B) : 0.0;
	Format(g_Head, sizeof(g_Head), "v2|%d|%d|%d|%d|%d|%d|%.1f|%.1f",
		RoundToFloor(now * 1000.0), mix ? (g_Round > 1 ? g_Round : 1) : 0, g_Phase,
		RoundToFloor(g_RoundStart * 1000.0), RoundToFloor(g_FreezeEnd * 1000.0), mix ? 1 : 0, a, b);
	int sys = GetTime();
	g_Row = 1;
	int len = RowStart(sys);
	int count;
	char name[MAX_NAME_LENGTH], ename[160], steam[35];
	static char piece[6000];
	for (int id = 1; id <= MaxClients && g_Row <= FEED_ROWS; id++) {
		if (!IsShown(id)) continue;
		int side;
		int team = TeamOf(id, side);
		if (!side) continue;
		GetClientName(id, name, sizeof(name));
		FeedText(name, ename, sizeof(ename));
		if (IsFakeClient(id)) steam[0] = 0;
		else GetSteam(id, steam, sizeof(steam));
		bool alive = IsPlayerAlive(id);
		int pl = Format(piece, sizeof(piece), "\nP|%d|%s|%s|%d|%d|%d|", GetClientUserId(id), steam, ename, side, team, alive ? 1 : 0);
		if (alive && now - g_lvLast[id] < 1.0) {
			for (int j = 0; j < g_lvN[id] && pl < sizeof(piece) - 80; j++) {
				int k = (g_lvHead[id] - g_lvN[id] + j + FEED_MAX) % FEED_MAX;
				if (now - g_lvS[id][k][0] > FEED_WINDOW) continue;
				pl += Format(piece[pl], sizeof(piece) - pl, "%d,%d,%d,%d,%d,%d,%d;",
					RoundFloat(g_lvS[id][k][0] * 1000.0), RoundFloat(g_lvS[id][k][1] * 10.0), RoundFloat(g_lvS[id][k][2] * 10.0),
					RoundFloat(g_lvS[id][k][3] * 10.0), RoundFloat(g_lvS[id][k][4] * 10.0), RoundFloat(g_lvS[id][k][5] * 10.0),
					RoundFloat(g_lvS[id][k][6]));
			}
		}
		len = RowAdd(len, piece, pl, sys);
		count++;
	}
	for (int j = 0; j < g_evCount && g_Row <= FEED_ROWS; j++) {
		int k = (g_evHead - g_evCount + j + EV_MAX) % EV_MAX;
		float keep = (g_evKind[k] == EVK_SWING || g_evKind[k] == EVK_STAB) ? EV_KEEP_SWING : EV_KEEP;
		if (now - g_evAt[k] > keep) continue;
		int pl = Format(piece, sizeof(piece), "\nE|%d|%d|%d|%d|%d|%d", RoundFloat(g_evAt[k] * 1000.0), g_evKind[k], g_evActor[k], g_evTarget[k], g_evV1[k], g_evV2[k]);
		len = RowAdd(len, piece, pl, sys);
	}
	for (int g = 0; g < GN_MAX && g_Row <= FEED_ROWS; g++) {
		if (!g_gnNo[g] || !g_gnN[g]) continue;
		bool smoke = g_gnKind[g] == NK_SMOKE;
		if (g_gnPop[g] > 0.0 && now - g_gnPop[g] > (smoke ? SMOKE_KEEP : FEED_WINDOW + 1.0)) continue;
		int pl = Format(piece, sizeof(piece), "\nG|%d|%d|%d|%d|", g_gnNo[g], g_gnThrower[g], g_gnPop[g] > 0.0 ? RoundFloat(g_gnPop[g] * 1000.0) : 0, g_gnKind[g]);
		for (int i = 0; i < g_gnN[g] && pl < sizeof(piece) - 60; i++) {
			if (now - g_gnS[g][i][0] > FEED_WINDOW + 0.5 && !(smoke && i == g_gnN[g] - 1)) continue;
			pl += Format(piece[pl], sizeof(piece) - pl, "%d,%d,%d,%d;", RoundFloat(g_gnS[g][i][0] * 1000.0), RoundFloat(g_gnS[g][i][1] * 10.0), RoundFloat(g_gnS[g][i][2] * 10.0), RoundFloat(g_gnS[g][i][3] * 10.0));
		}
		len = RowAdd(len, piece, pl, sys);
	}
	if (g_Row > FEED_ROWS) return Plugin_Continue;
	if (!count) {
		if (g_feedEmpty && now - g_feedBeat < 5.0 && now >= g_feedBeat) return Plugin_Continue;
		g_feedBeat = now;
	}
	g_feedEmpty = (count == 0);
	RowSend(len);
	return Plugin_Continue;
}

int RowStart(int sys) {
	return Format(g_Feed, sizeof(g_Feed), "REPLACE INTO cg_mixlive_feed (id, updated, map, data) VALUES (%d, %d, '%s', '%s", g_Row, sys, g_Map, g_Head);
}

int RowAdd(int len, const char[] piece, int pl, int sys) {
	if (len + pl > FEED_ROW) {
		RowSend(len);
		if (++g_Row > FEED_ROWS) return 0;
		len = RowStart(sys);
	}
	return len + strcopy(g_Feed[len], sizeof(g_Feed) - len, piece);
}

void RowSend(int len) {
	Format(g_Feed[len], sizeof(g_Feed) - len, "')");
	Query(g_Feed);
}

// ---------------------------------------------------------------------------
// mix and rounds (kaytos_mix)
// ---------------------------------------------------------------------------

public void KMix_OnMatchStarted() {
	g_Round = 1;
	g_MixKey = GetTime();
	RecClear();
	char sql[300];
	Format(sql, sizeof(sql), "INSERT IGNORE INTO cg_rec_mixes (mix_key, map, started) VALUES (%d, '%s', %d)", g_MixKey, g_Map, g_MixKey);
	Query(sql);
	if (g_Db != null) {
		Format(sql, sizeof(sql), "SELECT mix_key FROM cg_rec_mixes ORDER BY mix_key DESC LIMIT %d, 50", KEEP_MIXES);
		g_Db.Query(Q_OldMixes, sql);
	}
}

public void Q_OldMixes(Database db, DBResultSet rs, const char[] error, any data) {
	if (rs == null) return;
	char sql[200];
	while (rs.FetchRow()) {
		int key = rs.FetchInt(0);
		Format(sql, sizeof(sql), "DELETE FROM cg_rec_frames WHERE mix_key = %d", key); Query(sql);
		Format(sql, sizeof(sql), "DELETE FROM cg_rec_rounds WHERE mix_key = %d", key); Query(sql);
		Format(sql, sizeof(sql), "DELETE FROM cg_rec_mixes WHERE mix_key = %d", key); Query(sql);
	}
}

public void KMix_OnRoundStart() {
	RecClear();
	g_RoundStart = GetGameTime();
	g_FreezeEnd = 0.0;
	if (!MixRunning() || KMix_GetState() != KSTATE_ENABLED || !g_MixKey) {
		g_Phase = PH_NONE;
		return;
	}
	g_Phase = PH_FREEZE;
	for (int id = 1; id <= MaxClients; id++) if (IsReal(id)) RecJoin(id);
}

public void KMix_OnFreezeEnd() {
	g_FreezeEnd = GetGameTime();
	if (g_Phase == PH_FREEZE) {
		g_Phase = PH_RUNNING;
		for (int id = 1; id <= MaxClients; id++) if (IsReal(id) && g_slotRs[id] < 0) RecJoin(id);
	}
}

public void KMix_OnPlayerJoinInMatch(int client, bool replaced) {
	if (g_Phase == PH_FREEZE || g_Phase == PH_RUNNING) RecJoin(client);
}

public void KMix_OnMatchResetRound() {
	RecClear();
	g_Phase = PH_NONE;
}

public void KMix_OnMatchCanceled() {
	RecClear();
	g_Phase = PH_NONE;
	MixEnd("Cancelled");
}

public void KMix_OnMatchFinished(int winnerSide) {
	// A timer mix ends during a round: save that round first.
	if (g_Phase == PH_RUNNING && g_MixKey) {
		g_Phase = PH_OVER;
		RecSave();
	}
	RecClear();
	g_Phase = PH_NONE;
	float a = KMix_GetScore(KTEAM_A), b = KMix_GetScore(KTEAM_B);
	MixEnd(a > b ? "Team A won" : b > a ? "Team B won" : "Draw");
}

void MixEnd(const char[] result) {
	if (!g_MixKey) return;
	char sql[300];
	Format(sql, sizeof(sql), "UPDATE cg_rec_mixes SET ended = %d, result = '%s', score_a = %.1f, score_b = %.1f WHERE mix_key = %d",
		GetTime(), result, KMix_GetScore(KTEAM_A), KMix_GetScore(KTEAM_B), g_MixKey);
	Query(sql);
	g_MixKey = 0;
}

public void KMix_OnRoundEnd(bool ctWin) {
	if (g_Phase == PH_RUNNING && g_MixKey) {
		g_Phase = PH_OVER;
		RecSave();
		g_Round++;
	}
	RecClear();
	g_Phase = PH_NONE;
}

// ---------------------------------------------------------------------------
// events: kills, knife, flashes
// ---------------------------------------------------------------------------

void AddEvent(int kind, int actor, int target, int v1, int v2) {
	float now = GetGameTime();
	g_evAt[g_evHead] = now;
	g_evKind[g_evHead] = kind;
	g_evActor[g_evHead] = UserIdOf(actor);
	g_evTarget[g_evHead] = UserIdOf(target);
	g_evV1[g_evHead] = v1;
	g_evV2[g_evHead] = v2;
	g_evHead = (g_evHead + 1) % EV_MAX;
	if (g_evCount < EV_MAX) g_evCount++;
	if (g_Phase == PH_RUNNING || g_Phase == PH_FREEZE) {
		int ev[6];
		ev[0] = RoundFloat((now - g_RoundStart) * 1000.0);
		ev[1] = kind;
		ev[2] = (actor >= 1 && actor <= MaxClients) ? g_slotRs[actor] : -1;
		ev[3] = (target >= 1 && target <= MaxClients) ? g_slotRs[target] : -1;
		ev[4] = v1; ev[5] = v2;
		g_rEvents.PushArray(ev);
	}
}

public void Event_FallDamage(Event e, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(e.GetInt("userid"));
	if (client > 0) g_FallAt[client] = GetGameTime();
}

public void Event_Death(Event e, const char[] name, bool dontBroadcast) {
	int victim = GetClientOfUserId(e.GetInt("userid"));
	int killer = GetClientOfUserId(e.GetInt("attacker"));
	if (!IsReal(victim)) return;
	int kind = EVK_DIED;
	if (killer != victim && IsReal(killer)) kind = EVK_KILL;
	else if (GetGameTime() - g_FallAt[victim] < 0.25) kind = EVK_FALL;
	if (g_Phase == PH_RUNNING || g_Phase == PH_FREEZE) {
		int rv = g_slotRs[victim], rk = kind == EVK_KILL ? g_slotRs[killer] : -1;
		int ms = RoundFloat((GetGameTime() - g_RoundStart) * 1000.0);
		if (rv >= 0) {
			g_rsDeaths[rv]++;
			if (!g_rsDeathMs[rv]) g_rsDeathMs[rv] = ms;
		}
		if (rk >= 0) g_rsKills[rk]++;
	}
	AddEvent(kind, kind == EVK_KILL ? killer : 0, victim, 0, 0);
}

// Knife swings: right click is the stab, left click the slash (in kaytos_mix a CT's left click stabs).
public void Event_WeaponFire(Event e, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(e.GetInt("userid"));
	if (!IsReal(client) || !IsPlayerAlive(client)) return;
	char weapon[32];
	e.GetString("weapon", weapon, sizeof(weapon));
	if (StrContains(weapon, "knife") == -1 && StrContains(weapon, "bayonet") == -1) return;
	bool stab = (GetClientButtons(client) & IN_ATTACK2) != 0 || GetClientTeam(client) == CS_TEAM_CT;
	AddEvent(stab ? EVK_STAB : EVK_SWING, client, 0, 0, 0);
}

public void Event_Hurt(Event e, const char[] name, bool dontBroadcast) {
	int victim = GetClientOfUserId(e.GetInt("userid"));
	int attacker = GetClientOfUserId(e.GetInt("attacker"));
	if (!IsReal(attacker) || attacker == victim || !IsReal(victim)) return;
	char weapon[32];
	e.GetString("weapon", weapon, sizeof(weapon));
	if (StrContains(weapon, "knife") == -1 && StrContains(weapon, "bayonet") == -1) return;
	int dmg = e.GetInt("dmg_health");
	if (dmg > 0) AddEvent(EVK_HIT, attacker, victim, dmg, 0);
}

public void Event_Blind(Event e, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(e.GetInt("userid"));
	int attacker = GetClientOfUserId(e.GetInt("attacker"));
	if (!IsReal(client)) return;
	float dur = e.GetFloat("blind_duration");
	int alpha = RoundFloat(GetEntPropFloat(client, Prop_Send, "m_flFlashMaxAlpha"));
	if (alpha <= 0) alpha = 255;
	AddEvent(EVK_FLASHED, attacker, client, RoundFloat(dur * 1000.0), alpha);
}

// ---------------------------------------------------------------------------
// grenades: the throw, the flight and the pop
// ---------------------------------------------------------------------------

public void OnEntityCreated(int entity, const char[] classname) {
	int kind = 0;
	if (StrEqual(classname, "flashbang_projectile")) kind = NK_FLASH;
	else if (StrEqual(classname, "smokegrenade_projectile")) kind = NK_SMOKE;
	else if (StrEqual(classname, "hegrenade_projectile")) kind = NK_HE;
	if (!kind) return;
	DataPack dp = new DataPack();
	dp.WriteCell(EntIndexToEntRef(entity));
	dp.WriteCell(kind);
	RequestFrame(Frame_NadeThrown, dp);   // the owner is set after the entity is made
}

public void Frame_NadeThrown(DataPack dp) {
	dp.Reset();
	int ref = dp.ReadCell();
	int kind = dp.ReadCell();
	delete dp;
	int ent = EntRefToEntIndex(ref);
	if (ent == INVALID_ENT_REFERENCE) return;
	int owner = GetEntPropEnt(ent, Prop_Send, "m_hThrower");
	if (owner <= 0 || owner > MaxClients) owner = GetEntPropEnt(ent, Prop_Send, "m_hOwnerEntity");
	if (!IsReal(owner)) return;
	int g = -1;
	float oldest = 999999.0;
	for (int i = 0; i < GN_MAX; i++) {
		if (!g_gnNo[i]) { g = i; break; }
		if (g_gnThrown[i] < oldest) { oldest = g_gnThrown[i]; g = i; }
	}
	g_gnCounter++;
	g_gnEnt[g] = ref;
	g_gnNo[g] = g_gnCounter;
	g_gnThrower[g] = GetClientUserId(owner);
	g_gnRs[g] = g_slotRs[owner];
	g_gnN[g] = 0;
	g_gnPop[g] = 0.0;
	g_gnThrown[g] = GetGameTime();
	g_gnKind[g] = kind;
	float o[3];
	GetEntPropVector(ent, Prop_Send, "m_vecOrigin", o);
	NadeSample(g, o);
	AddEvent(EVK_THROW, owner, 0, g_gnCounter, kind);
}

public void Event_NadePop(Event e, const char[] name, bool dontBroadcast) {
	int ent = e.GetInt("entityid");
	float o[3];
	o[0] = e.GetFloat("x"); o[1] = e.GetFloat("y"); o[2] = e.GetFloat("z");
	for (int g = 0; g < GN_MAX; g++) {
		if (g_gnNo[g] && g_gnPop[g] <= 0.0 && EntRefToEntIndex(g_gnEnt[g]) == ent) {
			NadeSample(g, o);
			g_gnPop[g] = GetGameTime();
			g_gnEnt[g] = 0;
			AddEvent(EVK_POP, 0, 0, g_gnNo[g], g_gnKind[g]);
			NadeStore(g);
			break;
		}
	}
}

void NadeSample(int g, const float o[3]) {
	if (g_gnN[g] >= GN_SAMPLES) return;
	int n = g_gnN[g]++;
	g_gnS[g][n][0] = GetGameTime();
	g_gnS[g][n][1] = o[0]; g_gnS[g][n][2] = o[1]; g_gnS[g][n][3] = o[2];
}

void NadeStore(int g) {
	if (g_Phase != PH_RUNNING && g_Phase != PH_FREEZE) return;
	ArrayList fr = new ArrayList(REC_CELLS, 0);
	float f[REC_CELLS];
	for (int i = 0; i < g_gnN[g]; i++) {
		f[0] = (g_gnS[g][i][0] - g_RoundStart) * 1000.0;
		f[1] = g_gnS[g][i][1]; f[2] = g_gnS[g][i][2]; f[3] = g_gnS[g][i][3];
		f[4] = 0.0; f[5] = 0.0; f[6] = 0.0;
		fr.PushArray(f);
	}
	int rec[4];
	rec[0] = g_gnNo[g]; rec[1] = g_gnRs[g]; rec[2] = view_as<int>(fr); rec[3] = g_gnKind[g];
	g_rNades.PushArray(rec);
}

// ---------------------------------------------------------------------------
// round recording
// ---------------------------------------------------------------------------

void RecJoin(int client) {
	if (g_slotRs[client] >= 0) return;
	int side;
	int team = TeamOf(client, side);
	if (!side) return;
	char steam[35];
	if (!GetSteam(client, steam, sizeof(steam))) return;
	int rs = -1;
	for (int i = 0; i < RS_MAX; i++) if (g_rsUsed[i] && StrEqual(g_rsSteam[i], steam)) { rs = i; break; }
	if (rs < 0) {
		for (int i = 0; i < RS_MAX; i++) if (!g_rsUsed[i]) { rs = i; break; }
		if (rs < 0) return;
		g_rsUsed[rs] = true;
		strcopy(g_rsSteam[rs], sizeof(g_rsSteam[]), steam);
		g_rsKills[rs] = 0; g_rsDeaths[rs] = 0; g_rsDeathMs[rs] = 0;
		if (g_rsFrames[rs] == null) g_rsFrames[rs] = new ArrayList(REC_CELLS);
		else g_rsFrames[rs].Clear();
	}
	GetClientName(client, g_rsName[rs], sizeof(g_rsName[]));
	g_rsSide[rs] = side;
	g_rsTeam[rs] = team;
	g_slotRs[client] = rs;
	g_recLast[client] = 0.0;
}

void RecClear() {
	for (int i = 0; i < RS_MAX; i++) {
		g_rsUsed[i] = false;
		if (g_rsFrames[i] != null) g_rsFrames[i].Clear();
	}
	for (int id = 1; id <= MaxClients; id++) g_slotRs[id] = -1;
	g_rEvents.Clear();
	int rec[4];
	for (int i = 0; i < g_rNades.Length; i++) {
		g_rNades.GetArray(i, rec);
		ArrayList fr = view_as<ArrayList>(rec[2]);
		delete fr;
	}
	g_rNades.Clear();
}

char g_qBuf[CHUNK_CHARS + 600];
char g_dBuf[CHUNK_CHARS + 200];

void RecSave() {
	if (g_Db == null) return;
	float now = GetGameTime();
	int lengthMs = RoundFloat((now - g_RoundStart) * 1000.0);
	int freezeMs = g_FreezeEnd > 0.0 ? RoundFloat((g_FreezeEnd - g_RoundStart) * 1000.0) : 0;

	// players: steam|name|side|team|survive ms|kills|deaths|alive at the end
	static char players[6400], events[24000];
	int pl, tAlive, tCount;
	char ename[160];
	players[0] = '\0';
	for (int rs = 0; rs < RS_MAX; rs++) {
		if (!g_rsUsed[rs]) continue;
		bool alive = false;
		for (int id = 1; id <= MaxClients; id++) {
			if (g_slotRs[id] == rs && IsClientInGame(id) && IsPlayerAlive(id)) { alive = true; break; }
		}
		int surv = 0;
		if (g_rsSide[rs] == 1) {
			tCount++;
			if (alive) tAlive++;
			int end = g_rsDeathMs[rs] ? g_rsDeathMs[rs] : lengthMs;
			surv = end - freezeMs > 0 ? end - freezeMs : 0;
		}
		FeedText(g_rsName[rs], ename, sizeof(ename));
		if (pl < sizeof(players) - 300) {
			pl += Format(players[pl], sizeof(players) - pl, "%s%s|%s|%d|%d|%d|%d|%d|%d", pl ? "\n" : "", g_rsSteam[rs], ename,
				g_rsSide[rs], g_rsTeam[rs], surv, g_rsKills[rs], g_rsDeaths[rs], alive ? 1 : 0);
		}
	}
	// events: ms|kind|actor steam|target steam|v1|v2
	int el, ev[6];
	events[0] = '\0';
	for (int i = 0; i < g_rEvents.Length && el < sizeof(events) - 160; i++) {
		g_rEvents.GetArray(i, ev);
		el += Format(events[el], sizeof(events) - el, "%s%d|%d|%s|%s|%d|%d", el ? "\n" : "", ev[0], ev[1],
			ev[2] >= 0 ? g_rsSteam[ev[2]] : "", ev[3] >= 0 ? g_rsSteam[ev[3]] : "", ev[4], ev[5]);
	}
	char result[64];
	Format(result, sizeof(result), "%d of %d Ts survived", tAlive, tCount);
	int tt = KMix_GetTeamTT();
	Format(g_qBuf, sizeof(g_qBuf), "REPLACE INTO cg_rec_rounds (mix_key, round_no, started, freeze_ms, length_ms, tt_team, result, players, events) VALUES (%d, %d, %d, %d, %d, %d, '%s', '%s', '%s')",
		g_MixKey, g_Round, GetTime() - lengthMs / 1000, freezeMs, lengthMs, tt == KTEAM_B ? 2 : 1, result, players, events);
	Query(g_qBuf);

	// frames: "ms,x,y,z,pitch,yaw,state;" (positions and angles x10)
	float fr[REC_CELLS];
	for (int rs = 0; rs < RS_MAX; rs++) {
		if (!g_rsUsed[rs] || g_rsFrames[rs] == null) continue;
		int n = g_rsFrames[rs].Length, dl, chunk;
		g_dBuf[0] = '\0';
		for (int i = 0; i < n; i++) {
			g_rsFrames[rs].GetArray(i, fr);
			dl += Format(g_dBuf[dl], sizeof(g_dBuf) - dl, "%d,%d,%d,%d,%d,%d,%d;",
				RoundFloat(fr[0]), RoundFloat(fr[1] * 10.0), RoundFloat(fr[2] * 10.0), RoundFloat(fr[3] * 10.0),
				RoundFloat(fr[4] * 10.0), RoundFloat(fr[5] * 10.0), RoundFloat(fr[6]));
			if (dl > CHUNK_CHARS - 100 || i == n - 1) {
				Format(g_qBuf, sizeof(g_qBuf), "REPLACE INTO cg_rec_frames (mix_key, round_no, steamid, chunk, data) VALUES (%d, %d, '%s', %d, '%s')",
					g_MixKey, g_Round, g_rsSteam[rs], chunk++, g_dBuf);
				Query(g_qBuf);
				dl = 0;
				g_dBuf[0] = '\0';
			}
		}
	}
	// grenade flights: G<number> (flash), S<number> (smoke), H<number> (HE); the thrower is in the throw event
	int rec[4];
	for (int k = 0; k < g_rNades.Length; k++) {
		g_rNades.GetArray(k, rec);
		ArrayList nf = view_as<ArrayList>(rec[2]);
		int n = nf.Length, dl;
		if (!n) continue;
		g_dBuf[0] = '\0';
		for (int i = 0; i < n && dl < CHUNK_CHARS - 100; i++) {
			nf.GetArray(i, fr);
			dl += Format(g_dBuf[dl], sizeof(g_dBuf) - dl, "%d,%d,%d,%d,0,0,0;", RoundFloat(fr[0]), RoundFloat(fr[1] * 10.0), RoundFloat(fr[2] * 10.0), RoundFloat(fr[3] * 10.0));
		}
		Format(g_qBuf, sizeof(g_qBuf), "REPLACE INTO cg_rec_frames (mix_key, round_no, steamid, chunk, data) VALUES (%d, %d, '%s%d', 0, '%s')",
			g_MixKey, g_Round, rec[3] == NK_SMOKE ? "S" : rec[3] == NK_HE ? "H" : "G", rec[0], g_dBuf);
		Query(g_qBuf);
	}
}
