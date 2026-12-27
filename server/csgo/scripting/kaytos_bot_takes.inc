// ---------------------------------------------------------------------------
// Hard jumps the way a player did them: every command of the run-up and the flight - where he was, how he held the
// mouse, which keys - and played again by the bot. Only for learned moves. Part of kaytos_bot.sp.
// Kept in data/kt_bots/<map>.takes
// ---------------------------------------------------------------------------

#define TAKES 500
#define TAKE_LEN 640                    // commands: the run-up, and a flight or a surf of up to 3.5 s
#define RING 700
#define RUNUP 170

int g_TkN, g_TkWay[TAKES], g_TkLen[TAKES], g_TkOff[TAKES];          // the way it is for, commands, the first one in the air
int g_TkD[TAKES][TAKE_LEN * 5];                                      // x y z (1/16 unit), yaw (1/100 degree), keys
bool g_TkSurf[TAKES];
// A surf that ends a little beside it: he tries it a bit higher or lower on the slope, turned a bit more or less, and
// keeps what came nearest. 0 = height on the slope, 1 = degrees
bool g_TkWait[TAKES], g_TkWaitTry[MAXPLAYERS + 1];          // lands later than the player did: wait for the ground, or carry on without the copy
float g_TkFix[TAKES][2], g_TkNear[TAKES], g_TkTry[MAXPLAYERS + 1][2];
float g_TkE[3];                    // how far off he was when it ended
int g_TakeOf[MAXMOVES] = { -1, ... };
int g_RgD[TRAILS][RING * 5], g_RgAt[TRAILS], g_RgN[TRAILS];

bool g_TkOn[MAXPLAYERS + 1];
int g_TkI[MAXPLAYERS + 1], g_TkPhase[MAXPLAYERS + 1], g_TkAgain[MAXPLAYERS + 1], g_TkUse[MAXPLAYERS + 1];
int g_TkLate[MAXPLAYERS + 1];
float g_TkFrom[MAXPLAYERS + 1][3], g_TkTurn[MAXPLAYERS + 1];
int g_TkPlayed, g_TkMade, g_TkFlown;

void RingPut(int c, const float p[3], float yaw, int keys, bool ground)
{
	int o = g_RgAt[c] * 5;
	for (int i = 0; i < 3; i++) g_RgD[c][o + i] = RoundToNearest(p[i] * 16.0);
	g_RgD[c][o + 3] = RoundToNearest(yaw * 100.0);
	g_RgD[c][o + 4] = keys & 63 | (ground ? 1024 : 0);
	g_RgAt[c] = (g_RgAt[c] + 1) % RING;
	if (g_RgN[c] < RING) g_RgN[c]++;
}

// He just came down from this move: keep how he did it, if it is a hard one and there is nothing better
void KeepTake(int c, int l)
{
	int q = g_WX[l];
	bool shown = Teaching(c);
	if (l < g_BaseL || g_WT[l] != WAY_MOVE || (g_WV[l] > 300.0 && !shown)) return;
	int tries = WayTries(l), have = g_TakeOf[q];
	if (!shown && g_WV[l] < 235.0 && (tries < 3 || WayRate(l) > 0.6)) return;
	if (!shown && have >= 0 && !(g_Try[l][0] >= 8 && g_Ok[l][0] * 3 < g_Try[l][0])) return;            // the old one works, or is not tried yet
	// back from the landing: the flight, then the run on the ground before it
	int n = g_RgN[c], k = 1, air, run;
	while (k < n && !(g_RgD[c][((g_RgAt[c] - 1 - k + RING * 2) % RING) * 5 + 4] & 1024)) { k++; air++; }
	// with the hops before it, back to where he ran on the ground no faster than one can run
	int calm;
	while (k < n && run < (shown ? TAKE_LEN - air - 2 : RUNUP) && calm < 26) {
		int o = ((g_RgAt[c] - 1 - k + RING * 2) % RING) * 5, b = ((g_RgAt[c] - 2 - k + RING * 2) % RING) * 5;
		float dx = float(g_RgD[c][o] - g_RgD[c][b]) / 16.0 / g_Dt, dy = float(g_RgD[c][o + 1] - g_RgD[c][b + 1]) / 16.0 / g_Dt;
		calm = g_RgD[c][o + 4] & 1024 && dx * dx + dy * dy < 70000.0 ? calm + 1 : 0;
		k++; run++;
	}
	if (calm < 12 || run < 20 || air < 30 || air + run + 1 > TAKE_LEN) return;
	int t = have;
	if (t < 0) {
		if (g_TkN < TAKES) t = g_TkN++;
		else {
			float worst = 2.0;
			for (int i = 0; i < TAKES; i++) { int w = g_TkWay[i]; float r = w < 0 ? -1.0 : g_Try[w][0] > 5 ? float(g_Ok[w][0]) / g_Try[w][0] : 0.9; if (r < worst) { worst = r; t = i; } }
			if (worst > 0.5) return;
			if (g_TkWay[t] >= 0) g_TakeOf[g_WX[g_TkWay[t]]] = -1;
		}
	}
	int len = run + air + 1;
	for (int i = 0; i < len; i++) { int o = ((g_RgAt[c] - len + i + RING * 2) % RING) * 5; for (int j = 0; j < 5; j++) g_TkD[t][i * 5 + j] = g_RgD[c][o + j]; }
	g_TkWay[t] = l; g_TkLen[t] = len; g_TkOff[t] = run;
	g_TakeOf[q] = t;
	g_TkFix[t][0] = g_TkFix[t][1] = g_TkNear[t] = 0.0; g_TkWait[t] = false;
	g_TkSurf[t] = TakeSurfs(t);
	g_Try[l][0] = g_Ok[l][0] = 0;                                      // the first way to do it is this one now
	for (int i = 1; i <= MaxClients; i++) if (g_TkOn[i] && g_TkUse[i] == t) g_TkOn[i] = false;
	g_Dirty = true;
}

void TakeAt(int t, int i, float p[3])
{
	if (i < 0) i = 0;
	if (i >= g_TkLen[t]) i = g_TkLen[t] - 1;
	for (int j = 0; j < 3; j++) p[j] = g_TkD[t][i * 5 + j] / 16.0;
}

void TakeVel(int t, int i, float v[3])
{
	float a[3], b[3];
	if (i < 1) i = 1;
	TakeAt(t, i + 1, b); TakeAt(t, i - 1, a);
	SubtractVectors(b, a, v);
	ScaleVector(v, 0.5 / g_Dt);
}

// Does this copy ride a surf? (a slope too steep to stand on, touched for a while)
bool TakeSurfs(int t)
{
	float p[3], dn[3], nm[3];
	int hit;
	for (int i = g_TkOff[t] + 6; i < g_TkLen[t] - 4; i += 6) {
		TakeAt(t, i, p);
		dn = p; dn[2] -= 5.0;
		TR_TraceHullFilter(p, dn, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 45.0 }), MASK_PLAYERSOLID, Filter_World, 0);
		if (!TR_DidHit() || TR_StartSolid()) continue;
		TR_GetPlaneNormal(null, nm);
		if (nm[2] > 0.05 && nm[2] < 0.7) hit++;
	}
	return hit >= 3;
}

// traces only work once the map is up: a few a tick after loading
int g_TkLook;
void LookTakes() { for (int k = 0; k < 2 && g_TkLook < g_TkN; k++, g_TkLook++) g_TkSurf[g_TkLook] = g_TkWay[g_TkLook] >= 0 && TakeSurfs(g_TkLook); }

// On a slope too steep to stand on. nm = which way it faces.
bool OnSurf(int c, const float p[3], float nm[3])
{
	float dn[3];
	dn = p; dn[2] -= 5.0;
	TR_TraceHullFilter(p, dn, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 45.0 }), MASK_PLAYERSOLID, Filter_World, c);
	if (!TR_DidHit() || TR_StartSolid()) return false;
	TR_GetPlaneNormal(null, nm);
	return nm[2] > 0.05 && nm[2] < 0.7;
}

// Ride it: the key into the slope, the eyes along the way he goes - and off it before a wall comes, with the speed.
int g_Rides, g_RidesOff;
// The key on a slope: towards it, but always across the way he flies. Straight into the slope it would work against
// his own speed and take all of it out within a few ticks - that is what made them drop off every ramp.
void Press(int c, const float v[3], const float nm[3], float vel[3], int &buttons)
{
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]), h = SquareRoot(nm[0] * nm[0] + nm[1] * nm[1]);
	if (sp < 60.0 || h < 0.01) { Wish(c, -nm[0] / h, -nm[1] / h, 450.0, vel, buttons); return; }
	float x = -v[1] / sp, y = v[0] / sp;
	if (x * nm[0] + y * nm[1] > 0.0) { x = -x; y = -y; }
	Wish(c, x, y, 450.0, vel, buttons);
}

void TakeResult(int c, int l, bool ok, float dist)
{
	if (g_WT[l] != WAY_MOVE || g_TakeOf[g_WX[l]] < 0 || !g_Practice[c] || g_TkPhase[c] < 2) return;
	int t = g_TakeOf[g_WX[l]];
	if (!g_TkSurf[t] || g_TkUse[c] != t) return;
	float d = ok ? dist * 0.1 : 50.0 + dist;
	if (g_TkNear[t] <= 0.0 || d < g_TkNear[t] * 0.97) {
		g_TkNear[t] = d;
		g_TkFix[t][0] = g_TkTry[c][0]; g_TkFix[t][1] = g_TkTry[c][1]; g_TkWait[t] = g_TkWaitTry[c];
	} else if (!ok && g_TkNear[t] < 50.0) g_TkNear[t] += 2.0;               // luck last time? then he looks on
}

void Ride(int c, const float p[3], const float v[3], const float nm[3], float vel[3], int &buttons)
{
	float h = SquareRoot(nm[0] * nm[0] + nm[1] * nm[1]), x = nm[0] / h, y = nm[1] / h, sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	float ax = -y, ay = x;                                   // along the slope, the way he already goes
	if (ax * v[0] + ay * v[1] < 0.0) { ax = -ax; ay = -ay; }
	float to[3], from[3], wall[3];
	from = p; from[2] += 4.0; from[0] += x * 2.0; from[1] += y * 2.0;
	to = from;
	float far = sp * 0.42 > 70.0 ? sp * 0.42 : 70.0;
	to[0] += ax * far; to[1] += ay * far; to[2] += v[2] * 0.2;
	TR_TraceHullFilter(from, to, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 45.0 }), MASK_PLAYERSOLID, Filter_World, c);
	bool off;
	if (TR_DidHit() && !TR_StartSolid()) { TR_GetPlaneNormal(null, wall); off = wall[2] < 0.3 && wall[0] * ax + wall[1] * ay < -0.5; }
	Look(c, RadToDeg(ArcTangent2(ay, ax)), 6.0, 420.0, true);
	g_Turn[c] = 0.0;
	if (off) { g_RidesOff++; Wish(c, x * 0.95 + ax * 0.3, y * 0.95 + ay * 0.3, 450.0, vel, buttons); }        // a wall is coming: away from the slope
	else { g_Rides++; Press(c, v, nm, vel, buttons); }
}

public Action Cmd_Takes(int args)
{
	for (int t = 0; t < g_TkN; t++) {
		int l = g_TkWay[t];
		if (l < 0) continue;
		float a[3], b[3];
		NodePos(g_WA[l], a); NodePos(g_WB[l], b);
		bool sf = TakeSurfs(t);
		if (args && !sf) continue;
		LogToFileEx("addons/sourcemod/logs/kt_bot.log", "COPY %d way %d v%.0f %s run %d flight %d from %.0f %.0f %.0f to %.0f %.0f %.0f tries %d ok %d | %d/%d %d/%d", t, l, g_WV[l], sf ? "SURF" : "jump", g_TkOff[t], g_TkLen[t] - g_TkOff[t], a[0], a[1], a[2], b[0], b[1], b[2], g_Try[l][0], g_Ok[l][0], g_Ok[l][1], g_Try[l][1], g_Ok[l][2], g_Try[l][2]);
	}
	return Plugin_Handled;
}

bool TakeStart(int c, int l)
{
	g_TkOn[c] = false;
	int t = g_TakeOf[g_WX[l]];
	if (t < 0 || g_TkWay[t] != l) return false;
	g_TkTry[c][0] = g_TkFix[t][0]; g_TkTry[c][1] = g_TkFix[t][1]; g_TkWaitTry[c] = g_TkWait[t];
	if (g_Practice[c] && g_TkSurf[t] && g_Try[l][0] > 1 && g_Ok[l][0] * 10 < g_Try[l][0] * 8 && GetURandomFloat() < 0.85) {
		if (GetURandomFloat() < 0.4) g_TkWaitTry[c] = !g_TkWait[t];
		float wide = g_TkNear[t] > 0.0 && g_TkNear[t] < 90.0 ? 0.5 : 1.0;
		g_TkTry[c][0] += TuneGauss() * 7.0 * wide; g_TkTry[c][1] += TuneGauss() * 2.5 * wide;
		for (int k = 0; k < 2; k++) { float m = k ? 9.0 : 30.0; if (g_TkTry[c][k] > m) g_TkTry[c][k] = m; else if (g_TkTry[c][k] < -m) g_TkTry[c][k] = -m; }
	}
	float v[3], p[3], a[3];
	int i;
	for (i = 0; i < g_TkOff[t] - 14; i++) { if (!(g_TkD[t][i * 5 + 4] & 1024) || !(g_TkD[t][(i + 5) * 5 + 4] & 1024)) continue; TakeVel(t, i, v); float w[3]; TakeVel(t, i + 6, w); if (w[0] * w[0] + w[1] * w[1] < 900.0) continue; if (SquareRoot(v[0] * v[0] + v[1] * v[1]) < 262.0) break; }     // not the part where he stood still
	if (i >= g_TkOff[t] - 14) return false;                             // he came in faster than one can run
	if (!g_Practice[c]) {
		// In a game: get into his run-up at a point that lies ahead, the way he runs anyway. None there: no copy.
		float at[3], cv[3], w[3], bs = 170.0;
		GetClientAbsOrigin(c, at); GetEntPropVector(c, Prop_Data, "m_vecAbsVelocity", cv);
		float cs = SquareRoot(cv[0] * cv[0] + cv[1] * cv[1]);
		int best = -1;
		for (int k = i; k < g_TkOff[t] - 14; k += 2) {
			if (!(g_TkD[t][k * 5 + 4] & 1024)) continue;
			TakeAt(t, k, p); TakeVel(t, k, w);
			float ws = SquareRoot(w[0] * w[0] + w[1] * w[1]), x = p[0] - at[0], y = p[1] - at[1], d = SquareRoot(x * x + y * y);
			if (ws < 60.0 || ws > 268.0 || d < 14.0 || d > bs || FloatAbs(p[2] - at[2]) > 24.0) continue;
			if ((x * w[0] + y * w[1]) / (d * ws) < 0.88 || (cs > 100.0 && (cv[0] * w[0] + cv[1] * w[1]) / (cs * ws) < 0.5) || FloatAbs(cs - ws) > d * 2.0 + 30.0) continue;
			bs = d; best = k;
		}
		if (best < 0) return false;
		TakeAt(t, best, p); TakeVel(t, best, v);
		float hs = SquareRoot(v[0] * v[0] + v[1] * v[1]);
		g_TkI[c] = best; g_TkUse[c] = t; g_TkPhase[c] = 1; g_TkAgain[c] = 1; g_TkLate[c] = 0;
		g_Dir[c][0] = v[0] / hs; g_Dir[c][1] = v[1] / hs; g_Dir[c][2] = 0.0;
		g_TkFrom[c] = p;
		g_TkOn[c] = true;
		return true;
	}
	TakeAt(t, i, p); TakeVel(t, i, v);
	float sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	g_TkI[c] = i; g_TkUse[c] = t; g_TkPhase[c] = 0; g_TkAgain[c] = g_TkLate[c] = 0;
	g_Dir[c][0] = g_Dir[c][1] = g_Dir[c][2] = 0.0;
	if (sp > 40.0) { g_Dir[c][0] = v[0] / sp; g_Dir[c][1] = v[1] / sp; } else { float y = DegToRad(g_TkD[t][i * 5 + 3] / 100.0); g_Dir[c][0] = Cosine(y); g_Dir[c][1] = Sine(y); }
	g_TkFrom[c] = p;
	for (float d = sp > 40.0 ? sp * 0.3 : 0.0; d > 8.0; d -= 12.0) { a = p; a[0] -= g_Dir[c][0] * d; a[1] -= g_Dir[c][1] * d; if (NodeAt(a) >= 0 && WalkLine(a, p)) {
		// not into a wall: as far back as his body fits
		float up[3], bk[3];
		up = p; bk = a; up[2] += 18.0; bk[2] += 18.0;
		TR_TraceHullFilter(bk, bk, view_as<float>({ -16.0, -16.0, 0.0 }), view_as<float>({ 16.0, 16.0, 50.0 }), MASK_PLAYERSOLID, Filter_World, c);
		if (!TR_StartSolid() && !TR_DidHit()) { g_TkFrom[c] = a; break; }
		TR_TraceHullFilter(up, bk, view_as<float>({ -16.5, -16.5, 0.0 }), view_as<float>({ 16.5, 16.5, 50.0 }), MASK_PLAYERSOLID, Filter_World, c);
		if (TR_DidHit() && !TR_StartSolid()) { TR_GetEndPosition(bk); a[0] = bk[0] + g_Dir[c][0] * 1.5; a[1] = bk[1] + g_Dir[c][1] * 1.5; }
		g_TkFrom[c] = a; break;
	} }
	g_TkOn[c] = true;
	return true;
}

void AirKeys(int c, float yaw, float f, float s, float vel[3], int &buttons)
{
	g_Yaw[c] = Norm(yaw);
	vel[0] = f; vel[1] = s;
	if (f > 0.0) buttons |= IN_FORWARD; else if (f < 0.0) buttons |= IN_BACK;
	if (s > 0.0) buttons |= IN_MOVERIGHT; else if (s < 0.0) buttons |= IN_MOVELEFT;
}

// a few degrees more or less, towards where he was at that moment
float Lean(const float v[3], float sp, float ex, float ey)
{
	if (sp < 60.0) return 0.0;
	float at = ArcTangent2(v[1], v[0]), lean = (-Sine(at) * ex + Cosine(at) * ey) * 0.25;
	return lean > 3.0 ? 3.0 : lean < -3.0 ? -3.0 : lean;
}

int g_TkWhy[10];
bool TakeStop(int c, int why)
{
	g_TkOn[c] = false;
	g_TkWhy[why]++;
	if (g_cvDebug.IntValue && why != 7) LogToFileEx("addons/sourcemod/logs/kt_bot.log", "TAKE %d stop %d at %d of %d (%d) way %d v%.0f%s off %.0f %.0f %.0f", g_TkUse[c], why, g_TkI[c], g_TkOff[g_TkUse[c]], g_TkLen[g_TkUse[c]], g_Way[c], g_WV[g_Way[c]], g_TkSurf[g_TkUse[c]] ? " SURF" : "", g_TkE[0], g_TkE[1], g_TkE[2]);
	return false;
}

// one tick of it; false: carry on without the copy
bool TakePlay(int c, const float p[3], const float v[3], bool ground, float vel[3], int &buttons)
{
	int t = g_TkUse[c], i = g_TkI[c], off = g_TkOff[t];
	float q[3], w[3], sp = SquareRoot(v[0] * v[0] + v[1] * v[1]);
	TakeAt(t, i, q);
	if (g_cvDebug.IntValue && g_Way[c] == g_OnlyWay && g_TkPhase[c] < 2 && GetGameTickCount() % 16 == 0) { float mn[3], hi[3]; GetClientMins(c, mn); GetClientMaxs(c, hi); TR_TraceHullFilter(p, p, mn, hi, MASK_PLAYERSOLID, Filter_World, c); LogToFileEx("addons/sourcemod/logs/kt_bot.log", "PRE ph %d i %d p %.1f %.1f %.1f v %.0f %.0f %.0f ground %d from %.1f %.1f %.1f q %.1f %.1f %.1f dir %.2f %.2f solid %d move %d", g_TkPhase[c], i, p[0], p[1], p[2], v[0], v[1], v[2], ground, g_TkFrom[c][0], g_TkFrom[c][1], g_TkFrom[c][2], q[0], q[1], q[2], g_Dir[c][0], g_Dir[c][1], TR_StartSolid(), GetEntityMoveType(c)); }
	if (g_TkPhase[c] < 2 && !ground) return true;
	if (g_TkPhase[c] == 0) {
		// to where the run begins
		if (Flat(p, g_TkFrom[c]) < 14.0) g_TkPhase[c] = 1;
		else { WalkTo(c, p, v, g_TkFrom[c], vel, buttons); return true; }
	}
	if (g_TkPhase[c] == 1) {
		// in on his line, with his speed
		float x = p[0] - q[0], y = p[1] - q[1], along = x * g_Dir[c][0] + y * g_Dir[c][1], lx = x - g_Dir[c][0] * along, ly = y - g_Dir[c][1] * along, side = SquareRoot(lx * lx + ly * ly);
		TakeVel(t, i, w);
		float his = SquareRoot(w[0] * w[0] + w[1] * w[1]);
		if (along > -sp * g_Dt * 0.6 - 0.5) {
			if (side < 9.0 && FloatAbs(sp - his) < 45.0) { g_TkPhase[c] = 2; g_TkPlayed++; }
			else if (++g_TkAgain[c] < 2) { g_TkPhase[c] = 0; return true; }
			else { return TakeStop(c, 1); }
		} else {
			float gx = g_Dir[c][0] * 60.0 - lx * 3.0, gy = g_Dir[c][1] * 60.0 - ly * 3.0, gl = SquareRoot(gx * gx + gy * gy);
			Look(c, g_TkD[t][i * 5 + 3] / 100.0, 4.0, 500.0, true);
			if (sp < his + 6.0) Wish(c, gx / gl, gy / gl, 450.0, vel, buttons);
			return true;
		}
	}
	int k = g_TkD[t][i * 5 + 4];
	float yaw = g_TkD[t][i * 5 + 3] / 100.0, now = GetGameTime(), ex, ey;
	float f = (k & 1 ? 450.0 : 0.0) - (k & 2 ? 450.0 : 0.0), s = (k & 8 ? 450.0 : 0.0) - (k & 4 ? 450.0 : 0.0);
	g_Pitch[c] += (6.0 - g_Pitch[c]) * 6.0 * g_Dt;
	// a hop in the run-up: his ground is my ground, give or take a tick or three
	if (i < off) {
		if (k & 1024 && !ground) { if (++g_TkLate[c] < (g_TkWaitTry[c] ? 40 : 6)) { AirKeys(c, yaw, f, s, vel, buttons); return true; } return TakeStop(c, 6); }
		if (!(k & 1024) && ground && i > 0 && !(g_TkD[t][(i - 1) * 5 + 4] & 1024)) {
			int j = i;
			while (j < off && !(g_TkD[t][j * 5 + 4] & 1024)) j++;
			if (j - i > 6 || j >= off) { return TakeStop(c, 2); }
			i = g_TkI[c] = j;
			k = g_TkD[t][i * 5 + 4]; yaw = g_TkD[t][i * 5 + 3] / 100.0;
			f = (k & 1 ? 450.0 : 0.0) - (k & 2 ? 450.0 : 0.0); s = (k & 8 ? 450.0 : 0.0) - (k & 4 ? 450.0 : 0.0);
		}
		if (g_TkLate[c] >= 6) {
			// down at last: go on from the place on his line that is nearest
			float bd = FAR;
			int bi = i;
			for (int j = i; j < off; j++) { TakeAt(t, j, q); float dd = (q[0] - p[0]) * (q[0] - p[0]) + (q[1] - p[1]) * (q[1] - p[1]); if (dd < bd) { bd = dd; bi = j; } }
			i = g_TkI[c] = bi;
			k = g_TkD[t][i * 5 + 4]; yaw = g_TkD[t][i * 5 + 3] / 100.0;
			f = (k & 1 ? 450.0 : 0.0) - (k & 2 ? 450.0 : 0.0); s = (k & 8 ? 450.0 : 0.0) - (k & 4 ? 450.0 : 0.0);
		}
		g_TkLate[c] = 0;
	}
	if (i < off && !ground) {
		TakeAt(t, i, q);
		ex = q[0] - p[0]; ey = q[1] - p[1];
		if (ex * ex + ey * ey > 1300.0) { return TakeStop(c, 3); }
		AirKeys(c, yaw + Lean(v, sp, ex, ey), f, s, vel, buttons);
		if (k & 32) buttons |= IN_DUCK;
		g_TkI[c] = i + 1;
		return true;
	}
	if (i < off) {
		// the run-up: his keys and his mouse, and pulled gently to where he was at that moment
		TakeAt(t, i + 1, q);
		ex = q[0] - p[0] - v[0] * g_Dt; ey = q[1] - p[1] - v[1] * g_Dt;
		if (ex * ex + ey * ey > 1100.0) { return TakeStop(c, 4); }
		g_Yaw[c] = Norm(yaw);
		float a = DegToRad(yaw), wx = f * Cosine(a) + s * Sine(a), wy = f * Sine(a) - s * Cosine(a), wl = SquareRoot(wx * wx + wy * wy);
		if (wl > 1.0) { wx = wx / wl * 450.0 + ex * 40.0; wy = wy / wl * 450.0 + ey * 40.0; wl = SquareRoot(wx * wx + wy * wy); if (wl > 1.0) Wish(c, wx / wl, wy / wl, 450.0, vel, buttons); }
		// his gstrafe in the run-up: 36 units up within one command
		if (g_TkD[t][(i + 1) * 5 + 2] - g_TkD[t][i * 5 + 2] > 200 && g_Gs2) {
			GsHop(c, p, v);
			g_TkI[c] = i + 1;
			if (i < off - 1) return true;
			TakeVel(t, off + 2, w);
			g_TkTurn[c] = sp > 60.0 ? Norm(RadToDeg(ArcTangent2(v[1], v[0]) - ArcTangent2(w[1], w[0]))) : 0.0;
			if (FloatAbs(g_TkTurn[c]) > 12.0) g_TkTurn[c] = g_TkTurn[c] > 0.0 ? 12.0 : -12.0;
			g_Left[c] = true; g_AirAt[c] = now; g_Take[c] = p; g_TakeSp[c] = sp;
			g_TkFlown++;
			return true;
		}
		buttons |= (k & 32 ? IN_DUCK : 0);
		if (i < off - 1 && !(g_TkD[t][(i + 1) * 5 + 4] & 1024) && g_TkD[t][(i + 1) * 5 + 2] > g_TkD[t][i * 5 + 2] + 16) { buttons |= IN_JUMP; g_TkI[c] = i + 1; return true; }
		if (k & 16 && i >= off - 3 || i == off - 1 && g_TkD[t][off * 5 + 2] - g_TkD[t][(off - 1) * 5 + 2] > 16) { buttons |= IN_JUMP; }
		if (i == off - 1 || buttons & IN_JUMP) {
			// off he goes: from here on turned as much as he is off his line
			TakeVel(t, off + 2, w);
			g_TkTurn[c] = sp > 60.0 ? Norm(RadToDeg(ArcTangent2(v[1], v[0]) - ArcTangent2(w[1], w[0]))) : 0.0;
			if (FloatAbs(g_TkTurn[c]) > 12.0) g_TkTurn[c] = g_TkTurn[c] > 0.0 ? 12.0 : -12.0;
			g_Left[c] = true; g_AirAt[c] = now; g_Take[c] = p; g_TakeSp[c] = sp;
			g_TkI[c] = off;
			g_TkFlown++;
			return true;
		}
		g_TkI[c] = i + 1;
		return true;
	}
	if (ground) return true;                                              // the tick of the jump itself
	if (g_TkSurf[t]) {
		// Surfing: where on his line is he now? A little early or late does not matter, only how high he is on the slope.
		float bd = FAR;
		int bi = i;
		for (int j = i > off + 10 ? i - 10 : off; j < i + 16 && j < g_TkLen[t]; j++) {
			TakeAt(t, j, q);
			float dd = (q[0] - p[0]) * (q[0] - p[0]) + (q[1] - p[1]) * (q[1] - p[1]) + (q[2] - p[2]) * (q[2] - p[2]) * 0.3 + float(j > i ? j - i : i - j) * 4.0;
			if (dd < bd) { bd = dd; bi = j; }
		}
		if (bi != i) { i = g_TkI[c] = bi; k = g_TkD[t][i * 5 + 4]; yaw = g_TkD[t][i * 5 + 3] / 100.0; f = (k & 1 ? 450.0 : 0.0) - (k & 2 ? 450.0 : 0.0); s = (k & 8 ? 450.0 : 0.0) - (k & 4 ? 450.0 : 0.0); }
	}
	TakeAt(t, i, q);
	ex = q[0] - p[0]; ey = q[1] - p[1];
	g_TkE[0] = ex; g_TkE[1] = ey; g_TkE[2] = q[2] - p[2];
	if (g_cvDebug.IntValue && g_Way[c] == g_OnlyWay && i % 10 == 0) {
		float hv[3], n1[3];
		TakeVel(t, i, hv);
		bool on1 = OnSurf(c, p, n1);
		LogToFileEx("addons/sourcemod/logs/kt_bot.log", "LINE %d i %d of %d err %.0f %.0f %.0f v %.0f %.0f %.0f his %.0f %.0f %.0f surf %d %.2f keys %d", t, i, g_TkLen[t], ex, ey, g_TkE[2], v[0], v[1], v[2], hv[0], hv[1], hv[2], on1, on1 ? n1[2] : 0.0, k & 63);
	}
	if (ex * ex + ey * ey > (g_TkSurf[t] ? 9000.0 : 1300.0) || i >= g_TkLen[t] - 1) { return TakeStop(c, 5); }
	if (g_TkSurf[t]) {
		float nm[3];
		if (OnSurf(c, p, nm)) {
			// on the slope: into it to stay up, let go to come down to his height
			float h = SquareRoot(nm[0] * nm[0] + nm[1] * nm[1]), dz = q[2] - p[2] + g_TkTry[c][0];
			if (FloatAbs(dz) > 5.0 || ex * ex + ey * ey > 200.0) {
				g_Yaw[c] = Norm(yaw);
				TakeVel(t, i, w);
				if (dz > -3.0 && h > 0.0) Press(c, v, nm, vel, buttons);          // else: let go, he slides down a little
				if (k & 32) buttons |= IN_DUCK;
				g_TkI[c] = i + 1;
				return true;
			}
		} else if (ex * ex + ey * ey > 100.0 || g_TkTry[c][1] != 0.0) {
			// flying to it or off it: bend towards his line harder than in a plain jump
			float lean = 0.0;
			if (sp > 60.0 && ex * ex + ey * ey > 100.0) { float dir = ArcTangent2(v[1], v[0]); lean = (-Sine(dir) * ex + Cosine(dir) * ey) * 0.35; lean = lean > 9.0 ? 9.0 : lean < -9.0 ? -9.0 : lean; }
			AirKeys(c, yaw + g_TkTurn[c] * (1.0 - float(i - off) / (g_TkLen[t] - off)) + lean + g_TkTry[c][1], f, s, vel, buttons);
			if (k & 32) buttons |= IN_DUCK;
			g_TkI[c] = i + 1;
			return true;
		}
	}
	// in the air: the same strafes; the view bends a little to where he was then
	AirKeys(c, yaw + g_TkTurn[c] * (1.0 - float(i - off) / (g_TkLen[t] - off)) + Lean(v, sp, ex, ey), f, s, vel, buttons);
	if (k & 32) buttons |= IN_DUCK;
	g_TkI[c] = i + 1;
	return true;
}

void SaveTakes()
{
	if (!g_TkN) return;
	char path[PLATFORM_MAX_PATH], tmp[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "takes");
	Format(tmp, sizeof(tmp), "%s.tmp", path);
	File f = OpenFile(tmp, "wb");
	if (f == null) return;
	int h[5];
	h[0] = 0x3154544B; h[1] = g_FileSize; h[2] = g_TkN;
	f.Write(h, 3, 4);
	for (int t = 0; t < g_TkN; t++) {
		int l = g_TkWay[t];
		if (l < 0) continue;
		h[0] = g_WA[l]; h[1] = g_WB[l]; h[2] = g_TkLen[t]; h[3] = g_TkOff[t] | (RoundFloat(g_TkFix[t][0]) + 64) << 12 | (RoundFloat(g_TkFix[t][1] * 5.0) + 64) << 20 | (g_TkWait[t] ? 1 << 28 : 0);
		f.Write(h, 4, 4);
		f.Write(g_TkD[t], g_TkLen[t] * 5, 4);
	}
	delete f;
	DeleteFile(path);
	RenameFile(path, tmp);
}

void LoadTakes()
{
	g_TkN = g_TkLook = 0;
	for (int q = 0; q < MAXMOVES; q++) g_TakeOf[q] = -1;
	for (int c = 0; c < TRAILS; c++) g_RgN[c] = g_RgAt[c] = 0;
	for (int i = 0; i <= MaxClients; i++) g_TkOn[i] = false;
	char path[PLATFORM_MAX_PATH];
	DataPath(path, sizeof(path), "takes");
	File f = OpenFile(path, "rb");
	if (f == null) return;
	int h[5];
	f.Read(h, 3, 4);
	if (h[0] == 0x3154544B && h[1] == g_FileSize) while (g_TkN < TAKES && f.Read(h, 4, 4) == 4) {
		int t = g_TkN;
		if (h[2] < 10 || h[2] > TAKE_LEN || h[0] < 0 || h[0] >= g_N || h[1] < 0 || h[1] >= g_N || f.Read(g_TkD[t], h[2] * 5, 4) != h[2] * 5) break;
		int l = FindWay(h[0], h[1], WAY_MOVE);
		if (l < 0 || g_TakeOf[g_WX[l]] >= 0) continue;
		g_TkWay[t] = l; g_TkLen[t] = h[2]; g_TkOff[t] = h[3] & 4095;
		g_TkFix[t][0] = h[3] >> 12 ? float((h[3] >> 12 & 255) - 64) : 0.0; g_TkFix[t][1] = h[3] >> 12 ? float((h[3] >> 20 & 255) - 64) / 5.0 : 0.0; g_TkNear[t] = 0.0; g_TkWait[t] = (h[3] >> 28 & 1) != 0;
		g_TakeOf[g_WX[l]] = t;
		g_TkSurf[t] = false;
		g_TkN++;
	}
	delete f;
}
