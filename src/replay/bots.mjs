// Watch the bots: every bot (and player with it) on the CS:GO server, live in 3D.
// CS:GO sends the feet, the viewer draws from the middle of the body (1.6): + 36, crouched + 18
import { makeWorld, makeView, toFrame } from './mix.mjs';

const POLL_MS = 600, MARGIN = 0.6, KEEP = 8;
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const TEAM = { 1: 'Terrorists', 2: 'Counter-Terrorists' };
const num = (n) => Number(n || 0).toLocaleString('en-US');

// what somebody is doing, in words
function doing(p, mode) {
  if (!p.alive) return mode === 'practice' ? 'Waiting to spawn' : p.side === 1 ? 'Caught, back next round' : 'Waiting to spawn';
  if (!p.bot) return p.side === 1 ? 'Player, hiding' : 'Player, seeking';
  if (mode === 'practice') return 'Practising';
  return p.side === 1 ? 'Running away' : 'Chasing';
}

export async function mountBots(root, opts) {
  root.innerHTML = `
    <div class="bw">
      <section class="card rv mx-view bw-view"></section>
      <div class="bw-side">
        <div class="bw-follow" role="group" aria-label="Who to follow"><button type="button" data-team="1">T view</button><button type="button" data-team="2">CT view</button></div>
        <p class="bw-hint"></p>
        <div class="bw-stats"></div>
        <div class="bw-list" role="group" aria-label="Bots"></div>
      </div>
    </div>`;
  const $ = (s) => root.querySelector(s);
  const world = makeWorld();
  const view = makeView($('.bw-view'), world, { badge: 'Training', camKey: 'kt_bot_cam', pickLabel: 'Who to watch' });
  let watch = null, team = 0, want = null, gone = 0, caughtAt = 0, state = null, renderT = null, newest = 0, lastServer = 0, lag = null, lags = [];
  let timer = 0, raf = 0, dead = false, last = performance.now(), walk = 0, listHtml = '', statHtml = '', statAt = 0, optKey = '', hintTxt = '', tried = 0;
  const hist = new Map();                 // key -> what it was doing when, so text and picture match
  // the camera only moves to somebody else when you say so: one player you picked, or "T view" / "CT view" (somebody of
  // that team who is still in the round; the next one when he is caught)
  const remember = () => { try { localStorage.setItem('kt_bot_watch', JSON.stringify({ team, name: want })); } catch { /* fine */ } };
  try { const o = JSON.parse(localStorage.getItem('kt_bot_watch') || 'null'); if (o) { team = o.team === 1 || o.team === 2 ? o.team : 0; want = typeof o.name === 'string' ? o.name : null; } } catch { /* fine */ }
  const showTeam = () => root.querySelectorAll('[data-team]').forEach((b) => { const on = Number(b.dataset.team) === team; b.classList.toggle('on', on); b.setAttribute('aria-pressed', on); });
  const pick = (key) => { const p = world.players.get(key); if (!p) return; watch = key; want = p.name; team = 0; gone = 0; showTeam(); remember(); };
  root.querySelectorAll('[data-team]').forEach((b) => b.addEventListener('click', () => { team = Number(b.dataset.team); want = null; watch = null; showTeam(); remember(); }));
  showTeam();
  view.select.addEventListener('change', () => pick(view.select.value));
  $('.bw-list').addEventListener('click', (e) => { const b = e.target.closest('[data-key]'); if (b) pick(b.dataset.key); });
  const sideOf = (p) => (p.info ? p.info.side : p.side);
  // who is on the screen now
  function choose(all) {
    const now = performance.now();
    if (team) {
      const cur = watch && world.players.get(watch), mine = all.filter((p) => sideOf(p) === team), up = mine.filter((p) => p.cur);
      if (cur && sideOf(cur) === team && cur.cur) { caughtAt = 0; return; }
      if (cur && sideOf(cur) === team) { if (!caughtAt) caughtAt = now; if (now - caughtAt < 1500 || !up.length) return; }
      caughtAt = 0;
      watch = (up[0] || mine[0] || {}).key || null;
      return;
    }
    if (watch && world.players.has(watch)) { gone = 0; return; }
    if (want) {                                   // came back under a new number, or is away for a moment
      const back = all.find((p) => p.name === want);
      if (back) { watch = back.key; gone = 0; return; }
      if (!gone) gone = now;
      if (now - gone < 10000) return;
    }
    watch = (all[0] || {}).key || null; gone = 0;
    if (watch && !want) want = world.players.get(watch).name;
  }

  const reset = () => { for (const k of [...world.players.keys()]) world.drop(k); hist.clear(); renderT = null; newest = 0; lags = []; lag = null; };

  async function take(feed) {
    state = feed;
    if (!feed.online) { tried++; reset(); return; }
    if (world.map !== feed.map) {
      try { await world.setMap(feed.map, view.renderer); } catch (err) { state = { ...feed, mapError: err.message }; reset(); return; }
      reset();
    }
    const st = feed.serverMs / 1000;
    if (st + 2 < lastServer) reset();
    lastServer = st;
    const seen = new Set();
    for (const info of feed.players) {
      const key = 'u' + info.uid;
      seen.add(key);
      const p = world.player(key, info.name, info.side);
      p.info = info; p.alive = info.alive; p.seenAt = performance.now();
      if (info.side !== p.feedSide) { p.sides.push({ t: st, side: info.side }); p.feedSide = info.side; while (p.sides.length > 3) p.sides.shift(); }
      const lastT = p.frames.length ? p.frames[p.frames.length - 1].t : -1;
      for (const v of info.s) { const f = toFrame(v, 0); f.z += f.st & 1 ? 18 : 36; if (f.t > lastT + 0.001) { p.frames.push(f); if (f.t > newest) newest = f.t; } }
      while (p.frames.length > 2 && p.frames[0].t < newest - KEEP) p.frames.shift();
      const h = hist.get(key) || []; h.push({ t: st, info }); while (h.length > 24) h.shift(); hist.set(key, h);
    }
    for (const k of [...world.players.keys()]) if (!seen.has(k) && performance.now() - (world.players.get(k).seenAt || 0) > 5000) { world.drop(k); hist.delete(k); }
    if (newest > 0) {
      lags.push(performance.now() / 1000 - newest); if (lags.length > 16) lags.shift();
      const worst = Math.max(...lags);
      lag = lag == null || Math.abs(worst - lag) > 3 ? worst : worst > lag ? worst : lag + (worst - lag) * 0.03;
    }
  }
  const at = (key) => { const h = hist.get(key); if (!h || !h.length) return null; let r = h[0]; for (const x of h) if (renderT == null || x.t <= renderT) r = x; return r.info; };

  function update(now) {
    if (dead) return;
    const dt = Math.max(0, Math.min(0.1, ((now || performance.now()) - last) / 1000)) || 0;
    last = Math.max(last, now || performance.now());
    if (newest > 0 && lag != null) {
      const target = performance.now() / 1000 - lag - MARGIN;
      if (renderT == null || Math.abs(target - renderT) > 1.5) renderT = target;
      else renderT += dt * (1 + Math.max(-0.05, Math.min(0.05, (target - renderT) * 0.25)));
      if (renderT > newest - 0.02) renderT = newest - 0.02;
    }
    walk = (walk + dt * 1.6) % 1;
    world.pose(renderT, dt, walk, []);
    const all = [...world.players.values()].sort((x, y) => sideOf(x) - sideOf(y) || x.name.localeCompare(y.name, 'en', { numeric: true }));
    choose(all);
    const info = watch && at(watch), mode = state && state.mode;
    view.render(watch, dt, info ? doing(info, mode) : '');

    const key = all.map((p) => p.key + p.name + sideOf(p)).join('|') + watch;
    if (key !== optKey) { optKey = key; view.select.innerHTML = all.length ? [1, 2].map((t) => { const l = all.filter((p) => sideOf(p) === t); return l.length ? `<optgroup label="${TEAM[t]}">${l.map((p) => `<option value="${p.key}"${p.key === watch ? ' selected' : ''}>${esc(p.name)}</option>`).join('')}</optgroup>` : ''; }).join('') : '<option value="">Nobody</option>'; }
    if (state && state.online) {
      const of = (t) => all.filter((p) => sideOf(p) === t), up = (t) => of(t).filter((p) => p.cur), fast = (t) => { const l = up(t); return l.length ? Math.round(l.reduce((n, p) => n + p.cur.speed, 0) / l.length / 10) * 10 : 0; };
      view.$('.mx-badge').textContent = mode === 'players' ? 'Playing' : mode === 'self' ? 'Bot against bot' : 'Practising';
      if (performance.now() - statAt > 500) {
        statAt = performance.now();
        const sh = [[`${up(1).length} <small>of ${of(1).length}</small>`, 'terrorists left'], [num(state.stats.caught), 'caught since the start'], [fast(1), 'T speed now'], [fast(2), 'CT speed now']].map(([v, l]) => `<div class="bw-stat"><b>${v}</b><span>${l}</span></div>`).join('');
        if (sh !== statHtml) { statHtml = sh; $('.bw-stats').innerHTML = sh; }
      }
      const lh = [1, 2].map((t) => { const l = of(t); return l.length ? `<h3 class="bw-team ${t === 1 ? 't' : 'ct'}">${TEAM[t]}</h3>` + l.map((p) => { const i = at(p.key) || p.info; return `<button type="button" class="bw-pl${p.key === watch ? ' on' : ''}${i.alive ? '' : ' out'}" data-key="${p.key}"><b>${esc(p.name)}</b><span>${esc(doing(i, mode))}</span></button>`; }).join('') : ''; }).join('');
      if (lh !== listHtml) { listHtml = lh; $('.bw-list').innerHTML = lh; }
      const ht = team ? `You follow a ${team === 1 ? 'T' : 'CT'}. When he is caught, the camera goes to the next ${team === 1 ? 'T' : 'CT'}.` : want ? `You follow ${want}. The camera stays on him until you pick somebody else.` : '';
      if (ht !== hintTxt) { hintTxt = ht; $('.bw-hint').textContent = ht; }
    }
    let msg = '';
    if (!state) msg = 'Loading…';
    else if (state.mapError) msg = state.mapError;
    else if (!state.online) msg = tried < 14 ? 'Turning on the camera…' : 'The bot is resting. It trains on the CS:GO server when nobody plays a match there.';
    else if (!all.length) msg = 'No bots right now. They come back when the server is empty, or when a player types !bot.';
    view.empty(msg);
    raf = requestAnimationFrame(update);
  }
  async function poll() {
    if (dead) return;
    try { await take(await opts.fetchFeed()); } catch { /* try again */ }
    if (!dead) timer = setTimeout(poll, document.hidden ? 4000 : POLL_MS);
  }
  await poll();
  raf = requestAnimationFrame(update);
  return { destroy() { dead = true; clearTimeout(timer); cancelAnimationFrame(raf); for (const k of [...world.players.keys()]) world.drop(k); view.destroy(); } };
}
