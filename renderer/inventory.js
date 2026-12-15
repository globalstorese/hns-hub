'use strict';
// Inventory + trading UI. Used by the client, the website (#/inventory) and the in-game
// /inventory window (inv.html). KTInv.mount(element, options) draws everything inside it.
//   options.call(method, path, body) -> Promise<json>   (signed-in player API)
//   options.toast(text, kind)                           (optional)
//   options.img                                         base URL of the item icons
//   options.startWith                                   SteamID: open a trade with them
//   options.compact                                     smaller layout (in-game window)

(() => {
  const RARITY_NAME = { common: 'Common', rare: 'Rare', epic: 'Epic', legendary: 'Legendary', mythic: 'Mythic', unique: 'Unique' };
  const H = (v) => String(v == null ? '' : v).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const IC = {
    back: '<svg viewBox="0 0 24 24"><path d="M15 18l-6-6 6-6"/></svg>',
    swap: '<svg viewBox="0 0 24 24"><path d="M7 7h13l-4-4M17 17H4l4 4"/></svg>',
    check: '<svg viewBox="0 0 24 24"><path d="M5 12l5 5L20 7"/></svg>',
    x: '<svg viewBox="0 0 24 24"><path d="M6 6l12 12M18 6L6 18"/></svg>',
    plus: '<svg viewBox="0 0 24 24"><path d="M12 5v14M5 12h14"/></svg>',
    box: '<svg viewBox="0 0 24 24"><path d="M3 7l9-4 9 4-9 4-9-4zM3 7v10l9 4 9-4V7M12 11v10"/></svg>',
    book: '<svg viewBox="0 0 24 24"><path d="M4 5a2 2 0 0 1 2-2h13v16H6a2 2 0 0 0-2 2V5zM4 19a2 2 0 0 1 2-2h13"/></svg>',
    lock: '<svg viewBox="0 0 24 24"><rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/></svg>'
  };

  function mount(root, opts) {
    const call = opts.call;
    const img = opts.img || 'img/items/';
    const toast = opts.toast || (() => {});
    const st = { view: 'items', filter: 'all', inv: null, trade: null, tradeJson: '', picked: null, picker: null, busy: false, flash: '' };
    let tradeTimer = 0;
    let listTimer = 0;
    let alive = true;
    root.classList.add('inv-root');
    if (opts.compact) root.classList.add('compact');

    // identical items (same hat colour / cape) show as one stack with a count
    const stacks = (items) => {
      const out = [];
      const by = new Map();
      for (const it of items) {
        const key = it.kind + ':' + it.variant;
        let g = by.get(key);
        if (!g) { g = { key, kind: it.kind, variant: it.variant, name: it.name, rarity: it.rarity, icon: it.icon, how: it.how, items: [] }; by.set(key, g); out.push(g); }
        g.items.push(it);
      }
      for (const g of out) {
        g.items.sort((a, b) => a.serial - b.serial);
        g.count = g.items.length;
        g.equipped = g.items.find((i) => i.equipped) || null;
        g.free = g.items.filter((i) => !i.inTrade && i.tradable);
      }
      return out;
    };
    const serials = (g) => {
      const n = g.items.map((i) => i.serial);
      return n.length > 6 ? `#${n[0]}, #${n[1]}, #${n[2]} … #${n[n.length - 1]}` : n.map((x) => '#' + x).join(', ');
    };
    const stackCard = (g, extra = '', attrs = '') => `
      <button class="inv-card r-${H(g.rarity)}${g.equipped ? ' on' : ''}" type="button" ${attrs} title="${H(g.name)}${g.count > 1 ? ' ×' + g.count : ' #' + g.items[0].serial}">
        ${icon(g)}
        <span class="inv-name">${H(g.name)}</span>
        ${g.count > 1 ? `<span class="inv-count">×${g.count}</span>` : `<span class="inv-serial">#${g.items[0].serial}</span>`}
        ${g.equipped ? '<span class="inv-flag eq">Equipped</span>' : ''}
        ${extra}
      </button>`;
    const icon = (it, cls = '') => `<span class="inv-ic r-${H(it.rarity)} ${cls}"><img src="${H(img + it.icon)}.png" alt="" loading="lazy" draggable="false"></span>`;
    const person = (p) => p ? `<span class="inv-person">${(typeof avatar === 'function') ? avatar(p.name, 'sm', p.avatar) : ''}<b class="ellipsis">${H(p.name)}</b></span>` : '';
    const err = (e) => (typeof cleanError === 'function' ? cleanError(e) : (e && e.message) || 'Something went wrong.');

    // ---------------------------------------------------------------- data
    async function loadInv() {
      try {
        st.inv = await call('GET', '/inv');
      } catch (e) {
        st.error = err(e);
      }
    }
    async function refreshList() {
      clearTimeout(listTimer);
      if (!alive) return;
      try {
        const r = await call('GET', '/trades');
        if (st.inv) {
          const before = JSON.stringify(st.inv.trades);
          st.inv.trades = r.trades;
          if (before !== JSON.stringify(r.trades) && st.view !== 'trade') render();
        }
      } catch { /* keep the old list */ }
      listTimer = setTimeout(refreshList, 6000);
    }

    // -------------------------------------------------------------- render
    function render() {
      if (!alive) return;
      if (st.error && !st.inv) { root.innerHTML = `<div class="inv-empty">${H(st.error)}</div>`; return; }
      if (!st.inv) { root.innerHTML = '<div class="inv-empty">Loading your inventory…</div>'; return; }
      if (st.view === 'trade' && st.trade) { renderTrade(); return; }
      const open = st.inv.trades.filter((t) => t.status === 'open');
      const incoming = open.filter((t) => !t.startedByMe).length;
      const head = `
        <div class="inv-head">
          <div class="inv-title"><h2>Inventory</h2><span>${st.inv.items.length} item${st.inv.items.length === 1 ? '' : 's'}</span></div>
          <div class="inv-tabs" role="tablist">
            <button type="button" role="tab" data-iv="tab-items" aria-selected="${st.view === 'items'}">${IC.box}Items</button>
            <button type="button" role="tab" data-iv="tab-trades" aria-selected="${st.view === 'trades'}">${IC.swap}Trades${open.length ? `<span class="inv-badge${incoming ? ' hot' : ''}">${open.length}</span>` : ''}</button>
            <button type="button" role="tab" data-iv="tab-catalog" aria-selected="${st.view === 'catalog'}">${IC.book}All items</button>
          </div>
        </div>`;
      root.innerHTML = head + (st.view === 'trades' ? tradesView() : st.view === 'catalog' ? catalogView() : itemsView());
      if (st.view === 'trades' && st.picker) setTimeout(() => root.querySelector('.inv-pick input')?.focus(), 0);
    }

    function itemsView() {
      const groups = stacks(st.inv.items.filter((i) => st.filter === 'all' || i.kind === st.filter));
      const counts = { all: st.inv.items.length, hat: st.inv.items.filter((i) => i.kind === 'hat').length, cape: st.inv.items.filter((i) => i.kind === 'cape').length, pack: st.inv.items.filter((i) => i.kind === 'pack').length, mask: st.inv.items.filter((i) => i.kind === 'mask').length };
      const sel = stacks(st.inv.items).find((g) => g.key === st.picked);
      const chips = [['all', 'All'], ['hat', 'Hats'], ['cape', 'Capes'], ['mask', 'Masks'], ['pack', 'Back items']].filter(([k]) => k === 'all' || counts[k]).map(([k, n]) =>
        `<button type="button" class="inv-chip" data-iv-filter="${k}" aria-pressed="${st.filter === k}">${n} <span>${counts[k]}</span></button>`).join('');
      if (!st.inv.items.length) {
        return `<div class="inv-empty big">${IC.box}<b>No items yet</b><span>Cosmetics drop while you play and for insane tricks. When you get one, it shows up here, and you can wear it or trade it.</span></div>`;
      }
      return `
        <div class="inv-body${sel ? ' with-detail' : ''}">
          <div class="inv-main">
            <div class="inv-chips">${chips}</div>
            <div class="inv-grid">${groups.map((g) => stackCard(g, '', `data-iv-pick="${H(g.key)}" aria-pressed="${g.key === st.picked}"`)).join('')}</div>
          </div>
          ${sel ? detail(sel) : ''}
        </div>`;
    }

    // every item in the game and how to get it
    function catalogView() {
      const list = st.inv.catalog || [];
      if (!list.length) return '<div class="inv-empty">The item list could not be loaded.</div>';
      const own = new Map();
      for (const i of st.inv.items) own.set(i.kind + ':' + i.variant, (own.get(i.kind + ':' + i.variant) || 0) + 1);
      const kindName = (k) => (k === 'hat' ? 'Hat' : k === 'pack' ? 'Back item' : k === 'mask' ? 'Mask' : 'Cape');
      const groups = [];
      for (const c of list) {
        let g = groups.find((x) => x.rarity === c.rarity);
        if (!g) groups.push(g = { rarity: c.rarity, items: [] });
        g.items.push(c);
      }
      return `
        <div class="inv-cat">
          <p class="inv-cat-intro">Every item in the game, rarest first, and how to get it.</p>
          ${groups.map((g) => `
            <div class="inv-group r-${H(g.rarity)}"><span class="inv-rarity r-${H(g.rarity)}">${H(RARITY_NAME[g.rarity] || g.rarity)}</span></div>
            ${g.items.map((c) => {
              const n = own.get(c.kind + ':' + c.variant) || 0;
              return `
              <div class="inv-crow r-${H(c.rarity)}${n ? ' own' : ''}">
                <span class="inv-cicon">${icon(c)}</span>
                <span class="inv-cmain">
                  <b>${H(c.name)}</b>
                  <span class="inv-ckind">${kindName(c.kind)}${c.exist ? ` · ${c.exist} in the game` : ' · none in the game yet'}</span>
                  <span class="inv-chow">${H(c.how || '')}</span>
                </span>
                ${n ? `<span class="inv-cown">${IC.check}You have ${n}</span>` : ''}
              </div>`;
            }).join('')}`).join('')}
        </div>`;
    }

    function detail(g) {
      const it = g.equipped || g.items[0];
      const inTrade = g.items.filter((i) => i.inTrade).length;
      return `
        <aside class="inv-detail r-${H(g.rarity)}">
          <button class="inv-x" type="button" data-iv="close-detail" title="Close">${IC.x}</button>
          ${icon(g, 'big')}
          <div class="inv-rarity r-${H(g.rarity)}">${H(RARITY_NAME[g.rarity] || g.rarity)} ${H(g.kind === 'hat' ? 'hat' : g.kind === 'pack' ? 'back item' : g.kind === 'mask' ? 'mask' : 'cape')}</div>
          <h3>${H(g.name)}</h3>
          <div class="inv-sub">${g.count > 1 ? `You have <b>${g.count}</b> · ` : ''}${H(serials(g))}</div>
          <div class="inv-actions">
            ${g.equipped
              ? `<button class="btn ghost" type="button" data-iv-equip="${g.equipped.id}" data-on="0">Take off</button>`
              : `<button class="btn primary" type="button" data-iv-equip="${it.id}" data-on="1">Wear it</button>`}
            ${g.free.length ? `<button class="btn ghost" type="button" data-iv="trade-item" data-item="${H(g.key)}">${IC.swap}Trade</button>` : ''}
            ${g.items.every((i) => !i.tradable) ? `<span class="inv-note dim">${IC.lock}Can't be traded</span>` : ''}
          </div>
          ${inTrade ? `<div class="inv-note">${IC.lock}${inTrade === g.count ? 'In an open trade.' : `${inTrade} of them in an open trade.`}</div>` : ''}
          ${g.how ? `<div class="inv-how">${H(g.how)}</div>` : ''}
          <div class="inv-note dim">${g.kind === 'hat' ? 'One hat at a time.' : g.kind === 'mask' ? 'One mask at a time - it goes with any hat.' : 'One thing on your back at a time: a cape, backpack or shell.'} You wear it on the Trick Jump server.</div>
        </aside>`;
    }

    function tradesView() {
      const list = st.inv.trades;
      const open = list.filter((t) => t.status === 'open');
      const old = list.filter((t) => t.status !== 'open');
      const row = (t) => `
        <button class="inv-trow ${t.status}${t.status === 'open' && !t.startedByMe ? ' incoming' : ''}" type="button" data-iv-open="${t.id}">
          ${person(t.with)}
          <span class="inv-tstat">${t.status === 'open' ? (t.startedByMe ? 'Waiting for them' : 'Wants to trade with you') : t.status === 'done' ? 'Done' : 'Cancelled'}</span>
          <span class="inv-tnum">#${t.id}</span>
        </button>`;
      return `
        <div class="inv-trades">
          ${st.picker ? pickerView() : `<button class="btn primary inv-new" type="button" data-iv="new-trade">${IC.plus}New trade</button>`}
          ${open.length ? `<div class="inv-group">Open</div>${open.map(row).join('')}` : (!st.picker ? '<div class="inv-empty">No open trades. Start one with a friend or someone on the server.</div>' : '')}
          ${old.length ? `<div class="inv-group">Last 7 days</div>${old.map(row).join('')}` : ''}
        </div>`;
    }

    function pickerView() {
      const p = st.picker;
      const list = p.results || p.suggest || [];
      return `
        <div class="inv-pick">
          <div class="inv-pick-head"><b>Trade with…</b><button class="inv-x" type="button" data-iv="close-picker" title="Close">${IC.x}</button></div>
          <form data-iv-form="pick"><input type="search" name="q" placeholder="Name or STEAM_0:1:…" autocomplete="off" maxlength="40" value="${H(p.q || '')}" aria-label="Find a player"></form>
          ${p.loading ? '<div class="inv-empty">Looking…</div>' : ''}
          <div class="inv-pick-list">${list.map((x) => `
            <button class="inv-trow" type="button" data-iv-with="${H(x.id)}">${person(x)}<span class="inv-tstat">${H(x.where || '')}</span></button>`).join('') || (p.q ? '<div class="inv-empty">Nobody found.</div>' : '')}</div>
        </div>`;
    }

    // --------------------------------------------------------------- trade
    function renderTrade() {
      const t = st.trade;
      const open = t.status === 'open';
      const myIds = new Set(t.me.items.map((i) => i.id));
      const availStacks = stacks(st.inv.items.filter((i) => !myIds.has(i.id) && i.tradable && (!i.inTrade || i.inTrade === t.id)));
      const bothReady = t.me.ready && t.them.ready;
      let action = '';
      if (t.status === 'done') action = `<div class="inv-done">${IC.check}Trade complete!</div>`;
      else if (t.status === 'cancelled') action = `<div class="inv-done bad">${IC.x}${t.endedBy === 'me' ? 'You cancelled this trade.' : t.endedBy === 'timeout' ? 'This trade timed out.' : 'This trade was cancelled.'}</div>`;
      else if (!bothReady) {
        action = `
          <button class="btn ghost" type="button" data-iv="cancel-trade">Cancel</button>
          <button class="btn ${t.me.ready ? 'ghost' : 'primary'}" type="button" data-iv="ready" ${!t.me.items.length && !t.them.items.length ? 'disabled' : ''}>
            ${t.me.ready ? 'Not ready' : `${IC.check}Ready`}</button>
          <span class="inv-wait">${t.me.ready ? `Waiting for ${H(t.them.player.name)} to be ready…` : 'Put in what you want to give, then press Ready.'}</span>`;
      } else {
        action = `
          <button class="btn ghost" type="button" data-iv="cancel-trade">Cancel</button>
          <button class="btn ghost" type="button" data-iv="ready">Change offer</button>
          <button class="btn primary inv-accept" type="button" data-iv="accept" ${t.me.accepted ? 'disabled' : ''}>${t.me.accepted ? 'Accepted' : `${IC.check}Accept trade`}</button>
          <span class="inv-wait">${t.me.accepted ? `Waiting for ${H(t.them.player.name)} to accept…` : t.them.accepted ? `${H(t.them.player.name)} accepted. Check what you get, then accept.` : 'Both ready. Check the offer, then accept.'}</span>`;
      }
      const side = (s, mine) => `
        <section class="inv-side ${mine ? 'mine' : 'theirs'}${s.ready ? ' ready' : ''}">
          <div class="inv-side-head">${person(s.player)}<span class="inv-side-tag">${mine ? 'You give' : 'You get'}</span>
            ${s.accepted ? '<span class="inv-st ok">Accepted</span>' : s.ready ? '<span class="inv-st ok">Ready</span>' : '<span class="inv-st">Not ready</span>'}</div>
          <div class="inv-grid small">${stacks(s.items).map((g) => stackCard(g, mine && open ? '<span class="inv-rm">' + IC.x + '</span>' : '', mine && open ? `data-iv-remove="${H(g.key)}" title="Click to take one out"` : 'disabled')).join('')
            || `<div class="inv-empty">${mine ? (open ? 'Click your items below to put them in.' : 'Nothing.') : 'Nothing yet.'}</div>`}</div>
        </section>`;
      root.innerHTML = `
        <div class="inv-head">
          <button class="inv-back" type="button" data-iv="back">${IC.back}</button>
          <div class="inv-title"><h2>Trade with ${H(t.them.player.name)}</h2><span>#${t.id}${open ? ' · open' : ''}</span></div>
        </div>
        ${st.flash ? `<div class="inv-flash">${H(st.flash)}</div>` : ''}
        <div class="inv-trade">
          ${side(t.me, true)}
          <div class="inv-arrow">${IC.swap}</div>
          ${side(t.them, false)}
        </div>
        <div class="inv-bar">${action}</div>
        ${open ? `
          <div class="inv-group">Your items <span>click: put one in · All: the whole stack</span></div>
          <div class="inv-grid small">${availStacks.map((g) => stackCard(g,
            `<span class="inv-add">${IC.plus}</span>${g.count > 1 ? `<span class="inv-all" data-iv-addall="${H(g.key)}">All</span>` : ''}`,
            `data-iv-add="${H(g.key)}"`)).join('') || '<div class="inv-empty">You have no items to put in.</div>'}</div>` : ''}`;
    }

    async function openTrade(id) {
      st.view = 'trade';
      st.flash = '';
      try {
        const r = await call('GET', `/trades/${id}`);
        setTrade(r.trade, true);
      } catch (e) { toast(err(e), 'bad'); st.view = 'trades'; render(); }
      pollTrade();
    }

    function setTrade(t, first) {
      const before = st.trade;
      if (!first && before && before.id === t.id) {
        const theirs = (x) => x.them.items.map((i) => i.id).join(',');
        if (theirs(before) !== theirs(t) && t.status === 'open') st.flash = `${t.them.player.name} changed their offer. Check it before you accept.`;
        if (before.status === 'open' && t.status === 'done') { toast('Trade complete!', 'ok'); loadInv().then(render); }
        if (before.status === 'open' && t.status === 'cancelled' && t.endedBy !== 'me') toast('The trade was cancelled.', 'bad');
      }
      st.trade = t;
      const json = JSON.stringify(t) + st.flash;
      if (json !== st.tradeJson) { st.tradeJson = json; renderTrade(); }
    }

    async function pollTrade() {
      clearTimeout(tradeTimer);
      if (!alive || st.view !== 'trade' || !st.trade) return;
      if (st.trade.status === 'open') {
        try { setTrade((await call('GET', `/trades/${st.trade.id}`)).trade); } catch { /* try again */ }
      }
      tradeTimer = setTimeout(pollTrade, document.hidden ? 5000 : 1500);
    }

    async function tradeAct(path, body) {
      if (st.busy) return;
      st.busy = true;
      try {
        const r = await call('POST', `/trades/${st.trade.id}/${path}`, body);
        st.flash = '';
        if (r.items) st.inv.items = r.items;
        if (path === 'items') await loadInv();
        setTrade(r.trade);
        if (r.trade.status === 'done') { await loadInv(); st.tradeJson = ''; renderTrade(); }
      } catch (e) {
        toast(err(e), 'bad');
        try { setTrade((await call('GET', `/trades/${st.trade.id}`)).trade); } catch { /* keep */ }
      } finally { st.busy = false; }
    }

    async function startTrade(steamid, itemId) {
      try {
        const r = await call('POST', '/trades', { steamid });
        st.picker = null;
        st.view = 'trade';
        setTrade(r.trade, true);
        if (itemId && r.trade.status === 'open' && !r.trade.me.items.some((i) => i.kind + ':' + i.variant === itemId)) {
          const one = st.inv.items.filter((i) => i.kind + ':' + i.variant === itemId && !i.inTrade && i.tradable).sort((x, y) => y.serial - x.serial)[0];
          if (one) await tradeAct('items', { add: [one.id] });
        }
        pollTrade();
      } catch (e) { toast(err(e), 'bad'); }
    }

    // who to trade with: friends + people on the servers right now
    async function suggestions() {
      const out = new Map();
      const add = (id, name, av, where) => { if (id && id !== st.inv.me.id && !out.has(id)) out.set(id, { id, name, avatar: av || null, where }); };
      const [fr, tj, hns] = await Promise.allSettled([call('GET', '/friends'), opts.pub ? opts.pub('/tj') : Promise.reject(), opts.pub ? opts.pub('/home') : Promise.reject()]);
      if (tj.status === 'fulfilled' && tj.value.live) for (const p of tj.value.live.online || []) add(p.id, p.name, p.avatar, 'On Trick Jump');
      if (hns.status === 'fulfilled' && hns.value.live) for (const p of hns.value.live.online || []) add(p.id || p.steamid, p.name, p.avatar, 'On HNS');
      if (fr.status === 'fulfilled') for (const f of fr.value.friends || []) add(f.id, f.name, f.avatar, f.game ? `Friend · in ${f.game}` : f.online ? 'Friend · online' : 'Friend');
      return [...out.values()];
    }

    async function search(q) {
      st.picker.q = q;
      if (q.trim().length < 2) { st.picker.results = null; render(); return; }
      st.picker.loading = true; render();
      try {
        const r = await call('GET', '/friends/search?q=' + encodeURIComponent(q.trim()));
        if (st.picker && st.picker.q === q) st.picker.results = r.players.map((p) => ({ ...p, where: p.relation === 'friend' ? 'Friend' : '' }));
      } catch (e) { toast(err(e), 'bad'); }
      if (st.picker) { st.picker.loading = false; render(); }
    }

    // -------------------------------------------------------------- events
    root.addEventListener('click', async (e) => {
      const b = e.target.closest('[data-iv],[data-iv-pick],[data-iv-filter],[data-iv-equip],[data-iv-open],[data-iv-with],[data-iv-addall],[data-iv-add],[data-iv-remove]');
      if (!b || b.disabled) return;
      const k = b.dataset.iv;
      if (k === 'tab-items') { st.view = 'items'; render(); }
      else if (k === 'tab-trades') { st.view = 'trades'; render(); }
      else if (k === 'tab-catalog') { st.view = 'catalog'; render(); }
      else if (k === 'close-detail') { st.picked = null; render(); }
      else if (b.dataset.ivPick) { st.picked = b.dataset.ivPick === st.picked ? null : b.dataset.ivPick; render(); }
      else if (b.dataset.ivFilter) { st.filter = b.dataset.ivFilter; render(); }
      else if (b.dataset.ivEquip) {
        try {
          const r = await call('POST', '/inv/equip', { item: Number(b.dataset.ivEquip), equip: b.dataset.on === '1' });
          st.inv.items = r.items; render();
          toast(b.dataset.on === '1' ? 'Equipped. It shows in-game within a few seconds.' : 'Taken off.', 'ok');
        } catch (x) { toast(err(x), 'bad'); }
      }
      else if (k === 'new-trade' || k === 'trade-item') {
        st.view = 'trades';
        st.picker = { q: '', suggest: [], loading: true, item: k === 'trade-item' ? b.dataset.item : null };
        render();
        const s = await suggestions();
        if (st.picker) { st.picker.suggest = s; st.picker.loading = false; render(); }
      }
      else if (k === 'close-picker') { st.picker = null; render(); }
      else if (b.dataset.ivWith) startTrade(b.dataset.ivWith, st.picker && st.picker.item);
      else if (b.dataset.ivOpen) openTrade(b.dataset.ivOpen);
      else if (k === 'back') { st.view = 'trades'; st.trade = null; st.tradeJson = ''; clearTimeout(tradeTimer); await loadInv(); render(); }
      else if (b.dataset.ivAddall || b.dataset.ivAdd) {
        const key = b.dataset.ivAddall || b.dataset.ivAdd;
        const inThis = new Set(st.trade.me.items.map((i) => i.id));
        const free = st.inv.items.filter((i) => i.kind + ':' + i.variant === key && !inThis.has(i.id) && !i.inTrade && i.tradable).sort((x, y) => y.serial - x.serial);
        if (!free.length) { toast('None of those left to put in.', 'bad'); return; }
        tradeAct('items', { add: (b.dataset.ivAddall ? free : free.slice(0, 1)).map((i) => i.id) });
      }
      else if (b.dataset.ivRemove) {
        const mine = st.trade.me.items.filter((i) => i.kind + ':' + i.variant === b.dataset.ivRemove).sort((x, y) => x.serial - y.serial);
        if (mine.length) tradeAct('items', { remove: [mine[mine.length - 1].id] });
      }
      else if (k === 'ready') tradeAct('ready', { ready: !st.trade.me.ready, version: st.trade.version });
      else if (k === 'accept') tradeAct('accept', { version: st.trade.version });
      else if (k === 'cancel-trade') tradeAct('cancel');
    });
    let searchTimer = 0;
    root.addEventListener('input', (e) => {
      if (e.target.closest('.inv-pick')) { clearTimeout(searchTimer); const q = e.target.value; searchTimer = setTimeout(() => search(q), 300); }
    });
    root.addEventListener('submit', (e) => { e.preventDefault(); if (e.target.dataset.ivForm === 'pick') search(e.target.q.value); });

    // ---------------------------------------------------------------- start
    (async () => {
      render();
      await loadInv();
      if (opts.tradeId) { await openTrade(opts.tradeId); return refreshList(); }
      if (opts.startWith && st.inv) { await startTrade(opts.startWith); return refreshList(); }
      render();
      refreshList();
    })();

    return { destroy() { alive = false; clearTimeout(tradeTimer); clearTimeout(listTimer); root.innerHTML = ''; } };
  }

  window.KTInv = { mount };
})();
