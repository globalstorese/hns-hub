// Trick Jump: tricks by tier, records, top 10 per trick, who completed what,
// and the live Trick Jump server. Data comes from trickjump.amxx (tj_ tables).
import { HttpError, now } from './db.js';
import { avatarsFor } from './avatars.js';
import { fixText } from './text.js';

const LIVE_STALE = 90; // seconds without an update = server not reporting

const iso = (t) => (t ? new Date(t * 1000).toISOString() : null);

// Run stats columns and replay frames come from trickjump.amxx 5.12; make sure they exist
// even before the game server has run it, so these queries never fail.
let statsReady = false;
async function ensureStats(db) {
  if (statsReady) return;
  const [cols] = await db.query(
    "SELECT COLUMN_NAME AS c FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'tj_times'");
  const have = new Set(cols.map((r) => r.c));
  for (const [c, type] of [['max_speed', 'SMALLINT UNSIGNED'], ['avg_speed', 'SMALLINT UNSIGNED'], ['strafes', 'SMALLINT UNSIGNED'], ['sync_pct', 'TINYINT UNSIGNED']]) {
    if (!have.has(c)) await db.query(`ALTER TABLE tj_times ADD COLUMN ${c} ${type} NULL`).catch(() => {});
  }
  await db.query(`CREATE TABLE IF NOT EXISTS tj_replay_frames (trick_id INT UNSIGNED NOT NULL, chunk SMALLINT UNSIGNED NOT NULL,
    data TEXT NOT NULL, PRIMARY KEY (trick_id, chunk)) DEFAULT CHARSET=ascii`).catch(() => {});
  statsReady = true;
}
const statsOf = (r) => (r && r.max_speed != null
  ? { maxSpeed: Number(r.max_speed), avgSpeed: Number(r.avg_speed), strafes: r.strafes == null ? null : Number(r.strafes), sync: r.sync_pct == null ? null : Number(r.sync_pct) }
  : null);

function routeOf(t) {
  return String(t.route_names || '').split(' > ').map((s) => s.trim()).filter(Boolean);
}

function shapeTrick(t) {
  return {
    id: String(t.id),
    name: fixText(t.name),
    map: t.map,
    tier: Number(t.tier),
    route: routeOf(t),
    creator: t.creator_name || null,
    created: iso(t.created_at)
  };
}

// Names: the Trick Jump server's own list first, then the HNS one, then the run itself.
async function namesFor(db, steamids) {
  const ids = [...new Set(steamids.filter(Boolean).map(String))];
  const out = new Map();
  if (!ids.length) return out;
  const marks = ids.map(() => '?').join(',');
  const [kt] = await db.query(`SELECT steamid, name FROM kt_players WHERE steamid IN (${marks})`, ids);
  for (const r of kt) if (r.name) out.set(r.steamid, fixText(r.name));
  const [tj] = await db.query(`SELECT steamid, name FROM tj_players WHERE steamid IN (${marks})`, ids);
  for (const r of tj) if (r.name) out.set(r.steamid, fixText(r.name));
  return out;
}

// The server reports its own address; behind ZAP it can say 0.0.0.0 or a local IP. Then use its public IP with the reported port.
const TJ_PUBLIC_IP = '134.255.225.64';
function tjAddress(raw) {
  const m = /^(\d{1,3}(?:\.\d{1,3}){3})?:?(\d{1,5})$/.exec(String(raw || '').trim());
  if (!m) return null;
  const ip = m[1] || '';
  const local = !ip || /^(0\.|127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(ip);
  return (local ? TJ_PUBLIC_IP : ip) + ':' + m[2];
}

export async function liveState(db) {
  const [[live]] = await db.query('SELECT * FROM tj_live WHERE id = 1');
  if (!live || live.updated <= now() - LIVE_STALE) return null;
  const [online] = await db.query(
    'SELECT steamid, name, spot FROM tj_live_players WHERE updated > ? ORDER BY name',
    [now() - LIVE_STALE]
  );
  const pics = await avatarsFor(db, online.map((p) => p.steamid), 4);
  return {
    hostname: live.hostname,
    map: live.map,
    players: live.players,
    maxPlayers: live.max_players,
    address: tjAddress(live.address),
    updated: iso(live.updated),
    online: online.map((p) => ({ id: p.steamid, name: fixText(p.name), spot: fixText(p.spot) || null, avatar: pics.get(p.steamid) || null }))
  };
}

// Live gameplay: trickjump.amxx 5.13 writes every player's last half second of
// positions (10 a second) into tj_live_feed. The website plays it back in 3D.
const FEED_STALE = 8; // seconds without a write = server down or plugin not running
let feedReady = false;
async function ensureFeed(db) {
  if (feedReady) return;
  await db.query(`CREATE TABLE IF NOT EXISTS tj_live_feed (id TINYINT NOT NULL PRIMARY KEY, updated INT UNSIGNED NOT NULL DEFAULT 0,
    map VARCHAR(64) NOT NULL DEFAULT '', data MEDIUMTEXT NOT NULL) DEFAULT CHARSET=utf8mb4`).catch(() => {});
  feedReady = true;
}
// Chat between the website (Live Gameplay page) and the game. trickjump.amxx 5.16 writes
// the game's chat (src 0) and shows website messages (src 1) in game as
// "From Kaytos.com - name: message".
let chatReady = false;
async function ensureChat(db) {
  if (chatReady) return;
  await db.query(`CREATE TABLE IF NOT EXISTS tj_chat (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY, src TINYINT NOT NULL DEFAULT 0,
    steamid VARCHAR(32) NOT NULL DEFAULT '', name VARCHAR(64) NOT NULL DEFAULT '', text VARCHAR(200) NOT NULL DEFAULT '',
    created INT UNSIGNED NOT NULL DEFAULT 0, delivered TINYINT NOT NULL DEFAULT 0, KEY idx_web (src, delivered)) DEFAULT CHARSET=utf8mb4`);
  chatReady = true;
}
let chatMemo = { at: 0, list: [] };
async function recentChat(db) {
  if (Date.now() - chatMemo.at < 900) return chatMemo.list;
  await ensureChat(db);
  const [rows] = await db.query('SELECT id, src, steamid, name, text, created FROM tj_chat WHERE created > ? ORDER BY id DESC LIMIT 40', [now() - 6 * 3600]);
  const list = rows.reverse().map((r) => ({ id: String(r.id), from: r.src === 1 ? 'web' : 'game', player: r.steamid || null, name: fixText(r.name), text: fixText(r.text), at: iso(r.created) }));
  chatMemo = { at: Date.now(), list };
  return list;
}
const CHAT_MAX = 120;
export async function sendChat(db, me, body) {
  await ensureChat(db);
  // one line of plain text: no control characters, no doubled spaces
  const text = String((body && body.text) || '').replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim();
  if (!text) throw new HttpError(400, 'Write a message first.');
  if (text.length > CHAT_MAX) throw new HttpError(400, `Messages can be at most ${CHAT_MAX} characters.`);
  const t = now();
  const [[{ recent, last }]] = await db.query(
    'SELECT COUNT(*) AS recent, MAX(created) AS last FROM tj_chat WHERE src = 1 AND steamid = ? AND created > ?', [me.steamid, t - 60]);
  if (Number(last) > t - 3) throw new HttpError(429, 'Slow down a little: one message every few seconds.');
  if (Number(recent) >= 12) throw new HttpError(429, 'That is a lot of messages. Wait a minute and try again.');
  const name = String(me.name || 'Player').replace(/[\u0000-\u001f\u007f]/g, ' ').slice(0, 32);
  await db.query('INSERT INTO tj_chat (src, steamid, name, text, created, delivered) VALUES (1, ?, ?, ?, ?, 0)', [me.steamid, name, text, t]);
  chatMemo.at = 0;
  return { ok: true };
}

// The latest finished tricks, for the Live Gameplay page (kept 3 s: the page asks twice a second).
let doneMemo = { at: 0, list: [] };
async function recentCompletions(db) {
  if (Date.now() - doneMemo.at < 3000) return doneMemo.list;
  const [rows] = await db.query(
    `SELECT t.id, t.trick_id, t.steamid, t.name, t.time_ms, t.finished_at, k.name AS trick, k.tier, k.map,
       (SELECT MIN(b.time_ms) FROM tj_times b WHERE b.trick_id = t.trick_id AND b.id < t.id) AS before_best,
       (SELECT MIN(p.time_ms) FROM tj_times p WHERE p.trick_id = t.trick_id AND p.steamid = t.steamid AND p.id < t.id) AS before_pb
     FROM tj_times t JOIN tj_tricks k ON k.id = t.trick_id
     ORDER BY t.id DESC LIMIT 15`);
  const pics = await avatarsFor(db, rows.map((r) => r.steamid), 4);
  const list = rows.map((r) => ({
    id: String(r.id),
    trickId: String(r.trick_id),
    trick: r.trick,
    tier: Number(r.tier),
    map: r.map,
    player: r.steamid,
    name: fixText(r.name),
    avatar: pics.get(r.steamid) || null,
    ms: Number(r.time_ms),
    at: iso(r.finished_at),
    // what the run meant: a new record, a personal best, the first time, or just another run
    kind: r.before_best == null || Number(r.time_ms) < Number(r.before_best) ? 'record'
      : r.before_pb == null ? 'first' : Number(r.time_ms) < Number(r.before_pb) ? 'pb' : 'run'
  }));
  doneMemo = { at: Date.now(), list };
  return list;
}

// The game server only writes the full 60-a-second feed while someone has the live page open:
// every request here marks tj_live_watch, and trickjump.amxx 5.19 checks it every few seconds.
let watchMarked = 0, watchReady = false;
async function markWatched(db) {
  const ms = Date.now();
  if (ms - watchMarked < 5000) return;
  watchMarked = ms;
  if (!watchReady) {
    await db.query('CREATE TABLE IF NOT EXISTS tj_live_watch (id TINYINT NOT NULL PRIMARY KEY, at INT UNSIGNED NOT NULL DEFAULT 0)').catch(() => {});
    watchReady = true;
  }
  await db.query('INSERT INTO tj_live_watch (id, at) VALUES (1, UNIX_TIMESTAMP()) ON DUPLICATE KEY UPDATE at = UNIX_TIMESTAMP()').catch(() => {});
}

export async function liveFeed(db) {
  await ensureFeed(db);
  markWatched(db);
  const t = now();
  // trickjump.amxx 5.19 writes the feed as several rows (id 1, 2, ...) that start with the same
  // "v1|<time>" line; rows left over from an earlier, longer write have an older time and are skipped
  const [feedRows] = await db.query('SELECT id, updated, map, data FROM tj_live_feed ORDER BY id');
  const row = feedRows.find((r) => Number(r.id) === 1);
  const [[srv]] = await db.query('SELECT updated, hostname, players, max_players, address FROM tj_live WHERE id = 1');
  const server = srv && srv.updated > t - LIVE_STALE ? {
    hostname: srv.hostname,
    players: Number(srv.players),
    maxPlayers: Number(srv.max_players),
    address: tjAddress(srv.address)
  } : null;
  if (!row || row.updated < t - FEED_STALE) return { online: false, server, map: row ? row.map : null, players: [], completed: await recentCompletions(db), chat: await recentChat(db) };
  const head0 = String(row.data || '').split('\n')[0];
  const lines = [head0];
  for (const r of feedRows) {
    const ls = String(r.data || '').split('\n');
    if (ls[0] === head0) lines.push(...ls.slice(1));
  }
  const head = lines[0].split('|');
  const players = [];
  for (const line of lines.slice(1)) {
    const f = line.split('|');
    if (f[0] !== 'P' || f.length < 11) continue;
    const s = f[10].split(';').filter(Boolean).map((x) => x.split(',').map(Number))
      .filter((v) => v.length === 7 && v.every(Number.isFinite));
    if (!s.length) continue;
    players.push({
      uid: Number(f[1]),
      id: f[2] || null,
      name: fixText(f[3]) || 'Player',
      zone: f[4] || null,
      spot: fixText(f[5]) || null,
      done: Number(f[6]) ? { trickId: String(Number(f[6])), trick: fixText(f[7]), ms: Number(f[8]), agoMs: Number(f[9]) } : null,
      s
    });
  }
  const pics = await avatarsFor(db, players.map((p) => p.id).filter(Boolean), 4);
  for (const p of players) p.avatar = (p.id && pics.get(p.id)) || null;
  return { online: true, server, map: row.map, serverMs: Number(head[1]) || 0, age: Math.max(0, t - row.updated), players, completed: await recentCompletions(db), chat: await recentChat(db) };
}

// Overview: every trick by tier with its record, leaderboard and latest runs.
export async function overview(db) {
  await ensureStats(db);
  const [withReplay] = await db.query('SELECT DISTINCT trick_id FROM tj_replay_frames');
  const watchable = new Set(withReplay.map((r) => Number(r.trick_id)));
  const [tricks] = await db.query(
    `SELECT t.*, COALESCE(s.runs, 0) AS runs, COALESCE(s.players, 0) AS players, s.best
     FROM tj_tricks t
     LEFT JOIN (
       SELECT trick_id, COUNT(*) AS runs, COUNT(DISTINCT steamid) AS players, MIN(time_ms) AS best
       FROM tj_times GROUP BY trick_id
     ) s ON s.trick_id = t.id
     WHERE t.deleted = 0
     ORDER BY t.tier, t.id`
  );

  // Record holder per trick: the earliest run with the best time.
  const [holders] = await db.query(
    `SELECT x.trick_id, x.steamid, x.time_ms, x.finished_at
     FROM tj_times x
     JOIN (SELECT trick_id, MIN(time_ms) AS best FROM tj_times GROUP BY trick_id) b
       ON b.trick_id = x.trick_id AND b.best = x.time_ms
     ORDER BY x.finished_at, x.id`
  );
  const record = new Map();
  for (const h of holders) if (!record.has(h.trick_id)) record.set(h.trick_id, h);

  const [leaders] = await db.query(
    `SELECT d.steamid, COUNT(*) AS completed, SUM(t.tier) AS points
     FROM (SELECT DISTINCT steamid, trick_id FROM tj_times) d
     JOIN tj_tricks t ON t.id = d.trick_id AND t.deleted = 0
     GROUP BY d.steamid
     ORDER BY points DESC, completed DESC
     LIMIT 15`
  );

  const [recent] = await db.query(
    `SELECT r.id, r.trick_id, r.steamid, r.name, r.time_ms, r.finished_at, t.name AS trick, t.tier
     FROM tj_times r JOIN tj_tricks t ON t.id = r.trick_id AND t.deleted = 0
     ORDER BY r.id DESC LIMIT 12`
  );

  const [[tot]] = await db.query(
    `SELECT COUNT(*) AS runs, COUNT(DISTINCT steamid) AS players
     FROM tj_times r JOIN tj_tricks t ON t.id = r.trick_id AND t.deleted = 0`
  );

  const people = [...[...record.values()].map((h) => h.steamid), ...leaders.map((l) => l.steamid), ...recent.map((r) => r.steamid)];
  const names = await namesFor(db, people);
  const pics = await avatarsFor(db, people, 6);
  const who = (steamid, fallback) => ({ id: steamid, name: names.get(steamid) || fallback || steamid, avatar: pics.get(steamid) || null });

  return {
    live: await liveState(db),
    maps: [...new Set(tricks.map((t) => t.map))],
    totals: { tricks: tricks.length, runs: Number(tot.runs) || 0, players: Number(tot.players) || 0 },
    tricks: tricks.map((t) => {
      const h = record.get(t.id);
      return {
        ...shapeTrick(t),
        runs: Number(t.runs),
        players: Number(t.players),
        replay: watchable.has(Number(t.id)),
        record: h ? { ...who(h.steamid), timeMs: Number(h.time_ms), date: iso(h.finished_at) } : null
      };
    }),
    leaders: leaders.map((l, i) => ({ rank: i + 1, ...who(l.steamid), completed: Number(l.completed), points: Number(l.points) })),
    recent: recent.map((r) => ({
      trickId: String(r.trick_id),
      trick: r.trick,
      tier: Number(r.tier),
      ...who(r.steamid, fixText(r.name)),
      timeMs: Number(r.time_ms),
      date: iso(r.finished_at),
      record: (record.get(r.trick_id) || {}).time_ms === r.time_ms
    }))
  };
}

// One trick: top 10 (best run per player), everyone who completed it, latest runs.
export async function trick(db, id) {
  await ensureStats(db);
  const [[t]] = await db.query('SELECT * FROM tj_tricks WHERE id = ? AND deleted = 0', [Number(id) || 0]);
  if (!t) throw new HttpError(404, 'Trick not found.');

  const [best] = await db.query(
    `SELECT g.steamid, g.best, g.runs, g.first_at, g.last_at,
       (SELECT MIN(x.finished_at) FROM tj_times x WHERE x.trick_id = ? AND x.steamid = g.steamid AND x.time_ms = g.best) AS best_at
     FROM (
       SELECT steamid, MIN(time_ms) AS best, COUNT(*) AS runs, MIN(finished_at) AS first_at, MAX(finished_at) AS last_at
       FROM tj_times WHERE trick_id = ? GROUP BY steamid
     ) g
     ORDER BY g.best, best_at
     LIMIT 500`,
    [t.id, t.id]
  );
  const [recent] = await db.query(
    'SELECT steamid, name, time_ms, finished_at, max_speed, avg_speed, strafes, sync_pct FROM tj_times WHERE trick_id = ? ORDER BY id DESC LIMIT 20',
    [t.id]
  );
  // stats of each top-10 player's best run (the first time they set it)
  const topIds = best.slice(0, 10).map((b) => b.steamid);
  const topStats = new Map();
  if (topIds.length) {
    const [rows] = await db.query(
      `SELECT x.steamid, x.max_speed, x.avg_speed, x.strafes, x.sync_pct FROM tj_times x
        JOIN (SELECT steamid, MIN(time_ms) AS best FROM tj_times WHERE trick_id = ? AND steamid IN (${topIds.map(() => '?').join(',')}) GROUP BY steamid) b
          ON b.steamid = x.steamid AND b.best = x.time_ms
        WHERE x.trick_id = ? ORDER BY x.finished_at DESC`, [t.id, ...topIds, t.id]);
    for (const r of rows) topStats.set(r.steamid, statsOf(r));
  }
  const [[rep]] = await db.query(
    `SELECT r.time_ms, r.name, (SELECT COUNT(*) FROM tj_replay_frames f WHERE f.trick_id = r.trick_id) AS chunks
       FROM tj_replays r WHERE r.trick_id = ?`, [t.id]);

  const people = [...best.map((b) => b.steamid), ...recent.map((r) => r.steamid)];
  const names = await namesFor(db, people);
  const pics = await avatarsFor(db, people, 8);
  const who = (steamid, fallback) => ({ id: steamid, name: names.get(steamid) || fallback || steamid, avatar: pics.get(steamid) || null });
  const rankOf = new Map(best.map((b, i) => [b.steamid, i + 1]));

  return {
    ...shapeTrick(t),
    runs: best.reduce((n, b) => n + Number(b.runs), 0),
    players: best.length,
    top: best.slice(0, 10).map((b, i) => ({
      rank: i + 1,
      ...who(b.steamid),
      timeMs: Number(b.best),
      date: iso(b.best_at),
      runs: Number(b.runs),
      stats: topStats.get(b.steamid) || null
    })),
    replay: rep ? { timeMs: Number(rep.time_ms), name: fixText(rep.name), watchable: Number(rep.chunks) > 0 } : null,
    completedBy: best
      .map((b) => ({
        ...who(b.steamid),
        rank: rankOf.get(b.steamid),
        best: Number(b.best),
        runs: Number(b.runs),
        first: iso(b.first_at),
        last: iso(b.last_at)
      }))
      .sort((a, b) => (a.first < b.first ? -1 : a.first > b.first ? 1 : 0)),
    recent: recent.map((r) => ({ ...who(r.steamid, fixText(r.name)), timeMs: Number(r.time_ms), date: iso(r.finished_at), rank: rankOf.get(r.steamid) || null, stats: statsOf(r) }))
  };
}

// The #1 replay of a trick for the 3D viewer: frames as "ms,x,y,z,pitch,yaw,state;" (x10),
// in the map's own coordinates (the viewer adds the map's offset inside kaytos_tj).
export async function replay(db, id) {
  await ensureStats(db);
  const [[t]] = await db.query('SELECT * FROM tj_tricks WHERE id = ? AND deleted = 0', [Number(id) || 0]);
  if (!t) throw new HttpError(404, 'Trick not found.');
  const [[r]] = await db.query('SELECT map, time_ms, name, saved_at FROM tj_replays WHERE trick_id = ?', [t.id]);
  if (!r) throw new HttpError(404, 'This trick has no replay yet.');
  const [chunks] = await db.query('SELECT data FROM tj_replay_frames WHERE trick_id = ? ORDER BY chunk', [t.id]);
  if (!chunks.length) throw new HttpError(404, 'This replay is not on the website yet. It shows up after the next map change.');
  const [[run]] = await db.query(
    'SELECT steamid, max_speed, avg_speed, strafes, sync_pct FROM tj_times WHERE trick_id = ? AND time_ms = ? ORDER BY finished_at LIMIT 1',
    [t.id, r.time_ms]);
  return {
    trick: shapeTrick(t),
    map: r.map,
    timeMs: Number(r.time_ms),
    name: fixText(r.name),
    player: run ? run.steamid : null,
    saved: iso(r.saved_at),
    stats: statsOf(run),
    frames: chunks.map((c) => c.data).join('')
  };
}

// Trick Jump part of a player profile (null when the player has no runs).
export async function playerTj(db, steamid) {
  const [rows] = await db.query(
    `SELECT t.id, t.name, t.tier, m.best, m.runs
     FROM (SELECT trick_id, MIN(time_ms) AS best, COUNT(*) AS runs FROM tj_times WHERE steamid = ? GROUP BY trick_id) m
     JOIN tj_tricks t ON t.id = m.trick_id AND t.deleted = 0
     ORDER BY t.tier DESC, t.id`,
    [String(steamid)]
  );
  if (!rows.length) return null;

  const ids = rows.map((r) => r.id);
  const [ranks] = await db.query(
    `SELECT trick_id, COUNT(*) AS ahead FROM (
       SELECT trick_id, steamid, MIN(time_ms) AS best FROM tj_times WHERE trick_id IN (${ids.map(() => '?').join(',')}) GROUP BY trick_id, steamid
     ) b
     JOIN (SELECT trick_id AS tid, MIN(time_ms) AS mine FROM tj_times WHERE steamid = ? GROUP BY trick_id) me ON me.tid = b.trick_id
     WHERE b.best < me.mine
     GROUP BY trick_id`,
    [...ids, String(steamid)]
  );
  const ahead = new Map(ranks.map((r) => [r.trick_id, Number(r.ahead)]));
  const [[total]] = await db.query('SELECT COUNT(*) AS n FROM tj_tricks WHERE deleted = 0');

  return {
    completed: rows.length,
    total: Number(total.n),
    points: rows.reduce((n, r) => n + Number(r.tier), 0),
    records: rows.filter((r) => !ahead.get(r.id)).length,
    tricks: rows.map((r) => ({
      trickId: String(r.id),
      name: r.name,
      tier: Number(r.tier),
      best: Number(r.best),
      runs: Number(r.runs),
      rank: (ahead.get(r.id) || 0) + 1
    }))
  };
}

// Ranked: duel wins / losses per player (W/L ratio), plus the latest duels.
export async function ranked(db) {
  const [rows] = await db.query(
    `SELECT steamid, SUM(w) AS wins, SUM(l) AS losses, SUM(dr) AS draws, MAX(at) AS last_at FROM (
       SELECT a_steamid AS steamid, winner = 0 AS w, winner = 1 AS l, winner = -1 AS dr, played_at AS at FROM tj_duels
       UNION ALL
       SELECT b_steamid AS steamid, winner = 1 AS w, winner = 0 AS l, winner = -1 AS dr, played_at AS at FROM tj_duels
     ) x WHERE steamid <> '' GROUP BY steamid`
  );
  const [recent] = await db.query('SELECT * FROM tj_duels ORDER BY id DESC LIMIT 15');
  const [nm] = await db.query(
    `SELECT a_steamid AS s, a_name AS n, played_at AS t FROM tj_duels UNION ALL SELECT b_steamid, b_name, played_at FROM tj_duels ORDER BY t`
  );
  const duelName = new Map(nm.map((r) => [r.s, r.n]));
  const [[cnt]] = await db.query('SELECT COUNT(*) AS n FROM tj_duels');
  const people = [...rows.map((r) => r.steamid), ...recent.flatMap((r) => [r.a_steamid, r.b_steamid])];
  const names = await namesFor(db, people);
  const pics = await avatarsFor(db, people, 6);
  const who = (steamid, fallback) => ({ id: steamid, name: names.get(steamid) || fallback || steamid, avatar: pics.get(steamid) || null });

  const players = rows
    .map((r) => {
      const wins = Number(r.wins) || 0, losses = Number(r.losses) || 0;
      return { ...who(r.steamid, duelName.get(r.steamid)), wins, losses, draws: Number(r.draws) || 0, ratio: losses ? wins / losses : wins, last: iso(r.last_at) };
    })
    .sort((a, b) => b.ratio - a.ratio || b.wins - a.wins || a.losses - b.losses)
    .map((p, i) => ({ rank: i + 1, ...p, ratio: Math.round(p.ratio * 100) / 100 }));

  return {
    players,
    duels: Number(cnt.n) || 0,
    recent: recent.map((r) => ({
      id: String(r.id),
      map: r.map,
      mode: Number(r.mode) === 2 ? 'tricks' : 'trick',
      a: who(r.a_steamid, r.a_name),
      b: who(r.b_steamid, r.b_name),
      winner: Number(r.winner),
      timeMs: Number(r.time_ms) || null,
      tricks: r.tricks,
      reason: r.reason,
      date: iso(r.played_at)
    }))
  };
}
