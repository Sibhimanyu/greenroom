// The logo cover off the page's thread (hostchat.js): read, searched, drawn and written here, so the page's encoder and audience
// screen get their turn. One worker for one covered copy. What the page knows arrives as a snapshot, asked for ten times a
// second; an old one counts for nothing that would let the page be seen.
"use strict";
(function () {
  const q = self.location.search;
  importScripts("/present/hostchat-rules.js" + q, "/present/hostchat-find.js" + q, "/present/hostchat-core.js" + q);
  const R = self.GreenroomHostChatRules, Core = self.GreenroomHostChatCore;
  const OLD_MS = 300, SPEED_MS = 6000;   // OLD_MS: less than the rules wait before the card gives way (FRONT_MS)
  let core = null, page = null, pageAt = 0, logo = null, ticker = 0, speedTimer = 0, said = 0, spoke = false, asking = false;
  const fresh = () => performance.now() - pageAt < OLD_MS;
  const tell = () => {
    if (!core) return;
    // words going off: counted as on until the page says it has taken them off (`heard`)
    const off = spoke && !core.words;
    spoke = core.words;
    if (off) core.unsaid(true); else if (core.words) core.unsaid(false);
    postMessage({ said: { words: core.words, away: core.away, off: core.off, seen: core.seen, odd: core.odd, carded: core.carded }, id: off ? ++said : 0 });
  };
  function start(m) {
    const writer = m.writable.getWriter(), reader = m.readable.getReader();
    page = m.page; pageAt = performance.now();
    core = Core.create({ R, writer, blank: m.blank, ask: () => { if (!asking) { asking = true; postMessage({ ask: 1 }); } }, opts: {
      window: m.window, state: () => page.state,
      // nothing said for a while: not known to be seen bare, not known to be free to be elsewhere
      points: () => (fresh() ? page.points : null), free: () => fresh() && page.free, recoloured: () => page.recoloured,
      here: (W, H) => !!page.screens && R.onCaptured(page.screens.list, page.screens.current, W, H),
      size: () => page.size, card: Core.painter(() => logo),
      note: (info) => postMessage({ note: info, stats: { frames: core.stats.frames, sent: core.stats.sent, search: core.stats.search, action: core.stats.action, level: core.stats.level } }),
      onState: tell, onFail: (why) => postMessage({ fail: why }),
    } });
    (async () => {
      for (;;) {
        const r = await reader.read().catch(() => ({ done: true }));
        if (r.done || !r.value) break;
        core.take(r.value);
      }
      postMessage({ done: 1 });
    })();
    ticker = setInterval(() => { postMessage({ page: 1 }); core.tick(); }, 100);
    speedTimer = setInterval(() => postMessage({ speed: core.speed() }), m.speedMs || SPEED_MS);
  }
  self.onmessage = (e) => {
    const m = e.data || {};
    if (m.start) start(m.start);
    else if (m.logo) logo = m.logo;
    else if (m.page) { page = m.page; pageAt = performance.now(); }
    else if (!core) { if (m.frame) m.frame.close(); }
    else if ("frame" in m) { asking = false; if (m.frame) core.take(m.frame); }
    else if ("still" in m) core.still(m.still);
    else if (m.blank) { core.blank(); spoke = false; core.unsaid(false); }
    else if (m.heard) { if (m.heard === said) core.unsaid(false); }
    else if (m.stop) { clearInterval(ticker); clearInterval(speedTimer); core.stop(); }
  };
  postMessage({ ready: 1 });
})();
