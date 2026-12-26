import { CSGO_SERVER } from './queue.js';
// Public data: what every KAYTOS user sees (no login needed).
// Shapes match the client's sample data exactly, so the screens work unchanged.
import { HttpError, now, getSetting } from './db.js';
import { avatarsFor } from './avatars.js';
import { leaderboard, playerRanked, matchRanked, duelLeaderboard, playerDuel } from './ratings.js';
import { playerTj } from './tj.js';
import { readProfile } from './profile.js';

const LIVE_STALE = 90; // seconds without an update = server not reporting
const RULES = ['MR', 'Wintime', 'Duel'];

const iso = (t) => (t ? new Date(t * 1000).toISOString() : null);
const team = (n) => (n === 1 ? 'A' : n === 2 ? 'B' : null);

function likeArg(q) {
  return '%' + q.replace(/[\\%_]/g, (c) => '\\' + c) + '%';
}

function summary(m) {
  return {
    id: String(m.id),
    date: iso(m.started),
    map: m.map,
    rules: RULES[m.rules] || 'MR',
    rounds: m.rounds,
    size: `${m.na} vs ${m.nb}`,
    mode: m.mode || null,
    rated: m.mode === '5v5' || m.mode === '1v1',
    scoreA: m.score_a,
    scoreB: m.score_b,
    winner: team(m.winner),
    result: m.result
  };
}

const MATCH_SQL = `
  SELECT m.*,
    (SELECT COUNT(*) FROM kt_match_players WHERE match_id = m.id AND team = 1) AS na,
    (SELECT COUNT(*) FROM kt_match_players WHERE match_id = m.id AND team = 2) AS nb,
    (SELECT mode FROM kt_match_mode WHERE match_id = m.id) AS mode
  FROM kt_matches m`;

// One query that works out every number shown on player rows and profiles.
const PLAYER_SQL = `
  SELECT p.steamid, p.name, p.first_seen, p.last_seen,
    (lp.steamid IS NOT NULL AND lp.updated > ?) AS online,
    COALESCE(mx.mixes, 0) AS mixes, COALESCE(mx.wins, 0) AS wins,
    COALESCE(rs.tt_rounds, 0) AS tt_rounds, COALESCE(rs.surv, 0) AS surv, COALESCE(rs.best, 0) AS best,
    COALESCE(rs.kills, 0) AS kills, COALESCE(rs.deaths, 0) AS deaths, COALESCE(rs.stabs, 0) AS stabs,
    COALESCE(rs.flash, 0) AS flash, COALESCE(rs.own, 0) AS own
  FROM kt_players p
  LEFT JOIN kt_live_players lp ON lp.steamid = p.steamid
  LEFT JOIN (
    SELECT mp.steamid, COUNT(*) AS mixes, SUM(m.winner = mp.team) AS wins
    FROM kt_match_players mp JOIN kt_matches m ON m.id = mp.match_id
    GROUP BY mp.steamid
  ) mx ON mx.steamid = p.steamid
  LEFT JOIN (
    SELECT steamid, SUM(side = 1) AS tt_rounds, SUM(IF(side = 1, surv, 0)) AS surv,
      MAX(IF(side = 1, surv, 0)) AS best, SUM(kills) AS kills, SUM(deaths) AS deaths,
      SUM(stabs) AS stabs, SUM(flashtime) AS flash, SUM(ownages) AS own
    FROM kt_round_stats GROUP BY steamid
  ) rs ON rs.steamid = p.steamid`;

function shapePlayer(r, pics) {
  const mixes = Number(r.mixes);
  const wins = Number(r.wins);
  const kills = Number(r.kills);
  const deaths = Number(r.deaths);
  const tt = Number(r.tt_rounds);
  return {
    id: r.steamid,
    name: r.name,
    steam: r.steamid,
    avatar: (pics && pics.get(r.steamid)) || null,
    online: Boolean(Number(r.online)),
    firstSeen: iso(r.first_seen),
    lastSeen: Number(r.online) ? 'now' : iso(r.last_seen),
    mixes,
    wins,
    losses: mixes - wins,
    winRate: mixes ? wins / mixes : 0,
    avgSurv: tt ? Number(r.surv) / tt : 0,
    kills,
    deaths,
    kd: deaths ? kills / deaths : kills,
    stabsPerMix: mixes ? Number(r.stabs) / mixes : 0,
    flashPerMix: mixes ? Number(r.flash) / mixes : 0,
    ownages: Number(r.own),
    bestSurv: Number(r.best),
    fullRounds: null
  };
}

export async function liveState(db) {
  const [[live]] = await db.query('SELECT * FROM kt_live WHERE id = 1');
  const fresh = live && live.updated > now() - LIVE_STALE;
  if (!fresh) return null;
  const [online] = await db.query(
    'SELECT steamid, userid, name, team FROM kt_live_players WHERE updated > ? ORDER BY team, name',
    [now() - LIVE_STALE]
  );
  const pics = await avatarsFor(db, online.map((p) => p.steamid), 4);
  return {
    hostname: live.hostname,
    map: live.map,
    players: live.players,
    maxPlayers: live.max_players,
    updated: iso(live.updated),
    mix: live.mix_active
      ? { round: live.mix_round, rounds: live.mix_rounds, rules: RULES[live.rules] || 'MR', scoreA: live.score_a, scoreB: live.score_b }
      : null,
    online: online.map((p) => ({ id: p.steamid, userid: p.userid, name: p.name, team: team(p.team), avatar: pics.get(p.steamid) || null }))
  };
}

// Live mix view: the round clock, every player's side, survival, kills and
// deaths, and the kill feed of the running mix. Polled every few seconds by
// Home while a mix is on; the client counts the clock up between polls.
const PHASES = ['none', 'freeze', 'running', 'over'];
export async function liveMix(db) {
  const t = now();
  const [[r]] = await db.query('SELECT * FROM kt_live_round WHERE id = 1');
  if (!r || !r.phase || r.updated < t - 15) return { active: false };
  const [players] = await db.query('SELECT * FROM kt_live_mix WHERE updated >= ? ORDER BY team, name', [r.updated - 4]);
  const [[start]] = await db.query("SELECT MAX(id) AS id FROM kt_live_events WHERE kind = 'mix_start' AND at > ?", [t - 6 * 3600]);
  const [events] = await db.query(
    'SELECT * FROM kt_live_events WHERE id >= ? AND at > ? ORDER BY id DESC LIMIT 40',
    [(start && start.id) || 0, t - 6 * 3600]
  );
  const [[live]] = await db.query('SELECT * FROM kt_live WHERE id = 1');
  const pics = await avatarsFor(db, players.map((p) => p.steamid), 2);
  return {
    active: true,
    map: live ? live.map : '',
    rules: live ? RULES[live.rules] || 'MR' : 'MR',
    rounds: live ? live.mix_rounds : 0,
    scoreA: live ? live.score_a : 0,
    scoreB: live ? live.score_b : 0,
    round: {
      no: r.round_no,
      phase: PHASES[r.phase] || 'none',
      elapsed: r.elapsed,
      roundTime: r.round_time,
      age: Math.max(0, t - r.updated),
      tt: team(r.tt_team)
    },
    players: players.map((p) => ({
      id: p.steamid,
      name: p.name,
      avatar: pics.get(p.steamid) || null,
      team: team(p.team),
      side: p.side === 1 ? 'T' : p.side === 2 ? 'CT' : null,
      alive: !!p.alive,
      kills: p.kills,
      deaths: p.deaths,
      roundKills: p.rkills,
      surv: p.surv,
      totalSurv: p.total_surv
    })),
    events: events.map((e) => ({
      id: e.id,
      kind: e.kind,
      round: e.round_no,
      elapsed: e.elapsed,
      actor: e.actor ? { id: e.actor, name: e.actor_name, team: team(e.actor_team) } : null,
      target: e.target ? { id: e.target, name: e.target_name, team: team(e.target_team) } : null,
      detail: e.detail
    }))
  };
}

export async function home(db, env) {
  const live = await liveState(db);
  const [recent] = await db.query(MATCH_SQL + ' ORDER BY m.started DESC LIMIT 5');
  const [top] = await db.query(
    `SELECT * FROM (${PLAYER_SQL}) x WHERE x.mixes >= 3 AND x.tt_rounds > 0 ORDER BY x.surv / x.tt_rounds DESC LIMIT 5`,
    [now() - LIVE_STALE]
  );
  const topPics = await avatarsFor(db, top.map((r) => r.steamid), 5);
  return {
    sample: false,
    serverAddress: env.SERVER_ADDRESS || (await getSetting(db, 'server_address')) || (env.GAME === 'csgo' ? CSGO_SERVER : ''),
    live,
    recent: recent.map(summary),
    top: top.map((r) => shapePlayer(r, topPics)).map((p) => ({ id: p.id, name: p.name, avatar: p.avatar, winRate: p.winRate, avgSurv: p.avgSurv }))
  };
}

export async function matches(db) {
  const [rows] = await db.query(MATCH_SQL + ' ORDER BY m.started DESC LIMIT 200');
  return rows.map(summary);
}

export async function match(db, id) {
  const [[m]] = await db.query(MATCH_SQL + ' WHERE m.id = ?', [Number(id) || 0]);
  if (!m) throw new HttpError(404, 'Match not found.');
  const [players] = await db.query('SELECT steamid, name, team FROM kt_match_players WHERE match_id = ? ORDER BY team, name', [m.id]);
  const [rounds] = await db.query('SELECT * FROM kt_rounds WHERE match_id = ? ORDER BY round_no', [m.id]);
  const [stats] = await db.query('SELECT * FROM kt_round_stats WHERE match_id = ?', [m.id]);
  const pics = await avatarsFor(db, players.map((p) => p.steamid), 10);
  const byRound = new Map();
  for (const s of stats) {
    if (!byRound.has(s.round_no)) byRound.set(s.round_no, []);
    byRound.get(s.round_no).push({
      id: s.steamid,
      side: s.side === 1 ? 'TT' : 'CT',
      surv: s.surv, k: s.kills, d: s.deaths, a: s.assists, st: s.stabs,
      dmg: s.dmg, fall: s.fall, fl: s.flashtime, own: s.ownages
    });
  }
  return {
    ...summary(m),
    players: players.map((p) => ({ id: p.steamid, name: p.name, team: team(p.team), avatar: pics.get(p.steamid) || null })),
    rounds: rounds.map((r) => ({ tt: team(r.tt), scoreA: r.score_a, scoreB: r.score_b, stats: byRound.get(r.round_no) || [] })),
    ranked: await matchRanked(db, m.id)
  };
}

// Ranked leaderboard for one side: 't' or 'ct'.
export async function ranked(db, which) {
  const side = which === 'ct' ? 'ct' : 't';
  const rows = await leaderboard(db, side);
  const pics = await avatarsFor(db, rows.map((r) => r.steamid), 8);
  return {
    side,
    players: rows.map((r, i) => ({
      rank: i + 1,
      id: r.steamid,
      name: r.name,
      avatar: pics.get(r.steamid) || null,
      rating: r.elo,
      matches: r.matches,
      peak: r.peak,
      last: r.last == null ? null : Number(r.last)
    }))
  };
}

// 1v1 leaderboard: rating (Elo from wins/losses), W-L and win rate.
export async function duel(db) {
  const rows = await duelLeaderboard(db);
  const pics = await avatarsFor(db, rows.map((r) => r.steamid), 8);
  return {
    players: rows.map((r, i) => ({
      rank: i + 1,
      id: r.steamid,
      name: r.name,
      avatar: pics.get(r.steamid) || null,
      rating: r.elo,
      wins: r.wins,
      losses: r.losses,
      matches: r.wins + r.losses,
      winRate: r.wins + r.losses ? r.wins / (r.wins + r.losses) : 0,
      peak: r.peak,
      streak: r.streak,
      last: r.last == null ? null : Number(r.last)
    }))
  };
}

export async function players(db, query) {
  const q = String(query || '').trim().slice(0, 64);
  const where = q ? ' WHERE x.name LIKE ? OR x.steamid LIKE ?' : '';
  const args = [now() - LIVE_STALE, ...(q ? [likeArg(q), likeArg(q)] : [])];
  const [rows] = await db.query(`SELECT * FROM (${PLAYER_SQL}) x${where} ORDER BY x.mixes DESC, x.last_seen DESC LIMIT 100`, args);
  const pics = await avatarsFor(db, rows.map((r) => r.steamid), 8);
  return rows.map((r) => shapePlayer(r, pics));
}

export async function player(db, steamid) {
  let [[row]] = await db.query(`SELECT * FROM (${PLAYER_SQL}) x WHERE x.steamid = ?`, [now() - LIVE_STALE, String(steamid)]);
  const [[acc]] = await db.query('SELECT steamid, name, created FROM kt_accounts WHERE steamid = ? LIMIT 1', [String(steamid)]);
  if (!row) {
    // Signed in on the site but never on this server yet: a profile without stats.
    if (!acc) throw new HttpError(404, 'Player not found.');
    row = { steamid: acc.steamid, name: acc.name || 'Player', first_seen: 0, last_seen: 0, online: 0, mixes: 0, wins: 0,
      tt_rounds: 0, surv: 0, best: 0, kills: 0, deaths: 0, stabs: 0, flash: 0, own: 0 };
  }
  const [recent] = await db.query(
    `SELECT m.id, m.started, m.map, m.winner, mp.team,
       SUM(IF(s.side = 1, s.surv, 0)) / NULLIF(SUM(s.side = 1), 0) AS avg_surv,
       COALESCE(SUM(s.kills), 0) AS kills, COALESCE(SUM(s.deaths), 0) AS deaths, COALESCE(SUM(s.stabs), 0) AS stabs
     FROM kt_match_players mp
     JOIN kt_matches m ON m.id = mp.match_id
     LEFT JOIN kt_round_stats s ON s.match_id = m.id AND s.steamid = mp.steamid
     WHERE mp.steamid = ?
     GROUP BY m.id, m.started, m.map, m.winner, mp.team
     ORDER BY m.started DESC LIMIT 20`,
    [row.steamid]
  );
  const pics = await avatarsFor(db, [row.steamid], 1);
  return {
    ...shapePlayer(row, pics),
    steamName: (acc && acc.name) || null,
    member: acc ? iso(acc.created) : null,
    profile: await readProfile(db, row.steamid),
    recent: recent.map((r) => ({
      matchId: String(r.id),
      date: iso(r.started),
      map: r.map,
      won: r.winner === r.team,
      avgSurv: Number(r.avg_surv) || 0,
      kills: Number(r.kills),
      deaths: Number(r.deaths),
      stabs: Number(r.stabs)
    })),
    ranked: await playerRanked(db, row.steamid),
    duel: await playerDuel(db, row.steamid),
    tj: await playerTj(db, row.steamid)
  };
}
