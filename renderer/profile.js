'use strict';
// Player profile: who he is (name, Steam, bio, links), his ratings, the last map he played and
// every match he has been in. Your own profile (#/profile) can be edited here.

const PROFILE_URL = /\bhttps?:\/\/[^\s<>"'`]+/gi;

// Text a player wrote: everything is escaped, web addresses in it become links.
function linkify(text) {
  const src = String(text || '');
  let out = '', at = 0;
  for (const m of src.matchAll(PROFILE_URL)) {
    // a full stop or bracket right after an address belongs to the sentence
    const url = m[0].replace(/[.,;:!?)\]]+$/, '');
    out += esc(src.slice(at, m.index)) + extLink(url, esc(url.replace(/^https?:\/\/(www\.)?/i, '').replace(/\/$/, '')));
    at = m.index + url.length;
  }
  return out + esc(src.slice(at));
}
function extLink(url, html, cls) {
  return `<a${cls ? ` class="${cls}"` : ''} href="${esc(url)}" data-ext="${esc(url)}" target="_blank" rel="noopener noreferrer nofollow ugc">${html}</a>`;
}
function hostOf(url) {
  try { return new URL(url).hostname.replace(/^www\./, ''); } catch { return ''; }
}

const pf = { id: null, next: null, busy: false };
const PF_RESULT = { win: ['w', 'WIN'], loss: ['l', 'LOSS'], draw: ['n', 'DRAW'], none: ['n', 'STOPPED'] };

function pfElo(m) {
  const one = (label, c, cls) => (c ? `<span class="pf-e ${cls}"><i>${label}</i><b>${esc(c.after)}</b>${delta(c.after - c.before)}</span>` : '');
  const html = one('T', m.elo.t, 't') + one('CT', m.elo.ct, 'ct') + one('1V1', m.elo.duel, 'duel');
  return html || '<span class="muted">Not rated</span>';
}
function pfMatchRow(m) {
  const [cls, label] = PF_RESULT[m.result] || PF_RESULT.none;
  return `
    <a class="pf-m" href="#/match/${encodeURIComponent(m.id)}">
      <b class="${cls}">${label}</b>
      <span class="pf-mm"><span class="ellipsis">${esc(m.map)}</span><span class="pf-md">${m.mode ? esc(m.mode) + ' · ' : ''}${esc(when(m.date))}</span></span>
      <span class="pf-sc num">${esc(score(m.rules, m.score[0]))} – ${esc(score(m.rules, m.score[1]))}</span>
      <span class="pf-ms">${esc(m.kills)} / ${esc(m.deaths)} K/D · ${esc(mmss(m.avgSurv))} alive</span>
      <span class="pf-es">${pfElo(m)}</span>
    </a>`;
}
async function pfMore(id, from) {
  const r = await hns.playerMatches(id, from);
  pf.next = r.next;
  return r.matches;
}

function pfBio(p, mine) {
  const d = p.profile || { bio: '', links: [] };
  if (!d.bio && !d.links.length) {
    return mine ? `
      <section class="pf-bio empty" aria-label="Bio">
        <p>Your profile has no bio yet. Write something about yourself and add your links.</p>
        <button class="btn primary" type="button" data-pf-edit>Write a bio</button>
      </section>` : '';
  }
  return `
    <section class="pf-bio" aria-label="Bio">
      ${d.bio ? `<p class="pf-text">${linkify(d.bio)}</p>` : ''}
      ${d.links.length ? `<div class="pf-links">${d.links.map((l) => extLink(l.url,
        `${ICON_EXT}<span>${esc(l.label || hostOf(l.url))}</span>${l.label && l.label.toLowerCase() !== hostOf(l.url) ? `<small>${esc(hostOf(l.url))}</small>` : ''}`, 'pf-link')).join('')}</div>` : ''}
    </section>`;
}

async function screenPlayer(id) {
  const [p, first] = await Promise.all([hns.player(id), hns.playerMatches(id, 0).catch(() => ({ next: null, matches: [] }))]);
  if (!p) {
    view.innerHTML = `<a class="back" href="#/players">${ICON_BACK}All players</a><div class="empty">This player could not be found.</div>`;
    return;
  }
  const mine = Boolean(play.account && play.account.steamid === p.steam);
  pf.id = p.steam; pf.next = first.next; pf.player = p; pf.busy = false;
  const rk = p.ranked, du = p.duel;
  const last = first.matches[0] || null;

  // rating line: average of T and CT after each rated mix, oldest first
  const pts = [];
  if (rk) {
    let lt = rk.t.rating, lc = rk.ct.rating;
    pts.push((lt + lc) / 2);
    for (const c of rk.history) {               // newest first: walk back from the current ratings
      if (c.t) lt = c.t.before;
      if (c.ct) lc = c.ct.before;
      pts.push((lt + lc) / 2);
    }
    pts.reverse();
  }
  const line = (() => {
    if (pts.length < 2) return '<div class="pzx-small">The rating line shows up after a few rated mixes.</div>';
    const W = 640, H = 170, lo = Math.min(...pts) - 5, hi = Math.max(...pts) + 5;
    const xy = pts.map((v, k) => [(k / (pts.length - 1)) * (W - 20) + 10, H - 10 - ((v - lo) / (hi - lo)) * (H - 20)]);
    const d = xy.map(([x, y], k) => (k ? 'L' : 'M') + x.toFixed(1) + ' ' + y.toFixed(1)).join(' ');
    const [ex, ey] = xy[xy.length - 1];
    return `<svg class="pf-line" viewBox="0 0 ${W} ${H}" role="img" aria-label="5v5 Elo over the last ${pts.length} mixes"><path d="${d}"/><circle cx="${ex}" cy="${ey}" r="6"/></svg>`;
  })();

  const strip = [
    ['5V5 ELO', rk && (rk.t.matches || rk.ct.matches) ? Math.round((rk.t.rating + rk.ct.rating) / 2) : '–', ''],
    ['MIXES', p.mixes, ''],
    ['WIN RATE', p.mixes ? pct(p.winRate) : '–', ''],
    ['K / D', p.kills + p.deaths ? p.kd.toFixed(2) : '–', ''],
    ['AVG SURVIVE', p.avgSurv ? mmss(p.avgSurv) : '–', ''],
    ['BEST SURVIVE', p.bestSurv ? mmss(p.bestSurv) : '–', 'gold']
  ].map(([k, v, c]) => `<div><span>${k}</span><b class="${c}">${esc(v)}</b></div>`).join('');
  const side = (cls, label, big, sub, href) => `<a class="pf-side ${cls}" href="${href}"><span class="pf-sk">${label}</span><b>${esc(big)}</b><span>${sub}</span></a>`;
  const mixes = (n) => `${esc(n)} ${n === 1 ? 'mix' : 'mixes'}`;

  const s64 = steam64(p.steam);
  const seen = p.online ? 'ON THE SERVER NOW'
    : p.firstSeen ? 'PLAYING SINCE ' + dayFmt.format(new Date(p.firstSeen)).toUpperCase()
      : p.member ? 'JOINED ' + dayFmt.format(new Date(p.member)).toUpperCase() : 'KAYTOS PLAYER';
  const isGo = game === 'csgo';
  view.innerHTML = `
    <div class="pf-top" style="--img:url(${last ? mapImg(last.map) : 'img/game-hns.jpg'})">
      <section class="profile-head pf-head" aria-label="Player" data-steamid="${esc(p.steam)}">
        <div class="pf-av">${p.avatar ? `<img src="${esc(p.avatar)}" alt="">` : esc((Array.from(String(p.name)).find((c) => /\p{L}|\p{N}/u.test(c)) || '?').toUpperCase())}</div>
        <div class="pf-names">
          <div class="pf-eyebrow">${esc(seen)}</div>
          <h1${Array.from(p.name).length > 9 ? ' class="long"' : ''}>${esc(p.name)}</h1>
          <div class="pf-steam">${p.steamName && p.steamName !== p.name ? `Steam name ${esc(p.steamName)} · ` : ''}${esc(p.steam)}</div>
        </div>
        ${mine ? '<button class="btn primary" type="button" data-pf-edit>Edit profile</button>' : ''}
        ${s64 ? `<a class="btn ghost" href="https://steamcommunity.com/profiles/${esc(s64)}" data-steam="${esc(s64)}">${ICON_EXT}Steam profile</a>` : ''}
        <button class="btn ghost" type="button" data-pf-copy>Copy link</button>
      </section>
    </div>
    ${pfBio(p, mine)}
    <nav class="ab-tabs pf-games" aria-label="Game">
      <button type="button" class="${isGo ? '' : 'on'}" data-pf-game="cs16"${isGo ? '' : ' aria-current="true"'}>CS 1.6</button>
      <button type="button" class="${isGo ? 'on' : ''}" data-pf-game="csgo"${isGo ? ' aria-current="true"' : ''}>CS:GO</button>
    </nav>
    <section class="pf-strip six" aria-label="Stats">${strip}</section>
    <div class="pf-grid">
      <div class="pf-main">
        <h2 class="pf-h">Elo</h2>
        ${line}
        <h2 class="pf-h">Match history</h2>
        <div id="pf-list">${first.matches.map(pfMatchRow).join('') || `<div class="pzx-small">No ${isGo ? 'CS:GO' : 'CS 1.6'} mixes yet.</div>`}</div>
        <button class="btn ghost pf-more" type="button" data-pf-more${first.next == null ? ' hidden' : ''}>Show more</button>
      </div>
      <aside class="pf-aside">
        <div id="pf-fair"></div>
        ${last ? `<a class="pf-last" href="#/match/${encodeURIComponent(last.id)}" style="--img:url(${mapImg(last.map)})">
          <span class="pf-sk">LAST MAP</span><b class="ellipsis">${esc(last.map)}</b>
          <span>${(PF_RESULT[last.result] || PF_RESULT.none)[1].toLowerCase().replace(/^./, (c) => c.toUpperCase())} · ${esc(when(last.date))}</span></a>` : ''}
        ${rk ? side('t', 'ELO AS TERRORIST', rk.t.rating, `${tierName(rk.t.rating, rk.t.matches)} · ${mixes(rk.t.matches)}${rk.t.rank ? ' · #' + esc(rk.t.rank) : ''}`, '#/ranked/t') : ''}
        ${rk ? side('ct', 'ELO AS COUNTER-TERRORIST', rk.ct.rating, `${tierName(rk.ct.rating, rk.ct.matches)} · ${mixes(rk.ct.matches)}${rk.ct.rank ? ' · #' + esc(rk.ct.rank) : ''}`, '#/ranked/ct') : ''}
        ${du ? side('duel', '1V1 ELO', du.rating, `${esc(du.wins)} wins · ${esc(du.losses)} losses`, '#/duel') : ''}
      </aside>
    </div>
    ${tjProfileCard(p.tj)}
    <div class="pf-mod" id="pf-mod"></div>`;
  fairInto(document.getElementById('pf-fair'), p.steam);
  if (!mine && p.profile && (p.profile.bio || p.profile.links.length)) pfModButton(p.steam);
}

// Site admins get a button to empty a bio that breaks the rules.
let pfIsMod = null;
async function pfModButton(id) {
  if (!play.account) return;
  try {
    if (pfIsMod == null) pfIsMod = Boolean((await hns.account.call('GET', '/profile')).mod);
  } catch { return; }
  const box = document.getElementById('pf-mod');
  if (pfIsMod && box && pf.id === id) box.innerHTML = '<button class="linkbtn" type="button" data-pf-clear>Admin: remove this bio and links</button>';
}

async function editProfile() {
  let d;
  try { d = await hns.account.call('GET', '/profile'); } catch (err) { toast(cleanError(err), 'bad'); return; }
  const dlg = document.getElementById('dialog');
  const row = (l = {}) => `
    <div class="pe-link"><input name="label" maxlength="30" placeholder="Name, e.g. YouTube" aria-label="Link name" value="${esc(l.label || '')}">
      <input name="url" maxlength="300" placeholder="youtube.com/@you" aria-label="Link address" value="${esc(l.url || '')}" inputmode="url" spellcheck="false" autocapitalize="off">
      <button class="pe-x" type="button" aria-label="Remove this link">×</button></div>`;
  dlg.innerHTML = `
    <form class="dialog-form pe" method="dialog">
      <h2>Edit profile</h2>
      <div class="field"><label for="pe-bio">Bio</label>
        <span class="hint">Everyone on KAYTOS can read this. Web addresses you write turn into links.</span>
        <textarea id="pe-bio" rows="6">${esc(d.bio)}</textarea><span class="pe-count" id="pe-count"></span></div>
      <div class="field"><label>Links</label><div id="pe-links">${(d.links.length ? d.links : [{}]).map(row).join('')}</div>
        <button class="linkbtn" type="button" id="pe-add">Add a link</button></div>
      <p class="hint">Your name and picture come from the game and Steam.</p>
      <div class="pe-err" id="pe-err" role="alert"></div>
      <div class="actions"><button class="btn primary" type="submit">Save</button><button class="btn ghost" type="button" id="pe-cancel">Cancel</button></div>
    </form>`;
  const $ = (s) => dlg.querySelector(s);
  const bio = $('#pe-bio'), links = $('#pe-links'), add = $('#pe-add'), save = $('[type=submit]');
  const refresh = () => {
    const n = Array.from(bio.value.trim()).length;
    $('#pe-count').textContent = `${n} / ${d.limits.bio}`;
    $('#pe-count').classList.toggle('over', n > d.limits.bio);
    add.hidden = links.children.length >= d.limits.links;
  };
  bio.addEventListener('input', refresh);
  add.addEventListener('click', () => { links.insertAdjacentHTML('beforeend', row()); links.lastElementChild.querySelector('input').focus(); refresh(); });
  links.addEventListener('click', (e) => { if (e.target.closest('.pe-x')) { e.target.closest('.pe-link').remove(); refresh(); } });
  $('#pe-cancel').addEventListener('click', () => dlg.close());
  $('form').addEventListener('submit', async (e) => {
    e.preventDefault();
    save.disabled = true;
    $('#pe-err').textContent = '';
    try {
      await hns.account.call('POST', '/profile', {
        bio: bio.value,
        links: [...links.children].map((r) => ({ label: r.querySelector('[name=label]').value, url: r.querySelector('[name=url]').value.trim() })).filter((l) => l.url)
      });
      dlg.close();
      toast('Profile saved.', 'ok');
      route(true);
    } catch (err) {
      $('#pe-err').textContent = cleanError(err);
      save.disabled = false;
    }
  });
  refresh();
  dlg.showModal();
  bio.focus();
}

document.addEventListener('click', async (e) => {
  const t = e.target.closest && e.target.closest('[data-ext],[data-pf-edit],[data-pf-copy],[data-pf-game],[data-pf-more],[data-pf-clear]');
  if (!t) return;
  if (t.dataset.ext) {
    if (!hns.openLink) return;           // website: a normal link, opens in a new tab
    e.preventDefault();
    hns.openLink(t.dataset.ext);
  } else if ('pfEdit' in t.dataset) editProfile();
  else if ('pfCopy' in t.dataset) {
    const link = (hns.web ? location.origin : 'https://kaytos.xyz') + '/#/player/' + encodeURIComponent(pf.id);
    try { await navigator.clipboard.writeText(link); toast('Profile link copied.', 'ok'); } catch { toast(link); }
  } else if (t.dataset.pfGame) {
    const next = t.dataset.pfGame;
    if ((game === 'csgo') === (next === 'csgo')) return;
    setGame(next);
    route(true);
  } else if ('pfMore' in t.dataset) {
    if (pf.busy || pf.next == null) return;
    pf.busy = true; t.disabled = true;
    const id = pf.id;
    try {
      const more = await pfMore(id, pf.next);
      const list = document.getElementById('pf-list');
      if (list && pf.id === id) list.insertAdjacentHTML('beforeend', more.map(pfMatchRow).join(''));
      t.hidden = pf.next == null;
    } catch (err) { toast(cleanError(err), 'bad'); }
    pf.busy = false; t.disabled = false;
  } else if ('pfClear' in t.dataset) {
    if (!confirm('Remove the bio and links from this profile?')) return;
    try {
      await hns.account.call('POST', `/profile/${encodeURIComponent(pf.id)}/clear`);
      toast('Bio removed.', 'ok');
      route(true);
    } catch (err) { toast(cleanError(err), 'bad'); }
  }
});
