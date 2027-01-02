'use strict';
// CR33: recordings that still wait on a laptop, and little room left, from `here` to the two places that say them.
const test = require('node:test');
const assert = require('node:assert/strict');
const C = require('../appsail/labs-care-rules.js');
const L = require('../web/lab-rules.js');
const { studio, must, here } = require('./helpers-live.js');

const parsed = (waiting) => C.parseHealth({ care: 1, health: { waiting } }).waiting;

test('only a whole, bounded count and size are kept', () => {
  assert.deepEqual(parsed({ count: 1, bytes: 1234, names: ['a'] }), { count: 1, bytes: 1234 });
  for (const bad of [undefined, null, 5, 'x', {}, { count: 0, bytes: 0 }, { count: 1.5, bytes: 1 }, { count: 1 }, { count: 1, bytes: -1 }, { count: 1, bytes: '9' }, { count: 10001, bytes: 1 }, { count: 1, bytes: 1e15 }]) assert.equal(parsed(bad), undefined, JSON.stringify(bad));
});

test('the laptop page says what waits, and warns from 10 GB free while online', () => {
  const page = (online, health) => L.laptopPage({ laptop: { name: 'Lab-01', online, care: true }, requests: [], health, healthAt: 1 }, 1000);
  const full = { disk_free: 10e9, waiting: { count: 2, bytes: 3e9 } };
  assert.equal(page(true, full).lowDisk, 'Lab-01 has 10 GB left.');
  assert.ok(page(true, full).health.summary.endsWith('2 recordings are waiting to upload (3 GB).'));
  assert.equal(page(true, { disk_free: 11e9 }).lowDisk, '');
  assert.equal(page(false, full).lowDisk, '');
});

test('where a session is started, the laptop carries what waits on it', async () => {
  const s = await studio({ laptops: 1 });
  const first = async () => must(await s.w.call('ada', 'GET', `${s.L}/laptops?place=${s.place}`)).laptops[0];
  must(await here(s.laptops[0], { health: { waiting: { count: 1, bytes: 1234 } } }));
  assert.deepEqual((await first()).waiting, { count: 1, bytes: 1234 });
  must(await here(s.laptops[0], { health: {} }));
  assert.equal((await first()).waiting, undefined);
});
