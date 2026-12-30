'use strict';
// The Rooms web pages as somebody new meets them when something is slow, broken or gone, at laptop and 360 wide. A stand-in
// service answers. Not part of the server tests:   node server/questions/test/walk/rooms-firsttime-walk.js
const { start, wait } = require('./chrome');

const failures = [];
let checked = 0, browser, S = {};
const ME = { signedIn: true, name: 'Ada Lane', email: 'ada@example.com' };
function api(method, p) {
  const own = S.api && S.api(method, p);
  if (own) return own;
  if (p === '/api/account/me') return [200, S.out ? { signedIn: false } : ME];
  if (p === '/api/rooms/open') return [200, { open: [], recordings: [], helping: [] }];
  if (p === '/api/rooms/cards') return [200, { cards: [] }];
  if (p === '/api/rooms/names') return [200, { base: '/go/#', names: [] }];
  if (p === '/api/library/sessions') return [200, { sessions: [] }];
  return null;
}
const LIGHT = { scheme: 'light' };
const says = (re) => `${re}.test(document.body.innerText)`;
const never = (re) => `!${re}.test(document.body.innerText)`;
// A sign-in form that never becomes ready.
const SLOW_FORM = `;(() => { let S; Object.defineProperty(window, 'GreenroomSignin', { configurable: true, get: () => S, set: (v) => { S = v;
  v.loadSdk = () => new Promise(() => {}); } }); })();`;
const code = (digits) => `(() => { const b = document.querySelector('#hboxes input'); if (!b) return false; b.value = '${digits}'; b.dispatchEvent(new Event('input')); return true; })()`;

async function need(p, what, expr) {
  checked += 1;
  if (await p.until(expr, 6)) return;
  failures.push(p.name + ': ' + what + '\n    ' + JSON.stringify(String(await p.ev('document.body.innerText')).replace(/\s+/g, ' ').slice(0, 220)));
}

(async () => {
  browser = await start(api);
  for (const [tag, size] of [['laptop', { w: 1280, h: 800 }], ['phone', { w: 360, h: 740, mobile: true }]]) {
    const open = async (name, url, set, extra) => { S = set || {}; return browser.open(name + ' ' + tag, url, Object.assign({}, LIGHT, size, extra)); };
    let p = await open('code, service down', '/home/front.html', { out: true, api: (m, u) => (/questions\/code/.test(u) ? [503, {}] : null) });
    await need(p, 'the boxes', code('111111'));
    await need(p, 'says it cannot be reached', says('/Can’t reach Greenroom\\. Check your connection\\./'));
    await p.close();

    p = await open('broken one-person link', '/rooms/helper/#in=abc', { out: true });
    await need(p, 'says the link stopped working', says('/This link has stopped working/'));
    await p.close();

    p = await open('recordings cannot load', '/rooms/#recordings', { api: (m, u) => (/library/.test(u) ? [500, {}] : null) });
    await need(p, 'says so', says('/Can’t load your recordings\\. Trying again\\./'));
    await need(p, 'never says there are none', never('/No recordings yet/'));
    await p.close();

    for (const hash of ['#rooms', '']) {
      p = await open('rooms cannot load ' + hash, '/rooms/' + hash, { api: (m, u) => (/rooms\/cards/.test(u) ? [500, {}] : null) });
      await need(p, 'says so', says('/Can’t load your rooms\\. Trying again\\./'));
      await need(p, 'never says there are none', never('/once your Mac is signed in/'));
      await p.close();
    }

    p = await open('search, then reload', '/rooms/', {});
    await need(p, 'the page', says('/Your rooms/'));
    await p.ev(`(() => { const i = document.querySelector('input[type=search]'); i.value = 'zebra'; i.dispatchEvent(new Event('input')); })()`);
    await need(p, 'nothing found', says('/Nothing found/'));
    await p.ev('location.reload()');
    await wait(800);
    await need(p, 'the search is still there', says('/Nothing found/'));
    await p.close();

    p = await open('sign-in form on its way', '/rooms/signin/index.html', { out: true }, { init: SLOW_FORM });
    await need(p, 'a mark where the form will be', `(() => { const b = document.getElementById('signinBox'), s = getComputedStyle(b, '::before'); return s.content !== 'none' && parseFloat(s.width) > 0 && s.animationName !== 'none'; })()`);
    await p.close();

    p = await open('link this Mac', '/rooms/link/index.html?d=zz', {});
    await need(p, 'words big enough to read', `(() => { const e = document.getElementById('lede'); return /not complete/.test(e.innerText) && parseFloat(getComputedStyle(e).fontSize) >= 17 && e.getBoundingClientRect().top - document.getElementById('title').getBoundingClientRect().bottom >= 8; })()`);
    await p.close();

    // Your rooms: the same words as the front page, said where the code was typed.
    const enter = (digits) => `(() => { const b = document.querySelector('.join .boxes input'); if (!b) return false; const all = document.querySelectorAll('.join .boxes input'); all.forEach((x) => { x.value = ''; });
      b.value = '${digits}'; b.dispatchEvent(new Event('input')); if ('${digits}'.length < 6) document.querySelector('.join button').click(); return true; })()`;
    for (const [name, digits, answer, words] of [['short', '12', [404, {}], 'The code has six digits\\. It is on the host’s screen\\.'], ['wrong', '111111', [404, {}], 'That code isn’t valid\\. Check the code on the host’s screen\\.'],
      ['ended', '111111', [404, { ended: true }], 'That code has ended\\. Ask the host for the new code\\.'], ['down', '111111', [503, {}], 'Can’t reach Greenroom\\. Check your connection\\.']]) {
      p = await open('a ' + name + ' code on Your rooms', '/rooms/', { api: (m, u) => (/questions\/code|rooms\/helper/.test(u) ? answer : null) });
      await need(p, 'the boxes', enter(digits));
      await need(p, 'the words', says('/' + words + '/'));
      await need(p, 'still on Your rooms', `location.pathname === '/rooms/'`);
      await p.close();
    }

    // The shapes take exactly the place of what comes, however long the greeting is.
    p = await open('loading shapes', '/rooms/', { api: (m, u) => (u === '/api/account/me' ? [200, Object.assign({}, ME, { name: 'Alexandria-Maximiliana Lane' })] : null) },
      { init: `;(() => { const f = window.fetch; window.fetch = (u, o) => (sessionStorage.getItem('hang') && /\\/api\\//.test(String(u)) ? new Promise(() => {}) : f(u, o)); })();` });
    await need(p, 'the page', `!!document.querySelector('.hero > .live')`);
    await wait(1500);
    const box = (q) => `(() => { const r = document.querySelector('${q}').getBoundingClientRect(); return Math.round(r.top) + ' ' + Math.round(r.height); })()`;
    const real = [await p.ev(box('.hero > :first-child')), await p.ev(box('.hero > .join'))];
    await p.ev(`sessionStorage.setItem('hang', '1'); location.reload()`);
    await wait(900);
    await need(p, 'the shapes', `!!document.querySelector('.gh-hero')`);
    const ghost = [await p.ev(box('.gh-hero')), await p.ev(box('.gh-join'))];
    checked += 1;
    if (ghost.join() !== real.join()) failures.push(p.name + ': shapes ' + ghost.join(' | ') + ' but the page ' + real.join(' | '));
    await p.close();

    // Lost after it was shown: what was there stays, under one line that goes away by itself.
    let down = false;
    const rooms = [{ room: '00000000-0000-4000-8000-000000000001', card: { v: 1, name: 'Design weekly', fields: {} }, rev: 1, updated: 1, shared: false }];
    p = await open('lost after shown', '/rooms/', { api: (m, u) => (down && /^\/api\/(rooms|library)/.test(u) ? [503, {}] : u === '/api/rooms/cards' ? [200, { cards: rooms }] : null) });
    await need(p, 'the room', says('/Design weekly/'));
    down = true;
    await p.ev(`document.dispatchEvent(new Event('visibilitychange'))`);
    await need(p, 'the line', says('/Can’t reach Greenroom\\. Trying again\\./'));
    await need(p, 'the room stays', says('/Design weekly/'));
    await need(p, 'nothing that needs the service is offered', `[...document.querySelectorAll('main a[href]')].every((x) => x.getAttribute('href').startsWith('/rooms/#')) && !${says('/New room/')} && document.querySelector('.join button').disabled`);
    down = false;
    await need(p, 'the line goes by itself', never('/Can’t reach Greenroom/'));
    await need(p, 'and everything is offered again', `!!document.querySelector('main a[href="/rooms/setup/#new"]') && !document.querySelector('.join button').disabled`);
    await p.close();

    down = false;
    const gone = [{ id: '7', title: 'Book reading', purgeAt: '2030-01-01T00:00:00Z' }];
    p = await open('deleted, then lost', '/rooms/deleted/', { api: (m, u) => (u.startsWith('/api/library') ? (down ? [503, {}] : [200, { sessions: gone }]) : null) });
    await need(p, 'the row', says('/Book reading/'));
    down = true;
    await p.ev(`[...document.querySelectorAll('button')].find((b) => b.textContent === 'Restore').click()`);
    await need(p, 'the row stays under the line', `${says('/Book reading/')} && ${says('/Can’t reach Greenroom\\. Trying again\\./')} && !${says('/Restore/')}`);
    down = false;
    await need(p, 'and comes back by itself', `${says('/Restore/')} && !${says('/Can’t reach/')}`);
    await p.close();

    down = false;
    p = await open('account, then lost', '/rooms/account/', { api: (m, u) => (/devices\/1\/revoke/.test(u) ? [200, {}] : /account\/devices$/.test(u) ? (down ? [503, {}] : [200, { devices: [{ id: '1', name: 'Studio Mac' }] }]) : /account\/connections/.test(u) ? [200, { services: [] }] : null) });
    await need(p, 'the Mac', says('/Studio Mac/'));
    down = true;
    await p.ev(`[...document.querySelectorAll('button')].find((b) => b.textContent === 'Remove').click()`);
    await p.until(`!!document.querySelector('.dialog button')`, 4);
    await p.ev(`[...document.querySelectorAll('.dialog button')].find((b) => b.textContent === 'Remove').click()`);
    await need(p, 'the Mac stays, with nothing to press', `${says('/Studio Mac[\\s\\S]*/')} && ${says('/Trying again/')} && document.querySelector('#macs button').disabled`);
    down = false;
    await need(p, 'the line goes by itself', `!${says('/Trying again/')} && !document.querySelector('#macs button').disabled`);
    await p.close();

    // By keyboard: leaving a rename puts the keys back on Rename, and Escape closes a question onto what was pressed.
    const rec = { session: { id: '7', state: 'ended', title: 'Book reading', started: 1, ended: 60001, rev: 1, youtubeId: '', owner: { name: 'Ada Lane' }, hasPackage: true, canEdit: true, you: { role: 'owner' }, cloud: { ready: false, state: 'none' } }, scope: { mode: 'whole' }, canShare: true, people: [], chat: [], questions: [], notes: [], messages: [] };
    p = await open('keyboard on a recording', '/rooms/recording/?id=7', { api: (m, u) => (u === '/api/library/sessions/7' ? [200, rec] : /team$/.test(u) ? [200, { team: [] }] : null) });
    const to = (words) => `(() => { const b = [...document.querySelectorAll('main button')].find((x) => x.textContent === '${words}'); if (!b) return false; b.focus(); return true; })()`;
    const on = (words) => `document.activeElement && document.activeElement.textContent === '${words}'`;
    await need(p, 'Rename', to('Rename'));
    await p.ev('document.activeElement.click()');
    await need(p, 'the name is typed in', `document.activeElement.getAttribute('aria-label') === 'Name'`);
    await p.press('Escape', 27);
    await need(p, 'Escape comes back to Rename', on('Rename'));
    await p.ev(`document.activeElement.click()`);
    await need(p, 'Cancel', to('Cancel'));
    await p.ev('document.activeElement.click()');
    await need(p, 'Cancel comes back to Rename', on('Rename'));
    await need(p, 'Delete', to('Delete'));
    await p.ev('document.activeElement.click()');
    await need(p, 'the question', `!!document.querySelector('[aria-modal]')`);
    await p.press('Escape', 27);
    await need(p, 'back on Delete', `!document.querySelector('[aria-modal]') && ${on('Delete')}`);
    await p.close();

    // A full room after a helper code: asked again by itself.
    let full = true;
    p = await open('full after a code', '/rooms/control/#h=123456', { api: (m, u) => (u === '/api/rooms/helper/123456' ? [200, full ? { state: 'full', name: 'Design weekly' } : { state: 'in', name: 'Design weekly', seat: { code: '000000', id: 'me', cohostToken: 'x', role: 'moderator' } }] : null) });
    await need(p, 'the words', says('/The room is full\\s+This page tries again by itself\\./'));
    full = false;
    checked += 1;
    if (!(await p.until(`!!document.getElementById('app').dataset.role`, 14))) failures.push(p.name + ': never got in');
    await p.close();

    // A phone keeps its screen on in a room, and lets go when it leaves.
    const LOCK = `;window.__lock = []; Object.defineProperty(navigator, 'wakeLock', { configurable: true, value: { request: async () => { window.__lock.push('on'); return { addEventListener() {}, release: async () => { window.__lock.push('off'); } }; } } });`;
    for (const role of ['ready', 'moderator']) {
      p = await open('awake as ' + role, '/rooms/control/#demo=' + role, {}, { init: LOCK });
      if (size.mobile) {
        await need(p, 'the screen is kept on', `window.__lock.join() === 'on'`);
        // (Close room in the demo ends nothing; a helper's Leave does.)
        if (role === 'moderator') {
          await p.ev(`[...document.querySelectorAll('button')].find((b) => /^(Leave|Close room)$/.test(b.textContent.trim())).click()`);
          await p.until(`!!document.querySelector('[aria-modal] button, .card[role=alertdialog] button')`, 4);
          await p.ev(`[...document.querySelectorAll('[aria-modal] button, .card[role=alertdialog] button')].find((b) => /^(Leave|Close)/.test(b.textContent.trim())).click()`);
          await need(p, 'let go once out', `window.__lock.join() === 'on,off'`);
        }
      } else await need(p, 'a laptop asks for nothing', `window.__lock.length === 0`);
      await p.close();
    }
  }
  await browser.stop();
  const wrong = failures.concat(browser.errors);
  console.log(wrong.length ? wrong.join('\n') : 'all ' + checked + ' checks passed');
  process.exit(wrong.length ? 1 : 0);
})();
