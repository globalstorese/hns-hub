// KAYTOS mix server in 3D: live gameplay (a T window and a CT window on one clock)
// and round replays. One scene with the map and every player; each window is a
// camera into it, and all windows draw the same moment every frame.
import * as THREE from 'three';
import { ST_DUCK, ST_GROUND, toThree, ensureMap, ensureTModel, buildMap, buildGhost, dir } from './common.mjs';
import { ensureRigs, rigsReady, buildPlayer, buildWorldNade } from './rig.mjs';

const POLL_MS = 500;
const MARGIN = 1.0;            // live: seconds of buffer on top of the slowest recent delivery
const KEEP = 8;                // live: seconds of positions kept per player
const LIVE_DELAY = 30;         // live: the whole view runs this many seconds behind the game, so it can't be used to see where players are
const SIDE_TINT = { 1: 0xfff0e6, 2: 0xeef6ff };   // a light touch on top of the real T and CT models
const SIDE_NAME = { 1: 'T', 2: 'CT' };

const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const clock = (sec) => { sec = Math.max(0, sec); return `${Math.floor(sec / 60)}:${String(Math.floor(sec % 60)).padStart(2, '0')}`; };
const secs = (ms) => (ms / 1000).toFixed(1) + 's';

// ------------------------------------------------------------------ tracks
const hspeed = (a, b) => (b.t > a.t ? Math.hypot(b.x - a.x, b.y - a.y) / (b.t - a.t) : 0);
const jump = (a, b) => b.t - a.t > 0.6 || Math.hypot(b.x - a.x, b.y - a.y, b.z - a.z) / Math.max(0.01, b.t - a.t) > 3500;
export const toFrame = (v, base) => ({ t: (v[0] - base) / 1000, x: v[1] / 10, y: v[2] / 10, z: v[3] / 10, pitch: v[4] / 10, yaw: v[5] / 10, st: v[6] });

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

// event kinds (live sends numbers, replays names)
const KIND = { 1: 'kill', 2: 'fall', 3: 'died', 4: 'slash', 5: 'stab', 6: 'hit', 7: 'flashed', 8: 'throw', 9: 'pop' };
const LISTED = new Set(['kill', 'fall', 'died', 'hit', 'flashed']);   // shown in the feed and "What happened"
// one line of text for an event; nm(key) gives a player's name in HTML
function eventText(e, nm) {
  switch (e.kind) {
    case 'kill': return `${nm(e.actor)} <span>stabbed</span> ${nm(e.target)}`;
    case 'hit': return `${nm(e.actor)} <span>hit</span> ${nm(e.target)} <span class="mx-n">${e.v1}</span>`;
    case 'flashed': return e.actor && e.actor !== e.target
      ? `${nm(e.actor)} <span>flashed</span> ${nm(e.target)} <span class="mx-n">${(e.v1 / 1000).toFixed(1)}s</span>`
      : `${nm(e.target)} <span>got flashed</span> <span class="mx-n">${(e.v1 / 1000).toFixed(1)}s</span>`;
    case 'fall': return `${nm(e.target)} <span>fell</span>`;
    default: return `${nm(e.target)} <span>died</span>`;
  }
}
// how white a player's screen is at a moment (0..1) from the flashes that hit them
function flashAt(events, key, time) {
  let w = 0, pct = 0;
  for (const e of events) {
    if (e.kind !== 'flashed' || e.target !== key || time < e.t) continue;
    const dur = e.v1 / 1000, el = time - e.t;
    if (el > dur) continue;
    const hold = dur * 0.55;
    const k = el < hold ? 1 : 1 - (el - hold) / (dur - hold);
    const a = Math.min(1, (e.v2 || 255) / 255);
    if (k * a > w) { w = k * a; pct = Math.round(w * 100); }     // how blind right now: 100% at the pop, going down as it wears off
  }
  return { w: Math.min(1, w), pct };
}
function puffTexture() {
  const c = document.createElement('canvas'); c.width = c.height = 128;
  const g = c.getContext('2d');
  const r = g.createRadialGradient(64, 64, 0, 64, 64, 64);
  r.addColorStop(0, 'rgba(255,255,255,0.9)'); r.addColorStop(0.5, 'rgba(255,255,255,0.45)'); r.addColorStop(1, 'rgba(255,255,255,0)');
  g.fillStyle = r; g.fillRect(0, 0, 128, 128);
  const tx = new THREE.CanvasTexture(c); tx.colorSpace = THREE.SRGBColorSpace;
  return tx;
}
function glowTexture() {
  const c = document.createElement('canvas'); c.width = c.height = 128;
  const g = c.getContext('2d');
  const r = g.createRadialGradient(64, 64, 0, 64, 64, 64);
  r.addColorStop(0, 'rgba(255,255,255,1)'); r.addColorStop(0.25, 'rgba(255,250,220,0.9)'); r.addColorStop(1, 'rgba(255,240,200,0)');
  g.fillStyle = r; g.fillRect(0, 0, 128, 128);
  const tx = new THREE.CanvasTexture(c); tx.colorSpace = THREE.SRGBColorSpace;
  return tx;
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
export function makeWorld() {
  const scene = new THREE.Scene();
  scene.background = new THREE.Color(0x1d2c42);
  scene.fog = new THREE.Fog(0x5f7fa6, 4000, 14000);
  const players = new Map();     // key -> { key, name, side, ghost, tag, frames, cur }
  const nades = new Map();       // number -> { mesh, trail, frames, popT }
  let mapName = null;
  // knife swing effects: a pool of arcs in front of the player
  const arcGeo = new THREE.RingGeometry(18, 34, 24, 1, -1.0, 2.0);
  const arcs = [];
  const arcFor = (i) => {
    while (arcs.length <= i) {
      const m = new THREE.Mesh(arcGeo, new THREE.MeshBasicMaterial({ color: 0xffffff, transparent: true, side: THREE.DoubleSide, depthWrite: false, blending: THREE.AdditiveBlending }));
      m.rotation.x = -Math.PI / 2 + 0.8;        // tilted, like a swipe across the body
      const g = new THREE.Group(); g.add(m); g.visible = false; g.renderOrder = 6; scene.add(g);
      arcs.push(g);
    }
    return arcs[i];
  };
  const glow = glowTexture();
  // the real T/CT model with animations; the simple ghost if those files did not load
  const makeModel = (side) => rigsReady()
    ? buildPlayer(side === 1 ? 't' : 'ct', SIDE_TINT[side])
    : buildGhost(SIDE_TINT[side] || 0xd8f6ff, side === 1 ? 't' : 'ct');
  // smoke clouds: soft see-through puffs where a smoke grenade went off
  const puffTex = puffTexture();
  const puffs = [];
  const puffFor = (i) => {
    while (puffs.length <= i) {
      const sp = new THREE.Sprite(new THREE.SpriteMaterial({ map: puffTex, transparent: true, depthWrite: false, color: 0xdfe4ea }));
      sp.visible = false; sp.renderOrder = 5; scene.add(sp); puffs.push(sp);
    }
    return puffs[i];
  };
  const pops = [];
  const popFor = (i) => {
    while (pops.length <= i) {
      const sp = new THREE.Sprite(new THREE.SpriteMaterial({ map: glow, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending }));
      sp.visible = false; sp.renderOrder = 7; scene.add(sp); pops.push(sp);
    }
    return pops[i];
  };
  return {
    scene, players, nades,
    get map() { return mapName; },
    async setMap(name, renderer) {
      if (mapName === name) return;
      await ensureMap(name);
      await Promise.all([ensureTModel(), ensureRigs()]);
      for (const ch of [...scene.children]) scene.remove(ch);
      for (const p of players.values()) { scene.add(p.ghost.group); scene.add(p.tag); }
      for (const n of nades.values()) { scene.add(n.mesh); scene.add(n.trail); }
      for (const a of arcs) scene.add(a);
      for (const s of pops) scene.add(s);
      for (const s of puffs) scene.add(s);
      buildMap(scene, renderer, name);
      mapName = name;
    },
    player(key, name, side) {
      let p = players.get(key);
      if (!p) {
        const ghost = makeModel(side);
        const tag = nameTag(name, side);
        scene.add(ghost.group); scene.add(tag);
        // sides: when the player changed team (live: a stab swaps the T and the CT), so the
        // colour and the window they show in change at the moment the stab is drawn, not earlier
        p = { key, name, side, ghost, tag, frames: [], cur: null, alive: true, sides: [{ t: -Infinity, side }], feedSide: side };
        players.set(key, p);
      } else if (p.name !== name) {
        scene.remove(p.tag); p.tag.material.map.dispose(); p.tag.material.dispose();
        p.tag = nameTag(name, p.side); scene.add(p.tag); p.name = name;
      }
      return p;
    },
    // show a player as T or CT: ghost colour and name tag
    look(p, side) {
      if (p.side === side) return;
      p.side = side;
      // a new team means the other model: T (leet) or CT (gign)
      const old = p.ghost.group;
      p.ghost = makeModel(side);
      p.ghost.group.position.copy(old.position); p.ghost.group.rotation.copy(old.rotation); p.ghost.group.visible = old.visible;
      scene.remove(old); scene.add(p.ghost.group);
      old.traverse((o) => { if (o.geometry) o.geometry.dispose(); if (o.material) o.material.dispose(); });
      scene.remove(p.tag); p.tag.material.map.dispose(); p.tag.material.dispose();
      p.tag = nameTag(p.name, side); scene.add(p.tag);
    },
    // a grenade: kind 1 flashbang, 2 smoke, 3 HE
    nade(no, kind = 1) {
      let n = nades.get(no);
      if (!n) {
        const name = kind === 2 ? 'smoke' : kind === 3 ? 'he' : 'flash';
        const model = buildWorldNade(name);
        const mesh = model || new THREE.Mesh(new THREE.SphereGeometry(4.5, 12, 10), new THREE.MeshBasicMaterial({ color: 0xf2f8ff }));
        const halo = new THREE.Sprite(new THREE.SpriteMaterial({ map: glow, transparent: true, depthWrite: false, blending: THREE.AdditiveBlending, opacity: model ? 0.25 : 0.55 }));
        halo.scale.setScalar(model ? 22 : 30); mesh.add(halo);
        const trail = new THREE.Line(new THREE.BufferGeometry(), new THREE.LineBasicMaterial({ color: 0xe0f0ff, transparent: true, opacity: 0.85 }));
        scene.add(mesh); scene.add(trail);
        n = { no, kind, mesh, trail, frames: [], popT: null };
        nades.set(no, n);
      }
      return n;
    },
    dropNade(no) {
      const n = nades.get(no);
      if (!n) return;
      scene.remove(n.mesh); scene.remove(n.trail); n.mesh.geometry.dispose(); n.trail.geometry.dispose();
      nades.delete(no);
    },
    // flashbangs in the air, their pop, and knife swings at this moment
    effects(time, events) {
      let pi = 0, ai = 0, qi = 0;
      for (const n of nades.values()) {
        const f = n.frames;
        const t0 = f.length ? f[0].t : Infinity, t1 = n.popT != null ? n.popT : (f.length ? f[f.length - 1].t : -Infinity);
        const flying = time != null && time >= t0 && time <= t1 && f.length;
        n.mesh.visible = n.trail.visible = !!flying;
        if (flying) {
          let i = 0;
          while (i < f.length - 2 && f[i + 1].t <= time) i++;
          const a = f[i], b = f[Math.min(f.length - 1, i + 1)];
          const k = b.t > a.t ? Math.min(1, Math.max(0, (time - a.t) / (b.t - a.t))) : 0;
          const p = toThree(a.x + (b.x - a.x) * k, a.y + (b.y - a.y) * k, a.z + (b.z - a.z) * k);
          n.mesh.position.copy(p);
          n.mesh.rotation.set((time - t0) * 9, (time - t0) * 5, 0);    // tumbling through the air
          const pts = f.filter((q) => q.t <= time && q.t > time - 0.7).map((q) => toThree(q.x, q.y, q.z));
          pts.push(p);
          // fixed-size buffer: setFromPoints can't shrink an existing one
          let attr = n.trail.geometry.getAttribute('position');
          if (!attr) { attr = new THREE.Float32BufferAttribute(new Float32Array(64 * 3), 3); attr.setUsage(THREE.DynamicDrawUsage); n.trail.geometry.setAttribute('position', attr); }
          const cnt = Math.min(64, pts.length), off = pts.length - cnt;
          for (let k = 0; k < cnt; k++) attr.setXYZ(k, pts[off + k].x, pts[off + k].y, pts[off + k].z);
          attr.needsUpdate = true;
          n.trail.geometry.setDrawRange(0, cnt);
          n.trail.frustumCulled = false;
        }
        // a smoke: a light cloud you can see through, up for about 18 seconds
        if (n.kind === 2) {
          if (time != null && n.popT != null && time >= n.popT && time < n.popT + 20 && f.length) {
            const el = time - n.popT, last = f[f.length - 1];
            const grow = Math.min(1, el / 2.5), fade = el > 15 ? Math.max(0, 1 - (el - 15) / 5) : 1;
            for (let k = 0; k < 14; k++) {
              const sp = puffFor(qi++);
              const a = k * 2.399, r = (k % 7) * 18 * grow + 10;
              sp.position.copy(toThree(last.x + Math.cos(a) * r, last.y + Math.sin(a) * r, last.z + 20 + (k % 3) * 34 * grow + Math.sin(el * 0.5 + k) * 4));
              sp.scale.setScalar((90 + (k % 4) * 30) * (0.4 + 0.6 * grow));
              sp.material.opacity = 0.16 * fade;
              sp.visible = true;
            }
          }
          continue;
        }
        // the pop: a white burst (orange for an HE) that grows and fades
        if (time != null && n.popT != null && time >= n.popT && time < n.popT + 0.7 && f.length) {
          const el = time - n.popT, last = f[f.length - 1];
          const sp = popFor(pi++);
          sp.position.copy(toThree(last.x, last.y, last.z));
          sp.scale.setScalar(120 + 520 * Math.min(1, el / 0.12));
          sp.material.opacity = el < 0.12 ? 1 : Math.max(0, 1 - (el - 0.12) / 0.58);
          sp.material.color.set(n.kind === 3 ? 0xffa040 : 0xffffff);
          sp.visible = true;
        }
      }
      for (let i = pi; i < pops.length; i++) pops[i].visible = false;
      for (let i = qi; i < puffs.length; i++) puffs[i].visible = false;
      // knife: a quick white arc for a slash, a bigger red one for a stab
      if (time != null && events) {
        for (const e of events) {
          if ((e.kind !== 'slash' && e.kind !== 'stab') || time < e.t || time > e.t + (e.kind === 'stab' ? 0.35 : 0.25)) continue;
          const p = players.get(e.actor);
          if (!p || !p.cur) continue;
          const g = arcFor(ai++);
          const el = (time - e.t) / (e.kind === 'stab' ? 0.35 : 0.25);
          g.position.copy(p.origin).add(new THREE.Vector3(0, p.duck ? 8 : 16, 0));
          // a slash sweeps across in front; a stab is a short red thrust straight ahead
          g.rotation.y = THREE.MathUtils.degToRad(p.cur.yaw) + (e.kind === 'slash' ? (el - 0.5) * 1.2 : 0);
          const m = g.children[0];
          m.material.color.set(e.kind === 'stab' ? 0xff5050 : 0xffffff);
          m.material.opacity = (e.kind === 'stab' ? 1 : 0.9) * (1 - el * el);
          if (e.kind === 'stab') { g.scale.set(0.9 + el * 0.9, 1, 0.45); } else g.scale.setScalar(1 + el * 0.25);
          g.visible = true;
        }
      }
      for (let i = ai; i < arcs.length; i++) arcs[i].visible = false;
    },
    drop(key) {
      const p = players.get(key);
      if (!p) return;
      scene.remove(p.ghost.group); scene.remove(p.tag);
      p.tag.material.map.dispose(); p.tag.material.dispose();
      p.ghost.group.traverse((o) => { if (o.geometry) o.geometry.dispose(); if (o.material) o.material.dispose(); });
      players.delete(key);
    },
    // move everyone to this moment
    pose(time, dt, walk, events) {
      for (const p of players.values()) {
        if (p.sides.length > 1) {
          let side = p.sides[0].side;
          for (const c of p.sides) if (time == null || c.t <= time) side = c.side;
          this.look(p, side);
        }
        const s = p.alive !== false && time != null ? sample(p.frames, time) : null;
        p.cur = s;
        if (!s) { p.ghost.group.visible = false; p.tag.visible = false; continue; }
        const duck = (s.st & ST_DUCK) !== 0, ground = (s.st & ST_GROUND) !== 0;
        const origin = toThree(s.x, s.y, s.z);
        p.origin = origin; p.duck = duck;
        p.ghost.group.position.copy(origin);
        p.ghost.group.rotation.y = THREE.MathUtils.degToRad(s.yaw);
        if (p.ghost.update) {
          // what they hold (KaytosLive 1.2 sends it; older data: the knife) and what they just did
          const code = (s.st >> 2) & 7;
          let weapon = ['knife', 'flash', 'smoke', 'he', null][code] || null;
          let action = null;
          if (events) {
            for (let i = events.length - 1; i >= 0; i--) {
              const e = events[i];
              if (e.actor !== p.key || e.t > time) continue;
              if (time - e.t > 1.6) break;
              if (e.kind === 'slash' || e.kind === 'stab' || e.kind === 'throw') { action = { kind: e.kind, t: time - e.t, v2: e.v2 }; break; }
            }
          }
          if (action && action.kind === 'throw' && !(weapon === 'flash' || weapon === 'smoke' || weapon === 'he')) weapon = action.v2 === 2 ? 'smoke' : action.v2 === 3 ? 'he' : 'flash';
          p.ghost.update({
            moving: !ground ? 'jump' : duck ? (s.speed > 40 ? 'crun' : 'crouch') : s.speed > 150 ? 'run' : s.speed > 40 ? 'walk' : 'idle',
            speed: s.speed, dt, duck, pitch: s.pitch, weapon, action
          });
        } else {
          p.ghost.setPose(!ground ? (duck ? 'crouch' : 'jump') : s.speed > 40 ? (duck ? 'crun' : 'run') : duck ? 'crouch' : 'idle', (walk * Math.max(0.3, s.speed / 250)) % 1);
        }
        p.tag.position.copy(origin).add(new THREE.Vector3(0, duck ? 34 : 50, 0));
        p.ghost.group.visible = true; p.tag.visible = true;
      }
    }
  };
}

// ------------------------------------------------------------------ a window into the world
export function makeView(root, world, opts) {
  root.innerHTML = `
    <div class="rv-stage mx-stage">
      <canvas class="rv-canvas"></canvas>
      <div class="mx-badge ${opts.badgeClass || ''}">${opts.badge || ''}</div>
      <div class="lv-who"><b class="mx-name"></b><span class="mx-where"></span></div>
      <div class="rv-speed"><b class="rv-u">0</b> u/s</div>
      <div class="mx-dead" hidden>Dead</div>
      <div class="mx-flash"></div>
      <div class="mx-flashpct" hidden></div>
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
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.5));
  let onScreen = true;
  const io = new IntersectionObserver((en) => { onScreen = en[0].isIntersecting; });
  io.observe(canvas);
  const setText = (sel, v) => { const el = $(sel); v = String(v); if (el.textContent !== v) el.textContent = v; };
  const setHidden = (sel, v) => { const el = $(sel); if (el.hidden !== v) el.hidden = v; };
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
        setText('.mx-name', p.name);
        setText('.mx-where', label || '');
        setText('.rv-u', Math.round(s.speed));
        setHidden('.mx-dead', true);
      } else {
        // nobody to follow (or they died): look over the map from above
        const pts = [...world.players.values()].filter((q) => q.cur);
        if (pts.length) { overview.set(0, 0, 0); for (const q of pts) overview.add(q.origin); overview.divideScalar(pts.length); }
        const a = performance.now() / 1000 * 0.06;
        camera.position.set(overview.x + Math.cos(a) * 900, overview.y + 700, overview.z + Math.sin(a) * 900);
        camera.lookAt(overview);
        setText('.mx-name', p ? p.name : '');
        setText('.mx-where', p ? 'Dead' : '');
        setText('.rv-u', '0');
        setHidden('.mx-dead', !p);
      }
      if (onScreen) renderer.render(world.scene, camera);
    },
    // only a soft glow over the CT view (never a white screen), plus how hard the flash was
    flash(f) {
      const w = f && f.w > 0.01 ? f.w : 0;
      const el = $('.mx-flash'); const v = w ? (w * 0.65).toFixed(3) : '0';
      if (el.style.opacity !== v) el.style.opacity = v;
      const tag = $('.mx-flashpct'); const t = w ? `Flashed ${f.pct}%` : '';
      if (tag.textContent !== t) { tag.textContent = t; tag.hidden = !t; }
    },
    empty(text) { const el = $('.lv-empty'); el.innerHTML = text ? `<div><b>${esc(text)}</b></div>` : ''; el.hidden = !text; },
    destroy() { ro.disconnect(); io.disconnect(); renderer.dispose(); }
  };
}

// ================================================================== LIVE: T window + CT window
export async function mountMixLive(root, opts) {
  root.innerHTML = `
    <div class="mx-top">
      <span class="lv-badge static"><i></i>LIVE</span><span class="mx-delay" title="Everything here is shown 30 seconds after it happens in the game">30 s delay</span>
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
  let events = [];
  const uidKey = (uid) => 'u' + uid;
  // Delay: every answer from the server is held back and only shown LIVE_DELAY seconds later,
  // positions, kills, flashes, clock and score alike.
  const delay = opts.delay == null ? LIVE_DELAY : opts.delay;
  const held = [];
  let shownAny = false, firstAt = 0;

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
    events = (feed.events || []).map((e) => ({ t: e.ms / 1000, kind: KIND[e.kind] || 'died', actor: e.killer ? uidKey(e.killer) : null, target: e.victim ? uidKey(e.victim) : null, v1: e.v1, v2: e.v2 }));
    const seen = new Set();
    for (const info of feed.players) {
      const key = uidKey(info.uid);
      seen.add(key);
      const p = world.player(key, info.name, info.side);
      p.info = info;
      p.alive = info.alive;
      const lastT = p.frames.length ? p.frames[p.frames.length - 1].t : -1;
      if (info.side !== p.feedSide) {
        // changed team: at the stab that caused it if we have it, else where our positions end
        const since = p.sides[p.sides.length - 1].t;
        const k = [...events].reverse().find((e) => e.kind === 'kill' && (e.actor === key || e.target === key) && e.t > since);
        p.sides.push({ t: k ? k.t : Math.max(lastT, since + 0.001), side: info.side });
        p.feedSide = info.side;
      }
      while (p.sides.length > 2 && p.sides[1].t < newest - KEEP) p.sides.shift();
      for (const v of info.s) {
        const f = toFrame(v, 0);
        if (f.t <= lastT + 0.001) continue;
        p.frames.push(f);
        if (f.t > newest) newest = f.t;
      }
      while (p.frames.length > 2 && p.frames[0].t < newest - KEEP) p.frames.shift();
    }
    for (const k of [...world.players.keys()]) if (!seen.has(k)) world.drop(k);
    const inFeed = new Set();
    for (const g of feed.nades || []) {
      inFeed.add(g.no);
      const n = world.nade(g.no, g.kind || 1);
      const lastT = n.frames.length ? n.frames[n.frames.length - 1].t : -1;
      for (const v of g.s) { const t = v[0] / 1000; if (t > lastT + 0.001) n.frames.push({ t, x: v[1] / 10, y: v[2] / 10, z: v[3] / 10 }); }
      n.popT = g.popMs ? g.popMs / 1000 : null;
    }
    for (const no of [...world.nades.keys()]) if (!inFeed.has(no)) world.dropNade(no);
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
    world.pose(renderT, dt, walk, events);
    world.effects(renderT, events);

    // who each window follows: a T you picked (or the first one alive), and a CT you picked or the closest one
    const ts = [...world.players.values()].filter((p) => p.side === 1);
    const cts = [...world.players.values()].filter((p) => p.side === 2);
    // after a stab the T and the CT swap teams: follow the new T on the left, the new CT on the right
    const wT = watchT && world.players.get(watchT), wC = watchCT && world.players.get(watchCT);
    if (wT && wT.side !== 1) {
      const k = [...events].reverse().find((e) => e.kind === 'kill' && e.target === watchT && world.players.get(e.actor)?.side === 1);
      watchT = k ? k.actor : null;
    }
    if (wC && wC.side !== 2) {
      const k = [...events].reverse().find((e) => e.kind === 'kill' && e.actor === watchCT && world.players.get(e.target)?.side === 2);
      watchCT = k ? k.target : null;
    }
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
    ctView.flash(renderT == null ? null : flashAt(events, watchCT, renderT));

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
    const names = new Map((st.players || []).map((p) => [uidKey(p.uid), p]));
    const nm = (key) => { const p = names.get(key); return p ? `<b class="s${p.side}">${esc(p.name)}</b>` : '<b>?</b>'; };
    const shown = events.filter((e) => LISTED.has(e.kind) && renderT != null && e.t <= renderT && e.t > renderT - 7).slice(-5);
    const kh = shown.reverse().map((e) => `<div class="mx-kill k-${e.kind}">${eventText(e, nm)}</div>`).join('');
    if (kh !== killsHtml) { killsHtml = kh; $('.mx-kills').innerHTML = kh; }

    let msg = '';
    if (st.mapError) msg = st.mapError;
    else if (!shownAny && held.length && delay) msg = `The live view runs ${delay} seconds behind the game - starting in ${Math.max(1, Math.ceil(firstAt + delay - performance.now() / 1000))} s`;
    else if (!st.online) msg = st.server ? 'Waiting for the mix server to send live gameplay.' : 'The mix server is offline right now.';
    else if (!world.players.size) msg = 'Nobody is playing right now.';
    tView.empty(msg && !ts.length ? msg : !ts.length && st.online ? 'No Terrorists right now.' : '');
    ctView.empty(msg && !cts.length ? msg : !cts.length && st.online ? 'No Counter-Terrorists right now.' : '');
    raf = requestAnimationFrame(update);
  }

  async function poll() {
    if (dead) return;
    try {
      const feed = await opts.fetchFeed();
      const at = performance.now() / 1000;
      if (!delay) await take(feed);
      else {
        if (!held.length && !shownAny) firstAt = at;
        held.push({ at, feed });
        while (held.length > 400) held.shift();
        // everything that is now old enough goes in, in order
        while (held.length && held[0].at <= at - delay) {
          const { feed: due } = held.shift();
          shownAny = true;
          await take(due);
        }
      }
    } catch { if (!delay) state = { online: false }; }
    if (!dead) timer = setTimeout(poll, POLL_MS);   // keep asking in the background too, or the delayed view would have gaps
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
  const tView = makeView($('[data-view="t"]'), world, { badge: opts.title ? 'Terrorists' : `Round ${rep.no} · Terrorists`, badgeClass: 't', camKey: 'kt_mix_cam_rt', pickLabel: 'Terrorist to watch' });
  const ctView = makeView($('[data-view="ct"]'), world, {
    badge: opts.title ? 'Counter-Terrorists' : `Round ${rep.no} · Counter-Terrorists`, badgeClass: 'ct', camKey: 'kt_mix_cam_rct', pickLabel: 'Counter-Terrorist to watch',
    extraButton: '<button type="button" class="mx-closest" title="Always follow the CT closest to the T you watch">Closest CT</button>'
  });
  await world.setMap(rep.map, tView.renderer);

  const byId = new Map(rep.players.map((p) => [p.id, p]));
  const events = rep.events.map((e) => ({ t: e.ms / 1000, ms: e.ms, kind: e.kind, actor: e.killer, target: e.victim, v1: e.v1 || 0, v2: e.v2 || 0 }));
  let end = rep.lengthMs / 1000;
  for (const p of rep.players) {
    const w = world.player(p.id, p.name, p.side);
    w.frames = String(rep.frames[p.id] || '').split(';').filter(Boolean).map((x) => x.split(',').map(Number)).filter((v) => v.length === 7).map((v) => toFrame(v, 0));
    w.info = p;
    if (p.sides && p.sides.length) w.sides = p.sides.map((x, i) => ({ t: i ? x.ms / 1000 : -Infinity, side: x.side }));   // a recording over several rounds
    const death = events.find((e) => e.target === p.id && (e.kind === 'kill' || e.kind === 'fall' || e.kind === 'died'));
    w.diedAt = death ? death.t : null;                  // gone once they die
    if (w.frames.length) end = Math.max(end, w.frames[w.frames.length - 1].t);
  }
  for (const g of rep.nades || []) {
    const n = world.nade(g.no, g.kind || 1);
    n.frames = String(g.frames || '').split(';').filter(Boolean).map((x) => x.split(',').map(Number)).filter((v) => v.length >= 4).map((v) => ({ t: v[0] / 1000, x: v[1] / 10, y: v[2] / 10, z: v[3] / 10 }));
    const pop = events.find((e) => e.kind === 'pop' && e.v1 === g.no);
    n.popT = pop ? pop.t : (n.frames.length ? n.frames[n.frames.length - 1].t : null);
  }
  const listed = events.filter((e) => LISTED.has(e.kind));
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
  $('.mx-rep-events').innerHTML = listed.length ? listed.map((e, i) => `<button type="button" class="mx-ev k-${e.kind}" data-ev="${i}">
      <span class="mx-ev-t">${clock(Math.max(0, e.t - freeze))}</span>
      <span>${eventText(e, nm)}</span></button>`).join('')
    : '<div class="muted small">Nothing happened this round.</div>';
  $('.mx-marks').innerHTML = listed.map((e) => `<i class="k-${e.kind}" style="left:${Math.min(100, (e.t / end) * 100)}%"></i>`).join('');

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
    const e = listed[Number(b.dataset.ev)];
    t = Math.max(0, e.t - 3);                          // a few seconds before it happens
    const v = byId.get(e.target), k = byId.get(e.actor);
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
    world.pose(t, dt * speed, walk, events);
    world.effects(t, events);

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
    ctView.flash(flashAt(events, watchCT, t));

    // stabs, hits and flashes pop up when the replay reaches them
    const kh = listed.filter((e) => e.t <= t && e.t > t - 6).slice(-4).reverse().map((e) => `<div class="mx-kill k-${e.kind}">${eventText(e, nm)}</div>`).join('');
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
