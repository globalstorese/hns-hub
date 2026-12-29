// KAYTOS View (CS:GO): everybody has hands, knife, flash and smoke in the colours of his team (CT blue, T red, like the shirts).
//   !sets       the style, for each team by itself: CS:GO models, the models of CS 1.6, hybrid 1 (CS:GO's CT knife, 1.6 grenades)
//               or hybrid 2 (CS:GO's T knife, 1.6 grenades; tools/shirts/knifet.py). Each in the colours of the own team.
//   !viewmodel  moves it all: closer or further, right or left, lower; and "Hands when moving: still"
//
// A server can not change a player's own viewmodel settings (ClientCommand is refused), so these are models of our own with one extra
// bone above all others, moved by a few units (tools/shirts/setteam.py): one model for each position, skin 0 = CT, 1 = T. The hands
// follow the bones of the weapon; the 1.6 models have hands of their own and hide the others. The choices are kept in cookies.
// Still: the player's game adds the bob in CalcViewModelView, through the weapon that the viewmodel belongs to (m_hWeapon). Without
// one it adds nothing. The server itself does not need it: it takes the viewmodel from the player.
// The Marine set that was here before: commit 8fea11d (tools/shirts/setbuild.py, set16.py).
// sv_competitive_minspec must stay 1: it was 0 here for a while, to let viewmodel_offset_x/y/z go further, but that also lets go of
// cl_bobcycle. Who has that at 0.1 (many have, from old configs) then sees his hands shake 10 times a second when he runs.

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>
#include <clientprefs>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS View (CS:GO)", author = "KAYTOS", description = "Team sets and a menu for the viewmodel", version = "5.3.0", url = "https://kaytos.xyz" };

#define ND 4
#define NS 4
#define NH 2
#define NK 3
#define VERSION "v8"
#define NSTYLES 4
char g_StyleName[NSTYLES][] = { "CS:GO style", "1.6 style", "Hybrid 1 (CT knife, 1.6 nades)", "Hybrid 2 (T knife, 1.6 nades)" };
char g_Arms[2][] = { "models/weapons/kaytos/team_arms_ct_v8.mdl", "models/weapons/kaytos/team_arms_t_v8.mdl" };

char g_DistName[ND][] = { "Close", "Normal", "Far", "Very far" };
char g_SideName[NS][] = { "Right", "Normal", "Middle", "Left" };
char g_HighName[NH][] = { "Low", "Normal" };
char g_Ext[3][] = { "mdl", "vvd", "dx90.vtx" };
int g_Kind[NK] = { 'k', 'f', 's' };
char g_Mat[5][] = { "glove", "sleeve", "knife", "flash", "smoke" };
char g_Team[2][] = { "ct", "t" };

int g_Model[2][NK][ND][NS][NH];           // 0: CS:GO, 1: from 1.6
int g_ModelT[ND][NS][NH];                 // the T knife; it may be missing (0) until the server has been restarted: then it is the CT knife
bool g_HasT;
char g_MatOld[15][] = { "knife", "knife_m", "glove", "glove_m", "skin", "skin_m", "finger", "flash_body", "flash_body_m", "flash_top", "flash_spoon", "smoke_body", "smoke_body_m", "smoke_top", "smoke_spoon" };
int g_Pos[MAXPLAYERS + 1][3];
int g_Style[MAXPLAYERS + 1][2];            // for CT and for T
bool g_Still[MAXPLAYERS + 1];             // no bob
int g_Mode[MAXPLAYERS + 1];                // how it is shown, to find out which way is smooth: see Hook_Think

int g_Log[MAXPLAYERS + 1]; char g_LogFile[PLATFORM_MAX_PATH];
float g_Idle[MAXPLAYERS + 1], g_Next[MAXPLAYERS + 1];   // the real times, while the player's game is told others: see Hide
int g_IdleRef[MAXPLAYERS + 1] = { -1, ... };
int g_OrigRef[2049] = { -1, ... }, g_OrigView[2049];     // what a weapon looked like before us
bool g_Ready;
Handle g_Cookie, g_Cookie2;

public void OnPluginStart()
{
	RegConsoleCmd("sm_viewmodel", Cmd_Menu, "Move your hands and weapons, choose a set");
	RegConsoleCmd("sm_vm", Cmd_Menu, "Move your hands and weapons, choose a set");
	RegConsoleCmd("sm_sets", Cmd_Sets, "Choose a set");
	RegConsoleCmd("sm_set", Cmd_Sets, "Choose a set");
	RegConsoleCmd("sm_marine", Cmd_Sets, "Choose a set");
	RegServerCmd("kt_view_log", Cmd_Log);
	AddNormalSoundHook(Hook_Sound);
	RegServerCmd("kt_view_info", Cmd_Info);
	for (int i = 0; i <= MAXPLAYERS; i++) g_Pos[i] = { 1, 1, 1 };
	g_Cookie = RegClientCookie("kaytos_view_pos", "Position of hands and weapons", CookieAccess_Private);
	g_Cookie2 = RegClientCookie("kaytos_view_style", "Style of the sets for CT and T", CookieAccess_Private);
	HookEvent("player_spawn", Event_Spawn);
	CreateTimer(0.25, Timer_Follow, _, TIMER_REPEAT);
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) { OnClientPutInServer(i); if (AreClientCookiesCached(i)) OnClientCookiesCached(i); }
}

public void OnPluginEnd()
{
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) { Hook_Pre(i); Restore(i); }
}

bool NeedT(const char[] p) { if (!FileExists(p)) { g_HasT = false; return false; } AddFileToDownloadsTable(p); return true; }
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
	for (int t = 0; t < 2; t++) {
		FormatEx(p, sizeof(p), "models/weapons/kaytos/team_arms_%s_%s.mdl", g_Team[t], VERSION); Need(p);
		for (int i = 0; i < 5; i++) for (int f = 0; f < 2; f++) { FormatEx(p, sizeof(p), "materials/models/player/kaytos/team_%s_%s_%s.%s", g_Mat[i], g_Team[t], VERSION, f ? "vtf" : "vmt"); Need(p); }
		for (int i = 0; i < 15; i++) for (int f = 0; f < 2; f++) { FormatEx(p, sizeof(p), "materials/models/player/kaytos/old_%s_%s_%s.%s", g_MatOld[i], g_Team[t], VERSION, f ? "vtf" : "vmt"); Need(p); }
	}
	Need("materials/models/player/kaytos/team_glove_normal_v8.vtf"); Need("materials/models/player/kaytos/team_sleeve_normal_v8.vtf");
	// the shape (.vvd, .vtx) is the same for all positions: one copy, which the game finds by the name inside the .mdl files
	for (int e = 1; e < 3; e++) {
		FormatEx(p, sizeof(p), "models/weapons/kaytos/team_arms_%s.%s", VERSION, g_Ext[e]); Need(p);
		for (int r = 0; r < 2; r++) for (int k = 0; k < NK; k++) { FormatEx(p, sizeof(p), "models/weapons/kaytos/%s%c_%s.%s", r ? "r" : "", g_Kind[k], VERSION, g_Ext[e]); Need(p); }
	}
	for (int r = 0; r < 2; r++) for (int k = 0; k < NK; k++) for (int d = 0; d < ND; d++) for (int s = 0; s < NS; s++) for (int h = 0; h < NH; h++) {
		g_Model[r][k][d][s][h] = 0;
		FormatEx(p, sizeof(p), "models/weapons/kaytos/%s%c%d%d%d_%s.mdl", r ? "r" : "", g_Kind[k], d, s, h, VERSION); Need(p);
		if (!g_Ready) continue;
		FormatEx(p, sizeof(p), "models/weapons/kaytos/%s%c%d%d%d_%s.mdl", r ? "r" : "", g_Kind[k], d, s, h, VERSION);
		g_Model[r][k][d][s][h] = PrecacheModel(p, true);
	}
	g_HasT = true;
	for (int t = 0; t < 2; t++) for (int f = 0; f < 2; f++) { FormatEx(p, sizeof(p), "materials/models/player/kaytos/team_knifet_%s_%s.%s", g_Team[t], VERSION, f ? "vtf" : "vmt"); NeedT(p); }
	for (int e = 1; e < 3; e++) { FormatEx(p, sizeof(p), "models/weapons/kaytos/t_%s.%s", VERSION, g_Ext[e]); NeedT(p); }
	for (int d = 0; d < ND; d++) for (int s = 0; s < NS; s++) for (int h = 0; h < NH; h++) {
		g_ModelT[d][s][h] = 0;
		FormatEx(p, sizeof(p), "models/weapons/kaytos/t%d%d%d_%s.mdl", d, s, h, VERSION);
		if (NeedT(p) && g_Ready && g_HasT) g_ModelT[d][s][h] = PrecacheModel(p, true);
	}
	if (g_Ready) for (int i = 0; i < 2; i++) PrecacheModel(g_Arms[i], true);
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
	int d = s[0] - '0', q = s[1] - '0', h = s[2] - '0';
	g_Still[c] = strlen(s) > 3 && s[3] == '1';
	if (strlen(s) > 2 && d >= 0 && d < ND && q >= 0 && q < NS && h >= 0 && h < NH) { g_Pos[c][0] = d; g_Pos[c][1] = q; g_Pos[c][2] = h; }
	GetClientCookie(c, g_Cookie2, s, sizeof(s));
	for (int t = 0; t < 2; t++) g_Style[c][t] = strlen(s) > 1 && s[t] >= '0' && s[t] < '0' + NSTYLES ? s[t] - '0' : 0;
}

void Save(int c)
{
	char s[8], id[32];
	FormatEx(s, sizeof(s), "%d%d%d%d", g_Pos[c][0], g_Pos[c][1], g_Pos[c][2], g_Still[c]);
	SetClientCookie(c, g_Cookie, s);
	// into the database at once: otherwise it is only written when he leaves, and a restart of the server forgets it
	bool known = GetClientAuthId(c, AuthId_Engine, id, sizeof(id));
	if (known) SetAuthIdCookie(id, g_Cookie, s);
	FormatEx(s, sizeof(s), "%d%d", g_Style[c][0], g_Style[c][1]);
	SetClientCookie(c, g_Cookie2, s);
	if (known) SetAuthIdCookie(id, g_Cookie2, s);
}

int Side(int c) { return GetClientTeam(c) == CS_TEAM_T ? 1 : 0; }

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
	if (c < 1 || c > MaxClients || !IsClientInGame(c) || IsFakeClient(c) || !g_Ready || g_Mode[c] != 0 || !IsPlayerAlive(c)) return Plugin_Continue;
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

// as it was before us: only when the plugin goes
void Restore(int c)
{
	if (!IsPlayerAlive(c)) return;
	int vm = GetEntPropEnt(c, Prop_Send, "m_hViewModel"), w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
	if (vm < 1 || w < 1 || w > 2048 || g_OrigRef[w] != EntIndexToEntRef(w)) return;
	SetEntProp(w, Prop_Send, "m_iViewModelIndex", g_OrigView[w]);
	SetEntProp(vm, Prop_Send, "m_nModelIndex", g_OrigView[w]);
	SetEntProp(vm, Prop_Send, "m_nSkin", 0);
	SetEntPropEnt(vm, Prop_Send, "m_hWeapon", w);
	g_OrigRef[w] = -1;
}

public void Hook_Think(int c)
{
	if (!g_Ready || !IsPlayerAlive(c)) return;
	int vm = GetEntPropEnt(c, Prop_Send, "m_hViewModel"), w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
	if (vm < 1 || w < 1 || w > 2048) return;
	int k = Kind(w), t = Side(c), owner = g_Still[c] ? -1 : w;
	if (GetEntPropEnt(vm, Prop_Send, "m_hWeapon") != owner) SetEntPropEnt(vm, Prop_Send, "m_hWeapon", owner);
	if (k < 0) { if (GetEntProp(vm, Prop_Send, "m_nSkin") == 1) SetEntProp(vm, Prop_Send, "m_nSkin", 0); return; }
	int st = g_Style[c][t], want = st == 3 && k == 0 && g_HasT ? g_ModelT[g_Pos[c][0]][g_Pos[c][1]][g_Pos[c][2]] : g_Model[st == 1 || st >= 2 && k > 0 ? 1 : 0][k][g_Pos[c][0]][g_Pos[c][1]][g_Pos[c][2]], ref = EntIndexToEntRef(w);
	if (g_OrigRef[w] != ref) { g_OrigRef[w] = ref; g_OrigView[w] = GetEntProp(w, Prop_Send, "m_iViewModelIndex"); }
	// the weapon is told too which model it is shown with, so the player's game expects the same as the server
	if (GetEntProp(vm, Prop_Send, "m_nSkin") != t) SetEntProp(vm, Prop_Send, "m_nSkin", t);
	if (GetEntProp(w, Prop_Send, "m_iViewModelIndex") != want) SetEntProp(w, Prop_Send, "m_iViewModelIndex", want);
	int now = GetEntProp(vm, Prop_Send, "m_nModelIndex");
	if (now != want) SetEntProp(vm, Prop_Send, "m_nModelIndex", want);
	if (g_Log[c] > 0) Log(c, vm, w, now, want);
	Hide(c, w);
}

public void Event_Spawn(Event e, const char[] name, bool dont)
{
	int c = GetClientOfUserId(e.GetInt("userid"));
	if (!c || !g_Ready || IsFakeClient(c) || !IsPlayerAlive(c) || GetClientTeam(c) < CS_TEAM_T) return;
	Gloves(c);
	SetEntPropString(c, Prop_Send, "m_szArmsModel", g_Arms[Side(c)]);         // before he gets his knife, so that it comes with the right hands
	CreateTimer(0.3, Timer_Arms, GetClientUserId(c), TIMER_FLAG_NO_MAPCHANGE);
}

// teams also change without a spawn: the hands follow (knife and grenades do already)
public Action Timer_Follow(Handle t)
{
	if (g_Ready) for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && !IsFakeClient(c) && IsPlayerAlive(c)) Arms(c);
	return Plugin_Continue;
}

public Action Timer_Arms(Handle t, int id) { int c = GetClientOfUserId(id); if (c) Arms(c); return Plugin_Stop; }

// the player's own gloves would be drawn over ours
void Gloves(int c)
{
	int g = GetEntPropEnt(c, Prop_Send, "m_hMyWearables");
	if (g > MaxClients && IsValidEntity(g)) AcceptEntityInput(g, "KillHierarchy");
}

// in case something put other sleeves on: the game looks at them when a weapon is taken out, so the weapon is taken out again
void Arms(int c)
{
	if (!g_Ready || !IsClientInGame(c) || !IsPlayerAlive(c) || GetClientTeam(c) < CS_TEAM_T) return;
	Gloves(c);
	char a[PLATFORM_MAX_PATH];
	GetEntPropString(c, Prop_Send, "m_szArmsModel", a, sizeof(a));
	if (StrEqual(a, g_Arms[Side(c)])) return;
	SetEntPropString(c, Prop_Send, "m_szArmsModel", g_Arms[Side(c)]);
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

public void OnClientDisconnect(int c) { g_Pos[c] = { 1, 1, 1 }; g_Style[c] = { 0, 0 }; g_Mode[c] = 0; g_Still[c] = false; }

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
	FormatEx(s, sizeof(s), "Hands when moving: %s", g_Still[c] ? "Still" : "Normal"); m.AddItem("5", s);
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
		else if (i == 5) g_Still[c] = !g_Still[c];
		else if (i == 4) g_Pos[c] = { 1, 1, 1 };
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
	LogToFileEx(g_LogFile, "t%d m%d set%d before%d want%d seq%d par%d cyc%.3f idle%.3f next%.3f skin%d fx%d v%.0f,%.0f hw%d", GetGameTickCount(), g_Mode[c], g_Style[c][Side(c)], before, want, GetEntProp(vm, Prop_Send, "m_nSequence"), GetEntProp(vm, Prop_Send, "m_nNewSequenceParity"), GetEntPropFloat(vm, Prop_Data, "m_flCycle"), GetEntPropFloat(w, Prop_Send, "m_flTimeWeaponIdle") - GetGameTime(), GetEntPropFloat(c, Prop_Send, "m_flNextAttack") - GetGameTime(), GetEntProp(vm, Prop_Send, "m_nSkin"), GetEntProp(vm, Prop_Send, "m_fEffects"), v[0], v[1], GetEntPropEnt(vm, Prop_Send, "m_hWeapon") == w);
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
	Menu m = new Menu(SetsHandler);
	char s[96];
	m.SetTitle("Sets\nPick a team, then its style");
	FormatEx(s, sizeof(s), "CT set: %s", g_StyleName[g_Style[c][0]]); m.AddItem("", s);
	FormatEx(s, sizeof(s), "T set: %s", g_StyleName[g_Style[c][1]]); m.AddItem("", s);
	m.Display(c, MENU_TIME_FOREVER);
}

public int SetsHandler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Select) ShowStyles(c, i);
	return 0;
}

void ShowStyles(int c, int t)
{
	Menu m = new Menu(StyleHandler);
	char s[96], id[4];
	IntToString(t, id, sizeof(id));
	m.SetTitle(t ? "T set (red)" : "CT set (blue)");
	for (int i = 0; i < NSTYLES; i++) { FormatEx(s, sizeof(s), "%s%s", g_StyleName[i], g_Style[c][t] == i ? "  <" : ""); m.AddItem(id, s); }
	m.ExitBackButton = true;
	m.Display(c, MENU_TIME_FOREVER);
}

public int StyleHandler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Cancel && i == MenuCancel_ExitBack) ShowSets(c);
	else if (a == MenuAction_Select) {
		char id[4]; m.GetItem(i, id, sizeof(id));
		int t = StringToInt(id);
		g_Style[c][t] = i;
		Save(c);
		ShowStyles(c, t);
	}
	return 0;
}

public Action Cmd_Info(int args)
{
	PrintToServer("view: T knife %d", g_HasT);
	PrintToServer("view: ready %d, own sounds given back %d", g_Ready, g_Heard);
	for (int c = 1; c <= MaxClients; c++) if (IsClientInGame(c) && !IsFakeClient(c)) {
		int vm = GetEntPropEnt(c, Prop_Send, "m_hViewModel"), w = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
		char arms[PLATFORM_MAX_PATH]; GetEntPropString(c, Prop_Send, "m_szArmsModel", arms, sizeof(arms));
		PrintToServer("%N still %d pos %d%d%d style %d model %d skin %d kind %d arms '%s'", c, g_Still[c], g_Pos[c][0], g_Pos[c][1], g_Pos[c][2], g_Style[c][Side(c)], vm > 0 ? GetEntProp(vm, Prop_Send, "m_nModelIndex") : -1, vm > 0 ? GetEntProp(vm, Prop_Send, "m_nSkin") : -1, w > 0 ? Kind(w) : -1, arms);
	}
	return Plugin_Handled;
}
