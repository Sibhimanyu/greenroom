'use strict';
// ROOMS_FRONT=1 in headless Chrome against the real service: the front page, the codes, and every way a sign-in comes back,
// at phone and laptop size. The Catalyst form is stood in for by one button (it cannot load off the web). Not part of the
// server tests:   node server/questions/test/walk/rooms-front-walk.js   (WALK_SHOTS=<folder> keeps pictures)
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
let checked = 0, browser;

// The stand-in for Catalyst: its button signs ada in and goes back where Catalyst would, or with the query dropped.
const FORM = (drop) => `;(() => { let S; Object.defineProperty(window, 'GreenroomSignin', { configurable: true, get: () => S, set: (v) => { S = v;
  v.loadSdk = async () => ({ auth: { signIn: (id, config) => { const b = document.createElement('button'); b.type = 'button'; b.className = 'quiet'; b.id = 'zoho'; b.textContent = 'Continue with Zoho';
    b.onclick = () => { document.cookie = 'who=ada; path=/'; location.href = ${drop ? "'/app/index.html'" : 'config.service_url'}; };
    document.getElementById(id).append(b); } } }); } }); })();`;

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
    h.app.handler(req, res);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const at = 'http://127.0.0.1:' + server.address().port;
  h.app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '', PUBLIC_ORIGIN: at, ROOMS_FRONT: '1' } });
  return { at, stop: () => { h.app.stop(); server.closeAllConnections(); server.close(); } };
}

async function walk(s, tag, size) {
  const open = (name, url, { signed = false, drop = false } = {}) => browser.open(name + ' ' + tag, s.at + url,
    Object.assign({ init: (signed ? ";document.cookie = 'who=ada; path=/';" : '') + FORM(drop) }, size));
  const need = async (p, code, what) => {
    checked += 1;
    if (await p.until(code, 10)) return true;
    failures.push(p.name + ': ' + what + '\n    at ' + await p.ev('location.pathname + location.search + location.hash') + ' ' + JSON.stringify(String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 250)));
    return false;
  };
  const at = (where) => `location.pathname + location.search + location.hash === ${JSON.stringify(where)}`;
  const says = (re) => `${re}.test(document.body.innerText)`;
  const press = (p, q, what) => need(p, `(() => { const e = document.querySelector(${JSON.stringify(q)}); if (!e) return false; e.click(); return true; })()`, what);
  const snap = async (p, name) => { if (shots) { await wait(600); await p.shot(path.join(shots, name + '-' + tag + '.png')); } };
  const zoho = async (p) => { await need(p, `!!document.querySelector('#zoho')`, 'the form'); await press(p, '#zoho', 'sign in'); };

  // The front page: the code, and Sign in, which ends on Your rooms.
  let p = await open('front', '/');
  await need(p, says('/Join a room/'), 'the code');
  await need(p, `document.querySelectorAll('#hboxes input').length === 6 && document.querySelector('#roomsLink').textContent === 'Sign in'`, 'six boxes and Sign in');
  await need(p, `![...document.querySelectorAll('a')].some((a) => /\\/app\\/(sessions|scheduled|planned|$)/.test(a.getAttribute('href')))`, 'no way into the old app');
  await snap(p, 'front-out');
  await press(p, '#roomsLink', 'Sign in');
  await need(p, at('/app/signin/?next=%2Frooms%2F'), 'the sign-in page');
  await need(p, `!!document.querySelector('#zoho')`, 'the form');
  await snap(p, 'signin');
  await zoho(p);
  await need(p, at('/rooms/'), 'ends on Your rooms');
  await need(p, says('/Your rooms/'), 'Your rooms');
  await p.close();
  p = await open('front signed in', '/', { signed: true });
  await need(p, `document.querySelector('#roomsLink').textContent === 'Your rooms' && document.querySelector('#roomsLink').getAttribute('href') === '/rooms/'`, 'Your rooms in the corner');
  await snap(p, 'front-in');
  // A code still opens what it is for, drawn into this page.
  await p.ev(`(() => { window.GreenroomApi.find = async () => ({ status: 200, origin: '', body: { kind: 'audience' } }); const b = document.querySelector('#hboxes input'); b.value = '483920'; b.dispatchEvent(new Event('input')); return true; })()`);
  await need(p, `location.pathname === '/ask/'`, 'an audience code opens Ask');
  await p.close();

  // Signing in from the setup page comes back to it, also when Catalyst drops the query.
  for (const drop of [false, true]) {
    p = await open('setup' + (drop ? ' dropped' : ''), '/rooms/setup/#new', { drop });
    await zoho(p);
    await need(p, at('/rooms/setup/#new'), 'back on the setup page');
    await need(p, says('/New room/'), 'New room');
    await p.close();
  }
  // An everyday link to one recording is kept.
  for (const drop of [false, true]) {
    p = await open('everyday link' + (drop ? ' dropped' : ''), '/app/session/?id=7', { drop });
    await need(p, `location.pathname === '/app/signin/'`, 'asked to sign in');
    await zoho(p);
    await need(p, at('/app/session/?id=7'), 'back on the recording');
    await p.close();
  }
  // A sent recording's emailed link shows the Rooms page, and signing in comes back to it (it is nobody's here: not found).
  for (const drop of [false, true]) {
    p = await open('sent link' + (drop ? ' dropped' : ''), '/app/session/?id=7&room=1', { drop });
    await need(p, `location.pathname === '/app/signin/'`, 'asked to sign in');
    await zoho(p);
    await need(p, at('/app/session/?id=7&room=1'), 'back on the emailed address');
    await need(p, says('/That recording isn\\u2019t here/'), 'the Rooms recording page');
    await p.close();
  }
  // With nowhere to go.
  for (const address of ['/app/signin/', '/app/', '/app/index.html']) {
    p = await open('nowhere ' + address, address, { signed: address !== '/app/signin/' });
    if (address === '/app/signin/') await zoho(p);
    await need(p, at('/rooms/'), address + ' ends on Your rooms');
    await p.close();
  }
  p = await open('bare app signed out', '/app/');
  await need(p, at('/rooms/'), 'signed out, on Your rooms');
  await need(p, says('/Sign in/'), 'which asks');
  await p.close();

  // The older signed-in pages are sent to their Rooms page; one recording still opens in the older player.
  for (const [from, to, re, name] of [['/app/sessions/', '/rooms/#recordings', '/Recordings/', 'recordings'], ['/app/shared/', '/rooms/#recordings', '/Recordings/', ''],
    ['/app/scheduled/', '/rooms/', '/Join a room/', ''], ['/app/planned/', '/rooms/', '/Join a room/', ''], ['/app/account/#connections', '/rooms/account/#connections', '/Your account[\\s\\S]*Signed-in Macs[\\s\\S]*Connections/', 'account'],
    ['/app/deleted/', '/rooms/deleted/', '/Recently deleted/', 'deleted']]) {
    p = await open('sent on ' + from, from, { signed: true });
    await need(p, at(to), from + ' goes to ' + to);
    await need(p, says(re), 'and shows it');
    await need(p, 'document.documentElement.scrollWidth <= innerWidth', 'no sideways scroll');
    if (name) await snap(p, 'sent-' + name);
    await p.close();
  }

  // A Mac links: signed out, sign in, back, press.
  const made = await (await fetch(s.at + '/api/account/link', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ name: 'Ada’s Mac' }) })).json();
  p = await open('link a Mac', '/app/link?d=' + made.deviceCode);
  await zoho(p);
  await need(p, says('/Link “Ada’s Mac” to your account\\?/'), 'asked to link');
  await snap(p, 'link');
  await press(p, '#link', 'Link this Mac');
  await need(p, says('/This Mac is signed in now/'), 'linked');
  await p.close();
}

(async () => {
  if (shots) fs.mkdirSync(shots, { recursive: true });
  browser = await start(() => null);
  const s = await service();
  try {
    await walk(s, 'laptop', { w: 1280, h: 800 });
    await walk(s, 'phone', { w: 390, h: 844, mobile: true });
  } finally { s.stop(); await browser.stop(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(checked + ' checks, ' + failures.length + ' failed');
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
