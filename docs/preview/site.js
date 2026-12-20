{
  document.documentElement.classList.add('js');
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;
  // mobile menu
  const btn = document.querySelector('.menu'), sheet = document.querySelector('.sheet');
  if (btn && sheet) btn.addEventListener('click', () => {
    const open = sheet.classList.toggle('open');
    btn.setAttribute('aria-expanded', open);
  });
  // hero entrance
  const ui = document.querySelector('.stagef.anim');
  if (ui) { if (reduce) ui.classList.remove('pre'); else setTimeout(() => ui.classList.remove('pre'), 350); }
  // home hero: fade in the floating pieces
  const hh = document.querySelector('.hh');
  if (hh) requestAnimationFrame(() => hh.classList.add('up'));
  // cycling note in the home hero
  const tt = document.getElementById('toast-t');
  if (tt && !reduce) { const m = ['Maya raised a hand', 'Arjun asked a question', '18 people joined']; let k = 0; setInterval(() => { k = (k + 1) % m.length; tt.textContent = m[k]; }, 4000); }
  // tabs
  document.querySelectorAll('[role=tablist]').forEach(list => {
    const tabs = [...list.querySelectorAll('[role=tab]')];
    const pick = t => tabs.forEach(x => { const on = x === t; x.setAttribute('aria-selected', on); x.tabIndex = on ? 0 : -1; document.getElementById(x.getAttribute('aria-controls')).hidden = !on; });
    tabs.forEach((t, i) => {
      t.addEventListener('click', () => pick(t));
      t.addEventListener('keydown', e => { const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key]; if (d) { const n = tabs[(i + d + tabs.length) % tabs.length]; n.focus(); pick(n); } });
    });
  });
  // generated bars
  document.querySelectorAll('[data-bars]').forEach(el => {
    const n = +el.dataset.bars, fast = (el.dataset.fast || '').split('-').map(Number); let h = '';
    for (let i = 0; i < n; i++) { const v = 28 + Math.abs(Math.sin(i * .7) * Math.cos(i * .23)) * 66; const f = fast.length === 2 && i >= fast[0] && i <= fast[1] ? ' class="f"' : ''; h += `<i${f} style="height:${v.toFixed(0)}%"></i>`; }
    el.innerHTML = h;
  });
  // features: light up the item in view, swap the sticky picture
  const items = [...document.querySelectorAll('.item')], vs = [...document.querySelectorAll('.stick .v')];
  if (items.length) {
    const set = i => { items.forEach((x, j) => x.classList.toggle('on', j === i)); vs.forEach((v, j) => v.classList.toggle('off', j !== i)); };
    set(0);
    const io = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) set(items.indexOf(e.target)); }), { rootMargin: '-45% 0px -50% 0px' });
    items.forEach(x => io.observe(x));
  }
  // reveal blocks as they scroll into view
  const rv = [...document.querySelectorAll('.rv')];
  if (rv.length) {
    if (reduce || !('IntersectionObserver' in window)) rv.forEach(e => e.classList.add('seen'));
    else { const o = new IntersectionObserver(es => es.forEach(e => { if (e.isIntersecting) { e.target.classList.add('seen'); o.unobserve(e.target); } }), { rootMargin: '0px 0px -12% 0px' }); rv.forEach(e => o.observe(e)); }
  }
  // story: timeline line fills as you scroll
  const tl = document.querySelector('.tl');
  if (tl) {
    const fill = tl.querySelector('.fill'), chs = [...tl.querySelectorAll('.ch')];
    const upd = () => {
      const r = tl.getBoundingClientRect(), mid = innerHeight * .6;
      const p = Math.max(0, Math.min(1, (mid - r.top) / r.height));
      fill.style.setProperty('--p', (reduce ? 100 : p * 100) + '%');
      chs.forEach(c => c.classList.toggle('seen', reduce || c.getBoundingClientRect().top < mid));
    };
    addEventListener('scroll', upd, { passive: true }); addEventListener('resize', upd); upd();
  }
}
