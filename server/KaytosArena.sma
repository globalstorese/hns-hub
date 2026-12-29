// KAYTOS Arena (CS 1.6) - for maps with the KAYTOS stadium (queue_brick-world, made by arena16/build16.py):
//   - every knife round (team knife, captains) is fought in the arena above the map, T on red, CT on blue
//   - while a match runs, the cube and the arena are not shown, so nothing hangs in the sky
// The map tells where the arena is (info_target "kaytos_arena"). On other maps this plugin does nothing.

#include <amxmodx>
#include <reapi>
#include <hns_matchsystem>

#define TASK_LOOK 77310
#define TASK_UP 77400

new Float:g_fAt[3], bool:g_bHere, g_iPics[2], bool:g_bHidden, bool:g_bKnife, bool:g_bTest;

public plugin_init() {
	register_plugin("KAYTOS Arena", "1.0.0", "KAYTOS");
	new e = rg_find_ent_by_class(-1, "info_target"), n[32];
	while (e > 0) {
		get_entvar(e, var_targetname, n, charsmax(n));
		if (equal(n, "kaytos_arena")) { get_entvar(e, var_origin, g_fAt); g_bHere = true; }
		e = rg_find_ent_by_class(e, "info_target");
	}
	register_srvcmd("kt_arena", "cmdArena");
	if (!g_bHere) return;
	e = rg_find_ent_by_class(-1, "func_illusionary");
	while (e > 0) {
		get_entvar(e, var_targetname, n, charsmax(n));
		if (equal(n, "kaytos_cube")) g_iPics[0] = e; else if (equal(n, "kaytos_knife")) g_iPics[1] = e;
		e = rg_find_ent_by_class(e, "func_illusionary");
	}
	RegisterHookChain(RG_CBasePlayer_Spawn, "OnSpawn", true);
	set_task(0.5, "taskLook", TASK_LOOK, .flags = "b");
}

bool:knife() return g_bTest || hns_get_mode() == MODE_KNIFE;

public OnSpawn(const id) if (is_user_alive(id) && knife()) set_task(0.1, "taskUp", TASK_UP + id);
public client_disconnected(id) remove_task(TASK_UP + id);

public taskUp(t) {
	new id = t - TASK_UP;
	if (!is_user_alive(id) || !knife()) return;
	new TeamName:team = get_member(id, m_iTeam), k;
	if (team != TEAM_TERRORIST && team != TEAM_CT) return;
	for (new i = 1; i < id; i++) if (is_user_connected(i) && get_member(i, m_iTeam) == team) k++;
	// in rows of five along the red or the blue end
	new Float:o[3], Float:a[3], Float:s = team == TEAM_TERRORIST ? -1.0 : 1.0;
	o[0] = g_fAt[0] + s * (300.0 - float(k / 5) * 60.0);
	o[1] = g_fAt[1] + float((k % 5 + 1) / 2) * ((k % 5) & 1 ? 96.0 : -96.0);
	o[2] = g_fAt[2] + 37.0;
	set_entvar(id, var_origin, o);
	set_entvar(id, var_velocity, Float:{0.0, 0.0, 0.0});
	a[1] = s < 0.0 ? 0.0 : 180.0;
	set_entvar(id, var_angles, a); set_entvar(id, var_v_angle, a); set_entvar(id, var_fixangle, 1);
}

public taskLook() {
	new bool:k = knife(), bool:hide = !k && hns_get_mode() == MODE_MIX;
	if (hide != g_bHidden) {
		g_bHidden = hide;
		for (new i = 0; i < 2; i++) if (g_iPics[i]) set_entvar(g_iPics[i], var_effects, hide ? get_entvar(g_iPics[i], var_effects) | EF_NODRAW : get_entvar(g_iPics[i], var_effects) & ~EF_NODRAW);
	}
	// the knife round is over: nobody stays up there
	if (g_bKnife && !k) {
		new Float:o[3];
		for (new id = 1; id <= MaxClients; id++) if (is_user_alive(id)) { get_entvar(id, var_origin, o); if (o[2] > g_fAt[2] - 100.0) rg_round_respawn(id); }
	}
	g_bKnife = k;
}

// kt_arena 1 / 0: a test, everybody up / down. Without a number: what is going on
public cmdArena() {
	new v[4];
	read_argv(1, v, charsmax(v));
	if (v[0] && g_bHere) { g_bTest = v[0] == '1'; if (g_bTest) for (new id = 1; id <= MaxClients; id++) if (is_user_alive(id)) taskUp(TASK_UP + id); }
	server_print("[kt_arena] here %d at %.0f %.0f %.0f pictures %d %d hidden %d knife %d", g_bHere, g_fAt[0], g_fAt[1], g_fAt[2], g_iPics[0], g_iPics[1], g_bHidden, knife());
	new Float:o[3];
	for (new id = 1; id <= MaxClients; id++) if (is_user_connected(id)) { get_entvar(id, var_origin, o); server_print("[kt_arena] %n team %d alive %d at %.0f %.0f %.0f ground %d", id, get_member(id, m_iTeam), is_user_alive(id), o[0], o[1], o[2], !!(get_entvar(id, var_flags) & FL_ONGROUND)); }
	return PLUGIN_HANDLED;
}
