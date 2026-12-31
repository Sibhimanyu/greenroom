'use strict';
// node hostchat-files-walk.js: a picture and a video each way in the presenter's chat, over a drawn shared screen, in headless
// Chrome. The pictures and the video are magenta: not one outgoing picture may hold any of them, the card stays whole with the
// large view open, and the pictures keep going out. Screenshots go to .context/d28-chat/.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');
const PICS = path.join(__dirname, '../../../../.context/d28-chat');

// The Mac's end: the same pieces, over a channel made of two halves.
const MAC = `(async () => {
  const F = window.GreenroomHostChatFiles, T = window.__t;
  const end = () => ({ readyState: 'open', bufferedAmount: 0, addEventListener() {}, removeEventListener() {} });
  const a = end(), b = end();
  const got = T.mac = { arrived: [], sent: [] };
  const mac = F.pipe({ state: (id, p) => got.sent.push([id, p.state || p.progress]), arriving() {}, arrived: (head, blob, what) => got.arrived.push({ name: head.name, text: head.chat.text, type: what.type, bytes: blob.size }), dropped() {} });
  a.send = (d) => setTimeout(() => mac.heard(d), 1); b.send = (d) => setTimeout(() => T.chat.fileData(d), 1);
  mac.use(b); T.chat.files(a);
  T.chat.caps({ type: 'caps', chat: true, files: true });
  const c = document.createElement('canvas'); c.width = 800; c.height = 600; const x = c.getContext('2d');
  const paint = () => { x.fillStyle = '#ff00ff'; x.fillRect(0, 0, 800, 600); };
  paint();
  T.pic = await new Promise((ok) => c.toBlob(ok, 'image/png'));
  const rec = new MediaRecorder(c.captureStream(15), { mimeType: 'video/webm' }), parts = [];
  rec.ondataavailable = (e) => parts.push(e.data);
  const stopped = new Promise((ok) => { rec.onstop = ok; });
  rec.start(); const t = setInterval(paint, 60);
  await new Promise((ok) => setTimeout(ok, 1500)); clearInterval(t); rec.stop(); await stopped;
  T.webm = new Blob(parts, { type: 'video/webm' });
  T.fromMac = (id, blob, name, text) => mac.send({ id, text, at: Date.now(), from: { name: 'Maya', role: 'moderator' } }, { id: 'f' + id, name, type: blob.type, bytes: blob.size, w: 800, h: 600, blob });
  // as a drop on the panel
  T.drop = (blob, name) => { const d = new DataTransfer(); d.items.add(new File([blob], name, { type: blob.type })); document.querySelector('.hc-panel').dispatchEvent(new DragEvent('drop', { dataTransfer: d, bubbles: true, cancelable: true })); };
  return 1;
})()`;

(async () => {
  fs.mkdirSync(PICS, { recursive: true });
  const walk = await start(() => null);
  let failed = false;
  try {
    const p = await walk.open('hostchat', '/present/audience.html', { rewrite: false, w: 1000, h: 700 });
    await p.until('document.readyState === "complete"');
    await p.ev(`new Promise((ok) => { const s = document.createElement('script'); s.src = '/shared/video-place.js'; s.onload = () => ok(1); document.head.appendChild(s); })`);
    for (const f of ['hostchat-rules.js', 'hostchat-files.js', 'hostchat-media.js', 'hostchat-notify.js', 'hostchat-find.js', 'hostchat-core.js', 'hostchat-panel.js', 'hostchat-look.js', 'hostchat.js']) await p.ev(`new Promise((ok) => { const s = document.createElement('script'); s.src = '/present/${f}'; s.onload = () => ok(1); document.head.appendChild(s); })`);
    await p.ev("document.documentElement.style.background = document.body.style.background = '#fff'; 1");
    await p.ev(fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8'));
    const state = () => p.ev('(() => { const s = __t.chat.state(); return { shows: s.shows, action: s.stats && s.stats.action, lines: s.lines.map((l) => [l.mine, l.state, l.file && l.file.kind]), leaks: __t.leaks, written: __t.written }; })()');
    const until = async (code, sec, what) => assert.ok(await p.until(code, sec || 6), what + ' ' + JSON.stringify(await state()) + ' ' + JSON.stringify(walk.errors));
    const card = async (what) => {
      await until("__t.chat.state().stats.action === 'card'", 4, what + ': the card is on');
      await wait(200);
      const c = await p.ev('__t.card()');
      assert.deepStrictEqual([c.off, c.page], [0, 0], what + ': only white and the logo ' + JSON.stringify(c));
      assert.ok(c.logo > 200, what + ': the logo');
    };
    const rate = async () => { await p.ev('__t.check = false; 1'); const a = await p.ev('({ n: __t.written, at: performance.now() })'); await wait(3000); const b = await p.ev('({ n: __t.written, at: performance.now() })'); await p.ev('__t.check = true; 1'); return (b.n - a.n) / (b.at - a.at) * 1000; };
    const shot = async (name) => fs.writeFileSync(path.join(PICS, name), Buffer.from((await p.c('Page.captureScreenshot', {})).result.data, 'base64'));
    const none = async (what) => assert.strictEqual(await p.ev('__t.leaks'), 0, what + ': nothing of the chat went out ' + JSON.stringify(await state()));

    await p.ev('__t.share(1512, 982, 1); __t.make(); __t.apply(); 1'); await wait(1200);
    await p.ev(MAC);
    await p.ev('__t.button.click(); 1');
    await p.ev("__t.chat.heard({ type: 'chat', id: 't0', text: 'Hello', from: { name: 'Maya', role: 'moderator' } }); 1");
    await until('__t.words()', 8, 'the words are up');
    assert.ok(await p.ev("!document.querySelector('.hc-clip').hidden"), 'the paperclip is offered');
    const before = await rate();

    // from the team
    await p.ev("__t.fromMac('m1', __t.pic, 'board.png', 'This board'); __t.fromMac('m2', __t.webm, 'walk.webm', ''); 1");
    await until("document.querySelector('.hc-lines img.hc-media') && document.querySelector('.hc-lines video.hc-media')", 10, 'both arrived');
    await until("__t.mac.sent.filter((s) => s[1] === 'sent').length === 2", 6, 'both confirmed');
    assert.ok(await p.ev("document.querySelector('.hc-lines img.hc-media').getBoundingClientRect().height <= 240.5"), 'at most 240 high');
    // from the presenter: dropped on the panel, with words
    await p.ev("__t.drop(__t.pic, 'mine.png'); __t.drop(__t.webm, 'mine.webm'); 1");
    await until("document.querySelectorAll('.hc-thumb img').length === 1 && document.querySelector('.hc-thumb .hc-kind')", 8, 'both waiting over the field');
    await shot('presenter-waiting.png');
    await p.ev("(() => { const f = document.querySelector('.hc-field'); f.value = 'here you go'; document.querySelector('.hc-send').click(); })()");
    await until('__t.mac.arrived.length === 2', 10, 'both reached the Mac');
    const got = await p.ev('__t.mac.arrived');
    assert.deepStrictEqual(got.map((g) => [g.type, g.text]), [['image/png', 'here you go'], ['video/webm', '']]);
    await until("__t.chat.state().lines.filter((l) => l.mine && l.state === 'sent').length === 2", 6, 'both sent');
    await card('pictures in the panel'); await none('pictures in the panel');
    await shot('presenter-chat.png');

    // a video plays in place, never by itself
    assert.ok(await p.ev("[...document.querySelectorAll('.hc-lines video')].every((v) => v.paused && !v.controls)"), 'nothing plays by itself, no controls of the browser\'s');
    await p.ev("document.querySelector('.hc-lines video').loop = true; document.querySelector('.hc-play').click(); 1");
    await until("!document.querySelector('.hc-lines video').paused", 4, 'it plays');
    await p.ev("__t.chat.heard({ type: 'chat', id: 't1', text: 'Two minutes', from: { name: 'Maya', role: 'moderator' } }); 1");
    await wait(300);
    assert.ok(await p.ev("!document.querySelector('.hc-lines video').paused"), 'a new line does not stop it');
    await card('playing'); await none('playing');

    // the large view: the card stays whole over all of the page
    await p.ev("document.querySelector('.hc-pic').click(); 1");
    await until("document.querySelector('.hc-view img')", 4, 'the large view');
    for (let i = 0; i < 5; i++) { await wait(400); await card('large view ' + i); }
    await none('large view'); await shot('presenter-viewer.png');
    // the page as the browser really draws it, the large view open: its marks are found and the card is over all of it
    const real = (await p.c('Page.captureScreenshot', { clip: { x: 0, y: 0, width: 1000, height: 700, scale: 1 } })).result.data;
    await p.ev(`__t.realShot("${real}")`); await wait(1200);
    await card('the real large view'); await none('the real large view');
    await p.ev('__t.shot = null; 1'); await wait(600);
    const during = await rate();
    await p.ev("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); 1");
    assert.ok(await p.ev("!document.querySelector('.hc-view')"), 'Escape closes it');
    await card('closed again'); await none('closed again');
    console.log('     pictures a second: ' + before.toFixed(1) + ' before, ' + during.toFixed(1) + ' with files and the large view');
    assert.ok(during > before * 0.8, 'the shared picture is not slowed');

    // behind the slides: words off, and every picture and video with them
    await p.ev("document.querySelector('.hc-pic').click(); document.querySelector('.hc-play').click(); window.__v = document.querySelector('.hc-lines video'); __t.behind(true); 1");
    assert.ok(await p.ev("!document.querySelector('.hc-view') && !document.querySelector('.hc-panel .hc-media') && window.__v.paused && !window.__v.getAttribute('src')"), 'all gone at once');
    await wait(500); await p.ev('__t.behind(false); 1');
    await until('__t.words() && document.querySelector(".hc-lines img.hc-media")', 8, 'back');
    await none('behind and back');

    // the computer's file window over a whole shared screen: a still picture until it has closed
    const slide = (c) => p.ev(`__t.screen.bg = '${c}'; __t.screen.n++; 1`);
    const corner = () => p.ev('__t.pixel(__t.last.displayWidth - 6, __t.last.displayHeight - 40)');
    const near = (a, b) => a.every((v, i) => Math.abs(v - b[i]) <= 24);
    const WHITE = [255, 255, 255], GREEN = [191, 227, 192], SAND = [242, 215, 160];
    // the window itself: magenta, over part of the page and beyond it, so one picture of it going out counts
    const fileWindow = "__t.over = [{ x: 200, y: 0, w: 900, h: 420, c: '#ff00ff' }]; 1";
    // headless Chrome has no file window and says "cancel" at once: the press opens nothing here, the test says how it ends
    const open = async () => { await p.ev("window.__in = document.querySelector('.hc-form input[type=file]'); __in.click = () => {}; document.querySelector('.hc-clip').click(); 1"); await p.ev(fileWindow); };
    const stillWhileOpen = async (what) => {
      await wait(900); await slide('#bfe3c0'); await wait(600);
      assert.ok(near(await corner(), WHITE), what + ': the picture stands still ' + await corner());
      const n = (await state()).written; await wait(600);
      assert.ok((await state()).written > n + 2, what + ': the still picture is still sent');
      await none(what);
      assert.strictEqual(await p.ev("document.querySelector('.hc-panel .hc-under').textContent"), 'Your audience sees a still picture while you choose.', what);
      assert.strictEqual(await p.ev('__t.line.textContent'), 'Your audience sees a still picture while you choose.', what);
    };
    const movesAgain = async (what, c) => { await until(`__t.pixel(__t.last.displayWidth - 6, __t.last.displayHeight - 40).every((v, i) => Math.abs(v - ${JSON.stringify(c)}[i]) <= 24)`, 5, what + ': the picture moves again'); await none(what); await slide('#ffffff'); await wait(600); };
    for (const [how, shut] of [['a file picked', "__in.dispatchEvent(new Event('change'))"], ['cancelled', "__in.dispatchEvent(new Event('cancel'))"], ['only the focus comes back', "window.dispatchEvent(new Event('blur')); window.dispatchEvent(new Event('focus'))"]]) {
      await open(); await stillWhileOpen(how);
      await p.ev(`__t.over = []; ${shut}; 1`);
      await movesAgain(how, GREEN);
      await card(how);
    }
    // no word from the window: still held after the time is up, until the presenter says so
    assert.ok(await p.ev("document.querySelectorAll('.hc-panel .hc-ask')[0].hidden"), 'no button before');
    await p.ev('__t.chooseMs = 1500; 1');
    await open(); await stillWhileOpen('a window left open');
    await until("!document.querySelector('.hc-panel .hc-ask').hidden", 3, 'the button');
    assert.ok(near(await corner(), WHITE), 'still held with the button');
    await shot('presenter-still.png');
    await p.ev("__t.over = []; document.querySelector('.hc-panel .hc-ask').click(); 1");
    await movesAgain('Show my screen again', GREEN);
    // one window shared: nothing is held
    await p.ev('__t.view.on = false; __t.share(1512, 982, 1, "window"); __t.apply(); 1');
    await until('__t.words()', 8, 'words with a window shared');
    await p.ev("document.querySelector('.hc-form input[type=file]').click = () => {}; document.querySelector('.hc-clip').click(); 1"); await slide('#f2d7a0');
    await until('__t.pixel(__t.last.displayWidth - 6, __t.last.displayHeight - 40).every((v, i) => Math.abs(v - [242, 215, 160][i]) <= 24)', 4, 'a window share is not held');
    assert.ok(await p.ev("document.querySelector('.hc-panel .hc-under').textContent !== 'Your audience sees a still picture while you choose.'"));
    await p.ev('__t.view.on = true; __t.share(1512, 982, 1); __t.apply(); 1'); await slide('#ffffff');
    await until('__t.words() && document.querySelector(".hc-lines img.hc-media")', 8, 'the screen again');

    // the room is left
    await p.ev('window.__url = document.querySelector(".hc-lines img.hc-media").src; __t.chat.close(); 1');
    assert.ok(await p.ev("fetch(window.__url).then(() => false, () => true)"), 'the memory is given back');
    console.log('ok   files each way, the card whole, nothing out');
  } catch (e) { failed = true; console.log('FAIL ' + (e.stack || e.message)); }
  await walk.stop();
  process.exit(failed ? 1 : 0);
})();
