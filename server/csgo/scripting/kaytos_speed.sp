// KAYTOS Speed (CS:GO): speed, pre, a speed bar and keys as plain text under the crosshair. !speed is the menu, choices are kept.
//
// The game has 16 places for such texts (HudMsg), for all channels together, and every sending takes one until its time is over;
// when they are full, others are not shown. So a text is sent often and with a time of two sendings at most (as in kaytos_mix).
// Simple MHUD sends 50 times a second with half a second, which alone fills them: who has this one on does not get its
// texts, for the rest their time is cut.
// Channels: 0 speed, 1 pre and the lines under it; 2 to 5 belong to kaytos_mix.

#include <sourcemod>
#include <sdktools>
#include <clientprefs>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS Speed (CS:GO)", author = "KAYTOS", description = "Speed, pre, bar and keys", version = "1.0.0", url = "https://kaytos.xyz" };

#define HOLD 0.075
#define EVERY 5                 // ticks between two looks (128 tick: 25 times a second)

enum { S_ON = 0, S_LOOK, S_KEYS, S_COLOR, S_PLACE, SETS };
int g_Max[SETS] = { 2, 3, 2, 4, 3 };
int g_Std[SETS] = { 1, 2, 0, 0, 0 };
char g_LookName[3][] = { "Speed", "Speed and pre", "Speed, pre and bar" };
char g_ColorName[4][] = { "By speed", "Gain and loss", "Team", "White" };
char g_PlaceName[3][] = { "Low", "Middle", "High" };
float g_PlaceY[3] = { 0.72, 0.60, 0.30 };

int g_Set[MAXPLAYERS + 1][SETS];
float g_Speed[MAXPLAYERS + 1], g_Was[MAXPLAYERS + 1], g_Pre[MAXPLAYERS + 1], g_Ground[MAXPLAYERS + 1];
int g_Trend[MAXPLAYERS + 1];
bool g_OnGround[MAXPLAYERS + 1];
bool g_Mine;
Handle g_Cookie;

public void OnPluginStart()
{
	RegConsoleCmd("sm_speed", Cmd_Menu, "Your speed text: look, colours, place");
	g_Cookie = RegClientCookie("kaytos_speed", "Look of the speed text", CookieAccess_Private);
	HookUserMessage(GetUserMessageId("HudMsg"), Msg_Hud, true);
	for (int i = 1; i <= MaxClients; i++) { Standard(i); if (IsClientInGame(i) && AreClientCookiesCached(i)) OnClientCookiesCached(i); }
}


void Standard(int c)
{
	for (int k = 0; k < SETS; k++) g_Set[c][k] = g_Std[k];
	g_Pre[c] = 0.0;
}
public void OnClientConnected(int c) { Standard(c); }

public void OnClientCookiesCached(int c)
{
	char s[16]; GetClientCookie(c, g_Cookie, s, sizeof(s));
	if (strlen(s) < SETS) return;
	for (int k = 0; k < SETS; k++) { int v = s[k] - '0'; g_Set[c][k] = v >= 0 && v < g_Max[k] ? v : g_Std[k]; }
}

void Save(int c)
{
	char s[16], id[32];
	for (int k = 0; k < SETS; k++) Format(s, sizeof(s), "%s%d", s, g_Set[c][k]);
	SetClientCookie(c, g_Cookie, s);
	if (GetClientAuthId(c, AuthId_Engine, id, sizeof(id))) SetAuthIdCookie(id, g_Cookie, s);
}

// ---- texts of others
public Action Msg_Hud(UserMsg id, Protobuf m, const int[] players, int n, bool reliable, bool init)
{
	if (g_Mine || n != 1) return Plugin_Continue;
	int ch = m.ReadInt("channel"), c = players[0];
	if (ch > 1) return Plugin_Continue;
	if (g_Set[c][S_ON]) return Plugin_Handled;
	m.SetFloat("hold_time", 0.06);
	return Plugin_Changed;
}

// ---- measuring
public void OnGameFrame()
{
	static int tick; tick++;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i) || !IsPlayerAlive(i)) continue;
		float v[3]; GetEntPropVector(i, Prop_Data, "m_vecAbsVelocity", v);
		float s = SquareRoot(v[0] * v[0] + v[1] * v[1]);
		bool ground = (GetEntityFlags(i) & FL_ONGROUND) != 0;
		if (ground) g_Ground[i] = s;
		else if (g_OnGround[i] && v[2] > 50.0) g_Pre[i] = s > g_Ground[i] ? s : g_Ground[i];          // took off
		g_OnGround[i] = ground;
		g_Speed[i] = s;
	}
	if (tick % EVERY) return;
	for (int i = 1; i <= MaxClients; i++) {
		if (!IsClientInGame(i)) continue;
		float d = g_Speed[i] - g_Was[i];
		g_Trend[i] = d > 0.6 ? 1 : d < -0.6 ? -1 : 0; g_Was[i] = g_Speed[i];
	}
	for (int i = 1; i <= MaxClients; i++) if (IsClientInGame(i) && !IsFakeClient(i)) Draw(i);
}

int Mix(int a, int b, float t)
{
	t = t < 0.0 ? 0.0 : t > 1.0 ? 1.0 : t;
	int r;
	for (int k = 16; k >= 0; k -= 8) r |= RoundToNearest(float(a >> k & 255) * (1.0 - t) + float(b >> k & 255) * t) << k;
	return r;
}

// standing white, then ice blue, mint, gold, orange, pink: one runs into the next
int Heat(float s)
{
	static const float at[] = { 120.0, 250.0, 285.0, 320.0, 360.0, 420.0 };
	static const int rgb[] = { 0xF0F2F5, 0x7CC7FF, 0x6DF5B4, 0xFFD24D, 0xFF8A3D, 0xFF4F8B };
	if (s <= at[0]) return rgb[0];
	for (int k = 1; k < sizeof(at); k++) if (s < at[k]) return Mix(rgb[k - 1], rgb[k], (s - at[k - 1]) / (at[k] - at[k - 1]));
	return rgb[sizeof(rgb) - 1];
}

void Draw(int c)
{
	int s = c;
	if (!IsPlayerAlive(c)) {
		int mode = GetEntProp(c, Prop_Send, "m_iObserverMode");
		s = mode == 4 || mode == 5 ? GetEntPropEnt(c, Prop_Send, "m_hObserverTarget") : 0;
		if (s < 1 || s > MaxClients || !IsClientInGame(s) || !IsPlayerAlive(s)) s = 0;
	}
	if (!g_Set[c][S_ON] || !s) return;

	char a[32], b[160];
	int v = RoundToNearest(g_Speed[s]), look = g_Set[c][S_LOOK], rgb;
	switch (g_Set[c][S_COLOR]) {
		case 0: rgb = Heat(g_Speed[s]);
		case 1: rgb = g_Trend[s] > 0 ? 0x6DF5B4 : g_Trend[s] < 0 ? 0xFF6B6B : 0xF0F2F5;
		case 2: rgb = GetClientTeam(s) == 2 ? 0xFF6B6B : 0x8CBBFF;
		default: rgb = 0xF0F2F5;
	}
	IntToString(v, a, sizeof(a));
	int pre = RoundToNearest(g_Pre[s]);
	if (look == 2) Bar(g_Speed[s], b, sizeof(b));
	if (look && pre) Format(b, sizeof(b), "%s%s%d", b, b[0] ? "\n" : "", pre);
	if (g_Set[c][S_KEYS]) {
		int k = GetClientButtons(s);
		Format(b, sizeof(b), "%s%s%s  %s  %s  %s%s%s", b, b[0] ? "\n" : "", k & IN_MOVELEFT ? "A" : "-", k & IN_FORWARD ? "W" : "-", k & IN_BACK ? "S" : "-", k & IN_MOVERIGHT ? "D" : "-", k & IN_JUMP ? "  JUMP" : "", k & IN_DUCK ? "  DUCK" : "");
	}
	int low = g_Set[c][S_COLOR] == 3 ? 0xC8CDD6 : look == 2 ? rgb : pre >= 285 ? 0xFFD24D : pre >= 270 ? 0x6DF5B4 : pre >= 250 ? 0x7CC7FF : 0xC8CDD6;
	float y = g_PlaceY[g_Set[c][S_PLACE]];
	Say(c, 0, y, rgb, a);
	if (b[0]) Say(c, 1, y + 0.033, low, b);
}

// ten steps, from 200 to 400
void Bar(float s, char[] out, int len)
{
	int n = RoundToFloor((s - 200.0) / 20.0 + 1.0);
	out[0] = 0;
	for (int k = 0; k < 10; k++) StrCat(out, len, k < n ? "■" : "□");
}

void Say(int c, int ch, float y, int rgb, const char[] t)
{
	SetHudTextParams(-1.0, y, HOLD, rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255, 255, 0, 0.0, 0.0, 0.0);
	g_Mine = true; ShowHudText(c, ch, "%s", t); g_Mine = false;
}

// ---- menu
public Action Cmd_Menu(int c, int args) { if (c) Show(c); return Plugin_Handled; }

void Show(int c)
{
	Menu m = new Menu(Handler);
	char s[64];
	m.SetTitle("Speed");
	FormatEx(s, sizeof(s), "Speed text: %s", g_Set[c][S_ON] ? "On" : "Off"); m.AddItem("", s);
	FormatEx(s, sizeof(s), "Look: %s", g_LookName[g_Set[c][S_LOOK]]); m.AddItem("", s);
	FormatEx(s, sizeof(s), "Keys: %s", g_Set[c][S_KEYS] ? "On" : "Off"); m.AddItem("", s);
	FormatEx(s, sizeof(s), "Colours: %s", g_ColorName[g_Set[c][S_COLOR]]); m.AddItem("", s);
	FormatEx(s, sizeof(s), "Place: %s", g_PlaceName[g_Set[c][S_PLACE]]); m.AddItem("", s);
	m.Display(c, MENU_TIME_FOREVER);
}

public int Handler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_End) delete m;
	else if (a == MenuAction_Select) { g_Set[c][i] = (g_Set[c][i] + 1) % g_Max[i]; Save(c); Show(c); }
	return 0;
}
