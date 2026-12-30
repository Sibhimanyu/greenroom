'use strict';
// The loading mark and page shapes in headless Chrome against the real service, made slow on purpose: a quick answer never
// shows them, no answer waits for them, and the real page lands where the shapes were, at 1440 and 390. Not part of the
// server tests:   node server/questions/test/walk/loading-walk.js   (WALK_SHOTS=<folder> keeps pictures)
const fs = require('node:fs'), path = require('node:path'), http = require('node:http');
const { makeFakeDatastore } = require('../fake-datastore');
const { makeTables } = require('../../appsail/tables');
const { makeStore } = require('../../appsail/store');
const { makeApp } = require('../../appsail/server-app');
const { makeAuth } = require('../../appsail/auth');
const { serveStatic } = require('../../appsail/static');
const { start, wait } = require('./chrome');

const SITE = path.join(__dirname, '../../../short-link/site');
const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const failures = [];
let checked = 0, browser, delay = 0;
const check = (ok, what) => { checked += 1; if (!ok) failures.push(what); };

async function service() {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = {};
  const lookup = async (req) => (req.headers['x-test-user'] === 'ada' ? { user_id: '1001', email_id: 'ada@example.com', first_name: 'Ada' } : null);
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req) });
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    if (!url.pathname.startsWith('/api/')) return serveStatic(req, res, url, SITE, { roomsFront: true });
    if (/(?:^|; )who=ada/.test(req.headers.cookie || '')) req.headers['x-test-user'] = 'ada';
    setTimeout(() => h.app.handler(req, res), delay);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const at = 'http://127.0.0.1:' + server.address().port;
  h.app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '', PUBLIC_ORIGIN: at, ROOMS_FRONT: '1' } });
  return { at, stop: () => { h.app.stop(); server.closeAllConnections(); server.close(); } };
}

// Notes, frame by frame, whether the mark or the shapes were ever to be seen, and when the page itself arrived.
const WATCH = `;document.cookie = 'who=ada; path=/';(() => { window.__seen = 0; const look = () => { const e = document.querySelector('.grload, .ghosts'); if (e && +getComputedStyle(e).opacity > 0.02) window.__seen++; requestAnimationFrame(look); }; requestAnimationFrame(look); })();`;
const BOXES = (parts) => `(() => { const o = {}; for (const [k, q] of ${JSON.stringify(parts)}) { const e = document.querySelector(q); if (e) { const r = e.getBoundingClientRect(); o[k] = [r.left, r.top + scrollY, r.width, r.height].map(Math.round); } } return o; })()`;

async function walk(s, tag, size) {
  const open = (name, url, extra) => browser.open(name + ' ' + tag, s.at + url, Object.assign({ init: WATCH }, size, extra));
  const snap = async (p, name) => { if (shots) await p.shot(path.join(shots, name + '-' + tag + '.png')); };
  const need = async (p, code, what) => { const ok = await p.until(code, 15); check(ok, p.name + ': ' + what + ' ' + JSON.stringify(String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 160))); return ok; };
  const home = `!!document.querySelector('.hero') && !document.querySelector('.ghosts')`;
  const setup = `!!document.querySelector('#roomname')`;

  delay = 0;
  let p = await open('quick', '/rooms/');
  await need(p, home, 'the page');
  await wait(600);
  check(await p.ev('window.__seen') === 0, p.name + ': a quick answer showed the loading');
  check(await p.ev(`performance.now() < 3000 && !document.querySelector('.grload')`), p.name + ': left behind');
  // A room to look at.
  await p.ev(`fetch('/api/rooms/cards', { method: 'POST', headers: { 'X-Greenroom': '1' }, body: JSON.stringify({ room: '00000000-0000-4000-8000-000000000001', base: 0, name: 'Design weekly', set: {} }) }).then((r) => r.status)`);
  await p.close();

  // First open, slow: the mark, then the page with the mark fading off it.
  delay = 2500;
  p = await open('first', '/rooms/');
  await need(p, `!!document.querySelector('.grload svg')`, 'the mark');
  await wait(1900);
  check(await p.ev('window.__seen > 0'), p.name + ': the mark never showed');
  await snap(p, 'mark');
  delay = 0;
  await need(p, home, 'the page after the mark');
  await need(p, `!document.querySelector('.grload')`, 'the mark is taken away');

  // Moving inside: shapes where the real things will be.
  for (const [name, go, ready, pairs] of [
    ['home', `location.assign('/rooms/?again')`, home, [['hero', '.gh-hero', '.hero > :first-child'], ['join', '.gh-join', '.hero > .join'], ['heading', '.sec', '.sec'], ['room', '.rooms > *', '.rooms > *']]],
    ['rooms', `location.assign('/rooms/?list#rooms')`, `!!document.querySelector('.rooms > a, .rooms > button, .rooms > div:not(.ghost)') && !document.querySelector('.ghosts')`, [['heading', '.sec', '.sec'], ['room', '.rooms > *', '.rooms > *']]],
    ['setup', `location.assign('/rooms/setup/#00000000-0000-4000-8000-000000000001')`, setup, [['head', '.gh-head', '.page > :first-child'], ['tile', '.gh-tog', '.four > [role=switch]'], ['panel', '.gh-panel', '.panel']]],
  ]) {
    delay = 3000;
    await p.ev(go);
    await need(p, `!!document.querySelector('.ghosts')`, name + ': the shapes');
    await wait(900);
    const ghost = await p.ev(BOXES(pairs.map(([k, g]) => [k, g])));
    await snap(p, 'ghost-' + name);
    delay = 0;
    await need(p, ready, name + ': the page');
    await wait(500);
    const real = await p.ev(BOXES(pairs.map(([k, , r]) => [k, r])));
    await snap(p, 'real-' + name);
    for (const [k] of pairs) {
      const a = ghost && ghost[k], b = real && real[k];
      // Where it starts and how wide it is must agree; a tall panel may still grow downwards.
      const same = a && b && [0, 1, 2].every((i) => Math.abs(a[i] - b[i]) <= 4) && (k === 'panel' || Math.abs(a[3] - b[3]) <= 24);
      check(same, p.name + ': ' + name + ' ' + k + ' jumps ' + JSON.stringify(a) + ' -> ' + JSON.stringify(b));
    }
  }
  await p.close();

  // Over eight seconds: one quiet line.
  delay = 10000;
  p = await open('long', '/rooms/');
  await need(p, `!!document.querySelector('.grload .still')`, 'the line');
  check(await p.ev(`getComputedStyle(document.querySelector('.grload .still')).visibility === 'hidden'`), p.name + ': said too soon');
  await wait(8600);
  check(await p.ev(`getComputedStyle(document.querySelector('.grload .still')).visibility === 'visible'`), p.name + ': never says it is still trying');
  await snap(p, 'still');
  await p.close();

  // The other waits, for pictures and for nothing thrown.
  delay = 5000;
  for (const [name, url] of [['go', '/go/#friday-practice'], ['join', '/join/#t=abc'], ['deleted', '/rooms/deleted/'], ['account', '/rooms/account/'], ['link', '/app/link/?d=' + 'a'.repeat(40)], ['control', '/rooms/control/#s=00000000-0000-4000-8000-000000000001']]) {
    p = await open(name, url);
    await wait(1900);
    check(!(await p.ev(`/Loading…|Looking for|Checking (your|the)|Connecting…/.test(document.body.innerText.replace(/\\s+/g, ' ')) && !document.querySelector('.grload, .ghosts')`)), p.name + ': words with no mark');
    await snap(p, 'wait-' + name);
    await p.close();
  }
  delay = 0;
  p = await open('dark', '/rooms/', { scheme: 'dark' });
  await need(p, home, 'the page');
  delay = 3000;
  await p.ev(`location.assign('/rooms/?again')`);
  await wait(1500);
  await snap(p, 'ghost-home-dark');
  await p.close();
  delay = 4000;
  p = await open('dark mark', '/rooms/', { scheme: 'dark' });
  await wait(2200);
  await snap(p, 'mark-dark');
  await p.close();
  delay = 0;
}

(async () => {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  browser = await start(() => null);
  for (const [tag, size] of [['laptop', { w: 1440, h: 1000 }], ['phone', { w: 390, h: 844, mobile: true }]]) {
    const s = await service();
    await walk(s, tag, size);
    s.stop();
  }
  for (const e of browser.errors) failures.push('thrown ' + e);
  await browser.stop();
  for (const f of failures) console.log('FAILED ' + f);
  console.log(`${checked} checks, ${failures.length} failed`);
  process.exit(failures.length ? 1 : 0);
})();
