// Demos: the CS:GO server sends GOTV here while people play (tv_broadcast), piece by piece. Later the game plays it from
// here again (playcast), or it is put together to a .dem file. The pictures are made by CS:GO itself in both cases.
//
// Each recording is one Durable Object with the pieces in its own SQLite. The list (cg_casts) is in the database, written by
// kaytos_demo. The server's address holds a key made for that one recording, so nobody else can send anything.
//
// Pieces come every 3 seconds: "start" once, "full" (everything as it is right now) and "delta" (what changed after it).
// To play, one full and the deltas after it are enough. Only one full a minute is kept: that is where one can jump to.
import { DurableObject } from 'cloudflare:workers';
import { HttpError, now } from './db.js';
import { avatarsFor } from './avatars.js';
import { fixText } from './text.js';

const PART = 1500000;            // a value in SQLite may be 2 MB
const KEEP_FULL = 20;            // every 20th full: one a minute
const RUNNING_S = 40;            // nothing came for so long: the recording is over
const MAX_TOTAL = 3.5e9;         // all recordings together; the oldest go first
const bin = { 'content-type': 'application/octet-stream', 'cache-control': 'public, max-age=3600' };
const j = (data, status = 200) => new Response(JSON.stringify(data), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });

export class Cast extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec('CREATE TABLE IF NOT EXISTS p (n INTEGER, k INTEGER, part INTEGER, tick INTEGER, endtick INTEGER, d BLOB, PRIMARY KEY (n, k, part)) WITHOUT ROWID');
    this.sql.exec('CREATE TABLE IF NOT EXISTS i (k TEXT PRIMARY KEY, v TEXT) WITHOUT ROWID');
    this.info = Object.fromEntries(this.sql.exec('SELECT k, v FROM i').toArray().map((r) => [r.k, r.v]));
  }
  set(k, v) { if (this.info[k] === String(v)) return; this.info[k] = String(v); this.sql.exec('INSERT OR REPLACE INTO i VALUES (?, ?)', k, String(v)); }
  get(n, k) {
    const parts = this.sql.exec('SELECT d FROM p WHERE n = ? AND k = ? ORDER BY part', n, k).toArray().map((r) => new Uint8Array(r.d));
    if (!parts.length) return null;
    const out = new Uint8Array(parts.reduce((a, b) => a + b.length, 0));
    let at = 0;
    for (const b of parts) { out.set(b, at); at += b.length; }
    return out;
  }
  put(n, k, tick, endtick, d) {
    for (let at = 0, part = 0; at < d.length || !part; at += PART, part++) this.sql.exec('INSERT OR REPLACE INTO p VALUES (?, ?, ?, ?, ?, ?)', n, k, part, tick, endtick, d.slice(at, at + PART));
  }
  async key() { return this.info.key || ''; }
  async allow(key) { this.set('key', key); }
  async wipe() { await this.ctx.storage.deleteAll(); this.info = {}; }
  running() { return this.last ? Date.now() - this.last < RUNNING_S * 1000 : Date.now() - Number(this.info.last || 0) < RUNNING_S * 1000; }
  async stats() {
    const [a] = this.sql.exec('SELECT MIN(n) AS a, MAX(n) AS b, COUNT(*) AS c, SUM(LENGTH(d)) AS s, MAX(endtick) AS t1 FROM p WHERE k > 0').toArray();
    const f = this.sql.exec('SELECT n, tick FROM p WHERE k = 1 AND part = 0 ORDER BY n LIMIT 1').toArray()[0];
    const tps = Number(this.info.tps) || 128;
    return { running: this.running(), pieces: a.c, bytes: a.s || 0, first: f ? f.n : 0, tick: f ? f.tick : 0, last: a.b, secs: f ? Math.max(0, Math.round((a.t1 - f.tick) / tps)) : 0, step: Number(this.info.step) || 3 };
  }
  async receive(token, n, kind, q, body) {
    // the map changed while it ran: a new one begins, that belongs to the next recording
    if (this.info.token && this.info.token !== token) return 200;
    const d = new Uint8Array(body);
    this.last = Date.now();
    if (this.last - Number(this.info.last || 0) > 20000) this.set('last', this.last);
    if (kind === 'start') {
      this.set('token', token); this.set('signup', n); this.set('tps', q.tps || 128); this.set('protocol', q.protocol || 4); this.set('map', q.map || ''); this.set('step', q.keyframe_interval || 3);
      this.put(0, 0, Number(q.tick) || 0, 0, d);
      return 200;
    }
    if (!this.info.signup) return 205;
    if (kind === 'full') {
      if (this.fulls === undefined) this.fulls = this.sql.exec('SELECT COUNT(*) AS c FROM p WHERE k = 1').toArray()[0].c;
      if (!this.fulls || n % KEEP_FULL === 0) { this.put(n, 1, Number(q.tick) || 0, 0, d); this.fulls++; }
    } else if (kind === 'delta') this.put(n, 2, Number(q.tick) || 0, Number(q.endtick) || 0, d);
    return 200;
  }
  // what the game asks for first: where to begin
  async sync(want) {
    const s = this.info;
    if (!s.signup) return null;
    const r = this.sql.exec(`SELECT f.n AS n, f.tick AS tick, d.endtick AS endtick FROM p f JOIN p d ON d.n = f.n AND d.k = 2 AND d.part = 0 WHERE f.k = 1 AND f.part = 0 AND f.n <= ? ORDER BY f.n DESC LIMIT 1`, Math.max(0, want || 0)).toArray()[0]
      || this.sql.exec('SELECT f.n AS n, f.tick AS tick, d.endtick AS endtick FROM p f JOIN p d ON d.n = f.n AND d.k = 2 AND d.part = 0 WHERE f.k = 1 AND f.part = 0 ORDER BY f.n LIMIT 1').toArray()[0];
    if (!r) return null;
    return { tick: r.tick, endtick: r.endtick, rtdelay: 30, rcvage: 1, fragment: r.n, signup_fragment: Number(s.signup), tps: Number(s.tps), keyframe_interval: Number(s.step), map: s.map, protocol: Number(s.protocol) };
  }
  async piece(n, kind) {
    if (kind === 'start') return String(n) === this.info.signup ? this.get(0, 0) : null;
    return this.get(n, kind === 'full' ? 1 : 2);
  }
  // for the .dem: everything in order, a few pieces at a time
  async bundle(from) {
    if (from < 0) return { start: this.get(0, 0), info: { ...this.info, key: undefined } };
    const list = this.sql.exec('SELECT DISTINCT n FROM p WHERE k = 2 AND n >= ? ORDER BY n LIMIT 10', from).toArray().map((r) => r.n);
    const first = this.sql.exec('SELECT MIN(n) AS n FROM p WHERE k = 1').toArray()[0].n;
    return { next: list.length ? list[list.length - 1] + 1 : -1, data: list.filter((n) => n >= first).flatMap((n) => (n === first ? [this.get(n, 1), this.get(n, 2)] : [this.get(n, 2)])) };
  }
}

const stub = (env, id) => env.CASTS.get(env.CASTS.idFromName('c' + id));

// /api/csgo/cast/... : from the game server and to the game. Works without the database, except for the first piece.
export async function handle(request, env, path, connectDb) {
  if (!env.CASTS) return j({ error: 'Demos live on kaytos.xyz.' }, 404);
  const url = new URL(request.url), q = Object.fromEntries(url.searchParams);
  const f = path.split('/').filter(Boolean).slice(3);      // after api/csgo/cast
  if (request.method === 'POST' && f[0] === 'in' && /^\d{6,10}$/.test(f[1] || '') && /^[a-f0-9]{24,40}$/.test(f[2] || '') && f[3] && /^\d{1,7}$/.test(f[4] || '') && ['start', 'full', 'delta'].includes(f[5])) {
    const s = stub(env, f[1]);
    let key = await s.key();
    if (!key) {
      const db = await connectDb();
      try {
        const [[row]] = await db.query('SELECT ckey FROM cg_casts WHERE id = ? AND ended = 0', [f[1]]);
        if (!row || row.ckey !== f[2]) return j({ error: 'Not allowed.' }, 403);
      } finally { db.end().catch(() => {}); }
      key = f[2];
      await s.allow(key);
    }
    if (key !== f[2]) return j({ error: 'Not allowed.' }, 403);
    if (Number(request.headers.get('content-length')) > 12e6) return j({ error: 'Too large.' }, 413);
    return new Response(null, { status: await s.receive(f[3], Number(f[4]), f[5], q, await request.arrayBuffer()) });
  }
  if (request.method !== 'GET' || !/^\d{6,10}$/.test(f[0] || '')) return j({ error: 'Not found.' }, 404);
  const s = stub(env, f[0]);
  // never while it still runs: somebody could tell a player where the hiders are
  if ((await s.stats()).running) return j({ error: 'This one is still being played. It opens a moment after the end.' }, 404);
  if (f[1] === 'sync') { const r = await s.sync(Number(q.fragment) || 0); return r ? j(r) : j({ error: 'Not found.' }, 404); }
  if (f[1] === 'dem') return dem(s, f[0]);
  if (/^\d{1,7}$/.test(f[1] || '') && ['start', 'full', 'delta'].includes(f[2])) {
    const d = await s.piece(Number(f[1]), f[2]);
    return d ? new Response(d, { headers: bin }) : new Response(null, { status: 404 });
  }
  return j({ error: 'Not found.' }, 404);
}

// A .dem file is the same pieces, a little different: every packet has 160 bytes for the view and the packet number before it
// (they are empty in GOTV demos), the tables of the start have their length in front, and the ticks count from 0.
function frames(d, tick0, seq) {
  const v = new DataView(d.buffer, d.byteOffset, d.length), out = [];
  let q = 0;
  while (q + 6 <= d.length) {
    const c = d[q], tick = v.getInt32(q + 1, true), head = new Uint8Array(c === 1 || c === 2 ? 170 : 10), h = new DataView(head.buffer);
    head[0] = c; h.setInt32(1, Math.max(0, tick - tick0), true);
    let len, at = q + 6;
    if (c === 1 || c === 2) {
      len = v.getInt32(at, true); at += 4;
      seq.n++; h.setInt32(158, seq.n, true); h.setInt32(162, seq.n, true); h.setInt32(166, len, true);
    } else if (c === 6) { len = tables(d, at) - at; h.setInt32(6, len, true); } else break;
    if (len < 0 || at + len > d.length) break;
    out.push(head, d.subarray(at, at + len));
    q = at + len;
  }
  const all = new Uint8Array(out.reduce((a, b) => a + b.length, 0));
  let p = 0;
  for (const b of out) { all.set(b, p); p += b.length; }
  return all;
}
// where the class tables end: the send tables up to the one marked as the end, then the list of classes
function tables(d, p) {
  const num = () => { let r = 0, m = 1, b; do { b = d[p++]; r += (b & 127) * m; m *= 128; } while (b & 128); return r; };
  while (p < d.length) {
    const type = num(), size = num();
    if (type !== 9) return d.length + 1;
    const end = d[p] === 8 && d[p + 1] === 1;
    p += size;
    if (end) break;
  }
  const n = d[p] | d[p + 1] << 8;
  p += 2;
  for (let i = 0; i < n * 2; i++) { if (i % 2 === 0) p += 2; while (d[p]) p++; p++; }
  return p;
}
async function dem(s, id) {
  const { start, info } = await s.bundle(-1), st = await s.stats(), seq = { n: 0 };
  if (!start || !st.secs) return j({ error: 'Not found.' }, 404);
  const sign = frames(start, 0, seq), head = new Uint8Array(1072), v = new DataView(head.buffer), t = new TextEncoder();
  const text = (at, x) => head.set(t.encode(x).slice(0, 259), at);
  const ticks = st.secs * (Number(info.tps) || 128);
  text(0, 'HL2DEMO'); v.setInt32(8, 4, true); v.setInt32(12, 13881, true);
  text(16, 'KAYTOS'); text(276, 'GOTV Demo'); text(536, info.map || ''); text(796, 'csgo');
  v.setFloat32(1056, st.secs, true); v.setInt32(1060, ticks, true); v.setInt32(1064, Math.round(ticks / 2), true); v.setInt32(1068, sign.length, true);
  let from = -2;
  const body = new ReadableStream({
    async pull(c) {
      if (from === -2) { c.enqueue(head); c.enqueue(sign); c.enqueue(new Uint8Array([3, 0, 0, 0, 0, 0])); from = 0; return; }
      const b = await s.bundle(from);
      for (const d of b.data) c.enqueue(frames(d, st.tick, seq));
      from = b.next;
      if (from < 0) { const e = new Uint8Array(6); e[0] = 7; new DataView(e.buffer).setInt32(1, ticks, true); c.enqueue(e); c.close(); }
    }
  });
  return new Response(body, { headers: { ...bin, 'cache-control': 'no-store', 'content-disposition': `attachment; filename="kaytos_${id}_${(info.map || 'map').replace(/[^a-z0-9_-]/gi, '')}.dem"` } });
}

export async function ensure(db) {
  await db.query(`CREATE TABLE IF NOT EXISTS cg_casts (id INT UNSIGNED NOT NULL PRIMARY KEY, ckey VARCHAR(40) NOT NULL, map VARCHAR(64) NOT NULL DEFAULT '',
    kind TINYINT NOT NULL DEFAULT 0, ended INT UNSIGNED NOT NULL DEFAULT 0, result VARCHAR(64) NOT NULL DEFAULT '', players TEXT NOT NULL,
    bytes BIGINT UNSIGNED NOT NULL DEFAULT 0, secs INT UNSIGNED NOT NULL DEFAULT 0, step FLOAT NOT NULL DEFAULT 3, firstn INT UNSIGNED NOT NULL DEFAULT 0, checked TINYINT NOT NULL DEFAULT 0) DEFAULT CHARSET=utf8mb4`);
}

// The list for the page. Also tidies up: looks once at what arrived of a finished recording, and removes the oldest when it is too much.
export async function list(db, env) {
  await ensure(db);
  const [rows] = await db.query('SELECT * FROM cg_casts ORDER BY id DESC LIMIT 400');
  if (env.CASTS) {
    let look = 0;
    for (const r of rows) {
      if (r.checked >= 2 || look >= 8) continue;
      look++;
      const s = await stub(env, r.id).stats();
      if (s.running || (!r.ended && now() - r.id < 120)) { r.live = true; continue; }
      if (s.secs < 20) {                    // nothing worth keeping
        if (now() - r.id < 300) continue;
        await stub(env, r.id).wipe(); await db.query('DELETE FROM cg_casts WHERE id = ?', [r.id]); r.gone = true; continue;
      }
      Object.assign(r, { bytes: s.bytes, secs: s.secs, step: s.step, firstn: s.first, checked: 2 });
      await db.query('UPDATE cg_casts SET bytes = ?, secs = ?, step = ?, firstn = ?, checked = 2, ended = IF(ended = 0, id + ?, ended) WHERE id = ?', [s.bytes, s.secs, s.step, s.first, s.secs, r.id]);
    }
    let total = 0;
    for (const r of rows) {
      total += Number(r.bytes);
      if (total > MAX_TOTAL && r.checked && !r.gone) { await stub(env, r.id).wipe(); await db.query('DELETE FROM cg_casts WHERE id = ?', [r.id]); r.gone = true; }
    }
  }
  const show = rows.filter((r) => !r.gone && (r.checked || r.live)).slice(0, 100);
  // steam|name, one per line
  const people = (t) => String(t || '').split('\n').filter(Boolean).map((l) => { const i = l.indexOf('|'); return { id: l.slice(0, i), name: fixText(l.slice(i + 1)) || 'Player' }; });
  const pics = await avatarsFor(db, [...new Set(show.flatMap((r) => people(r.players).map((p) => p.id)))].slice(0, 200), 6);
  return {
    demos: show.map((r) => ({
      id: String(r.id), map: r.map, started: new Date(r.id * 1000).toISOString(), kind: r.kind ? 'mix' : 'play', result: r.result, live: Boolean(r.live),
      secs: Number(r.secs), mb: Math.round(Number(r.bytes) / 1e5) / 10, step: Number(r.step) || 3, first: Number(r.firstn),
      players: people(r.players).map((p) => ({ ...p, avatar: pics.get(p.id) || null }))
    }))
  };
}
