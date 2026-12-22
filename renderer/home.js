// The KAYTOS Home page: welcome, both servers with their IPs, what's new, and a small chat for everyone.
// The chat refreshes every 4 s and the server cards every 20 s, without redrawing the page (typing is kept).

const HUB_NEWS = [
  { date: '2026-12-22', tag: 'New', title: 'New look + Home', text: 'A fresh design and a chat for everyone.' },
  { date: '2026-12-21', tag: 'Prizes', title: 'Cash Matches', text: 'Prize matches. Make a team or join a scramble.', href: '#/cash' },
  { date: '2026-12-22', tag: 'Live', title: 'Watch mixes live', text: 'Every mix in 3D, 30 s behind.', href: '#/mix-live' }
];

const hub = { chatTimer: 0, srvTimer: 0, lastId: 0, mod: false, me: '', sending: false };

function hubStop() {
  clearInterval(hub.chatTimer);
  clearInterval(hub.srvTimer);
  hub.chatTimer = 0;
  hub.srvTimer = 0;
}

const hubCall = (method, path, body) => hns.account.call(method, path, body);

function hubTime(at) {
  const d = new Date(Number(at) * 1000);
  const today = new Date();
  const hm = d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  return d.toDateString() === today.toDateString() ? hm : d.toLocaleDateString([], { day: 'numeric', month: 'short' }) + ' ' + hm;
}

function hubDate(s) {
  return new Date(s + 'T12:00:00').toLocaleDateString([], { day: 'numeric', month: 'short' });
}

function hubServerCard(kind, addr, live) {
  const tj = kind === 'tj';
  const on = Boolean(live);
  const players = on ? `${esc(live.players)} / ${esc(live.maxPlayers)}` : '–';
  const map = on && live.map ? esc(live.map) : (tj ? 'Trick Jump' : 'Hide and Seek');
  return `
    <div class="hb-srv ${tj ? 'tj' : 'hns'}">
      <div class="hb-srv-top">
        <span class="hb-srv-kind">${tj ? 'TRICK JUMP' : 'HNS · MIX SERVER'}</span>
        <span class="hb-srv-st ${on ? 'on' : ''}"><span class="hb-dot"></span>${on ? 'Online' : 'Not reporting'}</span>
      </div>
      <div class="hb-srv-num">${players}<span>players</span></div>
      <div class="hb-srv-map">${map}</div>
      <div class="hb-ip">
        <code>${addr ? esc(addr) : 'IP shows when the server reports'}</code>
        ${addr ? `<button class="hb-copy" type="button" data-copy="${esc(addr)}" title="Copy IP" aria-label="Copy IP ${esc(addr)}">
          <svg viewBox="0 0 24 24" aria-hidden="true"><rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15V5a1 1 0 0 1 1-1h10"/></svg></button>` : ''}
      </div>
      <div class="hb-srv-btns">
        ${addr ? `<a class="btn primary sm" href="#" data-join="${esc(addr)}">Connect</a>` : ''}
        <a class="btn ghost sm" href="${tj ? '#/tj-home' : '#/play'}">${tj ? 'Tricks' : 'Find a match'}</a>
      </div>
    </div>`;
}

async function hubServers() {
  let info = null, tjd = null;
  try { info = await hns.home(); } catch { /* card shows "not reporting" */ }
  try { tjd = await hns.tj(); lastTj = tjd; } catch { /* same */ }
  const mixAddr = (info && info.serverAddress) || '134.255.252.60:27017';
  const tjLive = tjd && tjd.live;
  const tjAddr = (tjLive && tjLive.address) || '';
  return hubServerCard('hns', mixAddr, info && info.live) + hubServerCard('tj', tjAddr, tjLive);
}

function hubMsg(m) {
  const mine = m.steamid === hub.me;
  return `
    <div class="hb-msg${mine ? ' mine' : ''}" data-id="${esc(m.id)}">
      <a class="hb-av" href="#/player/${encodeURIComponent(m.steamid)}">${avatar(m.name, 'sm', m.avatar)}</a>
      <div class="hb-body">
        <div class="hb-meta"><a href="#/player/${encodeURIComponent(m.steamid)}" class="hb-name">${esc(m.name)}</a><span>${esc(hubTime(m.at))}</span>
          ${hub.mod ? `<button class="hb-del" type="button" data-del="${esc(m.id)}" title="Remove message" aria-label="Remove message">×</button>` : ''}</div>
        <div class="hb-text">${esc(m.text)}</div>
      </div>
    </div>`;
}

async function hubLoadChat(first) {
  const list = document.getElementById('hb-msgs');
  if (!list) return hubStop();
  let d;
  try { d = await hubCall('GET', '/hub/chat' + (hub.lastId && !first ? '?after=' + hub.lastId : '')); } catch (err) {
    if (first) list.innerHTML = `<div class="hb-empty">${play.account ? 'Chat could not load. ' + esc(cleanError(err)) : 'Sign in to read and write in the chat.'}</div>`;
    return;
  }
  hub.mod = d.mod; hub.me = d.me;
  if (first) list.innerHTML = '';
  // a message was removed: reload everything
  if (!first && d.lastId < hub.lastId) { hub.lastId = 0; return hubLoadChat(true); }
  if (d.messages.length) {
    const nearBottom = list.scrollHeight - list.scrollTop - list.clientHeight < 80;
    list.querySelector('.hb-empty')?.remove();
    list.insertAdjacentHTML('beforeend', d.messages.map(hubMsg).join(''));
    hub.lastId = d.messages[d.messages.length - 1].id;
    if (first || nearBottom) list.scrollTop = list.scrollHeight;
  } else if (first) {
    list.innerHTML = '<div class="hb-empty">No messages yet. Say hi!</div>';
  }
}

async function screenStart() {
  hubStop();
  hub.lastId = 0;
  const name = play.account ? play.account.name : '';
  const servers = await hubServers();
  const news = HUB_NEWS.map((n) => `
    <${n.href ? `a href="${n.href}"` : 'div'} class="hb-news">
      <div class="hb-news-top"><span class="hb-tag">${esc(n.tag)}</span><span class="hb-date">${esc(hubDate(n.date))}</span></div>
      <div class="hb-news-title">${esc(n.title)}</div>
      <div class="hb-news-text">${esc(n.text)}</div>
    </${n.href ? 'a' : 'div'}>`).join('');
  view.innerHTML = `
    <section class="hb-hero">
      <div class="hb-hero-text">
        <div class="hb-eyebrow">CS 1.6 · HIDE AND SEEK · TRICK JUMP</div>
        <h1>${name ? 'Hey ' + esc(name) + '.' : 'Welcome to KAYTOS.'}</h1>
        <p>Hide'n'Seek mixes, prize matches and Trick Jump on CS 1.6.</p>
        <div class="hb-hero-btns">
          <a class="btn primary big" href="#/play">Find a match</a>
          <a class="btn ghost big hb-tjbtn" href="#/tj-home">Trick Jump</a>
          <a class="btn ghost big hb-cashbtn" href="#/cash">Cash Matches</a>
        </div>
      </div>
    </section>

    <section class="hb-grid">
      <div class="hb-col">
        <div class="hb-h"><h2>Servers</h2></div>
        <div class="hb-servers" id="hb-servers">${servers}</div>

        <div class="hb-h"><h2>What's new</h2></div>
        <div class="hb-newsgrid">${news}</div>

      </div>

      <aside class="hb-chat card" aria-label="Chat">
        <div class="hb-chat-head"><h2>Chat</h2><span class="hb-live"><span class="hb-dot"></span>Everyone on KAYTOS</span></div>
        <div class="hb-msgs" id="hb-msgs" aria-live="polite"><div class="hb-empty">Loading…</div></div>
        <form class="hb-compose" id="hb-form" autocomplete="off">
          <input id="hb-input" maxlength="240" placeholder="${play.account ? 'Write a message' : 'Sign in to chat'}" aria-label="Message" ${play.account ? '' : 'disabled'}>
          <button class="hb-send" type="submit" aria-label="Send" ${play.account ? '' : 'disabled'}>
            <svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 12l16-8-6 16-2.5-6.5z"/></svg></button>
        </form>
      </aside>
    </section>`;

  document.getElementById('hb-form').addEventListener('submit', async (e) => {
    e.preventDefault();
    const input = document.getElementById('hb-input');
    const text = input.value.trim();
    if (!text || hub.sending) return;
    hub.sending = true;
    try {
      await hubCall('POST', '/hub/chat', { text });
      input.value = '';
      await hubLoadChat(false);
      const list = document.getElementById('hb-msgs');
      if (list) list.scrollTop = list.scrollHeight;
    } catch (err) {
      toast(cleanError(err), 'error');
    } finally {
      hub.sending = false;
      input.focus();
    }
  });

  await hubLoadChat(true);
  hub.chatTimer = setInterval(() => { if (!document.hidden) hubLoadChat(false); }, 4000);
  hub.srvTimer = setInterval(async () => {
    if (document.hidden) return;
    const box = document.getElementById('hb-servers');
    if (!box) return hubStop();
    box.innerHTML = await hubServers();
  }, 20000);
}

document.addEventListener('click', async (e) => {
  const c = e.target.closest && e.target.closest('[data-copy]');
  if (c) {
    e.preventDefault();
    try { await navigator.clipboard.writeText(c.dataset.copy); toast('IP copied: ' + c.dataset.copy); } catch { toast('Could not copy. The IP is ' + c.dataset.copy); }
    return;
  }
  const del = e.target.closest && e.target.closest('[data-del]');
  if (del) {
    e.preventDefault();
    try { await hubCall('POST', '/hub/chat/' + del.dataset.del + '/delete'); del.closest('.hb-msg')?.remove(); } catch (err) { toast(cleanError(err), 'error'); }
  }
});
