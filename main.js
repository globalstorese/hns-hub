'use strict';

const { app, nativeTheme, BrowserWindow, ipcMain, shell, safeStorage, Notification, dialog } = require('electron');
const path = require('path');
const fs = require('fs');

const sample = require('./src/data/sample');
const { makeApi, setGame: setApiGame } = require('./src/data/api');
const pkg = require('./package.json');
const { queryServer } = require('./src/a2s');
const updater = require('./src/updater');

// ---------------------------------------------------------------------------
// Settings (stored in the user's app-data folder, e.g. %APPDATA%/KAYTOS)
// ---------------------------------------------------------------------------

const DEFAULT_CONFIG = {
  server: '',   // "ip:port" of the CS 1.6 server (empty = use the one the service reports)
  api: ''       // KAYTOS service address (empty = the one built into this version)
};

// The service address shipped with the app (set in package.json -> kaytos.api).
const BUILTIN_API = (pkg.kaytos && pkg.kaytos.api) || '';

function configPath() {
  return path.join(app.getPath('userData'), 'config.json');
}

function loadConfig() {
  try {
    const raw = JSON.parse(fs.readFileSync(configPath(), 'utf8'));
    return { ...DEFAULT_CONFIG, ...raw };
  } catch {
    return { ...DEFAULT_CONFIG };
  }
}

function saveConfig(next) {
  const merged = { ...loadConfig(), ...next };
  // Only keep known keys, and only plain strings.
  const clean = {};
  for (const key of Object.keys(DEFAULT_CONFIG)) {
    clean[key] = typeof merged[key] === 'string' ? merged[key].trim().slice(0, 200) : DEFAULT_CONFIG[key];
  }
  fs.mkdirSync(path.dirname(configPath()), { recursive: true });
  fs.writeFileSync(configPath(), JSON.stringify(clean, null, 2));
  return clean;
}

// ---------------------------------------------------------------------------
// Data source. Everything the screens show comes through here, so switching
// from sample data to the real database later only changes this function.
// ---------------------------------------------------------------------------

let reportedServer = '';   // server address the service told us about

function apiUrl() {
  const url = loadConfig().api || BUILTIN_API;
  return /^https?:\/\/[^\s]+$/.test(url) ? url : '';
}

function dataSource() {
  const url = apiUrl();
  if (!url) return sample;
  const api = makeApi(url);
  return {
    ...api,
    home: async () => {
      const data = await api.home();
      if (data && data.serverAddress) reportedServer = data.serverAddress;
      return data;
    }
  };
}

function serverAddress() {
  return loadConfig().server || reportedServer;
}

// ---------------------------------------------------------------------------
// Admin session. The login token never leaves this process; it is saved
// encrypted (Windows user account) so admins stay logged in for 12 hours.
// ---------------------------------------------------------------------------

let adminToken = null;
let adminUser = null;

function sessionPath() {
  return path.join(app.getPath('userData'), 'session.bin');
}

function saveSession() {
  try {
    if (adminToken && safeStorage.isEncryptionAvailable()) {
      fs.writeFileSync(sessionPath(), safeStorage.encryptString(JSON.stringify({ token: adminToken, user: adminUser })));
    } else {
      fs.rmSync(sessionPath(), { force: true });
    }
  } catch { /* staying logged in is a convenience only */ }
}

function loadSession() {
  try {
    if (!safeStorage.isEncryptionAvailable()) return;
    const data = JSON.parse(safeStorage.decryptString(fs.readFileSync(sessionPath())));
    adminToken = data.token || null;
    adminUser = data.user || null;
  } catch {
    adminToken = null;
    adminUser = null;
  }
}

function setSession(result) {
  adminToken = result.token;
  adminUser = result.user;
  saveSession();
  return adminUser;
}

function clearSession() {
  adminToken = null;
  adminUser = null;
  saveSession();
}

function adminApi() {
  const url = apiUrl();
  if (!url) {
    throw new Error('The admin page needs the KAYTOS service. Set its address in Settings.');
  }
  return makeApi(url);
}

const ADMIN_PATH = /^(\/(me|overview|kick|slay|ban|unban|map|bans|history|whitelist|admins|users|commands|settings|ratings|qmatch)(\/[A-Za-z0-9_%:.\-]{1,80})?(\?limit=\d{1,3})?|\/csgo\/(settings|qmatch\/cancel|overview|kick|slay|ban|unban|map|bans|ratings\/reset|(commands|whitelist|admins)(\/[A-Za-z0-9_%:.\-]{1,80})?))$/;
const ADMIN_TJ_PATH = /^\/tj(\/map|\/commands\/\d{1,10}|\/admins(\/[A-Za-z0-9_%:.\-]{1,80})?|\/hats(\/[A-Za-z0-9_%:.\-]{1,80}\/[a-z\-]{1,24})?|\/tricks\/\d{1,10}(\/replay|\/times\/[A-Za-z0-9_%:.\-]{1,80})?|\/items|\/trades\/\d{1,10}\/revert)?$/;
const ADMIN_METHODS = ['GET', 'POST', 'PATCH', 'DELETE'];

// ---------------------------------------------------------------------------
// Player session (Steam sign-in). Same idea as the admin session: the token
// stays in this process and is saved encrypted for the Windows user.
// ---------------------------------------------------------------------------

let playerToken = null;
let playerAccount = null;

function playerPath() {
  return path.join(app.getPath('userData'), 'player.bin');
}

function savePlayer() {
  try {
    if (playerToken && safeStorage.isEncryptionAvailable()) {
      fs.writeFileSync(playerPath(), safeStorage.encryptString(JSON.stringify({ token: playerToken, account: playerAccount })));
    } else {
      fs.rmSync(playerPath(), { force: true });
    }
  } catch { /* staying signed in is a convenience only */ }
}

function loadPlayer() {
  try {
    if (!safeStorage.isEncryptionAvailable()) return;
    const data = JSON.parse(safeStorage.decryptString(fs.readFileSync(playerPath())));
    playerToken = data.token || null;
    playerAccount = data.account || null;
  } catch {
    playerToken = null;
    playerAccount = null;
  }
}

function clearPlayer() {
  playerToken = null;
  playerAccount = null;
  savePlayer();
}

const PLAYER_PATH = /^\/(me|queue|queue\/join|queue\/leave|qmatch\/\d{1,10}\/(pick|ban|spectate|chat)|friends|friends\/(request|accept|remove)|friends\/search\?q=[A-Za-z0-9%._~*'()!-]{0,160}|friends\/chat\/STEAM_[0-5]%3A[01]%3A\d{1,10}(\?after=\d{1,10})?|inv|inv\/equip|trades|trades\/\d{1,10}|trades\/\d{1,10}\/(items|ready|accept|cancel)|teams|teams\/(invite|uninvite|leave|kick)|teams\/invites\/\d{1,10}\/(accept|decline)|prize|prize\/(mine|requests)|prize\/\d{1,10}|prize\/\d{1,10}\/(join|leave|team|withdraw|cancel|claim|paid)|profile|profile\/STEAM_[0-5]%3A[01]%3A\d{1,10}\/clear|hub\/chat(\?after=\d{1,10})?|hub\/chat\/\d{1,10}\/delete|tjcreate|tjcreate\/triggers|tjcreate\/tricks|tjcreate\/tricks\/\d{1,10}|tjcreate\/requests|tjcreate\/requests\/\d{1,10}\/(accept|deny))$/;

async function playerCall(method, apiPath, body) {
  if (!playerToken) {
    const e = new Error('Please sign in through Steam.');
    e.status = 401;
    throw e;
  }
  try {
    return await adminApi().request(method, apiPath, body, playerToken);
  } catch (err) {
    if (err.status === 401) clearPlayer();
    throw err;
  }
}

// Steam sign-in: a small window shows Steam's own login page. Steam sends the
// player back to the KAYTOS service, which ends on /api/auth/steam/done#token=...
let loginWin = null;
function steamLogin(parent) {
  const base = apiUrl().replace(/\/+$/, '');
  if (!base) return Promise.reject(new Error('The KAYTOS service is not set.'));
  if (loginWin && !loginWin.isDestroyed()) {
    loginWin.focus();
    return Promise.reject(new Error('The Steam window is already open.'));
  }
  const apiOrigin = new URL(base).origin;
  const doneUrl = apiOrigin + '/api/auth/steam/done';
  const allowed = (u) => {
    try {
      const h = new URL(u);
      return h.protocol === 'https:' && (h.origin === apiOrigin
        || /(^|\.)(steamcommunity\.com|steampowered\.com|steamstatic\.com|steamcontent\.com|akamaihd\.net|recaptcha\.net|google\.com|gstatic\.com)$/.test(h.hostname));
    } catch {
      return false;
    }
  };
  return new Promise((resolve, reject) => {
    let finished = false;
    loginWin = new BrowserWindow({
      width: 980,
      height: 760,
      parent,
      modal: false,
      backgroundColor: '#171a21',
      title: 'Sign in through Steam',
      autoHideMenuBar: true,
      icon: path.join(__dirname, 'renderer', 'icon.png'),
      webPreferences: { partition: 'persist:kaytos-steam', contextIsolation: true, nodeIntegration: false, sandbox: true }
    });
    const win = loginWin;
    const check = (url) => {
      if (finished || !String(url).startsWith(doneUrl)) return false;
      const m = /#token=([^&]+)/.exec(String(url));
      if (!m) return false;
      finished = true;
      playerToken = decodeURIComponent(m[1]);
      adminApi().request('GET', '/me', undefined, playerToken)
        .then((r) => {
          playerAccount = r.account;
          savePlayer();
          resolve(playerAccount);
        })
        .catch((err) => {
          clearPlayer();
          reject(err);
        })
        .finally(() => { if (!win.isDestroyed()) win.close(); });
      return true;
    };
    win.webContents.setWindowOpenHandler(() => ({ action: 'deny' }));
    win.webContents.on('will-redirect', (e, url) => { if (check(url)) e.preventDefault(); else if (!allowed(url)) e.preventDefault(); });
    win.webContents.on('will-navigate', (e, url) => { if (check(url)) e.preventDefault(); else if (!allowed(url)) e.preventDefault(); });
    win.webContents.on('did-navigate', (_e, url) => check(url));
    win.webContents.on('did-navigate-in-page', (_e, url) => check(url));
    win.on('closed', () => {
      loginWin = null;
      if (!finished) reject(new Error('Sign-in was closed before it finished.'));
    });
    win.loadURL(base + '/api/auth/steam/start');
  });
}

// ---------------------------------------------------------------------------
// Window
// ---------------------------------------------------------------------------

let mainWin = null;

function createWindow() {
  nativeTheme.themeSource = 'dark'; // dark scrollbars, menus and dialogs
  const win = new BrowserWindow({
    width: 1320,
    height: 880,
    minWidth: 900,
    minHeight: 600,
    backgroundColor: '#0b0c10',
    title: 'KAYTOS',
    // No white Windows title bar: the app draws to the top edge and Windows puts
    // its own minimise / maximise / close buttons on a strip in the app's colours.
    titleBarStyle: 'hidden',
    titleBarOverlay: { color: '#0b0c10', symbolColor: '#c9ced6', height: 40 },
    autoHideMenuBar: true,
    icon: path.join(__dirname, 'renderer', 'icon.png'),
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });

  mainWin = win;
  win.on('closed', () => { if (mainWin === win) mainWin = null; });
  win.on('focus', () => win.flashFrame(false));
  win.loadFile(path.join(__dirname, 'renderer', 'index.html'));
  updater.setup(win);

  // Links to the outside world (Steam profiles, steam://connect) open in the
  // system, never inside the app window.
  win.webContents.setWindowOpenHandler(({ url }) => {
    openExternalSafe(url);
    return { action: 'deny' };
  });
  win.webContents.on('will-navigate', (event, url) => {
    if (!url.startsWith('file://')) {
      event.preventDefault();
      openExternalSafe(url);
    }
  });
}

function openExternalSafe(url) {
  if (/^https:\/\/steamcommunity\.com\//.test(url) || /^steam:\/\/connect\/[\w.\-:]+$/.test(url)) {
    shell.openExternal(url);
  }
}

// ---------------------------------------------------------------------------
// IPC: the only things the window is allowed to ask for
// ---------------------------------------------------------------------------

ipcMain.handle('config:get', () => loadConfig());
ipcMain.handle('config:set', (_e, next) => saveConfig(next && typeof next === 'object' ? next : {}));

ipcMain.handle('data:home', () => dataSource().home());
ipcMain.handle('data:matches', () => dataSource().matches());
ipcMain.handle('data:match', (_e, id) => dataSource().match(String(id)));
ipcMain.handle('data:players', (_e, query) => dataSource().players(String(query || '')));
ipcMain.handle('data:player', (_e, id) => dataSource().player(String(id)));
ipcMain.handle('data:playerMatches', (_e, id, from) => (dataSource().playerMatches ? dataSource().playerMatches(String(id), Number(from) || 0) : { next: null, matches: [] }));
ipcMain.handle('data:ranked', (_e, side) => dataSource().ranked(side === 'ct' ? 'ct' : 't'));
ipcMain.handle('data:live', () => dataSource().live());
ipcMain.handle('data:duel', () => dataSource().duel());
ipcMain.handle('data:tj', () => dataSource().tj());
ipcMain.handle('data:tjRanked', () => (dataSource().tjRanked ? dataSource().tjRanked() : { players: [], duels: 0, recent: [] }));
ipcMain.handle('data:tjTrick', (_e, id) => dataSource().tjTrick(String(id)));
ipcMain.handle('data:tjReplay', (_e, id) => (dataSource().tjReplay ? dataSource().tjReplay(String(id)) : Promise.reject(new Error('Replays need the KAYTOS service.'))));
ipcMain.handle('data:tjLive', () => (dataSource().tjLive ? dataSource().tjLive() : Promise.reject(new Error('Live gameplay needs the KAYTOS service.'))));
ipcMain.handle('data:botLive', () => (dataSource().botLive ? dataSource().botLive() : Promise.reject(new Error('This needs the KAYTOS service.'))));
ipcMain.handle('data:mixLive', () => (dataSource().mixLive ? dataSource().mixLive() : Promise.reject(new Error('Live gameplay needs the KAYTOS service.'))));
ipcMain.handle('data:mixRecordings', () => (dataSource().mixRecordings ? dataSource().mixRecordings() : Promise.reject(new Error('Replays need the KAYTOS service.'))));
ipcMain.handle('data:mixRound', (_e, key, no) => (dataSource().mixRound ? dataSource().mixRound(String(key), String(no)) : Promise.reject(new Error('Replays need the KAYTOS service.'))));

ipcMain.handle('server:query', async () => {
  const server = serverAddress();
  if (!server) {
    return { ok: false, reason: 'not-set' };
  }
  try {
    const info = await queryServer(server, 2500);
    return { ok: true, ...info };
  } catch (err) {
    return { ok: false, reason: 'offline', message: String(err && err.message || err) };
  }
});

ipcMain.handle('server:address', () => serverAddress());
ipcMain.handle('data:source', () => (apiUrl() ? 'service' : 'sample'));

ipcMain.handle('admin:status', () => ({ available: Boolean(apiUrl()), user: adminToken ? adminUser : null }));
ipcMain.handle('admin:setupStatus', () => adminApi().request('GET', '/setup'));
ipcMain.handle('admin:setup', async (_e, body) => {
  const b = body || {};
  return setSession(await adminApi().request('POST', '/setup', {
    setupKey: String(b.setupKey || ''), username: String(b.username || ''), password: String(b.password || '')
  }));
});
ipcMain.handle('admin:login', async (_e, body) => {
  const b = body || {};
  return setSession(await adminApi().request('POST', '/login', { username: String(b.username || ''), password: String(b.password || '') }));
});
ipcMain.handle('admin:logout', () => { clearSession(); return true; });
ipcMain.handle('admin:call', async (_e, method, apiPath, body) => {
  const m = String(method || 'GET').toUpperCase();
  const p = String(apiPath || '');
  if (!ADMIN_METHODS.includes(m) || !(ADMIN_PATH.test(p) || ADMIN_TJ_PATH.test(p))) {
    throw new Error('Not allowed.');
  }
  if (!adminToken) {
    throw new Error('Please log in.');
  }
  try {
    return await adminApi().request(m, '/admin' + p, body && typeof body === 'object' ? body : undefined, adminToken);
  } catch (err) {
    if (err.status === 401) clearSession();
    throw err;
  }
});

ipcMain.handle('open:external', (_e, url) => openExternalSafe(String(url)));
// Links players write on their profile can go anywhere: show the address and ask first.
ipcMain.handle('open:link', async (_e, raw) => {
  let u;
  try { u = new URL(String(raw)); } catch { return false; }
  if (!/^https?:$/.test(u.protocol) || u.username || u.password) return false;
  const r = await dialog.showMessageBox(mainWin, {
    type: 'question', buttons: ['Open link', 'Cancel'], defaultId: 0, cancelId: 1, noLink: true,
    title: 'Open link', message: 'Open this link in your browser?', detail: u.href
  });
  if (r.response !== 0) return false;
  shell.openExternal(u.href);
  return true;
});

ipcMain.handle('player:status', async () => {
  if (!apiUrl()) return { available: false, account: null };
  if (playerToken) {
    try {
      const r = await adminApi().request('GET', '/me', undefined, playerToken);
      playerAccount = r.account;
      savePlayer();
    } catch (err) {
      if (err.status === 401) clearPlayer();
      // Offline: keep the saved account so the app still opens.
    }
  }
  return { available: true, account: playerToken ? playerAccount : null };
});
ipcMain.handle('player:login', () => steamLogin(mainWin));
ipcMain.handle('player:logout', () => { clearPlayer(); return true; });
ipcMain.handle('player:call', (_e, method, apiPath, body) => {
  const m = String(method || 'GET').toUpperCase();
  const p = String(apiPath || '');
  if (!['GET', 'POST'].includes(m) || !PLAYER_PATH.test(p)) throw new Error('Not allowed.');
  return playerCall(m, p, body && typeof body === 'object' ? body : undefined);
});
// A match was found / it is your turn: flash the taskbar and show a Windows notification.
// The section the window shows (CS 1.6 / Trick Jump / CS:GO) picks which game's data the calls read.
ipcMain.handle('app:game', (_e, game) => {
  setApiGame(game === 'csgo' ? 'csgo' : 'cs16');
  return true;
});
ipcMain.handle('app:attention', (_e, title, text) => {
  if (!mainWin) return false;
  if (!mainWin.isFocused()) {
    mainWin.flashFrame(true);
    if (Notification.isSupported()) {
      const n = new Notification({ title: String(title || 'KAYTOS').slice(0, 80), body: String(text || '').slice(0, 200), icon: path.join(__dirname, 'renderer', 'icon.png') });
      n.on('click', () => { if (mainWin) { if (mainWin.isMinimized()) mainWin.restore(); mainWin.focus(); } });
      n.show();
    }
  }
  return true;
});


app.whenReady().then(() => {
  loadSession();
  loadPlayer();
  createWindow();
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});
