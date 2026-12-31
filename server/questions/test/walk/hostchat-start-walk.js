'use strict';
// node hostchat-start-walk.js: the first moments of a share. How long until a picture goes out, and that none holds the page's text,
// when the captured screen runs behind the page (so the first pictures show the page from before its marks were drawn).
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');

async function page(walk) {
  const p = await walk.open('start', '/present/audience.html', { rewrite: false, w: 1000, h: 700 });
  await p.until('document.readyState === "complete"');
  for (const f of ['hostchat-rules.js', 'hostchat-files.js', 'hostchat-media.js', 'hostchat-notify.js', 'hostchat-find.js', 'hostchat-core.js', 'hostchat-panel.js', 'hostchat-look.js', 'hostchat.js']) await p.ev(`new Promise((ok) => { const s = document.createElement('script'); s.src = '/present/${f}'; s.onload = () => ok(1); document.head.appendChild(s); })`);
  await p.ev("document.documentElement.style.background = document.body.style.background = '#fff'; document.body.className = ''; 1");
  await p.ev(fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8'));
  return p;
}

(async () => {
  const walk = await start(() => null);
  let failed = 0;
  try {
    for (const lag of [90, 300, 600, 1000]) for (const two of [false, true]) {
      const p = await page(walk), name = `captured ${lag} ms behind, ${two ? 'two screens' : 'one screen'}`;
      // (the page's own text is on screen since before the share)
      await p.ev(`Object.defineProperty(window.screen, 'isExtended', { configurable: true, get: () => ${two} });
        __t.strict = true; __t.lag = ${lag}; __t.view = { x: 40, y: 40, on: true }; __t.share(1512, 982, 1); __t.make(); 1`);
      await wait(1200);
      await p.ev(`__t.sends = 0; __t.at0 = performance.now(); __t.apply(); const i = setInterval(() => { if (__t.sends) { __t.first = performance.now() - __t.at0; clearInterval(i); } }, 5); 1`);
      await wait(2500);
      const [first, leaks] = await p.ev('[Math.round(__t.first || 0), __t.leaks]');
      if (process.env.DBG) console.log(await p.ev('JSON.stringify([__t.chat.state().stats.action, __t.chat.state().stats.sent, __t.written, __t.read, __t.card(), __t.leakShot])'));
      const ok = leaks === 0 && first > 0;
      if (!ok) failed++;
      console.log((ok ? 'ok   ' : 'LEAK ') + name + ': first picture after ' + first + ' ms, ' + leaks + ' with page text');
      await p.close();
    }
  } finally { await walk.stop(); }
  process.exit(failed ? 1 : 0);
})().catch((e) => { console.log(e); process.exit(1); });
