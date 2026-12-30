'use strict';
// Where a person goes after signing in (site/shared/signin.js), against a stand-in sign-in service: every shape it brings
// the browser back in. The pages themselves are walked in Chrome by test/walk/rooms-invite-walk.js.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');

const CODE = fs.readFileSync(path.join(__dirname, '../../short-link/site/shared/signin.js'), 'utf8');
const storage = () => { const m = new Map(); return { getItem: (k) => (m.has(k) ? m.get(k) : null), setItem: (k, v) => m.set(k, String(v)), removeItem: (k) => m.delete(k), map: m }; };
// One browser: localStorage for all its tabs, a sessionStorage for each. `signin()` is a page's own copy of signin.js.
function browser() {
  const local = storage(), clock = { now: 1000000 };
  const tab = () => {
    const session = storage();
    return { session, signin() { const window = { localStorage: local, sessionStorage: session, location: { hash: '', pathname: '/x/' } }; vm.runInNewContext(CODE, { window, URL, URLSearchParams, Date: { now: () => clock.now }, setTimeout, JSON }); return window.GreenroomSignin; } };
  };
  return { local, clock, tab };
}

const TOKEN = 'f'.repeat(64);
const invite = (role) => '/join/#i=' + TOKEN.slice(1) + role[0].replace(/[^0-9a-f]/, 'a') + '&room=1';
// The stand-in: what the address bar holds when it brings the browser back to `service_url`.
const address = (url) => { const u = new URL(url, 'https://greenroom.test'); return { search: u.search, hash: u.hash }; };
const SHAPES = {
  'query kept': (url) => address(url),
  'decoded once': (url) => { const [base, q] = url.split('?next='); return address(q === undefined ? base : base + '?next=' + decodeURIComponent(q)); },
  'query dropped': () => address('/app/index.html'),
  '/app/': () => address('/app/'),
  '/rooms/': () => address('/rooms/'),
  '/': () => address('/'),
};

for (const role of ['operator', 'moderator', 'presenter']) for (const [name, shape] of Object.entries(SHAPES)) for (const newTab of [false, true]) {
  test(`${role} invite, ${name}${newTab ? ', another tab' : ''}: back to the invite, once`, () => {
    const b = browser(), first = b.tab(), S = first.signin();
    S.keep(invite(role));
    const url = S.config(invite(role)).service_url;
    assert.ok(!url.includes('ffffffff'), 'the invite is not sent to the sign-in service: ' + url);
    const back = shape(url), after = (newTab ? b.tab() : first).signin();
    assert.strictEqual(after.takeNext(back.search, back.hash), invite(role));
    assert.ok(after.returning(), 'the next page knows this tab has just signed in');
    assert.strictEqual(b.local.map.size, 0, 'the note is gone once used');
  });
}

test('the kept note is gone after ten minutes, and a plain sign-in forgets an abandoned invite', () => {
  const b = browser(), S = b.tab().signin();
  S.keep(invite('operator'));
  b.clock.now += S.KEEP_MS + 1;
  assert.strictEqual(b.tab().signin().peek('', ''), null);
  assert.strictEqual(b.local.map.size, 0);
  S.keep(invite('operator'));
  S.keep('/rooms/');
  assert.strictEqual(S.peek('', ''), null);
});

test('a shorter next never beats a kept address it is the start of; another next does', () => {
  const S = browser().tab().signin();
  S.keep('/app/session/?id=7&room=1');
  assert.strictEqual(S.peek('?next=/app/session/?id=7&room=1', ''), '/app/session/?id=7&room=1', 'decoded once');
  assert.strictEqual(S.peek('?next=%2Fcohost%2F', ''), '/cohost/');
  assert.strictEqual(S.peek('?next=%2F%2Fevil.example', ''), '/app/', 'only paths on this site');
});

test('a room code and a helper code still travel with the address; a long token does not', () => {
  const S = browser().tab().signin();
  assert.strictEqual(S.outward('/rooms/control/#helper=123456'), '/rooms/control/#helper=123456');
  assert.strictEqual(S.outward('/rooms/control/#i=41'), '/rooms/control/#i=41');
  assert.strictEqual(S.outward('/rooms/get/#' + TOKEN), '/rooms/get/');
});

test('just back from signing in, who is signed in is asked again before "sign in" is said', async () => {
  const S = browser().tab().signin();
  S.TRY_MS = 1;
  let asks = 0;
  const ask = async () => ({ signedIn: ++asks > 3 });
  assert.strictEqual((await S.sure(ask)).signedIn, false, 'a first visit is asked once');
  assert.strictEqual(asks, 1);
  S.keep(invite('operator')); S.takeNext('', '');
  asks = 0;
  assert.strictEqual((await S.sure(ask)).signedIn, true);
  assert.strictEqual(asks, 4);
});
