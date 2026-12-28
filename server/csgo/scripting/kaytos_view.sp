// KAYTOS View (CS:GO): !viewmodel, a menu that moves the hands and the knife: closer or further, right or left, lower.
//
// A server can not change a player's own viewmodel settings (ClientCommand is refused), so the knife is a model of our own:
// the game's CT knife with one extra bone above all others, moved by a few units (tools/shirts/vm.py). The hands follow the
// knife's bones, so they move too. One model for each position and
// weapon (knife, flash, smoke), each with two skins: the game's and the Marine set. A third set is the real one from
// CS 1.6: its hands, weapons and animations, turned into CS:GO models (tools/shirts/gs2s.py). The choice is kept in a cookie.
// The sets are for admins and for those a head admin picks with !setaccess (data/kaytos_sets.txt); the position is for everyone.
// sv_competitive_minspec must stay 1: it was 0 here for a while, to let viewmodel_offset_x/y/z go further, but that also lets go of
// cl_bobcycle. Who has that at 0.1 (many have, from old configs) then sees his hands shake 10 times a second when he runs.

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>
#include <clientprefs>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS View (CS:GO)", author = "KAYTOS", description = "Menu for the viewmodel and the Marine sets", version = "4.8.1", url = "https://kaytos.xyz" };

#define ND 4
#define NS 4
#define NH 2
#define NK 3
#define VERSION "v2"
#define VERSION16 "v4"
#define NSETS 4

char g_SetName[NSETS][] = { "Normal", "Marine", "Marine 1.6", "Hybrid (1.6 nades)" };
char g_Arms[NSETS][] = { "", "models/weapons/kaytos/marine_arms_v2.mdl", "models/weapons/kaytos/noarms_v4.mdl", "models/weapons/kaytos/marine_arms_v2.mdl" };       // the 1.6 models have hands of their own

char g_DistName[ND][] = { "Close", "Normal", "Far", "Very far" };
char g_SideName[NS][] = { "Right", "Normal", "Middle", "Left" };
char g_HighName[NH][] = { "Low", "Normal" };
char g_Ext[3][] = { "mdl", "vvd", "dx90.vtx" };
int g_Kind[NK] = { 'k', 'f', 's' };
char g_Mat[5][] = { "glove", "sleeve", "knife", "flash", "smoke" };

int g_Model[2][NK][ND][NS][NH];           // 0: CS:GO, 1: from 1.6
char g_Mat16[10][] = { "knife", "glove", "finger", "skin", "flash_body", "flash_top", "flash_spoon", "smoke_body", "smoke_top", "smoke_spoon" };
int g_Pos[MAXPLAYERS + 1][3];
int g_Set[MAXPLAYERS + 1];
bool g_Checked[MAXPLAYERS + 1];             // the admin flags are known
int g_Mode[MAXPLAYERS + 1];                // how it is shown, to find out which way is smooth: see Hook_Think

int g_Plain, g_Log[MAXPLAYERS + 1]; char g_LogFile[PLATFORM_MAX_PATH];
float g_Idle[MAXPLAYERS + 1], g_Next[MAXPLAYERS + 1];   // the real times, while the player's game is told others: see Hide
int g_IdleRef[MAXPLAYERS + 1] = { -1, ... };
int g_OrigRef[2049] = { -1, ... }, g_OrigView[2049], g_OrigModel[2049];     // what a weapon looked like before us
bool g_Ready;
StringMap g_Picked;                        // steam id -> name of those who were given the sets
char g_File[PLATFORM_MAX_PATH];
Handle g_Cookie;

public void OnPluginStart()
{
	RegConsoleCmd("sm_viewmodel", Cmd_Menu, "Move your hands and weapons, choose a set");
	RegConsoleCmd("sm_vm", Cmd_Menu, "Move your hands and weapons, choose a set");
	RegConsoleCmd("sm_sets", Cmd_Sets, "Choose a set");
	RegConsoleCmd("sm_set", Cmd_Sets, "Choose a set");
	RegConsoleCmd("sm_marine", Cmd_Sets, "Choose a set");
	RegServerCmd("kt_view_log", Cmd_Log);
	AddNormalSoundHook(Hook_Sound);
	RegConsoleCmd("sm_setaccess", Cmd_Access, "Choose who may use the sets");
	RegServerCmd("kt_view_info", Cmd_Info);
	BuildPath(Path_SM, g_File, sizeof(g_File), "data/kaytos_sets.txt");
	LoadPicked();
	for (int i = 0; i <= MAXPLAYERS; i++) g_Pos[i] = { 1, 1, 1 };
	g_Cookie = RegClientCookie("kaytos_view_pos", "Position of hands and weapons, set", CookieAccess_Private);
	HookEvent("player_spawn", Event_Spawn);
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) { OnClientPutInServer(i); g_Checked[i] = IsClientAuthorized(i); if (AreClientCookiesCached(i)) OnClientCookiesCached(i); }
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) { g_Pos[i] = { 1, 1, 1 }; g_Set[i] = 0; Hook_Pre(i); Hook_Think(i); }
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
	g_Plain = PrecacheModel("models/weapons/v_knife_default_t.mdl", true);
	char p[PLATFORM_MAX_PATH];
	for (int i = 0; i < 2049; i++) g_OrigRef[i] = -1;
	for (int e = 0; e < 3; e++) { FormatEx(p, sizeof(p), "models/weapons/kaytos/marine_arms_%s.%s", VERSION, g_Ext[e]); Need(p); }
	for (int i = 0; i < 5; i++) {
		FormatEx(p, sizeof(p), "materials/models/player/kaytos/marine_%s_%s.vmt", g_Mat[i], VERSION); Need(p);
		FormatEx(p, sizeof(p), "materials/models/player/kaytos/marine_%s_%s.vtf", g_Mat[i], VERSION); Need(p);
	}
	for (int e = 0; e < 3; e++) { FormatEx(p, sizeof(p), "models/weapons/kaytos/noarms_%s.%s", VERSION16, g_Ext[e]); Need(p); }
	for (int i = 0; i < 10; i++) {
		FormatEx(p, sizeof(p), "materials/models/player/kaytos/m16_%s_%s.vmt", g_Mat16[i], VERSION16); Need(p);
		FormatEx(p, sizeof(p), "materials/models/player/kaytos/m16_%s_%s.vtf", g_Mat16[i], VERSION16); Need(p);
	}
	Need("materials/models/player/kaytos/m16_none_v4.vmt");
	for (int r = 0; r < 2; r++) for (int k = 0; k < NK; k++) for (int d = 0; d < ND; d++) for (int s = 0; s < NS; s++) for (int h = 0; h < NH; h++) {
		g_Model[r][k][d][s][h] = 0;
		for (int e = 0; e < 3; e++) { FormatEx(p, sizeof(p), "models/weapons/kaytos/%s%c%d%d%d_%s.%s", r ? "r" : "", g_Kind[k], d, s, h, r ? (k ? "v5" : VERSION16) : VERSION, g_Ext[e]); Need(p); }
		if (!g_Ready) continue;
		FormatEx(p, sizeof(p), "models/weapons/kaytos/%s%c%d%d%d_%s.mdl", r ? "r" : "", g_Kind[k], d, s, h, r ? (k ? "v5" : VERSION16) : VERSION);
		g_Model[r][k][d][s][h] = PrecacheModel(p, true);
	}
	if (g_Ready) for (int i = 1; i < NSETS; i++) PrecacheModel(g_Arms[i], true);
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) Arms(i);         // the plugin was loaded while people play
}

public void OnConfigsExecuted()
{
	ConVar c = FindConVar("sv_competitive_minspec");
	if (c != null) c.IntValue = 1;
	if ((c = FindConVar("sv_minrate")) != null && c.IntValue < 196608) c.IntValue = 196608;
	if ((c = FindConVar("sv_mincmdrate")) != null) c.IntValue = 128;
	if ((c = FindConVar("sv_minupdaterate")) != null) c.IntValue = 128;
}

public void OnClientPutInServer(int c)
{
	// the saved choice is often there before the player is: read it here again, do not start from nothing
	if (!IsFakeClient(c) && AreClientCookiesCached(c)) OnClientCookiesCached(c);
	g_IdleRef[c] = -1; g_Next[c] = 0.0;
	if (!IsFakeClient(c)) { SDKHook(c, SDKHook_PostThinkPost, Hook_Think); SDKHook(c, SDKHook_PreThink, Hook_Pre); }
}

public void OnClientCookiesCached(int c)
{
	char s[8];
	GetClientCookie(c, g_Cookie, s, sizeof(s));
	if (strlen(s) < 3) return;
	int d = s[0] - '0', q = s[1] - '0', h = s[2] - '0';
	if (d >= 0 && d < ND && q >= 0 && q < NS && h >= 0 && h < NH) { g_Pos[c][0] = d; g_Pos[c][1] = q; g_Pos[c][2] = h; }
	g_Set[c] = s[3] >= '0' && s[3] < '0' + NSETS ? s[3] - '0' : 0;
	if (g_Checked[c]) Check(c);
	Arms(c);
}

void Save(int c)
{
	char s[8];
	FormatEx(s, sizeof(s), "%d%d%d%d", g_Pos[c][0], g_Pos[c][1], g_Pos[c][2], g_Set[c]);
	SetClientCookie(c, g_Cookie, s);
	// into the database at once: otherwise it is only written when he leaves, and a restart of the server forgets it
	char id[32];
	if (GetClientAuthId(c, AuthId_Engine, id, sizeof(id))) SetAuthIdCookie(id, g_Cookie, s);
}

bool Normal(int c) { return !g_Set[c] && g_Pos[c][0] == 1 && g_Pos[c][1] == 1 && g_Pos[c][2] == 1; }

int Kind(int w)
{
	char cls[32];
	GetEntityClassname(w, cls, sizeof(cls));
	if (StrContains(cls, "knife") != -1 || StrContains(cls, "bayonet") != -1) return 0;
	if (StrEqual(cls, "weapon_flashbang")) return 1;
	if (StrEqual(cls, "weapon_smokegrenade")) return 2;
	return -1;
}

// Whenever a player's game starts an animation of the weapon by itself (it does not wait for the server) it also puts the game's
// own model back, until the server's answer comes: the hands jump for a few frames. The idle animation starts again and again, so
// that was seen all the time. The player's game is told that the next idle is far away (it then comes from the server alone); the
// server gets the real time back before it thinks. The same with attacks: the slash is seen one ping later, but without the game's
// own knife and hands in between; hits are the server's business and stay as they were. Way B leaves the attacks to the game.
void Hide(int c, int w)
{
	if (g_IdleRef[c] != -1) return;
	// once the hands stand still they stay so: the server does not start the idle animation again either (it did every 1 to 2 seconds)
	int q = GetEntProp(GetEntPropEnt(c, Prop_Send, "m_hViewModel"), Prop_Send, "m_nSequence");
	if (Kind(w) ? q == 0 : q == 1 || q == 2) {
		if (GetEntPropFloat(w, Prop_Send, "m_flTimeWeaponIdle") < GetGameTime() + 500.0) SetEntPropFloat(w, Prop_Send, "m_flTimeWeaponIdle", GetGameTime() + 2000.0);
		if (g_Mode[c] != 0) return;
	}
	g_IdleRef[c] = EntIndexToEntRef(w);
	g_Idle[c] = GetEntPropFloat(w, Prop_Send, "m_flTimeWeaponIdle");
	SetEntPropFloat(w, Prop_Send, "m_flTimeWeaponIdle", GetGameTime() + 1000.0);
	if (g_Mode[c] != 0) return;
	g_Next[c] = GetEntPropFloat(c, Prop_Send, "m_flNextAttack");
	SetEntPropFloat(c, Prop_Send, "m_flNextAttack", GetGameTime() + 1000.0);
}

// the server leaves out the player himself with these sounds, as his game makes them; here it does not
int g_Heard;
public Action Hook_Sound(int clients[MAXPLAYERS], int &n, char sample[PLATFORM_MAX_PATH], int &entity, int &channel, float &volume, int &level, int &pitch, int &flags, char entry[PLATFORM_MAX_PATH], int &seed)
{
	if (entity < 1 || StrContains(sample, "weapons/") == -1) return Plugin_Continue;
	int c = entity;
	if (c > MaxClients) { if (!HasEntProp(entity, Prop_Send, "m_hOwnerEntity")) return Plugin_Continue; c = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity"); }
	if (c < 1 || c > MaxClients || !IsClientInGame(c) || IsFakeClient(c) || !g_Ready || Normal(c) || g_Mode[c] != 0 || !IsPlayerAlive(c)) return Plugin_Continue;
	int w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
	if (w < 1 || Kind(w) < 0) return Plugin_Continue;
	for (int i = 0; i < n; i++) if (clients[i] == c) return Plugin_Continue;
	if (n >= MAXPLAYERS) return Plugin_Continue;
	clients[n++] = c; g_Heard++;
	return Plugin_Changed;
}

public void Hook_Pre(int c)
{
	if (g_IdleRef[c] == -1) return;
	int w = EntRefToEntIndex(g_IdleRef[c]);
	if (w > 0) SetEntPropFloat(w, Prop_Send, "m_flTimeWeaponIdle", g_Idle[c]);
	if (g_Next[c] != 0.0) SetEntPropFloat(c, Prop_Send, "m_flNextAttack", g_Next[c]);
	g_IdleRef[c] = -1; g_Next[c] = 0.0;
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
	int now = GetEntProp(vm, Prop_Send, "m_nModelIndex"), k = Kind(w);
	bool old = g_Set[c] == 2 || (g_Set[c] == 3 && k > 0);        // from 1.6
	int skin = g_Set[c] && !old ? 1 : 0;
	if (k < 0) { if (GetEntProp(vm, Prop_Send, "m_nSkin") == 1) SetEntProp(vm, Prop_Send, "m_nSkin", 0); return; }
	int want = g_Model[old ? 1 : 0][k][g_Pos[c][0]][g_Pos[c][1]][g_Pos[c][2]];
	if (g_Mode[c] == 3 && k == 0) want = g_Plain;
	if (!ours) { g_OrigRef[w] = ref; g_OrigView[w] = GetEntProp(w, Prop_Send, "m_iViewModelIndex"); g_OrigModel[w] = GetEntProp(w, Prop_Send, "m_nModelIndex"); }
	if (GetEntProp(vm, Prop_Send, "m_nSkin") != skin) SetEntProp(vm, Prop_Send, "m_nSkin", skin);
	// the weapon is told too which model it is shown with, so the player's game expects the same as the server
	int view = want;
	if (GetEntProp(w, Prop_Send, "m_iViewModelIndex") != view) SetEntProp(w, Prop_Send, "m_iViewModelIndex", view);
	if (now != want) SetEntProp(vm, Prop_Send, "m_nModelIndex", want);
	if (g_Log[c] > 0) Log(c, vm, w, now, want);
	if (g_Mode[c] != 2) Hide(c, w);
}

public void Event_Spawn(Event e, const char[] name, bool dont)
{
	int c = GetClientOfUserId(e.GetInt("userid"));
	if (c && !IsFakeClient(c) && g_Set[c]) CreateTimer(0.2, Timer_Arms, GetClientUserId(c), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_Arms(Handle t, int id) { int c = GetClientOfUserId(id); if (c) Arms(c); return Plugin_Stop; }

// the sleeves and gloves: the game looks at them when a weapon is taken out, so the weapon is taken out again
void Arms(int c)
{
	if (!g_Ready || !IsClientInGame(c) || !IsPlayerAlive(c)) return;
	char a[PLATFORM_MAX_PATH];
	GetEntPropString(c, Prop_Send, "m_szArmsModel", a, sizeof(a));
	if (g_Set[c] ? StrEqual(a, g_Arms[g_Set[c]]) : StrContains(a, "weapons/kaytos/") == -1) return;
	SetEntPropString(c, Prop_Send, "m_szArmsModel", g_Arms[g_Set[c]]);
	if (g_Set[c]) {
		int g = GetEntPropEnt(c, Prop_Send, "m_hMyWearables");            // the player's own gloves would be drawn over ours
		if (g > MaxClients && IsValidEntity(g)) AcceptEntityInput(g, "KillHierarchy");
	}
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

// ------------------------------------------------ who may use the sets

void LoadPicked()
{
	g_Picked = new StringMap();
	KeyValues kv = new KeyValues("sets");
	if (kv.ImportFromFile(g_File) && kv.GotoFirstSubKey(false)) do {
		char id[32], n[64];
		kv.GetSectionName(id, sizeof(id)); kv.GetString(NULL_STRING, n, sizeof(n));
		g_Picked.SetString(id, n);
	} while (kv.GotoNextKey(false));
	delete kv;
}

void SavePicked()
{
	KeyValues kv = new KeyValues("sets");
	StringMapSnapshot q = g_Picked.Snapshot();
	for (int i = 0; i < q.Length; i++) { char id[32], n[64]; q.GetKey(i, id, sizeof(id)); g_Picked.GetString(id, n, sizeof(n)); kv.SetString(id, n); }
	delete q;
	kv.ExportToFile(g_File);
	delete kv;
}

bool IsPicked(int c) { char id[32], n[64]; return GetClientAuthId(c, AuthId_SteamID64, id, sizeof(id)) && g_Picked.GetString(id, n, sizeof(n)); }

// head admins, and the steam ids in data/kaytos_sets_owners.txt (one on each line)
bool Owner(int c)
{
	if (CheckCommandAccess(c, "sm_setaccess_root", ADMFLAG_ROOT, true)) return true;
	char p[PLATFORM_MAX_PATH], id[32], l[64];
	BuildPath(Path_SM, p, sizeof(p), "data/kaytos_sets_owners.txt");
	if (!GetClientAuthId(c, AuthId_SteamID64, id, sizeof(id))) return false;
	File f = OpenFile(p, "r");
	if (f == null) return false;
	bool yes;
	while (!yes && f.ReadLine(l, sizeof(l))) { TrimString(l); yes = StrEqual(l, id); }
	delete f;
	return yes;
}

bool May(int c) { return Owner(c) || CheckCommandAccess(c, "kaytos_sets", ADMFLAG_GENERIC, true) || IsPicked(c); }

// takes the set off somebody who may not have it (any more); the admin flags can come later than the cookies
void Check(int c)
{
	if (!g_Set[c] || May(c)) return;
	g_Set[c] = 0;
	Save(c); Arms(c);
}

public void OnClientDisconnect(int c) { g_Checked[c] = false; g_Pos[c] = { 1, 1, 1 }; g_Set[c] = 0; g_Mode[c] = 0; }

public void OnClientPostAdminCheck(int c) { g_Checked[c] = true; if (!IsFakeClient(c) && AreClientCookiesCached(c)) Check(c); }

public Action Cmd_Access(int c, int args) {
	if (c && Owner(c)) ShowAccess(c, 0);
	else if (c) PrintToChat(c, " \x04[KAYTOS]\x01 Only the owner can choose who has the sets.");
	return Plugin_Handled;
}

void ShowAccess(int c, int at)
{
	Menu m = new Menu(AccessHandler);
	char id[32], n[64], s[96];
	m.SetTitle("Who may use the sets?\nAdmins always may. Press to give or take.");
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || IsFakeClient(i) || !GetClientAuthId(i, AuthId_SteamID64, id, sizeof(id))) continue;
		bool admin = Owner(i) || CheckCommandAccess(i, "kaytos_sets", ADMFLAG_GENERIC, true);
		GetClientName(i, n, sizeof(n));
		FormatEx(s, sizeof(s), "[%s] %s%s", admin || IsPicked(i) ? "x" : "  ", n, admin ? " (admin)" : "");
		m.AddItem(id, s, admin ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	}
	StringMapSnapshot q = g_Picked.Snapshot();
	for (int i = 0; i < q.Length; i++) {
		q.GetKey(i, id, sizeof(id));
		if (ById(id)) continue;
		g_Picked.GetString(id, n, sizeof(n));
		FormatEx(s, sizeof(s), "[x] %s (not here now)", n);
		m.AddItem(id, s);
	}
	delete q;
	m.DisplayAt(c, at, MENU_TIME_FOREVER);
}

int ById(const char[] id)
{
	char o[32];
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i) && GetClientAuthId(i, AuthId_SteamID64, o, sizeof(o)) && StrEqual(o, id)) return i;
	return 0;
}

public int AccessHandler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Select && Owner(c)) {
		char id[32], n[64];
		m.GetItem(i, id, sizeof(id));
		int t = ById(id);
		if (g_Picked.GetString(id, n, sizeof(n))) {
			g_Picked.Remove(id);
			PrintToChat(c, " \x04[KAYTOS]\x01 %s can no longer use the sets.", n);
			if (t) Check(t);
		} else if (t) {
			GetClientName(t, n, sizeof(n));
			g_Picked.SetString(id, n);
			PrintToChat(c, " \x04[KAYTOS]\x01 %s can now use the sets.", n);
			PrintToChat(t, " \x04[KAYTOS]\x01 You can now use the sets: write \x04!sets\x01.");
		}
		SavePicked();
		ShowAccess(c, m.Selection);
	}
	return 0;
}

public Action Cmd_Menu(int c, int args) { if (c) Show(c); return Plugin_Handled; }

void Show(int c)
{
	if (!g_Ready) { PrintToChat(c, " \x04[KAYTOS]\x01 This comes with the next map."); return; }
	Menu m = new Menu(Handler);
	char s[64];
	m.SetTitle("Viewmodel");
	FormatEx(s, sizeof(s), "Distance: %s", g_DistName[g_Pos[c][0]]); m.AddItem("1", s);
	FormatEx(s, sizeof(s), "Side: %s", g_SideName[g_Pos[c][1]]); m.AddItem("2", s);
	FormatEx(s, sizeof(s), "Height: %s", g_HighName[g_Pos[c][2]]); m.AddItem("3", s);
	m.AddItem("4", "Position back to normal");
	m.Display(c, MENU_TIME_FOREVER);
}

public int Handler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Select) {
		char item[4]; m.GetItem(i, item, sizeof(item)); i = StringToInt(item);
		if (i == 1) g_Pos[c][0] = (g_Pos[c][0] + 1) % ND;
		else if (i == 2) g_Pos[c][1] = (g_Pos[c][1] + 1) % NS;
		else if (i == 3) g_Pos[c][2] = (g_Pos[c][2] + 1) % NH;
		else if (i == 4) g_Pos[c] = { 1, 1, 1 };
		else {
			g_Mode[c] = (g_Mode[c] + 1) % 4;
			int w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
			if (w > 0 && w < 2049 && g_OrigRef[w] == EntIndexToEntRef(w)) SetEntProp(w, Prop_Send, "m_nModelIndex", g_OrigModel[w]);
		}
		Save(c);
		Show(c);
	}
	return 0;
}

// writes down for some seconds, every tick, what is sent about the hands
void Log(int c, int vm, int w, int before, int want)
{
	if (--g_Log[c] < 0) return;
	float v[3], e[3]; GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v); GetClientEyePosition(c, e);
	LogToFileEx(g_LogFile, "t%d m%d set%d before%d want%d seq%d par%d cyc%.3f idle%.3f next%.3f skin%d fx%d v%.0f,%.0f hw%d", GetGameTickCount(), g_Mode[c], g_Set[c], before, want, GetEntProp(vm, Prop_Send, "m_nSequence"), GetEntProp(vm, Prop_Send, "m_nNewSequenceParity"), GetEntPropFloat(vm, Prop_Data, "m_flCycle"), GetEntPropFloat(w, Prop_Send, "m_flTimeWeaponIdle") - GetGameTime(), GetEntPropFloat(c, Prop_Send, "m_flNextAttack") - GetGameTime(), GetEntProp(vm, Prop_Send, "m_nSkin"), GetEntProp(vm, Prop_Send, "m_fEffects"), v[0], v[1], GetEntPropEnt(vm, Prop_Send, "m_hWeapon") == w);
}

public Action Cmd_Log(int args)
{
	BuildPath(Path_SM, g_LogFile, sizeof(g_LogFile), "logs/kt_view.log"); DeleteFile(g_LogFile);
	for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && !IsFakeClient(c)) g_Log[c] = 1280;
	return Plugin_Handled;
}

public Action Cmd_Sets(int c, int args) { if (c) ShowSets(c); return Plugin_Handled; }

void ShowSets(int c)
{
	if (!g_Ready) { PrintToChat(c, " \x04[KAYTOS]\x01 This comes with the next map."); return; }
	if (!May(c)) { PrintToChat(c, " \x04[KAYTOS]\x01 The sets are for admins and picked players."); return; }
	Menu m = new Menu(SetsHandler);
	char s[64];
	m.SetTitle("Sets");
	for (int i = 0; i < NSETS; i++) { FormatEx(s, sizeof(s), "%s%s", g_SetName[i], g_Set[c] == i ? "  <" : ""); m.AddItem("", s); }
	if (Owner(c)) m.AddItem("", "Who may use them");
	m.Display(c, MENU_TIME_FOREVER);
}

public int SetsHandler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Select) {
		if (i >= NSETS) { if (Owner(c)) ShowAccess(c, 0); return 0; }
		if (!May(c)) return 0;
		g_Set[c] = i;
		Save(c); Arms(c);
		ShowSets(c);
	}
	return 0;
}

public Action Cmd_Info(int args)
{
	PrintToServer("view: ready %d, own sounds given back %d", g_Ready, g_Heard);
	for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && !IsFakeClient(c)) {
		int vm = GetEntPropEnt(c, Prop_Send, "m_hViewModel"), w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
		char arms[PLATFORM_MAX_PATH]; GetEntPropString(c, Prop_Send, "m_szArmsModel", arms, sizeof(arms));
		PrintToServer("%N way %d pos %d%d%d set %d model %d skin %d kind %d arms '%s'", c, g_Mode[c], g_Pos[c][0], g_Pos[c][1], g_Pos[c][2], g_Set[c], vm > 0 ? GetEntProp(vm, Prop_Send, "m_nModelIndex") : -1, vm > 0 ? GetEntProp(vm, Prop_Send, "m_nSkin") : -1, w > 0 ? Kind(w) : -1, arms);
	}
	return Plugin_Handled;
}
