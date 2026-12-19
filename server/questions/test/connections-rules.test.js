'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../appsail/connections-rules');

const KEY = Buffer.alloc(32, 7).toString('base64');
const ENV = { CONNECTIONS_KEY: KEY };

test('services and fields: zoom keeps five, youtube two, workdrive has no own app', () => {
  assert.deepEqual(R.SERVICES, ['zoom', 'youtube', 'workdrive']);
  assert.equal(R.fieldDefs('zoom').length, 5);
  assert.deepEqual(R.fieldDefs('youtube').map((d) => d.key), ['clientId', 'clientSecret']);
  assert.equal(R.hasOwnApp('workdrive'), false);
  assert.equal(R.isService('gmail'), false);
});

test('sanitizePatch: trims, refuses unknown keys, non-text, long values and empty bodies', () => {
  assert.deepEqual(R.sanitizePatch('youtube', { fields: { clientId: '  abc  ', clientSecret: '' } }), { patch: { clientId: 'abc', clientSecret: '' } });
  assert.ok(R.sanitizePatch('youtube', { fields: { nope: 'x' } }).error);
  assert.ok(R.sanitizePatch('youtube', { fields: { clientId: 5 } }).error);
  assert.ok(R.sanitizePatch('youtube', { fields: { clientId: 'x'.repeat(301) } }).error);
  assert.ok(R.sanitizePatch('youtube', { fields: {} }).error);
  assert.ok(R.sanitizePatch('youtube', {}).error);
  assert.ok(R.sanitizePatch('youtube', { fields: ['a'] }).error);
  assert.ok(R.sanitizePatch('workdrive', { fields: { a: 'b' } }).error);
  assert.equal(R.sanitizePatch('youtube', { fields: { clientId: 'a\u0000b\nc' } }).patch.clientId, 'abc');
});

test('mergeFields: absent keeps, empty clears, unknown never stored', () => {
  const have = { clientId: 'id', clientSecret: 'sec' };
  assert.deepEqual(R.mergeFields('youtube', have, { clientId: 'new' }), { clientId: 'new', clientSecret: 'sec' });
  assert.deepEqual(R.mergeFields('youtube', have, { clientSecret: '' }), { clientId: 'id' });
  assert.deepEqual(R.mergeFields('youtube', { ...have, extra: 'x' }, {}), have);
});

test('publicFields never carries a secret value; macFields carries all', () => {
  const f = { sdkClientId: 'cid', sdkClientSecret: 'SECRET-1', s2sClientSecret: 'SECRET-2' };
  const pub = R.publicFields('zoom', f);
  assert.equal(pub.sdkClientId.value, 'cid');
  assert.deepEqual(pub.sdkClientSecret, { secret: true, set: true });
  assert.deepEqual(pub.s2sAccountId, { secret: false, set: false });
  assert.ok(!JSON.stringify(pub).includes('SECRET'));
  const mac = R.macFields('zoom', f);
  assert.equal(mac.sdkClientSecret, 'SECRET-1'); assert.equal(mac.s2sAccountId, '');
});

test('vault blob: round trip, bound to user and service, wrong key and tampering read as null', () => {
  const fields = { clientId: 'id', clientSecret: 'sec' };
  const blob = R.encryptFields(fields, '42', 'youtube', ENV);
  assert.match(blob, /^v1\.[\w-]+\.[\w-]+\.[\w-]+$/);
  assert.ok(!blob.includes('sec'));
  assert.deepEqual(R.decryptFields(blob, '42', 'youtube', ENV), fields);
  assert.equal(R.decryptFields(blob, '43', 'youtube', ENV), null);
  assert.equal(R.decryptFields(blob, '42', 'zoom', ENV), null);
  assert.equal(R.decryptFields(blob, '42', 'youtube', { CONNECTIONS_KEY: Buffer.alloc(32, 8).toString('base64') }), null);
  const parts = blob.split('.'); parts[3] = parts[3].slice(0, -2) + (parts[3].endsWith('AA') ? 'BB' : 'AA');
  assert.equal(R.decryptFields(parts.join('.'), '42', 'youtube', ENV), null);
  assert.notEqual(R.encryptFields(fields, '42', 'youtube', ENV), blob);
});

test('key: missing, short or not base64 means no vault', () => {
  assert.equal(R.keyOf({}), null);
  assert.equal(R.keyOf({ CONNECTIONS_KEY: Buffer.alloc(16).toString('base64') }), null);
  assert.equal(R.keyOf({ CONNECTIONS_KEY: 'not base64 !!' }), null);
  assert.equal(R.encryptFields({ a: 'b' }, '1', 'zoom', {}), null);
  assert.ok(R.keyOf(ENV));
});
