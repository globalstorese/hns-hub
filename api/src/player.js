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
const PLAYER_DAYS = 365;

// The website remembers a sign-in in a cookie that pages can't read. It counts for kaytos.xyz and www.kaytos.xyz,
// lasts a year and starts over with every visit (keepSignedIn).
const COOKIE = 'kt_player';
function cookieFor(request, token, days) {
  const host = new URL(request.url).hostname;
  return `${COOKIE}=${token}; Path=/api; Max-Age=${days * 86400}; HttpOnly; Secure; SameSite=Lax` + (/(^|\.)kaytos\.xyz$/.test(host) ? '; Domain=kaytos.xyz' : '');
}
function cookieToken(request) {
  const m = new RegExp('(?:^|;\\s*)' + COOKIE + '=([A-Za-z0-9_.\\-]+)').exec(request.headers.get('cookie') || '');
  if (!m) return '';
  // changes only from our own pages
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    const from = request.headers.get('origin');
    if (!from || from !== new URL(request.url).origin) return '';
  }
  return m[1];
}
const withCookie = (body, cookie) => new Response(JSON.stringify(body), { headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store', 'set-cookie': cookie } });

// GET /me: who is signed in, and a fresh cookie when the last one is more than a day old
export async function meKeep(db, env, request) {
  const acc = await authPlayer(db, env, request);
  const body = { account: publicAccount(acc) };
  const header = request.headers.get('authorization') || '', bearer = header.startsWith('Bearer ') ? header.slice(7) : '';
  const url = new URL(request.url);
  if (url.searchParams.get('web') !== '1') return body;
  const kept = await readToken(db, env, cookieToken(request)), had = bearer ? await readToken(db, env, bearer) : kept;
  if (!had || had.exp < now() + 2 * 86400) return body;          // short ones (the in-game window) are not made longer
  if (kept && String(kept.sid) === String(acc.steam64) && kept.exp > now() + (PLAYER_DAYS - 1) * 86400) return body;
  const token = await signPayload(db, env, { sid: String(acc.steam64), kind: 'p', exp: now() + PLAYER_DAYS * 86400 });
  return withCookie({ ...body, kept: true }, cookieFor(request, token, PLAYER_DAYS));
}
export function signOut(request) { return withCookie({ ok: true }, cookieFor(request, 'out', 0)); }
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
  const pair = String(url.searchParams.get('pair') || '').toUpperCase().replace(/[^A-Z0-9]/g, '');
  const back = origin + '/api/auth/steam/return' + (PAIR_CODE.test(pair) ? '?pair=' + pair : url.searchParams.get('web') === '1' ? '?web=1' : '');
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
  // signing in for another device (the phone sign-in): ask before handing the account over
  const pair = String(p.get('pair') || '');
  if (PAIR_CODE.test(pair)) {
    await ensurePair(db);
    const [[row]] = await db.query('SELECT code FROM kt_pair WHERE code = ? AND approved IS NULL AND created > ?', [pair, t - PAIR_SECS]);
    if (!row) return page('Code expired', 'This sign-in code has expired. Make a new one on your computer and scan it again.');
    const ticket = await signPayload(db, env, { sid: id64, kind: 'pair', code: pair, exp: t + 300 });
    return pairConfirmPage(pair, prof.name || 'your Steam account', ticket);
  }
  const token = await signPayload(db, env, { sid: id64, kind: 'p', exp: t + PLAYER_DAYS * 86400 });
  if (p.get('web') === '1') {
    return new Response(null, { status: 302, headers: { location: origin + '/#steam=' + encodeURIComponent(token), 'cache-control': 'no-store', 'set-cookie': cookieFor(request, token, PLAYER_DAYS) } });
  }
  return redirect(origin + '/api/auth/steam/done#token=' + encodeURIComponent(token));
}

// ---------------------------------------------------------------------------
// Sign in with your phone: for computers that can't open Steam's login page.
// 1. The computer asks for a code (POST /auth/pair) and shows it with a QR code.
// 2. The phone opens /auth/steam/start?pair=CODE, signs in to Steam, and confirms.
// 3. The computer asks (POST /auth/pair/poll with its secret) until it gets a token.
// ---------------------------------------------------------------------------
const PAIR_SECS = 600;
const PAIR_CODE = /^[A-HJ-NP-Z2-9]{8}$/;
const PAIR_ALPHA = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
let pairReady = false;
async function ensurePair(db) {
  if (pairReady) return;
  await db.query(`CREATE TABLE IF NOT EXISTS kt_pair (code CHAR(8) NOT NULL PRIMARY KEY, secret CHAR(64) NOT NULL,
    created INT UNSIGNED NOT NULL, steam64 VARCHAR(20) NULL, approved INT UNSIGNED NULL) DEFAULT CHARSET=ascii`);
  pairReady = true;
}
const randomHex = (n) => [...crypto.getRandomValues(new Uint8Array(n))].map((b) => b.toString(16).padStart(2, '0')).join('');

export async function pairStart(db, request) {
  await ensurePair(db);
  const t = now();
  await db.query('DELETE FROM kt_pair WHERE created < ?', [t - PAIR_SECS]);
  const [[{ n }]] = await db.query('SELECT COUNT(*) AS n FROM kt_pair');
  if (Number(n) > 500) throw new HttpError(429, 'Too many sign-in codes right now. Try again in a few minutes.');
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  const code = [...bytes].map((b) => PAIR_ALPHA[b % PAIR_ALPHA.length]).join('');
  const secret = randomHex(32);
  await db.query('INSERT INTO kt_pair (code, secret, created) VALUES (?, ?, ?)', [code, secret, t]);
  const origin = new URL(request.url).origin;
  return { code, secret, expires: PAIR_SECS, url: origin + '/api/auth/steam/start?pair=' + code, enterUrl: origin + '/pair' };
}

export async function pairPoll(db, env, body) {
  await ensurePair(db);
  const code = String(body.code || ''), secret = String(body.secret || '');
  if (!PAIR_CODE.test(code) || !/^[0-9a-f]{64}$/.test(secret)) throw new HttpError(400, 'Bad request.');
  const t = now();
  const [[row]] = await db.query('SELECT steam64, approved, created FROM kt_pair WHERE code = ? AND secret = ?', [code, secret]);
  if (!row || row.created < t - PAIR_SECS) throw new HttpError(410, 'This code has expired. Make a new one.');
  if (!row.approved || !/^\d{17}$/.test(String(row.steam64))) return { status: 'waiting' };
  await db.query('DELETE FROM kt_pair WHERE code = ?', [code]);       // a code signs in once
  const token = await signPayload(db, env, { sid: String(row.steam64), kind: 'p', exp: t + PLAYER_DAYS * 86400 });
  return { status: 'done', token };
}

export async function pairConfirm(db, env, request) {
  await ensurePair(db);
  let ticket = '';
  try { ticket = String((await request.formData()).get('ticket') || ''); } catch { ticket = ''; }
  const data = await readToken(db, env, ticket);
  if (!data || data.kind !== 'pair' || !PAIR_CODE.test(String(data.code)) || !/^\d{17}$/.test(String(data.sid))) {
    return page('Sign-in failed', 'This confirmation has expired. Scan the code on your computer again.');
  }
  const t = now();
  const [res] = await db.query('UPDATE kt_pair SET steam64 = ?, approved = ? WHERE code = ? AND approved IS NULL AND created > ?',
    [String(data.sid), t, data.code, t - PAIR_SECS]);
  if (!res.affectedRows) return page('Code expired', 'This sign-in code has expired or was already used. Make a new one on your computer.');
  return page('Done', 'Your computer signs in within a few seconds. You can close this page.');
}

function pairConfirmPage(code, name, ticket) {
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const shown = code.slice(0, 4) + '-' + code.slice(4);
  return new Response(
    `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Sign in on your computer</title>` +
    `<body style="margin:0;min-height:100vh;display:grid;place-items:center;background:#0b0c10;color:#e8eaee;font:16px system-ui,sans-serif;padding:20px;box-sizing:border-box">` +
    `<form method="post" action="/api/auth/pair/confirm" style="max-width:380px;text-align:center;display:flex;flex-direction:column;gap:14px">` +
    `<h1 style="font-size:21px;margin:0">Sign in on your computer?</h1>` +
    `<p style="color:#9aa3b0;margin:0;line-height:1.5">This signs <b style="color:#e8eaee">${esc(name)}</b> in to KAYTOS on the computer that shows this code:</p>` +
    `<div style="font:700 30px ui-monospace,monospace;letter-spacing:.12em;color:#2ae4f8">${esc(shown)}</div>` +
    `<p style="color:#9aa3b0;margin:0;line-height:1.5;font-size:14px">Only confirm if that code is on a screen in front of you right now. Never confirm a code someone sent you.</p>` +
    `<input type="hidden" name="ticket" value="${esc(ticket)}">` +
    `<button type="submit" style="padding:14px;border:0;border-radius:10px;background:#2ae4f8;color:#041014;font:700 16px system-ui,sans-serif">Yes, sign in on my computer</button>` +
    `</form></body>`,
    { headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-frame-options': 'DENY' } }
  );
}

export function steamDone() {
  return page('Signed in', 'You can close this window and go back to KAYTOS.');
}

// The signed-in player for a request (Bearer player token).
export async function authPlayer(db, env, request) {
  const header = request.headers.get('authorization') || '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : '';
  let data = token ? await readToken(db, env, token) : null;
  if (!data) data = await readToken(db, env, cookieToken(request));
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
