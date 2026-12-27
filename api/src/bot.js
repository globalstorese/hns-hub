// The Watch page: the learning HNS bot on the CS:GO server, live (kaytos_bot.smx writes cg_bot_feed).
// The server only sends while row 0 says that somebody is watching.
import { now } from './db.js';
import { fixText } from './text.js';

const STALE = 8;
let made = false, told = 0;
const nums = (s) => String(s || '').split(';').filter(Boolean).map((x) => x.split(',').map(Number)).filter((v) => v.length === 7 && v.every(Number.isFinite));

export async function live(db) {
  if (!made) {
    await db.query(`CREATE TABLE IF NOT EXISTS cg_bot_feed (id TINYINT UNSIGNED NOT NULL PRIMARY KEY, updated INT UNSIGNED NOT NULL DEFAULT 0,
      map VARCHAR(64) NOT NULL DEFAULT '', data MEDIUMTEXT NOT NULL) DEFAULT CHARSET=utf8mb4`).catch(() => {});
    made = true;
  }
  const t = now();
  if (t - told >= 5) {
    told = t;
    await db.query("REPLACE INTO cg_bot_feed (id, updated, map, data) VALUES (0, UNIX_TIMESTAMP(), '', '')");
  }
  const [rows] = await db.query('SELECT id, map, data, UNIX_TIMESTAMP() - updated AS age FROM cg_bot_feed WHERE id > 0 ORDER BY id');
  const first = rows.find((r) => Number(r.id) === 1);
  if (!first || Number(first.age) > STALE) return { online: false, players: [] };
  const head = String(first.data).split('\n')[0], h = head.split('|').map(Number);
  const players = [], seen = new Set();
  for (const r of rows) {
    const [top, line] = String(r.data).split('\n');
    // the server writes the rows one after another: some may still be the previous ones (half a second older). Only what
    // is really old, or from another map, is left over from an earlier time
    if (!line || !top.startsWith('b1|') || r.map !== first.map || Math.abs(Number(top.split('|')[1]) - h[1]) > 3000 || seen.has(line.split('|')[1])) continue;
    seen.add(line.split('|')[1]);
    const f = line.split('|');
    if (f[0] !== 'P' || f.length < 12) continue;
    players.push({
      uid: Number(f[1]), name: fixText(f[2]) || 'Player', side: Number(f[3]), alive: f[4] === '1', bot: f[5] === '1',
      way: Number(f[6]) < 0 ? null : { type: Number(f[6]), speed: Number(f[7]), tries: Number(f[8]), made: Number(f[9]), to: f[10].split(',').map(Number) },
      s: nums(f[11])
    });
  }
  return {
    online: true, map: first.map, serverMs: h[1], mode: ['practice', 'self', 'players'][h[2]] || 'practice',
    stats: { ways: h[3], tried: h[4], mastered: h[5], learned: h[6], seen: h[7], tries: h[8], made: h[9], caught: h[10] }, players
  };
}
