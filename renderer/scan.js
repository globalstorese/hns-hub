// Scan: download KAYTOS Scan, and who has been scanned with what result (api/src/scan.js).
/* global hns, view, esc, avatar, cleanError */
let scToken = 0;
const scCall = (m, path, b) => hns.account.call(m, path, b);
const scNum = (n) => Number(n || 0).toLocaleString('en-US');
const scWhen = (t) => new Date(t * 1000).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
const scTag = (r) => `<span class="sc-tag sc-${esc(r.result)}">${esc(r.label)}</span>`;
const scRow = (r) => `<a class="sc-row" href="#/scan/${r.id}">${avatar(r.name, 'sm', r.avatar)}<span class="who"><b>${esc(r.name)}</b><small>${esc(r.game || 'Game closed')}</small></span><time>${scWhen(r.at)}</time>${scTag(r)}</a>`;
const scLoad = '<p class="muted">Loading…</p>';

// the scan and the Checker together: what they say as a whole
function fairText(scan, ck) {
  const s = scan && scan.result, bot = ck && (ck.id === 'bot' || ck.id === 'odd'), good = ck && (ck.id === 'human' || ck.id === 'good');
  if (s === 'cheat') return bot ? 'A cheat was found, and his timing looks like a script too.' : 'A cheat was found on his PC.';
  if (bot && (s === 'clean' || s === 'part')) return 'The scan is clean, but his timing looks like a script. Somebody should watch him play.';
  if (bot) return 'His timing looks like a script. A scan of his PC would tell more.';
  if (s === 'look' || s === 'broken') return good ? 'His timing looks human. An admin should still look at the scan.' : 'An admin should look at the scan.';
  if (good && s) return 'Clean scan, and his timing looks human.';
  if (s) return 'Clean scan. His timing has not been counted enough yet.';
  return good ? 'His timing looks human. His PC has not been scanned.' : 'Nothing is known about him yet.';
}
function fairCard(d, id) {
  const c = d.checker || { id: 'none', label: 'Not enough yet' };
  return `<section class="card sc-fair" aria-label="Fair play"><h2>Fair play</h2><p>${fairText(d.scan, c)}</p>
    <div><span>PC scan</span>${d.scan ? `<time>${scWhen(d.scan.at)}</time><a href="#/scan/${d.scan.id}">${scTag(d.scan)}</a>` : '<b>Not scanned</b>'}</div>
    <div><span>Bhop, gstrafe and stabs</span><a href="#/checker/${encodeURIComponent(id)}"><span class="sc-tag ck-c-${esc(c.id)}">${esc(c.label)}</span></a></div></section>`;
}
async function fairInto(box, id) { try { const d = await scCall('GET', '/scan/player/' + encodeURIComponent(id)); if (box.isConnected) box.innerHTML = fairCard(d, id); } catch { /* the page works without it */ } }

async function scanGet(btn, out) {
  btn.disabled = true;
  try {
    const r = await scCall('POST', '/scan/code');
    const local = location.protocol === 'https:' || location.hostname === '127.0.0.1', a = document.createElement('a');
    a.href = (local ? '' : 'https://kaytos.xyz/') + 'files/KAYTOS_Scan.exe'; a.download = `KAYTOS_Scan_${r.code}.exe`; document.body.append(a); a.click(); a.remove();
    out.hidden = false;
    out.innerHTML = `<p>Your code is <b class="sc-code">${esc(r.code)}</b>. It works once, for ${Math.max(1, Math.round(r.secs / 60))} minutes.</p><ol><li>Start the game and join a server.</li><li>Open the file you just downloaded. The code is already in it.</li><li>Read what it looks at, allow it, and say yes when Windows asks.</li></ol>`;
  } catch (err) { out.hidden = false; out.innerHTML = `<p>${esc(cleanError(err))}</p>`; } finally { btn.disabled = false; }
}

let scView = null;
window.addEventListener('hashchange', () => scStop());
function scStop() { if (scView) { try { scView.destroy(); } catch { /* gone already */ } scView = null; } }
async function screenScan(id) {
  scStop();
  const me = ++scToken, alive = () => me === scToken && document.getElementById('sc-body');
  if (window.friendsMakeRoom) window.friendsMakeRoom(true);
  if (id) return scanOne(id, alive);
  view.innerHTML = `<div class="lvx-head ck-head"><h1>Scan</h1><p class="lvx-sub">A program that searches your whole PC for Counter-Strike cheats. It asks before it looks.</p></div><div id="sc-body" class="sc"><div id="sc-asked"></div>
    <section class="card sc-get"><div><h2>Scan your PC</h2><p>For Windows 10 and 11. A scan takes a few minutes.</p><div id="sc-act">${scLoad}</div><div id="sc-code" class="sc-steps" hidden></div></div>
      <div class="sc-what"><h3>It looks at</h3><ul><li>The game: what is loaded inside it, and if its files are the original</li><li>Every running program and driver, and macros in mouse software</li><li>Programs that ran earlier, also deleted ones, and the Recycle Bin</li><li>Windows' logs, Windows Defender's lists and recent USB sticks</li><li>All files on all disks, also inside programs</li></ul><p class="sc-gap">It also sends a code that recognises this PC if it is scanned with another account, and compares your internet address with the server's.</p><h3>Only if you allow it</h3><p>Visits to known cheat sites and downloads of cheats in your browser history. It is compared on your own PC, and nothing else from it is sent. The admins see if you say no.</p><h3>It never opens or sends</h3><p>Passwords, messages, or what is in your photos and documents.</p></div></section>
    <div class="sc-head"><h2>Scanned players</h2><p id="sc-count" class="muted"></p></div>
    <form class="ck-search" role="search" autocomplete="off"><input id="sc-q" type="search" placeholder="Name or SteamID" aria-label="Search scanned players" maxlength="64"></form>
    <div class="card sc-list" id="sc-list">${scLoad}</div><button class="btn ghost" id="sc-more" hidden>Show more</button>
    <p class="ck-foot">Everyone sees the result. Only the player himself and the KAYTOS admins see the details. No scan can find every cheat, so "Clean" means nothing was found.</p></div>`;
  let acc = null;
  hns.account.status().then((st) => { acc = st && st.account; }).catch(() => {}).then(() => {
    if (!alive()) return; const box = document.getElementById('sc-act'), pc = /Windows/i.test(navigator.userAgent);
    box.innerHTML = acc ? `<button class="btn primary" id="sc-dl">Download KAYTOS Scan</button>${pc ? '' : '<p class="muted">Open this page on your Windows PC to scan it.</p>'}` : '<a class="btn primary" href="#/login">Sign in with Steam to scan</a>';
    const b = document.getElementById('sc-dl'); if (b) b.addEventListener('click', () => scanGet(b, document.getElementById('sc-code')));
  });
  const q = document.getElementById('sc-q'), list = document.getElementById('sc-list'), more = document.getElementById('sc-more'); let page = 0, n = 0, t = 0;
  const load = async (add) => {
    const k = ++n; page = add ? page + 1 : 0;
    try {
      const r = await scCall('GET', `/scan?page=${page}&q=${encodeURIComponent(q.value.trim())}`); if (k !== n || !alive()) return;
      const h = r.scans.map(scRow).join(''); if (add) list.insertAdjacentHTML('beforeend', h); else list.innerHTML = h || `<p class="muted sc-none">${q.value.trim() ? 'Nobody with that name has been scanned.' : 'Nobody has been scanned yet.'}</p>`;
      const ask = document.getElementById('sc-asked');
      ask.innerHTML = `${r.asked ? `<section class="card sc-askme"><b>${esc(r.asked.by || 'An admin')} asked you to scan your PC.</b> Download it below. The result shows up here and on the server.</section>` : ''}${r.waiting && r.waiting.length ? `<section class="card sc-wait"><h2>Asked, not scanned yet</h2>${r.waiting.map((w) => `<p><a href="#/player/${encodeURIComponent(w.steamid)}">${esc(w.name)}</a> <span>asked by ${esc(w.by)}, ${scWhen(w.at)}</span></p>`).join('')}</section>` : ''}`;
      more.hidden = !r.more; document.getElementById('sc-count').textContent = r.count.scans ? `${scNum(r.count.players)} ${r.count.players === 1 ? 'player' : 'players'}, ${scNum(r.count.scans)} ${r.count.scans === 1 ? 'scan' : 'scans'}` : '';
    } catch (err) { if (k === n && alive()) list.innerHTML = `<p class="muted sc-none">${esc(cleanError(err))}</p>`; }
  };
  q.addEventListener('input', () => { clearTimeout(t); t = setTimeout(load, 250, false); }); view.querySelector('.ck-search').addEventListener('submit', (e) => { e.preventDefault(); load(false); }); more.addEventListener('click', () => load(true)); load(false);
}

const SC_PART = { '-1': ['none', 'Not checked'], 0: ['ok', 'Nothing found'], 1: ['look', 'Needs a look'], 2: ['bad', 'Cheat found'] };
// admins decide about a file once, and every scan after that knows it
function scFile(y) {
  if (!y.file) return '';
  const seen = y.others ? ` <a href="#/scan/${y.other}">Also on ${y.others} other ${y.others === 1 ? 'player' : 'players'}</a>` : '';
  if (y.kind) return `<div class="sc-file"><em class="${y.kind}">${y.kind === 'cheat' ? 'Marked as a cheat for everyone' : 'Marked as fine for everyone'}</em><button class="btn ghost" data-f="${y.no}" data-k="">Undo</button>${seen}</div>`;
  return `<div class="sc-file"><button class="btn ghost" data-f="${y.no}" data-k="cheat">This is a cheat</button><button class="btn ghost" data-f="${y.no}" data-k="ok">This is fine</button>${seen}</div>`;
}
function scFind(f) {
  const g = [[2, 'Cheats'], [1, 'Needs a look'], [0, 'Good to know']];
  return g.map(([l, h]) => { const x = f.filter((y) => y.l === l); return x.length ? `<section class="card sc-find l${l}"><h2>${h} <small>${x.length}</small></h2><ul>${x.map((y) => `<li><b>${esc(y.n)}</b>${y.p ? `<code>${esc(y.p)}</code>` : ''}${y.i ? `<span>${esc(y.i)}</span>` : ''}${scFile(y)}</li>`).join('')}</ul></section>` : ''; }).join('') || '<section class="card sc-find"><p>Nothing was found.</p></section>';
}
async function scanOne(id, alive) {
  view.innerHTML = '<div id="sc-body" class="sc"><div class="card loading">Loading the scan…</div></div>';
  let d; try { d = await scCall('GET', '/scan/' + encodeURIComponent(id)); } catch (err) { if (alive()) document.getElementById('sc-body').innerHTML = `<div class="card empty">${esc(cleanError(err))}</div>`; return; }
  const show = () => {
    if (!alive()) return; const s = d.stats;
    document.getElementById('sc-body').innerHTML = `<p class="sc-back"><a href="#/scan">All scans</a></p>
      <section class="card ck-sum sc-sum sc-${esc(d.result)}"><a class="ck-who" href="#/player/${encodeURIComponent(d.steamid)}">${avatar(d.name, true, d.avatar)}<span><b>${esc(d.name)}</b><small>${scWhen(d.at)}${d.game ? ` · ${esc(d.game)}` : ''}</small></span></a>
        <div class="ck-verdict"><strong>${esc(d.label)}</strong><p>${esc(d.text)}${d.checked ? ' An admin has looked at it.' : ''}</p>${d.note ? `<p class="sc-note">${esc(d.note)}</p>` : ''}</div></section>
      <section class="card sc-parts">${d.parts.map((p) => { const [c, t] = SC_PART[p.level]; return `<div class="${c}"><span>${esc(p.label)}</span><b>${t}</b></div>`; }).join('')}</section>
      <p class="muted sc-stats">${scNum(s.files)} files, ${scNum(s.programs)} programs, ${scNum(s.drivers)} drivers and ${scNum(s.modules)} parts of the game${s.game ? `, and ${scNum(s.game)} game files compared with the original,` : ''} in ${d.secs >= 90 ? Math.round(d.secs / 60) + ' minutes' : d.secs + ' seconds'}.</p>
      ${fairCard({ scan: d, checker: d.checker }, d.steamid)}
      ${d.canMark ? `<section class="card sc-mark"><h2>Your decision</h2><p class="muted">This is for this scan only. To make the scanner remember a file, use the buttons at the file below.</p><p class="muted">${d.checked ? `Decided by ${esc(d.markedBy)}. ` : ''}The scan itself said: ${esc(d.auto)}.</p><input id="sc-note" maxlength="300" placeholder="Note everyone can read (optional)" aria-label="Note" value="${esc(d.note || '')}"><div class="sc-btns"><button class="btn ghost" data-m="clean">Clean</button><button class="btn ghost" data-m="look">Needs a look</button><button class="btn danger" data-m="cheat">Cheat found</button><button class="btn ghost" data-m="remove">Delete scan</button></div><p id="sc-err" class="muted" role="status"></p>${d.others.length ? `<h3>Earlier scans</h3><p>${d.others.map((o) => `<a href="#/scan/${o.id}">${scWhen(o.at)}: ${esc(o.label)}</a>`).join('<br>')}</p>` : ''}</section>` : ''}
      ${d.proof ? `<section class="card sc-proof"><h2>Before he was asked</h2><p class="muted">The last ${Math.max(1, Math.round(d.proof.ms / 60000))} minutes on the server, saved when an admin asked for this scan (${scWhen(d.proof.at)}).</p><button class="btn ghost" id="sc-watch">Watch it</button><div id="sc-rep"></div></section>` : ''}
      ${d.findings ? scFind(d.findings) : '<p class="ck-foot">Only the player himself and the KAYTOS admins see the details.</p>'}`;
    const w = document.getElementById('sc-watch');
    if (w) w.addEventListener('click', async () => {
      const box = document.getElementById('sc-rep'); w.disabled = true; box.innerHTML = '<p class="muted">Loading…</p>';
      try { const rep = await scCall('GET', `/scan/${d.id}/proof`); await loadScript('replay.js'); if (!box.isConnected) return; box.innerHTML = ''; scStop(); scView = await window.KTReplay.mountMixReplay(box, rep, { player: rep.suspect, title: true }); w.hidden = true; } catch (err) { box.innerHTML = `<p>${esc(cleanError(err))}</p>`; w.disabled = false; }
    });
    for (const b of view.querySelectorAll('[data-f]')) b.addEventListener('click', async () => {
      b.disabled = true; try { d = await scCall('POST', `/scan/${d.id}/mark`, { file: Number(b.dataset.f), kind: b.dataset.k }); const y = scrollY; show(); scrollTo(0, y); } catch (err) { b.disabled = false; document.getElementById('sc-err').textContent = cleanError(err); }
    });
    for (const b of view.querySelectorAll('[data-m]')) b.addEventListener('click', async () => {
      const m = b.dataset.m; if (m === 'remove' && b.textContent !== 'Really delete?') { b.textContent = 'Really delete?'; return; }
      try { const r = await scCall('POST', `/scan/${d.id}/mark`, m === 'remove' ? { remove: true } : { result: m, note: document.getElementById('sc-note').value }); if (r.removed) { location.hash = '#/scan'; return; } d = r; show(); } catch (err) { document.getElementById('sc-err').textContent = cleanError(err); }
    });
  };
  show();
}
