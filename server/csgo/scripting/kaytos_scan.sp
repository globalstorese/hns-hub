// KAYTOS model scan (admin tool, CS:GO): lists the stock models in a folder (VPKs included)
// with their size, and whether they have collision, into addons/sourcemod/data/kt_models.txt.
// Used to pick building pieces for the sky arena. Server console: kt_scan models/props/de_nuke
#include <sourcemod>
#include <sdktools>
#pragma semicolon 1
#pragma newdecls required

public Plugin myinfo = { name = "KAYTOS model scan", author = "KAYTOS", description = "Lists stock models and their sizes", version = "1.0.0", url = "https://kaytos.xyz" };

File g_Out;

// kt_box / kt_seq answers also go to data/kt_info.txt (the console cuts long lines)
void Out(const char[] fmt, any ...) {
	char msg[1100], path[PLATFORM_MAX_PATH];
	VFormat(msg, sizeof(msg), fmt, 2);
	PrintToServer("%s", msg);
	BuildPath(Path_SM, path, sizeof(path), "data/kt_info.txt");
	File f = OpenFile(path, "a");
	if (f != null) { f.WriteLine("%s", msg); delete f; }
}
int g_Count;

public void OnPluginStart() {
	RegServerCmd("kt_scan", Cmd_Scan);
	RegServerCmd("kt_box", Cmd_Box);
	RegServerCmd("kt_seq", Cmd_Seq);
	RegServerCmd("kt_dump", Cmd_Dump);
	RegServerCmd("kt_animtest", Cmd_AnimTest);
	RegServerCmd("kt_ls", Cmd_Ls);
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

// kt_box <model>: exact view box (mins and maxs), to line pieces up.
public Action Cmd_Box(int args) {
	char path[PLATFORM_MAX_PATH];
	GetCmdArg(1, path, sizeof(path));
	File f = OpenFile(path, "rb", true, NULL_STRING);
	if (f == null) { Out("[kt_box] %s: not found", path); return Plugin_Handled; }
	int v;
	float b[12];
	f.Seek(104, SEEK_SET);
	for (int i = 0; i < 12; i++) { f.ReadInt32(v); b[i] = view_as<float>(v); }
	delete f;
	Out("[kt_box] %s hull %.1f %.1f %.1f / %.1f %.1f %.1f view %.1f %.1f %.1f / %.1f %.1f %.1f", path, b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11]);
	return Plugin_Handled;
}

int ReadStr(File f, int at, char[] out, int len) {
	f.Seek(at, SEEK_SET);
	int i, c;
	while (i < len - 1 && f.ReadInt8(c) && c) out[i++] = c;
	out[i] = 0;
	return i;
}

// kt_seq <model>: its sequence names and the animation models it includes.
public Action Cmd_Seq(int args) {
	char path[PLATFORM_MAX_PATH], name[128], line[1024];
	GetCmdArg(1, path, sizeof(path));
	File f = OpenFile(path, "rb", true, NULL_STRING);
	if (f == null) { Out("[kt_seq] %s: not found", path); return Plugin_Handled; }
	int nseq, seqidx, ninc, incidx, lab;
	f.Seek(188, SEEK_SET); f.ReadInt32(nseq); f.ReadInt32(seqidx);
	f.Seek(336, SEEK_SET); f.ReadInt32(ninc); f.ReadInt32(incidx);
	Format(line, sizeof(line), "[kt_seq] %s: %d sequences:", path, nseq);
	for (int i = 0; i < nseq && i < 80; i++) {
		int base = seqidx + i * 212;
		f.Seek(base + 4, SEEK_SET); f.ReadInt32(lab);
		ReadStr(f, base + lab, name, sizeof(name));
		if (strlen(line) + strlen(name) > 1000) { Out("%s", line); line[0] = 0; }
		Format(line, sizeof(line), "%s %s", line, name);
	}
	Out("%s", line);
	for (int i = 0; i < ninc; i++) {
		int base = incidx + i * 8, nidx;
		f.Seek(base + 4, SEEK_SET); f.ReadInt32(nidx);
		ReadStr(f, base + nidx, name, sizeof(name));
		Out("[kt_seq] includes %s", name);
	}
	delete f;
	return Plugin_Handled;
}

// kt_dump <file> : copies a game file (VPKs included) as base64 text into data/kt_dump/,
// in parts of 600 KB, so it can be read back as text (for rendering previews).
char B64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

public Action Cmd_Dump(int args) {
	char path[PLATFORM_MAX_PATH], safe[PLATFORM_MAX_PATH], dir[PLATFORM_MAX_PATH], outp[PLATFORM_MAX_PATH];
	GetCmdArg(1, path, sizeof(path));
	File f = OpenFile(path, "rb", true, NULL_STRING);
	if (f == null) { Out("[kt_dump] %s: not found", path); return Plugin_Handled; }
	BuildPath(Path_SM, dir, sizeof(dir), "data/kt_dump");
	if (!DirExists(dir)) CreateDirectory(dir, 511);
	strcopy(safe, sizeof(safe), path);
	ReplaceString(safe, sizeof(safe), "/", "~");
	int part = 0, total = 0;
	int bt[3];
	char line[1025];
	File o = null;
	int written = 0, ll = 0;
	bool eof = false;
	while (!eof) {
		if (o == null) {
			Format(outp, sizeof(outp), "%s/%s.%d.b64", dir, safe, part);
			o = OpenFile(outp, "w");
			written = 0;
		}
		int n = 0;
		for (int i = 0; i < 3; i++) {
			int b;
			if (f.ReadUint8(b)) { bt[i] = b; n++; } else { bt[i] = 0; eof = true; }
		}
		if (n == 0) break;
		total += n;
		line[ll++] = B64[bt[0] >> 2];
		line[ll++] = B64[((bt[0] & 3) << 4) | (bt[1] >> 4)];
		line[ll++] = n > 1 ? B64[((bt[1] & 15) << 2) | (bt[2] >> 6)] : '=';
		line[ll++] = n > 2 ? B64[bt[2] & 63] : '=';
		if (ll >= 1020 || eof) {
			line[ll] = 0;
			o.WriteLine("%s", line);
			written += ll + 1;
			ll = 0;
			if (written > 600000) { delete o; o = null; part++; }
		}
	}
	if (ll > 0 && o != null) { line[ll] = 0; o.WriteLine("%s", line); }
	if (o != null) delete o;
	delete f;
	Out("[kt_dump] %s %d bytes %d parts", path, total, part + 1);
	return Plugin_Handled;
}

// kt_animtest <model> <seq> [seq...] : does a prop_dynamic of this model find these sequences
// (include models resolved by the engine)? Writes the sequence numbers it got.
public Action Cmd_AnimTest(int args) {
	char mdl[PLATFORM_MAX_PATH], seq[64], line[1024];
	GetCmdArg(1, mdl, sizeof(mdl));
	if (!FileExists(mdl, true)) { Out("[kt_animtest] %s: not found", mdl); return Plugin_Handled; }
	PrecacheModel(mdl);
	Format(line, sizeof(line), "[kt_animtest] %s:", mdl);
	for (int a = 2; a <= args; a++) {
		GetCmdArg(a, seq, sizeof(seq));
		int ent = CreateEntityByName("prop_dynamic_override");
		DispatchKeyValue(ent, "model", mdl);
		DispatchKeyValue(ent, "solid", "0");
		DispatchKeyValue(ent, "DefaultAnim", seq);
		DispatchSpawn(ent);
		SetVariantString(seq);
		AcceptEntityInput(ent, "SetAnimation");
		Format(line, sizeof(line), "%s %s=%d", line, seq, GetEntProp(ent, Prop_Send, "m_nSequence"));
		AcceptEntityInput(ent, "Kill");
	}
	Out("%s", line);
	return Plugin_Handled;
}

// kt_ls <dir> <ext> : every file with that extension under a folder (VPKs included) into data/kt_ls.txt
File g_Ls;
int g_LsN;
public Action Cmd_Ls(int args) {
	char dir[PLATFORM_MAX_PATH], ext[16], path[PLATFORM_MAX_PATH];
	GetCmdArg(1, dir, sizeof(dir)); GetCmdArg(2, ext, sizeof(ext));
	BuildPath(Path_SM, path, sizeof(path), "data/kt_ls.txt");
	g_Ls = OpenFile(path, "a");
	g_LsN = 0;
	Ls(dir, ext, 0);
	delete g_Ls;
	Out("[kt_ls] %s *%s: %d", dir, ext, g_LsN);
	return Plugin_Handled;
}
void Ls(const char[] dir, const char[] ext, int depth) {
	if (depth > 6 || g_LsN > 20000) return;
	DirectoryListing d = OpenDirectory(dir, true, NULL_STRING);
	if (d == null) return;
	char name[PLATFORM_MAX_PATH], full[PLATFORM_MAX_PATH];
	FileType type;
	while (d.GetNext(name, sizeof(name), type)) {
		if (name[0] == '.') continue;
		Format(full, sizeof(full), "%s/%s", dir, name);
		if (type == FileType_Directory) Ls(full, ext, depth + 1);
		else if (StrEndsWith(name, ext)) { g_Ls.WriteLine("%s", full); g_LsN++; }
	}
	delete d;
}
