'use strict';
// AS1: a saved connection is deleted only when the provider says the grant is gone. A wrong key, a wrong client or an admin block keeps the
// row, and the day the cause is fixed it works again. Production never derives the key from the client secret.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeWorkDrive } = require('../appsail/workdrive');
const { makeYouTube } = require('../appsail/youtube');
const W = require('../appsail/workdrive-rules');
const Y = require('../appsail/youtube-rules');
const { fakeLib } = require('./helpers-lib');

const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json });
const ZOHO = { ZOHO_CLIENT_ID: 'id', ZOHO_CLIENT_SECRET: 'secret' };
const KEYED = { ...ZOHO, WORKDRIVE_TOKEN_KEY: 'key-A' };
const PROD = { 'x-zc-environment': 'Production' };

async function drive({ env, answer = { access_token: 'AT', expires_in_sec: 3600 }, sealedWith = env, headers = {} }) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async () => null, libFor: () => lib });
  await lib.insert('WorkDriveLink', { user_id: '1', dc: 'us', refresh_token: W.encryptToken('RT', sealedWith), scopes: W.SCOPES, created: 1, updated: 1 });
  const make = (e, a = answer) => makeWorkDrive({ auth, libFor: () => lib, env: e, fetch: async () => jres(a) });
  return { lib, backend, make, req: { headers } };
}
const failure = async (p) => { try { await p; } catch (e) { return [e.status, e.code]; } return null; };

test('WorkDrive: a wrong key is 503 and keeps the row; the right key works again', async () => {
  const d = await drive({ env: KEYED });
  assert.deepEqual(await failure(d.make({ ...ZOHO, WORKDRIVE_TOKEN_KEY: 'key-B' }).tokenFor('1', d.req)), [503, 'unavailable']);
  assert.equal(d.backend.tables.WorkDriveLink.length, 1);
  assert.equal((await d.make(KEYED).tokenFor('1', d.req)).accessToken, 'AT');
});

test('WorkDrive: invalid_client and an admin block ask to reconnect and keep the row; invalid_grant and invalid_code delete it', async () => {
  const d = await drive({ env: KEYED });
  for (const answer of [{ error: 'invalid_client' }, { error: 'access_denied', error_description: 'Restricted by your administrator' }]) {
    assert.deepEqual(await failure(d.make(KEYED, answer).tokenFor('1', d.req)), [409, 'reconnect']);
    assert.equal(d.backend.tables.WorkDriveLink.length, 1, answer.error);
  }
  assert.equal((await d.make(KEYED).tokenFor('1', d.req)).accessToken, 'AT');
  for (const error of ['invalid_grant', 'invalid_code']) {
    const x = await drive({ env: KEYED });
    assert.deepEqual(await failure(x.make(KEYED, { error }).tokenFor('1', x.req)), [409, 'reconnect']);
    assert.equal(x.backend.tables.WorkDriveLink.length, 0, error);
  }
});

test('WorkDrive in Production without WORKDRIVE_TOKEN_KEY is not set up (the row stays); Development keeps the fallback', async () => {
  const d = await drive({ env: ZOHO, headers: PROD });
  assert.deepEqual(await failure(d.make(ZOHO).tokenFor('1', d.req)), [503, 'not_configured']);
  assert.equal(d.backend.tables.WorkDriveLink.length, 1);
  const auth = { userFor: async () => ({ userId: '1', email: 'a@x.org' }) };
  const wd = makeWorkDrive({ auth, libFor: () => d.lib, env: ZOHO, fetch: async () => jres({}) });
  const call = (method, path, headers) => wd.handle({ method, path, req: { headers }, headers, query: {}, body: {} });
  const page = { ...PROD, 'x-greenroom': '1', host: 'app.example.in' };
  assert.equal((await call('POST', '/api/workdrive/connect', page)).status, 503);
  assert.equal((await call('POST', '/api/workdrive/disconnect', page)).status, 503);
  assert.equal((await call('GET', '/api/workdrive/status', page)).body.configured, false);
  const dev = await drive({ env: ZOHO });
  assert.equal((await dev.make(ZOHO).tokenFor('1', dev.req)).accessToken, 'AT');
});

const YKEY = Buffer.alloc(32, 7).toString('base64');
const YENV = { CONNECTIONS_KEY: YKEY, GOOGLE_CLIENT_ID: 'gid', GOOGLE_CLIENT_SECRET: 'gs' };
async function tube() {
  const { lib, backend } = fakeLib();
  await lib.insert('ConnectionToken', { user_id: '1', service: 'youtube', account_id: 'UC1', label: 'C', avatar: '', app: 'greenroom', token: Y.sealToken('RT', '1', 'UC1', YENV), created: 1, updated: 1 });
  const make = (env, answer = { access_token: 'AT', expires_in: 3600 }) => makeYouTube({ auth: {}, libFor: () => lib, env, fetch: async () => jres(answer) });
  return { backend, make };
}

test('YouTube: a wrong key is 503 and keeps the row; the right key works again; only invalid_grant and invalid_code delete', async () => {
  const d = await tube();
  assert.deepEqual(await failure(d.make({ ...YENV, CONNECTIONS_KEY: Buffer.alloc(32, 8).toString('base64') }).tokenFor('1', 'UC1', {})), [503, 'unavailable']);
  for (const error of ['invalid_client', 'admin_policy_enforced']) assert.deepEqual(await failure(d.make(YENV, { error }).tokenFor('1', 'UC1', {})), [409, 'reconnect']);
  assert.equal(d.backend.tables.ConnectionToken.length, 1);
  assert.equal(await d.make(YENV).tokenFor('1', 'UC1', {}), 'AT');
  for (const error of ['invalid_grant', 'invalid_code']) {
    const x = await tube();
    assert.deepEqual(await failure(x.make(YENV, { error }).tokenFor('1', 'UC1', {})), [409, 'reconnect']);
    assert.equal(x.backend.tables.ConnectionToken.length, 0, error);
  }
});
