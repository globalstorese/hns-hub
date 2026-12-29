/*
 * KaytosCore - connects the HNS server to the KAYTOS database.
 *
 *  - Whitelist (invite only): unknown SteamIDs are kicked with their SteamID shown.
 *  - Bans and in-game admins come from the database.
 *  - Runs admin actions sent from the KAYTOS admin page (kick, slay, ban, map, reload).
 *  - Writes the live server state and player list every 10 seconds.
 *  - Logs in-game admin commands (kick, ban, slay, slap, map) to the history.
 *  - Uploads every mix saved by HnsMatchParses (/parses) with all its rounds.
 *  - Queue mixes from the KAYTOS client: locks the server to the 10 picked players,
 *    switches to the banned-down map, puts each team on its coin-flip side and starts
 *    the mix when both captains type /ready.
 *
 * Settings: addons/amxmodx/configs/kaytos.cfg
 * Must be listed in plugins.ini ABOVE admincmd.amxx (so in-game commands can be logged).
 */

#pragma dynamic 65536

#include <amxmodx>
#include <amxmisc>
#include <sqlx>
#include <json>
#include <reapi>
#include <hns_matchsystem>
#include "kaytos_schema.inc"

#define PLUGIN  "KAYTOS Core"
#define VERSION "1.8"
#define AUTHOR  "KAYTOS"

#define TASK_CHECK    71000
#define TASK_LIVE     71100
#define TASK_POLL     71101
#define TASK_REFRESH  71102
#define TASK_MAP      71103
#define TASK_FLAGS    71104
#define TASK_RETRY    71105
#define TASK_LIVEMIX  71106
#define TASK_QPOLL    71107
#define TASK_QSTART   71108
#define TASK_QPLACE   71300   // + player id
#define TASK_QRESPAWN 71400   // + player id
#define TASK_QGRACE   71500   // + player id
#define TASK_QLEAVE   71600   // leave timers (data carries the SteamID)
#define TASK_QBONUS   71700
#define TASK_QLIFE    71800   // + player id
#define TASK_LJROUND  71900
#define TASK_LJHUD    71901

// Leaving a queue mix: 2 minutes to come back, then a ban that doubles each time
// (30 min, 1 h, 2 h ... up to 7 days) and starts over after 7 days without leaving.
#define LEAVE_GRACE      120.0
#define LEAVE_BASE_MIN   30
#define LEAVE_MAX_MIN    10080
#define LEAVE_RESET_DAYS 7

// Prize matches (Cash / Scramble from the KAYTOS site): every player types /ready, a long
// jump round decides who starts as T, and the mix is played to 15 minutes. Leaving for more
// than 5 minutes bans from prize matches (not from the server): 24 h, then doubling.
#define PRIZE_WINTIME    15.0
#define PRIZE_GRACE      300.0
#define LJ_ROUND_TIME    30
#define LJ_MIN           200.0   // shorter jumps are just hops and do not count
#define LJ_MAX           280.0   // longer is not a clean long jump (boost, bug)

#define LIVE_EVERY     10.0
#define LIVEMIX_EVERY  2.0   // live mix view (players, round clock) while a mix runs
#define POLL_EVERY     3.0
#define REFRESH_EVERY  60.0
#define QPOLL_EVERY    3.0    // queue mix check
#define QMIX_WINTIME 10.0      // minutes to survive in a queue mix (timer rules)
#define COMMAND_MAX_AGE 120   // seconds; older panel commands are skipped (except reload)

#define STEAM_LEN 35
#define FILE_LEN  48

// Every flag a-y (everything except "z" = user): having any of these counts as an admin.
#define KT_ADMIN_ANY (((1 << 26) - 1) & ~ADMIN_USER)

new g_pHost, g_pUser, g_pPass, g_pDb, g_pWhitelist;

new Handle:g_hTuple = Empty_Handle;
new bool:g_bDb;

// Lists used when players join. Loaded from the database, cached to a file.
new Trie:g_tWhite;
new Trie:g_tAdmins;
new Trie:g_tBanExp;
new Trie:g_tBanReason;
new bool:g_bListsLoaded;
new g_szCacheFile[160];

// Refresh in progress: new lists are filled here, then swapped in.
new Trie:g_tNewWhite, Trie:g_tNewAdmins, Trie:g_tNewBanExp, Trie:g_tNewBanReason;
new g_iRefreshLeft;
new bool:g_bRefreshFailed;
new bool:g_bRefreshAgain;

new bool:g_bPolling;
new g_szNextMap[64];

// Mix progress for the live card.
new g_iMixRound;
new bool:g_bRoundOpen;

// Live mix view: round clock, deaths this round, and mix totals per SteamID
// (kept by SteamID so a reconnect does not reset a player's numbers).
#define PH_NONE    0
#define PH_FREEZE  1
#define PH_RUNNING 2
#define PH_OVER    3
#define LS_KILLS   0
#define LS_DEATHS  1
#define LS_SURV    2   // Float stored as cell
new Trie:g_tLiveStats;
new g_iPhase;
new Float:g_fRunStart;          // game time the round started running (freeze time over)
new Float:g_fOverElapsed;       // round length when it ended
new Float:g_fDeathAt[MAX_PLAYERS + 1];
new g_iRoundKills[MAX_PLAYERS + 1];
new bool:g_bLiveMixShown;

// Mix upload queue.
new Array:g_aUploads;
new bool:g_bUploading;
new JSON:g_jUp = Invalid_JSON;
new g_szUpFile[FILE_LEN];
new g_iUpMatch;
new g_iUpLeft;
new bool:g_bUpFailed;
new g_szParsesDir[128];
new g_szUploadedFile[160];

// Queue mix (from the KAYTOS client). g_iQId = 0: no queue mix, server is open as usual.
new g_iQId;
new g_szQMap[64];
new g_iQTTeam;                  // queue team (1/2) that starts as T
new g_szQCap[2][STEAM_LEN];     // captains of team 1 and team 2
new Trie:g_tQTeam;              // SteamID -> queue team 1/2 (only picked players)
new Array:g_aQLeave;            // players who left a running queue mix and may still come back
new g_iQShort[3];               // queue team 1/2 -> players gone for good (banned)
new g_iQLifeTeam;               // queue team whose first T death this round gets an extra life
new bool:g_bQAutoUnpause;       // unpause once HnsMatchSystem has paused for the missing player
new Trie:g_tQSpec;              // SteamIDs that pressed Spectate in the client: spectator only
new bool:g_bQSpecPolling;
new bool:g_bQLoaded;
new bool:g_bQReady[2];
new bool:g_bQStarted;
new bool:g_bQPolling;

// Prize match (g_iQPrize > 0): the queue mix above is a Cash / Scramble match.
new g_iQPrize;
new g_szQPrizeKind[12];
new g_szQTeamName[3][32];
new g_szQPrizeText[24];
new Trie:g_tQReadyP;            // SteamID -> ready (every player readies up)
new bool:g_bLJRound;
new g_iLJLeft;
new Trie:g_tLJRound;            // SteamID -> Float best counted jump this round (one attempt)

// Long jump measuring (warm-up and the LJ round, never during a running mix).
new bool:g_bLJAir[MAX_PLAYERS + 1];
new bool:g_bLJOk[MAX_PLAYERS + 1];
new Float:g_fLJFrom[MAX_PLAYERS + 1][3];   // take-off: feet position
new Float:g_fLJPre[MAX_PLAYERS + 1];
new Float:g_fLJAirAt[MAX_PLAYERS + 1];
new Float:g_fLJGroundAt[MAX_PLAYERS + 1];
new Float:g_fLJLast[MAX_PLAYERS + 1][3];   // last frame: feet position
new Float:g_fLJLastVel[MAX_PLAYERS + 1][3];
new bool:g_bLJLastGround[MAX_PLAYERS + 1];
new bool:g_bLJMsg[MAX_PLAYERS + 1];

// Solid team colour player models (blue CT, red T), only in prize matches. They are only
// precached on a map loaded for a prize match, so normal mixes need no extra download.
new const PRIZE_CT_MODELS[4][] = { "ktb_urban", "ktb_gsg9", "ktb_sas", "ktb_gign" };
new const PRIZE_T_MODELS[4][] = { "ktr_terror", "ktr_leet", "ktr_arctic", "ktr_guerilla" };
new bool:g_bPrizeModels;
new bool:g_bPrizeTried;          // this map was loaded for a prize match (models or not): never reload again
new g_szPrizeFlag[160];

public plugin_precache() {
	new szData[128];
	get_datadir(szData, charsmax(szData));
	formatex(g_szPrizeFlag, charsmax(g_szPrizeFlag), "%s/kaytos_prize_models.txt", szData);
	if (!file_exists(g_szPrizeFlag)) {
		return;
	}
	new szLine[16], f = fopen(g_szPrizeFlag, "rt");
	if (f) {
		fgets(f, szLine, charsmax(szLine));
		fclose(f);
	}
	delete_file(g_szPrizeFlag);
	if (get_systime() - str_to_num(szLine) > 900) {
		return;   // old flag: not for this map
	}
	g_bPrizeTried = true;
	new szPath[96];
	for (new i = 0; i < 4; i++) {
		formatex(szPath, charsmax(szPath), "models/player/%s/%s.mdl", PRIZE_CT_MODELS[i], PRIZE_CT_MODELS[i]);
		if (!file_exists(szPath)) return;
		formatex(szPath, charsmax(szPath), "models/player/%s/%s.mdl", PRIZE_T_MODELS[i], PRIZE_T_MODELS[i]);
		if (!file_exists(szPath)) return;
	}
	for (new i = 0; i < 4; i++) {
		formatex(szPath, charsmax(szPath), "models/player/%s/%s.mdl", PRIZE_CT_MODELS[i], PRIZE_CT_MODELS[i]);
		precache_model(szPath);
		formatex(szPath, charsmax(szPath), "models/player/%s/%s.mdl", PRIZE_T_MODELS[i], PRIZE_T_MODELS[i]);
		precache_model(szPath);
	}
	g_bPrizeModels = true;
}

public plugin_init() {
	register_plugin(PLUGIN, VERSION, AUTHOR);

	g_pHost = create_cvar("kt_sql_host", "", FCVAR_PROTECTED, "Database host (host or host:port)");
	g_pUser = create_cvar("kt_sql_user", "", FCVAR_PROTECTED, "Database user");
	g_pPass = create_cvar("kt_sql_pass", "", FCVAR_PROTECTED, "Database password");
	g_pDb = create_cvar("kt_sql_db", "", FCVAR_PROTECTED, "Database name");
	g_pWhitelist = create_cvar("kt_whitelist", "1", FCVAR_NONE, "1: only whitelisted players and admins may join", true, 0.0, true, 1.0);

	// In-game admin commands: logged to history before admincmd.amxx handles them.
	register_concmd("amx_kick", "hookAdminCmd");
	register_concmd("amx_ban", "hookAdminCmd");
	register_concmd("amx_banip", "hookAdminCmd");
	register_concmd("amx_slay", "hookAdminCmd");
	register_concmd("amx_slap", "hookAdminCmd");
	register_concmd("amx_map", "hookAdminCmd");

	// Queue mix: captains start it, teams are fixed by the picks.
	register_clcmd("say /ready", "cmdQReady");
	register_clcmd("say .ready", "cmdQReady");
	register_clcmd("say_team /ready", "cmdQReady");
	register_clcmd("say /unready", "cmdQUnready");
	register_clcmd("say .unready", "cmdQUnready");
	register_clcmd("say /qmix", "cmdQInfo");
	register_clcmd("say /lj", "cmdLJToggle");
	register_clcmd("say /ljtop", "cmdLJTop");
	register_clcmd("say /mylj", "cmdLJMine");
	register_clcmd("jointeam", "cmdQTeamBlock");
	register_clcmd("chooseteam", "cmdQTeamBlock");

	register_srvcmd("kt_status", "cmdStatus");
	register_srvcmd("kt_reload", "cmdReload");
	register_srvcmd("kt_setupcode", "cmdSetupCode");

	g_tWhite = TrieCreate();
	g_tAdmins = TrieCreate();
	g_tBanExp = TrieCreate();
	g_tBanReason = TrieCreate();

	g_aUploads = ArrayCreate(FILE_LEN);
	g_tLiveStats = TrieCreate();
	g_tQTeam = TrieCreate();
	g_tQSpec = TrieCreate();
	g_aQLeave = ArrayCreate(STEAM_LEN + 32);
	g_tQReadyP = TrieCreate();
	g_tLJRound = TrieCreate();
	RegisterHookChain(RG_CBasePlayer_PostThink, "OnLJThink", true);
	RegisterHookChain(RG_CBasePlayer_Spawn, "OnPrizeSpawn", true);
	RegisterHookChain(RG_CBasePlayer_TakeDamage, "OnLJDamage", false);
	RegisterHookChain(RG_CBasePlayer_Killed, "OnQKilled", true);

	RegisterHookChain(RG_CBasePlayer_Killed, "OnPlayerKilledLive", true);

	new szData[128];
	get_datadir(szData, charsmax(szData));
	formatex(g_szCacheFile, charsmax(g_szCacheFile), "%s/kaytos_cache.txt", szData);
	formatex(g_szParsesDir, charsmax(g_szParsesDir), "%s/hns_parses", szData);
	formatex(g_szUploadedFile, charsmax(g_szUploadedFile), "%s/kaytos_uploaded.txt", szData);

	// Use the last known lists right away, so the whitelist works from the first second.
	load_cache();
}

public plugin_cfg() {
	new szCfg[128];
	get_configsdir(szCfg, charsmax(szCfg));
	server_cmd("exec %s/kaytos.cfg", szCfg);
	server_exec();
	set_task(1.0, "taskDbStart");
}

public plugin_end() {
	if (g_hTuple != Empty_Handle) {
		SQL_FreeHandle(g_hTuple);
	}
	if (g_jUp != Invalid_JSON) {
		json_free(g_jUp);
	}
}

/* ------------------------------------------------------------------ */
/* Database start                                                      */
/* ------------------------------------------------------------------ */

public taskDbStart() {
	new szHost[64], szUser[64], szPass[64], szDb[64];
	get_pcvar_string(g_pHost, szHost, charsmax(szHost));
	get_pcvar_string(g_pUser, szUser, charsmax(szUser));
	get_pcvar_string(g_pPass, szPass, charsmax(szPass));
	get_pcvar_string(g_pDb, szDb, charsmax(szDb));

	if (!szHost[0] || !szUser[0] || !szDb[0]) {
		log_amx("Database is not set in configs/kaytos.cfg - running from the cached lists only.");
		return;
	}

	g_hTuple = SQL_MakeDbTuple(szHost, szUser, szPass, szDb, 10);
	SQL_SetCharset(g_hTuple, "utf8mb4");
	g_bDb = true;

	// Create the tables if they do not exist yet (queries run in order).
	for (new i = 0; i < sizeof(KT_SCHEMA); i++) {
		SQL_ThreadQuery(g_hTuple, "qhSchema", KT_SCHEMA[i]);
	}

	refresh_lists();
	sync_maps();
	queue_unsent_mixes();
	show_setup_code();

	set_task(LIVE_EVERY, "taskLive", TASK_LIVE, .flags = "b");
	set_task(LIVEMIX_EVERY, "taskLiveMix", TASK_LIVEMIX, .flags = "b");
	set_task(POLL_EVERY, "taskPoll", TASK_POLL, .flags = "b");
	set_task(REFRESH_EVERY, "taskRefresh", TASK_REFRESH, .flags = "b");
	set_task(QPOLL_EVERY, "taskQPoll", TASK_QPOLL, .flags = "b");
	set_task(2.0, "taskLive");
	set_task(1.5, "taskQPoll");
}

public qhSchema(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (failstate != TQUERY_SUCCESS) {
		log_amx("Could not create a table: %s", error);
	}
}

public qhIgnore(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (failstate != TQUERY_SUCCESS) {
		log_amx("Database error: %s", error);
	}
}

/* ------------------------------------------------------------------ */
/* Whitelist, admins and bans                                          */
/* ------------------------------------------------------------------ */

public taskRefresh() {
	refresh_lists();
}

refresh_lists() {
	if (!g_bDb) {
		return;
	}
	if (g_iRefreshLeft > 0) {
		g_bRefreshAgain = true;
		return;
	}

	g_tNewWhite = TrieCreate();
	g_tNewAdmins = TrieCreate();
	g_tNewBanExp = TrieCreate();
	g_tNewBanReason = TrieCreate();
	g_iRefreshLeft = 3;
	g_bRefreshFailed = false;

	new data[1];
	data[0] = 1;
	SQL_ThreadQuery(g_hTuple, "qhList", "SELECT steamid FROM kt_whitelist", data, sizeof(data));
	data[0] = 2;
	SQL_ThreadQuery(g_hTuple, "qhList", "SELECT steamid, flags FROM kt_admins", data, sizeof(data));
	data[0] = 3;
	SQL_ThreadQuery(g_hTuple, "qhList", "SELECT steamid, expires, reason FROM kt_bans WHERE active = 1 AND (expires = 0 OR expires > UNIX_TIMESTAMP())", data, sizeof(data));
}

public qhList(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (failstate != TQUERY_SUCCESS) {
		log_amx("Could not load lists: %s", error);
		g_bRefreshFailed = true;
	} else {
		new szSteam[STEAM_LEN], szText[130];
		while (SQL_MoreResults(query)) {
			SQL_ReadResult(query, 0, szSteam, charsmax(szSteam));
			switch (data[0]) {
				case 1: TrieSetCell(g_tNewWhite, szSteam, 1);
				case 2: {
					SQL_ReadResult(query, 1, szText, charsmax(szText));
					TrieSetString(g_tNewAdmins, szSteam, szText);
				}
				case 3: {
					TrieSetCell(g_tNewBanExp, szSteam, SQL_ReadResult(query, 1));
					SQL_ReadResult(query, 2, szText, charsmax(szText));
					TrieSetString(g_tNewBanReason, szSteam, szText);
				}
			}
			SQL_NextRow(query);
		}
	}

	if (--g_iRefreshLeft > 0) {
		return;
	}

	if (g_bRefreshFailed) {
		TrieDestroy(g_tNewWhite);
		TrieDestroy(g_tNewAdmins);
		TrieDestroy(g_tNewBanExp);
		TrieDestroy(g_tNewBanReason);
	} else {
		TrieDestroy(g_tWhite);
		TrieDestroy(g_tAdmins);
		TrieDestroy(g_tBanExp);
		TrieDestroy(g_tBanReason);
		g_tWhite = g_tNewWhite;
		g_tAdmins = g_tNewAdmins;
		g_tBanExp = g_tNewBanExp;
		g_tBanReason = g_tNewBanReason;
		g_bListsLoaded = true;
		save_cache();
		set_task(0.5, "taskApplyAllFlags", TASK_FLAGS);
		check_online_bans();
	}

	if (g_bRefreshAgain) {
		g_bRefreshAgain = false;
		refresh_lists();
	}
}

save_cache() {
	new f = fopen(g_szCacheFile, "wt");
	if (!f) {
		return;
	}
	new TrieIter:it, szKey[STEAM_LEN], szText[130], iExp;

	it = TrieIterCreate(g_tWhite);
	while (!TrieIterEnded(it)) {
		TrieIterGetKey(it, szKey, charsmax(szKey));
		fprintf(f, "w %s^n", szKey);
		TrieIterNext(it);
	}
	TrieIterDestroy(it);

	it = TrieIterCreate(g_tAdmins);
	while (!TrieIterEnded(it)) {
		TrieIterGetKey(it, szKey, charsmax(szKey));
		TrieIterGetString(it, szText, charsmax(szText));
		fprintf(f, "a %s %s^n", szKey, szText);
		TrieIterNext(it);
	}
	TrieIterDestroy(it);

	it = TrieIterCreate(g_tBanExp);
	while (!TrieIterEnded(it)) {
		TrieIterGetKey(it, szKey, charsmax(szKey));
		TrieIterGetCell(it, iExp);
		szText[0] = EOS;
		TrieGetString(g_tBanReason, szKey, szText, charsmax(szText));
		fprintf(f, "b %s %d %s^n", szKey, iExp, szText);
		TrieIterNext(it);
	}
	TrieIterDestroy(it);

	fclose(f);
}

load_cache() {
	new f = fopen(g_szCacheFile, "rt");
	if (!f) {
		return;
	}
	new szLine[256], szType[4], szSteam[STEAM_LEN], szRest[200], szExp[16];
	while (fgets(f, szLine, charsmax(szLine))) {
		trim(szLine);
		if (!szLine[0]) continue;
		strtok2(szLine, szType, charsmax(szType), szRest, charsmax(szRest), ' ');
		strtok2(szRest, szSteam, charsmax(szSteam), szRest, charsmax(szRest), ' ');
		switch (szType[0]) {
			case 'w': TrieSetCell(g_tWhite, szSteam, 1);
			case 'a': TrieSetString(g_tAdmins, szSteam, szRest);
			case 'b': {
				strtok2(szRest, szExp, charsmax(szExp), szRest, charsmax(szRest), ' ');
				TrieSetCell(g_tBanExp, szSteam, str_to_num(szExp));
				TrieSetString(g_tBanReason, szSteam, szRest);
			}
		}
	}
	fclose(f);
	g_bListsLoaded = true;
}

public client_authorized(id) {
	if (is_user_bot(id) || is_user_hltv(id)) {
		return;
	}
	// Short delay so admin.amxx has given users.ini admins their flags first.
	remove_task(TASK_CHECK + id);
	set_task(0.3, "taskCheckPlayer", TASK_CHECK + id);
}

public taskCheckPlayer(taskid) {
	new id = taskid - TASK_CHECK;
	if (!is_user_connected(id) && !is_user_connecting(id)) {
		return;
	}

	new szSteam[STEAM_LEN];
	get_user_authid(id, szSteam, charsmax(szSteam));

	if (is_banned(szSteam)) {
		new szReason[130], szMsg[192];
		TrieGetString(g_tBanReason, szSteam, szReason, charsmax(szReason));
		formatex(szMsg, charsmax(szMsg), "You are banned from this server%s%s", szReason[0] ? ": " : "", szReason);
		kick_player(id, szMsg);
		return;
	}

	apply_db_flags(id);

	// Queue mix running: only the picked players (and admins, to watch) may join.
	if (g_iQId && g_bQLoaded) {
		if (TrieKeyExists(g_tQTeam, szSteam)) {
			return;
		}
		if (TrieKeyExists(g_tQSpec, szSteam)) {
			q_to_spec(id, true);
			return;
		}
		if (!TrieKeyExists(g_tAdmins, szSteam) && !(get_user_flags(id) & KT_ADMIN_ANY)) {
			// Someone who just pressed Spectate may not be on our list yet: look again in a few seconds.
			q_to_spec(id, false);
			remove_task(TASK_QGRACE + id);
			set_task(QPOLL_EVERY + 2.5, "taskQGrace", TASK_QGRACE + id);
			return;
		}
	}

	if (get_pcvar_num(g_pWhitelist) && g_bListsLoaded
		&& !TrieKeyExists(g_tWhite, szSteam)
		&& !TrieKeyExists(g_tAdmins, szSteam)
		&& !(get_user_flags(id) & KT_ADMIN_ANY)) {
		new szMsg[160];
		formatex(szMsg, charsmax(szMsg), "This server is invite only. Ask an admin to add your SteamID: %s", szSteam);
		kick_player(id, szMsg);
	}
}

bool:is_banned(const szSteam[]) {
	new iExp;
	if (!TrieGetCell(g_tBanExp, szSteam, iExp)) {
		return false;
	}
	return iExp == 0 || iExp > get_systime();
}

check_online_bans() {
	new szSteam[STEAM_LEN];
	for (new id = 1; id <= MaxClients; id++) {
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id)) continue;
		get_user_authid(id, szSteam, charsmax(szSteam));
		if (is_banned(szSteam)) {
			new szReason[130], szMsg[192];
			TrieGetString(g_tBanReason, szSteam, szReason, charsmax(szReason));
			formatex(szMsg, charsmax(szMsg), "You are banned from this server%s%s", szReason[0] ? ": " : "", szReason);
			kick_player(id, szMsg);
		}
	}
}

apply_db_flags(id) {
	new szSteam[STEAM_LEN], szFlags[32];
	get_user_authid(id, szSteam, charsmax(szSteam));
	if (TrieGetString(g_tAdmins, szSteam, szFlags, charsmax(szFlags)) && szFlags[0]) {
		set_user_flags(id, read_flags(szFlags));
		remove_user_flags(id, ADMIN_USER);
	}
}

public taskApplyAllFlags() {
	for (new id = 1; id <= MaxClients; id++) {
		if (is_user_connected(id) && !is_user_bot(id) && !is_user_hltv(id)) {
			apply_db_flags(id);
		}
	}
}

/* ------------------------------------------------------------------ */
/* Players and live state                                              */
/* ------------------------------------------------------------------ */

public client_putinserver(id) {
	g_bLJMsg[id] = true;
	g_bLJAir[id] = false;
	g_fDeathAt[id] = 0.0;
	g_iRoundKills[id] = 0;
	if (g_iQId && !is_user_bot(id) && !is_user_hltv(id)) {
		remove_task(TASK_QPLACE + id);
		set_task(2.0, "taskQPlace", TASK_QPLACE + id);
	}
	if (!g_bDb || is_user_bot(id) || is_user_hltv(id)) {
		return;
	}
	new szSteam[STEAM_LEN], szName[MAX_NAME_LENGTH], szE[2][80], szQ[400];
	get_user_authid(id, szSteam, charsmax(szSteam));
	get_user_name(id, szName, charsmax(szName));
	if (!valid_steam(szSteam)) {
		return;
	}
	sql_escape(szSteam, szE[0], charsmax(szE[]));
	sql_escape(szName, szE[1], charsmax(szE[]));
	new t = get_systime();
	formatex(szQ, charsmax(szQ),
		"INSERT INTO kt_players (steamid, name, first_seen, last_seen) VALUES ('%s', '%s', %d, %d) ON DUPLICATE KEY UPDATE name = VALUES(name), last_seen = VALUES(last_seen)",
		szE[0], szE[1], t, t);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

public client_disconnected(id) {
	remove_task(TASK_CHECK + id);
	remove_task(TASK_QGRACE + id);
	remove_task(TASK_QPLACE + id);
	remove_task(TASK_QRESPAWN + id);
	if (!g_bDb || is_user_bot(id) || is_user_hltv(id)) {
		return;
	}
	new szSteam[STEAM_LEN], szE[80], szQ[200];
	get_user_authid(id, szSteam, charsmax(szSteam));
	if (!valid_steam(szSteam)) {
		return;
	}
	sql_escape(szSteam, szE, charsmax(szE));
	formatex(szQ, charsmax(szQ), "UPDATE kt_players SET last_seen = %d WHERE steamid = '%s'", get_systime(), szE);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

public hns_match_started() {
	g_iMixRound = 1;
	g_bRoundOpen = false;
	live_mix_start();
	if (g_iQId && !g_bQStarted) {
		g_bQStarted = true;
		q_set_state("playing", "");
	}
}

public hns_round_start() {
	if (hns_get_mode() == MODE_MIX && hns_get_state() == STATE_ENABLED) {
		g_bRoundOpen = true;
	}
	live_round_reset(PH_FREEZE);
}

public hns_round_freezeend() {
	if (!mix_running()) return;
	q_round_bonus();
	live_round_reset(PH_RUNNING);
	g_fRunStart = get_gametime();
	live_event("round_start", 0, 0, "");
	set_task(0.2, "taskLiveMix");
	set_task(0.3, "taskLive");
}

public hns_match_reset_round() {
	g_bRoundOpen = false;
	live_round_reset(PH_FREEZE);
}

public hns_round_end() {
	live_round_end();
	if (g_bRoundOpen && hns_get_mode() == MODE_MIX && hns_get_state() == STATE_ENABLED) {
		g_iMixRound++;
	}
	g_bRoundOpen = false;
}

public hns_match_finished(iWinTeam) {
	// iWinTeam is the winning side: 1 T, 2 CT. Not the clocks: a team that gives up loses, also when its clock was ahead.
	new bool:bA = (iWinTeam == 1) == (hns_get_is_team_tt() == HNS_TEAM_A);
	live_mix_end(bA ? "Team A won" : "Team B won");
	g_iMixRound = 0;
	if (g_iQId && g_bQStarted && g_iQPrize) {
		// Team A in HnsMatchSystem is the team that started as T.
		new iWin = bA ? g_iQTTeam : 3 - g_iQTTeam;
		q_prize_finish(iWin);
		q_clear("The prize match is over - thanks for playing! The server is open again.");
	} else if (g_iQId && g_bQStarted) {
		q_set_state("done", bA == (g_iQTTeam == 1) ? "Team A won" : "Team B won");   // A and B as the captains picked them
		q_clear("The queue mix is over - thanks for playing! The server is open again.");
	}
}

public hns_match_canceled() {
	// A stopped mix bans nobody who was still on the clock.
	ArrayClear(g_aQLeave);
	remove_task(TASK_QLEAVE);
	live_mix_end("Cancelled");
	g_iMixRound = 0;
	if (g_iQId && g_bQStarted) {
		q_set_state("canceled", "The mix was stopped in game");
		q_clear("The queue mix was stopped. The server is open again.");
	}
}

public taskLive() {
	if (!g_bDb) {
		return;
	}
	new t = get_systime();
	new szHost[64], szMap[64], szE[2][140];
	static szQ[8192];

	get_cvar_string("hostname", szHost, charsmax(szHost));
	get_mapname(szMap, charsmax(szMap));
	sql_escape(szHost, szE[0], charsmax(szE[]));
	sql_escape(szMap, szE[1], charsmax(szE[]));

	new bool:bMix = hns_get_mode() == MODE_MIX && hns_get_status() == MATCH_STARTED;
	new MATCH_RULES:rules = hns_get_rules();
	new iRounds = (bMix && rules == RULES_MR) ? get_cvar_num("hns_rounds") * 2 : 0;

	formatex(szQ, charsmax(szQ),
		"REPLACE INTO kt_live (id, updated, hostname, map, players, max_players, mix_active, mix_round, mix_rounds, rules, score_a, score_b) VALUES (1, %d, '%s', '%s', %d, %d, %d, %d, %d, %d, %.1f, %.1f)",
		t, szE[0], szE[1], get_playersnum(), MaxClients, bMix ? 1 : 0, bMix ? max(g_iMixRound, 1) : 0, iRounds, _:rules,
		bMix ? hns_get_score_a() : 0.0, bMix ? hns_get_score_b() : 0.0);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);

	// Current players: write fresh rows, then drop rows that were not refreshed.
	new HNS_TEAM:ttTeam = hns_get_is_team_tt();
	new iLen = formatex(szQ, charsmax(szQ), "REPLACE INTO kt_live_players (steamid, userid, name, team, updated) VALUES ");
	new iRows;
	new szSteam[STEAM_LEN], szName[MAX_NAME_LENGTH], szES[80], szEN[140];
	for (new id = 1; id <= MaxClients; id++) {
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id)) continue;
		get_user_authid(id, szSteam, charsmax(szSteam));
		if (!valid_steam(szSteam)) continue;
		get_user_name(id, szName, charsmax(szName));
		sql_escape(szSteam, szES, charsmax(szES));
		sql_escape(szName, szEN, charsmax(szEN));

		new TeamName:side = TeamName:get_member(id, m_iTeam);
		new team = 0;
		if (side == TEAM_TERRORIST) team = (ttTeam == HNS_TEAM_A) ? 1 : 2;
		else if (side == TEAM_CT) team = (ttTeam == HNS_TEAM_A) ? 2 : 1;

		iLen += formatex(szQ[iLen], charsmax(szQ) - iLen, "%s('%s', %d, '%s', %d, %d)", iRows ? ", " : "", szES, get_user_userid(id), szEN, team, t);
		iRows++;
	}
	if (iRows) {
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	}
	formatex(szQ, charsmax(szQ), "DELETE FROM kt_live_players WHERE updated < %d", t);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

// Maps the admin page may switch to: everything in hns-maps.ini.
sync_maps() {
	new szFile[160];
	get_configsdir(szFile, charsmax(szFile));
	add(szFile, charsmax(szFile), "/mixsystem/hns-maps.ini");
	new f = fopen(szFile, "rt");
	if (!f) {
		return;
	}
	static szQ[8192];
	new iLen = formatex(szQ, charsmax(szQ), "INSERT IGNORE INTO kt_maps (name, category) VALUES ");
	new iRows;
	new szLine[160], szMap[64], szCat[32], szE[2][140];
	while (fgets(f, szLine, charsmax(szLine))) {
		trim(szLine);
		if (!szLine[0] || szLine[0] == ';' || szLine[0] == '/') continue;
		if (szLine[0] == '[') {
			copyc(szCat, charsmax(szCat), szLine[1], ']');
			continue;
		}
		parse(szLine, szMap, charsmax(szMap));
		if (!szMap[0] || !is_map_valid(szMap)) continue;
		sql_escape(szMap, szE[0], charsmax(szE[]));
		sql_escape(szCat, szE[1], charsmax(szE[]));
		if (iLen > charsmax(szQ) - 300) break;
		iLen += formatex(szQ[iLen], charsmax(szQ) - iLen, "%s('%s', '%s')", iRows ? ", " : "", szE[0], szE[1]);
		iRows++;
	}
	fclose(f);

	SQL_ThreadQuery(g_hTuple, "qhIgnore", "DELETE FROM kt_maps");
	if (iRows) {
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	}
}

/* ------------------------------------------------------------------ */
/* Queue mixes from the KAYTOS client                                  */
/* ------------------------------------------------------------------ */

public taskQPoll() {
	if (!g_bDb || g_bQPolling) {
		return;
	}
	g_bQPolling = true;
	SQL_ThreadQuery(g_hTuple, "qhQMatch",
		"SELECT id, state, map, t_team, cap_a, cap_b, note FROM kt_qmatch WHERE state IN ('server', 'playing') ORDER BY id DESC LIMIT 1");
}

public qhQMatch(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	g_bQPolling = false;
	if (failstate != TQUERY_SUCCESS) {
		log_amx("Could not read the queue mix: %s", error);
		return;   // keep whatever we have
	}
	if (!SQL_NumResults(query)) {
		if (g_iQId) {
			q_clear("The queue mix was canceled. The server is open again.");
		}
		return;
	}
	new iId = SQL_ReadResult(query, 0);
	new szState[12];
	SQL_ReadResult(query, 1, szState, charsmax(szState));
	if (iId == g_iQId) {
		if (g_bQLoaded) {
			q_load_spec();
		}
		return;
	}

	// A new queue mix: load its players.
	g_iQId = iId;
	g_bQLoaded = false;
	g_bQReady[0] = g_bQReady[1] = false;
	g_bQStarted = false;
	SQL_ReadResult(query, 2, g_szQMap, charsmax(g_szQMap));
	g_iQTTeam = SQL_ReadResult(query, 3);
	SQL_ReadResult(query, 4, g_szQCap[0], charsmax(g_szQCap[]));
	SQL_ReadResult(query, 5, g_szQCap[1], charsmax(g_szQCap[]));
	// The site marks prize matches in the note: "Cash match #12" / "Scramble money match #12".
	new szNote[130];
	SQL_ReadResult(query, 6, szNote, charsmax(szNote));
	q_prize_from_note(szNote);

	new szQ[160], d[1];
	d[0] = iId;
	formatex(szQ, charsmax(szQ), "SELECT steamid, team FROM kt_qmatch_players WHERE match_id = %d", iId);
	SQL_ThreadQuery(g_hTuple, "qhQRoster", szQ, d, sizeof(d));
}

public qhQRoster(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (data[0] != g_iQId) {
		return;
	}
	if (failstate != TQUERY_SUCCESS) {
		log_amx("Could not read the queue mix players: %s", error);
		g_iQId = 0;   // try again on the next poll
		return;
	}
	TrieClear(g_tQTeam);
	new szSteam[STEAM_LEN];
	while (SQL_MoreResults(query)) {
		SQL_ReadResult(query, 0, szSteam, charsmax(szSteam));
		TrieSetCell(g_tQTeam, szSteam, SQL_ReadResult(query, 1));
		SQL_NextRow(query);
	}
	g_bQLoaded = true;
	q_load_spec();

	new szMap[64];
	get_mapname(szMap, charsmax(szMap));
	// A prize match needs the team colour models: they load with the map, so reload it once.
	if (g_iQPrize && !g_bPrizeModels && !g_bPrizeTried) {
		new f = fopen(g_szPrizeFlag, "wt");
		if (f) {
			fprintf(f, "%d", get_systime());
			fclose(f);
		}
		new szNext[64];
		copy(szNext, charsmax(szNext), g_szQMap[0] && is_map_valid(g_szQMap) ? g_szQMap : szMap);
		copy(g_szNextMap, charsmax(g_szNextMap), szNext);
		chat_all("^4Prize match^1 is ready: loading ^3%s^1 with the ^4blue^1 / ^3red^1 team models in 5 seconds.", szNext);
		remove_task(TASK_MAP);
		set_task(5.0, "taskChangeMap", TASK_MAP);
		return;
	}
	if (g_szQMap[0] && !equali(szMap, g_szQMap)) {
		if (is_map_valid(g_szQMap)) {
			copy(g_szNextMap, charsmax(g_szNextMap), g_szQMap);
			chat_all("Queue mix ^3#%d^1 is ready: changing map to ^3%s^1 in 5 seconds.", g_iQId, g_szQMap);
			remove_task(TASK_MAP);
			set_task(5.0, "taskChangeMap", TASK_MAP);
		} else {
			log_amx("Queue mix #%d: map %s is not on the server.", g_iQId, g_szQMap);
			chat_all("Queue mix ^3#%d^1: map ^3%s^1 is missing on the server - ask an admin.", g_iQId, g_szQMap);
		}
		return;
	}
	log_amx("Queue mix #%d loaded on %s.", g_iQId, szMap);
	q_enforce_all();
	if (g_iQPrize) {
		q_prize_load_info();
		chat_all("^4Prize match^1 on ^3%s^1. Everyone types ^3/ready^1 - then a ^4long jump round^1 decides who starts as T.", szMap);
	} else {
		chat_all("Queue mix ^3#%d^1 on ^3%s^1. Captains: type ^3/ready^1 when everyone is here.", g_iQId, szMap);
	}
}

// Kick players who were not picked (admins may stay to watch) and put the picked ones on their side.
q_enforce_all() {
	new szSteam[STEAM_LEN];
	for (new id = 1; id <= MaxClients; id++) {
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id)) continue;
		get_user_authid(id, szSteam, charsmax(szSteam));
		if (TrieKeyExists(g_tQTeam, szSteam)) {
			q_place(id);
		} else if (TrieKeyExists(g_tQSpec, szSteam)) {
			q_to_spec(id, true);
		} else if (!TrieKeyExists(g_tAdmins, szSteam) && !(get_user_flags(id) & KT_ADMIN_ANY)) {
			kick_player(id, "A KAYTOS queue mix is starting. Only the picked players can stay - to watch, press Spectate on the Live page of the KAYTOS client.");
		} else if (TeamName:get_member(id, m_iTeam) == TEAM_TERRORIST || TeamName:get_member(id, m_iTeam) == TEAM_CT) {
			rg_join_team(id, TEAM_SPECTATOR);
			client_print_color(id, print_team_default, "^4[KAYTOS]^1 A queue mix is on - you watch as an admin.");
		}
	}
}

TeamName:q_side(id) {
	new szSteam[STEAM_LEN], iTeam;
	get_user_authid(id, szSteam, charsmax(szSteam));
	if (!TrieGetCell(g_tQTeam, szSteam, iTeam) || !iTeam) {
		return TEAM_UNASSIGNED;
	}
	return iTeam == g_iQTTeam ? TEAM_TERRORIST : TEAM_CT;
}

// Before the mix starts, a picked player is always on his team's side.
q_place(id) {
	if (!g_iQId || !g_bQLoaded || g_bQStarted || !is_user_connected(id)) {
		return;
	}
	new TeamName:side = q_side(id);
	if (side == TEAM_UNASSIGNED) {
		return;
	}
	if (TeamName:get_member(id, m_iTeam) != side) {
		rg_join_team(id, side);
	}
	if (!is_user_alive(id)) {
		remove_task(TASK_QRESPAWN + id);
		set_task(0.3, "taskQRespawn", TASK_QRESPAWN + id);
	}
}

public taskQRespawn(taskid) {
	new id = taskid - TASK_QRESPAWN;
	if (is_user_connected(id) && !is_user_alive(id)) {
		new TeamName:t = TeamName:get_member(id, m_iTeam);
		if (t == TEAM_TERRORIST || t == TEAM_CT) {
			rg_round_respawn(id);
		}
	}
}

public taskQPlace(taskid) {
	new id = taskid - TASK_QPLACE;
	if (!is_user_connected(id) || !g_iQId) {
		return;
	}
	q_place(id);
	if (g_iQPrize && q_side(id) != TEAM_UNASSIGNED) {
		q_prize_here(id);
	}
	if (g_iQPrize && !g_bQStarted && q_side(id) != TEAM_UNASSIGNED) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 Prize match: type ^3/ready^1. When all 10 are ready, everyone does ^4one long jump^1 - best LJ team starts as T.");
	} else if (!g_bQStarted && q_side(id) != TEAM_UNASSIGNED) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 Queue mix ^3#%d^1: you play on the %s side first. Captains start with ^3/ready^1.",
			g_iQId, q_side(id) == TEAM_TERRORIST ? "T" : "CT");
	}
}

public cmdQTeamBlock(id) {
	if (g_iQId && g_bQLoaded && q_is_spec(id)) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 You joined this mix as a spectator, so you stay in Spectator.");
		q_to_spec(id, false);
		return PLUGIN_HANDLED;
	}
	if (!g_iQId || !g_bQLoaded || g_bQStarted) {
		return PLUGIN_CONTINUE;
	}
	if (q_side(id) != TEAM_UNASSIGNED) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 Your team is set by the queue mix.");
		q_place(id);
		return PLUGIN_HANDLED;
	}
	return PLUGIN_CONTINUE;
}

q_captain(id) {
	new szSteam[STEAM_LEN];
	get_user_authid(id, szSteam, charsmax(szSteam));
	if (equal(szSteam, g_szQCap[0])) return 0;
	if (equal(szSteam, g_szQCap[1])) return 1;
	return -1;
}

q_missing(szOut[], iLen) {
	new iMissing, szSteam[STEAM_LEN], TrieIter:it = TrieIterCreate(g_tQTeam);
	while (!TrieIterEnded(it)) {
		TrieIterGetKey(it, szSteam, charsmax(szSteam));
		if (!find_by_steam(szSteam)) iMissing++;
		TrieIterNext(it);
	}
	TrieIterDestroy(it);
	formatex(szOut, iLen, "%d", iMissing);
	return iMissing;
}

public cmdQReady(id) {
	if (!g_iQId || !g_bQLoaded) {
		return PLUGIN_CONTINUE;
	}
	if (g_bQStarted) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 The mix is already running.");
		return PLUGIN_CONTINUE;
	}
	if (g_iQPrize) {
		q_prize_ready(id, true);
		return PLUGIN_CONTINUE;
	}
	new c = q_captain(id);
	if (c < 0) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 Only the two captains can type /ready.");
		return PLUGIN_CONTINUE;
	}
	if (g_bQReady[c]) {
		return PLUGIN_CONTINUE;
	}
	g_bQReady[c] = true;
	q_save_ready();
	new szMiss[8], szExtra[96];
	new iMissing = q_missing(szMiss, charsmax(szMiss));
	if (g_bQReady[0] && g_bQReady[1]) {
		if (iMissing) formatex(szExtra, charsmax(szExtra), " (^3%d^1 picked player%s not here)", iMissing, iMissing == 1 ? " is" : "s are");
		chat_all("Both captains are ready - the mix starts in ^33^1 seconds!%s", szExtra);
		remove_task(TASK_QSTART);
		set_task(3.0, "taskQStart", TASK_QSTART);
	} else {
		if (iMissing) formatex(szExtra, charsmax(szExtra), " ^3%d^1 player%s still missing.", iMissing, iMissing == 1 ? "" : "s");
		chat_all("Captain ^3%n^1 is ready. Waiting for the other captain.%s", id, szExtra);
	}
	return PLUGIN_CONTINUE;
}

public cmdQUnready(id) {
	if (!g_iQId || g_bQStarted) {
		return PLUGIN_CONTINUE;
	}
	if (g_iQPrize) {
		q_prize_ready(id, false);
		return PLUGIN_CONTINUE;
	}
	new c = q_captain(id);
	if (c >= 0 && g_bQReady[c]) {
		g_bQReady[c] = false;
		remove_task(TASK_QSTART);
		q_save_ready();
		chat_all("Captain ^3%n^1 is no longer ready.", id);
	}
	return PLUGIN_CONTINUE;
}

public cmdQInfo(id) {
	if (!g_iQId) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 No queue mix right now.");
	} else {
		new szMiss[8];
		q_missing(szMiss, charsmax(szMiss));
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 Queue mix ^3#%d^1 · captains ready: %d/2 · missing players: %s", g_iQId, _:g_bQReady[0] + _:g_bQReady[1], szMiss);
	}
	return PLUGIN_HANDLED;
}

public taskQStart() {
	if (!g_iQId || g_bQStarted || !g_bQReady[0] || !g_bQReady[1]) {
		return;
	}
	// Everyone on the right side, then start the mix through HnsMatchSystem's own start
	// (as if a watcher typed /start), so pauses, stats and /parses work as always.
	for (new id = 1; id <= MaxClients; id++) {
		if (is_user_connected(id) && !is_user_bot(id) && !is_user_hltv(id)) q_place(id);
	}
	new starter;
	for (new c = 0; c < 2 && !starter; c++) starter = find_by_steam(g_szQCap[c]);
	for (new id = 1; id <= MaxClients && !starter && g_iQPrize; id++) {
		if (is_user_connected(id) && q_side(id) != TEAM_UNASSIGNED) starter = id;
	}
	if (!starter) {
		chat_all("No captain is on the server - the mix cannot start.");
		g_bQReady[0] = g_bQReady[1] = false;
		q_save_ready();
		return;
	}
	new iOld = get_user_flags(starter);
	set_user_flags(starter, iOld | hns_get_flag_watcher());
	// Queue mixes are always a timer mix: the team that survives QMIX_WINTIME minutes as T in total wins.
	set_cvar_float("hns_wintime", g_iQPrize ? PRIZE_WINTIME : QMIX_WINTIME);
	if (hns_get_rules() != RULES_TIMER && callfunc_begin("cmdWintimeMode", "HnsMatchSystem.amxx") == 1) {
		callfunc_push_int(starter);
		callfunc_end();
	}
	if (callfunc_begin("cmdStartMatch", "HnsMatchSystem.amxx") == 1) {
		callfunc_push_int(starter);
		callfunc_end();
	} else {
		log_amx("Queue mix: could not call HnsMatchSystem cmdStartMatch.");
	}
	remove_user_flags(starter, ~iOld);   // back to exactly the flags he had
	if (!g_bQStarted && hns_get_status() == MATCH_STARTED) {
		g_bQStarted = true;
		q_set_state("playing", "");
	}
}

q_save_ready() {
	if (!g_bDb || !g_iQId) return;
	new szQ[160];
	formatex(szQ, charsmax(szQ), "UPDATE kt_qmatch SET ready_a = %d, ready_b = %d, updated = %d WHERE id = %d",
		_:g_bQReady[0], _:g_bQReady[1], get_systime(), g_iQId);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

q_set_state(const szState[], const szNote[]) {
	if (!g_bDb || !g_iQId) return;
	new szE[2][140], szQ[400];
	sql_escape(szState, szE[0], charsmax(szE[]));
	sql_escape(szNote, szE[1], charsmax(szE[]));
	formatex(szQ, charsmax(szQ), "UPDATE kt_qmatch SET state = '%s', note = IF('%s' = '', note, '%s'), updated = %d WHERE id = %d AND state IN ('server', 'playing')",
		szE[0], szE[1], szE[1], get_systime(), g_iQId);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

// Spectators: players who pressed Spectate in the client for this mix.
q_load_spec() {
	if (!g_bDb || g_bQSpecPolling || !g_iQId) {
		return;
	}
	g_bQSpecPolling = true;
	new szQ[128], d[1];
	d[0] = g_iQId;
	formatex(szQ, charsmax(szQ), "SELECT steamid FROM kt_qmatch_spec WHERE match_id = %d", g_iQId);
	SQL_ThreadQuery(g_hTuple, "qhQSpec", szQ, d, sizeof(d));
}

public qhQSpec(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	g_bQSpecPolling = false;
	if (data[0] != g_iQId || failstate != TQUERY_SUCCESS) {
		return;
	}
	TrieClear(g_tQSpec);
	new szSteam[STEAM_LEN];
	while (SQL_MoreResults(query)) {
		SQL_ReadResult(query, 0, szSteam, charsmax(szSteam));
		TrieSetCell(g_tQSpec, szSteam, 1);
		SQL_NextRow(query);
	}
}

bool:q_is_spec(id) {
	new szSteam[STEAM_LEN];
	get_user_authid(id, szSteam, charsmax(szSteam));
	return TrieKeyExists(g_tQSpec, szSteam) && !TrieKeyExists(g_tQTeam, szSteam);
}

q_to_spec(id, bool:bTell) {
	if (!is_user_connected(id)) {
		return;
	}
	if (TeamName:get_member(id, m_iTeam) != TEAM_SPECTATOR) {
		if (is_user_alive(id)) {
			user_silentkill(id);
		}
		rg_join_team(id, TEAM_SPECTATOR);
	}
	if (bTell) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 You are watching queue mix ^3#%d^1 as a spectator.", g_iQId);
	}
}

public taskQGrace(taskid) {
	new id = taskid - TASK_QGRACE;
	if (!is_user_connected(id) || !g_iQId) {
		return;
	}
	new szSteam[STEAM_LEN];
	get_user_authid(id, szSteam, charsmax(szSteam));
	if (TrieKeyExists(g_tQTeam, szSteam)) {
		q_place(id);
	} else if (TrieKeyExists(g_tQSpec, szSteam)) {
		q_to_spec(id, true);
	} else if (!TrieKeyExists(g_tAdmins, szSteam) && !(get_user_flags(id) & KT_ADMIN_ANY)) {
		kick_player(id, "A KAYTOS queue mix is being played. Only the picked players can join - to watch, press Spectate on the Live page of the KAYTOS client.");
	}
}

q_clear(const szMsg[]) {
	g_iQId = 0;
	g_bQLoaded = false;
	g_bQStarted = false;
	g_bQReady[0] = g_bQReady[1] = false;
	TrieClear(g_tQTeam);
	TrieClear(g_tQSpec);
	g_iQShort[1] = g_iQShort[2] = 0;
	g_iQLifeTeam = 0;
	g_bQAutoUnpause = false;
	remove_task(TASK_QSTART);
	remove_task(TASK_QBONUS);
	g_iQPrize = 0;
	TrieClear(g_tQReadyP);
	lj_round_stop();
	prize_models_reset();
	chat_all("%s", szMsg);
}

/* ------------------------------------------------------------------ */
/* Leaving a queue mix, and help for the team that is a player short   */
/* ------------------------------------------------------------------ */

q_team_of(id) {
	new szSteam[STEAM_LEN], iTeam;
	get_user_authid(id, szSteam, charsmax(szSteam));
	if (!TrieGetCell(g_tQTeam, szSteam, iTeam)) {
		return 0;
	}
	return iTeam;
}

q_leave_find(const szSteam[]) {
	new szE[STEAM_LEN + 32];
	for (new i = 0, n = ArraySize(g_aQLeave); i < n; i++) {
		ArrayGetString(g_aQLeave, i, szE, charsmax(szE));
		if (equal(szE, szSteam, strlen(szSteam)) && szE[strlen(szSteam)] == '|') {
			return i;
		}
	}
	return -1;
}

fmt_ban_time(iMinutes, szOut[], iLen) {
	if (iMinutes >= 1440 && iMinutes % 1440 == 0) {
		formatex(szOut, iLen, "%d day%s", iMinutes / 1440, iMinutes == 1440 ? "" : "s");
	} else if (iMinutes >= 60 && iMinutes % 60 == 0) {
		formatex(szOut, iLen, "%d hour%s", iMinutes / 60, iMinutes == 60 ? "" : "s");
	} else {
		formatex(szOut, iLen, "%d minutes", iMinutes);
	}
}

// HnsMatchSystem: a player of the running match left.
public hns_player_leave_inmatch(id) {
	if (!g_iQId || !g_bQStarted || is_user_bot(id) || is_user_hltv(id)) {
		return;
	}
	new iTeam = q_team_of(id);
	if (!iTeam) {
		return;
	}
	new szSteam[STEAM_LEN], szName[32], szE[STEAM_LEN + 32];
	get_user_authid(id, szSteam, charsmax(szSteam));
	get_user_name(id, szName, charsmax(szName));
	if (q_leave_find(szSteam) >= 0) {
		return;
	}
	formatex(szE, charsmax(szE), "%s|%s", szSteam, szName);
	ArrayPushString(g_aQLeave, szE);
	set_task(g_iQPrize ? PRIZE_GRACE : LEAVE_GRACE, "taskQLeaveExpire", TASK_QLEAVE, szSteam, sizeof(szSteam));
	if (g_iQPrize) {
		chat_all("^3%s^1 left the prize match. They have ^45 minutes^1 to come back, or they are banned from prize matches.", szName);
	} else {
		chat_all("^3%s^1 left the mix. They have ^42 minutes^1 to come back, or they get banned.", szName);
	}
}

// Back in time: HnsMatchSystem puts them on their team again.
public hns_player_join_inmatch(id, bool:bReplaced) {
	if (!g_iQId) {
		return;
	}
	new szSteam[STEAM_LEN];
	get_user_authid(id, szSteam, charsmax(szSteam));
	new i = q_leave_find(szSteam);
	if (i < 0) {
		return;
	}
	ArrayDeleteItem(g_aQLeave, i);
	chat_all("^3%n^1 is back in the mix.", id);
	if (!ArraySize(g_aQLeave) && hns_get_state() == STATE_PAUSED) {
		chat_all("Everyone is back - the mix goes on in ^43 seconds^1.");
		set_task(3.0, "taskQUnpause");
	}
}

public taskQAutoUnpause() {
	if (g_bQAutoUnpause && hns_get_state() == STATE_PAUSED) {
		g_bQAutoUnpause = false;
		taskQUnpause();
	}
}

public taskQUnpause() {
	if (mix_running() && hns_get_state() == STATE_PAUSED && callfunc_begin("mix_unpause", "HnsMatchSystem.amxx") == 1) {
		callfunc_end();
	}
}

public taskQLeaveExpire(const szSteam[], taskid) {
	new i = q_leave_find(szSteam);
	if (i < 0) {
		return;   // came back, or the mix was stopped
	}
	new szE[STEAM_LEN + 32], szName[32];
	ArrayGetString(g_aQLeave, i, szE, charsmax(szE));
	copy(szName, charsmax(szName), szE[strlen(szSteam) + 1]);
	ArrayDeleteItem(g_aQLeave, i);

	new iTeam;
	if (g_iQId && TrieGetCell(g_tQTeam, szSteam, iTeam) && iTeam) {
		g_iQShort[iTeam]++;
		chat_all("^3%s^1 did not come back. ^3Team %s^1 plays a player short and gets help: an extra life on T, flashbangs on CT.",
			szName, iTeam == 1 ? "A" : "B");
		// Go on without them: unpausing makes HnsMatchSystem count the smaller team.
		if (mix_running()) {
			if (hns_get_state() == STATE_PAUSED) {
				set_task(2.0, "taskQUnpause");
			} else {
				g_bQAutoUnpause = true;
			}
		}
	}
	if (g_iQPrize) {
		q_prize_strike(szSteam, szName);
	} else {
		q_leave_ban(szSteam, szName);
	}
}

q_leave_ban(const szSteam[], const szName[]) {
	if (!g_bDb) {
		return;
	}
	new szQ[200], szEsc[80], data[STEAM_LEN + 32 + 8];
	sql_escape(szSteam, szEsc, charsmax(szEsc));
	data[0] = g_iQId;
	formatex(data[1], charsmax(data) - 1, "%s|%s", szSteam, szName);
	formatex(szQ, charsmax(szQ), "SELECT strikes, last_at FROM kt_leave_strikes WHERE steamid = '%s'", szEsc);
	SQL_ThreadQuery(g_hTuple, "qhLeaveStrikes", szQ, data, sizeof(data));
}

public qhLeaveStrikes(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (failstate != TQUERY_SUCCESS) {
		log_amx("[KAYTOS] leave strikes: %s", error);
		return;
	}
	new szSteam[STEAM_LEN], szName[32];
	new iBar = contain(data[1], "|");
	if (iBar < 1) {
		return;
	}
	copy(szSteam, min(iBar, charsmax(szSteam)), data[1]);
	copy(szName, charsmax(szName), data[1 + iBar + 1]);

	new t = get_systime(), iStrikes = 0;
	if (SQL_NumResults(query) > 0) {
		new iLast = SQL_ReadResult(query, 1);
		iStrikes = (t - iLast > LEAVE_RESET_DAYS * 86400) ? 0 : SQL_ReadResult(query, 0);
	}
	iStrikes++;
	new iMinutes = LEAVE_BASE_MIN;
	for (new i = 1; i < iStrikes && iMinutes < LEAVE_MAX_MIN; i++) {
		iMinutes *= 2;
	}
	if (iMinutes > LEAVE_MAX_MIN) {
		iMinutes = LEAVE_MAX_MIN;
	}

	new szEsc[80], szQ[300];
	sql_escape(szSteam, szEsc, charsmax(szEsc));
	formatex(szQ, charsmax(szQ),
		"INSERT INTO kt_leave_strikes (steamid, strikes, last_at) VALUES ('%s', %d, %d) ON DUPLICATE KEY UPDATE strikes = VALUES(strikes), last_at = VALUES(last_at)",
		szEsc, iStrikes, t);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);

	new szTime[24], szReason[128];
	fmt_ban_time(iMinutes, szTime, charsmax(szTime));
	formatex(szReason, charsmax(szReason), "Left queue mix #%d (leave %d in a row): %s", data[0], iStrikes, szTime);
	mirror_ban(szSteam, szName, szReason, "KAYTOS", iMinutes);
	log_action("KAYTOS", "leave_ban", szSteam, szName, szReason);
	chat_all("^3%s^1 is banned for ^4%s^1 for leaving the mix.", szName, szTime);
}

// Current side (T/CT) of a queue team, from its players on the server.
TeamName:q_team_side(iTeam) {
	new iPlayers[MAX_PLAYERS], iNum;
	get_players(iPlayers, iNum, "ch");
	for (new i = 0; i < iNum; i++) {
		if (q_team_of(iPlayers[i]) == iTeam) {
			new TeamName:side = TeamName:get_member(iPlayers[i], m_iTeam);
			if (side == TEAM_TERRORIST || side == TEAM_CT) {
				return side;
			}
		}
	}
	return TEAM_UNASSIGNED;
}

// Each round of a running queue mix: the team that is a player short gets its help.
q_round_bonus() {
	g_iQLifeTeam = 0;
	if (!g_iQId || !g_bQStarted) {
		return;
	}
	// HnsMatchSystem pauses about a second after freeze time for the missing player:
	// look a bit later and go on without them.
	if (g_bQAutoUnpause) {
		remove_task(TASK_QBONUS);
		set_task(2.5, "taskQAutoUnpause", TASK_QBONUS);
	}
	for (new iTeam = 1; iTeam <= 2; iTeam++) {
		if (g_iQShort[iTeam] <= 0) {
			continue;
		}
		new TeamName:side = q_team_side(iTeam);
		if (side == TEAM_TERRORIST) {
			g_iQLifeTeam = iTeam;
			chat_all("^3Team %s^1 is a player short: the first of them to die this round gets an ^4extra life^1.", iTeam == 1 ? "A" : "B");
		} else if (side == TEAM_CT) {
			set_task(0.5, "taskQFlashes", TASK_QBONUS + iTeam);
		}
	}
}

public taskQFlashes(taskid) {
	new iTeam = taskid - TASK_QBONUS;
	if (!mix_running()) {
		return;
	}
	new iPlayers[MAX_PLAYERS], iNum, iPool[MAX_PLAYERS], iCount;
	get_players(iPlayers, iNum, "ach");
	for (new i = 0; i < iNum; i++) {
		if (q_team_of(iPlayers[i]) == iTeam && TeamName:get_member(iPlayers[i], m_iTeam) == TEAM_CT) {
			iPool[iCount++] = iPlayers[i];
		}
	}
	for (new g = 0; g < 2 && iCount > 0; g++) {
		new k = random(iCount);
		new id = iPool[k];
		iPool[k] = iPool[--iCount];
		rg_give_item(id, "weapon_flashbang");
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 Your team is a player short: you get a ^4flashbang^1 this round.");
	}
	chat_all("^3Team %s^1 is a player short: two of their CTs got a flashbang this round.", iTeam == 1 ? "A" : "B");
}

public OnQKilled(victim, killer, gib) {
	if (!g_iQLifeTeam || !mix_running() || !is_user_connected(victim)) {
		return HC_CONTINUE;
	}
	if (TeamName:get_member(victim, m_iTeam) != TEAM_TERRORIST || q_team_of(victim) != g_iQLifeTeam) {
		return HC_CONTINUE;
	}
	g_iQLifeTeam = 0;   // only the first one
	remove_task(TASK_QLIFE + victim);
	set_task(1.5, "taskQExtraLife", TASK_QLIFE + victim);
	return HC_CONTINUE;
}

public taskQExtraLife(taskid) {
	new id = taskid - TASK_QLIFE;
	if (!is_user_connected(id) || is_user_alive(id) || !mix_running()) {
		return;
	}
	if (TeamName:get_member(id, m_iTeam) != TEAM_TERRORIST) {
		return;
	}
	rg_round_respawn(id);
	chat_all("^3%n^1 gets an ^4extra life^1 - their team is a player short.", id);
}

/* ------------------------------------------------------------------ */
/* Commands from the admin page                                        */
/* ------------------------------------------------------------------ */

public taskPoll() {
	if (!g_bDb || g_bPolling) {
		return;
	}
	g_bPolling = true;
	SQL_ThreadQuery(g_hTuple, "qhCommands",
		"SELECT id, action, steamid, arg, admin, created FROM kt_commands WHERE status = 'pending' ORDER BY id LIMIT 10");
}

public qhCommands(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	g_bPolling = false;
	if (failstate != TQUERY_SUCCESS) {
		log_amx("Could not read panel commands: %s", error);
		return;
	}

	new szAction[20], szSteam[STEAM_LEN], szArg[130], szAdmin[70], szResult[128], szStatus[12], szE[2][260], szQ[600];
	new t = get_systime();
	new bool:bReload;

	while (SQL_MoreResults(query)) {
		new iId = SQL_ReadResult(query, 0);
		SQL_ReadResult(query, 1, szAction, charsmax(szAction));
		SQL_ReadResult(query, 2, szSteam, charsmax(szSteam));
		SQL_ReadResult(query, 3, szArg, charsmax(szArg));
		SQL_ReadResult(query, 4, szAdmin, charsmax(szAdmin));
		new iCreated = SQL_ReadResult(query, 5);

		if (equal(szAction, "reload") || equal(szAction, "ban") || equal(szAction, "unban")) {
			bReload = true;
		}

		if (!equal(szAction, "reload") && iCreated < t - COMMAND_MAX_AGE) {
			copy(szStatus, charsmax(szStatus), "expired");
			copy(szResult, charsmax(szResult), "Too old - the server was not reachable in time");
		} else {
			run_command(szAction, szSteam, szArg, szAdmin, szStatus, charsmax(szStatus), szResult, charsmax(szResult));
		}

		sql_escape(szStatus, szE[0], charsmax(szE[]));
		sql_escape(szResult, szE[1], charsmax(szE[]));
		formatex(szQ, charsmax(szQ), "UPDATE kt_commands SET status = '%s', result = '%s', done_at = %d WHERE id = %d", szE[0], szE[1], t, iId);
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);

		SQL_NextRow(query);
	}

	if (bReload) {
		refresh_lists();
		server_cmd("amx_reloadadmins");
	}
}

run_command(const szAction[], const szSteam[], const szArg[], const szAdmin[], szStatus[], iStatusLen, szResult[], iResultLen) {
	copy(szStatus, iStatusLen, "done");
	new id = find_by_steam(szSteam);

	if (equal(szAction, "kick")) {
		if (!id) {
			copy(szStatus, iStatusLen, "failed");
			copy(szResult, iResultLen, "Player is not on the server");
			return;
		}
		chat_all("^3%n^1 was kicked by ^3%s^1.", id, szAdmin);
		kick_player(id, szArg[0] ? szArg : "Kicked by an admin");
		copy(szResult, iResultLen, "Kicked");
	} else if (equal(szAction, "slay")) {
		if (!id || !is_user_alive(id)) {
			copy(szStatus, iStatusLen, "failed");
			copy(szResult, iResultLen, id ? "Player is not alive" : "Player is not on the server");
			return;
		}
		user_kill(id, 1);
		chat_all("^3%n^1 was slain by ^3%s^1.", id, szAdmin);
		copy(szResult, iResultLen, "Slain");
	} else if (equal(szAction, "ban")) {
		if (id) {
			new szMsg[192];
			formatex(szMsg, charsmax(szMsg), "You are banned from this server%s%s", szArg[0] ? ": " : "", szArg);
			chat_all("^3%n^1 was banned by ^3%s^1.", id, szAdmin);
			kick_player(id, szMsg);
			copy(szResult, iResultLen, "Banned and kicked");
		} else {
			copy(szResult, iResultLen, "Banned (player was not on the server)");
		}
		// Ban list reloads right after this.
		TrieSetCell(g_tBanExp, szSteam, 0);
	} else if (equal(szAction, "unban")) {
		if (valid_steam(szSteam)) {
			server_cmd("removeid %s", szSteam);
			server_cmd("writeid");
		}
		TrieDeleteKey(g_tBanExp, szSteam);
		copy(szResult, iResultLen, "Unbanned");
	} else if (equal(szAction, "map")) {
		if (!is_map_valid(szArg)) {
			copy(szStatus, iStatusLen, "failed");
			copy(szResult, iResultLen, "Map file not found on the server");
			return;
		}
		copy(g_szNextMap, charsmax(g_szNextMap), szArg);
		chat_all("Changing map to ^3%s^1 in 3 seconds (^3%s^1).", szArg, szAdmin);
		remove_task(TASK_MAP);
		set_task(3.0, "taskChangeMap", TASK_MAP);
		copy(szResult, iResultLen, "Changing map");
	} else if (equal(szAction, "reload")) {
		copy(szResult, iResultLen, "Lists reloaded");
	} else {
		copy(szStatus, iStatusLen, "failed");
		copy(szResult, iResultLen, "Unknown action");
	}
}

public taskChangeMap() {
	if (g_szNextMap[0] && is_map_valid(g_szNextMap)) {
		server_cmd("changelevel %s", g_szNextMap);
	}
}

/* ------------------------------------------------------------------ */
/* In-game admin commands -> history                                   */
/* ------------------------------------------------------------------ */

public hookAdminCmd(id) {
	if (!g_bDb) {
		return PLUGIN_CONTINUE;
	}
	if (id && !(get_user_flags(id) & KT_ADMIN_ANY)) {
		return PLUGIN_CONTINUE; // not an admin: admincmd refuses it anyway
	}

	new szCmd[32], szTarget[64], szArg2[64];
	read_argv(0, szCmd, charsmax(szCmd));
	read_argv(1, szTarget, charsmax(szTarget));
	read_argv(2, szArg2, charsmax(szArg2));
	if (!szTarget[0]) {
		return PLUGIN_CONTINUE;
	}

	new szAdmin[MAX_NAME_LENGTH];
	if (id) get_user_name(id, szAdmin, charsmax(szAdmin));
	else copy(szAdmin, charsmax(szAdmin), "Server console");

	new szAction[16], szDetails[200], szTSteam[STEAM_LEN], szTName[MAX_NAME_LENGTH];

	if (equal(szCmd, "amx_map")) {
		copy(szAction, charsmax(szAction), "map");
		copy(szDetails, charsmax(szDetails), szTarget);
		log_action(szAdmin, szAction, "", "", szDetails);
		return PLUGIN_CONTINUE;
	}

	new target = find_target(szTarget);
	if (!target) {
		return PLUGIN_CONTINUE;
	}
	get_user_authid(target, szTSteam, charsmax(szTSteam));
	get_user_name(target, szTName, charsmax(szTName));

	if (equal(szCmd, "amx_kick")) {
		copy(szAction, charsmax(szAction), "kick");
		join_args(2, szDetails, charsmax(szDetails));
	} else if (equal(szCmd, "amx_ban") || equal(szCmd, "amx_banip")) {
		copy(szAction, charsmax(szAction), "ban");
		new iMinutes = str_to_num(szArg2);
		new szReason[128];
		join_args(3, szReason, charsmax(szReason));
		formatex(szDetails, charsmax(szDetails), "%s: %s", iMinutes ? fmt("%d min", iMinutes) : "Permanent", szReason[0] ? szReason : "No reason");
		mirror_ban(szTSteam, szTName, szReason, szAdmin, iMinutes);
	} else if (equal(szCmd, "amx_slay")) {
		copy(szAction, charsmax(szAction), "slay");
	} else if (equal(szCmd, "amx_slap")) {
		copy(szAction, charsmax(szAction), "slap");
		copy(szDetails, charsmax(szDetails), szArg2[0] ? fmt("%s damage", szArg2) : "");
	} else {
		return PLUGIN_CONTINUE;
	}

	log_action(szAdmin, szAction, szTSteam, szTName, szDetails);
	return PLUGIN_CONTINUE;
}

// A ban done in-game also goes into the database, so it shows in the panel and can be lifted there.
mirror_ban(const szSteam[], const szName[], const szReason[], const szAdmin[], iMinutes) {
	if (!valid_steam(szSteam)) {
		return;
	}
	new szE[4][160], szQ[700];
	sql_escape(szSteam, szE[0], charsmax(szE[]));
	sql_escape(szName, szE[1], charsmax(szE[]));
	sql_escape(szReason, szE[2], charsmax(szE[]));
	sql_escape(szAdmin, szE[3], charsmax(szE[]));
	new t = get_systime();
	formatex(szQ, charsmax(szQ),
		"INSERT INTO kt_bans (steamid, name, reason, admin, created, expires, active) VALUES ('%s', '%s', '%s', '%s', %d, %d, 1)",
		szE[0], szE[1], szE[2], szE[3], t, iMinutes > 0 ? t + iMinutes * 60 : 0);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	set_task(2.0, "taskRefresh");
}

log_action(const szAdmin[], const szAction[], const szTargetId[], const szTargetName[], const szDetails[]) {
	new szE[5][420], szQ[2200];
	sql_escape(szAdmin, szE[0], 140);
	sql_escape(szAction, szE[1], 60);
	sql_escape(szTargetId, szE[2], 80);
	sql_escape(szTargetName, szE[3], 140);
	sql_escape(szDetails, szE[4], charsmax(szE[]));
	formatex(szQ, charsmax(szQ),
		"INSERT INTO kt_actions (at, source, admin, action, target_id, target_name, details) VALUES (%d, 'game', '%s', '%s', '%s', '%s', '%s')",
		get_systime(), szE[0], szE[1], szE[2], szE[3], szE[4]);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

/* ------------------------------------------------------------------ */
/* Mix upload                                                          */
/* ------------------------------------------------------------------ */

public hns_parses_saved(const szFile[]) {
	queue_upload(szFile);
}

queue_unsent_mixes() {
	new szName[FILE_LEN];
	new szFiles[64][FILE_LEN], iCount;
	new iDir = open_dir(g_szParsesDir, szName, charsmax(szName));
	if (!iDir) {
		return;
	}
	do {
		new iLen = strlen(szName);
		if (iLen > 11 && equal(szName, "match_", 6) && equal(szName[iLen - 5], ".json") && iCount < sizeof(szFiles)) {
			if (!was_uploaded(szName)) {
				copy(szFiles[iCount++], FILE_LEN - 1, szName);
			}
		}
	} while (next_file(iDir, szName, charsmax(szName)));
	close_dir(iDir);

	SortStrings(szFiles, iCount, Sort_Ascending);
	for (new i = 0; i < iCount; i++) {
		queue_upload(szFiles[i]);
	}
}

bool:was_uploaded(const szName[]) {
	new f = fopen(g_szUploadedFile, "rt");
	if (!f) {
		return false;
	}
	new szLine[FILE_LEN + 4];
	new bool:bFound;
	while (fgets(f, szLine, charsmax(szLine))) {
		trim(szLine);
		if (equal(szLine, szName)) {
			bFound = true;
			break;
		}
	}
	fclose(f);
	return bFound;
}

mark_uploaded(const szName[]) {
	new f = fopen(g_szUploadedFile, "at");
	if (f) {
		fprintf(f, "%s^n", szName);
		fclose(f);
	}
}

queue_upload(const szFile[]) {
	if (!g_bDb) {
		return;
	}
	ArrayPushString(g_aUploads, szFile);
	if (!g_bUploading) {
		start_next_upload();
	}
}

start_next_upload() {
	if (g_jUp != Invalid_JSON) {
		json_free(g_jUp);
	}
	g_bUploading = false;

	while (ArraySize(g_aUploads) > 0) {
		ArrayGetString(g_aUploads, 0, g_szUpFile, charsmax(g_szUpFile));
		ArrayDeleteItem(g_aUploads, 0);

		new szPath[192];
		formatex(szPath, charsmax(szPath), "%s/%s", g_szParsesDir, g_szUpFile);
		g_jUp = json_parse(szPath, true);
		if (g_jUp == Invalid_JSON) {
			log_amx("Skipping unreadable mix file %s", g_szUpFile);
			mark_uploaded(g_szUpFile);
			continue;
		}

		new szMap[64], szResult[16], szE[3][140], szQ[700];
		json_object_get_string(g_jUp, "map", szMap, charsmax(szMap));
		json_object_get_string(g_jUp, "result", szResult, charsmax(szResult));
		new iStart = json_object_get_number(g_jUp, "start");
		if (!iStart) iStart = str_to_num(g_szUpFile[6]); // match_<time>.json
		new JSON:jRounds = json_object_get_value(g_jUp, "rounds");
		new iRounds = json_array_get_count(jRounds);
		json_free(jRounds);

		sql_escape(g_szUpFile, szE[0], charsmax(szE[]));
		sql_escape(szMap, szE[1], charsmax(szE[]));
		sql_escape(szResult, szE[2], charsmax(szE[]));
		formatex(szQ, charsmax(szQ),
			"INSERT IGNORE INTO kt_matches (file, started, map, rules, result, winner, score_a, score_b, rounds) VALUES ('%s', %d, '%s', %d, '%s', %d, %.2f, %.2f, %d)",
			szE[0], iStart, szE[1], json_object_get_number(g_jUp, "rules"), szE[2],
			json_object_get_number(g_jUp, "winner"), json_object_get_real(g_jUp, "a"), json_object_get_real(g_jUp, "b"), iRounds);

		g_bUploading = true;
		SQL_ThreadQuery(g_hTuple, "qhUploadMatch", szQ);
		return;
	}
}

public qhUploadMatch(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (failstate != TQUERY_SUCCESS) {
		log_amx("Could not upload mix %s: %s (will retry in 5 minutes)", g_szUpFile, error);
		retry_upload_later();
		return;
	}
	if (SQL_AffectedRows(query) == 0) {
		// Already in the database.
		mark_uploaded(g_szUpFile);
		start_next_upload();
		return;
	}
	g_iUpMatch = SQL_GetInsertId(query);
	g_bUpFailed = false;
	g_iUpLeft = 0;
	send_match_rows();
	if (g_iUpLeft == 0) {
		finish_upload();
	}
}

retry_upload_later() {
	ArrayInsertStringBefore(g_aUploads, 0, g_szUpFile);
	if (g_jUp != Invalid_JSON) {
		json_free(g_jUp);
	}
	g_bUploading = false;
	remove_task(TASK_RETRY);
	set_task(300.0, "taskRetryUpload", TASK_RETRY);
}

public taskRetryUpload() {
	if (!g_bUploading) {
		start_next_upload();
	}
}

send_rows(const szQ[]) {
	g_iUpLeft++;
	SQL_ThreadQuery(g_hTuple, "qhUploadRows", szQ);
}

send_match_rows() {
	static szQ[12000];
	new JSON:jPlayers = json_object_get_value(g_jUp, "players");
	new JSON:jRounds = json_object_get_value(g_jUp, "rounds");
	new iPlayers = min(json_array_get_count(jPlayers), 64);
	new iRounds = json_array_get_count(jRounds);
	new szSteams[64][STEAM_LEN];
	new szName[MAX_NAME_LENGTH], szE[2][140];
	new t = get_systime();

	// Players of this mix, and make sure each one exists in kt_players.
	new iLen = formatex(szQ, charsmax(szQ), "INSERT IGNORE INTO kt_match_players (match_id, steamid, name, team) VALUES ");
	new iLen2;
	static szQ2[12000];
	iLen2 = formatex(szQ2, charsmax(szQ2), "INSERT INTO kt_players (steamid, name, first_seen, last_seen) VALUES ");
	new iRows;
	for (new p = 0; p < iPlayers; p++) {
		new JSON:jP = json_array_get_value(jPlayers, p);
		json_object_get_string(jP, "steam", szSteams[p], charsmax(szSteams[]));
		json_object_get_string(jP, "name", szName, charsmax(szName));
		new iTeam = json_object_get_number(jP, "team");
		json_free(jP);
		if (!szSteams[p][0]) {
			formatex(szSteams[p], charsmax(szSteams[]), "UNKNOWN_%d", p);
		}
		sql_escape(szSteams[p], szE[0], charsmax(szE[]));
		sql_escape(szName, szE[1], charsmax(szE[]));
		iLen += formatex(szQ[iLen], charsmax(szQ) - iLen, "%s(%d, '%s', '%s', %d)", iRows ? ", " : "", g_iUpMatch, szE[0], szE[1], iTeam);
		iLen2 += formatex(szQ2[iLen2], charsmax(szQ2) - iLen2, "%s('%s', '%s', %d, %d)", iRows ? ", " : "", szE[0], szE[1], t, t);
		iRows++;
	}
	if (iRows) {
		send_rows(szQ);
		add(szQ2, charsmax(szQ2), " ON DUPLICATE KEY UPDATE name = name");
		send_rows(szQ2);
	}

	// Rounds.
	iLen = formatex(szQ, charsmax(szQ), "INSERT IGNORE INTO kt_rounds (match_id, round_no, tt, score_a, score_b) VALUES ");
	for (new r = 0; r < iRounds; r++) {
		new JSON:jR = json_array_get_value(jRounds, r);
		iLen += formatex(szQ[iLen], charsmax(szQ) - iLen, "%s(%d, %d, %d, %.2f, %.2f)", r ? ", " : "", g_iUpMatch, r + 1,
			json_object_get_number(jR, "tt"), json_object_get_real(jR, "a"), json_object_get_real(jR, "b"));
		json_free(jR);
	}
	if (iRounds) {
		send_rows(szQ);
	}

	// Per-player stats of every round, sent in chunks.
	new szHead[] = "INSERT IGNORE INTO kt_round_stats (match_id, round_no, steamid, side, surv, kills, deaths, assists, stabs, dmg, fall, flashtime, flashes, blinded, ownages, lasttt) VALUES ";
	iLen = copy(szQ, charsmax(szQ), szHead);
	iRows = 0;
	for (new r = 0; r < iRounds; r++) {
		new JSON:jR = json_array_get_value(jRounds, r);
		new JSON:jS = json_object_get_value(jR, "s");
		new iEntries = json_array_get_count(jS);
		for (new e = 0; e < iEntries; e++) {
			new JSON:jE = json_array_get_value(jS, e);
			new p = json_array_get_number(jE, 0);
			if (0 <= p < iPlayers) {
				sql_escape(szSteams[p], szE[0], charsmax(szE[]));
				iLen += formatex(szQ[iLen], charsmax(szQ) - iLen,
					"%s(%d, %d, '%s', %d, %.2f, %d, %d, %d, %d, %d, %d, %.2f, %d, %d, %d, %.2f)",
					iRows ? ", " : "", g_iUpMatch, r + 1, szE[0], json_array_get_number(jE, 1),
					json_array_get_real(jE, 2),
					floatround(json_array_get_real(jE, 3)), floatround(json_array_get_real(jE, 4)),
					floatround(json_array_get_real(jE, 5)), floatround(json_array_get_real(jE, 6)),
					floatround(json_array_get_real(jE, 7)), floatround(json_array_get_real(jE, 8)),
					json_array_get_real(jE, 9),
					floatround(json_array_get_real(jE, 10)), floatround(json_array_get_real(jE, 11)),
					floatround(json_array_get_real(jE, 12)),
					json_array_get_real(jE, 13));
				iRows++;
				if (iRows >= 40) {
					send_rows(szQ);
					iLen = copy(szQ, charsmax(szQ), szHead);
					iRows = 0;
				}
			}
			json_free(jE);
		}
		json_free(jS);
		json_free(jR);
	}
	if (iRows) {
		send_rows(szQ);
	}

	json_free(jPlayers);
	json_free(jRounds);
}

public qhUploadRows(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (failstate != TQUERY_SUCCESS) {
		log_amx("Mix upload error (%s): %s", g_szUpFile, error);
		g_bUpFailed = true;
	}
	if (--g_iUpLeft == 0) {
		finish_upload();
	}
}

finish_upload() {
	if (g_bUpFailed) {
		// Remove the half-written mix so the next try starts clean.
		new szQ[160];
		formatex(szQ, charsmax(szQ), "DELETE FROM kt_round_stats WHERE match_id = %d", g_iUpMatch);
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
		formatex(szQ, charsmax(szQ), "DELETE FROM kt_rounds WHERE match_id = %d", g_iUpMatch);
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
		formatex(szQ, charsmax(szQ), "DELETE FROM kt_match_players WHERE match_id = %d", g_iUpMatch);
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
		formatex(szQ, charsmax(szQ), "DELETE FROM kt_matches WHERE id = %d", g_iUpMatch);
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
		retry_upload_later();
		return;
	}
	mark_uploaded(g_szUpFile);
	start_next_upload();
}

/* ------------------------------------------------------------------ */
/* Live mix view (Home in the KAYTOS app)                              */
/* ------------------------------------------------------------------ */

bool:mix_running() {
	return hns_get_mode() == MODE_MIX && hns_get_status() == MATCH_STARTED;
}

Float:round_elapsed() {
	if (g_iPhase == PH_RUNNING) return floatmax(0.0, get_gametime() - g_fRunStart);
	if (g_iPhase == PH_OVER) return g_fOverElapsed;
	return 0.0;
}

// side: 1 = T, 2 = CT, 0 = other. Returns team 1 = A, 2 = B, 0 = none.
live_team(id, &side) {
	side = 0;
	new TeamName:t = TeamName:get_member(id, m_iTeam);
	new HNS_TEAM:ttTeam = hns_get_is_team_tt();
	if (t == TEAM_TERRORIST) {
		side = 1;
		return (ttTeam == HNS_TEAM_A) ? 1 : 2;
	}
	if (t == TEAM_CT) {
		side = 2;
		return (ttTeam == HNS_TEAM_A) ? 2 : 1;
	}
	return 0;
}

// This round's survival time so far for a T.
Float:round_surv(id) {
	if (g_iPhase != PH_RUNNING && g_iPhase != PH_OVER) return 0.0;
	if (g_fDeathAt[id] > 0.0) return floatmax(0.0, g_fDeathAt[id] - g_fRunStart);
	if (is_user_alive(id)) return round_elapsed();
	return 0.0;
}

live_get(const szSteam[], data[3]) {
	if (!TrieGetArray(g_tLiveStats, szSteam, data, 3)) {
		data[LS_KILLS] = 0;
		data[LS_DEATHS] = 0;
		data[LS_SURV] = _:0.0;
	}
}

live_round_reset(phase) {
	g_iPhase = phase;
	g_fOverElapsed = 0.0;
	for (new i = 1; i <= MaxClients; i++) {
		g_fDeathAt[i] = 0.0;
		g_iRoundKills[i] = 0;
	}
}

live_mix_start() {
	TrieClear(g_tLiveStats);
	live_round_reset(PH_FREEZE);
	if (!g_bDb) return;
	new szQ[160];
	formatex(szQ, charsmax(szQ), "DELETE FROM kt_live_events WHERE at < %d", get_systime() - 6 * 3600);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	live_event("mix_start", 0, 0, "");
}

live_round_end() {
	if (!mix_running() || g_iPhase != PH_RUNNING) return;
	g_fOverElapsed = round_elapsed();
	new szSteam[STEAM_LEN], data[3], side, iT, iAlive;
	for (new id = 1; id <= MaxClients; id++) {
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id)) continue;
		live_team(id, side);
		if (side != 1) continue;
		iT++;
		if (is_user_alive(id)) iAlive++;
		get_user_authid(id, szSteam, charsmax(szSteam));
		live_get(szSteam, data);
		data[LS_SURV] = _:(Float:data[LS_SURV] + round_surv(id));
		TrieSetArray(g_tLiveStats, szSteam, data, 3);
	}
	g_iPhase = PH_OVER;
	new szDetail[64];
	formatex(szDetail, charsmax(szDetail), "%d of %d Ts survived", iAlive, iT);
	live_event("round_end", 0, 0, szDetail);
	set_task(0.2, "taskLiveMix");
	set_task(0.5, "taskLive");
}

live_mix_end(const szDetail[]) {
	if (g_iPhase != PH_NONE) {
		live_event("mix_end", 0, 0, szDetail);
	}
	g_iPhase = PH_NONE;
	set_task(0.5, "taskLiveMix");
}

public OnPlayerKilledLive(victim, killer, gib) {
	if (!mix_running() || g_iPhase != PH_RUNNING) return HC_CONTINUE;
	if (!is_user_connected(victim)) return HC_CONTINUE;

	new side;
	live_team(victim, side);
	if (side == 1 && g_fDeathAt[victim] <= 0.0) g_fDeathAt[victim] = get_gametime();

	new szSteam[STEAM_LEN], data[3];
	get_user_authid(victim, szSteam, charsmax(szSteam));
	live_get(szSteam, data);
	data[LS_DEATHS]++;
	TrieSetArray(g_tLiveStats, szSteam, data, 3);

	if (killer != victim && killer >= 1 && killer <= MaxClients && is_user_connected(killer)) {
		get_user_authid(killer, szSteam, charsmax(szSteam));
		live_get(szSteam, data);
		data[LS_KILLS]++;
		TrieSetArray(g_tLiveStats, szSteam, data, 3);
		g_iRoundKills[killer]++;
		live_event("kill", killer, victim, "");
	} else if (get_member(victim, m_bitsDamageType) & DMG_FALL) {
		live_event("fall", 0, victim, "");
	} else {
		live_event("died", 0, victim, "");
	}
	set_task(0.1, "taskLiveMix");
	return HC_CONTINUE;
}

live_event(const szKind[], iActor, iTarget, const szDetail[]) {
	if (!g_bDb) return;
	new szS[2][STEAM_LEN], szN[2][MAX_NAME_LENGTH], iTeam[2], side;
	new szES[2][80], szEN[2][140], szED[140];
	new ids[2];
	ids[0] = iActor;
	ids[1] = iTarget;
	for (new i = 0; i < 2; i++) {
		if (ids[i] >= 1 && ids[i] <= MaxClients && is_user_connected(ids[i])) {
			get_user_authid(ids[i], szS[i], charsmax(szS[]));
			get_user_name(ids[i], szN[i], charsmax(szN[]));
			iTeam[i] = live_team(ids[i], side);
		}
		sql_escape(szS[i], szES[i], charsmax(szES[]));
		sql_escape(szN[i], szEN[i], charsmax(szEN[]));
	}
	sql_escape(szDetail, szED, charsmax(szED));
	new szQ[900];
	formatex(szQ, charsmax(szQ),
		"INSERT INTO kt_live_events (at, round_no, elapsed, kind, actor, actor_name, actor_team, target, target_name, target_team, detail) VALUES (%d, %d, %.1f, '%s', '%s', '%s', %d, '%s', '%s', %d, '%s')",
		get_systime(), max(g_iMixRound, 1), round_elapsed(), szKind, szES[0], szEN[0], iTeam[0], szES[1], szEN[1], iTeam[1], szED);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

public taskLiveMix() {
	if (!g_bDb) return;
	new t = get_systime();
	new szQ[400];

	if (!mix_running() || g_iPhase == PH_NONE) {
		if (g_bLiveMixShown) {
			SQL_ThreadQuery(g_hTuple, "qhIgnore", "DELETE FROM kt_live_mix");
			formatex(szQ, charsmax(szQ), "REPLACE INTO kt_live_round (id, round_no, phase, elapsed, round_time, tt_team, updated) VALUES (1, 0, 0, 0, 0, 0, %d)", t);
			SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
			g_bLiveMixShown = false;
		}
		return;
	}

	static szRows[7000];
	new iLen = formatex(szRows, charsmax(szRows), "REPLACE INTO kt_live_mix (steamid, name, team, side, alive, kills, deaths, rkills, surv, total_surv, updated) VALUES ");
	new iRows, side, team, data[3];
	new szSteam[STEAM_LEN], szName[MAX_NAME_LENGTH], szES[80], szEN[140];
	for (new id = 1; id <= MaxClients; id++) {
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id)) continue;
		get_user_authid(id, szSteam, charsmax(szSteam));
		if (!valid_steam(szSteam)) continue;
		team = live_team(id, side);
		if (!side) continue;
		get_user_name(id, szName, charsmax(szName));
		live_get(szSteam, data);
		new Float:fSurv = (side == 1) ? round_surv(id) : 0.0;
		new Float:fTotal = Float:data[LS_SURV] + ((side == 1 && g_iPhase == PH_RUNNING) ? fSurv : 0.0);
		sql_escape(szSteam, szES, charsmax(szES));
		sql_escape(szName, szEN, charsmax(szEN));
		iLen += formatex(szRows[iLen], charsmax(szRows) - iLen, "%s('%s', '%s', %d, %d, %d, %d, %d, %d, %.1f, %.1f, %d)",
			iRows ? ", " : "", szES, szEN, team, side, is_user_alive(id) ? 1 : 0,
			data[LS_KILLS], data[LS_DEATHS], g_iRoundKills[id], fSurv, fTotal, t);
		iRows++;
	}
	if (iRows) SQL_ThreadQuery(g_hTuple, "qhIgnore", szRows);
	formatex(szQ, charsmax(szQ), "DELETE FROM kt_live_mix WHERE updated < %d", t);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);

	new HNS_TEAM:ttTeam = hns_get_is_team_tt();
	formatex(szQ, charsmax(szQ),
		"REPLACE INTO kt_live_round (id, round_no, phase, elapsed, round_time, tt_team, updated) VALUES (1, %d, %d, %.1f, %d, %d, %d)",
		max(g_iMixRound, 1), g_iPhase, round_elapsed(), get_member_game(m_iRoundTimeSecs), ttTeam == HNS_TEAM_A ? 1 : 2, t);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	g_bLiveMixShown = true;
}

/* ------------------------------------------------------------------ */
/* Server console                                                      */
/* ------------------------------------------------------------------ */

public cmdStatus() {
	server_print("[KAYTOS] database: %s | whitelist: %s | whitelisted: %d | db admins: %d | bans: %d | uploads waiting: %d",
		g_bDb ? "configured" : "NOT SET (configs/kaytos.cfg)",
		get_pcvar_num(g_pWhitelist) ? "on" : "off",
		TrieGetSize(g_tWhite), TrieGetSize(g_tAdmins), TrieGetSize(g_tBanExp), ArraySize(g_aUploads));
	return PLUGIN_HANDLED;
}

public cmdSetupCode() {
	if (!g_bDb) {
		server_print("[KAYTOS] The database is not set in configs/kaytos.cfg yet.");
		return PLUGIN_HANDLED;
	}
	show_setup_code(true);
	return PLUGIN_HANDLED;
}

// While no owner login exists, print the setup code the KAYTOS app asks for.
show_setup_code(bool:bAsked = false) {
	new data[1];
	data[0] = bAsked ? 1 : 0;
	SQL_ThreadQuery(g_hTuple, "qhSetupCode",
		"SELECT (SELECT COUNT(*) FROM kt_panel_users), (SELECT value FROM kt_settings WHERE name = 'setup_code')", data, sizeof(data));
}

public qhSetupCode(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (failstate != TQUERY_SUCCESS) {
		if (data[0]) server_print("[KAYTOS] Could not read the setup code: %s", error);
		return;
	}
	if (!SQL_MoreResults(query)) return;
	new iUsers = SQL_ReadResult(query, 0);
	new szCode[40];
	SQL_ReadResult(query, 1, szCode, charsmax(szCode));
	if (iUsers > 0) {
		if (data[0]) server_print("[KAYTOS] An owner login already exists, so no setup code is needed.");
	} else if (szCode[0]) {
		server_print("[KAYTOS] Setup code for the KAYTOS admin page: %s", szCode);
		log_amx("Setup code for the KAYTOS admin page: %s", szCode);
	} else if (data[0]) {
		server_print("[KAYTOS] No setup code yet. Open Admin login in the KAYTOS app once, then run kt_setupcode again.");
	}
}

public cmdReload() {
	refresh_lists();
	server_print("[KAYTOS] reloading lists from the database");
	return PLUGIN_HANDLED;
}

/* ------------------------------------------------------------------ */
/* Helpers                                                             */
/* ------------------------------------------------------------------ */

// Command arguments from position "from" onwards, joined with spaces.
join_args(from, szOut[], iLen) {
	szOut[0] = EOS;
	new iArgs = read_argc();
	new szPart[64];
	for (new i = from; i < iArgs; i++) {
		read_argv(i, szPart, charsmax(szPart));
		if (szOut[0]) add(szOut, iLen, " ");
		add(szOut, iLen, szPart);
	}
}

bool:valid_steam(const szSteam[]) {
	return equal(szSteam, "STEAM_", 6) && szSteam[6] != EOS;
}

find_by_steam(const szSteam[]) {
	if (!szSteam[0]) {
		return 0;
	}
	return find_player_ex(FindPlayer_MatchAuthId | FindPlayer_ExcludeBots, szSteam);
}

// "#userid" or part of a name.
find_target(const szArg[]) {
	if (szArg[0] == '#') {
		return find_player_ex(FindPlayer_MatchUserId, str_to_num(szArg[1]));
	}
	new id = find_player_ex(FindPlayer_MatchName | FindPlayer_CaseInsensitive, szArg);
	if (!id) {
		id = find_player_ex(FindPlayer_MatchNameSubstring | FindPlayer_CaseInsensitive, szArg);
	}
	return id;
}

kick_player(id, const szReason[]) {
	new szSafe[192];
	copy(szSafe, charsmax(szSafe), szReason);
	replace_all(szSafe, charsmax(szSafe), "^"", "'");
	replace_all(szSafe, charsmax(szSafe), ";", ",");
	replace_all(szSafe, charsmax(szSafe), "^n", " ");
	server_cmd("kick #%d ^"%s^"", get_user_userid(id), szSafe);
}

chat_all(const szFmt[], any:...) {
	new szMsg[190];
	vformat(szMsg, charsmax(szMsg), szFmt, 2);
	client_print_color(0, print_team_default, "^4[KAYTOS]^1 %s", szMsg);
}

// Escapes text for use inside '...' in a MySQL query.
sql_escape(const szIn[], szOut[], iLen) {
	new o;
	for (new i = 0; szIn[i] != EOS && o < iLen - 2; i++) {
		switch (szIn[i]) {
			case '\', 0x27, '"': {
				szOut[o++] = '\';
				szOut[o++] = szIn[i];
			}
			case '^n': { szOut[o++] = '\'; szOut[o++] = 'n'; }
			case '^r': { szOut[o++] = '\'; szOut[o++] = 'r'; }
			case 0x1A: { szOut[o++] = '\'; szOut[o++] = 'Z'; }
			default: szOut[o++] = szIn[i];
		}
	}
	szOut[o] = EOS;
}

/* ------------------------------------------------------------------ */
/* Prize matches (Cash / Scramble from the KAYTOS site)                */
/* ------------------------------------------------------------------ */

q_prize_from_note(const szNote[]) {
	g_iQPrize = 0;
	g_szQPrizeKind[0] = EOS;
	TrieClear(g_tQReadyP);
	copy(g_szQTeamName[1], charsmax(g_szQTeamName[]), "Team A");
	copy(g_szQTeamName[2], charsmax(g_szQTeamName[]), "Team B");
	copy(g_szQPrizeText, charsmax(g_szQPrizeText), "the prize");
	new iAt = -1;
	if (equal(szNote, "Cash match #", 12)) {
		iAt = 12;
		copy(g_szQPrizeKind, charsmax(g_szQPrizeKind), "cash");
	} else if (equal(szNote, "Scramble money match #", 22)) {
		iAt = 22;
		copy(g_szQPrizeKind, charsmax(g_szQPrizeKind), "scramble");
	}
	if (iAt > 0) {
		g_iQPrize = str_to_num(szNote[iAt]);
	}
}

q_prize_load_info() {
	if (!g_bDb || !g_iQPrize) return;
	new szQ[400], d[1];
	d[0] = g_iQPrize;
	formatex(szQ, charsmax(szQ),
		"SELECT IFNULL(ta.name, ''), IFNULL(tb.name, ''), p.prize_cents, p.currency FROM kt_prize p LEFT JOIN kt_teams ta ON ta.id = p.team_a LEFT JOIN kt_teams tb ON tb.id = p.team_b WHERE p.id = %d",
		g_iQPrize);
	SQL_ThreadQuery(g_hTuple, "qhPrizeInfo", szQ, d, sizeof(d));
}

public qhPrizeInfo(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	if (failstate != TQUERY_SUCCESS || data[0] != g_iQPrize || !SQL_NumResults(query)) {
		return;
	}
	new szA[32], szB[32], szCur[8];
	SQL_ReadResult(query, 0, szA, charsmax(szA));
	SQL_ReadResult(query, 1, szB, charsmax(szB));
	new iCents = SQL_ReadResult(query, 2);
	SQL_ReadResult(query, 3, szCur, charsmax(szCur));
	if (szA[0]) copy(g_szQTeamName[1], charsmax(g_szQTeamName[]), szA);
	if (szB[0]) copy(g_szQTeamName[2], charsmax(g_szQTeamName[]), szB);
	if (equal(szCur, "SEK")) {
		formatex(g_szQPrizeText, charsmax(g_szQPrizeText), "%d kr", iCents / 100);
	} else {
		formatex(g_szQPrizeText, charsmax(g_szQPrizeText), "%s%d", equal(szCur, "EUR") ? "EUR " : equal(szCur, "GBP") ? "GBP " : "$", iCents / 100);
	}
	chat_all("^4%s^1 vs ^4%s^1 - playing for ^3%s^1.", g_szQTeamName[1], g_szQTeamName[2], g_szQPrizeText);
}

q_prize_here(id) {
	if (!g_bDb || !g_iQPrize) return;
	new szSteam[STEAM_LEN], szE[80], szQ[200];
	get_user_authid(id, szSteam, charsmax(szSteam));
	sql_escape(szSteam, szE, charsmax(szE));
	formatex(szQ, charsmax(szQ), "UPDATE kt_prize_players SET here = 1 WHERE prize_id = %d AND steamid = '%s'", g_iQPrize, szE);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

// Players of the match: how many there are, how many are on the server, how many are ready.
q_prize_counts(&iTotal, &iHere, &iReady) {
	iTotal = iHere = iReady = 0;
	new szSteam[STEAM_LEN], TrieIter:it = TrieIterCreate(g_tQTeam);
	while (!TrieIterEnded(it)) {
		TrieIterGetKey(it, szSteam, charsmax(szSteam));
		iTotal++;
		if (find_by_steam(szSteam)) {
			iHere++;
			if (TrieKeyExists(g_tQReadyP, szSteam)) iReady++;
		}
		TrieIterNext(it);
	}
	TrieIterDestroy(it);
}

q_prize_save_ready() {
	if (!g_bDb || !g_iQId) return;
	new iR[3], szSteam[STEAM_LEN], iTeam, TrieIter:it = TrieIterCreate(g_tQReadyP);
	while (!TrieIterEnded(it)) {
		TrieIterGetKey(it, szSteam, charsmax(szSteam));
		if (TrieGetCell(g_tQTeam, szSteam, iTeam) && iTeam >= 1 && iTeam <= 2 && find_by_steam(szSteam)) iR[iTeam]++;
		TrieIterNext(it);
	}
	TrieIterDestroy(it);
	new szQ[160];
	formatex(szQ, charsmax(szQ), "UPDATE kt_qmatch SET ready_a = %d, ready_b = %d, updated = %d WHERE id = %d", iR[1], iR[2], get_systime(), g_iQId);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

q_prize_ready(id, bool:bOn) {
	if (q_side(id) == TEAM_UNASSIGNED) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 Only the players of this prize match can ready up.");
		return;
	}
	if (g_bLJRound) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 The long jump round is on - jump!");
		return;
	}
	new szSteam[STEAM_LEN];
	get_user_authid(id, szSteam, charsmax(szSteam));
	if (bOn == TrieKeyExists(g_tQReadyP, szSteam)) {
		return;
	}
	if (bOn) {
		TrieSetCell(g_tQReadyP, szSteam, 1);
	} else {
		TrieDeleteKey(g_tQReadyP, szSteam);
		remove_task(TASK_QSTART);
	}
	q_prize_save_ready();
	new iTotal, iHere, iReady;
	q_prize_counts(iTotal, iHere, iReady);
	if (bOn && iReady == iTotal && iTotal > 0) {
		chat_all("All ^3%d^1 players are ready! The ^4long jump round^1 starts in 3 seconds.", iTotal);
		remove_task(TASK_QSTART);
		set_task(3.0, "taskLJRoundStart", TASK_QSTART);
	} else if (bOn) {
		chat_all("^3%n^1 is ready (^3%d/%d^1)%s", id, iReady, iTotal, iHere < iTotal ? " - waiting for everyone to join." : ".");
	} else {
		chat_all("^3%n^1 is no longer ready (^3%d/%d^1).", id, iReady, iTotal);
	}
}

/* ---- the long jump round: one try each, the team with the best LJ starts as T ---- */

public taskLJRoundStart() {
	if (!g_iQId || !g_iQPrize || g_bQStarted || g_bLJRound) {
		return;
	}
	new iTotal, iHere, iReady;
	q_prize_counts(iTotal, iHere, iReady);
	if (iReady < iTotal) {
		chat_all("Not everyone is ready any more (^3%d/%d^1) - type ^3/ready^1 again.", iReady, iTotal);
		return;
	}
	g_bLJRound = true;
	g_iLJLeft = LJ_ROUND_TIME;
	TrieClear(g_tLJRound);
	for (new id = 1; id <= MaxClients; id++) {
		g_bLJAir[id] = false;
		if (is_user_connected(id) && q_side(id) != TEAM_UNASSIGNED) q_place(id);
	}
	chat_all("^4LONG JUMP ROUND^1 - ^3%d seconds^1. Your first clean long jump over ^3%.0f^1 counts, one try each!", LJ_ROUND_TIME, LJ_MIN);
	chat_all("The team with the ^4longest LJ^1 starts as ^3T^1. No damage during the round.");
	set_task(1.0, "taskLJTick", TASK_LJROUND, _, _, "b");
	lj_hud();
}

lj_team_best(iTeam) {
	new Float:fBest = 0.0, Float:f, szSteam[STEAM_LEN], iT, TrieIter:it = TrieIterCreate(g_tLJRound);
	while (!TrieIterEnded(it)) {
		TrieIterGetKey(it, szSteam, charsmax(szSteam));
		TrieIterGetCell(it, f);
		if (TrieGetCell(g_tQTeam, szSteam, iT) && iT == iTeam && f > fBest) fBest = f;
		TrieIterNext(it);
	}
	TrieIterDestroy(it);
	return _:fBest;
}

lj_hud() {
	new Float:a = Float:lj_team_best(1), Float:b = Float:lj_team_best(2);
	set_hudmessage(80, 200, 255, -1.0, 0.16, 0, 0.0, 1.1, 0.0, 0.0, 3);
	show_hudmessage(0, "LONG JUMP ROUND  -  %d s^n%s  %.2f   |   %.2f  %s^nOne try each: first clean LJ over %.0f counts",
		g_iLJLeft, g_szQTeamName[1], a, b, g_szQTeamName[2], LJ_MIN);
}

public taskLJTick() {
	if (!g_bLJRound) {
		remove_task(TASK_LJROUND);
		return;
	}
	g_iLJLeft--;
	// Everyone on the server has jumped: no need to wait.
	new iTotal, iHere, iReady, iDone;
	q_prize_counts(iTotal, iHere, iReady);
	new szSteam[STEAM_LEN], TrieIter:it = TrieIterCreate(g_tQTeam);
	while (!TrieIterEnded(it)) {
		TrieIterGetKey(it, szSteam, charsmax(szSteam));
		if (find_by_steam(szSteam) && TrieKeyExists(g_tLJRound, szSteam)) iDone++;
		TrieIterNext(it);
	}
	TrieIterDestroy(it);
	lj_hud();
	if (g_iLJLeft <= 0 || (iHere > 0 && iDone >= iHere)) {
		lj_round_end();
	}
}

lj_round_stop() {
	g_bLJRound = false;
	remove_task(TASK_LJROUND);
}

lj_round_end() {
	lj_round_stop();
	new Float:a = Float:lj_team_best(1), Float:b = Float:lj_team_best(2);
	new iWin;
	if (a > b) iWin = 1;
	else if (b > a) iWin = 2;
	else iWin = 1 + random(2);
	if (a == 0.0 && b == 0.0) {
		chat_all("Nobody landed a clean long jump - a coin flip decides: ^3%s^1 starts as T.", g_szQTeamName[iWin]);
	} else if (a == b) {
		chat_all("A tie at ^4%.2f^1 - a coin flip decides: ^3%s^1 starts as T.", a, g_szQTeamName[iWin]);
	} else {
		chat_all("^3%s^1 had the longest jump (^4%.2f^1 vs %.2f) and starts as ^3T^1!", g_szQTeamName[iWin], floatmax(a, b), floatmin(a, b));
	}
	g_iQTTeam = iWin;
	if (g_bDb) {
		new szQ[200];
		formatex(szQ, charsmax(szQ), "UPDATE kt_qmatch SET t_team = %d WHERE id = %d", iWin, g_iQId);
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
		formatex(szQ, charsmax(szQ), "UPDATE kt_prize SET t_team = %d WHERE id = %d", iWin, g_iQPrize);
		SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
		new szSteam[STEAM_LEN], szE[80], Float:f, TrieIter:it = TrieIterCreate(g_tLJRound);
		while (!TrieIterEnded(it)) {
			TrieIterGetKey(it, szSteam, charsmax(szSteam));
			TrieIterGetCell(it, f);
			sql_escape(szSteam, szE, charsmax(szE));
			formatex(szQ, charsmax(szQ), "UPDATE kt_prize_players SET lj = %.2f WHERE prize_id = %d AND steamid = '%s'", f, g_iQPrize, szE);
			SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
			TrieIterNext(it);
		}
		TrieIterDestroy(it);
	}
	for (new id = 1; id <= MaxClients; id++) {
		if (is_user_connected(id) && q_side(id) != TEAM_UNASSIGNED) q_place(id);
	}
	chat_all("The ^4%d minute^1 mix starts in ^35 seconds^1. Good luck!", floatround(PRIZE_WINTIME));
	g_bQReady[0] = g_bQReady[1] = true;
	remove_task(TASK_QSTART);
	set_task(5.0, "taskQStart", TASK_QSTART);
}

public OnLJDamage(victim, inflictor, attacker, Float:fDamage, bitsDamage) {
	if (g_bLJRound) {
		SetHookChainReturn(ATYPE_INTEGER, 0);
		return HC_SUPERCEDE;
	}
	return HC_CONTINUE;
}

q_prize_strike(const szSteam[], const szName[]) {
	if (!g_bDb) return;
	new szE[80], szR[96], szRE[200], szQ[700], t = get_systime();
	sql_escape(szSteam, szE, charsmax(szE));
	formatex(szR, charsmax(szR), "left prize match #%d", g_iQPrize);
	sql_escape(szR, szRE, charsmax(szRE));
	// until_at is set first, from the old strikes (MySQL applies the SETs in order).
	formatex(szQ, charsmax(szQ),
		"INSERT INTO kt_prize_strikes (steamid, strikes, last_at, until_at, reason) VALUES ('%s', 1, %d, %d, '%s') ON DUPLICATE KEY UPDATE until_at = %d + LEAST(768, 24 * POW(2, IF(last_at < %d, 0, strikes))) * 3600, strikes = IF(last_at < %d, 1, strikes + 1), last_at = %d, reason = VALUES(reason)",
		szE, t, t + 86400, szRE, t, t - 60 * 86400, t - 60 * 86400, t);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	formatex(szQ, charsmax(szQ), "UPDATE kt_prize_players SET left_game = 1 WHERE prize_id = %d AND steamid = '%s'", g_iQPrize, szE);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	log_action("KAYTOS", "prize_leave", szSteam, szName, szR);
	chat_all("^3%s^1 did not come back and is ^4banned from prize matches^1 (24 hours, doubling every time) and gets no share of the prize.", szName);
}

q_prize_finish(iWin) {
	if (!g_bDb || !g_iQId) return;
	new szNote[64], szE[140], szQ[400];
	if (iWin) formatex(szNote, charsmax(szNote), "%s won", g_szQTeamName[iWin]);
	else copy(szNote, charsmax(szNote), "Draw");
	sql_escape(szNote, szE, charsmax(szE));
	// Winner and "done" in one statement, so the site never sees one without the other.
	formatex(szQ, charsmax(szQ),
		"UPDATE kt_prize p JOIN kt_qmatch q ON q.id = p.qmatch_id SET p.winner = %d, q.state = 'done', q.note = '%s', q.updated = %d WHERE q.id = %d AND q.state IN ('server', 'playing')",
		iWin, szE, get_systime(), g_iQId);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	if (iWin) {
		chat_all("^4%s^1 wins ^3%s^1! Winners: send your PayPal on the match page at ^4kaytos.xyz^1 to get your share.", g_szQTeamName[iWin], g_szQPrizeText);
	} else {
		chat_all("The prize match ended in a draw.");
	}
}

/* ------------------------------------------------------------------ */
/* Long jumps: measured in warm-up and in the LJ round                 */
/* ------------------------------------------------------------------ */

public OnLJThink(id) {
	if (!is_user_alive(id) || is_user_bot(id)) {
		g_bLJAir[id] = false;
		return HC_CONTINUE;
	}
	new Float:o[3], Float:v[3], Float:mins[3];
	get_entvar(id, var_origin, o);
	get_entvar(id, var_velocity, v);
	get_entvar(id, var_mins, mins);
	o[2] += mins[2];   // feet
	new bool:bGround = bool:(get_entvar(id, var_flags) & FL_ONGROUND);
	new Float:t = get_gametime();
	new bool:bActive = g_bLJRound || !mix_running();

	if (!bActive) {
		g_bLJAir[id] = false;
	} else if (g_bLJLastGround[id] && !bGround) {
		// Left the ground: a jump if going up, walking, not in water and normal gravity.
		if (v[2] > 0.0 && get_entvar(id, var_movetype) == MOVETYPE_WALK && get_entvar(id, var_waterlevel) == 0
			&& lj_gravity(id) == 1.0) {
			g_bLJAir[id] = true;
			g_bLJOk[id] = (t - g_fLJGroundAt[id]) >= 0.08;   // a bunny hop is not a long jump
			g_fLJFrom[id] = g_fLJLast[id];
			g_fLJPre[id] = floatsqroot(g_fLJLastVel[id][0] * g_fLJLastVel[id][0] + g_fLJLastVel[id][1] * g_fLJLastVel[id][1]);
			g_fLJAirAt[id] = t;
		}
	} else if (g_bLJAir[id] && !bGround) {
		new Float:bv[3];
		get_entvar(id, var_basevelocity, bv);
		if (get_entvar(id, var_movetype) != MOVETYPE_WALK || get_entvar(id, var_waterlevel) > 0
			|| bv[0] != 0.0 || bv[1] != 0.0 || bv[2] != 0.0 || get_distance_f(o, g_fLJLast[id]) > 40.0) {
			g_bLJOk[id] = false;
		}
		if (t - g_fLJAirAt[id] > 1.2) {
			g_bLJAir[id] = false;
		}
	} else if (g_bLJAir[id] && bGround) {
		g_bLJAir[id] = false;
		if (g_bLJOk[id]) {
			lj_landed(id, o, t);
		}
	}
	if (bGround && !g_bLJLastGround[id]) {
		g_fLJGroundAt[id] = t;
	}
	g_fLJLast[id] = o;
	g_fLJLastVel[id] = v;
	g_bLJLastGround[id] = bGround;
	return HC_CONTINUE;
}

// 0 means normal gravity for players.
Float:lj_gravity(id) {
	new Float:g = Float:get_entvar(id, var_gravity);
	return g == 0.0 ? 1.0 : g;
}

lj_landed(id, const Float:fNow[3], Float:t) {
	new Float:z0 = g_fLJFrom[id][2];
	if (floatabs(fNow[2] - z0) > 1.0) {
		return;   // landed higher or lower: not a long jump
	}
	new Float:fAir = t - g_fLJAirAt[id];
	if (fAir < 0.5 || fAir > 0.95) {
		return;
	}
	// Where the feet crossed the take-off height, between the last air frame and now.
	new Float:p[3], Float:v[3];
	p = g_fLJLast[id];
	v = g_fLJLastVel[id];
	new Float:g = 800.0 * lj_gravity(id);
	new Float:c = p[2] - z0;
	new Float:disc = v[2] * v[2] + 2.0 * g * floatmax(c, 0.0);
	new Float:dt = (v[2] + floatsqroot(disc)) / g;
	if (dt < 0.0 || dt > 0.03) dt = 0.0;
	new Float:dx = p[0] + v[0] * dt - g_fLJFrom[id][0];
	new Float:dy = p[1] + v[1] * dt - g_fLJFrom[id][1];
	new Float:fDist = floatsqroot(dx * dx + dy * dy) + 32.0;
	if (fDist < LJ_MIN || fDist > LJ_MAX) {
		return;
	}
	lj_count(id, fDist, g_fLJPre[id]);
}

lj_count(id, Float:fDist, Float:fPre) {
	new szSteam[STEAM_LEN];
	get_user_authid(id, szSteam, charsmax(szSteam));
	new iPrize = 0;
	if (g_bLJRound && q_side(id) != TEAM_UNASSIGNED) {
		if (TrieKeyExists(g_tLJRound, szSteam)) {
			client_print_color(id, print_team_default, "^4[KAYTOS]^1 LJ ^4%.2f^1 - but your round jump is already in.", fDist);
			return;
		}
		TrieSetCell(g_tLJRound, szSteam, fDist);
		iPrize = g_iQPrize;
		new iTeam;
		TrieGetCell(g_tQTeam, szSteam, iTeam);
		chat_all("^3%n^1 (%s): ^4%.2f^1 LJ  (pre %.0f)", id, g_szQTeamName[iTeam == 2 ? 2 : 1], fDist, fPre);
		lj_hud();
	} else {
		if (g_bLJMsg[id]) {
			client_print_color(id, print_team_default, "^4[KAYTOS]^1 LJ ^4%.2f^1 units (pre %.0f). ^3/lj^1 turns these off.", fDist, fPre);
		}
		if (fDist >= 250.0) {
			chat_all("^3%n^1 landed a ^4%.2f^1 long jump!", id, fDist);
		}
	}
	if (!g_bDb || !valid_steam(szSteam)) return;
	new szName[MAX_NAME_LENGTH], szE[2][80], szQ[600], t = get_systime();
	get_user_name(id, szName, charsmax(szName));
	sql_escape(szSteam, szE[0], charsmax(szE[]));
	sql_escape(szName, szE[1], charsmax(szE[]));
	formatex(szQ, charsmax(szQ), "INSERT INTO kt_lj_jumps (steamid, name, dist, pre, prize_id, at) VALUES ('%s', '%s', %.2f, %.1f, %d, %d)",
		szE[0], szE[1], fDist, fPre, iPrize, t);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
	formatex(szQ, charsmax(szQ),
		"INSERT INTO kt_lj (steamid, name, best, best_pre, best_at, jumps) VALUES ('%s', '%s', %.2f, %.1f, %d, 1) ON DUPLICATE KEY UPDATE best_pre = IF(%.2f > best, %.1f, best_pre), best_at = IF(%.2f > best, %d, best_at), best = GREATEST(best, %.2f), jumps = jumps + 1, name = VALUES(name)",
		szE[0], szE[1], fDist, fPre, t, fDist, fPre, fDist, t, fDist);
	SQL_ThreadQuery(g_hTuple, "qhIgnore", szQ);
}

public cmdLJToggle(id) {
	g_bLJMsg[id] = !g_bLJMsg[id];
	client_print_color(id, print_team_default, "^4[KAYTOS]^1 Long jump messages are now ^3%s^1.", g_bLJMsg[id] ? "on" : "off");
	return PLUGIN_HANDLED;
}

public cmdLJMine(id) {
	if (!g_bDb) return PLUGIN_HANDLED;
	new szSteam[STEAM_LEN], szE[80], szQ[200], d[1];
	get_user_authid(id, szSteam, charsmax(szSteam));
	sql_escape(szSteam, szE, charsmax(szE));
	d[0] = get_user_userid(id);
	formatex(szQ, charsmax(szQ), "SELECT best, best_pre, jumps FROM kt_lj WHERE steamid = '%s'", szE);
	SQL_ThreadQuery(g_hTuple, "qhLJMine", szQ, d, sizeof(d));
	return PLUGIN_HANDLED;
}

public qhLJMine(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	new id = find_player_ex(FindPlayer_MatchUserId, data[0]);
	if (!id || failstate != TQUERY_SUCCESS) return;
	if (!SQL_NumResults(query)) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 No long jumps yet - jump over %.0f units in warm-up.", LJ_MIN);
		return;
	}
	new Float:fBest, Float:fPre;
	SQL_ReadResult(query, 0, fBest);
	SQL_ReadResult(query, 1, fPre);
	client_print_color(id, print_team_default, "^4[KAYTOS]^1 Your best LJ: ^4%.2f^1 (pre %.0f) - %d long jumps.", fBest, fPre, SQL_ReadResult(query, 2));
}

public cmdLJTop(id) {
	if (!g_bDb) return PLUGIN_HANDLED;
	new d[1];
	d[0] = get_user_userid(id);
	SQL_ThreadQuery(g_hTuple, "qhLJTop", "SELECT name, best FROM kt_lj WHERE best > 0 ORDER BY best DESC LIMIT 5", d, sizeof(d));
	return PLUGIN_HANDLED;
}

public qhLJTop(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime) {
	new id = find_player_ex(FindPlayer_MatchUserId, data[0]);
	if (!id || failstate != TQUERY_SUCCESS) return;
	new szLine[190], szName[32], Float:f, n = 1, len;
	len = formatex(szLine, charsmax(szLine), "^4[KAYTOS]^1 Top LJ:");
	while (SQL_MoreResults(query) && n <= 5) {
		SQL_ReadResult(query, 0, szName, charsmax(szName));
		SQL_ReadResult(query, 1, f);
		len += formatex(szLine[len], charsmax(szLine) - len, " ^3%d.^1 %s ^4%.1f^1", n++, szName, f);
		SQL_NextRow(query);
	}
	client_print_color(id, print_team_default, "%s", n == 1 ? "^4[KAYTOS]^1 No long jumps yet." : szLine);
}

/* ---- solid team colour models in prize matches ---- */

public OnPrizeSpawn(id) {
	if (!g_iQPrize || !g_bPrizeModels || !is_user_alive(id)) {
		return HC_CONTINUE;
	}
	prize_model_apply(id);
	return HC_CONTINUE;
}

prize_model_apply(id) {
	new TeamName:team = TeamName:get_member(id, m_iTeam);
	new ModelName:cls = ModelName:get_member(id, m_iModelName);
	new k = id % 4;
	if (team == TEAM_CT) {
		switch (cls) {
			case MODEL_CT_URBAN: k = 0;
			case MODEL_CT_GSG9: k = 1;
			case MODEL_CT_SAS: k = 2;
			case MODEL_CT_GIGN: k = 3;
		}
		rg_set_user_model(id, PRIZE_CT_MODELS[k], true);
	} else if (team == TEAM_TERRORIST) {
		switch (cls) {
			case MODEL_T_TERROR: k = 0;
			case MODEL_T_LEET: k = 1;
			case MODEL_T_ARCTIC: k = 2;
			case MODEL_T_GUERILLA: k = 3;
		}
		rg_set_user_model(id, PRIZE_T_MODELS[k], true);
	}
}

prize_models_reset() {
	if (!g_bPrizeModels) return;
	for (new id = 1; id <= MaxClients; id++) {
		if (is_user_connected(id) && !is_user_hltv(id)) rg_reset_user_model(id, true);
	}
}
