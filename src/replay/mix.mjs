// KAYTOS mix server in 3D: live gameplay (a T window and a CT window on one clock)
// and round replays. One scene with the map and every player; each window is a
// camera into it, and all windows draw the same moment every frame.
import * as THREE from 'three';
import { ST_DUCK, ST_GROUND, toThree, ensureMap, buildMap, buildGhost, dir } from './common.mjs';

const POLL_MS = 500;
const MARGIN = 1.0;            // live: seconds of buffer on top of the slowest recent delivery
const KEEP = 8;                // live: seconds of positions kept per player
const SIDE_TINT = { 1: 0xffc2a8, 2: 0xb4dcff };
const SIDE_NAME = { 1: 'T', 2: 'CT' };

const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const clock = (sec) => { sec = Math.max(0, sec); return `${Math.floor(sec / 60)}:${String(Math.floor(sec % 60)).padStart(2, '0')}`; };
const secs = (ms) => (ms / 1000).toFixed(1) + 's';

// ------------------------------------------------------------------ tracks
const hspeed = (a, b) => (b.t > a.t ? Math.hypot(b.x - a.x, b.y - a.y) / (b.t - a.t) : 0);
const jump = (a, b) => b.t - a.t > 0.6 || Math.hypot(b.x - a.x, b.y - a.y, b.z - a.z) / Math.max(0.01, b.t - a.t) > 3500;
const toFrame = (v, base) => ({ t: (v[0] - base) / 1000, x: v[1] / 10, y: v[2] / 10, z: v[3] / 10, pitch: v[4] / 10, yaw: v[5] / 10, st: v[6] });

// position at a moment: a smooth curve through the points, snapping over teleports
function sample(f, time) {
  if (!f.length || time < f[0].t - 0.25) return null;
  if (time <= f[0].t) return { ...f[0], speed: 0 };
  if (time >= f[f.length - 1].t) {
    const a = f[f.length - 1], b = f[Math.max(0, f.length - 2)];
    return { ...a, speed: a.t > b.t && !jump(b, a) ? hspeed(b, a) : 0, last: true };
  }
  let lo = 0, hi = f.length - 1;
  while (hi - lo > 1) { const m = (lo + hi) >> 1; if (f[m].t <= time) lo = m; else hi = m; }
  const a = f[lo], b = f[hi], h = b.t - a.t;
  const k = h > 0 ? (time - a.t) / h : 0;
  const segs = [];
  for (let i = Math.max(1, lo - 1); i <= Math.min(f.length - 1, hi + 1); i++) if (!jump(f[i - 1], f[i])) segs.push(hspeed(f[i - 1], f[i]));
  const speed = segs.length ? segs.reduce((x, y) => x + y, 0) / segs.length : 0;
  if (jump(a, b)) return { ...(k < 1 ? a : b), speed };
  const pa = f[lo - 1] && !jump(f[lo - 1], a) ? f[lo - 1] : null;
  const nb = f[hi + 1] && !jump(b, f[hi + 1]) ? f[hi + 1] : null;
  const k2 = k * k, k3 = k2 * k;
  const h00 = 2 * k3 - 3 * k2 + 1, h10 = k3 - 2 * k2 + k, h01 = -2 * k3 + 3 * k2, h11 = k3 - k2;
  const slope = (prev, cur, next, get) => {
    if (prev && next && next.t > prev.t) return (get(next) - get(prev)) / (next.t - prev.t);
    if (next && next.t > cur.t) return (get(next) - get(cur)) / (next.t - cur.t);
    if (prev && cur.t > prev.t) return (get(cur) - get(prev)) / (cur.t - prev.t);
    return 0;
  };
  const curve = (get) => h00 * get(a) + h10 * h * slope(pa, a, b, get) + h01 * get(b) + h11 * h * slope(a, b, nb, get);
  const unwrap = (v) => { let d = v - a.yaw; while (d > 180) d -= 360; while (d < -180) d += 360; return a.yaw + d; };
  return {
    x: curve((r) => r.x), y: curve((r) => r.y), z: curve((r) => r.z),
    pitch: Math.max(-89, Math.min(89, curve((r) => r.pitch))), yaw: curve((r) => unwrap(r.yaw)),
    st: k < 0.5 ? a.st : b.st, speed
  };
}

function nameTag(text, side) {
  const c = document.createElement('canvas');
  c.width = 512; c.height = 96;
  const g = c.getContext('2d');
  g.font = '600 46px Inter, Arial, sans-serif';
  const w = Math.min(500, g.measureText(text).width + 44);
  g.fillStyle = side === 1 ? 'rgba(70,28,16,0.78)' : 'rgba(12,30,52,0.78)';
  g.beginPath(); g.roundRect((512 - w) / 2, 14, w, 68, 34); g.fill();
  g.fillStyle = side === 1 ? '#ffd2bf' : '#cfe9ff'; g.textAlign = 'center'; g.textBaseline = 'middle';
  g.fillText(text, 256, 49, 470);
  const tx = new THREE.CanvasTexture(c);
  tx.colorSpace = THREE.SRGBColorSpace;
  const sp = new THREE.Sprite(new THREE.SpriteMaterial({ map: tx, depthTest: false, transparent: true }));
  sp.scale.set(64, 12, 1);
  sp.renderOrder = 10;
  return sp;
}

// ------------------------------------------------------------------ the world: map + players
function makeWorld() {
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x1d2c42);
  scene.fog = new THREE.Fog(0x5f7fa6, 4000, 14000);
  const players = new Map();     // key -> { key, name, side, ghost, tag, frames, cur }
  let mapName = null;
  return {
    scene, players,
    get map() { return mapName; },
    async setMap(name, renderer) {
      if (mapName === name) return;
      await ensureMap(name);
      for (const ch of [...scene.children]) scene.remove(ch);
      for (const p of players.values()) { scene.add(p.ghost.group); scene.add(p.tag); }
      buildMap(scene, renderer, name);
      mapName = name;
    },
    player(key, name, side) {
      let p = players.get(key);
      if (p && p.side !== side) { this.drop(key); p = null; }
      if (!p) {
        const ghost = buildGhost(SIDE_TINT[side] || 0xd8f6ff);
        const tag = nameTag(name, side);
        scene.add(ghost.group); scene.add(tag);
        p = { key, name, side, ghost, tag, frames: [], cur: null, alive: true };
        players.set(key, p);
      } else if (p.name !== name) {
        scene.remove(p.tag); p.tag.material.map.dispose();
        p.tag = nameTag(name, side); scene.add(p.tag); p.name = name;
      }
      return p;
    },
    drop(key) {
      const p = players.get(key);
      if (!p) return;
      scene.remove(p.ghost.group); scene.remove(p.tag);
      p.tag.material.map.dispose(); p.tag.material.dispose();
      players.delete(key);
    },
    // move everyone to this moment
    pose(time, dt, walk) {
      for (const p of players.values()) {
        const s = p.alive !== false && time != null ? sample(p.frames, time) : null;
        p.cur = s;
        if (!s) { p.ghost.group.visible = false; p.tag.visible = false; continue; }
        const duck = (s.st & ST_DUCK) !== 0, ground = (s.st & ST_GROUND) !== 0;
        const origin = toThree(s.x, s.y, s.z);
        p.origin = origin; p.duck = duck;
        p.ghost.group.position.copy(origin);
        p.ghost.group.rotation.y = THREE.MathUtils.degToRad(s.yaw);
        p.ghost.setPose(!ground ? (duck ? 'crouch' : 'jump') : s.speed > 40 ? (duck ? 'crun' : 'run') : duck ? 'crouch' : 'idle', (walk * Math.max(0.3, s.speed / 250)) % 1);
        p.tag.position.copy(origin).add(new THREE.Vector3(0, duck ? 34 : 50, 0));
        p.ghost.group.visible = true; p.tag.visible = true;
      }
    }
  };
}

// ------------------------------------------------------------------ a window into the world
function makeView(root, world, opts) {
  root.innerHTML = `
    <div class="rv-stage mx-stage">
      <canvas class="rv-canvas"></canvas>
      <div class="mx-badge ${opts.badgeClass || ''}">${opts.badge || ''}</div>
      <div class="lv-who"><b class="mx-name"></b><span class="mx-where"></span></div>
      <div class="rv-speed"><b class="rv-u">0</b> u/s</div>
      <div class="mx-dead" hidden>Dead</div>
      <div class="lv-empty" hidden></div>
    </div>
    <div class="rv-bar mx-bar">
      <div class="mx-pick"><select aria-label="${esc(opts.pickLabel || 'Player')}"></select>${opts.extraButton || ''}</div>
      <div class="rv-group" role="group" aria-label="Camera">
        <button type="button" data-cam="fp">First person</button><button type="button" data-cam="chase">Chase</button><button type="button" data-cam="free">Free</button>
      </div>
    </div>`;
  const $ = (s) => root.querySelector(s);
  const canvas = $('canvas');
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  const camera = new THREE.PerspectiveCamera(80, 16 / 9, 2, 20000);
  let camMode = 'chase';
  try { camMode = localStorage.getItem(opts.camKey) || 'chase'; } catch { /* fine */ }
  let free = { yaw: 0.6, pitch: 0.45, dist: 300 }, dragging = null, chaseYaw = null, chaseKey = null, eyeH = null;
  const setCam = (m) => {
    camMode = m;
    root.querySelectorAll('[data-cam]').forEach((b) => b.classList.toggle('on', b.dataset.cam === m));
    $('.mx-stage').classList.toggle('grab', m === 'free');
  };
  root.querySelectorAll('[data-cam]').forEach((b) => b.addEventListener('click', () => { setCam(b.dataset.cam); try { localStorage.setItem(opts.camKey, camMode); } catch { /* fine */ } }));
  setCam(['fp', 'chase', 'free'].includes(camMode) ? camMode : 'chase');
  canvas.addEventListener('pointerdown', (e) => { if (camMode === 'free') { dragging = { x: e.clientX, y: e.clientY }; canvas.setPointerCapture(e.pointerId); } });
  canvas.addEventListener('pointermove', (e) => {
    if (!dragging) return;
    free.yaw -= (e.clientX - dragging.x) * 0.008; free.pitch = Math.min(1.4, Math.max(-0.3, free.pitch + (e.clientY - dragging.y) * 0.006));
    dragging = { x: e.clientX, y: e.clientY };
  });
  canvas.addEventListener('pointerup', () => { dragging = null; });
  canvas.addEventListener('wheel', (e) => { if (camMode === 'free') { e.preventDefault(); free.dist = Math.min(1500, Math.max(80, free.dist * (e.deltaY > 0 ? 1.12 : 0.89))); } }, { passive: false });
  const resize = () => {
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !h) return;
    renderer.setSize(w, h, false); camera.aspect = w / h; camera.updateProjectionMatrix();
  };
  const ro = new ResizeObserver(resize); ro.observe(canvas); resize();
  const overview = new THREE.Vector3();

  return {
    renderer, root, $,
    select: $('select'),
    render(target, dt, label) {
      const p = target ? world.players.get(target) : null;
      const s = p && p.cur;
      for (const q of world.players.values()) {
        if (!q.cur) continue;
        q.ghost.group.visible = !(q === p && camMode === 'fp');
        q.tag.visible = q !== p || camMode === 'free';
      }
      if (s) {
        eyeH = eyeH == null ? (p.duck ? 12 : 17) : eyeH + ((p.duck ? 12 : 17) - eyeH) * (1 - Math.exp(-dt * 14));
        const eye = p.origin.clone().add(new THREE.Vector3(0, eyeH, 0));
        if (camMode === 'fp') {
          camera.position.copy(eye); camera.lookAt(eye.clone().add(dir(s.pitch, s.yaw)));
        } else if (camMode === 'chase') {
          chaseYaw = chaseYaw == null || chaseKey !== target ? s.yaw : chaseYaw + (((s.yaw - chaseYaw + 540) % 360) - 180) * (1 - Math.exp(-dt * 6));
          chaseKey = target;
          camera.position.copy(eye).add(dir(0, chaseYaw).multiplyScalar(-150)).add(new THREE.Vector3(0, 46, 0));
          camera.lookAt(eye.clone().add(dir(0, chaseYaw).multiplyScalar(60)));
        } else {
          const cy = THREE.MathUtils.degToRad(s.yaw) + free.yaw;
          camera.position.copy(p.origin).add(new THREE.Vector3(-Math.cos(cy) * Math.cos(free.pitch), Math.sin(free.pitch), Math.sin(cy) * Math.cos(free.pitch)).multiplyScalar(free.dist));
          camera.lookAt(p.origin);
        }
        $('.mx-name').textContent = p.name;
        $('.mx-where').textContent = label || '';
        $('.rv-u').textContent = Math.round(s.speed);
        $('.mx-dead').hidden = true;
      } else {
        // nobody to follow (or they died): look over the map from above
        const pts = [...world.players.values()].filter((q) => q.cur);
        if (pts.length) { overview.set(0, 0, 0); for (const q of pts) overview.add(q.origin); overview.divideScalar(pts.length); }
        const a = performance.now() / 1000 * 0.06;
        camera.position.set(overview.x + Math.cos(a) * 900, overview.y + 700, overview.z + Math.sin(a) * 900);
        camera.lookAt(overview);
        $('.mx-name').textContent = p ? p.name : '';
        $('.mx-where').textContent = p ? 'Dead' : '';
        $('.rv-u').textContent = '0';
        $('.mx-dead').hidden = !p;
      }
      renderer.render(world.scene, camera);
    },
    empty(text) { const el = $('.lv-empty'); el.innerHTML = text ? `<div><b>${esc(text)}</b></div>` : ''; el.hidden = !text; },
    destroy() { ro.disconnect(); renderer.dispose(); }
  };
}

// ================================================================== LIVE: T window + CT window
export async function mountMixLive(root, opts) {
  root.innerHTML = `
    <div class="mx-top">
      <span class="lv-badge static"><i></i>LIVE</span>
      <span class="mx-map"></span><span class="mx-round"></span><span class="mx-clock"></span><span class="mx-score"></span>
    </div>
    <div class="mx-views">
      <section class="card rv mx-view" data-view="t"></section>
      <section class="card rv mx-view" data-view="ct"></section>
    </div>
    <div class="mx-kills" aria-live="polite"></div>`;
  const $ = (s) => root.querySelector(s);
  const world = makeWorld();
  const tView = makeView($('[data-view="t"]'), world, { badge: 'Terrorists', badgeClass: 't', camKey: 'kt_mix_cam_t', pickLabel: 'Terrorist to watch' });
  const ctView = makeView($('[data-view="ct"]'), world, {
    badge: 'Counter-Terrorists', badgeClass: 'ct', camKey: 'kt_mix_cam_ct', pickLabel: 'Counter-Terrorist to watch',
    extraButton: '<button type="button" class="mx-closest" title="Always follow the CT closest to the T you watch">Closest CT</button>'
  });
  const closestBtn = ctView.$('.mx-closest');
  let closest = true;
  try { closest = localStorage.getItem('kt_mix_closest') !== '0'; } catch { /* default on */ }
  closestBtn.classList.toggle('on', closest);
  let watchT = null, watchCT = null, state = { online: false }, renderT = null, newest = 0, lastServer = 0;
  let lags = [], lag = null, timer = 0, raf = 0, dead = false, last = performance.now(), walk = 0, listsKey = '', closestAt = 0, killsHtml = '';
  const uidKey = (uid) => 'u' + uid;

  closestBtn.addEventListener('click', () => {
    closest = !closest;
    closestBtn.classList.toggle('on', closest);
    try { localStorage.setItem('kt_mix_closest', closest ? '1' : '0'); } catch { /* fine */ }
  });
  tView.select.addEventListener('change', () => { watchT = tView.select.value || null; });
  ctView.select.addEventListener('change', () => {
    watchCT = ctView.select.value || null;
    if (closest) { closest = false; closestBtn.classList.remove('on'); try { localStorage.setItem('kt_mix_closest', '0'); } catch { /* fine */ } }
  });

  async function take(feed) {
    state = feed;
    if (!feed.online || !feed.map) {
      for (const k of [...world.players.keys()]) world.drop(k);
      renderT = null; newest = 0; lags = []; lag = null;
      return;
    }
    if (world.map !== feed.map) {
      try { await world.setMap(feed.map, tView.renderer); } catch (err) { state = { ...feed, mapError: err.message }; return; }
      for (const k of [...world.players.keys()]) world.drop(k);
      renderT = null; newest = 0; lags = []; lag = null;
    }
    const serverT = feed.serverMs / 1000;
    if (serverT + 2 < lastServer) { for (const k of [...world.players.keys()]) world.drop(k); renderT = null; newest = 0; lags = []; lag = null; }
    lastServer = serverT;
    const seen = new Set();
    for (const info of feed.players) {
      const key = uidKey(info.uid);
      seen.add(key);
      const p = world.player(key, info.name, info.side);
      p.info = info;
      p.alive = info.alive;
      const lastT = p.frames.length ? p.frames[p.frames.length - 1].t : -1;
      for (const v of info.s) {
        const f = toFrame(v, 0);
        if (f.t <= lastT + 0.001) continue;
        p.frames.push(f);
        if (f.t > newest) newest = f.t;
      }
      while (p.frames.length > 2 && p.frames[0].t < newest - KEEP) p.frames.shift();
    }
    for (const k of [...world.players.keys()]) if (!seen.has(k)) world.drop(k);
    if (newest > 0) {
      lags.push(performance.now() / 1000 - newest);
      if (lags.length > 20) lags.shift();
      const worst = Math.max(...lags);
      lag = lag == null || Math.abs(worst - lag) > 3 ? worst : worst > lag ? worst : lag + (worst - lag) * 0.02;
    }
  }

  function fillLists() {
    const list = (side) => [...world.players.values()].filter((p) => p.side === side).sort((a, b) => a.name.localeCompare(b.name));
    const key = [...world.players.values()].map((p) => p.key + p.name + p.side + (p.alive ? 1 : 0)).join('|') + watchT + watchCT + closest;
    if (key === listsKey) return;
    listsKey = key;
    const opt = (p, sel) => `<option value="${p.key}"${p.key === sel ? ' selected' : ''}>${esc(p.name)}${p.alive ? '' : ' (dead)'}</option>`;
    const ts = list(1), cts = list(2);
    tView.select.innerHTML = ts.length ? ts.map((p) => opt(p, watchT)).join('') : '<option value="">No Terrorists</option>';
    ctView.select.innerHTML = cts.length ? cts.map((p) => opt(p, watchCT)).join('') : '<option value="">No Counter-Terrorists</option>';
  }

  function update(now) {
    if (dead) return;
    const dt = Math.max(0, Math.min(0.1, ((now || performance.now()) - last) / 1000)) || 0;
    last = Math.max(last, now || performance.now());
    if (newest > 0 && lag != null) {
      const target = performance.now() / 1000 - lag - MARGIN;
      if (renderT == null || Math.abs(target - renderT) > 1.5) renderT = target;
      else renderT += dt * (1 + Math.max(-0.04, Math.min(0.04, (target - renderT) * 0.25)));
      if (renderT > newest - 0.02) renderT = newest - 0.02;
    }
    walk = (walk + dt * 1.6) % 1;
    world.pose(renderT, dt, walk);

    // who each window follows: a T you picked (or the first one alive), and a CT you picked or the closest one
    const ts = [...world.players.values()].filter((p) => p.side === 1);
    const cts = [...world.players.values()].filter((p) => p.side === 2);
    if (!watchT || !world.players.has(watchT)) watchT = (ts.find((p) => p.cur) || ts[0] || {}).key || null;
    if (!watchCT || !world.players.has(watchCT)) watchCT = (cts.find((p) => p.cur) || cts[0] || {}).key || null;
    const tp = watchT && world.players.get(watchT);
    if (closest && tp && tp.cur && now - closestAt > 300) {
      closestAt = now;
      let best = null, bd = Infinity;
      for (const c of cts) if (c.cur) { const d = c.origin.distanceTo(tp.origin); if (d < bd) { bd = d; best = c; } }
      const curC = watchCT && world.players.get(watchCT);
      const curD = curC && curC.cur ? curC.origin.distanceTo(tp.origin) : Infinity;
      if (best && best.key !== watchCT && bd < curD * 0.85) watchCT = best.key;   // switch only when clearly closer
    }
    fillLists();
    const cp = watchCT && world.players.get(watchCT);
    const dist = tp && tp.cur && cp && cp.cur ? Math.round(tp.origin.distanceTo(cp.origin)) : null;
    tView.render(watchT, dt, tp && tp.cur ? 'Terrorist' : '');
    ctView.render(watchCT, dt, cp && cp.cur ? (closest ? 'Closest CT' : 'Counter-Terrorist') + (dist != null ? ` · ${dist} units away` : '') : '');

    // round info and kills, on the same clock
    const st = state;
    $('.mx-map').textContent = st.map || '';
    $('.mx-round').textContent = st.mix && st.round ? `Round ${st.round}` : st.online ? 'Warm-up / public' : '';
    let cl = '';
    if (st.online && renderT != null && st.roundStartMs) {
      if (st.freezeEndMs && renderT * 1000 >= st.freezeEndMs) cl = clock(renderT - st.freezeEndMs / 1000);
      else if (st.phase >= 1) cl = 'Freeze time';
    }
    $('.mx-clock').textContent = cl;
    $('.mx-score').textContent = st.mix ? `A ${st.scoreA} – ${st.scoreB} B` : '';
    const names = new Map((st.players || []).map((p) => [p.uid, p]));
    const kills = (st.events || []).filter((e) => renderT != null && e.ms / 1000 <= renderT && e.ms / 1000 > renderT - 7).slice(-5);
    const kh = kills.map((e) => {
      const k = names.get(e.killer), v = names.get(e.victim);
      const nm = (p) => p ? `<b class="s${p.side}">${esc(p.name)}</b>` : '<b>?</b>';
      return `<div class="mx-kill">${e.kind === 1 ? `${nm(k)} <span>stabbed</span> ${nm(v)}` : `${nm(v)} <span>${e.kind === 2 ? 'fell' : 'died'}</span>`}</div>`;
    }).join('');
    if (kh !== killsHtml) { killsHtml = kh; $('.mx-kills').innerHTML = kh; }

    let msg = '';
    if (st.mapError) msg = st.mapError;
    else if (!st.online) msg = st.server ? 'Waiting for the mix server to send live gameplay.' : 'The mix server is offline right now.';
    else if (!world.players.size) msg = 'Nobody is playing right now.';
    tView.empty(msg && !ts.length ? msg : !ts.length && st.online ? 'No Terrorists right now.' : '');
    ctView.empty(msg && !cts.length ? msg : !cts.length && st.online ? 'No Counter-Terrorists right now.' : '');
    raf = requestAnimationFrame(update);
  }

  async function poll() {
    if (dead) return;
    try { await take(await opts.fetchFeed()); } catch { state = { online: false }; }
    if (!dead) timer = setTimeout(poll, document.hidden ? POLL_MS * 3 : POLL_MS);
  }
  await poll();
  raf = requestAnimationFrame(update);
  return {
    destroy() {
      dead = true; clearTimeout(timer); cancelAnimationFrame(raf);
      for (const k of [...world.players.keys()]) world.drop(k);
      tView.destroy(); ctView.destroy();
    }
  };
}

// ================================================================== REPLAY: one whole round, T and CT windows
export async function mountMixReplay(root, rep, opts = {}) {
  root.innerHTML = `
    <div class="mx-rep2">
      <div class="mx-views">
        <section class="card rv mx-view" data-view="t"></section>
        <section class="card rv mx-view" data-view="ct"></section>
      </div>
      <div class="rv-bar mx-rep-bar">
        <button class="rv-play" type="button" aria-label="Pause">❚❚</button>
        <div class="mx-seek"><input class="rv-seek" type="range" min="0" max="1000" value="0" aria-label="Round position"><div class="mx-marks"></div></div>
        <span class="mx-time"></span>
        <div class="rv-group" role="group" aria-label="Speed">
          <button type="button" data-speed="0.25">0.25×</button><button type="button" data-speed="0.5">0.5×</button><button type="button" data-speed="1" class="on">1×</button><button type="button" data-speed="2">2×</button>
        </div>
      </div>
      <div class="mx-kills mx-rep-kills" aria-live="polite"></div>
      <div class="mx-rep-info">
        <div class="mx-rep-sum"></div>
        <div class="mx-rep-col"><h4>Terrorists <span class="muted">survive time</span></h4><div class="mx-rep-ts"></div></div>
        <div class="mx-rep-col"><h4>Counter-Terrorists <span class="muted">stabs</span></h4><div class="mx-rep-cts"></div></div>
        <div class="mx-rep-col"><h4>What happened</h4><div class="mx-rep-events"></div></div>
      </div>
    </div>`;
  const $ = (s) => root.querySelector(s);
  const world = makeWorld();
  const tView = makeView($('[data-view="t"]'), world, { badge: `Round ${rep.no} · Terrorists`, badgeClass: 't', camKey: 'kt_mix_cam_rt', pickLabel: 'Terrorist to watch' });
  const ctView = makeView($('[data-view="ct"]'), world, {
    badge: `Round ${rep.no} · Counter-Terrorists`, badgeClass: 'ct', camKey: 'kt_mix_cam_rct', pickLabel: 'Counter-Terrorist to watch',
    extraButton: '<button type="button" class="mx-closest" title="Always follow the CT closest to the T you watch">Closest CT</button>'
  });
  await world.setMap(rep.map, tView.renderer);

  const byId = new Map(rep.players.map((p) => [p.id, p]));
  let end = rep.lengthMs / 1000;
  for (const p of rep.players) {
    const w = world.player(p.id, p.name, p.side);
    w.frames = String(rep.frames[p.id] || '').split(';').filter(Boolean).map((x) => x.split(',').map(Number)).filter((v) => v.length === 7).map((v) => toFrame(v, 0));
    w.info = p;
    const death = rep.events.find((e) => e.victim === p.id);
    w.diedAt = death ? death.ms / 1000 : null;          // gone once they die
    if (w.frames.length) end = Math.max(end, w.frames[w.frames.length - 1].t);
  }
  const freeze = rep.freezeMs / 1000;
  const tPlayers = rep.players.filter((p) => p.side === 1).sort((a, b) => b.surviveMs - a.surviveMs);
  const ctPlayers = rep.players.filter((p) => p.side === 2).sort((a, b) => b.kills - a.kills);
  let t = 0, playing = true, speed = 1, raf = 0, dead = false, last = performance.now(), walk = 0, closestAt = 0, killsHtml = '';
  let watchT = opts.player && byId.has(opts.player) && byId.get(opts.player).side === 1 ? opts.player : (tPlayers[0] || {}).id || null;
  let watchCT = opts.player && byId.has(opts.player) && byId.get(opts.player).side === 2 ? opts.player : (ctPlayers[0] || {}).id || null;
  let closest = !(opts.player && byId.has(opts.player) && byId.get(opts.player).side === 2);
  const closestBtn = ctView.$('.mx-closest');
  closestBtn.classList.toggle('on', closest);

  // summary, players and events
  $('.mx-rep-sum').innerHTML = `<b>Round ${rep.no}</b><span>${esc(rep.result)}</span><span class="muted">${clock(rep.lengthMs / 1000 - freeze)} played · Team ${rep.ttTeam === 1 ? 'A' : 'B'} hid</span>`;
  const row = (p) => `<button type="button" class="mx-pl s${p.side}" data-id="${esc(p.id)}">
      <span class="mx-pl-name ellipsis">${esc(p.name)}</span>
      <span class="mx-pl-stat">${p.side === 1 ? `${secs(p.surviveMs)}${p.alive ? ' · survived' : ''}` : `${p.kills} ${p.kills === 1 ? 'stab' : 'stabs'}`}</span>
    </button>`;
  $('.mx-rep-ts').innerHTML = tPlayers.map(row).join('') || '<div class="muted small">No Terrorists.</div>';
  $('.mx-rep-cts').innerHTML = ctPlayers.map(row).join('') || '<div class="muted small">No Counter-Terrorists.</div>';
  const nm = (id) => { const p = byId.get(id); return p ? `<b class="s${p.side}">${esc(p.name)}</b>` : '<b>?</b>'; };
  $('.mx-rep-events').innerHTML = rep.events.length ? rep.events.map((e, i) => `<button type="button" class="mx-ev" data-ev="${i}">
      <span class="mx-ev-t">${clock(Math.max(0, e.ms / 1000 - freeze))}</span>
      <span>${e.kind === 'kill' ? `${nm(e.killer)} stabbed ${nm(e.victim)}` : `${nm(e.victim)} ${e.kind === 'fall' ? 'fell' : 'died'}`}</span></button>`).join('')
    : '<div class="muted small">Nobody died this round.</div>';
  $('.mx-marks').innerHTML = rep.events.map((e) => `<i style="left:${Math.min(100, (e.ms / 1000 / end) * 100)}%"></i>`).join('');

  const fill = () => {
    tView.select.innerHTML = tPlayers.map((p) => `<option value="${esc(p.id)}"${p.id === watchT ? ' selected' : ''}>${esc(p.name)}</option>`).join('') || '<option value="">No Terrorists</option>';
    ctView.select.innerHTML = ctPlayers.map((p) => `<option value="${esc(p.id)}"${p.id === watchCT ? ' selected' : ''}>${esc(p.name)}</option>`).join('') || '<option value="">No Counter-Terrorists</option>';
    root.querySelectorAll('.mx-pl').forEach((b) => b.classList.toggle('on', b.dataset.id === watchT || b.dataset.id === watchCT));
    closestBtn.classList.toggle('on', closest);
  };
  fill();
  const setClosest = (on) => { closest = on; closestBtn.classList.toggle('on', on); };
  closestBtn.addEventListener('click', () => setClosest(!closest));
  tView.select.addEventListener('change', () => { watchT = tView.select.value || null; fill(); });
  ctView.select.addEventListener('change', () => { watchCT = ctView.select.value || null; setClosest(false); fill(); });
  root.querySelectorAll('.mx-pl').forEach((b) => b.addEventListener('click', () => {
    const p = byId.get(b.dataset.id);
    if (!p) return;
    if (p.side === 1) watchT = p.id; else { watchCT = p.id; setClosest(false); }
    fill();
  }));
  root.querySelectorAll('.mx-ev').forEach((b) => b.addEventListener('click', () => {
    const e = rep.events[Number(b.dataset.ev)];
    t = Math.max(0, e.ms / 1000 - 3);                 // a few seconds before it happens
    const v = byId.get(e.victim), k = byId.get(e.killer);
    if (v && v.side === 1) watchT = v.id;
    if (k && k.side === 2) { watchCT = k.id; setClosest(false); }
    fill();
    setPlaying(true);
  }));
  const playBtn = $('.rv-play');
  const setPlaying = (on) => { playing = on; playBtn.textContent = on ? '❚❚' : '▶'; playBtn.setAttribute('aria-label', on ? 'Pause' : 'Play'); };
  playBtn.addEventListener('click', () => { if (!playing && t >= end) t = 0; setPlaying(!playing); });
  $('.rv-seek').addEventListener('input', (e) => { t = (Number(e.target.value) / 1000) * end; });
  root.querySelectorAll('[data-speed]').forEach((b) => b.addEventListener('click', () => {
    speed = Number(b.dataset.speed); root.querySelectorAll('[data-speed]').forEach((x) => x.classList.toggle('on', x === b));
  }));
  const onKey = (e) => {
    if (e.target.closest && e.target.closest('input,textarea,select')) return;
    if (e.code === 'Space') { e.preventDefault(); setPlaying(!playing); }
    if (e.code === 'ArrowLeft') t = Math.max(0, t - 5);
    if (e.code === 'ArrowRight') t = Math.min(end, t + 5);
  };
  window.addEventListener('keydown', onKey);

  function update(now) {
    if (dead) return;
    const dt = Math.max(0, Math.min(0.1, ((now || performance.now()) - last) / 1000)) || 0;
    last = Math.max(last, now || performance.now());
    if (playing) { t += dt * speed; if (t >= end) { t = end; setPlaying(false); } }
    walk = (walk + dt * speed * 1.6) % 1;
    for (const p of world.players.values()) p.alive = p.diedAt == null || t < p.diedAt;
    world.pose(t, dt * speed, walk);

    const tp = watchT && world.players.get(watchT);
    if (closest && tp && tp.cur && now - closestAt > 300) {
      closestAt = now;
      let best = null, bd = Infinity;
      for (const c of world.players.values()) if (c.side === 2 && c.cur) { const d = c.origin.distanceTo(tp.origin); if (d < bd) { bd = d; best = c; } }
      const curC = watchCT && world.players.get(watchCT);
      const curD = curC && curC.cur ? curC.origin.distanceTo(tp.origin) : Infinity;
      if (best && best.key !== watchCT && bd < curD * 0.85) { watchCT = best.key; fill(); }
    }
    const cp = watchCT && world.players.get(watchCT);
    const dist = tp && tp.cur && cp && cp.cur ? Math.round(tp.origin.distanceTo(cp.origin)) : null;
    const tAlive = tp ? Math.max(0, Math.min(t, tp.diedAt == null ? t : tp.diedAt) - freeze) : 0;
    tView.render(watchT, dt, tp && tp.cur ? `Terrorist · alive ${secs(tAlive * 1000)}` : '');
    ctView.render(watchCT, dt, cp && cp.cur ? (closest ? 'Closest CT' : 'Counter-Terrorist') + (dist != null ? ` · ${dist} units away` : '') : '');

    // stabs pop up when the replay reaches them
    const kh = rep.events.filter((e) => e.ms / 1000 <= t && e.ms / 1000 > t - 6).slice(-4).map((e) =>
      `<div class="mx-kill">${e.kind === 'kill' ? `${nm(e.killer)} <span>stabbed</span> ${nm(e.victim)}` : `${nm(e.victim)} <span>${e.kind === 'fall' ? 'fell' : 'died'}</span>`}</div>`).join('');
    if (kh !== killsHtml) { killsHtml = kh; $('.mx-rep-kills').innerHTML = kh; }
    $('.mx-time').textContent = t < freeze ? `Freeze ${clock(freeze - t)}` : `${clock(t - freeze)} / ${clock(end - freeze)}`;
    const seek = $('.rv-seek');
    if (document.activeElement !== seek) seek.value = String(Math.round((t / end) * 1000));
    raf = requestAnimationFrame(update);
  }
  raf = requestAnimationFrame(update);
  return {
    destroy() {
      dead = true; cancelAnimationFrame(raf); window.removeEventListener('keydown', onKey);
      for (const k of [...world.players.keys()]) world.drop(k);
      tView.destroy(); ctView.destroy();
    }
  };
}
