// Trick creator on the website: TAdmins fly around the Trick Jump map, click triggers to build a
// route, name and tier it, and save it. The trick is stored exactly like trickjump.amxx stores the
// ones made in game, and the game loads it within a few seconds (tj_commands "trick_add").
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

async function requireAdmin(db, me) {
  if (!(await isTrickAdmin(db, me))) throw new HttpError(403, 'Only Trick Jump TAdmins can make tricks.');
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

// What the creator page needs to start: may this player make tricks, and which map
export async function info(db, me) {
  const admin = await isTrickAdmin(db, me);
  const [[meta]] = await db.query('SELECT map, updated FROM tj_trig_web_meta WHERE id = 1').catch(() => [[null]]);
  return { admin, map: meta ? meta.map : null, ready: !!meta };
}

export async function triggerShapes(db, me) {
  await requireAdmin(db, me);
  const data = await triggers(db);
  if (!data) throw new HttpError(503, 'The Trick Jump server has not sent its triggers yet. Try again in a minute.');
  return data;
}

function cleanName(s) {
  return String(s || '').replace(/[\u0000-\u001f\u007f%'"\\|;,]/g, '').replace(/\s+/g, ' ').trim();
}

export async function saveTrick(db, me, body) {
  await requireAdmin(db, me);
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
  const base = data.hub ? zone * ZONE_BASE : 0;
  const start = Array.isArray(body.start) && body.start.length === 4 && body.start.every((n) => Number.isFinite(Number(n)))
    ? body.start.map(Number) : null;
  if (!start) throw new HttpError(400, 'Missing start position.');

  const [[dupe]] = await db.query('SELECT id FROM tj_tricks WHERE map = ? AND deleted = 0 AND LOWER(name) = LOWER(?)', [z.name, name]);
  if (dupe) throw new HttpError(409, 'There is already a trick with that name on this map.');
  const [[recent]] = await db.query('SELECT COUNT(*) AS n FROM tj_tricks WHERE creator_steamid = ? AND created_at > ?', [me.steamid, now() - 60]);
  if (Number(recent.n) >= 6) throw new HttpError(429, 'That is a lot of tricks in a minute. Wait a moment.');

  const local = route.map((id) => id - base);
  const names = route.map((id) => byId.get(id).name).join(' > ');
  const who = String(me.name || 'Player').replace(/[\u0000-\u001f\u007f]/g, ' ').slice(0, 32);
  const [res] = await db.query(
    `INSERT INTO tj_tricks (map, name, tier, route, route_names, start_x, start_y, start_z, start_yaw, creator_steamid, creator_name, created_at, deleted)
     VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
    [z.name, name, tier, local.join(','), names, start[0] - z.off[0], start[1] - z.off[1], start[2] - z.off[2], start[3], me.steamid, who, now()]
  );
  await db.query("INSERT INTO tj_commands (action, arg, admin, created, status) VALUES ('trick_add', ?, ?, ?, 'pending')",
    [String(res.insertId), `${who} (website)`, now()]);
  return { ok: true, id: res.insertId, name, tier, map: z.name, route: names };
}

// Has the game picked it up yet?
export async function trickStatus(db, me, id) {
  await requireAdmin(db, me);
  const [[c]] = await db.query("SELECT status, result FROM tj_commands WHERE action = 'trick_add' AND arg = ? ORDER BY id DESC LIMIT 1", [String(Number(id))]);
  return c ? { status: c.status, result: c.result } : { status: 'unknown' };
}
