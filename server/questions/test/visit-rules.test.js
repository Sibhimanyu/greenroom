'use strict';
// visit-rules.js (audit A3): two visits of one room never share an item, and nothing falls between them.
const test = require('node:test');
const assert = require('node:assert/strict');
const V = require('../appsail/visit-rules');

const T = 1760000000000, MIN = 60000;
const a = { id: '1', started: T, ended: T + 10 * MIN }, b = { id: '2', started: T + 12 * MIN, ended: T + 20 * MIN };
const ev = (at, kind = 'chat', o = {}) => ({ eid: 'e' + at + kind, kind, at, seq: String(at), ver: 1, data: {}, ...o });
const wa = V.windowOf(a, [b], T + 60 * MIN), wb = V.windowOf(b, [a], T + 60 * MIN);

test('one visit alone: 10 minutes before (events) and after, as before', () => {
  const w = V.windowOf(a, [], T + 60 * MIN);
  assert.deepEqual([w.from, w.early, w.to], [T, T - 10 * MIN, T + 20 * MIN]);
});
test('the next visit ends the window; every moment belongs to exactly one visit', () => {
  assert.deepEqual([wa.to, wb.early, wb.from, wb.to], [b.started - 1, b.started, b.started, T + 30 * MIN]);
  const events = [];
  for (let at = T - 5 * MIN; at <= T + 30 * MIN; at += MIN / 2) events.push(ev(at));
  const inA = V.eventsOfVisit(events, wa), inB = V.eventsOfVisit(events, wb);
  assert.equal(inA.length + inB.length, events.length);
  assert.ok(inA.every((e) => e.at < b.started) && inB.every((e) => e.at >= b.started));
});
test('far apart visits keep their own 10 minutes, without overlap', () => {
  const c = { id: '3', started: T + 120 * MIN, ended: T + 130 * MIN };
  assert.equal(V.windowOf(a, [c], T + 200 * MIN).to, T + 20 * MIN);
  assert.equal(V.windowOf(c, [a], T + 200 * MIN).early, T + 110 * MIN);
});
test('an item goes with its first version; a section added later goes with its data.sid', () => {
  const q = [ev(T + MIN, 'question', { eid: 'q1', data: { qid: 1 } }), ev(T + 15 * MIN, 'question.answered', { eid: 'qe9', data: { qid: 1 } })];
  assert.equal(V.eventsOfVisit(q, wa).length, 2);
  assert.equal(V.eventsOfVisit(q, wb).length, 0);
  const late = ev(T + 3 * 24 * 60 * MIN, 'section.start', { eid: 's1', take_ms: 0, data: { sid: '1' } });
  assert.equal(V.eventsOfVisit([late], wa, { capped: false }).length, 1);
  assert.equal(V.eventsOfVisit([late], wb, { capped: false }).length, 0);
  const queued = [ev(T + MIN, 'section.start', { eid: 's2', take_ms: null }), ev(T + 13 * MIN, 'section.edit', { eid: 's2', take_ms: 0 })];
  assert.equal(V.eventsOfVisit(queued, wb, { capped: false }).length, 2, 'queued in the first, started by the next take');
  assert.equal(V.eventsOfVisit(queued, wa, { capped: false }).length, 0);
});
