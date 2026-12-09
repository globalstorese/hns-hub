'use strict';

const { app, BrowserWindow, ipcMain, shell } = require('electron');
const path = require('path');
const fs = require('fs');

const sample = require('./src/data/sample');
const { queryServer } = require('./src/a2s');
const updater = require('./src/updater');

// ---------------------------------------------------------------------------
// Settings (stored in the user's app-data folder, e.g. %APPDATA%/KAYTOS)
// ---------------------------------------------------------------------------

const DEFAULT_CONFIG = {
  server: '',          // "ip:port" of the CS 1.6 server for the live card
  source: 'sample'     // where stats come from: "sample" now, "mysql" later
};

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

function dataSource() {
  return sample;
}

// ---------------------------------------------------------------------------
// Window
// ---------------------------------------------------------------------------

function createWindow() {
  const win = new BrowserWindow({
    width: 1320,
    height: 880,
    minWidth: 900,
    minHeight: 600,
    backgroundColor: '#0e1014',
    title: 'KAYTOS',
    autoHideMenuBar: true,
    icon: path.join(__dirname, 'renderer', 'icon.png'),
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true
    }
  });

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

ipcMain.handle('server:query', async () => {
  const { server } = loadConfig();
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

ipcMain.handle('open:external', (_e, url) => openExternalSafe(String(url)));

app.whenReady().then(() => {
  createWindow();
  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit();
});
