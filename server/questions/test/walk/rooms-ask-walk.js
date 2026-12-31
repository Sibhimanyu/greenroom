'use strict';
// Day 29, "Add a question" on the control page, in headless Chrome: the REAL service (fake Data Store), the real pages, a
// made-up Mac. An Operator and a Moderator, laptop and phone (390 and 320): the box, the name line, the list, a failure,
// the keyboard, and questions off.
//   node -r <a zcatalyst stub> server/questions/test/walk/rooms-ask-walk.js     (WALK_SHOTS=<folder> keeps pictures)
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
  // What the Mac does: its list read from the service, said again to the page (RoomTeamQuestionRules on the Mac).
  let rev = 0, open = true;
  const publish = async () => {
    const list = (await call('GET', `/api/questions/session/${madeCode}/questions`, { headers: host })).questions;
    const questions = list.map((q) => Object.assign({ id: String(q.id), text: q.text, name: q.name, votes: q.votes, status: q.status, created: q.created },
      q.team ? { added: { id: q.team === 'host' ? 'host' : (q.author || {}).id || '', name: q.team === 'host' ? 'Ada' : (q.author || {}).name || 'a helper', asker: q.name } } : {}));
    await call('POST', `/api/cohost/${code}/state`, { headers: host, body: { rev: ++rev, state: { room: true, sessionName: 'Design weekly', hostName: 'Ada', recording: false, paused: false, cameras: [], microphones: [], presenter: {}, slideCards: [],
      questionsAnytime: true, questionsOff: !open, can: ['questions'], ...(open ? { questionsLink: base + '/ask/#000000' } : {}), questions } } });
    return list;
  };
  const connect = async () => {
    const made = await call('POST', '/api/questions/session', { body: { title: 'Design weekly', teamCode: true } });
    host = { ...mac, 'x-host-key': made.hostKey };
    session = String((await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, title: 'Design weekly', started: Date.now() - 1000 } })).id);
    code = made.teamCode; madeCode = made.code;
    await call('POST', `/api/cohost/${code}/open`, { headers: host, body: {} });
    await call('POST', `/api/questions/session/${madeCode}/open`, { headers: host, body: { anytime: true } });
    await publish();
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
  const beatState = setInterval(() => { if (host) publish().catch(() => {}); }, 700);
  const Q = 'document.querySelector(\'[data-key="ask"]\')';
  const box = () => `(() => { const b = document.querySelector('.askbox'); if (!b) return null; const vis = (n) => !!n && n.getClientRects().length > 0; const who = b.querySelector('.askname'); const r = b.getBoundingClientRect(); const d = document.querySelector('.dock'); const dr = d && d.getClientRects().length ? d.getBoundingClientRect() : null;
    return JSON.stringify({ who: vis(who), left: r.left, right: r.right, bottom: r.bottom, w: innerWidth, h: innerHeight, over: !!dr && r.bottom > dr.top + 1 && r.top < dr.bottom && getComputedStyle(d).position === 'fixed' }); })()`;
  const rows = `[...document.querySelectorAll('.q')].filter((n) => n.offsetParent).map((n) => n.innerText.split(String.fromCharCode(10)).join(' | '))`;
  try {
    await connect();
    const pick = async (n, role) => '/rooms/helper/#in=' + (await helpers({ pick: { ref: 'p-' + n, name: n === 1 ? 'Priya' : n === 2 ? 'Omar' : 'Sam', role } })).picked.link.split('#in=')[1];
    let n = 0;
    for (const [tag, role, size] of [['operator-desktop', 'operator', { w: 1440, h: 860 }], ['operator-phone-390', 'operator', { w: 390, h: 844, mobile: true }], ['operator-phone-320', 'operator', { w: 320, h: 640, mobile: true }], ['moderator-desktop', 'moderator', { w: 1440, h: 860 }], ['moderator-phone-320', 'moderator', { w: 320, h: 640, mobile: true }]]) {
      n += 1;
      const page = await browser.open(tag, base + await pick(n, role), { ...size, init: SIGNIN });
      const join = `Join as ${role === 'operator' ? 'Operator' : 'Moderator'}`;
      is(await page.until(`[...document.querySelectorAll('button')].some((b) => b.textContent === '${join}')`, 12), tag + ': no Join press');
      await page.ev(`[...document.querySelectorAll('button')].find((b) => b.textContent === '${join}').click(); true`);
      await page.until(`!!document.querySelector('[data-key="tab:questions"]')`, 12);
      await page.ev(`const t = document.querySelector('[data-key="tab:questions"]'); if (!${Q} || !${Q}.offsetParent) t.click(); true`);
      is(await page.until(`!!${Q} && ${Q}.offsetParent !== null`, 8), tag + ': no box');
      let at = JSON.parse(await page.ev(box()));
      is(!at.who, tag + ': the name line shows before the box has the keyboard or words');
      await page.ev(`${Q}.focus(); true`);
      at = JSON.parse(await page.ev(box()));
      is(at.who, tag + ': no name line with the keyboard in the box');
      is(at.left >= -1 && at.right <= at.w + 1 && at.bottom <= at.h + 1 && !at.over, tag + ': the box is covered or off screen ' + JSON.stringify(at));
      const words = `Where do the clips go after, ${tag}?`;
      await page.type(words);
      if (size.mobile) await page.ev(`document.querySelector('[data-key="sendask"]').click(); true`);
      else await page.press('Enter', 13);
      is(await page.until(`${Q}.value === ''`, 8), tag + ': the box did not empty');
      is(await page.until(`${rows}.some((t) => t.includes(${JSON.stringify(words)}) && t.includes('Added by you'))`, 8), tag + ': not listed as yours ' + await page.ev(`JSON.stringify(${rows})`));
      // With a name: the name stands as any asker's.
      await page.ev(`${Q}.focus(); true`);
      await page.type('Is each mic kept, ' + tag + '?');
      await page.ev(`document.querySelector('[data-key="askname"]').focus(); true`);
      await page.type('Ravi');
      await page.press('Enter', 13);
      if (!size.mobile) await page.ev(`(document.querySelector('[data-key="sendask"]')).click(); true`);
      is(await page.until(`${rows}.some((t) => t.includes('Is each mic kept, ${tag}?') && t.includes('Ravi'))`, 8), tag + ': the typed name is not on it');
      is((await page.ev(`${rows}.filter((t) => t.includes('Is each mic kept, ${tag}?')).length`)) === 1, tag + ': added more than once');
      // Refused: the words stay, one line says why.
      await page.ev(`window.__real = window.fetch; window.fetch = (u, o) => String(u).includes('/question') ? Promise.reject(new TypeError('offline')) : window.__real(u, o); true`);
      await page.ev(`${Q}.focus(); true`);
      await page.type('This one does not arrive');
      await page.ev(`document.querySelector('[data-key="sendask"]').click(); true`);
      is(await page.until(`!!document.querySelector('.askfail')`, 8), tag + ': no line on failure');
      is((await page.ev(`${Q}.value`)) === 'This one does not arrive', tag + ': the words went');
      if (shots) await page.shot(path.join(shots, `${tag}-not-added.png`));
      await page.ev(`window.fetch = window.__real; true`);
      await page.ev(`document.querySelector('[data-key="sendask"]').click(); true`);
      is(await page.until(`${Q}.value === '' && !document.querySelector('.askfail')`, 8), tag + ': the second try did not clear');
      await page.ev(`${Q}.focus(); true`);
      await page.type('y'.repeat(250));
      is(/30 left/.test(await page.ev(`document.querySelector('.askleft').textContent`)), tag + ': no count near the limit');
      await page.ev(`const f = ${Q}; f.value = 'Will this be shared later?'; f.dispatchEvent(new Event('input', { bubbles: true })); true`);
      if (shots) await page.shot(path.join(shots, `${tag}.png`));
      // A phone with its keyboard up: what is left of the screen is short.
      if (size.mobile) {
        await page.c('Emulation.setDeviceMetricsOverride', { width: size.w, height: 360, deviceScaleFactor: 1, mobile: true });
        await page.ev(`${Q}.blur(); ${Q}.focus(); true`);
        await wait(500);
        at = JSON.parse(await page.ev(box()));
        is(at.who && at.bottom <= at.h + 1 && at.left >= -1 && at.right <= at.w + 1, tag + ': with the keyboard the box is off screen ' + JSON.stringify(at));
        is(await page.ev(`(() => { const l = document.querySelector('[data-key="ask"]').closest('.sheet').querySelector('.pbody'); l.scrollTop = 40; return l.scrollTop > 0 && l.clientHeight > 40; })()`), tag + ': the list does not scroll with the keyboard up');
        if (shots) await page.shot(path.join(shots, `${tag}-keyboard.png`));
      }
      // Questions off: no box, today's words.
      open = false;
      is(await page.until(`!${Q}`, 8), tag + ': a box while questions are off');
      open = true;
      is(await page.until(`!!${Q}`, 8), tag + ': no box once they are on again');
      await page.close();
    }
  } catch (e) { failures.push(String(e && e.stack || e)); }
  clearInterval(beat); clearInterval(beatState);
  is(browser.errors.length === 0, 'page errors: ' + browser.errors.join(' | '));
  await browser.stop();
  app.stop(); server.closeAllConnections(); server.close();
  console.log(failures.length ? 'FAILED\n' + failures.join('\n') : `ok, ${checked} checks`);
  process.exit(failures.length ? 1 : 0);
})();
