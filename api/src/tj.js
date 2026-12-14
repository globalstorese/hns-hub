// Trick Jump: tricks by tier, records, top 10 per trick, who completed what,
// and the live Trick Jump server. Data comes from trickjump.amxx (tj_ tables).
import { HttpError, now } from './db.js';
import { avatarsFor } from './avatars.js';

const LIVE_STALE = 90; // seconds without an update = server not reporting

const iso = (t) => (t ? new Date(t * 1000).toISOString() : null);

function routeOf(t) {
  return String(t.route_names || '').split(' > ').map((s) => s.trim()).filter(Boolean);
}

function shapeTrick(t) {
  return {
    id: String(t.id),
    name: t.name,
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
  for (const r of kt) if (r.name) out.set(r.steamid, r.name);
  const [tj] = await db.query(`SELECT steamid, name FROM tj_players WHERE steamid IN (${marks})`, ids);
  for (const r of tj) if (r.name) out.set(r.steamid, r.name);
  return out;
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
    address: /^\d{1,3}(\.\d{1,3}){3}:\d{1,5}$/.test(live.address) && !live.address.startsWith('0.') ? live.address : null,
    updated: iso(live.updated),
    online: online.map((p) => ({ id: p.steamid, name: p.name, spot: p.spot || null, avatar: pics.get(p.steamid) || null }))
  };
}

// Overview: every trick by tier with its record, leaderboard and latest runs.
export async function overview(db) {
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
        record: h ? { ...who(h.steamid), timeMs: Number(h.time_ms), date: iso(h.finished_at) } : null
      };
    }),
    leaders: leaders.map((l, i) => ({ rank: i + 1, ...who(l.steamid), completed: Number(l.completed), points: Number(l.points) })),
    recent: recent.map((r) => ({
      trickId: String(r.trick_id),
      trick: r.trick,
      tier: Number(r.tier),
      ...who(r.steamid, r.name),
      timeMs: Number(r.time_ms),
      date: iso(r.finished_at),
      record: (record.get(r.trick_id) || {}).time_ms === r.time_ms
    }))
  };
}

// One trick: top 10 (best run per player), everyone who completed it, latest runs.
export async function trick(db, id) {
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
    'SELECT steamid, name, time_ms, finished_at FROM tj_times WHERE trick_id = ? ORDER BY id DESC LIMIT 20',
    [t.id]
  );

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
      runs: Number(b.runs)
    })),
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
    recent: recent.map((r) => ({ ...who(r.steamid, r.name), timeMs: Number(r.time_ms), date: iso(r.finished_at), rank: rankOf.get(r.steamid) || null }))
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
