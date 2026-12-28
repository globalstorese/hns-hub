// Writing to files without the game waiting for the disk (the planner extension has a thread for it, 1.3.0 and later).
// The disk of the host sometimes takes over a second: written directly, the whole server stands still that long.
#if defined _kaytos_io_included
 #endinput
#endif
#define _kaytos_io_included

native int KIo_Bytes(const char[] path, const int[] bytes, int n);                    // adds n bytes (one per cell) to a file
native int KIo_Line(const char[] path, const char[] head, const char[] text);         // adds a line; head = first line of a new file
native int KIo_Info(int o[3]);                                                         // bytes waiting, written, lost

stock void KIo_Optional() { MarkNativeAsOptional("KIo_Bytes"); MarkNativeAsOptional("KIo_Line"); MarkNativeAsOptional("KIo_Info"); }
stock bool KIo_There() { return GetFeatureStatus(FeatureType_Native, "KIo_Bytes") == FeatureStatus_Available; }

stock void IoLine(const char[] path, const char[] head, const char[] text)
{
	if (KIo_There()) { KIo_Line(path, head, text); return; }
	bool fresh = head[0] && !FileExists(path);
	File f = OpenFile(path, "a");
	if (f == null) return;
	if (fresh) f.WriteLine("%s", head);
	f.WriteLine("%s", text);
	delete f;
}
