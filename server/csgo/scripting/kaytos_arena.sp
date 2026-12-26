// KAYTOS sky arena (CS:GO): an Aztec-temple colosseum floating high up inside every map, built
// while the server runs from CS:GO's own models (no map edits). Team knife rounds are fought up
// there: the queue's 5v5 knife battle that decides who starts as T, and any /kf knife round.
// Carved stone floor, a ring of stone arches, Phoenix banners on the T side, stepped stands with
// benches and a crowd, red light over the T half and blue over the CT half, floodlights. The
// decoration is not solid (players collide with a few invisible walls), and everything only
// exists during the knife round, so it costs nothing during the mix.
//
// Included by kaytos_core.sp.

#define ARENA_HALF      320.0     // half the floor width (640 x 640 units)
#define ARENA_WALL      192.0     // wall height
#define ARENA_HEADROOM  300.0     // floor this far under the ceiling / sky (the arches are 260 tall)
#define ARENA_OUTER     320.0     // the arches and stands reach this far past the floor edge
#define TILE            128.0

bool g_ArenaFound;                // a place for the arena was found on this map
float g_ArenaPos[3];              // floor centre (top of the floor)
float g_ArenaHalf = ARENA_HALF;
bool g_ArenaUp;                   // built right now
ArrayList g_ArenaCrowd;           // audience figures in the stands (entity refs)
ConVar g_cvCrowd, g_cvCrowdAnim;

// The audience: CS:GO's civilian models, which have real idle animations
char g_CrowdModels[][] = {
	"models/hostage/hostage.mdl",
	"models/hostage/hostage_varianta.mdl",
	"models/hostage/hostage_variantb.mdl",
	"models/hostage/hostage_variantc.mdl"
};
char g_CrowdAnims[][] = { "Idle", "Waiting" };

#define MDL_TILE    "models/props/de_aztec/hr_aztec/aztec_sculpture/aztec_sculpture_floor_relief_edge_128x128_01.mdl"
#define MDL_RELIEF  "models/props/de_aztec/hr_aztec/aztec_sculpture/aztec_sculpture_floor_relief_siteb_01.mdl"
#define MDL_ARCH    "models/props/de_dust/hr_dust/dust_arches/hotel_arch001.mdl"
#define MDL_BENCH   "models/props/de_mirage/bench_a.mdl"
#define MDL_FLAG    "models/props/coop_cementplant/phoenix/phoenix_flag.mdl"
#define MDL_FLOOD   "models/props/cs_assault/floodlight01_on.mdl"
int g_ArenaEnts[5] = { INVALID_ENT_REFERENCE, ... };
Handle g_hArenaDraw;

void ArenaInit() {
	g_ArenaCrowd = new ArrayList();
	g_cvCrowd = CreateConVar("kt_arena_crowd", "1", "Audience in the stands around the sky arena (0 = stands only)", _, true, 0.0, true, 1.0);
	g_cvCrowdAnim = CreateConVar("kt_arena_crowd_anim", "", "Animation the whole audience plays (empty = a mix of Idle and Waiting)");
}

void ArenaMapStart() {
	for (int i = 0; i < sizeof(g_CrowdModels); i++) PrecacheModel(g_CrowdModels[i]);
	PrecacheModel(MDL_TILE); PrecacheModel(MDL_RELIEF); PrecacheModel(MDL_ARCH);
	PrecacheModel(MDL_BENCH); PrecacheModel(MDL_FLAG); PrecacheModel(MDL_FLOOD);
	PrecacheModel("materials/sprites/light_glow03.vmt");
	g_ArenaCrowd.Clear();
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
	float halves[3] = { ARENA_HALF, 256.0, 192.0 };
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
	float outer = half + ARENA_OUTER;
	mins[0] = -outer; mins[1] = -outer; mins[2] = -24.0;
	maxs[0] = outer; maxs[1] = outer; maxs[2] = 272.0;
	a[0] = x; a[1] = y; a[2] = z;
	b = a;
	b[2] += 1.0;
	TR_TraceHullFilter(a, b, mins, maxs, MASK_PLAYERSOLID, Arena_TraceWorld);
	if (TR_DidHit() || TR_StartSolid()) return false;
	// every corner (and the stands around) has to be inside the map, not out in the void above it
	for (int cx = -1; cx <= 1; cx += 2) {
		for (int cy = -1; cy <= 1; cy += 2) {
			for (int cz = 0; cz <= 1; cz++) {
				b[0] = x + outer * float(cx); b[1] = y + outer * float(cy); b[2] = z + (cz ? 260.0 : 4.0);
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
	// collision: an invisible floor and walls (the stone you see is decoration)
	g_ArenaEnts[0] = ArenaBox(x - h, y - h, z - 16.0, x + h, y + h, z);
	g_ArenaEnts[1] = ArenaBox(x - h - w, y - h, z, x - h, y + h, z + ARENA_WALL);
	g_ArenaEnts[2] = ArenaBox(x + h, y - h, z, x + h + w, y + h, z + ARENA_WALL);
	g_ArenaEnts[3] = ArenaBox(x - h - w, y - h - w, z, x + h + w, y - h, z + ARENA_WALL);
	g_ArenaEnts[4] = ArenaBox(x - h - w, y + h, z, x + h + w, y + h + w, z + ARENA_WALL);
	g_ArenaUp = true;
	ColosseumBuild();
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

// One piece of decoration (not solid, no shadows), removed with the arena.
int Deco(const char[] model, float px, float py, float pz, float yaw, const char[] anim = "") {
	float p[3], a[3];
	p[0] = px; p[1] = py; p[2] = pz;
	if (TR_PointOutsideWorld(p)) return -1;
	int ent = CreateEntityByName("prop_dynamic_override");
	if (ent == -1) return -1;
	DispatchKeyValue(ent, "model", model);
	DispatchKeyValue(ent, "solid", "0");
	DispatchKeyValue(ent, "disableshadows", "1");
	DispatchKeyValue(ent, "disablereceiveshadows", "1");
	DispatchKeyValue(ent, "DisableBoneFollowers", "1");
	DispatchKeyValue(ent, "targetname", "kaytos_arena");
	if (anim[0]) DispatchKeyValue(ent, "DefaultAnim", anim);
	DispatchSpawn(ent);
	a[1] = yaw;
	TeleportEntity(ent, p, a, NULL_VECTOR);
	g_ArenaCrowd.Push(EntIndexToEntRef(ent));
	return ent;
}

void Glow(float px, float py, float pz, const char[] color, const char[] scale) {
	float p[3];
	p[0] = px; p[1] = py; p[2] = pz;
	int ent = CreateEntityByName("env_sprite");
	if (ent == -1) return;
	DispatchKeyValue(ent, "model", "materials/sprites/light_glow03.vmt");
	DispatchKeyValue(ent, "rendermode", "9");
	DispatchKeyValue(ent, "renderamt", "200");
	DispatchKeyValue(ent, "rendercolor", color);
	DispatchKeyValue(ent, "scale", scale);
	DispatchKeyValue(ent, "GlowProxySize", "16");
	DispatchKeyValue(ent, "spawnflags", "1");
	DispatchSpawn(ent);
	TeleportEntity(ent, p, NULL_VECTOR, NULL_VECTOR);
	AcceptEntityInput(ent, "ShowSprite");
	g_ArenaCrowd.Push(EntIndexToEntRef(ent));
}

void Light(float px, float py, float pz, const char[] color, float dist) {
	float p[3], a[3];
	p[0] = px; p[1] = py; p[2] = pz;
	a[0] = 90.0;   // pointing down
	int ent = CreateEntityByName("light_dynamic");
	if (ent == -1) return;
	char d[16];
	FloatToString(dist, d, sizeof(d));
	DispatchKeyValue(ent, "_light", color);
	DispatchKeyValue(ent, "brightness", "3");
	DispatchKeyValue(ent, "distance", d);
	DispatchKeyValue(ent, "_inner_cone", "60");
	DispatchKeyValue(ent, "_cone", "75");
	DispatchKeyValue(ent, "spotlight_radius", "500");
	DispatchKeyValue(ent, "style", "0");
	DispatchSpawn(ent);
	TeleportEntity(ent, p, a, NULL_VECTOR);
	AcceptEntityInput(ent, "TurnOn");
	g_ArenaCrowd.Push(EntIndexToEntRef(ent));
}

// The colosseum (piece sizes measured from the models on the server).
void ColosseumBuild() {
	float x = g_ArenaPos[0], y = g_ArenaPos[1], z = g_ArenaPos[2], h = g_ArenaHalf;
	int n = RoundToFloor(h * 2.0 / TILE);
	// floor: carved Aztec tiles (top 5.2 above origin) and the big relief in the middle
	for (int i = 0; i < n; i++) {
		for (int j = 0; j < n; j++) {
			Deco(MDL_TILE, x - h + TILE * 0.5 + TILE * float(i), y - h + TILE * 0.5 + TILE * float(j), z - 5.2, 90.0 * float((i + j) % 4));
		}
	}
	if (n >= 3) Deco(MDL_RELIEF, x, y, z - 6.1, 0.0);
	// ring of stone arches just outside the floor (origin at mid height: +128)
	char anim[64];
	g_cvCrowdAnim.GetString(anim, sizeof(anim));
	for (int side = 0; side < 4; side++) {
		for (int k = 0; k < n; k++) {
			float o = -h + TILE * 0.5 + TILE * float(k);
			float ax, ay, yaw;
			switch (side) {
				case 0: { ax = x - h - 8.0; ay = y + o; yaw = 0.0; }
				case 1: { ax = x + h + 8.0; ay = y + o; yaw = 180.0; }
				case 2: { ax = x + o; ay = y - h - 8.0; yaw = 90.0; }
				default: { ax = x + o; ay = y + h + 8.0; yaw = 270.0; }
			}
			Deco(MDL_ARCH, ax, ay, z + 128.2, yaw);
			// Phoenix banners on every other T-side arch, facing the fight
			if (side == 0 && k % 2 == 1) Deco(MDL_FLAG, ax + 20.0, ay, z + 170.0, 0.0);
		}
	}
	// stands: two stepped stone tiers on every side, benches, and the crowd
	int crowdN;
	for (int tier = 0; tier < 2; tier++) {
		float d = h + 56.0 + TILE * float(tier) + TILE * 0.5;      // tier centre line
		float tz = z + 24.0 + 48.0 * float(tier);                  // tier floor
		float len = d + TILE * 0.5;                                // half length of the side
		int m = RoundToCeil(len * 2.0 / TILE);
		for (int side = 0; side < 4; side++) {
			float yawIn = side == 0 ? 0.0 : side == 1 ? 180.0 : side == 2 ? 90.0 : 270.0;
			for (int k = 0; k < m; k++) {
				float o = -len + TILE * 0.5 + TILE * float(k);
				float px = side == 0 ? x - d : side == 1 ? x + d : x + o;
				float py = side < 2 ? y + o : (side == 2 ? y - d : y + d);
				Deco(MDL_TILE, px, py, tz - 5.2, 90.0 * float(k % 4));
				// a bench on every other tile, a few spectators on the rest
				if (k % 2 == 0 && FloatAbs(o) < len - TILE) {
					Deco(MDL_BENCH, px, py, tz + 14.2, yawIn + 90.0);
				} else if (g_cvCrowd.BoolValue) {
					for (int s2 = 0; s2 < 2; s2++) {
						if (GetRandomInt(0, 9) < 3) continue;
						float off = (s2 == 0 ? -30.0 : 30.0) + GetRandomFloat(-8.0, 8.0);
						float cx = side < 2 ? px + GetRandomFloat(-14.0, 14.0) : px + off;
						float cy = side < 2 ? py + off : py + GetRandomFloat(-14.0, 14.0);
						Deco(g_CrowdModels[crowdN % sizeof(g_CrowdModels)], cx, cy, tz, yawIn + GetRandomFloat(-20.0, 20.0),
							anim[0] ? anim : g_CrowdAnims[GetRandomInt(0, sizeof(g_CrowdAnims) - 1)]);
						crowdN++;
					}
				}
			}
		}
	}
	// lights: red over the T half, blue over the CT half, warm floodlights on the corners
	Light(x - h * 0.5, y, z + 240.0, "255 70 60 255", 520.0);
	Light(x + h * 0.5, y, z + 240.0, "70 130 255 255", 520.0);
	for (int cx = -1; cx <= 1; cx += 2) {
		for (int cy = -1; cy <= 1; cy += 2) {
			float fx = x + (h + 8.0) * float(cx), fy = y + (h + 8.0) * float(cy);
			Deco(MDL_FLOOD, fx, fy, z + 262.0, cx < 0 ? (cy < 0 ? 45.0 : 315.0) : (cy < 0 ? 135.0 : 225.0));
			Glow(fx, fy, z + 262.0, "255 220 160", "0.8");
		}
	}
}

public Action Timer_ArenaDraw(Handle t) {
	if (!g_ArenaUp) {
		g_hArenaDraw = null;
		return Plugin_Stop;
	}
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
