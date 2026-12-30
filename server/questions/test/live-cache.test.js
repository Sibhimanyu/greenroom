'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { makeLiveCache, makeMemoryCache, MAX_BYTES } = require('../appsail/live-cache');
const { makeFakeSegment } = require('./fake-cache');
const instance = require('../appsail/instance');

const quiet = () => {};
function setup(opts = {}) {
  const t = { now: 1_000_000 };
  const clock = () => t.now;
  const seg = makeFakeSegment({ clock });
  const c = makeLiveCache({ segment: seg, clock, log: quiet, ...opts });
  return { t, seg, c, clock };
}

test('get/put round trip; the TTL is always a positive whole number of hours', async () => {
  const { seg, c } = setup();
  assert.equal(await c.put('a', { x: 1 }, { ttlHours: 12 }), true);
  assert.equal(await c.put('b', { x: 2 }), true);            // none given: still passed
  assert.equal(await c.put('c', 1, { ttlHours: 0.2 }), true); // rounds up, never 0
  await c.putIfNewer('d', { rev: 1 }, { ttlHours: 3 });
  await c.mergeMap('e', 'k', { at: 1 }, { ttlHours: 2 });
  await c.claim('f', 'me', { ttlHours: 1, settleMs: 0 });
  assert.deepEqual(await c.get('a'), { x: 1 });
  for (const p of seg.puts) assert.ok(Number.isInteger(p.expiry) && p.expiry >= 1, `${p.key} expiry ${p.expiry}`);
  assert.equal(seg.puts.find((p) => p.key === 'a').expiry, 12);
});

test('a deleted or never-written key is a miss (null), also when the SDK throws not-found', async () => {
  const { seg, c } = setup();
  await c.put('k', { a: 1 }, { ttlHours: 1 });
  await c.del('k');
  assert.equal(await c.get('k'), null);
  seg.missAsError = true;
  assert.equal(await c.get('never'), null);
  assert.equal(await c.healthy(), true);   // a miss is not a failure
});

test('values over 5 MB are refused and logged, small ones pass', async () => {
  const logs = [];
  const { c } = setup({ log: (m) => logs.push(m) });
  assert.equal(await c.put('big', 'x'.repeat(MAX_BYTES + 1), { ttlHours: 1 }), false);
  assert.equal(await c.get('big'), null);
  assert.ok(logs.some((l) => /5 MB/.test(l)));
});

test('putIfNewer writes only a higher rev', async () => {
  const { c } = setup();
  assert.equal(await c.putIfNewer('s', { rev: 2, v: 'a' }, { ttlHours: 1 }), true);
  assert.equal(await c.putIfNewer('s', { rev: 1, v: 'old' }, { ttlHours: 1 }), false);
  assert.equal(await c.putIfNewer('s', { rev: 2, v: 'same' }, { ttlHours: 1 }), false);
  assert.equal(await c.putIfNewer('s', { rev: 3, v: 'b' }, { ttlHours: 1 }), true);
  assert.equal((await c.get('s')).v, 'b');
  assert.equal(await c.putIfNewer('t', { seq: 1 }, { ttlHours: 1, field: 'seq' }), true);
  assert.equal(await c.putIfNewer('t', { seq: 0 }, { ttlHours: 1, field: 'seq' }), false);
});

test('mergeMap: last write wins per entry, old entries age out', async () => {
  const { t, c } = setup();
  const opt = { ttlHours: 1, maxAgeMs: 15000 };
  await c.mergeMap('m', 'a', { n: 1, at: t.now }, opt);
  await c.mergeMap('m', 'b', { n: 2, at: t.now }, opt);
  t.now += 10000;
  let m = await c.mergeMap('m', 'a', { n: 3, at: t.now }, opt);
  assert.equal(m.a.n, 3);
  assert.equal(m.b.n, 2);
  m = await c.mergeMap('m', 'a', { n: 0, at: t.now - 5000 }, opt);   // an older write loses
  assert.equal(m.a.n, 3);
  t.now += 10000;   // b is now 20 s old
  m = await c.mergeMap('m', 'a', { n: 4, at: t.now }, opt);
  assert.deepEqual(Object.keys(m), ['a']);
  assert.deepEqual(Object.keys(await c.get('m')), ['a']);
});

test('claim: two owners racing, exactly one holds it; a held claim is refused', async () => {
  const { c } = setup();
  const [a, b] = await Promise.all([c.claim('rx', 'A', { ttlHours: 1, settleMs: 5 }), c.claim('rx', 'B', { ttlHours: 1, settleMs: 5 })]);
  assert.equal(a !== b, true, `A=${a} B=${b}`);
  const winner = a ? 'A' : 'B';
  assert.equal((await c.get('rx')).owner, winner);
  assert.equal(await c.claim('rx', a ? 'B' : 'A', { ttlHours: 1, settleMs: 0 }), false);
  assert.equal(await c.claim('rx', winner, { ttlHours: 1, settleMs: 0 }), true);   // the holder may renew
});

test('a timeout counts as a failure and is answered from the fallback', async () => {
  const { seg, c } = setup({ timeoutMs: 20 });
  seg.hang = true;
  assert.equal(await c.put('k', { v: 1 }, { ttlHours: 1 }), true);   // went to the fallback
  assert.deepEqual(await c.get('k'), { v: 1 });
});

test('breaker: opens after 5 failures, serves from memory, half-opens after 10 s and closes on success', async () => {
  const { t, seg, c } = setup();
  seg.failing = true;
  for (let i = 0; i < 5; i++) await c.put(`k${i}`, i, { ttlHours: 1 });
  assert.equal(await c.healthy(), false);
  const calls = seg.calls;
  assert.equal(await c.put('m', { a: 1 }, { ttlHours: 1 }), true);
  assert.deepEqual(await c.get('m'), { a: 1 });   // memory fallback, same interface
  assert.equal(await c.putIfNewer('r', { rev: 1 }, { ttlHours: 1 }), true);
  assert.equal(seg.calls, calls, 'no remote call while open');
  t.now += 10001;                                   // half-open: one trial
  seg.failing = true;
  await c.get('x');
  assert.equal(seg.calls, calls + 1);
  assert.equal(await c.healthy(), false, 'a failed trial reopens it');
  t.now += 10001;
  seg.failing = false;
  assert.equal(await c.put('ok', { z: 1 }, { ttlHours: 1 }), true);
  assert.equal(await c.healthy(), true);
  assert.deepEqual(await c.get('ok'), { z: 1 });
  assert.ok(seg.puts.some((p) => p.key === 'ok'));
});

test('writes made while the breaker was open are replayed into the real cache on recovery (and a delete made then is replayed too); another client reads them', async () => {
  const { t, seg, c } = setup();
  const other = makeLiveCache({ segment: seg, clock: () => t.now, log: () => {} });
  await c.put('keep', { v: 1 }, { ttlHours: 2 }); await c.put('gone', { v: 2 }, { ttlHours: 2 });
  seg.failing = true;
  for (let i = 0; i < 5; i++) await c.get('x' + i);   // five failures: open
  assert.equal(await c.healthy(), false);
  await c.put('ml:1', { id: 'a1' }, { ttlHours: 1 }); await c.put('ml:2', { id: 'a2' }, { ttlHours: 1 }); await c.del('gone');
  assert.equal(c.pending(), 3);
  assert.equal(await other.get('ml:1'), null, 'invisible to others while it is only in this process');
  seg.failing = false; t.now += 10001;
  await c.get('anything');   // the trial succeeds: the breaker closes and the replay starts
  for (let i = 0; i < 10 && c.pending(); i++) await new Promise((r) => setImmediate(r));
  assert.equal(c.pending(), 0);
  assert.deepEqual(await other.get('ml:1'), { id: 'a1' }); assert.deepEqual(await other.get('ml:2'), { id: 'a2' });
  assert.equal(await other.get('gone'), null, 'the delete was replayed'); assert.deepEqual(await other.get('keep'), { v: 1 });
  assert.ok(seg.puts.filter((p) => p.key === 'ml:1').every((p) => Number.isInteger(p.expiry) && p.expiry >= 1), 'a replayed write keeps a whole-hour TTL');
});

test('a success resets the failure count (only consecutive failures open it)', async () => {
  const { seg, c } = setup();
  for (let r = 0; r < 3; r++) {
    seg.failing = true;
    for (let i = 0; i < 4; i++) await c.get('x');
    seg.failing = false;
    await c.get('x');
  }
  assert.equal(await c.healthy(), true);
});

test('no SDK context: serves from memory and reports unhealthy', async () => {
  const c = makeLiveCache({ segment: 'greenroom-live', sdkFor: () => null, log: quiet });
  assert.equal(await c.put('k', { a: 1 }, { ttlHours: 1 }), true);
  assert.deepEqual(await c.get('k'), { a: 1 });
  assert.equal(await c.healthy(), false);
});

test('segment name + sdkFor builds the segment through app.cache().segment(name)', async () => {
  const seg = makeFakeSegment();
  const seen = [];
  const c = makeLiveCache({ segment: 'greenroom-live', sdkFor: () => ({ cache: () => ({ segment: (n) => { seen.push(n); return seg; } }) }), log: quiet });
  await c.put('k', 1, { ttlHours: 2 });
  assert.deepEqual(seen, ['greenroom-live']);
  assert.equal(seg.puts[0].expiry, 2);
});

test('memory cache: same interface, TTL in hours on the injected clock', async () => {
  const t = { now: 0 };
  const c = makeMemoryCache({ clock: () => t.now });
  await c.put('k', { a: 1 }, { ttlHours: 1 });
  assert.deepEqual(await c.get('k'), { a: 1 });
  t.now += 3600001;
  assert.equal(await c.get('k'), null);
  assert.equal(await c.putIfNewer('r', { rev: 1 }, { ttlHours: 1 }), true);
  assert.equal(await c.claim('x', 'A', { ttlHours: 1, settleMs: 0 }), true);
  assert.equal(await c.claim('x', 'B', { ttlHours: 1, settleMs: 0 }), false);
  assert.equal(await c.healthy(), true);
});

test('instance: id is short and key-safe; draining toggles', () => {
  assert.match(instance.instanceId, /^[^.:]{1,20}$/);
  assert.equal(instance.draining, false);
  instance.setDraining(true);
  assert.equal(instance.isDraining(), true);
  instance.draining = false;
  assert.equal(instance.isDraining(), false);
});

test('makeApp exposes modules.liveCache: injected, memory by default', async () => {
  const { makeApp } = require('../appsail/server-app');
  const injected = makeMemoryCache();
  const a = makeApp({ storeFor: () => ({}), liveCache: injected, env: {} });
  assert.equal(a.modules.liveCache, injected);
  a.stop();
  const b = makeApp({ storeFor: () => ({}), env: {} });
  assert.equal(await b.modules.liveCache.put('k', 1, { ttlHours: 1 }), true);
  b.stop();
});

test('a key longer than the Catalyst Cache takes is stored under a short one, and read back by another instance', async () => {
  const { slot, MAX_KEY } = require('../appsail/live-cache');
  const seg = makeFakeSegment();
  const a = makeLiveCache({ segment: seg, log: () => {} }), b = makeLiveCache({ segment: seg, log: () => {} });
  const room = 'rh:12345678901234567:0F0E0D0C-0B0A-4908-8706-050403020100', token = 'ct:' + 'a'.repeat(64);
  for (const k of [room, token]) {
    assert.equal(await a.put(k, { k }, { ttlHours: 1 }), true);
    assert.deepEqual(await b.get(k), { k });
    assert.deepEqual(await b.ask(k), { known: true, value: { k } });
    assert.ok(slot(k).length <= MAX_KEY);
  }
  assert.equal(a.pending(), 0);
  assert.ok(await a.mergeMap(room + ':x', 'p', { at: 1 }, { ttlHours: 1 }));
  assert.ok((await b.get(room + ':x')).p);
  await a.del(room);
  assert.equal(await b.get(room), null);
  assert.notEqual(slot(room), slot(room.replace(/0$/, '1')));
  assert.equal(slot('cm:short:1'), 'cm:short:1');
  assert.equal(slot('x'.repeat(MAX_KEY)), 'x'.repeat(MAX_KEY));
});
