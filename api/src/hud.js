// The CS:GO HUD each player designs on the site (page HUD). kaytos_hud.smx reads cg_hud every 3 seconds.
// The design is one line of text, see server/csgo/scripting/kaytos_hud.sp; the rules here are the same.
// Three designs: code (normal), ct (as CT) and watch (watching others); empty ones follow the normal one.
import { HttpError } from './db.js';

const OLD = ['sp', 'pr', 'ky', 'di', 'st', 'sy', 'mx', 'gs', 'bj', 'hg', 'gn', 'bh', 'br', 'tp', 'cl', 'pg'];
const IDS = [...OLD, 'hp', 'sc', 'rt', 'hi', 'wa', 'ld', 'al', 'sb', 'sf', 'pa', 'kd', 'mp', 'vs'];
const PLACES = 6;             // free text slots in the game; parts at the same x and y share one
const LOOKS = 5;              // own looks a player can keep
const PART = /^([a-z]{2}),([opf]),([1-3]),([1-5]),([0-9a-f]{6}),(\d{1,4}),(\d{1,4}),([A-Za-z0-9 .:+-]{0,10})$/;
const HEAD2 = [/^2$/, /^L[01]$/, /^M[012]$/, /^K[012]$/, /^D[01]$/, /^S[01]$/];
const HEAD3 = [/^3$/, ...HEAD2.slice(1), /^R[01]$/, /^H[01]{5}$/];

export function checkCode(code) {
  const parts = String(code || '').trim().split(';');
  const three = parts[0] === '3', head = three ? HEAD3 : HEAD2;
  // version 2 names every part it knew; version 3 only those that are on
  if (!head.every((h, i) => h.test(parts[i])) || (three ? parts.length <= head.length : parts.length !== head.length + OLD.length)) throw new HttpError(400, 'This is not a HUD code. Reload the page.');
  const places = new Set();
  const seen = new Set();
  for (const p of parts.slice(head.length)) {
    const m = PART.exec(p);
    if (!m || !(three ? IDS : OLD).includes(m[1]) || seen.has(m[1]) || Number(m[6]) > 1000 || Number(m[7]) > 1000) throw new HttpError(400, 'This is not a HUD code.');
    seen.add(m[1]);
    if (m[2] === 'f') places.add(m[6] + ',' + m[7]);
  }
  if (places.size > PLACES) throw new HttpError(400, `The game has ${PLACES} places for free text. Stack some parts under each other.`);
  return parts.join(';');
}

// own looks as text: name, tab, design, new line
export function checkLooks(list) {
  if (!Array.isArray(list) || list.length > LOOKS) throw new HttpError(400, `You can keep ${LOOKS} looks.`);
  const names = new Set();
  return list.map((l) => {
    const name = String((l && l.name) || '').trim();
    if (!/^[A-Za-z0-9 .:+-]{1,16}$/.test(name)) throw new HttpError(400, 'Use letters and numbers for the name, 16 at most.');
    if (names.has(name.toLowerCase())) throw new HttpError(400, 'You have a look with that name already.');
    names.add(name.toLowerCase());
    return `${name}\t${checkCode(l.code)}\n`;
  }).join('');
}
const readLooks = (text) => String(text || '').split('\n').filter(Boolean).map((l) => { const i = l.indexOf('\t'); return { name: l.slice(0, i), code: l.slice(i + 1) }; });

let ready = false;
async function ensure(db) {
  if (ready) return;
  await db.query(`CREATE TABLE IF NOT EXISTS cg_hud (steamid VARCHAR(32) NOT NULL PRIMARY KEY, enabled TINYINT NOT NULL DEFAULT 1,
    code VARCHAR(2000) NOT NULL DEFAULT '', ct VARCHAR(2000) NOT NULL DEFAULT '', watch VARCHAR(2000) NOT NULL DEFAULT '', looks TEXT,
    updated INT UNSIGNED NOT NULL DEFAULT 0, KEY updated (updated)) DEFAULT CHARSET=utf8mb4`);
  // made before version 3
  const [cols] = await db.query('SHOW COLUMNS FROM cg_hud');
  const has = (n) => cols.some((c) => c.Field === n);
  if (!cols.some((c) => c.Field === 'code' && /2000/.test(c.Type))) await db.query("ALTER TABLE cg_hud MODIFY code VARCHAR(2000) NOT NULL DEFAULT ''");
  if (!has('ct')) await db.query("ALTER TABLE cg_hud ADD ct VARCHAR(2000) NOT NULL DEFAULT ''");
  if (!has('watch')) await db.query("ALTER TABLE cg_hud ADD watch VARCHAR(2000) NOT NULL DEFAULT ''");
  if (!has('looks')) await db.query('ALTER TABLE cg_hud ADD looks TEXT');
  ready = true;
}

export async function mine(db, me) {
  await ensure(db);
  const [[r]] = await db.query('SELECT enabled, code, ct, watch, looks FROM cg_hud WHERE steamid = ?', [me.steamid]);
  return r ? { enabled: Boolean(r.enabled), code: r.code, ct: r.ct, watch: r.watch, looks: readLooks(r.looks) } : { enabled: false, code: null, ct: '', watch: '', looks: [] };
}

export async function save(db, me, body) {
  await ensure(db);
  // only what was sent: an older page knows just enabled and code
  const set = { enabled: body.enabled ? 1 : 0, code: checkCode(body.code) };
  for (const k of ['ct', 'watch']) if (body[k] !== undefined) set[k] = body[k] ? checkCode(body[k]) : '';
  if (body.looks !== undefined) set.looks = checkLooks(body.looks);
  const keys = Object.keys(set);
  await db.query(`INSERT INTO cg_hud (steamid, ${keys.join(', ')}, updated) VALUES (?, ${keys.map(() => '?').join(', ')}, UNIX_TIMESTAMP())
    ON DUPLICATE KEY UPDATE ${keys.map((k) => `${k} = VALUES(${k})`).join(', ')}, updated = VALUES(updated)`, [me.steamid, ...keys.map((k) => set[k])]);
  return { enabled: Boolean(set.enabled), code: set.code };
}
