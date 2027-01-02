'use strict';
// The sessions a list or a warning reads: the newest ones, however many there are.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeLabsStore } = require('../appsail/labs-store');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeLabLib } = require('../appsail/lab-lib');
const { makeFakeDatastore } = require('../../questions/test/fake-datastore');

const A = 'a'.repeat(32), B = 'b'.repeat(32);

test('of very many sessions the newest are read, in order', async () => {
  const many = 2500;
  // Stored oldest first, which is what a read with no order hands back first.
  const fake = makeFakeDatastore({ tables: { LabLive: Array.from({ length: many }, (_, i) => ({ live_id: 'l' + i, place: i % 2 ? A : B, started_ms: 1000 + i })) } });
  const tables = makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} });
  const store = makeStore(tables);
  const v = makeLabsStore({ libFor: () => store, tablesFor: () => tables })({ headers: {} });
  const ids = async (where, max) => (await v.lives(where, max)).map((r) => r.live_id);
  const all = await ids({});
  assert.deepEqual([all.length, all[0], all.at(-1)], [2000, 'l2499', 'l500']);
  assert.deepEqual(await ids({ place: B }, 3), ['l2498', 'l2496', 'l2494']);
  assert.deepEqual(await ids({ since: 1000 + many - 2 }), ['l2499', 'l2498']);
});
