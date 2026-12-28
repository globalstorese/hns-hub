// ---------------------------------------------------------------------------
// !teach: a player shows a run, a bot does it after him until it can. Every jump, ladder and surf of the run is kept
// command by command (kaytos_bot_takes), the run itself as a route the bots like to take. Part of kaytos_bot.sp.
// ---------------------------------------------------------------------------

#define TEACH_WAYS 60
#define TEACH_NODES 900
int g_TcStage, g_TcN, g_TcWay[TEACH_WAYS], g_TcTry[TEACH_WAYS], g_TcGood[TEACH_WAYS], g_TcDoing;       // stage 1 he shows, 2 jump by jump, 3 the whole run
int g_TcNodes, g_TcNode[TEACH_NODES], g_TcBy[TEACH_NODES];              // the run: spots, and the way each is reached by (-1 on foot, -2 after a gap)
int g_TcAt, g_TcTo, g_TcAgain, g_TcMissed;

char g_TcName[32];
float g_TcSince;                       // this stage began
// what is being shown right now, and the lessons that wait
#define LESSONS 8
int g_NwWho, g_NwNodes, g_NwNode[TEACH_NODES], g_NwBy[TEACH_NODES];
float g_NwFrom;
int g_QN, g_QNodes[LESSONS], g_QNode[LESSONS][TEACH_NODES], g_QBy[LESSONS][TEACH_NODES];
char g_QName[LESSONS][32];

bool Teaching(int c) { return c > 0 && c == g_NwWho; }

void TeachPut(int c, int node, int way, bool first)
{
	if (!Teaching(c) || g_NwNodes >= TEACH_NODES) return;
	if (g_NwNodes && g_NwNode[g_NwNodes - 1] == node) return;
	g_NwNode[g_NwNodes] = node;
	g_NwBy[g_NwNodes++] = first && g_NwNodes ? -2 : way;
}

void TeachOff() { g_TcStage = 0; g_TcN = g_TcNodes = 0; g_TcDoing = -1; }

public Action Cmd_Teach(int c, int args)
{
	if (!c) return Plugin_Handled;
	char a[8];
	GetCmdArg(1, a, sizeof(a));
	if (!g_Ready) { ReplyToCommand(c, " \x04[KAYTOS]\x01 The bots do not know this map yet. They play on queue_brick-world5."); return Plugin_Handled; }
	if (Blocked()) { ReplyToCommand(c, " \x04[KAYTOS]\x01 No bots during a match."); return Plugin_Handled; }
	if (StrEqual(a, "stop", false) || StrEqual(a, "off", false)) {
		if (g_TcStage || g_QN || g_NwWho) PrintToChatAll(" \x04[KAYTOS]\x01 Lessons stopped. What they learned so far stays.");
		TeachOff(); g_QN = 0; g_NwWho = 0;
		return Plugin_Handled;
	}
	if (Teaching(c)) { TeachDone(); return Plugin_Handled; }
	if (g_NwWho && IsClientInGame(g_NwWho)) { ReplyToCommand(c, " \x04[KAYTOS]\x01 \x03%N\x01 is showing something right now.", g_NwWho); return Plugin_Handled; }
	if (!IsPlayerAlive(c)) { ReplyToCommand(c, " \x04[KAYTOS]\x01 You have to be alive for that."); return Plugin_Handled; }
	if (g_QN >= LESSONS) { ReplyToCommand(c, " \x04[KAYTOS]\x01 They still have %d lessons to practise. Wait a bit.", g_QN); return Plugin_Handled; }
	TrailEnd(c);
	g_RgN[c] = 0;
	g_NwWho = c; g_NwNodes = 0; g_NwFrom = GetGameTime();
	PrintToChat(c, " \x04[KAYTOS]\x01 Watching you. Do your run, then write \x03!teach\x01 again. One minute at most.");
	return Plugin_Handled;
}

void TeachDone()
{
	int c = g_NwWho;
	bool here = c > 0 && IsClientInGame(c);
	if (here) TrailEnd(c);
	if (g_NwNodes < 8) { if (here) PrintToChat(c, " \x04[KAYTOS]\x01 That was too short. Write \x03!teach\x01 and try again."); g_NwWho = 0; return; }
	// where he ran: the bots like to go there from now on
	for (int k = 1; k < g_NwNodes; k++) if (g_NwBy[k] == -1) for (int q = 0; q < 8; q++) FlowLine(g_NwNode[k - 1], g_NwNode[k]);
	int ways, copies;
	for (int k = 0; k < g_NwNodes; k++) if (g_NwBy[k] >= 0) { ways++; if (g_WT[g_NwBy[k]] == WAY_MOVE && g_TakeOf[g_WX[g_NwBy[k]]] >= 0) copies++; }
	if (g_QN < LESSONS) {
		int q = g_QN++;
		if (here) GetClientName(c, g_QName[q], sizeof(g_QName[])); else strcopy(g_QName[q], sizeof(g_QName[]), "a stored run");
		g_QNodes[q] = g_NwNodes;
		for (int k = 0; k < g_NwNodes; k++) { g_QNode[q][k] = g_NwNode[k]; g_QBy[q][k] = g_NwBy[k]; }
		PrintToChatAll(" \x04[KAYTOS]\x01 Got it, \x03%s\x01: %.0f seconds, %d jumps and ladders. %s", g_QName[q], GetGameTime() - g_NwFrom, ways, g_TcStage || q ? "They practise it after the one they are at." : "The bots practise them now. You can show the next one meanwhile: \x03!teach");
		LogToFileEx("addons/sourcemod/logs/kt_lessons.log", "%s showed %.0f s, %d spots, %d ways, %d exact copies", g_QName[q], GetGameTime() - g_NwFrom, g_NwNodes, ways, copies);
	}
	g_NwWho = 0;
	g_Dirty = true;
}

// the next lesson that waits
void TeachStart()
{
	g_TcNodes = g_QNodes[0];
	g_TcN = 0;
	strcopy(g_TcName, sizeof(g_TcName), g_QName[0]);
	for (int k = 0; k < g_TcNodes; k++) {
		g_TcNode[k] = g_QNode[0][k]; g_TcBy[k] = g_QBy[0][k];
		int way = g_TcBy[k];
		if (way < 0) continue;
		bool has;
		for (int i = 0; i < g_TcN; i++) if (g_TcWay[i] == way) has = true;
		if (!has && g_TcN < TEACH_WAYS) { g_TcWay[g_TcN] = way; g_TcTry[g_TcN] = g_TcGood[g_TcN] = 0; g_TcN++; }
	}
	g_QN--;
	for (int q = 0; q < g_QN; q++) {
		strcopy(g_QName[q], sizeof(g_QName[]), g_QName[q + 1]);
		g_QNodes[q] = g_QNodes[q + 1];
		for (int k = 0; k < g_QNodes[q]; k++) { g_QNode[q][k] = g_QNode[q + 1][k]; g_QBy[q][k] = g_QBy[q + 1][k]; }
	}
	g_TcStage = 2; g_TcSince = GetGameTime();
	g_TcAt = 0; g_TcAgain = 0; g_TcMissed = 0; g_TcTo = -1;
}

// once a second
void TeachKeep()
{
	if (Blocked()) { TeachOff(); g_NwWho = 0; return; }
	if (g_NwWho) {
		if (!IsClientInGame(g_NwWho)) g_NwWho = 0;
		else if (!IsPlayerAlive(g_NwWho) || GetGameTime() - g_NwFrom > 60.0 || g_NwNodes >= TEACH_NODES - 4) TeachDone();
	}
	if (!g_TcStage && g_QN) TeachStart();
	if (g_TcStage == 2 && GetGameTime() - g_TcSince > 240.0) TeachRun();
	if (g_TcStage == 3 && GetGameTime() - g_TcSince > 150.0) { g_TcMissed++; g_TcAt = g_TcNodes; TeachEnd(); }
}

// all jumps practised: now the run in one go
void TeachRun()
{
	g_TcStage = 3; g_TcSince = GetGameTime();
	int c = Student();
	if (c) { g_PathN[c] = 0; g_Way[c] = -1; }
}

void TeachEnd()
{
	int good;
	for (int k = 0; k < g_TcN; k++) if (g_TcGood[k]) good++;
	PrintToChatAll(" \x04[KAYTOS]\x01 Lesson of \x03%s\x01 done: they can do \x03%d of %d\x01 jumps and ladders now%s", g_TcName, good, g_TcN, good < g_TcN ? ". The rest they keep practising when nobody is here." : ".");
	LogToFileEx("addons/sourcemod/logs/kt_lessons.log", "run of %s: %d of %d ways learned, %d missed in the run, %.0f s", g_TcName, good, g_TcN, g_TcMissed, GetGameTime() - g_TcSince);
	TeachOff();
}

int Student() { if (g_TcStage < 2) return 0; for (int i = 1; i <= MaxClients; i++) if (IsMine(i)) return i; return 0; }

// a practised jump ended
void TeachResult(int c, int l, bool ok)
{
	if (g_TcStage != 2 || !g_Practice[c]) return;
	for (int k = 0; k < g_TcN; k++) if (g_TcWay[k] == l) { g_TcTry[k]++; if (ok) g_TcGood[k]++; return; }
}

// what to practise next; -1: all of it is done
int TeachNext()
{
	int best = -1, low = 9999;
	for (int k = 0; k < g_TcN; k++) {
		int l = g_TcWay[k];
		if (g_WA[l] < 0 || g_TcGood[k] >= 2 || g_TcTry[k] >= 9) continue;
		if (g_TcTry[k] < low) { low = g_TcTry[k]; best = l; }
	}
	return best;
}

void PutAt(int c, int node)
{
	float a[3], stop[3];
	NodePos(node, a);
	a[2] += 1.0;
	SetEntProp(c, Prop_Send, "m_CollisionGroup", 2);
	SetEntProp(c, Prop_Send, "m_bDucked", 0);
	SetEntProp(c, Prop_Send, "m_bDucking", 0);
	SetEntPropFloat(c, Prop_Send, "m_flDuckAmount", 0.0);
	SetEntityFlags(c, GetEntityFlags(c) & ~FL_DUCKING);
	g_Turn[c] = 0.0;
	g_WasAir[c] = false;
	g_HopTo[c] = -1;
	g_Way[c] = -1;
	SetState(c, ST_WALK);
	g_StuckAt[c] = GetGameTime(); g_StuckPos[c] = a;
	TeleportEntity(c, a, NULL_VECTOR, stop);
}

// The whole run, from the start: piece by piece as long as it goes. A jump he misses three times is left out.
void TeachShow(int c)
{
	if (c != Student()) return;
	float now = GetGameTime();
	if (g_TcTo < 0) {
		if (g_TcAt >= g_TcNodes - 1) {
			TeachEnd();
			return;
		}
		if (g_TcAt == 0 || g_TcAgain || g_TcBy[g_TcAt] == -2) PutAt(c, g_TcNode[g_TcAt]);
		int n;
		g_TcTo = g_TcAt;
		for (int k = g_TcAt; k < g_TcNodes && n < MAXPATH - 1; k++) {
			if (k > g_TcAt && g_TcBy[k] == -2) break;
			g_Path[c][n] = g_TcNode[k]; g_PathWay[c][n++] = k > g_TcAt ? g_TcBy[k] : -1;
			g_TcTo = k;
		}
		g_PathN[c] = n; g_At[c] = 0; g_HopTo[c] = -1; g_RouteOf[c] = -1;
		g_Goal[c] = g_TcNode[g_TcTo];
		g_StateAt[c] = now;
		if (n < 2) { g_TcAt = g_TcTo + 1; g_TcTo = -1; g_TcAgain = 1; }
		return;
	}
	if (g_PathN[c] > 0 || g_Way[c] >= 0) { g_TcDoing = g_TcAt + g_At[c]; return; }
	if (!(GetEntityFlags(c) & FL_ONGROUND)) return;
	// the path is over: at its end, or something went wrong on the way
	float p[3], q[3];
	GetClientAbsOrigin(c, p);
	NodePos(g_TcNode[g_TcTo], q);
	if (GetVectorDistance(p, q) < 90.0) { g_TcAt = g_TcTo + (g_TcTo + 1 < g_TcNodes && g_TcBy[g_TcTo + 1] == -2 ? 1 : 0); if (g_TcTo >= g_TcNodes - 1) g_TcAt = g_TcNodes; g_TcAgain = 0; g_TcTo = -1; return; }
	int k = g_TcDoing < g_TcAt ? g_TcAt : g_TcDoing > g_TcTo ? g_TcTo : g_TcDoing;
	if (++g_TcAgain > 3) {
		// on behind the next jump
		int j = k + 1;
		while (j < g_TcNodes && g_TcBy[j] == -1) j++;
		g_TcMissed++;
		g_TcAt = j < g_TcNodes ? j : g_TcNodes;
		g_TcAgain = 1;
	} else {
		// again from a bit before the place
		int j = k > g_TcAt + 6 ? k - 6 : g_TcAt;
		while (j > g_TcAt && g_TcBy[j + 1 < g_TcNodes ? j + 1 : j] != -1) j--;
		g_TcAt = j;
	}
	g_TcTo = -1;
}

// tests, from the server console: teach them the run of a player that is stored already
public Action Cmd_TeachTest(int args)
{
	if (!g_Ready || !g_RN) return Plugin_Handled;
	char a[12];
	GetCmdArg(1, a, sizeof(a));
	int r = args ? StringToInt(a) : GetRandomInt(0, g_RN - 1);
	if (r < 0 || r >= g_RN) return Plugin_Handled;
	TeachOff();
	g_NwWho = MAXPLAYERS + 1; g_NwNodes = 0; g_NwFrom = GetGameTime();
	for (int k = 0; k < g_RLen[r] && k < TEACH_NODES; k++) TeachPut(g_NwWho, g_RNode[r][k], g_RWay[r][k], k == 0);
	g_NwWho = 0;
	TeachDone();
	return Plugin_Handled;
}
