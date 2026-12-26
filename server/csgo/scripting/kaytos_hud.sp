// KAYTOS HUD (CS:GO) - speed, pre, keys and jump stats, drawn the way each player designed it.
//
// Design it on kaytos.xyz (page HUD): it is saved with your Steam account in cg_hud, and this plugin
// picks up a change within three seconds, so you see it in your game while you move things around.
// In the game: !hud (on/off, ready-made looks, colours).
//
// Two ways to draw, because CS:GO has two:
//   panel - the game's own text panel in the lower middle: five sizes, any colour, up to three rows
//   free  - plain text anywhere on the screen: any colour, one size (up to five of them)
// During a mix the panel belongs to the match clock, so the panel part becomes free text then.
// A spectator sees the numbers of the player he watches, in his own design.
//
// The design as text: "1;L1;M1;sp,p,1,5,ffffff,500,700;..." - version, labels, speed colours, then per part:
// id, place (o off, p panel, f free), row 1-3, size 1-5, colour, x and y (0-1000). The same rules are in api/src/hud.js.

#include <sourcemod>
#include <sdktools>
#undef REQUIRE_PLUGIN
#include <kaytos_mix>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS HUD (CS:GO)",
	author = "KAYTOS",
	description = "Speed, pre, keys and jump stats in your own design",
	version = "1.0.0",
	url = "https://kaytos.xyz"
};

enum { P_SPEED = 0, P_PRE, P_KEYS, P_DIST, P_STRAFES, P_SYNC, P_MAX, P_GS, P_BEST, PARTS };
char g_Id[PARTS][] = { "sp", "pr", "ky", "di", "st", "sy", "mx", "gs", "bj" };
char g_Label[PARTS][] = { "", "Pre", "", "Jump", "Strafes", "Sync", "Max", "GS", "Best" };
char g_SizeName[6][] = { "", "fontSize-sm", "fontSize-m", "fontSize-l", "fontSize-xl", "fontSize-xxl" };

#define CODE_LEN 480
char g_Preset[4][] = {
	"1;L1;M1;sp,p,1,5,ffffff,500,700;pr,p,2,3,ffc94d,500,750;ky,o,3,2,ffffff,500,800;di,o,2,3,d6ff3d,30,480;st,o,2,2,ffffff,30,525;sy,o,2,2,ffffff,30,570;mx,o,2,2,ffffff,30,615;gs,o,2,3,5ac8ff,500,640;bj,o,2,2,ffffff,30,660",
	"1;L1;M1;sp,p,1,5,ffffff,500,700;pr,p,2,3,ffc94d,500,750;ky,p,3,3,ffffff,500,800;di,f,2,3,d6ff3d,20,440;st,f,2,2,ffffff,20,485;sy,f,2,2,ffffff,20,530;mx,f,2,2,ffffff,20,575;gs,p,2,3,5ac8ff,500,640;bj,o,2,2,ffc94d,20,620",
	"1;L1;M1;sp,f,1,5,ffffff,500,600;pr,f,2,3,ffc94d,500,645;ky,o,3,3,ffffff,500,800;di,f,2,3,d6ff3d,500,690;st,o,2,2,ffffff,20,485;sy,o,2,2,ffffff,20,530;mx,o,2,2,ffffff,20,575;gs,o,2,3,5ac8ff,500,640;bj,o,2,2,ffc94d,20,620",
	"1;L0;M0;sp,p,2,4,ffffff,500,700;pr,o,2,3,ffc94d,500,750;ky,p,1,4,d6ff3d,500,800;di,o,2,3,d6ff3d,20,440;st,o,2,2,ffffff,20,485;sy,o,2,2,ffffff,20,530;mx,o,2,2,ffffff,20,575;gs,o,2,3,5ac8ff,500,640;bj,o,2,2,ffc94d,20,620"
};
char g_PresetName[4][] = { "Clean", "Everything", "Floating", "Keys" };
int g_Quick[8] = { 0xffffff, 0xd6ff3d, 0x2ae4f8, 0xffc94d, 0xff6a88, 0x7cf5b0, 0xb48cff, 0xff8a3d };
char g_QuickName[8][] = { "White", "Lime", "Cyan", "Gold", "Pink", "Mint", "Violet", "Orange" };

// ---- each player's design
bool g_On[MAXPLAYERS + 1], g_Labels[MAXPLAYERS + 1], g_Moving[MAXPLAYERS + 1], g_Loaded[MAXPLAYERS + 1];
char g_Code[MAXPLAYERS + 1][CODE_LEN], g_Place[MAXPLAYERS + 1][PARTS];
int g_Row[MAXPLAYERS + 1][PARTS], g_Size[MAXPLAYERS + 1][PARTS], g_Color[MAXPLAYERS + 1][PARTS], g_X[MAXPLAYERS + 1][PARTS], g_Y[MAXPLAYERS + 1][PARTS];
int g_SavedAt[MAXPLAYERS + 1];
bool g_FreeShown[MAXPLAYERS + 1];

// ---- what he does
float g_Speed[MAXPLAYERS + 1], g_Before[MAXPLAYERS + 1], g_Pre[MAXPLAYERS + 1], g_Dist[MAXPLAYERS + 1], g_Max[MAXPLAYERS + 1], g_Best[MAXPLAYERS + 1];
int g_Strafes[MAXPLAYERS + 1], g_Sync[MAXPLAYERS + 1], g_Keys[MAXPLAYERS + 1], g_Hops[MAXPLAYERS + 1], g_Trend[MAXPLAYERS + 1];
float g_HopAt[MAXPLAYERS + 1], g_TrendSpeed[MAXPLAYERS + 1], g_LandAt[MAXPLAYERS + 1];
bool g_Air[MAXPLAYERS + 1], g_Jumped[MAXPLAYERS + 1], g_Ground[MAXPLAYERS + 1];
float g_From[MAXPLAYERS + 1][3], g_LastPos[MAXPLAYERS + 1][3], g_LastVel[MAXPLAYERS + 1][3], g_AirMax[MAXPLAYERS + 1], g_AirPre[MAXPLAYERS + 1];
int g_AirStrafes[MAXPLAYERS + 1], g_AirSide[MAXPLAYERS + 1], g_AirTicks[MAXPLAYERS + 1], g_AirGain[MAXPLAYERS + 1];

Database g_Db;
bool g_Mix;

public APLRes AskPluginLoad2(Handle self, bool late, char[] err, int len)
{
	MarkNativeAsOptional("KMix_GetMode");
	MarkNativeAsOptional("KMix_GetStatus");
	return APLRes_Success;
}

public void OnPluginStart()
{
	RegConsoleCmd("sm_hud", Cmd_Hud, "Your HUD: speed, pre, keys and jump stats");
	RegServerCmd("kt_hudinfo", Cmd_Info, "Who has a HUD, and a self test");
	if (SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
	CreateTimer(0.1, Timer_Draw, _, TIMER_REPEAT);
	CreateTimer(3.0, Timer_Load, _, TIMER_REPEAT);
	for (int i = 0; i <= MaxClients; i++) OnClientPutInServer(i);
}

public void OnAllPluginsLoaded() { g_Mix = GetFeatureStatus(FeatureType_Native, "KMix_GetMode") == FeatureStatus_Available; }
public void OnLibraryRemoved(const char[] n) { if (StrEqual(n, "kaytos_mix")) g_Mix = false; }
public void OnLibraryAdded(const char[] n) { if (StrEqual(n, "kaytos_mix")) g_Mix = true; }

public void OnDb(Database db, const char[] error, any data)
{
	if (db == null) { LogError("HUD: no database (%s)", error); return; }
	g_Db = db;
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS cg_hud (steamid VARCHAR(32) NOT NULL PRIMARY KEY, enabled TINYINT NOT NULL DEFAULT 1, code VARCHAR(500) NOT NULL DEFAULT '', updated INT UNSIGNED NOT NULL DEFAULT 0, KEY updated (updated)) DEFAULT CHARSET=utf8mb4");
}

public void Q_Done(Database db, DBResultSet rs, const char[] error, any data) { if (error[0]) LogError("HUD: %s", error); }

public void OnClientPutInServer(int c)
{
	g_On[c] = g_Loaded[c] = g_Air[c] = g_FreeShown[c] = false;
	g_SavedAt[c] = 0;
	g_Pre[c] = g_Dist[c] = g_Max[c] = g_Best[c] = g_Speed[c] = 0.0;
	g_Strafes[c] = g_Sync[c] = g_Hops[c] = 0;
	g_Ground[c] = true;
	Use(c, g_Preset[0]);
}

// ---------------------------------------------------------------------------
// designs
// ---------------------------------------------------------------------------

bool Use(int c, const char[] code)
{
	char part[PARTS + 4][64], f[7][12];
	int n = ExplodeString(code, ";", part, sizeof(part), sizeof(part[]));
	if (n < 4 || !StrEqual(part[0], "1")) return false;
	g_Labels[c] = part[1][1] == '1';
	g_Moving[c] = part[2][1] == '1';
	for (int k = 0; k < PARTS; k++) g_Place[c][k] = 'o';
	for (int i = 3; i < n; i++) {
		if (ExplodeString(part[i], ",", f, sizeof(f), sizeof(f[])) != 7) continue;
		for (int k = 0; k < PARTS; k++) if (StrEqual(f[0], g_Id[k])) {
			g_Place[c][k] = f[1][0] == 'p' || f[1][0] == 'f' ? f[1][0] : 'o';
			g_Row[c][k] = Clamp(StringToInt(f[2]), 1, 3);
			g_Size[c][k] = Clamp(StringToInt(f[3]), 1, 5);
			g_Color[c][k] = StringToInt(f[4], 16) & 0xffffff;
			g_X[c][k] = Clamp(StringToInt(f[5]), 0, 1000);
			g_Y[c][k] = Clamp(StringToInt(f[6]), 0, 1000);
		}
	}
	strcopy(g_Code[c], CODE_LEN, code);
	return true;
}

int Clamp(int v, int a, int b) { return v < a ? a : v > b ? b : v; }

void Pack(int c)
{
	int n = FormatEx(g_Code[c], CODE_LEN, "1;L%d;M%d", g_Labels[c], g_Moving[c]);
	for (int k = 0; k < PARTS; k++) n += FormatEx(g_Code[c][n], CODE_LEN - n, ";%s,%c,%d,%d,%06x,%d,%d", g_Id[k], g_Place[c][k], g_Row[c][k], g_Size[c][k], g_Color[c][k], g_X[c][k], g_Y[c][k]);
}

// the site keeps SteamIDs as STEAM_0:
bool Steam(int c, char[] out, int len)
{
	if (IsFakeClient(c) || !GetClientAuthId(c, AuthId_Steam2, out, len)) return false;
	if (strncmp(out, "STEAM_1:", 8) == 0) out[6] = '0';
	return true;
}

void Store(int c)
{
	char steam[35], q[800];
	Pack(c);
	if (g_Db == null || !Steam(c, steam, sizeof(steam))) return;
	g_SavedAt[c] = GetTime();
	FormatEx(q, sizeof(q), "INSERT INTO cg_hud (steamid, enabled, code, updated) VALUES ('%s', %d, '%s', UNIX_TIMESTAMP()) ON DUPLICATE KEY UPDATE enabled = VALUES(enabled), code = VALUES(code), updated = VALUES(updated)", steam, g_On[c], g_Code[c]);
	g_Db.Query(Q_Done, q);
}

public Action Timer_Load(Handle t)
{
	if (g_Db == null) return Plugin_Continue;
	char steam[35], q[2600];
	int n = FormatEx(q, sizeof(q), "SELECT steamid, enabled, code, UNIX_TIMESTAMP() - updated FROM cg_hud WHERE steamid IN ("), some;
	bool fresh = true;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || !Steam(i, steam, sizeof(steam))) continue;
		if (!g_Loaded[i]) fresh = false;
		n += FormatEx(q[n], sizeof(q) - n, "%s'%s'", some++ ? "," : "", steam);
	}
	if (!some) return Plugin_Continue;
	StrCat(q, sizeof(q), fresh ? ") AND updated > UNIX_TIMESTAMP() - 12" : ")");
	g_Db.Query(Q_Loaded, q, fresh, DBPrio_Low);
	return Plugin_Continue;
}

public void Q_Loaded(Database db, DBResultSet rs, const char[] error, bool fresh)
{
	if (rs == null) { LogError("HUD: %s", error); return; }
	char steam[35], id[35], code[CODE_LEN];
	while (rs.FetchRow()) {
		rs.FetchString(0, id, sizeof(id));
		for (int i = 1; i <= MaxClients; i++) {
			if (!IsClientInGame(i) || !Steam(i, steam, sizeof(steam)) || !StrEqual(steam, id)) continue;
			// what he just changed in the game is newer than what was read
			if (g_SavedAt[i] && GetTime() - g_SavedAt[i] < 4) continue;
			rs.FetchString(2, code, sizeof(code));
			bool on = rs.FetchInt(1) != 0;
			if (g_On[i] == on && StrEqual(code, g_Code[i])) continue;
			if (g_On[i] && !on) Clear(i);
			if (Use(i, code)) g_On[i] = on;
		}
	}
	if (!fresh) for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) g_Loaded[i] = true;
}

// ---------------------------------------------------------------------------
// !hud
// ---------------------------------------------------------------------------

public Action Cmd_Hud(int c, int args)
{
	if (!c) return Plugin_Handled;
	if (!g_On[c]) { g_On[c] = true; Store(c); PrintToChat(c, " \x04[KAYTOS]\x01 HUD on. Design your own on \x03kaytos.xyz\x01, page HUD. It changes in your game right away."); }
	Main(c);
	return Plugin_Handled;
}

void Main(int c)
{
	Menu m = new Menu(M_Main);
	m.SetTitle("KAYTOS HUD\nDesign your own: kaytos.xyz -> HUD\n ");
	m.AddItem("off", g_On[c] ? "Turn off" : "Turn on");
	m.AddItem("look", "Ready-made looks");
	m.AddItem("color", "Speed colour");
	m.AddItem("moving", g_Moving[c] ? "Green when faster, red when slower: on" : "Green when faster, red when slower: off");
	m.AddItem("labels", g_Labels[c] ? "Words next to the numbers: on" : "Words next to the numbers: off");
	m.Display(c, 30);
}

public int M_Main(Menu m, MenuAction a, int c, int item)
{
	if (a == MenuAction_End) delete m;
	if (a != MenuAction_Select) return 0;
	switch (item) {
		case 0: { g_On[c] = !g_On[c]; if (!g_On[c]) Clear(c); }
		case 1: {
			Menu n = new Menu(M_Look);
			n.SetTitle("Ready-made looks\n ");
			for (int k = 0; k < sizeof(g_PresetName); k++) n.AddItem("", g_PresetName[k]);
			n.ExitBackButton = true;
			n.Display(c, 30);
			return 0;
		}
		case 2: {
			Menu n = new Menu(M_Color);
			n.SetTitle("Speed colour\n ");
			for (int k = 0; k < sizeof(g_QuickName); k++) n.AddItem("", g_QuickName[k]);
			n.ExitBackButton = true;
			n.Display(c, 30);
			return 0;
		}
		case 3: g_Moving[c] = !g_Moving[c];
		case 4: g_Labels[c] = !g_Labels[c];
	}
	Store(c);
	Main(c);
	return 0;
}

public int M_Look(Menu m, MenuAction a, int c, int item)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Cancel && item == MenuCancel_ExitBack) Main(c);
	else if (a == MenuAction_Select) { Clear(c); Use(c, g_Preset[item]); g_On[c] = true; Store(c); Main(c); }
	return 0;
}

public int M_Color(Menu m, MenuAction a, int c, int item)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Cancel && item == MenuCancel_ExitBack) Main(c);
	else if (a == MenuAction_Select) { g_Color[c][P_SPEED] = g_Quick[item]; g_On[c] = true; Store(c); Main(c); }
	return 0;
}

// ---------------------------------------------------------------------------
// numbers
// ---------------------------------------------------------------------------

public void OnPlayerRunCmdPost(int c, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2])
{
	if (!IsPlayerAlive(c)) { g_Air[c] = false; g_Ground[c] = true; return; }
	float o[3], v[3];
	GetClientAbsOrigin(c, o);
	GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
	bool ground = !!(GetEntityFlags(c) & FL_ONGROUND);
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), now = GetGameTime();
	g_Speed[c] = sp;
	g_Keys[c] = buttons;
	if (GetEntityMoveType(c) != MOVETYPE_WALK || GetVectorDistance(o, g_LastPos[c]) > 60.0) g_Air[c] = false;      // ladder, noclip, teleport
	if (g_Ground[c] && !ground) {
		// a gstrafe hop: up without a jump
		if (!(buttons & IN_JUMP) && o[2] - g_LastPos[c][2] > 12.0 && v[2] < 60.0) {
			g_Hops[c] = now - g_HopAt[c] < 0.7 ? g_Hops[c] + 1 : 1;
			g_HopAt[c] = now;
		} else if (v[2] > 150.0 && GetEntityMoveType(c) == MOVETYPE_WALK) {
			g_Air[c] = g_Jumped[c] = true;
			g_From[c] = g_LastPos[c];
			g_AirPre[c] = g_Before[c];
			g_Pre[c] = g_Before[c];
			g_AirMax[c] = sp;
			g_AirStrafes[c] = g_AirSide[c] = g_AirTicks[c] = g_AirGain[c] = 0;
		}
	}
	if (g_Air[c] && !ground) {
		int side = (buttons & IN_MOVELEFT ? 1 : 0) - (buttons & IN_MOVERIGHT ? 1 : 0);
		if (side && side != g_AirSide[c]) { g_AirSide[c] = side; g_AirStrafes[c]++; }
		if (side) { g_AirTicks[c]++; if (sp > g_Before[c] + 0.005) g_AirGain[c]++; }
		if (sp > g_AirMax[c]) g_AirMax[c] = sp;
	}
	if (ground && !g_Ground[c]) {
		if (g_Air[c]) {
			g_Strafes[c] = g_AirStrafes[c];
			g_Sync[c] = g_AirTicks[c] ? RoundToNearest(100.0 * g_AirGain[c] / g_AirTicks[c]) : 0;
			g_Max[c] = g_AirMax[c];
			// distance: where the feet cross the take-off height, plus the 32 wide body. Only on the same height.
			if (FloatAbs(o[2] - g_From[c][2]) < 1.0) {
				float z = g_LastPos[c][2] - g_From[c][2], vz = g_LastVel[c][2], disc = vz * vz + 1600.0 * (z > 0.0 ? z : 0.0), dt = (vz + SquareRoot(disc)) / 800.0;
				if (dt < 0.0 || dt > 0.03) dt = 0.0;
				float dx = g_LastPos[c][0] + g_LastVel[c][0] * dt - g_From[c][0], dy = g_LastPos[c][1] + g_LastVel[c][1] * dt - g_From[c][1];
				g_Dist[c] = SquareRoot(dx * dx + dy * dy) + 32.0;
				if (g_Dist[c] > g_Best[c] && now - g_LandAt[c] > 1.0) g_Best[c] = g_Dist[c];       // not from a bunny hop
			}
		}
		g_Air[c] = false;
		g_LandAt[c] = now;
	}
	g_Ground[c] = ground;
	g_LastPos[c] = o;
	g_LastVel[c] = v;
	g_Before[c] = sp;
}

// ---------------------------------------------------------------------------
// drawing
// ---------------------------------------------------------------------------

bool MixRunning() { return g_Mix && KMix_GetMode() == KMODE_MIX && KMix_GetStatus() == KSTATUS_STARTED; }

// whose numbers: his own, or the player he watches
int Subject(int c)
{
	if (IsPlayerAlive(c)) return c;
	int mode = GetEntProp(c, Prop_Send, "m_iObserverMode");
	if (mode != 4 && mode != 5) return 0;
	int t = GetEntPropEnt(c, Prop_Send, "m_hObserverTarget");
	return t > 0 && t <= MaxClients && IsClientInGame(t) && IsPlayerAlive(t) ? t : 0;
}

void Text(int c, int s, int k, bool html, char[] out, int len)
{
	char lab[24];
	if (g_Labels[c] && g_Label[k][0]) FormatEx(lab, sizeof(lab), "%s ", g_Label[k]);
	switch (k) {
		case P_SPEED: FormatEx(out, len, "%d", RoundToNearest(g_Speed[s]));
		case P_PRE: FormatEx(out, len, "%s%d", lab, RoundToNearest(g_Pre[s]));
		case P_DIST: FormatEx(out, len, "%s%.1f", lab, g_Dist[s]);
		case P_STRAFES: FormatEx(out, len, "%s%d", lab, g_Strafes[s]);
		case P_SYNC: FormatEx(out, len, "%s%d%%", lab, g_Sync[s]);
		case P_MAX: FormatEx(out, len, "%s%d", lab, RoundToNearest(g_Max[s]));
		case P_BEST: FormatEx(out, len, "%s%.1f", lab, g_Best[s]);
		case P_GS: { if (GetGameTime() - g_HopAt[s] < 1.5 && g_Hops[s] > 0) FormatEx(out, len, "%sx%d", lab, g_Hops[s]); else strcopy(out, len, html ? "" : " "); }
		case P_KEYS: {
			int b = g_Keys[s];
			if (html) FormatEx(out, len, "%s %s %s %s  %s %s", b & IN_MOVELEFT ? "A" : "_", b & IN_FORWARD ? "W" : "_", b & IN_BACK ? "S" : "_", b & IN_MOVERIGHT ? "D" : "_", b & IN_DUCK ? "C" : "_", b & IN_JUMP ? "J" : "_");
			else FormatEx(out, len, "  %s   %s\n%s %s %s  %s", b & IN_FORWARD ? "W" : "_", b & IN_JUMP ? "J" : "_", b & IN_MOVELEFT ? "A" : "_", b & IN_BACK ? "S" : "_", b & IN_MOVERIGHT ? "D" : "_", b & IN_DUCK ? "C" : "_");
		}
	}
}

int ColorOf(int c, int k, int s)
{
	if (k == P_SPEED && g_Moving[c]) { if (g_Trend[s] > 0) return 0x7cf5b0; if (g_Trend[s] < 0) return 0xff6a6a; }
	return g_Color[c][k];
}

void Free(int c, int channel, int x, int y, int rgb, const char[] text)
{
	SetHudTextParams(x == 500 ? -1.0 : x / 1000.0, y / 1000.0, 0.35, rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255, 255, 0, 0.0, 0.0, 0.0);
	ShowHudText(c, channel, "%s", text);
}

void Clear(int c)
{
	if (!IsClientInGame(c) || IsFakeClient(c)) return;
	for (int k = 0; k < 6; k++) Free(c, k, 500, 500, 0, " ");
	ShowPanel(c, " ");
}

public Action Timer_Draw(Handle t)
{
	static int beat;
	beat++;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i)) {
		// faster or slower than a moment ago
		float d = g_Speed[i] - g_TrendSpeed[i];
		g_Trend[i] = d > 1.5 ? 1 : d < -1.5 ? -1 : 0;
		g_TrendSpeed[i] = g_Speed[i];
	}
	bool mix = MixRunning();
	static char row[3][400], panel[1100], text[96], plain[200];
	for (int c = 1; c <= MaxClients; c++) {
		if (!g_On[c] || !IsClientInGame(c) || IsFakeClient(c)) continue;
		int s = Subject(c), channel = 1;
		if (!s || GetClientMenu(c) != MenuSource_None && s != c) continue;
		row[0][0] = row[1][0] = row[2][0] = plain[0] = 0;
		for (int k = 0; k < PARTS; k++) {
			if (g_Place[c][k] == 'o') continue;
			bool free = g_Place[c][k] == 'f';
			Text(c, s, k, !free && !mix, text, sizeof(text));
			if (!text[0]) continue;
			int rgb = ColorOf(c, k, s);
			if (free) { if (channel < 6) Free(c, channel++, g_X[c][k], g_Y[c][k], rgb, text); }
			else if (mix) { if (k != P_KEYS) Format(plain, sizeof(plain), "%s%s%s", plain, plain[0] ? "   " : "", text); }
			else {
				int r = g_Row[c][k] - 1;
				Format(row[r], sizeof(row[]), "%s%s<font class='%s' color='#%06x'>%s</font>", row[r], row[r][0] ? "  " : "", g_SizeName[g_Size[c][k]], rgb, text);
			}
		}
		if (plain[0]) Free(c, 0, 500, 720, g_Color[c][P_SPEED], plain);
		if (mix) continue;
		panel[0] = 0;
		for (int r = 0; r < 3; r++) if (row[r][0]) Format(panel, sizeof(panel), "%s%s%s", panel, panel[0] ? "<br>" : "", row[r]);
		if (panel[0]) ShowPanel(c, panel);
	}
	return Plugin_Continue;
}

// The text panel takes more than PrintHintText lets through when it comes as this message (as in bhoptimer and GOKZ).
void ShowPanel(int c, const char[] text)
{
	static char b[1400];
	int n = FormatEx(b, sizeof(b), "</font>%s", text);
	while (n < sizeof(b) - 1) b[n++] = ' ';
	b[n] = 0;
	int to[1];
	to[0] = c;
	Protobuf pb = view_as<Protobuf>(StartMessage("TextMsg", to, 1, USERMSG_RELIABLE | USERMSG_BLOCKHOOKS));
	if (pb == null) return;
	pb.SetInt("msg_dst", 4);
	pb.AddString("params", "#SFUI_ContractKillStart");
	pb.AddString("params", b);
	pb.AddString("params", NULL_STRING);
	pb.AddString("params", NULL_STRING);
	pb.AddString("params", NULL_STRING);
	EndMessage();
}

public Action Cmd_Info(int args)
{
	char q[96];
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) {
		char t[96], all[400];
		all[0] = 0;
		for (int k = 0; k < PARTS; k++) { Text(i, i, k, true, t, sizeof(t)); Format(all, sizeof(all), "%s [%s %s]", all, g_Id[k], t); }
		LogToFileEx("addons/sourcemod/logs/kt_hud.log", "%N on %d loaded %d%s", i, g_On[i], g_Loaded[i], all);
		LogToFileEx("addons/sourcemod/logs/kt_hud.log", "   %s", g_Code[i]);
	}
	// every ready-made look must survive being read and written again
	for (int k = 0; k < sizeof(g_Preset); k++) {
		char keep[CODE_LEN];
		strcopy(keep, sizeof(keep), g_Code[0]);
		bool ok = Use(0, g_Preset[k]);
		Pack(0);
		FormatEx(q, sizeof(q), "look %d read %d same %d length %d", k, ok, StrEqual(g_Code[0], g_Preset[k]), strlen(g_Preset[k]));
		LogToFileEx("addons/sourcemod/logs/kt_hud.log", "%s", q);
	}
	return Plugin_Handled;
}
