// KAYTOS API (Cloudflare Worker).
// Public: home, matches, players. Admin: login + actions, checked per role.
import { connect, ensureSchema, gameDb, HttpError } from './db.js';
import * as pub from './public.js';
import * as adm from './admin.js';
import { processPending } from './ratings.js';
import * as tj from './tj.js';
import * as tjcreator from './tjcreator.js';
import * as player from './player.js';
import * as queue from './queue.js';
import * as friends from './friends.js';
import * as items from './items.js';
import * as mix from './mix.js';
import * as bot from './bot.js';
import * as check from './check.js';
import * as scan from './scan.js';
import * as cast from './cast.js';
export { Cast } from './cast.js';
import * as demo16 from './demo16.js';
export { Demo16 } from './demo16.js';
import * as hud from './hud.js';
import * as prize from './prize.js';
import * as hub from './hub.js';
import * as profile from './profile.js';

const json = (data, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' }
  });

async function readBody(request) {
  const text = await request.text();
  if (text.length > 20000) throw new HttpError(413, 'Request too large.');
  if (!text) return {};
  try {
    const data = JSON.parse(text);
    return data && typeof data === 'object' ? data : {};
  } catch {
    throw new HttpError(400, 'Bad request.');
  }
}

// Teams (shared by both games) and Cash / Scramble money matches (one set per game).
async function routePrize(db, me, request, url, method, a, b, c, d) {
  if (method === 'GET' && a === 'teams' && !b) return prize.teams(db, me);
  if (method === 'POST' && a === 'teams' && !b) return prize.createTeam(db, me, await readBody(request));
  if (method === 'POST' && a === 'teams' && b === 'invite' && !c) return prize.invite(db, me, await readBody(request));
  if (method === 'POST' && a === 'teams' && b === 'uninvite' && !c) return prize.cancelInvite(db, me, await readBody(request));
  if (method === 'POST' && a === 'teams' && b === 'invites' && c && (d === 'accept' || d === 'decline')) return prize.answerInvite(db, me, c, d === 'accept');
  if (method === 'POST' && a === 'teams' && b === 'leave' && !c) return prize.leaveTeam(db, me);
  if (method === 'POST' && a === 'teams' && b === 'kick' && !c) return prize.kick(db, me, await readBody(request));
  if (method === 'GET' && a === 'prize' && !b) return prize.overview(db, me);
  if (method === 'GET' && a === 'prize' && b === 'mine' && !c) return prize.mine(db, me);
  if (method === 'GET' && a === 'prize' && b === 'requests' && !c) return prize.requests(db, me);
  if (method === 'POST' && a === 'prize' && !b) return prize.create(db, me, await readBody(request));
  if (method === 'GET' && a === 'prize' && /^\d+$/.test(b || '') && !c) return prize.detail(db, me, b);
  if (method === 'POST' && a === 'prize' && /^\d+$/.test(b || '')) {
    if (c === 'join') return prize.join(db, me, b);
    if (c === 'leave') return prize.leave(db, me, b);
    if (c === 'team') return prize.signTeam(db, me, b, await readBody(request));
    if (c === 'withdraw') return prize.withdrawTeam(db, me, b);
    if (c === 'cancel') return prize.cancel(db, me, b);
    if (c === 'claim') return prize.claim(db, me, b, await readBody(request));
    if (c === 'paid') return prize.markPaid(db, me, b, await readBody(request));
  }
throw new HttpError(404, 'Not found.');
}

// CS:GO: the same mix pages and queue as CS 1.6, on the CS:GO copies of the game tables.
// Sign-in (accounts, token secret) stays shared, so one Steam sign-in works for both games.
async function routeCsgo(request, env, raw, url, method, rest) {
  const db = gameDb(raw, 'csgo');
  const cenv = { ...env, GAME: 'csgo', SERVER_ADDRESS: env.CSGO_SERVER_ADDRESS || '' };
  const [a, b, c] = rest;
  if (method === 'GET' && ['home', 'matches', 'players', 'ranked', 'duel'].includes(a)) {
    try {
      await processPending(db);
    } catch (err) {
      console.error('csgo ranked update failed', err);
    }
  }
  if (method === 'GET' && a === 'health') return { ok: true, game: 'csgo' };
  if (method === 'GET' && a === 'home' && !b) return pub.home(db, cenv);
  if (method === 'GET' && a === 'matches' && !b) return pub.matches(db);
  if (method === 'GET' && a === 'matches' && b) return pub.match(db, decodeURIComponent(b));
  if (method === 'GET' && a === 'players' && !b) return pub.players(db, url.searchParams.get('q'));
  if (method === 'GET' && a === 'players' && b && c === 'matches') return profile.history(db, decodeURIComponent(b), url.searchParams.get('from'));
  if (method === 'GET' && a === 'players' && b) return pub.player(db, decodeURIComponent(b));
  if (method === 'GET' && a === 'ranked' && !b) return pub.ranked(db, url.searchParams.get('side'));
  if (method === 'GET' && a === 'duel' && !b) return pub.duel(db);
  if (method === 'GET' && a === 'live' && !b) return pub.liveMix(db);
  if (method === 'GET' && a === 'queuemaps' && !b) return { maps: await queue.mapPool(db) };      // what the queue bans from
  // 3D live view and round replays (kaytos_live.smx)
  if (method === 'GET' && a === 'mix' && b === 'live' && !c) return mix.live(db);
  if (method === 'GET' && a === 'mix' && b === 'recordings' && !c) return mix.recordings(db);
  if (method === 'GET' && a === 'demos' && !b) return cast.list(db, cenv);
  if (method === 'GET' && a === 'mix' && b === 'round' && c && rest[3]) return mix.round(db, c, rest[3]);
  if (a === 'teams' || a === 'prize') {
    const me = await player.authPlayer(raw, env, request);
    return routePrize(db, me, request, url, method, a, b, c, rest[3]);
  }
  if (a === 'me' || a === 'queue' || a === 'qmatch') {
    const me = await player.authPlayer(raw, env, request);
    if (method === 'GET' && a === 'me' && !b) return { account: player.publicAccount(me) };
    if (method === 'GET' && a === 'queue' && !b) return queue.state(db, cenv, me);
    if (method === 'POST' && a === 'queue' && b === 'join') return queue.join(db, cenv, me);
    if (method === 'POST' && a === 'queue' && b === 'leave') return queue.leave(db, me);
    if (method === 'POST' && a === 'qmatch' && b && c === 'pick') return queue.pick(db, cenv, me, b, await readBody(request));
    if (method === 'POST' && a === 'qmatch' && b && c === 'chat') return queue.chat(db, me, b, await readBody(request));
    if (method === 'POST' && a === 'qmatch' && b && c === 'spectate') return queue.spectate(db, cenv, me, b);
    if (method === 'POST' && a === 'qmatch' && b && c === 'ban') return queue.ban(db, cenv, me, b, await readBody(request));
  }
  throw new HttpError(404, 'Not found.');
}

async function route(request, env, db) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';
  const method = request.method;
  const parts = path.split('/').filter(Boolean); // ['api', ...]
  if (parts[0] !== 'api') throw new HttpError(404, 'Not found.');
  const [, a, b, c, d, e, f] = parts;
  if (a === 'csgo') return routeCsgo(request, env, db, url, method, parts.slice(2));

  // Public
  if (method === 'GET' && a === 'health') return { ok: true, version: 1 };
  if (method === 'GET' && ['home', 'matches', 'players', 'ranked', 'duel'].includes(a)) {
    // Rate any finished mixes first, so every page shows current ratings.
    try {
      await processPending(db);
    } catch (err) {
      console.error('ranked update failed', err);
    }
  }
  if (method === 'GET' && a === 'home' && !b) return pub.home(db, env);
  if (method === 'GET' && a === 'matches' && !b) return pub.matches(db);
  if (method === 'GET' && a === 'matches' && b) return pub.match(db, decodeURIComponent(b));
  if (method === 'GET' && a === 'players' && !b) return pub.players(db, url.searchParams.get('q'));
  if (method === 'GET' && a === 'players' && b && c === 'matches') return profile.history(db, decodeURIComponent(b), url.searchParams.get('from'));
  if (method === 'GET' && a === 'players' && b) return pub.player(db, decodeURIComponent(b));
  if (method === 'GET' && a === 'ranked' && !b) return pub.ranked(db, url.searchParams.get('side'));
  if (method === 'GET' && a === 'duel' && !b) return pub.duel(db);
  if (method === 'GET' && a === 'live' && !b) return pub.liveMix(db);
  if (method === 'GET' && a === 'tj' && !b) return tj.overview(db);
  if (method === 'GET' && a === 'tj' && b === 'tricks' && c) return tj.trick(db, decodeURIComponent(c));
  if (method === 'GET' && a === 'tj' && b === 'replay' && c) return tj.replay(db, decodeURIComponent(c));
  if (method === 'GET' && a === 'tj' && b === 'live' && !c) return tj.liveFeed(db);
  if (method === 'GET' && a === 'mix' && b === 'live' && !c) return mix.live(db);
  if (method === 'GET' && a === 'mix' && b === 'recordings' && !c) return mix.recordings(db);
  if (method === 'GET' && a === 'mix' && b === 'round' && c && d) return mix.round(db, c, d);
  if (method === 'GET' && a === 'tj' && b === 'ranked' && !c) return tj.ranked(db);

  // Steam sign-in for players (the client opens /auth/steam/start in a window)
  if (method === 'GET' && a === 'auth' && b === 'steam' && c === 'start') return player.steamStart(request);
  if (method === 'GET' && a === 'auth' && b === 'steam' && c === 'return') return player.steamReturn(db, env, request);
  if (method === 'GET' && a === 'auth' && b === 'steam' && c === 'done') return player.steamDone();
  // Sign in with your phone (for computers that can't open Steam)
  if (method === 'POST' && a === 'auth' && b === 'pair' && !c) return player.pairStart(db, request);
  if (method === 'POST' && a === 'auth' && b === 'out' && !c) return player.signOut(request);
  if (method === 'POST' && a === 'auth' && b === 'pair' && c === 'poll') return player.pairPoll(db, env, await readBody(request));
  if (method === 'POST' && a === 'auth' && b === 'pair' && c === 'confirm') return player.pairConfirm(db, env, request);

  // Live Gameplay chat: signed-in players write to the Trick Jump server
  if (method === 'POST' && a === 'tj' && b === 'chat' && !c) {
    const me = await player.authPlayer(db, env, request);
    return tj.sendChat(db, me, await readBody(request));
  }

  // Trick creator: trigger shapes, save a trick (TAdmins) or ask for one (everyone else), accept/deny requests
  if (a === 'tjcreate') {
    const me = await player.authPlayer(db, env, request);
    if (method === 'GET' && !b) return tjcreator.info(db, me);
    if (method === 'GET' && b === 'triggers' && !c) return tjcreator.triggerShapes(db, me);
    if (method === 'POST' && b === 'tricks' && !c) return tjcreator.saveTrick(db, me, await readBody(request));
    if (method === 'GET' && b === 'tricks' && c) return tjcreator.trickStatus(db, me, c);
    if (method === 'GET' && b === 'requests' && !c) return tjcreator.requests(db, me);
    if (method === 'POST' && b === 'requests' && c && (d === 'accept' || d === 'deny')) return tjcreator.decide(db, me, c, d, await readBody(request));
    throw new HttpError(404, 'Not found.');
  }

  // Your own CS:GO HUD design
  if (a === 'hud' && !b) {
    const me = await player.authPlayer(db, env, request);
    if (method === 'GET') return hud.mine(db, me);
    if (method === 'POST') return hud.save(db, me, await readBody(request));
    throw new HttpError(404, 'Not found.');
  }

  // Your own profile: bio and links
  if (a === 'profile') {
    const me = await player.authPlayer(db, env, request);
    if (method === 'GET' && !b) return profile.mine(db, me);
    if (method === 'POST' && !b) return profile.save(db, me, await readBody(request));
    if (method === 'POST' && b && c === 'clear') return profile.clear(db, me, decodeURIComponent(b));
    throw new HttpError(404, 'Not found.');
  }

  // Home page chat
  if (a === 'hub' && b === 'chat') {
    const me = await player.authPlayer(db, env, request);
    if (method === 'GET' && !c) return hub.messages(db, me, url.searchParams.get('after'));
    if (method === 'POST' && !c) return hub.send(db, me, await readBody(request));
    if (method === 'POST' && c && d === 'delete') return hub.remove(db, me, c);
    throw new HttpError(404, 'Not found.');
  }

  // Signed-in players: queue and queue mixes
  if (a === 'teams' || a === 'prize') {
    const me = await player.authPlayer(db, env, request);
    return routePrize(db, me, request, url, method, a, b, c, d);
  }

  // KAYTOS Scan: begin and end are called by the program, the rest by the page
  if (a === 'scan') {
    if (method === 'POST' && b === 'begin' && !c) return scan.begin(db, await scan.body(request, 4000), await scan.ipHash(request));
    if (method === 'POST' && b === 'step' && !c) return scan.step(db, await scan.body(request, 1000));
    if (method === 'POST' && b === 'end' && !c) return scan.end(db, await scan.body(request, 260000));
    if (method === 'GET' && !b) return scan.list(db, url.searchParams.get('q'), url.searchParams.get('page'), await player.authPlayer(db, env, request).catch(() => null));
    if (method === 'GET' && b === 'player' && c) return scan.ofPlayer(db, decodeURIComponent(c));
    if (method === 'GET' && /^\d+$/.test(b) && !c) return scan.one(db, await player.authPlayer(db, env, request).catch(() => null), b);
    const me = await player.authPlayer(db, env, request);
    if (method === 'POST' && b === 'code' && !c) return scan.newCode(db, me);
    if (method === 'GET' && /^\d+$/.test(b || '') && c === 'proof') return scan.proof(db, me, b);
    if (method === 'POST' && /^\d+$/.test(b || '') && c === 'mark') return scan.mark(db, me, b, await readBody(request));
    throw new HttpError(404, 'Not found.');
  }

  // the Checker: ?game=cs16 for the 1.6 server
  if (method === 'GET' && a === 'check' && !b) return check.list(db, url.searchParams.get('q'), url.searchParams.get('game'));
  if (method === 'GET' && a === 'check' && b && !c) return check.check(db, decodeURIComponent(b), url.searchParams.get('game'));
  if (method === 'GET' && a === 'me' && !b) return player.meKeep(db, env, request);
  if (a === 'me' || a === 'queue' || a === 'qmatch') {
    const me = await player.authPlayer(db, env, request);
    if (method === 'GET' && a === 'me' && !b) return { account: player.publicAccount(me) };
    if (method === 'GET' && a === 'queue' && !b) return queue.state(db, env, me);
    if (method === 'POST' && a === 'queue' && b === 'join') return queue.join(db, env, me);
    if (method === 'POST' && a === 'queue' && b === 'leave') return queue.leave(db, me);
    if (method === 'POST' && a === 'qmatch' && b && c === 'pick') return queue.pick(db, env, me, b, await readBody(request));
    if (method === 'POST' && a === 'qmatch' && b && c === 'chat') return queue.chat(db, me, b, await readBody(request));
    if (method === 'POST' && a === 'qmatch' && b && c === 'spectate') return queue.spectate(db, env, me, b);
    if (method === 'POST' && a === 'qmatch' && b && c === 'ban') return queue.ban(db, env, me, b, await readBody(request));
    throw new HttpError(404, 'Not found.');
  }

  // Inventory + trading
  if (method === 'POST' && a === 'inv' && b === 'motd' && !c) return items.motdLogin(db, env, await readBody(request));
  if (method === 'GET' && a === 'inv' && b === 'u' && c) return items.publicInventory(db, decodeURIComponent(c));
  if (method === 'GET' && a === 'inv' && b === 'catalog' && !c) return { catalog: items.catalog() };
  if (a === 'inv' || a === 'trades') {
    const me = await player.authPlayer(db, env, request);
    if (method === 'GET' && a === 'inv' && !b) return items.inventory(db, me);
    if (method === 'POST' && a === 'inv' && b === 'equip') return items.equip(db, me, await readBody(request));
    if (method === 'GET' && a === 'trades' && !b) return items.trades(db, me);
    if (method === 'POST' && a === 'trades' && !b) return items.tradeStart(db, me, await readBody(request));
    if (method === 'GET' && a === 'trades' && b && !c) return items.tradeGet(db, me, b);
    if (method === 'POST' && a === 'trades' && b && c === 'items') return items.tradeItems(db, me, b, await readBody(request));
    if (method === 'POST' && a === 'trades' && b && c === 'ready') return items.tradeReady(db, me, b, await readBody(request));
    if (method === 'POST' && a === 'trades' && b && c === 'accept') return items.tradeAccept(db, me, b, await readBody(request));
    if (method === 'POST' && a === 'trades' && b && c === 'cancel') return items.tradeCancel(db, me, b);
    throw new HttpError(404, 'Not found.');
  }

  // Signed-in players: friends and private chat
  if (a === 'friends') {
    const me = await player.authPlayer(db, env, request);
    if (method === 'GET' && !b) return friends.list(db, me);
    if (method === 'GET' && b === 'search') return friends.search(db, me, url.searchParams.get('q'));
    if (method === 'POST' && b === 'request') return friends.request(db, me, await readBody(request));
    if (method === 'POST' && b === 'accept') return friends.accept(db, me, await readBody(request));
    if (method === 'POST' && b === 'remove') return friends.remove(db, me, await readBody(request));
    if (method === 'GET' && b === 'chat' && c) return friends.messages(db, me, decodeURIComponent(c), url.searchParams.get('after'));
    if (method === 'POST' && b === 'chat' && c) return friends.send(db, me, decodeURIComponent(c), await readBody(request));
    throw new HttpError(404, 'Not found.');
  }

  // Setup + login
  if (a === 'setup' && method === 'GET') return adm.setupStatus(db, env);
  if (a === 'setup' && method === 'POST') return adm.setupOwner(db, env, await readBody(request));
  if (a === 'login' && method === 'POST') return adm.login(db, env, await readBody(request));

  if (a !== 'admin') throw new HttpError(404, 'Not found.');
  const user = await adm.authUser(db, env, request);

  if (method === 'GET' && b === 'me') return { user: { id: user.id, username: user.username, role: user.role } };
  if (method === 'GET' && b === 'overview') return adm.overview(db, user);
  if (method === 'POST' && b === 'kick') return adm.kick(db, user, await readBody(request));
  if (method === 'POST' && b === 'slay') return adm.slay(db, user, await readBody(request));
  if (method === 'POST' && b === 'ban') return adm.ban(db, user, await readBody(request));
  if (method === 'POST' && b === 'unban') return adm.unban(db, user, await readBody(request));
  if (method === 'POST' && b === 'map') return adm.changeMap(db, user, await readBody(request));
  if (method === 'GET' && b === 'bans') return adm.bans(db, user);
  if (method === 'GET' && b === 'history') return adm.history(db, user, url.searchParams.get('limit'));
  if (method === 'GET' && b === 'commands' && c) return adm.commandStatus(db, user, c);
  if (method === 'GET' && b === 'settings') return adm.settings(db, user);
  if (method === 'POST' && b === 'settings') return adm.saveSettings(db, user, await readBody(request));
  if (method === 'POST' && b === 'ratings' && c === 'reset') return adm.resetRanked(db, user);
  if (method === 'POST' && b === 'qmatch' && c === 'cancel') return adm.cancelQueueMix(db, user);
  // CS:GO server: address, queue map pool, cancel a stuck CS:GO queue mix.
  // Players, bans, whitelist, in-game admins and commands of the CS:GO server: the same panel on the cg_ tables.
  if (b === 'csgo') {
    const g = gameDb(db, 'csgo');
    if (method === 'GET' && c === 'settings') return adm.csgoSettings(g, user);
    if (method === 'POST' && c === 'settings') return adm.saveCsgoSettings(g, user, await readBody(request));
    if (method === 'POST' && c === 'qmatch' && d === 'cancel') return adm.cancelQueueMix(g, user);
    if (method === 'GET' && c === 'overview' && !d) return adm.overview(g, user);
    if (method === 'POST' && c === 'kick' && !d) return adm.kick(g, user, await readBody(request));
    if (method === 'POST' && c === 'slay' && !d) return adm.slay(g, user, await readBody(request));
    if (method === 'POST' && c === 'ban' && !d) return adm.ban(g, user, await readBody(request));
    if (method === 'POST' && c === 'unban' && !d) return adm.unban(g, user, await readBody(request));
    if (method === 'POST' && c === 'map' && !d) return adm.changeMap(g, user, await readBody(request));
    if (method === 'GET' && c === 'bans' && !d) return adm.bans(g, user);
    if (method === 'GET' && c === 'commands' && d) return adm.commandStatus(g, user, d);
    if (method === 'POST' && c === 'ratings' && d === 'reset') return adm.resetRanked(g, user);
    if (c === 'whitelist') {
      if (method === 'GET' && !d) return adm.whitelist(g, user);
      if (method === 'POST' && !d) return adm.whitelistAdd(g, user, await readBody(request));
      if (method === 'DELETE' && d) return adm.whitelistRemove(g, user, d);
    }
    if (c === 'admins') {
      if (method === 'GET' && !d) return adm.admins(g, user);
      if (method === 'POST' && !d) return adm.adminAdd(g, user, await readBody(request));
      if (method === 'DELETE' && d) return adm.adminRemove(g, user, d);
    }
    throw new HttpError(404, 'Not found.');
  }
  if (b === 'tj') {
    if (method === 'GET' && !c) return adm.tjOverview(db, user);
    if (method === 'POST' && c === 'map' && !d) return adm.tjChangeMap(db, user, await readBody(request));
    if (method === 'GET' && c === 'commands' && d) return adm.tjCommandStatus(db, user, d);
    if (method === 'POST' && c === 'admins' && !d) return adm.tjAdminAdd(db, user, await readBody(request));
    if (method === 'DELETE' && c === 'admins' && d) return adm.tjAdminRemove(db, user, d);
    if (method === 'POST' && c === 'hats' && !d) return adm.tjHatAdd(db, user, await readBody(request));
    if (method === 'DELETE' && c === 'hats' && d && e) return adm.tjHatRemove(db, user, d, e);
    if (method === 'GET' && c === 'items' && !d) return adm.tjItems(db, user);
    if (method === 'DELETE' && c === 'items' && d) return adm.tjItemRemove(db, user, d);
    if (method === 'POST' && c === 'trades' && d && e === 'revert') return adm.tjTradeRevert(db, user, d);
    if (method === 'GET' && c === 'tricks' && d && !e) return adm.tjTrick(db, user, d);
    if (method === 'DELETE' && c === 'tricks' && d && !e) return adm.tjTrickDelete(db, user, d);
    if (method === 'DELETE' && c === 'tricks' && d && e === 'replay' && !f) return adm.tjReplayDelete(db, user, d);
    if (method === 'DELETE' && c === 'tricks' && d && e === 'times' && f) return adm.tjTimesDelete(db, user, d, f);
  }

  if (b === 'whitelist') {
    if (method === 'GET' && !c) return adm.whitelist(db, user);
    if (method === 'POST' && !c) return adm.whitelistAdd(db, user, await readBody(request));
    if (method === 'DELETE' && c) return adm.whitelistRemove(db, user, c);
  }
  if (b === 'admins') {
    if (method === 'GET' && !c) return adm.admins(db, user);
    if (method === 'POST' && !c) return adm.adminAdd(db, user, await readBody(request));
    if (method === 'DELETE' && c) return adm.adminRemove(db, user, c);
  }
  if (b === 'users') {
    if (method === 'GET' && !c) return adm.users(db, user);
    if (method === 'POST' && !c) return adm.userAdd(db, user, await readBody(request));
    if (method === 'PATCH' && c) return adm.userUpdate(db, user, c, await readBody(request));
    if (method === 'DELETE' && c) return adm.userRemove(db, user, c);
  }
  throw new HttpError(404, 'Not found.');
}

// The live gameplay feed is asked for every second by everyone watching it:
// answer from one copy per second instead of opening the database each time.
const liveMemos = {};
async function liveCached(env, which = 'tj') {
  const LIVE_KEY = 'https://kaytos.internal/api/' + which + '/live';
  let liveMemo = liveMemos[which] || { at: 0, body: '' };
  const fresh = (body) => new Response(body, { headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' } });
  if (Date.now() - liveMemo.at < 450) return fresh(liveMemo.body);
  const cache = typeof caches !== 'undefined' ? caches.default : null;
  if (cache) {
    const hit = await cache.match(LIVE_KEY).catch(() => null);
    if (hit) {
      const at = Number(hit.headers.get('x-at')) || 0;
      if (Date.now() - at < 450) { liveMemos[which] = liveMemo = { at, body: await hit.text() }; return fresh(liveMemo.body); }
    }
  }
  let db;
  try {
    db = await connect(env);
    const body = JSON.stringify(which === 'mix' ? await mix.live(db) : which === 'bot' ? await bot.live(db) : await tj.liveFeed(db));
    const at = Date.now();
    liveMemos[which] = { at, body };
    if (cache) await cache.put(LIVE_KEY, new Response(body, { headers: { 'content-type': 'application/json', 'cache-control': 'public, max-age=2', 'x-at': String(at) } })).catch(() => {});
    return fresh(body);
  } finally {
    if (db) db.end().catch(() => {});
  }
}

export default {
  async fetch(request, env) {
    const livePath = request.method === 'GET' ? /^\/api\/(tj|mix|bot)\/live\/?$/.exec(new URL(request.url).pathname) : null;
    if (livePath) {
      try { return await liveCached(env, livePath[1]); } catch (err) { console.error(err); return json({ error: 'Could not load the live game.' }, 500); }
    }
    const castPath = new URL(request.url).pathname;
    if (castPath.startsWith('/api/csgo/cast/')) {
      try { return await cast.handle(request, env, castPath, () => connect(env)); } catch (err) { console.error(err); return json({ error: 'Something went wrong on the server.' }, 500); }
    }
    if (/^\/api\/demo16(\/|$)/.test(castPath)) {
      if (!env.DEMOS16) return json({ error: 'Not found.' }, 404);
      try { return await demo16.handle(request, env, castPath); } catch (err) { console.error(err); return json({ error: 'Something went wrong on the server.' }, 500); }
    }
    let db;
    try {
      db = await connect(env);
      await ensureSchema(db);
      const out = await route(request, env, db);
      return out instanceof Response ? out : json(out);
    } catch (err) {
      if (err instanceof HttpError) return json({ error: err.message }, err.status);
      console.error(err);
      const text = String(err && err.message);
      const dbProblem = /ECONNREFUSED|ETIMEDOUT|ENOTFOUND|connect|Access denied|handshake|socket|closed/i.test(text)
        || /^(ER_|E[A-Z]+$|PROTOCOL_)/.test(String(err && err.code));
      // Only the error code is returned (never addresses or passwords), to make setup problems easy to spot.
      return json({
        error: dbProblem ? 'Could not reach the database.' : 'Something went wrong on the server.',
        code: String((err && (err.code || err.name)) || 'unknown').slice(0, 40)
      }, 500);
    } finally {
      if (db) db.end().catch(() => {});
    }
  }
};
