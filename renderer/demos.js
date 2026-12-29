// Demos: everything played on the CS:GO server, recorded with GOTV (api/src/cast.js). Watch starts CS:GO and plays it there.
/* global hns, view, esc, avatar, cleanError, mapImg */
let dmToken = 0;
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

async function screenDemos() {
  const me = ++dmToken;
  view.innerHTML = `<div class="lvx-head"><h1>Demos</h1><p class="lvx-sub">Everything played on the CS:GO server is recorded. Press Watch and your own CS:GO opens and plays it.</p></div>
    <div class="seg dm-seg" role="group" aria-label="Which demos"><button type="button" class="on" data-kind="">All</button><button type="button" data-kind="mix">Mixes</button></div>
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
  view.querySelector('.dm-seg').addEventListener('click', (e) => {
    const b = e.target.closest('[data-kind]');
    if (!b) return;
    kind = b.dataset.kind;
    for (const x of view.querySelectorAll('.dm-seg button')) x.classList.toggle('on', x === b);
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
    demos = (await hns.account.call('GET', '/demos')).demos;
    if (me === dmToken && box.isConnected) paint();
  } catch (err) { if (me === dmToken && box.isConnected) box.innerHTML = `<div class="card empty">${esc(cleanError(err))}</div>`; }
}
