'use strict';

// In-app updates from GitHub Releases.
// The app checks for a newer version, shows an Update button, and when the
// player presses it: downloads, installs and restarts into the new version.

const { app, ipcMain } = require('electron');
const { autoUpdater } = require('electron-updater');

const CHECK_EVERY_MS = 30 * 60 * 1000;

let win = null;
let state = { status: 'idle', version: null, percent: 0, message: '' };

function setState(next) {
  state = { ...state, ...next };
  if (win && !win.isDestroyed()) {
    win.webContents.send('update:state', state);
  }
}

function canUpdate() {
  // Updates only work in the installed app (or when a test feed is forced).
  return app.isPackaged || process.env.HNS_UPDATE_TEST === '1';
}

async function check() {
  if (!canUpdate()) {
    setState({ status: 'dev', message: 'Updates work in the installed app.' });
    return state;
  }
  if (['available', 'downloading', 'installing'].includes(state.status)) {
    return state; // already found one; keep the button steady
  }
  try {
    setState({ status: 'checking', message: '' });
    await autoUpdater.checkForUpdates();
  } catch (err) {
    setState({ status: 'error', message: friendly(err) });
  }
  return state;
}

function friendly(err) {
  const text = String((err && err.message) || err || '');
  if (/ENOTFOUND|ETIMEDOUT|ECONNRESET|ECONNREFUSED|net::/i.test(text)) {
    return 'No internet connection.';
  }
  if (/404|latest\.yml/i.test(text)) {
    return 'No published version found yet.';
  }
  return 'Could not update right now. Try again later.';
}

let ready = false;

function setup(mainWindow) {
  win = mainWindow;
  if (ready) {
    return; // listeners and timers already exist; just follow the new window
  }
  ready = true;

  autoUpdater.autoDownload = false;          // wait for the player to press Update
  autoUpdater.autoInstallOnAppQuit = false;
  autoUpdater.allowPrerelease = false;
  if (process.env.HNS_UPDATE_TEST === '1') {
    autoUpdater.forceDevUpdateConfig = true; // test feed (dev-app-update.yml)
  }

  autoUpdater.on('update-available', (info) => {
    setState({ status: 'available', version: info.version, percent: 0, message: '' });
  });
  autoUpdater.on('update-not-available', () => {
    setState({ status: 'latest', version: null, message: '' });
  });
  autoUpdater.on('download-progress', (p) => {
    setState({ status: 'downloading', percent: Math.round(p.percent || 0) });
  });
  autoUpdater.on('update-downloaded', (info) => {
    setState({ status: 'installing', version: info.version, percent: 100 });
    // Close, install quietly and open the new version.
    setTimeout(() => autoUpdater.quitAndInstall(true, true), 800);
  });
  autoUpdater.on('error', (err) => {
    setState({ status: 'error', message: friendly(err) });
  });

  ipcMain.handle('update:get', () => ({ ...state, current: app.getVersion() }));
  ipcMain.handle('update:check', () => check());
  ipcMain.handle('update:start', async () => {
    if (state.status !== 'available' && !(state.status === 'error' && state.version)) {
      return state;
    }
    const retrying = state.status === 'error';
    setState({ status: 'downloading', percent: 0, message: '' });
    try {
      if (retrying) {
        await autoUpdater.checkForUpdates();
      }
      await autoUpdater.downloadUpdate();
    } catch (err) {
      setState({ status: 'error', message: friendly(err) });
    }
    return state;
  });

  // First check shortly after start, then every 30 minutes.
  setTimeout(check, 3000);
  setInterval(check, CHECK_EVERY_MS);
}

module.exports = { setup };
