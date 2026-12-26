// Player profiles: what a player writes about himself (bio + links), and his whole match history.
// The bio is shared by CS 1.6, CS:GO and Trick Jump; the match history is per game (db = that game's tables).
import { HttpError, now } from './db.js';
import { normalSteam } from './player.js';
import { isMod } from './hub.js';

const BIO_MAX = 600;
const BIO_LINES = 14;
const LINKS_MAX = 6;
const PAGE = 20;

let ready = false;
async function ensure(db) {
  if (ready) return;
  await db.query(`CREATE TABLE IF NOT EXISTS kt_profiles (
    steamid  VARCHAR(32)   NOT NULL PRIMARY KEY,
    bio      VARCHAR(${BIO_MAX}) NOT NULL DEFAULT '',
    links    TEXT          NOT NULL,
    updated  INT UNSIGNED  NOT NULL DEFAULT 0
  ) DEFAULT CHARSET=utf8mb4`);
  ready = true;
}

// Control characters, and the invisible ones that flip or hide text.
const HIDDEN = /[\u0000-\u0009\u000b-\u001f\u007f-\u009f\u200b\u200e\u200f\u202a-\u202e\u2060-\u2069\ufeff]/g;

function cleanBio(text) {
  const lines = String(text == null ? '' : text).replace(/\r\n?/g, '\n').replace(HIDDEN, '')
    .split('\n').map((l) => l.trimEnd()).join('\n').replace(/\n{3,}/g, '\n\n').trim();
  if (Array.from(lines).length > BIO_MAX) throw new HttpError(400, `Your bio can be up to ${BIO_MAX} characters.`);
  if (lines.split('\n').length > BIO_LINES) throw new HttpError(400, `Your bio can be up to ${BIO_LINES} lines.`);
  return lines;
}

// Only normal web links: https:// or http://, a real domain, no hidden user:password part.
function cleanUrl(raw) {
  let text = String(raw || '').replace(HIDDEN, '').trim();
  if (!text) return '';
  if (!/^[a-z][a-z0-9+.-]*:/i.test(text)) text = 'https://' + text.replace(/^\/+/, '');
  let u;
  try { u = new URL(text); } catch { u = null; }
  if (!u || !/^https?:$/.test(u.protocol) || u.username || u.password || !/^[^.]+(\.[^.]+)+$/.test(u.hostname) || u.href.length > 300) {
    throw new HttpError(400, `This does not look like a web link: ${text.slice(0, 60)}`);
  }
  return u.href;
}

function cleanLinks(list) {
  if (!Array.isArray(list)) return [];
  const out = [];
  for (const l of list.slice(0, 30)) {
    const url = cleanUrl(l && l.url);
    if (!url) continue;
    const label = String((l && l.label) || '').replace(HIDDEN, '').replace(/\s+/g, ' ').trim();
    out.push({ label: Array.from(label).slice(0, 30).join(''), url });
  }
  if (out.length > LINKS_MAX) throw new HttpError(400, `You can add up to ${LINKS_MAX} links.`);
  return out;
}

export async function readProfile(db, steamid) {
  await ensure(db);
  const [[r]] = await db.query('SELECT bio, links FROM kt_profiles WHERE steamid = ?', [steamid]);
  let links = [];
  try { links = r ? JSON.parse(r.links) : []; } catch { links = []; }
  return { bio: r ? r.bio : '', links: Array.isArray(links) ? links : [] };
}

export async function mine(db, me) {
  return { steamid: me.steamid, ...(await readProfile(db, me.steamid)), mod: await isMod(db, me), limits: { bio: BIO_MAX, lines: BIO_LINES, links: LINKS_MAX } };
}

export async function save(db, me, body) {
  await ensure(db);
  const bio = cleanBio(body.bio);
  const links = cleanLinks(body.links);
  const [[ban]] = await db.query(
    'SELECT reason FROM kt_bans WHERE steamid = ? AND active = 1 AND (expires = 0 OR expires > UNIX_TIMESTAMP()) LIMIT 1', [me.steamid]);
  if (ban && (bio || links.length)) throw new HttpError(403, 'You are banned, so you can only empty your bio.');
  const t = now();
  const [[old]] = await db.query('SELECT updated FROM kt_profiles WHERE steamid = ?', [me.steamid]);
  if (old && t - old.updated < 3) throw new HttpError(429, 'Saved a moment ago. Wait a few seconds and try again.');
  await db.query(
    `INSERT INTO kt_profiles (steamid, bio, links, updated) VALUES (?, ?, ?, ?)
     ON DUPLICATE KEY UPDATE bio = VALUES(bio), links = VALUES(links), updated = VALUES(updated)`,
    [me.steamid, bio, JSON.stringify(links), t]);
  return { bio, links };
}

// The owner and prize admins can empty someone's bio (same people who can remove chat messages).
export async function clear(db, me, id) {
  await ensure(db);
  if (!(await isMod(db, me))) throw new HttpError(403, 'Only admins can remove a bio.');
  await db.query("UPDATE kt_profiles SET bio = '', links = '[]' WHERE steamid = ?", [normalSteam(id)]);
  return { ok: true };
}

const iso = (t) => (t ? new Date(t * 1000).toISOString() : null);

// One page of a player's matches, newest first, with what each one did to his Elo.
export async function history(db, steamid, offset) {
  const skip = Math.min(5000, Math.max(0, Math.floor(Number(offset) || 0)));
  const [rows] = await db.query(
    `SELECT m.id, m.started, m.map, m.rules, m.result, m.winner, m.score_a, m.score_b, m.rounds, mp.team, md.mode,
            rc.t_before, rc.t_after, rc.t_rounds, rc.ct_before, rc.ct_after, rc.ct_rounds, dc.before_elo, dc.after_elo
       FROM kt_match_players mp
       JOIN kt_matches m ON m.id = mp.match_id
       LEFT JOIN kt_match_mode md ON md.match_id = m.id
       LEFT JOIN kt_rating_changes rc ON rc.match_id = m.id AND rc.steamid = mp.steamid
       LEFT JOIN kt_duel_changes dc ON dc.match_id = m.id AND dc.steamid = mp.steamid
      WHERE mp.steamid = ?
      ORDER BY m.started DESC, m.id DESC LIMIT ${PAGE + 1} OFFSET ${skip}`, [String(steamid)]);
  const page = rows.slice(0, PAGE);
  const stats = new Map();
  if (page.length) {
    const [s] = await db.query(
      `SELECT match_id, SUM(IF(side = 1, surv, 0)) / NULLIF(SUM(side = 1), 0) AS avg_surv,
              SUM(kills) AS kills, SUM(deaths) AS deaths, SUM(stabs) AS stabs
         FROM kt_round_stats WHERE steamid = ? AND match_id IN (?) GROUP BY match_id`, [String(steamid), page.map((r) => r.id)]);
    for (const r of s) stats.set(r.match_id, r);
  }
  return {
    next: rows.length > PAGE ? skip + PAGE : null,
    matches: page.map((m) => {
      const s = stats.get(m.id) || {};
      const first = m.team !== 2;
      return {
        id: String(m.id),
        date: iso(m.started),
        map: m.map,
        mode: m.mode || null,
        rules: ['MR', 'Wintime', 'Duel'][m.rules] || 'MR',
        rounds: m.rounds,
        result: m.result && m.result !== 'finished' ? 'none' : !m.winner ? 'draw' : m.winner === m.team ? 'win' : 'loss',
        score: first ? [m.score_a, m.score_b] : [m.score_b, m.score_a],
        kills: Number(s.kills) || 0,
        deaths: Number(s.deaths) || 0,
        stabs: Number(s.stabs) || 0,
        avgSurv: Number(s.avg_surv) || 0,
        elo: {
          t: m.t_rounds ? { before: m.t_before, after: m.t_after } : null,
          ct: m.ct_rounds ? { before: m.ct_before, after: m.ct_after } : null,
          duel: m.after_elo == null ? null : { before: m.before_elo, after: m.after_elo }
        }
      };
    })
  };
}
