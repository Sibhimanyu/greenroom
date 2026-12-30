'use strict';
// The operator page's picture(s) in headless Chrome: the REAL service (fake Data Store), the real page and a made-up Mac
// that sends only what the service says is looked at. One choice, two, the switch, and the audience screen going.
//   node server/questions/test/walk/rooms-pictures-walk.js     (WALK_SHOTS=<folder> keeps d29-picture-*.png)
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
const SIGNIN = `(() => { Object.defineProperty(window, 'GreenroomSignin', { configurable: true, set(v) {
  v.loadSdk = async () => ({ auth: { signIn() {} } });
  Object.defineProperty(window, 'GreenroomSignin', { value: v, writable: true }); } }); })(); document.cookie = 'who=ada@example.com; path=/';`;
const failures = [];
let checked = 0;
const must = (ok, what) => { checked += 1; if (!ok) failures.push(what); };

(async () => {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  let app;
  const lookup = async (req) => {
    const e = req.headers['x-test-user'] || decodeURIComponent((/(?:^|; )who=([^;]+)/.exec(req.headers.cookie || '') || [])[1] || '');
    return e === 'ada@example.com' ? { user_id: '1001', email_id: e, first_name: 'Ada' } : null;
  };
  const auth = makeAuth({ lookup, libFor: (req) => app.libFor(req) });
  app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '' } });
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    if (url.pathname.startsWith('/api/')) return app.handler(req, res);
    return serveStatic(req, res, url, SITE);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const base = 'http://127.0.0.1:' + server.address().port;
  const call = async (method, p, { headers = {}, body, raw } = {}) => {
    const r = await fetch(base + p, { method, headers: { 'content-type': raw ? 'application/octet-stream' : 'application/json', ...headers }, body: raw || (body && JSON.stringify(body)) });
    const j = await r.json().catch(() => ({}));
    if (r.status >= 300 && r.status !== 429) throw new Error(method + ' ' + p + ' ' + r.status + ' ' + JSON.stringify(j));
    return j;
  };

  // ---- the made-up Mac
  const dc = (await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).deviceCode;
  await call('POST', `/api/account/link/${dc}/approve`, { headers: { 'x-test-user': 'ada@example.com', 'x-greenroom': '1' }, body: {} });
  const mac = { authorization: 'Bearer ' + (await call('GET', `/api/account/link/${dc}`)).token, 'x-greenroom-version': '9.0.0' };
  const made = await call('POST', '/api/questions/session', { body: { title: 'Design weekly', teamCode: true } });
  const host = { ...mac, 'x-host-key': made.hostKey }, code = made.teamCode;
  const session = String((await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, title: 'Design weekly', started: Date.now() - 1000 } })).id);
  await call('POST', `/api/cohost/${code}/open`, { headers: host, body: {} });

  const browser = await start(() => null);
  // Two made-up pictures, each saying what it is.
  const painter = await browser.open('painter', base + '/rooms/', { w: 700, h: 400, init: SIGNIN });
  await painter.until('document.readyState === "complete"');
  const paint = async (bg, words, extra) => Buffer.from(await painter.ev(`(() => { const c = document.createElement('canvas'); c.width = 640; c.height = 360; const g = c.getContext('2d');
    g.fillStyle = '${bg}'; g.fillRect(0, 0, 640, 360); g.fillStyle = '#fff'; g.fillRect(40, 90, 400, 220); g.fillStyle = '#16301F'; g.font = '600 30px sans-serif'; g.fillText('${words}', 60, 190); g.fillText('${extra}', 60, 240);
    return c.toDataURL('image/jpeg', .8).split(',')[1]; })()`), 'base64');
  const jpeg = { recording: await paint('#2F6118', 'RECORDING picture', 'recording layout'), audience: await paint('#4A2C6B', 'AUDIENCE SCREEN', 'join card on top') };
  await painter.close();

  let recording = true, audienceUp = false, rev = 0, pictures = [], sent = { recording: 0, audience: 0 };
  const state = async () => {
    const r = await call('POST', `/api/cohost/${code}/state`, { headers: host, body: { rev: ++rev, state: { room: true, sessionName: 'Design weekly', recording, paused: false, previews: audienceUp ? ['recording', 'audience'] : ['recording'], can: ['mic', 'layout'], micOn: true, cameras: [], microphones: [], presenter: {}, slideCards: [], questions: [] } } });
    pictures = r.pictures || pictures;
  };
  await state();
  let stop = false;
  const beat = (async () => {
    while (!stop) {
      const r = await call('GET', `/api/cohost/${code}/cohosts`, { headers: host });
      pictures = r.pictures || [];
      for (const pic of ['recording', 'audience']) {
        if (!pictures.includes(pic) || (pic === 'audience' && !audienceUp)) continue;
        sent[pic] += 1;
        await call('POST', `/api/cohost/${code}/preview` + (pic === 'audience' ? '?pic=audience' : ''), { headers: host, raw: jpeg[pic] });
      }
      await wait(350);
    }
  })();

  const SEEN = `(() => { const i = document.querySelector('.frame img'), pressed = document.querySelector('.pics button[aria-pressed="true"]'), plate = document.querySelector('.shows');
    return { src: i && i.getAttribute('src') || '', loaded: !!(i && i.complete && i.naturalWidth), plate: plate ? plate.textContent : '', pressed: pressed ? pressed.textContent : '',
      buttons: [...document.querySelectorAll('.pics button')].map((b) => { const r = b.getBoundingClientRect(), s = b.firstChild; const f = b.closest('.frame').getBoundingClientRect(); return { text: b.textContent, h: r.height, cut: s.scrollWidth > s.clientWidth + 1 || r.right > f.right + .5 || r.left < f.left - .5 }; }),
      plateCut: plate ? plate.scrollWidth > plate.clientWidth : false, dot: !!document.querySelector('.frame .recdot'), sideways: document.documentElement.scrollWidth > innerWidth }; })()`;

  try {
    for (const [size, tag] of [[{ w: 1280, h: 800 }, 'desktop'], [{ w: 390, h: 844, mobile: true }, 'phone390'], [{ w: 320, h: 640, mobile: true }, 'phone320']]) {
      recording = true; audienceUp = false; await state();
      const p = await browser.open(tag, base + '/rooms/control/#r=' + session, { ...size, init: SIGNIN });
      const see = () => p.ev(SEEN);
      const till = async (test, what) => { for (let i = 0; i < 100; i++) { const s = await see(); if (s && test(s)) return s; await wait(100); } failures.push(tag + ': ' + what + ' ' + JSON.stringify(await see())); return see(); };
      const shot = async (name) => { if (shots) await p.shot(path.join(shots, `d29-picture-${tag}-${name}.png`)); };
      const press = (text) => p.ev(`[...document.querySelectorAll('.pics button')].find((b) => b.textContent === ${JSON.stringify(text)}).click() || true`);
      const clean = (s, what) => { must(!s.sideways, tag + ': sideways scroll ' + what); must(!s.plateCut && s.buttons.every((b) => !b.cut && b.h >= 43.5), tag + ': cut or small ' + what + ' ' + JSON.stringify(s.buttons)); };

      let s = await till((x) => x.loaded && x.plate === 'Recording', 'one choice, recording');
      must(s && !s.buttons.length && s.dot, tag + ': one choice has no switch and a red dot'); clean(s, 'one'); await shot('1-one');
      recording = false; await state();
      s = await till((x) => x.plate === 'Recording preview', 'not recording');
      must(s && !s.dot, tag + ': no dot when not recording'); clean(s, 'preview'); await shot('2-preview');
      must(sent.audience === 0 || tag !== 'desktop', tag + ': the audience picture was sent with nobody able to look');

      audienceUp = true; await state();
      s = await till((x) => x.buttons.length === 2 && x.pressed === 'Recording preview', 'two choices');
      clean(s, 'two, preview'); await shot('3-two-preview');
      recording = true; await state();
      s = await till((x) => x.pressed === 'Recording' && x.dot, 'two choices, recording');
      clean(s, 'two, recording'); await shot('4-two-recording');
      const before = sent.audience;
      await wait(900);
      must(sent.audience === before, tag + ': the audience picture was sent while nobody looked');
      await press('Audience screen');
      // Never one picture under the other's name, at any moment of the change.
      for (let i = 0; i < 25; i++) { const x = await see(); if (x && x.pressed) must((x.pressed === 'Audience screen') === x.src.includes('pic=audience'), tag + ': a picture under the wrong name ' + JSON.stringify(x)); await wait(30); }
      s = await till((x) => x.loaded && x.pressed === 'Audience screen' && x.src.includes('pic=audience'), 'the audience picture');
      clean(s, 'audience'); await shot('5-two-audience');
      await wait(700);
      const rec = sent.recording; await wait(900);
      must(sent.recording === rec, tag + ': the recording picture was still sent while nobody looked');
      audienceUp = false; await state();
      s = await till((x) => x.loaded && !x.buttons.length && x.plate === 'Recording' && !x.src.includes('pic=audience'), 'falls back by itself');
      await shot('6-fell-back');
      audienceUp = true; await state();
      s = await till((x) => x.buttons.length === 2 && x.pressed === 'Recording', 'back on the recording when the screen returns');
      await p.close();
      await wait(300);
    }
    // An older Mac: none of the new fields, one picture, said to be its own view; and the page draws without an error.
    await call('POST', `/api/cohost/${code}/state`, { headers: host, body: { rev: ++rev, state: { room: true, sessionName: 'Design weekly', recording: false, can: ['mic'], micOn: true, cameras: [], microphones: [], presenter: {}, slideCards: [], questions: [] } } });
    const old = await browser.open('older Mac', base + '/rooms/control/#r=' + session, { w: 390, h: 844, mobile: true, init: SIGNIN });
    must(await old.until(`(document.querySelector('.shows') || {}).textContent === 'Your view on the Mac' && !document.querySelector('.pics')`, 10), 'older Mac: ' + JSON.stringify(await old.ev(SEEN)));
    await wait(1200);
    await old.close();
    must(!browser.errors.length, browser.errors.join('; '));
  } catch (e) { failures.push(String(e && e.stack || e)); }
  stop = true; await beat.catch(() => {});
  await browser.stop(); app.stop(); server.closeAllConnections(); server.close();
  console.log(failures.length ? failures.join('\n') : 'ok', `\n${checked} checks, ${failures.length} failed`);
  process.exit(failures.length ? 1 : 0);
})();
