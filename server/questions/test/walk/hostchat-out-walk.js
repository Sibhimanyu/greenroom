'use strict';
// node hostchat-out-walk.js (WALK_COVER=page: the cover on the page, not in its worker): the REAL presenter page in headless Chrome, sharing a drawn screen that shows the page and its chat panel.
// Everything that leaves the page is opened and looked at: the data video (decoded), the media track, the sharp stills (their
// pictures), and the track the audience window shows. None may hold a word of the chat, over open, slide change, move, the page
// hidden, reconnect and close. At the end words are put on the screen with the chat shut, to show each way out is checked.
const fs = require('node:fs'), path = require('node:path'), assert = require('node:assert');
const { start, wait } = require('./chrome.js');

// Runs in the page before its scripts, after chrome.js's pretend WebRTC: it wraps it.
const WIRE = `(() => {
  const T = window.__t;
  T.seen = { video: 0, track: 0, still: 0, room: 0 }; T.bad = { video: 0, track: 0, still: 0, room: 0, other: 0 }; T.stills = []; T.stall = false;
  const BGS = ['#ffffff', '#d9b46a', '#e4f4e4', '#8fa6c0', '#f4f4f4', '#a0a0a0'];
  T.change = () => { T.changes = (T.changes || 0) + 1; T.screen.bg = BGS[T.changes % BGS.length]; T.screen.n++; };   // a new slide
  const see = (kind, pic) => { T.seen[kind]++; if (T.magenta(pic) > 3) T.bad[kind]++; };
  const asFrame = async (bmp) => { const f = new VideoFrame(bmp, { timestamp: 0 }); see('still', f); f.close(); };
  navigator.mediaDevices.getDisplayMedia = async () => { T.share(1512, 982, 1); return new MediaStream([T.track]); };
  const reader = (kind) => {
    let r = null, input = null, now = null;
    return (track) => {
      if (track === now) return;
      if (r) r.cancel().catch(() => {}); if (input) input.stop(); r = input = null; now = track;
      if (!track || track.kind !== 'video' || track.readyState !== 'live') return;
      input = track.clone();
      const mine = r = new MediaStreamTrackProcessor({ track: input, maxBufferSize: 30 }).readable.getReader();
      (async () => { for (;;) { const got = await mine.read().catch(() => ({ done: true })); if (got.done || !got.value) break; if (mine === r) see(kind, got.value); got.value.close(); } })();
    };
  };
  const room = reader('room');
  setInterval(() => { const v = T.roomEl || (T.roomEl = document.getElementById('roomVideo')), s = v && v.srcObject; room(s ? s.getVideoTracks()[0] : null); }, 20);
  const Fake = window.RTCPeerConnection;
  window.RTCPeerConnection = class extends Fake {
    createDataChannel(label) {
      const c = super.createDataChannel(label), send = c.send.bind(c);
      let dec = null, parts = [], still = null;
      c.send = (d) => {
        send(d);
        if (label === 'video') {
          if (typeof d === 'string') {
            const m = JSON.parse(d); if (m.type !== 'config') return;
            if (!dec || dec.state === 'closed') dec = new VideoDecoder({ output: (f) => { see('video', f); f.close(); }, error: (e) => { T.decodeError = e.message; } });
            { dec.configure({ codec: m.codec, codedWidth: m.width, codedHeight: m.height, description: Uint8Array.from(atob(m.description), (x) => x.charCodeAt(0)) }); }
            return;
          }
          const p = GreenroomRules.videoUnpack(d.slice());
          parts.push(p.payload);
          if (parts.reduce((n, x) => n + x.byteLength, 0) < p.total) return;
          const all = new Uint8Array(p.total); let at = 0; parts.forEach((x) => { all.set(x, at); at += x.byteLength; }); parts = [];
          dec.decode(new EncodedVideoChunk({ type: p.key ? 'key' : 'delta', timestamp: p.ts, data: all }));
        } else if (label === 'still') {
          if (typeof d === 'string') {
            const m = JSON.parse(d); if (m.type !== 'still') return;
            still = { bytes: m.bytes, mime: m.mime, got: 0, parts: [] }; T.stills.push(still);
            if (T.stall) c.bufferedAmount = 1e9;
            return;
          }
          still.parts.push(d.slice()); still.got += d.byteLength;
          if (still.got >= still.bytes) createImageBitmap(new Blob(still.parts, { type: still.mime })).then(asFrame);
        } else if (typeof d !== 'string' && label !== 'probe') T.bad.other++;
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
})();`;

const api = (method, at, query, body) => {
  if (at.startsWith('/api/questions/code/')) return [200, { kind: 'presenter' }];
  if (/\/mode$/.test(at)) return [200, { room: true, mode: 'share', host: 'live' }];
  if (at === '/api/stage/join') return [200, body.presenterToken ? { presenterToken: 't', mode: 'share' } : { knockId: 'k', presenterToken: 't' }];   // a reconnect does not knock again
  if (/\/knock$/.test(at)) return [200, { state: 'allowed', mode: 'share' }];
  if (/\/state$/.test(at)) return [200, { host: 'live', ended: false, recording: 'off' }];
  if (/\/signals$/.test(at)) return [200, { signals: [] }];
  if (at === '/api/account/me') return [200, { signedIn: false }];
  return [200, {}];
};

async function run(videoData) {
  const walk = await start(api);
  const where = videoData ? 'data video' : 'media track';
  try {
    const p = await walk.open('present', '/present/#483920', { w: 1280, h: 800, after: (process.env.WALK_COVER === 'page' ? '' : 'window.__walkWorker = true;') + fs.readFileSync(path.join(__dirname, 'hostchat-page.js'), 'utf8') + WIRE });
    const state = () => p.ev('JSON.stringify({ seen: __t.seen, bad: __t.bad, written: __t.leaks, stills: __t.stills.length, decode: __t.decodeError })');
    const until = async (code, sec, what) => assert.ok(await p.until(code, sec), where + ': ' + what + ' ' + await state());
    let seq = 1;
    const caps = () => p.ev(`__push('control', ${JSON.stringify({ type: 'caps', mode: 'share', projector: true, seq: seq++, room: { shown: true, recording: false }, videoData, still: true, chat: true })}); 1`);
    const clean = async (step) => { assert.deepStrictEqual(JSON.parse(await state()).bad, { video: 0, track: 0, still: 0, room: 0, other: 0 }, where + ', ' + step + ': ' + await state()); assert.strictEqual(await p.ev('__t.leaks'), 0, where + ', ' + step); };
    const main = videoData ? 'video' : 'track';
    // pictures still going out, and a sharp still of them
    const flowing = async (step) => {
      const a = JSON.parse(await state());
      await p.ev(`__t.change(); 1`);
      await until(`__t.seen.${main} > ${a.seen[main] + 3} && __t.seen.room > ${a.seen.room + 3}`, 8, step + ': the picture flows');
      await until(`__t.seen.still > ${a.seen.still}`, 12, step + ': a sharp still');
      await clean(step);
    };
    const chatOpen = () => p.ev(`document.getElementById('chatBtn').click(); 1`);
    const words = async () => { await until('__t.words()', 8, 'the words are up'); };
    const shut = () => p.ev(`document.querySelector('.hc-x').click(); 1`);
    const drop = () => p.ev(`__pc.connectionState = 'failed'; __pc.onconnectionstatechange(); 1`);
    const back = async () => {
      await until(`window.__chan.control && __chan.control.readyState === 'open' && __pc.connectionState === 'connected'`, 12, 'the link came back');
      await caps();
    };

    await p.until("!document.getElementById('room').hidden && !document.getElementById('roomShare').hidden");
    await p.ev("(() => { const i = document.getElementById('roomName'); i.value = 'Maya'; i.dispatchEvent(new Event('input')); document.getElementById('roomShare').click(); })()");
    await until("!!(window.__chan.control && window.__chan.control.readyState === 'open')", 8, 'connected');
    await caps();
    await until(`!document.getElementById('chatWrap').hidden && !document.getElementById('chatBtn').hidden && !!document.getElementById('chatBtn').offsetParent`, 10, 'the chat button is on the sharing screen');
    assert.ok(await p.ev(`__t.sent !== undefined && window.__sent.some((s) => s.includes('chat-can'))`), where + ': chat-can was said');
    if (process.env.WALK_COVER !== 'page') assert.ok(await p.ev('__t.inWorker > 0'), where + ': the cover went to its worker');
    await flowing('before');

    // a still half on its way when the chat opens is never finished
    await p.ev('__t.stall = true; __t.change(); 1');
    const had = await p.ev('__t.stills.length');
    await until(`__t.stills.length > ${had}`, 12, 'a still is on its way');
    await chatOpen();
    await p.ev('__t.stall = false; __t.stillChan.bufferedAmount = 0; 1');
    await p.ev(`__push('control', ${JSON.stringify({ type: 'chat', id: 'h1', text: 'Two minutes left', from: { name: 'Maya', role: 'moderator' } })}); 1`);
    await words();
    await p.ev("document.querySelector('.hc-field').value = 'ok'; 1");
    assert.strictEqual(await p.ev(`__t.stills[${had}].got`), 0, where + ': the still from before went on');
    await flowing('open');
    await flowing('slide change');
    await p.ev('__t.view.x = 120; __t.view.y = 90; 1');
    await wait(900);
    await flowing('move');
    await p.ev('__t.behind(true); 1'); await wait(500);
    await flowing('page behind the slides');
    await p.ev('__t.behind(false); 1'); await words();
    await flowing('page back');
    await p.ev('__t.outer = { w: 4000, h: 3000 }; 1'); await wait(900);
    await clean('page over the whole screen');
    await p.ev('__t.outer = { w: 200, h: 200 }; 1'); await wait(900);
    await flowing('small again');
    await drop(); await back();
    await flowing('reconnect');
    await shut();
    await wait(1200);
    await flowing('close');
    // opened while the link to the Mac is down
    await drop();
    await chatOpen();
    await back();
    await words();
    await flowing('opened while the link was down');
    await shut();
    await wait(1200);
    await flowing('closed again');

    // the check itself: words on the screen with the chat shut must be seen on every way out
    await p.ev("__t.over = [{ x: 700, y: 200, w: 200, h: 200, c: '#ff00ff' }]; __t.change(); 1");
    await until(`__t.bad.${main} > 0 && __t.bad.still > 0 && __t.bad.room > 0`, 12, 'the check sees words when nothing covers them');
    assert.deepStrictEqual(walk.errors, [], where);
    console.log('ok   ' + where + ': ' + await state());
  } finally { await walk.stop(); }
}

module.exports = { WIRE, api };
if (require.main === module) (async () => {
  let failed = 0;
  for (const videoData of [true, false]) await run(videoData).catch((e) => { failed++; console.log('FAIL ' + e.message); });
  process.exit(failed ? 1 : 0);
})();
