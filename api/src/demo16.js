// CS 1.6 demos: a small rented server (web/files/kaytos_hltv.py) joins our 1.6 servers with HLTV while people play and sends
// what it recorded here, packed (gzip) and in parts. Each demo is one Durable Object, one more ("index") keeps the list.
// Only the recorder may send: it has a random 256 bit key, here is just its fingerprint.
import { DurableObject } from 'cloudflare:workers';

const KEY_HASH = '4f5b9b5300b38a7c467e4dd45d9f5d19b18d390417bfec21b099b3b3d20631c4';
const PART = 1500000, MAX_PARTS = 200, MAX_TOTAL = 1.0e9;      // all 1.6 demos together; the oldest go first
const j = (data, status = 200) => new Response(JSON.stringify(data), { status, headers: { 'content-type': 'application/json', 'cache-control': 'no-store' } });
const text = (v, n) => String(v == null ? '' : v).replace(/[\u0000-\u001f]/g, ' ').trim().slice(0, n);
const num = (v, max) => Math.max(0, Math.min(max, Math.floor(Number(v) || 0)));

export class Demo16 extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec('CREATE TABLE IF NOT EXISTS p (n INTEGER PRIMARY KEY, d BLOB)');
    this.sql.exec('CREATE TABLE IF NOT EXISTS l (id TEXT PRIMARY KEY, at INTEGER, size INTEGER, v TEXT)');
  }
  // one demo
  async put(n, d) { this.sql.exec('INSERT OR REPLACE INTO p VALUES (?, ?)', n, d); }
  async count() { return this.sql.exec('SELECT COUNT(*) AS c, COALESCE(SUM(LENGTH(d)), 0) AS s FROM p').toArray()[0]; }
  async part(n) { const r = this.sql.exec('SELECT d FROM p WHERE n = ?', n).toArray()[0]; return r ? r.d : null; }
  async wipe() { await this.ctx.storage.deleteAll(); }
  // the list
  async add(id, at, size, v) {
    this.sql.exec('INSERT OR REPLACE INTO l VALUES (?, ?, ?, ?)', id, at, size, JSON.stringify(v));
    const gone = []; let total = 0;
    for (const r of this.sql.exec("SELECT id, size FROM l WHERE id <> 'beat' ORDER BY at DESC").toArray()) { total += r.size; if (total > MAX_TOTAL) { gone.push(r.id); this.sql.exec('DELETE FROM l WHERE id = ?', r.id); } }
    return gone;
  }
  async one(id) { const r = this.sql.exec('SELECT v FROM l WHERE id = ?', id).toArray()[0]; return r ? JSON.parse(r.v) : null; }
  async list() { return this.sql.exec("SELECT id, at, size, v FROM l WHERE id <> 'beat' ORDER BY at DESC LIMIT 100").toArray().map((r) => ({ id: r.id, at: r.at, size: r.size, ...JSON.parse(r.v) })); }
}

const box = (env, id) => env.DEMOS16.get(env.DEMOS16.idFromName(id));
async function allowed(request) {
  const k = (request.headers.get('authorization') || '').replace(/^Bearer /, '');
  if (k.length < 40) return false;
  const h = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(k)));
  return [...h].map((b) => b.toString(16).padStart(2, '0')).join('') === KEY_HASH;
}

// /api/demo16[/ID/dem | /ID/part/N | /ID/end | /beat]
export async function handle(request, env, path) {
  const [a, b, c] = path.replace(/^\/api\/demo16\/?/, '').split('/'), m = request.method;
  if (!a && m === 'GET') {
    const [list, beat] = await Promise.all([box(env, 'index').list(), box(env, 'index').one('beat')]);
    return j({ on: Boolean(beat && Date.now() / 1000 - beat.at < 300), recording: beat && Date.now() / 1000 - beat.at < 300 ? beat.recording || [] : [],
      demos: list.map((d) => ({ id: d.id, server: d.server, map: d.map, started: new Date(d.at * 1000).toISOString(), secs: d.secs, mb: Math.round(d.raw / 1e5) / 10, players: d.players })) });
  }
  if (/^\d{10,16}$/.test(a) && b === 'dem' && m === 'GET') {
    const d = await box(env, 'index').one(a);
    if (!d) return j({ error: 'This demo is gone.' }, 404);
    const o = box(env, a); let n = 0;
    const body = new ReadableStream({ async pull(ctl) { const x = n < d.parts ? await o.part(n++) : null; if (x) ctl.enqueue(new Uint8Array(x)); else ctl.close(); } });
    return new Response(body, { encodeBody: 'manual', headers: { 'content-type': 'application/octet-stream', 'content-encoding': 'gzip', 'cache-control': 'no-store, no-transform', 'content-disposition': `attachment; filename="${d.file}"` } });
  }
  if (!(await allowed(request))) return j({ error: 'Not found.' }, 404);
  if (a === 'beat') {
    if (m === 'GET') return j(await box(env, 'index').one('beat') || {});
    const d = JSON.parse((await request.text()).slice(0, 60000));
    await box(env, 'index').add('beat', 0, 0, { ...d, at: Math.floor(Date.now() / 1000), recording: Array.isArray(d.recording) ? d.recording.map((x) => text(x, 40)).slice(0, 9) : [] });
    return j({ ok: true });
  }
  if (!/^\d{10,16}$/.test(a)) return j({ error: 'Not found.' }, 404);
  if (b === 'part' && m === 'PUT' && /^\d+$/.test(c) && Number(c) < MAX_PARTS) {
    const d = await request.arrayBuffer();
    if (!d.byteLength || d.byteLength > PART) return j({ error: 'Wrong size.' }, 413);
    await box(env, a).put(Number(c), d);
    return j({ ok: true });
  }
  if (b === 'end' && m === 'POST') {
    const d = JSON.parse((await request.text()).slice(0, 20000)), have = await box(env, a).count(), parts = num(d.parts, MAX_PARTS);
    if (!parts || have.c !== parts || have.s !== num(d.size, 4e9)) return j({ error: `Parts are missing: ${have.c} of ${parts}, ${have.s} bytes.` }, 409);
    const map = text(d.map, 40).replace(/[^\w.-]/g, '') || 'map';
    const gone = await box(env, 'index').add(a, num(d.start, 4e9), have.s, { server: text(d.server, 40), map, secs: num(d.secs, 1e6), raw: num(d.raw, 4e9), parts, file: text(d.file, 60).replace(/[^\w.-]/g, '') || `${a}.dem`,
      players: (Array.isArray(d.players) ? d.players : []).map((x) => text(x, 32)).filter(Boolean).slice(0, 32) });
    for (const g of gone) await box(env, g).wipe();
    return j({ ok: true, removed: gone.length });
  }
  return j({ error: 'Not found.' }, 404);
}
