// the database of KaytosCore (kt_sql_* in kaytos.cfg) for the small plugins next to it
#include <sqlx>
new Handle:g_hDb = Empty_Handle;
stock get_configsdir_(o[], len) { get_localinfo("amxx_configsdir", o, len); add(o, len, "/kaytos.cfg"); }
stock db_open() {
	new h[64], u[64], p[64], d[64];
	get_cvar_string("kt_sql_host", h, charsmax(h)); get_cvar_string("kt_sql_user", u, charsmax(u)); get_cvar_string("kt_sql_pass", p, charsmax(p)); get_cvar_string("kt_sql_db", d, charsmax(d));
	if (!h[0]) {                                                    // a server without KaytosCore: read the same file ourselves
		new f[128], l[200], k[32], v[128]; get_configsdir_(f, charsmax(f));
		new t = fopen(f, "rt");
		if (t) {
			while (!feof(t)) {
				fgets(t, l, charsmax(l)); trim(l); parse(l, k, charsmax(k), v, charsmax(v));
				if (equal(k, "kt_sql_host")) copy(h, charsmax(h), v); else if (equal(k, "kt_sql_user")) copy(u, charsmax(u), v);
				else if (equal(k, "kt_sql_pass")) copy(p, charsmax(p), v); else if (equal(k, "kt_sql_db")) copy(d, charsmax(d), v);
			}
			fclose(t);
		}
	}
	if (!h[0] || !d[0]) return 0;
	g_hDb = SQL_MakeDbTuple(h, u, p, d, 10);
	SQL_SetCharset(g_hDb, "utf8mb4");
	return 1;
}
stock db_close() if (g_hDb != Empty_Handle) SQL_FreeHandle(g_hDb);
stock db_run(const q[]) if (g_hDb != Empty_Handle) SQL_ThreadQuery(g_hDb, "db_done", q);
public db_done(fail, Handle:q, const err[], num, const data[], size, Float:t) if (fail != TQUERY_SUCCESS && num != 1060) log_amx("SQL %d: %s", num, err);      // 1060: the column is there already
stock db_esc(const s[], o[], len) { SQL_QuoteString(Empty_Handle, o, len, s); }
stock steam0(id, o[], len) { get_user_authid(id, o, len); if (equal(o, "STEAM_", 6)) { o[6] = '0'; return 1; } o[0] = 0; return 0; }
