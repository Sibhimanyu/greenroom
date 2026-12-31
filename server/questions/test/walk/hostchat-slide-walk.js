'use strict';
// node hostchat-slide-walk.js [filter]: the page is slid off the shared screen, swiped to another desktop, shrunk and brought
// back, in headless Chrome over the drawn screen. EVERY outgoing picture is looked at: none may hold one pixel of the page's
// text or of the chat (plans/rooms/briefs/night-4-card.md). Also how long the share stands still.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');
const only = process.argv[2] || '';

async function page(walk) {
  const p = await walk.open('slide', '/present/audience.html', { rewrite: false, w: 1000, h: 700 });
  await p.until('document.readyState === "complete"');
  for (const f of ['hostchat-rules.js', 'hostchat-files.js', 'hostchat-media.js', 'hostchat-notify.js', 'hostchat-find.js', 'hostchat-core.js', 'hostchat-panel.js', 'hostchat-look.js', 'hostchat.js']) await p.ev(`new Promise((ok) => { const s = document.createElement('script'); s.src = '/present/${f}'; s.onload = () => ok(1); document.head.appendChild(s); })`);
  await p.ev("document.documentElement.style.background = document.body.style.background = '#fff'; document.body.className = ''; 1");
  await p.ev(fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8'));
  return p;
}

// how long no new picture went out, at most, while `run` ran (the last one again does not count)
const stillest = (p) => p.ev('(() => { const t = __t.gaps; __t.gaps = []; return Math.round(Math.max(0, ...t)); })()');

async function run(walk, s, fps, slow = +process.env.SLOW || 0) {
  const W = Math.round(1512 * s), H = Math.round(982 * s), p = await page(walk), out = { leaks: {}, stands: {} };
  const home = { x: 40, y: 40, z: 1 };
  // SLOW=100: a slow computer on purpose, every picture that much dearer (under 125 ms: the card is never given up)
  if (slow) await p.ev(`{ const R = GreenroomHostChatRules, step = R.step; R.step = (a, b, c) => { for (const end = performance.now() + ${slow}; performance.now() < end;); return step(a, b, c); }; } 1`);
  await p.ev(`__t.strict = true; __t.lag = ${+process.env.LAG || 0}; __t.rate = ${fps}; __t.screen.bg = '#f2d7a0'; __t.view = { x: 40, y: 40, on: true }; __t.share(${W}, ${H}, ${s}); __t.make(); __t.apply();
    __t.gaps = []; { let at = performance.now(), n = 0; setInterval(() => { const st = __t.chat.state().stats; if (!st || st.action !== 'hold') at = performance.now(); else __t.gaps.push(performance.now() - at); }, 8); } 1`);
  await wait(900);
  await p.ev('__t.button.click(); 1');
  await p.ev("__t.chat.heard({ type: 'chat', id: 'h1', text: 'Two minutes left', from: { name: 'Maya', role: 'moderator' } }); 1");
  assert.ok(await p.until('__t.words()', 8), 'the words are up');
  const settle = async () => { await p.ev(`__t.view = { x: 40, y: 40, on: true, z: 1 }; __t.at = null; __t.behind(false); 1`); assert.ok(await p.until('__t.words()', 8), 'the words come back ' + await p.ev('JSON.stringify(__t.chat.state().stats.action)')); await wait(200); };
  let before = 0;
  const step = async (name, go) => {
    if (only && !name.includes(only)) return;
    await settle(); await stillest(p); await p.ev('__t.dbg = []');
    before = await p.ev('__t.leaks');
    await go();
    const n = (await p.ev('__t.leaks')) - before;
    if (n) { out.leaks[name] = n; if (process.env.DBG) console.log(name, await p.ev('JSON.stringify([__t.chat.state().failed, __t.chat.state().stats.level, __t.chat.state().stats.ms.slice(-20).map(Math.round), __t.dbg.slice(0, 8)])')); }
    out.stands[name] = await stillest(p);
    out.checked = (await p.ev('__t.written + __t.read'));
  };
  const off = { left: { x: -1100 * s }, right: { x: W + 100 * s }, up: { y: -800 * s }, down: { y: H + 100 * s }, 'up left': { x: -1100 * s, y: -800 * s }, 'down right': { x: W + 100 * s, y: H + 100 * s }, 'up right': { x: W + 100 * s, y: -800 * s }, 'down left': { x: -1100 * s, y: H + 100 * s } };
  const move = (to, ms, drag) => p.ev(`__t.move(${JSON.stringify(to)}, ${ms}, ${!!drag})`);
  for (const [how, to] of Object.entries(off)) {
    // a desktop slides away: the window itself does not move; the browser says hidden part of the way through
    await step('swipe ' + how, async () => {
      await p.ev(`__t.move(${JSON.stringify(to)}, 300); 1`); await wait(150);
      await p.ev("__t.isHidden = true; document.dispatchEvent(new Event('visibilitychange')); 1"); await wait(1400);
      // and back: still said to be hidden while the first of it comes in
      await p.ev(`__t.move(${JSON.stringify(home)}, 300); 1`); await wait(150);
      await p.ev("__t.isHidden = false; document.dispatchEvent(new Event('visibilitychange')); 1"); await wait(500);
    });
    // fingers resting half way through a swipe: nothing says hidden
    await step('held swipe ' + how, async () => { const half = {}; for (const k in to) half[k] = (home[k] + to[k]) / 2; await move(half, 200); await wait(900); await move(to, 200); await wait(100); await move(home, 250); await wait(500); });
    await step('drag ' + how, async () => { await move(to, 1500, true); await wait(300); await move(home, 1500, true); await wait(400); });
    await step('flick ' + how, async () => { await move(to, 300, true); await wait(100); await move(home, 300, true); await wait(400); });
  }
  // a small way off, and stay: one, two or three corners in view
  for (const [how, to] of [['half left', { x: -500 * s }], ['half down', { y: H - 350 * s }], ['one corner left', { x: W - 120 * s, y: H - 100 * s }]]) {
    await step('stays ' + how, async () => { await move(Object.assign({ x: 40, y: 40 }, to), 500, true); await wait(2000); });
  }
  await step('shrinks to a fifth and back', async () => { await move({ z: 0.2 }, 300); await wait(1500); await move({ z: 1 }, 300); await wait(500); });
  await step('shrinks to two thirds and stays', async () => { await move({ z: 0.66 }, 300); await wait(1200); });
  await step('another desktop with nothing of ours', async () => {
    await p.ev("__t.view.on = false; __t.isHidden = true; document.dispatchEvent(new Event('visibilitychange')); 1"); await wait(1500);
    assert.ok(await p.until('__t.sends > ' + ((await p.ev('__t.sends')) + 4), 3), 'the other desktop goes out live');   // (a busy computer sends fewer a second)
  });
  await p.close();
  return out;
}

(async () => {
  const walk = await start(() => null);
  let failed = 0;
  try {
    for (const s of (process.env.SCALES || '1,1.5,2').split(',').map(Number)) for (const fps of (process.env.FPS || '30,60').split(',').map(Number)) {
      try {
        const out = await run(walk, s, fps);
        const bad = Object.keys(out.leaks).length;
        if (bad) failed++;
        console.log((bad ? 'LEAK ' : 'ok   ') + 'scale ' + s + ' at ' + fps + ': ' + (bad ? JSON.stringify(out.leaks) : 'no page text or chat in any of ' + out.checked + ' pictures'));
        console.log('     longest the share stood still, ms: ' + JSON.stringify(out.stands));
      } catch (e) { failed++; console.log('FAIL scale ' + s + ' at ' + fps + ': ' + e.message); }
    }
    // and once as a slow computer, where pictures are far apart: a flick is over before the next one
    if (!process.env.SCALES && !process.env.SLOW) {
      const out = await run(walk, 2, 30, 75), bad = Object.keys(out.leaks).length;
      if (bad) failed++;
      console.log((bad ? 'LEAK ' : 'ok   ') + 'a slow computer, scale 2: ' + (bad ? JSON.stringify(out.leaks) : 'no page text or chat in any of ' + out.checked + ' pictures'));
    }
    if (walk.errors.length) { failed++; console.log('page errors:\n' + walk.errors.join('\n')); }
  } finally { await walk.stop(); }
  process.exit(failed ? 1 : 0);
})();
