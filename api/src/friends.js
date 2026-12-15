// Friends list and private chat for signed-in players (Steam sign-in on the site or client).
// Friends are KAYTOS accounts (kt_accounts). A request is a kt_friends row (a asked b,
// status 0); accepting sets status 1. Messages are kt_dm rows; only friends can write.
import { HttpError, now } from './db.js';
import { normalSteam } from './player.js';

const ONLINE_SECS = 120;          // site/client open in the last 2 minutes = online
const IN_GAME_SECS = 90;          // seen on a server in the last 90 s = in game
const MAX_FRIENDS = 200;
const MSG_MAX = 500;

function cleanText(text) {
  return String(text || '').replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, ' ').replace(/[ \t]+/g, ' ').trim().slice(0, MSG_MAX);
}

async function touch(db, me) {
  await db.query('INSERT INTO kt_presence (steamid, seen) VALUES (?, ?) ON DUPLICATE KEY UPDATE seen = VALUES(seen)', [me.steamid, now()]);
}

async function accountFor(db, steamid) {
  const [[acc]] = await db.query('SELECT steamid, name, avatar FROM kt_accounts WHERE steamid = ? ORDER BY last_login DESC LIMIT 1', [steamid]);
  return acc || null;
}

// Rows of the people related to me, with names, pictures, presence and game status.
async function people(db, ids) {
  if (!ids.length) return new Map();
  const t = now();
  const ph = ids.map(() => '?').join(',');
  const [accs] = await db.query(
    `SELECT a.steamid, a.name, a.avatar, COALESCE(p.seen, 0) AS seen
       FROM kt_accounts a LEFT JOIN kt_presence p ON p.steamid = a.steamid
      WHERE a.steamid IN (${ph})`, ids);
  const [hns] = await db.query(`SELECT steamid FROM kt_live_players WHERE updated > ? AND steamid IN (${ph})`, [t - IN_GAME_SECS, ...ids]);
  const [tj] = await db.query(`SELECT steamid FROM tj_live_players WHERE updated > ? AND steamid IN (${ph})`, [t - IN_GAME_SECS, ...ids]);
  const inHns = new Set(hns.map((r) => r.steamid));
  const inTj = new Set(tj.map((r) => r.steamid));
  const out = new Map();
  for (const a of accs) {
    if (out.has(a.steamid)) continue;
    const game = inHns.has(a.steamid) ? 'HNS Matches' : inTj.has(a.steamid) ? 'Trick Jump' : null;
    out.set(a.steamid, {
      id: a.steamid,
      name: a.name || 'Player',
      avatar: a.avatar || null,
      online: Number(a.seen) > t - ONLINE_SECS || Boolean(game),
      game,
      lastSeen: Number(a.seen) || null
    });
  }
  return out;
}

// GET /friends - friends, requests both ways, unread counts. Also marks me online.
export async function list(db, me) {
  await touch(db, me);
  const [rows] = await db.query('SELECT a, b, status, created FROM kt_friends WHERE a = ? OR b = ?', [me.steamid, me.steamid]);
  const other = (r) => (r.a === me.steamid ? r.b : r.a);
  const ids = [...new Set(rows.map(other))];
  const info = await people(db, ids);
  const [unread] = await db.query(
    'SELECT sender, COUNT(*) AS n, MAX(id) AS last FROM kt_dm WHERE recipient = ? AND seen = 0 GROUP BY sender', [me.steamid]);
  const unreadBy = new Map(unread.map((u) => [u.sender, Number(u.n)]));
  const [lastRows] = ids.length
    ? await db.query(
      `SELECT IF(sender = ?, recipient, sender) AS other, MAX(at) AS at FROM kt_dm
        WHERE (sender = ? AND recipient IN (${ids.map(() => '?').join(',')}))
           OR (recipient = ? AND sender IN (${ids.map(() => '?').join(',')}))
        GROUP BY other`, [me.steamid, me.steamid, ...ids, me.steamid, ...ids])
    : [[]];
  const lastBy = new Map(lastRows.map((r) => [r.other, Number(r.at)]));

  const friends = [];
  const incoming = [];
  const outgoing = [];
  for (const r of rows) {
    const id = other(r);
    const p = info.get(id) || { id, name: 'Player', avatar: null, online: false, game: null, lastSeen: null };
    if (Number(r.status) === 1) friends.push({ ...p, unread: unreadBy.get(id) || 0, lastMessage: lastBy.get(id) || 0 });
    else if (r.b === me.steamid) incoming.push({ ...p, since: Number(r.created) });
    else outgoing.push({ ...p, since: Number(r.created) });
  }
  friends.sort((x, y) => (Number(y.online) - Number(x.online)) || (y.lastMessage - x.lastMessage) || x.name.localeCompare(y.name));
  return {
    me: { id: me.steamid, name: me.name, avatar: me.avatar || null },
    friends,
    incoming,
    outgoing,
    unread: [...unreadBy.values()].reduce((s, n) => s + n, 0)
  };
}

// GET /friends/search?q= - KAYTOS accounts by name or SteamID.
export async function search(db, me, q) {
  const text = String(q || '').trim().slice(0, 40);
  if (text.length < 2) return { players: [] };
  const sid = normalSteam(text);
  const [rows] = sid
    ? await db.query('SELECT steamid FROM kt_accounts WHERE steamid = ? LIMIT 1', [sid])
    : await db.query('SELECT steamid FROM kt_accounts WHERE name LIKE ? ORDER BY last_login DESC LIMIT 12',
      ['%' + text.replace(/[\\%_]/g, (c) => '\\' + c) + '%']);
  const ids = [...new Set(rows.map((r) => r.steamid))].filter((id) => id !== me.steamid);
  const info = await people(db, ids);
  const [rel] = ids.length
    ? await db.query('SELECT a, b, status FROM kt_friends WHERE (a = ? AND b IN (?)) OR (b = ? AND a IN (?))', [me.steamid, ids, me.steamid, ids])
    : [[]];
  const relBy = new Map(rel.map((r) => [r.a === me.steamid ? r.b : r.a, Number(r.status) === 1 ? 'friend' : r.a === me.steamid ? 'sent' : 'incoming']));
  return { players: ids.map((id) => ({ ...(info.get(id) || { id, name: 'Player' }), relation: relBy.get(id) || null })) };
}

// POST /friends/request {steamid}
export async function request(db, me, body) {
  const to = normalSteam(body && body.steamid);
  if (!to) throw new HttpError(400, 'That is not a SteamID.');
  if (to === me.steamid) throw new HttpError(400, 'You can not add yourself.');
  const acc = await accountFor(db, to);
  if (!acc) throw new HttpError(404, 'That player has not signed in to KAYTOS yet. Ask them to sign in through Steam on kaytos.xyz first.');
  const [[n]] = await db.query('SELECT COUNT(*) AS n FROM kt_friends WHERE a = ? OR b = ?', [me.steamid, me.steamid]);
  if (Number(n.n) >= MAX_FRIENDS) throw new HttpError(409, 'Your friends list is full.');
  const [[back]] = await db.query('SELECT status FROM kt_friends WHERE a = ? AND b = ?', [to, me.steamid]);
  if (back) {                                                  // they already asked me: that's a yes
    await db.query('UPDATE kt_friends SET status = 1 WHERE a = ? AND b = ?', [to, me.steamid]);
    return { ok: true, status: 'friend', ...(await list(db, me)) };
  }
  const [[mine]] = await db.query('SELECT status FROM kt_friends WHERE a = ? AND b = ?', [me.steamid, to]);
  if (!mine) {
    const [[recent]] = await db.query('SELECT COUNT(*) AS n FROM kt_friends WHERE a = ? AND created > ?', [me.steamid, now() - 3600]);
    if (Number(recent.n) >= 30) throw new HttpError(429, 'That is a lot of requests - try again later.');
    await db.query('INSERT INTO kt_friends (a, b, status, created) VALUES (?, ?, 0, ?)', [me.steamid, to, now()]);
  }
  return { ok: true, status: mine && Number(mine.status) === 1 ? 'friend' : 'sent', ...(await list(db, me)) };
}

// POST /friends/accept {steamid}
export async function accept(db, me, body) {
  const from = normalSteam(body && body.steamid);
  const [res] = await db.query('UPDATE kt_friends SET status = 1 WHERE a = ? AND b = ? AND status = 0', [from, me.steamid]);
  if (!res.affectedRows) throw new HttpError(404, 'That request is gone.');
  return { ok: true, ...(await list(db, me)) };
}

// POST /friends/remove {steamid} - decline a request, cancel mine, or unfriend.
export async function remove(db, me, body) {
  const other = normalSteam(body && body.steamid);
  await db.query('DELETE FROM kt_friends WHERE (a = ? AND b = ?) OR (a = ? AND b = ?)', [me.steamid, other, other, me.steamid]);
  return { ok: true, ...(await list(db, me)) };
}

async function mustBeFriends(db, me, other) {
  const [[r]] = await db.query(
    'SELECT 1 AS x FROM kt_friends WHERE status = 1 AND ((a = ? AND b = ?) OR (a = ? AND b = ?))', [me.steamid, other, other, me.steamid]);
  if (!r) throw new HttpError(403, 'You can only chat with friends.');
}

function msgOut(r, me) {
  return { id: Number(r.id), mine: r.sender === me.steamid, at: Number(r.at), text: r.text };
}

// GET /friends/chat/:steamid?after=ID - newest 60, or everything after ID. Marks them read.
export async function messages(db, me, steamid, after) {
  const other = normalSteam(steamid);
  if (!other) throw new HttpError(400, 'That is not a SteamID.');
  await mustBeFriends(db, me, other);
  await touch(db, me);
  const a = Number(after) > 0 ? Number(after) : 0;
  const [rows] = a
    ? await db.query(
      `SELECT id, sender, at, text FROM kt_dm
        WHERE id > ? AND ((sender = ? AND recipient = ?) OR (sender = ? AND recipient = ?)) ORDER BY id LIMIT 100`,
      [a, me.steamid, other, other, me.steamid])
    : await db.query(
      `SELECT * FROM (SELECT id, sender, at, text FROM kt_dm
        WHERE (sender = ? AND recipient = ?) OR (sender = ? AND recipient = ?) ORDER BY id DESC LIMIT 60) x ORDER BY id`,
      [me.steamid, other, other, me.steamid]);
  await db.query('UPDATE kt_dm SET seen = 1 WHERE recipient = ? AND sender = ? AND seen = 0', [me.steamid, other]);
  const info = (await people(db, [other])).get(other) || null;
  return { friend: info, messages: rows.map((r) => msgOut(r, me)) };
}

// POST /friends/chat/:steamid {text}
export async function send(db, me, steamid, body) {
  const other = normalSteam(steamid);
  if (!other) throw new HttpError(400, 'That is not a SteamID.');
  await mustBeFriends(db, me, other);
  const text = cleanText(body && body.text);
  if (!text) throw new HttpError(400, 'Write a message first.');
  const t = now();
  const [[recent]] = await db.query('SELECT COUNT(*) AS n FROM kt_dm WHERE sender = ? AND at >= ?', [me.steamid, t - 10]);
  if (Number(recent.n) >= 8) throw new HttpError(429, 'Slow down a little.');
  const [res] = await db.query('INSERT INTO kt_dm (sender, recipient, at, text) VALUES (?, ?, ?, ?)', [me.steamid, other, t, text]);
  await touch(db, me);
  return { ok: true, message: { id: Number(res.insertId), mine: true, at: t, text } };
}

