'use strict';
// room-store.js: the shared half of a room over live-cache.js (rm, rc, rh, rx, re).
const test = require('node:test');
const assert = require('node:assert');
const { makeMemoryCache } = require('../appsail/live-cache');
const { makeRoomStore } = require('../appsail/room-store');

function world() {
  const w = { now: 1_000_000 };
  const cache = makeMemoryCache({ clock: () => w.now, log: () => {} });
  w.cache = cache;
  w.store = (id = 'A') => makeRoomStore({ cache, clock: () => w.now, instanceId: id, settleMs: 5 });
  return w;
}
const META = { key: 'abc123', code: '111111', codes: ['111111'], audienceCode: '222222', hostHash: 'h', expiresAt: 9e12, ownerControl: true, epoch: 5 };

test('meta: rm by session key, rc aliases for every code, byCode finds it, delRoom removes all', async () => {
  const w = world(); const rs = w.store();
  await rs.putMeta('abc123', META);
  assert.deepEqual(await rs.meta('abc123'), META);
  assert.equal(await rs.skOf('111111'), 'abc123');
  assert.equal(await rs.skOf('222222'), 'abc123', 'the audience code too');
  assert.equal((await rs.byCode('111111')).meta.hostHash, 'h');
  await rs.addCode('abc123', '333333');
  assert.equal((await rs.byCode('333333')).meta.code, '333333');
  assert.ok((await rs.meta('abc123')).codes.includes('111111'));
  await rs.delRoom('abc123', ['111111', '222222', '333333']);
  assert.equal(await rs.byCode('111111'), null);
  assert.equal(await rs.meta('abc123'), null);
  assert.equal(await rs.byCode(''), null);
});

test('meta: a 12 h TTL, so it is gone after 13 h and renewed by a new put', async () => {
  const w = world(); const rs = w.store();
  await rs.putMeta('abc123', META);
  w.now += 11 * 3600000; await rs.putMeta('abc123', META);
  w.now += 11 * 3600000;
  assert.ok(await rs.meta('abc123'), 'renewed');
  w.now += 2 * 3600000;
  assert.equal(await rs.meta('abc123'), null);
});

test('host liveness: max-merge, at most one write per 2 s per instance, lost clears when seen again', async () => {
  const w = world(); const rs = w.store('A'); const rb = w.store('B');
  assert.equal(await rs.host('abc123'), null);
  assert.equal(await rs.seen('abc123', 1000), true);
  assert.equal(await rs.seen('abc123', 2999), false, 'within 2 s: not written');
  assert.equal(await rs.seen('abc123', 3000), true);
  assert.equal((await rs.host('abc123')).seenAt, 3000);
  await rb.seen('abc123', 2000);
  assert.equal((await rs.host('abc123')).seenAt, 3000, 'an older call never lowers it');
  await rs.markLost('abc123', 30000);
  const lost = await rs.host('abc123');
  assert.deepEqual([lost.lost, lost.seenAt, lost.lostAt], [true, 3000, 30000]);
  assert.equal(await rs.seen('abc123', 40000, { force: true }), true);
  assert.equal((await rs.host('abc123')).lost, false);
});

test('end claim: exactly one of several instances wins, and the winner keeps it', async () => {
  const w = world();
  const stores = ['A', 'B', 'C'].map((id) => w.store(id));
  const won = await Promise.all(stores.map((s, i) => s.claimEnd('abc123', 'inst' + i)));
  assert.equal(won.filter(Boolean).length, 1);
  assert.equal(await stores[won.indexOf(true)].claimEnd('abc123', 'inst' + won.indexOf(true)), true);
});

test('ended answer: kept 24 h under every code, gone after', async () => {
  const w = world(); const rs = w.store();
  await rs.putEnded(['111111', '222222', ''], { at: 1, crew: [{ id: 'c' }], state: { ended: true } });
  assert.deepEqual((await rs.ended('222222')).crew, [{ id: 'c' }]);
  await rs.delEnded('222222');
  assert.equal(await rs.ended('222222'), null);
  w.now += 25 * 3600000;
  assert.equal(await rs.ended('111111'), null);
});
