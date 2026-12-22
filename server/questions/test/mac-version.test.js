'use strict';
const { test } = require('node:test');
const assert = require('node:assert/strict');
const { atLeast, makeMacVersionGate } = require('../appsail/mac-version');

test('compares numeric versions, rejects malformed versions', () => {
  assert.equal(atLeast('1.16.0', '1.16'), true);
  assert.equal(atLeast('1.9.9', '1.16.0'), false);
  assert.equal(atLeast('2.0', '1.16.0'), true);
  assert.equal(atLeast('1.16.0-beta', '1.16.0'), false);
});
test('gates identified Mac calls, leaves browser calls alone and counts versions', () => {
  const gate = makeMacVersionGate({ minimum: '1.16.0', opsToken: 'secret' });
  assert.equal(gate.check({ cookie: 'session=x' }), null);
  assert.equal(gate.check({ 'x-greenroom-version': '1.16.0' }), null);
  assert.equal(gate.check({ 'x-host-key': 'host' }).error, 'update_required');
  assert.equal(gate.check({ authorization: 'Bearer device', 'x-greenroom-version': '1.15.0' }).minVersion, '1.16.0');
  assert.equal(gate.admin('GET', {}).status, 403);
  assert.deepEqual(gate.admin('GET', { authorization: 'Bearer secret' }).body.versions, { '1.16.0': 1, '(missing or invalid)': 1, '1.15.0': 1 });
  assert.equal(makeMacVersionGate({ minimum: '1', opsToken: '' }).admin('GET', {}).status, 404);
});
test('the default minimum is never newer than the Mac version', () => {
  const fs = require('node:fs');
  const path = require('node:path');
  const project = fs.readFileSync(path.join(__dirname, '../../../project.yml'), 'utf8');
  const match = /MARKETING_VERSION:\s*"([^"]+)"/.exec(project);
  assert.ok(match);
  const { DEFAULT_MIN_MAC_VERSION, atLeast } = require('../appsail/mac-version');
  assert.ok(atLeast(match[1], DEFAULT_MIN_MAC_VERSION), 'the server never asks for a version newer than the app');
});
