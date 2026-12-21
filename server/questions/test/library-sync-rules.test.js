'use strict';
// L13 to L24: the pure decisions of library sync.
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../appsail/library-sync-rules');

const MIN = 60_000, T0 = 1_700_000_000_000;

test('revCheck: equal rev passes, a missing rev is 0, anything else is a conflict', () => {
  assert.deepEqual(R.revCheck({}, 0), { ok: true, rev: 0 });
  assert.deepEqual(R.revCheck({ rev: '3' }, 3), { ok: true, rev: 3 });
  assert.deepEqual(R.revCheck({ rev: 3 }, 2), { ok: false, rev: 3 });
  assert.equal(R.revCheck({ rev: 1 }, undefined).ok, false, 'no baseRev sent is never a match');
  assert.equal(R.revCheck({ rev: 'x' }, 0).ok, true, 'a broken column reads as 0');
});

test('trashedAt reads ISO text, Data Store date-times and numbers; nothing is 0', () => {
  const iso = new Date(T0).toISOString();
  assert.equal(R.trashedAt(iso), T0);
  assert.equal(R.trashedAt('2026-12-20 10:00:00:123'), Date.UTC(2026, 11, 20, 10, 0, 0, 123));
  assert.equal(R.trashedAt('2026-12-20 10:00:00'), Date.UTC(2026, 11, 20, 10, 0, 0));
  assert.equal(R.trashedAt(T0), T0);
  for (const v of [null, undefined, '', 'junk', 0]) assert.equal(R.trashedAt(v), 0);
});

test('purgeDue: only after 30 days; purgeAt is trashed + 30 days', () => {
  const row = { trashed: new Date(T0).toISOString() };
  assert.equal(R.purgeDue(row, T0 + R.PURGE_AFTER_MS - 1), false);
  assert.equal(R.purgeDue(row, T0 + R.PURGE_AFTER_MS), true);
  assert.equal(R.purgeDue({}, T0 + 10 * R.PURGE_AFTER_MS), false, 'a live row is never due');
  assert.equal(R.trashedView(row).purgeAt, new Date(T0 + R.PURGE_AFTER_MS).toISOString());
});

test('mergePlan: a package-only row joins the room row it overlaps, once, closest start first', () => {
  const room = { id: '1', code: '123456', session_key: 'abc', started: T0, ended: T0 + 60 * MIN, hasPackage: false };
  const roomless = { id: '2', code: '', session_key: 'l:k', started: T0 + 5 * 3600_000, ended: T0 + 6 * 3600_000, hasPackage: false };
  const dup = { id: '3', code: '', session_key: '', started: T0 + 65 * MIN, ended: T0 + 100 * MIN, hasPackage: true };   // starts 5 min after the room ended: inside the slack
  const far = { id: '4', code: '', session_key: '', started: T0 + 3 * 3600_000, ended: T0 + 3 * 3600_000 + MIN, hasPackage: true };
  assert.deepEqual(R.mergePlan([room, roomless, dup, far]), [{ from: '3', into: '1' }]);
  assert.deepEqual(R.mergePlan([room, { ...dup, started: T0 + 71 * MIN, ended: T0 + 90 * MIN }]), [], 'more than 10 minutes apart');
  const second = { ...dup, id: '5', started: T0 + 62 * MIN };
  assert.deepEqual(R.mergePlan([room, dup, second]), [{ from: '5', into: '1' }], 'one duplicate per row: the closer start wins');
});

test('mergePlan: never merges into a row that has a copy, a trashed row, or a row that is itself a copy; empty plan when merged', () => {
  const dup = { id: '3', code: '', session_key: '', started: T0, ended: T0 + MIN, hasPackage: true };
  assert.deepEqual(R.mergePlan([{ id: '1', code: '1', started: T0, ended: T0 + MIN, hasPackage: true }, dup]), []);
  assert.deepEqual(R.mergePlan([{ id: '1', code: '1', started: T0, ended: T0 + MIN, trashed: new Date(T0).toISOString() }, dup]), []);
  assert.deepEqual(R.mergePlan([dup, { ...dup, id: '4' }]), [], 'two package-only rows are not each other\'s home');
  assert.deepEqual(R.mergePlan([{ id: '1', code: '1', started: T0, ended: T0 + MIN, hasPackage: true }]), []);
});

test('cid cache: replays per person, keeps the last N, ignores bad cids and unsettled answers', () => {
  const c = R.makeCidCache(3);
  c.set('u1', 'a', { status: 200, body: { n: 1 } });
  assert.deepEqual(c.get('u1', 'a'), { status: 200, body: { n: 1 } });
  assert.equal(c.get('u2', 'a'), null, 'another person never gets the replay');
  c.set('u1', 'b', { status: 503, body: {} }); c.set('u1', 'c', { status: 429, body: {} });
  assert.equal(c.size, 1, '5xx and 429 are not kept');
  for (const k of ['d', 'e', 'f']) c.set('u1', k, { status: 200, body: {} });
  assert.equal(c.get('u1', 'a'), null, 'the oldest goes');
  assert.ok(c.get('u1', 'f'));
  assert.equal(R.cidOf('x'.repeat(41)), '');
  assert.equal(R.cidOf('has space'), '');
  assert.equal(R.cidOf('ok-1'), 'ok-1');
  c.set('u1', 'x'.repeat(41), { status: 200, body: {} });
  assert.equal(c.get('u1', 'x'.repeat(41)), null);
});

test('etagOf is stable for equal bodies and differs for changed ones; etagMatches reads If-None-Match', () => {
  const a = R.etagOf({ sessions: [{ id: '1', rev: 1 }] });
  assert.equal(a, R.etagOf({ sessions: [{ id: '1', rev: 1 }] }));
  assert.notEqual(a, R.etagOf({ sessions: [{ id: '1', rev: 2 }] }));
  assert.match(a, /^W\/"[A-Za-z0-9_-]+"$/);
  assert.equal(R.etagMatches(a, a), true);
  assert.equal(R.etagMatches('"x", ' + a, a), true);
  assert.equal(R.etagMatches(a.slice(2), a), true, 'strong form of the same tag');
  assert.equal(R.etagMatches('*', a), true);
  assert.equal(R.etagMatches('W/"other"', a), false);
  assert.equal(R.etagMatches(undefined, a), false);
});
