// KAYTOS Trick Jump live gameplay: everyone on the server, played back in kaytos_tj
// about a second behind the game. trickjump.amxx writes the positions (10 a second)
// every half second; this asks /api/tj/live once a second and plays them smoothly.
import * as THREE from 'three';
import { ST_DUCK, ST_GROUND, toThree, ensureData, buildMap, buildGhost, dir } from './common.mjs';

const POLL_MS = 500;
const MARGIN = 1.0;         // buffer on top of the freshest delivery: covers the gap between two asks (0.5 s) plus the request itself
const KEEP = 8;             // seconds of positions kept per player
const GONE = 4;             // seconds without new positions = left or died
const LIVE_MAP = 'kaytos_tj';

const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const fmtMs = (ms) => `${Math.floor(ms / 1000)}.${String(Math.floor(ms % 1000)).padStart(3, '0')}s`;
const zoneLabel = (z) => String(z || '').replace(/^(hns|rayish|kz|bhop)_/, '').replace(/[-_]/g, ' ');

const hspeed = (a, b) => (b.t > a.t ? Math.hypot(b.x - a.x, b.y - a.y) / (b.t - a.t) : 0);
// more than 3500 units a second, or a gap in the data: treat it as a teleport
const jump = (a, b) => b.t - a.t > 0.6 || Math.hypot(b.x - a.x, b.y - a.y, b.z - a.z) / Math.max(0.01, b.t - a.t) > 3500;

function nameTag(text) {
  const c = document.createElement('canvas');
  c.width = 512; c.height = 96;
  const g = c.getContext('2d');
  g.font = '600 46px Inter, Arial, sans-serif';
  const w = Math.min(500, g.measureText(text).width + 44);
  g.fillStyle = 'rgba(8,14,22,0.72)';
  g.beginPath(); g.roundRect((512 - w) / 2, 14, w, 68, 34); g.fill();
  g.fillStyle = '#e9f7ff'; g.textAlign = 'center'; g.textBaseline = 'middle';
  g.fillText(text, 256, 49, 470);
  const tx = new THREE.CanvasTexture(c);
  tx.colorSpace = THREE.SRGBColorSpace;
  const sp = new THREE.Sprite(new THREE.SpriteMaterial({ map: tx, depthTest: false, transparent: true }));
  sp.scale.set(64, 12, 1);
  sp.renderOrder = 10;
  return sp;
}

export async function mountLive(root, opts) {
  root.innerHTML = `
    <div class="lv">
      <div class="lv-main">
        <div class="rv-stage lv-stage">
          <canvas class="rv-canvas"></canvas>
          <div class="rv-loading">Loading the map…</div>
          <div class="lv-badge"><i></i>LIVE</div>
          <div class="rv-hud lv-hud" hidden>
            <div class="lv-who"><b class="lv-name"></b><span class="lv-where"></span></div>
            <div class="rv-speed"><b class="rv-u">0</b> u/s</div>
          </div>
          <div class="lv-done" hidden></div>
          <div class="lv-feed" aria-live="polite"></div>
          <div class="lv-chatline"></div>
          <div class="lv-empty" hidden></div>
        </div>
        <div class="rv-bar lv-bar">
          <span class="lv-watching">Pick a player to watch</span>
          <div class="rv-group" role="group" aria-label="Camera">
            <button type="button" data-cam="fp">First person</button><button type="button" data-cam="chase" class="on">Chase</button><button type="button" data-cam="free">Free</button>
          </div>
        </div>
      </div>
      <aside class="card lv-side">
        <div class="lv-side-head"><h3>On the server</h3><span class="lv-count muted"></span></div>
        <div class="lv-list"></div>
      </aside>
    </div>`;
  const $ = (s) => root.querySelector(s);
  await ensureData();

  const canvas = $('.rv-canvas');
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x1d2c42);
  scene.fog = new THREE.Fog(0x5f7fa6, 4000, 14000);
  const camera = new THREE.PerspectiveCamera(80, 16 / 9, 2, 20000);
  buildMap(scene, renderer);

  // the middle of the map, for the slow fly-around when nobody is playing
  const box = new THREE.Box3();
  for (const g of (window.KT_MAPS || {}).kaytos_tj.groups) for (let i = 0; i < g.pos.length; i += 3) box.expandByPoint(new THREE.Vector3(g.pos[i], g.pos[i + 1], g.pos[i + 2]));
  const mid = box.getCenter(new THREE.Vector3());
  const span = box.getSize(new THREE.Vector3()).length();

  const players = new Map();        // uid -> { info, frames[], ghost, tag, seen }
  const finishes = new Map();       // every player's finished tricks, shown when the playback gets there
  let feedHtml = '';
  // chat shown inside the view, like the game's chat corner: new messages stay 12 s
  const chatSeen = new Set(), chatShown = [];
  let chatHtml = '', chatFirst = true;
  function takeChat(list) {
    const nowMs = Date.now();
    for (const m of list) {
      if (chatSeen.has(m.id)) continue;
      chatSeen.add(m.id);
      // on opening the page, only messages from the last 12 seconds pop up
      if (chatFirst && nowMs - Date.parse(m.at) > 12000) continue;
      chatShown.push({ ...m, until: performance.now() + 12000 });
    }
    chatFirst = false;
    while (chatShown.length > 6) chatShown.shift();
  }
  let selected = opts.watch || null; // uid, or a SteamID until we find them
  const CAM_KEY = 'kt_live_cam';
  let saved = null;
  try { saved = localStorage.getItem(CAM_KEY); } catch { /* no storage */ }
  let camMode = ['fp', 'chase', 'free'].includes(saved) ? saved : 'chase', renderT = null, newest = 0, lastServer = 0, state = { online: false, map: null, server: null };
  let free = { yaw: 0.6, pitch: 0.4, dist: 280 }, dragging = null, raf = 0, timer = 0, dead = false, walk = 0;
  let last = performance.now(), listDirty = true, listAt = 0;
  // server clock: local time minus the smallest delay seen recently (the freshest arrivals)
  let lags = [], lag = null, eyeH = null, chaseYaw = null, chaseUid = null;

  function dropPlayer(uid) {
    const p = players.get(uid);
    if (!p) return;
    scene.remove(p.ghost.group); scene.remove(p.tag);
    p.tag.material.map.dispose(); p.tag.material.dispose();
    players.delete(uid);
    listDirty = true;
  }

  function takeFeed(feed) {
    state = feed;
    if (opts.onCompleted && feed.completed) opts.onCompleted(feed.completed);
    if (opts.onChat && feed.chat) opts.onChat(feed.chat);
    if (feed.chat) takeChat(feed.chat);
    if (!feed.online || feed.map !== LIVE_MAP) {
      for (const uid of [...players.keys()]) dropPlayer(uid);
      renderT = null; newest = 0; lags = []; lag = null;
      listDirty = true;
      return;
    }
    // a map change or restart starts the game clock over
    const serverT = feed.serverMs / 1000;
    if (serverT + 2 < lastServer) { for (const uid of [...players.keys()]) dropPlayer(uid); renderT = null; newest = 0; lags = []; lag = null; }
    lastServer = serverT;
    for (const info of feed.players) {
      let p = players.get(info.uid);
      if (!p || (p.info.id && info.id && p.info.id !== info.id)) {
        if (p) dropPlayer(info.uid);
        const ghost = buildGhost();
        scene.add(ghost.group);
        const tag = nameTag(info.name);
        scene.add(tag);
        p = { info, frames: [], ghost, tag, seen: serverT, name: info.name };
        players.set(info.uid, p);
        listDirty = true;
      }
      if (info.name !== p.name) {               // renamed in game
        scene.remove(p.tag); p.tag.material.map.dispose();
        p.tag = nameTag(info.name); scene.add(p.tag); p.name = info.name; listDirty = true;
      }
      p.info = info;
      p.seen = serverT;
      if (info.done) {
        const key = `${info.uid}:${info.done.trickId}:${info.done.ms}`;
        if (!finishes.has(key)) finishes.set(key, { name: info.name, trick: info.done.trick, ms: info.done.ms, at: serverT - info.done.agoMs / 1000 });
      }
      const lastT = p.frames.length ? p.frames[p.frames.length - 1].t : -1;
      for (const v of info.s) {
        const t = v[0] / 1000;
        if (t <= lastT + 0.001) continue;
        p.frames.push({ t, x: v[1] / 10, y: v[2] / 10, z: v[3] / 10, pitch: v[4] / 10, yaw: v[5] / 10, st: v[6] });
        if (t > newest) newest = t;
      }
      while (p.frames.length > 2 && p.frames[0].t < newest - KEEP) p.frames.shift();
    }
    for (const [uid, p] of players) if (serverT - p.seen > GONE) dropPlayer(uid);
    for (const [k, f] of finishes) if (serverT - f.at > 30) finishes.delete(k);
    if (opts.onCompleted && feed.completed) opts.onCompleted(feed.completed);
    if (newest > 0) {
      lags.push(performance.now() / 1000 - newest);
      if (lags.length > 20) lags.shift();
      // the slowest recent delivery sets the buffer: grow fast, shrink slowly
      const worst = Math.max(...lags);
      lag = lag == null || Math.abs(worst - lag) > 3 ? worst : worst > lag ? worst : lag + (worst - lag) * 0.02;
    }
    if (typeof selected === 'string') {
      const hit = [...players.values()].find((p) => p.info.id === selected);
      selected = hit ? hit.info.uid : null;
    }
    if ((selected == null || !players.has(selected)) && players.size) {
      selected = [...players.values()].sort((a, b) => a.info.name.localeCompare(b.info.name))[0].info.uid;
      listDirty = true;
    }
  }

  function sample(p, time) {
    const f = p.frames;
    if (!f.length) return null;
    if (time <= f[0].t) return { ...f[0], speed: 0 };
    if (time >= f[f.length - 1].t) {
      const a = f[f.length - 1], b = f[Math.max(0, f.length - 2)];
      return { ...a, speed: a.t > b.t && !jump(b, a) ? hspeed(b, a) : 0 };
    }
    let lo = 0, hi = f.length - 1;
    while (hi - lo > 1) { const m = (lo + hi) >> 1; if (f[m].t <= time) lo = m; else hi = m; }
    const a = f[lo], b = f[hi];
    const h = b.t - a.t;
    let k = h > 0 ? (time - a.t) / h : 0;
    // speed: the steps around this moment, leaving teleports out
    const segs = [];
    for (let i = Math.max(1, lo - 1); i <= Math.min(f.length - 1, hi + 1); i++) if (!jump(f[i - 1], f[i])) segs.push(hspeed(f[i - 1], f[i]));
    const speed = segs.length ? segs.reduce((x, y) => x + y, 0) / segs.length : 0;
    if (jump(a, b)) {                          // a teleport: snap, don't fly across the map
      const c = k < 1 ? a : b;
      return { ...c, speed };
    }
    // a smooth curve through the points (cubic Hermite with time-aware slopes), not straight lines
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
    // angles: unwrap around a's yaw so 179 -> -179 is a small turn
    const unwrap = (base, v) => { let d = v - base; while (d > 180) d -= 360; while (d < -180) d += 360; return base + d; };
    const yawOf = (fr) => unwrap(a.yaw, fr.yaw);
    return {
      x: curve((fr) => fr.x), y: curve((fr) => fr.y), z: curve((fr) => fr.z),
      pitch: Math.max(-89, Math.min(89, curve((fr) => fr.pitch))), yaw: curve(yawOf),
      st: k < 0.5 ? a.st : b.st,
      speed
    };
  }

  function renderList() {
    listDirty = false;
    const list = [...players.values()].sort((a, b) => a.info.name.localeCompare(b.info.name));
    $('.lv-count').textContent = list.length ? String(list.length) : '';
    const box = $('.lv-list');
    if (!list.length) {
      box.innerHTML = `<div class="lv-none muted">${state.online ? 'Nobody is playing right now.' : 'The server is not sending live gameplay right now.'}</div>`;
      return;
    }
    box.innerHTML = list.map((p) => {
      const i = p.info;
      const pic = `<span class="avatar sm lv-letter">${esc((Array.from(i.name).find((c) => /\p{L}|\p{N}/u.test(c)) || '?').toUpperCase())}${i.avatar && /^https:\/\/[a-z0-9.-]*steamstatic\.com\//.test(i.avatar) ? `<img src="${esc(i.avatar)}" alt="" referrerpolicy="no-referrer">` : ''}</span>`;
      return `<button type="button" class="lv-pl${i.uid === selected ? ' on' : ''}" data-uid="${i.uid}">
        ${pic}<span class="lv-pl-text"><b class="ellipsis">${esc(i.name)}</b><span class="muted ellipsis">${esc(zoneLabel(i.zone) || 'Hub')}</span></span>
        <span class="lv-pl-speed" data-speed="${i.uid}">0</span>
        ${i.uid === selected ? '<span class="lv-eye">Watching</span>' : ''}
      </button>`;
    }).join('');
  }
  $('.lv-list').addEventListener('click', (e) => {
    const b = e.target.closest('[data-uid]');
    if (!b) return;
    selected = Number(b.dataset.uid);
    listDirty = true;
    if (opts.onWatch) { const p = players.get(selected); if (p) opts.onWatch(p.info); }
  });

  function showEmpty() {
    const el = $('.lv-empty');
    let text = '';
    if (!state.online) text = state.server ? 'Live gameplay starts when the server runs the newest Trick Jump plugin.' : 'The Trick Jump server is offline right now.';
    else if (state.map !== LIVE_MAP) text = `The server is on ${state.map} right now. Live gameplay works on ${LIVE_MAP}.`;
    else if (!players.size) text = 'Nobody is playing right now. Jump on the server and you show up here.';
    const addr = state.server && state.server.address;
    el.innerHTML = text ? `<div><b>${esc(text)}</b>${addr ? `<a class="btn primary" href="steam://connect/${esc(addr)}">Join the server</a>` : ''}</div>` : '';
    el.hidden = !text;
  }

  function update(now) {
    if (dead) return;
    const dt = Math.max(0, Math.min(0.1, ((now || performance.now()) - last) / 1000)) || 0;
    last = Math.max(last, now || performance.now());
    if (newest > 0 && lag != null) {
      // play at real speed, steered gently towards (server time - buffer), never past the newest data
      const target = performance.now() / 1000 - lag - MARGIN;
      if (renderT == null || Math.abs(target - renderT) > 1.5) renderT = target;
      // run at real speed, nudged at most 4% faster or slower: no visible speed-ups or slow-downs
      else renderT += dt * (1 + Math.max(-0.04, Math.min(0.04, (target - renderT) * 0.25)));
      if (renderT > newest - 0.02) renderT = newest - 0.02;   // never guess past the data
    }
    walk = (walk + dt * 1.6) % 1;
    let me = null;
    for (const [uid, p] of players) {
      const s = renderT == null ? null : sample(p, renderT);
      if (!s) { p.ghost.group.visible = false; p.tag.visible = false; continue; }
      const duck = (s.st & ST_DUCK) !== 0, ground = (s.st & ST_GROUND) !== 0;
      const origin = toThree(s.x, s.y, s.z);
      p.ghost.group.position.copy(origin);
      p.ghost.group.rotation.y = THREE.MathUtils.degToRad(s.yaw);
      p.ghost.setPose(!ground ? (duck ? 'crouch' : 'jump') : s.speed > 40 ? (duck ? 'crun' : 'run') : duck ? 'crouch' : 'idle', (walk * Math.max(0.3, s.speed / 250)) % 1);
      p.tag.position.copy(origin).add(new THREE.Vector3(0, duck ? 34 : 50, 0));
      const mine = uid === selected;
      p.ghost.group.visible = !(mine && camMode === 'fp');
      p.tag.visible = !mine || camMode === 'free';
      p.cur = s;
      if (mine) me = { p, s, origin, duck };
    }
    if (me) {
      const { s, origin, duck } = me;
      // crouching moves the eye smoothly, like in the game
      eyeH = eyeH == null ? (duck ? 12 : 17) : eyeH + ((duck ? 12 : 17) - eyeH) * (1 - Math.exp(-dt * 14));
      const eye = origin.clone().add(new THREE.Vector3(0, eyeH, 0));
      if (camMode === 'fp') {
        camera.position.copy(eye); camera.lookAt(eye.clone().add(dir(s.pitch, s.yaw)));
      } else if (camMode === 'chase') {
        // the chase camera swings round behind the player smoothly instead of snapping with every mouse flick
        chaseYaw = chaseYaw == null || me.p.info.uid !== chaseUid ? s.yaw : chaseYaw + (((s.yaw - chaseYaw + 540) % 360) - 180) * (1 - Math.exp(-dt * 6));
        chaseUid = me.p.info.uid;
        camera.position.copy(eye).add(dir(0, chaseYaw).multiplyScalar(-150)).add(new THREE.Vector3(0, 46, 0));
        camera.lookAt(eye.clone().add(dir(0, chaseYaw).multiplyScalar(60)));
      } else {
        const cy = THREE.MathUtils.degToRad(s.yaw) + free.yaw;
        camera.position.copy(origin).add(new THREE.Vector3(-Math.cos(cy) * Math.cos(free.pitch), Math.sin(free.pitch), Math.sin(cy) * Math.cos(free.pitch)).multiplyScalar(free.dist));
        camera.lookAt(origin);
      }
      const i = me.p.info;
      $('.lv-hud').hidden = false;
      $('.lv-name').textContent = i.name;
      $('.lv-where').textContent = [zoneLabel(i.zone), i.spot ? 'on ' + i.spot : ''].filter(Boolean).join(' · ');
      $('.rv-u').textContent = Math.round(s.speed);
      $('.lv-watching').innerHTML = `Watching <b>${esc(i.name)}</b>`;
      // a trick finished: show it when the playback reaches that moment
      const d = i.done;
      const el = $('.lv-done');
      if (d && lastServer) {
        const at = lastServer - d.agoMs / 1000;
        const show = renderT >= at && renderT < at + 6;
        el.hidden = !show;
        if (show) el.innerHTML = `<span>Finished</span><b>${esc(d.trick)}</b><span class="t">${fmtMs(d.ms)}</span>`;
      } else el.hidden = true;
    } else {
      // nobody to follow: fly slowly around the map
      const a = (performance.now() / 1000) * 0.05;
      camera.position.set(mid.x + Math.cos(a) * span * 0.32, mid.y + span * 0.16, mid.z + Math.sin(a) * span * 0.32);
      camera.lookAt(mid);
      $('.lv-hud').hidden = true;
      $('.lv-done').hidden = true;
      $('.lv-watching').textContent = players.size ? 'Pick a player to watch' : 'Waiting for players';
    }
    // everyone's finished tricks pop up in the corner as the playback reaches them
    const showing = renderT == null ? [] : [...finishes.values()].filter((f) => renderT >= f.at && renderT < f.at + 7).sort((a, b) => b.at - a.at).slice(0, 4);
    const html = showing.map((f) => `<div class="lv-fin"><b>${esc(f.name)}</b> finished <b class="tr">${esc(f.trick)}</b><span class="t">${fmtMs(f.ms)}</span></div>`).join('');
    if (html !== feedHtml) { feedHtml = html; $('.lv-feed').innerHTML = html; }
    const nowP = performance.now();
    while (chatShown.length && chatShown[0].until < nowP) chatShown.shift();
    const chtml = chatShown.map((m) => `<div class="lv-cl ${m.from}">${m.from === 'web' ? '<i>Kaytos.com</i> ' : ''}<b>${esc(m.name)}</b> : ${esc(m.text)}</div>`).join('');
    if (chtml !== chatHtml) { chatHtml = chtml; $('.lv-chatline').innerHTML = chtml; }
    if (listDirty) renderList();
    if (now - listAt > 250) {
      listAt = now;
      for (const [uid, p] of players) {
        const el = root.querySelector(`[data-speed="${uid}"]`);
        if (el && p.cur) el.textContent = Math.round(p.cur.speed) + ' u/s';
      }
    }
    renderer.render(scene, camera);
    raf = requestAnimationFrame(update);
  }

  async function poll() {
    if (dead) return;
    try {
      takeFeed(await opts.fetchFeed());
    } catch {
      state = { online: false, server: null, map: null, players: [] };
    }
    showEmpty();
    if (!dead) timer = setTimeout(poll, document.hidden ? POLL_MS * 3 : POLL_MS);
  }

  function resize() {
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !h) return;
    renderer.setSize(w, h, false); camera.aspect = w / h; camera.updateProjectionMatrix();
  }
  const ro = new ResizeObserver(resize); ro.observe(canvas); resize();

  const setCam = (mode) => {
    camMode = mode;
    root.querySelectorAll('[data-cam]').forEach((x) => x.classList.toggle('on', x.dataset.cam === mode));
    $('.lv-stage').classList.toggle('grab', mode === 'free');
  };
  root.querySelectorAll('[data-cam]').forEach((b) => b.addEventListener('click', () => {
    setCam(b.dataset.cam);
    try { localStorage.setItem(CAM_KEY, camMode); } catch { /* no storage */ }
  }));
  setCam(camMode);
  canvas.addEventListener('pointerdown', (e) => { if (camMode === 'free') { dragging = { x: e.clientX, y: e.clientY }; canvas.setPointerCapture(e.pointerId); } });
  canvas.addEventListener('pointermove', (e) => {
    if (!dragging) return;
    free.yaw -= (e.clientX - dragging.x) * 0.008; free.pitch = Math.min(1.4, Math.max(-0.3, free.pitch + (e.clientY - dragging.y) * 0.006));
    dragging = { x: e.clientX, y: e.clientY };
  });
  canvas.addEventListener('pointerup', () => { dragging = null; });
  canvas.addEventListener('wheel', (e) => { if (camMode === 'free') { e.preventDefault(); free.dist = Math.min(1200, Math.max(80, free.dist * (e.deltaY > 0 ? 1.12 : 0.89))); } }, { passive: false });

  $('.rv-loading').remove();
  await poll();
  raf = requestAnimationFrame(update);
  return {
    destroy() {
      dead = true; clearTimeout(timer); cancelAnimationFrame(raf); ro.disconnect();
      for (const uid of [...players.keys()]) dropPlayer(uid);
      renderer.dispose();
    },
    _dbg() { return { renderT, newest, lag }; },
    // for testing: feed data directly
    _feed(feed) { takeFeed(feed); showEmpty(); }
  };
}
