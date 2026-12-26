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
  playerMatches: (id, from) => ipcRenderer.invoke('data:playerMatches', id, from),
  ranked: (side) => ipcRenderer.invoke('data:ranked', side),
  live: () => ipcRenderer.invoke('data:live'),
  duel: () => ipcRenderer.invoke('data:duel'),
  tj: () => ipcRenderer.invoke('data:tj'),
  tjTrick: (id) => ipcRenderer.invoke('data:tjTrick', id),
  tjReplay: (id) => ipcRenderer.invoke('data:tjReplay', id),
  tjLive: () => ipcRenderer.invoke('data:tjLive'),
  botLive: () => ipcRenderer.invoke('data:botLive'),
  mixLive: () => ipcRenderer.invoke('data:mixLive'),
  mixRecordings: () => ipcRenderer.invoke('data:mixRecordings'),
  mixRound: (key, no) => ipcRenderer.invoke('data:mixRound', key, no),
  tjRanked: () => ipcRenderer.invoke('data:tjRanked'),
  queryServer: () => ipcRenderer.invoke('server:query'),
  serverAddress: () => ipcRenderer.invoke('server:address'),
  dataSource: () => ipcRenderer.invoke('data:source'),
  admin: {
    status: () => ipcRenderer.invoke('admin:status'),
    setupStatus: () => ipcRenderer.invoke('admin:setupStatus'),
    setup: (body) => ipcRenderer.invoke('admin:setup', body),
    login: (body) => ipcRenderer.invoke('admin:login', body),
    logout: () => ipcRenderer.invoke('admin:logout'),
    call: (method, path, body) => ipcRenderer.invoke('admin:call', method, path, body)
  },
  account: {
    status: () => ipcRenderer.invoke('player:status'),
    login: () => ipcRenderer.invoke('player:login'),
    logout: () => ipcRenderer.invoke('player:logout'),
    call: (method, path, body) => ipcRenderer.invoke('player:call', method, path, body)
  },
  setGame: (game) => ipcRenderer.invoke('app:game', String(game || '')),
  attention: (title, text) => ipcRenderer.invoke('app:attention', title, text),
  openExternal: (url) => ipcRenderer.invoke('open:external', url),
  openLink: (url) => ipcRenderer.invoke('open:link', url),
  updateState: () => ipcRenderer.invoke('update:get'),
  checkForUpdate: () => ipcRenderer.invoke('update:check'),
  startUpdate: () => ipcRenderer.invoke('update:start'),
  onUpdate: (callback) => {
    const listener = (_e, state) => callback(state);
    ipcRenderer.on('update:state', listener);
    return () => ipcRenderer.removeListener('update:state', listener);
  }
});
