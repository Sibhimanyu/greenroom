'use strict';
// docs/specs/session-timeline.md T3: the recording facts the Mac sends, how the library keeps and returns them, and a note's end in the store.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const Module = require('node:module');
const TL = require('../appsail/timeline-rules');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { fakeLib } = require('./helpers-lib');

test('cleanRecording keeps good clips and question spans, drops bad ones, rounds to the millisecond', () => {
  const r = TL.cleanRecording({
    startedAt: 1_700_000_000_000.7, length: 600.12345, pauses: [[1_700_000_100_000, 1_700_000_130_000], [5, 1]],
    clips: [{ id: 'c-1', start: 10.0004, end: 70, at: 1_700_000_070_000 }, { id: 'bad', start: 5, end: 5 }, { id: 'neg', start: -1, end: 4 }, { id: 'a b', start: 1, end: 2 }, { start: 1, end: 2 }],
    questions: [{ id: '42', asked: 30.5, shows: [[120, 180], [300, null], [9, 3], 'x'], answered: 181 }, { id: '43', asked: null, shows: [], answered: null }, { id: '44', asked: 'soon' , shows: [[1, 2]] }],
  });
  assert.equal(r.v, 1); assert.equal(r.startedAt, 1_700_000_000_000); assert.equal(r.length, 600.123);
  assert.deepEqual(r.clips, [{ id: 'c-1', start: 10, end: 70, at: 1_700_000_070_000 }]);
  assert.deepEqual(r.questions, [{ id: '42', asked: 30.5, shows: [[120, 180], [300, null]], answered: 181 }, { id: '44', asked: null, shows: [[1, 2]], answered: null }]);
  assert.deepEqual(r.pauses, [[1_700_000_100_000, 1_700_000_130_000]]);
});

test('cleanRecording: nothing useful is null, pauses appear only when the Mac sent them, and the size is capped', () => {
  assert.equal(TL.cleanRecording(null), null); assert.equal(TL.cleanRecording('x'), null); assert.equal(TL.cleanRecording({ clips: [], questions: [] }), null);
  assert.equal('pauses' in TL.cleanRecording({ startedAt: 5 }), false);
  assert.deepEqual(TL.cleanRecording({ startedAt: 5, pauses: [] }).pauses, []);
  const many = Array.from({ length: 500 }, (_, i) => ({ id: 'q' + i, asked: i, shows: Array.from({ length: 30 }, (__, k) => [k, k + 1]), answered: i }));
  const r = TL.cleanRecording({ startedAt: 5, questions: many, clips: Array.from({ length: 300 }, (_, i) => ({ id: 'c' + i, start: i, end: i + 1 })) });
  assert.ok(r.clips.length <= TL.MAX_CLIPS && r.questions.length <= TL.MAX_QUESTIONS);
  assert.ok(JSON.stringify(r).length <= TL.MAX_JSON);
});

test('parseRecording only accepts our own text', () => {
  assert.equal(TL.parseRecording(''), null); assert.equal(TL.parseRecording('not json'), null); assert.equal(TL.parseRecording('{"v":2}'), null);
  assert.deepEqual(TL.parseRecording('{"v":1,"clips":[]}'), { v: 1, clips: [] });
});

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const KEY = 'host-key-1', T0 = 1_700_000_000_000;
function setup(opts) {
  const { lib, backend } = fakeLib(opts);
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const library = makeLibrary({ auth, libFor: () => lib });
  const store = {
    async getSession(code) { return { code, title: 'Optics', host_key_hash: crypto.createHash('sha256').update(KEY).digest('hex') }; },
    async listQuestions() { return []; },
    async listCrewRecords() { return [{ record: { kind: 'note', seq: 1, id: 'n1', by: { id: 'k', name: 'Bo', role: 'operator' }, text: 'Demo', at: T0 + 30_000, take: 12, takeEnd: 95, deleted: false, reactions: {} } }, { record: { kind: 'note', seq: 2, id: 'n2', by: { id: 'k', name: 'Bo', role: 'operator' }, text: 'Point', at: T0 + 40_000, take: 40, deleted: false, reactions: {} } }]; },
  };
  const call = (method, path, o = {}) => library.handle({ method, path, req: { user: ADA, headers: o.headers || {} }, headers: o.headers || {}, body: o.body || {}, store, now: T0 + 3_600_000 });
  const save = (recording) => call('POST', '/api/library/sessions', { headers: { 'x-greenroom': '1', 'x-host-key': KEY }, body: { code: '123456', title: 'Optics', started: T0, ended: T0 + 600_000, recording } });
  return { call, save, backend };
}

test('the library stores the recording facts with the session and returns them in the detail; notes carry their end', async () => {
  const s = setup();
  const rec = { startedAt: T0 + 5000, length: 580, clips: [{ id: 'c1', start: 60, end: 120 }], questions: [{ id: '9', asked: 30, shows: [[100, 150]], answered: 151 }] };
  const r = await s.save(rec);
  assert.equal(r.status, 200);
  const d = await s.call('GET', '/api/library/sessions/' + r.body.id);
  assert.equal(d.status, 200);
  assert.deepEqual(d.body.recording, { v: 1, ...rec });
  assert.deepEqual(d.body.notes.map((n) => [n.take, n.takeEnd]), [[12, 95], [40, null]]);
  // saving again with fewer facts replaces them; saving without any keeps what was there
  await s.save({ startedAt: T0 + 5000, clips: [] });
  assert.deepEqual((await s.call('GET', '/api/library/sessions/' + r.body.id)).body.recording.clips, []);
  await s.save(undefined);
  assert.ok((await s.call('GET', '/api/library/sessions/' + r.body.id)).body.recording, 'a save with no recording leaves it');
});

test('a session saved without recording facts has recording null; garbage is ignored, not an error', async () => {
  const s = setup();
  const a = await s.save(undefined);
  assert.equal(a.status, 200);
  assert.equal((await s.call('GET', '/api/library/sessions/' + a.body.id)).body.recording, null);
  assert.equal((await s.save({ clips: 'no', questions: 7 })).status, 200);
});

test('a Data Store without the timeline column never stops the session from saving', async () => {
  const s = setup();
  const orig = s.backend.update;
  s.backend.update = async (t, id, patch) => { if ('timeline' in patch) throw Object.assign(new Error('INVALID_COLUMN timeline'), { missingTable: true }); return orig(t, id, patch); };
  const r = await s.save({ startedAt: T0, clips: [{ id: 'c', start: 1, end: 2 }] });
  assert.equal(r.status, 200);
  assert.equal((await s.call('GET', '/api/library/sessions/' + r.body.id)).body.recording, null);
});

// store.js: end_s is written only for a note that has an end, and read back as takeEnd.
function loadStore(rows, inserted) {
  const fake = { initialize: () => ({ zcql: () => ({ executeZCQLQuery: async (q) => (/CrewNote/.test(q) ? rows.map((r) => ({ CrewNote: r })) : []) }), datastore: () => ({ table: () => ({ insertRow: async (r) => { inserted.push(r); return { ROWID: '1' }; } }) }) }) };
  const orig = Module._load;
  Module._load = function (request, ...rest) { return request === 'zcatalyst-sdk-node' ? fake : orig.call(this, request, ...rest); };
  delete require.cache[require.resolve('../appsail/store')];
  const { storeFor } = require('../appsail/store');
  Module._load = orig;
  return storeFor({});
}
test('store: a note row gets end_s only when the note has an end; an old row without it reads as no end', async () => {
  const inserted = [];
  const base = { kind: 'note', seq: 1, id: 'n1', by: { id: 'k', name: 'Bo', role: 'operator' }, text: 't', at: 5, take: 10, editedAt: null, deleted: false, reactions: {} };
  const st = loadStore([{ seq: 1, rid: 'n1', by_id: 'k', by_name: 'Bo', by_role: 'operator', body: 't', at_ms: 5, take_s: 10, deleted: false, reactions: '{}' }, { seq: 2, rid: 'n1', by_id: 'k', by_name: 'Bo', by_role: 'operator', body: 't', at_ms: 5, take_s: 10, end_s: 70, deleted: false, reactions: '{}' }], inserted);
  await st.insertCrewRecord('123456', { record: base });
  await st.insertCrewRecord('123456', { record: { ...base, seq: 2, takeEnd: 70 } });
  assert.equal('end_s' in inserted[0], false);
  assert.equal(inserted[1].end_s, 70);
  const back = (await st.listCrewRecords('123456')).filter((x) => x.record.kind === 'note').map((x) => x.record.takeEnd ?? null);
  assert.deepEqual(back, [null, 70]);
});
