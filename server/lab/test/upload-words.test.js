'use strict';
const test = require('node:test');
const assert = require('node:assert');
const W = require('../web/upload-words');

const now = new Date(2027, 0, 2, 16, 10).getTime();
const at = (h, m, day = 2) => new Date(day === 2 ? 2027 : 2026, day === 2 ? 0 : 11, day, h, m).getTime();
const o = { laptop: 'Lab-03', mine: true, owner: '', now };
const say = (u, more = {}) => W.words(u, { ...o, ...more });

test('when: today by name, other days by date', () => {
  assert.strictEqual(W.when(at(15, 20), now), 'today, 3:20\u00a0PM');
  assert.strictEqual(W.when(at(11, 10, 30), now), 'Wed 30 Dec 2026, 11:10\u00a0AM');
  assert.strictEqual(W.when(0, now), '');
});

test('times of day are 12-hour: noon is 12 PM, midnight 12 AM', () => {
  assert.deepStrictEqual([at(0, 0), at(12, 0), at(9, 5), at(23, 59)].map(W.time), ['12:00\u00a0AM', '12:00\u00a0PM', '9:05\u00a0AM', '11:59\u00a0PM']);
});

test('a number only when the server has one, and never a time left', () => {
  assert.deepStrictEqual(say({ state: 'uploading' }), { title: 'Uploading', line: '', percent: null, warn: false, need: '' });
  assert.strictEqual(say({ state: 'uploading', percent: 0 }).title, 'Uploading');
  assert.deepStrictEqual([say({ state: 'uploading', percent: 64 }).title, say({ state: 'uploading', percent: 64 }).percent], ['Uploading 64%', 64]);
  assert.strictEqual(say({ state: 'waiting' }).title, 'Getting ready on Lab-03');
  assert.strictEqual(say({ state: 'done' }).title, 'In WorkDrive');
});

test('a laptop that is away says when it was last heard and what happens next', () => {
  const u = { state: 'uploading', percent: 31, offline: true, seen: at(15, 58) };
  assert.deepStrictEqual([say(u).title, say(u).line, say(u).warn], ['Lab-03 is offline', 'Last heard at 3:58\u00a0PM. Wake it and it carries on from 31%.', true]);
  assert.strictEqual(say({ state: 'waiting', offline: true }).line, 'Wake it and the upload starts.');
  assert.strictEqual(say({ state: 'stalled', offline: true }).line, 'Wake it and the upload carries on.');
  assert.strictEqual(say({ state: 'waiting', removed: true }).title, 'Lab-03 was removed from the lab');
});

test("what the owner must do comes first, and is said to others with the owner's name", () => {
  assert.strictEqual(say({ state: 'problem', why: 'permission', offline: true }).title, 'Allow uploads');
  assert.strictEqual(say({ state: 'waiting', need: 'workdrive' }).title, 'Connect WorkDrive again');
  const theirs = say({ state: 'problem', why: 'workdrive' }, { mine: false, owner: 'Meera' });
  assert.deepStrictEqual([theirs.title, theirs.need], ['Meera must connect WorkDrive again', 'workdrive']);
});

test('asked often only while something can move by itself', () => {
  assert.ok(W.moving(undefined) && W.moving({ state: 'waiting' }) && W.moving({ state: 'uploading' }));
  for (const u of [{ state: 'done' }, { state: 'stalled' }, { state: 'uploading', offline: true }, { state: 'waiting', need: 'permission' }, { state: 'problem', why: 'failed' }]) assert.ok(!W.moving(u), JSON.stringify(u));
});

test('a Mac\'s own upload is named as one', () => {
  assert.strictEqual(say({ state: 'waiting' }, { laptop: '' }).title, 'Getting ready on your Mac');
  assert.match(say({ state: 'problem', why: 'failed' }, { laptop: '' }).line, /Open Greenroom Lab on your Mac/);
});
