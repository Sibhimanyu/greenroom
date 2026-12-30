'use strict';
// Your rooms on the web (/rooms/, /rooms/setup/, /rooms/get/) in headless Chrome: every #demo state at laptop and phone
// size. Fails on a thrown error, a sideways scroll, a control under 44 px or missing words. Not part of the server tests:
// Then one walk against the real service code, on this computer: make a room, change it, share it, add it as someone else.
//   node server/questions/test/walk/rooms-cards-walk.js        (WALK_SHOTS=<folder> keeps whole-page pictures)
const path = require('node:path'), http = require('node:http');
const { makeFakeDatastore } = require('../fake-datastore');
const { makeTables } = require('../../appsail/tables');
const { makeStore } = require('../../appsail/store');
const { makeApp } = require('../../appsail/server-app');
const { makeAuth } = require('../../appsail/auth');
const { serveStatic } = require('../../appsail/static');
const { start, wait } = require('./chrome');

const failures = [];
let checked = 0, browser;
const shots = process.env.WALK_SHOTS ? path.resolve(process.env.WALK_SHOTS) : '';
const LAPTOP = { w: 1280, h: 800 }, PHONE = { w: 390, h: 844, mobile: true };
const SIZES = `(() => { const out = []; if (document.documentElement.scrollWidth > innerWidth) out.push('page is ' + document.documentElement.scrollWidth + ' wide');
  for (let b of document.querySelectorAll('button, a.button, a.pill, a.more, .nav a, input, select')) { if (b.type === 'radio' || b.type === 'checkbox') b = b.closest('label'); const r = b.getBoundingClientRect(); if (!r.width || b.closest('.visually')) continue;
    if (r.height < 43.5 || r.width < 43.5) out.push((b.textContent || b.getAttribute('aria-label') || b.type || b.tagName) + ' is ' + Math.round(r.width) + 'x' + Math.round(r.height));
    if (r.right > innerWidth + 1 || r.left < -1) out.push((b.textContent || b.tagName) + ' runs off the side'); }
  return out.join('; '); })()`;

const PAGES = [
  ['list', '/rooms/#demo=open', '/is open[\\s\\S]*Your rooms[\\s\\S]*Open now[\\s\\S]*Thursday interviews[\\s\\S]*New room/'],
  ['list-none', '/rooms/#demo=empty', '/Your rooms show here once your Mac is signed in[\\s\\S]*/'],
  ['setup', '/rooms/setup/#demo=edit', '/Share this room[\\s\\S]*Participants can join[\\s\\S]*Audience screen[\\s\\S]*Recording[\\s\\S]*Your background[\\s\\S]*Picture[\\s\\S]*Cameras, microphones and screens are picked on your Mac/'],
  ['setup-new', '/rooms/setup/#demo=new', '/New room[\\s\\S]*Teaching[\\s\\S]*Start empty/'],
  ['setup-changed', '/rooms/setup/#demo=edit&press=change', '/Saved/'],
  ['setup-shared', '/rooms/setup/#demo=shared', '/shown only when it is made[\\s\\S]*Make a new link[\\s\\S]*Stop sharing/'],
  ['setup-link', '/rooms/setup/#demo=link', '/get their own copy[\\s\\S]*Copy[\\s\\S]*Stop sharing/'],
  ['setup-stop', '/rooms/setup/#demo=link&sheet=stop', '/Stop sharing this room\\?[\\s\\S]*Stop sharing\\s*Cancel/'],
  ['setup-offline', '/rooms/setup/#demo=offline&press=change', '/Not saved yet\\. Trying again/'],
  ['setup-gone', '/rooms/setup/#demo=gone', '/no longer on the web[\\s\\S]*Your rooms/'],
  ['setup-signedout', '/rooms/setup/#demo=signedout', '/Sign in/'],
  ['get', '/rooms/get/#demo=share', '/Shared by Grace Hopper[\\s\\S]*Add to my rooms/'],
  ['get-added', '/rooms/get/#demo=share&press=add', '/It is in your rooms[\\s\\S]*Open Greenroom[\\s\\S]*Your rooms/'],
  ['get-signin', '/rooms/get/#demo=signedout&press=add', '/Sign in to add it/'],
  ['get-busy', '/rooms/get/#demo=busy&press=add', '/Greenroom is busy/'],
  ['get-stopped', '/rooms/get/#demo=stopped', '/link has stopped working/'],
];

// ---------------------------------------------------------------- the real service (a made-up Data Store), the real pages
const IDS = { ada: '1001', bo: '1003' };
const SITE = path.join(__dirname, '../../../short-link/site');
async function service() {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = {};
  const lookup = async (req) => { const who = req.headers['x-test-user']; return IDS[who] ? { user_id: IDS[who], email_id: who + '@example.com', first_name: who === 'ada' ? 'Ada' : 'Bo' } : null; };
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req) });
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, 'http://x');
    if (!url.pathname.startsWith('/api/')) return serveStatic(req, res, url, SITE);   // the real addresses and headers
    const who = /(?:^|; )who=([a-z]+)/.exec(req.headers.cookie || '');   // the walk's stand-in for the sign-in
    if (who) req.headers['x-test-user'] = who[1];
    h.app.handler(req, res);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const at = 'http://127.0.0.1:' + server.address().port;
  h.app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '', PUBLIC_ORIGIN: at } });
  return { at, stop: () => { h.app.stop(); server.closeAllConnections(); server.close(); } };
}

// A Mac signed in as `who`, linked the way the app links; returns what tells the service a room is open.
async function linkedMac(at, who) {
  const call = async (method, p, headers, body) => (await fetch(at + p, { method, headers: Object.assign({ 'content-type': 'application/json' }, headers), body: body && JSON.stringify(body) })).json();
  const code = (await call('POST', '/api/account/link', {}, { name: 'A Mac' })).deviceCode;
  await call('POST', `/api/account/link/${code}/approve`, { 'x-test-user': who, 'x-greenroom': '1' }, {});
  const token = (await call('GET', `/api/account/link/${code}`, {})).token;
  return (body) => call('POST', '/api/rooms/here', { authorization: 'Bearer ' + token, 'x-greenroom-version': '9.0.0' }, body);
}

async function real() {
  const s = await service();
  const as = (who, url, size = PHONE) => browser.open(who + ' real', s.at + url, Object.assign({ init: `document.cookie = 'who=${who}; path=/';` }, size));
  const need = async (p, code, what) => {
    checked += 1;
    if (await p.until(code, 8)) return true;
    failures.push(p.name + ': ' + what + '\n    ' + JSON.stringify(String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 300)));
    return false;
  };
  const says = (re) => `${re}.test(document.body.innerText)`;
  const press = (q) => `(() => { const e = ${q}; if (!e) return false; e.click(); return true; })()`;
  const button = (words) => press(`[...document.querySelectorAll('button, a.pill, a.room')].find((b) => b.textContent.trim().startsWith(${JSON.stringify(words)}) && !b.disabled)`);
  const key = (k) => press(`document.querySelector('[data-key="${k}"]')`);
  const cards = (p) => p.ev(`fetch('/api/rooms/cards', { headers: { 'X-Greenroom': '1' } }).then((r) => r.json())`);
  const saved = async (p, test, what) => need(p, `fetch('/api/rooms/cards', { headers: { 'X-Greenroom': '1' } }).then((r) => r.json()).then((j) => { const c = j.cards[0]; return !!c && (${test}); })`, what);
  try {
    // Make a room.
    const ada = await as('ada', '/rooms/');
    await need(ada, says('/Your rooms show here once your Mac is signed in/'), 'no rooms yet');
    await need(ada, button('New room'), 'New room');
    await need(ada, button('Teaching'), 'a tile');
    await need(ada, says('/Saved/'), 'made and said');
    await saved(ada, `c.card.name === 'Teaching' && c.card.fields.recordingLayout === 'screenAndSpeaker' && c.card.fields.shareOnOpen === true`, 'the service has the new room');
    const id = String(await ada.ev('location.hash')).slice(1);
    // Its picture: given as it is made (the first of the ten, with no other room), and changed by looking.
    await saved(ada, `c.card.fields.picture === 'chalkboard'`, 'a new room has a picture of its own');
    await need(ada, key('picture:lectern'), 'a picture to choose');
    await saved(ada, `c.card.fields.picture === 'lectern'`, 'the picture was saved');
    await need(ada, `document.querySelector('.back').getAttribute('src').endsWith('lectern.webp')`, 'the head shows it');
    // Change it: a switch, a layout, the name; the audience layout takes the older parts with it.
    await need(ada, key('questions'), 'Questions');
    await saved(ada, `c.card.fields.questions === true`, 'the switch was saved');
    await need(ada, key('more:recordingLayout'), 'More layouts');
    await need(ada, key('separateRecording:false'), 'Same as my view');
    await need(ada, `document.querySelector('[data-key="separateRecording:false"]').checked`, 'my view is the choice');
    await saved(ada, `c.card.fields.separateRecording === false`, 'saved');
    await need(ada, key('recordingLayout:sideBySide'), 'a layout tile');
    await saved(ada, `c.card.fields.recordingLayout === 'sideBySide'`, 'the layout was saved');
    await ada.ev(`fetch('/api/rooms/cards', { method: 'POST', headers: { 'X-Greenroom': '1' }, body: JSON.stringify({ room: ${JSON.stringify(id)}, base: 1, set: { audienceParts: ['chat'] } }) }).then(() => true)`);
    await need(ada, key('audienceScreen'), 'audience screen on');
    await saved(ada, `c.card.fields.audienceScreen === true`, 'saved');
    await need(ada, key('audienceLayout:parts:chat,sharedScreen'), 'an audience layout');
    await saved(ada, `c.card.fields.audienceLayout === 'parts:chat,sharedScreen' && !('audienceParts' in c.card.fields)`, 'the layout, and the older list of parts is gone');
    await ada.ev(`(() => { const n = document.querySelector('#roomname'); n.focus(); n.value = 'Friday practice'; n.dispatchEvent(new Event('input')); n.blur(); return true; })()`);
    await saved(ada, `c.card.name === 'Friday practice'`, 'the new name was saved');
    // The page read again shows what was chosen.
    await ada.ev('location.reload(), true');
    await need(ada, `document.querySelector('#roomname') && document.querySelector('#roomname').value === 'Friday practice' && document.querySelector('[data-key="recordingLayout:sideBySide"]').checked && document.querySelector('[data-key="questions"]').getAttribute('aria-checked') === 'true'`, 'all of it is still there');
    // Share it.
    await need(ada, button('Share this room'), 'Share this room');
    await need(ada, `!!(document.querySelector('.linkbox') && document.querySelector('.linkbox').value.includes('/rooms/get/#'))`, 'a link');
    const link = String(await ada.ev(`document.querySelector('.linkbox').value`));
    if (shots) await ada.shot(path.join(shots, 'real-shared-phone.png'));
    // Someone else adds it.
    const bo = await as('bo', link.slice(s.at.length));
    await need(bo, says('/Friday practice[\\s\\S]*Shared by Ada[\\s\\S]*Side by side[\\s\\S]*Add to my rooms/'), 'what was shared, and by whom');
    if (shots) await bo.shot(path.join(shots, 'real-get-phone.png'));
    await need(bo, button('Add to my rooms'), 'Add');
    await need(bo, says('/It is in your rooms/'), 'added');
    const mine = await cards(bo);
    checked += 1;
    if (!(mine.cards.length === 1 && mine.cards[0].room !== id && mine.cards[0].card.name === 'Friday practice' && mine.cards[0].card.fields.recordingLayout === 'sideBySide')) failures.push('bo does not have a copy of their own: ' + JSON.stringify(mine));
    await need(bo, `document.querySelector('a.pill.white').getAttribute('href') === ${JSON.stringify('greenroom-rooms://room?id=')} + ${JSON.stringify(mine.cards[0] && mine.cards[0].room)}`, 'Open Greenroom leads to the new room');
    await need(bo, button('Your rooms'), 'Your rooms');
    await need(bo, says('/Your rooms[\\s\\S]*Friday practice[\\s\\S]*Side by side/'), 'and it is in the list');
    // Stop sharing: the link stops.
    await need(ada, button('Stop sharing'), 'Stop sharing');
    await need(ada, press(`document.querySelector('.dialog button.danger')`), 'asked, then stopped');
    await need(ada, says('/Share this room/'), 'not shared now');
    const late = await as('bo', link.slice(s.at.length));
    await need(late, says('/link has stopped working/'), 'the old link says so');
    // The room's own link: made in the setup, opened by somebody with no account, live once the Mac opens the room.
    await need(ada, key('head:link'), 'the address opens the link part');
    await need(ada, `!!document.querySelector('#linkname') && document.querySelector('#linkname').value === 'friday-practice'`, 'a name from the room name');
    await need(ada, says('/Free/'), 'free');
    await need(ada, button('Create short link'), 'Create short link');
    await need(ada, says('/Copy[\\s\\S]*Remove link/'), 'made');
    if (shots) await ada.shot(path.join(shots, 'real-link-phone.png'));
    // Headless calls a tab behind hidden, and a hidden page rightly stops asking: this one is held in front.
    const guest = await browser.open('guest real', s.at + '/go/#friday-practice', Object.assign({ init: ";Object.defineProperty(Document.prototype, 'hidden', { get: () => false });" }, PHONE));
    await need(guest, says('/Friday practice isn\u2019t open/'), 'not started');
    if (shots) await guest.shot(path.join(shots, 'real-go-waiting-phone.png'));
    const mac = await linkedMac(s.at, 'ada');
    const heard = await mac({ room: 'opening-walk-000001', seq: 1, name: 'Friday practice', since: Date.now(), recording: 'off', recordingMs: 0, people: 0, saved: id, linkOnly: true, join: 'https://zoom.us/j/123456789' });
    checked += 1;
    if (heard.error) failures.push('here: ' + JSON.stringify(heard));
    checked += 1;
    if (!(await guest.until(`!document.getElementById('join').hidden`, 16))) failures.push('guest: Join did not show by itself');
    if (shots) await guest.shot(path.join(shots, 'real-go-open-phone.png'));
    const told = await fetch(s.at + '/api/go/join', { method: 'POST', headers: { 'X-Room-Name': 'friday-practice' } }).then((r) => r.json());
    checked += 1;
    if (told.url !== 'https://zoom.us/j/123456789') failures.push('join: ' + JSON.stringify(told));
    const unknown = await browser.open('unknown real', s.at + '/go/#nothing-here', PHONE);
    await need(unknown, says('/We don\u2019t know this link/'), 'unknown');
    if (shots) await unknown.shot(path.join(shots, 'real-go-unknown-phone.png'));
    await unknown.close();
    await need(ada, button('Remove link'), 'Remove link');
    await need(ada, press(`document.querySelector('.dialog button.danger') || document.querySelector('.dialog button.primary')`), 'asked, then removed');
    await need(ada, says('/Free[\\s\\S]*Create short link/'), 'free again');
    checked += 1;
    if (!(await guest.until(`/know this link/.test(document.body.innerText)`, 16))) failures.push('guest: still knows the removed name');
    await guest.close();
    await late.close();
    await bo.close();
    await ada.close();
  } finally { s.stop(); }
}

(async () => {
  browser = await start(() => null);
  try {
    const jobs = [];
    for (const [size, tag] of [[LAPTOP, 'laptop'], [PHONE, 'phone']]) for (const [name, url, re] of PAGES) jobs.push(async () => {
      let p = await browser.open(name + ' ' + tag, url, size);
      checked += 2;
      if (!(await p.until(`${re}.test(document.body.innerText)`, 8))) failures.push(p.name + ': does not say ' + re + '\n    ' + JSON.stringify(String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 300)));
      await wait(300);
      const bad = await p.ev(SIZES);
      if (bad) failures.push(p.name + ': ' + bad);
      if (shots) {
        await p.shot(path.join(shots, `${name}-${tag}.png`));
        const tall = await p.ev('document.documentElement.scrollHeight');
        if (tall > size.h) {   // the whole page too, as one tall window
          await p.close();
          p = await browser.open(name + ' ' + tag + ' whole', url, Object.assign({}, size, { h: tall }));
          await p.until(`${re}.test(document.body.innerText)`, 8);
          await p.shot(path.join(shots, `${name}-${tag}-whole.png`));
        }
      }
      await p.close();
    });
    await Promise.all(Array.from({ length: 4 }, async () => { for (let job; (job = jobs.shift());) await job(); }));
    await real();
  } finally { await browser.stop(); }
  failures.push(...browser.errors.map((e) => 'thrown: ' + e));
  console.log(checked + ' checks, ' + failures.length + ' failed');
  for (const f of failures) console.log('  ' + f);
  process.exit(failures.length ? 1 : 0);
})();
