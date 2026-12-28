// Mix queue and queue matches.
//
// Flow of one match (kt_qmatch.state):
//   draw     ~9 s   two random captains, coin flip for first pick (shown in the client)
//   picking  30 s per pick, captains take turns (auto pick at random on time-out)
//   banning  25 s per ban, the captain who picked second bans first; last map is played
//   side     ~7 s   coin flip: which team starts as T
//   server   up to 20 min: players join, both captains type /ready (KaytosCore starts the mix)
//   playing  the mix runs; KaytosCore sets done / canceled at the end
//
// There is no background job: every request first runs tick(), which moves the
// match on when a step has timed out and forms a new match when the queue is full.
// All changes happen under one MySQL named lock, so two requests never clash.
import { HttpError, now, getSetting } from './db.js';
import { avatarsFor } from './avatars.js';
import { normalSteam } from './player.js';
import { tick as prizeTick, wantsServer } from './prize.js';

const DRAW_S = 9;
const PICK_S = 30;
const BAN_S = 25;
const SIDE_S = 7;
const SERVER_S = 20 * 60;
const PLAYING_MAX_S = 4 * 3600;
const STALE_S = 25;              // a queued client that stops asking drops out
const RECENT_S = 15 * 60;        // a finished match stays on the Play page this long
const SPEC_MAX = 5;               // spectator slots per mix (18 slots: 10 players, HLTV, admins)
const ACTIVE = ['draw', 'picking', 'banning', 'side', 'server', 'playing'];

function queueSize(env) {
  const n = Number(env && env.QUEUE_SIZE);
  return Number.isInteger(n) && n >= 2 && n <= 20 && n % 2 === 0 ? n : 10;
}

function rand(n) {
  return crypto.getRandomValues(new Uint32Array(1))[0] % n;
}

function shuffle(list) {
  const a = list.slice();
  for (let i = a.length - 1; i > 0; i--) {
    const j = rand(i + 1);
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

const parse = (text, fallback) => {
  try {
    const v = JSON.parse(text || '');
    return Array.isArray(v) ? v : fallback;
  } catch {
    return fallback;
  }
};

export const withQueueLock = (db, fn) => withLock(db, fn);

async function withLock(db, fn) {
  const [[r]] = await db.query("SELECT GET_LOCK('kt_queue', 8) AS got");
  if (!r || Number(r.got) !== 1) throw new HttpError(503, 'The queue is busy, try again in a moment.');
  try {
    return await fn();
  } finally {
    await db.query("SELECT RELEASE_LOCK('kt_queue')").catch(() => {});
  }
}

// Maps for queue mixes: the 'queue_maps' setting (comma list) if set, otherwise
// every [skill] map from hns-maps.ini except the 1v1 ones.
export const CSGO_DEFAULT_MAPS = ['queue_brick-world5', 'queue_brickyard2', 'brick_virtual_kaytos', 'hns_sunset_sway-2_kaytos', 'hns_ruins_sway-2_kaytos'];

// maps that got a new version under a new name
const NEW_NAME = Object.fromEntries(['queue_brick-world2', 'queue_brick-world3', 'queue_brick-world4'].map((n) => [n, 'queue_brick-world5']));
export async function mapPool(db) {
  const custom = String((await getSetting(db, 'queue_maps')) || '')
    .split(',').map((s) => s.trim()).filter((s) => /^[\w.\-]{1,64}$/.test(s));
  if (custom.length) return [...new Set(custom.map((n) => NEW_NAME[n] || n))];
  const [rows] = await db.query("SELECT name FROM kt_maps WHERE category = 'skill' ORDER BY name");
  const maps = rows.map((r) => r.name).filter((n) => !/1v1/i.test(n));
  // CS:GO before its server has reported any maps: the usual CS:GO HNS maps.
  if (!maps.length && db.game === 'csgo') return CSGO_DEFAULT_MAPS.slice();
  return maps;
}

export const activeQMatch = (db) => activeMatch(db);

async function activeMatch(db) {
  const [[m]] = await db.query(
    `SELECT * FROM kt_qmatch WHERE state IN (${ACTIVE.map(() => '?').join(',')}) ORDER BY id DESC LIMIT 1`, ACTIVE);
  return m || null;
}

async function roster(db, matchId) {
  const [rows] = await db.query('SELECT steamid, name, team, pick_no, captain FROM kt_qmatch_players WHERE match_id = ? ORDER BY pick_no, name', [matchId]);
  return rows;
}

async function save(db, m, fields) {
  const keys = Object.keys(fields);
  await db.query(
    `UPDATE kt_qmatch SET ${keys.map((k) => k + ' = ?').join(', ')}, updated = ? WHERE id = ?`,
    [...keys.map((k) => fields[k]), now(), m.id]
  );
  Object.assign(m, fields);
}

// ---------------------------------------------------------------------------
// Steps
// ---------------------------------------------------------------------------

async function doPick(db, m, steamid, players) {
  const team = m.turn;
  let picks = players.filter((p) => p.team && !p.captain).length;
  const assign = async (sid, t) => {
    picks += 1;
    await db.query('UPDATE kt_qmatch_players SET team = ?, pick_no = ? WHERE match_id = ? AND steamid = ?', [t, picks, m.id, sid]);
    const p = players.find((x) => x.steamid === sid);
    if (p) p.team = t;
  };
  await assign(steamid, team);
  const left = players.filter((p) => !p.team);
  if (!left.length) return startBans(db, m);
  const half = players.length / 2;
  const size = (t) => players.filter((p) => p.team === t).length;
  // Captains take turns; if one team is already full the other keeps picking.
  let next = team === 1 ? 2 : 1;
  if (size(next) >= half) next = team;
  // The last player (or every player left, when only one team still has room)
  // goes straight to that team: there is nothing to choose.
  const otherFull = size(next === 1 ? 2 : 1) >= half;
  if (left.length === 1 || otherFull) {
    for (const p of left) await assign(p.steamid, next);
    return startBans(db, m);
  }
  await save(db, m, { turn: next, deadline: now() + PICK_S });
}

async function startBans(db, m) {
  const pool = parse(m.pool, []);
  const secondPick = m.first_pick === 1 ? 2 : 1;
  if (pool.length <= 1) {
    return startSide(db, m, pool[0] || '');
  }
  await save(db, m, { state: 'banning', turn: secondPick, deadline: now() + BAN_S });
}

async function doBan(db, m, map) {
  const pool = parse(m.pool, []).filter((x) => x !== map);
  const bans = parse(m.bans, []);
  bans.push({ map, team: m.turn });
  if (pool.length <= 1) {
    await save(db, m, { pool: JSON.stringify(pool), bans: JSON.stringify(bans) });
    return startSide(db, m, pool[0] || map);
  }
  await save(db, m, { pool: JSON.stringify(pool), bans: JSON.stringify(bans), turn: m.turn === 1 ? 2 : 1, deadline: now() + BAN_S });
}

async function startSide(db, m, map) {
  // CS:GO: no coin flip - a 5v5 knife battle on the sky arena decides who starts as T
  // (t_team 0 until the server writes the winner).
  if (db.game === 'csgo') return save(db, m, { state: 'server', map, t_team: 0, turn: 0, deadline: now() + SERVER_S });
  await save(db, m, { state: 'side', map, t_team: 1 + rand(2), turn: 0, deadline: now() + SIDE_S });
}

// Balance: Elo is the average of a player's T and CT Elo (1000 for a new player).
// The two highest become captains, and a captain may only pick one of the two
// lowest-rated players still left, so strong players are spread over both teams.
const BASE_ELO = 1000;
const PICK_CHOICES = 2;

function avgElo(r) {
  if (!r) return BASE_ELO;
  const t = r.t_elo == null ? BASE_ELO : Number(r.t_elo);
  const c = r.ct_elo == null ? BASE_ELO : Number(r.ct_elo);
  return Math.round((t + c) / 2);
}

export async function elosFor(db, ids) {
  const out = new Map(ids.map((id) => [id, BASE_ELO]));
  if (!ids.length) return out;
  const [rows] = await db.query(
    `SELECT steamid, t_elo, ct_elo FROM kt_ratings WHERE steamid IN (${ids.map(() => '?').join(',')})`, ids);
  for (const r of rows) out.set(r.steamid, avgElo(r));
  return out;
}

// The players the captain may pick now: the PICK_CHOICES lowest-rated left.
function pickableIds(players, elos) {
  return players.filter((p) => !p.team)
    .sort((a, b) => (elos.get(a.steamid) - elos.get(b.steamid)) || (a.steamid < b.steamid ? -1 : 1))
    .slice(0, PICK_CHOICES)
    .map((p) => p.steamid);
}

async function formMatch(db, env) {
  const size = queueSize(env);
  const [queued] = await db.query(
    `SELECT q.steamid, COALESCE(NULLIF(a.name, ''), p.name, 'Player') AS name
       FROM kt_queue q
       LEFT JOIN kt_accounts a ON a.steamid = q.steamid
       LEFT JOIN kt_players p ON p.steamid = q.steamid
      ORDER BY q.joined, q.steamid LIMIT ?`, [size]);
  if (queued.length < size) return null;
  // Highest Elo first; the shuffle settles ties at random.
  const elos = await elosFor(db, queued.map((p) => p.steamid));
  const players = shuffle(queued).sort((a, b) => elos.get(b.steamid) - elos.get(a.steamid));
  const t = now();
  const pool = shuffle(await mapPool(db)).sort();
  const [res] = await db.query(
    `INSERT INTO kt_qmatch (state, created, updated, deadline, cap_a, cap_b, first_pick, turn, pool, bans)
     VALUES ('draw', ?, ?, ?, ?, ?, ?, 0, ?, '[]')`,
    [t, t, t + DRAW_S, players[0].steamid, players[1].steamid, 1 + rand(2), JSON.stringify(pool)]);
  const id = res.insertId;
  for (let i = 0; i < players.length; i++) {
    const p = players[i];
    await db.query(
      'INSERT INTO kt_qmatch_players (match_id, steamid, name, team, pick_no, captain) VALUES (?, ?, ?, ?, 0, ?)',
      [id, p.steamid, String(p.name).slice(0, 64), i === 0 ? 1 : i === 1 ? 2 : 0, i < 2 ? 1 : 0]);
  }
  await db.query(`DELETE FROM kt_queue WHERE steamid IN (${players.map(() => '?').join(',')})`, players.map((p) => p.steamid));
  return id;
}

// Moves the active match on when its step timed out; forms a match when the queue is full.
async function tick(db, env) {
  const t = now();
  await db.query('DELETE FROM kt_queue WHERE seen < ?', [t - STALE_S]);
  let m = await activeMatch(db);
  for (let guard = 0; m && guard < 20; guard++) {
    if (m.state === 'playing') {
      if (t - m.updated > PLAYING_MAX_S) await save(db, m, { state: 'done', note: 'Closed after 4 hours' });
      break;
    }
    if (t < m.deadline) break;
    if (m.state === 'draw') {
      await save(db, m, { state: 'picking', turn: m.first_pick, deadline: t + PICK_S });
    } else if (m.state === 'picking') {
      const players = await roster(db, m.id);
      const left = players.filter((p) => !p.team);
      // Time is up: the captain gets the lowest-rated player left.
      if (!left.length) await startBans(db, m);
      else await doPick(db, m, pickableIds(players, await elosFor(db, players.map((p) => p.steamid)))[0], players);
    } else if (m.state === 'banning') {
      const pool = parse(m.pool, []);
      await doBan(db, m, pool[rand(pool.length)]);
    } else if (m.state === 'side') {
      await save(db, m, { state: 'server', deadline: t + SERVER_S });
    } else if (m.state === 'server') {
      await save(db, m, { state: 'canceled', note: 'The mix was not started within 20 minutes' });
    } else {
      break;
    }
    if (!ACTIVE.includes(m.state)) m = null;
  }
  // Prize matches (Cash / Scramble) share the server: they go first when one is ready.
  await prizeTick(db);
  if (!m && !(await activeMatch(db)) && !(await wantsServer(db))) {
    await formMatch(db, env);
  }
}

// ---------------------------------------------------------------------------
// What the client sees
// ---------------------------------------------------------------------------

export const MIX_SERVER = '134.255.252.60:27017';
export const CSGO_SERVER = '134.255.233.232:27024';   // Aphelium [Mix]

async function matchView(db, m, me) {
  const players = await roster(db, m.id);
  const ids = players.map((p) => p.steamid);
  const pics = await avatarsFor(db, ids, 10);
  const [accs] = await db.query(`SELECT steamid, name, avatar FROM kt_accounts WHERE steamid IN (${ids.map(() => '?').join(',')})`, ids);
  const accBy = new Map(accs.map((a) => [a.steamid, a]));
  const [rates] = await db.query(`SELECT steamid, t_elo, ct_elo, t_matches, ct_matches FROM kt_ratings WHERE steamid IN (${ids.map(() => '?').join(',')})`, ids);
  const rateBy = new Map(rates.map((r) => [r.steamid, r]));
  const elos = new Map(ids.map((id) => [id, avgElo(rateBy.get(id))]));
  const canPick = m.state === 'picking' ? new Set(pickableIds(players, elos)) : new Set();
  let online = new Set();
  if (m.state === 'server' || m.state === 'playing') {
    const [live] = await db.query('SELECT steamid FROM kt_live_players WHERE updated > ?', [now() - 40]);
    online = new Set(live.map((r) => normalSteam(r.steamid)));
  }
  const mine = me ? players.find((p) => p.steamid === me.steamid) : null;
  const myTeam = mine ? mine.team : 0;
  const amCaptain = Boolean(mine && mine.captain);
  const captainTeam = me && me.steamid === m.cap_a ? 1 : me && me.steamid === m.cap_b ? 2 : 0;
  const [[server]] = await db.query("SELECT value FROM kt_settings WHERE name = 'server_address'");
  const [specs] = await db.query(
    `SELECT s.steamid, COALESCE(NULLIF(a.name, ''), s.name) AS name FROM kt_qmatch_spec s
       LEFT JOIN kt_accounts a ON a.steamid = s.steamid WHERE s.match_id = ? ORDER BY s.created`, [m.id]);
  const [[prize]] = await db.query('SELECT id, kind, title FROM kt_prize WHERE qmatch_id = ? LIMIT 1', [m.id]);
  return {
    id: m.id,
    prize: prize ? { id: prize.id, kind: prize.kind, title: prize.title } : null,
    state: m.state,
    created: m.created,
    deadline: m.deadline,
    firstPick: m.first_pick,
    turn: m.turn,
    pool: parse(m.pool, []),
    bans: parse(m.bans, []),
    map: m.map,
    tTeam: m.t_team,
    ready: { 1: Boolean(m.ready_a), 2: Boolean(m.ready_b) },
    note: m.note,
    // The mix server (ZAP #4284) unless an admin set another address in Settings.
    server: (server && server.value) || (db.game === 'csgo' ? CSGO_SERVER : MIX_SERVER),
    players: players.map((p) => {
      const acc = accBy.get(p.steamid);
      const r = rateBy.get(p.steamid);
      return {
        steamid: p.steamid,
        name: (acc && acc.name) || p.name,
        avatar: (acc && acc.avatar) || pics.get(p.steamid) || '',
        team: p.team,
        pick: p.pick_no,
        captain: Boolean(p.captain),
        online: online.has(p.steamid),
        elo: elos.get(p.steamid),
        pickable: canPick.has(p.steamid),
        tElo: r ? r.t_elo : null,
        ctElo: r ? r.ct_elo : null,
        rated: Boolean(r && (r.t_matches || r.ct_matches))
      };
    }),
    chat: mine && ACTIVE.includes(m.state) ? await chatFor(db, m.id, mine.team, me.steamid) : null,
    spectators: specs.map((x) => ({ name: x.name, online: online.has(x.steamid) })),
    specMax: await specMax(db),
    spectating: Boolean(me && specs.some((x) => x.steamid === me.steamid)),
    mine: Boolean(mine),
    myTeam,
    amCaptain,
    myTurn: Boolean(captainTeam && captainTeam === m.turn && (m.state === 'picking' || m.state === 'banning'))
  };
}

// Who is in the queue stays a secret (the mix is a surprise): only the count goes out.
async function queueView(db, env, me) {
  const [[c]] = await db.query('SELECT COUNT(*) AS n FROM kt_queue');
  const [[mine]] = await db.query('SELECT joined FROM kt_queue WHERE steamid = ?', [me.steamid]);
  return {
    size: queueSize(env),
    count: Number(c.n),
    inQueue: Boolean(mine),
    joined: mine ? mine.joined : 0
  };
}

export async function state(db, env, me) {
  return withLock(db, async () => {
    await db.query('UPDATE kt_queue SET seen = ? WHERE steamid = ?', [now(), me.steamid]);
    await tick(db, env);
    const m = await activeMatch(db);
    let recent = null;
    if (!m || !(await roster(db, m.id)).some((p) => p.steamid === me.steamid)) {
      const [[last]] = await db.query(
        `SELECT q.* FROM kt_qmatch q JOIN kt_qmatch_players p ON p.match_id = q.id
          WHERE p.steamid = ? AND q.state IN ('done', 'canceled') AND q.updated > ? ORDER BY q.id DESC LIMIT 1`,
        [me.steamid, now() - RECENT_S]);
      if (last) recent = await matchView(db, last, me);
    }
    return {
      now: now(),
      queue: await queueView(db, env, me),
      match: m ? await matchView(db, m, me) : null,
      recent
    };
  });
}

function banMessage(ban) {
  let left = '';
  if (ban.expires) {
    const min = Math.max(1, Math.ceil((ban.expires - now()) / 60));
    left = min >= 120 ? ` (${Math.round(min / 60)} hours left)` : ` (${min} minutes left)`;
  }
  return 'You are banned' + (ban.reason ? ': ' + ban.reason : '') + left + '.';
}

export async function join(db, env, me) {
  return withLock(db, async () => {
    const [[ban]] = await db.query(
      `SELECT reason, expires FROM kt_bans WHERE steamid = ? AND active = 1 AND (expires = 0 OR expires > UNIX_TIMESTAMP())
        ORDER BY expires = 0 DESC, expires DESC LIMIT 1`, [me.steamid]);
    if (ban) throw new HttpError(403, banMessage(ban));
    const m = await activeMatch(db);
    if (m && (await roster(db, m.id)).some((p) => p.steamid === me.steamid)) {
      throw new HttpError(409, 'You are already in a mix.');
    }
    const t = now();
    await db.query('INSERT INTO kt_queue (steamid, joined, seen) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE seen = VALUES(seen)', [me.steamid, t, t]);
    await tick(db, env);
    return { ok: true };
  });
}

export async function leave(db, me) {
  await db.query('DELETE FROM kt_queue WHERE steamid = ?', [me.steamid]);
  return { ok: true };
}

async function myMatch(db, id, me, wantState) {
  const m = await activeMatch(db);
  if (!m || String(m.id) !== String(id)) throw new HttpError(409, 'This mix is no longer active.');
  if (m.state !== wantState) throw new HttpError(409, 'That step is already over.');
  const team = me.steamid === m.cap_a ? 1 : me.steamid === m.cap_b ? 2 : 0;
  if (!team) throw new HttpError(403, 'Only the captains can do that.');
  if (team !== m.turn) throw new HttpError(409, "It is the other captain's turn.");
  return m;
}

export async function pick(db, env, me, id, body) {
  return withLock(db, async () => {
    await tick(db, env);
    const m = await myMatch(db, id, me, 'picking');
    const target = String((body && body.steamid) || '');
    const players = await roster(db, m.id);
    const p = players.find((x) => x.steamid === target);
    if (!p || p.team) throw new HttpError(409, 'That player is already picked.');
    const allowed = pickableIds(players, await elosFor(db, players.map((x) => x.steamid)));
    if (!allowed.includes(target)) {
      throw new HttpError(409, `You can only pick one of the ${PICK_CHOICES} lowest-rated players left.`);
    }
    await doPick(db, m, target, players);
    return { ok: true };
  });
}

export async function ban(db, env, me, id, body) {
  return withLock(db, async () => {
    await tick(db, env);
    const m = await myMatch(db, id, me, 'banning');
    const map = String((body && body.map) || '');
    if (!parse(m.pool, []).includes(map)) throw new HttpError(409, 'That map is already banned.');
    await doBan(db, m, map);
    return { ok: true };
  });
}

// Admin: stop the running queue mix (frees the server and the players).
// Lobby chat: the 10 players of the mix. Team messages only reach that team.
const CHAT_KEEP = 80;

async function chatFor(db, matchId, team, myId) {
  const [rows] = await db.query(
    `SELECT id, at, steamid, name, team, channel, text FROM kt_qmatch_chat
      WHERE match_id = ? AND (channel = 0 OR channel = ?) ORDER BY id DESC LIMIT ${CHAT_KEEP}`, [matchId, team || -1]);
  return rows.reverse().map((r) => ({
    id: r.id, at: r.at, name: r.name, team: r.team, teamOnly: r.channel !== 0, text: r.text, me: r.steamid === myId
  }));
}

function cleanChat(text) {
  return String(text || '').replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 200);
}

export async function chat(db, me, id, body) {
  const m = await activeMatch(db);
  if (!m || String(m.id) !== String(id)) throw new HttpError(409, 'This mix is no longer active.');
  const mine = (await roster(db, m.id)).find((p) => p.steamid === me.steamid);
  if (!mine) throw new HttpError(403, 'Only the players in this mix can chat here.');
  const text = cleanChat(body && body.text);
  if (!text) throw new HttpError(400, 'Write a message first.');
  const teamOnly = Boolean(body && body.team);
  if (teamOnly && !mine.team) throw new HttpError(409, 'You are not on a team yet - write to everyone.');
  const t = now();
  const [[last]] = await db.query(
    'SELECT COUNT(*) AS n FROM kt_qmatch_chat WHERE match_id = ? AND steamid = ? AND at >= ?', [m.id, me.steamid, t - 5]);
  if (Number(last.n) >= 5) throw new HttpError(429, 'Slow down a little.');
  await db.query('INSERT INTO kt_qmatch_chat (match_id, at, steamid, name, team, channel, text) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [m.id, t, me.steamid, String(me.name || mine.name || 'Player').slice(0, 64), mine.team || 0, teamOnly ? mine.team : 0, text]);
  return { ok: true, chat: await chatFor(db, m.id, mine.team, me.steamid) };
}

async function specMax(db) {
  const raw = await getSetting(db, 'queue_spectators');
  const v = Number(raw);
  return raw !== null && raw !== undefined && raw !== '' && Number.isInteger(v) && v >= 0 ? Math.min(v, 8) : SPEC_MAX;
}

// Spectate a queue mix that is on the server: the player may join, spectator only.
export async function spectate(db, env, me, id) {
  return withLock(db, async () => {
    await tick(db, env);
    const m = await activeMatch(db);
    if (!m || String(m.id) !== String(id)) throw new HttpError(409, 'This mix is no longer running.');
    if (m.state !== 'server' && m.state !== 'playing') throw new HttpError(409, 'You can spectate once the players are joining the server.');
    if ((await roster(db, m.id)).some((p) => p.steamid === me.steamid)) {
      throw new HttpError(409, 'You play in this mix - join as a player.');
    }
    const [[ban]] = await db.query(
      'SELECT reason FROM kt_bans WHERE steamid = ? AND active = 1 AND (expires = 0 OR expires > UNIX_TIMESTAMP()) LIMIT 1', [me.steamid]);
    if (ban) throw new HttpError(403, 'You are banned' + (ban.reason ? ': ' + ban.reason : '.'));
    const [[have]] = await db.query('SELECT 1 AS x FROM kt_qmatch_spec WHERE match_id = ? AND steamid = ?', [m.id, me.steamid]);
    if (!have) {
      const [[c]] = await db.query('SELECT COUNT(*) AS n FROM kt_qmatch_spec WHERE match_id = ?', [m.id]);
      const max = await specMax(db);
      if (Number(c.n) >= max) throw new HttpError(409, `All ${max} spectator slots are taken.`);
      await db.query('INSERT INTO kt_qmatch_spec (match_id, steamid, name, created) VALUES (?, ?, ?, ?)',
        [m.id, me.steamid, String(me.name || '').slice(0, 64), now()]);
    }
    const [[server]] = await db.query("SELECT value FROM kt_settings WHERE name = 'server_address'");
    return { ok: true, server: (server && server.value) || (db.game === 'csgo' ? CSGO_SERVER : MIX_SERVER) };
  });
}

export async function cancelActive(db, reason) {
  return withLock(db, async () => {
    const m = await activeMatch(db);
    if (!m) throw new HttpError(404, 'No queue mix is running.');
    await save(db, m, { state: 'canceled', note: String(reason || 'Canceled by an admin').slice(0, 128) });
    return { ok: true, id: m.id };
  });
}

export async function activeSummary(db) {
  const m = await activeMatch(db);
  return m ? { id: m.id, state: m.state, map: m.map, created: m.created } : null;
}
