// Checker: how exactly a player hops, gstrafes and stabs on our servers, with the reasons for what it thinks of it. Next
// to them stand bots: the server's own on CS:GO, bots that never miss on CS 1.6. Numbers from kaytos_check / KaytosCheck, judged by the service (api/src/check.js).
/* global hns, view, esc, avatar, cleanError, game */
let ckToken = 0, ckPick = '';
const ckGame = () => ckPick || (game === 'cs16' ? 'cs16' : 'csgo'), ckOld = () => ckGame() === 'cs16', ckName = () => (ckOld() ? 'CS 1.6' : 'CS:GO');
const ckWho = () => (ckOld() ? 'bot' : 'bots');
const ckCall = (path) => hns.account.call('GET', path + (path.includes('?') ? '&' : '?') + 'game=' + ckGame());
const ckNum = (n) => Number(n || 0).toLocaleString('en-US');

function ckRing(you, bot, id, who = ckWho()) {
  const R = 74, r = 56, C = 2 * Math.PI * R, c = 2 * Math.PI * r;
  const arc = (rad, len, p, cls) => `<circle class="${cls}" cx="90" cy="90" r="${rad}" stroke-dasharray="${(len * Math.min(100, p) / 100).toFixed(1)} ${len.toFixed(1)}" transform="rotate(-90 90 90)"/>`;
  return `<svg class="ck-ring ${id}" viewBox="0 0 180 180" role="img" aria-label="Player ${you}%, ${who} ${bot}%">
    <circle class="tr" cx="90" cy="90" r="${R}"/><circle class="tr" cx="90" cy="90" r="${r}"/>${arc(R, C, bot, 'bot')}${arc(r, c, you, 'you')}
    <text x="90" y="92" class="big">${you}%</text><text x="90" y="112" class="sub">${who} ${bot}%</text></svg>`;
}
// two rows of bars on one scale: him and the bots
function ckBars(title, labels, you, bot, note) {
  const sy = you.reduce((a, b) => a + b, 0) || 1, sb = bot.reduce((a, b) => a + b, 0) || 1;
  const py = you.map((v) => 100 * v / sy), pb = bot.map((v) => 100 * v / sb), top = Math.max(...py, ...pb, 1);
  return `<figure class="ck-bars"><figcaption>${esc(title)}</figcaption><div class="ck-cols">${labels.map((l, i) => `<div class="ck-col" title="${esc(l)}: player ${Math.round(py[i])}%, ${ckWho()} ${Math.round(pb[i])}%"><div class="ck-pair"><i class="you" style="height:${(100 * py[i] / top).toFixed(1)}%"></i><i class="bot" style="height:${(100 * pb[i] / top).toFixed(1)}%"></i></div><span>${esc(l)}</span></div>`).join('')}</div>${note ? `<p>${esc(note)}</p>` : ''}</figure>`;
}
const CK_ICON = { bad: '<path d="M12 7v6M12 16.6v.1"/>', ok: '<path d="M8 12.4l2.7 2.7L16 9.6"/>', info: '<path d="M12 11v6M12 7.4v.1"/>' };
const ckWhy = (list) => `<ul class="ck-why">${list.map((r) => `<li class="${r.kind}"><svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="9"/>${CK_ICON[r.kind]}</svg><span>${esc(r.text)}</span></li>`).join('')}</ul>`;
const ckTag = (j) => `<span class="ck-tag ${j.id}">${esc(j.label)}</span>`;
const ckScore = (j) => (j.ready ? `<div class="ck-meter" role="img" aria-label="Bot-like: ${j.score} of 100"><span>Human</span><div><i style="left:${j.score}%"></i></div><span>Bot</span></div>` : '');
const ckFacts = (list) => `<dl class="ck-facts">${list.map(([k, v, b]) => `<div><dt>${esc(k)}</dt><dd>${esc(v)}${b != null ? `<small>${ckWho()} ${esc(b)}</small>` : ''}</dd></div>`).join('')}</dl>`;

function ckMoves(kind, d) {
  const y = d.you, b = d.bot, bh = kind === 'bhop', key = bh ? 'jump' : 'duck', old = ckOld(), st = old ? 'frame' : 'tick', St = old ? 'Frames' : 'Ticks';
  return `<section class="card ck-card"><header><h2>${bh ? 'Bhop' : 'Gstrafe'}</h2>${ckTag(d.judge)}</header>
    <div class="ck-top">${ckRing(y.pct, b.pct || 97, d.judge.id)}
      <div class="ck-side"><p class="ck-lead"><b>${ckNum(y.perfect)}</b> perfect of ${ckNum(y.n)}${d.recent ? ' in the last days' : ''}</p>
      ${ckFacts([[`Misses`, ckNum(y.n - y.perfect), null], ['Longest perfect run', ckNum(y.streak), null], [`Presses per landing`, y.presses, null], ['One press, perfect', `${y.soloPct}%`, null]])}</div></div>
    ${ckScore(d.judge)}
    <h3>Why</h3>${ckWhy(d.judge.reasons)}
    ${y.n ? ckBars(`${St} on the ground before leaving it`, ['1', '2', '3', '4', '5-6', '7-8', '9-11', '12+', 'miss'], [...y.ground, y.miss], [...b.ground, b.miss], old ? bh ? '1 frame is perfect. Every frame more costs speed on the ground.' : '1 is perfect: duck in the first frame on the ground, let go in the next. Every frame more costs speed.' : '1 tick is perfect: all speed is kept. From the 2nd tick the server cuts it to 250.') : ''}
    ${y.off.some(Boolean) ? ckBars(`When ${key} was ${bh ? 'pressed' : 'let go'}, in ${st}s`, ['-4', '-3', '-2', '-1', '0', '+1', '+2', '+3', '+4'], y.off, bh ? b.off : [0, 0, 0, 0, 1, 0, 0, 0, 0], `0 is the exact ${st}. A human hand makes a hill, a script makes one single bar.`) : ''}
  </section>`;
}
function ckStabs(d, ms) {
  const y = d.you, old = ckOld(), kb = old && d.bot ? d.bot : {};                  // 1.6 has a real knife bot, counted like the players
  return `<section class="card ck-card"><header><h2>Knife stabs</h2>${ckTag(d.judge)}</header>
    <div class="ck-top">${ckRing(y.fastPct, kb.fresh ? kb.fastPct : 100, d.judge.id, 'knife bot')}
      <div class="ck-side"><p class="ck-lead"><b>${y.fastPct}%</b> of the stabs come within ${Math.round(2 * ms)} ms after the enemy is in reach</p>
      ${ckFacts([['Stabs near an enemy', ckNum(y.n), null], ['Hits', ckNum(y.hits), null], ['Too early', ckNum(y.early), null], ['View snapped and back', ckNum(y.back), null]])}</div></div>
    ${ckScore(d.judge)}
    <h3>Why</h3>${ckWhy(d.judge.reasons)}
    ${y.fresh ? ckBars(`${old ? 'Frames' : 'Ticks'} from "in reach" to the stab`, ['0', '1', '2', '3-4', '5-8', '9-16', '17-32', '33+'], y.react, kb.fresh ? kb.react : [1, 0, 0, 0, 0, 0, 0, 0], `Grey is a knife bot that stabs the moment somebody is in reach. One ${old ? 'frame' : 'tick'} is ${ms} ms. The enemy counts where he was on the player's screen, so ping is already taken out.`) : ''}
  </section>`;
}

function ckStrafes(d) {
  const y = d.you, b = d.bot, has = b.n > 0;
  return `<section class="card ck-card"><header><h2>Air strafes</h2>${ckTag(d.judge)}</header>
    <div class="ck-top">${ckRing(y.exact, has ? b.exact : 100, d.judge.id)}
      <div class="ck-side"><p class="ck-lead"><b>${y.exact}%</b> of the frames in the air sit exactly on the best angle</p>
      ${ckFacts([['Speed won', `${y.gain}%`, null], ['Frames with more speed', `${y.sync}%`, null], ['Strafe switches', ckNum(y.switches), null], ['Moves without a key', ckNum(y.nokey), null]])}</div></div>
    ${ckScore(d.judge)}
    <h3>Why</h3>${ckWhy(d.judge.reasons)}
    ${y.n ? ckBars('How far beside the best angle', ['0', '1', '2', '3', '4', '5', 'off'], y.angle, has ? b.angle : [1, 0, 0, 0, 0, 0, 0], '0 wins the most speed, 5 nearly nothing, off nothing at all. A hand makes a hill over several bars, a strafe hack one single bar.') : ''}
    ${y.turns ? ckBars('From the A/D switch to the mouse turning, in frames', ['-6', '-5', '-4', '-3', '-2', '-1', '0', '+1', '+2', '+3', '+4', '+5', '+6'], y.turn, b.turns ? b.turn : [0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0], '0 is key and mouse together. With two hands it is sometimes early and sometimes late.') : ''}
  </section>`;
}

function ckHead() {
  return `<div class="lvx-head ck-head"><h1>Checker</h1><p class="lvx-sub">Is it skill or a script? Search a player and compare his bhops, gstrafes${ckOld() ? ', air strafes' : ''} and stabs with ${ckOld() ? 'a bot that never misses' : 'the bots, who hit nearly all of them'}.</p></div>
    <div class="seg dm-seg" role="group" aria-label="Which server">${[['csgo', 'CS:GO'], ['cs16', 'CS 1.6']].map(([k, l]) => `<button type="button" data-ck="${k}" class="${ckGame() === k ? 'on' : ''}" aria-pressed="${ckGame() === k}">${l}</button>`).join('')}</div>
    <form class="ck-search" role="search" autocomplete="off"><input id="ck-q" type="search" placeholder="Name or SteamID" aria-label="Search a player" maxlength="64"><div class="ck-list" id="ck-list" hidden></div></form>
    <div id="ck-body"></div>`;
}
const ckRow = (p) => `<a class="ck-row" href="#/checker/${encodeURIComponent(p.id)}">${avatar(p.name, 'sm', p.avatar)}<span><b>${esc(p.name)}</b><small>${p.n ? `${ckNum(p.n)} moves counted` : 'nothing counted yet'}</small></span></a>`;

async function screenChecker(id) {
  const me = ++ckToken, alive = () => me === ckToken && document.getElementById('ck-body');
  if (window.friendsMakeRoom) window.friendsMakeRoom(true);
  view.innerHTML = ckHead();
  view.querySelector('.dm-seg').addEventListener('click', (e) => { const b = e.target.closest('[data-ck]'); if (b && b.dataset.ck !== ckGame()) { ckPick = b.dataset.ck; screenChecker(id); } });
  const box = document.getElementById('ck-q'), list = document.getElementById('ck-list'), body = document.getElementById('ck-body');
  let t = 0, n = 0;
  const find = async () => {
    const q = box.value.trim(), k = ++n;
    if (!q) { list.hidden = true; return; }
    try { const r = await ckCall('/check?q=' + encodeURIComponent(q)); if (k !== n || !alive()) return; list.innerHTML = r.players.length ? r.players.map(ckRow).join('') : '<p>Nobody found with that name.</p>'; list.hidden = false; } catch (err) { if (k === n && alive()) { list.innerHTML = `<p>${esc(cleanError(err))}</p>`; list.hidden = false; } }
  };
  box.addEventListener('input', () => { clearTimeout(t); t = setTimeout(find, 250); });
  view.querySelector('.ck-search').addEventListener('submit', (e) => { e.preventDefault(); const a = list.querySelector('a'); if (!list.hidden && a) location.hash = a.getAttribute('href'); else find(); });
  document.addEventListener('click', function off(e) { if (!alive() || box !== document.getElementById('ck-q')) { document.removeEventListener('click', off); return; } if (!e.target.closest('.ck-search')) list.hidden = true; });

  if (!id) {
    // your own first, then who played last
    let mine = null;
    try { const st = await hns.account.status(); mine = st && st.account; } catch { mine = null; }
    if (!alive()) return;
    body.innerHTML = `${mine ? `<a class="card ck-mine" href="#/checker/${encodeURIComponent(mine.steamid)}">${avatar(mine.name, 'sm', mine.avatar)}<span><b>Check yourself</b><small>${esc(mine.name)}</small></span></a>` : ''}<h2 class="ck-h">Played last</h2><div class="ck-grid" id="ck-last"><p class="muted">Loading…</p></div>
      <section class="card ck-how"><h2>How it works</h2><p>${ckOld() ? 'The 1.6 servers (Mix-Skill and Mix-Intruder) count every landing, every tapped duck, every strafe in the air and every stab in frames of your game, 10 ms at 100 FPS. The bots go through the same counting: one bhops, one gstrafes and one stabs, always in the exact frame, with one press and perfect air strafes.' : 'The CS:GO server counts every landing, every tapped duck and every stab in ticks of 7.8 ms. The bots on the server go through the same counting, so they show what a machine does with bhops and gstrafes.'} Stabs are compared with a knife bot that stabs the moment somebody is in reach. The Checker looks at how often a player is perfect, how his presses are spaced and how he misses.</p><p>It is a hint, not a proof. Nobody is banned by it.</p></section>`;
    try { const r = await ckCall('/check'); if (!alive()) return; document.getElementById('ck-last').innerHTML = r.players.length ? r.players.map(ckRow).join('') : '<p class="muted">Nobody has been counted yet. Play on the ' + ckName() + ' server and you are the first.</p>'; } catch (err) { if (alive()) document.getElementById('ck-last').innerHTML = `<p class="muted">${esc(cleanError(err))}</p>`; }
    return;
  }
  body.innerHTML = '<div class="card loading">Checking…</div>';
  let d;
  try { d = await ckCall('/check/' + encodeURIComponent(id)); } catch (err) { if (alive()) body.innerHTML = `<div class="card empty">${esc(cleanError(err))}</div>`; return; }
  if (!alive()) return;
  const o = d.overall, p = d.player;
  body.innerHTML = `<section class="card ck-sum ${o.id}"><a class="ck-who" href="#/player/${encodeURIComponent(p.id)}">${avatar(p.name, true, p.avatar)}<span><b>${esc(p.name)}</b><small>${d.net.ping != null ? `Ping ${d.net.ping} ms · ` : ''}${d.days} ${d.days === 1 ? 'day' : 'days'} counted</small></span></a>
      <div class="ck-verdict"><strong>${esc(o.label)}</strong><p>${esc(o.text)}</p></div></section>
    <div class="ck-key"><span class="you">Player</span><span class="bot">${ckOld() ? 'Bot' : 'Bots'}</span></div>
    <div class="ck-cards">${ckMoves('bhop', d.bhop)}${ckMoves('gs', d.gs)}${d.strafe ? ckStrafes(d.strafe) : ''}${ckStabs(d.stab, d.ms || 7.8)}</div>
    <div id="ck-fair"></div><p class="ck-foot">This is a hint, not a proof, and it still has to learn from real players what the best ones can do. Counted on the ${ckName()} server${ckOld() ? 's' : ''}.</p>`;
  fairInto(document.getElementById('ck-fair'), p.id);
}
