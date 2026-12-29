// Demos: everything played on the CS:GO server, recorded with GOTV (api/src/cast.js). Watch starts CS:GO and plays it there.
/* global hns, view, esc, avatar, cleanError, mapImg, game */
let dmToken = 0, dmPick = '';
const dmGame = () => dmPick || (game === 'cs16' ? 'cs16' : 'csgo');
const DM_APP = '4465480';                 // CS:GO on Steam (since March 2026 a game of its own)
const dmUrl = (id) => `https://kaytos.xyz/api/csgo/cast/${id}`;
const dmCmd = (d, min) => `playcast "${dmUrl(d.id)}"${min ? ` f${d.first + Math.round(min * 60 / d.step)}` : ''}`;
const dmSteam = (d, min) => `steam://rungame/${DM_APP}/76561202255233023/+${encodeURIComponent(dmCmd(d, min)).replace(/%2F/g, '/').replace(/%3A/g, ':')}`;
const dmLen = (s) => (s >= 3600 ? `${Math.floor(s / 3600)} h ${Math.round(s % 3600 / 60)} min` : s >= 60 ? `${Math.round(s / 60)} min` : `${s} s`);
const dmMap = (m) => String(m).replace(/^(hns|queue|kaytos)_/, '').replace(/[-_]/g, ' ').replace(/\b\w/g, (c) => c.toUpperCase());
const dmDay = (t) => new Date(t).toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' });
const dmTime = (t) => new Date(t).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });

function dmCard(d) {
  const mins = Math.floor(d.secs / 60), steps = [];
  for (let m = 0; m < mins; m += mins > 40 ? 5 : mins > 15 ? 2 : 1) steps.push(m);
  return `<article class="card dm-card" data-dm="${d.id}">
    <div class="dm-pic" style="background-image:url(${esc(mapImg(d.map))})"><span>${d.live ? 'Being played' : dmLen(d.secs)}</span></div>
    <div class="dm-main">
      <h3>${d.kind === 'mix' ? 'Mix' : 'Free play'} on ${esc(dmMap(d.map))}</h3>
      <p>${dmTime(d.started)}${d.result ? ` · ${esc(d.result)}` : ''}</p>
      <div class="dm-who">${d.players.slice(0, 10).map((p) => `<a href="#/player/${encodeURIComponent(p.id)}" title="${esc(p.name)}">${avatar(p.name, 'sm', p.avatar)}<span>${esc(p.name)}</span></a>`).join('') || '<span class="muted">No names saved</span>'}</div>
    </div>
    ${d.live ? '<p class="dm-live">It opens here a moment after the end.</p>' : `<div class="dm-do">
      ${steps.length > 1 ? `<label>Start at <select data-from>${steps.map((m) => `<option value="${m}">${m} min</option>`).join('')}</select></label>` : ''}
      <button type="button" class="btn primary" data-watch>Watch in CS:GO</button>
      <button type="button" class="btn ghost" data-copy>Copy command</button>
      <a class="btn ghost" href="${dmUrl(d.id)}/dem" download>Download ${d.mb} MB</a>
    </div>`}
  </article>`;
}

// CS 1.6: recorded with HLTV by a server of its own (web/files/kaytos_hltv.py, api/src/demo16.js), to download
const dmSwitch = () => `<div class="seg dm-seg" role="group" aria-label="Which game">${[['csgo', 'CS:GO'], ['cs16', 'CS 1.6']].map(([k, l]) => `<button type="button" data-dg="${k}" class="${dmGame() === k ? 'on' : ''}" aria-pressed="${dmGame() === k}">${l}</button>`).join('')}</div>`;
const dmHook = () => view.querySelector('[data-dg]').parentNode.addEventListener('click', (e) => { const b = e.target.closest('[data-dg]'); if (b && b.dataset.dg !== dmGame()) { dmPick = b.dataset.dg; screenDemos(); } });
async function screenDemos16(me) {
  view.innerHTML = `<div class="lvx-head"><h1>Demos</h1><p class="lvx-sub">Matches on the CS 1.6 Intruder server. Download one and watch it in your own CS 1.6.</p></div>${dmSwitch()}
    <div id="dm-list"><p class="muted">Loading…</p></div>
    <details class="card dm-help" open><summary>How to watch</summary><ol><li>Put the file into the folder <b>cstrike</b> of your CS 1.6.</li><li>Start CS 1.6, open the console and type <b>viewdemo</b> and the name of the file.</li><li>You need the map: join the server once if you have never played on it.</li></ol></details>`;
  dmHook();
  const box = document.getElementById('dm-list'), alive = () => me === dmToken && box.isConnected;
  try {
    const r = await fetch((location.protocol === 'https:' ? '' : 'https://kaytos.xyz') + '/api/demo16'), d = await r.json();
    if (!r.ok) throw new Error(d.error || 'Could not load the demos.');
    if (!alive()) return;
    let day = '';
    box.innerHTML = (d.recording.length ? `<p class="dm-live">Recording now: ${d.recording.map(esc).join(', ')}</p>` : '') + (d.demos.map((x) => { const t = dmDay(x.started), h = t === day ? '' : `<h2 class="dm-day">${t}</h2>`; day = t; return `${h}<article class="card dm-card">
      <div class="dm-pic" style="background-image:url(${esc(mapImg(x.map))})"><span>${dmLen(x.secs)}</span></div>
      <div class="dm-main"><h3>${esc(dmMap(x.map))}</h3><p>${dmTime(x.started)} · ${esc(x.server)}</p><div class="dm-who">${x.players.slice(0, 12).map((n) => `<span>${esc(n)}</span>`).join('')}</div></div>
      <div class="dm-do"><a class="btn primary" href="https://kaytos.xyz/api/demo16/${esc(x.id)}/dem" download>Download ${x.mb} MB</a></div></article>`; }).join('') || `<div class="card empty">${d.on ? 'Nothing recorded yet. It starts by itself when two or more play on the Intruder server.' : 'The recorder for CS 1.6 is not running yet.'}</div>`);
  } catch (err) { if (alive()) box.innerHTML = `<div class="card empty">${esc(cleanError(err))}</div>`; }
}

async function screenDemos() {
  const me = ++dmToken;
  if (dmGame() === 'cs16') return screenDemos16(me);
  view.innerHTML = `<div class="lvx-head"><h1>Demos</h1><p class="lvx-sub">Everything played on the CS:GO server is recorded. Press Watch and your own CS:GO opens and plays it.</p></div>${dmSwitch()}
    <div class="seg dm-seg dm-kind" role="group" aria-label="Which demos"><button type="button" class="on" data-kind="">All</button><button type="button" data-kind="mix">Mixes</button></div>
    <div id="dm-list"><p class="muted">Loading…</p></div>
    <details class="card dm-help"><summary>It does not start?</summary>
      <ol><li>Start CS:GO yourself and open the console (the key under Esc; it can be turned on in the game settings).</li><li>Press <b>Copy command</b> here and paste it into the console.</li>
      <li>You need the map: join the server once if you have never played on it.</li></ol>
      <p>With the downloaded file you can also rewind and use slow motion: put it into the folder <b>csgo</b> of the game, type <b>playdemo</b> and its name in the console, then press Shift+F2.</p></details>`;
  const box = document.getElementById('dm-list');
  let demos = [], kind = '';
  const paint = () => {
    const list = demos.filter((d) => !kind || d.kind === kind);
    let day = '';
    box.innerHTML = list.map((d) => { const x = dmDay(d.started), h = x === day ? '' : `<h2 class="dm-day">${x}</h2>`; day = x; return h + dmCard(d); }).join('')
      || `<div class="card empty">${kind ? 'No mix has been recorded yet.' : 'Nothing recorded yet. It starts by itself when somebody plays on the server.'}</div>`;
  };
  dmHook();
  view.querySelector('.dm-kind').addEventListener('click', (e) => {
    const b = e.target.closest('[data-kind]');
    if (!b) return;
    kind = b.dataset.kind;
    for (const x of view.querySelectorAll('.dm-kind button')) x.classList.toggle('on', x === b);
    paint();
  });
  box.addEventListener('click', async (e) => {
    const card = e.target.closest('[data-dm]'), b = e.target.closest('[data-watch],[data-copy]');
    if (!card || !b) return;
    const d = demos.find((x) => x.id === card.dataset.dm), sel = card.querySelector('[data-from]'), min = sel ? Number(sel.value) : 0;
    if (b.hasAttribute('data-watch')) {
      hns.openExternal(dmSteam(d, min));
      b.textContent = 'Starting CS:GO…';
      setTimeout(() => { if (b.isConnected) b.textContent = 'Watch in CS:GO'; }, 6000);
    } else {
      try { await navigator.clipboard.writeText(dmCmd(d, min)); b.textContent = 'Copied'; } catch { window.prompt('Paste this into the CS:GO console:', dmCmd(d, min)); }
      setTimeout(() => { if (b.isConnected) b.textContent = 'Copy command'; }, 2500);
    }
  });
  try {
    demos = (await hns.account.call('GET', '/csgo/demos')).demos;
    if (me === dmToken && box.isConnected) paint();
  } catch (err) { if (me === dmToken && box.isConnected) box.innerHTML = `<div class="card empty">${esc(cleanError(err))}</div>`; }
}
