// KAYTOS Stab (CS:GO) - no more ghost stabs.
//
// CS:GO looks for a knife target twice: a thin line, then a 32 x 32 x 36 box swept forward. Whatever
// the box touches FIRST takes the stab, so a wall, a ledge or a team mate next to you swallows it
// although an enemy is right in front of you. On top of that the two checks use a short reach, while
// left click (which HNS turns into a stab) shows a longer swing on the player's own screen.
//
// This plugin looks again after every stab that hit nobody, with only enemies counting:
//   - your crosshair is on the enemy's body and the body is within kt_stab_reach, or
//   - the game's own box would have reached him if nothing else had been in the way,
// and nothing solid (wall, crate) stands between your eyes and him. Enemies are checked where they
// were on the attacker's screen (same rewind as the game: tick of the command minus interpolation).
// Damage goes through the normal damage path, so every mode rule (paused, training, T cannot stab,
// godmode) and all stats work as for any other stab. The stab cooldown is not touched.
//
// Stab recorder (kt_stab_log 1): every stab with an enemy close by becomes one line in
// addons/sourcemod/logs/kt_stabs_YYYYMM.csv: hit, saved, ghost (would have been
// saved, but kt_stab_fix is 0) or miss, the reason, distances, aim error,
// ping, speeds and the exact positions, so any single stab can be worked out again afterwards.
// Players type !ghost after a stab that felt wrong to mark it. sm_stabs (admins) / kt_stabreport
// (server console) sum the file up.

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>

#include <kaytos_io>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS Stab (CS:GO)",
	author = "KAYTOS",
	description = "Stabs that should hit do hit",
	version = "1.3.1",
	url = "https://kaytos.xyz"
};

#define HISTORY 64            // ticks kept (half a second at 128 tick)
#define MAX_REWIND 0.2        // the game never rewinds further than this either (sv_maxunlag)
#define STAB_RANGE 32.0       // the game's stab: line and box travel this far
#define STAB_FRONT 65.0
#define STAB_BACK 180.0
#define BODY_SLACK 2.0        // crosshair this close to the body still counts as on it

float g_Pos[MAXPLAYERS + 1][HISTORY][3];
float g_Top[MAXPLAYERS + 1][HISTORY];
int g_Tick[MAXPLAYERS + 1][HISTORY];

float g_NextBefore[MAXPLAYERS + 1];
bool g_HitSomeone[MAXPLAYERS + 1];
int g_HitWho[MAXPLAYERS + 1];
int g_Stabs, g_GameHits, g_Saved;

#define NEAR 110.0            // stabs with no enemy this close are just swings in the air
#define CLOSE_CALL 6.0        // a miss by this many units or less is worth a look

enum struct StabRec {
	int target;       // 0 = nobody near
	int seenAgo;      // ticks the target was rewound
	float dist;       // eyes to the nearest point of his body
	float aimOff;     // units the crosshair was beside the body (0 = on it)
	float reach;      // length of the crosshair line up to there
	float boxT;       // when the game's box touches him (-1 never), and what it touches before
	float wallT;
	float mateT;
	float boxNow;     // same box against where he is on the server right now
	float moved;      // how far he moved since the attacker saw him
	bool clear;       // no wall between the eyes and him
	float eye[3];
	float ang[3];
	float pos[3];
	float top;
	float spdA;
	float spdV;
	int flagsA;
	int flagsV;
}
int g_StabId, g_LastId[MAXPLAYERS + 1];
float g_LastAt[MAXPLAYERS + 1];
ConVar g_cvLog;

ConVar g_cvOn, g_cvReach, g_cvDebug, g_cvFfa, g_cvDamage, g_cvKeep;

// Every stab takes the same (front or back), and the one who is stabbed keeps his speed.
bool g_Stabbed[MAXPLAYERS + 1];
float g_VelBefore[MAXPLAYERS + 1][3], g_ModBefore[MAXPLAYERS + 1];
int g_TestA, g_TestV, g_TestN, g_TestHp;
bool g_TestLeft, g_TestClick;

public APLRes AskPluginLoad2(Handle self, bool late, char[] error, int len) { KIo_Optional(); return APLRes_Success; }

public void OnPluginStart()
{
	g_cvOn = CreateConVar("kt_stab_fix", "1", "Give stabs that should have hit their hit (0 = plain CS:GO)", _, true, 0.0, true, 1.0);
	g_cvReach = CreateConVar("kt_stab_reach", "48", "How far from your eyes an enemy you aim at can be stabbed (a CS:GO stab reaches 48 face to face)", _, true, 32.0, true, 64.0);
	g_cvDebug = CreateConVar("kt_stab_debug", "0", "1 = tell the attacker in chat when a ghost stab was turned into a hit", _, true, 0.0, true, 1.0);
	g_cvFfa = FindConVar("mp_teammates_are_enemies");
	g_cvLog = CreateConVar("kt_stab_log", "1", "1 = write every stab near an enemy to logs/kt_stabs_YYYYMM.csv", _, true, 0.0, true, 1.0);
	RegConsoleCmd("sm_ghost", Cmd_Ghost, "Mark your last stab: it should have hit");
	RegAdminCmd("sm_stabs", Cmd_Report, ADMFLAG_GENERIC, "Sum up the recorded stabs of this month");
	RegServerCmd("kt_stabreport", Cmd_ReportServer, "Sum up the recorded stabs of this month");
	RegServerCmd("kt_stabinfo", Cmd_Info, "How many stabs hit, and how many ghost stabs were saved");
	g_cvDamage = CreateConVar("kt_stab_damage", "50", "Health a stab takes, front and back (0 = like the game: 65 and 180)", _, true, 0.0, true, 200.0);
	g_cvKeep = CreateConVar("kt_stab_keepspeed", "1", "1 = being stabbed does not slow or push you", _, true, 0.0, true, 1.0);
	RegServerCmd("kt_stabtest", Cmd_Test, "Bots stab each other and the console shows health and speed. Only with nobody playing");
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) OnClientPutInServer(i);
}

public void OnMapStart()
{
	g_Stabs = g_GameHits = g_Saved = 0;
	PrecacheScriptSound("Weapon_Knife.Stab");
}

public void OnMapEnd()
{
	if (g_Stabs) LogMessage("[KAYTOS] Stabs this map: %d, hit by the game itself: %d, ghost stabs saved: %d.", g_Stabs, g_GameHits, g_Saved);
}

public Action Cmd_Info(int args)
{
	PrintToServer("[kt_stab] fix %s, stabs %d, hit by the game %d, ghost stabs saved %d", g_cvOn.BoolValue ? "on" : "off", g_Stabs, g_GameHits, g_Saved);
	return Plugin_Handled;
}

public void OnClientPutInServer(int client)
{
	for (int k = 0; k < HISTORY; k++) g_Tick[client][k] = 0;
	g_HitSomeone[client] = false;
	g_LastId[client] = 0;
	SDKHook(client, SDKHook_TraceAttack, Hook_TraceAttack);
	SDKHook(client, SDKHook_OnTakeDamage, Hook_TakeDamage);
	SDKHook(client, SDKHook_OnTakeDamageAlive, Hook_DamageAlive);
	SDKHook(client, SDKHook_OnTakeDamagePost, Hook_DamagePost);
	g_Stabbed[client] = false;
}

bool IsStab(int victim, int attacker, int inflictor)
{
	return attacker > 0 && attacker <= MaxClients && attacker != victim && IsClientInGame(attacker) && (inflictor == attacker || inflictor == -1) && KnifeInHand(attacker) != -1;
}

// the last word on the damage, after the game's own sums
public Action Hook_DamageAlive(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (damage <= 0.0 || g_cvDamage.FloatValue <= 0.0 || !IsStab(victim, attacker, inflictor)) return Plugin_Continue;
	damage = g_cvDamage.FloatValue;
	return Plugin_Changed;
}

public void Hook_DamagePost(int victim, int attacker, int inflictor, float damage, int damagetype)
{
	if (!g_Stabbed[victim]) return;
	g_Stabbed[victim] = false;
	if (!g_cvKeep.BoolValue || !IsPlayerAlive(victim)) return;
	SetEntPropFloat(victim, Prop_Send, "m_flVelocityModifier", g_ModBefore[victim]);
	float v[3];
	GetEntPropVector(victim, Prop_Data, "m_vecAbsVelocity", v);
	if (GetVectorDistance(v, g_VelBefore[victim]) > 0.1) TeleportEntity(victim, NULL_VECTOR, NULL_VECTOR, g_VelBefore[victim]);
}

// ---- test: a bot stabs another bot four times: left and right click, front and back
public Action Cmd_Test(int args)
{
	int people;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) > 1) people++;
	if (people > 1) { PrintToServer("[kt_stab] people are playing"); return Plugin_Handled; }
	g_TestA = g_TestV = 0;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsFakeClient(i) && !IsClientSourceTV(i) && IsPlayerAlive(i)) { if (GetClientTeam(i) == 3 && !g_TestA) g_TestA = i; else if (GetClientTeam(i) == 2 && !g_TestV) g_TestV = i; }
	if (!g_TestA || !g_TestV) { PrintToServer("[kt_stab] needs a living bot on each side"); return Plugin_Handled; }
	g_TestN = 0;
	CreateTimer(1.5, T_Test, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	return Plugin_Handled;
}

public Action T_Test(Handle t)
{
	int a = g_TestA, v = g_TestV;
	if (g_TestN >= 4 || !IsClientInGame(a) || !IsClientInGame(v) || !IsPlayerAlive(a) || !IsPlayerAlive(v) || KnifeInHand(a) == -1) { g_TestClick = false; PrintToServer("[kt_stab] test over after %d", g_TestN); return Plugin_Stop; }
	g_TestLeft = g_TestN % 2 == 0;
	g_TestClick = true;
	g_TestN++;
	return Plugin_Continue;
}

void TestStep(int client, int &buttons)
{
	g_TestClick = false;
	int v = g_TestV;
	if (!IsClientInGame(v) || !IsPlayerAlive(v)) return;
	bool back = g_TestN > 2;
	float at[3], ang[3], see[3], vel[3];
	GetClientAbsOrigin(client, at);
	GetClientEyeAngles(client, ang);
	ang[0] = 0.0;
	GetAngleVectors(ang, vel, NULL_VECTOR, NULL_VECTOR);
	at[0] += vel[0] * 40.0; at[1] += vel[1] * 40.0; at[2] += 4.0;
	see = ang; if (!back) see[1] += 180.0;
	vel[0] *= 300.0; vel[1] *= 300.0; vel[2] = 0.0;
	SetEntityHealth(v, 100);
	SetEntPropFloat(v, Prop_Send, "m_flVelocityModifier", 1.0);
	TeleportEntity(v, at, see, vel);
	g_TestHp = 100;
	buttons |= g_TestLeft ? IN_ATTACK : IN_ATTACK2;
	RequestFrame(TestShow, back);
}

public void TestShow(any back)
{
	int v = g_TestV;
	if (!IsClientInGame(v)) return;
	float vel[3];
	GetEntPropVector(v, Prop_Data, "m_vecAbsVelocity", vel);
	PrintToServer("[kt_stab] test %s click, %s: health %d -> %d, speed 300 -> %.1f, slowdown %.2f", g_TestLeft ? "left" : "right", back ? "back" : "front", g_TestHp, GetClientHealth(v), SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]), GetEntPropFloat(v, Prop_Send, "m_flVelocityModifier"));
}

public Action Hook_TraceAttack(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &ammotype, int hitbox, int hitgroup)
{
	if (attacker > 0 && attacker <= MaxClients && attacker != victim && IsEnemy(attacker, victim)) { g_HitSomeone[attacker] = true; g_HitWho[attacker] = victim; }
	return Plugin_Continue;
}

public Action Hook_TakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (attacker > 0 && attacker <= MaxClients && attacker != victim && IsEnemy(attacker, victim)) { g_HitSomeone[attacker] = true; g_HitWho[attacker] = victim; }
	g_Stabbed[victim] = damage > 0.0 && IsStab(victim, attacker, inflictor);
	if (g_Stabbed[victim]) {
		GetEntPropVector(victim, Prop_Data, "m_vecAbsVelocity", g_VelBefore[victim]);
		g_ModBefore[victim] = GetEntPropFloat(victim, Prop_Send, "m_flVelocityModifier");
		if (g_cvDamage.FloatValue > 0.0) { damage = g_cvDamage.FloatValue; return Plugin_Changed; }        // here too, for what the game tells the stats
	}
	return Plugin_Continue;
}

// where everyone stands, every tick
public void OnGameFrame()
{
	int tick = GetGameTickCount(), k = tick % HISTORY;
	float maxs[3];
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || !IsPlayerAlive(i)) continue;
		GetClientAbsOrigin(i, g_Pos[i][k]);
		GetClientMaxs(i, maxs);
		g_Top[i][k] = maxs[2];
		g_Tick[i][k] = tick;
	}
}

int KnifeInHand(int client)
{
	int w = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (w <= MaxClients || !IsValidEntity(w)) return -1;
	char cls[32];
	GetEntityClassname(w, cls, sizeof(cls));
	return StrContains(cls, "knife") != -1 || StrContains(cls, "bayonet") != -1 ? w : -1;
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	g_HitSomeone[client] = false;
	g_HitWho[client] = 0;
	g_NextBefore[client] = -1.0;
	if (!IsPlayerAlive(client)) return Plugin_Continue;
	int w = KnifeInHand(client);
	if (w != -1) g_NextBefore[client] = GetEntPropFloat(w, Prop_Send, "m_flNextSecondaryAttack");
	if (g_TestClick && client == g_TestA) TestStep(client, buttons);
	if (w == -1) return Plugin_Continue;
	// no light slash: the left button is a stab too, and the player's own game does not start a slash either
	if (GetEntPropFloat(w, Prop_Send, "m_flNextPrimaryAttack") < GetGameTime() + 1000.0) SetEntPropFloat(w, Prop_Send, "m_flNextPrimaryAttack", GetGameTime() + 100000.0);
	if (buttons & IN_ATTACK) { buttons = (buttons & ~IN_ATTACK) | IN_ATTACK2; return Plugin_Changed; }
	return Plugin_Continue;
}

public void OnPlayerRunCmdPost(int client, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2])
{
	if (g_NextBefore[client] < 0.0 || !(buttons & IN_ATTACK2) || !IsPlayerAlive(client)) return;
	int w = KnifeInHand(client);
	// a stab just happened in this command: it pushed the next one about a second away
	if (w == -1 || GetEntPropFloat(w, Prop_Send, "m_flNextSecondaryAttack") <= g_NextBefore[client] + 0.01) return;
	if (GetEntPropFloat(w, Prop_Send, "m_flNextSecondaryAttack") < GetGameTime() + 0.6) return;    // drawing the knife, not a stab
	g_Stabs++;
	StabRec r;
	Measure(client, tickcount, r);
	if (g_HitSomeone[client]) { g_GameHits++; Record(client, r, "hit", ""); return; }

	float dir[3], ang[3];
	int victim = g_cvOn.BoolValue || g_cvLog.BoolValue ? FindVictim(client, tickcount, dir) : 0;
	char cause[16];
	if (!victim) { MissCause(r, cause, sizeof(cause)); Record(client, r, "miss", cause); return; }
	if (!g_cvOn.BoolValue) { SaveCause(r, cause, sizeof(cause)); Record(client, r, "ghost", cause); return; }    // only watching

	// from behind it is a back stab, like the game decides it
	GetClientEyeAngles(victim, ang);
	float face[3], flat[3];
	ang[0] = 0.0;
	GetAngleVectors(ang, face, NULL_VECTOR, NULL_VECTOR);
	flat = dir; flat[2] = 0.0;
	NormalizeVector(flat, flat);
	bool back = GetVectorDotProduct(face, flat) > 0.475;

	int hp = GetClientHealth(victim);
	float force[3], at[3];
	force = dir; ScaleVector(force, 1000.0);
	GetClientAbsOrigin(victim, at); at[2] += 48.0;
	SDKHooks_TakeDamage(victim, client, client, back ? STAB_BACK : STAB_FRONT, DMG_SLASH, w, force, at, false);
	if (!IsClientInGame(victim) || (IsPlayerAlive(victim) && GetClientHealth(victim) >= hp)) {       // the mode did not allow it
		Record(client, r, "miss", "mode");
		return;
	}
	g_Saved++;
	SaveCause(r, cause, sizeof(cause));
	Record(client, r, "saved", cause);
	EmitGameSoundToAll("Weapon_Knife.Stab", victim);
	if (g_cvDebug.BoolValue) PrintToChat(client, " \x04[KAYTOS]\x01 Ghost stab on \x03%N\x01 saved.", victim);
}

bool IsEnemy(int a, int b)
{
	return GetClientTeam(a) != GetClientTeam(b) || (g_cvFfa != null && g_cvFfa.BoolValue);
}

// The tick the attacker saw on his screen when he clicked.
int SeenTick(int client, int cmdtick)
{
	int now = GetGameTickCount();
	if (IsFakeClient(client)) return now;
	float lerp = HasEntProp(client, Prop_Data, "m_fLerpTime") ? GetEntPropFloat(client, Prop_Data, "m_fLerpTime") : 0.03125;
	if (lerp < 0.0 || lerp > 0.1) lerp = 0.03125;
	int t = cmdtick - RoundToNearest(lerp / GetTickInterval());
	int oldest = now - RoundToFloor(MAX_REWIND / GetTickInterval());
	if (t < oldest) t = oldest;
	return t > now ? now : t;
}

int FindVictim(int client, int cmdtick, float dir[3])
{
	float eye[3], ang[3];
	GetClientEyePosition(client, eye);
	GetClientEyeAngles(client, ang);
	GetAngleVectors(ang, dir, NULL_VECTOR, NULL_VECTOR);
	int seen = SeenTick(client, cmdtick), best = 0;
	float bestScore = 999999.0;
	for (int i = 1; i <= MaxClients; i++) {
		if (i == client || !IsClientInGame(i) || !IsPlayerAlive(i) || !IsEnemy(client, i)) continue;
		// the tick he was seen at, and one either side of it for rounding
		for (int d = -1; d <= 1; d++) {
			int t = seen + d;
			if (t < 1 || g_Tick[i][t % HISTORY] != t) continue;
			float score = StabScore(eye, dir, g_Pos[i][t % HISTORY], g_Top[i][t % HISTORY]);
			if (score >= 0.0 && score < bestScore) { bestScore = score; best = i; }
		}
	}
	return best;
}

// -1 = out of reach, otherwise lower is a better target (crosshair on the body beats a near miss).
float StabScore(const float eye[3], const float dir[3], const float pos[3], float top)
{
	float mins[3], maxs[3], none[3], point[3], near[3], to[3];
	for (int k = 0; k < 3; k++) {
		mins[k] = pos[k] + (k == 2 ? 0.0 : -16.0);
		maxs[k] = pos[k] + (k == 2 ? top : 16.0);
		near[k] = eye[k] < mins[k] ? mins[k] : eye[k] > maxs[k] ? maxs[k] : eye[k];
	}
	// 1. crosshair on the body
	none[0] = none[1] = none[2] = BODY_SLACK;
	float t = RayBox(eye, dir, mins, maxs, none);
	if (t >= 0.0 && t <= g_cvReach.FloatValue) {
		for (int k = 0; k < 3; k++) point[k] = eye[k] + dir[k] * t;
		if (Clear(eye, point)) return t;
	}
	// 2. the game's own box, with only this enemy in its way
	float box[3] = { 16.0, 16.0, 18.0 };
	t = RayBox(eye, dir, mins, maxs, box);
	if (t < 0.0 || t > STAB_RANGE) return -1.0;
	// he has to be in front of you, not beside or behind
	SubtractVectors(near, eye, to);
	float dist = NormalizeVector(to, to), dot = dist < 1.0 ? 1.0 : GetVectorDotProduct(to, dir);
	if (dot < 0.5) return -1.0;
	point[0] = pos[0]; point[1] = pos[1]; point[2] = near[2];
	if (!Clear(eye, near) && !Clear(eye, point)) return -1.0;
	return 100.0 + dist * (2.0 - dot);
}

// Distance along the ray to the box grown by "grow" (0 when already inside), -1 when it misses.
float RayBox(const float o[3], const float d[3], const float mins[3], const float maxs[3], const float grow[3])
{
	float t0 = 0.0, t1 = 8192.0;
	for (int k = 0; k < 3; k++) {
		float lo = mins[k] - grow[k], hi = maxs[k] + grow[k];
		if (FloatAbs(d[k]) < 0.00001) {
			if (o[k] < lo || o[k] > hi) return -1.0;
			continue;
		}
		float a = (lo - o[k]) / d[k], b = (hi - o[k]) / d[k];
		if (a > b) { float x = a; a = b; b = x; }
		if (a > t0) t0 = a;
		if (b < t1) t1 = b;
		if (t0 > t1) return -1.0;
	}
	return t0;
}

bool Clear(const float from[3], const float to[3])
{
	TR_TraceRayFilter(from, to, MASK_SOLID, RayType_EndPoint, Filter_NoPlayers);
	return !TR_StartSolid() && TR_GetFraction() > 0.98;
}

// walls, crates and other solid parts of the map only
public bool Filter_NoPlayers(int ent, int mask)
{
	if (ent == 0) return true;
	if (ent <= MaxClients) return false;
	char cls[32];
	GetEntityClassname(ent, cls, sizeof(cls));
	return StrContains(cls, "weapon_") != 0 && StrContains(cls, "_projectile") == -1;
}

// ---------------------------------------------------------------- stab recorder

// Everything there is to know about this stab and the enemy it was most likely meant for.
void Measure(int client, int cmdtick, StabRec r)
{
	r.target = 0;
	if (!g_cvLog.BoolValue) return;
	float dir[3], pos[3], mins[3], maxs[3], near[3], to[3], grow[3], best = 999999.0;
	GetClientEyePosition(client, r.eye);
	GetClientEyeAngles(client, r.ang);
	GetAngleVectors(r.ang, dir, NULL_VECTOR, NULL_VECTOR);
	int now = GetGameTickCount(), seen = SeenTick(client, cmdtick);
	r.seenAgo = now - seen;
	r.mateT = -1.0;
	for (int i = 1; i <= MaxClients; i++) {
		bool hit = i == g_HitWho[client];      // the one the game hit, he may be dead by now
		if (i == client || !IsClientInGame(i) || (!IsPlayerAlive(i) && !hit)) continue;
		int k = seen % HISTORY;
		bool old = g_Tick[i][k] == seen;
		if (old) pos = g_Pos[i][k]; else GetClientAbsOrigin(i, pos);
		float top = old ? g_Top[i][k] : 72.0;
		Bounds(pos, top, mins, maxs);
		if (!IsEnemy(client, i)) {
			float m = GameBox(r.eye, dir, mins, maxs);
			if (m >= 0.0 && m <= STAB_RANGE && (r.mateT < 0.0 || m < r.mateT)) r.mateT = m;
			continue;
		}
		for (int j = 0; j < 3; j++) near[j] = r.eye[j] < mins[j] ? mins[j] : r.eye[j] > maxs[j] ? maxs[j] : r.eye[j];
		SubtractVectors(near, r.eye, to);
		float dist = NormalizeVector(to, to), dot = dist < 1.0 ? 1.0 : GetVectorDotProduct(to, dir);
		if (!hit && (dist > NEAR || dot < 0.3 || dist * (2.0 - dot) >= best)) continue;
		best = hit ? -1.0 : dist * (2.0 - dot);
		r.target = i; r.dist = dist; r.pos = pos; r.top = top;
	}
	if (!r.target) return;

	Bounds(r.pos, r.top, mins, maxs);
	r.aimOff = 99.0; r.reach = -1.0;
	for (float g = 0.0; g <= 60.0; g += 0.5) {
		grow[0] = grow[1] = grow[2] = g;
		float t = RayBox(r.eye, dir, mins, maxs, grow);
		if (t >= 0.0) { r.aimOff = g; r.reach = t; break; }
	}
	r.boxT = GameBox(r.eye, dir, mins, maxs);
	r.clear = InSight(r.eye, r.pos, mins, maxs);

	// where the game's box meets the map
	float end[3];
	for (int j = 0; j < 3; j++) end[j] = r.eye[j] + dir[j] * STAB_RANGE;
	TR_TraceHullFilter(r.eye, end, view_as<float>({ -16.0, -16.0, -18.0 }), view_as<float>({ 16.0, 16.0, 18.0 }), MASK_SOLID, Filter_NoPlayers);
	r.wallT = TR_StartSolid() ? 0.0 : TR_DidHit() ? TR_GetFraction() * STAB_RANGE : -1.0;

	GetClientAbsOrigin(r.target, pos);
	r.moved = GetVectorDistance(pos, r.pos);
	GetClientMaxs(r.target, maxs);
	Bounds(pos, maxs[2], mins, maxs);
	r.boxNow = GameBox(r.eye, dir, mins, maxs);
	r.spdA = Speed(client); r.spdV = Speed(r.target);
	r.flagsA = GetEntityFlags(client); r.flagsV = GetEntityFlags(r.target);
}

void Bounds(const float pos[3], float top, float mins[3], float maxs[3])
{
	for (int k = 0; k < 3; k++) {
		mins[k] = pos[k] + (k == 2 ? 0.0 : -16.0);
		maxs[k] = pos[k] + (k == 2 ? top : 16.0);
	}
}

float GameBox(const float eye[3], const float dir[3], const float mins[3], const float maxs[3])
{
	return RayBox(eye, dir, mins, maxs, view_as<float>({ 16.0, 16.0, 18.0 }));
}

float Speed(int client)
{
	float v[3];
	GetEntPropVector(client, Prop_Data, "m_vecVelocity", v);
	v[2] = 0.0;
	return GetVectorLength(v);
}

// any part of him in view: nearest point, middle, head or feet
bool InSight(const float eye[3], const float pos[3], const float mins[3], const float maxs[3])
{
	float p[3];
	for (int k = 0; k < 3; k++) p[k] = eye[k] < mins[k] ? mins[k] : eye[k] > maxs[k] ? maxs[k] : eye[k];
	if (Clear(eye, p)) return true;
	p[0] = pos[0]; p[1] = pos[1];
	if (Clear(eye, p)) return true;
	p[2] = maxs[2] - 4.0;
	if (Clear(eye, p)) return true;
	p[2] = mins[2] + 4.0;
	return Clear(eye, p);
}

// Why the game lost a stab the plugin gave back.
void SaveCause(const StabRec r, char[] out, int len)
{
	if (r.boxT < 0.0 || r.boxT > STAB_RANGE) strcopy(out, len, "reach");
	else if (r.wallT >= 0.0 && r.wallT <= r.boxT + 0.1) strcopy(out, len, "wall");
	else if (r.mateT >= 0.0 && r.mateT <= r.boxT + 0.1) strcopy(out, len, "teammate");
	else if (r.moved > 1.0) strcopy(out, len, "lag");
	else strcopy(out, len, "unknown");
}

// Why a stab stayed a miss. close_* = missed by a few units only: the ones to look at.
void MissCause(const StabRec r, char[] out, int len)
{
	if (!r.target) { out[0] = '\0'; return; }
	float reach = g_cvReach.FloatValue, over = r.reach - reach;
	bool on = r.aimOff <= BODY_SLACK;
	if (!r.clear) strcopy(out, len, "behind_wall");
	else if (on && over <= 0.0) strcopy(out, len, "unknown");
	else if (on) strcopy(out, len, over <= CLOSE_CALL ? "close_far" : "far");
	else if (over <= 0.0) strcopy(out, len, r.aimOff <= CLOSE_CALL ? "close_aim" : "aim");
	else strcopy(out, len, over <= CLOSE_CALL && r.aimOff <= CLOSE_CALL ? "close_both" : "far");
}

void LogPath(char[] path, int len)
{
	char month[8];
	FormatTime(month, sizeof(month), "%Y%m");
	BuildPath(Path_SM, path, len, "logs/kt_stabs_%s.csv", month);
}

void Who(int client, char[] out, int len)
{
	if (IsFakeClient(client) || !GetClientAuthId(client, AuthId_SteamID64, out, len)) strcopy(out, len, "BOT");
}

void Record(int client, const StabRec r, const char[] result, const char[] cause)
{
	if (!r.target || !IsClientInGame(r.target)) return;
	char path[PLATFORM_MAX_PATH], map[64], a[32], v[32];
	LogPath(path, sizeof(path));
	GetCurrentMap(map, sizeof(map));
	Who(client, a, sizeof(a));
	Who(r.target, v, sizeof(v));
	// unique over map changes and restarts
	int id = (GetTime() % 100000000) * 10 + (++g_StabId % 10);
	g_LastId[client] = id;
	g_LastAt[client] = GetGameTime();
	int ping = IsFakeClient(client) ? 0 : RoundToNearest(GetClientAvgLatency(client, NetFlow_Outgoing) * 1000.0);
	char line[512];
	FormatEx(line, sizeof(line), "%d,%d,%s,%s,%s,%s,%s,%d,%d,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%d", id, GetTime(), map, result, cause, a, v, ping, r.seenAgo, r.dist, r.aimOff, r.reach, r.boxT, r.boxNow, r.wallT, r.mateT, r.moved, r.clear);
	Format(line, sizeof(line), "%s,%.0f,%.0f,%d,%d,%d,%d,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.2f,%.0f", line, r.spdA, r.spdV, !(r.flagsA & FL_ONGROUND), !(r.flagsV & FL_ONGROUND), !!(r.flagsA & FL_DUCKING), !!(r.flagsV & FL_DUCKING), r.eye[0], r.eye[1], r.eye[2], r.ang[0], r.ang[1], r.pos[0], r.pos[1], r.pos[2], r.top);
	IoLine(path, "id,time,map,result,cause,attacker,victim,ping_ms,rewind_ticks,dist,aim_off,reach,box,box_now,wall,mate,victim_moved,in_sight,speed_a,speed_v,air_a,air_v,duck_a,duck_v,eye_x,eye_y,eye_z,pitch,yaw,victim_x,victim_y,victim_z,victim_h", line);
}

// "that one should have hit"
public Action Cmd_Ghost(int client, int args)
{
	if (!client) return Plugin_Handled;
	if (!g_LastId[client] || GetGameTime() - g_LastAt[client] > 20.0 || GetGameTime() < g_LastAt[client]) {
		ReplyToCommand(client, " \x04[KAYTOS]\x01 No stab near an enemy in the last 20 seconds.");
		return Plugin_Handled;
	}
	char path[PLATFORM_MAX_PATH], a[32];
	LogPath(path, sizeof(path));
	char line[96];
	Who(client, a, sizeof(a));
	FormatEx(line, sizeof(line), "%d,%d,,flag,,%s", g_LastId[client], GetTime(), a);
	IoLine(path, "", line);
	ReplyToCommand(client, " \x04[KAYTOS]\x01 Thanks, that stab is marked.");
	g_LastId[client] = 0;
	return Plugin_Handled;
}

public Action Cmd_ReportServer(int args)
{
	return Cmd_Report(0, args);
}

public Action Cmd_Report(int client, int args)
{
	char path[PLATFORM_MAX_PATH], line[512], p[6][64], key[48];
	LogPath(path, sizeof(path));
	File f = OpenFile(path, "r");
	if (f == null) { ReplyToCommand(client, "[kt_stab] nothing recorded this month yet"); return Plugin_Handled; }
	StringMap n = new StringMap();
	ArrayList keys = new ArrayList(ByteCountToCells(48));
	int total;
	while (f.ReadLine(line, sizeof(line))) {
		if (line[0] < '0' || line[0] > '9' || ExplodeString(line, ",", p, sizeof(p), sizeof(p[]), true) < 6) continue;
		FormatEx(key, sizeof(key), "%s%s%s", p[3], p[4][0] ? ": " : "", p[4]);
		int c;
		if (!n.GetValue(key, c)) keys.PushString(key);
		n.SetValue(key, c + 1);
		if (!StrEqual(p[3], "flag")) total++;
	}
	delete f;
	ReplyToCommand(client, "[kt_stab] %d stabs near an enemy this month", total);
	keys.Sort(Sort_Ascending, Sort_String);
	for (int i = 0; i < keys.Length; i++) {
		int c;
		keys.GetString(i, key, sizeof(key));
		n.GetValue(key, c);
		ReplyToCommand(client, "[kt_stab]   %s = %d", key, c);
	}
	delete n;
	delete keys;
	return Plugin_Handled;
}
