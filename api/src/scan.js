// KAYTOS Scan: a program the player downloads, that looks through his PC for cheats after he said yes.
// The page gives him a code (so a scan always belongs to the Steam account that is signed in), the program gets its
// rules here and sends what it found. Everybody sees the result, only the player and the admins see the details.
import { HttpError, now } from './db.js';
import { normalSteam } from './player.js';
import { isMod } from './hub.js';
import { avatarsFor } from './avatars.js';
import RULES from './scanrules.js';

const CODE_SECS = 1800, SCAN_SECS = 7200, ALPHA = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
export const RESULT = {
  clean: { label: 'Clean', text: 'Nothing was found.' },
  part: { label: 'Clean, game closed', text: 'Nothing was found, but the game was not running, so what is inside it was not checked.' },
  look: { label: 'Needs a look', text: 'Something was found that an admin should look at. It does not have to be a cheat.' },
  cheat: { label: 'Cheat found', text: 'A cheat was found.' },
  broken: { label: 'Not finished', text: 'The scan was stopped before it was done.' }
};
let ready = false;
async function ensure(db) {
  if (ready) return;
  await db.query(`CREATE TABLE IF NOT EXISTS kt_scan (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, code CHAR(8) NOT NULL, skey CHAR(48) NOT NULL DEFAULT '', steamid VARCHAR(32) NOT NULL,
    steam64 VARCHAR(20) NOT NULL, name VARCHAR(64) NOT NULL DEFAULT '', created INT UNSIGNED NOT NULL, begun INT UNSIGNED NOT NULL DEFAULT 0, ended INT UNSIGNED NOT NULL DEFAULT 0,
    result VARCHAR(8) NOT NULL DEFAULT '', auto_result VARCHAR(8) NOT NULL DEFAULT '', marked_by VARCHAR(64) NOT NULL DEFAULT '', note VARCHAR(300) NOT NULL DEFAULT '', game VARCHAR(16) NOT NULL DEFAULT '',
    pc VARCHAR(400) NOT NULL DEFAULT '', data MEDIUMTEXT NULL, UNIQUE KEY code (code), KEY steamid (steamid, ended), KEY ended (ended)) DEFAULT CHARSET=utf8mb4`);
  await db.query('CREATE TABLE IF NOT EXISTS kt_scan_rules (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, line VARCHAR(100) NOT NULL) DEFAULT CHARSET=utf8mb4');
  ready = true;
}
const rand = (n, from) => [...crypto.getRandomValues(new Uint8Array(n))].map((b) => from[b % from.length]).join('');
const clean = (v, n) => String(v == null ? '' : v).replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, n);
const int = (v) => Math.max(0, Math.min(4e9, Math.floor(Number(v) || 0)));

export async function body(request, max) {
  const text = await request.text();
  if (text.length > max) throw new HttpError(413, 'Request too large.');
  try { const d = JSON.parse(text); if (d && typeof d === 'object') return d; } catch { /* below */ }
  throw new HttpError(400, 'Bad request.');
}

export async function newCode(db, me) {
  await ensure(db);
  const t = now();
  await db.query('DELETE FROM kt_scan WHERE begun = 0 AND created < ?', [t - CODE_SECS]);
  const [[old]] = await db.query('SELECT code, created FROM kt_scan WHERE steamid = ? AND begun = 0 AND created > ? ORDER BY id DESC LIMIT 1', [me.steamid, t - CODE_SECS + 600]);
  if (old) return { code: old.code, secs: CODE_SECS - (t - Number(old.created)) };
  const code = rand(8, ALPHA);
  await db.query('INSERT INTO kt_scan (code, steamid, steam64, name, created) VALUES (?, ?, ?, ?, ?)', [code, me.steamid, String(me.steam64), clean(me.name, 64), t]);
  return { code, secs: CODE_SECS };
}

// the program starts: "id key" on the first line, the rules after it
export async function begin(db, d) {
  await ensure(db);
  const code = String(d.code || ''), t = now();
  if (!/^[A-Z2-9]{8}$/.test(code)) throw new HttpError(400, 'That code is not right. Get one on kaytos.xyz under Scan.');
  const [[row]] = await db.query('SELECT id, begun, created FROM kt_scan WHERE code = ?', [code]);
  if (!row || Number(row.created) < t - CODE_SECS) throw new HttpError(410, 'This code is too old or not right. Get a new one on kaytos.xyz under Scan.');
  if (Number(row.begun)) throw new HttpError(410, 'This code was already used. Get a new one on kaytos.xyz under Scan.');
  const key = rand(48, ALPHA);
  const [res] = await db.query('UPDATE kt_scan SET begun = ?, skey = ?, pc = ? WHERE id = ? AND begun = 0', [t, key, clean(d.steam, 390), row.id]);
  if (!res.affectedRows) throw new HttpError(410, 'This code was already used.');
  const [more] = await db.query('SELECT line FROM kt_scan_rules LIMIT 600');
  return new Response(`${row.id} ${key}\n${RULES}\n${more.map((m) => m.line.replace(/[\r\n]/g, '')).join('\n')}\n`, { headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' } });
}

// SteamID64s of the accounts on the PC; the program sends "accountid id64 id64 …"
export function accounts(pc) {
  const p = String(pc || '').split(/\s+/).filter(Boolean), out = [];
  if (/^\d{1,10}$/.test(p[0] || '') && p[0] !== '0') out.push(String(76561197960265728n + BigInt(p[0])));
  for (const x of p) if (/^7656119\d{10}$/.test(x) && !out.includes(x)) out.push(x);
  return out;
}

export function judge(d, list, steam64, pc) {
  const f = list.map((x) => ({ l: Math.min(2, int(x.l)), t: clean(x.t, 16), n: clean(x.n, 120), p: clean(x.p, 420), i: clean(x.i, 700) })).slice(0, 300), acc = accounts(pc);
  if (acc.length && !acc.includes(steam64)) f.push({ l: 1, t: 'account', n: 'The Steam account from the website has never been used on this PC', p: '', i: `Accounts on the PC: ${acc.join(', ')}` });
  else if (acc.length && acc[0] !== steam64 && /^[1-9]/.test(String(pc))) f.push({ l: 0, t: 'account', n: 'Another Steam account was signed in during the scan', p: '', i: acc[0] });
  const result = f.some((x) => x.l === 2) ? 'cheat' : d.stopped ? 'broken' : f.some((x) => x.l === 1) ? 'look' : d.game ? 'clean' : 'part';
  return { findings: f.sort((a, b) => b.l - a.l), result };
}

export async function end(db, d) {
  await ensure(db);
  const [[row]] = await db.query('SELECT id, skey, begun, ended, steam64, pc FROM kt_scan WHERE id = ?', [int(d.id)]);
  if (!row || !row.skey || String(d.key) !== row.skey || Number(row.ended)) throw new HttpError(403, 'This scan is not open any more.');
  if (Number(row.begun) < now() - SCAN_SECS) throw new HttpError(410, 'The scan took too long. Please scan again.');
  if (!Array.isArray(d.findings)) throw new HttpError(400, 'Bad request.');
  const j = judge(d, d.findings, String(row.steam64), row.pc), s = d.stats || {};
  const data = { findings: j.findings, admin: Boolean(d.admin), secs: int(d.secs), stats: { modules: int(s.modules), programs: int(s.programs), drivers: int(s.drivers), traces: int(s.traces), files: int(s.files), read: int(s.read) } };
  await db.query('UPDATE kt_scan SET ended = ?, result = ?, auto_result = ?, game = ?, data = ?, skey = ? WHERE id = ?', [now(), j.result, j.result, clean(d.game, 16), JSON.stringify(data), '', row.id]);
  return { ok: true, id: row.id };
}

const view = (r, pics) => ({ id: r.id, steamid: r.steamid, name: r.name || 'Player', avatar: (pics && (pics instanceof Map ? pics.get(r.steamid) : pics[r.steamid])) || '', at: Number(r.ended), game: r.game, result: r.result, label: (RESULT[r.result] || RESULT.look).label, checked: Boolean(r.marked_by) });
const like = (q) => '%' + q.replace(/[\\%_]/g, (c) => '\\' + c) + '%';

export async function list(db, q, page) {
  await ensure(db);
  const s = clean(q, 64), id = normalSteam(s), off = Math.min(1000, int(page)) * 30;
  const [rows] = await db.query(`SELECT id, steamid, name, ended, game, result, marked_by FROM kt_scan WHERE ended > 0 ${s ? 'AND (name LIKE ? OR steamid = ?)' : ''} ORDER BY ended DESC LIMIT 31 OFFSET ?`, s ? [like(s), id || '-', off] : [off]);
  const [[n]] = await db.query("SELECT COUNT(*) AS scans, COUNT(DISTINCT steamid) AS players, SUM(result = 'cheat') AS cheats FROM kt_scan WHERE ended > 0");
  const shown = rows.slice(0, 30), pics = await avatarsFor(db, [...new Set(shown.map((r) => r.steamid))], 6).catch(() => ({}));
  return { scans: shown.map((r) => view(r, pics)), more: rows.length > 30, count: { scans: Number(n.scans), players: Number(n.players), cheats: Number(n.cheats || 0) } };
}

// what everybody may know about it: which parts were looked at and how each went
const PARTS = [['game', 'The running game', ['ingame', 'hidden', 'patched', 'thread', 'gameclosed', 'gamequit', 'nogame', 'restart']], ['programs', 'Running programs', ['program', 'reads', 'overlay']],
  ['drivers', 'Windows and drivers', ['driver', 'testsign', 'kdebug', 'dma']], ['traces', 'Earlier and deleted programs', ['earlier', 'trace', 'deleted', 'site', 'wiped']], ['files', 'All disks', ['file', 'script', 'download']]];
export async function one(db, me, id) {
  await ensure(db);
  const [[r]] = await db.query('SELECT * FROM kt_scan WHERE id = ? AND ended > 0', [int(id)]);
  if (!r) throw new HttpError(404, 'This scan does not exist or is not done yet.');
  const pics = await avatarsFor(db, [r.steamid], 1).catch(() => ({})), mod = Boolean(me && await isMod(db, me)), own = Boolean(me && me.steamid === r.steamid);
  let d = {}; try { d = JSON.parse(r.data) || {}; } catch { d = {}; }
  const f = d.findings || [], worst = (types) => f.filter((x) => types.includes(x.t)).reduce((a, x) => Math.max(a, x.l), 0);
  const out = { ...view(r, pics), text: (RESULT[r.result] || RESULT.look).text, note: r.note, secs: d.secs || 0, admin: Boolean(d.admin), stats: d.stats || {}, canMark: mod, own,
    parts: PARTS.map(([k, label, types]) => ({ k, label, level: k === 'game' && !r.game ? -1 : worst(types), n: f.filter((x) => x.l > 0 && types.includes(x.t)).length })) };
  if (mod || own) out.findings = f;
  if (mod) { out.auto = (RESULT[r.auto_result] || RESULT.look).label; out.markedBy = r.marked_by; const [old] = await db.query('SELECT id, ended, result FROM kt_scan WHERE steamid = ? AND ended > 0 AND id <> ? ORDER BY ended DESC LIMIT 10', [r.steamid, r.id]); out.others = old.map((o) => ({ id: o.id, at: Number(o.ended), label: (RESULT[o.result] || RESULT.look).label })); }
  return out;
}

// an admin has looked at it: his word counts. He can also take it away.
export async function mark(db, me, id, d) {
  if (!(await isMod(db, me))) throw new HttpError(403, 'Only admins can do that.');
  if (d.remove) { await db.query('DELETE FROM kt_scan WHERE id = ?', [int(id)]); return { ok: true, removed: true }; }
  if (!['clean', 'look', 'cheat'].includes(d.result)) throw new HttpError(400, 'Bad request.');
  await db.query('UPDATE kt_scan SET result = ?, marked_by = ?, note = ? WHERE id = ? AND ended > 0', [d.result, clean(me.name, 64), clean(d.note, 300), int(id)]);
  return one(db, me, id);
}
