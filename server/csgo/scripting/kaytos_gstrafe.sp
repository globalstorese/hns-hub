// KAYTOS Gstrafe (CS:GO) - CS 1.6 ground strafe and stand-up ground strafe (SGS).
//
// In 1.6 (ReGameDLL pm_shared.cpp, PM_Duck / PM_UnDuck) a crouch on the ground takes 0.4 s, and only
// then the body really is crouched. Letting go earlier still runs the "stand up" code, which lifts the
// player 18 units. That happens before friction, so the frame costs no speed, and it is not a jump, so
// no stamina and no speed cap. In the air a crouch is instant, and letting go on the ground after
// landing crouched stands up at once: the first half of an SGS.
//
// This plugin runs those rules next to CS:GO's own crouch, on the state before each command:
//   duck tap shorter than kt_gs_window on the ground -> 18 units up, airborne in the same tick
//   landed crouched, then let go                     -> standing at once instead of CS:GO's slow rise
// and makes the numbers fit CS:GO: a landing tick costs what a 1.6 frame at 100 fps costs
// (kt_gs_loss), for a few ticks only, so nobody slides; crouching never gets slower from tapping.
// Other players keep seeing the running legs while you hop, like in 1.6 (kt_gs_anim).

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS Gstrafe (CS:GO)",
	author = "KAYTOS",
	description = "CS 1.6 ground strafe and SGS",
	version = "0.11.0",
	url = "https://kaytos.xyz"
};

#define RISE 18.0
#define DUCK_SPEED 8.0       // CS:GO's own fresh crouch speed, before it punishes tapping
#define AIR_EXTRA 9.0        // an air crouch lifts the feet 18 units in 1.6, 9 in CS:GO: the rest
#define FRAME 0.01           // one 1.6 frame at 100 fps
#define GROUND_TIME 0.0625    // seconds on the ground at the 1.6 price, then normal friction again
#define TUNED_TICK 0.015625   // kt_gs_loss was tuned on 64 tick

ConVar g_cvOn, g_cvWindow, g_cvLoss, g_cvAnim, g_cvAirAccel;
float g_VelBefore[MAXPLAYERS + 1][3], g_YawBefore[MAXPLAYERS + 1], g_FrameTime[MAXPLAYERS + 1], g_PressAt[MAXPLAYERS + 1];
bool g_InDuck[MAXPLAYERS + 1];        // 1.6 bInDuck: crouch started on the ground, not finished
bool g_Ducked[MAXPLAYERS + 1];        // 1.6 FL_DUCKING
float g_DuckAt[MAXPLAYERS + 1];
bool g_Held[MAXPLAYERS + 1];
bool g_WasGround[MAXPLAYERS + 1];
int g_GroundTicks[MAXPLAYERS + 1];
int g_MaxGround = 4;                  // GROUND_TIME in ticks: 4 on 64 tick, 8 on 128
bool g_LandDuck[MAXPLAYERS + 1];       // landed crouched: an SGS costs two full frames, like in 1.6
float g_LossScale = 1.0;              // what a second, third... tick on the ground costs next to 64 tick
float g_ChainUntil[MAXPLAYERS + 1];   // gstrafing right now
bool g_Hop[MAXPLAYERS + 1];           // in the air because of a tap, not a jump
bool g_Popped[MAXPLAYERS + 1];
float g_SpeedBefore[MAXPLAYERS + 1];
bool g_FakeGround[MAXPLAYERS + 1];
int g_Pops[MAXPLAYERS + 1];
bool g_Lifted[MAXPLAYERS + 1];        // the extra 9 units are in
bool g_NativeDucked[MAXPLAYERS + 1];
ConVar g_cvBetween;
float g_BetweenDefault = 0.4;

bool g_ByNative[MAXPLAYERS + 1];

public APLRes AskPluginLoad2(Handle self, bool late, char[] err, int len)
{
	RegPluginLibrary("kaytos_gstrafe");
	CreateNative("KGs_On", Native_On);
	CreateNative("KGs_Run", Native_Run);
	return APLRes_Success;
}

public any Native_On(Handle plugin, int n) { return g_cvOn != null && g_cvOn.BoolValue; }

// KGs_Run(client, &buttons): the gstrafe rules for this command, called by the plugin that steers a bot
public any Native_Run(Handle plugin, int n)
{
	int client = GetNativeCell(1), buttons = GetNativeCellRef(2);
	g_ByNative[client] = true;
	Rules(client, buttons);
	SetNativeCellRef(2, buttons);
	return 0;
}

public void OnPluginStart()
{
	g_MaxGround = RoundToNearest(GROUND_TIME / GetTickInterval());
	g_LossScale = GetTickInterval() / TUNED_TICK;
	if (g_LossScale > 1.0) g_LossScale = 1.0;
	g_cvOn = CreateConVar("kt_gstrafe", "1", "1 = CS 1.6 ground strafe and SGS", _, true, 0.0, true, 1.0);
	g_cvWindow = CreateConVar("kt_gs_window", "0.4", "Seconds a duck may be held and still count as a tap (1.6: 0.4)", _, true, 0.05, true, 1.0);
	g_cvLoss = CreateConVar("kt_gs_loss", "0.04", "Speed lost per tick on the ground while gstrafing (1.6 at 100 fps: 0.04), first tick; the next ones follow the tick rate", _, true, 0.0, true, 0.2);
	g_cvAnim = CreateConVar("kt_gs_anim", "1", "1 = others see running legs during a gstrafe hop, not the falling pose", _, true, 0.0, true, 1.0);
	// CS:GO ignores a new duck for 0.4 s after the last one; 1.6 does not. Clients follow this setting.
	g_cvAirAccel = FindConVar("sv_airaccelerate");
	g_cvBetween = FindConVar("sv_timebetweenducks");
	if (g_cvBetween != null) g_BetweenDefault = g_cvBetween.FloatValue;
	g_cvOn.AddChangeHook(OnSwitch);
	OnSwitch(g_cvOn, "", "");
	RegAdminCmd("sm_gs", Cmd_Toggle, ADMFLAG_GENERIC, "Turn CS 1.6 ground strafe on or off");
	RegServerCmd("kt_gsinfo", Cmd_Info, "Ground strafe state and hops per player");
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) OnClientPutInServer(i);
}

public void OnSwitch(ConVar cv, const char[] old, const char[] now)
{
	if (g_cvBetween != null) g_cvBetween.FloatValue = g_cvOn.BoolValue ? 0.0 : g_BetweenDefault;
	for (int i = 1; i <= MaxClients; i++) Reset(i);
}

public void OnConfigsExecuted()
{
	OnSwitch(g_cvOn, "", "");
}

public void OnPluginEnd()
{
	if (g_cvBetween != null) g_cvBetween.FloatValue = g_BetweenDefault;
}

public void OnClientPutInServer(int client)
{
	Reset(client);
	g_Pops[client] = 0;
	g_ByNative[client] = false;
	SDKHook(client, SDKHook_PostThink, Hook_PostThink);
	SDKHook(client, SDKHook_PostThinkPost, Hook_PostThinkPost);
}

void Reset(int client)
{
	g_InDuck[client] = g_Ducked[client] = g_Held[client] = g_Hop[client] = g_Popped[client] = g_FakeGround[client] = g_Lifted[client] = false;
	g_WasGround[client] = true;
	g_GroundTicks[client] = 0;
	g_ChainUntil[client] = 0.0;
}

public Action Cmd_Toggle(int client, int args)
{
	g_cvOn.BoolValue = !g_cvOn.BoolValue;
	PrintToChatAll(" \x04[KAYTOS]\x01 1.6 gstrafe is now \x03%s\x01.", g_cvOn.BoolValue ? "ON" : "OFF");
	if (!client) PrintToServer("[kt_gs] %s", g_cvOn.BoolValue ? "on" : "off");
	return Plugin_Handled;
}

public Action Cmd_Info(int args)
{
	PrintToServer("[kt_gs] %s", g_cvOn.BoolValue ? "on" : "off");
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && g_Pops[i]) PrintToServer("[kt_gs]   %N: %d hops", i, g_Pops[i]);
	return Plugin_Handled;
}

bool CanMove(int client)
{
	return IsPlayerAlive(client) && GetEntityMoveType(client) == MOVETYPE_WALK && GetEntProp(client, Prop_Data, "m_nWaterLevel") < 2
		&& !(GetEntityFlags(client) & (FL_FROZEN | FL_ATCONTROLS));
}

float Speed2D(int client, float v[3])
{
	GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", v);
	return SquareRoot(v[0] * v[0] + v[1] * v[1]);
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (g_ByNative[client]) return Plugin_Continue;
	return Rules(client, buttons);
}

Action Rules(int client, int &buttons)
{
	g_Popped[client] = false;
	if (!g_cvOn.BoolValue) return Plugin_Continue;
	if (!CanMove(client)) { Reset(client); return Plugin_Continue; }

	float now = GetGameTime(), v[3];
	bool ground = !!(GetEntityFlags(client) & FL_ONGROUND);
	bool held = !!(buttons & IN_DUCK), pressed = held && !g_Held[client], released = !held && g_Held[client];
	g_Held[client] = held;
	if (pressed) g_PressAt[client] = now;
	g_SpeedBefore[client] = Speed2D(client, v);
	g_VelBefore[client] = v;
	if (ground) { g_GroundTicks[client]++; g_Hop[client] = g_Lifted[client] = false; }
	else g_GroundTicks[client] = 0;
	if (g_GroundTicks[client] <= 1) g_LandDuck[client] = g_Ducked[client];

	// tapping must not make the crouch slower and slower
	if (held || GetEntPropFloat(client, Prop_Send, "m_flDuckAmount") > 0.0) SetEntPropFloat(client, Prop_Send, "m_flDuckSpeed", DUCK_SPEED);

	if (pressed && !g_Ducked[client]) { g_InDuck[client] = true; g_DuckAt[client] = now; }
	if (held && g_InDuck[client] && (!ground || now - g_DuckAt[client] >= g_cvWindow.FloatValue)) {
		g_InDuck[client] = false;
		g_Ducked[client] = true;
	}
	if (released || !held) {
		bool jump = !!(buttons & IN_JUMP);
		if (g_InDuck[client] && ground && !jump) Pop(client, v);
		else if (g_Ducked[client] && ground && g_GroundTicks[client] <= g_MaxGround * 2) {
			StandUp(client);
			g_ChainUntil[client] = now + 0.6;
		}
		g_InDuck[client] = false;
		g_Ducked[client] = false;
	}
	g_WasGround[client] = ground;
	g_NativeDucked[client] = !!GetEntProp(client, Prop_Send, "m_bDucked");
	// 1.6 has no room to stand up in the air closer than 18 units to the floor: stay crouched and land
	if (!held && !g_Popped[client] && !ground && g_Lifted[client] && g_NativeDucked[client] && FloorBelow(client, RISE) < RISE) {
		buttons |= IN_DUCK;
		g_Ducked[client] = true;
		g_Held[client] = true;        // letting go counts once he has landed
		return Plugin_Changed;
	}
	return Plugin_Continue;
}

float FloorBelow(int client, float dist)
{
	float at[3], to[3];
	GetEntPropVector(client, Prop_Data, "m_vecAbsOrigin", at);
	to = at; to[2] -= dist;
	TR_TraceHullFilter(at, to, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 36.0 }), MASK_PLAYERSOLID, Filter_NotMe, client);
	return TR_GetFraction() * dist;
}

// moves the feet by "by" units if the crouched body fits there
bool Shift(int client, float by, float height)
{
	float at[3], to[3], maxs[3] = { 16.0, 16.0, 0.0 };
	GetEntPropVector(client, Prop_Data, "m_vecAbsOrigin", at);
	to = at; to[2] += by;
	maxs[2] = height;
	TR_TraceHullFilter(at, to, view_as<float>({ -16.0, -16.0, 0.0 }), maxs, MASK_PLAYERSOLID, Filter_NotMe, client);
	if (TR_DidHit()) {
		if (by > 0.0 || TR_StartSolid()) return false;
		TR_GetEndPosition(to);               // standing up just above the floor: feet on it
	}
	SetEntPropVector(client, Prop_Data, "m_vecAbsOrigin", to);
	SetEntPropVector(client, Prop_Send, "m_vecOrigin", to);
	return true;
}

// origin += 18, in the air before friction runs
void Pop(int client, float v[3])
{
	float at[3], mins[3], maxs[3];
	GetEntPropVector(client, Prop_Data, "m_vecAbsOrigin", at);
	at[2] += RISE;
	mins = view_as<float>({ -16.0, -16.0, 0.0 });
	maxs = view_as<float>({ 16.0, 16.0, 72.0 });
	TR_TraceHullFilter(at, at, mins, maxs, MASK_PLAYERSOLID, Filter_NotMe, client);
	if (TR_StartSolid()) return;           // no room above, like 1.6
	StandUp(client);
	SetEntPropVector(client, Prop_Data, "m_vecAbsOrigin", at);
	SetEntPropVector(client, Prop_Send, "m_vecOrigin", at);
	SetEntPropEnt(client, Prop_Send, "m_hGroundEntity", -1);
	SetEntityFlags(client, GetEntityFlags(client) & ~FL_ONGROUND);
	v[2] = 0.0;
	SetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", v);
	g_Popped[client] = g_Hop[client] = true;
	g_ChainUntil[client] = GetGameTime() + 0.6;
	g_GroundTicks[client] = 0;
	g_Pops[client]++;
}

// standing in this very tick
void StandUp(int client)
{
	SetEntProp(client, Prop_Send, "m_bDucked", 0);
	SetEntProp(client, Prop_Send, "m_bDucking", 0);
	SetEntPropFloat(client, Prop_Send, "m_flDuckAmount", 0.0);
	SetEntityFlags(client, GetEntityFlags(client) & ~FL_DUCKING);
}

public bool Filter_NotMe(int ent, int mask, int me)
{
	return ent != me && (ent == 0 || ent > MaxClients);
}

public void OnPlayerRunCmdPost(int client, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2])
{
	if (!g_cvOn.BoolValue || !IsPlayerAlive(client)) return;
	float turned = g_YawBefore[client];
	g_YawBefore[client] = angles[1];
	// crouching in the air during a hop: same height as in 1.6
	if (g_Hop[client] && !(GetEntityFlags(client) & FL_ONGROUND)) {
		AirFrames(client, turned, angles[1], vel, !!(buttons & IN_DUCK));
		bool ducked = !!GetEntProp(client, Prop_Send, "m_bDucked");
		if (ducked && !g_NativeDucked[client] && !g_Lifted[client]) g_Lifted[client] = Shift(client, AIR_EXTRA, 54.0);
		else if (!ducked && g_NativeDucked[client] && g_Lifted[client]) { Shift(client, -AIR_EXTRA, 72.0); g_Lifted[client] = false; }
	}
	if (g_Popped[client]) return;
	// only the first few ticks after a hop, or while a tap is under way
	bool tapping = g_InDuck[client] && GetGameTime() - g_DuckAt[client] < GROUND_TIME;
	// CS:GO can land and brake inside one tick, 1.6 brakes from the next frame on
	bool touched = g_WasGround[client] || (GetEntityFlags(client) & FL_ONGROUND);
	if (!touched || (GetGameTime() > g_ChainUntil[client] && !tapping)) return;
	// a messy scroll that needs a few ticks more brakes like in 1.6 (friction 4), not like in CS:GO
	bool late = g_GroundTicks[client] > g_MaxGround && !tapping;
	if (late && GetGameTime() - g_PressAt[client] > 0.1) return;
	float loss = !g_WasGround[client] ? 0.0 : late ? 4.0 * GetTickInterval() : g_GroundTicks[client] > (g_LandDuck[client] ? 2 : 1) ? g_cvLoss.FloatValue * g_LossScale : g_cvLoss.FloatValue;    // landing itself is free in 1.6
	float v[3], before = g_SpeedBefore[client], after = Speed2D(client, v), want = before * (1.0 - loss);
	if (after < 1.0 || after >= want) return;
	// someone who steers against his own movement wants to stop
	float yaw = angles[1] * 0.0174533, x = Cosine(yaw) * vel[0] + Sine(yaw) * vel[1], y = Sine(yaw) * vel[0] - Cosine(yaw) * vel[1];
	float len = SquareRoot(x * x + y * y);
	if (len > 1.0 && (x * v[0] + y * v[1]) / (len * after) < -0.3) return;
	// CS:GO also cuts anyone who lands crouched down to crouch speed at once. Only a wall may do that here.
	if (after < want * 0.6 && HitWall(client)) return;
	v[0] *= want / after;
	v[1] *= want / after;
	SetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", v);
}

// Air strafing the way 1.6 does it: one step per 10 ms, with the mouse somewhere between the last two
// commands, instead of one step per tick. Only during a gstrafe hop, bunny hopping is not touched.
void AirFrames(int client, float yawFrom, float yawTo, const float vel[3], bool duck)
{
	float v[3], now[3], turn = yawTo - yawFrom, tick = GetTickInterval();
	Speed2D(client, now);
	while (turn > 180.0) turn -= 360.0;
	while (turn < -180.0) turn += 360.0;
	g_FrameTime[client] += tick;
	int frames = RoundToFloor(g_FrameTime[client] / FRAME);
	g_FrameTime[client] -= frames * FRAME;
	float move = SquareRoot(vel[0] * vel[0] + vel[1] * vel[1]);
	if (move < 1.0 || FloatAbs(turn) > 45.0) return;
	v = g_VelBefore[client];
	// a push, a boost or a wall changed the speed in this tick: leave it to the game
	float dx = now[0] - v[0], dy = now[1] - v[1];
	if (dx * dx + dy * dy > 3600.0 || HitWall(client)) return;
	float wish = move > 250.0 ? 250.0 : move;
	if (duck) wish *= 0.333;
	float cap = wish > 30.0 ? 30.0 : wish, accel = g_cvAirAccel.FloatValue * FRAME * wish;
	for (int i = 1; i <= frames; i++) {
		float yaw = (yawFrom + turn * i / frames) * 0.0174533, c = Cosine(yaw), s = Sine(yaw);
		float x = (c * vel[0] + s * vel[1]) / move, y = (s * vel[0] - c * vel[1]) / move;
		float add = cap - (v[0] * x + v[1] * y);
		if (add <= 0.0) continue;
		if (add > accel) add = accel;
		v[0] += x * add;
		v[1] += y * add;
	}
	now[0] = v[0];
	now[1] = v[1];
	SetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", now);
}

bool HitWall(int client)
{
	float at[3], to[3], len = SquareRoot(g_VelBefore[client][0] * g_VelBefore[client][0] + g_VelBefore[client][1] * g_VelBefore[client][1]);
	if (len < 1.0) return false;
	GetEntPropVector(client, Prop_Data, "m_vecAbsOrigin", at);
	at[2] += 1.0;
	to = at;
	for (int k = 0; k < 2; k++) to[k] += g_VelBefore[client][k] / len * 2.0;
	TR_TraceHullFilter(at, to, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 52.0 }), MASK_PLAYERSOLID, Filter_NotMe, client);
	return TR_DidHit();
}

// CS:GO picks the falling pose from the on-ground flag; 1.6 only shows a jump after a real jump
public void Hook_PostThink(int client)
{
	g_FakeGround[client] = false;
	if (!g_cvOn.BoolValue || !g_cvAnim.BoolValue || !g_Hop[client] || !IsPlayerAlive(client)) return;
	int f = GetEntityFlags(client);
	if (f & FL_ONGROUND) return;
	SetEntityFlags(client, f | FL_ONGROUND);
	g_FakeGround[client] = true;
}

public void Hook_PostThinkPost(int client)
{
	if (!g_FakeGround[client]) return;
	g_FakeGround[client] = false;
	SetEntityFlags(client, GetEntityFlags(client) & ~FL_ONGROUND);
}
