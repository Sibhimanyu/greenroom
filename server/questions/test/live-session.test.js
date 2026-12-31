'use strict';
// The session page with several recordings (live-truth.md D): the picker, one take's items, the preview address, the words.
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../../short-link/site/app/rules.js');

const d = {
  session: { started: 1000, ended: 9000 },
  takes: [{ no: 1, clips: 1, questions: 1, lengthMs: 60000 }, { no: 2, clips: 0, questions: 1, lengthMs: 30500 }],
  notes: [{ id: 'a', take: 5, takeNo: 1 }, { id: 'b', take: 7.25, takeNo: 2 }, { id: 'c', take: 1 }],
  questions: [{ id: 'q1', take: 9, takeNo: 1 }, { id: 'q2', take: 2.5, takeNo: 2 }],
  chat: [{ text: 'x', takeNo: 2, take: 3 }, { text: 'y', takeNo: 1, take: 4 }],
  reactions: { total: 3, buckets: [{ take: 1, takeNo: 1, n: 1 }, { take: 2, takeNo: 2, n: 2 }] },
  sections: [{ id: 's1', takeNo: 1, startMs: 0, endMs: null }, { id: 's2', takeNo: 2, startMs: 0, endMs: null }],
  recording: { length: 90, clips: [{ id: 'c1', start: 1, end: 5, takeNo: 1 }], questions: [] },
};

test('the picker shows only with two or more recordings', () => {
  assert.deepEqual(R.takeNos(d), [1, 2]);
  assert.equal(R.hasTakes(d), true);
  assert.equal(R.hasTakes({ takes: [{ no: 1 }] }), false);
  assert.equal(R.hasTakes({}), false);
  assert.equal(R.forTake({ takes: [{ no: 1 }], notes: [1] }, 1).notes.length, 1, 'one take: nothing is cut');
});
test('pickTake takes the asked recording when it exists, else the first', () => {
  assert.equal(R.pickTake(d, '2'), 2);
  assert.equal(R.pickTake(d, '7'), 1);
  assert.equal(R.pickTake(d, null), 1);
});
test('forTake keeps one take of every list; no take number means take 1', () => {
  const t1 = R.forTake(d, 1), t2 = R.forTake(d, 2);
  assert.deepEqual(t1.notes.map((n) => n.id), ['a', 'c']);
  assert.deepEqual(t2.notes.map((n) => n.id), ['b']);
  assert.deepEqual(t2.questions.map((q) => q.id), ['q2']);
  assert.equal(t2.chat.length, 1); assert.equal(t2.reactions.buckets.length, 1);
  assert.deepEqual(t2.sections.map((s) => s.id), ['s2']);
  assert.equal(t1.recording.clips.length, 1); assert.equal(t2.recording.clips.length, 0);
  assert.equal(t2.recording.length, 30.5, "the take's own length");
  assert.equal(t2.notes[0].take, 7.25, 'times are left alone: each take is its own clock');
});
test('an edit, an export or a section clip is not cut by take', () => {
  assert.equal(R.perTake(d, { kind: 'render' }), false);
  assert.equal(R.perTake(d, { kind: 'export' }), false);
  assert.equal(R.perTake(d, { kind: 'section' }), false);
  assert.equal(R.perTake(d, { kind: 'recording' }), true);
  assert.equal(R.perTake(d, null), true);
  assert.equal(R.perTake({ takes: [{ no: 1 }] }, null), false);
});
test('the preview address asks for the take, unless a source was picked', () => {
  assert.equal(R.previewQuery(2, '', ''), '?take=2');
  assert.equal(R.previewQuery(0, '', ''), '');
  assert.equal(R.previewQuery(2, 'render:5', ''), '?source=render%3A5');
  assert.equal(R.previewQuery(2, '', 's0123abcd'), '?source=section%3As0123abcd');
});
test('words', () => {
  assert.equal(R.takeLabel(2), 'Recording 2');
  assert.equal(R.takeOnMacOnly(2), 'Recording 2 is only on the host’s Mac');
});
test('a question the server stamped with its own take is placed by it, in the right take', () => {
  const m = R.buildModel(R.forTake(d, 2), {});
  const q = m.items.find((i) => i.id === 'q2');
  assert.ok(q && q.placed);
  assert.equal(q.start, 2.5);
  assert.equal(R.buildModel(R.forTake(d, 2), {}).items.some((i) => i.id === 'q1'), false);
});
