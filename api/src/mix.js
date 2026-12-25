// Mix server 3D: live gameplay (T and CT on one clock) and round replays.
// Data comes from KaytosLive.amxx: kt_mixlive_feed, kt_rec_mixes, kt_rec_rounds, kt_rec_frames.
import { HttpError, now } from './db.js';
import { avatarsFor } from './avatars.js';
import { fixText } from './text.js';

const FEED_STALE = 8;
const iso = (t) => (t ? new Date(t * 1000).toISOString() : null);

const ready = new Set();
async function ensureTables(db) {
  if (ready.has(db.game || 'cs16')) return;
  await db.query(`CREATE TABLE IF NOT EXISTS kt_mixlive_feed (id TINYINT NOT NULL PRIMARY KEY, updated INT UNSIGNED NOT NULL DEFAULT 0,
    map VARCHAR(64) NOT NULL DEFAULT '', data MEDIUMTEXT NOT NULL) DEFAULT CHARSET=utf8mb4`).catch(() => {});
  await db.query(`CREATE TABLE IF NOT EXISTS kt_rec_mixes (mix_key INT UNSIGNED NOT NULL PRIMARY KEY, map VARCHAR(64) NOT NULL DEFAULT '',
    started INT UNSIGNED NOT NULL DEFAULT 0, ended INT UNSIGNED NOT NULL DEFAULT 0, result VARCHAR(32) NOT NULL DEFAULT '',
    score_a FLOAT NOT NULL DEFAULT 0, score_b FLOAT NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4`).catch(() => {});
  await db.query(`CREATE TABLE IF NOT EXISTS kt_rec_rounds (mix_key INT UNSIGNED NOT NULL, round_no SMALLINT UNSIGNED NOT NULL,
    started INT UNSIGNED NOT NULL DEFAULT 0, freeze_ms INT UNSIGNED NOT NULL DEFAULT 0, length_ms INT UNSIGNED NOT NULL DEFAULT 0,
    tt_team TINYINT NOT NULL DEFAULT 0, result VARCHAR(64) NOT NULL DEFAULT '', players TEXT NOT NULL, events TEXT NOT NULL,
    PRIMARY KEY (mix_key, round_no)) DEFAULT CHARSET=utf8mb4`).catch(() => {});
  await db.query(`CREATE TABLE IF NOT EXISTS kt_rec_frames (mix_key INT UNSIGNED NOT NULL, round_no SMALLINT UNSIGNED NOT NULL,
    steamid VARCHAR(35) NOT NULL, chunk SMALLINT UNSIGNED NOT NULL, data MEDIUMTEXT NOT NULL,
    PRIMARY KEY (mix_key, round_no, steamid, chunk)) DEFAULT CHARSET=ascii`).catch(() => {});
  ready.add(db.game || 'cs16');
}

const nums = (s) => String(s || '').split(';').filter(Boolean).map((x) => x.split(',').map(Number)).filter((v) => v.length === 7 && v.every(Number.isFinite));

// ------------------------------------------------------------------ live
export async function live(db) {
  await ensureTables(db);
  const t = now();
  // KaytosLive 1.3 writes the feed as rows (id 1, 2, ...) that share the same header line;
  // rows left over from an earlier, longer write have an older header and are skipped
  const [feedRows] = await db.query('SELECT id, updated, map, data FROM kt_mixlive_feed ORDER BY id');
  const row = feedRows.find((r) => Number(r.id) === 1);
  const [[srv]] = await db.query('SELECT updated, hostname, players, max_players FROM kt_live WHERE id = 1').catch(() => [[null]]);
  const server = srv && srv.updated > t - 90 ? { hostname: srv.hostname, players: Number(srv.players), maxPlayers: Number(srv.max_players) } : null;
  if (!row || row.updated < t - FEED_STALE) return { online: false, server, map: row ? row.map : null, players: [], events: [] };
  const head0 = String(row.data || '').split('\n')[0];
  const lines = [head0];
  for (const r of feedRows) {
    const ls = String(r.data || '').split('\n');
    if (ls[0] === head0) lines.push(...ls.slice(1));
  }
  const h = lines[0].split('|');
  const players = [], events = [], nades = [];
  for (const line of lines.slice(1)) {
    const f = line.split('|');
    if (f[0] === 'P' && f.length >= 8) {
      players.push({ uid: Number(f[1]), id: f[2] || null, name: fixText(f[3]) || 'Player', side: Number(f[4]), team: Number(f[5]), alive: f[6] === '1', s: nums(f[7]) });
    } else if (f[0] === 'E' && f.length >= 5) {
      // kind: 1 kill, 2 fall, 3 died, 4 knife slash, 5 knife stab, 6 knife hit (v1 damage), 7 flashed (v1 ms, v2 0-255), 8 flash thrown (v1 number), 9 flash popped (v1 number)
      events.push({ ms: Number(f[1]), kind: Number(f[2]), killer: Number(f[3]), victim: Number(f[4]), v1: Number(f[5]) || 0, v2: Number(f[6]) || 0 });
    } else if (f[0] === 'G' && f.length >= 5) {
      // G|no|thrower|popMs|samples (1.1) or G|no|thrower|popMs|kind|samples (1.2: 1 flash, 2 smoke, 3 HE)
      const kind = f.length >= 6 ? Number(f[4]) || 1 : 1;
      const s = String(f[f.length >= 6 ? 5 : 4] || '').split(';').filter(Boolean).map((x) => x.split(',').map(Number)).filter((v) => v.length === 4 && v.every(Number.isFinite));
      if (s.length) nades.push({ no: Number(f[1]), thrower: Number(f[2]), popMs: Number(f[3]) || 0, kind, s });
    }
  }
  const pics = await avatarsFor(db, players.map((p) => p.id).filter(Boolean), 4);
  for (const p of players) p.avatar = (p.id && pics.get(p.id)) || null;
  return {
    online: true, server, map: row.map, age: Math.max(0, t - row.updated),
    serverMs: Number(h[1]) || 0, round: Number(h[2]) || 0, phase: Number(h[3]) || 0,
    roundStartMs: Number(h[4]) || 0, freezeEndMs: Number(h[5]) || 0, mix: h[6] === '1',
    scoreA: Number(h[7]) || 0, scoreB: Number(h[8]) || 0, players, events, nades
  };
}

// ------------------------------------------------------------------ replays
function parsePlayers(text) {
  return String(text || '').split('\n').filter(Boolean).map((l) => {
    const f = l.split('|');
    return { id: f[0], name: fixText(f[1]) || 'Player', side: Number(f[2]), team: Number(f[3]), surviveMs: Number(f[4]) || 0, kills: Number(f[5]) || 0, deaths: Number(f[6]) || 0, alive: f[7] === '1' };
  });
}
const KINDS = { 1: 'kill', 2: 'fall', 3: 'died', 4: 'slash', 5: 'stab', 6: 'hit', 7: 'flashed', 8: 'throw', 9: 'pop' };
function parseEvents(text) {
  return String(text || '').split('\n').filter(Boolean).map((l) => {
    const f = l.split('|');
    // killer/victim: who did it and who it happened to (for a hit or a flash too)
    return { ms: Number(f[0]) || 0, kind: KINDS[f[1]] || 'died', killer: f[2] || null, victim: f[3] || null, v1: Number(f[4]) || 0, v2: Number(f[5]) || 0 };
  });
}

// The last 15 recorded mixes, with their rounds.
export async function recordings(db) {
  await ensureTables(db);
  const [mixes] = await db.query('SELECT * FROM kt_rec_mixes ORDER BY mix_key DESC LIMIT 15');
  if (!mixes.length) return { mixes: [] };
  const keys = mixes.map((m) => m.mix_key);
  const [rounds] = await db.query(
    `SELECT mix_key, round_no, started, freeze_ms, length_ms, tt_team, result, players FROM kt_rec_rounds WHERE mix_key IN (${keys.map(() => '?').join(',')}) ORDER BY round_no`, keys);
  // the saved mix (/parses) it belongs to: same map, started within 3 minutes
  const [saved] = await db.query(
    `SELECT id, map, started FROM kt_matches WHERE started BETWEEN ? AND ?`, [Math.min(...keys) - 180, Math.max(...keys) + 180]).catch(() => [[]]);
  const ids = new Set();
  for (const r of rounds) for (const p of parsePlayers(r.players)) ids.add(p.id);
  const pics = await avatarsFor(db, [...ids], 6);
  return {
    mixes: mixes.map((m) => {
      const match = saved.find((s) => s.map === m.map && Math.abs(Number(s.started) - Number(m.started)) <= 180);
      return {
        key: String(m.mix_key), map: m.map, started: iso(m.started), ended: iso(m.ended), result: m.result || (m.ended ? '' : 'Playing'),
        scoreA: Number(m.score_a), scoreB: Number(m.score_b), matchId: match ? String(match.id) : null,
        rounds: rounds.filter((r) => r.mix_key === m.mix_key).map((r) => ({
          no: Number(r.round_no), started: iso(r.started), freezeMs: Number(r.freeze_ms), lengthMs: Number(r.length_ms),
          ttTeam: Number(r.tt_team), result: r.result,
          players: parsePlayers(r.players).map((p) => ({ ...p, avatar: pics.get(p.id) || null }))
        }))
      };
    })
  };
}

// One round: who played, what happened, and everyone's positions.
export async function round(db, key, no) {
  await ensureTables(db);
  if (!/^\d{1,10}$/.test(String(key)) || !/^\d{1,4}$/.test(String(no))) throw new HttpError(404, 'This round could not be found.');
  const [[r]] = await db.query('SELECT r.*, m.map FROM kt_rec_rounds r JOIN kt_rec_mixes m ON m.mix_key = r.mix_key WHERE r.mix_key = ? AND r.round_no = ?', [key, no]);
  if (!r) throw new HttpError(404, 'This round could not be found. Only the last 15 mixes are kept.');
  const [chunks] = await db.query('SELECT steamid, chunk, data FROM kt_rec_frames WHERE mix_key = ? AND round_no = ? ORDER BY steamid, chunk', [key, no]);
  const frames = {}, nadeFrames = {};
  for (const c of chunks) {
    const box = /^[GSH]\d+$/.test(c.steamid) ? nadeFrames : frames;
    box[c.steamid] = (box[c.steamid] || '') + c.data;
  }
  const players = parsePlayers(r.players);
  const events = parseEvents(r.events);
  // flashbang flights: G<number>; who threw it comes from the throw event
  const nades = Object.entries(nadeFrames).map(([k, data]) => {
    const no = Number(k.slice(1));
    const thrown = events.find((e) => e.kind === 'throw' && e.v1 === no);
    return { no, kind: k[0] === 'S' ? 2 : k[0] === 'H' ? 3 : 1, thrower: thrown ? thrown.killer : null, frames: data };
  });
  const pics = await avatarsFor(db, players.map((p) => p.id), 6);
  return {
    key: String(r.mix_key), no: Number(r.round_no), map: r.map, started: iso(r.started),
    freezeMs: Number(r.freeze_ms), lengthMs: Number(r.length_ms), ttTeam: Number(r.tt_team), result: r.result,
    players: players.map((p) => ({ ...p, avatar: pics.get(p.id) || null })),
    events,
    nades,
    frames
  };
}
