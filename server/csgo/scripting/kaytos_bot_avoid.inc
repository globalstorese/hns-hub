// ---------------------------------------------------------------------------
// The reflex against running into things. Whatever he had in mind: a look ahead every few ticks with his own body, on the
// ground and in the air. Is something there, he goes round it on the side that costs least. Part of kaytos_bot.sp.
// ---------------------------------------------------------------------------

float g_AvTill[MAXPLAYERS + 1], g_AvDir[MAXPLAYERS + 1];
int g_AvTick[MAXPLAYERS + 1], g_Avoids[2];
ConVar g_cvAvoid;

// how far (0 - 1) he gets from a along direction at (degrees), dist units; the slope of what is there in nm
float AvRay(int c, const float a[3], float at, float dist, float fall, float nm[3])
{
	float b[3];
	b = a;
	b[0] += Cosine(DegToRad(at)) * dist; b[1] += Sine(DegToRad(at)) * dist; b[2] += fall;
	TR_TraceHullFilter(a, b, view_as<float>({ -16.5, -16.5, 0.0 }), view_as<float>({ 16.5, 16.5, 50.0 }), MASK_PLAYERSOLID, Filter_World, c);
	if (TR_StartSolid()) return 1.0;
	if (!TR_DidHit()) return 1.0;
	TR_GetPlaneNormal(null, nm);
	return nm[2] > 0.1 ? 1.0 : TR_GetFraction();              // slopes are for surfing or walking up
}

// in the air: the way he flies when he turns with so many degrees a second. Seconds until he hits something, 9 = he does not
float AvFly(int c, const float p[3], const float v[3], float turn, float time)
{
	float a[3], b[3], at = RadToDeg(ArcTangent2(v[1], v[0])), sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), z = v[2];
	a = p; a[2] += 1.0;
	for (float t = 0.0; t < time; t += 0.09) {
		at += turn * 0.09;
		b = a;
		b[0] += Cosine(DegToRad(at)) * sp * 0.09; b[1] += Sine(DegToRad(at)) * sp * 0.09;
		b[2] += z * 0.09 - 3.24; z -= 72.0;
		TR_TraceHullFilter(a, b, view_as<float>({ -16.3, -16.3, 0.0 }), view_as<float>({ 16.3, 16.3, 50.0 }), MASK_PLAYERSOLID, Filter_World, c);
		if (TR_DidHit()) {
			float nm[3];
			TR_GetPlaneNormal(null, nm);
			if (nm[2] > 0.1 || TR_StartSolid()) return 9.0;           // lands, or a slope
			if (nm[2] < -0.5) { z = 0.0; b[2] = a[2] - 1.0; TR_GetEndPosition(b); b[2] -= 1.0; a = b; continue; }       // his head at the ceiling
			return t + 0.09 * TR_GetFraction();
		}
		a = b;
	}
	return 9.0;
}

void Avoid(int c, float vel[3], int &buttons)
{
	if (!g_cvAvoid.BoolValue || GetEntityMoveType(c) != MOVETYPE_WALK || g_TkOn[c]) return;
	float now = GetGameTime(), p[3], v[3], nm[3];
	if (now < g_WaitTill[c]) return;
	int l = g_Way[c];
	if (l >= 0 && (g_WT[l] == WAY_UP || g_WT[l] == WAY_DOWN || g_WT[l] == WAY_SWIM)) return;
	int e = g_Enemy[c];
	GetClientAbsOrigin(c, p);
	GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), at = RadToDeg(ArcTangent2(v[1], v[0]));
	if (sp < 130.0 || GetEntProp(c, Prop_Data, "m_nWaterLevel") > 1) return;
	if (e && IsClientInGame(e) && GetClientTeam(c) == CS_TEAM_CT) { float q[3]; GetClientAbsOrigin(e, q); if (GetVectorDistance(p, q) < 110.0) return; }
	bool ground = !!(GetEntityFlags(c) & FL_ONGROUND);
	if (ground) {
		if (l >= 0) return;                                          // the run-up of a jump: that has its own line
		if (buttons & IN_JUMP) { g_AvTill[c] = 0.0; return; }
		// a ladder or a ledge that he wants to get to is not in the way
		for (int k = g_At[c] + 1; k < g_PathN[c] && k < g_At[c] + 5; k++) {
			float h[3];
			NodePos(g_Path[c][k], h);
			if (g_PathWay[c][k] >= 0 || (h[2] > p[2] + 17.0 && Flat(p, h) < 90.0)) return;
		}
		float a[3], far = sp * 0.3 + 6.0;
		a = p; a[2] += 18.5;
		if (AvRay(c, a, at, far, 0.0, nm) >= 1.0) return;
		// where he wants to go, and the way nearest to that which is free
		float yaw = DegToRad(g_Yaw[c]), wx = vel[0] * Cosine(yaw) + vel[1] * Sine(yaw), wy = vel[0] * Sine(yaw) - vel[1] * Cosine(yaw), want = at;
		if (g_At[c] + 2 < g_PathN[c]) { float h[3]; int k = g_At[c] + 4 < g_PathN[c] ? g_At[c] + 4 : g_PathN[c] - 1; NodePos(g_Path[c][k], h); if (Flat(p, h) > 24.0) want = RadToDeg(ArcTangent2(h[1] - p[1], h[0] - p[0])); }
		else if (wx * wx + wy * wy > 100.0) want = RadToDeg(ArcTangent2(wy, wx));
		float best = -999.0, bs = FAR, un[3];
		for (int i = 0; i < 13; i++) {
			float off = ((i + 1) / 2) * 15.0 * (i & 1 ? 1.0 : -1.0), dir = want + off;
			if (AvRay(c, a, dir, 75.0, 0.0, un) < 1.0) continue;
			float s = FloatAbs(off) + FloatAbs(Norm(dir - at)) * 0.35;
			if (s < bs) { bs = s; best = dir; }
		}
		if (best < -900.0) {
			// boxed in on that side: stop the part of his speed that goes into it, keep the rest
			float gl0 = SquareRoot(nm[0] * nm[0] + nm[1] * nm[1]);
			if (gl0 < 0.1) return;
			float tx = -nm[1] / gl0, ty = nm[0] / gl0;
			if (tx * v[0] + ty * v[1] < 0.0) { tx = -tx; ty = -ty; }
			best = RadToDeg(ArcTangent2(ty, tx));
		}
		// all his speed into that direction, and out of the wall first
		float x = Cosine(DegToRad(best)), y = Sine(DegToRad(best)), gx = x * 250.0 - v[0], gy = y * 250.0 - v[1], gl = SquareRoot(gx * gx + gy * gy);
		if (gl < 1.0) return;
		buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
		vel[0] = vel[1] = 0.0;
		Look(c, best, 4.0, 540.0, true);
		Wish(c, gx / gl, gy / gl, 450.0, vel, buttons);
		g_Avoids[0]++;
		return;
	}
	if (l >= 0) return;
	// in the air; he sticks to a side once he has chosen it
	if (now < g_AvTill[c]) { AvTurn(c, p, v, at, vel, buttons); return; }
	if (++g_AvTick[c] % 3) return;
	float hit = AvFly(c, p, v, 0.0, 0.62);
	if (hit > 8.0) return;
	float to = 0.0, best = hit + 0.12;
	for (int i = 0; i < 6; i++) {
		float turn = (i < 2 ? 110.0 : i < 4 ? 220.0 : 340.0) * (i & 1 ? 1.0 : -1.0), t = AvFly(c, p, v, turn, 0.55);
		if (g_HopTo[c] >= 0) { float d = Norm(RadToDeg(ArcTangent2(g_HopPos[c][1] - p[1], g_HopPos[c][0] - p[0])) - at); t += d * turn > 0.0 ? 0.6 : 0.0; }
		t -= FloatAbs(turn) * 0.0006;
		if (t > best) { best = t; to = turn; }
	}
	if (to == 0.0) return;
	g_AvDir[c] = to;
	g_AvTill[c] = now + 0.1;
	g_Avoids[1]++;
	AvTurn(c, p, v, at, vel, buttons);
}

void AvTurn(int c, const float p[3], const float v[3], float at, float vel[3], int &buttons)
{
	float x = at + g_AvDir[c] * 0.2;
	buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT);
	vel[0] = vel[1] = 0.0;
	AirMove(c, p, v, p[0] + Cosine(DegToRad(x)) * 300.0, p[1] + Sine(DegToRad(x)) * 300.0, 0.0, 9999.0, vel, buttons);
}

// tests: hanging on a slope without getting anywhere
void SurfWatch(int c)
{
	static float since[MAXPLAYERS + 1], from[MAXPLAYERS + 1][3], said[MAXPLAYERS + 1];
	float p[3], nm[3], now = GetGameTime();
	if (GetEntityMoveType(c) != MOVETYPE_WALK || now < g_WaitTill[c] + 0.5) { since[c] = 0.0; return; }
	GetClientAbsOrigin(c, p);
	bool gr = !!(GetEntityFlags(c) & FL_ONGROUND);
	if (gr) {
		// on the floor, running against the foot of a slope
		bool at;
		for (int k = 0; k < 8 && !at; k++) {
			float b[3], a[3];
			a = p; a[2] += 2.0; b = a; b[0] += Cosine(k * 0.785) * 12.0; b[1] += Sine(k * 0.785) * 12.0;
			TR_TraceHullFilter(a, b, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 45.0 }), MASK_PLAYERSOLID, Filter_World, c);
			if (TR_DidHit() && !TR_StartSolid()) { TR_GetPlaneNormal(null, nm); at = nm[2] > 0.1 && nm[2] < 0.7; }
		}
		if (!at) { since[c] = 0.0; return; }
	}
	else if (!OnSurf(c, p, nm)) { since[c] = 0.0; return; }
	if (since[c] <= 0.0) { since[c] = now; from[c] = p; return; }
	if (now - since[c] < 0.5) return;
	float d = GetVectorDistance(p, from[c]);
	if (d < 70.0 && now - said[c] > 1.0) {
		said[c] = now;
		float v[3];
		GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
		LogToFileEx("addons/sourcemod/logs/kt_bot.log", "HANG at %.0f %.0f %.0f v %.0f %.0f %.0f n %.2f %.2f %.2f way %d hop %d take %d path %d/%d team %d ground %d", p[0], p[1], p[2], v[0], v[1], v[2], nm[0], nm[1], nm[2], g_Way[c], g_HopTo[c], g_TkOn[c], g_At[c], g_PathN[c], GetClientTeam(c), gr);
	}
	since[c] = now; from[c] = p;
}

// No speed left on a slope: the key into it would only hold him up there. Off it, down, and on.
void LetGo(int c, float vel[3], int &buttons)
{
	float now = GetGameTime(), p[3], v[3], nm[3];
	if (GetEntityFlags(c) & FL_ONGROUND || GetEntityMoveType(c) != MOVETYPE_WALK) { g_HangAt[c] = 0.0; g_GoTill[c] = 0.0; return; }
	GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", v);
	if (now >= g_GoTill[c]) {
		if (GetVectorLength(v) > 120.0) { g_HangAt[c] = 0.0; return; }
		GetClientAbsOrigin(c, p);
		if (!OnSurf(c, p, nm)) { g_HangAt[c] = 0.0; return; }
		if (g_HangAt[c] <= 0.0) { g_HangAt[c] = now; return; }
		if (now - g_HangAt[c] < 0.12) return;
		g_HangAt[c] = 0.0;
		g_GoTill[c] = now + 0.6;
		g_AvDir[c] = RadToDeg(ArcTangent2(nm[1], nm[0]));
		g_TkOn[c] = false;
		if (g_Way[c] >= 0) Result(c, false, "hung");
		g_PathN[c] = 0; g_HopTo[c] = -1; g_NextPlan[c] = 0.0;
	}
	buttons &= ~(IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT | IN_DUCK);
	vel[0] = vel[1] = 0.0;
	Look(c, g_AvDir[c], 10.0, 420.0, true);
	Wish(c, Cosine(DegToRad(g_AvDir[c])), Sine(DegToRad(g_AvDir[c])), 450.0, vel, buttons);
}
