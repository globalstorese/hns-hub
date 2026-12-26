// KAYTOS Screen (CS:GO) - the big stadium screens on the arena editions show a player's POV.
//
// The map has func_monitor brushes named "kaytos_screen_*" (a cube with four sides under the knife arena) and an overview point_camera named
// "kaytos_cam_idle". Dead players and spectators aim at a screen and press E to pick a team and a
// player; the screen then shows that player's view, for them alone. Players alive in the round
// are never sent the screens, so they cannot see them.
//
// During a match (mix mode) the whole thing in the sky - screen cube, knife arena, knife island - is
// hidden from everybody on a team, dead or alive; only spectators see it. In the knife
// round and in warmup everybody sees it. The map's parts for this are named kaytos_cube,
// kaytos_knife and kaytos_island.
//
// How it is per viewer: every viewer who picked a player gets a point_camera of their own that the
// plugin moves to that player's eyes every tick, and the server only sends each client their own
// camera (or the overview camera), so their client renders that one onto the screen.

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>
#undef REQUIRE_PLUGIN
#include <kaytos_mix>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS Screen (CS:GO)",
	author = "KAYTOS",
	description = "Stadium screens that show a chosen player's POV to spectators",
	version = "1.3.0",
	url = "https://kaytos.xyz"
};

#define MAX_SCREENS 4
#define FL_EDICT_ALWAYS (1<<3)

int g_Screens[MAX_SCREENS];
float g_ScrMin[MAX_SCREENS][3];
float g_ScrMax[MAX_SCREENS][3];
int g_ScreenCount;
int g_IdleCam = INVALID_ENT_REFERENCE;
int g_Cam[MAXPLAYERS + 1] = {INVALID_ENT_REFERENCE, ...};   // this viewer's own camera
int g_Watch[MAXPLAYERS + 1];                                  // userid being watched, 0 = overview
int g_LastButtons[MAXPLAYERS + 1];
bool g_InMatch;                                               // a mix is being played right now
float g_ArenaZ = 99999.0;                                     // floor height of the knife arena
int g_SkyParts;                                               // how many sky parts were found
ConVar g_cvHide;
int g_CamOwner[2049];                                         // camera entity -> viewer client

public APLRes AskPluginLoad2(Handle self, bool late, char[] error, int len)
{
	__pl_kaytos_mix_SetNTVOptional();
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateTimer(1.0, T_Find, _, TIMER_FLAG_NO_MAPCHANGE);   // loaded in the middle of a map
	HookEvent("round_start", Ev_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_disconnect", Ev_Disconnect);
	RegConsoleCmd("sm_screen", Cmd_Screen, "Pick the player shown on the stadium screen");
	g_cvHide = CreateConVar("kt_sky_test", "0", "1 = treat the server as if a match is on, to check what players see. A real match always hides the sky parts and screens.", _, true, 0.0, true, 1.0);
	RegServerCmd("kt_screeninfo", Cmd_Info, "Show the stadium screens the plugin found");
}

public void OnMapStart()
{
	g_ScreenCount = 0;
	g_IdleCam = INVALID_ENT_REFERENCE;
	for (int i = 1; i <= MaxClients; i++) { g_Cam[i] = INVALID_ENT_REFERENCE; g_Watch[i] = 0; }
	CreateTimer(1.0, T_Find, _, TIMER_FLAG_NO_MAPCHANGE);
}

public void Ev_RoundStart(Event e, const char[] n, bool b)
{
	CreateTimer(0.5, T_Find, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action T_Find(Handle t)
{
	FindScreens();
	return Plugin_Stop;
}

void FindScreens()
{
	g_ScreenCount = 0;
	char tn[64];
	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "func_monitor")) != -1 && g_ScreenCount < MAX_SCREENS) {
		GetEntPropString(ent, Prop_Data, "m_iName", tn, sizeof(tn));
		if (StrContains(tn, "kaytos_screen") != 0) continue;
		float o[3], mn[3], mx[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", o);
		GetEntPropVector(ent, Prop_Send, "m_vecMins", mn);
		GetEntPropVector(ent, Prop_Send, "m_vecMaxs", mx);
		for (int k = 0; k < 3; k++) {
			g_ScrMin[g_ScreenCount][k] = o[k] + mn[k] - 8.0;
			g_ScrMax[g_ScreenCount][k] = o[k] + mx[k] + 8.0;
		}
		g_Screens[g_ScreenCount++] = EntIndexToEntRef(ent);
		SDKUnhook(ent, SDKHook_SetTransmit, Hook_ScreenTransmit);
		SDKHook(ent, SDKHook_SetTransmit, Hook_ScreenTransmit);
	}
	FindSky();
	ent = -1;
	while ((ent = FindEntityByClassname(ent, "point_camera")) != -1) {
		GetEntPropString(ent, Prop_Data, "m_iName", tn, sizeof(tn));
		if (!StrEqual(tn, "kaytos_cam_idle")) continue;
		g_IdleCam = EntIndexToEntRef(ent);
		g_CamOwner[ent] = 0;
		AcceptEntityInput(ent, "SetOn");
		WideBounds(ent);
		float o[3]; GetEntPropVector(ent, Prop_Data, "m_vecAbsOrigin", o);
		TeleportEntity(ent, o, NULL_VECTOR, NULL_VECTOR);
		SDKUnhook(ent, SDKHook_SetTransmit, Hook_CamTransmit);
		SDKHook(ent, SDKHook_SetTransmit, Hook_CamTransmit);
	}
}

void FindSky()
{
	char tn[64];
	g_SkyParts = 0;
	g_ArenaZ = 99999.0;
	int ent = -1;
	while ((ent = FindEntityByClassname(ent, "info_target")) != -1) {
		GetEntPropString(ent, Prop_Data, "m_iName", tn, sizeof(tn));
		if (!StrEqual(tn, "kaytos_knife_arena")) continue;
		float o[3];
		GetEntPropVector(ent, Prop_Data, "m_vecOrigin", o);
		g_ArenaZ = o[2];
	}
	static const char classes[][] = { "func_brush", "func_illusionary" };
	for (int c = 0; c < sizeof(classes); c++) {
		ent = -1;
		while ((ent = FindEntityByClassname(ent, classes[c])) != -1) {
			GetEntPropString(ent, Prop_Data, "m_iName", tn, sizeof(tn));
			if (!StrEqual(tn, "kaytos_cube") && !StrEqual(tn, "kaytos_knife") && !StrEqual(tn, "kaytos_island")) continue;
			SDKUnhook(ent, SDKHook_SetTransmit, Hook_SkyTransmit);
			SDKHook(ent, SDKHook_SetTransmit, Hook_SkyTransmit);
			g_SkyParts++;
		}
	}
}

// screen cube and knife arena: hidden from the teams while a match is on
public Action Hook_SkyTransmit(int ent, int client)
{
	if (!g_InMatch || client < 1 || client > MaxClients || IsViewer(client)) return Plugin_Continue;
	float o[3];
	GetClientAbsOrigin(client, o);
	return o[2] > g_ArenaZ - 128.0 ? Plugin_Continue : Plugin_Handled;      // still standing up there: keep the floor under him
}

bool MatchOn()
{
	if (GetFeatureStatus(FeatureType_Native, "KMix_GetMode") != FeatureStatus_Available) return false;
	return KMix_GetMode() == KMODE_MIX;
}

// Who may see the screens (and use their menu). In a match only real spectators: a dead player still
// plays for his team and could call out what an enemy sees. Outside a match the dead may look too.
bool IsViewer(int client)
{
	if (!IsClientInGame(client)) return false;
	if (GetClientTeam(client) <= CS_TEAM_SPECTATOR) return true;
	return !g_InMatch && !IsPlayerAlive(client);
}

// screens: only for the dead and spectators
public Action Hook_ScreenTransmit(int ent, int client)
{
	SetEdictFlags(ent, GetEdictFlags(ent) & ~FL_EDICT_ALWAYS);
	return IsViewer(client) ? Plugin_Continue : Plugin_Handled;
}

// cameras: each client gets only their own camera, or the overview one if they picked nobody
public Action Hook_CamTransmit(int ent, int client)
{
	SetEdictFlags(ent, GetEdictFlags(ent) & ~FL_EDICT_ALWAYS);
	if (!IsViewer(client)) return Plugin_Handled;
	int owner = g_CamOwner[ent];
	if (owner == 0) return (g_Watch[client] == 0 || EntRefToEntIndex(g_Cam[client]) == INVALID_ENT_REFERENCE) ? Plugin_Continue : Plugin_Handled;
	return owner == client ? Plugin_Continue : Plugin_Handled;
}

// Active cameras are flagged "always send", which skips the transmit hook, so everybody would get
// everybody's camera. Drop the flag, and give the camera map-sized bounds so it still counts as
// visible to its viewer wherever the watched player goes.
void FixCam(int cam)
{
	SetEdictFlags(cam, GetEdictFlags(cam) & ~FL_EDICT_ALWAYS);
}

void WideBounds(int cam)
{
	SetEntPropVector(cam, Prop_Send, "m_vecSpecifiedSurroundingMins", view_as<float>({-4096.0, -4096.0, -4096.0}));
	SetEntPropVector(cam, Prop_Send, "m_vecSpecifiedSurroundingMaxs", view_as<float>({4096.0, 4096.0, 4096.0}));
	SetEntProp(cam, Prop_Send, "m_nSurroundType", 3);          // USE_SPECIFIED_BOUNDS
}

int EnsureCam(int client)
{
	int cam = EntRefToEntIndex(g_Cam[client]);
	if (cam != INVALID_ENT_REFERENCE) return cam;
	cam = CreateEntityByName("point_camera");
	if (cam == -1) return -1;
	char tn[32];
	Format(tn, sizeof(tn), "kaytos_cam_%d", client);
	DispatchKeyValue(cam, "targetname", tn);
	DispatchKeyValue(cam, "FOV", "106");           // what a 16:9 player sees
	DispatchKeyValue(cam, "UseScreenAspectRatio", "1");
	DispatchKeyValue(cam, "spawnflags", "0");
	DispatchSpawn(cam);
	AcceptEntityInput(cam, "SetOn");
	WideBounds(cam);
	g_CamOwner[cam] = client;
	SDKHook(cam, SDKHook_SetTransmit, Hook_CamTransmit);
	g_Cam[client] = EntIndexToEntRef(cam);
	return cam;
}

void DropCam(int client)
{
	int cam = EntRefToEntIndex(g_Cam[client]);
	if (cam != INVALID_ENT_REFERENCE) { g_CamOwner[cam] = 0; AcceptEntityInput(cam, "Kill"); }
	g_Cam[client] = INVALID_ENT_REFERENCE;
	g_Watch[client] = 0;
}

public void Ev_Disconnect(Event e, const char[] n, bool b)
{
	int client = GetClientOfUserId(e.GetInt("userid"));
	if (client > 0) DropCam(client);
	int uid = e.GetInt("userid");
	for (int i = 1; i <= MaxClients; i++) if (g_Watch[i] == uid) DropCam(i);
}

public void OnClientDisconnect(int client) { DropCam(client); }

// move every viewer's camera to the eyes of the player they watch
public void OnGameFrame()
{
	g_InMatch = MatchOn() || g_cvHide.BoolValue;
	int idle = EntRefToEntIndex(g_IdleCam);
	if (idle != INVALID_ENT_REFERENCE) FixCam(idle);
	for (int s = 0; s < g_ScreenCount; s++) {
		int scr = EntRefToEntIndex(g_Screens[s]);
		if (scr != INVALID_ENT_REFERENCE) FixCam(scr);
	}
	for (int i = 1; i <= MaxClients; i++) {
		if (g_Watch[i] == 0) continue;
		if (!IsViewer(i)) { DropCam(i); continue; }
		int cam = EntRefToEntIndex(g_Cam[i]);
		if (cam == INVALID_ENT_REFERENCE) continue;
		FixCam(cam);
		int t = GetClientOfUserId(g_Watch[i]);
		if (t <= 0 || !IsClientInGame(t) || !IsPlayerAlive(t)) continue;   // keeps the last view
		float eye[3], ang[3], fwd[3];
		GetClientEyePosition(t, eye);
		GetClientEyeAngles(t, ang);
		GetAngleVectors(ang, fwd, NULL_VECTOR, NULL_VECTOR);
		for (int k = 0; k < 3; k++) eye[k] += fwd[k] * 10.0;   // just in front of their face
		TeleportEntity(cam, eye, ang, NULL_VECTOR);
	}
}

// aim at a screen and press E
public Action OnPlayerRunCmd(int client, int &buttons)
{
	int pressed = buttons & ~g_LastButtons[client];
	g_LastButtons[client] = buttons;
	if (!(pressed & IN_USE) || g_ScreenCount == 0 || !IsViewer(client)) return Plugin_Continue;
	if (AimingAtScreen(client)) TeamMenu(client);
	return Plugin_Continue;
}

bool AimingAtScreen(int client)
{
	float o[3], ang[3], d[3];
	GetClientEyePosition(client, o);
	GetClientEyeAngles(client, ang);
	GetAngleVectors(ang, d, NULL_VECTOR, NULL_VECTOR);
	for (int s = 0; s < g_ScreenCount; s++) {
		if (EntRefToEntIndex(g_Screens[s]) == INVALID_ENT_REFERENCE) continue;
		float tmin = 0.0, tmax = 6000.0;           // slab test: ray against the screen's box
		bool hit = true;
		for (int k = 0; k < 3 && hit; k++) {
			if (FloatAbs(d[k]) < 0.0001) {
				if (o[k] < g_ScrMin[s][k] || o[k] > g_ScrMax[s][k]) hit = false;
				continue;
			}
			float t1 = (g_ScrMin[s][k] - o[k]) / d[k], t2 = (g_ScrMax[s][k] - o[k]) / d[k];
			if (t1 > t2) { float x = t1; t1 = t2; t2 = x; }
			if (t1 > tmin) tmin = t1;
			if (t2 < tmax) tmax = t2;
			if (tmin > tmax) hit = false;
		}
		if (hit) return true;
	}
	return false;
}

public Action Cmd_Info(int args)
{
	if (g_ScreenCount == 0) FindScreens();
	PrintToServer("[kt_screen] screens %d, overview camera %s", g_ScreenCount, EntRefToEntIndex(g_IdleCam) != INVALID_ENT_REFERENCE ? "found" : "missing");
	PrintToServer("[kt_screen] sky parts %d, arena floor %.0f, match %s", g_SkyParts, g_ArenaZ, g_InMatch ? "on: spectators only" : "off: visible to all");
	for (int i = 1; i <= MaxClients; i++)
		if (IsClientInGame(i)) PrintToServer("[kt_screen] %N: %s, arena %s, screens %s", i, IsPlayerAlive(i) ? "alive" : "dead/spectator",
			Hook_SkyTransmit(0, i) == Plugin_Continue ? "visible" : "hidden", IsViewer(i) ? "visible" : "hidden");
	for (int s = 0; s < g_ScreenCount; s++)
		PrintToServer("[kt_screen] screen %d box %.0f %.0f %.0f .. %.0f %.0f %.0f", s, g_ScrMin[s][0], g_ScrMin[s][1], g_ScrMin[s][2], g_ScrMax[s][0], g_ScrMax[s][1], g_ScrMax[s][2]);
	return Plugin_Handled;
}

public Action Cmd_Screen(int client, int args)
{
	if (client > 0 && IsViewer(client)) TeamMenu(client);
	else if (client > 0) PrintToChat(client, " \x04[KAYTOS]\x01 The screen is for spectators only during a match.");
	return Plugin_Handled;
}

void TeamMenu(int client)
{
	Menu m = new Menu(H_Team);
	m.SetTitle("Stadium screen - pick a team");
	m.AddItem("2", "Terrorists");
	m.AddItem("3", "Counter-Terrorists");
	m.AddItem("0", "Overview (whole map)");
	m.Display(client, 20);
}

public int H_Team(Menu m, MenuAction a, int client, int item)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Select && IsViewer(client)) {
		char info[4];
		m.GetItem(item, info, sizeof(info));
		int team = StringToInt(info);
		if (team == 0) { DropCam(client); PrintToChat(client, " \x04[KAYTOS]\x01 Screen: overview."); }
		else PlayerMenu(client, team);
	}
	return 0;
}

void PlayerMenu(int client, int team)
{
	Menu m = new Menu(H_Player);
	m.SetTitle(team == CS_TEAM_T ? "Stadium screen - Terrorists" : "Stadium screen - Counter-Terrorists");
	char uid[12], name[MAX_NAME_LENGTH];
	int n = 0;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || GetClientTeam(i) != team) continue;
		IntToString(GetClientUserId(i), uid, sizeof(uid));
		GetClientName(i, name, sizeof(name));
		m.AddItem(uid, name, IsPlayerAlive(i) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
		n++;
	}
	if (n == 0) m.AddItem("", "(nobody on this team)", ITEMDRAW_DISABLED);
	m.ExitBackButton = true;
	m.Display(client, 20);
}

public int H_Player(Menu m, MenuAction a, int client, int item)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Cancel && item == MenuCancel_ExitBack) TeamMenu(client);
	else if (a == MenuAction_Select && IsViewer(client)) {
		char info[12];
		m.GetItem(item, info, sizeof(info));
		int t = GetClientOfUserId(StringToInt(info));
		if (t <= 0) return 0;
		if (EnsureCam(client) == -1) return 0;
		g_Watch[client] = StringToInt(info);
		PrintToChat(client, " \x04[KAYTOS]\x01 Screen now shows \x03%N\x01.", t);
	}
	return 0;
}
