// Watch the learning bot: every bot (and player with it) on the CS:GO server, live in 3D.
import * as THREE from 'three';
import { toThree } from './common.mjs';
// CS:GO sends the feet, the viewer draws from the middle of the body (1.6): + 36, crouched + 18
import { makeWorld, makeView, toFrame } from './mix.mjs';

const POLL_MS = 600, MARGIN = 0.6, KEEP = 8;
// CS:GO maps that are the same, unit for unit, as one we have in 3D
const MAP_3D = { 'queue_brick-world2': 'rayish_brick-world', 'queue_brick-world': 'rayish_brick-world', mixk_brickworld: 'rayish_brick-world' };
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const num = (n) => Number(n || 0).toLocaleString('en-US');

// what a bot is doing, in words
function doing(p, mode) {
  if (!p.alive) return 'Waiting to spawn';
  if (!p.bot) return p.side === 1 ? 'Player, hiding' : 'Player, seeking';
  const w = p.way;
  if (!w) return mode === 'practice' ? 'Next one' : p.side === 1 ? 'Running away' : 'Chasing';
  const what = w.type === 0 ? 'Drop' : w.type === 2 ? 'Climbing a ladder' : w.type === 3 ? 'Down a ladder' : w.type === 4 ? 'Copying a player\'s move'
    : w.speed > 277 ? 'Long jump' : w.speed > 250 ? 'Jump with pre' : w.speed > 200 ? 'Running jump' : 'Jump';
  return what;
}
const score = (w) => (!w ? '' : w.tries ? `made ${w.made} of ${w.tries}` : 'first try');

export async function mountBots(root, opts) {
  root.innerHTML = `
    <div class="bw">
      <section class="card rv mx-view bw-view"></section>
      <div class="bw-side">
        <div class="bw-stats"></div>
        <div class="bw-list" role="group" aria-label="Bots"></div>
      </div>
    </div>`;
  const $ = (s) => root.querySelector(s);
  const world = makeWorld();
  const view = makeView($('.bw-view'), world, { badge: 'Training', camKey: 'kt_bot_cam', pickLabel: 'Bot to watch', extraButton: '<button type="button" class="mx-closest on" title="Switch to another bot now and then">Auto</button>' });
  const autoBtn = view.$('.mx-closest');
  // where the bot wants to land
  const mark = new THREE.Group();
  const ring = new THREE.Mesh(new THREE.RingGeometry(13, 17, 32), new THREE.MeshBasicMaterial({ color: 0x2ae4f8, transparent: true, opacity: 0.95, side: THREE.DoubleSide, depthTest: false }));
  ring.rotation.x = -Math.PI / 2; ring.renderOrder = 8;
  const beam = new THREE.Mesh(new THREE.CylinderGeometry(1.2, 1.2, 70, 8, 1, true), new THREE.MeshBasicMaterial({ color: 0x2ae4f8, transparent: true, opacity: 0.4, side: THREE.DoubleSide, depthWrite: false }));
  beam.position.y = 35;
  mark.add(ring); mark.add(beam); mark.visible = false;

  let auto = true, watch = null, state = null, renderT = null, newest = 0, lastServer = 0, lag = null, lags = [], switched = 0;
  let timer = 0, raf = 0, dead = false, last = performance.now(), walk = 0, listHtml = '', statHtml = '', optKey = '', tried = 0;
  const hist = new Map();                 // key -> what it was doing when, so text and picture match
  const setAuto = (on) => { auto = on; autoBtn.classList.toggle('on', on); switched = performance.now(); };
  autoBtn.addEventListener('click', () => setAuto(!auto));
  const pick = (key) => { watch = key; setAuto(false); };
  view.select.addEventListener('change', () => pick(view.select.value || null));
  $('.bw-list').addEventListener('click', (e) => { const b = e.target.closest('[data-key]'); if (b) pick(b.dataset.key); });

  const reset = () => { for (const k of [...world.players.keys()]) world.drop(k); hist.clear(); renderT = null; newest = 0; lags = []; lag = null; };

  async function take(feed) {
    state = feed;
    if (!feed.online) { tried++; reset(); return; }
    const map = MAP_3D[feed.map];
    if (!map) { state = { ...feed, mapError: 'The bot is on a map we do not have in 3D yet.' }; reset(); return; }
    if (world.map !== map) { await world.setMap(map, view.renderer); world.scene.add(mark); reset(); }
    const st = feed.serverMs / 1000;
    if (st + 2 < lastServer) reset();
    lastServer = st;
    const seen = new Set();
    for (const info of feed.players) {
      const key = 'u' + info.uid;
      seen.add(key);
      const p = world.player(key, info.name, info.side);
      p.info = info; p.alive = info.alive;
      if (info.side !== p.feedSide) { p.sides.push({ t: st, side: info.side }); p.feedSide = info.side; while (p.sides.length > 3) p.sides.shift(); }
      const lastT = p.frames.length ? p.frames[p.frames.length - 1].t : -1;
      for (const v of info.s) { const f = toFrame(v, 0); f.z += f.st & 1 ? 18 : 36; if (f.t > lastT + 0.001) { p.frames.push(f); if (f.t > newest) newest = f.t; } }
      while (p.frames.length > 2 && p.frames[0].t < newest - KEEP) p.frames.shift();
      const h = hist.get(key) || []; h.push({ t: st, info }); while (h.length > 24) h.shift(); hist.set(key, h);
    }
    for (const k of [...world.players.keys()]) if (!seen.has(k)) { world.drop(k); hist.delete(k); }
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
    const all = [...world.players.values()], bots = all.filter((p) => p.info && p.info.bot);
    if (!watch || !world.players.has(watch)) { watch = (bots[0] || all[0] || {}).key || null; switched = performance.now(); }
    if (auto && bots.length > 1 && performance.now() - switched > 12000) {
      watch = bots[(bots.findIndex((p) => p.key === watch) + 1) % bots.length].key; switched = performance.now();
    }
    const info = watch && at(watch), mode = state && state.mode;
    mark.visible = !!(info && info.alive && info.way);
    if (mark.visible) {
      const o = toThree(info.way.to[0], info.way.to[1], info.way.to[2] + 1);
      mark.position.copy(o); ring.scale.setScalar(1 + Math.sin(performance.now() / 220) * 0.08);
    }
    view.render(watch, dt, info ? doing(info, mode) + (info.way ? ' · ' + score(info.way) : '') : '');

    const key = all.map((p) => p.key + p.name).join('|') + watch;
    if (key !== optKey) { optKey = key; view.select.innerHTML = all.length ? all.map((p) => `<option value="${p.key}"${p.key === watch ? ' selected' : ''}>${esc(p.name)}</option>`).join('') : '<option value="">Nobody</option>'; }
    if (state && state.online) {
      const s = state.stats, pct = s.tries ? Math.round(100 * s.made / s.tries) : 0;
      view.$('.mx-badge').textContent = mode === 'players' ? 'Playing' : mode === 'self' ? 'Bot against bot' : 'Practising';
      const sh = [[`${num(s.mastered)} <small>of ${num(s.ways)}</small>`, 'ways mastered'], [`${pct}%`, 'of all tries made'], [num(s.tries), 'tries'], [num(s.learned), 'moves learned from players']]
        .map(([v, l]) => `<div class="bw-stat"><b>${v}</b><span>${l}</span></div>`).join('');
      if (sh !== statHtml) { statHtml = sh; $('.bw-stats').innerHTML = sh; }
      const lh = all.map((p) => { const i = at(p.key) || p.info; return `<button type="button" class="bw-pl${p.key === watch ? ' on' : ''}" data-key="${p.key}"><b>${esc(p.name)}</b><span>${esc(doing(i, mode))}</span><i>${i.way ? esc(score(i.way)) : ''}</i></button>`; }).join('');
      if (lh !== listHtml) { listHtml = lh; $('.bw-list').innerHTML = lh; }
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
