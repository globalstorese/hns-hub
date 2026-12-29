// KAYTOS PC scan (CS 1.6) - /scan on the server for KAYTOS Scan on kaytos.xyz. The same as kaytos_pcscan.sp on CS:GO, on the same tables:
//   /scan <name>   admins: asks a player to scan his PC. He sees where to get it, the admins see when he starts and the result.
//   /scan          everybody: where to get it, and your own last result.
// He has kt_scan_minutes to start. When he is asked, the last minutes of everybody are saved, so the admins can watch them next to
// the result. A code goes into every player's game console (KTSCAN-...): the scan has to find it. Nobody is kicked or banned by it.

#include <amxmodx>
#include <amxmisc>
#include <reapi>
#include "kaytos_db.inc"

#define SITE "kaytos.xyz/scan"
#define SLOTS 33
#define KEEP_MS 240000
#define FRAMES 4800
#define CELLS 7
#define CHUNK 14000

new g_Id[SLOTS][35], g_Asked[SLOTS], bool:g_Begun[SLOTS], g_Told[SLOTS], bool:g_Late[SLOTS], g_Code[SLOTS][9], g_pMin;
new Array:g_Ring[SLOTS], g_Head[SLOTS], Float:g_Last[SLOTS], Array:g_Save[SLOTS], g_SaveHead[SLOTS], g_SaveN[SLOTS], g_SaveId[SLOTS][35], g_SaveAt, g_SaveKey, g_SaveChunk, g_SavePos, g_SaveBase, bool:g_Saving;
new g_Buf[CHUNK + 1200];

public plugin_init() {
	register_plugin("KAYTOS PC scan", "1.0.0", "KAYTOS");
	register_clcmd("say", "cmdSay"); register_clcmd("say_team", "cmdSay");
	register_srvcmd("kt_scan_prooftest", "cmdProof");
	g_pMin = register_cvar("kt_scan_minutes", "5");
	RegisterHookChain(RG_CBasePlayer_PostThink, "OnThink", true);
	set_task(8.0, "look", 1, .flags = "b"); set_task(30.0, "here", 2, .flags = "b"); set_task(0.1, "saveStep", 3, .flags = "b");
}
public plugin_cfg() set_task(4.0, "start", 4);
public start() {
	if (!db_open()) return;
	db_run("CREATE TABLE IF NOT EXISTS kt_scan_ask (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', by_name VARCHAR(64) NOT NULL DEFAULT '', by_id VARCHAR(32) NOT NULL DEFAULT '', at INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
	db_run("CREATE TABLE IF NOT EXISTS kt_scan_here (steamid VARCHAR(32) NOT NULL PRIMARY KEY, code CHAR(8) NOT NULL DEFAULT '', ip CHAR(64) NOT NULL DEFAULT '', seen INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
	db_run("ALTER TABLE kt_scan_here ADD COLUMN game VARCHAR(8) NOT NULL DEFAULT 'CS:GO'");
	db_run("CREATE TABLE IF NOT EXISTS kt_scan_proof (id INT UNSIGNED NOT NULL PRIMARY KEY, steamid VARCHAR(32) NOT NULL, at INT UNSIGNED NOT NULL, map VARCHAR(64) NOT NULL DEFAULT '', length_ms INT UNSIGNED NOT NULL DEFAULT 0, players TEXT NOT NULL, done TINYINT NOT NULL DEFAULT 0, KEY steamid (steamid, at)) DEFAULT CHARSET=utf8mb4");
	db_run("CREATE TABLE IF NOT EXISTS kt_scan_frames (proof INT UNSIGNED NOT NULL, steamid VARCHAR(35) NOT NULL, chunk SMALLINT UNSIGNED NOT NULL, data MEDIUMTEXT NOT NULL, PRIMARY KEY (proof, steamid, chunk)) DEFAULT CHARSET=ascii");
	for (new i = 1; i <= MaxClients; i++) if (is_user_connected(i)) client_putinserver(i);
}
public plugin_end() db_close();

say(id, const fmt[], any:...) {
	new m[190]; vformat(m, charsmax(m), fmt, 3);
	if (!id) { server_print("[KAYTOS] %s", m); return; }
	if (is_user_connected(id)) client_print_color(id, print_team_default, "^4[KAYTOS]^1 %s", m);
}
bool:admin(id) return get_user_flags(id) & (ADMIN_KICK | ADMIN_BAN | ADMIN_RCON) != 0;
admins(but, const fmt[], any:...) { new m[190]; vformat(m, charsmax(m), fmt, 3); for (new i = 1; i <= MaxClients; i++) if (i != but && is_user_connected(i) && !is_user_bot(i) && admin(i)) say(i, "%s", m); }
label(const r[], o[], len) copy(o, len, equal(r, "clean") ? "^4Clean^1" : equal(r, "part") ? "Clean, game closed" : equal(r, "cheat") ? "^3Cheat found^1" : equal(r, "broken") ? "Not finished" : "^3Needs a look^1");
ago(at, o[], len) { new m = (get_systime() - at) / 60; if (m < 1) copy(o, len, "just now"); else if (m < 90) formatex(o, len, "%d min ago", m); else if (m < 2880) formatex(o, len, "%d hours ago", m / 60); else formatex(o, len, "%d days ago", m / 1440); }

public client_disconnected(id) {
	if (g_Asked[id]) admins(id, "%n left %s.", id, g_Begun[id] ? "while his PC was being scanned" : "without scanning his PC");
	reset(id); if (g_Ring[id]) ArrayDestroy(g_Ring[id]); g_Head[id] = 0;
}
reset(id) { g_Asked[id] = 0; g_Begun[id] = false; g_Id[id][0] = 0; g_Told[id] = 0; g_Late[id] = false; g_Code[id][0] = 0; }
public client_putinserver(id) {
	reset(id);
	if (is_user_bot(id) || is_user_hltv(id) || !steam0(id, g_Id[id], charsmax(g_Id[]))) { g_Id[id][0] = 0; return; }
	if (g_hDb == Empty_Handle) return;
	new q[420], ip[32], u[2]; static const AB[] = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
	for (new i = 0; i < 8; i++) g_Code[id][i] = AB[random(32)];
	g_Code[id][8] = 0;
	get_user_ip(id, ip, charsmax(ip), 1);
	formatex(q, charsmax(q), "REPLACE INTO kt_scan_here (steamid, code, ip, seen, game) VALUES ('%s', '%s', SHA2('kaytos-ip|%s', 256), %d, 'CS 1.6')", g_Id[id], g_Code[id], ip, get_systime());
	db_run(q);
	u[0] = get_user_userid(id);
	set_task(3.0, "showLater", 100 + id);
	formatex(q, charsmax(q), "SELECT a.at FROM kt_scan_ask a WHERE a.steamid = '%s' AND a.at > %d AND NOT EXISTS (SELECT 1 FROM kt_scan s WHERE s.steamid = a.steamid AND s.ended >= a.at)", g_Id[id], get_systime() - 86400);
	SQL_ThreadQuery(g_hDb, "gotOpen", q, u, sizeof(u));
	formatex(q, charsmax(q), "SELECT result, ended FROM kt_scan WHERE steamid = '%s' AND ended > 0 ORDER BY ended DESC LIMIT 1", g_Id[id]);
	SQL_ThreadQuery(g_hDb, "gotJoin", q, u, sizeof(u));
}
public showLater(t) showCode(t - 100);
showCode(id) if (g_Code[id][0] && is_user_connected(id)) client_print(id, print_console, "KTSCAN-%s", g_Code[id]);
who(const u[]) { new i = find_player_ex(FindPlayer_MatchUserId, u[0]); return i; }
bool:okq(fail, num, const err[]) { if (fail == TQUERY_SUCCESS) return true; log_amx("PC scan: SQL %d: %s", num, err); return false; }
public gotOpen(fail, Handle:q, const err[], num, const u[], size, Float:t) { new id = who(u); if (okq(fail, num, err) && id && SQL_NumResults(q)) g_Asked[id] = SQL_ReadResult(q, 0); }
public gotJoin(fail, Handle:q, const err[], num, const u[], size, Float:t) {
	new id = who(u); if (!okq(fail, num, err) || !id || !SQL_NumResults(q)) return;
	new r[12], l[40], w[24]; SQL_ReadResult(q, 0, r, charsmax(r)); if (!equal(r, "cheat")) return;
	label(r, l, charsmax(l)); ago(SQL_ReadResult(q, 1), w, charsmax(w)); admins(id, "%n joined. His last PC scan, %s: %s", id, w, l);
}
public here() {
	if (g_hDb == Empty_Handle) return;
	static q[1800]; new n = formatex(q, charsmax(q), "UPDATE kt_scan_here SET seen = %d WHERE steamid IN (", get_systime()), k;
	for (new i = 1; i <= MaxClients; i++) if (g_Code[i][0] && is_user_connected(i)) { n += formatex(q[n], charsmax(q) - n, "%s'%s'", k++ ? "," : "", g_Id[i]); if (g_Asked[i]) showCode(i); }
	if (!k) return;
	add(q, charsmax(q), ")"); db_run(q);
}

// ---- the last minutes: ms, x, y, z, pitch, yaw, state (the same numbers as in the round replays), 20 times a second
public OnThink(const id) {
	new Float:t = get_gametime();
	if (t - g_Last[id] < 0.049 && t >= g_Last[id] || !is_user_alive(id)) return;
	g_Last[id] = t;
	new f[CELLS], Float:o[3], Float:a[3], fl = get_entvar(id, var_flags), w = get_member(id, m_pActiveItem), k;
	get_entvar(id, var_origin, o); get_entvar(id, var_v_angle, a);
	if (!is_nullent(w)) switch (get_member(w, m_iId)) { case WEAPON_FLASHBANG: k = 1; case WEAPON_SMOKEGRENADE: k = 2; case WEAPON_HEGRENADE: k = 3; }
	f[0] = floatround(t * 1000.0, floatround_floor); for (new i = 0; i < 3; i++) f[1 + i] = floatround(o[i] * 10.0); f[4] = floatround(a[0] * 10.0); f[5] = floatround(a[1] * 10.0);
	f[6] = (fl & FL_DUCKING ? 1 : 0) | (fl & FL_ONGROUND ? 2 : 0) | (k << 2) | ((get_member(id, m_iTeam) == TEAM_TERRORIST ? 1 : 2) << 5);
	if (!g_Ring[id]) { g_Ring[id] = ArrayCreate(CELLS, 512); g_Head[id] = 0; }
	if (ArraySize(g_Ring[id]) < FRAMES) ArrayPushArray(g_Ring[id], f); else { ArraySetArray(g_Ring[id], g_Head[id], f); g_Head[id] = (g_Head[id] + 1) % FRAMES; }
}
saveProof(id) {
	if (g_Saving || g_hDb == Empty_Handle || !g_Ring[id] || ArraySize(g_Ring[id]) < 100) return;
	new now = floatround(get_gametime() * 1000.0, floatround_floor), n, nm[33], e[70], map[64];
	g_SaveKey = get_systime(); g_SaveBase = max(0, now - KEEP_MS);
	static pl[3000], q[4000]; pl[0] = 0;
	for (new i = 1; i <= MaxClients; i++) {
		if (g_Save[i]) ArrayDestroy(g_Save[i]);
		if (!is_user_connected(i) || !g_Ring[i]) continue;
		new TeamName:t = get_member(i, m_iTeam); if (t != TEAM_TERRORIST && t != TEAM_CT) continue;
		g_Save[i] = ArrayClone(g_Ring[i]); g_SaveN[i] = ArraySize(g_Save[i]); g_SaveHead[i] = g_SaveN[i] < FRAMES ? 0 : g_Head[i];
		if (g_Id[i][0]) copy(g_SaveId[i], charsmax(g_SaveId[]), g_Id[i]); else formatex(g_SaveId[i], charsmax(g_SaveId[]), "BOT%d", i);
		get_user_name(i, nm, charsmax(nm)); replace_all(nm, charsmax(nm), "|", "/"); db_esc(nm, e, charsmax(e));
		n += formatex(pl[n], charsmax(pl) - n, "%s%s|%s|%d|0|0|0|0|1", n ? "\n" : "", g_SaveId[i], e, t == TEAM_TERRORIST ? 1 : 2);
	}
	get_mapname(map, charsmax(map));
	formatex(q, charsmax(q), "REPLACE INTO kt_scan_proof (id, steamid, at, map, length_ms, players) VALUES (%d, '%s', %d, '%s', %d, '%s')", g_SaveKey, g_Id[id], g_SaveKey, map, now - g_SaveBase, pl);
	db_run(q);
	formatex(q, charsmax(q), "DELETE f, p FROM kt_scan_proof p LEFT JOIN kt_scan_frames f ON f.proof = p.id WHERE p.at < %d", g_SaveKey - 14 * 86400); db_run(q);
	g_Saving = true; g_SaveAt = 1; g_SaveChunk = 0; g_SavePos = 0;
}
public saveStep() {
	if (!g_Saving) return;
	while (g_SaveAt <= MaxClients && (!g_Save[g_SaveAt] || g_SavePos >= g_SaveN[g_SaveAt])) { if (g_Save[g_SaveAt]) ArrayDestroy(g_Save[g_SaveAt]); g_SaveAt++; g_SaveChunk = 0; g_SavePos = 0; }
	if (g_SaveAt > MaxClients) { new q[96]; formatex(q, charsmax(q), "UPDATE kt_scan_proof SET done = 1 WHERE id = %d", g_SaveKey); db_run(q); g_Saving = false; return; }
	new i = g_SaveAt, f[CELLS], n = formatex(g_Buf, charsmax(g_Buf), "REPLACE INTO kt_scan_frames (proof, steamid, chunk, data) VALUES (%d, '%s', %d, '", g_SaveKey, g_SaveId[i], g_SaveChunk++);
	for (new k = 0; k < 300 && g_SavePos < g_SaveN[i] && n < CHUNK; k++, g_SavePos++) {
		ArrayGetArray(g_Save[i], (g_SaveHead[i] + g_SavePos) % g_SaveN[i], f);
		if (f[0] < g_SaveBase) continue;
		n += formatex(g_Buf[n], charsmax(g_Buf) - n, "%d,%d,%d,%d,%d,%d,%d;", f[0] - g_SaveBase, f[1], f[2], f[3], f[4], f[5], f[6]);
	}
	formatex(g_Buf[n], charsmax(g_Buf) - n, "')"); db_run(g_Buf);
}
public cmdProof() { for (new i = 1; i <= MaxClients; i++) if (is_user_alive(i) && g_Ring[i]) { new w[35]; copy(w, charsmax(w), g_Id[i]); copy(g_Id[i], charsmax(g_Id[]), "TEST"); saveProof(i); copy(g_Id[i], charsmax(g_Id[]), w); set_task(20.0, "proofLook", 5); server_print("proof: started, %d frames", ArraySize(g_Ring[i])); break; } return PLUGIN_HANDLED; }
public proofLook() SQL_ThreadQuery(g_hDb, "proofGot", "SELECT p.done, p.length_ms, COUNT(*), COUNT(DISTINCT f.steamid), SUM(LENGTH(f.data)) FROM kt_scan_proof p JOIN kt_scan_frames f ON f.proof = p.id WHERE p.steamid = 'TEST' GROUP BY p.id ORDER BY p.id DESC LIMIT 1");
public proofGot(fail, Handle:q, const err[], num, const u[], size, Float:t) {
	if (!okq(fail, num, err)) return;
	if (!SQL_NumResults(q)) server_print("proof: nothing saved"); else server_print("proof: done %d, %d ms, %d rows of %d players, %d bytes", SQL_ReadResult(q, 0), SQL_ReadResult(q, 1), SQL_ReadResult(q, 2), SQL_ReadResult(q, 3), SQL_ReadResult(q, 4));
	db_run("DELETE f, p FROM kt_scan_proof p LEFT JOIN kt_scan_frames f ON f.proof = p.id WHERE p.steamid = 'TEST'");
}

// ---- the command
public cmdSay(id) {
	new s[80], c[12], arg[64]; read_args(s, charsmax(s)); remove_quotes(s); trim(s);
	argbreak(s, c, charsmax(c), arg, charsmax(arg)); trim(arg);
	if (!equali(c, "/scan") && !equali(c, "!scan") && !equali(c, ".scan")) return PLUGIN_CONTINUE;
	if (g_hDb == Empty_Handle) { say(id, "The scan is not connected right now."); return PLUGIN_HANDLED; }
	if (!arg[0] || !admin(id)) {
		say(id, "Scan your PC at ^4%s^1, signed in with Steam.", SITE);
		if (admin(id)) say(id, "Admins: ^4/scan <name>^1 asks a player to do it.");
		last(id, id); return PLUGIN_HANDLED;
	}
	new t = find_player_ex(FindPlayer_MatchNameSubstring | FindPlayer_CaseInsensitive | FindPlayer_ExcludeBots | FindPlayer_LastMatched, arg);
	if (!t) { say(id, "Nobody here has ^4%s^1 in his name.", arg); return PLUGIN_HANDLED; }
	if (t != find_player_ex(FindPlayer_MatchNameSubstring | FindPlayer_CaseInsensitive | FindPlayer_ExcludeBots, arg)) { say(id, "More than one player has ^4%s^1 in his name. Type more of it.", arg); return PLUGIN_HANDLED; }
	if (!g_Id[t][0]) { say(id, "Steam does not know %n yet. Try again in a moment.", t); return PLUGIN_HANDLED; }
	new a[33], b[33], ea[70], eb[70], q[420]; get_user_name(t, a, charsmax(a)); get_user_name(id, b, charsmax(b)); db_esc(a, ea, charsmax(ea)); db_esc(b, eb, charsmax(eb));
	g_Asked[t] = get_systime(); g_Begun[t] = false; g_Late[t] = false;
	formatex(q, charsmax(q), "REPLACE INTO kt_scan_ask (steamid, name, by_name, by_id, at) VALUES ('%s', '%s', '%s', '%s', %d)", g_Id[t], ea, eb, g_Id[id], g_Asked[t]); db_run(q);
	showCode(t); saveProof(t); last(id, t);
	say(id, "^4%n^1 is asked to scan his PC. You see the result here.", t); admins(id, "%s asked ^4%n^1 to scan his PC.", b, t); remind(t);
	return PLUGIN_HANDLED;
}
remind(t) {
	g_Told[t] = get_systime(); say(t, "^3An admin asks you to scan your PC for cheats.^1");
	new left = get_pcvar_num(g_pMin) - (get_systime() - g_Asked[t]) / 60;
	if (left > 0) say(t, "Stay in the game and open ^4%s^1 in your browser. You have ^4%d min^1 to start it.", SITE, left); else say(t, "Stay in the game and open ^4%s^1 in your browser. You are late, and the admins see that.", SITE);
}
last(to, id) { new q[200], u[3]; u[0] = get_user_userid(to); u[1] = get_user_userid(id); u[2] = to == id; formatex(q, charsmax(q), "SELECT result, ended FROM kt_scan WHERE steamid = '%s' AND ended > 0 ORDER BY ended DESC LIMIT 1", g_Id[id]); SQL_ThreadQuery(g_hDb, "gotLast", q, u, sizeof(u)); }
public gotLast(fail, Handle:q, const err[], num, const u[], size, Float:t) {
	new to = who(u), id = find_player_ex(FindPlayer_MatchUserId, u[1]); if (!okq(fail, num, err) || !to || !id || !SQL_NumResults(q)) return;
	new r[12], l[40], w[24]; SQL_ReadResult(q, 0, r, charsmax(r)); label(r, l, charsmax(l)); ago(SQL_ReadResult(q, 1), w, charsmax(w));
	if (u[2]) say(to, "Your last scan, %s: %s", w, l); else say(to, "Last scan of %n, %s: %s", id, w, l);
}
// asked players: has he started, is it done
public look() {
	if (g_hDb == Empty_Handle) return;
	new now = get_systime(), m = get_pcvar_num(g_pMin), q[300], u[2];
	for (new i = 1; i <= MaxClients; i++) if (g_Asked[i] && is_user_connected(i)) {
		if (now - g_Asked[i] > 86400) { g_Asked[i] = 0; continue; }
		if (!g_Begun[i] && now - g_Told[i] >= 120 && now - g_Asked[i] < 1800 && !is_user_alive(i)) remind(i);
		if (!g_Begun[i] && !g_Late[i] && now - g_Asked[i] >= m * 60) { g_Late[i] = true; admins(i, "^3%n^1 has not started his PC scan after %d min.", i, m); remind(i); }
		formatex(q, charsmax(q), "SELECT ended, result FROM kt_scan WHERE steamid = '%s' AND (ended >= %d OR (ended = 0 AND begun >= %d)) ORDER BY ended DESC, id DESC LIMIT 1", g_Id[i], g_Asked[i], g_Asked[i]);
		u[0] = get_user_userid(i); SQL_ThreadQuery(g_hDb, "gotLook", q, u, sizeof(u));
	}
}
public gotLook(fail, Handle:q, const err[], num, const u[], size, Float:t) {
	new id = who(u); if (!okq(fail, num, err) || !id || !g_Asked[id] || !SQL_NumResults(q)) return;
	if (!SQL_ReadResult(q, 0)) { if (!g_Begun[id]) { g_Begun[id] = true; admins(id, "^4%n^1 has started the scan, %d min after he was asked.", id, (get_systime() - g_Asked[id]) / 60); } return; }
	new r[12], l[40]; SQL_ReadResult(q, 1, r, charsmax(r)); label(r, l, charsmax(l)); g_Asked[id] = 0; g_Begun[id] = false;
	admins(id, "PC scan of ^4%n^1: %s. Details: ^4%s", id, l, SITE); say(id, "Your PC scan is done: %s", l);
}
