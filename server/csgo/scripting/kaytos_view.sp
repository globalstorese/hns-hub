// KAYTOS View (CS:GO): !viewmodel, a menu that moves the hands and the knife: closer or further, right or left, lower.
//
// A server can not change a player's own viewmodel settings (ClientCommand is refused), so the knife is a model of our own:
// the game's CT knife with one extra bone above all others, moved by a few units (tools/shirts/vm.py). The hands follow the
// knife's bones, so they move too. One model for each position; the choice is kept in a cookie.
// For those who want it finer: sv_competitive_minspec 0 takes away the narrow limits of viewmodel_offset_x/y/z and viewmodel_fov.

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>
#include <clientprefs>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS View (CS:GO)", author = "KAYTOS", description = "Menu for the viewmodel", version = "2.0.0", url = "https://kaytos.xyz" };

#define ND 4
#define NS 4
#define NH 2
#define VERSION "v1"

char g_DistName[ND][] = { "Close", "Normal", "Far", "Very far" };
char g_SideName[NS][] = { "Right", "Normal", "Middle", "Left" };
char g_HighName[NH][] = { "Low", "Normal" };
char g_Ext[3][] = { "mdl", "vvd", "dx90.vtx" };

int g_Model[ND][NS][NH];                   // 0 = the game's own
int g_Pos[MAXPLAYERS + 1][3];
bool g_Ready;
Handle g_Cookie;

public void OnPluginStart()
{
	RegConsoleCmd("sm_viewmodel", Cmd_Menu, "Move your hands and knife");
	RegConsoleCmd("sm_vm", Cmd_Menu, "Move your hands and knife");
	RegServerCmd("kt_view_info", Cmd_Info);
	for (int i = 0; i <= MAXPLAYERS; i++) g_Pos[i] = { 1, 1, 1 };
	g_Cookie = RegClientCookie("kaytos_view_pos", "Position of hands and knife", CookieAccess_Private);
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) { OnClientPutInServer(i); if (AreClientCookiesCached(i)) OnClientCookiesCached(i); }
}

public void OnMapStart()
{
	g_Ready = true;
	char p[PLATFORM_MAX_PATH];
	for (int d = 0; d < ND; d++) for (int s = 0; s < NS; s++) for (int h = 0; h < NH; h++) {
		g_Model[d][s][h] = 0;
		if (d == 1 && s == 1 && h == 1) continue;
		for (int e = 0; e < 3; e++) {
			FormatEx(p, sizeof(p), "models/weapons/kaytos/k%d%d%d_%s.%s", d, s, h, VERSION, g_Ext[e]);
			if (!FileExists(p)) { if (g_Ready) LogError("missing: %s", p); g_Ready = false; continue; }
			AddFileToDownloadsTable(p);
		}
		if (!g_Ready) continue;
		FormatEx(p, sizeof(p), "models/weapons/kaytos/k%d%d%d_%s.mdl", d, s, h, VERSION);
		g_Model[d][s][h] = PrecacheModel(p, true);
	}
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
	if (!IsFakeClient(c)) SDKHook(c, SDKHook_PostThinkPost, Hook_Think);
}

public void OnClientCookiesCached(int c)
{
	char s[8];
	GetClientCookie(c, g_Cookie, s, sizeof(s));
	if (strlen(s) < 3) return;
	int d = s[0] - '0', q = s[1] - '0', h = s[2] - '0';
	if (d >= 0 && d < ND && q >= 0 && q < NS && h >= 0 && h < NH) { g_Pos[c][0] = d; g_Pos[c][1] = q; g_Pos[c][2] = h; }
}

public void Hook_Think(int c)
{
	int want = g_Ready ? g_Model[g_Pos[c][0]][g_Pos[c][1]][g_Pos[c][2]] : 0;
	if (!want || !IsPlayerAlive(c)) return;
	int vm = GetEntPropEnt(c, Prop_Send, "m_hViewModel"), w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
	if (vm < 1 || w < 1 || GetEntProp(vm, Prop_Send, "m_nModelIndex") == want) return;
	char cls[24];
	GetEntityClassname(w, cls, sizeof(cls));
	if (StrContains(cls, "knife") == -1 && StrContains(cls, "bayonet") == -1) return;
	SetEntProp(w, Prop_Send, "m_nModelIndex", 0);
	SetEntProp(vm, Prop_Send, "m_nModelIndex", want);
}

public Action Cmd_Menu(int c, int args) { if (c) Show(c); return Plugin_Handled; }

void Show(int c)
{
	if (!g_Ready) { PrintToChat(c, " \x04[KAYTOS]\x01 The knife positions come with the next map."); return; }
	Menu m = new Menu(Handler);
	char s[64];
	m.SetTitle("Viewmodel");
	FormatEx(s, sizeof(s), "Distance: %s", g_DistName[g_Pos[c][0]]); m.AddItem("0", s);
	FormatEx(s, sizeof(s), "Side: %s", g_SideName[g_Pos[c][1]]); m.AddItem("1", s);
	FormatEx(s, sizeof(s), "Height: %s", g_HighName[g_Pos[c][2]]); m.AddItem("2", s);
	m.AddItem("3", "Back to normal");
	m.Display(c, MENU_TIME_FOREVER);
}

public int Handler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Select) {
		if (i == 0) g_Pos[c][0] = (g_Pos[c][0] + 1) % ND;
		else if (i == 1) g_Pos[c][1] = (g_Pos[c][1] + 1) % NS;
		else if (i == 2) g_Pos[c][2] = (g_Pos[c][2] + 1) % NH;
		else g_Pos[c] = { 1, 1, 1 };
		char s[8];
		FormatEx(s, sizeof(s), "%d%d%d", g_Pos[c][0], g_Pos[c][1], g_Pos[c][2]);
		SetClientCookie(c, g_Cookie, s);
		if (!g_Model[g_Pos[c][0]][g_Pos[c][1]][g_Pos[c][2]]) Own(c);
		Show(c);
	}
	return 0;
}

// back to the game's own knife: draw it again
void Own(int c)
{
	int w = IsPlayerAlive(c) ? GetPlayerWeaponSlot(c, CS_SLOT_KNIFE) : -1;
	if (w < 1) return;
	char cls[32];
	GetEntityClassname(w, cls, sizeof(cls));
	RemovePlayerItem(c, w);
	AcceptEntityInput(w, "Kill");
	GivePlayerItem(c, "weapon_knife");
}

public Action Cmd_Info(int args)
{
	PrintToServer("view: ready %d", g_Ready);
	for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && !IsFakeClient(c)) {
		int vm = GetEntPropEnt(c, Prop_Send, "m_hViewModel");
		char arms[PLATFORM_MAX_PATH]; GetEntPropString(c, Prop_Send, "m_szArmsModel", arms, sizeof(arms));
		PrintToServer("%N pos %d%d%d wants %d has %d arms '%s'", c, g_Pos[c][0], g_Pos[c][1], g_Pos[c][2], g_Model[g_Pos[c][0]][g_Pos[c][1]][g_Pos[c][2]], vm > 0 ? GetEntProp(vm, Prop_Send, "m_nModelIndex") : -1, arms);
	}
	return Plugin_Handled;
}
