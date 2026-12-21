/*
 * KaytosLive - 3D live gameplay and round replays for the KAYTOS website (mix server).
 *
 *  - Live: every player's position about 30 times a second, written as one row
 *    (kt_mixlive_feed) every half second with the last 2 seconds in it, plus the
 *    latest kills. T and CT come from the same row, so the website plays both on
 *    exactly the same clock.
 *  - Replays: during a mix every round is recorded for all players (20 positions a
 *    second) and saved when the round ends, with survive times, kills and who
 *    killed whom (kt_rec_mixes, kt_rec_rounds, kt_rec_frames). The last 15 mixes
 *    are kept.
 *  - Knife swings and stabs (with hits and damage), flashbangs (their flight and
 *    where they pop) and who got flashed, live and in the replays.
 *
 * Uses the database settings of KaytosCore (kt_sql_* in kaytos.cfg).
 * Add to plugins.ini below KaytosCore.amxx.
 */

#pragma dynamic 131072

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>
#include <sqlx>
#include <reapi>
#include <hns_matchsystem>

#define PLUGIN  "KAYTOS Live"
#define VERSION "1.3"
#define AUTHOR  "KAYTOS"

#define TASK_FEED     72000
#define TASK_DB       72001

#define FEED_EVERY    0.5           // one database write this often
#define FEED_RATE     0.032         // a live position about 30 times a second
#define FEED_MAX      80            // positions kept per player (2.5 s)
#define FEED_WINDOW   2.0           // every write carries this many seconds
#define EV_MAX        96            // recent events kept for the live feed
#define EV_KEEP       15.0          // seconds a kill or flash stays in the live feed
#define EV_KEEP_SWING 4.0           // seconds a knife swing stays in the live feed
#define GN_MAX        16            // flashbangs tracked at once
#define GN_SAMPLES    160           // positions per flashbang (5 s)
#define GN_RATE       0.03
#define REC_RATE      0.048         // a replay position about 20 times a second
#define REC_CELLS     7             // ms x y z pitch yaw state
#define CHUNK_CHARS   14000         // characters of replay frames per database row (AMX Mod X sends at most 16 384 per query)
#define FEED_ROW      15000         // characters per live feed row
#define FEED_ROWS     8
#define KEEP_MIXES    15
#define ST_DUCK       1
#define ST_GROUND     2
// bits 2-4 of the state: what the player holds (0 knife, 1 flashbang, 2 smoke, 3 HE, 4 anything else)
#define ST_WSHIFT     4

#define PH_NONE       0
#define PH_FREEZE     1
#define PH_RUNNING    2
#define PH_OVER       3

new Handle:g_tuple = Empty_Handle;
new bool:g_db;
new g_map[64];

// ------------------------------------------------------------------ live feed
new Float:g_lvS[MAX_PLAYERS + 1][FEED_MAX][REC_CELLS], g_lvN[MAX_PLAYERS + 1], g_lvHead[MAX_PLAYERS + 1], Float:g_lvLast[MAX_PLAYERS + 1];
new Float:g_evAt[EV_MAX], g_evKind[EV_MAX], g_evActor[EV_MAX], g_evTarget[EV_MAX], g_evV1[EV_MAX], g_evV2[EV_MAX], g_evHead, g_evCount;
// flashbangs in the air: entity, number, who threw it, positions (time x y z), when it popped
new g_gnKind[GN_MAX];
new g_gnEnt[GN_MAX], g_gnNo[GN_MAX], g_gnThrower[GN_MAX], g_gnRs[GN_MAX], g_gnN[GN_MAX], Float:g_gnS[GN_MAX][GN_SAMPLES][4], Float:g_gnPop[GN_MAX], Float:g_gnThrown[GN_MAX];
new g_gnCounter, Float:g_gnLast;
new g_feed[16384];
new bool:g_feedEmpty, Float:g_feedBeat;
new g_head[160], g_row;

// ------------------------------------------------------------------ mix / round state
new g_phase, g_round, g_mixKey;
new Float:g_roundStart, Float:g_freezeEnd;

// ------------------------------------------------------------------ round recording
// Players are tracked by "rec slot" so a player who leaves mid-round keeps their recording.
#define RS_MAX 40
new Array:g_rsFrames[RS_MAX];
new g_rsSteam[RS_MAX][35], g_rsName[RS_MAX][32];
new g_rsSide[RS_MAX], g_rsTeam[RS_MAX], g_rsKills[RS_MAX], g_rsDeaths[RS_MAX], g_rsDeathMs[RS_MAX];
new bool:g_rsUsed[RS_MAX];
new g_slotRs[MAX_PLAYERS + 1] = { -1, ... };
new Float:g_recLast[MAX_PLAYERS + 1];
new Array:g_rEvents;                // round events: ms, kind, actor rs, target rs, v1, v2
new Array:g_rNades;                 // round flashbangs: number, thrower rs, frames array
#define EVK_KILL    1
#define EVK_FALL    2
#define EVK_DIED    3
#define EVK_SWING   4       // knife left click (slash)
#define EVK_STAB    5       // knife right click (stab)
#define EVK_HIT     6       // knife hit: v1 = damage
#define EVK_FLASHED 7       // actor flashed target: v1 = ms blind, v2 = how white (0-255)
#define EVK_THROW   8       // actor threw grenade number v1, v2 = kind (1 flash, 2 smoke, 3 HE)
#define EVK_POP     9       // grenade number v1 popped, v2 = kind

#define NK_FLASH    1
#define NK_SMOKE    2
#define NK_HE       3
#define SMOKE_KEEP  24.0    // seconds a smoke cloud stays in the live feed

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	register_forward(FM_PlayerPostThink, "fw_PostThink", 1);
	RegisterHookChain(RG_CBasePlayer_Killed, "OnKilled", true);
	RegisterHookChain(RG_CBasePlayer_TakeDamage, "OnTakeDamage", true);
	RegisterHookChain(RG_ThrowFlashbang, "OnThrowFlash", true);
	RegisterHookChain(RG_CGrenade_ExplodeFlashbang, "OnFlashPop", false);
	RegisterHookChain(RG_ThrowSmokeGrenade, "OnThrowSmoke", true);
	RegisterHookChain(RG_CGrenade_ExplodeSmokeGrenade, "OnNadePop", false);
	RegisterHookChain(RG_ThrowHeGrenade, "OnThrowHe", true);
	RegisterHookChain(RG_CGrenade_ExplodeHeGrenade, "OnNadePop", false);
	RegisterHookChain(RG_PlayerBlind, "OnBlind", true);
	RegisterHam(Ham_Weapon_PrimaryAttack, "weapon_knife", "OnKnifeSlash", 1);
	RegisterHam(Ham_Weapon_SecondaryAttack, "weapon_knife", "OnKnifeStab", 1);
	register_forward(FM_StartFrame, "fw_StartFrame", 1);
	get_mapname(g_map, charsmax(g_map));
	strtolower(g_map);
	g_rEvents = ArrayCreate(6);
	g_rNades = ArrayCreate(4);
	set_task(FEED_EVERY, "task_Feed", TASK_FEED, _, _, "b");
}

public plugin_cfg()
{
	// KaytosCore runs kaytos.cfg first; give it a moment, then use the same database settings
	set_task(3.0, "task_DbStart", TASK_DB);
}

public task_DbStart()
{
	new host[64], user[64], pass[64], db[64];
	get_cvar_string("kt_sql_host", host, charsmax(host));
	get_cvar_string("kt_sql_user", user, charsmax(user));
	get_cvar_string("kt_sql_pass", pass, charsmax(pass));
	get_cvar_string("kt_sql_db", db, charsmax(db));
	if (!host[0] || !db[0])
	{
		log_amx("[KaytosLive] No database settings (kt_sql_* in kaytos.cfg) - live view and replays are off.");
		return;
	}
	g_tuple = SQL_MakeDbTuple(host, user, pass, db, 10);
	SQL_SetCharset(g_tuple, "utf8mb4");
	g_db = true;
	SQL_ThreadQuery(g_tuple, "sql_Ignore", "CREATE TABLE IF NOT EXISTS kt_mixlive_feed (id TINYINT NOT NULL PRIMARY KEY, updated INT UNSIGNED NOT NULL DEFAULT 0, map VARCHAR(64) NOT NULL DEFAULT '', data MEDIUMTEXT NOT NULL) DEFAULT CHARSET=utf8mb4");
	SQL_ThreadQuery(g_tuple, "sql_Ignore", "CREATE TABLE IF NOT EXISTS kt_rec_mixes (mix_key INT UNSIGNED NOT NULL PRIMARY KEY, map VARCHAR(64) NOT NULL DEFAULT '', started INT UNSIGNED NOT NULL DEFAULT 0, ended INT UNSIGNED NOT NULL DEFAULT 0, result VARCHAR(32) NOT NULL DEFAULT '', score_a FLOAT NOT NULL DEFAULT 0, score_b FLOAT NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
	SQL_ThreadQuery(g_tuple, "sql_Ignore", "CREATE TABLE IF NOT EXISTS kt_rec_rounds (mix_key INT UNSIGNED NOT NULL, round_no SMALLINT UNSIGNED NOT NULL, started INT UNSIGNED NOT NULL DEFAULT 0, freeze_ms INT UNSIGNED NOT NULL DEFAULT 0, length_ms INT UNSIGNED NOT NULL DEFAULT 0, tt_team TINYINT NOT NULL DEFAULT 0, result VARCHAR(64) NOT NULL DEFAULT '', players TEXT NOT NULL, events TEXT NOT NULL, PRIMARY KEY (mix_key, round_no)) DEFAULT CHARSET=utf8mb4");
	SQL_ThreadQuery(g_tuple, "sql_Ignore", "CREATE TABLE IF NOT EXISTS kt_rec_frames (mix_key INT UNSIGNED NOT NULL, round_no SMALLINT UNSIGNED NOT NULL, steamid VARCHAR(35) NOT NULL, chunk SMALLINT UNSIGNED NOT NULL, data MEDIUMTEXT NOT NULL, PRIMARY KEY (mix_key, round_no, steamid, chunk)) DEFAULT CHARSET=ascii");
}

public plugin_end()
{
	if (g_tuple != Empty_Handle)
		SQL_FreeHandle(g_tuple);
}

public sql_Ignore(failstate, Handle:query, error[], errnum, data[], size, Float:qtime)
{
	if (failstate != TQUERY_SUCCESS)
		log_amx("[KaytosLive] SQL error %d: %s", errnum, error);
}

// ---------------------------------------------------------------------
// helpers
// ---------------------------------------------------------------------
bool:mix_running()
{
	return hns_get_mode() == MODE_MIX && hns_get_status() == MATCH_STARTED;
}

// side: 1 = T, 2 = CT, 0 = other. Returns team 1 = A, 2 = B, 0 = none.
team_of(id, &side)
{
	side = 0;
	new TeamName:t = TeamName:get_member(id, m_iTeam);
	new HNS_TEAM:tt = hns_get_is_team_tt();
	if (t == TEAM_TERRORIST) { side = 1; return (tt == HNS_TEAM_A) ? 1 : 2; }
	if (t == TEAM_CT) { side = 2; return (tt == HNS_TEAM_A) ? 2 : 1; }
	return 0;
}

sql_escape(const src[], dest[], len)
{
	new j = 0;
	for (new i = 0; src[i] && j < len - 2; i++)
	{
		if (src[i] == '^'' || src[i] == '\')
			dest[j++] = '\';
		dest[j++] = src[i];
	}
	dest[j] = 0;
}

// names go between | ; , in the feed: swap those out, then escape for SQL
feed_text(const src[], dest[], len)
{
	new clean[72];
	copy(clean, charsmax(clean), src);
	for (new i = 0; clean[i]; i++)
		if (clean[i] == '|' || clean[i] == ';' || clean[i] == ',' || clean[i] < 32)
			clean[i] = ' ';
	sql_escape(clean, dest, len);
}

// ---------------------------------------------------------------------
// positions (live and recording) every player frame
// ---------------------------------------------------------------------
public fw_PostThink(id)
{
	if (!is_user_alive(id) || is_user_bot(id))
		return FMRES_IGNORED;
	new Float:now = get_gametime();
	new bool:live = now - g_lvLast[id] >= FEED_RATE - 0.004;
	new bool:rec = g_phase != PH_NONE && g_slotRs[id] >= 0 && now - g_recLast[id] >= REC_RATE - 0.004;
	if (!live && !rec)
		return FMRES_IGNORED;

	new Float:o[3], Float:a[3], flags = pev(id, pev_flags);
	pev(id, pev_origin, o);
	pev(id, pev_v_angle, a);
	new wcode = 4;
	switch (get_user_weapon(id))
	{
		case CSW_KNIFE: wcode = 0;
		case CSW_FLASHBANG: wcode = 1;
		case CSW_SMOKEGRENADE: wcode = 2;
		case CSW_HEGRENADE: wcode = 3;
	}
	new Float:st = float(((flags & FL_DUCKING) ? ST_DUCK : 0) | ((flags & FL_ONGROUND) ? ST_GROUND : 0) | (wcode * ST_WSHIFT));
	if (live)
	{
		g_lvLast[id] = now;
		new n = g_lvHead[id];
		g_lvS[id][n][0] = now;
		g_lvS[id][n][1] = o[0]; g_lvS[id][n][2] = o[1]; g_lvS[id][n][3] = o[2];
		g_lvS[id][n][4] = a[0]; g_lvS[id][n][5] = a[1]; g_lvS[id][n][6] = st;
		g_lvHead[id] = (n + 1) % FEED_MAX;
		if (g_lvN[id] < FEED_MAX) g_lvN[id]++;
	}
	if (rec)
	{
		g_recLast[id] = now;
		new rs = g_slotRs[id];
		if (rs >= 0 && g_rsFrames[rs] != Invalid_Array)
		{
			new Float:fr[REC_CELLS];
			fr[0] = (now - g_roundStart) * 1000.0;
			fr[1] = o[0]; fr[2] = o[1]; fr[3] = o[2];
			fr[4] = a[0]; fr[5] = a[1]; fr[6] = st;
			ArrayPushArray(g_rsFrames[rs], fr);
		}
	}
	return FMRES_IGNORED;
}

public client_disconnected(id)
{
	g_lvN[id] = 0; g_lvHead[id] = 0; g_lvLast[id] = 0.0;
	g_slotRs[id] = -1;           // their recording stays in its rec slot until the round is saved
}

public client_putinserver(id)
{
	g_lvN[id] = 0; g_lvHead[id] = 0; g_lvLast[id] = 0.0;
	g_slotRs[id] = -1;
}

// ---------------------------------------------------------------------
// live feed: one row every half second
// ---------------------------------------------------------------------
public task_Feed()
{
	if (!g_db)
		return;
	new Float:now = get_gametime();
	new Float:scoreA = 0.0, Float:scoreB = 0.0;
	new bool:mix = mix_running();
	if (mix) { scoreA = hns_get_score_a(); scoreB = hns_get_score_b(); }
	// AMX Mod X cuts a query off at 16 384 characters: the feed goes out as rows (id 1, 2, ...)
	// of at most FEED_ROW characters that all start with the same header line; the website joins them
	formatex(g_head, charsmax(g_head), "v2|%d|%d|%d|%d|%d|%d|%.1f|%.1f",
		floatround(now * 1000.0), mix ? max(g_round, 1) : 0, g_phase,
		floatround(g_roundStart * 1000.0), floatround(g_freezeEnd * 1000.0), mix ? 1 : 0, scoreA, scoreB);
	new sys = get_systime();
	g_row = 1;
	new len = row_start(sys);

	new count = 0, name[32], ename[80], steam[35];
	static piece[6000];
	for (new id = 1; id <= MaxClients && g_row <= FEED_ROWS; id++)
	{
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id))
			continue;
		new side, team = team_of(id, side);
		if (!side)
			continue;
		get_user_name(id, name, charsmax(name));
		feed_text(name, ename, charsmax(ename));
		get_user_authid(id, steam, charsmax(steam));
		new bool:alive = is_user_alive(id) != 0;
		new pl = formatex(piece, charsmax(piece), "^nP|%d|%s|%s|%d|%d|%d|", get_user_userid(id), steam, ename, side, team, alive ? 1 : 0);
		if (alive && now - g_lvLast[id] < 1.0)
		{
			for (new j = 0; j < g_lvN[id] && pl < charsmax(piece) - 60; j++)
			{
				new k = (g_lvHead[id] - g_lvN[id] + j + FEED_MAX) % FEED_MAX;
				if (now - g_lvS[id][k][0] > FEED_WINDOW)
					continue;
				pl += formatex(piece[pl], charsmax(piece) - pl, "%d,%d,%d,%d,%d,%d,%d;",
					floatround(g_lvS[id][k][0] * 1000.0), floatround(g_lvS[id][k][1] * 10.0), floatround(g_lvS[id][k][2] * 10.0),
					floatround(g_lvS[id][k][3] * 10.0), floatround(g_lvS[id][k][4] * 10.0), floatround(g_lvS[id][k][5] * 10.0),
					floatround(g_lvS[id][k][6]));
			}
		}
		len = row_add(len, piece, pl, sys);
		count++;
	}
	// recent events: E|ms|kind|actor userid|target userid|v1|v2
	for (new j = 0; j < g_evCount && g_row <= FEED_ROWS; j++)
	{
		new k = (g_evHead - g_evCount + j + EV_MAX) % EV_MAX;
		new Float:keep = (g_evKind[k] == EVK_SWING || g_evKind[k] == EVK_STAB) ? EV_KEEP_SWING : EV_KEEP;
		if (now - g_evAt[k] > keep)
			continue;
		new pl = formatex(piece, charsmax(piece), "^nE|%d|%d|%d|%d|%d|%d", floatround(g_evAt[k] * 1000.0), g_evKind[k], g_evActor[k], g_evTarget[k], g_evV1[k], g_evV2[k]);
		len = row_add(len, piece, pl, sys);
	}
	// grenades: G|number|thrower userid|popped ms (0 = still flying)|kind|ms,x,y,z;...
	// a smoke stays listed while its cloud is up, with just where it popped
	for (new g = 0; g < GN_MAX && g_row <= FEED_ROWS; g++)
	{
		if (!g_gnNo[g] || !g_gnN[g])
			continue;
		new bool:smoke = g_gnKind[g] == NK_SMOKE;
		if (g_gnPop[g] > 0.0 && now - g_gnPop[g] > (smoke ? SMOKE_KEEP : FEED_WINDOW + 1.0))
			continue;
		new pl = formatex(piece, charsmax(piece), "^nG|%d|%d|%d|%d|", g_gnNo[g], g_gnThrower[g], g_gnPop[g] > 0.0 ? floatround(g_gnPop[g] * 1000.0) : 0, g_gnKind[g]);
		for (new i = 0; i < g_gnN[g] && pl < charsmax(piece) - 40; i++)
		{
			if (now - g_gnS[g][i][0] > FEED_WINDOW + 0.5 && !(smoke && i == g_gnN[g] - 1))
				continue;
			pl += formatex(piece[pl], charsmax(piece) - pl, "%d,%d,%d,%d;", floatround(g_gnS[g][i][0] * 1000.0), floatround(g_gnS[g][i][1] * 10.0), floatround(g_gnS[g][i][2] * 10.0), floatround(g_gnS[g][i][3] * 10.0));
		}
		len = row_add(len, piece, pl, sys);
	}
	if (g_row > FEED_ROWS)
		return;
	if (!count)
	{
		if (g_feedEmpty && now - g_feedBeat < 5.0 && now >= g_feedBeat)
			return;
		g_feedBeat = now;
	}
	g_feedEmpty = (count == 0);
	row_send(len);
}

row_start(sys)
{
	return formatex(g_feed, charsmax(g_feed), "REPLACE INTO kt_mixlive_feed (id, updated, map, data) VALUES (%d, %d, '%s', '%s", g_row, sys, g_map, g_head);
}

// adds a line to the current row, sending it first and starting the next one when it is full
row_add(len, const piece[], pl, sys)
{
	if (len + pl > FEED_ROW)
	{
		row_send(len);
		if (++g_row > FEED_ROWS)
			return 0;
		len = row_start(sys);
	}
	return len + copy(g_feed[len], charsmax(g_feed) - len, piece);
}

row_send(len)
{
	formatex(g_feed[len], charsmax(g_feed) - len, "')");
	SQL_ThreadQuery(g_tuple, "sql_Ignore", g_feed);
}

// ---------------------------------------------------------------------
// match and rounds (HnsMatchSystem)
// ---------------------------------------------------------------------
public hns_match_started()
{
	g_round = 1;
	g_mixKey = get_systime();
	rec_clear();
	if (!g_db)
		return;
	new q[300];
	formatex(q, charsmax(q), "INSERT IGNORE INTO kt_rec_mixes (mix_key, map, started) VALUES (%d, '%s', %d)", g_mixKey, g_map, g_mixKey);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	// keep the last KEEP_MIXES mixes
	formatex(q, charsmax(q), "SELECT mix_key FROM kt_rec_mixes ORDER BY mix_key DESC LIMIT %d, 50", KEEP_MIXES);
	SQL_ThreadQuery(g_tuple, "sql_OldMixes", q);
}

public sql_OldMixes(failstate, Handle:query, error[], errnum, data[], size, Float:qtime)
{
	if (failstate != TQUERY_SUCCESS)
		return;
	new q[200];
	while (SQL_MoreResults(query))
	{
		new key = SQL_ReadResult(query, 0);
		SQL_NextRow(query);
		formatex(q, charsmax(q), "DELETE FROM kt_rec_frames WHERE mix_key = %d", key);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
		formatex(q, charsmax(q), "DELETE FROM kt_rec_rounds WHERE mix_key = %d", key);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
		formatex(q, charsmax(q), "DELETE FROM kt_rec_mixes WHERE mix_key = %d", key);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	}
}

public hns_round_start()
{
	rec_clear();
	g_roundStart = get_gametime();
	g_freezeEnd = 0.0;
	if (!mix_running() || hns_get_state() != STATE_ENABLED || !g_mixKey)
	{
		g_phase = PH_NONE;
		return;
	}
	g_phase = PH_FREEZE;
	for (new id = 1; id <= MaxClients; id++)
		if (is_user_connected(id) && !is_user_bot(id) && !is_user_hltv(id))
			rec_join(id);
}

public hns_round_freezeend()
{
	g_freezeEnd = get_gametime();
	if (g_phase == PH_FREEZE)
	{
		g_phase = PH_RUNNING;
		// someone who joined during freeze time
		for (new id = 1; id <= MaxClients; id++)
			if (is_user_connected(id) && !is_user_bot(id) && !is_user_hltv(id) && g_slotRs[id] < 0)
				rec_join(id);
	}
}

public hns_player_join_inmatch(id, bool:bReplaced)
{
	if (g_phase == PH_FREEZE || g_phase == PH_RUNNING)
		rec_join(id);
}

public hns_match_reset_round()
{
	rec_clear();
	g_phase = PH_NONE;
}

public hns_match_canceled()
{
	rec_clear();
	g_phase = PH_NONE;
	mix_end("Cancelled");
}

public hns_match_finished(iWinTeam)
{
	new Float:a = hns_get_score_a(), Float:b = hns_get_score_b();
	mix_end(a > b ? "Team A won" : b > a ? "Team B won" : "Draw");
}

mix_end(const result[])
{
	if (!g_db || !g_mixKey)
		return;
	new q[300];
	formatex(q, charsmax(q), "UPDATE kt_rec_mixes SET ended = %d, result = '%s', score_a = %.1f, score_b = %.1f WHERE mix_key = %d",
		get_systime(), result, hns_get_score_a(), hns_get_score_b(), g_mixKey);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	g_mixKey = 0;
}

public hns_round_end()
{
	if (g_phase == PH_RUNNING && g_mixKey)
	{
		g_phase = PH_OVER;
		rec_save();
		g_round++;
	}
	rec_clear();
	g_phase = PH_NONE;
}

// ---------------------------------------------------------------------
// kills: live feed and the round recording
// ---------------------------------------------------------------------
public OnKilled(victim, killer, gib)
{
	if (!is_user_connected(victim))
		return HC_CONTINUE;
	new kind = EVK_DIED;
	if (killer != victim && killer >= 1 && killer <= MaxClients && is_user_connected(killer))
		kind = EVK_KILL;
	else if (get_member(victim, m_bitsDamageType) & DMG_FALL)
		kind = EVK_FALL;
	new Float:now = get_gametime();

	if (g_phase == PH_RUNNING || g_phase == PH_FREEZE)
	{
		new rv = g_slotRs[victim], rk = kind == EVK_KILL ? g_slotRs[killer] : -1;
		new ms = floatround((now - g_roundStart) * 1000.0);
		if (rv >= 0)
		{
			g_rsDeaths[rv]++;
			if (!g_rsDeathMs[rv]) g_rsDeathMs[rv] = ms;
		}
		if (rk >= 0)
			g_rsKills[rk]++;
	}
	add_event(kind, kind == EVK_KILL ? killer : 0, victim, 0, 0);
	return HC_CONTINUE;
}

// one event for the live feed and (during a mix round) the recording
add_event(kind, actor, target, v1, v2)
{
	new Float:now = get_gametime();
	g_evAt[g_evHead] = now;
	g_evKind[g_evHead] = kind;
	g_evActor[g_evHead] = actor >= 1 && actor <= MaxClients && is_user_connected(actor) ? get_user_userid(actor) : 0;
	g_evTarget[g_evHead] = target >= 1 && target <= MaxClients && is_user_connected(target) ? get_user_userid(target) : 0;
	g_evV1[g_evHead] = v1;
	g_evV2[g_evHead] = v2;
	g_evHead = (g_evHead + 1) % EV_MAX;
	if (g_evCount < EV_MAX) g_evCount++;
	if (g_phase == PH_RUNNING || g_phase == PH_FREEZE)
	{
		new ev[6];
		ev[0] = floatround((now - g_roundStart) * 1000.0);
		ev[1] = kind;
		ev[2] = actor >= 1 && actor <= MaxClients ? g_slotRs[actor] : -1;
		ev[3] = target >= 1 && target <= MaxClients ? g_slotRs[target] : -1;
		ev[4] = v1; ev[5] = v2;
		ArrayPushArray(g_rEvents, ev);
	}
}

// ---------------------------------------------------------------------
// knife: every slash and stab, and hits with their damage
// ---------------------------------------------------------------------
public OnKnifeSlash(ent)
{
	new id = get_member(ent, m_pPlayer);
	if (id >= 1 && id <= MaxClients && is_user_alive(id))
		add_event(EVK_SWING, id, 0, 0, 0);
	return HAM_IGNORED;
}

public OnKnifeStab(ent)
{
	new id = get_member(ent, m_pPlayer);
	if (id >= 1 && id <= MaxClients && is_user_alive(id))
		add_event(EVK_STAB, id, 0, 0, 0);
	return HAM_IGNORED;
}

public OnTakeDamage(victim, inflictor, attacker, Float:damage, bits)
{
	if (attacker < 1 || attacker > MaxClients || attacker == victim || !is_user_connected(attacker) || damage <= 0.0)
		return HC_CONTINUE;
	if (get_user_weapon(attacker) != CSW_KNIFE || inflictor != attacker)
		return HC_CONTINUE;
	add_event(EVK_HIT, attacker, victim, floatround(damage), 0);
	return HC_CONTINUE;
}

// ---------------------------------------------------------------------
// flashbangs: the throw, the flight, the pop, and who got blinded
// ---------------------------------------------------------------------
public OnThrowFlash(id, Float:start[3], Float:velocity[3], Float:time)
	return nade_thrown(id, start, NK_FLASH);
public OnThrowSmoke(id, Float:start[3], Float:velocity[3], Float:time, usEvent)
	return nade_thrown(id, start, NK_SMOKE);
public OnThrowHe(id, Float:start[3], Float:velocity[3], Float:time, team, usEvent)
	return nade_thrown(id, start, NK_HE);

nade_thrown(id, const Float:start[3], kind)
{
	new ent = GetHookChainReturn(ATYPE_INTEGER);
	if (ent <= 0 || !is_entity(ent))
		return HC_CONTINUE;
	// a free slot (or the oldest one)
	new g = -1, Float:oldest = 999999.0;
	for (new i = 0; i < GN_MAX; i++)
	{
		if (!g_gnNo[i]) { g = i; break; }
		if (g_gnThrown[i] < oldest) { oldest = g_gnThrown[i]; g = i; }
	}
	g_gnCounter++;
	g_gnEnt[g] = ent;
	g_gnNo[g] = g_gnCounter;
	g_gnThrower[g] = get_user_userid(id);
	g_gnRs[g] = g_slotRs[id];
	g_gnN[g] = 0;
	g_gnPop[g] = 0.0;
	g_gnThrown[g] = get_gametime();
	g_gnKind[g] = kind;
	nade_sample(g, start);
	add_event(EVK_THROW, id, 0, g_gnCounter, kind);
	return HC_CONTINUE;
}

public OnFlashPop(ent)
	return OnNadePop(ent);

public OnNadePop(ent)
{
	for (new g = 0; g < GN_MAX; g++)
	{
		if (g_gnNo[g] && g_gnEnt[g] == ent && g_gnPop[g] <= 0.0)
		{
			new Float:o[3];
			get_entvar(ent, var_origin, o);
			nade_sample(g, o);
			g_gnPop[g] = get_gametime();
			g_gnEnt[g] = 0;
			add_event(EVK_POP, 0, 0, g_gnNo[g], g_gnKind[g]);
			nade_store(g);
			break;
		}
	}
	return HC_CONTINUE;
}

public OnBlind(id, inflictor, attacker, Float:fadeTime, Float:fadeHold, alpha, Float:color[3])
{
	if (!is_user_connected(id))
		return HC_CONTINUE;
	add_event(EVK_FLASHED, attacker >= 1 && attacker <= MaxClients ? attacker : 0, id, floatround((fadeHold + fadeTime) * 1000.0), alpha);
	return HC_CONTINUE;
}

// flashbang positions about 30 times a second while they fly
public fw_StartFrame()
{
	new Float:now = get_gametime();
	if (now - g_gnLast < GN_RATE)
		return FMRES_IGNORED;
	g_gnLast = now;
	new Float:o[3];
	for (new g = 0; g < GN_MAX; g++)
	{
		if (!g_gnNo[g] || g_gnPop[g] > 0.0)
			continue;
		new ent = g_gnEnt[g];
		if (ent <= 0 || !is_entity(ent))
		{
			// gone without popping (round restart): stop tracking it
			g_gnPop[g] = now;
			g_gnEnt[g] = 0;
			nade_store(g);
			continue;
		}
		get_entvar(ent, var_origin, o);
		nade_sample(g, o);
	}
	// forget flashbangs that popped long ago
	for (new g = 0; g < GN_MAX; g++)
		if (g_gnNo[g] && g_gnPop[g] > 0.0 && now - g_gnPop[g] > (g_gnKind[g] == NK_SMOKE ? SMOKE_KEEP + 2.0 : 8.0))
			g_gnNo[g] = 0;
	return FMRES_IGNORED;
}

nade_sample(g, const Float:o[3])
{
	if (g_gnN[g] >= GN_SAMPLES)
		return;
	new n = g_gnN[g]++;
	g_gnS[g][n][0] = get_gametime();
	g_gnS[g][n][1] = o[0]; g_gnS[g][n][2] = o[1]; g_gnS[g][n][3] = o[2];
}

// a finished flashbang flight goes into the round recording
nade_store(g)
{
	if (g_phase != PH_RUNNING && g_phase != PH_FREEZE)
		return;
	new Array:fr = ArrayCreate(REC_CELLS, g_gnN[g] + 1);
	new Float:f[REC_CELLS];
	for (new i = 0; i < g_gnN[g]; i++)
	{
		f[0] = (g_gnS[g][i][0] - g_roundStart) * 1000.0;
		f[1] = g_gnS[g][i][1]; f[2] = g_gnS[g][i][2]; f[3] = g_gnS[g][i][3];
		f[4] = 0.0; f[5] = 0.0; f[6] = 0.0;
		ArrayPushArray(fr, f);
	}
	new rec[4];
	rec[0] = g_gnNo[g]; rec[1] = g_gnRs[g]; rec[2] = _:fr; rec[3] = g_gnKind[g];
	ArrayPushArray(g_rNades, rec);
}

// ---------------------------------------------------------------------
// round recording
// ---------------------------------------------------------------------
rec_join(id)
{
	if (g_slotRs[id] >= 0)
		return;
	new side, team = team_of(id, side);
	if (!side)
		return;
	new steam[35];
	get_user_authid(id, steam, charsmax(steam));
	// back in the same round after a reconnect: continue their slot
	new rs = -1;
	for (new i = 0; i < RS_MAX; i++)
		if (g_rsUsed[i] && equal(g_rsSteam[i], steam)) { rs = i; break; }
	if (rs < 0)
	{
		for (new i = 0; i < RS_MAX; i++)
			if (!g_rsUsed[i]) { rs = i; break; }
		if (rs < 0)
			return;
		g_rsUsed[rs] = true;
		copy(g_rsSteam[rs], charsmax(g_rsSteam[]), steam);
		g_rsKills[rs] = 0; g_rsDeaths[rs] = 0; g_rsDeathMs[rs] = 0;
		if (g_rsFrames[rs] == Invalid_Array)
			g_rsFrames[rs] = ArrayCreate(REC_CELLS, 2048);
		else
			ArrayClear(g_rsFrames[rs]);
	}
	get_user_name(id, g_rsName[rs], charsmax(g_rsName[]));
	g_rsSide[rs] = side;
	g_rsTeam[rs] = team;
	g_slotRs[id] = rs;
	g_recLast[id] = 0.0;
}

rec_clear()
{
	for (new i = 0; i < RS_MAX; i++)
	{
		g_rsUsed[i] = false;
		if (g_rsFrames[i] != Invalid_Array)
			ArrayClear(g_rsFrames[i]);
	}
	for (new id = 1; id <= MaxClients; id++)
		g_slotRs[id] = -1;
	ArrayClear(g_rEvents);
	new rec[4];
	for (new i = 0; i < ArraySize(g_rNades); i++)
	{
		ArrayGetArray(g_rNades, i, rec);
		new Array:fr = Array:rec[2];
		ArrayDestroy(fr);
	}
	ArrayClear(g_rNades);
}

// Saves the round that just ended: one row with the players and events, then the frames.
rec_save()
{
	if (!g_db)
		return;
	new Float:now = get_gametime();
	new lengthMs = floatround((now - g_roundStart) * 1000.0);
	new freezeMs = g_freezeEnd > 0.0 ? floatround((g_freezeEnd - g_roundStart) * 1000.0) : 0;

	// players: steam|name|side|team|survive ms|kills|deaths|alive at the end  (one per line)
	static players[3200], events[11000], q[16000];
	new pl = 0, ename[80], tAlive = 0, tCount = 0;
	players[0] = 0;
	for (new rs = 0; rs < RS_MAX; rs++)
	{
		if (!g_rsUsed[rs])
			continue;
		new bool:alive = false;
		for (new id = 1; id <= MaxClients; id++)
			if (g_slotRs[id] == rs && is_user_alive(id)) { alive = true; break; }
		new surv = 0;
		if (g_rsSide[rs] == 1)
		{
			tCount++;
			if (alive) tAlive++;
			new end = g_rsDeathMs[rs] ? g_rsDeathMs[rs] : lengthMs;
			surv = max(0, end - freezeMs);
		}
		feed_text(g_rsName[rs], ename, charsmax(ename));
		if (pl < charsmax(players) - 200)
			pl += formatex(players[pl], charsmax(players) - pl, "%s%s|%s|%d|%d|%d|%d|%d|%d", pl ? "^n" : "", g_rsSteam[rs], ename, g_rsSide[rs], g_rsTeam[rs], surv, g_rsKills[rs], g_rsDeaths[rs], alive ? 1 : 0);
	}
	// events: ms|kind|actor steam|target steam|v1|v2
	new el = 0, ev[6];
	events[0] = 0;
	for (new i = 0; i < ArraySize(g_rEvents) && el < charsmax(events) - 120; i++)
	{
		ArrayGetArray(g_rEvents, i, ev);
		el += formatex(events[el], charsmax(events) - el, "%s%d|%d|%s|%s|%d|%d", el ? "^n" : "", ev[0], ev[1],
			ev[2] >= 0 ? g_rsSteam[ev[2]] : "", ev[3] >= 0 ? g_rsSteam[ev[3]] : "", ev[4], ev[5]);
	}
	new result[64];
	formatex(result, charsmax(result), "%d of %d Ts survived", tAlive, tCount);
	new HNS_TEAM:tt = hns_get_is_team_tt();
	formatex(q, charsmax(q), "REPLACE INTO kt_rec_rounds (mix_key, round_no, started, freeze_ms, length_ms, tt_team, result, players, events) VALUES (%d, %d, %d, %d, %d, %d, '%s', '%s', '%s')",
		g_mixKey, g_round, get_systime() - lengthMs / 1000, freezeMs, lengthMs, tt == HNS_TEAM_A ? 1 : 2, result, players, events);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", q);

	// frames: "ms,x,y,z,pitch,yaw,state;" (positions and angles x10), in rows of about 60 000 characters
	static data[CHUNK_CHARS + 100], fq[CHUNK_CHARS + 400];
	new Float:fr[REC_CELLS];
	for (new rs = 0; rs < RS_MAX; rs++)
	{
		if (!g_rsUsed[rs] || g_rsFrames[rs] == Invalid_Array)
			continue;
		new n = ArraySize(g_rsFrames[rs]), dl = 0, chunk = 0;
		data[0] = 0;
		for (new i = 0; i < n; i++)
		{
			ArrayGetArray(g_rsFrames[rs], i, fr);
			dl += formatex(data[dl], charsmax(data) - dl, "%d,%d,%d,%d,%d,%d,%d;",
				floatround(fr[0]), floatround(fr[1] * 10.0), floatround(fr[2] * 10.0), floatround(fr[3] * 10.0),
				floatround(fr[4] * 10.0), floatround(fr[5] * 10.0), floatround(fr[6]));
			if (dl > CHUNK_CHARS - 80 || i == n - 1)
			{
				formatex(fq, charsmax(fq), "REPLACE INTO kt_rec_frames (mix_key, round_no, steamid, chunk, data) VALUES (%d, %d, '%s', %d, '%s')",
					g_mixKey, g_round, g_rsSteam[rs], chunk++, data);
				SQL_ThreadQuery(g_tuple, "sql_Ignore", fq);
				dl = 0;
				data[0] = 0;
			}
		}
	}
	// grenade flights: saved like a player called G<number> (flashbang), S<number> (smoke) or H<number> (HE);
	// the thrower is in the throw event
	new rec[4];
	for (new k = 0; k < ArraySize(g_rNades); k++)
	{
		ArrayGetArray(g_rNades, k, rec);
		new Array:nf = Array:rec[2];
		new n = ArraySize(nf), dl = 0;
		if (!n) continue;
		data[0] = 0;
		for (new i = 0; i < n && dl < CHUNK_CHARS - 80; i++)
		{
			ArrayGetArray(nf, i, fr);
			dl += formatex(data[dl], charsmax(data) - dl, "%d,%d,%d,%d,0,0,0;", floatround(fr[0]), floatround(fr[1] * 10.0), floatround(fr[2] * 10.0), floatround(fr[3] * 10.0));
		}
		formatex(fq, charsmax(fq), "REPLACE INTO kt_rec_frames (mix_key, round_no, steamid, chunk, data) VALUES (%d, %d, '%s%d', 0, '%s')", g_mixKey, g_round, rec[3] == NK_SMOKE ? "S" : rec[3] == NK_HE ? "H" : "G", rec[0], data);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", fq);
	}
}
