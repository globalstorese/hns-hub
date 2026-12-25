'use strict';

/* global hns, view, esc, avatar, route, cleanError, toast, GAMES, game */

// ---------------------------------------------------------------------------
// Steam sign-in, the mix queue and the match room (captains, picks, map bans,
// side coin flip, join server). The service decides everything; this page only
// shows its state and sends the captain's pick / ban. It asks every 2 s while
// you are in the queue or in a mix (so you stay in the queue), less often otherwise.
// ---------------------------------------------------------------------------

const play = {
  available: false,   // false in sample mode (no service): no sign-in, no queue
  account: null,
  data: null,
  offset: 0,          // service clock minus our clock, in seconds
  timer: null,
  tick: null,
  busy: false,
  lastHtml: '',
  seenMatch: 0,
  turnKey: '',
  stateKey: '',
  pending: false
};

const STEPS = [
  ['draw', 'Captains'],
  ['picking', 'Picks'],
  ['banning', 'Map bans'],
  ['side', 'Sides'],
  ['server', 'Join server'],
  ['playing', 'Live']
];
const STATE_LABEL = {
  draw: 'Drawing captains', picking: 'Captains are picking', banning: 'Banning maps', side: 'Coin flip for sides',
  server: 'Join the server', playing: 'Mix is live', done: 'Mix finished', canceled: 'Mix canceled'
};
const TEAM_NAME = { 1: 'Team A', 2: 'Team B' };
const ICON_STEAM = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9.5"/><circle cx="15.5" cy="9" r="2.6"/><path d="M3.2 14.6l5.4 2.2M8.6 16.8a2.6 2.6 0 1 0 1.4-3.4M13.4 10.6l-3.2 3"/></svg>';
const ICON_CROWN = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M3 8l4.5 4L12 5l4.5 7L21 8l-2 11H5z"/></svg>';
const ICON_PLAY = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 4l12 8-12 8z"/></svg>';
const ICON_PHONE = '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="7" y="2.5" width="10" height="19" rx="2"/><path d="M11 18.5h2"/></svg>';
const ICON_X = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>';

const serverNow = () => Date.now() / 1000 + play.offset;

// ---------------------------------------------------------------------------
// Sign-in gate and account card
// ---------------------------------------------------------------------------

const gate = document.getElementById('gate');

function showGate(message) {
  document.body.classList.add('gated');
  gate.hidden = false;
  gate.innerHTML = `
    <div class="gate-box" role="dialog" aria-modal="true" aria-labelledby="gate-title">
      <img class="gate-logo" src="logo.png" alt="" width="72" height="72">
      <h1 id="gate-title">Welcome to KAYTOS</h1>
      <p class="sub">Sign in with your Steam account so everyone knows who is who: in the queue, when captains pick, and in the stats.</p>
      <button class="btn primary steam-btn" type="button" id="gate-login">${ICON_STEAM}Sign in through Steam</button>
      ${hns.account.phoneStart ? `<button class="btn ghost phone-btn" type="button" id="gate-phone">${ICON_PHONE}Sign in with your phone</button>` : ''}
      <p class="gate-note">You sign in on Steam's own login page. KAYTOS never sees your password, only your public Steam ID, name and picture.</p>
      <p class="gate-error" id="gate-error" role="alert">${message ? esc(message) : ''}</p>
    </div>`;
  const btn = document.getElementById('gate-login');
  btn.addEventListener('click', async () => {
    btn.disabled = true;
    btn.innerHTML = `${ICON_STEAM}Waiting for Steam…`;
    try {
      play.account = await hns.account.login();
      hideGate();
      renderAccountCard();
      startQueuePoll();
      toast('Signed in as ' + play.account.name + '.', 'ok');
      if ((location.hash || '') === '#/play') route(); else location.hash = '#/play';
    } catch (err) {
      showGate(cleanError(err));
    }
  });
  const phone = document.getElementById('gate-phone');
  if (phone) phone.addEventListener('click', () => showPhoneGate());
  btn.focus();
}

// Sign in with your phone: a QR code and a short code; the phone signs in to Steam
// and confirms, and this computer is signed in. For computers that block Steam.
let phoneTimer = 0;
function loadQr() {
  if (window.qrcode) return Promise.resolve();
  return new Promise((resolve, reject) => {
    const s = document.createElement('script');
    s.src = 'qr.js'; s.onload = resolve; s.onerror = () => reject(new Error('Could not load the QR code.'));
    document.head.appendChild(s);
  });
}
function qrSvg(text) {
  const q = window.qrcode(0, 'M');
  q.addData(text); q.make();
  const n = q.getModuleCount(), pad = 3;
  let path = '';
  for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) if (q.isDark(r, c)) path += `M${c + pad} ${r + pad}h1v1h-1z`;
  return `<svg class="qr" shape-rendering="crispEdges" viewBox="0 0 ${n + pad * 2} ${n + pad * 2}" role="img" aria-label="QR code to sign in"><rect width="100%" height="100%" fill="#fff"/><path d="${path}" fill="#05121a" stroke="none"/></svg>`;
}
async function showPhoneGate() {
  clearTimeout(phoneTimer);
  gate.querySelector('.gate-box').innerHTML = `<h1 id="gate-title">Sign in with your phone</h1><div class="loading">Making a code…</div>`;
  let pair;
  try {
    [pair] = await Promise.all([hns.account.phoneStart(), loadQr()]);
  } catch (err) {
    showGate(cleanError(err));
    return;
  }
  const shown = pair.code.slice(0, 4) + '-' + pair.code.slice(4);
  const until = Date.now() + pair.expires * 1000;
  const enter = String(pair.enterUrl || '').replace(/^https?:\/\//, '');
  gate.querySelector('.gate-box').innerHTML = `
    <h1 id="gate-title">Sign in with your phone</h1>
    <p class="sub">Scan this with your phone's camera and sign in to Steam there. This computer signs in by itself.</p>
    <div class="qr-wrap">${qrSvg(pair.url)}</div>
    <p class="sub phone-alt">No camera? Open <b>${esc(enter)}</b> on your phone and type</p>
    <div class="pair-code">${esc(shown)}</div>
    <p class="gate-note" id="phone-status">Waiting for your phone…</p>
    <button class="linkbtn" type="button" id="phone-back">Back</button>`;
  document.getElementById('phone-back').addEventListener('click', () => { clearTimeout(phoneTimer); showGate(); });
  const tick = async () => {
    if (gate.hidden || !document.getElementById('phone-status')) return;
    if (Date.now() > until) { showGate('The code expired. Try again.'); return; }
    try {
      const acc = await hns.account.phonePoll(pair.code, pair.secret);
      if (acc) {
        play.account = acc;
        hideGate();
        renderAccountCard();
        startQueuePoll();
        toast('Signed in as ' + acc.name + '.', 'ok');
        if ((location.hash || '') === '#/play') route(); else location.hash = '#/play';
        return;
      }
    } catch (err) {
      if (err.status === 410) { showGate('The code expired. Try again.'); return; }
    }
    phoneTimer = setTimeout(tick, 2000);
  };
  phoneTimer = setTimeout(tick, 2000);
}

function hideGate() {
  document.body.classList.remove('gated');
  gate.hidden = true;
  gate.innerHTML = '';
}

function renderAccountCard() {
  const box = document.getElementById('account-card');
  if (!play.account) {
    box.innerHTML = '';
    return;
  }
  const a = play.account;
  box.innerHTML = `
    <span class="acc">${avatar(a.name, 'sm', a.avatar)}<span class="acc-names"><span class="acc-name ellipsis">${esc(a.name)}</span>
      <button class="linkbtn" type="button" id="acc-logout">Sign out</button></span></span>`;
  document.getElementById('acc-logout').addEventListener('click', async () => {
    if (play.data && play.data.queue && play.data.queue.inQueue) {
      try { await hns.account.call('POST', '/queue/leave'); } catch { /* signing out anyway */ }
    }
    await hns.account.logout();
    play.account = null;
    play.data = null;
    stopQueuePoll();
    renderAccountCard();
    renderQueueCard();
    showGate();
  });
}

// Called once at start (before the first page). Returns false while signed out.
async function playerGate() {
  let st = { available: false, account: null };
  try { st = await hns.account.status(); } catch { /* treated as signed out */ }
  play.available = st.available;
  play.account = st.account;
  if (!play.available) return true;          // sample mode: nothing to sign in to
  if (!play.account) {
    showGate();
    return false;
  }
  renderAccountCard();
  startQueuePoll();
  return true;
}

// ---------------------------------------------------------------------------
// Polling and alerts
// ---------------------------------------------------------------------------

function startQueuePoll() {
  stopQueuePoll();
  pollQueue();
}

function stopQueuePoll() {
  clearTimeout(play.timer);
  play.timer = null;
}

function onPlayPage() {
  return (location.hash || '').startsWith('#/play');
}

function onLivePage() {
  const h = location.hash || '';
  return h === '' || h === '#' || h.startsWith('#/home');
}

function nextDelay() {
  const d = play.data;
  const busy = d && (d.queue.inQueue || (d.match && d.match.mine));
  return busy ? 2000 : onPlayPage() || (onLivePage() && d && d.match) ? 3000 : 10000;
}

async function pollQueue() {
  if (play.busy || !play.account) return;
  play.busy = true;
  clearTimeout(play.timer);
  try {
    const d = await hns.account.call('GET', '/queue');
    play.offset = d.now - Date.now() / 1000;
    play.data = d;
    noticeChanges(d);
    renderQueueCard();
    renderLiveQueue();
    renderChat(d.match);
    if (onPlayPage()) renderPlay();
  } catch (err) {
    if (/sign in/i.test(cleanError(err))) {
      play.account = null;
      renderAccountCard();
      showGate('Your sign-in ran out. Please sign in again.');
      play.busy = false;
      return;
    }
    if (onPlayPage() && !play.data) {
      const root = document.getElementById('play-root');
      if (root) root.innerHTML = `<section class="card form" style="max-width:560px"><div class="field"><label>Could not reach the queue</label><span class="hint">${esc(cleanError(err))}</span></div></section>`;
    }
  } finally {
    play.busy = false;
  }
  play.timer = setTimeout(pollQueue, nextDelay());
}

let audio = null;
function beep(kind) {
  try {
    audio = audio || new AudioContext();
    const notes = kind === 'found' ? [660, 880, 1100] : kind === 'msg' ? [990] : [880, 1100];
    notes.forEach((f, i) => {
      const o = audio.createOscillator();
      const g = audio.createGain();
      o.type = 'sine';
      o.frequency.value = f;
      const t = audio.currentTime + i * 0.13;
      g.gain.setValueAtTime(0.0001, t);
      g.gain.exponentialRampToValueAtTime(0.18, t + 0.02);
      g.gain.exponentialRampToValueAtTime(0.0001, t + 0.12);
      o.connect(g).connect(audio.destination);
      o.start(t);
      o.stop(t + 0.13);
    });
  } catch { /* no sound is fine */ }
}

function noticeChanges(d) {
  const m = d.match;
  // Prize matches (Cash / Scramble) have their own page with their own notifications.
  if (m && m.prize) {
    play.seenMatch = m.id;
    play.stateKey = `${m.id}:${m.state}`;
    play.turnKey = '';
    if (m.mine && onPlayPage()) location.hash = '#/prize/' + m.prize.id;
    return;
  }
  if (m && m.mine && m.id !== play.seenMatch) {
    play.seenMatch = m.id;
    beep('found');
    hns.attention('Match found!', 'Your KAYTOS mix is starting - captains are being drawn.');
    if (!onPlayPage()) location.hash = '#/play';
  }
  const turnKey = m && m.myTurn ? `${m.id}:${m.state}:${m.players.filter((p) => p.team).length}:${m.bans.length}` : '';
  if (turnKey && turnKey !== play.turnKey) {
    beep('turn');
    hns.attention('Your turn', m.state === 'picking' ? 'Pick a player for your team.' : 'Ban a map.');
  }
  play.turnKey = turnKey;
  const stateKey = m && m.mine ? `${m.id}:${m.state}` : '';
  if (stateKey && stateKey !== play.stateKey && m.state === 'server') {
    beep('turn');
    hns.attention('Join the server', `The map is ${m.map}. Join now - captains start with /ready.`);
  }
  play.stateKey = stateKey;
}

// ---------------------------------------------------------------------------
// Sidebar: queue / mix status, and the badge on Play
// ---------------------------------------------------------------------------

function renderQueueCard() {
  const box = document.getElementById('queue-card');
  const badge = document.getElementById('nav-queue');
  const d = play.data;
  if (!d || !play.account) {
    box.hidden = true;
    badge.hidden = true;
    return;
  }
  const q = d.queue;
  const m = d.match;
  badge.hidden = !(q.count || (m && m.mine));
  badge.textContent = m && m.mine ? 'Mix' : `${q.count}/${q.size}`;
  badge.classList.toggle('hot', Boolean(m && m.mine));
  if (m && m.mine) {
    box.hidden = false;
    box.className = 'queue-card mine' + (m.myTurn ? ' turn' : '');
    box.innerHTML = `
      <a class="qc-link" href="#/play"><span class="qc-title">${m.myTurn ? 'Your turn!' : 'Your mix #' + esc(m.id)}</span>
        <span class="qc-sub">${esc(STATE_LABEL[m.state] || m.state)}${m.map ? ' · ' + esc(m.map) : ''}</span></a>`;
  } else if (q.inQueue) {
    box.hidden = false;
    box.className = 'queue-card';
    box.innerHTML = `
      <div class="qc-row"><span class="qc-pulse" aria-hidden="true"></span><span class="qc-title">In queue · ${esc(q.count)}/${esc(q.size)}</span></div>
      <div class="qc-sub">Waiting <span data-since="${esc(q.joined)}">0:00</span></div>
      <button class="btn ghost sm" type="button" data-qleave>Leave queue</button>`;
  } else {
    box.hidden = true;
  }
  updateClocks();
}

// ---------------------------------------------------------------------------
// The Play page
// ---------------------------------------------------------------------------

function screenPlay() {
  play.lastHtml = '';
  if (!play.available) {
    view.innerHTML = `
      <div class="page-head"><div class="titles"><h1>Play</h1><div class="sub">The queue needs the KAYTOS service.</div></div></div>
      <section class="card form" style="max-width:560px"><div class="field"><label>Not connected</label>
        <span class="hint">Set the KAYTOS service address in Settings to queue for mixes.</span></div>
        <div class="actions"><a class="btn ghost" href="#/settings">Settings</a></div></section>`;
    return;
  }
  view.innerHTML = '<div id="play-root" class="play"><div class="loading">Loading the queue…</div></div>';
  clearInterval(play.tick);
  play.tick = setInterval(updateClocks, 250);
  if (play.data) renderPlay();
  pollQueue();
}

function stopPlayView() {
  clearInterval(play.tick);
  play.tick = null;
}

function renderPlay() {
  const root = document.getElementById('play-root');
  if (!root || !play.data) return;
  const d = play.data;
  const m = d.match;
  let html;
  if (m && m.mine && m.prize) {
    html = `<section class="card form" style="max-width:560px"><div class="field"><label>${esc(m.prize.title)}</label>
      <span class="hint">You're in a prize match right now.</span></div><div class="actions"><a class="btn primary" href="#/prize/${m.prize.id}">Open the match</a></div></section>`;
  } else if (m && m.mine) {
    html = matchRoom(m, true);
  } else {
    html = `
      ${playHero(d, m)}
      ${d.queue.inQueue || d.queue.count ? queueHero(d.queue, m) : ''}
      ${m ? `<section class="spectate" aria-label="Mix on the server now"><div class="overline">On the server now</div>${matchRoom(m, false)}</section>` : ''}`;
  }
  if (html !== play.lastHtml) {
    play.lastHtml = html;
    root.innerHTML = html;
  }
  updateClocks();
}

// A ring that fills as the queue fills.
function ring(count, size) {
  const r = 52;
  const c = 2 * Math.PI * r;
  const part = Math.min(1, count / size);
  return `
    <div class="q-ring" role="img" aria-label="${esc(count)} of ${esc(size)} players in the queue">
      <svg viewBox="0 0 120 120" aria-hidden="true">
        <circle cx="60" cy="60" r="${r}" class="q-ring-bg"/>
        <circle cx="60" cy="60" r="${r}" class="q-ring-fg" stroke-dasharray="${(c * part).toFixed(1)} ${c.toFixed(1)}"/>
      </svg>
      <span class="q-count"><b>${esc(count)}</b><span>/ ${esc(size)}</span></span>
    </div>`;
}

function queueHero(q, active) {
  // Names stay hidden until the mix starts: only filled spots and your own.
  const filled = Math.min(q.count, q.size);
  const slots = [];
  for (let i = 0; i < q.size; i++) {
    if (i === 0 && q.inQueue) {
      slots.push(`<li class="q-slot me">${avatar(play.account ? play.account.name : 'You', 'sm', play.account ? play.account.avatar : '')}<span class="ellipsis">You</span></li>`);
    } else if (i < filled) {
      slots.push('<li class="q-slot hidden"><span class="q-mystery" aria-hidden="true">?</span><span>Player waiting</span></li>');
    } else {
      slots.push('<li class="q-slot empty"><span class="q-empty-dot"></span><span>Open spot</span></li>');
    }
  }
  const extra = q.count > q.size ? `<div class="muted small">+${q.count - q.size} more waiting for the next mix</div>` : '';
  const busy = active && !active.mine
    ? `<div class="q-note">${ICON_PLAY}A mix is ${active.state === 'playing' ? 'being played' : 'being set up'} on the server. The next 10 in the queue start right after it.</div>`
    : '';
  return `
    <section class="card q-hero${q.inQueue ? ' searching' : ''}" aria-label="Queue">
      <div class="q-main">
        ${ring(q.count, q.size)}
        <div class="q-text">
          <h2>${q.inQueue ? 'Looking for a mix…' : 'Ready to play?'}</h2>
          <p class="sub">${q.inQueue
            ? `In the queue for <b data-since="${esc(q.joined)}">0:00</b>. Keep KAYTOS open: you get a sound and a notification when the mix starts.`
            : `Join the queue. As soon as ${esc(q.size)} players are in, a mix starts and two captains are drawn.`}</p>
          ${busy}
          <div class="actions">${q.inQueue
            ? `<button class="btn ghost big" type="button" data-qleave>${ICON_X}Leave queue</button>`
            : `<button class="btn primary big" type="button" data-qjoin>${ICON_PLAY}Find match</button>`}</div>
        </div>
      </div>
      <div class="q-list">
        <div class="overline">In the queue · names stay hidden until the mix starts</div>
        <ul class="q-slots">${slots.join('')}</ul>
        ${extra}
      </div>
    </section>`;
}

// The Play page hero (Arena): big title over the map, Join queue, a strip of what's on, and three ways in.
function playHero(d, m) {
  const isCsgo = typeof game !== 'undefined' && game === 'csgo';
  const q = d.queue;
  const live = typeof lastService !== 'undefined' ? lastService : null;
  const top = (typeof pz !== 'undefined' && pz.top) || '';
  const liveText = m && !m.mine
    ? `${esc(m.map || 'Mix')} · ${esc(STATE_LABEL[m.state] || m.state)}`
    : live && live.players ? `${esc(live.map)} · ${esc(live.players)} on` : 'No mix right now';
  const btn = q.inQueue
    ? `<button class="btn ghost big ph-btn" type="button" data-qleave>${ICON_X}Leave queue</button>`
    : `<button class="btn primary big ph-btn" type="button" data-qjoin>${ICON_PLAY}Join queue</button>`;
  const faces = Array.from({ length: Math.min(q.count, 4) }, (_, i) => `<span class="ph-face">${i === 0 && q.inQueue ? esc((play.account && play.account.name || 'Y')[0]) : '?'}</span>`).join('')
    + (q.count > 4 ? `<span class="ph-face more">+${q.count - 4}</span>` : '');
  return `
    <section class="ph-hero">
      <div class="ph-eyebrow">HIDE AND SEEK · ${isCsgo ? 'CS:GO' : 'CS 1.6'} · 5V5 SKILL MIX</div>
      <h1 class="ph-title">Survive.<br>Or seek.</h1>
      <p class="ph-sub">Queue up, get picked by a captain, ban maps and play a 10 minute timer mix on the KAYTOS server.</p>
      <div class="ph-row">
        ${btn}
        <div class="ph-count"><b>${esc(q.count)}<span>/${esc(q.size)}</span></b><span>${q.inQueue ? `in queue · <span data-since="${esc(q.joined)}">0:00</span>` : 'in queue right now'}</span></div>
        ${faces ? `<div class="ph-faces">${faces}</div>` : ''}
      </div>
    </section>
    <section class="ph-strip" aria-label="What's on">
      ${isCsgo ? `<a href="#/home"><span>SERVER</span><b>${d.serverOnline ? 'Online' : 'Being set up'}</b></a>
      <a href="#/duel"><span>1V1 RANKED</span><b>Duel ratings</b></a>` : `<a href="#/mix-live"><span>LIVE NOW</span><b>${liveText}</b></a>
      <a href="#/cash"><span>CASH MATCHES</span><b>${top ? `Open · <em>${esc(top)}</em>` : 'Nothing open'}</b></a>`}
      <a href="#/ranked"><span>RANKED</span><b>T and CT ratings</b></a>
      <a href="#/matches"><span>YOUR LAST MIX</span><b>${d.recent ? `${esc(d.recent.map || 'Mix')} · #${esc(d.recent.id)}` : 'None yet'}</b></a>
    </section>
    <div class="ph-h"><h2>Jump in</h2></div>
    <section class="ph-cards">
      ${isCsgo ? `<a class="ph-card img" href="#/matches" style="--img:url(img/bg-ruins.jpg)">
        <span class="ph-tag dark">CS:GO</span><b>Match history</b><span>Every CS:GO mix, round by round</span></a>
      <a class="ph-card img" href="#/ranked" style="--img:url(img/game-hns.jpg)">
        <span class="ph-tag dark">5V5</span><b>Ranked</b><span>T and CT Elo from CS:GO mixes</span></a>` : `<a class="ph-card img" href="#/mix-live" style="--img:url(img/bg-ruins.jpg)">
        <span class="ph-tag">● LIVE · 30 s delay</span><b>Watch the mix</b><span>Both teams in 3D, side by side</span></a>
      <a class="ph-card gold" href="#/cash"><span class="ph-kick">CASH MATCHES</span><b class="ph-money">${top ? esc(top) : '$'}</b>
        <span>${top ? 'Open now · sign up' : 'Prize matches by KAYTOS'}</span><i class="ph-arrow" aria-hidden="true">→</i></a>`}
      <a class="ph-card img" href="#/duel" style="--img:url(img/game-hns.jpg)">
        <span class="ph-tag dark">1V1</span><b>Duel someone</b><span>/duel or /versus, then /start</span></a>
    </section>`;
}

function howItWorks() {
  const steps = [
    ['Queue', 'Press Find match. When 10 players are in, the mix starts.'],
    ['Captains', 'The two highest-rated of the 10 become captains. A coin flip decides who picks first.'],
    ['Picks', 'Captains take turns picking one of the 2 lowest-rated players left, 30 seconds per pick.'],
    ['Map bans', 'Captains ban maps in turn until one is left. That map is played.'],
    ['Sides', 'A second coin flip decides which team starts as T.'],
    ['Play', 'Join the server. Only the picked players get in. Both captains type /ready to start.']
  ];
  return `
    <section class="card how-play" aria-label="How a mix works">
      <h2>How a mix works</h2>
      <ol class="how-steps">${steps.map(([h, t], i) => `<li><span class="how-n">${i + 1}</span><span><span class="how-h">${esc(h)}</span><span class="how-t">${esc(t)}</span></span></li>`).join('')}</ol>
    </section>`;
}

function recentCard(m) {
  const done = m.state === 'done';
  return `
    <section class="card recent ${done ? 'ok' : 'bad'}" aria-label="Your last mix">
      <div><div class="overline">Your last mix · #${esc(m.id)}</div>
        <h2>${done ? 'Mix finished' : 'Mix canceled'}${m.map ? ' on ' + esc(m.map) : ''}</h2>
        <div class="sub">${esc(m.note || (done ? 'Results are in Match history.' : ''))}</div></div>
      <div class="actions">${done ? '<a class="btn ghost" href="#/matches">Match history</a>' : ''}</div>
    </section>`;
}

// ---------------------------------------------------------------------------
// Match room
// ---------------------------------------------------------------------------

function capOf(m, team) {
  return m.players.find((p) => p.captain && p.team === team) || { name: '?', avatar: '' };
}

function sideOf(m, team) {
  if (!m.tTeam) return '';
  return m.tTeam === team ? 'T' : 'CT';
}

function stepper(state) {
  const at = STEPS.findIndex(([k]) => k === state);
  return `<ol class="stepper" aria-label="Mix progress">${STEPS.map(([k, label], i) => `
    <li class="${i < at ? 'done' : i === at ? 'now' : ''}"${i === at ? ' aria-current="step"' : ''}><span class="st-dot">${i < at ? '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12l5 5 9-10"/></svg>' : i + 1}</span><span class="st-label">${esc(label)}</span></li>`).join('')}</ol>`;
}

function countdown(m, total) {
  return `<span class="cd" data-deadline="${esc(m.deadline)}">0:00</span>
    <span class="cd-bar" aria-hidden="true"><span data-bar-deadline="${esc(m.deadline)}" data-bar-total="${esc(total)}"></span></span>`;
}

function elo(p) {
  if (!p.rated) return '<span class="elo new">New</span>';
  return `<span class="elo"><span class="ta">T ${esc(p.tElo)}</span> · <span class="tb">CT ${esc(p.ctElo)}</span></span>`;
}

function playerLine(p, m) {
  const showOnline = m.state === 'server' || m.state === 'playing';
  return `<li class="tm-p${p.captain ? ' cap' : ''}">
    ${avatar(p.name, 'sm', p.avatar)}
    <span class="tm-name ellipsis">${esc(p.name)}</span>
    ${p.captain ? `<span class="crown" title="Captain">${ICON_CROWN}</span>` : ''}
    ${showOnline ? `<span class="dot${p.online ? '' : ' grey'}" title="${p.online ? 'On the server' : 'Not on the server yet'}"></span>` : ''}
  </li>`;
}

function teamCol(m, team, size) {
  const list = m.players.filter((p) => p.team === team).sort((a, b) => (b.captain - a.captain) || (a.pick - b.pick));
  const rows = list.map((p) => playerLine(p, m));
  for (let i = list.length; i < size; i++) rows.push('<li class="tm-p open"><span class="tm-open"></span><span class="muted">Open spot</span></li>');
  const side = sideOf(m, team);
  const ready = m.state === 'server' ? `<span class="pill ${m.ready[team] ? 'on' : 'wait'}">${m.ready[team] ? 'Ready' : 'Not ready'}</span>` : '';
  const turn = (m.state === 'picking' || m.state === 'banning') && m.turn === team ? '<span class="pill turn">Choosing</span>' : '';
  return `
    <section class="team-col t${team}${m.myTeam === team ? ' mine' : ''}" aria-label="${TEAM_NAME[team]}">
      <div class="tc-head"><span class="tc-name">${TEAM_NAME[team]}${m.myTeam === team ? ' <span class="you">You</span>' : ''}</span>
        <span class="tc-tags">${side ? `<span class="side-tag ${side.toLowerCase()}">${side}</span>` : ''}${turn}${ready}</span></div>
      <ul class="tm-list">${rows.join('')}</ul>
    </section>`;
}

function coin(result, label) {
  // Spins and lands on the winning team's face (A pink, B cyan). The text under it
  // appears when the coin lands.
  return `
    <div class="coin-wrap">
      <div class="coin land-${result === 1 ? 'a' : 'b'}" aria-hidden="true"><span class="face fa">A</span><span class="face fb">B</span></div>
      <div class="coin-result">${label}</div>
    </div>`;
}

function turnBanner(m, what) {
  const cap = capOf(m, m.turn);
  const total = m.state === 'picking' ? 30 : 25;
  return m.myTurn
    ? `<div class="turn-banner mine t${m.turn}" role="status"><span class="tb-text"><b>Your turn</b> · ${esc(what)}</span>${countdown(m, total)}</div>`
    : `<div class="turn-banner t${m.turn}" role="status"><span class="tb-text">${avatar(cap.name, 'sm', cap.avatar)}<b>${esc(cap.name)}</b> (${TEAM_NAME[m.turn]}) is ${m.state === 'picking' ? 'picking' : 'banning'}…</span>${countdown(m, total)}</div>`;
}

function mapName(name) {
  const m = /^([a-z0-9]+)_(.+)$/i.exec(name);
  const nice = (m ? m[2] : name).replace(/[_-]+/g, ' ');
  return { prefix: m ? m[1] : '', nice };
}

function mapHue(name) {
  let h = 0;
  for (const ch of name) h = (h * 31 + ch.charCodeAt(0)) % 360;
  return h;
}

function mapCard(m, map) {
  const ban = m.bans.find((b) => b.map === map);
  const chosen = m.map === map && !ban;
  const can = m.myTurn && m.state === 'banning' && !ban;
  const n = mapName(map);
  const inner = `
    <span class="mc-art" style="--h:${mapHue(map)};${typeof mapImg === 'function' && !/game-hns/.test(mapImg(map)) ? `background-image:url(${mapImg(map)})` : ''}"><span class="mc-prefix">${esc(n.prefix)}</span></span>
    <span class="mc-name">${esc(n.nice)}</span>
    <span class="mc-state">${ban ? `Banned by ${TEAM_NAME[ban.team]}` : chosen ? 'Played' : can ? 'Click to ban' : 'In the pool'}</span>
    ${ban ? `<span class="mc-x">${ICON_X}</span>` : ''}`;
  const cls = `map-card${ban ? ' banned t' + ban.team : ''}${chosen ? ' chosen' : ''}${can ? ' can' : ''}`;
  return can
    ? `<button class="${cls}" type="button" data-ban="${esc(map)}" aria-label="Ban ${esc(map)}">${inner}</button>`
    : `<div class="${cls}">${inner}</div>`;
}

function matchRoom(m, mine) {
  const half = m.players.length / 2;
  const capA = capOf(m, 1);
  const capB = capOf(m, 2);
  const turnCap = (m.state === 'picking' || m.state === 'banning') && m.turn ? capOf(m, m.turn) : null;
  const bigTitle = turnCap ? (m.myTurn ? (m.state === 'picking' ? 'Your pick' : 'Your ban') : `${turnCap.name} ${m.state === 'picking' ? 'picks' : 'bans'}`) : (STATE_LABEL[m.state] || m.state);
  const head = `
    <div class="room-head rx-head">
      <div class="titles"><span class="rx-eyebrow">MIX #${esc(m.id)} · ${esc(String(STATE_LABEL[m.state] || m.state).toUpperCase())}${mine ? '' : ' · WATCHING'}</span>
        ${mine ? `<h1>${esc(bigTitle)}</h1>` : `<h2 class="rx-h2">${esc(bigTitle)}</h2>`}</div>
      ${m.deadline && ['draw', 'picking', 'banning', 'side'].includes(m.state) ? `<span class="rx-clock" data-deadline="${esc(m.deadline)}">0:00</span>` : m.map ? `<span class="room-map">Map <b>${esc(m.map)}</b></span>` : ''}
    </div>
    ${stepper(m.state)}`;
  let body = '';
  if (m.state === 'draw') {
    const first = m.firstPick === 1 ? capA : capB;
    body = `
      <section class="card draw" aria-label="Captains">
        <div class="cap-card t1">${avatar(capA.name, 'big', capA.avatar)}<span class="overline">Captain · Team A</span><b>${esc(capA.name)}</b><span class="cap-elo">${esc(capA.elo || '')} Elo</span></div>
        ${coin(m.firstPick, `<b>${esc(first.name)}</b> picks first`)}
        <div class="cap-card t2">${avatar(capB.name, 'big', capB.avatar)}<span class="overline">Captain · Team B</span><b>${esc(capB.name)}</b><span class="cap-elo">${esc(capB.elo || '')} Elo</span></div>
      </section>
      <p class="room-hint">The two highest-rated players are captains. Picks start in <span data-deadline="${esc(m.deadline)}">0:00</span>.</p>`;
  } else if (m.state === 'picking') {
    const pool = m.players.filter((p) => !p.team);
    body = `
      ${turnBanner(m, 'pick a player')}
      <div class="pick-board">
        ${teamCol(m, 1, half)}
        <section class="pool" aria-label="Players to pick">
          <div class="overline">Not picked yet · ${pool.length}</div>
          <p class="pool-rule">To keep teams even, captains pick one of the <b>2 lowest-rated</b> players left. Higher-rated players open up as the pool shrinks.</p>
          <div class="pool-grid">${pool.slice().sort((a, b) => (a.elo || 0) - (b.elo || 0)).map((p) => {
            const can = m.myTurn && p.pickable;
            const cta = p.pickable ? (m.myTurn ? '<span class="pc-cta">Pick</span>' : '<span class="pc-next">Up next</span>') : '<span class="pc-later">Later</span>';
            const inner = `${avatar(p.name, 'big', p.avatar)}<span class="pc-name ellipsis">${esc(p.name)}</span><span class="pc-avg">${esc(p.elo)} Elo</span>${elo(p)}${cta}`;
            return can
              ? `<button class="pcard can" type="button" data-pick="${esc(p.steamid)}" aria-label="Pick ${esc(p.name)}">${inner}</button>`
              : `<div class="pcard${p.pickable ? ' next' : ' locked'}">${inner}</div>`;
          }).join('')}</div>
        </section>
        ${teamCol(m, 2, half)}
      </div>`;
  } else if (m.state === 'banning') {
    const maps = [...m.pool, ...m.bans.map((b) => b.map)].sort();
    body = `
      ${turnBanner(m, 'ban a map')}
      <div class="map-grid">${maps.map((x) => mapCard(m, x)).join('')}</div>
      <div class="teams-row">${teamCol(m, 1, half)}${teamCol(m, 2, half)}</div>`;
  } else if (m.state === 'side') {
    body = `
      <section class="card draw" aria-label="Side coin flip">
        <div class="cap-card t1">${avatar(capA.name, 'big', capA.avatar)}<span class="overline">Team A</span><b>${esc(capA.name)}</b></div>
        ${coin(m.tTeam, `<b>${TEAM_NAME[m.tTeam]}</b> starts as T`)}
        <div class="cap-card t2">${avatar(capB.name, 'big', capB.avatar)}<span class="overline">Team B</span><b>${esc(capB.name)}</b></div>
      </section>
      <p class="room-hint">Map: <b>${esc(m.map)}</b>. The server opens in <span data-deadline="${esc(m.deadline)}">0:00</span>.</p>`;
  } else if (m.state === 'server' || m.state === 'playing') {
    const live = m.state === 'playing';
    const n = mapName(m.map);
    const online = m.players.filter((p) => p.online).length;
    const join = m.server && mine
      ? `<button class="btn primary big" type="button" data-join="${esc(m.server)}">${ICON_PLAY}${live ? 'Rejoin the server' : 'Join the server'}</button>`
      : specButton(m);
    body = `
      <section class="card server-card" aria-label="Server">
        <span class="mc-art big" style="--h:${mapHue(m.map)}"><span class="mc-prefix">${esc(n.prefix)}</span></span>
        <div class="sv-text">
          <div class="overline">${live ? 'Live now' : 'Map'}</div>
          <h2 class="sv-map">${esc(n.nice)}</h2>
          <div class="sub">${live
            ? 'The mix is running. Pauses and everything else work as usual.'
            : `Only the 10 picked players can join. When everyone is in, <b>both captains type /ready</b> in chat to start.`}</div>
          <div class="sv-meta"><span><span class="dot${online === m.players.length ? '' : ' grey'}"></span>${online} / ${m.players.length} on the server</span>
            ${live ? '' : `<span>Start within <b data-deadline="${esc(m.deadline)}">0:00</b> or the mix is canceled</span>`}</div>
          <div class="actions">${join}${live && mine ? '<a class="btn ghost" href="#/home">Watch live</a>' : ''}</div>
          ${specLine(m)}
          ${m.server ? `<div class="muted small">Server ${esc(m.server)}</div>` : ''}
        </div>
      </section>
      <div class="teams-row">${teamCol(m, 1, half)}${teamCol(m, 2, half)}</div>`;
  }
  return `<div class="room">${head}${body}</div>`;
}

// ---------------------------------------------------------------------------
// Spectating a queue mix (spectator only on the server)
// ---------------------------------------------------------------------------

function specButton(m) {
  if (m.mine || !(m.state === 'server' || m.state === 'playing')) return '';
  const full = (m.spectators || []).length >= (m.specMax || 0);
  if (m.spectating) {
    return `<button class="btn primary big" type="button" data-qspec="${esc(m.id)}">${ICON_PLAY}Join as spectator</button>`;
  }
  return full
    ? '<button class="btn ghost big" type="button" disabled>Spectator slots full</button>'
    : `<button class="btn primary big" type="button" data-qspec="${esc(m.id)}">${ICON_PLAY}Spectate</button>`;
}

function specLine(m) {
  if (!(m.state === 'server' || m.state === 'playing')) return '';
  const list = m.spectators || [];
  const names = list.map((x) => `<span class="chip${x.online ? '' : ' off'}">${esc(x.name)}</span>`).join('');
  return `<div class="spec-line"><span class="overline">Spectators ${list.length} / ${esc(m.specMax || 0)}</span>${names}
    ${m.spectating ? '<span class="muted small">You are on the list: on the server you stay in Spectator for this mix.</span>' : ''}</div>`;
}

// Live page: the queue mix on the server, with Spectate.
function liveQueueHtml() {
  const m = play.data && play.data.match;
  if (!m) return '';
  const onServer = m.state === 'server' || m.state === 'playing';
  const n = mapName(m.map || '');
  const a = m.players.filter((p) => p.team === 1).length;
  const b = m.players.filter((p) => p.team === 2).length;
  const what = onServer
    ? (m.state === 'playing' ? 'Live now' : 'Players are joining')
    : (STATE_LABEL[m.state] || m.state);
  const action = m.mine
    ? '<a class="btn primary" href="#/play">Go to your mix</a>'
    : onServer ? specButton(m).replace(' big', '') : '<a class="btn ghost" href="#/play">Watch picks and bans</a>';
  return `
    <section class="card lq-card" aria-label="Queue mix">
      ${m.map ? `<span class="mc-art" style="--h:${mapHue(m.map)}"><span class="mc-prefix">${esc(n.prefix)}</span></span>` : ''}
      <div class="lq-text">
        <div class="overline">Queue mix #${esc(m.id)} · ${esc(what)}</div>
        <h2>${m.map ? esc(n.nice) : 'Map not picked yet'}</h2>
        <div class="sub">${esc(capOf(m, 1).name)}'s team ${a} vs ${esc(capOf(m, 2).name)}'s team ${b}${onServer ? ` · ${(m.spectators || []).length} / ${esc(m.specMax || 0)} spectators` : ''}</div>
        ${onServer && !m.mine ? '<div class="muted small">Only the picked players can play. Spectate to watch from the server; you stay in Spectator until the mix ends.</div>' : ''}
      </div>
      <div class="lq-actions">${action}</div>
    </section>`;
}

let liveQueueLast = '';
function renderLiveQueue() {
  const box = document.getElementById('live-qmix');
  if (!box) { liveQueueLast = ''; return; }
  const html = liveQueueHtml();
  // A fresh Live page has an empty box: always fill it once.
  if (html !== liveQueueLast || !box.dataset.filled) {
    liveQueueLast = html;
    box.dataset.filled = '1';
    box.innerHTML = html;
  }
}

async function spectateMix(btn, id) {
  if (play.pending) return;
  play.pending = true;
  btn.disabled = true;
  try {
    const r = await hns.account.call('POST', `/qmatch/${id}/spectate`);
    toast('Opening the server - you join as a spectator.', 'ok');
    if (r && r.server) hns.openExternal('steam://connect/' + r.server);
  } catch (err) {
    toast(cleanError(err), 'bad');
  } finally {
    play.pending = false;
    btn.disabled = false;
  }
  play.lastHtml = '';
  liveQueueLast = '';
  await pollQueue();
}

// ---------------------------------------------------------------------------
// Lobby chat (the 10 players of your mix; Team messages reach your team only)
// ---------------------------------------------------------------------------

const chatUi = { el: null, matchId: 0, tab: 'all', lastKey: '', seenId: 0, sending: false, list: [], myTeam: 0, open: true };
try { chatUi.open = localStorage.getItem('kt_chat_open') !== '0'; } catch { /* ignore */ }

function chatTime(at) {
  const d = new Date(Number(at) * 1000);
  return String(d.getHours()).padStart(2, '0') + ':' + String(d.getMinutes()).padStart(2, '0');
}

function buildChat() {
  const el = document.createElement('aside');
  el.className = 'qchat';
  el.setAttribute('aria-label', 'Mix chat');
  el.innerHTML = `
    <div class="qc-head">
      <button class="qc-title" type="button" data-qc-toggle aria-expanded="true">
        <span>Mix chat</span><span class="qc-unread" hidden></span>
      </button>
      <div class="qc-tabs" role="tablist">
        <button type="button" role="tab" data-qc-tab="all" aria-selected="true">All</button>
        <button type="button" role="tab" data-qc-tab="team" aria-selected="false">Team</button>
      </div>
      <button class="qc-min" type="button" data-qc-toggle aria-label="Hide chat">
        <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 9l6 6 6-6"/></svg>
      </button>
    </div>
    <div class="qc-body">
      <div class="qc-list" role="log" aria-live="polite"></div>
      <form class="qc-form" autocomplete="off">
        <input class="qc-input" type="text" maxlength="200" placeholder="Message everyone in the mix" aria-label="Chat message">
        <button class="btn primary qc-send" type="submit">Send</button>
      </form>
    </div>`;
  el.querySelector('.qc-form').addEventListener('submit', (e) => { e.preventDefault(); sendChat(); });
  el.addEventListener('click', (e) => {
    if (e.target.closest('[data-qc-toggle]')) {
      chatUi.open = !chatUi.open;
      try { localStorage.setItem('kt_chat_open', chatUi.open ? '1' : '0'); } catch { /* ignore */ }
      paintChat(true);
      return;
    }
    const t = e.target.closest('[data-qc-tab]');
    if (t && !t.disabled) { chatUi.tab = t.dataset.qcTab; paintChat(true); }
  });
  document.body.appendChild(el);
  return el;
}

function renderChat(m) {
  if (!m || !m.mine || !m.chat) {
    if (chatUi.el) { chatUi.el.remove(); chatUi.el = null; }
    document.body.classList.remove('qchat-on');
    chatUi.matchId = 0;
    return;
  }
  if (chatUi.matchId !== m.id) {
    chatUi.matchId = m.id;
    chatUi.tab = 'all';
    chatUi.lastKey = '';
    chatUi.seenId = 0;
    chatUi.open = true;
  }
  chatUi.list = m.chat;
  chatUi.myTeam = m.myTeam;
  if (!chatUi.el) chatUi.el = buildChat();
  document.body.classList.add('qchat-on');
  paintChat(false);
}

function paintChat(force) {
  const el = chatUi.el;
  if (!el) return;
  if (!chatUi.myTeam && chatUi.tab === 'team') chatUi.tab = 'all';
  el.classList.toggle('closed', !chatUi.open);
  document.body.classList.toggle('qchat-open', chatUi.open);
  el.querySelectorAll('[data-qc-toggle]').forEach((b) => b.setAttribute('aria-expanded', String(chatUi.open)));
  el.querySelectorAll('[data-qc-tab]').forEach((b) => {
    const on = b.dataset.qcTab === chatUi.tab;
    b.setAttribute('aria-selected', String(on));
    b.classList.toggle('on', on);
    if (b.dataset.qcTab === 'team') {
      b.disabled = !chatUi.myTeam;
      b.title = chatUi.myTeam ? `Only ${TEAM_NAME[chatUi.myTeam]} sees these` : 'You can use team chat once you are picked';
    }
  });
  const input = el.querySelector('.qc-input');
  input.placeholder = chatUi.tab === 'team' ? `Message ${TEAM_NAME[chatUi.myTeam]} only` : 'Message everyone in the mix';
  el.classList.toggle('team-tab', chatUi.tab === 'team');

  const shown = chatUi.list.filter((x) => chatUi.tab === 'all' || x.teamOnly);
  const lastId = chatUi.list.length ? chatUi.list[chatUi.list.length - 1].id : 0;
  if (chatUi.open) chatUi.seenId = Math.max(chatUi.seenId, lastId);
  const unread = chatUi.list.filter((x) => x.id > chatUi.seenId && !x.me).length;
  const badge = el.querySelector('.qc-unread');
  badge.hidden = !unread;
  badge.textContent = unread > 9 ? '9+' : String(unread);

  const key = `${chatUi.tab}:${lastId}:${shown.length}`;
  if (!force && key === chatUi.lastKey) return;
  const newFromOthers = chatUi.lastKey && chatUi.list.some((x) => x.id > Number(chatUi.lastKey.split(':')[1] || 0) && !x.me);
  chatUi.lastKey = key;
  const box = el.querySelector('.qc-list');
  const atBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 40;
  box.innerHTML = shown.length
    ? shown.map((x) => `
      <div class="qc-msg${x.me ? ' me' : ''}">
        <span class="qc-meta"><span class="qc-name t${esc(x.team)}">${esc(x.name)}</span>${x.teamOnly ? '<span class="qc-tag">Team</span>' : ''}<span class="qc-time">${esc(chatTime(x.at))}</span></span>
        <span class="qc-text">${esc(x.text)}</span>
      </div>`).join('')
    : `<div class="qc-empty">${chatUi.tab === 'team' ? 'Plan picks and bans with your team here. The other team can’t read it.' : 'Say hi, or talk about which maps to ban.'}</div>`;
  if (atBottom || force) box.scrollTop = box.scrollHeight;
  if (newFromOthers && (!chatUi.open || document.hidden)) beep('msg');
}

async function sendChat() {
  const el = chatUi.el;
  if (!el || chatUi.sending || !chatUi.matchId) return;
  const input = el.querySelector('.qc-input');
  const text = input.value.trim();
  if (!text) return;
  chatUi.sending = true;
  el.querySelector('.qc-send').disabled = true;
  try {
    const r = await hns.account.call('POST', `/qmatch/${chatUi.matchId}/chat`, { text, team: chatUi.tab === 'team' });
    input.value = '';
    if (r && r.chat) { chatUi.list = r.chat; paintChat(false); }
    const box = el.querySelector('.qc-list');
    box.scrollTop = box.scrollHeight;
  } catch (err) {
    toast(cleanError(err), 'bad');
  } finally {
    chatUi.sending = false;
    el.querySelector('.qc-send').disabled = false;
    input.focus();
  }
}

// ---------------------------------------------------------------------------
// Clocks (every 250 ms, no re-render)
// ---------------------------------------------------------------------------

function updateClocks() {
  const t = serverNow();
  document.querySelectorAll('[data-deadline]').forEach((el) => {
    const left = Math.max(0, Number(el.dataset.deadline) - t);
    const s = Math.ceil(left);
    el.textContent = Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
    el.classList.toggle('urgent', left <= 10 && left > 0);
  });
  document.querySelectorAll('[data-bar-deadline]').forEach((el) => {
    const left = Math.max(0, Number(el.dataset.barDeadline) - t);
    el.style.width = Math.min(100, (left / Number(el.dataset.barTotal)) * 100) + '%';
  });
  document.querySelectorAll('[data-since]').forEach((el) => {
    const s = Math.max(0, Math.floor(t - Number(el.dataset.since)));
    el.textContent = Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
  });
}
setInterval(() => { if (!play.tick) updateClocks(); }, 1000);

// ---------------------------------------------------------------------------
// Buttons
// ---------------------------------------------------------------------------

async function playAct(btn, method, path, body, okText) {
  if (play.pending) return;
  play.pending = true;
  if (btn) btn.disabled = true;
  try {
    await hns.account.call(method, path, body);
    if (okText) toast(okText, 'ok');
  } catch (err) {
    toast(cleanError(err), 'bad');
    if (btn) btn.disabled = false;
  } finally {
    play.pending = false;
  }
  play.lastHtml = '';
  await pollQueue();
}

document.addEventListener('click', (e) => {
  const sp = e.target.closest('[data-qspec]');
  if (sp) { spectateMix(sp, sp.dataset.qspec); return; }
  const j = e.target.closest('[data-qjoin]');
  if (j) { playAct(j, 'POST', '/queue/join'); return; }
  const l = e.target.closest('[data-qleave]');
  if (l) { playAct(l, 'POST', '/queue/leave', undefined, 'You left the queue.'); return; }
  const p = e.target.closest('[data-pick]');
  if (p && play.data && play.data.match) { playAct(p, 'POST', `/qmatch/${play.data.match.id}/pick`, { steamid: p.dataset.pick }); return; }
  const b = e.target.closest('[data-ban]');
  if (b && play.data && play.data.match) { playAct(b, 'POST', `/qmatch/${play.data.match.id}/ban`, { map: b.dataset.ban }); }
});
