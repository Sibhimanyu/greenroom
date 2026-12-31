'use strict';
// Night 3, L2: what a room's helper and presenter see (plans/rooms/reports/n3-N1.md). The real page scripts against a
// pretend document and service.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const { presenter } = require('./page-harness.js');

const SITE = path.join(__dirname, '../../short-link/site');
const wait = (ms) => new Promise((r) => setTimeout(r, ms));

// ---------- 4: /join/ sends a room's helper to the rooms page

// Where join.js goes for a signed-in person whose invite answers `joined`.
async function joinPage(hash, joined) {
  const went = [], node = () => ({ replaceChildren() {}, querySelector: () => null, addEventListener() {} });
  const el = (tag, attrs, ...kids) => { if (attrs && attrs.href) went.push('LINK ' + attrs.href); return node(); };
  const window = { JoinRules: require('../../short-link/site/join/rules.js'), GreenroomSignin: {
    el, sure: (ask) => ask(), forget() {}, me: async () => ({ signedIn: true }), api: async (p, m) => (m === 'POST' ? { status: 200, body: joined } : { status: 200, body: { state: 'live' } }) } };
  vm.runInNewContext(fs.readFileSync(path.join(SITE, 'join/join.js'), 'utf8'), {
    window, document: { getElementById: node }, location: { hash, hostname: 'greenroom.test', replace: (to) => went.push(to) },
    sessionStorage: { setItem() {} }, setTimeout, clearTimeout, Date,
  });
  await wait(20);
  return went;
}

test('a room invite goes on to the rooms page; an everyday one to the crew page as before', async () => {
  const i = '#i=' + 'a'.repeat(64);
  const joined = { cohostToken: 't', code: '1', id: 'k', role: 'moderator', invite: '41' };
  assert.deepStrictEqual(await joinPage(i + '&room=1', joined), ['/rooms/control/#i=41']);
  assert.deepStrictEqual(await joinPage(i, joined), ['/cohost/']);
  const full = { ...joined, notice: 'Operator seats are full.' };
  assert.deepStrictEqual(await joinPage(i + '&room=1', full), ['LINK /rooms/control/#i=41']);
  assert.deepStrictEqual(await joinPage(i, full), ['LINK /cohost/']);
});

// ---------- 2 and 7: a room's presenter who is waiting

async function waiting() {
  const net = { offline: false, closed: false, kept: true };
  const p = presenter({ hash: '#483920', share: true, api: (method, at) => {
    if (at.startsWith('/api/questions/code/')) return net.closed ? [404, { ended: true, room: true }] : [200, { kind: 'presenter' }];
    if (at.endsWith('/mode')) return [200, { room: true }];
    if (at === '/api/stage/join') return [200, { knockId: 'k', presenterToken: 't' }];
    if (at.endsWith('/state')) return net.closed && !net.kept ? [404, {}] : [200, { host: 'live', ended: net.closed }];
    if (at.endsWith('/knock')) return net.offline ? [503, {}] : net.closed ? [404, {}] : [200, { state: 'pending' }];
    return [200, {}];
  } });
  await wait(60);
  p.el('roomName').value = 'Maya'; p.el('roomShare').click(); await wait(100);
  assert.strictEqual(p.el('roomTitle').textContent, 'Waiting for the host');
  return Object.assign(p, { net });
}

test('the room closing under a waiting presenter is said at once', async () => {
  for (const kept of [true, false]) {   // false: nobody was helping, so no state is kept
    const p = await waiting();
    Object.assign(p.net, { closed: true, kept }); await wait(2200);
    assert.strictEqual(p.up(), 'endedScreen', 'kept ' + kept);
    assert.strictEqual(p.el('endedTitle').textContent, 'This room has closed');
    assert.ok(p.calls.includes('CAPTURE STOPPED'));
    p.close();
  }
});

test('Greenroom out of reach is said after two misses, and goes by itself', async () => {
  const p = await waiting();
  p.net.offline = true; await wait(2200);
  assert.strictEqual(p.el('roomMsg').textContent, '', 'one miss says nothing');
  await wait(2100);
  assert.strictEqual(p.el('roomMsg').textContent, 'Can\u2019t reach Greenroom. Trying again.');
  p.net.offline = false; await wait(2200);
  assert.strictEqual(p.el('roomMsg').textContent, '');
  assert.strictEqual(p.el('roomTitle').textContent, 'Waiting for the host');
  assert.strictEqual(p.up(), 'room');
  p.close();
});

// ---------- 8: the words

test('a room’s ended code says so without "session"; everyday pages keep their words', () => {
  const home = require('../../short-link/site/home/rules.js'), pres = require('../../short-link/site/present/rules.js');
  const gone = (room) => ({ ended: true, ...(room ? { room: true } : {}) });
  for (const say of [(b) => home.errorFor(404, b), (b) => pres.codeProblem('team', 404, b)]) {
    assert.strictEqual(say(gone(true)), 'That code has ended.');
    assert.strictEqual(say(gone(false)), 'That session has ended. Ask the host for the new code.');
  }
  assert.strictEqual(require('../../short-link/site/ask/rules.js').CODE_ENDED, 'That code has ended.');
});

test('an old presenter link in a fresh tab says the room’s code has ended', async () => {
  for (const room of [true, false]) {
    const p = presenter({ hash: '#483920', api: (method, at) => (at.startsWith('/api/questions/code/') ? [404, { ended: true, ...(room ? { room: true } : {}) }] : [404, {}]) });
    await wait(60);
    assert.strictEqual(p.el('codeMsg').textContent, room ? 'That code has ended.' : 'That session has ended. Enter the new code from the host.');
    p.close();
  }
});
