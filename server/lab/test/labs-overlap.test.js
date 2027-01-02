'use strict';
// LA3: two bookings never overlap on one laptop, also with two servers running; and the pure rules.
const test = require('node:test');
const assert = require('node:assert/strict');
const L = require('../appsail/labs-rules');
const { makeLabsStore } = require('../appsail/labs-store');
const { fakeLib } = require('../../questions/test/helpers-lib');
const { world, lab, joined, must, HOUR } = require('./helpers-labs');

const held = (w) => w.data('LabBooking').filter((b) => b.state === 'held');
const noOverlap = (rows) => rows.forEach((a, i) => rows.slice(i + 1).forEach((b) => assert.ok(a.laptop !== b.laptop || !L.overlaps(a, b), 'two hold the same time')));

async function twoHosts(skew) {
  const w = await world();
  const place = await lab(w), a = await joined(w, place, 'A');
  // Only the owner and admins book at once (LA9).
  for (const name of ['lin', 'sam']) {
    must(await w.call('ada', 'POST', `/api/labs/${place}/people`, { email: name + '@example.com', role: 'admin' }));
    must(await w.call(name, 'POST', `/api/labs/${place}/accept`, {}));
  }
  const other = await w.server({ skew });
  const book = (server, who, starts, ends) => server.call(who, 'POST', `/api/labs/${place}/requests`, { laptops: [a.id], days: [{ starts, ends }] });
  return { w, other, book, place };
}

// The second server's clock ahead, level and behind: who is "first" by the clock must not let both in.
for (const skew of [-3000, 0, 3000]) {
  test(`two servers, one time: never both (the other clock ${skew} ms off)`, async () => {
    const { w, other, book } = await twoHosts(skew);
    try {
      let won = 0;
      for (let i = 0; i < 8; i++) {
        const starts = w.clock.now + (i + 1) * 3 * HOUR;
        const two = await Promise.all([book(w, 'lin', starts, starts + HOUR), book(other, 'sam', starts, starts + HOUR)]);
        const oks = two.filter((r) => r.status === 200).length;
        assert.ok(oks <= 1, 'both were told it is theirs');
        for (const r of two) if (r.status !== 200) assert.deepEqual([r.status, r.body.code], [409, 'taken']);
        won += oks;
      }
      assert.equal(held(w).length, won, 'the loser leaves nothing behind');
      noOverlap(held(w));
      if (!skew) assert.equal(won, 8, 'of two at once, the first keeps it');
    } finally { await w.close(); }
  });
}

test('a booking that ends when the next starts is not an overlap; one millisecond more is', async () => {
  const { w, other, book } = await twoHosts(0);
  try {
    const t = w.clock.now + HOUR;
    must(await book(w, 'lin', t, t + HOUR));
    must(await book(other, 'sam', t + HOUR, t + 2 * HOUR));
    must(await book(other, 'sam', t - HOUR / 2, t));
    assert.equal((await book(other, 'sam', t + 2 * HOUR - 1, t + 3 * HOUR)).status, 409);
    assert.equal((await book(w, 'lin', t - 1, t + 1)).status, 409);
    assert.equal(held(w).length, 3);
    // Two adjacent ones at once, on two servers.
    const both = await Promise.all([book(w, 'lin', t + 5 * HOUR, t + 6 * HOUR), book(other, 'sam', t + 6 * HOUR, t + 7 * HOUR)]);
    assert.deepEqual(both.map((r) => r.status), [200, 200]);
  } finally { await w.close(); }
});

test('two approvals of the same time on two servers hold it once', async () => {
  const { w, other, place } = await twoHosts(0);
  try {
    const a = w.data('LabLaptop')[0].laptop, at = `/api/labs/${place}/requests`, day = { starts: w.clock.now + HOUR, ends: w.clock.now + 2 * HOUR };
    w.data('LabMember').length = 1;   // only the owner: the others have to ask
    const one = must(await w.call('lin', 'POST', at, { laptops: [a], days: [day] })), two = must(await w.call('sam', 'POST', at, { laptops: [a], days: [day] }));
    const r = await Promise.all([w.call('ada', 'POST', `${at}/${one.request}/approve`, {}), other.call('ada', 'POST', `${at}/${two.request}/approve`, {})]);
    assert.equal(r.map((x) => must(x).held.length).reduce((x, y) => x + y), 1);
    assert.deepEqual(w.data('LabBooking').map((b) => b.state).sort(), ['asked', 'held']);
  } finally { await w.close(); }
});

test('a write that fails half way leaves no hold behind', async () => {
  const { lib } = fakeLib();
  let n = 0;
  const failing = { ...lib, insert: async (t, row) => { if (++n === 2) throw new Error('down'); return lib.insert(t, row); } };
  const v = makeLabsStore({ libFor: () => failing })({});
  const row = (from) => ({ booking: L.newId(), laptop: 'a'.repeat(32), starts: Date.now() + from * HOUR, ends: Date.now() + (from + 1) * HOUR });
  await assert.rejects(v.hold('a'.repeat(32), [row(1), row(3)]));
  assert.deepEqual(await lib.select('LabBooking', {}), []);
});

test('finished bookings are marked ended after two weeks, and no list reads them again', async () => {
  const w = await world();
  try {
    const place = await lab(w), a = await joined(w, place, 'A');
    must(await w.call('ada', 'POST', `/api/labs/${place}/requests`, { laptops: [a.id], days: [{ starts: w.clock.now, ends: w.clock.now + HOUR }] }));
    w.tick(15 * 24 * HOUR);
    must(await w.call('ada', 'GET', '/api/labs'));
    assert.equal(w.data('LabBooking')[0].state, 'ended');
  } finally { await w.close(); }
});

test('rules: roles, times and addresses', () => {
  const place = { owner_id: '1', owner_email: 'ada@example.com' }, now = 1000;
  assert.equal(L.roleOf(place, { user_id: '1', role: 'host' }), 'owner');
  assert.equal(L.roleOf(place, { user_id: '2', role: 'owner' }), 'admin', 'the lab says who owns it');
  assert.equal(L.roleOf(place, { user_id: '2', role: 'admin', until: 1 }), 'admin', 'no end date counts any more');
  assert.equal(L.roleOf(place, { user_id: '2', role: 'host' }), '', 'a host row is not there');
  assert.equal(L.freeAt([{ starts: 0, ends: 2000 }, { starts: 2000, ends: 3000 }, { starts: 3001, ends: 4000 }], now), 3000);
  assert.equal(L.freeAt([{ starts: 1001, ends: 2000 }], now), 0);
  assert.equal(L.memberEmail(' Lin@Example.com ', ['example.com']), 'lin@example.com');
  for (const e of ['lin@sub.example.com', 'lin@elsewhere.org', 'a\'b@example.com', 'lin', 4]) assert.equal(L.memberEmail(e, ['example.com']), '', String(e));
});
