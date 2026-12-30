// KAYTOS Checker bots (CS 1.6) - the machine the players are compared with on the Checker page.
//
// Four bots: one bhops and one gstrafes, both in the exact frame with one single press and with perfect air strafes, one stabs
// in the very frame a running hider (the fourth) comes into reach. KaytosCheck counts them like everybody else, as BOT.
// Server console: "kt_checkbot 5" lets them go for 5 minutes, only on an empty server ("kt_checkbot 1 test" saves nothing;
// "test human" strafes like a hand, "test silent" like a hidden strafe hack that looks elsewhere: to see that the counting tells them apart). They leave as soon as somebody connects.
// They play exactly 100 commands a second, like a player with 100 fps. kt_checkbot without a number shows how it goes.

#include <amxmodx>
#include <fakemeta>
#include <reapi>

enum { BHOP, GS, STAB, PREY, BOTS };
new const NAMES[BOTS][] = { "KAYTOS bot bhop", "KAYTOS bot gstrafe", "KAYTOS bot stab", "KAYTOS bot hider" };
const Float:FT = 0.01;
const Float:AWAY = 260.0;

new g_Bot[BOTS], bool:g_On, Float:g_Until, Float:g_Next, Float:g_Spot[BOTS][3], Float:g_Dir[3], g_Floor[BOTS], bool:g_Side[BOTS], Float:g_Far, Float:g_NextStab, g_Spots, bool:g_Test, g_Style, g_SideT[BOTS], Float:g_Err[BOTS], Float:g_ErrTo[BOTS], g_Late[BOTS], g_Log, Float:g_Top[2], g_Hops[2];

public plugin_init() {
	register_plugin("KAYTOS Checker bots", "1.1.0", "KAYTOS");
	register_srvcmd("kt_checkbot", "cmdRun");
	register_forward(FM_StartFrame, "OnFrame");
}
public plugin_end() g_On = false;
public client_connect(id) if (g_On && !is_user_bot(id)) stop();

public cmdRun() {
	new a[8]; read_argv(1, a, charsmax(a)); new n = str_to_num(a);
	if (g_On || n < 1) {
		if (g_On) server_print("[kt_checkbot] %.0f s to go, bhop %d hops, fastest %.0f, gstrafe %d, fastest %.0f", g_Until - get_gametime(), g_Hops[0], g_Top[0], g_Hops[1], g_Top[1]);
		if (g_On && equal(a, "stop")) stop();
		return PLUGIN_HANDLED;
	}
	for (new i = 1; i <= MaxClients; i++) if (is_user_connected(i) && !is_user_hltv(i) || is_user_connecting(i)) { server_print("[kt_checkbot] somebody is on"); return PLUGIN_HANDLED; }
	read_argv(2, a, charsmax(a)); g_Test = bool:equal(a, "test"); read_argv(3, a, charsmax(a)); g_Style = !g_Test ? 0 : equal(a, "human") ? 1 : equal(a, "silent") ? 2 : 0;
	if (!places()) { server_print("[kt_checkbot] no room on this map (%d spots)", g_Spots); return PLUGIN_HANDLED; }
	for (new i = 0; i < BOTS; i++) if (!(g_Bot[i] = make(NAMES[i], i == PREY ? TEAM_TERRORIST : TEAM_CT))) { g_On = true; g_Log = get_cvar_num("kt_stab_log"); stop(); return PLUGIN_HANDLED; }
	g_On = true; g_Until = get_gametime() + float(min(n, 30)) * 60.0 + 3.0; g_Next = get_gametime() + 2.0; g_Top[0] = g_Top[1] = 0.0; g_Hops[0] = g_Hops[1] = 0; g_Far = AWAY;
	g_Log = get_cvar_num("kt_stab_log"); set_cvar_num("kt_stab_log", 0);         // their stabs do not belong into the stab list
	set_task(1.0, "ready");
	server_print("[kt_checkbot] go");
	return PLUGIN_HANDLED;
}
stop() {
	if (!g_On) return;
	server_cmd("kt_checkinfo save"); server_exec();
	g_On = false; set_cvar_num("kt_stab_log", g_Log);
	for (new i = 0; i < BOTS; i++) { if (g_Bot[i] && is_user_connected(g_Bot[i])) server_cmd("kick #%d", get_user_userid(g_Bot[i])); g_Bot[i] = 0; }
	server_print("[kt_checkbot] done, bhop %d hops, fastest %.0f, gstrafe %d, fastest %.0f", g_Hops[0], g_Top[0], g_Hops[1], g_Top[1]);
}
make(const s[], TeamName:t) {
	new id = engfunc(EngFunc_CreateFakeClient, s), r[128];
	if (!id) return 0;
	engfunc(EngFunc_FreeEntPrivateData, id); dllfunc(MetaFunc_CallGameEntity, "player", id);
	set_user_info(id, "model", "gordon"); set_user_info(id, "_vgui_menus", "0");
	dllfunc(DLLFunc_ClientConnect, id, s, "127.0.0.1", r); dllfunc(DLLFunc_ClientPutInServer, id);
	set_entvar(id, var_flags, get_entvar(id, var_flags) | FL_FAKECLIENT);
	rg_set_user_team(id, t, MODEL_AUTO, true); set_member(id, m_iJoiningState, JOINED);
	return id;
}
public ready() if (g_On) for (new i = 0; i < BOTS; i++) {
	place(i);
	if (!g_Test && callfunc_begin("as_bot", "KaytosCheck.amxx") == 1) { callfunc_push_int(g_Bot[i]); callfunc_end(); }
}
place(i) {
	new id = g_Bot[i];
	if (!is_user_alive(id)) rg_round_respawn(id);
	set_entvar(id, var_flags, get_entvar(id, var_flags) & ~FL_FROZEN); set_entvar(id, var_health, 100.0);
	if (i >= STAB) { rg_give_item(id, "weapon_knife"); engclient_cmd(id, "weapon_knife"); }
	new Float:v[3]; if (i < STAB) v[0] = 240.0;
	engfunc(EngFunc_SetOrigin, id, g_Spot[i]); set_entvar(id, var_velocity, v); g_Floor[i] = 0;
}

// Three places with room around, looked for in steps of 64 units around the spawns. Only what a spawn can see counts as inside the map.
bool:places() {
	new e, n; g_Spots = 0;
	static const cls[][] = { "info_player_start", "info_player_deathmatch" };
	for (new c = 0; c < sizeof(cls); c++) {
		e = MaxClients;
		while (g_Spots < 3 && n < 40 && (e = rg_find_ent_by_class(e, cls[c], true))) {
			n++;
			new Float:s[3]; get_entvar(e, var_origin, s); s[2] += 8.0;
			for (new x = -9; x <= 9 && g_Spots < 3; x++) for (new y = -9; y <= 9 && g_Spots < 3; y++) {
				new Float:o[3], Float:b[3], Float:fr; o = s; o[0] += float(x * 64); o[1] += float(y * 64);
				engfunc(EngFunc_TraceLine, s, o, IGNORE_MONSTERS, 0, 0); get_tr2(0, TR_flFraction, fr); if (fr < 1.0) continue;
				b = o; b[2] -= 200.0; if (!hull(o, b, o)) continue;
				room(o);
			}
		}
	}
	if (g_Spots < 3) return false;
	for (new j = 0; j < 3; j++) g_Spot[PREY][j] = g_Spot[STAB][j] + g_Dir[j] * AWAY;
	return true;
}
// down to the floor
bool:hull(const Float:a[3], const Float:b[3], Float:end[3]) {
	new Float:fr; engfunc(EngFunc_TraceHull, a, b, IGNORE_MONSTERS, HULL_HUMAN, 0, 0); get_tr2(0, TR_flFraction, fr);
	if (fr >= 1.0 || get_tr2(0, TR_StartSolid) || get_tr2(0, TR_AllSolid)) return false;
	new Float:n[3]; get_tr2(0, TR_vecPlaneNormal, n); if (n[2] < 0.99) return false;
	get_tr2(0, TR_vecEndPos, end); end[2] += 1.0; return true;
}
room(const Float:o[3]) {
	for (new i = 0; i < g_Spots; i++) { new Float:q[3]; q = g_Spot[i]; if (get_distance_f(o, q) < 420.0) return; }
	new Float:need = g_Spots < 2 ? 150.0 : AWAY + 24.0, good;
	for (new d = 0; d < 16; d++) {
		new Float:v[3], Float:b[3], Float:g[3], Float:h[3], Float:fr, bool:free = true;
		v[0] = floatcos(float(d) * 22.5, degrees); v[1] = floatsin(float(d) * 22.5, degrees);
		for (new Float:k = 50.0; k <= need && free; k += 50.0) {                       // flat floor all the way
			for (new j = 0; j < 3; j++) g[j] = b[j] = o[j] + v[j] * k;
			g[2] -= 6.0; if (!hull(b, g, h) || floatabs(h[2] - o[2]) > 1.5) free = false;
		}
		for (new j = 0; j < 3; j++) b[j] = o[j] + v[j] * need;
		if (free) { new Float:u[3]; u = o; u[2] += 48.0; b[2] += 48.0; engfunc(EngFunc_TraceHull, o, u, IGNORE_MONSTERS, HULL_HUMAN, 0, 0); get_tr2(0, TR_flFraction, fr); if (fr < 1.0) return; engfunc(EngFunc_TraceHull, u, b, IGNORE_MONSTERS, HULL_HUMAN, 0, 0); get_tr2(0, TR_flFraction, fr); free = fr >= 1.0; }
		if (free) { good++; if (g_Spots == 2) { g_Dir = v; break; } } else if (g_Spots < 2) return;
	}
	if (good) { g_Spot[g_Spots] = o; g_Spots++; }
}

public OnFrame() {
	if (!g_On) return;
	new Float:t = get_gametime();
	if (t < g_Next) return;
	if (t > g_Until) { stop(); return; }
	for (new i = 0; i < BOTS; i++) if (!is_user_connected(g_Bot[i])) { server_print("[kt_checkbot] somebody kicked %s", NAMES[i]); stop(); return; }
	if (t - g_Next > 0.05) g_Next = t - 0.05;
	for (new i = 0; i < BOTS; i++) set_member(g_Bot[i], m_fLastMovement, t);             // or the game kicks the hider as idle
	new bool:first = true;
	while (g_Next <= t) {
		g_Next += FT;
		hopper(BHOP); hopper(GS);
		if (first) stabber(); else idle();
		first = false;
	}
}
move(id, const Float:a[3], Float:side, b, Float:fwd = 0.0) { set_entvar(id, var_v_angle, a); set_entvar(id, var_angles, a); engfunc(EngFunc_RunPlayerMove, id, a, fwd, side, 0.0, b, 0, 10); }

hopper(i) {
	new id = g_Bot[i], Float:o[3], Float:v[3], Float:a[3], b;
	if (!is_user_alive(id)) { place(i); return; }
	get_entvar(id, var_origin, o); get_entvar(id, var_velocity, v);
	new Float:sp = floatsqroot(v[0] * v[0] + v[1] * v[1]), bool:gr = bool:(get_entvar(id, var_flags) & FL_ONGROUND);
	if (get_distance_f(o, g_Spot[i]) > 160.0) { place(i); return; }                 // out of his circle: back, this hop does not count
	if (gr) {
		if (!g_Floor[i]++) { g_Hops[i]++; if (sp > g_Top[i]) g_Top[i] = sp; if (sp > 420.0) { v[0] *= 300.0 / sp; v[1] *= 300.0 / sp; set_entvar(id, var_velocity, v); } }
		if (sp < 200.0) { a[1] = floatatan2(v[1], v[0], degrees); if (g_Floor[i] > 20) { place(i); return; } }
		if (g_Floor[i] == 1) b = i == BHOP ? IN_JUMP : IN_DUCK;                     // the exact frame, once
	} else g_Floor[i] = 0;
	// Perfect air strafe: he looks exactly where he flies and pushes straight to the side. That is all speed one frame can give.
	a[1] = floatatan2(v[1], v[0], degrees);
	// left and right in turn, as long as the next curve stays in his circle
	if (++g_SideT[i] > 24) {
		new Float:r = sp * sp / 3000.0, Float:k = (g_Side[i] ? 1.0 : -1.0) * r / floatmax(sp, 1.0), Float:c[2];
		c[0] = o[0] - v[1] * k - g_Spot[i][0]; c[1] = o[1] + v[0] * k - g_Spot[i][1];
		if (!gr && c[0] * c[0] + c[1] * c[1] < 4900.0) { g_Side[i] = !g_Side[i]; g_SideT[i] = 0; g_Late[i] = random_num(-1, 5); }
	}
	new Float:s = g_Side[i] ? 400.0 : -400.0, Float:f;
	b |= g_Side[i] ? IN_MOVERIGHT : IN_MOVELEFT;
	if (g_Style == 1) {                                                             // a hand: beside the best angle, slowly drifting, and late with the mouse
		if (random_num(0, 7) == 0) g_ErrTo[i] = random_float(-6.0, 6.0);
		g_Err[i] += (g_ErrTo[i] - g_Err[i]) * 0.15; a[1] += g_Err[i];
		if (g_SideT[i] < g_Late[i]) a[1] += g_Side[i] ? 4.0 * float(g_SideT[i] + 1) : -4.0 * float(g_SideT[i] + 1);
	} else if (g_Style == 2) {                                                      // looks to the side, the move is turned so that it still fits
		a[1] += 40.0; f = s * floatsin(40.0, degrees) * -1.0; s *= floatcos(40.0, degrees);
	}
	move(id, a, s, b, f);
}
Float:reach(Float:dirTo[3]) {
	new Float:e[3], Float:p[3], Float:w[3]; get_entvar(g_Bot[STAB], var_origin, e); get_entvar(g_Bot[STAB], var_view_ofs, w); get_entvar(g_Bot[PREY], var_origin, p);
	for (new j = 0; j < 3; j++) { e[j] += w[j]; new Float:h = j == 2 ? 36.0 : 16.0; dirTo[j] = floatclamp(e[j], p[j] - h, p[j] + h) - e[j]; }
	return floatsqroot(dirTo[0] * dirTo[0] + dirTo[1] * dirTo[1] + dirTo[2] * dirTo[2]);
}
stabber() {
	new id = g_Bot[STAB], p = g_Bot[PREY], Float:a[3], Float:to[3], Float:t = get_gametime();
	if (!is_user_alive(id)) { place(STAB); return; } if (!is_user_alive(p)) { place(PREY); return; }
	// the match system changes teams after a kill or a new round
	if (get_member(id, m_iTeam) != TEAM_CT) { rg_set_user_team(id, TEAM_CT, MODEL_AUTO, true); place(STAB); }
	if (get_member(p, m_iTeam) != TEAM_TERRORIST) { rg_set_user_team(p, TEAM_TERRORIST, MODEL_AUTO, true); place(PREY); }
	new Float:d = reach(to), b;
	if (d > 1.0) { vector_to_angle(to, a); a[0] = -a[0]; while (a[0] > 180.0) a[0] -= 360.0; while (a[0] < -180.0) a[0] += 360.0; }
	if (d <= 48.0 && t > g_NextStab) { b = IN_ATTACK2; g_NextStab = t + 0.6; g_Far = -1.0; }
	engfunc(EngFunc_SetOrigin, id, g_Spot[STAB]); move(id, a, 0.0, b);
	// the hider runs at him, 280 units a second, and starts again after the stab
	if (g_Far < 0.0) { if (t > g_NextStab - 0.55) g_Far = AWAY; } else if (g_Far > 60.0) g_Far -= 2.8;
	if (g_Far >= 0.0) { new Float:o[3]; for (new j = 0; j < 3; j++) o[j] = g_Spot[STAB][j] + g_Dir[j] * g_Far; engfunc(EngFunc_SetOrigin, p, o); }
	set_entvar(p, var_velocity, Float:{0.0, 0.0, 0.0}); set_entvar(p, var_health, 100.0);
	idle();
}
idle() { new Float:a[3]; if (is_user_alive(g_Bot[PREY])) move(g_Bot[PREY], a, 0.0, 0); }
