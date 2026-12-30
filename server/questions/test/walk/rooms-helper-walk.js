'use strict';
// The helper code from end to end in headless Chrome: the REAL service (fake Data Store), the real pages and a made-up Mac. Only the
// Zoho sign-in form is pretend. Home page → asking page → the host's yes → the room → removed; not now; a wrong code;
// then the host's own link to one person (day 27), and how the page ends: help from the web switched off, and the host ending the meeting.
//   node -r <a zcatalyst stub> server/questions/test/walk/rooms-helper-walk.js     (WALK_SHOTS=<folder> keeps d26-helper-*.png)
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
  const need = async (page, re, what) => {
    checked += 1;
    if (await page.until(`${re}.test(document.body.innerText)`, 12)) return true;
    failures.push(page.name + ': ' + what + '\n    ' + JSON.stringify(String(await page.ev('location.pathname + location.hash + " " + document.body.innerText')).replace(/\s+/g, ' ').slice(0, 300)));
    return false;
  };
  const sizes = async (page) => {
    checked += 1;
    const bad = await page.ev(`[...document.querySelectorAll('button, a.button')].filter((b) => { const r = b.getBoundingClientRect(); return r.width && (r.height < 43.5 || r.right > innerWidth + 1); }).map((b) => b.textContent).concat(document.documentElement.scrollWidth > innerWidth ? ['sideways scroll'] : []).join(', ')`);
    if (bad) failures.push(page.name + ': ' + bad);
  };
  const shot = async (page, name) => { await sizes(page); if (shots) await page.shot(path.join(shots, `d26-helper-${name}.png`)); };
  const click = (page, text) => page.ev(`[...document.querySelectorAll('button')].find((b) => b.textContent === ${JSON.stringify(text)}).click() || true`);
  const signIn = (page, email) => page.ev(`document.cookie = 'who=${email}; path=/'; location.reload(); true`);
  const fill = (page, c) => page.until(`!!document.querySelector('#hboxes input')`, 8).then(() => page.ev('document.querySelector("#hboxes input").focus() || true')).then(() => wait(300)).then(() => page.type(c));

  const LAPTOP = { w: 1280, h: 800 }, PHONE = { w: 390, h: 844, mobile: true };
  try {
    session = '';
    for (const [size, tag, email] of [[LAPTOP, 'laptop', 'asha@example.com'], [PHONE, 'phone', 'bo@example.com']]) {
      const p = await browser.open(tag, base + '/', { ...size, init: SIGNIN });
      await fill(p, helperCode);
      await need(p, '/Design weekly[\\s\\S]*Type your name and ask[\\s\\S]*Ask to join/', 'the typed code leads to the asking page');
      await click(p, 'Sign in instead');
      await need(p, '/Sign in to ask to join/', 'or sign in');
      checked += 1; if (await p.ev('/Maya|question\\?|3 people/.test(document.body.innerText)')) failures.push(tag + ': something of the room shows before signing in');
      await shot(p, 'signin-' + tag);
      await signIn(p, email);
      await need(p, '/Ask to join/', 'signed in, the button');
      await shot(p, 'ask-' + tag);
      await click(p, 'Ask to join');
      await need(p, '/Asking to join/', 'asking');
      await shot(p, 'waiting-' + tag);
      await p.ev('location.reload(); true'); await wait(300);
      await need(p, '/Asking to join/', 'a reload keeps the same ask');
      checked += 1; if ((await helpers()).asks.length !== 1) failures.push(tag + ': not one ask');
      await answer(email, tag === 'laptop' ? 'moderator' : 'operator');
      if (!session) { await need(p, '/You’re in. Opening the room/', 'let in before the Mac connected'); await shot(p, 'connecting-' + tag); await connect(); }
      await need(p, '/Design weekly[\\s\\S]*Questions/', 'the room opens');
      await wait(800);
      checked += 1;
      const recordButton = await p.ev('[...document.querySelectorAll(".dock button, .tools button")].some((b) => /Record/.test(b.textContent) && b.offsetParent)');
      if (recordButton !== (tag === 'phone')) failures.push(tag + ': the buttons are not those of the role given');
      await shot(p, 'room-' + tag);
      await p.ev('location.reload(); true'); await wait(300);
      await need(p, '/Design weekly[\\s\\S]*Questions/', 'a reload comes back without asking');
      const id = (await call('GET', `/api/cohost/${code}/cohosts`, { headers: host })).cohosts.find((c) => c.email === email).id;
      await call('POST', `/api/cohost/${code}/remove`, { headers: host, body: { id } });
      await need(p, '/The host removed you[\\s\\S]*ask to join again/', 'removed, and told');
      await p.ev('location.reload(); true'); await wait(300);
      await need(p, '/The host removed you from this room/', 'a reload does not get back in');
      await shot(p, 'removed-' + tag);
      await p.close();
    }

    // ---- the owner's own control page answers; a moderator who is in sees nothing of it
    const post = (email, body) => call('POST', '/api/rooms/helper/' + helperCode, { headers: { 'x-test-user': email, 'x-greenroom': '1' }, body });
    await post('di@example.com', { ask: true });
    await answer('di@example.com', 'moderator');
    const mod = await browser.open('moderator', base + '/rooms/control/#helper=' + helperCode, { ...LAPTOP, init: as('di@example.com') });
    await need(mod, '/Design weekly[\\s\\S]*Questions/', 'a moderator is in');
    for (const [size, tag, button, role] of [[LAPTOP, 'laptop', 'Operator', 'operator'], [PHONE, 'phone', 'Moderator', 'moderator']]) {
      const o = await browser.open('owner ' + tag, base + '/rooms/control/#r=' + session, { ...size, init: as('ada@example.com') });
      await need(o, '/Design weekly[\\s\\S]*Participants/', 'the owner’s page');
      const who = tag === 'laptop' ? 'cy@example.com' : 'eli@example.com';
      await post(who, { ask: true, as: tag === 'laptop' ? 'operator' : '' });
      checked += 1;
      if (!(await o.until('!![...document.querySelectorAll(".tabs button")].find((b) => /Participants/.test(b.textContent) && b.querySelector("em"))', 12))) failures.push(o.name + ': the ask is not counted on the People tab');
      await o.ev('[...document.querySelectorAll(".tabs button")].find((b) => /Participants/.test(b.textContent)).click() || true');
      await need(o, '/wants to help[\\s\\S]*@example\\.com/', 'the card');
      checked += 1;
      if (await o.ev('[...document.querySelector(".wanting").parentNode.childNodes].some((n) => n.nodeType === 3)')) failures.push(o.name + ': a stray character in People');
      await shot(o, 'owner-' + tag);
      checked += 1;
      const labels = await o.ev('[...document.querySelectorAll(".wanting button")].map((b) => b.textContent).join()');
      if (labels !== 'Moderator,Operator,Not now') failures.push(o.name + ': ' + labels);
      checked += 1; if (await mod.ev('/wants to help|cy@example|eli@example/.test(document.body.innerText)')) failures.push('the moderator was shown the ask');
      await o.ev('[...document.querySelectorAll(".wanting button")].find((b) => b.textContent === ' + JSON.stringify(button) + ').click() || true');
      checked += 1; if (!(await o.until('!document.querySelector(".wanting")', 12))) failures.push(o.name + ': the card did not go');
      checked += 1;
      const got = (await post(who, { sit: true })).seat;
      if (!got || got.role !== role) failures.push(o.name + ': the seat is ' + JSON.stringify(got && got.role));
      await o.close();
    }

    await mod.close();

    const next = (await helpers({ newCode: true })).code;
    const q = await browser.open('not now', base + '/rooms/control/#helper=' + next, { ...PHONE, init: as('asha@example.com') });
    await need(q, '/Ask to join/', 'a new code lets a removed person ask');
    await click(q, 'Ask to join');
    await need(q, '/Asking to join/', 'asking again');
    await answer('asha@example.com', 'no');
    await need(q, '/The host said not now/', 'told plainly');
    checked += 1; if (await q.ev('/Ask again/.test(document.body.innerText)')) failures.push('not now: a button before the minute is up');
    await shot(q, 'notnow-phone');
    await q.close();

    const w = await browser.open('old code', base + '/', { ...LAPTOP, init: SIGNIN });
    await fill(w, helperCode);
    await need(w, '/That code is not valid/', 'the replaced code is a wrong code');
    await shot(w, 'oldcode-laptop');
    await w.close();
    const z = await browser.open('wrong address', base + '/rooms/control/#helper=' + helperCode, { ...PHONE, init: SIGNIN });
    await need(z, '/That code isn’t valid/', 'and so is its link');
    await shot(z, 'badlink-phone');
    await z.close();

    // ---- a redraw keeps the keyboard where it was, with what was typed; a page with no seat offers the code box
    const k = await browser.open('keyboard', base + '/rooms/control/#helper=' + next, { ...PHONE });
    await need(k, '/Type your name and ask/', 'the name page');
    await k.ev(`document.querySelector('#app input').focus(), true`);
    await k.type('   ');
    await k.press('Enter', 13);
    await need(k, '/Type your name first/', 'said');
    checked += 1; const kept = await k.ev(`(() => { const a = document.activeElement; return a && a.matches('#app input') ? a.value + '|' + a.selectionStart : 'lost ' + (a && a.tagName); })()`);
    if (kept !== '   |3') failures.push('keyboard: the name box after a redraw: ' + kept);
    await k.ev(`(() => { const i = document.activeElement; i.value = 'Kim'; i.dispatchEvent(new Event('input')); document.querySelector('#app .askbox button').focus(); })(), true`);
    await k.ev('document.activeElement.click(), true');
    await need(k, '/Asking to join/', 'asked by keyboard');
    checked += 1; if (!(await k.ev(`!!document.getElementById('app').contains(document.activeElement)`))) failures.push('keyboard: focus fell off the page when the button went');
    await k.close();
    const gone = await browser.open('no seat', base + '/rooms/control/#h=000000', { ...LAPTOP, init: as('asha@example.com') });
    await need(gone, '/Enter another code/', 'a helper with no seat is offered the code box, not their own rooms');
    checked += 1; if (await gone.ev(`/All rooms/.test(document.body.innerText)`)) failures.push('no seat: still offers All rooms');
    await gone.close();

    // ---- the host picks somebody in the call (day 27): their own link, one press, one browser; the role changes under them; taken back.
    const pickShot = async (page, name) => { await sizes(page); if (shots) await page.shot(path.join(shots, `pick-${name}.png`)); };
    for (const [size, tag, name] of [[{ w: 1440, h: 860 }, 'wide', 'Suresh'], [PHONE, 'phone', 'Meena']]) {
      const ref = 'zoom-' + tag;
      const link = '/rooms/helper/#in=' + (await helpers({ pick: { ref, name, role: 'moderator' } })).picked.link.split('#in=')[1];
      const mine = await browser.open('picked ' + tag, base + link, { ...size, init: SIGNIN });
      await need(mine, '/Help in Design weekly[\\s\\S]*Ada made you a Moderator\\.[\\s\\S]*This link is for ' + name + '\\.[\\s\\S]*Join as Moderator/', 'who it is for, before any press');
      await pickShot(mine, 'ready-' + tag);
      const stray = await browser.open('second browser ' + tag, base + link, { ...size, init: SIGNIN });
      await need(stray, '/Join as Moderator/', 'looking uses nothing up');
      await click(mine, 'Join as Moderator');
      await need(mine, '/Design weekly[\\s\\S]*Questions/', 'in, with no code and no name typed');
      await wait(800);
      await pickShot(mine, 'in-moderator-' + tag);
      await stray.ev('location.reload(); true'); await wait(300);
      await need(stray, '/This link has been used[\\s\\S]*Ask the host for a new one/', 'another browser is told');
      await pickShot(stray, 'used-' + tag);
      await mine.ev('location.reload(); true'); await wait(300);
      await need(mine, '/Design weekly[\\s\\S]*Questions/', 'the same browser goes straight back in');
      const row = (await helpers()).picks.find((x) => x.ref === ref);
      checked += 1; if (!row || row.state !== 'in' || !row.crewId) failures.push(tag + ': listing ' + JSON.stringify(row));

      // A line half typed, and the role changed both ways.
      const box = 'textarea[data-key="say"]';
      checked += 1; if (!(await mine.until(`[...document.querySelectorAll('${box}')].some((x) => x.offsetParent)`, 8))) failures.push(tag + ': no box to type in');
      await mine.ev(`[...document.querySelectorAll('${box}')].find((x) => x.offsetParent).focus() || true`);
      await mine.type('half a thought');
      for (const [role, words, records] of [['operator', 'an Operator', true], ['moderator', 'a Moderator', false]]) {
        await call('POST', `/api/cohost/${code}/role`, { headers: host, body: { id: row.crewId, role } });
        await need(mine, '/You’re now ' + words + '\\./', 'the page changes by itself: ' + role);
        checked += 1;
        const typed = await mine.ev(`(() => { const a = document.activeElement; return a && a.matches('${box}') && a.offsetParent ? a.value + '|' + a.selectionStart : 'lost ' + (a && a.tagName); })()`);
        if (typed !== 'half a thought|14') failures.push(tag + ' to ' + role + ': what was being typed: ' + typed);
        checked += 1;
        // The room's buttons are on Controls.
        await mine.ev('(document.querySelector(\'[data-key="tab:controls"]\') || { click() {} }).click(), true'); await wait(300);
        if ((await mine.ev('[...document.querySelectorAll(".dock button, .tools button")].some((b) => /Record/.test(b.textContent) && b.offsetParent)')) !== records) failures.push(tag + ' to ' + role + ': the buttons');
        await pickShot(mine, 'now-' + role + '-' + tag);
        // Back to the box for the next change of role.
        await mine.ev(`(() => { const t = document.querySelector('[data-key="tab:chat"]'); if (t && ![...document.querySelectorAll('${box}')].some((x) => x.offsetParent)) t.click(); return true; })()`); await wait(300);
        await mine.ev(`(() => { const b = [...document.querySelectorAll('${box}')].find((x) => x.offsetParent); b.focus(); b.setSelectionRange(b.value.length, b.value.length); return true; })()`);
      }

      await helpers({ unpick: ref });
      await need(mine, '/This link has stopped working[\\s\\S]*Ask the host for a new one/', 'taken back: out at once, and told');
      await pickShot(mine, 'stopped-' + tag);
      await mine.ev('location.reload(); true'); await wait(300);
      await need(mine, '/This link has stopped working/', 'and it stays stopped');
      await mine.close(); await stray.close();
    }

    // ---- how the page ends. A picture without the room and nothing after it: help from the web was switched off.
    const snapshot = (rev, on) => call('POST', `/api/cohost/${code}/state`, { headers: host, body: { rev, state: { room: on, sessionName: 'Design weekly', recording: false, paused: false, cameras: [], microphones: [], presenter: {}, slideCards: [], questions: [] } } });
    const never = async (page, what) => { checked += 1; if (await page.ev('/This isn’t a room|Reconnecting/.test(document.body.innerText)')) failures.push(page.name + ': ' + what); };
    const mod2 = await browser.open('switched off', base + '/rooms/control/#helper=' + next, { ...LAPTOP, init: as('di@example.com') });
    // Di had closed their page when the host made the new code, so their yes went with the old one.
    await need(mod2, '/Ask to join/', 'away when the code changed, so asks again');
    await click(mod2, 'Ask to join');
    await need(mod2, '/Asking to join/', 'asking with the new code');
    await answer('di@example.com', 'moderator');
    await need(mod2, '/Design weekly[\\s\\S]*Questions/', 'in again');
    await wait(600);
    await snapshot(2, false);
    await need(mod2, '/The host turned off help from the web/', 'help from the web switched off, and told');
    await never(mod2, 'words of a broken page after the end');
    await shot(mod2, 'webOff-laptop');
    await mod2.ev('location.reload(); true'); await wait(300);
    await need(mod2, '/This meeting isn’t open/', 'a page that never saw the room says the meeting isn’t open');
    await mod2.close();

    await snapshot(3, true);
    const last = await browser.open('ended', base + '/rooms/control/#helper=' + next, { ...PHONE, init: as('di@example.com') });
    await need(last, '/Design weekly[\\s\\S]*Questions/', 'back in while the room is there');
    const boss = await browser.open('owner at the end', base + '/rooms/control/#r=' + session, { ...LAPTOP, init: as('ada@example.com') });
    await need(boss, '/Design weekly[\\s\\S]*Participants/', 'the owner’s page before the end');
    // The host ends it: the Mac's last picture has no room, then the session closes.
    await snapshot(4, false);
    await call('POST', `/api/questions/session/${madeCode}/close`, { headers: host, body: { end: true } });
    await need(last, '/The meeting has ended[\\s\\S]*Thanks for helping/', 'the meeting ended, and told');
    await never(last, 'words of a broken page after the meeting');
    await shot(last, 'ended-phone');
    await need(boss, '/The room closed/', 'the owner is told the room closed');
    await never(boss, 'words of a broken page after the room closed');
    await last.close(); await boss.close();
  } finally {
    clearInterval(beat);
    failures.push(...browser.errors);
    await browser.stop();
    app.stop(); server.closeAllConnections(); server.close();
  }
  console.log(checked + ' checks, ' + failures.length + ' failed');
  failures.forEach((f) => console.log(' - ' + f));
  process.exit(failures.length ? 1 : 0);
})();
