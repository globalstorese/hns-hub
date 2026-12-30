// The Checker page: how exactly a player hops, gstrafes and stabs on our servers. CS:GO: next to the server's bots
// (kaytos_check.smx counts into cg_check). CS 1.6: next to the Checker's own bots, which do all of it perfectly
// (KaytosCheckBot.amxx, counted by KaytosCheck.amxx into kt_check). It says what looks human and what does not, and why. It is a hint for
// people to look closer, never a proof, and nothing happens to a player because of it.
import { HttpError, now } from './db.js';
import { normalSteam } from './player.js';
import { avatarsFor } from './avatars.js';

// what a step of the game is called, how long it is, and who the machine is that he is compared with
const GO = { name: 'CS:GO', t: 'cg_', step: 'tick', ms: 1000 / 128, who: 'the bots', reach: (p) => `the bots reach ${p || 97}%` };
const OLD = { name: 'CS 1.6', t: 'kt_', step: 'frame', ms: 10, who: 'the bot', reach: (p) => `the bot reaches ${p || 100}%` };
export const gameOf = (g) => (g === 'cs16' ? OLD : GO);
const sec = (g, n) => Math.round(n * g.ms);
export const MIN = { bhop: 40, gs: 40, stab: 25, strafe: 3000 };       // strafe: frames in the air, 3000 = 30 seconds at 100 fps
const DAYS = 60;

const pct = (a, b) => (b ? Math.round(1000 * a / b) / 10 : 0);
// the lowest share that still fits what was counted (95 %): few tries prove little
export function low(k, n) {
  if (!n) return 0;
  const z = 1.96, p = k / n, d = 1 + z * z / n;
  return Math.max(0, (p + z * z / (2 * n) - z * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n))) / d);
}
const word = { bhop: ['bhop', 'bhops', 'jump'], gs: ['gstrafe', 'gstrafes', 'duck'] };

// one row of numbers (key -> count) to what the page shows of bhops (base 0) or gstrafes (base 40)
export function moves(c, b) {
  const g = (k) => c[b + k] || 0, n = g(0), perfect = g(1), ground = [1, 2, 3, 4, 5, 6, 7, 8].map(g), miss = g(9), windows = g(12);
  const gaps = [13, 14, 15, 16, 17, 18, 19, 20].map(g), gapN = g(21), top = Math.max(...gaps);
  return {
    n, perfect, pct: pct(perfect, n), ground, miss, solo: g(10), soloPct: pct(g(10), perfect), presses: windows ? Math.round(10 * g(11) / windows) / 10 : 0,
    even: pct(top, gapN), evenGap: gapN ? gaps.indexOf(top) + 2 : 0, gapN, off: [22, 23, 24, 25, 26, 27, 28, 29, 30].map(g), streak: c[200 + (b ? 1 : 0)] || 0
  };
}
export function stabs(c) {
  const g = (k) => c[k] || 0, react = [83, 84, 85, 86, 87, 88, 89, 90].map(g), n = g(80), fresh = g(91), fast = react[0] + react[1] + react[2];
  return { n, hits: Math.min(g(81), n || g(81)), early: g(82), react, fresh, fast, fastPct: pct(fast, fresh), snaps: g(92), back: g(93), aim: n ? Math.round(g(94) / n) / 10 : 0, edge: pct(g(95), n), onBody: pct(g(96), n) };
}
// air strafes (CS 1.6): how close every frame in the air came to the best angle, and how the A/D switch and the mouse go together
export function strafes(c) {
  const g = (k) => c[k] || 0, n = g(120), angle = [124, 125, 126, 127, 128, 129, 130].map(g), turn = [132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144].map(g), t = g(145);
  return { n, sync: pct(g(121), n), gain: pct(g(122), g(123)), exact: pct(angle[0] + angle[1], n), angle, turn, turns: t, same: pct(turn[6], t), switches: g(149), nokey: g(146), nokeyPct: pct(g(146), g(148)), binds: pct(g(147), g(148)) };
}
export function link(c) {
  const s = c[100] || 0;
  return { secs: s, ping: s ? Math.round((c[101] || 0) / s) : null, loss: s ? Math.round((c[102] || 0) / s) / 10 : 0, worst: c[202] || 0 };
}

const LEVEL = [
  { id: 'human', from: 0, label: 'Looks human' },
  { id: 'good', from: 25, label: 'Very good, still human' },
  { id: 'odd', from: 50, label: 'Unusual' },
  { id: 'bot', from: 75, label: 'Very bot-like' }
];
const level = (s) => [...LEVEL].reverse().find((l) => s >= l.from);

export function judgeMoves(kind, m, bot, net, was, g = GO) {
  const [one, many, key] = word[kind], r = [], need = MIN[kind];
  const bad = (text) => r.push({ kind: 'bad', text }), ok = (text) => r.push({ kind: 'ok', text }), info = (text) => r.push({ kind: 'info', text });
  if (m.n < need) return { ready: false, need, have: m.n, score: 0, label: 'Not enough yet', id: 'none', reasons: [{ kind: 'info', text: `${m.n} of ${need} ${many} counted so far. With fewer than that, luck counts for too much.` }] };
  let s = 0;
  const lo = 100 * low(m.perfect, m.n);
  if (lo >= 88) { s += 45; bad(`${m.pct}% of ${m.n} ${many} are perfect. The window is one ${g.step}, ${g.ms.toFixed(1)} ms, and ${g.reach(bot.pct)}.`); }
  else if (lo >= 75) { s += 32; bad(`${m.pct}% perfect over ${m.n} tries is close to ${g.who} (${bot.pct || (g === GO ? 97 : 100)}%).`); }
  else if (lo >= 60) { s += 18; info(`${m.pct}% perfect is a lot for a window of ${g.ms.toFixed(1)} ms.`); }
  else if (m.pct < 45) ok(`Only ${m.pct}% are perfect. The rest come early or late, as they do with a human hand.`);
  else ok(`${m.pct}% perfect is good, and there are still plenty of misses.`);

  // one single press that always fits: nobody's hand is that exact
  const solo = 100 * low(m.solo, m.perfect);
  if (m.pct >= 55 && m.perfect >= 20 && solo >= 65) {
    s += 38; bad(`${m.soloPct}% of the perfect ones come from one single ${key} press. A hand is off by about 10 to 15 ms, so one press hits a window of ${g.ms.toFixed(1)} ms about every third or fourth time.`);
  } else if (m.presses >= 3 && !(m.even >= 88 && m.gapN >= 60)) { s -= 15; ok(`${m.presses} ${key} presses per landing, unevenly spaced. That is how a scroll wheel looks, and it makes many perfect ones possible.`); }
  // presses like a clock: a script that taps the key by itself
  if (m.gapN >= 60 && m.presses >= 3 && m.even >= 88) {
    s += m.even >= 95 ? 45 : 30; bad(`The ${key} presses come like a clock: ${m.even}% exactly ${m.evenGap} ${g.step}s apart. A wheel or a finger is never that even, a script is.`);
  }
  if (m.streak >= 25 && m.pct >= 70) { s += 12; bad(`${m.streak} perfect ones in a row was the longest run.`); }
  else if (m.streak >= 8) info(`Longest run of perfect ones: ${m.streak}.`);
  if (was && was.n >= need && m.n >= need && m.pct - was.pct >= 35 && m.pct >= 65) { s += 15; bad(`It jumped from ${was.pct}% before to ${m.pct}% in the last days. Practice goes slower than that.`); }
  if (m.miss + m.ground.slice(4).reduce((a, x) => a + x, 0) === 0 && m.n >= 80) { s += 8; bad(`Not a single clear miss in ${m.n} tries.`); }
  connection(net, info);
  s = Math.max(0, Math.min(99, s));
  const out = done(s, r, m.n, need);
  if (out.id === 'human' && m.pct >= 60) Object.assign(out, { id: 'good', label: 'Very good, still human' });
  return out;
}

export function judgeStabs(m, bot, net, g = GO) {
  const r = [], need = MIN.stab, bad = (text) => r.push({ kind: 'bad', text }), ok = (text) => r.push({ kind: 'ok', text }), info = (text) => r.push({ kind: 'info', text });
  if (m.n < need) return { ready: false, need, have: m.n, score: 0, label: 'Not enough yet', id: 'none', reasons: [{ kind: 'info', text: `${m.n} of ${need} stabs near an enemy counted so far.` }] };
  let s = 0;
  const fast = 100 * low(m.fast, m.fresh);
  if (m.fresh < 15) info(`Only ${m.fresh} stabs where the enemy had just come within reach, so the timing says little yet.`);
  else if (fast >= 60) { s += 48; bad(`${m.fastPct}% of the stabs come within 2 ${g.step}s (${sec(g, 2)} ms) after the enemy gets into reach. People need about 150 to 250 ms to react, and guessing it right hits that only now and then.`); }
  else if (fast >= 40) { s += 28; bad(`${m.fastPct}% of the stabs come within ${sec(g, 2)} ms after the enemy gets into reach. Good timing does that sometimes, rarely this often.`); }
  else ok(`The stabs are spread out in time: ${m.fastPct}% come right when the enemy gets into reach, the others earlier or later.`);
  const early = pct(m.early, m.n);
  if (m.n >= 30 && early < 3 && m.fresh >= 15) { s += 14; bad(`Almost never too early: ${m.early} of ${m.n} stabs were out of reach. Someone who guesses stabs too early quite often.`); }
  else if (early >= 8) { s -= 10; ok(`${early}% of the stabs were too early, out of reach. A knife bot does not make that mistake.`); }
  if (m.back >= 3 && pct(m.back, m.n) >= 6) { s += 45; bad(`${m.back} times the view snapped onto the enemy, stabbed, and jumped back to where it was within 3 ${g.step}s. A mouse does not do that by itself.`); }
  else if (pct(m.snaps, m.n) >= 30) { s += 26; bad(`${m.snaps} of ${m.n} stabs had the view turn more than 25° onto the enemy in the last ${sec(g, 2)} ms.`); }
  else if (m.snaps) info(`${m.snaps} quick flicks onto the enemy, which is normal for good players.`);
  if (m.onBody < 60) ok(`The aim is ${m.aim}° beside the enemy on average. A bot is right on him.`);
  connection(net, info, true);
  return done(Math.max(0, Math.min(99, s)), r, m.n, need);
}

// The limits are a first guess: a hand spreads around the best angle, a program sits on it. Look again when real players have been counted.
export function judgeStrafes(m, bot, net, g = OLD) {
  const r = [], need = MIN.strafe, bad = (text) => r.push({ kind: 'bad', text }), ok = (text) => r.push({ kind: 'ok', text }), info = (text) => r.push({ kind: 'info', text });
  if (m.n < need) return { ready: false, need, have: m.n, score: 0, label: 'Not enough yet', id: 'none', reasons: [{ kind: 'info', text: `${Math.floor(m.n * g.ms / 1000)} of ${Math.round(need * g.ms / 1000)} seconds of strafing in the air counted so far.` }] };
  let s = 0;
  if (m.nokey >= 100 && m.nokeyPct >= 2) { s += 75; bad(`${m.nokeyPct}% of the moves in the air came without the key for them being down. With a keyboard that never happens, with a program that moves for him it does.`); }
  else ok('Every move in the air came from a key that was down.');
  if (m.exact >= 80) { s += 60; bad(`${m.exact}% of the frames sit exactly on the best angle, and the bot has ${bot.exact || 100}%. A mouse hand drifts around it.`); }
  else if (m.exact >= 60) { s += 35; bad(`${m.exact}% of the frames sit exactly on the best angle. That is a lot for a mouse hand.`); }
  else if (m.exact >= 45) { s += 12; info(`${m.exact}% of the frames sit exactly on the best angle, which is a lot.`); }
  else ok(`${m.exact}% of the frames sit exactly on the best angle. The rest is a little beside it, as with a mouse hand.`);
  if (m.turns < 60) info(`Only ${m.turns} strafe switches in the air so far, so their timing says little yet.`);
  else if (m.same >= 85) { s += 45; bad(`${m.same}% of the strafe switches have key and view turning in the same ${g.step}. Two hands are never that together.`); }
  else if (m.same >= 65) { s += 20; bad(`${m.same}% of the strafe switches have key and view turning in the same ${g.step}, which is a lot for two hands.`); }
  else ok(`Key and mouse change sides at slightly different times: ${m.same}% in the same ${g.step}.`);
  if (m.gain >= 98.5) { s += 15; bad(`He gets ${m.gain}% of all the speed there is to win.`); } else info(`He gets ${m.gain}% of all the speed there is to win.`);
  if (m.binds >= 5) info(`${m.binds}% of the time he turns with a key (+left / +right), not with the mouse. That turns very evenly.`);
  if (net.ping != null) info(`Ping ${net.ping} ms: does not move these numbers.`);
  return done(Math.max(0, Math.min(99, s)), r, m.n, need);
}

function connection(net, info, stab) {
  if (net.ping == null) return;
  if (net.ping >= 100 || net.loss >= 2) info(`Ping ${net.ping} ms${net.loss >= 1 ? `, ${net.loss}% loss` : ''}. ${stab ? 'The server looks at the enemy where he was on the player\'s own screen, so ping is already taken out.' : 'Every command says itself when it was pressed, so ping does not move these numbers.'} A bad line makes timing worse, it never makes it perfect.`);
  else info(`Ping ${net.ping} ms: already taken out of these numbers.`);
}
function done(score, reasons, n, need) {
  const l = level(score);
  const order = { bad: 0, ok: 1, info: 2 };
  if (score >= 50) order.ok = 1; else { order.ok = 0; order.bad = 1; }
  reasons.sort((a, b) => order[a.kind] - order[b.kind]);
  return { ready: true, score, id: l.id, label: l.label, sure: n >= need * 6 ? 'high' : n >= need * 2.5 ? 'medium' : 'low', reasons };
}

export function overall(parts, g = GO) {
  const ready = parts.filter((p) => p.ready);
  if (!ready.length) return { id: 'none', label: 'Not enough yet', score: 0, text: `Play a while on the ${g.name} server and look again. Every bhop, gstrafe and stab there is counted.` };
  const top = ready.reduce((a, b) => (b.score > a.score ? b : a)), l = top.score < 25 && ready.some((p) => p.id === 'good') ? LEVEL[1] : level(top.score);
  const what = { human: 'Nothing here looks like a script. The numbers have the mistakes a human makes.', good: 'Strong numbers, and they still have the mistakes a human makes.',
    odd: 'Some of this is hard to do by hand. It can still be real, so somebody should watch him play.', bot: 'This looks more like a script than like a hand. It is no proof: an admin should watch him play before anything happens.' }[l.id];
  return { id: l.id, label: l.label, score: top.score, text: what };
}

// CS 1.6, only until the bots have been measured: once, in the right frame, every time
const SCRIPT = { 0: 100, 1: 100, 10: 100, 11: 100, 12: 100, 26: 100, 40: 100, 41: 100, 50: 100, 51: 100, 52: 100, 66: 100 };
function sum(rows) { const c = {}; for (const r of rows) { const k = Number(r.k), n = Number(r.n); c[k] = k >= 200 ? Math.max(c[k] || 0, n) : (c[k] || 0) + n; } return c; }
const NONE = (err) => { if (/doesn't exist|ER_NO_SUCH_TABLE/i.test(String(err && (err.message + err.code)))) return [[]]; throw err; };

export async function list(db, query, game) {
  const T = gameOf(game).t;
  const q = String(query || '').trim().slice(0, 64);
  const like = '%' + q.replace(/[\\%_]/g, (c) => '\\' + c) + '%', id = normalSteam(q);
  const [rows] = await db.query(`SELECT w.steamid, w.name, w.updated, SUM(IF(c.k IN (0, 40, 80), c.n, 0)) AS n FROM ${T}check_who w JOIN ${T}check c ON c.steamid = w.steamid
    WHERE w.steamid <> 'BOT' ${q ? 'AND (w.name LIKE ? OR w.steamid = ?)' : ''} GROUP BY w.steamid, w.name, w.updated ORDER BY w.updated DESC LIMIT 12`, q ? [like, id || '-'] : []).catch(NONE);
  const found = rows.map((r) => ({ id: r.steamid, name: r.name || 'Player', n: Number(r.n) }));
  // known on the site, but nothing counted yet
  if (q && found.length < 8) {
    const [more] = await db.query(`SELECT steamid, name FROM ${T}players WHERE name LIKE ? OR steamid = ? ORDER BY last_seen DESC LIMIT 8`, [like, id || '-']).catch(NONE);
    const [acc] = await db.query("SELECT steamid, name FROM kt_accounts WHERE name <> '' AND (name LIKE ? OR steamid = ?) ORDER BY last_login DESC LIMIT 8", [like, id || '-']).catch(NONE);
    for (const r of [...more, ...acc]) if (!found.some((f) => f.id === r.steamid)) found.push({ id: r.steamid, name: r.name || 'Player', n: 0 });
    found.length = Math.min(found.length, 12);
  }
  const pics = await avatarsFor(db, found.map((f) => f.id), 6).catch(() => ({}));
  for (const f of found) f.avatar = pics instanceof Map ? pics.get(f.id) || '' : pics[f.id] || '';
  return { players: found };
}

export async function check(db, steamid, game) {
  const base = gameOf(game), T = base.t;
  const id = normalSteam(steamid);
  if (!id) throw new HttpError(400, 'This is not a SteamID.');
  const day = Math.floor(now() / 86400);
  const [rows] = await db.query(`SELECT steamid, day, k, n FROM ${T}check WHERE steamid = ? AND day > ?`, [id, day - DAYS]).catch(NONE);
  const [bots] = await db.query(`SELECT k, IF(k >= 200, MAX(n), SUM(n)) AS n FROM ${T}check WHERE steamid = 'BOT' AND day > ? GROUP BY k`, [base === OLD ? 0 : day - 14]).catch(NONE);
  const [[who]] = await db.query(`SELECT name, updated FROM ${T}check_who WHERE steamid = ?`, [id]).catch(() => [[null]]);
  const [[pl]] = await db.query(`SELECT name FROM ${T}players WHERE steamid = ?`, [id]).catch(() => [[null]]);
  const [[acc]] = await db.query('SELECT name, avatar FROM kt_accounts WHERE steamid = ?', [id]).catch(() => [[null]]);
  if (!who && !pl && !acc) throw new HttpError(404, `This player has not been on the ${base.name} server yet.`);
  const all = sum(rows), bot = base === OLD && !bots.length ? SCRIPT : sum(bots), net = link(all);
  // 1.6: how long his frames really were
  const G = base === OLD && all[105] ? { ...OLD, ms: Math.min(40, Math.max(1, all[104] / all[105])) } : base;
  // the last three days he played against everything before
  const days = [...new Set(rows.map((r) => Number(r.day)))].sort((a, b) => b - a), cut = days[2] == null ? 0 : days[2];
  const recent = sum(rows.filter((r) => Number(r.day) >= cut)), before = sum(rows.filter((r) => Number(r.day) < cut));
  const build = (kind, b) => { const m = moves(all, b), bm = moves(bot, b), nw = moves(recent, b), old = moves(before, b); const use = old.n >= MIN[kind] && nw.n >= MIN[kind] && nw.pct > m.pct + 5 ? nw : m; return { you: use, bot: bm, judge: judgeMoves(kind, use, bm, net, use === nw ? old : null, G), recent: use === nw && use !== m }; };
  const bhop = build('bhop', 0), gs = build('gs', 40), st = { you: stabs(all), bot: stabs(bot) };
  st.judge = judgeStabs(st.you, st.bot, net, G);
  const strafe = base === OLD ? { you: strafes(all), bot: strafes(bot) } : null;
  if (strafe) strafe.judge = judgeStrafes(strafe.you, strafe.bot, net, G);
  const pics = await avatarsFor(db, [id], 1).catch(() => ({}));
  return {
    player: { id, name: (who && who.name) || (acc && acc.name) || (pl && pl.name) || 'Player', avatar: (pics instanceof Map ? pics.get(id) : pics[id]) || (acc && acc.avatar) || '', updated: who ? Number(who.updated) : 0 },
    game: base === OLD ? 'cs16' : 'csgo', ms: Math.round(G.ms * 10) / 10, net, days: days.length, overall: overall([bhop.judge, gs.judge, st.judge, ...(strafe ? [strafe.judge] : [])], G), bhop, gs, stab: st, strafe
  };
}
