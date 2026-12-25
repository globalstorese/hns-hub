// Admin page: login, owner setup and every admin action.
// Each action checks the logged-in user's role, and is written to history.
import * as items from './items.js';
import { HttpError, now, getSetting, setSetting, ensureSetting } from './db.js';
import { cancelActive as queueCancel, activeSummary as queueActive } from './queue.js';
import {
  hashPassword, checkPassword, validPassword, validUsername,
  makeToken, readToken, can, sameText, ROLE_PERMS
} from './auth.js';
import { liveState } from './public.js';
import { resetRatings } from './ratings.js';
import { liveState as tjLiveState } from './tj.js';

const LOCK_AFTER = 5;           // failed logins before a lock
const LOCK_SECONDS = 10 * 60;

// In-game admin presets (AMX Mod X flags). HnsMatchSystem: f = Watcher, m = Full Watcher.
export const ADMIN_PRESETS = {
  watcher: { label: 'Watcher', flags: 'fi' },
  fullwatcher: { label: 'Full Watcher', flags: 'cfim' },
  admin: { label: 'Admin', flags: 'bcdefijmu' },
  owner: { label: 'Owner', flags: 'abcdefghijklmnopqrstu' }
};

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// Accepts STEAM_0:1:123, a 17-digit SteamID64 or a steamcommunity.com/profiles/ link.
export function normalizeSteamId(input) {
  const text = String(input || '').trim();
  const classic = /^STEAM_[0-5]:([01]):(\d{1,10})$/i.exec(text);
  if (classic) return `STEAM_0:${classic[1]}:${classic[2]}`;
  const id64 = /(?:profiles\/)?(7656119\d{10})\/?$/.exec(text);
  if (id64) {
    const n = BigInt(id64[1]) - 76561197960265728n;
    return `STEAM_0:${n % 2n}:${n / 2n}`;
  }
  return null;
}

function cleanText(value, max) {
  return String(value == null ? '' : value).replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, max);
}

function requireSteam(value) {
  const steam = normalizeSteamId(value);
  if (!steam) {
    throw new HttpError(400, 'Enter a SteamID like STEAM_0:1:12345678, or a steamcommunity.com/profiles/… link.');
  }
  return steam;
}

function need(user, perm) {
  if (!can(user, perm)) throw new HttpError(403, 'Your role is not allowed to do that.');
}

async function log(db, user, action, targetId, targetName, details) {
  await db.query(
    'INSERT INTO kt_actions (at, source, admin, action, target_id, target_name, details) VALUES (?, ?, ?, ?, ?, ?, ?)',
    [now(), 'panel', user.username, action, targetId || '', cleanText(targetName, 64), cleanText(details, 255)]
  );
}

async function command(db, user, action, steamid = '', arg = '') {
  const [res] = await db.query(
    'INSERT INTO kt_commands (action, steamid, arg, admin, created) VALUES (?, ?, ?, ?, ?)',
    [action, steamid, cleanText(arg, 128), user.username, now()]
  );
  return res.insertId;
}

async function onlineName(db, steamid) {
  const [[p]] = await db.query('SELECT name FROM kt_live_players WHERE steamid = ?', [steamid]);
  if (p) return p.name;
  const [[k]] = await db.query('SELECT name FROM kt_players WHERE steamid = ?', [steamid]);
  return k ? k.name : '';
}

function publicUser(u) {
  return { id: u.id, username: u.username, role: u.role, perms: ROLE_PERMS[u.role] || [] };
}

// ---------------------------------------------------------------------------
// Setup and login
// ---------------------------------------------------------------------------

// Before the first owner exists, creating one needs a setup code: SETUP_KEY if
// set, otherwise a code the service makes and the game server prints in its
// console (kt_setupcode), so only someone with server access can see it.
function makeSetupCode() {
  const letters = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const b = crypto.getRandomValues(new Uint8Array(12));
  const code = Array.from(b, (x) => letters[x % letters.length]).join('');
  return code.slice(0, 4) + '-' + code.slice(4, 8) + '-' + code.slice(8);
}

export async function setupStatus(db, env) {
  const [[row]] = await db.query('SELECT COUNT(*) AS n FROM kt_panel_users');
  const needsOwner = Number(row.n) === 0;
  if (needsOwner && !env.SETUP_KEY) {
    await ensureSetting(db, 'setup_code', makeSetupCode);
  }
  return { needsOwner, codeFrom: env.SETUP_KEY ? 'key' : 'console' };
}

export async function setupOwner(db, env, body) {
  if (!(await setupStatus(db, env)).needsOwner) {
    throw new HttpError(409, 'An owner already exists. Log in instead.');
  }
  const expected = env.SETUP_KEY || (await getSetting(db, 'setup_code'));
  if (!expected) {
    throw new HttpError(409, 'Open the login page once more to get a setup code.');
  }
  if (!sameText(String(body.setupKey || '').trim().toUpperCase(), String(expected).toUpperCase())) {
    throw new HttpError(403, 'Wrong setup code.');
  }
  if (!validUsername(body.username)) throw new HttpError(400, 'Username: 3-32 letters, numbers, . _ or -');
  if (!validPassword(body.password)) throw new HttpError(400, 'Password must be at least 8 characters.');
  const hash = await hashPassword(body.password);
  const [res] = await db.query(
    'INSERT INTO kt_panel_users (username, pass_hash, role, created, created_by) VALUES (?, ?, ?, ?, ?)',
    [body.username, hash, 'owner', now(), 'setup']
  );
  const user = { id: res.insertId, username: body.username, role: 'owner' };
  await db.query("DELETE FROM kt_settings WHERE name = 'setup_code'");
  await log(db, user, 'panel-setup', '', body.username, 'Owner account created');
  return { token: await makeToken(db, env, user.id), user: publicUser(user) };
}

export async function login(db, env, body) {
  const username = String(body.username || '');
  const [[u]] = await db.query('SELECT * FROM kt_panel_users WHERE username = ?', [username]);
  const t = now();
  if (u && u.locked_until > t) {
    throw new HttpError(429, 'Too many wrong passwords. Try again in a few minutes.');
  }
  const ok = u && !u.disabled && (await checkPassword(String(body.password || ''), u.pass_hash));
  if (!ok) {
    if (u) {
      const failed = u.failed + 1;
      await db.query('UPDATE kt_panel_users SET failed = ?, locked_until = ? WHERE id = ?',
        [failed >= LOCK_AFTER ? 0 : failed, failed >= LOCK_AFTER ? t + LOCK_SECONDS : 0, u.id]);
    } else {
      await checkPassword('x', 'pbkdf2$100000$AAAAAAAAAAAAAAAAAAAAAA$AAAA'); // same timing as a real check
    }
    throw new HttpError(401, 'Wrong username or password.');
  }
  await db.query('UPDATE kt_panel_users SET failed = 0, locked_until = 0, last_login = ? WHERE id = ?', [t, u.id]);
  return { token: await makeToken(db, env, u.id), user: publicUser(u) };
}

export async function authUser(db, env, request) {
  const header = request.headers.get('authorization') || '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : '';
  const data = await readToken(db, env, token);
  if (!data) throw new HttpError(401, 'Please log in again.');
  const [[u]] = await db.query('SELECT id, username, role, disabled FROM kt_panel_users WHERE id = ?', [data.uid]);
  if (!u || u.disabled) throw new HttpError(401, 'This login no longer has access.');
  return u;
}

// ---------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------

export async function overview(db, user) {
  need(user, 'view');
  const live = await liveState(db);
  const [maps] = await db.query('SELECT name, category FROM kt_maps ORDER BY category, name');
  let onlineWhitelisted = new Set();
  if (live && live.online.length) {
    const [rows] = await db.query('SELECT steamid FROM kt_whitelist WHERE steamid IN (?)', [live.online.map((p) => p.id)]);
    onlineWhitelisted = new Set(rows.map((r) => r.steamid));
  }
  return {
    queueMix: await queueActive(db),
    me: publicUser(user),
    live: live && { ...live, online: live.online.map((p) => ({ ...p, whitelisted: onlineWhitelisted.has(p.id) })) },
    maps
  };
}

export async function kick(db, user, body) {
  need(user, 'kick');
  const steam = requireSteam(body.steamid);
  const reason = cleanText(body.reason, 100) || 'Kicked by an admin';
  const name = await onlineName(db, steam);
  const id = await command(db, user, 'kick', steam, reason);
  await log(db, user, 'kick', steam, name, reason);
  return { commandId: id };
}

export async function slay(db, user, body) {
  need(user, 'slay');
  const steam = requireSteam(body.steamid);
  const name = await onlineName(db, steam);
  const id = await command(db, user, 'slay', steam);
  await log(db, user, 'slay', steam, name, '');
  return { commandId: id };
}

export async function ban(db, user, body) {
  need(user, 'ban');
  const steam = requireSteam(body.steamid);
  const minutes = Math.max(0, Math.min(525600, Math.floor(Number(body.minutes) || 0)));
  const reason = cleanText(body.reason, 128) || 'Banned';
  const name = cleanText(body.name, 64) || (await onlineName(db, steam));
  const t = now();
  await db.query('UPDATE kt_bans SET active = 0, unbanned_by = ?, unbanned_at = ? WHERE steamid = ? AND active = 1',
    [user.username + ' (replaced)', t, steam]);
  await db.query('INSERT INTO kt_bans (steamid, name, reason, admin, created, expires, active) VALUES (?, ?, ?, ?, ?, ?, 1)',
    [steam, name, reason, user.username, t, minutes ? t + minutes * 60 : 0]);
  const id = await command(db, user, 'ban', steam, reason);
  await log(db, user, 'ban', steam, name, (minutes ? `${minutes} min` : 'Permanent') + ': ' + reason);
  return { commandId: id };
}

export async function unban(db, user, body) {
  need(user, 'unban');
  const [[b]] = await db.query('SELECT * FROM kt_bans WHERE id = ?', [Number(body.id) || 0]);
  if (!b) throw new HttpError(404, 'Ban not found.');
  if (!b.active) return { ok: true };
  await db.query('UPDATE kt_bans SET active = 0, unbanned_by = ?, unbanned_at = ? WHERE id = ?', [user.username, now(), b.id]);
  const id = await command(db, user, 'unban', b.steamid);
  await log(db, user, 'unban', b.steamid, b.name, b.reason);
  return { commandId: id };
}

export async function changeMap(db, user, body) {
  need(user, 'map');
  const [[m]] = await db.query('SELECT name FROM kt_maps WHERE name = ?', [String(body.map || '')]);
  if (!m) throw new HttpError(400, 'That map is not in the server\'s map list.');
  const id = await command(db, user, 'map', '', m.name);
  await log(db, user, 'map', '', '', m.name);
  return { commandId: id };
}

// ---------------------------------------------------------------------------
// Trick Jump server: live state, its maps, map change
// ---------------------------------------------------------------------------

export async function tjOverview(db, user) {
  need(user, 'view');
  const live = await tjLiveState(db);
  const [maps] = await db.query(
    `SELECT m.name, m.triggers, COALESCE(t.n, 0) AS tricks
     FROM tj_maps m
     LEFT JOIN (SELECT map, COUNT(*) AS n FROM tj_tricks WHERE deleted = 0 GROUP BY map) t ON t.map = m.name
     ORDER BY (COALESCE(t.n, 0) > 0) DESC, m.triggers DESC, m.name`
  );
  const [admins] = await db.query('SELECT steamid, name, role, added_by, created FROM tj_admins ORDER BY role DESC, name');
  await items.migrateOld(db);
  const [hats] = await db.query(
    `SELECT i.id, i.owner AS steamid, i.kind, i.variant, i.serial, i.note AS reason, i.created,
            COALESCE((SELECT p.name FROM kt_players p WHERE p.steamid = i.owner LIMIT 1),
                     (SELECT a.name FROM kt_accounts a WHERE a.steamid = i.owner LIMIT 1), '') AS name
     FROM kt_items i ORDER BY i.created DESC LIMIT 1000`);
  const [tricks] = await db.query(
    `SELECT t.id, t.map, t.name, t.tier, t.route_names, t.creator_name, t.created_at,
            COALESCE(s.runs, 0) AS runs, COALESCE(s.players, 0) AS players, s.best,
            r.time_ms AS replay_ms, r.name AS replay_name
     FROM tj_tricks t
     LEFT JOIN (SELECT trick_id, COUNT(*) AS runs, COUNT(DISTINCT steamid) AS players, MIN(time_ms) AS best FROM tj_times GROUP BY trick_id) s ON s.trick_id = t.id
     LEFT JOIN tj_replays r ON r.trick_id = t.id
     WHERE t.deleted = 0
     ORDER BY t.map, t.tier, t.id`
  );
  return {
    live,
    tricks: tricks.map((t) => ({
      id: String(t.id), map: t.map, name: t.name, tier: t.tier, route: t.route_names, creator: t.creator_name, created: t.created_at,
      runs: Number(t.runs), players: Number(t.players), best: t.best == null ? null : Number(t.best),
      replay: t.replay_ms ? { timeMs: Number(t.replay_ms), name: t.replay_name } : null
    })),
    maps: maps.map((m) => ({ name: m.name, triggers: Boolean(m.triggers), tricks: Number(m.tricks) })),
    admins: admins.map((a) => ({ steamid: a.steamid, name: a.name, role: a.role === 2 ? 'admin' : 'tadmin', addedBy: a.added_by, created: a.created })),
    hats: hats.map((h) => ({ id: Number(h.id), steamid: h.steamid, color: h.kind === 'cape' ? `cape-${h.variant}` : h.kind === 'pack' ? `pack-${h.variant}` : h.kind === 'mask' ? `mask-${h.variant}` : h.variant, serial: Number(h.serial), name: h.name, reason: h.reason, created: h.created })),
    hatColors: HAT_COLORS,
    capes: CAPES,
    packs: ['pack-rainbow', 'pack-unique', 'pack-shell', 'mask-gas']
  };
}

// Trick Jump admins: 'tadmin' = can create tricks (flag m), 'admin' = full in-game admin.
export async function tjAdminAdd(db, user, body) {
  need(user, 'admins');
  const steam = requireSteam(body.steamid);
  const role = body.role === 'admin' ? 2 : 1;
  const name = cleanText(body.name, 64) || (await onlineName(db, steam));
  await db.query(
    'INSERT INTO tj_admins (steamid, name, role, added_by, created) VALUES (?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE name = VALUES(name), role = VALUES(role)',
    [steam, name, role, user.username, now()]
  );
  await log(db, user, 'tj_admin-add', steam, name, role === 2 ? 'Admin' : 'TAdmin');
  return { ok: true };
}

export async function tjAdminRemove(db, user, steamid) {
  need(user, 'admins');
  const steam = requireSteam(decodeURIComponent(String(steamid)));
  const [[a]] = await db.query('SELECT name FROM tj_admins WHERE steamid = ?', [steam]);
  await db.query('DELETE FROM tj_admins WHERE steamid = ?', [steam]);
  await log(db, user, 'tj_admin-remove', steam, a ? a.name : '', '');
  return { ok: true };
}

// Party hats: one row per colour a player may wear; 'all' = every colour.
export const HAT_COLORS = ['red', 'yellow', 'green', 'blue', 'purple', 'white', 'black', 'rainbow', 'gold', 'unique'];
// Capes: blue / red / green outline (white inside) with a knife, grenade or jumping-person emblem.
export const CAPES = ['blue', 'red', 'green'].flatMap((c) => ['knife', 'nade', 'jumper'].map((e) => `cape-${c}-${e}`));

export async function tjHatAdd(db, user, body) {
  need(user, 'admins');
  const steam = requireSteam(body.steamid);
  const color = String(body.color || '').toLowerCase();
  const types = color === 'all' ? [...HAT_COLORS, ...CAPES, 'pack-rainbow', 'pack-unique', 'pack-shell', 'mask-gas'].map((c) => items.typeFromColor(c)) : [items.typeFromColor(color)];
  const count = Math.max(1, Math.min(50, Number(body.count) || 1));
  if (!types[0]) throw new HttpError(400, 'Pick a hat or a cape.');
  const name = cleanText(body.name, 64) || (await onlineName(db, steam));
  const reason = cleanText(body.reason, 160);
  for (const t of types) for (let n = 0; n < count; n++) await items.createItem(db, steam, t.kind, t.variant, 'grant', `by ${user.username}${reason ? ': ' + reason : ''}`);
  await log(db, user, 'tj_hat-add', steam, name, color);
  return { ok: true };
}

// Take one item of that type back (the newest), or one exact item with ?id.
export async function tjHatRemove(db, user, steamid, color) {
  need(user, 'admins');
  const steam = requireSteam(decodeURIComponent(String(steamid)));
  const t = items.typeFromColor(decodeURIComponent(color || ''));
  if (!t) throw new HttpError(400, 'Unknown item.');
  const [[it]] = await db.query('SELECT id FROM kt_items WHERE owner = ? AND kind = ? AND variant = ? ORDER BY serial DESC LIMIT 1', [steam, t.kind, t.variant]);
  if (!it) throw new HttpError(404, 'They do not have that item.');
  const out = await items.adminRemove(db, it.id);
  await log(db, user, 'tj_hat-remove', steam, '', `${out.item.name} #${out.item.serial}`);
  return { ok: true };
}

export async function tjItems(db, user) {
  need(user, 'view');
  return items.adminItems(db);
}

export async function tjItemRemove(db, user, id) {
  need(user, 'admins');
  const out = await items.adminRemove(db, id);
  await log(db, user, 'tj_item-remove', '', '', `${out.item.name} #${out.item.serial}`);
  return { ok: true };
}

export async function tjTradeRevert(db, user, id) {
  need(user, 'admins');
  const out = await items.adminRevert(db, id);
  await log(db, user, 'tj_trade-revert', '', '', `trade #${Number(id)}`);
  return out;
}

export async function tjChangeMap(db, user, body) {
  need(user, 'map');
  const [[m]] = await db.query('SELECT name FROM tj_maps WHERE name = ?', [String(body.map || '')]);
  if (!m) throw new HttpError(400, 'That map is not on the Trick Jump server.');
  const [res] = await db.query(
    'INSERT INTO tj_commands (action, arg, admin, created) VALUES (?, ?, ?, ?)',
    ['map', m.name, user.username, now()]
  );
  await log(db, user, 'tj_map', '', '', m.name);
  return { commandId: res.insertId };
}

// --- Trick Jump: tricks, times, replays ---------------------------------------
// The database changes right away; the Trick Jump server is told through
// tj_commands so it drops the trick / reloads the times / deletes the replay
// file within a few seconds (or when it next starts, if it is offline).

async function tjTrickRow(db, id) {
  const [[t]] = await db.query('SELECT id, map, name, tier FROM tj_tricks WHERE id = ? AND deleted = 0', [Number(id) || 0]);
  if (!t) throw new HttpError(404, 'That trick does not exist (any more).');
  return t;
}

async function tjCommand(db, user, action, arg) {
  const [res] = await db.query(
    'INSERT INTO tj_commands (action, arg, admin, created) VALUES (?, ?, ?, ?)',
    [action, String(arg), user.username, now()]
  );
  return res.insertId;
}

export async function tjTrick(db, user, id) {
  need(user, 'view');
  const t = await tjTrickRow(db, id);
  const [rows] = await db.query(
    `SELECT g.steamid, g.best, g.runs, COALESCE(p.name, g.name) AS name
     FROM (SELECT steamid, MIN(time_ms) AS best, COUNT(*) AS runs, MAX(name) AS name FROM tj_times WHERE trick_id = ? GROUP BY steamid) g
     LEFT JOIN tj_players p ON p.steamid = g.steamid
     ORDER BY g.best ASC, g.steamid`,
    [t.id]
  );
  const [[r]] = await db.query('SELECT time_ms, name FROM tj_replays WHERE trick_id = ?', [t.id]);
  return {
    id: String(t.id), name: t.name, tier: t.tier, map: t.map,
    replay: r ? { timeMs: Number(r.time_ms), name: r.name } : null,
    times: rows.map((x, i) => ({ rank: i + 1, steamid: x.steamid, name: x.name, best: Number(x.best), runs: Number(x.runs) }))
  };
}

export async function tjTrickDelete(db, user, id) {
  need(user, 'tricks');
  const t = await tjTrickRow(db, id);
  await db.query('UPDATE tj_tricks SET deleted = 1 WHERE id = ?', [t.id]);
  await db.query('DELETE FROM tj_replays WHERE trick_id = ?', [t.id]);
  const commandId = await tjCommand(db, user, 'trick_del', t.id);
  await log(db, user, 'tj_trick-delete', String(t.id), t.name, `Tier ${t.tier} · ${t.map}`);
  return { commandId };
}

export async function tjReplayDelete(db, user, id) {
  need(user, 'tricks');
  const t = await tjTrickRow(db, id);
  await db.query('DELETE FROM tj_replays WHERE trick_id = ?', [t.id]);
  const commandId = await tjCommand(db, user, 'replay_del', t.id);
  await log(db, user, 'tj_replay-delete', String(t.id), t.name, '');
  return { commandId };
}

// Remove every time a player has on a trick (their record on it).
export async function tjTimesDelete(db, user, id, steamid) {
  need(user, 'tricks');
  const t = await tjTrickRow(db, id);
  const steam = decodeURIComponent(String(steamid)).trim();
  if (!/^[A-Za-z0-9_:\-]{3,32}$/.test(steam)) throw new HttpError(400, 'Bad SteamID.');
  const [[p]] = await db.query('SELECT MAX(name) AS name, MIN(time_ms) AS best FROM tj_times WHERE trick_id = ? AND steamid = ?', [t.id, steam]);
  if (!p || p.best == null) throw new HttpError(404, 'That player has no time on this trick.');
  const [[top]] = await db.query('SELECT MIN(time_ms) AS best FROM tj_times WHERE trick_id = ?', [t.id]);
  const wasFirst = Number(p.best) === Number(top.best);
  await db.query('DELETE FROM tj_times WHERE trick_id = ? AND steamid = ?', [t.id, steam]);
  // the #1 run is gone, so its replay goes too
  if (wasFirst) await db.query('DELETE FROM tj_replays WHERE trick_id = ? AND time_ms <= ?', [t.id, Number(p.best)]);
  const commandId = await tjCommand(db, user, 'times', t.id);
  await log(db, user, 'tj_time-delete', steam, p.name || steam, `${t.name} · best ${p.best} ms`);
  return { commandId, replayRemoved: wasFirst };
}

export async function tjCommandStatus(db, user, id) {
  need(user, 'view');
  const [[c]] = await db.query('SELECT id, action, status, result FROM tj_commands WHERE id = ?', [Number(id) || 0]);
  if (!c) throw new HttpError(404, 'Not found.');
  return c;
}

export async function bans(db, user) {
  need(user, 'view');
  const [rows] = await db.query('SELECT * FROM kt_bans ORDER BY active DESC, created DESC LIMIT 200');
  const t = now();
  return rows.map((b) => ({
    id: b.id, steamid: b.steamid, name: b.name, reason: b.reason, admin: b.admin,
    created: b.created, expires: b.expires,
    active: Boolean(b.active) && (b.expires === 0 || b.expires > t),
    unbannedBy: b.unbanned_by, unbannedAt: b.unbanned_at
  }));
}

export async function whitelist(db, user) {
  need(user, 'view');
  const [rows] = await db.query('SELECT * FROM kt_whitelist ORDER BY added_at DESC');
  return rows.map((w) => ({ steamid: w.steamid, name: w.name, note: w.note, addedBy: w.added_by, addedAt: w.added_at }));
}

export async function whitelistAdd(db, user, body) {
  need(user, 'whitelist');
  const steam = requireSteam(body.steamid);
  const name = cleanText(body.name, 64);
  const note = cleanText(body.note, 128);
  await db.query(
    `INSERT INTO kt_whitelist (steamid, name, note, added_by, added_at) VALUES (?, ?, ?, ?, ?)
     ON DUPLICATE KEY UPDATE name = VALUES(name), note = VALUES(note)`,
    [steam, name, note, user.username, now()]
  );
  await command(db, user, 'reload');
  await log(db, user, 'whitelist-add', steam, name, note);
  return { steamid: steam };
}

export async function whitelistRemove(db, user, steamid) {
  need(user, 'whitelist');
  const steam = requireSteam(decodeURIComponent(steamid));
  const [[w]] = await db.query('SELECT name FROM kt_whitelist WHERE steamid = ?', [steam]);
  await db.query('DELETE FROM kt_whitelist WHERE steamid = ?', [steam]);
  await command(db, user, 'reload');
  await log(db, user, 'whitelist-remove', steam, w ? w.name : '', '');
  return { ok: true };
}

export async function admins(db, user) {
  need(user, 'view');
  const [rows] = await db.query('SELECT * FROM kt_admins ORDER BY added_at DESC');
  return {
    presets: ADMIN_PRESETS,
    list: rows.map((a) => ({ steamid: a.steamid, name: a.name, flags: a.flags, addedBy: a.added_by, addedAt: a.added_at }))
  };
}

export async function adminAdd(db, user, body) {
  need(user, 'admins');
  const steam = requireSteam(body.steamid);
  const preset = ADMIN_PRESETS[body.preset];
  const flags = preset ? preset.flags : String(body.flags || '').replace(/[^a-z]/g, '').slice(0, 26);
  if (!flags) throw new HttpError(400, 'Pick a rank.');
  const name = cleanText(body.name, 64) || (await onlineName(db, steam));
  await db.query(
    `INSERT INTO kt_admins (steamid, name, flags, added_by, added_at) VALUES (?, ?, ?, ?, ?)
     ON DUPLICATE KEY UPDATE name = VALUES(name), flags = VALUES(flags)`,
    [steam, name, flags, user.username, now()]
  );
  await command(db, user, 'reload');
  await log(db, user, 'admin-add', steam, name, preset ? preset.label : `flags ${flags}`);
  return { steamid: steam };
}

export async function adminRemove(db, user, steamid) {
  need(user, 'admins');
  const steam = requireSteam(decodeURIComponent(steamid));
  const [[a]] = await db.query('SELECT name FROM kt_admins WHERE steamid = ?', [steam]);
  await db.query('DELETE FROM kt_admins WHERE steamid = ?', [steam]);
  await command(db, user, 'reload', steam);
  await log(db, user, 'admin-remove', steam, a ? a.name : '', '');
  return { ok: true };
}

// Stop the running queue mix (the server opens up again for everyone).
export async function cancelQueueMix(db, user) {
  need(user, 'kick');
  const res = await queueCancel(db, 'Canceled by ' + user.username);
  await log(db, user, 'qmatch', '', '', 'Canceled queue mix #' + res.id);
  return res;
}

export async function settings(db, user) {
  need(user, 'view');
  return { serverAddress: (await getSetting(db, 'server_address')) || '' };
}

// CS:GO server settings (stored in cg_settings).
export async function csgoSettings(db, user) {
  need(user, 'view');
  return {
    serverAddress: (await getSetting(db, 'server_address')) || '',
    queueMaps: (await getSetting(db, 'queue_maps')) || ''
  };
}

export async function saveCsgoSettings(db, user, body) {
  need(user, 'users');
  const addr = cleanText(body.serverAddress, 64);
  if (addr && !/^[A-Za-z0-9.\-]+(:\d{1,5})?$/.test(addr)) {
    throw new HttpError(400, 'Server address should look like 123.45.67.89:27015');
  }
  const maps = String(body.queueMaps || '').split(/[\s,]+/).map((m) => m.trim()).filter((m) => /^[\w.\-]{1,64}$/.test(m));
  await setSetting(db, 'server_address', addr);
  await setSetting(db, 'queue_maps', [...new Set(maps)].join(','));
  await log(db, user, 'settings', '', '', 'CS:GO: ' + (addr ? 'server ' + addr : 'server cleared') + (maps.length ? ', maps ' + maps.join(' ') : ''));
  return { serverAddress: addr, queueMaps: maps.join(',') };
}

// Owner: start ranked over. Every mix is rated again from 1000, oldest first.
export async function resetRanked(db, user) {
  need(user, 'users');
  await resetRatings(db);
  await log(db, user, 'ranked', '', '', 'Ranked ratings reset; all mixes will be rated again');
  return { ok: true };
}

export async function saveSettings(db, user, body) {
  need(user, 'users');
  const addr = cleanText(body.serverAddress, 64);
  if (addr && !/^[A-Za-z0-9.\-]+(:\d{1,5})?$/.test(addr)) {
    throw new HttpError(400, 'Server address should look like 123.45.67.89:27015');
  }
  await setSetting(db, 'server_address', addr);
  await log(db, user, 'settings', '', '', addr ? 'Server address ' + addr : 'Server address cleared');
  return { serverAddress: addr };
}

export async function history(db, user, limit) {
  need(user, 'view');
  const n = Math.max(1, Math.min(500, Number(limit) || 150));
  const [rows] = await db.query('SELECT * FROM kt_actions ORDER BY id DESC LIMIT ?', [n]);
  return rows.map((a) => ({
    id: a.id, at: a.at, source: a.source, admin: a.admin, action: a.action,
    targetId: a.target_id, targetName: a.target_name, details: a.details
  }));
}

export async function commandStatus(db, user, id) {
  need(user, 'view');
  const [[c]] = await db.query('SELECT id, action, status, result FROM kt_commands WHERE id = ?', [Number(id) || 0]);
  if (!c) throw new HttpError(404, 'Not found.');
  return c;
}

// ---------------------------------------------------------------------------
// Panel logins (owner only)
// ---------------------------------------------------------------------------

export async function users(db, user) {
  need(user, 'users');
  const [rows] = await db.query('SELECT id, username, role, created, created_by, disabled, last_login FROM kt_panel_users ORDER BY id');
  return rows.map((u) => ({
    id: u.id, username: u.username, role: u.role, created: u.created,
    createdBy: u.created_by, disabled: Boolean(u.disabled), lastLogin: u.last_login
  }));
}

function validRole(role) {
  if (!Object.prototype.hasOwnProperty.call(ROLE_PERMS, role)) throw new HttpError(400, 'Role must be owner, admin or watcher.');
  return role;
}

export async function userAdd(db, user, body) {
  need(user, 'users');
  if (!validUsername(body.username)) throw new HttpError(400, 'Username: 3-32 letters, numbers, . _ or -');
  if (!validPassword(body.password)) throw new HttpError(400, 'Password must be at least 8 characters.');
  const role = validRole(body.role);
  const [[exists]] = await db.query('SELECT id FROM kt_panel_users WHERE username = ?', [body.username]);
  if (exists) throw new HttpError(409, 'That username is taken.');
  await db.query('INSERT INTO kt_panel_users (username, pass_hash, role, created, created_by) VALUES (?, ?, ?, ?, ?)',
    [body.username, await hashPassword(body.password), role, now(), user.username]);
  await log(db, user, 'login-add', '', body.username, role);
  return { ok: true };
}

async function ownersLeft(db, exceptId) {
  const [[row]] = await db.query("SELECT COUNT(*) AS n FROM kt_panel_users WHERE role = 'owner' AND disabled = 0 AND id <> ?", [exceptId]);
  return Number(row.n);
}

export async function userUpdate(db, user, id, body) {
  need(user, 'users');
  const [[target]] = await db.query('SELECT * FROM kt_panel_users WHERE id = ?', [Number(id) || 0]);
  if (!target) throw new HttpError(404, 'Login not found.');
  const changes = [];
  if (body.role !== undefined) {
    const role = validRole(body.role);
    if (target.role === 'owner' && role !== 'owner' && (await ownersLeft(db, target.id)) === 0) {
      throw new HttpError(400, 'There must always be at least one owner.');
    }
    await db.query('UPDATE kt_panel_users SET role = ? WHERE id = ?', [role, target.id]);
    changes.push('role ' + role);
  }
  if (body.disabled !== undefined) {
    const off = Boolean(body.disabled);
    if (off && target.id === user.id) throw new HttpError(400, 'You cannot disable your own login.');
    if (off && target.role === 'owner' && (await ownersLeft(db, target.id)) === 0) {
      throw new HttpError(400, 'There must always be at least one owner.');
    }
    await db.query('UPDATE kt_panel_users SET disabled = ? WHERE id = ?', [off ? 1 : 0, target.id]);
    changes.push(off ? 'disabled' : 'enabled');
  }
  if (body.password !== undefined) {
    if (!validPassword(body.password)) throw new HttpError(400, 'Password must be at least 8 characters.');
    await db.query('UPDATE kt_panel_users SET pass_hash = ?, failed = 0, locked_until = 0 WHERE id = ?',
      [await hashPassword(body.password), target.id]);
    changes.push('new password');
  }
  if (changes.length) await log(db, user, 'login-change', '', target.username, changes.join(', '));
  return { ok: true };
}

export async function userRemove(db, user, id) {
  need(user, 'users');
  const [[target]] = await db.query('SELECT * FROM kt_panel_users WHERE id = ?', [Number(id) || 0]);
  if (!target) throw new HttpError(404, 'Login not found.');
  if (target.id === user.id) throw new HttpError(400, 'You cannot remove your own login.');
  if (target.role === 'owner' && (await ownersLeft(db, target.id)) === 0) {
    throw new HttpError(400, 'There must always be at least one owner.');
  }
  await db.query('DELETE FROM kt_panel_users WHERE id = ?', [target.id]);
  await log(db, user, 'login-remove', '', target.username, '');
  return { ok: true };
}
