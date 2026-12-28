// Ground truth, from the test's own markers. Evaluated in a page's own world and in the recorder's world; the recorder
// itself never reads data-truth.
'use strict';
module.exports = `window.__t = window.__t || (() => {
  const all = (root = document, out = []) => { for (const e of root.querySelectorAll('*')) { out.push(e); if (e.shadowRoot) all(e.shadowRoot, out); } return out; };
  const el = t => all().find(e => e.dataset && e.dataset.truth === t);
  const owner = e => { for (let n = e; n; n = n.parentElement || (n.getRootNode() && n.getRootNode().host)) if (n.dataset && n.dataset.truth) return n.dataset.truth; return ''; };
  const deepAt = (x, y) => { let h = document.elementFromPoint(x, y); while (h && h.shadowRoot) { const k = h.shadowRoot.elementFromPoint(x, y); if (!k || k === h) break; h = k; } return h; };
  return {
    el, owner,
    list: () => all().filter(e => e.dataset && e.dataset.truth && e.checkVisibility({ visibilityProperty: true })).map(e => e.dataset.truth),
    has: t => !!el(t),
    aim: (t, block, jitter) => { const e = el(t); if (!e) return false; e.scrollIntoView({ block, inline: 'nearest', behavior: 'instant' }); if (jitter) scrollBy(0, jitter); return true; },
    state: t => { const e = el(t); if (!e) return null; const b = e.getBoundingClientRect(); return { rect: [b.left, b.top, b.width, b.height], scroll: [scrollX, scrollY], vw: innerWidth, vh: innerHeight }; },
    hit: (x, y) => { const h = deepAt(x, y); return h ? owner(h) : ''; },
    /** Scrolls the page and its boxes somewhere. */
    wander: (a, b, c) => {
      const boxes = all().filter(e => e.scrollHeight > e.clientHeight + 40 && e.clientHeight > 60 && /auto|scroll/.test(getComputedStyle(e).overflowY));
      if (a < 0.6) scrollTo(0, b * Math.max(0, document.documentElement.scrollHeight - innerHeight));
      if (boxes.length && c < 0.7) { const x = boxes[Math.floor(c * 1000) % boxes.length]; x.scrollTop = a * b * (x.scrollHeight - x.clientHeight); }
    },
    /** A virtual list draws only the rows in view: bring the one asked for. */
    reveal: t => { const m = /^(msg|prof)(\\d+)$/.exec(t), v = document.querySelector('.v'); if (m && v) v.scrollTop = Math.max(0, m[2] * 40 - 180); },
    frames: () => Array.from(document.querySelectorAll('iframe'), f => { const b = f.getBoundingClientRect(); return { src: f.src, x: b.left + f.clientLeft, y: b.top + f.clientTop }; }),
    reach: i => { document.querySelectorAll('iframe')[i].scrollIntoView({ block: 'center', behavior: 'instant' }); },
  };
})(); true`;
