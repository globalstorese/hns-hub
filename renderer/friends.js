'use strict';
// Friends list + private chat, docked on the right. Shows once you are signed in
// through Steam (play.account). Talks to /friends on the KAYTOS service.

(() => {
  const dock = document.getElementById('friends');
  if (!dock || !window.hns || !hns.account) return;

  const LIST_MS = 15000;
  const CHAT_MS = 3000;
  const st = {
    data: null,          // last /friends answer
    open: null,          // steamid of the open chat
    msgs: [],
    lastId: 0,
    friend: null,
    tab: 'list',         // list | add
    results: null,
    collapsed: true,
    sending: false
  };
  // The list slides out from the right edge; closed unless the player left it open.
  try { st.collapsed = localStorage.getItem('kt_friends_open') !== '1'; } catch { /* default closed */ }

  const call = (m, p, b) => hns.account.call(m, p, b);
  const signedIn = () => typeof play !== 'undefined' && play && play.account;
  const enc = encodeURIComponent;

  const ICON = {
    users: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="9" cy="8" r="4"/><path d="M2 21c0-4 3-6 7-6s7 2 7 6M17 4a4 4 0 0 1 0 8M22 21c0-3-2-5-4-5.5"/></svg>',
    add: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="9" cy="8" r="4"/><path d="M2 21c0-4 3-6 7-6 1.6 0 3 .3 4.2.9M19 14v6M16 17h6"/></svg>',
    back: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M15 18l-6-6 6-6"/></svg>',
    side: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M9 6l6 6-6 6"/></svg>',
    send: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4 12l16-8-6 16-2-6z"/></svg>',
    check: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M5 12l5 5L20 7"/></svg>',
    x: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18"/></svg>',
    trade: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 7h13l-4-4M17 17H4l4 4"/></svg>'
  };

  function status(p) {
    if (p.game) return `<span class="fr-st game">In ${esc(p.game)}</span>`;
    if (p.online) return '<span class="fr-st on">Online</span>';
    if (p.lastSeen) return `<span class="fr-st">Seen ${esc(ago(p.lastSeen))}</span>`;
    return '<span class="fr-st">Offline</span>';
  }
  function ago(sec) {
    const d = Math.max(0, Date.now() / 1000 - sec);
    if (d < 3600) return Math.max(1, Math.round(d / 60)) + 'm ago';
    if (d < 86400) return Math.round(d / 3600) + 'h ago';
    return Math.round(d / 86400) + 'd ago';
  }
  function clock(sec) {
    const dt = new Date(sec * 1000);
    const today = new Date().toDateString() === dt.toDateString();
    return today ? dt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
      : dt.toLocaleDateString([], { month: 'short', day: 'numeric' }) + ' ' + dt.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  }
  function person(p, extra = '') {
    return `${avatar(p.name, 'sm', p.avatar)}<span class="fr-dot${p.game ? ' game' : p.online ? ' on' : ''}"></span>
      <span class="fr-who"><span class="fr-name ellipsis">${esc(p.name)}</span>${status(p)}</span>${extra}`;
  }

  // ------------------------------------------------------------------ render
  // a page that needs the width (Live Gameplay) can fold the dock into its rail for a while,
  // without changing the player's own choice; opening it again works as usual
  // Clicking anywhere outside the open list slides it back in.
  document.addEventListener('mousedown', (e) => {
    if (st.collapsed || st.forced || dock.hidden || dock.contains(e.target)) return;
    if (e.target.closest && e.target.closest('.toasts, .dialog, .gate')) return;
    st.collapsed = true;
    try { localStorage.setItem('kt_friends_open', '0'); } catch { /* fine */ }
    render();
  });

  window.friendsMakeRoom = (on) => { if (!!st.forced !== !!on) { st.forced = !!on; render(); } };

  function render() {
    if (!signedIn()) { dock.hidden = true; document.body.classList.remove('has-friends'); return; }
    dock.hidden = false;
    document.body.classList.add('has-friends');
    dock.classList.toggle('collapsed', st.collapsed || st.forced);
    const d = st.data || { friends: [], incoming: [], outgoing: [], unread: 0 };
    const online = d.friends.filter((f) => f.online);

    if (st.collapsed || st.forced) {
      // a small tab on the far right edge: click it and the list slides out
      dock.innerHTML = `
        <button class="fr-tab" type="button" data-fr="expand" title="Open friends" aria-label="Open friends">${ICON.users}
          <span class="fr-tab-label">Friends</span><span class="fr-tab-count">${online.length}</span>
          ${d.unread || d.incoming.length ? `<span class="fr-badge">${d.unread + d.incoming.length}</span>` : ''}</button>`;
      return;
    }
    if (st.open) { renderChat(); return; }

    const head = `
      <div class="fr-head">
        <div class="fr-title"><span>Friends</span><span class="fr-count">${online.length} / ${d.friends.length} online</span></div>
        <button class="fr-icon" type="button" data-fr="tab-add" title="Add a friend" aria-pressed="${st.tab === 'add'}">${ICON.add}</button>
        <button class="fr-icon" type="button" data-fr="collapse" title="Hide">${ICON.side}</button>
      </div>`;

    let body = '';
    if (st.tab === 'add') {
      const res = st.results;
      body = `
        <form class="fr-search" data-fr-form="search">
          <input type="search" name="q" placeholder="Name or STEAM_0:1:…" autocomplete="off" maxlength="40" aria-label="Find a player" value="${esc(st.q || '')}">
        </form>
        <div class="fr-hint">Players show up once they have signed in to KAYTOS through Steam.</div>
        <div class="fr-list">${res === null ? '' : res.length ? res.map((p) => `
          <div class="fr-row">${person(p, `<span class="fr-act">${
            p.relation === 'friend' ? '<span class="fr-tag">Friend</span>'
              : p.relation === 'sent' ? '<span class="fr-tag">Sent</span>'
              : p.relation === 'incoming' ? `<button class="fr-btn ok" type="button" data-fr-accept="${esc(p.id)}">Accept</button>`
              : `<button class="fr-btn" type="button" data-fr-add="${esc(p.id)}">${ICON.add}Add</button>`}</span>`)}</div>`).join('')
          : '<div class="fr-empty">Nobody found.</div>'}</div>`;
    } else {
      const req = d.incoming.length ? `
        <div class="fr-group">Requests <span>${d.incoming.length}</span></div>
        ${d.incoming.map((p) => `<div class="fr-row req">${person(p, `<span class="fr-act">
          <button class="fr-btn ok icon" type="button" data-fr-accept="${esc(p.id)}" title="Accept">${ICON.check}</button>
          <button class="fr-btn icon" type="button" data-fr-remove="${esc(p.id)}" title="Decline">${ICON.x}</button></span>`)}</div>`).join('')}` : '';
      const row = (f) => `
        <button class="fr-row fr-friend" type="button" data-fr-open="${esc(f.id)}">${person(f, f.unread ? `<span class="fr-badge">${f.unread}</span>` : '')}</button>`;
      const off = d.friends.filter((f) => !f.online);
      body = `
        <div class="fr-list">
          ${req}
          ${online.length ? `<div class="fr-group">Online <span>${online.length}</span></div>${online.map(row).join('')}` : ''}
          ${off.length ? `<div class="fr-group">Offline <span>${off.length}</span></div>${off.map(row).join('')}` : ''}
          ${d.outgoing.length ? `<div class="fr-group">Sent <span>${d.outgoing.length}</span></div>${d.outgoing.map((p) => `
            <div class="fr-row dim">${person(p, `<span class="fr-act"><button class="fr-btn icon" type="button" data-fr-remove="${esc(p.id)}" title="Cancel request">${ICON.x}</button></span>`)}</div>`).join('')}` : ''}
          ${!d.friends.length && !d.incoming.length && !d.outgoing.length ? `
            <div class="fr-empty big">No friends yet.<br><button class="fr-btn" type="button" data-fr="tab-add">${ICON.add}Find players</button></div>` : ''}
        </div>`;
    }
    dock.innerHTML = head + body;
    if (st.tab === 'add') {
      const inp = dock.querySelector('.fr-search input');
      if (inp && document.activeElement !== inp && st.focusSearch) { inp.focus(); st.focusSearch = false; }
    }
  }

  function renderChat() {
    const f = st.friend || (st.data && st.data.friends.find((x) => x.id === st.open)) || { id: st.open, name: 'Friend' };
    const keepScroll = dock.querySelector('.fr-msgs');
    const atBottom = !keepScroll || keepScroll.scrollHeight - keepScroll.scrollTop - keepScroll.clientHeight < 40;
    const draft = dock.querySelector('.fr-input') ? dock.querySelector('.fr-input').value : '';
    let lastDay = '';
    const msgs = st.msgs.map((m) => {
      const day = new Date(m.at * 1000).toDateString();
      const sep = day !== lastDay ? `<div class="fr-day">${esc(new Date(m.at * 1000).toLocaleDateString([], { weekday: 'short', month: 'short', day: 'numeric' }))}</div>` : '';
      lastDay = day;
      return `${sep}<div class="fr-msg${m.mine ? ' mine' : ''}"><div class="fr-bubble">${esc(m.text)}</div><span class="fr-time">${esc(clock(m.at))}</span></div>`;
    }).join('');
    dock.innerHTML = `
      <div class="fr-head chat">
        <button class="fr-icon" type="button" data-fr="back" title="Back to friends">${ICON.back}</button>
        <a class="fr-chat-who" href="#/player/${enc(f.id)}">${person(f)}</a>
        <a class="fr-icon" href="#/inventory/with/${enc(f.id)}" title="Trade items with ${esc(f.name)}">${ICON.trade}</a>
        <button class="fr-icon" type="button" data-fr="collapse" title="Hide">${ICON.side}</button>
      </div>
      <div class="fr-msgs" aria-live="polite">${msgs || `<div class="fr-empty">Say hi to ${esc(f.name)}.</div>`}</div>
      <form class="fr-compose" data-fr-form="send">
        <textarea class="fr-input" name="text" rows="1" maxlength="500" placeholder="Message ${esc(f.name)}" aria-label="Message"></textarea>
        <button class="fr-send" type="submit" title="Send">${ICON.send}</button>
      </form>`;
    const box = dock.querySelector('.fr-msgs');
    if (atBottom) box.scrollTop = box.scrollHeight;
    const inp = dock.querySelector('.fr-input');
    inp.value = draft;
    if (st.focusInput) { inp.focus(); st.focusInput = false; }
  }

  // ----------------------------------------------------------------- data
  let listTimer = 0;
  let chatTimer = 0;
  let lastUnread = -1;
  let lastIncoming = -1;

  async function loadList() {
    clearTimeout(listTimer);
    if (!signedIn()) { st.data = null; render(); listTimer = setTimeout(loadList, LIST_MS); return; }
    try {
      const d = await call('GET', '/friends');
      notify(d);
      st.data = d;
      if (!st.open || st.collapsed) render();
    } catch (err) {
      if (err && err.status === 401) st.data = null;
    }
    listTimer = setTimeout(loadList, document.hidden ? LIST_MS * 2 : LIST_MS);
  }

  function notify(d) {
    if (lastUnread >= 0 && d.unread > lastUnread) {
      const from = d.friends.find((f) => f.unread && f.id !== st.open);
      if (from) {
        toast(`New message from ${from.name}`);
        if (document.hidden && hns.attention) Promise.resolve(hns.attention('KAYTOS', `New message from ${from.name}`)).catch(() => {});
      }
    }
    if (lastIncoming >= 0 && d.incoming.length > lastIncoming) toast(`${d.incoming[0].name} wants to be friends`);
    lastUnread = d.unread;
    lastIncoming = d.incoming.length;
  }

  async function openChat(id) {
    st.open = id;
    st.msgs = [];
    st.lastId = 0;
    st.friend = st.data && st.data.friends.find((f) => f.id === id) || null;
    st.collapsed = false;
    saveCollapsed();
    st.focusInput = true;
    render();
    await loadChat(true);
  }

  async function loadChat(first) {
    clearTimeout(chatTimer);
    if (!st.open) return;
    const id = st.open;
    try {
      const r = await call('GET', `/friends/chat/${enc(id)}${st.lastId && !first ? '?after=' + st.lastId : ''}`);
      if (st.open !== id) return;
      if (r.friend) st.friend = r.friend;
      const fresh = r.messages.filter((m) => m.id > st.lastId);
      if (first) st.msgs = r.messages; else st.msgs = st.msgs.concat(fresh);
      if (st.msgs.length) st.lastId = st.msgs[st.msgs.length - 1].id;
      if (first || fresh.length) renderChat();
      const fr = st.data && st.data.friends.find((f) => f.id === id);
      if (fr && fr.unread) { st.data.unread -= fr.unread; fr.unread = 0; lastUnread = st.data.unread; }
    } catch (err) {
      if (first) { toast(cleanError(err), 'bad'); st.open = null; render(); return; }
    }
    chatTimer = setTimeout(() => loadChat(false), document.hidden ? CHAT_MS * 3 : CHAT_MS);
  }

  async function send(text) {
    if (!st.open || st.sending) return;
    st.sending = true;
    try {
      const r = await call('POST', `/friends/chat/${enc(st.open)}`, { text });
      if (r.message && r.message.id > st.lastId) { st.msgs.push(r.message); st.lastId = r.message.id; }
      const inp = dock.querySelector('.fr-input');
      if (inp) inp.value = '';
      renderChat();
      dock.querySelector('.fr-input')?.focus();
    } catch (err) {
      toast(cleanError(err), 'bad');
    } finally {
      st.sending = false;
    }
  }

  async function action(method, path, body, ok) {
    try {
      const r = await call(method, path, body);
      if (r && r.friends) st.data = r;
      if (ok) toast(ok, 'ok');
      if (st.tab === 'add' && st.q) await search(st.q);
      render();
      decorateProfile();
    } catch (err) {
      toast(cleanError(err), 'bad');
    }
  }

  async function search(q) {
    st.q = q;
    if (String(q).trim().length < 2) { st.results = null; render(); return; }
    try {
      const r = await call('GET', '/friends/search?q=' + enc(q.trim()));
      if (st.q === q) { st.results = r.players; render(); }
    } catch (err) {
      toast(cleanError(err), 'bad');
    }
  }

  function saveCollapsed() {
    try { localStorage.setItem('kt_friends_open', st.collapsed ? '0' : '1'); } catch { /* fine */ }
  }

  // ---------------------------------------------------------------- events
  dock.addEventListener('click', (e) => {
    const b = e.target.closest('[data-fr],[data-fr-open],[data-fr-add],[data-fr-accept],[data-fr-remove]');
    if (!b) return;
    const k = b.dataset.fr;
    if (k === 'collapse') { st.collapsed = true; saveCollapsed(); render(); }
    else if (k === 'expand') { st.forced = false; st.collapsed = false; saveCollapsed(); render(); if (st.open) loadChat(true); }
    else if (k === 'tab-add') { st.tab = st.tab === 'add' ? 'list' : 'add'; st.focusSearch = true; render(); }
    else if (k === 'back') { st.open = null; clearTimeout(chatTimer); render(); loadList(); }
    else if (b.dataset.frOpen) { openChat(b.dataset.frOpen); }
    else if (b.dataset.frAdd) action('POST', '/friends/request', { steamid: b.dataset.frAdd }, 'Friend request sent.');
    else if (b.dataset.frAccept) action('POST', '/friends/accept', { steamid: b.dataset.frAccept }, 'You are friends now.');
    else if (b.dataset.frRemove) action('POST', '/friends/remove', { steamid: b.dataset.frRemove });
  });
  let searchTimer = 0;
  dock.addEventListener('input', (e) => {
    if (e.target.matches('.fr-search input')) {
      clearTimeout(searchTimer);
      const q = e.target.value;
      searchTimer = setTimeout(() => search(q), 300);
    }
    if (e.target.matches('.fr-input')) {
      e.target.style.height = 'auto';
      e.target.style.height = Math.min(120, e.target.scrollHeight) + 'px';
    }
  });
  dock.addEventListener('submit', (e) => {
    e.preventDefault();
    const f = e.target.dataset.frForm;
    if (f === 'search') search(e.target.q.value);
    if (f === 'send') { const t = e.target.text.value.trim(); if (t) send(t); }
  });
  dock.addEventListener('keydown', (e) => {
    if (e.target.matches('.fr-input') && e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault();
      const t = e.target.value.trim();
      if (t) send(t);
    }
  });

  // "Add friend" / "Message" on player profiles
  function decorateProfile() {
    const head = document.querySelector('.profile-head[data-steamid]');
    if (!head) return;
    head.querySelectorAll('.fr-profile-btn').forEach((b) => b.remove());
    if (!signedIn()) return;
    const id = head.dataset.steamid;
    if (!id || id === play.account.steamid) return;
    const d = st.data || { friends: [], incoming: [], outgoing: [] };
    let html;
    if (d.friends.some((f) => f.id === id)) html = `<button class="btn primary fr-profile-btn" type="button" data-fr-msg="${esc(id)}">${ICON.send}Message</button>`;
    else if (d.outgoing.some((f) => f.id === id)) html = `<button class="btn ghost fr-profile-btn" type="button" disabled>Request sent</button>`;
    else if (d.incoming.some((f) => f.id === id)) html = `<button class="btn primary fr-profile-btn" type="button" data-fr-acc2="${esc(id)}">${ICON.check}Accept friend</button>`;
    else html = `<button class="btn ghost fr-profile-btn" type="button" data-fr-add2="${esc(id)}">${ICON.add}Add friend</button>`;
    html += `<a class="btn ghost fr-profile-btn" href="#/inventory/with/${enc(id)}">${ICON.trade}Trade</a>`;
    head.insertAdjacentHTML('beforeend', html);
  }
  document.addEventListener('click', (e) => {
    const b = e.target.closest('.fr-profile-btn');
    if (!b) return;
    if (b.dataset.frMsg) openChat(b.dataset.frMsg);
    if (b.dataset.frAdd2) action('POST', '/friends/request', { steamid: b.dataset.frAdd2 }, 'Friend request sent.');
    if (b.dataset.frAcc2) action('POST', '/friends/accept', { steamid: b.dataset.frAcc2 }, 'You are friends now.');
  });
  const view = document.getElementById('view');
  if (view) new MutationObserver(() => decorateProfile()).observe(view, { childList: true });

  // sign-in / sign-out happen in play.js: watch for them
  let wasIn = false;
  setInterval(() => {
    const now = Boolean(signedIn());
    if (now !== wasIn) {
      wasIn = now;
      st.open = null; st.data = null; lastUnread = -1; lastIncoming = -1;
      render();
      if (now) loadList();
    }
  }, 1000);
  document.addEventListener('visibilitychange', () => { if (!document.hidden && signedIn()) loadList(); });
})();
