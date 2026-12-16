// CS 1.6 player models with their real animations, for the mix viewer.
// The T (leet) and CT (gign) models come with their bones and the animation frames we use
// (maps/rig/t.js, ct.js); the knife and grenades in the hand and in flight come from maps/rig/items.js.
// Legs play a movement animation (idle, walk, run, crouch, jump) and the upper body plays the
// knife or grenade animation: aiming up or down with the view, slashing, stabbing and throwing.
import * as THREE from 'three';
import { loadScript } from './common.mjs';

let loading = null;
export function ensureRigs() {
  if (window.KT_RIG && window.KT_RIG.t && window.KT_RIG.ct && window.KT_ITEMS) return Promise.resolve(true);
  if (!loading) {
    loading = Promise.all(['maps/rig/t.js', 'maps/rig/ct.js', 'maps/rig/items.js'].map((s) => loadScript(s)))
      .then(() => true)
      .catch(() => { loading = null; return false; });
  }
  return loading;
}
export const rigsReady = () => !!(window.KT_RIG && window.KT_RIG.t && window.KT_RIG.ct && window.KT_ITEMS);

const texCache = new Map();
const texLoader = new THREE.TextureLoader();
function tex(name) {
  if (!texCache.has(name)) {
    const t = texLoader.load(`maps/rig/tex/${name}.png`);
    t.colorSpace = THREE.SRGBColorSpace;
    texCache.set(name, t);
  }
  return texCache.get(name);
}

function itemMeshes(list, opacity) {
  const g = new THREE.Group();
  for (const m of list) {
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(m.pos, 3));
    geo.setAttribute('uv', new THREE.Float32BufferAttribute(m.uv, 2));
    const mat = new THREE.MeshBasicMaterial({ map: tex(m.tex), side: THREE.DoubleSide, transparent: opacity < 1, opacity });
    g.add(new THREE.Mesh(geo, mat));
  }
  return g;
}

// a grenade in flight (three.js coordinates already)
export function buildWorldNade(kind) {
  const items = window.KT_ITEMS && window.KT_ITEMS.world;
  const list = items && (items[kind] || items.flash);
  return list ? itemMeshes(list, 1) : null;
}

const SHOOT_ANIM = { slash: 'knife', stab: 'knife', throw: 'grenade' };
const nlerp = (out, ax, ay, az, aw, bx, by, bz, bw, k) => {
  if (ax * bx + ay * by + az * bz + aw * bw < 0) { bx = -bx; by = -by; bz = -bz; bw = -bw; }
  const x = ax + (bx - ax) * k, y = ay + (by - ay) * k, z = az + (bz - az) * k, w = aw + (bw - aw) * k;
  const l = Math.hypot(x, y, z, w) || 1;
  out[0] = x / l; out[1] = y / l; out[2] = z / l; out[3] = w / l;
};

export function buildPlayer(kind, tint) {
  const rig = window.KT_RIG[kind];
  const n = rig.bones;
  const group = new THREE.Group();          // placed and turned like a player (three.js space)
  const body = new THREE.Group();           // model space: GoldSrc x forward, z up
  body.rotation.x = -Math.PI / 2;
  group.add(body);
  const parts = rig.meshes.map((m) => {
    const geo = new THREE.BufferGeometry();
    const pos = new THREE.Float32BufferAttribute(new Float32Array(m.pos.length), 3);
    pos.setUsage(THREE.DynamicDrawUsage);
    geo.setAttribute('position', pos);
    geo.setAttribute('uv', new THREE.Float32BufferAttribute(m.uv, 2));
    const mat = new THREE.MeshBasicMaterial({ map: tex(m.tex), side: THREE.DoubleSide, color: tint == null ? 0xffffff : tint });
    const mesh = new THREE.Mesh(geo, mat);
    mesh.frustumCulled = false;
    body.add(mesh);
    return { mesh, src: m.pos, bone: m.bone, pos };
  });
  // what can be in the right hand
  const held = {};
  for (const [k, list] of Object.entries(window.KT_ITEMS.held)) {
    const g = itemMeshes(list, 1);
    g.matrixAutoUpdate = false; g.visible = false;
    g.traverse((o) => { o.frustumCulled = false; });
    body.add(g);
    held[k] = g;
  }

  const lp = new Float32Array(n * 3), lq = new Float32Array(n * 4);
  const mats = Array.from({ length: n }, () => new THREE.Matrix4());
  const tmpQ = new Float32Array(4), V3 = new THREE.Vector3(), Q = new THREE.Quaternion(), ONE = new THREE.Vector3(1, 1, 1);
  let gaitPhase = 0;

  // copy bone i's local transform from a sequence at a (fractional) frame into lp/lq
  const fromSeq = (i, seq, f) => {
    const fr = seq.frames;
    const a = fr[Math.min(fr.length - 1, Math.floor(f))], b = fr[Math.min(fr.length - 1, Math.floor(f) + 1)];
    const k = fr.length > 1 ? f - Math.floor(f) : 0;
    const o = i * 7;
    lp[i * 3] = a[o] + (b[o] - a[o]) * k; lp[i * 3 + 1] = a[o + 1] + (b[o + 1] - a[o + 1]) * k; lp[i * 3 + 2] = a[o + 2] + (b[o + 2] - a[o + 2]) * k;
    nlerp(tmpQ, a[o + 3], a[o + 4], a[o + 5], a[o + 6], b[o + 3], b[o + 4], b[o + 5], b[o + 6], k);
    lq.set(tmpQ, i * 4);
  };
  // mix this bone's rotation towards another sequence frame (for aiming up/down)
  const mixSeq = (i, seq, f, k) => {
    const a = seq.frames[Math.min(seq.frames.length - 1, Math.floor(f))], o = i * 7;
    lp[i * 3] += (a[o] - lp[i * 3]) * k; lp[i * 3 + 1] += (a[o + 1] - lp[i * 3 + 1]) * k; lp[i * 3 + 2] += (a[o + 2] - lp[i * 3 + 2]) * k;
    nlerp(tmpQ, lq[i * 4], lq[i * 4 + 1], lq[i * 4 + 2], lq[i * 4 + 3], a[o + 3], a[o + 4], a[o + 5], a[o + 6], k);
    lq.set(tmpQ, i * 4);
  };

  return {
    group,
    kind,
    // st: { moving: 'idle'|'walk'|'run'|'crouch'|'crun'|'jump', speed, dt, duck, pitch, weapon, action: {kind, t} }
    update(st) {
      const S = rig.seqs;
      const gname = { idle: 'idle1', walk: 'walk', run: 'run', crouch: 'crouch_idle', crun: 'crouchrun', jump: 'jump' }[st.moving] || 'idle1';
      const gseq = S[gname];
      if (gseq.frames.length > 1) {
        // the legs keep step with how fast the player really moves
        const cycle = gseq.lin > 1 ? gseq.lin : 60;
        gaitPhase = (gaitPhase + Math.max(0, st.dt) * Math.max(st.speed, 30) / cycle) % 1;
      }
      const gframe = gaitPhase * (gseq.frames.length - 1);
      const nade = st.weapon === 'flash' || st.weapon === 'smoke' || st.weapon === 'he';
      const pre = st.duck ? 'crouch_' : 'ref_';
      const what = st.action && SHOOT_ANIM[st.action.kind] ? SHOOT_ANIM[st.action.kind] : (nade ? 'grenade' : 'knife');
      const shoot = st.action ? S[`${pre}shoot_${what}`] : null;
      let shootF = -1;
      if (shoot) {
        // a knife swing is quick in the game; play it a bit faster than its own speed
        const fps = shoot.fps * (what === 'knife' ? 1.6 : 1.2);
        shootF = st.action.t * fps;
        if (shootF >= shoot.frames.length - 1) shootF = -1;
      }
      // aiming: 3 rows of the aim animation for looking up, straight and down
      const row = Math.max(0, Math.min(2, (st.pitch + 60) / 60));
      const r0 = Math.min(1, Math.floor(row)), rk = row - r0;
      const aimA = S[`${pre}aim_${what}@${[1, 4, 7][r0]}`], aimB = S[`${pre}aim_${what}@${[1, 4, 7][r0 + 1]}`];
      for (let i = 0; i < n; i++) {
        if (rig.gait[i]) fromSeq(i, gseq, gframe);
        else if (shootF >= 0) fromSeq(i, shoot, shootF);
        else { fromSeq(i, aimA, 0); if (rk > 0.001) mixSeq(i, aimB, 0, rk); }
      }
      for (let i = 0; i < n; i++) {
        V3.set(lp[i * 3], lp[i * 3 + 1], lp[i * 3 + 2]);
        Q.set(lq[i * 4], lq[i * 4 + 1], lq[i * 4 + 2], lq[i * 4 + 3]);
        mats[i].compose(V3, Q, ONE);
        const p = rig.parents[i];
        if (p >= 0) mats[i].premultiply(mats[p]);
      }
      // skin: every vertex follows its bone
      for (const part of parts) {
        const src = part.src, out = part.pos.array, bone = part.bone;
        for (let v = 0, o = 0; v < bone.length; v++, o += 3) {
          const e = mats[bone[v]].elements, x = src[o], y = src[o + 1], z = src[o + 2];
          out[o] = e[0] * x + e[4] * y + e[8] * z + e[12];
          out[o + 1] = e[1] * x + e[5] * y + e[9] * z + e[13];
          out[o + 2] = e[2] * x + e[6] * y + e[10] * z + e[14];
        }
        part.pos.needsUpdate = true;
      }
      // the knife or grenade sits in the right hand (a thrown grenade has left it)
      const thrown = st.action && st.action.kind === 'throw' && shootF > (shoot ? shoot.frames.length * 0.45 : 0);
      for (const [k, g] of Object.entries(held)) {
        const on = k === st.weapon && !thrown;
        g.visible = on;
        if (on) { g.matrix.copy(mats[rig.hand]); g.matrixWorldNeedsUpdate = true; }
      }
    },
    setTint(c) { for (const p of parts) p.mesh.material.color.set(c); },
    dispose() {
      group.traverse((o) => { if (o.geometry) o.geometry.dispose(); if (o.material) o.material.dispose(); });
    }
  };
}
