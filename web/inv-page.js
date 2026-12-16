'use strict';
// In-game /inventory window. The game server opens  /inv.html?c=CODE  in the MOTD window;
// the one-time code becomes a player token for this window only.
(() => {
  const box = document.getElementById('inv');
  box.innerHTML = '<div class="inv-empty big"><b>Inventory</b><span>Loading…</span></div>';
  const say = (text) => { box.innerHTML = `<div class="inv-empty big"><b>Inventory</b><span>${String(text).replace(/[&<>]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c]))}</span></div>`; };
  window.avatar = (name, size, url) => {
    const n = String(name || '?');
    const h = [...n].reduce((a, c) => (a * 31 + c.charCodeAt(0)) >>> 0, 7);
    const cols = ['#2ae4f8', '#f8308a', '#7cf5b0', '#ffb84d', '#b46bff', '#4da3ff'];
    if (url && /^https:\/\/[a-z0-9.-]*steamstatic\.com\//.test(url)) return `<img class="avatar ${size}" src="${url}" alt="">`;
    return `<span class="avatar ${size}" style="background:${cols[h % cols.length]};display:inline-grid;place-items:center;color:#041014;font-weight:700">${n.charAt(0).toUpperCase().replace(/[&<>"]/g, '')}</span>`;
  };
  window.cleanError = (e) => (e && e.message) || 'Something went wrong.';
  const toast = (text, kind) => {
    const t = document.createElement('div');
    t.className = 'toast ' + (kind || '');
    t.textContent = text;
    document.getElementById('toasts').appendChild(t);
    setTimeout(() => t.remove(), 4000);
  };

  const q = new URLSearchParams(location.search);
  let token = '';
  try { token = sessionStorage.getItem('kt_inv_token') || ''; } catch { /* no storage in some windows */ }

  async function api(method, path, body, auth = true) {
    const res = await fetch('/api' + path, {
      method,
      headers: { 'content-type': 'application/json', ...(auth && token ? { authorization: 'Bearer ' + token } : {}) },
      body: body ? JSON.stringify(body) : undefined
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) { const e = new Error(data.error || 'Something went wrong.'); e.status = res.status; throw e; }
    return data;
  }

  (async () => {
    const code = q.get('c');
    if (code) {
      try {
        token = (await api('POST', '/inv/motd', { code }, false)).token;
        try { sessionStorage.setItem('kt_inv_token', token); } catch { /* fine */ }
        history.replaceState(null, '', location.pathname + (q.get('with') ? '?with=' + encodeURIComponent(q.get('with')) : ''));
      } catch (e) {
        if (!token) { say(e.message); return; }
      }
    }
    if (!token) { say('Type /inventory in the game to open your inventory here.'); return; }
    if (!window.KTInv) { say("Your game's browser is too old to show the inventory. Open kaytos.xyz in your normal browser and go to Inventory."); return; }
    window.KTInv.mount(box, {
      call: (m, p, b) => api(m, p, b),
      pub: (p) => api('GET', p, null, false),
      toast,
      img: 'img/items/',
      compact: true,
      startWith: q.get('with') || null,
      tradeId: q.get('trade') || null
    });
  })();
})();
