/*
 * HnsMatchParses - round-by-round history of finished mixes.
 *
 * Say /parses -> list of recent mixes -> pick one -> "Final result" or "Round 1..N".
 * Each choice opens a window with the per-player stats for the whole mix or that round.
 *
 * Stats come from HnsMatchStats (STATS_ROUND natives), read at the end of every round.
 * IMPORTANT: this plugin must be listed ABOVE HnsMatchStats.amxx in plugins.ini,
 * because HnsMatchStats clears the round stats in the same round-end event.
 *
 * Matches are saved as JSON in addons/amxmodx/data/hns_parses/ so they survive map changes.
 */

#pragma dynamic 32768

#include <amxmodx>
#include <amxmisc>
#include <reapi>
#include <json>
#include <hns_matchsystem>
#include <hns_matchsystem_stats>

#define PLUGIN  "Match: Parses"
#define VERSION "1.0"
#define AUTHOR  "OpenHNS addon"

#define MAX_FILES     64
#define FILE_LEN      48
#define ITEMS_PER_PAGE 7

// One per-player entry inside a round: [player index, side, stats...]
#define E_PLAYER 0
#define E_SIDE   1
#define E_STAT   2

#define SIDE_TT 1
#define SIDE_CT 2

#define PT_A 1
#define PT_B 2

// Per-player round stats, in the order they are saved.
#define RS_SURV      0  // survive time as TT (seconds)
#define RS_KILLS     1  // kills as CT
#define RS_DEATHS    2  // deaths as CT
#define RS_ASSISTS   3  // assists as CT
#define RS_STABS     4  // stabs as CT
#define RS_DMG       5  // knife damage as CT
#define RS_FALL      6  // fall damage (TT + CT)
#define RS_FLASHTIME 7  // time CTs were blinded by this player's flashes
#define RS_FLASHES   8  // flashbangs thrown
#define RS_BLINDED   9  // CTs blinded
#define RS_OWNAGES   10
#define RS_LASTTT    11 // time as the last alive TT
#define RSTAT        12 // number of stats

new g_szPrefix[24];
new g_pKeep;
new g_szDir[128];
new g_iMyId;

new bool:g_bActive;
new bool:g_bRoundOpen;
new g_iPendingScore = -1;

new JSON:g_jMatch = Invalid_JSON;
new JSON:g_jPlayers = Invalid_JSON;
new JSON:g_jRounds = Invalid_JSON;
new Trie:g_tPlayers;
new g_hSavedForward;

new JSON:g_jView[MAX_PLAYERS + 1];
new g_szViewFile[MAX_PLAYERS + 1][FILE_LEN];

public plugin_init() {
	g_iMyId = register_plugin(PLUGIN, VERSION, AUTHOR);

	register_clcmd("say /parses", "cmdParses");
	register_clcmd("say_team /parses", "cmdParses");
	register_clcmd("say .parses", "cmdParses");
	register_clcmd("say /parse", "cmdParses");
	register_clcmd("say_team /parse", "cmdParses");
	register_clcmd("parses", "cmdParses");

	g_pKeep = create_cvar("hns_parses_keep", "10", FCVAR_NONE, "How many recent mixes /parses keeps", true, 1.0, true, 50.0);

	g_tPlayers = TrieCreate();
	g_hSavedForward = CreateMultiForward("hns_parses_saved", ET_IGNORE, FP_STRING);

	for (new i = 0; i <= MAX_PLAYERS; i++) {
		g_jView[i] = Invalid_JSON;
	}

	get_datadir(g_szDir, charsmax(g_szDir));
	add(g_szDir, charsmax(g_szDir), "/hns_parses");
	if (!dir_exists(g_szDir)) {
		mkdir(g_szDir);
	}
}

public plugin_cfg() {
	hns_get_prefix(g_szPrefix, charsmax(g_szPrefix));

	new iStatsId = find_plugin_byfile("HnsMatchStats.amxx");
	if (iStatsId == -1) {
		log_amx("HnsMatchStats.amxx is not loaded - /parses has no stats to record.");
	} else if (iStatsId < g_iMyId) {
		log_amx("WARNING: HnsMatchParses.amxx must be ABOVE HnsMatchStats.amxx in plugins.ini, otherwise every round is recorded as zero.");
	}
}

public plugin_end() {
	if (g_bActive && g_jRounds != Invalid_JSON && json_array_get_count(g_jRounds) > 0) {
		apply_pending_score();
		save_match("unfinished", 0);
	}
	free_match();

	for (new i = 0; i <= MAX_PLAYERS; i++) {
		free_view(i);
	}
	TrieDestroy(g_tPlayers);
}

public client_disconnected(id) {
	free_view(id);
}

/* ------------------------------------------------------------------ */
/* Recording                                                           */
/* ------------------------------------------------------------------ */

public hns_match_started() {
	free_match();

	new szDate[32], szMap[64];
	format_time(szDate, charsmax(szDate), "%Y-%m-%d %H:%M");
	get_mapname(szMap, charsmax(szMap));

	g_jMatch = json_init_object();
	json_object_set_number(g_jMatch, "v", 1);
	json_object_set_string(g_jMatch, "date", szDate);
	json_object_set_string(g_jMatch, "map", szMap);
	json_object_set_number(g_jMatch, "start", get_systime());
	json_object_set_number(g_jMatch, "rules", _:hns_get_rules());

	g_jPlayers = json_init_array();
	json_object_set_value(g_jMatch, "players", g_jPlayers);

	g_jRounds = json_init_array();
	json_object_set_value(g_jMatch, "rounds", g_jRounds);

	TrieClear(g_tPlayers);

	g_bActive = true;
	g_bRoundOpen = false;
	g_iPendingScore = -1;
}

public hns_round_start() {
	if (!g_bActive || hns_get_mode() != MODE_MIX) {
		return;
	}

	// The previous round's score is updated after hns_round_end, so read it now.
	apply_pending_score();

	g_bRoundOpen = (hns_get_state() == STATE_ENABLED);
}

public hns_match_reset_round() {
	// Round restarted or mix paused: this round does not count.
	g_bRoundOpen = false;
}

public hns_round_end() {
	if (!g_bActive || !g_bRoundOpen) {
		return;
	}
	g_bRoundOpen = false;

	if (hns_get_mode() != MODE_MIX || hns_get_state() != STATE_ENABLED) {
		return;
	}

	capture_round();
}

public hns_match_finished(iWinTeam) {
	if (!g_bActive) {
		return;
	}

	// Mix ended in the middle of a round (surrender, timer cap, unreachable lead).
	if (g_bRoundOpen && hns_get_mode() == MODE_MIX) {
		g_bRoundOpen = false;
		capture_round();
	}

	apply_pending_score();

	new iTT = get_tt_team();
	new iWinner = (iWinTeam == 1) ? iTT : other_team(iTT);

	if (json_array_get_count(g_jRounds) > 0) {
		save_match("finished", iWinner);
	}

	free_match();
}

public hns_match_canceled() {
	if (!g_bActive) {
		return;
	}

	if (json_array_get_count(g_jRounds) > 0) {
		apply_pending_score();
		save_match("stopped", 0);
	}

	free_match();
}

capture_round() {
	new iTT = get_tt_team();

	new JSON:jRound = json_init_object();
	json_object_set_number(jRound, "tt", iTT);
	json_object_set_real(jRound, "a", hns_get_score_a());
	json_object_set_real(jRound, "b", hns_get_score_b());

	new JSON:jStats = json_init_array();
	new iCount;

	new iPlayers[MAX_PLAYERS], iNum;
	get_players(iPlayers, iNum, "ch");

	for (new i = 0; i < iNum; i++) {
		new id = iPlayers[i];
		new TeamName:iTeam = TeamName:rg_get_user_team(id);

		if (iTeam != TEAM_TERRORIST && iTeam != TEAM_CT) {
			continue;
		}

		new iSide = (iTeam == TEAM_TERRORIST) ? SIDE_TT : SIDE_CT;
		new iPTeam = (iSide == SIDE_TT) ? iTT : other_team(iTT);

		new JSON:jEntry = json_init_array();
		json_array_append_number(jEntry, get_player_index(id, iPTeam));
		json_array_append_number(jEntry, iSide);
		json_array_append_real(jEntry, hns_get_stats_surv(STATS_ROUND, id));
		json_array_append_real(jEntry, float(hns_get_stats_kills(STATS_ROUND, id)));
		json_array_append_real(jEntry, float(hns_get_stats_deaths(STATS_ROUND, id)));
		json_array_append_real(jEntry, float(hns_get_stats_assists(STATS_ROUND, id)));
		json_array_append_real(jEntry, float(hns_get_stats_stabs(STATS_ROUND, id)));
		json_array_append_real(jEntry, float(hns_get_stats_damage(STATS_ROUND, id)));
		json_array_append_real(jEntry, float(hns_get_stats_falldmg_ct(STATS_ROUND, id) + hns_get_stats_falldmg_tt(STATS_ROUND, id)));
		json_array_append_real(jEntry, hns_get_stats_flashtime(STATS_ROUND, id));
		json_array_append_real(jEntry, float(hns_get_stats_flash(STATS_ROUND, id)));
		json_array_append_real(jEntry, float(hns_get_stats_flashcount(STATS_ROUND, id)));
		json_array_append_real(jEntry, float(hns_get_stats_ownages(STATS_ROUND, id)));
		json_array_append_real(jEntry, hns_get_stats_last_tt_time(STATS_ROUND, id));

		json_array_append_value(jStats, jEntry);
		json_free(jEntry);
		iCount++;
	}

	json_object_set_value(jRound, "s", jStats);
	json_free(jStats);

	if (iCount > 0) {
		json_array_append_value(g_jRounds, jRound);
		g_iPendingScore = json_array_get_count(g_jRounds) - 1;
	}

	json_free(jRound);
}

apply_pending_score() {
	if (g_iPendingScore < 0 || g_jRounds == Invalid_JSON) {
		return;
	}

	new JSON:jRound = json_array_get_value(g_jRounds, g_iPendingScore);
	if (jRound != Invalid_JSON) {
		json_object_set_real(jRound, "a", hns_get_score_a());
		json_object_set_real(jRound, "b", hns_get_score_b());
		json_free(jRound);
	}
	g_iPendingScore = -1;
}

get_player_index(id, iPTeam) {
	new szKey[64], szName[MAX_NAME_LENGTH];
	get_user_name(id, szName, charsmax(szName));
	get_user_authid(id, szKey, charsmax(szKey));

	// Bots and LAN/unauthenticated clients share an authid, so tell them apart by name.
	if (is_user_bot(id) || containi(szKey, "LAN") != -1 || containi(szKey, "PENDING") != -1 || containi(szKey, "UNKNOWN") != -1 || !szKey[0]) {
		formatex(szKey, charsmax(szKey), "n:%s", szName);
	}

	new iIndex;
	if (TrieGetCell(g_tPlayers, szKey, iIndex)) {
		new JSON:jPlayer = json_array_get_value(g_jPlayers, iIndex);
		if (jPlayer != Invalid_JSON) {
			json_object_set_string(jPlayer, "name", szName);
			json_free(jPlayer);
		}
		return iIndex;
	}

	new szSteam[MAX_AUTHID_LENGTH];
	get_user_authid(id, szSteam, charsmax(szSteam));

	new JSON:jPlayer = json_init_object();
	json_object_set_string(jPlayer, "name", szName);
	json_object_set_string(jPlayer, "steam", szSteam);
	json_object_set_number(jPlayer, "team", iPTeam);
	json_array_append_value(g_jPlayers, jPlayer);
	json_free(jPlayer);

	iIndex = json_array_get_count(g_jPlayers) - 1;
	TrieSetCell(g_tPlayers, szKey, iIndex);
	return iIndex;
}

save_match(const szResult[], iWinner) {
	json_object_set_string(g_jMatch, "result", szResult);
	json_object_set_number(g_jMatch, "winner", iWinner);
	json_object_set_real(g_jMatch, "a", hns_get_score_a());
	json_object_set_real(g_jMatch, "b", hns_get_score_b());

	new szFile[FILE_LEN], szPath[192];
	formatex(szFile, charsmax(szFile), "match_%d.json", get_systime());
	formatex(szPath, charsmax(szPath), "%s/%s", g_szDir, szFile);

	if (!json_serial_to_file(g_jMatch, szPath)) {
		log_amx("Could not save mix to %s", szPath);
		return;
	}

	prune_old();

	// Let other plugins (KaytosCore) upload the saved mix.
	ExecuteForward(g_hSavedForward, _, szFile);

	if (equal(szResult, "finished")) {
		client_print_color(0, print_team_blue, "%s Mix saved. Type ^3/parses^1 to see it round by round.", g_szPrefix);
	}
}

free_match() {
	if (g_jPlayers != Invalid_JSON) json_free(g_jPlayers);
	if (g_jRounds != Invalid_JSON) json_free(g_jRounds);
	if (g_jMatch != Invalid_JSON) json_free(g_jMatch);

	g_jPlayers = Invalid_JSON;
	g_jRounds = Invalid_JSON;
	g_jMatch = Invalid_JSON;

	g_bActive = false;
	g_bRoundOpen = false;
	g_iPendingScore = -1;
}

/* ------------------------------------------------------------------ */
/* Files                                                               */
/* ------------------------------------------------------------------ */

// Fills szFiles newest first, returns the count.
list_match_files(szFiles[][FILE_LEN], iMax) {
	new iCount;
	new szName[FILE_LEN];
	new iDir = open_dir(g_szDir, szName, charsmax(szName));
	if (!iDir) {
		return 0;
	}

	do {
		new iLen = strlen(szName);
		if (iLen > 11 && equal(szName, "match_", 6) && equal(szName[iLen - 5], ".json") && iCount < iMax) {
			copy(szFiles[iCount], FILE_LEN - 1, szName);
			iCount++;
		}
	} while (next_file(iDir, szName, charsmax(szName)));

	close_dir(iDir);

	// Newest first (file names carry the save timestamp).
	new szTmp[FILE_LEN];
	for (new i = 0; i < iCount - 1; i++) {
		for (new j = i + 1; j < iCount; j++) {
			if (strcmp(szFiles[j], szFiles[i]) > 0) {
				copy(szTmp, charsmax(szTmp), szFiles[i]);
				copy(szFiles[i], FILE_LEN - 1, szFiles[j]);
				copy(szFiles[j], FILE_LEN - 1, szTmp);
			}
		}
	}
	return iCount;
}

prune_old() {
	new szFiles[MAX_FILES][FILE_LEN];
	new iCount = list_match_files(szFiles, MAX_FILES);
	new iKeep = get_pcvar_num(g_pKeep);

	new szPath[192];
	for (new i = iKeep; i < iCount; i++) {
		formatex(szPath, charsmax(szPath), "%s/%s", g_szDir, szFiles[i]);
		delete_file(szPath);
	}
}

/* ------------------------------------------------------------------ */
/* Menus                                                               */
/* ------------------------------------------------------------------ */

public cmdParses(id) {
	new szFiles[MAX_FILES][FILE_LEN];
	new iCount = list_match_files(szFiles, MAX_FILES);
	new iKeep = get_pcvar_num(g_pKeep);
	if (iCount > iKeep) {
		iCount = iKeep;
	}

	if (!iCount) {
		client_print_color(id, print_team_blue, "%s No mixes recorded yet. A mix shows up here when it ends.", g_szPrefix);
		return PLUGIN_HANDLED;
	}

	new iMenu = menu_create("\yRecent mixes", "menuMatches");

	new szPath[192], szItem[128], szDate[32], szMap[48], szA[16], szB[16], szResult[16];
	for (new i = 0; i < iCount; i++) {
		formatex(szPath, charsmax(szPath), "%s/%s", g_szDir, szFiles[i]);
		new JSON:jMatch = json_parse(szPath, true);
		if (jMatch == Invalid_JSON) {
			continue;
		}

		json_object_get_string(jMatch, "date", szDate, charsmax(szDate));
		json_object_get_string(jMatch, "map", szMap, charsmax(szMap));
		json_object_get_string(jMatch, "result", szResult, charsmax(szResult));
		new iRules = json_object_get_number(jMatch, "rules");
		fmt_score(iRules, json_object_get_real(jMatch, "a"), szA, charsmax(szA));
		fmt_score(iRules, json_object_get_real(jMatch, "b"), szB, charsmax(szB));

		// "12-09 18:40" from "2026-12-09 18:40"
		formatex(szItem, charsmax(szItem), "%s \d%s\w  A %s - %s B%s",
			szDate[5], szMap, szA, szB, equal(szResult, "finished") ? "" : " \r(not finished)");

		menu_additem(iMenu, szItem, szFiles[i]);
		json_free(jMatch);
	}

	menu_setprop(iMenu, MPROP_EXITNAME, "Close");
	menu_display(id, iMenu);
	return PLUGIN_HANDLED;
}

public menuMatches(id, iMenu, iItem) {
	if (iItem == MENU_EXIT) {
		menu_destroy(iMenu);
		return PLUGIN_HANDLED;
	}

	new szFile[FILE_LEN], iAccess, iCallback;
	menu_item_getinfo(iMenu, iItem, iAccess, szFile, charsmax(szFile), _, _, iCallback);
	menu_destroy(iMenu);

	free_view(id);

	new szPath[192];
	formatex(szPath, charsmax(szPath), "%s/%s", g_szDir, szFile);
	g_jView[id] = json_parse(szPath, true);

	if (g_jView[id] == Invalid_JSON) {
		client_print_color(id, print_team_blue, "%s That mix could not be read.", g_szPrefix);
		return PLUGIN_HANDLED;
	}

	copy(g_szViewFile[id], charsmax(g_szViewFile[]), szFile);
	show_overview(id);
	show_round_menu(id, 0);
	return PLUGIN_HANDLED;
}

show_round_menu(id, iPage) {
	new JSON:jMatch = g_jView[id];
	if (jMatch == Invalid_JSON) {
		return;
	}

	new szMap[48], szA[16], szB[16], szTitle[160];
	json_object_get_string(jMatch, "map", szMap, charsmax(szMap));
	new iRules = json_object_get_number(jMatch, "rules");
	fmt_score(iRules, json_object_get_real(jMatch, "a"), szA, charsmax(szA));
	fmt_score(iRules, json_object_get_real(jMatch, "b"), szB, charsmax(szB));
	formatex(szTitle, charsmax(szTitle), "\yMix on %s^n\wFinal: A %s - %s B", szMap, szA, szB);

	new iMenu = menu_create(szTitle, "menuRounds");
	menu_additem(iMenu, "Final result (all rounds)", "-1");

	new JSON:jRounds = json_object_get_value(jMatch, "rounds");
	new iRounds = json_array_get_count(jRounds);
	new szItem[64], szInfo[8];

	for (new r = 0; r < iRounds; r++) {
		new JSON:jRound = json_array_get_value(jRounds, r);
		new iTT = json_object_get_number(jRound, "tt");
		json_free(jRound);

		formatex(szItem, charsmax(szItem), "Round %d \d(TT: Team %s)", r + 1, iTT == PT_A ? "A" : "B");
		num_to_str(r, szInfo, charsmax(szInfo));
		menu_additem(iMenu, szItem, szInfo);
	}
	json_free(jRounds);

	menu_setprop(iMenu, MPROP_EXITNAME, "Close");
	menu_display(id, iMenu, iPage);
}

public menuRounds(id, iMenu, iItem) {
	if (iItem == MENU_EXIT) {
		menu_destroy(iMenu);
		free_view(id);
		return PLUGIN_HANDLED;
	}

	new szInfo[8], iAccess, iCallback;
	menu_item_getinfo(iMenu, iItem, iAccess, szInfo, charsmax(szInfo), _, _, iCallback);
	menu_destroy(iMenu);

	new iRound = str_to_num(szInfo);
	if (iRound < 0) {
		show_overview(id);
	} else {
		show_round(id, iRound);
	}

	// Keep the round list open so the next round is one key press away.
	show_round_menu(id, iItem / ITEMS_PER_PAGE);
	return PLUGIN_HANDLED;
}

/* ------------------------------------------------------------------ */
/* Windows (MOTD)                                                      */
/* ------------------------------------------------------------------ */

// Kept short: the game client only accepts ~1.5 KB per window.
new const MOTD_HEAD[] = "<meta charset=utf-8><style>body{background:#16181c;color:#ccc;font:11px Verdana}table{width:100%}td{padding:1px 3px;text-align:center}td:first-child{text-align:left}.h{color:#888}.a{color:#f96}.b{color:#7bf}</style>";

show_overview(id) {
	new JSON:jMatch = g_jView[id];
	if (jMatch == Invalid_JSON) {
		return;
	}

	new JSON:jPlayers = json_object_get_value(jMatch, "players");
	new JSON:jRounds = json_object_get_value(jMatch, "rounds");
	new iPlayers = min(json_array_get_count(jPlayers), MAX_PLAYERS);
	new iRounds = json_array_get_count(jRounds);

	// Sum every round per player.
	new Float:flTot[MAX_PLAYERS][RSTAT];
	for (new r = 0; r < iRounds; r++) {
		new JSON:jRound = json_array_get_value(jRounds, r);
		new JSON:jStats = json_object_get_value(jRound, "s");
		new iEntries = json_array_get_count(jStats);

		for (new e = 0; e < iEntries; e++) {
			new JSON:jEntry = json_array_get_value(jStats, e);
			new p = json_array_get_number(jEntry, E_PLAYER);
			if (0 <= p < iPlayers) {
				for (new s = 0; s < RSTAT; s++) {
					flTot[p][s] += json_array_get_real(jEntry, E_STAT + s);
				}
			}
			json_free(jEntry);
		}
		json_free(jStats);
		json_free(jRound);
	}

	new szMotd[MAX_MOTD_LENGTH], iLen;
	new szMap[48], szDate[32], szResult[16], szA[16], szB[16];
	json_object_get_string(jMatch, "map", szMap, charsmax(szMap));
	json_object_get_string(jMatch, "date", szDate, charsmax(szDate));
	json_object_get_string(jMatch, "result", szResult, charsmax(szResult));
	new iRules = json_object_get_number(jMatch, "rules");
	new iWinner = json_object_get_number(jMatch, "winner");
	fmt_score(iRules, json_object_get_real(jMatch, "a"), szA, charsmax(szA));
	fmt_score(iRules, json_object_get_real(jMatch, "b"), szB, charsmax(szB));

	new szRules[16];
	rules_name(iRules, szRules, charsmax(szRules));
	iLen = formatex(szMotd, charsmax(szMotd), "%s<b>Final result</b> - %s - %s<br>%s, %d rounds, ",
		MOTD_HEAD, szMap, szDate, szRules, iRounds);

	if (iWinner == PT_A || iWinner == PT_B) {
		iLen += formatex(szMotd[iLen], charsmax(szMotd) - iLen, "Winner: <b class=%s>Team %s</b>", iWinner == PT_A ? "a" : "b", iWinner == PT_A ? "A" : "B");
	} else if (equal(szResult, "finished")) {
		iLen += formatex(szMotd[iLen], charsmax(szMotd) - iLen, "Draw");
	} else {
		iLen += formatex(szMotd[iLen], charsmax(szMotd) - iLen, "Not finished (%s)", szResult);
	}

	iLen += formatex(szMotd[iLen], charsmax(szMotd) - iLen,
		"<br>A %s - %s B<table><tr class=h><td>Player<td>SDA<td>Surv<td>K<td>D<td>A<td>Stabs<td>Dmg<td>Fall<td>Flash<td>Own",
		szA, szB);

	new bool:bCut;
	for (new t = PT_A; t <= PT_B; t++) {
		// Players of this team, best survive time first.
		new iOrder[MAX_PLAYERS], iNum;
		for (new p = 0; p < iPlayers; p++) {
			new JSON:jPlayer = json_array_get_value(jPlayers, p);
			new iTeam = json_object_get_number(jPlayer, "team");
			json_free(jPlayer);
			if (iTeam == t) {
				iOrder[iNum++] = p;
			}
		}
		for (new i = 0; i < iNum - 1; i++) {
			for (new j = i + 1; j < iNum; j++) {
				if (flTot[iOrder[j]][RS_SURV] > flTot[iOrder[i]][RS_SURV]) {
					new tmp = iOrder[i]; iOrder[i] = iOrder[j]; iOrder[j] = tmp;
				}
			}
		}

		if (!iNum) {
			continue;
		}

		new szRow[256];
		formatex(szRow, charsmax(szRow), "<tbody class=%s><tr><td colspan=11>Team %s", t == PT_A ? "a" : "b", t == PT_A ? "A" : "B");
		if (!append_fits(szMotd, iLen, szRow)) { bCut = true; break; }

		for (new i = 0; i < iNum; i++) {
			new p = iOrder[i];
			new szName[64], szSurv[16], szTmp[MAX_NAME_LENGTH];
			new JSON:jPlayer = json_array_get_value(jPlayers, p);
			json_object_get_string(jPlayer, "name", szTmp, charsmax(szTmp));
			json_free(jPlayer);
			html_name(szTmp, szName, charsmax(szName));
			fmt_time(flTot[p][RS_SURV], szSurv, charsmax(szSurv));

			new Float:flDeaths = flTot[p][RS_DEATHS];
			new Float:flSA = flTot[p][RS_STABS] + flTot[p][RS_ASSISTS];
			new Float:flSDA = (flDeaths > 0.0) ? flSA / flDeaths : flSA;

			formatex(szRow, charsmax(szRow), "<tr><td>%s<td>%.1f<td>%s<td>%d<td>%d<td>%d<td>%d<td>%d<td>%d<td>%.1f<td>%d",
				szName, flSDA, szSurv,
				floatround(flTot[p][RS_KILLS]), floatround(flDeaths), floatround(flTot[p][RS_ASSISTS]),
				floatround(flTot[p][RS_STABS]), floatround(flTot[p][RS_DMG]), floatround(flTot[p][RS_FALL]),
				flTot[p][RS_FLASHTIME], floatround(flTot[p][RS_OWNAGES]));

			if (!append_fits(szMotd, iLen, szRow)) { bCut = true; break; }
		}
		if (bCut) break;
	}

	finish_table(szMotd, iLen, bCut);

	json_free(jPlayers);
	json_free(jRounds);

	show_motd(id, szMotd, "Final result");
}

show_round(id, iRound) {
	new JSON:jMatch = g_jView[id];
	if (jMatch == Invalid_JSON) {
		return;
	}

	new JSON:jPlayers = json_object_get_value(jMatch, "players");
	new JSON:jRounds = json_object_get_value(jMatch, "rounds");
	new iRounds = json_array_get_count(jRounds);

	if (iRound < 0 || iRound >= iRounds) {
		json_free(jPlayers);
		json_free(jRounds);
		return;
	}

	new JSON:jRound = json_array_get_value(jRounds, iRound);
	new JSON:jStats = json_object_get_value(jRound, "s");
	new iEntries = min(json_array_get_count(jStats), MAX_PLAYERS);
	new iTT = json_object_get_number(jRound, "tt");
	new iRules = json_object_get_number(jMatch, "rules");

	new Float:flStat[MAX_PLAYERS][RSTAT], iPlayer[MAX_PLAYERS], iSide[MAX_PLAYERS];
	for (new e = 0; e < iEntries; e++) {
		new JSON:jEntry = json_array_get_value(jStats, e);
		iPlayer[e] = json_array_get_number(jEntry, E_PLAYER);
		iSide[e] = json_array_get_number(jEntry, E_SIDE);
		for (new s = 0; s < RSTAT; s++) {
			flStat[e][s] = json_array_get_real(jEntry, E_STAT + s);
		}
		json_free(jEntry);
	}

	new szMotd[MAX_MOTD_LENGTH], iLen;
	new szMap[48], szA[16], szB[16];
	json_object_get_string(jMatch, "map", szMap, charsmax(szMap));
	fmt_score(iRules, json_object_get_real(jRound, "a"), szA, charsmax(szA));
	fmt_score(iRules, json_object_get_real(jRound, "b"), szB, charsmax(szB));

	iLen = formatex(szMotd, charsmax(szMotd), "%s<b>Round %d of %d</b> - %s<br>Score after this round: A %s - %s B<table><tr class=h><td>Player<td>Surv<td>K<td>D<td>A<td>Stabs<td>Dmg<td>Fall<td>Flash<td>Own",
		MOTD_HEAD, iRound + 1, iRounds, szMap, szA, szB);

	new bool:bCut;
	for (new side = SIDE_TT; side <= SIDE_CT; side++) {
		new iTeam = (side == SIDE_TT) ? iTT : other_team(iTT);

		new iOrder[MAX_PLAYERS], iNum;
		for (new e = 0; e < iEntries; e++) {
			if (iSide[e] == side) {
				iOrder[iNum++] = e;
			}
		}
		// TT: longest survive first. CT: most kills, then stabs.
		for (new i = 0; i < iNum - 1; i++) {
			for (new j = i + 1; j < iNum; j++) {
				new a = iOrder[i], b = iOrder[j];
				new bool:bSwap;
				if (side == SIDE_TT) {
					bSwap = flStat[b][RS_SURV] > flStat[a][RS_SURV];
				} else {
					bSwap = flStat[b][RS_KILLS] > flStat[a][RS_KILLS] || (flStat[b][RS_KILLS] == flStat[a][RS_KILLS] && flStat[b][RS_STABS] > flStat[a][RS_STABS]);
				}
				if (bSwap) {
					iOrder[i] = b; iOrder[j] = a;
				}
			}
		}

		if (!iNum) {
			continue;
		}

		new szRow[256];
		formatex(szRow, charsmax(szRow), "<tbody class=%s><tr><td colspan=10>Team %s - %s",
			iTeam == PT_A ? "a" : "b", iTeam == PT_A ? "A" : "B", side == SIDE_TT ? "Terrorists" : "CT");
		if (!append_fits(szMotd, iLen, szRow)) { bCut = true; break; }

		for (new i = 0; i < iNum; i++) {
			new e = iOrder[i];
			new szName[64], szTmp[MAX_NAME_LENGTH];
			player_name(jPlayers, iPlayer[e], szTmp, charsmax(szTmp));
			html_name(szTmp, szName, charsmax(szName));

			if (side == SIDE_TT) {
				// Hiders: survive time, falls, flashes. CT-only columns stay empty.
				new szSurv[16];
				fmt_time(flStat[e][RS_SURV], szSurv, charsmax(szSurv));
				formatex(szRow, charsmax(szRow), "<tr><td>%s<td>%s<td><td><td><td><td><td>%d<td>%.1f<td>%d",
					szName, szSurv, floatround(flStat[e][RS_FALL]), flStat[e][RS_FLASHTIME], floatround(flStat[e][RS_OWNAGES]));
			} else {
				// Seekers: kills, deaths, assists, stabs, knife damage, falls.
				formatex(szRow, charsmax(szRow), "<tr><td>%s<td><td>%d<td>%d<td>%d<td>%d<td>%d<td>%d<td><td>%d",
					szName,
					floatround(flStat[e][RS_KILLS]), floatround(flStat[e][RS_DEATHS]), floatround(flStat[e][RS_ASSISTS]),
					floatround(flStat[e][RS_STABS]), floatround(flStat[e][RS_DMG]), floatround(flStat[e][RS_FALL]),
					floatround(flStat[e][RS_OWNAGES]));
			}

			if (!append_fits(szMotd, iLen, szRow)) { bCut = true; break; }
		}
		if (bCut) break;
	}

	finish_table(szMotd, iLen, bCut);

	json_free(jStats);
	json_free(jRound);
	json_free(jPlayers);
	json_free(jRounds);

	new szTitle[32];
	formatex(szTitle, charsmax(szTitle), "Round %d", iRound + 1);
	show_motd(id, szMotd, szTitle);
}

/* ------------------------------------------------------------------ */
/* Helpers                                                             */
/* ------------------------------------------------------------------ */

// Room kept at the end for "</table>" and the "more players" note.
#define MOTD_RESERVE 40

bool:append_fits(szMotd[MAX_MOTD_LENGTH], &iLen, const szRow[]) {
	new iRow = strlen(szRow);
	if (iLen + iRow + MOTD_RESERVE >= MAX_MOTD_LENGTH - 1) {
		return false;
	}
	iLen += copy(szMotd[iLen], MAX_MOTD_LENGTH - 1 - iLen, szRow);
	return true;
}

finish_table(szMotd[MAX_MOTD_LENGTH], &iLen, bool:bCut) {
	iLen += copy(szMotd[iLen], MAX_MOTD_LENGTH - 1 - iLen, "</table>");
	if (bCut) {
		iLen += copy(szMotd[iLen], MAX_MOTD_LENGTH - 1 - iLen, "<i>Some players hidden (window size limit)</i>");
	}
}

player_name(JSON:jPlayers, p, szOut[], iLen) {
	szOut[0] = EOS;
	if (p < 0 || p >= json_array_get_count(jPlayers)) {
		return;
	}
	new JSON:jPlayer = json_array_get_value(jPlayers, p);
	json_object_get_string(jPlayer, "name", szOut, iLen);
	json_free(jPlayer);
}

// Shortens to 16 bytes without splitting a UTF-8 character, then escapes HTML.
html_name(const szIn[], szOut[], iOutLen) {
	new iCut = strlen(szIn);
	new bool:bShort;
	if (iCut > 16) {
		iCut = 16;
		while (iCut > 0 && (szIn[iCut] & 0xC0) == 0x80) {
			iCut--;
		}
		bShort = true;
	}

	new o;
	for (new i = 0; i < iCut && o < iOutLen - 6; i++) {
		switch (szIn[i]) {
			case '<': o += copy(szOut[o], iOutLen - o, "&lt;");
			case '>': o += copy(szOut[o], iOutLen - o, "&gt;");
			case '&': o += copy(szOut[o], iOutLen - o, "&amp;");
			case '"': o += copy(szOut[o], iOutLen - o, "&quot;");
			default: szOut[o++] = szIn[i];
		}
	}
	if (bShort && o < iOutLen - 3) {
		szOut[o++] = '.';
		szOut[o++] = '.';
	}
	szOut[o] = EOS;
}

fmt_time(Float:flTime, szOut[], iLen) {
	new iSec = floatround(flTime, floatround_floor);
	if (iSec < 0) iSec = 0;
	formatex(szOut, iLen, "%d:%02d", iSec / 60, iSec % 60);
}

fmt_score(iRules, Float:flScore, szOut[], iLen) {
	if (iRules == _:RULES_DUEL) {
		formatex(szOut, iLen, "%d", floatround(flScore));
	} else {
		fmt_time(flScore, szOut, iLen);
	}
}

rules_name(iRules, szOut[], iLen) {
	switch (MATCH_RULES:iRules) {
		case RULES_MR: copy(szOut, iLen, "MR");
		case RULES_TIMER: copy(szOut, iLen, "Wintime");
		case RULES_DUEL: copy(szOut, iLen, "Duel");
		default: copy(szOut, iLen, "Mix");
	}
}

get_tt_team() {
	return (hns_get_is_team_tt() == HNS_TEAM_A) ? PT_A : PT_B;
}

other_team(iTeam) {
	return (iTeam == PT_A) ? PT_B : PT_A;
}

free_view(id) {
	if (g_jView[id] != Invalid_JSON) {
		json_free(g_jView[id]);
	}
	g_jView[id] = Invalid_JSON;
	g_szViewFile[id][0] = EOS;
}
