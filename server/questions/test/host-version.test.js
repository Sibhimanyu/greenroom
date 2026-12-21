'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { hashKey } = require('../appsail/core');
const { makeHostVersions, HOST_MESSAGE } = require('../appsail/host-version');
const ask = require('../../short-link/site/ask/rules');

test('old host state persists and a verified updated host clears it', async () => {
  const session = { id: '42', code: '123456', team_code: '654321', host_key_hash: hashKey('secret') };
  let row, writes = 0;
  const store = { getSession: async c => c === session.code ? session : null, getSessionByTeamCode: async c => c === session.team_code ? session : null,
    upsertSessionState: async (key, name, value, seq, updated) => { writes++; row = { key: name, value, updated }; },
    listSessionState: async () => row ? [row] : [] };
  let state = makeHostVersions();
  await state.set(store, session, true);
  assert.equal(await state.blocked(store, session), true);
  assert.equal(state.cached(session.team_code), true);
  assert.equal(await state.hostCall(store, session.code, 'wrong', false), false);
  state = makeHostVersions();
  assert.equal(await state.blockedKey(store, "16"), true);
  assert.equal(await state.blocked(store, session), true);
  assert.equal(state.cached(session.code), true);
  assert.equal((await state.hostCall(store, session.team_code, 'secret', false)).changed, true);
  assert.equal(await state.blocked(store, session), false);
  await state.hostCall(store, session.team_code, 'secret', false);
  assert.equal(writes, 2);
  assert.deepEqual(ask.gate({ hostUpdateRequired: true }), { kind: 'update', closed: true, title: 'Session unavailable', line: HOST_MESSAGE });
});
