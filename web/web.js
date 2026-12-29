'use strict';

// KAYTOS website: the same pages as the desktop client, with this file in place of the
// client's desktop bridge (preload.js). Everything goes to the KAYTOS service on the
// same address (/api), so the site needs no download and no settings.

(function () {
  const MIX_SERVER = '134.255.252.60:27017';
  const TOKEN_KEY = 'kt_player_token';
  const TIMEOUT_MS = 10000;

  // Back from Steam: the service sends us to /#steam=<token>. Keep it, clean the address.
  const m = /^#steam=([^&]+)/.exec(location.hash);
  if (m) {
    try { localStorage.setItem(TOKEN_KEY, decodeURIComponent(m[1])); } catch { /* private mode */ }
    history.replaceState(null, '', location.pathname + location.search + '#/play');
  }

  // Most visitors come for the HNS mixes: start there instead of the game picker.
  try { if (!localStorage.getItem('kt_game')) localStorage.setItem('kt_game', 'cs16'); } catch { /* ignore */ }

  window.addEventListener('hashchange', () => {
    if (/^#steam=/.test(location.hash)) location.reload();
  });

  function token() {
    try { return localStorage.getItem(TOKEN_KEY) || ''; } catch { return ''; }
  }
  function dropToken() {
    try { localStorage.removeItem(TOKEN_KEY); } catch { /* ignore */ }
  }

  // Game data (mixes, players, ranked, queue) has a CS:GO copy under /api/csgo.
  let currentGame = 'cs16';
  const GAME_PATH = /^\/(home|matches|matches\/[^?]{1,80}|players|players\/[^?]{1,80}|ranked|duel|live|queue|queue\/(join|leave)|qmatch\/\d{1,10}\/(pick|ban|spectate|chat)|mix\/(live|recordings|round\/\d{1,10}\/\d{1,4})|prize|prize\/(mine|requests)|prize\/\d{1,10}|prize\/\d{1,10}\/(join|leave|team|withdraw|cancel|claim|paid))(\?.*)?$/;
  const gamePath = (path) => (currentGame === 'csgo' && GAME_PATH.test(path) ? '/csgo' + path : path);

  async function request(method, path, body, auth) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), TIMEOUT_MS);
    try {
      const res = await fetch('/api' + gamePath(path), {
        method,
        signal: ctrl.signal,
        headers: {
          ...(body ? { 'content-type': 'application/json' } : {}),
          ...(auth ? { authorization: 'Bearer ' + auth } : {})
        },
        body: body ? JSON.stringify(body) : undefined
      });
      let data = null;
      try { data = await res.json(); } catch { data = null; }
      if (!res.ok) {
        const err = new Error((data && data.error) || `The service answered ${res.status}.`);
        err.status = res.status;
        throw err;
      }
      return data;
    } catch (err) {
      if (err.status) throw err;
      throw new Error(err.name === 'AbortError' ? 'The KAYTOS service did not answer in time.' : 'Could not reach the KAYTOS service.');
    } finally {
      clearTimeout(timer);
    }
  }

  const get = (path) => request('GET', path);
  let homeCache = null;
  async function home() {
    homeCache = await get('/home');
    return homeCache;
  }

  // The sign-in is a cookie of the service (a year long, kaytos.xyz and www). A token in this page's storage is from
  // before that, or from the phone sign-in: it is turned into the cookie on the next visit.
  async function playerCall(method, path, body) {
    const t = token();
    try {
      return await request(method, path, body, t);
    } catch (err) {
      if (err.status !== 401 || !t) throw err;
      dropToken();
      return request(method, path, body);
    }
  }
  const ME_KEY = 'kt_me';
  const lastMe = () => { try { return JSON.parse(localStorage.getItem(ME_KEY) || 'null'); } catch { return null; } };
  const keepMe = (a) => { try { if (a) localStorage.setItem(ME_KEY, JSON.stringify(a)); else localStorage.removeItem(ME_KEY); } catch { /* private mode */ } };
  async function whoAmI() {
    const r = await playerCall('GET', '/me?web=1');
    if (r.kept) dropToken();
    keepMe(r.account);
    return r.account;
  }

  // Tab title blinks while the tab is in the background and something needs you.
  let blink = null;
  const baseTitle = document.title;
  function stopBlink() {
    if (blink) { clearInterval(blink); blink = null; document.title = baseTitle; }
  }
  window.addEventListener('focus', stopBlink);
  document.addEventListener('visibilitychange', () => { if (!document.hidden) stopBlink(); });

  window.hns = {
    web: true,
    getConfig: async () => ({ api: '', server: '' }),
    setConfig: async () => ({ api: '', server: '' }),
    home,
    matches: () => get('/matches'),
    match: (id) => get('/matches/' + encodeURIComponent(id)),
    players: (q) => get('/players?q=' + encodeURIComponent(q || '')),
    player: (id) => get('/players/' + encodeURIComponent(id)),
    playerMatches: (id, from) => get('/players/' + encodeURIComponent(id) + '/matches?from=' + (Number(from) || 0)),
    ranked: (side) => get('/ranked?side=' + (side === 'ct' ? 'ct' : 't')),
    live: () => get('/live'),
    duel: () => get('/duel'),
    tj: () => get('/tj'),
    tjTrick: (id) => get('/tj/tricks/' + encodeURIComponent(id)),
    tjReplay: (id) => get('/tj/replay/' + encodeURIComponent(id)),
    tjLive: () => get('/tj/live'),
    mixLive: () => get('/mix/live'),
    botLive: () => get('/bot/live'),
    mixRecordings: () => get('/mix/recordings'),
    mixRound: (key, no) => get('/mix/round/' + encodeURIComponent(key) + '/' + encodeURIComponent(no)),
    tjRanked: () => get('/tj/ranked'),
    // A browser cannot ask the game server directly; the service's live report is used instead.
    queryServer: async () => {
      try {
        const l = (homeCache || (await home())).live;
        return l ? { ok: true, name: l.hostname, map: l.map, players: l.players, maxPlayers: l.maxPlayers } : { ok: false, reason: 'offline' };
      } catch { return { ok: false, reason: 'offline' }; }
    },
    serverAddress: async () => (homeCache && homeCache.serverAddress) || MIX_SERVER,
    dataSource: async () => 'service',
    admin: {
      status: async () => ({ available: false, user: null }),
      setupStatus: async () => ({}),
      setup: async () => { throw new Error('Admin tools are in the KAYTOS desktop client.'); },
      login: async () => { throw new Error('Admin tools are in the KAYTOS desktop client.'); },
      logout: async () => true,
      call: async () => { throw new Error('Admin tools are in the KAYTOS desktop client.'); }
    },
    account: {
      status: async () => {
        // only a clear "not signed in" counts as signed out; a slow or broken answer does not
        for (let i = 0; ; i++) {
          try {
            return { available: true, account: await whoAmI() };
          } catch (err) {
            if (err.status === 401) { keepMe(null); return { available: true, account: null }; }
            if (i >= 2) return { available: true, account: lastMe(), error: err.message };
            await new Promise((r) => setTimeout(r, 700));
          }
        }
      },
      login: async () => {
        location.href = '/api/auth/steam/start?web=1';
        return new Promise(() => {});   // the page is leaving for Steam
      },
      logout: async () => { try { await request('POST', '/auth/out', {}); } catch { /* offline */ } dropToken(); keepMe(null); return true; },
      // sign in with your phone: for computers that can't open Steam
      phoneStart: () => request('POST', '/auth/pair'),
      phonePoll: async (code, secret) => {
        const r = await request('POST', '/auth/pair/poll', { code, secret });
        if (r.status !== 'done') return null;
        try { localStorage.setItem(TOKEN_KEY, r.token); } catch { /* private mode */ }
        return whoAmI();
      },
      call: playerCall
    },
    setGame: async (game) => { currentGame = game === 'csgo' ? 'csgo' : 'cs16'; return true; },
    attention: async (title, text) => {
      if (!document.hidden && document.hasFocus()) return;
      try {
        if ('Notification' in window && Notification.permission === 'granted') {
          const n = new Notification(title, { body: text, icon: 'icon.png', tag: 'kaytos' });
          n.onclick = () => { window.focus(); n.close(); };
        }
      } catch { /* notifications are optional */ }
      stopBlink();
      let on = false;
      blink = setInterval(() => { on = !on; document.title = on ? '● ' + title : baseTitle; }, 900);
    },
    openExternal: async (url) => {
      url = String(url);
      if (/^steam:\/\/connect\/[\w.:-]+$/.test(url)) { location.href = url; return true; }
      if (/^steam:\/\/rungame\/4465480\/\d+\/\+playcast%20[\w.:/%-]+$/.test(url)) { location.href = url; return true; }   // a demo
      if (/^https:\/\//.test(url)) { window.open(url, '_blank', 'noopener'); return true; }
      return false;
    },
    updateState: async () => ({ status: 'web', current: 'web' }),
    checkForUpdate: async () => ({ status: 'web', current: 'web' }),
    startUpdate: async () => false,
    onUpdate: () => () => {}
  };

  // Ask once for notifications, on the first click (browsers only allow it after a click).
  document.addEventListener('click', () => {
    try {
      if ('Notification' in window && Notification.permission === 'default') Notification.requestPermission();
    } catch { /* ignore */ }
  }, { once: true });
})();
