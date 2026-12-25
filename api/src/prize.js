// Teams, Cash Matches and Scramble Money Matches.
//
// An admin posts a prize match with a prize (paid by the admin, free to join):
//   cash      two teams sign up (the team owner picks 5 of the team's players)
//   scramble  any 10 players sign up and are split into two fair teams by rating
// When it is full it goes to the lobby on the site: the players are placed one by one on
// each side, then one map comes out of the spin. Then it is played on the mix server as
// a kt_qmatch (KaytosCore): everyone types /ready, a 30 s long jump round decides which
// team starts as T, and it is a normal 15 minute timer mix. The plugin writes the winner.
// The winners then each send their PayPal; the admin sees one payout request per match.
//
// States (kt_prize.state):
//   open      signing up
//   lobby     ~20 s: teams placed one by one, map spin (the site animates from lobby_at)
//   waiting   ready, but the mix server is busy with another mix
//   server    everyone joins the server (10 minutes); who does not come gets a strike
//   playing   the mix runs
//   done      over: winner set, claims open
//   canceled  stopped by an admin
//
// Leaving a prize match for more than 5 minutes, or not joining the server in time,
// bans the player from prize matches: 24 hours, then 48, 96 ... (kt_prize_strikes).
import { HttpError, now, getSetting } from './db.js';
import { avatarsFor } from './avatars.js';
import { withQueueLock, elosFor, activeQMatch, MIX_SERVER, CSGO_SERVER, CSGO_DEFAULT_MAPS } from './queue.js';

const OWNER = 'STEAM_0:0:18819991';
const TEAM_SIZE = 5;
const TEAM_MAX = 8;              // 5 players and up to 3 subs
const LOBBY_LEAD = 2.5;          // seconds before the first player is placed
const LOBBY_STEP = 1.3;          // seconds between players
const LOBBY_SPIN = 6;            // map spin
const LOBBY_HOLD = 4;            // the result stays up before the server step
const SERVER_S = 10 * 60;        // to join the server
const BAN_BASE_H = 24;
const BAN_MAX_H = 24 * 32;
const STRIKE_RESET_DAYS = 60;
const ACTIVE = ['lobby', 'waiting', 'server', 'playing'];
const DEFAULT_MAPS = ['brick-world', 'ruins', 'virtual', 'sunset'];

const isSteam = (s) => /^STEAM_[0-5]:[01]:\d{1,10}$/.test(String(s || ''));
const parse = (text, fallback) => {
  try { const v = JSON.parse(text || ''); return v == null ? fallback : v; } catch { return fallback; }
};
const rand = (n) => crypto.getRandomValues(new Uint32Array(1))[0] % n;
function shuffle(list) {
  const a = list.slice();
  for (let i = a.length - 1; i > 0; i--) {
    const j = rand(i + 1);
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}
const inList = (ids) => ids.map(() => '?').join(',');

// ---------------------------------------------------------------------------
// Admins and bans
// ---------------------------------------------------------------------------

export async function isPrizeAdmin(db, me) {
  if (!me) return false;
  if (me.steamid === OWNER) return true;
  // the prize admin list is shared by both games
  const list = String((await getSetting(db.raw || db, 'prize_admins')) || '').split(/[\s,]+/).filter(Boolean);
  return list.includes(me.steamid);
}

async function banOf(db, steamid) {
  const [[r]] = await db.query('SELECT strikes, until_at, reason FROM kt_prize_strikes WHERE steamid = ?', [steamid]);
  return r && r.until_at > now() ? r : null;
}

function banText(b) {
  const h = Math.max(1, Math.ceil((b.until_at - now()) / 3600));
  return `You can't join prize matches for ${h} more hour${h === 1 ? '' : 's'}` + (b.reason ? ` (${b.reason})` : '') + '.';
}

export async function addStrike(db, steamid, reason) {
  const t = now();
  const [[r]] = await db.query('SELECT strikes, last_at FROM kt_prize_strikes WHERE steamid = ?', [steamid]);
  const strikes = (r && t - r.last_at < STRIKE_RESET_DAYS * 86400 ? r.strikes : 0) + 1;
  const hours = Math.min(BAN_MAX_H, BAN_BASE_H * 2 ** (strikes - 1));
  await db.query(
    `INSERT INTO kt_prize_strikes (steamid, strikes, last_at, until_at, reason) VALUES (?, ?, ?, ?, ?)
     ON DUPLICATE KEY UPDATE strikes = VALUES(strikes), last_at = VALUES(last_at), until_at = VALUES(until_at), reason = VALUES(reason)`,
    [steamid, strikes, t, t + hours * 3600, String(reason || '').slice(0, 128)]);
  return hours;
}

// ---------------------------------------------------------------------------
// Names and pictures
// ---------------------------------------------------------------------------

async function people(db, ids) {
  ids = [...new Set(ids.filter(Boolean))];
  const out = new Map();
  if (!ids.length) return out;
  const [rows] = await db.query(
    `SELECT a.steamid, a.name, a.avatar, p.name AS pname FROM kt_accounts a
       LEFT JOIN kt_players p ON p.steamid = a.steamid WHERE a.steamid IN (${inList(ids)})`, ids);
  const pics = await avatarsFor(db, ids, 10);
  for (const id of ids) out.set(id, { steamid: id, name: 'Player', avatar: pics.get(id) || '' });
  for (const r of rows) out.set(r.steamid, { steamid: r.steamid, name: r.name || r.pname || 'Player', avatar: r.avatar || pics.get(r.steamid) || '' });
  return out;
}

// ---------------------------------------------------------------------------
// Teams
// ---------------------------------------------------------------------------

async function teamOf(db, steamid) {
  const [[m]] = await db.query('SELECT team_id FROM kt_team_members WHERE steamid = ?', [steamid]);
  if (!m) return null;
  const [[t]] = await db.query('SELECT * FROM kt_teams WHERE id = ?', [m.team_id]);
  return t || null;
}

async function membersOf(db, teamId) {
  const [rows] = await db.query('SELECT steamid, joined FROM kt_team_members WHERE team_id = ? ORDER BY joined, steamid', [teamId]);
  return rows;
}

async function teamBusy(db, teamId) {
  const [[p]] = await db.query(
    `SELECT id FROM kt_prize WHERE (team_a = ? OR team_b = ?) AND state IN ('open', ${inList(ACTIVE)}) LIMIT 1`, [teamId, teamId, ...ACTIVE]);
  return Boolean(p);
}

async function teamView(db, t, withInvites) {
  const members = await membersOf(db, t.id);
  const ppl = await people(db, members.map((m) => m.steamid));
  const out = {
    id: t.id, name: t.name, tag: t.tag, owner: t.owner, wins: t.wins, losses: t.losses, earned: t.earned,
    members: members.map((m) => ({ ...ppl.get(m.steamid), owner: m.steamid === t.owner, joined: m.joined }))
  };
  if (withInvites) {
    const [inv] = await db.query('SELECT steamid, created FROM kt_team_invites WHERE team_id = ? ORDER BY created', [t.id]);
    const ip = await people(db, inv.map((i) => i.steamid));
    out.invites = inv.map((i) => ({ ...ip.get(i.steamid), created: i.created }));
  }
  return out;
}

export async function teams(db, me) {
  const mine = await teamOf(db, me.steamid);
  const [inv] = await db.query(
    `SELECT i.team_id, i.by_steam, i.created, t.name, t.tag FROM kt_team_invites i JOIN kt_teams t ON t.id = i.team_id
      WHERE i.steamid = ? ORDER BY i.created DESC`, [me.steamid]);
  const by = await people(db, inv.map((i) => i.by_steam));
  const [top] = await db.query('SELECT * FROM kt_teams ORDER BY earned DESC, wins DESC, id LIMIT 30');
  const list = [];
  for (const t of top) {
    const [[c]] = await db.query('SELECT COUNT(*) AS n FROM kt_team_members WHERE team_id = ?', [t.id]);
    list.push({ id: t.id, name: t.name, tag: t.tag, wins: t.wins, losses: t.losses, earned: t.earned, size: Number(c.n) });
  }
  return {
    myTeam: mine ? await teamView(db, mine, mine.owner === me.steamid) : null,
    invites: inv.map((i) => ({ teamId: i.team_id, name: i.name, tag: i.tag, by: (by.get(i.by_steam) || {}).name || '', created: i.created })),
    teams: list,
    teamSize: TEAM_SIZE,
    teamMax: TEAM_MAX
  };
}

function cleanName(s) {
  return String(s || '').replace(/[\u0000-\u001f<>]/g, '').replace(/\s+/g, ' ').trim();
}

export async function createTeam(db, me, body) {
  const name = cleanName(body && body.name).slice(0, 24);
  const tag = String((body && body.tag) || '').replace(/[^A-Za-z0-9]/g, '').slice(0, 5).toUpperCase();
  if (name.length < 3) throw new HttpError(400, 'Pick a team name of at least 3 letters.');
  if (tag.length < 2) throw new HttpError(400, 'Pick a tag of 2 to 5 letters or numbers.');
  if (await teamOf(db, me.steamid)) throw new HttpError(409, 'You are already in a team. Leave it first.');
  const [[dup]] = await db.query('SELECT id FROM kt_teams WHERE name = ?', [name]);
  if (dup) throw new HttpError(409, 'That team name is taken.');
  const t = now();
  const [res] = await db.query('INSERT INTO kt_teams (name, tag, owner, created) VALUES (?, ?, ?, ?)', [name, tag, me.steamid, t]);
  await db.query('INSERT INTO kt_team_members (steamid, team_id, joined) VALUES (?, ?, ?)', [me.steamid, res.insertId, t]);
  await db.query('DELETE FROM kt_team_invites WHERE steamid = ?', [me.steamid]);
  return { ok: true, id: res.insertId };
}

async function ownTeam(db, me) {
  const t = await teamOf(db, me.steamid);
  if (!t) throw new HttpError(404, 'You are not in a team.');
  if (t.owner !== me.steamid) throw new HttpError(403, 'Only the team owner can do that.');
  return t;
}

export async function invite(db, me, body) {
  const t = await ownTeam(db, me);
  const target = String((body && body.steamid) || '');
  if (!isSteam(target)) throw new HttpError(400, 'Pick a player.');
  if (target === me.steamid) throw new HttpError(400, "You're already in the team.");
  const [[acc]] = await db.query('SELECT steamid FROM kt_accounts WHERE steamid = ?', [target]);
  if (!acc) throw new HttpError(404, 'That player has not signed in to KAYTOS yet, so they cannot get an invite.');
  const [[inTeam]] = await db.query('SELECT team_id FROM kt_team_members WHERE steamid = ?', [target]);
  if (inTeam && inTeam.team_id === t.id) throw new HttpError(409, 'They are already in your team.');
  const members = await membersOf(db, t.id);
  const [[pend]] = await db.query('SELECT COUNT(*) AS n FROM kt_team_invites WHERE team_id = ?', [t.id]);
  if (members.length + Number(pend.n) >= TEAM_MAX) throw new HttpError(409, `A team has at most ${TEAM_MAX} players (invites count too).`);
  await db.query('INSERT IGNORE INTO kt_team_invites (team_id, steamid, by_steam, created) VALUES (?, ?, ?, ?)', [t.id, target, me.steamid, now()]);
  return { ok: true };
}

export async function cancelInvite(db, me, body) {
  const t = await ownTeam(db, me);
  await db.query('DELETE FROM kt_team_invites WHERE team_id = ? AND steamid = ?', [t.id, String((body && body.steamid) || '')]);
  return { ok: true };
}

export async function answerInvite(db, me, teamId, accept) {
  const [[inv]] = await db.query('SELECT team_id FROM kt_team_invites WHERE team_id = ? AND steamid = ?', [Number(teamId), me.steamid]);
  if (!inv) throw new HttpError(404, 'That invite is gone.');
  if (!accept) {
    await db.query('DELETE FROM kt_team_invites WHERE team_id = ? AND steamid = ?', [inv.team_id, me.steamid]);
    return { ok: true };
  }
  if (await teamOf(db, me.steamid)) throw new HttpError(409, 'You are already in a team. Leave it first.');
  const members = await membersOf(db, inv.team_id);
  if (members.length >= TEAM_MAX) throw new HttpError(409, 'That team is full.');
  await db.query('INSERT INTO kt_team_members (steamid, team_id, joined) VALUES (?, ?, ?)', [me.steamid, inv.team_id, now()]);
  await db.query('DELETE FROM kt_team_invites WHERE steamid = ?', [me.steamid]);
  return { ok: true };
}

export async function leaveTeam(db, me) {
  const t = await teamOf(db, me.steamid);
  if (!t) throw new HttpError(404, 'You are not in a team.');
  if (await teamBusy(db, t.id)) throw new HttpError(409, 'Your team is signed up for a cash match. Withdraw it first.');
  await db.query('DELETE FROM kt_team_members WHERE steamid = ?', [me.steamid]);
  const rest = await membersOf(db, t.id);
  if (!rest.length) {
    await db.query('DELETE FROM kt_team_invites WHERE team_id = ?', [t.id]);
    await db.query('DELETE FROM kt_teams WHERE id = ?', [t.id]);
  } else if (t.owner === me.steamid) {
    await db.query('UPDATE kt_teams SET owner = ? WHERE id = ?', [rest[0].steamid, t.id]);
  }
  return { ok: true };
}

export async function kick(db, me, body) {
  const t = await ownTeam(db, me);
  const target = String((body && body.steamid) || '');
  if (target === me.steamid) throw new HttpError(400, 'Use Leave team to leave.');
  if (await teamBusy(db, t.id)) throw new HttpError(409, 'Your team is signed up for a cash match. Withdraw it first.');
  await db.query('DELETE FROM kt_team_members WHERE steamid = ? AND team_id = ?', [target, t.id]);
  return { ok: true };
}

// ---------------------------------------------------------------------------
// Prize matches: the steps
// ---------------------------------------------------------------------------

async function prizeMaps(db) {
  const custom = String((await getSetting(db, 'prize_maps')) || '').split(',').map((s) => s.trim()).filter((s) => /^[\w.\-]{1,64}$/.test(s));
  if (custom.length) return custom;
  const [rows] = await db.query('SELECT name, category FROM kt_maps');
  if (db.game === 'csgo') {
    // CS:GO: the queue's skill maps from the server, or the default CS:GO pool
    const skill = rows.filter((r) => r.category === 'skill').map((r) => r.name);
    return (skill.length ? skill : CSGO_DEFAULT_MAPS).slice(0, 6);
  }
  const names = rows.map((r) => r.name).filter((n) => !/1v1/i.test(n));
  const out = [];
  for (const want of DEFAULT_MAPS) {
    const hit = names.filter((n) => n.toLowerCase().replace(/_/g, '-').includes(want)).sort((a, b) => a.length - b.length)[0];
    if (hit) out.push(hit);
  }
  return out.length ? out : ['rayish_brick-world', 'rayish_ruins', 'rayish_sunset'];
}

async function save(db, p, fields) {
  const keys = Object.keys(fields);
  await db.query(`UPDATE kt_prize SET ${keys.map((k) => k + ' = ?').join(', ')}, updated = ? WHERE id = ?`, [...keys.map((k) => fields[k]), now(), p.id]);
  Object.assign(p, fields);
}

async function prizePlayers(db, id) {
  const [rows] = await db.query('SELECT * FROM kt_prize_players WHERE prize_id = ? ORDER BY slot, joined, steamid', [id]);
  return rows;
}

// Scramble: snake order by rating (A B B A A B B A A B), random among equal ratings.
async function splitFair(db, players) {
  const elos = await elosFor(db, players.map((p) => p.steamid));
  const order = shuffle(players).sort((a, b) => elos.get(b.steamid) - elos.get(a.steamid));
  const snake = [1, 2, 2, 1, 1, 2, 2, 1, 1, 2];
  return order.map((p, i) => ({ ...p, team: snake[i % snake.length] }));
}

async function toLobby(db, p) {
  let players = await prizePlayers(db, p.id);
  if (p.kind === 'scramble') {
    players = await splitFair(db, players.slice(0, 10));
    // placed one by one, alternating sides
    const a = players.filter((x) => x.team === 1), b = players.filter((x) => x.team === 2);
    players = [];
    for (let i = 0; i < Math.max(a.length, b.length); i++) { if (a[i]) players.push(a[i]); if (b[i]) players.push(b[i]); }
  } else {
    const a = players.filter((x) => x.team === 1), b = players.filter((x) => x.team === 2);
    players = [];
    for (let i = 0; i < Math.max(a.length, b.length); i++) { if (a[i]) players.push(a[i]); if (b[i]) players.push(b[i]); }
  }
  for (let i = 0; i < players.length; i++) {
    await db.query('UPDATE kt_prize_players SET team = ?, slot = ?, here = 0, lj = 0, left_game = 0 WHERE prize_id = ? AND steamid = ?',
      [players[i].team, i + 1, p.id, players[i].steamid]);
  }
  const maps = await prizeMaps(db);
  const map = maps[rand(maps.length)];
  const t = now();
  const span = Math.ceil(LOBBY_LEAD + players.length * LOBBY_STEP + LOBBY_SPIN + LOBBY_HOLD);
  await save(db, p, { state: 'lobby', lobby_at: t, deadline: t + span, map, maps: JSON.stringify(maps), winner: 0, t_team: 0, qmatch_id: 0 });
}

async function toServer(db, p) {
  const players = await prizePlayers(db, p.id);
  const capA = players.find((x) => x.team === 1), capB = players.find((x) => x.team === 2);
  const t = now();
  const [res] = await db.query(
    `INSERT INTO kt_qmatch (state, created, updated, deadline, cap_a, cap_b, first_pick, turn, pool, bans, map, t_team, note)
     VALUES ('server', ?, ?, ?, ?, ?, 1, 0, ?, '[]', ?, 1, ?)`,
    [t, t, t + SERVER_S, capA ? capA.steamid : '', capB ? capB.steamid : '', p.maps || '[]', p.map,
      (p.kind === 'cash' ? 'Cash match' : 'Scramble money match') + ' #' + p.id]);
  for (const x of players) {
    await db.query('INSERT INTO kt_qmatch_players (match_id, steamid, name, team, pick_no, captain) VALUES (?, ?, ?, ?, ?, ?)',
      [res.insertId, x.steamid, String(x.name || 'Player').slice(0, 64), x.team, x.slot, x === capA || x === capB ? 1 : 0]);
  }
  await save(db, p, { state: 'server', qmatch_id: res.insertId, deadline: t + SERVER_S });
}

async function finish(db, p) {
  const players = await prizePlayers(db, p.id);
  const won = players.filter((x) => x.team === p.winner && !x.left_game);
  if (won.length) {
    const share = Math.floor(p.prize_cents / won.length);
    for (const x of won) {
      await db.query('INSERT IGNORE INTO kt_prize_claims (prize_id, steamid, name, amount_cents) VALUES (?, ?, ?, ?)',
        [p.id, x.steamid, x.name, share]);
    }
  }
  if (p.kind === 'cash' && p.winner) {
    const win = p.winner === 1 ? p.team_a : p.team_b, lose = p.winner === 1 ? p.team_b : p.team_a;
    await db.query('UPDATE kt_teams SET wins = wins + 1, earned = earned + ? WHERE id = ?', [p.prize_cents, win]);
    await db.query('UPDATE kt_teams SET losses = losses + 1 WHERE id = ?', [lose]);
  }
  const label = !p.winner ? 'Draw' : p.kind === 'cash'
    ? `${((await teamCard(db, p.winner === 1 ? p.team_a : p.team_b)) || {}).name || 'Team'} won`
    : `Team ${p.winner === 1 ? 'A' : 'B'} won`;
  await save(db, p, { state: 'done', note: label });
}

// Nobody showed up in time / the mix was not started: who was missing gets a strike and
// is taken off; the match opens again for sign-ups.
async function reopenAfterNoShow(db, p, why) {
  const players = await prizePlayers(db, p.id);
  const missing = players.filter((x) => !x.here);
  for (const x of missing) {
    await addStrike(db, x.steamid, `did not join prize match #${p.id}`);
  }
  if (p.kind === 'scramble') {
    for (const x of missing) await db.query('DELETE FROM kt_prize_players WHERE prize_id = ? AND steamid = ?', [p.id, x.steamid]);
    await db.query('UPDATE kt_prize_players SET team = 0, slot = 0, here = 0 WHERE prize_id = ?', [p.id]);
  } else {
    const gone = new Set(missing.map((x) => x.team));
    for (const team of gone) await db.query('DELETE FROM kt_prize_players WHERE prize_id = ? AND team = ?', [p.id, team]);
    await save(db, p, { team_a: gone.has(1) ? 0 : p.team_a, team_b: gone.has(2) ? 0 : p.team_b });
    await db.query('UPDATE kt_prize_players SET here = 0 WHERE prize_id = ?', [p.id]);
  }
  const names = missing.map((x) => x.name).join(', ');
  await save(db, p, { state: 'open', qmatch_id: 0, map: '', lobby_at: 0, deadline: 0,
    note: (missing.length ? `Back to sign-ups: ${names} did not join in time.` : why).slice(0, 160) });
}

// Moves prize matches on. Runs under the queue lock (it may start a kt_qmatch).
export async function tick(db) {
  const t = now();
  const [list] = await db.query(`SELECT * FROM kt_prize WHERE state IN ('open', ${inList(ACTIVE)}) ORDER BY lobby_at, id`, ACTIVE);
  for (const p of list) {
    if (p.state === 'open') {
      const players = await prizePlayers(db, p.id);
      if (p.kind === 'scramble' ? players.length >= 10 : p.team_a && p.team_b) await toLobby(db, p);
    } else if (p.state === 'lobby') {
      if (t >= p.deadline) await save(db, p, { state: 'waiting' });
    }
    if (p.state === 'waiting') {
      const busy = await activeQMatch(db);
      const [[ahead]] = await db.query("SELECT id FROM kt_prize WHERE state IN ('server', 'playing') LIMIT 1");
      if (!busy && !ahead) await toServer(db, p);
    } else if (p.state === 'server' || p.state === 'playing') {
      const [[q]] = await db.query('SELECT state, t_team FROM kt_qmatch WHERE id = ?', [p.qmatch_id]);
      const qs = q ? q.state : 'canceled';
      if (qs === 'playing' && p.state !== 'playing') await save(db, p, { state: 'playing' });
      else if (qs === 'done') await finish(db, p);
      else if (qs === 'canceled') {
        if (p.state === 'server') await reopenAfterNoShow(db, p, 'The match was not started in time.');
        else await save(db, p, { state: 'canceled', note: 'The mix was stopped on the server.' });
      }
    }
  }
}

// The queue does not start a new mix while a prize match waits for the server.
export async function wantsServer(db) {
  const [[p]] = await db.query("SELECT id FROM kt_prize WHERE state IN ('lobby', 'waiting') LIMIT 1");
  return Boolean(p);
}

// ---------------------------------------------------------------------------
// What the site sees
// ---------------------------------------------------------------------------

function money(cents, cur) {
  const sym = { USD: '$', EUR: '€', GBP: '£', SEK: 'kr ' }[cur] || '';
  const v = (cents / 100).toFixed(cents % 100 ? 2 : 0);
  return cur === 'SEK' ? `${v} kr` : `${sym}${v}`;
}

async function teamCard(db, id) {
  if (!id) return null;
  const [[t]] = await db.query('SELECT id, name, tag, wins, losses FROM kt_teams WHERE id = ?', [id]);
  return t || { id, name: 'Team', tag: '', wins: 0, losses: 0 };
}

async function summary(db, p, me) {
  const [[c]] = await db.query('SELECT COUNT(*) AS n FROM kt_prize_players WHERE prize_id = ?', [p.id]);
  const [[mine]] = me ? await db.query('SELECT team FROM kt_prize_players WHERE prize_id = ? AND steamid = ?', [p.id, me.steamid]) : [[null]];
  return {
    id: p.id, kind: p.kind, title: p.title, state: p.state, prize: p.prize_cents, currency: p.currency,
    prizeText: money(p.prize_cents, p.currency), shareText: money(Math.floor(p.prize_cents / TEAM_SIZE), p.currency),
    count: Number(c.n), size: p.kind === 'scramble' ? 10 : 2,
    teamA: p.kind === 'cash' ? await teamCard(db, p.team_a) : null,
    teamB: p.kind === 'cash' ? await teamCard(db, p.team_b) : null,
    map: p.state === 'open' ? '' : p.map, winner: p.winner, created: p.created, updated: p.updated, note: p.note,
    joined: Boolean(mine),
    claims: ['done'].includes(p.state) ? await claimCount(db, p.id) : null
  };
}

async function claimCount(db, id) {
  const [[c]] = await db.query('SELECT COUNT(*) AS n, SUM(sent_at > 0) AS sent, SUM(paid_at > 0) AS paid FROM kt_prize_claims WHERE prize_id = ?', [id]);
  return { total: Number(c.n) || 0, sent: Number(c.sent) || 0, paid: Number(c.paid) || 0 };
}

export async function overview(db, me) {
  await withQueueLock(db, () => tick(db));
  const [list] = await db.query(
    `SELECT * FROM kt_prize WHERE state IN ('open', ${inList(ACTIVE)}) OR (state IN ('done', 'canceled') AND updated > ?)
      ORDER BY FIELD(state, 'playing', 'server', 'waiting', 'lobby', 'open', 'done', 'canceled'), id DESC LIMIT 40`, [...ACTIVE, now() - 7 * 86400]);
  const out = [];
  for (const p of list) out.push(await summary(db, p, me));
  const [claims] = me ? await db.query(
    `SELECT c.prize_id, c.amount_cents, c.paypal, c.sent_at, c.paid_at, p.currency, p.title FROM kt_prize_claims c
       JOIN kt_prize p ON p.id = c.prize_id WHERE c.steamid = ? ORDER BY c.prize_id DESC LIMIT 20`, [me.steamid]) : [[]];
  const ban = me ? await banOf(db, me.steamid) : null;
  const [[lj]] = me ? await db.query('SELECT best, best_pre, jumps FROM kt_lj WHERE steamid = ?', [me.steamid]) : [[null]];
  const [ljTop] = await db.query('SELECT steamid, name, best, best_pre FROM kt_lj WHERE best > 0 ORDER BY best DESC LIMIT 10');
  const team = me ? await teamOf(db, me.steamid) : null;
  return {
    admin: await isPrizeAdmin(db, me),
    ban: ban ? banText(ban) : '',
    matches: out,
    active: out.find((m) => m.joined && ACTIVE.includes(m.state)) || null,
    claims: claims.map((c) => ({ prizeId: c.prize_id, title: c.title, amount: money(c.amount_cents, c.currency), paypal: c.paypal, sent: Boolean(c.sent_at), paid: Boolean(c.paid_at) })),
    myTeam: team ? { id: team.id, name: team.name, tag: team.tag, owner: team.owner === (me && me.steamid) } : null,
    lj: lj ? { best: lj.best, pre: lj.best_pre, jumps: lj.jumps } : null,
    ljTop: ljTop.map((r) => ({ name: r.name, best: r.best, pre: r.best_pre })),
    now: now()
  };
}

export async function detail(db, me, id) {
  await withQueueLock(db, () => tick(db));
  const [[p]] = await db.query('SELECT * FROM kt_prize WHERE id = ?', [Number(id)]);
  if (!p) throw new HttpError(404, 'That match does not exist.');
  const players = await prizePlayers(db, p.id);
  const ppl = await people(db, players.map((x) => x.steamid));
  const elos = await elosFor(db, players.map((x) => x.steamid));
  const mine = me ? players.find((x) => x.steamid === me.steamid) : null;
  let q = null, online = new Set();
  if (p.qmatch_id) {
    [[q]] = await db.query('SELECT state, deadline, ready_a, ready_b, t_team, note FROM kt_qmatch WHERE id = ?', [p.qmatch_id]);
    const [live] = await db.query('SELECT steamid FROM kt_live_players WHERE updated > ?', [now() - 40]);
    online = new Set(live.map((r) => r.steamid));
  }
  const [[server]] = await db.query("SELECT value FROM kt_settings WHERE name = 'server_address'");
  const admin = await isPrizeAdmin(db, me);
  const [claims] = await db.query('SELECT steamid, name, amount_cents, paypal, sent_at, paid_at FROM kt_prize_claims WHERE prize_id = ? ORDER BY name', [p.id]);
  const myClaim = me ? claims.find((c) => c.steamid === me.steamid) : null;
  const team = me ? await teamOf(db, me.steamid) : null;
  const show = p.state !== 'open';
  return {
    ...(await summary(db, p, me)),
    lobbyAt: p.lobby_at, deadline: p.deadline, step: LOBBY_STEP, lead: LOBBY_LEAD, spin: LOBBY_SPIN,
    maps: parse(p.maps, []),
    server: show && ['server', 'playing'].includes(p.state) ? ((server && server.value) || (db.game === 'csgo' ? CSGO_SERVER : MIX_SERVER)) : '',
    tTeam: p.t_team || (q ? q.t_team : 0),
    qmatch: q ? { state: q.state, deadline: q.deadline, note: q.note, ready: (q.ready_a || 0) + (q.ready_b || 0) } : null,
    players: players.map((x) => ({
      ...(ppl.get(x.steamid) || { name: x.name }),
      team: show || p.kind === 'cash' ? x.team : 0,
      slot: x.slot, here: Boolean(x.here) || online.has(x.steamid), lj: x.lj, left: Boolean(x.left_game),
      elo: elos.get(x.steamid)
    })),
    mine: Boolean(mine), myTeam: mine ? mine.team : 0,
    canSignTeam: p.kind === 'cash' && p.state === 'open' && Boolean(team && team.owner === me.steamid),
    myTeamId: team ? team.id : 0,
    myClaim: myClaim ? { amount: money(myClaim.amount_cents, p.currency), paypal: myClaim.paypal, sent: Boolean(myClaim.sent_at), paid: Boolean(myClaim.paid_at) } : null,
    request: admin && claims.length ? requestView(p, claims, await teamCard(db, p.winner === 1 ? p.team_a : p.team_b)) : null,
    admin,
    now: now()
  };
}

function requestView(p, claims, team) {
  const total = money(p.prize_cents, p.currency);
  const share = claims.length ? money(claims[0].amount_cents, p.currency) : '';
  const head = p.kind === 'cash' && team ? `Team - ${team.name}` : `Scramble #${p.id} - Team ${p.winner === 1 ? 'A' : 'B'}`;
  const lines = claims.map((c) => `${c.name} - ${money(c.amount_cents, p.currency)} ${c.paypal || '(PayPal not sent yet)'}`);
  return {
    prizeId: p.id, title: p.title, head, total, share,
    text: [`${head} - Winnings: ${total}`, `Money Split: ${share}`, ...lines].join('\n'),
    claims: claims.map((c) => ({ steamid: c.steamid, name: c.name, amount: money(c.amount_cents, p.currency), paypal: c.paypal, sent: Boolean(c.sent_at), paid: Boolean(c.paid_at) })),
    allSent: claims.every((c) => c.sent_at), allPaid: claims.every((c) => c.paid_at)
  };
}

// Admin: every finished prize match with its payout request, newest first.
export async function requests(db, me) {
  if (!(await isPrizeAdmin(db, me))) throw new HttpError(403, 'Only admins can see prize requests.');
  const [list] = await db.query("SELECT * FROM kt_prize WHERE state = 'done' ORDER BY updated DESC LIMIT 50");
  const out = [];
  for (const p of list) {
    const [claims] = await db.query('SELECT steamid, name, amount_cents, paypal, sent_at, paid_at FROM kt_prize_claims WHERE prize_id = ? ORDER BY name', [p.id]);
    if (!claims.length) continue;
    out.push(requestView(p, claims, await teamCard(db, p.winner === 1 ? p.team_a : p.team_b)));
  }
  return { requests: out, open: out.filter((r) => !r.allPaid).length };
}

// ---------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------

export async function create(db, me, body) {
  if (!(await isPrizeAdmin(db, me))) throw new HttpError(403, 'Only admins can post prize matches.');
  const kind = body && body.kind === 'scramble' ? 'scramble' : 'cash';
  const amount = Number(String((body && body.prize) || '').replace(',', '.'));
  if (!Number.isFinite(amount) || amount <= 0 || amount > 100000) throw new HttpError(400, 'Set a prize.');
  const currency = ['USD', 'EUR', 'SEK', 'GBP'].includes(body && body.currency) ? body.currency : 'USD';
  const title = cleanName(body && body.title).slice(0, 64) || (kind === 'cash' ? 'Cash Match' : 'Scramble Money Match');
  const t = now();
  const [res] = await db.query('INSERT INTO kt_prize (kind, title, prize_cents, currency, state, created, updated, created_by) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
    [kind, title, Math.round(amount * 100), currency, 'open', t, t, me.steamid]);
  return { ok: true, id: res.insertId };
}

async function openPrize(db, id) {
  const [[p]] = await db.query('SELECT * FROM kt_prize WHERE id = ?', [Number(id)]);
  if (!p) throw new HttpError(404, 'That match does not exist.');
  return p;
}

async function inOtherPrize(db, steamid, exceptId) {
  const [[r]] = await db.query(
    `SELECT p.id FROM kt_prize_players x JOIN kt_prize p ON p.id = x.prize_id
      WHERE x.steamid = ? AND p.id <> ? AND p.state IN ('open', ${inList(ACTIVE)}) LIMIT 1`, [steamid, exceptId, ...ACTIVE]);
  return r ? r.id : 0;
}

export async function join(db, me, id) {
  return withQueueLock(db, async () => {
    const p = await openPrize(db, id);
    if (p.kind !== 'scramble') throw new HttpError(400, 'Cash matches are for teams: the team owner signs the team up.');
    if (p.state !== 'open') throw new HttpError(409, 'This match is not taking sign-ups any more.');
    const ban = await banOf(db, me.steamid);
    if (ban) throw new HttpError(403, banText(ban));
    if (await inOtherPrize(db, me.steamid, p.id)) throw new HttpError(409, 'You are already signed up for another prize match.');
    const [[c]] = await db.query('SELECT COUNT(*) AS n FROM kt_prize_players WHERE prize_id = ?', [p.id]);
    if (Number(c.n) >= 10) throw new HttpError(409, 'This scramble is full.');
    const ppl = await people(db, [me.steamid]);
    await db.query('INSERT IGNORE INTO kt_prize_players (prize_id, steamid, name, joined) VALUES (?, ?, ?, ?)',
      [p.id, me.steamid, ppl.get(me.steamid).name.slice(0, 64), now()]);
    await tick(db);
    return { ok: true };
  });
}

export async function leave(db, me, id) {
  return withQueueLock(db, async () => {
    const p = await openPrize(db, id);
    if (p.state !== 'open') throw new HttpError(409, 'The match has started - leaving now counts as leaving a prize match.');
    await db.query('DELETE FROM kt_prize_players WHERE prize_id = ? AND steamid = ?', [p.id, me.steamid]);
    return { ok: true };
  });
}

export async function signTeam(db, me, id, body) {
  return withQueueLock(db, async () => {
    const p = await openPrize(db, id);
    if (p.kind !== 'cash') throw new HttpError(400, 'Scrambles are for single players: press Join.');
    if (p.state !== 'open') throw new HttpError(409, 'This match is not taking sign-ups any more.');
    const t = await ownTeam(db, me);
    if (p.team_a === t.id || p.team_b === t.id) throw new HttpError(409, 'Your team is already signed up.');
    if (p.team_a && p.team_b) throw new HttpError(409, 'Both slots are taken.');
    const members = new Set((await membersOf(db, t.id)).map((m) => m.steamid));
    const picked = [...new Set(Array.isArray(body && body.players) ? body.players.map(String) : [])];
    if (picked.length !== TEAM_SIZE || !picked.every((s) => members.has(s))) {
      throw new HttpError(400, `Pick exactly ${TEAM_SIZE} players from your team.`);
    }
    for (const s of picked) {
      const ban = await banOf(db, s);
      const ppl = await people(db, [s]);
      if (ban) throw new HttpError(403, `${ppl.get(s).name} can't play prize matches right now (left one earlier).`);
      if (await inOtherPrize(db, s, p.id)) throw new HttpError(409, `${ppl.get(s).name} is already in another prize match.`);
    }
    const side = p.team_a ? 2 : 1;
    const ppl = await people(db, picked);
    for (const s of picked) {
      await db.query('INSERT INTO kt_prize_players (prize_id, steamid, name, team, team_id, joined) VALUES (?, ?, ?, ?, ?, ?)',
        [p.id, s, ppl.get(s).name.slice(0, 64), side, t.id, now()]);
    }
    await save(db, p, side === 1 ? { team_a: t.id } : { team_b: t.id });
    await tick(db);
    return { ok: true };
  });
}

export async function withdrawTeam(db, me, id) {
  return withQueueLock(db, async () => {
    const p = await openPrize(db, id);
    if (p.state !== 'open') throw new HttpError(409, 'The match has started.');
    const t = await ownTeam(db, me);
    const side = p.team_a === t.id ? 1 : p.team_b === t.id ? 2 : 0;
    if (!side) throw new HttpError(404, 'Your team is not signed up.');
    await db.query('DELETE FROM kt_prize_players WHERE prize_id = ? AND team = ?', [p.id, side]);
    await save(db, p, side === 1 ? { team_a: 0 } : { team_b: 0 });
    return { ok: true };
  });
}

export async function cancel(db, me, id) {
  if (!(await isPrizeAdmin(db, me))) throw new HttpError(403, 'Only admins can cancel prize matches.');
  return withQueueLock(db, async () => {
    const p = await openPrize(db, id);
    if (['done', 'canceled'].includes(p.state)) throw new HttpError(409, 'That match is already over.');
    if (p.qmatch_id) {
      await db.query("UPDATE kt_qmatch SET state = 'canceled', note = 'Prize match canceled by an admin', updated = ? WHERE id = ? AND state IN ('server', 'playing')", [now(), p.qmatch_id]);
    }
    await save(db, p, { state: 'canceled', note: 'Canceled by an admin.' });
    return { ok: true };
  });
}

export async function claim(db, me, id, body) {
  const p = await openPrize(db, id);
  const [[c]] = await db.query('SELECT * FROM kt_prize_claims WHERE prize_id = ? AND steamid = ?', [p.id, me.steamid]);
  if (!c) throw new HttpError(404, 'There is no prize for you in this match.');
  if (c.paid_at) throw new HttpError(409, 'This prize is already paid.');
  const paypal = String((body && body.paypal) || '').trim().slice(0, 120);
  if (!/^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]{2,}$/.test(paypal)) throw new HttpError(400, 'Enter the email address of your PayPal account.');
  await db.query('UPDATE kt_prize_claims SET paypal = ?, sent_at = ? WHERE prize_id = ? AND steamid = ?', [paypal, now(), p.id, me.steamid]);
  return { ok: true };
}

export async function markPaid(db, me, id, body) {
  if (!(await isPrizeAdmin(db, me))) throw new HttpError(403, 'Only admins can mark prizes as paid.');
  const p = await openPrize(db, id);
  const who = String((body && body.steamid) || '');
  const t = body && body.undo ? 0 : now();
  if (who) await db.query('UPDATE kt_prize_claims SET paid_at = ? WHERE prize_id = ? AND steamid = ?', [t, p.id, who]);
  else await db.query('UPDATE kt_prize_claims SET paid_at = ? WHERE prize_id = ?' + (t ? " AND paypal <> ''" : ''), [t, p.id]);
  return { ok: true };
}

// For the site's small check on every page: is one of my prize matches starting?
export async function mine(db, me) {
  await withQueueLock(db, () => tick(db)).catch(() => {});
  const [[r]] = await db.query(
    `SELECT p.id, p.state, p.kind, p.title FROM kt_prize_players x JOIN kt_prize p ON p.id = x.prize_id
      WHERE x.steamid = ? AND p.state IN (${inList(ACTIVE)}) ORDER BY p.id DESC LIMIT 1`, [me.steamid, ...ACTIVE]);
  const [[cl]] = await db.query("SELECT COUNT(*) AS n FROM kt_prize_claims WHERE steamid = ? AND paypal = '' AND paid_at = 0", [me.steamid]);
  const [[top]] = await db.query("SELECT prize_cents, currency FROM kt_prize WHERE state = 'open' ORDER BY prize_cents DESC LIMIT 1");
  const [[cnt]] = await db.query("SELECT COUNT(*) AS n FROM kt_prize WHERE state = 'open'");
  return { active: r ? { id: r.id, state: r.state, kind: r.kind, title: r.title } : null, unclaimed: Number(cl.n),
    open: Number(cnt.n), top: top ? money(top.prize_cents, top.currency) : '' };
}
