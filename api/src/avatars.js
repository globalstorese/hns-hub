// Steam profile pictures.
// Uses Steam's public profile feed (steamcommunity.com/profiles/<id>?xml=1),
// which needs no API key. Each picture link is kept in kt_avatars and
// refreshed every few days, so Steam is only asked about new or stale players.
import { now } from './db.js';

const FRESH = 3 * 24 * 3600;      // re-check a known picture after 3 days
const RETRY_EMPTY = 24 * 3600;    // re-check a profile without a picture after 1 day
const FETCH_TIMEOUT = 2500;       // ms per Steam request
const ALLOWED = /^https:\/\/(([a-z0-9-]+\.)*steamstatic\.com|steamcdn-a\.akamaihd\.net)\/[\w./-]+\.(jpg|jpeg|png)$/i;

// STEAM_0:Y:Z -> SteamID64. Returns null for bots, LAN ids and anything else.
export function toSteam64(steamid) {
  const m = /^STEAM_[0-5]:([01]):(\d{1,10})$/.exec(String(steamid || ''));
  if (!m) return null;
  return (76561197960265728n + BigInt(m[2]) * 2n + BigInt(m[1])).toString();
}

async function fetchAvatar(steamid) {
  const id64 = toSteam64(steamid);
  if (!id64) return { url: '', final: true };
  let res;
  try {
    res = await fetch(`https://steamcommunity.com/profiles/${id64}?xml=1`, {
      headers: { 'user-agent': 'KAYTOS-stats/1.0' },
      signal: AbortSignal.timeout(FETCH_TIMEOUT)
    });
  } catch {
    return null; // network problem or timeout: try again on a later request
  }
  if (!res.ok) return null; // e.g. 429 rate limit: try again later
  const text = (await res.text()).slice(0, 200000);
  const m = /<avatarFull>\s*<!\[CDATA\[\s*([^\]\s]+)\s*\]\]>\s*<\/avatarFull>/i.exec(text);
  if (m && ALLOWED.test(m[1])) return { url: m[1], final: true };
  // A profile that does not exist answers with an <error> element.
  return { url: '', final: true };
}

// Returns Map(steamid -> picture URL or ''). Looks up at most `limit`
// unknown or stale players on Steam during this request; the rest are
// filled in on later requests, so pages stay fast.
export async function avatarsFor(db, steamids, limit = 8) {
  const ids = [...new Set(steamids.filter(Boolean).map(String))].slice(0, 200);
  const out = new Map();
  if (!ids.length) return out;

  const [rows] = await db.query(
    `SELECT steamid, url, checked FROM kt_avatars WHERE steamid IN (${ids.map(() => '?').join(',')})`,
    ids
  );
  const t = now();
  const stale = [];
  const known = new Map(rows.map((r) => [r.steamid, r]));
  for (const id of ids) {
    const r = known.get(id);
    if (r) out.set(id, r.url);
    const age = r ? t - r.checked : Infinity;
    if (!r || age > (r.url ? FRESH : RETRY_EMPTY)) stale.push(id);
  }

  const batch = stale.filter((id) => toSteam64(id)).slice(0, limit);
  if (batch.length) {
    const results = await Promise.all(batch.map(fetchAvatar));
    for (let i = 0; i < batch.length; i++) {
      const r = results[i];
      if (!r) continue;
      out.set(batch[i], r.url);
      await db.query(
        'INSERT INTO kt_avatars (steamid, url, checked) VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE url = VALUES(url), checked = VALUES(checked)',
        [batch[i], r.url, t]
      );
    }
  }
  return out;
}
