'use strict';

/* global hns, esc, when, view, route, cleanError */

// Admin login and admin page. Every action is checked again by the KAYTOS
// service, so hiding a button here is only for clarity, never for security.

let adminUser = null;

const ROLE_LABEL = { owner: 'Owner', admin: 'Admin', watcher: 'Watcher' };
const BAN_LENGTHS = [['30', '30 minutes'], ['60', '1 hour'], ['1440', '1 day'], ['10080', '7 days'], ['43200', '30 days'], ['0', 'Permanent']];
const ACTION_LABEL = {
  kick: 'Kicked', slay: 'Slew', slap: 'Slapped', ban: 'Banned', unban: 'Unbanned', map: 'Changed map to', tj_map: 'Trick Jump: changed map to', 'tj_admin-add': 'Trick Jump: made admin', 'tj_admin-remove': 'Trick Jump: removed admin',
  'tj_trick-delete': 'Trick Jump: deleted trick', 'tj_replay-delete': 'Trick Jump: deleted replay of', 'tj_time-delete': 'Trick Jump: removed times of',
  'whitelist-add': 'Whitelisted', 'whitelist-remove': 'Removed from whitelist',
  'admin-add': 'Made in-game admin', 'admin-remove': 'Removed in-game admin',
  'login-add': 'Created admin login', 'login-change': 'Changed admin login', 'login-remove': 'Removed admin login',
  'panel-setup': 'Set up the admin page'
};

const ICON_LOCK = '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V7a4 4 0 0 1 8 0v4"/></svg>';

function unixWhen(sec) {
  return sec ? when(new Date(sec * 1000).toISOString()) : '';
}

function perm(p) {
  if (p === 'tricks' && !(adminUser && adminUser.perms && adminUser.perms.includes('tricks'))) {
    // logins from before this permission existed: admins and owners have it
    return Boolean(adminUser && (adminUser.role === 'admin' || adminUser.role === 'owner'));
  }
  return Boolean(adminUser && adminUser.perms && adminUser.perms.includes(p));
}

// While CS:GO is picked, the server parts of the panel work on the CS:GO server.
const GAME_ADMIN = /^\/(overview|kick|slay|ban|unban|map|bans|commands|whitelist|admins|ratings\/reset)(\/|$)/;
const onCsgo = () => typeof game !== 'undefined' && game === 'csgo';

async function call(method, path, body) {
  if (onCsgo() && GAME_ADMIN.test(path)) path = '/csgo' + path;
  try {
    return await hns.admin.call(method, path, body);
  } catch (err) {
    const msg = cleanError(err);
    if (/log in/i.test(msg) || /no longer has access/i.test(msg)) {
      adminUser = null;
      await refreshAdminLink();
      location.hash = '#/login';
    }
    throw new Error(msg);
  }
}

// ---------------------------------------------------------------------------
// Sidebar link, toasts and dialogs
// ---------------------------------------------------------------------------

async function refreshAdminLink() {
  const box = document.getElementById('admin-link');
  const nav = document.getElementById('nav-admin');
  let st = { available: false, user: null };
  try { st = await hns.admin.status(); } catch { /* keep logged out */ }
  if (st.user) {
    adminUser = { ...st.user, perms: (adminUser && adminUser.username === st.user.username && adminUser.perms) || st.user.perms || [] };
  } else {
    adminUser = null;
  }
  nav.hidden = !adminUser;
  if (adminUser) {
    box.innerHTML = `<div class="small">Signed in as <b>${esc(adminUser.username)}</b> · ${esc(ROLE_LABEL[adminUser.role] || adminUser.role)}</div>
      <button class="linkbtn" type="button" id="admin-logout">Log out</button>`;
    document.getElementById('admin-logout').addEventListener('click', async () => {
      await hns.admin.logout();
      adminUser = null;
      await refreshAdminLink();
      if ((location.hash || '').startsWith('#/admin')) location.hash = '#/home';
      toast('Logged out.');
    });
  } else {
    box.innerHTML = `<a class="linkbtn" href="#/login">${ICON_LOCK}Admin login</a>`;
  }
}

function toast(text, kind = 'info') {
  const box = document.getElementById('toasts');
  const el = document.createElement('div');
  el.className = 'toast ' + kind;
  el.setAttribute('role', kind === 'bad' ? 'alert' : 'status');
  el.textContent = text;
  box.appendChild(el);
  setTimeout(() => el.remove(), kind === 'bad' ? 8000 : 5000);
}

// A small form in a dialog. Resolves with the values, or null if cancelled.
function ask({ title, text = '', fields = [], submit = 'OK', danger = false }) {
  const dlg = document.getElementById('dialog');
  const inputs = fields.map((f) => {
    const id = 'dlg-' + f.name;
    let control;
    if (f.type === 'select') {
      control = `<select id="${id}" name="${esc(f.name)}">${f.options.map(([v, l]) => `<option value="${esc(v)}"${String(v) === String(f.value) ? ' selected' : ''}>${esc(l)}</option>`).join('')}</select>`;
    } else {
      control = `<input id="${id}" name="${esc(f.name)}" type="${f.type === 'password' ? 'password' : 'text'}" value="${esc(f.value || '')}" placeholder="${esc(f.placeholder || '')}" ${f.required ? 'required' : ''} maxlength="${f.max || 128}" autocomplete="off" spellcheck="false">`;
    }
    return `<div class="field"><label for="${id}">${esc(f.label)}</label>${control}</div>`;
  }).join('');
  dlg.innerHTML = `
    <form method="dialog" class="dialog-form">
      <h2>${esc(title)}</h2>
      ${text ? `<p class="sub">${esc(text)}</p>` : ''}
      ${inputs}
      <div class="actions">
        <button class="btn ${danger ? 'danger' : 'primary'}" type="submit" value="ok">${esc(submit)}</button>
        <button class="btn ghost" type="button" data-cancel>Cancel</button>
      </div>
    </form>`;
  return new Promise((resolve) => {
    const form = dlg.querySelector('form');
    let done = false;
    const finish = (value) => {
      if (done) return;
      done = true;
      if (dlg.open) dlg.close();
      resolve(value);
    };
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      finish(Object.fromEntries(new FormData(form).entries()));
    });
    dlg.querySelector('[data-cancel]').addEventListener('click', () => finish(null));
    dlg.addEventListener('close', () => finish(null), { once: true });
    dlg.showModal();
    const first = dlg.querySelector('input, select');
    (first || dlg.querySelector('button')).focus();
  });
}

// Panel actions run on the server within a few seconds; report how it went.
async function track(commandId, label, base = '/commands/') {
  toast(`${label}: sent to the server…`);
  for (let i = 0; i < 10; i++) {
    await new Promise((r) => setTimeout(r, 2000));
    let c;
    try { c = await call('GET', base + commandId); } catch { return; }
    if (c.status === 'done') { toast(`${label}: ${c.result || 'done'}.`, 'ok'); return; }
    if (c.status === 'failed' || c.status === 'expired') { toast(`${label}: ${c.result || 'failed'}.`, 'bad'); return; }
  }
  toast(`${label}: the server has not picked it up yet. It runs as soon as the server checks in.`, 'bad');
}

async function act(fn, okText) {
  try {
    const res = await fn();
    if (okText) toast(okText, 'ok');
    return res;
  } catch (err) {
    toast(err.message, 'bad');
    return null;
  }
}

// ---------------------------------------------------------------------------
// Login
// ---------------------------------------------------------------------------

async function screenLogin() {
  const st = await hns.admin.status();
  if (st.user) {
    location.hash = '#/admin';
    return;
  }
  if (!st.available) {
    view.innerHTML = `
      <div class="page-head"><div class="titles"><h1>Admin login</h1></div></div>
      <section class="card form"><div class="field"><label>Not available yet</label>
      <span class="hint">The admin page needs the KAYTOS service. Once it is set up, logging in works here.</span></div></section>`;
    return;
  }
  const setup = await hns.admin.setupStatus();
  const owner = setup.needsOwner;

  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>${owner ? 'Create the owner account' : 'Admin login'}</h1>
      <div class="sub">${owner ? (setup.codeFrom === 'console'
        ? 'First time setup. To get the setup code, open your game server\'s console (ZAP panel → Console) and type <b>kt_setupcode</b>.'
        : 'First time setup. Enter the setup key from the KAYTOS service settings.') : 'For server admins. Your login is personal; do not share it.'}</div></div></div>
    <form class="card form" id="login" autocomplete="off" style="max-width:460px">
      ${owner ? `<div class="field"><label for="setupKey">Setup code</label><input id="setupKey" name="setupKey" required placeholder="XXXX-XXXX-XXXX" autocomplete="off" spellcheck="false"></div>` : ''}
      <div class="field"><label for="username">Username</label><input id="username" name="username" required maxlength="32" spellcheck="false" autocomplete="username"></div>
      <div class="field"><label for="password">Password</label><input id="password" name="password" type="password" required maxlength="128" autocomplete="${owner ? 'new-password' : 'current-password'}">
        ${owner ? '<span class="hint">At least 8 characters.</span>' : ''}</div>
      <div class="actions">
        <button class="btn primary" type="submit">${owner ? 'Create owner and log in' : 'Log in'}</button>
        <span class="result" id="login-result" role="status"></span>
      </div>
    </form>`;

  const form = document.getElementById('login');
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    const out = document.getElementById('login-result');
    const body = Object.fromEntries(new FormData(form).entries());
    out.className = 'result';
    out.textContent = owner ? 'Creating…' : 'Logging in…';
    try {
      adminUser = owner ? await hns.admin.setup(body) : await hns.admin.login(body);
      await refreshAdminLink();
      location.hash = '#/admin';
    } catch (err) {
      out.className = 'result bad';
      out.textContent = cleanError(err);
    }
  });
  document.getElementById(owner ? 'setupKey' : 'username').focus();
}

// ---------------------------------------------------------------------------
// Admin page
// ---------------------------------------------------------------------------

const TABS = [
  ['players', 'Players', 'view'],
  ['bans', 'Bans', 'view'],
  ['whitelist', 'Whitelist', 'view'],
  ['admins', 'In-game admins', 'view'],
  ['logins', 'Admin logins', 'users'],
  ['tj', 'Trick Jump', 'view'],
  ['csgo', 'CS:GO', 'view'],
  ['history', 'History', 'view']
];

async function screenAdmin(tab) {
  if (!adminUser) {
    location.hash = '#/login';
    return;
  }
  // The overview also tells us the user's current role and permissions.
  const ov = await call('GET', '/overview');
  adminUser = { ...adminUser, ...ov.me };
  await refreshAdminLink();
  if (!TABS.some(([key, , p]) => key === tab && perm(p))) tab = 'players';

  const tabs = TABS.filter(([, , p]) => perm(p)).map(([key, label]) =>
    `<a class="tab${key === tab ? ' on' : ''}" role="tab" aria-selected="${key === tab}" href="#/admin/${key}">${esc(label)}</a>`).join('');

  view.innerHTML = `
    <div class="page-head"><div class="titles"><h1>Admin</h1>
      <div class="sub">Signed in as ${esc(adminUser.username)} · ${esc(ROLE_LABEL[adminUser.role] || adminUser.role)} · ${onCsgo() ? 'CS:GO server' : 'CS 1.6 server'}</div></div>
      <button class="btn ghost" type="button" id="admin-refresh">Refresh</button></div>
    <div class="tabs" role="tablist" aria-label="Admin sections">${tabs}</div>
    <div id="admin-body" style="display:flex;flex-direction:column;gap:20px"><div class="loading">Loading…</div></div>`;
  document.getElementById('admin-refresh').addEventListener('click', () => route());

  const body = document.getElementById('admin-body');
  const render = { players: tabPlayers, bans: tabBans, whitelist: tabWhitelist, admins: tabAdmins, logins: tabLogins, tj: tabTj, csgo: tabCsgo, history: tabHistory }[tab];
  await render(body, ov);
}

function emptyRow(text) {
  return `<div class="empty">${esc(text)}</div>`;
}

// --- Players ---------------------------------------------------------------

async function tabPlayers(body, ov) {
  const live = ov.live;
  const mapCard = perm('map') && ov.maps.length ? `
    <section class="card form inline" aria-label="Change map">
      <div class="field grow"><label for="map-pick">Change map</label>
        <select id="map-pick">${ov.maps.map((m) => `<option value="${esc(m.name)}"${live && live.map === m.name ? ' selected' : ''}>${esc(m.name)}${m.category ? ' · ' + esc(m.category) : ''}</option>`).join('')}</select></div>
      <button class="btn primary" type="button" id="map-go">Change map</button>
    </section>` : '';

  const rows = live && live.online.length ? live.online.map((p) => `
    <div class="row arow arow-players">
      <span class="who-sm"><a class="ellipsis" href="#/player/${encodeURIComponent(p.id)}" style="font-weight:600">${esc(p.name)}</a>
        <span class="steam">${esc(p.id)}</span></span>
      <span>${p.team ? `<span class="chip ${p.team === 'A' ? 'a' : 'b'}">Team ${esc(p.team)}</span>` : '<span class="chip">Spectator</span>'}</span>
      <span>${p.whitelisted ? '<span class="pill on">Whitelisted</span>' : '<span class="pill off">Not whitelisted</span>'}</span>
      <span class="btns">
        ${perm('kick') ? `<button class="btn sm ghost" data-kick="${esc(p.id)}" data-name="${esc(p.name)}">Kick</button>` : ''}
        ${perm('slay') ? `<button class="btn sm ghost" data-slay="${esc(p.id)}" data-name="${esc(p.name)}">Slay</button>` : ''}
        ${perm('ban') ? `<button class="btn sm danger" data-ban="${esc(p.id)}" data-name="${esc(p.name)}">Ban</button>` : ''}
        ${perm('whitelist') && !p.whitelisted ? `<button class="btn sm ghost" data-wl="${esc(p.id)}" data-name="${esc(p.name)}">Whitelist</button>` : ''}
      </span>
    </div>`).join('') : emptyRow(live ? 'Nobody is on the server right now.' : 'The server is not reporting right now. It may be offline, or KaytosCore is not running yet.');

  let ownerCard = '';
  if (perm('users')) {
    const st = await call('GET', '/settings');
    ownerCard = `
    <form class="card form inline" id="addr-form" autocomplete="off">
      <div class="field grow"><label for="addr">Server address for the Join button</label>
        <input id="addr" name="serverAddress" value="${esc(st.serverAddress)}" placeholder="123.45.67.89:27015" spellcheck="false"></div>
      <button class="btn ghost" type="submit">Save</button>
    </form>
    <section class="card form inline" aria-label="Ranked">
      <div class="field grow"><label>Ranked</label>
        <span class="hint">Start every rating over from 1000 and count all saved mixes again, oldest first. Use this if the rating rules change.</span></div>
      <button class="btn danger" type="button" id="rank-reset">Recalculate ratings</button>
    </section>`;
  }

  const q = ov.queueMix;
  const QSTATE = { draw: 'drawing captains', picking: 'captains picking', banning: 'map bans', side: 'side coin flip', server: 'waiting on the server', playing: 'being played' };
  const qCard = q ? `
    <section class="card form inline" aria-label="Queue mix">
      <div class="field grow"><label>Queue mix #${esc(q.id)}</label>
        <span class="hint">${esc(QSTATE[q.state] || q.state)}${q.map ? ' · ' + esc(q.map) : ''}. While it runs, only its 10 players (and admins) can join the server.</span></div>
      ${perm('kick') ? '<button class="btn danger" type="button" id="qmix-cancel">Cancel queue mix</button>' : ''}
    </section>` : '';
  body.innerHTML = `
    ${qCard}
    ${mapCard}
    <section class="card list" aria-label="Players online">
      <div class="card-head"><h2>On the server${live ? ` · ${esc(live.players)} / ${esc(live.maxPlayers)}` : ''}</h2>
        <span class="small">${live ? 'Map ' + esc(live.map) : ''}</span></div>
      ${rows}
    </section>
    ${ownerCard}`;
  const qBtn = document.getElementById('qmix-cancel');
  if (qBtn) {
    qBtn.addEventListener('click', async () => {
      if (!await ask({ title: 'Cancel queue mix #' + q.id + '?', text: 'The mix stops and the server opens for everyone again. Players are told in the client.', submit: 'Cancel mix', danger: true })) return;
      try {
        await call('POST', '/qmatch/cancel');
        toast('Queue mix canceled.', 'ok');
        route();
      } catch (err) {
        toast(cleanError(err), 'bad');
      }
    });
  }

  const addrForm = document.getElementById('addr-form');
  if (addrForm) {
    addrForm.addEventListener('submit', async (e) => {
      e.preventDefault();
      await act(() => call('POST', '/settings', Object.fromEntries(new FormData(addrForm).entries())), 'Saved. Players see it the next time Home loads.');
    });
  }

  const rankReset = document.getElementById('rank-reset');
  if (rankReset) {
    rankReset.addEventListener('click', async () => {
      const ok = await ask({
        title: 'Recalculate all ratings?',
        text: 'Every player goes back to 1000 and all saved mixes are counted again. This takes a minute or two and cannot be undone.',
        submit: 'Recalculate'
      });
      if (!ok) return;
      await act(() => call('POST', '/ratings/reset'), 'Ratings are being recalculated.');
    });
  }

  const go = document.getElementById('map-go');
  if (go) {
    go.addEventListener('click', async () => {
      const map = document.getElementById('map-pick').value;
      const ok = await ask({ title: 'Change map?', text: `Everyone on the server moves to ${map} in 3 seconds.`, submit: 'Change map' });
      if (!ok) return;
      const res = await act(() => call('POST', '/map', { map }));
      if (res) track(res.commandId, 'Map change');
    });
  }

  body.addEventListener('click', async (e) => {
    const b = e.target.closest('button');
    if (!b) return;
    const name = b.dataset.name;
    if (b.dataset.kick) {
      const v = await ask({ title: `Kick ${name}?`, fields: [{ name: 'reason', label: 'Reason (shown to the player)', placeholder: 'Kicked by an admin' }], submit: 'Kick' });
      if (!v) return;
      const res = await act(() => call('POST', '/kick', { steamid: b.dataset.kick, reason: v.reason }));
      if (res) track(res.commandId, `Kick ${name}`);
    } else if (b.dataset.slay) {
      const v = await ask({ title: `Slay ${name}?`, submit: 'Slay' });
      if (!v) return;
      const res = await act(() => call('POST', '/slay', { steamid: b.dataset.slay }));
      if (res) track(res.commandId, `Slay ${name}`);
    } else if (b.dataset.ban) {
      const v = await banDialog(name);
      if (!v) return;
      const res = await act(() => call('POST', '/ban', { steamid: b.dataset.ban, name, minutes: Number(v.minutes), reason: v.reason }));
      if (res) track(res.commandId, `Ban ${name}`);
    } else if (b.dataset.wl) {
      const res = await act(() => call('POST', '/whitelist', { steamid: b.dataset.wl, name }), `${name} is now whitelisted.`);
      if (res) route();
    }
  });
}

// --- Trick Jump server ---------------------------------------------------------
// Three parts: Tricks (organized by map: delete tricks, records, replays),
// Server (map change, who is on) and Admins (TAdmins / admins).
let tjAdm = { view: 'tricks', map: '', q: '' };

// CS:GO server: its address (shown on the CS:GO pages and used by the queue), the queue's
// map pool, and stopping a stuck CS:GO queue mix.
async function tabCsgo(body) {
  const d = await call('GET', '/csgo/settings');
  const canEdit = perm('users');
  body.innerHTML = `
    <section class="card" style="padding:18px;display:flex;flex-direction:column;gap:14px">
      <div><h2 style="margin:0">CS:GO server</h2>
        <div class="sub">The CS:GO HNS mix server: the KAYTOS queue sends picked players here. Install the CS:GO plugins (kaytos_mix and kaytos_core) on it first.</div></div>
      <label class="field"><span class="overline">Server address</span>
        <input class="input" id="cg-addr" placeholder="123.45.67.89:27015" value="${esc(d.serverAddress)}"${canEdit ? '' : ' disabled'}></label>
      <label class="field"><span class="overline">Queue maps (empty = the maps the server reports)</span>
        <input class="input" id="cg-maps" placeholder="mixk_brickworld_kaytos, brick_virtual_kaytos, hns_sunset_sway-2_kaytos" value="${esc((d.queueMaps || '').split(',').join(', '))}"${canEdit ? '' : ' disabled'}></label>
      ${canEdit ? '<div class="actions"><button class="btn primary" type="button" id="cg-save">Save</button></div>' : ''}
    </section>
    <section class="card" style="padding:18px;display:flex;flex-direction:column;gap:10px">
      <div><h2 style="margin:0">CS:GO queue mix</h2><div class="sub">Stops the CS:GO queue mix that is running now (picks, bans or on the server).</div></div>
      <div class="actions"><button class="btn danger" type="button" id="cg-cancel">Cancel CS:GO queue mix</button></div>
    </section>`;
  const save = body.querySelector('#cg-save');
  if (save) save.addEventListener('click', async () => {
    try {
      await call('POST', '/csgo/settings', { serverAddress: body.querySelector('#cg-addr').value.trim(), queueMaps: body.querySelector('#cg-maps').value });
      toast('CS:GO settings saved.', 'ok');
    } catch (err) { toast(cleanError(err), 'bad'); }
  });
  body.querySelector('#cg-cancel').addEventListener('click', async () => {
    try {
      const r = await call('POST', '/csgo/qmatch/cancel');
      toast(r && r.id ? `CS:GO queue mix #${r.id} canceled.` : 'No CS:GO queue mix is running.', 'ok');
    } catch (err) { toast(cleanError(err), 'bad'); }
  });
}

async function tabTj(body) {
  const d = await call('GET', '/tj');
  const live = d.live;
  const canTricks = perm('tricks');
  const TJ_ROLE = { tadmin: 'TAdmin', admin: 'Admin' };

  // every map that has triggers or tricks, current map first
  const mapNames = [...new Set([...(d.maps || []).map((m) => m.name), ...(d.tricks || []).map((t) => t.map)])];
  const tricksOn = (m) => (d.tricks || []).filter((t) => t.map === m);
  mapNames.sort((a, b) => (live && a === live.map ? -1 : live && b === live.map ? 1 : tricksOn(b).length - tricksOn(a).length || a.localeCompare(b)));
  if (!mapNames.includes(tjAdm.map)) tjAdm.map = mapNames.find((m) => tricksOn(m).length) || mapNames[0] || '';

  const views = [['tricks', 'Tricks by map', (d.tricks || []).length], ['server', 'Server & map', live ? `${live.players}/${live.maxPlayers}` : ''], ['admins', 'Admins', d.admins.length], ['hats', 'Items & trades', (d.hats || []).length]];

  const trickRow = (t) => `
    <div class="row arow arow-tjtrick2" data-tjtrick-row="${esc(t.id)}" data-find="${esc((t.name + ' ' + t.route).toLowerCase())}" style="--tc:${tjColor(t.tier)}">
      <span class="tj-tno">${esc(t.tier)}</span>
      <span class="who-sm"><span class="ellipsis" style="font-weight:600">${esc(t.name)}</span><span class="steam ellipsis">${esc(t.route)}</span></span>
      <span class="muted">${t.runs ? `${esc(t.runs)} ${t.runs === 1 ? 'run' : 'runs'} · ${esc(t.players)} ${t.players === 1 ? 'player' : 'players'}` : 'No runs yet'}</span>
      <span>${t.best != null ? `#1 <b>${esc(tjTime(t.best))}</b>` : '<span class="muted">No record</span>'}
        ${t.replay ? ' <span class="pill on" title="Replay of the #1 run">Replay</span>' : ''}</span>
      <span class="btns">
        <button class="btn sm ghost" data-tjtimes="${esc(t.id)}">Records</button>
        ${canTricks ? `<button class="btn sm danger" data-tjtrickrm="${esc(t.id)}" data-name="${esc(t.name)}">Delete</button>` : ''}
      </span>
    </div>
    <div class="tj-times" id="tj-times-${esc(t.id)}" hidden></div>`;

  const viewTricks = () => {
    const side = mapNames.map((m) => {
      const n = tricksOn(m).length;
      const info = (d.maps || []).find((x) => x.name === m);
      return `<button type="button" class="tj-mapbtn${m === tjAdm.map ? ' on' : ''}" data-tjmap="${esc(m)}">
        <span class="ellipsis">${esc(m)}</span>
        <span class="tj-mapmeta">${live && live.map === m ? '<span class="dot"></span>' : ''}${n ? `${n}` : info && !info.triggers ? 'no triggers' : '0'}</span>
      </button>`;
    }).join('');
    const list = tricksOn(tjAdm.map);
    const runs = list.reduce((a, t) => a + (t.runs || 0), 0);
    const reps = list.filter((t) => t.replay).length;
    const groups = [1, 2, 3, 4, 5, 6, 7, 8, 9].map((tier) => {
      const g = list.filter((t) => t.tier === tier);
      return g.length ? `<div class="tj-sub" data-group style="--tc:${tjColor(tier)}">${tjTier(tier)}<span>${g.length} ${g.length === 1 ? 'trick' : 'tricks'}</span></div>${g.map(trickRow).join('')}` : '';
    }).join('');
    return `
      <div class="tj-org">
        <aside class="card tj-mapside" aria-label="Maps">
          <div class="overline" style="padding:4px 8px 8px">Maps</div>
          ${side || '<div class="empty">No maps yet.</div>'}
        </aside>
        <section class="card list tj-orglist" aria-label="Tricks on ${esc(tjAdm.map)}">
          <div class="card-head">
            <div style="display:flex;flex-direction:column;gap:2px;min-width:0"><h2 class="ellipsis">${esc(tjAdm.map || 'No map')}</h2>
              <span class="small">${list.length} ${list.length === 1 ? 'trick' : 'tricks'} · ${runs} runs · ${reps} ${reps === 1 ? 'replay' : 'replays'}${live && live.map === tjAdm.map ? ' · playing now' : ''}</span></div>
            <div style="display:flex;gap:8px;align-items:center">
              <label class="tj-search sm">${ICON_SEARCH}<input id="tjadm-q" type="search" placeholder="Search" value="${esc(tjAdm.q)}" autocomplete="off" spellcheck="false"></label>
              ${perm('map') && tjAdm.map && !(live && live.map === tjAdm.map) ? `<button class="btn sm ghost" type="button" data-tjgomap="${esc(tjAdm.map)}">Play this map</button>` : ''}
            </div>
          </div>
          ${groups || emptyRow('No tricks on this map yet. TAdmins make them in game with /tadmin.')}
          <div class="tj-note">${canTricks ? '<b>Records</b> opens the times for a trick: remove a player\'s times or the #1 replay. <b>Delete</b> removes the trick with all its times and its replay.' : 'Your role can look, not change.'}</div>
        </section>
      </div>`;
  };

  const viewServer = () => {
    const opt = (m) => {
      const note = m.tricks ? `${m.tricks} ${m.tricks === 1 ? 'trick' : 'tricks'}` : m.triggers ? 'triggers ready, no tricks yet' : 'no triggers yet';
      return `<option value="${esc(m.name)}"${live && live.map === m.name ? ' selected' : ''}>${esc(m.name)} · ${esc(note)}</option>`;
    };
    const mapCard = perm('map') ? (d.maps.length ? `
      <section class="card form inline" aria-label="Change Trick Jump map">
        <div class="field grow"><label for="tj-map-pick">Change map on the Trick Jump server</label>
          <span class="hint">Rounds never end on the Trick Jump server, so the map only changes from here or in game with amx_map.</span>
          <select id="tj-map-pick">${d.maps.map(opt).join('')}</select></div>
        <button class="btn primary" type="button" id="tj-map-go">Change map</button>
      </section>` : emptyRow('No maps reported yet. The list fills in once the Trick Jump server has started with the plugin.')) : '';
    const rows = live && live.online.length ? live.online.map((p) => `
      <div class="row arow arow-tj">
        <span class="who-sm"><a class="ellipsis" href="#/player/${encodeURIComponent(p.id)}" style="font-weight:600">${esc(p.name)}</a><span class="steam">${esc(p.id)}</span></span>
        <span class="muted">${p.spot ? 'On ' + esc(p.spot) : ''}</span>
      </div>`).join('') : emptyRow(live ? 'Nobody is on the Trick Jump server right now.' : 'The Trick Jump server is not reporting right now.');
    return `${mapCard}
      <section class="card list" aria-label="Trick Jump players online">
        <div class="card-head"><h2>On the server${live ? ` · ${esc(live.players)} / ${esc(live.maxPlayers)}` : ''}</h2><span class="small">${live ? 'Map ' + esc(live.map) : ''}</span></div>
        ${rows}
      </section>`;
  };

  const viewAdmins = () => {
    const adminForm = perm('admins') ? `
      <form class="card form inline" id="tjadm-form" autocomplete="off">
        <div class="field grow"><label for="tjadm-steam">SteamID or Steam profile link</label><input id="tjadm-steam" name="steamid" required placeholder="STEAM_0:1:12345678" spellcheck="false"></div>
        <div class="field"><label for="tjadm-name">Name</label><input id="tjadm-name" name="name" maxlength="64"></div>
        <div class="field"><label for="tjadm-role">Role</label><select id="tjadm-role" name="role"><option value="tadmin">TAdmin · makes tricks</option><option value="admin">Admin · TAdmin + kick, ban, map</option></select></div>
        <button class="btn primary" type="submit">Add</button>
      </form>` : '';
    const adminRows = d.admins.map((a) => `
      <div class="row arow arow-admins">
        <span class="who-sm"><span class="ellipsis" style="font-weight:600">${esc(a.name || 'No name')}</span><span class="steam">${esc(a.steamid)}</span></span>
        <span><span class="pill${a.role === 'admin' ? ' on' : ''}">${esc(TJ_ROLE[a.role] || a.role)}</span></span>
        <span class="muted">${esc(a.addedBy)} · ${esc(unixWhen(a.created))}</span>
        <span class="btns">${perm('admins') ? `<button class="btn sm ghost" data-tjadmrm="${esc(a.steamid)}" data-name="${esc(a.name || a.steamid)}">Remove</button>` : ''}</span>
      </div>`).join('') || emptyRow('No Trick Jump admins from the panel yet. Admins in the server\'s users.ini still work too.');
    return `${adminForm}
      <section class="card list" aria-label="Trick Jump admins">
        <div class="card-head"><h2>Trick Jump admins</h2><span class="small">Applied on the Trick Jump server within a minute</span></div>
        ${adminRows}
      </section>`;
  };

  const HAT_HEX = { 'pack-rainbow': 'linear-gradient(180deg,#e8483f,#f5d040,#4ccf62,#3f7fe8,#9b5de5)', 'pack-unique': 'linear-gradient(180deg,#18a058,#c8ced4)', 'pack-shell': 'radial-gradient(circle,#b8cc80,#5a7a36)', 'mask-gas': 'radial-gradient(circle,#7dff6a 0 30%,#222 32%)', unique: 'repeating-linear-gradient(90deg,#18a058 0 4px,#c8ced4 4px 8px)', red: '#e8483f', yellow: '#f5d040', green: '#4ccf62', blue: '#3f7fe8', purple: '#9b5de5', white: '#f2f2f2', black: '#2b2b30', rainbow: 'linear-gradient(90deg,#e8483f,#f5d040,#4ccf62,#3f7fe8,#9b5de5)', gold: 'linear-gradient(135deg,#f9e27d,#c9952c)', all: 'conic-gradient(#e8483f,#f5d040,#4ccf62,#3f7fe8,#9b5de5,#e8483f)' };
  const CAPE_HEX = { blue: '#245cd6', red: '#ce2626', green: '#28a040' };
  const CAPE_EMB = { knife: 'Knife', nade: 'Grenade', jumper: 'Jumper' };
  const itemName = (c) => {
    if (c === 'all') return 'Everything';
    if (c === 'pack-rainbow') return 'Rainbow backpack';
    if (c === 'pack-unique') return 'Unique backpack';
    if (c === 'pack-shell') return 'Unique turtle shell';
    if (c === 'mask-gas') return 'Unique gas mask';
    const m = /^cape-(\w+)-(\w+)$/.exec(c);
    if (m) return `${m[1][0].toUpperCase() + m[1].slice(1)} cape · ${CAPE_EMB[m[2]] || m[2]}`;
    return `${c[0].toUpperCase() + c.slice(1)} hat`;
  };
  const hatDot = (c) => {
    const m = /^cape-(\w+)-/.exec(c);
    if (m) return `<span class="hat-dot cape" style="background:#f7f7f4;border:3px solid ${CAPE_HEX[m[1]] || '#888'}" title="${esc(itemName(c))}"></span>`;
    return `<span class="hat-dot" style="background:${HAT_HEX[c] || '#888'}" title="${esc(itemName(c))}"></span>`;
  };
  const viewHats = () => {
    const colors = d.hatColors || ['red', 'yellow', 'green', 'blue', 'purple', 'white', 'black', 'rainbow', 'gold', 'unique'];
    const form = perm('admins') ? `
      <form class="card form inline" id="tjhat-form" autocomplete="off">
        <div class="field grow"><label for="tjhat-steam">SteamID or Steam profile link</label><input id="tjhat-steam" name="steamid" required placeholder="STEAM_0:1:12345678" spellcheck="false"></div>
        <div class="field"><label for="tjhat-name">Name</label><input id="tjhat-name" name="name" maxlength="64"></div>
        <div class="field"><label for="tjhat-color">Item</label><select id="tjhat-color" name="color">
          <optgroup label="Party hats">${colors.map((c) => `<option value="${c}">${itemName(c)}</option>`).join('')}</optgroup>
          <optgroup label="Capes">${(d.capes || []).map((c) => `<option value="${c}">${itemName(c)}</option>`).join('')}</optgroup>
          <optgroup label="Back items and masks">${(d.packs || []).map((c) => `<option value="${c}">${itemName(c)}</option>`).join('')}</optgroup>
          <option value="all">Everything (every hat and cape)</option></select></div>
        <div class="field" style="max-width:90px"><label for="tjhat-count">How many</label><input id="tjhat-count" name="count" type="number" min="1" max="50" value="1"></div>
        <div class="field grow"><label for="tjhat-reason">For what</label><input id="tjhat-reason" name="reason" maxlength="160" placeholder="Landed impossi first try"></div>
        <button class="btn primary" type="submit">Give</button>
      </form>` : '';
    // group rows by player
    const by = new Map();
    for (const h of d.hats || []) { if (!by.has(h.steamid)) by.set(h.steamid, []); by.get(h.steamid).push(h); }
    const rows = [...by.entries()].map(([steam, list]) => `
      <div class="row arow arow-hats">
        <span class="who-sm"><a class="ellipsis" href="#/player/${encodeURIComponent(steam)}" style="font-weight:600">${esc(list[0].name || steam)}</a><span class="steam">${esc(steam)}</span></span>
        <span class="hat-list">${[...list.reduce((m, h) => m.set(h.color, (m.get(h.color) || 0) + 1), new Map())].map(([color, n]) => `<span class="hat-chip">${hatDot(color)}${esc(itemName(color))}${n > 1 ? ` <b class="muted">×${n}</b>` : ''}${perm('admins') ? `<button type="button" class="hat-x" title="Take one back" data-hatrm="${esc(steam)}" data-color="${esc(color)}" data-name="${esc(list[0].name || steam)}">×</button>` : ''}</span>`).join('')}</span>
        <span class="muted ellipsis" title="${esc(list.map((h) => h.reason).filter(Boolean).join(' · '))}">${esc(list.map((h) => h.reason).filter(Boolean).join(' · ') || '')}</span>
      </div>`).join('') || emptyRow('Nobody has a hat or cape yet. Give one to someone who did something sick.');
    return `${form}
      <section class="card list" aria-label="Party hats">
        <div class="card-head"><h2>Items</h2><span class="small">Every item has its own number · players see them in /inventory and can trade them</span></div>
        ${rows}
      </section>
      <section class="card list" aria-label="Recent trades">
        <div class="card-head"><h2>Recent trades</h2><span class="small">Undo a trade if someone got scammed</span></div>
        <div id="tj-trades">${emptyRow('Loading…')}</div>
      </section>`;
  };

  const loadTrades = async () => {
    const box = document.getElementById('tj-trades');
    if (!box) return;
    try {
      const r = await call('GET', '/tj/items');
      const when = (t) => new Date(t * 1000).toLocaleString([], { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
      box.innerHTML = r.trades.map((t) => `
        <div class="row arow">
          <span class="muted">#${t.id} · ${esc(when(t.at))}</span>
          <span><b>${esc(t.a.name)}</b> gave ${esc(t.aItems.join(', ') || 'nothing')}</span>
          <span><b>${esc(t.b.name)}</b> gave ${esc(t.bItems.join(', ') || 'nothing')}</span>
          ${perm('admins') ? `<button class="btn ghost" type="button" data-tjrevert="${t.id}">Undo</button>` : ''}
        </div>`).join('') || emptyRow('No trades yet.');
    } catch (err) {
      box.innerHTML = emptyRow(cleanError(err));
    }
  };

  const paint = () => {
    const seg = views.map(([k, label, n]) => `<button type="button" class="${tjAdm.view === k ? 'on' : ''}" data-tjview="${k}">${esc(label)}${n !== '' ? ` <span class="tj-count">${esc(n)}</span>` : ''}</button>`).join('');
    body.innerHTML = `<nav class="seg tj-adm-seg" aria-label="Trick Jump admin">${seg}</nav>
      <div class="stack" id="tjadm-view">${tjAdm.view === 'server' ? viewServer() : tjAdm.view === 'admins' ? viewAdmins() : tjAdm.view === 'hats' ? viewHats() : viewTricks()}</div>`;
    wire();
    if (tjAdm.view === 'hats') loadTrades();
  };

  const filter = () => {
    const q = document.getElementById('tjadm-q');
    if (!q) return;
    const v = q.value.trim().toLowerCase();
    tjAdm.q = q.value;
    let group = null, has = false;
    const flush = () => { if (group) group.hidden = !has; };
    body.querySelectorAll('.tj-orglist > [data-group], .tj-orglist > .arow-tjtrick2').forEach((el) => {
      if (el.hasAttribute('data-group')) { flush(); group = el; has = false; return; }
      const hit = !v || el.dataset.find.includes(v);
      el.hidden = !hit;
      const box = el.nextElementSibling;
      if (!hit && box && box.classList.contains('tj-times')) box.hidden = true;
      if (hit) has = true;
    });
    flush();
  };

  function wire() {
    const q = document.getElementById('tjadm-q');
    if (q) { q.addEventListener('input', filter); if (tjAdm.q) filter(); }
    const go = document.getElementById('tj-map-go');
    if (go) {
      go.addEventListener('click', async () => {
        const map = document.getElementById('tj-map-pick').value;
        const ok = await ask({ title: 'Change the Trick Jump map?', text: `Everyone on the Trick Jump server moves to ${map} in 3 seconds.`, submit: 'Change map' });
        if (!ok) return;
        const res = await act(() => call('POST', '/tj/map', { map }));
        if (res) track(res.commandId, 'Trick Jump map change', '/tj/commands/');
      });
    }
    const hf = document.getElementById('tjhat-form');
    if (hf) {
      hf.addEventListener('submit', async (e) => {
        e.preventDefault();
        const res = await act(() => call('POST', '/tj/hats', Object.fromEntries(new FormData(hf).entries())), 'Given. It is in their inventory now.');
        if (res) route();
      });
    }
    const f = document.getElementById('tjadm-form');
    if (f) {
      f.addEventListener('submit', async (e) => {
        e.preventDefault();
        const res = await act(() => call('POST', '/tj/admins', Object.fromEntries(new FormData(f).entries())), 'Added. Applies on the Trick Jump server within a minute.');
        if (res) route();
      });
    }
  }

  body.addEventListener('click', async (e) => {
    const v = e.target.closest('[data-tjview]');
    if (v) { tjAdm.view = v.dataset.tjview; paint(); return; }
    const m = e.target.closest('[data-tjmap]');
    if (m) { tjAdm.map = m.dataset.tjmap; tjAdm.q = ''; paint(); return; }
    const gm = e.target.closest('[data-tjgomap]');
    if (gm) {
      const map = gm.dataset.tjgomap;
      const ok = await ask({ title: `Play ${map}?`, text: `Everyone on the Trick Jump server moves to ${map} in 3 seconds.`, submit: 'Change map' });
      if (!ok) return;
      const res = await act(() => call('POST', '/tj/map', { map }));
      if (res) track(res.commandId, 'Trick Jump map change', '/tj/commands/');
      return;
    }
    const rv = e.target.closest('[data-tjrevert]');
    if (rv) {
      const ok = await ask({ title: `Undo trade #${rv.dataset.tjrevert}?`, text: 'Every item goes back to the player who had it before the trade.', submit: 'Undo trade', danger: true });
      if (!ok) return;
      const res = await act(() => call('POST', '/tj/trades/' + encodeURIComponent(rv.dataset.tjrevert) + '/revert'), 'Trade undone.');
      if (res) route();
      return;
    }
    const hr = e.target.closest('[data-hatrm]');
    if (hr) {
      const c = hr.dataset.color;
      const ok = await ask({ title: `Take ${itemName(c)} from ${hr.dataset.name}?`, text: 'It disappears from their inventory (and from them in-game within seconds).', submit: 'Take it back', danger: true });
      if (!ok) return;
      const res = await act(() => call('DELETE', '/tj/hats/' + encodeURIComponent(hr.dataset.hatrm) + '/' + encodeURIComponent(c)), 'Taken back.');
      if (res) route();
      return;
    }
    if (await tjTrickClick(e)) return;
    const b = e.target.closest('[data-tjadmrm]');
    if (!b) return;
    const ok = await ask({ title: `Remove ${b.dataset.name} as Trick Jump admin?`, text: 'If they are on the server now, it applies when they rejoin.', submit: 'Remove', danger: true });
    if (!ok) return;
    const res = await act(() => call('DELETE', '/tj/admins/' + encodeURIComponent(b.dataset.tjadmrm)), 'Removed.');
    if (res) route();
  });

  paint();
}

// Opens the times of one trick under its row.
async function openTjTimes(id) {
  const box = document.getElementById('tj-times-' + id);
  if (!box) return;
  const t = await act(() => call('GET', '/tj/tricks/' + encodeURIComponent(id)));
  if (!t) return;
  const canTricks = perm('tricks');
  const rows = t.times.map((x) => `
    <div class="row arow arow-tjtime">
      <span class="rank-no">${esc(x.rank)}</span>
      <span class="who-sm"><a class="ellipsis" href="#/player/${encodeURIComponent(x.steamid)}" style="font-weight:600">${esc(x.name || x.steamid)}</a><span class="steam">${esc(x.steamid)}</span></span>
      <span><b>${esc(tjTime(x.best))}</b> <span class="muted">· ${esc(x.runs)} ${x.runs === 1 ? 'run' : 'runs'}</span>
        ${x.rank === 1 && t.replay ? '<span class="pill on">Replay</span>' : ''}</span>
      <span class="btns">${canTricks ? `<button class="btn sm ghost" data-tjtimerm="${esc(t.id)}" data-steam="${esc(x.steamid)}" data-name="${esc(x.name || x.steamid)}" data-rank="${esc(x.rank)}" data-trick="${esc(t.name)}">Remove</button>` : ''}</span>
    </div>`).join('') || emptyRow('Nobody has done this trick yet.');
  box.innerHTML = `
    <div class="tj-times-head">
      <span class="small">${t.replay ? `Replay of the #1 run: <b>${esc(t.replay.name)}</b> ${esc(tjTime(t.replay.timeMs))}` : 'No replay saved (one is saved when someone sets a new #1 time)'}</span>
      ${canTricks && t.replay ? `<button class="btn sm ghost" data-tjreprm="${esc(t.id)}" data-name="${esc(t.name)}">Delete replay</button>` : ''}
    </div>
    ${rows}`;
  box.hidden = false;
}

async function tjTrickClick(e) {
  const open = e.target.closest('[data-tjtimes]');
  if (open) {
    const box = document.getElementById('tj-times-' + open.dataset.tjtimes);
    if (box && !box.hidden) { box.hidden = true; return true; }
    await openTjTimes(open.dataset.tjtimes);
    return true;
  }
  const trm = e.target.closest('[data-tjtrickrm]');
  if (trm) {
    const ok = await ask({
      title: `Delete the trick ${trm.dataset.name}?`,
      text: 'It disappears from the server menu, the client and the leaderboard, and its replay is deleted. The runs stay in the database but no longer count anywhere.',
      submit: 'Delete trick', danger: true
    });
    if (!ok) return true;
    const res = await act(() => call('DELETE', '/tj/tricks/' + encodeURIComponent(trm.dataset.tjtrickrm)), 'Trick deleted.');
    if (res) { track(res.commandId, 'Delete trick', '/tj/commands/'); route(); }
    return true;
  }
  const tm = e.target.closest('[data-tjtimerm]');
  if (tm) {
    const first = tm.dataset.rank === '1';
    const ok = await ask({
      title: `Remove ${tm.dataset.name}'s times on ${tm.dataset.trick}?`,
      text: `Every run they have on this trick is deleted.${first ? ' They have the #1 time, so the #1 replay is deleted too and the next best time becomes #1.' : ''} This cannot be undone.`,
      submit: 'Remove times', danger: true
    });
    if (!ok) return true;
    const res = await act(() => call('DELETE', `/tj/tricks/${encodeURIComponent(tm.dataset.tjtimerm)}/times/${encodeURIComponent(tm.dataset.steam)}`), 'Times removed.');
    if (res) { track(res.commandId, 'Remove times', '/tj/commands/'); await openTjTimes(tm.dataset.tjtimerm); }
    return true;
  }
  const rp = e.target.closest('[data-tjreprm]');
  if (rp) {
    const ok = await ask({
      title: `Delete the replay of ${rp.dataset.name}?`,
      text: 'The #1 time stays. A new replay is saved the next time someone beats it.',
      submit: 'Delete replay', danger: true
    });
    if (!ok) return true;
    const res = await act(() => call('DELETE', `/tj/tricks/${encodeURIComponent(rp.dataset.tjreprm)}/replay`), 'Replay deleted.');
    if (res) { track(res.commandId, 'Delete replay', '/tj/commands/'); await openTjTimes(rp.dataset.tjreprm); }
    return true;
  }
  return false;
}

function banDialog(name) {
  return ask({
    title: name ? `Ban ${name}` : 'Ban a player',
    fields: [
      { name: 'minutes', label: 'Length', type: 'select', options: BAN_LENGTHS, value: '1440' },
      { name: 'reason', label: 'Reason (shown to the player)', placeholder: 'e.g. Cheating' }
    ],
    submit: 'Ban',
    danger: true
  });
}

// --- Bans ------------------------------------------------------------------

async function tabBans(body) {
  const list = await call('GET', '/bans');
  const form = perm('ban') ? `
    <form class="card form inline" id="ban-form" autocomplete="off">
      <div class="field grow"><label for="ban-steam">SteamID or Steam profile link</label><input id="ban-steam" name="steamid" required placeholder="STEAM_0:1:12345678" spellcheck="false"></div>
      <div class="field"><label for="ban-name">Name (optional)</label><input id="ban-name" name="name" maxlength="64"></div>
      <div class="field"><label for="ban-len">Length</label><select id="ban-len" name="minutes">${BAN_LENGTHS.map(([v, l]) => `<option value="${v}"${v === '1440' ? ' selected' : ''}>${l}</option>`).join('')}</select></div>
      <div class="field grow"><label for="ban-reason">Reason</label><input id="ban-reason" name="reason" maxlength="128"></div>
      <button class="btn danger" type="submit">Ban</button>
    </form>` : '';

  const rows = list.map((b) => {
    const status = b.active
      ? `<span class="pill off">${b.expires ? 'Until ' + esc(unixWhen(b.expires)) : 'Permanent'}</span>`
      : b.unbannedBy ? `<span class="pill">Unbanned by ${esc(b.unbannedBy)}</span>` : '<span class="pill">Expired</span>';
    return `
    <div class="row arow arow-bans">
      <span class="who-sm"><span class="ellipsis" style="font-weight:600">${esc(b.name || 'Unknown')}</span><span class="steam">${esc(b.steamid)}</span></span>
      <span class="ellipsis">${esc(b.reason)}</span>
      <span class="muted">${esc(b.admin)} · ${esc(unixWhen(b.created))}</span>
      <span>${status}</span>
      <span class="btns">${b.active && perm('unban') ? `<button class="btn sm ghost" data-unban="${esc(b.id)}" data-name="${esc(b.name || b.steamid)}">Unban</button>` : ''}</span>
    </div>`;
  }).join('') || emptyRow('No bans yet.');

  body.innerHTML = `${form}<section class="card list" aria-label="Bans"><div class="card-head"><h2>Bans</h2><span class="small">Active first</span></div>${rows}</section>`;

  const f = document.getElementById('ban-form');
  if (f) {
    f.addEventListener('submit', async (e) => {
      e.preventDefault();
      const v = Object.fromEntries(new FormData(f).entries());
      const res = await act(() => call('POST', '/ban', { ...v, minutes: Number(v.minutes) }), 'Banned.');
      if (res) route();
    });
  }
  body.addEventListener('click', async (e) => {
    const b = e.target.closest('[data-unban]');
    if (!b) return;
    const ok = await ask({ title: `Unban ${b.dataset.name}?`, submit: 'Unban' });
    if (!ok) return;
    const res = await act(() => call('POST', '/unban', { id: Number(b.dataset.unban) }), 'Unbanned.');
    if (res) route();
  });
}

// --- Whitelist -------------------------------------------------------------

async function tabWhitelist(body) {
  const list = await call('GET', '/whitelist');
  const form = perm('whitelist') ? `
    <form class="card form inline" id="wl-form" autocomplete="off">
      <div class="field grow"><label for="wl-steam">SteamID or Steam profile link</label><input id="wl-steam" name="steamid" required placeholder="STEAM_0:1:12345678 or steamcommunity.com/profiles/…" spellcheck="false"></div>
      <div class="field"><label for="wl-name">Name</label><input id="wl-name" name="name" maxlength="64"></div>
      <div class="field grow"><label for="wl-note">Note (optional)</label><input id="wl-note" name="note" maxlength="128" placeholder="e.g. friend of Svart"></div>
      <button class="btn primary" type="submit">Add</button>
    </form>` : '';

  body.innerHTML = `${form}
    <section class="card list" aria-label="Whitelist">
      <div class="card-head"><h2>Whitelist · ${list.length}</h2>
        <input class="mini-search" id="wl-filter" type="search" placeholder="Filter" aria-label="Filter the whitelist"></div>
      <div id="wl-rows"></div>
    </section>`;

  const rowsBox = document.getElementById('wl-rows');
  const draw = (q) => {
    const needle = q.trim().toLowerCase();
    rowsBox.innerHTML = list.filter((w) => !needle || w.name.toLowerCase().includes(needle) || w.steamid.toLowerCase().includes(needle) || w.note.toLowerCase().includes(needle)).map((w) => `
      <div class="row arow arow-wl">
        <span class="who-sm"><span class="ellipsis" style="font-weight:600">${esc(w.name || 'No name')}</span><span class="steam">${esc(w.steamid)}</span></span>
        <span class="ellipsis muted">${esc(w.note)}</span>
        <span class="muted">${esc(w.addedBy)} · ${esc(unixWhen(w.addedAt))}</span>
        <span class="btns">${perm('whitelist') ? `<button class="btn sm ghost" data-wlrm="${esc(w.steamid)}" data-name="${esc(w.name || w.steamid)}">Remove</button>` : ''}</span>
      </div>`).join('') || emptyRow(list.length ? 'No match.' : 'Nobody is whitelisted yet. Add players above; everyone else is kicked when joining.');
  };
  draw('');
  document.getElementById('wl-filter').addEventListener('input', (e) => draw(e.target.value));

  const f = document.getElementById('wl-form');
  if (f) {
    f.addEventListener('submit', async (e) => {
      e.preventDefault();
      const res = await act(() => call('POST', '/whitelist', Object.fromEntries(new FormData(f).entries())), 'Added to the whitelist.');
      if (res) route();
    });
  }
  rowsBox.addEventListener('click', async (e) => {
    const b = e.target.closest('[data-wlrm]');
    if (!b) return;
    const ok = await ask({ title: `Remove ${b.dataset.name} from the whitelist?`, text: 'They can no longer join. If they are on the server now, they stay until they leave.', submit: 'Remove', danger: true });
    if (!ok) return;
    const res = await act(() => call('DELETE', '/whitelist/' + encodeURIComponent(b.dataset.wlrm)), 'Removed.');
    if (res) route();
  });
}

// --- In-game admins --------------------------------------------------------

async function tabAdmins(body) {
  const data = await call('GET', '/admins');
  const presets = data.presets;
  const rankOf = (flags) => {
    const hit = Object.values(presets).find((p) => p.flags === flags);
    return hit ? hit.label : 'Custom (' + flags + ')';
  };
  const form = perm('admins') ? `
    <form class="card form inline" id="adm-form" autocomplete="off">
      <div class="field grow"><label for="adm-steam">SteamID or Steam profile link</label><input id="adm-steam" name="steamid" required placeholder="STEAM_0:1:12345678" spellcheck="false"></div>
      <div class="field"><label for="adm-name">Name</label><input id="adm-name" name="name" maxlength="64"></div>
      <div class="field"><label for="adm-rank">Rank</label><select id="adm-rank" name="preset">${Object.entries(presets).map(([k, p]) => `<option value="${esc(k)}">${esc(p.label)}</option>`).join('')}</select></div>
      <button class="btn primary" type="submit">Add admin</button>
    </form>` : '';

  const rows = data.list.map((a) => `
    <div class="row arow arow-admins">
      <span class="who-sm"><span class="ellipsis" style="font-weight:600">${esc(a.name || 'No name')}</span><span class="steam">${esc(a.steamid)}</span></span>
      <span><span class="pill">${esc(rankOf(a.flags))}</span></span>
      <span class="muted">${esc(a.addedBy)} · ${esc(unixWhen(a.addedAt))}</span>
      <span class="btns">${perm('admins') ? `<button class="btn sm ghost" data-admrm="${esc(a.steamid)}" data-name="${esc(a.name || a.steamid)}">Remove</button>` : ''}</span>
    </div>`).join('') || emptyRow('No in-game admins from the panel yet.');

  body.innerHTML = `${form}
    <section class="card list" aria-label="In-game admins">
      <div class="card-head"><h2>In-game admins</h2><span class="small">Applied on the server when they join</span></div>
      ${rows}
    </section>
    <p class="sub" style="margin:0">Watcher can run mixes. Full Watcher can also kick and manage watchers. Admin can kick, ban, slay and change maps in-game. Owner has every right.</p>`;

  const f = document.getElementById('adm-form');
  if (f) {
    f.addEventListener('submit', async (e) => {
      e.preventDefault();
      const res = await act(() => call('POST', '/admins', Object.fromEntries(new FormData(f).entries())), 'Admin added. Applies on the server within a few seconds.');
      if (res) route();
    });
  }
  body.addEventListener('click', async (e) => {
    const b = e.target.closest('[data-admrm]');
    if (!b) return;
    const ok = await ask({ title: `Remove admin from ${b.dataset.name}?`, submit: 'Remove', danger: true });
    if (!ok) return;
    const res = await act(() => call('DELETE', '/admins/' + encodeURIComponent(b.dataset.admrm)), 'Admin removed.');
    if (res) route();
  });
}

// --- Admin logins (owner) --------------------------------------------------

async function tabLogins(body) {
  const list = await call('GET', '/users');
  const roleOptions = Object.entries(ROLE_LABEL);
  body.innerHTML = `
    <form class="card form inline" id="user-form" autocomplete="off">
      <div class="field"><label for="u-name">Username</label><input id="u-name" name="username" required maxlength="32" spellcheck="false" autocomplete="off"></div>
      <div class="field"><label for="u-pass">Password (8+ characters)</label><input id="u-pass" name="password" type="password" required maxlength="128" autocomplete="new-password"></div>
      <div class="field"><label for="u-role">Role</label><select id="u-role" name="role">${roleOptions.map(([v, l]) => `<option value="${v}"${v === 'watcher' ? ' selected' : ''}>${l}</option>`).join('')}</select></div>
      <button class="btn primary" type="submit">Create login</button>
    </form>
    <section class="card list" aria-label="Admin logins">
      <div class="card-head"><h2>Admin logins</h2><span class="small">Who can open this page</span></div>
      ${list.map((u) => `
        <div class="row arow arow-users">
          <span class="who-sm"><span style="font-weight:600">${esc(u.username)}${u.id === adminUser.id ? ' <span class="muted">(you)</span>' : ''}</span>
            <span class="steam">${u.lastLogin ? 'Last login ' + esc(unixWhen(u.lastLogin)) : 'Never logged in'}</span></span>
          <span><select aria-label="Role for ${esc(u.username)}" data-role="${esc(u.id)}">${roleOptions.map(([v, l]) => `<option value="${v}"${v === u.role ? ' selected' : ''}>${l}</option>`).join('')}</select></span>
          <span>${u.disabled ? '<span class="pill off">Disabled</span>' : '<span class="pill on">Active</span>'}</span>
          <span class="btns">
            <button class="btn sm ghost" data-pass="${esc(u.id)}" data-name="${esc(u.username)}">New password</button>
            ${u.id !== adminUser.id ? `<button class="btn sm ghost" data-toggle="${esc(u.id)}" data-off="${u.disabled ? '0' : '1'}" data-name="${esc(u.username)}">${u.disabled ? 'Enable' : 'Disable'}</button>
            <button class="btn sm danger" data-del="${esc(u.id)}" data-name="${esc(u.username)}">Remove</button>` : ''}
          </span>
        </div>`).join('')}
    </section>
    <p class="sub" style="margin:0">Watcher: kick, slay, change map. Admin: also ban, unban and the whitelist. Owner: everything, including in-game admins and these logins.</p>`;

  const f = document.getElementById('user-form');
  f.addEventListener('submit', async (e) => {
    e.preventDefault();
    const res = await act(() => call('POST', '/users', Object.fromEntries(new FormData(f).entries())), 'Login created. Give the username and password to the person privately.');
    if (res) route();
  });
  body.addEventListener('change', async (e) => {
    const sel = e.target.closest('[data-role]');
    if (!sel) return;
    const res = await act(() => call('PATCH', '/users/' + sel.dataset.role, { role: sel.value }), 'Role changed.');
    if (!res) route();
  });
  body.addEventListener('click', async (e) => {
    const b = e.target.closest('button[data-pass], button[data-toggle], button[data-del]');
    if (!b) return;
    if (b.dataset.pass) {
      const v = await ask({ title: `New password for ${b.dataset.name}`, fields: [{ name: 'password', label: 'Password (8+ characters)', type: 'password', required: true }], submit: 'Save' });
      if (!v) return;
      await act(() => call('PATCH', '/users/' + b.dataset.pass, { password: v.password }), 'Password changed.');
    } else if (b.dataset.toggle) {
      const off = b.dataset.off === '1';
      const res = await act(() => call('PATCH', '/users/' + b.dataset.toggle, { disabled: off }), off ? 'Login disabled.' : 'Login enabled.');
      if (res) route();
    } else if (b.dataset.del) {
      const ok = await ask({ title: `Remove the login ${b.dataset.name}?`, text: 'They can no longer open the admin page.', submit: 'Remove', danger: true });
      if (!ok) return;
      const res = await act(() => call('DELETE', '/users/' + b.dataset.del), 'Login removed.');
      if (res) route();
    }
  });
}

// --- History ---------------------------------------------------------------

async function tabHistory(body) {
  const list = await call('GET', '/history?limit=200');
  const rows = list.map((a) => {
    const isMap = a.action === 'map' || a.action === 'tj_map';
    const target = isMap ? a.details : (a.targetName || a.targetId);
    const details = isMap ? '' : a.details;
    return `
    <div class="row arow arow-history">
      <span class="muted">${esc(unixWhen(a.at))}</span>
      <span><span class="pill ${a.source === 'game' ? '' : 'on'}">${a.source === 'game' ? 'In-game' : 'Panel'}</span></span>
      <span class="ellipsis" style="font-weight:600">${esc(a.admin)}</span>
      <span class="ellipsis">${esc(ACTION_LABEL[a.action] || a.action)} <b>${esc(target)}</b></span>
      <span class="ellipsis muted">${esc(details)}</span>
    </div>`;
  }).join('') || emptyRow('Nothing yet.');
  body.innerHTML = `<section class="card list" aria-label="History"><div class="card-head"><h2>History</h2><span class="small">Newest first, panel and in-game</span></div>${rows}</section>`;
}
