// KAYTOS shirts (CS:GO): everybody wears the KAYTOS shirt, CT blue and T red, with the logo on the back.
//
// Two models of our own (the game's plain hoodie body with our picture on it; same hitboxes as a normal T).
// Players download them from the FastDL when they join (about 6 MB). A model or picture that changes gets a
// new version in its name (_v2), because a player who has a file of that name does not download it again.
// Built with tools/shirts/. kt_shirts 0 = the normal models again from the next spawn.

#include <sourcemod>
#include <sdktools>
#include <cstrike>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS Shirts (CS:GO)", author = "KAYTOS", description = "Blue KAYTOS shirts for CT, red for T", version = "1.1.0", url = "https://kaytos.xyz"
};

#define MODEL_CT "models/player/custom_player/kaytos/kaytos_ct_v1.mdl"
#define MODEL_T "models/player/custom_player/kaytos/kaytos_t_v1.mdl"

char g_Files[][] = {
	"models/player/custom_player/kaytos/kaytos_ct_v1.mdl", "models/player/custom_player/kaytos/kaytos_ct_v1.vvd",
	"models/player/custom_player/kaytos/kaytos_ct_v1.dx90.vtx", "models/player/custom_player/kaytos/kaytos_ct_v1.phy",
	"models/player/custom_player/kaytos/kaytos_t_v1.mdl", "models/player/custom_player/kaytos/kaytos_t_v1.vvd",
	"models/player/custom_player/kaytos/kaytos_t_v1.dx90.vtx", "models/player/custom_player/kaytos/kaytos_t_v1.phy",
	"materials/models/player/kaytos/shirt_ct_v1.vmt", "materials/models/player/kaytos/shirt_ct_v1.vtf",
	"materials/models/player/kaytos/shirt_t_v1.vmt", "materials/models/player/kaytos/shirt_t_v1.vtf",
	"materials/models/player/kaytos/pants_v1.vmt", "materials/models/player/kaytos/pants_v1.vtf",
	"materials/models/player/kaytos/shirt_masks1_v1.vtf", "materials/models/player/kaytos/shirt_masks2_v1.vtf"
};

ConVar g_cvOn;
bool g_Ready;

public void OnPluginStart()
{
	g_cvOn = CreateConVar("kt_shirts", "1", "KAYTOS shirts: CT blue, T red", _, true, 0.0, true, 1.0);
	HookEvent("player_spawn", Event_Spawn);
	RegServerCmd("kt_shirts_info", Cmd_Info, "Who wears what");
	CreateTimer(0.25, Timer_Follow, _, TIMER_REPEAT);
}

// teams also change without a spawn (the CT who stabs becomes T, teams swap at the end of a round): the shirt follows
public Action Timer_Follow(Handle t)
{
	if (g_Ready) for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && IsPlayerAlive(c)) Dress(GetClientUserId(c));
	return Plugin_Continue;
}

public void OnMapStart()
{
	// all or nothing: with a file missing on the server nobody gets a shirt
	g_Ready = true;
	for (int i = 0; i < sizeof(g_Files); i++) if (!FileExists(g_Files[i])) { g_Ready = false; LogError("missing: %s", g_Files[i]); }
	if (!g_Ready) return;
	for (int i = 0; i < sizeof(g_Files); i++) AddFileToDownloadsTable(g_Files[i]);
	if (!PrecacheModel(MODEL_CT, true) || !PrecacheModel(MODEL_T, true)) { g_Ready = false; LogError("a model does not load"); }
}
public void OnMapEnd() { g_Ready = false; }

// the game puts its own model (or the player's agent) on at the spawn: ours goes on right after
public void Event_Spawn(Event e, const char[] name, bool dontBroadcast) { RequestFrame(Dress, e.GetInt("userid")); CreateTimer(0.2, Timer_Dress, e.GetInt("userid"), TIMER_FLAG_NO_MAPCHANGE); }
public Action Timer_Dress(Handle t, any user) { Dress(user); return Plugin_Stop; }

void Dress(any user)
{
	int c = GetClientOfUserId(user);
	if (!c || !g_Ready || !g_cvOn.BoolValue || !IsClientInGame(c) || !IsPlayerAlive(c)) return;
	int team = GetClientTeam(c);
	if (team < 2) return;
	char now[PLATFORM_MAX_PATH];
	GetClientModel(c, now, sizeof(now));
	if (StrEqual(now, team == CS_TEAM_CT ? MODEL_CT : MODEL_T, false)) return;
	// the size of the player must not change with it (he may be ducked)
	float mins[3], maxs[3];
	GetEntPropVector(c, Prop_Send, "m_vecMins", mins); GetEntPropVector(c, Prop_Send, "m_vecMaxs", maxs);
	SetEntityModel(c, team == CS_TEAM_CT ? MODEL_CT : MODEL_T);
	SetEntPropVector(c, Prop_Send, "m_vecMins", mins); SetEntPropVector(c, Prop_Send, "m_vecMaxs", maxs);
}

public Action Cmd_Info(int args)
{
	PrintToServer("shirts: ready %d, on %d", g_Ready, g_cvOn.BoolValue);
	for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && IsPlayerAlive(c)) {
		char m[PLATFORM_MAX_PATH]; GetClientModel(c, m, sizeof(m));
		PrintToServer("%N %s %s body %d", c, GetClientTeam(c) == CS_TEAM_CT ? "CT" : "T", m, GetEntProp(c, Prop_Send, "m_nBody"));
	}
	return Plugin_Handled;
}
