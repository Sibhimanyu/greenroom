'use strict';
// One way to leave (labs-leaving.js): the order of the steps. What each does to rows and sessions is in labs and live tests.
const test = require('node:test');
const assert = require('node:assert');
const { makeLeaving } = require('../appsail/labs-leaving');

function fakes() {
  const did = [];
  const note = (name, back) => async () => { did.push(name); return back; };
  const live = { watch: async () => { did.push('noted'); return note('sessions catch up'); }, freeUp: note('session: free', { host: 'x@example.com' }), personGone: note('session: people'), laptopGone: note('session: laptop'), labGone: note('session: lab') };
  const v = { lib: { update: async (t) => { did.push('row ' + t); } }, cancel: note('bookings', 0), record: note('history') };
  return { did, v, leaving: makeLeaving({ live, care: { forget: note('requests') } }) };
}

test('a person: the session, then the permission, then the sessions again, then the people are told', async () => {
  const { did, v, leaving } = fakes();
  const out = await leaving.leave(v, 'p', { session: { free: 'l', by: 'Ada' }, take: async (session) => { did.push('permission ' + session.host); return async () => { did.push('told'); return 'done'; }; } });
  assert.strictEqual(out, 'done');
  assert.deepStrictEqual(did, ['noted', 'session: free', 'permission x@example.com', 'sessions catch up', 'told']);
  did.length = 0;
  assert.strictEqual(await leaving.leave(v, 'p', { session: { people: ['a'] }, take: async () => 'refused' }), 'refused');
  assert.deepStrictEqual(did, ['noted', 'session: people', 'sessions catch up']);
  did.length = 0;
  await assert.rejects(leaving.leave(v, 'p', { take: async () => { throw new Error('store'); } }));
  assert.deepStrictEqual(did, ['noted', 'sessions catch up'], 'also when the taking fails');
});

test('a laptop and a lab', async () => {
  const { did, v, leaving } = fakes();
  await leaving.laptopLeaves(v, { id: 1, place: 'p', laptop: 'l', name: 'Lab-01' }, { what: 'laptop_removed', by: 'ada@example.com', now: 1 });
  assert.deepStrictEqual(did, ['row LabLaptop', 'session: laptop', 'bookings', 'requests', 'history']);
  did.length = 0;
  await leaving.labLeaves(v, { id: 2, place: 'p', name: 'Northside Lab' }, [{ id: 1 }], 'ada@example.com');
  assert.deepStrictEqual(did, ['row LabPlace', 'row LabLaptop', 'session: lab', 'bookings', 'history']);
});
