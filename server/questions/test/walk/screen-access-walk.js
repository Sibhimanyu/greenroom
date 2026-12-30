'use strict';
// node screen-access-walk.js: the audience screen on the REAL presenter page in headless Chrome with two pretend displays, a
// real audience window, Chrome's own permission and its own placing and full screen (plans/rooms/briefs/day-29-screen-access.md).
// Pictures of each step (tab and window) go to .context/d29-screen-access/. After every step: the picture is never in a window
// on the laptop's display, and there is at most one audience window.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');
const { WIRE, api } = require('./hostchat-out-walk.js');

const DIR = path.join(__dirname, '../../../../.context/d29-screen-access');
const AFTER = `(() => { const T = window.__t; navigator.mediaDevices.getDisplayMedia = async () => { T.share(1512, 982, 1, 'monitor'); return new MediaStream([T.track]); }; })();`;

async function run() {
  const b = await start(api, { flags: ['--screen-info={1512x982}{1920x1080}'] });
  fs.mkdirSync(DIR, { recursive: true });
  try {
    const p = await b.open('present', '/present/#483920', { popups: true, metrics: false, after: fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8') + AFTER + WIRE });
    const origin = await p.ev('location.origin');
    const access = (setting) => b.send('Browser.setPermission', { origin, permission: { name: 'window-management' }, setting, browserContextId: p.ctx });
    await access('granted'); await p.c('Page.reload'); await wait(800);
    const targets = async () => (await b.send('Target.getTargets')).result.targetInfos.filter((t) => t.type === 'page' && /audience\.html/.test(t.url));
    const attached = new Map();
    const inWindow = async (code) => {
      const t = (await targets())[0];
      if (!t) return null;
      if (!attached.has(t.targetId)) attached.set(t.targetId, (await b.send('Target.attachToTarget', { targetId: t.targetId, flatten: true })).result.sessionId);
      return attached.get(t.targetId);
    };
    const audience = async () => {
      const s = await inWindow();
      if (!s) return null;
      const r = await b.send('Runtime.evaluate', { returnByValue: true, expression: "(() => JSON.stringify({ full: !!document.fullscreenElement, x: screenX, w: outerWidth, h: outerHeight, stage: !!document.getElementById('stage'), says: ((document.querySelector('.audwait:not([hidden]) .audtitle') || {}).textContent || ''), button: ((document.querySelector('.audwait:not([hidden]) button:not([hidden])') || {}).textContent || '') }))()" }, s);
      return r.result && r.result.result ? JSON.parse(r.result.result.value) : null;
    };
    const card = () => p.ev("JSON.stringify([document.getElementById('bigTitle').textContent, document.getElementById('bigBtn').hidden ? '' : document.getElementById('bigBtn').textContent])").then(JSON.parse);
    let n = 0;
    const picture = async (name) => {
      const file = String(++n).padStart(2, '0') + '-' + name;
      await p.ev("(document.getElementById('bigCard') || document.body).scrollIntoView({ block: 'center' }); 1");
      fs.writeFileSync(path.join(DIR, file + '-laptop.png'), Buffer.from((await p.c('Page.captureScreenshot', {})).result.data, 'base64'));
      const s = await inWindow();
      if (s) { const r = await b.send('Page.captureScreenshot', {}, s); if (r.result) fs.writeFileSync(path.join(DIR, file + '-window.png'), Buffer.from(r.result.data, 'base64')); }
    };
    const step = async (name, shot = true) => {
      await wait(400);
      const list = await targets(), a = await audience();
      assert.ok(list.length <= 1, name + ': ' + list.length + ' windows');
      assert.ok(!(a && a.stage && a.x < 1512), name + ': the picture is on the laptop ' + JSON.stringify(a));
      console.log('     ' + name + ' | card ' + JSON.stringify(await card()) + ' | window ' + JSON.stringify(a));
      if (shot) await picture(name.replace(/[^a-z0-9]+/gi, '-'));
    };
    const press = async (id) => {
      const [x, y] = JSON.parse(await p.ev(`(() => { const e = document.getElementById('${id}'); e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return JSON.stringify([r.left + r.width / 2, r.top + r.height / 2]); })()`));
      for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
      await wait(1500);
    };
    const until = async (code, sec, what) => assert.ok(await p.until(code, sec), what + ' ' + JSON.stringify(await card()));
    // no button for full screen: the window waits, the card says one line, and a click anywhere on the page fills it
    const waits = () => p.ev("!document.getElementById('bigCard').hidden && document.getElementById('bigLine').textContent === 'Click anywhere to fill the audience screen.'");
    const tap = async () => { for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x: 6, y: 300, button: 'left', clickCount: 1 }); await wait(1500); };
    const shown = async () => { const a = await audience(); return !!a && a.stage && a.x >= 1512; };

    await until("!document.getElementById('room').hidden && !document.getElementById('roomShare').hidden", 8, 'the room page');
    await p.ev("(() => { const i = document.getElementById('roomName'); i.value = 'Maya'; i.dispatchEvent(new Event('input')); })()");
    let presses = 1;
    await press('roomShare');
    await until("!!(window.__chan.control && window.__chan.control.readyState === 'open')", 8, 'connected');
    await p.ev(`__push('control', ${JSON.stringify({ type: 'caps', mode: 'share', projector: true, seq: 1, room: { shown: true, recording: false }, videoData: false, chat: true, big: { want: true, ask: 1 } })}); 1`);
    await wait(2000);
    await step('asked for');
    // whatever is offered, until it is up
    for (let i = 0; i < 4 && !(await shown()); i++) {
      const [title, button] = await card();
      if (!button && !(await waits())) break;
      if (button) await press('bigBtn'); else await tap();
      presses++; await wait(2500);
      await step('press ' + i + ' ' + title);
    }
    console.log('     presses from Share my screen to the audience screen: ' + presses);
    assert.ok(await shown(), 'up: ' + JSON.stringify([await card(), await audience()]));
    const win = (await targets())[0].targetId;

    // Stop showing and Put it back, ten times: one press each, the same window, never the laptop
    for (let i = 0; i < 10; i++) {
      if (await waits()) await tap();
      await press('bigBtn');
      const a = await audience();
      assert.ok(a && !a.stage && a.x >= 1512 && !a.says && !a.button, 'stopped ' + i + ': the logo only, over there ' + JSON.stringify(a));
      if (i === 0) await step('stopped showing');
      await press('bigBtn');
      assert.ok(await shown(), 'put back ' + i + ' with one press ' + JSON.stringify([await card(), await audience()]));
      assert.strictEqual((await targets())[0].targetId, win, 'the same window');
      await step('put back ' + i, i === 0);
    }
    const bigs = () => p.ev("JSON.stringify(window.__sent.filter((x) => x.includes('\"big\"')).map((x) => JSON.parse(x.slice(x.indexOf('{'))).state + ':' + (JSON.parse(x.slice(x.indexOf('{'))).why || '')))");
    assert.ok((await bigs()).includes('left:stopped'), await bigs());

    // a display goes and comes back (Chrome's own screen list, where this Chrome can change it)
    const screens = (await b.send('Emulation.getScreenInfos')).result;
    const second = screens && screens.screenInfos.find((s) => !s.isPrimary);
    if (second) {
      const gone = await b.send('Emulation.removeScreen', { screenId: second.id });
      if (!gone.error) {
        await wait(5000); await step('cable out');
        await b.send('Emulation.addScreen', { left: 1512, top: 0, width: 1920, height: 1080 });
        await wait(8000); await step('cable back');
        console.log('     ' + (await p.ev("JSON.stringify(window.__sent.filter((x) => x.includes('cable back')))")));
      } else console.log('     this Chrome cannot remove a screen: ' + gone.error.message);
    } else console.log('     this Chrome cannot list its screens for a cable walk');

    // the permission taken back while it is stopped, then refused: never on the laptop, one next step
    if (!(await shown()) && (await card())[1]) { await press('bigBtn'); await wait(1500); }
    if (await waits()) await tap();
    if ((await card())[1] === 'Take it off the audience screen') await press('bigBtn');
    await access('prompt'); await wait(1500); await step('permission reset');
    // their display back (the one quiet link), then refused: the card, and by hand after two presses
    if (await waits()) await tap();
    if ((await card())[1] === 'Take it off the audience screen') await press('bigBtn');
    await press('bigSwap'); assert.strictEqual(await audience(), null, 'Close it on that display');
    await step('closed on that display');
    await access('denied'); await wait(1500); await step('permission blocked');
    for (let i = 0; i < 4; i++) {
      const [, button] = await card();
      if (button) await press('bigBtn');
      await step('blocked press ' + i, i < 3);
    }
    await access('granted'); await wait(2000); await step('allowed again');
    for (let i = 0; i < 3 && !(await shown()); i++) { if ((await card())[1]) await press('bigBtn'); else if (await waits()) await tap(); await wait(1500); await step('after allow ' + i); }
    console.log('     log: ' + (await p.ev("JSON.stringify(window.__sent.filter((x) => x.includes('screens:')).map((x) => JSON.parse(x.slice(x.indexOf('{'))).path))")));
    assert.deepStrictEqual(b.errors, []);
    console.log('ok   screen access walk');
  } catch (e) { console.log('     page errors: ' + b.errors.join(' | ')); throw e; } finally { await b.stop(); }
}
run().catch((e) => { console.log('FAIL ' + e.message); process.exit(1); });
