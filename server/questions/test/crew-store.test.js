'use strict';
// crew-store.js (Phase 4b): the roster in the shared cache. Two stores on ONE memory cache stand for two instances.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeMemoryCache } = require('../appsail/live-cache');
const { makeCrewStore, toRecord, fromRecord } = require('../appsail/crew-store');

const mk = (clock = { t: 1000 }, cache = makeMemoryCache({ clock: () => clock.t, log: () => {} })) => ({ clock, cache, store: makeCrewStore({ cache, clock: () => clock.t }) });
const member = (id, over = {}) => ({ id, name: id, kind: 'desktop', label: id, role: 'moderator', state: 'allowed', owner: false, userId: '', email: '', userName: '', tokenHashes: ['h-' + id], joinedAt: 1, at: 1, removed: false, ...over });

test('create then list: one key per member and an index; tokens resolve to {sk, crewId}', async () => {
  const { store, cache } = mk();
  await store.create('s1', member('a'));
  await store.create('s1', member('b', { joinedAt: 2 }));
  assert.deepEqual((await store.list('s1')).map((m) => [m.id, m.rev]), [['a', 1], ['b', 1]]);
  assert.deepEqual(Object.keys((await cache.get('cr:s1')).ids).sort(), ['a', 'b']);
  assert.deepEqual(await store.byToken('h-b'), { sk: 's1', crewId: 'b' });
  assert.equal(await store.byToken('nope'), null);
});

test('update bumps rev; addToken adds a ct and keeps at most 20 hashes', async () => {
  const { store } = mk();
  await store.create('s1', member('a'));
  assert.equal((await store.update('s1', 'a', (m) => ({ ...m, role: 'operator' }))).rev, 2);
  for (let i = 0; i < 25; i++) await store.addToken('s1', 'a', 't' + i);
  const a = await store.get('s1', 'a');
  assert.equal(a.tokenHashes.length, 20);
  assert.equal(a.tokenHashes[19], 't24');
  assert.deepEqual(await store.byToken('t24'), { sk: 's1', crewId: 'a' });
  assert.equal(await store.update('s1', 'ghost', (m) => m), null);
});

test('remove is a tombstone: the member reads removed and every token stops resolving', async () => {
  const { store } = mk();
  await store.create('s1', member('a', { tokenHashes: ['x', 'y'] }));
  await store.remove('s1', 'a');
  const a = await store.get('s1', 'a');
  assert.equal(a.removed, true);
  assert.equal(a.rev, 2);
  assert.equal(await store.byToken('x'), null);
  assert.equal((await store.list('s1')).length, 1, 'still listed, so readers learn of the removal');
});

test('the local token answer lasts 10 s and the crew hint (invalidate) drops it', async () => {
  const { store, cache, clock } = mk();
  await store.create('s1', member('a'));
  assert.ok(await store.byToken('h-a'));
  await cache.del('ct:h-a');
  assert.ok(await store.byToken('h-a'), 'kept in this process');
  store.invalidate('s1');
  assert.equal(await store.byToken('h-a'), null);
  await store.create('s1', member('b'));
  assert.ok(await store.byToken('h-b'));
  await cache.del('ct:h-b'); clock.t += 11000;
  assert.equal(await store.byToken('h-b'), null, 'read again after 10 s');
});

test('putIfNewer: an older write of a member never replaces a newer one', async () => {
  const { store, cache } = mk();
  await store.create('s1', member('a'));
  await store.update('s1', 'a', (m) => ({ ...m, name: 'new' }));
  assert.equal(await cache.putIfNewer('cm:s1:a', { ...member('a'), name: 'old', rev: 1 }, { ttlHours: 1 }), false);
  assert.equal((await store.get('s1', 'a')).name, 'new');
});

test('enforceSeats: the later joiner is the one beyond the cap; the owner and a moderator never count', async () => {
  const { store } = mk();
  await store.create('s1', member('own', { role: 'operator', owner: true, joinedAt: 1 }));
  await store.create('s1', member('m', { role: 'moderator', joinedAt: 2 }));
  await store.create('s1', member('o1', { role: 'operator', joinedAt: 3 }));
  await store.create('s1', member('o3', { role: 'operator', joinedAt: 5 }));
  await store.create('s1', member('o2', { role: 'operator', joinedAt: 4 }));
  assert.equal((await store.enforceSeats('s1', 'o1', 2)).demoted, false);
  assert.equal((await store.enforceSeats('s1', 'o2', 2)).demoted, false);
  const r = await store.enforceSeats('s1', 'o3', 2);
  assert.equal(r.demoted, true);
  assert.equal((await store.get('s1', 'o3')).role, 'moderator');
  assert.equal((await store.enforceSeats('s1', 'o3', 2)).demoted, false, 'no longer an operator: nothing to do');
});

test('enforceSeats: equal joinedAt is broken by crewId, the same order on every instance', async () => {
  const c = mk();
  const other = makeCrewStore({ cache: c.cache, clock: () => c.clock.t });
  for (const id of ['c', 'a', 'b']) await c.store.create('s1', member(id, { role: 'operator', joinedAt: 7 }));
  assert.equal((await other.enforceSeats('s1', 'a', 2)).demoted, false);
  assert.equal((await c.store.enforceSeats('s1', 'b', 2)).demoted, false);
  assert.equal((await other.enforceSeats('s1', 'c', 2)).demoted, true);
});

test('three operators joining at once through two stores: two stay, one is demoted', async () => {
  const c = mk();
  const A = makeCrewStore({ cache: c.cache, clock: () => c.clock.t, settleMs: 5 }), B = makeCrewStore({ cache: c.cache, clock: () => c.clock.t, settleMs: 5 });
  const join = async (st, id, at) => { await st.create('s1', member(id, { role: 'operator', joinedAt: at })); return (await st.enforceSeats('s1', id, 2)).demoted; };
  const demoted = await Promise.all([join(A, 'p', 1), join(B, 'q', 2), join(A, 'r', 3)]);
  assert.deepEqual(demoted, [false, false, true]);
  assert.deepEqual((await A.list('s1')).map((m) => m.role), ['operator', 'operator', 'moderator']);
});

test('two members created at once on two stores both end up in the index (read back and write again)', async () => {
  const c = mk();
  const B = makeCrewStore({ cache: c.cache, clock: () => c.clock.t });
  await Promise.all([c.store.create('s1', member('a')), B.create('s1', member('b'))]);
  assert.deepEqual((await c.store.list('s1')).map((m) => m.id).sort(), ['a', 'b']);
});

test('heal puts a member the index lost back', async () => {
  const { store, cache } = mk();
  await store.create('s1', member('a'));
  await cache.put('cr:s1', { ids: {} }, { ttlHours: 1 });   // a racing writer dropped it
  assert.equal((await store.list('s1')).length, 0);
  await store.heal('s1', await store.get('s1', 'a'));
  assert.equal((await store.list('s1')).length, 1);
});

test('purge removes the members, the index and the tokens; renew keeps them past the first expiry', async () => {
  const { store, cache, clock } = mk();
  await store.create('s1', member('a'));
  clock.t += 11 * 3600000;
  assert.equal(await store.renew('s1'), 1);
  clock.t += 11 * 3600000;
  assert.equal((await store.list('s1')).length, 1, 'renewed 11 h in: alive at 22 h');
  assert.equal(await store.purge('s1'), 1);
  assert.equal(await cache.get('cr:s1'), null);
  assert.equal(await cache.get('ct:h-a'), null);
  assert.deepEqual(await store.list('s1'), []);
});

test('toRecord and fromRecord round-trip a working copy', () => {
  const k = { id: 'a', name: 'Ana', kind: 'phone', label: 'Ana (phone)', tokenHash: 'h1', moreHashes: ['h2'], state: 'allowed', at: 5, joinedAt: 4, role: 'operator', owner: true, user: { id: 9, email: 'a@x.org', name: 'Ana' }, rate: {} };
  const r = toRecord(k, 3);
  assert.deepEqual(r.tokenHashes, ['h1', 'h2']);
  assert.equal(r.userId, '9');
  const back = fromRecord(r, () => ({ polls: [] }));
  assert.deepEqual([back.tokenHash, back.moreHashes, back.owner, back.user, back.rev], ['h1', ['h2'], true, { id: '9', email: 'a@x.org', name: 'Ana' }, 3]);
  assert.deepEqual(back.rate, { polls: [] });
});

test('a cache that answers misses and false (live-cache.js on a failure) leaves an empty roster', async () => {
  const cache = { get: async () => null, put: async () => false, putIfNewer: async () => false, del: async () => false };
  const store = makeCrewStore({ cache });
  assert.deepEqual(await store.list('s1'), []);
  assert.equal(await store.byToken('h'), null);
});
