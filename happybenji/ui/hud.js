'use strict';
// Happy Benji HUD: the pieces drawn over the game, and the editor that moves them.
// Positions are % of the screen (center of the piece), so a layout fits any resolution.
const HUD_DEFAULT = {
  speed: { x: 50, y: 64, scale: 1, opacity: 1, on: true },
  keys:  { x: 50, y: 85, scale: .85, opacity: 1, on: true },
  sync:  { x: 50, y: 73, scale: 1, opacity: 1, on: true },
  jump:  { x: 87, y: 22, scale: 1, opacity: 1, on: true },
  coach: { x: 50, y: 10, scale: 1, opacity: 1, on: true },
  fps:   { x: 5,  y: 4,  scale: 1, opacity: .8, on: true },
};
const HUD_NAMES = { speed: 'Speed', keys: 'Keys', sync: 'Strafe sync', jump: 'Last jump', coach: 'Coach popups', fps: 'FPS' };

function hudPieceHTML(id) {
  switch (id) {
    case 'speed': return `<div class="h-speed"><b>287</b><i>u/s</i><small>+14</small></div>`;
    case 'keys': return `<div class="h-keys"><span></span><span class="k">W</span><span></span><span class="k on">A</span><span class="k">S</span><span class="k">D</span><span class="k w on">JUMP</span><span class="k w">DUCK</span></div>`;
    case 'sync': return `<div class="h-sync"><div class="h-sync-l"><span>SYNC</span><b>86%</b></div><div class="h-sync-b"><i style="width:86%"></i></div></div>`;
    case 'jump': return `<div class="h-jump"><div class="h-jt">LAST JUMP</div><div><span>Type</span><b>LJ</b></div><div><span>Distance</span><b class="gold">243.6</b></div><div><span>Pre</span><b>248</b></div><div><span>Strafes</span><b>6</b></div><div><span>Sync</span><b class="good">88%</b></div><div class="h-bars"><i style="height:80%"></i><i style="height:92%"></i><i class="w" style="height:64%"></i><i style="height:88%"></i><i style="height:95%"></i><i class="w" style="height:70%"></i></div></div>`;
    case 'coach': return `<div class="h-coach"><div class="h-t bad"><span>SGS</span><div><b>Duck was 2 frames late</b><small>−18 u/s · tap duck the moment you land</small></div></div><div class="h-t good"><span>BHOP</span><div><b>Perfect · 4 in a row</b><small>Keep the rhythm</small></div></div></div>`;
    case 'fps': return `<div class="h-fps">100 <i>fps</i></div>`;
  }
  return '';
}

// Builds a HUD inside `stage` (an element with the game picture). Returns an API.
function createHud(stage, layout, opts = {}) {
  const L = JSON.parse(JSON.stringify(layout || HUD_DEFAULT));
  for (const k in HUD_DEFAULT) L[k] = { ...HUD_DEFAULT[k], ...(L[k] || {}) };
  let edit = !!opts.edit, sel = null;
  const guides = document.createElement('div');
  guides.className = 'h-guides';
  guides.innerHTML = '<i class="gv"></i><i class="gh"></i>';
  stage.append(guides);
  const els = {};
  for (const id in HUD_DEFAULT) {
    const el = document.createElement('div');
    el.className = 'h-piece';
    el.dataset.id = id;
    el.innerHTML = hudPieceHTML(id) + `<span class="h-tag">${HUD_NAMES[id]}</span>`;
    stage.append(el);
    els[id] = el;
    el.addEventListener('pointerdown', (e) => startDrag(e, id));
  }
  function place(id) {
    const p = L[id], el = els[id];
    el.style.left = p.x + '%';
    el.style.top = p.y + '%';
    el.style.transform = `translate(-50%,-50%) scale(${p.scale * stageScale()})`;
    el.style.opacity = p.on ? p.opacity : (edit ? .25 : 0);
    el.classList.toggle('off', !p.on);
    el.classList.toggle('sel', edit && sel === id);
  }
  function stageScale() { return stage.clientWidth / 1280; } // pieces are designed for a 1280-wide screen
  function all() { for (const id in els) place(id); stage.classList.toggle('h-edit', edit); }
  let drag = null;
  function startDrag(e, id) {
    if (!edit) return;
    e.preventDefault();
    select(id);
    const r = stage.getBoundingClientRect();
    drag = { id, r, dx: e.clientX - (r.left + (L[id].x / 100) * r.width), dy: e.clientY - (r.top + (L[id].y / 100) * r.height) };
    els[id].setPointerCapture(e.pointerId);
    els[id].classList.add('drag');
  }
  stage.addEventListener('pointermove', (e) => {
    if (!drag) return;
    const { r, id } = drag;
    let x = ((e.clientX - drag.dx - r.left) / r.width) * 100;
    let y = ((e.clientY - drag.dy - r.top) / r.height) * 100;
    const pr = els[id].getBoundingClientRect();
    const hx = (pr.width / 2 / r.width) * 100, hy = (pr.height / 2 / r.height) * 100;
    x = Math.max(hx, Math.min(100 - hx, x)); y = Math.max(hy, Math.min(100 - hy, y));
    const snapX = Math.abs(x - 50) < 1.2, snapY = Math.abs(y - 50) < 1.8;
    if (snapX) x = 50; if (snapY) y = 50;
    guides.classList.toggle('sx', snapX); guides.classList.toggle('sy', snapY);
    L[id].x = Math.round(x * 10) / 10; L[id].y = Math.round(y * 10) / 10;
    place(id);
    opts.onChange && opts.onChange(L, id);
  });
  const end = () => {
    if (!drag) return;
    els[drag.id].classList.remove('drag');
    guides.className = 'h-guides';
    drag = null;
    opts.onChange && opts.onChange(L, sel, true);
  };
  stage.addEventListener('pointerup', end);
  stage.addEventListener('pointercancel', end);
  stage.addEventListener('pointerdown', (e) => { if (edit && e.target === stage) select(null); });
  function select(id) { sel = id; all(); opts.onSelect && opts.onSelect(id, id ? L[id] : null); }
  new ResizeObserver(all).observe(stage);
  all();
  return {
    layout: L,
    select,
    get selected() { return sel; },
    setEdit(v) { edit = v; if (!v) sel = null; all(); },
    set(id, k, v) { L[id][k] = v; place(id); opts.onChange && opts.onChange(L, id, true); },
    reset() { for (const k in HUD_DEFAULT) L[k] = { ...HUD_DEFAULT[k] }; all(); opts.onChange && opts.onChange(L, sel, true); },
  };
}
