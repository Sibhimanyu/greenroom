'use strict';
// A headless Chrome spoken to over its own protocol (no packages), and a pretend laptop: a second page that answers the offer with a drawn
// screen, a drawn camera and a tone. It has its own throwaway profile and fake devices: this computer's camera, microphone and screen are
// never asked for, and no window opens.
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn } = require('node:child_process');
const { must } = require('./helpers-labs');
const { here } = require('./helpers-live');

const CHROME = [process.env.CHROME_PATH, '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', '/usr/bin/google-chrome', '/usr/bin/chromium']
  .find((p) => p && fs.existsSync(p)) || '';
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Every wait on Chrome has an end. One with none keeps the test file running for ever: its process holds the file open, and a hook that waits
// (close) is not ended by the test's own timeout.
const START_MS = 30000, REPLY_MS = 60000;
const within = (promise, ms, what) => new Promise((done, fail) => {
  const timer = setTimeout(() => fail(new Error('Chrome did not answer: ' + what)), ms);
  promise.then((v) => { clearTimeout(timer); done(v); }, (e) => { clearTimeout(timer); fail(e); });
});

async function browser({ chrome = CHROME, startMs = START_MS, replyMs = REPLY_MS } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'grlab-chrome-'));
  const child = spawn(chrome, ['--headless=new', '--user-data-dir=' + dir, '--remote-debugging-port=0', '--no-first-run', '--no-default-browser-check',
    '--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--mute-audio', '--autoplay-policy=no-user-gesture-required',
    '--disable-features=WebRtcHideLocalIpsWithMdns', '--hide-scrollbars', '--disable-background-timer-throttling', '--disable-renderer-backgrounding',
    '--host-resolver-rules=MAP * ~NOTFOUND , EXCLUDE 127.0.0.1', 'about:blank'], { stdio: 'ignore' });
  // A Chrome that will not start is put away, not left running.
  const remove = () => { child.kill('SIGKILL'); fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }); };
  let ws;
  try {
    const portFile = path.join(dir, 'DevToolsActivePort');
    const written = () => fs.existsSync(portFile) && fs.readFileSync(portFile, 'utf8').includes('\n');
    for (const end = Date.now() + startMs; !written() && Date.now() < end;) await sleep(50);
    if (!written()) throw new Error('Chrome did not start in ' + startMs + ' ms');
    const [port, at] = fs.readFileSync(portFile, 'utf8').split('\n');
    ws = new WebSocket('ws://127.0.0.1:' + port + at);
    await within(new Promise((done, fail) => { ws.onopen = done; ws.onerror = fail; }), startMs, 'connect');
  } catch (e) { remove(); throw e; }
  let n = 0;
  const waiting = new Map(), listeners = new Map();
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.id) { const w = waiting.get(m.id); waiting.delete(m.id); if (!w) return; if (m.error) w.fail(new Error(w.method + ': ' + m.error.message)); else w.done(m.result); }
    else if (listeners.has(m.sessionId)) listeners.get(m.sessionId)(m);
  };
  const send = (method, params = {}, sessionId = undefined) => within(new Promise((done, fail) => {
    if (ws.readyState !== WebSocket.OPEN) return fail(new Error(method + ': Chrome is gone'));
    waiting.set(++n, { done, fail, method });
    ws.send(JSON.stringify({ id: n, method, params, sessionId }));
  }), replyMs, method);
  ws.onclose = () => { for (const w of waiting.values()) w.fail(new Error(w.method + ': Chrome is gone')); waiting.clear(); };

  // A tab of its own. `who`: the made-up person every request of the tab is signed in as.
  async function page({ who = '', width = 1440, height = 900 } = {}) {
    const { targetId } = await send('Target.createTarget', { url: 'about:blank', newWindow: true });
    const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
    const call = (method, params) => send(method, params, sessionId);
    const p = { errors: [], requests: [] };
    listeners.set(sessionId, (m) => {
      if (m.method === 'Runtime.exceptionThrown') p.errors.push(String((m.params.exceptionDetails.exception || {}).description || m.params.exceptionDetails.text));
      if (m.method === 'Runtime.consoleAPICalled') p.errors.push('console: ' + m.params.args.map((a) => a.value || a.description).join(' '));
      if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') p.errors.push(m.params.entry.text + ' ' + (m.params.entry.url || ''));
      if (m.method === 'Network.requestWillBeSent') p.requests.push(m.params.request.url);
    });
    await call('Runtime.enable'); await call('Log.enable'); await call('Page.enable'); await call('Network.enable');
    if (who) await call('Network.setExtraHTTPHeaders', { headers: { 'x-test-user': who } });
    await call('Network.setBlockedURLs', { urls: ['*heresay*'] });
    p.signIn = (name) => call('Network.setExtraHTTPHeaders', { headers: name ? { 'x-test-user': name } : {} });
    p.size = (w, h, mobile = w < 700, scale = 1) => call('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: scale, mobile });
    await p.size(width, height);
    p.zone = (timezoneId) => call('Emulation.setTimezoneOverride', { timezoneId });
    p.eval = async (code) => {
      const r = await call('Runtime.evaluate', { expression: code, awaitPromise: true, returnByValue: true, userGesture: true });
      if (r.exceptionDetails) throw new Error((r.exceptionDetails.exception || {}).description || r.exceptionDetails.text);
      return r.result.value;
    };
    p.goto = async (url) => { await call('Page.navigate', { url }); await sleep(100); await p.until('document.readyState === "complete"'); };
    p.until = async (code, ms = 20000) => {
      for (const end = Date.now() + ms; ;) {
        let v = false;
        try { v = await p.eval(code); } catch (_) { v = false; }
        if (v) return v;
        if (Date.now() > end) throw new Error('never true: ' + code + '\nPage says: ' + await p.eval('document.body.innerText').catch(() => '?') + '\n' + p.errors.join('\n'));
        await sleep(100);
      }
    };
    p.text = () => p.eval("document.body.innerText.replace(/\\u00a0/g, ' ')");   // times of day hold a no-break space
    // The button (or tab, or choice) with these words or this name. `within`: a selector.
    const find = (label, within) => `[...document.querySelectorAll(${JSON.stringify((within ? within + ' ' : '') + 'button, ' + (within ? within + ' ' : '') + 'a.btn')})].find((b) => !b.disabled && b.getClientRects().length && ((b.getAttribute('aria-label') || '').replace(/\\u00a0/g, ' ') === ${JSON.stringify(label)} || b.innerText.replace(/\\u00a0/g, ' ').trim() === ${JSON.stringify(label)}))`;
    p.click = async (label, within = '') => { await p.until('!!' + find(label, within)); await p.eval(find(label, within) + '.click()'); };
    p.has = (label, within = '') => p.eval('!!' + find(label, within));
    p.mouse = (type, x, y, more = {}) => call('Input.dispatchMouseEvent', { type, x, y, button: 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1, ...more });
    p.key = (type, key, code, more = {}) => call('Input.dispatchKeyEvent', { type, key, code, ...more });
    p.shot = async (file) => { const r = await call('Page.captureScreenshot', { format: 'png', captureBeyondViewport: false }); fs.writeFileSync(file, Buffer.from(r.data, 'base64')); };
    p.full = async (file) => { const h = await p.eval('Math.ceil(document.documentElement.scrollHeight)'), w = await p.eval('innerWidth'); await p.size(w, Math.max(h, 700)); await sleep(150); await p.shot(file); };
    // Requests whose address has `part` in it get no answer from now on; '' lets them through again.
    p.stall = (part) => (part ? call('Fetch.enable', { patterns: [{ urlPattern: '*' + part + '*' }] }) : call('Fetch.disable'));
    p.close = () => send('Target.closeTarget', { targetId });
    return p;
  }

  async function close() {
    try { await send('Browser.close'); } catch (_) { /* gone */ }
    ws.close();
    await new Promise((done) => { if (child.exitCode !== null) return done(); child.on('exit', done); setTimeout(() => { child.kill('SIGKILL'); done(); }, 3000); });
    fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
  return { page, close };
}

// What runs in the laptop's page: the laptop's half of PROTOCOL-live.md, as little of it as the tests need.
const LAPTOP = `
window.fake = { got: [], peers: new Map(), heard: 0 };
(() => {
  const draw = (w, h, paint) => { const c = document.createElement('canvas'); c.width = w; c.height = h; const g = c.getContext('2d'); let n = 0; const step = () => paint(g, n++, w, h); step(); setInterval(step, 100); return c.captureStream(10).getVideoTracks()[0]; };
  const screen = draw(1280, 800, (g, n, w, h) => {
    g.fillStyle = '#3f6b78'; g.fillRect(0, 0, w, h); g.fillStyle = '#fff'; g.fillRect(90, 90, w - 180, h - 150); g.fillStyle = '#e7e8ec'; g.fillRect(90, 90, w - 180, 56);
    g.fillStyle = '#1d2230'; g.font = '600 48px sans-serif'; g.fillText('Northside Bakery', 160, 240); g.font = '26px sans-serif'; g.fillText('Bread tins and baking things', 160, 290);
    ['#c9b08a', '#8fa77c', '#b8745c'].forEach((c, i) => { g.fillStyle = c; g.fillRect(160 + i * 330, 340, 300, 250); });
    g.fillStyle = '#1d2230'; g.fillRect(160, 640, 200, 60); g.fillStyle = '#fff'; g.fillText('Add to basket', 182, 678); g.fillRect(w - 40 - (n % 20), 20, 8, 8);
  });
  const camera = draw(320, 240, (g, n) => { g.fillStyle = '#1b2a20'; g.fillRect(0, 0, 320, 240); g.fillStyle = '#cfdaae'; g.beginPath(); g.arc(160, 120, 60, 0, 7); g.fill(); g.fillStyle = '#0e2416'; g.font = '600 44px sans-serif'; g.fillText('T', 147, 135); g.fillRect(n % 320, 236, 4, 4); });
  const tone = () => { const a = new AudioContext(), o = a.createOscillator(), out = a.createMediaStreamDestination(), gain = a.createGain(); gain.gain.value = 0.01; o.connect(gain).connect(out); o.start(); return out.stream.getAudioTracks()[0]; };
  window.fake.answer = async (conn, offer, extra) => {
    const pc = new RTCPeerConnection();
    const peer = { pc, channels: {}, extra: extra || {} };
    window.fake.peers.set(conn, peer);
    pc.ontrack = (e) => { if (e.transceiver.mid === '3') peer.talk = e.receiver; };
    pc.ondatachannel = (e) => {
      const c = e.channel;
      peer.channels[c.label] = c;
      c.onmessage = (m) => {
        const msg = JSON.parse(m.data), result = msg.type === 'command' && (peer.extra.results || {})[msg.name];
        window.fake.got.push({ channel: c.label, conn, msg });
        if (result) c.send(JSON.stringify(Object.assign({ type: 'command.result', request_id: msg.request_id, ok: true }, result)));
      };
      if (c.label === 'keys') {
        const hello = () => { c.send(JSON.stringify({ type: 'ready', caps: peer.extra.caps || ['draw', 'undo', 'calibrate', 'ask'], commands: peer.extra.commands || [] })); if (peer.extra.levels) c.send(JSON.stringify(Object.assign({ type: 'device.levels' }, peer.extra.levels))); c.send(JSON.stringify(Object.assign({ type: 'state', screen: 'ok', browser: 'ok', camera: 'ok', mic: 'ok', speaking: false }, peer.extra.state || {}))); };
        if (c.readyState === 'open') hello(); else c.onopen = hello;
        peer.alive = setInterval(() => { if (c.readyState === 'open' && !peer.quiet) c.send(JSON.stringify({ type: 'alive' })); }, 500);
      }
    };
    await pc.setRemoteDescription({ type: 'offer', sdp: offer });
    const lines = pc.getTransceivers();
    const tracks = [screen, camera, tone()];
    for (let i = 0; i < 3; i++) { await lines[i].sender.replaceTrack(tracks[i]); lines[i].direction = 'sendonly'; }
    lines[3].direction = 'recvonly';
    await pc.setLocalDescription(await pc.createAnswer());
    if (pc.iceGatheringState !== 'complete') await new Promise((done) => { pc.onicegatheringstatechange = () => { if (pc.iceGatheringState === 'complete') done(); }; setTimeout(done, 2000); });
    return pc.localDescription.sdp;
  };
  window.fake.close = () => { for (const p of window.fake.peers.values()) { clearInterval(p.alive); p.pc.close(); } window.fake.peers.clear(); };
})();
`;

// The laptops of a studio, alive: each says it is there, takes what the pages sent it and answers offers. The fake clock runs with the real
// one, so that the server's limits and "away" behave. stop() ends it; laptop.silent(i) makes one stop calling.
async function laptops(b, s) {
  const tab = await b.page({ who: '' });
  await tab.goto(s.w.base + '/health');
  await tab.eval(LAPTOP);
  const silent = new Set(), got = s.ids.map(() => new Set()), offers = [], rec = [];
  const can = (i) => (((s.extras && s.extras[i]) || s.extra || {}).caps) || [];
  let stopped = false, last = Date.now(), lastHere = 0;
  const clock = setInterval(() => { const now = Date.now(); s.w.clock.now += now - last; last = now; }, 100);
  const one = async (i) => {
    const agent = await s.agent(i, { got: [...got[i]], ...(rec[i] ? { rec: rec[i] } : {}) });
    const session = agent.session;
    if (!session) return;
    // As the agent does: it says what its recording is doing.
    if (session.record) rec[i] = { session: session.id, take: session.take, state: 'on' };
    else if (rec[i]) rec[i] = { ...rec[i], state: 'off' };
    for (const sig of session.signals || []) {
      if (got[i].has(sig.id)) continue;
      got[i].add(sig.id);
      if (sig.kind !== 'offer') continue;
      const offer = JSON.parse(sig.data);
      offers.push({ laptop: i, conn: sig.conn, length: sig.data.length, ...offer });
      const extra = (s.extras && s.extras[i]) || s.extra || {};
      const sdp = await tab.eval(`window.fake.answer(${JSON.stringify(sig.conn)}, ${JSON.stringify(offer.sdp)}, ${JSON.stringify(extra)})`);
      // Signed as the agent signs it, with the laptop's own key (forged: with somebody else's).
      const signer = extra.forged ? crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' }).privateKey : s.laptops[i].privateKey;
      const signature = crypto.sign('sha256', Buffer.from(['greenroom-lab-answer-v1', session.id, s.ids[i], sig.conn, sdp].join('\n')), signer).toString('base64');
      const body = { laptop: s.ids[i], session: session.id, person: sig.person, conn: sig.conn, kind: 'answer', data: JSON.stringify({ v: 1, sdp, sig: signature }) };
      must(await s.laptops[i].post(s.laptops[i].sign('signal', body)));
    }
  };
  const loop = (async () => {
    while (!stopped) {
      try {
        if (Date.now() - lastHere > 15000) { lastHere = Date.now(); for (let i = 0; i < s.ids.length; i++) if (!silent.has(i)) await here(s.laptops[i], can(i).includes('microphone') ? { microphone: 1 } : {}); }
        for (let i = 0; i < s.ids.length; i++) if (!silent.has(i)) await one(i);
      } catch (e) { if (!stopped) console.error('pretend laptop:', e.message); }
      await sleep(250);
    }
  })();
  return {
    tab, offers, silent,
    // What the pages sent over the channels.
    got: () => tab.eval('window.fake.got'),
    forget: () => tab.eval('window.fake.got.length = 0'),
    async stop() { stopped = true; await loop; clearInterval(clock); },
  };
}

module.exports = { CHROME, browser, laptops, sleep, crypto };
