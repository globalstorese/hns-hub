// The CS:GO HUD each player designs on the site (page HUD). kaytos_hud.smx reads cg_hud every 3 seconds.
// The design is one line of text, see server/csgo/scripting/kaytos_hud.sp; the rules here are the same.
import { HttpError } from './db.js';

const IDS = ['sp', 'pr', 'ky', 'di', 'st', 'sy', 'mx', 'gs', 'bj', 'hg', 'gn', 'bh', 'br', 'tp', 'cl', 'pg'];
const PLACES = 6;             // free text slots in the game; parts at the same x and y share one
const PART = /^([a-z]{2}),([opf]),([1-3]),([1-5]),([0-9a-f]{6}),(\d{1,4}),(\d{1,4}),([A-Za-z0-9 .:+-]{0,10})$/;
const HEAD = [/^2$/, /^L[01]$/, /^M[012]$/, /^K[012]$/, /^D[01]$/, /^S[01]$/];

export function checkCode(code) {
  const parts = String(code || '').trim().split(';');
  if (parts.length !== HEAD.length + IDS.length || !HEAD.every((h, i) => h.test(parts[i]))) throw new HttpError(400, 'This is not a HUD code. Reload the page.');
  const places = new Set();
  const seen = new Set();
  for (const p of parts.slice(HEAD.length)) {
    const m = PART.exec(p);
    if (!m || !IDS.includes(m[1]) || seen.has(m[1]) || Number(m[6]) > 1000 || Number(m[7]) > 1000) throw new HttpError(400, 'This is not a HUD code.');
    seen.add(m[1]);
    if (m[2] === 'f') places.add(m[6] + ',' + m[7]);
  }
  if (places.size > PLACES) throw new HttpError(400, `The game has ${PLACES} places for free text. Stack some parts under each other.`);
  return parts.join(';');
}

let ready = false;
async function ensure(db) {
  if (ready) return;
  await db.query(`CREATE TABLE IF NOT EXISTS cg_hud (steamid VARCHAR(32) NOT NULL PRIMARY KEY, enabled TINYINT NOT NULL DEFAULT 1,
    code VARCHAR(1000) NOT NULL DEFAULT '', updated INT UNSIGNED NOT NULL DEFAULT 0, KEY updated (updated)) DEFAULT CHARSET=utf8mb4`);
  await db.query("ALTER TABLE cg_hud MODIFY code VARCHAR(1000) NOT NULL DEFAULT ''").catch(() => {});      // made with 500 on the first day
  ready = true;
}

export async function mine(db, me) {
  await ensure(db);
  const [[r]] = await db.query('SELECT enabled, code FROM cg_hud WHERE steamid = ?', [me.steamid]);
  return r ? { enabled: Boolean(r.enabled), code: r.code } : { enabled: false, code: null };
}

export async function save(db, me, body) {
  await ensure(db);
  const code = checkCode(body.code), enabled = body.enabled ? 1 : 0;
  await db.query(`INSERT INTO cg_hud (steamid, enabled, code, updated) VALUES (?, ?, ?, UNIX_TIMESTAMP())
    ON DUPLICATE KEY UPDATE enabled = VALUES(enabled), code = VALUES(code), updated = VALUES(updated)`, [me.steamid, enabled, code]);
  return { enabled: Boolean(enabled), code };
}
