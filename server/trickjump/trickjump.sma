/*
 * TrickJump 2.0 - trick system for Counter-Strike 1.6 (AMX Mod X)
 *
 * The whole map is split into named triggers (roofs, crates, ledges, surf
 * ramps, ladders ...), loaded from data/trickjump/<map>.triggers.
 * A trick is a route of triggers, e.g.  crate3 > roof4 > surf2.
 * The plugin remembers the triggers every player touches and recognizes a
 * trick automatically when the last triggers you touched match its route:
 *   - strict order: touching any other trigger in between breaks it
 *     (time in the air does not)
 *   - the time runs from leaving the first trigger to landing on the last
 *
 * Noclip/godmode for everyone. Noclip clears your trigger history, so no
 * trick can be done (or finished) while in noclip.
 *
 * TAdmin = admin flag "m" (ADMIN_LEVEL_A): create tricks by standing on
 * each trigger and pressing "Add Trigger", then "Finish trick" on the last.
 * TAdmins can also rename / merge / delete triggers and draw new box triggers.
 *
 * Replays: every run is recorded; when someone sets the #1 time on a trick
 * the run is saved to data/trickjump/replays/<map>_<trick id>.rpl and anyone
 * can watch it with /replay (tier -> trick), first or third person.
 *
 * Duels: /duel - challenge a player on one trick (best time in 1-10 min wins)
 * or a list of tricks (first to finish them all wins).
 *
 * Chat: /tj /tricks /menu, /cp /gc, /replay, /duel /r, /spec /back, /guns, /noclip, /god, /toggleknife, /start, /top, /tadmin
 */

#include <amxmodx>
#include <amxmisc>
#include <engine>
#include <fakemeta>
#include <fun>
#include <cstrike>
#include <hamsandwich>
#include <sqlx>
#include <reapi>
#include <xs>

#pragma dynamic 65536

#define PLUGIN  "TrickJump"
#define VERSION "5.22"
#define AUTHOR  "KAYTOS"

#define TADMIN_FLAG   ADMIN_LEVEL_A   // "m"

#define MAX_TRG       1024
#define MAX_POLY      10240
#define MAX_VERT      90112
#define MAX_BOX       256
#define MAX_TRICKS    512
#define MAX_ROUTE     32
#define MAX_TNAME     32
#define MAX_TIERS     9
#define HIST          32

#define KIND_FLOOR    0
#define KIND_SURF     1
#define KIND_LADDER   2
#define KIND_BOX      3

// Surface types in the trigger file:
//  P = visible face of the map (used for drawing, and for detection when the
//      trigger has no collision surfaces)
//  H = the engine's real collision surface for a standing player (hull 1),
//      as the polygon of centre positions where the player rests on it
//  K = the same for a crouched player (hull 3)
// Clip brushes and sloped brushes make the collision differ from what you
// see (hedge surfs on hns_floppytown), so H/K are what count when present.
#define POLY_FACE     0
#define POLY_STAND    1
#define POLY_CROUCH   2

#define TASK_DRAW     52000
#define TASK_RESPAWN  53000
#define TASK_EQUIP    54000
#define TASK_LOADPB   55000
#define TASK_LIVE     56000
#define TASK_RATES    57000
#define TASK_POLL     58000
#define TASK_MAPCHG   58100
#define TASK_ADMINS   58200
#define TASK_REPSAVE  58300
#define TASK_SPECBOT  58400
#define TASK_PUTBACK  58500
#define TASK_DUEL     58600         // + duel slot
#define TASK_DINV     58700         // + duel slot
#define TASK_DTP      58800         // + player
#define TASK_ZSPAWN   58900         // + player
#define TASK_HUBHUD   59000
#define TASK_FEED     59050         // (was 59100, the same as TASK_SPEED)
#define TASK_WATCH    59060
#define TASK_REPUP    59080
#define TASK_TRIGWEB  59070
#define TW_PER_TICK   60            // trigger surfaces written per tenth of a second
#define TW_CHUNK      13500         // characters per database row
#define WATCH_EVERY   3.0           // how often we ask whether the live page is open
#define WATCH_KEEP    30            // seconds after the last visit that the full feed keeps running
#define IDLE_FEED     3.0           // nobody watching: a light write (who is on) this often

// duels
#define MAX_DUELS     16
#define MAX_DT        20            // tricks in a "Tricks" duel
#define DS_FREE       0
#define DS_INVITE     1
#define DS_READY      2
#define DS_COUNT      3
#define DS_RUN        4
#define DM_ONE        1             // one trick, best time when the clock runs out
#define DM_SERIES     2             // several tricks, first to finish them all

// replays
#define HOOK_STILL    0.5           // seconds of standing still after a hook before tricks count
#define REC_RATE      0.0095        // record ~100 frames a second
#define REC_MAX       6000          // 60 s of frames kept per player
#define REC_CELLS     7             // time x y z pitch yaw state
#define REC_PRE       0.5           // seconds kept before the run starts
#define REC_POST      0.6           // and after the landing
#define REP_MAGIC     0x31524A54    // "TJR1"
#define STAT_MAX      3000          // per-frame run stats kept per player (~30 s)
#define REP_CHUNK     3200          // characters of replay frames per database row (for the web viewer)
#define FEED_EVERY    0.5           // live gameplay on the website: one database write this often
#define FEED_RATE     0.0155        // a position up to 60 times a second
#define FEED_MAX      150           // positions kept per player (2.4 s)
#define FEED_WINDOW   2.0           // every write carries this many seconds, so a missed write loses nothing
#define FEED_DONE     12.0          // seconds a finished trick stays on the live page
#define ST_DUCK       1
#define ST_GROUND     2
#define POLL_EVERY    3.0

#define LIVE_EVERY    10.0
#define RATES_EVERY   10.0

#define OFS_pPlayer     41
#define XO_WEAPON       4
#define OFS_iJoining    121
#define XO_PLAYER       5

new const g_kindNames[4][] = { "floor", "surf", "ladder", "box" };

// ------------------------------------------------------------- triggers
new g_trgMax;                           // highest id in use
new bool:g_trgUsed[MAX_TRG];
new g_trgName[MAX_TRG][MAX_TNAME];
new g_trgKind[MAX_TRG];

new g_polyCount;
new g_polyTrg[MAX_POLY];
new Float:g_polyN[MAX_POLY][3];
new Float:g_polyD[MAX_POLY];
new g_polyFirst[MAX_POLY];
new g_polyNum[MAX_POLY];
new g_polyAxis[MAX_POLY];               // axis dropped for 2D tests
new g_polyType[MAX_POLY];               // POLY_FACE (P), POLY_STAND (H), POLY_CROUCH (K)
new bool:g_trgHull[MAX_TRG];            // trigger has collision (H/K) surfaces
new Float:g_polyMin[MAX_POLY][3];
new Float:g_polyMax[MAX_POLY][3];
new g_vertCount;
new Float:g_vert[MAX_VERT][3];

new g_boxCount;
new g_boxTrg[MAX_BOX];
new Float:g_boxMin[MAX_BOX][3];
new Float:g_boxMax[MAX_BOX][3];

// ------------------------------------------------------------- tricks
new g_trickCount;
new g_trickDbId[MAX_TRICKS];
new g_trickName[MAX_TRICKS][MAX_TNAME];
new g_trickTier[MAX_TRICKS];
new g_trickLen[MAX_TRICKS];
new g_trickRoute[MAX_TRICKS][MAX_ROUTE];
new Float:g_trickStart[MAX_TRICKS][4];  // x y z yaw
new bool:g_trickActive[MAX_TRICKS];
new g_recMs[MAX_TRICKS];                 // #1 time on the trick (from the database)
new g_repMs[MAX_TRICKS];                 // time of the saved replay (0 = none)
new g_repName[MAX_TRICKS][32];           // who did it

// recording (ring buffer of the last REC_MAX frames per player)
new Array:g_rec[33] = { Invalid_Array, ... };
// run stats: a ring of samples (time, horizontal speed, packed keys/sync/air) per player
new Float:g_stT[33][STAT_MAX], Float:g_stV[33][STAT_MAX], g_stK[33][STAT_MAX];
new g_stHead[33], g_stCount[33], Float:g_stLast[33], Float:g_stYaw[33];
new g_recHead[33], g_recCount[33];
// live gameplay for the website
new Float:g_lvT[33][FEED_MAX], g_lvTxt[33][FEED_MAX][64], g_lvN[33], g_lvHead[33], Float:g_lvLast[33];
new g_lvTrick[33] = { -1, ... }, g_lvMs[33], Float:g_lvAt[33];
new bool:g_feedEmpty, Float:g_feedBeat;
new g_watchAge = 99999, Float:g_idleFeedAt;
new g_lineSeq, g_drawSlice, g_beamLife = 6;
new g_trgPoly[MAX_TRG], g_polyNext[MAX_POLY], bool:g_trgFace[MAX_TRG];
// trigger shapes for the website's trick creator (tj_trig_web): written a little at a time
new g_twVer, g_twStage, g_twPos, g_twChunk, g_twLen;
new bool:g_twHasFace[MAX_TRG];
new g_twBuf[TW_CHUNK + 2600];
// a replay on its way to the website
new g_upFile, g_upTrick, g_upLeft, g_upChunk, bool:g_upWant[MAX_TRICKS];
new g_feed[16384];
#define FEED_ROW      15000         // characters per live feed row (AMX Mod X sends at most 16 384)
#define FEED_ROWS     8
new Float:g_recLast[33];
new Float:g_dtPos[33][3], Float:g_dtAt[33], g_dtFlags[33], g_dtTrg[33];     // last trigger check
// a #1 run waiting for its last frames before it is saved
new g_saveTrick[33] = { -1, ... };
new g_saveMs[33];
new Float:g_saveFrom[33];

// watching a replay
new Array:g_play[33] = { Invalid_Array, ... };
new g_playTrick[33] = { -1, ... };
new g_playIdx[33];
new Float:g_playClock[33];
new Float:g_playLastTime[33];
new Float:g_playEndWait[33];
new bool:g_playThird[33];
new bool:g_playSlow[33];
new g_bot[33];                           // the replay bot each viewer watches
new bool:g_isReplayBot[33];
new bool:g_toSpec[33];
new g_specTries[33];
new g_watching;

// duels
new g_dState[MAX_DUELS], g_dP[MAX_DUELS][2], g_dMode[MAX_DUELS];
new g_dTr[MAX_DUELS][MAX_DT], g_dN[MAX_DUELS], g_dLimit[MAX_DUELS];
new Float:g_dStart[MAX_DUELS], bool:g_dReady[MAX_DUELS][2];
new g_dBest[MAX_DUELS][2], g_dStep[MAX_DUELS][2], g_dCount[MAX_DUELS];
new g_inDuel[33] = { -1, ... };
new g_dSteam[MAX_DUELS][2][32], g_dName[MAX_DUELS][2][32], Float:g_dReadyEnd[MAX_DUELS];
#define READY_SECS    60.0
// what a player is setting up before sending the challenge
new g_sMode[33], g_sTr[33][MAX_DT], g_sN[33], g_sLimit[33], g_sTier[33];
new g_hudDuel;

// /spec and /back
new bool:g_specSaved[33];

// /guns: weapons with no ammo, each at its own normal speed
new const GUN_NAME[][] = { "USP", "Glock", "Deagle", "P228", "Dual Elites", "Five-SeveN",
	"Scout", "AWP", "M4A1", "AK-47", "FAMAS", "Galil", "AUG", "SG 552", "SG 550", "G3SG1",
	"M249", "MP5", "P90", "UMP45", "MAC-10", "TMP", "M3", "XM1014" };
new const GUN_CLASS[][] = { "weapon_usp", "weapon_glock18", "weapon_deagle", "weapon_p228", "weapon_elite", "weapon_fiveseven",
	"weapon_scout", "weapon_awp", "weapon_m4a1", "weapon_ak47", "weapon_famas", "weapon_galil", "weapon_aug", "weapon_sg552", "weapon_sg550", "weapon_g3sg1",
	"weapon_m249", "weapon_mp5navy", "weapon_p90", "weapon_ump45", "weapon_mac10", "weapon_tmp", "weapon_m3", "weapon_xm1014" };
new const WeaponIdType:GUN_ID[] = { WEAPON_USP, WEAPON_GLOCK18, WEAPON_DEAGLE, WEAPON_P228, WEAPON_ELITE, WEAPON_FIVESEVEN,
	WEAPON_SCOUT, WEAPON_AWP, WEAPON_M4A1, WEAPON_AK47, WEAPON_FAMAS, WEAPON_GALIL, WEAPON_AUG, WEAPON_SG552, WEAPON_SG550, WEAPON_G3SG1,
	WEAPON_M249, WEAPON_MP5N, WEAPON_P90, WEAPON_UMP45, WEAPON_MAC10, WEAPON_TMP, WEAPON_M3, WEAPON_XM1014 };
new const GUN_SPEED[] = { 250, 250, 250, 250, 250, 250,
	260, 210, 230, 221, 240, 240, 240, 235, 210, 210,
	220, 250, 245, 250, 250, 250, 230, 240 };
#define GUN_PISTOLS 6                       // the first 6 are pistols (slot 2)
new g_gun[33][2];                         // [0] pistol, [1] primary (-1 = none, set on connect)
new Float:g_retPos[33][3], Float:g_retAng[33][3], bool:g_retDuck[33], g_retTeam[33];
new g_repDir[160];

// ------------------------------------------------------------- players
new g_cur[33];                          // trigger the player is on right now (0 = none)
new g_lastPoly[33];
new g_hTrg[33][HIST];
#define NO_TRG        -1            // history entry: stood on ground that has no trigger
#define NO_TRG_TIME   0.03          // that long on untriggered ground breaks the route (seams flicker shorter)
new Float:g_noTrgSince[33];
new bool:g_landChecked[33];      // already checked tricks for standing on the current floor trigger
new Float:g_hEnter[33][HIST];
new Float:g_hSeen[33][HIST];
new g_hHead[33];
new g_hCount[33];

new g_pbMs[33][MAX_TRICKS];
new g_selTrick[33];
new g_viewTrick[33];
new bool:g_noclip[33];

// checkpoint: exact spot, view and crouch
new bool:g_cpHave[33];
new Float:g_cpPos[33][3];
new Float:g_cpAng[33][3];
new bool:g_cpDuck[33];
new bool:g_god[33];
new bool:g_specList[33];         // /speclist HUD on
new bool:g_tjAdmin[33];          // has rights from the KAYTOS admin list
new g_hudSpec;
new bool:g_hook[33];             // +hook held and attached
new bool:g_hookAir[33];          // let go of the hook, not landed yet: tricks still don't count
new Float:g_hookPos[33][3];
new Float:g_hookStill[33];        // since when the player has stood still after a hook (0 = moving)
new g_cvHookSpeed;
new bool:g_hideKnife[33];
new bool:g_showName[33];
new bool:g_showAll[33];
new g_steam[33][35];
// Party hats: given out from the client admin (tj_hats), worn with /hat. One model, one skin per colour.
#define HAT_MODEL     "models/kaytos_partyhat2.mdl"
#define HAT_ALL       (1 << 9) - 1
new const g_hatName[][] = { "red", "yellow", "green", "blue", "purple", "white", "black", "rainbow", "gold", "unique" };
new bool:g_items;                  // inventory and worn items on (tj_items)
new bool:g_hatReady, g_hatOwned[33], g_hatWear[33] = { -1, ... }, g_hatEnt[33];
new g_cvHatOwner;
// Capes: same idea, worn on the back. Skin = colour * 3 + emblem.
#define CAPE_MODEL    "models/kaytos_cape2.mdl"
// Rainbow backpack: worn on the back instead of a cape (one back item at a time)
#define PACK_MODEL    "models/kaytos_pack3.mdl"
#define PACKU_MODEL   "models/kaytos_packu2.mdl"   // Unique Backpack (green / silver, "Cream")
#define SHELL_MODEL   "models/kaytos_shell2.mdl"   // Unique Turtle Shell (back slot, pack index 2)
#define MASK_MODEL    "models/kaytos_mask2.mdl"    // Unique Gas Mask (own face slot)
new bool:g_maskReady, g_maskOwned[33], g_maskWear[33] = { -1, ... }, g_maskEnt[33];
new bool:g_packReady, g_packOwned[33], g_packWear[33] = { -1, ... }, g_packEnt[33];
// KAYTOS USP: the normal USP with KAYTOS textures, for everyone on the server
#define USP_V_MODEL   "models/kaytos_v_usp.mdl"
#define USP_P_MODEL   "models/kaytos_p_usp.mdl"
new bool:g_uspReady;
#define CAPE_ALL      (1 << 9) - 1
new const g_capeColor[][] = { "blue", "red", "green" };
new const g_capeEmb[][] = { "knife", "nade", "jumper" };
new const g_capeEmbTitle[][] = { "Knife", "Grenade", "Jumper" };
new bool:g_capeReady, g_capeOwned[33], g_capeWear[33] = { -1, ... }, g_capeEnt[33];
new bool:g_third[33];            // third person camera (/3rd)
// speed meter (/speed): horizontal speed now, and the "pre" (speed when the last jump started)
new bool:g_speedOn[33], Float:g_pre[33], bool:g_wasGround[33], g_hudSpeed;
#define TASK_SPEED    59100
#define TASK_HINT     59200         // + player
#define TASK_AD       59300
#define TASK_SPECLIST 59400
#define TASK_ITEMS    59500
#define INV_URL       "https://kaytos.xyz/inv.html"
new g_invCode[33][33], g_invWith[33][35], g_tradeSince, g_tradeSeen[24], g_tradeSeenPos;
// drops: minutes of real play (moving or doing tricks) on this connection
#define TASK_DROPS    59600
#define TASK_WEBCHAT  59700
#define WEBCHAT_EVERY 1.5
new g_webChatLast;
#define DROP_EVERY    20          // active minutes between rolls for a regular party hat
#define DROP_CHANCE   10          // % chance at each of those rolls
#define DROP_WEEK     3           // regular hats a player can get from drops per 7 days
#define RARE_IN       10000       // 1 in 10000 per active minute = 0.01 %, rainbow and gold each
new Float:g_dropPos[33][3], bool:g_didTrick[33], g_actMin[33];
new const g_regular[][] = { "red", "yellow", "green", "blue", "purple" };
new g_camEnt[33];
#define CAM_MODEL     "models/w_usp.mdl"   // any model the game always has; the camera itself is invisible
#define CAM_BACK      110.0
#define CAM_UP        12.0

// ------------------------------------------------------------- trick creator
new bool:g_editing[33];
new g_editName[33][MAX_TNAME];
new g_editTier[33];
new g_editLen[33];
new g_editRoute[33][MAX_ROUTE];
new Float:g_editStart[33][4];
new g_pendingName[33][MAX_TNAME];
new g_pickMode[33];                     // 0 = tier for new trick, 1 = change tier

// ------------------------------------------------------------- trigger editor
new g_markTrg[33];
new g_renameTrg[33];
new bool:g_hasCorner[33];
new Float:g_corner[33][3];

// ------------------------------------------------------------- misc
new Handle:g_tuple = Empty_Handle;
new Handle:g_db = Empty_Handle;
new bool:g_mysql;
new g_map[64];
// Hub maps: several maps merged into one (data/trickjump/<map>.hub). Each merged map is a "zone":
// its tricks, times and replays keep the zone's own map name and coordinates in the database,
// and are moved by the zone's offset here. A normal map is one zone with no offset.
#define MAX_ZONES     8
#define ZONE_BASE     256           // trigger ids of zone k are k*256 + id
new g_zoneCount, g_zoneName[MAX_ZONES][64], Float:g_zoneOff[MAX_ZONES][3], Float:g_zoneSpawn[MAX_ZONES][4];
new bool:g_zonePortal[MAX_ZONES], Float:g_portalMin[MAX_ZONES][3], Float:g_portalMax[MAX_ZONES][3];
new bool:g_hub, Float:g_hubSpawn[4], Float:g_hubMin[3], Float:g_hubMax[3];
new g_mapList[600];                 // 'a','b','c' for SQL
new g_trickZone[MAX_TRICKS];
new g_tmZone[33] = { -1, ... };     // map picked in the /tricks menu (-1 = all)
new g_pZone[33] = { -1, ... };      // zone a player was last sent to (respawn there)
new Float:g_portalWait[33];
new g_trgFile[192];
new g_beam;
new g_hudName, g_hudInfo;

new cv_host, cv_user, cv_pass, cv_dbname, cv_respawn, cv_drawdist;
new cv_address, cv_settings, cv_rates, cv_fpskick;
new g_rateTry[33];
new g_fpsBad[33][2];
new bool:g_polling;
new bool:g_mapChanging;
new g_nextMap[64];
new Trie:g_tAdmins;   // [0] fps_max too high, [1] fps_override on: checks in a row

// =====================================================================
// "tj_items 1" in configs/trickjump.cfg turns the inventory and the worn models on. Read here, because
// models have to be loaded before the server runs the config. Off = nothing about items is loaded or asked.
read_items_switch()
{
	new path[160], line[128], key[32], val[16];
	get_configsdir(path, charsmax(path));
	add(path, charsmax(path), "/trickjump.cfg");
	new f = file_exists(path) ? fopen(path, "rt") : 0;
	if (!f)
		return;
	while (!feof(f))
	{
		line[0] = 0;
		fgets(f, line, charsmax(line));
		trim(line);
		if (parse(line, key, charsmax(key), val, charsmax(val)) >= 2 && equali(key, "tj_items"))
			g_items = str_to_num(val) != 0;
	}
	fclose(f);
}

public plugin_precache()
{
	read_items_switch();
	g_beam = precache_model("sprites/laserbeam.spr");
	// only when the model is installed, so a missing file can't stop the server
	precache_model(CAM_MODEL);
	if (file_exists(USP_V_MODEL) && file_exists(USP_P_MODEL))
	{
		precache_model(USP_V_MODEL);
		precache_model(USP_P_MODEL);
		g_uspReady = true;
	}
	if (g_items && file_exists(CAPE_MODEL))
	{
		precache_model(CAPE_MODEL);
		g_capeReady = true;
	}
	if (g_items && file_exists(PACK_MODEL) && file_exists(PACKU_MODEL) && file_exists(SHELL_MODEL))
	{
		precache_model(PACK_MODEL);
		precache_model(PACKU_MODEL);
		precache_model(SHELL_MODEL);
		g_packReady = true;
	}
	if (g_items && file_exists(MASK_MODEL))
	{
		precache_model(MASK_MODEL);
		g_maskReady = true;
	}
	if (g_items && file_exists(HAT_MODEL))
	{
		precache_model(HAT_MODEL);
		g_hatReady = true;
	}
}

public plugin_init()
{
	register_plugin(PLUGIN, VERSION, AUTHOR);
	register_cvar("trickjump_version", VERSION, FCVAR_SERVER | FCVAR_SPONLY);

	// Same database settings as the HNS server (configs/kaytos.cfg).
	// Empty host = a local SQLite file (nothing shows up in KAYTOS then).
	cv_host     = register_cvar("kt_sql_host", "", FCVAR_PROTECTED);
	cv_user     = register_cvar("kt_sql_user", "", FCVAR_PROTECTED);
	cv_pass     = register_cvar("kt_sql_pass", "", FCVAR_PROTECTED);
	cv_dbname   = register_cvar("kt_sql_db", "", FCVAR_PROTECTED);
	if (!cvar_exists("kt_whitelist"))
		register_cvar("kt_whitelist", "0");   // so kaytos.cfg can be copied from the HNS server as-is

	cv_respawn  = register_cvar("tj_respawn", "1");
	register_cvar("tj_items", "0");         // inventory on/off, takes effect on the next map (see read_items_switch)
	cv_drawdist = register_cvar("tj_draw_distance", "1200");
	cv_address  = register_cvar("tj_public_address", "");   // ip:port for the KAYTOS "Join" button (empty = automatic)
	cv_settings = register_cvar("tj_force_settings", "1");  // 100aa, endless rounds, rates
	cv_rates    = register_cvar("tj_check_rates", "1");     // check players' fps_max / rates
	cv_fpskick  = register_cvar("tj_fps_kick", "1");        // kick if fps_max > 101 or fps_override 1 after warnings

	register_clcmd("say", "cmd_Say");
	register_clcmd("say_team", "cmd_Say");
	register_clcmd("tj_menu", "cmd_Menu");
	register_clcmd("tj_inventory", "cmd_Inventory");
	register_clcmd("tj_speclist", "cmd_SpecList");
	register_clcmd("+hook", "cmd_HookOn");     // bind a key: bind mouse3 +hook
	register_clcmd("-hook", "cmd_HookOff");
	register_clcmd("nightvision", "cmd_Menu");   // N (CS default bind) opens the menu
	register_clcmd("tj_cp", "cmd_Cp");      // bind a key: bind f "tj_cp"
	register_clcmd("tj_3rd", "cmd_Third");
	register_clcmd("tj_speed", "cmd_Speed");
	register_clcmd("tj_invis", "cmd_Invis");
	register_clcmd("tj_gc", "cmd_Gc");      // bind a key: bind g "tj_gc"
	register_clcmd("tj_replay", "cmd_Replay");
	register_clcmd("tj_duel", "cmd_Duel");
	register_clcmd("tj_spec", "cmd_Spec");
	register_clcmd("tj_back", "cmd_Back");
	register_clcmd("tj_guns", "cmd_Guns");
	register_clcmd("tj_restart", "cmd_DuelRestart");
	register_clcmd("tj_trickname", "cmd_TrickName");
	register_clcmd("tj_trgname", "cmd_TrgName");

	register_menucmd(register_menuid("TJ Main"),    1023, "mh_Main");
	register_menucmd(register_menuid("TJ Tiers"),   1023, "mh_Tiers");
	register_menucmd(register_menuid("TJ Trick"),   1023, "mh_Trick");
	register_menucmd(register_menuid("TJ Top"),     1023, "mh_Top");
	register_menucmd(register_menuid("TJ Admin"),   1023, "mh_Admin");
	register_menucmd(register_menuid("TJ Trg"),     1023, "mh_Trg");
	register_menucmd(register_menuid("TJ Pick"),    1023, "mh_PickTier");
	register_menucmd(register_menuid("TJ Delete"),  1023, "mh_Delete");
	register_menucmd(register_menuid("TJ RepTiers"), 1023, "mh_RepTiers");
	register_menucmd(register_menuid("TJ Playing"), 1023, "mh_Playing");
	register_menucmd(register_menuid("TJ DuelMode"), 1023, "mh_DuelMode");
	register_menucmd(register_menuid("TJ DuelTiers"), 1023, "mh_DuelTiers");
	register_menucmd(register_menuid("TJ DuelTime"), 1023, "mh_DuelTime");
	register_menucmd(register_menuid("TJ DuelInvite"), 1023, "mh_DuelInvite");
	register_menucmd(register_menuid("TJ DuelReady"), 1023, "mh_DuelReady");
	register_menucmd(register_menuid("TJ DuelMenu"), 1023, "mh_DuelIn");

	register_forward(FM_PlayerPostThink, "fw_PostThink", 1);
	register_forward(FM_PlayerPreThink, "fw_SemiPre");
	register_forward(FM_PlayerPreThink, "fw_HookPre");
	register_forward(FM_PlayerPostThink, "fw_SemiPost");
	register_forward(FM_AddToFullPack, "fw_SemiPack", 1);
	register_forward(FM_StartFrame, "fw_StartFrame", 1);
	register_forward(FM_EmitSound, "fw_EmitSound");
	RegisterHam(Ham_Spawn, "player", "fw_Spawn_Post", 1);
	RegisterHam(Ham_TakeDamage, "player", "fw_TakeDamage");
	RegisterHookChain(RH_SV_StartSound, "fw_StartSound");
	RegisterHam(Ham_Killed, "player", "fw_Killed_Post", 1);
	RegisterHam(Ham_Item_Deploy, "weapon_usp", "fw_UspDeploy", 1);
	RegisterHam(Ham_Item_Deploy, "weapon_knife", "fw_KnifeDeploy_Post", 1);

	g_hudName = CreateHudSyncObj();
	g_hudInfo = CreateHudSyncObj();
	g_hudDuel = CreateHudSyncObj();

	set_task(0.5, "task_Draw", TASK_DRAW, _, _, "b");
	set_task(1.0, "task_Respawn", TASK_RESPAWN, _, _, "b");
	set_task(LIVE_EVERY, "task_Live", TASK_LIVE, _, _, "b");
	set_task(FEED_EVERY, "task_Feed", TASK_FEED, _, _, "b");
	set_task(WATCH_EVERY, "task_Watch", TASK_WATCH, _, _, "b");
	set_task(RATES_EVERY, "task_Rates", TASK_RATES, _, _, "b");
	set_task(POLL_EVERY, "task_Poll", TASK_POLL, _, _, "b");
	set_task(60.0, "task_LoadAdmins", TASK_ADMINS, _, _, "b");
	if (g_items)
	{
		set_task(8.0, "task_Items", TASK_ITEMS, _, _, "b");
		set_task(60.0, "task_Drops", TASK_DROPS, _, _, "b");
	}
	set_task(WEBCHAT_EVERY, "task_WebChat", TASK_WEBCHAT, _, _, "b");
	register_srvcmd("kt_give", "srv_Give");
	g_tradeSince = get_systime() - 5;
	g_tAdmins = TrieCreate();
}

public plugin_cfg()
{
	if (!g_hudSpec)
	{
		g_hudSpec = CreateHudSyncObj();
		set_task(1.0, "task_SpecList", TASK_SPECLIST, _, _, "b");
	}
	remove_task(TASK_AD);
	set_task(120.0, "task_Ad", TASK_AD, _, _, "b");
	if (!g_cvHookSpeed)
		g_cvHookSpeed = register_cvar("tj_hook_speed", "1800");
	server_cmd("sv_alltalk 1");      // voice: everyone hears everyone
	if (!g_hudSpeed)
	{
		g_hudSpeed = CreateHudSyncObj();
		set_task(0.1, "task_Speed", TASK_SPEED, _, _, "b");
	}
	if (!g_cvHatOwner)
		g_cvHatOwner = register_cvar("tj_hat_owner", "STEAM_0:0:18819991");     // gets every colour
	new cfgdir[128], cfg[160];
	get_configsdir(cfgdir, charsmax(cfgdir));
	formatex(cfg, charsmax(cfg), "%s/kaytos.cfg", cfgdir);
	if (file_exists(cfg))
		server_cmd("exec %s", cfg);
	formatex(cfg, charsmax(cfg), "%s/trickjump.cfg", cfgdir);
	if (file_exists(cfg))
		server_cmd("exec %s", cfg);
	server_exec();

	force_settings();

	get_mapname(g_map, charsmax(g_map));
	strtolower(g_map);

	new dir[128];
	get_datadir(dir, charsmax(dir));
	formatex(g_trgFile, charsmax(g_trgFile), "%s/trickjump/%s.triggers", dir, g_map);

	load_zones(dir);
	load_triggers();
	db_init();
	load_tricks();
	load_replays();
	set_task(8.0, "task_TrigWebStart", TASK_TRIGWEB);

	// replay bots left over from the last map
	new bname[32];
	for (new id = 1; id <= 32; id++)
	{
		if (!is_user_connected(id) || !is_user_bot(id))
			continue;
		get_user_name(id, bname, charsmax(bname));
		if (equal(bname, "[Replay]", 8))
			server_cmd("kick #%d", get_user_userid(id));
	}
	report_maps();
	task_LoadAdmins();
	if (g_hub)
		set_task(1.0, "task_HubHud", TASK_HUBHUD, _, _, "b");
	set_task(3.0, "task_Live");
}

// ---------------------------------------------------------------------
// Server settings: 100 airaccelerate, endless rounds (ReGameDLL), rates
// ---------------------------------------------------------------------
set_if(const name[], const value[])
{
	if (cvar_exists(name))
		set_cvar_string(name, value);
}

force_settings()
{
	if (!get_pcvar_num(cv_settings))
		return;

	set_if("sv_airaccelerate", "100");
	set_if("sv_minrate", "100000");
	set_if("sv_maxrate", "100000");
	set_if("sv_minupdaterate", "102");
	set_if("sv_maxupdaterate", "102");

	// rounds never end until an admin changes the map
	set_if("mp_timelimit", "0");
	set_if("mp_maxrounds", "0");
	set_if("mp_winlimit", "0");
	set_if("mp_freezetime", "0");
	set_if("mp_autoteambalance", "0");
	set_if("mp_limitteams", "0");
	set_if("mp_friendlyfire", "0");
	set_if("allow_spectators", "1");      // watching a replay = spectating its bot
	set_if("mp_forcecamera", "0");

	if (cvar_exists("mp_round_infinite"))
	{
		set_if("mp_round_infinite", "1");
		set_if("mp_roundtime", "0");
		set_if("mp_forcerespawn", "1");
		set_if("mp_auto_join_team", "1");
		set_if("humans_join_team", "CT");
	}
	else
	{
		set_if("mp_roundtime", "9");
		log_amx("[TJ] ReGameDLL not found - rounds can't be endless. Copy dlls/cs.so from the HNS server.");
	}
}

// ---------------------------------------------------------------------
// Client fps / rates: fps_max 100 (hard lock), fps_override 0,
// cl_updaterate 102, cl_cmdrate 128, rate 100000
// ---------------------------------------------------------------------
public task_Rates()
{
	if (!get_pcvar_num(cv_rates))
		return;
	for (new id = 1; id <= 32; id++)
	{
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id))
			continue;
		query_client_cvar(id, "fps_max", "cvar_Result");
		query_client_cvar(id, "fps_override", "cvar_Result");
		query_client_cvar(id, "cl_updaterate", "cvar_Result");
		query_client_cvar(id, "cl_cmdrate", "cvar_Result");
		query_client_cvar(id, "rate", "cvar_Result");
	}
}

public cvar_Result(id, const cvar[], const value[])
{
	if (!is_user_connected(id) || equal(value, "Bad CVAR request"))
		return;

	new Float:v = str_to_float(value);
	if (equal(cvar, "fps_max"))
	{
		if (v > 101.0)
			fps_problem(id, 0, "fps_max 100");
		else
			g_fpsBad[id][0] = 0;
	}
	else if (equal(cvar, "fps_override"))
	{
		if (v != 0.0)
			fps_problem(id, 1, "fps_override 0");
		else
			g_fpsBad[id][1] = 0;
	}
	else if (equal(cvar, "cl_updaterate"))
	{
		if (floatround(v) != 102 && g_rateTry[id] < 9)
		{
			g_rateTry[id]++;
			client_cmd(id, "cl_updaterate 102");
		}
	}
	else if (equal(cvar, "cl_cmdrate"))
	{
		if (floatround(v) != 128 && g_rateTry[id] < 9)
		{
			g_rateTry[id]++;
			client_cmd(id, "cl_cmdrate 128");
		}
	}
	else if (equal(cvar, "rate"))
	{
		if (floatround(v) != 100000 && g_rateTry[id] < 9)
		{
			g_rateTry[id]++;
			client_cmd(id, "rate 100000");
		}
	}
}

fps_problem(id, which, const fix[])
{
	client_cmd(id, fix);
	g_fpsBad[id][which]++;
	if (g_fpsBad[id][which] >= 3 && get_pcvar_num(cv_fpskick))
	{
		server_cmd("kick #%d ^"FPS is locked to 100: type fps_max 100 and fps_override 0 in console^"", get_user_userid(id));
		return;
	}
	client_print(id, print_center, "FPS is locked to 100 - type in console: fps_max 100 ; fps_override 0");
	client_print_color(id, print_team_red, "^4[TJ]^1 This server is locked to ^3100 FPS^1. Type in console: ^4fps_max 100^1 and ^4fps_override 0");
}

// ---------------------------------------------------------------------
// Live status for the KAYTOS client
// ---------------------------------------------------------------------
public task_Live()
{
	if (g_tuple == Empty_Handle)
		return;

	new host[64], ehost[140], addr[64], query[512], t = get_systime();
	get_cvar_string("hostname", host, charsmax(host));
	sql_escape(host, ehost, charsmax(ehost));
	get_pcvar_string(cv_address, addr, charsmax(addr));
	if (!addr[0])
		get_cvar_string("net_address", addr, charsmax(addr));

	new players = 0;
	for (new id = 1; id <= 32; id++)
		if (is_user_connected(id) && !is_user_bot(id) && !is_user_hltv(id)) players++;

	formatex(query, charsmax(query), "REPLACE INTO tj_live (id, updated, hostname, map, players, max_players, address) VALUES (1, %d, '%s', '%s', %d, %d, '%s')",
		t, ehost, g_map, players, get_maxplayers(), addr);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", query);

	new name[32], ename[72], espot[72];
	for (new id = 1; id <= 32; id++)
	{
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id) || !g_steam[id][0])
			continue;
		get_user_name(id, name, charsmax(name));
		sql_escape(name, ename, charsmax(ename));
		sql_escape(g_cur[id] ? g_trgName[g_cur[id]] : "", espot, charsmax(espot));
		formatex(query, charsmax(query), "REPLACE INTO tj_live_players (steamid, name, spot, updated) VALUES ('%s', '%s', '%s', %d)", g_steam[id], ename, espot, t);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
	}
	formatex(query, charsmax(query), "DELETE FROM tj_live_players WHERE updated < %d", t - 300);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
}

// ---------------------------------------------------------------------
// KAYTOS admin page: map list, map change commands, Trick Jump admins
// ---------------------------------------------------------------------
bool:safe_map_name(const name[])
{
	if (!name[0])
		return false;
	for (new i = 0; name[i]; i++)
	{
		new c = name[i];
		if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.'))
			return false;
	}
	return true;
}

// Tells KAYTOS which maps this server has (and which have triggers).
report_maps()
{
	if (g_tuple == Empty_Handle)
		return;

	new t = get_systime(), query[1536], len, name[64], n, datadir[128], trg[192];
	get_datadir(datadir, charsmax(datadir));

	new h = open_dir("maps", name, charsmax(name));
	if (!h)
		return;

	len = formatex(query, charsmax(query), "REPLACE INTO tj_maps (name, triggers, updated) VALUES ");
	do
	{
		new l = strlen(name);
		if (l > 4 && equali(name[l - 4], ".bsp"))
		{
			name[l - 4] = 0;
			strtolower(name);
			if (safe_map_name(name) && strlen(name) < 60)
			{
				formatex(trg, charsmax(trg), "%s/trickjump/%s.triggers", datadir, name);
				new has = file_exists(trg);
				formatex(trg, charsmax(trg), "%s/trickjump/%s.hub", datadir, name);
				if (file_exists(trg)) has = 1;
				len += formatex(query[len], charsmax(query) - len, "%s('%s', %d, %d)", n ? ", " : "", name, has ? 1 : 0, t);
				if (++n >= 15)
				{
					SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
					len = formatex(query, charsmax(query), "REPLACE INTO tj_maps (name, triggers, updated) VALUES ");
					n = 0;
				}
			}
		}
	}
	while (next_file(h, name, charsmax(name)));
	close_dir(h);

	if (n)
		SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
	formatex(query, charsmax(query), "DELETE FROM tj_maps WHERE updated < %d", t);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
}

public task_Poll()
{
	if (g_tuple == Empty_Handle || g_polling || g_mapChanging)
		return;
	g_polling = true;
	// trick changes for another map wait until that map is played
	new q[512];
	formatex(q, charsmax(q), "SELECT id, action, arg, created FROM tj_commands WHERE status = 'pending' AND (action NOT IN ('trick_del', 'replay_del', 'times', 'trick_add') OR arg IN (SELECT CAST(id AS CHAR) FROM tj_tricks WHERE map IN (%s))) ORDER BY id LIMIT 5", g_mapList);
	SQL_ThreadQuery(g_tuple, "sql_Poll", q);
}

public sql_Poll(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	g_polling = false;
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] SQL error: %s", error);
		return;
	}

	new t = get_systime(), action[16], arg[64], msg[128];
	while (SQL_MoreResults(query))
	{
		new cid = SQL_ReadResult(query, 0);
		SQL_ReadResult(query, 1, action, charsmax(action));
		SQL_ReadResult(query, 2, arg, charsmax(arg));
		new created = SQL_ReadResult(query, 3);

		if (equal(action, "trick_del") || equal(action, "replay_del") || equal(action, "times"))
		{
			// from the KAYTOS admin page; never too old - the change is already in the database
			new tr = trick_by_dbid(str_to_num(arg));
			if (tr < 0)
				finish_command(cid, "done", "Trick is not loaded");
			else if (equal(action, "trick_del"))
			{
				drop_trick(tr);
				formatex(msg, charsmax(msg), "Removed %s", g_trickName[tr]);
				finish_command(cid, "done", msg);
			}
			else if (equal(action, "replay_del"))
			{
				delete_replay(tr);
				formatex(msg, charsmax(msg), "Replay of %s removed", g_trickName[tr]);
				finish_command(cid, "done", msg);
			}
			else
			{
				reload_times(tr);
				formatex(msg, charsmax(msg), "Times of %s reloaded", g_trickName[tr]);
				finish_command(cid, "done", msg);
			}
		}
		else if (equal(action, "trick_add"))
		{
			// made on the website's trick creator: load it from the database
			new q[256], d[1];
			d[0] = cid;
			formatex(q, charsmax(q), "SELECT id, name, tier, route, start_x, start_y, start_z, start_yaw, map, creator_name FROM tj_tricks WHERE id = %d AND deleted = 0", str_to_num(arg));
			SQL_ThreadQuery(g_tuple, "sql_TrickAdd", q, d, 1);
		}
		else if (t - created > 120)
			finish_command(cid, "expired", "Too old - the server was offline");
		else if (equal(action, "map"))
		{
			strtolower(arg);
			if (g_mapChanging)
				finish_command(cid, "failed", "A map change is already running");
			else if (!safe_map_name(arg) || !is_map_valid(arg))
				finish_command(cid, "failed", "That map is not on the server");
			else
			{
				formatex(msg, charsmax(msg), "Changing to %s", arg);
				finish_command(cid, "done", msg);
				copy(g_nextMap, charsmax(g_nextMap), arg);
				g_mapChanging = true;
				client_print_color(0, print_team_default, "^4[TJ]^1 Map changes to ^4%s^1 in 3 seconds.", arg);
				log_amx("[TJ] KAYTOS admin page: changing map to %s", arg);
				set_task(3.0, "task_ChangeMap", TASK_MAPCHG);
			}
		}
		else
			finish_command(cid, "failed", "Unknown command");
		SQL_NextRow(query);
	}
}

public sql_TrickAdd(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	new cid = data[0];
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] SQL error: %s", error);
		finish_command(cid, "failed", "Database error");
		return;
	}
	if (!SQL_NumResults(query))
	{
		finish_command(cid, "failed", "Trick not found");
		return;
	}
	new dbid = SQL_ReadResult(query, 0);
	if (trick_by_dbid(dbid) >= 0)
	{
		finish_command(cid, "done", "Already loaded");
		return;
	}
	if (g_trickCount >= MAX_TRICKS)
	{
		finish_command(cid, "failed", "Too many tricks on this map");
		return;
	}
	new zname[64];
	SQL_ReadResult(query, 8, zname, charsmax(zname));
	new z = zone_by_name(zname);
	if (z < 0)
	{
		finish_command(cid, "failed", "That map is not part of this server's map");
		return;
	}
	new t = g_trickCount++;
	g_trickDbId[t] = dbid;
	SQL_ReadResult(query, 1, g_trickName[t], charsmax(g_trickName[]));
	g_trickTier[t] = clamp(SQL_ReadResult(query, 2), 1, MAX_TIERS);
	new route[256], num[12], Float:f;
	SQL_ReadResult(query, 3, route, charsmax(route));
	for (new k = 0; k < 4; k++)
	{
		SQL_ReadResult(query, 4 + k, f);
		g_trickStart[t][k] = f;
	}
	g_trickZone[t] = z;
	for (new k = 0; k < 3; k++)
		g_trickStart[t][k] += g_zoneOff[z][k];
	new base = g_hub ? z * ZONE_BASE : 0;
	g_trickLen[t] = 0;
	new j = 0;
	for (new i = 0; ; i++)
	{
		if (route[i] == ',' || !route[i])
		{
			num[j] = 0;
			if (j && g_trickLen[t] < MAX_ROUTE)
				g_trickRoute[t][g_trickLen[t]++] = str_to_num(num) + base;
			j = 0;
			if (!route[i])
				break;
		}
		else if (j < charsmax(num))
			num[j++] = route[i];
	}
	g_recMs[t] = 0;
	for (new i = 1; i <= 32; i++)
		g_pbMs[i][t] = 0;
	g_trickActive[t] = route_valid(t);
	if (!g_trickActive[t])
	{
		finish_command(cid, "failed", "The route uses a trigger this server does not have");
		return;
	}
	new by[64], names[1024];
	SQL_ReadResult(query, 9, by, charsmax(by));
	route_names(g_trickRoute[t], g_trickLen[t], names, charsmax(names));
	client_print_color(0, print_team_default, "^4[TJ]^1 New trick ^4%s^1 (Tier %d) by ^3%s^1 (made on kaytos.xyz): %s", g_trickName[t], g_trickTier[t], by, names);
	log_amx("[TJ] Website: %s added trick %s (tier %d, id %d)", by, g_trickName[t], g_trickTier[t], dbid);
	new msg[128];
	formatex(msg, charsmax(msg), "Added %s", g_trickName[t]);
	finish_command(cid, "done", msg);
}

// ---------------------------------------------------------------------
// Trigger shapes for the website's trick creator. Written in hub (world)
// coordinates after the map has loaded, a few hundred surfaces per tick:
//   Z <name> <offset x y z>         one per map inside the hub
//   T <id> <kind> <name>            id is the server's id (zone * 256 + id on a hub)
//   F <id> <n> x y z ...            a face to draw (standing surfaces for triggers with no face)
//   B <id> minx miny minz maxx maxy maxz
// Rows of tj_trig_web share a version; tj_trig_web_meta says which version is complete.
// ---------------------------------------------------------------------
public task_TrigWebStart()
{
	if (g_tuple == Empty_Handle || !g_mysql)
		return;
	for (new i = 0; i < MAX_TRG; i++)
		g_twHasFace[i] = false;
	for (new p = 0; p < g_polyCount; p++)
		if (g_polyType[p] == POLY_FACE)
			g_twHasFace[g_polyTrg[p]] = true;
	g_twVer = get_systime();
	g_twStage = 0;
	g_twPos = 0;
	g_twChunk = 0;
	g_twLen = 0;
	g_twBuf[0] = 0;
	set_task(0.1, "task_TrigWeb", TASK_TRIGWEB, _, _, "b");
}

tw_line(const line[])
{
	new esc[2600];
	sql_escape(line, esc, charsmax(esc));
	if (g_twLen + strlen(esc) + 2 > TW_CHUNK)
		tw_flush();
	g_twLen += formatex(g_twBuf[g_twLen], charsmax(g_twBuf) - g_twLen, "%s%s", g_twLen ? "^n" : "", esc);
}

tw_flush()
{
	if (!g_twLen)
		return;
	static q[TW_CHUNK + 2700];
	formatex(q, charsmax(q), "INSERT INTO tj_trig_web (ver, chunk, data) VALUES (%d, %d, '%s')", g_twVer, g_twChunk++, g_twBuf);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	g_twLen = 0;
	g_twBuf[0] = 0;
}

public task_TrigWeb()
{
	new line[2400], len;
	if (g_twStage == 0)
	{
		for (new z = 0; z < g_zoneCount; z++)
		{
			formatex(line, charsmax(line), "Z %s %.1f %.1f %.1f", g_zoneName[z], g_zoneOff[z][0], g_zoneOff[z][1], g_zoneOff[z][2]);
			tw_line(line);
		}
		for (new id = 1; id <= g_trgMax; id++)
		{
			if (!g_trgUsed[id])
				continue;
			formatex(line, charsmax(line), "T %d %d %s", id, g_trgKind[id], g_trgName[id]);
			tw_line(line);
		}
		g_twStage = 1;
		return;
	}
	if (g_twStage == 1)
	{
		new last = min(g_twPos + TW_PER_TICK, g_polyCount);
		for (new p = g_twPos; p < last; p++)
		{
			new id = g_polyTrg[p];
			if (g_polyType[p] == POLY_CROUCH || (g_polyType[p] == POLY_STAND && g_twHasFace[id]))
				continue;
			// standing surfaces sit at the player's centre height: drawn at the feet
			new Float:dz = (g_polyType[p] == POLY_STAND) ? -35.0 : 0.0;
			new nv = min(g_polyNum[p], 40);
			len = formatex(line, charsmax(line), "F %d %d", id, nv);
			for (new v = 0; v < nv; v++)
			{
				new vi = g_polyFirst[p] + v;
				len += formatex(line[len], charsmax(line) - len, " %.0f %.0f %.0f", g_vert[vi][0], g_vert[vi][1], g_vert[vi][2] + dz);
			}
			tw_line(line);
		}
		g_twPos = last;
		if (g_twPos >= g_polyCount)
			g_twStage = 2;
		return;
	}
	for (new b = 0; b < g_boxCount; b++)
	{
		formatex(line, charsmax(line), "B %d %.0f %.0f %.0f %.0f %.0f %.0f", g_boxTrg[b], g_boxMin[b][0], g_boxMin[b][1], g_boxMin[b][2], g_boxMax[b][0], g_boxMax[b][1], g_boxMax[b][2]);
		tw_line(line);
	}
	tw_flush();
	remove_task(TASK_TRIGWEB);
	new q[300];
	formatex(q, charsmax(q), "REPLACE INTO tj_trig_web_meta (id, ver, chunks, map, updated) VALUES (1, %d, %d, '%s', %d)", g_twVer, g_twChunk, g_map, get_systime());
	SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	formatex(q, charsmax(q), "DELETE FROM tj_trig_web WHERE ver <> %d", g_twVer);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	log_amx("[TJ] Trigger shapes for the website: %d rows", g_twChunk);
}

finish_command(cid, const status[], const result[])
{
	new eres[300], query[512];
	sql_escape(result, eres, charsmax(eres));
	formatex(query, charsmax(query), "UPDATE tj_commands SET status = '%s', result = '%s', done_at = %d WHERE id = %d AND status = 'pending'", status, eres, get_systime(), cid);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
}

public task_ChangeMap()
{
	server_cmd("changelevel %s", g_nextMap);
}

// Trick Jump admins from the KAYTOS admin page: role 1 = TAdmin (flag m), 2 = full admin
public task_LoadAdmins()
{
	if (g_tuple == Empty_Handle)
		return;
	SQL_ThreadQuery(g_tuple, "sql_LoadAdmins", "SELECT steamid, role FROM tj_admins");
}

public sql_LoadAdmins(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] SQL error: %s", error);
		return;
	}
	TrieClear(g_tAdmins);
	new steam[35];
	while (SQL_MoreResults(query))
	{
		SQL_ReadResult(query, 0, steam, charsmax(steam));
		TrieSetCell(g_tAdmins, steam, SQL_ReadResult(query, 1));
		SQL_NextRow(query);
	}
	// someone removed on the admin page while online: reload users.ini (resets
	// everyone's flags to their normal admin rights), then give the TJ rights again
	new bool:removed;
	for (new id = 1; id <= 32; id++)
		if (g_tjAdmin[id] && is_user_connected(id) && !TrieKeyExists(g_tAdmins, g_steam[id]))
		{
			g_tjAdmin[id] = false;
			removed = true;
			client_print_color(id, print_team_default, "^4[TJ]^1 Your Trick Jump admin rights were removed.");
		}
	if (removed)
	{
		server_cmd("amx_reloadadmins");
		server_exec();
	}
	for (new id = 1; id <= 32; id++)
		if (is_user_connected(id))
			apply_admin(id);
}

apply_admin(id)
{
	if (!g_steam[id][0])
		return;
	new role;
	if (!TrieGetCell(g_tAdmins, g_steam[id], role))
		return;
	g_tjAdmin[id] = true;
	if (role == 2)
		set_user_flags(id, read_flags("abcdefghijklmnopqrstu"));
	else
		set_user_flags(id, TADMIN_FLAG);
}

// tj_players always; kt_players too on MySQL so the player gets a KAYTOS profile
save_player(id)
{
	if (g_tuple == Empty_Handle || !g_steam[id][0])
		return;
	new name[32], ename[72], query[512], t = get_systime();
	get_user_name(id, name, charsmax(name));
	sql_escape(name, ename, charsmax(ename));
	if (g_mysql)
	{
		formatex(query, charsmax(query), "INSERT INTO tj_players (steamid, name, first_seen, last_seen) VALUES ('%s', '%s', %d, %d) ON DUPLICATE KEY UPDATE name = VALUES(name), last_seen = VALUES(last_seen)", g_steam[id], ename, t, t);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
		formatex(query, charsmax(query), "INSERT INTO kt_players (steamid, name, first_seen, last_seen) VALUES ('%s', '%s', %d, %d) ON DUPLICATE KEY UPDATE name = VALUES(name), last_seen = VALUES(last_seen)", g_steam[id], ename, t, t);
		SQL_ThreadQuery(g_tuple, "sql_Quiet", query);
	}
	else
	{
		formatex(query, charsmax(query), "INSERT OR IGNORE INTO tj_players (steamid, name, first_seen, last_seen) VALUES ('%s', '%s', %d, %d)", g_steam[id], ename, t, t);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
		formatex(query, charsmax(query), "UPDATE tj_players SET name = '%s', last_seen = %d WHERE steamid = '%s'", ename, t, g_steam[id]);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
	}
}

public sql_Quiet(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	// kt_players is made by the KAYTOS service; if it isn't there yet, skip quietly
}


public plugin_end()
{
	if (g_upFile)
		fclose(g_upFile);
	// map change while watching: back into a team on the next map, bots out
	for (new id = 1; id <= 32; id++)
	{
		if (g_playTrick[id] >= 0 && is_user_connected(id) && get_member(id, m_iTeam) == TEAM_SPECTATOR)
			rg_set_user_team(id, g_retTeam[id], MODEL_AUTO);
		if (g_isReplayBot[id] && is_user_connected(id))
			server_cmd("kick #%d", get_user_userid(id));
	}
	if (g_db != Empty_Handle)
		SQL_FreeHandle(g_db);
	if (g_tuple != Empty_Handle)
		SQL_FreeHandle(g_tuple);
}

// =====================================================================
// Trigger file
// =====================================================================
next_tok(const s[], &pos, out[], len)
{
	while (s[pos] == ' ' || s[pos] == '^t')
		pos++;
	new j = 0;
	while (s[pos] && s[pos] != ' ' && s[pos] != '^t' && s[pos] != '^n' && s[pos] != '^r')
	{
		if (j < len)
			out[j++] = s[pos];
		pos++;
	}
	out[j] = 0;
	return j;
}

Float:next_float(const s[], &pos)
{
	new tok[32];
	next_tok(s, pos, tok, charsmax(tok));
	return str_to_float(tok);
}

next_int(const s[], &pos)
{
	new tok[32];
	next_tok(s, pos, tok, charsmax(tok));
	return str_to_num(tok);
}

load_triggers()
{
	g_trgMax = 0;
	g_polyCount = 0;
	g_vertCount = 0;
	g_boxCount = 0;
	for (new i = 0; i < MAX_TRG; i++)
	{
		g_trgUsed[i] = false;
		g_trgHull[i] = false;
	}

	new dir[128];
	get_datadir(dir, charsmax(dir));
	for (new z = 0; z < g_zoneCount; z++)
	{
		new file[192];
		if (g_hub)
			formatex(file, charsmax(file), "%s/trickjump/%s.triggers", dir, g_zoneName[z]);
		else
			copy(file, charsmax(file), g_trgFile);
		load_trigger_file(file, z);
	}

	new n;
	for (new i = 1; i <= g_trgMax; i++)
		if (g_trgUsed[i]) n++;
	build_grid();
	log_amx("[TJ] Loaded %d triggers (%d surfaces, %d boxes) for %s", n, g_polyCount, g_boxCount, g_map);
}

load_trigger_file(const file[], z)
{
	if (!file_exists(file))
	{
		log_amx("[TJ] No trigger file for %s (%s). Only box triggers made in game will work.", g_zoneName[z], file);
		return;
	}
	new f = fopen(file, "rt");
	if (!f)
		return;
	new base = g_hub ? z * ZONE_BASE : 0;
	new Float:o[3];
	o[0] = g_zoneOff[z][0]; o[1] = g_zoneOff[z][1]; o[2] = g_zoneOff[z][2];

	new line[2048], tok[64], pos;
	while (!feof(f))
	{
		line[0] = 0;
		fgets(f, line, charsmax(line));
		trim(line);
		if (!line[0] || line[0] == ';')
			continue;

		pos = 0;
		next_tok(line, pos, tok, charsmax(tok));

		if (equal(tok, "T"))
		{
			new id = next_int(line, pos);
			new kind = next_int(line, pos);
			if (id < 1 || id >= ZONE_BASE && g_hub)
				continue;
			id += base;
			if (id >= MAX_TRG)
				continue;
			next_tok(line, pos, g_trgName[id], charsmax(g_trgName[]));
			g_trgKind[id] = clamp(kind, 0, 3);
			g_trgUsed[id] = true;
			if (id > g_trgMax)
				g_trgMax = id;
		}
		else if (equal(tok, "P") || equal(tok, "H") || equal(tok, "K"))
		{
			new ptype = equal(tok, "H") ? POLY_STAND : (equal(tok, "K") ? POLY_CROUCH : POLY_FACE);
			new id = next_int(line, pos) + base;
			if (id < 1 || id >= MAX_TRG || g_polyCount >= MAX_POLY)
				continue;
			new p = g_polyCount;
			for (new k = 0; k < 3; k++)
				g_polyN[p][k] = next_float(line, pos);
			g_polyD[p] = next_float(line, pos) + g_polyN[p][0] * o[0] + g_polyN[p][1] * o[1] + g_polyN[p][2] * o[2];
			new nv = next_int(line, pos);
			if (nv < 3 || g_vertCount + nv > MAX_VERT)
				continue;
			g_polyFirst[p] = g_vertCount;
			g_polyNum[p] = nv;
			for (new v = 0; v < nv; v++)
				for (new k = 0; k < 3; k++)
					g_vert[g_vertCount + v][k] = next_float(line, pos) + o[k];
			g_vertCount += nv;
			g_polyTrg[p] = id;
			g_polyType[p] = ptype;
			if (ptype != POLY_FACE)
				g_trgHull[id] = true;
			finish_poly(p);
			g_polyCount++;
		}
		else if (equal(tok, "B"))
		{
			new id = next_int(line, pos) + base;
			if (id < 1 || id >= MAX_TRG || g_boxCount >= MAX_BOX)
				continue;
			new b = g_boxCount++;
			g_boxTrg[b] = id;
			for (new k = 0; k < 3; k++)
				g_boxMin[b][k] = next_float(line, pos) + o[k];
			for (new k = 0; k < 3; k++)
				g_boxMax[b][k] = next_float(line, pos) + o[k];
		}
	}
	fclose(f);
}

// ---------------------------------------------------------------------
// Party hats
// ---------------------------------------------------------------------
public cmd_Speed(id)
{
	toggle_speed(id);
	return PLUGIN_HANDLED;
}

toggle_speed(id)
{
	g_speedOn[id] = !g_speedOn[id];
	if (!g_speedOn[id])
		ClearSyncHud(id, g_hudSpeed);
	client_print_color(id, print_team_default, "^4[TJ]^1 Speed meter %s. ^4/speed^1 to toggle (bind a key: ^4bind n tj_speed^1).", g_speedOn[id] ? "^4ON^1" : "^3OFF^1");
}

public task_Speed()
{
	for (new id = 1; id <= 32; id++)
	{
		if (!g_speedOn[id] || !is_user_connected(id))
			continue;
		// spectators see the player they watch
		new who = id;
		if (!is_user_alive(id))
		{
			who = pev(id, pev_iuser2);
			if (who < 1 || who > 32 || !is_user_alive(who))
				continue;
		}
		new Float:v[3];
		pev(who, pev_velocity, v);
		new speed = floatround(floatsqroot(v[0] * v[0] + v[1] * v[1]));
		set_hudmessage(90, 230, 250, -1.0, 0.72, 0, 0.0, 0.2, 0.0, 0.05, -1);
		if (g_pre[who] > 0.0)
			ShowSyncHudMsg(id, g_hudSpeed, "%d u/s^nPre: %d", speed, floatround(g_pre[who]));
		else
			ShowSyncHudMsg(id, g_hudSpeed, "%d u/s", speed);
	}
}

public cmd_Third(id)
{
	toggle_third(id);
	return PLUGIN_HANDLED;
}

// our own camera entity (the engine module's set_view needs a model that this server doesn't load)
cam_on(id)
{
	if (!is_user_alive(id))
		return;
	new ent = g_camEnt[id];
	if (!ent || !pev_valid(ent))
	{
		ent = engfunc(EngFunc_CreateNamedEntity, engfunc(EngFunc_AllocString, "info_target"));
		if (!pev_valid(ent))
			return;
		set_pev(ent, pev_classname, "tj_cam");
		engfunc(EngFunc_SetModel, ent, CAM_MODEL);
		engfunc(EngFunc_SetSize, ent, Float:{0.0, 0.0, 0.0}, Float:{0.0, 0.0, 0.0});
		set_pev(ent, pev_movetype, MOVETYPE_NOCLIP);
		set_pev(ent, pev_solid, SOLID_NOT);
		set_pev(ent, pev_rendermode, kRenderTransAlpha);
		set_pev(ent, pev_renderamt, 0.0);
		set_pev(ent, pev_owner, id);
		g_camEnt[id] = ent;
		cos_set(ent, -id);
	}
	cam_update(id);
	engfunc(EngFunc_SetView, id, ent);
}

cam_off(id)
{
	if (is_user_connected(id))
		engfunc(EngFunc_SetView, id, id);
	if (g_camEnt[id] && pev_valid(g_camEnt[id]))
	{
		cos_free(g_camEnt[id]);
		engfunc(EngFunc_RemoveEntity, g_camEnt[id]);
	}
	g_camEnt[id] = 0;
}

// behind the player along the view, stopped by walls
cam_update(id)
{
	new ent = g_camEnt[id];
	if (!ent || !pev_valid(ent))
		return;
	new Float:eye[3], Float:ofs[3], Float:ang[3], Float:fwd[3], Float:dest[3], Float:end[3];
	pev(id, pev_origin, eye);
	pev(id, pev_view_ofs, ofs);
	eye[0] += ofs[0]; eye[1] += ofs[1]; eye[2] += ofs[2] + CAM_UP;
	pev(id, pev_v_angle, ang);
	angle_vector(ang, ANGLEVECTOR_FORWARD, fwd);
	for (new k = 0; k < 3; k++)
		dest[k] = eye[k] - fwd[k] * CAM_BACK;
	new tr = create_tr2();
	engfunc(EngFunc_TraceLine, eye, dest, IGNORE_MONSTERS, id, tr);
	new Float:frac;
	get_tr2(tr, TR_flFraction, frac);
	free_tr2(tr);
	frac = floatmax(0.0, frac - 0.08);       // keep a little off the wall
	for (new k = 0; k < 3; k++)
		end[k] = eye[k] - fwd[k] * CAM_BACK * frac;
	engfunc(EngFunc_SetOrigin, ent, end);
	set_pev(ent, pev_angles, ang);
	set_pev(ent, pev_v_angle, ang);
}

toggle_third(id)
{
	g_third[id] = !g_third[id];
	if (g_third[id] && is_user_alive(id))
		cam_on(id);
	else if (!g_third[id])
		cam_off(id);
	client_print_color(id, print_team_default, "^4[TJ]^1 Third person %s. ^4/3rd^1 to switch back (bind a key: ^4bind v tj_3rd^1).", g_third[id] ? "on" : "off");
}

hat_index(const name[])
{
	for (new c = 0; c < sizeof(g_hatName); c++)
		if (equali(g_hatName[c], name))
			return c;
	return -1;
}

hat_load(id)
{
	g_hatOwned[id] = 0;
	g_hatWear[id] = -1;
	new owner[35];
	get_pcvar_string(g_cvHatOwner, owner, charsmax(owner));
	g_capeOwned[id] = 0;
	g_capeWear[id] = -1;
	g_packOwned[id] = 0;
	g_packWear[id] = -1;
	g_maskOwned[id] = 0;
	g_maskWear[id] = -1;
	if (!g_items || g_tuple == Empty_Handle || !g_mysql)
		return;
	new q[200], data[2];
	data[0] = id;
	data[1] = get_user_userid(id);
	formatex(q, charsmax(q), "SELECT kind, variant, equipped FROM kt_items WHERE owner='%s'", g_steam[id]);
	SQL_ThreadQuery(g_tuple, "sql_LoadHats", q, data, sizeof(data));
}

// kt_items row -> hat index (kind 0) or cape index (kind 1), -1 if unknown
item_index(const kind[], const variant[], &isCape)
{
	if (equali(kind, "pack"))
	{
		isCape = 2;
		return equali(variant, "rainbow") ? 0 : equali(variant, "unique") ? 1 : equali(variant, "shell") ? 2 : -1;
	}
	if (equali(kind, "mask"))
	{
		isCape = 3;
		return equali(variant, "gas") ? 0 : -1;
	}
	isCape = equali(kind, "cape");
	if (isCape)
	{
		new n[32];
		formatex(n, charsmax(n), "cape-%s", variant);
		return cape_index(n);
	}
	return equali(kind, "hat") ? hat_index(variant) : -1;
}

public sql_LoadHats(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	new id = data[0];
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] Loading hats failed: %s", error);
		return;
	}
	if (!is_user_connected(id) || get_user_userid(id) != data[1])
		return;
	new kind[16], variant[32], worn = -1, capeWorn = -1, packWorn = -1, maskWorn = -1, isCape;
	while (SQL_MoreResults(query))
	{
		SQL_ReadResult(query, 0, kind, charsmax(kind));
		SQL_ReadResult(query, 1, variant, charsmax(variant));
		new on = SQL_ReadResult(query, 2);
		new c = item_index(kind, variant, isCape);
		if (c >= 0)
		{
			if (isCape == 3) { g_maskOwned[id] |= (1 << c); if (on) maskWorn = c; }
			else if (isCape == 2) { g_packOwned[id] |= (1 << c); if (on) packWorn = c; }
			else if (isCape) { g_capeOwned[id] |= (1 << c); if (on) capeWorn = c; }
			else { g_hatOwned[id] |= (1 << c); if (on) worn = c; }
		}
		SQL_NextRow(query);
	}
	g_packWear[id] = packWorn;
	if (packWorn >= 0 && is_user_alive(id))
		pack_apply(id);
	g_maskWear[id] = maskWorn;
	if (maskWorn >= 0 && is_user_alive(id))
		mask_apply(id);
	if (capeWorn >= 0 && (g_capeOwned[id] & (1 << capeWorn)))
	{
		g_capeWear[id] = capeWorn;
		if (is_user_alive(id))
			cape_apply(id);
	}
	if (worn >= 0 && (g_hatOwned[id] & (1 << worn)))
	{
		g_hatWear[id] = worn;
		if (is_user_alive(id))
			hat_apply(id);
	}
}

// "cape-blue-knife" -> 0..8
cape_index(const name[])
{
	for (new c = 0; c < sizeof(g_capeColor); c++)
		for (new e = 0; e < sizeof(g_capeEmb); e++)
		{
			new n[32];
			formatex(n, charsmax(n), "cape-%s-%s", g_capeColor[c], g_capeEmb[e]);
			if (equali(n, name))
				return c * 3 + e;
		}
	return -1;
}

mask_remove(id)
{
	if (g_maskEnt[id] && pev_valid(g_maskEnt[id]))
	{
		cos_free(g_maskEnt[id]);
		engfunc(EngFunc_RemoveEntity, g_maskEnt[id]);
	}
	g_maskEnt[id] = 0;
}

// gas mask: follows the player like the hat, sits on the head bone
mask_apply(id)
{
	if (!g_maskReady || g_maskWear[id] < 0 || !is_user_alive(id))
	{
		mask_remove(id);
		return;
	}
	new ent = g_maskEnt[id];
	if (!ent || !pev_valid(ent))
	{
		ent = engfunc(EngFunc_CreateNamedEntity, engfunc(EngFunc_AllocString, "info_target"));
		if (!pev_valid(ent))
			return;
		set_pev(ent, pev_classname, "tj_mask");
		engfunc(EngFunc_SetModel, ent, MASK_MODEL);
		set_pev(ent, pev_movetype, MOVETYPE_FOLLOW);
		set_pev(ent, pev_solid, SOLID_NOT);
		set_pev(ent, pev_owner, id);
		g_maskEnt[id] = ent;
		cos_set(ent, id);
	}
	set_pev(ent, pev_aiment, id);
	set_pev(ent, pev_effects, pev(ent, pev_effects) & ~EF_NODRAW);
}

pack_remove(id)
{
	if (g_packEnt[id] && pev_valid(g_packEnt[id]))
	{
		cos_free(g_packEnt[id]);
		engfunc(EngFunc_RemoveEntity, g_packEnt[id]);
	}
	g_packEnt[id] = 0;
}

pack_apply(id)
{
	if (!g_packReady || g_packWear[id] < 0 || !is_user_alive(id))
	{
		pack_remove(id);
		return;
	}
	cape_remove(id);
	new ent = g_packEnt[id];
	if (!ent || !pev_valid(ent))
	{
		ent = engfunc(EngFunc_CreateNamedEntity, engfunc(EngFunc_AllocString, "info_target"));
		if (!pev_valid(ent))
			return;
		set_pev(ent, pev_classname, "tj_pack");
		set_pev(ent, pev_movetype, MOVETYPE_FOLLOW);
		set_pev(ent, pev_solid, SOLID_NOT);
		set_pev(ent, pev_owner, id);
		g_packEnt[id] = ent;
		cos_set(ent, id);
	}
	engfunc(EngFunc_SetModel, ent, g_packWear[id] == 2 ? SHELL_MODEL : g_packWear[id] == 1 ? PACKU_MODEL : PACK_MODEL);
	set_pev(ent, pev_aiment, id);
	set_pev(ent, pev_effects, pev(ent, pev_effects) & ~EF_NODRAW);
}

cape_remove(id)
{
	if (g_capeEnt[id] && pev_valid(g_capeEnt[id]))
	{
		cos_free(g_capeEnt[id]);
		engfunc(EngFunc_RemoveEntity, g_capeEnt[id]);
	}
	g_capeEnt[id] = 0;
}

cape_apply(id)
{
	if (!g_capeReady || g_capeWear[id] < 0 || !is_user_alive(id) || (g_packWear[id] >= 0 && g_packReady))
	{
		cape_remove(id);
		return;
	}
	new ent = g_capeEnt[id];
	if (!ent || !pev_valid(ent))
	{
		ent = engfunc(EngFunc_CreateNamedEntity, engfunc(EngFunc_AllocString, "info_target"));
		if (!pev_valid(ent))
			return;
		set_pev(ent, pev_classname, "tj_cape");
		engfunc(EngFunc_SetModel, ent, CAPE_MODEL);
		set_pev(ent, pev_movetype, MOVETYPE_FOLLOW);
		set_pev(ent, pev_solid, SOLID_NOT);
		set_pev(ent, pev_owner, id);
		g_capeEnt[id] = ent;
		cos_set(ent, id);
	}
	set_pev(ent, pev_aiment, id);
	set_pev(ent, pev_skin, g_capeWear[id]);
	set_pev(ent, pev_effects, pev(ent, pev_effects) & ~EF_NODRAW);
}

cape_title(c, out[], len)
{
	new col[16];
	copy(col, charsmax(col), g_capeColor[c / 3]);
	col[0] = toupper(col[0]);
	formatex(out, len, "%s cape - %s", col, g_capeEmbTitle[c % 3]);
}

show_capes(id)
{
	if (!g_capeOwned[id])
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 Capes are given out for doing something sick on this server. Your items: ^4/inventory");
		return;
	}
	if (!g_capeReady)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You have a cape, but the cape model isn't installed on the server yet.");
		return;
	}
	new m = menu_create("\yCape^n\dPick one", "mh_Capes");
	new item[64], title[48], info[4];
	for (new c = 0; c < 9; c++)
	{
		if (!(g_capeOwned[id] & (1 << c)))
			continue;
		cape_title(c, title, charsmax(title));
		formatex(item, charsmax(item), "%s%s", title, g_capeWear[id] == c ? " \y(wearing)" : "");
		num_to_str(c, info, charsmax(info));
		menu_additem(m, item, info);
	}
	menu_additem(m, g_capeWear[id] >= 0 ? "Take it off" : "\dTake it off", "-1");
	menu_display(id, m, 0);
}

public mh_Capes(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		return PLUGIN_HANDLED;
	}
	new info[4], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	new c = str_to_num(info);
	if (c >= 0 && !(g_capeOwned[id] & (1 << c)))
		return PLUGIN_HANDLED;
	g_capeWear[id] = c;
	cape_apply(id);
	if (g_tuple != Empty_Handle && g_mysql && g_steam[id][0])
	{
		new q[240];
		formatex(q, charsmax(q), "UPDATE kt_items SET equipped = 0 WHERE owner='%s' AND kind='cape'", g_steam[id]);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
		if (c >= 0)
		{
			formatex(q, charsmax(q), "UPDATE kt_items SET equipped = 1 WHERE owner='%s' AND kind='cape' AND variant='%s-%s' ORDER BY serial LIMIT 1", g_steam[id], g_capeColor[c / 3], g_capeEmb[c % 3]);
			SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
		}
	}
	if (c >= 0)
	{
		new title[48];
		cape_title(c, title, charsmax(title));
		client_print_color(id, print_team_default, "^4[TJ]^1 You put on the ^4%s^1.", title);
	}
	else
		client_print_color(id, print_team_default, "^4[TJ]^1 Cape off.");
	show_capes(id);
	return PLUGIN_HANDLED;
}

hat_remove(id)
{
	if (g_hatEnt[id] && pev_valid(g_hatEnt[id]))
	{
		cos_free(g_hatEnt[id]);
		engfunc(EngFunc_RemoveEntity, g_hatEnt[id]);
	}
	g_hatEnt[id] = 0;
}

// puts the hat on (follows the player, sits on the head bone of the player model)
hat_apply(id)
{
	if (!g_hatReady || g_hatWear[id] < 0 || !is_user_alive(id))
	{
		hat_remove(id);
		return;
	}
	new ent = g_hatEnt[id];
	if (!ent || !pev_valid(ent))
	{
		ent = engfunc(EngFunc_CreateNamedEntity, engfunc(EngFunc_AllocString, "info_target"));
		if (!pev_valid(ent))
			return;
		set_pev(ent, pev_classname, "tj_hat");
		engfunc(EngFunc_SetModel, ent, HAT_MODEL);
		set_pev(ent, pev_movetype, MOVETYPE_FOLLOW);
		set_pev(ent, pev_solid, SOLID_NOT);
		set_pev(ent, pev_owner, id);
		g_hatEnt[id] = ent;
		cos_set(ent, id);
	}
	set_pev(ent, pev_aiment, id);
	set_pev(ent, pev_skin, g_hatWear[id]);
	set_pev(ent, pev_effects, pev(ent, pev_effects) & ~EF_NODRAW);
}

hat_title(c, out[], len)
{
	copy(out, len, g_hatName[c]);
	out[0] = toupper(out[0]);
}

show_hats(id)
{
	if (!g_hatOwned[id])
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 Party hats are given out for doing something sick on this server. Your items: ^4/inventory");
		return;
	}
	if (!g_hatReady)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You have a party hat, but the hat model isn't installed on the server yet.");
		return;
	}
	new m = menu_create("\yParty hat^n\dPick a colour", "mh_Hats");
	new item[64], title[16], info[4];
	for (new c = 0; c < sizeof(g_hatName); c++)
	{
		if (!(g_hatOwned[id] & (1 << c)))
			continue;
		hat_title(c, title, charsmax(title));
		formatex(item, charsmax(item), "%s%s", title, g_hatWear[id] == c ? " \y(wearing)" : "");
		num_to_str(c, info, charsmax(info));
		menu_additem(m, item, info);
	}
	menu_additem(m, g_hatWear[id] >= 0 ? "Take it off" : "\dTake it off", "-1");
	menu_display(id, m, 0);
}

public mh_Hats(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		return PLUGIN_HANDLED;
	}
	new info[4], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	new c = str_to_num(info);
	if (c >= 0 && !(g_hatOwned[id] & (1 << c)))
		return PLUGIN_HANDLED;
	g_hatWear[id] = c;
	hat_apply(id);
	if (g_tuple != Empty_Handle && g_mysql && g_steam[id][0])
	{
		new q[240];
		formatex(q, charsmax(q), "UPDATE kt_items SET equipped = 0 WHERE owner='%s' AND kind='hat'", g_steam[id]);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
		if (c >= 0)
		{
			formatex(q, charsmax(q), "UPDATE kt_items SET equipped = 1 WHERE owner='%s' AND kind='hat' AND variant='%s' ORDER BY serial LIMIT 1", g_steam[id], g_hatName[c]);
			SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
		}
	}
	if (c >= 0)
	{
		new title[16];
		hat_title(c, title, charsmax(title));
		client_print_color(id, print_team_default, "^4[TJ]^1 You put on your ^4%s^1 party hat.", title);
	}
	else
		client_print_color(id, print_team_default, "^4[TJ]^1 Hat off.");
	show_hats(id);
	return PLUGIN_HANDLED;
}

// ---------------------------------------------------------------------
// Zones (hub maps)
// ---------------------------------------------------------------------
load_zones(const dir[])
{
	g_hub = false;
	g_zoneCount = 1;
	copy(g_zoneName[0], charsmax(g_zoneName[]), g_map);
	g_zoneOff[0][0] = g_zoneOff[0][1] = g_zoneOff[0][2] = 0.0;
	g_zonePortal[0] = false;

	new file[192];
	formatex(file, charsmax(file), "%s/trickjump/%s.hub", dir, g_map);
	new f = file_exists(file) ? fopen(file, "rt") : 0;
	if (f)
	{
		new line[512], tok[64], pos, n;
		while (!feof(f))
		{
			line[0] = 0;
			fgets(f, line, charsmax(line));
			trim(line);
			if (!line[0] || line[0] == ';')
				continue;
			pos = 0;
			next_tok(line, pos, tok, charsmax(tok));
			if (equal(tok, "zone") && n < MAX_ZONES)
			{
				next_tok(line, pos, g_zoneName[n], charsmax(g_zoneName[]));
				strtolower(g_zoneName[n]);
				if (!safe_map_name(g_zoneName[n]))
					continue;
				for (new k = 0; k < 3; k++) g_zoneOff[n][k] = next_float(line, pos);
				for (new k = 0; k < 4; k++) g_zoneSpawn[n][k] = next_float(line, pos);
				g_zonePortal[n] = false;
				n++;
			}
			else if (equal(tok, "portal"))
			{
				new name[64];
				next_tok(line, pos, name, charsmax(name));
				new z = zone_by_name(name, n);
				if (z < 0)
					continue;
				for (new k = 0; k < 3; k++) g_portalMin[z][k] = next_float(line, pos);
				for (new k = 0; k < 3; k++) g_portalMax[z][k] = next_float(line, pos);
				g_zonePortal[z] = true;
			}
			else if (equal(tok, "hub"))
			{
				for (new k = 0; k < 4; k++) g_hubSpawn[k] = next_float(line, pos);
				for (new k = 0; k < 3; k++) g_hubMin[k] = next_float(line, pos);
				for (new k = 0; k < 3; k++) g_hubMax[k] = next_float(line, pos);
			}
		}
		fclose(f);
		if (n)
		{
			g_hub = true;
			g_zoneCount = n;
		}
	}
	new len;
	g_mapList[0] = 0;
	for (new z = 0; z < g_zoneCount; z++)
		len += formatex(g_mapList[len], charsmax(g_mapList) - len, "%s'%s'", z ? "," : "", g_zoneName[z]);
	if (g_hub)
		log_amx("[TJ] Hub map with %d maps inside: %s", g_zoneCount, g_mapList);
}

zone_by_name(const name[], count = -1)
{
	if (count < 0) count = g_zoneCount;
	for (new z = 0; z < count; z++)
		if (equali(g_zoneName[z], name))
			return z;
	return -1;
}

zone_of_trg(id)
{
	if (!g_hub) return 0;
	new z = id / ZONE_BASE;
	return z < g_zoneCount ? z : 0;
}

bool:in_box(const Float:p[3], const Float:mn[3], const Float:mx[3])
{
	return p[0] >= mn[0] && p[0] <= mx[0] && p[1] >= mn[1] && p[1] <= mx[1] && p[2] >= mn[2] && p[2] <= mx[2];
}

public task_HubHud()
{
	for (new id = 1; id <= 32; id++)
	{
		if (!is_user_alive(id) || g_isReplayBot[id] || !in_hub(id))
			continue;
		set_hudmessage(90, 230, 250, -1.0, 0.82, 0, 0.0, 1.1, 0.0, 0.0, -1);
		show_hudmessage(id, "KAYTOS Trick Jump - walk into a portal or type /maps");
	}
}

bool:in_hub(id)
{
	if (!g_hub) return false;
	new Float:p[3];
	pev(id, pev_origin, p);
	return in_box(p, g_hubMin, g_hubMax);
}

tp_to(id, const Float:spot[4])
{
	if (!is_user_alive(id))
		return;
	if (g_noclip[id])
	{
		g_noclip[id] = false;
		set_user_noclip(id, 0);
	}
	clear_history(id);
	new Float:origin[3], Float:angles[3], Float:zero[3];
	origin[0] = spot[0]; origin[1] = spot[1]; origin[2] = spot[2];
	angles[1] = spot[3];
	set_pev(id, pev_velocity, zero);
	engfunc(EngFunc_SetOrigin, id, origin);
	set_pev(id, pev_angles, angles);
	set_pev(id, pev_v_angle, angles);
	set_pev(id, pev_fixangle, 1);
}

// nice name: hns_floppytown -> Floppytown, rayish_brick-world -> Brick World
zone_title(z, out[], len)
{
	new src[64], i = 0;
	copy(src, charsmax(src), g_zoneName[z]);
	new u = contain(src, "_");
	if (u >= 0) i = u + 1;
	new n = 0, bool:up = true;
	for (; src[i] && n < len; i++)
	{
		new c = src[i];
		if (c == '-' || c == '_') { out[n++] = ' '; up = true; continue; }
		out[n++] = up ? toupper(c) : c;
		up = false;
	}
	out[n] = 0;
}

zone_tricks(z)
{
	new c;
	for (new t = 0; t < g_trickCount; t++)
		if (g_trickActive[t] && g_trickZone[t] == z) c++;
	return c;
}

go_zone(id, z)
{
	if (!g_hub || z < 0 || z >= g_zoneCount)
		return;
	if (duel_blocks(id, "/maps"))
		return;
	if (!is_user_alive(id))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You must be alive - ^4/back^1 to play.");
		return;
	}
	g_pZone[id] = z;
	tp_to(id, g_zoneSpawn[z]);
	g_portalWait[id] = get_gametime() + 1.0;
	new title[64];
	zone_title(z, title, charsmax(title));
	set_hudmessage(90, 230, 250, -1.0, 0.3, 0, 0.0, 2.5, 0.1, 0.6, -1);
	show_hudmessage(id, "%s^n%d tricks - /hub to go back", title, zone_tricks(z));
	client_cmd(id, "spk buttons/blip2");
}

go_hub(id)
{
	if (!g_hub)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 This map has no hub. Play ^4kaytos_tj^1 for all maps in one.");
		return;
	}
	if (duel_blocks(id, "/hub"))
		return;
	if (!is_user_alive(id))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You must be alive - ^4/back^1 to play.");
		return;
	}
	g_pZone[id] = -1;
	tp_to(id, g_hubSpawn);
	g_portalWait[id] = get_gametime() + 1.0;
}

show_maps(id)
{
	if (!g_hub)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 This map has no hub. Play ^4kaytos_tj^1 for all maps in one.");
		return;
	}
	new m = menu_create("\yMaps^n\dPick a map to go there", "mh_Maps");
	new item[96], title[64], info[8];
	for (new z = 0; z < g_zoneCount; z++)
	{
		zone_title(z, title, charsmax(title));
		formatex(item, charsmax(item), "%s \d(%d tricks)%s", title, zone_tricks(z), g_pZone[id] == z ? " \y- you are here" : "");
		num_to_str(z, info, charsmax(info));
		menu_additem(m, item, info);
	}
	menu_additem(m, "Hub \d(spawn)", "-1");
	menu_display(id, m, 0);
}

public mh_Maps(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		return PLUGIN_HANDLED;
	}
	new info[8], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	new z = str_to_num(info);
	if (z < 0) go_hub(id); else go_zone(id, z);
	show_maps(id);
	return PLUGIN_HANDLED;
}

// walking into a portal in the hub
check_portal(id)
{
	if (!g_hub || g_portalWait[id] > get_gametime() || g_inDuel[id] >= 0)
		return;
	new Float:p[3];
	pev(id, pev_origin, p);
	for (new z = 0; z < g_zoneCount; z++)
		if (g_zonePortal[z] && in_box(p, g_portalMin[z], g_portalMax[z]))
		{
			go_zone(id, z);
			return;
		}
}

finish_poly(p)
{
	new first = g_polyFirst[p];
	for (new k = 0; k < 3; k++)
	{
		g_polyMin[p][k] = g_vert[first][k];
		g_polyMax[p][k] = g_vert[first][k];
	}
	for (new v = 1; v < g_polyNum[p]; v++)
	{
		for (new k = 0; k < 3; k++)
		{
			if (g_vert[first + v][k] < g_polyMin[p][k]) g_polyMin[p][k] = g_vert[first + v][k];
			if (g_vert[first + v][k] > g_polyMax[p][k]) g_polyMax[p][k] = g_vert[first + v][k];
		}
	}
	new axis = 0;
	new Float:best = floatabs(g_polyN[p][0]);
	for (new k = 1; k < 3; k++)
	{
		if (floatabs(g_polyN[p][k]) > best)
		{
			best = floatabs(g_polyN[p][k]);
			axis = k;
		}
	}
	g_polyAxis[p] = axis;
}

save_triggers()
{
	if (g_hub)
	{
		log_amx("[TJ] Trigger edits on the hub map are not saved - edit triggers on the map itself (%s).", g_mapList);
		return;
	}
	new dir[128];
	get_datadir(dir, charsmax(dir));
	add(dir, charsmax(dir), "/trickjump");
	if (!dir_exists(dir))
		mkdir(dir);

	new f = fopen(g_trgFile, "wt");
	if (!f)
	{
		log_amx("[TJ] Could not write %s", g_trgFile);
		return;
	}
	fprintf(f, "; TrickJump triggers for %s^n", g_map);
	fprintf(f, "; T <id> <kind> <name>   kind: 0=floor 1=surf 2=ladder 3=box^n");
	fprintf(f, "; P <id> nx ny nz dist n x y z ...   visible face^n");
	fprintf(f, "; H / K <id> ...   collision surface for a standing / crouched player (player-centre positions)^n");
	fprintf(f, "; B <id> minx miny minz maxx maxy maxz^n");

	new line[2048], len;
	for (new id = 1; id <= g_trgMax; id++)
	{
		if (!g_trgUsed[id])
			continue;
		fprintf(f, "T %d %d %s^n", id, g_trgKind[id], g_trgName[id]);
		for (new p = 0; p < g_polyCount; p++)
		{
			if (g_polyTrg[p] != id)
				continue;
			len = formatex(line, charsmax(line), "%s %d %.4f %.4f %.4f %.2f %d", g_polyType[p] == POLY_STAND ? "H" : (g_polyType[p] == POLY_CROUCH ? "K" : "P"), id, g_polyN[p][0], g_polyN[p][1], g_polyN[p][2], g_polyD[p], g_polyNum[p]);
			for (new v = 0; v < g_polyNum[p]; v++)
			{
				new vi = g_polyFirst[p] + v;
				len += formatex(line[len], charsmax(line) - len, " %.1f %.1f %.1f", g_vert[vi][0], g_vert[vi][1], g_vert[vi][2]);
			}
			fprintf(f, "%s^n", line);
		}
		for (new b = 0; b < g_boxCount; b++)
		{
			if (g_boxTrg[b] != id)
				continue;
			fprintf(f, "B %d %.1f %.1f %.1f %.1f %.1f %.1f^n", id, g_boxMin[b][0], g_boxMin[b][1], g_boxMin[b][2], g_boxMax[b][0], g_boxMax[b][1], g_boxMax[b][2]);
		}
	}
	fclose(f);
}

trg_by_name(const name[])
{
	for (new id = 1; id <= g_trgMax; id++)
		if (g_trgUsed[id] && equali(g_trgName[id], name))
			return id;
	return 0;
}

// =====================================================================
// Detecting which trigger a player is on
// =====================================================================
Float:fsgn(Float:v)
{
	if (v > 0.001) return 1.0;
	if (v < -0.001) return -1.0;
	return 0.0;
}

// 2D distance from point to convex polygon (0 = inside), in the poly's plane projection
Float:poly_dist(p, const Float:pt[3])
{
	new ax = g_polyAxis[p];
	new u = (ax == 0) ? 1 : 0;
	new w = (ax == 2) ? 1 : 2;
	new first = g_polyFirst[p], nv = g_polyNum[p];

	new pos = 0, neg = 0;
	new Float:best = 99999.0;
	for (new i = 0; i < nv; i++)
	{
		new a = first + i;
		new b = first + ((i + 1) % nv);
		new Float:ex = g_vert[b][u] - g_vert[a][u];
		new Float:ey = g_vert[b][w] - g_vert[a][w];
		new Float:px = pt[u] - g_vert[a][u];
		new Float:py = pt[w] - g_vert[a][w];
		new Float:cross = ex * py - ey * px;
		if (cross > 0.01) pos++;
		else if (cross < -0.01) neg++;

		new Float:l2 = ex * ex + ey * ey;
		new Float:t = 0.0;
		if (l2 > 0.0)
		{
			t = (px * ex + py * ey) / l2;
			if (t < 0.0) t = 0.0;
			else if (t > 1.0) t = 1.0;
		}
		new Float:dx = px - t * ex;
		new Float:dy = py - t * ey;
		new Float:d = floatsqroot(dx * dx + dy * dy);
		if (d < best) best = d;
	}
	if (!pos || !neg)
		return 0.0;
	return best;
}


bool:box_overlap(const Float:amin[3], const Float:amax[3], const Float:bmin[3], const Float:bmax[3], Float:margin)
{
	for (new k = 0; k < 3; k++)
	{
		if (amax[k] < bmin[k] - margin || amin[k] > bmax[k] + margin)
			return false;
	}
	return true;
}

// ---------------------------------------------------------------------
// Spatial grid over the surface polygons (256 x 256 unit cells)
// ---------------------------------------------------------------------
#define GRID_ORIGIN   -8192.0
#define GRID_SIZE     256.0
#define GRID_N        64
#define MAX_CELLREF   98304

new g_cellStart[GRID_N * GRID_N + 1];
new g_cellList[MAX_CELLREF];

grid_cell(Float:v)
{
	return clamp(floatround((v - GRID_ORIGIN) / GRID_SIZE, floatround_floor), 0, GRID_N - 1);
}

// surfaces of one trigger, one after the other: g_trgPoly[t], g_polyNext[p], ... (-1 = end)
link_polys()
{
	for (new t = 0; t < MAX_TRG; t++)
	{
		g_trgPoly[t] = -1;
		g_trgFace[t] = false;
	}
	for (new p = g_polyCount - 1; p >= 0; p--)
	{
		new t = g_polyTrg[p];
		g_polyNext[p] = g_trgPoly[t];
		g_trgPoly[t] = p;
		if (g_polyType[p] == POLY_FACE)
			g_trgFace[t] = true;
	}
}

build_grid()
{
	link_polys();
	new count[GRID_N * GRID_N];
	for (new p = 0; p < g_polyCount; p++)
	{
		for (new x = grid_cell(g_polyMin[p][0] - 4.0); x <= grid_cell(g_polyMax[p][0] + 4.0); x++)
			for (new y = grid_cell(g_polyMin[p][1] - 4.0); y <= grid_cell(g_polyMax[p][1] + 4.0); y++)
				count[x * GRID_N + y]++;
	}
	new total = 0;
	for (new c = 0; c < GRID_N * GRID_N; c++)
	{
		g_cellStart[c] = total;
		total += count[c];
		count[c] = 0;
	}
	g_cellStart[GRID_N * GRID_N] = total;
	if (total > MAX_CELLREF)
		log_amx("[TJ] Too many surface pieces for the grid (%d) - some may not count.", total);

	for (new p = 0; p < g_polyCount; p++)
	{
		for (new x = grid_cell(g_polyMin[p][0] - 4.0); x <= grid_cell(g_polyMax[p][0] + 4.0); x++)
			for (new y = grid_cell(g_polyMin[p][1] - 4.0); y <= grid_cell(g_polyMax[p][1] + 4.0); y++)
			{
				new c = x * GRID_N + y;
				new at = g_cellStart[c] + count[c]++;
				if (at < MAX_CELLREF)
					g_cellList[at] = p;
			}
	}
}

// Which floor / ledge / surf polygon is the player's box resting on or sliding along?
detect_surface(id, const Float:amin[3], const Float:amax[3], bool:onGround)
{
	new Float:c[3], Float:h[3];
	for (new k = 0; k < 3; k++)
	{
		c[k] = (amin[k] + amax[k]) * 0.5;      // the player's origin is the centre of its box
		h[k] = (amax[k] - amin[k]) * 0.5;
	}

	new best = -1, bestFloor = -1;
	new Float:bestScore = 99999.0, Float:bestFloorScore = 99999.0;
	new Float:pt[3];
	// crouched players collide with hull 3 (box 36 high instead of 72)
	new want = (h[2] < 27.0) ? POLY_CROUCH : POLY_STAND;

	new x0 = grid_cell(amin[0] - 2.0), x1 = grid_cell(amax[0] + 2.0);
	new y0 = grid_cell(amin[1] - 2.0), y1 = grid_cell(amax[1] + 2.0);
	for (new gx = x0; gx <= x1; gx++)
	{
		for (new gy = y0; gy <= y1; gy++)
		{
			new cell = gx * GRID_N + gy;
			new last = min(g_cellStart[cell + 1], MAX_CELLREF);
			for (new i = g_cellStart[cell]; i < last; i++)
			{
				new p = g_cellList[i];
				new t = g_polyTrg[p];
				if (!t)
					continue;
				// far above, below or beside: most of the list on hills and towers ends here
				if (amax[2] < g_polyMin[p][2] - 3.0 || amin[2] > g_polyMax[p][2] + 3.0
				 || amax[0] < g_polyMin[p][0] - 3.0 || amin[0] > g_polyMax[p][0] + 3.0
				 || amax[1] < g_polyMin[p][1] - 3.0 || amin[1] > g_polyMax[p][1] + 3.0)
					continue;

				new Float:nx = g_polyN[p][0], Float:ny = g_polyN[p][1], Float:nz = g_polyN[p][2];
				new Float:score, Float:dist, Float:d;

				if (g_polyType[p] != POLY_FACE)
				{
					// collision surface: the player's centre must lie on it
					if (g_polyType[p] != want)
						continue;
					if (c[0] < g_polyMin[p][0] - 2.0 || c[0] > g_polyMax[p][0] + 2.0
					 || c[1] < g_polyMin[p][1] - 2.0 || c[1] > g_polyMax[p][1] + 2.0
					 || c[2] < g_polyMin[p][2] - 3.0 || c[2] > g_polyMax[p][2] + 3.0)
						continue;
					dist = nx * c[0] + ny * c[1] + nz * c[2] - g_polyD[p];
					if (dist < -2.0 || dist > 2.5)
						continue;
					d = poly_dist(p, c);
					if (d > 1.0)
						continue;
					score = d + floatabs(dist);
					if (nz >= 0.7)
					{
						if (score < bestFloorScore) { bestFloorScore = score; bestFloor = p; }
					}
					if (score < bestScore) { bestScore = score; best = p; }
					continue;
				}
				// visible face: only for triggers without collision surfaces
				if (g_trgHull[t])
					continue;
				// quick box test
				if (amax[0] < g_polyMin[p][0] - 2.0 || amin[0] > g_polyMax[p][0] + 2.0
				 || amax[1] < g_polyMin[p][1] - 2.0 || amin[1] > g_polyMax[p][1] + 2.0
				 || amax[2] < g_polyMin[p][2] - 2.0 || amin[2] > g_polyMax[p][2] + 3.0)
					continue;

				// distance from the box to the surface's plane (0 = touching)
				new Float:support = h[0] * floatabs(nx) + h[1] * floatabs(ny) + h[2] * floatabs(nz);
				dist = nx * c[0] + ny * c[1] + nz * c[2] - g_polyD[p] - support;
				if (dist < -2.0 || dist > 2.5)
					continue;

				// the box corner / edge / face that touches the plane
				pt[0] = c[0] - h[0] * fsgn(nx);
				pt[1] = c[1] - h[1] * fsgn(ny);
				pt[2] = c[2] - h[2] * fsgn(nz);

				// how far that contact may lie from the polygon and still overlap it
				new Float:fx = (floatabs(nx) < 0.001) ? h[0] : 0.0;
				new Float:fy = (floatabs(ny) < 0.001) ? h[1] : 0.0;
				new Float:tol = floatsqroot(fx * fx + fy * fy) + 1.0;

				d = poly_dist(p, pt);
				if (d > tol)
					continue;

				score = d + floatabs(dist);
				if (nz >= 0.7)
				{
					if (score < bestFloorScore) { bestFloorScore = score; bestFloor = p; }
				}
				if (score < bestScore) { bestScore = score; best = p; }
			}
		}
	}

	// standing on the ground next to a ramp counts as the ground, not the ramp
	if (onGround && bestFloor != -1)
		return g_polyTrg[bestFloor];
	if (best == -1)
		return 0;
	return g_polyTrg[best];
}

detect_trigger(id)
{
	// the player's box from the duck flag the movement code sets this frame - the entity's own
	// mins/maxs can lag a frame behind, which made crouched landings miss their trigger
	new flags = pev(id, pev_flags);
	new Float:org[3], Float:amin[3], Float:amax[3];
	pev(id, pev_origin, org);
	new Float:hz = (flags & FL_DUCKING) ? 18.0 : 36.0;
	amin[0] = org[0] - 16.0; amin[1] = org[1] - 16.0; amin[2] = org[2] - hz;
	amax[0] = org[0] + 16.0; amax[1] = org[1] + 16.0; amax[2] = org[2] + hz;

	// 1. hand-made box triggers win
	for (new b = 0; b < g_boxCount; b++)
	{
		new t = g_boxTrg[b];
		if (t && g_trgKind[t] == KIND_BOX && box_overlap(amin, amax, g_boxMin[b], g_boxMax[b], 0.0))
			return t;
	}

	// 2. ladders: only while actually on a ladder (ladder movement), not when falling or
	// sliding past one - a missed jump that brushes a ladder must not count as reaching it
	if (!(flags & FL_ONGROUND) && pev(id, pev_movetype) == MOVETYPE_FLY)
	{
		for (new b = 0; b < g_boxCount; b++)
		{
			new t = g_boxTrg[b];
			if (t && g_trgKind[t] == KIND_LADDER && box_overlap(amin, amax, g_boxMin[b], g_boxMax[b], 4.0))
				return t;
		}
	}

	if (!g_polyCount)
		return 0;

	// 3. surfaces (floors, ledges, surf ramps): checked against the map's own
	// surface polygons, not an engine trace, so narrow ledges and ramps work.
	new t = detect_surface(id, amin, amax, bool:(flags & FL_ONGROUND));
	if (!t && (flags & FL_DUCKING))
	{
		// a few triggers have no crouch surfaces: try them as standing, feet at the same height
		amax[2] = amin[2] + 72.0;
		t = detect_surface(id, amin, amax, bool:(flags & FL_ONGROUND));
	}
	return t;
}

public fw_PostThink(id)
{
	if (!is_user_alive(id) || g_isReplayBot[id])
		return FMRES_IGNORED;

	record_frame(id);
	stat_frame(id);
	live_frame(id);
	{
		new bool:ground = bool:(pev(id, pev_flags) & FL_ONGROUND);
		if (g_wasGround[id] && !ground)
		{
			new Float:v[3];
			pev(id, pev_velocity, v);
			if (v[2] > 0.0)                      // a jump, not walking off an edge
				g_pre[id] = floatsqroot(v[0] * v[0] + v[1] * v[1]);
		}
		g_wasGround[id] = ground;
	}
	if (g_third[id])
		cam_update(id);
	if (g_hub)
		check_portal(id);

	if (g_hook[id])
	{
		if (g_inDuel[id] >= 0)
			hook_stop(id);
		else
		{
			g_cur[id] = 0;
			g_hCount[id] = 0;
			return FMRES_IGNORED;
		}
	}

	if (g_hookAir[id])
	{
		// after a hook, tricks only count again once you have stood completely still
		new Float:hv[3];
		pev(id, pev_velocity, hv);
		if ((pev(id, pev_flags) & FL_ONGROUND) && xs_vec_len(hv) < 1.0)
		{
			new Float:tnow = get_gametime();
			if (g_hookStill[id] == 0.0)
				g_hookStill[id] = tnow;
			else if (tnow - g_hookStill[id] >= HOOK_STILL)
			{
				g_hookAir[id] = false;
				g_hookStill[id] = 0.0;
				client_print(id, print_center, "Tricks count again");
			}
		}
		else
			g_hookStill[id] = 0.0;
		g_cur[id] = 0;
		g_hCount[id] = 0;
		return FMRES_IGNORED;
	}

	if (g_noclip[id] || pev(id, pev_movetype) == MOVETYPE_NOCLIP)
	{
		g_cur[id] = 0;
		g_hCount[id] = 0;
		return FMRES_IGNORED;
	}

	new Float:now = get_gametime();
	// standing still: the answer from a moment ago is still right
	new Float:dpos[3], dflags = pev(id, pev_flags) & (FL_ONGROUND | FL_DUCKING);
	pev(id, pev_origin, dpos);
	if (now - g_dtAt[id] > 0.25 || now < g_dtAt[id] || dflags != g_dtFlags[id]
	 || dpos[0] != g_dtPos[id][0] || dpos[1] != g_dtPos[id][1] || dpos[2] != g_dtPos[id][2])
	{
		g_dtTrg[id] = detect_trigger(id);
		g_dtAt[id] = now;
		g_dtFlags[id] = dflags;
		g_dtPos[id] = dpos;
	}
	new t = g_dtTrg[id];
	g_cur[id] = t;
	if (!t)
	{
		// landed somewhere without a trigger (missed the jump): that has to break the route,
		// or sliding on from there into the next trigger would still finish the trick
		if ((pev(id, pev_flags) & FL_ONGROUND) && pev(id, pev_movetype) != MOVETYPE_FLY)
		{
			if (g_noTrgSince[id] == 0.0)
				g_noTrgSince[id] = now;
			else if (now - g_noTrgSince[id] >= NO_TRG_TIME && g_hCount[id] > 0
				&& g_hTrg[id][(g_hHead[id] + HIST - 1) % HIST] != NO_TRG)
			{
				new nh = g_hHead[id];
				g_hTrg[id][nh] = NO_TRG;
				g_hEnter[id][nh] = now;
				g_hSeen[id][nh] = now;
				g_hHead[id] = (nh + 1) % HIST;
				if (g_hCount[id] < HIST)
					g_hCount[id]++;
			}
		}
		else
			g_noTrgSince[id] = 0.0;
		return FMRES_IGNORED;
	}
	g_noTrgSince[id] = 0.0;
	new bool:onGround = bool:(pev(id, pev_flags) & FL_ONGROUND);
	new last = (g_hHead[id] + HIST - 1) % HIST;
	if (g_hCount[id] > 0 && g_hTrg[id][last] == t)
	{
		g_hSeen[id][last] = now;
		// touched a floor trigger in the air first (skimmed its edge): it only finishes a trick
		// once the player actually stands on it
		if (!g_landChecked[id] && onGround && g_trgKind[t] == KIND_FLOOR)
		{
			g_landChecked[id] = true;
			check_tricks(id, t, now);
		}
		return FMRES_IGNORED;
	}
	g_landChecked[id] = onGround;

	// entered a new trigger
	new h = g_hHead[id];
	g_hTrg[id][h] = t;
	g_hEnter[id][h] = now;
	g_hSeen[id][h] = now;
	g_hHead[id] = (h + 1) % HIST;
	if (g_hCount[id] < HIST)
		g_hCount[id]++;

	check_tricks(id, t, now);
	return FMRES_IGNORED;
}

// k-th history entry counted from the newest (0 = newest)
hist_index(id, k)
{
	return (g_hHead[id] + HIST - 1 - k) % HIST;
}

check_tricks(id, t, Float:now)
{
	for (new i = 0; i < g_trickCount; i++)
	{
		if (!g_trickActive[i])
			continue;
		new len = g_trickLen[i];
		if (g_trickRoute[i][len - 1] != t || len > g_hCount[id])
			continue;
		// the landing spot of a trick counts only when standing on it, not when skimming its edge
		if (g_trgKind[t] == KIND_FLOOR && !(pev(id, pev_flags) & FL_ONGROUND))
			continue;

		new bool:ok = true;
		for (new k = 1; k < len; k++)
		{
			if (g_hTrg[id][hist_index(id, k)] != g_trickRoute[i][len - 1 - k])
			{
				ok = false;
				break;
			}
		}
		if (!ok)
			continue;

		// time: leaving the first trigger -> landing on the last
		new Float:startTime = g_hSeen[id][hist_index(id, len - 1)];
		finish_trick(id, i, floatround((now - startTime) * 1000.0));
	}
}

clear_history(id)
{
	g_hCount[id] = 0;
	g_hHead[id] = 0;
	g_cur[id] = 0;
}

// =====================================================================
// Database
// =====================================================================
db_init()
{
	new host[64], user[64], pass[64], db[64];
	get_pcvar_string(cv_host, host, charsmax(host));
	get_pcvar_string(cv_user, user, charsmax(user));
	get_pcvar_string(cv_pass, pass, charsmax(pass));
	get_pcvar_string(cv_dbname, db, charsmax(db));

	g_mysql = host[0] != 0;
	if (!g_mysql)
	{
		log_amx("[TJ] kt_sql_host is empty - using a local SQLite file. Copy kaytos.cfg from the HNS server to show tricks in KAYTOS.");
		copy(db, charsmax(db), "trickjump");
	}

	if (!SQL_SetAffinity(g_mysql ? "mysql" : "sqlite"))
	{
		log_amx("[TJ] SQL module ^"%s^" is not loaded. Enable it in modules.ini.", g_mysql ? "mysql" : "sqlite");
		return;
	}

	g_tuple = SQL_MakeDbTuple(host, user, pass, db, 8);
	SQL_SetCharset(g_tuple, "utf8mb4");      // names and chat with å ä ö arrive as they are

	new err[256], errcode;
	g_db = SQL_Connect(g_tuple, errcode, err, charsmax(err));
	if (g_db == Empty_Handle)
	{
		log_amx("[TJ] Could not connect to the database: %s", err);
		return;
	}

	if (g_mysql)
	{
		sql_exec_quiet("SET NAMES utf8mb4");
		// same tables as server/schema.sql in the KAYTOS repository
		sql_exec("CREATE TABLE IF NOT EXISTS tj_tricks (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, map VARCHAR(64) NOT NULL DEFAULT '', name VARCHAR(64) NOT NULL DEFAULT '', tier TINYINT NOT NULL DEFAULT 1, route VARCHAR(255) NOT NULL DEFAULT '', route_names VARCHAR(1024) NOT NULL DEFAULT '', start_x FLOAT NOT NULL DEFAULT 0, start_y FLOAT NOT NULL DEFAULT 0, start_z FLOAT NOT NULL DEFAULT 0, start_yaw FLOAT NOT NULL DEFAULT 0, creator_steamid VARCHAR(32) NOT NULL DEFAULT '', creator_name VARCHAR(64) NOT NULL DEFAULT '', created_at INT UNSIGNED NOT NULL DEFAULT 0, deleted TINYINT NOT NULL DEFAULT 0, KEY idx_map (map)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_times (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, trick_id INT UNSIGNED NOT NULL, map VARCHAR(64) NOT NULL DEFAULT '', steamid VARCHAR(32) NOT NULL, name VARCHAR(64) NOT NULL DEFAULT '', time_ms INT UNSIGNED NOT NULL, finished_at INT UNSIGNED NOT NULL DEFAULT 0, KEY idx_trick (trick_id, time_ms), KEY idx_steam (steamid)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_players (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', first_seen INT UNSIGNED NOT NULL DEFAULT 0, last_seen INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_live (id TINYINT NOT NULL PRIMARY KEY, updated INT UNSIGNED NOT NULL DEFAULT 0, hostname VARCHAR(64) NOT NULL DEFAULT '', map VARCHAR(64) NOT NULL DEFAULT '', players TINYINT NOT NULL DEFAULT 0, max_players TINYINT NOT NULL DEFAULT 0, address VARCHAR(64) NOT NULL DEFAULT '') DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_live_players (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', spot VARCHAR(32) NOT NULL DEFAULT '', updated INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_maps (name VARCHAR(64) NOT NULL PRIMARY KEY, triggers TINYINT NOT NULL DEFAULT 0, updated INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_commands (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, action VARCHAR(16) NOT NULL, arg VARCHAR(128) NOT NULL DEFAULT '', admin VARCHAR(64) NOT NULL DEFAULT '', created INT UNSIGNED NOT NULL DEFAULT 0, status VARCHAR(12) NOT NULL DEFAULT 'pending', result VARCHAR(255) NOT NULL DEFAULT '', done_at INT UNSIGNED NOT NULL DEFAULT 0, KEY idx_status (status)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_hats (steamid VARCHAR(32) NOT NULL, color VARCHAR(24) NOT NULL, name VARCHAR(64) NOT NULL DEFAULT '', reason VARCHAR(160) NOT NULL DEFAULT '', added_by VARCHAR(64) NOT NULL DEFAULT '', created INT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (steamid, color)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_hat_worn (steamid VARCHAR(32) NOT NULL PRIMARY KEY, color VARCHAR(16) NOT NULL DEFAULT '') DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_cape_worn (steamid VARCHAR(32) NOT NULL PRIMARY KEY, cape VARCHAR(24) NOT NULL DEFAULT '') DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS kt_items (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, owner VARCHAR(32) NOT NULL, kind VARCHAR(16) NOT NULL, variant VARCHAR(24) NOT NULL, serial INT UNSIGNED NOT NULL DEFAULT 0, equipped TINYINT NOT NULL DEFAULT 0, tradable TINYINT NOT NULL DEFAULT 1, source VARCHAR(24) NOT NULL DEFAULT '', note VARCHAR(160) NOT NULL DEFAULT '', created INT UNSIGNED NOT NULL DEFAULT 0, mig_key VARCHAR(96) NULL, UNIQUE KEY uq_mig (mig_key), KEY idx_owner (owner), KEY idx_type (kind, variant)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS kt_rewards (steamid VARCHAR(32) NOT NULL, reward VARCHAR(32) NOT NULL, created INT UNSIGNED NOT NULL DEFAULT 0, PRIMARY KEY (steamid, reward)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS kt_inv_codes (code CHAR(32) NOT NULL PRIMARY KEY, steamid VARCHAR(32) NOT NULL, name VARCHAR(64) NOT NULL DEFAULT '', expires INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS kt_trades (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, a VARCHAR(32) NOT NULL, b VARCHAR(32) NOT NULL, status VARCHAR(12) NOT NULL DEFAULT 'open', a_ready TINYINT NOT NULL DEFAULT 0, b_ready TINYINT NOT NULL DEFAULT 0, a_accept TINYINT NOT NULL DEFAULT 0, b_accept TINYINT NOT NULL DEFAULT 0, version INT UNSIGNED NOT NULL DEFAULT 0, ended_by VARCHAR(32) NOT NULL DEFAULT '', created INT UNSIGNED NOT NULL DEFAULT 0, updated INT UNSIGNED NOT NULL DEFAULT 0, KEY idx_a (a, status), KEY idx_b (b, status), KEY idx_updated (updated)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_admins (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', role TINYINT NOT NULL DEFAULT 1, added_by VARCHAR(64) NOT NULL DEFAULT '', created INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_duels (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, map VARCHAR(64) NOT NULL DEFAULT '', mode TINYINT NOT NULL DEFAULT 1, a_steamid VARCHAR(32) NOT NULL DEFAULT '', a_name VARCHAR(64) NOT NULL DEFAULT '', b_steamid VARCHAR(32) NOT NULL DEFAULT '', b_name VARCHAR(64) NOT NULL DEFAULT '', winner TINYINT NOT NULL DEFAULT -1, time_ms INT UNSIGNED NOT NULL DEFAULT 0, tricks VARCHAR(255) NOT NULL DEFAULT '', reason VARCHAR(32) NOT NULL DEFAULT '', played_at INT UNSIGNED NOT NULL DEFAULT 0, KEY idx_a (a_steamid), KEY idx_b (b_steamid)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_replays (trick_id INT UNSIGNED NOT NULL PRIMARY KEY, map VARCHAR(64) NOT NULL DEFAULT '', time_ms INT UNSIGNED NOT NULL DEFAULT 0, name VARCHAR(64) NOT NULL DEFAULT '', saved_at INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_replay_frames (trick_id INT UNSIGNED NOT NULL, chunk SMALLINT UNSIGNED NOT NULL, data TEXT NOT NULL, PRIMARY KEY (trick_id, chunk)) DEFAULT CHARSET=ascii");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_chat (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, src TINYINT NOT NULL DEFAULT 0, steamid VARCHAR(32) NOT NULL DEFAULT '', name VARCHAR(64) NOT NULL DEFAULT '', text VARCHAR(200) NOT NULL DEFAULT '', created INT UNSIGNED NOT NULL DEFAULT 0, delivered TINYINT NOT NULL DEFAULT 0, KEY idx_web (src, delivered)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_live_feed (id TINYINT NOT NULL PRIMARY KEY, updated INT UNSIGNED NOT NULL DEFAULT 0, map VARCHAR(64) NOT NULL DEFAULT '', data MEDIUMTEXT NOT NULL) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_live_watch (id TINYINT NOT NULL PRIMARY KEY, at INT UNSIGNED NOT NULL DEFAULT 0)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_trig_web (ver INT UNSIGNED NOT NULL, chunk SMALLINT UNSIGNED NOT NULL, data MEDIUMTEXT NOT NULL, PRIMARY KEY (ver, chunk)) DEFAULT CHARSET=utf8mb4");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_trig_web_meta (id TINYINT NOT NULL PRIMARY KEY, ver INT UNSIGNED NOT NULL DEFAULT 0, chunks SMALLINT UNSIGNED NOT NULL DEFAULT 0, map VARCHAR(64) NOT NULL DEFAULT '', updated INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
		// run stats (columns that already exist fail quietly)
		sql_exec_quiet("ALTER TABLE tj_times ADD COLUMN max_speed SMALLINT UNSIGNED NULL");
		sql_exec_quiet("ALTER TABLE tj_times ADD COLUMN avg_speed SMALLINT UNSIGNED NULL");
		sql_exec_quiet("ALTER TABLE tj_times ADD COLUMN strafes SMALLINT UNSIGNED NULL");
		sql_exec_quiet("ALTER TABLE tj_times ADD COLUMN sync_pct TINYINT UNSIGNED NULL");
	}
	else
	{
		sql_exec("CREATE TABLE IF NOT EXISTS tj_tricks (id INTEGER PRIMARY KEY AUTOINCREMENT, map TEXT NOT NULL DEFAULT '', name TEXT NOT NULL DEFAULT '', tier INTEGER NOT NULL DEFAULT 1, route TEXT NOT NULL DEFAULT '', route_names TEXT NOT NULL DEFAULT '', start_x REAL NOT NULL DEFAULT 0, start_y REAL NOT NULL DEFAULT 0, start_z REAL NOT NULL DEFAULT 0, start_yaw REAL NOT NULL DEFAULT 0, creator_steamid TEXT NOT NULL DEFAULT '', creator_name TEXT NOT NULL DEFAULT '', created_at INTEGER NOT NULL DEFAULT 0, deleted INTEGER NOT NULL DEFAULT 0)");
		sql_exec("CREATE INDEX IF NOT EXISTS tj_tricks_map ON tj_tricks (map)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_times (id INTEGER PRIMARY KEY AUTOINCREMENT, trick_id INTEGER NOT NULL, map TEXT NOT NULL DEFAULT '', steamid TEXT NOT NULL, name TEXT NOT NULL DEFAULT '', time_ms INTEGER NOT NULL, finished_at INTEGER NOT NULL DEFAULT 0)");
		sql_exec("CREATE INDEX IF NOT EXISTS tj_times_trick ON tj_times (trick_id, time_ms)");
		sql_exec("CREATE INDEX IF NOT EXISTS tj_times_steam ON tj_times (steamid)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_players (steamid TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL DEFAULT '', first_seen INTEGER NOT NULL DEFAULT 0, last_seen INTEGER NOT NULL DEFAULT 0)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_live (id INTEGER PRIMARY KEY, updated INTEGER NOT NULL DEFAULT 0, hostname TEXT NOT NULL DEFAULT '', map TEXT NOT NULL DEFAULT '', players INTEGER NOT NULL DEFAULT 0, max_players INTEGER NOT NULL DEFAULT 0, address TEXT NOT NULL DEFAULT '')");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_live_players (steamid TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL DEFAULT '', spot TEXT NOT NULL DEFAULT '', updated INTEGER NOT NULL DEFAULT 0)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_maps (name TEXT NOT NULL PRIMARY KEY, triggers INTEGER NOT NULL DEFAULT 0, updated INTEGER NOT NULL DEFAULT 0)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_commands (id INTEGER PRIMARY KEY AUTOINCREMENT, action TEXT NOT NULL, arg TEXT NOT NULL DEFAULT '', admin TEXT NOT NULL DEFAULT '', created INTEGER NOT NULL DEFAULT 0, status TEXT NOT NULL DEFAULT 'pending', result TEXT NOT NULL DEFAULT '', done_at INTEGER NOT NULL DEFAULT 0)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_hats (steamid TEXT NOT NULL, color TEXT NOT NULL, name TEXT NOT NULL DEFAULT '', reason TEXT NOT NULL DEFAULT '', added_by TEXT NOT NULL DEFAULT '', created INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (steamid, color))");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_hat_worn (steamid TEXT NOT NULL PRIMARY KEY, color TEXT NOT NULL DEFAULT '')");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_cape_worn (steamid TEXT NOT NULL PRIMARY KEY, cape TEXT NOT NULL DEFAULT '')");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_admins (steamid TEXT NOT NULL PRIMARY KEY, name TEXT NOT NULL DEFAULT '', role INTEGER NOT NULL DEFAULT 1, added_by TEXT NOT NULL DEFAULT '', created INTEGER NOT NULL DEFAULT 0)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_duels (id INTEGER PRIMARY KEY AUTOINCREMENT, map TEXT NOT NULL DEFAULT '', mode INTEGER NOT NULL DEFAULT 1, a_steamid TEXT NOT NULL DEFAULT '', a_name TEXT NOT NULL DEFAULT '', b_steamid TEXT NOT NULL DEFAULT '', b_name TEXT NOT NULL DEFAULT '', winner INTEGER NOT NULL DEFAULT -1, time_ms INTEGER NOT NULL DEFAULT 0, tricks TEXT NOT NULL DEFAULT '', reason TEXT NOT NULL DEFAULT '', played_at INTEGER NOT NULL DEFAULT 0)");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_replays (trick_id INTEGER NOT NULL PRIMARY KEY, map TEXT NOT NULL DEFAULT '', time_ms INTEGER NOT NULL DEFAULT 0, name TEXT NOT NULL DEFAULT '', saved_at INTEGER NOT NULL DEFAULT 0)");

		// a SQLite file from TrickJump 2.0 (columns that already exist fail quietly)
		sql_exec_quiet("ALTER TABLE tj_tricks ADD COLUMN route TEXT NOT NULL DEFAULT ''");
		sql_exec_quiet("ALTER TABLE tj_tricks ADD COLUMN route_names TEXT NOT NULL DEFAULT ''");
		sql_exec_quiet("ALTER TABLE tj_players ADD COLUMN first_seen INTEGER NOT NULL DEFAULT 0");
		sql_exec("CREATE TABLE IF NOT EXISTS tj_replay_frames (trick_id INTEGER NOT NULL, chunk INTEGER NOT NULL, data TEXT NOT NULL, PRIMARY KEY (trick_id, chunk))");
		sql_exec_quiet("ALTER TABLE tj_times ADD COLUMN max_speed INTEGER NULL");
		sql_exec_quiet("ALTER TABLE tj_times ADD COLUMN avg_speed INTEGER NULL");
		sql_exec_quiet("ALTER TABLE tj_times ADD COLUMN strafes INTEGER NULL");
		sql_exec_quiet("ALTER TABLE tj_times ADD COLUMN sync_pct INTEGER NULL");
	}
}

sql_exec_quiet(const query[])
{
	if (g_db == Empty_Handle)
		return;
	new Handle:q = SQL_PrepareQuery(g_db, "%s", query);
	SQL_Execute(q);
	SQL_FreeHandle(q);
}

bool:sql_exec(const query[])
{
	if (g_db == Empty_Handle)
		return false;

	new Handle:q = SQL_PrepareQuery(g_db, "%s", query);
	new bool:ok = bool:SQL_Execute(q);
	if (!ok)
	{
		new err[256];
		SQL_QueryError(q, err, charsmax(err));
		log_amx("[TJ] SQL error: %s", err);
	}
	SQL_FreeHandle(q);
	return ok;
}

sql_escape(const src[], dest[], len)
{
	new j = 0;
	for (new i = 0; src[i] && j < len - 2; i++)
	{
		if (src[i] == '^'')
		{
			dest[j++] = '^'';
			dest[j++] = '^'';
		}
		else if (src[i] == '\' && g_mysql)
		{
			dest[j++] = '\';
			dest[j++] = '\';
		}
		else
			dest[j++] = src[i];
	}
	dest[j] = 0;
}

public sql_Ignore(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
		log_amx("[TJ] SQL error: %s", error);
}

route_to_string(const route[], len, out[], outlen)
{
	new n = 0;
	out[0] = 0;
	for (new i = 0; i < len; i++)
		n += formatex(out[n], outlen - n, i ? ",%d" : "%d", route[i]);
}

route_names(const route[], len, out[], outlen)
{
	new n = 0;
	out[0] = 0;
	for (new i = 0; i < len; i++)
	{
		new t = route[i];
		n += formatex(out[n], outlen - n, "%s%s", i ? " > " : "", (t > 0 && t < MAX_TRG && g_trgUsed[t]) ? g_trgName[t] : "?");
	}
}

load_tricks()
{
	g_trickCount = 0;
	if (g_db == Empty_Handle)
		return;

	new Handle:q = SQL_PrepareQuery(g_db, "SELECT id, name, tier, route, start_x, start_y, start_z, start_yaw, map FROM tj_tricks WHERE map IN (%s) AND deleted=0 ORDER BY tier, id", g_mapList);
	if (!SQL_Execute(q))
	{
		new err[256];
		SQL_QueryError(q, err, charsmax(err));
		log_amx("[TJ] Could not load tricks: %s", err);
		SQL_FreeHandle(q);
		return;
	}

	new route[256], num[12], Float:f, loaded;
	while (SQL_MoreResults(q) && g_trickCount < MAX_TRICKS)
	{
		new t = g_trickCount++;
		g_trickDbId[t] = SQL_ReadResult(q, 0);
		SQL_ReadResult(q, 1, g_trickName[t], charsmax(g_trickName[]));
		g_trickTier[t] = clamp(SQL_ReadResult(q, 2), 1, MAX_TIERS);
		SQL_ReadResult(q, 3, route, charsmax(route));
		for (new k = 0; k < 4; k++)
		{
			SQL_ReadResult(q, 4 + k, f);
			g_trickStart[t][k] = f;
		}
		new zname[64];
		SQL_ReadResult(q, 8, zname, charsmax(zname));
		new z = zone_by_name(zname);
		if (z < 0) z = 0;
		g_trickZone[t] = z;
		for (new k = 0; k < 3; k++)
			g_trickStart[t][k] += g_zoneOff[z][k];
		new base = g_hub ? z * ZONE_BASE : 0;

		// parse "3,17,42"
		g_trickLen[t] = 0;
		new j = 0;
		for (new i = 0; ; i++)
		{
			if (route[i] == ',' || !route[i])
			{
				num[j] = 0;
				if (j && g_trickLen[t] < MAX_ROUTE)
					g_trickRoute[t][g_trickLen[t]++] = str_to_num(num) + base;
				j = 0;
				if (!route[i])
					break;
			}
			else if (j < charsmax(num))
				num[j++] = route[i];
		}

		g_trickActive[t] = route_valid(t);
		if (g_trickActive[t])
			loaded++;
		else
			log_amx("[TJ] Trick %s uses a trigger that no longer exists - disabled.", g_trickName[t]);
		SQL_NextRow(q);
	}
	SQL_FreeHandle(q);
	log_amx("[TJ] Loaded %d tricks for %s", loaded, g_map);

	// #1 time per trick, so we know when a run is a new record
	for (new t = 0; t < g_trickCount; t++)
		g_recMs[t] = 0;
	q = SQL_PrepareQuery(g_db, "SELECT trick_id, MIN(time_ms) FROM tj_times WHERE map IN (%s) GROUP BY trick_id", g_mapList);
	if (SQL_Execute(q))
	{
		while (SQL_MoreResults(q))
		{
			new t = trick_by_dbid(SQL_ReadResult(q, 0));
			if (t >= 0)
				g_recMs[t] = SQL_ReadResult(q, 1);
			SQL_NextRow(q);
		}
	}
	SQL_FreeHandle(q);
}

bool:route_valid(t)
{
	if (g_trickLen[t] < 2)
		return false;
	for (new k = 0; k < g_trickLen[t]; k++)
	{
		new r = g_trickRoute[t][k];
		if (r < 1 || r >= MAX_TRG || !g_trgUsed[r])
			return false;
	}
	return true;
}

save_trick_route(t)
{
	new route[256], names[1024], enames[1100], query[1536];
	route_to_string(g_trickRoute[t], g_trickLen[t], route, charsmax(route));
	route_names(g_trickRoute[t], g_trickLen[t], names, charsmax(names));
	sql_escape(names, enames, charsmax(enames));
	formatex(query, charsmax(query), "UPDATE tj_tricks SET route='%s', route_names='%s' WHERE id=%d", route, enames, g_trickDbId[t]);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
}

// =====================================================================
// Finishing a trick
// =====================================================================
finish_trick(id, t, ms)
{
	duel_finish(id, t, ms);
	g_lvTrick[id] = t; g_lvMs[id] = ms; g_lvAt[id] = get_gametime();
	new maxV, avgV, strafes, sync;
	run_stats(id, ms, maxV, avgV, strafes, sync);

	new name[32], timestr[16];
	get_user_name(id, name, charsmax(name));
	format_ms(ms, timestr, charsmax(timestr));

	// a new #1 time: keep this run as the trick's replay
	if (g_recMs[t] == 0 || ms < g_recMs[t])
	{
		g_recMs[t] = ms;
		queue_replay(id, t, ms);
	}

	new bool:pb = (g_pbMs[id][t] == 0 || ms < g_pbMs[id][t]);
	new oldpb = g_pbMs[id][t];
	if (pb)
		g_pbMs[id][t] = ms;

	if (pb && oldpb)
	{
		new diff[16];
		format_ms(oldpb - ms, diff, charsmax(diff));
		client_print_color(0, id, "^4[TJ]^3 %s^1 did ^4%s^1 (Tier %d) in ^4%s^1 - new PB! (-%s)", name, g_trickName[t], g_trickTier[t], timestr, diff);
	}
	else if (pb)
		client_print_color(0, id, "^4[TJ]^3 %s^1 did ^4%s^1 (Tier %d) in ^4%s^1 - first time!", name, g_trickName[t], g_trickTier[t], timestr);
	else
		client_print_color(0, id, "^4[TJ]^3 %s^1 did ^4%s^1 (Tier %d) in ^4%s", name, g_trickName[t], g_trickTier[t], timestr);
	if (sync >= 0)
		client_print_color(id, print_team_default, "^4[TJ]^1 Max ^4%d^1 u/s - avg ^4%d^1 - ^4%d^1 strafes - ^4%d%%^1 sync", maxV, avgV, strafes, sync);
	else
		client_print_color(id, print_team_default, "^4[TJ]^1 Max ^4%d^1 u/s - avg ^4%d^1 u/s", maxV, avgV);

	// a trick made a moment ago is still being saved: no database id yet
	if (g_tuple == Empty_Handle || !g_steam[id][0] || !g_trickDbId[t])
		return;

	new ename[72], query[512];
	sql_escape(name, ename, charsmax(ename));

	new syncs[8];
	if (sync >= 0) num_to_str(sync, syncs, charsmax(syncs)); else copy(syncs, charsmax(syncs), "NULL");
	formatex(query, charsmax(query), "INSERT INTO tj_times (trick_id, map, steamid, name, time_ms, finished_at, max_speed, avg_speed, strafes, sync_pct) VALUES (%d, '%s', '%s', '%s', %d, %d, %d, %d, %d, %s)",
		g_trickDbId[t], g_zoneName[g_trickZone[t]], g_steam[id], ename, ms, get_systime(), maxV, avgV, strafes, syncs);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
	g_didTrick[id] = true;
	reward_check(id);

	save_player(id);

	if (pb)
	{
		new data[4];
		data[0] = id;
		data[1] = get_user_userid(id);
		data[2] = t;
		data[3] = ms;
		formatex(query, charsmax(query), "SELECT COUNT(*) FROM (SELECT MIN(time_ms) AS best FROM tj_times WHERE trick_id=%d GROUP BY steamid) x WHERE x.best < %d", g_trickDbId[t], ms);
		SQL_ThreadQuery(g_tuple, "sql_Rank", query, data, sizeof(data));
	}
}

public sql_Rank(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] SQL error: %s", error);
		return;
	}
	new id = data[0], t = data[2];
	if (!is_user_connected(id) || get_user_userid(id) != data[1] || !SQL_MoreResults(query))
		return;

	new rank = SQL_ReadResult(query, 0) + 1;
	if (rank <= 10)
	{
		new name[32];
		get_user_name(id, name, charsmax(name));
		client_print_color(0, id, "^4[TJ]^3 %s^1 is now ^4#%d^1 on ^4%s^1!", name, rank, g_trickName[t]);
	}
	else
		client_print_color(id, print_team_default, "^4[TJ]^1 Your rank on ^4%s^1: ^4#%d", g_trickName[t], rank);
}

format_ms(ms, out[], len)
{
	if (ms < 0) ms = 0;
	if (ms >= 60000)
		formatex(out, len, "%d:%02d.%03d", ms / 60000, (ms / 1000) % 60, ms % 1000);
	else
		formatex(out, len, "%d.%03ds", ms / 1000, ms % 1000);
}

// =====================================================================
// Players
// =====================================================================
public client_putinserver(id)
{
	if (is_user_bot(id) || is_user_hltv(id))
		return;
	reset_player(id);
	remove_task(id + TASK_HINT);
	set_task(12.0, "task_MenuHint", id + TASK_HINT);
	if (g_rec[id] == Invalid_Array)
		g_rec[id] = ArrayCreate(REC_CELLS, REC_MAX);
	ArrayResize(g_rec[id], REC_MAX);
	g_recHead[id] = 0;
	g_recCount[id] = 0;
	set_task(1.0, "task_LoadPB", TASK_LOADPB + id);
}

// ---------------------------------------------------------------- /speclist
public cmd_SpecList(id)
{
	toggle_speclist(id);
	return PLUGIN_HANDLED;
}

toggle_speclist(id)
{
	g_specList[id] = !g_specList[id];
	client_print_color(id, print_team_default, "^4[TJ]^1 Spectator list %s^1 - shows who is watching you (or the player you watch).", g_specList[id] ? "^4ON" : "^3OFF");
	if (g_specList[id])
		task_SpecList();
	else
		ClearSyncHud(id, g_hudSpec);
}

public task_SpecList()
{
	for (new id = 1; id <= 32; id++)
	{
		if (!g_specList[id] || !is_user_connected(id))
			continue;
		new target = id;
		if (!is_user_alive(id))
		{
			target = pev(id, pev_iuser2);
			if (target < 1 || target > 32 || !is_user_alive(target))
			{
				ClearSyncHud(id, g_hudSpec);
				continue;
			}
		}
		new list[512], len, n, name[32];
		for (new pl = 1; pl <= 32; pl++)
		{
			if (pl == target || !is_user_connected(pl) || is_user_alive(pl) || is_user_bot(pl) || is_user_hltv(pl))
				continue;
			if (pev(pl, pev_iuser2) != target)
				continue;
			new mode = pev(pl, pev_iuser1);
			if (mode < 1 || mode > 4)        // free look / overview don't follow anyone
				continue;
			get_user_name(pl, name, charsmax(name));
			if (n < 12)
				len += formatex(list[len], charsmax(list) - len, "^n%s", name);
			n++;
		}
		if (n > 12)
			len += formatex(list[len], charsmax(list) - len, "^n+%d more", n - 12);
		set_hudmessage(200, 200, 200, 0.80, 0.18, 0, 0.0, 1.1, 0.0, 0.0, -1);
		if (target == id)
			ShowSyncHudMsg(id, g_hudSpec, "Spectating you (%d):%s", n, list);
		else
		{
			get_user_name(target, name, charsmax(name));
			ShowSyncHudMsg(id, g_hudSpec, "Spectating %s (%d):%s", name, n, list);
		}
	}
}

// ------------------------------------------------- no fall / hurt sounds
// ------------------------------------------------- semiclip: walk through
// players, never stand on their heads (crouched or not)
new bool:g_semiOff[33];

// Worn items and third-person cameras are entities. Every worn item makes the viewer's game set up the
// whole player model again, so each is only sent to players who can really see it. /invis hides players too.
#define COS_ENTS      2048
#define COS_FAR       1500.0        // worn items further away than this are not sent
new g_cosOf[COS_ENTS];              // entity -> player wearing it (minus: that player's own camera)
new g_cosCount;
new bool:g_invis[33];               // /invis: don't show me the other players
new g_packFwd;

cos_set(ent, who)
{
	if (ent > 32 && ent < COS_ENTS)
	{
		if (!g_cosOf[ent]) g_cosCount++;
		g_cosOf[ent] = who;
	}
	pack_hook();
}

// before an entity is removed: its number can be used again for something else
cos_free(ent)
{
	if (ent > 32 && ent < COS_ENTS && g_cosOf[ent])
	{
		g_cosOf[ent] = 0;
		g_cosCount--;
	}
}

// the check runs for every entity and every player many times a second: only while it is needed
pack_hook()
{
	new bool:need = g_cosCount > 0 || g_watching > 0;
	for (new id = 1; id <= 32 && !need; id++)
		need = g_invis[id];
	if (need && !g_packFwd)
		g_packFwd = register_forward(FM_AddToFullPack, "fw_PackPre");
	else if (!need && g_packFwd)
	{
		unregister_forward(FM_AddToFullPack, g_packFwd);
		g_packFwd = 0;
	}
}

public fw_PackPre(es, e, ent, host, hostflags, player, pset)
{
	if (host < 1 || host > 32)
		return FMRES_IGNORED;
	if (player)
	{
		// spectators always see the player they watch; replay bots are not for people who are playing
		if (ent == host || !is_user_alive(host))
			return FMRES_IGNORED;
		if (!g_invis[host] && !(ent <= 32 && g_isReplayBot[ent]))
			return FMRES_IGNORED;
	}
	else
	{
		if (ent >= COS_ENTS || !g_cosOf[ent])
			return FMRES_IGNORED;
		new who = g_cosOf[ent];
		if (who < 0)                    // a camera: only for its own player
		{
			if (-who == host) return FMRES_IGNORED;
		}
		else if (who == host)           // your own items: only in third person
		{
			if (g_third[host]) return FMRES_IGNORED;
		}
		else if (is_user_alive(host))
		{
			if (!g_invis[host])
			{
				static Float:a[3], Float:b[3];
				pev(host, pev_origin, a);
				pev(ent, pev_origin, b);
				if (get_distance_f(a, b) < COS_FAR) return FMRES_IGNORED;
			}
		}
		else if (pev(host, pev_iuser1) != 4 || pev(host, pev_iuser2) != who)    // 4 = through their eyes
			return FMRES_IGNORED;
	}
	forward_return(FMV_CELL, 0);
	return FMRES_SUPERCEDE;
}

public cmd_Invis(id)
{
	toggle_invis(id);
	return PLUGIN_HANDLED;
}

toggle_invis(id)
{
	g_invis[id] = !g_invis[id];
	pack_hook();
	client_print_color(id, print_team_default, "^4[TJ]^1 Other players are now %s^1. ^4/invis^1 to switch (bind a key: ^4bind v tj_invis^1).", g_invis[id] ? "^3hidden" : "^4visible");
}

public fw_SemiPre(id)
{
	if (!is_user_alive(id))
		return FMRES_IGNORED;
	for (new pl = 1; pl <= 32; pl++)
	{
		if (pl == id || !is_user_alive(pl) || pev(pl, pev_solid) != SOLID_SLIDEBOX)
			continue;
		set_pev(pl, pev_solid, SOLID_NOT);
		g_semiOff[pl] = true;
	}
	return FMRES_IGNORED;
}

public fw_SemiPost(id)
{
	for (new pl = 1; pl <= 32; pl++)
	{
		if (!g_semiOff[pl])
			continue;
		g_semiOff[pl] = false;
		if (is_user_alive(pl))
			set_pev(pl, pev_solid, SOLID_SLIDEBOX);
	}
	return FMRES_IGNORED;
}

// tell clients other players aren't solid, so prediction doesn't stop or lift you
public fw_SemiPack(es, e, ent, host, hostflags, player, pset)
{
	if (player && ent != host && host >= 1 && host <= 32 && ent >= 1 && ent <= 32
	 && is_user_alive(host) && is_user_alive(ent))
		set_es(es, ES_Solid, SOLID_NOT);
	return FMRES_IGNORED;
}

bool:quiet_sound(const sample[])
{
	return equal(sample, "player/pl_fallpain", 18) || equal(sample, "player/pl_pain", 14)
	    || equal(sample, "player/bhit_", 12) || equal(sample, "player/headshot", 15)
	    || equal(sample, "player/die", 10) || equal(sample, "player/death", 12)
	    || equal(sample, "common/bodysplat", 16);
}

public fw_EmitSound(ent, channel, const sample[], Float:vol, Float:attn, flags, pitch)
{
	if (ent < 1 || ent > 32)
		return FMRES_IGNORED;
	return quiet_sound(sample) ? FMRES_SUPERCEDE : FMRES_IGNORED;
}

// sounds the engine sends directly (player movement, e.g. the hard-landing grunt others hear)
public fw_StartSound(const recipients, const entity, const channel, const sample[], const volume, Float:attenuation, const fFlags, const pitch)
{
	if (entity < 1 || entity > 32)
		return HC_CONTINUE;
	return quiet_sound(sample) ? HC_SUPERCEDE : HC_CONTINUE;
}

// no fall damage at all (no fall deaths, no punch)
public fw_TakeDamage(victim, inflictor, attacker, Float:damage, damagebits)
{
	if (damagebits & DMG_FALL)
		return HAM_SUPERCEDE;
	return HAM_IGNORED;
}

// =====================================================================
// Inventory: /inventory opens the KAYTOS inventory page in the MOTD window
// (signed in with a one-time code), /trade picks a player to trade with.
// Every 8 s: items of everyone online (equip/trade changes made on the
// website show up in-game) and trade notices in chat.
// =====================================================================
public cmd_Inventory(id)
{
	open_inventory(id, "");
	return PLUGIN_HANDLED;
}

open_inventory(id, const with[])
{
	if (items_off(id))
		return;
	if (!g_mysql || g_tuple == Empty_Handle || !g_steam[id][0] || is_user_bot(id))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 The inventory needs the KAYTOS database. Try ^4kaytos.xyz^1.");
		return;
	}
	formatex(g_invCode[id], charsmax(g_invCode[]), "%04x%04x%04x%04x%04x%04x%04x%04x",
		random(65536), random(65536), random(65536), random(65536), random(65536), random(65536), random(65536), random(65536));
	copy(g_invWith[id], charsmax(g_invWith[]), with);
	new name[32], ename[70], q[300], data[2];
	get_user_name(id, name, charsmax(name));
	sql_escape(name, ename, charsmax(ename));
	formatex(q, charsmax(q), "INSERT INTO kt_inv_codes (code, steamid, name, expires) VALUES ('%s', '%s', '%s', %d)", g_invCode[id], g_steam[id], ename, get_systime() + 300);
	data[0] = id;
	data[1] = get_user_userid(id);
	SQL_ThreadQuery(g_tuple, "sql_InvCode", q, data, sizeof(data));
}

public sql_InvCode(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	new id = data[0];
	if (!is_user_connected(id) || get_user_userid(id) != data[1])
		return;
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] Inventory code failed: %s", error);
		client_print_color(id, print_team_default, "^4[TJ]^1 Could not open the inventory right now. Try again, or use ^4kaytos.xyz^1.");
		return;
	}
	new url[200];
	formatex(url, charsmax(url), "%s?c=%s%s%s", INV_URL, g_invCode[id], g_invWith[id][0] ? "&with=" : "", g_invWith[id]);
	show_motd(id, url, "KAYTOS inventory");
	client_print_color(id, print_team_default, "^4[TJ]^1 Inventory opened. Nothing showing? Type ^4cl_disablehtmlmotd 0^1 in the console, or use ^4kaytos.xyz^1.");
}

bool:items_off(id)
{
	if (g_items)
		return false;
	client_print_color(id, print_team_default, "^4[TJ]^1 The inventory is off on the server for now. Your items are safe.");
	return true;
}

show_trade_menu(id)
{
	if (items_off(id))
		return;
	new m = menu_create("\yTrade with...^n\dPick a player on the server", "mh_Trade");
	new name[32], info[8], n;
	for (new pl = 1; pl <= 32; pl++)
	{
		if (pl == id || !is_user_connected(pl) || is_user_bot(pl) || g_isReplayBot[pl] || !g_steam[pl][0])
			continue;
		get_user_name(pl, name, charsmax(name));
		num_to_str(get_user_userid(pl), info, charsmax(info));
		menu_additem(m, name, info);
		n++;
	}
	if (!n)
	{
		menu_destroy(m);
		client_print_color(id, print_team_default, "^4[TJ]^1 Nobody else is on the server. You can trade with friends on ^4/inventory^1 too.");
		return;
	}
	menu_display(id, m, 0);
}

public mh_Trade(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		return PLUGIN_HANDLED;
	}
	new info[8], name[32], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	new pl = find_player("k", str_to_num(info));
	if (!pl || !g_steam[pl][0])
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 That player left.");
		return PLUGIN_HANDLED;
	}
	open_inventory(id, g_steam[pl]);
	return PLUGIN_HANDLED;
}

player_by_steam(const steam[])
{
	for (new pl = 1; pl <= 32; pl++)
		if (is_user_connected(pl) && g_steam[pl][0] && equal(g_steam[pl], steam))
			return pl;
	return 0;
}

public task_Items()
{
	if (!g_mysql || g_tuple == Empty_Handle)
		return;
	new list[1200], len, mask;
	for (new pl = 1; pl <= 32; pl++)
	{
		if (!is_user_connected(pl) || is_user_bot(pl) || g_isReplayBot[pl] || !g_steam[pl][0] || g_steam[pl][0] != 'S')
			continue;
		len += formatex(list[len], charsmax(list) - len, "%s'%s'", len ? "," : "", g_steam[pl]);
		mask |= (1 << (pl - 1));
	}
	if (!mask)
		return;
	new q[1500], data[2];
	data[0] = mask;
	formatex(q, charsmax(q), "SELECT owner, kind, variant, equipped FROM kt_items WHERE owner IN (%s)", list);
	SQL_ThreadQuery(g_tuple, "sql_Items", q, data, sizeof(data));

	new since = g_tradeSince;
	g_tradeSince = get_systime() - 1;
	new t[1700];
	data[1] = since;
	formatex(t, charsmax(t), "SELECT t.id, t.a, t.b, t.status, t.ended_by, t.created, COALESCE((SELECT name FROM tj_players WHERE steamid = t.a), ''), COALESCE((SELECT name FROM tj_players WHERE steamid = t.b), '') FROM kt_trades t WHERE t.updated >= %d AND (t.a IN (%s) OR t.b IN (%s))", since, list, list);
	SQL_ThreadQuery(g_tuple, "sql_TradeNews", t, data, sizeof(data));
}

public sql_Items(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
		return;
	new hat[33], cape[33], pack[33], mask[33], wearHat[33], wearCape[33], wearPack[33], wearMask[33];
	for (new i = 0; i < 33; i++) { wearHat[i] = -1; wearCape[i] = -1; wearPack[i] = -1; wearMask[i] = -1; }
	new owner[35], kind[16], variant[32], isCape;
	while (SQL_MoreResults(query))
	{
		SQL_ReadResult(query, 0, owner, charsmax(owner));
		SQL_ReadResult(query, 1, kind, charsmax(kind));
		SQL_ReadResult(query, 2, variant, charsmax(variant));
		new on = SQL_ReadResult(query, 3);
		new pl = player_by_steam(owner);
		new c = item_index(kind, variant, isCape);
		if (pl && c >= 0)
		{
			if (isCape == 3) { mask[pl] |= (1 << c); if (on) wearMask[pl] = c; }
			else if (isCape == 2) { pack[pl] |= (1 << c); if (on) wearPack[pl] = c; }
			else if (isCape) { cape[pl] |= (1 << c); if (on) wearCape[pl] = c; }
			else { hat[pl] |= (1 << c); if (on) wearHat[pl] = c; }
		}
		SQL_NextRow(query);
	}
	for (new pl = 1; pl <= 32; pl++)
	{
		if (!(data[0] & (1 << (pl - 1))) || !is_user_connected(pl))
			continue;
		new bool:boss = false;
		// the owner can wear everything; a colour he has no item of is not in the database,
		// so only follow the database for him when it names something
		g_hatOwned[pl] = boss ? HAT_ALL : hat[pl];
		g_capeOwned[pl] = boss ? CAPE_ALL : cape[pl];
		if (wearHat[pl] != g_hatWear[pl] && !(boss && wearHat[pl] < 0 && g_hatWear[pl] >= 0 && !(hat[pl] & (1 << g_hatWear[pl]))))
		{
			if (g_hatWear[pl] >= 0 && wearHat[pl] < 0 && !(hat[pl] & (1 << g_hatWear[pl])) && !boss)
				client_print_color(pl, print_team_default, "^4[TJ]^1 Your party hat is not in your inventory any more.");
			g_hatWear[pl] = wearHat[pl];
			if (g_hatWear[pl] >= 0) hat_apply(pl); else hat_remove(pl);
		}
		if (wearCape[pl] != g_capeWear[pl] && !(boss && wearCape[pl] < 0 && g_capeWear[pl] >= 0 && !(cape[pl] & (1 << g_capeWear[pl]))))
		{
			if (g_capeWear[pl] >= 0 && wearCape[pl] < 0 && !(cape[pl] & (1 << g_capeWear[pl])) && !boss)
				client_print_color(pl, print_team_default, "^4[TJ]^1 Your cape is not in your inventory any more.");
			g_capeWear[pl] = wearCape[pl];
			if (g_capeWear[pl] >= 0) cape_apply(pl); else cape_remove(pl);
		}
		g_packOwned[pl] = pack[pl];
		if (wearPack[pl] != g_packWear[pl])
		{
			g_packWear[pl] = wearPack[pl];
			if (g_packWear[pl] >= 0) pack_apply(pl); else { pack_remove(pl); if (g_capeWear[pl] >= 0) cape_apply(pl); }
		}
		g_maskOwned[pl] = mask[pl];
		if (wearMask[pl] != g_maskWear[pl])
		{
			g_maskWear[pl] = wearMask[pl];
			if (g_maskWear[pl] >= 0) mask_apply(pl); else mask_remove(pl);
		}
	}
}

// =====================================================================
// Getting items
//  - Rainbow and Gold party hat: 0.01 % each, every minute you actually play
//  - regular party hats (red, yellow, green, blue, purple): a roll every
//    20 active minutes, 10 %, at most 3 a week
//  - 100 finished tricks: all five regular party hats (once)
//  - a trick finished in every tier 1-7: White party hat (once)
//  - 10 Tier 7 tricks finished: Black party hat (once)
//  - capes: only from admins (client admin page, or kt_give in the console)
// =====================================================================
item_grant(id, const steam[], const kind[], const variant[], const source[], const note[], announce)
{
	if (!g_mysql || g_tuple == Empty_Handle)
		return;
	new q[700], enote[200], data[4];
	sql_escape(note, enote, charsmax(enote));
	new t = get_systime();
	if (equal(source, "drop") && announce == 1)     // regular drop: weekly cap
		formatex(q, charsmax(q), "INSERT INTO kt_items (owner, kind, variant, serial, source, note, created) SELECT '%s', '%s', '%s', COALESCE(MAX(serial), 0) + 1, '%s', '%s', %d FROM kt_items WHERE kind = '%s' AND variant = '%s' HAVING (SELECT COUNT(*) FROM kt_items WHERE owner = '%s' AND source = 'drop' AND variant IN ('red','yellow','green','blue','purple') AND created > %d) < %d",
			steam, kind, variant, source, enote, t, kind, variant, steam, t - 7 * 86400, DROP_WEEK);
	else
		formatex(q, charsmax(q), "INSERT INTO kt_items (owner, kind, variant, serial, source, note, created, tradable) SELECT '%s', '%s', '%s', COALESCE(MAX(serial), 0) + 1, '%s', '%s', %d, %d FROM kt_items WHERE kind = '%s' AND variant = '%s'",
			steam, kind, variant, source, enote, t, 1, kind, variant);
	data[0] = id;
	data[1] = id ? get_user_userid(id) : 0;
	data[2] = announce;
	data[3] = equal(kind, "pack") ? 100 : equal(kind, "hat") ? hat_index(variant) : -1;
	SQL_ThreadQuery(g_tuple, "sql_ItemGrant", q, data, sizeof(data));
}

public sql_ItemGrant(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] Giving an item failed: %s", error);
		return;
	}
	new id = data[0];
	if (!SQL_AffectedRows(query) || !id || !is_user_connected(id) || get_user_userid(id) != data[1] || data[3] < 0)
		return;
	new name[32], title[32];
	get_user_name(id, name, charsmax(name));
	if (data[3] == 100)
		copy(title, charsmax(title), "Rainbow Backpack");
	else
	{
		hat_title(data[3], title, charsmax(title));
		add(title, charsmax(title), " Party Hat");
	}
	switch (data[2])
	{
		case 1: client_print_color(0, id, "^4[KAYTOS]^3 %s^1 found a ^4%s^1 while playing!", name, title);
		case 2:
		{
			strtoupper(title);
			client_print_color(0, id, "^4[KAYTOS] ^3%s^4 FOUND A %s!^1 (0.01%% drop)", name, title);
			client_cmd(0, "spk ^"buttons/bell1^"");
		}
		case 3: client_print_color(0, id, "^4[KAYTOS]^3 %s^1 unlocked the ^4%s^1!", name, title);
	}
	if (data[2])
		client_print_color(id, print_team_default, "^4[TJ]^1 It is in your ^4/inventory^1 - put it on there.");
}

public task_Drops()
{
	for (new id = 1; id <= 32; id++)
	{
		if (!is_user_alive(id) || is_user_bot(id) || g_isReplayBot[id] || !g_steam[id][0] || g_steam[id][0] != 'S')
			continue;
		new Float:o[3];
		pev(id, pev_origin, o);
		new bool:moved = get_distance_f(o, g_dropPos[id]) > 150.0;
		g_dropPos[id] = o;
		if (!moved && !g_didTrick[id])
			continue;                       // AFK minutes do not count
		g_didTrick[id] = false;
		g_actMin[id]++;
		if (random_num(1, RARE_IN) == 1)
			item_grant(id, g_steam[id], "hat", "rainbow", "drop", "0.01% drop while playing", 2);
		if (random_num(1, RARE_IN) == 1)
			item_grant(id, g_steam[id], "hat", "gold", "drop", "0.01% drop while playing", 2);
		if (random_num(1, RARE_IN) == 1)
			item_grant(id, g_steam[id], "pack", "rainbow", "drop", "0.01% drop while playing", 2);
		if (g_actMin[id] % DROP_EVERY == 0 && random_num(1, 100) <= DROP_CHANCE)
			item_grant(id, g_steam[id], "hat", g_regular[random(sizeof(g_regular))], "drop", "Dropped while playing", 1);
	}
}

public task_RewardJoin(tid)
{
	new id = tid - TASK_DROPS;
	if (is_user_connected(id))
		reward_check(id);
}

reward_check(id)
{
	if (!g_items || !g_mysql || g_tuple == Empty_Handle || !g_steam[id][0] || g_steam[id][0] != 'S')
		return;
	new q[700], data[2];
	formatex(q, charsmax(q), "SELECT (SELECT COUNT(*) FROM tj_times WHERE steamid = '%s'), (SELECT COUNT(DISTINCT k.tier) FROM tj_times x JOIN tj_tricks k ON k.id = x.trick_id WHERE x.steamid = '%s' AND k.tier BETWEEN 1 AND 7), (SELECT COUNT(*) FROM tj_times x JOIN tj_tricks k ON k.id = x.trick_id WHERE x.steamid = '%s' AND k.tier = 7), (SELECT GROUP_CONCAT(reward) FROM kt_rewards WHERE steamid = '%s')",
		g_steam[id], g_steam[id], g_steam[id], g_steam[id]);
	data[0] = id;
	data[1] = get_user_userid(id);
	SQL_ThreadQuery(g_tuple, "sql_RewardCheck", q, data, sizeof(data));
}

public sql_RewardCheck(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	new id = data[0];
	if (failstate != TQUERY_SUCCESS || !is_user_connected(id) || get_user_userid(id) != data[1] || !SQL_MoreResults(query))
		return;
	new runs = SQL_ReadResult(query, 0), tiers = SQL_ReadResult(query, 1), t7 = SQL_ReadResult(query, 2), have[200];
	SQL_ReadResult(query, 3, have, charsmax(have));
	if (runs >= 100 && containi(have, "runs100") == -1)
		reward_give(id, "runs100");
	if (tiers >= 7 && containi(have, "white") == -1)
		reward_give(id, "white");
	if (t7 >= 10 && containi(have, "black") == -1)
		reward_give(id, "black");
}

// mark the reward first (only once per player), then hand out the items
reward_give(id, const reward[])
{
	new q[300], data[3];
	formatex(q, charsmax(q), "INSERT IGNORE INTO kt_rewards (steamid, reward, created) VALUES ('%s', '%s', %d)", g_steam[id], reward, get_systime());
	data[0] = id;
	data[1] = get_user_userid(id);
	data[2] = equal(reward, "runs100") ? 0 : equal(reward, "white") ? 1 : 2;
	SQL_ThreadQuery(g_tuple, "sql_RewardGive", q, data, sizeof(data));
}

public sql_RewardGive(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	new id = data[0];
	if (failstate != TQUERY_SUCCESS || !SQL_AffectedRows(query) || !is_user_connected(id) || get_user_userid(id) != data[1])
		return;
	new name[32];
	get_user_name(id, name, charsmax(name));
	switch (data[2])
	{
		case 0:
		{
			for (new i = 0; i < sizeof(g_regular); i++)
				item_grant(id, g_steam[id], "hat", g_regular[i], "reward", "100 tricks done", 0);
			client_print_color(0, id, "^4[KAYTOS]^3 %s^1 has done ^4100 tricks^1 and got all five regular ^4Party Hats^1!", name);
			client_print_color(id, print_team_default, "^4[TJ]^1 They are in your ^4/inventory^1.");
		}
		case 1: item_grant(id, g_steam[id], "hat", "white", "reward", "A trick in every tier 1-7", 3);
		case 2: item_grant(id, g_steam[id], "hat", "black", "reward", "10 Tier 7 tricks", 3);
	}
}

// server console: kt_give <steamid> <hat|cape|all> [variant] [count]
//   kt_give STEAM_0:0:123 all 20          every hat and cape, 20 of each
//   kt_give STEAM_0:0:123 hat gold 2      two gold party hats
//   kt_give STEAM_0:0:123 cape blue-knife
public srv_Give()
{
	new steam[35], kind[8], a3[32], a4[8];
	read_argv(1, steam, charsmax(steam));
	read_argv(2, kind, charsmax(kind));
	read_argv(3, a3, charsmax(a3));
	read_argv(4, a4, charsmax(a4));
	if (!equal(steam, "STEAM_", 6) || containi(steam, "'") != -1)
	{
		server_print("[TJ] kt_give ^"<steamid>^" <hat|cape|pack|mask|all> [variant] [count]   (SteamID in quotes)");
		return PLUGIN_HANDLED;
	}
	new made;
	if (equali(kind, "all"))
	{
		new count = clamp(str_to_num(a3), 1, 50);
		for (new n = 0; n < count; n++)
		{
			item_grant(0, steam, "pack", "rainbow", "grant", "Server console", 0);
			item_grant(0, steam, "pack", "unique", "grant", "Server console", 0);
			item_grant(0, steam, "pack", "shell", "grant", "Server console", 0);
			item_grant(0, steam, "mask", "gas", "grant", "Server console", 0);
			made += 4;
			for (new c = 0; c < sizeof(g_hatName); c++) { item_grant(0, steam, "hat", g_hatName[c], "grant", "Server console", 0); made++; }
			for (new c = 0; c < sizeof(g_capeColor); c++)
				for (new e = 0; e < sizeof(g_capeEmb); e++)
				{
					new v[24];
					formatex(v, charsmax(v), "%s-%s", g_capeColor[c], g_capeEmb[e]);
					item_grant(0, steam, "cape", v, "grant", "Server console", 0);
					made++;
				}
		}
	}
	else
	{
		new isCape, count = clamp(str_to_num(a4), 1, 50);
		if (item_index(kind, a3, isCape) < 0)
		{
			server_print("[TJ] Unknown item: %s %s", kind, a3);
			return PLUGIN_HANDLED;
		}
		for (new n = 0; n < count; n++) { item_grant(0, steam, isCape == 3 ? "mask" : isCape == 2 ? "pack" : isCape ? "cape" : "hat", a3, "grant", "Server console", 0); made++; }
	}
	server_print("[TJ] Giving %d item(s) to %s.", made, steam);
	return PLUGIN_HANDLED;
}

bool:trade_seen(key)
{
	for (new i = 0; i < sizeof(g_tradeSeen); i++)
		if (g_tradeSeen[i] == key)
			return true;
	g_tradeSeen[g_tradeSeenPos] = key;
	g_tradeSeenPos = (g_tradeSeenPos + 1) % sizeof(g_tradeSeen);
	return false;
}

public sql_TradeNews(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
		return;
	new a[35], b[35], status[16], ended[35], an[64], bn[64];
	while (SQL_MoreResults(query))
	{
		new tid = SQL_ReadResult(query, 0);
		SQL_ReadResult(query, 1, a, charsmax(a));
		SQL_ReadResult(query, 2, b, charsmax(b));
		SQL_ReadResult(query, 3, status, charsmax(status));
		SQL_ReadResult(query, 4, ended, charsmax(ended));
		new created = SQL_ReadResult(query, 5);
		SQL_ReadResult(query, 6, an, charsmax(an));
		SQL_ReadResult(query, 7, bn, charsmax(bn));
		SQL_NextRow(query);
		new pa = player_by_steam(a), pb = player_by_steam(b);
		if (equal(status, "open"))
		{
			if (created >= data[1] && pb && !trade_seen(tid * 4))
				client_print_color(pb, print_team_default, "^4[TJ] %s^1 wants to trade with you! Type ^4/inventory^1 and open ^4Trades^1.", an[0] ? an : "Someone");
		}
		else if (equal(status, "done"))
		{
			if (trade_seen(tid * 4 + 1))
				continue;
			if (pa) client_print_color(pa, print_team_default, "^4[TJ]^1 Trade with ^4%s^1 is done! Your new items are in ^4/inventory^1.", bn[0] ? bn : "them");
			if (pb) client_print_color(pb, print_team_default, "^4[TJ]^1 Trade with ^4%s^1 is done! Your new items are in ^4/inventory^1.", an[0] ? an : "them");
		}
		else if (equal(status, "cancelled"))
		{
			if (trade_seen(tid * 4 + 2))
				continue;
			if (pa && !equal(ended, a)) client_print_color(pa, print_team_default, "^4[TJ]^1 Your trade with ^4%s^1 was cancelled.", bn[0] ? bn : "them");
			if (pb && !equal(ended, b)) client_print_color(pb, print_team_default, "^4[TJ]^1 Your trade with ^4%s^1 was cancelled.", an[0] ? an : "them");
		}
	}
}

public task_Ad()
{
	client_print_color(0, print_team_default, "^4[KAYTOS]^1 Stats, tricks, replays and the KAYTOS client: ^4www.kaytos.xyz");
}

public task_MenuHint(tid)
{
	new id = tid - TASK_HINT;
	if (is_user_connected(id))
		client_print_color(id, print_team_default, "^4[TJ]^1 Press ^4N^1 for the menu (or ^4/menu^1). Own key: ^4bind <key> tj_menu^1");
}

public client_disconnected(id)
{
	g_lvN[id] = 0; g_lvHead[id] = 0; g_lvLast[id] = 0.0; g_lvTrick[id] = -1;
	remove_task(id + TASK_DROPS);
	g_specList[id] = false;
	g_tjAdmin[id] = false;
	g_hook[id] = false;
	g_hookAir[id] = false;
	g_hookStill[id] = 0.0;
	remove_task(id + TASK_HINT);
	hat_remove(id);
	cape_remove(id);
	pack_remove(id);
	g_packOwned[id] = 0;
	g_packWear[id] = -1;
	mask_remove(id);
	g_maskOwned[id] = 0;
	g_maskWear[id] = -1;
	g_speedOn[id] = false;
	g_pre[id] = 0.0;
	g_capeOwned[id] = 0;
	g_capeWear[id] = -1;
	cam_off(id);
	g_third[id] = false;
	g_invis[id] = false;
	pack_hook();
	g_hatOwned[id] = 0;
	g_hatWear[id] = -1;
	if (g_saveTrick[id] >= 0)
		save_replay(id);         // don't lose a #1 run if they leave right away
	remove_task(TASK_REPSAVE + id);
	remove_task(TASK_PUTBACK + id);
	remove_task(TASK_DTP + id);
	if (g_inDuel[id] >= 0)
		duel_leave(id, "left the server");
	stop_replay(id, false, false);
	// a replay bot left: whoever watched it goes back into the game
	if (g_isReplayBot[id])
	{
		g_isReplayBot[id] = false;
		for (new v = 1; v <= 32; v++)
			if (v != id && g_bot[v] == id)
			{
				g_bot[v] = 0;
				stop_replay(v, false);
			}
	}
	if (g_rec[id] != Invalid_Array)
		ArrayDestroy(g_rec[id]);
	g_recCount[id] = 0;
	reset_player(id);
	remove_task(TASK_LOADPB + id);
	remove_task(TASK_EQUIP + id);
}

reset_player(id)
{
	for (new t = 0; t < MAX_TRICKS; t++)
		g_pbMs[id][t] = 0;
	clear_history(id);
	g_lastPoly[id] = -1;
	g_selTrick[id] = -1;
	g_viewTrick[id] = -1;
	g_noclip[id] = false;
	g_cpHave[id] = false;
	g_gun[id][0] = g_gun[id][1] = -1;
	g_specSaved[id] = false;
	g_god[id] = true;           // godmode is always on
	g_hideKnife[id] = false;
	g_showName[id] = true;
	g_showAll[id] = false;
	g_editing[id] = false;
	g_editLen[id] = 0;
	g_markTrg[id] = 0;
	g_hasCorner[id] = false;
	g_steam[id][0] = 0;
	g_fpsBad[id][0] = 0;
	g_fpsBad[id][1] = 0;
	g_rateTry[id] = 0;
}

public task_LoadPB(taskid)
{
	new id = taskid - TASK_LOADPB;
	if (!is_user_connected(id))
		return;

	get_user_authid(id, g_steam[id], charsmax(g_steam[]));
	if (equal(g_steam[id], "STEAM_ID_PENDING") || !g_steam[id][0])
	{
		g_steam[id][0] = 0;
		set_task(2.0, "task_LoadPB", taskid);
		return;
	}

	if (g_tuple == Empty_Handle)
		return;

	new query[256];
	save_player(id);
	apply_admin(id);

	new data[2];
	data[0] = id;
	data[1] = get_user_userid(id);
	formatex(query, charsmax(query), "SELECT trick_id, MIN(time_ms) FROM tj_times WHERE steamid='%s' AND map IN (%s) GROUP BY trick_id", g_steam[id], g_mapList);
	SQL_ThreadQuery(g_tuple, "sql_LoadPB", query, data, sizeof(data));
	hat_load(id);
	g_actMin[id] = 0;
	g_didTrick[id] = false;
	set_task(15.0, "task_RewardJoin", id + TASK_DROPS);
}

public sql_LoadPB(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] SQL error: %s", error);
		return;
	}
	new id = data[0];
	if (!is_user_connected(id) || get_user_userid(id) != data[1])
		return;

	while (SQL_MoreResults(query))
	{
		new t = trick_by_dbid(SQL_ReadResult(query, 0));
		if (t != -1)
		{
			new ms = SQL_ReadResult(query, 1);
			if (g_pbMs[id][t] == 0 || ms < g_pbMs[id][t])
				g_pbMs[id][t] = ms;
		}
		SQL_NextRow(query);
	}
}

trick_by_dbid(dbid)
{
	for (new t = 0; t < g_trickCount; t++)
		if (g_trickDbId[t] == dbid)
			return t;
	return -1;
}

public fw_Spawn_Post(id)
{
	if (!is_user_alive(id) || g_isReplayBot[id])
		return HAM_IGNORED;

	hook_stop(id);
	clear_history(id);
	g_noclip[id] = false;
	set_user_noclip(id, 0);
	set_task(0.1, "task_Equip", TASK_EQUIP + id);
	if (g_hatWear[id] >= 0)
		hat_apply(id);
	if (g_capeWear[id] >= 0)
		cape_apply(id);
	if (g_packWear[id] >= 0)
		pack_apply(id);
	if (g_maskWear[id] >= 0)
		mask_apply(id);
	if (g_third[id])
		cam_on(id);
	if (g_hub && g_pZone[id] >= 0)
		set_task(0.15, "task_ZoneSpawn", TASK_ZSPAWN + id);
	return HAM_IGNORED;
}

public fw_UspDeploy(weapon)
{
	if (!g_uspReady || !pev_valid(weapon))
		return HAM_IGNORED;
	new id = get_member(weapon, m_pPlayer);
	if (id < 1 || id > 32 || !is_user_alive(id))
		return HAM_IGNORED;
	set_pev(id, pev_viewmodel2, USP_V_MODEL);
	set_pev(id, pev_weaponmodel2, USP_P_MODEL);
	return HAM_IGNORED;
}

public fw_Killed_Post(victim, attacker, shouldgib)
{
	if (victim >= 1 && victim <= 32)
	{
		hat_remove(victim);
		cape_remove(victim);
		pack_remove(victim);
		mask_remove(victim);
		cam_off(victim);
		hook_stop(victim);
	}
}

public task_ZoneSpawn(taskid)
{
	new id = taskid - TASK_ZSPAWN;
	if (is_user_alive(id) && g_pZone[id] >= 0 && g_inDuel[id] < 0 && g_playTrick[id] < 0)
		tp_to(id, g_zoneSpawn[g_pZone[id]]);
}

public task_Equip(taskid)
{
	new id = taskid - TASK_EQUIP;
	if (!is_user_alive(id))
		return;

	strip_user_weapons(id);
	give_item(id, "weapon_knife");
	give_guns(id);
	set_user_godmode(id, g_god[id] ? 1 : 0);
}

public task_Respawn()
{
	if (!get_pcvar_num(cv_respawn))
		return;

	for (new id = 1; id <= 32; id++)
	{
		if (!is_user_connected(id) || is_user_alive(id))
			continue;
		if (get_pdata_int(id, OFS_iJoining, XO_PLAYER) != 0)
			continue;
		new CsTeams:team = cs_get_user_team(id);
		if (team == CS_TEAM_T || team == CS_TEAM_CT)
			ExecuteHamB(Ham_CS_RoundRespawn, id);
	}
}

public fw_KnifeDeploy_Post(ent)
{
	if (!pev_valid(ent))
		return HAM_IGNORED;
	new id = get_pdata_cbase(ent, OFS_pPlayer, XO_WEAPON);
	if (id >= 1 && id <= 32 && g_hideKnife[id])
		entity_set_string(id, EV_SZ_viewmodel, "");
	return HAM_IGNORED;
}

// =====================================================================
// Hook: hold +hook to fly fast to where you aim. Tricks don't count
// while hooking (history is cleared), and it is off in duels.
// =====================================================================
public cmd_HookOn(id)
{
	if (!is_user_alive(id) || g_isReplayBot[id])
		return PLUGIN_HANDLED;
	if (g_inDuel[id] >= 0)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 No hook in duels.");
		return PLUGIN_HANDLED;
	}
	new Float:start[3], Float:view[3], Float:ang[3], Float:dir[3], Float:end[3];
	pev(id, pev_origin, start);
	pev(id, pev_view_ofs, view);
	xs_vec_add(start, view, start);
	pev(id, pev_v_angle, ang);
	angle_vector(ang, ANGLEVECTOR_FORWARD, dir);
	xs_vec_mul_scalar(dir, 8192.0, end);
	xs_vec_add(start, end, end);

	new tr = create_tr2();
	engfunc(EngFunc_TraceLine, start, end, IGNORE_MONSTERS, id, tr);
	new Float:frac;
	get_tr2(tr, TR_flFraction, frac);
	get_tr2(tr, TR_vecEndPos, g_hookPos[id]);
	free_tr2(tr);
	if (frac >= 1.0)
		xs_vec_copy(end, g_hookPos[id]);       // nothing hit: pull toward the far point anyway

	if (g_hook[id] && is_user_connected(id))   // re-hook while still hooked: drop the old beam
	{
		message_begin(MSG_BROADCAST, SVC_TEMPENTITY);
		write_byte(TE_KILLBEAM);
		write_short(id);
		message_end();
	}
	g_hook[id] = true;
	g_hookAir[id] = false;
	g_hookStill[id] = 0.0;
	set_pev(id, pev_flags, pev(id, pev_flags) & ~FL_ONGROUND);
	hook_pull(id);
	clear_history(id);
	// beam from the player to the hook point; killed on release
	message_begin(MSG_BROADCAST, SVC_TEMPENTITY);
	write_byte(TE_BEAMENTPOINT);
	write_short(id);
	engfunc(EngFunc_WriteCoord, g_hookPos[id][0]);
	engfunc(EngFunc_WriteCoord, g_hookPos[id][1]);
	engfunc(EngFunc_WriteCoord, g_hookPos[id][2]);
	write_short(g_beam);
	write_byte(0);        // start frame
	write_byte(0);        // frame rate
	write_byte(250);      // life (25 s; killed on release)
	write_byte(10);       // width
	write_byte(0);        // noise
	write_byte(90);       // r
	write_byte(230);      // g
	write_byte(250);      // b
	write_byte(200);      // brightness
	write_byte(0);        // scroll
	message_end();
	return PLUGIN_HANDLED;
}

public cmd_HookOff(id)
{
	hook_stop(id);
	return PLUGIN_HANDLED;
}

hook_stop(id)
{
	if (!g_hook[id])
		return;
	g_hook[id] = false;
	g_hookAir[id] = is_user_alive(id) != 0;
	g_hookStill[id] = 0.0;
	if (g_hookAir[id])
		client_print(id, print_center, "Stand still to start tricks again");
	clear_history(id);
	if (is_user_connected(id))
	{
		message_begin(MSG_BROADCAST, SVC_TEMPENTITY);
		write_byte(TE_KILLBEAM);
		write_short(id);
		message_end();
	}
}

hook_pull(id)
{
	new Float:org[3], Float:vel[3];
	pev(id, pev_origin, org);
	xs_vec_sub(g_hookPos[id], org, vel);
	new Float:dist = xs_vec_len(vel);
	if (dist < 48.0)
	{
		set_pev(id, pev_velocity, Float:{0.0, 0.0, 0.0});     // hang at the point
		return;
	}
	new Float:speed = get_pcvar_float(g_cvHookSpeed);
	if (speed > dist * 10.0)
		speed = dist * 10.0;                                  // ease in, don't overshoot
	xs_vec_mul_scalar(vel, speed / dist, vel);
	if ((pev(id, pev_flags) & FL_ONGROUND) && vel[2] < 200.0 && g_hookPos[id][2] > org[2] - 16.0)
		vel[2] = 200.0;                                       // unstick from the floor
	set_pev(id, pev_velocity, vel);
}

// pull before the player's movement runs, so it acts this frame and beats ground friction
public fw_HookPre(id)
{
	if (g_hook[id] && is_user_alive(id) && g_inDuel[id] < 0)
		hook_pull(id);
	return FMRES_IGNORED;
}

toggle_noclip(id)
{
	if (!g_noclip[id] && duel_blocks(id, "Noclip"))
		return;
	if (!is_user_alive(id))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You must be alive to use noclip.");
		return;
	}
	g_noclip[id] = !g_noclip[id];
	set_user_noclip(id, g_noclip[id] ? 1 : 0);
	clear_history(id);
	if (g_noclip[id])
		client_print_color(id, print_team_default, "^4[TJ]^1 Noclip ^4ON^1 - tricks don't count while in noclip.");
	else
		client_print_color(id, print_team_default, "^4[TJ]^1 Noclip ^3OFF");
}

// Save where you stand, where you look and whether you are crouched.
save_cp(id)
{
	if (!is_user_alive(id))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You must be alive to save a checkpoint.");
		return;
	}
	pev(id, pev_origin, g_cpPos[id]);
	pev(id, pev_v_angle, g_cpAng[id]);
	g_cpAng[id][2] = 0.0;
	g_cpDuck[id] = bool:(pev(id, pev_flags) & FL_DUCKING);
	g_cpHave[id] = true;
	client_print_color(id, print_team_default, "^4[TJ]^1 Checkpoint saved%s.", g_cpDuck[id] ? " ^4(crouched)^1" : "");
}

// Back to the checkpoint exactly as it was saved, standing still.
go_cp(id)
{
	// in a duel: fine while it runs (it starts the trick over), not during the ready check / countdown
	if (g_inDuel[id] >= 0 && (g_dState[g_inDuel[id]] == DS_READY || g_dState[g_inDuel[id]] == DS_COUNT))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 Wait for the duel to start.");
		return;
	}
	if (!is_user_alive(id))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You must be alive.");
		return;
	}
	if (!g_cpHave[id])
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 No checkpoint yet - save one first (^4/cp^1).");
		return;
	}

	// noclip off so the attempt counts; a teleport starts a fresh trick
	if (g_noclip[id] || pev(id, pev_movetype) == MOVETYPE_NOCLIP)
	{
		g_noclip[id] = false;
		set_user_noclip(id, 0);
	}
	clear_history(id);

	new Float:zero[3], Float:view[3], flags = pev(id, pev_flags);
	if (g_cpDuck[id])
	{
		// crouch first, so the smaller box fits where it was saved
		set_pev(id, pev_flags, flags | FL_DUCKING);
		engfunc(EngFunc_SetSize, id, Float:{-16.0, -16.0, -18.0}, Float:{16.0, 16.0, 18.0});
		view[2] = 12.0;
	}
	else
	{
		set_pev(id, pev_flags, flags & ~FL_DUCKING);
		engfunc(EngFunc_SetSize, id, Float:{-16.0, -16.0, -36.0}, Float:{16.0, 16.0, 36.0});
		view[2] = 17.0;
	}
	set_pev(id, pev_view_ofs, view);
	set_pev(id, pev_velocity, zero);
	set_pev(id, pev_basevelocity, zero);
	set_pev(id, pev_flFallVelocity, 0.0);
	engfunc(EngFunc_SetOrigin, id, g_cpPos[id]);

	new Float:ang[3];
	ang[0] = g_cpAng[id][0];
	ang[1] = g_cpAng[id][1];
	set_pev(id, pev_v_angle, ang);
	set_pev(id, pev_angles, ang);
	set_pev(id, pev_punchangle, zero);
	set_pev(id, pev_fixangle, 1);
}

toggle_god(id)
{
	// /god: godmode is always on, just make sure it is
	g_god[id] = true;
	if (is_user_alive(id))
		set_user_godmode(id, 1);
	client_print_color(id, print_team_default, "^4[TJ]^1 Godmode is always ^4ON^1 on this server.");
}

toggle_knife(id)
{
	g_hideKnife[id] = !g_hideKnife[id];
	if (is_user_alive(id) && get_user_weapon(id) == CSW_KNIFE)
		entity_set_string(id, EV_SZ_viewmodel, g_hideKnife[id] ? "" : "models/v_knife.mdl");
	client_print_color(id, print_team_default, "^4[TJ]^1 Knife is now %s", g_hideKnife[id] ? "^4hidden" : "^3visible");
}

goto_trick(id, t)
{
	if (duel_blocks(id, "/start"))
		return;
	if (t < 0 || t >= g_trickCount || !g_trickActive[t])
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 Pick a trick first: ^4/tj");
		return;
	}
	if (!is_user_alive(id))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You must be alive.");
		return;
	}

	g_selTrick[id] = t;
	if (g_hub) g_pZone[id] = g_trickZone[t];
	if (g_noclip[id])
	{
		g_noclip[id] = false;
		set_user_noclip(id, 0);
	}
	clear_history(id);

	new Float:origin[3], Float:angles[3], Float:zero[3];
	origin[0] = g_trickStart[t][0];
	origin[1] = g_trickStart[t][1];
	origin[2] = g_trickStart[t][2];
	angles[1] = g_trickStart[t][3];

	set_pev(id, pev_velocity, zero);
	engfunc(EngFunc_SetOrigin, id, origin);
	set_pev(id, pev_angles, angles);
	set_pev(id, pev_v_angle, angles);
	set_pev(id, pev_fixangle, 1);

	new names[256];
	route_names(g_trickRoute[t], g_trickLen[t], names, charsmax(names));
	client_print_color(id, print_team_default, "^4[TJ]^1 ^4%s^1 (Tier %d): %s", g_trickName[t], g_trickTier[t], names);
}

bool:is_tadmin(id)
{
	return bool:(get_user_flags(id) & TADMIN_FLAG);
}

// =====================================================================
// Commands
// =====================================================================
public cmd_Say(id)
{
	new msg[64];
	read_args(msg, charsmax(msg));
	remove_quotes(msg);
	trim(msg);

	if (msg[0] != '/' && msg[0] != '!')
		return all_chat(id);

	new cmd[32], rest[32];
	strtok(msg[1], cmd, charsmax(cmd), rest, charsmax(rest), ' ');

	if (equali(cmd, "tj") || equali(cmd, "menu"))
		show_main(id);
	else if (equali(cmd, "tricks") || equali(cmd, "trick"))
		open_tricks(id);
	else if (equali(cmd, "speclist") || equali(cmd, "specs") || equali(cmd, "spectators"))
		toggle_speclist(id);
	else if (equali(cmd, "hook"))
		client_print_color(id, print_team_default, "^4[TJ]^1 Hook: hold a key bound to ^4+hook^1 - type in console: ^4bind mouse3 +hook^1 (or any key). After hooking, stand still to start tricks again.");
	else if (equali(cmd, "spec") || equali(cmd, "spectate") || equali(cmd, "afk"))
		go_spec(id);
	else if (equali(cmd, "back") || equali(cmd, "unspec") || equali(cmd, "join"))
		go_back(id);
	else if (equali(cmd, "guns") || equali(cmd, "gun") || equali(cmd, "weapons") || equali(cmd, "wep"))
		show_guns(id);
	else if (equali(cmd, "duel") || equali(cmd, "1v1") || equali(cmd, "challenge"))
		duel_menu(id);
	else if (equali(cmd, "speed") || equali(cmd, "speedometer") || equali(cmd, "pre"))
		toggle_speed(id);
	else if (equali(cmd, "3rd") || equali(cmd, "thirdperson") || equali(cmd, "3rdperson") || equali(cmd, "cam"))
		toggle_third(id);
	else if (equali(cmd, "invis") || equali(cmd, "hide") || equali(cmd, "hideplayers"))
		toggle_invis(id);
	else if (equali(cmd, "inventory") || equali(cmd, "inv") || equali(cmd, "items") || equali(cmd, "i"))
		open_inventory(id, "");
	else if (equali(cmd, "trade") || equali(cmd, "trades"))
		show_trade_menu(id);
	else if (equali(cmd, "cape") || equali(cmd, "capes") || equali(cmd, "hat") || equali(cmd, "hats") || equali(cmd, "partyhat"))
	{
		if (g_items)
			client_print_color(id, print_team_default, "^4[TJ]^1 Hats and capes are put on in your ^4/inventory^1 now.");
		open_inventory(id, "");
	}
	else if (equali(cmd, "hub") || equali(cmd, "lobby"))
		go_hub(id);
	else if (equali(cmd, "maps") || equali(cmd, "world") || equali(cmd, "zones"))
		show_maps(id);
	else if (equali(cmd, "accept") || equali(cmd, "acc"))
		duel_answer(id, true);
	else if (equali(cmd, "decline") || equali(cmd, "deny"))
		duel_answer(id, false);
	else if ((equali(cmd, "ready") || equali(cmd, "rdy")) && g_inDuel[id] >= 0)
		duel_set_ready(id);
	else if ((equali(cmd, "r") || equali(cmd, "restart")) && g_inDuel[id] >= 0)
		duel_restart(id);
	else if (equali(cmd, "replay") || equali(cmd, "replays") || equali(cmd, "rp"))
		show_rep_tiers(id);
	else if (equali(cmd, "cp") || equali(cmd, "checkpoint") || equali(cmd, "save"))
		save_cp(id);
	else if (equali(cmd, "gc") || equali(cmd, "gcp") || equali(cmd, "tp") || equali(cmd, "gocheck") || equali(cmd, "teleport"))
		go_cp(id);
	else if (equali(cmd, "noclip") || equali(cmd, "nc"))
		toggle_noclip(id);
	else if (equali(cmd, "god") || equali(cmd, "godmode"))
		toggle_god(id);
	else if (equali(cmd, "toggleknife") || equali(cmd, "knife"))
		toggle_knife(id);
	else if (equali(cmd, "start") || equali(cmd, "restart"))
		goto_trick(id, g_selTrick[id]);
	else if (equali(cmd, "top"))
	{
		if (g_selTrick[id] >= 0 && g_trickActive[g_selTrick[id]])
			show_top(id, g_selTrick[id]);
		else
			client_print_color(id, print_team_default, "^4[TJ]^1 Pick a trick first: ^4/tj");
	}
	else if (equali(cmd, "tadmin"))
	{
		if (is_tadmin(id))
			show_admin(id);
		else
			client_print_color(id, print_team_default, "^4[TJ]^1 Only TAdmins can create tricks.");
	}
	else
		return all_chat(id);

	return PLUGIN_HANDLED;
}

// All chat: alive, dead and spectators all see each other's messages.
// say_team still goes only to your own team.
all_chat(id)
{
	new msg[192];
	read_args(msg, charsmax(msg));
	remove_quotes(msg);
	trim(msg);
	if (!msg[0])
		return PLUGIN_HANDLED;
	if (msg[0] == '@')
		return PLUGIN_CONTINUE;      // admin chat (adminchat.amxx)
	for (new i = 0; msg[i]; i++)
		if (msg[i] < 32) msg[i] = ' ';

	new cmd[12];
	read_argv(0, cmd, charsmax(cmd));
	new bool:team = equali(cmd, "say_team") != 0;
	new myteam = get_user_team(id);
	new bool:spec = myteam != 1 && myteam != 2;

	new name[32];
	get_user_name(id, name, charsmax(name));
	new pre[24];
	if (spec)
		copy(pre, charsmax(pre), "*SPEC* ");
	else if (!is_user_alive(id))
		copy(pre, charsmax(pre), "*DEAD* ");
	if (team)
		format(pre, charsmax(pre), "%s(Team) ", pre);

	new players[32], num;
	get_players(players, num, "ch");
	for (new i = 0; i < num; i++)
	{
		new pl = players[i];
		if (team)
		{
			new t = get_user_team(pl);
			new bool:tspec = t != 1 && t != 2;
			if (spec ? !tspec : t != myteam)
				continue;
		}
		client_print_color(pl, id, "^1%s^3%s^1 :  %s", pre, name, msg);
	}

	new auth[35], tname[16];
	get_user_authid(id, auth, charsmax(auth));
	copy(tname, charsmax(tname), myteam == 1 ? "TERRORIST" : myteam == 2 ? "CT" : "SPECTATOR");
	log_message("^"%s<%d><%s><%s>^" %s ^"%s^"", name, get_user_userid(id), auth, tname, team ? "say_team" : "say", msg);

	// everyone's chat (not team chat) also shows on the website's Live Gameplay page
	if (!team && g_tuple != Empty_Handle && g_mysql)
	{
		new ename[80], emsg[400], q[640];
		sql_escape(name, ename, charsmax(ename));
		sql_escape(msg, emsg, charsmax(emsg));
		formatex(q, charsmax(q), "INSERT INTO tj_chat (src, steamid, name, text, created, delivered) VALUES (0, '%s', '%s', '%s', %d, 1)", g_steam[id], ename, emsg, get_systime());
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	}
	return PLUGIN_HANDLED;
}

// ---------------------------------------------------------------------
// Chat from the website (Live Gameplay page): shown to everyone in game
// as  From Kaytos.com - name: message
// ---------------------------------------------------------------------
public task_WebChat()
{
	if (g_tuple == Empty_Handle || !g_mysql)
		return;
	new pl[32], num;
	get_players(pl, num, "ch");
	if (!num)
		return;
	new q[256];
	formatex(q, charsmax(q), "SELECT id, name, text FROM tj_chat WHERE src = 1 AND delivered = 0 AND id > %d AND created > %d ORDER BY id LIMIT 8", g_webChatLast, get_systime() - 60);
	SQL_ThreadQuery(g_tuple, "sql_WebChat", q);
}

public sql_WebChat(failstate, Handle:query, error[], errnum, data[], size, Float:qtime)
{
	if (failstate != TQUERY_SUCCESS)
		return;
	new ids[256], len = 0, name[64], text[200];
	while (SQL_MoreResults(query))
	{
		new id = SQL_ReadResult(query, 0);
		SQL_ReadResult(query, 1, name, charsmax(name));
		SQL_ReadResult(query, 2, text, charsmax(text));
		SQL_NextRow(query);
		if (id <= g_webChatLast)
			continue;
		g_webChatLast = id;
		for (new i = 0; name[i]; i++) if (name[i] < 32) name[i] = ' ';
		for (new i = 0; text[i]; i++) if (text[i] < 32) text[i] = ' ';
		client_print_color(0, print_team_default, "^4From Kaytos.com^1 - ^4%s^1: %s", name, text);
		if (len < charsmax(ids) - 12)
			len += formatex(ids[len], charsmax(ids) - len, "%s%d", len ? "," : "", id);
	}
	if (len)
	{
		new q[320];
		formatex(q, charsmax(q), "UPDATE tj_chat SET delivered = 1 WHERE id IN (%s)", ids);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	}
}

public cmd_Replay(id)
{
	show_rep_tiers(id);
	return PLUGIN_HANDLED;
}

public cmd_Cp(id)
{
	save_cp(id);
	return PLUGIN_HANDLED;
}

public cmd_Gc(id)
{
	go_cp(id);
	return PLUGIN_HANDLED;
}

public cmd_Menu(id)
{
	show_main(id);
	return PLUGIN_HANDLED;
}

clean_name(const src[], dest[], len)
{
	new j = 0;
	for (new i = 0; src[i] && j < len; i++)
	{
		new c = src[i];
		if (c == ' ') c = '_';
		if (c == '^'' || c == '"' || c == ';' || c == '%')
			continue;
		dest[j++] = c;
	}
	dest[j] = 0;
}

public cmd_TrickName(id)
{
	if (!is_tadmin(id))
		return PLUGIN_HANDLED;

	new name[MAX_TNAME];
	read_args(name, charsmax(name));
	remove_quotes(name);
	trim(name);
	replace_all(name, charsmax(name), "%", "");

	if (!name[0])
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 Name can't be empty.");
		show_admin(id);
		return PLUGIN_HANDLED;
	}

	copy(g_pendingName[id], charsmax(g_pendingName[]), name);
	g_pickMode[id] = 0;
	show_pick_tier(id);
	return PLUGIN_HANDLED;
}

public cmd_TrgName(id)
{
	if (!is_tadmin(id))
		return PLUGIN_HANDLED;

	new raw[64], name[MAX_TNAME];
	read_args(raw, charsmax(raw));
	remove_quotes(raw);
	trim(raw);
	clean_name(raw, name, charsmax(name));

	new t = g_renameTrg[id];
	if (!name[0] || t < 1 || t >= MAX_TRG || !g_trgUsed[t])
	{
		show_trg_menu(id);
		return PLUGIN_HANDLED;
	}
	new other = trg_by_name(name);
	if (other && other != t)
	{
		client_print_color(id, print_team_red, "^4[TJ]^1 ^3%s^1 is already used by another trigger. Use Merge if they are the same spot.", name);
		show_trg_menu(id);
		return PLUGIN_HANDLED;
	}

	client_print_color(id, print_team_default, "^4[TJ]^1 Renamed ^4%s^1 -> ^4%s", g_trgName[t], name);
	copy(g_trgName[t], charsmax(g_trgName[]), name);
	save_triggers();
	resave_routes_with(t);
	show_trg_menu(id);
	return PLUGIN_HANDLED;
}

// =====================================================================
// Menus
// =====================================================================
show_main(id)
{
	new menu[768], len;
	if (g_hub)
		len = formatex(menu, charsmax(menu), "\yTrickJump^n\d%d maps, %d tricks - /maps /hub^n^n", g_zoneCount, count_active());
	else
		len = formatex(menu, charsmax(menu), "\yTrickJump^n\d%s - %d tricks^n^n", g_map, count_active());
	len += formatex(menu[len], charsmax(menu) - len, "\r1. \wSave checkpoint \d(CP)^n");
	if (g_cpHave[id])
		len += formatex(menu[len], charsmax(menu) - len, "\r2. \wGo to checkpoint \d(GCP)^n^n");
	else
		len += formatex(menu[len], charsmax(menu) - len, "\d2. Go to checkpoint (GCP)^n^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r3. \wTricks \d(Tier 1-9)^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r4. \wNoclip %s^n", g_noclip[id] ? "\y[ON]" : "\d[OFF]");
	len += formatex(menu[len], charsmax(menu) - len, "\r5. \wHide knife %s^n", g_hideKnife[id] ? "\y[ON]" : "\d[OFF]");
	len += formatex(menu[len], charsmax(menu) - len, "\r6. \wShow trigger name %s^n", g_showName[id] ? "\y[ON]" : "\d[OFF]");
	if (g_selTrick[id] >= 0 && g_trickActive[g_selTrick[id]])
		len += formatex(menu[len], charsmax(menu) - len, "\r7. \wGo to \y%s^n", g_trickName[g_selTrick[id]]);
	else
		len += formatex(menu[len], charsmax(menu) - len, "\d7. Go to trick start^n");
	if (is_tadmin(id))
		len += formatex(menu[len], charsmax(menu) - len, "^n\r8. \yTAdmin^n");
	else if (g_hub)
		len += formatex(menu[len], charsmax(menu) - len, "^n\r8. \wMaps \d(/maps)^n");
	else
		len += formatex(menu[len], charsmax(menu) - len, "^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r9. \wHide other players %s^n", g_invis[id] ? "\y[ON]" : "\d[OFF]");
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wExit");

	show_menu(id, MENU_KEY_1 | MENU_KEY_2 | MENU_KEY_3 | MENU_KEY_4 | MENU_KEY_5 | MENU_KEY_6 | MENU_KEY_7 | MENU_KEY_8 | MENU_KEY_9 | MENU_KEY_0, menu, -1, "TJ Main");
}

public mh_Main(id, key)
{
	switch (key)
	{
		case 0: save_cp(id);
		case 1: go_cp(id);
		case 2: { open_tricks(id); return PLUGIN_HANDLED; }
		case 3: toggle_noclip(id);
		case 4: toggle_knife(id);
		case 5: g_showName[id] = !g_showName[id];
		case 6: goto_trick(id, g_selTrick[id]);
		case 7:
		{
			if (is_tadmin(id)) { show_admin(id); return PLUGIN_HANDLED; }
			if (g_hub) { show_maps(id); return PLUGIN_HANDLED; }
		}
		case 8: toggle_invis(id);
		case 9: return PLUGIN_HANDLED;
	}
	show_main(id);
	return PLUGIN_HANDLED;
}

count_active()
{
	new c;
	for (new t = 0; t < g_trickCount; t++)
		if (g_trickActive[t]) c++;
	return c;
}

count_tier(tier, z = -1)
{
	new c;
	for (new t = 0; t < g_trickCount; t++)
		if (g_trickActive[t] && g_trickTier[t] == tier && (z < 0 || g_trickZone[t] == z)) c++;
	return c;
}

// /tricks: on the hub map, pick a map first, then a tier, then the trick
open_tricks(id)
{
	if (g_hub) show_trick_maps(id);
	else { g_tmZone[id] = -1; show_tiers(id); }
}

show_trick_maps(id)
{
	new m = menu_create("\yTricks - choose a map", "mh_TrickMaps");
	new item[96], title[64], info[8];
	for (new z = 0; z < g_zoneCount; z++)
	{
		new c = zone_tricks(z);
		if (!c) continue;
		zone_title(z, title, charsmax(title));
		formatex(item, charsmax(item), "%s \d(%d tricks)%s", title, c, g_pZone[id] == z ? " \y- you are here" : "");
		num_to_str(z, info, charsmax(info));
		menu_additem(m, item, info);
	}
	menu_setprop(m, MPROP_EXITNAME, "Back");
	menu_display(id, m, 0);
}

public mh_TrickMaps(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		show_main(id);
		return PLUGIN_HANDLED;
	}
	new info[8], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	g_tmZone[id] = str_to_num(info);
	show_tiers(id);
	return PLUGIN_HANDLED;
}

show_tiers(id)
{
	new menu[512], len, z = g_hub ? g_tmZone[id] : -1;
	if (z >= 0)
	{
		new title[64];
		zone_title(z, title, charsmax(title));
		len = formatex(menu, charsmax(menu), "\y%s - choose a tier^n^n", title);
	}
	else
		len = formatex(menu, charsmax(menu), "\yTricks - choose a tier^n^n");
	for (new tier = 1; tier <= MAX_TIERS; tier++)
	{
		new c = count_tier(tier, z);
		if (c)
			len += formatex(menu[len], charsmax(menu) - len, "\r%d. \wTier %d \d(%d)^n", tier, tier, c);
		else
			len += formatex(menu[len], charsmax(menu) - len, "\d%d. Tier %d (0)^n", tier, tier);
	}
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wBack");
	show_menu(id, 1023, menu, -1, "TJ Tiers");
}

public mh_Tiers(id, key)
{
	if (key == 9)
	{
		if (g_hub) show_trick_maps(id); else show_main(id);
		return PLUGIN_HANDLED;
	}
	new tier = key + 1;
	if (!count_tier(tier, g_hub ? g_tmZone[id] : -1))
	{
		show_tiers(id);
		return PLUGIN_HANDLED;
	}
	show_trick_list(id, tier);
	return PLUGIN_HANDLED;
}

show_trick_list(id, tier)
{
	new title[96], z = g_hub ? g_tmZone[id] : -1;
	if (z >= 0)
	{
		new zt[64];
		zone_title(z, zt, charsmax(zt));
		formatex(title, charsmax(title), "\y%s - Tier %d", zt, tier);
	}
	else
		formatex(title, charsmax(title), "\yTier %d tricks", tier);
	new m = menu_create(title, "mh_TrickList");

	new item[96], info[8];
	for (new t = 0; t < g_trickCount; t++)
	{
		if (!g_trickActive[t] || g_trickTier[t] != tier || (z >= 0 && g_trickZone[t] != z))
			continue;
		if (g_pbMs[id][t])
		{
			new ts[16];
			format_ms(g_pbMs[id][t], ts, charsmax(ts));
			formatex(item, charsmax(item), "%s \d[PB %s]", g_trickName[t], ts);
		}
		else
			formatex(item, charsmax(item), "%s", g_trickName[t]);
		if (g_hub && z < 0)
		{
			new zt[48];
			zone_title(g_trickZone[t], zt, charsmax(zt));
			format(item, charsmax(item), "%s \r%s", item, zt);
		}
		num_to_str(t, info, charsmax(info));
		menu_additem(m, item, info);
	}
	menu_setprop(m, MPROP_EXITNAME, "Back");
	menu_display(id, m, 0);
}

public mh_TrickList(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		show_tiers(id);
		return PLUGIN_HANDLED;
	}

	new info[8], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);

	new t = str_to_num(info);
	if (t < 0 || t >= g_trickCount || !g_trickActive[t])
	{
		show_tiers(id);
		return PLUGIN_HANDLED;
	}
	g_selTrick[id] = t;
	show_trick(id, t);
	return PLUGIN_HANDLED;
}

show_trick(id, t)
{
	new menu[768], len, ts[16], names[256];
	route_names(g_trickRoute[t], g_trickLen[t], names, charsmax(names));
	len = formatex(menu, charsmax(menu), "\y%s \d(Tier %d)^n\w%s^n", g_trickName[t], g_trickTier[t], names);
	if (g_pbMs[id][t])
	{
		format_ms(g_pbMs[id][t], ts, charsmax(ts));
		len += formatex(menu[len], charsmax(menu) - len, "\dYour best: \w%s^n^n", ts);
	}
	else
		len += formatex(menu[len], charsmax(menu) - len, "\dYour best: -^n^n");

	len += formatex(menu[len], charsmax(menu) - len, "\r1. \wGo to start^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r2. \wTop 10^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r3. \wShow route %s^n", g_viewTrick[id] == t ? "\y[ON]" : "\d[OFF]");

	new keys = MENU_KEY_1 | MENU_KEY_2 | MENU_KEY_3 | MENU_KEY_0;
	if (is_tadmin(id))
	{
		len += formatex(menu[len], charsmax(menu) - len, "^n\yTAdmin^n\r4. \wChange tier^n\r5. \wDelete trick^n");
		keys |= MENU_KEY_4 | MENU_KEY_5;
	}
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wBack");
	show_menu(id, keys, menu, -1, "TJ Trick");
}

public mh_Trick(id, key)
{
	new t = g_selTrick[id];
	if (t < 0 || t >= g_trickCount || !g_trickActive[t])
	{
		show_tiers(id);
		return PLUGIN_HANDLED;
	}

	switch (key)
	{
		case 0: goto_trick(id, t);          // teleport, the menu stays open
		case 1: { show_top(id, t); return PLUGIN_HANDLED; }
		case 2: g_viewTrick[id] = (g_viewTrick[id] == t) ? -1 : t;
		case 3:
		{
			if (is_tadmin(id))
			{
				g_pickMode[id] = 1;
				show_pick_tier(id);
				return PLUGIN_HANDLED;
			}
		}
		case 4:
		{
			if (is_tadmin(id))
			{
				show_delete(id, t);
				return PLUGIN_HANDLED;
			}
		}
		case 9: { show_trick_list(id, g_trickTier[t]); return PLUGIN_HANDLED; }
	}
	show_trick(id, t);
	return PLUGIN_HANDLED;
}

show_top(id, t)
{
	g_selTrick[id] = t;
	if (g_tuple == Empty_Handle)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 Database is not available.");
		return;
	}
	new query[512], data[3];
	formatex(query, charsmax(query), "SELECT p.name, b.best, b.steamid FROM (SELECT steamid, MIN(time_ms) AS best FROM tj_times WHERE trick_id=%d GROUP BY steamid) b LEFT JOIN tj_players p ON p.steamid = b.steamid ORDER BY b.best ASC LIMIT 10", g_trickDbId[t]);
	data[0] = id;
	data[1] = get_user_userid(id);
	data[2] = t;
	SQL_ThreadQuery(g_tuple, "sql_Top", query, data, sizeof(data));
}

public sql_Top(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] SQL error: %s", error);
		return;
	}
	new id = data[0], t = data[2];
	if (!is_user_connected(id) || get_user_userid(id) != data[1])
		return;

	new menu[1024], len, name[32], ts[16], rank;
	len = formatex(menu, charsmax(menu), "\yTop 10 - %s^n\dTier %d^n^n", g_trickName[t], g_trickTier[t]);

	while (SQL_MoreResults(query))
	{
		rank++;
		SQL_ReadResult(query, 0, name, charsmax(name));
		if (!name[0])
			SQL_ReadResult(query, 2, name, charsmax(name));
		format_ms(SQL_ReadResult(query, 1), ts, charsmax(ts));
		len += formatex(menu[len], charsmax(menu) - len, "\r%d. \w%s \y%s^n", rank, name, ts);
		SQL_NextRow(query);
	}
	if (!rank)
		len += formatex(menu[len], charsmax(menu) - len, "\dNo times yet - be the first!^n");

	if (g_pbMs[id][t])
	{
		format_ms(g_pbMs[id][t], ts, charsmax(ts));
		len += formatex(menu[len], charsmax(menu) - len, "^n\dYour best: \w%s^n", ts);
	}
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wBack");
	show_menu(id, MENU_KEY_0, menu, -1, "TJ Top");
}

public mh_Top(id, key)
{
	new t = g_selTrick[id];
	if (t >= 0 && t < g_trickCount && g_trickActive[t])
		show_trick(id, t);
	else
		show_main(id);
	return PLUGIN_HANDLED;
}

show_delete(id, t)
{
	new menu[256];
	formatex(menu, charsmax(menu), "\yDelete \r%s\y?^n\dTimes are kept in the database.^n^n\r1. \wYes, delete it^n\r0. \wNo", g_trickName[t]);
	show_menu(id, MENU_KEY_1 | MENU_KEY_0, menu, -1, "TJ Delete");
}

public mh_Delete(id, key)
{
	new t = g_selTrick[id];
	if (key != 0 || !is_tadmin(id) || t < 0 || t >= g_trickCount || !g_trickActive[t])
	{
		if (t >= 0 && t < g_trickCount && g_trickActive[t])
			show_trick(id, t);
		else
			show_tiers(id);
		return PLUGIN_HANDLED;
	}

	// in the background: a direct query here froze the whole server while the database answered
	new query[128];
	formatex(query, charsmax(query), "UPDATE tj_tricks SET deleted=1 WHERE id=%d", g_trickDbId[t]);
	SQL_ThreadQuery(g_tuple, "sql_Ignore", query);

	g_trickActive[t] = false;
	for (new i = 1; i <= 32; i++)
	{
		if (g_selTrick[i] == t) g_selTrick[i] = -1;
		if (g_viewTrick[i] == t) g_viewTrick[i] = -1;
	}

	new name[32];
	get_user_name(id, name, charsmax(name));
	client_print_color(0, id, "^4[TJ]^1 TAdmin ^3%s^1 deleted trick ^4%s^1.", name, g_trickName[t]);
	log_amx("[TJ] %s <%s> deleted trick %s (id %d)", name, g_steam[id], g_trickName[t], g_trickDbId[t]);
	show_tiers(id);
	return PLUGIN_HANDLED;
}

show_pick_tier(id)
{
	new menu[512], len;
	if (g_pickMode[id] == 0)
		len = formatex(menu, charsmax(menu), "\yTier for \w%s^n^n", g_pendingName[id]);
	else
		len = formatex(menu, charsmax(menu), "\yNew tier for \w%s^n^n", g_trickName[g_selTrick[id]]);

	for (new tier = 1; tier <= MAX_TIERS; tier++)
		len += formatex(menu[len], charsmax(menu) - len, "\r%d. \wTier %d^n", tier, tier);
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wCancel");
	show_menu(id, 1023, menu, -1, "TJ Pick");
}

public mh_PickTier(id, key)
{
	if (!is_tadmin(id))
		return PLUGIN_HANDLED;

	if (key == 9)
	{
		if (g_pickMode[id] == 1 && g_selTrick[id] >= 0)
			show_trick(id, g_selTrick[id]);
		else
			show_admin(id);
		return PLUGIN_HANDLED;
	}

	new tier = key + 1;
	if (g_pickMode[id] == 0)
	{
		g_editing[id] = true;
		copy(g_editName[id], charsmax(g_editName[]), g_pendingName[id]);
		g_editTier[id] = tier;
		g_editLen[id] = 0;
		client_print_color(id, print_team_default, "^4[TJ]^1 Creating ^4%s^1 (Tier %d). Stand on the first trigger and press ^4Add Trigger^1.", g_editName[id], tier);
		show_admin(id);
	}
	else
	{
		new t = g_selTrick[id];
		if (t < 0 || t >= g_trickCount || !g_trickActive[t])
		{
			show_tiers(id);
			return PLUGIN_HANDLED;
		}
		new query[128];
		formatex(query, charsmax(query), "UPDATE tj_tricks SET tier=%d WHERE id=%d", tier, g_trickDbId[t]);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
		g_trickTier[t] = tier;
		client_print_color(id, print_team_default, "^4[TJ]^1 ^4%s^1 moved to Tier %d.", g_trickName[t], tier);
		show_trick(id, t);
	}
	return PLUGIN_HANDLED;
}

// =====================================================================
// TAdmin - trick creator
// =====================================================================
show_admin(id)
{
	new menu[1024], len, names[256];
	len = formatex(menu, charsmax(menu), "\yTAdmin - Trick creator^n");
	if (g_editing[id])
	{
		route_names(g_editRoute[id], g_editLen[id], names, charsmax(names));
		len += formatex(menu[len], charsmax(menu) - len, "\dCreating: \w%s \d(Tier %d)^n\w%s^n^n", g_editName[id], g_editTier[id], g_editLen[id] ? names : "-");
	}
	else
		len += formatex(menu[len], charsmax(menu) - len, "\dNot creating a trick^n^n");

	new keys = MENU_KEY_0 | MENU_KEY_6;
	if (!g_editing[id])
	{
		len += formatex(menu[len], charsmax(menu) - len, "\r1. \wNew trick^n");
		len += formatex(menu[len], charsmax(menu) - len, "\d2. Add Trigger^n3. Finish trick^n4. Undo last trigger^n5. Cancel trick^n");
		keys |= MENU_KEY_1;
	}
	else
	{
		len += formatex(menu[len], charsmax(menu) - len, "\d1. New trick^n");
		len += formatex(menu[len], charsmax(menu) - len, "\r2. \wAdd Trigger \d(the one you stand on)^n");
		if (g_editLen[id] >= 1)
			len += formatex(menu[len], charsmax(menu) - len, "\r3. \wFinish trick \y(on this trigger)^n\r4. \wUndo last trigger^n");
		else
			len += formatex(menu[len], charsmax(menu) - len, "\d3. Finish trick^n4. Undo last trigger^n");
		len += formatex(menu[len], charsmax(menu) - len, "\r5. \wCancel trick^n");
		keys |= MENU_KEY_2 | MENU_KEY_5;
		if (g_editLen[id] >= 1)
			keys |= MENU_KEY_3 | MENU_KEY_4;
	}
	len += formatex(menu[len], charsmax(menu) - len, "^n\r6. \wEdit triggers^n");
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wBack");
	show_menu(id, keys, menu, -1, "TJ Admin");
}

public mh_Admin(id, key)
{
	if (!is_tadmin(id))
		return PLUGIN_HANDLED;

	switch (key)
	{
		case 0:
		{
			client_cmd(id, "messagemode tj_trickname");
			client_print_color(id, print_team_default, "^4[TJ]^1 Type the trick name and press Enter.");
			return PLUGIN_HANDLED;
		}
		case 1: admin_add_trigger(id);
		case 2: { admin_finish(id); return PLUGIN_HANDLED; }
		case 3:
		{
			if (g_editLen[id] > 0)
			{
				g_editLen[id]--;
				client_print_color(id, print_team_default, "^4[TJ]^1 Removed the last trigger.");
			}
		}
		case 4:
		{
			g_editing[id] = false;
			g_editLen[id] = 0;
			client_print_color(id, print_team_default, "^4[TJ]^1 Trick creation cancelled.");
		}
		case 5: { show_trg_menu(id); return PLUGIN_HANDLED; }
		case 9: { show_main(id); return PLUGIN_HANDLED; }
	}
	show_admin(id);
	return PLUGIN_HANDLED;
}

bool:admin_append_current(id)
{
	if (!is_user_alive(id))
		return false;
	if (g_noclip[id])
	{
		client_print_color(id, print_team_red, "^4[TJ]^1 Turn ^3noclip off^1 and stand on the trigger.");
		return false;
	}
	new t = g_cur[id];
	if (!t)
	{
		client_print_color(id, print_team_red, "^4[TJ]^1 You are not on a trigger. Land on it first.");
		return false;
	}
	if (g_editLen[id] && g_editRoute[id][g_editLen[id] - 1] == t)
	{
		client_print_color(id, print_team_red, "^4[TJ]^1 ^3%s^1 is already the last trigger of this trick.", g_trgName[t]);
		return false;
	}
	if (g_editLen[id] >= MAX_ROUTE)
	{
		client_print_color(id, print_team_red, "^4[TJ]^1 Max %d triggers per trick.", MAX_ROUTE);
		return false;
	}

	if (g_editLen[id] == 0)
	{
		new Float:o[3], Float:ang[3];
		pev(id, pev_origin, o);
		pev(id, pev_v_angle, ang);
		g_editStart[id][0] = o[0];
		g_editStart[id][1] = o[1];
		g_editStart[id][2] = o[2] + 2.0;
		g_editStart[id][3] = ang[1];
	}
	g_editRoute[id][g_editLen[id]++] = t;
	return true;
}

admin_add_trigger(id)
{
	if (!g_editing[id])
		return;
	if (admin_append_current(id))
	{
		new t = g_editRoute[id][g_editLen[id] - 1];
		if (g_editLen[id] == 1)
			client_print_color(id, print_team_default, "^4[TJ]^1 Start: ^4%s^1. Players teleport here, facing where you look now.", g_trgName[t]);
		else
			client_print_color(id, print_team_default, "^4[TJ]^1 Added ^4%s^1 (#%d).", g_trgName[t], g_editLen[id]);
	}
}

admin_finish(id)
{
	if (!g_editing[id] || g_editLen[id] < 1)
	{
		show_admin(id);
		return;
	}
	if (!admin_append_current(id))
	{
		show_admin(id);
		return;
	}
	if (g_trickCount >= MAX_TRICKS || g_db == Empty_Handle)
	{
		g_editLen[id]--;
		client_print_color(id, print_team_red, "^4[TJ]^1 Can't save the trick (database missing or trick limit reached).");
		show_admin(id);
		return;
	}

	// same route already exists?
	for (new t = 0; t < g_trickCount; t++)
	{
		if (!g_trickActive[t] || g_trickLen[t] != g_editLen[id])
			continue;
		new bool:same = true;
		for (new k = 0; k < g_editLen[id]; k++)
			if (g_trickRoute[t][k] != g_editRoute[id][k]) { same = false; break; }
		if (same)
		{
			g_editLen[id]--;
			client_print_color(id, print_team_red, "^4[TJ]^1 This route already exists: ^3%s", g_trickName[t]);
			show_admin(id);
			return;
		}
	}

	// on a hub map a trick stays on one of the maps inside it
	new zone = zone_of_trg(g_editRoute[id][0]);
	for (new k = 1; k < g_editLen[id]; k++)
		if (zone_of_trg(g_editRoute[id][k]) != zone)
		{
			g_editLen[id]--;
			client_print_color(id, print_team_red, "^4[TJ]^1 A trick has to stay on one map.");
			show_admin(id);
			return;
		}
	new local[MAX_ROUTE], base = g_hub ? zone * ZONE_BASE : 0;
	for (new k = 0; k < g_editLen[id]; k++)
		local[k] = g_editRoute[id][k] - base;

	new name[32], ename[72], etrick[72], route[256], names[1024], enames[1100];
	get_user_name(id, name, charsmax(name));
	sql_escape(name, ename, charsmax(ename));
	sql_escape(g_editName[id], etrick, charsmax(etrick));
	route_to_string(local, g_editLen[id], route, charsmax(route));
	route_names(g_editRoute[id], g_editLen[id], names, charsmax(names));
	sql_escape(names, enames, charsmax(enames));

	// saved in the background (a direct query here froze the whole server while the database
	// answered); the trick works at once and gets its database id when the insert returns
	static iq[2600];
	formatex(iq, charsmax(iq), "INSERT INTO tj_tricks (map, name, tier, route, route_names, start_x, start_y, start_z, start_yaw, creator_steamid, creator_name, created_at, deleted) VALUES ('%s', '%s', %d, '%s', '%s', %.2f, %.2f, %.2f, %.2f, '%s', '%s', %d, 0)",
		g_zoneName[zone], etrick, g_editTier[id], route, enames, g_editStart[id][0] - g_zoneOff[zone][0], g_editStart[id][1] - g_zoneOff[zone][1], g_editStart[id][2] - g_zoneOff[zone][2], g_editStart[id][3], g_steam[id], ename, get_systime());
	new dbid = 0;

	new t = g_trickCount++;
	g_trickDbId[t] = dbid;
	new cbd[2];
	cbd[0] = t; cbd[1] = get_user_userid(id);
	SQL_ThreadQuery(g_tuple, "sql_TrickSaved", iq, cbd, sizeof(cbd));
	g_trickZone[t] = zone;
	copy(g_trickName[t], charsmax(g_trickName[]), g_editName[id]);
	g_trickTier[t] = g_editTier[id];
	g_trickLen[t] = g_editLen[id];
	for (new k = 0; k < g_editLen[id]; k++)
		g_trickRoute[t][k] = g_editRoute[id][k];
	for (new k = 0; k < 4; k++)
		g_trickStart[t][k] = g_editStart[id][k];
	for (new i = 1; i <= 32; i++)
		g_pbMs[i][t] = 0;
	g_trickActive[t] = true;

	g_editing[id] = false;
	g_editLen[id] = 0;
	g_selTrick[id] = t;

	client_print_color(0, id, "^4[TJ]^1 New trick ^4%s^1 (Tier %d) by ^3%s^1: %s", g_trickName[t], g_trickTier[t], name, names);
	log_amx("[TJ] %s <%s> created trick %s (tier %d, route %s)", name, g_steam[id], g_trickName[t], g_trickTier[t], names);
	show_admin(id);
}

public sql_TrickSaved(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	new t = data[0];
	if (t < 0 || t >= g_trickCount)
		return;
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] Could not save trick %s: %s", g_trickName[t], error);
		g_trickActive[t] = false;
		for (new i = 1; i <= 32; i++)
		{
			if (g_selTrick[i] == t) g_selTrick[i] = -1;
			if (g_viewTrick[i] == t) g_viewTrick[i] = -1;
		}
		new id = find_player("k", data[1]);
		if (id)
			client_print_color(id, print_team_red, "^4[TJ]^1 Could not save the trick %s (see server log).", g_trickName[t]);
		return;
	}
	g_trickDbId[t] = SQL_GetInsertId(query);
	log_amx("[TJ] Trick %s saved with id %d", g_trickName[t], g_trickDbId[t]);
}

// =====================================================================
// TAdmin - trigger editor
// =====================================================================
show_trg_menu(id)
{
	new menu[1024], len;
	new t = g_cur[id];
	len = formatex(menu, charsmax(menu), "\yEdit triggers^n");
	if (t)
		len += formatex(menu[len], charsmax(menu) - len, "\dStanding on: \w%s \d(%s, id %d)^n", g_trgName[t], g_kindNames[g_trgKind[t]], t);
	else
		len += formatex(menu[len], charsmax(menu) - len, "\dStanding on: \w-^n");
	if (g_markTrg[id] && g_trgUsed[g_markTrg[id]])
		len += formatex(menu[len], charsmax(menu) - len, "\dMarked: \y%s^n", g_trgName[g_markTrg[id]]);
	len += formatex(menu[len], charsmax(menu) - len, "^n");

	new keys = MENU_KEY_4 | MENU_KEY_5 | MENU_KEY_7 | MENU_KEY_0;
	if (t)
	{
		len += formatex(menu[len], charsmax(menu) - len, "\r1. \wRename this trigger^n\r2. \wMark this trigger^n");
		keys |= MENU_KEY_1 | MENU_KEY_2;
		if (g_markTrg[id] && g_markTrg[id] != t && g_trgUsed[g_markTrg[id]])
		{
			len += formatex(menu[len], charsmax(menu) - len, "\r3. \wMerge this into \y%s^n", g_trgName[g_markTrg[id]]);
			keys |= MENU_KEY_3;
		}
		else
			len += formatex(menu[len], charsmax(menu) - len, "\d3. Merge into marked trigger^n");
	}
	else
		len += formatex(menu[len], charsmax(menu) - len, "\d1. Rename this trigger^n2. Mark this trigger^n3. Merge into marked trigger^n");

	len += formatex(menu[len], charsmax(menu) - len, "\r4. \wBox corner 1 \d(where you are)^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r5. \wBox corner 2 -> new box trigger%s^n", g_hasCorner[id] ? "" : " \d(set corner 1 first)");
	if (t)
	{
		len += formatex(menu[len], charsmax(menu) - len, "\r6. \wDelete this trigger^n");
		keys |= MENU_KEY_6;
	}
	else
		len += formatex(menu[len], charsmax(menu) - len, "\d6. Delete this trigger^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r7. \wShow triggers around me %s^n", g_showAll[id] ? "\y[ON]" : "\d[OFF]");
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wBack");
	show_menu(id, keys, menu, -1, "TJ Trg");
}

public mh_Trg(id, key)
{
	if (!is_tadmin(id))
		return PLUGIN_HANDLED;

	new t = g_cur[id];
	switch (key)
	{
		case 0:
		{
			if (t)
			{
				g_renameTrg[id] = t;
				client_cmd(id, "messagemode tj_trgname");
				client_print_color(id, print_team_default, "^4[TJ]^1 Type the new name for ^4%s^1 (no spaces) and press Enter.", g_trgName[t]);
				return PLUGIN_HANDLED;
			}
		}
		case 1:
		{
			if (t)
			{
				g_markTrg[id] = t;
				client_print_color(id, print_team_default, "^4[TJ]^1 Marked ^4%s^1. Now stand on a trigger that belongs to it and press Merge.", g_trgName[t]);
			}
		}
		case 2:
		{
			new into = g_markTrg[id];
			if (t && into && into != t && g_trgUsed[into])
				merge_triggers(id, t, into);
		}
		case 3:
		{
			pev(id, pev_origin, g_corner[id]);
			g_hasCorner[id] = true;
			client_print_color(id, print_team_default, "^4[TJ]^1 Corner 1 set. Go to the opposite corner and press Box corner 2.");
		}
		case 4:
		{
			if (g_hasCorner[id])
				create_box(id);
		}
		case 5:
		{
			if (t)
				delete_trigger(id, t);
		}
		case 6: g_showAll[id] = !g_showAll[id];
		case 9: { show_admin(id); return PLUGIN_HANDLED; }
	}
	show_trg_menu(id);
	return PLUGIN_HANDLED;
}

count_tricks_using(trg)
{
	new c;
	for (new i = 0; i < g_trickCount; i++)
	{
		if (!g_trickActive[i])
			continue;
		for (new k = 0; k < g_trickLen[i]; k++)
			if (g_trickRoute[i][k] == trg) { c++; break; }
	}
	return c;
}

resave_routes_with(trg)
{
	for (new i = 0; i < g_trickCount; i++)
	{
		if (!g_trickActive[i])
			continue;
		for (new k = 0; k < g_trickLen[i]; k++)
		{
			if (g_trickRoute[i][k] == trg)
			{
				save_trick_route(i);
				break;
			}
		}
	}
}

merge_triggers(id, from, into)
{
	for (new p = 0; p < g_polyCount; p++)
		if (g_polyTrg[p] == from) g_polyTrg[p] = into;
	if (g_trgHull[from])
		g_trgHull[into] = true;
	link_polys();
	for (new b = 0; b < g_boxCount; b++)
		if (g_boxTrg[b] == from) g_boxTrg[b] = into;

	// a ladder/box merged into a surface keeps its own detection type via the box list,
	// so only the kind of "into" matters for its boxes; keep floor if mixing
	g_trgUsed[from] = false;

	// update tricks: replace, then collapse repeated triggers
	for (new i = 0; i < g_trickCount; i++)
	{
		if (!g_trickActive[i])
			continue;
		new bool:changed = false;
		new n = 0;
		for (new k = 0; k < g_trickLen[i]; k++)
		{
			new r = g_trickRoute[i][k];
			if (r == from) { r = into; changed = true; }
			if (n && g_trickRoute[i][n - 1] == r)
				continue;
			g_trickRoute[i][n++] = r;
		}
		if (!changed)
			continue;
		g_trickLen[i] = n;
		if (n < 2)
		{
			g_trickActive[i] = false;
			new query[128];
			formatex(query, charsmax(query), "UPDATE tj_tricks SET deleted=1 WHERE id=%d", g_trickDbId[i]);
			SQL_ThreadQuery(g_tuple, "sql_Ignore", query);
			client_print_color(id, print_team_red, "^4[TJ]^1 Trick ^3%s^1 was removed (its route became one trigger).", g_trickName[i]);
		}
		else
			save_trick_route(i);
	}
	for (new i = 1; i <= 32; i++)
	{
		clear_history(i);
		g_lastPoly[i] = -1;
	}

	client_print_color(id, print_team_default, "^4[TJ]^1 Merged ^4%s^1 into ^4%s^1.", g_trgName[from], g_trgName[into]);
	save_triggers();
}

delete_trigger(id, t)
{
	new used = count_tricks_using(t);
	if (used)
	{
		client_print_color(id, print_team_red, "^4[TJ]^1 ^3%s^1 is used by %d trick(s). Delete those tricks first.", g_trgName[t], used);
		return;
	}
	for (new p = 0; p < g_polyCount; p++)
		if (g_polyTrg[p] == t) g_polyTrg[p] = 0;
	link_polys();
	for (new b = 0; b < g_boxCount; b++)
		if (g_boxTrg[b] == t) g_boxTrg[b] = 0;
	g_trgUsed[t] = false;
	for (new i = 1; i <= 32; i++)
	{
		clear_history(i);
		g_lastPoly[i] = -1;
	}
	client_print_color(id, print_team_default, "^4[TJ]^1 Deleted trigger ^4%s^1.", g_trgName[t]);
	save_triggers();
}

create_box(id)
{
	if (g_boxCount >= MAX_BOX)
	{
		client_print_color(id, print_team_red, "^4[TJ]^1 Box limit reached.");
		return;
	}
	new t = 0;
	for (new i = 1; i < MAX_TRG; i++)
	{
		if (!g_trgUsed[i] && i > g_trgMax)
		{
			t = i;
			break;
		}
	}
	if (!t)
	{
		client_print_color(id, print_team_red, "^4[TJ]^1 Trigger limit reached.");
		return;
	}

	new Float:o[3];
	pev(id, pev_origin, o);
	new b = g_boxCount++;
	for (new k = 0; k < 3; k++)
	{
		new Float:half = (k == 2) ? 36.0 : 16.0;
		g_boxMin[b][k] = floatmin(o[k], g_corner[id][k]) - half;
		g_boxMax[b][k] = floatmax(o[k], g_corner[id][k]) + half;
	}
	g_boxTrg[b] = t;
	g_trgUsed[t] = true;
	g_trgKind[t] = KIND_BOX;
	g_trgMax = t;

	new n = 1;
	do
	{
		formatex(g_trgName[t], charsmax(g_trgName[]), "box%d", n++);
	}
	while (trg_by_name(g_trgName[t]) != t);

	g_hasCorner[id] = false;
	save_triggers();
	client_print_color(id, print_team_default, "^4[TJ]^1 Created box trigger ^4%s^1. Stand in it and use Rename to name it.", g_trgName[t]);
}

// =====================================================================
// HUD + drawing
// =====================================================================
public task_Draw()
{
	new Float:dist = get_pcvar_float(cv_drawdist);
	// route lines are sent a quarter at a time (each lives 2.2 s), so a player never gets
	// a burst of 160 lines at once - that choked their connection and made others jump around
	g_drawSlice = (g_drawSlice + 1) % 4;
	g_beamLife = 22;
	for (new id = 1; id <= 32; id++)
	{
		if (!is_user_connected(id))
			continue;
		g_lineSeq = id;          // players get their quarters on different ticks

		// HUD: current trigger + trick being created
		if (is_user_alive(id))
		{
			if (g_showName[id] || is_tadmin(id))
			{
				set_hudmessage(120, 200, 255, 0.02, 0.88, 0, 0.0, 0.6, 0.0, 0.0, -1);
				if (g_noclip[id])
					ShowSyncHudMsg(id, g_hudName, "Noclip - tricks don't count");
				else if (g_cur[id])
					ShowSyncHudMsg(id, g_hudName, "On: %s", g_trgName[g_cur[id]]);
				else
					ShowSyncHudMsg(id, g_hudName, " ");
			}
			if (g_editing[id])
			{
				new names[256];
				route_names(g_editRoute[id], g_editLen[id], names, charsmax(names));
				set_hudmessage(255, 200, 0, -1.0, 0.78, 0, 0.0, 0.6, 0.0, 0.0, -1);
				ShowSyncHudMsg(id, g_hudInfo, "Creating: %s (Tier %d)^n%s", g_editName[id], g_editTier[id], g_editLen[id] ? names : "Stand on the first trigger -> Add Trigger");
			}
		}

		new beams = 0;

		// route of the selected trick
		new v = g_viewTrick[id];
		if (v >= 0 && v < g_trickCount && g_trickActive[v])
		{
			for (new k = 0; k < g_trickLen[v] && beams < 160; k++)
			{
				new r = 255, g = 200, b = 0;
				if (k == 0) { r = 0; g = 255; b = 0; }
				else if (k == g_trickLen[v] - 1) { r = 255; g = 0; b = 0; }
				beams += draw_trigger(id, g_trickRoute[v][k], r, g, b, 0.0, 160 - beams);
			}
		}

		// TAdmin: everything nearby
		if (g_showAll[id] && is_tadmin(id) && beams < 200)
		{
			for (new t = 1; t <= g_trgMax && beams < 200; t++)
			{
				if (!g_trgUsed[t])
					continue;
				new r = 80, g = 160, b = 255;
				if (g_trgKind[t] == KIND_SURF) { r = 255; g = 60; b = 120; }
				else if (g_trgKind[t] == KIND_LADDER) { r = 255; g = 220; b = 0; }
				else if (g_trgKind[t] == KIND_BOX) { r = 0; g = 255; b = 160; }
				if (t == g_cur[id]) { r = 255; g = 255; b = 255; }
				beams += draw_trigger(id, t, r, g, b, dist, 200 - beams);
			}
		}
	}
}

// returns number of beams used
draw_trigger(id, t, r, g, b, Float:maxdist, budget)
{
	new used = 0;
	new Float:origin[3];
	pev(id, pev_origin, origin);

	// draw the visible faces; collision pieces only for triggers that have no face
	new bool:hasFace = g_trgFace[t];
	for (new p = g_trgPoly[t]; p != -1 && used < budget; p = g_polyNext[p])
	{
		if (g_polyType[p] == POLY_CROUCH || (hasFace && g_polyType[p] == POLY_STAND))
			continue;
		// standing pieces are at centre height: draw them at the feet
		new Float:dz = (g_polyType[p] == POLY_STAND) ? -35.0 : 1.0;
		if (maxdist > 0.0)
		{
			new Float:c[3];
			for (new k = 0; k < 3; k++)
				c[k] = (g_polyMin[p][k] + g_polyMax[p][k]) * 0.5;
			if (get_distance_f(origin, c) > maxdist)
				continue;
		}
		new first = g_polyFirst[p], nv = g_polyNum[p];
		for (new i = 0; i < nv && used < budget; i++)
		{
			new a = first + i, bb = first + ((i + 1) % nv);
			draw_line(id, g_vert[a][0], g_vert[a][1], g_vert[a][2] + dz, g_vert[bb][0], g_vert[bb][1], g_vert[bb][2] + dz, r, g, b);
			used++;
		}
	}
	for (new bx = 0; bx < g_boxCount && used + 12 <= budget; bx++)
	{
		if (g_boxTrg[bx] != t)
			continue;
		if (maxdist > 0.0)
		{
			new Float:c[3];
			for (new k = 0; k < 3; k++)
				c[k] = (g_boxMin[bx][k] + g_boxMax[bx][k]) * 0.5;
			if (get_distance_f(origin, c) > maxdist)
				continue;
		}
		draw_box(id, g_boxMin[bx], g_boxMax[bx], r, g, b);
		used += 12;
	}
	return used;
}

draw_box(id, const Float:mn[3], const Float:mx[3], r, g, b)
{
	draw_line(id, mn[0], mn[1], mn[2], mx[0], mn[1], mn[2], r, g, b);
	draw_line(id, mx[0], mn[1], mn[2], mx[0], mx[1], mn[2], r, g, b);
	draw_line(id, mx[0], mx[1], mn[2], mn[0], mx[1], mn[2], r, g, b);
	draw_line(id, mn[0], mx[1], mn[2], mn[0], mn[1], mn[2], r, g, b);
	draw_line(id, mn[0], mn[1], mx[2], mx[0], mn[1], mx[2], r, g, b);
	draw_line(id, mx[0], mn[1], mx[2], mx[0], mx[1], mx[2], r, g, b);
	draw_line(id, mx[0], mx[1], mx[2], mn[0], mx[1], mx[2], r, g, b);
	draw_line(id, mn[0], mx[1], mx[2], mn[0], mn[1], mx[2], r, g, b);
	draw_line(id, mn[0], mn[1], mn[2], mn[0], mn[1], mx[2], r, g, b);
	draw_line(id, mx[0], mn[1], mn[2], mx[0], mn[1], mx[2], r, g, b);
	draw_line(id, mx[0], mx[1], mn[2], mx[0], mx[1], mx[2], r, g, b);
	draw_line(id, mn[0], mx[1], mn[2], mn[0], mx[1], mx[2], r, g, b);
}

draw_line(id, Float:x1, Float:y1, Float:z1, Float:x2, Float:y2, Float:z2, r, g, b)
{
	if (g_beamLife > 6 && (g_lineSeq++ % 4) != g_drawSlice)
		return;
	message_begin(MSG_ONE_UNRELIABLE, SVC_TEMPENTITY, _, id);
	write_byte(TE_BEAMPOINTS);
	write_coord(floatround(x1));
	write_coord(floatround(y1));
	write_coord(floatround(z1));
	write_coord(floatround(x2));
	write_coord(floatround(y2));
	write_coord(floatround(z2));
	write_short(g_beam);
	write_byte(0);
	write_byte(0);
	write_byte(g_beamLife);      // life in tenths of a second
	write_byte(6);      // width
	write_byte(0);
	write_byte(r);
	write_byte(g);
	write_byte(b);
	write_byte(200);
	write_byte(0);
	message_end();
}


// =====================================================================
// Replays
// =====================================================================
// Recording: every player's last 60 s of movement sits in a ring buffer.
// When a run is a new #1 time, the frames from just before the start to
// just after the landing are written to a file. Watching uses a camera
// entity (first person: the runner's own eyes and aim; third person: behind
// a ghost model). The ghost and camera are only sent to the viewer.

// ---------------------------------------------------------------------
// Run stats: sampled about 100 times a second. Sync counts air frames where
// exactly one strafe key is held and the view turns that way (A + turn left,
// D + turn right). Strafes = switches between the A and D side in the air.
// ---------------------------------------------------------------------
stat_frame(id)
{
	new Float:now = get_gametime();
	if (now - g_stLast[id] < 0.0095)
		return;
	g_stLast[id] = now;
	new Float:v[3], Float:a[3];
	pev(id, pev_velocity, v);
	pev(id, pev_v_angle, a);
	new btn = pev(id, pev_button);
	new air = !(pev(id, pev_flags) & FL_ONGROUND) && pev(id, pev_movetype) != MOVETYPE_FLY;
	new l = (btn & IN_MOVELEFT) != 0, r = (btn & IN_MOVERIGHT) != 0;
	new dir = (l && !r) ? -1 : (r && !l) ? 1 : 0;
	new Float:dy = a[1] - g_stYaw[id];
	while (dy > 180.0) dy -= 360.0;
	while (dy < -180.0) dy += 360.0;
	g_stYaw[id] = a[1];
	new sync = -1;
	if (air && dir != 0 && floatabs(dy) > 0.001)
		sync = ((dir < 0 && dy > 0.0) || (dir > 0 && dy < 0.0)) ? 1 : 0;
	new h = g_stHead[id];
	g_stT[id][h] = now;
	g_stV[id][h] = floatsqroot(v[0] * v[0] + v[1] * v[1]);
	g_stK[id][h] = (dir + 1) | ((sync + 1) << 2) | (air << 4);
	g_stHead[id] = (h + 1) % STAT_MAX;
	if (g_stCount[id] < STAT_MAX)
		g_stCount[id]++;
}

// stats over the last ms milliseconds; sync is -1 when nothing was strafed in the air
run_stats(id, ms, &maxV, &avgV, &strafes, &sync)
{
	maxV = 0; avgV = 0; strafes = 0; sync = -1;
	new count = g_stCount[id];
	if (!count)
		return;
	new Float:from = get_gametime() - float(ms) / 1000.0 - 0.02;
	new first = (g_stHead[id] - count + STAT_MAX) % STAT_MAX;
	new k0 = count;
	for (new k = count - 1; k >= 0; k--)           // newest back to the run start
	{
		if (g_stT[id][(first + k) % STAT_MAX] < from) break;
		k0 = k;
	}
	new Float:mx, Float:sum, n, good, all, last;
	for (new k = k0; k < count; k++)
	{
		new i = (first + k) % STAT_MAX;
		new Float:sp = g_stV[id][i];
		if (sp > mx) mx = sp;
		sum += sp; n++;
		new pk = g_stK[id][i];
		new dir = (pk & 3) - 1, sy = ((pk >> 2) & 3) - 1, air = (pk >> 4) & 1;
		if (sy >= 0) { all++; good += sy; }
		if (air && dir != 0 && dir != last)
		{
			strafes++;
			last = dir;
		}
	}
	maxV = floatround(mx);
	avgV = n ? floatround(sum / float(n)) : 0;
	if (all >= 5)
		sync = floatround(100.0 * float(good) / float(all));
}

// ---------------------------------------------------------------------
// Replays for the website: the #1 replay file is copied into the database
// as text ("ms,x,y,z,pitch,yaw,state;" with positions and angles x10),
// every recorded frame, in rows of REP_CHUNK characters.
// ---------------------------------------------------------------------
rep_upload(t)
{
	if (g_tuple == Empty_Handle || t < 0 || t >= g_trickCount)
		return;
	if (g_upFile && g_upTrick == t)         // a faster run came in while the old one was going out
	{
		fclose(g_upFile);
		g_upFile = 0;
	}
	g_upWant[t] = true;
	if (!task_exists(TASK_REPUP))
		set_task(0.1, "task_RepUp", TASK_REPUP, _, _, "b");
}

// ten rows a second: doing a whole replay at once stopped the server for a moment on every new #1
public task_RepUp()
{
	if (!g_upFile)
	{
		new t = 0;
		while (t < g_trickCount && !g_upWant[t]) t++;
		if (t >= g_trickCount)
		{
			remove_task(TASK_REPUP);
			return;
		}
		g_upWant[t] = false;
		new file[192];
		replay_file(t, file, charsmax(file));
		new f = fopen(file, "rb");
		if (!f)
			return;
		new magic, ms, frames, when, nm[32], st[32];
		fread(f, magic, BLOCK_INT);
		fread(f, ms, BLOCK_INT);
		fread(f, frames, BLOCK_INT);
		fread(f, when, BLOCK_INT);
		fread_blocks(f, nm, 32, BLOCK_INT);
		fread_blocks(f, st, 32, BLOCK_INT);
		if (magic != REP_MAGIC || frames < 2 || frames > REC_MAX)
		{
			fclose(f);
			return;
		}
		new d[96];
		formatex(d, charsmax(d), "DELETE FROM tj_replay_frames WHERE trick_id=%d", g_trickDbId[t]);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", d);
		g_upFile = f;
		g_upTrick = t;
		g_upLeft = frames;
		g_upChunk = 0;
		return;
	}
	static q[REP_CHUNK + 200], data[REP_CHUNK + 80];
	new Float:fr[REC_CELLS], len;
	data[0] = 0;
	while (g_upLeft > 0 && len < REP_CHUNK)
	{
		if (fread_blocks(g_upFile, fr, REC_CELLS, BLOCK_INT) != REC_CELLS)
		{
			g_upLeft = 0;
			break;
		}
		g_upLeft--;
		len += formatex(data[len], charsmax(data) - len, "%d,%d,%d,%d,%d,%d,%d;",
			floatround(fr[0] * 1000.0), floatround(fr[1] * 10.0), floatround(fr[2] * 10.0), floatround(fr[3] * 10.0),
			floatround(fr[4] * 10.0), floatround(fr[5] * 10.0), floatround(fr[6]));
	}
	if (len)
	{
		formatex(q, charsmax(q), "INSERT INTO tj_replay_frames (trick_id, chunk, data) VALUES (%d, %d, '%s')", g_trickDbId[g_upTrick], g_upChunk++, data);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	}
	if (g_upLeft <= 0)
	{
		fclose(g_upFile);
		g_upFile = 0;
	}
}

// on map start: upload replays the website does not have yet
public sql_RepHave(failstate, Handle:query, error[], errnum, data[], size, Float:qtime)
{
	if (failstate != TQUERY_SUCCESS)
		return;
	new t = data[0];
	if (t < 0 || t >= g_trickCount || !g_repMs[t])
		return;
	if (!SQL_MoreResults(query) || SQL_ReadResult(query, 0) == 0)
		rep_upload(t);
}

record_frame(id)
{
	if (g_rec[id] == Invalid_Array)
		return;
	new Float:now = get_gametime();
	if (now - g_recLast[id] < REC_RATE)
		return;
	g_recLast[id] = now;

	new Float:fr[REC_CELLS], Float:o[3], Float:a[3];
	pev(id, pev_origin, o);
	pev(id, pev_v_angle, a);
	new flags = pev(id, pev_flags);
	fr[0] = now;
	fr[1] = o[0]; fr[2] = o[1]; fr[3] = o[2];
	fr[4] = a[0]; fr[5] = a[1];
	fr[6] = float(((flags & FL_DUCKING) ? ST_DUCK : 0) | ((flags & FL_ONGROUND) ? ST_GROUND : 0));
	ArraySetArray(g_rec[id], g_recHead[id], fr);
	g_recHead[id] = (g_recHead[id] + 1) % REC_MAX;
	if (g_recCount[id] < REC_MAX)
		g_recCount[id]++;
}

// ---------------------------------------------------------------------
// Live gameplay on the website: 10 positions a second per player, written
// as one row (tj_live_feed) every half second. The website plays it back.
// ---------------------------------------------------------------------
live_frame(id)
{
	new Float:now = get_gametime();
	if (now - g_lvLast[id] < FEED_RATE - 0.004)
		return;
	g_lvLast[id] = now;
	new Float:o[3], Float:a[3], flags = pev(id, pev_flags), n = g_lvHead[id];
	pev(id, pev_origin, o);
	pev(id, pev_v_angle, a);
	g_lvT[id][n] = now;
	if (g_watchAge < WATCH_KEEP)
		formatex(g_lvTxt[id][n], charsmax(g_lvTxt[][]), "%d,%d,%d,%d,%d,%d,%d;",
			floatround(now * 1000.0), floatround(o[0] * 10.0), floatround(o[1] * 10.0), floatround(o[2] * 10.0),
			floatround(a[0] * 10.0), floatround(a[1] * 10.0),
			((flags & FL_DUCKING) ? ST_DUCK : 0) | ((flags & FL_ONGROUND) ? ST_GROUND : 0));
	else
		g_lvTxt[id][n][0] = 0;
	g_lvHead[id] = (n + 1) % FEED_MAX;
	if (g_lvN[id] < FEED_MAX)
		g_lvN[id]++;
}

// names and labels go between | ; , in the feed: swap those out, then escape for SQL
feed_text(const src[], dest[], len)
{
	new clean[72];
	copy(clean, charsmax(clean), src);
	for (new i = 0; clean[i]; i++)
		if (clean[i] == '|' || clean[i] == ';' || clean[i] == ',' || clean[i] == '^n' || clean[i] == '^r')
			clean[i] = ' ';
	sql_escape(clean, dest, len);
}

public task_Feed()
{
	if (g_tuple == Empty_Handle || !g_mysql)
		return;
	new Float:now = get_gametime();
	// nobody has the live page open: just say who is on, every few seconds, without positions
	new bool:watched = g_watchAge < WATCH_KEEP;
	if (!watched)
	{
		if (now - g_idleFeedAt < IDLE_FEED && now >= g_idleFeedAt)
			return;
		g_idleFeedAt = now;
	}
	// AMX Mod X cuts a query off at 16 384 characters, so the feed goes out as several rows
	// (tj_live_feed id 1, 2, 3 ...) of at most FEED_ROW characters; each row starts with the same
	// "v1|<time>" line and the website joins the rows that share it
	new nowMs = floatround(now * 1000.0), sys = get_systime();
	new row = 1, count = 0;
	new len = feed_row_start(row, sys, nowMs);
	new name[32], ename[80], espot[80], ezone[80], etrick[80], piece[6200];
	for (new id = 1; id <= 32; id++)
	{
		if (!is_user_connected(id) || is_user_bot(id) || is_user_hltv(id) || g_isReplayBot[id] || g_lvN[id] <= 0)
			continue;
		if (now - g_lvLast[id] > 1.0)          // dead or spectating: nothing new to show
			continue;
		get_user_name(id, name, charsmax(name));
		feed_text(name, ename, charsmax(ename));
		feed_text(g_cur[id] ? g_trgName[g_cur[id]] : "", espot, charsmax(espot));
		feed_text(g_hub ? (g_pZone[id] >= 0 ? g_zoneName[g_pZone[id]] : "") : g_map, ezone, charsmax(ezone));
		new tdb = 0, tms = 0, tago = 0;
		etrick[0] = 0;
		if (g_lvTrick[id] >= 0 && now - g_lvAt[id] < FEED_DONE)
		{
			tdb = g_trickDbId[g_lvTrick[id]];
			tms = g_lvMs[id];
			tago = floatround((now - g_lvAt[id]) * 1000.0);
			feed_text(g_trickName[g_lvTrick[id]], etrick, charsmax(etrick));
		}
		// one player's line, then into the row (a new row when it would not fit)
		new pl = formatex(piece, charsmax(piece), "^nP|%d|%s|%s|%s|%s|%d|%s|%d|%d|",
			get_user_userid(id), g_steam[id], ename, ezone, espot, tdb, etrick, tms, tago);
		for (new j = 0; watched && j < g_lvN[id] && pl < charsmax(piece) - 60; j++)
		{
			new k = (g_lvHead[id] - g_lvN[id] + j + FEED_MAX) % FEED_MAX;
			if (now - g_lvT[id][k] <= FEED_WINDOW)
				pl += copy(piece[pl], charsmax(piece) - pl, g_lvTxt[id][k]);
		}
		if (len + pl > FEED_ROW && count > 0)
		{
			feed_row_send(len);
			if (++row > FEED_ROWS)
				break;
			len = feed_row_start(row, sys, nowMs);
		}
		len += copy(g_feed[len], charsmax(g_feed) - len, piece);
		count++;
	}
	if (row <= FEED_ROWS)
	{
		// nobody playing: one write every few seconds is enough to say the server is up
		if (!count)
		{
			if (g_feedEmpty && now - g_feedBeat < 5.0 && now >= g_feedBeat)
				return;
			g_feedBeat = now;
		}
		g_feedEmpty = (count == 0);
		feed_row_send(len);
	}
}

feed_row_start(row, sys, nowMs)
{
	return formatex(g_feed, charsmax(g_feed), "REPLACE INTO tj_live_feed (id, updated, map, data) VALUES (%d, %d, '%s', 'v1|%d", row, sys, g_map, nowMs);
}

feed_row_send(len)
{
	formatex(g_feed[len], charsmax(g_feed) - len, "')");
	SQL_ThreadQuery(g_tuple, "sql_Ignore", g_feed);
}

// is anyone watching the live page? (the website marks tj_live_watch on every visit)
public task_Watch()
{
	if (g_tuple == Empty_Handle || !g_mysql)
		return;
	SQL_ThreadQuery(g_tuple, "sql_Watch", "SELECT UNIX_TIMESTAMP() - at FROM tj_live_watch WHERE id = 1");
}

public sql_Watch(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
	{
		g_watchAge = 99999;
		return;
	}
	g_watchAge = SQL_NumResults(query) ? SQL_ReadResult(query, 0) : 99999;
}

queue_replay(id, t, ms)
{
	if (g_saveTrick[id] >= 0)
	{
		remove_task(TASK_REPSAVE + id);
		save_replay(id);
	}
	g_saveTrick[id] = t;
	g_saveMs[id] = ms;
	g_saveFrom[id] = get_gametime() - float(ms) / 1000.0 - REC_PRE;
	set_task(REC_POST, "task_SaveReplay", TASK_REPSAVE + id);
}

public task_SaveReplay(taskid)
{
	save_replay(taskid - TASK_REPSAVE);
}

replay_file(t, out[], len)
{
	formatex(out, len, "%s/%s_%d.rpl", g_repDir, g_zoneName[g_trickZone[t]], g_trickDbId[t]);
}

save_replay(id)
{
	new t = g_saveTrick[id];
	g_saveTrick[id] = -1;
	if (t < 0 || t >= g_trickCount || !g_trickActive[t] || g_rec[id] == Invalid_Array || !g_recCount[id])
		return;
	// someone faster got there in the meantime
	if (g_repMs[t] && g_repMs[t] <= g_saveMs[id])
		return;

	// oldest frame we still have
	new count = g_recCount[id];
	new first = (g_recHead[id] - count + REC_MAX) % REC_MAX;
	new Float:fr[REC_CELLS], start = -1;
	for (new k = 0; k < count; k++)
	{
		ArrayGetArray(g_rec[id], (first + k) % REC_MAX, fr);
		if (fr[0] >= g_saveFrom[id]) { start = k; break; }
	}
	if (start < 0)
		return;
	new n = count - start;
	if (n < 2)
		return;
	if (start == 0 && n == REC_MAX)
		log_amx("[TJ] Replay of %s is longer than 60 s - only the last 60 s were kept.", g_trickName[t]);

	new file[192];
	replay_file(t, file, charsmax(file));
	new f = fopen(file, "wb");
	if (!f)
	{
		log_amx("[TJ] Could not write replay %s", file);
		return;
	}
	new name[32], steam[32];
	get_user_name(id, name, charsmax(name));
	get_user_authid(id, steam, charsmax(steam));

	fwrite(f, REP_MAGIC, BLOCK_INT);
	fwrite(f, g_saveMs[id], BLOCK_INT);
	fwrite(f, n, BLOCK_INT);
	fwrite(f, get_systime(), BLOCK_INT);
	fwrite_blocks(f, name, 32, BLOCK_INT);
	fwrite_blocks(f, steam, 32, BLOCK_INT);

	new Float:t0;
	for (new k = 0; k < n; k++)
	{
		ArrayGetArray(g_rec[id], (first + start + k) % REC_MAX, fr);
		if (!k) t0 = fr[0];
		fr[0] -= t0;
		for (new c = 0; c < 3; c++)              // saved in the map's own coordinates
			fr[1 + c] -= g_zoneOff[g_trickZone[t]][c];
		fwrite_blocks(f, fr, REC_CELLS, BLOCK_INT);
	}
	fclose(f);

	g_repMs[t] = g_saveMs[id];
	copy(g_repName[t], charsmax(g_repName[]), name);
	replay_row(t);
	rep_upload(t);
	client_print_color(0, id, "^4[TJ]^1 The #1 run of ^4%s^1 by ^3%s^1 is saved - watch it with ^4/replay", g_trickName[t], name);
}

// headers of all saved replays for this map
load_replays()
{
	new dir[128];
	get_datadir(dir, charsmax(dir));
	formatex(g_repDir, charsmax(g_repDir), "%s/trickjump/replays", dir);
	if (!dir_exists(g_repDir))
		mkdir(g_repDir);

	new n;
	for (new t = 0; t < g_trickCount; t++)
	{
		g_repMs[t] = 0;
		g_repName[t][0] = 0;
		new file[192];
		replay_file(t, file, charsmax(file));
		if (!file_exists(file))
			continue;
		new f = fopen(file, "rb");
		if (!f)
			continue;
		new magic, ms, frames, when;
		fread(f, magic, BLOCK_INT);
		fread(f, ms, BLOCK_INT);
		fread(f, frames, BLOCK_INT);
		fread(f, when, BLOCK_INT);
		fread_blocks(f, g_repName[t], 32, BLOCK_INT);
		g_repName[t][31] = 0;
		fclose(f);
		if (magic != REP_MAGIC || frames < 2)
			continue;
		g_repMs[t] = ms;
		// not the #1 run any more (its time was removed on the admin page)
		if (!g_trickActive[t] || g_recMs[t] == 0 || ms < g_recMs[t])
		{
			delete_file(file);
			g_repMs[t] = 0;
			continue;
		}
		n++;
	}
	log_amx("[TJ] %d replays for %s", n, g_map);

	// tell KAYTOS which tricks have a replay
	if (g_tuple != Empty_Handle)
	{
		new q[256];
		formatex(q, charsmax(q), "DELETE FROM tj_replays WHERE map IN (%s)", g_mapList);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
		for (new t = 0; t < g_trickCount; t++)
			if (g_repMs[t])
				replay_row(t);
		// frames of replays that are gone, then upload any the website is missing
		SQL_ThreadQuery(g_tuple, "sql_Ignore", "DELETE FROM tj_replay_frames WHERE trick_id NOT IN (SELECT trick_id FROM tj_replays)");
		new d[1];
		for (new t = 0; t < g_trickCount; t++)
			if (g_repMs[t])
			{
				d[0] = t;
				formatex(q, charsmax(q), "SELECT COUNT(*) FROM tj_replay_frames WHERE trick_id=%d", g_trickDbId[t]);
				SQL_ThreadQuery(g_tuple, "sql_RepHave", q, d, 1);
			}
	}
}

count_rep_tier(tier)
{
	new c;
	for (new t = 0; t < g_trickCount; t++)
		if (g_trickActive[t] && g_trickTier[t] == tier && g_repMs[t]) c++;
	return c;
}

show_rep_tiers(id)
{
	new menu[512], len, total;
	for (new t = 0; t < g_trickCount; t++)
		if (g_trickActive[t] && g_repMs[t]) total++;
	len = formatex(menu, charsmax(menu), "\yReplays - #1 runs^n\d%d tricks with a replay^n^n", total);
	for (new tier = 1; tier <= MAX_TIERS; tier++)
	{
		new c = count_rep_tier(tier);
		if (c)
			len += formatex(menu[len], charsmax(menu) - len, "\r%d. \wTier %d \d(%d)^n", tier, tier, c);
		else
			len += formatex(menu[len], charsmax(menu) - len, "\d%d. Tier %d (0)^n", tier, tier);
	}
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wExit");
	show_menu(id, 1023, menu, -1, "TJ RepTiers");
}

public mh_RepTiers(id, key)
{
	if (key == 9)
		return PLUGIN_HANDLED;
	new tier = key + 1;
	if (!count_rep_tier(tier))
	{
		show_rep_tiers(id);
		return PLUGIN_HANDLED;
	}
	new title[64];
	formatex(title, charsmax(title), "\yReplays - Tier %d", tier);
	new m = menu_create(title, "mh_RepList");
	new item[96], info[8], ts[16];
	for (new t = 0; t < g_trickCount; t++)
	{
		if (!g_trickActive[t] || g_trickTier[t] != tier || !g_repMs[t])
			continue;
		format_ms(g_repMs[t], ts, charsmax(ts));
		formatex(item, charsmax(item), "%s \d- %s \y%s", g_trickName[t], g_repName[t], ts);
		num_to_str(t, info, charsmax(info));
		menu_additem(m, item, info);
	}
	menu_setprop(m, MPROP_EXITNAME, "Back");
	menu_display(id, m, 0);
	return PLUGIN_HANDLED;
}

public mh_RepList(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		show_rep_tiers(id);
		return PLUGIN_HANDLED;
	}
	new info[8], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	start_replay(id, str_to_num(info));
	return PLUGIN_HANDLED;
}

start_replay(id, t)
{
	if (duel_blocks(id, "Replays"))
		return;
	if (t < 0 || t >= g_trickCount || !g_trickActive[t] || !g_repMs[t])
		return;
	if (!is_user_alive(id) && g_playTrick[id] < 0)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 Join the game first, then use ^4/replay^1.");
		return;
	}

	new file[192];
	replay_file(t, file, charsmax(file));
	new f = fopen(file, "rb");
	if (!f)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 That replay could not be opened.");
		return;
	}
	new magic, ms, frames, when, skip[64];
	fread(f, magic, BLOCK_INT);
	fread(f, ms, BLOCK_INT);
	fread(f, frames, BLOCK_INT);
	fread(f, when, BLOCK_INT);
	fread_blocks(f, skip, 64, BLOCK_INT);
	if (magic != REP_MAGIC || frames < 2 || frames > REC_MAX)
	{
		fclose(f);
		client_print_color(id, print_team_default, "^4[TJ]^1 That replay file is damaged.");
		return;
	}
	new Array:frs = ArrayCreate(REC_CELLS, frames);
	new Float:fr[REC_CELLS];
	for (new k = 0; k < frames; k++)
	{
		if (fread_blocks(f, fr, REC_CELLS, BLOCK_INT) != REC_CELLS)
			break;
		for (new c = 0; c < 3; c++)
			fr[1 + c] += g_zoneOff[g_trickZone[t]][c];
		ArrayPushArray(frs, fr);
	}
	fclose(f);
	if (ArraySize(frs) < 2)
	{
		ArrayDestroy(frs);
		return;
	}

	// already watching: just switch the run, keep the bot
	if (g_playTrick[id] >= 0 && is_user_connected(g_bot[id]))
	{
		ArrayDestroy(g_play[id]);
		g_play[id] = frs;
		g_playTrick[id] = t;
		g_playIdx[id] = 0;
		g_playClock[id] = 0.0;
		g_playEndWait[id] = 0.0;
		rename_bot(id);
		show_playing(id);
		return;
	}

	// remember where the viewer was, to put them back afterwards
	pev(id, pev_origin, g_retPos[id]);
	pev(id, pev_v_angle, g_retAng[id]);
	g_retDuck[id] = bool:(pev(id, pev_flags) & FL_DUCKING);
	g_retTeam[id] = get_member(id, m_iTeam);
	if (g_retTeam[id] != _:TEAM_TERRORIST && g_retTeam[id] != _:TEAM_CT)
		g_retTeam[id] = _:TEAM_CT;

	// the bot that runs the replay (the game draws players smoothly)
	new name[32];
	bot_name(t, name, charsmax(name));
	new bot = engfunc(EngFunc_CreateFakeClient, name);
	if (!bot)
	{
		ArrayDestroy(frs);
		client_print_color(id, print_team_default, "^4[TJ]^1 The server is full - a replay needs one free slot.");
		return;
	}
	engfunc(EngFunc_FreeEntPrivateData, bot);
	dllfunc(MetaFunc_CallGameEntity, "player", bot);
	set_user_info(bot, "rate", "100000");
	set_user_info(bot, "cl_updaterate", "102");
	set_user_info(bot, "cl_lw", "1");
	set_user_info(bot, "cl_lc", "1");
	set_user_info(bot, "_vgui_menus", "0");
	set_user_info(bot, "model", "gign");
	new reject[128];
	dllfunc(DLLFunc_ClientConnect, bot, name, "127.0.0.1", reject);
	if (!is_user_connected(bot))
		dllfunc(DLLFunc_ClientPutInServer, bot);
	set_pev(bot, pev_flags, pev(bot, pev_flags) | FL_FAKECLIENT);
	g_isReplayBot[bot] = true;
	set_member(bot, m_iJoiningState, JOINED);
	rg_set_user_team(bot, TEAM_CT, MODEL_CT_GIGN);
	rg_round_respawn(bot);
	rg_remove_all_items(bot);          // no knife in the replay

	g_bot[id] = bot;
	g_play[id] = frs;
	g_playTrick[id] = t;
	g_playIdx[id] = 0;
	g_playClock[id] = 0.0;
	g_playLastTime[id] = get_gametime();
	g_playEndWait[id] = 0.0;
	g_watching++;
	pack_hook();
	drive_bot(id);

	// the viewer becomes a spectator of the bot
	g_toSpec[id] = true;
	set_member(id, m_bTeamChanged, false);
	set_msg_block(get_user_msgid("DeathMsg"), BLOCK_ONCE);
	// humans_join_team CT would send them straight back to CT
	new hjt[16];
	get_cvar_string("humans_join_team", hjt, charsmax(hjt));
	set_cvar_string("humans_join_team", "any");
	rg_join_team(id, TEAM_SPECTATOR);
	set_cvar_string("humans_join_team", hjt);
	g_toSpec[id] = false;
	g_specTries[id] = 0;
	set_task(0.2, "task_SpecBot", TASK_SPECBOT + id);
	show_playing(id);
}

bot_name(t, out[], len)
{
	formatex(out, len, "[Replay] %s", g_trickName[t]);
	out[31] = 0;
}

rename_bot(id)
{
	new name[32];
	bot_name(g_playTrick[id], name, charsmax(name));
	set_user_info(g_bot[id], "name", name);
}

// point the viewer's spectator camera at the bot (first person or chase)
public task_SpecBot(taskid)
{
	new id = taskid - TASK_SPECBOT;
	if (g_playTrick[id] < 0 || !is_user_connected(id))
		return;
	new bot = g_bot[id];
	if (!is_user_alive(bot))
	{
		if (++g_specTries[id] < 15)
			set_task(0.2, "task_SpecBot", taskid);
		return;
	}
	cam_off(id);                         // no third person while watching
	rg_set_observer_mode(id, g_playThird[id] ? OBS_CHASE_FREE : OBS_IN_EYE);
	new name[32];
	get_user_name(bot, name, charsmax(name));
	rg_observer_find_next_player(id, false, name);
	if (pev(id, pev_iuser2) != bot && ++g_specTries[id] < 15)
		set_task(0.2, "task_SpecBot", taskid);
}

stop_replay(id, bool:tell, bool:putBack = true)
{
	remove_task(TASK_SPECBOT + id);
	if (g_playTrick[id] < 0 && g_play[id] == Invalid_Array)
		return;
	if (g_playTrick[id] >= 0)
	{
		g_watching--;
		pack_hook();
	}
	g_playTrick[id] = -1;
	if (g_play[id] != Invalid_Array)
		ArrayDestroy(g_play[id]);

	new bot = g_bot[id];
	g_bot[id] = 0;
	if (bot > 0 && bot <= 32 && g_isReplayBot[bot] && is_user_connected(bot))
		server_cmd("kick #%d", get_user_userid(bot));

	// back into the game where they were
	if (putBack && is_user_connected(id) && get_member(id, m_iTeam) == TEAM_SPECTATOR)
	{
		set_member(id, m_bTeamChanged, false);
		rg_set_user_team(id, g_retTeam[id], MODEL_AUTO);
		set_member(id, m_iJoiningState, JOINED);
		rg_round_respawn(id);
		set_task(0.15, "task_PutBack", TASK_PUTBACK + id);
	}
	if (tell && is_user_connected(id))
		client_print_color(id, print_team_default, "^4[TJ]^1 Replay stopped. ^4/replay^1 for another.");
}

public task_PutBack(taskid)
{
	new id = taskid - TASK_PUTBACK;
	if (!is_user_alive(id))
		return;
	new Float:zero[3], Float:view[3];
	if (g_retDuck[id])
	{
		set_pev(id, pev_flags, pev(id, pev_flags) | FL_DUCKING);
		engfunc(EngFunc_SetSize, id, Float:{-16.0, -16.0, -18.0}, Float:{16.0, 16.0, 18.0});
		view[2] = 12.0;
	}
	else
		view[2] = 17.0;
	set_pev(id, pev_view_ofs, view);
	set_pev(id, pev_velocity, zero);
	engfunc(EngFunc_SetOrigin, id, g_retPos[id]);
	new Float:ang[3];
	ang[0] = g_retAng[id][0];
	ang[1] = g_retAng[id][1];
	set_pev(id, pev_v_angle, ang);
	set_pev(id, pev_angles, ang);
	set_pev(id, pev_fixangle, 1);
	clear_history(id);
}

show_playing(id)
{
	new t = g_playTrick[id];
	if (t < 0)
		return;
	new menu[512], len, ts[16];
	format_ms(g_repMs[t], ts, charsmax(ts));
	len = formatex(menu, charsmax(menu), "\yReplay: \w%s \d(Tier %d)^n\d#1 \w%s \y%s^n^n", g_trickName[t], g_trickTier[t], g_repName[t], ts);
	len += formatex(menu[len], charsmax(menu) - len, "\r1. \wRestart^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r2. \wView: %s^n", g_playThird[id] ? "\yThird person" : "\yFirst person");
	len += formatex(menu[len], charsmax(menu) - len, "\r3. \wSpeed: %s^n", g_playSlow[id] ? "\y0.5x" : "\y1x");
	len += formatex(menu[len], charsmax(menu) - len, "\r4. \wOther replays^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r5. \wStop and go to the trick start^n");
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wStop");
	show_menu(id, MENU_KEY_1 | MENU_KEY_2 | MENU_KEY_3 | MENU_KEY_4 | MENU_KEY_5 | MENU_KEY_0, menu, -1, "TJ Playing");
}

public mh_Playing(id, key)
{
	new t = g_playTrick[id];
	if (t < 0)
		return PLUGIN_HANDLED;
	switch (key)
	{
		case 0:
		{
			g_playIdx[id] = 0;
			g_playClock[id] = 0.0;
			g_playEndWait[id] = 0.0;
		}
		case 1:
		{
			g_playThird[id] = !g_playThird[id];
			g_specTries[id] = 0;
			remove_task(TASK_SPECBOT + id);
			set_task(0.05, "task_SpecBot", TASK_SPECBOT + id);
		}
		case 2: g_playSlow[id] = !g_playSlow[id];
		case 3:
		{
			show_rep_tiers(id);
			return PLUGIN_HANDLED;
		}
		case 4:
		{
			stop_replay(id, false);
			g_selTrick[id] = t;
			set_task(0.4, "task_GotoTrick", TASK_PUTBACK + id);
			return PLUGIN_HANDLED;
		}
		default:
		{
			stop_replay(id, true);
			return PLUGIN_HANDLED;
		}
	}
	show_playing(id);
	return PLUGIN_HANDLED;
}

public task_GotoTrick(taskid)
{
	new id = taskid - TASK_PUTBACK;
	if (is_user_alive(id))
	{
		goto_trick(id, g_selTrick[id]);
		new t = g_selTrick[id];
		if (t >= 0 && t < g_trickCount && g_trickActive[t])
			show_trick(id, t);
	}
}

public fw_StartFrame()
{
	if (g_watching <= 0)
		return FMRES_IGNORED;
	for (new id = 1; id <= 32; id++)
		if (g_playTrick[id] >= 0)
			drive_bot(id);
	return FMRES_IGNORED;
}

Float:wrap180(Float:a)
{
	while (a > 180.0) a -= 360.0;
	while (a < -180.0) a += 360.0;
	return a;
}

// move the bot to where the runner was at this moment of the run
drive_bot(id)
{
	new bot = g_bot[id];
	if (!is_user_connected(id) || g_play[id] == Invalid_Array || !is_user_connected(bot))
	{
		stop_replay(id, false, bool:is_user_connected(id));
		return;
	}
	// the viewer left spectator on their own
	if (!g_toSpec[id] && get_member(id, m_iTeam) != TEAM_SPECTATOR && task_exists(TASK_SPECBOT + id) == 0 && g_playClock[id] > 0.5)
	{
		stop_replay(id, false, false);
		client_print_color(id, print_team_default, "^4[TJ]^1 Replay stopped (you left spectator).");
		return;
	}
	if (!is_user_alive(bot))
		return;
	if (pev(bot, pev_weapons) & ~(1 << 31))
		rg_remove_all_items(bot);          // the game hands out a knife on spawn

	new Float:now = get_gametime();
	new Float:dt = now - g_playLastTime[id];
	if (dt >= 0.0 && dt < 0.0095)          // the server runs up to 1000 frames a second, players see about 100
		return;
	g_playLastTime[id] = now;
	if (dt < 0.0 || dt > 0.5) dt = 0.0;
	g_playClock[id] += g_playSlow[id] ? dt * 0.5 : dt;

	new n = ArraySize(g_play[id]);
	new Float:a[REC_CELLS], Float:b[REC_CELLS];
	new i = g_playIdx[id];
	ArrayGetArray(g_play[id], min(i + 1, n - 1), b);
	while (i < n - 2 && b[0] <= g_playClock[id])
	{
		i++;
		ArrayGetArray(g_play[id], i + 1, b);
	}
	g_playIdx[id] = i;
	ArrayGetArray(g_play[id], i, a);

	// the end: hold the last frame a moment, then start again
	if (g_playClock[id] >= b[0] && i >= n - 2)
	{
		if (g_playEndWait[id] == 0.0)
			g_playEndWait[id] = now;
		else if (now - g_playEndWait[id] > 1.5)
		{
			g_playIdx[id] = 0;
			g_playClock[id] = 0.0;
			g_playEndWait[id] = 0.0;
			return;
		}
	}

	new Float:f = 0.0, Float:span = b[0] - a[0];
	if (span > 0.0)
		f = floatclamp((g_playClock[id] - a[0]) / span, 0.0, 1.0);

	new Float:pos[3], Float:vel[3], Float:va[3], Float:ang[3];
	for (new k = 0; k < 3; k++)
	{
		pos[k] = a[1 + k] + (b[1 + k] - a[1 + k]) * f;
		vel[k] = span > 0.0 ? (b[1 + k] - a[1 + k]) / span : 0.0;
	}
	if (g_playSlow[id])
		for (new k = 0; k < 3; k++) vel[k] *= 0.5;
	va[0] = a[4] + (b[4] - a[4]) * f;
	va[1] = a[5] + wrap180(b[5] - a[5]) * f;
	ang[0] = -va[0] / 3.0;
	ang[1] = va[1];
	new st = floatround(f < 0.5 ? a[6] : b[6]);
	new bool:duck = bool:(st & ST_DUCK);

	new flags = pev(bot, pev_flags);
	new Float:view[3];
	if (duck)
	{
		flags |= FL_DUCKING;
		view[2] = 12.0;
	}
	else
	{
		flags &= ~FL_DUCKING;
		view[2] = 17.0;
	}
	if (st & ST_GROUND) flags |= FL_ONGROUND; else flags &= ~FL_ONGROUND;
	set_pev(bot, pev_flags, flags);
	set_pev(bot, pev_view_ofs, view);
	set_pev(bot, pev_movetype, MOVETYPE_NOCLIP);
	set_pev(bot, pev_solid, SOLID_NOT);
	set_pev(bot, pev_takedamage, DAMAGE_NO);
	engfunc(EngFunc_SetOrigin, bot, pos);
	set_pev(bot, pev_velocity, vel);
	set_pev(bot, pev_v_angle, va);
	set_pev(bot, pev_angles, ang);

	new ms = clamp(floatround(dt * 1000.0), 0, 255);
	engfunc(EngFunc_RunPlayerMove, bot, va, 0.0, 0.0, 0.0, duck ? IN_DUCK : 0, 0, ms);
	// noclip moved it by its velocity; put it exactly where the run was
	engfunc(EngFunc_SetOrigin, bot, pos);
}

// ---------------------------------------------------------------------
// Changes from the KAYTOS admin page
// ---------------------------------------------------------------------
replay_row(t)
{
	if (g_tuple == Empty_Handle)
		return;
	new ename[72], q[512];
	sql_escape(g_repName[t], ename, charsmax(ename));
	formatex(q, charsmax(q), "REPLACE INTO tj_replays (trick_id, map, time_ms, name, saved_at) VALUES (%d, '%s', %d, '%s', %d)",
		g_trickDbId[t], g_zoneName[g_trickZone[t]], g_repMs[t], ename, get_systime());
	SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
}

stop_watchers(t)
{
	for (new i = 1; i <= 32; i++)
		if (g_playTrick[i] == t)
		{
			stop_replay(i, false);
			client_print_color(i, print_team_default, "^4[TJ]^1 That replay was removed by an admin.");
		}
}

delete_replay(t)
{
	stop_watchers(t);
	new file[192];
	replay_file(t, file, charsmax(file));
	if (file_exists(file))
		delete_file(file);
	g_repMs[t] = 0;
	g_repName[t][0] = 0;
	if (g_tuple != Empty_Handle)
	{
		new q[128];
		formatex(q, charsmax(q), "DELETE FROM tj_replays WHERE trick_id=%d", g_trickDbId[t]);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
		formatex(q, charsmax(q), "DELETE FROM tj_replay_frames WHERE trick_id=%d", g_trickDbId[t]);
		SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
	}
}

drop_trick(t)
{
	delete_replay(t);
	g_trickActive[t] = false;
	g_recMs[t] = 0;
	for (new i = 1; i <= 32; i++)
	{
		g_pbMs[i][t] = 0;
		if (g_selTrick[i] == t) g_selTrick[i] = -1;
		if (g_viewTrick[i] == t) g_viewTrick[i] = -1;
	}
	client_print_color(0, print_team_default, "^4[TJ]^1 The trick ^4%s^1 was removed.", g_trickName[t]);
}

// times were removed: new #1 time, new personal bests, maybe no replay any more
reload_times(t)
{
	if (g_tuple == Empty_Handle)
		return;
	new q[256], data[1];
	data[0] = t;
	formatex(q, charsmax(q), "SELECT steamid, MIN(time_ms) FROM tj_times WHERE trick_id=%d GROUP BY steamid", g_trickDbId[t]);
	SQL_ThreadQuery(g_tuple, "sql_ReloadTimes", q, data, sizeof(data));
}

public sql_ReloadTimes(failstate, Handle:query, error[], errnum, data[], size, Float:queuetime)
{
	if (failstate != TQUERY_SUCCESS)
	{
		log_amx("[TJ] SQL error: %s", error);
		return;
	}
	new t = data[0];
	if (t < 0 || t >= g_trickCount)
		return;

	new best = 0, steam[32], ms;
	for (new i = 1; i <= 32; i++)
		g_pbMs[i][t] = 0;
	while (SQL_MoreResults(query))
	{
		SQL_ReadResult(query, 0, steam, charsmax(steam));
		ms = SQL_ReadResult(query, 1);
		if (!best || ms < best)
			best = ms;
		for (new i = 1; i <= 32; i++)
			if (is_user_connected(i) && g_steam[i][0] && equal(g_steam[i], steam))
				g_pbMs[i][t] = ms;
		SQL_NextRow(query);
	}
	g_recMs[t] = best;
	if (g_repMs[t] && (best == 0 || g_repMs[t] < best))
		delete_replay(t);
}


// =====================================================================
// Duels (/duel)
// =====================================================================
// Trick: both race the same trick for 1-10 minutes; after every finish you go
// back to the start; the best time when the clock runs out wins.
// Tricks: a list of tricks in order; finishing one sends you to the next;
// the first to finish them all wins (out of time: most tricks done wins).

bool:duel_blocks(id, const what[])
{
	if (g_inDuel[id] < 0 || g_dState[g_inDuel[id]] < DS_READY)
		return false;
	client_print_color(id, print_team_default, "^4[TJ]^1 %s can't be used during a duel. ^4/duel^1 to forfeit.", what);
	return true;
}

public cmd_Duel(id)
{
	duel_menu(id);
	return PLUGIN_HANDLED;
}

public cmd_DuelRestart(id)
{
	if (g_inDuel[id] >= 0)
		duel_restart(id);
	return PLUGIN_HANDLED;
}

duel_menu(id)
{
	if (g_inDuel[id] < 0 && duel_of_invite(id) >= 0)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You have a duel challenge - type ^4/accept^1 or ^4/decline^1.");
		return;
	}
	new d = g_inDuel[id];
	if (d >= 0)
	{
		show_duel_in(id);
		return;
	}
	if (!is_user_alive(id))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You must be alive to duel.");
		return;
	}
	new menu[512], len;
	len = formatex(menu, charsmax(menu), "\yTrick Jump Duel^n\dChallenge a player^n^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r1. \wTrick \d- one trick, best time wins^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r2. \wTricks \d- several tricks, first to finish all wins^n");
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wExit");
	show_menu(id, MENU_KEY_1 | MENU_KEY_2 | MENU_KEY_0, menu, -1, "TJ DuelMode");
}

public mh_DuelMode(id, key)
{
	if (key > 1)
		return PLUGIN_HANDLED;
	g_sMode[id] = key == 0 ? DM_ONE : DM_SERIES;
	g_sN[id] = 0;
	show_duel_tiers(id);
	return PLUGIN_HANDLED;
}

duel_count_tier(tier)
{
	new c;
	for (new t = 0; t < g_trickCount; t++)
		if (g_trickActive[t] && g_trickTier[t] == tier) c++;
	return c;
}

show_duel_tiers(id)
{
	new menu[700], len;
	if (g_sMode[id] == DM_ONE)
		len = formatex(menu, charsmax(menu), "\yDuel - Trick^n\dPick the trick^n^n");
	else
	{
		len = formatex(menu, charsmax(menu), "\yDuel - Tricks^n\dPick tricks in the order you want them (%d/%d)^n", g_sN[id], MAX_DT);
		if (g_sN[id])
		{
			len += formatex(menu[len], charsmax(menu) - len, "\w");
			for (new k = 0; k < g_sN[id] && len < 400; k++)
				len += formatex(menu[len], charsmax(menu) - len, "%s%s", k ? " > " : "", g_trickName[g_sTr[id][k]]);
			len += formatex(menu[len], charsmax(menu) - len, "^n");
		}
		len += formatex(menu[len], charsmax(menu) - len, "^n");
	}
	for (new tier = 1; tier <= MAX_TIERS; tier++)
	{
		new c = duel_count_tier(tier);
		if (c)
			len += formatex(menu[len], charsmax(menu) - len, "\r%d. \wTier %d \d(%d)^n", tier, tier, c);
		else
			len += formatex(menu[len], charsmax(menu) - len, "\d%d. Tier %d (0)^n", tier, tier);
	}
	if (g_sMode[id] == DM_SERIES && g_sN[id])
		len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \yContinue with %d %s", g_sN[id], g_sN[id] == 1 ? "trick" : "tricks");
	else
		len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wBack");
	show_menu(id, 1023, menu, -1, "TJ DuelTiers");
}

public mh_DuelTiers(id, key)
{
	if (key == 9)
	{
		if (g_sMode[id] == DM_SERIES && g_sN[id])
			show_duel_time(id);
		else
			duel_menu(id);
		return PLUGIN_HANDLED;
	}
	new tier = key + 1;
	if (!duel_count_tier(tier))
	{
		show_duel_tiers(id);
		return PLUGIN_HANDLED;
	}
	g_sTier[id] = tier;
	show_duel_list(id, 0);
	return PLUGIN_HANDLED;
}

duel_picked(id, t)
{
	for (new k = 0; k < g_sN[id]; k++)
		if (g_sTr[id][k] == t) return k;
	return -1;
}

show_duel_list(id, page)
{
	new title[96];
	formatex(title, charsmax(title), "\yDuel - Tier %d^n\d%s", g_sTier[id], g_sMode[id] == DM_ONE ? "Pick the trick" : "Pick / unpick tricks");
	new m = menu_create(title, "mh_DuelList");
	new item[96], info[8];
	if (g_sMode[id] == DM_SERIES && g_sN[id])
	{
		formatex(item, charsmax(item), "\yContinue with %d %s", g_sN[id], g_sN[id] == 1 ? "trick" : "tricks");
		menu_additem(m, item, "-1");
	}
	for (new t = 0; t < g_trickCount; t++)
	{
		if (!g_trickActive[t] || g_trickTier[t] != g_sTier[id])
			continue;
		new k = duel_picked(id, t);
		if (k >= 0)
			formatex(item, charsmax(item), "%s \y[#%d]", g_trickName[t], k + 1);
		else
			formatex(item, charsmax(item), "%s", g_trickName[t]);
		num_to_str(t, info, charsmax(info));
		menu_additem(m, item, info);
	}
	menu_setprop(m, MPROP_EXITNAME, "Back");
	menu_display(id, m, page);
}

public mh_DuelList(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		show_duel_tiers(id);
		return PLUGIN_HANDLED;
	}
	new info[8], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	new t = str_to_num(info);
	if (t < 0)
	{
		show_duel_time(id);
		return PLUGIN_HANDLED;
	}
	if (g_sMode[id] == DM_ONE)
	{
		g_sTr[id][0] = t;
		g_sN[id] = 1;
		show_duel_time(id);
		return PLUGIN_HANDLED;
	}
	new k = duel_picked(id, t);
	if (k >= 0)
	{
		for (new j = k; j < g_sN[id] - 1; j++)
			g_sTr[id][j] = g_sTr[id][j + 1];
		g_sN[id]--;
	}
	else if (g_sN[id] < MAX_DT)
		g_sTr[id][g_sN[id]++] = t;
	else
		client_print_color(id, print_team_default, "^4[TJ]^1 A duel can have up to %d tricks.", MAX_DT);
	show_duel_list(id, item / 7);
	return PLUGIN_HANDLED;
}

show_duel_time(id)
{
	new menu[512], len;
	len = formatex(menu, charsmax(menu), "\yDuel - time limit^n\d%s^n^n", g_sMode[id] == DM_ONE ? "Best time when the time is up wins" : "Out of time: most tricks done wins");
	for (new m = 1; m <= 9; m++)
		len += formatex(menu[len], charsmax(menu) - len, "\r%d. \w%d min^n", m, m);
	len += formatex(menu[len], charsmax(menu) - len, "\r0. \w10 min");
	show_menu(id, 1023, menu, -1, "TJ DuelTime");
}

public mh_DuelTime(id, key)
{
	g_sLimit[id] = (key == 9) ? 10 : key + 1;
	show_duel_players(id);
	return PLUGIN_HANDLED;
}

show_duel_players(id)
{
	new m = menu_create("\yDuel - who do you challenge?", "mh_DuelPlayers");
	new name[32], info[8], n;
	for (new p = 1; p <= 32; p++)
	{
		if (p == id || !is_user_connected(p) || is_user_bot(p) || is_user_hltv(p) || g_isReplayBot[p])
			continue;
		get_user_name(p, name, charsmax(name));
		num_to_str(get_user_userid(p), info, charsmax(info));
		if (g_inDuel[p] >= 0)
		{
			new item[64];
			formatex(item, charsmax(item), "\d%s (in a duel)", name);
			menu_additem(m, item, "0");
		}
		else
			menu_additem(m, name, info);
		n++;
	}
	if (!n)
	{
		menu_destroy(m);
		client_print_color(id, print_team_default, "^4[TJ]^1 Nobody else is on the server to duel.");
		return;
	}
	menu_setprop(m, MPROP_EXITNAME, "Cancel");
	menu_display(id, m, 0);
}

public mh_DuelPlayers(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		return PLUGIN_HANDLED;
	}
	new info[8], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	new opp = find_player("k", str_to_num(info));
	if (!opp || g_inDuel[opp] >= 0 || g_inDuel[id] >= 0)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 That player can't duel right now.");
		return PLUGIN_HANDLED;
	}
	duel_invite(id, opp);
	return PLUGIN_HANDLED;
}

duel_desc(d, out[], len)
{
	new l;
	if (g_dMode[d] == DM_ONE)
		l = formatex(out, len, "Trick: %s (Tier %d)", g_trickName[g_dTr[d][0]], g_trickTier[g_dTr[d][0]]);
	else
	{
		l = formatex(out, len, "Tricks: ");
		for (new k = 0; k < g_dN[d] && l < len - 40; k++)
			l += formatex(out[l], len - l, "%s%s", k ? ", " : "", g_trickName[g_dTr[d][k]]);
	}
	return l;
}

duel_invite(id, opp)
{
	new d = -1;
	for (new k = 0; k < MAX_DUELS; k++)
		if (g_dState[k] == DS_FREE) { d = k; break; }
	if (d < 0)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 Too many duels at once - try again in a moment.");
		return;
	}
	for (new k = 0; k < g_sN[id]; k++)
		if (!g_trickActive[g_sTr[id][k]])
		{
			client_print_color(id, print_team_default, "^4[TJ]^1 One of the tricks was removed - pick again.");
			return;
		}
	g_dState[d] = DS_INVITE;
	g_dP[d][0] = id;
	g_dP[d][1] = opp;
	g_dMode[d] = g_sMode[id];
	g_dN[d] = g_sN[id];
	for (new k = 0; k < g_sN[id]; k++)
		g_dTr[d][k] = g_sTr[id][k];
	g_dLimit[d] = g_sLimit[id] * 60;
	for (new s = 0; s < 2; s++)
	{
		g_dReady[d][s] = false;
		g_dBest[d][s] = 0;
		g_dStep[d][s] = 0;
	}
	g_inDuel[id] = d;
	get_user_authid(id, g_dSteam[d][0], 31);
	get_user_authid(opp, g_dSteam[d][1], 31);
	get_user_name(id, g_dName[d][0], 31);
	get_user_name(opp, g_dName[d][1], 31);

	new name[32], desc[256], menu[640], len;
	get_user_name(id, name, charsmax(name));
	duel_desc(d, desc, charsmax(desc));
	len = formatex(menu, charsmax(menu), "\y%s challenges you to a duel!^n^n\w%s^n\d%s - %d min^n^n",
		name, desc, g_dMode[d] == DM_ONE ? "Best time wins" : "First to finish all wins", g_sLimit[id]);
	len += formatex(menu[len], charsmax(menu) - len, "\r1. \wAccept^n\r2. \wDecline");
	show_menu(opp, MENU_KEY_1 | MENU_KEY_2, menu, 30, "TJ DuelInvite");

	new oname[32];
	get_user_name(opp, oname, charsmax(oname));
	client_print_color(id, print_team_default, "^4[TJ]^1 Challenge sent to ^4%s^1 - waiting for an answer (30 s).", oname);
	client_print_color(opp, print_team_default, "^4[TJ]^3 %s^1 challenges you to a duel: ^4%s^1 - press ^41^1 or type ^4/accept^1 (^4/decline^1)", name, desc);
	set_task(30.0, "task_DuelInviteExpire", TASK_DINV + d);
}

duel_of_invite(opp)
{
	for (new d = 0; d < MAX_DUELS; d++)
		if (g_dState[d] == DS_INVITE && g_dP[d][1] == opp) return d;
	return -1;
}

public task_DuelInviteExpire(taskid)
{
	new d = taskid - TASK_DINV;
	if (g_dState[d] != DS_INVITE)
		return;
	if (is_user_connected(g_dP[d][0]))
		client_print_color(g_dP[d][0], print_team_default, "^4[TJ]^1 No answer to your duel challenge.");
	duel_free(d);
}

public mh_DuelInvite(id, key)
{
	duel_answer(id, key == 0);
	return PLUGIN_HANDLED;
}

// the challenged player accepts (menu key 1 or /accept) or declines
duel_answer(id, bool:yes)
{
	new d = duel_of_invite(id);
	if (d < 0)
	{
		if (yes)
			client_print_color(id, print_team_default, "^4[TJ]^1 You have no duel challenge to answer.");
		return;
	}
	remove_task(TASK_DINV + d);
	new a = g_dP[d][0];
	new name[32];
	get_user_name(id, name, charsmax(name));
	if (!yes)
	{
		client_print_color(a, print_team_default, "^4[TJ]^3 %s^1 declined your duel.", name);
		client_print_color(id, print_team_default, "^4[TJ]^1 Duel declined.");
		duel_free(d);
		return;
	}
	if (g_inDuel[id] >= 0 || !is_user_connected(a))
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 The duel can't start right now.");
		if (is_user_connected(a))
			client_print_color(a, print_team_default, "^4[TJ]^1 The duel can't start right now.");
		duel_free(d);
		return;
	}
	g_inDuel[id] = d;
	g_dState[d] = DS_READY;
	g_dReadyEnd[d] = get_gametime() + READY_SECS;
	for (new s = 0; s < 2; s++)
	{
		new p = g_dP[d][s];
		g_dReady[d][s] = false;
		duel_bring_in(p);
		client_print_color(p, print_team_default, "^4[TJ]^1 Duel accepted! Press ^41^1 or type ^4/ready^1 when you are ready.");
		client_cmd(p, "spk buttons/blip1");
		show_duel_ready(p);
	}
	remove_task(TASK_DUEL + d);
	set_task(1.0, "task_Duel", TASK_DUEL + d);
}

// make sure a duel player is alive and playing (not watching a replay / spectating)
duel_bring_in(p)
{
	if (!is_user_connected(p))
		return;
	if (g_playTrick[p] >= 0)
		stop_replay(p, false);
	if (get_member(p, m_iTeam) == TEAM_SPECTATOR)
	{
		g_specSaved[p] = false;
		go_back(p);
	}
	else if (!is_user_alive(p))
		rg_round_respawn(p);
	if (g_noclip[p] && is_user_alive(p))
	{
		g_noclip[p] = false;
		set_user_noclip(p, 0);
	}
}

show_duel_ready(id)
{
	new d = g_inDuel[id];
	if (d < 0 || g_dState[d] != DS_READY)
		return;
	new s = g_dP[d][0] == id ? 0 : 1;
	new other = g_dP[d][1 - s];
	new oname[32], desc[256], menu[640], len;
	get_user_name(other, oname, charsmax(oname));
	duel_desc(d, desc, charsmax(desc));
	new left = floatround(g_dReadyEnd[d] - get_gametime(), floatround_ceil);
	if (left < 0) left = 0;
	len = formatex(menu, charsmax(menu), "\yREADY CHECK^n\wDuel vs %s^n^n\w%s^n\d%d min - %s^n^n", oname, desc, g_dLimit[d] / 60,
		g_dMode[d] == DM_ONE ? "best time wins" : "first to finish all wins");
	len += formatex(menu[len], charsmax(menu) - len, "\wYou: %s   \w%s: %s^n^n", g_dReady[d][s] ? "\yREADY" : "\rnot ready", oname, g_dReady[d][1 - s] ? "\yREADY" : "\rnot ready");
	if (g_dReady[d][s])
		len += formatex(menu[len], charsmax(menu) - len, "\dWaiting for %s... (%d s)^n", oname, left);
	else
		len += formatex(menu[len], charsmax(menu) - len, "\r1. \yI'm ready! \d(%d s)^n", left);
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wCancel the duel");
	show_menu(id, MENU_KEY_1 | MENU_KEY_0, menu, -1, "TJ DuelReady");
}

public mh_DuelReady(id, key)
{
	new d = g_inDuel[id];
	if (d < 0 || g_dState[d] != DS_READY)
		return PLUGIN_HANDLED;
	if (key == 9)
	{
		duel_cancel(d, id);
		return PLUGIN_HANDLED;
	}
	if (key == 0)
		duel_set_ready(id);
	else
		show_duel_ready(id);
	return PLUGIN_HANDLED;
}

duel_set_ready(id)
{
	new d = g_inDuel[id];
	if (d < 0 || g_dState[d] != DS_READY)
		return;
	new s = g_dP[d][0] == id ? 0 : 1;
	if (!g_dReady[d][s])
	{
		g_dReady[d][s] = true;
		new name[32];
		get_user_name(id, name, charsmax(name));
		client_print_color(g_dP[d][1 - s], print_team_default, "^4[TJ]^3 %s^1 is ready.", name);
		client_cmd(id, "spk buttons/blip1");
	}
	if (g_dReady[d][0] && g_dReady[d][1])
		duel_go(d);
	else
	{
		show_duel_ready(g_dP[d][0]);
		show_duel_ready(g_dP[d][1]);
	}
}

// both ready: announce, teleport to the first trick, freeze, count down
duel_go(d)
{
	g_dState[d] = DS_COUNT;
	g_dCount[d] = 3;
	new desc[256];
	duel_desc(d, desc, charsmax(desc));
	client_print_color(0, print_team_default, "^4[TJ]^1 Duel started: ^3%s^1 vs ^3%s^1 - ^4%s^1 (%d min, %s)",
		g_dName[d][0], g_dName[d][1], desc, g_dLimit[d] / 60, g_dMode[d] == DM_ONE ? "best time wins" : "first to finish all wins");
	for (new s = 0; s < 2; s++)
	{
		new p = g_dP[d][s];
		show_menu(p, 0, " ", 1);
		duel_bring_in(p);
		duel_tp(p, g_dTr[d][0]);
		set_pev(p, pev_flags, pev(p, pev_flags) | FL_FROZEN);
		set_hudmessage(255, 200, 60, -1.0, 0.25, 0, 0.0, 3.0, 0.1, 0.3, -1);
		ShowSyncHudMsg(p, g_hudDuel, "DUEL STARTS^n%s vs %s^n%s", g_dName[d][0], g_dName[d][1], g_trickName[g_dTr[d][0]]);
	}
	remove_task(TASK_DUEL + d);
	set_task(1.0, "task_Duel", TASK_DUEL + d);
}

// countdown, then once a second: time left, HUD, end of time
public task_Duel(taskid)
{
	new d = taskid - TASK_DUEL;
	if (g_dState[d] == DS_READY)
	{
		if (get_gametime() >= g_dReadyEnd[d])
		{
			for (new s = 0; s < 2; s++)
				if (is_user_connected(g_dP[d][s]))
					client_print_color(g_dP[d][s], print_team_default, "^4[TJ]^1 Duel cancelled - not everyone was ready in time.");
			duel_free(d);
			return;
		}
		for (new s = 0; s < 2; s++)
		{
			new p = g_dP[d][s];
			if (!g_dReady[d][s])
			{
				show_duel_ready(p);
				set_hudmessage(255, 200, 60, -1.0, 0.25, 0, 0.0, 1.1, 0.0, 0.0, -1);
				ShowSyncHudMsg(p, g_hudDuel, "READY CHECK - press 1 or type /ready");
			}
		}
		set_task(1.0, "task_Duel", TASK_DUEL + d);
		return;
	}
	if (g_dState[d] == DS_COUNT)
	{
		if (g_dCount[d] > 0)
		{
			for (new s = 0; s < 2; s++)
			{
				client_print(g_dP[d][s], print_center, "%d", g_dCount[d]);
				client_cmd(g_dP[d][s], "spk buttons/blip1");
			}
			g_dCount[d]--;
			set_task(1.0, "task_Duel", TASK_DUEL + d);
			return;
		}
		g_dState[d] = DS_RUN;
		g_dStart[d] = get_gametime();
		for (new s = 0; s < 2; s++)
		{
			new p = g_dP[d][s];
			duel_tp(p, g_dTr[d][0]);
			set_pev(p, pev_flags, pev(p, pev_flags) & ~FL_FROZEN);
			clear_history(p);
			g_cpHave[p] = false;
			show_duel_in(p);
			client_print(p, print_center, "GO!");
			client_cmd(p, "spk buttons/blip2");
		}
		set_task(0.5, "task_Duel", TASK_DUEL + d);
		return;
	}
	if (g_dState[d] != DS_RUN)
		return;

	new Float:left = float(g_dLimit[d]) - (get_gametime() - g_dStart[d]);
	if (left <= 0.0)
	{
		duel_timeup(d);
		return;
	}
	new secs = floatround(left, floatround_ceil);
	for (new s = 0; s < 2; s++)
	{
		new p = g_dP[d][s], o = g_dP[d][1 - s];
		new oname[32], line[192], mine[24], theirs[24];
		get_user_name(o, oname, charsmax(oname));
		if (g_dMode[d] == DM_ONE)
		{
			if (g_dBest[d][s]) format_ms(g_dBest[d][s], mine, charsmax(mine)); else copy(mine, charsmax(mine), "-");
			if (g_dBest[d][1 - s]) format_ms(g_dBest[d][1 - s], theirs, charsmax(theirs)); else copy(theirs, charsmax(theirs), "-");
			formatex(line, charsmax(line), "DUEL vs %s  %d:%02d^n%s^nYou: %s   %s: %s", oname, secs / 60, secs % 60,
				g_trickName[g_dTr[d][0]], mine, oname, theirs);
		}
		else
		{
			new st = g_dStep[d][s];
			formatex(line, charsmax(line), "DUEL vs %s  %d:%02d^nNow: %s (%d/%d)^nYou: %d/%d   %s: %d/%d", oname, secs / 60, secs % 60,
				st < g_dN[d] ? g_trickName[g_dTr[d][st]] : "done", min(st + 1, g_dN[d]), g_dN[d],
				st, g_dN[d], oname, g_dStep[d][1 - s], g_dN[d]);
		}
		set_hudmessage(255, 200, 60, -1.0, 0.12, 0, 0.0, 1.1, 0.0, 0.0, -1);
		ShowSyncHudMsg(p, g_hudDuel, "%s", line);
	}
	set_task(0.5, "task_Duel", TASK_DUEL + d);
}

// called for every finished trick
duel_finish(id, t, ms)
{
	new d = g_inDuel[id];
	if (d < 0 || g_dState[d] != DS_RUN)
		return;
	new s = g_dP[d][0] == id ? 0 : 1;
	new timestr[16];
	format_ms(ms, timestr, charsmax(timestr));

	if (g_dMode[d] == DM_ONE)
	{
		if (t != g_dTr[d][0])
			return;
		if (!g_dBest[d][s] || ms < g_dBest[d][s])
		{
			g_dBest[d][s] = ms;
			client_print_color(id, print_team_default, "^4[TJ]^1 Duel: ^4%s^1 - your best so far.", timestr);
			client_print_color(g_dP[d][1 - s], print_team_default, "^4[TJ]^1 Duel: your opponent did it in ^4%s^1.", timestr);
		}
		else
		{
			new best[16];
			format_ms(g_dBest[d][s], best, charsmax(best));
			client_print_color(id, print_team_default, "^4[TJ]^1 Duel: %s - your best stays ^4%s^1.", timestr, best);
		}
		set_task(1.0, "task_DuelBack", TASK_DTP + id);
		return;
	}

	new st = g_dStep[d][s];
	if (st >= g_dN[d] || t != g_dTr[d][st])
		return;
	g_dStep[d][s] = ++st;
	if (st >= g_dN[d])
	{
		duel_end(d, s, floatround((get_gametime() - g_dStart[d]) * 1000.0));
		return;
	}
	client_print_color(id, print_team_default, "^4[TJ]^1 Duel: %d/%d done - next: ^4%s", st, g_dN[d], g_trickName[g_dTr[d][st]]);
	set_task(0.6, "task_DuelBack", TASK_DTP + id);
}

// back to the start of the current trick (after a finish, or /r)
public task_DuelBack(taskid)
{
	new id = taskid - TASK_DTP;
	new d = g_inDuel[id];
	if (d < 0 || g_dState[d] != DS_RUN || !is_user_alive(id))
		return;
	new s = g_dP[d][0] == id ? 0 : 1;
	duel_tp(id, g_dMode[d] == DM_ONE ? g_dTr[d][0] : g_dTr[d][min(g_dStep[d][s], g_dN[d] - 1)]);
}

duel_restart(id)
{
	new d = g_inDuel[id];
	if (d < 0 || g_dState[d] != DS_RUN)
		return;
	remove_task(TASK_DTP + id);
	set_task(0.05, "task_DuelBack", TASK_DTP + id);
}

duel_tp(id, t)
{
	if (!is_user_alive(id) || t < 0 || t >= g_trickCount)
		return;
	if (g_noclip[id])
	{
		g_noclip[id] = false;
		set_user_noclip(id, 0);
	}
	clear_history(id);
	if (g_hub) g_pZone[id] = g_trickZone[t];
	new Float:origin[3], Float:angles[3], Float:zero[3];
	origin[0] = g_trickStart[t][0];
	origin[1] = g_trickStart[t][1];
	origin[2] = g_trickStart[t][2];
	angles[1] = g_trickStart[t][3];
	set_pev(id, pev_velocity, zero);
	engfunc(EngFunc_SetOrigin, id, origin);
	set_pev(id, pev_angles, angles);
	set_pev(id, pev_v_angle, angles);
	set_pev(id, pev_fixangle, 1);
	g_selTrick[id] = t;
}

duel_timeup(d)
{
	if (g_dMode[d] == DM_ONE)
	{
		new a = g_dBest[d][0], b = g_dBest[d][1];
		if (!a && !b)
			duel_end(d, -1, 0);
		else if (a && (!b || a < b))
			duel_end(d, 0, a);
		else if (b && (!a || b < a))
			duel_end(d, 1, b);
		else
			duel_end(d, -1, a);
	}
	else
	{
		new a = g_dStep[d][0], b = g_dStep[d][1];
		if (a > b) duel_end(d, 0, 0);
		else if (b > a) duel_end(d, 1, 0);
		else duel_end(d, -1, 0);
	}
}

// save a finished duel (for the Ranked W/L list)
duel_save(d, winner, ms, const reason[])
{
	if (g_tuple == Empty_Handle)
		return;
	new ea[64], eb[64], na[96], nb[96], tr[256], etr[512], q[1200], len;
	sql_escape(g_dSteam[d][0], ea, charsmax(ea));
	sql_escape(g_dSteam[d][1], eb, charsmax(eb));
	sql_escape(g_dName[d][0], na, charsmax(na));
	sql_escape(g_dName[d][1], nb, charsmax(nb));
	for (new k = 0; k < g_dN[d]; k++)
		len += formatex(tr[len], charsmax(tr) - len, "%s%s", k ? ", " : "", g_trickName[g_dTr[d][k]]);
	sql_escape(tr, etr, charsmax(etr));
	formatex(q, charsmax(q), "INSERT INTO tj_duels (map, mode, a_steamid, a_name, b_steamid, b_name, winner, time_ms, tricks, reason, played_at) VALUES ('%s', %d, '%s', '%s', '%s', '%s', %d, %d, '%s', '%s', %d)",
		g_zoneName[g_trickZone[g_dTr[d][0]]], g_dMode[d], ea, na, eb, nb, winner, ms, etr, reason, get_systime());
	SQL_ThreadQuery(g_tuple, "sql_Ignore", q);
}

// winner: 0/1 = slot, -1 = draw. ms: winning time.
duel_end(d, winner, ms)
{
	duel_save(d, winner, ms, winner < 0 ? "draw" : (ms ? "finished" : "time"));

	new na[32], nb[32], desc[256], timestr[16], other[24];
	get_user_name(g_dP[d][0], na, charsmax(na));
	get_user_name(g_dP[d][1], nb, charsmax(nb));
	duel_desc(d, desc, charsmax(desc));

	if (winner < 0)
	{
		if (g_dMode[d] == DM_ONE && ms)
		{
			format_ms(ms, timestr, charsmax(timestr));
			client_print_color(0, print_team_default, "^4[TJ]^1 Duel ^3%s^1 vs ^3%s^1 is a draw - both ^4%s^1 (%s)", na, nb, timestr, desc);
		}
		else if (g_dMode[d] == DM_ONE)
			client_print_color(0, print_team_default, "^4[TJ]^1 Duel ^3%s^1 vs ^3%s^1 is a draw - nobody finished (%s)", na, nb, desc);
		else
			client_print_color(0, print_team_default, "^4[TJ]^1 Duel ^3%s^1 vs ^3%s^1 is a draw - %d/%d each (%s)", na, nb, g_dStep[d][0], g_dN[d], desc);
	}
	else
	{
		new w = g_dP[d][winner];
		new wn[32], ln[32];
		copy(wn, charsmax(wn), winner == 0 ? na : nb);
		copy(ln, charsmax(ln), winner == 0 ? nb : na);
		if (g_dMode[d] == DM_ONE)
		{
			format_ms(ms, timestr, charsmax(timestr));
			if (g_dBest[d][1 - winner]) format_ms(g_dBest[d][1 - winner], other, charsmax(other)); else copy(other, charsmax(other), "no time");
			client_print_color(0, w, "^4[TJ]^3 %s^1 won the duel vs ^3%s^1 - ^4%s^1 in ^4%s^1 (%s: %s)", wn, ln, g_trickName[g_dTr[d][0]], timestr, ln, other);
		}
		else if (ms)
		{
			format_ms(ms, timestr, charsmax(timestr));
			client_print_color(0, w, "^4[TJ]^3 %s^1 won the duel vs ^3%s^1 - all %d tricks in ^4%s^1 (%s: %d/%d) - %s", wn, ln, g_dN[d], timestr, ln, g_dStep[d][1 - winner], g_dN[d], desc);
		}
		else
			client_print_color(0, w, "^4[TJ]^3 %s^1 won the duel vs ^3%s^1 on time - %d/%d vs %d/%d tricks - %s", wn, ln, g_dStep[d][winner], g_dN[d], g_dStep[d][1 - winner], g_dN[d], desc);
	}
	for (new s = 0; s < 2; s++)
	{
		new p = g_dP[d][s];
		if (is_user_connected(p))
		{
			client_cmd(p, "spk %s", (winner == s) ? "buttons/bell1" : "buttons/button10");
			ClearSyncHud(p, g_hudDuel);
		}
	}
	duel_free(d);
}

duel_cancel(d, by)
{
	new name[32];
	get_user_name(by, name, charsmax(name));
	for (new s = 0; s < 2; s++)
		if (is_user_connected(g_dP[d][s]))
			client_print_color(g_dP[d][s], print_team_default, "^4[TJ]^1 The duel was cancelled by ^3%s^1.", name);
	duel_free(d);
}

// a player leaves or forfeits: a running duel is won by the other one
duel_leave(id, const why[])
{
	new d = g_inDuel[id];
	if (d < 0)
		return;
	if (g_dState[d] == DS_RUN)
	{
		new s = g_dP[d][0] == id ? 0 : 1;
		new name[32], oname[32];
		get_user_name(id, name, charsmax(name));
		get_user_name(g_dP[d][1 - s], oname, charsmax(oname));
		client_print_color(0, print_team_default, "^4[TJ]^3 %s^1 won the duel vs ^3%s^1 - %s %s.", oname, name, name, why);
		duel_save(d, 1 - s, 0, "forfeit");
		for (new k = 0; k < 2; k++)
			if (is_user_connected(g_dP[d][k])) ClearSyncHud(g_dP[d][k], g_hudDuel);
		duel_free(d);
	}
	else
		duel_cancel(d, id);
}

duel_free(d)
{
	remove_task(TASK_DUEL + d);
	remove_task(TASK_DINV + d);
	for (new s = 0; s < 2; s++)
	{
		new p = g_dP[d][s];
		if (p > 0 && p <= 32)
		{
			if (g_inDuel[p] == d)
				g_inDuel[p] = -1;
			remove_task(TASK_DTP + p);
			if (is_user_connected(p))
				set_pev(p, pev_flags, pev(p, pev_flags) & ~FL_FROZEN);
		}
	}
	g_dState[d] = DS_FREE;
	g_dP[d][0] = g_dP[d][1] = 0;
}

show_duel_in(id)
{
	new d = g_inDuel[id];
	if (g_dState[d] == DS_READY)
	{
		show_duel_ready(id);
		return;
	}
	new menu[512], len;
	len = formatex(menu, charsmax(menu), "\yDuel^n\d%s^n^n", g_dState[d] == DS_RUN ? "Going to a checkpoint starts the trick over" : "Waiting for the duel to start");
	if (g_dState[d] == DS_RUN)
	{
		len += formatex(menu[len], charsmax(menu) - len, "\r1. \wSave checkpoint \d(CP)^n");
		if (g_cpHave[id])
			len += formatex(menu[len], charsmax(menu) - len, "\r2. \wGo to checkpoint \d(GCP)^n^n");
		else
			len += formatex(menu[len], charsmax(menu) - len, "\d2. Go to checkpoint (GCP)^n^n");
		len += formatex(menu[len], charsmax(menu) - len, "\r3. \wBack to the trick start \d(/r)^n");
	}
	else
		len += formatex(menu[len], charsmax(menu) - len, "\d1. Save checkpoint (CP)^n2. Go to checkpoint (GCP)^n3. Back to the trick start^n");
	len += formatex(menu[len], charsmax(menu) - len, "\r4. \w%s^n", g_dState[d] == DS_RUN ? "Forfeit" : "Cancel");
	len += formatex(menu[len], charsmax(menu) - len, "^n\r0. \wClose");
	show_menu(id, MENU_KEY_1 | MENU_KEY_2 | MENU_KEY_3 | MENU_KEY_4 | MENU_KEY_0, menu, -1, "TJ DuelMenu");
}

public mh_DuelIn(id, key)
{
	new d = g_inDuel[id];
	if (d < 0)
		return PLUGIN_HANDLED;
	new bool:run = g_dState[d] == DS_RUN;
	switch (key)
	{
		case 0: if (run) save_cp(id);
		case 1: if (run) go_cp(id);
		case 2: if (run) duel_restart(id);
		case 3: { duel_leave(id, "gave up"); return PLUGIN_HANDLED; }
		default: return PLUGIN_HANDLED;
	}
	if (g_inDuel[id] >= 0)
		show_duel_in(id);       // keep the menu open, like the main menu
	return PLUGIN_HANDLED;
}


// =====================================================================
// /spec, /back
// =====================================================================
public cmd_Spec(id) { go_spec(id); return PLUGIN_HANDLED; }
public cmd_Back(id) { go_back(id); return PLUGIN_HANDLED; }

go_spec(id)
{
	hat_remove(id);
	cape_remove(id);
	pack_remove(id);
	mask_remove(id);
	if (g_third[id])
		cam_off(id);
	if (g_inDuel[id] >= 0)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You are in a duel - ^4/duel^1 to forfeit first.");
		return;
	}
	if (g_playTrick[id] >= 0)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You are already watching a replay - ^4/back^1 to stop.");
		return;
	}
	if (get_member(id, m_iTeam) == TEAM_SPECTATOR)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You are already a spectator - ^4/back^1 to play.");
		return;
	}
	// remember where you were, to come back to the same spot
	if (is_user_alive(id))
	{
		pev(id, pev_origin, g_retPos[id]);
		pev(id, pev_v_angle, g_retAng[id]);
		g_retDuck[id] = bool:(pev(id, pev_flags) & FL_DUCKING);
		g_specSaved[id] = true;
	}
	else
		g_specSaved[id] = false;
	g_retTeam[id] = get_member(id, m_iTeam);
	if (g_retTeam[id] != _:TEAM_TERRORIST && g_retTeam[id] != _:TEAM_CT)
		g_retTeam[id] = _:TEAM_CT;

	set_member(id, m_bTeamChanged, false);
	set_msg_block(get_user_msgid("DeathMsg"), BLOCK_ONCE);
	new hjt[16];
	get_cvar_string("humans_join_team", hjt, charsmax(hjt));
	set_cvar_string("humans_join_team", "any");
	rg_join_team(id, TEAM_SPECTATOR);
	set_cvar_string("humans_join_team", hjt);
	if (get_member(id, m_iTeam) == TEAM_SPECTATOR)
		client_print_color(id, print_team_default, "^4[TJ]^1 You are spectating. ^4/back^1 to play again (same spot).");
	else
		client_print_color(id, print_team_default, "^4[TJ]^1 Could not move you to spectator.");
}

go_back(id)
{
	if (g_playTrick[id] >= 0)
	{
		stop_replay(id, true);
		return;
	}
	if (get_member(id, m_iTeam) != TEAM_SPECTATOR)
	{
		client_print_color(id, print_team_default, "^4[TJ]^1 You are already playing.");
		return;
	}
	new team = g_retTeam[id];
	if (team != _:TEAM_TERRORIST && team != _:TEAM_CT)
		team = _:TEAM_CT;
	set_member(id, m_bTeamChanged, false);
	rg_set_user_team(id, team, MODEL_AUTO);
	set_member(id, m_iJoiningState, JOINED);
	rg_round_respawn(id);
	if (g_specSaved[id])
		set_task(0.15, "task_PutBack", TASK_PUTBACK + id);
	g_specSaved[id] = false;
}

// =====================================================================
// /guns
// =====================================================================
public cmd_Guns(id) { show_guns(id); return PLUGIN_HANDLED; }

show_guns(id)
{
	new m = menu_create("\yGuns \d(no ammo, normal speed)", "mh_Guns");
	new item[64], info[8];
	menu_additem(m, "\wKnife only \d(250)", "-1");
	for (new g = 0; g < sizeof(GUN_NAME); g++)
	{
		new bool:have = (g_gun[id][g < GUN_PISTOLS ? 0 : 1] == g);
		formatex(item, charsmax(item), "%s%s \d(%d)%s", have ? "\y" : "\w", GUN_NAME[g], GUN_SPEED[g], have ? " \y*" : "");
		num_to_str(g, info, charsmax(info));
		menu_additem(m, item, info);
	}
	menu_display(id, m, 0);
}

public mh_Guns(id, menu, item)
{
	if (item == MENU_EXIT)
	{
		menu_destroy(menu);
		return PLUGIN_HANDLED;
	}
	new info[8], name[64], access, cb;
	menu_item_getinfo(menu, item, access, info, charsmax(info), name, charsmax(name), cb);
	menu_destroy(menu);
	new g = str_to_num(info);
	if (g < 0)
	{
		g_gun[id][0] = g_gun[id][1] = -1;
		if (is_user_alive(id))
		{
			strip_user_weapons(id);
			give_item(id, "weapon_knife");
		}
		client_print_color(id, print_team_default, "^4[TJ]^1 Knife only.");
		show_guns(id);
		return PLUGIN_HANDLED;
	}
	g_gun[id][g < GUN_PISTOLS ? 0 : 1] = g;
	if (is_user_alive(id))
	{
		give_gun(id, g);
		engclient_cmd(id, GUN_CLASS[g]);
	}
	client_print_color(id, print_team_default, "^4[TJ]^1 You got the ^4%s^1 (speed %d, no ammo). You keep it after respawn; ^4/guns^1 -> Knife only to drop it.", GUN_NAME[g], GUN_SPEED[g]);
	show_guns(id);
	return PLUGIN_HANDLED;
}

give_gun(id, g)
{
	rg_give_item(id, GUN_CLASS[g], GT_REPLACE);
	rg_set_user_ammo(id, GUN_ID[g], 0);
	rg_set_user_bpammo(id, GUN_ID[g], 0);
}

give_guns(id)
{
	for (new k = 0; k < 2; k++)
		if (g_gun[id][k] >= 0)
			give_gun(id, g_gun[id][k]);
}
