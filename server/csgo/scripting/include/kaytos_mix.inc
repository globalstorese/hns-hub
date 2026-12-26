// KAYTOS Mix for CS:GO: the interface other plugins (kaytos_core) use.
// A port of OpenHNS HnsMatchSystem (CS 1.6) to SourceMod.
#if defined _kaytos_mix_included
  #endinput
#endif
#define _kaytos_mix_included

enum KMixMode {
	KMODE_TRAINING = 0,
	KMODE_KNIFE,
	KMODE_PUB,
	KMODE_DM,
	KMODE_MIX
};

enum KMixRules {
	KRULES_MR = 0,
	KRULES_TIMER
};

enum KMixState {
	KSTATE_DISABLED = 0,
	KSTATE_PREPARE,
	KSTATE_PAUSED,
	KSTATE_ENABLED
};

enum KMixStatus {
	KSTATUS_NONE = 0,
	KSTATUS_TEAMKNIFE,
	KSTATUS_STARTED
};

// Mix teams: A starts as T when the mix starts.
#define KTEAM_A 1
#define KTEAM_B 2

native KMixMode KMix_GetMode();
native KMixRules KMix_GetRules();
native KMixState KMix_GetState();
native KMixStatus KMix_GetStatus();
// Mix team (KTEAM_A/KTEAM_B) that is T right now (0 when no mix).
native int KMix_GetTeamTT();
// Time survived as T so far for mix team A/B (seconds).
native float KMix_GetScore(int team);
// Rounds played in the mix.
native int KMix_GetRounds();
// Seconds since the hide time of this round ended (0 before).
native float KMix_GetRoundTime();
// Seconds a round lasts after the hide time.
native float KMix_GetRoundLength();
native bool KMix_InHideTime();
// Sets the rules and the time to survive (minutes) for the next mix start.
native void KMix_SetTimerRules(float wintimeMinutes);
// Starts the mix like /start (client 0 = the server). False if it cannot start now.
native bool KMix_StartMatch(int client);
// Pause / unpause the running mix (true if the state changed).
native bool KMix_Pause();
native bool KMix_Unpause();
// Stops the running mix (counts as canceled).
native bool KMix_StopMatch();
// True when the client may use watcher commands.
native bool KMix_IsWatcher(int client);
// Start the team knife round (the winners start as T). False while a mix or knife round runs.
native bool KMix_StartKnifeRound(int client);

forward void KMix_OnMatchStarted();
forward void KMix_OnKnifeRoundStart();               // the team knife round began
forward void KMix_OnKnifeRoundEnd(bool ctWin);       // called after the swap: the winners are on T now
forward void KMix_OnMatchFinished(int winnerSide);   // 1 = T side won, 2 = CT side won (like 1.6)
forward void KMix_OnMatchCanceled();
forward void KMix_OnMatchResetRound();
forward void KMix_OnRoundStart();
forward void KMix_OnFreezeEnd();                     // hide time over: the round runs
forward void KMix_OnRoundEnd(bool ctWin);
forward void KMix_OnPlayerLeaveInMatch(int client);
forward void KMix_OnPlayerJoinInMatch(int client, bool replaced);
// A player is about to join a team. Change team (CS_TEAM_*) and return Plugin_Changed,
// or return Plugin_Handled to leave the player where he is.
forward Action KMix_OnPlayerJoin(int client, int &team);

public SharedPlugin __pl_kaytos_mix = {
	name = "kaytos_mix",
	file = "kaytos_mix.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_kaytos_mix_SetNTVOptional() {
	MarkNativeAsOptional("KMix_GetMode");
	MarkNativeAsOptional("KMix_GetRules");
	MarkNativeAsOptional("KMix_GetState");
	MarkNativeAsOptional("KMix_GetStatus");
	MarkNativeAsOptional("KMix_GetTeamTT");
	MarkNativeAsOptional("KMix_GetScore");
	MarkNativeAsOptional("KMix_GetRounds");
	MarkNativeAsOptional("KMix_GetRoundTime");
	MarkNativeAsOptional("KMix_GetRoundLength");
	MarkNativeAsOptional("KMix_InHideTime");
	MarkNativeAsOptional("KMix_StartKnifeRound");
	MarkNativeAsOptional("KMix_SetTimerRules");
	MarkNativeAsOptional("KMix_StartMatch");
	MarkNativeAsOptional("KMix_Pause");
	MarkNativeAsOptional("KMix_Unpause");
	MarkNativeAsOptional("KMix_StopMatch");
	MarkNativeAsOptional("KMix_IsWatcher");
}
#endif
