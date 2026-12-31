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
