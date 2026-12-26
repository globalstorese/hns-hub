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

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS Stab (CS:GO)",
	author = "KAYTOS",
	description = "Stabs that should hit do hit",
	version = "1.0.0",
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
int g_Stabs, g_GameHits, g_Saved;

ConVar g_cvOn, g_cvReach, g_cvDebug, g_cvFfa;

public void OnPluginStart()
{
	g_cvOn = CreateConVar("kt_stab_fix", "1", "Give stabs that should have hit their hit (0 = plain CS:GO)", _, true, 0.0, true, 1.0);
	g_cvReach = CreateConVar("kt_stab_reach", "48", "How far from your eyes an enemy you aim at can be stabbed (a CS:GO stab reaches 48 face to face)", _, true, 32.0, true, 64.0);
	g_cvDebug = CreateConVar("kt_stab_debug", "0", "1 = tell the attacker in chat when a ghost stab was turned into a hit", _, true, 0.0, true, 1.0);
	g_cvFfa = FindConVar("mp_teammates_are_enemies");
	RegServerCmd("kt_stabinfo", Cmd_Info, "How many stabs hit, and how many ghost stabs were saved");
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
	SDKHook(client, SDKHook_TraceAttack, Hook_TraceAttack);
	SDKHook(client, SDKHook_OnTakeDamage, Hook_TakeDamage);
}

public Action Hook_TraceAttack(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &ammotype, int hitbox, int hitgroup)
{
	if (attacker > 0 && attacker <= MaxClients && attacker != victim && IsEnemy(attacker, victim)) g_HitSomeone[attacker] = true;
	return Plugin_Continue;
}

public Action Hook_TakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (attacker > 0 && attacker <= MaxClients && attacker != victim && IsEnemy(attacker, victim)) g_HitSomeone[attacker] = true;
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
	g_NextBefore[client] = -1.0;
	if (!IsPlayerAlive(client)) return Plugin_Continue;
	int w = KnifeInHand(client);
	if (w != -1) g_NextBefore[client] = GetEntPropFloat(w, Prop_Send, "m_flNextSecondaryAttack");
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
	if (g_HitSomeone[client]) { g_GameHits++; return; }
	if (!g_cvOn.BoolValue) return;

	float dir[3], ang[3];
	int victim = FindVictim(client, tickcount, dir);
	if (!victim) return;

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
	if (!IsClientInGame(victim) || (IsPlayerAlive(victim) && GetClientHealth(victim) >= hp)) return;       // the mode did not allow it
	g_Saved++;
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
