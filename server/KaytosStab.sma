// KAYTOS Stab (CS 1.6) - no more ghost stabs. Same rules as csgo/scripting/kaytos_stab.sp.
//
// The game looks for a knife target with a thin line, then sweeps a 32 x 32 x 36 box. Whatever the
// box touches FIRST takes the stab, so a wall, a ledge or a team mate swallows it. After a stab that
// hit no enemy this plugin looks again with only enemies counting:
//   - your crosshair is on the enemy's body and the body is within kt_stab_reach, or
//   - the game's own box would have reached him if nothing else had been in the way,
// and nothing solid stands between your eyes and him.
// It runs inside the attack itself, while the engine still has everyone rewound for the attacker's
// ping, and hits through the normal TraceAttack / TakeDamage path so modes, stats and godmode work.
//
// Stab recorder (kt_stab_log 1): every stab with an enemy close by becomes one line in
// addons/amxmodx/logs/kt_stabs_YYYYMM.csv, same columns as the CS:GO plugin: hit, saved, ghost (would
// have been saved, but kt_stab_fix is 0) or miss, the reason, distances, aim error, ping, positions.
// /ghost after a stab that felt wrong marks it. amx_stabs (admins) / kt_stabreport (console) sum it up.

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>
#include <reapi>
#include <xs>

#define STAB_RANGE 32.0
#define BODY_SLACK 2.0

#define NEAR_BODY 110.0
#define CLOSE_CALL 6.0

enum _:STAB_REC {
	R_TARGET,
	bool:R_CLEAR,
	Float:R_DIST,        // eyes to the nearest point of his body
	Float:R_AIMOFF,      // units the crosshair was beside the body
	Float:R_REACH,       // length of the crosshair line up to there
	Float:R_BOX,         // when the game's box touches him (-1 never), and what it touches before
	Float:R_WALL,
	Float:R_MATE,
	Float:R_EYE[3],
	Float:R_ANG[3],
	Float:R_POS[3],
	Float:R_MINZ,
	Float:R_MAXZ,
	Float:R_SPDA,
	Float:R_SPDV,
	R_FLAGSA,
	R_FLAGSV
};
new g_iHitWho[MAX_PLAYERS + 1], g_iStabId, g_iLastId[MAX_PLAYERS + 1], Float:g_fLastAt[MAX_PLAYERS + 1];
new g_pLog;

new bool:g_bHit[MAX_PLAYERS + 1];
new bool:g_bInStab[MAX_PLAYERS + 1];
new g_iStabs, g_iGameHits, g_iSaved;
new g_pFix, g_pReach, g_pDebug;

public plugin_init() {
	register_plugin("KAYTOS Stab", "1.1.0", "KAYTOS");
	g_pFix = register_cvar("kt_stab_fix", "1");        // 0 = plain CS 1.6
	g_pReach = register_cvar("kt_stab_reach", "48");   // a normal stab reaches 48 face to face
	g_pDebug = register_cvar("kt_stab_debug", "0");    // 1 = tell the attacker when a ghost stab was saved
	g_pLog = register_cvar("kt_stab_log", "1");        // 1 = write every stab near an enemy to the csv
	register_srvcmd("kt_stabinfo", "cmdInfo");
	register_srvcmd("kt_stabreport", "cmdReportServer");
	register_concmd("amx_stabs", "cmdReport", ADMIN_KICK, "- sums up the recorded stabs of this month");
	register_clcmd("say /ghost", "cmdGhost");
	register_clcmd("say_team /ghost", "cmdGhost");
	register_clcmd("say !ghost", "cmdGhost");
	register_clcmd("say_team !ghost", "cmdGhost");

	RegisterHam(Ham_Weapon_SecondaryAttack, "weapon_knife", "hamStabPre", false);
	RegisterHam(Ham_Weapon_SecondaryAttack, "weapon_knife", "hamStabPost", true);
	RegisterHookChain(RG_CBasePlayer_TraceAttack, "rgTraceAttack", false);
}

public plugin_end() {
	if (g_iStabs) log_amx("[KAYTOS] Stabs this map: %d, hit by the game itself: %d, ghost stabs saved: %d.", g_iStabs, g_iGameHits, g_iSaved);
}

public cmdInfo() {
	server_print("[kt_stab] fix %s, stabs %d, hit by the game %d, ghost stabs saved %d", get_pcvar_num(g_pFix) ? "on" : "off", g_iStabs, g_iGameHits, g_iSaved);
	return PLUGIN_HANDLED;
}

public client_putinserver(id) {
	g_bHit[id] = g_bInStab[id] = false;
	g_iLastId[id] = 0;
}

public rgTraceAttack(iVictim, iAttacker) {
	if (1 <= iAttacker <= MaxClients && iAttacker != iVictim && g_bInStab[iAttacker] && is_enemy(iAttacker, iVictim)) {
		g_bHit[iAttacker] = true;
		g_iHitWho[iAttacker] = iVictim;
	}
	return HC_CONTINUE;
}

public hamStabPre(iWeapon) {
	new id = get_member(iWeapon, m_pPlayer);
	if (!(1 <= id <= MaxClients)) return HAM_IGNORED;
	g_bHit[id] = false;
	g_iHitWho[id] = 0;
	g_bInStab[id] = true;
	return HAM_IGNORED;
}

public hamStabPost(iWeapon) {
	new id = get_member(iWeapon, m_pPlayer);
	if (!(1 <= id <= MaxClients) || !g_bInStab[id]) return HAM_IGNORED;
	g_bInStab[id] = false;
	if (!is_user_alive(id) || get_member(id, m_bOwnsShield)) return HAM_IGNORED;
	// a stab that really happened pushes the next one a second away
	if (Float:get_member(iWeapon, m_Weapon_flNextSecondaryAttack) < 0.6) return HAM_IGNORED;
	g_iStabs++;
	new r[STAB_REC], szCause[16];
	measure(id, r);
	if (g_bHit[id]) { g_iGameHits++; record(id, r, "hit", ""); return HAM_IGNORED; }
	if (!get_pcvar_num(g_pFix) && !get_pcvar_num(g_pLog)) return HAM_IGNORED;

	new Float:vEye[3], Float:vDir[3], Float:vTmp[3];
	get_entvar(id, var_origin, vEye);
	get_entvar(id, var_view_ofs, vTmp);
	xs_vec_add(vEye, vTmp, vEye);
	get_entvar(id, var_v_angle, vTmp);
	angle_vector(vTmp, ANGLEVECTOR_FORWARD, vDir);

	new iVictim = 0, Float:fBest = 999999.0, Float:fScore;
	for (new i = 1; i <= MaxClients; i++) {
		if (i == id || !is_user_alive(i) || !is_enemy(id, i)) continue;
		fScore = stab_score(vEye, vDir, i);
		if (fScore >= 0.0 && fScore < fBest) { fBest = fScore; iVictim = i; }
	}
	if (!iVictim) {
		miss_cause(r, szCause, charsmax(szCause));
		record(id, r, "miss", szCause);
		return HAM_IGNORED;
	}
	save_cause(r, szCause, charsmax(szCause));
	if (!get_pcvar_num(g_pFix)) record(id, r, "ghost", szCause);          // only watching
	else if (save_stab(id, iWeapon, iVictim, vDir)) record(id, r, "saved", szCause);
	else record(id, r, "miss", "mode");
	return HAM_IGNORED;
}

bool:save_stab(id, iWeapon, iVictim, const Float:vDir[3]) {
	new Float:fDamage = Float:get_member(iWeapon, m_Knife_flStabBaseDamage);
	if (fDamage <= 0.0) fDamage = 65.0;

	// from behind it is a back stab, decided the way the game does it
	new Float:vFace[3], Float:vFlat[3], Float:vAng[3];
	get_entvar(iVictim, var_v_angle, vAng);
	angle_vector(vAng, ANGLEVECTOR_FORWARD, vFace);
	xs_vec_copy(vDir, vFlat);
	vFlat[2] = 0.0;
	xs_vec_normalize(vFlat, vFlat);
	if (vFlat[0] * vFace[0] + vFlat[1] * vFace[1] > 0.80) {
		new Float:fMul = Float:get_member(iWeapon, m_Knife_flBackStabMultiplier);
		fDamage *= fMul > 0.0 ? fMul : 3.0;
	}

	new Float:vAt[3], Float:fHealth, tr = create_tr2();
	get_entvar(iVictim, var_origin, vAt);
	get_entvar(iVictim, var_health, fHealth);
	set_tr2(tr, TR_vecEndPos, vAt);
	set_tr2(tr, TR_flFraction, 0.5);
	set_tr2(tr, TR_pHit, iVictim);
	set_tr2(tr, TR_iHitgroup, HIT_CHEST);
	rg_multidmg_clear();
	ExecuteHamB(Ham_TraceAttack, iVictim, id, fDamage, vDir, tr, DMG_NEVERGIB | DMG_BULLET);
	rg_multidmg_apply(id, id);
	free_tr2(tr);

	// the mode may not have allowed it (pause, training, godmode)
	if (is_user_alive(iVictim) && Float:get_entvar(iVictim, var_health) >= fHealth) return false;
	g_iSaved++;
	emit_sound(id, CHAN_WEAPON, "weapons/knife_stab.wav", VOL_NORM, ATTN_NORM, 0, PITCH_NORM);
	if (get_pcvar_num(g_pDebug)) client_print_color(id, iVictim, "^4[KAYTOS]^1 Ghost stab on ^3%n^1 saved.", iVictim);
	return true;
}

bool:is_enemy(a, b) {
	return get_member(a, m_iTeam) != get_member(b, m_iTeam);
}

// -1 = out of reach, otherwise lower is a better target (crosshair on the body beats a near miss).
Float:stab_score(const Float:vEye[3], const Float:vDir[3], iTarget) {
	new Float:vPos[3], Float:vMins[3], Float:vMaxs[3], Float:vNear[3], Float:vGrow[3], Float:vPoint[3], Float:t;
	get_entvar(iTarget, var_origin, vPos);
	get_entvar(iTarget, var_mins, vMins);
	get_entvar(iTarget, var_maxs, vMaxs);
	xs_vec_add(vMins, vPos, vMins);
	xs_vec_add(vMaxs, vPos, vMaxs);
	for (new k = 0; k < 3; k++) vNear[k] = floatclamp(vEye[k], vMins[k], vMaxs[k]);

	// 1. crosshair on the body
	vGrow[0] = vGrow[1] = vGrow[2] = BODY_SLACK;
	t = ray_box(vEye, vDir, vMins, vMaxs, vGrow);
	if (t >= 0.0 && t <= floatclamp(get_pcvar_float(g_pReach), 32.0, 64.0)) {
		xs_vec_add_scaled(vEye, vDir, t, vPoint);
		if (is_clear(vEye, vPoint)) return t;
	}

	// 2. the game's own box, with only this enemy in its way
	vGrow[0] = vGrow[1] = 16.0;
	vGrow[2] = 18.0;
	t = ray_box(vEye, vDir, vMins, vMaxs, vGrow);
	if (t < 0.0 || t > STAB_RANGE) return -1.0;

	// he has to be in front of you, not beside or behind
	new Float:vTo[3], Float:fDist, Float:fDot = 1.0;
	xs_vec_sub(vNear, vEye, vTo);
	fDist = xs_vec_len(vTo);
	if (fDist >= 1.0) fDot = xs_vec_dot(vTo, vDir) / fDist;
	if (fDot < 0.5) return -1.0;

	vPoint[0] = vPos[0];
	vPoint[1] = vPos[1];
	vPoint[2] = vNear[2];
	if (!is_clear(vEye, vNear) && !is_clear(vEye, vPoint)) return -1.0;
	return 100.0 + fDist * (2.0 - fDot);
}

// Distance along the ray to the box grown by "vGrow" (0 when already inside), -1 when it misses.
Float:ray_box(const Float:o[3], const Float:d[3], const Float:mins[3], const Float:maxs[3], const Float:grow[3]) {
	new Float:t0 = 0.0, Float:t1 = 8192.0, Float:lo, Float:hi, Float:a, Float:b, Float:x;
	for (new k = 0; k < 3; k++) {
		lo = mins[k] - grow[k];
		hi = maxs[k] + grow[k];
		if (floatabs(d[k]) < 0.00001) {
			if (o[k] < lo || o[k] > hi) return -1.0;
			continue;
		}
		a = (lo - o[k]) / d[k];
		b = (hi - o[k]) / d[k];
		if (a > b) { x = a; a = b; b = x; }
		if (a > t0) t0 = a;
		if (b < t1) t1 = b;
		if (t0 > t1) return -1.0;
	}
	return t0;
}

// only the map counts, players never block
bool:is_clear(const Float:vFrom[3], const Float:vTo[3]) {
	new Float:fFraction;
	engfunc(EngFunc_TraceLine, vFrom, vTo, IGNORE_MONSTERS, 0, 0);
	get_tr2(0, TR_flFraction, fFraction);
	return !get_tr2(0, TR_StartSolid) && fFraction > 0.98;
}

// ---------------------------------------------------------------- stab recorder

// Everything there is to know about this stab and the enemy it was most likely meant for.
// The engine still has the players rewound here, so origins are what the attacker saw.
measure(id, r[STAB_REC]) {
	r[R_TARGET] = 0;
	if (!get_pcvar_num(g_pLog)) return;
	new Float:vEye[3], Float:vDir[3], Float:vTmp[3], Float:vMins[3], Float:vMaxs[3], Float:vGrow[3], Float:vBox[3];
	get_entvar(id, var_origin, vEye);
	get_entvar(id, var_view_ofs, vTmp);
	xs_vec_add(vEye, vTmp, vEye);
	get_entvar(id, var_v_angle, vTmp);
	angle_vector(vTmp, ANGLEVECTOR_FORWARD, vDir);
	for (new k = 0; k < 3; k++) { r[R_EYE][k] = _:vEye[k]; r[R_ANG][k] = _:vTmp[k]; }
	vBox[0] = vBox[1] = 16.0;
	vBox[2] = 18.0;
	r[R_MATE] = _:-1.0;

	new Float:fBest = 999999.0, Float:fDist, Float:fDot, Float:t, bool:bHit;
	for (new i = 1; i <= MaxClients; i++) {
		if (i == id || !is_user_connected(i)) continue;
		bHit = i == g_iHitWho[id];           // the one the game hit, he may be dead by now
		if (!is_user_alive(i) && !bHit) continue;
		body(i, vMins, vMaxs);
		if (!is_enemy(id, i)) {
			t = ray_box(vEye, vDir, vMins, vMaxs, vBox);
			if (0.0 <= t <= STAB_RANGE && (r[R_MATE] < 0.0 || t < r[R_MATE])) r[R_MATE] = _:t;
			continue;
		}
		for (new k = 0; k < 3; k++) vTmp[k] = floatclamp(vEye[k], vMins[k], vMaxs[k]) - vEye[k];
		fDist = xs_vec_len(vTmp);
		fDot = fDist < 1.0 ? 1.0 : xs_vec_dot(vTmp, vDir) / fDist;
		if (!bHit && (fDist > NEAR_BODY || fDot < 0.3 || fDist * (2.0 - fDot) >= fBest)) continue;
		fBest = bHit ? -1.0 : fDist * (2.0 - fDot);
		r[R_TARGET] = i;
		r[R_DIST] = _:fDist;
	}
	new iTarget = r[R_TARGET];
	if (!iTarget) return;

	body(iTarget, vMins, vMaxs);
	r[R_AIMOFF] = _:99.0;
	r[R_REACH] = _:-1.0;
	for (new Float:g = 0.0; g <= 60.0; g += 0.5) {
		vGrow[0] = vGrow[1] = vGrow[2] = g;
		t = ray_box(vEye, vDir, vMins, vMaxs, vGrow);
		if (t >= 0.0) { r[R_AIMOFF] = _:g; r[R_REACH] = _:t; break; }
	}
	r[R_BOX] = _:ray_box(vEye, vDir, vMins, vMaxs, vBox);

	// where the game's box meets the map
	new Float:vEnd[3], Float:fFraction;
	xs_vec_add_scaled(vEye, vDir, STAB_RANGE, vEnd);
	engfunc(EngFunc_TraceHull, vEye, vEnd, IGNORE_MONSTERS, HULL_HEAD, id, 0);
	get_tr2(0, TR_flFraction, fFraction);
	r[R_WALL] = _:(get_tr2(0, TR_StartSolid) ? 0.0 : fFraction < 1.0 ? fFraction * STAB_RANGE : -1.0);

	// any part of him in view
	new Float:vPos[3];
	get_entvar(iTarget, var_origin, vPos);
	for (new k = 0; k < 3; k++) { r[R_POS][k] = _:vPos[k]; vTmp[k] = floatclamp(vEye[k], vMins[k], vMaxs[k]); }
	r[R_CLEAR] = is_clear(vEye, vTmp) || is_clear(vEye, vPos);
	vTmp[0] = vPos[0]; vTmp[1] = vPos[1]; vTmp[2] = vMaxs[2] - 4.0;
	if (!r[R_CLEAR]) r[R_CLEAR] = is_clear(vEye, vTmp);
	vTmp[2] = vMins[2] + 4.0;
	if (!r[R_CLEAR]) r[R_CLEAR] = is_clear(vEye, vTmp);

	r[R_MINZ] = _:vMins[2];
	r[R_MAXZ] = _:vMaxs[2];
	r[R_SPDA] = _:speed(id);
	r[R_SPDV] = _:speed(iTarget);
	r[R_FLAGSA] = get_entvar(id, var_flags);
	r[R_FLAGSV] = get_entvar(iTarget, var_flags);
}

body(id, Float:vMins[3], Float:vMaxs[3]) {
	new Float:vPos[3];
	get_entvar(id, var_origin, vPos);
	get_entvar(id, var_mins, vMins);
	get_entvar(id, var_maxs, vMaxs);
	xs_vec_add(vMins, vPos, vMins);
	xs_vec_add(vMaxs, vPos, vMaxs);
}

Float:speed(id) {
	new Float:v[3];
	get_entvar(id, var_velocity, v);
	return floatsqroot(v[0] * v[0] + v[1] * v[1]);
}

// Why the game lost a stab the plugin gives back.
save_cause(const r[STAB_REC], szOut[], iLen) {
	new Float:fBox = r[R_BOX], Float:fWall = r[R_WALL], Float:fMate = r[R_MATE];
	if (fBox < 0.0 || fBox > STAB_RANGE) copy(szOut, iLen, "reach");
	else if (0.0 <= fWall <= fBox + 0.1) copy(szOut, iLen, "wall");
	else if (0.0 <= fMate <= fBox + 0.1) copy(szOut, iLen, "teammate");
	else copy(szOut, iLen, "unknown");
}

// Why a stab stayed a miss. close_* = missed by a few units only: the ones to look at.
miss_cause(const r[STAB_REC], szOut[], iLen) {
	new Float:fOver = r[R_REACH] - floatclamp(get_pcvar_float(g_pReach), 32.0, 64.0), Float:fOff = r[R_AIMOFF];
	new bool:bOn = fOff <= BODY_SLACK;
	if (!r[R_TARGET]) szOut[0] = EOS;
	else if (!r[R_CLEAR]) copy(szOut, iLen, "behind_wall");
	else if (bOn && fOver <= 0.0) copy(szOut, iLen, "unknown");
	else if (bOn) copy(szOut, iLen, fOver <= CLOSE_CALL ? "close_far" : "far");
	else if (fOver <= 0.0) copy(szOut, iLen, fOff <= CLOSE_CALL ? "close_aim" : "aim");
	else copy(szOut, iLen, fOver <= CLOSE_CALL && fOff <= CLOSE_CALL ? "close_both" : "far");
}

log_path(szPath[], iLen) {
	new szDir[96], szMonth[8];
	get_localinfo("amxx_logs", szDir, charsmax(szDir));
	get_time("%Y%m", szMonth, charsmax(szMonth));
	formatex(szPath, iLen, "%s/kt_stabs_%s.csv", szDir, szMonth);
}

record(id, const r[STAB_REC], const szResult[], const szCause[]) {
	new v = r[R_TARGET];
	if (!v || !is_user_connected(v)) return;
	new szPath[128], szMap[32], szA[32], szV[32], iPing, iLoss, szLine[512], iLen;
	log_path(szPath, charsmax(szPath));
	new bool:bFresh = !file_exists(szPath);
	new f = fopen(szPath, "at");
	if (!f) return;
	if (bFresh) fputs(f, "id,time,map,result,cause,attacker,victim,ping_ms,rewind_ticks,dist,aim_off,reach,box,box_now,wall,mate,victim_moved,in_sight,speed_a,speed_v,air_a,air_v,duck_a,duck_v,eye_x,eye_y,eye_z,pitch,yaw,victim_x,victim_y,victim_z,victim_h^n");
	get_mapname(szMap, charsmax(szMap));
	get_user_authid(id, szA, charsmax(szA));
	get_user_authid(v, szV, charsmax(szV));
	get_user_ping(id, iPing, iLoss);
	new iId = (get_systime() % 100000000) * 10 + (++g_iStabId % 10);
	g_iLastId[id] = iId;
	g_fLastAt[id] = get_gametime();
	// rewind, box_now and victim_moved cannot be seen from a 1.6 plugin: left empty
	iLen = formatex(szLine, charsmax(szLine), "%d,%d,%s,%s,%s,%s,%s,%d,,%.1f,%.1f,%.1f,%.1f,,%.1f,%.1f,,%d", iId, get_systime(), szMap, szResult, szCause, szA, szV, iPing,
		r[R_DIST], r[R_AIMOFF], r[R_REACH], r[R_BOX], r[R_WALL], r[R_MATE], r[R_CLEAR]);
	iLen += formatex(szLine[iLen], charsmax(szLine) - iLen, ",%.0f,%.0f,%d,%d,%d,%d", r[R_SPDA], r[R_SPDV], !(r[R_FLAGSA] & FL_ONGROUND), !(r[R_FLAGSV] & FL_ONGROUND), !!(r[R_FLAGSA] & FL_DUCKING), !!(r[R_FLAGSV] & FL_DUCKING));
	formatex(szLine[iLen], charsmax(szLine) - iLen, ",%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.0f^n", r[R_EYE][0], r[R_EYE][1], r[R_EYE][2], r[R_ANG][0], r[R_ANG][1], r[R_POS][0], r[R_POS][1], r[R_MINZ], r[R_MAXZ] - r[R_MINZ]);
	fputs(f, szLine);
	fclose(f);
}

// "that one should have hit"
public cmdGhost(id) {
	if (!g_iLastId[id] || get_gametime() - g_fLastAt[id] > 20.0) {
		client_print_color(id, print_team_default, "^4[KAYTOS]^1 No stab near an enemy in the last 20 seconds.");
		return PLUGIN_HANDLED;
	}
	new szPath[128], szA[32];
	log_path(szPath, charsmax(szPath));
	new f = fopen(szPath, "at");
	if (f) {
		get_user_authid(id, szA, charsmax(szA));
		fprintf(f, "%d,%d,,flag,,%s^n", g_iLastId[id], get_systime(), szA);
		fclose(f);
	}
	client_print_color(id, print_team_default, "^4[KAYTOS]^1 Thanks, that stab is marked.");
	g_iLastId[id] = 0;
	return PLUGIN_HANDLED;
}

public cmdReportServer() {
	report(0);
	return PLUGIN_HANDLED;
}

public cmdReport(id, iLevel) {
	if (id && !(get_user_flags(id) & iLevel)) return PLUGIN_HANDLED;
	report(id);
	return PLUGIN_HANDLED;
}

report(id) {
	new szPath[128], szLine[512], szPart[32], szKey[48], iTotal, n;
	log_path(szPath, charsmax(szPath));
	new f = fopen(szPath, "rt");
	if (!f) { say_console(id, "[kt_stab] nothing recorded this month yet"); return; }
	new Trie:tCount = TrieCreate(), Array:aKeys = ArrayCreate(48);
	while (!feof(f)) {
		fgets(f, szLine, charsmax(szLine));
		if (!('0' <= szLine[0] <= '9')) continue;
		for (new i = 0; i < 5; i++) {
			// fields 4 and 5 are result and cause
			strtok(szLine, szPart, charsmax(szPart), szLine, charsmax(szLine), ',');
			if (i == 3) copy(szKey, charsmax(szKey), szPart);
			else if (i == 4 && szPart[0]) format(szKey, charsmax(szKey), "%s: %s", szKey, szPart);
		}
		if (!TrieGetCell(tCount, szKey, n)) { n = 0; ArrayPushString(aKeys, szKey); }
		TrieSetCell(tCount, szKey, n + 1);
		if (!equal(szKey, "flag")) iTotal++;
	}
	fclose(f);
	say_console(id, "[kt_stab] %d stabs near an enemy this month", iTotal);
	for (new i = 0; i < ArraySize(aKeys); i++) {
		ArrayGetString(aKeys, i, szKey, charsmax(szKey));
		TrieGetCell(tCount, szKey, n);
		say_console(id, "[kt_stab]   %s = %d", szKey, n);
	}
	TrieDestroy(tCount);
	ArrayDestroy(aKeys);
}

say_console(id, const szFmt[], any:...) {
	new szMsg[128];
	vformat(szMsg, charsmax(szMsg), szFmt, 3);
	if (id) console_print(id, "%s", szMsg);
	else server_print("%s", szMsg);
}
