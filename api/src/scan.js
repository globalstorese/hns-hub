// KAYTOS Scan: a program the player downloads, that looks through his PC for cheats after he said yes.
// The page gives him a code (so a scan always belongs to the Steam account that is signed in), the program gets its
// rules here and sends what it found. Everybody sees the result, only the player and the admins see the details.
import { HttpError, now } from './db.js';
import { normalSteam } from './player.js';
import { isMod } from './hub.js';
import { avatarsFor } from './avatars.js';
import { check } from './check.js';
import FILES from './csgofiles.js';
import EXE from '../../web/files/KAYTOS_Scan.exe';

// The list of what to look for is only in the database (kt_scan_rules, one line each): K name of a cheat, W word that is
// only a hint, A name that is fine, D cheat site, V driver cheats use, S word found inside cheats, M movement word, G word of the game.
const VERSION = '1.3', CODE_SECS = 1800, SCAN_SECS = 7200, ALPHA = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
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
  // fingerprints an admin has decided about: cheat = always found from now on, ok = never reported again
  await db.query(`CREATE TABLE IF NOT EXISTS kt_scan_files (hash CHAR(32) NOT NULL PRIMARY KEY, kind VARCHAR(8) NOT NULL, label VARCHAR(48) NOT NULL DEFAULT '', path VARCHAR(200) NOT NULL DEFAULT '',
    by_name VARCHAR(64) NOT NULL DEFAULT '', at INT UNSIGNED NOT NULL DEFAULT 0, scan_id INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4`);
  await db.query('CREATE TABLE IF NOT EXISTS kt_scan_seen (scan_id INT UNSIGNED NOT NULL, hash CHAR(32) NOT NULL, PRIMARY KEY (scan_id, hash), KEY hash (hash)) DEFAULT CHARSET=ascii');
  await db.query('CREATE TABLE IF NOT EXISTS kt_scan_pc (scan_id INT UNSIGNED NOT NULL, kind CHAR(1) NOT NULL, hash CHAR(32) NOT NULL, PRIMARY KEY (scan_id, kind), KEY hash (hash)) DEFAULT CHARSET=ascii');
  // the questions the program has to answer while it runs
  await db.query(`CREATE TABLE IF NOT EXISTS kt_scan_run (scan_id INT UNSIGNED NOT NULL PRIMARY KEY, nonce CHAR(32) NOT NULL, was CHAR(32) NOT NULL DEFAULT '', step TINYINT NOT NULL DEFAULT 0,
    bad VARCHAR(40) NOT NULL DEFAULT '', ip CHAR(64) NOT NULL DEFAULT '', here TINYINT NOT NULL DEFAULT 0, at4 INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=ascii`);
  // written by the server plugin (kaytos_pcscan): who is on the server, and his last minutes when he was asked
  await db.query("CREATE TABLE IF NOT EXISTS kt_scan_here (steamid VARCHAR(32) NOT NULL PRIMARY KEY, code CHAR(8) NOT NULL DEFAULT '', ip CHAR(64) NOT NULL DEFAULT '', seen INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4");
  await db.query("CREATE TABLE IF NOT EXISTS kt_scan_proof (id INT UNSIGNED NOT NULL PRIMARY KEY, steamid VARCHAR(32) NOT NULL, at INT UNSIGNED NOT NULL, map VARCHAR(64) NOT NULL DEFAULT '', length_ms INT UNSIGNED NOT NULL DEFAULT 0, players TEXT NOT NULL, done TINYINT NOT NULL DEFAULT 0, KEY steamid (steamid, at)) DEFAULT CHARSET=utf8mb4");
  await db.query('CREATE TABLE IF NOT EXISTS kt_scan_frames (proof INT UNSIGNED NOT NULL, steamid VARCHAR(35) NOT NULL, chunk SMALLINT UNSIGNED NOT NULL, data MEDIUMTEXT NOT NULL, PRIMARY KEY (proof, steamid, chunk)) DEFAULT CHARSET=ascii');
  await db.query("ALTER TABLE kt_scan_here ADD COLUMN game VARCHAR(8) NOT NULL DEFAULT 'CS:GO'").catch(() => {});      // which of our servers he is on; there already after the first time
  // who was asked to scan (!scan on the server, kaytos_pcscan)
  await db.query(`CREATE TABLE IF NOT EXISTS kt_scan_ask (steamid VARCHAR(32) NOT NULL PRIMARY KEY, name VARCHAR(64) NOT NULL DEFAULT '', by_name VARCHAR(64) NOT NULL DEFAULT '',
    by_id VARCHAR(32) NOT NULL DEFAULT '', at INT UNSIGNED NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4`);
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

// ---- is it really our program that answers? It has to hash the whole file and its code in memory with a new number each time.
const hex = (b) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, '0')).join('');
const sha256 = async (b) => hex(await crypto.subtle.digest('SHA-256', b));
let program = null;
async function exe() {
  if (program) return program;
  const b = new Uint8Array(EXE), v = new DataView(b.buffer, b.byteOffset, b.byteLength), lf = v.getUint32(60, true), n = v.getUint16(lf + 6, true), first = lf + 24 + v.getUint16(lf + 20, true);
  let code = new Uint8Array(0);
  for (let i = 0; i < n; i++) { const s = first + 40 * i; if (v.getUint32(s + 36, true) & 0x20) { const at = v.getUint32(s + 20, true); code = b.subarray(at, at + Math.min(v.getUint32(s + 8, true), v.getUint32(s + 16, true))); break; } }
  program = { b, code, build: (await sha256(b)).slice(0, 32) }; return program;
}
async function answerOf(nonce, key, step) {
  const p = await exe(), q = new TextEncoder().encode(`${nonce}:${key}:${step}:`), a = new Uint8Array(q.length + p.b.length + p.code.length);
  a.set(q); a.set(p.b, q.length); a.set(p.code, q.length + p.b.length); return (await sha256(a)).slice(0, 32);
}
export const ipHash = async (request) => { const ip = request.headers.get('cf-connecting-ip') || ''; return /^\d+\.\d+\.\d+\.\d+$/.test(ip) ? sha256(new TextEncoder().encode('kaytos-ip|' + ip)) : ''; };   // the game server only knows IPv4
async function checkStep(run, key, step, a) {
  if (a === await answerOf(run.nonce, key, step) || run.was && a === await answerOf(run.was, key, step)) return '';
  return 'answer';
}
export async function step(db, d) {
  await ensure(db);
  const [[row]] = await db.query('SELECT r.*, s.skey, s.ended FROM kt_scan_run r JOIN kt_scan s ON s.id = r.scan_id WHERE r.scan_id = ?', [int(d.id)]);
  if (!row || !row.skey || String(d.key) !== row.skey || Number(row.ended)) throw new HttpError(403, 'This scan is not open any more.');
  const n = int(d.step), text = (x) => new Response(x + '\n', { headers: { 'content-type': 'text/plain', 'cache-control': 'no-store' } });
  if (n === Number(row.step)) return text(row.nonce);            // the answer got lost on the way: same question again
  if (n < 1 || n > 4 || n < Number(row.step)) throw new HttpError(400, 'Bad request.');
  const bad = await checkStep(row, row.skey, n, String(d.a)), nonce = rand(32, '0123456789abcdef');
  await db.query('UPDATE kt_scan_run SET was = nonce, nonce = ?, step = ?, bad = IF(? = \'\', bad, ?), at4 = IF(? = 4, ?, at4) WHERE scan_id = ?', [nonce, n, bad, bad, n, now(), row.scan_id]);
  return text(nonce);
}

// the program starts: "id key" on the first line, the rules after it
export async function begin(db, d, ip = '') {
  await ensure(db);
  const code = String(d.code || ''), t = now();
  if (!/^[A-Z2-9]{8}$/.test(code)) throw new HttpError(400, 'That code is not right. Get one on kaytos.xyz under Scan.');
  if (String(d.version) !== VERSION || String(d.build) !== (await exe()).build) throw new HttpError(426, 'This is not the newest KAYTOS Scan. Download it again on kaytos.xyz under Scan.');
  const [[row]] = await db.query('SELECT id, steamid, begun, created FROM kt_scan WHERE code = ?', [code]);
  if (!row || Number(row.created) < t - CODE_SECS) throw new HttpError(410, 'This code is too old or not right. Get a new one on kaytos.xyz under Scan.');
  if (Number(row.begun)) throw new HttpError(410, 'This code was already used. Get a new one on kaytos.xyz under Scan.');
  const key = rand(48, ALPHA);
  const [res] = await db.query('UPDATE kt_scan SET begun = ?, skey = ?, pc = ? WHERE id = ? AND begun = 0', [t, key, clean(d.steam, 390), row.id]);
  if (!res.affectedRows) throw new HttpError(410, 'This code was already used.');
  const nonce = rand(32, '0123456789abcdef'), [[here]] = await db.query('SELECT seen FROM kt_scan_here WHERE steamid = ? AND seen > ?', [row.steamid, t - 45]);
  await db.query('REPLACE INTO kt_scan_run (scan_id, nonce, ip, here) VALUES (?, ?, ?, ?)', [row.id, nonce, ip, here ? 1 : 0]);
  const [more] = await db.query('SELECT line FROM kt_scan_rules ORDER BY id LIMIT 1400');
  if (!more.length) console.error('kt_scan_rules is empty');
  const [files] = await db.query("SELECT hash, label FROM kt_scan_files WHERE kind = 'cheat' ORDER BY at DESC LIMIT 15000");
  return new Response(`${row.id} ${key} ${nonce}\n${FILES}\n${more.map((m) => m.line.replace(/[\r\n]/g, '')).join('\n')}\n${files.map((f) => `H|${f.hash}|${f.label.replace(/[|\r\n]/g, ' ')}`).join('\n')}\n`, { headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' } });
}

// SteamID64s of the accounts on the PC; the program sends "accountid id64 id64 …"
export function accounts(pc) {
  const p = String(pc || '').split(/\s+/).filter(Boolean), out = [];
  if (/^\d{1,10}$/.test(p[0] || '') && p[0] !== '0') out.push(String(76561197960265728n + BigInt(p[0])));
  for (const x of p) if (/^7656119\d{10}$/.test(x) && !out.includes(x)) out.push(x);
  return out;
}

const HASH = /^[0-9a-f]{32}$/;
// files: what the admins decided about fingerprints, alts: accounts that were scanned on the same PC before
export function judge(d, list, steam64, pc, files = new Map(), alts = []) {
  const f = list.map((x) => ({ l: Math.min(2, int(x.l)), t: clean(x.t, 16), n: clean(x.n, 120), p: clean(x.p, 420), i: clean(x.i, 700), ...(HASH.test(x.h) ? { h: x.h } : {}), ...(HASH.test(x.s) ? { s: x.s } : {}) })).slice(0, 300), acc = accounts(pc);
  if (acc.length && !acc.includes(steam64)) f.push({ l: 1, t: 'account', n: 'The Steam account from the website has never been used on this PC', p: '', i: `Accounts on the PC: ${acc.join(', ')}` });
  else if (acc.length && acc[0] !== steam64 && /^[1-9]/.test(String(pc))) f.push({ l: 0, t: 'account', n: 'Another Steam account was signed in during the scan', p: '', i: acc[0] });
  for (const x of f) {
    const k = [files.get(x.h), files.get(x.s)].filter(Boolean), c = k.find((y) => y.kind === 'cheat'), o = k.find((y) => y.kind === 'ok');
    if (c) { x.l = 2; x.i = [c.label, x.i].filter(Boolean).join(': '); } else if (o) { x.l = 0; x.ok = 1; }
  }
  const bad = alts.filter((a) => a.cheat), fine = alts.filter((a) => !a.cheat), names = (l) => l.map((a) => `${a.name} (${a.steamid})`).join(', ');
  // who the others are is only for the admins (m)
  if (bad.length) f.push({ l: 1, t: 'alt', n: 'A cheat was found on this PC before, with another Steam account', p: '', i: names(bad), m: 1 });
  if (fine.length) f.push({ l: 0, t: 'alt', n: 'This PC was also scanned with another Steam account', p: '', i: names(fine), m: 1 });
  const result = f.some((x) => x.l === 2) ? 'cheat' : d.stopped ? 'broken' : f.some((x) => x.l === 1) ? 'look' : d.game ? 'clean' : 'part';
  return { findings: f.sort((a, b) => b.l - a.l), result };
}

const toSteam = (id64) => { const n = BigInt(id64) - 76561197960265728n; return `STEAM_0:${n % 2n}:${n / 2n}`; };
// Other accounts on the same PC: at least two of its three marks have to fit. Accounts that are saved in Steam on it count
// when a cheat was found with them.
async function sameAs(db, id, steamid, marks, pc) {
  const out = new Map();
  if (marks.length >= 2) {
    const [rows] = await db.query(`SELECT s.steamid, MAX(s.name) AS name, SUM(s.result = 'cheat') AS cheats FROM (SELECT scan_id FROM kt_scan_pc WHERE ${marks.map(() => '(kind = ? AND hash = ?)').join(' OR ')} GROUP BY scan_id HAVING COUNT(*) >= 2) m
      JOIN kt_scan s ON s.id = m.scan_id WHERE s.id <> ? AND s.steamid <> ? AND s.ended > 0 GROUP BY s.steamid LIMIT 8`, [...marks.flat(), id, steamid]);
    for (const r of rows) out.set(r.steamid, { steamid: r.steamid, name: r.name, cheat: Number(r.cheats) > 0 });
  }
  const acc = accounts(pc).map(toSteam).filter((x) => x !== steamid);
  if (acc.length) { const [rows] = await db.query("SELECT steamid, MAX(name) AS name FROM kt_scan WHERE result = 'cheat' AND steamid IN (?) GROUP BY steamid", [acc]); for (const r of rows) out.set(r.steamid, { steamid: r.steamid, name: r.name, cheat: true }); }
  return [...out.values()];
}
async function decided(db, hashes) {
  if (!hashes.length) return new Map();
  const [rows] = await db.query('SELECT hash, kind, label FROM kt_scan_files WHERE hash IN (?)', [hashes]);
  return new Map(rows.map((r) => [r.hash, r]));
}
// what the site and the game server know themselves, whatever the program says
async function proofs(db, row, d) {
  const f = [], add = (l, t, n, i = '') => f.push({ l, t, n, p: '', i }), t = now(), begun = Number(row.begun);
  const [[run]] = await db.query('SELECT * FROM kt_scan_run WHERE scan_id = ?', [row.id]), [[here]] = await db.query('SELECT * FROM kt_scan_here WHERE steamid = ?', [row.steamid]), [[ask]] = await db.query('SELECT at, by_name FROM kt_scan_ask WHERE steamid = ?', [row.steamid]);
  if (!run) return f;
  if (!d.stopped) {
    const bad = run.bad || await checkStep(run, row.skey, 5, String(d.a)), files = int(d.stats && d.stats.files), secs = Number(run.at4) ? t - Number(run.at4) : 0;
    if (bad) add(1, 'tamper', 'The scan program was changed, or something else answered for it. This result can not be trusted');
    else if (Number(run.step) < 4) add(1, 'tamper', 'The scan program left out some of the questions of the site. This result can not be trusted');
    else if (files > 300000 * (secs + 2)) add(1, 'tamper', 'The disks were searched faster than a PC can do that. This result can not be trusted', `${files} files in ${secs} seconds`);
  }
  const on = here && Number(run.here) && Number(here.seen) >= begun + 15;      // he was on the server when it started and also after that
  const hg = (here && here.game) || 'CS:GO';
  if (on && d.game !== hg) add(1, 'otherpc', `He was playing on our ${hg} server during the scan, but ${hg} was not running on this PC`, 'Was another PC scanned?');
  if (on && d.game === hg) add(0, 'server', String(d.server || '').split(' ').includes(here.code) ? 'The game on this PC is the one that is on our server' : "The code of our server was not found in the game. That can happen when the game's console is switched off");
  if (on && run.ip && here.ip && run.ip !== here.ip) add(1, 'otherpc', 'This PC has another internet address than the player on our server', 'Another PC, or a VPN');
  if (ask && Number(ask.at) <= begun && begun - Number(ask.at) < 86400) { const m = Math.floor((begun - Number(ask.at)) / 60); add(0, 'asked', `The scan was started ${m < 1 ? 'right away' : m + ' min'} after he was asked`, m > 5 ? 'That is long enough to delete something. Look at the earlier programs' : ''); }
  return f;
}
const hashesOf = (f) => [...new Set(f.flatMap((x) => [x.h, x.s]).filter((h) => HASH.test(h || '')))].slice(0, 400);

export async function end(db, d) {
  await ensure(db);
  const [[row]] = await db.query('SELECT id, skey, begun, ended, steam64, steamid, pc FROM kt_scan WHERE id = ?', [int(d.id)]);
  if (!row || !row.skey || String(d.key) !== row.skey || Number(row.ended)) throw new HttpError(403, 'This scan is not open any more.');
  if (Number(row.begun) < now() - SCAN_SECS) throw new HttpError(410, 'The scan took too long. Please scan again.');
  if (!Array.isArray(d.findings)) throw new HttpError(400, 'Bad request.');
  const extra = await proofs(db, row, d);
  const marks = Array.isArray(d.pc) ? ['u', 'd', 'g'].map((k, i) => [k, String(d.pc[i] || '')]).filter((m) => HASH.test(m[1])) : [];
  const j = judge(d, [...extra, ...d.findings], String(row.steam64), row.pc, await decided(db, hashesOf(d.findings)), await sameAs(db, row.id, row.steamid, marks, row.pc)), s = d.stats || {}, seen = hashesOf(j.findings);
  const data = { findings: j.findings, admin: Boolean(d.admin), secs: int(d.secs), stats: { modules: int(s.modules), programs: int(s.programs), drivers: int(s.drivers), traces: int(s.traces), files: int(s.files), read: int(s.read), game: int(s.game) } };
  await db.query('UPDATE kt_scan SET ended = ?, result = ?, auto_result = ?, game = ?, data = ?, skey = ? WHERE id = ?', [now(), j.result, j.result, clean(d.game, 16), JSON.stringify(data), '', row.id]);
  if (marks.length) await db.query('INSERT IGNORE INTO kt_scan_pc (scan_id, kind, hash) VALUES ?', [marks.map((m) => [row.id, ...m])]);
  if (seen.length) await db.query('INSERT IGNORE INTO kt_scan_seen (scan_id, hash) VALUES ?', [seen.map((h) => [row.id, h])]);
  return { ok: true, id: row.id };
}

const view = (r, pics) => ({ id: r.id, steamid: r.steamid, name: r.name || 'Player', avatar: (pics && (pics instanceof Map ? pics.get(r.steamid) : pics[r.steamid])) || '', at: Number(r.ended), game: r.game, result: r.result, label: (RESULT[r.result] || RESULT.look).label, checked: Boolean(r.marked_by) });
const like = (q) => '%' + q.replace(/[\\%_]/g, (c) => '\\' + c) + '%';

export async function list(db, q, page, me) {
  await ensure(db);
  const s = clean(q, 64), id = normalSteam(s), off = Math.min(1000, int(page)) * 30;
  const [rows] = await db.query(`SELECT id, steamid, name, ended, game, result, marked_by FROM kt_scan WHERE ended > 0 ${s ? 'AND (name LIKE ? OR steamid = ?)' : ''} ORDER BY ended DESC LIMIT 31 OFFSET ?`, s ? [like(s), id || '-', off] : [off]);
  const [[n]] = await db.query("SELECT COUNT(*) AS scans, COUNT(DISTINCT steamid) AS players, SUM(result = 'cheat') AS cheats FROM kt_scan WHERE ended > 0");
  const shown = rows.slice(0, 30), pics = await avatarsFor(db, [...new Set(shown.map((r) => r.steamid))], 6).catch(() => ({}));
  const day = now() - 86400, open = `FROM kt_scan_ask a WHERE a.at > ? AND NOT EXISTS (SELECT 1 FROM kt_scan s WHERE s.steamid = a.steamid AND s.ended >= a.at)`;
  let asked = null, waiting = [];
  if (me) {
    const [[a]] = await db.query(`SELECT a.by_name, a.at ${open} AND a.steamid = ?`, [day, me.steamid]); if (a) asked = { by: a.by_name, at: Number(a.at) };
    if (await isMod(db, me)) { const [w] = await db.query(`SELECT a.steamid, a.name, a.by_name, a.at ${open} ORDER BY a.at DESC LIMIT 20`, [day]); waiting = w.map((x) => ({ steamid: x.steamid, name: x.name, by: x.by_name, at: Number(x.at) })); }
  }
  return { asked, waiting, scans: shown.map((r) => view(r, pics)), more: rows.length > 30, count: { scans: Number(n.scans), players: Number(n.players), cheats: Number(n.cheats || 0) } };
}

// what everybody may know about it: which parts were looked at and how each went
const PARTS = [['game', 'The game', ['ingame', 'hidden', 'patched', 'thread', 'gameclosed', 'gamequit', 'nogame', 'restart', 'swapped', 'changedfile', 'otherpc', 'tamper']], ['programs', 'Programs and macros', ['program', 'reads', 'overlay', 'macro']],
  ['drivers', 'Windows and drivers', ['driver', 'testsign', 'kdebug', 'dma']], ['traces', 'Earlier and deleted programs', ['earlier', 'trace', 'deleted', 'opened', 'site', 'browser', 'defender', 'usb', 'wiped']], ['files', 'All disks', ['file', 'script', 'download']]];
export async function one(db, me, id) {
  await ensure(db);
  const [[r]] = await db.query('SELECT * FROM kt_scan WHERE id = ? AND ended > 0', [int(id)]);
  if (!r) throw new HttpError(404, 'This scan does not exist or is not done yet.');
  const pics = await avatarsFor(db, [r.steamid], 1).catch(() => ({})), mod = Boolean(me && await isMod(db, me)), own = Boolean(me && me.steamid === r.steamid);
  let d = {}; try { d = JSON.parse(r.data) || {}; } catch { d = {}; }
  const f = d.findings || [], worst = (types) => f.filter((x) => types.includes(x.t)).reduce((a, x) => Math.max(a, x.l), 0);
  const out = { ...view(r, pics), text: (RESULT[r.result] || RESULT.look).text, note: r.note, secs: d.secs || 0, admin: Boolean(d.admin), stats: d.stats || {}, canMark: mod, own,
    parts: PARTS.map(([k, label, types]) => ({ k, label, level: k === 'game' && !r.game ? -1 : worst(types), n: f.filter((x) => x.l > 0 && types.includes(x.t)).length })) };
  if (mod || own) {
    const all = hashesOf(f), files = await decided(db, all), count = new Map();
    if (mod && all.length) { const [c] = await db.query('SELECT e.hash, COUNT(DISTINCT s.steamid) AS n, MAX(s.id) AS id FROM kt_scan_seen e JOIN kt_scan s ON s.id = e.scan_id WHERE e.hash IN (?) AND s.steamid <> ? GROUP BY e.hash', [all, r.steamid]); for (const x of c) count.set(x.hash, { n: Number(x.n), id: x.id }); }
    out.findings = f.map((x, i) => {
      const { h, s, m, ...rest } = x; if (!mod) return m ? { ...rest, i: '' } : rest;
      const k = files.get(h) || files.get(s), c = count.get(h) || count.get(s); return { ...rest, no: i, file: h ? 1 : 0, kind: k ? k.kind : '', others: c ? c.n : 0, other: c ? c.id : 0 };
    });
  }
  if (mod) { const p = await proofOf(db, r); out.proof = p ? { at: Number(p.at), map: p.map, ms: Number(p.length_ms) } : null; }
  out.checker = await check(db, r.steamid).then((c) => ({ id: c.overall.id, label: c.overall.label })).catch(() => null);
  if (mod) { out.auto = (RESULT[r.auto_result] || RESULT.look).label; out.markedBy = r.marked_by; const [old] = await db.query('SELECT id, ended, result FROM kt_scan WHERE steamid = ? AND ended > 0 AND id <> ? ORDER BY ended DESC LIMIT 10', [r.steamid, r.id]); out.others = old.map((o) => ({ id: o.id, at: Number(o.ended), label: (RESULT[o.result] || RESULT.look).label })); }
  return out;
}

// an admin has looked at it: his word counts. He can also take it away.
export async function mark(db, me, id, d) {
  if (!(await isMod(db, me))) throw new HttpError(403, 'Only admins can do that.');
  await ensure(db);
  if (d.remove) { for (const [t, c] of [['kt_scan', 'id'], ['kt_scan_pc', 'scan_id'], ['kt_scan_seen', 'scan_id'], ['kt_scan_run', 'scan_id']]) await db.query(`DELETE FROM ${t} WHERE ${c} = ?`, [int(id)]); return { ok: true, removed: true }; }
  if (d.file != null) return markFile(db, me, id, d);
  if (!['clean', 'look', 'cheat'].includes(d.result)) throw new HttpError(400, 'Bad request.');
  await db.query('UPDATE kt_scan SET result = ?, marked_by = ?, note = ? WHERE id = ? AND ended > 0', [d.result, clean(me.name, 64), clean(d.note, 300), int(id)]);
  return one(db, me, id);
}

// one file of a scan: from now on it is a cheat, or it is fine, for everybody. '' takes that back.
async function markFile(db, me, id, d) {
  const [[r]] = await db.query('SELECT data, result, marked_by, steam64, pc, game FROM kt_scan WHERE id = ? AND ended > 0', [int(id)]);
  let data; try { data = JSON.parse(r.data); } catch { throw new HttpError(404, 'This scan does not exist.'); }
  const x = (data.findings || [])[int(d.file)], h = x ? hashesOf([x]) : [];
  if (!h.length) throw new HttpError(400, 'This file has no fingerprint.');
  if (!['cheat', 'ok', ''].includes(d.kind)) throw new HttpError(400, 'Bad request.');
  if (!d.kind) await db.query('DELETE FROM kt_scan_files WHERE hash IN (?)', [h]);
  else {
    const name = clean(d.label, 46).replace(/\|/g, ' ') || clean(x.p.split('\\').pop(), 46) || 'Cheat';
    await db.query('REPLACE INTO kt_scan_files (hash, kind, label, path, by_name, at, scan_id) VALUES ?', [h.map((y) => [y, d.kind, name, clean(x.p, 200), clean(me.name, 64), now(), int(id)])]);
  }
  // this scan follows at once; what other players were told before stays until an admin looks at them
  for (const y of data.findings) if (hashesOf([y]).some((z) => h.includes(z))) { if (y.was == null) y.was = y.l; y.l = d.kind === 'cheat' ? 2 : d.kind === 'ok' ? 0 : y.was; }
  const l = Math.max(0, ...data.findings.map((y) => y.l)), result = l === 2 ? 'cheat' : l === 1 ? 'look' : r.game ? 'clean' : 'part';
  await db.query('UPDATE kt_scan SET data = ?, auto_result = ?, result = ? WHERE id = ?', [JSON.stringify(data), result, r.marked_by || r.result === 'broken' && l < 2 ? r.result : result, int(id)]);
  return one(db, me, id);
}

// for the profile and the Checker: the player's last scan
export async function ofPlayer(db, steamid) {
  await ensure(db);
  const id = normalSteam(steamid); if (!id) throw new HttpError(400, 'This is not a SteamID.');
  const [rows] = await db.query('SELECT id, ended, game, result FROM kt_scan WHERE steamid = ? AND ended > 0 ORDER BY ended DESC LIMIT 1', [id]);
  // both servers: the one that knows more about him, and the less human of the two
  const two = (await Promise.all(['csgo', 'cs16'].map((g) => check(db, id, g).then((x) => x.overall).catch(() => null)))).filter(Boolean).sort((x, y) => (y.id !== 'none') - (x.id !== 'none') || y.score - x.score);
  const c = two[0] ? { id: two[0].id, label: two[0].label } : null;
  return { scan: rows[0] ? { id: rows[0].id, at: Number(rows[0].ended), result: rows[0].result, label: (RESULT[rows[0].result] || RESULT.look).label } : null, checker: c };
}

// the last minutes on the server before he was asked, for the 3D viewer (the same shape as a recorded round)
async function proofOf(db, r) {
  const [[p]] = await db.query('SELECT * FROM kt_scan_proof WHERE steamid = ? AND done = 1 AND at BETWEEN ? AND ? ORDER BY at DESC LIMIT 1', [r.steamid, Number(r.begun) - 86400, Number(r.ended)]);
  return p || null;
}
export async function proof(db, me, id) {
  await ensure(db);
  if (!(await isMod(db, me))) throw new HttpError(403, 'Only admins can see that.');
  const [[r]] = await db.query('SELECT steamid, begun, ended FROM kt_scan WHERE id = ? AND ended > 0', [int(id)]), p = r && await proofOf(db, r);
  if (!p) throw new HttpError(404, 'Nothing was recorded for this scan.');
  const [chunks] = await db.query('SELECT steamid, data FROM kt_scan_frames WHERE proof = ? ORDER BY steamid, chunk', [p.id]), frames = {};
  for (const c of chunks) frames[c.steamid] = (frames[c.steamid] || '') + c.data;
  const players = String(p.players).split('\n').filter(Boolean).map((l) => l.split('|')).map((f) => {
    const sides = []; for (const x of (frames[f[0]] || '').split(';')) { const v = x.split(','), s = v.length === 7 ? Number(v[6]) >> 5 & 3 : 0; if (s && (!sides.length || sides[sides.length - 1].side !== s)) sides.push({ ms: Number(v[0]), side: s }); }
    return { id: f[0], name: f[1] || 'Player', side: sides.length ? sides[sides.length - 1].side : Number(f[2]), sides, team: 0, surviveMs: 0, kills: 0, deaths: 0, alive: true };
  }).filter((x) => frames[x.id]);
  return { key: 'scan' + id, no: 1, map: p.map, freezeMs: 0, lengthMs: Number(p.length_ms), ttTeam: 1, result: '', suspect: r.steamid, players, events: [], nades: [], frames };
}
