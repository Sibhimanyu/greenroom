'use strict';
const test = require('node:test');
const assert = require('node:assert');
const Module = require('node:module');

// store.js needs the Catalyst SDK, which is not installed for tests: a stand-in whose insertRow fails as told.
function load(failWith) {
  const rows = [];
  const fake = { initialize: () => ({ zcql: () => ({}), datastore: () => ({ table: () => ({
    insertRow: async (r) => { if (failWith && 'everyone_sees' in r) throw failWith; rows.push(r); return { ROWID: '1' }; },
  }) }) }) };
  const orig = Module._load;
  Module._load = function (request, ...rest) { return request === 'zcatalyst-sdk-node' ? fake : orig.call(this, request, ...rest); };
  delete require.cache[require.resolve('../appsail/store')];
  const { storeFor } = require('../appsail/store');
  Module._load = orig;
  return { store: storeFor({}), rows };
}
const session = { code: '111111', team_code: '222222', everyone_sees: false, host_key_hash: 'h', title: '', is_open: false, expires_at: 1, opened_ms: 1 };

test('createSession falls back to the no-columns shape only for an unknown-column error', async () => {
  for (const e of [new Error('Invalid column name team_code'), Object.assign(new Error('x'), { code: 'INVALID_COLUMN_NAME' }), { message: 'column everyone_sees does not exist' }]) {
    const { store, rows } = load(e);
    assert.equal(await store.createSession(session), false);
    assert.equal(rows.length, 1);
    assert.ok(!('team_code' in rows[0]) && !('everyone_sees' in rows[0]));
  }
});

test('createSession rethrows every other failure, so a session is never silently made public', async () => {
  for (const e of [new Error('network down'), new Error('Quota exceeded'), Object.assign(new Error('Invalid value for title'), { code: 'INVALID_INPUT' }), 'boom']) {
    const { store, rows } = load(e);
    await assert.rejects(() => store.createSession(session));
    assert.equal(rows.length, 0);
  }
});

test('ledger rows: the ROWID cursor is sent to the query as the digit string and comes back a string (a ROWID is past 2^53)', async () => {
  const queries = [];
  const mk = (n) => ({ SessionEvent: { ROWID: String(53069000530566407n + BigInt(n)), code: 'abc', eid: 'e' + n, kind: 'note', ver: '1', by_id: 'u', data: '{}', deleted: 'false', at: '1' } });
  const fake = { initialize: () => ({
    zcql: () => ({ executeZCQLQuery: async (q) => { queries.push(q); return q.includes('DESC') ? [mk(1), mk(0)] : [mk(1)]; } }),
    datastore: () => ({ table: () => ({ insertRow: async (r) => ({ ROWID: '53069000530566408' }) }) }),
  }) };
  const orig = Module._load;
  Module._load = function (request, ...rest) { return request === 'zcatalyst-sdk-node' ? fake : orig.call(this, request, ...rest); };
  delete require.cache[require.resolve('../appsail/store')];
  const { storeFor } = require('../appsail/store');
  Module._load = orig;
  const store = storeFor({});
  const rows = await store.listSessionEvents('abc', { after: '53069000530566407', overlap: 50 });
  assert.ok(queries[0].includes('ROWID > 53069000530566407'), queries[0]);
  assert.deepStrictEqual(rows.map((r) => r.seq), ['53069000530566407', '53069000530566408']);
  // a cursor that is not digits never reaches the query
  await store.listSessionEvents('abc', { after: "1; DROP" });
  assert.ok(!queries[queries.length - 1].includes('DROP'));
  assert.deepStrictEqual(await store.insertSessionEvent('abc', { eid: 'x', kind: 'note', ver: 1, cid: '', by: { id: 'u' }, to: '', at: 1, data: {}, deleted: false }), { seq: '53069000530566408' });
});
