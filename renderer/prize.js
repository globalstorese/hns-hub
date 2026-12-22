'use strict';

/* global hns, view, esc, avatar, route, cleanError, toast, play */

// ---------------------------------------------------------------------------
// Cash Matches, Scramble Money Matches and Teams.
//   #/cash            the list (scrambles and cash matches), your winnings, admin tools
//   #/cash/requests   admin: payout requests, one per won match
//   #/prize/<id>      one match: sign-ups, the lobby (teams placed one by one, map spin),
//                     join the server, live, and the result with the PayPal form
//   #/teams           your team, invites, create a team
// The service decides everything; these pages show it and send the buttons.
// ---------------------------------------------------------------------------

const pz = {
  timer: null,     // page refresh
  anim: null,      // lobby animation
  data: null,
  offset: 0,       // service clock minus ours, seconds
  watch: null,     // the small check on every page
  lastActive: '',
  myTeam: null
};

const PZ_ICON = {
  cash: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="2.5" y="6" width="19" height="12" rx="2"/><circle cx="12" cy="12" r="2.8"/><path d="M6 9.5v5M18 9.5v5"/></svg>',
  dice: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="3.5" y="3.5" width="17" height="17" rx="3"/><circle cx="8.5" cy="8.5" r="1.2"/><circle cx="15.5" cy="15.5" r="1.2"/><circle cx="12" cy="12" r="1.2"/></svg>',
  team: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="9" cy="8" r="3.2"/><path d="M3 19c.8-3.4 3.2-5 6-5s5.2 1.6 6 5"/><circle cx="17" cy="9" r="2.4"/><path d="M15.5 14.2c2.6-.3 4.6 1.2 5.5 4.3"/></svg>',
  trophy: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M8 4h8v5a4 4 0 0 1-8 0zM8 6H4.5a3.5 3.5 0 0 0 4 4M16 6h3.5a3.5 3.5 0 0 1-4 4M12 13v4M8 20h8M9.5 17h5"/></svg>',
  play: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 4l12 8-12 8z"/></svg>',
  check: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>',
  copy: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V5a1 1 0 0 0-1-1H5a1 1 0 0 0-1 1v10a1 1 0 0 0 1 1h3"/></svg>',
  crown: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 8l4.5 4L12 5l4.5 7L21 8l-2 11H5z"/></svg>',
  jump: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 19h4M17 19h4M5 17c3-9 11-9 14 0"/><circle cx="12" cy="6" r="1.8"/></svg>'
};

const PZ_STATE = {
  open: 'Signing up', lobby: 'Lobby', waiting: 'Waiting for the server', server: 'Join the server',
  playing: 'Live', done: 'Finished', canceled: 'Canceled'
};
const PZ_MAP_IMG = { 'brick-world': 'img/bg-brick-world.jpg', ruins: 'img/bg-ruins.jpg' };

const pzNow = () => Date.now() / 1000 + pz.offset;
const pzCall = (method, path, body) => hns.account.call(method, path, body);

function pzStop() {
  clearInterval(pz.timer); pz.timer = null;
  clearInterval(pz.anim); pz.anim = null;
  pzLiveOff();
}

// The 3D live view (30 s behind the game) under a match that is being played. It lives outside
// the part of the page that refreshes, so its delay buffer is never thrown away.
function pzLiveOff() {
  if (pz.live) { try { pz.live.destroy(); } catch { /* gone */ } pz.live = null; }
  const w = document.getElementById('pz-live-wrap');
  if (w) w.innerHTML = '';
  pz.liveFor = 0;
}
async function pzLiveSync() {
  const d = pz.data;
  const wrap = document.getElementById('pz-live-wrap');
  if (!wrap) return;
  if (!d || d.state !== 'playing') { if (pz.liveFor) pzLiveOff(); return; }
  if (pz.liveFor === d.id) return;
  pz.liveFor = d.id;
  wrap.innerHTML = `<section class="card pz-livecard"><div class="pz-box-head"><h2>${PZ_ICON.play}Watch live</h2>
      <span class="muted small">Shown 30 seconds after it happens, so it can't be used to see where players are.</span></div><div id="pz-live"></div></section>`;
  try {
    await loadScript('replay.js');
    const box = document.getElementById('pz-live');
    if (!box || pz.liveFor !== d.id) return;
    pz.live = await window.KTReplay.mountMixLive(box, { fetchFeed: () => hns.mixLive(), delay: 30 });
  } catch (err) {
    const box = document.getElementById('pz-live');
    if (box) box.innerHTML = `<div class="empty">${esc(cleanError(err))}</div>`;
  }
}

function pzSigned() {
  if (play && play.account) return true;
  view.innerHTML = `<section class="card form" style="max-width:560px"><div class="field"><label>Sign in first</label>
    <span class="hint">Cash Matches and Teams use your Steam account.</span></div>
    <div class="actions"><a class="btn primary" href="#/play">Sign in through Steam</a></div></section>`;
  return false;
}

function pzMapName(name) {
  const m = /^([a-z0-9]+)_(.+)$/i.exec(name || '');
  return (m ? m[2] : name || '').replace(/[_-]+/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
}
function pzMapArt(name, cls) {
  const key = Object.keys(PZ_MAP_IMG).find((k) => String(name).toLowerCase().includes(k));
  let h = 0;
  for (const ch of String(name)) h = (h * 31 + ch.charCodeAt(0)) % 360;
  return `<span class="pz-map-art ${cls || ''}" style="--h:${h}${key ? `;--img:url(${PZ_MAP_IMG[key]})` : ''}"><span>${esc(pzMapName(name))}</span></span>`;
}

function pzTeamLabel(d, team) {
  if (d.kind === 'cash') {
    const t = team === 1 ? d.teamA : d.teamB;
    return t ? t.name : 'Open slot';
  }
  return team === 1 ? 'Team A' : 'Team B';
}

async function pzAct(btn, method, path, body, okText) {
  if (btn) btn.disabled = true;
  try {
    const r = await pzCall(method, path, body);
    if (okText) toast(okText, 'ok');
    return r || true;
  } catch (err) {
    toast(cleanError(err), 'error');
    return null;
  } finally {
    if (btn) btn.disabled = false;
  }
}

// ---------------------------------------------------------------------------
// The list
// ---------------------------------------------------------------------------

async function screenCash(arg) {
  pzStop();
  if (!pzSigned()) return;
  if (arg === 'requests') return screenPrizeRequests();
  const d = await pzCall('GET', '/prize');
  pz.offset = d.now - Date.now() / 1000;
  // The header and the admin form are drawn once; only the lists below refresh, so an
  // open form, what you typed and where you scrolled stay as they are.
  view.innerHTML = `
    <div class="page-head pzx-head"><div class="titles"><div class="pzx-eyebrow">PRIZE MATCHES · FREE TO JOIN</div><h1>Cash<br>Matches</h1>
      <div class="sub">Put up by KAYTOS. The 5 winners split the prize. Leave a prize match and you are out of them for 24 hours, doubling every time.</div></div>
      <div class="btns"><a class="btn ghost" href="#/teams">${d.myTeam ? esc(d.myTeam.name) + ' · my team' : 'Make a team'}</a>
      ${d.admin ? `<a class="btn pzx-white" href="#/cash/requests">Prize requests</a>` : ''}</div></div>
    ${d.admin ? pzCreateForm() : ''}
    <div id="pz-dyn" class="pz-dyn"></div>`;
  pzBindCreate();
  pz.cashHtml = '';
  pzPaintCash(d);
  pz.timer = setInterval(async () => {
    if (!(location.hash || '').startsWith('#/cash') || (location.hash || '').startsWith('#/cash/requests')) return;
    try { pzPaintCash(await pzCall('GET', '/prize')); } catch { /* next time */ }
  }, 8000);
}

function pzPaintCash(d) {
  const box = document.getElementById('pz-dyn');
  if (!box) return;
  const scr = d.matches.filter((m) => m.kind === 'scramble' && !['done', 'canceled'].includes(m.state));
  const cash = d.matches.filter((m) => m.kind === 'cash' && !['done', 'canceled'].includes(m.state));
  const past = d.matches.filter((m) => ['done', 'canceled'].includes(m.state));
  const unclaimed = d.claims.filter((c) => !c.sent && !c.paid);
  const live = d.matches.filter((m) => !['done', 'canceled'].includes(m.state));
  const html = `
    ${d.ban ? `<div class="pz-banner bad">${esc(d.ban)}</div>` : ''}
    ${unclaimed.map((c) => `<a class="pz-banner win" href="#/prize/${c.prizeId}">${PZ_ICON.trophy}<span>You won <b>${esc(c.amount)}</b> in ${esc(c.title)} - send your PayPal to get it.</span></a>`).join('')}
    ${d.active ? `<a class="pz-banner live" href="#/prize/${d.active.id}">${PZ_ICON.play}<span><b>${esc(d.active.title)}</b> - ${esc(PZ_STATE[d.active.state])}. Open it.</span></a>` : ''}
    <section class="pzx-cards" aria-label="Prize matches">
      ${live.length ? live.map(pzCard).join('') : `<div class="pzx-card pzx-none"><div class="pzx-kicker">NOTHING OPEN RIGHT NOW</div>
        <div class="pzx-title">The next prize match shows up here</div><div class="pzx-small">Keep KAYTOS open: you get a notification as soon as one is posted. Make a team now to be ready for team-vs-team cash matches.</div>
        <a class="pzx-btn dark" href="#/teams">Make a team</a></div>`}
    </section>
    <div class="pzx-bottom">
      <section class="pzx-list"><h2>Finished</h2>
        ${past.length ? past.map((m) => {
          const c = m.claims;
          const st = m.state === 'canceled' ? '<span class="pzx-st">Canceled</span>'
            : c && c.total && c.paid >= c.total ? '<span class="pzx-st ok">Paid</span>'
            : c && c.total ? `<span class="pzx-st gold">${c.sent}/${c.total} PayPals in</span>` : '<span class="pzx-st">Done</span>';
          return `<a class="pzx-row" href="#/prize/${m.id}"><span class="ellipsis">${esc(m.title)}</span><span class="pzx-note ellipsis">${m.state === 'done' ? esc(m.note || 'Finished') : esc(m.note || 'Canceled')}</span><b>${esc(m.prizeText)}</b>${st}</a>`;
        }).join('') : '<div class="pzx-small">No finished prize matches yet.</div>'}
      </section>
      <section class="pzx-list"><h2>Longest jumps</h2>
        ${d.lj ? `<div class="pzx-mylj">Your best <b>${d.lj.best.toFixed(2)}</b> <span>pre ${Math.round(d.lj.pre)} · ${d.lj.jumps} LJs</span></div>` : ''}
        ${d.ljTop.length ? d.ljTop.slice(0, 8).map((r, i) => `<div class="pzx-row lj"><span class="pzx-rank${i === 0 ? ' top' : ''}">${String(i + 1).padStart(2, '0')}</span><span class="ellipsis">${esc(r.name)}</span><b>${r.best.toFixed(2)}</b></div>`).join('')
          : '<div class="pzx-small">Jump over 200 units on the mix server: your LJ counts here. /lj, /mylj and /ljtop in game.</div>'}
      </section>
    </div>`;
  if (html === pz.cashHtml) return;   // nothing changed: leave the page alone
  pz.cashHtml = html;
  box.innerHTML = html;
  box.querySelectorAll('[data-pzjoin]').forEach((b) => b.addEventListener('click', async (e) => {
    e.preventDefault();
    if (await pzAct(b, 'POST', `/prize/${b.dataset.pzjoin}/join`, null, "You're signed up. Keep KAYTOS open: you get a notification when it starts.")) pzPaintCash(await pzCall('GET', '/prize'));
  }));
  box.querySelectorAll('[data-pzleave]').forEach((b) => b.addEventListener('click', async (e) => {
    e.preventDefault();
    if (await pzAct(b, 'POST', `/prize/${b.dataset.pzleave}/leave`, null, 'Signed off.')) pzPaintCash(await pzCall('GET', '/prize'));
  }));
}

function pzCard(m) {
  const full = m.count >= m.size;
  const isLive = ['server', 'playing'].includes(m.state);
  const nameA = m.kind === 'cash' ? (m.teamA ? m.teamA.name : 'Team A') : 'Team A';
  const nameB = m.kind === 'cash' ? (m.teamB ? m.teamB.name : 'Team B') : 'Team B';
  const kindText = m.kind === 'cash' ? 'TEAM VS TEAM' : 'SCRAMBLE';
  if (isLive) {
    const img = PZ_MAP_IMG[String(m.map || '').replace(/^.*?_/, '')] || 'img/bg-ruins.jpg';
    return `<article class="pzx-card pzx-live" style="--img:url(${img})">
      <div class="pzx-tags"><span class="pzx-livetag">● LIVE</span><span class="pzx-delay">30 s delay</span></div>
      <div class="pzx-live-body">
        <div class="pzx-kicker">${kindText} · ${esc(m.prizeText)}</div>
        <div class="pzx-title big">${esc(nameA)}<br><span>VS</span> ${esc(nameB)}</div>
        <a class="pzx-btn white" href="#/prize/${m.id}">Watch</a>
      </div></article>`;
  }
  if (m.kind === 'scramble') {
    const segs = Array.from({ length: m.size }, (_, i) => `<i class="${i < m.count ? 'on' : ''}"></i>`).join('');
    let btn = `<a class="pzx-btn dark" href="#/prize/${m.id}">Open · ${esc(PZ_STATE[m.state])}</a>`;
    if (m.state === 'open') btn = m.joined
      ? `<button class="pzx-btn dark" type="button" data-pzleave="${m.id}">Leave · ${m.count}/${m.size}</button>`
      : `<button class="pzx-btn dark" type="button" data-pzjoin="${m.id}"${full ? ' disabled' : ''}>Join · ${m.count}/${m.size}</button>`;
    return `<article class="pzx-card pzx-gold${m.joined ? ' mine' : ''}">
      <div class="pzx-top"><span>SCRAMBLE</span><span>${m.joined ? "YOU'RE IN" : esc(PZ_STATE[m.state]).toUpperCase()}</span></div>
      <a class="pzx-title" href="#/prize/${m.id}">${esc(m.title)}</a>
      <div class="pzx-money">${esc(m.prizeText)}</div>
      <div class="pzx-small">${esc(m.shareText)} each for the 5 winners</div>
      <div class="pzx-segs" aria-label="${m.count} of ${m.size} signed up">${segs}</div>
      ${btn}</article>`;
  }
  const open = (m.teamA ? 0 : 1) + (m.teamB ? 0 : 1);
  const slot = (t) => t ? `<span class="pzx-slot filled"><b>${esc(t.name)}</b><span>${t.wins}W ${t.losses}L</span></span>` : '<span class="pzx-slot">Open slot</span>';
  return `<article class="pzx-card pzx-dark${m.joined ? ' mine' : ''}">
    <div class="pzx-top"><span>TEAM VS TEAM</span><span class="lime">${m.state === 'open' ? (open ? open + (open === 1 ? ' SLOT' : ' SLOTS') + ' OPEN' : 'FULL') : esc(PZ_STATE[m.state]).toUpperCase()}</span></div>
    <a class="pzx-title" href="#/prize/${m.id}">${esc(m.title)}</a>
    <div class="pzx-vs">${slot(m.teamA)}<span class="pzx-money sm">${esc(m.prizeText)}</span>${slot(m.teamB)}</div>
    <div class="pzx-small">${esc(m.shareText)} each · team owner signs up 5 players</div>
    <a class="pzx-btn lime" href="#/prize/${m.id}">${m.joined ? 'Open match' : open && m.state === 'open' ? 'Sign up my team' : 'Open match'}</a></article>`;
}

function pzCreateForm() {
  return `<details class="card pz-create"><summary>${PZ_ICON.cash}Post a prize match <span class="muted small">(admin)</span></summary>
    <form id="pz-create" class="pz-create-form">
      <label><span>Kind</span><select name="kind"><option value="scramble">Scramble (10 players, fair teams)</option><option value="cash">Cash match (team vs team)</option></select></label>
      <label><span>Title</span><input name="title" maxlength="64" placeholder="Friday Scramble"></label>
      <label><span>Prize</span><input name="prize" inputmode="decimal" placeholder="10" required></label>
      <label><span>Currency</span><select name="currency"><option>USD</option><option>EUR</option><option>SEK</option><option>GBP</option></select></label>
      <button class="btn primary" type="submit">Post it</button>
    </form></details>`;
}

function pzBindCreate() {
  const f = document.getElementById('pz-create');
  if (!f) return;
  f.addEventListener('submit', async (e) => {
    e.preventDefault();
    const body = Object.fromEntries(new FormData(f).entries());
    if (await pzAct(f.querySelector('button'), 'POST', '/prize', body, 'Posted. Players can sign up now.')) {
      f.reset();
      pzPaintCash(await pzCall('GET', '/prize'));
    }
  });
}

// ---------------------------------------------------------------------------
// One match
// ---------------------------------------------------------------------------

async function screenPrize(id) {
  pzStop();
  if (!pzSigned()) return;
  view.innerHTML = '<div id="pz-root" class="pz-room"><div class="loading">Loading…</div></div><div id="pz-live-wrap"></div>';
  pz.data = null;
  pz.lastHtml = '';
  const load = async () => {
    try {
      const d = await pzCall('GET', '/prize/' + encodeURIComponent(id));
      pz.offset = d.now - Date.now() / 1000;
      pz.data = d;
      if (d.canSignTeam && !pz.myTeam) {
        try { pz.myTeam = (await pzCall('GET', '/teams')).myTeam; } catch { /* the form says so */ }
      }
      pzRenderRoom();
    } catch (err) {
      const root = document.getElementById('pz-root');
      if (root && !pz.data) root.innerHTML = `<section class="card form"><div class="field"><label>Could not load the match</label><span class="hint">${esc(cleanError(err))}</span></div></section>`;
    }
  };
  await load();
  pz.timer = setInterval(() => {
    if (!(location.hash || '').startsWith('#/prize/')) return pzStop();
    if (document.activeElement && /^(INPUT|SELECT|TEXTAREA)$/.test(document.activeElement.tagName)) return;
    const s = pz.data && pz.data.state;
    if (s === 'done' || s === 'canceled') return;
    load();
  }, 2500);
  pz.anim = setInterval(pzTickLobby, 120);
}

function pzRenderRoom(force) {
  const root = document.getElementById('pz-root');
  const d = pz.data;
  if (!root || !d) return;
  const html = `
    <div class="page-head"><div class="titles">
      <div class="overline">${d.kind === 'cash' ? 'Cash match' : 'Scramble money match'} · <a class="small link" href="#/cash">all prize matches</a></div>
      <h1>${esc(d.title)}</h1></div>
      <span class="pz-prize-tag"><b>${esc(d.prizeText)}</b><span>${esc(d.shareText)} each</span></span></div>
    ${pzSteps(d.state)}
    ${pzBody(d)}`;
  if (force || html !== pz.lastHtml) {
    pz.lastHtml = html;
    root.innerHTML = html;
    pzBindRoom();
  }
  pzTickLobby();
  pzLiveSync();
}

function pzSteps(state) {
  const steps = [['open', 'Sign up'], ['lobby', 'Lobby'], ['server', 'Server'], ['ready', 'Ready + LJ'], ['playing', 'Live'], ['done', 'Prize']];
  const order = { open: 0, lobby: 1, waiting: 1, server: 2, playing: 4, done: 5, canceled: -1 };
  const at = order[state];
  return `<ol class="pz-steps">${steps.map(([k, label], i) => `<li class="${i < at ? 'done' : i === at || (k === 'ready' && state === 'server') ? 'now' : ''}">${esc(label)}</li>`).join('')}</ol>`;
}

function pzPlayer(p, d, extra) {
  return `<li class="pz-p${p.steamid === (play.account && play.account.steamid) ? ' me' : ''}${p.left ? ' left' : ''}">
    ${avatar(p.name, 'sm', p.avatar)}<span class="ellipsis">${esc(p.name)}</span>
    ${extra || ''}</li>`;
}

function pzBody(d) {
  if (d.state === 'canceled') return `<section class="card pz-box"><h2>Canceled</h2><p class="muted">${esc(d.note || 'This prize match was canceled.')}</p></section>`;
  if (d.state === 'open') return d.kind === 'cash' ? pzOpenCash(d) : pzOpenScramble(d);
  if (d.state === 'lobby' || d.state === 'waiting') return pzLobby(d);
  if (d.state === 'server' || d.state === 'playing') return pzServer(d);
  return pzDone(d);
}

function pzOpenScramble(d) {
  const slots = [];
  for (let i = 0; i < 10; i++) {
    const p = d.players[i];
    slots.push(p ? pzPlayer(p, d) : '<li class="pz-p empty"><span class="q-empty-dot"></span><span>Open spot</span></li>');
  }
  return `<section class="card pz-box">
      <div class="pz-box-head"><h2>Signed up · ${d.players.length}/10</h2>
        <div class="btns">${d.mine
          ? `<button class="btn ghost" type="button" data-pzleave="${d.id}">Leave</button>`
          : `<button class="btn primary" type="button" data-pzjoin="${d.id}">${PZ_ICON.play}Join</button>`}
        ${d.admin ? `<button class="btn danger sm" type="button" data-pzcancel="${d.id}">Cancel match</button>` : ''}</div></div>
      ${d.note ? `<p class="muted small">${esc(d.note)}</p>` : ''}
      <ul class="pz-plist two">${slots.join('')}</ul>
    </section>${pzHow(d)}`;
}

function pzOpenCash(d) {
  const col = (team) => {
    const t = team === 1 ? d.teamA : d.teamB;
    const ps = d.players.filter((p) => p.team === team);
    return `<div class="pz-col t${team}"><div class="pz-col-head">${t ? `<b>${esc(t.name)}</b><span class="muted small">${esc(t.tag)} · ${t.wins}W ${t.losses}L</span>` : '<b class="muted">Open slot</b>'}</div>
      <ul class="pz-plist">${ps.map((p) => pzPlayer(p, d)).join('') || '<li class="pz-p empty"><span>Waiting for a team</span></li>'}</ul></div>`;
  };
  let sign = '';
  const mineSigned = d.players.some((p) => p.steamid === (play.account && play.account.steamid));
  if (d.canSignTeam && pz.myTeam) {
    const signedTeam = (d.teamA && d.teamA.id === d.myTeamId) || (d.teamB && d.teamB.id === d.myTeamId);
    sign = signedTeam
      ? `<button class="btn ghost" type="button" data-pzwithdraw="${d.id}">Withdraw my team</button>`
      : `<form class="pz-sign" id="pz-sign"><div class="overline">Sign up ${esc(pz.myTeam.name)} - pick 5 players</div>
          <div class="pz-pick">${pz.myTeam.members.map((m, i) => `<label class="pz-pick-p">${avatar(m.name, 'sm', m.avatar)}<input type="checkbox" name="p" value="${esc(m.steamid)}"${i < 5 ? ' checked' : ''}><span class="ellipsis">${esc(m.name)}</span></label>`).join('')}</div>
          <button class="btn primary" type="submit"${d.teamA && d.teamB ? ' disabled' : ''}>${PZ_ICON.cash}Sign up my team</button></form>`;
  } else if (!mineSigned) {
    sign = `<p class="muted small">The team owner signs a team up. ${d.myTeamId ? '' : '<a href="#/teams">Make a team</a> and invite 4 or more players.'}</p>`;
  }
  return `<section class="card pz-box">
      <div class="pz-box-head"><h2>Teams</h2>${d.admin ? `<button class="btn danger sm" type="button" data-pzcancel="${d.id}">Cancel match</button>` : ''}</div>
      ${d.note ? `<p class="muted small">${esc(d.note)}</p>` : ''}
      <div class="pz-cols">${col(1)}<div class="pz-mid"><span class="pz-prize big"><b>${esc(d.prizeText)}</b><span>${esc(d.shareText)} each</span></span></div>${col(2)}</div>
      ${sign}
    </section>${pzHow(d)}`;
}

function pzHow(d) {
  const steps = [
    d.kind === 'cash' ? ['Sign up', 'Two teams sign up with 5 players each.'] : ['Sign up', '10 players sign up. You get a notification when it is full.'],
    ['Lobby', d.kind === 'cash' ? 'Players are placed on their sides one by one, then the map is spun.' : 'The 10 are split into two fair teams, placed one by one, then the map is spun.'],
    ['Server', 'Everyone gets the IP. Join within 10 minutes or you get a prize-match ban.'],
    ['Ready + LJ', 'All 10 type /ready. Everyone does one long jump: the team with the longest LJ starts as T.'],
    ['Play', 'A normal 15 minute mix. Leave and you have 5 minutes to come back - the mix pauses for you.'],
    ['Prize', 'The winners split the prize. Each winner sends their PayPal on this page.']
  ];
  return `<section class="card how-play"><h2>How it works</h2><ol class="how-steps">${steps.map(([h, t], i) => `<li><span class="how-n">${i + 1}</span><span><span class="how-h">${esc(h)}</span><span class="how-t">${esc(t)}</span></span></li>`).join('')}</ol></section>`;
}

// Lobby: everyone waits in the middle, then one by one goes to a side; then the map spin.
function pzLobby(d) {
  const ordered = d.players.slice().sort((a, b) => a.slot - b.slot);
  return `<section class="card pz-lobby" id="pz-lobby">
      <div class="pz-lobby-cols">
        <div class="pz-col t1"><div class="pz-col-head"><b>${esc(pzTeamLabel(d, 1))}</b></div><ul class="pz-plist" data-side="1"></ul></div>
        <div class="pz-wait"><div class="overline">Waiting</div><ul class="pz-plist" data-side="0">${ordered.map((p) => `<li class="pz-p" data-slot="${p.slot}" data-team="${p.team}">${avatar(p.name, 'sm', p.avatar)}<span class="ellipsis">${esc(p.name)}</span></li>`).join('')}</ul></div>
        <div class="pz-col t2"><div class="pz-col-head"><b>${esc(pzTeamLabel(d, 2))}</b></div><ul class="pz-plist" data-side="2"></ul></div>
      </div>
      <div class="pz-spin" id="pz-spin" hidden><div class="overline">The map</div><div class="pz-reel" id="pz-reel"></div></div>
      <div class="pz-lobby-msg" id="pz-lobby-msg">${d.state === 'waiting' ? 'Teams are set. Waiting for the mix server to be free - you get the IP as soon as it is.' : 'Placing players…'}</div>
    </section>`;
}

function pzTickLobby() {
  const d = pz.data;
  const box = document.getElementById('pz-lobby');
  if (!d || !box) return;
  const t = pzNow() - d.lobbyAt;
  const wait = box.querySelector('[data-side="0"]');
  box.querySelectorAll('[data-slot]').forEach((li) => {
    const due = d.lead + (Number(li.dataset.slot) - 1) * d.step;
    const target = t >= due || d.state === 'waiting' ? li.dataset.team : '0';
    const list = box.querySelector(`[data-side="${target}"]`);
    if (li.parentElement !== list) {
      list.appendChild(li);
      if (target !== '0') { li.classList.add('arrive'); setTimeout(() => li.classList.remove('arrive'), 600); }
    }
  });
  box.classList.toggle('placed', wait.children.length === 0);
  const placedAt = d.lead + d.players.length * d.step;
  const spin = document.getElementById('pz-spin');
  const reel = document.getElementById('pz-reel');
  const msg = document.getElementById('pz-lobby-msg');
  if (t >= placedAt || d.state === 'waiting') {
    spin.hidden = false;
    const maps = d.maps.length ? d.maps : [d.map];
    const target = Math.max(0, maps.indexOf(d.map));
    const k = Math.min(1, Math.max(0, (t - placedAt - 0.4) / d.spin));
    const total = maps.length * 5 + target;
    const pos = d.state === 'waiting' ? total : Math.floor(total * (1 - Math.pow(1 - k, 3)));
    const name = maps[pos % maps.length];
    const done = k >= 1 || d.state === 'waiting';
    const key = name + (done ? '!' : '');
    if (reel.dataset.key !== key) {
      reel.dataset.key = key;
      reel.innerHTML = pzMapArt(name, done ? 'won' : '');
    }
    if (done && d.state !== 'waiting') msg.textContent = `${pzMapName(d.map)} it is! Getting the server ready…`;
    else if (!done) msg.textContent = 'Spinning the map…';
  } else if (wait.children.length === 0) {
    msg.textContent = 'Teams are set.';
  }
}

function pzServer(d) {
  const col = (team) => `<div class="pz-col t${team}"><div class="pz-col-head"><b>${esc(pzTeamLabel(d, team))}</b>
      ${d.tTeam && d.state === 'playing' ? `<span class="chip sm ${d.tTeam === team ? 'a' : 'b'}">${d.tTeam === team ? 'Started as T' : 'Started as CT'}</span>` : ''}</div>
    <ul class="pz-plist">${d.players.filter((p) => p.team === team).map((p) => pzPlayer(p, d,
      `${p.lj ? `<span class="pz-lj">${p.lj.toFixed(2)}</span>` : ''}<span class="pz-here ${p.here ? 'on' : ''}" title="${p.here ? 'On the server' : 'Not on the server yet'}">${p.here ? PZ_ICON.check : ''}</span>`)).join('')}</ul></div>`;
  const left = d.qmatch ? Math.max(0, d.qmatch.deadline - pzNow()) : 0;
  const here = d.players.filter((p) => p.here).length;
  const top = d.state === 'server'
    ? `<div class="pz-join">
        ${pzMapArt(d.map, 'big')}
        <div class="pz-join-text"><h2>Join the server</h2>
          <p class="muted">${here}/${d.players.length} on the server · ${d.qmatch ? d.qmatch.ready : 0}/${d.players.length} ready · join within <b>${Math.ceil(left / 60)} min</b> or you get a 24 h prize-match ban.</p>
          <p>When everyone is in, all 10 type <b>/ready</b>. Then the <b>long jump round</b>: one try each, the team with the longest LJ starts as T. Then a 15 minute mix.</p>
          ${d.mine ? `<div class="btns"><a class="btn primary big" href="#" data-join="${esc(d.server)}">${PZ_ICON.play}Join ${esc(d.server)}</a></div>` : ''}
        </div></div>`
    : `<div class="pz-join is-live">${pzMapArt(d.map, 'big')}<div class="pz-join-text"><h2>Live on ${esc(pzMapName(d.map))}</h2>
        <p class="muted">15 minute mix. Leaving gives you 5 minutes to come back before a prize-match ban.</p>
        <div class="btns"><a class="btn ghost" href="#" data-pzwatch>${PZ_ICON.play}Watch live (30 s delay)</a>${d.mine ? `<a class="btn ghost" href="#" data-join="${esc(d.server)}">Rejoin the server</a>` : ''}</div></div></div>`;
  return `<section class="card pz-box">${top}<div class="pz-cols">${col(1)}<div class="pz-mid"><span class="pz-prize big"><b>${esc(d.prizeText)}</b><span>${esc(d.shareText)} each</span></span></div>${col(2)}</div>
    ${d.admin ? `<div class="btns"><button class="btn danger sm" type="button" data-pzcancel="${d.id}">Cancel match</button></div>` : ''}</section>`;
}

function pzDone(d) {
  const won = d.winner;
  const head = won
    ? `<div class="pz-winner">${PZ_ICON.trophy}<div><div class="overline">Winner</div><h2>${esc(pzTeamLabel(d, won))}</h2><div class="muted">${esc(d.prizeText)} split between the winners</div></div></div>`
    : `<div class="pz-winner"><div><h2>No winner</h2><div class="muted">${esc(d.note || 'The match ended in a draw.')}</div></div></div>`;
  const col = (team) => `<div class="pz-col t${team}${team === won ? ' won' : ''}"><div class="pz-col-head"><b>${esc(pzTeamLabel(d, team))}</b>${team === won ? '<span class="chip sm a">Won</span>' : ''}</div>
    <ul class="pz-plist">${d.players.filter((p) => p.team === team).map((p) => pzPlayer(p, d, `${p.lj ? `<span class="pz-lj">${p.lj.toFixed(2)}</span>` : ''}${p.left ? '<span class="chip sm">Left</span>' : ''}`)).join('')}</ul></div>`;
  let claim = '';
  if (d.myClaim) {
    claim = d.myClaim.paid
      ? `<div class="pz-claim ok">${PZ_ICON.check}<span>Your <b>${esc(d.myClaim.amount)}</b> has been paid to ${esc(d.myClaim.paypal)}.</span></div>`
      : d.myClaim.sent
        ? `<div class="pz-claim">${PZ_ICON.check}<span>Sent: <b>${esc(d.myClaim.amount)}</b> to <b>${esc(d.myClaim.paypal)}</b>. You get it when KAYTOS has paid.</span>
            <button class="btn ghost sm" type="button" data-pzedit>Change PayPal</button></div>`
        : '';
    if (!d.myClaim.paid && (!d.myClaim.sent || pz.editClaim)) {
      claim = `<form class="pz-claim form" id="pz-claim"><div><div class="overline">Your share</div><b class="pz-share">${esc(d.myClaim.amount)}</b></div>
        <label><span>Your PayPal email</span><input type="email" name="paypal" required maxlength="120" placeholder="you@example.com" value="${esc(d.myClaim.paypal || '')}"></label>
        <button class="btn primary" type="submit">${PZ_ICON.cash}Send me my prize</button></form>`;
    }
  }
  const req = d.request ? pzRequestCard(d.request) : '';
  return `<section class="card pz-box">${head}${claim}<div class="pz-cols">${col(1)}<div class="pz-mid"><span class="pz-prize big"><b>${esc(d.prizeText)}</b></span></div>${col(2)}</div></section>${req}`;
}

function pzRequestCard(r) {
  return `<section class="card pz-request" data-req="${r.prizeId}">
    <div class="pz-box-head"><h2>${PZ_ICON.cash}Prize request · ${esc(r.title)}</h2>
      <span class="pill ${r.allPaid ? 'on' : r.allSent ? '' : 'off'}">${r.allPaid ? 'Paid' : r.allSent ? 'All PayPals in' : 'Waiting for PayPals'}</span></div>
    <pre class="pz-req-text">${esc(r.text)}</pre>
    <ul class="pz-req-list">${r.claims.map((c) => `<li><span class="ellipsis"><b>${esc(c.name)}</b> - ${esc(c.amount)}</span><span class="ellipsis muted">${c.paypal ? esc(c.paypal) : 'PayPal not sent yet'}</span>
      ${c.paid ? `<span class="pill on">Paid</span><button class="btn ghost sm" type="button" data-pzpaid="${r.prizeId}" data-who="${esc(c.steamid)}" data-undo="1">Undo</button>`
        : `<button class="btn ghost sm" type="button" data-pzpaid="${r.prizeId}" data-who="${esc(c.steamid)}"${c.paypal ? '' : ' disabled'}>Mark paid</button>`}</li>`).join('')}</ul>
    <div class="btns"><button class="btn ghost sm" type="button" data-pzcopy="${r.prizeId}">${PZ_ICON.copy}Copy</button>
      ${r.allPaid ? '' : `<button class="btn primary sm" type="button" data-pzpaid="${r.prizeId}" data-who="">Mark all sent as paid</button>`}</div>
  </section>`;
}

function pzBindRoom() {
  const root = document.getElementById('pz-root');
  if (!root) return;
  const again = async () => {
    const d = await pzCall('GET', '/prize/' + pz.data.id).catch(() => null);
    if (d) { pz.data = d; pzRenderRoom(true); }
  };
  root.querySelectorAll('[data-pzjoin]').forEach((b) => b.addEventListener('click', async () => {
    if (await pzAct(b, 'POST', `/prize/${b.dataset.pzjoin}/join`, null, "You're in. Keep KAYTOS open: you get a notification when it starts.")) again();
  }));
  root.querySelectorAll('[data-pzleave]').forEach((b) => b.addEventListener('click', async () => {
    if (await pzAct(b, 'POST', `/prize/${b.dataset.pzleave}/leave`, null, 'Signed off.')) again();
  }));
  root.querySelectorAll('[data-pzwithdraw]').forEach((b) => b.addEventListener('click', async () => {
    if (await pzAct(b, 'POST', `/prize/${b.dataset.pzwithdraw}/withdraw`, null, 'Your team is off this match.')) again();
  }));
  root.querySelectorAll('[data-pzcancel]').forEach((b) => b.addEventListener('click', async () => {
    if (!window.confirm('Cancel this prize match for everyone?')) return;
    if (await pzAct(b, 'POST', `/prize/${b.dataset.pzcancel}/cancel`, null, 'Canceled.')) again();
  }));
  const sign = document.getElementById('pz-sign');
  if (sign) sign.addEventListener('submit', async (e) => {
    e.preventDefault();
    const players = [...sign.querySelectorAll('input[name=p]:checked')].map((i) => i.value);
    if (await pzAct(sign.querySelector('button'), 'POST', `/prize/${pz.data.id}/team`, { players }, 'Your team is signed up.')) again();
  });
  const claim = document.getElementById('pz-claim');
  if (claim) claim.addEventListener('submit', async (e) => {
    e.preventDefault();
    const paypal = claim.querySelector('input').value;
    if (await pzAct(claim.querySelector('button'), 'POST', `/prize/${pz.data.id}/claim`, { paypal }, 'Sent! KAYTOS gets your prize request.')) { pz.editClaim = false; again(); }
  });
  root.querySelectorAll('[data-pzwatch]').forEach((b) => b.addEventListener('click', (e) => {
    e.preventDefault();
    const w = document.getElementById('pz-live-wrap');
    if (w) w.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }));
  root.querySelectorAll('[data-pzedit]').forEach((b) => b.addEventListener('click', () => { pz.editClaim = true; pzRenderRoom(true); }));
  pzBindRequests(root, again);
}

function pzBindRequests(root, again) {
  root.querySelectorAll('[data-pzpaid]').forEach((b) => b.addEventListener('click', async () => {
    if (await pzAct(b, 'POST', `/prize/${b.dataset.pzpaid}/paid`, { steamid: b.dataset.who, undo: Boolean(b.dataset.undo) }, b.dataset.undo ? 'Marked as not paid.' : 'Marked as paid.')) again();
  }));
  root.querySelectorAll('[data-pzcopy]').forEach((b) => b.addEventListener('click', async () => {
    const pre = b.closest('.pz-request').querySelector('.pz-req-text');
    try { await navigator.clipboard.writeText(pre.textContent); toast('Copied.', 'ok'); } catch { toast('Select the text and copy it.', 'error'); }
  }));
}

// ---------------------------------------------------------------------------
// Admin: payout requests
// ---------------------------------------------------------------------------

async function screenPrizeRequests() {
  const d = await pzCall('GET', '/prize/requests');
  view.innerHTML = `
    <div class="page-head"><div class="titles"><div class="overline"><a class="small link" href="#/cash">Cash Matches</a></div><h1>Prize requests</h1>
      <div class="sub">Every won prize match: who gets what, and their PayPal. Pay them, then mark them as paid.</div></div>
      <span class="pill ${d.open ? 'off' : 'on'}">${d.open} to pay</span></div>
    <div class="pz-req-wrap">${d.requests.length ? d.requests.map(pzRequestCard).join('') : '<section class="card pz-box"><p class="muted">No prize requests yet.</p></section>'}</div>`;
  pzBindRequests(view, () => route(true));
}

// ---------------------------------------------------------------------------
// Teams
// ---------------------------------------------------------------------------

async function screenTeams() {
  pzStop();
  if (!pzSigned()) return;
  const d = await pzCall('GET', '/teams');
  pz.myTeam = d.myTeam;
  const me = play.account.steamid;
  const t = d.myTeam;
  const owner = t && t.owner === me;
  const mine = t
    ? `<section class="card pz-team">
        <div class="pz-box-head"><div><div class="overline">Your team</div><h2>${esc(t.name)} <span class="pz-tag">${esc(t.tag)}</span></h2>
          <div class="muted small">${t.wins} wins · ${t.losses} losses · ${t.members.length}/${d.teamMax} players${t.members.length < d.teamSize ? ` · needs ${d.teamSize - t.members.length} more for cash matches` : ''}</div></div>
          <button class="btn ghost sm" type="button" data-tleave>Leave team</button></div>
        <ul class="pz-plist two">${t.members.map((m) => `<li class="pz-p${m.steamid === me ? ' me' : ''}">${avatar(m.name, 'sm', m.avatar)}<span class="ellipsis">${esc(m.name)}</span>
          ${m.owner ? `<span class="pz-own" title="Owner">${PZ_ICON.crown}</span>` : owner ? `<button class="btn ghost sm" type="button" data-tkick="${esc(m.steamid)}">Remove</button>` : ''}</li>`).join('')}</ul>
        ${owner ? `<div class="pz-invite"><div class="overline">Invite players</div>
          <input type="search" id="t-search" placeholder="Search a player's name or SteamID" autocomplete="off">
          <ul class="pz-results" id="t-results"></ul>
          ${t.invites && t.invites.length ? `<div class="overline">Waiting for an answer</div><ul class="pz-plist">${t.invites.map((i) => `<li class="pz-p">${avatar(i.name, 'sm', i.avatar)}<span class="ellipsis">${esc(i.name)}</span><button class="btn ghost sm" type="button" data-tuninvite="${esc(i.steamid)}">Cancel</button></li>`).join('')}</ul>` : ''}
        </div>` : ''}
      </section>`
    : `<section class="card pz-team"><h2>Make a team</h2><p class="muted">Make a team, invite your players and sign up for cash matches. A cash match needs 5 players from the team.</p>
        <form id="t-create" class="pz-create-form"><label><span>Team name</span><input name="name" maxlength="24" required placeholder="Pack"></label>
        <label><span>Tag</span><input name="tag" maxlength="5" required placeholder="PK"></label><button class="btn primary" type="submit">${PZ_ICON.team}Make team</button></form></section>`;
  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>Teams</h1><div class="sub">Your team for Cash Matches. One team per player.</div></div>
      <a class="btn ghost" href="#/cash">${PZ_ICON.cash}Cash Matches</a></div>
    ${d.invites.length ? `<section class="card pz-box"><h2>Invites</h2><ul class="pz-plist">${d.invites.map((i) => `<li class="pz-p"><span class="ellipsis"><b>${esc(i.name)}</b> <span class="muted">${esc(i.tag)} · from ${esc(i.by)}</span></span>
      <button class="btn primary sm" type="button" data-taccept="${i.teamId}">Join</button><button class="btn ghost sm" type="button" data-tdecline="${i.teamId}">No thanks</button></li>`).join('')}</ul></section>` : ''}
    ${mine}
    <section class="card pz-box"><h2>${PZ_ICON.trophy}Teams</h2>
      ${d.teams.length ? `<ol class="pz-teamlist">${d.teams.map((x) => `<li><span class="pz-tag">${esc(x.tag)}</span><span class="ellipsis">${esc(x.name)}</span><span class="muted small">${x.size} players</span><span class="small">${x.wins}W ${x.losses}L</span></li>`).join('')}</ol>` : '<p class="muted">No teams yet. Be the first.</p>'}
    </section>`;
  const again = () => route(true);
  const f = document.getElementById('t-create');
  if (f) f.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (await pzAct(f.querySelector('button'), 'POST', '/teams', Object.fromEntries(new FormData(f).entries()), 'Team made. Invite your players.')) again();
  });
  view.querySelectorAll('[data-taccept]').forEach((b) => b.addEventListener('click', async () => { if (await pzAct(b, 'POST', `/teams/invites/${b.dataset.taccept}/accept`, null, 'You joined the team.')) again(); }));
  view.querySelectorAll('[data-tdecline]').forEach((b) => b.addEventListener('click', async () => { if (await pzAct(b, 'POST', `/teams/invites/${b.dataset.tdecline}/decline`)) again(); }));
  view.querySelectorAll('[data-tkick]').forEach((b) => b.addEventListener('click', async () => { if (await pzAct(b, 'POST', '/teams/kick', { steamid: b.dataset.tkick }, 'Removed.')) again(); }));
  view.querySelectorAll('[data-tuninvite]').forEach((b) => b.addEventListener('click', async () => { if (await pzAct(b, 'POST', '/teams/uninvite', { steamid: b.dataset.tuninvite })) again(); }));
  view.querySelectorAll('[data-tleave]').forEach((b) => b.addEventListener('click', async () => {
    if (!window.confirm(owner && t.members.length > 1 ? 'Leave the team? The next player becomes the owner.' : 'Leave the team?')) return;
    if (await pzAct(b, 'POST', '/teams/leave', null, 'You left the team.')) again();
  }));
  const search = document.getElementById('t-search');
  if (search) {
    let timer = 0;
    search.addEventListener('input', () => {
      clearTimeout(timer);
      timer = setTimeout(async () => {
        const q = search.value.trim();
        const out = document.getElementById('t-results');
        if (q.length < 2) { out.innerHTML = ''; return; }
        try {
          const r = await pzCall('GET', '/friends/search?q=' + encodeURIComponent(q));
          const ids = new Set(t.members.map((m) => m.steamid));
          out.innerHTML = r.players.filter((p) => !ids.has(p.steamid || p.id)).map((p) => `<li class="pz-p">${avatar(p.name, 'sm', p.avatar)}<span class="ellipsis">${esc(p.name)}</span>
            <button class="btn primary sm" type="button" data-tinvite="${esc(p.steamid || p.id)}">Invite</button></li>`).join('') || '<li class="muted small">Nobody found. They must have signed in to KAYTOS once.</li>';
          out.querySelectorAll('[data-tinvite]').forEach((b) => b.addEventListener('click', async () => {
            if (await pzAct(b, 'POST', '/teams/invite', { steamid: b.dataset.tinvite }, 'Invite sent.')) again();
          }));
        } catch (err) { out.innerHTML = `<li class="muted small">${esc(cleanError(err))}</li>`; }
      }, 300);
    });
  }
}

// ---------------------------------------------------------------------------
// The small check on every page: a sound and a notification when your prize match starts
// ---------------------------------------------------------------------------

function pzBeep() {
  try {
    const ctx = new (window.AudioContext || window.webkitAudioContext)();
    [0, 0.18, 0.36].forEach((at, i) => {
      const o = ctx.createOscillator(), g = ctx.createGain();
      o.frequency.value = [660, 880, 1100][i];
      g.gain.setValueAtTime(0.0001, ctx.currentTime + at);
      g.gain.exponentialRampToValueAtTime(0.18, ctx.currentTime + at + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, ctx.currentTime + at + 0.16);
      o.connect(g).connect(ctx.destination);
      o.start(ctx.currentTime + at); o.stop(ctx.currentTime + at + 0.18);
    });
  } catch { /* no sound */ }
}

async function pzWatch() {
  if (!(play && play.account)) return;
  try {
    const r = await pzCall('GET', '/prize/mine');
    const badge = document.querySelector('#nav-cash .nav-badge');
    if (badge) {
      const n = (r.active ? 1 : 0) + r.unclaimed;
      badge.hidden = !n;
      badge.textContent = r.active ? '!' : String(r.unclaimed);
    }
    const tag = document.getElementById('nav-cash-tag');
    const nav = document.getElementById('nav-cash');
    if (tag) tag.textContent = r.top ? r.top : 'Prizes';
    const was = pz.top;
    pz.top = r.top || ''; pz.open = Boolean(r.open);
    if (was !== pz.top && typeof onPlayPage === 'function' && onPlayPage()) renderPlay();
    if (nav) nav.classList.toggle('has-open', Boolean(r.open));
    const key = r.active ? r.active.id + ':' + r.active.state : '';
    if (r.active && key !== pz.lastActive && (r.active.state === 'lobby' || r.active.state === 'server')) {
      const title = r.active.state === 'lobby'
        ? (r.active.kind === 'scramble' ? 'A Scramble Money Match is on now!' : 'Your cash match is on now!')
        : 'Join the server - your prize match is ready';
      pzBeep();
      toast(title, 'ok');
      if (hns.attention) hns.attention(title, r.active.title);
      if (!(location.hash || '').startsWith('#/prize/' + r.active.id)) location.hash = '#/prize/' + r.active.id;
    }
    pz.lastActive = key;
  } catch { /* try again later */ }
}

function pzStartWatch() {
  clearInterval(pz.watch);
  pz.watch = setInterval(pzWatch, 12000);
  setTimeout(pzWatch, 1500);
}
window.addEventListener('DOMContentLoaded', () => setTimeout(pzStartWatch, 2000));
