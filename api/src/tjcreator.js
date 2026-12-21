// Trick creator on the website: players fly around the Trick Jump map, click triggers to build a
// route, name and tier it, and save it. A TAdmin's trick is stored exactly like trickjump.amxx stores
// the ones made in game and the game loads it within a few seconds (tj_commands "trick_add").
// Anyone else's becomes a request (tj_trick_requests) that a TAdmin accepts or denies.
//
// The trigger shapes come from the game server itself: trickjump.amxx 5.20 writes them to
// tj_trig_web (rows of one version) and tj_trig_web_meta (which version is complete) after a map loads.
import { HttpError, now } from './db.js';
import { fixText } from './text.js';

const ZONE_BASE = 256;     // trigger ids of the k-th map in a hub are k * 256 + id
const MAX_ROUTE = 32;
const MAX_TIERS = 9;
const OWNER = '0:18819991';  // the KAYTOS owner can always make tricks

const sidKey = (s) => String(s || '').replace(/^STEAM_\d:/i, '');

export async function isTrickAdmin(db, me) {
  if (sidKey(me.steamid) === OWNER) return true;
  const [rows] = await db.query('SELECT steamid FROM tj_admins').catch(() => [[]]);
  return rows.some((r) => sidKey(r.steamid) === sidKey(me.steamid));
}

let cache = null;   // { ver, data }
async function triggers(db) {
  const [[meta]] = await db.query('SELECT ver, chunks, map, updated FROM tj_trig_web_meta WHERE id = 1').catch(() => [[null]]);
  if (!meta || !meta.ver) return null;
  if (cache && cache.ver === Number(meta.ver)) return cache.data;
  const [rows] = await db.query('SELECT chunk, data FROM tj_trig_web WHERE ver = ? ORDER BY chunk', [meta.ver]);
  if (rows.length !== Number(meta.chunks)) return cache ? cache.data : null;   // still being written
  const zones = [];
  const byId = new Map();
  const get = (id) => {
    if (!byId.has(id)) byId.set(id, { id, kind: 0, name: '', faces: [], boxes: [] });
    return byId.get(id);
  };
  for (const r of rows) {
    for (const line of String(r.data).split('\n')) {
      const f = line.split(' ');
      if (f[0] === 'Z' && f.length >= 5) zones.push({ name: f[1], off: [Number(f[2]), Number(f[3]), Number(f[4])] });
      else if (f[0] === 'T' && f.length >= 3) {
        const t = get(Number(f[1]));
        t.kind = Number(f[2]);
        t.name = fixText(f.slice(3).join(' '));
      } else if (f[0] === 'F' && f.length >= 3) {
        const n = Number(f[2]);
        const v = f.slice(3, 3 + n * 3).map(Number);
        if (v.length === n * 3 && v.every(Number.isFinite)) get(Number(f[1])).faces.push(v);
      } else if (f[0] === 'B' && f.length >= 8) {
        const v = f.slice(2, 8).map(Number);
        if (v.every(Number.isFinite)) get(Number(f[1])).boxes.push(v);
      }
    }
  }
  const hub = zones.length > 1;
  const list = [...byId.values()].filter((t) => t.name && (t.faces.length || t.boxes.length)).map((t) => ({
    ...t,
    zone: hub ? Math.floor(t.id / ZONE_BASE) : 0
  }));
  const data = { map: meta.map, updated: Number(meta.updated), hub, zones, triggers: list };
  cache = { ver: Number(meta.ver), data };
  return data;
}

// What the creator page needs to start: anyone signed in can make a trick; TAdmins' tricks go
// straight into the game, everyone else's become requests that TAdmins accept or deny
export async function info(db, me) {
  await ensureRequests(db);
  const admin = await isTrickAdmin(db, me);
  const [[meta]] = await db.query('SELECT map, updated FROM tj_trig_web_meta WHERE id = 1').catch(() => [[null]]);
  let pending = 0;
  if (admin) {
    const [[c]] = await db.query("SELECT COUNT(*) AS n FROM tj_trick_requests WHERE status = 'pending'");
    pending = Number(c.n);
  }
  return { admin, map: meta ? meta.map : null, ready: !!meta, pending };
}

export async function triggerShapes(db, me) {
  void me;   // any signed-in player
  const data = await triggers(db);
  if (!data) throw new HttpError(503, 'The Trick Jump server has not sent its triggers yet. Try again in a minute.');
  return data;
}

function cleanName(s) {
  return String(s || '').replace(/[\u0000-\u001f\u007f%'"\\|;,]/g, '').replace(/\s+/g, ' ').trim();
}

// Checks a trick (name, tier, route, start) against the server's triggers; returns what to store
async function checkTrick(db, body) {
  const data = await triggers(db);
  if (!data) throw new HttpError(503, 'The Trick Jump server has not sent its triggers yet.');
  const name = cleanName(body && body.name);
  if (!name) throw new HttpError(400, 'Give the trick a name.');
  if (name.length > 31) throw new HttpError(400, 'The name can be at most 31 characters.');
  const tier = Number(body && body.tier);
  if (!Number.isInteger(tier) || tier < 1 || tier > MAX_TIERS) throw new HttpError(400, `Pick a tier from 1 to ${MAX_TIERS}.`);
  const route = Array.isArray(body && body.route) ? body.route.map(Number) : [];
  if (route.length < 2) throw new HttpError(400, 'A trick needs at least two triggers.');
  if (route.length > MAX_ROUTE) throw new HttpError(400, `A trick can have at most ${MAX_ROUTE} triggers.`);
  const byId = new Map(data.triggers.map((t) => [t.id, t]));
  for (let i = 0; i < route.length; i++) {
    if (!byId.has(route[i])) throw new HttpError(400, 'One of the triggers is not on the server any more. Reload the page.');
    if (i && route[i] === route[i - 1]) throw new HttpError(400, 'The same trigger twice in a row does not count as a step.');
  }
  const zone = byId.get(route[0]).zone;
  if (route.some((id) => byId.get(id).zone !== zone)) throw new HttpError(400, 'A trick has to stay on one map.');
  const z = data.zones[zone] || { name: data.map, off: [0, 0, 0] };
  const start = Array.isArray(body.start) && body.start.length === 4 && body.start.every((n) => Number.isFinite(Number(n)))
    ? body.start.map(Number) : null;
  if (!start) throw new HttpError(400, 'Missing start position.');
  const [[dupe]] = await db.query('SELECT id FROM tj_tricks WHERE map = ? AND deleted = 0 AND LOWER(name) = LOWER(?)', [z.name, name]);
  if (dupe) throw new HttpError(409, 'There is already a trick with that name on this map.');
  const base = data.hub ? zone * ZONE_BASE : 0;
  return { name, tier, route, start, zone: z, local: route.map((id) => id - base), names: route.map((id) => byId.get(id).name).join(' > ') };
}

const who = (me) => String(me.name || 'Player').replace(/[\u0000-\u001f\u007f]/g, ' ').slice(0, 32);

// Stores a checked trick like trickjump.amxx does and tells the game to load it
async function addTrick(db, t, creator, by) {
  const [res] = await db.query(
    `INSERT INTO tj_tricks (map, name, tier, route, route_names, start_x, start_y, start_z, start_yaw, creator_steamid, creator_name, created_at, deleted)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
    [t.zone.name, t.name, t.tier, t.local.join(','), t.names, t.start[0] - t.zone.off[0], t.start[1] - t.zone.off[1], t.start[2] - t.zone.off[2], t.start[3],
      creator.steamid, creator.name, now()]
  );
  await db.query("INSERT INTO tj_commands (action, arg, admin, created, status) VALUES ('trick_add', ?, ?, ?, 'pending')",
    [String(res.insertId), `${by} (website)`, now()]);
  return res.insertId;
}

let reqReady = false;
async function ensureRequests(db) {
  if (reqReady) return;
  await db.query(`CREATE TABLE IF NOT EXISTS tj_trick_requests (id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    map VARCHAR(64) NOT NULL DEFAULT '', name VARCHAR(64) NOT NULL DEFAULT '', tier TINYINT NOT NULL DEFAULT 1,
    route VARCHAR(512) NOT NULL DEFAULT '', route_names VARCHAR(1024) NOT NULL DEFAULT '', start VARCHAR(80) NOT NULL DEFAULT '',
    steamid VARCHAR(32) NOT NULL DEFAULT '', by_name VARCHAR(64) NOT NULL DEFAULT '', created INT UNSIGNED NOT NULL DEFAULT 0,
    status VARCHAR(12) NOT NULL DEFAULT 'pending', decided_by VARCHAR(64) NOT NULL DEFAULT '', decided_at INT UNSIGNED NOT NULL DEFAULT 0,
    reason VARCHAR(200) NOT NULL DEFAULT '', trick_id INT UNSIGNED NOT NULL DEFAULT 0,
    KEY idx_status (status), KEY idx_steam (steamid)) DEFAULT CHARSET=utf8mb4`);
  reqReady = true;
}

// Save: a TAdmin's trick goes into the game now; anyone else's becomes a request
export async function saveTrick(db, me, body) {
  await ensureRequests(db);
  const admin = await isTrickAdmin(db, me);
  const t = await checkTrick(db, body);
  if (admin) {
    const [[recent]] = await db.query('SELECT COUNT(*) AS n FROM tj_tricks WHERE creator_steamid = ? AND created_at > ?', [me.steamid, now() - 60]);
    if (Number(recent.n) >= 6) throw new HttpError(429, 'That is a lot of tricks in a minute. Wait a moment.');
    const id = await addTrick(db, t, { steamid: me.steamid, name: who(me) }, who(me));
    return { ok: true, id, name: t.name, tier: t.tier, map: t.zone.name, route: t.names };
  }
  const [[mine]] = await db.query("SELECT COUNT(*) AS waiting, SUM(created > ?) AS recent FROM tj_trick_requests WHERE steamid = ? AND status = 'pending'", [now() - 60, me.steamid]);
  if (Number(mine.waiting) >= 5) throw new HttpError(429, 'You have 5 requests waiting already. Wait until an admin has looked at them.');
  if (Number(mine.recent) >= 2) throw new HttpError(429, 'Slow down a little: wait a minute before sending another.');
  const [[same]] = await db.query("SELECT id FROM tj_trick_requests WHERE status = 'pending' AND map = ? AND LOWER(name) = LOWER(?)", [t.zone.name, t.name]);
  if (same) throw new HttpError(409, 'Someone has already asked for a trick with that name on this map.');
  const [res] = await db.query(
    'INSERT INTO tj_trick_requests (map, name, tier, route, route_names, start, steamid, by_name, created) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [t.zone.name, t.name, t.tier, t.route.join(','), t.names, t.start.join(','), me.steamid, who(me), now()]
  );
  return { ok: true, requested: true, id: res.insertId, name: t.name, tier: t.tier, map: t.zone.name, route: t.names };
}

function shapeRequest(r) {
  return {
    id: r.id, map: r.map, name: r.name, tier: r.tier,
    route: String(r.route).split(',').filter(Boolean).map(Number), routeNames: r.route_names,
    start: String(r.start).split(',').map(Number), by: r.by_name, steamid: r.steamid, created: r.created,
    status: r.status, decidedBy: r.decided_by || null, decidedAt: r.decided_at || null, reason: r.reason || null, trickId: r.trick_id || null
  };
}

// TAdmins: the waiting requests and the last decisions. Everyone else: their own requests.
export async function requests(db, me) {
  await ensureRequests(db);
  const admin = await isTrickAdmin(db, me);
  if (admin) {
    const [pending] = await db.query("SELECT * FROM tj_trick_requests WHERE status = 'pending' ORDER BY created");
    const [done] = await db.query("SELECT * FROM tj_trick_requests WHERE status <> 'pending' ORDER BY decided_at DESC LIMIT 15");
    return { admin: true, pending: pending.map(shapeRequest), decided: done.map(shapeRequest) };
  }
  const [mine] = await db.query('SELECT * FROM tj_trick_requests WHERE steamid = ? ORDER BY created DESC LIMIT 20', [me.steamid]);
  return { admin: false, mine: mine.map(shapeRequest) };
}

// TAdmins: accept (with any name, tier or route changes they made while looking at it) or deny
export async function decide(db, me, id, action, body) {
  await ensureRequests(db);
  if (!(await isTrickAdmin(db, me))) throw new HttpError(403, 'Only Trick Jump TAdmins can accept or deny tricks.');
  const [[r]] = await db.query('SELECT * FROM tj_trick_requests WHERE id = ?', [Number(id)]);
  if (!r) throw new HttpError(404, 'That request is gone.');
  if (r.status !== 'pending') throw new HttpError(409, `That request was already ${r.status} by ${r.decided_by || 'someone'}.`);
  if (action === 'deny') {
    const reason = String((body && body.reason) || '').replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, 200);
    await db.query("UPDATE tj_trick_requests SET status = 'denied', decided_by = ?, decided_at = ?, reason = ? WHERE id = ? AND status = 'pending'",
      [who(me), now(), reason, r.id]);
    return { ok: true, status: 'denied' };
  }
  const req = shapeRequest(r);
  const t = await checkTrick(db, {
    name: body && body.name != null ? body.name : req.name,
    tier: body && body.tier != null ? body.tier : req.tier,
    route: body && Array.isArray(body.route) ? body.route : req.route,
    start: body && Array.isArray(body.start) ? body.start : req.start
  });
  // the trick is credited to the player who made it
  const trickId = await addTrick(db, t, { steamid: r.steamid, name: r.by_name }, who(me));
  await db.query("UPDATE tj_trick_requests SET status = 'accepted', decided_by = ?, decided_at = ?, trick_id = ?, name = ?, tier = ? WHERE id = ?",
    [who(me), now(), trickId, t.name, t.tier, r.id]);
  return { ok: true, status: 'accepted', id: trickId, name: t.name, tier: t.tier, map: t.zone.name };
}

// Has the game picked it up yet?
export async function trickStatus(db, me, id) {
  void me;
  const [[c]] = await db.query("SELECT status, result FROM tj_commands WHERE action = 'trick_add' AND arg = ? ORDER BY id DESC LIMIT 1", [String(Number(id))]);
  return c ? { status: c.status, result: c.result } : { status: 'unknown' };
}
