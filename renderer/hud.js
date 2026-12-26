'use strict';
// HUD designer (#/hud): what the CS:GO server shows you while you move - speed, pre, keys, jump stats.
// You move and colour the parts on a picture of the game; it is saved with your account and the
// server (kaytos_hud.smx) shows it in your game a few seconds later. The design is one line of text.

const HUD_PARTS = [
  ['sp', 'Speed', 'How fast you move right now'],
  ['pr', 'Pre', 'Your speed when you jumped'],
  ['ky', 'Keys', 'W A S D, jump and duck'],
  ['di', 'Jump distance', 'Your last jump on flat ground'],
  ['st', 'Strafes', 'Strafes in your last jump'],
  ['sy', 'Sync', 'How much of it gained speed'],
  ['mx', 'Max speed', 'Top speed of your last jump'],
  ['gs', 'Gstrafe', 'Hops in a row'],
  ['bj', 'Best jump', 'Longest since you joined'],
  ['hg', 'Jump height', 'How high your last jump went'],
  ['gn', 'Gain', 'Speed you won in your last jump'],
  ['bh', 'Perfect bhops', 'Perfect bunny hops in a row'],
  ['br', 'Speed bar', 'Fills up as you go faster'],
  ['tp', 'Top speed', 'Fastest since you joined'],
  ['cl', 'Clock', 'Swedish time'],
  ['pg', 'Ping', 'Your connection to the server'],
  ['hp', 'Health', 'Your life'],
  ['sc', 'Score', 'Rounds won, T and CT'],
  ['rt', 'Round time', 'What is left of the round'],
  ['hi', 'Hide time', 'Seconds until the CTs may run'],
  ['wa', 'Watching you', 'Who is looking at you right now'],
  ['ld', 'Ladder speed', 'Fastest on your last ladder'],
  ['al', 'Time alive', 'Since you spawned'],
  ['sb', 'Stabs', 'Your stabs this round'],
  ['sf', 'Strafe bar', 'O in the middle: just right. Left: turn faster. Right: turn slower'],
  ['pa', 'Players left', 'Alive as T and as CT'],
  ['kd', 'Kills and deaths', 'On this map'],
  ['mp', 'Map', 'Name of the map'],
  ['vs', 'Speed upwards', 'How fast you go up or down']
];
// what belongs together on the page
const HUD_GROUPS = [
  ['Speed', 'sp pr br tp vs'],
  ['Jumps', 'di bj hg gn st sy mx sf'],
  ['Hops, ladders and keys', 'bh gs ld ky'],
  ['Round', 'rt hi al sc pa'],
  ['Players', 'hp sb kd wa'],
  ['Other', 'cl pg mp']
].map(([name, ids]) => ({ name, ids: ids.split(' ') }));
const HUD_GAME = ['Radar', 'Health and ammo', 'Weapon list', 'Crosshair', 'Knife in my hand'];
const HUD_NEW = '2;L1;M1;K0;D0;S1;hp,o,3,2,7cf5b0,30,900,;sc,o,1,2,ffffff,500,110,;rt,o,1,3,ffffff,500,70,;hi,o,1,3,ffc94d,500,150,;wa,o,3,1,ffffff,800,300,;ld,o,3,2,5ac8ff,560,640,;al,o,3,2,ffffff,900,140,;sb,o,3,2,ff8a3d,900,180,;sf,o,1,2,ffffff,500,560,;pa,o,3,2,ffffff,500,30,;kd,o,3,2,ffffff,900,220,;mp,o,3,1,ffffff,30,30,;vs,o,3,2,b48cff,560,680,';
const HUD_MY_LOOKS = 5;
const HUD_WORD = { pr: 'Pre', di: 'Jump', st: 'Strafes', sy: 'Sync', mx: 'Max', gs: 'GS', bj: 'Best', hg: 'Height', gn: 'Gain', bh: 'Bhop', tp: 'Top', pg: 'Ping', hp: 'HP', hi: 'Hide', wa: 'Seen by', ld: 'Ladder', al: 'Alive', sb: 'Stabs', kd: 'KD', vs: 'Up' };
const HUD_LOOKS = {
  Clean: '2;L1;M1;K0;D0;S1;sp,p,1,5,ffffff,500,700,;pr,p,2,3,ffc94d,500,750,;ky,o,3,2,ffffff,500,800,;di,o,2,3,d6ff3d,30,480,;st,o,2,2,ffffff,30,525,;sy,o,2,2,ffffff,30,570,;mx,o,2,2,ffffff,30,615,;gs,o,2,3,5ac8ff,500,640,;bj,o,2,2,ffffff,30,660,;hg,o,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,',
  Everything: '2;L1;M1;K0;D0;S1;sp,p,1,5,ffffff,500,700,;pr,p,2,3,ffc94d,500,750,;ky,p,3,3,ffffff,500,800,;di,f,1,1,d6ff3d,20,440,;st,f,1,1,ffffff,20,490,;sy,f,1,2,ffffff,20,490,;mx,f,1,3,ffffff,20,490,;gs,p,2,3,5ac8ff,500,640,;bj,f,1,5,ffffff,20,490,;hg,f,1,4,ffffff,20,490,;gn,p,2,3,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,',
  Floating: '2;L1;M1;K0;D0;S1;sp,f,1,5,ffffff,500,600,;pr,f,2,3,ffc94d,500,645,;ky,o,3,3,ffffff,500,800,;di,f,2,3,d6ff3d,500,690,;st,o,2,2,ffffff,20,485,;sy,o,2,2,ffffff,20,530,;mx,o,2,2,ffffff,20,575,;gs,o,2,3,5ac8ff,500,640,;bj,o,2,2,ffc94d,20,620,;hg,o,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,',
  Keys: '2;L0;M0;K0;D0;S1;sp,p,2,4,ffffff,500,700,;pr,o,2,3,ffc94d,500,750,;ky,p,1,4,d6ff3d,500,800,;di,o,2,3,d6ff3d,20,440,;st,o,2,2,ffffff,20,485,;sy,o,2,2,ffffff,20,530,;mx,o,2,2,ffffff,20,575,;gs,o,2,3,5ac8ff,500,640,;bj,o,2,2,ffc94d,20,620,;hg,o,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,',
  Jumper: '2;L1;M1;K0;D1;S1;sp,p,1,4,ffffff,500,700,;pr,p,1,3,ffc94d,500,750,;ky,o,3,2,ffffff,500,800,;di,p,2,5,d6ff3d,500,480,;st,p,3,2,ffffff,30,525,;sy,p,3,2,ffffff,30,570,;mx,p,3,2,ffffff,30,615,;gs,o,2,3,5ac8ff,500,640,;bj,f,2,2,ffc94d,20,480,;hg,p,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,o,3,2,ffffff,500,810,;tp,o,2,2,ffc94d,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,',
  Speedo: '2;L1;M2;K0;D0;S1;sp,p,1,5,ffffff,500,700,;pr,p,3,2,ffc94d,500,750,;ky,o,3,2,ffffff,500,800,;di,o,2,3,d6ff3d,30,480,;st,o,2,2,ffffff,30,525,;sy,o,2,2,ffffff,30,570,;mx,o,2,2,ffffff,30,615,;gs,o,2,3,5ac8ff,500,640,;bj,o,2,2,ffffff,30,660,;hg,o,3,2,ffffff,20,665,;gn,o,2,2,7cf5b0,560,750,;bh,o,3,2,5ac8ff,500,660,;br,p,2,3,ffffff,500,810,;tp,p,3,2,b48cff,20,710,;cl,o,3,2,ffffff,900,60,;pg,o,3,2,ffffff,900,100,',
  Match: '3;L1;M1;K0;D0;S1;R1;H00000;sp,p,1,5,ffffff,500,700,;pr,p,2,3,ffc94d,500,750,;gs,p,2,3,5ac8ff,500,640,;rt,f,1,1,ffffff,500,70,;hi,f,1,2,ffffff,500,70,;sc,f,1,3,ffffff,500,70,;hp,f,1,1,ffffff,30,830,;al,f,1,2,ffffff,30,830,;sb,f,1,3,ffffff,30,830,;pa,f,1,1,ffffff,860,60,;kd,f,1,2,ffffff,860,60,;wa,f,1,1,d6ff3d,760,300,',
  Trainer: '3;L1;M1;K2;D0;S1;R1;H11010;sp,f,1,1,ffffff,500,560,;sf,f,1,1,ffffff,500,520,;pr,p,1,4,ffc94d,500,750,;gn,p,1,4,7cf5b0,560,750,;ky,p,3,3,ffffff,500,800,;di,p,2,3,d6ff3d,500,480,;st,p,2,3,ffffff,30,525,;sy,p,2,3,ffffff,30,570,;ld,f,1,1,5ac8ff,30,480,;hg,f,1,2,ffffff,30,480,;vs,f,1,3,ffffff,30,480,;tp,f,1,4,ffffff,30,480,;bj,f,1,5,ffffff,30,480,'
};
const HUD_COLORS = ['ffffff', 'd6ff3d', '2ae4f8', 'ffc94d', 'ff6a88', '7cf5b0', 'b48cff', 'ff8a3d'];
const HUD_PLACES = 6;                       // free text slots in the game; one slot takes many lines (a stack)
// stacks: parts at exactly the same place. The order in a stack is kept in row and size, which free parts do not use.
const hudOrder = (p) => (p.row - 1) * 5 + p.size;
function hudStacks(d, skip) {
  const m = new Map();
  for (const [id] of HUD_PARTS) {
    const p = d.parts[id];
    if (p.place !== 'f' || id === skip) continue;
    const k = p.x + ',' + p.y;
    if (!m.has(k)) m.set(k, { x: p.x, y: p.y, ids: [] });
    m.get(k).ids.push(id);
  }
  for (const g of m.values()) g.ids.sort((a, b) => hudOrder(d.parts[a]) - hudOrder(d.parts[b]));
  return [...m.values()];
}
const hudStackOf = (d, id) => hudStacks(d).find((g) => g.ids.includes(id));
function hudNumber(d, ids) { ids.forEach((id, i) => { d.parts[id].row = Math.min(3, Math.floor(i / 5) + 1); d.parts[id].size = (i % 5) + 1; }); }
// put a part into a stack at line n: it takes over the place and the colour
function hudJoin(d, id, g, n) {
  const p = d.parts[id], ids = g.ids.filter((x) => x !== id);
  ids.splice(n, 0, id);
  Object.assign(p, { place: 'f', x: g.x, y: g.y, color: d.parts[g.ids[0]].color });
  hudNumber(d, ids);
}
const hd = { on: false, d: null, all: {}, mode: 'code', looks: [], sel: 'sp', open: new Set(['Speed']), raf: 0, timer: 0 };

const HUD_WORD_OK = /[^A-Za-z0-9 .:+-]/g;
// version 3; 2 and 1 had fewer parts and settings
function hudParts(d, list) {
  for (const x of list) {
    const m = /^([a-z]{2}),([opf]),([1-3]),([1-5]),([0-9a-f]{6}),(\d{1,4}),(\d{1,4})(?:,([A-Za-z0-9 .:+-]{0,10}))?$/.exec(x);
    if (!m || !HUD_PARTS.some((q) => q[0] === m[1])) return false;
    d.parts[m[1]] = { place: m[2], row: +m[3], size: +m[4], color: m[5], x: Math.min(1000, +m[6]), y: Math.min(1000, +m[7]), word: m[8] || '' };
  }
  return true;
}
function hudRead(code) {
  const p = String(code || '').trim().split(';'), v = +p[0], first = v === 3 ? 8 : v === 2 ? 6 : 3;
  if (![1, 2, 3].includes(v) || p.length < first + 1 || !/^L[01]$/.test(p[1]) || !/^M[012]$/.test(p[2])) return null;
  if (v > 1 && (!/^K[012]$/.test(p[3]) || !/^D[01]$/.test(p[4]) || !/^S[01]$/.test(p[5]))) return null;
  if (v > 2 && (!/^R[01]$/.test(p[6]) || !/^H[01]{5}$/.test(p[7]))) return null;
  const d = { labels: p[1] === 'L1', moving: +p[2][1], keys: v > 1 ? +p[3][1] : 0, fade: v > 1 && p[4] === 'D1', watch: v === 1 || p[5] === 'S1',
    react: v > 2 && p[6] === 'R1', hide: v > 2 ? [...p[7].slice(1)].map(Number) : [0, 0, 0, 0, 0], parts: {} };
  // parts the design does not name: where they usually are, switched off
  hudParts(d, HUD_LOOKS.Clean.split(';').slice(6)); hudParts(d, HUD_NEW.split(';').slice(6));
  for (const q of Object.values(d.parts)) q.place = 'o';
  return hudParts(d, p.slice(first)) ? d : null;
}
const hudWrite = (d) => {
  const on = HUD_PARTS.filter(([id]) => d.parts[id].place !== 'o').map(([id]) => { const p = d.parts[id]; return [id, p.place, p.row, p.size, p.color, p.x, p.y, p.word].join(','); });
  return `3;L${d.labels ? 1 : 0};M${d.moving};K${d.keys};D${d.fade ? 1 : 0};S${d.watch ? 1 : 0};R${d.react ? 1 : 0};H${d.hide.join('')};` + (on.length ? on : ['sp,o,1,5,ffffff,500,700,']).join(';');
};

// a made-up run for the picture: run up, long jump with strafes, land, two gstrafe hops
function hudDemo(t) {
  t %= 6;
  const w = { keys: ' W    ', pre: 276, dist: 247.3, strafes: 7, sync: 82, max: 338, best: 249.1, gs: 0, trend: 0, height: 57, gain: 62, bhop: 0, top: 352, jumped: t > 2.2 && t < 5.4, up: 0, mark: -1 };
  if (t < 1.4) { w.speed = Math.min(276, 40 + t * 260); w.trend = w.speed < 276 ? 1 : 0; w.keys = t > 0.9 ? 'AW    ' : ' W    '; }
  else if (t < 2.2) { const k = (t - 1.4) / 0.8, left = Math.floor(k * 7) % 2 === 0; w.speed = 276 + k * 62; w.trend = 1; w.keys = (left ? 'A ' : '  ') + ' ' + (left ? ' ' : 'D') + (k > 0.7 ? 'C' : ' ') + (k < 0.1 ? 'J' : ' '); w.up = Math.round(302 - k * 604); w.mark = [5, 5, 6, 4, 5, 3, 5, 7][Math.floor(k * 8)]; }
  else if (t < 4.4) { const k = t - 2.2; w.speed = 338 - k * 28; w.trend = -1; w.gs = 1 + Math.floor(k / 0.45); w.bhop = w.gs; w.keys = '    ' + (k % 0.45 < 0.12 ? 'C' : ' ') + ' '; }
  else { w.speed = Math.max(0, 276 - (t - 4.4) * 400); w.trend = w.speed ? -1 : 0; w.keys = '      '; }
  return w;
}
function hudText(id, w, panel) {
  const own = hd.d.parts[id].word.trim(), lab = own ? own + ' ' : hd.d.labels && HUD_WORD[id] ? HUD_WORD[id] + ' ' : '';
  const clock = (x) => Math.floor(x / 60) + ':' + String(Math.floor(x % 60)).padStart(2, '0'), s = performance.now() / 1000;
  if (hd.d.fade && !w.jumped && ['di', 'st', 'sy', 'mx', 'hg', 'gn'].includes(id)) return '';
  const k = [...w.keys].map((c, i) => (c === ' ' ? (hd.d.keys === 2 ? ' ' : '_') : hd.d.keys === 1 ? '<^v>CJ'[i] : c));
  switch (id) {
    case 'sp': return lab + Math.round(w.speed);
    case 'pr': return lab + w.pre;
    case 'di': return lab + w.dist.toFixed(1);
    case 'st': return lab + w.strafes;
    case 'sy': return lab + w.sync + '%';
    case 'mx': return lab + w.max;
    case 'bj': return lab + w.best.toFixed(1);
    case 'hg': return lab + w.height.toFixed(1);
    case 'gn': return lab + '+' + w.gain;
    case 'bh': return lab + w.bhop;
    case 'br': return lab + '|'.repeat(Math.min(10, Math.round(w.speed / 40))).padEnd(10, '.');
    case 'tp': return lab + w.top;
    case 'cl': return lab + new Date().toLocaleTimeString('sv-SE', { hour: '2-digit', minute: '2-digit', timeZone: 'Europe/Stockholm' });
    case 'pg': return lab + 24;
    case 'hp': return lab + 100;
    case 'sc': return lab + 'T 3 : 2 CT';
    case 'rt': return lab + clock(150 - (s % 150));
    case 'hi': return lab + (10 - Math.floor(s % 10));
    case 'wa': return lab + 'Ada, Max';
    case 'ld': return lab + 268;
    case 'al': return lab + clock(s % 600);
    case 'sb': return lab + 1;
    case 'sf': { const b = [...'-----------']; if (w.mark < 0) b[5] = '|'; else b[w.mark] = 'O'; return lab + b.join(''); }
    case 'pa': return lab + 'T 2  CT 3';
    case 'kd': return lab + '7-4';
    case 'mp': return lab + 'queue_brick-world2';
    case 'vs': return lab + w.up;
    case 'gs': return w.gs ? lab + 'x' + w.gs : '';
    default: return panel ? `${lab}${k[0]} ${k[1]} ${k[2]} ${k[3]}  ${k[4]} ${k[5]}` : `  ${k[1]}   ${k[5]}\n${k[0]} ${k[2]} ${k[3]}  ${k[4]}`;
  }
}
function hudColor(id, w) {
  if (id === 'sp' || id === 'br') {
    if (hd.d.moving === 1 && w.trend) return w.trend > 0 ? '7cf5b0' : 'ff6a6a';
    if (hd.d.moving === 2) return w.speed < 200 ? 'ffffff' : w.speed < 251 ? '5ac8ff' : w.speed < 300 ? '7cf5b0' : w.speed < 350 ? 'ffc94d' : 'ff6a88';
  }
  if (hd.d.react) switch (id) {
    case 'pr': return w.pre >= 285 ? 'ffd24d' : w.pre >= 270 ? '7cf5b0' : '5ac8ff';
    case 'gn': case 'sy': case 'hp': case 'ld': return '7cf5b0';
    case 'sf': if (w.mark >= 0) return w.mark >= 4 && w.mark <= 6 ? '7cf5b0' : 'ffc94d'; break;
    default:
  }
  return hd.d.parts[id].color;
}

function hudStop() { cancelAnimationFrame(hd.raf); clearTimeout(hd.timer); hd.raf = 0; }

function hudChanged(now) {
  const s = document.getElementById('hd-state');
  if (!play.account) { if (s) s.textContent = 'Sign in through Steam to save it and see it in the game.'; return; }
  clearTimeout(hd.timer);
  if (s) s.textContent = 'Saving…';
  hd.timer = setTimeout(async () => {
    const w = (k) => (hd.all[k] ? hudWrite(hd.all[k]) : '');
    try {
      await hns.account.call('POST', '/hud', { enabled: hd.on, code: w('code'), ct: w('ct'), watch: w('watch'), looks: hd.looks });
      if (s) s.textContent = hd.on ? 'Saved. In your game within a few seconds.' : 'Saved. The HUD is turned off.';
    } catch (err) { if (/Reload/.test(err.message)) { location.reload(); return; } if (s) s.textContent = cleanError(err); }
  }, now ? 0 : 500);
}

function hudStage() {
  const st = document.getElementById('hd-stage');
  if (!st) return;
  const d = hd.d;
  st.querySelector('.hd-panel').innerHTML = [1, 2, 3].map((r) => {
    const ids = HUD_PARTS.map((q) => q[0]).filter((id) => d.parts[id].place === 'p' && d.parts[id].row === r);
    return ids.length ? `<div>${ids.map((id) => `<button type="button" class="hd-t s${d.parts[id].size}" data-part="${id}"></button>`).join('')}</div>` : '';
  }).join('');
  st.querySelector('.hd-free').innerHTML = hudStacks(d).map((g) => `<div class="hd-stack${g.x === 500 ? ' mid' : ''}${g.ids.length > 1 ? ' many' : ''}" style="left:${g.x / 10}%;top:${g.y / 10}%">${g.ids.map((id) => `<button type="button" class="hd-t free" data-part="${id}"></button>`).join('')}</div>`).join('');
}

function hudSide() {
  const box = document.getElementById('hd-parts');
  if (!box) return;
  const d = hd.d, places = hudStacks(d).length;
  const part = (id) => {
    const [, name, what] = HUD_PARTS.find((q) => q[0] === id);
    const p = d.parts[id], open = hd.sel === id && p.place !== 'o';
    return `<div class="hd-part${open ? ' open' : ''}${p.place === 'o' ? ' off' : ''}">
      <div class="hd-top">
        <button type="button" class="hd-name" data-sel="${id}" aria-expanded="${open}"><i style="background:#${p.color}"></i><span><b>${name}</b><small>${what}</small></span></button>
        <button type="button" class="hd-sw${p.place !== 'o' ? ' on' : ''}" role="switch" aria-checked="${p.place !== 'o'}" aria-label="Show ${name}" data-toggle="${id}"><i></i></button>
      </div>
      ${open ? `<div class="hd-edit">
        <div class="hd-seg" role="group" aria-label="Where"><button type="button" data-place="p" class="${p.place === 'p' ? 'on' : ''}">In the panel</button><button type="button" data-place="f" class="${p.place === 'f' ? 'on' : ''}">Anywhere</button></div>
        ${p.place === 'p' ? `<label class="hd-line"><span>Size</span><input type="range" min="1" max="5" value="${p.size}" data-size></label>
          <div class="hd-line"><span>Row</span><div class="hd-seg small">${[1, 2, 3].map((r) => `<button type="button" data-row="${r}" class="${p.row === r ? 'on' : ''}">${r}</button>`).join('')}</div></div>`
          : `<p class="hd-tip">${hudStackOf(d, id).ids.length > 1 ? 'In a stack: one colour for all of it. Drag the top line to move the whole stack, or another line to take it out.' : 'Drag it on the picture. Drop it on another one to stack them.'} ${places} of ${HUD_PLACES} places used.</p>`}
        ${id === 'ky' ? '' : `<label class="hd-line"><span>Word</span><input type="text" maxlength="10" value="${esc(p.word)}" placeholder="${esc(HUD_WORD[id] || 'None')}" data-word></label>`}
        <div class="hd-line"><span>Colour</span><div class="hd-cols">${HUD_COLORS.map((c) => `<button type="button" style="background:#${c}" class="${p.color === c ? 'on' : ''}" data-color="${c}" aria-label="#${c}"></button>`).join('')}<label class="hd-any" title="Any colour" style="--c:#${p.color}"><input type="color" value="#${p.color}" data-anycolor aria-label="Any colour"></label></div></div>
      </div>` : ''}
    </div>`;
  };
  box.innerHTML = HUD_GROUPS.map((g) => {
    const n = g.ids.filter((id) => d.parts[id].place !== 'o').length, open = hd.open.has(g.name);
    return `<section class="hd-group${open ? ' open' : ''}"><button type="button" class="hd-gname" data-group="${g.name}" aria-expanded="${open}"><b>${g.name}</b><small>${n ? n + ' on' : 'None on'}</small><i></i></button>${open ? g.ids.map(part).join('') : ''}</section>`;
  }).join('');
  document.getElementById('hd-on').classList.toggle('on', hd.on);
  document.getElementById('hd-on').setAttribute('aria-checked', hd.on);
  for (const b of document.querySelectorAll('[data-mode]')) { const on = b.dataset.mode === hd.mode; b.classList.toggle('on', on); b.setAttribute('aria-pressed', on); }
  const own = document.getElementById('hd-own');
  own.hidden = hd.mode === 'code';
  if (!own.hidden) {
    const on = !!hd.all[hd.mode], sw = own.querySelector('.hd-sw');
    own.querySelector('b').textContent = hd.mode === 'ct' ? 'Own HUD as CT' : 'Own HUD when I watch others';
    own.querySelector('small').textContent = on ? 'It switches by itself in the game.' : 'Off: your normal HUD is used.';
    sw.classList.toggle('on', on); sw.setAttribute('aria-checked', on);
  }
  document.getElementById('hd-body').classList.toggle('idle', hd.mode !== 'code' && !hd.all[hd.mode]);
  for (const b of document.querySelectorAll('[data-hide]')) { const on = !!d.hide[+b.dataset.hide]; b.classList.toggle('on', on); b.setAttribute('aria-checked', on); }
  const mine = document.getElementById('hd-mine');
  mine.innerHTML = hd.looks.map((l, i) => `<span class="hd-look"><button type="button" class="btn ghost sm" data-mine="${i}">${esc(l.name)}</button><button type="button" class="hd-x" data-del="${i}" aria-label="Delete ${esc(l.name)}">×</button></span>`).join('')
    + (hd.looks.length < HUD_MY_LOOKS ? '<button type="button" class="btn ghost sm" data-hd="keep">Save this look</button>' : '');
  for (const b of document.querySelectorAll('[data-opt]')) { const on = !!d[b.dataset.opt]; b.classList.toggle('on', on); b.setAttribute('aria-checked', on); }
  for (const b of document.querySelectorAll('[data-pick]')) { const [k, v] = b.dataset.pick.split(':'); b.classList.toggle('on', d[k] === +v); b.setAttribute('aria-pressed', d[k] === +v); }
}

function hudTick() {
  const st = document.getElementById('hd-stage');
  if (!st) { hudStop(); return; }
  const w = hudDemo(performance.now() / 1000);
  for (const b of st.querySelectorAll('[data-part]')) {
    const id = b.dataset.part, p = hd.d.parts[id];
    const t = hudText(id, w, p.place === 'p') || (hd.sel === id ? (id === 'gs' ? 'GS x1' : '–') : p.place === 'f' ? ' ' : '');
    if (b.textContent !== t) b.textContent = t;
    b.style.color = '#' + hudColor(p.place === 'f' ? b.parentNode.firstElementChild.dataset.part : id, w);
    b.classList.toggle('sel', hd.sel === id);
  }
  hd.raf = requestAnimationFrame(hudTick);
}

// a whole new look for the HUD that is open
function hudWear(d) { hd.all[hd.mode] = d; hd.d = d; }

async function screenHud() {
  hudStop();
  hd.all = {}; hd.on = false; hd.mode = 'code'; hd.looks = [];
  if (play.account) {
    try { const r = await hns.account.call('GET', '/hud'); hd.on = r.enabled; hd.all = { code: hudRead(r.code), ct: hudRead(r.ct), watch: hudRead(r.watch) }; hd.looks = r.looks || []; if (!r.code) hd.on = true; } catch (err) { toast(cleanError(err), 'bad'); }
  }
  if (!hd.all.code) hd.all.code = hudRead(HUD_LOOKS.Clean);
  hd.d = hd.all.code;
  hd.sel = 'sp';
  view.innerHTML = `
    <div class="lvx-head"><h1>Your HUD</h1><p class="lvx-sub">Made for our CS:GO server. Change it here while you play and it changes in your game.</p></div>
    <div class="hd">
      <div class="hd-seg hd-modes" role="group" aria-label="Which HUD"><button type="button" data-mode="code">Normal</button><button type="button" data-mode="ct">As CT</button><button type="button" data-mode="watch">Watching</button></div>
      <div class="hd-left">
        <div class="hd-stage" id="hd-stage"><div class="hd-guide" hidden></div><div class="hd-panel"></div><div class="hd-free"></div></div>
        <div class="hd-looks" role="group" aria-label="Ready-made looks">${Object.keys(HUD_LOOKS).map((k) => `<button type="button" class="btn ghost" data-look="${k}">${k}</button>`).join('')}</div>
        <div class="hd-my"><b>My looks</b><div id="hd-mine"></div><small>In the game: <code>!hud</code> and the name, like <code>!hud ${esc(hd.looks[0] ? hd.looks[0].name : 'Match')}</code>.</small></div>
        <p class="hd-tip">The game draws these with its own letters, so sizes can look a little different there. During a match the panel shows the match clock, and your panel parts move into one line under it.</p>
      </div>
      <div class="hd-right">
        <div class="hd-main"><div><b>HUD in the game</b><small id="hd-state">${play.account ? 'Changes are saved by themselves.' : 'Sign in through Steam to save it and see it in the game.'}</small></div><button type="button" class="hd-sw" id="hd-on" role="switch" aria-label="HUD in the game"><i></i></button></div>
        <div class="hd-main" id="hd-own" hidden><div><b></b><small></small></div><button type="button" class="hd-sw" role="switch" data-hd="own" aria-label="Own HUD here"><i></i></button></div>
        <div id="hd-body">
        <div id="hd-parts"></div>
        <div class="hd-sets">
          <h3>Colours and words</h3>
          <div class="hd-set"><span>Speed colour</span><div class="hd-seg"><button type="button" data-pick="moving:0">Mine</button><button type="button" data-pick="moving:1">Gain / loss</button><button type="button" data-pick="moving:2">By speed</button></div></div>
          <div class="hd-set"><span>Keys</span><div class="hd-seg"><button type="button" data-pick="keys:0">Letters</button><button type="button" data-pick="keys:1">Arrows</button><button type="button" data-pick="keys:2">Pressed only</button></div></div>
          <div class="hd-opt"><span>Colours that react<small>Gold for a perfect pre, green for gain, red for loss or low health</small></span><button type="button" class="hd-sw" role="switch" data-opt="react" aria-label="Colours that react"><i></i></button></div>
          <div class="hd-opt"><span>Words next to the numbers</span><button type="button" class="hd-sw" role="switch" data-opt="labels" aria-label="Words next to the numbers"><i></i></button></div>
        </div>
        <div class="hd-sets">
          <h3>When</h3>
          <div class="hd-opt"><span>Jump numbers disappear after 4 seconds</span><button type="button" class="hd-sw" role="switch" data-opt="fade" aria-label="Jump numbers disappear"><i></i></button></div>
          <div class="hd-opt"><span>Also when I watch other players</span><button type="button" class="hd-sw" role="switch" data-opt="watch" aria-label="When watching others"><i></i></button></div>
        </div>
        <div class="hd-sets">
          <h3>Hide parts of the game</h3>
          ${HUD_GAME.map((n, i) => `<div class="hd-opt"><span>${n}</span><button type="button" class="hd-sw" role="switch" data-hide="${i}" aria-label="Hide ${n}"><i></i></button></div>`).join('')}
        </div>
        </div>
        <div class="hd-share"><button type="button" class="btn ghost sm" data-hd="copy">Copy my HUD</button><button type="button" class="btn ghost sm" data-hd="paste">Use a friend's</button></div>
      </div>
    </div>`;
  hudStage(); hudSide(); hudTick();

  const root = view.querySelector('.hd'), stage = document.getElementById('hd-stage'), guide = stage.querySelector('.hd-guide');
  const redo = (now) => { hudStage(); hudSide(); hudChanged(now); };
  const place = (id, to) => {
    const d = hd.d, p = d.parts[id], was = p.place === 'f' ? hudStackOf(d, id) : null;
    if (to === p.place) return;
    p.place = to;
    if (was) hudNumber(d, was.ids.filter((x) => x !== id));
    if (to === 'p') { p.size = 3; p.row = 2; }
    if (to === 'f') {
      const gs = hudStacks(d, id), same = gs.find((g) => Math.abs(g.x - p.x) < 40 && Math.abs(g.y - p.y) < 40);
      if (same) hudJoin(d, id, same, same.ids.length);
      else if (gs.length >= HUD_PLACES) { const last = gs[gs.length - 1]; hudJoin(d, id, last, last.ids.length); toast('All places are used, so it went into a stack.'); }
      else hudNumber(d, [id]);
    }
  };
  const paint = (c) => { const g = hd.d.parts[hd.sel].place === 'f' ? hudStackOf(hd.d, hd.sel) : null; for (const id of g ? g.ids : [hd.sel]) hd.d.parts[id].color = c; };
  root.addEventListener('click', async (e) => {
    const q = (s) => e.target.closest(s), p = hd.d.parts[hd.sel];
    let b;
    if ((b = q('[data-mode]'))) { hd.mode = b.dataset.mode; hd.d = hd.all[hd.mode] || hd.all.code; hudStage(); hudSide(); }
    else if (q('[data-hd="own"]')) {
      // starts as a copy of the normal one
      hd.all[hd.mode] = hd.all[hd.mode] ? null : hudRead(hudWrite(hd.all.code));
      hd.d = hd.all[hd.mode] || hd.all.code; redo(true);
    }
    else if ((b = q('[data-group]'))) { const g = b.dataset.group; if (!hd.open.delete(g)) hd.open.add(g); hudSide(); }
    else if ((b = q('[data-hide]'))) { const i = +b.dataset.hide; hd.d.hide[i] = hd.d.hide[i] ? 0 : 1; redo(); }
    else if ((b = q('[data-mine]'))) { hudWear(hudRead(hd.looks[+b.dataset.mine].code)); redo(); }
    else if ((b = q('[data-del]'))) { hd.looks.splice(+b.dataset.del, 1); hudSide(); hudChanged(true); }
    else if (q('[data-hd="keep"]')) {
      const f = document.createElement('form');
      f.className = 'hd-keep';
      f.innerHTML = '<input type="text" class="hd-paste" maxlength="16" placeholder="Name" aria-label="Name of the look"><button class="btn ghost sm">Save</button>';
      q('[data-hd="keep"]').replaceWith(f);
      f.firstChild.focus();
      f.addEventListener('submit', (ev) => {
        ev.preventDefault();
        const name = f.firstChild.value.replace(HUD_WORD_OK, '').trim().slice(0, 16);
        if (!name) return;
        const l = hd.looks.find((x) => x.name.toLowerCase() === name.toLowerCase());
        if (l) l.code = hudWrite(hd.d); else hd.looks.push({ name, code: hudWrite(hd.d) });
        hudSide(); hudChanged(true); toast(`Saved. In the game: !hud ${name}`, 'ok');
      });
    }
    else if ((b = q('[data-toggle]'))) { const id = b.dataset.toggle; place(id, hd.d.parts[id].place === 'o' ? 'p' : 'o'); hd.sel = id; redo(); }
    else if ((b = q('[data-sel]'))) { const id = b.dataset.sel; if (hd.d.parts[id].place === 'o') { place(id, 'p'); hd.sel = id; redo(); } else { hd.sel = hd.sel === id ? '' : id; hudSide(); } }
    else if ((b = q('[data-place]'))) { place(hd.sel, b.dataset.place); redo(); }
    else if ((b = q('[data-row]'))) { p.row = +b.dataset.row; redo(); }
    else if ((b = q('[data-color]'))) { paint(b.dataset.color); redo(); }
    else if ((b = q('[data-opt]'))) { hd.d[b.dataset.opt] = !hd.d[b.dataset.opt]; redo(); }
    else if ((b = q('[data-pick]'))) { const [k, v] = b.dataset.pick.split(':'); hd.d[k] = +v; redo(); }
    else if (q('#hd-on')) { hd.on = !hd.on; redo(true); }
    else if ((b = q('[data-look]'))) { hudWear(hudRead(HUD_LOOKS[b.dataset.look])); hd.sel = 'sp'; hd.on = true; redo(); }
    else if (q('[data-hd="copy"]')) { const c = hudWrite(hd.d); try { await navigator.clipboard.writeText(c); toast('Copied. Send it to a friend.', 'ok'); } catch { toast(c); } }
    else if (q('[data-hd="paste"]')) {
      let c = ''; try { c = await navigator.clipboard.readText(); } catch { /* ask instead */ }
      let d = hudRead(c);
      if (!d) { const a = document.createElement('input'); a.className = 'hd-paste'; a.placeholder = 'Paste the HUD here'; a.setAttribute('aria-label', 'HUD code'); q('.hd-share').replaceChildren(a); a.focus();
        a.addEventListener('input', () => { const x = hudRead(a.value); if (x) { hudWear(x); hd.on = true; redo(); toast('That is your HUD now.', 'ok'); } }); return; }
      hudWear(d); hd.on = true; redo(); toast('That is your HUD now.', 'ok');
    }
  });
  root.addEventListener('input', (e) => {
    const p = hd.d.parts[hd.sel];
    if (e.target.matches('[data-size]')) { p.size = +e.target.value; hudStage(); hudChanged(); }
    if (e.target.matches('[data-word]')) { const w = e.target.value.replace(HUD_WORD_OK, '').slice(0, 10); if (w !== e.target.value) e.target.value = w; p.word = w; hudChanged(); }
    if (e.target.matches('[data-anycolor]')) { paint(e.target.value.slice(1).toLowerCase()); e.target.parentNode.style.setProperty('--c', '#' + p.color); hudChanged(); }
  });
  // Drag a part anywhere. Dropped on another one it becomes a line of that stack. The top line of a stack moves
  // all of it. Close to the middle it snaps, and stays in the middle when its numbers get longer.
  let drag = null;
  stage.addEventListener('pointerdown', (e) => {
    const b = e.target.closest('[data-part]');
    if (!b || !hd.all[hd.mode]) return;
    e.preventDefault();
    const id = b.dataset.part, r = b.getBoundingClientRect(), s = stage.getBoundingClientRect();
    hd.sel = id; hd.open.add(HUD_GROUPS.find((x) => x.ids.includes(id)).name); hudSide();
    const g = hd.d.parts[id].place === 'f' ? hudStackOf(hd.d, id) : null;
    drag = { ids: g && g.ids[0] === id ? g.ids.slice() : [id], from: g, px: e.clientX, py: e.clientY, dx: e.clientX - r.left, dy: e.clientY - r.top, w: r.width, h: r.height, s, moved: false, sizes: Object.fromEntries(HUD_PARTS.map(([q]) => [q, hd.d.parts[q].place === 'p' ? hd.d.parts[q].size : 3])) };
    stage.setPointerCapture(e.pointerId);
  });
  stage.addEventListener('pointermove', (e) => {
    if (!drag || (!drag.moved && Math.hypot(e.clientX - drag.px, e.clientY - drag.py) < 5)) return;
    const d = hd.d, s = drag.s, ids = drag.ids;
    if (!drag.moved) {
      drag.moved = true;
      if (drag.from && ids.length < drag.from.ids.length) hudNumber(d, drag.from.ids.filter((x) => !ids.includes(x)));
      for (const id of ids) d.parts[id].place = 'f';
      if (!drag.from) hudNumber(d, ids);
    }
    const mid = (e.clientX - drag.dx + drag.w / 2 - s.left) / s.width, center = Math.abs(mid - 0.5) < 0.02;
    let x = center ? 500 : Math.round(Math.max(0, Math.min(0.96, (e.clientX - drag.dx - s.left) / s.width)) * 1000);
    if (!center && x === 500) x = 501;
    const y = Math.round(Math.max(0, Math.min(0.95, (e.clientY - drag.dy - s.top) / s.height)) * 1000);
    for (const id of ids) { d.parts[id].x = x; d.parts[id].y = y; }
    // which stack is under the pointer
    drag.onto = null; drag.panel = 0;
    const pn = stage.querySelector('.hd-panel'), pr = pn.getBoundingClientRect();
    if (pr.height && e.clientX > pr.left - 10 && e.clientX < pr.right + 10 && e.clientY > pr.top - 6 && e.clientY < pr.bottom + 10) {
      // over the panel: a row that is there, or a new one below
      const rows = [...pn.children].map((q) => hd.d.parts[q.firstElementChild.dataset.part].row);
      const i = Math.floor((e.clientY - pr.top) / (pr.height / rows.length));
      drag.panel = i >= rows.length ? Math.min(3, rows[rows.length - 1] + 1) : rows[Math.max(0, i)];
    }
    const el = drag.panel ? null : [...stage.querySelectorAll('.hd-stack')].find((q) => { if (ids.includes(q.firstElementChild.dataset.part)) return false; const t = q.getBoundingClientRect(); return e.clientX > t.left - 26 && e.clientX < t.right + 26 && e.clientY > t.top - 14 && e.clientY < t.bottom + 30; });
    const first = el && el.firstElementChild.dataset.part;
    hudStage();
    if (first) {
      const now = [...stage.querySelectorAll('.hd-stack')].find((q) => q.firstElementChild.dataset.part === first), t = now.getBoundingClientRect();
      const g = hudStackOf(d, first), lines = g.ids.filter((q) => !ids.includes(q));
      drag.onto = { first, n: Math.max(0, Math.min(lines.length, Math.round((e.clientY - t.top) / (t.height / lines.length)))) };
      now.classList.add('drop');
    }
    stage.querySelector('.hd-panel').classList.toggle('drop', !!drag.panel);
    guide.hidden = !center || !!first || !!drag.panel;
  });
  const drop = () => {
    if (drag && drag.moved) {
      const d = hd.d;
      if (drag.panel) {
        for (const id of drag.ids) Object.assign(d.parts[id], { place: 'p', row: drag.panel, size: drag.sizes[id] });
      } else if (drag.onto) {
        const g = hudStackOf(d, drag.onto.first);
        g.ids = g.ids.filter((q) => !drag.ids.includes(q));
        drag.ids.forEach((id, i) => { hudJoin(d, id, g, drag.onto.n + i); g.ids = hudStackOf(d, id).ids; });
      } else if (hudStacks(d).length > HUD_PLACES) {
        // no place left: into the stack that is closest
        const me = d.parts[drag.ids[0]], gs = hudStacks(d).filter((g) => !drag.ids.includes(g.ids[0]));
        const g = gs.sort((q, w) => Math.hypot(q.x - me.x, q.y - me.y) - Math.hypot(w.x - me.x, w.y - me.y))[0];
        for (const id of drag.ids) { hudJoin(d, id, g, g.ids.length); g.ids = hudStackOf(d, id).ids; }
        toast(`The game has ${HUD_PLACES} places, so it joined the closest one. You can put as many in a stack as you like.`);
      }
      hudStage(); hudSide(); hudChanged();
    }
    drag = null; guide.hidden = true;
  };
  stage.addEventListener('pointerup', drop); stage.addEventListener('pointercancel', drop);
}
