// KAYTOS Look (CS 1.6) - what the CS:GO server has, for 1.6:
//   - KAYTOS shirts: CT blue, T red, for everybody (models/player/kaytos_ct1, kaytos_t1). They follow the team at once.
//   - KAYTOS hands with knife, flash and smoke in the colours of the team; /sets: ours or the game's own, for each team by itself.
//   - A stab takes kt_stab_damage (50), from the front and from behind, and whoever is stabbed keeps his speed.
//     (That both buttons make the heavy stab is HnsMatchSystem's work already.)
//   - The match timer, top left: how long each side still has to survive.
// The models come from csgo/tools/shirts (set16native.py, shirt16.py). A changed model gets a new number in its name: players do
// not load a file again that they have. With a model missing nobody gets anything, the server goes on.

#include <amxmodx>
#include <reapi>
#include <nvault>
#include <hns_matchsystem>

#define TASK_TIMER 88100
#define HUD_EVERY 0.5

new const SHIRT[2][] = { "kaytos_ct1", "kaytos_t1" };
new const HAND[3][] = { "knife", "flashbang", "smokegrenade" };
new const SIDE[2][] = { "ct", "t" };
new g_szHand[2][3][64], bool:g_bShirts, bool:g_bHands;
new g_iPlain[MAX_PLAYERS + 1][2];            // 1 = the game's own hands for this team
new g_hVault = INVALID_HANDLE, g_iSync;
new g_pShirts, g_pDamage, g_pKeep, g_pTimer, g_pWintime;
new bool:g_bStab[MAX_PLAYERS + 1], Float:g_fMod[MAX_PLAYERS + 1], Float:g_fVel[MAX_PLAYERS + 1][3];

public plugin_precache() {
	new f[64];
	g_bShirts = g_bHands = true;
	for (new t = 0; t < 2; t++) {
		formatex(f, charsmax(f), "models/player/%s/%s.mdl", SHIRT[t], SHIRT[t]);
		if (!file_exists(f)) g_bShirts = false;
		for (new k = 0; k < 3; k++) {
			formatex(g_szHand[t][k], charsmax(g_szHand[][]), "models/kaytos/v_%s_%s1.mdl", HAND[k], SIDE[t]);
			if (!file_exists(g_szHand[t][k])) g_bHands = false;
		}
	}
	for (new t = 0; t < 2; t++) {
		formatex(f, charsmax(f), "models/player/%s/%s.mdl", SHIRT[t], SHIRT[t]);
		if (g_bShirts) precache_model(f);
		if (g_bHands) for (new k = 0; k < 3; k++) precache_model(g_szHand[t][k]);
	}
}

public plugin_init() {
	register_plugin("KAYTOS Look", "1.0.1", "KAYTOS");
	g_pShirts = register_cvar("kt_shirts", "1");
	g_pDamage = register_cvar("kt_stab_damage", "50");       // 0 = as the game has it
	g_pKeep = register_cvar("kt_stab_keepspeed", "1");
	g_pTimer = register_cvar("kt_match_timer", "1");
	RegisterHookChain(RG_CBasePlayer_SetClientUserInfoModel, "OnModel", false);
	RegisterHookChain(RG_CBasePlayer_Spawn, "OnSpawn", true);
	RegisterHookChain(RG_CBasePlayerWeapon_DefaultDeploy, "OnDeploy", false);
	RegisterHookChain(RG_CBasePlayer_TakeDamage, "OnDamage", false);
	RegisterHookChain(RG_CBasePlayer_TakeDamage, "OnDamagePost", true);
	register_clcmd("say /sets", "cmdSets"); register_clcmd("say /set", "cmdSets"); register_clcmd("say !sets", "cmdSets"); register_clcmd("say .sets", "cmdSets");
	register_clcmd("say_team /sets", "cmdSets");
	register_srvcmd("kt_look_info", "cmdInfo");
	g_hVault = nvault_open("kaytos_look");
	g_iSync = CreateHudSyncObj();
	set_task(HUD_EVERY, "taskTimer", TASK_TIMER, .flags = "b");
	set_task(0.25, "taskHands", TASK_TIMER + 1, .flags = "b");
}
public plugin_cfg() g_pWintime = get_cvar_pointer("hns_wintime");
public plugin_end() if (g_hVault != INVALID_HANDLE) nvault_close(g_hVault);

public client_authorized(id) {
	g_iPlain[id][0] = g_iPlain[id][1] = 0;
	new a[35], v[4];
	get_user_authid(id, a, charsmax(a));
	if (g_hVault != INVALID_HANDLE && nvault_get(g_hVault, a, v, charsmax(v))) { g_iPlain[id][0] = v[0] == '1'; g_iPlain[id][1] = v[1] == '1'; }
}

side_of(id) {        // 0 CT, 1 T, -1 nothing
	new TeamName:t = get_member(id, m_iTeam);
	return t == TEAM_CT ? 0 : t == TEAM_TERRORIST ? 1 : -1;
}

/* ---- shirts: the game asks for the model at every spawn and every change of team */
public OnModel(const id, infobuffer[], szNew[]) {
	if (!g_bShirts || !get_pcvar_num(g_pShirts) || is_user_hltv(id)) return HC_CONTINUE;
	if (szNew[0] == 'k' && szNew[1] == 't') return HC_CONTINUE;          // a prize match has models of its own
	new s = side_of(id);
	if (s < 0) return HC_CONTINUE;
	SetHookChainArg(3, ATYPE_STRING, SHIRT[s]);
	return HC_CONTINUE;
}
public OnSpawn(const id) {
	if (!is_user_alive(id)) return;
	hands(id);
}

/* ---- hands */
kind_of(iWeapon) {
	if (is_nullent(iWeapon)) return -1;
	switch (get_member(iWeapon, m_iId)) { case WEAPON_KNIFE: return 0; case WEAPON_FLASHBANG: return 1; case WEAPON_SMOKEGRENADE: return 2; }
	return -1;
}
public OnDeploy(const iWeapon, szView[], szWeapon[], iAnim, szExt[], skiplocal) {
	if (!g_bHands || !szView[0]) return HC_CONTINUE;
	new k = kind_of(iWeapon), id = get_member(iWeapon, m_pPlayer);
	if (k < 0 || id < 1 || id > MaxClients) return HC_CONTINUE;
	new s = side_of(id);
	if (s < 0 || g_iPlain[id][s]) return HC_CONTINUE;
	SetHookChainArg(2, ATYPE_STRING, g_szHand[s][k]);
	return HC_CONTINUE;
}
// puts the right ones into hands that hold something already (other team, other choice)
hands(id) {
	if (!g_bHands || !is_user_alive(id)) return;
	new w = get_member(id, m_pActiveItem), k = kind_of(w), s = side_of(id);
	if (k < 0 || s < 0) return;
	new now[64];
	get_entvar(id, var_viewmodel, now, charsmax(now));
	if (!now[0]) return;                 // hidden on purpose
	if (g_iPlain[id][s]) { new p[64]; formatex(p, charsmax(p), "models/v_%s.mdl", HAND[k]); if (!equal(now, p)) set_entvar(id, var_viewmodel, p); }
	else if (!equal(now, g_szHand[s][k])) set_entvar(id, var_viewmodel, g_szHand[s][k]);
}

// a change of team without a new weapon in hand: nothing is deployed, so look by ourselves
public taskHands() for (new id = 1; id <= MaxClients; id++) if (is_user_alive(id)) hands(id);

public cmdSets(id) {
	if (!g_bHands) { client_print(id, print_chat, "[KAYTOS] The sets are not on this server yet."); return PLUGIN_HANDLED; }
	new m = menu_create("\ySets^n\wHands, knife, flash and smoke", "menuSets"), s[64];
	for (new t = 0; t < 2; t++) { formatex(s, charsmax(s), "%s: \y%s", t ? "T" : "CT", g_iPlain[id][t] ? "normal 1.6" : (t ? "KAYTOS red" : "KAYTOS blue")); menu_additem(m, s); }
	menu_display(id, m);
	return PLUGIN_HANDLED;
}
public menuSets(id, m, item) {
	menu_destroy(m);
	if (item < 0 || item > 1) return PLUGIN_HANDLED;
	g_iPlain[id][item] = !g_iPlain[id][item];
	new a[35], v[4];
	get_user_authid(id, a, charsmax(a));
	formatex(v, charsmax(v), "%d%d", g_iPlain[id][0], g_iPlain[id][1]);
	if (g_hVault != INVALID_HANDLE) nvault_set(g_hVault, a, v);
	hands(id);
	cmdSets(id);
	return PLUGIN_HANDLED;
}

/* ---- stabs */
public OnDamage(const id, iInflictor, iAttacker, Float:fDamage, bits) {
	g_bStab[id] = false;
	if (fDamage <= 0.0 || iAttacker < 1 || iAttacker > MaxClients || iAttacker == id || iInflictor != iAttacker || !is_user_connected(iAttacker)) return HC_CONTINUE;
	if (kind_of(get_member(iAttacker, m_pActiveItem)) != 0) return HC_CONTINUE;
	g_bStab[id] = true;
	g_fMod[id] = get_member(id, m_flVelocityModifier);
	get_entvar(id, var_velocity, g_fVel[id]);
	if (get_pcvar_float(g_pDamage) > 0.0) SetHookChainArg(4, ATYPE_FLOAT, get_pcvar_float(g_pDamage));
	return HC_CONTINUE;
}
public OnDamagePost(const id) {
	if (!g_bStab[id]) return;
	g_bStab[id] = false;
	if (!get_pcvar_num(g_pKeep) || !is_user_alive(id)) return;
	set_member(id, m_flVelocityModifier, g_fMod[id]);
	set_entvar(id, var_velocity, g_fVel[id]);
}

/* ---- timer */
clock(Float:f, s[], len) { new n = floatround(f < 0.0 ? 0.0 : f, floatround_ceil); formatex(s, len, "%d:%02d", n / 60, n % 60); }
public taskTimer() {
	if (!get_pcvar_num(g_pTimer) || !g_pWintime || hns_get_mode() != MODE_MIX || hns_get_status() != MATCH_STARTED || hns_get_rules() != RULES_TIMER) return;
	new Float:cap = get_pcvar_float(g_pWintime) * 60.0, Float:a = cap - hns_get_score_a(), Float:b = cap - hns_get_score_b(), t[12], c[12];
	new bool:aT = hns_get_is_team_tt() == HNS_TEAM_A;
	clock(aT ? a : b, t, charsmax(t)); clock(aT ? b : a, c, charsmax(c));
	set_hudmessage(235, 238, 242, 0.015, 0.16, 0, 0.0, HUD_EVERY * 2.0, 0.0, 0.0, -1);
	ShowSyncHudMsg(0, g_iSync, "T  %s^nCT  %s%s", t, c, hns_get_state() == STATE_PAUSED ? "^nPAUSED" : "");
}

public cmdInfo() {
	server_print("[kt_look] shirts %d hands %d damage %d keep %d timer %d", g_bShirts, g_bHands, get_pcvar_num(g_pDamage), get_pcvar_num(g_pKeep), get_pcvar_num(g_pTimer));
	new m[32], v[64];
	for (new id = 1; id <= MaxClients; id++) if (is_user_connected(id)) {
		get_user_info(id, "model", m, charsmax(m)); get_entvar(id, var_viewmodel, v, charsmax(v));
		server_print("[kt_look] %n side %d model %s view %s hp %.0f", id, side_of(id), m, v, get_entvar(id, var_health));
	}
	return PLUGIN_HANDLED;
}
