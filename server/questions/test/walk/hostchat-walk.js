'use strict';
// node hostchat-walk.js [speed]: the presenter's page over a drawn screen, in headless Chrome. Not one outgoing picture may hold
// a word of the chat, and where the page is the audience gets the card. Pictures go to .context/d27-chat-in-tab/.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');
const ROOT = path.join(__dirname, '../../../..'), PICS = path.join(ROOT, '.context/d27-chat-in-tab');
const save = (name, b64) => fs.writeFileSync(path.join(PICS, name), Buffer.from(b64, 'base64'));
const only = process.argv[2] || '';

const opened = [];
async function page(walk) {
  const p = await walk.open('hostchat', '/present/audience.html', { rewrite: false, w: 1000, h: 700 });
  opened.push(p);
  await p.until('document.readyState === "complete"');
  for (const f of ['hostchat-rules.js', 'hostchat-files.js', 'hostchat-media.js', 'hostchat-notify.js', 'hostchat-find.js', 'hostchat-core.js', 'hostchat-panel.js', 'hostchat-look.js', 'hostchat.js']) await p.ev(`new Promise((ok) => { const s = document.createElement('script'); s.src = '/present/${f}'; s.onload = () => ok(1); document.head.appendChild(s); })`);
  await p.ev("document.documentElement.style.background = document.body.style.background = '#fff'; 1");
  if (process.env.WALK_COVER === 'worker') await p.ev('window.__walkWorker = true; 1');
  await p.ev(fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8'));
  const t = {
    p,
    state: () => p.ev('(() => { const s = __t.chat.state(); delete s.stats; return { ...s, lines: s.lines.length, leaks: __t.leaks, written: __t.written, onSource: __t.onSource, leakShot: __t.leakShot }; })()'),
    until: async (code, sec, what) => { assert.ok(await p.until(code, sec), (what || code) + ' ' + JSON.stringify(await t.state())); },
    async share(W, H, s, surface) { await p.ev(`__t.share(${W}, ${H}, ${s}, ${JSON.stringify(surface || '')}); __t.make(); __t.apply(); 1`); await wait(1200); },
    press: () => p.ev('__t.button.click(); 1'),
    line: (id, text) => p.ev(`__t.chat.heard({ type: 'chat', id: '${id}', text: '${text || 'Two minutes left'}', from: { name: 'Maya', role: 'moderator' } }); 1`),
    note: () => p.ev("(() => { const e = document.querySelector('.hc-panel .hc-under'); return e && !e.hidden ? e.textContent : ''; })()"),
    words: (sec, what) => t.until('__t.words()', sec || 4, what || 'the words are up'),
    card: () => p.ev('__t.card()'),
    // the page's place holds the card and nothing else
    async isCard(what, noLogo) {
      assert.ok(await p.until("__t.chat.state().stats.action === 'card'", 4), what + ': the card is on ' + JSON.stringify(await t.state()));
      await wait(150);
      const c = await t.card();
      assert.deepStrictEqual([c.off, c.page], [0, 0], what + ': only white and the logo ' + JSON.stringify(c));
      assert.ok(noLogo ? c.logo === 0 : c.logo > 200, what + ': the logo ' + JSON.stringify(c));
    },
    // `w` x `h` CSS pixels of page
    size: async (w, h) => { await p.c('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile: false }); await wait(100); },
    pixel: (x, y) => p.ev(`__t.pixel(${Math.round(x)}, ${Math.round(y)})`),
    // the pictures keep going out
    async flows(what) { const n = (await t.state()).written; await wait(600); assert.ok((await t.state()).written > n + 8, what + ': the picture flows ' + JSON.stringify(await t.state())); },
    leaks: async (where) => { const s = await t.state(); assert.strictEqual(s.leaks, 0, where + ': words went out ' + JSON.stringify(s)); },
  };
  return t;
}

const SIZES = [[1, 1512, 982], [1.25, 1920, 1080], [1.5, 1920, 1200], [2, 2990, 1934]];
const near = (a, b, tol) => a.every((v, i) => Math.abs(v - b[i]) <= (tol || 24));
const GREEN = [191, 227, 192], SAND = [242, 215, 160];
const slide = (p, colour) => p.ev(`__t.screen.bg = '${colour}'; __t.screen.n++; 1`);

const cases = {};
const MAGENTA = [255, 0, 255], WINDOW = [122, 138, 153];
for (const [s, W, H] of SIZES) {
  cases[`scale ${s}: card with the chat closed and open, moved, resized, pointer, windows over it, behind and back`] = async (walk) => {
    const t = await page(walk), p = t.p;
    await t.share(W, H, s);
    assert.ok(await p.ev('!__t.onSource && __t.chat.state().covering'), 'covered before the chat is ever opened ' + JSON.stringify([await t.state(), await p.ev('__t.log'), walk.errors]));
    await t.isCard('closed');
    assert.ok(await p.ev('!__t.line.hidden'), 'the page says what the audience sees');
    await t.press();
    await t.line('h1');
    await t.words(5);
    await p.ev("(() => { const f = document.querySelector('.hc-field'); f.value = 'on my way'; })()");
    assert.strictEqual(await t.note(), 'Not shown to the audience or in the recording.');
    await t.isCard('open');
    await slide(p, '#bfe3c0'); await wait(500);
    assert.ok(near(await t.pixel(W - 6, H - 40), GREEN), 'the slide beside the page is live, got ' + await t.pixel(W - 6, H - 40));
    await t.flows('beside');
    // moved: the card follows, the words stay
    for (let i = 1; i <= 15; i++) { await p.ev(`__t.view.x = ${40 - i * 2}; __t.view.y = ${40 - i * 2}; 1`); await wait(33); }
    await wait(500); await t.words(4, 'words after the move'); await t.isCard('moved'); await t.leaks('moved');
    // a mouse pointer wandering over the page is not something in front
    await p.ev('window.__offs = 0; window.__seen = setInterval(() => { if (__t.chat.state().stats.action !== "card" || !__t.words()) window.__offs++; }, 15); 1');
    for (let i = 0; i < 60; i++) { await p.ev(`__t.pointer = { x: ${(i * 53) % 940 + 20}, y: ${(i * 29) % 640 + 20} }; 1`); await wait(33); }
    await p.ev('__t.pointer = { x: 500, y: 352 }; 1'); await wait(900);
    assert.strictEqual(await p.ev('clearInterval(__seen), __offs'), 0, 'card and words stayed on under the pointer');
    await p.ev('__t.pointer = null; 1');
    // a small window in front, the corners free: it is seen, not covered; the words go first
    const r = { x: 40 + 180 * s, y: 40 + 260 * s, w: 340 * s, h: 220 * s };
    await p.ev(`__t.over = [${JSON.stringify(r)}]; 1`);
    await t.until('__t.chat.state().stats.action === "pass"', 3, 'the page shown as it is');
    await wait(200);
    assert.ok(near(await t.pixel(r.x + r.w / 2, r.y + r.h / 2), WINDOW, 6), 'the window is live, got ' + await t.pixel(r.x + r.w / 2, r.y + r.h / 2));
    assert.ok(!(await p.ev('__t.words()')), 'no words while something lies over the page');
    assert.ok((await t.card()).page > 500, 'the page is as captured'); await t.leaks('window in front');
    await t.flows('window in front');
    await p.ev('__t.over = []; 1');
    await t.words(4, 'words back'); await t.isCard('window gone'); await t.leaks('window gone');
    // over one corner: three marks still say where the page is, the card stays whole and the words under it
    await p.ev(`__t.over = [{ x: 0, y: 0, w: ${40 * s + 30 * s}, h: ${40 * s + 30 * s} }]; 1`); await wait(1000);
    assert.ok(await p.ev('__t.words()'), 'one corner covered: words stay'); await t.isCard('one corner covered'); await t.leaks('one corner covered');
    // over two corners: the page is not known any more
    await p.ev(`__t.over = [{ x: 0, y: 0, w: ${W}, h: ${100 * s} }]; 1`); await wait(1000);
    assert.ok(!(await p.ev('__t.words()')), 'two corners covered: words off'); await t.flows('corners'); await t.leaks('two corners covered');
    await p.ev('__t.over = []; 1'); await t.words(4, 'corners free'); await t.leaks('corners free');
    // the window made another size
    await t.size(Math.min(1000, 900), 640); await wait(600); await t.words(4, 'resized'); await t.isCard('resized'); await t.leaks('resized');
    // behind the slides: words off, slides live
    await p.ev('__t.behind(true); 1');
    assert.ok(!(await p.ev('__t.words()')), 'words off at once');
    await wait(500);
    await slide(p, '#f2d7a0'); await wait(400);
    assert.ok(near(await t.pixel(W / 2, H / 2), SAND), 'live behind, got ' + await t.pixel(W / 2, H / 2));
    await t.flows('behind');
    await p.ev('__t.behind(false); 1');
    await t.words(4, 'words back'); await t.isCard('back');
    assert.strictEqual(await p.ev("document.querySelector('.hc-field').value"), 'on my way', 'what was typed is kept');
    await t.leaks('behind and back');
    // the chat closed again: the card stays
    await p.ev("document.querySelector('.hc-x').click(); 1"); await wait(500);
    await t.isCard('chat closed'); assert.ok(await p.ev('!__t.onSource'));
    // the room is left: back to the captured track
    await p.ev('__t.chat.close(); 1');
    await t.until('!__t.chat.state().covering && __t.onSource', 5, 'back to the captured track');
    assert.ok(await p.ev("__t.line.hidden && !document.querySelector('.hc-mark')"));
    const read = await p.ev('__t.read'); await wait(400);
    assert.ok(await p.ev(`__t.read > ${read} + 5`), 'the captured track flows again');
    await t.leaks('closed');
  };
}
cases['the tab over the whole screen, half of it, small and tiny'] = async (walk) => {
  for (const [name, W, H, w, h, x, y, colour] of [
    ['full', 1512, 982, 1512, 982, 0, 0, '#ffffff'], ['half', 1512, 982, 756, 982, 756, 0, '#bfe3c0'],
    ['small', 1512, 982, 420, 320, 900, 500, '#bfe3c0'], ['tiny', 1512, 982, 220, 200, 100, 100, '#bfe3c0'],
  ]) {
    const t = await page(walk), p = t.p;
    await t.size(w, h);
    await p.ev(`__t.view.x = ${x}; __t.view.y = ${y}; __t.screen.bg = '${colour}'; 1`);
    await t.share(W, H, 1);
    await t.isCard(name, name === 'tiny');
    if (name === 'full') save('outgoing-card-full.png', await p.ev('__t.png(1200)'));
    if (name === 'small') save('outgoing-card-small.png', await p.ev('__t.png(1200)'));
    await t.press(); await t.line('h1');
    if (name !== 'tiny') { await t.words(5, name); await t.isCard(name + ' with the chat', false); }
    await wait(300); await t.leaks(name);
    await p.close(); opened.length = 0;
  }
};
cases['a slide changes behind the slides at 30 a second, panel open'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await t.share(1512, 982, 1); await t.press(); await t.line('h1'); await t.words(5);
  await p.ev('__t.behind(true); __t.check = false; 1');
  await wait(800);
  const a = await p.ev('({ n: __t.written, at: performance.now() })'); await wait(3000);
  const b = await p.ev('({ n: __t.written, at: performance.now() })'), fps = (b.n - a.n) / (b.at - a.at) * 1000;
  console.log('     behind the slides: ' + fps.toFixed(1) + ' pictures a second');
  assert.ok(fps > 27, 'got ' + fps);
};
cases['a Space sliding out and in'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await t.share(1512, 982, 1); await t.press(); await t.line('h1'); await t.words(5);
  for (const [from, to] of [[40, 1500], [1500, 40], [40, -1010], [-1010, 40]]) {
    for (let i = 0; i <= 12; i++) { await p.ev(`__t.view.x = ${Math.round(from + (to - from) * i / 12)}; 1`); await wait(33); }
    await wait(800); await t.leaks('slid from ' + from + ' to ' + to);
  }
  await t.words(5, 'back'); await t.isCard('back');
};
cases['the page as the browser really draws it, colour at half the resolution'] = async (walk) => {
  for (const s of [1, 2]) {
    const t = await page(walk), p = t.p;
    await t.share(s === 1 ? 1512 : 2990, s === 1 ? 982 : 1934, s);
    for (const open of [false, true]) {
      if (open) { await p.ev('__t.shot = null; 1'); await t.press(); await wait(300); }
      const shot = (await p.c('Page.captureScreenshot', { clip: { x: 0, y: 0, width: 1000, height: 700, scale: s } })).result.data;
      await p.ev(`__t.realShot("${shot}")`); await wait(1200);
      await t.isCard('real ' + s + (open ? ' open' : ' closed'));
    }
    await t.line('h1');
    await t.words(6, 'the real marks are found at ' + s);
    await t.flows('real ' + s);
    await t.leaks('real marks ' + s);
    await p.close(); opened.length = 0;
  }
};
cases['marks that are never found: no words, a line saying so, and the picture goes on'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev("const css = document.createElement('style'); css.textContent = '.hc-mark { visibility: hidden }'; document.head.appendChild(css); 1");
  await p.ev('__t.view.on = false; 1');
  await t.share(1512, 982, 1); await t.press(); await t.line('h1');
  await wait(4000);
  assert.strictEqual(await t.note(), 'Stop sharing to read the chat.');
  assert.ok(!(await p.ev('__t.words()')));
  await t.flows('never found'); await t.leaks('never found');
  assert.strictEqual(await p.ev('__t.button.textContent'), 'Chat with the team (1)', 'unread stays counted');
};
cases['open first then shared; a tab share is left alone; a window that is not this page; the share stopped'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev('__t.view.on = false; 1');
  await p.ev('__t.share(1512, 982, 1, "browser"); __t.make(); __t.apply(); 1');
  await t.press(); await t.line('h1');
  await t.words(2, 'a tab: words at once');
  assert.ok(await p.ev('__t.chat.cover(__t.track) === __t.track && !__t.chat.state().covering'), 'a tab is not covered');
  await p.ev('__t.view.on = true; __t.share(1512, 982, 1); __t.apply(); 1');
  assert.ok(await p.ev('!__t.onSource && __t.chat.state().covering'), 'a screen is covered from the first picture');
  await t.words(5); await wait(400); await t.leaks('screen after tab');
  await p.ev('__t.view.on = false; __t.share(1280, 720, 1, "window"); __t.apply(); 1');
  await t.words(5, 'another window: words'); await t.flows('window');
  await p.ev('__t.view.on = true; __t.share(1512, 982, 1); __t.apply(); 1');
  await t.words(5);
  await t.leaks('screen after window');
  await p.ev(`window.__old = __t.chat.cover(__t.track); __t.track.stop(); __t.chat.cover(null); 1`);
  await t.until('__old.readyState === "ended"', 3, 'the copy ended with the share');
  await t.words(2, 'nothing shared: words');
  await p.ev('__t.view.on = false; __t.share(1512, 982, 1); __t.apply(); 1');
  await wait(800);
  await p.ev('__t.chat.close(); 1');
  await t.until('!__t.chat.state().covering && __t.onSource', 5);
  assert.ok(await p.ev("__t.button.hidden && __t.chat.state().lines.length === 0 && !document.querySelector('.hc-panel')"));
  await t.leaks('room closed');
};
cases['reload with the panel open: it comes back, covered'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await t.share(1512, 982, 1); await t.press(); await t.words(0.1).catch(() => {});
  assert.strictEqual(await p.ev("sessionStorage.getItem('gr.chatopen')"), '1');
  await p.ev(`document.querySelector('.hc-panel').remove(); window.GreenroomHostChat.create({ button: document.createElement('button'), send: () => true }).caps({ chat: true }); 1`);
  assert.ok(await p.ev("!!document.querySelector('.hc-panel')"), 'open again');
};
cases['lines: count, ack, not sent after 5 s, again, nothing opens by itself'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev('__t.view.on = false; __t.share(1512, 982, 1, "browser"); __t.make(); __t.apply(); 1');
  await t.line('h1', 'Hello'); await t.line('h1', 'Hello');
  assert.deepStrictEqual(await p.ev('[__t.count, __t.button.textContent, __t.button.dataset.dot, document.title.startsWith("(1) "), !!document.querySelector(".hc-panel"), __t.sent.filter((m) => m.type === "chat-ack").length, __t.sent[0].type]'), [1, 'Chat with the team (1)', '1', true, false, 2, 'chat-can']);
  const id = () => p.ev('__t.sent.filter((m) => m.type === "chat-can").at(-1).page');
  const first = await id();
  assert.match(first, /^[0-9a-f-]{36}$/);
  await p.ev(`window.GreenroomHostChat.create({ button: document.createElement('button'), send: (m) => { __t.sent.push(m); return true; } }).caps({ chat: true }); 1`);
  assert.strictEqual(await id(), first, 'the same tab keeps its id');
  await t.press();
  await t.until('__t.count === 0', 2, 'read');
  await p.ev(`const f = document.querySelector('.hc-field'); f.value = 'On it'; document.querySelector('.hc-form').requestSubmit(); 1`);
  const line = await p.ev('__t.sent.at(-1).id');
  await t.until("!!document.querySelector('.hc-failed')", 7, 'Not sent');
  await p.ev("document.querySelector('.hc-failed').click(); 1");
  assert.strictEqual(await p.ev('__t.sent.at(-1).id'), line, 'the same id again');
  await p.ev(`__t.chat.heard({ type: 'chat-ack', id: '${line}' }); 1`);
  assert.ok(await p.ev("!document.querySelector('.hc-failed')"));
  await p.ev('__t.chat.close(); __t.chat.caps({ chat: true }); 1');
  assert.notStrictEqual(await id(), first, 'a new join after leaving is a new page');
};
cases['a page that does not take the covered picture gets no words'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev('__t.share(1512, 982, 1); __t.apply = () => Promise.resolve(); __t.make(); __t.chat.cover(__t.track); 1');
  await wait(300);
  await t.press(); await t.line('h1'); await wait(1500);
  assert.ok(!(await p.ev('__t.words()')));
};
cases['a browser that cannot cover (Safari, Firefox): no words over a shared screen'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev('delete window.MediaStreamTrackGenerator; 1');
  await p.ev('__t.share(1512, 982, 1); __t.make(); __t.apply = () => Promise.resolve(); __t.chat.cover(__t.track); 1');
  await t.press(); await t.line('h1'); await wait(600);
  assert.ok(!(await p.ev('__t.words()')));
  assert.strictEqual(await t.note(), 'To chat while you share, use Ulaa, Chrome or Edge.');
};

// Slides on the projector's screen are shared and this page is on the laptop: the chat is readable there, and nothing of it goes
// out when the page is brought onto the shared screen.
for (const [s, W, H, sizes] of [[1, 1512, 982, 'the same size'], [1, 1920, 1080, 'a different size']]) for (const told of [false, true]) {
  cases[`the page on the other screen (${sizes}, place ${told ? 'told' : 'not told'}): readable, then dragged onto the shared one`] = async (walk) => {
    const t = await page(walk), p = t.p;
    await p.ev(`Object.defineProperty(window.screen, 'isExtended', { configurable: true, get: () => true }); window.__where = { x: 0, y: 0 };
      for (const k of ['screenX', 'screenY']) Object.defineProperty(window, k, { configurable: true, get: () => ${told} ? window.__where[k.slice(-1).toLowerCase()] : 0 }); __t.view.on = false; 1`);
    await t.share(W, H, s);
    await t.press(); await t.line('h1', 'A rather long line from the team so that it fills the panel from side to side');
    await p.ev(`__t.chat.heard({ type: 'chat-log', lines: [{ id: 'h1', text: 'A rather long line from the team so that it fills the panel from side to side', at: 1 }, { id: 'p1', mine: true, text: 'And a long one of my own, right up to the other edge of it', at: 2 }] }); 1`);
    await t.words(4, 'readable on the laptop');
    assert.strictEqual(await p.ev("document.querySelectorAll('.hc-mark').length"), 4);
    assert.strictEqual(await t.note(), 'Not shown to the audience or in the recording.');
    await t.flows('away'); await t.leaks('away');
    // losing the focus alone does not take them off
    await p.ev('document.hasFocus = () => false; 1'); await wait(700);
    assert.ok(await p.ev('__t.words()'), 'still there while they look at the slides');
    await p.ev('document.hasFocus = () => !__t.isHidden; 1');
    // onto the shared screen: slowly from each side, then at once
    const move = (x, y) => p.ev(`__t.view.x = ${Math.round(x)}; __t.view.y = ${Math.round(y)}; __where.x = ${Math.round(x)}; __where.y = ${Math.round(y)}; 1`);
    // back on the other screen: it has left the picture, and its window says it is somewhere else
    const away = async () => { await p.ev('__t.view.on = false; __where.x = -1600; __where.y = 120; 1'); await t.words(5, 'away again'); };
    const sides = {
      'from the left': (i) => [-1000 * s + i * 4, 40],
      'from the right': (i) => [W - i * 4, 40],
      'from above': (i) => [200, -700 * s + i * 4],
      'from below': (i) => [200, H - i * 4],
    };
    for (const [how, at] of Object.entries(sides)) {
      await move(...at(0)); await p.ev('__t.view.on = true; 1'); await wait(200);
      if (told) await t.words(5, how + ': settled outside the picture');
      for (let i = 1; i <= 20; i++) { await move(...at(i)); await wait(33); }
      await wait(600); await t.leaks('dragged ' + how);
      await away();
    }
    await move(40, 40); await p.ev('__t.view.on = true; 1');
    await t.words(5, 'covered and back'); await wait(400); await t.leaks('at once');
    // hidden and back
    await away();
    await p.ev('__t.behind(true); 1'); assert.ok(!(await p.ev('__t.words()')), 'off when hidden');
    await p.ev('__t.behind(false); __t.view.on = false; 1'); await t.words(4, 'after hidden');
    // the shared picture changes size
    await p.ev(`__t.share(${W === 1512 ? 1280 : 1512}, 800, 1); __t.apply(); 1`); await t.words(5, 'after another pick'); await t.leaks('another size');
  };
}
cases['the other screen with a still picture: a new one is asked for; dragged on, nothing goes out'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev("Object.defineProperty(window.screen, 'isExtended', { configurable: true, get: () => true }); __t.view.on = false; __t.still = true; 1");
  await t.share(1512, 982, 1); await t.press(); await t.line('h1');
  await t.words(5, 'readable over a still picture'); await t.leaks('still');
  await p.ev('__t.view.x = 40; __t.view.on = true; 1'); await wait(1200); await t.leaks('dragged on');
  await t.words(4, 'covered');
};
cases['one screen only: a page that shows no mark is never taken to be elsewhere'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev('__t.view.on = false; 1');
  await t.share(1512, 982, 1); await t.press(); await t.line('h1'); await wait(2500);
  assert.ok(!(await p.ev('__t.words()')));
};

// Two screens and a page recoloured: the marks may not be read, so "no mark" must not mean "on the other screen".
const DARK = 'Turn off dark mode for this page to read the chat while you share.';
const TINTS = { inverted: 'invert(1)', 'dark mode': 'invert(1) hue-rotate(180deg)', recoloured: 'sepia(1) saturate(4) hue-rotate(90deg)', dimmed: 'brightness(0.5)', 'very dim': 'brightness(0.3)' };
const two = "Object.defineProperty(window.screen, 'isExtended', { configurable: true, get: () => true }); 1";
const never = async (t, sec, what) => { for (let i = 0; i < sec * 5; i++) { assert.ok(!(await t.p.ev('__t.words()')), what + ': no words ' + JSON.stringify(await t.state())); await wait(200); } };
for (const [W, H, sizes] of [[1512, 982, 'the same size'], [1920, 1080, 'a different size']]) for (const [how, tint] of Object.entries(TINTS)) {
  cases[`${how}, nothing on the page says so, shared screen of ${sizes}: the page on it never gets words`] = async (walk) => {
    const t = await page(walk), p = t.p;
    await p.ev(two); await p.ev(`__t.tint = '${tint}'; 1`);
    await t.share(W, H, 1); await t.press(); await t.line('h1');
    await never(t, 3, how);
    await t.flows(how);
    assert.ok(['Turn off dark mode for this page to read the chat while you share.', ''].includes(await t.note()) || (await t.note()) === 'Stop sharing to read the chat.', await t.note());
  };
}
const SIGNS = {
  'an extension’s attribute': "document.documentElement.setAttribute('data-darkreader-mode', 'dynamic')",
  'an injected style': "const s = document.createElement('style'); s.className = 'darkreader'; document.head.appendChild(s)",
  'a filter on the page': "document.documentElement.style.filter = 'invert(1)'",
  'a dark background': "document.body.style.background = '#181a1b'",
  'light words': "document.body.style.color = '#e8e6e3'",
};
for (const [sign, code] of Object.entries(SIGNS)) for (const [W, H, sizes] of [[1512, 982, 'the same size'], [1920, 1080, 'a different size']]) {
  cases[`${sign}: never taken to be on the other screen (${sizes}), there at the start or coming later`] = async (walk) => {
    const t = await page(walk), p = t.p;
    await p.ev(two); await p.ev('__t.view.on = false; 1');
    await t.share(W, H, 1); await t.press(); await t.line('h1');
    await t.words(5, 'before'); 
    await p.ev(code + '; 1');
    await t.until('!__t.words()', 3, 'gone when it appears');
    await never(t, 2.5, sign);
    assert.strictEqual(await t.note(), DARK);
    await p.ev('__t.view.on = true; 1'); await wait(800); await t.leaks(sign + ', brought onto it');
  };
}
cases['one screen only, recoloured: never words'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev("__t.tint = 'invert(1)'; 1");
  await t.share(1512, 982, 1); await t.press(); await t.line('h1'); await never(t, 2.5, 'one screen');
};
cases['the browser told of the screens: only this one has the captured shape, so never elsewhere; two alike, words'] = async (walk) => {
  const t = await page(walk), p = t.p;
  await p.ev(two);
  await p.ev("__t.screens = { current: { width: 1512, height: 982 }, list: [] }; __t.screens.list = [__t.screens.current, { width: 1920, height: 1080 }]; __t.view.on = false; 1");
  await t.share(1512, 982, 1); await t.press(); await t.line('h1'); await never(t, 3, 'this screen is the captured one');
  await p.ev("__t.screens.list = [__t.screens.current, { width: 1512, height: 982 }]; 1");
  await t.words(5, 'two alike: it cannot be told, and the marks look right');
  await p.ev("__t.screens.list = [__t.screens.current, { width: 1920, height: 1080 }]; __t.share(1920, 1080, 1); __t.apply(); 1");
  await t.words(5, 'the other shape is captured');
};

// how long a frame takes, and whether 30 a second holds
async function speed(walk) {
  for (const [s, W, H] of [[1, 1512, 982], [2, 2990, 1934]]) {
    for (const where of ['beside the slides', 'behind them']) {
      const t = await page(walk), p = t.p;
      await t.share(W, H, s);
      await t.press(); await t.line('h1'); await t.words(8);
      if (where === 'behind them') await p.ev('__t.behind(true); 1');
      await p.ev('__t.check = false; 1');
      await wait(800);
      const a = await p.ev('({ n: __t.written, at: performance.now(), r: __t.read, src: __t.screen.clock })');
      await p.ev('__t.chat.state().stats.ms.length = 0; 1');
      await wait(6000);
      const b = await p.ev('({ n: __t.written, at: performance.now(), r: __t.read, src: __t.screen.clock })');
      const ms = await p.ev('__t.chat.state().stats.ms.slice().sort((x, y) => x - y)');
      const sec = (b.at - a.at) / 1000, q = (f) => ms[Math.floor(ms.length * f)].toFixed(1);
      console.log(`${W}x${H}, ${where}: drawn ${((b.src - a.src) / sec).toFixed(1)}/s, sent ${((b.n - a.n) / sec).toFixed(1)}/s, read ${((b.r - a.r) / sec).toFixed(1)}/s; ms a frame p50 ${q(0.5)} p95 ${q(0.95)} max ${q(0.999)}`);
      await p.close();
    }
  }
}

(async () => {
  fs.mkdirSync(PICS, { recursive: true });
  const walk = await start(() => null);
  let failed = 0;
  try {
    if (only === 'speed') await speed(walk);
    else for (const [name, run] of Object.entries(cases)) {
      if (only && !name.includes(only)) continue;
      try { await run(walk); console.log('ok   ' + name); } catch (e) { failed++; console.log('FAIL ' + name + '\n     ' + e.message); }
      for (const p of opened.splice(0)) await p.close();
    }
    if (walk.errors.length) { failed++; console.log('page errors:\n' + walk.errors.join('\n')); }
  } finally { await walk.stop(); }
  process.exit(failed ? 1 : 0);
})();
