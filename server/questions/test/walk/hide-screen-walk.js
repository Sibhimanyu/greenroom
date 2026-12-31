'use strict';
// node hide-screen-walk.js [track]: "Hide my screen" on the REAL presenter page in headless Chrome, two pretend displays, the
// audience window up and the chat open (plans/rooms/briefs/day-29-hide-screen.md). The real screen is magenta. Everything that
// leaves is opened and looked at: the data video (decoded), the media track, the sharp stills, the audience window's video. A
// real pixel is timed by when it was SENT; none may be sent more than 100 ms after a press to hide, until the press to show.
// Pictures to .context/d29-hide-screen/.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');
const { api } = require('./hostchat-out-walk.js');

const DIR = path.join(__dirname, '../../../../.context/d29-hide-screen');
const WIRE = `(() => {
  const T = window.__t;
  T.press = []; T.real = { video: [], track: [], still: [], room: [] }; T.all = { video: 0, track: 0, still: 0, room: 0 }; T.stall = false;
  T.screen.bg = '#ff00ff'; T.check = false;
  addEventListener('beforeunload', (e) => e.stopImmediatePropagation(), true); // the walk reloads while sharing: no dialog
  const is = (kind, f, at) => { T.all[kind]++; if (T.magenta(f) > 3) T.real[kind].push(at); };
  // every press of the button, and what it asked for
  addEventListener('click', (e) => { const b = e.target.closest && e.target.closest('#hideBtn, #bigBtn, #stepBtn'); if (b && (b.id === 'hideBtn' || b.textContent.trim() === 'Show my screen')) T.press.push({ at: performance.now(), hide: b.id === 'hideBtn' }); }, true);
  navigator.mediaDevices.getDisplayMedia = async () => { T.share(1512, 982, 1, 'monitor'); return new MediaStream([T.track]); };
  const reader = (kind) => {
    let r = null, now = null;
    return (track) => {
      if (track === now) return;
      if (r) r.cancel().catch(() => {}); r = null; now = track;
      if (!track || track.kind !== 'video' || track.readyState !== 'live') return;
      const mine = r = new MediaStreamTrackProcessor({ track: track.clone(), maxBufferSize: 30 }).readable.getReader();
      (async () => { for (;;) { const got = await mine.read().catch(() => ({ done: true })); if (got.done || !got.value) break; if (mine === r) is(kind, got.value, performance.now()); got.value.close(); } })();
    };
  };
  const room = reader('room');
  setInterval(() => { const v = document.getElementById('roomVideo') || T.roomEl; if (v) T.roomEl = v; const s = v && v.srcObject; room(s ? s.getVideoTracks()[0] : null); }, 10);
  const Fake = window.RTCPeerConnection;
  window.RTCPeerConnection = class extends Fake {
    createDataChannel(label) {
      const c = super.createDataChannel(label), send = c.send.bind(c);
      let dec = null, parts = [], still = null; const sent = new Map();
      c.send = (d) => {
        send(d);
        if (label === 'video') {
          if (typeof d === 'string') {
            const m = JSON.parse(d); if (m.type !== 'config') return;
            if (!dec || dec.state === 'closed') dec = new VideoDecoder({ output: (f) => { is('video', f, sent.get(f.timestamp) || 0); f.close(); }, error: (e) => { T.decodeError = e.message; } });
            dec.configure({ codec: m.codec, codedWidth: m.width, codedHeight: m.height, description: Uint8Array.from(atob(m.description), (x) => x.charCodeAt(0)) });
            return;
          }
          const p = GreenroomRules.videoUnpack(d.slice());
          sent.set(p.ts, performance.now()); parts.push(p.payload);
          if (parts.reduce((n, x) => n + x.byteLength, 0) < p.total) return;
          const all = new Uint8Array(p.total); let at = 0; parts.forEach((x) => { all.set(x, at); at += x.byteLength; }); parts = [];
          dec.decode(new EncodedVideoChunk({ type: p.key ? 'key' : 'delta', timestamp: p.ts, data: all }));
        } else if (label === 'still') {
          if (typeof d === 'string') { const m = JSON.parse(d); if (m.type === 'still') { still = { bytes: m.bytes, mime: m.mime, got: 0, parts: [], last: 0 }; if (T.stall) c.bufferedAmount = 1e9; } return; }
          const s = still; s.parts.push(d.slice()); s.got += d.byteLength; s.last = performance.now();
          if (s.got >= s.bytes) createImageBitmap(new Blob(s.parts, { type: s.mime })).then((b) => { const f = new VideoFrame(b, { timestamp: 0 }); is('still', f, s.last); f.close(); });
          else if (T.magenta && s.parts.length === 1) s.first = performance.now();
        }
      };
      if (label === 'still') T.stillChan = c;
      return c;
    }
    addTransceiver(kind, o) {
      const s = super.addTransceiver(kind, o);
      if (kind !== 'video') return s;
      const watch = this.watch = reader('track'), replace = s.sender.replaceTrack;
      s.sender.replaceTrack = (x) => { const done = replace(x); watch(x); return done; };
      return s;
    }
    close() { if (this.watch) this.watch(null); super.close(); }
  };
  // real pictures sent while hidden, and how long after the press the last one went
  T.leaks = () => {
    const out = { leaks: 0, worst: 0, by: {} };
    T.press.forEach((p, i) => {
      if (!p.hide) return;
      const until = i + 1 < T.press.length ? T.press[i + 1].at : Infinity;
      Object.keys(T.real).forEach((k) => T.real[k].forEach((at) => { if (at > p.at && at < until) { const ms = at - p.at; out.worst = Math.max(out.worst, ms); if (ms > 100) { out.leaks++; out.by[k] = (out.by[k] || 0) + 1; } } }));
    });
    return out;
  };
})();`;

async function run(videoData) {
  const where = videoData ? 'data video' : 'media track';
  const b = await start(api, { flags: ['--screen-info={1512x982}{1920x1080}'] });
  fs.mkdirSync(DIR, { recursive: true });
  try {
    const p = await b.open('present', '/present/#483920', { popups: true, metrics: false, after: (process.env.WALK_COVER === 'page' ? '' : 'window.__walkWorker = true;') + fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8') + WIRE });
    const origin = await p.ev('location.origin');
    await b.send('Browser.grantPermissions', { origin, permissions: ['windowManagement'], browserContextId: p.ctx });
    await p.c('Page.reload'); await wait(800);
    const state = () => p.ev('JSON.stringify({ all: __t.all, leaks: __t.leaks(), presses: __t.press.length })');
    const until = async (code, sec, what) => assert.ok(await p.until(code, sec), where + ': ' + what + ' ' + await state());
    const press = async (id) => {
      const [x, y] = JSON.parse(await p.ev(`(() => { const e = document.getElementById('${id}'); e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return JSON.stringify([r.left + r.width / 2, r.top + r.height / 2]); })()`));
      for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
    };
    // whichever is there: the corner button to hide, the page's main button to show
    const SHOWER = "(document.getElementById('bigCard').hidden ? document.getElementById('stepBtn') : document.getElementById('bigBtn'))";
    const toggle = () => p.ev(`(document.getElementById('hideBar').hidden ? ${SHOWER} : document.getElementById('hideBtn')).click(); 1`);
    const show = async () => press(await p.ev(`${SHOWER}.id`));
    const big = () => p.ev("JSON.stringify([document.getElementById('bigTitle').textContent, document.getElementById('bigLine').textContent, document.getElementById('bigBtn').textContent, document.getElementById('bigSwap').textContent, !document.getElementById('hideBar').hidden, document.getElementById('bigShareText').textContent])").then(JSON.parse);
    const aud = async () => (await b.send('Target.getTargets')).result.targetInfos.find((t) => t.type === 'page' && /audience\.html/.test(t.url));
    const shot = async (name) => {
      if (videoData === false) return;
      await wait(500);
      fs.writeFileSync(path.join(DIR, name + '-laptop.png'), Buffer.from((await p.c('Page.captureScreenshot', {})).result.data, 'base64'));
      const t = await aud();
      if (t) { const s = (await b.send('Target.attachToTarget', { targetId: t.targetId, flatten: true })).result.sessionId; const r = await b.send('Page.captureScreenshot', {}, s); if (r.result) fs.writeFileSync(path.join(DIR, name + '-window.png'), Buffer.from(r.result.data, 'base64')); }
    };
    let seq = 1;
    const caps = () => p.ev(`__push('control', ${JSON.stringify({ type: 'caps', mode: 'share', projector: true, seq: seq++, room: { shown: true, recording: false }, videoData, still: true, chat: true, big: { want: true, ask: 1 } })}); 1`);
    const main = videoData ? 'video' : 'track';
    // the card is going out: frames keep coming on the path, none real
    const flows = async (step) => { const a = JSON.parse(await state()).all[main]; await until(`__t.all.${main} > ${a + 2}`, 8, step + ': frames still go out'); };
    const clean = async (step) => { console.log("  .. clean " + step); const l = JSON.parse(await state()).leaks; assert.strictEqual(l.leaks, 0, where + ', ' + step + ': ' + JSON.stringify(l)); };
    const step = (x) => console.log("  .. " + x);
    const real = async (step) => { console.log("  .. real " + step); await p.ev('__t.screen.n++; 1'); const n = await p.ev(`__t.real.${main}.length`); await until(`__t.screen.n++, __t.real.${main}.length > ${n + 2}`, 8, step + ': the real picture'); };

    await until("!document.getElementById('room').hidden && !document.getElementById('roomShare').hidden", 8, 'the room page');
    await p.ev("(() => { const i = document.getElementById('roomName'); i.value = 'Maya'; i.dispatchEvent(new Event('input')); })()");
    await press('roomShare');
    await until("!!(window.__chan.control && window.__chan.control.readyState === 'open')", 8, 'connected');
    await caps();
    await until("!document.getElementById('hideBar').hidden", 8, 'the button is there while sharing');
    // onto the audience screen by whatever is offered
    for (let i = 0; i < 5 && !(await p.ev("document.getElementById('bigBtn').textContent === 'Take it off the audience screen'")); i++) { if (await p.ev("!document.getElementById('bigBtn').hidden && !!document.getElementById('bigBtn').offsetParent")) await press('bigBtn'); else for (const type of ['mousePressed', 'mouseReleased']) await p.c('Input.dispatchMouseEvent', { type, x: 6, y: 300, button: 'left', clickCount: 1 }); await wait(1800); }
    await press('chatBtn'); await wait(600);
    await p.ev(`__push('control', ${JSON.stringify({ type: 'chat', id: 'h1', text: 'Two minutes left', from: { name: 'Maya', role: 'moderator' } })}); 1`);
    if (process.env.WALK_COVER !== 'page') assert.ok(await p.ev('__t.inWorker > 0'), where + ': the cover went to its worker');
    await real('before');
    await until('__t.real.still.length > 0 || (__t.screen.n++, false) || __t.real.still.length > 0', 12, 'a real still went before');
    await shot('01-showing-chat-open');
    // the sensor first: a "press" that hides nothing must be counted as a leak
    await p.ev("__t.press.push({ at: performance.now(), hide: true }); __t.screen.n++; 1"); await wait(800); await p.ev('__t.screen.n++; 1'); await wait(800);
    assert.ok(JSON.parse(await state()).leaks.leaks > 0, where + ': the walk can see a real picture go');
    await p.ev('__t.press.length = 0; 1');

    // one press: hidden
    await press('hideBtn');
    await wait(2500); await flows('hidden'); await p.ev('__t.screen.n++; 1'); await wait(1500);
    await clean('one press');
    const said = await big();
    assert.deepStrictEqual([said[0], said[1], said[2], said[4], said[5]], ['Your screen is hidden', 'Everyone sees the Greenroom logo.', 'Show my screen', false, ''], where + ': hidden is the main state ' + said);
    assert.ok(['', 'Take it off the audience screen'].includes(said[3]), where + ': the next step, where there is one, waits as a link: ' + said[3]);
    assert.ok(await p.until("!!document.querySelector('#bigPic .ss-set:not([hidden]) .ss-logo img')", 8), where + ': the logo on the drawn display');
    assert.strictEqual(await p.ev("document.activeElement.id"), 'bigBtn', 'the keyboard stays on the way back');
    assert.ok(await p.ev(`__t.stillChan && __t.all.still > 0`));
    console.log('     ' + where + ': last real picture ' + Math.round(JSON.parse(await state()).leaks.worst) + ' ms after the press');
    await shot('02-hidden-chat-open');
    // the hidden page in a small window and with the chat shut
    const sized = async (name, w, h) => { if (w) await p.c('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: 1, mobile: false }); await wait(900); await shot(name); };
    await sized('02b-hidden-small-chat-open', 900, 650);
    await p.ev("document.querySelector('.hc-x') && document.querySelector('.hc-x').click(); 1");
    await sized('02c-hidden-small-chat-shut', 700, 650);
    await p.c('Emulation.clearDeviceMetricsOverride');
    await sized('02d-hidden-laptop-chat-shut');
    await press('chatBtn'); await wait(600);
    await clean('small windows');
    await show(); await real('shown again'); await shot('03-shown-again');

    // a slow computer
    await p.c('Emulation.setCPUThrottlingRate', { rate: 6 });
    for (let i = 0; i < 6; i++) { await real('slow ' + i); await press('hideBtn'); await wait(2500); await clean('slow computer ' + i); await show(); }
    console.log('     ' + where + ', six times slowed: worst ' + Math.round(JSON.parse(await state()).leaks.worst) + ' ms');
    await p.c('Emulation.setCPUThrottlingRate', { rate: 1 });

    // two hundred quick presses, ending hidden
    for (let i = 0; i < 201; i++) { await toggle(); if (i % 3 === 0) await p.ev('__t.screen.n++; 1'); await wait(i % 7 * 5); }
    await wait(3000); await flows('after 201 presses'); await clean('201 quick presses');
    assert.strictEqual((await big())[0], 'Your screen is hidden');

    // a reconnect, a resize, a new slide, the chat shut and opened: still hidden
    await p.ev("__pc.connectionState = 'failed'; __pc.onconnectionstatechange(); 1");
    await until("window.__chan.control && __chan.control.readyState === 'open' && __pc.connectionState === 'connected'", 12, 'the link came back');
    await caps(); await wait(2000); await flows('reconnected'); await clean('reconnect');
    assert.ok(await p.ev("window.__sent.filter((x) => x.includes('\"type\":\"hidden\",\"hidden\":true')).length > 1"), 'the Mac is told again');
    await p.c('Emulation.setDeviceMetricsOverride', { width: 800, height: 700, deviceScaleFactor: 1, mobile: false }); await wait(1500);
    await p.ev('__t.screen.n++; 1'); await wait(1500); await clean('resize');
    await p.c('Emulation.clearDeviceMetricsOverride');
    await p.ev("document.querySelector('.hc-x') && document.querySelector('.hc-x').click(); 1"); await wait(1200); await press('chatBtn'); await wait(1200); await clean('chat shut and opened');
    await shot('04-hidden-after-reconnect');

    // the audience screen's steps, by the quiet link, while hidden
    const link = async (words) => { if ((await big())[3] !== words) return false; await press('bigSwap'); await wait(1500); return true; };
    assert.ok(await link('Take it off the audience screen'), where + ': taken off by the link ' + await big());
    await shot('05-hidden-taken-off');
    assert.ok(await link('Put it back on the audience screen'), where + ': put back by the link ' + await big());
    await clean('taken off and put back');

    // a still on its way: held in the channel, then hidden
    await show(); await real('shown');
    await p.ev('__t.stall = true; __t.screen.n++; 1'); await wait(2500);
    await press('hideBtn'); await p.ev('__t.stall = false; __t.stillChan.bufferedAmount = 0; __t.stillChan.onbufferedamountlow && __t.stillChan.onbufferedamountlow(); 1');
    await wait(3000); await clean('a still on its way');

    // a reload while hidden comes back hidden
    const before = JSON.parse(await state()).leaks;
    await p.c('Page.reload'); await wait(1500);
    await until("!document.getElementById('room').hidden && !document.getElementById('roomShare').hidden || !document.getElementById('ready').hidden", 12, 'back after a reload');
    await p.ev("(() => { const i = document.getElementById('roomName'); if (i && i.offsetParent) { i.value = 'Maya'; i.dispatchEvent(new Event('input')); } })()");
    if (await p.ev("!!document.getElementById('roomShare').offsetParent")) await press('roomShare'); else if (await p.ev("!!document.getElementById('stepBtn').offsetParent")) await press('stepBtn');
    await until("!!(window.__chan.control && window.__chan.control.readyState === 'open')", 8, 'connected again'); await caps();
    await until("document.getElementById('bigTitle').textContent === 'Your screen is hidden'", 8, 'sharing again, hidden');
    await wait(3000);
    assert.strictEqual((await big())[0], 'Your screen is hidden', where + ': back hidden');
    assert.strictEqual(await p.ev(`__t.real.video.length + __t.real.track.length + __t.real.still.length + __t.real.room.length`), 0, where + ': not one real picture after the reload ' + await state());
    await shot('06-reloaded-hidden');
    assert.strictEqual(before.leaks, 0);
    assert.deepStrictEqual(b.errors, [], where);
    console.log('ok   ' + where);
  } catch (e) { console.log('     page errors: ' + b.errors.join(' | ')); throw e; } finally { await b.stop(); }
}
(async () => {
  let failed = 0;
  for (const v of [true, false].filter((v) => !process.argv[2] || process.argv[2] === (v ? 'video' : 'track'))) await run(v).catch((e) => { failed++; console.log('FAIL ' + e.message.slice(0, 900)); });
  process.exit(failed ? 1 : 0);
})();
