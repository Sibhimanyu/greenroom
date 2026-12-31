'use strict';
// Day 21: joining on the web. The real present.js runs against a pretend document and service (page-harness.js), so what a
// person would see is what is asserted.
const test = require('node:test');
const assert = require('node:assert');
const { presenter } = require('./page-harness.js');

// A tab that presented in an earlier room (111111) and now opens a new code (483920).
const oldRoom = (knock, room = true) => presenter({
  hash: '#483920', session: { 'gr.intab': '1', 'gr.ptoken': JSON.stringify({ code: '111111', token: 'old' }) },
  api: (method, path) => {
    if (path === '/api/stage/111111/knock') return knock === 'allowed' ? [200, { state: 'allowed' }, 80] : [404, {}, 80];
    if (path.endsWith('/mode')) return [200, room ? { mode: 'share', room: true } : { mode: 'share' }, 5];
    if (path.startsWith('/api/questions/code/')) return [200, { kind: 'presenter' }];
    return [200, { state: 'pending', knockId: 'k', presenterToken: 't' }];
  },
});

for (const knock of ['gone', 'allowed']) for (const room of [true, false]) {
  test(`a token kept from an earlier room (${knock}) never takes the new ${room ? 'room' : 'session'}'s screen away`, async () => {
    const p = oldRoom(knock, room);
    const seen = await p.watch(400);
    p.close();
    assert.ok(!seen.includes('codeScreen'), seen.join(' > '));
    assert.strictEqual(p.location.hash, '#483920');
    assert.ok(!p.calls.some((c) => c.includes('111111')), p.calls.join(' | '));
    assert.ok(!(p.session.getItem('gr.ptoken') || '').includes('"old"'), 'the old token is dropped');
  });
}

test('the audience screen, first time: the one line says the browser will ask', () => {
  const Rules = require('../../short-link/site/present/rules.js');
  const facts = { can: true, want: true, whole: true, second: true, platform: 'mac' };
  assert.strictEqual(Rules.bigMoment({ ...facts, allowed: false }).line, 'Your browser asks once. Press Allow.');
  assert.notStrictEqual(Rules.bigMoment(facts).line, 'Your browser asks once. Press Allow.');
});

// The service for one code: 483920, a room or an everyday session; 111111 is for asking; anything else is unknown.
const service = (more = {}) => (method, path) => {
  if (more[path]) return more[path](method);
  if (path === '/api/questions/code/483920') return [200, { kind: 'presenter' }];
  if (path === '/api/questions/code/111111') return [200, { kind: 'audience' }];
  if (path.startsWith('/api/questions/code/')) return [404, {}];
  if (path === '/api/stage/483920/mode') return [200, { mode: 'share', room: true }, 5];
  if (path === '/api/stage/join') return [200, { knockId: 'k', presenterToken: 't' }];
  if (path === '/api/stage/483920/knock') return [200, { state: 'pending' }];
  return [404, {}];
};

test('a wrong code is said under the boxes and stays typed', async () => {
  const p = presenter({ api: service() });
  await p.wait(30); p.enter('999999'); await p.wait(80); p.close();
  assert.strictEqual(p.up(), 'codeScreen');
  assert.match(p.el('codeMsg').textContent, /not valid/);
  assert.strictEqual(p.typed(), '999999');
});

test('a late answer for an earlier code changes nothing', async () => {
  const p = presenter({ api: service({ '/api/questions/code/999999': () => [404, {}, 150] }) });
  await p.wait(30); p.enter('999999'); await p.wait(10); p.enter('483920');
  const seen = await p.watch(300); p.close();
  assert.strictEqual(seen[seen.length - 1], 'room', seen.join(' > '));
  assert.strictEqual(p.el('codeMsg').textContent, '');
  assert.strictEqual(p.location.hash, '#483920');
});

test('the name is asked once: the code screen has no name field, and a kept name fills the next screen', async () => {
  const p = presenter({ local: { 'gr.name': 'Maya' }, api: service() });
  await p.wait(30);
  assert.strictEqual(p.el('pname').hidden || p.el('pname').value === '', true);
  p.enter('483920'); await p.wait(120); p.close();
  assert.strictEqual(p.up(), 'room');
  assert.strictEqual(p.el('roomTitle').textContent, 'What\u2019s your name?');
  assert.strictEqual(p.el('roomName').value, 'Maya');
});

test('reload while waiting: no name question, and no second knock', async () => {
  const kept = { 'gr.name': 'Maya', 'gr.knock': JSON.stringify({ code: '483920', name: 'Maya', token: 't', at: Date.now(), tab: 'x' }) };
  const p = presenter({ hash: '#483920', session: { 'gr.intab': '1' }, local: kept, share: true, api: service() });
  await p.wait(150);
  assert.strictEqual(p.up(), 'room');
  assert.strictEqual(p.el('roomTitle').textContent, 'Share your screen again');
  assert.strictEqual(p.el('roomField').hidden, true);
  p.el('roomShare').click(); await p.wait(150); p.close();
  assert.strictEqual(p.el('roomTitle').textContent, 'Waiting for the host');
  assert.ok(!p.calls.includes('POST /api/stage/join'), p.calls.join(' | '));
});

test('old addresses: /present/#CODE lands on that code\u2019s name screen, never the code form', async () => {
  for (const [room, want] of [[true, 'room'], [false, 'start']]) {
    const p = presenter({ hash: '#483920', api: service({ '/api/stage/483920/mode': () => [200, room ? { mode: 'share', room: true } : { mode: 'share' }, 5] }) });
    const seen = await p.watch(300); p.close();
    assert.strictEqual(seen[seen.length - 1], want, seen.join(' > '));
    assert.ok(!seen.includes('codeScreen'), seen.join(' > '));
  }
});

test('a room that is sharing says in words when the picture is lost', () => {
  const Rules = require('../../short-link/site/present/rules.js');
  const room = { shown: false, taken: false };
  assert.strictEqual(Rules.roomShareView({ room }).title, 'You\u2019re sharing your screen');
  const lost = Rules.roomShareView({ room, lost: true });
  assert.deepStrictEqual([lost.title, lost.line, lost.button], ['Reconnecting\u2026', 'Your screen is not getting through. Keep this page open.', 'Stop sharing']);
});
