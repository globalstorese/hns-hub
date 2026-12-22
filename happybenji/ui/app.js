'use strict';
const TOKEN = (location.hash.match(/t=([0-9a-f]+)/) || [])[1] || '';
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

async function api(name, body = {}) {
  const r = await fetch('/api/' + name, { method: 'POST', headers: { 'X-HB-Token': TOKEN, 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j.error || 'Something went wrong');
  return j;
}
function toast(text, err) {
  const d = document.createElement('div');
  d.className = 'msg' + (err ? ' err' : '');
  d.textContent = text;
  $('#toasts').append(d);
  setTimeout(() => { d.style.transition = 'opacity .3s'; d.style.opacity = 0; setTimeout(() => d.remove(), 300); }, 3600);
}

let S = null;               // state from the app
let info = {};              // addr -> server info
let tab = 'All';
let selected = null;
let friendHits = [];

/* ---------- navigation ---------- */
$$('.nav').forEach((b) => b.addEventListener('click', () => go(b.dataset.page)));
function go(p) {
  $$('.nav').forEach((b) => b.classList.toggle('on', b.dataset.page === p));
  $$('.page').forEach((s) => s.classList.toggle('on', s.id === 'page-' + p));
  if (p === 'friends') scanFriends();
}

/* ---------- servers ---------- */
function favsInTab() {
  return tab === 'All' ? S.favs : S.favs.filter((f) => f.tab === tab);
}
function renderTabs() {
  const t = $('#tabs');
  const count = (n) => (n === 'All' ? S.favs.length : S.favs.filter((f) => f.tab === n).length);
  t.innerHTML = ['All', ...S.tabs].map((n) =>
    `<button class="tab${n === tab ? ' on' : ''}" role="tab" aria-selected="${n === tab}" data-tab="${esc(n)}">${esc(n)}<span class="n">${count(n)}</span>${n !== 'All' ? `<span class="x" data-del="${esc(n)}" title="Remove tab">×</span>` : ''}</button>`
  ).join('') + '<button class="tab add" id="newTab">+ New tab</button>';
  $$('.tab[data-tab]', t).forEach((b) => b.addEventListener('click', (e) => {
    if (e.target.dataset.del) return removeTab(e.target.dataset.del);
    tab = b.dataset.tab; renderTabs(); renderServers();
  }));
  $('#newTab').addEventListener('click', () => {
    const b = $('#newTab');
    b.innerHTML = '<input id="tabName" placeholder="Tab name" maxlength="20">';
    const i = $('#tabName'); i.focus();
    const done = async () => {
      const n = i.value.trim();
      if (n && !S.tabs.includes(n) && n !== 'All') { S.tabs.push(n); tab = n; await saveFavs(); }
      renderTabs(); renderServers();
    };
    i.addEventListener('keydown', (e) => { if (e.key === 'Enter') done(); if (e.key === 'Escape') renderTabs(); });
    i.addEventListener('blur', done);
  });
}
async function removeTab(n) {
  S.tabs = S.tabs.filter((x) => x !== n);
  S.favs.forEach((f) => { if (f.tab === n) f.tab = ''; });
  if (tab === n) tab = 'All';
  await saveFavs(); renderTabs(); renderServers();
  toast(`Tab "${n}" removed. Its servers are still under All.`);
}
async function saveFavs() {
  const st = await api('saveFavs', { favs: S.favs, tabs: S.tabs });
  S.favs = st.favs; S.tabs = st.tabs;
}
function pingClass(p) { return p < 60 ? 'g' : p < 110 ? 'm' : 'b'; }
function renderServers() {
  const list = $('#serverList');
  const favs = favsInTab();
  if (!favs.length) { list.innerHTML = `<div class="empty" style="color:var(--dim);padding:40px;text-align:center">No servers in this tab yet. Add one at the top, or move one here from another tab.</div>`; return; }
  const sorted = [...favs].sort((a, b) => (info[b.addr]?.players || 0) - (info[a.addr]?.players || 0));
  list.innerHTML = sorted.map((f) => {
    const i = info[f.addr];
    if (!i) return `<div class="skel"></div>`;
    const name = f.name || i.name || f.addr;
    const pct = i.maxPlayers ? Math.round((i.players / i.maxPlayers) * 100) : 0;
    return `<div class="srv${i.online ? '' : ' off'}${selected === f.addr ? ' sel' : ''}" data-addr="${esc(f.addr)}" tabindex="0">
      <span class="dot"></span>
      <div class="sn"><b>${esc(name)}</b><small>${esc(f.addr)}${f.tab ? ' · ' + esc(f.tab) : ''}</small></div>
      <div class="mp">${i.online ? esc(i.map) : 'Offline'}</div>
      <div class="pl"><span><b>${i.online ? i.players : '–'}</b> / ${i.maxPlayers || '–'}</span><div class="bar"><i style="width:${pct}%"></i></div></div>
      <div class="ping ${i.online ? pingClass(i.ping) : ''}">${i.online ? i.ping : ''}</div>
      <button class="join" data-join="${esc(f.addr)}">JOIN</button>
    </div>`;
  }).join('');
  $$('.srv', list).forEach((r) => {
    r.addEventListener('click', (e) => { if (!e.target.dataset.join) select(r.dataset.addr); });
    r.addEventListener('dblclick', () => join(r.dataset.addr));
    r.addEventListener('keydown', (e) => { if (e.key === 'Enter') join(r.dataset.addr); });
  });
  $$('[data-join]', list).forEach((b) => b.addEventListener('click', () => join(b.dataset.join)));
}
async function refresh() {
  if (!S) return;
  const addrs = S.favs.map((f) => f.addr);
  if (!addrs.length) return renderServers();
  try {
    const res = await api('query', { addrs });
    res.forEach((r) => (info[r.addr] = r));
  } catch (e) { /* keep last */ }
  renderServers();
  if (selected) renderDetail();
}
async function select(addr) {
  selected = addr;
  $$('.srv').forEach((r) => r.classList.toggle('sel', r.dataset.addr === addr));
  renderDetail(true);
}
async function renderDetail(load) {
  const d = $('#serverDetail');
  const f = S.favs.find((x) => x.addr === selected);
  if (!f) { d.innerHTML = '<div class="empty">Pick a server to see who is on it.</div>'; return; }
  const i = info[f.addr] || {};
  const head = `<div class="dh">${esc(f.name || i.name || f.addr)}</div>
    <div class="dm">${esc(f.addr)} · ${i.online ? esc(i.map) + ' · ' + i.ping + ' ms' : 'offline'}</div>
    <button class="big" style="width:100%;height:48px;font-size:16px" data-join="${esc(f.addr)}">JOIN SERVER</button>
    <div class="dtools">
      <select id="moveTab" aria-label="Tab"><option value="">No tab</option>${S.tabs.map((t) => `<option${t === f.tab ? ' selected' : ''}>${esc(t)}</option>`).join('')}</select>
      <button class="mini" id="renameSrv">Rename</button>
      <button class="mini danger" id="delSrv">Remove</button>
    </div>`;
  if (load) d.innerHTML = head + '<div class="skel" style="height:120px"></div>';
  let ps = [];
  try { ps = await api('players', { addr: f.addr }); } catch (e) { ps = null; }
  if (selected !== f.addr) return;
  const fr = S.friends.map((x) => x.name.toLowerCase()).filter(Boolean);
  const isF = (n) => fr.some((x) => n.toLowerCase().includes(x));
  const rows = ps === null ? '<div class="empty">Could not get the player list.</div>'
    : !ps.length ? '<div class="empty">Nobody on right now.</div>'
    : ps.sort((a, b) => b.score - a.score).map((p) => `<div class="prow${isF(p.name) ? ' friend' : ''}"><span>${esc(p.name)}</span><span>${Math.floor(p.time / 60)} min</span></div>`).join('');
  d.innerHTML = head + rows;
  $('[data-join]', d).addEventListener('click', () => join(f.addr));
  $('#moveTab').addEventListener('change', async (e) => { f.tab = e.target.value; await saveFavs(); renderTabs(); renderServers(); toast(f.tab ? `Moved to ${f.tab}` : 'Removed from its tab'); });
  $('#renameSrv').addEventListener('click', async () => {
    const n = prompt('Name for this server', f.name || i.name || '');
    if (n === null) return;
    f.name = n.trim(); await saveFavs(); renderServers(); renderDetail();
  });
  $('#delSrv').addEventListener('click', async () => {
    S.favs = S.favs.filter((x) => x.addr !== f.addr); selected = null;
    await saveFavs(); renderTabs(); renderServers(); renderDetail();
    toast('Server removed');
  });
}
async function join(addr) {
  try { await api('launch', { addr }); toast('Starting CS 1.6 and joining ' + addr); }
  catch (e) { toast(e.message, true); }
}
$('#addServer').addEventListener('submit', async (e) => {
  e.preventDefault();
  let a = $('#addAddr').value.trim().replace(/^connect\s+/i, '');
  if (/^[\w.\-]+$/.test(a)) a += ':27015';
  if (!/^[\w.\-]+:\d{1,5}$/.test(a)) return toast('Write it like 134.255.252.60:27017', true);
  if (S.favs.some((f) => f.addr === a)) return toast('That server is already in your list');
  S.favs.push({ addr: a, name: '', tab: tab === 'All' ? '' : tab });
  $('#addAddr').value = '';
  await saveFavs(); renderTabs(); renderServers(); refresh();
  toast('Server added');
});
$('#startGame').addEventListener('click', async () => {
  try { await api('launch', {}); toast('Starting CS 1.6'); } catch (e) { toast(e.message, true); }
});

/* ---------- friends ---------- */
function renderFriends() {
  const el = $('#friendList');
  if (!S.friends.length) { el.innerHTML = '<div class="empty">Add a friend by the name they use in game. Happy Benji looks for them on all your servers.</div>'; $('#friendsCount').hidden = true; return; }
  el.innerHTML = S.friends.map((f, k) => {
    const hits = friendHits.filter((h) => h.friend === f.name);
    const on = hits.length > 0;
    const h = hits[0];
    return `<div class="fc${on ? ' on' : ''}">
      <div class="top"><div class="av">${esc((f.name[0] || '?').toUpperCase())}</div><div><b>${esc(f.name)}</b><div class="st">${on ? 'Playing now' : 'Not on your servers'}</div></div></div>
      <div class="where">${on ? `${esc(h.server || h.addr)} · ${esc(h.map)}${h.as !== f.name ? ` · as ${esc(h.as)}` : ''}` : ''}</div>
      <div class="row">${on ? `<button class="btn" data-join="${esc(h.addr)}">Join</button>` : ''}<button class="btn ghost" data-rm="${k}">Remove</button></div>
    </div>`;
  }).join('');
  const n = new Set(friendHits.map((h) => h.friend)).size;
  $('#friendsCount').hidden = !n; $('#friendsCount').textContent = n;
  $$('[data-join]', el).forEach((b) => b.addEventListener('click', () => join(b.dataset.join)));
  $$('[data-rm]', el).forEach((b) => b.addEventListener('click', async () => {
    S.friends.splice(+b.dataset.rm, 1);
    S = { ...S, ...(await api('saveFriends', { friends: S.friends })) };
    renderFriends();
  }));
}
async function scanFriends() {
  if (!S.friends.length) return renderFriends();
  try { friendHits = await api('friendsOnline'); } catch (e) {}
  renderFriends();
}
$('#addFriend').addEventListener('submit', async (e) => {
  e.preventDefault();
  const n = $('#friendName').value.trim();
  if (!n) return;
  if (S.friends.some((f) => f.name.toLowerCase() === n.toLowerCase())) return toast('Already a friend');
  S.friends.push({ name: n, note: '' });
  S = { ...S, ...(await api('saveFriends', { friends: S.friends })) };
  $('#friendName').value = '';
  renderFriends(); scanFriends();
});

/* ---------- practice ---------- */
const P = { map: '', gravity: 800, air: 100, noclip: true, noclipKey: 'v', hp: 100, checkpoints: true };
const mapImg = (m) => (RD.on && (RD.maps || []).some((x) => x.map === m && x.status === 'ours')) ? `/radarimg/${encodeURIComponent(m)}.png` : /ruin/i.test(m) ? 'img/ruins.jpg' : /brick/i.test(m) ? 'img/brick.jpg' : /floppy|tj_/i.test(m) ? 'img/floppy.jpg' : '';
function renderMaps() {
  const q = $('#mapSearch').value.trim().toLowerCase();
  const maps = S.maps.filter((m) => m.toLowerCase().includes(q));
  const g = $('#mapGrid');
  if (!S.maps.length) { g.innerHTML = '<div style="color:var(--dim)">No maps found in your cstrike folder.</div>'; return; }
  const fav = (m) => (mapImg(m) ? 0 : 1);
  g.innerHTML = maps.sort((a, b) => fav(a) - fav(b) || a.localeCompare(b)).slice(0, 400).map((m) =>
    `<button class="mc${m === P.map ? ' on' : ''}" data-map="${esc(m)}" style="${mapImg(m) ? `--img:url(${mapImg(m)})` : ''}"><span>${esc(m)}</span></button>`).join('');
  $$('.mc', g).forEach((b) => b.addEventListener('click', () => { P.map = b.dataset.map; renderMaps(); hint(); }));
}
function renderSeg() {
  $$('.seg[data-k]').forEach((s) => $$('button', s).forEach((b) => b.classList.toggle('on', String(P[s.dataset.k]) === b.dataset.v)));
  $('#noclipKey').value = P.noclipKey;
}
$$('.seg[data-k]').forEach((s) => s.addEventListener('click', (e) => {
  const b = e.target.closest('button'); if (!b) return;
  const v = b.dataset.v; P[s.dataset.k] = v === 'true' ? true : v === 'false' ? false : +v;
  renderSeg();
}));
$('#noclipKey').addEventListener('input', (e) => (P.noclipKey = e.target.value.trim().toLowerCase()));
$('#mapSearch').addEventListener('input', renderMaps);
function hint() {
  $('#practiceHint').textContent = P.map ? `${P.map} · gravity ${P.gravity} · ${P.air} aa${P.noclip ? ` · noclip on ${P.noclipKey.toUpperCase()}` : ''}` : 'Pick a map';
  $('#startPractice').disabled = !P.map;
}
$('#startPractice').addEventListener('click', async () => {
  try { await api('practice', { opts: P }); toast('Starting your practice server on ' + P.map); }
  catch (e) { toast(e.message, true); }
});

/* ---------- switches (settings) ---------- */
function renderSwitches() {
  $$('.sw[data-set]').forEach((b) => b.setAttribute('aria-checked', !!S.settings[b.dataset.set]));
  $$('.seg[data-set-seg]').forEach((s) => $$('button', s).forEach((b) => b.classList.toggle('on', String(S.settings[s.dataset.setSeg]) === b.dataset.v)));
}
async function saveSettings(msg) {
  try {
    const st = await api('saveSettings', { settings: S.settings });
    S.settings = st.settings; S.reloadKey = st.reloadKey; renderSwitches();
    if (msg) toast(msg);
  } catch (e) { toast(e.message, true); }
}
$$('.sw[data-set]').forEach((b) => b.addEventListener('click', () => {
  S.settings[b.dataset.set] = !S.settings[b.dataset.set]; renderSwitches(); saveSettings(); if (b.dataset.set.startsWith('cross')) drawCross();
}));
$$('.seg[data-set-seg]').forEach((s) => s.addEventListener('click', (e) => {
  const b = e.target.closest('button'); if (!b) return;
  S.settings[s.dataset.setSeg] = +b.dataset.v; renderSwitches(); saveSettings();
}));
$('#saveSmooth').addEventListener('click', () => {
  const n = (id) => parseInt($(id).value, 10) || 0;
  Object.assign(S.settings, { width: n('#resW'), height: n('#resH'), refresh: n('#refresh'), extraArgs: $('#extraArgs').value.trim() });
  saveSettings('Saved. Used the next time you start CS.');
});

/* ---------- FPS test ---------- */
let fpsPoll = null, lastFps = null;
function cls(v, good, mid) { return v >= good ? 'good' : v >= mid ? 'mid' : 'bad'; }
function showFps(r, label) {
  const prev = lastFps;
  const diff = (k, d = 0) => prev ? ` <small>${r[k] - prev[k] >= 0 ? '+' : ''}${(r[k] - prev[k]).toFixed(d)} vs last</small>` : '';
  $('#fpsRes').innerHTML = `<div class="stats">
    <div class="st ${cls(r.avg, 98, 90)}"><span>Average</span><b>${r.avg.toFixed(1)}</b><small>fps</small></div>
    <div class="st ${cls(r.low1, 90, 70)}"><span>1% low</span><b>${r.low1.toFixed(0)}</b><small>fps</small></div>
    <div class="st ${cls(r.steady, 97, 90)}"><span>Steady frames</span><b>${r.steady.toFixed(0)}%</b><small>within 1 ms</small></div>
    <div class="st ${r.stutters <= 2 ? 'good' : r.stutters <= 20 ? 'mid' : 'bad'}"><span>Stutters</span><b>${r.stutters}</b><small>frames over ${(r.medianMs * 2).toFixed(0)} ms</small></div>
    <div class="st ${r.worstMs < 15 ? 'good' : r.worstMs < 30 ? 'mid' : 'bad'}"><span>Worst frame</span><b>${r.worstMs.toFixed(1)}</b><small>ms</small></div>
  </div>
  <div class="verdict">${esc(r.verdict)} <small>${esc(label)} · ${esc(r.map)} · ${r.frames} frames${diff('steady')}</small></div>`;
  lastFps = r;
}
$('#fpsRun').addEventListener('click', async () => {
  const m = $('#fpsMap').value;
  try { await api('fpsTest', { map: m }); } catch (e) { return toast(e.message, true); }
  $('#fpsRes').innerHTML = '<div class="running"><i></i>CS is starting. After the map loads, run and jump for 10 seconds. The result shows here.</div>';
  clearInterval(fpsPoll);
  const t0 = Date.now();
  fpsPoll = setInterval(async () => {
    try {
      const r = await api('fpsResult', { file: '' });
      if (!r.pending) { clearInterval(fpsPoll); showFps(r, 'FPS test'); toast('FPS test done'); loadDemos(); }
    } catch (e) { clearInterval(fpsPoll); toast(e.message, true); }
    if (Date.now() - t0 > 5 * 60 * 1000) { clearInterval(fpsPoll); $('#fpsRes').innerHTML = '<div class="empty">No test result came back. If CS was closed early, run it again.</div>'; }
  }, 2500);
});
async function loadDemos() {
  const ds = await api('demos');
  $('#demoPick').innerHTML = ds.length ? ds.map((d) => `<option value="${esc(d.name)}">${esc(d.name)} · ${new Date(d.when).toLocaleDateString()}</option>`).join('') : '<option value="">No demos in your cstrike folder</option>';
}
$('#demoCheck').addEventListener('click', async () => {
  const f = $('#demoPick').value; if (!f) return;
  try { showFps(await api('fpsResult', { file: f }), f); } catch (e) { toast(e.message, true); }
});

/* ---------- radar maps ---------- */
let RD = { on: true, maps: [] }, radarBusy = false;
function renderRadar() {
  $('#radarOn').setAttribute('aria-checked', RD.on);
  const st = S.settings.radarStyle || '';
  $$('#radarStyle button').forEach((b) => b.classList.toggle('on', b.dataset.v === st));
  $('#radarDesc').innerHTML = st === 'clean'
    ? 'Every map drawn from above and coloured by height: <b class="lo">dark = street level</b>, <b class="mid">teal and green = boxes and low roofs</b>, <b class="hi">yellow and orange = the highest roofs</b>. Your radar and the overview use it, so the dots match where people really are.'
    : 'Every map drawn from above with its real textures and the map\'s own lighting, like flying over it, with walls lightly outlined. Your radar and the overview use it, so the dots match where people really are.';
  const ms = RD.maps || [];
  const ours = ms.filter((m) => m.status === 'ours').length;
  $('#radarCount').textContent = RD.on ? (ms.length ? `${ours} maps with a clean radar` : 'Drawing your maps…') : 'Off: servers\' own overviews are used';
  const v = Date.now();
  $('#radarGrid').innerHTML = RD.on ? ms.filter((m) => m.status !== 'valve').map((m) => `<div class="rc">
    ${m.status === 'ours' ? `<img src="/radarimg/${esc(m.map)}.png?v=${v}" alt="Top-down layout of ${esc(m.map)}" loading="lazy">` : `<div class="ph2">${esc(m.note || 'Could not draw this map')}</div>`}
    <div class="b"><b>${esc(m.map)}</b><span class="${m.status === 'ours' ? 'ok' : 'bad'}">${m.status === 'ours' ? 'Ready' : 'Failed'}</span></div></div>`).join('') : '';
}
async function loadRadar() { try { RD = await api('radar'); } catch (e) {} renderRadar(); renderMaps(); }
async function setRadar(on, force) {
  if (radarBusy) return; radarBusy = true;
  RD.on = on; renderRadar();
  if (on) $('#radarCount').textContent = 'Drawing your maps…';
  try { RD = await api('radarSet', { on, force: !!force }); toast(on ? 'Radar maps ready. They show the next time a map loads.' : 'Servers\' own overviews are back'); }
  catch (e) { toast(e.message, true); }
  radarBusy = false; renderRadar(); renderMaps();
}
$('#radarOn').addEventListener('click', () => setRadar(!RD.on));
$('#radarRedo').addEventListener('click', () => setRadar(true, true));
$('#radarStyle').addEventListener('click', async (e) => {
  const b = e.target.closest('button'); if (!b || radarBusy) return;
  S.settings.radarStyle = b.dataset.v; await saveSettings(); renderRadar(); setRadar(true, true);
});

/* ---------- crosshair ---------- */
const XSW = [['Classic green', 50, 250, 50], ['Cyan', 0, 255, 255], ['Ocean', 30, 155, 255], ['Yellow', 255, 255, 0], ['Pink', 255, 60, 200], ['Red', 255, 40, 40], ['White', 255, 255, 255], ['Lime', 170, 255, 0]];
let xMode = 'still', xImg = new Image();
xImg.src = 'img/game.jpg';
const hex = (r, g, b) => '#' + [r, g, b].map((v) => v.toString(16).padStart(2, '0')).join('');
function drawCross() {
  const cv = $('#xCanvas'); if (!cv || !S) return;
  const W = cv.clientWidth, H = cv.clientHeight; if (!W) return;
  cv.width = W * devicePixelRatio; cv.height = H * devicePixelRatio;
  const g = cv.getContext('2d'); g.setTransform(devicePixelRatio, 0, 0, devicePixelRatio, 0, 0); g.imageSmoothingEnabled = xMode !== 'zoom';
  const z = xMode === 'zoom' ? 8 : 2.5;
  // the picture is a 1920-wide screen; show the middle of it
  const screenW = 1920, scale = W / (screenW / z);
  if (xImg.complete) { const sw = xImg.width / z, sh = xImg.height / z; g.drawImage(xImg, (xImg.width - sw) / 2, (xImg.height - sh) / 2, sw, sh, 0, 0, W, H); }
  const st = S.settings;
  let size = st.crossSize; if (size === 'auto') size = 'large';
  const base = { small: 1024, medium: 800, large: 640 }[size] || 640;
  const k = screenW / base; // CS scales the crosshair with the screen
  const moving = xMode === 'move' && st.crossMove;
  const gap = (moving ? 13 : 4) * k, len = (moving ? 7 : 5) * k;
  const cx = W / 2, cy = H / 2, t = Math.max(1, scale) * 1;
  g.globalCompositeOperation = st.crossSee ? 'lighter' : 'source-over';
  g.fillStyle = `rgba(${st.crossR},${st.crossG},${st.crossB},${st.crossSee ? 0.85 : 1})`;
  const s = (v) => v * scale;
  g.fillRect(cx - s(gap) - s(len), cy - t / 2, s(len), t);
  g.fillRect(cx + s(gap), cy - t / 2, s(len), t);
  g.fillRect(cx - t / 2, cy - s(gap) - s(len), t, s(len));
  g.fillRect(cx - t / 2, cy + s(gap), t, s(len));
  g.globalCompositeOperation = 'source-over';
  $('#xTag').textContent = { still: 'Standing still', move: st.crossMove ? 'Running' : 'Running (stays the same)', zoom: 'Close up' }[xMode];
}
function renderCross() {
  const st = S.settings;
  $('#xSw').innerHTML = XSW.map(([n, r, g, b]) => `<button class="swatch${st.crossR === r && st.crossG === g && st.crossB === b ? ' on' : ''}" style="background:rgb(${r},${g},${b})" data-c="${r},${g},${b}" title="${n}" aria-label="${n}"></button>`).join('');
  $$('.swatch').forEach((b) => b.addEventListener('click', () => { const [r, g, bl] = b.dataset.c.split(',').map(Number); setCross({ crossR: r, crossG: g, crossB: bl }); }));
  $('#xPick').value = hex(st.crossR, st.crossG, st.crossB);
  $('#xR').value = st.crossR; $('#xG').value = st.crossG; $('#xB').value = st.crossB;
  $$('#xSize button').forEach((b) => b.classList.toggle('on', b.dataset.v === st.crossSize));
  const key = S.reloadKey;
  $('#xKey').innerHTML = key ? `Press <b>${esc(key)}</b> in game to load your changes right away. Without it, they're used the next time CS starts from Happy Benji.` : 'Your changes are used the next time CS starts from Happy Benji.';
  drawCross();
}
let xSave = null;
function setCross(p) {
  Object.assign(S.settings, p, { crossOn: true });
  renderCross(); renderSwitches();
  clearTimeout(xSave); xSave = setTimeout(() => saveSettings(), 250);
}
$('#xPick').addEventListener('input', (e) => { const v = e.target.value; setCross({ crossR: parseInt(v.slice(1, 3), 16), crossG: parseInt(v.slice(3, 5), 16), crossB: parseInt(v.slice(5, 7), 16) }); });
['#xR', '#xG', '#xB'].forEach((id, i) => $(id).addEventListener('change', (e) => { const v = Math.max(0, Math.min(255, parseInt(e.target.value, 10) || 0)); setCross({ ['crossR crossG crossB'.split(' ')[i]]: v }); }));
$('#xSize').addEventListener('click', (e) => { const b = e.target.closest('button'); if (b) setCross({ crossSize: b.dataset.v }); });
$('#xMode').addEventListener('click', (e) => { const b = e.target.closest('button'); if (!b) return; xMode = b.dataset.v; $$('#xMode button').forEach((x) => x.classList.toggle('on', x === b)); drawCross(); });
xImg.onload = drawCross;
new ResizeObserver(drawCross).observe($('#xPrev'));

/* ---------- updates ---------- */
let UPD = null;
async function checkUpdate(quiet) {
  try {
    UPD = await api('updateCheck');
    $('#updPill').hidden = !UPD.available;
    $('#updState').textContent = UPD.available ? `Version ${UPD.latest} is ready` : `You have the newest (${UPD.current})`;
    $('#updBtn').textContent = UPD.available ? `Update to ${UPD.latest}` : 'Check for update';
    if (UPD.available && quiet) toast(`Happy Benji ${UPD.latest} is out. Update it in Settings.`);
  } catch (e) { if (!quiet) toast(e.message, true); $('#updState').textContent = 'Could not check right now'; }
}
$('#updBtn').addEventListener('click', async () => {
  if (!UPD || !UPD.available) return checkUpdate(false);
  $('#updBtn').disabled = true; $('#updBtn').textContent = 'Updating…';
  try { await api('updateInstall'); $('#updState').textContent = 'Restarting Happy Benji…'; }
  catch (e) { toast(e.message, true); $('#updBtn').disabled = false; checkUpdate(false); }
});

/* ---------- skins ---------- */
let SK = null;
async function loadSkins() {
  try { SK = await api('skins'); } catch (e) { $('#skinGroups').innerHTML = `<div class="empty" style="color:var(--dim)">${esc(e.message)}</div>`; return; }
  renderSkins();
}
function renderSkins() {
  const cur = S.settings.skin || '';
  const curSet = SK.sets.find((s) => s.key === cur);
  $('#skinInUse').innerHTML = `<span>In use</span>${esc(curSet ? curSet.name : 'Original')}`;
  const card = (s) => `<div class="sk${s.key === cur ? ' on' : ''}" data-key="${esc(s.key)}">
      ${s.key ? `<div class="im" style="background-image:url('/skinimg/${esc(s.key)}.jpg')"></div>` : '<div class="im orig">YOUR ORIGINAL MODELS</div>'}
      ${s.key && !s.downloaded ? '<span class="dl">1 MB</span>' : ''}
      <div class="bot"><b>${esc(s.name)}</b><button class="use">${s.key === cur ? 'IN USE' : 'USE'}</button></div></div>`;
  const groups = [['Your favourites', 'fav'], ['Your sets', 'yours'], ['All sets', 'all']];
  $('#skinGroups').innerHTML = groups.map(([t, g]) => {
    const list = SK.sets.filter((s) => s.group === g);
    if (g === 'fav') list.unshift({ key: '', name: 'Original', downloaded: true });
    return list.length ? `<div class="sgh">${t}</div><div class="skins">${list.map(card).join('')}</div>` : '';
  }).join('');
  $$('.sk').forEach((c) => c.querySelector('.use').addEventListener('click', () => useSkin(c)));
}
async function useSkin(c) {
  const key = c.dataset.key;
  c.classList.add('busy'); c.querySelector('.use').textContent = key && !SK.sets.find((s) => s.key === key).downloaded ? 'GETTING…' : 'SWAPPING…';
  try {
    const r = await api('useSkin', { key });
    S.settings.skin = key;
    const set = SK.sets.find((s) => s.key === key); if (set) set.downloaded = true;
    renderSkins();
    toast(`${set ? set.name : 'Original'} is ready.` + (r.running ? ' It shows after the next map change, or type retry in the console.' : ''));
  } catch (e) { c.classList.remove('busy'); renderSkins(); toast(e.message, true); }
}

/* ---------- viewmodel ---------- */
const V = { dist: 0, height: 0, side: 0 };
function renderVM() {
  [['dist', '#sDist', '#vDist'], ['height', '#sHeight', '#vHeight'], ['side', '#sSide', '#vSide']].forEach(([k, s, v]) => {
    const el = $(s); el.value = V[k];
    el.style.setProperty('--p', ((V[k] - el.min) / (el.max - el.min)) * 100 + '%');
    $(v).textContent = (V[k] > 0 ? '+' : '') + V[k];
  });
  const img = V.dist <= -2 ? 'vm_close' : V.dist >= 3 ? 'vm_far' : 'vm_mid';
  const im = $('#vmImg');
  if (!im.src.endsWith(img + '.jpg')) { im.style.opacity = 0; setTimeout(() => { im.src = 'img/' + img + '.jpg'; im.style.opacity = 1; }, 140); }
  $('#vmCap').textContent = V.dist <= -2 ? 'Closer' : V.dist >= 3 ? 'Further away' : 'Normal';
}
[['dist', '#sDist'], ['height', '#sHeight'], ['side', '#sSide']].forEach(([k, s]) => $(s).addEventListener('input', (e) => { V[k] = +e.target.value; renderVM(); }));
$('#vmApply').addEventListener('click', async () => {
  try { const r = await api('viewmodel', V); toast(`Done: hands moved in ${r.files} weapon models`); }
  catch (e) { toast(e.message, true); }
});
$('#vmReset').addEventListener('click', async () => {
  try { const r = await api('viewmodelReset'); V.dist = V.height = V.side = 0; renderVM(); toast(`Original hands back in ${r.files} models`); }
  catch (e) { toast(e.message, true); }
});

/* ---------- HUD editor ---------- */
let hud = null, hudDirty = false;
function rangeFill(el) { el.style.setProperty('--p', ((el.value - el.min) / (el.max - el.min)) * 100 + '%'); }
function renderHudList() {
  $('#hudList').innerHTML = Object.keys(HUD_NAMES).map((id) =>
    `<div class="hud-item${hud.selected === id ? ' sel' : ''}" data-id="${id}"><span>${HUD_NAMES[id]}</span><button class="sw" role="switch" aria-label="Show ${HUD_NAMES[id]}" aria-checked="${hud.layout[id].on}"></button></div>`).join('');
  $$('.hud-item').forEach((it) => {
    it.addEventListener('click', (e) => {
      const id = it.dataset.id;
      if (e.target.closest('.sw')) { hud.set(id, 'on', !hud.layout[id].on); renderHudList(); return; }
      hud.select(id);
    });
  });
  const id = hud.selected, p = id && hud.layout[id];
  $('#hudProps').hidden = !p;
  if (p) {
    $('#hpScale').value = p.scale; $('#hpOp').value = p.opacity;
    $('#hpScaleV').textContent = Math.round(p.scale * 100) + '%'; $('#hpOpV').textContent = Math.round(p.opacity * 100) + '%';
    rangeFill($('#hpScale')); rangeFill($('#hpOp'));
  }
}
function initHud() {
  hud = createHud($('#hudStage'), S.settings.hudLayout, {
    edit: true,
    onSelect: () => renderHudList(),
    onChange: (L, id, done) => { hudDirty = true; if (done) renderHudList(); },
  });
  renderHudList();
  $('#hpScale').addEventListener('input', (e) => { hud.set(hud.selected, 'scale', +e.target.value); renderHudList(); });
  $('#hpOp').addEventListener('input', (e) => { hud.set(hud.selected, 'opacity', +e.target.value); renderHudList(); });
  $('#hudMode').addEventListener('click', (e) => {
    const b = e.target.closest('button'); if (!b) return;
    $$('#hudMode button').forEach((x) => x.classList.toggle('on', x === b));
    hud.setEdit(b.dataset.v === 'edit'); renderHudList();
  });
  $('#hudSave').addEventListener('click', async () => { S.settings.hudLayout = hud.layout; await saveSettings('HUD layout saved'); hudDirty = false; });
  $('#hudReset').addEventListener('click', () => { hud.reset(); renderHudList(); toast('Back to the default layout. Press Save to keep it.'); });
}

/* ---------- settings ---------- */
$$('[data-open]').forEach((b) => b.addEventListener('click', () => api('open', { what: b.dataset.open })));

/* ---------- start ---------- */
async function boot() {
  S = await api('state');
  Object.assign(P, S.practice || {});
  if (P.map && !S.maps.includes(P.map)) P.map = '';
  V.dist = S.settings.vmDist; V.height = S.settings.vmHeight; V.side = S.settings.vmSide;
  $('#resW').value = S.settings.width || ''; $('#resH').value = S.settings.height || '';
  $('#refresh').value = S.settings.refresh || ''; $('#extraArgs').value = S.settings.extraArgs || '';
  $('#hlPath').textContent = S.hl; $('#gameFound').textContent = S.gameFound ? 'Yes' : 'No — put happybenji.exe next to hl.exe';
  $('#version').textContent = S.version;
  $$('.opt.plug').forEach((o) => (o.style.opacity = S.pluginReady ? 1 : 0.55));
  renderTabs(); renderServers(); renderFriends(); renderMaps(); renderSeg(); hint(); renderSwitches(); renderVM();
  initHud();
  loadSkins();
  loadRadar(); setInterval(loadRadar, 20000);
  renderCross();
  checkUpdate(true); setInterval(() => checkUpdate(true), 3 * 60 * 60 * 1000);
  const fm = $('#fpsMap');
  fm.innerHTML = S.maps.map((m) => `<option${m === (P.map || 'de_dust2') ? ' selected' : ''}>${esc(m)}</option>`).join('');
  loadDemos();
  if (S.boostNote) { $('#boostNote').hidden = false; $('#boostNote').textContent = S.boostNote; }
  if (!S.gameFound) toast('CS 1.6 was not found. Put happybenji.exe in your Half-Life folder, next to hl.exe.', true);
  refresh(); scanFriends();
  setInterval(refresh, 15000);
  setInterval(scanFriends, 45000);
}
boot().catch((e) => toast(e.message, true));
document.addEventListener('contextmenu', (e) => { if (!e.target.closest('input')) e.preventDefault(); });
