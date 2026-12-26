// KAYTOS sky arena (CS:GO): a floating neon platform high up inside every map, built while
// the server runs (no map edits). Team knife rounds are fought up there: the queue's 5v5
// knife battle that decides who starts as T, and any /kf knife round an admin starts.
// It is a few invisible walls plus laser lines redrawn once a second, and it only exists
// during the knife round, so it costs nothing during the mix.
//
// Included by kaytos_core.sp.

#define ARENA_HALF      320.0     // half the floor width (640 x 640 units)
#define ARENA_WALL      192.0     // wall height
#define ARENA_HEADROOM  236.0     // floor this far under the ceiling / sky
#define ARENA_GRID      80.0      // laser grid spacing

bool g_ArenaFound;                // a place for the arena was found on this map
float g_ArenaPos[3];              // floor centre (top of the floor)
float g_ArenaHalf = ARENA_HALF;
bool g_ArenaUp;                   // built right now
ArrayList g_ArenaCrowd;           // audience figures in the stands (entity refs)
ConVar g_cvCrowd, g_cvCrowdAnim;

// CS:GO's own player models for the audience
char g_CrowdModels[][] = {
	"models/player/custom_player/legacy/tm_phoenix.mdl",
	"models/player/custom_player/legacy/ctm_sas.mdl",
	"models/player/custom_player/legacy/tm_leet_varianta.mdl",
	"models/player/custom_player/legacy/ctm_fbi.mdl",
	"models/player/custom_player/legacy/tm_balkan_varianta.mdl",
	"models/player/custom_player/legacy/ctm_gign.mdl",
	"models/player/custom_player/legacy/tm_anarchist.mdl",
	"models/player/custom_player/legacy/ctm_st6.mdl"
};
int g_ArenaEnts[5] = { INVALID_ENT_REFERENCE, ... };
int g_Laser, g_Halo;
Handle g_hArenaDraw;

void ArenaInit() {
	g_ArenaCrowd = new ArrayList();
	g_cvCrowd = CreateConVar("kt_arena_crowd", "1", "Audience in the stands around the sky arena (0 = stands only)", _, true, 0.0, true, 1.0);
	g_cvCrowdAnim = CreateConVar("kt_arena_crowd_anim", "", "Animation the audience plays (empty = the model's own)");
}

void ArenaMapStart() {
	for (int i = 0; i < sizeof(g_CrowdModels); i++) PrecacheModel(g_CrowdModels[i]);
	g_ArenaCrowd.Clear();
	g_Laser = PrecacheModel("materials/sprites/laserbeam.vmt");
	g_Halo = PrecacheModel("materials/sprites/glow01.vmt");
	PrecacheModel("models/error.mdl");
	g_ArenaFound = false;
	g_ArenaUp = false;
	g_hArenaDraw = null;
	for (int i = 0; i < sizeof(g_ArenaEnts); i++) g_ArenaEnts[i] = INVALID_ENT_REFERENCE;
	CreateTimer(3.0, Timer_ArenaFind, _, TIMER_FLAG_NO_MAPCHANGE);
}

public bool Arena_TraceWorld(int entity, int mask) {
	return entity == 0 || entity > MaxClients;
}

// Look for the highest open air with the deepest drop under it: for a grid over the map, come
// down from the top of the world until the point is inside the map (just under the sky), then
// measure down to the ground. The arena floats ARENA_HEADROOM under the sky there.
public Action Timer_ArenaFind(Handle t) {
	float wmin[3], wmax[3], p[3], down[3];
	GetEntPropVector(0, Prop_Data, "m_WorldMins", wmin);
	GetEntPropVector(0, Prop_Data, "m_WorldMaxs", wmax);
	float best = 0.0, bestPos[3], bestHalf;
	float halves[3] = { ARENA_HALF, 256.0, 200.0 };
	for (int gx = 1; gx < 12; gx++) {
		for (int gy = 1; gy < 12; gy++) {
			p[0] = wmin[0] + (wmax[0] - wmin[0]) * float(gx) / 12.0;
			p[1] = wmin[1] + (wmax[1] - wmin[1]) * float(gy) / 12.0;
			// highest point inside the map at this x/y
			bool inside = false;
			for (p[2] = wmax[2] - 8.0; p[2] > wmin[2]; p[2] -= 32.0) {
				if (TR_PointOutsideWorld(p)) continue;
				TR_TraceRayFilter(p, p, MASK_PLAYERSOLID, RayType_EndPoint, Arena_TraceWorld);
				if (TR_StartSolid()) continue;
				inside = true;
				break;
			}
			if (!inside) continue;
			// the real ceiling right above (sky brush) and the ground below
			float up[3], ceil[3], ground[3];
			up = p; up[2] = wmax[2];
			TR_TraceRayFilter(p, up, MASK_PLAYERSOLID, RayType_EndPoint, Arena_TraceWorld);
			TR_GetEndPosition(ceil);
			down = p; down[2] = wmin[2];
			TR_TraceRayFilter(p, down, MASK_PLAYERSOLID, RayType_EndPoint, Arena_TraceWorld);
			TR_GetEndPosition(ground);
			float floorZ = ceil[2] - ARENA_HEADROOM;
			float drop = floorZ - ground[2];
			if (drop < 192.0) continue;                   // has to float well above the ground
			for (int h = 0; h < sizeof(halves); h++) {
				if (ArenaFits(p[0], p[1], floorZ, halves[h])) {
					float score = drop + halves[h] * 2.0;
					if (score > best) {
						best = score;
						bestPos[0] = p[0]; bestPos[1] = p[1]; bestPos[2] = floorZ;
						bestHalf = halves[h];
					}
					break;
				}
			}
		}
	}
	if (best > 0.0) {
		g_ArenaFound = true;
		g_ArenaPos = bestPos;
		g_ArenaHalf = bestHalf;
		LogMessage("[KAYTOS] Sky arena: %.0f x %.0f at %.0f %.0f %.0f (%.0f above the ground).", bestHalf * 2.0, bestHalf * 2.0, bestPos[0], bestPos[1], bestPos[2], best - bestHalf * 2.0);
	} else {
		LogMessage("[KAYTOS] Sky arena: no room on this map - knife rounds are played at the spawns.");
	}
	return Plugin_Stop;
}

bool ArenaFits(float x, float y, float z, float half) {
	float mins[3], maxs[3], a[3], b[3];
	mins[0] = -half; mins[1] = -half; mins[2] = -24.0;
	maxs[0] = half; maxs[1] = half; maxs[2] = ARENA_WALL + 8.0;
	a[0] = x; a[1] = y; a[2] = z;
	b = a;
	b[2] += 1.0;
	TR_TraceHullFilter(a, b, mins, maxs, MASK_PLAYERSOLID, Arena_TraceWorld);
	if (TR_DidHit() || TR_StartSolid()) return false;
	// every corner (and the stands around) has to be inside the map, not out in the void above it
	for (int cx = -1; cx <= 1; cx += 2) {
		for (int cy = -1; cy <= 1; cy += 2) {
			for (int cz = 0; cz <= 1; cz++) {
				b[0] = x + half * float(cx); b[1] = y + half * float(cy); b[2] = z + (cz ? ARENA_WALL : 4.0);
				if (TR_PointOutsideWorld(b)) return false;
			}
		}
	}
	return true;
}

// An invisible solid box (world coordinates). A trigger entity takes custom bounds properly
// (the game updates its collision area), and with the trigger flags cleared it blocks players.
int ArenaBox(float x0, float y0, float z0, float x1, float y1, float z1) {
	int ent = CreateEntityByName("trigger_multiple");
	if (ent == -1) return INVALID_ENT_REFERENCE;
	DispatchKeyValue(ent, "spawnflags", "0");
	DispatchKeyValue(ent, "StartDisabled", "1");
	DispatchKeyValue(ent, "targetname", "kaytos_arena");
	DispatchSpawn(ent);
	ActivateEntity(ent);
	SetEntityModel(ent, "models/error.mdl");
	float c[3], mins[3], maxs[3];
	c[0] = (x0 + x1) * 0.5; c[1] = (y0 + y1) * 0.5; c[2] = (z0 + z1) * 0.5;
	mins[0] = x0 - c[0]; mins[1] = y0 - c[1]; mins[2] = z0 - c[2];
	maxs[0] = x1 - c[0]; maxs[1] = y1 - c[1]; maxs[2] = z1 - c[2];
	SetEntPropVector(ent, Prop_Send, "m_vecMins", mins);
	SetEntPropVector(ent, Prop_Send, "m_vecMaxs", maxs);
	SetEntProp(ent, Prop_Send, "m_nSolidType", 2);           // SOLID_BBOX
	SetEntProp(ent, Prop_Send, "m_usSolidFlags", 0);         // not a trigger any more: solid
	SetEntProp(ent, Prop_Send, "m_CollisionGroup", 0);
	SetEntProp(ent, Prop_Send, "m_fEffects", GetEntProp(ent, Prop_Send, "m_fEffects") | 32);   // EF_NODRAW
	TeleportEntity(ent, c, NULL_VECTOR, NULL_VECTOR);        // re-links it with the new bounds
	return EntIndexToEntRef(ent);
}

void ArenaBuild() {
	if (g_ArenaUp || !g_ArenaFound) return;
	float x = g_ArenaPos[0], y = g_ArenaPos[1], z = g_ArenaPos[2], h = g_ArenaHalf, w = 16.0;
	g_ArenaEnts[0] = ArenaBox(x - h, y - h, z - 16.0, x + h, y + h, z);                     // floor
	g_ArenaEnts[1] = ArenaBox(x - h - w, y - h, z, x - h, y + h, z + ARENA_WALL);           // walls
	g_ArenaEnts[2] = ArenaBox(x + h, y - h, z, x + h + w, y + h, z + ARENA_WALL);
	g_ArenaEnts[3] = ArenaBox(x - h - w, y - h - w, z, x + h + w, y - h, z + ARENA_WALL);
	g_ArenaEnts[4] = ArenaBox(x - h - w, y + h, z, x + h + w, y + h + w, z + ARENA_WALL);
	g_ArenaUp = true;
	if (g_cvCrowd.BoolValue) CrowdBuild();
	ArenaDraw();
	delete g_hArenaDraw;
	g_hArenaDraw = CreateTimer(1.0, Timer_ArenaDraw, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

void ArenaRemove() {
	for (int i = 0; i < sizeof(g_ArenaEnts); i++) {
		int ent = EntRefToEntIndex(g_ArenaEnts[i]);
		if (ent != INVALID_ENT_REFERENCE) AcceptEntityInput(ent, "Kill");
		g_ArenaEnts[i] = INVALID_ENT_REFERENCE;
	}
	for (int i = 0; i < g_ArenaCrowd.Length; i++) {
		int ent = EntRefToEntIndex(g_ArenaCrowd.Get(i));
		if (ent != INVALID_ENT_REFERENCE) AcceptEntityInput(ent, "Kill");
	}
	g_ArenaCrowd.Clear();
	g_ArenaUp = false;
	delete g_hArenaDraw;
}

// The stands: two rising rows on every side, just outside the walls.
#define STAND_GAP    40.0     // from the wall to the first row
#define STAND_DEPTH  56.0     // row to row
#define STAND_RISE   56.0     // each row higher
#define CROWD_STEP   88.0     // figure to figure along a row

void StandRow(int side, int row, float &along0, float &along1, float pos[3], float &yaw) {
	float h = g_ArenaHalf + STAND_GAP + STAND_DEPTH * float(row);
	pos[2] = g_ArenaPos[2] + 24.0 + STAND_RISE * float(row);
	along0 = -g_ArenaHalf; along1 = g_ArenaHalf;
	switch (side) {
		case 0: { pos[0] = g_ArenaPos[0] - h; pos[1] = g_ArenaPos[1]; yaw = 0.0; }
		case 1: { pos[0] = g_ArenaPos[0] + h; pos[1] = g_ArenaPos[1]; yaw = 180.0; }
		case 2: { pos[0] = g_ArenaPos[0]; pos[1] = g_ArenaPos[1] - h; yaw = 90.0; }
		case 3: { pos[0] = g_ArenaPos[0]; pos[1] = g_ArenaPos[1] + h; yaw = 270.0; }
	}
}

void CrowdBuild() {
	float pos[3], ang[3], spot[3], a0, a1, yaw;
	char anim[64];
	g_cvCrowdAnim.GetString(anim, sizeof(anim));
	int n;
	for (int side = 0; side < 4; side++) {
		for (int row = 0; row < 2; row++) {
			StandRow(side, row, a0, a1, pos, yaw);
			// every other spot taken, shifted per row, so the crowd looks natural
			for (float o = a0 + CROWD_STEP * (row == 0 ? 0.5 : 1.0); o < a1; o += CROWD_STEP) {
				if (GetRandomInt(0, 9) < 2) continue;         // a few empty seats
				spot = pos;
				if (side < 2) spot[1] += o; else spot[0] += o;
				if (TR_PointOutsideWorld(spot)) continue;
				int ent = CreateEntityByName("prop_dynamic_override");
				if (ent == -1) continue;
				DispatchKeyValue(ent, "model", g_CrowdModels[n++ % sizeof(g_CrowdModels)]);
				DispatchKeyValue(ent, "solid", "0");
				DispatchKeyValue(ent, "disableshadows", "1");
				DispatchKeyValue(ent, "targetname", "kaytos_crowd");
				if (anim[0]) DispatchKeyValue(ent, "DefaultAnim", anim);
				DispatchSpawn(ent);
				ang[1] = yaw + GetRandomFloat(-12.0, 12.0);
				spot[2] -= 24.0;
				TeleportEntity(ent, spot, ang, NULL_VECTOR);
				g_ArenaCrowd.Push(EntIndexToEntRef(ent));
			}
		}
	}
}

// Neon edges of the stands: gold fronts, purple risers.
void StandsDraw() {
	int gold[4] = { 255, 190, 40, 200 };
	int purple[4] = { 170, 70, 255, 200 };
	float pos[3], a[3], b[3], a0, a1, yaw;
	for (int side = 0; side < 4; side++) {
		for (int row = 0; row < 2; row++) {
			StandRow(side, row, a0, a1, pos, yaw);
			a = pos; b = pos;
			a[2] -= 24.0; b[2] -= 24.0;
			if (side < 2) { a[1] += a0; b[1] += a1; } else { a[0] += a0; b[0] += a1; }
			ArenaBeam(a, b, gold, 3.0);
			// riser down to the row below at both ends
			float down = row == 0 ? STAND_RISE * 0.6 : STAND_RISE;
			for (int e = 0; e < 2; e++) {
				float q[3];
				q = e == 0 ? a : b;
				float r[3];
				r = q; r[2] -= down;
				ArenaBeam(q, r, purple, 2.0);
			}
		}
	}
}

void ArenaBeam(const float a[3], const float b[3], const int color[4], float width) {
	TE_SetupBeamPoints(a, b, g_Laser, g_Halo, 0, 0, 1.1, width, width, 0, 0.0, color, 0);
	TE_SendToAll();
}

// Neon look: a cyan grid on the floor, a white centre line, red rails on the T half and blue
// rails on the CT half, glowing posts in the corners.
void ArenaDraw() {
	float x = g_ArenaPos[0], y = g_ArenaPos[1], z = g_ArenaPos[2] + 1.0, h = g_ArenaHalf;
	int grid[4] = { 0, 200, 255, 120 };
	int mid[4] = { 255, 255, 255, 230 };
	int red[4] = { 255, 60, 60, 220 };
	int blue[4] = { 60, 140, 255, 220 };
	float a[3], b[3];
	for (float o = -h + ARENA_GRID; o < h - 1.0; o += ARENA_GRID) {
		a[0] = x + o; a[1] = y - h; a[2] = z; b[0] = x + o; b[1] = y + h; b[2] = z;
		ArenaBeam(a, b, FloatAbs(o) < 1.0 ? mid : grid, FloatAbs(o) < 1.0 ? 4.0 : 1.5);
		a[0] = x - h; a[1] = y + o; b[0] = x + h; b[1] = y + o;
		ArenaBeam(a, b, grid, 1.5);
	}
	for (int side = 0; side < 2; side++) {
		float sx = side == 0 ? -1.0 : 1.0;
		int col[4];
		col = side == 0 ? red : blue;
		for (int level = 0; level < 2; level++) {
			float zz = z + (level == 0 ? 0.0 : ARENA_WALL * 0.5);
			a[0] = x + sx * h; a[1] = y - h; a[2] = zz; b[0] = x + sx * h; b[1] = y + h; b[2] = zz;
			ArenaBeam(a, b, col, 3.0);
			a[0] = x; a[1] = y - h; b[0] = x + sx * h; b[1] = y - h;
			ArenaBeam(a, b, col, 3.0);
			a[1] = y + h; b[1] = y + h;
			ArenaBeam(a, b, col, 3.0);
		}
		for (int c = -1; c <= 1; c += 2) {
			a[0] = x + sx * h; a[1] = y + h * float(c); a[2] = z; b = a; b[2] = z + ARENA_WALL * 0.5;
			ArenaBeam(a, b, col, 5.0);
		}
	}
}

public Action Timer_ArenaDraw(Handle t) {
	if (!g_ArenaUp) {
		g_hArenaDraw = null;
		return Plugin_Stop;
	}
	ArenaDraw();
	StandsDraw();
	// fell off somehow: back onto your own half
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || !IsPlayerAlive(i)) continue;
		float o[3];
		GetClientAbsOrigin(i, o);
		if (o[2] < g_ArenaPos[2] - 96.0) ArenaPut(i, 0);
	}
	return Plugin_Continue;
}

// T on the left half, CT on the right, spread over the width, facing each other.
void ArenaPut(int client, int slot) {
	int team = GetClientTeam(client);
	if (team != CS_TEAM_T && team != CS_TEAM_CT) return;
	float sx = team == CS_TEAM_T ? -1.0 : 1.0;
	float pos[3], ang[3];
	pos[0] = g_ArenaPos[0] + sx * g_ArenaHalf * 0.7;
	pos[1] = g_ArenaPos[1] + g_ArenaHalf * (-0.8 + 0.4 * float(slot % 5));
	pos[2] = g_ArenaPos[2] + 8.0;
	ang[1] = team == CS_TEAM_T ? 0.0 : 180.0;
	float zero[3];
	TeleportEntity(client, pos, ang, zero);
}

public void KMix_OnKnifeRoundStart() {
	if (!g_ArenaFound) return;
	ArenaBuild();
	CreateTimer(0.2, Timer_ArenaTeleport, _, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_ArenaTeleport(Handle t) {
	int n[4];
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || !IsPlayerAlive(i)) continue;
		int team = GetClientTeam(i);
		if (team != CS_TEAM_T && team != CS_TEAM_CT) continue;
		ArenaPut(i, n[team]++);
	}
	PrintHintTextToAll("<font color='#00c8ff'>KNIFE BATTLE</font> in the sky arena\nLast team standing starts as T");
	return Plugin_Stop;
}

public void KMix_OnKnifeRoundEnd(bool ctWin) {
	ArenaRemove();
	Arena_KnifeDecided();
}

// Admin/console: build or remove the arena by hand to look at it (sm_arena).
// "sm_arena put" puts everyone alive (bots too) on it, "sm_arena where" prints where they are.
public Action Cmd_Arena(int client, int args) {
	char sub[16];
	GetCmdArg(1, sub, sizeof(sub));
	if (StrEqual(sub, "put")) {
		if (!g_ArenaUp) ArenaBuild();
		Timer_ArenaTeleport(null);
		ReplyToCommand(client, "[KAYTOS] Everyone alive is on the sky arena.");
		return Plugin_Handled;
	}
	if (StrEqual(sub, "where")) {
		float o[3];
		for (int i = 1; i <= MaxClients; i++) {
			if (!IsClientInGame(i) || !IsPlayerAlive(i)) continue;
			GetClientAbsOrigin(i, o);
			ReplyToCommand(client, "[KAYTOS] %N: %.0f %.0f %.0f (arena floor %.0f, %s)", i, o[0], o[1], o[2], g_ArenaPos[2],
				FloatAbs(o[2] - g_ArenaPos[2]) < 4.0 ? "standing on it" : o[2] < g_ArenaPos[2] - 4.0 ? "BELOW the floor" : "in the air");
		}
		return Plugin_Handled;
	}
	if (!g_ArenaFound) {
		ReplyToCommand(client, "[KAYTOS] No room for the sky arena on this map.");
		return Plugin_Handled;
	}
	if (g_ArenaUp) {
		ArenaRemove();
		ReplyToCommand(client, "[KAYTOS] Sky arena removed.");
	} else {
		ArenaBuild();
		ReplyToCommand(client, "[KAYTOS] Sky arena built at %.0f %.0f %.0f (%.0f units wide).", g_ArenaPos[0], g_ArenaPos[1], g_ArenaPos[2], g_ArenaHalf * 2.0);
		if (client && IsPlayerAlive(client)) ArenaPut(client, 2);
	}
	return Plugin_Handled;
}
