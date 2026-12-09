'use strict';

const { contextBridge, ipcRenderer } = require('electron');

// The window only gets these functions, nothing else from Node or Electron.
contextBridge.exposeInMainWorld('hns', {
  getConfig: () => ipcRenderer.invoke('config:get'),
  setConfig: (next) => ipcRenderer.invoke('config:set', next),
  home: () => ipcRenderer.invoke('data:home'),
  matches: () => ipcRenderer.invoke('data:matches'),
  match: (id) => ipcRenderer.invoke('data:match', id),
  players: (query) => ipcRenderer.invoke('data:players', query),
  player: (id) => ipcRenderer.invoke('data:player', id),
  queryServer: () => ipcRenderer.invoke('server:query'),
  openExternal: (url) => ipcRenderer.invoke('open:external', url),
  updateState: () => ipcRenderer.invoke('update:get'),
  checkForUpdate: () => ipcRenderer.invoke('update:check'),
  startUpdate: () => ipcRenderer.invoke('update:start'),
  onUpdate: (callback) => {
    const listener = (_e, state) => callback(state);
    ipcRenderer.on('update:state', listener);
    return () => ipcRenderer.removeListener('update:state', listener);
  }
});
