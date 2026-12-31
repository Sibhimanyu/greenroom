'use strict';
// Day 29: the questions page on a phone and a laptop, and one reaction at a time, in headless Chrome against a made-up
// service. WALK_SHOTS=<folder> keeps pictures. Needs Chrome, so not part of `npm test`:
//   node server/questions/test/walk/ask-walk.js
const path = require('node:path'), fs = require('node:fs');
const { start, wait } = require('./chrome');

const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
if (shots) fs.mkdirSync(shots, { recursive: true });
const SIZES = [['390', 390, 844, 300], ['360', 360, 640, 300], ['320', 320, 568, 300], ['side', 844, 390, 170], ['laptop', 1440, 900, 0]];
const EMOJI = ['\u{1F44F}', '\u{1F44D}', '\u2764\uFE0F', '\u{1F602}', '\u{1F389}'];
const failures = [], taps = [];
let checked = 0, browser, S = {}, asked = [];
const check = (name, ok, what) => { checked += 1; if (!ok) failures.push(name + ': ' + what); };
const session = () => ({ title: 'Design weekly with the whole product team', open: S.open !== false, anytime: true, ...(S.off ? { questionsOff: true } : {}), v: 1, everyoneSees: !!S.all,
  room: { host: S.host || 'live', ended: false, recording: 'on', takes: 1, takeNo: 1 }, reactions: { enabled: S.react !== false, emoji: EMOJI }, questions: asked.slice() });
function api(method, p, query, body) {
  if (/^\/api\/questions\/session\/482913(\/public)?$/.test(p) && method === 'GET') return [200, session()];
  if (p === '/api/questions/482913/react') { taps.push(body.emoji); return S.answer || [200, { ok: true }]; }
  if (p === '/api/questions/session/482913/question') { const id = String(asked.length + 1); asked.unshift({ id, text: body.text, name: body.name || '', status: 'new', votes: 0, created: new Date().toISOString(), mine: true }); return [201, { id }]; }
  return [404, { error: 'not found' }];
}
// An iPhone's keyboard covers the page without shrinking it: only the part seen gets shorter. `__keys(px)` does that.
const KEYS = `;(() => { let kb = 0; const real = window.visualViewport; const on = new Map();
  const v = { get width() { return real.width; }, get height() { return window.innerHeight - kb; }, get offsetTop() { return 0; }, get offsetLeft() { return 0; }, get scale() { return 1; },
    addEventListener(n, f) { if (!on.has(n)) on.set(n, new Set()); on.get(n).add(f); real.addEventListener(n, f); }, removeEventListener(n, f) { on.get(n) && on.get(n).delete(f); real.removeEventListener(n, f); } };
  Object.defineProperty(window, 'visualViewport', { configurable: true, get: () => v });
  window.__keys = (px) => { kb = px; (on.get('resize') || []).forEach((f) => f()); }; })();`;

async function open(name, [tag, w, h], init = '') {
  taps.length = 0;
  const p = await browser.open(name + ' ' + tag, '/ask/#482913', { w, h, mobile: tag !== 'laptop', scheme: 'light', after: KEYS + init });
  p.tag = name + ' ' + tag;
  check(p.tag, await p.until(`document.getElementById('room') && !document.getElementById('room').hidden && !!document.querySelector('#app style, link[href*="ask.css"]')`), 'the page comes up');
  await wait(500);
  return p;
}
const shot = async (p, name) => { if (shots) await p.shot(path.join(shots, name + '.png')); };
const now = async (p, name) => { if (shots) fs.writeFileSync(path.join(shots, name + '.png'), Buffer.from((await p.c('Page.captureScreenshot', {})).result.data, 'base64')); };
const press = (i) => `(() => { document.querySelectorAll('#react-row .rbtn')[${i}].click(); return true; })()`;
// What is wrong with the layout, '' when nothing is.
const LAYOUT = `(() => {
  const r = (e) => e.getBoundingClientRect(), seen = (e) => e && e.getClientRects().length > 0, $ = (id) => document.getElementById(id);
  if (document.documentElement.scrollWidth > innerWidth) return 'sideways scroll';
  const small = [...document.querySelectorAll('.gj-bar button, #room button')].filter(seen).filter((b) => !b.closest('.seg') && (r(b).width < 44 || r(b).height < 44));
  if (small.length) return 'small: ' + small.map((b) => (b.id || b.className) + ' ' + r(b).width + 'x' + r(b).height);
  // A room (day 30): the name is the title, the ask card under it.
  const box = document.querySelector('.askbox');
  if (seen(box)) {
    if (!seen($('title')) || r($('title')).bottom > r(box).top) return 'no title over the card';
    // A small or lying phone with the lost notice scrolls (the card is never less than itself): Send must be reachable.
    const low = innerHeight <= 600 && seen($('gate'));
    if (!low && r($('send')).bottom > innerHeight) return 'Send off the first screen';
    if (low) { scrollTo(0, 1e5); const under = seen($('react')) ? r($('react')).top : innerHeight, ok = r($('send')).bottom <= under; scrollTo(0, 0); if (!ok) return 'Send cannot be scrolled into view'; }
  }
  if (seen($('react'))) {
    const row = r($('react'));
    if (row.bottom > innerHeight + 1) return 'row off the first screen ' + row.bottom;
    if ((innerWidth < 900 || innerHeight <= 500) && Math.abs(row.bottom - innerHeight) > 1) return 'row not at the bottom ' + row.bottom;
    // A lying phone is too low for both: the page scrolls there.
    if (seen(box) && innerHeight > 500 && !(innerHeight <= 600 && seen($('gate'))) && row.top < r($('send')).bottom) return 'row over Send';
  }
  return ''; })()`;

// "Be the first" only where everybody's questions are seen: with private ones somebody may have asked already.
async function first(size) {
  S = { all: true }; asked = [];
  const p = await open('first', size);
  check(p.tag, await p.ev(`document.getElementById('text').getAttribute('placeholder') === 'Be the first to ask. Type your question for the host'`), 'an empty shared list says be the first');
  await p.close();
}

async function looks(size) {
  S = {}; asked = [];
  const p = await open('asking', size);
  check(p.tag, (await p.ev(LAYOUT)) === '', await p.ev(LAYOUT));
  const wide = size[0] === 'laptop';
  check(p.tag, await p.ev(`document.getElementById('text').getAttribute('placeholder') === 'Type your question for the host' && document.getElementById('name2').value === '' && !!document.getElementById('name2').getClientRects().length && document.querySelector('.count').hidden && document.getElementById('send').classList.contains('blank')`), 'an empty box: its own words, the name field, no count');
  check(p.tag, await p.ev(`${wide ? '' : '!'}/The host sees your question straight away\\./.test(document.body.innerText) && !/Your questions/.test(document.body.innerText) === ${!wide} && document.body.classList.contains('big') === ${!wide}`), 'no questions: a big card on a phone, the empty card on a computer');
  await shot(p, 'asking-' + size[0]);
  // the keyboard: the row goes, the box and Send stay seen, also at six lines
  if (size[3]) {
    await p.ev(`(() => { const t = document.getElementById('text'); t.focus(); t.value = 'One\\ntwo\\nthree\\nfour\\nfive\\nsix\\nseven'; t.dispatchEvent(new Event('input')); window.__keys(${size[3]}); return true; })()`);
    await wait(200);
    check(p.tag, await p.ev(`getComputedStyle(document.getElementById('react')).visibility === 'hidden'`), 'the row goes while the keyboard is up');
    const fits = await p.ev(`(() => { const b = document.getElementById('send').getBoundingClientRect(); return [b.bottom, innerHeight - ${size[3]}]; })()`);
    check(p.tag, fits[0] <= fits[1], 'Send above the keyboard at six lines: ' + fits);
    await p.ev(`(() => { const t = document.getElementById('text'); t.value = 'Will the slides be shared?'; t.dispatchEvent(new Event('input')); return true; })()`);
    const short = await p.ev(`(() => { const b = document.getElementById('send').getBoundingClientRect(); return [b.bottom, innerHeight - ${size[3]}]; })()`);
    check(p.tag, short[0] <= short[1], 'Send above the keyboard: ' + short);
    if (shots) await shot(p, 'keyboard-' + size[0]);
    await p.ev('window.__keys(0), true');
  }
  // sending
  await p.ev(`(() => { const t = document.getElementById('text'); t.value = 'Will the slides be shared?'; t.dispatchEvent(new Event('input')); document.getElementById('send').click(); return true; })()`);
  check(p.tag, await p.until(`/Will the slides be shared\\?/.test(document.getElementById('list').innerText) && document.getElementById('text').value === ''`), 'sent: the box empties and the question is listed');
  check(p.tag, await p.ev(`/Your questions/.test(document.body.innerText) && /Your question(?!s)/.test(document.getElementById('list').innerText) && document.getElementById('ask-msg').textContent === 'Thank you. The host can see it.' && !document.getElementById('ask-msg').classList.contains('sr')`), 'marked as theirs, with the thanks');
  await shot(p, 'asked-' + size[0]);
  await p.ev(`(() => { const t = document.getElementById('text'); t.value = 'x'.repeat(250); t.dispatchEvent(new Event('input')); return true; })()`);
  check(p.tag, await p.ev(`!document.querySelector('.count').hidden && document.getElementById('left').textContent === '30'`), 'the count for the last 40');
  await p.ev(`(() => { const n = document.getElementById('name2'); n.focus(); n.value = 'Mira'; n.dispatchEvent(new Event('input')); n.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter' })); return true; })()`);
  check(p.tag, await p.ev(`localStorage.getItem('gr.name') === 'Mira' && document.activeElement.id !== 'name2' && !!document.getElementById('name2').getClientRects().length`), 'the name is kept, and Enter leaves the field');
  await p.ev(`localStorage.removeItem('gr.name'), true`);
  await p.ev(`document.getElementById('invite').click(), true`);
  await wait(400);
  check(p.tag, await p.ev(`!!document.querySelector('#invite-card [data-heresay-open]').getClientRects().length`), 'App feedback is in the code button\u2019s sheet');
  await shot(p, 'invite-' + size[0]);
  await p.close();
  for (const [name, s] of [['questions-off', { off: true }], ['reactions-off', { react: false }], ['both-off', { off: true, react: false }], ['not-started', { open: false }], ['lost', { host: 'lost' }]]) {
    S = s; asked = [];
    const q = await open(name, size);
    check(q.tag, (await q.ev(LAYOUT)) === '', await q.ev(LAYOUT));
    if (s.off || s.open === false) check(q.tag, await q.ev(`!document.querySelector('.composer').getClientRects().length && !document.getElementById('react').getClientRects().length`), 'only the calm line');
    if (s.react === false && !s.off) check(q.tag, await q.ev(`!document.getElementById('react').getClientRects().length`), 'no row');
    await shot(q, name + '-' + size[0]);
    await q.close();
  }
}

// One flight, looked at from end to end; and the rule of one at a time.
async function flight(size) {
  S = {}; asked = [];
  const p = await open('flight', size);
  await p.ev(press(0));
  const path0 = await p.ev(`(() => {
    const f = document.querySelector('#sky .fly'), a = f.getAnimations()[0], out = [], b = document.querySelector('#react-row .rbtn').getBoundingClientRect();
    a.pause();
    for (let t = 0; t <= 1600; t += 40) { a.currentTime = Math.min(t, 1599); const r = f.getBoundingClientRect(); out.push({ t, o: +getComputedStyle(f).opacity, x: r.left + r.width / 2, y: r.top + r.height / 2, l: r.left, r: r.right, top: r.top, bottom: r.bottom }); }
    a.currentTime = 0; a.play();
    return { out, w: innerWidth, h: innerHeight, from: [b.left + b.width / 2, b.top + b.height / 2] }; })()`);
  const seen = path0.out.filter((x) => x.o > 0.02);
  check(p.tag, seen.every((x) => x.l >= 0 && x.r <= path0.w && x.top >= 0 && x.bottom <= path0.h), 'it leaves the screen: ' + JSON.stringify(seen.find((x) => !(x.l >= 0 && x.r <= path0.w && x.top >= 0 && x.bottom <= path0.h))));
  const first = path0.out[0], last = path0.out[path0.out.length - 1];
  check(p.tag, Math.hypot(first.x - path0.from[0], first.y - path0.from[1]) < 2, 'it starts in the button pressed: ' + JSON.stringify([first, path0.from]));
  check(p.tag, last.y < path0.h / 2 && last.o < 0.05 && path0.out.every((x, i) => !i || x.y <= path0.out[i - 1].y + 0.5), 'it rises past the middle and fades: ' + JSON.stringify(last));
  check(p.tag, await p.ev(`document.querySelector('#react-row .rbtn').classList.contains('away') && !!document.querySelector('#react-row .rbtn .ring') && document.querySelectorAll('#react-row .rbtn.cool').length === 6 && getComputedStyle(document.querySelector('#sky')).pointerEvents === 'none'`), 'the button is empty, ringed, and the whole row rests');
  await p.close();
  if (shots) {
    const q = await open('strip', size);
    await q.ev(`(() => { window.__st = window.setTimeout; window.setTimeout = (f, ms) => ms > 900 ? 0 : window.__st(f, ms); document.querySelectorAll('#react-row .rbtn')[1].click(); document.querySelector('#sky .fly').getAnimations()[0].pause(); document.querySelector('.ring circle').getAnimations()[0].pause(); return true; })()`);
    for (const [i, t] of [30, 533, 1066, 1490].entries()) {
      await q.ev(`(() => { document.querySelector('#sky .fly').getAnimations()[0].currentTime = ${t}; document.querySelector('.ring circle').getAnimations()[0].currentTime = ${t}; return true; })()`);
      await now(q, `flight-${size[0]}-${i}`);
    }
    await q.close();
  }
}

async function rules(size) {
  S = {}; asked = [];
  const p = await open('one at a time', size);
  for (let i = 0; i < 10; i++) { await p.ev(press(i % 6)); await wait(60); }
  await wait(200);
  check(p.tag, taps.join() === EMOJI[0], 'ten quick presses send one: ' + taps.join());
  check(p.tag, await p.ev(`document.getElementById('react-sheet').hidden && document.querySelectorAll('#sky .fly').length === 1 && document.getElementById('react-msg').textContent === 'Sent' && document.getElementById('react-msg').classList.contains('sr')`), 'one flight, the + shut, "Sent" spoken only');
  check(p.tag, await p.until(`!document.querySelector('#react-row .rbtn.cool') && !document.querySelector('#sky .fly') && !document.querySelector('.ring') && !document.querySelector('.rbtn.away')`, 3), 'ready again');
  await p.ev(press(2)); await wait(300);
  check(p.tag, taps.length === 2, 'and the next one goes');
  // too soon for the service: rest, no words
  await p.until(`!document.querySelector('#react-row .rbtn.cool')`, 3);
  S = { answer: [429, { error: 'Slow down a little.', retryMs: 1300 }] };
  await p.ev(press(1)); await wait(500);
  check(p.tag, await p.ev(`document.getElementById('react-msg').textContent === '' && !!document.querySelector('.rbtn.cool')`), 'a refusal is rest, not an error');
  await p.until(`!document.querySelector('#react-row .rbtn.cool')`, 3);
  // the + sheet: the emoji leaves from the +
  S = {};
  await p.ev(press(5));
  await p.ev(`(() => { [...document.querySelectorAll('#react-grid button')].find((b) => b.textContent === '\u{1F680}').click(); return true; })()`);
  check(p.tag, await p.ev(`document.querySelector('#sky .fly').textContent === '\u{1F680}' && document.querySelectorAll('#react-row .rbtn')[5].classList.contains('away')`), 'from the +');
  await p.until(`!document.querySelector('#react-row .rbtn.cool')`, 3);
  // no network
  await p.c('Network.emulateNetworkConditions', { offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await p.ev(press(0)); await wait(330);
  await now(p, 'falling-' + size[0]);
  check(p.tag, await p.until(`!document.querySelector('#sky .fly') && !document.querySelector('.rbtn.cool') && !document.querySelector('.rbtn.away')`, 3), 'it falls back into its button');
  check(p.tag, await p.ev(`document.getElementById('react-msg').textContent === 'Not sent. Check your connection.' && !document.getElementById('react-msg').classList.contains('sr') && document.getElementById('react-msg').getBoundingClientRect().height > 0`), 'and one line says so');
  await shot(p, 'not-sent-' + size[0]);
  await p.close();
  // reduced motion: no flight, the ring and "Sent"
  S = {};
  const q = await browser.open('calm ' + size[0], '/ask/#482913', { w: size[1], h: size[2], mobile: size[0] !== 'laptop', scheme: 'light', after: `;const mm = window.matchMedia.bind(window); window.matchMedia = (s) => /reduced-motion: reduce/.test(s) ? { matches: true } : mm(s);` });
  await q.c('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: 'reduce' }] });
  await q.until(`document.querySelectorAll('#react-row .rbtn').length === 6`); await wait(500);
  await q.ev(press(0)); await wait(700);
  check(q.name, await q.ev(`!document.querySelector('#sky .fly') && !document.querySelector('.rbtn.away') && !!document.querySelector('.ring') && document.getElementById('react-msg').textContent === 'Sent' && !document.getElementById('react-msg').classList.contains('sr') && parseFloat(getComputedStyle(document.querySelector('.ring circle')).strokeDashoffset) < 90`), 'no flight, a filling ring and "Sent"');
  await shot(q, 'reduced-' + size[0]);
  await q.close();
}

(async () => {
  browser = await start(api);
  try {
    const only = process.env.WALK_ONLY ? process.env.WALK_ONLY.split(',') : null;
    for (const size of SIZES) {
      if (only && !only.includes(size[0])) continue;
      await looks(size); if (size[0] === '390') await first(size);
      await flight(size);
      if (size[0] === '390' || size[0] === '320' || size[0] === 'laptop') await rules(size);
    }
  } finally { await browser.stop(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(checked + ' checks, ' + failures.length + ' failed');
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
