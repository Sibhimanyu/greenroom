'use strict';
// Live truth, pure rules (docs/specs/live-truth.md): liveness thresholds, room state, the gate, stamps, synthetic stop and its replacement, auto sections.
const test = require('node:test');
const assert = require('node:assert');
const LV = require('../appsail/live-rules');

let q = 0;
const ev = (kind, at, o = {}) => ({ seq: String(++q), eid: o.eid || 'e' + q, kind, ver: o.ver || 1, cid: 'c' + q, by: { id: 'mac' }, at, take_ms: o.take_ms ?? null, end_ms: o.end_ms ?? null, take_no: o.take_no ?? null, data: o.data || {} });
const rec = (...xs) => xs;

test('LT1: the host is live up to 20 s after its last call, lost after, gone after 10 min', () => {
  assert.strictEqual(LV.hostPhase(1000, 1000 + 20000), 'live');
  assert.strictEqual(LV.hostPhase(1000, 1000 + 20001), 'lost');
  assert.strictEqual(LV.hostPhase(1000, 1000 + 600000), 'lost');
  assert.strictEqual(LV.hostPhase(1000, 1000 + 600001), 'gone');
  assert.strictEqual(LV.hostPhase(0, 99999999), 'live', 'no call recorded yet counts as just now');
});

test('LT3: take_no is the count of rec.start; pause, resume, stop carry the take they belong to', () => {
  const none = [];
  assert.strictEqual(LV.takeNoFor('rec.start', 7, none), 1, 'server-assigned, whatever the Mac said');
  const one = rec(ev('rec.start', 1000, { take_no: 1 }));
  assert.strictEqual(LV.takeNoFor('rec.pause', null, one), 1);
  assert.strictEqual(LV.takeNoFor('rec.stop', 1, one), 1);
  const stopped = rec(ev('rec.start', 1000, { take_no: 1 }), ev('rec.stop', 5000, { take_no: 1 }));
  assert.strictEqual(LV.takeNoFor('rec.start', null, stopped), 2);
  assert.strictEqual(LV.takeNoFor('rec.stop', null, stopped), 1, 'the last take when none is open');
});

test('LT4: the room state: off, on, paused, takes and the pause total', () => {
  const s0 = LV.roomState({ events: [], now: 10 });
  assert.deepStrictEqual([s0.host, s0.ended, s0.recording, s0.takeNo, s0.takes, s0.pausedTotalMs], ['live', false, 'off', null, 0, 0]);
  const events = rec(ev('rec.start', 1000, { take_no: 1 }), ev('rec.pause', 4000), ev('rec.resume', 6000), ev('rec.pause', 9000));
  const s1 = LV.roomState({ events, now: 12000 });
  assert.deepStrictEqual([s1.recording, s1.takeNo, s1.pausedTotalMs, s1.startedAt, s1.pausedAt], ['paused', 1, 2000, 1000, 9000]);
  const s2 = LV.roomState({ events: [...events, ev('rec.stop', 11000)], now: 12000 });
  assert.deepStrictEqual([s2.recording, s2.takeNo, s2.takes], ['off', null, 1]);
  assert.strictEqual(LV.roomState({ hostLost: true, now: 1 }).host, 'lost');
  const ended = LV.roomState({ ended: true, endedBy: 'Ana', now: 1 });
  assert.strictEqual(ended.endedBy, 'Ana');
  assert.strictEqual(LV.publicRoom(ended).endedBy, undefined, 'the audience gets no names');
});

test('LT10: the gate: closed before take 1, between takes and while the host is lost; open (paused too) while a take is open', () => {
  assert.deepStrictEqual(LV.gate([], false), { ok: false, phase: 'before' });
  const open = rec(ev('rec.start', 1000, { take_no: 1 }));
  assert.deepStrictEqual(LV.gate(open, false), { ok: true });
  assert.deepStrictEqual(LV.gate([...open, ev('rec.pause', 2000)], false), { ok: true }, 'a paused take counts as open');
  assert.deepStrictEqual(LV.gate(open, true), { ok: false, phase: 'lost' });
  assert.deepStrictEqual(LV.gate([...open, ev('rec.stop', 3000)], false), { ok: false, phase: 'between' });
  assert.deepStrictEqual(LV.gateBody({ phase: 'lost' }), { error: 'not_recording', phase: 'lost' });
});

test('LT11: stamps come from the rec events in milliseconds; paused stands still; nothing open, no stamp', () => {
  const events = rec(ev('rec.start', 1000, { take_no: 1 }), ev('rec.pause', 4000), ev('rec.resume', 6000), ev('rec.stop', 9000), ev('rec.start', 20000, { take_no: 2 }));
  assert.strictEqual(LV.stamp(events, 500), null);
  assert.deepStrictEqual(LV.stamp(events, 3250), { take_ms: 2250, take_no: 1 });
  assert.deepStrictEqual(LV.stamp(events, 5000), { take_ms: 3000, take_no: 1 }, 'paused: the clock stands still at the pause point');
  assert.deepStrictEqual(LV.stamp(events, 8000), { take_ms: 5000, take_no: 1 });
  assert.strictEqual(LV.stamp(events, 12000), null, 'between takes');
  assert.deepStrictEqual(LV.stamp(events, 20500), { take_ms: 500, take_no: 2 });
});

test('LT5: a synthetic stop at the last host call time, only with a take open; a real stop for the same take replaces it', () => {
  assert.strictEqual(LV.syntheticStop([], 5000), null);
  const open = rec(ev('rec.start', 1000, { take_no: 1 }), ev('rec.pause', 4000), ev('rec.resume', 6000));
  const syn = LV.syntheticStop(open, 10000);
  assert.deepStrictEqual([syn.kind, syn.take_no, syn.at, syn.take_ms, syn.data], ['rec.stop', 1, 10000, 7000, { synth: true }]);
  assert.strictEqual(LV.syntheticStop(rec(ev('rec.start', 1000, { take_no: 1 }), ev('rec.stop', 2000)), 5000), null);
  const withSyn = [...open, ev('rec.stop', 10000, { eid: syn.eid, take_no: 1, data: { synth: true } })];
  assert.strictEqual(LV.gate(withSyn, false).ok, false, 'the synthetic stop closes the gate');
  assert.strictEqual(LV.replaceableStop(withSyn, 1).eid, syn.eid);
  assert.strictEqual(LV.replaceableStop(withSyn, 2), null, 'another take is not replaced');
  // the real stop is a newer version of the same eid: the real time wins
  const real = ev('rec.stop', 15000, { eid: syn.eid, take_no: 1, data: {}, ver: 2 });
  const after = [...withSyn, real];
  assert.strictEqual(LV.recsOf(after).filter((e) => e.kind === 'rec.stop').length, 1);
  assert.strictEqual(LV.recsOf(after).find((e) => e.kind === 'rec.stop').at, 15000);
  assert.strictEqual(LV.replaceableStop(after, 1), null, 'a real stop is final');
  // a new take after the loss counts as a new take
  assert.strictEqual(LV.takeNoFor('rec.start', null, after), 2);
});

const sec = (eid, take_no, take_ms, o = {}) => ({ seq: String(++q), eid, kind: 'section.start', ver: 1, cid: 'c' + q, by: { id: 'mac' }, at: 0, take_ms, end_ms: o.end_ms ?? null, take_no, data: o.data || { name: 'x' }, deleted: false });

test('LT13: the auto section is named by the on-air presenter card of the Mac snapshot (slideCards), never by a generic title', () => {
  const card = (o) => ({ id: 'presenter', title: 'Presenter\u2019s screen', onAir: true, isPresenter: true, ...o });
  assert.strictEqual(LV.onAirName({ slideCards: [card({ name: 'Asha' })] }), 'Asha');
  assert.strictEqual(LV.onAirName({ slideCards: [card({})] }), '', 'no person name: Part N');
  assert.strictEqual(LV.onAirName({ slideCards: [card({ name: 'Asha', onAir: false, standby: true }), card({ id: 'presenter2', name: 'Ben' })] }), 'Ben');
  assert.strictEqual(LV.onAirName({ slideCards: [{ id: 's1', title: 'Slide 1', onAir: true, isPresenter: false }] }), '');
  assert.strictEqual(LV.onAirName(null), '');
});

test('LT13: an auto section opens each take (presenter name, else Part N), once per take; the Mac\'s own opening renames it', () => {
  assert.deepStrictEqual(LV.autoSectionFor({ events: [], takeNo: 2, name: '' }), { take_no: 2, take_ms: 0, name: 'Part 2', cid: 'auto-take-2' });
  assert.strictEqual(LV.autoSectionFor({ events: [], takeNo: 1, name: 'Asha' }).name, 'Asha');
  assert.strictEqual(LV.autoSectionFor({ events: [sec('s0000000a', 1, 20)], takeNo: 1 }), null, 'deduped by take_no');
  const opening = sec('s0000000a', 1, 0, { data: { name: 'Part 1', source: 'auto', opening: true } });
  assert.deepStrictEqual(LV.openingDuplicate({ events: [opening], takeNo: 1, take_ms: 40, source: 'auto', name: 'Asha' }), { eid: 's0000000a', name: 'Asha' });
  assert.strictEqual(LV.openingDuplicate({ events: [opening], takeNo: 1, take_ms: 40, source: 'manual', name: 'X' }), null);
  assert.strictEqual(LV.openingDuplicate({ events: [opening], takeNo: 1, take_ms: 30000, source: 'auto', name: 'X' }), null);
});

test('LT14: the open section is closed at the stop; a real stop moves a server-made end; a person\'s own end stays', () => {
  const a = sec('s0000000a', 1, 0), b = sec('s0000000b', 1, 5000);
  assert.deepStrictEqual(LV.sectionToClose([a, b], 1, 9000), { eid: 's0000000b', end_ms: 9000 });
  assert.strictEqual(LV.sectionToClose([a, b], 2, 9000), null, 'a section never spans takes');
  const closed = sec('s0000000b', 1, 5000, { end_ms: 9000, data: { name: 'x', closedAtStop: true } });
  assert.deepStrictEqual(LV.sectionToClose([a, closed], 1, 12000), { eid: 's0000000b', end_ms: 12000 }, 'the real stop wins');
  assert.strictEqual(LV.sectionToClose([a, closed], 1, 9000), null);
  const own = sec('s0000000b', 1, 5000, { end_ms: 7000 });
  assert.strictEqual(LV.sectionToClose([a, own], 1, 9000), null);
});

test('LT20: the stale-code words', () => {
  assert.strictEqual(LV.STALE_LINE, 'That session has ended. Enter the new code from the host.');
});
