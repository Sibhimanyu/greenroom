'use strict';
// What two server instances over the same tables agree on: a signature used once, a lock by name, and notes both keep.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { world, lab, joined } = require('./helpers-labs');
const { makeShared, STALE_MS, RENEW_MS } = require('../appsail/lab-shared');
const { makeLib, makeMemory } = require('../appsail/libstore');
const { makeStore } = require('../appsail/store');
const { makeTables } = require('../appsail/tables');
const { makeFakeDatastore } = require('../../questions/test/fake-datastore');


// The lib of one instance over a shared fake Data Store.
function libOver(fake) {
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  return makeLib({ backend: store.lib, memory: makeMemory() });
}

test('a lock is marked while its work runs, and no longer once it ends or fails', async () => {
  const fake = makeFakeDatastore({ unique: { LabLiveSlot: ['slot'] } });
  let now = 1000000;
  const ticks = new Set();   // what runs each time RENEW_MS passes
  const every = (fn, ms) => { assert.equal(ms, RENEW_MS); ticks.add(fn); return () => ticks.delete(fn); };
  const pass = async (ms) => { for (let t = 0; t < ms; t += RENEW_MS) { now += RENEW_MS; for (const fn of ticks) await fn(); } };
  const one = makeShared({ clock: () => now, every }), two = makeShared({ clock: () => now, every, wait: async () => {} });
  const a = libOver(fake), b = libOver(fake);
  for (const ends of ['well', 'badly']) {
    let finish;
    const long = one.holding(a, 'z', () => new Promise((ok, no) => { finish = ends === 'well' ? ok : () => no(new Error('broke')); }));
    while (!finish) await new Promise((r) => setImmediate(r));
    await pass(5 * STALE_MS);
    assert.equal(fake.data.LabLiveSlot[0].at_ms, now);
    await assert.rejects(two.holding(b, 'z', async () => {}), { code: 'locked' }, 'long work is not taken for a stopped instance');
    finish();
    await (ends === 'well' ? long : assert.rejects(long, /broke/));
    assert.deepEqual([ticks.size, fake.data.LabLiveSlot.length], [0, 0], ends);
  }
});

for (const unique of [true, false]) {
  test('a key is used once and a name held by one, across instances' + (unique ? '' : ', also without the unique column'), async () => {
    const fake = makeFakeDatastore({ unique: unique ? { LabLiveSlot: ['slot'] } : {} });
    let now = 1000000;
    const one = makeShared({ clock: () => now, every: () => () => {} }), two = makeShared({ clock: () => now, wait: async () => { await new Promise((r) => setTimeout(r, 5)); now += 1000; } });
    const a = libOver(fake), b = libOver(fake);
    assert.equal(await one.once(a, 'k1', 60000), true);
    assert.equal(await two.once(b, 'k1', 60000), false);
    assert.equal(await two.once(b, 'k2', 60000), true);
    assert.equal((fake.data.LabLiveSlot || []).length, 2, 'the refused one leaves nothing');

    const order = [];
    let release;
    const first = one.holding(a, 'x', () => new Promise((r) => { order.push('one in'); release = r; }));
    while (!release) await new Promise((r) => setImmediate(r));
    const second = two.holding(b, 'x', async () => order.push('two in'));
    await new Promise((r) => setTimeout(r, 20));
    order.push('one out'); release();
    await Promise.all([first, second]);
    assert.deepEqual(order, ['one in', 'one out', 'two in']);

    // One that stopped while holding is taken over once it is old; before that the other is refused.
    const stuck = one.holding(a, 'y', () => new Promise(() => {}));
    stuck.catch(() => {});
    await new Promise((r) => setTimeout(r, 20));
    await assert.rejects(two.holding(b, 'y', async () => {}), { code: 'locked' });
    now += STALE_MS;
    assert.equal(await two.holding(b, 'y', async () => 'taken'), 'taken');

    // Used signatures that ran out are cleared away.
    now += 10 * 60000;
    await one.once(a, 'k3', 60000);
    assert.equal(fake.data.LabLiveSlot.filter((r) => r.live_id === 'nonce').length, 1);
  });
}

test('a laptop’s signed call played again at another server is refused; its polls are remembered by one server only', async () => {
  const w = await world();
  try {
    const l = await joined(w, await lab(w), 'A'), id = l.id;
    const two = await w.server();
    for (const [what, body] of [['here', { laptop: id }], ['asleep', { laptop: id }]]) {
      const sent = l.sign(what, body);
      assert.equal((await l.post(sent)).status, 200, what);
      assert.deepEqual([(await l.post(sent, two)).body.code, (await l.post(sent)).body.code], ['replay', 'replay'], what);
    }
    const before = w.data('LabLiveSlot').length;
    const poll = l.sign('live', { laptop: id });
    assert.equal((await l.post(poll)).status, 200);
    assert.equal((await l.post(poll)).body.code, 'replay');
    assert.equal(w.data('LabLiveSlot').length, before, 'a poll writes nothing');
  } finally { await w.close(); }
});
