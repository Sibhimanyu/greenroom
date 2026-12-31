'use strict';
// node hostchat-audience-walk.js: the chat panel while the audience window is showing, on the REAL presenter page in headless
// Chrome with two pretend screens and a real audience window. The audience window must stay full screen and where it is through
// everything the chat does, and no outgoing picture holds a word of it (hostchat-out-walk.js looks at every one).
// Headless Chrome fills the screen the window is on, whatever screen it is asked for, and cannot move it there: the window is
// told a pretend `currentScreen` (the second one) while full. So this walk cannot prove which screen a real one lands on.
// `node hostchat-audience-walk.js <track|video>` runs one route.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');
const { WIRE, api } = require('./hostchat-out-walk.js');

const AFTER = `(() => {
  const T = window.__t;
  T.next = [];   // what the next picks give: [width, height, surface]
  T.pick = async () => { const n = T.next.shift() || [1512, 982, 'monitor']; T.view.on = n[0] === 1512 && n[2] === 'monitor'; T.share(n[0], n[1], 1, n[2]); return new MediaStream([T.track]); };
  let ready = null;
  Object.defineProperty(window, 'GreenroomAudienceReady', { configurable: true, get: () => ready, set: (run) => { ready = (w) => {
    const real = w.getScreenDetails.bind(w);
    w.getScreenDetails = async () => { const d = await real(); return { screens: d.screens, get currentScreen() { return w.document.fullscreenElement ? d.screens[1] : d.currentScreen; }, addEventListener: (t, f) => d.addEventListener(t, f) }; };
    run(w);
  }; } });
  T.asked = 0;   // no window of the chat's own, ever
  if (window.documentPictureInPicture) window.documentPictureInPicture.requestWindow = async () => { T.asked++; throw new Error('no'); };
  // the place this page says it is at
  T.at = null;
  Object.defineProperty(window, 'screenX', { configurable: true, get: () => (T.at ? T.at.x : 10) });
  Object.defineProperty(window, 'screenY', { configurable: true, get: () => (T.at ? T.at.y : 10) });
})();`;

async function run(videoData, first) {
  const b = await start(api, { flags: ['--screen-info={1512x982}{1920x1080}'] });
  const where = (videoData ? 'data video' : 'media track') + (first ? ', first shared a ' + (first[2] === 'window' ? 'window' : 'different screen') : ''), main = videoData ? 'video' : 'track';
  try {
    const p = await b.open('present', '/present/#483920', { popups: true, metrics: false, after: fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8') + AFTER + WIRE + 'navigator.mediaDevices.getDisplayMedia = () => window.__t.pick();' });
    const origin = await p.ev('location.origin');
    await b.send('Browser.grantPermissions', { origin, permissions: ['windowManagement'], browserContextId: p.ctx });
    await p.c('Page.reload'); await wait(800);
    const state = () => p.ev(`JSON.stringify({ seen: __t.seen, bad: __t.bad, chat: __t.words(), note: ((document.querySelector('.hc-under') || {}).textContent || ''), log: __t.log.slice(-3) })`);
    const until = async (code, sec, what) => assert.ok(await p.until(code, sec), where + ': ' + what + ' ' + await state());
    const clean = async (step) => { assert.deepStrictEqual(JSON.parse(await state()).bad, { video: 0, track: 0, still: 0, room: 0, other: 0 }, where + ', ' + step + ': ' + await state()); };
    const flowing = async (step) => {   // pictures still go out on every way, the audience window plays, and none holds the chat
      const a = JSON.parse(await state());
      await p.ev(`__t.change(); 1`);
      await until(`__t.seen.${main} > ${a.seen[main] + 3} && __t.seen.room > ${a.seen.room + 3}`, 8, step + ': the picture flows');
      await until(`__t.seen.still > ${a.seen.still}`, 12, step + ': a sharp still');
      await clean(step);
      console.log('     ' + step);
    };
    const targets = async () => (await b.send('Target.getTargets')).result.targetInfos.filter((t) => t.type === 'page');
    const attach = async (t) => (await b.send('Target.attachToTarget', { targetId: t.targetId, flatten: true })).result.sessionId;
    const audience = async () => {
      const t = (await targets()).find((x) => /audience\.html/.test(x.url));
      if (!t) return null;
      const s = await attach(t);
      return JSON.parse((await b.send('Runtime.evaluate', { returnByValue: true, expression: "(() => { const v = document.getElementById('roomVideo'); return JSON.stringify({ full: !!document.fullscreenElement, x: screenX, w: outerWidth, waits: !!document.querySelector('.audwait:not([hidden])'), stage: !!document.getElementById('stage'), playing: !!v && !v.paused && v.videoWidth > 0 }); })()" }, s)).result.result.value);
    };
    const at = async (id) => JSON.parse(await p.ev(`(() => { const e = document.getElementById('${id}'); e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return JSON.stringify([r.left + r.width / 2, r.top + r.height / 2]); })()`));
    const press = async (id) => { const [x, y] = await at(id); for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 }); await wait(700); };
    const pressTab = async () => { for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x: 6, y: 300, button: 'left', clickCount: 1 }); await wait(900); };
    const words = (step) => until('__t.words()', 8, step + ': the words are up');
    const openPanel = async () => { if (!(await p.ev("!!document.querySelector('.hc-panel')"))) await press('chatBtn'); };
    const openChat = async (step) => { await openPanel(); await line(); await words(step); };
    const closeChat = async () => { await p.ev("document.querySelector('.hc-x') && document.querySelector('.hc-x').click(); 1"); await wait(1200); };
    const note = () => p.ev("(document.querySelector('.hc-panel .hc-under') || {}).textContent || ''");
    const line = () => p.ev(`__push('control', ${JSON.stringify({ type: 'chat', id: 'h1', text: 'Two minutes left', from: { name: 'Maya', role: 'moderator' } })}); 1`);
    // the small window on the laptop, and the press that sends it over
    const small = async (step) => { const a = await audience(); assert.ok(a && a.waits && !a.stage && !a.full && a.x < 1512 && a.w <= 480, where + ', ' + step + ': the small window ' + JSON.stringify(a)); };
    // by the card's button where there is one; with none, a click anywhere on the page
    const send = async (step) => {
      const a = await audience();
      if (a && a.stage && a.full) return;   // the window was kept full: that press was the only one
      // opened straight onto the display by their press (there was no window to fill): the layout is there, one click fills it
      if (a && a.stage && !a.full) { assert.ok(a.x >= 1512, where + ', ' + step + ': over there ' + JSON.stringify(a)); await pressTab(); return; }
      await small(step); if (await p.ev("!!document.getElementById('bigBtn').offsetParent")) await press('bigBtn'); else await pressTab(); await wait(1200); };
    const picture = async (name) => {
      if (videoData !== true || first) return;
      const dir = path.join(__dirname, '../../../../.context/d27-no-bar'); fs.mkdirSync(dir, { recursive: true });
      const t = (await targets()).find((x) => /audience\.html/.test(x.url)), s = await attach(t);
      fs.writeFileSync(path.join(dir, name + '-window.png'), Buffer.from((await b.send('Page.captureScreenshot', {}, s)).result.data, 'base64'));
      fs.writeFileSync(path.join(dir, name + '-tab.png'), Buffer.from((await p.c('Page.captureScreenshot', {})).result.data, 'base64'));
    };
    // the audience window: full screen, on the same screen at the same size, its picture playing
    let was = null;
    const stays = async (step) => {
      const now = await audience();
      assert.ok(now && now.stage && now.playing && now.full, where + ', ' + step + ': the audience window ' + JSON.stringify(now));
      if (was) assert.deepStrictEqual([now.x, now.w], was, where + ', ' + step + ': it did not move');
      was = [now.x, now.w];
    };
    let seq = 1;
    const caps = async (big) => { await p.ev(`__push('control', ${JSON.stringify(Object.assign({ type: 'caps', mode: 'share', projector: true, seq: seq++, room: { shown: true, recording: false }, videoData, still: true, chat: true }, big ? { big: { want: true, ask: 1 } } : {}))}); 1`); await wait(900); };
    const join = async () => {
      await until("!document.getElementById('room').hidden && !document.getElementById('roomShare').hidden", 8, 'the room page');
      await p.ev("(() => { const i = document.getElementById('roomName'); i.value = 'Maya'; i.dispatchEvent(new Event('input')); })()");
      await press('roomShare');
      await until("!!(window.__chan.control && window.__chan.control.readyState === 'open')", 8, 'connected');
    };

    if (first) {
      await p.ev(`__t.next = [${JSON.stringify(first)}]; 1`);
      await join();
      await caps(false);
      await openPanel(); await line(); await wait(1000);
      await caps(true); await wait(1500);
      await until("!!document.getElementById('bigBtn').offsetParent && document.getElementById('bigBtn').dataset.action === 'share'", 8, 'the card offers to share the whole screen');
      await press('bigBtn'); await wait(2500);
      assert.strictEqual(await p.ev('__t.screen.W'), 1512, where + ': the laptop screen picked');
      await words('picked the laptop screen');
      if (!(await audience())) { await press('bigBtn'); await wait(1000); }
      await send('another screen picked');
      await stays('another screen picked');
      await flowing('another screen picked'); await stays('after');
      assert.strictEqual(await p.ev('__t.asked'), 0);
      assert.deepStrictEqual(b.errors, [], where);
      console.log('ok   ' + where);
      return;
    }
    // ---- the audience screen not asked for: no window anywhere, with the chat opened or closed
    await join();
    await caps(false); await wait(9500);   // the one Share opened ahead of the Mac's word goes
    assert.strictEqual(await audience(), null, where + ': no window until the host asks');
    await openChat('no audience screen');
    assert.strictEqual(await audience(), null, where + ': none with the chat open either');
    await caps(true); await wait(1500);
    await small('asked for');
    await picture('asked');
    await wait(500); await p.ev("document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true })); 1"); await small('a key that means something else');
    // with the guide card up, its drawing is ours: never counted as bare page, and the card still goes over the page
    { await small('the guide card'); await p.ev("window.__look = window.__look || window.GreenroomHostChatLook.create(document, () => {}); 1");
      await until("!document.getElementById('bigCard').hidden && document.getElementById('bigPic').getBoundingClientRect().height > 100", 5, 'the guide card is up');
      await wait(1500);
      // the drawing itself (the margins of #bigPic beside it are bare white, rightly counted)
      const got = await p.ev("(() => { __look.stale(); const r = document.querySelector('#bigPic .ss-pic').getBoundingClientRect(), list = __look.points().list; return { all: list.length, inside: list.filter(([x, y]) => x > r.left && x < r.right && y > r.top && y < r.bottom).length }; })()");
      assert.ok(got.all > 20 && got.inside === 0, where + ': no bare point on the guide picture ' + JSON.stringify(got));
      // white, or the logo, where the page is: nothing of the page's own buttons in the picture that goes out
      await until("(() => { const d = __t.card(); return d.off === 0 && d.logo > 200; })()", 5, 'the outgoing picture holds the card'); }
    await send('asked for');
    await stays('asked for, then sent');
    // Esc: the picture comes back, the window is small again, one press
    { const t = (await targets()).find((x) => /audience\.html/.test(x.url)), at2 = await attach(t); await b.send('Runtime.evaluate', { expression: 'document.exitFullscreen()' }, at2); }
    await wait(1200);
    await small('left full screen'); await picture('left');
    await send('put back after leaving'); was = null; await stays('put back after leaving');
    await flowing('asked for, chat open');
    await closeChat(); await stays('closed');
    // ---- opened and closed with the audience window full screen
    await openChat('while full'); await stays('opened while full');
    await flowing('open beside the audience window'); await stays('open');
    await p.ev("const f = document.querySelector('.hc-field'); f.focus(); f.value = 'On it'; document.querySelector('.hc-form').requestSubmit(); 1");
    await wait(500); await stays('typed and sent');
    await p.ev('__t.behind(true); 1'); await wait(800); await stays('page behind'); await flowing('page behind the slides'); 
    await p.ev('__t.behind(false); 1'); await words('back'); await stays('back');
    await p.ev("__t.over = [{ x: 1000, y: 0, w: 512, h: 500 }]; 1"); await wait(900); await stays('half covered'); await clean('half covered');
    await p.ev('__t.over = []; 1'); await words('uncovered');
    await p.ev('__t.outer = { w: 1460, h: 950 }; 1'); await wait(900); await stays('page over the screen'); await clean('page over the screen');
    await p.ev('__t.outer = { w: 200, h: 200 }; 1'); await wait(900);
    // ---- the page itself on the audience screen: no words
    await p.ev('__t.at = { x: 1800, y: 200 }; 1'); await wait(1200);
    assert.ok(!(await p.ev('__t.words()')), where + ': no words with the page on the audience screen');
    assert.strictEqual(await note(), 'Move this page to your laptop screen to read the chat.');
    await stays('page said to be on screen 2');
    await p.ev('__t.at = null; 1'); await words('back on the laptop');
    // ---- Stop showing and Put it back, chat open
    await press('bigBtn'); await wait(2500);
    { const a = await audience(); assert.ok(a && a.full && !a.stage, where + ': Stop showing leaves it full with the logo ' + JSON.stringify(a)); }
    assert.ok(await p.ev("!!document.querySelector('.hc-panel')"), where + ': the chat stays');
    await flowing('Take it off the audience screen');
    await press('bigBtn'); await wait(1500);
    await stays('put back');
    await flowing('Put it back');
    // ---- stop sharing and share again, chat open
    await p.ev("(() => { __t.track.stop(); __t.track.dispatchEvent(new Event('ended')); })()");
    await wait(1500);
    assert.ok(await p.ev("!!document.querySelector('.hc-panel')"), where + ': the chat stays after stop');
    await clean('stopped sharing');
    await until("!!document.getElementById('bigBtn').offsetParent && document.getElementById('bigBtn').dataset.action === 'share'", 8, 'share again offered');
    await press('bigBtn'); await wait(2500);
    if (!(await audience())) { await press('bigBtn'); await wait(1000); }
    await send('shared again');
    await words('shared again');
    was = null; await stays('shared again');
    await flowing('shared again'); await stays('after it all');
    assert.strictEqual(await p.ev('__t.asked'), 0, where + ': no window of the chat\'s own');
    await closeChat(); await stays('closed at the end');
    await p.ev("__t.over = [{ x: 700, y: 200, w: 200, h: 200, c: '#ff00ff' }]; __t.change(); 1");
    await until(`__t.bad.${main} > 0 && __t.bad.still > 0 && __t.bad.room > 0`, 12, 'the check sees words when nothing covers them');
    assert.deepStrictEqual(b.errors, [], where);
    console.log('ok   ' + where);
  } catch (e) { console.log('     page errors: ' + b.errors.join(' | ')); throw e; } finally { await b.stop(); }
}

(async () => {
  let failed = 0;
  for (const videoData of [true, false].filter((v) => !process.argv[2] || process.argv[2] === (v ? 'video' : 'track'))) for (const first of [null, [1920, 1080, 'monitor'], [1280, 720, 'window']]) await run(videoData, first).catch((e) => { failed++; console.log('FAIL ' + e.message); });
  process.exit(failed ? 1 : 0);
})();
