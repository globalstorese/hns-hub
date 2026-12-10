'use strict';

// Sample data so the app can be used before the server and database exist.
// Every screen reads through the same five functions at the bottom; the real
// database source will implement the same five, returning the same shapes.

const ROUND_TIME = 150; // seconds (2.5 min), a full survive

const ROSTER = [
  ['Nordic.ghost', 'STEAM_0:1:48213377'],
  ['Svart', 'STEAM_0:0:10442981'],
  ['Krummel', 'STEAM_0:1:77120554'],
  ['meow^', 'STEAM_0:0:3301867'],
  ['lowgrav', 'STEAM_0:1:65520912'],
  ['Fjord', 'STEAM_0:0:91827364'],
  ['vexa', 'STEAM_0:1:22918840'],
  ['Kex', 'STEAM_0:0:58812209'],
  ['tobbe', 'STEAM_0:1:40019283'],
  ['jumpkid', 'STEAM_0:0:73300154'],
  ['Åsa', 'STEAM_0:1:11220897'],
  ['bhopbjörn', 'STEAM_0:0:66218004'],
  ['Zeta', 'STEAM_0:1:30447712'],
  ['pinne', 'STEAM_0:0:84412093']
];

const MAPS = ['hns_piranesi_classic', 'rayish_brick-world', 'hns_monkeys01', 'hns_piranesi_boost'];

// Deterministic random numbers so the sample looks the same every launch.
let seed = 20261209;
function rnd() {
  seed = (seed * 1664525 + 1013904223) % 4294967296;
  return seed / 4294967296;
}

function steamToId(steam) {
  return steam.replace(/[^0-9]/g, '');
}

const players = ROSTER.map(([name, steam], i) => ({
  id: steamToId(steam),
  name,
  steam,
  // Skill nudges results so profiles differ.
  skill: 1.15 - i * 0.035
}));

function blankStats() {
  return { surv: 0, k: 0, d: 0, a: 0, st: 0, dmg: 0, fall: 0, fl: 0, own: 0 };
}

function playRound(tt, ct) {
  const stats = {};
  let dead = 0;
  let best = 0;
  for (const p of tt) {
    const x = blankStats();
    x.surv = Math.min(ROUND_TIME, Math.round((15 + rnd() * 150) * p.skill));
    if (x.surv < ROUND_TIME) dead++;
    best = Math.max(best, x.surv);
    x.fall = rnd() < 0.5 ? 0 : Math.round(rnd() * 55);
    x.fl = rnd() < 0.6 ? Math.round(rnd() * 60) / 10 : 0;
    x.own = rnd() < 0.08 ? 1 : 0;
    stats[p.id] = { side: 'TT', ...x };
  }
  for (const p of ct) {
    stats[p.id] = { side: 'CT', ...blankStats() };
  }
  for (let i = 0; i < dead; i++) {
    // Better players get more of the kills.
    const weights = ct.map((p) => p.skill * p.skill);
    let pick = rnd() * weights.reduce((s, w) => s + w, 0);
    let killer = ct[0];
    for (let j = 0; j < ct.length; j++) {
      pick -= weights[j];
      if (pick <= 0) { killer = ct[j]; break; }
    }
    const s = stats[killer.id];
    s.k++; s.st++; s.dmg += 100;
    if (rnd() < 0.25) {
      const helper = ct[Math.floor(rnd() * ct.length)];
      if (helper.id !== killer.id) {
        stats[helper.id].a++; stats[helper.id].st++; stats[helper.id].dmg += 45;
      }
    }
  }
  for (const p of ct) {
    const x = stats[p.id];
    x.d = rnd() < 0.5 ? (rnd() < 0.3 ? 2 : 1) : 0;
    x.fall = rnd() < 0.4 ? 0 : Math.round(rnd() * 40);
    x.own = rnd() < 0.06 ? 1 : 0;
  }
  return { stats, best };
}

function buildMatches() {
  const list = [];
  // Newest first: Dec 9 18:40, then going back in time.
  let when = Date.UTC(2026, 11, 9, 17, 40); // 18:40 Stockholm
  for (let m = 0; m < 14; m++) {
    const pool = [...players].sort(() => rnd() - 0.5).slice(0, 10);
    const teamA = pool.slice(0, 5);
    const teamB = pool.slice(5, 10);
    const roundsCount = rnd() < 0.5 ? 14 : 12;
    const time = { A: 0, B: 0 };
    const rounds = [];
    for (let r = 1; r <= roundsCount; r++) {
      const tt = r % 2 ? 'A' : 'B';
      const { stats, best } = playRound(tt === 'A' ? teamA : teamB, tt === 'A' ? teamB : teamA);
      time[tt] += best;
      rounds.push({ tt, a: time.A, b: time.B, stats });
    }
    const id = String(1000 + 14 - m);
    list.push({
      id,
      date: new Date(when).toISOString(),
      map: MAPS[Math.floor(rnd() * MAPS.length)],
      rules: 'MR',
      result: 'finished',
      teams: { A: teamA.map((p) => p.id), B: teamB.map((p) => p.id) },
      rounds,
      scoreA: time.A,
      scoreB: time.B,
      winner: time.A === time.B ? null : (time.A > time.B ? 'A' : 'B')
    });
    when -= (m % 3 === 2 ? 22 : 0.75) * 3600 * 1000;
  }
  return list;
}

const MATCHES = buildMatches();
const BY_ID = new Map(players.map((p) => [p.id, p]));

// Online right now (sample): the 10 players of the newest mix plus one spectator.
const LIVE = (() => {
  const m = MATCHES[0];
  return {
    map: 'hns_piranesi_classic',
    players: 11,
    maxPlayers: 20,
    mix: { round: 6, rounds: 14, rules: 'MR', scoreA: 312, scoreB: 290 },
    online: [
      ...m.teams.A.map((id) => ({ id, name: BY_ID.get(id).name, team: 'A' })),
      ...m.teams.B.map((id) => ({ id, name: BY_ID.get(id).name, team: 'B' })),
      { id: players[13].id, name: players[13].name, team: null }
    ]
  };
})();

function teamOf(match, id) {
  if (match.teams.A.includes(id)) return 'A';
  if (match.teams.B.includes(id)) return 'B';
  return null;
}

function summary(match) {
  return {
    id: match.id,
    date: match.date,
    map: match.map,
    rules: match.rules,
    rounds: match.rounds.length,
    size: match.teams.A.length + ' vs ' + match.teams.B.length,
    scoreA: match.scoreA,
    scoreB: match.scoreB,
    winner: match.winner,
    result: match.result
  };
}

// Aggregate one player's numbers over every mix they played.
function profile(id) {
  const p = BY_ID.get(id);
  if (!p) return null;
  const agg = { ...blankStats(), ttRounds: 0, fullRounds: 0, bestSurv: 0 };
  let mixes = 0, wins = 0;
  const recent = [];
  let first = null, last = null;
  for (const m of MATCHES) {
    const team = teamOf(m, id);
    if (!team) continue;
    mixes++;
    const won = m.winner === team;
    if (won) wins++;
    const mine = { ...blankStats(), ttRounds: 0 };
    for (const r of m.rounds) {
      const s = r.stats[id];
      if (!s) continue;
      for (const k of Object.keys(blankStats())) mine[k] += s[k];
      if (s.side === 'TT') {
        mine.ttRounds++;
        agg.bestSurv = Math.max(agg.bestSurv, s.surv);
        if (s.surv >= ROUND_TIME) agg.fullRounds++;
      }
    }
    for (const k of Object.keys(blankStats())) agg[k] += mine[k];
    agg.ttRounds += mine.ttRounds;
    recent.push({
      matchId: m.id, date: m.date, map: m.map, won,
      avgSurv: mine.ttRounds ? mine.surv / mine.ttRounds : 0,
      kills: mine.k, deaths: mine.d, stabs: mine.st
    });
    first = m.date; // MATCHES are newest first
    if (!last) last = m.date;
  }
  const online = LIVE.online.some((o) => o.id === id);
  return {
    id: p.id,
    name: p.name,
    steam: p.steam,
    online,
    firstSeen: first,
    lastSeen: online ? 'now' : last,
    mixes,
    wins,
    losses: mixes - wins,
    winRate: mixes ? wins / mixes : 0,
    avgSurv: agg.ttRounds ? agg.surv / agg.ttRounds : 0,
    kills: agg.k,
    deaths: agg.d,
    kd: agg.d ? agg.k / agg.d : agg.k,
    stabsPerMix: mixes ? agg.st / mixes : 0,
    flashPerMix: mixes ? agg.fl / mixes : 0,
    ownages: agg.own,
    bestSurv: agg.bestSurv,
    fullRounds: agg.fullRounds,
    recent
  };
}

// --------------------------------------------------------------------------
// Ranked (same idea as the KAYTOS service: T Elo from survival per round,
// CT Elo from kills per round, both start at 1000)
// --------------------------------------------------------------------------

const RANKED = (() => {
  const R = new Map(players.map((p) => [p.id, { t: 1000, ct: 1000, tm: 0, cm: 0, tp: 1000, cp: 1000 }]));
  const changes = new Map();
  const history = new Map(players.map((p) => [p.id, []]));
  const exp = (a, b) => 1 / (1 + Math.pow(10, (b - a) / 400));
  const clamp = (x, lo, hi) => Math.min(hi, Math.max(lo, x));
  for (const m of [...MATCHES].reverse()) { // oldest first
    const acc = new Map();
    const add = (id) => { if (!acc.has(id)) acc.set(id, { t: 0, tn: 0, ct: 0, cn: 0 }); return acc.get(id); };
    for (const r of m.rounds) {
      const tt = m.teams[r.tt];
      const ct = m.teams[r.tt === 'A' ? 'B' : 'A'];
      const ctAvg = ct.reduce((x, id) => x + R.get(id).ct, 0) / ct.length;
      const tAvg = tt.reduce((x, id) => x + R.get(id).t, 0) / tt.length;
      for (const id of tt) {
        const S = clamp((r.stats[id].surv / ROUND_TIME) / 1.0, 0, 1) + (r.stats[id].fl > 0 ? 0.05 : 0);
        const a = add(id); a.t += S - exp(R.get(id).t, ctAvg); a.tn++;
      }
      for (const id of ct) {
        const S = clamp((r.stats[id].k / tt.length) / 0.3, 0, 1);
        const a = add(id); a.ct += S - exp(R.get(id).ct, tAvg); a.cn++;
      }
    }
    const list = [];
    for (const [id, a] of acc) {
      const r = R.get(id);
      const before = { t: r.t, ct: r.ct };
      if (a.tn) { r.t += clamp(Math.round(((r.tm < 5 ? 60 : 40) * a.t) / a.tn), -25, 25); r.tm++; r.tp = Math.max(r.tp, r.t); }
      if (a.cn) { r.ct += clamp(Math.round(((r.cm < 5 ? 60 : 40) * a.ct) / a.cn), -25, 25); r.cm++; r.cp = Math.max(r.cp, r.ct); }
      const c = {
        matchId: m.id, date: m.date, map: m.map,
        t: a.tn ? { before: before.t, after: r.t, rounds: a.tn } : null,
        ct: a.cn ? { before: before.ct, after: r.ct, rounds: a.cn } : null
      };
      list.push({ id, ...c });
      history.get(id).unshift(c);
    }
    changes.set(m.id, list);
  }
  return { R, changes, history };
})();

function rankedBoard(side) {
  const key = side === 'ct' ? 'ct' : 't';
  const rows = players
    .map((p) => ({ p, r: RANKED.R.get(p.id), h: RANKED.history.get(p.id) }))
    .filter((x) => (key === 'ct' ? x.r.cm : x.r.tm) > 0)
    .sort((a, b) => b.r[key] - a.r[key]);
  return {
    side: key,
    players: rows.map((x, i) => {
      const lastC = x.h.find((c) => c[key]);
      return {
        rank: i + 1, id: x.p.id, name: x.p.name, avatar: null,
        rating: x.r[key], matches: key === 'ct' ? x.r.cm : x.r.tm, peak: key === 'ct' ? x.r.cp : x.r.tp,
        last: lastC ? lastC[key].after - lastC[key].before : null
      };
    })
  };
}

function rankedFor(id) {
  const r = RANKED.R.get(id);
  if (!r) return null;
  const pos = (key, n) => (n ? rankedBoard(key).players.findIndex((x) => x.id === id) + 1 : null);
  return {
    t: { rating: r.t, matches: r.tm, peak: r.tp, rank: pos('t', r.tm) },
    ct: { rating: r.ct, matches: r.cm, peak: r.cp, rank: pos('ct', r.cm) },
    history: RANKED.history.get(id).slice(0, 15)
  };
}

// --------------------------------------------------------------------------
// Live mix (sample): a pretend mix that plays out in real time, 15 s freeze
// time + 150 s rounds, so the live view on Home can be seen without a server.
// --------------------------------------------------------------------------

function live() {
  const A = LIVE.online.filter((p) => p.team === 'A');
  const B = LIVE.online.filter((p) => p.team === 'B');
  const cycle = 165;
  const nowS = Date.now() / 1000;
  const roundNo = 5 + (Math.floor(nowS / cycle) % 8);
  const inRound = nowS % cycle;
  const phase = inRound < 15 ? 'freeze' : 'running';
  const elapsed = Math.max(0, inRound - 15);
  const ttTeam = roundNo % 2 ? 'A' : 'B';
  const T = ttTeam === 'A' ? A : B;
  const CT = ttTeam === 'A' ? B : A;
  // Each T dies at a set moment in this round (or survives); a CT gets the kill.
  const hash = (str) => [...str].reduce((h, c) => (h * 31 + c.charCodeAt(0)) >>> 0, roundNo * 7919);
  const deaths = T.map((p, i) => {
    const h = hash(p.id);
    const at = h % 3 === 0 ? Infinity : 20 + (h % 120);
    return { p, at, killer: CT[(h >>> 3) % CT.length], fall: h % 7 === 0 };
  });
  const events = [{ id: 1, kind: 'round_start', round: roundNo, elapsed: 0, actor: null, target: null, detail: '' }];
  const kills = new Map();
  for (const d of deaths.filter((x) => x.at <= elapsed).sort((a, b) => a.at - b.at)) {
    if (d.fall) {
      events.push({ id: events.length + 1, kind: 'fall', round: roundNo, elapsed: d.at, actor: null, target: { id: d.p.id, name: d.p.name, team: ttTeam }, detail: '' });
    } else {
      kills.set(d.killer.id, (kills.get(d.killer.id) || 0) + 1);
      events.push({ id: events.length + 1, kind: 'kill', round: roundNo, elapsed: d.at,
        actor: { id: d.killer.id, name: d.killer.name, team: ttTeam === 'A' ? 'B' : 'A' },
        target: { id: d.p.id, name: d.p.name, team: ttTeam }, detail: '' });
    }
  }
  const base = (p) => {
    const h = hash(p.id + 'x');
    return { kills: 3 + (h % 9), deaths: 1 + (h % 5), total: 420 + (h % 500) };
  };
  const players = [
    ...deaths.map(({ p, at }) => {
      const b = base(p);
      const alive = phase === 'freeze' || at > elapsed;
      const surv = phase === 'freeze' ? 0 : Math.min(elapsed, at);
      return { id: p.id, name: p.name, avatar: null, team: ttTeam, side: 'T', alive, kills: b.kills,
        deaths: b.deaths + (alive ? 0 : 1), roundKills: 0, surv, totalSurv: b.total + surv };
    }),
    ...CT.map((p) => {
      const b = base(p);
      const rk = kills.get(p.id) || 0;
      return { id: p.id, name: p.name, avatar: null, team: ttTeam === 'A' ? 'B' : 'A', side: 'CT', alive: true,
        kills: b.kills + rk, deaths: b.deaths, roundKills: rk, surv: 0, totalSurv: b.total };
    })
  ];
  return {
    active: true,
    map: LIVE.map,
    rules: 'MR',
    rounds: 14,
    scoreA: LIVE.mix.scoreA,
    scoreB: LIVE.mix.scoreB,
    round: { no: roundNo, phase, elapsed, roundTime: 150, age: 0, tt: ttTeam },
    players,
    events: events.reverse()
  };
}

// --------------------------------------------------------------------------
// The five functions every data source provides
// --------------------------------------------------------------------------

function home() {
  const ranked = players.map((p) => profile(p.id)).filter((p) => p && p.mixes >= 3)
    .sort((a, b) => b.avgSurv - a.avgSurv).slice(0, 5);
  return {
    sample: true,
    live: LIVE,
    recent: MATCHES.slice(0, 5).map(summary),
    top: ranked.map((p) => ({ id: p.id, name: p.name, winRate: p.winRate, avgSurv: p.avgSurv }))
  };
}

function matches() {
  return MATCHES.map(summary);
}

function match(id) {
  const m = MATCHES.find((x) => x.id === id);
  if (!m) return null;
  const roster = [...m.teams.A, ...m.teams.B].map((pid) => ({ id: pid, name: BY_ID.get(pid).name, team: teamOf(m, pid) }));
  return {
    ...summary(m),
    players: roster,
    rounds: m.rounds.map((r) => ({
      tt: r.tt,
      scoreA: r.a,
      scoreB: r.b,
      stats: Object.entries(r.stats).map(([pid, s]) => ({ id: pid, ...s }))
    })),
    ranked: { pending: false, changes: RANKED.changes.get(m.id) || [] }
  };
}

function playersList(query) {
  const q = query.trim().toLowerCase();
  return players
    .filter((p) => !q || p.name.toLowerCase().includes(q) || p.steam.toLowerCase().includes(q))
    .map((p) => profile(p.id))
    .filter(Boolean)
    .sort((a, b) => b.mixes - a.mixes || b.winRate - a.winRate)
    .map(({ recent, ...rest }) => rest);
}

function player(id) {
  const p = profile(id);
  return p ? { ...p, ranked: rankedFor(id) } : p;
}

function ranked(side) {
  return rankedBoard(side);
}

module.exports = { home, matches, match, players: playersList, player, ranked, live };
