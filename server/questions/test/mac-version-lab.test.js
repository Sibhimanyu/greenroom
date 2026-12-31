'use strict';
// Greenroom Lab signs in and connects WorkDrive through Greenroom's address and is numbered from 0.1, so `X-Greenroom-Lab` skips the minimum
// Greenroom version on /api/account/ and /api/workdrive/, and nowhere else. It grants nothing.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeMacVersionGate } = require('../appsail/mac-version');

test('X-Greenroom-Lab: skips the version minimum on the account and WorkDrive routes only', () => {
  const gate = makeMacVersionGate({ minimum: '1.17.0' });
  const lab = { 'x-greenroom-lab': '0.1.8', 'x-greenroom-version': '0.1.8', authorization: 'Bearer abc' };
  for (const path of ['/api/account/me', '/api/account/link', '/api/workdrive/token']) assert.equal(gate.check(lab, path), null, path);
  for (const path of ['/api/library/sessions', '/api/lab/sessions', '/api/cohost/x/y', '/api/account', '']) assert.equal(gate.check(lab, path).error, 'update_required', path);
  // Without the header an old Mac is refused there too.
  assert.equal(gate.check({ 'x-greenroom-version': '0.1.8' }, '/api/account/me').error, 'update_required');
});

test('Lab sends only X-Greenroom-Lab: let through on /api/account/ and /api/workdrive/, everything else as before', () => {
  const gate = makeMacVersionGate({ minimum: '1.17.0', opsToken: 'ops' });
  const lab = { 'x-greenroom-lab': '0.1.9', authorization: 'Bearer abc' };   // no X-Greenroom-Version
  for (const path of ['/api/account/me', '/api/account/link/abc', '/api/account/devices/current/revoke', '/api/account/connections', '/api/workdrive/status', '/api/workdrive/connect', '/api/workdrive/disconnect', '/api/workdrive/token']) {
    assert.equal(gate.check(lab, path), null, path);
  }
  assert.equal(gate.check(lab, '/api/library/sessions').error, 'update_required');
  assert.equal(gate.check({ authorization: 'Bearer abc' }, '/api/account/me').error, 'update_required', 'a Mac that names no version');
  assert.equal(gate.check({ authorization: 'Bearer abc', 'x-greenroom-version': '1.17.0' }, '/api/library/sessions'), null);
  assert.equal(gate.check({ 'x-greenroom-lab': '0.1.9' }, '/api/questions/x'), null, 'no Mac sign: not gated, as before');
  // Lab's version is never counted among Greenroom's versions.
  assert.equal(Object.keys(gate.admin('GET', { authorization: 'Bearer ops' }).body.versions).includes('0.1.9'), false);
});

test('as served: a linked Lab Mac reaches the account and WorkDrive routes, and nothing else of Greenroom', async () => {
  const lib = require('./helpers-lib').fakeLib().lib;
  const store = require('../appsail/store').makeStore(require('./fake-datastore').fakeTables().tables);
  const auth = require('../appsail/auth').makeAuth({ lookup: async () => null, libFor: () => lib });
  const app = require('../appsail/server-app').makeApp({ storeFor: () => store, libFor: () => lib, auth, env: { MAIL_FROM: '', ZOHO_CLIENT_SECRET: 'x' } });
  const server = require('node:http').createServer(app.handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const status = async (path, headers) => (await fetch('http://127.0.0.1:' + server.address().port + path, { headers })).status;
  const lab = { 'x-greenroom-lab': '0.1.9', authorization: 'Bearer ' + 'c'.repeat(64) };
  try {
    assert.equal(await status('/api/account/me', lab), 200);
    assert.equal(await status('/api/workdrive/status', lab), 401, 'past the gate, and still has to be signed in');
    assert.equal(await status('/api/library/sessions', lab), 426);
    assert.equal(await status('/api/account/me', { authorization: lab.authorization }), 426);
  } finally { app.stop(); server.closeAllConnections(); await new Promise((r) => server.close(r)); }
});
