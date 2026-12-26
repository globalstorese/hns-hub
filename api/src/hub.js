// Home page chat: one small chat for everyone on the website. Anyone signed in can read and write;
// the owner (and prize admins) can remove messages. Keeps the newest 500 messages.
import { HttpError, now, getSetting } from './db.js';
import { avatarsFor } from './avatars.js';

const OWNER = 'STEAM_0:0:18819991';
let ready = false;

async function ensure(db) {
  if (ready) return;
  await db.query(`CREATE TABLE IF NOT EXISTS kt_site_chat (
    id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    at INT UNSIGNED NOT NULL DEFAULT 0,
    steamid VARCHAR(32) NOT NULL,
    name VARCHAR(64) NOT NULL DEFAULT '',
    text VARCHAR(240) NOT NULL DEFAULT '',
    KEY idx_at (at)
  ) DEFAULT CHARSET=utf8mb4`);
  ready = true;
}

function clean(text) {
  return String(text || '').replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 240);
}

export async function isMod(db, me) {
  if (me.steamid === OWNER) return true;
  const raw = (await getSetting(db, 'prize_admins')) || '';
  return raw.split(/[\s,]+/).filter(Boolean).includes(me.steamid);
}

export async function messages(db, me, after) {
  await ensure(db);
  const a = Number(after) || 0;
  const [rows] = a
    ? await db.query('SELECT id, at, steamid, name, text FROM kt_site_chat WHERE id > ? ORDER BY id ASC LIMIT 60', [a])
    : await db.query('SELECT id, at, steamid, name, text FROM (SELECT id, at, steamid, name, text FROM kt_site_chat ORDER BY id DESC LIMIT 60) x ORDER BY id ASC');
  const av = await avatarsFor(db, rows.map((r) => r.steamid));
  const [[last]] = await db.query('SELECT MAX(id) AS id FROM kt_site_chat');
  return {
    mod: await isMod(db, me),
    me: me.steamid,
    lastId: Number(last.id) || 0,
    messages: rows.map((r) => ({ id: r.id, at: r.at, steamid: r.steamid, name: r.name, text: r.text, avatar: av.get(r.steamid) || null }))
  };
}

export async function send(db, me, body) {
  await ensure(db);
  const text = clean(body && body.text);
  if (!text) throw new HttpError(400, 'Write a message first.');
  const [[ban]] = await db.query(
    'SELECT reason FROM kt_bans WHERE steamid = ? AND active = 1 AND (expires = 0 OR expires > UNIX_TIMESTAMP()) LIMIT 1', [me.steamid]);
  if (ban) throw new HttpError(403, 'You are banned' + (ban.reason ? ': ' + ban.reason : '.'));
  const t = now();
  const [[recent]] = await db.query('SELECT COUNT(*) AS n FROM kt_site_chat WHERE steamid = ? AND at >= ?', [me.steamid, t - 10]);
  if (Number(recent.n) >= 4) throw new HttpError(429, 'Slow down a little.');
  await db.query('INSERT INTO kt_site_chat (at, steamid, name, text) VALUES (?, ?, ?, ?)',
    [t, me.steamid, String(me.name || 'Player').slice(0, 64), text]);
  await db.query('DELETE FROM kt_site_chat WHERE id <= (SELECT id FROM (SELECT id FROM kt_site_chat ORDER BY id DESC LIMIT 1 OFFSET 500) x)');
  return { ok: true };
}

export async function remove(db, me, id) {
  await ensure(db);
  if (!(await isMod(db, me))) throw new HttpError(403, 'Only admins can remove messages.');
  await db.query('DELETE FROM kt_site_chat WHERE id = ?', [Number(id) || 0]);
  return { ok: true };
}
