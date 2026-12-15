'use strict';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const R = require('../appsail/rules');

test('codes: six chars from the unambiguous alphabet', () => {
  for (let i = 0; i < 200; i++) {
    const c = R.makeCode(crypto.randomBytes);
    assert.equal(c.length, 6);
    assert.ok(R.isValidCode(c));
    assert.ok(!/[01OIL]/.test(c));
  }
});
test('codes: bytes above the unbiased limit are skipped', () => {
  const seq = [255, 254, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9];
  assert.equal(R.makeCode(() => seq), R.CODE_ALPHABET.slice(0, 1) + R.CODE_ALPHABET.slice(1, 6));
});
test('normalizeCode forgives case and spaces, rejects look-alikes', () => {
  assert.equal(R.normalizeCode(' k7p-2qm '), 'K7P2QM');
  assert.equal(R.normalizeCode('K7P2Q0'), null);
  assert.equal(R.normalizeCode('K7P2'), null);
  assert.equal(R.normalizeCode(42), null);
  assert.equal(R.normalizeCode("K7P2Q'"), null);
});
test('validateQuestion trims, collapses, limits', () => {
  const ok = R.validateQuestion({ text: '  hello \n\n world ', name: ' Sam ', deviceId: 'abcdefgh12' });
  assert.deepEqual(ok, { ok: true, text: 'hello world', name: 'Sam', deviceId: 'abcdefgh12' });
  assert.equal(R.validateQuestion({ text: 'x'.repeat(281), deviceId: 'abcdefgh12' }).ok, false);
  assert.equal(R.validateQuestion({ text: 'x'.repeat(280), deviceId: 'abcdefgh12' }).ok, true);
  assert.equal(R.validateQuestion({ text: '   ', deviceId: 'abcdefgh12' }).ok, false);
  assert.equal(R.validateQuestion({ text: 'hi', name: 'n'.repeat(41), deviceId: 'abcdefgh12' }).ok, false);
  assert.equal(R.validateQuestion({ text: 'hi', deviceId: "x'; DROP" }).ok, false);
  assert.equal(R.validateQuestion({ text: 5, deviceId: 'abcdefgh12' }).ok, false);
  assert.equal(R.validateQuestion(null).ok, false);
});
test('HTML-ish input is kept as plain text', () => {
  const v = R.validateQuestion({ text: '<img src=x onerror=alert(1)>', deviceId: 'abcdefgh12' });
  assert.equal(v.text, '<img src=x onerror=alert(1)>');
});
test('rate limits', () => {
  assert.ok(R.rateAllowed('question', 4));
  assert.ok(!R.rateAllowed('question', 5));
  assert.ok(R.rateAllowed('vote', 59));
  assert.ok(!R.rateAllowed('vote', 60));
});
test('status transitions and ids', () => {
  assert.ok(R.nextStatusAllowed('new', 'shown'));
  assert.ok(R.nextStatusAllowed('hidden', 'new'));
  assert.ok(!R.nextStatusAllowed('new', 'deleted'));
  assert.ok(R.isValidRowId('53069000460157284'));
  assert.ok(!R.isValidRowId('1 OR 1=1'));
  assert.equal(R.parseSince('nope'), null);
  assert.equal(R.parseSince('2026-12-15T00:00:00Z'), Date.parse('2026-12-15T00:00:00Z'));
});
test('expiry and order', () => {
  assert.ok(R.isExpired({ expires_at: 10 }, 10));
  assert.ok(!R.isExpired({ expires_at: 11 }, 10));
  assert.ok(R.isExpired(null, 0));
  const qs = [
    { id: 'a', status: 'answered', votes: 9, created: 1 },
    { id: 'b', status: 'new', votes: 1, created: 1 },
    { id: 'c', status: 'new', votes: 3, created: 1 },
    { id: 'd', status: 'new', votes: 3, created: 2 },
  ].sort(R.publicOrder);
  assert.deepEqual(qs.map((q) => q.id), ['d', 'c', 'b', 'a']);
});
