// KAYTOS View (CS:GO): !viewmodel, a menu that moves the hands and the knife: closer or further, right or left, lower.
//
// A server can not change a player's own viewmodel settings (ClientCommand is refused), so the knife is a model of our own:
// the game's CT knife with one extra bone above all others, moved by a few units (tools/shirts/vm.py). The hands follow the
// knife's bones, so they move too. One model for each position and
// weapon (knife, flash, smoke), each with two skins: the game's and the Marine set. The choice is kept in a cookie.
// For those who want it finer: sv_competitive_minspec 0 takes away the narrow limits of viewmodel_offset_x/y/z and viewmodel_fov.

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>
#include <clientprefs>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS View (CS:GO)", author = "KAYTOS", description = "Menu for the viewmodel and the Marine set", version = "3.0.0", url = "https://kaytos.xyz" };

#define ND 4
#define NS 4
#define NH 2
#define NK 3
#define VERSION "v2"
#define ARMS "models/weapons/kaytos/marine_arms_v2.mdl"

char g_DistName[ND][] = { "Close", "Normal", "Far", "Very far" };
char g_SideName[NS][] = { "Right", "Normal", "Middle", "Left" };
char g_HighName[NH][] = { "Low", "Normal" };
char g_Ext[3][] = { "mdl", "vvd", "dx90.vtx" };
int g_Kind[NK] = { 'k', 'f', 's' };
char g_Mat[5][] = { "glove", "sleeve", "knife", "flash", "smoke" };

int g_Model[NK][ND][NS][NH];
int g_Pos[MAXPLAYERS + 1][3];
bool g_Marine[MAXPLAYERS + 1];
int g_Mode[MAXPLAYERS + 1];                // how it is shown, to find out which way is smooth: see Hook_Think
char g_ModeName[3][] = { "A", "B", "C" };
int g_OrigRef[2049] = { -1, ... }, g_OrigView[2049], g_OrigModel[2049];     // what a weapon looked like before us
bool g_Ready;
Handle g_Cookie;

public void OnPluginStart()
{
	RegConsoleCmd("sm_viewmodel", Cmd_Menu, "Move your hands and weapons, choose a set");
	RegConsoleCmd("sm_vm", Cmd_Menu, "Move your hands and weapons, choose a set");
	RegConsoleCmd("sm_marine", Cmd_Marine, "The Marine set on or off");
	RegServerCmd("kt_view_info", Cmd_Info);
	for (int i = 0; i <= MAXPLAYERS; i++) g_Pos[i] = { 1, 1, 1 };
	g_Cookie = RegClientCookie("kaytos_view_pos", "Position of hands and weapons, set", CookieAccess_Private);
	HookEvent("player_spawn", Event_Spawn);
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) { OnClientPutInServer(i); if (AreClientCookiesCached(i)) OnClientCookiesCached(i); }
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) { g_Pos[i] = { 1, 1, 1 }; g_Marine[i] = false; Hook_Think(i); }
}

bool Need(const char[] p)
{
	if (!FileExists(p)) { if (g_Ready) LogError("missing: %s", p); g_Ready = false; return false; }
	AddFileToDownloadsTable(p);
	return true;
}

public void OnMapStart()
{
	g_Ready = true;
	char p[PLATFORM_MAX_PATH];
	for (int i = 0; i < 2049; i++) g_OrigRef[i] = -1;
	for (int e = 0; e < 3; e++) { FormatEx(p, sizeof(p), "models/weapons/kaytos/marine_arms_%s.%s", VERSION, g_Ext[e]); Need(p); }
	for (int i = 0; i < 5; i++) {
		FormatEx(p, sizeof(p), "materials/models/player/kaytos/marine_%s_%s.vmt", g_Mat[i], VERSION); Need(p);
		FormatEx(p, sizeof(p), "materials/models/player/kaytos/marine_%s_%s.vtf", g_Mat[i], VERSION); Need(p);
	}
	for (int k = 0; k < NK; k++) for (int d = 0; d < ND; d++) for (int s = 0; s < NS; s++) for (int h = 0; h < NH; h++) {
		g_Model[k][d][s][h] = 0;
		for (int e = 0; e < 3; e++) { FormatEx(p, sizeof(p), "models/weapons/kaytos/%c%d%d%d_%s.%s", g_Kind[k], d, s, h, VERSION, g_Ext[e]); Need(p); }
		if (!g_Ready) continue;
		FormatEx(p, sizeof(p), "models/weapons/kaytos/%c%d%d%d_%s.mdl", g_Kind[k], d, s, h, VERSION);
		g_Model[k][d][s][h] = PrecacheModel(p, true);
	}
	if (g_Ready) PrecacheModel(ARMS, true);
}

public void OnConfigsExecuted()
{
	ConVar c = FindConVar("sv_competitive_minspec");
	if (c != null) c.IntValue = 0;
	// that also lets go of old, slow network settings in a player's config, so the server asks for good ones itself
	if ((c = FindConVar("sv_minrate")) != null && c.IntValue < 196608) c.IntValue = 196608;
	if ((c = FindConVar("sv_mincmdrate")) != null) c.IntValue = 128;
	if ((c = FindConVar("sv_minupdaterate")) != null) c.IntValue = 128;
}

public void OnClientPutInServer(int c)
{
	g_Pos[c] = { 1, 1, 1 };
	g_Marine[c] = false;
	g_Mode[c] = 0;
	if (!IsFakeClient(c)) SDKHook(c, SDKHook_PostThinkPost, Hook_Think);
}

public void OnClientCookiesCached(int c)
{
	char s[8];
	GetClientCookie(c, g_Cookie, s, sizeof(s));
	if (strlen(s) < 3) return;
	int d = s[0] - '0', q = s[1] - '0', h = s[2] - '0';
	if (d >= 0 && d < ND && q >= 0 && q < NS && h >= 0 && h < NH) { g_Pos[c][0] = d; g_Pos[c][1] = q; g_Pos[c][2] = h; }
	g_Marine[c] = s[3] == '1';
	Arms(c);
}

void Save(int c)
{
	char s[8];
	FormatEx(s, sizeof(s), "%d%d%d%d", g_Pos[c][0], g_Pos[c][1], g_Pos[c][2], g_Marine[c]);
	SetClientCookie(c, g_Cookie, s);
}

bool Normal(int c) { return !g_Marine[c] && g_Pos[c][0] == 1 && g_Pos[c][1] == 1 && g_Pos[c][2] == 1; }

int Kind(int w)
{
	char cls[32];
	GetEntityClassname(w, cls, sizeof(cls));
	if (StrContains(cls, "knife") != -1 || StrContains(cls, "bayonet") != -1) return 0;
	if (StrEqual(cls, "weapon_flashbang")) return 1;
	if (StrEqual(cls, "weapon_smokegrenade")) return 2;
	return -1;
}

public void Hook_Think(int c)
{
	if (!g_Ready || !IsPlayerAlive(c)) return;
	int vm = GetEntPropEnt(c, Prop_Send, "m_hViewModel"), w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
	if (vm < 1 || w < 1 || w > 2048) return;
	int ref = EntIndexToEntRef(w);
	bool ours = g_OrigRef[w] == ref;
	if (Normal(c)) {
		if (!ours) return;
		SetEntProp(w, Prop_Send, "m_iViewModelIndex", g_OrigView[w]);
		SetEntProp(w, Prop_Send, "m_nModelIndex", g_OrigModel[w]);
		SetEntProp(vm, Prop_Send, "m_nModelIndex", g_OrigView[w]);
		SetEntProp(vm, Prop_Send, "m_nSkin", 0);
		g_OrigRef[w] = -1;
		return;
	}
	int now = GetEntProp(vm, Prop_Send, "m_nModelIndex"), skin = g_Marine[c] ? 1 : 0;
	int k = Kind(w);
	if (k < 0) { if (GetEntProp(vm, Prop_Send, "m_nSkin") == 1) SetEntProp(vm, Prop_Send, "m_nSkin", 0); return; }
	int want = g_Model[k][g_Pos[c][0]][g_Pos[c][1]][g_Pos[c][2]];
	if (!ours) { g_OrigRef[w] = ref; g_OrigView[w] = GetEntProp(w, Prop_Send, "m_iViewModelIndex"); g_OrigModel[w] = GetEntProp(w, Prop_Send, "m_nModelIndex"); }
	if (GetEntProp(vm, Prop_Send, "m_nSkin") != skin) SetEntProp(vm, Prop_Send, "m_nSkin", skin);
	// A: the weapon is told too which model it is shown with, so the player's game expects the same as the server
	// B: only the hands' model. C: the weapon's own model taken away as well (the usual way of other plugins)
	int view = g_Mode[c] == 0 ? want : g_OrigView[w], own = g_Mode[c] == 2 ? 0 : g_OrigModel[w];
	if (GetEntProp(w, Prop_Send, "m_iViewModelIndex") != view) SetEntProp(w, Prop_Send, "m_iViewModelIndex", view);
	if (g_Mode[c] == 2 && GetEntProp(w, Prop_Send, "m_nModelIndex") != own) SetEntProp(w, Prop_Send, "m_nModelIndex", own);
	if (now != want) SetEntProp(vm, Prop_Send, "m_nModelIndex", want);
}

public void Event_Spawn(Event e, const char[] name, bool dont)
{
	int c = GetClientOfUserId(e.GetInt("userid"));
	if (c && !IsFakeClient(c) && g_Marine[c]) CreateTimer(0.2, Timer_Arms, GetClientUserId(c), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_Arms(Handle t, int id) { int c = GetClientOfUserId(id); if (c) Arms(c); return Plugin_Stop; }

// the sleeves and gloves: the game looks at them when a weapon is taken out, so the weapon is taken out again
void Arms(int c)
{
	if (!g_Ready || !IsClientInGame(c) || !IsPlayerAlive(c)) return;
	char a[PLATFORM_MAX_PATH];
	GetEntPropString(c, Prop_Send, "m_szArmsModel", a, sizeof(a));
	if (StrEqual(a, ARMS) == g_Marine[c]) return;
	if (g_Marine[c]) {
		SetEntPropString(c, Prop_Send, "m_szArmsModel", ARMS);
		int g = GetEntPropEnt(c, Prop_Send, "m_hMyWearables");            // the player's own gloves would be drawn over ours
		if (g > MaxClients && IsValidEntity(g)) AcceptEntityInput(g, "KillHierarchy");
	} else SetEntPropString(c, Prop_Send, "m_szArmsModel", "");
	int w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
	if (w < 1) return;
	SetEntPropEnt(c, Prop_Send, "m_hActiveWeapon", -1);
	DataPack p;
	CreateDataTimer(0.1, Timer_Weapon, p, TIMER_FLAG_NO_MAPCHANGE);
	p.WriteCell(GetClientUserId(c));
	p.WriteCell(EntIndexToEntRef(w));
}

public Action Timer_Weapon(Handle t, DataPack p)
{
	p.Reset();
	int c = GetClientOfUserId(p.ReadCell()), w = EntRefToEntIndex(p.ReadCell());
	if (c && w > 0 && IsClientInGame(c) && IsPlayerAlive(c) && GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon") < 1 && GetEntPropEnt(w, Prop_Send, "m_hOwnerEntity") == c)
		SetEntPropEnt(c, Prop_Send, "m_hActiveWeapon", w);
	return Plugin_Stop;
}

public Action Cmd_Menu(int c, int args) { if (c) Show(c); return Plugin_Handled; }

public Action Cmd_Marine(int c, int args)
{
	if (!c) return Plugin_Handled;
	if (!g_Ready) { Show(c); return Plugin_Handled; }
	g_Marine[c] = !g_Marine[c]; Save(c); Arms(c);
	PrintToChat(c, " \x04[KAYTOS]\x01 Marine set %s.", g_Marine[c] ? "on" : "off");
	return Plugin_Handled;
}

void Show(int c)
{
	if (!g_Ready) { PrintToChat(c, " \x04[KAYTOS]\x01 This comes with the next map."); return; }
	Menu m = new Menu(Handler);
	char s[64];
	m.SetTitle("Viewmodel");
	FormatEx(s, sizeof(s), "Set: %s", g_Marine[c] ? "Marine" : "Normal"); m.AddItem("0", s);
	FormatEx(s, sizeof(s), "Distance: %s", g_DistName[g_Pos[c][0]]); m.AddItem("1", s);
	FormatEx(s, sizeof(s), "Side: %s", g_SideName[g_Pos[c][1]]); m.AddItem("2", s);
	FormatEx(s, sizeof(s), "Height: %s", g_HighName[g_Pos[c][2]]); m.AddItem("3", s);
	m.AddItem("4", "Position back to normal");
	FormatEx(s, sizeof(s), "Stutter test: %s", g_ModeName[g_Mode[c]]); m.AddItem("5", s);
	m.Display(c, MENU_TIME_FOREVER);
}

public int Handler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Select) {
		if (i == 0) { g_Marine[c] = !g_Marine[c]; Arms(c); }
		else if (i == 1) g_Pos[c][0] = (g_Pos[c][0] + 1) % ND;
		else if (i == 2) g_Pos[c][1] = (g_Pos[c][1] + 1) % NS;
		else if (i == 3) g_Pos[c][2] = (g_Pos[c][2] + 1) % NH;
		else if (i == 4) g_Pos[c] = { 1, 1, 1 };
		else {
			g_Mode[c] = (g_Mode[c] + 1) % 3;
			int w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
			if (w > 0 && w < 2049 && g_OrigRef[w] == EntIndexToEntRef(w)) SetEntProp(w, Prop_Send, "m_nModelIndex", g_OrigModel[w]);
		}
		Save(c);
		Show(c);
	}
	return 0;
}

public Action Cmd_Info(int args)
{
	PrintToServer("view: ready %d", g_Ready);
	for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && !IsFakeClient(c)) {
		int vm = GetEntPropEnt(c, Prop_Send, "m_hViewModel"), w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
		char arms[PLATFORM_MAX_PATH]; GetEntPropString(c, Prop_Send, "m_szArmsModel", arms, sizeof(arms));
		PrintToServer("%N way %d pos %d%d%d marine %d model %d skin %d kind %d arms '%s'", c, g_Mode[c], g_Pos[c][0], g_Pos[c][1], g_Pos[c][2], g_Marine[c], vm > 0 ? GetEntProp(vm, Prop_Send, "m_nModelIndex") : -1, vm > 0 ? GetEntProp(vm, Prop_Send, "m_nSkin") : -1, w > 0 ? Kind(w) : -1, arms);
	}
	return Plugin_Handled;
}
