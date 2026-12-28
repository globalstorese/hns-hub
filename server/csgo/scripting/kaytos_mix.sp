// KAYTOS Mix (CS:GO) - Hide'n'Seek match system.
// A port of OpenHNS HnsMatchSystem (CS 1.6, by OpenHNS) to SourceMod, made to play the
// same way: training / public / deathmatch / knife / mix modes, timer (wintime) and MR rules,
// pause, swap, restart, surrender, AFK pause, last-T grenades and rejoining your team.
//
// CS:GO differences, done the usual CS:GO HNS way:
//  - mp_freezetime stays 0: the plugin runs its own hide time (CTs frozen and blinded,
//    Ts run), then the round starts (the 1.6 "freeze end").
//  - The plugin ends rounds itself (mp_ignore_round_win_conditions 1).
//  - Team-mate collision uses mp_solid_teammates (1.6 used the semiclip module).

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>
#include <kaytos_mix>

#pragma semicolon 1
#pragma newdecls required

#define VERSION "1.1.1"

// text on the screen: channels, place and colours (T and CT as on the shirts, a little lighter to read well)
#define HUD_AFK 1
#define HUD_HEAD 2
#define HUD_T 3
#define HUD_CT 4
#define HUD_MID 5
#define HUD_X 0.015
#define RGB_HEAD 0xC8CDD6
#define RGB_T 0xFF6B6B
#define RGB_CT 0x8CBBFF
#define RGB_WAIT 0xFFC94D

public Plugin myinfo = {
	name = "KAYTOS Mix (CS:GO)",
	author = "KAYTOS (port of OpenHNS HnsMatchSystem)",
	description = "Hide'n'Seek match system: modes, mix rules, pause, surrender",
	version = VERSION,
	url = "https://kaytos.xyz"
};

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

enum Gameplay {
	GP_HNS = 0,
	GP_KNIFE,
	GP_TRAINING
};

KMixMode g_Mode = KMODE_TRAINING;
KMixRules g_Rules = KRULES_TIMER;
KMixState g_State = KSTATE_DISABLED;
KMixStatus g_Status = KSTATUS_NONE;
Gameplay g_Gameplay = GP_TRAINING;

// Mix teams A/B: index 1 and 2 (0 unused). g_TeamTT is the one playing T.
int g_TeamTT = KTEAM_A;
float g_SidesTime[3];
int g_SidesRounds[3];
int g_TeamSize;
int g_TeamSizeTT;
bool g_Leaved;
float g_RoundTime;          // time since hide time ended (counted in 0.25 s steps like 1.6)
StringMap g_LeaveData;      // SteamID -> mix team (KTEAM_A/KTEAM_B) of a player who left
bool g_InMatch[MAXPLAYERS + 1];
int g_MatchTeam[MAXPLAYERS + 1];   // mix team (KTEAM_A/KTEAM_B) at the last round start

// Round
bool g_RoundActive;         // win conditions are checked
bool g_Hide;                // hide time running
float g_HideEnd;
float g_RunStart;
Handle g_hHideTimer;
Handle g_hRoundTimer;
Handle g_hMixTimer;
Handle g_hPauseHud;
int g_HudOn[6];          // is something on this channel; counts down while it is taken away
bool g_bTeamsHadPlayers;

// Settings bound to cvars
ConVar g_cvRules, g_cvWintime, g_cvRounds, g_cvBoost, g_cvOneHp, g_cvFlash, g_cvSmoke, g_cvLast,
	g_cvDmRespawn, g_cvSurVoteTime, g_cvSurDelay, g_cvPrefix, g_cvWatcherFlag, g_cvHideSkill, g_cvHideBoost, g_cvRoundSkill, g_cvRoundBoost, g_cvHideTraining,
	g_cvKnifeHide;
ConVar g_cvSolidTeammates, g_cvAllTalk;

int g_Flash = 1;
int g_Smoke = 1;
int g_MaxRounds = 6;
float g_HideTime = 5.0;     // seconds
float g_RoundLen = 150.0;   // seconds after the hide time

// Last T grenades
enum { LAST_NO = 0, LAST_MENU, LAST_PICK };
int g_LastFlash;

// Surrender
bool g_SurStarted;
int g_SurInitiator;
float g_SurDelay;
int g_SurTime;
int g_SurYes, g_SurNo;
bool g_SurVoted[MAXPLAYERS + 1];
Handle g_hSurTimer;

// AFK
bool g_Afk[MAXPLAYERS + 1];
int g_AfkTimer[MAXPLAYERS + 1];
float g_AfkOrigin[MAXPLAYERS + 1][3];
int g_AfkCount;
Handle g_hAfkTimer;

// Misc per player
bool g_NoPlay[MAXPLAYERS + 1];
int g_SpecBack[MAXPLAYERS + 1];
float g_Checkpoint[MAXPLAYERS + 1][3];
bool g_HasCheckpoint[MAXPLAYERS + 1];
int g_SavedAllTalk = 0;

// Forwards
GlobalForward g_fwKnifeStart, g_fwKnifeEnd;
GlobalForward g_fwMatchStarted, g_fwMatchFinished, g_fwMatchCanceled, g_fwResetRound, g_fwRoundStart,
	g_fwFreezeEnd, g_fwRoundEnd, g_fwLeave, g_fwJoin, g_fwPlayerJoin;

// Chat commands: name -> function id
StringMap g_Cmds;

typedef CmdFunc = function void (int client, const char[] args);

static const char g_RemoveEntities[][] = {
	"func_bomb_target", "func_hostage_rescue", "hostage_entity", "info_hostage_spawn",
	"func_buyzone", "func_escapezone", "func_vip_safetyzone", "info_vip_start", "weapon_c4"
};

// ---------------------------------------------------------------------------
// Start
// ---------------------------------------------------------------------------

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max) {
	CreateNative("KMix_GetMode", Native_GetMode);
	CreateNative("KMix_GetRules", Native_GetRules);
	CreateNative("KMix_GetState", Native_GetState);
	CreateNative("KMix_GetStatus", Native_GetStatus);
	CreateNative("KMix_GetTeamTT", Native_GetTeamTT);
	CreateNative("KMix_GetScore", Native_GetScore);
	CreateNative("KMix_GetRounds", Native_GetRounds);
	CreateNative("KMix_GetRoundTime", Native_GetRoundTime);
	CreateNative("KMix_GetRoundLength", Native_GetRoundLength);
	CreateNative("KMix_InHideTime", Native_InHideTime);
	CreateNative("KMix_SetTimerRules", Native_SetTimerRules);
	CreateNative("KMix_StartMatch", Native_StartMatch);
	CreateNative("KMix_Pause", Native_Pause);
	CreateNative("KMix_Unpause", Native_Unpause);
	CreateNative("KMix_StopMatch", Native_StopMatch);
	CreateNative("KMix_IsWatcher", Native_IsWatcher);
	CreateNative("KMix_StartKnifeRound", Native_StartKnifeRound);
	RegPluginLibrary("kaytos_mix");
	return APLRes_Success;
}

public void OnPluginStart() {
	g_cvRules = CreateConVar("hns_rules", "1", "Match rules (0 - MR, 1 - Timer)", _, true, 0.0, true, 1.0);
	g_cvWintime = CreateConVar("hns_wintime", "10", "Minutes to survive as T to win (Timer)", _, true, 0.0, true, 30.0);
	g_cvRounds = CreateConVar("hns_rounds", "6", "Match rounds per side (MR)", _, true, 0.0, true, 10.0);
	g_cvBoost = CreateConVar("hns_boost", "0", "Boost mode (0 skill / 1 boost)", _, true, 0.0, true, 1.0);
	g_cvOneHp = CreateConVar("hns_onehpmode", "0", "One hp mode (0/1)", _, true, 0.0, true, 1.0);
	g_cvFlash = CreateConVar("hns_flash", "1", "Flashbangs for T", _, true, 0.0, true, 10.0);
	g_cvSmoke = CreateConVar("hns_smoke", "1", "Smoke grenades for T", _, true, 0.0, true, 10.0);
	g_cvLast = CreateConVar("hns_last", "1", "Offer extra grenades to the last T (0/1)", _, true, 0.0, true, 1.0);
	g_cvDmRespawn = CreateConVar("hns_dmrespawn", "3", "Deathmatch respawn time", _, true, 0.0, true, 10.0);
	g_cvSurVoteTime = CreateConVar("hns_survotetime", "10", "Surrender vote time", _, true, 0.0, true, 20.0);
	g_cvSurDelay = CreateConVar("hns_surtimedelay", "120", "Seconds before a surrender vote is allowed", _, true, 0.0);
	g_cvPrefix = CreateConVar("hns_prefix", "KAYTOS", "Chat prefix");
	g_cvWatcherFlag = CreateConVar("hns_watcher_flag", "f", "Watcher admin flag (SourceMod flag letter)");
	CreateConVar("hns_fullwatcher_flag", "m", "Full watcher admin flag (kept for 1.6 configs)");
	CreateConVar("hns_admin_flag", "d", "Admin flag (kept for 1.6 configs)");
	g_cvHideSkill = CreateConVar("hns_hidetime_skill", "5", "Hide time (CTs frozen) in skill mode, seconds", _, true, 0.0, true, 60.0);
	g_cvHideBoost = CreateConVar("hns_hidetime_boost", "15", "Hide time in boost mode, seconds", _, true, 0.0, true, 60.0);
	g_cvRoundSkill = CreateConVar("hns_roundtime_skill", "2.5", "Round time in skill mode, minutes", _, true, 0.5, true, 30.0);
	g_cvRoundBoost = CreateConVar("hns_roundtime_boost", "3.5", "Round time in boost mode, minutes", _, true, 0.5, true, 30.0);
	g_cvHideTraining = CreateConVar("hns_hidetime_training", "0", "Hide time in training", _, true, 0.0, true, 60.0);
	g_cvKnifeHide = CreateConVar("hns_hidetime_knife", "3", "Hide time in the knife round", _, true, 0.0, true, 60.0);
	AutoExecConfig(true, "kaytos_mix");

	g_cvSolidTeammates = FindConVar("mp_solid_teammates");
	g_cvAllTalk = FindConVar("sv_alltalk");

	g_LeaveData = new StringMap();
	g_Cmds = new StringMap();
	RegisterChatCommands();

	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("round_end", Event_RoundEnd);
	HookEvent("player_spawn", Event_PlayerSpawn);
	HookEvent("player_death", Event_PlayerDeath);
	HookEvent("player_blind", Event_PlayerBlind);
	HookEvent("player_team", Event_PlayerTeam);

	AddCommandListener(Cmd_JoinTeam, "jointeam");
	AddCommandListener(Cmd_BlockTeamMenu, "chooseteam");
	AddCommandListener(Cmd_Kill, "kill");
	AddCommandListener(Cmd_Kill, "explode");
	AddNormalSoundHook(Hook_Sound);

	RegConsoleCmd("sm_mix", Cmd_Console_Mix, "Hide'n'Seek match menu");
	RegServerCmd("kt_dm", Cmd_ServerDm, "Training to deathmatch (the bots ask for it: nobody can be hurt in training)");

	g_fwMatchStarted = new GlobalForward("KMix_OnMatchStarted", ET_Ignore);
	g_fwKnifeStart = new GlobalForward("KMix_OnKnifeRoundStart", ET_Ignore);
	g_fwKnifeEnd = new GlobalForward("KMix_OnKnifeRoundEnd", ET_Ignore, Param_Cell);
	g_fwMatchFinished = new GlobalForward("KMix_OnMatchFinished", ET_Ignore, Param_Cell);
	g_fwMatchCanceled = new GlobalForward("KMix_OnMatchCanceled", ET_Ignore);
	g_fwResetRound = new GlobalForward("KMix_OnMatchResetRound", ET_Ignore);
	g_fwRoundStart = new GlobalForward("KMix_OnRoundStart", ET_Ignore);
	g_fwFreezeEnd = new GlobalForward("KMix_OnFreezeEnd", ET_Ignore);
	g_fwRoundEnd = new GlobalForward("KMix_OnRoundEnd", ET_Ignore, Param_Cell);
	g_fwLeave = new GlobalForward("KMix_OnPlayerLeaveInMatch", ET_Ignore, Param_Cell);
	g_fwJoin = new GlobalForward("KMix_OnPlayerJoinInMatch", ET_Ignore, Param_Cell, Param_Cell);
	g_fwPlayerJoin = new GlobalForward("KMix_OnPlayerJoin", ET_Hook, Param_Cell, Param_CellByRef);

	CreateTimer(0.25, Timer_Hud, _, TIMER_REPEAT);
	for (int i = 1; i < 6; i++) g_HudOn[i] = 4;          // of the plugin before a reload
	RegServerCmd("kt_mix_info", Cmd_MixInfo, "Is a mix running");
	RegServerCmd("kt_mixhud_test", Cmd_HudTest, "Shows the look of the match timer for 30 seconds");
	CreateTimer(30.0, Timer_CheckEmpty, _, TIMER_REPEAT);

	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i)) OnClientPutInServer(i);
	}
}

public void OnMapStart() {
	g_RoundActive = false;
	g_Hide = false;
	g_hHideTimer = null;
	g_hRoundTimer = null;
	g_hMixTimer = null;
	g_hPauseHud = null;
	g_hSurTimer = null;
	g_hAfkTimer = null;
	PrecacheSound("buttons/blip1.wav");
	ServerCommand("exec sourcemod/kaytos/matchsystem.cfg");
	CreateTimer(0.5, Timer_DelayedMode, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_DelayedMode(Handle t) {
	MatchResetData(true);
	g_Rules = g_cvRules.IntValue ? KRULES_TIMER : KRULES_MR;
	g_Status = KSTATUS_NONE;
	TrainingStart();
	return Plugin_Stop;
}

public void OnClientPutInServer(int client) {
	g_NoPlay[client] = false;
	g_SpecBack[client] = CS_TEAM_NONE;
	g_HasCheckpoint[client] = false;
	g_Afk[client] = false;
	g_AfkTimer[client] = 0;
	g_SurVoted[client] = false;
	g_InMatch[client] = false;
	g_MatchTeam[client] = 0;
	SDKHook(client, SDKHook_OnTakeDamage, Hook_TakeDamage);
	if (!IsFakeClient(client)) {
		CreateTimer(1.0, Timer_AutoJoin, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	}
}

public void OnClientDisconnect(int client) {
	if (!IsClientInGame(client)) return;
	switch (g_Mode) {
		case KMODE_MIX: MixPlayerLeave(client);
		default: g_InMatch[client] = false;
	}
	g_NoPlay[client] = false;
	g_SpecBack[client] = CS_TEAM_NONE;
	g_Afk[client] = false;
	g_SurVoted[client] = false;
	RequestFrame(Frame_CheckRoundEnd);
}

// ---------------------------------------------------------------------------
// Chat output (1.6 colours: ^3 team colour -> light blue, ^4 green)
// ---------------------------------------------------------------------------

void ChatAll(const char[] fmt, any ...) {
	char msg[256], prefix[32];
	VFormat(msg, sizeof(msg), fmt, 2);
	g_cvPrefix.GetString(prefix, sizeof(prefix));
	PrintToChatAll(" \x01[\x0B%s\x01] %s", prefix, msg);
}

void Chat(int client, const char[] fmt, any ...) {
	if (client <= 0 || !IsClientInGame(client)) return;
	char msg[256], prefix[32];
	SetGlobalTransTarget(client);
	VFormat(msg, sizeof(msg), fmt, 3);
	g_cvPrefix.GetString(prefix, sizeof(prefix));
	PrintToChat(client, " \x01[\x0B%s\x01] %s", prefix, msg);
}

void CenterAll(const char[] fmt, any ...) {
	char msg[256];
	VFormat(msg, sizeof(msg), fmt, 2);
	PrintCenterTextAll("%s", msg);
}

void SoundAll(const char[] sample) {
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i) && !IsFakeClient(i)) ClientCommand(i, "playgamesound %s", sample);
	}
}

void FormatTimeMs(float time, char[] out, int len, bool withPart = true) {
	if (time < 0.0) time = 0.0;
	int minutes = RoundToFloor(time / 60.0);
	float seconds = time - float(minutes) * 60.0;
	if (withPart) {
		int whole = RoundToFloor(seconds);
		int part = RoundToFloor((seconds - float(whole)) * 10.0);
		Format(out, len, "%02d:%02d.%d", minutes, whole, part);
	} else {
		Format(out, len, "%02d:%02d", minutes, RoundToFloor(seconds));
	}
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

bool IsValidPlayer(int client) {
	return client > 0 && client <= MaxClients && IsClientInGame(client);
}

int CountTeam(int team, bool aliveOnly) {
	int n;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i) && GetClientTeam(i) == team && (!aliveOnly || IsPlayerAlive(i))) n++;
	}
	return n;
}

int PlayersInMatch(int ignore = 0) {
	int n;
	for (int i = 1; i <= MaxClients; i++) {
		if (i == ignore || !IsClientInGame(i) || IsClientSourceTV(i)) continue;
		int t = GetClientTeam(i);
		if (t == CS_TEAM_T || t == CS_TEAM_CT) n++;
	}
	return n;
}

int OtherTeam(int team) {
	return team == KTEAM_A ? KTEAM_B : KTEAM_A;
}

bool HasFlagCvar(int client, ConVar cv) {
	if (client == 0) return true;
	if (!IsValidPlayer(client)) return false;
	char flags[8];
	cv.GetString(flags, sizeof(flags));
	int bits = ReadFlagString(flags);
	int user = GetUserFlagBits(client);
	return (user & ADMFLAG_ROOT) != 0 || (bits != 0 && (user & bits) != 0);
}

bool IsWatcher(int client) {
	return HasFlagCvar(client, g_cvWatcherFlag);
}

bool CheckWatcher(int client) {
	if (IsWatcher(client)) return true;
	Chat(client, "You have no access to this command.");
	return false;
}

void SetGodmode(int client, bool on) {
	SetEntProp(client, Prop_Data, "m_takedamage", on ? 0 : 2, 1);
}

void StripWeapons(int client) {
	for (int slot = 0; slot < 6; slot++) {
		int weapon;
		int guard;
		while ((weapon = GetPlayerWeaponSlot(client, slot)) != -1 && guard++ < 10) {
			RemovePlayerItem(client, weapon);
			AcceptEntityInput(weapon, "Kill");
		}
	}
}

void GiveGrenades(int client, const char[] classname, int count) {
	if (count < 1) return;
	int weapon = GivePlayerItem(client, classname);
	if (weapon == -1) return;
	int ammoType = GetEntProp(weapon, Prop_Send, "m_iPrimaryAmmoType");
	if (ammoType > 0) SetEntProp(client, Prop_Send, "m_iAmmo", count, _, ammoType);
}

int GrenadeCount(int client, const char[] classname) {
	int weapon = -1;
	char cls[32];
	for (int i = 0; i < GetEntPropArraySize(client, Prop_Send, "m_hMyWeapons"); i++) {
		int w = GetEntPropEnt(client, Prop_Send, "m_hMyWeapons", i);
		if (w != -1 && GetEntityClassname(w, cls, sizeof(cls)) && StrEqual(cls, classname)) {
			weapon = w;
			break;
		}
	}
	if (weapon == -1) return 0;
	int ammoType = GetEntProp(weapon, Prop_Send, "m_iPrimaryAmmoType");
	return ammoType > 0 ? GetEntProp(client, Prop_Send, "m_iAmmo", _, ammoType) : 1;
}

void AddGrenade(int client, const char[] classname) {
	int have = GrenadeCount(client, classname);
	if (have <= 0) {
		GivePlayerItem(client, classname);
		return;
	}
	char cls[32];
	for (int i = 0; i < GetEntPropArraySize(client, Prop_Send, "m_hMyWeapons"); i++) {
		int w = GetEntPropEnt(client, Prop_Send, "m_hMyWeapons", i);
		if (w != -1 && GetEntityClassname(w, cls, sizeof(cls)) && StrEqual(cls, classname)) {
			int ammoType = GetEntProp(w, Prop_Send, "m_iPrimaryAmmoType");
			if (ammoType > 0) SetEntProp(client, Prop_Send, "m_iAmmo", have + 1, _, ammoType);
			return;
		}
	}
}

bool IsKnife(int weapon) {
	if (weapon <= MaxClients || !IsValidEntity(weapon)) return false;
	char cls[32];
	GetEntityClassname(weapon, cls, sizeof(cls));
	return StrContains(cls, "knife") != -1 || StrContains(cls, "bayonet") != -1;
}

void SetTeam(int client, int team) {
	if (!IsValidPlayer(client) || GetClientTeam(client) == team) return;
	if (team == CS_TEAM_SPECTATOR || GetClientTeam(client) <= CS_TEAM_SPECTATOR) {
		ChangeClientTeam(client, team);
	} else {
		CS_SwitchTeam(client, team);
		if (IsPlayerAlive(client)) ForcePlayerSuicide(client);
	}
}

void JoinTeamAndRespawn(int client, int team) {
	if (!IsValidPlayer(client) || (team != CS_TEAM_T && team != CS_TEAM_CT)) return;
	if (GetClientTeam(client) <= CS_TEAM_SPECTATOR) ChangeClientTeam(client, team);
	else if (GetClientTeam(client) != team) CS_SwitchTeam(client, team);
	if (!IsPlayerAlive(client)) CreateTimer(0.2, Timer_Respawn, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_Respawn(Handle t, int userid) {
	int client = GetClientOfUserId(userid);
	if (IsValidPlayer(client) && !IsPlayerAlive(client)) {
		int team = GetClientTeam(client);
		if (team == CS_TEAM_T || team == CS_TEAM_CT) CS_RespawnPlayer(client);
	}
	return Plugin_Stop;
}

void TransferToSpec(int client) {
	if (IsPlayerAlive(client)) ForcePlayerSuicide(client);
	ChangeClientTeam(client, CS_TEAM_SPECTATOR);
}

int JoinPriority() {
	int t = CountTeam(CS_TEAM_T, false);
	int ct = CountTeam(CS_TEAM_CT, false);
	if (t < ct) return CS_TEAM_T;
	if (ct < t) return CS_TEAM_CT;
	return GetRandomInt(0, 1) ? CS_TEAM_T : CS_TEAM_CT;
}

void SwapAllPlayers() {
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i)) continue;
		int t = GetClientTeam(i);
		if (t == CS_TEAM_T) CS_SwitchTeam(i, CS_TEAM_CT);
		else if (t == CS_TEAM_CT) CS_SwitchTeam(i, CS_TEAM_T);
	}
	int scoreT = CS_GetTeamScore(CS_TEAM_T);
	int scoreCT = CS_GetTeamScore(CS_TEAM_CT);
	CS_SetTeamScore(CS_TEAM_T, scoreCT);
	SetTeamScore(CS_TEAM_T, scoreCT);
	CS_SetTeamScore(CS_TEAM_CT, scoreT);
	SetTeamScore(CS_TEAM_CT, scoreT);
}

void RemoveObjectives() {
	char cls[64];
	int max = GetMaxEntities();
	for (int ent = MaxClients + 1; ent < max; ent++) {
		if (!IsValidEdict(ent) || !GetEdictClassname(ent, cls, sizeof(cls))) continue;
		for (int i = 0; i < sizeof(g_RemoveEntities); i++) {
			if (StrEqual(cls, g_RemoveEntities[i])) {
				AcceptEntityInput(ent, "Kill");
				break;
			}
		}
	}
}

void ExecModeCfg(KMixMode mode) {
	switch (mode) {
		case KMODE_TRAINING: ServerCommand("exec sourcemod/kaytos/mode/training.cfg");
		case KMODE_KNIFE: ServerCommand("exec sourcemod/kaytos/mode/knife.cfg");
		case KMODE_PUB: ServerCommand("exec sourcemod/kaytos/mode/public.cfg");
		case KMODE_DM: ServerCommand("exec sourcemod/kaytos/mode/deathmatch.cfg");
		case KMODE_MIX: ServerCommand("exec sourcemod/kaytos/mode/match.cfg");
	}
}

// Skill / boost settings for public rounds and the mix (1.6 loadMapCFG).
void LoadMapCfg() {
	if (g_cvBoost.BoolValue) {
		g_HideTime = g_cvHideBoost.FloatValue;
		g_RoundLen = g_cvRoundBoost.FloatValue * 60.0;
		g_Flash = 3;
		g_Smoke = 1;
	} else {
		g_HideTime = g_cvHideSkill.FloatValue;
		g_RoundLen = g_cvRoundSkill.FloatValue * 60.0;
		g_Flash = g_cvFlash.IntValue > 0 ? g_cvFlash.IntValue : 1;
		g_Smoke = g_cvSmoke.IntValue > 0 ? g_cvSmoke.IntValue : 1;
	}
}

// Team mates pass through each other in skill mode, everyone is solid in boost and training.
void SetSemiclip(bool teammatesPass) {
	if (g_cvSolidTeammates != null) g_cvSolidTeammates.IntValue = teammatesPass ? 0 : 1;
}

void RestartRound(float delay = 0.5) {
	if (g_Mode == KMODE_MIX) MixRestartRound();
	EndRound(CS_TEAM_NONE, delay);
}

void EndRound(int winner, float delay) {
	g_RoundActive = false;
	delete g_hRoundTimer;
	CSRoundEndReason reason = winner == CS_TEAM_T ? CSRoundEnd_TerroristWin : winner == CS_TEAM_CT ? CSRoundEnd_CTWin : CSRoundEnd_Draw;
	if (winner == CS_TEAM_T || winner == CS_TEAM_CT) {
		int score = CS_GetTeamScore(winner) + 1;
		CS_SetTeamScore(winner, score);
		SetTeamScore(winner, score);
	}
	CS_TerminateRound(delay, reason, false);
}

// ---------------------------------------------------------------------------
// Gameplay (1.6 gameplay_hns / gameplay_knife / gameplay_training)
// ---------------------------------------------------------------------------

void ChangeGameplay(Gameplay gp) {
	g_Gameplay = gp;
	switch (gp) {
		case GP_HNS: {
			// Boost: everyone solid. Skill / deathmatch: team mates pass through each other.
			SetSemiclip(!g_cvBoost.BoolValue || g_Mode == KMODE_DM);
		}
		case GP_TRAINING: {
			SetSemiclip(g_State == KSTATE_PAUSED);
		}
		case GP_KNIFE: {
			SetSemiclip(true);
		}
	}
}

void SetRole(int client) {
	if (!IsValidPlayer(client) || !IsPlayerAlive(client)) return;
	SetRoleWeapons(client);
	SetRoleState(client);
}

void SetRoleWeapons(int client) {
	if (!IsValidPlayer(client) || !IsPlayerAlive(client)) return;
	StripWeapons(client);
	GivePlayerItem(client, "weapon_knife");
	if (g_Gameplay == GP_HNS && GetClientTeam(client) == CS_TEAM_T) {
		GiveGrenades(client, "weapon_flashbang", g_Flash);
		GiveGrenades(client, "weapon_smokegrenade", g_Smoke);
	}
}

void SetRoleState(int client) {
	if (!IsValidPlayer(client) || !IsPlayerAlive(client)) return;
	SetGodmode(client, g_Gameplay == GP_TRAINING);
	SetEntProp(client, Prop_Send, "m_ArmorValue", 0);
	SetEntProp(client, Prop_Send, "m_bHasHelmet", 0);
	if (g_Gameplay == GP_HNS && g_cvOneHp.BoolValue) SetEntityHealth(client, 1);
	// Spawned during the hide time: a CT waits frozen and blind.
	if (g_Hide && GetClientTeam(client) == CS_TEAM_CT) FreezeCT(client, true);
}

void FreezeCT(int client, bool freeze) {
	if (!IsValidPlayer(client) || !IsPlayerAlive(client)) return;
	SetEntityMoveType(client, freeze ? MOVETYPE_NONE : MOVETYPE_WALK);
	ScreenFade(client, freeze);
}

void ScreenFade(int client, bool dark) {
	if (IsFakeClient(client)) return;
	int clients[1];
	clients[0] = client;
	Handle msg = StartMessage("Fade", clients, 1, USERMSG_RELIABLE);
	if (msg == null) return;
	int color[4] = { 0, 0, 0, 255 };
	if (GetUserMessageType() == UM_Protobuf) {
		Protobuf pb = UserMessageToProtobuf(msg);
		pb.SetInt("duration", dark ? 0 : 300);
		pb.SetInt("hold_time", dark ? 10000 : 0);
		pb.SetInt("flags", dark ? (0x0010 | 0x0008) : (0x0001 | 0x0010));
		pb.SetColor("clr", color);
	} else {
		BfWrite bf = UserMessageToBfWrite(msg);
		bf.WriteShort(dark ? 0 : 300);
		bf.WriteShort(dark ? 10000 : 0);
		bf.WriteShort(dark ? (0x0010 | 0x0008) : (0x0001 | 0x0010));
		bf.WriteByte(0); bf.WriteByte(0); bf.WriteByte(0); bf.WriteByte(255);
	}
	EndMessage();
}

// Ts cannot use the knife; everyone stabs with the right button (left = right like 1.6).
public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon) {
	if (!IsPlayerAlive(client)) return Plugin_Continue;
	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (!IsKnife(active)) return Plugin_Continue;
	if (g_Gameplay == GP_HNS && GetClientTeam(client) == CS_TEAM_T) {
		if (buttons & (IN_ATTACK | IN_ATTACK2)) {
			buttons &= ~(IN_ATTACK | IN_ATTACK2);
			return Plugin_Changed;
		}
		return Plugin_Continue;
	}
	if ((g_Mode != KMODE_TRAINING || g_Gameplay == GP_KNIFE) && (buttons & IN_ATTACK)) {
		buttons = (buttons & ~IN_ATTACK) | IN_ATTACK2;
		return Plugin_Changed;
	}
	return Plugin_Continue;
}

// Ts make no footstep sounds in HNS.
public Action Hook_Sound(int clients[MAXPLAYERS], int &numClients, char sample[PLATFORM_MAX_PATH], int &entity,
	int &channel, float &volume, int &level, int &pitch, int &flags, char soundEntry[PLATFORM_MAX_PATH], int &seed) {
	if (g_Gameplay != GP_HNS || entity < 1 || entity > MaxClients || !IsClientInGame(entity)) return Plugin_Continue;
	if (GetClientTeam(entity) != CS_TEAM_T) return Plugin_Continue;
	if (StrContains(sample, "footsteps") != -1 || StrContains(soundEntry, "footsteps", false) != -1 || StrContains(soundEntry, "Default.Step", false) != -1) {
		return Plugin_Stop;
	}
	return Plugin_Continue;
}

public Action Hook_TakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype) {
	// Ts never hurt anyone in HNS (knife blocked anyway; this also covers grenade damage).
	if (g_Gameplay == GP_HNS && IsValidPlayer(attacker) && attacker != victim && GetClientTeam(attacker) == CS_TEAM_T) {
		return Plugin_Handled;
	}
	if (g_Gameplay == GP_TRAINING || g_State == KSTATE_PAUSED) {
		return Plugin_Handled;
	}
	return Plugin_Continue;
}

// Ts and spectators are never blinded.
public void Event_PlayerBlind(Event e, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(e.GetInt("userid"));
	if (!IsValidPlayer(client)) return;
	int team = GetClientTeam(client);
	if (team == CS_TEAM_T || team == CS_TEAM_SPECTATOR) {
		SetEntPropFloat(client, Prop_Send, "m_flFlashMaxAlpha", 0.5);
		SetEntPropFloat(client, Prop_Send, "m_flFlashDuration", 0.0);
	}
}

// ---------------------------------------------------------------------------
// Rounds
// ---------------------------------------------------------------------------

public void Event_RoundStart(Event e, const char[] name, bool dontBroadcast) {
	RemoveObjectives();
	delete g_hHideTimer;
	delete g_hRoundTimer;
	g_RoundActive = false;
	g_Hide = false;
	g_RunStart = 0.0;
	g_LastFlash = LAST_NO;
	g_bTeamsHadPlayers = CountTeam(CS_TEAM_T, false) > 0 && CountTeam(CS_TEAM_CT, false) > 0;

	float hide = g_HideTime;
	if (g_Mode == KMODE_TRAINING || g_State == KSTATE_PAUSED) hide = g_cvHideTraining.FloatValue;
	else if (g_Mode == KMODE_KNIFE) hide = g_cvKnifeHide.FloatValue;

	// Round clock on the HUD: hide time + round time (training has no clock that matters).
	if (g_Mode != KMODE_TRAINING && g_Mode != KMODE_DM) {
		GameRules_SetProp("m_iRoundTime", RoundToCeil(hide + g_RoundLen));
	} else {
		GameRules_SetProp("m_iRoundTime", 60 * 60);
	}

	switch (g_Mode) {
		case KMODE_MIX: MixRoundStart();
		case KMODE_KNIFE: KnifeRoundStart();
	}
	Call_StartForward(g_fwRoundStart);
	Call_Finish();

	if (hide > 0.0) {
		g_Hide = true;
		g_HideEnd = GetGameTime() + hide;
		for (int i = 1; i <= MaxClients; i++) {
			if (IsClientInGame(i) && GetClientTeam(i) == CS_TEAM_CT) FreezeCT(i, true);
		}
		g_hHideTimer = CreateTimer(hide, Timer_HideEnd, _, TIMER_FLAG_NO_MAPCHANGE);
		CreateTimer(1.0, Timer_HideCountdown, _, TIMER_FLAG_NO_MAPCHANGE | TIMER_REPEAT);
	} else {
		FreezeEnd();
	}
}

public Action Timer_HideCountdown(Handle t) {
	if (!g_Hide) return Plugin_Stop;
	int left = RoundToCeil(g_HideEnd - GetGameTime());
	if (left <= 0) return Plugin_Stop;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || IsFakeClient(i)) continue;
		int team = GetClientTeam(i);
		if (team == CS_TEAM_CT) HudLine(i, HUD_MID, -1.0, 0.27, RGB_CT, "Ts are hiding   %d", left);
		else if (team == CS_TEAM_T) HudLine(i, HUD_MID, -1.0, 0.27, RGB_T, "Hide!   %d", left);
	}
	return Plugin_Continue;
}

public Action Timer_HideEnd(Handle t) {
	g_hHideTimer = null;
	FreezeEnd();
	return Plugin_Stop;
}

// 1.6 "freeze end": the round runs, the timer counts.
void FreezeEnd() {
	g_Hide = false;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i) && GetClientTeam(i) == CS_TEAM_CT && IsPlayerAlive(i)) FreezeCT(i, false);
	}
	g_RunStart = GetGameTime();
	g_RoundActive = (g_Mode != KMODE_TRAINING && g_Mode != KMODE_DM && g_State != KSTATE_PAUSED);
	if (g_RoundActive) {
		delete g_hRoundTimer;
		g_hRoundTimer = CreateTimer(g_RoundLen, Timer_RoundTimeUp, _, TIMER_FLAG_NO_MAPCHANGE);
	}
	if (g_Mode == KMODE_MIX) MixFreezeEnd();
	Call_StartForward(g_fwFreezeEnd);
	Call_Finish();
	CheckRoundEnd();
}

// Time is up: Ts survived.
public Action Timer_RoundTimeUp(Handle t) {
	g_hRoundTimer = null;
	if (!g_RoundActive) return Plugin_Stop;
	// Knife round out of time: more players alive wins, then more health, then a coin flip.
	if (g_Mode == KMODE_KNIFE) {
		int aliveT = CountTeam(CS_TEAM_T, true), aliveCT = CountTeam(CS_TEAM_CT, true);
		int hpT, hpCT;
		for (int i = 1; i <= MaxClients; i++) {
			if (!IsClientInGame(i) || !IsPlayerAlive(i)) continue;
			if (GetClientTeam(i) == CS_TEAM_T) hpT += GetClientHealth(i);
			else if (GetClientTeam(i) == CS_TEAM_CT) hpCT += GetClientHealth(i);
		}
		int winner = aliveT != aliveCT ? (aliveT > aliveCT ? CS_TEAM_T : CS_TEAM_CT)
			: hpT != hpCT ? (hpT > hpCT ? CS_TEAM_T : CS_TEAM_CT)
			: (GetRandomInt(0, 1) ? CS_TEAM_T : CS_TEAM_CT);
		ChatAll("Time is up - \x0B%s\x01 win the knife round (%s).", winner == CS_TEAM_T ? "T" : "CT",
			aliveT != aliveCT ? "more players alive" : hpT != hpCT ? "more health left" : "coin flip");
		EndRound(winner, 3.0);
		return Plugin_Stop;
	}
	EndRound(CS_TEAM_T, 3.0);
	return Plugin_Stop;
}

public void Frame_CheckRoundEnd(any data) {
	CheckRoundEnd();
}

void CheckRoundEnd() {
	if (!g_RoundActive || !g_bTeamsHadPlayers) return;
	int aliveT = CountTeam(CS_TEAM_T, true);
	int aliveCT = CountTeam(CS_TEAM_CT, true);
	if (aliveT == 0) EndRound(CS_TEAM_CT, 3.0);
	else if (aliveCT == 0) EndRound(CS_TEAM_T, 3.0);
}

public void Event_RoundEnd(Event e, const char[] name, bool dontBroadcast) {
	g_RoundActive = false;
	g_Hide = false;
	delete g_hHideTimer;
	delete g_hRoundTimer;
	bool ctWin = e.GetInt("winner") == CS_TEAM_CT;
	Call_StartForward(g_fwRoundEnd);
	Call_PushCell(ctWin);
	Call_Finish();
	// Public rounds: when CTs win, the teams swap (1.6 hns_roundend).
	if (g_Gameplay == GP_HNS && g_Mode != KMODE_MIX && ctWin) {
		SwapAllPlayers();
	}
	switch (g_Mode) {
		case KMODE_MIX: MixRoundEnd(ctWin);
		case KMODE_KNIFE: KnifeRoundEnd(ctWin);
	}
}

public void Event_PlayerSpawn(Event e, const char[] name, bool dontBroadcast) {
	int client = GetClientOfUserId(e.GetInt("userid"));
	if (!IsValidPlayer(client) || IsClientSourceTV(client)) return;
	int team = GetClientTeam(client);
	if (team != CS_TEAM_T && team != CS_TEAM_CT) return;
	// Next frame: after the game handed out its own weapons.
	RequestFrame(Frame_SetRole, GetClientUserId(client));
}

int g_Arm[64], g_ArmN;
bool g_ArmOn;

public void Frame_SetRole(int userid) {
	int client = GetClientOfUserId(userid);
	if (!IsValidPlayer(client)) return;
	SetRoleState(client);
	// New weapons for all ten in one tick took 8 ms (a tick has 7.8): one player per tick instead.
	if (g_ArmN < sizeof(g_Arm)) g_Arm[g_ArmN++] = userid;
	if (!g_ArmOn) { g_ArmOn = true; RequestFrame(Frame_Arm); }
}

public void Frame_Arm(any none) {
	if (g_ArmN > 0) {
		int client = GetClientOfUserId(g_Arm[0]);
		g_ArmN--;
		for (int i = 0; i < g_ArmN; i++) g_Arm[i] = g_Arm[i + 1];
		if (IsValidPlayer(client)) SetRoleWeapons(client);
	}
	if (g_ArmN > 0) RequestFrame(Frame_Arm); else g_ArmOn = false;
}

public void Event_PlayerDeath(Event e, const char[] name, bool dontBroadcast) {
	int victim = GetClientOfUserId(e.GetInt("userid"));
	int attacker = GetClientOfUserId(e.GetInt("attacker"));
	if (!IsValidPlayer(victim)) return;

	if (g_Mode == KMODE_TRAINING) {
		CreateTimer(1.0, Timer_Respawn, GetClientUserId(victim), TIMER_FLAG_NO_MAPCHANGE);
		return;
	}
	if (g_Mode == KMODE_DM) {
		DmKilled(victim, attacker);
		return;
	}
	if (g_Gameplay == GP_HNS) HnsKilled(victim);
	RequestFrame(Frame_CheckRoundEnd);
}

public void Event_PlayerTeam(Event e, const char[] name, bool dontBroadcast) {
	RequestFrame(Frame_CheckRoundEnd);
}

// The last T alive may take one more flash and smoke (1.6 hns_killed).
void HnsKilled(int victim) {
	if (GetClientTeam(victim) != CS_TEAM_T || g_LastFlash != LAST_NO || !g_cvLast.BoolValue) return;
	if (g_Mode == KMODE_DM) return;
	int last = 0, alive = 0;
	for (int i = 1; i <= MaxClients; i++) {
		if (i != victim && IsClientInGame(i) && GetClientTeam(i) == CS_TEAM_T && IsPlayerAlive(i)) {
			alive++;
			last = i;
		}
	}
	if (alive == 1 && !IsFakeClient(last)) {
		g_LastFlash = LAST_MENU;
		Menu m = new Menu(Menu_LastNades);
		m.SetTitle("You are the last T. Take another flash and smoke?");
		m.AddItem("yes", "Yes");
		m.AddItem("no", "No");
		m.ExitButton = false;
		m.Display(last, 15);
	}
}

public int Menu_LastNades(Menu m, MenuAction action, int client, int item) {
	if (action == MenuAction_End) {
		delete m;
	} else if (action == MenuAction_Select) {
		if (g_LastFlash != LAST_MENU || !IsPlayerAlive(client) || GetClientTeam(client) != CS_TEAM_T) return 0;
		if (item == 0) {
			if (g_Flash >= 1) AddGrenade(client, "weapon_flashbang");
			if (g_Smoke >= 1) AddGrenade(client, "weapon_smokegrenade");
			g_LastFlash = LAST_PICK;
		}
	}
	return 0;
}

// Deathmatch: the CT who stabs a T becomes T, the T becomes CT; everyone respawns.
void DmKilled(int victim, int killer) {
	// !hunt (kaytos_bot): the hunted player stays T whatever happens
	static ConVar hunt;
	if (hunt == null) hunt = FindConVar("kt_hunt");
	if (hunt != null && hunt.IntValue && GetClientOfUserId(hunt.IntValue) > 0) {
		CreateTimer(g_cvDmRespawn.FloatValue, Timer_Respawn, GetClientUserId(victim), TIMER_FLAG_NO_MAPCHANGE);
		return;
	}
	// !5v5 (kaytos_bot): no changing sides, and out until that game is over
	static ConVar five;
	if (five == null) five = FindConVar("kt_five");
	if (five != null && five.IntValue) return;
	if (killer != victim && IsValidPlayer(killer)) {
		if (GetClientTeam(killer) == CS_TEAM_CT) {
			CS_SwitchTeam(killer, CS_TEAM_T);
			CS_SwitchTeam(victim, CS_TEAM_CT);
			if (!g_cvOneHp.BoolValue) SetEntityHealth(killer, 100);
			SetRole(killer);
		}
	} else if (GetClientTeam(victim) == CS_TEAM_T) {
		LuckyTransferToTT(victim);
	}
	CreateTimer(g_cvDmRespawn.FloatValue, Timer_Respawn, GetClientUserId(victim), TIMER_FLAG_NO_MAPCHANGE);
}

void LuckyTransferToTT(int victim) {
	int pool[MAXPLAYERS], n;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i) && GetClientTeam(i) == CS_TEAM_CT && IsPlayerAlive(i)) pool[n++] = i;
	}
	if (!n) return;
	int lucky = pool[GetRandomInt(0, n - 1)];
	CS_SwitchTeam(lucky, CS_TEAM_T);
	ChatAll("\x0B%N\x01 transfered to \x0BTerrorist\x01.", lucky);
	CS_SwitchTeam(victim, CS_TEAM_CT);
	if (!g_cvOneHp.BoolValue) SetEntityHealth(lucky, 100);
	SetRole(lucky);
}

public Action Cmd_Kill(int client, const char[] command, int argc) {
	if (!IsValidPlayer(client) || !IsPlayerAlive(client)) return Plugin_Continue;
	if (g_Mode == KMODE_DM) {
		Chat(client, "Kill during deathmatch is not available.");
		return Plugin_Handled;
	}
	if (g_Mode == KMODE_MIX && g_Rules == KRULES_MR && g_RoundTime < 90.0) {
		Chat(client, "You need to play \x0B1.5\x01 minutes to use the kill command.");
		return Plugin_Handled;
	}
	ChatAll("\x0B%N\x01 killed himself.", client);
	return Plugin_Continue;
}

// ---------------------------------------------------------------------------
// Modes
// ---------------------------------------------------------------------------

void TrainingStart() {
	g_Mode = KMODE_TRAINING;
	ChangeGameplay(GP_TRAINING);
	ExecModeCfg(KMODE_TRAINING);
	RestartRound(1.0);
}

void PubStart() {
	g_Mode = KMODE_PUB;
	g_Status = KSTATUS_NONE;
	ExecModeCfg(KMODE_PUB);
	LoadMapCfg();
	g_Flash = 1;
	g_Smoke = 1;
	ChangeGameplay(GP_HNS);
	SetSemiclip(true);
	RestartRound(0.5);
}

void DmStart() {
	g_Mode = KMODE_DM;
	g_Status = KSTATUS_NONE;
	ExecModeCfg(KMODE_DM);
	LoadMapCfg();
	g_Flash = 1;
	g_Smoke = 1;
	ChangeGameplay(GP_HNS);
	RestartRound(0.5);
}

void KnifeStart() {
	g_Mode = KMODE_KNIFE;
	ChangeGameplay(GP_KNIFE);
	ExecModeCfg(KMODE_KNIFE);
	g_State = KSTATE_PREPARE;
	g_RoundLen = 120.0;
	RestartRound(1.0);
}

void KnifeStop() {
	delete g_hPauseHud;
	g_Status = KSTATUS_NONE;
	g_State = KSTATE_DISABLED;
	TrainingStart();
}

void KnifeRoundStart() {
	if (g_State == KSTATE_PAUSED) return;
	if (g_Status == KSTATUS_TEAMKNIFE) {
		CenterAll("Team knife round started.");
		ChatAll("Started \x0Bknife\x01 round!");
		g_State = KSTATE_ENABLED;
		ChangeGameplay(GP_KNIFE);
		Call_StartForward(g_fwKnifeStart);
		Call_Finish();
		ResetAfkData();
		CreateTimer(2.0, Timer_SaveAfk, _, TIMER_FLAG_NO_MAPCHANGE);
	} else {
		ChangeGameplay(GP_TRAINING);
	}
}

void KnifeRoundEnd(bool ctWin) {
	if (g_State != KSTATE_ENABLED) return;
	if (g_Status == KSTATUS_TEAMKNIFE) {
		CenterAll(ctWin ? "Team CT won the knife round!" : "Team TT won the knife round!");
		// The winners start as T.
		if (ctWin) SwapAllPlayers();
		g_Status = KSTATUS_NONE;
		g_State = KSTATE_DISABLED;
		TrainingStart();
		// After the swap: the winners are on T now.
		Call_StartForward(g_fwKnifeEnd);
		Call_PushCell(ctWin);
		Call_Finish();
	}
}

void KnifePause() {
	if (g_State == KSTATE_PAUSED) return;
	g_State = KSTATE_PAUSED;
	ChangeGameplay(GP_TRAINING);
	SetPauseSettings();
}

void KnifeUnpause() {
	if (g_State != KSTATE_PAUSED) return;
	g_State = KSTATE_PREPARE;
	RestartRound(1.0);
	ChangeGameplay(GP_KNIFE);
	SetUnpauseSettings();
}

// Nobody on the server: back to deathmatch so the server shows life (1.6 Task_CheckTime).
public Action Timer_CheckEmpty(Handle t) {
	if (g_Mode != KMODE_TRAINING) return Plugin_Continue;
	int n;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i) && !IsFakeClient(i)) n++;
	}
	if (n == 0) DmStart();
	return Plugin_Continue;
}

void SetPauseSettings() {
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || !IsPlayerAlive(i)) continue;
		StripWeapons(i);
		GivePlayerItem(i, "weapon_knife");
		SetGodmode(i, true);
		SetEntityMoveType(i, MOVETYPE_WALK);
		ScreenFade(i, false);
	}
	g_RoundActive = false;
	delete g_hRoundTimer;
	delete g_hPauseHud;
	g_hPauseHud = CreateTimer(1.0, Timer_PauseHud, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	SoundAll("ui/beep22.wav");
	if (g_cvAllTalk != null) {
		g_SavedAllTalk = g_cvAllTalk.IntValue;
		g_cvAllTalk.IntValue = 1;
	}
}

void SetUnpauseSettings() {
	delete g_hPauseHud;
	CenterAll("Game Unpaused\nLive! Live! Live!");
	SoundAll("ui/beep07.wav");
	if (g_cvAllTalk != null) g_cvAllTalk.IntValue = g_SavedAllTalk;
}

public Action Timer_PauseHud(Handle t) {
	if (g_State != KSTATE_PAUSED) {
		g_hPauseHud = null;
		return Plugin_Stop;
	}
	for (int i = 1; i <= MaxClients; i++) HudLine(i, HUD_MID, -1.0, 0.27, RGB_WAIT, "PAUSED");
	return Plugin_Continue;
}

// ---------------------------------------------------------------------------
// Mix (1.6 mode_mix)
// ---------------------------------------------------------------------------

void MatchResetData(bool finished = false) {
	g_Status = KSTATUS_NONE;
	g_State = KSTATE_DISABLED;
	g_TeamSize = 0;
	g_TeamSizeTT = 0;
	g_SidesTime[KTEAM_A] = g_SidesTime[KTEAM_B] = 0.0;
	g_SidesRounds[KTEAM_A] = g_SidesRounds[KTEAM_B] = 0;
	g_Leaved = false;
	g_RoundTime = 0.0;
	if (g_cvWintime.FloatValue == 0.0) g_cvWintime.FloatValue = 10.0;
	g_LeaveData.Clear();
	delete g_hMixTimer;
	delete g_hPauseHud;
	if (finished) {
		for (int i = 1; i <= MaxClients; i++) g_InMatch[i] = false;
	}
}

bool MixStart() {
	MatchResetData();
	g_Mode = KMODE_MIX;
	g_Status = KSTATUS_STARTED;
	g_State = KSTATE_PREPARE;
	g_TeamTT = KTEAM_A;
	g_Rules = g_cvRules.IntValue ? KRULES_TIMER : KRULES_MR;
	g_MaxRounds = g_cvRounds.IntValue;
	g_SurDelay = GetGameTime() + g_cvSurDelay.FloatValue;
	ExecModeCfg(KMODE_MIX);
	LoadMapCfg();
	ChangeGameplay(GP_HNS);
	g_TeamSizeTT = CountTeam(CS_TEAM_T, false);
	g_TeamSize = PlayersInMatch();
	CS_SetTeamScore(CS_TEAM_T, 0); SetTeamScore(CS_TEAM_T, 0);
	CS_SetTeamScore(CS_TEAM_CT, 0); SetTeamScore(CS_TEAM_CT, 0);
	RestartRound(2.0);
	SoundAll("ui/arm_bomb.wav");
	CenterAll("Going Live in 3 seconds!");
	CreateTimer(3.1, Timer_LiveText, _, TIMER_FLAG_NO_MAPCHANGE);
	Call_StartForward(g_fwMatchStarted);
	Call_Finish();
	return true;
}

public Action Timer_LiveText(Handle t) {
	CenterAll("Live! Live! Live!\nGood Luck & Have Fun!");
	return Plugin_Stop;
}

void MixFreezeEnd() {
	if (g_State != KSTATE_ENABLED) return;
	CreateTimer(5.0, Timer_CheckAfk, _, TIMER_FLAG_NO_MAPCHANGE);
	delete g_hMixTimer;
	g_hMixTimer = CreateTimer(0.25, Timer_RoundEvent, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	if (g_Leaved) CreateTimer(1.0, Timer_LeavePause, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_LeavePause(Handle t) {
	if (g_Mode == KMODE_MIX && g_Leaved) MixPause();
	return Plugin_Stop;
}

void MixRestartRound() {
	if (g_State == KSTATE_ENABLED) {
		MixRevertTimer();
		g_State = KSTATE_PREPARE;
	}
	ResetAfkData();
}

bool MixPause() {
	if (g_Mode != KMODE_MIX || g_State == KSTATE_PAUSED) return false;
	MixRevertTimer();
	g_State = KSTATE_PAUSED;
	ChangeGameplay(GP_TRAINING);
	SetPauseSettings();
	return true;
}

bool MixUnpause() {
	if (g_Mode != KMODE_MIX || g_State != KSTATE_PAUSED) return false;
	g_State = KSTATE_PREPARE;
	RestartRound(1.0);
	g_TeamSize = PlayersInMatch();
	ChangeGameplay(GP_HNS);
	SetUnpauseSettings();
	return true;
}

void MixSwapTeams() {
	g_State = KSTATE_PREPARE;
	SwapAllPlayers();
	g_TeamTT = OtherTeam(g_TeamTT);
	ResetAfkData();
}

void MixStop() {
	Call_StartForward(g_fwMatchCanceled);
	Call_Finish();
	MatchResetData(true);
	TrainingStart();
}

void MixRoundStart() {
	delete g_hMixTimer;
	if (g_State == KSTATE_PREPARE) g_State = KSTATE_ENABLED;
	g_RoundTime = 0.0;
	ShowTimers(0);
	ResetAfkData();
	CheckLeave();
	g_TeamSizeTT = CountTeam(CS_TEAM_T, false);
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i)) continue;
		int team = GetClientTeam(i);
		if (team == CS_TEAM_T || team == CS_TEAM_CT) {
			g_InMatch[i] = true;
			g_MatchTeam[i] = team == CS_TEAM_T ? g_TeamTT : OtherTeam(g_TeamTT);
		} else {
			g_InMatch[i] = false;
		}
	}
	CreateTimer(0.3, Timer_SaveAfk, _, TIMER_FLAG_NO_MAPCHANGE);
}

// Fewer players than at the start: pause at the next round until they are back.
void CheckLeave() {
	if (g_Mode != KMODE_MIX) return;
	int n = PlayersInMatch();
	if (n < g_TeamSize) {
		g_Leaved = true;
		ChatAll("Match paused, need \x0B%d\x01 players.", g_TeamSize - n);
	} else {
		if (n - g_TeamSize >= 2) g_TeamSize = n;
		char auth[32];
		for (int i = 1; i <= MaxClients; i++) {
			if (IsClientInGame(i) && GetClientAuthId(i, AuthId_Steam2, auth, sizeof(auth))) g_LeaveData.Remove(auth);
		}
		g_Leaved = false;
	}
}

void MixFinishedMR(int winSide) {
	Call_StartForward(g_fwMatchFinished);
	Call_PushCell(winSide);
	Call_Finish();
	float diff = FloatAbs(g_SidesTime[g_TeamTT] - g_SidesTime[OtherTeam(g_TeamTT)]);
	char t[24];
	FormatTimeMs(diff, t, sizeof(t));
	ChatAll("%s win the match! (\x0B%s\x01 difference)", winSide == 1 ? "TT" : "CT", t);
	CenterAll("Game Over");
	MatchResetData(true);
	TrainingStart();
}

void MixFinishedWT() {
	Call_StartForward(g_fwMatchFinished);
	Call_PushCell(1);
	Call_Finish();
	float diff = FloatAbs(g_SidesTime[g_TeamTT] - g_SidesTime[OtherTeam(g_TeamTT)]);
	char t[24];
	FormatTimeMs(diff, t, sizeof(t), false);
	ChatAll("TT win the match! (\x0B%s\x01 difference)", t);
	CenterAll("Game Over");
	MatchResetData(true);
	TrainingStart();
}

void MixRoundEnd(bool ctWin) {
	if (g_State != KSTATE_ENABLED) return;
	g_State = KSTATE_PREPARE;
	delete g_hMixTimer;
	int tt = g_TeamTT, other = OtherTeam(g_TeamTT);
	switch (g_Rules) {
		case KRULES_MR: {
			g_SidesRounds[tt]++;
			if (CountTeam(CS_TEAM_CT, true) == 0) g_SidesTime[tt] += g_RoundLen - g_RoundTime;
			if (g_SidesRounds[tt] + g_SidesRounds[other] >= g_MaxRounds * 2) {
				int win = 0;
				if (g_SidesTime[tt] > g_SidesTime[other]) win = tt;
				else if (g_SidesTime[tt] < g_SidesTime[other]) win = other;
				if (win) {
					MixFinishedMR(win == tt ? 1 : 2);
				} else {
					MixSwapTeams();
					ChatAll("Same Timers! OVERTIME! Playing +2 Rounds.");
					g_MaxRounds += 2;
				}
			} else {
				MixSwapTeams();
				if (g_SidesRounds[tt] + g_SidesRounds[other] >= g_MaxRounds * 2 - 1) {
					// After the swap the other team is T: tell them what they need.
					char s[24];
					if (g_SidesTime[tt] - g_RoundLen > g_SidesTime[other]) {
						FormatTimeMs(g_SidesTime[tt] - g_SidesTime[other], s, sizeof(s));
						CenterAll("CT won!\nTT can't make up %s (more than the round time)", s);
					} else if (g_SidesTime[tt] > g_SidesTime[other]) {
						FormatTimeMs(g_SidesTime[tt] - g_SidesTime[other], s, sizeof(s));
						CenterAll("Last Round!\nTT Need %s Time to Win!", s);
					} else {
						CenterAll("TT Win!\nTT's timer is ahead.");
					}
				}
			}
		}
		case KRULES_TIMER: {
			g_SidesRounds[tt]++;
			if (CountTeam(CS_TEAM_CT, true) == 0) {
				g_SidesTime[tt] += g_RoundLen - g_RoundTime;
				if (g_SidesTime[tt] <= 0.0) g_SidesTime[tt] = 0.0;
			}
			float cap = g_cvWintime.FloatValue * 60.0;
			if (g_SidesTime[tt] >= cap) {
				g_SidesTime[tt] = cap;
				MixFinishedWT();
				return;
			}
			if (ctWin) MixSwapTeams();
		}
	}
}

public Action Timer_RoundEvent(Handle t) {
	if (g_State != KSTATE_ENABLED || g_Mode != KMODE_MIX) {
		g_hMixTimer = null;
		return Plugin_Stop;
	}
	g_RoundTime += 0.25;
	g_SidesTime[g_TeamTT] += 0.25;
	int tt = g_TeamTT, other = OtherTeam(g_TeamTT);
	switch (g_Rules) {
		case KRULES_MR: {
			if (g_SidesRounds[tt] + g_SidesRounds[other] >= g_MaxRounds * 2 - 1) {
				if (g_SidesTime[tt] > g_SidesTime[other] || g_SidesTime[tt] < g_SidesTime[other] - g_RoundLen) {
					int win = g_SidesTime[tt] > g_SidesTime[other] ? tt : other;
					g_hMixTimer = null;
					MixFinishedMR(win == tt ? 1 : 2);
					return Plugin_Stop;
				}
			}
		}
		case KRULES_TIMER: {
			float cap = g_cvWintime.FloatValue * 60.0;
			if (g_SidesTime[tt] >= cap) {
				g_SidesTime[tt] = cap;
				g_hMixTimer = null;
				MixFinishedWT();
				return Plugin_Stop;
			}
		}
	}
	if (g_RoundTime >= g_RoundLen) {
		g_hMixTimer = null;
		return Plugin_Stop;
	}
	return Plugin_Continue;
}

void MixRevertTimer() {
	if (g_State != KSTATE_ENABLED) return;
	delete g_hMixTimer;
	g_SidesTime[g_TeamTT] -= g_RoundTime;
	if (g_SidesTime[g_TeamTT] < 0.0) g_SidesTime[g_TeamTT] = 0.0;
	g_RoundTime = 0.0;
	Call_StartForward(g_fwResetRound);
	Call_Finish();
}

// A match player left: remember his team and round so he can come back.
void MixPlayerLeave(int client) {
	char auth[32];
	if (!GetClientAuthId(client, AuthId_Steam2, auth, sizeof(auth))) return;
	if (g_InMatch[client] && (g_MatchTeam[client] == KTEAM_A || g_MatchTeam[client] == KTEAM_B)) {
		g_LeaveData.SetValue(auth, g_MatchTeam[client]);
		Call_StartForward(g_fwLeave);
		Call_PushCell(client);
		Call_Finish();
	}
	g_InMatch[client] = false;
}

// Where a (re)joining player goes in a mix. Returns the team (CS_TEAM_*).
int MixJoinTeam(int client) {
	char auth[32];
	int mixTeam;
	if (!GetClientAuthId(client, AuthId_Steam2, auth, sizeof(auth)) || !g_LeaveData.GetValue(auth, mixTeam)) {
		return CS_TEAM_SPECTATOR;
	}
	bool replaced = PlayersInMatch(client) >= g_TeamSize;
	Call_StartForward(g_fwJoin);
	Call_PushCell(client);
	Call_PushCell(replaced);
	Call_Finish();
	if (replaced) return CS_TEAM_SPECTATOR;
	g_InMatch[client] = true;
	g_MatchTeam[client] = mixTeam;
	// Back on his mix team, on whichever side that team plays now.
	return mixTeam == g_TeamTT ? CS_TEAM_T : CS_TEAM_CT;
}

// ---------------------------------------------------------------------------
// Joining a team (1.6 blocks the team menu and places players by mode)
// ---------------------------------------------------------------------------

int DefaultJoinTeam(int client) {
	switch (g_Mode) {
		case KMODE_MIX: return MixJoinTeam(client);
		case KMODE_KNIFE: return CS_TEAM_SPECTATOR;
	}
	return JoinPriority();
}

void PlaceClient(int client) {
	if (!IsValidPlayer(client) || IsFakeClient(client)) return;
	int team = DefaultJoinTeam(client);
	Action res = Plugin_Continue;
	Call_StartForward(g_fwPlayerJoin);
	Call_PushCell(client);
	Call_PushCellRef(team);
	Call_Finish(res);
	if (res == Plugin_Handled || res == Plugin_Stop) return;
	if (team == CS_TEAM_T || team == CS_TEAM_CT) {
		// In a running mix a (re)joining player waits for the next round, like on 1.6.
		if (g_Mode == KMODE_MIX) ChangeClientTeam(client, team);
		else JoinTeamAndRespawn(client, team);
	} else if (GetClientTeam(client) != CS_TEAM_SPECTATOR) {
		ChangeClientTeam(client, CS_TEAM_SPECTATOR);
	}
}

public Action Timer_AutoJoin(Handle t, int userid) {
	int client = GetClientOfUserId(userid);
	if (IsValidPlayer(client) && GetClientTeam(client) == CS_TEAM_NONE) PlaceClient(client);
	return Plugin_Stop;
}

public Action Cmd_JoinTeam(int client, const char[] command, int argc) {
	if (!IsValidPlayer(client)) return Plugin_Continue;
	// First join from the team menu: the mode decides. Afterwards use /spec and /back.
	if (GetClientTeam(client) == CS_TEAM_NONE) {
		PlaceClient(client);
	} else {
		Chat(client, "Teams are set by the match system. Use \x0B/spec\x01 and \x0B/back\x01.");
	}
	return Plugin_Handled;
}

public Action Cmd_BlockTeamMenu(int client, const char[] command, int argc) {
	if (IsValidPlayer(client) && GetClientTeam(client) == CS_TEAM_NONE) return Plugin_Continue;
	return Plugin_Handled;
}

// ---------------------------------------------------------------------------
// Chat commands: /cmd and .cmd, like 1.6 RegisterSayCmd (two names each)
// ---------------------------------------------------------------------------

void AddCmd(const char[] name, const char[] shortName, CmdFunc fn) {
	DataPack dp = new DataPack();
	dp.WriteFunction(fn);
	g_Cmds.SetValue(name, dp);
	if (shortName[0] && !StrEqual(shortName, name)) {
		DataPack dp2 = new DataPack();
		dp2.WriteFunction(fn);
		g_Cmds.SetValue(shortName, dp2);
	}
}

void RegisterChatCommands() {
	AddCmd("mix", "mix", Cmd_MainMenu);
	AddCmd("mode", "type", Cmd_ModeMenu);
	AddCmd("mr", "maxround", Cmd_MrMode);
	AddCmd("timer", "wintime", Cmd_WintimeMode);
	AddCmd("pub", "public", Cmd_PubMode);
	AddCmd("dm", "deathmatch", Cmd_DmMode);
	AddCmd("bld", "blend", Cmd_Blend);
	AddCmd("specall", "", Cmd_TransferSpec);
	AddCmd("ttall", "", Cmd_TransferTT);
	AddCmd("ctall", "", Cmd_TransferCT);
	AddCmd("startmix", "start", Cmd_StartMatch);
	AddCmd("kniferound", "kf", Cmd_KnifeRound);
	AddCmd("stop", "cancel", Cmd_StopMode);
	AddCmd("skill", "", Cmd_SkillMode);
	AddCmd("boost", "", Cmd_BoostMode);
	AddCmd("rr", "restart", Cmd_RestartRound);
	AddCmd("swap", "", Cmd_SwapTeams);
	AddCmd("pause", "ps", Cmd_StartPause);
	AddCmd("live", "unpause", Cmd_StopPause);
	AddCmd("surrender", "sur", Cmd_Surrender);
	AddCmd("score", "s", Cmd_Score);
	AddCmd("back", "spec", Cmd_TeamSpec);
	AddCmd("np", "noplay", Cmd_NoPlay);
	AddCmd("ip", "play", Cmd_Play);
	AddCmd("cp", "checkpoint", Cmd_Checkpoint);
	AddCmd("tp", "teleport", Cmd_Teleport);
	AddCmd("hnshelp", "commands", Cmd_Help);
}

public Action OnClientSayCommand(int client, const char[] command, const char[] sArgs) {
	if (!IsValidPlayer(client) || (sArgs[0] != '/' && sArgs[0] != '.')) return Plugin_Continue;
	char text[192], name[32];
	strcopy(text, sizeof(text), sArgs[1]);
	TrimString(text);
	int space = SplitString(text, " ", name, sizeof(name));
	char args[160];
	if (space == -1) {
		strcopy(name, sizeof(name), text);
		args[0] = '\0';
	} else {
		strcopy(args, sizeof(args), text[space]);
		TrimString(args);
	}
	StringToLowerCase(name);
	DataPack dp;
	if (!g_Cmds.GetValue(name, dp)) return Plugin_Continue;
	dp.Reset();
	Function fn = dp.ReadFunction();
	Call_StartFunction(null, fn);
	Call_PushCell(client);
	Call_PushString(args);
	Call_Finish();
	// "/cmd" stays out of the chat, ".cmd" is shown like on 1.6.
	return sArgs[0] == '/' ? Plugin_Handled : Plugin_Continue;
}

void StringToLowerCase(char[] s) {
	for (int i = 0; s[i]; i++) s[i] = CharToLower(s[i]);
}

public Action Cmd_Console_Mix(int client, int args) {
	if (client) Cmd_MainMenu(client, "");
	return Plugin_Handled;
}

public void Cmd_Help(int client, const char[] args) {
	Chat(client, "Everyone: \x0B/score /spec /back /surrender /np /ip\x01 · training: \x0B/cp /tp\x01");
	if (IsWatcher(client)) {
		Chat(client, "Watchers: \x0B/mix /start /stop /pause /live /rr /swap /timer /mr /pub /dm /kf /skill /boost /bld /specall /ttall /ctall\x01");
	}
}

public void Cmd_StartMatch(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if (g_Mode != KMODE_TRAINING) {
		Chat(client, "Please, disable other mode to start the mix.");
		return;
	}
	ChatAll("\x0B%N\x01 has started the \x0Bmix\x01.", client);
	MixStart();
}

public void Cmd_KnifeRound(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if (g_Mode != KMODE_TRAINING) {
		Chat(client, "Please, disable other mode to start the knife round.");
		return;
	}
	if (g_Status == KSTATUS_TEAMKNIFE) {
		Chat(client, "The knife round has already started.");
		return;
	}
	ChatAll("\x0B%N\x01 has started the \x0Bknife\x01 round!", client);
	g_Status = KSTATUS_TEAMKNIFE;
	KnifeStart();
}

public void Cmd_StopMode(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if (g_Mode == KMODE_MIX) {
		Menu m = new Menu(Menu_StopConfirm);
		m.SetTitle("Stop the mix?");
		m.AddItem("yes", "Yes, stop it");
		m.AddItem("no", "No");
		m.Display(client, 20);
		return;
	}
	DoStop(client);
}

public int Menu_StopConfirm(Menu m, MenuAction action, int client, int item) {
	if (action == MenuAction_End) delete m;
	else if (action == MenuAction_Select && item == 0) DoStop(client);
	return 0;
}

void DoStop(int client) {
	switch (g_Mode) {
		case KMODE_MIX: {
			MixStop();
			ChatAll("\x0B%N\x01 stopped the \x0Bmix\x01.", client);
		}
		case KMODE_KNIFE: {
			ChatAll("\x0B%N\x01 stopped the \x0Bknife\x01 round.", client);
			KnifeStop();
		}
		case KMODE_PUB: {
			TrainingStart();
			ChatAll("\x0B%N\x01 stopped \x0Bpublic\x01 mode.", client);
		}
		case KMODE_DM: {
			TrainingStart();
			ChatAll("\x0B%N\x01 stopped \x0Bdeathmatch\x01 mode.", client);
		}
		case KMODE_TRAINING: return;
	}
	SoundAll("ui/beep22.wav");
}

public void Cmd_PubMode(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if (g_Mode == KMODE_PUB) { Chat(client, "Public mode is already running."); return; }
	if (g_Mode != KMODE_TRAINING && g_Mode != KMODE_DM) { Chat(client, "Please, disable other mode to enable public mode."); return; }
	ChatAll("\x0B%N\x01 has activated \x0Bpublic\x01 mode.", client);
	PubStart();
}

public Action Cmd_ServerDm(int args) {
	if (g_Mode == KMODE_TRAINING) DmStart();
	return Plugin_Handled;
}

public void Cmd_DmMode(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if (g_Mode == KMODE_DM) { Chat(client, "Deathmatch mode is already running."); return; }
	if (g_Mode != KMODE_TRAINING && g_Mode != KMODE_PUB) { Chat(client, "Please, disable other mode to enable deathmatch mode."); return; }
	ChatAll("\x0B%N\x01 has activated \x0Bdeathmatch\x01 mode.", client);
	DmStart();
}

public void Cmd_MrMode(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if (g_Mode == KMODE_MIX) { Chat(client, "This command is not available during the match!"); return; }
	if (args[0]) {
		int r = StringToInt(args);
		if (r > 0 && r <= 10) g_cvRounds.IntValue = r;
	}
	g_cvRules.IntValue = 0;
	g_Rules = KRULES_MR;
	ChatAll("\x0B%N\x01 changed mode to \x0BMR\x01 (\x0B%d\x01 rounds per side)!", client, g_cvRounds.IntValue);
}

public void Cmd_WintimeMode(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if (g_Mode == KMODE_MIX) { Chat(client, "This command is not available during the match!"); return; }
	if (args[0]) {
		float m = StringToFloat(args);
		if (m > 0.0 && m <= 30.0) g_cvWintime.FloatValue = m;
	}
	g_cvRules.IntValue = 1;
	g_Rules = KRULES_TIMER;
	ChatAll("\x0B%N\x01 changed mode to \x0BWintime\x01 (\x0B%d\x01 minutes)!", client, RoundToFloor(g_cvWintime.FloatValue));
}

public void Cmd_SkillMode(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	ChatAll("\x0B%N\x01 has activated \x0Bskill\x01 mode.", client);
	g_cvBoost.IntValue = 0;
	if (g_Mode == KMODE_MIX || g_Mode == KMODE_PUB || g_Mode == KMODE_DM) LoadMapCfg();
	SetSemiclip(true);
}

public void Cmd_BoostMode(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	ChatAll("\x0B%N\x01 has activated \x0Bboost\x01 mode.", client);
	g_cvBoost.IntValue = 1;
	if (g_Mode == KMODE_MIX || g_Mode == KMODE_PUB || g_Mode == KMODE_DM) LoadMapCfg();
	SetSemiclip(false);
}

public void Cmd_RestartRound(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	ChatAll("\x0B%N\x01 did restart!", client);
	RestartRound(0.5);
}

public void Cmd_SwapTeams(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	ChatAll("\x0B%N\x01 swapped teams!", client);
	if (g_Mode == KMODE_MIX) {
		MixRevertTimer();
		MixSwapTeams();
	} else {
		SwapAllPlayers();
	}
	EndRound(CS_TEAM_NONE, 0.5);
}

public void Cmd_StartPause(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if ((g_Mode != KMODE_MIX && g_Mode != KMODE_KNIFE) || g_State == KSTATE_PAUSED) return;
	if (g_Mode == KMODE_MIX) MixPause(); else KnifePause();
	ChatAll("\x0B%N\x01 paused the game!", client);
}

public void Cmd_StopPause(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if ((g_Mode != KMODE_MIX && g_Mode != KMODE_KNIFE) || g_State != KSTATE_PAUSED) return;
	if (g_Mode == KMODE_MIX) MixUnpause(); else KnifeUnpause();
	ChatAll("\x0B%N\x01 unpaused the game!", client);
}

public void Cmd_Score(int client, const char[] args) {
	ShowTimers(client);
}

void ShowTimers(int client) {
	if (g_Mode != KMODE_MIX) return;
	int a = KTEAM_A, b = KTEAM_B;
	int tt = g_TeamTT, ct = OtherTeam(g_TeamTT);
	char diff[24], sTT[24], sCT[24];
	FormatTimeMs(FloatAbs(g_SidesTime[a] - g_SidesTime[b]), diff, sizeof(diff), false);
	if (g_Rules == KRULES_MR) {
		FormatTimeMs(g_SidesTime[tt], sTT, sizeof(sTT));
		FormatTimeMs(g_SidesTime[ct], sCT, sizeof(sCT));
		char msg[192];
		Format(msg, sizeof(msg), "TT [\x0B%s\x01] %d vs %d [\x0B%s\x01] CT (\x0B%d\x01/\x0B%d\x01 rounds) (\x0B%s\x01 diff)",
			sTT, CountTeam(CS_TEAM_T, false), CountTeam(CS_TEAM_CT, false), sCT,
			g_SidesRounds[a] + g_SidesRounds[b] + 1, g_MaxRounds * 2, diff);
		if (client) Chat(client, "%s", msg); else ChatAll("%s", msg);
	} else {
		float cap = g_cvWintime.FloatValue * 60.0;
		FormatTimeMs(cap - g_SidesTime[tt], sTT, sizeof(sTT));
		FormatTimeMs(cap - g_SidesTime[ct], sCT, sizeof(sCT));
		if (client) Chat(client, "TT [\x0B%s\x01] vs [\x0B%s\x01] CT (\x0B%s\x01 diff)", sTT, sCT, diff);
		else ChatAll("TT [\x0B%s\x01] vs [\x0B%s\x01] CT (\x0B%s\x01 diff)", sTT, sCT, diff);
	}
}

public void Cmd_TeamSpec(int client, const char[] args) {
	if (!(g_Mode == KMODE_PUB || g_Mode == KMODE_DM || (g_Mode == KMODE_TRAINING && g_Status == KSTATUS_NONE))) return;
	if (GetClientTeam(client) == CS_TEAM_SPECTATOR) {
		int nT = CountTeam(CS_TEAM_T, false), nCT = CountTeam(CS_TEAM_CT, false);
		int target;
		if (nT == nCT && g_SpecBack[client] != CS_TEAM_NONE) target = g_SpecBack[client];
		else if (nT < nCT) target = CS_TEAM_T;
		else target = CS_TEAM_CT;
		JoinTeamAndRespawn(client, target);
	} else {
		g_SpecBack[client] = GetClientTeam(client);
		TransferToSpec(client);
	}
}

public void Cmd_NoPlay(int client, const char[] args) {
	if (!g_NoPlay[client]) {
		g_NoPlay[client] = true;
		ChatAll("\x0B%N\x01 is \x0Bnot available\x01 for pick. [\x0BNOPLAY\x01]", client);
	}
}

public void Cmd_Play(int client, const char[] args) {
	if (g_NoPlay[client]) {
		g_NoPlay[client] = false;
		ChatAll("\x0B%N\x01 is now \x0Bavailable\x01 for pick. [\x0BPLAY\x01]", client);
	}
}

// Training: save a spot and go back to it.
public void Cmd_Checkpoint(int client, const char[] args) {
	if (g_Mode != KMODE_TRAINING || !IsPlayerAlive(client)) return;
	if (!(GetEntityFlags(client) & FL_ONGROUND)) { Chat(client, "Stand on the ground to save a checkpoint."); return; }
	GetClientAbsOrigin(client, g_Checkpoint[client]);
	g_HasCheckpoint[client] = true;
	Chat(client, "Checkpoint saved. \x0B/tp\x01 to go back.");
}

public void Cmd_Teleport(int client, const char[] args) {
	if (g_Mode != KMODE_TRAINING || !IsPlayerAlive(client) || !g_HasCheckpoint[client]) return;
	float zero[3];
	TeleportEntity(client, g_Checkpoint[client], NULL_VECTOR, zero);
}

public void Cmd_Blend(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	if (g_Mode == KMODE_MIX) { Chat(client, "This command is not available during the match!"); return; }
	int list[MAXPLAYERS], n;
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i) && !IsClientSourceTV(i) && (GetClientTeam(i) == CS_TEAM_T || GetClientTeam(i) == CS_TEAM_CT)) list[n++] = i;
	}
	for (int i = n - 1; i > 0; i--) {
		int j = GetRandomInt(0, i);
		int tmp = list[i]; list[i] = list[j]; list[j] = tmp;
	}
	for (int i = 0; i < n; i++) {
		int team = i % 2 == 0 ? CS_TEAM_T : CS_TEAM_CT;
		if (GetClientTeam(list[i]) != team) CS_SwitchTeam(list[i], team);
	}
	ChatAll("\x0B%N\x01 blended the teams.", client);
	RestartRound(0.5);
}

void TransferAll(int team) {
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || IsClientSourceTV(i)) continue;
		if (team == CS_TEAM_SPECTATOR) TransferToSpec(i);
		else SetTeam(i, team);
	}
}

public void Cmd_TransferSpec(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	TransferAll(CS_TEAM_SPECTATOR);
	ChatAll("\x0B%N\x01 transfered all players to \x0Bspectators\x01!", client);
}

public void Cmd_TransferTT(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	TransferAll(CS_TEAM_T);
	ChatAll("\x0B%N\x01 transfered all players to \x0Bterrorists\x01!", client);
}

public void Cmd_TransferCT(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	TransferAll(CS_TEAM_CT);
	ChatAll("\x0B%N\x01 transfered all players to \x0Bcounter-terrorists\x01!", client);
}

// ---------------------------------------------------------------------------
// Menus
// ---------------------------------------------------------------------------

public void Cmd_MainMenu(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	Menu m = new Menu(Menu_Main);
	m.SetTitle("Hide'n'Seek match system");
	m.AddItem("start", g_Mode == KMODE_TRAINING ? "Start mix match" : "Start mix match", g_Mode == KMODE_TRAINING ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	m.AddItem("stop", g_Mode == KMODE_MIX ? "Stop mix match" : g_Mode == KMODE_KNIFE ? "Stop knife round" : "Stop current mode", g_Mode == KMODE_TRAINING ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	m.AddItem("kf", "Start knife round", g_Mode == KMODE_TRAINING ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	if (g_State == KSTATE_PAUSED) m.AddItem("live", "Unpause match");
	else m.AddItem("pause", "Pause match", (g_Mode == KMODE_MIX || g_Mode == KMODE_KNIFE) ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
	m.AddItem("rr", "Restart round");
	m.AddItem("swap", "Swap teams");
	m.AddItem("mode", "Modes and rules");
	m.AddItem("bld", "Blend teams", g_Mode == KMODE_MIX ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	m.Display(client, MENU_TIME_FOREVER);
}

public int Menu_Main(Menu m, MenuAction action, int client, int item) {
	if (action == MenuAction_End) {
		delete m;
	} else if (action == MenuAction_Select) {
		char key[16];
		m.GetItem(item, key, sizeof(key));
		if (StrEqual(key, "start")) Cmd_StartMatch(client, "");
		else if (StrEqual(key, "stop")) Cmd_StopMode(client, "");
		else if (StrEqual(key, "kf")) Cmd_KnifeRound(client, "");
		else if (StrEqual(key, "pause")) Cmd_StartPause(client, "");
		else if (StrEqual(key, "live")) Cmd_StopPause(client, "");
		else if (StrEqual(key, "rr")) Cmd_RestartRound(client, "");
		else if (StrEqual(key, "swap")) Cmd_SwapTeams(client, "");
		else if (StrEqual(key, "mode")) Cmd_ModeMenu(client, "");
		else if (StrEqual(key, "bld")) Cmd_Blend(client, "");
	}
	return 0;
}

public void Cmd_ModeMenu(int client, const char[] args) {
	if (!CheckWatcher(client)) return;
	Menu m = new Menu(Menu_Mode);
	char line[64];
	m.SetTitle("Modes and rules");
	Format(line, sizeof(line), "Rules: %s", g_cvRules.IntValue ? "Timer" : "MR");
	m.AddItem("rules", line, g_Mode == KMODE_MIX ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	Format(line, sizeof(line), "Wintime: %d min", RoundToFloor(g_cvWintime.FloatValue));
	m.AddItem("wintime", line, g_Mode == KMODE_MIX ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	Format(line, sizeof(line), "MR rounds: %d per side", g_cvRounds.IntValue);
	m.AddItem("rounds", line, g_Mode == KMODE_MIX ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	m.AddItem("type", g_cvBoost.BoolValue ? "Type: Boost" : "Type: Skill");
	m.AddItem("pub", "Public mode", g_Mode == KMODE_PUB || g_Mode == KMODE_MIX || g_Mode == KMODE_KNIFE ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	m.AddItem("dm", "Deathmatch mode", g_Mode == KMODE_DM || g_Mode == KMODE_MIX || g_Mode == KMODE_KNIFE ? ITEMDRAW_DISABLED : ITEMDRAW_DEFAULT);
	m.ExitBackButton = true;
	m.Display(client, MENU_TIME_FOREVER);
}

public int Menu_Mode(Menu m, MenuAction action, int client, int item) {
	if (action == MenuAction_End) {
		delete m;
	} else if (action == MenuAction_Cancel && item == MenuCancel_ExitBack) {
		Cmd_MainMenu(client, "");
	} else if (action == MenuAction_Select) {
		char key[16];
		m.GetItem(item, key, sizeof(key));
		if (StrEqual(key, "rules")) {
			if (g_cvRules.IntValue) Cmd_MrMode(client, ""); else Cmd_WintimeMode(client, "");
		} else if (StrEqual(key, "wintime")) {
			float w = g_cvWintime.FloatValue >= 20.0 ? 5.0 : g_cvWintime.FloatValue + 5.0;
			char s[8];
			FloatToString(w, s, sizeof(s));
			Cmd_WintimeMode(client, s);
		} else if (StrEqual(key, "rounds")) {
			int r = g_cvRounds.IntValue >= 10 ? 2 : g_cvRounds.IntValue + 1;
			char s[8];
			IntToString(r, s, sizeof(s));
			Cmd_MrMode(client, s);
		} else if (StrEqual(key, "type")) {
			if (g_cvBoost.BoolValue) Cmd_SkillMode(client, ""); else Cmd_BoostMode(client, "");
		} else if (StrEqual(key, "pub")) Cmd_PubMode(client, "");
		else if (StrEqual(key, "dm")) Cmd_DmMode(client, "");
		if (!StrEqual(key, "pub") && !StrEqual(key, "dm")) Cmd_ModeMenu(client, "");
	}
	return 0;
}

// ---------------------------------------------------------------------------
// Surrender (1.6 surrender.inc): the whole team votes yes, the other side wins.
// ---------------------------------------------------------------------------

public void Cmd_Surrender(int client, const char[] args) {
	if (g_Mode != KMODE_MIX || !g_InMatch[client] || g_SurStarted) return;
	int team = GetClientTeam(client);
	if (team != CS_TEAM_T && team != CS_TEAM_CT) return;
	if (g_SurDelay > GetGameTime()) {
		char t[24];
		FormatTimeMs(g_SurDelay - GetGameTime(), t, sizeof(t), false);
		Chat(client, "Wait \x0B%s\x01 for surrender!", t);
		return;
	}
	if (CountTeam(team, false) != g_TeamSizeTT) return;
	g_SurStarted = true;
	g_SurInitiator = client;
	g_SurDelay = GetGameTime() + g_cvSurDelay.FloatValue;
	g_SurYes = g_SurNo = 0;
	g_SurTime = 0;
	for (int i = 1; i <= MaxClients; i++) g_SurVoted[i] = false;
	ChatAll("Player \x0B%N\x01 (\x0B%s\x01) started a vote to surrender!", client, team == CS_TEAM_T ? "TERRORISTS" : "CTS");
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i) && !IsFakeClient(i) && GetClientTeam(i) == team) {
			Menu m = new Menu(Menu_Surrender);
			m.SetTitle("%N wants to surrender. Agree?", client);
			m.AddItem("yes", "Yes");
			m.AddItem("no", "No");
			m.ExitButton = false;
			m.Display(i, g_cvSurVoteTime.IntValue);
		}
	}
	delete g_hSurTimer;
	g_hSurTimer = CreateTimer(1.0, Timer_Surrender, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public int Menu_Surrender(Menu m, MenuAction action, int client, int item) {
	if (action == MenuAction_End) {
		delete m;
	} else if (action == MenuAction_Select) {
		if (!g_SurStarted || g_SurVoted[client] || !IsValidPlayer(g_SurInitiator)) return 0;
		if (GetClientTeam(client) != GetClientTeam(g_SurInitiator)) return 0;
		g_SurVoted[client] = true;
		if (item == 0) g_SurYes++; else g_SurNo++;
	}
	return 0;
}

public Action Timer_Surrender(Handle t) {
	int id = g_SurInitiator;
	if (!IsValidPlayer(id) || g_Mode != KMODE_MIX || GetClientTeam(id) <= CS_TEAM_SPECTATOR) {
		ResetSurrender();
		return Plugin_Stop;
	}
	int team = GetClientTeam(id);
	if (CountTeam(team, false) != g_TeamSizeTT) {
		ResetSurrender();
		return Plugin_Stop;
	}
	if (g_SurYes == g_TeamSizeTT) {
		ChatAll("Team \x0B%s\x01 surrendered!", team == CS_TEAM_T ? "TERRORISTS" : "CTS");
		CenterAll("Game Over");
		ResetSurrender();
		MixFinishedMR(team == CS_TEAM_T ? 2 : 1);
		return Plugin_Stop;
	}
	if (g_SurNo == g_TeamSizeTT) {
		ResetSurrender();
		return Plugin_Stop;
	}
	if (++g_SurTime >= g_cvSurVoteTime.IntValue) {
		for (int i = 1; i <= MaxClients; i++) {
			if (IsClientInGame(i) && GetClientTeam(i) == team) Chat(i, "Need \x0B%d/%d\x01 votes to surrender!", g_TeamSizeTT, g_TeamSizeTT);
		}
		ResetSurrender();
		return Plugin_Stop;
	}
	return Plugin_Continue;
}

void ResetSurrender() {
	g_SurStarted = false;
	g_SurInitiator = 0;
	g_SurYes = g_SurNo = 0;
	g_SurTime = 0;
	for (int i = 1; i <= MaxClients; i++) g_SurVoted[i] = false;
	g_hSurTimer = null;
}

// ---------------------------------------------------------------------------
// AFK (1.6 afk.inc): a player who has not moved 5 s into the round pauses the mix.
// ---------------------------------------------------------------------------

public Action Timer_SaveAfk(Handle t) {
	for (int i = 1; i <= MaxClients; i++) {
		if (IsClientInGame(i) && IsPlayerAlive(i) && (GetClientTeam(i) == CS_TEAM_T || GetClientTeam(i) == CS_TEAM_CT)) {
			GetClientAbsOrigin(i, g_AfkOrigin[i]);
		}
	}
	return Plugin_Stop;
}

bool PlayerIsAfk(int client) {
	if (g_Hide) return false;
	float origin[3];
	GetClientAbsOrigin(client, origin);
	return GetVectorDistance(g_AfkOrigin[client], origin) <= 1.0;
}

public Action Timer_CheckAfk(Handle t) {
	if (g_hAfkTimer != null) return Plugin_Stop;
	if (g_State != KSTATE_ENABLED || (g_Mode != KMODE_MIX && g_Status != KSTATUS_TEAMKNIFE)) {
		ResetAfkData();
		return Plugin_Stop;
	}
	g_AfkCount = 0;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || IsFakeClient(i) || !IsPlayerAlive(i)) continue;
		int team = GetClientTeam(i);
		if (team != CS_TEAM_T && team != CS_TEAM_CT) continue;
		if (PlayerIsAfk(i)) {
			g_Afk[i] = true;
			g_AfkTimer[i] = 0;
			g_AfkCount++;
		}
	}
	if (g_AfkCount) {
		if (g_Mode == KMODE_MIX) MixPause(); else KnifePause();
		ChatAll("\x0B%d\x01 players AFK, pausing the game.", g_AfkCount);
		g_hAfkTimer = CreateTimer(1.0, Timer_Afk, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
	}
	return Plugin_Stop;
}

public Action Timer_Afk(Handle t) {
	if (g_State != KSTATE_PAUSED) {
		g_hAfkTimer = null;
		ResetAfkData();
		return Plugin_Stop;
	}
	char buffer[200] = "Waiting for";
	int left;
	for (int i = 1; i <= MaxClients; i++) {
		if (!g_Afk[i]) continue;
		if (!IsClientInGame(i) || GetClientTeam(i) == CS_TEAM_SPECTATOR || !IsPlayerAlive(i) || !PlayerIsAfk(i)) {
			g_Afk[i] = false;
			continue;
		}
		g_AfkTimer[i]++;
		char s[16];
		FormatTimeMs(float(g_AfkTimer[i]), s, sizeof(s), false);
		Format(buffer, sizeof(buffer), "%s\n%N   %s", buffer, i, s);
		left++;
	}
	if (!left) {
		g_hAfkTimer = null;
		if (g_Mode == KMODE_MIX) MixUnpause(); else KnifeUnpause();
		ChatAll("LIVE! All players are here! Unpausing the match.");
		return Plugin_Stop;
	}
	for (int i = 1; i <= MaxClients; i++) HudLine(i, HUD_AFK, HUD_X, 0.14, RGB_WAIT, "%s", buffer);
	return Plugin_Continue;
}

void ResetAfkData() {
	delete g_hAfkTimer;
	g_AfkCount = 0;
	for (int i = 1; i <= MaxClients; i++) {
		g_Afk[i] = false;
		g_AfkTimer[i] = 0;
		g_AfkOrigin[i][0] = g_AfkOrigin[i][1] = g_AfkOrigin[i][2] = 0.0;
	}
}

// ---------------------------------------------------------------------------
// The match timer: plain text in the top left corner, a line for each side in its colour.
// (It was the game's hint box in the middle of the screen, which hides what is behind it.)
// ---------------------------------------------------------------------------

int g_HudTest;
float g_HudSent;
char g_HudWas[64];


// The player's game counts the time a text stays from the first time it was sent, and sending it again only changes the words.
// So a text is sent with a long time, and taken away when it is over (a few times, as a message can get lost).
void HudKeep(int channel, bool keep) {
	if (keep || !g_HudOn[channel]) return;
	g_HudOn[channel]--;
	SetHudTextParams(0.0, 0.0, 0.01, 0, 0, 0, 0, 0, 0.0, 0.0, 0.0);
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) ShowHudText(i, channel, " ");
}

void HudLine(int c, int channel, float x, float y, int rgb, const char[] fmt, any ...) {
	if (!IsClientInGame(c) || IsFakeClient(c)) return;
	char s[220];
	VFormat(s, sizeof(s), fmt, 7);
	g_HudOn[channel] = 4;
	SetHudTextParams(x, y, 3600.0, rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255, 255, 0, 0.0, 0.0, 0.0);
	ShowHudText(c, channel, "%s", s);
}

public Action Cmd_MixInfo(int args) { PrintToServer("mix: running %d, mode %d status %d state %d", g_Mode == KMODE_MIX || g_Mode == KMODE_KNIFE, g_Mode, g_Status, g_State); return Plugin_Handled; }

public Action Cmd_HudTest(int args) { g_HudTest = 120; return Plugin_Handled; }

public Action Timer_Hud(Handle t) {
	bool test = g_HudTest > 0, on = test || (g_Mode == KMODE_MIX && g_Status == KSTATUS_STARTED && g_State != KSTATE_PAUSED && g_hAfkTimer == null);
	HudKeep(HUD_HEAD, on); HudKeep(HUD_T, on); HudKeep(HUD_CT, on);
	HudKeep(HUD_MID, g_Hide || g_hPauseHud != null);
	HudKeep(HUD_AFK, g_hAfkTimer != null);
	if (!on) return Plugin_Continue;
	if (test) g_HudTest--;
	char head[40], tt[16], ct[16], all[64];
	float a = g_SidesTime[g_TeamTT], b = g_SidesTime[OtherTeam(g_TeamTT)];
	if (test) { strcopy(head, sizeof(head), "TIME LEFT TO WIN"); a = 312.0 + float(g_HudTest) / 4.0; b = 425.0; }
	else if (g_Rules == KRULES_TIMER) {
		float cap = g_cvWintime.FloatValue * 60.0;
		a = cap - a; b = cap - b;
		strcopy(head, sizeof(head), "TIME LEFT TO WIN");
	} else FormatEx(head, sizeof(head), "ROUND %d OF %d", g_SidesRounds[KTEAM_A] + g_SidesRounds[KTEAM_B] + 1, g_MaxRounds * 2);
	FormatTimeMs(a, tt, sizeof(tt), false);
	FormatTimeMs(b, ct, sizeof(ct), false);
	// only when it reads different, and once a second for those who just came in
	FormatEx(all, sizeof(all), "%s%s%s", head, tt, ct);
	if (StrEqual(all, g_HudWas) && GetGameTime() - g_HudSent < 1.0 && GetGameTime() >= g_HudSent) return Plugin_Continue;
	strcopy(g_HudWas, sizeof(g_HudWas), all);
	g_HudSent = GetGameTime();
	for (int i = 1; i <= MaxClients; i++) {
		HudLine(i, HUD_HEAD, HUD_X, 0.02, RGB_HEAD, "%s", head);
		HudLine(i, HUD_T, HUD_X, 0.055, RGB_T, "T     %s", tt);
		HudLine(i, HUD_CT, HUD_X, 0.09, RGB_CT, "CT   %s", ct);
	}
	return Plugin_Continue;
}

// ---------------------------------------------------------------------------
// Natives
// ---------------------------------------------------------------------------

public any Native_GetMode(Handle plugin, int numParams) { return g_Mode; }
public any Native_GetRules(Handle plugin, int numParams) { return g_Rules; }
public any Native_GetState(Handle plugin, int numParams) { return g_State; }
public any Native_GetStatus(Handle plugin, int numParams) { return g_Status; }
public any Native_GetTeamTT(Handle plugin, int numParams) { return g_Mode == KMODE_MIX ? g_TeamTT : 0; }
public any Native_GetScore(Handle plugin, int numParams) {
	int team = GetNativeCell(1);
	return (team == KTEAM_A || team == KTEAM_B) ? g_SidesTime[team] : 0.0;
}
public any Native_GetRounds(Handle plugin, int numParams) { return g_SidesRounds[KTEAM_A] + g_SidesRounds[KTEAM_B]; }
public any Native_GetRoundTime(Handle plugin, int numParams) {
	return (g_RunStart > 0.0 && !g_Hide) ? GetGameTime() - g_RunStart : 0.0;
}
public any Native_GetRoundLength(Handle plugin, int numParams) { return g_RoundLen; }
public any Native_InHideTime(Handle plugin, int numParams) { return g_Hide; }
public any Native_SetTimerRules(Handle plugin, int numParams) {
	float minutes = GetNativeCell(1);
	g_cvRules.IntValue = 1;
	g_Rules = KRULES_TIMER;
	if (minutes > 0.0) g_cvWintime.FloatValue = minutes;
	return 0;
}
// The site's queue (CS:GO): a team knife round decides who starts as T.
public any Native_StartKnifeRound(Handle plugin, int numParams) {
	int client = GetNativeCell(1);
	if (g_Mode == KMODE_MIX || g_Status == KSTATUS_TEAMKNIFE) return false;
	if (g_Mode != KMODE_TRAINING) TrainingStart();
	if (IsValidPlayer(client)) ChatAll("\x0B%N\x01 has started the \x0Bknife\x01 round!", client);
	g_Status = KSTATUS_TEAMKNIFE;
	KnifeStart();
	return true;
}

public any Native_StartMatch(Handle plugin, int numParams) {
	int client = GetNativeCell(1);
	if (g_Mode == KMODE_MIX) return false;
	// The site's queue starts the mix from whatever mode the server is in.
	if (g_Mode != KMODE_TRAINING) TrainingStart();
	if (IsValidPlayer(client)) ChatAll("\x0B%N\x01 has started the \x0Bmix\x01.", client);
	return MixStart();
}
public any Native_Pause(Handle plugin, int numParams) {
	if (g_Mode == KMODE_KNIFE) {
		if (g_State == KSTATE_PAUSED) return false;
		KnifePause();
		return true;
	}
	return MixPause();
}
public any Native_Unpause(Handle plugin, int numParams) {
	if (g_Mode == KMODE_KNIFE) {
		if (g_State != KSTATE_PAUSED) return false;
		KnifeUnpause();
		return true;
	}
	return MixUnpause();
}
public any Native_StopMatch(Handle plugin, int numParams) {
	if (g_Mode != KMODE_MIX) return false;
	MixStop();
	return true;
}
public any Native_IsWatcher(Handle plugin, int numParams) { return IsWatcher(GetNativeCell(1)); }
