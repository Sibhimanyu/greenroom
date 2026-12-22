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
  // scroll-linked scenes: --p goes 0 to 1 as a pinned scene plays
  const scenes = [...document.querySelectorAll('.scrub')];
  if (scenes.length && !reduce) {
    const wide = matchMedia('(min-width: 900px)');
    let ticking = false;
    const run = () => {
      ticking = false;
      const vh = innerHeight;
      for (const el of scenes) {
        const r = el.getBoundingClientRect();
        if (r.bottom < -vh || r.top > vh * 2) continue;
        let p;
        if (el.classList.contains('hh')) p = -r.top / (r.height - vh);
        else if (wide.matches) p = (vh * .55 - r.top) / (r.height - vh * .45);
        else { const v = (el.querySelector('.sp-vis') || el.querySelector('.scn-pin') || el).getBoundingClientRect(); p = (vh * .9 - v.top) / (vh * .8); }
        el.style.setProperty('--p', Math.min(1, Math.max(0, p)).toFixed(4));
      }
    };
    const ask = () => { if (!ticking) { ticking = true; requestAnimationFrame(run); } };
    addEventListener('scroll', ask, { passive: true }); addEventListener('resize', ask); run();
  } else scenes.forEach(el => el.style.setProperty('--p', 1));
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

// Greenroom window: Meeting · Studio · Stage tabs switch the window's contents
document.querySelectorAll('.rx-main .mseg[role="tablist"]').forEach((list) => {
  const win = list.closest('.mw');
  const tabs = [...list.querySelectorAll('[role="tab"]')];
  const pick = (tab, focus) => {
    const mode = tab.dataset.mode;
    if (win.dataset.mode === mode) return;
    tabs.forEach((t) => { const on = t === tab; t.classList.toggle('on', on); t.setAttribute('aria-selected', on); t.tabIndex = on ? 0 : -1; });
    const cur = win.querySelector('.mw-body:not([hidden])');
    const next = win.querySelector(`.mw-body[data-pane="${mode}"]`);
    win.dataset.mode = mode;
    const swap = () => { if (cur) { cur.hidden = true; cur.setAttribute('aria-hidden', 'true'); cur.classList.remove('fading'); } next.hidden = false; next.removeAttribute('aria-hidden'); next.classList.add('fading'); requestAnimationFrame(() => requestAnimationFrame(() => next.classList.remove('fading'))); };
    if (cur && !matchMedia('(prefers-reduced-motion: reduce)').matches) { cur.classList.add('fading'); setTimeout(swap, 200); } else swap();
    if (focus) tab.focus();
  };
  tabs.forEach((tab, i) => {
    tab.addEventListener('click', () => pick(tab));
    tab.addEventListener('keydown', (e) => {
      const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
      if (d) { e.preventDefault(); pick(tabs[(i + d + tabs.length) % tabs.length], true); }
    });
  });
});

// Cloud carousel: cards on a tilted arc. Scroll turns it; drag, arrows, dots and keys move one card.
(() => {
  const sec = document.querySelector('.crs');
  if (!sec) return;
  const cards = [...sec.querySelectorAll('.crs-card')];
  const dots = [...sec.querySelectorAll('.crs-dot')];
  const stage = sec.querySelector('.crs-stage');
  const ring = sec.querySelector('.crs-ring');
  const N = cards.length;
  const mark = (i) => dots.forEach((d, j) => d.setAttribute('aria-current', j === i ? 'true' : 'false'));
  const reduce = matchMedia('(prefers-reduced-motion: reduce)').matches;

  // phones get the flat swipe row; the 3D ring is for wide screens
  if (reduce || matchMedia('(max-width: 640px)').matches) {
    let cur = 0; mark(0);
    const go = (i) => { cur = (i + N) % N; ring.scrollTo({ left: cards[cur].offsetLeft - (ring.clientWidth - cards[cur].offsetWidth) / 2 }); mark(cur); };
    sec.querySelectorAll('.crs-arrow').forEach((b) => b.addEventListener('click', () => go(cur + Number(b.dataset.step))));
    dots.forEach((d) => d.addEventListener('click', () => go(Number(d.dataset.go))));
    ring.addEventListener('scroll', () => {
      const mid = ring.scrollLeft + ring.clientWidth / 2;
      let best = 0, bd = Infinity;
      cards.forEach((c, i) => { const d = Math.abs(c.offsetLeft + c.offsetWidth / 2 - mid); if (d < bd) { bd = d; best = i; } });
      if (best !== cur) { cur = best; mark(cur); }
    }, { passive: true });
    return;
  }

  sec.classList.add('is-3d');
  const STEP = 30, SPAN = N * STEP;
  let R = 1200, W = 600, drag = 0, cur = -1, raf = 0, tween = 0;

  const size = () => { W = cards[0].offsetWidth; R = W * (innerWidth < 700 ? 1.75 : 2.05); };
  const progress = () => {
    const r = sec.getBoundingClientRect();
    const tot = r.height - innerHeight;
    return tot > 0 ? Math.min(1, Math.max(0, -r.top / tot)) : 0;
  };
  const baseRot = () => progress() * (N - 1) * STEP;

  const render = () => {
    raf = 0;
    const rot = baseRot() + drag;
    ring.style.transform = `rotateX(5deg) rotateZ(-3deg) translateZ(${-R}px)`;
    cards.forEach((c, i) => {
      let a = i * STEP - rot;
      a = ((((a + SPAN / 2) % SPAN) + SPAN) % SPAN) - SPAN / 2;
      const abs = Math.abs(a);
      c.style.transform = `rotateY(${a.toFixed(2)}deg) translateZ(${R}px)`;
      c.style.opacity = abs > 66 ? 0 : (1 - Math.pow(abs / 74, 1.6)).toFixed(3);
      c.style.visibility = abs > 66 ? 'hidden' : 'visible';
      c.style.zIndex = String(100 - Math.round(abs));
      c.setAttribute('aria-hidden', abs > 15 ? 'true' : 'false');
    });
    const idx = ((Math.round(rot / STEP) % N) + N) % N;
    if (idx !== cur) { cur = idx; mark(idx); }
  };
  const ask = () => { if (!raf) raf = requestAnimationFrame(render); };

  const animateTo = (target) => {
    cancelAnimationFrame(tween);
    const from = drag, t0 = performance.now(), dur = 520;
    const stepFn = (now) => {
      const k = Math.min(1, (now - t0) / dur);
      drag = from + (target - from) * (1 - Math.pow(1 - k, 3));
      render();
      if (k < 1) tween = requestAnimationFrame(stepFn);
    };
    tween = requestAnimationFrame(stepFn);
  };
  const snapped = () => Math.round((baseRot() + drag) / STEP) * STEP;
  const move = (n) => animateTo(snapped() + n * STEP - baseRot());
  const goTo = (i) => {
    const rot = snapped();
    const at = ((Math.round(rot / STEP) % N) + N) % N;
    let d = ((i - at) % N + N) % N;
    if (d > N / 2) d -= N;
    animateTo(rot + d * STEP - baseRot());
  };

  sec.querySelectorAll('.crs-arrow').forEach((b) => b.addEventListener('click', () => move(Number(b.dataset.step))));
  dots.forEach((d) => d.addEventListener('click', () => goTo(Number(d.dataset.go))));
  stage.addEventListener('keydown', (e) => {
    if (e.key === 'ArrowRight') { e.preventDefault(); move(1); }
    if (e.key === 'ArrowLeft') { e.preventDefault(); move(-1); }
  });

  let sx = 0, sy = 0, sd = 0, down = false, horiz = null;
  stage.addEventListener('pointerdown', (e) => {
    if (e.button !== 0) return;
    down = true; horiz = e.pointerType === 'mouse' ? true : null;
    sx = e.clientX; sy = e.clientY; sd = drag;
    cancelAnimationFrame(tween);
  });
  stage.addEventListener('pointermove', (e) => {
    if (!down) return;
    const dx = e.clientX - sx, dy = e.clientY - sy;
    if (horiz === null && (Math.abs(dx) > 8 || Math.abs(dy) > 8)) horiz = Math.abs(dx) > Math.abs(dy);
    if (!horiz) return;
    if (!stage.hasPointerCapture(e.pointerId)) { stage.setPointerCapture(e.pointerId); stage.classList.add('grab'); }
    drag = sd - (dx / W) * STEP;
    ask();
  });
  const up = () => {
    if (!down) return;
    down = false; stage.classList.remove('grab');
    if (horiz) animateTo(snapped() - baseRot());
  };
  stage.addEventListener('pointerup', up);
  stage.addEventListener('pointercancel', up);

  addEventListener('scroll', ask, { passive: true });
  addEventListener('resize', () => { size(); ask(); });
  size(); render();
})();

/* Footer copy buttons (Greenroom Lab agent install command) */
(function () {
  var btns = document.querySelectorAll('[data-copy]');
  for (var i = 0; i < btns.length; i++) (function (b) {
    var src = document.getElementById(b.getAttribute('data-copy'));
    if (!src || !navigator.clipboard) { b.hidden = true; return; }
    b.addEventListener('click', function () {
      navigator.clipboard.writeText(src.textContent).then(function () {
        b.textContent = 'Copied'; setTimeout(function () { b.textContent = 'Copy'; }, 1600);
      });
    });
  })(btns[i]);
})();
