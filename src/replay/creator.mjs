// Trick creator: fly around the Trick Jump map as a ghost, click triggers to build a trick's
// route (start green, the steps yellow, the end red), name it, pick a tier and save it.
// The trigger shapes come from the game server (trickjump.amxx 5.20 -> tj_trig_web -> the API).
import * as THREE from 'three';
import { ensureData, ensureMap, buildMap, toThree } from './common.mjs';

const KIND_COLOR = { 0: 0x5aa9ff, 1: 0xff5c9a, 2: 0xffc23d, 3: 0x3ddcb0 };
const KIND_NAME = { 0: 'Floor', 1: 'Surf', 2: 'Ladder', 3: 'Box' };
const START = 0x30d158, STEP = 0xffd60a, END = 0xff453a, HOVER = 0xffffff;
const MAX_ROUTE = 32;

// game coordinates from a three.js point (toThree is (x, z, -y))
const toGame = (v) => [v.x, -v.z, v.y];

export async function mountCreator(root, opts) {
  root.innerHTML = `
    <div class="tc">
      <div class="rv-stage tc-stage">
        <canvas class="rv-canvas" tabindex="0"></canvas>
        <div class="rv-loading">Loading the map and its triggers…</div>
        <div class="tc-cross" hidden></div>
        <div class="tc-hover" hidden></div>
        <div class="tc-hint"></div>
        <div class="tc-keys">
          <span><b>Click</b> look around</span><span><b>W A S D</b> fly</span><span><b>Space / C</b> up / down</span>
          <span><b>Shift</b> faster</span><span><b>E</b> add trigger</span><span><b>Esc</b> free the mouse</span>
        </div>
      </div>
      <aside class="card tc-side">
        <div class="tc-side-head"><h3>New trick</h3><span class="muted small tc-zone"></span></div>
        <button type="button" class="btn primary tc-add">Add trigger</button>
        <ol class="tc-route"></ol>
        <p class="tc-empty muted small">Press <b>Add trigger</b>, then click the trigger the trick starts on. Keep adding them in order: the last one is where it ends.</p>
        <div class="tc-row">
          <button type="button" class="btn ghost small tc-undo" disabled>Remove last</button>
          <button type="button" class="btn ghost small tc-clear" disabled>Start over</button>
        </div>
        <label class="tc-field"><span>Name</span><input class="tc-name" maxlength="31" placeholder="e.g. Roof to crane" autocomplete="off"></label>
        <div class="tc-field"><span>Tier</span><div class="tc-tiers" role="group" aria-label="Tier"></div></div>
        <button type="button" class="btn primary tc-save" disabled>Save trick</button>
        <div class="tc-review" hidden>
          <p class="tc-review-who"></p>
          <div class="tc-row"><button type="button" class="btn primary small tc-accept">Accept</button><button type="button" class="btn ghost small tc-deny">Deny</button></div>
          <input class="tc-reason" maxlength="200" placeholder="Why it is denied (the player sees this)" autocomplete="off">
          <button type="button" class="linkbtn tc-close">Close without deciding</button>
        </div>
        <p class="tc-msg" role="status"></p>
        <div class="tc-legend">
          <span><i style="--c:#30d158"></i>Start</span><span><i style="--c:#ffd60a"></i>Steps</span><span><i style="--c:#ff453a"></i>End</span>
          <span><i style="--c:#5aa9ff"></i>Floor</span><span><i style="--c:#ff5c9a"></i>Surf</span><span><i style="--c:#ffc23d"></i>Ladder</span>
        </div>
      </aside>
    </div>`;
  const $ = (s) => root.querySelector(s);
  for (let t = 1; t <= 9; t++) $('.tc-tiers').insertAdjacentHTML('beforeend', `<button type="button" data-tier="${t}">${t}</button>`);

  const [, data] = await Promise.all([ensureData(), opts.loadTriggers()]);
  if (data.map && data.map !== 'kaytos_tj') await ensureMap(data.map).catch(() => null);
  const mapName = data.map && (window.KT_MAPS || {})[data.map] ? data.map : 'kaytos_tj';

  const canvas = $('.rv-canvas');
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.75));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x1d2c42);
  scene.fog = new THREE.Fog(0x5f7fa6, 5000, 16000);
  const camera = new THREE.PerspectiveCamera(78, 16 / 9, 2, 22000);
  camera.rotation.order = 'YXZ';
  buildMap(scene, renderer, mapName);
  // solid map surfaces only (not the see-through ladders or the sky), to stop picking through walls
  const mapMeshes = scene.children.filter((o) => o.isMesh && !(o.material && o.material.transparent) && !o.userData.sky);

  // ---------------------------------------------------------------- triggers
  const trigs = new Map();     // id -> { t, group, mats, lines, center, top, zone }
  const pickables = [];
  for (const t of data.triggers) {
    const group = new THREE.Group();
    const mat = new THREE.MeshBasicMaterial({ color: KIND_COLOR[t.kind] || 0x5aa9ff, transparent: true, opacity: 0.24, side: THREE.DoubleSide, depthWrite: false, polygonOffset: true, polygonOffsetFactor: -2, polygonOffsetUnits: -4 });
    const lineMat = new THREE.LineBasicMaterial({ color: KIND_COLOR[t.kind] || 0x5aa9ff, transparent: true, opacity: 0.8, depthWrite: false });
    const pos = [], idx = [], edges = [];
    const box = new THREE.Box3();
    let top = null, topArea = 0;
    for (const f of t.faces) {
      const pts = [];
      for (let i = 0; i < f.length; i += 3) pts.push(toThree(f[i], f[i + 1], f[i + 2]));
      if (pts.length < 3) continue;
      // lift the face a little off the wall or floor it lies on, so it shows on top
      const n = new THREE.Vector3().subVectors(pts[1], pts[0]).cross(new THREE.Vector3().subVectors(pts[2], pts[0]));
      const area = n.length() / 2;
      n.normalize();
      const lift = n.clone().multiplyScalar(0.8);
      const base = pos.length / 3;
      for (const p of pts) { const q = p.clone().add(lift); pos.push(q.x, q.y, q.z); box.expandByPoint(q); }
      for (let i = 1; i < pts.length - 1; i++) idx.push(base, base + i, base + i + 1);
      for (let i = 0; i < pts.length; i++) { const a = pts[i].clone().add(lift), b = pts[(i + 1) % pts.length].clone().add(lift); edges.push(a.x, a.y, a.z, b.x, b.y, b.z); }
      // the biggest face pointing up is where a player stands at the start
      if (Math.abs(n.y) > 0.7 && area > topArea) {
        topArea = area;
        top = pts.reduce((s, p) => s.add(p), new THREE.Vector3()).multiplyScalar(1 / pts.length);
      }
    }
    for (const b of t.boxes) {
      const lo = toThree(b[0], b[1], b[2]), hi = toThree(b[3], b[4], b[5]);
      const mn = lo.clone().min(hi), mx = lo.clone().max(hi);
      const g = new THREE.BoxGeometry(mx.x - mn.x, mx.y - mn.y, mx.z - mn.z).toNonIndexed();
      g.translate((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, (mn.z + mx.z) / 2);
      const p = g.getAttribute('position');
      const base = pos.length / 3;
      for (let i = 0; i < p.count; i++) { pos.push(p.getX(i), p.getY(i), p.getZ(i)); idx.push(base + i); }
      const eg = new THREE.EdgesGeometry(new THREE.BoxGeometry(mx.x - mn.x, mx.y - mn.y, mx.z - mn.z));
      const ep = eg.getAttribute('position');
      for (let i = 0; i < ep.count; i++) edges.push(ep.getX(i) + (mn.x + mx.x) / 2, ep.getY(i) + (mn.y + mx.y) / 2, ep.getZ(i) + (mn.z + mx.z) / 2);
      box.expandByPoint(mn); box.expandByPoint(mx);
      if (!top) top = new THREE.Vector3((mn.x + mx.x) / 2, mn.y, (mn.z + mx.z) / 2);
    }
    if (!pos.length) continue;
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
    geo.setIndex(idx);
    const mesh = new THREE.Mesh(geo, mat);
    mesh.renderOrder = 2;
    mesh.userData.trig = t.id;
    const lg = new THREE.BufferGeometry();
    lg.setAttribute('position', new THREE.Float32BufferAttribute(edges, 3));
    const lines = new THREE.LineSegments(lg, lineMat);
    lines.renderOrder = 3;
    group.add(mesh, lines);
    scene.add(group);
    pickables.push(mesh);
    const center = box.getCenter(new THREE.Vector3());
    trigs.set(t.id, { t, group, mesh, mat, lineMat, lines, center, top: top || center, zone: t.zone, label: null });
  }

  // ---------------------------------------------------------------- route
  const route = [];
  let tier = 0, hover = null, adding = false, busy = false, reviewing = null;
  const admin = !!opts.admin;
  $('.tc-save').textContent = admin ? 'Save trick' : 'Send to the admins';
  const zoneName = (z) => (data.zones[z] && data.zones[z].name) || data.map;

  function label(text, color) {
    const c = document.createElement('canvas');
    const ctx = c.getContext('2d');
    ctx.font = '600 30px system-ui, sans-serif';
    const w = Math.ceil(ctx.measureText(text).width) + 34;
    c.width = w; c.height = 48;
    ctx.font = '600 30px system-ui, sans-serif';
    ctx.fillStyle = 'rgba(10,16,26,0.82)';
    ctx.beginPath(); ctx.roundRect(0, 0, w, 48, 10); ctx.fill();
    ctx.fillStyle = '#' + color.toString(16).padStart(6, '0');
    ctx.fillRect(0, 0, 7, 48);
    ctx.fillStyle = '#fff';
    ctx.fillText(text, 19, 34);
    const tex = new THREE.CanvasTexture(c);
    tex.colorSpace = THREE.SRGBColorSpace;
    // the same size on screen however far away it is
    const sp = new THREE.Sprite(new THREE.SpriteMaterial({ map: tex, depthTest: false, transparent: true, sizeAttenuation: false }));
    sp.scale.set(0.05 * w / 48, 0.05, 1);
    sp.renderOrder = 10;
    return sp;
  }

  function paint() {
    const zone = route.length ? trigs.get(route[0]).zone : null;
    for (const [id, tr] of trigs) {
      const at = route.lastIndexOf(id);
      let color = KIND_COLOR[tr.t.kind] || 0x5aa9ff, op = 0.24, lop = 0.8;
      if (zone != null && tr.zone !== zone) { op = 0.06; lop = 0.2; }
      if (at >= 0) {
        color = at === 0 ? START : at === route.length - 1 && route.length > 1 ? END : STEP;
        op = 0.62; lop = 1;
      }
      if (id === hover) { color = at >= 0 ? color : HOVER; op = Math.max(op, 0.42); lop = 1; }
      tr.mat.color.setHex(color); tr.mat.opacity = op;
      tr.lineMat.color.setHex(color); tr.lineMat.opacity = lop;
      if (tr.label) { scene.remove(tr.label); tr.label.material.map.dispose(); tr.label.material.dispose(); tr.label = null; }
    }
    // numbered tags over the route
    route.forEach((id, i) => {
      const tr = trigs.get(id);
      if (tr.label) return;   // the same trigger twice: one tag with the first number
      const color = i === 0 ? START : i === route.length - 1 && route.length > 1 ? END : STEP;
      const nums = route.map((r, k) => (r === id ? k + 1 : 0)).filter(Boolean).join(', ');
      tr.label = label(`${nums}. ${tr.t.name}`, color);
      tr.label.position.copy(tr.top).add(new THREE.Vector3(0, 30, 0));
      scene.add(tr.label);
    });
    // the side panel
    $('.tc-route').innerHTML = route.map((id, i) => {
      const tr = trigs.get(id);
      const cls = i === 0 ? 'start' : i === route.length - 1 && route.length > 1 ? 'end' : 'step';
      return `<li class="${cls}"><i></i><span>${esc(tr.t.name)}</span><em>${KIND_NAME[tr.t.kind] || ''}</em></li>`;
    }).join('');
    $('.tc-empty').hidden = route.length > 0;
    $('.tc-zone').textContent = route.length ? zoneName(trigs.get(route[0]).zone) : '';
    $('.tc-undo').disabled = !route.length || busy;
    $('.tc-clear').disabled = !route.length || busy;
    $('.tc-add').disabled = route.length >= MAX_ROUTE || busy;
    $('.tc-add').classList.toggle('on', adding);
    $('.tc-add').textContent = adding ? 'Click a trigger…' : 'Add trigger';
    $('.tc-save').disabled = busy || route.length < 2 || !$('.tc-name').value.trim() || !tier;
    $('.tc-save').hidden = !!reviewing;
    $('.tc-review').hidden = !reviewing;
    $('.tc-accept').disabled = busy || route.length < 2 || !$('.tc-name').value.trim() || !tier;
    $('.tc-deny').disabled = busy;
    $('.tc-side-head h3').textContent = reviewing ? 'Requested trick' : 'New trick';
    for (const b of root.querySelectorAll('[data-tier]')) b.classList.toggle('on', Number(b.dataset.tier) === tier);
    hint();
  }
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  function msg(text, kind) { const el = $('.tc-msg'); el.textContent = text || ''; el.className = 'tc-msg' + (kind ? ' ' + kind : ''); }
  function hint() {
    const h = $('.tc-hint');
    if (adding) h.textContent = route.length ? 'Click the next trigger. Hold the right mouse button to look around.' : 'Click the trigger the trick starts on.';
    else if (document.pointerLockElement === canvas) h.textContent = 'Flying. Press E or Add trigger to pick a trigger.';
    else h.textContent = 'Click the view to look around and fly.';
  }

  function addTrigger(id) {
    const tr = trigs.get(id);
    if (!tr) return;
    if (route.length && tr.zone !== trigs.get(route[0]).zone) { msg('A trick has to stay on one map: pick a trigger on ' + zoneName(trigs.get(route[0]).zone) + '.', 'bad'); return; }
    if (route.length && route[route.length - 1] === id) { msg('That trigger is already the last step.', 'bad'); return; }
    if (route.length >= MAX_ROUTE) return;
    route.push(id);
    msg('');
    adding = false;
    paint();
  }

  // ---------------------------------------------------------------- picking
  const ray = new THREE.Raycaster();
  const ndc = new THREE.Vector2();
  function pickAt(clientX, clientY) {
    const r = canvas.getBoundingClientRect();
    ndc.set(((clientX - r.left) / r.width) * 2 - 1, -((clientY - r.top) / r.height) * 2 + 1);
    ray.setFromCamera(ndc, camera);
    const hits = ray.intersectObjects(pickables, false);
    if (!hits.length) return null;
    // not through walls: the map must not be (much) closer than the trigger
    const wall = ray.intersectObjects(mapMeshes, false);
    const zone = route.length ? trigs.get(route[0]).zone : null;
    for (const h of hits) {
      if (wall.length && wall[0].distance < h.distance - 6) return null;
      const id = h.object.userData.trig;
      if (zone == null || trigs.get(id).zone === zone) return id;
    }
    return null;
  }
  function setHover(id, x, y) {
    if (id !== hover) { hover = id; paint(); }
    const el = $('.tc-hover');
    if (id == null) { el.hidden = true; return; }
    const tr = trigs.get(id);
    el.hidden = false;
    el.textContent = `${tr.t.name} · ${KIND_NAME[tr.t.kind] || ''}`;
    const r = canvas.getBoundingClientRect();
    el.style.left = `${x - r.left + 14}px`;
    el.style.top = `${y - r.top + 14}px`;
  }

  // ---------------------------------------------------------------- flying
  const keys = new Set();
  let yaw = 0, pitch = -0.25, looking = null;
  // start above the middle of the map, looking in
  const all = new THREE.Box3();
  for (const tr of trigs.values()) all.expandByPoint(tr.center);
  const mid = all.isEmpty() ? new THREE.Vector3() : all.getCenter(new THREE.Vector3());
  camera.position.copy(mid).add(new THREE.Vector3(-900, 700, 900));
  yaw = Math.atan2(-(mid.x - camera.position.x), -(mid.z - camera.position.z));
  pitch = -0.45;

  canvas.addEventListener('click', (e) => {
    if (adding) {
      const id = pickAt(e.clientX, e.clientY);
      if (id != null) addTrigger(id);
      return;
    }
    if (document.pointerLockElement !== canvas && canvas.requestPointerLock) canvas.requestPointerLock();
  });
  canvas.addEventListener('contextmenu', (e) => e.preventDefault());
  canvas.addEventListener('pointerdown', (e) => { if (adding && e.button === 2) { looking = { x: e.clientX, y: e.clientY }; canvas.setPointerCapture(e.pointerId); } });
  canvas.addEventListener('pointerup', () => { looking = null; });
  canvas.addEventListener('pointermove', (e) => {
    if (document.pointerLockElement === canvas) {
      yaw -= e.movementX * 0.0022; pitch = Math.max(-1.55, Math.min(1.55, pitch - e.movementY * 0.0022));
      return;
    }
    if (looking) {
      yaw -= (e.clientX - looking.x) * 0.004; pitch = Math.max(-1.55, Math.min(1.55, pitch - (e.clientY - looking.y) * 0.004));
      looking = { x: e.clientX, y: e.clientY };
      return;
    }
    if (adding) setHover(pickAt(e.clientX, e.clientY), e.clientX, e.clientY);
  });
  canvas.addEventListener('pointerleave', () => { if (adding) setHover(null); });
  const onLock = () => { $('.tc-cross').hidden = document.pointerLockElement !== canvas; hint(); };
  document.addEventListener('pointerlockchange', onLock);
  const typing = () => document.activeElement && /^(INPUT|TEXTAREA|SELECT)$/.test(document.activeElement.tagName);
  const onKey = (e) => {
    if (typing()) return;
    const k = e.key.toLowerCase();
    if (e.type === 'keydown' && k === 'e' && !busy) { startAdding(); e.preventDefault(); return; }
    if (['w', 'a', 's', 'd', ' ', 'c', 'shift', 'control', 'q'].includes(k)) {
      if (e.type === 'keydown') keys.add(k); else keys.delete(k);
      if (document.pointerLockElement === canvas || adding) e.preventDefault();
    }
  };
  window.addEventListener('keydown', onKey);
  window.addEventListener('keyup', onKey);
  const onBlur = () => keys.clear();
  window.addEventListener('blur', onBlur);

  function startAdding() {
    if (route.length >= MAX_ROUTE) return;
    adding = !adding;
    if (adding && document.pointerLockElement === canvas) document.exitPointerLock();
    if (!adding) setHover(null);
    paint();
  }

  // ---------------------------------------------------------------- panel
  $('.tc-add').addEventListener('click', startAdding);
  $('.tc-undo').addEventListener('click', () => { route.pop(); msg(''); paint(); });
  $('.tc-clear').addEventListener('click', () => { route.length = 0; msg(''); paint(); });
  $('.tc-name').addEventListener('input', paint);
  $('.tc-tiers').addEventListener('click', (e) => { const b = e.target.closest('[data-tier]'); if (b) { tier = Number(b.dataset.tier); paint(); } });
  $('.tc-save').addEventListener('click', async () => {
    if (busy || route.length < 2) return;
    const start = startFor(route);
    busy = true; paint();
    msg('Saving…');
    try {
      const res = await opts.save({ name: $('.tc-name').value.trim(), tier, route: route.slice(), start });
      if (res.requested) {
        route.length = 0; $('.tc-name').value = ''; tier = 0;
        busy = false; paint();
        msg(`Sent ${res.name} to the admins. You will see below when they have looked at it.`, 'ok');
        if (opts.onSaved) opts.onSaved(res);
        return;
      }
      msg(`Saved ${res.name} (Tier ${res.tier}). Waiting for the server to load it…`, 'ok');
      const savedRoute = route.slice();
      route.length = 0; $('.tc-name').value = ''; tier = 0;
      busy = false; paint();
      if (opts.onSaved) opts.onSaved(res, savedRoute);
      waitForGame(res);
    } catch (err) {
      busy = false; paint();
      msg(err.message || 'Could not save the trick.', 'bad');
    }
  });

  // start spot: standing on the first trigger, facing the next one
  function startFor(r) {
    const first = trigs.get(r[0]), second = trigs.get(r[1]);
    const at = toGame(first.top), next = toGame(second.center);
    return [Math.round(at[0]), Math.round(at[1]), Math.round(at[2] + 37), Math.round(Math.atan2(next[1] - at[1], next[0] - at[0]) * 180 / Math.PI)];
  }

  // the game loads a new trick within a few seconds
  async function waitForGame(res) {
    try {
      for (let i = 0; i < 15 && !dead; i++) {
        await new Promise((r) => setTimeout(r, 2000));
        const s = await opts.status(res.id).catch(() => null);
        if (!s || s.status === 'pending' || s.status === 'unknown') continue;
        if (s.status === 'done') msg(`${res.name} is live in the game. Players can run it now.`, 'ok');
        else msg(`Saved, but the server said: ${s.result || s.status}`, 'bad');
        return;
      }
      if (!dead) msg(`${res.name} is saved. The server will load it when it is next online.`, 'ok');
    } catch { /* the trick is saved either way */ }
  }

  // ---------------------------------------------------------------- reviewing a request (TAdmins)
  function lookAt(ids) {
    const box = new THREE.Box3();
    for (const id of ids) { const tr = trigs.get(id); if (tr) box.expandByPoint(tr.center); }
    if (box.isEmpty()) return;
    const c = box.getCenter(new THREE.Vector3()), size = Math.max(500, box.getSize(new THREE.Vector3()).length());
    camera.position.copy(c).add(new THREE.Vector3(0, size * 0.9 + 250, size * 0.9 + 250));
    const d = new THREE.Vector3().subVectors(c, camera.position);
    yaw = Math.atan2(-d.x, -d.z);
    pitch = Math.atan2(d.y, Math.hypot(d.x, d.z));
  }
  function review(req) {
    if (document.pointerLockElement === canvas) document.exitPointerLock();
    reviewing = req;
    adding = false;
    route.length = 0;
    const missing = req.route.filter((id) => !trigs.has(id));
    for (const id of req.route) if (trigs.has(id)) route.push(id);
    $('.tc-name').value = req.name;
    tier = req.tier;
    $('.tc-reason').value = '';
    $('.tc-review-who').innerHTML = `From <b>${esc(req.by)}</b> on ${esc(req.map)}. Fly around to check it; you can change the name, tier or triggers before you accept.`;
    msg(missing.length ? 'Some of its triggers are not on the server any more.' : '', missing.length ? 'bad' : '');
    lookAt(route);
    paint();
  }
  function endReview(text, kind) {
    reviewing = null;
    route.length = 0; $('.tc-name').value = ''; tier = 0;
    busy = false;
    paint();
    msg(text || '', kind);
  }
  $('.tc-close').addEventListener('click', () => endReview(''));
  $('.tc-accept').addEventListener('click', async () => {
    if (!reviewing || busy || route.length < 2) return;
    const req = reviewing;
    busy = true; paint(); msg('Accepting…');
    try {
      const res = await opts.decide(req.id, 'accept', { name: $('.tc-name').value.trim(), tier, route: route.slice(), start: startFor(route) });
      endReview(`Accepted ${res.name} by ${req.by}. Waiting for the server to load it…`, 'ok');
      if (opts.onDecided) opts.onDecided(req, res);
      waitForGame(res);
    } catch (err) {
      busy = false; paint();
      msg(err.message || 'Could not accept it.', 'bad');
    }
  });
  $('.tc-deny').addEventListener('click', async () => {
    if (!reviewing || busy) return;
    const req = reviewing;
    busy = true; paint(); msg('Denying…');
    try {
      await opts.decide(req.id, 'deny', { reason: $('.tc-reason').value.trim() });
      endReview(`Denied ${req.name} by ${req.by}.`, 'ok');
      if (opts.onDecided) opts.onDecided(req, null);
    } catch (err) {
      busy = false; paint();
      msg(err.message || 'Could not deny it.', 'bad');
    }
  });

  // ---------------------------------------------------------------- loop
  let raf = 0, dead = false, last = performance.now();
  const fwd = new THREE.Vector3(), right = new THREE.Vector3();
  const ro = new ResizeObserver(() => {
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !h) return;
    renderer.setSize(w, h, false);
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
  });
  ro.observe(canvas);
  function frame(t) {
    if (dead) return;
    raf = requestAnimationFrame(frame);
    const dt = Math.min(0.1, (t - last) / 1000);
    last = t;
    camera.rotation.set(pitch, yaw, 0);
    const speed = (keys.has('shift') ? 1400 : 520) * dt;
    camera.getWorldDirection(fwd);
    right.set(-Math.cos(yaw), 0, Math.sin(yaw)).negate();
    if (keys.has('w')) camera.position.addScaledVector(fwd, speed);
    if (keys.has('s')) camera.position.addScaledVector(fwd, -speed);
    if (keys.has('d')) camera.position.addScaledVector(right, speed);
    if (keys.has('a')) camera.position.addScaledVector(right, -speed);
    if (keys.has(' ')) camera.position.y += speed;
    if (keys.has('c') || keys.has('control')) camera.position.y -= speed;
    renderer.render(scene, camera);
  }
  $('.rv-loading').hidden = true;
  paint();
  raf = requestAnimationFrame(frame);

  return {
    review,
    destroy() {
      dead = true;
      cancelAnimationFrame(raf);
      ro.disconnect();
      window.removeEventListener('keydown', onKey);
      window.removeEventListener('keyup', onKey);
      window.removeEventListener('blur', onBlur);
      document.removeEventListener('pointerlockchange', onLock);
      if (document.pointerLockElement === canvas) document.exitPointerLock();
      renderer.dispose();
    },
    // for tests
    _debug: { route, trigs, addTrigger, camera, pickAt, setView: (pos, y, p) => { camera.position.copy(pos); yaw = y; pitch = p; } }
  };
}
