// KAYTOS Demo (CS:GO): GOTV records every mix by itself, so that there is a demo of each match.
//   - Starts with the knife round (or the mix, when there is none) and stops a few seconds after the end.
//   - !demo (admins): record right now, outside a mix; !demo again stops it.
//   - Files: csgo/demos/DATE_TIME_MAP.dem, the newest kt_demo_keep stay, older ones are deleted.
// Nobody can watch live over GOTV (tv_maxclients 0), so nobody can tell a hider's place to his friends. GOTV is a client of the
// server and takes one slot; it only comes with a map change after tv_enable was set.

#include <sourcemod>
#include <kaytos_mix>
#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS Demo (CS:GO)", author = "KAYTOS", description = "A demo of every match", version = "1.0.0", url = "https://kaytos.xyz" };

#define DIR "demos"
ConVar g_cvOn, g_cvKeep;
bool g_Rec, g_ByHand;
char g_File[PLATFORM_MAX_PATH];
int g_Since;
Handle g_hStop;

public void OnPluginStart()
{
	LoadTranslations("common.phrases");
	g_cvOn = CreateConVar("kt_demo", "1", "1 = record every mix", _, true, 0.0, true, 1.0);
	g_cvKeep = CreateConVar("kt_demo_keep", "30", "How many demos stay on the server", _, true, 1.0, true, 500.0);
	CreateConVar("kt_demo_rate", "64", "Pictures a second in a demo (32, 64 or 128): more is smoother, bigger and more work for the server", _, true, 16.0, true, 128.0);
	RegAdminCmd("sm_demo", Cmd_Demo, ADMFLAG_GENERIC, "Record a demo now, or stop it");
	RegServerCmd("kt_demo_info", Cmd_Info);
	Settings();
}

void Settings()
{
	Set("tv_enable", g_cvOn.IntValue);
	Set("tv_maxclients", 0);
	Set("tv_delay", 0);                       // nobody watches live; with a delay the end of a demo would be missing
	Set("tv_autorecord", 0);
	Set("tv_transmitall", 1);
	Set("tv_snapshotrate", FindConVar("kt_demo_rate").IntValue);
	Set("tv_advertise_watchable", 0);
	Set("spec_replay_enable", 0);             // with GOTV on, the game would show killer replays
	ConVar c = FindConVar("tv_title"); if (c != null) c.SetString("KAYTOS");
	c = FindConVar("tv_name"); if (c != null) c.SetString("KAYTOS TV");
}
void Set(const char[] name, int v) { ConVar c = FindConVar(name); if (c != null && c.IntValue != v) c.IntValue = v; }

public void OnMapStart() { g_Rec = g_ByHand = false; g_hStop = null; Settings(); }
public void OnConfigsExecuted() { Settings(); }
public void OnMapEnd() { if (g_Rec) End("map change"); }

int Tv() { for (int i = 1; i <= MaxClients; i++) if (IsClientConnected(i) && IsClientSourceTV(i)) return i; return 0; }

bool Begin(bool hand)
{
	if (g_hStop != null) { delete g_hStop; End("the next one begins"); }
	if (g_Rec) return true;
	if (!Tv()) { LogMessage("no demo: GOTV is not on yet (it comes with the next map)"); return false; }
	if (!DirExists(DIR)) CreateDirectory(DIR, 509);
	Clean();
	char t[32], map[64];
	FormatTime(t, sizeof(t), "%Y-%m-%d_%H-%M");
	GetCurrentMap(map, sizeof(map));
	int cut = FindCharInString(map, '/', true);
	FormatEx(g_File, sizeof(g_File), "%s/%s_%s", DIR, t, map[cut + 1]);
	ServerCommand("tv_record \"%s\"", g_File);
	g_Rec = true; g_ByHand = hand; g_Since = GetTime();
	LogMessage("demo starts: %s.dem", g_File);
	return true;
}

void End(const char[] why)
{
	if (!g_Rec) return;
	ServerCommand("tv_stoprecord");
	g_Rec = g_ByHand = false;
	LogMessage("demo ends (%s): %s.dem, %d seconds", why, g_File, GetTime() - g_Since);
}

// the newest ones stay
void Clean()
{
	ArrayList list = new ArrayList(ByteCountToCells(PLATFORM_MAX_PATH));
	DirectoryListing d = OpenDirectory(DIR);
	if (d == null) { delete list; return; }
	char f[PLATFORM_MAX_PATH];
	FileType kind;
	while (d.GetNext(f, sizeof(f), kind)) { int n = strlen(f); if (kind == FileType_File && n > 4 && StrEqual(f[n - 4], ".dem") && f[0] == '2') list.PushString(f); }
	delete d;
	list.Sort(Sort_Ascending, Sort_String);       // the name begins with the date
	while (list.Length >= g_cvKeep.IntValue) { list.GetString(0, f, sizeof(f)); Format(f, sizeof(f), "%s/%s", DIR, f); DeleteFile(f); list.Erase(0); }
	delete list;
}

public void KMix_OnKnifeRoundStart() { if (g_cvOn.BoolValue) Begin(false); }
public void KMix_OnMatchStarted() { if (g_cvOn.BoolValue) { if (g_Rec) { delete g_hStop; g_ByHand = false; } else Begin(false); } }
public void KMix_OnMatchFinished(int side) { Later(); }
public void KMix_OnMatchCanceled() { Later(); }
void Later()
{
	if (!g_Rec || g_ByHand) return;
	delete g_hStop;
	g_hStop = CreateTimer(6.0, Timer_Stop, _, TIMER_FLAG_NO_MAPCHANGE);
}
public Action Timer_Stop(Handle t) { g_hStop = null; PrintToChatAll(" \x04[KAYTOS]\x01 The demo of this match is saved."); End("match over"); return Plugin_Stop; }

public Action Cmd_Demo(int client, int args)
{
	if (g_Rec && !g_ByHand) { ReplyToCommand(client, "[KAYTOS] This match is being recorded already."); return Plugin_Handled; }
	if (g_Rec) { End("by hand"); ReplyToCommand(client, "[KAYTOS] Demo saved: %s.dem", g_File); return Plugin_Handled; }
	if (Begin(true)) ReplyToCommand(client, "[KAYTOS] Recording. !demo again stops it.");
	else ReplyToCommand(client, "[KAYTOS] GOTV comes with the next map change.");
	return Plugin_Handled;
}

public Action Cmd_Info(int args)
{
	PrintToServer("demo: GOTV %s, recording %d %s", Tv() ? "is here" : "is NOT here", g_Rec, g_Rec ? g_File : "");
	DirectoryListing d = OpenDirectory(DIR);
	if (d == null) return Plugin_Handled;
	char f[PLATFORM_MAX_PATH], p[PLATFORM_MAX_PATH];
	FileType kind;
	while (d.GetNext(f, sizeof(f), kind)) if (kind == FileType_File) { FormatEx(p, sizeof(p), "%s/%s", DIR, f); PrintToServer("demo: %s %.1f MB", f, FileSize(p) / 1048576.0); }
	delete d;
	return Plugin_Handled;
}
