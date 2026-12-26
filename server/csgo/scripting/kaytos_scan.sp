// KAYTOS model scan (admin tool, CS:GO): lists the stock models in a folder (VPKs included)
// with their size, and whether they have collision, into addons/sourcemod/data/kt_models.txt.
// Used to pick building pieces for the sky arena. Server console: kt_scan models/props/de_nuke
#include <sourcemod>
#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS model scan", author = "KAYTOS", description = "Lists stock models and their sizes", version = "1.0.0", url = "https://kaytos.xyz" };

File g_Out;
int g_Count;

public void OnPluginStart() {
	RegServerCmd("kt_scan", Cmd_Scan);
}

public Action Cmd_Scan(int args) {
	char dir[PLATFORM_MAX_PATH], path[PLATFORM_MAX_PATH];
	GetCmdArg(1, dir, sizeof(dir));
	bool append = GetCmdArgs() > 1;
	BuildPath(Path_SM, path, sizeof(path), "data/kt_models.txt");
	g_Out = OpenFile(path, append ? "a" : "w");
	if (g_Out == null) { PrintToServer("[kt_scan] cannot write %s", path); return Plugin_Handled; }
	g_Count = 0;
	Scan(dir, 0);
	delete g_Out;
	PrintToServer("[kt_scan] %s: %d models", dir, g_Count);
	return Plugin_Handled;
}

void Scan(const char[] dir, int depth) {
	if (depth > 5 || g_Count > 6000) return;
	DirectoryListing d = OpenDirectory(dir, true, NULL_STRING);
	if (d == null) return;
	char name[PLATFORM_MAX_PATH], full[PLATFORM_MAX_PATH];
	FileType type;
	while (d.GetNext(name, sizeof(name), type)) {
		if (name[0] == '.') continue;
		Format(full, sizeof(full), "%s/%s", dir, name);
		if (type == FileType_Directory) {
			Scan(full, depth + 1);
		} else if (StrEndsWith(name, ".mdl")) {
			Measure(full);
		}
	}
	delete d;
}

bool StrEndsWith(const char[] s, const char[] end) {
	int a = strlen(s), b = strlen(end);
	return a >= b && StrEqual(s[a - b], end, false);
}

void Measure(const char[] path) {
	File f = OpenFile(path, "rb", true, NULL_STRING);
	if (f == null) return;
	int buf[4];
	float hmin[3], hmax[3], vmin[3], vmax[3];
	f.Seek(104, SEEK_SET);
	for (int i = 0; i < 3; i++) { f.ReadInt32(buf[0]); hmin[i] = view_as<float>(buf[0]); }
	for (int i = 0; i < 3; i++) { f.ReadInt32(buf[0]); hmax[i] = view_as<float>(buf[0]); }
	for (int i = 0; i < 3; i++) { f.ReadInt32(buf[0]); vmin[i] = view_as<float>(buf[0]); }
	for (int i = 0; i < 3; i++) { f.ReadInt32(buf[0]); vmax[i] = view_as<float>(buf[0]); }
	delete f;
	char phy[PLATFORM_MAX_PATH];
	strcopy(phy, sizeof(phy), path);
	ReplaceString(phy, sizeof(phy), ".mdl", ".phy", false);
	bool solid = FileExists(phy, true, NULL_STRING);
	// prefer the view box (the visible size); fall back to the hull
	if (vmax[0] - vmin[0] < 0.1) { vmin = hmin; vmax = hmax; }
	g_Out.WriteLine("%s|%.0f %.0f %.0f|%.0f %.0f %.0f|%d", path, vmin[0], vmin[1], vmin[2], vmax[0], vmax[1], vmax[2], solid ? 1 : 0);
	g_Count++;
}
