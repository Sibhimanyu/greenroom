'use strict';
// node present-first-walk.js [mac|windows|linux] [WxH]: the presenter's page as somebody new meets it, step by step, on the real
// page in headless Chrome with a pretend service and Mac. A picture of each step in .context/n4-present/, and in words.txt what
// each shows and what can be pressed on it.
const fs = require('node:fs'), path = require('node:path');
const { start, wait } = require('./chrome.js');

const OUT = path.join(__dirname, '../../../../.context/n4-present');
const UA = {
  mac: ['macOS', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36'],
  windows: ['Windows', 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36'],
  linux: ['Linux', 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36'],
};
const init = (platform) => `(() => {
  const d = (o, k, v) => Object.defineProperty(o, k, { configurable: true, get: () => v });
  d(navigator, 'userAgent', ${JSON.stringify(UA[platform][1])});
  d(navigator, 'userAgentData', { platform: ${JSON.stringify(UA[platform][0])}, mobile: false, brands: [{ brand: 'Google Chrome', version: '140' }] });
  window.__two = false;
  Object.defineProperty(window.screen, 'isExtended', { configurable: true, get: () => window.__two });
  const screens = [{ isPrimary: true, isInternal: true, label: 'Built-in', left: 0, top: 0, width: 1512, height: 982, availLeft: 0, availTop: 0, availWidth: 1512, availHeight: 944 }, { label: 'Projector', left: 1512, top: 0, width: 1920, height: 1080, availLeft: 1512, availTop: 0, availWidth: 1920, availHeight: 1080 }];
  window.getScreenDetails = async () => ({ screens: window.__two ? screens : screens.slice(0, 1), currentScreen: screens[0], addEventListener() {} });
  window.Notification = class { static permission = 'default'; static requestPermission() { return Promise.resolve('default'); } close() {} };
})();`;

const desk = { knock: 'pending', over: false, host: 'live', signals: [], seq: 0 };
const api = (method, at, query, body) => {
  if (at.startsWith('/api/questions/code/')) return desk.over ? [404, { ended: true }] : [200, { kind: 'presenter' }];
  if (/\/mode$/.test(at)) return desk.over ? [404, {}] : [200, { room: true, mode: 'share', host: desk.host }];
  if (at === '/api/stage/join') return desk.over ? [404, {}] : [200, desk.knock === 'allowed' && body.presenterToken ? { presenterToken: 't', mode: 'share' } : { knockId: 'k', presenterToken: 't' }];
  if (/\/knock$/.test(at)) return [200, { state: desk.knock, mode: 'share' }];
  if (/\/state$/.test(at)) return [200, { host: desk.host, ended: desk.over, recording: 'off' }];
  if (/\/signals$/.test(at)) return [200, { signals: desk.signals.filter((s) => s.seq > +query.get('after')) }];
  if (at === '/api/account/me') return [200, { signedIn: false }];
  return [200, {}];
};

// what a person sees, and what they can press
const READ = `(() => {
  const seen = (e) => { if (!e.getClientRects().length) return false; const s = getComputedStyle(e), r = e.getBoundingClientRect(); return s.visibility !== 'hidden' && r.width > 1 && r.height > 1 && !e.closest('[hidden], [aria-hidden="true"]'); };
  const words = [...document.querySelectorAll('h1, h2, h3, p, li, button, a, label, .gj-title, [role=status], .cap, .t')].filter(seen).map((e) => e.innerText.trim().replace(/\\s+/g, ' ')).filter(Boolean);
  const press = [...document.querySelectorAll('button, a[href], input, summary')].filter(seen).map((e) => (e.innerText.trim() || e.getAttribute('aria-label') || e.id) + (e.disabled ? ' (dead)' : ''));
  return { words: [...new Set(words)], press, over: document.documentElement.scrollHeight - innerHeight };
})()`;

async function run(walk, platform, w, h) {
  Object.assign(desk, { knock: 'pending', over: false, host: 'live', signals: [], seq: 0 });
  const tag = `${platform}-${w}x${h}`, said = [];
  let p = await walk.open('present', '/present/', { w, h, init: init(platform) });
  let seq = 0, n = 0;
  const step = async (name) => {
    await wait(700);
    const r = await p.ev(READ) || { words: ['(page gone)'], press: [], over: 0 };
    said.push(`## ${String(++n).padStart(2, '0')} ${name}\n  ${r.words.join('\n  ')}\n  PRESS: ${r.press.join(' | ')}${r.over > 4 ? '\n  SCROLLS by ' + r.over : ''}`);
    await p.shot(path.join(OUT, `${tag}-${String(n).padStart(2, '0')}-${name.replace(/[^a-z0-9]+/gi, '-')}.png`));
  };
  const push = (m) => p.ev(`__push('control', ${JSON.stringify(m)}); 1`);
  const caps = (more) => push(Object.assign({ type: 'caps', mode: 'share', projector: true, seq: ++seq, room: { shown: true, recording: false }, videoData: false, still: false, chat: true }, more));
  const click = (id) => p.ev(`(() => { const b = document.getElementById('${id}'); if (b && b.offsetParent) b.click(); return !!b; })()`);

  await p.until("!document.getElementById('codeScreen').hidden"); await step('enter code');
  await p.ev("location.hash = '483920'; location.reload(); 1"); await wait(800);
  await p.until("!document.getElementById('room').hidden"); await step('your name');
  await p.ev("(() => { const i = document.getElementById('roomName'); i.value = 'Maya'; i.dispatchEvent(new Event('input')); document.getElementById('roomShare').click(); })()");
  await wait(900); await step('waiting');
  desk.knock = 'allowed';
  await p.until("!!(window.__chan.control && __chan.control.readyState === 'open')", 12); await caps(); await wait(800);
  await step('let in one screen');
  await click('chatBtn'); await step('chat open one screen');
  await push({ type: 'chat', id: 'h1', text: 'Two minutes left', from: { name: 'Priya', role: 'moderator' } }); await step('message one screen');
  await click('chatBtn');
  await caps({ big: { want: true, ask: 1 } }); await step('audience screen asked, one screen');
  await wait(6500); await step('audience screen asked, one screen, after a while');
  await p.ev("__two = true; window.screen.dispatchEvent && window.screen.dispatchEvent(new Event('change')); 1"); await wait(1500); await step('second screen plugged in');
  await click('bigBtn'); await wait(1200); await step('after the press');
  await caps({ big: { want: false } }); await step('two screens, not asked');
  await click('stepBtn'); await step('stopped');
  await click('stepBtn'); await wait(1500); await caps(); await step('shared again');
  desk.signals.push({ seq: ++desk.seq, type: 'bye', data: { reason: 'removed' } });
  walk.sse('signal', desk.signals[desk.signals.length - 1]); await wait(1500); await step('removed by the host');
  desk.over = true; await wait(11000); await step('room over');
  await p.close();
  // the host says no; then, in another tab, the room ends while they are live
  for (const ending of ['turned away', 'room over while live']) {
    Object.assign(desk, { knock: 'pending', over: false, host: 'live', signals: [], seq: 0 });
    const q = await walk.open('present', '/present/#483920', { w, h, init: init(platform) });
    const was = p; p = q;
    await p.until("!document.getElementById('room').hidden");
    await p.ev("(() => { const i = document.getElementById('roomName'); i.value = 'Maya'; i.dispatchEvent(new Event('input')); document.getElementById('roomShare').click(); })()");
    await wait(900);
    if (ending === 'turned away') desk.knock = 'declined';
    else { desk.knock = 'allowed'; await p.until("!!(window.__chan.control && __chan.control.readyState === 'open')", 12); await caps(); await wait(800); desk.over = true; walk.sse('room', { host: 'live', ended: true, recording: 'off' }); }
    await wait(2800); await step(ending);
    await q.close();
  }
  fs.writeFileSync(path.join(OUT, `words-${tag}.txt`), said.join('\n\n') + '\n');
}

// Safari, and a phone
async function other(walk, name, ua, w, h, mobile) {
  Object.assign(desk, { knock: 'pending', over: false, host: 'live', signals: [], seq: 0 });
  const said = [];
  const p = await walk.open('present', '/present/#483920', { w, h, mobile, init: `(() => { const d = (o, k, v) => Object.defineProperty(o, k, { configurable: true, get: () => v }); d(navigator, 'userAgent', ${JSON.stringify(ua)}); d(navigator, 'userAgentData', undefined); delete window.getScreenDetails; delete Window.prototype.getScreenDetails; delete window.MediaStreamTrackGenerator; })();` });
  await wait(2000);
  const r = await p.ev(READ);
  said.push(`## ${name}\n  ${r.words.join('\n  ')}\n  PRESS: ${r.press.join(' | ')}`);
  await p.shot(path.join(OUT, `${name}.png`));
  await p.close();
  fs.writeFileSync(path.join(OUT, `words-${name}.txt`), said.join('\n') + '\n');
}

(async () => {
  fs.mkdirSync(OUT, { recursive: true });
  const walk = await start(api);
  try {
    const platforms = process.argv[2] ? [process.argv[2]] : ['mac', 'windows', 'linux'];
    const sizes = process.argv[3] ? [process.argv[3].split('x').map(Number)] : [[1280, 720], [1440, 900]];
    for (const pl of platforms) for (const [w, h] of sizes) await run(walk, pl, w, h);
    if (!process.argv[2]) {
      await other(walk, 'safari', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15', 1280, 720, false);
      await other(walk, 'firefox', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:140.0) Gecko/20100101 Firefox/140.0', 1280, 720, false);
      await other(walk, 'phone', 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1', 390, 844, true);
    }
    if (walk.errors.length) console.log('page errors:\n' + walk.errors.join('\n'));
  } finally { await walk.stop(); }
})();
