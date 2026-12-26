// KAYTOS HUD (CS:GO) - speed, pre, keys and jump stats, drawn the way each player designed it.
//
// Design it on kaytos.xyz (page HUD): it is saved with your Steam account in cg_hud, and this plugin
// picks up a change within three seconds, so you see it in your game while you move things around.
// In the game: !hud (on/off, ready-made looks, colours).
//
// Two ways to draw, because CS:GO has two:
//   panel - the game's own text panel in the lower middle: five sizes, any colour, up to three rows
//   free  - plain text anywhere on the screen: any colour, one size. The game has six slots for it, but a slot
//           takes several lines: parts at exactly the same x and y are one stack (one slot, one colour, one line
//           each). Their order in it is (row - 1) * 5 + size - 1, which free parts do not need for anything else.
// During a mix the panel belongs to the match clock, so the panel part becomes free text then.
// A spectator sees the numbers of the player he watches, in his own design.
//
// The design as text: "2;L1;M1;K0;D0;S1;sp,p,1,5,ffffff,500,700,;..." - version, then
//   L words next to the numbers, M speed colour (0 own, 1 green/red when it grows/falls, 2 by how fast),
//   K keys (0 letters, 1 arrows, 2 only what is pressed), D jump numbers go away after 4 seconds, S also when watching others
// then per part: id, place (o off, p panel, f free), row 1-3, size 1-5, colour, x and y (0-1000), own word.
// Version 1 had no K D S and no own word. Version 3 (this one writes it) has after S: R colours that react (pre, gain,
// sync, height of life), H five switches for the game's own parts (radar, health and ammo, weapon list, crosshair,
// knife in the hand; 1 = hidden), and leaves out parts that are off. The same rules are in api/src/hud.js.
// Each player has up to three designs: his normal one, one as CT and one for watching others (columns ct and
// watch; empty = the normal one), and up to five saved looks (column looks: name, tab, design, new line).

#include <sourcemod>
#include <sdktools>
#include <cstrike>
#undef REQUIRE_PLUGIN
#include <kaytos_mix>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS HUD (CS:GO)",
	author = "KAYTOS",
	description = "Speed, pre, keys and jump stats in your own design",
	version = "2.0.0",
	url = "https://kaytos.xyz"
};

enum { P_SPEED = 0, P_PRE, P_KEYS, P_DIST, P_STRAFES, P_SYNC, P_MAX, P_GS, P_BEST, P_HEIGHT, P_GAIN, P_BHOP, P_BAR, P_TOP, P_CLOCK, P_PING,
	P_LIFE, P_SCORE, P_ROUND, P_HIDE, P_WATCHERS, P_LADDER, P_ALIVE, P_STABS, P_STRAFEBAR, P_LEFT, P_KD, P_MAP, P_UP, PARTS };
char g_Id[PARTS][] = { "sp", "pr", "ky", "di", "st", "sy", "mx", "gs", "bj", "hg", "gn", "bh", "br", "tp", "cl", "pg", "hp", "sc", "rt", "hi", "wa", "ld", "al", "sb", "sf", "pa", "kd", "mp", "vs" };
char g_Label[PARTS][] = { "", "Pre", "", "Jump", "Strafes", "Sync", "Max", "GS", "Best", "Height", "Gain", "Bhop", "", "Top", "", "Ping", "HP", "", "", "Hide", "Seen by", "Ladder", "Alive", "Stabs", "", "", "KD", "", "Up" };
char g_SizeName[6][] = { "", "fontSize-sm", "fontSize-m", "fontSize-l", "fontSize-xl", "fontSize-xxl" };

#define CODE_LEN 2000
#define V (MAXPLAYERS + 1)              // designs: player + V * (0 normal, 1 as CT, 2 watching)
#define LOOKS 5
// where the parts of version 3 are when they are switched on for the first time
char g_NewParts[] = "2;L1;M1;K0;D0;S1;hp,o,3,2,7cf5b0,30,900,;sc,o,1,2,ffffff,500,110,;rt,o,1,3,ffffff,500,70,;hi,o,1,3,ffc94d,500,150,;wa,o,3,1,ffffff,800,300,;ld,o,3,2,5ac8ff,560,640,;al,o,3,2,ffffff,900,140,;sb,o,3,2,ff8a3d,900,180,;sf,o,1,2,ffffff,500,560,;pa,o,3,2,ffffff,500,30,;kd,o,3,2,ffffff,900,220,;mp,o,3,1,ffffff,30,30,;vs,o,3,2,b48cff,560,680,";
char g_Preset[8][] = {
	"2;L1;M1;K0;D0;S1;sp,p,1,5,ffffff,500,700,;pr,p,2,3,ffc94d,500,750,;ky,o,3,2,ffffff,500,800,;di,o,2,3,d6ff3d,30,480,;st,o,2,2,ffffff,30,525,;sy,o,2,2,ffffff,30,570,;mx,o,2,2,ffffff,30,615,;gs,o,2,3,5ac8ff,500,640,;bj,o,2,2,ffffff,30,660,;hg,o,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,",
	"2;L1;M1;K0;D0;S1;sp,p,1,5,ffffff,500,700,;pr,p,2,3,ffc94d,500,750,;ky,p,3,3,ffffff,500,800,;di,f,1,1,d6ff3d,20,440,;st,f,1,1,ffffff,20,490,;sy,f,1,2,ffffff,20,490,;mx,f,1,3,ffffff,20,490,;gs,p,2,3,5ac8ff,500,640,;bj,f,1,5,ffffff,20,490,;hg,f,1,4,ffffff,20,490,;gn,p,2,3,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,",
	"2;L1;M1;K0;D0;S1;sp,f,1,5,ffffff,500,600,;pr,f,2,3,ffc94d,500,645,;ky,o,3,3,ffffff,500,800,;di,f,2,3,d6ff3d,500,690,;st,o,2,2,ffffff,20,485,;sy,o,2,2,ffffff,20,530,;mx,o,2,2,ffffff,20,575,;gs,o,2,3,5ac8ff,500,640,;bj,o,2,2,ffc94d,20,620,;hg,o,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,",
	"2;L0;M0;K0;D0;S1;sp,p,2,4,ffffff,500,700,;pr,o,2,3,ffc94d,500,750,;ky,p,1,4,d6ff3d,500,800,;di,o,2,3,d6ff3d,20,440,;st,o,2,2,ffffff,20,485,;sy,o,2,2,ffffff,20,530,;mx,o,2,2,ffffff,20,575,;gs,o,2,3,5ac8ff,500,640,;bj,o,2,2,ffc94d,20,620,;hg,o,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,",
	"2;L1;M1;K0;D1;S1;sp,p,1,4,ffffff,500,700,;pr,p,1,3,ffc94d,500,750,;ky,o,3,2,ffffff,500,800,;di,p,2,5,d6ff3d,500,480,;st,p,3,2,ffffff,30,525,;sy,p,3,2,ffffff,30,570,;mx,p,3,2,ffffff,30,615,;gs,o,2,3,5ac8ff,500,640,;bj,f,2,2,ffc94d,20,480,;hg,p,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,",
	"2;L1;M2;K0;D0;S1;sp,p,1,5,ffffff,500,700,;pr,p,3,2,ffc94d,500,750,;ky,o,3,2,ffffff,500,800,;di,o,2,3,d6ff3d,30,480,;st,o,2,2,ffffff,30,525,;sy,o,2,2,ffffff,30,570,;mx,o,2,2,ffffff,30,615,;gs,o,2,3,5ac8ff,500,640,;bj,o,2,2,ffffff,30,660,;hg,o,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,p,2,3,ffffff,500,810,;tp,p,3,2,b48cff,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,",
	"3;L1;M1;K0;D0;S1;R1;H00000;sp,p,1,5,ffffff,500,700,;pr,p,2,3,ffc94d,500,750,;gs,p,2,3,5ac8ff,500,640,;rt,f,1,1,ffffff,500,70,;hi,f,1,2,ffffff,500,70,;sc,f,1,3,ffffff,500,70,;hp,f,1,1,ffffff,30,830,;al,f,1,2,ffffff,30,830,;sb,f,1,3,ffffff,30,830,;pa,f,1,1,ffffff,860,60,;kd,f,1,2,ffffff,860,60,;wa,f,1,1,d6ff3d,760,300,",
	"3;L1;M1;K2;D0;S1;R1;H11010;sp,f,1,1,ffffff,500,560,;sf,f,1,1,ffffff,500,520,;pr,p,1,4,ffc94d,500,750,;gn,p,1,4,7cf5b0,560,750,;ky,p,3,3,ffffff,500,800,;di,p,2,3,d6ff3d,500,480,;st,p,2,3,ffffff,30,525,;sy,p,2,3,ffffff,30,570,;ld,f,1,1,5ac8ff,30,480,;hg,f,1,2,ffffff,30,480,;vs,f,1,3,ffffff,30,480,;tp,f,1,4,ffffff,30,480,;bj,f,1,5,ffffff,30,480,"
};
char g_PresetName[8][] = { "Clean", "Everything", "Floating", "Keys", "Jumper", "Speedo", "Match", "Trainer" };
int g_Quick[8] = { 0xffffff, 0xd6ff3d, 0x2ae4f8, 0xffc94d, 0xff6a88, 0x7cf5b0, 0xb48cff, 0xff8a3d };
char g_QuickName[8][] = { "White", "Lime", "Cyan", "Gold", "Pink", "Mint", "Violet", "Orange" };

// ---- each player's design
char g_Word[V * 3][PARTS][12];
int g_Moving[V * 3], g_KeyStyle[V * 3], g_Hide[V * 3];
bool g_Fade[V * 3], g_Watch[V * 3], g_React[V * 3], g_Labels[V * 3], g_Has[V * 3];
bool g_On[MAXPLAYERS + 1], g_Loaded[MAXPLAYERS + 1];
char g_Code[V * 3][CODE_LEN], g_Place[V * 3][PARTS];
int g_Row[V * 3][PARTS], g_Size[V * 3][PARTS], g_Color[V * 3][PARTS], g_X[V * 3][PARTS], g_Y[V * 3][PARTS];
char g_Look[MAXPLAYERS + 1][LOOKS][CODE_LEN], g_LookName[MAXPLAYERS + 1][LOOKS][20];
int g_Hidden[MAXPLAYERS + 1];              // what of the game's own is hidden right now
int g_SavedAt[MAXPLAYERS + 1];
bool g_FreeShown[MAXPLAYERS + 1];

// ---- what he does
int g_Mark[MAXPLAYERS + 1] = { -1, ... };      // place on the strafe bar, 0 - 10
float g_LadderTop[MAXPLAYERS + 1], g_LadderAt[MAXPLAYERS + 1], g_SpawnAt[MAXPLAYERS + 1], g_Up[MAXPLAYERS + 1], g_Turn[MAXPLAYERS + 1];
int g_RoundStabs[MAXPLAYERS + 1], g_TurnN[MAXPLAYERS + 1];
char g_MapName[64];
float g_Speed[MAXPLAYERS + 1], g_Before[MAXPLAYERS + 1], g_Pre[MAXPLAYERS + 1], g_Dist[MAXPLAYERS + 1], g_Max[MAXPLAYERS + 1], g_Best[MAXPLAYERS + 1];
int g_Strafes[MAXPLAYERS + 1], g_Sync[MAXPLAYERS + 1], g_Keys[MAXPLAYERS + 1], g_Hops[MAXPLAYERS + 1], g_Trend[MAXPLAYERS + 1];
float g_Height[MAXPLAYERS + 1], g_AirTop[MAXPLAYERS + 1], g_Top[MAXPLAYERS + 1];
int g_Bhops[MAXPLAYERS + 1], g_GroundTicks[MAXPLAYERS + 1], g_Gained[MAXPLAYERS + 1];
float g_HopAt[MAXPLAYERS + 1], g_TrendSpeed[MAXPLAYERS + 1], g_LandAt[MAXPLAYERS + 1];
float g_JumpAt[MAXPLAYERS + 1];
bool g_Air[MAXPLAYERS + 1], g_Jumped[MAXPLAYERS + 1], g_Ground[MAXPLAYERS + 1];
float g_From[MAXPLAYERS + 1][3], g_LastPos[MAXPLAYERS + 1][3], g_LastVel[MAXPLAYERS + 1][3], g_AirMax[MAXPLAYERS + 1], g_AirPre[MAXPLAYERS + 1];
int g_AirStrafes[MAXPLAYERS + 1], g_AirSide[MAXPLAYERS + 1], g_AirTicks[MAXPLAYERS + 1], g_AirGain[MAXPLAYERS + 1];

Database g_Db;
bool g_Mix;

public APLRes AskPluginLoad2(Handle self, bool late, char[] err, int len)
{
	MarkNativeAsOptional("KMix_GetMode");
	MarkNativeAsOptional("KMix_GetStatus");
	MarkNativeAsOptional("KMix_GetRoundLength");
	MarkNativeAsOptional("KMix_GetRoundTime");
	MarkNativeAsOptional("KMix_InHideTime");
	return APLRes_Success;
}

public void OnPluginStart()
{
	RegConsoleCmd("sm_hud", Cmd_Hud, "Your HUD: speed, pre, keys and jump stats");
	RegServerCmd("kt_hudinfo", Cmd_Info, "Who has a HUD, and a self test");
	if (SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
	HookEvent("player_spawn", E_Spawn);
	HookEvent("player_hurt", E_Hurt);
	HookEvent("round_start", E_Round, EventHookMode_PostNoCopy);
	MapName();
	CreateTimer(0.1, Timer_Draw, _, TIMER_REPEAT);
	CreateTimer(3.0, Timer_Load, _, TIMER_REPEAT);
	for (int i = 0; i <= MaxClients; i++) OnClientPutInServer(i);
}

public void OnAllPluginsLoaded() { g_Mix = GetFeatureStatus(FeatureType_Native, "KMix_GetMode") == FeatureStatus_Available; }
public void OnLibraryRemoved(const char[] n) { if (StrEqual(n, "kaytos_mix")) g_Mix = false; }
public void OnLibraryAdded(const char[] n) { if (StrEqual(n, "kaytos_mix")) g_Mix = true; }

public void OnMapStart() { MapName(); }
public void OnPluginEnd() { for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) HideGame(i, 0); }

void MapName()
{
	GetCurrentMap(g_MapName, sizeof(g_MapName));
	int slash = FindCharInString(g_MapName, '/', true);
	if (slash != -1) strcopy(g_MapName, sizeof(g_MapName), g_MapName[slash + 1]);
}

public void E_Spawn(Event e, const char[] n, bool d) { int c = GetClientOfUserId(e.GetInt("userid")); if (c) { g_SpawnAt[c] = GetGameTime(); g_Hidden[c] = 0; } }
public void E_Hurt(Event e, const char[] n, bool d) { int a = GetClientOfUserId(e.GetInt("attacker")), v = GetClientOfUserId(e.GetInt("userid")); if (a && a != v) g_RoundStabs[a]++; }
public void E_Round(Event e, const char[] n, bool d) { for (int i = 1; i <= MaxClients; i++) g_RoundStabs[i] = 0; }

public void OnDb(Database db, const char[] error, any data)
{
	if (db == null) { LogError("HUD: no database (%s)", error); return; }
	g_Db = db;
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS cg_hud (steamid VARCHAR(32) NOT NULL PRIMARY KEY, enabled TINYINT NOT NULL DEFAULT 1, code VARCHAR(2000) NOT NULL DEFAULT '', ct VARCHAR(2000) NOT NULL DEFAULT '', watch VARCHAR(2000) NOT NULL DEFAULT '', looks TEXT, updated INT UNSIGNED NOT NULL DEFAULT 0, KEY updated (updated)) DEFAULT CHARSET=utf8mb4");
	// tables from before version 3; the server says so if a column is there already
	g_Db.Query(Q_Quiet, "ALTER TABLE cg_hud MODIFY code VARCHAR(2000) NOT NULL DEFAULT ''");
	g_Db.Query(Q_Quiet, "ALTER TABLE cg_hud ADD ct VARCHAR(2000) NOT NULL DEFAULT ''");
	g_Db.Query(Q_Quiet, "ALTER TABLE cg_hud ADD watch VARCHAR(2000) NOT NULL DEFAULT ''");
	g_Db.Query(Q_Quiet, "ALTER TABLE cg_hud ADD looks TEXT");
}

public void Q_Done(Database db, DBResultSet rs, const char[] error, any data) { if (error[0]) LogError("HUD: %s", error); }

public void Q_Quiet(Database db, DBResultSet rs, const char[] error, any data) { }

public void OnClientPutInServer(int c)
{
	g_On[c] = g_Loaded[c] = g_Air[c] = g_FreeShown[c] = false;
	g_SavedAt[c] = 0;
	g_Pre[c] = g_Dist[c] = g_Max[c] = g_Best[c] = g_Speed[c] = 0.0;
	g_Strafes[c] = g_Sync[c] = g_Hops[c] = g_Bhops[c] = g_GroundTicks[c] = g_Gained[c] = 0;
	g_Height[c] = g_Top[c] = g_LadderTop[c] = g_LadderAt[c] = g_Up[c] = g_Turn[c] = 0.0;
	g_SpawnAt[c] = GetGameTime();
	g_RoundStabs[c] = g_Hidden[c] = 0;
	g_Has[c] = true;
	g_Has[c + V] = g_Has[c + V * 2] = false;
	g_Code[c + V][0] = g_Code[c + V * 2][0] = 0;
	for (int k = 0; k < LOOKS; k++) g_Look[c][k][0] = g_LookName[c][k][0] = 0;
	g_Ground[c] = true;
	Use(c, g_Preset[0]);
}

// ---------------------------------------------------------------------------
// designs
// ---------------------------------------------------------------------------

// which design counts now: watching somebody, as CT, or the normal one
int Design(int c, int s)
{
	if (s != c && g_Has[c + V * 2]) return c + V * 2;
	if (GetClientTeam(s ? s : c) == CS_TEAM_CT && g_Has[c + V] && s == c) return c + V;
	return c;
}

bool Use(int c, const char[] code)
{
	static char part[PARTS + 10][64];
	int n = ExplodeString(code, ";", part, sizeof(part), sizeof(part[])), ver = StringToInt(part[0]), first = ver == 3 ? 8 : ver == 2 ? 6 : 3;
	if (n <= first || ver < 1 || ver > 3) return false;
	// parts the design does not name: where they usually are, switched off
	if (!StrEqual(code, g_Preset[0]) && !StrEqual(code, g_NewParts)) { Use(c, g_NewParts); Use(c, g_Preset[0]); ExplodeString(code, ";", part, sizeof(part), sizeof(part[])); }
	g_Labels[c] = part[1][1] == '1';
	g_Moving[c] = Clamp(part[2][1] - '0', 0, 2);
	g_KeyStyle[c] = 0; g_Fade[c] = false; g_Watch[c] = true; g_React[c] = false; g_Hide[c] = 0;
	if (ver >= 2) { g_KeyStyle[c] = Clamp(part[3][1] - '0', 0, 2); g_Fade[c] = part[4][1] == '1'; g_Watch[c] = part[5][1] == '1'; }
	if (ver == 3) { g_React[c] = part[6][1] == '1'; for (int k = 0; k < 5; k++) if (part[7][k + 1] == '1') g_Hide[c] |= 1 << k; }
	for (int k = 0; k < PARTS; k++) g_Place[c][k] = 'o';
	char f[8][16];
	for (int i = first; i < n; i++) {
		for (int k = 0; k < 8; k++) f[k][0] = 0;
		if (ExplodeString(part[i], ",", f, sizeof(f), sizeof(f[])) < 7) continue;
		for (int k = 0; k < PARTS; k++) if (StrEqual(f[0], g_Id[k])) {
			g_Place[c][k] = f[1][0] == 'p' || f[1][0] == 'f' ? f[1][0] : 'o';
			g_Row[c][k] = Clamp(StringToInt(f[2]), 1, 3);
			g_Size[c][k] = Clamp(StringToInt(f[3]), 1, 5);
			g_Color[c][k] = StringToInt(f[4], 16) & 0xffffff;
			g_X[c][k] = Clamp(StringToInt(f[5]), 0, 1000);
			g_Y[c][k] = Clamp(StringToInt(f[6]), 0, 1000);
			int w;
			for (int q = 0; f[7][q] && w < 10; q++) if (IsCharAlpha(f[7][q]) || IsCharNumeric(f[7][q]) || f[7][q] == ' ' || f[7][q] == '.' || f[7][q] == ':' || f[7][q] == '-' || f[7][q] == '+') g_Word[c][k][w++] = f[7][q];
			g_Word[c][k][w] = 0;
		}
	}
	strcopy(g_Code[c], CODE_LEN, code);
	return true;
}

int Clamp(int v, int a, int b) { return v < a ? a : v > b ? b : v; }

void Pack(int c)
{
	int n = FormatEx(g_Code[c], CODE_LEN, "3;L%d;M%d;K%d;D%d;S%d;R%d;H%d%d%d%d%d", g_Labels[c], g_Moving[c], g_KeyStyle[c], g_Fade[c], g_Watch[c], g_React[c], g_Hide[c] & 1, g_Hide[c] >> 1 & 1, g_Hide[c] >> 2 & 1, g_Hide[c] >> 3 & 1, g_Hide[c] >> 4 & 1), some;
	for (int k = 0; k < PARTS; k++) if (g_Place[c][k] != 'o') { some++; n += FormatEx(g_Code[c][n], CODE_LEN - n, ";%s,%c,%d,%d,%06x,%d,%d,%s", g_Id[k], g_Place[c][k], g_Row[c][k], g_Size[c][k], g_Color[c][k], g_X[c][k], g_Y[c][k], g_Word[c][k]); }
	if (!some) FormatEx(g_Code[c][n], CODE_LEN - n, ";sp,o,1,5,ffffff,500,700,");
}

// the site keeps SteamIDs as STEAM_0:
bool Steam(int c, char[] out, int len)
{
	if (IsFakeClient(c) || !GetClientAuthId(c, AuthId_Steam2, out, len)) return false;
	if (strncmp(out, "STEAM_1:", 8) == 0) out[6] = '0';
	return true;
}

// d: the design he changed
void Store(int c, int d)
{
	char steam[35];
	static char q[4600];
	Pack(d);
	if (g_Db == null || !Steam(c, steam, sizeof(steam))) return;
	g_SavedAt[c] = GetTime();
	char col[8];
	strcopy(col, sizeof(col), d >= V * 2 ? "watch" : d >= V ? "ct" : "code");
	FormatEx(q, sizeof(q), "INSERT INTO cg_hud (steamid, enabled, %s, updated) VALUES ('%s', %d, '%s', UNIX_TIMESTAMP()) ON DUPLICATE KEY UPDATE enabled = VALUES(enabled), %s = VALUES(%s), updated = VALUES(updated)", col, steam, g_On[c], g_Code[d], col, col);
	g_Db.Query(Q_Done, q);
}

public Action Timer_Load(Handle t)
{
	if (g_Db == null) return Plugin_Continue;
	char steam[35], q[2600];
	int n = FormatEx(q, sizeof(q), "SELECT steamid, enabled, code, ct, watch, looks FROM cg_hud WHERE steamid IN ("), some;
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
	char steam[35], id[35];
	static char code[CODE_LEN], looks[LOOKS * (CODE_LEN + 24)];
	while (rs.FetchRow()) {
		rs.FetchString(0, id, sizeof(id));
		for (int i = 1; i <= MaxClients; i++) {
			if (!IsClientInGame(i) || !Steam(i, steam, sizeof(steam)) || !StrEqual(steam, id)) continue;
			// what he just changed in the game is newer than what was read
			if (g_SavedAt[i] && GetTime() - g_SavedAt[i] < 4) continue;
			bool on = rs.FetchInt(1) != 0;
			if (g_On[i] && !on) Clear(i);
			for (int v = 0; v < 3; v++) {
				if (rs.IsFieldNull(2 + v)) code[0] = 0; else rs.FetchString(2 + v, code, sizeof(code));
				int d = i + V * v;
				if (v) g_Has[d] = code[0] != 0;
				if (code[0] && !StrEqual(code, g_Code[d]) && !Use(d, code) && v) g_Has[d] = false;
			}
			g_On[i] = on;
			if (rs.IsFieldNull(5)) looks[0] = 0; else rs.FetchString(5, looks, sizeof(looks));
			ReadLooks(i, looks);
		}
	}
	if (!fresh) for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) g_Loaded[i] = true;
}

void ReadLooks(int c, const char[] all)
{
	int n, at;
	for (int k = 0; k < LOOKS; k++) g_Look[c][k][0] = g_LookName[c][k][0] = 0;
	while (all[at] && n < LOOKS) {
		int tab = FindCharInString(all[at], '\t'), end = FindCharInString(all[at], '\n');
		if (tab < 1 || end < tab) break;
		strcopy(g_LookName[c][n], tab + 1 < 20 ? tab + 1 : 20, all[at]);
		strcopy(g_Look[c][n], end - tab < CODE_LEN ? end - tab : CODE_LEN, all[at + tab + 1]);
		at += end + 1;
		n++;
	}
}

// ---------------------------------------------------------------------------
// !hud
// ---------------------------------------------------------------------------

public Action Cmd_Hud(int c, int args)
{
	if (!c) return Plugin_Handled;
	char a[24];
	GetCmdArgString(a, sizeof(a));
	StripQuotes(a);
	TrimString(a);
	if (StrEqual(a, "off", false)) { g_On[c] = false; Clear(c); Store(c, Mine(c)); return Plugin_Handled; }
	if (a[0] && !StrEqual(a, "on", false)) {
		// !hud <name or number of a look>
		int want = StringToInt(a) - 1;
		for (int k = 0; k < LOOKS; k++) if (g_Look[c][k][0] && (k == want || StrEqual(a, g_LookName[c][k], false))) { Wear(c, g_Look[c][k]); PrintToChat(c, " \x04[KAYTOS]\x01 HUD: \x03%s", g_LookName[c][k]); return Plugin_Handled; }
		for (int k = 0; k < sizeof(g_PresetName); k++) if (StrEqual(a, g_PresetName[k], false)) { Wear(c, g_Preset[k]); PrintToChat(c, " \x04[KAYTOS]\x01 HUD: \x03%s", g_PresetName[k]); return Plugin_Handled; }
		PrintToChat(c, " \x04[KAYTOS]\x01 No look called \x03%s\x01. Write \x03!hud\x01 for the list.", a);
	}
	if (!g_On[c]) { g_On[c] = true; Store(c, Mine(c)); PrintToChat(c, " \x04[KAYTOS]\x01 HUD on. Design your own on \x03kaytos.xyz\x01, page HUD. It changes in your game right away."); }
	Main(c);
	return Plugin_Handled;
}

int Mine(int c) { int s = Subject(c); return Design(c, s ? s : c); }

void Wear(int c, const char[] code)
{
	int d = Mine(c);
	Clear(c);
	Use(d, code);
	g_On[c] = true;
	Store(c, d);
}

void Main(int c)
{
	int d = Mine(c);
	Menu m = new Menu(M_Main);
	m.SetTitle("KAYTOS HUD%s\nDesign your own: kaytos.xyz -> HUD\n ", d >= V * 2 ? " (watching)" : d >= V ? " (as CT)" : "");
	m.AddItem("off", g_On[c] ? "Turn off" : "Turn on");
	m.AddItem("look", "Looks");
	m.AddItem("color", "Speed colour");
	m.AddItem("moving", g_Moving[d] == 1 ? "Speed: green faster, red slower" : g_Moving[d] == 2 ? "Speed: colour by how fast" : "Speed: your colour");
	m.AddItem("labels", g_Labels[d] ? "Words next to the numbers: on" : "Words next to the numbers: off");
	m.AddItem("react", g_React[d] ? "Colours that react: on" : "Colours that react: off");
	m.AddItem("hide", "Hide parts of the game");
	m.Display(c, 30);
}

public int M_Main(Menu m, MenuAction a, int c, int item)
{
	if (a == MenuAction_End) delete m;
	if (a != MenuAction_Select) return 0;
	int d = Mine(c);
	switch (item) {
		case 0: { g_On[c] = !g_On[c]; if (!g_On[c]) Clear(c); }
		case 1: {
			Menu n = new Menu(M_Look);
			n.SetTitle("Looks\n ");
			char id[8];
			for (int k = 0; k < LOOKS; k++) if (g_Look[c][k][0]) { FormatEx(id, sizeof(id), "m%d", k); n.AddItem(id, g_LookName[c][k]); }
			for (int k = 0; k < sizeof(g_PresetName); k++) { FormatEx(id, sizeof(id), "p%d", k); n.AddItem(id, g_PresetName[k]); }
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
		case 3: g_Moving[d] = (g_Moving[d] + 1) % 3;
		case 4: g_Labels[d] = !g_Labels[d];
		case 5: g_React[d] = !g_React[d];
		case 6: { HideMenu(c); return 0; }
	}
	Store(c, d);
	Main(c);
	return 0;
}

void HideMenu(int c)
{
	static char what[5][] = { "Radar", "Health and ammo", "Weapon list", "Crosshair", "Knife in your hand" };
	int d = Mine(c);
	char t[48];
	Menu n = new Menu(M_Hide);
	n.SetTitle("Parts of the game\n ");
	for (int k = 0; k < 5; k++) { FormatEx(t, sizeof(t), "%s: %s", what[k], g_Hide[d] & 1 << k ? "hidden" : "shown"); n.AddItem("", t); }
	n.ExitBackButton = true;
	n.Display(c, 30);
}

public int M_Hide(Menu m, MenuAction a, int c, int item)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Cancel && item == MenuCancel_ExitBack) Main(c);
	else if (a == MenuAction_Select) { int d = Mine(c); g_Hide[d] ^= 1 << item; g_On[c] = true; Store(c, d); HideMenu(c); }
	return 0;
}

public int M_Look(Menu m, MenuAction a, int c, int item)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Cancel && item == MenuCancel_ExitBack) Main(c);
	else if (a == MenuAction_Select) {
		char id[8];
		m.GetItem(item, id, sizeof(id));
		int k = StringToInt(id[1]);
		if (id[0] == 'm') { if (g_Look[c][k][0]) Wear(c, g_Look[c][k]); } else Wear(c, g_Preset[k]);
		Main(c);
	}
	return 0;
}

public int M_Color(Menu m, MenuAction a, int c, int item)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Cancel && item == MenuCancel_ExitBack) Main(c);
	else if (a == MenuAction_Select) { int d = Mine(c); g_Color[d][P_SPEED] = g_Quick[item]; g_Moving[d] = 0; g_On[c] = true; Store(c, d); Main(c); }
	return 0;
}

// The game's own parts. Only the switches of this plugin are touched, and only when they change.
void HideGame(int c, int want)
{
	static int bit[5] = { 1 << 12, 1 << 3, 1 << 0, 1 << 8, 0 };
	int all, now;
	for (int k = 0; k < 4; k++) { if (g_Hidden[c] & 1 << k) all |= bit[k]; if (want & 1 << k) now |= bit[k]; }
	if (all | now) {
		int h = GetEntProp(c, Prop_Send, "m_iHideHUD"), n = (h & ~all) | now;
		if (h != n) SetEntProp(c, Prop_Send, "m_iHideHUD", n);
	}
	if ((want ^ g_Hidden[c]) & 16) SetEntProp(c, Prop_Send, "m_bDrawViewmodel", want & 16 ? 0 : 1);
	g_Hidden[c] = want;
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
	g_Up[c] = v[2];
	if (GetEntityMoveType(c) == MOVETYPE_LADDER) { if (now - g_LadderAt[c] > 0.5) g_LadderTop[c] = 0.0; if (v[2] > g_LadderTop[c]) g_LadderTop[c] = v[2]; g_LadderAt[c] = now; }
	else if (!ground && sp > 60.0 && !(buttons & (IN_FORWARD | IN_BACK))) {
		// strafing: the key's direction against the way he flies. Between 0 and 30 it gains; more = he turns too slow, less = too fast
		int side = (buttons & IN_MOVELEFT ? 1 : 0) - (buttons & IN_MOVERIGHT ? 1 : 0);
		if (side) { float a = DegToRad(angles[1] + 90.0 * side); g_Turn[c] += v[0] * Cosine(a) + v[1] * Sine(a); g_TurnN[c]++; }
	}
	if (GetEntityMoveType(c) != MOVETYPE_WALK || GetVectorDistance(o, g_LastPos[c]) > 60.0) g_Air[c] = false;      // ladder, noclip, teleport
	if (sp > g_Top[c] && sp < 3500.0) g_Top[c] = sp;
	if (ground) { if (++g_GroundTicks[c] * GetTickInterval() > 0.12) g_Bhops[c] = 0; }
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
			g_AirTop[c] = o[2];
			// a perfect bunny hop: jumped off in the first tick or two on the ground
			if (g_GroundTicks[c] > 0 && g_GroundTicks[c] <= 2 && now - g_LandAt[c] < 0.1) g_Bhops[c]++; else g_Bhops[c] = 0;
			g_AirStrafes[c] = g_AirSide[c] = g_AirTicks[c] = g_AirGain[c] = 0;
		}
	}
	if (g_Air[c] && !ground) {
		int side = (buttons & IN_MOVELEFT ? 1 : 0) - (buttons & IN_MOVERIGHT ? 1 : 0);
		if (side && side != g_AirSide[c]) { g_AirSide[c] = side; g_AirStrafes[c]++; }
		if (side) { g_AirTicks[c]++; if (sp > g_Before[c] + 0.005) g_AirGain[c]++; }
		if (sp > g_AirMax[c]) g_AirMax[c] = sp;
		if (o[2] > g_AirTop[c]) g_AirTop[c] = o[2];
	}
	if (ground && !g_Ground[c]) {
		if (g_Air[c]) {
			g_Strafes[c] = g_AirStrafes[c];
			g_Sync[c] = g_AirTicks[c] ? RoundToNearest(100.0 * g_AirGain[c] / g_AirTicks[c]) : 0;
			g_Max[c] = g_AirMax[c];
			g_Height[c] = g_AirTop[c] - g_From[c][2];
			g_Gained[c] = RoundToNearest(g_Before[c] - g_AirPre[c]);
			g_JumpAt[c] = now;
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
		g_GroundTicks[c] = 1;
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

// clocks go to summer time on the last Sunday of March, 01:00 UTC, and back on the last Sunday of October
int StockholmHours()
{
	static int at, h = 1;
	int now = GetTime();
	if (now - at < 60 && now >= at) return h;
	at = now;
	char b[16];
	FormatTime(b, sizeof(b), "%m %d %w %H", now);         // the server's clock runs on UTC
	int m = StringToInt(b), d = StringToInt(b[3]), w = StringToInt(b[6]), hr = StringToInt(b[8]);
	int last = d - w;                                      // the Sunday this week began with
	bool past = last + 7 > 31 && last >= 25 && (w > 0 || hr >= 1);
	h = (m > 3 && m < 10) || (m == 3 && past) || (m == 10 && !past) ? 2 : 1;
	return h;
}

void Text(int c, int s, int k, bool html, char[] out, int len, int who)
{
	char lab[24];
	if (g_Word[c][k][0]) FormatEx(lab, sizeof(lab), "%s ", g_Word[c][k]);
	else if (g_Labels[c] && g_Label[k][0]) FormatEx(lab, sizeof(lab), "%s ", g_Label[k]);
	// jump numbers for a moment only, if he wants that
	if (g_Fade[c] && (k == P_DIST || k == P_STRAFES || k == P_SYNC || k == P_MAX || k == P_HEIGHT || k == P_GAIN) && GetGameTime() - g_JumpAt[s] > 4.0) { strcopy(out, len, html ? "" : " "); return; }
	switch (k) {
		case P_SPEED: FormatEx(out, len, "%s%d", lab, RoundToNearest(g_Speed[s]));
		case P_PRE: FormatEx(out, len, "%s%d", lab, RoundToNearest(g_Pre[s]));
		case P_DIST: FormatEx(out, len, "%s%.1f", lab, g_Dist[s]);
		case P_STRAFES: FormatEx(out, len, "%s%d", lab, g_Strafes[s]);
		case P_SYNC: FormatEx(out, len, "%s%d%%", lab, g_Sync[s]);
		case P_MAX: FormatEx(out, len, "%s%d", lab, RoundToNearest(g_Max[s]));
		case P_HEIGHT: FormatEx(out, len, "%s%.1f", lab, g_Height[s]);
		case P_GAIN: FormatEx(out, len, "%s%s%d", lab, g_Gained[s] > 0 ? "+" : "", g_Gained[s]);
		case P_BHOP: FormatEx(out, len, "%s%d", lab, g_Bhops[s]);
		case P_TOP: FormatEx(out, len, "%s%d", lab, RoundToNearest(g_Top[s]));
		case P_PING: FormatEx(out, len, "%s%d", lab, IsFakeClient(s) ? 0 : RoundToNearest(GetClientAvgLatency(s, NetFlow_Outgoing) * 1000.0));
		case P_CLOCK: { char t[8]; FormatTime(t, sizeof(t), "%H:%M", GetTime() + 3600 * StockholmHours()); FormatEx(out, len, "%s%s", lab, t); }
		case P_BAR: {
			// ten blocks, full at 400
			int full = RoundToNearest(g_Speed[s] / 40.0), n = strlen(lab);
			strcopy(out, len, lab);
			for (int q = 0; q < 10; q++) n += FormatEx(out[n], len - n, "%s", q < full ? "|" : ".");
		}
		case P_LIFE: FormatEx(out, len, "%s%d", lab, GetClientHealth(s));
		case P_SCORE: FormatEx(out, len, "%sT %d : %d CT", lab, GetTeamScore(CS_TEAM_T), GetTeamScore(CS_TEAM_CT));
		case P_ROUND: { int x = RoundLeft(); FormatEx(out, len, "%s%d:%02d", lab, x / 60, x % 60); }
		case P_HIDE: { int x = HideLeft(); if (x > 0) FormatEx(out, len, "%s%d", lab, x); else strcopy(out, len, html ? "" : " "); }
		case P_LADDER: FormatEx(out, len, "%s%d", lab, RoundToNearest(g_LadderTop[s]));
		case P_ALIVE: { int x = RoundToFloor(GetGameTime() - g_SpawnAt[s]); FormatEx(out, len, "%s%d:%02d", lab, x / 60, x % 60); }
		case P_STABS: FormatEx(out, len, "%s%d", lab, g_RoundStabs[s]);
		case P_KD: FormatEx(out, len, "%s%d-%d", lab, GetClientFrags(s), GetClientDeaths(s));
		case P_MAP: FormatEx(out, len, "%s%s", lab, g_MapName);
		case P_UP: FormatEx(out, len, "%s%d", lab, RoundToNearest(g_Up[s]));
		case P_LEFT: {
			int t, ct;
			for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i)) { if (GetClientTeam(i) == CS_TEAM_T) t++; else if (GetClientTeam(i) == CS_TEAM_CT) ct++; }
			FormatEx(out, len, "%sT %d  CT %d", lab, t, ct);
		}
		case P_WATCHERS: {
			// who watches the same player as this HUD is about
			char name[20], all[64];
			int n;
			for (int i = 1; i <= MaxClients; i++) {
				if (i == who || !IsClientInGame(i) || IsFakeClient(i) || IsPlayerAlive(i) || Subject(i) != s) continue;
				if (n++ < 3) { GetClientName(i, name, 13); if (html) { ReplaceString(name, sizeof(name), "<", ""); ReplaceString(name, sizeof(name), ">", ""); } Format(all, sizeof(all), "%s%s%s", all, all[0] ? ", " : "", name); }
			}
			if (n > 3) Format(all, sizeof(all), "%s +%d", all, n - 3);
			if (n) FormatEx(out, len, "%s%s", lab, all); else strcopy(out, len, html ? "" : " ");
		}
		case P_STRAFEBAR: {
			// the mark in the middle: turning just right. Left of it: too slow, right of it: too fast
			char bar[12] = "-----------";
			if (g_Mark[s] >= 0) bar[g_Mark[s]] = 'O'; else bar[5] = '|';
			FormatEx(out, len, "%s%s", lab, bar);
		}
		case P_BEST: FormatEx(out, len, "%s%.1f", lab, g_Best[s]);
		case P_GS: { if (GetGameTime() - g_HopAt[s] < 1.5 && g_Hops[s] > 0) FormatEx(out, len, "%sx%d", lab, g_Hops[s]); else strcopy(out, len, html ? "" : " "); }
		case P_KEYS: {
			static char sign[3][6][] = { { "A", "W", "S", "D", "C", "J" }, { "<", "^", "v", ">", "C", "J" }, { "A", "W", "S", "D", "C", "J" } };
			static int key[6] = { IN_MOVELEFT, IN_FORWARD, IN_BACK, IN_MOVERIGHT, IN_DUCK, IN_JUMP };
			char x[6][8];
			int y = g_KeyStyle[c];
			for (int q = 0; q < 6; q++) {
				strcopy(x[q], sizeof(x[]), g_Keys[s] & key[q] ? sign[y][q] : y == 2 ? " " : "_");
				if (html && x[q][0] == '<') strcopy(x[q], sizeof(x[]), "&lt;");
				if (html && x[q][0] == '>') strcopy(x[q], sizeof(x[]), "&gt;");
			}
			if (html) FormatEx(out, len, "%s%s %s %s %s  %s %s", lab, x[0], x[1], x[2], x[3], x[4], x[5]);
			else FormatEx(out, len, "  %s   %s\n%s %s %s  %s", x[1], x[5], x[0], x[2], x[3], x[4]);
		}
	}
}

int RoundLeft()
{
	if (MixRunning()) { float x = KMix_GetRoundLength() - KMix_GetRoundTime(); return x > 0.0 ? RoundToCeil(x) : 0; }
	float x = GameRules_GetPropFloat("m_fRoundStartTime") + float(GameRules_GetProp("m_iRoundTime")) - GetGameTime();
	return x > 0.0 && x < 36000.0 ? RoundToCeil(x) : 0;
}

// before the round clock runs, nobody may hunt yet
int HideLeft()
{
	// the mix plugin runs the hide time itself: the round lasts that much longer than the round length
	if (!g_Mix || !KMix_InHideTime()) return 0;
	float x = GameRules_GetPropFloat("m_fRoundStartTime") + float(GameRules_GetProp("m_iRoundTime")) - KMix_GetRoundLength() - GetGameTime();
	return x > 0.0 && x < 120.0 ? RoundToCeil(x) : 0;
}

int ColorOf(int c, int k, int s)
{
	if (g_React[c]) switch (k) {
		case P_PRE: { float v = g_Pre[s]; return v >= 285.0 ? 0xffd24d : v >= 270.0 ? 0x7cf5b0 : v >= 250.0 ? 0x5ac8ff : g_Color[c][k]; }
		case P_GAIN: return g_Gained[s] > 0 ? 0x7cf5b0 : g_Gained[s] < 0 ? 0xff6a6a : g_Color[c][k];
		case P_SYNC: return g_Sync[s] >= 80 ? 0x7cf5b0 : g_Sync[s] >= 60 ? 0xffc94d : g_Sync[s] ? 0xff6a6a : g_Color[c][k];
		case P_LIFE: { int v = GetClientHealth(s); return v > 65 ? 0x7cf5b0 : v > 30 ? 0xffc94d : 0xff6a6a; }
		case P_LADDER: { float v = g_LadderTop[s]; return v >= 280.0 ? 0xffd24d : v >= 230.0 ? 0x7cf5b0 : g_Color[c][k]; }
		case P_STRAFEBAR: { int v = g_Mark[s]; return v < 0 ? g_Color[c][k] : v >= 4 && v <= 6 ? 0x7cf5b0 : v >= 2 && v <= 8 ? 0xffc94d : 0xff6a6a; }
		case P_ROUND: { int v = RoundLeft(); return v > 0 && v <= 10 ? 0xff6a6a : g_Color[c][k]; }
	}
	if ((k == P_SPEED || k == P_BAR) && g_Moving[c] == 1) { if (g_Trend[s] > 0) return 0x7cf5b0; if (g_Trend[s] < 0) return 0xff6a6a; }
	if ((k == P_SPEED || k == P_BAR) && g_Moving[c] == 2) { float v = g_Speed[s]; return v < 200.0 ? 0xffffff : v < 251.0 ? 0x5ac8ff : v < 300.0 ? 0x7cf5b0 : v < 350.0 ? 0xffc94d : 0xff6a88; }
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
	HideGame(c, 0);
	for (int k = 0; k < 6; k++) Free(c, k, 500, 500, 0, " ");
	ShowPanel(c, " ");
}

// free text: every place on the screen is one slot, with a line for each part that is there
void Stacks(int who, int c, int s, int channel)
{
	static char all[256], text[96];
	bool done[PARTS];
	for (int k = 0; k < PARTS && channel < 6; k++) {
		if (done[k] || g_Place[c][k] != 'f') continue;
		int ids[PARTS], n;
		for (int q = k; q < PARTS; q++) if (g_Place[c][q] == 'f' && g_X[c][q] == g_X[c][k] && g_Y[c][q] == g_Y[c][k]) {
			done[q] = true;
			int at = n++;
			while (at > 0 && Order(c, ids[at - 1]) > Order(c, q)) { ids[at] = ids[at - 1]; at--; }
			ids[at] = q;
		}
		all[0] = 0;
		for (int q = 0; q < n; q++) {
			Text(c, s, ids[q], false, text, sizeof(text), who);
			if (strlen(all) + strlen(text) > 235) break;
			Format(all, sizeof(all), "%s%s%s", all, q ? "\n" : "", text);
		}
		Free(who, channel++, g_X[c][k], g_Y[c][k], ColorOf(c, ids[0], s), all);
	}
	// a slot he stopped using: its last text goes away by itself after a third of a second
}

int Order(int c, int k) { return (g_Row[c][k] - 1) * 5 + g_Size[c][k]; }

public Action Timer_Draw(Handle t)
{
	static int beat;
	beat++;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i)) {
		// faster or slower than a moment ago
		float d = g_Speed[i] - g_TrendSpeed[i];
		g_Trend[i] = d > 1.5 ? 1 : d < -1.5 ? -1 : 0;
		g_TrendSpeed[i] = g_Speed[i];
		if (g_TurnN[i]) {
			// 15 is the best; one place is 9 wide
			g_Mark[i] = Clamp(5 - RoundToNearest((g_Turn[i] / g_TurnN[i] - 15.0) / 9.0), 0, 10);
			g_Turn[i] = 0.0; g_TurnN[i] = 0;
		} else g_Mark[i] = -1;
	}
	bool mix = MixRunning();
	static char row[3][640], panel[1500], text[96], plain[260];
	for (int c = 1; c <= MaxClients; c++) {
		if (!g_On[c] || !IsClientInGame(c) || IsFakeClient(c)) continue;
		int s = Subject(c), channel = 1, d = Design(c, s);
		if (s) HideGame(c, g_Hide[d]);
		if (!s || s != c && !g_Watch[c] || GetClientMenu(c) != MenuSource_None && s != c) continue;
		row[0][0] = row[1][0] = row[2][0] = plain[0] = 0;
		for (int k = 0; k < PARTS; k++) {
			if (g_Place[d][k] == 'o') continue;
			bool free = g_Place[d][k] == 'f';
			Text(d, s, k, !free && !mix, text, sizeof(text), c);
			if (!text[0]) continue;
			int rgb = ColorOf(d, k, s);
			if (free) continue;                    // below
			if (mix) { if (k != P_KEYS) Format(plain, sizeof(plain), "%s%s%s", plain, plain[0] ? "   " : "", text); }
			else {
				int r = g_Row[d][k] - 1;
				Format(row[r], sizeof(row[]), "%s%s<font class='%s' color='#%06x'>%s</font>", row[r], row[r][0] ? "  " : "", g_SizeName[g_Size[d][k]], rgb, text);
			}
		}
		if (plain[0]) Free(c, 0, 500, 720, g_Color[d][P_SPEED], plain);
		else channel = 0;
		Stacks(c, d, s, channel);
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
	static char b[1700];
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
	static char was[CODE_LEN];
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) {
		char t[96], all[1400];
		all[0] = 0;
		for (int k = 0; k < PARTS; k++) { Text(Design(i, i), i, k, true, t, sizeof(t), i); Format(all, sizeof(all), "%s [%s %s]", all, g_Id[k], t); }
		LogToFileEx("addons/sourcemod/logs/kt_hud.log", "%N on %d loaded %d%s", i, g_On[i], g_Loaded[i], all);
		LogToFileEx("addons/sourcemod/logs/kt_hud.log", "   %s", g_Code[i]);
	}
	// every ready-made look must survive being read and written again
	for (int k = 0; k < sizeof(g_Preset); k++) {
		bool ok = Use(0, g_Preset[k]);
		Pack(0);
		strcopy(was, sizeof(was), g_Code[0]);
		ok = ok && Use(0, was);
		Pack(0);
		FormatEx(q, sizeof(q), "look %d read %d same %d length %d", k, ok, StrEqual(g_Code[0], was), strlen(was));
		LogToFileEx("addons/sourcemod/logs/kt_hud.log", "%s", q);
	}
	return Plugin_Handled;
}
