'use strict';
// mail-store.js (Phase 4c): the mailbox in the shared cache. Several stores on ONE memory cache stand for several instances.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeMemoryCache } = require('../appsail/live-cache');
const { makeMailStore, slotOf } = require('../appsail/mail-store');

const mk = (clock = { t: 1700000000000 }, cache = makeMemoryCache({ clock: () => clock.t, log: () => {} })) => ({
  clock, cache, inst: (id, o = {}) => makeMailStore({ cache, clock: () => clock.t, instanceId: id, settleMs: 300, ...o }),
});

test('seq: unique per instance, strictly rising, a number below 2^53, and different instances never collide', async () => {
  const { inst } = mk();
  const a = inst('instA'), b = inst('instB');
  assert.notEqual(slotOf('instA'), slotOf('instB'));
  const seqs = [];
  for (let i = 0; i < 5; i++) { seqs.push(a.nextSeq(1700000000000)); seqs.push(b.nextSeq(1700000000000)); }
  assert.equal(new Set(seqs).size, 10);
  for (const s of seqs) assert.ok(Number.isSafeInteger(s) && s < 2 ** 53);
  assert.ok(seqs.filter((_, i) => i % 2 === 0).every((s, i, l) => i === 0 || s > l[i - 1]));
});

test('a message sent by one instance is read by another, in seq order, once settled', async () => {
  const { inst, clock } = mk();
  const a = inst('instA'), b = inst('instB');
  await a.send('s1', { to: 'host', type: 'action', data: { n: 1 } });
  clock.t += 10;
  await b.send('s1', { to: 'host', type: 'action', data: { n: 2 } });
  clock.t += 10;
  await a.send('s1', { to: 'host', type: 'knock', data: { n: 3 } });
  const young = await inst('instC').read('s1', { to: 'host' });
  assert.equal(young.items.length, 0, 'inside the settle window nothing is handed out');
  assert.ok(young.later > 0);
  clock.t += 400;
  const r = await inst('instC').read('s1', { to: 'host' });
  assert.deepEqual(r.items.map((m) => m.data.n), [1, 2, 3]);
  assert.equal(r.later, 0);
  const after = await inst('instC').read('s1', { to: 'host', after: r.items[1].seq });
  assert.deepEqual(after.items.map((m) => m.data.n), [3]);
  assert.deepEqual((await inst('instC').read('s1', { to: 'someone' })).items, []);
});

test('stops at the first young message, so a late lower seq is never skipped by a cursor', async () => {
  const { inst, clock } = mk();
  const a = inst('instA'), b = inst('instB');
  await a.send('s1', { to: 'host', type: 'action', data: { n: 1 } });
  clock.t += 250;
  await b.send('s1', { to: 'host', type: 'action', data: { n: 2 } });
  clock.t += 100;   // 1 is settled (350 ms), 2 is not (100 ms)
  const r1 = await inst('x').read('s1', { to: 'host' });
  assert.deepEqual(r1.items.map((m) => m.data.n), [1]);
  clock.t += 300;
  const r2 = await inst('x').read('s1', { to: 'host', after: r1.items[0].seq });
  assert.deepEqual(r2.items.map((m) => m.data.n), [2]);
});

test('two instances sending at once lose nothing and keep one order', async () => {
  const { inst, clock } = mk();
  const a = inst('instA'), b = inst('instB');
  await Promise.all(Array.from({ length: 20 }, (_, i) => (i % 2 ? a : b).send('s1', { to: 'host', type: 'action', data: { n: i } })));
  clock.t += 400;
  const r = await inst('z').read('s1', { to: 'host' });
  assert.deepEqual(r.items.map((m) => m.data.n).sort((x, y) => x - y), Array.from({ length: 20 }, (_, i) => i));
  const seqs = r.items.map((m) => m.seq);
  assert.deepEqual(seqs, [...seqs].sort((x, y) => x - y));
  assert.equal(new Set(seqs).size, 20);
});

test('messages older than 5 minutes are ignored; the last 50 acks stay however old', async () => {
  const { inst, clock } = mk();
  const a = inst('instA');
  await a.send('s1', { to: 'host', type: 'action', data: {} });
  for (let i = 0; i < 3; i++) await a.send('s1', { to: 'c1', type: 'ack', data: { id: 'a' + i, ok: true } });
  clock.t += 6 * 60 * 1000;
  assert.equal((await inst('b').read('s1', { to: 'host' })).items.length, 0);
  assert.equal((await inst('b').read('s1', { to: 'c1', settle: false, types: ['ack'] })).items.length, 3);
  for (let i = 0; i < 60; i++) await a.send('s1', { to: 'c1', type: 'ack', data: { id: 'b' + i, ok: true } });
  assert.equal((await inst('b').read('s1', { to: 'c1', settle: false, types: ['ack'], limit: 1000 })).items.length, 50);
});

test('a restarted instance (same id, empty memory) keeps its earlier messages and adds to them', async () => {
  const { inst, clock, cache } = mk();
  const a = inst('instA');
  await a.send('s1', { to: 'host', type: 'action', data: { n: 1 } });
  clock.t += 10;
  const again = inst('instA');   // the process restarted
  await again.send('s1', { to: 'host', type: 'action', data: { n: 2 } });
  clock.t += 400;
  assert.deepEqual((await inst('other').read('s1', { to: 'host' })).items.map((m) => m.data.n), [1, 2]);
  assert.ok(await cache.get('mi:s1'));
});

test('the registry heals when two instances wrote it at once', async () => {
  const { inst, clock, cache } = mk();
  await Promise.all([inst('instA').send('s1', { to: 'host', type: 'action', data: { n: 1 } }), inst('instB').send('s1', { to: 'host', type: 'action', data: { n: 2 } })]);
  assert.deepEqual(Object.keys((await cache.get('mi:s1')).insts).sort(), ['instA', 'instB']);
  clock.t += 400;
  assert.equal((await inst('r').read('s1', { to: 'host' })).items.length, 2);
});

test('purge removes every message and index of the room', async () => {
  const { inst, cache } = mk();
  const a = inst('instA'), b = inst('instB');
  const m = await a.send('s1', { to: 'host', type: 'action', data: {} });
  await b.send('s1', { to: 'host', type: 'action', data: {} });
  await a.purge('s1');
  assert.equal(await cache.get('ml:s1:' + m.seq), null);
  assert.equal(await cache.get('mi:s1'), null);
  assert.equal(await cache.get('mj:s1:instB'), null);
});

test('the stage channel keeps its own keys (sl/sj/si), apart from the crew\'s mailbox of the same room, and purges only its own', async () => {
  const { cache, clock, inst } = mk();
  const crew = inst('instA'), stage = inst('instB', { chan: 'stage' });
  await crew.send('room1', { to: 'host', type: 'action', data: { n: 1 } });
  await stage.send('room1', { to: 'host', type: 'offer', data: { n: 2 }, from: 'presenter2' });
  clock.t += 1000;
  assert.deepEqual((await crew.read('room1', { to: 'host' })).items.map((m) => m.type), ['action']);
  const got = (await inst('instC', { chan: 'stage' }).read('room1', { to: 'host' })).items;
  assert.deepEqual(got.map((m) => [m.type, m.from]), [['offer', 'presenter2']]);
  assert.ok(await cache.get('si:room1') && await cache.get('mi:room1'));
  await stage.purge('room1');
  assert.equal(await cache.get('si:room1'), null);
  assert.ok(await cache.get('mi:room1'), 'the crew registry stays');
  assert.equal((await crew.read('room1', { to: 'host' })).items.length, 1);
});
