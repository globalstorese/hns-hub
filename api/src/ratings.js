// KAYTOS ranked: T Elo and CT Elo.
//
// Both start at 1000 and change after every mix, scored round by round:
//
//  T Elo  - each round as T: how long you survived, compared with what is normal
//           (main part), plus a small bonus for every CT you flashed.
//  CT Elo - each round as CT: how many of the Ts you killed, compared with what is normal.
//
// Each round gives a score S between 0 and 1 (0.5 = a normal round). It is
// compared with E, the expected score from your rating against the average
// rating of the other team (classic Elo: 0.5 against an equal team, higher
// against a weaker team). Your change for the mix is K x the average of (S - E)
// over the rounds you played on that side, so a normal mix moves you a few
// points and a great or terrible one about 10-20.
//
// "What is normal" is learned from all rated rounds so far (it starts at a
// sensible guess and adjusts as mixes are played), so it fits this server.
//
// Only 5v5 mixes count for T/CT Elo. 1v1 mixes have their own rating (1v1 Elo):
// classic Elo from wins and losses against the opponent's rating. Other sizes
// (4v4, 3v3, ...) are played and shown as usual but are unranked.
import { now, getSetting, setSetting } from './db.js';

export const START = 1000;
const K_T = 72;               // T Elo: points per mix for an established player
const K_T_NEW = 100;          // T Elo: first mixes, so new players settle faster
const K_CT = 40;              // CT Elo
const K_CT_NEW = 60;
const NEW_MATCHES = 5;
const FLASH_BONUS = 0.05;     // per CT flashed in a round
const FLASH_BONUS_MAX = 0.15; // per round
const MAX_T = 35;             // most T Elo can move in one mix
const MAX_CT = 25;            // most CT Elo can move in one mix
// Bump this when the rules change: every mix is then rated again from 1000.
const RULES_VERSION = '3';
const MIN_ROUND_LEN = 30;     // seconds; protects against very short mixes
const SETTLE = 20;            // seconds a mix's uploaded rows must stay unchanged before rating
const PRIOR_T = 0.5;          // starting guess: a normal T survives half the round
const PRIOR_CT = 0.15;        // starting guess: a normal CT kills 15% of the Ts in a round
const PRIOR_WEIGHT = 50;      // how many rounds the guesses count for before real data takes over

const K_DUEL = 32;           // 1v1 Elo: points at stake per 1v1 mix (win vs equal = +16)
const K_DUEL_NEW = 48;       // first NEW_MATCHES 1v1 mixes
const RANKED_SIZE = 5;       // T/CT Elo: only 5v5

const expected = (rating, opponent) => 1 / (1 + Math.pow(10, (opponent - rating) / 400));
const clamp = (x, lo, hi) => Math.min(hi, Math.max(lo, x));
const avg = (xs) => xs.reduce((a, b) => a + b, 0) / xs.length;

async function baselines(db) {
  const [ts, tn, cs, cn] = await Promise.all(
    ['rank_t_sum', 'rank_t_n', 'rank_ct_sum', 'rank_ct_n'].map((k) => getSetting(db, k))
  );
  const tSum = Number(ts) || 0, tN = Number(tn) || 0, cSum = Number(cs) || 0, cN = Number(cn) || 0;
  return {
    t: (tSum + PRIOR_T * PRIOR_WEIGHT) / (tN + PRIOR_WEIGHT),
    ct: (cSum + PRIOR_CT * PRIOR_WEIGHT) / (cN + PRIOR_WEIGHT),
    raw: { tSum, tN, cSum, cN }
  };
}

// Rates one mix inside a transaction. Returns true when it was rated here.
async function rateMatch(db, matchId) {
  await db.beginTransaction();
  try {
    // Claim the mix; a second request working at the same time gets 0 rows and stops.
    const [claim] = await db.query(
      'UPDATE kt_rated_matches SET rated_at = ? WHERE match_id = ? AND rated_at = 0',
      [now(), matchId]
    );
    if (!claim.affectedRows) {
      await db.rollback();
      return false;
    }

    const [rows] = await db.query(
      'SELECT round_no, steamid, side, surv, kills, blinded FROM kt_round_stats WHERE match_id = ? ORDER BY round_no',
      [matchId]
    );
    const players = [...new Set(rows.map((r) => r.steamid).filter((id) => !/^UNKNOWN_/.test(id)))];
    const rounds = new Map();
    for (const r of rows) {
      if (/^UNKNOWN_/.test(r.steamid)) continue;
      if (!rounds.has(r.round_no)) rounds.set(r.round_no, { t: [], ct: [] });
      (r.side === 1 ? rounds.get(r.round_no).t : rounds.get(r.round_no).ct).push(r);
    }
    const mode = mixMode(rounds);
    await db.query('REPLACE INTO kt_match_mode (match_id, mode) VALUES (?, ?)', [matchId, mode]);
    if (!players.length || rounds.size < 2) {
      await db.commit();
      return true; // nothing to rate (empty or one-round mix)
    }
    if (mode === '1v1') {
      await rateDuel(db, matchId, rows);
      await db.commit();
      return true;
    }
    if (mode !== RANKED_SIZE + 'v' + RANKED_SIZE) {
      await db.commit();
      return true; // other sizes are unranked
    }

    const [cur] = await db.query(
      `SELECT * FROM kt_ratings WHERE steamid IN (${players.map(() => '?').join(',')})`,
      players
    );
    const R = new Map(players.map((id) => [id, { t_elo: START, ct_elo: START, t_matches: 0, ct_matches: 0, t_peak: START, ct_peak: START }]));
    for (const c of cur) R.set(c.steamid, c);

    const base = await baselines(db);
    // Round length: the longest T survival in this mix (someone usually survives a full round).
    const roundLen = Math.max(MIN_ROUND_LEN, ...rows.filter((r) => r.side === 1).map((r) => r.surv));

    // "Normal" for this mix: the average T survival and CT kill share of the
    // players in it (so gains and losses roughly balance), leaning on the
    // server's history when the mix itself has little data.
    let mixT = 0, mixTn = 0, mixC = 0, mixCn = 0;
    for (const { t, ct } of rounds.values()) {
      if (!t.length || !ct.length) continue;
      for (const p of t) { mixT += clamp(p.surv / roundLen, 0, 1); mixTn++; }
      for (const p of ct) { mixC += clamp((p.kills || 0) / t.length, 0, 1); mixCn++; }
    }
    const bT = Math.max(0.05, (mixT + base.t * 10) / (mixTn + 10));
    const bCT = Math.max(0.02, (mixC + base.ct * 10) / (mixCn + 10));

    const acc = new Map(players.map((id) => [id, { t: 0, tn: 0, ct: 0, cn: 0 }]));
    let tSum = 0, tN = 0, cSum = 0, cN = 0;

    for (const { t, ct } of rounds.values()) {
      if (!t.length || !ct.length) continue;
      const ctAvg = avg(ct.map((p) => R.get(p.steamid).ct_elo));
      const tAvg = avg(t.map((p) => R.get(p.steamid).t_elo));

      for (const p of t) {
        const frac = clamp(p.surv / roundLen, 0, 1);
        const flash = Math.min(FLASH_BONUS_MAX, FLASH_BONUS * (p.blinded || 0));
        const S = Math.min(1 + FLASH_BONUS_MAX, clamp(frac / (2 * bT), 0, 1) + flash);
        const E = expected(R.get(p.steamid).t_elo, ctAvg);
        const a = acc.get(p.steamid);
        a.t += S - E;
        a.tn++;
        tSum += frac;
        tN++;
      }
      for (const p of ct) {
        const share = clamp((p.kills || 0) / t.length, 0, 1);
        const S = clamp(share / (2 * bCT), 0, 1);
        const E = expected(R.get(p.steamid).ct_elo, tAvg);
        const a = acc.get(p.steamid);
        a.ct += S - E;
        a.cn++;
        cSum += share;
        cN++;
      }
    }

    const t0 = now();
    for (const id of players) {
      const a = acc.get(id);
      if (!a.tn && !a.cn) continue;
      const r = { ...R.get(id) };
      const before = { t: r.t_elo, ct: r.ct_elo };
      if (a.tn) {
        const k = r.t_matches < NEW_MATCHES ? K_T_NEW : K_T;
        r.t_elo = Math.max(100, r.t_elo + clamp(Math.round((k * a.t) / a.tn), -MAX_T, MAX_T));
        r.t_matches++;
        r.t_peak = Math.max(r.t_peak, r.t_elo);
      }
      if (a.cn) {
        const k = r.ct_matches < NEW_MATCHES ? K_CT_NEW : K_CT;
        r.ct_elo = Math.max(100, r.ct_elo + clamp(Math.round((k * a.ct) / a.cn), -MAX_CT, MAX_CT));
        r.ct_matches++;
        r.ct_peak = Math.max(r.ct_peak, r.ct_elo);
      }
      await db.query(
        `INSERT INTO kt_ratings (steamid, t_elo, ct_elo, t_matches, ct_matches, t_peak, ct_peak, updated)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE t_elo = VALUES(t_elo), ct_elo = VALUES(ct_elo), t_matches = VALUES(t_matches),
           ct_matches = VALUES(ct_matches), t_peak = VALUES(t_peak), ct_peak = VALUES(ct_peak), updated = VALUES(updated)`,
        [id, r.t_elo, r.ct_elo, r.t_matches, r.ct_matches, r.t_peak, r.ct_peak, t0]
      );
      await db.query(
        `REPLACE INTO kt_rating_changes (match_id, steamid, t_before, t_after, t_rounds, ct_before, ct_after, ct_rounds)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        [matchId, id, before.t, r.t_elo, a.tn, before.ct, r.ct_elo, a.cn]
      );
    }

    // Learn what "normal" is on this server.
    await setSetting(db, 'rank_t_sum', String(base.raw.tSum + tSum));
    await setSetting(db, 'rank_t_n', String(base.raw.tN + tN));
    await setSetting(db, 'rank_ct_sum', String(base.raw.cSum + cSum));
    await setSetting(db, 'rank_ct_n', String(base.raw.cN + cN));

    await db.commit();
    return true;
  } catch (err) {
    await db.rollback().catch(() => {});
    throw err;
  }
}

// Mix size from the rounds: the most common number of players per side
// (so a sub or a short disconnect does not change it). '5v5', '1v1', '4v4', ...
function mostCommon(xs) {
  const n = new Map();
  for (const x of xs) n.set(x, (n.get(x) || 0) + 1);
  let best = 0, cnt = -1;
  for (const [x, c] of n) if (c > cnt || (c === cnt && x > best)) { best = x; cnt = c; }
  return best;
}
export function mixMode(rounds) {
  const rs = [...rounds.values()].filter((r) => r.t.length || r.ct.length);
  if (!rs.length) return '';
  return mostCommon(rs.map((r) => r.t.length)) + 'v' + mostCommon(rs.map((r) => r.ct.length));
}

// 1v1: the winner of the mix gains, the loser loses (Elo against each other's rating).
async function rateDuel(db, matchId, rows) {
  const [[m]] = await db.query('SELECT winner, result FROM kt_matches WHERE id = ?', [matchId]);
  if (!m || (m.winner !== 1 && m.winner !== 2) || (m.result && m.result !== 'finished')) return;
  const [mp] = await db.query('SELECT steamid, team FROM kt_match_players WHERE match_id = ?', [matchId]);
  // the player of each team who played the most rounds
  const played = new Map();
  for (const r of rows) played.set(r.steamid, (played.get(r.steamid) || 0) + 1);
  const pick = (teamNo) => mp.filter((p) => p.team === teamNo && !/^UNKNOWN_/.test(p.steamid))
    .sort((a, b) => (played.get(b.steamid) || 0) - (played.get(a.steamid) || 0))[0];
  const a = pick(1), b = pick(2);
  if (!a || !b) return;
  const ids = [a.steamid, b.steamid];
  const [cur] = await db.query('SELECT * FROM kt_duel_ratings WHERE steamid IN (?, ?)', ids);
  const R = new Map(ids.map((id) => [id, { elo: START, wins: 0, losses: 0, peak: START, streak: 0 }]));
  for (const c of cur) R.set(c.steamid, c);
  const ra = R.get(a.steamid), rb = R.get(b.steamid);
  const t0 = now();
  for (const [me, op, won] of [[a.steamid, b.steamid, m.winner === 1], [b.steamid, a.steamid, m.winner === 2]]) {
    const r = { ...R.get(me) };
    const before = r.elo;
    const games = r.wins + r.losses;
    const k = games < NEW_MATCHES ? K_DUEL_NEW : K_DUEL;
    const opp = me === a.steamid ? rb.elo : ra.elo;
    let d = Math.round(k * ((won ? 1 : 0) - expected(before, opp)));
    if (won && d < 1) d = 1;
    if (!won && d > -1) d = -1;
    r.elo = Math.max(100, before + d);
    if (won) { r.wins++; r.streak = r.streak > 0 ? r.streak + 1 : 1; } else { r.losses++; r.streak = r.streak < 0 ? r.streak - 1 : -1; }
    r.peak = Math.max(r.peak, r.elo);
    await db.query(
      `INSERT INTO kt_duel_ratings (steamid, elo, wins, losses, peak, streak, updated) VALUES (?, ?, ?, ?, ?, ?, ?)
       ON DUPLICATE KEY UPDATE elo = VALUES(elo), wins = VALUES(wins), losses = VALUES(losses), peak = VALUES(peak),
         streak = VALUES(streak), updated = VALUES(updated)`,
      [me, r.elo, r.wins, r.losses, r.peak, r.streak, t0]
    );
    await db.query(
      'REPLACE INTO kt_duel_changes (match_id, steamid, opponent, won, before_elo, after_elo) VALUES (?, ?, ?, ?, ?, ?)',
      [matchId, me, op, won ? 1 : 0, before, r.elo]
    );
  }
}

// Rates finished mixes that are not rated yet, oldest first. Called before the
// public pages answer, so ratings are always up to date without a timer.
// A mix is only rated after its uploaded rows have stayed the same for SETTLE
// seconds; a newer mix is never rated before an older one.
export async function processPending(db, limit = 10) {
  if ((await getSetting(db, 'rank_rules')) !== RULES_VERSION) {
    await resetRatings(db);
    await setSetting(db, 'rank_rules', RULES_VERSION);
  }
  const [todo] = await db.query(
    `SELECT m.id, rm.seen_rows, rm.seen_at,
            (SELECT COUNT(*) FROM kt_round_stats s WHERE s.match_id = m.id) AS n
       FROM kt_matches m LEFT JOIN kt_rated_matches rm ON rm.match_id = m.id
      WHERE rm.match_id IS NULL OR rm.rated_at = 0
      ORDER BY m.started, m.id LIMIT ?`,
    [limit]
  );
  const t = now();
  let blocked = false; // once one mix is not ready, later ones wait for it
  for (const m of todo) {
    const n = Number(m.n);
    if (m.seen_at == null) {
      await db.query('INSERT IGNORE INTO kt_rated_matches (match_id, seen_rows, seen_at) VALUES (?, ?, ?)', [m.id, n, t]);
      blocked = true;
    } else if (Number(m.seen_rows) !== n) {
      await db.query('UPDATE kt_rated_matches SET seen_rows = ?, seen_at = ? WHERE match_id = ? AND rated_at = 0', [n, t, m.id]);
      blocked = true;
    } else if (blocked || t - m.seen_at < SETTLE) {
      blocked = true;
    } else {
      await rateMatch(db, m.id);
    }
  }
}

// Owner tool: forget all ratings so every mix is rated again from the start.
export async function resetRatings(db) {
  await db.query('DELETE FROM kt_ratings');
  await db.query('DELETE FROM kt_rating_changes');
  await db.query('DELETE FROM kt_rated_matches');
  await db.query('DELETE FROM kt_match_mode');
  await db.query('DELETE FROM kt_duel_ratings');
  await db.query('DELETE FROM kt_duel_changes');
  await db.query("DELETE FROM kt_settings WHERE name IN ('rank_t_sum','rank_t_n','rank_ct_sum','rank_ct_n')");
}

const side = (elo, matches, peak) => ({ rating: elo, matches, peak });

// Leaderboard for one side ('t' or 'ct').
export async function leaderboard(db, which) {
  const col = which === 'ct' ? 'ct' : 't';
  const [rows] = await db.query(
    `SELECT r.steamid, p.name, r.${col}_elo AS elo, r.${col}_matches AS matches, r.${col}_peak AS peak,
            (SELECT CAST(c.${col}_after AS SIGNED) - CAST(c.${col}_before AS SIGNED)
               FROM kt_rating_changes c JOIN kt_matches m ON m.id = c.match_id
              WHERE c.steamid = r.steamid AND c.${col}_rounds > 0
              ORDER BY m.started DESC LIMIT 1) AS last
       FROM kt_ratings r JOIN kt_players p ON p.steamid = r.steamid
      WHERE r.${col}_matches > 0
      ORDER BY r.${col}_elo DESC, r.${col}_matches DESC LIMIT 100`
  );
  return rows;
}

// One player's ranked info, for the profile page.
export async function playerRanked(db, steamid) {
  const [[r]] = await db.query('SELECT * FROM kt_ratings WHERE steamid = ?', [steamid]);
  const out = {
    t: side(START, 0, START),
    ct: side(START, 0, START),
    history: []
  };
  if (!r) return out;
  const [[pos]] = await db.query(
    `SELECT (SELECT COUNT(*) FROM kt_ratings x WHERE x.t_matches > 0 AND x.t_elo > ?) + 1 AS t,
            (SELECT COUNT(*) FROM kt_ratings x WHERE x.ct_matches > 0 AND x.ct_elo > ?) + 1 AS ct`,
    [r.t_elo, r.ct_elo]
  );
  out.t = { ...side(r.t_elo, r.t_matches, r.t_peak), rank: r.t_matches ? Number(pos.t) : null };
  out.ct = { ...side(r.ct_elo, r.ct_matches, r.ct_peak), rank: r.ct_matches ? Number(pos.ct) : null };
  const [hist] = await db.query(
    `SELECT c.*, m.started, m.map FROM kt_rating_changes c JOIN kt_matches m ON m.id = c.match_id
      WHERE c.steamid = ? ORDER BY m.started DESC LIMIT 15`,
    [steamid]
  );
  out.history = hist.map(change);
  return out;
}

function change(c) {
  return {
    matchId: String(c.match_id),
    date: c.started ? new Date(c.started * 1000).toISOString() : undefined,
    map: c.map,
    t: c.t_rounds ? { before: c.t_before, after: c.t_after, rounds: c.t_rounds } : null,
    ct: c.ct_rounds ? { before: c.ct_before, after: c.ct_after, rounds: c.ct_rounds } : null
  };
}

// Rating changes of every player in one mix (null while the mix is not rated yet).
export async function matchRanked(db, matchId) {
  const [[done]] = await db.query('SELECT rated_at FROM kt_rated_matches WHERE match_id = ?', [matchId]);
  if (!done || !done.rated_at) return { pending: true, mode: null, changes: [], duel: [] };
  const [[mm]] = await db.query('SELECT mode FROM kt_match_mode WHERE match_id = ?', [matchId]);
  const [rows] = await db.query('SELECT * FROM kt_rating_changes WHERE match_id = ?', [matchId]);
  const [duel] = await db.query('SELECT * FROM kt_duel_changes WHERE match_id = ?', [matchId]);
  return {
    pending: false,
    mode: mm ? mm.mode : null,
    changes: rows.map((c) => ({ id: c.steamid, ...change(c) })),
    duel: duel.map((c) => ({ id: c.steamid, opponent: c.opponent, won: !!c.won, before: c.before_elo, after: c.after_elo }))
  };
}

// 1v1 leaderboard (everyone with at least one rated 1v1 mix).
export async function duelLeaderboard(db) {
  const [rows] = await db.query(
    `SELECT r.*, p.name,
            (SELECT CAST(c.after_elo AS SIGNED) - CAST(c.before_elo AS SIGNED)
               FROM kt_duel_changes c JOIN kt_matches m ON m.id = c.match_id
              WHERE c.steamid = r.steamid ORDER BY m.started DESC LIMIT 1) AS last
       FROM kt_duel_ratings r JOIN kt_players p ON p.steamid = r.steamid
      WHERE r.wins + r.losses > 0
      ORDER BY r.elo DESC, r.wins DESC LIMIT 100`
  );
  return rows;
}

// One player's 1v1 rating and recent 1v1 results, for the profile page.
export async function playerDuel(db, steamid) {
  const [[r]] = await db.query('SELECT * FROM kt_duel_ratings WHERE steamid = ?', [steamid]);
  if (!r || !(r.wins + r.losses)) return { rating: START, wins: 0, losses: 0, matches: 0, peak: START, streak: 0, rank: null, history: [] };
  const [[pos]] = await db.query('SELECT COUNT(*) + 1 AS n FROM kt_duel_ratings WHERE wins + losses > 0 AND elo > ?', [r.elo]);
  const [hist] = await db.query(
    `SELECT c.*, m.started, m.map, p.name AS opp_name FROM kt_duel_changes c
       JOIN kt_matches m ON m.id = c.match_id LEFT JOIN kt_players p ON p.steamid = c.opponent
      WHERE c.steamid = ? ORDER BY m.started DESC LIMIT 15`,
    [steamid]
  );
  return {
    rating: r.elo, wins: r.wins, losses: r.losses, matches: r.wins + r.losses, peak: r.peak, streak: r.streak,
    rank: Number(pos.n),
    history: hist.map((c) => ({
      matchId: String(c.match_id), date: c.started ? new Date(c.started * 1000).toISOString() : undefined, map: c.map,
      opponent: { id: c.opponent, name: c.opp_name || c.opponent }, won: !!c.won, before: c.before_elo, after: c.after_elo
    }))
  };
}
