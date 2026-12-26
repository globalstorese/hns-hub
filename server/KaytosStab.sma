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

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>
#include <reapi>
#include <xs>

#define STAB_RANGE 32.0
#define BODY_SLACK 2.0

new bool:g_bHit[MAX_PLAYERS + 1];
new bool:g_bInStab[MAX_PLAYERS + 1];
new g_iStabs, g_iGameHits, g_iSaved;
new g_pFix, g_pReach, g_pDebug;

public plugin_init() {
	register_plugin("KAYTOS Stab", "1.0.0", "KAYTOS");
	g_pFix = register_cvar("kt_stab_fix", "1");        // 0 = plain CS 1.6
	g_pReach = register_cvar("kt_stab_reach", "48");   // a normal stab reaches 48 face to face
	g_pDebug = register_cvar("kt_stab_debug", "0");    // 1 = tell the attacker when a ghost stab was saved
	register_srvcmd("kt_stabinfo", "cmdInfo");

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
}

public rgTraceAttack(iVictim, iAttacker) {
	if (1 <= iAttacker <= MaxClients && iAttacker != iVictim && g_bInStab[iAttacker] && is_enemy(iAttacker, iVictim)) g_bHit[iAttacker] = true;
	return HC_CONTINUE;
}

public hamStabPre(iWeapon) {
	new id = get_member(iWeapon, m_pPlayer);
	if (!(1 <= id <= MaxClients)) return HAM_IGNORED;
	g_bHit[id] = false;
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
	if (g_bHit[id]) { g_iGameHits++; return HAM_IGNORED; }
	if (!get_pcvar_num(g_pFix)) return HAM_IGNORED;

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
	if (iVictim) save_stab(id, iWeapon, iVictim, vDir);
	return HAM_IGNORED;
}

save_stab(id, iWeapon, iVictim, const Float:vDir[3]) {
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
	if (is_user_alive(iVictim) && Float:get_entvar(iVictim, var_health) >= fHealth) return;
	g_iSaved++;
	emit_sound(id, CHAN_WEAPON, "weapons/knife_stab.wav", VOL_NORM, ATTN_NORM, 0, PITCH_NORM);
	if (get_pcvar_num(g_pDebug)) client_print_color(id, iVictim, "^4[KAYTOS]^1 Ghost stab on ^3%n^1 saved.", iVictim);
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
