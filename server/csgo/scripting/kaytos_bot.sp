// KAYTOS Bot (CS:GO) - a bot that plays Hide'n'Seek alone against a player.
//
// It knows the map from data/kt_bots/<map>.ktb (tools/botmap): every spot, jump, drop and ladder with the
// speed it needs. How to move there it works out itself: run-ups, air strafes, ladders, bunny hops.
//
// Learning, always on:
//   - every way it takes is counted (tried / made / time). What fails gets avoided, what works gets used,
//     and for each jump it finds out which of three run-ups works best.
//   - it watches every real player: where they walk, and every jump, surf or trick from one place to
//     another. New ones are added as ways of its own, with the path through the air to follow.
//   - alone on the server it practises (kt_bot_practice).
// Everything is kept in data/kt_bots/<map>.learn and <map>.moves and grows from session to session.

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <cstrike>
#undef REQUIRE_PLUGIN
#include <kaytos_mix>

native bool KGs_On();
native void KGs_Run(int client, int &buttons);

#include <kaytos_io>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = {
	name = "KAYTOS Bot (CS:GO)",
	author = "KAYTOS",
	description = "Learning Hide'n'Seek bot",
	version = "0.19.0",
	url = "https://kaytos.xyz"
};

#define MAXN 32000             // spots
#define MAXCELL 40000
#define MAXL 6000              // ways, learned ones included
#define MAXLAD 64
#define MAXPATH 1500
#define MAXMOVES 3000          // learned moves
#define MOVE_PTS 48            // points of the path through the air
#define VARIANTS 3
#define JUMP_V 301.993377
#define GRAV 800.0
#define DUCK_GAIN 9.0
#define FAR 99999.0

enum { WAY_DROP = 0, WAY_JUMP, WAY_UP, WAY_DOWN, WAY_MOVE, WAY_SWIM };
enum { ST_WALK = 0, ST_RUNUP, ST_GO, ST_AIR, ST_LADDER };

// ---- the map
bool g_Ready;
// Hiding places, in boxes of 64 x 64 x 96 units: seconds somebody hid there, and how often he was caught there.
// Players count more than bots. Hiders choose by it, seekers look there when they lost sight. Kept in <map>.hide
#define BOXES 65536
float g_HideFor[BOXES];
int g_HideCaught[BOXES];
int g_PlaceCount;
int g_CheckAt, g_Blocked;
int g_NX, g_NY, g_N, g_L, g_FileL, g_BaseL, g_Lad, g_FileSize;
float g_G, g_OX, g_OY;
float g_Z[MAXN];
int g_Info[MAXN], g_Plat[MAXN], g_Nb[MAXN * 8], g_CellAt[MAXCELL + 1], g_FirstWay[MAXN], g_Heat[MAXN];
int g_WA[MAXL], g_WB[MAXL], g_WT[MAXL], g_WX[MAXL], g_WNext[MAXL];
float g_WV[MAXL], g_LadBox[MAXLAD][8];     // low corner, high corner, the way it faces
// ---- learned
int g_Try[MAXL][VARIANTS], g_Ok[MAXL][VARIANTS];
float g_Time[MAXL];            // average seconds, 0 = not known
int g_MoveN, g_Seen;           // learned moves; moves seen by players in total
int g_MoveUsed[MAXMOVES], g_MovePts[MAXMOVES];
float g_MoveTime[MAXMOVES], g_MoveVel[MAXMOVES][3];
float g_MovePt[MAXMOVES][MOVE_PTS * 3];
bool g_Dirty;
char g_Map[PLATFORM_MAX_PATH];
float g_Dt = 0.0078125;

// ---- one search at a time, a slice every tick
int g_Bad[MAXN];               // stood still in front of this spot: go another way
float g_D[2][MAXN];            // 0 = from the bot, 1 = from the enemy
int g_From[MAXN], g_FromWay[MAXN];
bool g_Done[MAXN];
int g_Heap[MAXN * 4], g_HeapN;
float g_HeapK[MAXN * 4];
int g_JobBot, g_JobSet, g_JobGoal;
bool g_JobRun, g_JobWide, g_JobLead;
float g_Head[MAXN], g_JobAt[2];   // does the way there start in the direction he moves (1) or against it (-1)
float g_JobFar = FAR, g_AirAcc = 100.0;

// ---- the bots
bool g_Bot[MAXPLAYERS + 1];
int g_Skill[MAXPLAYERS + 1] = { 3, ... };
int g_Path[MAXPLAYERS + 1][MAXPATH], g_PathWay[MAXPLAYERS + 1][MAXPATH], g_PathN[MAXPLAYERS + 1], g_At[MAXPLAYERS + 1];
int g_State[MAXPLAYERS + 1], g_Way[MAXPLAYERS + 1], g_Var[MAXPLAYERS + 1], g_Goal[MAXPLAYERS + 1];
float g_StateAt[MAXPLAYERS + 1], g_WayAt[MAXPLAYERS + 1], g_NextPlan[MAXPLAYERS + 1], g_AirAt[MAXPLAYERS + 1];
float g_Run[MAXPLAYERS + 1][3];           // where the run-up starts
float g_Dir[MAXPLAYERS + 1][3];           // the way he jumps off
float g_WaitTill[MAXPLAYERS + 1];
float g_Yaw[MAXPLAYERS + 1], g_Pitch[MAXPLAYERS + 1];
int g_Side[MAXPLAYERS + 1];
float g_SideAt[MAXPLAYERS + 1], g_Turn[MAXPLAYERS + 1], g_Pace[MAXPLAYERS + 1] = { 1.0, ... }, g_Room[MAXPLAYERS + 1];
bool g_WasAir[MAXPLAYERS + 1], g_JumpHeld[MAXPLAYERS + 1], g_Left[MAXPLAYERS + 1];
float g_StuckAt[MAXPLAYERS + 1], g_StuckPos[MAXPLAYERS + 1][3];
int g_StuckN[MAXPLAYERS + 1], g_Freed, g_People, g_Stays;
float g_SlowAt[MAXPLAYERS + 1], g_SlowPos[MAXPLAYERS + 1][3], g_EscTill[MAXPLAYERS + 1], g_EscTo[MAXPLAYERS + 1][3];
int g_ClimbSide[MAXPLAYERS + 1];
float g_Climb[MAXPLAYERS + 1];            // how he holds the view on this ladder
int g_Enemy[MAXPLAYERS + 1], g_EnemyNode[MAXPLAYERS + 1];
float g_SeenAt[MAXPLAYERS + 1], g_StabAt[MAXPLAYERS + 1];
bool g_Practice[MAXPLAYERS + 1];
int g_PracticeWay = -1, g_OnlyWay = -1;
char g_Why[MAXPLAYERS + 1][32];
float g_Take[MAXPLAYERS + 1][3], g_TakeSp[MAXPLAYERS + 1];

// ---- watching players (slots after 65: the players of a recording)
int g_PGround[132] = { -1, ... }, g_PN[132], g_PSkip[132], g_PCount[132];
float g_PTake[132][3], g_PVel[132][3], g_PAt[132], g_PPts[132][MOVE_PTS * 3], g_PLast[132][3];
float g_PMoved[MAXPLAYERS + 1];
bool g_POff[132];
int g_PStep[132] = { 1, ... };
bool g_PAir[132], g_PBad[132];

ConVar g_cvFast, g_cvOn, g_cvPractice, g_cvMax, g_cvLearn, g_cvDebug, g_cvBudget, g_cvTurn, g_cvQuota, g_cvSelf;
int g_Want;                    // bots asked for by players
bool g_Mix;
int g_Caught;

// ---- the Watch page on kaytos.xyz: positions of the last 2 seconds, twice a second, only while somebody watches
#define FEED_MAX 80
Database g_Db;
int g_Watched, g_FeedN[MAXPLAYERS + 1], g_FeedHead[MAXPLAYERS + 1];
float g_FeedS[MAXPLAYERS + 1][FEED_MAX][7], g_FeedLast;
bool g_Self, g_Gs, g_Gs2;
ConVar g_cvGsMax, g_cvGsGain, g_cvGsUp;
float g_HangAt[MAXPLAYERS + 1], g_GoTill[MAXPLAYERS + 1], g_GsAt[MAXPLAYERS + 1];
bool g_GsDown[MAXPLAYERS + 1];
int g_HopTo[MAXPLAYERS + 1] = { -1, ... };
bool g_HopDuck[MAXPLAYERS + 1], g_FlyDuck;
float g_FlyEnd, g_FlyHit[3], g_LeapTo[3], g_Far0[MAXPLAYERS + 1];
int g_CutTo[MAXPLAYERS + 1] = { -1, ... }, g_ChaseTo[MAXPLAYERS + 1];
int g_BoxTry, g_RoutesRun, g_Cuts, g_Jukes, g_FreeHops, g_Drifts, g_StabN, g_StabHit;
int g_Fakes, g_FakesDone, g_FakeWhy[4], g_FakeSide[MAXPLAYERS + 1];
float g_FakeAt[MAXPLAYERS + 1], g_FakeTo[MAXPLAYERS + 1][3], g_FakeOn[MAXPLAYERS + 1];
float g_PathAt[MAXPLAYERS + 1], g_PathHead[MAXPLAYERS + 1], g_JukeAt[MAXPLAYERS + 1];
int g_Free[MAXN];                      // steps to the nearest wall or edge, up to 5
int g_Bumps;
float g_HopPos[MAXPLAYERS + 1][3], g_HopFrom[MAXPLAYERS + 1][3], g_HopV[MAXPLAYERS + 1][3], g_JobV[2];
bool g_Hit[MAXPLAYERS + 1];
float g_BrakeAt[MAXPLAYERS + 1];
#define MAXPRE 287.0            // the server takes a jump down to this speed
float g_WasV[MAXPLAYERS + 1][3], g_BumpAt[MAXPLAYERS + 1];
int g_GsLeft[MAXPLAYERS + 1], g_GsHops, g_Why2[6];
ConVar g_cvKeep;
int g_DeadFor[MAXPLAYERS + 1];
float g_LostAt[MAXPLAYERS + 1], g_LostPos[MAXPLAYERS + 1][3];

#include "kaytos_bot_routes.inc"
#include "kaytos_bot_brain.inc"
#include "kaytos_bot_team.inc"
#include "kaytos_bot_takes.inc"
#include "kaytos_bot_hunts.inc"
#include "kaytos_bot_teach.inc"
#include "kaytos_bot_five.inc"
#include "kaytos_bot_tune.inc"
#include "kaytos_bot_avoid.inc"
#include "kaytos_bot_plan.inc"

// ---------------------------------------------------------------------------
// start / files
// ---------------------------------------------------------------------------

public APLRes AskPluginLoad2(Handle self, bool late, char[] err, int len)
{
	KIo_Optional();
	MarkNativeAsOptional("KMix_GetMode");
	MarkNativeAsOptional("KMix_InHideTime");
	MarkNativeAsOptional("KGs_On");
	MarkNativeAsOptional("KGs_Run");
	MarkNativeAsOptional("KPlan_Load"); MarkNativeAsOptional("KPlan_State"); MarkNativeAsOptional("KPlan_Run"); MarkNativeAsOptional("KPlan_Gone"); MarkNativeAsOptional("KPlan_Info"); MarkNativeAsOptional("KPlan_Who"); MarkNativeAsOptional("KPlan_WhoSave"); MarkNativeAsOptional("KPlan_WhoLoad"); MarkNativeAsOptional("KPlan_WhoInfo"); MarkNativeAsOptional("KPlan_Diag"); MarkNativeAsOptional("KPlan_Set");
	return APLRes_Success;
}

public void OnPluginStart()
{
	g_cvOn = CreateConVar("kt_bot", "1", "1 = players may add the HNS bot (!bot)", _, true, 0.0, true, 1.0);
	g_cvPractice = CreateConVar("kt_bot_practice", "0", "How many bots practise alone while the server is empty (0 = none)", _, true, 0.0, true, 10.0);
	g_cvSelf = CreateConVar("kt_bot_selfplay", "0", "Empty server: 0 = only practise ways, 1 = two against two, 2 = practise, two against two and three after one in turns of 10 minutes, 3 = three after one, 4 = five against five; 2 plays that too", _, true, 0.0, true, 4.0);
	g_cvSelf.SetBounds(ConVarBound_Upper, true, 3.0);
	g_cvSelf.SetBounds(ConVarBound_Upper, true, 4.0);          // a reload keeps the old limits
	g_cvMax = CreateConVar("kt_bot_max", "3", "Most bots at the same time", _, true, 0.0, true, 8.0);
	g_cvLearn = CreateConVar("kt_bot_learn", "0", "1 = learn from players and from their own games, 0 = they stay as they are and nothing is written", _, true, 0.0, true, 1.0);
	g_cvDebug = CreateConVar("kt_bot_debug", "0", "1 = tell what the bot does in the server console", _, true, 0.0, true, 2.0);
	g_cvBudget = CreateConVar("kt_bot_budget", "500", "Spots the route search looks at per tick", _, true, 200.0, true, 20000.0);
	g_cvTurn = CreateConVar("kt_bot_turn", "330", "How fast the bot turns in air strafes, degrees per second", _, true, 60.0, true, 1000.0);
	g_cvPractice.SetBounds(ConVarBound_Upper, true, 10.0);      // an older version left 1 here
	g_cvKeep = CreateConVar("kt_bot_keep", "0", "Bots to bring back after a reload of the plugin", FCVAR_DONTRECORD);
	g_Want = g_cvKeep.IntValue;
	g_cvKeep.IntValue = 0;
	g_cvQuota = FindConVar("bot_quota");
	RegConsoleCmd("sm_bot", Cmd_Bot, "!bot, !bot off, !bot stats");
	RegServerCmd("kt_botinfo", Cmd_Info, "What the bot knows and does");
	RegServerCmd("kt_bottest", Cmd_Test, "Practise one way: kt_bottest <way|-1>");
	RegServerCmd("kt_botways", Cmd_Ways, "Ways with tries: kt_botways [from]");
	RegServerCmd("kt_bottakes", Cmd_Takes, "List the copied jumps: kt_bottakes [surf]");
	RegServerCmd("kt_botstudy", Cmd_Study, "Learn from a recording: kt_botstudy <file in data/kt_moves>");
	g_cvBrTest = CreateConVar("kt_bot_braintest", "0", "Tests: bots among themselves use another setting every life, times in logs/kt_brain.log");
	g_cvAvoid = CreateConVar("kt_bot_avoid", "1", "Look ahead all the time and go round what is in the way");
	g_cvSplit = CreateConVar("kt_bot_split", "-1", "Seekers go for hiders in groups of this many, 0 = all for one, -1 = what they found best");
	g_cvSplit.SetBounds(ConVarBound_Lower, false); g_cvSplit.IntValue = -1;
	g_cvFive = CreateConVar("kt_five", "0", "Set by the plugin: a game of five against five with bots runs");
	RegConsoleCmd("sm_5v5", Cmd_Five, "Fill both teams to five with bots: !5v5, !5v5 off");
	g_cvTune = CreateConVar("kt_bot_tune", "0", "Learn tactics while playing among themselves");
	g_cvFast = CreateConVar("kt_bot_fast", "1", "Nobody here: the bots practise at this many times the normal speed (1 = off)", _, true, 1.0, true, 10.0);
	g_cvBrain = CreateConVar("kt_bot_brain", "3", "Use what the simulation learned: 1 hiders, 2 seekers, 3 both, 0 off", _, true, 0.0, true, 3.0);
	g_cvBox = CreateConVar("kt_bot_box", "1", "1 = the hunter of a team waits at a distance until the ways out are closed", _, true, 0.0, true, 1.0);
	RegConsoleCmd("sm_teach", Cmd_Teach, "Show the bots a run: !teach, do it, !teach");
	RegServerCmd("kt_teachtest", Cmd_TeachTest, "Tests: teach them a stored run");
	RegConsoleCmd("sm_hunt", Cmd_Hunt, "Three bots hunt you: !hunt, !hunt off");
	RegConsoleCmd("sm_1v5", Cmd_Hunt, "You alone as T against five bots: !1v5, !1v5 off");
	RegServerCmd("kt_hunt_test", Cmd_HuntTest, "1 = five bots hunt a bot, only while the server is empty");
	g_cvHunt = CreateConVar("kt_hunt", "0", "Userid of the player three bots hunt (set by !hunt; kaytos_mix keeps him T)", FCVAR_DONTRECORD);
	g_cvHunt.IntValue = 0;
	CreateTimer(0.25, Timer_Hunts, _, TIMER_REPEAT);
	HookEvent("player_hurt", Event_Hurt);
	HookEvent("player_death", Event_Death);
	HookEvent("player_spawn", Event_Spawn);
	CreateTimer(1.0, Timer_Manage, _, TIMER_REPEAT);
	CreateTimer(0.25, Timer_Habit, _, TIMER_REPEAT);
	CreateTimer(300.0, Timer_Save, _, TIMER_REPEAT);
	if (SQL_CheckConfig("kaytos")) Database.Connect(OnDb, "kaytos");
	CreateTimer(0.5, Timer_Feed, _, TIMER_REPEAT);
	CreateTimer(2.5, Timer_Watched, _, TIMER_REPEAT);
	g_Dt = GetTickInterval();
	PlanStart();
	LoadMap();
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) OnClientPutInServer(i);
}

public void OnLibraryAdded(const char[] n) { if (StrEqual(n, "kaytos_mix")) g_Mix = true; if (StrEqual(n, "kaytos_gstrafe")) g_Gs = true; }
public void OnLibraryRemoved(const char[] n) { if (StrEqual(n, "kaytos_mix")) g_Mix = false; if (StrEqual(n, "kaytos_gstrafe")) g_Gs = false; }
public void OnAllPluginsLoaded() { g_Gs = LibraryExists("kaytos_gstrafe"); g_Mix = GetFeatureStatus(FeatureType_Native, "KMix_GetMode") == FeatureStatus_Available; }

public void OnMapStart()
{
	// a new map starts the game clock at zero again: every "not before ..." from the old map would hold for up to an hour
	// (bots that chase and never stab). A fresh start of the plugin forgets them all.
	static bool played;
	if (played) { ServerCommand("sm plugins reload kaytos_bot"); return; }
	played = true;
	g_Dt = GetTickInterval();
	LoadMap();
}

public void OnMapEnd()
{
	Hurry(false);
	Save();
	g_Ready = false;
	g_Want = 0;
}

public void OnPluginEnd()
{
	Hurry(false);
	g_cvKeep.IntValue = g_Want;
	Save();
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && g_Bot[i]) KickClient(i, "KAYTOS bot off");
}

// writing it all down stops the game for a moment (a var spike), so only while nobody plays. With people on it waits:
// for an empty server, the end of the map (every hour) or the end of the plugin, which save too.
public Action Timer_Save(Handle t)
{
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) return Plugin_Continue;
	Save();
	return Plugin_Continue;
}

void DataPath(char[] out, int len, const char[] ext)
{
	BuildPath(Path_SM, out, len, "data/kt_bots/%s.%s", g_Map, ext);
}

int BitsOf(float f) { return view_as<int>(f); }

void LoadMap()
{
	g_Ready = false;
	g_JobRun = false;
	g_MoveN = g_Seen = g_L = 0;
	GetCurrentMap(g_Map, sizeof(g_Map));
	int slash = FindCharInString(g_Map, '/', true);
	if (slash != -1) strcopy(g_Map, sizeof(g_Map), g_Map[slash + 1]);
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "ktb");
	File f = OpenFile(path, "rb");
	if (f == null) return;
	int h[7], o[2];
	f.Read(h, 7, 4);
	f.Read(o, 2, 4);
	g_G = float(h[1]); g_NX = h[2]; g_NY = h[3]; g_N = h[4]; g_L = h[5]; g_Lad = h[6];
	g_OX = view_as<float>(o[0]); g_OY = view_as<float>(o[1]);
	if (h[0] != 0x3142544B || g_N > MAXN || g_NX * g_NY > MAXCELL || g_L > MAXL - 200 || g_Lad > MAXLAD) { delete f; LogError("Bot map %s is not usable.", path); return; }
	int r[11], cell = 0;
	for (int n = 0; n < g_N; n++) {
		f.Read(r, 11, 4);
		g_Z[n] = view_as<float>(r[0]);
		g_Info[n] = r[1];
		g_Plat[n] = r[2];
		for (int k = 0; k < 8; k++) g_Nb[n * 8 + k] = r[3 + k];
		g_FirstWay[n] = -1;
		g_Heat[n] = g_Bad[n] = 0;
		int c = (r[1] & 1023) + ((r[1] >> 10) & 1023) * g_NX;
		while (cell <= c) g_CellAt[cell++] = n;
	}
	while (cell <= g_NX * g_NY) g_CellAt[cell++] = g_N;
	int w[5];
	for (int l = 0; l < g_L; l++) {
		f.Read(w, 5, 4);
		SetWay(l, w[0], w[1], w[2], w[3], view_as<float>(w[4]));
	}
	for (int l = 0; l < g_Lad; l++) for (int k = 0; k < 8; k++) { f.Read(w, 1, 4); g_LadBox[l][k] = view_as<float>(w[0]); }
	delete f;
	g_FileL = g_L;
	g_FileSize = g_N * 100000 + g_L;
	FindWater();
	g_BaseL = g_L;
	LoadLearned();
	LoadHide();
	LoadRoutes();
	LoadHabits();
	LoadTakes();
	LoadLessons();
	LoadBrain();
	LoadTune();
	LoadPlans();
	PlanMap();
	WriteNav();
	g_CheckAt = g_Blocked = 0;
	g_Ready = true;
	PrintToServer("[kt_bot] %s: %d spots, %d ways, %d learned from players.", g_Map, g_N, g_BaseL, g_MoveN);
}

// Deep water: he swims up and climbs out over the edge, higher than any jump.
void FindWater()
{
	float a[3], b[3];
	int wet, ways;
	for (int n = 0; n < g_N; n++) {
		NodePos(n, a);
		a[2] += 36.0;
		if (TR_GetPointContents(a) & CONTENTS_WATER) { g_Info[n] |= 1 << 22; wet++; }
	}
	static float dx[4] = { 1.0, 0.0, -1.0, 0.0 }, dy[4] = { 0.0, 1.0, 0.0, -1.0 };
	for (int n = 0; n < g_N && wet; n++) {
		if (!(g_Info[n] & (1 << 22))) continue;
		if ((g_Info[n] & 1023) % 3 && ((g_Info[n] >> 10) & 1023) % 3) continue;
		NodePos(n, a);
		for (int k = 0; k < 4 && g_L < MAXL - 150; k++) for (int far = 2; far <= 3; far++) {
			b = a;
			b[0] += dx[k] * g_G * far; b[1] += dy[k] * g_G * far; b[2] += 80.0;
			int m = NodeAt(b, 50.0, 50.0);
			if (m < 0 || (g_Info[m] & (1 << 22)) || g_Z[m] < g_Z[n] + 20.0) continue;
			// out of the water means: the surface is not far below the edge
			b = a;
			b[2] = g_Z[m] - 30.0;
			if (!(TR_GetPointContents(b) & CONTENTS_WATER)) continue;
			SetWay(g_L++, n, m, WAY_SWIM, 0, 0.0);
			ways++;
			break;
		}
	}
	PrintToServer("[kt_bot] water: %d spots, %d ways out", wet, ways);
	if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "water: %d spots, %d ways out", wet, ways);
}

void SetWay(int l, int a, int b, int type, int x, float v)
{
	g_WA[l] = a; g_WB[l] = b; g_WT[l] = type; g_WX[l] = x; g_WV[l] = v;
	g_WNext[l] = g_FirstWay[a];
	g_FirstWay[a] = l;
	g_Time[l] = 0.0;
	for (int k = 0; k < VARIANTS; k++) g_Try[l][k] = g_Ok[l][k] = 0;
}

void LoadLearned()
{
	char path[PLATFORM_MAX_PATH];
	int h[4];
	DataPath(path, sizeof(path), "learn");
	File f = OpenFile(path, "rb");
	if (f != null) {
		f.Read(h, 4, 4);
		if (h[0] == 0x314C544B && h[1] == g_FileSize) {
			int r[VARIANTS * 2 + 1];
			for (int l = 0; l < g_FileL; l++) {
				if (f.Read(r, sizeof(r), 4) != sizeof(r)) break;
				for (int k = 0; k < VARIANTS; k++) { g_Try[l][k] = r[k]; g_Ok[l][k] = r[VARIANTS + k]; }
				g_Time[l] = view_as<float>(r[VARIANTS * 2]);
			}
			f.Read(g_Heat, g_N, 4);
			if (f.Read(g_Bad, g_N, 4) != g_N) for (int n = 0; n < g_N; n++) g_Bad[n] = 0;
		}
		delete f;
	}
	DataPath(path, sizeof(path), "moves");
	f = OpenFile(path, "rb");
	if (f == null) return;
	f.Read(h, 4, 4);
	if (h[0] == 0x314D544B) {
		g_Seen = h[2];
		int r[15 + VARIANTS * 2], pts[MOVE_PTS * 3];
		for (int m = 0; m < h[1] && g_MoveN < MAXMOVES && g_L < MAXL; m++) {
			if (f.Read(r, sizeof(r), 4) != sizeof(r)) break;
			int n = r[13];
			if (n < 1 || n > MOVE_PTS || f.Read(pts, n * 3, 4) != n * 3) break;
			// places, not numbers, so a new bot map keeps what was learned
			float a[3], b[3];
			for (int k = 0; k < 3; k++) { a[k] = view_as<float>(r[k]); b[k] = view_as<float>(r[3 + k]); }
			int na = NodeAt(a), nb = NodeAt(b);
			if (na < 0 || nb < 0 || g_Z[nb] - g_Z[na] > 66.0) continue;       // nobody jumps higher than that
			int q = g_MoveN++;
			for (int k = 0; k < 3; k++) g_MoveVel[q][k] = view_as<float>(r[6 + k]);
			g_MoveTime[q] = view_as<float>(r[9]);
			g_MoveUsed[q] = r[10];
			g_MovePts[q] = n;
			for (int k = 0; k < n * 3; k++) g_MovePt[q][k] = view_as<float>(pts[k]);
			int l = g_L++;
			SetWay(l, na, nb, WAY_MOVE, q, view_as<float>(r[11]));
			g_Time[l] = view_as<float>(r[12]);
			for (int k = 0; k < VARIANTS; k++) { g_Try[l][k] = r[15 + k]; g_Ok[l][k] = r[15 + VARIANTS + k]; while (g_Try[l][k] > 12) { g_Try[l][k] /= 2; g_Ok[l][k] /= 2; } }
		}
	}
	delete f;
}

void Save()
{
	PlanSave();
	SaveTune();
	if (!g_Ready || !g_Dirty || !g_cvLearn.BoolValue) return;           // they have learned enough: the files stay as they are
	g_Dirty = false;
	SaveHide();
	SaveRoutes();
	SaveHabits();
	SaveTakes();
	SaveLessons();
	char path[PLATFORM_MAX_PATH], tmp[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/kt_bots");
	if (!DirExists(path)) CreateDirectory(path, 511);
	DataPath(path, sizeof(path), "learn");
	Format(tmp, sizeof(tmp), "%s.tmp", path);
	File f = OpenFile(tmp, "wb");
	if (f == null) return;
	int h[4];
	h[0] = 0x314C544B; h[1] = g_FileSize;
	f.Write(h, 4, 4);
	int r[VARIANTS * 2 + 1];
	for (int l = 0; l < g_FileL; l++) {
		for (int k = 0; k < VARIANTS; k++) { r[k] = g_Try[l][k]; r[VARIANTS + k] = g_Ok[l][k]; }
		r[VARIANTS * 2] = BitsOf(g_Time[l]);
		f.Write(r, sizeof(r), 4);
	}
	f.Write(g_Heat, g_N, 4);
	f.Write(g_Bad, g_N, 4);
	delete f;
	DeleteFile(path);
	RenameFile(path, tmp);
	if (!g_MoveN) return;
	DataPath(path, sizeof(path), "moves");
	Format(tmp, sizeof(tmp), "%s.tmp", path);
	f = OpenFile(tmp, "wb");
	if (f == null) return;
	h[0] = 0x314D544B; h[1] = g_MoveN; h[2] = g_Seen;
	f.Write(h, 4, 4);
	int m[15 + VARIANTS * 2], pts[MOVE_PTS * 3];
	for (int l = g_BaseL; l < g_L; l++) {
		float a[3], b[3];
		int q = g_WX[l], n = g_MovePts[q];
		NodePos(g_WA[l], a); NodePos(g_WB[l], b);
		for (int k = 0; k < 3; k++) { m[k] = BitsOf(a[k]); m[3 + k] = BitsOf(b[k]); m[6 + k] = BitsOf(g_MoveVel[q][k]); }
		m[9] = BitsOf(g_MoveTime[q]); m[10] = g_MoveUsed[q]; m[11] = BitsOf(g_WV[l]); m[12] = BitsOf(g_Time[l]); m[13] = n; m[14] = 0;
		for (int k = 0; k < VARIANTS; k++) { m[15 + k] = g_Try[l][k]; m[15 + VARIANTS + k] = g_Ok[l][k]; }
		f.Write(m, sizeof(m), 4);
		for (int k = 0; k < n * 3; k++) pts[k] = BitsOf(g_MovePt[q][k]);
		f.Write(pts, n * 3, 4);
	}
	delete f;
	DeleteFile(path);
	RenameFile(path, tmp);
}

// The game only lets bots in when the map has a navigation file, and would build one for minutes.
// The bot does not use it: an almost empty one will do (the same trick as bhoptimer's replay bots).
void WriteNav()
{
	char path[PLATFORM_MAX_PATH], map[PLATFORM_MAX_PATH];
	GetCurrentMap(map, sizeof(map));
	FormatEx(path, sizeof(path), "maps/%s.nav", map);
	if (FileExists(path)) return;
	int zero[1], nav[51] = {
		-17958194, 16, 1, 128600, 16777217, 1, 1, 0, -1007845376, 1112014848, 1107304447, -1035468800,
		1139638272, 1107304447, 1107304447, 1107304447, 0, 0, 0, 0, 4, -415236096, 2046820547, 2096962,
		65858, 0, 49786, 536822394, 33636864, 0, 12745216, -12327104, 21102623, 3, -1008254976, 1139228672,
		1107304447, 1, 0, 0, 0, 4386816, 4386816, 4161536, 4161536, 4161536, 20938752, 16777216, 33554432, 0, 0
	};
	File f = OpenFile(path, "wb");
	if (f == null) return;
	f.Write(nav, 51, 4);
	f.Write(zero, 1, 1);
	delete f;
	PrintToServer("[kt_bot] Wrote %s, bots can join from the next map start.", path);
}

// ---------------------------------------------------------------------------
// places
// ---------------------------------------------------------------------------

void NodePos(int n, float p[3])
{
	p[0] = g_OX + (g_Info[n] & 1023) * g_G;
	p[1] = g_OY + ((g_Info[n] >> 10) & 1023) * g_G;
	p[2] = g_Z[n];
}

int NodeAt(const float p[3], float up = 20.0, float down = 40.0)
{
	int ci = RoundToNearest((p[0] - g_OX) / g_G), cj = RoundToNearest((p[1] - g_OY) / g_G), best = -1;
	float bd = FAR;
	for (int j = cj - 2; j <= cj + 2; j++) for (int i = ci - 2; i <= ci + 2; i++) {
		if (i < 0 || j < 0 || i >= g_NX || j >= g_NY) continue;
		int c = j * g_NX + i;
		float dx = g_OX + i * g_G - p[0], dy = g_OY + j * g_G - p[1], d = SquareRoot(dx * dx + dy * dy);
		for (int n = g_CellAt[c]; n < g_CellAt[c + 1]; n++) {
			float dz = g_Z[n] - p[2];
			if (dz > up || dz < -down) continue;
			float s = d + FloatAbs(dz) * 1.5;
			if (s < bd) { bd = s; best = n; }
		}
	}
	return best;
}

int NodeIn(int c, float z)
{
	int best = -1;
	float bd = 18.5;
	for (int n = g_CellAt[c]; n < g_CellAt[c + 1]; n++) if (FloatAbs(g_Z[n] - z) < bd) { bd = FloatAbs(g_Z[n] - z); best = n; }
	return best;
}

// can he run straight from a to b on the floor
bool WalkLine(const float a[3], const float b[3], bool &duck = false)
{
	float dx = b[0] - a[0], dy = b[1] - a[1], len = SquareRoot(dx * dx + dy * dy), z = a[2];
	int steps = RoundToCeil(len / 6.0), last = -1, prev = -1;
	duck = false;
	for (int s = 0; s <= steps; s++) {
		float f = steps ? float(s) / steps : 1.0;
		int i = RoundToNearest((a[0] + dx * f - g_OX) / g_G), j = RoundToNearest((a[1] + dy * f - g_OY) / g_G);
		if (i < 0 || j < 0 || i >= g_NX || j >= g_NY) return false;
		int c = j * g_NX + i;
		if (c == last) continue;
		int n = NodeIn(c, z);
		if (n < 0) { if (s < 2) continue; return false; }
		if (prev >= 0) {
			bool linked;
			for (int k = 0; k < 8; k++) if (g_Nb[prev * 8 + k] == n) { linked = true; break; }
			if (!linked) return false;
		}
		prev = n;
		last = c;
		z = g_Z[n];
		if (g_Info[n] & (1 << 21)) duck = true;
	}
	return FloatAbs(z - b[2]) < 19.0;
}

// where to aim on a landing spot: not its very edge, a bit towards the middle of the platform
void Aim(int n, float p[3])
{
	static int dx[8] = { 1, 1, 0, -1, -1, -1, 0, 1 }, dy[8] = { 0, 1, 1, 1, 0, -1, -1, -1 };
	NodePos(n, p);
	float x, y;
	for (int k = 0; k < 8; k++) if (g_Nb[n * 8 + k] >= 0) { x += dx[k]; y += dy[k]; }
	float len = SquareRoot(x * x + y * y);
	if (len > 0.9) { p[0] += x / len * 11.0; p[1] += y / len * 11.0; }
}

int BoxOf(const float p[3])
{
	int i = RoundToFloor((p[0] - g_OX) / 64.0) & 63, j = RoundToFloor((p[1] - g_OY) / 64.0) & 63, k = RoundToFloor((p[2] + 768.0) / 96.0) & 15;
	return i | j << 6 | k << 12;
}

// above 0: a good place to hide, below: people get caught there
float HideScore(int box)
{
	float f = g_HideFor[box];
	if (f <= 0.0 && !g_HideCaught[box]) return 0.0;
	float s = f / 25.0 - g_HideCaught[box] * 0.8;
	return s > 2.0 ? 2.0 : s < -2.5 ? -2.5 : s;
}

void LoadHide()
{
	for (int b = 0; b < BOXES; b++) { g_HideFor[b] = 0.0; g_HideCaught[b] = 0; }
	g_PlaceCount = 0;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "hide");
	File f = OpenFile(path, "rb");
	if (f == null) return;
	int r[3];
	while (f.Read(r, 3, 4) == 3) if (r[0] >= 0 && r[0] < BOXES) { g_HideFor[r[0]] = view_as<float>(r[1]); g_HideCaught[r[0]] = r[2]; g_PlaceCount++; }
	delete f;
}

void SaveHide()
{
	char path[PLATFORM_MAX_PATH], tmp[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "hide");
	Format(tmp, sizeof(tmp), "%s.tmp", path);
	File f = OpenFile(tmp, "wb");
	if (f == null) return;
	int r[3];
	g_PlaceCount = 0;
	for (int b = 0; b < BOXES; b++) if (g_HideFor[b] > 0.0 || g_HideCaught[b]) { r[0] = b; r[1] = BitsOf(g_HideFor[b]); r[2] = g_HideCaught[b]; f.Write(r, 3, 4); g_PlaceCount++; }
	delete f;
	DeleteFile(path);
	RenameFile(path, tmp);
}

float Flat(const float a[3], const float b[3])
{
	float x = b[0] - a[0], y = b[1] - a[1];
	return SquareRoot(x * x + y * y);
}

float Norm(float a)
{
	while (a > 180.0) a -= 360.0;
	while (a < -180.0) a += 360.0;
	return a;
}

// seconds in the air until the feet are at height z, falling
float AirLeft(float z, float vz, float target)
{
	float disc = vz * vz + 2.0 * GRAV * (z - target);
	if (disc < 0.0) return 0.0;
	return (vz + SquareRoot(disc)) / GRAV;
}

// ---------------------------------------------------------------------------
// route search
// ---------------------------------------------------------------------------

int WayTries(int l) { int s; for (int k = 0; k < VARIANTS; k++) s += g_Try[l][k]; return s; }
int WayOks(int l) { int s; for (int k = 0; k < VARIANTS; k++) s += g_Ok[l][k]; return s; }

float WayRate(int l)
{
	// a guess before he has tried: what he works out himself 0.7, what a player has shown 0.6
	float best = 0.0;
	int any = WayTries(l);
	if (g_WT[l] == WAY_MOVE && g_TakeOf[g_WX[l]] >= 0 && !g_Try[l][0] && any < 30) return 0.6;        // a new copy: worth a try
	if (!any) return g_WT[l] == WAY_DOWN ? 0.4 : g_WT[l] == WAY_MOVE ? g_WV[l] > 262.0 && g_TakeOf[g_WX[l]] < 0 ? 0.2 : 0.6 : g_WT[l] == WAY_JUMP && g_WV[l] > 277.0 ? 0.5 : 0.8;
	for (int k = 0; k < VARIANTS; k++) if (g_Try[l][k]) {
		float r = (g_Ok[l][k] + 1.0) / (g_Try[l][k] + 1.6);
		if (r > best) best = r;
	}
	return best;
}

float WayCost(int l)
{
	float c, dz = g_Z[g_WB[l]] - g_Z[g_WA[l]];
	switch (g_WT[l]) {
		case WAY_DROP, WAY_JUMP: {
			c = AirLeft(g_Z[g_WA[l]], g_WT[l] == WAY_JUMP ? JUMP_V : 0.0, g_Z[g_WB[l]]);
			if (g_WT[l] == WAY_JUMP) c += g_WV[l] > 200.0 ? 0.5 : 0.15;
		}
		case WAY_UP: c = 0.4 + dz / 330.0;
		case WAY_DOWN: c = 0.8 - dz / 260.0;
		case WAY_MOVE: c = g_MoveTime[g_WX[l]] + 0.4;
		case WAY_SWIM: c = 1.8;
	}
	if (g_Time[l] > 0.0) c = g_Time[l];
	if (g_WT[l] == WAY_MOVE && g_TakeOf[g_WX[l]] >= 0 && g_TkSurf[g_TakeOf[g_WX[l]]] && g_Ok[l][0] >= 2) c = c * 0.75 - 0.3 > 0.3 ? c * 0.75 - 0.3 : 0.3;      // surfing keeps the speed
	if (g_WT[l] != WAY_UP && g_WT[l] != WAY_DOWN && g_WT[l] != WAY_MOVE && g_WT[l] != WAY_SWIM) {
		if (dz < -190.0) c += 2.0 + (-190.0 - dz) * 0.02;       // hurts
		if (dz < -430.0) c += 100.0;
	}
	float r = WayRate(l);
	c += (1.0 - r) * 2.5;
	if (r < 0.25) c += 12.0;
	return c;
}

void Push(int n, float k)
{
	if (g_HeapN >= sizeof(g_Heap) - 1) return;
	int i = ++g_HeapN;
	while (i > 1 && g_HeapK[i >> 1] > k) { g_Heap[i] = g_Heap[i >> 1]; g_HeapK[i] = g_HeapK[i >> 1]; i >>= 1; }
	g_Heap[i] = n; g_HeapK[i] = k;
}

int Pop()
{
	int top = g_Heap[1], n = g_Heap[g_HeapN];
	float k = g_HeapK[g_HeapN--];
	int i = 1;
	while (i * 2 <= g_HeapN) {
		int c = i * 2;
		if (c < g_HeapN && g_HeapK[c + 1] < g_HeapK[c]) c++;
		if (g_HeapK[c] >= k) break;
		g_Heap[i] = g_Heap[c]; g_HeapK[i] = g_HeapK[c];
		i = c;
	}
	g_Heap[i] = n; g_HeapK[i] = k;
	return top;
}

void StartSearch(int set, int src, int goal)
{
	g_JobSet = set; g_JobGoal = goal; g_JobFar = FAR;
	g_JobWide = g_JobLead = false;
	if (set) { g_OrderN = 0; g_From1[src] = -1; }
	for (int n = 0; n < g_N; n++) { g_D[set][n] = FAR; g_Done[n] = false; }
	g_HeapN = 0;
	g_D[set][src] = 0.0;
	if (!set) { float at[3]; NodePos(src, at); g_JobAt[0] = at[0]; g_JobAt[1] = at[1]; g_From[src] = -1; g_Head[src] = 1.0; }
	Push(src, 0.0);
	g_JobRun = true;
}

// The map file knows brushes, not crates and other models: after a map start the bot feels its way along
// every step once, with a player's box, and forgets the ones that are blocked. Takes a few seconds.

// How much room there is around every spot: he runs through the middle, not along the boxes
void FindRoom()
{
	for (int n = 0; n < g_N; n++) {
		g_Free[n] = 5;
		for (int k = 0; k < 8; k++) if (g_Nb[n * 8 + k] < 0) { g_Free[n] = 0; break; }
	}
	for (int d = 1; d < 5; d++) for (int n = 0; n < g_N; n++) {
		if (g_Free[n] < 5) continue;
		for (int k = 0; k < 8; k++) if (g_Free[g_Nb[n * 8 + k]] == d - 1) { g_Free[n] = d; break; }
	}
}

// He ran into something: the spots there cost more from now on, for all of them. Old bumps are forgotten slowly.
void Bump(int c, const float p[3], const float v[3])
{
	float now = GetGameTime(), was = SquareRoot(g_WasV[c][0] * g_WasV[c][0] + g_WasV[c][1] * g_WasV[c][1]);
	float lost = was - SquareRoot(v[0] * v[0] + v[1] * v[1]);
	if (was > 150.0 && lost > 55.0 && was - lost < 225.0 && now > g_BumpAt[c]) {
		g_BumpAt[c] = now + 0.4;
		g_Bumps++;
		g_Hit[c] = true;
		float q[3];
		q = p;
		for (int i = -2; i <= 2; i++) for (int j = -2; j <= 2; j++) {
			q[0] = p[0] + i * g_G; q[1] = p[1] + j * g_G;
			int n = NodeAt(q, 40.0, 90.0);
			if (n >= 0 && g_Bad[n] < 8) g_Bad[n]++;
		}
		g_Dirty = true;
		if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "BUMP at %.0f %.0f %.0f %.0f>%.0f way %d hop %d ground %d t %.2f from %.0f %.0f %.0f v %.0f %.0f to %.0f %.0f %.0f duck %d", p[0], p[1], p[2], was, was - lost, g_Way[c], g_HopTo[c], GetEntityFlags(c) & FL_ONGROUND, now - g_AirAt[c], g_HopFrom[c][0], g_HopFrom[c][1], g_HopFrom[c][2], g_HopV[c][0], g_HopV[c][1], g_HopPos[c][0], g_HopPos[c][1], g_HopPos[c][2], g_HopDuck[c]);
	}
	g_WasV[c] = v;
	if (GetURandomFloat() < 0.0004) for (int n = GetRandomInt(0, 7); n < g_N; n += 8) if (g_Bad[n] > 0) g_Bad[n]--;
}

void CheckMap()
{
	static int dx[4] = { 1, 1, 0, -1 }, dy[4] = { 0, 1, 1, 1 };
	for (int todo = 0; todo < 40 && g_CheckAt < g_N; todo++, g_CheckAt++) {
		int n = g_CheckAt;
		float a[3], b[3];
		for (int k = 0; k < 4; k++) {
			int m = g_Nb[n * 8 + k];
			if (m < 0) continue;
			NodePos(n, a); NodePos(m, b);
			a[2] = b[2] = (a[2] > b[2] ? a[2] : b[2]) + 5.0;
			b[0] += dx[k] * 0.1; b[1] += dy[k] * 0.1;
			TR_TraceHullFilter(a, b, view_as<float>({ -15.9, -15.9, 0.0 }), view_as<float>({ 15.9, 15.9, 49.0 }), MASK_PLAYERSOLID, Filter_World, 0);
			if (!TR_DidHit()) continue;
			g_Nb[n * 8 + k] = -1;
			g_Nb[m * 8 + k + 4] = -1;
			g_Blocked++;
		}
	}
	if (g_CheckAt >= g_N) FindRoom();
	if (g_CheckAt >= g_N) PrintToServer("[kt_bot] map checked: %d steps are blocked", g_Blocked);
}

// how long the server takes for a tick, and how much of it is the route search
float g_FrameAt, g_FrameSum, g_FrameMax, g_WorkSum, g_WorkMax;
int g_FrameN, g_FrameLate;

// Two players inside each other can not move any more (a spawn, a change of teams, a step up or a duck at the wrong moment).
// A bot that is inside somebody is not solid until they are apart again, so nobody gets stuck in it.
bool g_Ghost[MAXPLAYERS + 1];
int g_Stuck;
void NoStick()
{
	float a[3], b[3];
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsMine(i) || g_Practice[i] || !IsPlayerAlive(i)) { g_Ghost[i] = false; continue; }
		GetClientAbsOrigin(i, a);
		float grow = g_Ghost[i] ? 1.5 : -0.2, ha = GetClientTall(i);
		bool inside = false;
		for (int j = 1; j <= MaxClients && !inside; j++) {
			if (j == i || !IsClientInGame(j) || !IsPlayerAlive(j) || GetClientTeam(j) == GetClientTeam(i) || GetClientTeam(j) < 2) continue;
			GetClientAbsOrigin(j, b);
			if (FloatAbs(a[0] - b[0]) < 32.0 + grow && FloatAbs(a[1] - b[1]) < 32.0 + grow && a[2] < b[2] + GetClientTall(j) + grow && b[2] < a[2] + ha + grow) inside = true;
		}
		if (inside == g_Ghost[i]) continue;
		g_Ghost[i] = inside;
		SetEntProp(i, Prop_Send, "m_CollisionGroup", inside ? 2 : 5);
		if (inside) { g_Stuck++; if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "inside somebody: %N at %.0f %.0f %.0f, life %.1f s", i, a[0], a[1], a[2], GetGameTime() - g_HnFrom[i]); }
	}
}
float GetClientTall(int c) { float m[3]; GetClientMaxs(c, m); return m[2]; }

// No bot here and nothing to learn: the plugin does not do anything at all
int g_BotN;
void CountBots() { g_BotN = 0; for (int i = 1; i <= MaxClients; i++) if (g_Bot[i] && IsClientInGame(i)) g_BotN++; }
bool Awake() { return g_BotN > 0 || g_StFile != null || g_cvLearn.BoolValue || g_Ready && g_CheckAt < g_N && !g_People; }

public void OnGameFrame()
{
	float t0 = GetEngineTime(), gap = t0 - g_FrameAt;
	g_FrameAt = t0;
	if (!Awake()) return;
	if (gap < 1.0) { g_FrameSum += gap; g_FrameN++; if (gap > g_FrameMax) g_FrameMax = gap; if (gap > g_Dt * 1.6) g_FrameLate++; }
	Frame();
	PlanFrame();
	NoStick();
	float work = GetEngineTime() - t0;
	g_WorkSum += work;
	if (work > g_WorkMax) g_WorkMax = work;
}

// a blocker's way does not go where the hunter comes from: it would end behind him
float g_CrowdAt[3], g_CrowdTo[3];
float Crowd(int n)
{
	float p[3];
	NodePos(n, p);
	float dx = g_CrowdTo[0] - g_CrowdAt[0], dy = g_CrowdTo[1] - g_CrowdAt[1], l = dx * dx + dy * dy, t = l > 1.0 ? ((p[0] - g_CrowdAt[0]) * dx + (p[1] - g_CrowdAt[1]) * dy) / l : 0.0;
	if (t > 1.05) return 1.0;                                   // beyond the hider: that is where he belongs
	t = t < -0.3 ? -0.3 : t;
	float x = p[0] - g_CrowdAt[0] - dx * t, y = p[1] - g_CrowdAt[1] - dy * t, d = SquareRoot(x * x + y * y);
	return d > 420.0 ? 1.0 : 1.0 + (420.0 - d) / 420.0 * 1.1;
}

float HeadOf(int n)
{
	float sp = SquareRoot(g_JobV[0] * g_JobV[0] + g_JobV[1] * g_JobV[1]), p[3];
	if (sp < 0.45) return 1.0;                          // hardly moving: any direction will do
	NodePos(n, p);
	float x = p[0] - g_JobAt[0], y = p[1] - g_JobAt[1], l = SquareRoot(x * x + y * y);
	return l < 1.0 ? 1.0 : (x * g_JobV[0] + y * g_JobV[1]) / (l * sp);
}

// Is the path he is on still good? Nobody can cut him off in the next seconds, and it does not end yet.
bool PathGood(int bot)
{
	int n = g_PathN[bot];
	if (n <= 0 || g_Goal[bot] < 0 || g_D[1][g_Goal[bot]] < 2.2) return false;
	float a[3], b[3], t;
	GetClientAbsOrigin(bot, a);
	for (int k = g_At[bot] + 1; k < n; k++) {
		NodePos(g_Path[bot][k], b);
		t += Flat(a, b) / 265.0;
		if (g_PathWay[bot][k] >= 0) t += 0.35;
		a = b;
		if (t > 3.2) return true;
		if (t > 0.35 && g_D[1][g_Path[bot][k]] < t + 0.3) return false;
	}
	return t > 1.3;                                      // nearly there: time for the next place, before he stops
}

void Frame()
{
	FeedSample();
	if (g_Ready) { StudyFrame(); LookTakes(); }
	if (g_Ready && g_CheckAt < g_N) CheckMap();
	if (!g_Ready || !g_JobRun) return;
	int budget = g_Match || g_FiveOn ? g_cvBudget.IntValue * 2 : g_cvBudget.IntValue, set = g_JobSet;
	static float step[8] = { 0.064, 0.0905, 0.064, 0.0905, 0.064, 0.0905, 0.064, 0.0905 };
	bool found = false;
	while (g_HeapN > 0 && budget-- > 0) {
		int n = Pop();
		if (g_Done[n]) continue;
		g_Done[n] = true;
		float d = g_D[set][n];
		if (n == g_JobGoal && !g_JobWide || d > g_JobFar && (!g_JobWide || g_Done[g_JobGoal])) { found = true; break; }
		if (set) g_Order[g_OrderN++] = n;
		for (int k = 0; k < 8; k++) {
			int m = g_Nb[n * 8 + k];
			if (m < 0 || g_Done[m]) continue;
			float c = step[k];
			if (g_Info[m] & (1 << 21)) c *= 2.5;         // crouching is slow
			else if (g_Free[m] < 4) c *= g_Free[m] == 0 ? 2.0 : g_Free[m] == 1 ? 1.55 : g_Free[m] == 2 ? 1.25 : 1.1;    // not along walls and edges
			if (g_Info[m] & (1 << 22)) c *= 2.0;         // wading is slow
			{ int fl = g_Flow[n * 8 + k]; if (fl) c *= fl > 7 ? 0.62 : fl > 2 ? 0.72 : 0.85; else if (g_Heat[m] > 40) c *= 0.85; }               // where players run
			if ((!set || g_JobLead) && d < 1.1) {                       // turning round costs all his speed
				static float ux[8] = { 1.0, 0.707, 0.0, -0.707, -1.0, -0.707, 0.0, 0.707 }, uy[8] = { 0.0, 0.707, 1.0, 0.707, 0.0, -0.707, -1.0, -0.707 };
				float dot = ux[k] * g_JobV[0] + uy[k] * g_JobV[1];
				if (dot < 0.6) c *= 1.0 + (0.6 - dot) * 1.7 * (FloatAbs(g_JobV[0]) + FloatAbs(g_JobV[1]) > 0.5 ? 1.0 : 0.0);
			}
			if (g_Bad[m]) c += (g_Bad[m] > 20 ? 20 : g_Bad[m]) * 0.08;
			if (!set && g_JobWide) c *= Crowd(m);
			c += d;
			if (c < g_D[set][m]) { g_D[set][m] = c; if (set) g_From1[m] = n; else { g_From[m] = n; g_FromWay[m] = -1; g_Head[m] = d < 0.45 ? HeadOf(m) : g_Head[n]; } Push(m, c); }
		}
		for (int l = g_FirstWay[n]; l != -1; l = g_WNext[l]) {
			int m = g_WB[l];
			if (g_Done[m]) continue;
			float c = d + WayCost(l);
			if (!set && (g_WT[l] == WAY_MOVE || g_WT[l] == WAY_JUMP) && g_WV[l] > 190.0) c += TurnFor(l, n);
			if (!set && g_People && g_WT[l] == WAY_MOVE && !Proven(l)) c += 5.0;       // with people only what he has practised
			if (set && (g_WT[l] == WAY_MOVE || g_WV[l] > 250.0)) c += 1.0;          // few seekers dare that jump
			if (c < g_D[set][m]) { g_D[set][m] = c; if (set) g_From1[m] = n; else { g_From[m] = n; g_FromWay[m] = l; g_Head[m] = d < 0.45 ? HeadOf(m) : g_Head[n]; } Push(m, c); }
		}
	}
	if (!found && g_HeapN > 0) return;
	g_JobRun = false;
	int bot = g_JobBot;
	if (!IsMine(bot) || !IsPlayerAlive(bot)) return;
	if (GetClientTeam(bot) == CS_TEAM_CT && ChaseDone(bot, set)) return;
	if (set == 1) {
		float now = GetGameTime();
		// he never stands still: on this path as long as it is good, then straight on to the next place
		if (PathGood(bot)) { g_NextPlan[bot] = now + 0.25; return; }
		int self = g_HopTo[bot] >= 0 ? NodeAt(g_HopPos[bot], 20.0, 40.0) : -1;       // in the air: from where he lands
		if (self < 0) self = SelfNode(bot);
		StartSearch(0, self, -1);
		return;
	}
	int goal = g_JobGoal;
	if (goal < 0) { goal = PickHide(bot); if (TakeRoute(bot)) return; }
	if (goal >= 0 && g_D[0][goal] < FAR) TakePath(bot, goal);
	else if (goal >= 0 && (goal = Nearest(goal, SelfNode(bot))) >= 0) TakePath(bot, goal);
	else { strcopy(g_Why[bot], sizeof(g_Why[]), "no way there"); g_NextPlan[bot] = GetGameTime() + 0.5; }
}

// A way he can count on. The others he practises when nobody is here.
bool Proven(int l) { return WayTries(l) >= 3 && WayRate(l) > 0.62; }

// A long jump wants a run-up in its own direction: what it costs to get into that from the way he comes
float TurnFor(int l, int n)
{
	float d[3], a[3], b[3], dx, dy;
	NodePos(n, a);
	if (g_WT[l] == WAY_MOVE) d = g_MoveVel[g_WX[l]]; else { NodePos(g_WB[l], b); SubtractVectors(b, a, d); }
	int q = n;
	for (int k = 0; k < 6 && g_From[q] >= 0 && g_FromWay[q] < 0; k++) q = g_From[q];
	if (q != n) { NodePos(q, b); dx = a[0] - b[0]; dy = a[1] - b[1]; }
	if (dx * dx + dy * dy < 2000.0) { dx = g_JobV[0] * 100.0; dy = g_JobV[1] * 100.0; }
	float l1 = SquareRoot(dx * dx + dy * dy), l2 = SquareRoot(d[0] * d[0] + d[1] * d[1]);
	if (l1 < 40.0 || l2 < 1.0) return 0.6;
	float dot = (dx * d[0] + dy * d[1]) / (l1 * l2);
	return dot > 0.7 ? 0.1 : dot > 0.3 ? 0.5 : dot > -0.2 ? 1.3 : 2.2;
}

// A seeker who runs somewhere already: is the old way still nearly as good? Then he stays on it. Turning round all the
// time because the hider moved a little looks lost, and it is.
bool StayOn(int bot, int goal)
{
	int n = g_PathN[bot], old = g_Goal[bot];
	if (n <= g_At[bot] + 6 || old < 0 || goal < 0 || g_BrN < 1 || g_BrOf[old] < 0 || g_BrOf[goal] < 0 || g_D[0][goal] < 1.4) return false;
	float v[3], a[3], b[3];
	GetEntPropVector(bot, Prop_Data, "m_vecAbsVelocity", v);
	if (v[0] * v[0] + v[1] * v[1] < 19600.0 || g_Head[goal] > 0.45) return false;       // the new way is straight on: take it
	float rest;
	GetClientAbsOrigin(bot, a);
	for (int k = g_At[bot] + 1; k < n; k++) { NodePos(g_Path[bot][k], b); rest += g_PathWay[bot][k] >= 0 ? WayCost(g_PathWay[bot][k]) : Flat(a, b) / 255.0; a = b; }
	return rest + BrD(g_BrOf[old], g_BrOf[goal]) < g_D[0][goal] + 1.0 + g_D[0][goal] * 0.12;
}

int SelfNode(int bot)
{
	float p[3];
	GetClientAbsOrigin(bot, p);
	int n = NodeAt(p, 20.0, 400.0);
	return n < 0 ? 0 : n;
}

// T: the best place to run to, far from the enemy and reached before him
// He cannot get to where the other one is: as near as he can
int Nearest(int goal, int self)
{
	float g[3], q[3], top = FAR;
	int best = -1;
	NodePos(goal, g);
	if (self >= 0) { NodePos(self, q); top = GetVectorDistance(g, q) - 40.0; }
	for (int n = 0; n < g_N; n++) {
		if (g_D[0][n] >= FAR || !g_Done[n]) continue;
		NodePos(n, q);
		float d = GetVectorDistance(g, q);
		if (d < top) { top = d; best = n; }
	}
	return best;
}

// A seeker's search is done. First how long he needs to the hider; if that is long, where the hider can be in the
// next seconds, and from that a place to cut him off. With two seekers one hunts and the other closes the way out.
bool ChaseDone(int bot, int set)
{
	UseTeam(bot);
	bool done = ChaseDo(bot, set);
	StoreTeam();
	return done;
}

bool ChaseDo(int bot, int set)
{
	int e = g_Enemy[bot], en = set ? g_ChaseTo[bot] : g_JobGoal;             // he runs on while this is worked out
	if (!e || en < 0 || !IsClientInGame(e) || !IsPlayerAlive(e)) return false;
	if (set == 0) {
		g_Far0[bot] = g_D[0][en];
		g_CutTo[bot] = g_D[0][en] < 0.9 ? -1 : g_CutTo[bot];
		g_ChaseTo[bot] = en;
		bool blocks = bot != g_Hunter && e == g_Target && g_Hunter;
		if (g_D[0][en] < (blocks ? 0.55 : 0.9) || g_D[0][en] >= FAR || g_Skill[bot] < 3) return false;
		float w[3];
		GetEntPropVector(e, Prop_Data, "m_vecAbsVelocity", w);
		StartSearch(1, en, -1);
		g_JobFar = blocks ? Brain(2) && g_BrC[13] < 5.5 ? g_BrC[13] : 5.5 : 3.4;      // looking further takes too long here
		g_JobV[0] = w[0] / 280.0; g_JobV[1] = w[1] / 280.0;                  // he has speed too: turning costs him time
		g_JobLead = w[0] * w[0] + w[1] * w[1] > 22500.0;
		return true;
	}
	if (bot != g_Hunter && e == g_Target && g_Hunter) {
		int x = CloseExit(bot, e);
		g_CutTo[bot] = x;
		g_BoxTry++;
		// in place already: not waiting there, but closing in on him
		if (x >= 0) { TakePath(bot, g_D[0][x] < 0.3 ? en : x); return true; }
	}
	if (bot == g_Hunter && e == g_Target) {
		int x = Shadow(bot, e);
		if (x >= 0) { g_CutTo[bot] = -1; TakePath(bot, x); return true; }
	}
	float ev[3], ep[3], bp[3], q[3], sp, T0 = g_Far0[bot];
	GetEntPropVector(e, Prop_Data, "m_vecAbsVelocity", ev);
	GetClientAbsOrigin(e, ep);
	GetClientAbsOrigin(bot, bp);
	sp = SquareRoot(ev[0] * ev[0] + ev[1] * ev[1]);
	// does a mate hunt him already, from nearer?
	int mate;
	float md = Flat(bp, ep), mp[3];
	for (int i = 1; i <= MaxClients; i++) if (i != bot && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT) { GetClientAbsOrigin(i, q); if (Flat(q, ep) < md - 40.0 && Flat(q, ep) < 900.0) { md = Flat(q, ep); mate = i; mp = q; } }
	float dx = ev[0], dy = ev[1], dl = sp;
	if (mate && sp < 150.0) { dx = ep[0] - mp[0]; dy = ep[1] - mp[1]; dl = SquareRoot(dx * dx + dy * dy); }
	int best = -1;
	float bs = sp > 150.0 || mate ? -T0 * 1.3 : -T0 * 0.45;
	if (best < 0) bs -= (1.0 - g_Head[en]) * 0.8;
	if (dl > 1.0) { dx /= dl; dy /= dl; } else dx = dy = 0.0;
	if (bs < -0.6) for (int n = GetRandomInt(0, 2); n < g_N; n += 3) {
		float t1 = g_D[1][n], t0 = g_D[0][n];
		if (t1 < 0.45 || t1 > 3.3 || t0 > t1 - 0.05 || g_Info[n] & (3 << 21)) continue;
		NodePos(n, q);
		float x = q[0] - ep[0], y = q[1] - ep[1], l = SquareRoot(x * x + y * y);
		float ahead = l > 1.0 ? (x * dx + y * dy) / l : 0.0;
		if (ahead < 0.25) continue;
		float s = -t1 * 0.75 + ahead * 0.9 - 0.55 + - (1.0 - g_Head[n]) * 0.8 + (g_Heat[n] > 40 ? 0.25 : g_Heat[n] > 5 ? 0.12 : 0.0);
		if (g_CutTo[bot] >= 0) { float o[3]; NodePos(g_CutTo[bot], o); if (Flat(o, q) < 160.0) s += 0.45; }
		if (mate && IsMine(mate) && g_CutTo[mate] >= 0) { float o[3]; NodePos(g_CutTo[mate], o); if (Flat(o, q) < 350.0) s -= 0.8; }
		if (s > bs) { bs = s; best = n; }
	}
	g_CutTo[bot] = best;
	if (best >= 0) g_Cuts++;
	TakePath(bot, best >= 0 ? best : en);
	return true;
}

int PickHide(int bot)
{
	int best = -1, any = -1, mates;
	float bs = -FAR, afar = -FAR, mate[8][3];
	for (int i = 1; i <= MaxClients && mates < 8; i++) if (i != bot && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == GetClientTeam(bot)) {
		if (IsMine(i) && g_PathN[i] > 0 && g_Goal[i] >= 0) NodePos(g_Goal[i], mate[mates++]); else GetClientAbsOrigin(i, mate[mates++]);
	}
	bool brain = Brain(1) && BrLook(bot);
	for (int n = GetRandomInt(0, 4); n < g_N; n += 5) {
		float me = g_D[0][n], he = g_D[1][n];
		if (me >= FAR) continue;
		if (he >= FAR) he = 30.0;
		int zone = brain ? g_BrOf[n] : -1;
		if (zone >= 0 && g_BrHe[zone] < he) he = g_BrHe[zone];
		float lead = he - me;
		if (he - me * 0.8 - (1.0 - g_Head[n]) * 0.4 > afar && me > 0.8) { afar = he - me * 0.8 - (1.0 - g_Head[n]) * 0.4; any = n; }      // nowhere is safe: at least run
		if (lead < 0.35 && me > 0.6) continue;
		float s = (he > 9.0 ? 9.0 : he) + (lead > 3.0 ? 3.0 : lead) * 1.2 - me * 0.35;
		if (zone >= 0) s = (he > g_BrT[12] ? g_BrT[12] : he) * g_BrT[0] + (lead > g_BrT[11] ? g_BrT[11] : lead) * g_BrT[1] - me * g_BrT[2] - g_BrBad[zone];
		if (g_Info[n] & (1 << 21)) s -= 4.0;
		if (n == g_Goal[bot] && me > 1.5) s += 1.0;
		s -= (1.0 - g_Head[n]) * (g_D[1][n] > 4.0 ? 2.4 : 1.3);                     // not back the way he comes from
		if (me < 1.6) s -= (1.6 - me) * 2.2;               // somewhere else, not here
		{ float at[3]; NodePos(n, at); s += HideScore(BoxOf(at)); for (int k = 0; k < mates; k++) { float dd = GetVectorDistance(at, mate[k]); if (dd < 500.0) s -= (500.0 - dd) * 0.006; } }
		if (g_Free[n] < 3) s -= g_Free[n] < 2 ? 2.0 : 0.8;                  // no corners and no walls: he would have to stop there
		s += GetURandomFloat() * 0.8;
		if (s > bs) { bs = s; best = n; }
	}
	g_PickS = bs;
	if (best < 0 || g_D[0][best] < 0.3) best = any;
	return best;
}

void TakePath(int bot, int goal)
{
	if (g_Way[bot] >= 0) return;               // on a jump: plan again after it
	if (GetClientTeam(bot) == CS_TEAM_CT && StayOn(bot, goal)) { g_Stays++; g_NextPlan[bot] = GetGameTime() + 0.25; return; }
	int n = 0, tmp[MAXPATH], way[MAXPATH];
	for (int q = goal; q >= 0 && n < MAXPATH; q = g_From[q]) { tmp[n] = q; way[n] = g_From[q] >= 0 ? g_FromWay[q] : -1; n++; }
	// too long: keep the beginning
	for (int k = 0; k < n; k++) { g_Path[bot][k] = tmp[n - 1 - k]; g_PathWay[bot][k] = way[n - 1 - k]; }
	g_PathN[bot] = n;
	g_At[bot] = 0;
	if (g_RouteOf[bot] >= 0) g_RouteOf[bot] = -1;
	if (g_HopTo[bot] >= 0) g_HopTo[bot] = 0;            // still in the air: this path starts where he lands
	g_Goal[bot] = goal;
	g_PathAt[bot] = GetGameTime();
	g_PathHead[bot] = g_Head[goal];
	if (g_State[bot] == ST_RUNUP) g_State[bot] = ST_WALK;
}

// ---------------------------------------------------------------------------
// keeping bots on the server
// ---------------------------------------------------------------------------

bool IsMine(int c) { return c > 0 && c <= MaxClients && g_Bot[c] && IsClientInGame(c); }

int Humans()
{
	int n;
	for (int i = 1; i <= MaxClients; i++) if (IsClientConnected(i) && !IsFakeClient(i)) n++;
	return n;
}

bool Blocked() { if (!g_Mix) return false; KMixMode m = KMix_GetMode(); return m == KMODE_MIX || m == KMODE_KNIFE; }

// Time runs faster for the bots as long as they are alone. The first who connects gets the normal server at once.
void Hurry(bool on)
{
	static ConVar scale;
	if (scale == null) { scale = FindConVar("host_timescale"); if (scale == null) return; }
	float want = on ? g_cvFast.FloatValue : 1.0;
	if (FloatAbs(scale.FloatValue - want) < 0.01) return;
	int flags = scale.Flags;
	scale.Flags = flags & ~(FCVAR_CHEAT | FCVAR_NOTIFY);
	scale.SetFloat(want, true, false);
	scale.Flags = flags;
}

public void OnClientConnected(int client) { if (!IsFakeClient(client)) Hurry(false); }

public void OnClientPutInServer(int client)
{
	g_PGround[client] = -1;
	g_PAir[client] = false;
	g_Bot[client] = false;
	if (!IsFakeClient(client)) CreateTimer(20.0, Timer_HuntTell, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	if (!IsFakeClient(client) || IsClientSourceTV(client) || IsClientReplay(client)) return;
	g_Bot[client] = true;
	g_BotN++;
	g_Practice[client] = false;
	ResetBot(client);
	SDKHook(client, SDKHook_OnTakeDamage, Hook_Damage);
	int no = 1;
	for (int i = 1; i <= MaxClients; i++) if (i != client && g_Bot[i]) no++;
	char name[32];
	FormatEx(name, sizeof(name), no > 1 ? "KAYTOS Bot %d" : "KAYTOS Bot", no);
	SetClientName(client, name);
}

public void OnClientDisconnect(int client) { g_Bot[client] = false; g_TgOf[client] = g_TmHunter[client] = 0; for (int i = 1; i <= MaxClients; i++) { if (g_TmHunter[i] == client) g_TmHunter[i] = 0; if (g_TgOf[i] == client) g_TgOf[i] = 0; } if (g_Hunter == client) g_Hunter = 0; if (g_Target == client) g_Target = 0; for (int i = 1; i <= MaxClients; i++) if (g_Enemy[i] == client) g_Enemy[i] = 0; if (g_JobBot == client) g_JobRun = false; }

public Action Hook_Damage(int victim, int &attacker, int &inflictor, float &damage, int &type)
{
	// practising: falling costs nothing
	return g_Practice[victim] ? Plugin_Handled : Plugin_Continue;
}

void ResetBot(int c)
{
	g_PathN[c] = g_At[c] = 0;
	g_State[c] = ST_WALK;
	g_Way[c] = -1;
	g_Goal[c] = -1;
	g_NextPlan[c] = 0.0;
	g_WasAir[c] = false;
	g_StuckAt[c] = GetGameTime();
	g_StuckN[c] = 0;
	g_SeenAt[c] = 0.0;
	g_EnemyNode[c] = -1;
	g_Side[c] = 1;
	g_FakeOn[c] = 0.0;
	g_EscTill[c] = 0.0;
	g_CutTo[c] = g_RouteOf[c] = g_HopTo[c] = -1;
	g_LostAt[c] = GetGameTime();
}

public void Event_Spawn(Event e, const char[] n, bool d)
{
	if (!Awake()) return;
	int c = GetClientOfUserId(e.GetInt("userid"));
	if (IsMine(c)) { ResetBot(c); g_WasV[c][0] = g_WasV[c][1] = 0.0; }
	if (c) { g_PGround[c] = -1; HuntStart(c); HuntSpawn(c); }
}

public void Event_Death(Event e, const char[] n, bool d)
{
	if (!Awake()) return;
	int c = GetClientOfUserId(e.GetInt("userid")), by = GetClientOfUserId(e.GetInt("attacker"));
	if (c && by && by != c && IsClientInGame(by)) HuntEnd(c, by);
	if (c) HuntDied(c, by);
	if (c && by && by != c && IsClientInGame(c) && g_Ready) { float at[3]; GetClientAbsOrigin(c, at); g_HideCaught[BoxOf(at)]++; g_Dirty = true; }
	if (IsMine(by) && by != c) { g_Caught++; BrTest(true); TuneEnd(); FiveDeath(c); g_StabHit++; if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "caught %N", c); }
	else if (IsMine(c) && g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "bot died by %d", by);
	if (IsMine(c)) { if (g_Way[c] >= 0 && g_State[c] == ST_AIR && !GetClientOfUserId(e.GetInt("attacker"))) Result(c, false, "died"); ResetBot(c); }
}

// once a second: a hider standing somewhere while a seeker is alive is a hiding place that works
void NoteHiders()
{
	bool seeker;
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT && GetEntityMoveType(i) != MOVETYPE_NONE) seeker = true;
	if (!seeker || !g_Ready) return;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || GetClientTeam(i) != CS_TEAM_T || g_Practice[i]) continue;
		bool bot = IsFakeClient(i);
		if (!bot && (!g_cvLearn.BoolValue || GetGameTime() - g_PMoved[i] > 45.0)) continue;            // away from the keyboard
		float v[3], p[3];
		GetEntPropVector(i, Prop_Data, "m_vecAbsVelocity", v);
		if (GetVectorLength(v) > 60.0 || !(GetEntityFlags(i) & FL_ONGROUND)) continue;
		GetClientAbsOrigin(i, p);
		int b = BoxOf(p);
		g_HideFor[b] += bot ? 0.35 : 1.5;
		if (g_HideFor[b] > 600.0) { g_HideFor[b] *= 0.5; g_HideCaught[b] /= 2; }
		g_Dirty = true;
	}
}

public Action Timer_Manage(Handle t)
{
	static ConVar aa;
	if (aa == null) aa = FindConVar("sv_airaccelerate");
	if (aa != null && aa.FloatValue > 1.0) g_AirAcc = aa.FloatValue;
	CountBots();
	if (g_cvLearn.BoolValue) NoteHiders();
	int have, humans = Humans();
	if (g_HuntTest) { if (humans) { HuntOff(false); g_Want = 0; } else humans = 1; }
	g_People = humans;
	FindGs();
	for (int i = 1; i <= MaxClients; i++) if (IsMine(i)) have++;
	if (!g_cvOn.BoolValue || !g_Ready || Blocked()) g_Want = 0;
	if (!humans && g_Want > 0) g_Want = 0;
	bool practise = g_Ready && !humans && g_cvPractice.BoolValue && !Blocked();
	bool self = practise && (g_cvSelf.IntValue == 1 || g_cvSelf.IntValue >= 3 || (g_cvSelf.IntValue == 2 && (GetTime() / 600) % 3 > 0));
	Hurry(!humans && (practise || self) && !Blocked() && !Watched());       // the Watch page wants to see them as they are
	HuntKeep();
	TeachKeep();
	BrTest(false);
	TuneKeep();
	if (g_TcStage >= 2) self = false;
	bool five = self && (g_cvSelf.IntValue == 4 || (g_cvSelf.IntValue == 2 && (GetTime() / 600) % 3 == 1));
	FiveKeep(five || g_FiveOn);
	int want = five ? 10 : self ? 4 : g_FiveOn ? FiveWant() : practise ? g_cvPractice.IntValue : g_Want;
	if (self) practise = false;
	if (g_TcStage && want < 3) want = 3;          // more of them learn faster
	g_Self = self;
	if (!practise && !self && !g_FiveOn && want > g_cvMax.IntValue && !(g_HuntT || g_HuntTest)) want = g_cvMax.IntValue;
	if (want > have) {
		static ConVar stop, after, control, kick;
		if (stop == null) {
			stop = FindConVar("bot_stop"); after = FindConVar("bot_join_after_player"); control = FindConVar("bot_controllable"); kick = FindConVar("mp_autokick");
			stop.Flags &= ~FCVAR_CHEAT; g_cvQuota.Flags &= ~FCVAR_NOTIFY;
			ConVar z = FindConVar("bot_zombie"); if (z != null) { z.Flags &= ~FCVAR_CHEAT; z.IntValue = 1; }
			ServerCommand("bot_chatter off; bot_quota_mode normal");
		}
		stop.IntValue = 1; after.IntValue = 0; kick.IntValue = 0;
		if (control != null) control.IntValue = 0;
		g_cvQuota.IntValue = want;
		int ct, tt;
		for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i)) { if (GetClientTeam(i) == CS_TEAM_CT) ct++; else if (GetClientTeam(i) == CS_TEAM_T) tt++; }
		ServerCommand(ct > tt && !g_HuntT ? "bot_add_t" : "bot_add_ct");
	} else if (want < have) {
		g_cvQuota.IntValue = want;
		for (int i = 1; i <= MaxClients && have > want; i++) if (IsMine(i)) { KickClient(i, "KAYTOS bot off"); have--; }
	}
	// playing themselves: two against two, or three after one
	if (self && have == 4) {
		int ones = g_cvSelf.IntValue == 3 || g_cvSelf.IntValue == 2 ? 1 : 2, ts;
		for (int i = 1; i <= MaxClients; i++) if (IsMine(i) && GetClientTeam(i) == CS_TEAM_T) ts++;
		for (int i = 1; i <= MaxClients && ts != ones; i++) if (IsMine(i) && (GetClientTeam(i) == CS_TEAM_T) == (ts > ones)) { CS_SwitchTeam(i, ts > ones ? CS_TEAM_CT : CS_TEAM_T); CS_RespawnPlayer(i); ts += ts > ones ? -1 : 1; }
	}
	for (int i = 1; i <= MaxClients; i++) if (IsMine(i)) {
		bool learns = practise || g_TcStage > 0;
		if (g_Practice[i] != learns) { g_Practice[i] = learns; ResetBot(i); g_PracticeWay = -1; }
		int team = GetClientTeam(i);
		if (team != CS_TEAM_T && team != CS_TEAM_CT) CS_SwitchTeam(i, CS_TEAM_CT);
		if (g_Match) { g_DeadFor[i] = 0; continue; }           // five against five: out is out until the next game
		// a bot that joins a running game has to be put in; rounds (public) let him wait for the next one
		if (IsPlayerAlive(i)) g_DeadFor[i] = 0;
		else if (++g_DeadFor[i] >= 2 && (learns || !g_Mix || KMix_GetMode() == KMODE_TRAINING || KMix_GetMode() == KMODE_DM)) CS_RespawnPlayer(i);
	}
	return Plugin_Continue;
}

public Action Cmd_Bot(int client, int args)
{
	char a[16];
	GetCmdArg(1, a, sizeof(a));
	if (StrEqual(a, "stats")) { Stats(client); return Plugin_Handled; }
	if (!g_Ready) { ReplyToCommand(client, " \x04[KAYTOS]\x01 The bot does not know this map yet. It plays on queue_brick-world4."); return Plugin_Handled; }
	if (Blocked()) { ReplyToCommand(client, " \x04[KAYTOS]\x01 No bots during a match."); return Plugin_Handled; }
	if (!g_cvOn.BoolValue) { ReplyToCommand(client, " \x04[KAYTOS]\x01 The bot is switched off."); return Plugin_Handled; }
	if (StrEqual(a, "off") || StrEqual(a, "0")) { g_Want = 0; g_FiveOn = false; PrintToChatAll(" \x04[KAYTOS]\x01 Bot off."); return Plugin_Handled; }
	// always at his best: there are no easier levels any more
	bool level = StrEqual(a, "easy") || StrEqual(a, "normal") || StrEqual(a, "hard");
	if (g_Want && level) { PrintToChatAll(" \x04[KAYTOS]\x01 The bots always play at their best."); return Plugin_Handled; }
	if (g_Want < g_cvMax.IntValue) g_Want++;
	PrintToChatAll(" \x04[KAYTOS]\x01 Bot on, always at its best. \x03!bot off\x01, \x03!bot stats\x01.");
	return Plugin_Handled;
}

void Stats(int client)
{
	if (!client) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "checked %d of %d, blocked %d, bumps %d, gs hops %d, no hop: end %d, reach %d, wall %d, hops %d | routes %d run %d, cuts %d, boxes %d of %d, people %d, jukes %d, fakes %d done %d (%d %d %d %d), drifts %d, free hops %d, stabs %d hit %d | avoid %d %d brain %d %d stays %d freed %d rides %d off %d takes %d played %d flown %d made %d, hunts %d, reach %.1f %.1f %.1f %.1f, cover %.2f holds %d | tick %.2f ms, longest %.1f, late %.2f%%, search %.2f ms, longest %.1f", g_CheckAt, g_N, g_Blocked, g_Bumps, g_GsHops, g_Why2[0], g_Why2[1], g_Why2[3], g_Why2[2], g_RN, g_RoutesRun, g_Cuts, g_BoxedN, g_BoxTry, g_HabCount, g_Jukes, g_Fakes, g_FakesDone, g_FakeWhy[0], g_FakeWhy[1], g_FakeWhy[2], g_FakeWhy[3], g_Drifts, g_FreeHops, g_StabN, g_StabHit, g_Avoids[0], g_Avoids[1], g_BrUsed[0], g_BrUsed[1], g_Stays, g_Freed, g_Rides, g_RidesOff, g_TkN, g_TkPlayed, g_TkFlown, g_TkMade, g_HnSaved, g_Reach[0], g_Reach[1], g_Reach[2], g_Reach[3], g_CoverN ? g_CoverSum / g_CoverN : 0.0, g_Holds, g_FrameSum / (g_FrameN + 1) * 1000.0, g_FrameMax * 1000.0, 100.0 * g_FrameLate / (g_FrameN + 1), g_WorkSum / (g_FrameN + 1) * 1000.0, g_WorkMax * 1000.0);
	if (!client) { g_FrameSum = g_FrameMax = g_WorkSum = g_WorkMax = 0.0; g_FrameN = g_FrameLate = 0; }
	int tried, mastered, never;
	for (int l = 0; l < g_L; l++) if (WayTries(l)) { tried++; float r = WayRate(l); if (r > 0.75) mastered++; if (!WayOks(l) && WayTries(l) > 5) never++; }
	ReplyToCommand(client, " \x04[KAYTOS]\x01 %d ways tried, %d mastered, %d it cannot do. %d moves learned from players (%d seen), %d hiding places known.", tried, mastered, never, g_MoveN, g_Seen, g_PlaceCount);
}

public Action Cmd_Info(int args)
{
	int t[6], tr[6], good[6], bad[6], low[4], lown[4];
	for (int l = 0; l < g_L; l++) {
		int k = g_WT[l], n = WayTries(l);
		t[k]++;
		if (!n) continue;
		tr[k]++;
		float r = WayRate(l);
		if (r > 0.75) good[k]++;
		if (r < 0.25) bad[k]++;
		if (k == WAY_JUMP) { int c = g_WV[l] <= 200.0 ? 0 : g_WV[l] <= 250.0 ? 1 : g_WV[l] <= 277.0 ? 2 : 3; lown[c]++; if (r > 0.6) low[c]++; }
	}
	PrintToServer("[kt_bot] blocked steps %d", g_Blocked);
	PrintToServer("[kt_bot] %s ready %d, moves %d, seen %d, want %d, caught %d", g_Map, g_Ready, g_MoveN, g_Seen, g_Want, g_Caught);
	static char nm[5][] = { "drops", "jumps", "ladder up", "ladder down", "learned" };
	for (int k = 0; k < 5; k++) PrintToServer("[kt_bot]   %s: %d, tried %d, good %d, bad %d", nm[k], t[k], tr[k], good[k], bad[k]);
	PrintToServer("[kt_bot]   jumps good/tried: easy %d/%d run %d/%d pre %d/%d long %d/%d", low[0], lown[0], low[1], lown[1], low[2], lown[2], low[3], lown[3]);
	for (int i = 1; i <= MaxClients; i++) if (IsMine(i)) {
		float p[3];
		GetClientAbsOrigin(i, p);
		PrintToServer("[kt_bot]   %N team %d alive %d practice %d state %d way %d path %d/%d at %.0f %.0f %.0f why %s", i, GetClientTeam(i), IsPlayerAlive(i), g_Practice[i], g_State[i], g_Way[i], g_At[i], g_PathN[i], p[0], p[1], p[2], g_Why[i]);
	}
	return Plugin_Handled;
}

public Action Cmd_Test(int args) { char a[8]; GetCmdArg(1, a, sizeof(a)); g_OnlyWay = args ? StringToInt(a) : -1; g_PracticeWay = -1; return Plugin_Handled; }

public Action Cmd_Ways(int args)
{
	char a[8];
	GetCmdArg(1, a, sizeof(a));
	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "data/kt_bots/ways.txt");
	File f = OpenFile(path, "w");
	for (int l = 0; l < g_L; l++) {
		float p[3], q[3];
		NodePos(g_WA[l], p); NodePos(g_WB[l], q);
		f.WriteLine("%d type %d v %.0f from %.0f %.0f %.0f to %.0f %.0f %.0f tries %d/%d/%d ok %d/%d/%d time %.2f", l, g_WT[l], g_WV[l], p[0], p[1], p[2], q[0], q[1], q[2],
			g_Try[l][0], g_Try[l][1], g_Try[l][2], g_Ok[l][0], g_Ok[l][1], g_Ok[l][2], g_Time[l]);
	}
	delete f;
	PrintToServer("[kt_bot] wrote ways.txt");
	return Plugin_Handled;
}

// ---------------------------------------------------------------------------
// moving
// ---------------------------------------------------------------------------

// move in a direction of the map, whatever way he looks
void Wish(int c, float x, float y, float power, float vel[3], int &buttons)
{
	float a = DegToRad(g_Yaw[c]), cs = Cosine(a), sn = Sine(a);
	vel[0] = (x * cs + y * sn) * power;
	vel[1] = (x * sn - y * cs) * power;
	if (vel[0] > 20.0) buttons |= IN_FORWARD; else if (vel[0] < -20.0) buttons |= IN_BACK;
	if (vel[1] > 20.0) buttons |= IN_MOVERIGHT; else if (vel[1] < -20.0) buttons |= IN_MOVELEFT;
}

// The view follows like a hand on a mouse: slower the closer it gets, never a snap. Which keys he presses is
// worked out from the view he has at that moment (Wish), so a calm view costs him nothing.
void Look(int c, float yaw, float pitch, float rate, bool fast = false)
{
	if (!fast) {
		if (rate > 300.0) rate = 300.0;
		float ease = 9.0 * g_Dt, dy = Norm(yaw - g_Yaw[c]) * ease, dp = (pitch - g_Pitch[c]) * ease, top = rate * g_Dt;
		g_Yaw[c] = Norm(g_Yaw[c] + (dy > top ? top : dy < -top ? -top : dy));
		g_Pitch[c] += dp > top ? top : dp < -top ? -top : dp;
		return;
	}
	float d = Norm(yaw - g_Yaw[c]), m = rate * g_Dt;
	g_Yaw[c] = Norm(g_Yaw[c] + (d > m ? m : d < -m ? -m : d));
	d = pitch - g_Pitch[c];
	g_Pitch[c] += d > m ? m : d < -m ? -m : d;
}

// Air strafes the way a player does them (measured on real ones: 3 strafes a hop, 0.1 - 0.24 s each, the mouse
// turning about 240 degrees a second, the key always on the side the mouse turns to). The mouse is what is
// steered here; the speed and the direction follow from the game's own air acceleration.
//   low  = he has to be at least this fast,  high = faster than this he flies past where he wants to land
void AirMove(int c, const float p[3], const float v[3], float tx, float ty, float low, float high, float vel[3], int &buttons)
{
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), dx = tx - p[0], dy = ty - p[1], len = SquareRoot(dx * dx + dy * dy);
	if (len < 0.5) { g_Turn[c] *= 0.8; return; }
	if (!(GetEntityFlags(c) & FL_ONGROUND)) { float nm[3]; if (OnSurf(c, p, nm)) { Ride(c, p, v, nm, vel, buttons); return; } }
	dx /= len; dy /= len;
	float to = RadToDeg(ArcTangent2(dy, dx)), now = GetGameTime();
	if (sp < 60.0) { g_Turn[c] = 0.0; Look(c, to, 5.0, 900.0); Wish(c, dx, dy, 450.0, vel, buttons); return; }
	float at = RadToDeg(ArcTangent2(v[1], v[0])), diff = Norm(to - at);
	if (now - g_BrakeAt[c] < 0.25 && now >= g_BrakeAt[c] && sp > high - 25.0 && sp <= high + 10.0 && FloatAbs(diff) < 12.0) { g_Turn[c] *= 0.85; return; }   // slow enough: let it fly
	if (sp > high + 10.0 || FloatAbs(diff) > 115.0) {
		g_BrakeAt[c] = now;
		// too fast for the landing, or the wrong way: hold against it
		float goal = high < low ? low : high, ex = dx * goal - v[0], ey = dy * goal - v[1], el = SquareRoot(ex * ex + ey * ey);
		g_Turn[c] *= 0.85;
		Look(c, to, 8.0, 300.0);
		// a full key against him stops him dead in one tick: only as much as it takes
		if (el > 1.0) Wish(c, ex / el, ey / el, (el > 11.0 ? 11.0 : el) / (g_AirAcc * g_Dt), vel, buttons);
		return;
	}
	// how fast the mouse goes in this strafe, and how far past the target before he turns back
	float best = g_Skill[c] == 1 ? 150.0 : g_Skill[c] == 2 ? 220.0 : 270.0, rate = best * g_Pace[c];
	if (low > sp * 1.05) rate = g_Skill[c] == 3 ? 340.0 : best * 1.15;           // every bit of speed
	float swing = rate * 0.065;
	if (len < 170.0) swing *= len / 170.0;
	if (swing < 2.5) swing = 2.5;
	if (FloatAbs(diff) > 30.0) rate *= FloatAbs(diff) > 50.0 ? 1.8 : 1.5;                                       // round a corner
	if (sp * 1.02 > high) { rate *= 0.4; swing *= 0.5; }
	int side = g_Side[c];
	if (diff > swing) side = 1; else if (diff < -swing) side = -1;
	if (side != g_Side[c] && (now - g_SideAt[c] > 0.12 || now < g_SideAt[c] || (FloatAbs(diff) > 35.0 && now - g_SideAt[c] > 0.05))) {
		g_Side[c] = side; g_SideAt[c] = now;
		g_Pace[c] = GetRandomFloat(0.82, 1.12);                                    // no two strafes are the same
	}
	// the hand does not turn back at once
	float goal = g_Side[c] * rate, step = 5200.0 * g_Dt;
	g_Turn[c] += goal - g_Turn[c] > step ? step : goal - g_Turn[c] < -step ? -step : goal - g_Turn[c];
	// the view has to be where he flies; after a ladder or a run it may not be
	float off = Norm(g_Yaw[c] - at);
	if (off * g_Side[c] < -20.0 || off * g_Side[c] > 60.0) { Look(c, at, 6.0, 420.0, true); Wish(c, Cosine(DegToRad(at + g_Side[c] * 86.0)), Sine(DegToRad(at + g_Side[c] * 86.0)), 450.0, vel, buttons); return; }
	if (off * g_Side[c] > 8.0) {
		// the eyes are already round the corner: bring him after them, a little a tick - all at once costs his speed
		float w = DegToRad(at + g_Side[c] * 91.0);
		Wish(c, Cosine(w), Sine(w), sp * 0.075 / (g_AirAcc * g_Dt), vel, buttons);
		return;
	}
	g_Yaw[c] = Norm(g_Yaw[c] + g_Turn[c] * g_Dt);
	g_Pitch[c] += (6.0 - g_Pitch[c]) * 5.0 * g_Dt;
	int key = g_Side[c];
	if (g_Turn[c] * key < 25.0) return;                                       // between two strafes: no key
	vel[1] = key > 0 ? -450.0 : 450.0;
	buttons |= key > 0 ? IN_MOVELEFT : IN_MOVERIGHT;
}

// From hardly any speed to a lot of it in the air, in one direction: short strafes left and right of it. Used to
// get off the top of a ladder, where the game gives only 30 units a second for pressing forward.
void Burst(int c, const float v[3], float x, float y, float most, float vel[3], int &buttons)
{
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), to = RadToDeg(ArcTangent2(y, x));
	g_Turn[c] = 0.0;
	Look(c, to, 5.0, 300.0);
	if (sp < 27.0 || sp > most) { if (sp <= most) Wish(c, x, y, 450.0, vel, buttons); return; }
	float at = RadToDeg(ArcTangent2(v[1], v[0])), diff = Norm(to - at), w = RadToDeg(ArcCosine(2.0 / sp)), a = DegToRad(at + (diff >= 0.0 ? w : -w));
	Wish(c, Cosine(a), Sine(a), 450.0, vel, buttons);
}

bool CanGs() { return g_Gs2 || (g_Gs && KGs_On()); }

// gstrafe.smx (zwolof, diablix, Kevin) is on the server: it leaves bots out, so they do it by its rules and with its
// settings themselves. Letting go of a tapped duck: up to 36 units up at once, and a little faster up to the top speed.
void FindGs()
{
	Handle his = FindPluginByFile("gstrafe.smx");
	g_Gs2 = his != null && GetPluginStatus(his) == Plugin_Running;
	if (!g_Gs2) return;
	g_cvGsMax = FindConVar("gstrafe_max_speed"); g_cvGsGain = FindConVar("gstrafe_gain"); g_cvGsUp = FindConVar("gstrafe_height");
	if (g_cvGsMax == null || g_cvGsGain == null || g_cvGsUp == null) g_Gs2 = false;
}

void GsHop(int c, const float p[3], const float v[3])
{
	float a[3], w[3], lo[3], hi[3], up = g_cvGsUp.FloatValue, sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	a = p; a[2] += up; w = v;
	GetClientMins(c, lo); GetClientMaxs(c, hi);
	if (up > 0.0) { TR_TraceHullFilter(p, a, lo, hi, MASK_PLAYERSOLID, Filter_Lift, c); up = TR_StartSolid() ? 0.0 : up * TR_GetFraction() - 0.1; }
	if (sp >= 140.0) {
		float gain = g_cvGsGain.FloatValue, limit = g_cvGsMax.FloatValue / sp;
		if (limit < gain) gain = limit < 0.945 ? 0.945 : limit;
		w[0] *= gain; w[1] *= gain;
	}
	a = p;
	if (up > 2.0) a[2] += up;
	TeleportEntity(c, a, NULL_VECTOR, w);
	if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "GS %d sp %.0f left %d", c, sp, g_GsLeft[c]);
}

// How much longer the curve is than the straight line, flying in direction v to a point at (x, y)
float Bend(const float v[3], float x, float y)
{
	float a = FloatAbs(Norm(RadToDeg(ArcTangent2(y, x) - ArcTangent2(v[1], v[0]))));
	if (a < 5.0) return 1.0;
	if (a > 100.0) a = 100.0;
	a = DegToRad(a);
	return a / Sine(a);
}

// how far he can run on behind a landing spot: that much too fast is no problem
float RunOut(int n, float x, float y, float most)
{
	float a[3], b[3], got;
	NodePos(n, a);
	for (float d = 24.0; d <= most; d += 24.0) { b = a; b[0] += x * d; b[1] += y * d; int m = NodeAt(b, 24.0, 24.0); if (m < 0) break; NodePos(m, b); if (!WalkLine(a, b)) break; got = d; }
	return got;
}

// also the players he can not walk through
public bool Filter_Lift(int ent, int mask, int me) { return ent != me && (ent == 0 || ent > MaxClients || (IsClientInGame(ent) && GetClientTeam(ent) != GetClientTeam(me))); }
public bool Filter_World(int ent, int mask, int me) { return ent != me && (ent == 0 || ent > MaxClients); }

bool GroundAt(int c, float x, float y, float z, float depth = 20.0)
{
	float a[3], b[3];
	a[0] = x; a[1] = y; a[2] = z + 2.0;
	b = a; b[2] -= depth;
	TR_TraceHullFilter(a, b, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 36.0 }), MASK_PLAYERSOLID, Filter_World, c);
	return TR_DidHit() || TR_StartSolid();
}

void SetState(int c, int s) { g_State[c] = s; g_StateAt[c] = GetGameTime(); }

// a way ended: remember how it went
void Result(int c, bool ok, const char[] why)
{
	int l = g_Way[c];
	if (l < 0) return;
	float t = GetGameTime() - g_WayAt[c];
	int v = g_Var[c];
	g_Try[l][v]++;
	if (ok && g_Hit[c]) t += 1.5;                 // got there, but ran into something: not a good way
	if (ok) { g_Ok[l][v]++; if (t < 8.0) g_Time[l] = g_Time[l] <= 0.0 ? t : g_Time[l] * 0.8 + t * 0.2; }
	if (g_Try[l][v] > 200) { g_Try[l][v] /= 2; g_Ok[l][v] /= 2; }         // newer tries count more
	g_Dirty = true;
	if (g_cvDebug.IntValue) {
		float p[3], a[3], b[3];
		GetClientAbsOrigin(c, p); NodePos(g_WA[l], a); NodePos(g_WB[l], b);
		LogToFileEx("addons/sourcemod/logs/kt_bot.log", "way %d type %d v%.0f var %d %s (%s)%s ph %d i %d %.2fs off %.0f z %.0f a %.0f %.0f %.0f b %.0f %.0f %.0f take %.0f %.0f %.0f sp %.0f need %.0f", l, g_WT[l], g_WV[l], v, ok ? "OK" : "FAIL", why, g_WT[l] == WAY_MOVE && g_TakeOf[g_WX[l]] >= 0 ? g_TkOn[c] ? " COPY" : " copy-off" : "", g_TkPhase[c], g_TkI[c], t, Flat(p, b), p[2], a[0], a[1], a[2], b[0], b[1], b[2], g_Take[c][0], g_Take[c][1], g_Take[c][2], g_TakeSp[c], g_WV[l]);
	}
	TeachResult(c, l, ok);
	{ float at[3], to[3]; GetClientAbsOrigin(c, at); NodePos(g_WB[l], to); TakeResult(c, l, ok, Flat(at, to) + FloatAbs(at[2] - to[2])); }
	if (ok && g_WT[l] == WAY_MOVE && v == 0 && g_TakeOf[g_WX[l]] >= 0) g_TkMade++;
	g_Way[c] = -1;
	SetState(c, ST_WALK);
	if (g_Practice[c] && !(ok && g_TcStage == 3 && c == Student())) g_PathN[c] = 0;
	else if (ok) { for (int k = g_At[c]; k < g_PathN[c]; k++) if (g_PathWay[c][k] == l) { g_At[c] = k; break; } }
	else { g_PathN[c] = 0; g_NextPlan[c] = 0.0; }
}

void StartWay(int c, int l)
{
	float a[3], b[3], p[3];
	NodePos(g_WA[l], a); NodePos(g_WB[l], b);
	GetClientAbsOrigin(c, p);
	g_Way[c] = l;
	g_Left[c] = g_Hit[c] = false;
	g_WayAt[c] = GetGameTime();
	// the run-up that worked best, now and then another one
	int v = 0;
	if (g_WT[l] == WAY_JUMP || g_WT[l] == WAY_MOVE) {
		float best = -1.0;
		for (int k = 0; k < VARIANTS; k++) { float r = (g_Ok[l][k] + 1.0) / (g_Try[l][k] + 1.5) - k * 0.001; if (r > best) { best = r; v = k; } }
		if (g_Practice[c] && GetURandomFloat() < 0.2) v = GetRandomInt(0, VARIANTS - 1);
	}
	if (g_WT[l] == WAY_MOVE && g_TakeOf[g_WX[l]] >= 0 && g_TkSurf[g_TakeOf[g_WX[l]]]) v = 0;      // nobody surfs without knowing the line
	g_Var[c] = v;
	g_Run[c] = a;
	g_TkOn[c] = false;
	if (g_WT[l] == WAY_MOVE && v == 0 && TakeStart(c, l)) { SetState(c, ST_GO); return; }
	if (g_WT[l] == WAY_UP) { g_Climb[c] = GetRandomFloat(-50.0, -38.0); g_ClimbSide[c] = GetRandomInt(0, 1) ? 1 : -1; }
	if (g_WT[l] == WAY_UP) g_Room[c] = RunOut(g_WB[l], -g_LadBox[g_WX[l]][6], -g_LadBox[g_WX[l]][7], 100.0);
	if (g_WT[l] == WAY_UP || g_WT[l] == WAY_DOWN || g_WT[l] == WAY_SWIM) { SetState(c, ST_GO); return; }
	Aim(g_WB[l], b);
	float d[3];
	if (g_WT[l] == WAY_MOVE) { d = g_MoveVel[g_WX[l]]; a[0] = g_MovePt[g_WX[l]][0]; a[1] = g_MovePt[g_WX[l]][1]; }
	else SubtractVectors(b, a, d);
	d[2] = 0.0;
	if (NormalizeVector(d, d) < 0.1) { d[0] = 1.0; d[1] = 0.0; }
	g_Dir[c] = d;
	g_Room[c] = RunOut(g_WB[l], d[0], d[1], 170.0);
	if (g_WT[l] == WAY_JUMP && g_WV[l] > 150.0 || g_WT[l] == WAY_MOVE) {
		float vv[3];
		GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", vv);
		// the longest run-up, straight behind the jump or at an angle (he turns in the air)
		static float turn[9] = { 0.0, 15.0, -15.0, 30.0, -30.0, 45.0, -45.0, 60.0, -60.0 };
		float most = v == 2 ? 260.0 : 150.0, top = -FAR, room, base = RadToDeg(ArcTangent2(d[1], d[0]));
		for (int q = 0; q < (g_WT[l] == WAY_MOVE ? v == 1 ? 7 : 3 : 9); q++) {
			float x[3], r[3], got = 0.0, at[3];
			x[0] = Cosine(DegToRad(base + turn[q])); x[1] = Sine(DegToRad(base + turn[q]));
			at = a;
			for (float k = 24.0; k <= most; k += 21.0) {
				r = a; r[0] -= x[0] * k; r[1] -= x[1] * k;
				int n = NodeAt(r, 40.0, 40.0);
				if (n < 0) break;
				NodePos(n, r);                         // exactly on a spot, never half over an edge
				if (!WalkLine(r, a)) break;
				got = k; at = r;
			}
			float sc = got - FloatAbs(turn[q]) * 0.9;
			if (sc > top) { top = sc; room = got; g_Run[c] = at; g_Dir[c] = x; }
		}
		d = g_Dir[c];
		// already running the right way?
		float along = vv[0] * d[0] + vv[1] * d[1], back = (p[0] - a[0]) * -d[0] + (p[1] - a[1]) * -d[1];
		float side = FloatAbs((p[0] - a[0]) * d[1] - (p[1] - a[1]) * d[0]);
		// fast enough already and roughly that way: straight on, no stopping for a run-up
		float have = SquareRoot(vv[0] * vv[0] + vv[1] * vv[1]), need = g_WV[l];
		bool flow = have > 170.0 && have > need * 0.8 && along > have * 0.35 && back > -12.0;
		if (flow) { float to[3]; SubtractVectors(b, a, to); to[2] = 0.0; if (NormalizeVector(to, to) > 0.1) { g_Dir[c] = to; } }
		// in a game nobody runs back for it: from where he is, with what he has
		bool back0 = !g_Practice[c] && have > 120.0 && (g_Run[c][0] - p[0]) * vv[0] + (g_Run[c][1] - p[1]) * vv[1] < 0.0;
		if (room >= 24.0 && !flow && !back0 && !(along > 200.0 && back > -8.0 && side < 24.0) && !(back > room - 30.0 && side < 20.0)) { SetState(c, ST_RUNUP); return; }
	}
	SetState(c, ST_GO);
}

void MoveBot(int c, int &buttons, float vel[3])
{
	float p[3], v[3], now = GetGameTime();
	GetClientAbsOrigin(c, p);
	GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
	bool ground = !!(GetEntityFlags(c) & FL_ONGROUND), ladder = GetEntityMoveType(c) == MOVETYPE_LADDER;
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	bool landed = ground && g_WasAir[c];
	if (!ground && !g_WasAir[c]) g_AirAt[c] = now;
	g_WasAir[c] = !ground;
	if (!ground) g_GsDown[c] = false;
	if (ground || ladder) g_JumpHeld[c] = false;

	// Not getting anywhere? Two looks a second: he may well be jiggling along a wall, so what counts is how far he got.
	if (now < g_EscTill[c] && g_Way[c] < 0) {
		if (Flat(p, g_EscTo[c]) < 20.0) g_EscTill[c] = 0.0;
		else {
			WalkTo(c, p, v, g_EscTo[c], vel, buttons);
			if (ground && sp < 60.0 && g_StuckN[c] > 1) buttons |= IN_JUMP;
			if (!ground && g_StuckN[c] > 1) buttons |= IN_DUCK;
			return;
		}
	}
	if (now - g_SlowAt[c] > 0.5 || now < g_SlowAt[c]) {
		bool same = sp < 95.0 && now - g_SlowAt[c] < 0.7 && GetVectorDistance(p, g_SlowPos[c]) < 38.0 && now > g_WaitTill[c] + 0.4 && !ladder;
		if (same && g_Way[c] < 0 && g_PathN[c] > g_At[c] + 1) {
			for (int k = g_At[c]; k < g_PathN[c] && k < g_At[c] + 5; k++) { if (k > g_At[c] && g_PathWay[c][k] >= 0) break; if (g_Bad[g_Path[c][k]] < 60) g_Bad[g_Path[c][k]] += 6; }
			g_Dirty = true;
			g_StuckN[c]++;
			g_Freed++;
			if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "FREE %d at %.0f %.0f %.0f path %d/%d", g_StuckN[c], p[0], p[1], p[2], g_At[c], g_PathN[c]);
			Escape(c, p);
			g_PathN[c] = 0; g_HopTo[c] = -1; g_NextPlan[c] = 0.0;
		} else if (same && g_Way[c] >= 0 && g_State[c] <= ST_GO && !g_TkOn[c] && g_WT[g_Way[c]] != WAY_SWIM && ground && now - g_WayAt[c] > 0.6) {
			// ran into something on the way to a jump: that run-up does not work, off to something else at once
			g_StuckN[c]++;
			g_Freed++;
			if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "FREE %d at %.0f %.0f %.0f from way %d", g_StuckN[c], p[0], p[1], p[2], g_Way[c]);
			Escape(c, p);
			Result(c, false, "wall");
			g_PathN[c] = 0; g_HopTo[c] = -1; g_NextPlan[c] = 0.0;
		} else if (!same) g_StuckN[c] = 0;
		g_SlowAt[c] = now; g_SlowPos[c] = p;
	}
	// stuck?
	if (now - g_StuckAt[c] > 1.0) {
		if (GetVectorDistance(p, g_StuckPos[c]) < 20.0 && (g_PathN[c] > g_At[c] + 1 || g_Way[c] >= 0)) {
			if (g_Way[c] < 0 && g_PathN[c] > 0) {
				for (int k = g_At[c] + 1; k < g_PathN[c] && k < g_At[c] + 4; k++) { if (g_PathWay[c][k] >= 0) break; g_Bad[g_Path[c][k]] += 4; g_Dirty = true; }
			}
			if (g_Way[c] >= 0) Result(c, false, "stuck");
			g_PathN[c] = 0;
			g_NextPlan[c] = 0.0;
			if (++g_StuckN[c] % 3 == 2) { buttons |= IN_JUMP; }
		}
		g_StuckAt[c] = now;
		g_StuckPos[c] = p;
	}

	if (now < g_WaitTill[c]) { g_WayAt[c] = now; g_StateAt[c] = now; g_StuckAt[c] = now; g_Yaw[c] = RadToDeg(ArcTangent2(g_Dir[c][1], g_Dir[c][0])); return; }
	if (ladder && g_Way[c] < 0) { buttons |= IN_JUMP; return; }          // hanging on a ladder for no reason
	int l = g_Way[c];
	if (l >= 0 && l == g_OnlyWay && !g_TkOn[c] && GetGameTickCount() % 6 == 0) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "  st %d left %d g%d p %.0f %.0f %.1f v %.0f %.0f %.0f sp %.0f yaw %.0f", g_State[c], g_Left[c], ground, p[0], p[1], p[2], v[0], v[1], v[2], sp, g_Yaw[c]);
	if (l >= 0) {
		if (now - g_WayAt[c] > 9.0) { Result(c, false, "too slow"); return; }
		float a[3], b[3], d[3];
		NodePos(g_WA[l], a); NodePos(g_WB[l], b);
		int type = g_WT[l];
		if (type == WAY_SWIM) {
			if (ground && p[2] > b[2] - 6.0) { Result(c, true, "out of the water"); return; }
			if (now - g_WayAt[c] > 5.0) { Result(c, false, "still in the water"); return; }
			float x = b[0] - a[0], y = b[1] - a[1], len = SquareRoot(x * x + y * y);
			x /= len; y /= len;
			g_Yaw[c] = Norm(g_Yaw[c] + Norm(RadToDeg(ArcTangent2(y, x)) - g_Yaw[c]) * 0.2);
			g_Pitch[c] += (-15.0 - g_Pitch[c]) * 0.1;
			Wish(c, x, y, 450.0, vel, buttons);
			buttons |= IN_JUMP;
			return;
		}
		if (type == WAY_UP || type == WAY_DOWN) { Ladder(c, l, p, v, ground, ladder, vel, buttons); return; }
		if (type == WAY_MOVE) for (int k = 0; k < 3; k++) a[k] = g_MovePt[g_WX[l]][k];
		if (g_Left[c] && (landed || (ground && now - g_AirAt[c] > 0.1))) {
			int n = NodeAt(p);
			bool ok = n >= 0 && (g_Plat[n] == g_Plat[g_WB[l]] && (g_Plat[n] != g_Plat[g_WA[l]] || Flat(p, b) < 90.0));
			if (!ok && Flat(p, b) < 40.0 && FloatAbs(p[2] - b[2]) < 20.0) ok = true;
			if (ok && type == WAY_MOVE && Flat(p, b) > 130.0) ok = false;                   // somewhere down there is not where he wanted to go
			Result(c, ok, n >= 0 ? "landed" : "landed off the map");
			return;
		}
		if (type == WAY_MOVE && g_TkOn[c] && TakePlay(c, p, v, ground, vel, buttons)) return;
		d = g_Dir[c];
		float dist = Flat(a, b), aim[3];
		Aim(g_WB[l], aim);
		if (g_State[c] == ST_RUNUP) {
			if (Flat(p, g_Run[c]) < 20.0 || now - g_StateAt[c] > 2.5) SetState(c, ST_GO);
			else { WalkTo(c, p, v, g_Run[c], vel, buttons); if (!ground) SetState(c, ST_WALK); return; }
		}
		if (ground && !g_Left[c]) {
			// along the line of the jump
			float ax = p[0] - a[0], ay = p[1] - a[1], along = ax * d[0] + ay * d[1], latx = ax - d[0] * along, laty = ay - d[1] * along;
			float tx = d[0] * 60.0 - latx * 2.0, ty = d[1] * 60.0 - laty * 2.0, tl = SquareRoot(tx * tx + ty * ty);
			if (along < -100.0 && SquareRoot(latx * latx + laty * laty) > 40.0) { tx = a[0] - p[0]; ty = a[1] - p[1]; tl = SquareRoot(tx * tx + ty * ty); }
			Look(c, RadToDeg(ArcTangent2(ty, tx)), 4.0, 700.0);
			Wish(c, tx / tl, ty / tl, 450.0, vel, buttons);
			if (type == WAY_DROP) { if (!GroundAt(c, p[0] + v[0] * g_Dt, p[1] + v[1] * g_Dt, p[2])) g_Left[c] = true; else if (now - g_StateAt[c] > 2.5) Result(c, false, "no edge"); return; }
			bool jump = false;
			float nx = p[0] + v[0] * g_Dt * 1.6, ny = p[1] + v[1] * g_Dt * 1.6;
			float early = g_Var[c] == 1 ? 12.0 : 0.0;
			if (!GroundAt(c, nx + d[0] * early, ny + d[1] * early, p[2]) && along > -40.0) jump = true;
			else if (type == WAY_MOVE) jump = along > -4.0 && g_MoveVel[g_WX[l]][2] > 100.0;
			else if (b[2] - a[2] > 20.0) {
				// up on something: high enough by the time he gets there
				float h = b[2] - p[2] - DUCK_GAIN + 3.0, disc = JUMP_V * JUMP_V - 2.0 * GRAV * h, tup = disc > 0.0 ? (JUMP_V - SquareRoot(disc)) / GRAV : 0.35;
				float left = Flat(p, b) - 18.0;
				jump = left < (sp > 60.0 ? sp : 60.0) * tup + 6.0;
			}
			else jump = along > 14.0;
			// a bunny hop in the run-up gives more speed than running
			if (!jump && g_Var[c] == 2 && along < -190.0 && sp > 230.0) { buttons |= IN_JUMP; return; }
			if (jump) { buttons |= IN_JUMP; g_Left[c] = true; g_AirAt[c] = now; g_Take[c] = p; g_TakeSp[c] = sp; }
			return;
		}
		if (!ground && !g_Left[c]) {
			// hopping in the run-up, or fell off before the jump
			if (p[2] < a[2] - 24.0) { g_Left[c] = true; }
			else { AirMove(c, p, v, a[0], a[1], 0.0, 360.0, vel, buttons); return; }
		}
		// in the air
		if (type == WAY_MOVE) { FollowMove(c, l, p, v, now, vel, buttons); return; }
		float t = AirLeft(p[2], v[2], b[2] + 1.0 - (b[2] > a[2] + 40.0 ? DUCK_GAIN : 0.0)), left = Flat(p, aim);
		if (t <= 0.02) t = 0.02;
		// be there a moment early and stop above it: clears the edge he came from and lands from above
		float ahead = g_Var[c] == 1 ? 0.0 : 0.24;
		float want = left / (t - ahead > 0.08 ? t - ahead : 0.08);
		if (left < 5.0) want = 0.0;
		float high = (left + g_Room[c] * 0.8 - 6.0) / t;
		if (b[2] > a[2] + 20.0 && high < 150.0) high = 150.0;                    // up on something: keep moving over the edge
		if (g_Var[c] == 1 && high > want * 1.25) high = want * 1.25;               // the careful way
		AirMove(c, p, v, aim[0], aim[1], want, high > want ? high : want, vel, buttons);
		if (b[2] > a[2] - 30.0 && (t < 0.22 || b[2] - a[2] > 40.0 && v[2] < 200.0)) buttons |= IN_DUCK;
		return;
	}

	// ---- no way under way: follow the path
	float q[3], feet[3];
	if (g_HopTo[c] >= 0 && !ground && !ladder) {
		q = g_HopPos[c];
		float air = AirLeft(p[2], v[2], q[2]), left = Flat(p, q), room = g_PathN[c] > 0 ? RoomOn(c, g_HopTo[c], q) : 100.0, x = q[0] - p[0], y = q[1] - p[1];
		if (air < 0.04) return;
		if (g_HopDuck[c] && now - g_AirAt[c] > 0.08 && air > 0.09) buttons |= IN_DUCK;
		if (x * v[0] + y * v[1] < 0.0) { g_Turn[c] *= 0.9; return; }
		if (room > 150.0) room = 150.0;
		float top = g_Skill[c] == 3 ? 420.0 : g_Skill[c] == 2 ? 330.0 : 280.0, high = (left * Bend(v, x, y) + room + 12.0) / air;
		if (high > top) high = top > sp ? top : sp;
		AirMove(c, p, v, q[0], q[1], (left * Bend(v, x, y) - 14.0) / air, high, vel, buttons);
		return;
	}
	if (g_PathN[c] <= 0 && !ground && !ladder) { float nm[3]; if (OnSurf(c, p, nm)) Ride(c, p, v, nm, vel, buttons); }
	if (g_PathN[c] <= 0) { g_HopTo[c] = -1; if (ground && !ladder && sp > 90.0) Drift(c, p, v, vel, buttons); return; }
	int at = g_At[c];
	// in the air the way is measured from the floor below him, not from his feet
	feet = p;
	if (!ground && !ladder) { int under = NodeAt(p, 20.0, 110.0); if (under >= 0) feet[2] = g_Z[under]; }
	float near = ground ? 26.0 : 44.0;
	if (g_HopTo[c] >= 0 && (ground || ladder)) {
		// down from a hop that may have gone over a gap, a crate or an edge: where on the path is he now?
		int k0 = -1;
		float bd = 60.0;
		for (int k = at; k < g_PathN[c] && k < g_HopTo[c] + 14; k++) {
			NodePos(g_Path[c][k], q);
			float dd = Flat(p, q);
			if (dd <= bd && FloatAbs(p[2] - q[2]) < 30.0) { bd = dd; k0 = k; }
		}
		g_HopTo[c] = -1;
		if (k0 < 0) { g_PathN[c] = 0; g_NextPlan[c] = 0.0; return; }
		g_At[c] = at = k0;
	}
	// Bunny hop whenever a hop comes down on the path, round corners, over gaps, crates and edges too: that is how you
	// move in this game.
	if (ground && landed && g_GsLeft[c] <= 0 && sp > 245.0 && CanGs() && GetURandomFloat() < (g_Gs2 ? 0.25 : 0.12)) g_GsLeft[c] = GetRandomInt(3, 9);
	if (ground && !ladder && !g_GsDown[c] && g_GsLeft[c] <= 0 && g_Skill[c] >= 2 && sp > 200.0 && !(g_Info[g_Path[c][at]] & (1 << 22))) {
		int k = Leap(c, p, v, at);
		if (k > at) {
			g_HopTo[c] = k;
			g_HopDuck[c] = g_FlyDuck;
			NodePos(g_Path[c][k], q);
			g_HopPos[c] = q; g_HopFrom[c] = p; g_HopV[c] = v;
			buttons |= IN_JUMP;
			g_AirAt[c] = now;
			g_Why2[2]++;
			AirMove(c, p, v, q[0], q[1], 0.0, 9999.0, vel, buttons);
			return;
		}
		if (landed && sp > 225.0 && FreeHop(c, p, v, at)) {
			g_HopFrom[c] = p; g_HopV[c] = v;
			buttons |= IN_JUMP;
			g_AirAt[c] = now;
			g_FreeHops++;
			AirMove(c, p, v, g_HopPos[c][0], g_HopPos[c][1], 0.0, 9999.0, vel, buttons);
			return;
		}
		if (landed) {
			g_Why2[-k]++;
			if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "NOHOP %d at %.0f %.0f %.0f v %.0f %.0f to %.0f %.0f %.0f hit %.0f %.0f %.0f path %d/%d", k, p[0], p[1], p[2], v[0], v[1], g_LeapTo[0], g_LeapTo[1], g_LeapTo[2], g_FlyHit[0], g_FlyHit[1], g_FlyHit[2], at, g_PathN[c]);
		}
	}
	if (ground || ladder) {
		// the next jump or ladder
		for (int k = at + 1; k < g_PathN[c] && k < at + 14; k++) if (g_PathWay[c][k] >= 0) {
			float s[3];
			NodePos(g_Path[c][k - 1], s);
			if (Flat(p, s) < (g_WT[g_PathWay[c][k]] == WAY_JUMP ? 90.0 : g_WT[g_PathWay[c][k]] == WAY_UP ? 120.0 : 40.0) && WalkLine(p, s)) { StartWay(c, g_PathWay[c][k]); return; }
			break;
		}
	}
	int to = at;
	bool duck, dk;
	float t[3];
	for (int k = at + 1; k < g_PathN[c] && k < at + 40; k++) {
		if (g_PathWay[c][k] >= 0) break;
		NodePos(g_Path[c][k], q);
		if (k > at + 2 && (k - at) % 3 && k != g_PathN[c] - 1) continue;
		if (!WalkLine(feet, q, dk) && k > at + 1) break;
		to = k; duck = dk;
	}
	NodePos(g_Path[c][to], t);
	bool way = to + 1 < g_PathN[c] && g_PathWay[c][to + 1] >= 0;
	float left = Flat(p, t), most = g_Skill[c] == 3 ? 420.0 : g_Skill[c] == 2 ? 330.0 : 280.0;
	if (g_RouteOf[c] >= 0 && at > g_PathN[c] * 3 / 4) { g_ROk[g_RouteOf[c]]++; g_RouteOf[c] = -1; }
	if (to >= g_PathN[c] - 1 && left < 20.0 && ground) { g_PathN[c] = 0; return; }
	if (duck && ground) buttons |= IN_DUCK;
	if (!ground) {
		// where he comes down, or as far along the path as he can fly without hitting anything
		float air = AirLeft(p[2], v[2], feet[2]), far[3];
		int k = Ahead(c, p, at, sp * (air > 0.35 ? air : 0.35) + 60.0, far);
		if (k > to) { t = far; left = Flat(p, t); }
		float x = t[0] - p[0], y = t[1] - p[1];
		if (x * v[0] + y * v[1] < 0.0) {
			// passed it: just land and turn there, unless that is off an edge
			float land[3];
			land = p; land[0] += v[0] * air; land[1] += v[1] * air; land[2] = feet[2];
			if (left < 60.0 || NodeAt(land, 30.0, 70.0) >= 0) { g_Turn[c] *= 0.9; return; }
		}
		// the path ends or a jump starts soon: not faster than fits
		float room = RoomOn(c, at, p), high = room > 0.0 && room < 1400.0 ? (room + 20.0) / (air > 0.05 ? air : 0.05) : 9999.0;
		if (high > most) high = most > sp ? most : sp;
		if (high < 210.0) high = 210.0;
		AirMove(c, p, v, t[0], t[1], 0.0, high, vel, buttons);
		if (sp < 60.0 && v[2] < 200.0 && t[2] > p[2] - 20.0) buttons |= IN_DUCK;       // up a ledge
		return;
	}
	// a ledge a step cannot take: jump on it
	if (sp < 90.0) for (int k = at + 1; k < g_PathN[c] && k < at + 5; k++) {
		if (g_PathWay[c][k] >= 0) break;
		float h[3];
		NodePos(g_Path[c][k], h);
		if (h[2] > p[2] + 15.0 && Flat(p, h) < 60.0) { buttons |= IN_JUMP; break; }
	}
	// Gstrafe: tap duck and the feet are 18 units up at once, no jump, hardly any speed lost. For keeping speed where
	// a whole hop does not fit, and now and then a few in a row just like that.
	if (g_Info[g_Path[c][at]] & (1 << 22)) { WalkTo(c, p, v, t, vel, buttons); return; }
	if (g_GsDown[c]) {
		g_GsDown[c] = false;                                   // let go: this is the hop
		g_GsHops++;
		if (g_Gs2) { GsHop(c, p, v); g_GsAt[c] = now; }
		AirMove(c, p, v, t[0], t[1], 0.0, 9999.0, vel, buttons);
		return;
	}
	float room = RoomOn(c, at, p), gsT = g_Gs2 ? 0.3 : 0.24;
	if (g_Skill[c] >= 2 && !duck && CanGs() && sp > (g_GsLeft[c] > 0 ? 215.0 : 235.0) && room > sp * gsT + 25.0 && left > sp * 0.2 && (now - g_GsAt[c] > 0.25 || now < g_GsAt[c])) {
		bool fits = room > sp * 0.73 + 35.0;
		if ((!fits || g_GsLeft[c] > 0) && Arc(c, p, v, t, gsT, g_Gs2 ? 34.0 : 18.0)) {
			g_GsLeft[c]--;
			g_GsDown[c] = true;
			buttons |= IN_DUCK;
			AirMove(c, p, v, t[0], t[1], 0.0, 9999.0, vel, buttons);
			return;
		}
	}
	g_GsLeft[c] = 0;
	WalkTo(c, p, v, t, vel, buttons);
}

// Fly the hop in his head first: he can bend it towards the target only so fast. False if that ends at a wall or
// next to the floor.
bool Arc(int c, const float p[3], const float v[3], const float to[3], float time, float up)
{
	float a[3], b[3], at = RadToDeg(ArcTangent2(v[1], v[0])), sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), end = p[2];
	a = p;
	a[2] += up;
	for (float t = 0.0; t < time; t += 0.12) {
		float dx = to[0] - a[0], dy = to[1] - a[1];
		if (dx * dx + dy * dy < 1600.0) return true;
		float diff = Norm(RadToDeg(ArcTangent2(dy, dx)) - at), most = 17.0;
		at += diff > most ? most : diff < -most ? -most : diff;
		b = a;
		b[0] += Cosine(DegToRad(at)) * sp * 0.12; b[1] += Sine(DegToRad(at)) * sp * 0.12;
		TR_TraceHullFilter(a, b, view_as<float>({ -17.0, -17.0, 0.0 }), view_as<float>({ 17.0, 17.0, 45.0 }), MASK_PLAYERSOLID, Filter_World, c);
		if (TR_DidHit()) return false;
		a = b;
	}
	a[2] = end;
	return NodeAt(a, 40.0, 90.0) >= 0;
}

// The farthest spot of the path one hop from here comes down on; 0, -1, -3 or -4: why there is none.
int Leap(int c, const float p[3], const float v[3], int at)
{
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), a[3], b[3], sum;
	if (sp > MAXPRE) sp = MAXPRE;
	int can[40], n, any;
	a = p;
	for (int k = at + 1; k < g_PathN[c] && n < 40 && sum < sp * 1.9; k++) {
		int w = g_PathWay[c][k];
		if (w >= 0 && (g_WT[w] == WAY_UP || g_WT[w] == WAY_DOWN || g_WT[w] == WAY_SWIM)) break;
		NodePos(g_Path[c][k], b);
		sum += Flat(a, b);
		a = b;
		if (g_Info[g_Path[c][k]] & (3 << 21)) continue;                 // crouching or water there
		float dz = b[2] - p[2];
		if (dz > 48.0 || dz < -190.0) continue;
		any = 1;
		float t = AirLeft(p[2], JUMP_V, b[2]), d = Flat(p, b);
		if (d < 1.0 || d > sp * t * 1.1 + 10.0) continue;
		float dot = ((b[0] - p[0]) * v[0] + (b[1] - p[1]) * v[1]) / (d * (SquareRoot(v[0] * v[0] + v[1] * v[1]) + 1.0));
		// round a bend he comes less far
		if (dot < 0.05 || d < sp * t * (0.72 - (1.0 - dot) * 0.24)) continue;
		can[n++] = k;
	}
	if (!n) return any ? -1 : 0;
	int second = -1;
	bool duck;
	float sure = 0.15;
	// of the places he can come down on, the one with the most good hops after it
	float val[40];
	for (int i = 0; i < n; i++) {
		NodePos(g_Path[c][can[i]], b);
		val[i] = Hops(c, can[i], b, b[0] - p[0], b[1] - p[1], 3) + float(can[i] - at) * 0.012;
		if (g_Free[g_Path[c][can[i]]] < 2) val[i] -= 0.25;
	}
	for (int i = 0; i < 6 && i < n; i++) {
		int m = 0;
		for (int k = 1; k < n; k++) if (val[k] > val[m]) m = k;
		if (val[m] < -50.0) break;
		val[m] = -99.0;
		// its neighbours are nearly the same: not twice the same trace
		if (m > 0) val[m - 1] -= 0.4;
		if (m < n - 1) val[m + 1] -= 0.4;
		NodePos(g_Path[c][can[m]], b);
		g_LeapTo = b;
		if (!Fly(c, p, v, b, 0.0)) continue;
		// and not straight at a wall when he is down: then rather another one, if there is one
		float on = RunOn(c, b, g_FlyEnd);
		if (on > 0.85) return can[m];
		if (on > sure) { sure = on; second = can[m]; duck = g_FlyDuck; }
	}
	if (second >= 0) { g_FlyDuck = duck; NodePos(g_Path[c][second], g_LeapTo); return second; }
	return -3;
}

// No spot of the path fits a hop with the speed he has: one beside it, from where he gets back on it further on.
// Keeps the speed round corners.
bool FreeHop(int c, const float p[3], const float v[3], int at)
{
	static float turn[7] = { 0.0, 20.0, -20.0, 45.0, -45.0, 70.0, -70.0 };
	float at0 = RadToDeg(ArcTangent2(v[1], v[0])), sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), q[3], land[3], bs = -70.0, bl[3];
	if (sp > MAXPRE) sp = MAXPRE;
	int bn = -1, bk;
	for (int i = 0; i < 7; i++) {
		float a = DegToRad(at0 + turn[i]);
		land = p;
		land[0] += Cosine(a) * sp * 0.76; land[1] += Sine(a) * sp * 0.76;
		int n = NodeAt(land, 48.0, 100.0);
		if (n < 0 || g_Free[n] < 2 || g_Info[n] & (3 << 21)) continue;
		NodePos(n, land);
		float sum, z[3];
		z = p;
		for (int k = at + 1; k < g_PathN[c] && k < at + 60; k++) {
			if (g_PathWay[c][k] >= 0) break;
			NodePos(g_Path[c][k], q);
			sum += Flat(z, q);
			z = q;
			if ((k - at) % 3) continue;
			float s = sum - Flat(land, q) * 1.05 - FloatAbs(turn[i]) * 0.5;
			if (s > bs && k > at + 1 && WalkLine(land, q)) { bs = s; bn = n; bk = k; bl = land; }
		}
	}
	if (bn < 0 || !Fly(c, p, v, bl, 0.0) || RunOn(c, bl, g_FlyEnd) < 0.6) return false;
	g_Path[c][bk - 1] = bn;
	g_PathWay[c][bk - 1] = g_PathWay[c][bk] = -1;
	g_At[c] = bk - 1;
	g_HopTo[c] = bk - 1;
	g_HopPos[c] = bl;
	g_HopDuck[c] = g_FlyDuck;
	return true;
}

// A fake at full speed: one hop to one side of the seeker's line, and the next one bends to the other side. Both
// are flown in his head before he starts, so he only does it where it costs no speed.
bool Fake(int c, int e, const float p[3], const float v[3], float vel[3], int &buttons)
{
	float now = GetGameTime(), sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), q[3];
	if (now < g_FakeAt[c] || sp < 235.0) return false;
	GetClientAbsOrigin(e, q);
	float x = p[0] - q[0], y = p[1] - q[1], d = SquareRoot(x * x + y * y);
	if (d < 200.0 || d > 620.0 || FloatAbs(p[2] - q[2]) > 110.0 || now - g_SeenAt[c] > 0.3) return false;
	x /= d; y /= d;
	float ev[3];
	GetEntPropVector(e, Prop_Data, "m_vecAbsVelocity", ev);
	g_FakeWhy[0]++;
	if (ev[0] * x + ev[1] * y < 70.0) return false;                        // he has to be after him
	g_FakeAt[c] = now + 0.1;                                               // not every tick
	g_FakeWhy[1]++;
	if (!Works(1, e, d)) { g_FakeAt[c] = now + 1.5; return false; }
	if (sp > MAXPRE) sp = MAXPRE;
	static float first[5] = { 24.0, 34.0, 44.0, 14.0, 55.0 }, second[5] = { 62.0, 78.0, 48.0, 90.0, 70.0 };
	float at = RadToDeg(ArcTangent2(v[1], v[0])), l1[3], l2[3], v1[3], b1[3], b2[3], bs = -FAR;
	bool duck;
	int bside;
	for (int s = -1; s <= 1; s += 2) for (int i = 0; i < 5; i++) {
		float a = DegToRad(at + first[i] * s);
		l1 = p;
		l1[0] += Cosine(a) * sp * 0.76; l1[1] += Sine(a) * sp * 0.76;
		int n = NodeAt(l1, 48.0, 120.0);
		if (n < 0 || g_Free[n] < 1 || g_Info[n] & (3 << 21)) continue;
		NodePos(n, l1);
		if (!Fly(c, p, v, l1, 0.0)) continue;
		g_FakeWhy[2]++;
		bool dk = g_FlyDuck;
		// he comes down turned about twice as far as the straight line to it
		float h = at + first[i] * s * 1.7;
		v1[0] = Cosine(DegToRad(h)) * 280.0; v1[1] = Sine(DegToRad(h)) * 280.0;
		for (int j = 0; j < 5; j++) {
			a = DegToRad(h - second[j] * s);
			float go = 280.0 * (0.76 - (1.0 - Cosine(DegToRad(second[j]))) * 0.2);
			l2 = l1;
			l2[0] += Cosine(a) * go; l2[1] += Sine(a) * go;
			int m = NodeAt(l2, 48.0, 180.0);
			if (m < 0 || g_Free[m] < 1 || g_Info[m] & (3 << 21)) continue;
			NodePos(m, l2);
			// how far to the side of the seeker's line, now one side, then the other
			float s1 = (l1[0] - p[0]) * -y + (l1[1] - p[1]) * x, s2 = (l2[0] - l1[0]) * -y + (l2[1] - l1[1]) * x;
			if (s1 * s2 > 0.0 || FloatAbs(s1) < 35.0 || FloatAbs(s2) < 65.0) continue;
			float away = (l2[0] - p[0]) * x + (l2[1] - p[1]) * y;                 // and not back into his knife
			if (away < 40.0 && d < 420.0 || away < -60.0) continue;
			float sc = FloatAbs(s1) * 0.6 + FloatAbs(s2) + away * 0.5 + g_Free[m] * 14.0 + GetRandomFloat(0.0, 50.0);
			g_FakeWhy[3]++;
			if (sc < bs || !Fly(c, l1, v1, l2, 0.0)) continue;
			bs = sc; b1 = l1; b2 = l2; duck = dk; bside = s;
		}
	}
	if (bs <= -FAR) return false;
	g_Fakes++;
	Tricked(c, e, 1, d);
	g_FakeAt[c] = now + GetRandomFloat(4.0, 9.0);
	g_JukeAt[c] = now + 1.6;
	g_FakeOn[c] = now + 1.1;
	g_FakeTo[c] = b2;
	g_FakeSide[c] = bside;
	StartHop(c, p, v, b1, duck, vel, buttons);
	g_NextPlan[c] = now + 0.95;                                            // no other plan before the turn
	if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "FAKE 1 at %.0f %.0f %.0f speed %.0f seeker %.0f away", p[0], p[1], p[2], sp, d);
	return true;
}

// down from the first hop: now the other way
bool FakeTwo(int c, const float p[3], const float v[3], float vel[3], int &buttons)
{
	g_FakeOn[c] = 0.0;
	bool good = Fly(c, p, v, g_FakeTo[c], 0.0);
	// not quite where he meant to be: another spot on that side does it too
	static float turn[7] = { 65.0, 78.0, 52.0, 90.0, 40.0, 100.0, 30.0 };
	float at = RadToDeg(ArcTangent2(v[1], v[0]));
	for (int i = 0; i < 7 && !good; i++) {
		float a = DegToRad(at - turn[i] * g_FakeSide[c]), go = 280.0 * (0.76 - (1.0 - Cosine(DegToRad(turn[i]))) * 0.2), l[3];
		l = p;
		l[0] += Cosine(a) * go; l[1] += Sine(a) * go;
		int n = NodeAt(l, 48.0, 180.0);
		if (n < 0 || g_Info[n] & (3 << 21)) continue;
		NodePos(n, l);
		if (Fly(c, p, v, l, 0.0)) { good = true; g_FakeTo[c] = l; }
	}
	if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "FAKE 2 %s at %.0f %.0f %.0f speed %.0f", good ? "OK" : "no", p[0], p[1], p[2], SquareRoot(v[0] * v[0] + v[1] * v[1]));
	g_NextPlan[c] = GetGameTime();
	if (!good) return false;
	g_FakesDone++;
	StartHop(c, p, v, g_FakeTo[c], g_FlyDuck, vel, buttons);
	return true;
}

void StartHop(int c, const float p[3], const float v[3], const float to[3], bool duck, float vel[3], int &buttons)
{
	g_PathN[c] = 0;
	g_RouteOf[c] = -1;
	g_HopTo[c] = 0;
	g_HopPos[c] = to; g_HopFrom[c] = p; g_HopV[c] = v;
	g_HopDuck[c] = duck;
	g_AirAt[c] = GetGameTime();
	buttons |= IN_JUMP;
	AirMove(c, p, v, to[0], to[1], 0.0, 9999.0, vel, buttons);
}

// The seeker is on him: one hop to the side he is not going to, as late as it can be.
bool Juke(int c, int e, const float p[3], const float v[3], float vel[3], int &buttons)
{
	float q[3], ev[3], now = GetGameTime(), sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	if (now < g_JukeAt[c] || sp < 170.0) return false;
	GetClientAbsOrigin(e, q);
	float x = p[0] - q[0], y = p[1] - q[1], d = SquareRoot(x * x + y * y);
	if (d > 210.0 || d < 1.0 || FloatAbs(p[2] - q[2]) > 70.0) return false;
	GetEntPropVector(e, Prop_Data, "m_vecAbsVelocity", ev);
	if (((ev[0] - v[0]) * x + (ev[1] - v[1]) * y) / d < 60.0) return false;      // he does not come nearer
	if (!Works(0, e, d)) { g_JukeAt[c] = now + 0.8; return false; }
	static float turn[8] = { 25.0, -25.0, 45.0, -45.0, 65.0, -65.0, 0.0, 85.0 };
	float at = RadToDeg(ArcTangent2(v[1], v[0])), land[3], bl[3], bs = -FAR, go = sp > MAXPRE ? MAXPRE : sp;
	int bn = -1;
	bool bd;
	for (int i = 0; i < 8; i++) {
		float a = DegToRad(at + turn[i]);
		land = p;
		land[0] += Cosine(a) * go * 0.76; land[1] += Sine(a) * go * 0.76;
		int n = NodeAt(land, 48.0, 190.0);
		if (n < 0 || g_Free[n] < 1 || g_Info[n] & (3 << 21)) continue;
		NodePos(n, land);
		// where the seeker is then, and which way he flies: far away and across his line
		float fx = q[0] + ev[0] * 0.65, fy = q[1] + ev[1] * 0.65, gx = land[0] - fx, gy = land[1] - fy;
		float s = SquareRoot(gx * gx + gy * gy) + g_Free[n] * 12.0 + FloatAbs(land[2] - p[2]) * 0.4 + GetRandomFloat(0.0, 25.0);
		if (s < bs) continue;
		if (!Fly(c, p, v, land, 0.0)) continue;
		s -= (1.0 - RunOn(c, land, g_FlyEnd)) * 90.0;
		if (s < bs) continue;
		bs = s; bl = land; bn = n; bd = g_FlyDuck;
	}
	if (bn < 0) return false;
	g_JukeAt[c] = now + 1.1;
	Tricked(c, e, 0, d);
	g_Jukes++;
	g_PathN[c] = 0;
	g_RouteOf[c] = -1;
	g_HopTo[c] = 0;
	g_HopPos[c] = bl; g_HopFrom[c] = p; g_HopV[c] = v;
	g_HopDuck[c] = bd;
	g_AirAt[c] = now;
	g_NextPlan[c] = now;
	buttons |= IN_JUMP;
	AirMove(c, p, v, bl[0], bl[1], 0.0, 9999.0, vel, buttons);
	return true;
}

// Away from what holds him: a step to an open spot close by, not the way that did not work. The more often, the further.
void Escape(int c, const float p[3])
{
	float q[3], nx, ny, bs = -FAR, far = g_StuckN[c] > 2 ? 230.0 : 130.0;
	if (g_At[c] + 1 < g_PathN[c]) { NodePos(g_Path[c][g_At[c] + 1], q); nx = q[0] - p[0]; ny = q[1] - p[1]; float l = SquareRoot(nx * nx + ny * ny); if (l > 1.0) { nx /= l; ny /= l; } }
	bool got;
	for (int k = 0; k < 40; k++) {
		float a = GetRandomFloat(0.0, 6.283), d = GetRandomFloat(40.0, far);
		q = p;
		q[0] += Cosine(a) * d; q[1] += Sine(a) * d;
		int n = NodeAt(q, 40.0, 60.0);
		if (n < 0 || g_Info[n] & (3 << 21)) continue;
		NodePos(n, q);
		float s = g_Free[n] * 1.0 - (Cosine(a) * nx + Sine(a) * ny) * 2.0 + (WalkLine(p, q) ? 6.0 : 0.0) + GetURandomFloat();
		if (s > bs) { bs = s; g_EscTo[c] = q; got = true; }
	}
	if (got) g_EscTill[c] = GetGameTime() + (g_StuckN[c] > 1 ? 0.7 : 0.45);
}

// He has no path for a moment (thinking, lost sight, plan failed): on with the speed he has, where there is room.
void Drift(int c, const float p[3], const float v[3], float vel[3], int &buttons)
{
	static float turn[9] = { 0.0, 20.0, -20.0, 42.0, -42.0, 65.0, -65.0, 88.0, -88.0 };
	float at = RadToDeg(ArcTangent2(v[1], v[0])), sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), land[3], bl[3], bs = -FAR, q[3];
	int e = GetClientTeam(c) == CS_TEAM_T ? g_Enemy[c] : 0;
	if (e && IsClientInGame(e)) GetClientAbsOrigin(e, q); else e = 0;
	bool hop = sp > 200.0 && g_Skill[c] >= 2, duck;
	float go = hop ? (sp > MAXPRE ? MAXPRE : sp) * 0.76 : 90.0;
	for (int i = 0; i < 9; i++) {
		float a = DegToRad(at + turn[i]);
		land = p;
		land[0] += Cosine(a) * go; land[1] += Sine(a) * go;
		int n = NodeAt(land, 48.0, 100.0);
		if (n < 0 || g_Info[n] & (3 << 21)) continue;
		NodePos(n, land);
		float s = g_Free[n] * 14.0 - FloatAbs(turn[i]) * 0.8 + (e ? Flat(land, q) * 0.35 : 0.0);
		if (s < bs || (hop ? !Fly(c, p, v, land, 0.0) : !WalkLine(p, land))) continue;
		if (hop) { s -= (1.0 - RunOn(c, land, g_FlyEnd)) * 70.0; if (s < bs) continue; }
		bs = s; bl = land; duck = g_FlyDuck;
	}
	if (bs <= -FAR) return;
	if (!hop) { WalkTo(c, p, v, bl, vel, buttons); return; }
	g_Drifts++;
	g_HopTo[c] = 0;
	g_HopPos[c] = bl; g_HopFrom[c] = p; g_HopV[c] = v;
	g_HopDuck[c] = duck;
	g_AirAt[c] = GetGameTime();
	buttons |= IN_JUMP;
	AirMove(c, p, v, bl[0], bl[1], 0.0, 9999.0, vel, buttons);
}

// How many more hops the path has room for, coming down at spot k in this direction. Only looks at the map.
float Hops(int c, int k, const float p[3], float dx, float dy, int depth)
{
	float a[3], b[3], sum, best, len = SquareRoot(dx * dx + dy * dy);
	if (len < 1.0) return 0.0;
	dx /= len; dy /= len;
	a = p;
	bool end = true;
	int skip;
	for (int j = k + 1; j < g_PathN[c]; j++) {
		int w = g_PathWay[c][j];
		if (w >= 0 && (g_WT[w] == WAY_UP || g_WT[w] == WAY_DOWN || g_WT[w] == WAY_SWIM)) break;       // a ladder ends every row
		NodePos(g_Path[c][j], b);
		sum += Flat(a, b);
		a = b;
		if (sum > 520.0) { end = false; break; }
		if (g_Info[g_Path[c][j]] & (3 << 21)) continue;
		float dz = b[2] - p[2];
		if (dz > 48.0 || dz < -190.0) continue;
		float t = AirLeft(p[2], JUMP_V, b[2]), d = Flat(p, b);
		if (d < 280.0 * t * 0.55 || d > 280.0 * t * 1.08) continue;
		if (++skip % 2 == 0) continue;
		float x = (b[0] - p[0]) / d, y = (b[1] - p[1]) / d, dot = x * dx + y * dy;
		if (dot < 0.2 || d < 280.0 * t * (0.74 - (1.0 - dot) * 0.24)) continue;
		// clear enough in between: spots there with room, or a gap; a wall has neither
		float s = 1.0 - (1.0 - dot) * 0.7 + (depth > 1 ? Hops(c, j, b, b[0] - p[0], b[1] - p[1], depth - 1) : 0.0);
		if (s > best) best = s;
	}
	if (best <= 0.0 && end) best = float(depth) * 0.6;           // the path is over there anyway
	return best;
}

// how much of the next 0.45 s is free, going on in this direction after a landing (0 - 1)
float RunOn(int c, const float at[3], float yaw)
{
	float a[3], b[3];
	a = at; a[2] += 24.0;
	b = a;
	b[0] += Cosine(DegToRad(yaw)) * 125.0; b[1] += Sine(DegToRad(yaw)) * 125.0;
	TR_TraceHullFilter(a, b, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 40.0 }), MASK_PLAYERSOLID, Filter_World, c);
	return TR_DidHit() ? TR_GetFraction() : 1.0;
}

// one whole jump in his head, height and all
bool Fly(int c, const float p[3], const float v[3], const float to[3], float extra)
{
	// legs pulled up over something in the way, if it has to be
	g_FlyDuck = false;
	if (Flight(c, p, v, to, extra, 0.0)) return true;
	g_FlyDuck = true;
	return Flight(c, p, v, to, extra, DUCK_GAIN - 1.0);
}

bool Flight(int c, const float p[3], const float v[3], const float to[3], float extra, float legs)
{
	float a[3], b[3], at = RadToDeg(ArcTangent2(v[1], v[0])), sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), T = AirLeft(p[2], JUMP_V, to[2]) + extra;
	sp = (sp > MAXPRE ? MAXPRE : sp) + 12.0;
	a = p;
	for (float t = 0.0; t < T - 0.02; ) {
		float s = T - t < 0.1 ? T - t : 0.1, dx = to[0] - a[0], dy = to[1] - a[1], d = SquareRoot(dx * dx + dy * dy);
		t += s;
		if (d > 24.0) {
			float diff = Norm(RadToDeg(ArcTangent2(dy, dx)) - at), most = 215.0 * s;
			at += diff > most ? most : diff < -most ? -most : diff;
		}
		float go = d / (T - t + s);                       // he can take out some speed, not all of it
		go = go > sp ? sp : go < sp * 0.72 ? sp * 0.72 : go;
		b = a;
		b[0] += Cosine(DegToRad(at)) * go * s; b[1] += Sine(DegToRad(at)) * go * s;
		b[2] = p[2] + JUMP_V * t - 400.0 * t * t;
		if (T - t < 0.02) b[2] = to[2] + 3.0;
		float w = t > 0.11 && T - t > 0.12 ? 22.0 : 16.5, lo[3], hi[3];
		lo[0] = lo[1] = -w; hi[0] = hi[1] = w; lo[2] = 1.0; hi[2] = 70.0;
		if (legs > 0.0 && t > 0.15) { lo[2] += legs; hi[2] = 54.0 + legs; }
		TR_TraceHullFilter(a, b, lo, hi, MASK_PLAYERSOLID, Filter_World, c);
		if (TR_DidHit() && (T - t > 0.1 || TR_GetFraction() < 0.3)) { TR_GetEndPosition(g_FlyHit); return false; }
		a = b;
	}
	g_FlyEnd = at;
	return Flat(a, to) < 46.0 && NodeAt(a, 20.0, 30.0) >= 0;
}

// path left before it ends or a jump or ladder starts, in units
float RoomOn(int c, int at, const float p[3])
{
	float a[3], b[3], sum;
	a = p;
	for (int k = at + 1; k < g_PathN[c] && sum < 1500.0; k++) {
		if (g_PathWay[c][k] >= 0) break;
		NodePos(g_Path[c][k], b);
		sum += Flat(a, b);
		a = b;
	}
	return sum;
}

// the farthest point of the path, up to "reach" along it, that he can fly to in a straight line
int Ahead(int c, const float p[3], int at, float reach, float out[3])
{
	float a[3], b[3], from[3], to[3], sum;
	int best = -1, last = -1;
	int want[5], n;
	a = p;
	// five points spread over the reach, the farthest first
	for (int k = at + 1; k < g_PathN[c]; k++) {
		if (g_PathWay[c][k] >= 0) break;
		NodePos(g_Path[c][k], b);
		sum += Flat(a, b);
		a = b;
		last = k;
		if (sum >= reach) break;
	}
	if (last < 0) return -1;
	for (int i = 0; i < 5; i++) { int k = last - (last - at) * i / 5; if (k > at) want[n++] = k; }
	from = p;
	from[2] += 22.0;
	for (int i = 0; i < n; i++) {
		NodePos(g_Path[c][want[i]], b);
		to = b;
		to[2] += 24.0;
		TR_TraceHullFilter(from, to, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 45.0 }), MASK_PLAYERSOLID, Filter_World, c);
		if (!TR_DidHit()) { best = want[i]; out = b; break; }
	}
	return best;
}

void WalkTo(int c, const float p[3], const float v[3], const float t[3], float vel[3], int &buttons)
{
	float x = t[0] - p[0], y = t[1] - p[1], len = SquareRoot(x * x + y * y);
	if (len < 1.0) return;
	x /= len; y /= len;
	// take out the speed that goes sideways
	float along = v[0] * x + v[1] * y, sx = v[0] - x * along, sy = v[1] - y * along;
	float wx = x * 250.0 - sx * 1.5, wy = y * 250.0 - sy * 1.5, sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	if (sp > 150.0 && along < sp * 0.93) {
		// still flying the old way: if that ends at a wall, take that speed out first
		float a[3], b[3];
		a = p; a[2] += 20.0;
		b = a; b[0] += v[0] * 0.3; b[1] += v[1] * 0.3;
		TR_TraceHullFilter(a, b, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 45.0 }), MASK_PLAYERSOLID, Filter_World, c);
		if (TR_DidHit()) { wx = x * 200.0 - v[0]; wy = y * 200.0 - v[1]; }
	}
	float wl = SquareRoot(wx * wx + wy * wy);
	Look(c, RadToDeg(ArcTangent2(y, x)), 4.0, 540.0);
	if (wl > 1.0) Wish(c, wx / wl, wy / wl, 450.0, vel, buttons);
}

void Ladder(int c, int l, const float p[3], const float v[3], bool ground, bool ladder, float vel[3], int &buttons)
{
	int n = g_WX[l];
	float b[3], fx = g_LadBox[n][6], fy = g_LadBox[n][7], mx = (g_LadBox[n][0] + g_LadBox[n][3]) * 0.5, my = (g_LadBox[n][1] + g_LadBox[n][4]) * 0.5;
	NodePos(g_WB[l], b);
	float into = RadToDeg(ArcTangent2(-fy, -fx)), now = GetGameTime();
	int np = NodeAt(p);
	float inward = -((p[0] - mx) * fx + (p[1] - my) * fy);
	if (g_Left[c] && ground && !ladder && np >= 0 && g_Plat[np] == g_Plat[g_WB[l]] && (g_WT[l] != WAY_UP || inward > 1.0 || Flat(p, b) < 10.0)) { Result(c, true, "ladder"); return; }
	if (g_WT[l] == WAY_UP) {
		if (ladder) {
			g_Left[c] = true;
			// Fast climb like players do it (measured: 330 - 390 up, looking up 30 - 50 degrees, the view 55 - 65 degrees off
			// the ladder): W and one side key together. Just before the edge he looks level again, so he comes off with
			// 250 - 270 and lands 100 - 125 further. Turning to the front before the edge would take the speed out.
			if (g_Skill[c] >= 2) {
				// at these angles the two keys cancel out sideways; a little more or less brings him back to the middle
				float err = ((p[0] - mx) * fy - (p[1] - my) * fx) * 0.6, th;
				bool top = p[2] > b[2] - 48.0;
				// at this angle the two keys cancel out sideways, whatever the pitch
				err = err > 9.0 ? 9.0 : err < -9.0 ? -9.0 : err;
				th = RadToDeg(ArcTangent(1.0 / Cosine(DegToRad(g_Pitch[c])))) + 0.4;
				float sd = float(g_ClimbSide[c]);
				Look(c, Norm(into + th * sd - err), top ? 0.0 : g_Climb[c], 620.0, true);
				float turned = Norm(g_Yaw[c] - into) * sd;
				if (turned > 33.0 && turned < 78.0) { vel[0] = 450.0; vel[1] = 450.0 * sd; buttons |= IN_FORWARD | (sd > 0.0 ? IN_MOVERIGHT : IN_MOVELEFT); }
				else Wish(c, -fx, -fy, 450.0, vel, buttons);        // still turning: just into the ladder
			} else {
				Look(c, into, -60.0, 400.0, true);
				vel[0] = 450.0; buttons |= IN_FORWARD;
			}
			return;
		}
		if (g_Left[c]) {                      // off at the top, or fell
			if (ground && now - g_WayAt[c] > 0.5 && p[2] < b[2] - 60.0 && now - g_AirAt[c] > 0.3) { Result(c, false, "fell off"); return; }
			// he comes out with all that speed upwards: as much of it forward as there is floor to land on
			if (!ground) {
				float air = AirLeft(p[2], v[2], b[2]), most = air > 0.1 ? (g_Room[c] - inward + 16.0) / air : 230.0;
				if (inward < 20.0 && most < 120.0) most = 120.0;
				Burst(c, v, -fx, -fy, most > 275.0 ? 275.0 : most < 60.0 ? 60.0 : most, vel, buttons);
			} else WalkTo(c, p, v, b, vel, buttons);
			return;
		}
		// Onto it at a run, with a jump: that saves the first 50 units. Only somebody who stands beside it goes to the
		// middle first.
		float s[3];
		s[0] = mx + fx * 24.0; s[1] = my + fy * 24.0; s[2] = p[2];
		float lat = (p[0] - mx) * fy - (p[1] - my) * fx, side = FloatAbs(lat), front = -inward - 16.0, in0 = -(v[0] * fx + v[1] * fy);
		if (ground && side > 10.0 && side > front * 0.9) { WalkTo(c, p, v, s, vel, buttons); return; }
		Look(c, Norm(into + (front < 60.0 ? 38.0 * g_ClimbSide[c] : 0.0)), front < 60.0 ? -20.0 : -5.0, 480.0, true);
		float to[2], tl;
		to[0] = mx - p[0]; to[1] = my - p[1]; tl = SquareRoot(to[0] * to[0] + to[1] * to[1]);
		if (front > 12.0 && tl > 1.0) Wish(c, to[0] / tl - (v[0] * fy - v[1] * fx) * fy * 0.003, to[1] / tl + (v[0] * fy - v[1] * fx) * fx * 0.003, 450.0, vel, buttons);
		else Wish(c, -fx, -fy, 450.0, vel, buttons);
		if (ground && !g_JumpHeld[c] && in0 > 130.0 && front > 14.0 && front < in0 * 0.36 && FloatAbs(lat + (v[0] * fy - v[1] * fx) * front / in0) < 15.0) { buttons |= IN_JUMP; g_JumpHeld[c] = true; }
		else if (ground && now - g_StateAt[c] > 0.5 && Flat(p, s) < 14.0 && !g_JumpHeld[c]) { buttons |= IN_JUMP; }          // the ladder starts above the floor
		return;
	}
	// down: over the edge, turn to the ladder and slide
	if (ladder) {
		g_Left[c] = true;
		g_Yaw[c] = into; g_Pitch[c] = 85.0;
		vel[0] = 450.0; buttons |= IN_FORWARD;
		if (p[2] < b[2] + 70.0) { g_Yaw[c] = Norm(into + 180.0); vel[0] = 0.0; buttons = IN_JUMP; }
		return;
	}
	if (ground && !g_Left[c]) {
		float s[3];
		s[0] = mx + fx * 40.0; s[1] = my + fy * 40.0; s[2] = p[2];
		float side = FloatAbs((p[0] - mx) * fy - (p[1] - my) * fx);
		if (side > 8.0) { s[0] = mx - fx * 24.0; s[1] = my - fy * 24.0; WalkTo(c, p, v, s, vel, buttons); return; }
		Look(c, into, 40.0, 720.0);
		Wish(c, fx, fy, 70.0, vel, buttons);
		if (!GroundAt(c, p[0] + v[0] * g_Dt, p[1] + v[1] * g_Dt, p[2])) g_AirAt[c] = now;
		return;
	}
	if (!ground) {
		if (g_Left[c] && p[2] < b[2] + 95.0) return;                       // jumped off: just drop
		g_Yaw[c] = into; g_Pitch[c] = 40.0;
		if (p[2] < g_LadBox[n][5] - 5.0) Wish(c, -fx, -fy, 450.0, vel, buttons);
		if (now - g_AirAt[c] > 0.25) g_Left[c] = true;
	} else if (g_Left[c]) Result(c, false, "missed the ladder");
}

// a move learned from a player: along his path through the air
void FollowMove(int c, int l, const float p[3], const float v[3], float now, float vel[3], int &buttons)
{
	int q = g_WX[l], n = g_MovePts[q];
	float t = now - g_AirAt[c], f = (t + 0.22) / g_MoveTime[q] * (n - 1), u[3], b[3];
	NodePos(g_WB[l], b);
	if (f >= n - 1) u = b;
	else {
		int k = RoundToFloor(f);
		for (int i = 0; i < 3; i++) u[i] = g_MovePt[q][k * 3 + i] + (g_MovePt[q][k * 3 + 3 + i] - g_MovePt[q][k * 3 + i]) * (f - k);
	}
	// on a surf: into the slope with the side key, the view along the movement
	float dn[3], nm[3];
	dn = p; dn[2] -= 6.0;
	TR_TraceHullFilter(p, dn, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 54.0 }), MASK_PLAYERSOLID, Filter_World, c);
	if (TR_DidHit() && !TR_StartSolid()) {
		TR_GetPlaneNormal(null, nm);
		if (nm[2] > 0.05 && nm[2] < 0.7) { Ride(c, p, v, nm, vel, buttons); return; }
	}
	{ float go = Flat(p, u) / 0.22; AirMove(c, p, v, u[0], u[1], go * 0.97, go * 1.18 + 12.0, vel, buttons); }
	if (g_MoveTime[q] - t < 0.2) buttons |= IN_DUCK;
}

// ---------------------------------------------------------------------------
// thinking
// ---------------------------------------------------------------------------

bool Sees(int c, int e)
{
	float a[3], b[3];
	GetClientEyePosition(c, a); GetClientEyePosition(e, b);
	TR_TraceRayFilter(a, b, MASK_VISIBLE, RayType_EndPoint, Filter_World, c);
	return !TR_DidHit();
}

int FindEnemy(int c)
{
	int team = GetClientTeam(c), best;
	if (team == CS_TEAM_CT && g_Skill[c] >= 3) {
		// all of them on one; only somebody right next to him is taken along
		PickTarget();
		UseTeam(c);
		if (g_Target) {
			float a[3], b[3];
			GetClientAbsOrigin(c, a);
			GetClientAbsOrigin(g_Target, b);
			if (GetVectorDistance(a, b) > 350.0) for (int i = 1; i <= MaxClients; i++) if (i != g_Target && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_T) { GetClientAbsOrigin(i, b); if (GetVectorDistance(a, b) < (g_Enemy[c] == i ? 260.0 : 190.0)) return i; }
			return g_Target;
		}
	}
	float p[3], q[3], bd = FAR;
	GetClientAbsOrigin(c, p);
	for (int i = 1; i <= MaxClients; i++) {
		if (i == c || !IsClientInGame(i) || !IsPlayerAlive(i)) continue;
		int t = GetClientTeam(i);
		if (t == team || t < 2) continue;
		GetClientAbsOrigin(i, q);
		float d = GetVectorDistance(p, q);
		if (i == g_Enemy[c]) d = d * 0.62 - 40.0;               // no jumping from one to the other
		if (d < bd) { bd = d; best = i; }
	}
	return best;
}

void Think(int c, int &buttons, float vel[3])
{
	float now = GetGameTime(), p[3], q[3];
	GetClientAbsOrigin(c, p);
	bool busy = g_Way[c] >= 0 || !(GetEntityFlags(c) & FL_ONGROUND);
	int e = FindEnemy(c);
	g_Enemy[c] = e;
	bool chase = GetClientTeam(c) == CS_TEAM_CT;
	if (e && Sees(c, e)) g_SeenAt[c] = now;
	// how well he knows where you are: hard always, the others only while they see or hear you
	float memory = g_Skill[c] == 1 ? 1.5 : g_Skill[c] == 2 ? 4.0 : 999.0;
	if (e && (now - g_SeenAt[c] < memory || g_EnemyNode[c] < 0)) {
		GetClientAbsOrigin(e, q);
		int n = NodeAt(q, 20.0, 700.0);
		if (n >= 0) g_EnemyNode[c] = n;
		if (chase && n >= 0 && g_Skill[c] >= 2) {
			float ev[3], ahead[3], lead = GetVectorDistance(p, q) / 450.0;
			GetEntPropVector(e, Prop_Data, "m_vecAbsVelocity", ev);
			if (lead > 0.9) lead = 0.9;
			ahead = q;
			ahead[0] += ev[0] * lead; ahead[1] += ev[1] * lead;
			int m = NodeAt(ahead, 40.0, 300.0);
			if (m >= 0 && lead > 0.25 && FloatAbs(g_Z[m] - g_Z[n]) < 100.0) g_EnemyNode[c] = m;
		}
	}
	if (chase && e && g_Way[c] < 0 && GetEntityMoveType(c) != MOVETYPE_LADDER && (!busy || g_PathN[c] <= 0)) {
		// straight at him when he is close and nothing is between
		GetClientAbsOrigin(e, q);
		float ev[3];
		GetEntPropVector(e, Prop_Data, "m_vecAbsVelocity", ev);
		if (Flat(p, q) < 260.0 && FloatAbs(p[2] - q[2]) < 60.0) {
			float t = Flat(p, q) / 260.0, v[3];
			if (t > 0.4) t = 0.4;
			// in the air he cannot change much: go for where he comes down
			if (!(GetEntityFlags(e) & FL_ONGROUND)) { int fl = NodeAt(q, 20.0, 200.0); if (fl >= 0) { float down = AirLeft(q[2], ev[2], g_Z[fl]); if (down < 0.7 && down > t) t = down; } }
			q[0] += ev[0] * t; q[1] += ev[1] * t; q[2] = p[2];
			GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
			if (busy) {
				AirMove(c, p, v, q[0], q[1], 0.0, 420.0, vel, buttons);
				g_NextPlan[c] = now + 0.05;
				g_LostAt[c] = now;
				return;
			}
			float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
			if (g_Skill[c] >= 2 && sp > 215.0 && Flat(p, q) > 120.0) {
				float far[3];
				far = p;
				float f = sp * 0.73 / Flat(p, q);
				far[0] += (q[0] - p[0]) * f; far[1] += (q[1] - p[1]) * f;
				if (Fly(c, p, v, far, 0.0)) { g_PathN[c] = 0; g_HopTo[c] = -1; buttons |= IN_JUMP; AirMove(c, p, v, q[0], q[1], 0.0, 9999.0, vel, buttons); g_NextPlan[c] = now + 0.05; return; }
			}
			if (WalkLine(p, q)) { g_PathN[c] = 0; WalkTo(c, p, v, q, vel, buttons); g_NextPlan[c] = now + 0.1; return; }
		}
	}
	if (!chase && e && !busy && g_Skill[c] >= 3) {
		float v[3];
		GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
		if (g_GsLeft[c] <= 0 && !g_GsDown[c]) {
			if (g_FakeOn[c] > now ? FakeTwo(c, p, v, vel, buttons) : Juke(c, e, p, v, vel, buttons) || Fake(c, e, p, v, vel, buttons)) return;
		}
	}
	if (g_JobRun || now < g_NextPlan[c] || g_Way[c] >= 0 || GetEntityMoveType(c) == MOVETYPE_LADDER) return;
	int src;
	if (busy) {
		float v[3], land[3];
		GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
		int under = NodeAt(p, 20.0, 500.0);
		if (g_HopTo[c] >= 0) under = NodeAt(g_HopPos[c], 20.0, 40.0);
		if (under < 0) return;
		float t = AirLeft(p[2], v[2], g_Z[under]);
		land = p; land[0] += v[0] * t; land[1] += v[1] * t; land[2] = g_Z[under];
		src = g_HopTo[c] >= 0 ? under : NodeAt(land, 30.0, 120.0);
		if (src < 0) src = under;
	} else src = NodeAt(p, 20.0, 60.0);
	if (src < 0) { src = NodeAt(p, 60.0, 400.0); if (src < 0) return; }
	g_JobBot = c;
	{ float v[3]; GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v); g_JobV[0] = v[0] / 280.0; g_JobV[1] = v[1] / 280.0; }
	if (chase) {
		int goal = g_EnemyNode[c];
		// lost him: look where players usually are
		if (!e || (now - g_SeenAt[c] > memory && g_PathN[c] == 0)) { goal = GetRandomInt(0, g_N - 1); float top = -9.0; for (int k = 0; k < 40; k++) { int n = GetRandomInt(0, g_N - 1); float at[3]; NodePos(n, at); int b = BoxOf(at); float h = g_HideFor[b] / 60.0 + (g_Heat[n] > 0 ? 0.3 : 0.0) + GetURandomFloat() * 0.8; if (h > top) { top = h; goal = n; } } if (g_PathN[c] > 0) return; g_EnemyNode[c] = goal; }
		if (goal < 0) return;
		StartSearch(0, src, goal);
		if (e && e == g_Target && c != g_Hunter && g_Hunter && IsClientInGame(g_Hunter) && g_Skill[c] >= 3) { g_JobWide = true; g_JobFar = 7.5; GetClientAbsOrigin(g_Hunter, g_CrowdAt); GetClientAbsOrigin(e, g_CrowdTo); }
		g_NextPlan[c] = now + (e ? 0.3 : 1.0);
	} else if (e && g_EnemyNode[c] >= 0) {
		StartSearch(1, g_EnemyNode[c], -1);
		// all seekers count, not only the nearest
		for (int i = 1; i <= MaxClients; i++) if (i != e && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) == CS_TEAM_CT) {
			GetClientAbsOrigin(i, q);
			int m = NodeAt(q, 20.0, 700.0);
			if (m >= 0) { g_D[1][m] = 0.0; Push(m, 0.0); }
		}
		g_NextPlan[c] = now + 0.3;
	} else if (g_PathN[c] - g_At[c] < 20) {
		StartSearch(0, src, GetRandomInt(0, g_N - 1));
		g_NextPlan[c] = now + 1.0;
	}
}

// alone: one way after the other, the ones tried least first, hard ones he sometimes makes more often
// A place right at a wall or on a slope can be a hair inside it: the nearest one he fits in
void FreeAt(int c, float a[3])
{
	static float ox[9] = { 0.0, 1.0, -1.0, 0.0, 0.0, 4.0, -4.0, 0.0, 0.0 }, oy[9] = { 0.0, 0.0, 0.0, 1.0, -1.0, 0.0, 0.0, 4.0, -4.0 };
	float b[3];
	for (int z = 0; z < 8; z++) for (int k = 0; k < 9; k++) {
		b = a; b[0] += ox[k]; b[1] += oy[k]; b[2] += z * 3.0;
		TR_TraceHullFilter(b, b, view_as<float>({ -16.1, -16.1, 0.0 }), view_as<float>({ 16.1, 16.1, 72.0 }), MASK_PLAYERSOLID, Filter_World, c);
		if (!TR_DidHit() && !TR_StartSolid()) { a = b; return; }
	}
}

void Practise(int c)
{
	if (g_TcStage == 3 && c == Student()) { TeachShow(c); return; }
	if (g_Way[c] >= 0 || !(GetEntityFlags(c) & FL_ONGROUND) && GetEntityMoveType(c) != MOVETYPE_LADDER && g_PracticeWay >= 0 && GetGameTime() - g_StateAt[c] < 1.0) return;
	int best = g_OnlyWay;
	if (g_TcStage == 2) { best = TeachNext(); if (best < 0) { TeachRun(); return; } }
	if (best < 0 || best >= g_L) {
		float bs = -FAR;
		bool surf = g_OnlyWay == -2 || GetURandomFloat() < 0.35;          // a third of the time: surfing
		for (int k = 0; k < (surf ? 400 : 90); k++) {
			int l = surf && g_TkN ? g_TkWay[GetRandomInt(0, g_TkN - 1)] : GetRandomInt(0, g_L - 1);
			if (l < 0 || (surf && (g_WT[l] != WAY_MOVE || g_TakeOf[g_WX[l]] < 0 || !g_TkSurf[g_TakeOf[g_WX[l]]]))) continue;
			int n = WayTries(l);
			// what there is to win: often used by players, long, and he still misses it - but not the hopeless ones
			float r = WayRate(l), use = g_WT[l] == WAY_MOVE ? (g_MoveUsed[g_WX[l]] > 6 ? 6.0 : float(g_MoveUsed[g_WX[l]])) : 1.0;
			float s = (1.05 - r) * (1.0 + use * 0.35 + (g_WV[l] > 250.0 ? 0.6 : 0.0)) * (r < 0.12 && n > 15 ? 0.12 : 1.0) * (g_WT[l] == WAY_MOVE && g_WV[l] > 262.0 && g_TakeOf[g_WX[l]] < 0 ? 0.15 : 1.0) + 1.6 / SquareRoot(n + 1.0) + GetURandomFloat() * 0.3;
			if (g_WT[l] == WAY_MOVE && g_TakeOf[g_WX[l]] >= 0 && g_Try[l][0] < 3) s += 2.0;
			if (surf) s = GetURandomFloat() * (r > 0.85 ? 0.75 : g_Try[l][0] > 60 && g_Ok[l][0] == 0 ? 0.55 : 1.0);          // each its turn
			if (g_WT[l] == WAY_JUMP && g_WV[l] > 300.0) s *= 0.5;
			if (g_Z[g_WB[l]] - g_Z[g_WA[l]] < -430.0 || g_Info[g_WA[l]] & (1 << 21)) continue;     // deadly, or no room to stand at the start
			if (s > bs) { bs = s; best = l; }
		}
	}
	if (best < 0) return;
	float a[3], stop[3], ang[3];
	NodePos(g_WA[best], a);
	a[2] += 1.0;
	g_PracticeWay = best;
	SetEntProp(c, Prop_Send, "m_CollisionGroup", 2);          // the others practising are not in the way
	SetEntProp(c, Prop_Send, "m_bDucked", 0);
	SetEntProp(c, Prop_Send, "m_bDucking", 0);
	SetEntPropFloat(c, Prop_Send, "m_flDuckAmount", 0.0);
	SetEntityFlags(c, GetEntityFlags(c) & ~FL_DUCKING);
	g_Turn[c] = 0.0;
	TeleportEntity(c, a, ang, stop);
	g_WasAir[c] = false;
	// from the start of the run-up, like he would arrive there
	StartWay(c, best);
	if (g_State[c] == ST_RUNUP) { a = g_Run[c]; a[2] = g_Run[c][2] + 1.0; int n = NodeAt(a); if (n >= 0) a[2] = g_Z[n] + 1.0; TeleportEntity(c, a, NULL_VECTOR, stop); SetState(c, ST_GO); }
	if (g_TkOn[c]) { a = g_TkFrom[c]; int n = NodeAt(a); if (n >= 0) a[2] = g_Z[n] + 2.0; FreeAt(c, a); TeleportEntity(c, a, NULL_VECTOR, stop); }
	g_StuckAt[c] = GetGameTime();
	g_WaitTill[c] = GetGameTime() + 0.3;
	g_StuckPos[c] = a;
}

// Somewhere the map file does not know, or no way out: shake loose, and after a while back to the nearest spot.
float EnemyDist(int c, const float p[3]) { float q[3]; if (!IsClientInGame(g_Enemy[c])) return -1.0; GetClientAbsOrigin(g_Enemy[c], q); return GetVectorDistance(p, q); }

bool Lost(int c, int &buttons, float vel[3])
{
	float p[3], now = GetGameTime(), q[3];
	GetClientAbsOrigin(c, p);
	int here = NodeAt(p, 20.0, 60.0);
	if (g_cvDebug.IntValue) {
		// tests: where he stops or turns round all of a sudden, and what he was doing
		static float ta[MAXPLAYERS + 1], tv[MAXPLAYERS + 1][2];
		if (now - ta[c] > 0.36) {
			float v[3];
			GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
			float s0 = SquareRoot(tv[c][0] * tv[c][0] + tv[c][1] * tv[c][1]), s1 = SquareRoot(v[0] * v[0] + v[1] * v[1]);
			if (now - ta[c] < 0.5 && s0 > 200.0 && GetEntityMoveType(c) != MOVETYPE_LADDER && (s1 < 70.0 || (v[0] * tv[c][0] + v[1] * tv[c][1]) / (s0 * s1) < -0.35))
				LogToFileEx("addons/sourcemod/logs/kt_bot.log", "%s team %d at %.0f %.0f %.0f way %d type %d st %d hop %d path %d/%d head %.2f planned %.2f ago enemy %.0f ground %d", s1 < 70.0 ? "STOP" : "BACK", GetClientTeam(c), p[0], p[1], p[2], g_Way[c], g_Way[c] >= 0 ? g_WT[g_Way[c]] : -1, g_State[c], g_HopTo[c], g_At[c], g_PathN[c], g_PathHead[c], now - g_PathAt[c], g_Enemy[c] ? EnemyDist(c, p) : -1.0, !!(GetEntityFlags(c) & FL_ONGROUND));
			ta[c] = now; tv[c][0] = v[0]; tv[c][1] = v[1];
		}
		static float at[MAXPLAYERS + 1], was[MAXPLAYERS + 1][3];
		if (now - at[c] > 1.2) {
			if (now - at[c] < 2.0 && GetVectorDistance(p, was[c]) < 60.0) {
				float n1[3], g[3];
				int k = g_At[c] + 1 < g_PathN[c] ? g_At[c] + 1 : g_At[c];
				if (g_PathN[c] > 0) { NodePos(g_Path[c][k], n1); NodePos(g_Path[c][g_PathN[c] - 1], g); }
				LogToFileEx("addons/sourcemod/logs/kt_bot.log", "STILL team %d at %.0f %.0f %.0f node %d st %d way %d path %d/%d next %.0f %.0f %.0f nextway %d goal %.0f %.0f %.0f job %d plan %.1f enemy %d see %.1f why %s", GetClientTeam(c), p[0], p[1], p[2], here, g_State[c], g_Way[c], g_At[c], g_PathN[c],
					n1[0], n1[1], n1[2], g_PathN[c] > 0 ? g_PathWay[c][k] : -9, g[0], g[1], g[2], g_JobRun, g_NextPlan[c] - now, g_EnemyNode[c], now - g_SeenAt[c], g_Why[c]);
			}
			at[c] = now; was[c] = p;
		}
	}
	// a hider may stand still where he is safe; not knowing where he is is another matter
	bool fine = GetVectorDistance(p, g_LostPos[c]) > 48.0 || g_LostAt[c] > now || (here >= 0 && (!g_Enemy[c] || GetClientTeam(c) == CS_TEAM_T));
	if (fine) { g_LostAt[c] = now; g_LostPos[c] = p; return false; }
	float t = now - g_LostAt[c];
	if (t < (here < 0 ? 0.6 : 2.5)) return false;
	g_PathN[c] = 0;
	g_Way[c] = -1;
	if (t < (here < 0 ? 2.2 : 6.0)) {
		float a = RoundToFloor(t * 2.0) * 2.4;
		g_Yaw[c] = Norm(RadToDeg(a));
		Wish(c, Cosine(a), Sine(a), 450.0, vel, buttons);
		if (t - RoundToFloor(t) < 0.3) buttons |= IN_JUMP; else buttons &= ~IN_JUMP;
		if (t - RoundToFloor(t) > 0.1 && t - RoundToFloor(t) < 0.6) buttons |= IN_DUCK;
		return true;
	}
	int best = -1;
	float bd = FAR;
	for (int n = 0; n < g_N; n++) {
		if (g_Info[n] & (1 << 21)) continue;
		NodePos(n, q);
		float d = GetVectorDistance(p, q);
		if (d < bd) { bd = d; best = n; }
	}
	if (best >= 0) {
		if (g_cvDebug.IntValue) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "lost at %.0f %.0f %.0f, put back %.0f away", p[0], p[1], p[2], bd);
		NodePos(best, q);
		q[2] += 1.0;
		float stop[3];
		TeleportEntity(c, q, NULL_VECTOR, stop);
	}
	g_LostAt[c] = now;
	g_NextPlan[c] = 0.0;
	return false;
}

bool Foe(int c)
{
	int t = GetClientTeam(c);
	for (int i = 1; i <= MaxClients; i++) if (i != c && IsClientInGame(i) && IsPlayerAlive(i) && GetClientTeam(i) >= 2 && GetClientTeam(i) != t) return true;
	return false;
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (!g_Bot[client] || !g_Ready || !IsPlayerAlive(client)) return Plugin_Continue;
	buttons = 0;
	impulse = 0;
	vel[0] = vel[1] = vel[2] = 0.0;
	if (GetEntityMoveType(client) == MOVETYPE_NONE || HuntStill(client)) {
		angles[0] = 0.0; angles[1] = g_Yaw[client];
		g_LostAt[client] = GetGameTime();
		return Plugin_Changed;                                 // hide time
	}
	if (GetEntityMoveType(client) == MOVETYPE_WALK && GetGameTime() > g_WaitTill[client]) {
		float bp[3], bv[3];
		GetClientAbsOrigin(client, bp); GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", bv);
		Bump(client, bp, bv);
	} else g_WasV[client][0] = g_WasV[client][1] = 0.0;
	bool rest, lost, planned = PlanFor(client) && (g_PlHold[client] || !(lost = Lost(client, buttons, vel))) && PlanRun(client, buttons, vel);
	if (!g_Practice[client]) PlanCount(client, planned);
	if (planned) { }
	else if (g_Practice[client]) Practise(client);
	else if (PlanFor(client) && !Foe(client)) rest = true;     // nobody to chase or flee from: wait, the route search over the whole map costs milliseconds
	else if (!lost && !Lost(client, buttons, vel)) Think(client, buttons, vel);
	if (!planned && !rest && vel[0] == 0.0 && vel[1] == 0.0) MoveBot(client, buttons, vel);
	int e = g_Enemy[client];
	if (!g_Practice[client] && e && IsClientInGame(e) && IsPlayerAlive(e) && GetClientTeam(client) == CS_TEAM_CT) Stab(client, e, buttons, vel);
	if (!planned) { Avoid(client, vel, buttons); LetGo(client, vel, buttons); }
	if (g_cvDebug.IntValue) SurfWatch(client);
	// jump needs a fresh press
	if (buttons & IN_JUMP && GetEntProp(client, Prop_Data, "m_nWaterLevel") < 2) { if (g_JumpHeld[client]) buttons &= ~IN_JUMP; else g_JumpHeld[client] = true; }
	else if (!(buttons & IN_JUMP)) g_JumpHeld[client] = false;
	if (g_Gs && !g_Gs2) KGs_Run(client, buttons);
	angles[0] = g_Pitch[client];
	angles[1] = g_Yaw[client];
	angles[2] = 0.0;
	// the command alone does not turn a bot's eyes: whoever watches him would see one fixed direction
	TeleportEntity(client, NULL_VECTOR, angles, NULL_VECTOR);
	return Plugin_Changed;
}

// the point of a body (feet at o) nearest to an eye, a little inside; returns how far it is
float BodyPoint(const float eye[3], const float o[3], float tall, float out[3])
{
	for (int i = 0; i < 3; i++) {
		float lo = i < 2 ? o[i] - 13.0 : o[2] + 4.0, hi = i < 2 ? o[i] + 13.0 : o[2] + tall - 6.0;
		out[i] = eye[i] < lo ? lo : eye[i] > hi ? hi : eye[i];
	}
	return GetVectorDistance(eye, out);
}

void Stab(int c, int e, int &buttons, float vel[3])
{
	float a[3], b[3], d[3], now = GetGameTime();
	GetClientEyePosition(c, a);
	// the nearest point of his body, now and a moment later
	float v[3], ev[3], o[3], tall = GetClientButtons(e) & IN_DUCK || GetEntityFlags(e) & FL_DUCKING ? 54.0 : 72.0;
	GetClientAbsOrigin(e, o);
	GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
	GetEntPropVector(e, Prop_Data, "m_vecAbsVelocity", ev);
	float dist = BodyPoint(a, o, tall, b), a2[3], o2[3], b2[3];
	if (dist > 130.0 || !Sees(c, e)) return;
	for (int i = 0; i < 3; i++) { a2[i] = a[i] + v[i] * 0.047; o2[i] = o[i] + ev[i] * 0.047; }
	float soon = BodyPoint(a2, o2, tall, b2);
	SubtractVectors(b, a, d);
	float flat = SquareRoot(d[0] * d[0] + d[1] * d[1]);
	// aim at him without changing where he goes
	float ang = DegToRad(g_Yaw[c]), wx = vel[0] * Cosine(ang) + vel[1] * Sine(ang), wy = vel[0] * Sine(ang) - vel[1] * Cosine(ang), len = SquareRoot(wx * wx + wy * wy);
	float yaw = RadToDeg(ArcTangent2(d[1], d[0])), pitch = -RadToDeg(ArcTangent2(d[2], flat));
	Look(c, yaw, pitch, g_Skill[c] == 1 ? 300.0 : g_Skill[c] == 2 ? 600.0 : dist < 80.0 ? 1600.0 : 1000.0, true);
	if (len > 1.0) {
		buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
		Wish(c, wx / len, wy / len, len, vel, buttons);
	}
	// a stab reaches 48 from the eyes. Not at the very first moment if he gets still closer, not too late either
	float off = FloatAbs(Norm(yaw - g_Yaw[c])) + FloatAbs(pitch - g_Pitch[c]) * 0.7;
	int bin = (FloatAbs(ev[0] * d[1] - ev[1] * d[0]) / (flat + 1.0) > 120.0 ? 1 : 0) + (GetEntityFlags(e) & FL_ONGROUND ? 0 : 2);
	// a knife that is not ready yet is no missed stab
	int knife = GetEntPropEnt(c, Prop_Send, "m_hActiveWeapon");
	if (knife > 0 && GetEntPropFloat(knife, Prop_Send, "m_flNextSecondaryAttack") > now) return;
	if (dist < g_Reach[bin] && off < (dist < 25.0 ? 20.0 : 9.0) && (soon > dist - 3.0 || dist < 34.0) && now > g_StabAt[c]) {
		buttons |= IN_ATTACK2;
		g_StabAt[c] = now + (g_Skill[c] == 1 ? 1.6 : 1.02);
		g_StabN++;
		g_StBin[c] = bin; g_StAt[c] = now;
	}
}

// ---------------------------------------------------------------------------
// learning from players
// ---------------------------------------------------------------------------

public void OnPlayerRunCmdPost(int client, int buttons, int impulse, const float vel[3], const float angles[3], int weapon, int subtype, int cmdnum, int tickcount, int seed, const int mouse[2])
{
	if (!g_Ready || g_Bot[client] || !g_cvLearn.BoolValue || IsFakeClient(client)) return;
	MoveType mt = GetEntityMoveType(client);
	if (!IsPlayerAlive(client) || (mt != MOVETYPE_WALK && mt != MOVETYPE_LADDER)) { g_PGround[client] = -1; g_PAir[client] = false; g_POff[client] = true; g_TN[client] = 0; g_TLadder[client] = false; return; }
	float p[3], v[3];
	GetClientAbsOrigin(client, p);
	GetEntPropVector(client, Prop_Data, "m_vecAbsVelocity", v);
	if (buttons || mouse[0] || mouse[1]) g_PMoved[client] = GetGameTime();
	Watch(client, p, v, !!(GetEntityFlags(client) & FL_ONGROUND), mt == MOVETYPE_LADDER, GetGameTime(), false, angles[1], (buttons & IN_FORWARD ? 1 : 0) | (buttons & IN_BACK ? 2 : 0) | (buttons & IN_MOVELEFT ? 4 : 0) | (buttons & IN_MOVERIGHT ? 8 : 0) | (buttons & IN_JUMP ? 16 : 0) | (buttons & IN_DUCK ? 32 : 0));
}

// One command of a player: live, or out of a recording ("study": what was learned live already is not counted twice)
void Watch(int client, const float p[3], const float v[3], bool ground, bool ladder, float now, bool study, float yaw, int keys)
{
	if (ladder || GetVectorDistance(p, g_PLast[client]) > 60.0) g_RgN[client] = 0; else RingPut(client, p, yaw, keys, ground);
	// teleports and checkpoints are no moves
	if (GetVectorDistance(p, g_PLast[client]) > 60.0) { g_PGround[client] = -1; g_PAir[client] = false; g_TN[client] = 0; g_TLadder[client] = false; }
	g_PLast[client] = p;
	if (ladder) { g_PGround[client] = -1; g_PAir[client] = false; g_POff[client] = true; Trail(client, p, v, false, true, now, -1); return; }
	if (ground) g_POff[client] = false;
	else if (g_POff[client]) return;                      // came off a ladder: that is not a jump from the floor
	if (ground) {
		int landed = -1;
		if (g_PAir[client]) { g_PAir[client] = false; landed = Landed(client, p, now, study); if (landed >= 0) KeepTake(client, landed); }
		if (!study || !g_StTakes) Trail(client, p, v, true, false, now, landed);
		if (++g_PCount[client] % 8 == 0) {
			int n = NodeAt(p);
			if (n >= 0 && (GetVectorLength(v) > 100.0) && g_Heat[n] < 100000 && !study) { g_Heat[n]++; g_Dirty = true; }
			g_PGround[client] = n;
		}
		g_PTake[client] = p; g_PVel[client] = v;
		return;
	}
	if (!g_PAir[client]) {
		g_PAir[client] = true;
		g_PAt[client] = now;
		g_PN[client] = 1; g_PSkip[client] = 0; g_PStep[client] = 1; g_PBad[client] = false;
		for (int k = 0; k < 3; k++) g_PPts[client][k] = g_PTake[client][k];
		float z = v[2];
		if (z > 150.0) { g_PVel[client] = v; }
		else g_PVel[client][2] = 0.0;
		return;
	}
	if (++g_PSkip[client] * g_Dt < 0.05 * g_PStep[client]) return;
	g_PSkip[client] = 0;
	int n = g_PN[client];
	if (n >= MOVE_PTS) {                   // longer than fits: every second point
		for (int k = 1; k < MOVE_PTS / 2; k++) for (int i = 0; i < 3; i++) g_PPts[client][k * 3 + i] = g_PPts[client][k * 6 + i];
		g_PStep[client] *= 2;              // and from now on half as often: still the same time between them
		n = MOVE_PTS / 2;
	}
	for (int i = 0; i < 3; i++) g_PPts[client][n * 3 + i] = p[i];
	g_PN[client] = n + 1;
}

// the way it was; -1 = no jump worth a way
int Landed(int c, const float p[3], float now, bool study)
{
	float t = now - g_PAt[c];
	if (t < 0.3 || g_PBad[c]) return -1;
	int a = NodeAt(g_PTake[c]), b = NodeAt(p);
	if (a < 0 || b < 0 || a == b || g_PN[c] < 4) return -1;
	float dz = g_Z[b] - g_Z[a];
	if (dz < -430.0 || dz > 66.0) return -1;
	bool same = g_Plat[a] == g_Plat[b];
	float dist = Flat(g_PTake[c], p);
	// hopping around on one floor is no way of its own
	if (same) { float x[3], y[3]; NodePos(a, x); NodePos(b, y); if (WalkLine(x, y) || dist < 100.0) return -1; }
	g_Seen++;
	g_Dirty = true;
	float sp = SquareRoot(g_PVel[c][0] * g_PVel[c][0] + g_PVel[c][1] * g_PVel[c][1]);
	// known already?
	float pa[3], pb[3];
	NodePos(a, pa); NodePos(b, pb);
	for (int l = g_BaseL; l < g_L; l++) {
		float qa[3], qb[3];
		NodePos(g_WA[l], qa);
		if (FloatAbs(qa[0] - pa[0]) > 40.0 || FloatAbs(qa[1] - pa[1]) > 40.0 || FloatAbs(qa[2] - pa[2]) > 20.0) continue;
		NodePos(g_WB[l], qb);
		if (FloatAbs(qb[0] - pb[0]) > 56.0 || FloatAbs(qb[1] - pb[1]) > 56.0 || FloatAbs(qb[2] - pb[2]) > 20.0) continue;
		int q = g_WX[l];
		if (!study) g_MoveUsed[q]++;
		// a slower run-up to the same place is easier to copy
		if (sp < g_WV[l] - 15.0 && !WayOks(l)) { StoreMove(q, c, t); g_WV[l] = sp; }
		return l;
	}
	int l, q;
	if (g_L >= MAXL || g_MoveN >= MAXMOVES) {
		// full: the one that is worth least makes room, so learning never stops
		float worst = FAR;
		l = -1;
		for (int k = g_BaseL; k < g_L; k++) {
			float w = g_MoveUsed[g_WX[k]] + WayOks(k) * 3.0 - WayTries(k) * 1.0;
			if (w < worst && !InUse(k)) { worst = w; l = k; }
		}
		if (l < 0) return -1;
		q = g_WX[l];
		if (g_TakeOf[q] >= 0) { g_TkWay[g_TakeOf[q]] = -1; g_TakeOf[q] = -1; }
		Unlink(l);
	} else { l = g_L++; q = g_MoveN++; }
	g_MoveUsed[q] = 1;
	StoreMove(q, c, t);
	SetWay(l, a, b, WAY_MOVE, q, sp);
	return l;
}

bool InUse(int l)
{
	if (g_JobRun) return true;
	for (int i = 1; i <= MaxClients; i++) if (g_Bot[i]) {
		if (g_Way[i] == l) return true;
		for (int k = 0; k < g_PathN[i]; k++) if (g_PathWay[i][k] == l) return true;
	}
	return false;
}

void Unlink(int l)
{
	int a = g_WA[l];
	if (g_FirstWay[a] == l) { g_FirstWay[a] = g_WNext[l]; return; }
	for (int k = g_FirstWay[a]; k != -1; k = g_WNext[k]) if (g_WNext[k] == l) { g_WNext[k] = g_WNext[l]; return; }
}

void StoreMove(int q, int c, float t)
{
	g_MovePts[q] = g_PN[c];
	g_MoveTime[q] = t;
	g_MoveVel[q] = g_PVel[c];
	for (int k = 0; k < g_PN[c] * 3; k++) g_MovePt[q][k] = g_PPts[c][k];
}

// ---------------------------------------------------------------------------
// Watch page (kaytos.xyz)
// ---------------------------------------------------------------------------

public void OnDb(Database db, const char[] error, any data)
{
	if (db == null) { LogError("Watch page: no database (%s)", error); return; }
	g_Db = db;
	g_Db.SetCharset("utf8mb4");
	g_Db.Query(Q_Done, "CREATE TABLE IF NOT EXISTS cg_bot_feed (id TINYINT UNSIGNED NOT NULL PRIMARY KEY, updated INT UNSIGNED NOT NULL DEFAULT 0, map VARCHAR(64) NOT NULL DEFAULT '', data MEDIUMTEXT NOT NULL) DEFAULT CHARSET=utf8mb4");
}

public void Q_Done(Database db, DBResultSet rs, const char[] error, any data) { if (error[0]) LogError("Watch page: %s", error); }

public Action Timer_Watched(Handle t)
{
	if (g_Db != null && Awake()) g_Db.Query(Q_Watched, "SELECT UNIX_TIMESTAMP() - updated FROM cg_bot_feed WHERE id = 0", _, DBPrio_Low);
	return Plugin_Continue;
}

public void Q_Watched(Database db, DBResultSet rs, const char[] error, any data)
{
	if (rs != null && rs.FetchRow() && rs.FetchInt(0) < 20) g_Watched = GetTime();
}

bool Watched() { return g_Db != null && GetTime() - g_Watched < 6 && !Blocked(); }

void FeedSample()
{
	float now = GetGameTime();
	if (now >= g_FeedLast && now - g_FeedLast < 0.031) return;
	g_FeedLast = now;
	if (!Watched()) return;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || !IsPlayerAlive(i) || GetClientTeam(i) < 2) continue;
		float o[3], a[3];
		GetClientAbsOrigin(i, o);
		GetClientEyeAngles(i, a);
		int f = GetEntityFlags(i), n = g_FeedHead[i];
		g_FeedS[i][n][0] = now;
		for (int k = 0; k < 3; k++) g_FeedS[i][n][1 + k] = o[k];
		g_FeedS[i][n][4] = a[0]; g_FeedS[i][n][5] = a[1];
		g_FeedS[i][n][6] = float((f & FL_DUCKING ? 1 : 0) | (f & FL_ONGROUND ? 2 : 0));
		g_FeedHead[i] = (n + 1) % FEED_MAX;
		if (g_FeedN[i] < FEED_MAX) g_FeedN[i]++;
	}
}

public Action Timer_Feed(Handle t)
{
	if (!Watched()) return Plugin_Continue;
	float now = GetGameTime();
	int tried, good, tries, oks, row = 1;
	for (int l = 0; l < g_L; l++) { int n = WayTries(l); if (!n) continue; tried++; tries += n; oks += WayOks(l); if (WayRate(l) > 0.75) good++; }
	bool humans = Humans() > 0;
	static char q[9000], name[72], esc[150];
	char head[160];
	FormatEx(head, sizeof(head), "b1|%d|%d|%d|%d|%d|%d|%d|%d|%d|%d", RoundToFloor(now * 1000.0), humans ? 2 : g_Self ? 1 : 0, g_L, tried, good, g_MoveN, g_Seen, tries, oks, g_Caught);
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || IsClientSourceTV(i) || GetClientTeam(i) < 2) continue;
		GetClientName(i, name, sizeof(name));
		for (int k = 0; name[k]; k++) if (name[k] == '|' || name[k] == ';' || name[k] == '\n') name[k] = ' ';
		g_Db.Escape(name, esc, sizeof(esc));
		int l = g_Bot[i] ? g_Way[i] : -1;
		float b[3];
		if (l >= 0) NodePos(g_WB[l], b);
		int n = FormatEx(q, sizeof(q), "REPLACE INTO cg_bot_feed (id, updated, map, data) VALUES (%d, UNIX_TIMESTAMP(), '%s', '%s\nP|%d|%s|%d|%d|%d|%d|%d|%d|%d|%d,%d,%d|", row++, g_Map, head,
			GetClientUserId(i), esc, GetClientTeam(i) == CS_TEAM_T ? 1 : 2, IsPlayerAlive(i), g_Bot[i], l >= 0 ? g_WT[l] : -1, l >= 0 ? RoundFloat(g_WV[l]) : 0, l >= 0 ? WayTries(l) : 0, l >= 0 ? WayOks(l) : 0,
			RoundFloat(b[0]), RoundFloat(b[1]), RoundFloat(b[2]));
		for (int j = 0; j < g_FeedN[i] && n < sizeof(q) - 90; j++) {
			int k = (g_FeedHead[i] - g_FeedN[i] + j + FEED_MAX) % FEED_MAX;
			if (g_FeedS[i][k][0] > now || now - g_FeedS[i][k][0] > 2.0) continue;
			n += FormatEx(q[n], sizeof(q) - n, "%d,%d,%d,%d,%d,%d,%d;", RoundFloat(g_FeedS[i][k][0] * 1000.0), RoundFloat(g_FeedS[i][k][1] * 10.0), RoundFloat(g_FeedS[i][k][2] * 10.0),
				RoundFloat(g_FeedS[i][k][3] * 10.0), RoundFloat(g_FeedS[i][k][4] * 10.0), RoundFloat(g_FeedS[i][k][5] * 10.0), RoundFloat(g_FeedS[i][k][6]));
		}
		StrCat(q, sizeof(q), "')");
		g_Db.Query(Q_Done, q, _, DBPrio_Low);
	}
	if (row == 1) {
		FormatEx(q, sizeof(q), "REPLACE INTO cg_bot_feed (id, updated, map, data) VALUES (1, UNIX_TIMESTAMP(), '%s', '%s')", g_Map, head);
		g_Db.Query(Q_Done, q, _, DBPrio_Low);
	}
	return Plugin_Continue;
}
