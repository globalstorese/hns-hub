// KAYTOS Trick Jump replay viewer: plays a #1 run inside kaytos_tj in 3D.
// Built into renderer/replay.js with: node src/replay/build.mjs
import * as THREE from 'three';

// where each map sits inside kaytos_tj (from server/trickjump/hub/kaytos_tj.hub)
const ZONES = {
  hns_floppytown: [528, -2160, -2384],
  'rayish_brick-world': [-2336, 1696, -2208],
  rayish_ruins: [2240, 3072, -1440]
};
const REC_PRE = 0.5;                  // seconds the plugin keeps before the run starts
const ST_DUCK = 1, ST_GROUND = 2;
const toThree = (x, y, z) => new THREE.Vector3(x, z, -y);

function loadScript(src) {
  return new Promise((resolve, reject) => {
    const s = document.createElement('script');
    s.src = src; s.onload = resolve; s.onerror = () => reject(new Error('Could not load ' + src));
    document.head.appendChild(s);
  });
}
async function ensureData() {
  if (!window.KT_MAP) await loadScript('maps/kaytos_tj.js');
  if (!window.KT_GHOST) await loadScript('maps/ghost.js');
}

function parseFrames(text, map) {
  const off = ZONES[map] || [0, 0, 0];
  const out = [];
  for (const part of String(text).split(';')) {
    if (!part) continue;
    const v = part.split(',').map(Number);
    if (v.length < 7 || v.some((n) => !Number.isFinite(n))) continue;
    out.push({ t: v[0] / 1000, x: v[1] / 10 + off[0], y: v[2] / 10 + off[1], z: v[3] / 10 + off[2], pitch: v[4] / 10, yaw: v[5] / 10, st: v[6] });
  }
  out.sort((a, b) => a.t - b.t);
  return out;
}
function lerpAngle(a, b, f) {
  let d = b - a;
  while (d > 180) d -= 360;
  while (d < -180) d += 360;
  return a + d * f;
}

function buildMap(scene, renderer) {
  const loader = new THREE.TextureLoader();
  const maxAniso = renderer.capabilities.getMaxAnisotropy();
  for (const g of window.KT_MAP) {
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(g.pos, 3));
    geo.setAttribute('uv', new THREE.Float32BufferAttribute(g.uv, 2));
    geo.setAttribute('color', new THREE.Float32BufferAttribute(g.col, 3));
    geo.setIndex(g.idx);
    const mat = new THREE.MeshBasicMaterial({ vertexColors: true, side: THREE.DoubleSide, color: 0x888888 });
    loader.load(`maps/kaytos_tj/tex/${g.tex}.png`, (tx) => {
      tx.wrapS = tx.wrapT = THREE.RepeatWrapping; tx.colorSpace = THREE.SRGBColorSpace;
      tx.anisotropy = maxAniso; tx.flipY = true;
      mat.map = tx; mat.color.set(0xffffff);
      if (g.name.startsWith('{')) mat.alphaTest = 0.5;
      if (g.name.startsWith('!')) { mat.transparent = true; mat.opacity = 0.7; }
      mat.needsUpdate = true;
    });
    scene.add(new THREE.Mesh(geo, mat));
  }
}

function buildGhost() {
  const group = new THREE.Group();
  const meshes = [];
  const loader = new THREE.TextureLoader();
  for (const m of window.KT_GHOST) {
    const geo = new THREE.BufferGeometry();
    const first = m.poses.idle[0];
    const pos = new THREE.Float32BufferAttribute(first.slice(), 3);
    pos.setUsage(THREE.DynamicDrawUsage);
    geo.setAttribute('position', pos);
    geo.setAttribute('uv', new THREE.Float32BufferAttribute(m.uv, 2));
    geo.setIndex(m.idx);
    const mat = new THREE.MeshBasicMaterial({ side: THREE.DoubleSide, transparent: true, opacity: 0.92, color: 0xd8f6ff });
    loader.load(`maps/ghost/tex/${m.tex}.png`, (tx) => { tx.colorSpace = THREE.SRGBColorSpace; mat.map = tx; mat.needsUpdate = true; });
    const mesh = new THREE.Mesh(geo, mat);
    group.add(mesh);
    meshes.push({ mesh, poses: m.poses });
  }
  return {
    group,
    setPose(name, phase) {
      for (const m of meshes) {
        const list = m.poses[name] || m.poses.idle;
        const p = Number.isFinite(phase) ? ((phase % 1) + 1) % 1 : 0;
        const f = p * list.length;
        const a = list[Math.floor(f) % list.length], b = list[(Math.floor(f) + 1) % list.length], k = f - Math.floor(f);
        const arr = m.mesh.geometry.attributes.position.array;
        for (let i = 0; i < arr.length; i++) arr[i] = a[i] + (b[i] - a[i]) * k;
        m.mesh.geometry.attributes.position.needsUpdate = true;
      }
    }
  };
}

const fmt = (s) => {
  s = Math.max(0, s);
  return `${Math.floor(s)}.${String(Math.floor((s % 1) * 1000)).padStart(3, '0')}s`;
};

export async function mount(root, rep) {
  root.innerHTML = `
    <div class="rv-stage">
      <canvas class="rv-canvas"></canvas>
      <div class="rv-loading">Loading the map…</div>
      <div class="rv-hud">
        <div class="rv-timer"><span class="rv-t">0.000s</span><span class="rv-of"> / ${fmt(rep.timeMs / 1000)}</span></div>
        <div class="rv-speed"><b class="rv-u">0</b> u/s</div>
      </div>
    </div>
    <div class="rv-bar">
      <button class="rv-play" type="button" aria-label="Pause">${'❚❚'}</button>
      <input class="rv-seek" type="range" min="0" max="1000" value="0" aria-label="Replay position">
      <div class="rv-group" role="group" aria-label="Speed">
        <button type="button" data-speed="0.25">0.25×</button><button type="button" data-speed="0.5">0.5×</button><button type="button" data-speed="1" class="on">1×</button>
      </div>
      <div class="rv-group" role="group" aria-label="Camera">
        <button type="button" data-cam="fp" class="on">First person</button><button type="button" data-cam="chase">Chase</button><button type="button" data-cam="free">Free</button>
      </div>
    </div>`;
  const $ = (s) => root.querySelector(s);
  await ensureData();
  const frames = parseFrames(rep.frames, rep.map);
  if (frames.length < 2) throw new Error('This replay has no frames.');
  const T0 = frames[0].t, T1 = frames[frames.length - 1].t;

  const canvas = $('.rv-canvas');
  const renderer = new THREE.WebGLRenderer({ canvas, antialias: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x1d2c42);
  scene.fog = new THREE.Fog(0x1d2c42, 2500, 9000);
  const camera = new THREE.PerspectiveCamera(80, 16 / 9, 2, 20000);
  buildMap(scene, renderer);
  const ghost = buildGhost();
  scene.add(ghost.group);

  // the route: a line along the feet, a ring where the run starts and where it lands
  const pts = frames.map((f) => toThree(f.x, f.y, f.z - ((f.st & ST_DUCK) ? 18 : 36) + 1));
  const line = new THREE.Line(new THREE.BufferGeometry().setFromPoints(pts),
    new THREE.LineBasicMaterial({ color: 0x2ae4f8, transparent: true, opacity: 0.85 }));
  scene.add(line);
  const ring = (p, color) => {
    const m = new THREE.Mesh(new THREE.RingGeometry(14, 18, 32), new THREE.MeshBasicMaterial({ color, side: THREE.DoubleSide, transparent: true, opacity: 0.9 }));
    m.rotation.x = -Math.PI / 2; m.position.copy(p); m.position.y += 0.5; scene.add(m);
  };
  const startIdx = frames.findIndex((f) => f.t - T0 >= REC_PRE);
  ring(pts[Math.max(0, startIdx)], 0x7cf5b0);
  ring(pts[pts.length - 1], 0xffc35a);

  let playing = true, speed = 1, t = T0, camMode = 'fp', last = performance.now(), hold = 0, raf = 0;
  let free = { yaw: 0, pitch: 0.35, dist: 260 }, dragging = null;

  function sample(time) {
    let lo = 0, hi = frames.length - 1;
    while (hi - lo > 1) { const mid = (lo + hi) >> 1; if (frames[mid].t <= time) lo = mid; else hi = mid; }
    const a = frames[lo], b = frames[hi];
    const k = b.t > a.t ? Math.min(1, Math.max(0, (time - a.t) / (b.t - a.t))) : 0;
    const j = Math.max(0, lo - 2), c = frames[Math.min(frames.length - 1, lo + 2)];
    const dt = c.t - frames[j].t;
    const hs = dt > 0 ? Math.hypot(c.x - frames[j].x, c.y - frames[j].y) / dt : 0;
    return {
      x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k, z: a.z + (b.z - a.z) * k,
      pitch: a.pitch + (b.pitch - a.pitch) * k, yaw: lerpAngle(a.yaw, b.yaw, k),
      st: k < 0.5 ? a.st : b.st, speed: hs
    };
  }
  function dir(pitch, yaw) {
    const p = THREE.MathUtils.degToRad(pitch), y = THREE.MathUtils.degToRad(yaw);
    return toThree(Math.cos(p) * Math.cos(y), Math.cos(p) * Math.sin(y), -Math.sin(p));
  }
  let walk = 0;
  function update(now) {
    const dtReal = Math.max(0, Math.min(0.1, ((now || performance.now()) - last) / 1000)) || 0; last = Math.max(last, now || performance.now());
    if (playing) {
      if (hold > 0) { hold -= dtReal; if (hold <= 0) t = T0; }
      else { t += dtReal * speed; if (t >= T1) { t = T1; hold = 1.2; } }
    }
    const s = sample(t);
    const duck = (s.st & ST_DUCK) !== 0, ground = (s.st & ST_GROUND) !== 0;
    const origin = toThree(s.x, s.y, s.z);
    ghost.group.position.copy(origin);
    ghost.group.rotation.y = THREE.MathUtils.degToRad(s.yaw);
    walk = (walk + dtReal * speed * Math.max(0.3, s.speed / 250) * 1.4) % 1;
    ghost.setPose(!ground ? (duck ? 'crouch' : 'jump') : s.speed > 40 ? (duck ? 'crun' : 'run') : duck ? 'crouch' : 'idle', walk);
    const eye = origin.clone().add(new THREE.Vector3(0, duck ? 12 : 17, 0));
    const look = dir(s.pitch, s.yaw);
    ghost.group.visible = camMode !== 'fp';
    if (camMode === 'fp') {
      camera.position.copy(eye); camera.lookAt(eye.clone().add(look));
    } else if (camMode === 'chase') {
      const back = dir(0, s.yaw).multiplyScalar(-150);
      camera.position.copy(eye).add(back).add(new THREE.Vector3(0, 46, 0));
      camera.lookAt(eye.clone().add(dir(0, s.yaw).multiplyScalar(60)));
    } else {
      const cy = THREE.MathUtils.degToRad(s.yaw) + free.yaw;
      const off = new THREE.Vector3(-Math.cos(cy) * Math.cos(free.pitch), Math.sin(free.pitch), Math.sin(cy) * Math.cos(free.pitch)).multiplyScalar(free.dist);
      camera.position.copy(origin).add(off); camera.lookAt(origin);
    }
    $('.rv-t').textContent = fmt(Math.min(rep.timeMs / 1000, t - T0 - REC_PRE));
    $('.rv-u').textContent = Math.round(s.speed);
    const seek = $('.rv-seek');
    if (document.activeElement !== seek) seek.value = String(Math.round(((t - T0) / (T1 - T0)) * 1000));
    renderer.render(scene, camera);
    raf = requestAnimationFrame(update);
  }
  function resize() {
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!w || !h) return;
    renderer.setSize(w, h, false); camera.aspect = w / h; camera.updateProjectionMatrix();
  }
  const ro = new ResizeObserver(resize); ro.observe(canvas); resize();

  const playBtn = $('.rv-play');
  const setPlaying = (on) => { playing = on; playBtn.textContent = on ? '❚❚' : '▶'; playBtn.setAttribute('aria-label', on ? 'Pause' : 'Play'); };
  playBtn.addEventListener('click', () => { if (!playing && t >= T1) t = T0; setPlaying(!playing); });
  $('.rv-seek').addEventListener('input', (e) => { t = T0 + (Number(e.target.value) / 1000) * (T1 - T0); hold = 0; });
  root.querySelectorAll('[data-speed]').forEach((b) => b.addEventListener('click', () => {
    speed = Number(b.dataset.speed); root.querySelectorAll('[data-speed]').forEach((x) => x.classList.toggle('on', x === b));
  }));
  root.querySelectorAll('[data-cam]').forEach((b) => b.addEventListener('click', () => {
    camMode = b.dataset.cam; root.querySelectorAll('[data-cam]').forEach((x) => x.classList.toggle('on', x === b));
    root.querySelector('.rv-stage').classList.toggle('grab', camMode === 'free');
  }));
  canvas.addEventListener('pointerdown', (e) => { if (camMode === 'free') { dragging = { x: e.clientX, y: e.clientY }; canvas.setPointerCapture(e.pointerId); } });
  canvas.addEventListener('pointermove', (e) => {
    if (!dragging) return;
    free.yaw -= (e.clientX - dragging.x) * 0.008; free.pitch = Math.min(1.4, Math.max(-0.3, free.pitch + (e.clientY - dragging.y) * 0.006));
    dragging = { x: e.clientX, y: e.clientY };
  });
  canvas.addEventListener('pointerup', () => { dragging = null; });
  canvas.addEventListener('wheel', (e) => { if (camMode === 'free') { e.preventDefault(); free.dist = Math.min(1200, Math.max(80, free.dist * (e.deltaY > 0 ? 1.12 : 0.89))); } }, { passive: false });
  const onKey = (e) => {
    if (e.target.closest && e.target.closest('input,textarea')) return;
    if (e.code === 'Space') { e.preventDefault(); setPlaying(!playing); }
    if (e.code === 'ArrowLeft') t = Math.max(T0, t - 0.5);
    if (e.code === 'ArrowRight') t = Math.min(T1, t + 0.5);
  };
  window.addEventListener('keydown', onKey);
  $('.rv-loading').remove();
  raf = requestAnimationFrame(update);
  return {
    destroy() {
      cancelAnimationFrame(raf); ro.disconnect(); window.removeEventListener('keydown', onKey);
      renderer.dispose();
    },
    // for filming: jump to a time and draw one frame
    _at(time) { t = T0 + time; }
  };
}
