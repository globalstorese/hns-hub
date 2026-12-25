// Database connection. Two ways to connect, whichever is configured:
//  - Hyperdrive (Cloudflare's connector, needs a TLS-capable MySQL), or
//  - directly, with DB_HOST / DB_PORT / DB_USER / DB_PASSWORD / DB_NAME.
import { createConnection } from 'mysql2/promise';
import SCHEMA from '../../server/schema.sql';

let schemaReady = false;

// CS:GO keeps its own copy of every game table (cg_matches, cg_queue, ...): same columns,
// same code, separate data. Accounts, avatars, friends, items and the panel stay shared.
export const GAME_TABLES = [
  'players', 'matches', 'match_players', 'rounds', 'round_stats', 'live', 'live_players', 'live_mix',
  'live_round', 'live_events', 'maps', 'whitelist', 'bans', 'admins', 'commands', 'settings', 'ratings',
  'rating_changes', 'rated_matches', 'match_mode', 'duel_ratings', 'duel_changes', 'queue', 'qmatch',
  'qmatch_players', 'qmatch_spec', 'qmatch_chat', 'leave_strikes',
  'mixlive_feed', 'rec_mixes', 'rec_rounds', 'rec_frames', 'lj', 'lj_jumps', 'prize', 'prize_players', 'prize_claims'
];
const GAME_RE = new RegExp(`\\bkt_(${[...GAME_TABLES].sort((x, y) => y.length - x.length).join('|')})\\b`, 'g');

export function toGameSql(sql, game) {
  return game === 'csgo' ? String(sql).replace(GAME_RE, 'cg_$1') : sql;
}

// The same connection, with every game table pointed at that game's copy.
export function gameDb(db, game) {
  if (game !== 'csgo') return db;
  return {
    game,
    raw: db,
    query: (sql, params) => db.query(typeof sql === 'string' ? toGameSql(sql, game) : { ...sql, sql: toGameSql(sql.sql, game) }, params),
    execute: (sql, params) => db.execute(toGameSql(sql, game), params),
    end: () => db.end()
  };
}

// Creates any missing kt_ tables (same schema the game server plugin uses).
// Runs once per Worker instance; every statement is CREATE TABLE IF NOT EXISTS.
export async function ensureSchema(db) {
  if (schemaReady) return;
  const statements = SCHEMA.replace(/--[^\n]*/g, '').split(';').map((s) => s.trim()).filter(Boolean);
  for (const sql of statements) {
    await db.query(sql);
  }
  // CS:GO copies of the game tables.
  for (const sql of statements) {
    if (!/^CREATE TABLE IF NOT EXISTS kt_/i.test(sql)) continue;
    const cg = toGameSql(sql, 'csgo');
    if (cg !== sql) await db.query(cg);
  }
  schemaReady = true;
}

export async function connect(env) {
  const opts = env.HYPERDRIVE
    ? {
        host: env.HYPERDRIVE.host,
        user: env.HYPERDRIVE.user,
        password: env.HYPERDRIVE.password,
        database: env.HYPERDRIVE.database,
        port: env.HYPERDRIVE.port
      }
    : env.DATABASE_URL
      ? fromUrl(env.DATABASE_URL)
      : {
          host: env.DB_HOST,
          port: Number(env.DB_PORT || 3306),
          user: env.DB_USER,
          password: env.DB_PASSWORD,
          database: env.DB_NAME
        };
  if (!opts.host) {
    throw new HttpError(503, 'The database is not configured yet.');
  }
  return createConnection({
    ...opts,
    disableEval: true,      // required for mysql2 on Workers
    charset: 'utf8mb4',
    connectTimeout: 8000,
    supportBigNumbers: true
  });
}

// mysql://user:password@host:port/database
function fromUrl(text) {
  let u;
  try {
    u = new URL(text);
  } catch {
    throw new HttpError(503, 'DATABASE_URL is not a valid mysql:// address.');
  }
  return {
    host: u.hostname,
    port: Number(u.port || 3306),
    user: decodeURIComponent(u.username),
    password: decodeURIComponent(u.password),
    database: decodeURIComponent(u.pathname.replace(/^\//, ''))
  };
}

// Small key/value settings kept in the database.
export async function getSetting(db, name) {
  const [[row]] = await db.query('SELECT value FROM kt_settings WHERE name = ?', [name]);
  return row ? row.value : null;
}

export async function setSetting(db, name, value) {
  await db.query('INSERT INTO kt_settings (name, value) VALUES (?, ?) ON DUPLICATE KEY UPDATE value = VALUES(value)', [name, value]);
}

// Creates a random value once and keeps it (first writer wins).
export async function ensureSetting(db, name, make) {
  const existing = await getSetting(db, name);
  if (existing) return existing;
  await db.query('INSERT IGNORE INTO kt_settings (name, value) VALUES (?, ?)', [name, make()]);
  return getSetting(db, name);
}

export function randomText(bytes) {
  const b = crypto.getRandomValues(new Uint8Array(bytes));
  return btoa(String.fromCharCode(...b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

export function now() {
  return Math.floor(Date.now() / 1000);
}
