/*
 * HNS Capture - capture the flag for the OpenHNS match system.
 *
 * Active only on kaytos_aphelium and maps with "capture" in their name that contain the Capture points (info_target entities):
 *   cap_flag_t, cap_flag_ct   flag stands
 *   cap_mid                   any point on the middle line
 *   cap_jail_t, cap_jail_ct   where a jailed T / CT player is put (several allowed)
 *   cap_knife_t, cap_knife_ct the knife arena above the map (optional)
 *   cap_seat                   seats in the stands for spectators, /stands (optional)
 *   cap_flash, cap_smoke      where a flashbang / smoke grenade lies (optional)
 *
 * Everyone has one HE during the match (and one to practise with in the warm-up), the bind +HEswitch changes what it does:
 *   PUSH  explodes on the first touch and throws enemies, team mates and yourself away (no damage)
 *   WALL  sticks where it lands and a small wall comes up for a while
 *
 * The carrier can throw the flag (slot 5 and left click, or the drop key): the glowing flag flies and bounces like a nade, never more than
 * hns_cap_flagthrow units away. Where it stops the flag stands up: his team picks it up, the owners send it home.
 *
 * On such a map /mix, /start, /stop, /pause, /live, /rr, /swap and /score run
 * Capture. On every other map this plugin does nothing except answer /capture.
 *
 * While Capture runs the match system stays in training mode, so a Capture game
 * never counts as an HNS mix (stats, Elo, parses).
 *
 * Needs: ReHLDS, ReGameDLL, ReAPI, fakemeta, hamsandwich (same as the match system).
 */

#include <amxmodx>
#include <amxmisc>
#include <fakemeta>
#include <hamsandwich>
#include <reapi>
#include <hns_matchsystem>

#define TASK_TICK    771100
#define TASK_EQUIP   771200
#define TASK_HEHELP  771300
#define TICK         0.1
#define MAX_POINTS   40
#define MAX_NADES    16
#define TOUCH_XY     48.0
#define TOUCH_Z      80.0
#define HE_SELF      110.0      // the thrower is only pushed when it goes off this close to him
#define HE_CEILING   330.0      // the push lifts nobody higher than this above the flag stands
#define WALL_MARK    771551
#define HE_MARK      771560
#define MAX_WALLS    32
#define WALL_COLS    6          // a wall is this many solid columns, so it can stand at any angle
#define WALL_HALF    48.0       // half its width
#define WALL_HIGH    72.0       // higher than a crouch jump
#define WALL_DEEP    40.0       // goes on under the ground, no gap on a slope
#define NEAR_DIST    180.0      // team mates closer than this are drawn see-through

enum { ST_OFF, ST_FREEZE, ST_LIVE, ST_PAUSED };
enum { T = 1, CT = 2 };         // same numbers as TEAM_TERRORIST / TEAM_CT
enum { PAUSE_ADMIN, PAUSE_LEFT, PAUSE_AFK };
enum { NADE_FLASH, NADE_SMOKE };
enum { HE_PUSH, HE_WALL };
enum { WHY_STAB, WHY_STAB_FLAG, WHY_STOMP, WHY_FALL };

new FLAG_MODEL[3][64] = { "", "models/hnscap/flag_t.mdl", "models/hnscap/flag_ct.mdl" };
new FLAGNADE_V[3][64] = { "", "models/hnscap/v_flagnade_t.mdl", "models/hnscap/v_flagnade_ct.mdl" };   // C4 animation order
new const NADE_MODEL[2][] = { "models/w_flashbang.mdl", "models/w_smokegrenade.mdl" };
new const NADE_ITEM[2][] = { "weapon_flashbang", "weapon_smokegrenade" };
new const NADE_NAME[2][] = { "flashbang", "smoke grenade" };
new WALL_MODEL[64] = "models/hnscap/wall.mdl";
new const HE_NAME[2][] = { "PUSH", "WALL" };
new const TEAM_NAME[3][] = { "", "T", "CT" };
new const DEFAULT_MAP[] = "kaytos_capture";

// Commands of the match system and its training plugin that must not work during a game.
new const BLOCKED[][] = {
	"training", "tr", "checkpoint", "cp", "teleport", "tp", "gocheck", "gc", "stuck", "st",
	"respawn", "rp", "noclip", "clip", "angles", "ang", "weapons", "weap", "scout", "sc",
	"usp", "pistol", "awp", "sniper", "m4a1", "m4", "grenade", "flash",
	"pub", "public", "dm", "deathmatch", "dm1tt", "dm1", "zm", "zombie", "duel", "versus",
	"kniferound", "kf", "captain", "cap", "retake", "rtk", "load", "ld", "bld", "blend",
	"surrender", "sur", "co", "control", "con", "drop"
};

new bool:g_bCapMap;
new bool:g_bModels;
new g_iState;
new g_iResume;                          // state to go back to after a pause
new g_szPrefix[24];

// Map points
new Float:g_vFlag[3][3];
new Float:g_vMid[3];
new g_iAxis;                            // axis that runs from one flag to the other
new Float:g_fSideT;                     // sign of the T side on that axis
new Float:g_vSpawn[3][MAX_POINTS][3], Float:g_vSpawnAng[3][MAX_POINTS][3], g_iSpawns[3];
new Float:g_vSky[3][MAX_POINTS][3], Float:g_vSkyAng[3][MAX_POINTS][3], g_iSky[3];
new Float:g_vSeat[MAX_POINTS][3], Float:g_vSeatAng[MAX_POINTS][3], g_iSeats;
new g_iSeat[MAX_PLAYERS + 1];
new Float:g_vJail[3][MAX_POINTS][3], g_iJails[3];

// Grenades lying on the map
new Float:g_vNade[MAX_NADES][3], g_iNadeType[MAX_NADES], g_iNadeEnt[MAX_NADES], g_iNades;
new Float:g_fNadeWait[MAX_NADES];       // seconds until it is back, 0 = it is there

// HE of every player and the walls that stand now
new g_iHeMode[MAX_PLAYERS + 1];
new Float:g_fHeWait[MAX_PLAYERS + 1];   // seconds until his next HE
new Float:g_fNoFall[MAX_PLAYERS + 1];   // thrown by an HE: no fall damage until this time
new Float:g_fPushAt[MAX_PLAYERS + 1];
new g_iWall[MAX_WALLS], g_iWallCol[MAX_WALLS][WALL_COLS];
new Float:g_fWallLeft[MAX_WALLS], Float:g_vWall[MAX_WALLS][3];
new bool:g_bWallHidden[MAX_WALLS][WALL_COLS];
new g_iWalls;                           // how many stand
new g_sprBoom, g_sprBeam;

// Game
new g_iFlagEnt[3];
new g_iFlagBy[3];                       // who carries the T / CT flag, 0 = on its stand
new g_iScore[3];

// A thrown flag: first the nade flies, then the flag stands where it stopped
new bool:g_bLoose[3], bool:g_bLanded[3];
new g_iFlagNade[3], g_iThrower[3];
new Float:g_fLoose[3];                  // seconds until it goes home by itself
new Float:g_fThrown[3], Float:g_vThrow[3][3];
new bool:g_bHold[3], Float:g_vHold[3][3];   // stopped in the air by a pause
new Float:g_fTook[MAX_PLAYERS + 1], Float:g_fC4Off[MAX_PLAYERS + 1];
new g_pThrowFar, g_pThrowSpeed, g_pGround;
new Float:g_fLeft;                      // seconds left in the game
new Float:g_fFreeze;
new Float:g_fLastTick;
new bool:g_bSudden;
new g_iTickNo;
new bool:g_bEmpty = true;                // nobody was on the server a moment ago
new g_iRound;

// Captains and /ready
new bool:g_bReadyPhase, bool:g_bReady[3], g_iCap[3], Float:g_fReadyGo;

// The team that won the team knife round picks the map. The teams are kept over the map change (file FILE_NEXT).
#define FILE_NEXT   "hns_capture_next.ini"
#define PICK_TIME   25.0
#define WAIT_TIME   60.0
#define MAX_PICK    9
new g_iWon = T, bool:g_bPick, Float:g_fPickEnd, g_szPick[32], Float:g_fPickGo, g_iPickMenu;
new g_szMaps[MAX_PICK][32], g_iMaps;
new bool:g_bFresh, Float:g_fFreshAt, Trie:g_tNext, g_iNext[3], g_szNextCap[3][35], bool:g_bPlaced[MAX_PLAYERS + 1];

// Who belongs to the running game
new bool:g_bMember[MAX_PLAYERS + 1];

// What everyone did in this game, for the results window
enum _:STATS { S_SCORE, S_STAB, S_HEAD, Float:S_JAIL, S_TEAM, bool:S_PLAYED, S_NAME[32] };
new g_eStat[MAX_PLAYERS + 1][STATS];
new Trie:g_tStats;                      // SteamID -> the same, for players who left
new g_szResults[1536];                  // the last results window, for /results
new Trie:g_tLeft;                       // SteamID of a leaver -> his team
new g_iMiss[3];                         // free places after someone left
new g_iPause;                           // why the game is paused
new Float:g_fOutsider[MAX_PLAYERS + 1];
new Float:g_fSwapJail[MAX_PLAYERS + 1];
new Float:g_fIdle[MAX_PLAYERS + 1], bool:g_bAfk[MAX_PLAYERS + 1], Float:g_vLook[MAX_PLAYERS + 1][2];
new Float:g_fAfkCheck;

// Players
new bool:g_bAlive[MAX_PLAYERS + 1];
new g_iTeam[MAX_PLAYERS + 1];
new Float:g_fNoScore[MAX_PLAYERS + 1];     // when he was last told that his own flag is gone
new g_iCarry[MAX_PLAYERS + 1];          // team whose flag the player carries, 0 = none
new Float:g_fJail[MAX_PLAYERS + 1];     // seconds of jail left, 0 = free
new g_iJailSpot[MAX_PLAYERS + 1];
new Float:g_fHint[MAX_PLAYERS + 1];
new bool:g_bHidden[MAX_PLAYERS + 1];    // made non-solid for the player being moved now
new bool:g_bPassCmd[MAX_PLAYERS + 1];   // let the next command through to the match system

new g_pPoints, g_pTime, g_pJail, g_pJailFlag, g_pPerFlag, g_pFreeze, g_pFall, g_pNadeTime, g_pAfk, g_pKnifeHp, g_pAA, g_pSvAA;
new g_pHe, g_pHeTime, g_pHePush, g_pHeRadius, g_pHeWall;
new Float:g_fOldAA;                     // what the server had before this map
new g_hudTop, g_hudMe;
new g_msgDeath, g_msgRoundTime, g_msgScoreAttrib, g_msgScreenFade;

// ---------------------------------------------------------------------------
// Setup
// ---------------------------------------------------------------------------

// A model that was uploaded while the server runs is not there for the game until the next restart, and asking for it shuts
// the whole server down ("Mod_LoadModel: not found"). So look first, and take one of the game's own until then.
precache_own(szModel[64], const szInstead[]) {
	if (!file_exists(szModel, true)) {
		log_amx("%s is not there yet. Restart the server to see it.", szModel);
		copy(szModel, charsmax(szModel), szInstead);
	}
	precache_model(szModel);
}

public plugin_precache() {
	// Precached only on Capture maps, so other maps do not download the flags.
	new szMap[32];
	rh_get_mapname(szMap, charsmax(szMap));
	if (containi(szMap, "capture") != -1 || equali(szMap, "kaytos_aphelium")) {
		precache_own(FLAG_MODEL[T], "models/w_c4.mdl");
		precache_own(FLAG_MODEL[CT], "models/w_c4.mdl");
		for (new t = T; t <= CT; t++) {
			precache_own(FLAGNADE_V[t], "models/v_c4.mdl");
		}
		precache_sound("weapons/he_bounce-1.wav");
		precache_model(NADE_MODEL[NADE_FLASH]);
		precache_model(NADE_MODEL[NADE_SMOKE]);
		precache_own(WALL_MODEL, "models/w_c4.mdl");
		g_sprBoom = precache_model("sprites/zerogxplode.spr");
		g_sprBeam = precache_model("sprites/laserbeam.spr");
		precache_sound("debris/concrete1.wav");
		precache_sound("debris/bustconcrete1.wav");
		g_bModels = true;
	}
}

public plugin_init() {
	register_plugin("Match: Capture", "1.7.2", "Benji");

	g_pPoints   = create_cvar("hns_cap_points", "15", FCVAR_NONE, "Points to win (6-15)", true, 6.0, true, 15.0);
	g_pTime     = create_cvar("hns_cap_time", "15", FCVAR_NONE, "Game length in minutes (5, 15 or 20)", true, 1.0, true, 60.0);
	g_pPerFlag  = create_cvar("hns_cap_flagpoints", "3", FCVAR_NONE, "Points for one flag", true, 1.0, true, 15.0);
	g_pJail     = create_cvar("hns_cap_jail", "7", FCVAR_NONE, "Jail seconds for an intruder", true, 1.0, true, 60.0);
	g_pJailFlag = create_cvar("hns_cap_jail_flag", "10", FCVAR_NONE, "Jail seconds for a flag carrier, and for a player he lands on", true, 1.0, true, 60.0);
	g_pFreeze   = create_cvar("hns_cap_freeze", "5", FCVAR_NONE, "Countdown before the start", true, 0.0, true, 30.0);
	g_pFall     = create_cvar("hns_cap_falldamage", "1", FCVAR_NONE, "Fall damage; a deadly fall means jail", true, 0.0, true, 1.0);

	g_pNadeTime = create_cvar("hns_cap_nadetime", "90", FCVAR_NONE, "Seconds until a taken grenade is back", true, 1.0, true, 600.0);

	g_pAfk      = create_cvar("hns_cap_afk", "40", FCVAR_NONE, "Pause when a player does nothing for this long, 0 = off", true, 0.0, true, 600.0);
	g_pKnifeHp  = create_cvar("hns_cap_knifehp", "100", FCVAR_NONE, "Health in the knife rounds on this map", true, 1.0, true, 255.0);

	g_pHe       = create_cvar("hns_cap_he", "1", FCVAR_NONE, "Everyone gets an HE: +HEswitch changes push / wall", true, 0.0, true, 1.0);
	g_pHeTime   = create_cvar("hns_cap_hetime", "40", FCVAR_NONE, "Seconds until the next HE after a throw", true, 1.0, true, 600.0);
	g_pHePush   = create_cvar("hns_cap_hepush", "450", FCVAR_NONE, "How hard the HE pushes", true, 100.0, true, 1500.0);
	g_pHeRadius = create_cvar("hns_cap_heradius", "200", FCVAR_NONE, "How far the push reaches", true, 50.0, true, 600.0);
	g_pHeWall   = create_cvar("hns_cap_hewalltime", "10", FCVAR_NONE, "Seconds an HE wall stands", true, 1.0, true, 60.0);

	g_pThrowFar   = create_cvar("hns_cap_flagthrow", "200", FCVAR_NONE, "How far the flag can be thrown, in units (40 = 1 m), 0 = no throwing", true, 0.0, true, 1000.0);
	g_pThrowSpeed = create_cvar("hns_cap_flagthrowspeed", "400", FCVAR_NONE, "How fast a thrown flag flies", true, 100.0, true, 1000.0);
	g_pGround     = create_cvar("hns_cap_flagground", "8", FCVAR_NONE, "Seconds a thrown flag lies there before it goes home", true, 1.0, true, 60.0);

	g_pAA       = create_cvar("hns_cap_airaccelerate", "100", FCVAR_NONE, "sv_airaccelerate on this map", true, 1.0, true, 1000.0);
	g_pSvAA     = get_cvar_pointer("sv_airaccelerate");

	RegisterSayCmdSimple("capture", "cmdCapture");
	RegisterSayCmdSimple("results", "cmdResults");

	g_bCapMap = g_bModels && find_map_points();
	if (!g_bCapMap) {
		return;
	}

	register_clcmd("+HEswitch", "cmdHeSwitch");
	register_clcmd("-HEswitch", "cmdHeSwitchUp");       // the key goes up: nothing to do
	register_clcmd("+heswitch", "cmdHeSwitch");
	register_clcmd("-heswitch", "cmdHeSwitchUp");

	register_forward(FM_PlayerPreThink, "fwPreThinkPost", 1);
	register_forward(FM_PlayerPostThink, "fwPostThink", 0);
	register_forward(FM_StartFrame, "fwStartFrame", 0);
	register_forward(FM_AddToFullPack, "fwAddToFullPackPost", 1);
	register_forward(FM_ClientKill, "fwClientKill", 0);

	RegisterHookChain(RG_CBasePlayer_TakeDamage, "rgTakeDamage", false);
	RegisterHookChain(RG_RoundEnd, "rgRoundEnd", false);
	RegisterHookChain(RG_CBasePlayer_Killed, "rgKilledPost", true);
	RegisterHookChain(RG_CBasePlayer_Spawn, "rgSpawnPost", true);
	RegisterHookChain(RG_PlayerBlind, "rgPlayerBlind", false);
	RegisterHookChain(RG_ThrowHeGrenade, "rgThrowHe", true);
	RegisterHam(Ham_Weapon_PrimaryAttack, "weapon_knife", "hamKnifePrimary", false);
	RegisterHam(Ham_Weapon_PrimaryAttack, "weapon_c4", "hamFlagThrow", false);
	RegisterHam(Ham_Item_Deploy, "weapon_c4", "hamFlagDeploy", true);
	register_srvcmd("hns_cap_info", "cmdInfo");

	g_msgDeath = get_user_msgid("DeathMsg");
	g_msgRoundTime = get_user_msgid("RoundTime");
	g_msgScoreAttrib = get_user_msgid("ScoreAttrib");
	g_msgScreenFade = get_user_msgid("ScreenFade");
	g_tLeft = TrieCreate();
	g_tStats = TrieCreate();
	g_hudTop = CreateHudSyncObj();
	g_hudMe = CreateHudSyncObj();

	set_task(1.0, "taskCreateFlags");
	set_task(TICK, "taskTick", TASK_TICK, .flags = "b");
}

public plugin_end() {
	if (g_fOldAA > 0.0) {
		set_pcvar_float(g_pSvAA, g_fOldAA);         // other maps keep their own setting
	}
	if (g_tLeft) {
		TrieDestroy(g_tLeft);
	}
	if (g_tStats) {
		TrieDestroy(g_tStats);
	}
}

public plugin_cfg() {
	hns_get_prefix(g_szPrefix, charsmax(g_szPrefix));
	next_load();
}

stock RegisterSayCmdSimple(const szCmd[], const szFunc[]) {
	new szTemp[48];
	formatex(szTemp, charsmax(szTemp), "say /%s", szCmd);
	register_clcmd(szTemp, szFunc);
	formatex(szTemp, charsmax(szTemp), "say_team /%s", szCmd);
	register_clcmd(szTemp, szFunc);
	formatex(szTemp, charsmax(szTemp), "/%s", szCmd);
	register_clcmd(szTemp, szFunc);
}

bool:find_map_points() {
	new ent = -1, szName[32], iFound;

	while ((ent = rg_find_ent_by_class(ent, "info_target"))) {
		get_entvar(ent, var_targetname, szName, charsmax(szName));

		if (equal(szName, "cap_flag_t")) {
			get_entvar(ent, var_origin, g_vFlag[T]);
			iFound |= 1;
		} else if (equal(szName, "cap_flag_ct")) {
			get_entvar(ent, var_origin, g_vFlag[CT]);
			iFound |= 2;
		} else if (equal(szName, "cap_mid")) {
			get_entvar(ent, var_origin, g_vMid);
			iFound |= 4;
		} else if (equal(szName, "cap_jail_t")) {
			if (g_iJails[T] < MAX_POINTS) {
				get_entvar(ent, var_origin, g_vJail[T][g_iJails[T]++]);
			}
		} else if (equal(szName, "cap_jail_ct")) {
			if (g_iJails[CT] < MAX_POINTS) {
				get_entvar(ent, var_origin, g_vJail[CT][g_iJails[CT]++]);
			}
		} else if (equal(szName, "cap_knife_t") || equal(szName, "cap_knife_ct")) {
			new t = szName[10] == 't' ? T : CT;
			if (g_iSky[t] < MAX_POINTS) {
				get_entvar(ent, var_origin, g_vSky[t][g_iSky[t]]);
				get_entvar(ent, var_angles, g_vSkyAng[t][g_iSky[t]]);
				g_iSky[t]++;
			}
		} else if (equal(szName, "cap_seat")) {
			if (g_iSeats < MAX_POINTS) {
				get_entvar(ent, var_origin, g_vSeat[g_iSeats]);
				get_entvar(ent, var_angles, g_vSeatAng[g_iSeats]);
				g_vSeatAng[g_iSeats++][0] = 14.0;   // look down on the pitch
			}
		} else if (equal(szName, "cap_flash") || equal(szName, "cap_smoke")) {
			if (g_iNades < MAX_NADES) {
				get_entvar(ent, var_origin, g_vNade[g_iNades]);
				g_iNadeType[g_iNades++] = szName[4] == 'f' ? NADE_FLASH : NADE_SMOKE;
			}
		}
	}

	if (iFound != 7 || !g_iJails[T] || !g_iJails[CT]) {
		return false;
	}

	load_spawns(T, "info_player_deathmatch");
	load_spawns(CT, "info_player_start");
	if (!g_iSpawns[T] || !g_iSpawns[CT]) {
		return false;
	}

	new Float:dx = floatabs(g_vFlag[T][0] - g_vFlag[CT][0]);
	new Float:dy = floatabs(g_vFlag[T][1] - g_vFlag[CT][1]);
	g_iAxis = dx >= dy ? 0 : 1;
	g_fSideT = g_vFlag[T][g_iAxis] < g_vMid[g_iAxis] ? -1.0 : 1.0;
	return true;
}

load_spawns(team, const szClass[]) {
	new ent = -1;
	while (g_iSpawns[team] < MAX_POINTS && (ent = rg_find_ent_by_class(ent, szClass))) {
		get_entvar(ent, var_origin, g_vSpawn[team][g_iSpawns[team]]);
		get_entvar(ent, var_angles, g_vSpawnAng[team][g_iSpawns[team]]);
		g_iSpawns[team]++;
	}
}

public taskCreateFlags() {
	for (new team = T; team <= CT; team++) {
		new ent = rg_create_entity("info_target");
		if (is_nullent(ent)) {
			set_fail_state("Could not create the flags");
			return;
		}
		set_entvar(ent, var_classname, "cap_flag");
		engfunc(EngFunc_SetModel, ent, FLAG_MODEL[team]);
		g_iFlagEnt[team] = ent;
		SetTouch(ent, "touchFlag");
		flag_home(team);
	}

	for (new n = 0; n < g_iNades; n++) {
		new ent = rg_create_entity("info_target");
		if (is_nullent(ent)) {
			continue;
		}
		set_entvar(ent, var_classname, "cap_nade");
		set_entvar(ent, var_iuser1, n);
		engfunc(EngFunc_SetModel, ent, NADE_MODEL[g_iNadeType[n]]);
		g_iNadeEnt[n] = ent;
		SetTouch(ent, "touchNade");
		nade_show(n, false);
	}
}

// ---------------------------------------------------------------------------
// Grenades on the map
// ---------------------------------------------------------------------------

nade_show(n, bool:bShow) {
	new ent = g_iNadeEnt[n];
	g_fNadeWait[n] = 0.0;
	if (!ent || is_nullent(ent)) {
		return;
	}

	if (!bShow) {
		set_entvar(ent, var_solid, SOLID_NOT);
		set_entvar(ent, var_effects, get_entvar(ent, var_effects) | EF_NODRAW);
		engfunc(EngFunc_SetOrigin, ent, g_vNade[n]);
		return;
	}

	// Floats above the ground and turns, with a glow, so it is easy to see.
	new Float:vColor[3], Float:vSpin[3];
	vSpin[1] = 90.0;
	vColor[0] = g_iNadeType[n] == NADE_FLASH ? 255.0 : 120.0;
	vColor[1] = g_iNadeType[n] == NADE_FLASH ? 230.0 : 255.0;
	vColor[2] = g_iNadeType[n] == NADE_FLASH ? 120.0 : 150.0;

	set_entvar(ent, var_effects, get_entvar(ent, var_effects) & ~EF_NODRAW);
	set_entvar(ent, var_movetype, MOVETYPE_NOCLIP);
	set_entvar(ent, var_velocity, NULL_VECTOR);
	set_entvar(ent, var_avelocity, vSpin);
	set_entvar(ent, var_renderfx, kRenderFxGlowShell);
	set_entvar(ent, var_rendercolor, vColor);
	set_entvar(ent, var_renderamt, 10.0);
	set_entvar(ent, var_solid, SOLID_TRIGGER);
	engfunc(EngFunc_SetSize, ent, Float:{ -16.0, -16.0, -24.0 }, Float:{ 16.0, 16.0, 24.0 });
	engfunc(EngFunc_SetOrigin, ent, g_vNade[n]);
}

nades_show_all(bool:bShow) {
	for (new n = 0; n < g_iNades; n++) {
		nade_show(n, bShow);
	}
}

public touchNade(const ent, const id) {
	if (g_iState != ST_LIVE || id < 1 || id > MaxClients || !is_playing(id) || g_fJail[id] > 0.0) {
		return;
	}
	// Not with your head from below: you have to be up there yourself.
	new Float:vMe[3], Float:vIt[3];
	get_entvar(id, var_origin, vMe);
	get_entvar(ent, var_origin, vIt);
	if (vMe[2] < vIt[2] - 30.0) {
		return;
	}
	new n = get_entvar(ent, var_iuser1);
	if (n < 0 || n >= g_iNades || g_iNadeEnt[n] != ent || g_fNadeWait[n] > 0.0 || !give_nade(id, g_iNadeType[n])) {
		return;
	}
	nade_show(n, false);
	g_fNadeWait[n] = get_pcvar_float(g_pNadeTime);
	client_print(id, print_center, "You picked up a %s", NADE_NAME[g_iNadeType[n]]);
}

// false: he already carries as many as he can (2 flashbangs, 1 smoke).
bool:give_nade(id, type) {
	new WeaponIdType:wpn = type == NADE_FLASH ? WEAPON_FLASHBANG : WEAPON_SMOKEGRENADE;
	new iHas = user_has_weapon(id, type == NADE_FLASH ? CSW_FLASHBANG : CSW_SMOKEGRENADE) ? rg_get_user_bpammo(id, wpn) : 0;
	if (iHas >= (type == NADE_FLASH ? 2 : 1)) {
		return false;
	}
	if (iHas) {
		rg_set_user_bpammo(id, wpn, iHas + 1);
	} else {
		rg_give_item(id, NADE_ITEM[type]);
	}
	return true;
}

tick_nades(Float:dt) {
	for (new n = 0; n < g_iNades; n++) {
		if (g_fNadeWait[n] > 0.0) {
			g_fNadeWait[n] -= dt;
			if (g_fNadeWait[n] <= 0.0) {
				nade_show(n, true);
			}
		}
	}
}

// Decides every flash during Capture. The match system never lets T be blinded, which is
// right for HNS but not here, so the blinding is done in this plugin instead.
public rgPlayerBlind(const id, const inflictor, const attacker, const Float:fadeTime, const Float:fadeHold, const alpha) {
	// Your own flash never blinds you or a team mate.
	new bool:bMate = attacker == id;
	if (!bMate && attacker >= 1 && attacker <= MaxClients && is_user_connected(attacker)) {
		bMate = get_member(attacker, m_iTeam) == get_member(id, m_iTeam);
	}
	if (g_iState == ST_OFF) {
		return bMate ? HC_BREAK : HC_CONTINUE;
	}

	if (g_iState == ST_LIVE && is_playing(id) && g_fJail[id] <= 0.0 && !bMate) {
		screen_fade(id, fadeTime, fadeHold, alpha);
		set_member(id, m_blindStartTime, get_gametime());
		set_member(id, m_blindUntilTime, get_gametime() + fadeTime * 0.33);
		set_member(id, m_blindHoldTime, fadeHold);
		set_member(id, m_blindFadeTime, fadeTime);
		set_member(id, m_blindAlpha, alpha);

		for (new i = 1; i <= MaxClients; i++) {     // whoever watches him in first person
			if (i != id && is_user_connected(i) && !is_user_alive(i) && get_entvar(i, var_iuser1) == OBS_IN_EYE && get_entvar(i, var_iuser2) == id) {
				screen_fade(i, fadeTime, fadeHold, alpha);
			}
		}
	}
	return HC_BREAK;
}

screen_fade(id, Float:fadeTime, Float:fadeHold, alpha) {
	message_begin(MSG_ONE, g_msgScreenFade, .player = id);
	write_short(clamp(floatround(fadeTime * 4096.0), 0, 65535));
	write_short(clamp(floatround(fadeHold * 4096.0), 0, 65535));
	write_short(0);
	write_byte(255);
	write_byte(255);
	write_byte(255);
	write_byte(alpha);
	message_end();
}

// ---------------------------------------------------------------------------
// HE: push or wall
// ---------------------------------------------------------------------------

// Everyone without an HE gets the next one when his time is up. In jail the time runs, the HE waits outside.
// The HE works in the match, and in the warm-up to practise with.
bool:he_warmup() {
	return g_iState == ST_OFF && (!g_bReadyPhase || g_bFresh) && !g_bPick && hns_get_mode() == MODE_TRAINING;
}

tick_he(Float:dt) {
	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i) || !is_playing(i)) {
			continue;
		}
		if (g_fHeWait[i] > 0.0) {
			g_fHeWait[i] = floatmax(g_fHeWait[i] - dt, 0.0);
		}
		if (g_fHeWait[i] <= 0.0 && g_fJail[i] <= 0.0 && get_pcvar_num(g_pHe) && !he_has(i)) {
			new iSwitch = get_member(i, m_iAutoWepSwitch);
			set_member(i, m_iAutoWepSwitch, 0);         // do not pull the knife out of his hand
			rg_give_item(i, "weapon_hegrenade");
			set_member(i, m_iAutoWepSwitch, iSwitch);
		}
	}

	if (!g_iWalls) {
		return;
	}
	for (new w = 0; w < MAX_WALLS; w++) {
		if (!g_iWall[w]) {
			continue;
		}
		g_fWallLeft[w] -= dt;
		if (g_fWallLeft[w] <= 0.0) {
			wall_remove(w, true);
		} else if (g_fWallLeft[w] < 1.5) {              // blinks before it goes
			set_entvar(g_iWall[w], var_rendermode, kRenderTransAlpha);
			set_entvar(g_iWall[w], var_renderamt, g_iTickNo % 4 < 2 ? 90.0 : 200.0);
		}
	}
}

bool:he_has(id) {
	return user_has_weapon(id, CSW_HEGRENADE) && rg_get_user_bpammo(id, WEAPON_HEGRENADE) > 0;
}

he_text(id, szText[], iLen) {
	szText[0] = 0;
	if (!get_pcvar_num(g_pHe)) {
		return;
	}
	if (he_has(id)) {
		formatex(szText, iLen, "^nHE: %s   (+HEswitch: %s)", HE_NAME[g_iHeMode[id]], HE_NAME[1 - g_iHeMode[id]]);
	} else if (g_fHeWait[id] > 0.0) {
		formatex(szText, iLen, "^nnext HE in %d   (%s)", floatround(g_fHeWait[id], floatround_ceil), HE_NAME[g_iHeMode[id]]);
	}
}

// bind "key" "+HEswitch": works any time, also before he holds the HE.
public cmdHeSwitch(id) {
	if (!is_user_connected(id) || !get_pcvar_num(g_pHe)) {
		return PLUGIN_HANDLED;
	}
	g_iHeMode[id] = 1 - g_iHeMode[id];
	client_print(id, print_center, "HE: %s", HE_NAME[g_iHeMode[id]]);
	client_cmd(id, "spk buttons/lightswitch2");
	return PLUGIN_HANDLED;
}

public cmdHeSwitchUp(id) {
	return PLUGIN_HANDLED;
}

he_help(id) {
	if (get_pcvar_num(g_pHe)) {
		client_print_color(id, print_team_default, "%s HE: switch ^4PUSH ^1/ ^4WALL ^1with your own key. Type in console: ^4bind ^"key^" ^"+HEswitch^"", g_szPrefix);
	}
}

public taskHeHelp(id) {
	id -= TASK_HEHELP;
	if (is_user_connected(id)) {
		he_help(id);
	}
}

public rgThrowHe(const id) {
	new bool:bWarm = he_warmup();
	if ((g_iState == ST_OFF && !bWarm) || !get_pcvar_num(g_pHe) || id < 1 || id > MaxClients) {
		return;
	}
	new ent = GetHookChainReturn(ATYPE_INTEGER);
	if (is_nullent(ent)) {
		return;
	}
	if (g_iState != ST_LIVE && !bWarm) {                // countdown or pause: he gets it back
		he_kill(ent);
		return;
	}
	g_fHeWait[id] = bWarm ? 3.0 : get_pcvar_float(g_pHeTime);

	set_entvar(ent, var_iuser3, HE_MARK + g_iHeMode[id]);
	set_entvar(ent, var_iuser4, id);
	set_entvar(ent, var_dmg, 0.0);
	set_entvar(ent, var_dmgtime, get_gametime() + 60.0);
	SetTouch(ent, "touchHe");
	SetThink(ent, "thinkHe");
	set_entvar(ent, var_nextthink, get_gametime() + 6.0);

	new bool:bWall = g_iHeMode[id] == HE_WALL;
	message_begin(MSG_BROADCAST, SVC_TEMPENTITY);
	write_byte(TE_BEAMFOLLOW);
	write_short(ent);
	write_short(g_sprBeam);
	write_byte(6);
	write_byte(3);
	write_byte(bWall ? 235 : 255);
	write_byte(bWall ? 200 : 90);
	write_byte(bWall ? 60 : 40);
	write_byte(170);
	message_end();
}

he_kill(ent) {
	SetTouch(ent, "");
	set_entvar(ent, var_solid, SOLID_NOT);
	set_entvar(ent, var_effects, get_entvar(ent, var_effects) | EF_NODRAW);
	set_entvar(ent, var_flags, get_entvar(ent, var_flags) | FL_KILLME);
}

public thinkHe(const ent) {
	he_kill(ent);                                       // never touched anything
}

public touchHe(const ent, const other) {
	new id = get_entvar(ent, var_iuser4);
	if (other == id) {
		return;
	}
	new Float:v[3], Float:vel[3], Float:a[3], Float:b[3], Float:n[3];
	get_entvar(ent, var_origin, v);
	get_entvar(ent, var_velocity, vel);
	if ((g_iState != ST_LIVE && !he_warmup()) || !is_user_connected(id) || engfunc(EngFunc_PointContents, v) == CONTENTS_SKY) {
		he_kill(ent);
		return;
	}
	new iMode = get_entvar(ent, var_iuser3) - HE_MARK;
	if (iMode == HE_WALL && other > 0 && (other <= MaxClients || get_entvar(other, var_solid) != SOLID_BSP)) {
		// A player, a flag or another HE wall: the wall comes up at once on the ground right below.
		new Float:len2 = floatmax(vector_length(vel), 1.0);
		for (new i = 0; i < 3; i++) {
			a[i] = v[i] - vel[i] / len2 * 10.0;
		}
		b = a;
		b[2] -= 200.0;
		new Float:fr2;
		engfunc(EngFunc_TraceLine, a, b, IGNORE_MONSTERS, ent, 0);
		get_tr2(0, TR_flFraction, fr2);
		if (fr2 >= 1.0) {
			return;                                     // nothing below: it goes on falling
		}
		get_tr2(0, TR_vecEndPos, v);
		get_tr2(0, TR_vecPlaneNormal, n);
		if (n[2] < 0.7 || engfunc(EngFunc_PointContents, v) == CONTENTS_SKY) {
			return;
		}
		for (new i = 0; i < 3; i++) {
			vel[i] /= len2;
		}
		he_kill(ent);
		wall_make(id, v, n, vel);
		return;
	}

	// What did it hit, and which way does that face?
	new Float:len = vector_length(vel), Float:fr;
	if (len < 1.0) {
		vel[2] = -1.0;
		len = 1.0;
	}
	for (new i = 0; i < 3; i++) {
		vel[i] /= len;
		a[i] = v[i] - vel[i] * 12.0;
		b[i] = v[i] + vel[i] * 20.0;
	}
	engfunc(EngFunc_TraceLine, a, b, IGNORE_MONSTERS, ent, 0);
	get_tr2(0, TR_flFraction, fr);
	if (fr >= 1.0) {                                    // an edge: look straight down
		a = v;
		b = v;
		b[2] -= 24.0;
		engfunc(EngFunc_TraceLine, a, b, IGNORE_MONSTERS, ent, 0);
		get_tr2(0, TR_flFraction, fr);
	}
	if (fr < 1.0) {
		get_tr2(0, TR_vecEndPos, v);
		get_tr2(0, TR_vecPlaneNormal, n);
	} else {
		n[2] = 1.0;
	}
	if (iMode == HE_WALL && fr < 1.0 && engfunc(EngFunc_PointContents, v) == CONTENTS_SKY) {
		he_kill(ent);
		return;
	}
	he_kill(ent);

	if (iMode == HE_WALL) {
		wall_make(id, v, n, vel);
	} else {
		for (new i = 0; i < 3; i++) {
			v[i] += n[i] * 4.0;
		}
		he_push(id, v);
	}
}

// Throws everyone near the point away from it: enemies, team mates and the thrower himself. No damage, not through walls.
he_push(owner, const Float:v[3]) {
	new Float:p[3], Float:d[3], Float:vel[3], Float:lo[3], Float:hi[3], Float:fr;
	new Float:fRadius = get_pcvar_float(g_pHeRadius), Float:fPush = get_pcvar_float(g_pHePush);

	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i) || !is_playing(i) || g_fJail[i] > 0.0) {
			continue;
		}
		get_entvar(i, var_absmin, lo);
		get_entvar(i, var_absmax, hi);
		new Float:q = 0.0;
		for (new k = 0; k < 3; k++) {                   // distance to his body, not to his middle
			d[k] = floatclamp(v[k], lo[k], hi[k]) - v[k];
			q += d[k] * d[k];
		}
		q = floatsqroot(q);
		if (q > (i == owner ? floatmin(HE_SELF, fRadius) : fRadius)) {
			continue;
		}
		get_entvar(i, var_origin, p);
		engfunc(EngFunc_TraceLine, v, p, IGNORE_MONSTERS, i, 0);
		get_tr2(0, TR_flFraction, fr);
		if (fr < 1.0) {
			p[2] += 24.0;
			engfunc(EngFunc_TraceLine, v, p, IGNORE_MONSTERS, i, 0);
			get_tr2(0, TR_flFraction, fr);
			if (fr < 1.0) {
				continue;
			}
			p[2] -= 24.0;
		}

		for (new k = 0; k < 3; k++) {
			d[k] = p[k] - v[k];
		}
		new Float:len = floatmax(vector_length(d), 1.0);
		new Float:f = fPush * (1.0 - 0.5 * q / fRadius) / len;
		get_entvar(i, var_velocity, vel);
		if (vel[2] < 0.0) {
			vel[2] = 0.0;
		}
		for (new k = 0; k < 3; k++) {
			vel[k] += d[k] * f;
		}
		vel[2] = floatclamp(vel[2], 300.0, 560.0);      // always off the ground
		// Never so high that he gets over the edge of the map, also not from a roof.
		new Float:fRoom = g_vFlag[T][2] + HE_CEILING - (p[2] - 36.0);
		vel[2] = floatmin(vel[2], fRoom > 0.0 ? floatsqroot(1600.0 * fRoom) : 0.0);
		new Float:h = floatsqroot(vel[0] * vel[0] + vel[1] * vel[1]);
		if (h > 900.0) {
			vel[0] *= 900.0 / h;
			vel[1] *= 900.0 / h;
		}
		set_entvar(i, var_flags, get_entvar(i, var_flags) & ~FL_ONGROUND);
		set_entvar(i, var_groundentity, 0);
		set_entvar(i, var_velocity, vel);
		g_fPushAt[i] = get_gametime();
		g_fNoFall[i] = get_gametime() + 8.0;
	}

	engfunc(EngFunc_MessageBegin, MSG_PVS, SVC_TEMPENTITY, v, 0);
	write_byte(TE_EXPLOSION);
	engfunc(EngFunc_WriteCoord, v[0]);
	engfunc(EngFunc_WriteCoord, v[1]);
	engfunc(EngFunc_WriteCoord, v[2] + 12.0);
	write_short(g_sprBoom);
	write_byte(14);
	write_byte(24);
	write_byte(TE_EXPLFLAG_NOPARTICLES);
	message_end();

	engfunc(EngFunc_MessageBegin, MSG_PVS, SVC_TEMPENTITY, v, 0);     // ring as wide as the push
	write_byte(TE_BEAMCYLINDER);
	engfunc(EngFunc_WriteCoord, v[0]);
	engfunc(EngFunc_WriteCoord, v[1]);
	engfunc(EngFunc_WriteCoord, v[2] + 8.0);
	engfunc(EngFunc_WriteCoord, v[0]);
	engfunc(EngFunc_WriteCoord, v[1]);
	engfunc(EngFunc_WriteCoord, v[2] + 8.0 + fRadius * 2.0);
	write_short(g_sprBeam);
	write_byte(0);
	write_byte(0);
	write_byte(4);
	write_byte(14);
	write_byte(0);
	write_byte(255);
	write_byte(140);
	write_byte(60);
	write_byte(190);
	write_byte(0);
	message_end();
}

// On the ground it stands across the throw, on a wall it sticks straight out of it.
wall_make(id, const Float:v[3], const Float:n[3], const Float:dir[3]) {
	new w = 0;
	while (w < MAX_WALLS && g_iWall[w]) {
		w++;
	}
	if (w == MAX_WALLS) {
		return;
	}

	new Float:ax[2], Float:o[3], Float:len, Float:a[3], Float:b[3], Float:fr;
	o = v;
	if (floatabs(n[2]) >= 0.7) {
		ax[0] = dir[1];
		ax[1] = -dir[0];
		len = floatsqroot(ax[0] * ax[0] + ax[1] * ax[1]);
		if (len < 0.15) {                               // thrown straight down: across his view
			get_entvar(id, var_v_angle, a);
			ax[0] = floatsin(a[1], degrees);
			ax[1] = -floatcos(a[1], degrees);
			len = 1.0;
		}
		if (n[2] < 0.0) {
			o[2] -= WALL_HIGH;
		}
	} else {
		ax[0] = n[0];
		ax[1] = n[1];
		len = floatsqroot(ax[0] * ax[0] + ax[1] * ax[1]);
	}
	ax[0] /= len;
	ax[1] /= len;
	if (floatabs(n[2]) < 0.7) {
		o[0] += ax[0] * (WALL_HALF - 4.0);
		o[1] += ax[1] * (WALL_HALF - 4.0);
		a[0] = v[0] + ax[0] * 12.0;
		a[1] = v[1] + ax[1] * 12.0;
		a[2] = v[2];
		b = a;
		b[2] -= 100.0;
		engfunc(EngFunc_TraceLine, a, b, IGNORE_MONSTERS, 0, 0);
		get_tr2(0, TR_flFraction, fr);
		if (fr < 1.0) {
			get_tr2(0, TR_vecEndPos, b);
			o[2] = b[2];                                // the ground is near: stand on it, no gap under it
		} else {
			o[2] -= WALL_HIGH * 0.5;
		}
	}

	new ent = rg_create_entity("info_target");
	if (is_nullent(ent)) {
		return;
	}
	new Float:ang[3], Float:vColor[3];
	ang[1] = floatatan2(ax[1], ax[0], degrees);
	vColor[0] = g_iTeam[id] == T ? 255.0 : 40.0;
	vColor[1] = g_iTeam[id] == T ? 40.0 : 110.0;
	vColor[2] = g_iTeam[id] == T ? 40.0 : 255.0;
	set_entvar(ent, var_classname, "cap_wall");
	engfunc(EngFunc_SetModel, ent, WALL_MODEL);
	set_entvar(ent, var_movetype, MOVETYPE_NONE);
	set_entvar(ent, var_solid, SOLID_NOT);
	set_entvar(ent, var_angles, ang);
	set_entvar(ent, var_renderfx, kRenderFxGlowShell);
	set_entvar(ent, var_rendercolor, vColor);
	set_entvar(ent, var_renderamt, 6.0);
	engfunc(EngFunc_SetSize, ent, Float:{ -48.0, -48.0, -40.0 }, Float:{ 48.0, 48.0, 72.0 });
	engfunc(EngFunc_SetOrigin, ent, o);
	flag_anim(ent, 1);
	emit_sound(ent, CHAN_BODY, "debris/concrete1.wav", 1.0, ATTN_NORM, 0, PITCH_NORM);

	g_iWall[w] = ent;
	g_vWall[w] = o;
	g_fWallLeft[w] = get_pcvar_float(g_pHeWall);
	g_iWalls++;

	// The solid part: boxes can not be turned, so a wall at an angle is a row of small ones.
	new bool:bStraight = floatabs(ax[0]) > 0.998 || floatabs(ax[1]) > 0.998;
	new Float:lo[3], Float:hi[3];
	hi[0] = bStraight && floatabs(ax[0]) > 0.5 ? WALL_HALF : 8.0;
	hi[1] = bStraight && floatabs(ax[1]) > 0.5 ? WALL_HALF : 8.0;
	hi[2] = WALL_HIGH;
	lo[0] = -hi[0];
	lo[1] = -hi[1];
	lo[2] = -WALL_DEEP;
	for (new c = 0; c < (bStraight ? 1 : WALL_COLS); c++) {
		new col = rg_create_entity("info_target");
		if (is_nullent(col)) {
			continue;
		}
		a = o;
		if (!bStraight) {
			new Float:f = (float(c) - float(WALL_COLS - 1) * 0.5) * 2.0 * WALL_HALF / float(WALL_COLS);
			a[0] += ax[0] * f;
			a[1] += ax[1] * f;
		}
		set_entvar(col, var_classname, "cap_wallpart");
		engfunc(EngFunc_SetModel, col, WALL_MODEL);     // drawn fully see-through, but the player's own game has to know it
		set_entvar(col, var_movetype, MOVETYPE_NONE);
		set_entvar(col, var_rendermode, kRenderTransAlpha);
		set_entvar(col, var_renderamt, 0.0);
		set_entvar(col, var_iuser3, WALL_MARK);
		set_entvar(col, var_solid, SOLID_BBOX);
		engfunc(EngFunc_SetSize, col, lo, hi);
		engfunc(EngFunc_SetOrigin, col, a);
		g_iWallCol[w][c] = col;
	}
}

wall_remove(w, bool:bSound) {
	if (bSound) {
		emit_sound(g_iWall[w], CHAN_BODY, "debris/bustconcrete1.wav", 0.7, ATTN_NORM, 0, PITCH_NORM);
	}
	set_entvar(g_iWall[w], var_flags, get_entvar(g_iWall[w], var_flags) | FL_KILLME);
	g_iWall[w] = 0;
	g_iWalls--;
	for (new c = 0; c < WALL_COLS; c++) {
		if (g_iWallCol[w][c]) {
			set_entvar(g_iWallCol[w][c], var_solid, SOLID_NOT);
			set_entvar(g_iWallCol[w][c], var_flags, get_entvar(g_iWallCol[w][c], var_flags) | FL_KILLME);
			g_iWallCol[w][c] = 0;
		}
		g_bWallHidden[w][c] = false;
	}
}

// Someone stood where a wall came up: the parts he is in let him walk out and are solid for him after that.
walls_let_out(id) {
	if (!g_iWalls) {
		return;
	}
	new Float:v[3];
	get_entvar(id, var_origin, v);
	for (new w = 0; w < MAX_WALLS; w++) {
		if (!g_iWall[w] || get_distance_f(v, g_vWall[w]) > 200.0) {
			continue;
		}
		for (new c = 0; c < WALL_COLS; c++) {
			if (g_iWallCol[w][c] && overlap(id, g_iWallCol[w][c])) {
				set_entvar(g_iWallCol[w][c], var_solid, SOLID_NOT);
				g_bWallHidden[w][c] = true;
			}
		}
	}
}

// New round, new game or the end: no walls, nothing in the air, everyone starts with an HE again.
he_clear() {
	for (new w = 0; w < MAX_WALLS; w++) {
		if (g_iWall[w]) {
			wall_remove(w, false);
		}
	}
	new ent = MaxClients;
	while ((ent = rg_find_ent_by_class(ent, "grenade"))) {
		new iMark = get_entvar(ent, var_iuser3) - HE_MARK;
		if (iMark == HE_PUSH || iMark == HE_WALL) {
			he_kill(ent);
		}
	}
	for (new i = 1; i <= MaxClients; i++) {
		g_fHeWait[i] = 0.0;
		g_fNoFall[i] = 0.0;
	}
}

// ---------------------------------------------------------------------------
// Flags
// ---------------------------------------------------------------------------

flag_home(team) {
	new ent = g_iFlagEnt[team];
	new id = g_iFlagBy[team];
	g_iFlagBy[team] = 0;
	loose_end(team);

	if (id) {
		g_iCarry[id] = 0;
		if (is_user_connected(id)) {
			carrier_glow(id, 0);
		}
	}
	if (!ent || is_nullent(ent)) {
		return;
	}

	new Float:vAng[3];
	vAng[1] = angle_to_mid(team) + 90.0;            // the cloth is seen in full from the middle

	set_entvar(ent, var_effects, get_entvar(ent, var_effects) & ~EF_NODRAW);
	set_entvar(ent, var_aiment, 0);
	set_entvar(ent, var_movetype, MOVETYPE_NONE);
	set_entvar(ent, var_solid, SOLID_TRIGGER);
	set_entvar(ent, var_angles, vAng);
	flag_anim(ent, 0);
	engfunc(EngFunc_SetSize, ent, Float:{ -24.0, -24.0, 0.0 }, Float:{ 24.0, 24.0, 72.0 });
	engfunc(EngFunc_SetOrigin, ent, g_vFlag[team]);
}

flag_take(team, id) {
	new ent = g_iFlagEnt[team];
	new bool:bPass = g_bLoose[team];
	loose_end(team);
	g_fTook[id] = get_gametime();
	set_entvar(ent, var_effects, get_entvar(ent, var_effects) & ~EF_NODRAW);
	g_iFlagBy[team] = id;
	g_iCarry[id] = team;

	set_entvar(ent, var_solid, SOLID_NOT);
	set_entvar(ent, var_movetype, MOVETYPE_FOLLOW);
	set_entvar(ent, var_aiment, id);
	flag_anim(ent, 1);
	carrier_glow(id, team);

	play_all("buttons/blip2");
	if (bPass) {
		client_print_color(0, print_team_default, "%s ^3%n ^1picked up the ^4%s ^1flag.", g_szPrefix, id, TEAM_NAME[team]);
		return;
	}
	client_print_color(0, print_team_default, "%s ^3%n ^1took the ^4%s ^1flag! He can be stabbed ^4anywhere^1.", g_szPrefix, id, TEAM_NAME[team]);
	big_text(team == T ? 255 : 80, team == T ? 80 : 150, team == T ? 80 : 255, 3.0, "%n TOOK THE %s FLAG", id, TEAM_NAME[team]);
	if (flag_away(T) && flag_away(CT)) {
		client_print_color(0, print_team_default, "%s ^4Both flags are taken^1! Nobody can score until a team gets its own flag back.", g_szPrefix);
	}
}

flag_anim(ent, seq) {
	set_entvar(ent, var_sequence, seq);
	set_entvar(ent, var_frame, 0.0);
	set_entvar(ent, var_framerate, 1.0);
	set_entvar(ent, var_animtime, get_gametime());
}

carrier_glow(id, team) {
	new Float:vColor[3];
	if (!team) {
		set_entvar(id, var_renderfx, kRenderFxNone);
		set_entvar(id, var_rendercolor, vColor);
		set_entvar(id, var_renderamt, 0.0);
		return;
	}
	vColor[0] = team == T ? 255.0 : 40.0;
	vColor[1] = team == T ? 40.0 : 110.0;
	vColor[2] = team == T ? 40.0 : 255.0;
	set_entvar(id, var_renderfx, kRenderFxGlowShell);
	set_entvar(id, var_rendercolor, vColor);
	set_entvar(id, var_renderamt, 12.0);
}

public touchFlag(const ent, const id) {
	if (g_iState != ST_LIVE || id < 1 || id > MaxClients || !is_playing(id) || g_fJail[id] > 0.0) {
		return;
	}
	new team = ent == g_iFlagEnt[T] ? T : CT;
	if (g_bLoose[team]) {
		loose_touch(team, id);
		return;
	}
	if (g_iCarry[id]) {
		return;
	}
	if (g_iTeam[id] != team && !g_iFlagBy[team]) {
		flag_take(team, id);
	}
}

bool:flag_away(team) {
	return g_iFlagBy[team] || g_bLoose[team];
}

// ---------------------------------------------------------------------------
// Throwing the flag
// ---------------------------------------------------------------------------

// The flag is in the C4 slot. Whoever carries it has the item, nobody else.
flag_items() {
	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_alive(i)) {
			continue;
		}
		new bool:bHas = bool:user_has_weapon(i, CSW_C4);
		new bool:bWant = g_iCarry[i] && get_pcvar_num(g_pThrowFar) > 0;
		if (bWant && bHas && get_user_weapon(i) == CSW_C4) {       // the nade in his hand lights up everything around him
			new Float:v[3];
			get_entvar(i, var_origin, v);
			flag_light(g_iCarry[i], v);
		}
		if (bWant && !bHas) {
			new iSwitch = get_member(i, m_iAutoWepSwitch);
			set_member(i, m_iAutoWepSwitch, 0);         // his knife stays in his hand
			rg_give_item(i, "weapon_c4");
			set_member(i, m_iAutoWepSwitch, iSwitch);
		} else if (!bWant && bHas && get_gametime() >= g_fC4Off[i]) {
			new bool:bInHand = get_user_weapon(i) == CSW_C4;
			rg_remove_item(i, "weapon_c4");
			if (bInHand) {
				engclient_cmd(i, "weapon_knife");
			}
		}
	}
}

public hamFlagDeploy(const wpn) {
	new id = get_member(wpn, m_pPlayer);
	if (id >= 1 && id <= MaxClients && g_iCarry[id]) {
		set_entvar(id, var_viewmodel, FLAGNADE_V[g_iCarry[id]]);
		set_entvar(id, var_weaponmodel, "models/p_hegrenade.mdl");
	}
}

public hamFlagThrow(const wpn) {
	new id = get_member(wpn, m_pPlayer);
	if (id < 1 || id > MaxClients || g_iState == ST_OFF) {
		return HAM_IGNORED;
	}
	set_member(wpn, m_Weapon_flNextPrimaryAttack, 0.3);
	flag_throw(id, true);
	return HAM_SUPERCEDE;
}

// server console: how the game stands
public cmdInfo() {
	server_print("[capture] state %d pause %d tick %d left %.0f score %d:%d", g_iState, g_iPause, g_iTickNo, g_fLeft, g_iScore[T], g_iScore[CT]);
	for (new t = T; t <= CT; t++) {
		server_print("[capture] %s flag: carrier %d thrown %d lies %d seconds %.1f", TEAM_NAME[t], g_iFlagBy[t], g_bLoose[t], g_bLanded[t], g_fLoose[t]);
	}
}

cmdDropFlag(id) {
	if (g_iState == ST_OFF) {
		return PLUGIN_CONTINUE;
	}
	if (g_iCarry[id]) {
		flag_throw(id, get_user_weapon(id) == CSW_C4);
		return PLUGIN_HANDLED;
	}
	return user_has_weapon(id, CSW_C4) ? PLUGIN_HANDLED : PLUGIN_CONTINUE;
}

flag_throw(id, bool:bInHand) {
	new team = g_iCarry[id];
	new Float:now = get_gametime();
	if (g_iState != ST_LIVE || !team || !is_playing(id) || g_fJail[id] > 0.0 || now < g_fTook[id] + 0.4 || !get_pcvar_num(g_pThrowFar)) {
		return;
	}
	new nade = rg_create_entity("info_target");
	if (is_nullent(nade)) {
		return;
	}
	new Float:v[3], Float:a[3], Float:dir[3];
	get_entvar(id, var_origin, v);
	get_entvar(id, var_view_ofs, a);
	v[2] += a[2];
	get_entvar(id, var_v_angle, a);
	angle_vector(a, ANGLEVECTOR_FORWARD, dir);
	new Float:fSpeed = get_pcvar_float(g_pThrowSpeed);
	for (new i = 0; i < 3; i++) {
		dir[i] *= fSpeed;
	}

	// the flag leaves his back
	new ent = g_iFlagEnt[team];
	g_iCarry[id] = 0;
	g_iFlagBy[team] = 0;
	carrier_glow(id, 0);
	set_entvar(ent, var_aiment, 0);
	set_entvar(ent, var_movetype, MOVETYPE_NONE);
	set_entvar(ent, var_solid, SOLID_NOT);
	set_entvar(ent, var_effects, get_entvar(ent, var_effects) | EF_NODRAW);

	g_bLoose[team] = true;
	g_bLanded[team] = g_bHold[team] = false;
	g_iThrower[team] = id;
	g_fThrown[team] = now;
	g_fLoose[team] = get_pcvar_float(g_pGround);
	g_vThrow[team] = v;
	g_iFlagNade[team] = nade;

	set_entvar(nade, var_classname, "cap_flagnade");
	engfunc(EngFunc_SetModel, nade, FLAG_MODEL[team]);          // you see the flag itself fly
	engfunc(EngFunc_SetSize, nade, Float:{ -3.0, -3.0, 0.0 }, Float:{ 3.0, 3.0, 6.0 });
	engfunc(EngFunc_SetOrigin, nade, v);
	set_entvar(nade, var_iuser1, team);
	set_entvar(nade, var_solid, SOLID_TRIGGER);         // flies through players, whoever is close catches it
	set_entvar(nade, var_movetype, MOVETYPE_BOUNCE);
	set_entvar(nade, var_gravity, 1.0);
	set_entvar(nade, var_friction, 0.55);
	set_entvar(nade, var_velocity, dir);
	a[0] = 20.0;
	a[2] = 0.0;
	set_entvar(nade, var_angles, a);
	set_entvar(nade, var_avelocity, Float:{ 420.0, 90.0, 0.0 });
	flag_anim(nade, 1);
	new Float:c[3];
	c[0] = team == T ? 255.0 : 30.0;
	c[1] = team == T ? 30.0 : 100.0;
	c[2] = team == T ? 30.0 : 255.0;
	set_entvar(nade, var_renderfx, kRenderFxGlowShell);
	set_entvar(nade, var_rendercolor, c);
	set_entvar(nade, var_renderamt, 25.0);
	SetTouch(nade, "touchFlagNade");
	SetThink(nade, "thinkFlagNade");
	set_entvar(nade, var_nextthink, now + 0.02);

	message_begin(MSG_BROADCAST, SVC_TEMPENTITY);
	write_byte(TE_BEAMFOLLOW);
	write_short(nade);
	write_short(g_sprBeam);
	write_byte(5);
	write_byte(4);
	write_byte(floatround(c[0]));
	write_byte(floatround(c[1]));
	write_byte(floatround(c[2]));
	write_byte(200);
	message_end();

	if (bInHand) {                                      // the throw is seen before the empty hand goes
		g_fC4Off[id] = now + 0.35;
		set_entvar(id, var_weaponanim, 2);
		message_begin(MSG_ONE, SVC_WEAPONANIM, .player = id);
		write_byte(2);
		write_byte(0);
		message_end();
	}
	rg_set_animation(id, PLAYER_ATTACK1);
	client_print_color(0, print_team_default, "%s ^3%n ^1threw the ^4%s ^1flag!", g_szPrefix, id, TEAM_NAME[team]);
}

// Hits a wall or the floor: bounces lower every time and gets slower, like a nade.
public touchFlagNade(const ent, const other) {
	if (other >= 1 && other <= MaxClients) {
		return;                                         // players are looked for in the think
	}
	new Float:v[3];
	get_entvar(ent, var_velocity, v);
	if (vector_length(v) > 60.0) {
		emit_sound(ent, CHAN_VOICE, "weapons/he_bounce-1.wav", 0.35, ATTN_NORM, 0, PITCH_NORM);
	}
	v[0] *= 0.75;
	v[1] *= 0.75;
	set_entvar(ent, var_velocity, v);
}

public thinkFlagNade(const ent) {
	new team = get_entvar(ent, var_iuser1);
	if ((team != T && team != CT) || g_iFlagNade[team] != ent) {
		return;
	}
	new Float:now = get_gametime();
	set_entvar(ent, var_nextthink, now + 0.02);
	new Float:v[3], Float:vel[3];

	if (g_iState != ST_LIVE) {                          // a pause: it hangs in the air
		if (!g_bHold[team]) {
			g_bHold[team] = true;
			get_entvar(ent, var_velocity, vel);
			g_vHold[team] = vel;
			set_entvar(ent, var_movetype, MOVETYPE_NONE);
			set_entvar(ent, var_velocity, NULL_VECTOR);
		}
		g_fThrown[team] += 0.02;
		return;
	}
	if (g_bHold[team]) {
		g_bHold[team] = false;
		vel = g_vHold[team];
		set_entvar(ent, var_movetype, MOVETYPE_BOUNCE);
		set_entvar(ent, var_velocity, vel);
	}

	get_entvar(ent, var_origin, v);
	get_entvar(ent, var_velocity, vel);
	new c = engfunc(EngFunc_PointContents, v);
	if (c == CONTENTS_SKY || c == CONTENTS_SOLID) {
		flag_lost(team);
		return;
	}

	// never further than this from where it was thrown
	new Float:x = v[0] - g_vThrow[team][0], Float:y = v[1] - g_vThrow[team][1], Float:fFar = get_pcvar_float(g_pThrowFar);
	if (x * x + y * y >= (fFar - 6.0) * (fFar - 6.0) && x * vel[0] + y * vel[1] > 0.0) {
		vel[0] = vel[1] = 0.0;
		set_entvar(ent, var_velocity, vel);
	}

	new Float:p[3];
	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i) || !is_playing(i) || g_fJail[i] > 0.0) {
			continue;
		}
		get_entvar(i, var_origin, p);
		if (floatabs(p[0] - v[0]) < 28.0 && floatabs(p[1] - v[1]) < 28.0 && floatabs(p[2] - v[2]) < 48.0 && loose_touch(team, i)) {
			return;
		}
	}

	if (g_iTickNo % 2 == 0) {
		flag_light(team, v);
	}
	if (((get_entvar(ent, var_flags) & FL_ONGROUND) && vector_length(vel) < 25.0) || now > g_fThrown[team] + 5.0) {
		flag_land(team, v);
	}
}

// It stopped: the flag stands up here.
flag_land(team, const Float:v[3]) {
	new ent = g_iFlagEnt[team];
	nade_gone(team);
	g_bLanded[team] = true;
	new Float:vAng[3], Float:o[3];
	o = v;
	vAng[1] = angle_to_mid(team) + 90.0;
	set_entvar(ent, var_effects, get_entvar(ent, var_effects) & ~EF_NODRAW);
	set_entvar(ent, var_angles, vAng);
	set_entvar(ent, var_solid, SOLID_TRIGGER);
	flag_anim(ent, 0);
	flag_shine(ent, team, true);
	engfunc(EngFunc_SetSize, ent, Float:{ -24.0, -24.0, 0.0 }, Float:{ 24.0, 24.0, 72.0 });
	engfunc(EngFunc_SetOrigin, ent, o);
}

flag_shine(ent, team, bool:bOn) {
	new Float:c[3];
	c[0] = team == T ? 255.0 : 30.0;
	c[1] = team == T ? 30.0 : 100.0;
	c[2] = team == T ? 30.0 : 255.0;
	set_entvar(ent, var_renderfx, bOn ? kRenderFxGlowShell : kRenderFxNone);
	set_entvar(ent, var_rendercolor, c);
	set_entvar(ent, var_renderamt, bOn ? 20.0 : 0.0);
}

nade_gone(team) {
	new ent = g_iFlagNade[team];
	g_iFlagNade[team] = 0;
	if (ent && !is_nullent(ent)) {
		SetThink(ent, "");
		he_kill(ent);
	}
}

loose_end(team) {
	nade_gone(team);
	if (g_bLanded[team] && !is_nullent(g_iFlagEnt[team])) {
		flag_shine(g_iFlagEnt[team], team, false);
	}
	g_bLoose[team] = g_bLanded[team] = g_bHold[team] = false;
}

flag_lost(team) {
	flag_home(team);
	client_print_color(0, print_team_default, "%s The ^4%s ^1flag is back on its stand.", g_szPrefix, TEAM_NAME[team]);
}

// Someone is at a thrown flag. The owners send it home, the others carry on.
bool:loose_touch(team, id) {
	if (g_iTeam[id] == team) {
		flag_home(team);
		play_all("buttons/blip2");
		client_print_color(0, print_team_default, "%s ^3%n ^1saved the ^4%s ^1flag. It is back on its stand.", g_szPrefix, id, TEAM_NAME[team]);
		return true;
	}
	if (g_iCarry[id] || (id == g_iThrower[team] && get_gametime() < g_fThrown[team] + 0.6)) {
		return false;
	}
	flag_take(team, id);
	return true;
}

tick_loose(Float:dt) {
	new Float:v[3];
	for (new t = T; t <= CT; t++) {
		if (!g_bLoose[t] || !g_bLanded[t]) {
			continue;
		}
		get_entvar(g_iFlagEnt[t], var_origin, v);
		v[2] += 20.0;
		flag_light(t, v);
		g_fLoose[t] -= dt;
		if (g_fLoose[t] <= 0.0) {
			flag_lost(t);
		}
	}
}

flag_light(team, const Float:v[3]) {
	engfunc(EngFunc_MessageBegin, MSG_PVS, SVC_TEMPENTITY, v, 0);
	write_byte(TE_DLIGHT);
	engfunc(EngFunc_WriteCoord, v[0]);
	engfunc(EngFunc_WriteCoord, v[1]);
	engfunc(EngFunc_WriteCoord, v[2]);
	write_byte(14);
	write_byte(team == T ? 255 : 20);
	write_byte(team == T ? 20 : 80);
	write_byte(team == T ? 20 : 255);
	write_byte(2);
	write_byte(0);
	message_end();
}

flag_score(id) {
	new team = g_iTeam[id];
	flag_home(g_iCarry[id]);

	new iPer = get_pcvar_num(g_pPerFlag);
	g_iScore[team] += iPer;
	g_eStat[id][S_SCORE] += iPer;
	rg_update_teamscores(g_iScore[CT], g_iScore[T], false);

	play_all("buttons/bell1");
	client_print_color(0, print_team_default, "%s ^3%n ^1scored ^4+%d ^1for ^4%s^1!   T ^4%d ^1: ^4%d ^1CT", g_szPrefix, id, iPer, TEAM_NAME[team], g_iScore[T], g_iScore[CT]);
	big_text(255, 220, 60, 4.0, "%n SCORED +%d FOR %s^nT %d : %d CT", id, iPer, TEAM_NAME[team], g_iScore[T], g_iScore[CT]);

	if (g_iScore[team] >= get_pcvar_num(g_pPoints) || g_bSudden) {
		game_finish(team);
		return;
	}
	round_reset();
}

// A new round after every flag: everyone back to his spawn, flags and grenades back, countdown.
round_reset() {
	flag_home(T);
	flag_home(CT);
	nades_show_all(true);
	he_clear();
	g_iRound++;
	g_fFreeze = get_pcvar_float(g_pFreeze);
	g_fAfkCheck = 5.0;
	g_iState = ST_FREEZE;

	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i) || !is_playing(i)) {
			continue;
		}
		if (g_fJail[i] > 0.0) {
			send_attrib(i, 0);
		}
		g_fJail[i] = g_fSwapJail[i] = 0.0;
		g_fIdle[i] = 0.0;
		to_spawn(i);
		set_ready(i);
	}
	client_print_color(0, print_team_default, "%s ^4Round %d^1.", g_szPrefix, g_iRound);
}

// ---------------------------------------------------------------------------
// Jail
// ---------------------------------------------------------------------------

jail_player(id, by, why) {
	new bool:bFlag = g_iCarry[id] != 0;
	new iFlagTeam = g_iCarry[id];
	new iSecs = get_pcvar_num((bFlag || why == WHY_STOMP) ? g_pJailFlag : g_pJail);

	if (bFlag) {
		flag_home(iFlagTeam);
	}

	g_fJail[id] = float(iSecs);
	g_iJailSpot[id] = random(g_iJails[g_iTeam[id]]);
	move_player(id, g_vJail[g_iTeam[id]][g_iJailSpot[id]]);
	set_entvar(id, var_health, 100.0);
	if (user_has_weapon(id, CSW_FLASHBANG) || user_has_weapon(id, CSW_SMOKEGRENADE) || user_has_weapon(id, CSW_HEGRENADE)) {
		rg_remove_all_items(id);                    // no throwing grenades out of jail
		rg_give_item(id, "weapon_knife");
	}
	send_attrib(id, 1);

	if (by) {
		g_eStat[by][why == WHY_STOMP ? S_HEAD : S_STAB]++;
		send_deathmsg(by, id);
		set_entvar(by, var_frags, Float:get_entvar(by, var_frags) + 1.0);
	}

	switch (why) {
		case WHY_STAB:
			client_print_color(0, print_team_default, "%s ^3%n ^1was stabbed by ^4%n ^1and is in jail for ^4%d ^1seconds.", g_szPrefix, id, by, iSecs);
		case WHY_STAB_FLAG:
			client_print_color(0, print_team_default, "%s Flag carrier ^3%n ^1was stabbed by ^4%n^1: jail for ^4%d ^1seconds.", g_szPrefix, id, by, iSecs);
		case WHY_STOMP:
			client_print_color(0, print_team_default, "%s Flag carrier ^4%n ^1jumped on ^3%n^1: jail for ^4%d ^1seconds.", g_szPrefix, by, id, iSecs);
		case WHY_FALL:
			client_print_color(0, print_team_default, "%s ^3%n ^1fell and is in jail for ^4%d ^1seconds.", g_szPrefix, id, iSecs);
	}

	if (bFlag) {
		client_print_color(0, print_team_default, "%s The ^4%s ^1flag is back on its stand.", g_szPrefix, TEAM_NAME[iFlagTeam]);
		big_text(255, 255, 255, 3.0, "%n LOST THE FLAG^nJAIL %d SECONDS", id, iSecs);
	} else {
		big_text(255, 160, 60, 2.0, "%n JAILED FOR %d SECONDS", id, iSecs);
	}
	client_cmd(id, "spk buttons/button10");
	if (by) {
		client_cmd(by, "spk buttons/blip1");
	}
}

jail_release(id) {
	g_fJail[id] = 0.0;
	to_spawn(id);
	send_attrib(id, 0);
	client_print_color(0, print_team_default, "%s ^3%n ^1is out of jail.", g_szPrefix, id);
	client_cmd(id, "spk buttons/blip2");
}

// ---------------------------------------------------------------------------
// Rules: who may stab whom, who is solid
// ---------------------------------------------------------------------------

// The team that owns the ground the player is on.
side_of(id) {
	new Float:v[3];
	get_entvar(id, var_origin, v);
	return (v[g_iAxis] - g_vMid[g_iAxis]) * g_fSideT >= 0.0 ? T : CT;
}

bool:is_intruder(id) {
	return side_of(id) != g_iTeam[id];
}

bool:is_playing(id) {
	return g_bAlive[id] && (g_iTeam[id] == T || g_iTeam[id] == CT);
}

bool:can_stab(attacker, victim) {
	if (g_iState != ST_LIVE || !is_playing(attacker) || !is_playing(victim)) return false;
	if (g_iTeam[attacker] == g_iTeam[victim]) return false;
	if (g_fJail[attacker] > 0.0 || g_fJail[victim] > 0.0) return false;
	if (g_iCarry[attacker]) return false;           // a flag carrier never stabs
	if (g_iCarry[victim]) return true;              // a flag carrier can be stabbed anywhere
	return !is_intruder(attacker) && is_intruder(victim);
}

// true: these two walk through each other.
bool:passes(a, b) {
	// Everyone is solid all the time, team mates too, so they can block and boost.
	// Only a player in jail is not.
	if (g_fJail[a] > 0.0 || g_fJail[b] > 0.0) return true;
	// Two players who are already inside each other (one was just put on a crowded spawn)
	// pass until they are apart, so nobody gets stuck.
	return overlap(a, b);
}

bool:overlap(a, b) {
	new Float:amin[3], Float:amax[3], Float:bmin[3], Float:bmax[3];
	get_entvar(a, var_absmin, amin);
	get_entvar(a, var_absmax, amax);
	get_entvar(b, var_absmin, bmin);
	get_entvar(b, var_absmax, bmax);
	// absmin/absmax are one unit bigger than the player on every side.
	for (new i = 0; i < 3; i++) {
		if (amax[i] - 3.0 <= bmin[i] || bmax[i] - 3.0 <= amin[i]) {
			return false;
		}
	}
	return true;
}

// While the engine moves one player, everyone he may walk through is not solid.
// They are solid again before weapons fire, so stabs still hit.
public fwPreThinkPost(id) {
	if (g_iState == ST_OFF && g_iWalls && is_playing(id)) {
		walls_let_out(id);
		return FMRES_IGNORED;
	}
	if (g_iState == ST_OFF || !is_playing(id)) {
		return FMRES_IGNORED;
	}

	if (g_iState == ST_FREEZE || g_iState == ST_PAUSED) {
		set_entvar(id, var_velocity, NULL_VECTOR);
		set_entvar(id, var_flags, get_entvar(id, var_flags) | FL_FROZEN);
	}

	for (new i = 1; i <= MaxClients; i++) {
		if (i != id && is_playing(i) && get_entvar(i, var_solid) == SOLID_SLIDEBOX && passes(id, i)) {
			set_entvar(i, var_solid, SOLID_NOT);
			g_bHidden[i] = true;
		}
	}
	walls_let_out(id);
	return FMRES_IGNORED;
}

public fwPostThink(id) {
	restore_solid();

	// Landed after a push: this landing still does no damage, the next one does.
	if (g_fNoFall[id] > 0.0 && (get_entvar(id, var_flags) & FL_ONGROUND) && get_gametime() > g_fPushAt[id] + 0.2) {
		g_fNoFall[id] = floatmin(g_fNoFall[id], get_gametime() + 0.05);
	}

	if (g_iState != ST_LIVE || !is_playing(id) || !g_iCarry[id]) {
		return FMRES_IGNORED;
	}

	// The flag carrier landed on an enemy's head.
	if (get_entvar(id, var_flags) & FL_ONGROUND) {
		new on = get_entvar(id, var_groundentity);
		if (on >= 1 && on <= MaxClients && is_playing(on) && g_iTeam[on] != g_iTeam[id] && g_fJail[on] <= 0.0) {
			jail_player(on, id, WHY_STOMP);
		}
	}

	// He is at his own flag stand.
	new team = g_iTeam[id];
	new Float:v[3];
	get_entvar(id, var_origin, v);
	if (floatabs(v[0] - g_vFlag[team][0]) < TOUCH_XY
		&& floatabs(v[1] - g_vFlag[team][1]) < TOUCH_XY
		&& floatabs(v[2] - g_vFlag[team][2]) < TOUCH_Z) {
		// Only with his own flag on the stand. Both flags out: one team has to take its flag back first.
		if (!flag_away(team)) {
			flag_score(id);
		} else if (get_gametime() > g_fNoScore[id] + 2.0) {
			g_fNoScore[id] = get_gametime();
			if (g_bLoose[team]) client_print(id, print_center, "Your own flag is not home! Touch it, then you can score.");
			else client_print(id, print_center, "Your flag is taken! Stab %n to get it back, then you can score.", g_iFlagBy[team]);
		}
	}
	return FMRES_IGNORED;
}

public fwStartFrame() {
	restore_solid();
	return FMRES_IGNORED;
}

restore_solid() {
	for (new i = 1; i <= MaxClients; i++) {
		if (g_bHidden[i]) {
			g_bHidden[i] = false;
			if (is_user_alive(i)) {
				set_entvar(i, var_solid, SOLID_SLIDEBOX);
			}
		}
	}
	if (g_iWalls) {
		for (new w = 0; w < MAX_WALLS; w++) {
			for (new c = 0; c < WALL_COLS; c++) {
				if (g_bWallHidden[w][c]) {
					g_bWallHidden[w][c] = false;
					if (g_iWallCol[w][c]) set_entvar(g_iWallCol[w][c], var_solid, SOLID_BBOX);
				}
			}
		}
	}
}

// The same rules on the player's screen, otherwise walking through looks jerky.
public fwAddToFullPackPost(es, e, ent, host, hostflags, player, pSet) {
	if (!player && g_iWalls && ent > MaxClients && g_iState != ST_OFF && get_orig_retval() && is_playing(host)
		&& get_entvar(ent, var_iuser3) == WALL_MARK && overlap(host, ent)) {
		set_es(es, ES_Solid, SOLID_NOT);
		return FMRES_IGNORED;
	}
	if (!player || g_iState == ST_OFF || ent == host || ent < 1 || ent > MaxClients) {
		return FMRES_IGNORED;
	}
	if (!get_orig_retval() || !is_playing(host) || !is_playing(ent) || !passes(host, ent)) {
		return FMRES_IGNORED;
	}

	set_es(es, ES_Solid, SOLID_NOT);

	new Float:a[3], Float:b[3];
	get_entvar(host, var_origin, a);
	get_entvar(ent, var_origin, b);
	new Float:d = get_distance_f(a, b);
	if (d < NEAR_DIST) {
		set_es(es, ES_RenderMode, kRenderTransAlpha);
		set_es(es, ES_RenderAmt, 70 + floatround(d / NEAR_DIST * 150.0));
	}
	return FMRES_IGNORED;
}

public rgTakeDamage(const victim, inflictor, attacker, Float:dmg, bits) {
	if (g_iState == ST_OFF && 1 <= victim <= MaxClients && (bits & DMG_FALL) && get_gametime() < g_fNoFall[victim]) {
		SetHookChainReturn(ATYPE_INTEGER, 0);
		return HC_SUPERCEDE;                        // thrown by an HE in the warm-up
	}
	if (g_iState == ST_OFF || victim < 1 || victim > MaxClients) {
		return HC_CONTINUE;
	}

	if (g_iState == ST_LIVE && is_playing(victim) && g_fJail[victim] <= 0.0) {
		if (attacker >= 1 && attacker <= MaxClients && attacker != victim) {
			if (inflictor != attacker) {
				// hit by a thrown grenade: not a stab, does nothing
			} else if (can_stab(attacker, victim)) {
				jail_player(victim, attacker, g_iCarry[victim] ? WHY_STAB_FLAG : WHY_STAB);
			} else {
				explain_no_stab(attacker, victim);
			}
		} else if ((bits & DMG_FALL) && get_gametime() < g_fNoFall[victim]) {
			// thrown by an HE: the landing does nothing
		} else if (!(bits & DMG_FALL) || get_pcvar_num(g_pFall)) {
			if (Float:get_entvar(victim, var_health) - dmg >= 1.0) {
				return HC_CONTINUE;             // normal fall damage
			}
			jail_player(victim, 0, WHY_FALL);
		}
	}

	SetHookChainReturn(ATYPE_INTEGER, 0);
	return HC_SUPERCEDE;
}

explain_no_stab(attacker, victim) {
	if (g_iTeam[attacker] == g_iTeam[victim] || get_gametime() < g_fHint[attacker]) {
		return;
	}
	g_fHint[attacker] = get_gametime() + 1.0;
	if (g_iCarry[attacker]) {
		client_print(attacker, print_center, "You have the flag: you can't stab. Run!");
	} else if (is_intruder(attacker)) {
		client_print(attacker, print_center, "You can't stab on the enemy side");
	} else {
		client_print(attacker, print_center, "He is still on his own side");
	}
}

// Only the heavy stab exists: left click does the same as right click, always.
// In every mode but training the match system already does this itself.
public hamKnifePrimary(ent) {
	if (hns_get_mode() != MODE_TRAINING) {
		return HAM_IGNORED;
	}
	ExecuteHamB(Ham_Weapon_SecondaryAttack, ent);
	return HAM_SUPERCEDE;
}

public fwClientKill(id) {
	return g_iState == ST_OFF ? FMRES_IGNORED : FMRES_SUPERCEDE;
}

// Nobody should die in Capture. If another plugin or an admin slays someone, tidy up.
public rgKilledPost(const id) {
	g_bAlive[id] = false;
	if (g_iState != ST_OFF) {
		if (g_iCarry[id]) {
			flag_home(g_iCarry[id]);
		}
		g_fSwapJail[id] = g_fJail[id];
		g_fJail[id] = 0.0;
	}
}

// ---------------------------------------------------------------------------
// Players
// ---------------------------------------------------------------------------

public client_putinserver(id) {
	reset_player(id);
	arrayset(g_eStat[id], 0, STATS);
	if (g_bCapMap) {
		set_task(10.0, "taskHeHelp", id + TASK_HEHELP);     // when he has picked a team and reads the chat
	}
	if (g_tStats && g_iState != ST_OFF) {           // back in the same game: his numbers go on
		new szAuth[35];
		get_user_authid(id, szAuth, charsmax(szAuth));
		if (TrieGetArray(g_tStats, szAuth, g_eStat[id], STATS)) {
			TrieDeleteKey(g_tStats, szAuth);
		}
	}
}

public client_disconnected(id) {
	remove_task(id + TASK_HEHELP);
	if (g_iCarry[id]) {
		new team = g_iCarry[id];
		flag_home(team);
		client_print_color(0, print_team_default, "%s The flag carrier left. The ^4%s ^1flag is back on its stand.", g_szPrefix, TEAM_NAME[team]);
	}
	remove_task(id + TASK_EQUIP);
	if (g_tStats && g_iState != ST_OFF) {
		stats_keep(id);
		if (g_eStat[id][S_PLAYED]) {
			new szAuth[35];
			get_user_authid(id, szAuth, charsmax(szAuth));
			TrieSetArray(g_tStats, szAuth, g_eStat[id], STATS);
		}
	}
	if (g_iState != ST_OFF && g_bMember[id]) {
		member_left(id);
	}
	for (new t = T; t <= CT; t++) {
		if (g_iCap[t] == id) {
			g_iCap[t] = 0;
			g_bReady[t] = false;
		}
	}
	reset_player(id);
}

reset_player(id) {
	g_bAlive[id] = false;
	g_iTeam[id] = 0;
	g_iCarry[id] = 0;
	g_fJail[id] = 0.0;
	g_fHint[id] = 0.0;
	g_bMember[id] = false;
	g_bAfk[id] = false;
	g_fIdle[id] = 0.0;
	g_fOutsider[id] = 0.0;
	g_fSwapJail[id] = 0.0;
	g_bHidden[id] = false;
	g_iHeMode[id] = HE_PUSH;
	g_fHeWait[id] = 0.0;
	g_fNoFall[id] = 0.0;
	g_fNoScore[id] = 0.0;
	g_bPassCmd[id] = false;
	g_bPlaced[id] = false;
}

public rgSpawnPost(const id) {
	if (!is_user_connected(id) || !is_user_alive(id)) {
		return;
	}
	if (g_iState == ST_OFF) {
		if (in_sky()) {
			to_sky(id);
			set_task(0.1, "taskSkyHealth", id + TASK_EQUIP);    // after the match system's own set-up
		}
		return;
	}
	g_bAlive[id] = true;
	g_iTeam[id] = get_member(id, m_iTeam);
	if (g_iTeam[id] == T || g_iTeam[id] == CT) {
		to_spawn(id);
	}
	// The match system's training mode gives godmode and flashbangs after a spawn; undo that.
	remove_task(id + TASK_EQUIP);
	set_task(0.05, "taskEquip", id + TASK_EQUIP);
	set_task(0.4, "taskEquip", id + TASK_EQUIP);
}

public taskSkyHealth(id) {
	id -= TASK_EQUIP;
	if (is_user_alive(id) && in_sky()) {
		set_entvar(id, var_health, get_pcvar_float(g_pKnifeHp));
	}
}

public taskEquip(id) {
	id -= TASK_EQUIP;
	if (g_iState != ST_OFF && is_user_alive(id)) {
		set_ready(id);
	}
}

set_ready(id) {
	rg_remove_all_items(id);
	rg_give_item(id, "weapon_knife");
	rg_set_user_footsteps(id, false);
	set_entvar(id, var_takedamage, DAMAGE_AIM);
	set_entvar(id, var_movetype, MOVETYPE_WALK);
	set_entvar(id, var_gravity, 1.0);
	set_entvar(id, var_health, 100.0);
}

move_player(id, const Float:v[3]) {
	set_entvar(id, var_velocity, NULL_VECTOR);
	set_entvar(id, var_basevelocity, NULL_VECTOR);
	set_member(id, m_flFallVelocity, 0.0);
	set_entvar(id, var_flFallVelocity, 0.0);
	engfunc(EngFunc_SetOrigin, id, v);
}

to_spawn(id) {
	new team = g_iTeam[id];
	place_player(id, g_vSpawn[team], g_vSpawnAng[team], g_iSpawns[team]);
	set_entvar(id, var_health, 100.0);
}

// The first free place, from the middle of the row outwards (that is how the map lists them).
place_player(id, const Float:vPos[][3], const Float:vAng[][3], iNum) {
	new iBest = random(iNum);
	for (new s = 0; s < iNum; s++) {
		if (spawn_free(id, vPos[s])) {
			iBest = s;
			break;
		}
	}
	move_player(id, vPos[iBest]);
	set_entvar(id, var_angles, vAng[iBest]);
	set_entvar(id, var_v_angle, vAng[iBest]);
	set_entvar(id, var_fixangle, 1);
}

bool:spawn_free(id, const Float:v[3]) {
	new Float:o[3];
	for (new i = 1; i <= MaxClients; i++) {
		if (i != id && is_user_alive(i)) {
			get_entvar(i, var_origin, o);
			if (floatabs(o[0] - v[0]) < 34.0 && floatabs(o[1] - v[1]) < 34.0 && floatabs(o[2] - v[2]) < 74.0) {
				return false;
			}
		}
	}
	return true;
}

// ---------------------------------------------------------------------------
// Before the game: captains, knife rounds in the sky, /ready
//
// The match system runs the captains, the picks, the knife rounds, their pause, AFK
// check and /replace. This plugin only puts everyone in the arena above the map and
// takes over after the team knife round, when both captains type /ready.
// ---------------------------------------------------------------------------

bool:in_sky() {
	if (g_iState != ST_OFF || !g_iSky[T] || !g_iSky[CT]) {
		return false;
	}
	if (g_bFresh) {
		return false;                               // picked map: warm up on the map itself
	}
	if (g_bReadyPhase || g_bPick || hns_get_mode() == MODE_KNIFE) {
		return true;
	}
	new MATCH_STATUS:st = hns_get_status();
	return st == MATCH_CAPTAINPICK || st == MATCH_CAPTAINKNIFE || st == MATCH_TEAMPICK || st == MATCH_TEAMKNIFE || st == MATCH_MAPPICK;
}

to_sky(id) {
	new team = get_member(id, m_iTeam);
	if (team != T && team != CT) {
		return;
	}
	g_iTeam[id] = team;
	place_player(id, g_vSky[team], g_vSkyAng[team], g_iSky[team]);
	set_entvar(id, var_health, get_pcvar_float(g_pKnifeHp));
}

captains_start(id) {
	if (g_iState != ST_OFF || g_bReadyPhase || g_bPick || hns_get_mode() != MODE_TRAINING || hns_get_status() != MATCH_NONE) {
		client_print_color(id, print_team_default, "%s Stop what is running first (^4/stop^1).", g_szPrefix);
		return;
	}
	if (callfunc_begin("captain_start", "HnsMatchSystem.amxx") == 1) {
		callfunc_push_int(id);
		callfunc_end();
	}
}

pre_tick() {
	new MATCH_STATUS:st = hns_get_status();

	if (hns_get_mode() == MODE_KNIFE) {
		set_cvar_num("hns_voterules", 0);           // no MR / Timer vote, this map plays Capture
		if (st == MATCH_CAPTAINKNIFE) {             // only the two captains are in a team now
			for (new i = 1; i <= MaxClients; i++) {
				if (is_user_connected(i)) {
					new t = get_member(i, m_iTeam);
					if (t == T || t == CT) g_iCap[t] = i;
				}
			}
		}
	}
	if (st == MATCH_MAPPICK) {
		pick_begin();                               // the team knife round is over
	}
	if (g_bPick) {
		pick_tick();
	}
	if (g_bReadyPhase) {
		ready_tick();
	}
	if (in_sky()) {
		sky_fall_check();
	}
}

// Jumping off the arena: dead in a knife round, otherwise back up.
sky_fall_check() {
	new Float:v[3], bool:bLive = hns_get_mode() == MODE_KNIFE && hns_get_state() == STATE_ENABLED;
	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_alive(i)) {
			continue;
		}
		get_entvar(i, var_origin, v);
		if (v[2] > g_vSky[T][0][2] - 200.0) {
			continue;
		}
		if (bLive) {
			client_print_color(0, print_team_default, "%s ^3%n ^1fell off the arena.", g_szPrefix, i);
			set_entvar(i, var_takedamage, DAMAGE_AIM);
			ExecuteHamB(Ham_Killed, i, i, 0);
		} else {
			to_sky(i);
		}
	}
}

public rgRoundEnd(WinStatus:status, ScenarioEventEndRound:event, Float:fDelay) {
	new MATCH_STATUS:st = hns_get_status();
	if (event != ROUND_GAME_COMMENCE && (st == MATCH_TEAMKNIFE || st == MATCH_MAPPICK)) {
		g_iWon = status == WINSTATUS_CTS ? CT : T;
	}
}

// ---------------------------------------------------------------------------
// The winners of the team knife round pick the map
// ---------------------------------------------------------------------------

maps_read() {
	new szFile[128], szLine[128], szMap[32], bool:bIn;
	g_iMaps = 0;
	get_configsdir(szFile, charsmax(szFile));
	add(szFile, charsmax(szFile), "/mixsystem/hns-maps.ini");
	new f = fopen(szFile, "rt");
	if (!f) {
		return;
	}
	while (!feof(f) && g_iMaps < MAX_PICK) {
		fgets(f, szLine, charsmax(szLine));
		trim(szLine);
		if (szLine[0] == '[') {
			bIn = bool:equali(szLine, "[Capture]");
		} else if (bIn && szLine[0] && szLine[0] != ';') {
			parse(szLine, szMap, charsmax(szMap));
			if (is_map_valid(szMap)) {
				copy(g_szMaps[g_iMaps++], charsmax(g_szMaps[]), szMap);
			}
		}
	}
	fclose(f);
}

pick_begin() {
	hns_set_status(MATCH_NONE);
	maps_read();
	check_captains();
	if (g_iMaps < 2) {                              // nothing to choose
		ready_begin();
		return;
	}
	g_bPick = true;
	g_szPick[0] = 0;
	g_fPickEnd = get_gametime() + PICK_TIME;
	g_iPickMenu = 0;
	client_print_color(0, print_team_default, "%s ^4%s ^1won the knife round. Captain ^4%n ^1picks the map.", g_szPrefix, TEAM_NAME[g_iWon], g_iCap[g_iWon]);
	play_all("buttons/bell1");
}

pick_stop() {
	g_bPick = false;
	for (new i = 1; i <= MaxClients; i++) {
		if (is_user_connected(i) && i == g_iPickMenu) {
			show_menu(i, 0, "^n", 1);
		}
	}
	g_iPickMenu = 0;
	ClearSyncHud(0, g_hudTop);
}

pick_tick() {
	if (hns_get_mode() != MODE_TRAINING) {          // someone started another mode
		pick_stop();
		return;
	}
	new Float:now = get_gametime();
	if (g_szPick[0]) {
		if (now >= g_fPickGo) {
			g_fPickGo = now + 10.0;
			next_save();
			engine_changelevel(g_szPick);
		}
		return;
	}
	check_captains();
	new id = g_iCap[g_iWon];
	if (now >= g_fPickEnd) {
		pick_done(0, random(g_iMaps));
		return;
	}
	if (id && g_iTickNo % 10 == 0) {
		new a, b, c;
		if (id != g_iPickMenu || !player_menu_info(id, a, b, c)) {
			pick_menu(id);
		}
	}
	if (g_iTickNo % 5 == 0) {
		new szName[32] = "nobody";
		if (id) get_user_name(id, szName, charsmax(szName));
		set_hudmessage(230, 230, 230, -1.0, 0.10, 0, 0.0, 1.2, 0.0, 0.1, -1);
		ShowSyncHudMsg(0, g_hudTop, "%s won the knife round^n%s picks the map: %d", TEAM_NAME[g_iWon], szName, floatround(g_fPickEnd - now, floatround_ceil));
	}
}

pick_menu(id) {
	new hMenu = menu_create("\yYour team won. Pick the map:", "handlePick"), szMap[32], szText[64];
	get_mapname(szMap, charsmax(szMap));
	for (new i = 0; i < g_iMaps; i++) {
		formatex(szText, charsmax(szText), "%s%s", g_szMaps[i], equali(szMap, g_szMaps[i]) ? " \d(this map)" : "");
		menu_additem(hMenu, szText);
	}
	menu_setprop(hMenu, MPROP_PERPAGE, 0);
	menu_setprop(hMenu, MPROP_EXIT, MEXIT_NEVER);
	menu_display(id, hMenu, 0);
	g_iPickMenu = id;
}

public handlePick(id, hMenu, item) {
	menu_destroy(hMenu);
	if (g_bPick && !g_szPick[0] && id == g_iCap[g_iWon] && item >= 0 && item < g_iMaps) {
		pick_done(id, item);
	}
	return PLUGIN_HANDLED;
}

pick_done(id, n) {
	new szMap[32];
	get_mapname(szMap, charsmax(szMap));
	if (id) client_print_color(0, print_team_default, "%s ^4%n ^1picked ^4%s^1.", g_szPrefix, id, g_szMaps[n]);
	else client_print_color(0, print_team_default, "%s No map picked in time, so it is ^4%s^1.", g_szPrefix, g_szMaps[n]);
	if (equali(szMap, g_szMaps[n])) {
		pick_stop();
		ready_begin();
		return;
	}
	copy(g_szPick, charsmax(g_szPick), g_szMaps[n]);
	g_fPickGo = get_gametime() + 5.0;
	big_text(120, 255, 120, 4.5, "NEXT MAP^n%s", g_szPick);
	client_print_color(0, print_team_default, "%s The teams stay the same. On the new map both captains type ^4/ready^1.", g_szPrefix);
	play_all("buttons/bell1");
}

// a player's name in the list: SteamID, bots by name
who(id, szOut[], iLen) {
	get_user_authid(id, szOut, iLen);
	if (equal(szOut, "BOT")) {
		get_user_name(id, szOut, iLen);
	}
}

next_path(szFile[], iLen) {
	get_datadir(szFile, iLen);
	add(szFile, iLen, "/");
	add(szFile, iLen, FILE_NEXT);
}

next_save() {
	new szFile[128], szWho[35];
	next_path(szFile, charsmax(szFile));
	new f = fopen(szFile, "wt");
	if (!f) {
		return;
	}
	fprintf(f, "%s %d^n", g_szPick, get_systime());
	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i)) {
			continue;
		}
		new t = get_member(i, m_iTeam);
		if (t == T || t == CT) {
			who(i, szWho, charsmax(szWho));
			fprintf(f, "%d %d ^"%s^"^n", t, g_iCap[t] == i, szWho);
		}
	}
	fclose(f);
}

// The map was picked after a knife round: take the teams over and wait for /ready.
next_load() {
	if (!g_bCapMap) {
		return;
	}
	new szFile[128], szLine[128], szMap[32], szA[32], szB[16], szWho[35];
	next_path(szFile, charsmax(szFile));
	new f = fopen(szFile, "rt");
	if (!f) {
		return;
	}
	get_mapname(szMap, charsmax(szMap));
	fgets(f, szLine, charsmax(szLine));
	parse(szLine, szA, charsmax(szA), szB, charsmax(szB));
	if (equali(szMap, szA) && abs(get_systime() - str_to_num(szB)) < 120) {
		g_tNext = TrieCreate();
		while (!feof(f)) {
			fgets(f, szLine, charsmax(szLine));
			trim(szLine);
			if (!szLine[0]) {
				continue;
			}
			parse(szLine, szA, charsmax(szA), szB, charsmax(szB), szWho, charsmax(szWho));
			new t = str_to_num(szA);
			if (t != T && t != CT) {
				continue;
			}
			TrieSetCell(g_tNext, szWho, t);
			g_iNext[t]++;
			if (szB[0] == '1') {
				copy(g_szNextCap[t], charsmax(g_szNextCap[]), szWho);
			}
		}
		if (g_iNext[T] || g_iNext[CT]) {
			g_bFresh = g_bReadyPhase = true;
			g_fFreshAt = get_gametime();
		}
	}
	fclose(f);
	delete_file(szFile);
}

fresh_stop() {
	if (g_bFresh) {
		g_bFresh = false;
		TrieDestroy(g_tNext);
	}
}

// Everyone back into his team as soon as he is in. Who was not in a team watches.
fresh_tick() {
	new szWho[35], bool:bEarly = get_gametime() - g_fFreshAt < WAIT_TIME;
	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i) || g_bPlaced[i]) {
			continue;
		}
		new t = get_member(i, m_iTeam), to;
		if (!t || (t != T && t != CT && t != _:TEAM_SPECTATOR)) {
			continue;                                   // the match system puts him in a team first
		}
		g_bPlaced[i] = true;
		who(i, szWho, charsmax(szWho));
		if (TrieGetCell(g_tNext, szWho, to)) {
			if (to != t) {
				rg_set_user_team(i, TeamName:to);
				rg_round_respawn(i);
			} else if (!is_user_alive(i)) {
				rg_round_respawn(i);
			}
			if (equal(szWho, g_szNextCap[to]) && g_iCap[to] != i) {
				g_iCap[to] = i;                         // the captain is back
				g_bReady[to] = false;
				client_print_color(0, print_team_default, "%s ^4%n ^1is the ^4%s ^1captain.", g_szPrefix, i, TEAM_NAME[to]);
			}
			client_print_color(i, print_team_default, "%s You play for ^4%s^1. The game starts when both captains type ^4/ready^1.", g_szPrefix, TEAM_NAME[to]);
		} else if (t != _:TEAM_SPECTATOR && bEarly) {
			if (is_user_alive(i)) {
				user_silentkill(i);
			}
			rg_set_user_team(i, TEAM_SPECTATOR);
			client_print_color(i, print_team_default, "%s The teams come from the knife round. If a place stays free you can join in a minute.", g_szPrefix);
		}
	}
}

team_count(t) {
	new n;
	for (new i = 1; i <= MaxClients; i++) {
		if (is_user_connected(i) && get_member(i, m_iTeam) == t) {
			n++;
		}
	}
	return n;
}

ready_begin() {
	hns_set_status(MATCH_NONE);
	g_bReadyPhase = true;
	g_bReady[T] = false;
	g_bReady[CT] = false;
	g_fReadyGo = 0.0;
	check_captains();
	client_print_color(0, print_team_default, "%s Knife round over. Captains ^4%n ^1(T) and ^4%n ^1(CT): type ^4/ready ^1to start Capture.", g_szPrefix, g_iCap[T], g_iCap[CT]);
}

ready_stop() {
	g_bReadyPhase = false;
	g_bReady[T] = false;
	g_bReady[CT] = false;
	fresh_stop();
	ClearSyncHud(0, g_hudTop);
}

// A captain who left, or a knife round that had none: the first player of the team steps in.
check_captains() {
	for (new t = T; t <= CT; t++) {
		if (g_iCap[t] && is_user_connected(g_iCap[t]) && get_member(g_iCap[t], m_iTeam) == t) {
			continue;
		}
		g_iCap[t] = 0;
		g_bReady[t] = false;
		if (g_bFresh && get_gametime() - g_fFreshAt < WAIT_TIME && g_szNextCap[t][0]) {
			continue;                                   // still loading the map
		}
		for (new i = 1; i <= MaxClients; i++) {
			if (is_user_connected(i) && get_member(i, m_iTeam) == t) {
				g_iCap[t] = i;
				client_print_color(0, print_team_default, "%s ^4%n ^1is the ^4%s ^1captain.", g_szPrefix, i, TEAM_NAME[t]);
				break;
			}
		}
	}
}

ready_tick() {
	if (g_bFresh && get_gametime() - g_fFreshAt < WAIT_TIME) {
		if (hns_get_mode() == MODE_DM) {
			hns_set_mode(MODE_TRAINING);            // the match system does this on a server that is still empty
		}
	} else if (g_bFresh && g_bEmpty) {              // nobody came along
		ready_stop();
		return;
	}
	if (hns_get_mode() != MODE_TRAINING) {          // someone started another mode
		ready_stop();
		return;
	}
	if (g_bFresh) {
		fresh_tick();
	}
	check_captains();

	if (g_bReady[T] && g_bReady[CT]) {
		if (g_fReadyGo == 0.0) {
			g_fReadyGo = get_gametime() + 3.0;
			big_text(120, 255, 120, 2.8, "BOTH TEAMS READY^n%s", g_bFresh ? "HERE WE GO" : "GOING DOWN TO THE MAP");
			play_all("buttons/bell1");
		} else if (get_gametime() >= g_fReadyGo) {
			game_start(0);
		}
		return;
	}
	g_fReadyGo = 0.0;

	if (g_iTickNo % 5 == 0) {
		new szCap[3][32], szIn[3][24];
		for (new t = T; t <= CT; t++) {
			if (g_iCap[t]) get_user_name(g_iCap[t], szCap[t], charsmax(szCap[])); else copy(szCap[t], charsmax(szCap[]), g_bFresh && get_gametime() - g_fFreshAt < WAIT_TIME ? "loading" : "nobody");
			if (g_bFresh) formatex(szIn[t], charsmax(szIn[]), " (%d of %d here)", team_count(t), g_iNext[t]);
		}
		set_hudmessage(230, 230, 230, -1.0, 0.10, 0, 0.0, 1.2, 0.0, 0.1, -1);
		ShowSyncHudMsg(0, g_hudTop, "Captains: type /ready^n^nT%s   %s: %s^nCT%s   %s: %s", szIn[T], szCap[T], g_bReady[T] ? "READY" : "not ready", szIn[CT], szCap[CT], g_bReady[CT] ? "READY" : "not ready");
	}
}

// Spectators: a seat in the stands. Every /stands is the next seat. It is the free camera,
// so he can look around and fly on from there.
cmd_stands(id) {
	if (!g_iSeats) {
		return;
	}
	if (is_user_alive(id) || get_member(id, m_iTeam) != _:TEAM_SPECTATOR) {
		client_print_color(id, print_team_default, "%s ^4/stands ^1is for spectators.", g_szPrefix);
		return;
	}
	new n = g_iSeat[id] = (g_iSeat[id] + 1) % g_iSeats;
	set_entvar(id, var_iuser1, OBS_ROAMING);
	set_entvar(id, var_iuser2, 0);
	set_entvar(id, var_iuser3, 0);
	set_member(id, m_iObserverLastMode, OBS_ROAMING);
	set_entvar(id, var_velocity, NULL_VECTOR);
	set_entvar(id, var_angles, g_vSeatAng[n]);
	set_entvar(id, var_v_angle, g_vSeatAng[n]);
	set_entvar(id, var_fixangle, 1);
	engfunc(EngFunc_SetOrigin, id, g_vSeat[n]);
	client_print(id, print_center, "Seat %d of %d - type /stands for the next one", n + 1, g_iSeats);
}

cmd_ready(id, bool:bReady) {
	if (!g_bReadyPhase) {
		client_print_color(id, print_team_default, "%s ^4/ready ^1is for after the team knife round and the map pick.", g_szPrefix);
		return;
	}
	for (new t = T; t <= CT; t++) {
		if (g_iCap[t] == id) {
			if (g_bReady[t] != bReady) {
				g_bReady[t] = bReady;
				client_print_color(0, print_team_default, "%s ^4%s ^1captain ^4%n ^1is %s^1.", g_szPrefix, TEAM_NAME[t], id, bReady ? "^4ready" : "not ready");
				play_all("buttons/blip1");
			}
			return;
		}
	}
	client_print_color(id, print_team_default, "%s Only the captains can type ^4/ready^1.", g_szPrefix);
}

// ---------------------------------------------------------------------------
// During the game: who belongs to it, leavers, /join, /replace, AFK
// ---------------------------------------------------------------------------

members_set() {
	TrieClear(g_tLeft);
	g_iMiss[T] = g_iMiss[CT] = 0;
	g_fAfkCheck = 5.0;
	for (new i = 1; i <= MaxClients; i++) {
		g_fIdle[i] = 0.0;
		g_fOutsider[i] = 0.0;
		g_bMember[i] = is_user_connected(i) && (g_iTeam[i] == T || g_iTeam[i] == CT);
	}
}

member_left(id) {
	new szAuth[MAX_AUTHID_LENGTH], team = g_iTeam[id];
	g_bMember[id] = false;
	if (team != T && team != CT) {
		return;
	}
	get_user_authid(id, szAuth, charsmax(szAuth));
	TrieSetCell(g_tLeft, szAuth, team);
	g_iMiss[team]++;
	game_pause(true, PAUSE_LEFT);
	client_print_color(0, print_team_default, "%s ^4%n ^1(%s) left. Capture is paused until he is back.", g_szPrefix, id, TEAM_NAME[team]);
	client_print_color(0, print_team_default, "%s A spectator can take his place with ^4/join^1, or an admin continues with ^4/live^1.", g_szPrefix);
}

member_enter(id, team) {
	g_bMember[id] = true;
	g_fOutsider[id] = 0.0;
	g_fIdle[id] = 0.0;
	if (get_member(id, m_iTeam) != team) {
		rg_join_team(id, TeamName:team);
	}
	if (g_iMiss[team] > 0) {
		g_iMiss[team]--;
	}
	if (!g_iMiss[T] && !g_iMiss[CT] && g_iState == ST_PAUSED && g_iPause == PAUSE_LEFT) {
		game_pause(false);
	}
}

// Someone in a team who does not belong to this game: a leaver gets his place back,
// anyone else goes to the spectators, as in a mix.
check_outsider(id, team, Float:dt) {
	if (g_bMember[id] || team == 0) {
		return;
	}
	new szAuth[MAX_AUTHID_LENGTH], iWas;
	get_user_authid(id, szAuth, charsmax(szAuth));
	if (TrieGetCell(g_tLeft, szAuth, iWas)) {
		TrieDeleteKey(g_tLeft, szAuth);
		if (g_iMiss[iWas] > 0) {
			client_print_color(0, print_team_default, "%s ^4%n ^1is back.", g_szPrefix, id);
			member_enter(id, iWas);
			return;
		}
	}
	if (team == T || team == CT) {
		g_fOutsider[id] += dt;                      // a moment of grace: /replace is a two step thing
		if (g_fOutsider[id] > 1.0) {
			g_fOutsider[id] = 0.0;
			rg_join_team(id, TEAM_SPECTATOR);
			client_print_color(id, print_team_default, "%s A Capture game is running, you are a spectator.", g_szPrefix);
		}
	}
}

cmd_join(id) {
	if (g_iState == ST_OFF || g_bMember[id]) {
		return;
	}
	new team = g_iMiss[T] ? T : (g_iMiss[CT] ? CT : 0);
	if (!team) {
		client_print_color(id, print_team_default, "%s Both teams are full.", g_szPrefix);
		return;
	}
	client_print_color(0, print_team_default, "%s ^4%n ^1takes the free place in ^4%s^1.", g_szPrefix, id, TEAM_NAME[team]);
	member_enter(id, team);
}

// /replace and /rea of the match system. The new player also takes over the jail time.
public hns_players_replaced(outgoing, id) {
	for (new t = T; t <= CT; t++) {
		if (g_iCap[t] == outgoing) {
			g_iCap[t] = id;
		}
	}
	if (g_iState == ST_OFF) {
		return;
	}
	g_bMember[outgoing] = false;
	g_bMember[id] = true;
	g_fOutsider[id] = 0.0;
	g_fIdle[id] = 0.0;
	g_iTeam[id] = get_member(id, m_iTeam);
	new Float:fJail = floatmax(g_fJail[outgoing], g_fSwapJail[outgoing]);
	g_fJail[outgoing] = g_fSwapJail[outgoing] = 0.0;
	if (fJail > 0.0) {
		g_fJail[id] = fJail;
		g_iJailSpot[id] = random(g_iJails[g_iTeam[id]]);
		move_player(id, g_vJail[g_iTeam[id]][g_iJailSpot[id]]);
		send_attrib(id, 1);
	}
}

// No key and no mouse for a while = AFK: pause and wait for him, as the mix does.
afk_tick(Float:dt) {
	new Float:v[3], iAfk, szList[256], iLen;
	new Float:fMax = get_pcvar_float(g_pAfk);
	if (fMax <= 0.0) {
		return;
	}
	if (g_iState == ST_LIVE && g_fAfkCheck > 0.0) {
		g_fAfkCheck -= dt;
		if (g_fAfkCheck <= 0.0) {
			fMax = 5.0;                             // the check right after the start
		}
	}

	iLen = copy(szList, charsmax(szList), "AFK players [wait time]:^n");
	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i) || !g_bMember[i] || !is_playing(i)) {
			continue;
		}
		get_entvar(i, var_v_angle, v);
		if (get_entvar(i, var_button) || floatabs(v[0] - g_vLook[i][0]) > 0.5 || floatabs(v[1] - g_vLook[i][1]) > 0.5 || (g_fJail[i] > 0.0 && g_iState == ST_LIVE)) {
			g_fIdle[i] = 0.0;
			g_bAfk[i] = false;
		} else if (g_iState == ST_LIVE || g_bAfk[i]) {
			g_fIdle[i] += dt;
		}
		g_vLook[i][0] = v[0];
		g_vLook[i][1] = v[1];

		if (g_iState == ST_LIVE && g_fIdle[i] >= fMax) {
			g_bAfk[i] = true;
		}
		if (g_bAfk[i]) {
			iAfk++;
			iLen += formatex(szList[iLen], charsmax(szList) - iLen, "%n (%d:%02d)^n", i, floatround(g_fIdle[i]) / 60, floatround(g_fIdle[i]) % 60);
		}
	}

	if (iAfk && g_iState == ST_LIVE) {
		game_pause(true, PAUSE_AFK);
		client_print_color(0, print_team_default, "%s ^4%d ^1player(s) AFK. Capture waits until they move.", g_szPrefix, iAfk);
	} else if (g_iState == ST_PAUSED && g_iPause == PAUSE_AFK) {
		if (!iAfk) {
			game_pause(false);
		} else if (g_iTickNo % 10 == 0) {
			set_dhudmessage(200, 200, 200, 0.78, 0.12, 0, 0.0, 1.0, 0.0, 0.0);
			show_dhudmessage(0, "%s", szList);
		}
	}
}

// ---------------------------------------------------------------------------
// Game flow
// ---------------------------------------------------------------------------

game_start(id) {
	if (hns_get_mode() != MODE_TRAINING) {
		if (id) client_print_color(id, print_team_default, "%s Stop the current mode first.", g_szPrefix);
		return;
	}
	if (!g_iFlagEnt[CT]) {
		if (id) client_print_color(id, print_team_default, "%s The map is still loading, try again.", g_szPrefix);
		return;
	}

	if (g_bPick) {
		pick_stop();
	}
	ready_stop();
	hns_set_status(MATCH_NONE);
	server_cmd("semiclip_option semiclip 0");       // Capture has its own see-through rules

	g_iScore[T] = g_iScore[CT] = 0;
	g_fLeft = float(get_pcvar_num(g_pTime) * 60);
	g_fFreeze = get_pcvar_float(g_pFreeze);
	g_bSudden = false;
	g_iRound = 1;
	TrieClear(g_tStats);
	for (new i = 1; i <= MaxClients; i++) {
		arrayset(g_eStat[i], 0, STATS);
	}
	g_fLastTick = get_gametime();
	flag_home(T);
	flag_home(CT);
	rg_update_teamscores(0, 0, false);
	g_iState = ST_FREEZE;
	nades_show_all(true);
	he_clear();
	if (cvar_exists("mp_infinite_grenades")) {
		set_cvar_num("mp_infinite_grenades", 0);    // warm-up has this on and turns it back on afterwards
	}

	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i)) {
			continue;
		}
		g_fJail[i] = g_fSwapJail[i] = 0.0;
		g_bAfk[i] = false;
		g_iTeam[i] = get_member(i, m_iTeam);
		if (g_iTeam[i] != T && g_iTeam[i] != CT) {
			continue;
		}
		show_menu(i, 0, "^n", 1);                   // close an open training menu
		client_cmd(i, "-hook");
		set_entvar(i, var_frags, 0.0);
		set_member(i, m_iDeaths, 0);
		rg_round_respawn(i);
	}
	members_set();
	for (new i = 1; i <= MaxClients; i++) {
		if (is_user_connected(i) && !g_bMember[i]) {
			client_print_color(i, print_team_default, "%s Watch from the stands: type ^4/stands^1.", g_szPrefix);
		}
	}

	if (id) {
		client_print_color(0, print_team_default, "%s ^4%n ^1started Capture.", g_szPrefix, id);
	}
	client_print_color(0, print_team_default, "%s ^4Capture^1: first to ^4%d ^1points, ^4%d ^1minutes.", g_szPrefix, get_pcvar_num(g_pPoints), get_pcvar_num(g_pTime));
	client_print_color(0, print_team_default, "%s Bring the enemy flag to your own flag: ^4+%d^1. Cross the middle and they can stab you.", g_szPrefix, get_pcvar_num(g_pPerFlag));
	he_help(0);
}

game_finish(iWinner) {
	if (iWinner) {
		big_text(255, 220, 60, 8.0, "%s WIN CAPTURE^nT %d : %d CT", TEAM_NAME[iWinner], g_iScore[T], g_iScore[CT]);
		client_print_color(0, print_team_default, "%s ^4%s ^1win Capture!   T ^4%d ^1: ^4%d ^1CT", g_szPrefix, TEAM_NAME[iWinner], g_iScore[T], g_iScore[CT]);
		play_all("plats/elevbell1");
		results_make(iWinner);
	}
	game_off();
	hns_set_mode(MODE_TRAINING);                    // back to warm-up, new round
	if (iWinner) {
		set_task(1.5, "taskResults");
	}
}

// ---------------------------------------------------------------------------
// Results: a window at the end of the game, /results shows it again
// ---------------------------------------------------------------------------

stats_keep(id) {
	if (is_user_connected(id) && g_bMember[id] && (g_iTeam[id] == T || g_iTeam[id] == CT)) {
		g_eStat[id][S_PLAYED] = true;
		g_eStat[id][S_TEAM] = g_iTeam[id];
		get_user_name(id, g_eStat[id][S_NAME], 31);
	}
}

results_make(iWinner) {
	new Array:aAll = ArrayCreate(STATS), e[STATS];
	for (new i = 1; i <= MaxClients; i++) {
		stats_keep(i);
		if (is_user_connected(i) && g_eStat[i][S_PLAYED]) {
			ArrayPushArray(aAll, g_eStat[i]);
		}
	}
	new TrieIter:it = TrieIterCreate(g_tStats);
	while (!TrieIterEnded(it)) {
		if (TrieIterGetArray(it, e, STATS)) {
			ArrayPushArray(aAll, e);
		}
		TrieIterNext(it);
	}
	TrieIterDestroy(it);
	ArraySort(aAll, "sortStats");

	// The window can hold about 1500 characters, so the page is written as short as possible.
	new n = formatex(g_szResults, charsmax(g_szResults), "<meta charset=utf-8><style>body{background:#0b1320;color:#dfe8f2;font:14px Verdana;text-align:center}table{width:96%%;margin:auto}td{padding:4px}h1{color:#fc3;margin:4px}th{color:#8ab}.t{background:#4a1717}.c{background:#17305c}</style><h1>%s WIN</h1><h2>T %d : %d CT</h2><table><tr><th>Player<th>Score<th>Stabs<th>Head jumps<th>Jail time", TEAM_NAME[iWinner], g_iScore[T], g_iScore[CT]);
	new szName[32], iSize = ArraySize(aAll);
	for (new k = 0; k < iSize && n < charsmax(g_szResults) - 90; k++) {
		ArrayGetArray(aAll, k, e);
		copy(szName, charsmax(szName), e[S_NAME]);
		short_name(szName);
		new iSecs = floatround(e[S_JAIL]);
		n += formatex(g_szResults[n], charsmax(g_szResults) - n, "<tr class=%s><td>%s<td>%d<td>%d<td>%d<td>%d:%02d", e[S_TEAM] == T ? "t" : "c", szName, e[S_SCORE], e[S_STAB], e[S_HEAD], iSecs / 60, iSecs % 60);
	}
	ArrayDestroy(aAll);
}

public sortStats(Array:a, x, y) {
	new ex[STATS], ey[STATS];
	ArrayGetArray(a, x, ex);
	ArrayGetArray(a, y, ey);
	if (ex[S_SCORE] != ey[S_SCORE]) return ey[S_SCORE] - ex[S_SCORE];
	return (ey[S_STAB] + ey[S_HEAD]) - (ex[S_STAB] + ex[S_HEAD]);
}

// At most 16 characters, nothing that would break the page, no half letters.
short_name(szName[]) {
	for (new i = 0; szName[i]; i++) {
		if (szName[i] == '<' || szName[i] == '>' || szName[i] == '&') szName[i] = '.';
	}
	if (strlen(szName) > 16) {
		new n = 16;
		while (n > 0 && (szName[n] & 0xC0) == 0x80) n--;
		szName[n] = 0;
	}
}

public taskResults() {
	for (new i = 1; i <= MaxClients; i++) {
		if (is_user_connected(i) && !is_user_bot(i)) {
			show_motd(i, g_szResults, "Capture results");
			client_print_color(i, print_team_default, "%s Type ^4/results ^1to see the results again.", g_szPrefix);
		}
	}
}

public cmdResults(id) {
	if (!g_szResults[0]) {
		client_print_color(id, print_team_default, "%s No game has been finished on this map yet.", g_szPrefix);
	} else {
		show_motd(id, g_szResults, "Capture results");
	}
	return PLUGIN_HANDLED;
}

game_off() {
	g_iState = ST_OFF;
	restore_solid();
	nades_show_all(false);
	he_clear();
	flag_home(T);
	flag_home(CT);
	for (new i = 1; i <= MaxClients; i++) {
		if (is_user_connected(i)) {
			set_entvar(i, var_flags, get_entvar(i, var_flags) & ~FL_FROZEN);
			if (g_fJail[i] > 0.0 && is_user_alive(i)) {
				to_spawn(i);
				send_attrib(i, 0);
			}
		}
		g_fJail[i] = 0.0;
		g_iCarry[i] = 0;
		g_fC4Off[i] = 0.0;
	}
	flag_items();
	ClearSyncHud(0, g_hudTop);
	ClearSyncHud(0, g_hudMe);
}

game_pause(bool:bPause, iWhy = PAUSE_ADMIN) {
	if (bPause) {
		if (g_iState == ST_PAUSED) {
			g_iPause = min(g_iPause, iWhy);          // the admin's pause and a leaver outrank AFK
			return;
		}
		if (g_iState != ST_LIVE && g_iState != ST_FREEZE) return;
		g_iPause = iWhy;
		g_iResume = g_iState;
		g_iState = ST_PAUSED;
		client_print_color(0, print_team_default, "%s Capture is ^4paused^1.", g_szPrefix);
	} else {
		if (g_iState != ST_PAUSED) return;
		for (new i = 1; i <= MaxClients; i++) {
			g_bAfk[i] = false;
			g_fIdle[i] = 0.0;
		}
		// A short countdown so both teams start again at the same moment.
		g_iState = ST_FREEZE;
		if (g_iResume == ST_LIVE) {
			g_fFreeze = 3.0;
		}
		client_print_color(0, print_team_default, "%s Capture ^4continues^1.", g_szPrefix);
	}
}

unfreeze_all() {
	for (new i = 1; i <= MaxClients; i++) {
		if (is_user_connected(i)) {
			set_entvar(i, var_flags, get_entvar(i, var_flags) & ~FL_FROZEN);
		}
	}
}

// Someone started a real mix or another mode on this map: Capture steps aside.
public hns_match_started() {
	if (g_iState != ST_OFF) {
		game_off();
	}
}

// 100aa on this map, also when server.cfg or a mode config changes it.
keep_airaccelerate() {
	new Float:fWant = get_pcvar_float(g_pAA), Float:fNow = get_pcvar_float(g_pSvAA);
	if (fNow != fWant) {
		if (g_fOldAA == 0.0) {
			g_fOldAA = fNow;
		}
		set_pcvar_float(g_pSvAA, fWant);
	}
}

// An empty server is put in deathmatch by the match system (every 30 seconds), and that mode is also
// remembered for the next map. Capture needs the warm-up, so go back to it for the first player.
check_empty() {
	new players[MAX_PLAYERS], num;
	get_players(players, num, "ch");
	if (!num) {
		g_bEmpty = true;
		return;
	}
	if (!g_bEmpty) {
		return;
	}
	g_bEmpty = false;
	if (g_iState != ST_OFF || g_bReadyPhase || g_bPick) {
		return;
	}
	switch (hns_get_mode()) {
		case MODE_PUB, MODE_DM, MODE_DM_1TT, MODE_ZM, MODE_RETAKE: hns_set_mode(MODE_TRAINING);
	}
}

public taskTick() {
	keep_airaccelerate();

	new Float:now = get_gametime();
	new Float:dt = now - g_fLastTick;
	g_fLastTick = now;
	g_iTickNo++;
	if (g_iTickNo % 5 == 0) {
		check_empty();
		if (g_iState != ST_OFF) {
			for (new i = 1; i <= MaxClients; i++) {
				stats_keep(i);
			}
		}
	}

	if (g_iState == ST_OFF) {
		pre_tick();
		if (he_warmup()) {
			for (new i = 1; i <= MaxClients; i++) {
				if (is_user_connected(i)) {
					g_iTeam[i] = get_member(i, m_iTeam);
					g_bAlive[i] = bool:is_user_alive(i);
					g_fJail[i] = 0.0;
				}
			}
			tick_he(dt);
		} else {
			if (g_iWalls) {
				he_clear();
			}
			if (in_sky()) {                         // no HE from the warm-up in a knife round
				for (new i = 1; i <= MaxClients; i++) {
					if (is_user_alive(i) && user_has_weapon(i, CSW_HEGRENADE)) {
						rg_remove_item(i, "weapon_hegrenade");
					}
				}
			}
		}
		return;
	}
	if (hns_get_mode() != MODE_TRAINING) {
		game_off();
		return;
	}

	for (new i = 1; i <= MaxClients; i++) {
		if (is_user_connected(i)) {
			track_player(i, dt);
		}
	}
	afk_tick(dt);

	switch (g_iState) {
		case ST_FREEZE: {
			new iBefore = floatround(g_fFreeze, floatround_ceil);
			g_fFreeze -= dt;
			new iAfter = floatround(g_fFreeze, floatround_ceil);
			if (g_fFreeze <= 0.0) {
				g_iState = ST_LIVE;
				unfreeze_all();
				play_all("buttons/bell1");
				big_text(120, 255, 120, 1.5, "GO!");
				send_round_time(0);
			} else if (iAfter != iBefore) {
				play_all("buttons/blip1");
				big_text(255, 255, 255, 0.9, "%d", iAfter);
			}
		}
		case ST_LIVE: {
			tick_jail(dt);
			tick_nades(dt);
			tick_he(dt);
			tick_loose(dt);
			if (g_iState == ST_LIVE && !g_bSudden) {
				g_fLeft -= dt;
				if (g_fLeft <= 0.0) {
					g_fLeft = 0.0;
					if (g_iScore[T] != g_iScore[CT]) {
						game_finish(g_iScore[T] > g_iScore[CT] ? T : CT);
						return;
					}
					g_bSudden = true;
					big_text(255, 220, 60, 5.0, "TIME IS UP: %d - %d^nNEXT FLAG WINS", g_iScore[T], g_iScore[CT]);
					client_print_color(0, print_team_default, "%s Time is up and it's a tie. ^4The next flag wins!", g_szPrefix);
				}
			}
		}
	}

	if (g_iState != ST_OFF) {
		flag_items();
	}
	if (g_iState != ST_OFF && g_iTickNo % 5 == 0) {
		show_huds();
	}
	if (g_iState == ST_LIVE && g_iTickNo % 100 == 0) {
		send_round_time(0);
	}
}

track_player(id, Float:dt) {
	new team = get_member(id, m_iTeam);
	new bool:bAlive = bool:is_user_alive(id);

	if (team != g_iTeam[id] || (!bAlive && g_bAlive[id])) {
		if (g_iCarry[id]) {
			flag_home(g_iCarry[id]);
		}
		if (g_fJail[id] > 0.0) {
			g_fSwapJail[id] = g_fJail[id];
			g_fJail[id] = 0.0;
		}
	}
	g_iTeam[id] = team;
	g_bAlive[id] = bAlive;
	check_outsider(id, team, dt);

	// Late joiners and anyone slain by an admin come back after a moment.
	if (!bAlive && g_bMember[id] && (team == T || team == CT) && g_iTickNo % 20 == 0 && get_member(id, m_iMenu) != Menu_ChooseAppearance) {
		rg_round_respawn(id);
	}
}

tick_jail(Float:dt) {
	new Float:v[3];
	for (new i = 1; i <= MaxClients; i++) {
		if (g_fJail[i] <= 0.0 || !is_playing(i)) {
			continue;
		}
		g_eStat[i][S_JAIL] = g_eStat[i][S_JAIL] + floatmin(dt, g_fJail[i]);
		g_fJail[i] -= dt;
		if (g_fJail[i] <= 0.0) {
			jail_release(i);
			continue;
		}
		get_entvar(i, var_origin, v);
		if (get_distance_f(v, g_vJail[g_iTeam[i]][g_iJailSpot[i]]) > 420.0) {
			move_player(i, g_vJail[g_iTeam[i]][g_iJailSpot[i]]);
		}
	}
}

// ---------------------------------------------------------------------------
// Text on screen
// ---------------------------------------------------------------------------

show_huds() {
	new szFlag[3][48], szTime[16], szHe[64];
	for (new t = T; t <= CT; t++) {
		if (g_iFlagBy[t]) {
			formatex(szFlag[t], charsmax(szFlag[]), "%n has it", g_iFlagBy[t]);
		} else if (g_bLoose[t]) {
			if (g_bLanded[t]) formatex(szFlag[t], charsmax(szFlag[]), "on the ground %d", floatround(g_fLoose[t], floatround_ceil));
			else copy(szFlag[t], charsmax(szFlag[]), "thrown");
		} else {
			copy(szFlag[t], charsmax(szFlag[]), "home");
		}
	}

	if (g_iState == ST_PAUSED) {
		copy(szTime, charsmax(szTime), "PAUSED");
	} else if (g_bSudden) {
		copy(szTime, charsmax(szTime), "NEXT FLAG WINS");
	} else {
		new s = floatround(g_fLeft, floatround_ceil);
		formatex(szTime, charsmax(szTime), "%d:%02d", s / 60, s % 60);
	}

	set_hudmessage(230, 230, 230, -1.0, 0.02, 0, 0.0, 1.2, 0.0, 0.1, -1);
	ShowSyncHudMsg(0, g_hudTop, "T  %d   |   %s   |   %d  CT^nfirst to %d^nT flag: %s     CT flag: %s",
		g_iScore[T], szTime, g_iScore[CT], get_pcvar_num(g_pPoints), szFlag[T], szFlag[CT]);

	for (new i = 1; i <= MaxClients; i++) {
		if (!is_user_connected(i) || !is_playing(i) || g_iState != ST_LIVE) {
			continue;
		}
		he_text(i, szHe, charsmax(szHe));
		if (g_fJail[i] > 0.0) {
			set_hudmessage(255, 160, 60, -1.0, 0.80, 0, 0.0, 1.2, 0.0, 0.1, -1);
			ShowSyncHudMsg(i, g_hudMe, "JAIL: %d", floatround(g_fJail[i], floatround_ceil));
		} else if (g_iCarry[i] && g_iFlagBy[g_iTeam[i]]) {
			set_hudmessage(255, 160, 60, -1.0, 0.80, 0, 0.0, 1.2, 0.0, 0.1, -1);
			ShowSyncHudMsg(i, g_hudMe, "YOU HAVE THE FLAG - but %n has yours^nYour team must get it back before you can score%s", g_iFlagBy[g_iTeam[i]], szHe);
		} else if (g_iCarry[i] && g_bLoose[g_iTeam[i]]) {
			set_hudmessage(255, 160, 60, -1.0, 0.80, 0, 0.0, 1.2, 0.0, 0.1, -1);
			ShowSyncHudMsg(i, g_hudMe, "YOU HAVE THE FLAG - but your own flag is not home^nTouch it to send it home%s", szHe);
		} else if (g_iCarry[i]) {
			set_hudmessage(255, 220, 60, -1.0, 0.80, 0, 0.0, 1.2, 0.0, 0.1, -1);
			ShowSyncHudMsg(i, g_hudMe, "YOU HAVE THE FLAG - run to your own flag^nJump on an enemy's head to jail him%s%s", get_pcvar_num(g_pThrowFar) ? "^nThrow it: G, or 5 and left click" : "", szHe);
		} else if (is_intruder(i)) {
			set_hudmessage(255, 80, 80, -1.0, 0.80, 0, 0.0, 1.2, 0.0, 0.1, -1);
			ShowSyncHudMsg(i, g_hudMe, "ENEMY SIDE - they can stab you%s", szHe);
		} else {
			set_hudmessage(100, 255, 140, -1.0, 0.80, 0, 0.0, 1.2, 0.0, 0.1, -1);
			ShowSyncHudMsg(i, g_hudMe, "YOUR SIDE - you can stab intruders%s", szHe);
		}
	}
}

big_text(r, g, b, Float:fHold, const szFmt[], any:...) {
	new szText[128];
	vformat(szText, charsmax(szText), szFmt, 6);
	set_dhudmessage(r, g, b, -1.0, 0.22, 0, 0.0, fHold, 0.05, 0.2);
	show_dhudmessage(0, "%s", szText);
}

play_all(const szSound[]) {
	client_cmd(0, "spk ^"%s^"", szSound);
}

send_deathmsg(killer, victim) {
	message_begin(MSG_ALL, g_msgDeath);
	write_byte(killer);
	write_byte(victim);
	write_byte(0);
	write_string("knife");
	message_end();
}

send_attrib(id, flags) {
	message_begin(MSG_ALL, g_msgScoreAttrib);
	write_byte(id);
	write_byte(flags);
	message_end();
}

send_round_time(id) {
	message_begin(id ? MSG_ONE : MSG_ALL, g_msgRoundTime, .player = id);
	write_short(max(floatround(g_fLeft), 0));
	message_end();
}

Float:angle_to_mid(team) {
	new Float:d[3], Float:a[3];
	d[g_iAxis] = g_vMid[g_iAxis] - g_vFlag[team][g_iAxis];
	vector_to_angle(d, a);
	return a[1];
}

// ---------------------------------------------------------------------------
// Commands and menu
// ---------------------------------------------------------------------------

// Runs before every other plugin's commands, whatever the order in plugins.ini.
public client_command(id) {
	if (!g_bCapMap || !is_user_connected(id)) {
		return PLUGIN_CONTINUE;
	}
	if (g_bPassCmd[id]) {
		g_bPassCmd[id] = false;
		return PLUGIN_CONTINUE;
	}

	new szCmd[32], szArg[64], szValue[16];
	read_argv(0, szCmd, charsmax(szCmd));

	if (equali(szCmd, "say") || equali(szCmd, "say_team")) {
		read_args(szArg, charsmax(szArg));
		remove_quotes(szArg);
		trim(szArg);
		if (szArg[0] != '/' && szArg[0] != '.') {
			return PLUGIN_CONTINUE;
		}
		parse(szArg, szCmd, charsmax(szCmd), szValue, charsmax(szValue));
	} else {
		read_argv(1, szValue, charsmax(szValue));
	}
	if (szCmd[0] == '/' || szCmd[0] == '.') {
		copy(szCmd, charsmax(szCmd), szCmd[1]);
	}

	if (g_iState != ST_OFF) {
		if (equali(szCmd, "drop") && is_playing(id) && cmdDropFlag(id) == PLUGIN_HANDLED) {
			return PLUGIN_HANDLED;                      // the drop key throws the flag
		}
		if (equali(szCmd, "+hook")) {
			return PLUGIN_HANDLED;
		}
		for (new i = 0; i < sizeof BLOCKED; i++) {
			if (equali(szCmd, BLOCKED[i])) {
				client_print_color(id, print_team_default, "%s ^4/%s ^1is off during Capture.", g_szPrefix, szCmd);
				return PLUGIN_HANDLED;
			}
		}
		if (equali(szCmd, "join")) {
			cmd_join(id);
			return PLUGIN_HANDLED;
		}
		if (get_member(id, m_iTeam) != 0 && (equali(szCmd, "chooseteam") || equali(szCmd, "jointeam") || equali(szCmd, "back") || equali(szCmd, "spec"))) {
			client_print_color(id, print_team_default, "%s Teams are locked during Capture. Use ^4/replace ^1to swap with a spectator.", g_szPrefix);
			return PLUGIN_HANDLED;
		}
		if (equali(szCmd, "score") || equali(szCmd, "s")) {
			show_score(id);
			return PLUGIN_HANDLED;
		}
	}

	if (g_bFresh && get_gametime() - g_fFreshAt < WAIT_TIME && g_bPlaced[id] && !isUserWatcher(id) && (equali(szCmd, "chooseteam") || equali(szCmd, "jointeam"))) {
		client_print_color(id, print_team_default, "%s The teams come from the knife round.", g_szPrefix);
		return PLUGIN_HANDLED;
	}
	if (equali(szCmd, "stands") || equali(szCmd, "seat")) {
		cmd_stands(id);
		return PLUGIN_HANDLED;
	}
	if (equali(szCmd, "ready") || equali(szCmd, "unready")) {
		cmd_ready(id, bool:(szCmd[0] == 'r'));
		return PLUGIN_HANDLED;
	}

	if (!isUserWatcher(id)) {
		return PLUGIN_CONTINUE;
	}

	if (equali(szCmd, "mix") || equali(szCmd, "nightvision")) {
		capture_menu(id);
	} else if (equali(szCmd, "startmix") || equali(szCmd, "start")) {
		if (g_iState == ST_OFF) cmd_start(id);
	} else if (g_iState == ST_OFF && (equali(szCmd, "captain") || equali(szCmd, "cap"))) {
		captains_start(id);
	} else if ((g_bReadyPhase || g_bPick) && (equali(szCmd, "stop") || equali(szCmd, "cancel"))) {
		cmd_stop_ready(id);
	} else if (g_iState == ST_OFF) {
		return PLUGIN_CONTINUE;
	} else if (equali(szCmd, "stop") || equali(szCmd, "cancel")) {
		cmd_stop(id);
	} else if (equali(szCmd, "pause") || equali(szCmd, "ps")) {
		game_pause(true);
	} else if (equali(szCmd, "live") || equali(szCmd, "unpause")) {
		game_pause(false);
	} else if (equali(szCmd, "rr") || equali(szCmd, "restart")) {
		game_start(id);
	} else if (equali(szCmd, "swap")) {
		cmd_swap(id);
	} else {
		return PLUGIN_CONTINUE;
	}
	return PLUGIN_HANDLED;
}

// An admin starts Capture without waiting for the captains.
cmd_start(id) {
	if (hns_get_status() != MATCH_NONE) {
		client_print_color(id, print_team_default, "%s Captains or a knife round are running. Stop them first with ^4/stop^1.", g_szPrefix);
		return;
	}
	game_start(id);
}

cmd_stop_ready(id) {
	client_print_color(0, print_team_default, "%s ^4%n ^1stopped the start.", g_szPrefix, id);
	if (g_bPick) {
		pick_stop();
	}
	ready_stop();
	hns_set_mode(MODE_TRAINING);
}

cmd_stop(id) {
	client_print_color(0, print_team_default, "%s ^4%n ^1stopped Capture.", g_szPrefix, id);
	game_finish(0);
}

cmd_swap(id) {
	new bool:bRestart = g_iState != ST_OFF;
	if (bRestart) {
		game_off();
	}
	rg_swap_all_players();
	client_print_color(0, print_team_default, "%s ^4%n ^1swapped the teams.", g_szPrefix, id);
	if (bRestart) {
		game_start(id);
	}
}

show_score(id) {
	client_print_color(id, print_team_default, "%s Capture   T ^4%d ^1: ^4%d ^1CT   (first to ^4%d^1)", g_szPrefix, g_iScore[T], g_iScore[CT], get_pcvar_num(g_pPoints));
}

// /capture: admins get the menu (or a map change), players get the rules.
public cmdCapture(id) {
	if (!isUserWatcher(id)) {
		client_print_color(id, print_team_default, "%s ^4Capture^1: take the enemy flag and bring it to your own flag for ^4+%d^1. Every flag starts a new round.", g_szPrefix, get_pcvar_num(g_pPerFlag));
		client_print_color(id, print_team_default, "%s On the enemy side you can't stab but they can. Stabbed = jail ^4%d^1s, with the flag ^4%d^1s.", g_szPrefix, get_pcvar_num(g_pJail), get_pcvar_num(g_pJailFlag));
		if (get_pcvar_num(g_pThrowFar)) client_print_color(id, print_team_default, "%s Throw the flag to a team mate: ^4G^1, or slot ^45 ^1and left click. If an enemy touches it, it goes home.", g_szPrefix);
		client_print_color(id, print_team_default, "%s Everyone is solid: block and boost. With the flag, jumping on an enemy's head jails him.", g_szPrefix);
		return PLUGIN_HANDLED;
	}
	if (g_bCapMap) {
		capture_menu(id);
		return PLUGIN_HANDLED;
	}
	if (!is_map_valid(DEFAULT_MAP)) {
		client_print_color(id, print_team_default, "%s The map ^4%s ^1is not on the server.", g_szPrefix, DEFAULT_MAP);
		return PLUGIN_HANDLED;
	}
	if (hns_get_mode() == MODE_MIX) {
		client_print_color(id, print_team_default, "%s Finish the mix first.", g_szPrefix);
		return PLUGIN_HANDLED;
	}

	new hMenu = menu_create("\yCapture^n\wChange map to \rkaytos_capture\w?", "handleMapMenu");
	menu_additem(hMenu, "Yes, change map");
	menu_additem(hMenu, "No");
	menu_display(id, hMenu, 0);
	return PLUGIN_HANDLED;
}

public handleMapMenu(id, hMenu, item) {
	menu_destroy(hMenu);
	if (item == 0 && isUserWatcher(id) && hns_get_mode() != MODE_MIX) {
		client_print_color(0, print_team_default, "%s ^4%n ^1changes the map to ^4%s^1.", g_szPrefix, id, DEFAULT_MAP);
		set_task(2.0, "taskChangeMap");
	}
	return PLUGIN_HANDLED;
}

public taskChangeMap() {
	server_cmd("changelevel %s", DEFAULT_MAP);
}

capture_menu(id) {
	new szText[96];
	formatex(szText, charsmax(szText), "\yMix: \rCapture^n\dT %d : %d CT", g_iScore[T], g_iScore[CT]);
	new hMenu = menu_create(szText, "handleCaptureMenu");
	new bool:bOff = g_iState == ST_OFF;

	menu_additem(hMenu, bOff ? (g_bPick ? "\rStop (picking the map)" : g_bReadyPhase ? "\rStop (waiting for /ready)" : "Captains + knife rounds") : "\rStop Capture");
	menu_additem(hMenu, bOff ? "Start Capture right away" : "Restart");
	menu_additem(hMenu, bOff ? "Team knife round only" : (g_iState == ST_PAUSED ? "Continue" : "Pause"));
	formatex(szText, charsmax(szText), "Points to win: \y%d", get_pcvar_num(g_pPoints));
	menu_additem(hMenu, szText);
	formatex(szText, charsmax(szText), "Time: \y%d min%s", get_pcvar_num(g_pTime), bOff ? "" : " \d(next game)");
	menu_additem(hMenu, szText);
	menu_additem(hMenu, "Swap teams");
	menu_additem(hMenu, bOff ? "Normal mix menu" : "\dNormal mix menu");

	menu_setprop(hMenu, MPROP_PERPAGE, 0);
	menu_setprop(hMenu, MPROP_EXIT, MEXIT_FORCE);
	menu_display(id, hMenu, 0);
}

public handleCaptureMenu(id, hMenu, item) {
	menu_destroy(hMenu);
	if (item < 0 || !is_user_connected(id) || !isUserWatcher(id)) {
		return PLUGIN_HANDLED;
	}
	new bool:bOff = g_iState == ST_OFF;

	switch (item) {
		case 0: {
			if (!bOff) cmd_stop(id); else if (g_bReadyPhase || g_bPick) cmd_stop_ready(id); else captains_start(id);
			return PLUGIN_HANDLED;
		}
		case 1: {
			if (bOff) cmd_start(id); else game_start(id);
			return PLUGIN_HANDLED;
		}
		case 2: {
			if (bOff) {
				g_bPassCmd[id] = true;
				client_cmd(id, "say /kf");
				return PLUGIN_HANDLED;
			}
			game_pause(g_iState != ST_PAUSED);
		}
		case 3: {
			// One flag is 3 points, so the useful choices are 6, 9, 12 and 15.
			new n = get_pcvar_num(g_pPoints);
			set_pcvar_num(g_pPoints, n < 9 ? 9 : (n < 12 ? 12 : (n < 15 ? 15 : 6)));
			if (!bOff) {
				new p = get_pcvar_num(g_pPoints);
				if (g_iScore[T] >= p || g_iScore[CT] >= p) {
					set_pcvar_num(g_pPoints, 15);       // never end a running game from the menu
				}
			}
		}
		case 4: {
			new m = get_pcvar_num(g_pTime);
			set_pcvar_num(g_pTime, m < 15 ? 15 : (m < 20 ? 20 : 5));
		}
		case 5: cmd_swap(id);
		case 6: {
			if (bOff) {
				g_bPassCmd[id] = true;
				client_cmd(id, "say /mix");
				return PLUGIN_HANDLED;
			}
		}
	}
	capture_menu(id);
	return PLUGIN_HANDLED;
}
