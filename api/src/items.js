// Inventory and trading.
// Every cosmetic is a numbered item (kt_items). Trades are two-sided: both players put
// items in, both press Ready, then both Accept; the swap then happens in one transaction.
// Any change to the offer clears Ready/Accept on both sides, so nobody can switch an item
// out at the last second.
import { HttpError, now, getSetting, setSetting } from './db.js';
import { normalSteam } from './player.js';
import { signPayload } from './auth.js';

// ------------------------------------------------------------------ catalog
// regular = drop while playing / 100 tricks; white = a trick in every tier 1-7;
// black = 10 Tier 7 tricks; rainbow + gold = 0.01 % drop
const HATS = {
  red: ['Red Party Hat', 'common'], yellow: ['Yellow Party Hat', 'common'], green: ['Green Party Hat', 'common'],
  blue: ['Blue Party Hat', 'common'], purple: ['Purple Party Hat', 'common'], white: ['White Party Hat', 'epic'],
  black: ['Black Party Hat', 'legendary'], rainbow: ['Rainbow Party Hat', 'mythic'], gold: ['Gold Party Hat', 'mythic'],
  unique: ['Unique Party Hat', 'unique']
};
const HOW = {
  red: 'Drops while you play · all five regular hats for 100 tricks', yellow: 'Drops while you play · all five regular hats for 100 tricks',
  green: 'Drops while you play · all five regular hats for 100 tricks', blue: 'Drops while you play · all five regular hats for 100 tricks',
  purple: 'Drops while you play · all five regular hats for 100 tricks', white: 'Finish a trick in every tier from 1 to 7',
  black: 'Finish 10 Tier 7 tricks', rainbow: '0.01 % drop while playing', gold: '0.01 % drop while playing',
  unique: 'Unique: can not be obtained, only given out by admins'
};
const PACKS = {
  rainbow: ['Rainbow Backpack', 'mythic', '0.01 % drop while playing'],
  unique: ['Unique Backpack', 'unique', 'Unique: can not be obtained, only given out by admins'],
  shell: ['Unique Turtle Shell', 'unique', 'Unique: can not be obtained, only given out by admins']
};
const MASKS = {
  gas: ['Unique Gas Mask', 'unique', 'Unique: can not be obtained, only given out by admins']
};
const CAPE_COLORS = { blue: 'Blue', red: 'Red', green: 'Green' };
const CAPE_EMBLEMS = { knife: 'Knife', nade: 'Grenade', jumper: 'Jumper' };

export const RARITY = ['common', 'rare', 'epic', 'legendary', 'mythic', 'unique'];

export function itemInfo(kind, variant) {
  if (kind === 'hat' && HATS[variant]) return { name: HATS[variant][0], rarity: HATS[variant][1], icon: `hat-${variant}`, how: HOW[variant] };
  if (kind === 'pack' && PACKS[variant]) return { name: PACKS[variant][0], rarity: PACKS[variant][1], icon: `pack-${variant}`, how: PACKS[variant][2] };
  if (kind === 'mask' && MASKS[variant]) return { name: MASKS[variant][0], rarity: MASKS[variant][1], icon: `mask-${variant}`, how: MASKS[variant][2] };
  if (kind === 'cape') {
    const [c, e] = String(variant).split('-');
    if (CAPE_COLORS[c] && CAPE_EMBLEMS[e]) return { name: `${CAPE_COLORS[c]} ${CAPE_EMBLEMS[e]} Cape`, rarity: 'legendary', icon: `cape-${variant}`, how: 'Skill cape: only given out by admins' };
  }
  return null;
}

export function catalog() {
  const out = [];
  for (const v of Object.keys(HATS)) out.push({ kind: 'hat', variant: v, ...itemInfo('hat', v) });
  for (const c of Object.keys(CAPE_COLORS)) for (const e of Object.keys(CAPE_EMBLEMS)) out.push({ kind: 'cape', variant: `${c}-${e}`, ...itemInfo('cape', `${c}-${e}`) });
  for (const v of Object.keys(PACKS)) out.push({ kind: 'pack', variant: v, ...itemInfo('pack', v) });
  for (const v of Object.keys(MASKS)) out.push({ kind: 'mask', variant: v, ...itemInfo('mask', v) });
  return out;
}

// old admin "colour" values -> item types
export function typeFromColor(color) {
  const c = String(color || '').toLowerCase();
  if (HATS[c]) return { kind: 'hat', variant: c };
  const p = /^pack-(\w+)$/.exec(c);
  if (p && PACKS[p[1]]) return { kind: 'pack', variant: p[1] };
  const mk = /^mask-(\w+)$/.exec(c);
  if (mk && MASKS[mk[1]]) return { kind: 'mask', variant: mk[1] };
  const m = /^cape-(blue|red|green)-(knife|nade|jumper)$/.exec(c);
  if (m) return { kind: 'cape', variant: `${m[1]}-${m[2]}` };
  return null;
}

// ------------------------------------------------------------------ helpers
async function nextSerial(db, kind, variant) {
  const [[r]] = await db.query('SELECT COALESCE(MAX(serial), 0) + 1 AS s FROM kt_items WHERE kind = ? AND variant = ?', [kind, variant]);
  return Number(r.s);
}

async function logMove(db, itemId, from, to, how) {
  await db.query('INSERT INTO kt_item_log (item_id, from_id, to_id, how, at) VALUES (?, ?, ?, ?, ?)', [itemId, from || '', to || '', how, now()]);
}

export async function createItem(db, owner, kind, variant, source, note, migKey = null, equipped = 0) {
  const info = itemInfo(kind, variant);
  if (!info) throw new HttpError(400, 'Unknown item.');
  const serial = await nextSerial(db, kind, variant);
  const [res] = await db.query(
    'INSERT IGNORE INTO kt_items (owner, kind, variant, serial, equipped, tradable, source, note, created, mig_key) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [owner, kind, variant, serial, equipped ? 1 : 0, 1, source, String(note || '').slice(0, 160), now(), migKey]);
  if (res.affectedRows) await logMove(db, res.insertId, '', owner, source);
  return res.insertId;
}

// Move the old hat/cape grants (tj_hats + worn tables) into kt_items, once per grant.
let migrated = false;
export async function migrateOld(db) {
  if (migrated) return;
  migrated = true;
  try {
    if (!(await getSetting(db, 'unique_tradable'))) {        // unique items were briefly untradable
      await db.query("UPDATE kt_items SET tradable = 1 WHERE variant = 'unique'");
      await setSetting(db, 'unique_tradable', String(now()));
    }
    if (await getSetting(db, 'items_migrated')) return;     // only ever once
    const [rows] = await db.query(
      `SELECT h.steamid, h.color, h.reason FROM tj_hats h
       LEFT JOIN kt_items i ON i.mig_key = CONCAT('tjhat:', h.steamid, ':', h.color)
       WHERE i.id IS NULL AND h.color <> 'all'`);
    const [alls] = await db.query("SELECT steamid, reason FROM tj_hats WHERE color = 'all'");
    for (const a of alls) for (const v of Object.keys(HATS)) rows.push({ steamid: a.steamid, color: v, reason: a.reason, all: true });
    if (!rows.length) { await setSetting(db, 'items_migrated', String(now())); return; }
    const [worn] = await db.query('SELECT steamid, color FROM tj_hat_worn');
    const [capes] = await db.query('SELECT steamid, cape FROM tj_cape_worn');
    const wornHat = new Map(worn.map((w) => [w.steamid, w.color]));
    const wornCape = new Map(capes.map((w) => [w.steamid, w.cape]));
    for (const r of rows) {
      const t = typeFromColor(r.color);
      if (!t) continue;
      const key = r.all ? `tjhat:${r.steamid}:all:${r.color}` : `tjhat:${r.steamid}:${r.color}`;
      const on = t.kind === 'hat' ? wornHat.get(r.steamid) === t.variant : wornCape.get(r.steamid) === r.color;
      await createItem(db, r.steamid, t.kind, t.variant, 'migrated', r.reason || '', key, on ? 1 : 0);
    }
    await setSetting(db, 'items_migrated', String(now()));
  } catch (err) {
    migrated = false;               // old tables missing on a fresh install: nothing to move
    if (!/doesn't exist/i.test(String(err && err.message))) throw err;
  }
}

async function names(db, ids) {
  const list = [...new Set(ids.filter(Boolean))];
  if (!list.length) return new Map();
  const [a] = await db.query('SELECT steamid, name, avatar FROM kt_accounts WHERE steamid IN (?) ORDER BY last_login', [list]);
  const [p] = await db.query('SELECT steamid, name FROM kt_players WHERE steamid IN (?)', [list]);
  const [tp] = await db.query('SELECT steamid, name FROM tj_players WHERE steamid IN (?)', [list]).catch(() => [[]]);
  const out = new Map();
  for (const r of tp) if (r.name) out.set(r.steamid, { id: r.steamid, name: r.name, avatar: null });
  for (const r of p) if (r.name) out.set(r.steamid, { id: r.steamid, name: r.name, avatar: null });
  for (const r of a) out.set(r.steamid, { id: r.steamid, name: r.name || (out.get(r.steamid) || {}).name || 'Player', avatar: r.avatar || null });
  for (const id of list) if (!out.has(id)) out.set(id, { id, name: 'Player', avatar: null });
  return out;
}

function itemOut(r, inTrade) {
  const info = itemInfo(r.kind, r.variant) || { name: r.variant, rarity: 'common', icon: '' };
  return {
    id: Number(r.id), kind: r.kind, variant: r.variant, serial: Number(r.serial), name: info.name, rarity: info.rarity, icon: info.icon, how: info.how || '', note: r.note || '',
    equipped: Boolean(Number(r.equipped)), tradable: Boolean(Number(r.tradable)), source: r.source, created: Number(r.created),
    inTrade: inTrade ? Number(inTrade) : null
  };
}

const ORDER = "FIELD(kind, 'hat', 'mask', 'pack', 'cape'), serial";

async function itemsOf(db, steamid) {
  const [rows] = await db.query(
    `SELECT i.*, (SELECT t.id FROM kt_trade_items ti JOIN kt_trades t ON t.id = ti.trade_id AND t.status = 'open' WHERE ti.item_id = i.id LIMIT 1) AS in_trade
     FROM kt_items i WHERE i.owner = ? ORDER BY ${ORDER}`, [steamid]);
  rows.sort((x, y) => RARITY.indexOf(itemInfo(y.kind, y.variant)?.rarity) - RARITY.indexOf(itemInfo(x.kind, x.variant)?.rarity) || (x.kind > y.kind ? 1 : -1) || x.serial - y.serial);
  return rows.map((r) => itemOut(r, r.in_trade));
}

// ---------------------------------------------------------------- inventory
export async function inventory(db, me) {
  await migrateOld(db);
  await expireTrades(db);
  return { me: { id: me.steamid, name: me.name, avatar: me.avatar || null }, items: await itemsOf(db, me.steamid), trades: await tradeList(db, me), catalog: await catalogCounts(db) };
}

// every item in the game, rarest first, with how many exist
export async function catalogCounts(db) {
  const [rows] = await db.query('SELECT kind, variant, COUNT(*) AS n FROM kt_items GROUP BY kind, variant');
  const n = new Map(rows.map((r) => [r.kind + ':' + r.variant, Number(r.n)]));
  return catalog().map((c) => ({ ...c, exist: n.get(c.kind + ':' + c.variant) || 0 }))
    .sort((a, b) => RARITY.indexOf(b.rarity) - RARITY.indexOf(a.rarity) || ['hat', 'mask', 'pack', 'cape'].indexOf(a.kind) - ['hat', 'mask', 'pack', 'cape'].indexOf(b.kind));
}

export async function publicInventory(db, steamid) {
  await migrateOld(db);
  const id = normalSteam(steamid);
  if (!id) throw new HttpError(400, 'That is not a SteamID.');
  const who = (await names(db, [id])).get(id);
  return { player: who, items: (await itemsOf(db, id)).map((i) => ({ ...i, inTrade: null })) };
}

export async function equip(db, me, body) {
  const id = Number(body && body.item);
  const on = !(body && body.equip === false);
  const [[it]] = await db.query('SELECT * FROM kt_items WHERE id = ? AND owner = ?', [id, me.steamid]);
  if (!it) throw new HttpError(404, 'That item is not in your inventory.');
  const slot = it.kind === 'hat' ? ['hat'] : it.kind === 'mask' ? ['mask'] : ['cape', 'pack'];
  if (on) await db.query('UPDATE kt_items SET equipped = 0 WHERE owner = ? AND kind IN (?)', [me.steamid, slot]);
  await db.query('UPDATE kt_items SET equipped = ? WHERE id = ?', [on ? 1 : 0, id]);
  return { ok: true, items: await itemsOf(db, me.steamid) };
}

// --------------------------------------------------- in-game window sign-in
// The plugin stores a one-time code and opens  kaytos.xyz/inv?c=CODE  in the MOTD window.
// The page swaps the code for a normal player token (2 hours).
function steam64Of(steamid) {
  const m = /^STEAM_0:([01]):(\d+)$/.exec(steamid);
  return m ? (76561197960265728n + BigInt(m[2]) * 2n + BigInt(m[1])).toString() : null;
}

export async function motdLogin(db, env, body) {
  const code = String(body && body.code || '');
  if (!/^[a-f0-9]{32}$/.test(code)) throw new HttpError(400, 'This link is not valid. Type /inventory again in the game.');
  const [[row]] = await db.query('SELECT steamid, name, expires FROM kt_inv_codes WHERE code = ?', [code]);
  await db.query('DELETE FROM kt_inv_codes WHERE code = ? OR expires < ?', [code, now()]);
  if (!row || Number(row.expires) < now()) throw new HttpError(401, 'This link has run out. Type /inventory again in the game.');
  const id64 = steam64Of(row.steamid);
  if (!id64) throw new HttpError(400, 'Unknown player.');
  const [[acc]] = await db.query('SELECT steam64 FROM kt_accounts WHERE steam64 = ?', [id64]);
  if (!acc) {
    await db.query('INSERT INTO kt_accounts (steam64, steamid, name, avatar, created, last_login) VALUES (?, ?, ?, ?, ?, ?)',
      [id64, row.steamid, String(row.name || '').slice(0, 64), '', now(), now()]);
  }
  const token = await signPayload(db, env, { sid: id64, kind: 'p', exp: now() + 2 * 3600 });
  return { token };
}

// ---------------------------------------------------------------- trading
const TRADE_IDLE = 30 * 60;      // open trades with no change for 30 min are cancelled
const MAX_OPEN = 5;

async function expireTrades(db) {
  await db.query("UPDATE kt_trades SET status = 'cancelled', ended_by = 'timeout', updated = ? WHERE status = 'open' AND updated < ?", [now(), now() - TRADE_IDLE]);
}

async function tradeRow(db, me, id, lock = false) {
  const [[t]] = await db.query(`SELECT * FROM kt_trades WHERE id = ?${lock ? ' FOR UPDATE' : ''}`, [Number(id)]);
  if (!t || (t.a !== me.steamid && t.b !== me.steamid)) throw new HttpError(404, 'That trade does not exist.');
  return t;
}

async function tradeOut(db, me, t) {
  const side = t.a === me.steamid ? 'a' : 'b';
  const otherSide = side === 'a' ? 'b' : 'a';
  const [rows] = await db.query(
    'SELECT i.*, ti.side FROM kt_trade_items ti JOIN kt_items i ON i.id = ti.item_id WHERE ti.trade_id = ? ORDER BY i.kind, i.serial', [t.id]);
  const who = await names(db, [t.a, t.b]);
  const pack = (s) => ({
    player: who.get(t[s]),
    items: rows.filter((r) => r.side === s).map((r) => itemOut(r)),
    ready: Boolean(Number(t[`${s}_ready`])),
    accepted: Boolean(Number(t[`${s}_accept`]))
  });
  return {
    id: Number(t.id), status: t.status, version: Number(t.version), created: Number(t.created), updated: Number(t.updated),
    startedByMe: side === 'a', endedBy: t.ended_by === me.steamid ? 'me' : t.ended_by === 'timeout' ? 'timeout' : t.ended_by ? 'them' : null,
    me: pack(side), them: pack(otherSide)
  };
}

async function tradeList(db, me) {
  const [rows] = await db.query(
    `SELECT * FROM kt_trades WHERE (a = ? OR b = ?) AND (status = 'open' OR updated > ?) ORDER BY status = 'open' DESC, updated DESC LIMIT 20`,
    [me.steamid, me.steamid, now() - 7 * 86400]);
  const who = await names(db, rows.flatMap((t) => [t.a, t.b]));
  return rows.map((t) => {
    const other = t.a === me.steamid ? t.b : t.a;
    return { id: Number(t.id), status: t.status, with: who.get(other), startedByMe: t.a === me.steamid, updated: Number(t.updated) };
  });
}

export async function trades(db, me) {
  await expireTrades(db);
  return { trades: await tradeList(db, me) };
}

export async function tradeStart(db, me, body) {
  const other = normalSteam(body && body.steamid);
  if (!other) throw new HttpError(400, 'Pick a player to trade with.');
  if (other === me.steamid) throw new HttpError(400, 'You can not trade with yourself.');
  await expireTrades(db);
  const [[existing]] = await db.query(
    "SELECT * FROM kt_trades WHERE status = 'open' AND ((a = ? AND b = ?) OR (a = ? AND b = ?)) LIMIT 1", [me.steamid, other, other, me.steamid]);
  if (existing) return { trade: await tradeOut(db, me, existing) };
  const [[n]] = await db.query("SELECT COUNT(*) AS n FROM kt_trades WHERE status = 'open' AND (a = ? OR b = ?)", [me.steamid, me.steamid]);
  if (Number(n.n) >= MAX_OPEN) throw new HttpError(409, `You already have ${MAX_OPEN} open trades. Finish or cancel one first.`);
  const [[recent]] = await db.query('SELECT COUNT(*) AS n FROM kt_trades WHERE a = ? AND created > ?', [me.steamid, now() - 600]);
  if (Number(recent.n) >= 10) throw new HttpError(429, 'Slow down a little.');
  const [[known]] = await db.query('SELECT 1 AS x FROM kt_accounts WHERE steamid = ? UNION SELECT 1 FROM kt_players WHERE steamid = ? UNION SELECT 1 FROM tj_players WHERE steamid = ? LIMIT 1', [other, other, other]);
  if (!known) throw new HttpError(404, 'That player has never played on KAYTOS.');
  const t = now();
  const [res] = await db.query('INSERT INTO kt_trades (a, b, created, updated) VALUES (?, ?, ?, ?)', [me.steamid, other, t, t]);
  return { trade: await tradeOut(db, me, await tradeRow(db, me, res.insertId)) };
}

export async function tradeGet(db, me, id) {
  await expireTrades(db);
  return { trade: await tradeOut(db, me, await tradeRow(db, me, id)) };
}

async function inTx(db, fn) {
  await db.query('START TRANSACTION');
  try {
    const out = await fn();
    await db.query('COMMIT');
    return out;
  } catch (err) {
    await db.query('ROLLBACK').catch(() => {});
    throw err;
  }
}

function mustBeOpen(t) {
  if (t.status !== 'open') throw new HttpError(409, t.status === 'done' ? 'This trade is already done.' : 'This trade was cancelled.');
}

// POST /trades/:id/items {add: [ids], remove: [ids]}
export async function tradeItems(db, me, id, body) {
  const add = [...new Set((body && body.add || []).map(Number).filter((x) => x > 0))].slice(0, 200);
  const remove = [...new Set((body && body.remove || []).map(Number).filter((x) => x > 0))].slice(0, 200);
  await inTx(db, async () => {
    const t = await tradeRow(db, me, id, true);
    mustBeOpen(t);
    const side = t.a === me.steamid ? 'a' : 'b';
    if (add.length) {
      const [mine] = await db.query('SELECT id, tradable FROM kt_items WHERE owner = ? AND id IN (?) FOR UPDATE', [me.steamid, add]);
      if (mine.length !== add.length) throw new HttpError(400, 'One of those items is not yours any more.');
      if (mine.some((r) => !Number(r.tradable))) throw new HttpError(400, 'That item can not be traded.');
      const [busy] = await db.query(
        "SELECT ti.item_id FROM kt_trade_items ti JOIN kt_trades t ON t.id = ti.trade_id WHERE t.status = 'open' AND t.id <> ? AND ti.item_id IN (?)", [t.id, add]);
      if (busy.length) throw new HttpError(409, 'One of those items is already in another trade.');
      const [[cnt]] = await db.query('SELECT COUNT(*) AS n FROM kt_trade_items WHERE trade_id = ? AND side = ?', [t.id, side]);
      if (Number(cnt.n) + add.length > 200) throw new HttpError(400, 'A trade can hold up to 200 items per side.');
      for (const itemId of add) await db.query('INSERT IGNORE INTO kt_trade_items (trade_id, item_id, side) VALUES (?, ?, ?)', [t.id, itemId, side]);
    }
    if (remove.length) await db.query('DELETE FROM kt_trade_items WHERE trade_id = ? AND side = ? AND item_id IN (?)', [t.id, side, remove]);
    await db.query('UPDATE kt_trades SET a_ready = 0, b_ready = 0, a_accept = 0, b_accept = 0, version = version + 1, updated = ? WHERE id = ?', [now(), t.id]);
  });
  return tradeGet(db, me, id);
}

// POST /trades/:id/ready {ready, version}
export async function tradeReady(db, me, id, body) {
  const ready = !(body && body.ready === false);
  await inTx(db, async () => {
    const t = await tradeRow(db, me, id, true);
    mustBeOpen(t);
    if (ready && body && body.version != null && Number(body.version) !== Number(t.version)) throw new HttpError(409, 'The offer just changed. Have a look again.');
    const side = t.a === me.steamid ? 'a' : 'b';
    const [[cnt]] = await db.query('SELECT COUNT(*) AS n FROM kt_trade_items WHERE trade_id = ?', [t.id]);
    if (ready && !Number(cnt.n)) throw new HttpError(400, 'Put at least one item in the trade first.');
    await db.query(`UPDATE kt_trades SET ${side}_ready = ?, a_accept = 0, b_accept = 0, updated = ? WHERE id = ?`, [ready ? 1 : 0, now(), t.id]);
  });
  return tradeGet(db, me, id);
}

// POST /trades/:id/accept {version} - when both accepted, swap everything at once.
export async function tradeAccept(db, me, id, body) {
  let done = false;
  await inTx(db, async () => {
    const t = await tradeRow(db, me, id, true);
    mustBeOpen(t);
    if (!Number(t.a_ready) || !Number(t.b_ready)) throw new HttpError(409, 'Both of you have to press Ready first.');
    if (body && body.version != null && Number(body.version) !== Number(t.version)) throw new HttpError(409, 'The offer just changed. Have a look again.');
    const side = t.a === me.steamid ? 'a' : 'b';
    t[`${side}_accept`] = 1;
    if (!(Number(t.a_accept) && Number(t.b_accept))) {
      await db.query(`UPDATE kt_trades SET ${side}_accept = 1, updated = ? WHERE id = ?`, [now(), t.id]);
      return;
    }
    // both accepted: check every item is still where it should be, then swap
    const [rows] = await db.query(
      'SELECT ti.item_id, ti.side, i.owner FROM kt_trade_items ti JOIN kt_items i ON i.id = ti.item_id WHERE ti.trade_id = ? FOR UPDATE', [t.id]);
    const [[cnt]] = await db.query('SELECT COUNT(*) AS n FROM kt_trade_items WHERE trade_id = ?', [t.id]);
    if (rows.length !== Number(cnt.n) || rows.some((r) => r.owner !== t[r.side])) {
      await db.query('UPDATE kt_trades SET a_ready = 0, b_ready = 0, a_accept = 0, b_accept = 0, version = version + 1, updated = ? WHERE id = ?', [now(), t.id]);
      throw new HttpError(409, 'Something in the trade changed owner. Check the offer again.');
    }
    for (const r of rows) {
      const to = r.side === 'a' ? t.b : t.a;
      await db.query('UPDATE kt_items SET owner = ?, equipped = 0 WHERE id = ?', [to, r.item_id]);
      await logMove(db, r.item_id, r.owner, to, `trade #${t.id}`);
    }
    // the items left these other open trades
    if (rows.length) {
      await db.query(
        "DELETE ti FROM kt_trade_items ti JOIN kt_trades o ON o.id = ti.trade_id WHERE o.status = 'open' AND o.id <> ? AND ti.item_id IN (?)",
        [t.id, rows.map((r) => r.item_id)]);
    }
    await db.query("UPDATE kt_trades SET status = 'done', a_accept = 1, b_accept = 1, ended_by = '', updated = ? WHERE id = ?", [now(), t.id]);
    done = true;
  });
  const out = await tradeGet(db, me, id);
  if (done) out.items = await itemsOf(db, me.steamid);
  return out;
}

export async function tradeCancel(db, me, id) {
  const t = await tradeRow(db, me, id);
  if (t.status === 'open') {
    await db.query("UPDATE kt_trades SET status = 'cancelled', ended_by = ?, updated = ? WHERE id = ? AND status = 'open'", [me.steamid, now(), t.id]);
  }
  return tradeGet(db, me, id);
}

// ------------------------------------------------------------------ admin
export async function adminItems(db) {
  await migrateOld(db);
  const [rows] = await db.query('SELECT * FROM kt_items ORDER BY created DESC LIMIT 1000');
  const who = await names(db, rows.map((r) => r.owner));
  const [tr] = await db.query("SELECT * FROM kt_trades WHERE status = 'done' ORDER BY updated DESC LIMIT 30");
  const tw = await names(db, tr.flatMap((t) => [t.a, t.b]));
  const [ti] = tr.length ? await db.query('SELECT ti.trade_id, ti.side, i.kind, i.variant, i.serial FROM kt_trade_items ti JOIN kt_items i ON i.id = ti.item_id WHERE ti.trade_id IN (?)', [tr.map((t) => t.id)]) : [[]];
  return {
    items: rows.map((r) => ({ ...itemOut(r), owner: who.get(r.owner), note: r.note })),
    trades: tr.map((t) => ({
      id: Number(t.id), a: tw.get(t.a), b: tw.get(t.b), at: Number(t.updated),
      aItems: ti.filter((x) => x.trade_id === t.id && x.side === 'a').map((x) => `${itemInfo(x.kind, x.variant)?.name} #${x.serial}`),
      bItems: ti.filter((x) => x.trade_id === t.id && x.side === 'b').map((x) => `${itemInfo(x.kind, x.variant)?.name} #${x.serial}`)
    })),
    catalog: catalog()
  };
}

export async function adminGrant(db, byName, body) {
  const owner = normalSteam(body && body.steamid);
  if (!owner) throw new HttpError(400, 'That is not a SteamID.');
  const kind = String(body.kind || '');
  const variant = String(body.variant || '');
  const count = Math.max(1, Math.min(50, Number(body.count) || 1));
  if (!itemInfo(kind, variant)) throw new HttpError(400, 'Pick an item.');
  const ids = [];
  for (let i = 0; i < count; i++) ids.push(await createItem(db, owner, kind, variant, 'grant', `by ${byName}${body.reason ? ': ' + String(body.reason).slice(0, 120) : ''}`));
  return { ok: true, ids };
}

export async function adminRemove(db, itemId) {
  const [[it]] = await db.query('SELECT * FROM kt_items WHERE id = ?', [Number(itemId)]);
  if (!it) throw new HttpError(404, 'No such item.');
  await db.query("DELETE ti FROM kt_trade_items ti JOIN kt_trades t ON t.id = ti.trade_id WHERE t.status = 'open' AND ti.item_id = ?", [it.id]);
  await db.query('DELETE FROM kt_items WHERE id = ?', [it.id]);
  if (it.mig_key) await db.query("DELETE FROM tj_hats WHERE CONCAT('tjhat:', steamid, ':', color) = ?", [it.mig_key]).catch(() => {});
  await logMove(db, it.id, it.owner, '', 'removed by admin');
  return { ok: true, item: itemOut(it) };
}

// Undo a finished trade: only if every item still sits with the player who got it.
export async function adminRevert(db, tradeId) {
  return inTx(db, async () => {
    const [[t]] = await db.query("SELECT * FROM kt_trades WHERE id = ? AND status = 'done' FOR UPDATE", [Number(tradeId)]);
    if (!t) throw new HttpError(404, 'No finished trade with that number.');
    const [rows] = await db.query('SELECT ti.item_id, ti.side, i.owner FROM kt_trade_items ti JOIN kt_items i ON i.id = ti.item_id WHERE ti.trade_id = ? FOR UPDATE', [t.id]);
    const bad = rows.filter((r) => r.owner !== (r.side === 'a' ? t.b : t.a));
    if (bad.length) throw new HttpError(409, 'Some of the items have moved on since, so the trade can not be undone automatically.');
    for (const r of rows) {
      const back = t[r.side];
      await db.query('UPDATE kt_items SET owner = ?, equipped = 0 WHERE id = ?', [back, r.item_id]);
      await logMove(db, r.item_id, r.owner, back, `revert trade #${t.id}`);
    }
    await db.query("UPDATE kt_trades SET status = 'cancelled', ended_by = 'admin', updated = ? WHERE id = ?", [now(), t.id]);
    return { ok: true };
  });
}


