// KAYTOS View (CS:GO): !viewmodel, a menu to move the first-person hands and weapon: left, right, closer, further, up, down, size.
//
// A server can not change a player's own settings, so his arrow keys do it. They are bound once (kaytos_view.cfg, or the
// lines !viewmodel prints into the console) and stay in his config for good; the menu shows the numbers as they are now.
// sv_competitive_minspec 0 takes away the game's narrow limits (68, +-2.5).

#include <sourcemod>
#include <clientprefs>

#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS View (CS:GO)", author = "KAYTOS", description = "Menu for the viewmodel", version = "1.1.1", url = "https://kaytos.xyz" };

char g_Var[4][] = { "viewmodel_offset_x", "viewmodel_offset_y", "viewmodel_offset_z", "viewmodel_fov" };
float g_V[MAXPLAYERS + 1][4];
int g_Got[MAXPLAYERS + 1], g_Ask[MAXPLAYERS + 1];
bool g_Open[MAXPLAYERS + 1];
Handle g_Keys;                              // cookie: his keys are bound

char g_Lines[][] = {
	"bind LEFTARROW \"incrementvar viewmodel_offset_x -40 40 -0.5;sm_vmr\"",
	"bind RIGHTARROW \"incrementvar viewmodel_offset_x -40 40 0.5;sm_vmr\"",
	"bind UPARROW \"incrementvar viewmodel_offset_z -40 40 0.5;sm_vmr\"",
	"bind DOWNARROW \"incrementvar viewmodel_offset_z -40 40 -0.5;sm_vmr\"",
	"bind PGUP \"incrementvar viewmodel_offset_y -40 40 0.5;sm_vmr\"",
	"bind PGDN \"incrementvar viewmodel_offset_y -40 40 -0.5;sm_vmr\"",
	"bind HOME \"incrementvar viewmodel_fov 20 140 -2;sm_vmr\"",
	"bind END \"incrementvar viewmodel_fov 20 140 2;sm_vmr\"",
	"bind DEL \"viewmodel_offset_x 1;viewmodel_offset_y 1;viewmodel_offset_z -1;viewmodel_fov 60;sm_vmr\"",
	"sm_vmr"
};

public void OnPluginStart()
{
	RegConsoleCmd("sm_viewmodel", Cmd_Menu, "The viewmodel menu");
	RegConsoleCmd("sm_vm", Cmd_Menu, "The viewmodel menu");
	RegConsoleCmd("sm_vmr", Cmd_Moved);
	g_Keys = RegClientCookie("kaytos_view_keys", "The viewmodel keys are bound", CookieAccess_Private);
}

public void OnConfigsExecuted()
{
	ConVar c = FindConVar("sv_competitive_minspec");
	if (c != null) c.IntValue = 0;
	// that also lets go of old, slow network settings in a player's config, so the server asks for good ones itself
	if ((c = FindConVar("sv_minrate")) != null && c.IntValue < 196608) c.IntValue = 196608;
	if ((c = FindConVar("sv_mincmdrate")) != null) c.IntValue = 128;
	if ((c = FindConVar("sv_minupdaterate")) != null) c.IntValue = 128;
}

public void OnClientPutInServer(int c) { g_Open[c] = false; g_Ask[c]++; }

public Action Cmd_Menu(int c, int args)
{
	if (!c) return Plugin_Handled;
	char s[8];
	if (AreClientCookiesCached(c)) GetClientCookie(c, g_Keys, s, sizeof(s));
	if (s[0] != '1') Lines(c);
	Ask(c);
	return Plugin_Handled;
}

void Lines(int c)
{
	PrintToConsole(c, " \n// ---- KAYTOS viewmodel keys: copy from here ----");
	for (int i = 0; i < sizeof(g_Lines); i++) PrintToConsole(c, "%s", g_Lines[i]);
	PrintToConsole(c, "// ---- to here, paste it below and press enter (only once) ----");
	PrintToChat(c, " \x04[KAYTOS]\x01 First time? Your arrow keys need to be set once: open the console, copy the lines there, paste them and press enter.");
}

// one of his keys moved it
public Action Cmd_Moved(int c, int args)
{
	if (!c || !IsClientInGame(c) || IsFakeClient(c)) return Plugin_Handled;
	if (AreClientCookiesCached(c)) SetClientCookie(c, g_Keys, "1");
	Ask(c);
	return Plugin_Handled;
}

void Ask(int c)
{
	g_Open[c] = true;
	g_Got[c] = 0;
	int ask = ++g_Ask[c];
	for (int i = 0; i < 4; i++) QueryClientConVar(c, g_Var[i], Got, ask * 4 + i);
}

public void Got(QueryCookie q, int c, ConVarQueryResult r, const char[] name, const char[] value, any data)
{
	if (!IsClientInGame(c) || data / 4 != g_Ask[c] || !g_Open[c]) return;
	if (r == ConVarQuery_Okay) g_V[c][data % 4] = StringToFloat(value);
	if (++g_Got[c] == 4) Show(c);
}

void Show(int c)
{
	Panel p = new Panel();
	char s[96];
	p.SetTitle("VIEWMODEL   (use your arrow keys)");
	p.DrawText(" ");
	FormatEx(s, sizeof(s), "Arrow left / right:  %.1f", g_V[c][0]); p.DrawText(s);
	FormatEx(s, sizeof(s), "Arrow up / down:  %.1f", g_V[c][2]); p.DrawText(s);
	FormatEx(s, sizeof(s), "Page up / down (further / closer):  %.1f", g_V[c][1]); p.DrawText(s);
	FormatEx(s, sizeof(s), "Home / End (bigger / smaller):  %.0f", g_V[c][3]); p.DrawText(s);
	p.DrawText("Delete: like the game has it");
	p.DrawText(" ");
	p.CurrentKey = 8;
	p.DrawItem("My keys do nothing");
	p.CurrentKey = 9;
	p.DrawItem("Done");
	p.Send(c, Handler, 30);
	delete p;
}
public int Handler(Menu m, MenuAction a, int c, int i)
{
	if (a == MenuAction_Select && i == 8) { Lines(c); g_Open[c] = false; }
	else if (a == MenuAction_Select) g_Open[c] = false;
	return 0;
}
