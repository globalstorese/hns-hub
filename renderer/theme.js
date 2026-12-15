// HNS night theme helpers: numbers count up when a page opens.
// Only on a new page (not on the live refreshes every few seconds).
(() => {
  const view = document.getElementById('view');
  if (!view || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const SEL = '.tj-stats .v, .score .num, .rank-big, .tile .v, .tj-psum .v, .q-count b';
  let lastHash = null;
  let timer = 0;

  function countUp(el) {
    const text = el.textContent.trim();
    const m = text.match(/^(\d{1,7})(\s*\/\s*\d+)?$/);     // "151" or "3 / 32"
    if (!m) return;
    const end = Number(m[1]);
    if (end < 2) return;
    const tail = m[2] || '';
    const start = performance.now();
    const dur = Math.min(900, 380 + end * 4);
    const step = (now) => {
      if (!el.isConnected) return;
      const t = Math.min(1, (now - start) / dur);
      const e = 1 - Math.pow(1 - t, 3);
      el.textContent = Math.round(end * e) + tail;
      if (t < 1) requestAnimationFrame(step);
      else el.textContent = text;
    };
    el.textContent = '0' + tail;
    requestAnimationFrame(step);
  }

  new MutationObserver(() => {
    clearTimeout(timer);
    timer = setTimeout(() => {
      if (location.hash === lastHash || view.querySelector('.loading')) return;
      const els = view.querySelectorAll(SEL);
      if (!els.length) return;
      lastHash = location.hash;
      els.forEach(countUp);
    }, 30);
  }).observe(view, { childList: true });
})();
