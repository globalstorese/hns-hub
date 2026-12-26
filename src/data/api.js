'use strict';

// Real data from the KAYTOS service (Cloudflare). Same five functions and
// shapes as the sample data, plus the admin calls.

const TIMEOUT_MS = 10000;

// Game data (mixes, players, ranked, queue) has a CS:GO copy under /api/csgo.
let currentGame = 'cs16';
const GAME_PATH = /^\/(home|matches|matches\/[^?]{1,80}|players|players\/[^?]{1,80}|ranked|duel|live|queue|queue\/(join|leave)|qmatch\/\d{1,10}\/(pick|ban|spectate|chat)|mix\/(live|recordings|round\/\d{1,10}\/\d{1,4})|prize|prize\/(mine|requests)|prize\/\d{1,10}|prize\/\d{1,10}\/(join|leave|team|withdraw|cancel|claim|paid))(\?.*)?$/;
function setGame(game) { currentGame = game === 'csgo' ? 'csgo' : 'cs16'; }
function gamePath(path) { return currentGame === 'csgo' && GAME_PATH.test(path) ? '/csgo' + path : path; }

function makeApi(baseUrl) {
  const base = String(baseUrl || '').replace(/\/+$/, '');

  async function request(method, path, body, token) {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), TIMEOUT_MS);
    try {
      const res = await fetch(base + '/api' + gamePath(path), {
        method,
        signal: ctrl.signal,
        headers: {
          ...(body ? { 'content-type': 'application/json' } : {}),
          ...(token ? { authorization: 'Bearer ' + token } : {})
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
      const e = new Error(err.name === 'AbortError' ? 'The KAYTOS service did not answer in time.' : 'Could not reach the KAYTOS service.');
      e.status = 0;
      throw e;
    } finally {
      clearTimeout(timer);
    }
  }

  return {
    request,
    home: () => request('GET', '/home'),
    matches: () => request('GET', '/matches'),
    match: (id) => request('GET', '/matches/' + encodeURIComponent(id)),
    players: (q) => request('GET', '/players?q=' + encodeURIComponent(q || '')),
    player: (id) => request('GET', '/players/' + encodeURIComponent(id)),
    playerMatches: (id, from) => request('GET', '/players/' + encodeURIComponent(id) + '/matches?from=' + (Number(from) || 0)),
    ranked: (side) => request('GET', '/ranked?side=' + (side === 'ct' ? 'ct' : 't')),
    live: () => request('GET', '/live'),
    duel: () => request('GET', '/duel'),
    tj: () => request('GET', '/tj'),
    tjTrick: (id) => request('GET', '/tj/tricks/' + encodeURIComponent(id)),
    tjReplay: (id) => request('GET', '/tj/replay/' + encodeURIComponent(id)),
    tjLive: () => request('GET', '/tj/live'),
    mixLive: () => request('GET', '/mix/live'),
    botLive: () => request('GET', '/bot/live'),
    mixRecordings: () => request('GET', '/mix/recordings'),
    mixRound: (key, no) => request('GET', '/mix/round/' + encodeURIComponent(key) + '/' + encodeURIComponent(no)),
    tjRanked: () => request('GET', '/tj/ranked')
  };
}

module.exports = { makeApi, setGame };
