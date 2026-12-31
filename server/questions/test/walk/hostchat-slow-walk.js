'use strict';
// node hostchat-slow-walk.js: a computer too slow for the card (each picture made slow on purpose). It keeps the card however slow the
// computer is: slower only means fewer pictures a second. Quick again, it goes back up.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');

(async () => {
  const walk = await start(() => null);
  let failed = 0;
  try {
    const p = await walk.open('slow', '/present/audience.html', { rewrite: false, w: 1000, h: 700 });
    await p.until('document.readyState === "complete"');
    for (const f of ['hostchat-rules.js', 'hostchat-files.js', 'hostchat-media.js', 'hostchat-notify.js', 'hostchat-find.js', 'hostchat-core.js', 'hostchat-panel.js', 'hostchat-look.js', 'hostchat.js']) await p.ev(`new Promise((ok) => { const s = document.createElement('script'); s.src = '/present/${f}'; s.onload = () => ok(1); document.head.appendChild(s); })`);
    await p.ev("document.documentElement.style.background = document.body.style.background = '#fff'; document.body.className = ''; 1");
    await p.ev(fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8'));
    await p.ev(`{ const R = GreenroomHostChatRules, step = R.step; __t.slow = 0; R.step = (a, b, c) => { for (const end = performance.now() + __t.slow; performance.now() < end;); return step(a, b, c); }; }
      __t.strict = true; __t.screen.bg = '#f2d7a0'; __t.view = { x: 40, y: 40, on: true }; __t.share(1512, 982, 1); __t.make(); __t.apply(); 1`);
    await wait(900);
    await p.ev('__t.button.click(); 1');
    await p.ev("__t.chat.heard({ type: 'chat', id: 'h1', text: 'Two minutes left', from: { name: 'Maya', role: 'moderator' } }); 1");
    assert.ok(await p.until('__t.words()', 8), 'the words are up');
    const level = () => p.ev('__t.chat.state().stats.level');

    await p.ev('__t.slow = 70; 1'); await wait(20000);
    assert.strictEqual(await level(), 3, 'the lowest step');
    assert.ok(await p.ev('__t.words()'), '70 ms a picture keeps up at 8 a second: card and words stay');
    assert.strictEqual(await p.ev('__t.leaks'), 0, 'no page text in any picture');
    console.log('ok   70 ms a picture for 20 s: lowest step, card kept');

    // far too slow for any step: fewer pictures, and the card never goes, not for a moment
    await p.ev('__t.slow = 700; window.__bare = 0; window.__was = __t.written; 1');
    for (let i = 0; i < 30; i++) { await wait(1000); const c = await p.ev('__t.card()'); assert.ok(c.page === 0 && c.off < 50, 'the card at ' + i + ' s: ' + JSON.stringify(c)); }
    assert.strictEqual(await level(), 5, 'two pictures a second at most');
    assert.strictEqual(await p.ev('__t.leaks'), 0, 'no page text and no chat words in any picture');
    assert.ok(await p.ev('__t.words()'), 'the chat stays readable to the presenter');
    assert.ok(await p.ev('__t.written - __was > 10'), 'pictures still go out');
    console.log('ok   700 ms a picture for 30 s: covered all the time, words kept');

    await p.ev('__t.slow = 0; 1');
    assert.ok(await p.until('__t.chat.state().stats.level === 0', 60), 'quick again: back up by itself');
    assert.strictEqual(await p.ev('__t.leaks'), 0);
    console.log('ok   quick again: every picture, still covered');
    if (walk.errors.length) throw new Error(walk.errors.join('\n'));
  } catch (e) {
    failed = 1; console.log('FAIL ' + e.message);
  }
  finally { await walk.stop(); }
  process.exit(failed);
})();
