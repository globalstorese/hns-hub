// KAYTOS Checker (CS:GO) - counts how exactly everybody hops, gstrafes and stabs, for the Checker page on kaytos.xyz.
//
// Only counts, nobody is punished and nothing is changed in the game. Times are ticks of the player's own commands (1/128 s),
// so ping does not shift them: a command says itself in which tick it was pressed, and for stabs the enemy is looked at where
// he was on the player's screen (same rewind as the game). The bots of the server are counted too (as BOT): that is the 100 %.
//
// Table cg_check: steamid, day (days since 1970), k = what is counted, n = how often. See Checker in the README for the numbers.

#include <sourcemod>
#include <sdktools>
#include <cstrike>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS Checker (CS:GO)", author = "KAYTOS", description = "How exact are bhops, gstrafes and stabs", version = "1.0.0", url = "https://kaytos.xyz" };

#define KEYS 210
#define RING 16
#define WIN 13                // ticks before and after the landing that belong to it
#define REACH 48.0
#define HIST 64

Database g_Db;
int g_N[MAXPLAYERS + 1][KEYS];
char g_Id[MAXPLAYERS + 1][32];
int g_Cmd[MAXPLAYERS + 1];
// jump = 0, duck = 1
int g_Press[MAXPLAYERS + 1][2][RING], g_PressN[MAXPLAYERS + 1][2], g_Up[MAXPLAYERS + 1], g_Hold[MAXPLAYERS + 1];
int g_Was[MAXPLAYERS + 1];
bool g_Ground[MAXPLAYERS + 1], g_Open[MAXPLAYERS + 1];
int g_GroundT[MAXPLAYERS + 1], g_AirT[MAXPLAYERS + 1], g_Land[MAXPLAYERS + 1], g_Streak[MAXPLAYERS + 1][2];
float g_Z[MAXPLAYERS + 1], g_LandSp[MAXPLAYERS + 1], g_Pos0[MAXPLAYERS + 1][3];
// stabs
float g_Pos[MAXPLAYERS + 1][HIST][3], g_Top[MAXPLAYERS + 1][HIST];
int g_Tick[MAXPLAYERS + 1][HIST];
int g_In[MAXPLAYERS + 1][MAXPLAYERS + 1];         // command in which he came within reach, 0 = not
bool g_Armed[MAXPLAYERS + 1][MAXPLAYERS + 1], g_Ready[MAXPLAYERS + 1][MAXPLAYERS + 1];
float g_NextBefore[MAXPLAYERS + 1], g_Ang[MAXPLAYERS + 1][8][2];
int g_SnapAt[MAXPLAYERS + 1];
float g_SnapFrom[MAXPLAYERS + 1][2];

public void OnPluginStart()
{
	RegServerCmd("kt_checkinfo", Cmd_Info, "What the Checker has counted since the last save");
	HookEvent("player_hurt", Event_Hurt);
	HookEvent("player_spawn", Event_Spawn);
	CreateTimer(60.0, Timer_Save, _, TIMER_REPEAT);
	CreateTimer(1.0, Timer_Second, _, TIMER_REPEAT);
	if (SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) OnClientPostAdminCheck(i);
}

public void OnDb(Database db, const char[] error, any data)
{
	if (db == null) { LogError("Checker: %s", error); return; }
	g_Db = db;
	g_Db.SetCharset("utf8mb4");
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS cg_check (steamid VARCHAR(32) NOT NULL, day SMALLINT UNSIGNED NOT NULL, k SMALLINT UNSIGNED NOT NULL, n INT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (steamid, day, k)) DEFAULT CHARSET=utf8mb4");
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS cg_check_who (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', updated INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
}
public void Q_Done(Database db, DBResultSet rs, const char[] error, any data) { if (error[0]) LogError("Checker: %s", error); }

public void OnClientPostAdminCheck(int c)
{
	Clear(c);
	for (int k = 0; k < KEYS; k++) g_N[c][k] = 0;
	g_Id[c][0] = 0;
	if (IsFakeClient(c)) { if (!IsClientSourceTV(c)) strcopy(g_Id[c], sizeof(g_Id[]), "BOT"); }
	else if (!GetClientAuthId(c, AuthId_Steam2, g_Id[c], sizeof(g_Id[]))) g_Id[c][0] = 0;
	else if (StrContains(g_Id[c], "STEAM_1") == 0) g_Id[c][6] = '0';          // the way the site writes them
}
public void OnClientDisconnect(int c) { SaveOne(c); g_Id[c][0] = 0; for (int i = 0; i <= MaxClients; i++) { g_In[i][c] = g_In[c][i] = 0; g_Armed[i][c] = g_Armed[c][i] = false; } }
public void OnMapEnd() { SaveAll(); }
public void OnPluginEnd() { SaveAll(); }
public Action Timer_Save(Handle t) { SaveAll(); return Plugin_Continue; }
void SaveAll() { for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) SaveOne(i); }

void Clear(int c)
{
	g_Cmd[c] = 100; g_Was[c] = 0; g_Ground[c] = g_Open[c] = false; g_GroundT[c] = g_AirT[c] = g_Streak[c][0] = g_Streak[c][1] = g_SnapAt[c] = 0;
	g_PressN[c][0] = g_PressN[c][1] = 0;
	for (int i = 0; i < RING; i++) g_Press[c][0][i] = g_Press[c][1][i] = -1000;
	for (int i = 0; i <= MaxClients; i++) { g_In[c][i] = 0; g_Armed[c][i] = false; }
}
public void Event_Spawn(Event e, const char[] n, bool d) { int c = GetClientOfUserId(e.GetInt("userid")); if (c) Clear(c); }

void SaveOne(int c)
{
	if (g_Db == null || !g_Id[c][0]) return;
	static char q[6000];
	int day = GetTime() / 86400, len = FormatEx(q, sizeof(q), "INSERT INTO cg_check (steamid, day, k, n) VALUES "), rows;
	for (int k = 0; k < KEYS && len < sizeof(q) - 200; k++) if (g_N[c][k]) { len += FormatEx(q[len], sizeof(q) - len, "%s('%s',%d,%d,%d)", rows++ ? "," : "", g_Id[c], day, k, g_N[c][k]); }
	// nothing but time and ping: not worth a line
	bool any; for (int k = 0; k < 100; k++) if (g_N[c][k]) { any = true; break; }
	if (!rows || !any) return;
	Format(q[len], sizeof(q) - len, " ON DUPLICATE KEY UPDATE n = IF(k >= 200, GREATEST(n, VALUES(n)), n + VALUES(n))");
	g_Db.Query(Q_Done, q, _, DBPrio_Low);
	char name[64], esc[140];
	if (StrEqual(g_Id[c], "BOT")) strcopy(name, sizeof(name), "KAYTOS bots"); else GetClientName(c, name, sizeof(name));
	g_Db.Escape(name, esc, sizeof(esc));
	FormatEx(q, sizeof(q), "INSERT INTO cg_check_who (steamid, name, updated) VALUES ('%s','%s',UNIX_TIMESTAMP()) ON DUPLICATE KEY UPDATE name = VALUES(name), updated = VALUES(updated)", g_Id[c], esc);
	g_Db.Query(Q_Done, q, _, DBPrio_Low);
	for (int k = 0; k < KEYS; k++) g_N[c][k] = 0;
}

public Action Cmd_Info(int args)
{
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && g_Id[i][0]) {
		char l[900]; int n;
		for (int k = 0; k < KEYS && n < sizeof(l) - 20; k++) if (g_N[i][k]) n += FormatEx(l[n], sizeof(l) - n, "%d:%d ", k, g_N[i][k]);
		PrintToServer("[kt_check] %N %s", i, l);
	}
	if (args) SaveAll();
	return Plugin_Handled;
}

// the connection while he plays
public Action Timer_Second(Handle t)
{
	for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && !IsFakeClient(c) && IsPlayerAlive(c)) {
		int ms = RoundToNearest(GetClientAvgLatency(c, NetFlow_Outgoing) * 1000.0);
		if (ms < 0 || ms > 2000) continue;
		g_N[c][100]++; g_N[c][101] += ms; g_N[c][102] += RoundToNearest(GetClientAvgLoss(c, NetFlow_Incoming) * 1000.0);
		if (ms > g_N[c][202]) g_N[c][202] = ms;
	}
	return Plugin_Continue;
}

public void OnGameFrame()
{
	int tick = GetGameTickCount(), k = tick % HIST; float m[3];
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i)) { GetClientAbsOrigin(i, g_Pos[i][k]); GetClientMaxs(i, m); g_Top[i][k] = m[2]; g_Tick[i][k] = tick; }
}

int Knife(int c)
{
	int w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
	if (w <= MaxClients || !IsValidEntity(w)) return -1;
	static int last[MAXPLAYERS + 1]; static bool is[MAXPLAYERS + 1];
	int r = EntIndexToEntRef(w);
	if (last[c] != r) { char s[32]; GetEntityClassname(w, s, sizeof(s)); last[c] = r; is[c] = StrContains(s, "knife") != -1 || StrContains(s, "bayonet") != -1; }
	return is[c] ? w : -1;
}

public Action OnPlayerRunCmd(int c, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	g_NextBefore[c] = -1.0;
	if (g_Id[c][0] && IsPlayerAlive(c)) { int w = Knife(c); if (w != -1) g_NextBefore[c] = GetEntPropFloat(w, Prop_Send, "m_flNextSecondaryAttack"); }
	return Plugin_Continue;
}

public void OnPlayerRunCmdPost(int c, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2])
{
	if (!g_Id[c][0] || !IsPlayerAlive(c)) return;
	int now = ++g_Cmd[c];
	int down = buttons & ~g_Was[c], up = g_Was[c] & ~buttons;
	g_Was[c] = buttons;
	if (down & IN_JUMP) g_Press[c][0][g_PressN[c][0]++ % RING] = now;
	if (down & IN_DUCK) g_Press[c][1][g_PressN[c][1]++ % RING] = now;
	if (up & IN_DUCK) { g_Up[c] = now; g_Hold[c] = now - g_Press[c][1][(g_PressN[c][1] + RING - 1) % RING]; }
	Hops(c, now, buttons);
	Stabs(c, now, buttons, angles, tickcount);
	g_Ang[c][now % 8][0] = angles[0]; g_Ang[c][now % 8][1] = angles[1];
}

// ---------------------------------------------------------------- bhops and gstrafes

void Hops(int c, int now, int buttons)
{
	float o[3], v[3];
	GetClientAbsOrigin(c, o);
	GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
	bool walk = GetEntityMoveType(c) == MOVETYPE_WALK && GetEntProp(c, Prop_Data, "m_nWaterLevel") < 2, ground = walk && !!(GetEntityFlags(c) & FL_ONGROUND);
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	if (!walk || GetVectorDistance(o, g_Pos0[c]) > 70.0) { g_Open[c] = false; g_AirT[c] = 0; }          // ladder, noclip, teleport
	else if (ground) {
		if (!g_Ground[c]) {
			g_GroundT[c] = 0;
			g_Open[c] = g_AirT[c] >= 20 && sp > 180.0;
			g_Land[c] = now; g_LandSp[c] = sp;
		}
		g_GroundT[c]++; g_AirT[c] = 0;
		// stayed on the floor: did he try and come too early?
		if (g_Open[c] && g_GroundT[c] > WIN + 1) {
			g_Open[c] = false;
			if (Pressed(c, 0, now)) { Window(c, 0, now); g_N[c][0]++; g_N[c][9]++; g_Streak[c][0] = 0; }
			else if (Pressed(c, 1, now) && !(buttons & IN_DUCK)) { Window(c, 1, now); g_N[c][40]++; g_N[c][49]++; g_Streak[c][1] = 0; }
		}
	} else {
		if (g_Ground[c] && g_Open[c]) {
			bool jump = v[2] > 150.0 && !!(buttons & IN_JUMP), gs = !jump && o[2] - g_Z[c] > 12.0 && v[2] < 100.0;
			if (jump || gs) {
				int t = g_GroundT[c], b = jump ? 0 : 40, w = jump ? 0 : 1;
				int k = t <= 4 ? t : t <= 6 ? 5 : t <= 8 ? 6 : t <= 11 ? 7 : 8;
				g_N[c][b]++; g_N[c][b + (k < 1 ? 1 : k)]++;
				int n = Window(c, w, now);
				if (t <= 1) { if (n == 1) g_N[c][b + 10]++; if (++g_Streak[c][w] > g_N[c][200 + w]) g_N[c][200 + w] = g_Streak[c][w]; } else g_Streak[c][w] = 0;
				if (gs) { int h = g_Hold[c]; if (now - g_Up[c] < 4 && h > 0 && h < 18) g_N[c][b + (h <= 4 ? 30 + h : h <= 6 ? 35 : h <= 9 ? 36 : h <= 13 ? 37 : 38)]++; }
			}
			g_Open[c] = false;
		}
		g_AirT[c]++;
	}
	g_Ground[c] = ground; g_Z[c] = o[2]; g_Pos0[c] = o;
}

bool Pressed(int c, int w, int now) { for (int i = 0; i < RING; i++) if (g_Press[c][w][i] >= g_Land[c] - WIN && g_Press[c][w][i] <= now) return true; return false; }

// the presses that belong to this landing: how many, how evenly, how close to the first tick that counts
int Window(int c, int w, int now)
{
	int b = w ? 40 : 0, n, last = -1, first = g_Land[c] + 1, off = 99;
	for (int i = RING; i > 0; i--) {
		int p = g_Press[c][w][(g_PressN[c][w] + RING - i) % RING];
		if (p < g_Land[c] - WIN || p > now) continue;
		n++;
		if (last > 0) { int s = p - last; g_N[c][b + 21]++; g_N[c][b + (s <= 6 ? 11 + (s < 2 ? 2 : s) : s <= 8 ? 18 : s <= 12 ? 19 : 20)]++; }
		last = p;
		int d = (w && g_Up[c] >= p && g_Up[c] - p < 18 ? g_Up[c] : p) - first;
		if ((d < 0 ? -d : d) < (off < 0 ? -off : off)) off = d;
	}
	if (n) { g_N[c][b + 11] += n; g_N[c][b + 12]++; g_N[c][b + 26 + (off < -4 ? -4 : off > 4 ? 4 : off)]++; }
	return n;
}

// ---------------------------------------------------------------- stabs

int Seen(int c, int cmdtick)
{
	int now = GetGameTickCount();
	if (IsFakeClient(c)) return now;
	float lerp = HasEntProp(c, Prop_Data, "m_fLerpTime") ? GetEntPropFloat(c, Prop_Data, "m_fLerpTime") : 0.03125;
	if (lerp < 0.0 || lerp > 0.1) lerp = 0.03125;
	int t = cmdtick - RoundToNearest(lerp / GetTickInterval()), old = now - RoundToFloor(0.2 / GetTickInterval());
	return t < old ? old : t > now ? now : t;
}

float AngDiff(float a, float b) { float d = a - b; while (d > 180.0) d -= 360.0; while (d < -180.0) d += 360.0; return d; }

void Stabs(int c, int now, int buttons, const float ang[3], int cmdtick)
{
	// did the view jump back right after a stab?
	if (g_SnapAt[c] && now - g_SnapAt[c] >= 3) {
		if (FloatAbs(AngDiff(ang[1], g_SnapFrom[c][1])) + FloatAbs(ang[0] - g_SnapFrom[c][0]) < 6.0) g_N[c][93]++;
		g_SnapAt[c] = 0;
	}
	if (g_NextBefore[c] < 0.0) return;
	int w = Knife(c);
	if (w == -1) return;
	float next = GetEntPropFloat(w, Prop_Send, "m_flNextSecondaryAttack"), gt = GetGameTime(), eye[3];
	bool stab = !!(buttons & IN_ATTACK2) && next > g_NextBefore[c] + 0.01 && next > gt + 0.6, ready = g_NextBefore[c] <= gt;
	GetClientEyePosition(c, eye);
	int seen = Seen(c, cmdtick), k = seen % HIST, team = GetClientTeam(c), best;
	float bd = 80.0, bestTo[3];
	for (int i = 1; i <= MaxClients; i++) {
		if (i == c || !IsClientInGame(i) || GetClientTeam(i) == team || GetClientTeam(i) < 2 || !(IsPlayerAlive(i) || stab)) { g_In[c][i] = 0; g_Armed[c][i] = false; continue; }
		if (g_Tick[i][k] != seen) continue;
		float to[3];
		for (int j = 0; j < 3; j++) {
			float lo = g_Pos[i][k][j] - (j == 2 ? 0.0 : 16.0), hi = g_Pos[i][k][j] + (j == 2 ? g_Top[i][k] : 16.0);
			to[j] = (eye[j] < lo ? lo : eye[j] > hi ? hi : eye[j]) - eye[j];
		}
		float d = SquareRoot(to[0] * to[0] + to[1] * to[1] + to[2] * to[2]);
		if (d > REACH + 14.0) { g_In[c][i] = 0; g_Armed[c][i] = d < 400.0; }
		else if (d <= REACH && g_Armed[c][i] && !g_In[c][i]) { g_In[c][i] = now; g_Armed[c][i] = false; g_Ready[c][i] = ready; }
		if (d < bd) { bd = d; best = i; bestTo = to; }
	}
	if (!stab || !best) return;
	// how far beside him he aimed: to the nearest point of the body
	float want[3], off;
	if (bd > 1.0) { GetVectorAngles(bestTo, want); if (want[0] > 180.0) want[0] -= 360.0; off = SquareRoot(Pow(AngDiff(want[1], ang[1]), 2.0) + Pow(want[0] - ang[0], 2.0)); }
	if (off > 75.0) return;                                                    // not meant for him
	float mid[3]; for (int j = 0; j < 3; j++) mid[j] = eye[j] + bestTo[j];
	TR_TraceRayFilter(eye, mid, MASK_SOLID, RayType_EndPoint, Filter_World);
	if (TR_DidHit()) return;
	g_N[c][80]++;
	if (bd > REACH) g_N[c][82]++;
	else if (g_In[c][best]) {
		if (g_Ready[c][best]) {
			int r = now - g_In[c][best];
			if (r < 128) { g_N[c][91]++; g_N[c][r <= 2 ? 83 + r : r <= 4 ? 86 : r <= 8 ? 87 : r <= 16 ? 88 : r <= 32 ? 89 : 90]++; }
		}
		g_In[c][best] = 0;                                                     // the next one only after he was away again
	}
	g_N[c][94] += RoundToNearest(off * 10.0);
	if (bd > 40.0 && bd <= REACH) g_N[c][95]++;
	if (off < 3.0) g_N[c][96]++;
	// the view two commands ago against now
	int a = (now - 2) % 8;
	float turn = SquareRoot(Pow(AngDiff(ang[1], g_Ang[c][a][1]), 2.0) + Pow(ang[0] - g_Ang[c][a][0], 2.0));
	if (turn > 25.0 && off < 6.0) { g_N[c][92]++; g_SnapAt[c] = now; g_SnapFrom[c][0] = g_Ang[c][a][0]; g_SnapFrom[c][1] = g_Ang[c][a][1]; }
}
public bool Filter_World(int ent, int mask) { return ent == 0; }

public void Event_Hurt(Event e, const char[] n, bool d)
{
	int a = GetClientOfUserId(e.GetInt("attacker")), v = GetClientOfUserId(e.GetInt("userid"));
	if (!a || a == v || !g_Id[a][0]) return;
	char w[32]; e.GetString("weapon", w, sizeof(w));
	if (StrContains(w, "knife") != -1 || StrContains(w, "bayonet") != -1) g_N[a][81]++;
}
