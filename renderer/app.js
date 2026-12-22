'use strict';

/* global hns */

const view = document.getElementById('view');
const sideStatus = document.getElementById('side-status');

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function esc(value) {
  return String(value == null ? '' : value)
    .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
}

function mmss(seconds) {
  const s = Math.max(0, Math.round(seconds || 0));
  return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
}

function score(rules, seconds) {
  return rules === 'Duel' ? String(Math.round(seconds)) : mmss(seconds);
}

const monthFmt = new Intl.DateTimeFormat('en', { month: 'short' });
const dayFmt = new Intl.DateTimeFormat(undefined, { year: 'numeric', month: 'short', day: 'numeric' });

// "Dec 9 18:40" in the viewer's own time zone.
function when(iso) {
  if (!iso) return '';
  const d = new Date(iso);
  return monthFmt.format(d) + ' ' + d.getDate() + ' ' + String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0');
}

function pct(x) {
  return Math.round((x || 0) * 100) + '%';
}

const AVATAR_COLORS = ['#2ae4f8', '#f8308a', '#9b7bff', '#5fe3c4', '#ffd166'];
// Steam picture when we have one, otherwise a coloured letter tile.
// The letter sits underneath, so a picture that fails to load just disappears.
const PIC_OK = /^https:\/\/(([a-z0-9-]+\.)*steamstatic\.com|steamcdn-a\.akamaihd\.net)\/[\w./-]+\.(jpg|jpeg|png)$/i;
// A Steam picture that can't load (some networks block Steam) leaves the letter badge underneath.
document.addEventListener('error', (e) => {
  const t = e.target;
  if (t && t.tagName === 'IMG' && t.closest && t.closest('.avatar')) t.remove();
}, true);

function avatar(name, size, url) {
  const letters = Array.from(String(name)).filter((c) => /\p{L}|\p{N}/u.test(c));
  const initial = (letters[0] || '?').toUpperCase();
  const color = AVATAR_COLORS[Array.from(String(name)).length % AVATAR_COLORS.length];
  const cls = size === true || size === 'big' ? ' big' : size === 'sm' ? ' sm' : '';
  let img = '';
  if (url && PIC_OK.test(url)) {
    // Steam serves 184px (_full), 64px (_medium) and 32px versions of each picture.
    const src = cls === ' big' ? url : url.replace(/_full\.(jpg|jpeg|png)$/i, '_medium.$1');
    img = `<img src="${esc(src)}" alt="" loading="lazy" referrerpolicy="no-referrer" draggable="false">`;
  }
  return `<span class="avatar${cls}" style="background:${color}" aria-hidden="true">${esc(initial)}${img}</span>`;
}
// A picture that cannot load is removed, which shows the letter again.
document.addEventListener('error', (e) => {
  const el = e.target;
  if (el && el.tagName === 'IMG' && el.parentElement && el.parentElement.classList.contains('avatar')) el.remove();
}, true);

// ---- Ranked ----------------------------------------------------------------
// Rank tiers. Everyone starts at 1000 (Silver). A rating counts after 3 mixes on that side.
const TIERS = [
  { min: 1300, name: 'Master', color: '#ff7aa8' },
  { min: 1200, name: 'Diamond', color: '#7fd6ff' },
  { min: 1125, name: 'Platinum', color: '#5fe3c4' },
  { min: 1050, name: 'Gold', color: '#ffd166' },
  { min: 975, name: 'Silver', color: '#c9d1dc' },
  { min: 900, name: 'Bronze', color: '#e0a272' },
  { min: -Infinity, name: 'Iron', color: '#8d939c' }
];
const PLACEMENT = 3;
const tierOf = (rating) => TIERS.find((t) => rating >= t.min);
function tierBadge(rating, matches) {
  if (matches < PLACEMENT) return `<span class="tier placing">Placing ${esc(matches)}/${PLACEMENT}</span>`;
  const t = tierOf(rating);
  return `<span class="tier" style="--tc:${t.color}"><i></i>${esc(t.name)}</span>`;
}
function delta(n) {
  if (n == null) return '<span class="delta flat">–</span>';
  const cls = n > 0 ? 'up' : n < 0 ? 'down' : 'flat';
  const txt = n > 0 ? '+' + n : n < 0 ? '−' + Math.abs(n) : '±0';
  return `<span class="delta ${cls}">${txt}</span>`;
}
// "1033 +4" for one side of a rating change, or a dash if the side was not played.
function changeCell(c) {
  if (!c) return '<span class="muted">–</span>';
  return `<span class="chg"><span class="num">${esc(c.after)}</span>${delta(c.after - c.before)}</span>`;
}

const ICON_BACK = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M15 18l-6-6 6-6"/></svg>';
const ICON_SEARCH = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="11" r="7"/><path d="M20 20l-4-4"/></svg>';
const ICON_EXT = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M14 4h6v6M20 4l-9 9M18 14v5a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V7a1 1 0 0 1 1-1h5"/></svg>';

function steam64(steam) {
  const m = /^STEAM_[0-5]:([01]):(\d+)$/.exec(steam || '');
  if (!m) return null;
  return (76561197960265728n + BigInt(m[2]) * 2n + BigInt(m[1])).toString();
}

function winnerBadge(winner, result) {
  if (result && result !== 'finished') return '<span class="badge n">Not finished</span>';
  if (winner === 'A') return '<span class="badge a">Won A</span>';
  if (winner === 'B') return '<span class="badge b">Won B</span>';
  return '<span class="badge n">Draw</span>';
}

function scoreLine(m) {
  return `<span class="num"><span class="ta">A ${esc(score(m.rules, m.scoreA))}</span> <span style="color:var(--faint)">–</span> <span class="tb">${esc(score(m.rules, m.scoreB))} B</span></span>`;
}

let config = { server: '', api: '' };
let appVersion = '';
let lastLive = null;     // direct server query (player count, map)
let lastService = null;  // live state reported by the KAYTOS service
let serverAddr = '';

// ---------------------------------------------------------------------------
// Live server (sidebar + home card)
// ---------------------------------------------------------------------------

async function refreshLive() {
  serverAddr = await hns.serverAddress();
  lastLive = serverAddr ? await hns.queryServer() : null;
  renderSideStatus();
  return lastLive;
}

function renderSideStatus() {
  const svc = lastService;
  if (game === 'tj') {
    const l = lastTj && lastTj.live;
    sideStatus.innerHTML = l
      ? `<div style="display:flex;align-items:center;gap:8px;font-weight:600"><span class="dot"></span>${esc(l.players)} / ${esc(l.maxPlayers)} online</div><div class="small ellipsis">Trick Jump · ${esc(l.map)}</div>`
      : `<div style="display:flex;align-items:center;gap:8px;font-weight:600"><span class="dot off"></span>Trick Jump</div><div class="small">Server not reporting</div>`;
    return;
  }
  if (GAMES[game] && GAMES[game].soon) {
    sideStatus.innerHTML = `<div style="display:flex;align-items:center;gap:8px;font-weight:600"><span class="dot grey"></span>CS:GO server</div>
      <div class="small">Coming soon</div>`;
    return;
  }
  if (svc) {
    sideStatus.innerHTML = `<div style="display:flex;align-items:center;gap:8px;font-weight:600"><span class="dot"></span>${esc(svc.players)} / ${esc(svc.maxPlayers)} online</div>
      <div class="small ellipsis">${esc(svc.map)}</div>`;
  } else if (!serverAddr) {
    sideStatus.innerHTML = `<div style="display:flex;align-items:center;gap:8px;font-weight:600"><span class="dot grey"></span>No server set</div>
      <a class="small" href="#/settings" style="color:var(--a-text)">Add it in Settings</a>`;
  } else if (lastLive && lastLive.ok) {
    sideStatus.innerHTML = `<div style="display:flex;align-items:center;gap:8px;font-weight:600"><span class="dot"></span>${esc(lastLive.players)} / ${esc(lastLive.maxPlayers)} online</div>
      <div class="small ellipsis">${esc(lastLive.map)}</div>`;
  } else {
    sideStatus.innerHTML = `<div style="display:flex;align-items:center;gap:8px;font-weight:600"><span class="dot off"></span>Server offline</div>
      <div class="small ellipsis">${esc(serverAddr)}</div>`;
  }
}

// ---------------------------------------------------------------------------
// Games: CS 1.6 (live) and CS:GO (coming soon). The chosen game is remembered.
const GAMES = {
  cs16: { key: 'cs16', name: 'HNS Matches', group: 'CS 1.6', short: 'HNS Matches', tile: '1.6', soon: false, home: '#/home' },
  tj: { key: 'tj', name: 'Trick Jump', group: 'CS 1.6', short: 'Trick Jump', tile: 'TJ', soon: false, home: '#/tj-home' },
  csgo: { key: 'csgo', name: 'Counter-Strike: Global Offensive', group: 'CS:GO', short: 'CS:GO', tile: 'GO', soon: true, home: '#/home' }
};
// Game icons (own drawings in the CS style; the tile colour says which game it is).
const GAME_ICONS = {
  // HNS: frost grenade and the seeker's knife, crossed.
  cs16: '<svg viewBox="0 0 48 48" aria-hidden="true"> <g class="gi-soft"><circle cx="15" cy="17" r="8.5"/><path d="M11 9.5l-2-3.5h8l-1.5 3.5"/></g> <path d="M15 11.5v11M9.5 17h11M11.2 13.2l7.6 7.6M18.8 13.2l-7.6 7.6" class="gi-thin"/> <circle cx="21" cy="6.5" r="2.6" class="gi-thin"/> <path class="gi-fill" d="M19.6 27.6 36.4 8.6c2.4-2.7 6.4-4 7.4-3s-.4 5-3 7.4L22.4 30.4z"/> <path d="M24.6 25.6 39.6 9.6" class="gi-cut"/> <path class="gi-fill" d="M16.2 26.4l2.6-2.6 7.6 7.6-2.6 2.6z"/> <path d="M19.4 31.4 8.6 42.2" class="gi-grip"/> <path d="M15.2 33.4l2.4 2.4M12.6 36l2.4 2.4" class="gi-cut"/> <circle class="gi-fill" cx="7.4" cy="43.4" r="2.6"/> </svg>',
  // Trick Jump: a player mid-jump over a gap between two ledges.
  tj: '<svg viewBox="0 0 48 48" aria-hidden="true"> <path d="M7 35C12 14 30 6 42 27" class="gi-dash"/> <path class="gi-soft" d="M1 38h13v9H1zM34 32h13v15H34z"/> <path d="M1 38h13M34 32h13"/> <circle class="gi-fill" cx="27.5" cy="9" r="3.6"/> <path class="gi-body" d="M26 14.5 22 23.5M25.6 16l6.8-3.4M24.8 16.6l-6.4 2.2M22 23.5l7 2.8-2.6 5.4M22 23.5l-6.2 3.6 2.6 5"/> </svg>',
  // CS:GO: a split reticle.
  csgo: '<svg viewBox="0 0 48 48" aria-hidden="true"> <path d="M24 6a18 18 0 0 1 18 18M24 42A18 18 0 0 1 6 24" /> <path d="M42 24a18 18 0 0 1-18 18M6 24A18 18 0 0 1 24 6" class="gi-thin"/> <circle cx="24" cy="24" r="9" class="gi-thin"/> <path d="M24 2v10M24 36v10M2 24h10M36 24h10"/> <path d="M11.3 11.3l3 3M36.7 11.3l-3 3M11.3 36.7l3-3M36.7 36.7l-3-3" class="gi-thin"/> <circle class="gi-fill" cx="24" cy="24" r="2.4"/> </svg>'
};
function gameIcon(key) {
  return GAME_ICONS[key] || '';
}

// Pages that belong to one section; opening one switches to that section.
const TJ_PAGES = ['tj-home', 'tj', 'tj-live', 'tj-create', 'trick', 'replay', 'tj-leaders', 'tj-ranked', 'inventory'];

// Trick creator: every signed-in player sees the menu link; TAdmins also see how many tricks
// players have asked for (checked once per sign-in, and again after deciding on one)
let creatorFor, creatorCheck = Promise.resolve(null);
function checkCreator(force) {
  const acc = typeof play !== 'undefined' && play && play.account;
  const key = acc ? acc.steam64 || acc.steamid || acc.name : null;
  if (key === creatorFor && !force) return creatorCheck;
  creatorFor = key;
  creatorCheck = (async () => {
    let info = null;
    if (acc && hns.account && hns.account.call) {
      try { info = await hns.account.call('GET', '/tjcreate'); } catch { info = null; }
    }
    const link = document.getElementById('nav-tjcreate');
    if (link) {
      link.hidden = !acc;
      const badge = link.querySelector('.nav-badge');
      const n = info && info.admin ? info.pending : 0;
      if (badge) { badge.textContent = n; badge.hidden = !n; }
    }
    return info;
  })();
  return creatorCheck;
}
const HNS_PAGES = ['play', 'home', 'mix-live', 'matches', 'match', 'ranked', 'duel', 'cash', 'prize', 'teams'];
let lastTj = null; // latest Trick Jump overview (sidebar status)
function savedGame() {
  try { return GAMES[localStorage.getItem('kt_game')] ? localStorage.getItem('kt_game') : null; } catch { return null; }
}
let game = savedGame() || 'cs16';
function setGame(key) {
  game = GAMES[key] ? key : 'cs16';
  try { localStorage.setItem('kt_game', game); } catch { /* not saved, still works this session */ }
  renderGameSwitch();
  renderSideStatus();
  const navAdmin = document.getElementById('nav-admin');
  if (navAdmin) navAdmin.href = game === 'tj' ? '#/admin/tj' : '#/admin';
}
const gameSwitch = document.getElementById('game-switch');
function renderGameSwitch() {
  const g = GAMES[game];
  gameSwitch.innerHTML = `
    <div class="gs-pill" role="group" aria-label="Game">
      <a href="#" class="gs-opt${g.key === 'cs16' ? ' on' : ''}" data-game="cs16" title="HNS Matches"${g.key === 'cs16' ? ' aria-current="true"' : ''}>HNS</a>
      <a href="#" class="gs-opt${g.key === 'tj' ? ' on' : ''}" data-game="tj" title="Trick Jump"${g.key === 'tj' ? ' aria-current="true"' : ''}>TJ</a>
      <a href="#/games" class="gs-more${g.soon ? ' on' : ''}" title="All games" aria-label="All games"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="5" cy="12" r="1.3"/><circle cx="12" cy="12" r="1.3"/><circle cx="19" cy="12" r="1.3"/></svg></a>
    </div>`;
  document.body.classList.toggle('game-soon', !!g.soon);
  document.body.classList.toggle('sec-tj', g.key === 'tj');
}

async function screenGames() {
  let info = null, tj = null;
  try { info = await hns.home(); } catch { /* the card still works without numbers */ }
  try { tj = await hns.tj(); lastTj = tj; } catch { /* same */ }
  const tjLive = tj && tj.live;
  const tjLine = tjLive ? `${esc(tjLive.players)} / ${esc(tjLive.maxPlayers)} online · ${esc(tjLive.map)}` : 'Trick Jump server not reporting';
  const live = info && info.live;
  const online = live ? `${esc(live.players)} / ${esc(live.maxPlayers)} online · ${esc(live.map)}` : 'Server status unavailable';
  const card = (g, body, status) => `
    <button class="card game-card ${g.key}${game === g.key ? ' current' : ''}" type="button" data-game="${g.key}">
      <span class="game-art"><span class="game-tile big ${g.key}" aria-hidden="true">${gameIcon(g.key)}</span></span>
      <span class="game-body">
        <span class="game-group">${esc(g.group)}</span>
        <span class="game-row"><span class="game-title">${esc(g.name)}</span>${status}</span>
        <span class="game-text">${body}</span>
        <span class="game-open">${g.soon ? 'Take a look' : 'Open'} <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6l6 6-6 6"/></svg></span>
      </span>
    </button>`;
  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>Choose where to go</h1><div class="sub">HNS Matches and Trick Jump on CS 1.6, and CS:GO soon. You can switch any time from the top of the menu.</div></div></div>
    <section class="games" aria-label="Games">
      ${card(GAMES.cs16, `Hide'n'Seek mixes, match history, 5v5 and 1v1 ranked and the live mix view.<br><span class="muted">${online}</span>`, '<span class="pill on"><span class="dot"></span>Live</span>')}
      ${card(GAMES.tj, `Tricks in tiers 1-9, records, top 10 per trick and the Trick Jump leaderboard.<br><span class="muted">${tjLine}</span>`, tjLive ? '<span class="pill on"><span class="dot"></span>Live</span>' : '')}
      ${card(GAMES.csgo, 'The KAYTOS CS:GO server is on its way. Matches, players, ranked and live mixes will work the same as on CS 1.6.', '<span class="pill soon">Coming soon</span>')}
    </section>`;
}

const SOON_PAGES = {
  play: ['Play', 'Queue for CS:GO mixes with captains, picks and map bans.'],
  home: ['Active', 'Live mixes, who is on the server and the latest results.'],
  matches: ['Matches', 'Every CS:GO mix with round-by-round stats.'],
  players: ['Players', 'Profiles, win rates and stats for every CS:GO player.'],
  ranked: ['5v5 Ranked', 'T Elo and CT Elo from CS:GO 5v5 mixes.'],
  duel: ['1v1 Ranked', 'A 1v1 leaderboard from CS:GO 1v1 wins and losses.'],
  tj: ['Trick Jump', 'Tricks by tier, records and top 10s from a CS:GO Trick Jump server.'],
  admin: ['Admin', 'Server control for the CS:GO server.']
};
function screenComingSoon(page) {
  const [title, what] = SOON_PAGES[page] || SOON_PAGES.home;
  const list = Object.values(SOON_PAGES).filter(([t]) => t !== 'Admin').map(([t, d]) => `
    <div class="soon-item"><span class="soon-dot"></span><span><span class="how-h">${esc(t)}</span><span class="how-t" style="display:block">${esc(d)}</span></span></div>`).join('');
  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>${esc(title)}</h1><div class="sub">CS:GO</div></div></div>
    <section class="card soon-card" aria-label="Coming soon">
      <span class="game-tile big csgo" aria-hidden="true">${gameIcon('csgo')}</span>
      <span class="pill soon">Coming soon</span>
      <h2>CS:GO is coming to KAYTOS</h2>
      <p class="muted">${esc(what)} We're setting up the CS:GO server now. Everything you know from CS 1.6 will be here too.</p>
      <div class="soon-list">${list}</div>
      <div class="actions"><button class="btn primary" type="button" data-game="cs16">Back to HNS Matches</button><a class="btn ghost" href="#/games">All games</a></div>
    </section>`;
}

// the small play button inside a Top 10 row (the row itself links to the player)
document.addEventListener('click', (e) => {
  const w = e.target.closest && e.target.closest('.tj-watch');
  if (!w) return;
  e.preventDefault(); e.stopPropagation();
  location.hash = w.dataset.href;
}, true);

document.addEventListener('click', (e) => {
  const g = e.target.closest('[data-game]');
  if (!g) return;
  e.preventDefault();
  setGame(g.dataset.game);
  const home = game === 'cs16' && play.account ? '#/play' : GAMES[game].home;
  if (location.hash === home) route(); else location.hash = home;
});

// ---------------------------------------------------------------------------
// Screens
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// Live mix on Home: both sides this round with ticking survival timers, and a
// kill feed. Polls the service every 2.5 s; the clock is counted up locally in
// between, so timers tick every second without asking the server each time.
// ---------------------------------------------------------------------------

const LM_POLL_MS = 2500;
const lm = { poll: null, tick: null, data: null, fetchedAt: 0, clock: 0, clockRound: -1, seenEvent: 0, busy: false };

function stopLiveMix() {
  clearInterval(lm.poll);
  clearInterval(lm.tick);
  lm.poll = lm.tick = null;
  lm.data = null;
}

const ICONS_FEED = {
  kill: '<svg viewBox="0 0 24 24"><path d="M14.5 3.5l6 6L9 21l-6-6z"/><path d="M3 21l3-3"/></svg>',
  fall: '<svg viewBox="0 0 24 24"><path d="M12 4v14M6 12l6 6 6-6"/></svg>',
  died: '<svg viewBox="0 0 24 24"><circle cx="12" cy="10" r="7"/><path d="M9 21v-4M15 21v-4M9.5 10h.01M14.5 10h.01"/></svg>',
  round_start: '<svg viewBox="0 0 24 24"><path d="M7 4l12 8-12 8z"/></svg>',
  round_end: '<svg viewBox="0 0 24 24"><rect x="6" y="6" width="12" height="12" rx="2"/></svg>',
  mix_start: '<svg viewBox="0 0 24 24"><path d="M5 21V4h11l-2 4 2 4H5"/></svg>',
  mix_end: '<svg viewBox="0 0 24 24"><path d="M8 21h8M12 17v4M7 4h10v5a5 5 0 0 1-10 0z"/></svg>'
};

// The round clock right now: the last value from the server plus the time since.
function lmClock() {
  const d = lm.data;
  if (!d) return 0;
  const r = d.round;
  let e = r.elapsed;
  if (r.phase === 'running') {
    e = r.elapsed + r.age + (Date.now() - lm.fetchedAt) / 1000;
    if (r.roundTime) e = Math.min(e, r.roundTime);
    if (lm.clockRound === r.no) e = Math.max(e, lm.clock); // never jump backwards
  }
  lm.clock = e;
  lm.clockRound = r.no;
  return e;
}

function lmSurv(p, clock) {
  if (p.side !== 'T' || !lm.data) return 0;
  const phase = lm.data.round.phase;
  if (phase === 'freeze') return 0;
  if (p.alive && phase === 'running') return Math.max(p.surv, clock);
  return p.surv;
}

const lmName = (who) => (who ? `<span class="${who.team === 'A' ? 'ta' : who.team === 'B' ? 'tb' : ''}">${esc(who.name)}</span>` : '');

function lmFeedText(e) {
  switch (e.kind) {
    case 'kill': return `${lmName(e.actor)} killed ${lmName(e.target)}`;
    case 'fall': return `${lmName(e.target)} fell to their death`;
    case 'died': return `${lmName(e.target)} died`;
    case 'round_start': return `Round ${esc(e.round)} started`;
    case 'round_end': return `Round ${esc(e.round)} over${e.detail ? ' · ' + esc(e.detail) : ''}`;
    case 'mix_start': return 'Mix started';
    case 'mix_end': return `Mix over${e.detail ? ' · ' + esc(e.detail) : ''}`;
    default: return esc(e.kind);
  }
}

function lmRender() {
  const box = document.getElementById('livemix');
  const d = lm.data;
  if (!box || !d) return;
  const r = d.round;
  const clock = lmClock();
  const T = d.players.filter((p) => p.side === 'T');
  const CT = d.players.filter((p) => p.side === 'CT');
  const teamOfSide = (side) => (side === 'T' ? r.tt : r.tt === 'A' ? 'B' : 'A');
  const sideHead = (title, side, list) => {
    const team = teamOfSide(side);
    const alive = list.filter((p) => p.alive).length;
    return `<div class="lm-side-head ${team === 'A' ? 'ta-col' : 'tb-col'}">
      <span class="roster-dot"></span><span class="lm-side-title">${title}</span>
      <span class="lm-team">Team ${esc(team || '?')}</span>
      <span class="lm-count">${side === 'T' ? `${alive} / ${list.length} alive` : `${list.length} seeking`}</span></div>`;
  };

  const tRows = T.sort((a, b) => Number(b.alive) - Number(a.alive) || lmSurv(b, clock) - lmSurv(a, clock)).map((p) => {
    const s = lmSurv(p, clock);
    const total = p.totalSurv - p.surv + s;
    return `
      <a class="lm-row${p.alive ? '' : ' dead'}" href="#/player/${encodeURIComponent(p.id)}" data-pid="${esc(p.id)}">
        ${avatar(p.name, 'sm', p.avatar)}
        <span class="lm-who"><span class="ellipsis lm-name">${esc(p.name)}</span>
          <span class="lm-sub">Total <b data-total>${esc(mmss(total))}</b> · K/D ${esc(p.kills)} / ${esc(p.deaths)}</span></span>
        <span class="lm-state">${p.alive ? '<i class="lm-alive"></i>Alive' : 'Dead'}</span>
        <span class="lm-big num" data-surv>${esc(mmss(s))}</span>
      </a>`;
  }).join('');

  const ctRows = CT.sort((a, b) => b.roundKills - a.roundKills || b.kills - a.kills).map((p) => `
      <a class="lm-row" href="#/player/${encodeURIComponent(p.id)}">
        ${avatar(p.name, 'sm', p.avatar)}
        <span class="lm-who"><span class="ellipsis lm-name">${esc(p.name)}</span>
          <span class="lm-sub${p.roundKills ? ' hot' : ''}">${p.roundKills ? `${esc(p.roundKills)} ${p.roundKills === 1 ? 'kill' : 'kills'} this round` : 'No kills this round'}</span></span>
        <span class="lm-state muted">K / D</span>
        <span class="lm-big num">${esc(p.kills)} / ${esc(p.deaths)}</span>
      </a>`).join('');

  const newest = d.events.length ? d.events[0].id : 0;
  const feed = d.events.map((e) => `
      <div class="feed-item k-${esc(e.kind)}${e.id > lm.seenEvent && lm.seenEvent ? ' fresh' : ''}">
        <span class="feed-ico">${ICONS_FEED[e.kind] || ''}</span>
        <span class="feed-txt">${lmFeedText(e)}</span>
        <span class="feed-time">R${esc(e.round)}${e.kind === 'round_start' || e.kind === 'mix_start' ? '' : ' · ' + esc(mmss(e.elapsed))}</span>
      </div>`).join('');
  lm.seenEvent = Math.max(lm.seenEvent, newest);

  const phaseText = r.phase === 'freeze' ? 'Freeze time' : r.phase === 'over' ? 'Round over' : 'Live';
  const pctDone = r.roundTime ? Math.min(100, (clock / r.roundTime) * 100) : 0;
  box.innerHTML = `
    <div class="lm-head">
      <div class="lm-title"><span class="lm-live${r.phase === 'running' ? '' : ' idle'}"></span>
        <h2>Round ${esc(r.no)}${d.rounds ? `<span class="muted"> of ${esc(d.rounds)}</span>` : ''}</h2>
        <span class="lm-phase">${phaseText}</span></div>
      <div class="lm-clock"><span class="num" id="lm-clock">${esc(mmss(clock))}</span>${r.roundTime ? `<span class="muted num"> / ${esc(mmss(r.roundTime))}</span>` : ''}</div>
    </div>
    <div class="lm-bar" aria-hidden="true"><i id="lm-bar" style="width:${pctDone}%"></i></div>
    <div class="lm-body">
      <div class="lm-sides">
        <div class="lm-side">${sideHead('Terrorists', 'T', T)}${tRows || '<div class="roster-empty">No Ts</div>'}</div>
        <div class="lm-side">${sideHead('Counter-Terrorists', 'CT', CT)}${ctRows || '<div class="roster-empty">No CTs</div>'}</div>
      </div>
      <div class="lm-feed">
        <div class="lm-feed-head">Live feed</div>
        <div class="lm-feed-list">${feed || '<div class="roster-empty">Nothing yet this mix.</div>'}</div>
      </div>
    </div>`;
}

// Every half second: move the clock, the bar and the timers of living Ts.
function lmTick() {
  const d = lm.data;
  if (!d || !document.getElementById('livemix')) return stopLiveMix();
  const clock = lmClock();
  const c = document.getElementById('lm-clock');
  if (c) c.textContent = mmss(clock);
  const bar = document.getElementById('lm-bar');
  if (bar && d.round.roundTime) bar.style.width = Math.min(100, (clock / d.round.roundTime) * 100) + '%';
  for (const p of d.players) {
    if (p.side !== 'T') continue;
    const row = document.querySelector(`.lm-row[data-pid="${CSS.escape(p.id)}"]`);
    if (!row) continue;
    const s = lmSurv(p, clock);
    row.querySelector('[data-surv]').textContent = mmss(s);
    row.querySelector('[data-total]').textContent = mmss(p.totalSurv - p.surv + s);
  }
}

async function lmPoll() {
  if (lm.busy) return;
  lm.busy = true;
  try {
    const d = await hns.live();
    if (!document.getElementById('livemix')) return stopLiveMix();
    if (!d || !d.active) {
      stopLiveMix();
      route(true); // the mix ended: show the normal Home again
      return;
    }
    if (lm.data && lm.data.round.no !== d.round.no) lm.clock = 0;
    lm.data = d;
    lm.fetchedAt = Date.now();
    lmRender();
  } catch { /* try again on the next poll */ } finally {
    lm.busy = false;
  }
}

function startLiveMix(d) {
  stopLiveMix();
  lm.data = d;
  lm.fetchedAt = Date.now();
  lmRender();
  lm.poll = setInterval(lmPoll, LM_POLL_MS);
  lm.tick = setInterval(lmTick, 500);
}

// "On the server" card: one column per team, plus spectators when there are any.
function rosterCard(online) {
  const list = online || [];
  const col = (title, cls, players, always) => {
    if (!players.length && !always) return '';
    const rows = players.map((p) => `
      <a class="roster-row" href="#/player/${encodeURIComponent(p.id)}">
        ${avatar(p.name, 'sm', p.avatar)}<span class="ellipsis">${esc(p.name)}</span>
      </a>`).join('');
    return `
      <div class="roster-col ${cls}">
        <div class="roster-head"><span class="roster-dot"></span><span class="roster-title">${title}</span><span class="roster-count">${players.length}</span></div>
        ${rows || '<div class="roster-empty">Nobody</div>'}
      </div>`;
  };
  const a = list.filter((p) => p.team === 'A');
  const b = list.filter((p) => p.team === 'B');
  const spec = list.filter((p) => p.team !== 'A' && p.team !== 'B');
  return `
    <section class="card roster" aria-label="Players on the server">
      <div class="card-head"><h2>On the server</h2><span class="small">${list.length} ${list.length === 1 ? 'player' : 'players'}</span></div>
      ${list.length
        ? `<div class="roster-cols">${col('Team A', 'ta-col', a, true)}${col('Team B', 'tb-col', b, true)}${col('Spectators', 'sp-col', spec, false)}</div>`
        : '<div class="empty">Nobody is on the server right now.</div>'}
    </section>`;
}

async function screenHome() {
  const data = await hns.home();
  let liveMix = null;
  if (data.live && data.live.mix) {
    try {
      liveMix = await hns.live();
    } catch { liveMix = null; }
  }
  lastService = data.live || null;
  // The service already reports the server; only ask the server directly when it does not.
  let live = null;
  if (data.live) {
    serverAddr = await hns.serverAddress();
    renderSideStatus();
  } else {
    live = await refreshLive();
  }
  let liveCard;
  const l = data.live;

  if (l) {
    const top = l.mix
      ? `<div class="status-line"><span class="dot"></span><span class="ok">Mix live</span><span class="sub">· Round ${esc(l.mix.round)}${l.mix.rounds ? ' of ' + esc(l.mix.rounds) : ''} · ${esc(l.mix.rules)}</span></div>
        <div class="score">
          <div class="team"><span class="label ta">Team A</span><span class="num">${esc(score(l.mix.rules, l.mix.scoreA))}</span></div>
          <span class="dash">–</span>
          <div class="team"><span class="label tb">Team B</span><span class="num">${esc(score(l.mix.rules, l.mix.scoreB))}</span></div>
        </div>`
      : `<div class="status-line"><span class="dot"></span><span class="ok">Online</span><span class="sub">· No mix running</span></div>
        <div class="score"><div class="team"><span class="label sub">Players</span><span class="num">${esc(l.players)} / ${esc(l.maxPlayers)}</span></div></div>`;
    liveCard = `
      <div class="left">
        ${top}
        <div class="sub">Map <span style="color:var(--text)">${esc(l.map)}</span> · Players <span style="color:var(--text)">${esc(l.players)} / ${esc(l.maxPlayers)}</span></div>
      </div>`;
  } else if (serverAddr && live && live.ok) {
    const names = (live.list || []).map((p) => `<span class="chip">${esc(p.name)}</span>`).join('');
    liveCard = `
      <div class="left">
        <div class="status-line"><span class="dot"></span><span class="ok">Online</span><span class="sub">· ${esc(live.name)}</span></div>
        <div class="score"><div class="team"><span class="label sub">Players</span><span class="num">${esc(live.players)} / ${esc(live.maxPlayers)}</span></div></div>
        <div class="sub">Map <span style="color:var(--text)">${esc(live.map)}</span></div>
      </div>
      <div class="right">
        <div class="overline">On the server now</div>
        <div class="chips">${names || '<span class="sub">Nobody right now.</span>'}</div>
      </div>`;
  } else if (serverAddr) {
    liveCard = `
      <div class="left">
        <div class="status-line"><span class="dot off"></span><span class="bad">No reply</span><span class="sub">· ${esc(serverAddr)}</span></div>
        <div class="sub">The server is offline or restarting.</div>
      </div>`;
  } else {
    liveCard = `
      <div class="left">
        <div class="status-line"><span class="dot grey"></span><span class="sub">No server set yet</span></div>
        <div><a class="btn ghost" href="#/settings">Set your server</a></div>
      </div>`;
  }

  const recent = data.recent.map((m) => `
    <a class="row row-match" href="#/match/${encodeURIComponent(m.id)}">
      <span class="muted">${esc(when(m.date))}</span>
      <span class="ellipsis" style="font-weight:500">${esc(m.map)}</span>
      ${scoreLine(m)}
      ${winnerBadge(m.winner, m.result)}
    </a>`).join('');

  const top = data.top.map((t, i) => `
    <a class="row row-top" href="#/player/${encodeURIComponent(t.id)}">
      <span class="rank">${i + 1}</span>
      <span class="who who-inline">${avatar(t.name, 'sm', t.avatar)}<span class="ellipsis" style="font-weight:500">${esc(t.name)}</span></span>
      <span class="muted right">${esc(pct(t.winRate))}</span>
      <span class="right num" style="font-weight:600">${esc(mmss(t.avgSurv))}</span>
    </a>`).join('');

  const name = (l && l.hostname) || (live && live.ok && live.name) || '';
  const joinable = serverAddr && ((live && live.ok) || l);
  view.innerHTML = `
    <div class="page-head">
      <div class="titles">
        <h1>Active</h1>
        <div class="sub">${serverAddr ? (name ? esc(name) + ' · ' : '') + esc(serverAddr) : 'No server set yet'}${data.sample ? ' &nbsp;<span class="pill sample">Sample data</span>' : ''}</div>
      </div>
      ${joinable
        ? `<a class="btn primary" href="#" data-join="${esc(serverAddr)}">Join server</a>`
        : `<a class="btn ghost" href="#/settings">Server settings</a>`}
    </div>
    <section class="card live" aria-label="Live server">${liveCard}</section>
    <div id="live-qmix"></div>
    ${liveMix && liveMix.active ? '<section class="card livemix" id="livemix" aria-label="Live mix" aria-live="off"></section>' : l ? rosterCard(l.online) : ''}
    <div class="cols">
      <section class="card list wide" aria-label="Recent mixes">
        <div class="card-head"><h2>Recent mixes</h2><a class="small" href="#/matches">See all</a></div>
        ${recent || '<div class="empty">No mixes yet.</div>'}
      </section>
      <section class="card list narrow" aria-label="Top players">
        <div class="card-head"><h2>Top players</h2><span class="small">Avg survive</span></div>
        ${top || '<div class="empty">Not enough mixes yet.</div>'}
      </section>
    </div>`;
  if (liveMix && liveMix.active) startLiveMix(liveMix);
  if (typeof renderLiveQueue === 'function') {
    renderLiveQueue();
    if (typeof pollQueue === 'function' && play.account) pollQueue();
  }
}

async function screenMatches() {
  const list = await hns.matches();
  const rows = list.map((m) => `
    <a class="row row-match-full" href="#/match/${encodeURIComponent(m.id)}">
      <span class="muted">${esc(when(m.date))}</span>
      <span class="ellipsis" style="font-weight:500">${esc(m.map)}${m.mode === '1v1' ? '<span class="mode-tag duel">1v1</span>' : m.mode && m.mode !== '5v5' ? '<span class="mode-tag">Unranked</span>' : ''}</span>
      <span class="muted">${esc(m.rounds)} rounds · ${esc(m.size)}</span>
      ${scoreLine(m)}
      ${winnerBadge(m.winner, m.result)}
    </a>`).join('');
  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>Matches</h1><div class="sub">Every finished mix, newest first.</div></div></div>
    <section class="card list" aria-label="All mixes">${rows || '<div class="empty">No mixes yet.</div>'}</section>`;
}

function buildMatchTotals(match) {
  const tot = {};
  for (const p of match.players) tot[p.id] = { surv: 0, k: 0, d: 0, a: 0, st: 0, dmg: 0, fall: 0, fl: 0, own: 0 };
  for (const r of match.rounds) {
    for (const s of r.stats) {
      const t = tot[s.id];
      if (!t) continue;
      for (const k of Object.keys(t)) t[k] += s[k] || 0;
    }
  }
  return tot;
}

function cell(v, isName) {
  if (isName) return `<span>${v}</span>`;
  const zero = v === '' || v === 0 || v === '0' || v === '0.0' || v === '0:00';
  return `<span class="${zero ? 'zero' : ''}">${esc(v)}</span>`;
}

function grid(n) {
  return `grid-template-columns: minmax(150px, 1.8fr) repeat(${n}, minmax(48px, 1fr))`;
}

function teamGroup(title, sub, team, head, rows) {
  const cols = head.length - 1;
  return `
    <section class="card group">
      <div class="group-head"><span class="tdot" style="background:${team === 'A' ? 'var(--a)' : 'var(--b)'}"></span><h3>${esc(title)}</h3><span class="sub" style="font-size:13px">${esc(sub)}</span></div>
      <div class="scroll"><div class="table">
        <div class="trow head" style="${grid(cols)}">${head.map((h) => `<span>${esc(h)}</span>`).join('')}</div>
        ${rows.map((r) => `<div class="trow" style="${grid(cols)}">${r.map((v, i) => cell(v, i === 0)).join('')}</div>`).join('')}
      </div></div>
    </section>`;
}

async function screenMatch(id) {
  const match = await hns.match(id);
  if (!match) {
    view.innerHTML = `<a class="back" href="#/matches">${ICON_BACK}All matches</a><div class="empty">This mix could not be found.</div>`;
    return;
  }
  const names = Object.fromEntries(match.players.map((p) => [p.id, p]));
  const nameLink = (pid) => {
    const p = names[pid] || {};
    return `<a class="who who-inline" href="#/player/${encodeURIComponent(pid)}">${avatar(p.name || '?', 'sm', p.avatar)}<span class="ellipsis">${esc(p.name || 'Unknown')}</span></a>`;
  };
  const totals = buildMatchTotals(match);
  let tab = 0;

  function body() {
    if (tab === 0) {
      const head = ['Player', 'SDA', 'Survive', 'K', 'D', 'A', 'Stabs', 'Dmg', 'Fall', 'Flash', 'Own'];
      const groups = ['A', 'B'].map((team) => {
        const ids = match.players.filter((p) => p.team === team).map((p) => p.id)
          .sort((x, y) => totals[y].surv - totals[x].surv);
        const rows = ids.map((pid) => {
          const p = totals[pid];
          const sda = p.d ? (p.st + p.a) / p.d : p.st + p.a;
          return [nameLink(pid), sda.toFixed(1), mmss(p.surv), p.k, p.d, p.a, p.st, p.dmg, p.fall, p.fl.toFixed(1), p.own];
        });
        const total = team === 'A' ? match.scoreA : match.scoreB;
        return teamGroup('Team ' + team, score(match.rules, total) + ' total', team, head, rows);
      }).join('');
      return `<div class="view-title"><h2>Final result</h2><span class="sub">All ${match.rounds.length} rounds added up</span></div>${groups}`;
    }
    const r = match.rounds[tab - 1];
    const ct = r.tt === 'A' ? 'B' : 'A';
    const head = ['Player', 'Survive', 'K', 'D', 'A', 'Stabs', 'Dmg', 'Fall', 'Flash', 'Own'];
    const groups = [[r.tt, 'TT', 'Terrorists', 'hiding'], [ct, 'CT', 'Counter-Terrorists', 'seeking']].map(([team, side, label, sub]) => {
      const list = r.stats.filter((s) => s.side === side)
        .sort((x, y) => side === 'TT' ? y.surv - x.surv : (y.k - x.k) || (y.st - x.st));
      const rows = list.map((s) => side === 'TT'
        ? [nameLink(s.id), mmss(s.surv), '', '', '', '', '', s.fall, (s.fl || 0).toFixed(1), s.own]
        : [nameLink(s.id), '', s.k, s.d, s.a, s.st, s.dmg, s.fall, '', s.own]);
      return teamGroup('Team ' + team + ' · ' + label, sub, team, head, rows);
    }).join('');
    return `<div class="view-title"><h2>Round ${tab} of ${match.rounds.length}</h2><span class="sub">Score after this round: A ${esc(score(match.rules, r.scoreA))} – ${esc(score(match.rules, r.scoreB))} B</span></div>${groups}`;
  }

  function tabs() {
    const labels = ['Final', ...match.rounds.map((_, i) => 'R' + (i + 1))];
    return labels.map((l, i) => `<button class="tab" role="tab" type="button" data-tab="${i}" aria-selected="${i === tab}" aria-label="${i === 0 ? 'Final result' : 'Round ' + i}">${l}</button>`).join('');
  }

  const winText = match.result !== 'finished' ? 'Not finished' : match.winner ? 'Team ' + match.winner + ' won' : 'Draw';
  const winCls = match.winner === 'A' ? 'badge a' : match.winner === 'B' ? 'badge b' : 'badge n';
  view.innerHTML = `
    <a class="back" href="#/matches">${ICON_BACK}All matches</a>
    <section class="card summary" aria-label="Match summary">
      <div style="display:flex;flex-direction:column;gap:6px">
        <h1>${esc(match.map)}</h1>
        <div class="sub">${esc(when(match.date))} · ${esc(match.rules)} · ${esc(match.rounds.length)} rounds · ${esc(match.size)}</div>
      </div>
      <div class="score">
        <div class="team a"><span class="label ta">Team A</span><span class="num">${esc(score(match.rules, match.scoreA))}</span></div>
        <span class="dash">–</span>
        <div class="team"><span class="label tb">Team B</span><span class="num">${esc(score(match.rules, match.scoreB))}</span></div>
        <span class="${winCls}" style="margin-left:8px;padding:6px 12px;font-size:13px">${esc(winText)}</span>
      </div>
    </section>
    ${ratingCard(match)}
    <div class="tabs" role="tablist" aria-label="Final result or a round" id="tabs">${tabs()}</div>
    <div id="match-body" style="display:flex;flex-direction:column;gap:24px">${body()}</div>`;

  document.getElementById('tabs').addEventListener('click', (e) => {
    const btn = e.target.closest('[data-tab]');
    if (!btn) return;
    tab = Number(btn.dataset.tab);
    document.getElementById('tabs').innerHTML = tabs();
    document.getElementById('match-body').innerHTML = body();
    const again = document.querySelector(`[data-tab="${tab}"]`);
    if (again) again.focus();
  });
}

const RANK_HOW = {
  t: [
    ['Survival time', 'Every round you play as T, the time you survive is compared with the other Ts in the same mix. This is most of your T Elo.'],
    ['Flashes', 'Each CT you flash in a round adds a small bonus, up to three per round.'],
    ['Opponents', 'Surviving long against a strong CT team earns more than against a weak one.']
  ],
  ct: [
    ['Kills', 'Every round you play as CT, your kills are compared with the other CTs in the same mix. This is your CT Elo.'],
    ['Opponents', 'Killing Ts with a high T Elo earns more than killing low-rated ones.']
  ]
};

// Switch between the two ranked modes. Shown at the top of both ranked pages.
function rankModes(active) {
  const m = (key, href, k, l) => `<a role="tab" href="${href}" class="mode${active === key ? ' on' : ''}" aria-selected="${active === key}">
      <span class="mode-k">${k}</span><span class="mode-l">${l}</span></a>`;
  return `<nav class="mode-switch" role="tablist" aria-label="Ranked mode">
    ${m('5v5', '#/ranked', '5v5', 'Team ranked · T Elo and CT Elo')}
    ${m('1v1', '#/duel', '1v1', 'Duel ranked · wins and losses')}
  </nav>`;
}

function streakTag(n) {
  if (!n || Math.abs(n) < 2) return '';
  return n > 0 ? `<span class="streak w" title="${n} wins in a row">W${n}</span>` : `<span class="streak l" title="${-n} losses in a row">L${-n}</span>`;
}
function winBar(rate) {
  const pct = Math.round((rate || 0) * 100);
  return `<span class="winbar" title="${pct}% wins"><span class="winbar-track"><span style="width:${pct}%"></span></span><span class="num">${pct}%</span></span>`;
}
const pctTxt = (r) => Math.round((r || 0) * 100) + '%';

const DUEL_HOW = [
  ['Win or lose', 'Every 1v1 mix you win raises your rating and every loss lowers it. Only the result counts.'],
  ['Opponent', 'Beating a higher-rated player is worth more points; losing to a lower-rated player costs more.'],
  ['Per mix', 'Up to 32 points per mix (48 in your first 5). Your first ' + PLACEMENT + ' 1v1 mixes are placement mixes.'],
  ['Which mixes', 'Only 1v1 mixes count here. 5v5 mixes count for T Elo and CT Elo; other sizes are unranked.']
];

async function screenDuel() {
  const data = await hns.duel();
  const ps = data.players;
  const podiumCard = (p) => {
    if (!p) return '<div class="podium-slot empty-slot"></div>';
    const t = tierOf(p.rating);
    const placed = p.matches >= PLACEMENT;
    return `
      <a class="card podium-slot p${p.rank}" href="#/player/${encodeURIComponent(p.id)}" style="--tc:${placed ? t.color : 'var(--faint)'}">
        <span class="podium-rank">#${esc(p.rank)}</span>
        ${avatar(p.name, true, p.avatar)}
        <span class="podium-name ellipsis">${esc(p.name)}</span>
        <span class="rank-big">${esc(p.rating)}</span>
        ${tierBadge(p.rating, p.matches)}
        <span class="podium-wl"><span class="w">${esc(p.wins)}W</span> <span class="muted">–</span> <span class="l">${esc(p.losses)}L</span> <span class="muted">· ${pctTxt(p.winRate)}</span></span>
      </a>`;
  };
  const podium = ps.length ? `
    <section class="podium" aria-label="Top three">${podiumCard(ps[1])}${podiumCard(ps[0])}${podiumCard(ps[2])}</section>` : '';
  const rows = ps.map((p) => `
    <a class="row drow${p.rank <= 3 ? ' top' + p.rank : ''}" href="#/player/${encodeURIComponent(p.id)}">
      <span class="rank-no">${esc(p.rank)}</span>
      <span class="who">${avatar(p.name, false, p.avatar)}<span class="names"><span class="ellipsis" style="font-weight:600">${esc(p.name)}</span><span class="dsub">${tierBadge(p.rating, p.matches)}<span class="steam">${esc(p.wins)}W–${esc(p.losses)}L</span></span></span></span>
      <span>${winBar(p.winRate)}</span>
      <span class="right elo">${esc(p.rating)}</span>
      <span class="right dlast">${delta(p.last)}${streakTag(p.streak)}</span>
    </a>`).join('');
  const how = DUEL_HOW.map(([h, t]) => `<div class="how"><span class="how-h">${esc(h)}</span><span class="how-t">${esc(t)}</span></div>`).join('');
  const ladder = TIERS.map((t, i) => `
    <div class="ladder-row"><span class="tier" style="--tc:${t.color}"><i></i>${esc(t.name)}</span>
      <span class="muted num">${i === 0 ? t.min + '+' : t.min === -Infinity ? 'below ' + TIERS[i - 1].min : t.min + '–' + (TIERS[i - 1].min - 1)}</span></div>`).join('');
  view.innerHTML = `
    <div class="page-head">
      <div class="titles"><h1>1v1 Ranked</h1><div class="sub">Rated from your 1v1 wins and losses. Everyone starts at 1000.</div></div>
    </div>
    ${rankModes('1v1')}
    ${podium}
    <div class="cols">
      <section class="card list wide" aria-label="1v1 leaderboard">
        <div class="card-head"><h2>1v1 leaderboard</h2><span class="small">Win rate · rating · last change</span></div>
        ${rows || '<div class="empty">No 1v1 mixes yet. Put one player on T and one on CT and start a mix on a 1v1 map.</div>'}
      </section>
      <div class="narrow" style="display:flex;flex-direction:column;gap:24px">
        <section class="card how-card duel-how" aria-label="How 1v1 rating works">
          <h2>How 1v1 rating works</h2>
          ${how}
        </section>
        <section class="card how-card" aria-label="Rank tiers">
          <h2>Tiers</h2>
          ${ladder}
        </section>
      </div>
    </div>`;
}

async function screenRanked(side) {
  const data = await hns.ranked(side);
  const label = side === 'ct' ? 'CT Elo' : 'T Elo';
  const rows = data.players.map((p) => `
    <a class="row rrow${p.rank <= 3 ? ' top' + p.rank : ''}" href="#/player/${encodeURIComponent(p.id)}">
      <span class="rank-no">${esc(p.rank)}</span>
      <span class="who">${avatar(p.name, false, p.avatar)}<span class="names"><span class="ellipsis" style="font-weight:600">${esc(p.name)}</span><span class="steam">${esc(p.matches)} ${p.matches === 1 ? 'mix' : 'mixes'} · Peak ${esc(p.peak)}</span></span></span>
      <span>${tierBadge(p.rating, p.matches)}</span>
      <span class="right elo">${esc(p.rating)}</span>
      <span class="right">${delta(p.last)}</span>
    </a>`).join('');

  const how = RANK_HOW[side].map(([h, t]) => `<div class="how"><span class="how-h">${esc(h)}</span><span class="how-t">${esc(t)}</span></div>`).join('');
  const ladder = TIERS.map((t, i) => `
    <div class="ladder-row"><span class="tier" style="--tc:${t.color}"><i></i>${esc(t.name)}</span>
      <span class="muted num">${i === 0 ? t.min + '+' : t.min === -Infinity ? 'below ' + TIERS[i - 1].min : t.min + '–' + (TIERS[i - 1].min - 1)}</span></div>`).join('');

  view.innerHTML = `
    <div class="page-head">
      <div class="titles"><h1>5v5 Ranked</h1><div class="sub">Two ratings from 5v5 mixes: T Elo for hiding, CT Elo for seeking. Everyone starts at 1000.</div></div>
      <div class="seg" role="tablist" aria-label="Rating">
        <a role="tab" href="#/ranked/t" class="${side === 't' ? 'on' : ''}" aria-selected="${side === 't'}">T Elo</a>
        <a role="tab" href="#/ranked/ct" class="${side === 'ct' ? 'on' : ''}" aria-selected="${side === 'ct'}">CT Elo</a>
      </div>
    </div>
    ${rankModes('5v5')}
    <div class="cols">
      <section class="card list wide" aria-label="${esc(label)} leaderboard">
        <div class="card-head"><h2>${esc(label)} leaderboard</h2><span class="small">Last change</span></div>
        ${rows || '<div class="empty">No rated mixes yet. Ratings appear here after the first mix is played.</div>'}
      </section>
      <div class="narrow" style="display:flex;flex-direction:column;gap:24px">
        <section class="card how-card" aria-label="How ${esc(label)} works">
          <h2>How ${esc(label)} works</h2>
          ${how}
          <div class="how"><span class="how-h">Per mix</span><span class="how-t">Ratings update after every mix. A normal mix moves you a few points; a great or bad one up to ${side === 'ct' ? 25 : 35}. Your first ${PLACEMENT} mixes on a side are placement mixes.</span></div>
          <div class="how"><span class="how-h">Which mixes</span><span class="how-t">Only 5v5 mixes count. 1v1 mixes have their own rating; other sizes (4v4, 3v3, …) are unranked.</span></div>
        </section>
        <section class="card how-card" aria-label="Rank tiers">
          <h2>Tiers</h2>
          ${ladder}
        </section>
      </div>
    </div>`;
}

// "Rating changes" on a match: everyone's T Elo and CT Elo after the mix, with the gain or loss.
function ratingCard(match) {
  const rk = match.ranked;
  if (!rk) return '';
  if (rk.pending) {
    return `<section class="card list" aria-label="Rating changes">
      <div class="card-head"><h2>Rating changes</h2></div>
      <div class="empty">Ratings for this mix are being calculated. They show up here within a minute.</div>
    </section>`;
  }
  if (rk.mode === '1v1') return duelResultCard(match, rk);
  if (rk.mode && rk.mode !== '5v5') {
    return `<section class="card list" aria-label="Rating changes">
      <div class="card-head"><h2>Rating changes</h2></div>
      <div class="empty">Unranked mix (${esc(rk.mode)}). Only 5v5 mixes count for T Elo and CT Elo, and 1v1 mixes for 1v1 rating.</div>
    </section>`;
  }
  if (!rk.changes.length) return '';
  const byId = new Map(rk.changes.map((c) => [c.id, c]));
  const total = (c) => (c.t ? c.t.after - c.t.before : 0) + (c.ct ? c.ct.after - c.ct.before : 0);
  const group = (teamKey, label, cls) => {
    const ps = match.players.filter((p) => p.team === teamKey && byId.has(p.id))
      .sort((a, b) => total(byId.get(b.id)) - total(byId.get(a.id)));
    if (!ps.length) return '';
    return `<div class="rteam ${cls}"><span class="roster-dot"></span>${label}</div>` + ps.map((p) => {
      const c = byId.get(p.id);
      return `
      <a class="row row-rchg" href="#/player/${encodeURIComponent(p.id)}">
        <span class="who who-inline">${avatar(p.name, 'sm', p.avatar)}<span class="ellipsis" style="font-weight:500">${esc(p.name)}</span></span>
        <span class="right">${changeCell(c.t)}</span>
        <span class="right">${changeCell(c.ct)}</span>
      </a>`;
    }).join('');
  };
  return `
    <section class="card list" aria-label="Rating changes">
      <div class="card-head"><h2>Rating changes</h2><a class="small" href="#/ranked">Leaderboard</a></div>
      <div class="row row-rchg head"><span>Player</span><span class="right">T Elo</span><span class="right">CT Elo</span></div>
      ${group('A', 'Team A', 'ta-col')}${group('B', 'Team B', 'tb-col')}
    </section>`;
}

// 1v1 mix: both players' rating before -> after and the result.
function duelResultCard(match, rk) {
  if (!rk.duel || !rk.duel.length) {
    return `<section class="card list" aria-label="1v1 rating">
      <div class="card-head"><h2>1v1 rating</h2><a class="small" href="#/duel">Leaderboard</a></div>
      <div class="empty">This 1v1 mix did not change any ratings (it was not finished or had no winner).</div>
    </section>`;
  }
  const pl = new Map(match.players.map((p) => [p.id, p]));
  const side = (c) => {
    const p = pl.get(c.id) || { name: c.id };
    const t = tierOf(c.after);
    return `
      <a class="duel-side ${c.won ? 'won' : 'lost'}" href="#/player/${encodeURIComponent(c.id)}" style="--tc:${t.color}">
        ${avatar(p.name, true, p.avatar)}
        <span class="ellipsis duel-name">${esc(p.name)}</span>
        <span class="result-tag ${c.won ? 'w' : 'l'}">${c.won ? 'WIN' : 'LOSS'}</span>
        <span class="duel-elo"><span class="num">${esc(c.after)}</span>${delta(c.after - c.before)}</span>
        <span class="muted" style="font-size:12px">was ${esc(c.before)}</span>
      </a>`;
  };
  const a = rk.duel.find((c) => (pl.get(c.id) || {}).team === 'A') || rk.duel[0];
  const b = rk.duel.find((c) => c !== a) || rk.duel[1];
  return `
    <section class="card list duel-card" aria-label="1v1 rating">
      <div class="card-head"><h2>1v1 rating</h2><a class="small" href="#/duel">Leaderboard</a></div>
      <div class="duel-vs">${side(a)}<span class="vs">VS</span>${b ? side(b) : ''}</div>
    </section>`;
}

// ---------------------------------------------------------------------------
// Trick Jump: every trick on the Trick Jump server sorted into tiers 1-9,
// records, top 10 per trick, who completed it, and the live server.
// ---------------------------------------------------------------------------

const TJ_TIER_COLORS = ['#5fe39b', '#7ddc6a', '#b9d95a', '#ffd166', '#ffb35c', '#ff8f5a', '#ff6b7a', '#f8308a', '#b06bff'];
const tjColor = (tier) => TJ_TIER_COLORS[Math.min(9, Math.max(1, tier)) - 1];
function tjTier(tier, big) {
  return `<span class="tj-tier${big ? ' big' : ''}" style="--tc:${tjColor(tier)}">Tier ${esc(tier)}</span>`;
}
// 3.214s, or 1:02.345 for a minute or more.
function tjTime(ms) {
  const n = Math.max(0, Math.round(Number(ms) || 0));
  const s = Math.floor(n / 1000);
  const frac = String(n % 1000).padStart(3, '0');
  return s >= 60 ? `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}.${frac}` : `${s}.${frac}s`;
}
function tjRoute(route, full) {
  const list = route || [];
  if (!list.length) return '<span class="muted">–</span>';
  const max = full ? list.length : 4;
  const shown = list.slice(0, max).map((r, i) => `<span class="tj-step${i === 0 ? ' start' : i === list.length - 1 ? ' end' : ''}">${esc(r)}</span>`);
  if (list.length > max) shown.push(`<span class="tj-more">+${list.length - max}</span>`);
  return `<span class="tj-route">${shown.join('<i aria-hidden="true">›</i>')}</span>`;
}
const placeCls = (rank) => (rank <= 3 ? ' top' + rank : '');

function tjLiveCard(l) {
  if (!l) {
    return `
      <section class="card live tj-live" aria-label="Trick Jump server">
        <div class="left">
          <div class="status-line"><span class="dot grey"></span><span class="sub">Trick Jump server not reporting</span></div>
          <div class="sub">It shows up here as soon as the server is running with the Trick Jump plugin.</div>
        </div>
      </section>`;
  }
  const chips = l.online.map((p) => `
    <a class="chip tj-chip" href="#/player/${encodeURIComponent(p.id)}">${avatar(p.name, 'sm', p.avatar)}<span>${esc(p.name)}</span>${p.spot ? `<span class="tj-spot">${esc(p.spot)}</span>` : ''}</a>`).join('');
  return `
    <section class="card live tj-live" aria-label="Trick Jump server">
      <div class="left">
        <div class="status-line"><span class="dot"></span><span class="ok">Online</span><span class="sub">· ${esc(l.hostname)}</span></div>
        <div class="score"><div class="team"><span class="label sub">Players</span><span class="num">${esc(l.players)} / ${esc(l.maxPlayers)}</span></div></div>
        <div class="sub">Map <span style="color:var(--text)">${esc(l.map)}</span>${l.address ? ` · <span class="num">${esc(l.address)}</span>` : ''}</div>
        ${l.online.length ? '<a class="btn ghost lv-cta" href="#/tj-live"><span class="lv-dot"></span>Watch live</a>' : ''}
      </div>
      <div class="right">
        <div class="overline">On the server now</div>
        <div class="chips">${chips || '<span class="sub">Nobody right now.</span>'}</div>
      </div>
    </section>`;
}

// Tricks: one list, filtered by map, tier and a search box. #/tj/<tier|all>/<map>
let tjFilter = { q: '' };
async function screenTj(tierArg, mapArg) {
  const d = await hns.tj();
  lastTj = d;
  renderSideStatus();
  const maps = d.maps || [];
  const map = mapArg && maps.includes(mapArg) ? mapArg : '';
  const tier = Number(tierArg) >= 1 && Number(tierArg) <= 9 ? Number(tierArg) : 0;
  const inMap = d.tricks.filter((t) => !map || t.map === map);
  const shown = inMap.filter((t) => !tier || t.tier === tier);
  const link = (t, m) => `#/tj/${t || 'all'}${m ? '/' + encodeURIComponent(m) : ''}`;

  const mapTabs = `
    <nav class="tj-maps" aria-label="Map">
      <a href="${link(tier, '')}" class="${map ? '' : 'on'}"><span>All maps</span><b>${d.tricks.length}</b></a>
      ${maps.map((m) => `<a href="${link(tier, m)}" class="${map === m ? 'on' : ''}"><span>${esc(m)}</span><b>${d.tricks.filter((t) => t.map === m).length}</b></a>`).join('')}
    </nav>`;
  const count = (t) => inMap.filter((x) => x.tier === t).length;
  const tierChips = `
    <nav class="tj-chips" aria-label="Tier">
      <a href="${link(0, map)}" class="${tier ? '' : 'on'}">All</a>
      ${[1, 2, 3, 4, 5, 6, 7, 8, 9].map((t) => `<a href="${link(t, map)}" class="${tier === t ? 'on' : ''}${count(t) ? '' : ' none'}" style="--tc:${tjColor(t)}" title="${count(t)} ${count(t) === 1 ? 'trick' : 'tricks'}"><i></i>${t}</a>`).join('')}
    </nav>`;

  const row = (t) => `
    <a class="row tj-row2" href="#/trick/${encodeURIComponent(t.id)}" style="--tc:${tjColor(t.tier)}" data-find="${esc((t.name + ' ' + t.route.join(' ') + ' ' + t.map).toLowerCase())}">
      <span class="tj-tno">${esc(t.tier)}</span>
      <span class="tj-name"><span class="ellipsis tj-tname">${esc(t.name)}</span>${tjRoute(t.route)}</span>
      <span class="tj-mapc">${map ? '' : `<span class="chip sm">${esc(t.map)}</span>`}</span>
      <span class="right num">${esc(t.players)}<span class="muted"> done</span></span>
      <span class="tj-rec">${t.record
        ? `<span class="who-inline">${avatar(t.record.name, 'sm', t.record.avatar)}<span class="ellipsis">${esc(t.record.name)}</span></span><span class="tj-time">${esc(tjTime(t.record.timeMs))}</span>`
        : '<span class="muted">No record yet</span>'}</span>
    </a>`;
  const groups = [1, 2, 3, 4, 5, 6, 7, 8, 9].map((t) => {
    const list = shown.filter((x) => x.tier === t);
    if (!list.length) return '';
    return `<div class="tj-sub" style="--tc:${tjColor(t)}" data-group>${tjTier(t)}<span>${list.length} ${list.length === 1 ? 'trick' : 'tricks'}</span></div>${list.map(row).join('')}`;
  }).join('');

  const l = d.live;
  view.innerHTML = `
    <div class="page-head">
      <div class="titles"><h1>Tricks</h1>
        <div class="sub">${esc(d.tricks.length)} tricks on ${esc(maps.length)} ${maps.length === 1 ? 'map' : 'maps'} · touch the triggers in order to finish a trick${d.sample ? ' &nbsp;<span class="pill sample">Sample data</span>' : ''}</div>
      </div>
      ${l && l.address ? `<a class="btn primary" href="#" data-join="${esc(l.address)}">Join Trick Jump</a>` : ''}
    </div>
    <section class="card tj-bar" aria-label="Filters">
      ${mapTabs}
      <div class="tj-bar-row">${tierChips}
        <label class="tj-search">${ICON_SEARCH}<input id="tj-q" type="search" placeholder="Search tricks or triggers" value="${esc(tjFilter.q)}" autocomplete="off" spellcheck="false"></label>
      </div>
    </section>
    <section class="card list tj-list" aria-label="Tricks">
      <div class="row tj-row2 head"><span>Tier</span><span>Trick · route</span><span>${map ? '' : 'Map'}</span><span class="right">Players</span><span class="right">Record</span></div>
      ${groups || `<div class="empty">${d.tricks.length ? 'No tricks match these filters.' : 'No tricks yet. TAdmins create them in game with /tadmin.'}</div>`}
      <div class="empty" id="tj-none" hidden>No tricks match your search.</div>
    </section>`;

  const q = document.getElementById('tj-q');
  const apply = () => {
    const v = q.value.trim().toLowerCase();
    tjFilter.q = q.value;
    let any = false, group = null, groupHas = false;
    const flush = () => { if (group) group.hidden = !groupHas; };
    view.querySelectorAll('.tj-list > [data-group], .tj-list > .tj-row2:not(.head)').forEach((el) => {
      if (el.hasAttribute('data-group')) { flush(); group = el; groupHas = false; return; }
      const hit = !v || el.dataset.find.includes(v);
      el.hidden = !hit;
      if (hit) { groupHas = true; any = true; }
    });
    flush();
    const none = document.getElementById('tj-none');
    if (none) none.hidden = any || !shown.length;
  };
  q.addEventListener('input', apply);
  if (tjFilter.q) apply();
}

// Trick Jump home: server, totals, latest runs, maps, leaderboard and ranked at a glance.
async function screenTjHome() {
  const d = await hns.tj();
  lastTj = d;
  renderSideStatus();
  let rk = null;
  try { rk = await hns.tjRanked(); } catch { /* ranked card just stays empty */ }
  const l = d.live;

  const recent = d.recent.slice(0, 8).map((r) => `
    <a class="row tj-recent2" href="#/trick/${encodeURIComponent(r.trickId)}" style="--tc:${tjColor(r.tier)}">
      <span class="tj-tno sm">${esc(r.tier)}</span>
      <span class="who-inline">${avatar(r.name, 'sm', r.avatar)}<span class="ellipsis"><b>${esc(r.name)}</b> <span class="muted">·</span> ${esc(r.trick)}</span></span>
      <span class="right">${r.record ? '<span class="tj-recflag">Record</span>' : ''}</span>
      <span class="right tj-time">${esc(tjTime(r.timeMs))}</span>
      <span class="right muted" style="font-size:12px">${esc(when(r.date))}</span>
    </a>`).join('');

  const newest = [...d.tricks].sort((a, b) => (a.created < b.created ? 1 : -1)).slice(0, 5).map((t) => `
    <a class="row tj-new2" href="#/trick/${encodeURIComponent(t.id)}" style="--tc:${tjColor(t.tier)}">
      <span class="tj-tno sm">${esc(t.tier)}</span>
      <span class="tj-name"><span class="ellipsis tj-tname">${esc(t.name)}</span><span class="muted" style="font-size:12px">${esc(t.map)}${t.creator ? ' · by ' + esc(t.creator) : ''}</span></span>
      <span class="right muted" style="font-size:12px">${esc(when(t.created))}</span>
    </a>`).join('');

  const mapCards = d.maps.map((m) => {
    const list = d.tricks.filter((t) => t.map === m);
    const recs = list.filter((t) => t.record).length;
    const on = l && l.map === m;
    return `
      <a class="row tj-maprow" href="#/tj/all/${encodeURIComponent(m)}">
        <span class="tj-name"><span class="ellipsis tj-tname">${esc(m)}</span><span class="muted" style="font-size:12px">${list.length} ${list.length === 1 ? 'trick' : 'tricks'} · ${recs} with a record</span></span>
        <span class="right">${on ? '<span class="pill on"><span class="dot"></span>Playing now</span>' : ''}</span>
      </a>`;
  }).join('');

  const top = d.leaders.slice(0, 5).map((p) => tjLeaderRow(p, d.totals.tricks)).join('');
  const rtop = rk && rk.players.length ? rk.players.slice(0, 5).map(tjRankedRow).join('') : '';
  const records = d.tricks.filter((t) => t.record).length;
  const stats = [['Tricks', d.totals.tricks], ['Maps', d.maps.length], ['Runs', d.totals.runs], ['Players', d.totals.players], ['Records', records], ['Duels', rk ? rk.duels : 0]]
    .map(([k, v]) => `<div><span class="k">${esc(k)}</span><span class="v">${esc(v)}</span></div>`).join('');

  view.innerHTML = `
    <div class="page-head">
      <div class="titles"><h1>Trick Jump</h1>
        <div class="sub">CS 1.6 · tricks in tiers 1-9, records, top 10s and 1v1 duels${d.sample ? ' &nbsp;<span class="pill sample">Sample data</span>' : ''}</div>
      </div>
      <div style="display:flex;gap:10px;flex-wrap:wrap">
        ${typeof adminUser !== 'undefined' && adminUser && perm('map') ? '<a class="btn ghost" href="#/admin/tj">Manage</a>' : ''}
        ${l && l.address ? `<a class="btn primary" href="#" data-join="${esc(l.address)}">Join Trick Jump</a>` : ''}
      </div>
    </div>
    ${tjLiveCard(l)}
    <section class="card tj-stats" aria-label="Totals">${stats}</section>
    <div class="cols">
      <div class="wide stack">
        <section class="card list" aria-label="Latest runs">
          <div class="card-head"><h2>Latest runs</h2><a class="small link" href="#/tj">All tricks →</a></div>
          ${recent || '<div class="empty">No runs yet. Finish a trick on the server and it shows up here.</div>'}
        </section>
        <section class="card list" aria-label="Newest tricks">
          <div class="card-head"><h2>Newest tricks</h2></div>
          ${newest || '<div class="empty">No tricks yet. TAdmins create them in game with /tadmin.</div>'}
        </section>
      </div>
      <div class="narrow stack">
        <section class="card list" aria-label="Maps">
          <div class="card-head"><h2>Maps</h2><span class="small">Tricks by map</span></div>
          ${mapCards || '<div class="empty">No maps with tricks yet.</div>'}
        </section>
        <section class="card list" aria-label="Top players">
          <div class="card-head"><h2>Leaderboard</h2><a class="small link" href="#/tj-leaders">See all →</a></div>
          ${top || '<div class="empty">Nobody has finished a trick yet.</div>'}
        </section>
        <section class="card list" aria-label="Ranked">
          <div class="card-head"><h2>Ranked</h2><a class="small link" href="#/tj-ranked">See all →</a></div>
          ${rtop || '<div class="empty">No duels yet. Type <b>/duel</b> on the server to challenge someone.</div>'}
        </section>
      </div>
    </div>`;
}

function tjLeaderRow(l, total) {
  const pct = total ? Math.round((l.completed / total) * 100) : 0;
  return `
    <a class="row tj-lead${placeCls(l.rank)}" href="#/player/${encodeURIComponent(l.id)}">
      <span class="rank-no">${esc(l.rank)}</span>
      <span class="who who-inline">${avatar(l.name, 'sm', l.avatar)}<span class="ellipsis" style="font-weight:500">${esc(l.name)}</span></span>
      <span class="tj-prog" title="${esc(l.completed)} of ${esc(total)} tricks"><i style="width:${pct}%"></i></span>
      <span class="right muted num">${esc(l.completed)}/${esc(total)}</span>
      <span class="right num" style="font-weight:700">${esc(l.points)}</span>
    </a>`;
}

async function screenTjLeaders() {
  const d = await hns.tj();
  lastTj = d;
  renderSideStatus();
  const rows = d.leaders.map((p) => tjLeaderRow(p, d.totals.tricks)).join('');
  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>Leaderboard</h1>
      <div class="sub">Points = the tiers of every trick you have finished, added up (a Tier 5 trick gives 5)</div></div>
      <a class="btn ghost" href="#/tj-ranked">Ranked W/L</a></div>
    <section class="card list" aria-label="Leaderboard" style="max-width:900px">
      <div class="row tj-lead head"><span>#</span><span>Player</span><span>Progress</span><span class="right">Done</span><span class="right">Points</span></div>
      ${rows || '<div class="empty">Nobody has finished a trick yet.</div>'}
    </section>`;
}

// Ranked: 1v1 /duel results, wins / losses and W/L ratio only.
function tjRankedRow(p) {
  const games = p.wins + p.losses;
  const pct = games ? Math.round((p.wins / games) * 100) : 0;
  return `
    <a class="row tj-rk${placeCls(p.rank)}" href="#/player/${encodeURIComponent(p.id)}">
      <span class="rank-no">${esc(p.rank)}</span>
      <span class="who who-inline">${avatar(p.name, 'sm', p.avatar)}<span class="ellipsis" style="font-weight:500">${esc(p.name)}</span></span>
      <span class="right num tj-w">${esc(p.wins)}</span>
      <span class="right num tj-l">${esc(p.losses)}</span>
      <span class="right tj-ratio"><span class="tj-wl" title="${pct}% wins"><i style="width:${pct}%"></i></span><b class="num">${esc(p.ratio.toFixed(2))}</b></span>
    </a>`;
}

// ---------------------------------------------------------------- inventory
let invView = null;
function stopInventory() {
  if (invView) { invView.destroy(); invView = null; }
}
// #/inventory  ·  #/inventory/trade/ID  ·  #/inventory/with/STEAMID
function screenInventory(arg, arg2) {
  view.innerHTML = '<section class="inv-page-card"><div id="inv-mount"></div></section>';
  if (!play.account) {
    document.getElementById('inv-mount').innerHTML = '<div class="inv-empty">Sign in through Steam to see your inventory.</div>';
    return;
  }
  invView = KTInv.mount(document.getElementById('inv-mount'), {
    call: (m, p, b) => hns.account.call(m, p, b),
    pub: (p) => (p === '/tj' ? hns.tj() : hns.home()),
    toast,
    img: 'img/items/',
    tradeId: arg === 'trade' ? arg2 : null,
    startWith: arg === 'with' ? arg2 : null
  });
  if (arg) history.replaceState(null, '', '#/inventory');
}

async function screenTjRanked() {
  const r = await hns.tjRanked();
  const rows = r.players.map(tjRankedRow).join('');
  const duel = (x) => {
    const side = (p, i) => `<span class="tj-dside${x.winner === i ? ' won' : x.winner === -1 ? '' : ' lost'}">${avatar(p.name, 'sm', p.avatar)}<span class="ellipsis">${esc(p.name)}</span></span>`;
    const result = x.winner === -1 ? 'Draw' : x.reason === 'forfeit' ? 'Forfeit' : x.reason === 'time' ? 'On time' : (x.timeMs ? tjTime(x.timeMs) : '');
    return `
      <div class="row tj-duel">
        <span class="tj-dvs">${side(x.a, 0)}<span class="vs">vs</span>${side(x.b, 1)}</span>
        <span class="tj-name"><span class="ellipsis" style="font-size:13px">${esc(x.tricks || '–')}</span><span class="muted" style="font-size:12px">${x.mode === 'tricks' ? 'Tricks' : 'Trick'} · ${esc(x.map)}</span></span>
        <span class="right tj-time" style="font-size:13px">${esc(result)}</span>
        <span class="right muted" style="font-size:12px">${esc(when(x.date))}</span>
      </div>`;
  };
  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>Ranked</h1>
      <div class="sub">1v1 duels on the Trick Jump server · ranked by W/L ratio · type <b>/duel</b> in game to challenge someone</div></div></div>
    <div class="cols top">
      <section class="card list wide" aria-label="Ranked">
        <div class="row tj-rk head"><span>#</span><span>Player</span><span class="right">W</span><span class="right">L</span><span class="right">W/L</span></div>
        ${rows || '<div class="empty">No duels yet. Type <b>/duel</b> on the Trick Jump server, pick Trick or Tricks and challenge a player.</div>'}
      </section>
      <section class="card list narrow" aria-label="Latest duels">
        <div class="card-head"><h2>Latest duels</h2><span class="small">${esc(r.duels)} played</span></div>
        ${r.recent.map(duel).join('') || '<div class="empty">Finished duels show up here.</div>'}
      </section>
    </div>`;
}


// Run stats (speed, strafes, sync) saved with each run since TrickJump 5.12.
function runStats(st, compact) {
  if (!st) return compact ? '' : '<span class="muted">–</span>';
  const parts = [`<span title="Top speed">${esc(st.maxSpeed)} u/s</span>`];
  if (st.strafes != null) parts.push(`<span title="Strafes">${esc(st.strafes)} strafes</span>`);
  if (st.sync != null) parts.push(`<span title="Sync: turning the same way as the strafe key">${esc(st.sync)}% sync</span>`);
  return `<span class="run-stats${compact ? ' compact' : ''}">${parts.join('')}</span>`;
}

// 3D replay of a trick's #1 run (renderer/replay.js, loaded the first time it is needed).
let replayView = null;
let compareView = null;
function stopCompare() {
  if (compareView) { try { compareView.destroy(); } catch { /* already gone */ } compareView = null; }
}
function stopReplay() {
  if (replayView) { try { replayView.destroy(); } catch { /* already gone */ } replayView = null; }
  stopCompare();
  document.body.classList.remove('lv-wide');
  if (window.friendsMakeRoom) window.friendsMakeRoom(false);
}
function loadScript(src) {
  return new Promise((resolve, reject) => {
    if (document.querySelector(`script[data-src="${src}"]`)) return resolve();
    const s = document.createElement('script');
    s.src = src; s.dataset.src = src; s.onload = resolve; s.onerror = () => reject(new Error('Could not load the replay viewer.'));
    document.head.appendChild(s);
  });
}
async function screenReplay(id) {
  const back = `<a class="back" href="#/trick/${encodeURIComponent(id)}">${ICON_BACK}Back to the trick</a>`;
  let rep;
  try {
    rep = await hns.tjReplay(id);
  } catch (err) {
    view.innerHTML = `${back}<div class="empty">${esc(cleanError(err))}</div>`;
    return;
  }
  const st = rep.stats;
  const chips = [
    ['Time', tjTime(rep.timeMs)],
    ...(st ? [['Top speed', st.maxSpeed + ' u/s'], ['Average', st.avgSpeed + ' u/s']] : []),
    ...(st && st.strafes != null ? [['Strafes', st.strafes]] : []),
    ...(st && st.sync != null ? [['Sync', st.sync + '%']] : [])
  ].map(([k, v]) => `<div class="rv-chip"><span class="k">${esc(k)}</span><span class="v">${esc(v)}</span></div>`).join('');
  view.innerHTML = `
    <a class="back" href="#/trick/${encodeURIComponent(id)}">${ICON_BACK}${esc(rep.trick.name)}</a>
    <section class="tj-head rv-head" style="--tc:${tjColor(rep.trick.tier)}">
      <div class="titles">
        <div class="name-line">${tjTier(rep.trick.tier, true)}<h1>${esc(rep.trick.name)}</h1></div>
        <div class="sub">#1 run by <b>${esc(rep.name)}</b> · ${esc(rep.map)}</div>
      </div>
      <div class="rv-chips">${chips}</div>
    </section>
    <section class="card rv" id="rv-root"><div class="loading">Loading the replay…</div></section>
    <p class="rv-help">Space plays and pauses · ← → skip half a second · In Free view, drag to turn and scroll to zoom</p>`;
  try {
    await loadScript('replay.js');
    const box = document.getElementById('rv-root');
    if (!box) return;                     // left the page while loading
    replayView = await window.KTReplay.mount(box, rep);
  } catch (err) {
    const box = document.getElementById('rv-root');
    if (box) box.innerHTML = `<div class="empty">${esc(cleanError(err))}</div>`;
  }
}

// Mix Live & Replays: the mix server in 3D. Terrorists left, Counter-Terrorists right
// (same moment in both), and every round of the last 15 mixes to replay below.
async function screenMixLive() {
  view.innerHTML = `
    <section class="page-head">
      <div><h1>Live &amp; Replays</h1>
      <p class="sub">The mix server in 3D: Terrorists on the left, Counter-Terrorists on the right, both at exactly the same moment. Live gameplay is shown <b>30 seconds</b> after it happens. Below, replay any round of the last 15 mixes.</p></div>
    </section>
    <div id="mx-live"><div class="card loading">Loading live gameplay…</div></div>
    <section class="card mx-rep-card">
      <div class="card-head"><h2>Round replays</h2><span class="small muted">The last 15 mixes</span></div>
      <div class="lv-rep-head mx-rep-pick">
        <label class="lv-pick grow"><span>Mix</span><select id="mx-mix" aria-label="Mix"></select></label>
        <label class="lv-pick"><span>Round</span><select id="mx-round" aria-label="Round"></select></label>
      </div>
      <div id="mx-rep"><div class="empty">Loading the mixes…</div></div>
    </section>`;
  if (window.friendsMakeRoom) window.friendsMakeRoom(true);
  document.body.classList.add('lv-wide');
  try {
    await loadScript('replay.js');
    const box = document.getElementById('mx-live');
    if (!box) return;
    box.innerHTML = '';
    replayView = await window.KTReplay.mountMixLive(box, { fetchFeed: () => hns.mixLive() });
    if (!document.getElementById('mx-live')) { stopReplay(); return; }
  } catch (err) {
    const box = document.getElementById('mx-live');
    if (box) box.innerHTML = `<div class="card empty">${esc(cleanError(err))}</div>`;
  }
  // round replays
  const mixSel = document.getElementById('mx-mix'), roundSel = document.getElementById('mx-round'), repBox = document.getElementById('mx-rep');
  let mixes = [];
  try { mixes = (await hns.mixRecordings()).mixes || []; } catch (err) { repBox.innerHTML = `<div class="empty">${esc(cleanError(err))}</div>`; return; }
  if (!document.getElementById('mx-rep')) return;
  if (!mixes.length) {
    repBox.innerHTML = '<div class="empty">No recorded mixes yet. Every round of a mix is recorded from now on, and the last 15 mixes are kept here.</div>';
    mixSel.disabled = roundSel.disabled = true;
    return;
  }
  const mapName = (m) => String(m).replace(/^(hns|rayish|kz|bhop|kaytos|hnsru)_/, '').replace(/[-_]/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
  mixSel.innerHTML = mixes.map((m) => `<option value="${esc(m.key)}">${esc(when(m.started))} · ${esc(mapName(m.map))} · ${esc(m.result || 'Playing')}${m.rounds.length ? ' · ' + m.rounds.length + ' rounds' : ''}</option>`).join('');
  const fillRounds = () => {
    const m = mixes.find((x) => x.key === mixSel.value);
    roundSel.innerHTML = m && m.rounds.length ? m.rounds.map((r) => `<option value="${r.no}">Round ${r.no} · ${esc(r.result)}</option>`).join('') : '<option value="">No rounds yet</option>';
  };
  const play = async () => {
    stopCompare();
    const key = mixSel.value, no = roundSel.value;
    if (!key || !no) { repBox.innerHTML = '<div class="empty">This mix has no saved rounds yet.</div>'; return; }
    repBox.innerHTML = '<div class="loading">Loading the round…</div>';
    try {
      const rep = await hns.mixRound(key, no);
      if (mixSel.value !== key || roundSel.value !== no) return;
      repBox.innerHTML = '';
      compareView = await window.KTReplay.mountMixReplay(repBox, rep);
    } catch (err) {
      repBox.innerHTML = `<div class="empty">${esc(cleanError(err))}</div>`;
    }
  };
  mixSel.addEventListener('change', () => { fillRounds(); play(); });
  roundSel.addEventListener('change', play);
  fillRounds();
  play();
}

// Create trick: fly around the map as a ghost and click triggers to make a trick. A TAdmin's trick
// goes straight into the game; anyone else's is sent to the TAdmins, who accept or deny it here.
async function screenTjCreate() {
  document.body.classList.add('lv-wide');
  if (window.friendsMakeRoom) window.friendsMakeRoom(true);
  view.innerHTML = `
    <section class="page-head">
      <div><h1>Create a trick</h1>
      <p class="sub" id="tc-sub">Fly around the map, press <b>Add trigger</b> and click the triggers in the order the trick goes. Green is the start, yellow the steps and red the end. Then name it and pick a tier.</p></div>
    </section>
    <section class="card rv tc-card" id="tc-root"><div class="loading">Loading…</div></section>
    <section class="card tc-reqs" id="tc-reqs" hidden></section>`;
  const box = () => document.getElementById('tc-root');
  const acc = typeof play !== 'undefined' && play && play.account;
  if (!acc) { box().innerHTML = '<div class="empty">Sign in with Steam to make tricks.</div>'; return; }
  let info = null;
  try {
    info = await checkCreator(true);
    if (!info) throw new Error('Could not reach the server. Try again in a moment.');
    const sub = document.getElementById('tc-sub');
    if (sub) sub.insertAdjacentHTML('beforeend', info.admin
      ? ' As a TAdmin your tricks go straight into the game, and the tricks players ask for are listed under the map.'
      : ' When you send it, the Trick Jump admins look at it and accept or deny it.');
    await loadScript('replay.js');
    if (!box()) return;
    const call = (m, p, b) => hns.account.call(m, p, b);
    replayView = await window.KTReplay.mountCreator(box(), {
      admin: info.admin,
      loadTriggers: () => call('GET', '/tjcreate/triggers'),
      save: (body) => call('POST', '/tjcreate/tricks', body),
      status: (id) => call('GET', '/tjcreate/tricks/' + encodeURIComponent(id)),
      decide: (id, what, body) => call('POST', `/tjcreate/requests/${encodeURIComponent(id)}/${what}`, body),
      onSaved: (res) => { toast(res.requested ? `${res.name} sent to the admins.` : `Trick ${res.name} saved.`, 'ok'); showRequests(); },
      onDecided: () => { showRequests(); checkCreator(true); }
    });
    if (!box()) { stopReplay(); return; }
    showRequests();
  } catch (err) {
    if (box()) box().innerHTML = `<div class="empty">${esc(cleanError(err))}</div>`;
  }

  // Under the map: TAdmins get the requests to accept or deny; players see their own requests
  async function showRequests() {
    const el = document.getElementById('tc-reqs');
    if (!el) return;
    let r;
    try { r = await hns.account.call('GET', '/tjcreate/requests'); } catch (err) { el.hidden = false; el.innerHTML = `<div class="empty">${esc(cleanError(err))}</div>`; return; }
    if (!document.getElementById('tc-reqs')) return;
    const route = (q) => `<span class="tc-req-route">${esc(q.routeNames)}</span>`;
    const status = (q) => q.status === 'pending' ? '<span class="tc-pill wait">Waiting</span>'
      : q.status === 'accepted' ? `<span class="tc-pill ok">Accepted${q.decidedBy ? ' by ' + esc(q.decidedBy) : ''}</span>`
      : `<span class="tc-pill no">Denied${q.decidedBy ? ' by ' + esc(q.decidedBy) : ''}</span>`;
    el.hidden = false;
    if (r.admin) {
      el.innerHTML = `
        <div class="card-head"><h2>Requested tricks</h2><span class="small muted">${r.pending.length ? r.pending.length + ' waiting' : 'Nothing waiting'}</span></div>
        ${r.pending.length ? r.pending.map((q) => `
          <div class="tc-req">
            <div class="tc-req-main"><b>${esc(q.name)}</b> <span class="muted">Tier ${q.tier} · ${esc(q.map)} · by ${esc(q.by)} · ${esc(when(q.created * 1000))}</span>${route(q)}</div>
            <div class="tc-req-act">
              <button type="button" class="btn primary small" data-look="${q.id}">Look at it</button>
            </div>
          </div>`).join('') : '<div class="empty">When players send tricks, they show up here for you to look at, then accept or deny.</div>'}
        ${r.decided.length ? `<h3 class="tc-req-h">Recently decided</h3>${r.decided.map((q) => `
          <div class="tc-req done"><div class="tc-req-main"><b>${esc(q.name)}</b> <span class="muted">by ${esc(q.by)} · ${esc(when(q.decidedAt * 1000))}</span>${q.reason ? `<span class="tc-req-route">${esc(q.reason)}</span>` : ''}</div>${status(q)}</div>`).join('')}` : ''}`;
      for (const b of el.querySelectorAll('[data-look]')) {
        b.addEventListener('click', () => {
          const q = r.pending.find((x) => String(x.id) === b.dataset.look);
          if (q && replayView && replayView.review) { replayView.review(q); document.getElementById('tc-root').scrollIntoView({ behavior: 'smooth', block: 'start' }); }
        });
      }
    } else {
      el.innerHTML = `
        <div class="card-head"><h2>Your requests</h2><span class="small muted">Tricks you sent to the admins</span></div>
        ${r.mine.length ? r.mine.map((q) => `
          <div class="tc-req done"><div class="tc-req-main"><b>${esc(q.name)}</b> <span class="muted">Tier ${q.tier} · ${esc(q.map)} · ${esc(when(q.created * 1000))}</span>${route(q)}${q.reason ? `<span class="tc-req-route">Why: ${esc(q.reason)}</span>` : ''}</div>${status(q)}</div>`).join('')
        : '<div class="empty">Nothing sent yet. Make a trick above and send it.</div>'}`;
    }
  }
}

// Live Gameplay: everyone on the Trick Jump server in 3D, about a second behind the game.
async function screenTjLive(watch) {
  // the live view gets the whole width: the friends list folds into its rail while you're here
  document.body.classList.add('lv-wide');
  if (window.friendsMakeRoom) window.friendsMakeRoom(true);
  let comparing = false;
  try { comparing = localStorage.getItem('kt_live_compare') === '1'; } catch { /* default off */ }
  view.innerHTML = `
    <section class="page-head lv-head">
      <div><h1>Live Gameplay</h1>
      <p class="sub">Everyone on the Trick Jump server right now, about a second behind the game. Pick who you want to watch.</p></div>
      <div class="rv-group lv-mode" role="group" aria-label="Layout">
        <button type="button" data-lv-mode="live">Live</button><button type="button" data-lv-mode="compare">Compare with a replay</button>
      </div>
    </section>
    <div class="lv-compare" id="lv-compare">
      <section class="card rv lv-card" id="lv-root"><div class="loading">Loading live gameplay…</div></section>
      <section class="card rv lv-rep" id="lv-rep" hidden>
        <div class="lv-rep-top">
          <div class="lv-rep-head">
            <label class="lv-pick"><span>Map</span><select id="lv-rep-map" aria-label="Map"></select></label>
            <label class="lv-pick grow"><span>Trick</span><select id="lv-rep-trick" aria-label="Trick"></select></label>
          </div>
          <div class="lv-rep-info" id="lv-rep-info"></div>
        </div>
        <div id="lv-rep-view"><div class="empty">Pick a map and a trick to play its #1 run next to the live game.</div></div>
      </section>
    </div>
    <p class="rv-help">In Free view, drag to turn and scroll to zoom · Amber = ladder</p>
    <div class="lv-bottom">
      <section class="card lv-chat-card">
        <div class="card-head"><h2>Chat</h2><span class="small muted">With everyone on the server</span></div>
        <div class="lv-chat" id="lv-chat" aria-live="polite"><div class="loading">Loading…</div></div>
        <form class="lv-chat-form" id="lv-chat-form" autocomplete="off">
          <input id="lv-chat-input" maxlength="120" placeholder="Write to the players in game…" aria-label="Chat message">
          <button class="btn primary" type="submit">Send</button>
        </form>
        <p class="lv-chat-note small muted" id="lv-chat-note">Shows in game as <b>From Kaytos.com - your name</b>.</p>
      </section>
      <section class="card lv-done-card">
        <div class="card-head"><h2>Completed tricks</h2><span class="small muted">Latest finishes on the server</span></div>
        <div id="lv-done-list"><div class="loading">Loading…</div></div>
      </section>
    </div>`;
  // chat: messages from the game and from the website, newest at the bottom
  let chatKey = '';
  const showChat = (list) => {
    const box = document.getElementById('lv-chat');
    const key = list.length ? list[list.length - 1].id + ':' + list.length : 'none';
    if (!box || key === chatKey) return;
    chatKey = key;
    const atBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 40;
    box.innerHTML = list.length ? list.map((m) => `
      <div class="lv-msg ${m.from}">
        <span class="lv-src" title="${m.from === 'web' ? 'Sent from the website' : 'Sent in game'}">${m.from === 'web' ? 'Web' : 'Game'}</span>
        <span class="lv-msg-body"><b>${esc(m.name)}</b> ${esc(m.text)}</span>
        <span class="lv-msg-time muted">${esc(new Date(m.at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' }))}</span>
      </div>`).join('') : '<div class="empty small">No messages yet. Say hi!</div>';
    if (atBottom || !box.dataset.seen) { box.scrollTop = box.scrollHeight; box.dataset.seen = '1'; }
  };
  const chatForm = document.getElementById('lv-chat-form');
  const chatInput = document.getElementById('lv-chat-input');
  const signedIn = () => typeof play !== 'undefined' && play && play.account;
  if (!signedIn()) {
    chatInput.disabled = true;
    chatInput.placeholder = 'Sign in through Steam to chat';
    chatForm.querySelector('button').disabled = true;
  }
  chatForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    const text = chatInput.value.trim();
    if (!text || !signedIn()) return;
    const btn = chatForm.querySelector('button');
    btn.disabled = true;
    try {
      await hns.account.call('POST', '/tj/chat', { text });
      chatInput.value = '';
      document.getElementById('lv-chat-note').innerHTML = 'Sent. It shows in game in a second or two as <b>From Kaytos.com - ' + esc(play.account.name) + '</b>.';
    } catch (err) {
      toast(cleanError(err), 'error');
    } finally {
      btn.disabled = false;
      chatInput.focus();
    }
  });
  let doneKey = '';
  const KIND = { record: ['Record', 'rec'], pb: ['PB', 'pb'], first: ['First time', 'first'], run: ['', ''] };
  const showCompleted = (list) => {
    const box = document.getElementById('lv-done-list');
    const key = list.map((r) => r.id).join(',');
    if (!box || key === doneKey) return;
    doneKey = key;
    box.innerHTML = list.length ? list.map((r) => {
      const [label, cls] = KIND[r.kind] || KIND.run;
      return `<div class="row lv-done-row">
        ${tjTier(r.tier)}
        <a class="lv-done-trick ellipsis" href="#/trick/${encodeURIComponent(r.trickId)}">${esc(r.trick)}</a>
        <a class="who" href="#/player/${encodeURIComponent(r.player)}">${avatar(r.name, 'sm', r.avatar)}<span class="ellipsis">${esc(r.name)}</span></a>
        <span class="right tj-time">${esc(tjTime(r.ms))}</span>
        <span class="lv-kind ${cls}">${esc(label)}</span>
        <span class="right muted" style="font-size:13px">${esc(when(r.at))}</span>
      </div>`;
    }).join('') : '<div class="empty">No tricks finished yet.</div>';
  };
  try {
    await loadScript('replay.js');
    const box = document.getElementById('lv-root');
    if (!box) return;
    replayView = await window.KTReplay.mountLive(box, {
      fetchFeed: () => hns.tjLive(),
      onCompleted: showCompleted,
      onChat: showChat,
      watch: watch || null,
      onWatch: (p) => { if (p.id && location.hash.startsWith('#/tj-live')) history.replaceState(null, '', '#/tj-live/' + encodeURIComponent(p.id)); }
    });
    if (!document.getElementById('lv-root')) { stopReplay(); return; }
  } catch (err) {
    const box = document.getElementById('lv-root');
    if (box) box.innerHTML = `<div class="empty">${esc(cleanError(err))}</div>`;
  }
  setupCompare(comparing);
}

// Compare: the live game on the left, a trick's #1 replay on the right.
async function setupCompare(startOn) {
  const wrap = document.getElementById('lv-compare');
  const pane = document.getElementById('lv-rep');
  if (!wrap || !pane) return;
  let tricks = [], loaded = false;
  const mapSel = document.getElementById('lv-rep-map'), trickSel = document.getElementById('lv-rep-trick');
  const mapName = (m) => String(m).replace(/^(hns|rayish|kz|bhop)_/, '').replace(/[-_]/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
  const saved = (() => { try { return JSON.parse(localStorage.getItem('kt_live_compare_pick') || '{}'); } catch { return {}; } })();

  async function loadTricks() {
    if (loaded) return;
    loaded = true;
    try { lastTj = await hns.tj(); } catch { /* keep the last one */ }
    tricks = ((lastTj && lastTj.tricks) || []).filter((t) => t.replay);
    const maps = [...new Set(tricks.map((t) => t.map))];
    if (!maps.length) {
      document.getElementById('lv-rep-view').innerHTML = '<div class="empty">No replays yet. They show up here when someone sets a #1 time.</div>';
      return;
    }
    mapSel.innerHTML = maps.map((m) => `<option value="${esc(m)}">${esc(mapName(m))}</option>`).join('');
    if (saved.map && maps.includes(saved.map)) mapSel.value = saved.map;
    fillTricks(saved.trick);
  }
  function fillTricks(pick) {
    const list = tricks.filter((t) => t.map === mapSel.value).sort((a, b) => a.tier - b.tier || a.name.localeCompare(b.name));
    trickSel.innerHTML = '<option value="">Choose a trick…</option>' + list.map((t) =>
      `<option value="${esc(t.id)}">Tier ${esc(t.tier)} · ${esc(t.name)}${t.record ? ' · ' + esc(tjTime(t.record.timeMs)) : ''}</option>`).join('');
    if (pick && list.some((t) => t.id === pick)) { trickSel.value = pick; playTrick(pick); }
  }
  async function playTrick(id) {
    stopCompare();
    const box = document.getElementById('lv-rep-view'), info = document.getElementById('lv-rep-info');
    try { localStorage.setItem('kt_live_compare_pick', JSON.stringify({ map: mapSel.value, trick: id })); } catch { /* fine */ }
    if (!id) { info.innerHTML = ''; box.innerHTML = '<div class="empty">Pick a trick to play its #1 run.</div>'; return; }
    box.innerHTML = '<div class="loading">Loading the replay…</div>';
    try {
      const rep = await hns.tjReplay(id);
      if (trickSel.value !== id) return;               // picked another one meanwhile
      const st = rep.stats;
      info.innerHTML = `${tjTier(rep.trick.tier)}<a class="lv-rep-name" href="#/trick/${encodeURIComponent(id)}">${esc(rep.trick.name)}</a>
        <span class="muted">#1 by <b>${esc(rep.name)}</b></span><span class="lv-rep-time">${esc(tjTime(rep.timeMs))}</span>
        ${st ? `<span class="muted small">${esc(st.maxSpeed)} u/s${st.strafes != null ? ' · ' + esc(st.strafes) + ' strafes' : ''}${st.sync != null ? ' · ' + esc(st.sync) + '% sync' : ''}</span>` : ''}`;
      box.innerHTML = '';
      compareView = await window.KTReplay.mount(box, rep);
    } catch (err) {
      box.innerHTML = `<div class="empty">${esc(cleanError(err))}</div>`;
    }
  }
  mapSel.addEventListener('change', () => { stopCompare(); fillTricks(); playTrick(''); });
  trickSel.addEventListener('change', () => playTrick(trickSel.value));

  function setMode(on) {
    wrap.classList.toggle('on', on);
    pane.hidden = !on;

    document.querySelectorAll('[data-lv-mode]').forEach((b) => b.classList.toggle('on', (b.dataset.lvMode === 'compare') === on));
    try { localStorage.setItem('kt_live_compare', on ? '1' : '0'); } catch { /* fine */ }
    if (on) { if (loaded && tricks.length) fillTricks((JSON.parse(localStorage.getItem('kt_live_compare_pick') || '{}') || {}).trick); else loadTricks(); } else { stopCompare(); trickSel.value = ''; document.getElementById('lv-rep-info').innerHTML = ''; document.getElementById('lv-rep-view').innerHTML = '<div class="empty">Pick a map and a trick to play its #1 run next to the live game.</div>'; }
  }
  document.querySelectorAll('[data-lv-mode]').forEach((b) => b.addEventListener('click', () => setMode(b.dataset.lvMode === 'compare')));
  setMode(!!startOn);
}

async function screenTrick(id) {
  const t = await hns.tjTrick(id);
  if (!t) {
    view.innerHTML = `<a class="back" href="#/tj">${ICON_BACK}Trick Jump</a><div class="empty">This trick could not be found.</div>`;
    return;
  }
  const rec = t.top[0];
  const tiles = [
    ['Record', rec ? tjTime(rec.timeMs) : '–', rec ? 'by ' + rec.name : 'Nobody yet'],
    ['Completed by', t.players, t.players === 1 ? 'player' : 'players'],
    ['Runs', t.runs, 'all finishes'],
    ['Triggers', t.route.length, 'in this route']
  ].map(([k, v, n]) => `<div class="card tile"><span class="k">${esc(k)}</span><span class="v">${esc(v)}</span><span class="n ellipsis">${esc(n)}</span></div>`).join('');

  const top = t.top.map((r) => `
    <a class="row tj-top${placeCls(r.rank)}" href="#/player/${encodeURIComponent(r.id)}">
      <span class="rank-no">${esc(r.rank)}</span>
      <span class="who">${avatar(r.name, false, r.avatar)}<span class="names"><span class="ellipsis" style="font-weight:600">${esc(r.name)}</span><span class="steam">${esc(when(r.date))} · ${esc(r.runs)} ${r.runs === 1 ? 'run' : 'runs'}</span></span></span>
      <span class="right tj-time big"><span class="tj-time-line">${esc(tjTime(r.timeMs))}${r.rank === 1 && t.replay && t.replay.watchable ? `<span class="tj-watch" data-href="#/replay/${encodeURIComponent(t.id)}" title="Watch the #1 run in 3D">▶</span>` : ''}</span>${runStats(r.stats, true)}</span>
      <span class="right muted">${r.rank > 1 && rec ? '+' + esc(tjTime(r.timeMs - rec.timeMs)) : ''}</span>
    </a>`).join('');

  const done = t.completedBy.map((p) => `
    <a class="row tj-done" href="#/player/${encodeURIComponent(p.id)}">
      <span class="who who-inline">${avatar(p.name, 'sm', p.avatar)}<span class="ellipsis" style="font-weight:500">${esc(p.name)}</span></span>
      <span class="right num">#${esc(p.rank)}</span>
      <span class="right tj-time">${esc(tjTime(p.best))}</span>
      <span class="right muted num">${esc(p.runs)}</span>
      <span class="right muted" style="font-size:13px">${esc(when(p.first))}</span>
    </a>`).join('');

  const recent = t.recent.map((r) => `
    <a class="row tj-run" href="#/player/${encodeURIComponent(r.id)}">
      <span class="who who-inline">${avatar(r.name, 'sm', r.avatar)}<span class="ellipsis">${esc(r.name)}</span></span>
      <span class="right tj-time">${esc(tjTime(r.timeMs))}${runStats(r.stats, true)}</span>
      <span class="right muted" style="font-size:13px">${esc(when(r.date))}</span>
    </a>`).join('');

  const steps = t.route.map((r, i) => `
    <li class="tj-node${i === 0 ? ' start' : i === t.route.length - 1 ? ' end' : ''}">
      <span class="tj-node-no">${i === 0 ? 'Start' : i === t.route.length - 1 ? 'Finish' : i}</span>
      <span class="tj-node-name">${esc(r)}</span>
    </li>`).join('');

  view.innerHTML = `
    <a class="back" href="#/tj/${esc(t.tier)}/${encodeURIComponent(t.map)}">${ICON_BACK}Tricks · ${esc(t.map)} · Tier ${esc(t.tier)}</a>
    <section class="tj-head" style="--tc:${tjColor(t.tier)}">
      <div class="titles">
        <div class="name-line">${tjTier(t.tier, true)}<h1>${esc(t.name)}</h1></div>
        <div class="sub">${esc(t.map)}${t.creator ? ' · made by ' + esc(t.creator) : ''}${t.created ? ' · ' + esc(dayFmt.format(new Date(t.created))) : ''}</div>
      </div>
      ${t.replay && t.replay.watchable ? `<a class="btn primary rv-watch" href="#/replay/${encodeURIComponent(t.id)}"><svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 5v14l11-7z"/></svg>Watch the #1 run</a>` : ''}
    </section>
    <section class="card tj-path" aria-label="Route">
      <div class="overline">Route · touch every trigger in this order</div>
      <ol class="tj-nodes">${steps}</ol>
    </section>
    <section class="tiles" aria-label="Stats">${tiles}</section>
    <div class="cols">
      <section class="card list wide" aria-label="Top 10">
        <div class="card-head"><h2>Top 10</h2><span class="small">Best run per player, with its speed, strafes and sync</span></div>
        ${top || '<div class="empty">Nobody has done this trick yet. Be the first!</div>'}
      </section>
      <section class="card list narrow" aria-label="Latest runs">
        <div class="card-head"><h2>Latest runs</h2></div>
        ${recent || '<div class="empty">No runs yet.</div>'}
      </section>
    </div>
    <section class="card list" aria-label="Completed by">
      <div class="card-head"><h2>Completed by</h2><span class="small">${esc(t.players)} ${t.players === 1 ? 'player' : 'players'}, in the order they first did it</span></div>
      <div class="row tj-done head"><span>Player</span><span class="right">Rank</span><span class="right">Best</span><span class="right">Runs</span><span class="right">First done</span></div>
      ${done || '<div class="empty">Nobody yet.</div>'}
    </section>`;
}

// Trick Jump part of a player profile.
function tjProfileCard(tj) {
  if (!tj) return '';
  const rows = tj.tricks.slice(0, 12).map((r) => `
    <a class="row tj-ptrick" href="#/trick/${encodeURIComponent(r.trickId)}">
      <span style="display:flex;align-items:center;gap:10px;min-width:0">${tjTier(r.tier)}<span class="ellipsis" style="font-weight:500">${esc(r.name)}</span></span>
      <span class="right num${r.rank === 1 ? ' tj-first' : ''}">#${esc(r.rank)}</span>
      <span class="right tj-time">${esc(tjTime(r.best))}</span>
      <span class="right muted num">${esc(r.runs)}</span>
    </a>`).join('');
  return `
    <section class="card list" aria-label="Trick Jump">
      <div class="card-head"><h2>Trick Jump</h2><a class="small" href="#/tj">All tricks</a></div>
      <div class="tj-psum">
        <div><span class="k">Completed</span><span class="v">${esc(tj.completed)}<span class="muted">/${esc(tj.total)}</span></span></div>
        <div><span class="k">Points</span><span class="v">${esc(tj.points)}</span></div>
        <div><span class="k">Records</span><span class="v">${esc(tj.records)}</span></div>
      </div>
      <div class="row tj-ptrick head"><span>Trick</span><span class="right">Rank</span><span class="right">Best</span><span class="right">Runs</span></div>
      ${rows}
    </section>`;
}

async function screenPlayers() {
  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>Players</h1><div class="sub">Everyone who has joined the server shows up here automatically.</div></div></div>
    <div class="search">
      <label for="search">Search by name or SteamID</label>
      <div class="box">${ICON_SEARCH}<input id="search" type="search" placeholder="e.g. ghost or STEAM_0:1:" autocomplete="off" spellcheck="false"></div>
    </div>
    <section class="card" style="overflow:hidden" aria-label="Results">
      <div class="scroll"><div style="min-width:760px">
        <div class="row prow head"><span>Player</span><span class="right">Mixes</span><span class="right">W / L</span><span class="right">Win rate</span><span class="right">Avg survive</span><span class="right">K / D</span><span class="right">Last seen</span></div>
        <div id="results"></div>
      </div></div>
    </section>`;

  const input = document.getElementById('search');
  const results = document.getElementById('results');
  let token = 0;

  async function run() {
    const mine = ++token;
    const list = await hns.players(input.value);
    if (mine !== token) return;
    results.innerHTML = list.map((p) => `
      <a class="row prow" href="#/player/${encodeURIComponent(p.id)}">
        <span class="who">${avatar(p.name, false, p.avatar)}<span class="names"><span class="ellipsis" style="font-weight:600">${esc(p.name)}</span><span class="steam">${esc(p.steam)}</span></span></span>
        <span class="right num">${esc(p.mixes)}</span>
        <span class="right num">${esc(p.wins)} / ${esc(p.losses)}</span>
        <span class="right num" style="font-weight:600">${esc(pct(p.winRate))}</span>
        <span class="right num">${esc(mmss(p.avgSurv))}</span>
        <span class="right num">${esc(p.kd.toFixed(2))}</span>
        <span class="right ${p.lastSeen === 'now' ? 'seen-now' : 'muted'}" style="font-size:13px">${p.lastSeen === 'now' ? 'Online now' : esc(when(p.lastSeen))}</span>
      </a>`).join('') || '<div class="empty">No player matches that search.</div>';
  }

  let timer = null;
  input.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(run, 150); });
  await run();
  input.focus();
}

async function screenPlayer(id) {
  const p = await hns.player(id);
  if (!p) {
    view.innerHTML = `<a class="back" href="#/players">${ICON_BACK}All players</a><div class="empty">This player could not be found.</div>`;
    return;
  }
  const tiles = [
    ['Mixes', p.mixes, `${p.wins} won · ${p.losses} lost`],
    ['Win rate', pct(p.winRate), 'Mixes won'],
    ['Avg survive', mmss(p.avgSurv), 'Per round as TT'],
    ['K / D', p.kd.toFixed(2), `${p.kills} kills · ${p.deaths} deaths`],
    ['Stabs', p.stabsPerMix.toFixed(1), 'Per mix'],
    ['Flash time', p.flashPerMix.toFixed(1) + 's', 'CTs blinded per mix'],
    ['Ownages', p.ownages, 'All time'],
    ['Best survive', mmss(p.bestSurv), p.fullRounds == null ? 'Longest round as TT' : p.fullRounds ? `Full round, ${p.fullRounds} times` : 'No full rounds yet']
  ].map(([k, v, n]) => `<div class="card tile"><span class="k">${esc(k)}</span><span class="v">${esc(v)}</span><span class="n">${esc(n)}</span></div>`).join('');

  const last10 = p.recent.slice(0, 10).reverse();
  const maxSurv = Math.max(60, ...last10.map((m) => m.avgSurv));
  const bars = last10.map((m) => `
    <div class="bar"><span>${esc(mmss(m.avgSurv))}</span><div style="height:${Math.round((m.avgSurv / maxSurv) * 120)}px;background:${m.won ? 'var(--b)' : '#3a414d'}"></div></div>`).join('');

  const recent = p.recent.slice(0, 8).map((m) => `
    <a class="row row-recent" href="#/match/${encodeURIComponent(m.matchId)}">
      <span class="wl ${m.won ? 'w' : 'l'}" aria-label="${m.won ? 'Won' : 'Lost'}">${m.won ? 'W' : 'L'}</span>
      <span style="display:flex;flex-direction:column;min-width:0"><span class="ellipsis" style="font-weight:500">${esc(m.map)}</span><span class="muted" style="font-size:12px">${esc(when(m.date))}</span></span>
      <span class="right num">${esc(mmss(m.avgSurv))}</span>
      <span class="right muted">${esc(m.kills)} / ${esc(m.deaths)}</span>
      <span class="right muted">${esc(m.stabs)}</span>
    </a>`).join('');

  const rk = p.ranked || null;
  const rankCard = (label, side, r) => {
    const t = tierOf(r.rating);
    const placed = r.matches >= PLACEMENT;
    return `
      <a class="card rank-card" href="#/ranked/${side}" style="--tc:${placed ? t.color : 'var(--faint)'}">
        <span class="overline">${esc(label)}</span>
        <span class="rank-big">${esc(r.rating)}</span>
        ${tierBadge(r.rating, r.matches)}
        <span class="sub" style="font-size:13px">${r.matches
          ? `${r.rank ? '#' + esc(r.rank) + ' on the server · ' : ''}Peak ${esc(r.peak)} · ${esc(r.matches)} ${r.matches === 1 ? 'mix' : 'mixes'}`
          : 'No rated mixes on this side yet'}</span>
      </a>`;
  };
  const du = p.duel || null;
  const duelCard = du ? (() => {
    const t = tierOf(du.rating);
    const placed = du.matches >= PLACEMENT;
    return `
      <a class="card rank-card" href="#/duel" style="--tc:${placed ? t.color : 'var(--faint)'}">
        <span class="overline">1v1 Elo</span>
        <span class="rank-big">${esc(du.rating)}</span>
        ${tierBadge(du.rating, du.matches)}
        <span class="sub" style="font-size:13px">${du.matches
          ? `${du.rank ? '#' + esc(du.rank) + ' · ' : ''}${esc(du.wins)}W–${esc(du.losses)}L (${pctTxt(du.wins / du.matches)}) · Peak ${esc(du.peak)}`
          : 'No 1v1 mixes yet'}</span>
      </a>`;
  })() : '';
  const duelHistory = du && du.history.length ? du.history.map((c) => `
    <a class="row row-dhist" href="#/match/${encodeURIComponent(c.matchId)}">
      <span style="display:flex;flex-direction:column;min-width:0"><span class="ellipsis" style="font-weight:500">vs ${esc(c.opponent.name)}</span><span class="muted" style="font-size:12px">${esc(c.map)} · ${esc(when(c.date))}</span></span>
      <span><span class="result-tag ${c.won ? 'w' : 'l'}">${c.won ? 'WIN' : 'LOSS'}</span></span>
      <span class="right"><span class="chg"><span class="num">${esc(c.after)}</span>${delta(c.after - c.before)}</span></span>
    </a>`).join('') : '';
  const rankHistory = rk ? rk.history.map((c) => `
    <a class="row row-rhist" href="#/match/${encodeURIComponent(c.matchId)}">
      <span style="display:flex;flex-direction:column;min-width:0"><span class="ellipsis" style="font-weight:500">${esc(c.map)}</span><span class="muted" style="font-size:12px">${esc(when(c.date))}</span></span>
      <span class="right">${changeCell(c.t)}</span>
      <span class="right">${changeCell(c.ct)}</span>
    </a>`).join('') : '';

  const s64 = steam64(p.steam);
  view.innerHTML = `
    <a class="back" href="#/players">${ICON_BACK}All players</a>
    <section class="profile-head" aria-label="Player" data-steamid="${esc(p.steam)}">
      ${avatar(p.name, true, p.avatar)}
      <div class="titles">
        <div class="name-line"><h1>${esc(p.name)}</h1>${p.online ? '<span class="pill on"><span class="dot"></span>On the server</span>' : ''}</div>
        <div class="sub">${esc(p.steam)}${p.firstSeen ? ' · First seen ' + esc(dayFmt.format(new Date(p.firstSeen))) : ''}</div>
      </div>
      ${s64 ? `<a class="btn ghost" href="#" data-steam="${esc(s64)}">${ICON_EXT}Steam profile</a>` : ''}
    </section>
    ${rk ? `<section class="rank-cards" aria-label="Ranked">${rankCard('5v5 · T Elo', 't', rk.t)}${rankCard('5v5 · CT Elo', 'ct', rk.ct)}${duelCard}</section>` : ''}
    <section class="tiles" aria-label="Stats">${tiles}</section>
    <div class="cols">
      <section class="card chart" aria-label="Survive time per mix">
        <div style="display:flex;justify-content:space-between;align-items:baseline"><h2>Avg survive per mix</h2><span class="sub" style="font-size:13px">Last ${last10.length} mixes</span></div>
        <div class="bars" role="img" aria-label="Average survive time per round as TT over the last ${last10.length} mixes">${bars}</div>
        <div class="legend"><span><i style="background:var(--b)"></i>Won</span><span><i style="background:#3a414d"></i>Lost</span></div>
      </section>
      <section class="card list wide" aria-label="Recent mixes">
        <div class="card-head"><h2>Recent mixes</h2></div>
        <div class="row row-recent head"><span></span><span></span><span class="right">Survive</span><span class="right">K / D</span><span class="right">Stabs</span></div>
        ${recent || '<div class="empty">No mixes yet.</div>'}
      </section>
    </div>
    ${rk ? `
    <section class="card list" aria-label="Rating history">
      <div class="card-head"><h2>Rating history</h2><span class="small">5v5 rating after each mix</span></div>
      <div class="row row-rhist head"><span>Mix</span><span class="right">T Elo</span><span class="right">CT Elo</span></div>
      ${rankHistory || '<div class="empty">No rated mixes yet.</div>'}
    </section>` : ''}
    ${duelHistory ? `
    <section class="card list" aria-label="1v1 results">
      <div class="card-head"><h2>1v1 results</h2><a class="small" href="#/duel">1v1 leaderboard</a></div>
      ${duelHistory}
    </section>` : ''}
    ${tjProfileCard(p.tj)}`;
}

async function screenSettings() {
  const source = await hns.dataSource();
  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>Settings</h1><div class="sub">Saved on this computer only.</div></div></div>
    <form class="card form" id="settings" autocomplete="off">
      <div class="field">
        <label for="server">Server address</label>
        <span class="hint">The IP and port players use to connect, for example 123.45.67.89:27015. Leave empty to use the address the KAYTOS service reports.</span>
        <input id="server" name="server" value="${esc(config.server)}" placeholder="123.45.67.89:27015" spellcheck="false">
      </div>
      <div class="actions">
        <button class="btn primary" type="submit">Save</button>
        <button class="btn ghost" type="button" id="test">Test connection</button>
        <span class="result" id="result" role="status"></span>
      </div>
    </form>
    <section class="card form" aria-label="App version">
      <div class="field">
        <label>Version</label>
        <span class="hint">KAYTOS ${esc(appVersion)}. Updates install with one click from the sidebar when a new version is out.</span>
      </div>
      <div class="actions">
        <button class="btn ghost" type="button" id="check-update">Check for updates</button>
        <span id="update-result"></span>
      </div>
    </section>
    <form class="card form" id="service" autocomplete="off">
      <div class="field">
        <label for="api">KAYTOS service</label>
        <span class="hint">${source === 'service' ? 'Connected: stats and the admin page come from the KAYTOS service.' : 'Showing sample data. Real stats appear once the KAYTOS service is connected.'} Only change this if an admin asks you to.</span>
        <input id="api" name="api" value="${esc(config.api)}" placeholder="Built-in address" spellcheck="false">
      </div>
      <div class="actions">
        <button class="btn ghost" type="submit">Save</button>
        <span class="result" id="api-result" role="status"></span>
      </div>
    </form>`;

  document.getElementById('service').addEventListener('submit', async (e) => {
    e.preventDefault();
    const value = document.getElementById('api').value.trim();
    const out = document.getElementById('api-result');
    if (value && !/^https?:\/\/\S+$/.test(value)) {
      out.className = 'result bad';
      out.textContent = 'The address should start with https://';
      return;
    }
    config = await hns.setConfig({ api: value });
    out.className = 'result ok';
    out.textContent = 'Saved.';
    refreshAdminLink();
  });

  document.getElementById('update-result').replaceWith(updateResultLine());
  document.getElementById('check-update').addEventListener('click', async () => {
    renderUpdate({ ...updateState, status: 'checking' });
    renderUpdate(await hns.checkForUpdate());
  });

  const form = document.getElementById('settings');
  const result = document.getElementById('result');
  const input = document.getElementById('server');

  async function save() {
    config = await hns.setConfig({ server: input.value });
    input.value = config.server;
  }

  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    await save();
    result.className = 'result ok';
    result.textContent = 'Saved.';
    refreshLive();
  });

  document.getElementById('test').addEventListener('click', async () => {
    await save();
    if (!config.server && !(await hns.serverAddress())) {
      result.className = 'result bad';
      result.textContent = 'Enter an address first.';
      return;
    }
    result.className = 'result';
    result.textContent = 'Asking the server…';
    const live = await refreshLive();
    if (live && live.ok) {
      result.className = 'result ok';
      result.textContent = `Connected: ${live.name} · ${live.map} · ${live.players}/${live.maxPlayers} players`;
    } else {
      result.className = 'result bad';
      result.textContent = live && live.message ? 'No reply: ' + live.message : 'No reply from the server.';
    }
  });
}

// ---------------------------------------------------------------------------
// Updates
// ---------------------------------------------------------------------------

const updateCard = document.getElementById('update-card');
let updateState = { status: 'idle' };

function renderUpdate(state) {
  updateState = state || updateState;
  const s = updateState;
  let html = '';
  if (s.status === 'available') {
    html = `<div class="title">Update available</div>
      <div class="small">Version ${esc(s.version)} is ready.</div>
      <button class="btn primary" type="button" data-update>Update</button>`;
  } else if (s.status === 'downloading') {
    html = `<div class="title">Updating… ${esc(s.percent || 0)}%</div>
      <div class="progress" role="progressbar" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${esc(s.percent || 0)}"><div style="width:${Number(s.percent) || 0}%"></div></div>
      <div class="small">The app restarts by itself when done.</div>`;
  } else if (s.status === 'installing') {
    html = `<div class="title">Restarting…</div><div class="small">Opening version ${esc(s.version)}.</div>`;
  } else if (s.status === 'error' && s.version) {
    html = `<div class="title">Update failed</div>
      <div class="small">${esc(s.message)}</div>
      <button class="btn ghost" type="button" data-update>Try again</button>`;
  }
  updateCard.innerHTML = html;
  updateCard.hidden = !html;
  const settingsLine = document.getElementById('update-result');
  if (settingsLine) settingsLine.replaceWith(updateResultLine());
}

function updateResultLine() {
  const span = document.createElement('span');
  span.id = 'update-result';
  span.setAttribute('role', 'status');
  const s = updateState;
  const map = {
    checking: ['result', 'Checking…'],
    latest: ['result ok', 'You have the newest version.'],
    available: ['result ok', `Version ${s.version} is available. Press Update in the sidebar.`],
    downloading: ['result', `Updating… ${s.percent || 0}%`],
    installing: ['result', 'Restarting…'],
    error: ['result bad', s.message || 'Could not check right now.'],
    dev: ['result', s.message || '']
  };
  const [cls, text] = map[s.status] || ['result', ''];
  span.className = cls;
  span.textContent = text;
  return span;
}

document.addEventListener('click', (e) => {
  if (e.target.closest('[data-update]')) {
    hns.startUpdate();
  }
});

hns.onUpdate(renderUpdate);

// ---------------------------------------------------------------------------
// Router
// ---------------------------------------------------------------------------

// One page load at a time; if the user moves on meanwhile, load the newest
// page right after, so a slow page can never paint over the current one.
let routing = false;
let routeAgain = false;

async function route(quiet) {
  if (routing) {
    routeAgain = true;
    return;
  }
  routing = true;
  try {
    await loadPage(quiet === true);
  } finally {
    routing = false;
    if (routeAgain) {
      routeAgain = false;
      route();
    }
  }
}

async function loadPage(quiet) {
  stopLiveMix();
  stopPlayView();
  stopInventory();
  stopReplay();
  if (typeof pzStop === 'function') pzStop();
  if (typeof hubStop === 'function') hubStop();
  const hash = location.hash || '#/start';
  const [, page, arg, arg2] = hash.split('/');
  checkCreator();
  // Each section (HNS Matches / Trick Jump) has its own pages: follow the page.
  if (TJ_PAGES.includes(page) && game !== 'tj' && !GAMES[game].soon) setGame('tj');
  if (HNS_PAGES.includes(page) && game === 'tj') {
    if (page === 'home' || !page) { location.hash = '#/tj-home'; return; }
    setGame('cs16');
  }
  document.body.dataset.page = page || 'home';
  const navKey = page === 'prize' || page === 'teams' ? 'cash' : page === 'duel' ? 'ranked' : page === 'match' ? 'matches' : page === 'player' ? (game === 'tj' ? '' : 'players') : page === 'login' ? 'admin' : (page === 'trick' || page === 'replay') ? 'tj' : page;
  document.querySelectorAll('[data-nav]').forEach((a) => {
    a.classList.toggle('active', a.dataset.nav === navKey);
    if (a.dataset.nav === navKey) a.setAttribute('aria-current', 'page'); else a.removeAttribute('aria-current');
  });

  if (!quiet) view.innerHTML = '<div class="loading">Loading…</div>';
  try {
    const soonKey = page === 'match' ? 'matches' : page === 'player' ? 'players' : page === 'login' ? 'admin' : TJ_PAGES.includes(page) ? 'tj' : (SOON_PAGES[page] ? page : 'home');
    if (page === 'games') await screenGames();
    else if (GAMES[game].soon && page !== 'settings' && page !== 'start') screenComingSoon(soonKey);
    else switch (page) {
      case 'start': await screenStart(); break;
      case 'play': screenPlay(); break;
      case 'cash': await screenCash(arg); break;
      case 'prize': await screenPrize(decodeURIComponent(arg || '')); break;
      case 'teams': await screenTeams(); break;
      case 'matches': await screenMatches(); break;
      case 'match': await screenMatch(decodeURIComponent(arg || '')); break;
      case 'players': await screenPlayers(); break;
      case 'ranked': await screenRanked(arg === 'ct' ? 'ct' : 't'); break;
      case 'duel': await screenDuel(); break;
      case 'tj': await screenTj(arg, decodeURIComponent(arg2 || '')); break;
      case 'tj-ranked': await screenTjRanked(); break;
      case 'inventory': screenInventory(arg, decodeURIComponent(arg2 || '')); break;
      case 'tj-home': await screenTjHome(); break;
      case 'tj-leaders': await screenTjLeaders(); break;
      case 'trick': await screenTrick(decodeURIComponent(arg || '')); break;
      case 'replay': await screenReplay(decodeURIComponent(arg || '')); break;
      case 'tj-live': await screenTjLive(decodeURIComponent(arg || '')); break;
      case 'tj-create': await screenTjCreate(); break;
      case 'mix-live': await screenMixLive(); break;
      case 'player': await screenPlayer(decodeURIComponent(arg || '')); break;
      case 'settings': await screenSettings(); break;
      case 'login': await screenLogin(); break;
      case 'admin': await screenAdmin(arg || (game === 'tj' ? 'tj' : 'players')); break;
      default: await screenHome();
    }
  } catch (err) {
    view.innerHTML = `
      <section class="card form" style="max-width:560px">
        <div class="field"><label>Could not load this page</label><span class="hint">${esc(cleanError(err))}</span></div>
        <div class="actions"><button class="btn ghost" type="button" data-retry>Try again</button><a class="btn ghost" href="#/settings">Settings</a></div>
      </section>`;
  }
  if (!quiet) window.scrollTo(0, 0);
}

// Join and Steam buttons go through the app so only safe links open.
// Errors from the app's background process arrive wrapped; show only the message.
function cleanError(err) {
  return String((err && err.message) || err || 'Unknown error').replace(/^Error invoking remote method '[^']+': (Error: )?/, '');
}

document.addEventListener('click', (e) => {
  if (e.target.closest('[data-retry]')) {
    route();
    return;
  }
  const join = e.target.closest('[data-join]');
  if (join) {
    e.preventDefault();
    hns.openExternal('steam://connect/' + join.dataset.join);
    return;
  }
  const steam = e.target.closest('[data-steam]');
  if (steam) {
    e.preventDefault();
    hns.openExternal('https://steamcommunity.com/profiles/' + steam.dataset.steam);
  }
});

window.addEventListener('hashchange', route);

// Starts once every script (app.js, admin.js, play.js) has loaded.
window.addEventListener('DOMContentLoaded', async function start() {
  config = await hns.getConfig();
  const upd = await hns.updateState();
  appVersion = upd.current;
  renderUpdate(upd);
  renderGameSwitch();
  renderSideStatus();
  await refreshAdminLink();
  await playerGate();   // Steam sign-in first; shows the sign-in screen when signed out
  if (!savedGame()) setGame('cs16');  // first start: HNS, landing on Home
  await route();
  // Keep the player count fresh.
  setInterval(async () => {
    try {
      if (lm.poll) return; // the live mix view refreshes itself
      if (GAMES[game].soon || (location.hash || '').startsWith('#/games')) return;
      const h = location.hash || '#/home';
      if (document.activeElement && /^(INPUT|SELECT|TEXTAREA)$/.test(document.activeElement.tagName)) return; // don't redraw while typing
      if (view.querySelector('details[open], dialog[open], form.dirty')) return; // or while something is open
      if (h.startsWith('#/cash') || h.startsWith('#/prize') || h.startsWith('#/teams')) return; // these pages refresh themselves, gently
      if (h.startsWith('#/tj-live') || h.startsWith('#/tj-create')) {
        // Live Gameplay keeps itself up to date; the trick creator must not lose a half-made route: redrawing it would reset the view and camera
        try { lastTj = await hns.tj(); } catch { /* keep the last one */ }
        renderSideStatus();
      } else if (h.startsWith('#/home') || h.startsWith('#/tj')) {
        // Light refresh of the home card without losing scroll position.
        const y = window.scrollY;
        await route(true);
        window.scrollTo(0, y);
      } else if (game === 'tj') {
        try { lastTj = await hns.tj(); } catch { /* keep the last one */ }
        renderSideStatus();
      } else {
        await refreshLive();
      }
    } catch { /* the next refresh tries again */ }
  }, 30000);
});
