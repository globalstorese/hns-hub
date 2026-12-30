// KAYTOS Checker (CS 1.6) - counts how exactly everybody hops, gstrafes and stabs, for the Checker page on kaytos.xyz.
//
// The same counting as kaytos_check.sp on CS:GO, in frames of the player's own game (one command = one frame, 10 ms at 100 fps).
// It only counts: nobody is punished and nothing is changed in the game. For stabs the enemy is looked at where he was on the
// player's screen (ping and interpolation taken out, like the game does it).
//
// KaytosCheckBot.sma has bots that do all of it perfectly. They go through the same counting and are saved as BOT: that is the 100 %.
//
// Table kt_check: steamid, day (days since 1970), k = what is counted, n = how often. The numbers k are those of kaytos_check.sp;
// 104 / 105 are only here: how long the frames were (ms) and how many.

#include <amxmodx>
#include <fakemeta>
#include <hamsandwich>
#include <reapi>
#include "kaytos_db.inc"

#define KEYS 210
#define RING 16
#define WIN 13
#define HIST 64
#define SLOTS 33
new const Float:REACH = 48.0;

new g_N[SLOTS][KEYS], g_Id[SLOTS][35], g_Cmd[SLOTS], g_Press[SLOTS][2][RING], g_PressN[SLOTS][2], g_Up[SLOTS], g_Hold[SLOTS], g_Was[SLOTS], g_Btn[SLOTS], Float:g_Lerp[SLOTS];
new bool:g_Ground[SLOTS], bool:g_Open[SLOTS], g_GroundT[SLOTS], g_AirT[SLOTS], g_Land[SLOTS], g_Streak[SLOTS][2], Float:g_Pos0[SLOTS][3];
new Float:g_Pos[SLOTS][HIST][3], Float:g_Half[SLOTS][HIST], Float:g_When[HIST], g_H;            // half: 36 standing, 18 ducked
new g_In[SLOTS][SLOTS], bool:g_Armed[SLOTS][SLOTS], bool:g_ReadyAt[SLOTS][SLOTS], Float:g_Ang[SLOTS][8][2], g_SnapAt[SLOTS], Float:g_SnapFrom[SLOTS][2], bool:g_Alive[SLOTS], g_Msec[SLOTS];

public plugin_init() {
	register_plugin("KAYTOS Checker", "1.1.0", "KAYTOS");
	register_srvcmd("kt_checkinfo", "cmdInfo");
	register_forward(FM_CmdStart, "OnCmd");
	register_forward(FM_StartFrame, "OnFrame");
	RegisterHookChain(RG_CBasePlayer_PostThink, "OnThink", true);
	RegisterHookChain(RG_CBasePlayer_Spawn, "OnSpawn", true);
	RegisterHookChain(RG_CBasePlayer_TakeDamage, "OnHurt", true);
	RegisterHam(Ham_Weapon_SecondaryAttack, "weapon_knife", "OnStab", true);
	set_task(60.0, "saveAll", 1, .flags = "b");
	set_task(1.0, "second", 2, .flags = "b");
}
public plugin_cfg() set_task(4.0, "start", 3);
public start() {
	if (!db_open()) return;
	db_run("CREATE TABLE IF NOT EXISTS kt_check (steamid VARCHAR(32) NOT NULL, day SMALLINT UNSIGNED NOT NULL, k SMALLINT UNSIGNED NOT NULL, n INT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (steamid, day, k)) DEFAULT CHARSET=utf8mb4");
	db_run("CREATE TABLE IF NOT EXISTS kt_check_who (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', updated INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
}
public plugin_end() { saveAll(); db_close(); }

public client_authorized(id) { clear(id); arrayset(g_N[id], 0, KEYS); if (is_user_bot(id) || is_user_hltv(id) || !steam0(id, g_Id[id], charsmax(g_Id[]))) g_Id[id][0] = 0; }
// KaytosCheckBot calls this for its own bots: they are the 100 %
public as_bot(id) if (is_user_bot(id)) { arrayset(g_N[id], 0, KEYS); copy(g_Id[id], charsmax(g_Id[]), "BOT"); }
public client_disconnected(id) { save(id); g_Id[id][0] = 0; g_Alive[id] = false; for (new i = 0; i < SLOTS; i++) { g_In[i][id] = g_In[id][i] = 0; g_Armed[i][id] = g_Armed[id][i] = false; } }
public OnSpawn(const id) clear(id);
clear(id) {
	g_Cmd[id] = 100; g_Was[id] = 0; g_Ground[id] = g_Open[id] = false; g_GroundT[id] = g_AirT[id] = g_Streak[id][0] = g_Streak[id][1] = g_SnapAt[id] = 0; g_PressN[id][0] = g_PressN[id][1] = 0;
	for (new i = 0; i < RING; i++) g_Press[id][0][i] = g_Press[id][1][i] = -1000;
	for (new i = 0; i < SLOTS; i++) { g_In[id][i] = 0; g_Armed[id][i] = false; }
}

public saveAll() for (new i = 1; i <= MaxClients; i++) if (g_Id[i][0]) save(i);
save(id) {
	if (g_hDb == Empty_Handle || !g_Id[id][0] || !is_user_connected(id) && !g_N[id][0] && !g_N[id][80] && !g_N[id][40]) return;
	static q[6000]; new day = get_systime() / 86400, len, rows, bool:any;
	len = formatex(q, charsmax(q), "INSERT INTO kt_check (steamid, day, k, n) VALUES ");
	for (new k = 0; k < KEYS && len < sizeof(q) - 200; k++) if (g_N[id][k]) { if (k < 100) any = true; len += formatex(q[len], charsmax(q) - len, "%s('%s',%d,%d,%d)", rows++ ? "," : "", g_Id[id], day, k, g_N[id][k]); }
	if (!any) return;                                                          // nothing but time and ping: not worth a line
	formatex(q[len], charsmax(q) - len, " ON DUPLICATE KEY UPDATE n = IF(k >= 200, GREATEST(n, VALUES(n)), n + VALUES(n))");
	db_run(q);
	new n[33], e[70]; if (is_user_bot(id)) copy(n, charsmax(n), "KAYTOS bot"); else get_user_name(id, n, charsmax(n)); db_esc(n, e, charsmax(e));
	formatex(q, charsmax(q), "INSERT INTO kt_check_who (steamid, name, updated) VALUES ('%s','%s',UNIX_TIMESTAMP()) ON DUPLICATE KEY UPDATE name = VALUES(name), updated = VALUES(updated)", g_Id[id], e);
	db_run(q);
	arrayset(g_N[id], 0, KEYS);
}

public cmdInfo() {
	new l[900], n;
	for (new i = 1; i <= MaxClients; i++) if (is_user_connected(i)) { n = 0; l[0] = 0; for (new k = 0; k < KEYS && n < sizeof(l) - 20; k++) if (g_N[i][k]) n += formatex(l[n], charsmax(l) - n, "%d:%d ", k, g_N[i][k]); server_print("[kt_check] %n %s %s", i, g_Id[i][0] ? "" : "(not saved)", l); }
	if (read_argc() > 1) saveAll();
	return PLUGIN_HANDLED;
}

public second() for (new id = 1; id <= MaxClients; id++) if (g_Id[id][0] && is_user_alive(id) && !is_user_bot(id)) {
	new ms, loss; get_user_ping(id, ms, loss);
	if (ms < 0 || ms > 2000) continue;
	g_N[id][100]++; g_N[id][101] += ms; g_N[id][102] += loss * 10; if (ms > g_N[id][202]) g_N[id][202] = ms;
}

public OnFrame() {
	g_H++; new k = g_H % HIST; g_When[k] = get_gametime();
	for (new i = 1; i <= MaxClients; i++) { g_Alive[i] = bool:is_user_alive(i); if (g_Alive[i]) { get_entvar(i, var_origin, g_Pos[i][k]); g_Half[i][k] = get_entvar(i, var_flags) & FL_DUCKING ? 18.0 : 36.0; } else g_Half[i][k] = 0.0; }
}
public OnCmd(id, uc) { g_Btn[id] = get_uc(uc, UC_Buttons); g_Msec[id] = get_uc(uc, UC_Msec); g_Lerp[id] = float(get_uc(uc, UC_LerpMsec)) / 1000.0; }

public OnThink(const id) {
	if (!is_user_alive(id)) return;
	new now = ++g_Cmd[id], b = g_Btn[id], down = b & ~g_Was[id], up = g_Was[id] & ~b;
	g_Was[id] = b;
	if (down & IN_JUMP) g_Press[id][0][g_PressN[id][0]++ % RING] = now;
	if (down & IN_DUCK) g_Press[id][1][g_PressN[id][1]++ % RING] = now;
	if (up & IN_DUCK) { g_Up[id] = now; g_Hold[id] = now - g_Press[id][1][(g_PressN[id][1] + RING - 1) % RING]; }
	hops(id, now, b);
	reach(id, now);
	new Float:a[3]; get_entvar(id, var_v_angle, a); g_Ang[id][now % 8][0] = a[0]; g_Ang[id][now % 8][1] = a[1];
}

// ---------------------------------------------------------------- bhops and gstrafes
hops(id, now, b) {
	new Float:o[3], Float:v[3]; get_entvar(id, var_origin, o); get_entvar(id, var_velocity, v);
	new fl = get_entvar(id, var_flags), bool:walk = get_entvar(id, var_movetype) == MOVETYPE_WALK && get_entvar(id, var_waterlevel) < 2, bool:gr = walk && fl & FL_ONGROUND;
	new Float:sp = floatsqroot(v[0] * v[0] + v[1] * v[1]);
	if (!walk || get_distance_f(o, g_Pos0[id]) > 70.0) { g_Open[id] = false; g_AirT[id] = 0; }        // ladder, noclip, teleport
	else if (gr) {
		if (!g_Ground[id]) { g_GroundT[id] = 0; g_Open[id] = g_AirT[id] >= 16 && sp > 180.0; g_Land[id] = now; if (g_Open[id]) { g_N[id][104] += g_Msec[id]; g_N[id][105]++; } }
		g_GroundT[id]++; g_AirT[id] = 0;
		if (g_Open[id] && g_GroundT[id] > WIN + 1) {                                                      // stayed on the floor: did he try and come too early?
			g_Open[id] = false;
			if (pressed(id, 0, now)) { window(id, 0, now); g_N[id][0]++; g_N[id][9]++; g_Streak[id][0] = 0; }
			else if (pressed(id, 1, now) && !(b & IN_DUCK)) { window(id, 1, now); g_N[id][40]++; g_N[id][49]++; g_Streak[id][1] = 0; }
		}
	} else {
		if (g_Ground[id] && g_Open[id]) {
			new bool:jump = v[2] > 150.0 && b & IN_JUMP, bool:gs = !jump && o[2] - g_Pos0[id][2] > 12.0 && v[2] < 100.0;
			if (jump || gs) {
				// a gstrafe needs the duck pressed on the ground and let go in the next frame: two frames are the best there is
				new t = jump ? g_GroundT[id] : max(1, g_GroundT[id] - 1), k0 = jump ? 0 : 40, w = jump ? 0 : 1, k = t <= 4 ? t : t <= 6 ? 5 : t <= 8 ? 6 : t <= 11 ? 7 : 8;
				g_N[id][k0]++; g_N[id][k0 + (k < 1 ? 1 : k)]++;
				new n = window(id, w, now);
				if (t <= 1) { if (n == 1) g_N[id][k0 + 10]++; if (++g_Streak[id][w] > g_N[id][200 + w]) g_N[id][200 + w] = g_Streak[id][w]; } else g_Streak[id][w] = 0;
				if (gs) { new h = g_Hold[id]; if (now - g_Up[id] < 4 && h > 0 && h < 18) g_N[id][k0 + (h <= 4 ? 30 + h : h <= 6 ? 35 : h <= 9 ? 36 : h <= 13 ? 37 : 38)]++; }
			}
			g_Open[id] = false;
		}
		g_AirT[id]++;
	}
	g_Ground[id] = gr; g_Pos0[id] = o;
}
bool:pressed(id, w, now) { for (new i = 0; i < RING; i++) if (g_Press[id][w][i] >= g_Land[id] - WIN && g_Press[id][w][i] <= now) return true; return false; }
window(id, w, now) {
	new b = w ? 40 : 0, n, last = -1, first = g_Land[id] + 1, off = 99;
	for (new i = RING; i > 0; i--) {
		new p = g_Press[id][w][(g_PressN[id][w] + RING - i) % RING];
		if (p < g_Land[id] - WIN || p > now) continue;
		n++;
		if (last > 0) { new s = p - last; g_N[id][b + 21]++; g_N[id][b + (s <= 6 ? 11 + (s < 2 ? 2 : s) : s <= 8 ? 18 : s <= 12 ? 19 : 20)]++; }
		last = p;
		new d = (w && g_Up[id] >= p && g_Up[id] - p < 18 ? g_Up[id] : p) - first - w;
		if (abs(d) < abs(off)) off = d;
	}
	if (n) { g_N[id][b + 11] += n; g_N[id][b + 12]++; g_N[id][b + 26 + clamp(off, -4, 4)]++; }
	return n;
}

// ---------------------------------------------------------------- stabs
// the server frame he had on his screen
seen(id) {
	if (is_user_bot(id)) return g_H % HIST;
	new ms, loss; get_user_ping(id, ms, loss);
	new Float:t = get_gametime() - floatmin(float(ms) / 1000.0, 0.5) - floatclamp(g_Lerp[id], 0.0, 0.1), k = g_H;
	for (new i = 0; i < HIST - 1 && g_H - i > 0; i++) { k = g_H - i; if (g_When[k % HIST] <= t) break; }
	return k % HIST;
}
// from the eyes to the nearest point of his body, -1 = not there
Float:to_body(i, k, const Float:eye[3], Float:to[3]) {
	if (g_Half[i][k] <= 0.0) return -1.0;
	for (new j = 0; j < 3; j++) { new Float:h = j == 2 ? g_Half[i][k] : 16.0, Float:lo = g_Pos[i][k][j] - h, Float:hi = g_Pos[i][k][j] + h; to[j] = floatclamp(eye[j], lo, hi) - eye[j]; }
	return floatsqroot(to[0] * to[0] + to[1] * to[1] + to[2] * to[2]);
}
bool:knife(id) { new w = get_member(id, m_pActiveItem); return !is_nullent(w) && get_member(w, m_iId) == WEAPON_KNIFE; }
eyes(id, Float:e[3]) { new Float:v[3]; get_entvar(id, var_origin, e); get_entvar(id, var_view_ofs, v); for (new j = 0; j < 3; j++) e[j] += v[j]; }
Float:diff(Float:a, Float:b) { new Float:d = a - b; while (d > 180.0) d -= 360.0; while (d < -180.0) d += 360.0; return d; }

reach(id, now, bool:force = false) {
	new Float:a[3]; get_entvar(id, var_v_angle, a);
	if (g_SnapAt[id] && now - g_SnapAt[id] >= 3) { if (floatabs(diff(a[1], g_SnapFrom[id][1])) + floatabs(a[0] - g_SnapFrom[id][0]) < 6.0) g_N[id][93]++; g_SnapAt[id] = 0; }
	if (!knife(id)) return;
	new w = get_member(id, m_pActiveItem), bool:rd = force || Float:get_member(w, m_Weapon_flNextSecondaryAttack) <= 0.0, k = seen(id), TeamName:t = get_member(id, m_iTeam), Float:e[3], Float:to[3];
	eyes(id, e);
	for (new i = 1; i <= MaxClients; i++) {
		if (i == id || !g_Alive[i] || get_member(i, m_iTeam) == t) { g_In[id][i] = 0; g_Armed[id][i] = false; continue; }
		new Float:d = to_body(i, k, e, to);
		if (d < 0.0) continue;
		if (d > REACH + 14.0) { g_In[id][i] = 0; g_Armed[id][i] = d < 400.0; }
		else if (d <= REACH && g_Armed[id][i] && !g_In[id][i]) { g_In[id][i] = now; g_Armed[id][i] = false; g_ReadyAt[id][i] = rd; }
	}
}
// both buttons end up here (HnsMatchSystem makes a stab of the left one)
public OnStab(const w) {
	new id = get_member(w, m_pPlayer);
	if (id < 1 || id > MaxClients || !is_user_alive(id)) return;
	new now = g_Cmd[id] + 1, k = seen(id), TeamName:t = get_member(id, m_iTeam), best, Float:e[3], Float:to[3], Float:bt[3], Float:bd = 80.0, Float:a[3];
	reach(id, now, true);                                                     // he may have come into reach in this very frame
	eyes(id, e); get_entvar(id, var_v_angle, a);
	for (new i = 1; i <= MaxClients; i++) if (i != id && is_user_connected(i) && get_member(i, m_iTeam) != t) { new Float:d = to_body(i, k, e, to); if (d >= 0.0 && d < bd) { bd = d; best = i; bt = to; } }
	if (!best) return;
	new Float:want[3], Float:off;
	if (bd > 1.0) { vector_to_angle(bt, want); want[0] = -want[0]; while (want[0] > 180.0) want[0] -= 360.0; while (want[0] < -180.0) want[0] += 360.0; off = floatsqroot(floatpower(diff(want[1], a[1]), 2.0) + floatpower(diff(want[0], a[0]), 2.0)); }
	if (off > 75.0) return;                                                    // not meant for him
	new Float:mid[3], Float:fr; for (new j = 0; j < 3; j++) mid[j] = e[j] + bt[j];
	engfunc(EngFunc_TraceLine, e, mid, IGNORE_MONSTERS, id, 0); get_tr2(0, TR_flFraction, fr);
	if (fr < 1.0) return;
	g_N[id][80]++;
	if (bd > REACH) g_N[id][82]++;
	else if (g_In[id][best]) {
		if (g_ReadyAt[id][best]) { new r = now - g_In[id][best]; if (r < 100) { g_N[id][91]++; g_N[id][r <= 2 ? 83 + r : r <= 4 ? 86 : r <= 8 ? 87 : r <= 16 ? 88 : r <= 32 ? 89 : 90]++; } }
		g_In[id][best] = 0;
	}
	g_N[id][94] += floatround(off * 10.0);
	if (bd > 40.0 && bd <= REACH) g_N[id][95]++;
	if (off < 3.0) g_N[id][96]++;
	new c = (now - 2) % 8, Float:turn = floatsqroot(floatpower(diff(a[1], g_Ang[id][c][1]), 2.0) + floatpower(a[0] - g_Ang[id][c][0], 2.0));
	if (turn > 25.0 && off < 6.0) { g_N[id][92]++; g_SnapAt[id] = now; g_SnapFrom[id][0] = g_Ang[id][c][0]; g_SnapFrom[id][1] = g_Ang[id][c][1]; }
}
public OnHurt(const id, inf, att, Float:dmg, bits) if (att > 0 && att <= MaxClients && att != id && inf == att && dmg > 0.0 && is_user_connected(att) && knife(att)) g_N[att][81]++;
