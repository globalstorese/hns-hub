// Shared parts of the KAYTOS Trick Jump 3D views (replays and live gameplay).
import * as THREE from 'three';

// where each map sits inside kaytos_tj (from server/trickjump/hub/kaytos_tj.hub)
export const ZONES = {
  hns_floppytown: [528, -2160, -2384],
  'rayish_brick-world': [-2336, 1696, -2208],
  rayish_ruins: [2240, 3072, -1440]
};
export const REC_PRE = 0.5;                  // seconds the plugin keeps before the run starts
export const ST_DUCK = 1, ST_GROUND = 2;
export const toThree = (x, y, z) => new THREE.Vector3(x, z, -y);

export function loadScript(src) {
  return new Promise((resolve, reject) => {
    const s = document.createElement('script');
    s.src = src; s.onload = resolve; s.onerror = () => reject(new Error('Could not load ' + src));
    document.head.appendChild(s);
  });
}
export async function ensureData() {
  return ensureMap('kaytos_tj');
}
// Each map is its own file: maps/<map>/map.js sets window.KT_MAPS[map] = { groups, ladders, sky }
// CS:GO maps with the same map inside: shown with the newest version's 3D map
const SAME_MAP = {
  'queue_brick-world2': 'queue_brick-world5', mixk_brickworld: 'queue_brick-world5', mixk_brickworld_kaytos: 'queue_brick-world5', 'queue_brick-world': 'queue_brick-world5',
  cpflag_brickyard: 'queue_brickyard2', queue_brickyard: 'queue_brickyard2', brick_virtual: 'brick_virtual_kaytos',
  'hns_ruins_sway-2': 'hns_ruins_sway-2_kaytos', 'hns_sunset_sway-2': 'hns_sunset_sway-2_kaytos'
};
const real = (name) => SAME_MAP[name] || name;
export const mapData = (name) => (window.KT_MAPS || {})[real(name)] || null;
const mapLoads = new Map();
export async function ensureMap(name) {
  if (!window.KT_GHOST) await loadScript('maps/ghost.js');
  name = real(name);
  if (mapData(name)) return mapData(name);
  if (!/^[a-z0-9_.-]+$/i.test(String(name))) throw new Error('There is no 3D map for this map.');
  if (!mapLoads.has(name)) mapLoads.set(name, loadScript(`maps/${name}/map.js`).catch(() => { mapLoads.delete(name); throw new Error(`There is no 3D map for ${name} yet.`); }));
  await mapLoads.get(name);
  return mapData(name);
}

export function parseFrames(text, map) {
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
export function lerpAngle(a, b, f) {
  let d = b - a;
  while (d > 180) d -= 360;
  while (d < -180) d += 360;
  return a + d * f;
}

export function buildMap(scene, renderer, name = 'kaytos_tj') {
  name = real(name);
  const map = mapData(name);
  if (!map) throw new Error(`There is no 3D map for ${name}.`);
  const loader = new THREE.TextureLoader();
  const maxAniso = renderer.capabilities.getMaxAnisotropy();
  for (const g of map.groups) {
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(g.pos, 3));
    geo.setAttribute('uv', new THREE.Float32BufferAttribute(g.uv, 2));
    geo.setAttribute('color', new THREE.Float32BufferAttribute(g.col, 3));
    geo.setIndex(g.idx);
    const mat = new THREE.MeshBasicMaterial({ vertexColors: true, side: THREE.DoubleSide, color: 0x888888 });
    loader.load(`maps/${name}/tex/${g.tex}.png`, (tx) => {
      tx.wrapS = tx.wrapT = THREE.RepeatWrapping; tx.colorSpace = THREE.SRGBColorSpace;
      tx.anisotropy = maxAniso; tx.flipY = true;
      mat.map = tx; mat.color.set(0xffffff);
      if (g.name.startsWith('{')) mat.alphaTest = 0.5;
      if (g.name.startsWith('!')) { mat.transparent = true; mat.opacity = 0.7; }
      mat.needsUpdate = true;
    });
    scene.add(new THREE.Mesh(geo, mat));
  }
  buildLadders(scene, map.ladders);
  buildSky(scene, name, map.sky);
  return map;
}

const texCache = new Map();
function ghostTex(loader, name) {
  if (!texCache.has(name)) {
    texCache.set(name, new Promise((resolve) => loader.load(`maps/ghost/tex/${name}.png`, (tx) => { tx.colorSpace = THREE.SRGBColorSpace; resolve(tx); })));
  }
  return texCache.get(name);
}
// The map's ladders are invisible climb zones (func_ladder), in the game too.
// Draw them as see-through amber ladders with rungs so you can see where they are.
function buildLadders(scene, L) {
  if (!L || !L.pos.length) return;
  const pos = L.pos, uv = new Float32Array((pos.length / 3) * 2);
  const P = (i) => new THREE.Vector3(pos[3 * i], pos[3 * i + 1], pos[3 * i + 2]);
  for (let t = 0; t < L.idx.length; t += 3) {
    const [a, b, c] = [L.idx[t], L.idx[t + 1], L.idx[t + 2]];
    const n = P(b).sub(P(a)).cross(P(c).sub(P(a))).normalize();
    for (const i of [a, b, c]) {
      const p = P(i);
      if (Math.abs(n.y) > 0.7) { uv[2 * i] = p.x / 32; uv[2 * i + 1] = 0.5; }       // top and bottom: no rungs
      else { uv[2 * i] = (Math.abs(n.x) > Math.abs(n.z) ? p.z : p.x) / 32; uv[2 * i + 1] = p.y / 14; }
    }
  }
  const c = document.createElement('canvas');
  c.width = 32; c.height = 32;
  const g = c.getContext('2d');
  g.fillStyle = 'rgba(255,186,74,0.16)'; g.fillRect(0, 0, 32, 32);
  g.fillStyle = 'rgba(255,196,90,0.95)'; g.fillRect(0, 13, 32, 6);
  g.fillStyle = 'rgba(120,70,10,0.9)'; g.fillRect(0, 19, 32, 1);
  const tx = new THREE.CanvasTexture(c);
  tx.wrapS = tx.wrapT = THREE.RepeatWrapping; tx.colorSpace = THREE.SRGBColorSpace; tx.magFilter = THREE.NearestFilter;
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  geo.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2));
  geo.setIndex(L.idx);
  const mesh = new THREE.Mesh(geo, new THREE.MeshBasicMaterial({ map: tx, transparent: true, depthWrite: false, side: THREE.DoubleSide }));
  mesh.renderOrder = 5;
  scene.add(mesh);
}

// The map's sky (cm-twildes_): six pictures on a big box that moves with the camera.
// GoldSrc sides (game axes): rt = +x, lf = -x, bk = +y, ft = -y, up = +z, dn = -z. On a side,
// the picture's top is up and its left edge is on your left when you face it. The up and
// down pictures are turned to meet their sides (checked against the matching edges).
export function buildSky(scene, name, sides) {
  const have = new Set(Array.isArray(sides) ? sides : sides ? ['rt', 'lf', 'bk', 'ft', 'up', 'dn'] : []);
  const S = 7000;
  const V = (x, y, z) => [x * S, z * S, -y * S];                 // game -> three
  const left = (n) => [-n[1], n[0], 0];                            // up x n
  const faces = [];
  for (const [side, n] of [['rt', [1, 0, 0]], ['lf', [-1, 0, 0]], ['bk', [0, 1, 0]], ['ft', [0, -1, 0]]]) {
    const l = left(n);
    const at = (a, b) => V(n[0] + l[0] * a, n[1] + l[1] * a, b);  // a: +1 = left edge, b: +1 = top
    faces.push([side, [at(1, -1), at(-1, -1), at(-1, 1), at(1, 1)]]);
  }
  // corners in order: uv (0,0), (1,0), (1,1), (0,1)
  faces.push(['up', [V(-1, 1, 1), V(1, 1, 1), V(1, -1, 1), V(-1, -1, 1)]]);
  faces.push(['dn', [V(-1, -1, -1), V(1, -1, -1), V(1, 1, -1), V(-1, 1, -1)]]);
  const group = new THREE.Group();
  const loader = new THREE.TextureLoader();
  for (const [side, c] of faces) {
    const geo = new THREE.BufferGeometry();
    geo.setAttribute('position', new THREE.Float32BufferAttribute(c.flat(), 3));
    geo.setAttribute('uv', new THREE.Float32BufferAttribute([0, 0, 1, 0, 1, 1, 0, 1], 2));
    geo.setIndex([0, 1, 2, 0, 2, 3]);
    const mat = new THREE.MeshBasicMaterial({ side: THREE.DoubleSide, depthWrite: false, depthTest: false, fog: false, color: 0x2a3b55 });
    if (have.has(side)) {
      loader.load(`maps/${name}/sky/${side}.jpg`, (tx) => {
        tx.colorSpace = THREE.SRGBColorSpace; tx.wrapS = tx.wrapT = THREE.ClampToEdgeWrapping;
        mat.map = tx; mat.color.set(0xffffff); mat.needsUpdate = true;
      });
    } else mat.color.set(side === 'dn' ? 0x2a2a2a : 0x6f8fb5);
    const mesh = new THREE.Mesh(geo, mat);
    mesh.renderOrder = -10; mesh.frustumCulled = false;
    group.add(mesh);
  }
  group.onBeforeRender = () => {};
  scene.add(group);
  // keep the sky centred on the camera
  scene.onBeforeRender = (r, sc, cam) => group.position.copy(cam.position);
  return group;
}

export function dir(pitch, yaw) {
  const p = THREE.MathUtils.degToRad(pitch), y = THREE.MathUtils.degToRad(yaw);
  return toThree(Math.cos(p) * Math.cos(y), Math.cos(p) * Math.sin(y), -Math.sin(p));
}
// model 't' is the Terrorist (leet), anything else the Counter-Terrorist (gign)
export async function ensureTModel() { if (!window.KT_GHOST_T) await loadScript('maps/ghost_t.js'); }
export function buildGhost(tint, model) {
  const group = new THREE.Group();
  const meshes = [];
  const loader = new THREE.TextureLoader();
  for (const m of (model === 't' && window.KT_GHOST_T) || window.KT_GHOST) {
    const geo = new THREE.BufferGeometry();
    const first = m.poses.idle[0];
    const pos = new THREE.Float32BufferAttribute(first.slice(), 3);
    pos.setUsage(THREE.DynamicDrawUsage);
    geo.setAttribute('position', pos);
    geo.setAttribute('uv', new THREE.Float32BufferAttribute(m.uv, 2));
    geo.setIndex(m.idx);
    const mat = new THREE.MeshBasicMaterial({ side: THREE.DoubleSide, transparent: true, opacity: 0.92, color: tint == null ? 0xd8f6ff : tint });
    ghostTex(loader, m.tex).then((tx) => { mat.map = tx; mat.needsUpdate = true; });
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

