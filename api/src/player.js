// Players: sign in through Steam (OpenID 2.0) and a player token for the client.
//
// The client opens  /api/auth/steam/start  in a small window. Steam sends the
// player back to  /api/auth/steam/return , we ask Steam to confirm the answer,
// and finish on  /api/auth/steam/done#token=...  which the client reads and keeps.
// No Steam API key is needed: the name and picture come from the public profile.
import { HttpError, now } from './db.js';
import { signPayload, readToken } from './auth.js';

const STEAM_LOGIN = 'https://steamcommunity.com/openid/login';
const OPENID_NS = 'http://specs.openid.net/auth/2.0';
const PLAYER_DAYS = 30;
const STEAM_BASE = 76561197960265728n;
const PIC_OK = /^https:\/\/(([a-z0-9-]+\.)*steamstatic\.com|steamcdn-a\.akamaihd\.net)\/[\w./-]+\.(jpg|jpeg|png)$/i;

// SteamID64 -> STEAM_0:Y:Z (the form the game server and every kt_ table use).
export function fromSteam64(id64) {
  const n = BigInt(id64) - STEAM_BASE;
  return `STEAM_0:${n % 2n}:${n / 2n}`;
}

// STEAM_1:Y:Z and STEAM_0:Y:Z are the same account; keep STEAM_0.
export function normalSteam(steamid) {
  const m = /^STEAM_[0-5]:([01]):(\d{1,10})$/.exec(String(steamid || '').trim());
  return m ? `STEAM_0:${m[1]}:${m[2]}` : '';
}

function redirect(location) {
  return new Response(null, { status: 302, headers: { location, 'cache-control': 'no-store' } });
}

function page(title, text) {
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  return new Response(
    `<!doctype html><meta charset="utf-8"><title>${esc(title)}</title>` +
    `<body style="margin:0;display:grid;place-items:center;height:100vh;background:#0b0c10;color:#e8eaee;font:15px system-ui,sans-serif">` +
    `<div style="text-align:center"><h1 style="font-size:20px">${esc(title)}</h1><p style="color:#9aa3b0">${esc(text)}</p></div></body>`,
    { headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' } }
  );
}

export function steamStart(request) {
  const url = new URL(request.url);
  const origin = url.origin;
  // ?web=1: the KAYTOS website (served from this same address) instead of the desktop client.
  const back = origin + '/api/auth/steam/return' + (url.searchParams.get('web') === '1' ? '?web=1' : '');
  const q = new URLSearchParams({
    'openid.ns': OPENID_NS,
    'openid.mode': 'checkid_setup',
    'openid.return_to': back,
    'openid.realm': origin,
    'openid.identity': OPENID_NS + '/identifier_select',
    'openid.claimed_id': OPENID_NS + '/identifier_select'
  });
  return redirect(STEAM_LOGIN + '?' + q.toString());
}

async function verifyWithSteam(params) {
  const body = new URLSearchParams();
  for (const [k, v] of params) if (k.startsWith('openid.')) body.set(k, v);
  body.set('openid.mode', 'check_authentication');
  const res = await fetch(STEAM_LOGIN, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body,
    signal: AbortSignal.timeout(8000)
  });
  const text = await res.text();
  return /(^|\n)is_valid\s*:\s*true(\n|$)/.test(text);
}

async function steamProfile(id64) {
  try {
    const res = await fetch(`https://steamcommunity.com/profiles/${id64}?xml=1`, {
      headers: { 'user-agent': 'KAYTOS/1.0' },
      signal: AbortSignal.timeout(4000)
    });
    if (!res.ok) return {};
    const text = (await res.text()).slice(0, 200000);
    const cdata = (tag) => {
      const m = new RegExp(`<${tag}>\\s*<!\\[CDATA\\[([\\s\\S]*?)\\]\\]>\\s*</${tag}>`, 'i').exec(text);
      return m ? m[1].trim() : '';
    };
    const avatar = cdata('avatarFull');
    return { name: cdata('steamID').slice(0, 64), avatar: PIC_OK.test(avatar) ? avatar : '' };
  } catch {
    return {};
  }
}

export async function steamReturn(db, env, request) {
  const url = new URL(request.url);
  const p = url.searchParams;
  const origin = url.origin;
  const claimed = /^https:\/\/steamcommunity\.com\/openid\/id\/(\d{17})$/.exec(p.get('openid.claimed_id') || '');
  if (p.get('openid.mode') !== 'id_res' || !claimed
      || p.get('openid.op_endpoint') !== STEAM_LOGIN
      || !(p.get('openid.return_to') || '').startsWith(origin + '/api/auth/steam/return')) {
    return page('Sign-in failed', 'Steam did not send a valid answer. Close this window and try again.');
  }
  let ok = false;
  try {
    ok = await verifyWithSteam(p);
  } catch {
    ok = false;
  }
  if (!ok) return page('Sign-in failed', 'Steam could not confirm the sign-in. Close this window and try again.');

  const id64 = claimed[1];
  const steamid = fromSteam64(id64);
  const prof = await steamProfile(id64);
  const t = now();
  await db.query(
    `INSERT INTO kt_accounts (steam64, steamid, name, avatar, created, last_login) VALUES (?, ?, ?, ?, ?, ?)
     ON DUPLICATE KEY UPDATE steamid = VALUES(steamid),
       name = IF(VALUES(name) = '', name, VALUES(name)),
       avatar = IF(VALUES(avatar) = '', avatar, VALUES(avatar)),
       last_login = VALUES(last_login)`,
    [id64, steamid, prof.name || '', prof.avatar || '', t, t]
  );
  if (prof.avatar) {
    await db.query(
      'INSERT INTO kt_avatars (steamid, url, checked) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE url = VALUES(url), checked = VALUES(checked)',
      [steamid, prof.avatar, t]
    );
  }
  const token = await signPayload(db, env, { sid: id64, kind: 'p', exp: t + PLAYER_DAYS * 86400 });
  if (p.get('web') === '1') return redirect(origin + '/#steam=' + encodeURIComponent(token));
  return redirect(origin + '/api/auth/steam/done#token=' + encodeURIComponent(token));
}

export function steamDone() {
  return page('Signed in', 'You can close this window and go back to KAYTOS.');
}

// The signed-in player for a request (Bearer player token).
export async function authPlayer(db, env, request) {
  const header = request.headers.get('authorization') || '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : '';
  const data = await readToken(db, env, token);
  if (!data || data.kind !== 'p' || !/^\d{17}$/.test(String(data.sid))) {
    throw new HttpError(401, 'Please sign in through Steam again.');
  }
  const [[acc]] = await db.query('SELECT steam64, steamid, name, avatar FROM kt_accounts WHERE steam64 = ?', [data.sid]);
  if (!acc) throw new HttpError(401, 'Please sign in through Steam again.');
  if (!acc.name) {
    const [[pl]] = await db.query('SELECT name FROM kt_players WHERE steamid = ?', [acc.steamid]);
    acc.name = (pl && pl.name) || 'Player';
  }
  return acc;
}

export function publicAccount(acc) {
  return { steam64: acc.steam64, steamid: acc.steamid, name: acc.name, avatar: acc.avatar };
}
