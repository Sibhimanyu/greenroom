'use strict';
// Day 29, where a private line goes, in headless Chrome: the REAL service (fake Data Store), the real pages, a made-up Mac.
// A picked Moderator's page says whether it is on screen; a line that also went by the call is there once when they come back,
// marked "Sent in Zoom", with no alert; a line sent while they look alerts as before and has no mark.
//   node -r <a zcatalyst stub> server/questions/test/walk/rooms-line-walk.js     (WALK_SHOTS=<folder> keeps d29-line-*.png)
const http = require('node:http'), path = require('node:path');
const { start, wait } = require('./chrome');
const { makeFakeDatastore } = require('../fake-datastore');
const { makeTables } = require('../../appsail/tables');
const { makeStore } = require('../../appsail/store');
const { makeApp } = require('../../appsail/server-app');
const { makeAuth } = require('../../appsail/auth');
const { serveStatic } = require('../../appsail/static');

const SITE = path.join(__dirname, '../../../short-link/site');
const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const IDS = { 'ada@example.com': ['1001', 'Ada'], 'asha@example.com': ['2001', 'Asha Rao'], 'bo@example.com': ['2002', 'Bo Lin'], 'cy@example.com': ['2003', 'Cy Park'], 'di@example.com': ['2004', 'Di Moss'], 'eli@example.com': ['2005', 'Eli Fox'] };
const SIGNIN = `(() => { Object.defineProperty(window, 'GreenroomSignin', { configurable: true, set(v) {
  v.loadSdk = async () => ({ auth: { signIn(id) { document.getElementById(id).textContent = '(the Zoho sign-in form)'; } } });
  Object.defineProperty(window, 'GreenroomSignin', { value: v, writable: true }); } }); })();`;
const as = (email) => SIGNIN + `document.cookie = 'who=${email}; path=/';`;
const failures = [];
let checked = 0;
const is = (ok, what) => { checked += 1; if (!ok) failures.push(what); };
// Another tab in front, or the phone locked: what the page's browser tells it.
const HIDE = `(() => { window.__hidden = false; Object.defineProperty(document, 'hidden', { configurable: true, get: () => window.__hidden });
  Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => (window.__hidden ? 'hidden' : 'visible') }); })();`;
const look = (page, hidden) => page.ev(`window.__hidden = ${hidden}; document.dispatchEvent(new Event('visibilitychange')); true`);

(async () => {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  let app;
  const lookup = async (req) => {
    const e = req.headers['x-test-user'] || decodeURIComponent((/(?:^|; )who=([^;]+)/.exec(req.headers.cookie || '') || [])[1] || '');
    return IDS[e] ? { user_id: IDS[e][0], email_id: e, first_name: IDS[e][1] } : null;
  };
  const auth = makeAuth({ lookup, libFor: (req) => app.libFor(req) });
  app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '' }, roomsOptions: { holdMs: 50, stepMs: 20 } });
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    if (url.pathname.startsWith('/api/')) return app.handler(req, res);
    return serveStatic(req, res, url, SITE);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port;
  const call = async (method, p, { headers = {}, body } = {}) => {
    const r = await fetch(base + p, { method, headers: { 'content-type': 'application/json', ...headers }, body: body && JSON.stringify(body) });
    const j = await r.json().catch(() => ({}));
    if (r.status >= 300) throw new Error(method + ' ' + p + ' ' + r.status + ' ' + JSON.stringify(j));
    return j;
  };

  // ---- the made-up Mac
  const dc = (await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).deviceCode;
  await call('POST', `/api/account/link/${dc}/approve`, { headers: { 'x-test-user': 'ada@example.com', 'x-greenroom': '1' }, body: {} });
  const mac = { authorization: 'Bearer ' + (await call('GET', `/api/account/link/${dc}`)).token, 'x-greenroom-version': '9.0.0' };
  const room = 'walk-opening-000000001';
  let seq = 0, session = '', code = '', host = null, madeCode = '';
  const here = () => call('POST', '/api/rooms/here', { headers: mac, body: { room, seq: ++seq, name: 'Design weekly', since: Date.now(), recording: 'off', recordingMs: 0, people: 3, session } });
  await here();
  const helpers = (o) => call('POST', '/api/rooms/helpers', { headers: mac, body: { room, ...o } });
  const connect = async () => {
    const made = await call('POST', '/api/questions/session', { body: { title: 'Design weekly', teamCode: true } });
    host = { ...mac, 'x-host-key': made.hostKey };
    session = String((await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, title: 'Design weekly', started: Date.now() - 1000 } })).id);
    code = made.teamCode; madeCode = made.code;
    await call('POST', `/api/cohost/${code}/open`, { headers: host, body: {} });
    await call('POST', `/api/cohost/${code}/state`, { headers: host, body: { rev: 1, state: { room: true, sessionName: 'Design weekly', recording: false, paused: false, cameras: [], microphones: [], presenter: {}, slideCards: [], questions: [{ id: '1', text: 'A made-up question?', name: 'Maya', votes: 1, status: 'new', created: '1' }] } } });
    await here();
  };
  const answer = async (email, role) => {
    const a = (await helpers()).asks.find((x) => x.email === email);
    if (!a) throw new Error(email + ' is not at the door');
    await helpers({ answer: { person: a.person, ask: a.ask, role } });
  };
  const helperCode = (await helpers()).code;
  const beat = setInterval(() => { here().catch(() => {}); if (host) call('POST', `/api/cohost/${code}/levels`, { headers: host, body: { levels: {} } }).catch(() => {}); }, 5000);

  const browser = await start(() => null);
  const seats = () => call('GET', `/api/cohost/${code}/cohosts`, { headers: host }).then((r) => r.cohosts);
  const inView = async (want) => { for (let i = 0; i < 100; i++) { const c = (await seats())[0]; if (c && c.inView === want) return true; await wait(100); } return false; };
  const say = (cid, to, text, more) => call('POST', `/api/cohost/${code}/message`, { headers: host, body: { cid, to, text, ...more } });
  try {
    await connect();
    const link = '/rooms/helper/#in=' + (await helpers({ pick: { ref: 'p-1', name: 'Suresh', role: 'moderator' } })).picked.link.split('#in=')[1];
    for (const [tag, size] of [['laptop', { w: 1440, h: 860 }], ['phone', { w: 390, h: 844, mobile: true }]]) {
      if (tag === 'phone') { await helpers({ unpick: 'p-1' }); }
      const at = tag === 'phone' ? '/rooms/helper/#in=' + (await helpers({ pick: { ref: 'p-2', name: 'Suresh', role: 'moderator' } })).picked.link.split('#in=')[1] : link;
      const page = await browser.open('picked ' + tag, base + at, { ...size, init: SIGNIN + HIDE });
      is(await page.until(`[...document.querySelectorAll('button')].some((b) => b.textContent === 'Join as Moderator')`, 12), tag + ': no Join press');
      await page.ev(`[...document.querySelectorAll('button')].find((b) => b.textContent === 'Join as Moderator').click(); true`);
      is(await inView(true), tag + ': the page did not say it is on screen');
      const id = (await seats())[0].id;
      await say(tag + '-seen-01', id, 'Can you take the questions?');
      is(await page.until(`/Ada, to you: Can you take the questions\\?|Host, to you: Can you take/.test(document.body.innerText) || /to you: Can you take/.test(document.body.textContent)`, 12), tag + ': a line sent while they look says so');
      await look(page, true);
      is(await inView(false), tag + ': hidden was not said');
      await wait(8500);   // the first line's own notice goes
      await say(tag + '-zoom-01', id, 'Two hands are up at the back', { inZoom: true });
      await wait(800);
      await look(page, false);
      is(await inView(true), tag + ': back on screen was not said');
      is(!/to you: Two hands/.test(await page.ev('document.body.textContent')), tag + ': a second alert for a line already read in the call');
      // Chat, opened as a person would.
      await page.ev(`(document.querySelector('[data-key="tab:chat"]') || { click() {} }).click(); true`);
      await wait(300);
      await page.ev(`const c = [...document.querySelectorAll('.chips button')].find((b) => /Ada|Host/.test(b.textContent)); c && c.click(); true`);
      is(await page.until(`[...document.querySelectorAll('.line')].some((l) => /Two hands are up/.test(l.innerText))`, 8), tag + ': the line is not in the conversation');
      const lines = JSON.parse(await page.ev(`JSON.stringify([...document.querySelectorAll('.line')].filter((l) => l.offsetParent).map((l) => l.innerText))`));
      is(lines.filter((l) => /Two hands are up/.test(l)).length === 1, tag + ': there once, got ' + JSON.stringify(lines));
      is(lines.some((l) => /Two hands are up/.test(l) && /Sent in Zoom/.test(l)), tag + ': no mark ' + JSON.stringify(lines));
      is(!lines.some((l) => /Can you take/.test(l) && /Sent in Zoom/.test(l)), tag + ': a mark on a line that did not go that way');
      if (shots) await page.shot(path.join(shots, `d29-line-${tag}.png`));
      await page.close();
    }
  } catch (e) { failures.push(String(e && e.stack || e)); }
  clearInterval(beat);
  is(browser.errors.length === 0, 'page errors: ' + browser.errors.join(' | '));
  await browser.stop();
  app.stop(); server.closeAllConnections(); server.close();
  console.log(failures.length ? 'FAILED\n' + failures.join('\n') : `ok, ${checked} checks`);
  process.exit(failures.length ? 1 : 0);
})();
