// ---------------------------------------------------------------------------
// Whole runs of real players: which way they go over the floor (flow), and routes - floor, hops, crates, ladders
// and gaps in one go. Part of kaytos_bot.sp. Kept in data/kt_bots/<map>.routes
// ---------------------------------------------------------------------------

#define MAXROUTES 300
#define ROUTE_PTS 100
#define TRAILS 132                     // players, and the players of a recording that is being studied

int g_RN, g_RLen[MAXROUTES], g_RUsed[MAXROUTES], g_RTry[MAXROUTES], g_ROk[MAXROUTES];
int g_RNode[MAXROUTES][ROUTE_PTS], g_RWay[MAXROUTES][ROUTE_PTS];
float g_RAt[MAXROUTES][ROUTE_PTS];
int g_Flow[MAXN * 8];                  // how often a player went fast from this spot to that neighbour
int g_RouteOf[MAXPLAYERS + 1] = { -1, ... };
float g_PickS;

int g_TN[TRAILS], g_TNode[TRAILS][ROUTE_PTS], g_TWay[TRAILS][ROUTE_PTS];
float g_TAt[TRAILS][ROUTE_PTS], g_TFast[TRAILS];
bool g_TLadder[TRAILS];

void FlowLine(int a, int b)
{
	float p[3], q[3];
	NodePos(a, p); NodePos(b, q);
	float dx = q[0] - p[0], dy = q[1] - p[1];
	int steps = RoundToCeil(SquareRoot(dx * dx + dy * dy) / 6.0), prev = a;
	for (int s = 1; s <= steps; s++) {
		float f = float(s) / steps;
		int i = RoundToNearest((p[0] + dx * f - g_OX) / g_G), j = RoundToNearest((p[1] + dy * f - g_OY) / g_G);
		if (i < 0 || j < 0 || i >= g_NX || j >= g_NY) return;
		int m = NodeIn(j * g_NX + i, g_Z[prev]);
		if (m < 0) return;
		if (m == prev) continue;
		for (int k = 0; k < 8; k++) if (g_Nb[prev * 8 + k] == m) { if (g_Flow[prev * 8 + k] < 5000) g_Flow[prev * 8 + k]++; break; }
		prev = m;
	}
}

void TrailPut(int c, int node, int way, float now)
{
	int n = g_TN[c];
	if (n >= ROUTE_PTS) {
		// long run: keep it, and go on from the middle so routes overlap
		TrailStore(c);
		int half = ROUTE_PTS / 2;
		for (int k = half; k < ROUTE_PTS; k++) { g_TNode[c][k - half] = g_TNode[c][k]; g_TWay[c][k - half] = g_TWay[c][k]; g_TAt[c][k - half] = g_TAt[c][k]; }
		g_TWay[c][0] = -1;
		n = ROUTE_PTS - half;
	}
	TeachPut(c, node, way, n == 0);
	g_TNode[c][n] = node; g_TWay[c][n] = n ? way : -1; g_TAt[c][n] = now;
	g_TN[c] = n + 1;
}

// over the floor to this spot; false if there is no straight way from the last one
bool TrailWalk(int c, int node, float now, bool fast)
{
	int n = g_TN[c];
	if (!n) { TrailPut(c, node, -1, now); return true; }
	int last = g_TNode[c][n - 1];
	if (last == node) return true;
	float a[3], b[3];
	NodePos(last, a); NodePos(node, b);
	if (!WalkLine(a, b)) return false;
	if (fast) FlowLine(last, node);
	float len = Flat(a, b), t0 = g_TAt[c][n - 1];
	for (float d = 36.0; d < len - 18.0; d += 36.0) {
		float q[3];
		for (int i = 0; i < 3; i++) q[i] = a[i] + (b[i] - a[i]) * d / len;
		int m = NodeAt(q, 40.0, 40.0);
		if (m >= 0) TrailPut(c, m, -1, t0 + (now - t0) * d / len);
	}
	TrailPut(c, node, -1, now);
	return true;
}

void TrailEnd(int c) { TrailStore(c); g_TN[c] = 0; }

void TrailStore(int c)
{
	int n = g_TN[c], ways;
	if (n < (Teaching(c) ? 5 : 14)) return;
	float len, a[3], b[3], time = g_TAt[c][n - 1] - g_TAt[c][0];
	NodePos(g_TNode[c][0], a);
	for (int k = 1; k < n; k++) { NodePos(g_TNode[c][k], b); len += GetVectorDistance(a, b); a = b; if (g_TWay[c][k] >= 0) ways++; }
	if (!Teaching(c) && (time < 1.5 || len / time < 205.0 || (len < 1000.0 && (ways < 2 || len < 550.0)))) return;
	// known already? then only a faster run replaces it
	float s[3], e[3];
	NodePos(g_TNode[c][0], s); NodePos(g_TNode[c][n - 1], e);
	int r = -1;
	for (int k = 0; k < g_RN; k++) {
		int m = g_RLen[k];
		NodePos(g_RNode[k][0], a); NodePos(g_RNode[k][m - 1], b);
		if (GetVectorDistance(a, s) > 110.0 || GetVectorDistance(b, e) > 110.0) continue;
		NodePos(g_RNode[k][m / 2], a); NodePos(g_TNode[c][n / 2], b);
		if (GetVectorDistance(a, b) > 260.0) continue;
		g_RUsed[k]++;
		if (Teaching(c)) g_RUsed[k] += 60; else if (g_RAt[k][m - 1] <= time) return;
		r = k;
		break;
	}
	if (r < 0) {
		if (g_RN < MAXROUTES) r = g_RN++;
		else {
			float worst = FAR;
			for (int k = 0; k < MAXROUTES; k++) {
				float w = g_RUsed[k] + g_ROk[k] * 2.0 - g_RTry[k] + GetURandomFloat();
				if (w < worst) { worst = w; r = k; }
			}
		}
		g_RUsed[r] = Teaching(c) ? 60 : 1; g_RTry[r] = g_ROk[r] = 0;
	}
	g_RLen[r] = n;
	for (int k = 0; k < n; k++) { g_RNode[r][k] = g_TNode[c][k]; g_RWay[r][k] = g_TWay[c][k]; g_RAt[r][k] = g_TAt[c][k] - g_TAt[c][0]; }
	for (int i = 1; i <= MaxClients; i++) if (g_RouteOf[i] == r) g_RouteOf[i] = -1;
	g_Dirty = true;
}

// one command of a player, live or from a recording
void Trail(int c, const float p[3], const float v[3], bool ground, bool ladder, float now, int landed)
{
	if (ladder) { g_TLadder[c] = true; return; }
	if (!ground) return;
	int n = NodeAt(p);
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	if (sp > 90.0) g_TFast[c] = now;
	if (n < 0) { if (g_TN[c]) TrailEnd(c); return; }
	if (g_TLadder[c]) {
		g_TLadder[c] = false;
		int last = g_TN[c] ? g_TNode[c][g_TN[c] - 1] : -1;
		if (last >= 0) {
			float a[3], b[3], at[3];
			NodePos(last, at);
			for (int l = 0; l < g_FileL; l++) {
				if (g_WT[l] != WAY_UP) continue;
				NodePos(g_WB[l], b);
				if (Flat(b, p) > 90.0 || FloatAbs(b[2] - p[2]) > 30.0) continue;
				NodePos(g_WA[l], a);
				if (Flat(a, at) > 140.0 || FloatAbs(a[2] - at[2]) > 60.0) continue;
				TrailPut(c, g_WA[l], -1, g_TAt[c][g_TN[c] - 1] + 0.1);
				TrailPut(c, g_WB[l], l, now);
				return;
			}
		}
		TrailEnd(c);
		TrailPut(c, n, -1, now);
		return;
	}
	if (now - g_TFast[c] > 0.6 && !Teaching(c)) { if (g_TN[c]) TrailEnd(c); return; }
	if (landed >= 0) {
		if (g_TN[c]) {
			int last = g_TNode[c][g_TN[c] - 1];
			float a[3], b[3];
			NodePos(last, a); NodePos(g_WA[landed], b);
			if (last != g_WA[landed] && !TrailWalk(c, g_WA[landed], g_TAt[c][g_TN[c] - 1] + 0.05, false) && (Flat(a, b) > 60.0 || FloatAbs(a[2] - b[2]) > 20.0)) { TrailEnd(c); TrailPut(c, g_WA[landed], -1, now - 0.7); }
		} else TrailPut(c, g_WA[landed], -1, now - 0.7);
		TrailPut(c, g_WB[landed], landed, now);
		return;
	}
	if (g_TN[c]) {
		float a[3], b[3];
		NodePos(g_TNode[c][g_TN[c] - 1], a); NodePos(n, b);
		if (landed == -1 && Flat(a, b) < 30.0 && FloatAbs(a[2] - b[2]) < 20.0) return;
	}
	if (!TrailWalk(c, n, now, sp > 220.0)) { TrailEnd(c); TrailPut(c, n, -1, now); }
}

int FindWay(int a, int b, int type)
{
	for (int l = g_FirstWay[a]; l != -1; l = g_WNext[l]) if (g_WB[l] == b && g_WT[l] == type) return l;
	return -1;
}

// A run of a player that starts near him and ends where the seeker is far: better than what he found himself?
bool TakeRoute(int bot)
{
	int best = -1, from, till;
	float bs = g_PickS;
	for (int r = 0; r < g_RN; r++) {
		int n = g_RLen[r], i = -1;
		float me = 1.1;
		for (int k = 0; k < n * 2 / 3; k += 2) { float d = g_D[0][g_RNode[r][k]]; if (d < me) { me = d; i = k; } }
		if (i < 0) continue;
		int e = i, ways;
		bool bad;
		for (int k = i + 1; k < n; k++) {
			int l = g_RWay[r][k];
			if (l >= 0) {
				if (g_WB[l] != g_RNode[r][k] || g_WA[l] != g_RNode[r][k - 1] || WayRate(l) < 0.45) { bad = true; break; }
				ways++;
			}
			float at = me + (g_RAt[r][k] - g_RAt[r][i]) * 1.15;
			if (g_D[1][g_RNode[r][k]] < at + 0.4) break;
			e = k;
		}
		if (bad && e - i < 12 || e - i < 10) continue;
		float mine = me + (g_RAt[r][e] - g_RAt[r][i]) * 1.15, he = g_D[1][g_RNode[r][e]], lead;
		if (he >= FAR) he = 30.0;
		lead = he - mine;
		float s = (he > 9.0 ? 9.0 : he) + (lead > 3.0 ? 3.0 : lead) * 1.2 - mine * 0.2 + 1.0 - (1.0 - g_Head[g_RNode[r][i]]) * 2.0 + (ways > 6 ? 6 : ways) * 0.2;
		s += (g_ROk[r] + 1.0) / (g_RTry[r] + 1.4) * 2.0 - 1.4 + GetURandomFloat() * 1.2 + (g_RUsed[r] >= 50 ? 0.9 : 0.0);         // shown to them: they like that one
		if (s > bs) { bs = s; best = r; from = i; till = e; }
	}
	if (best < 0) return false;
	TakePath(bot, g_RNode[best][from]);
	for (int k = from + 1; k <= till && g_PathN[bot] < MAXPATH; k++) { g_Path[bot][g_PathN[bot]] = g_RNode[best][k]; g_PathWay[bot][g_PathN[bot]++] = g_RWay[best][k]; }
	g_Goal[bot] = g_RNode[best][till];
	g_RouteOf[bot] = best;
	g_RTry[best]++;
	g_RoutesRun++;
	return true;
}

void SaveRoutes()
{
	char path[PLATFORM_MAX_PATH], tmp[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "routes");
	Format(tmp, sizeof(tmp), "%s.tmp", path);
	File f = OpenFile(tmp, "wb");
	if (f == null) return;
	int h[4], count;
	for (int k = 0; k < g_N * 8; k++) if (g_Flow[k]) count++;
	h[0] = 0x3152544B; h[1] = g_FileSize; h[2] = g_RN; h[3] = count;
	f.Write(h, 4, 4);
	static int b[1024];
	int u;
	for (int k = 0; k < g_N * 8; k++) if (g_Flow[k]) { b[u++] = k; b[u++] = g_Flow[k]; if (u == 1024) { f.Write(b, u, 4); u = 0; } }
	if (u) f.Write(b, u, 4);
	for (int r = 0; r < g_RN; r++) {
		h[0] = g_RLen[r]; h[1] = g_RUsed[r]; h[2] = g_RTry[r]; h[3] = g_ROk[r];
		f.Write(h, 4, 4);
		u = 0;
		for (int k = 0; k < g_RLen[r]; k++) { b[u++] = g_RNode[r][k]; b[u++] = g_RWay[r][k] >= 0 ? g_WT[g_RWay[r][k]] : -1; b[u++] = BitsOf(g_RAt[r][k]); }
		f.Write(b, u, 4);
	}
	delete f;
	DeleteFile(path);
	RenameFile(path, tmp);
}

void LoadRoutes()
{
	g_RN = 0;
	for (int k = 0; k < g_N * 8; k++) g_Flow[k] = 0;
	for (int c = 0; c < TRAILS; c++) g_TN[c] = 0;
	for (int i = 0; i <= MaxClients; i++) g_RouteOf[i] = -1;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "routes");
	File f = OpenFile(path, "rb");
	if (f == null) return;
	int h[4];
	static int b[ROUTE_PTS * 3];
	f.Read(h, 4, 4);
	if (h[0] == 0x3152544B && h[1] == g_FileSize) {
		int rn = h[2], count = h[3];
		for (int k = 0; k < count; k++) { if (f.Read(b, 2, 4) != 2) break; if (b[0] >= 0 && b[0] < g_N * 8) g_Flow[b[0]] = b[1]; }
		for (int r = 0; r < rn && g_RN < MAXROUTES; r++) {
			if (f.Read(h, 4, 4) != 4 || h[0] < 2 || h[0] > ROUTE_PTS || f.Read(b, h[0] * 3, 4) != h[0] * 3) break;
			int q = g_RN;
			bool good = true;
			for (int k = 0; k < h[0] && good; k++) {
				g_RNode[q][k] = b[k * 3]; g_RAt[q][k] = view_as<float>(b[k * 3 + 2]); g_RWay[q][k] = -1;
				if (b[k * 3] < 0 || b[k * 3] >= g_N) good = false;
				else if (b[k * 3 + 1] >= 0 && k) { g_RWay[q][k] = FindWay(b[k * 3 - 3], b[k * 3], b[k * 3 + 1]); if (g_RWay[q][k] < 0) good = false; }
			}
			if (!good) continue;
			g_RLen[q] = h[0]; g_RUsed[q] = h[1]; g_RTry[q] = h[2]; g_ROk[q] = h[3];
			g_RN++;
		}
	}
	delete f;
}

// ---- studying a recording of kaytos_moves: kt_botstudy <file>, a piece every tick
File g_StFile;
float g_StRate = 128.0;
bool g_StHabits, g_StTakes;
int g_StRows, g_StOwner[64];
char g_StName[128];

public Action Cmd_Study(int args)
{
	char path[PLATFORM_MAX_PATH];
	GetCmdArg(1, g_StName, sizeof(g_StName));
	char how[16];
	GetCmdArg(2, how, sizeof(how));
	g_StTakes = StrEqual(how, "takes");                                // only how the hard jumps are done
	g_StHabits = StrEqual(how, "habits");                              // only where each player likes to be
	if (g_StFile != null) delete g_StFile;
	if (!g_Ready || StrContains(g_StName, g_Map) != 0 || StrContains(g_StName, "..") != -1) { LogToFileEx("addons/sourcemod/logs/kt_bot.log", "study: %s is not of this map", g_StName); return Plugin_Handled; }
	BuildPath(Path_SM, path, sizeof(path), "data/kt_moves/%s", g_StName);
	g_StFile = OpenFile(path, "rb");
	if (g_StFile == null) { LogToFileEx("addons/sourcemod/logs/kt_bot.log", "study: no file %s", g_StName); return Plugin_Handled; }
	int n;
	g_StFile.Seek(4, SEEK_SET);
	g_StFile.ReadInt32(n);
	g_StRate = n > 10 ? float(n) : 128.0;
	g_StFile.Seek(16, SEEK_SET);
	g_StFile.ReadUint8(n);
	g_StFile.Seek(n, SEEK_CUR);
	g_StRows = 0;
	for (int i = 0; i < 64; i++) g_StOwner[i] = 0;
	for (int c = MAXPLAYERS + 1; c < TRAILS; c++) { g_TN[c] = 0; g_PAir[c] = false; g_POff[c] = false; g_PGround[c] = -1; }
	return Plugin_Handled;
}

int StU16(const int[] b, int &p) { p += 2; return b[p - 2] | b[p - 1] << 8; }
int StI16(const int[] b, int &p) { int x = StU16(b, p); return x > 32767 ? x - 65536 : x; }
int StI8(const int[] b, int &p) { int x = b[p++]; return x > 127 ? x - 256 : x; }
int StI32(const int[] b, int &p) { p += 4; return b[p - 4] | b[p - 3] << 8 | b[p - 2] << 16 | b[p - 1] << 24; }

void StudyFrame()
{
	if (g_StFile == null) return;
	static int b[8192];
	for (int todo = 0; todo < 4; todo++) {
		int type;
		if (g_StFile.EndOfFile() || !g_StFile.ReadUint8(type) || type < 1 || type > 3) { StudyDone(); return; }
		if (type == 2) { g_StFile.Read(b, 5, 1); int q = 1; if (b[0] < 64) g_StOwner[b[0]] = StI32(b, q); continue; }
		if (type == 3) { g_StFile.Read(b, 8, 1); continue; }
		if (g_StFile.Read(b, 6, 1) != 6) { StudyDone(); return; }
		int slot = b[0], n = b[3], q = 4, len = StU16(b, q);
		if (len + 22 > sizeof(b) || g_StFile.Read(b, 22 + len, 1) != 22 + len) { StudyDone(); return; }
		if (slot >= 64 || !g_StOwner[slot]) continue;                       // a bot
		q = 0;
		int c = MAXPLAYERS + 1 + slot, tick = StI32(b, q), x = StI32(b, q), y = StI32(b, q), z = StI32(b, q);
		q += 2;
		int ya = StU16(b, q), k = StU16(b, q);
		static float at[TRAILS];
		static int seen[TRAILS];
		if (tick - seen[c] > 300 || tick < seen[c]) { TrailEnd(c); g_PAir[c] = false; g_PGround[c] = -1; }
		seen[c] = tick;
		for (int i = 0; i < n; i++) {
			if (i) {
				int f = b[q++];
				if (f & 1) { x += StI8(b, q); y += StI8(b, q); z += StI8(b, q); }
				else if (f & 2) { x += StI16(b, q); y += StI16(b, q); z += StI16(b, q); }
				if (f & 4) { q += 2; ya = StU16(b, q); }
				if (f & 8) k = StU16(b, q);
			}
			float p[3], v[3];
			p[0] = x / 16.0; p[1] = y / 16.0; p[2] = z / 16.0;
			at[c] += 1.0 / g_StRate;
			for (int j = 0; j < 3; j++) v[j] = (p[j] - g_PLast[c][j]) * g_StRate;
			if (GetVectorLength(v) > 3000.0) v[0] = v[1] = v[2] = 0.0;
			if (g_StHabits) { if (i % 32 == 0 && GetVectorLength(v) > 120.0) HabitAdd(g_StOwner[slot], p); g_PLast[c] = p; continue; }
			Watch(c, p, v, !!(k & 1024), !!(k & 4096), at[c], true, Norm(ya * 360.0 / 65536.0), k & 63);
		}
		g_StRows += n;
	}
}

void StudyDone()
{
	delete g_StFile;
	for (int c = MAXPLAYERS + 1; c < TRAILS; c++) TrailEnd(c);
	int flow;
	for (int k = 0; k < g_N * 8; k++) if (g_Flow[k]) flow++;
	g_Dirty = true;
	LogToFileEx("addons/sourcemod/logs/kt_bot.log", "study: %s done, %d commands, now %d routes, %d steps with flow, %d moves", g_StName, g_StRows, g_RN, flow, g_MoveN);
}
