'use strict';
// session-ledger.md L10 and phase 2's web timeline: a session is in the library from its start (live), End session finishes the same row, a session
// made signed out is added later, and the session page's question spans come from the ledger when it has them (the old snapshot otherwise).
const test = require('node:test');
const R = require('../appsail/session-rules');
const { stateOf } = require('../appsail/lifecycle');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const L = require('../appsail/ledger-rules');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'Ada@X.org', first_name: 'Ada', last_name: 'L' };
const BO = { user_id: 2, email_id: 'bo@x.org', first_name: 'Bo' };
const PAGE = { 'x-greenroom': '1' };
const KEY = 'host-key-1';
const T0 = 1_700_000_000_000;
const SESSION = { id: '53069000530566407', code: '123456', team_code: '654321', title: 'Optics', host_key_hash: crypto.createHash('sha256').update(KEY).digest('hex') };
const SKEY = L.sessionKey(SESSION);

function setup({ events = [], missing = [], now = T0 + 3_600_000, ledgerDown = false } = {}) {
  const { lib, backend } = fakeLib({ missing });
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const library = makeLibrary({ auth, libFor: () => lib });
  const asked = [];
  const store = {
    async getSession(code) { return code === '123456' ? SESSION : null; },
    async listQuestions() { return [{ id: '700001', text: 'Why blue?', name: 'Sam', votes: 1, status: 'answered', created: T0 + 60_000 }]; },
    async listSessionEvents(key) { if (ledgerDown) throw new Error('store down'); asked.push(key); return key === SKEY ? events : []; },
  };
  const call = (user, method, path, o = {}) => library.handle({ method, path, req: { user, headers: o.headers || {} }, headers: o.headers || {}, body: o.body || {}, store, now: o.now || now });
  const start = (user, over = {}) => call(user, 'POST', '/api/library/sessions', { headers: { ...PAGE, 'x-host-key': KEY }, body: { code: '123456', title: 'Optics', started: T0, ...over } });
  const local = (user, over = {}) => call(user, 'POST', '/api/library/sessions', { headers: PAGE, body: { key: '2026-12-19-rehearsal', title: 'Rehearsal', started: T0 - 5_000_000, ended: T0 - 4_000_000, ...over } });
  return { call, start, local, backend, lib, asked };
}

test('L10: a session is in the library from its start: no end, its owner, the session key, and an "open" mark', async () => {
  const s = setup();
  const r = await s.start(ADA);
  assert.equal(r.status, 200);
  assert.equal(r.body.open, true);
  const row = s.backend.tables.LibSession[0];
  assert.equal(row.owner_id, '1'); assert.equal(row.code, '123456'); assert.equal(Number(row.ended), 0);
  assert.equal(row.session_key, SKEY, 'the row carries the same key as the ledger');
  assert.deepEqual(s.backend.tables.LibAccess.map((a) => [a.email, a.role]), [['ada@x.org', 'owner']]);
  const list = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
  assert.equal(list.length, 1);
  assert.equal(list[0].open, true); assert.equal(list[0].ended, 0); assert.equal(list[0].endedUnexpectedly, undefined);
});

test('L10: End session finishes the SAME row: one LibSession, one set of access rows, the end and the crew filled in', async () => {
  const s = setup();
  const first = await s.start(ADA);
  const end = await s.start(ADA, { ended: T0 + 900_000, crew: [{ name: 'Walk-in', role: 'moderator' }] });
  assert.equal(end.body.id, first.body.id);
  assert.equal(end.body.open, false);
  assert.equal(s.backend.tables.LibSession.length, 1);
  assert.equal(s.backend.tables.LibAccess.length, 1);
  const row = s.backend.tables.LibSession[0];
  assert.equal(Number(row.ended), T0 + 900_000);
  assert.equal(row.session_key, SKEY);
  assert.equal(JSON.parse(row.crew)[0].name, 'Walk-in');
  const list = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
  assert.equal(list[0].open, undefined);
  // A start retried after the end (a slow network) never reopens it.
  await s.start(ADA);
  assert.equal(Number(s.backend.tables.LibSession[0].ended), T0 + 900_000);
  assert.equal(s.backend.tables.LibSession.length, 1);
});

test('L10: a later visit of the same room is another row; two people each get their own row for the same room', async () => {
  const s = setup();
  await s.start(ADA);
  await s.start(ADA, { started: T0 + 5_000_000 });
  await s.start(BO);
  assert.equal(s.backend.tables.LibSession.length, 3);
});

test('L10: a session that never ended is listed as ended unexpectedly once it is old; a crash leaves it in the library', async () => {
  const s = setup({ now: T0 + 13 * 3600_000 });
  await s.start(ADA);
  const list = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
  assert.equal(list[0].endedUnexpectedly, true);
  assert.equal(list[0].open, undefined);
});

test('L10: the session page of an open session reads notes and questions up to now (not up to a missing end)', async () => {
  const s = setup();
  const r = await s.start(ADA);
  const d = (await s.call(ADA, 'GET', '/api/library/sessions/' + r.body.id)).body;
  assert.equal(d.session.open, true);
  assert.deepEqual(d.questions.map((q) => q.id), ['700001']);
});

test('L10: signed out, then signed in: "Add to your account" makes the row (no room, no host key), once; adding again finds it', async () => {
  const s = setup();
  assert.equal((await s.call(null, 'POST', '/api/library/sessions', { headers: PAGE, body: { key: 'x', started: T0 } })).status, 401);
  const a = await s.local(ADA);
  assert.equal(a.status, 200);
  const row = s.backend.tables.LibSession[0];
  assert.equal(row.code, ''); assert.equal(row.session_key, 'l:2026-12-19-rehearsal');
  assert.equal(Number(row.ended), T0 - 4_000_000);
  assert.deepEqual(s.backend.tables.LibAccess.map((x) => [x.email, x.role]), [['ada@x.org', 'owner']]);
  const b = await s.local(ADA, { title: 'Rehearsal, renamed' });
  assert.equal(b.body.id, a.body.id);
  assert.equal(s.backend.tables.LibSession.length, 1);
  assert.equal(s.backend.tables.LibSession[0].title, 'Rehearsal, renamed');
  // Another account adding the same local key makes its own row (the Mac was signed in as someone else before).
  await s.local(BO);
  assert.equal(s.backend.tables.LibSession.length, 2);
  // A key that is not safe, or none at all, is refused; so is a device-less script (needs our page or a device).
  assert.equal((await s.local(ADA, { key: 'a/b' })).status, 400);
  assert.equal((await s.call(ADA, 'POST', '/api/library/sessions', { headers: {}, body: { key: 'x', started: T0 } })).status, 403);
});

test('degrades: a Data Store without the session_key column still saves, and the same session is still found by room code and start time', async () => {
  const s = setup();
  const realUpdate = s.lib.update;
  // The column is missing: the Data Store refuses a write that carries it (the lib layer keeps nothing but warns).
  const { backend } = s;
  const upd = backend.update;
  backend.update = async (t, id, patch) => { if ('session_key' in patch) throw Object.assign(new Error('INVALID_COLUMN session_key'), { missingTable: true }); return upd(t, id, patch); };
  void realUpdate;
  const a = await s.start(ADA);
  const b = await s.start(ADA, { ended: T0 + 1000 });
  assert.equal(b.body.id, a.body.id);
  assert.equal(backend.tables.LibSession.length, 1);
  assert.equal(backend.tables.LibSession[0].session_key, undefined);
  const l = await s.local(ADA);
  const l2 = await s.local(ADA);
  assert.equal(l2.body.id, l.body.id, 'with no key column a no-room session is found by its start time');
});

test('web timeline: the question spans come from the ledger when it has them, else from the old snapshot; clips stay from the snapshot', async () => {
  const ev = (seq, kind, qid, take_ms) => ({ seq: String(seq), eid: 'e' + seq, kind, at: T0 + seq * 1000, take_ms, take_no: 1, data: { qid }, by: { id: 'host' } });
  const events = [ev(1, 'question', '700001', 2000), ev(2, 'question.shown', '700001', 3000), ev(3, 'question.answered', '700001', 8000)];
  const withLedger = setup({ events });
  const made = await withLedger.start(ADA, { ended: T0 + 900_000, recording: { v: 1, startedAt: T0, length: 60, clips: [{ id: 'c1', start: 1, end: 4 }], questions: [{ id: 'snap', asked: 9, shows: [], answered: null }] } });
  const d = (await withLedger.call(ADA, 'GET', '/api/library/sessions/' + made.body.id)).body;
  assert.deepEqual(d.recording.questions, [{ id: '700001', asked: 2, shows: [[3, 8]], answered: 8 }]);
  assert.deepEqual(d.recording.clips, [{ id: 'c1', start: 1, end: 4 }]);
  assert.ok(withLedger.asked.includes(SKEY), 'read by the row\'s session key');
  const without = setup({ events: [] });
  const m2 = await without.start(ADA, { ended: T0 + 900_000, recording: { v: 1, startedAt: T0, length: 60, clips: [], questions: [{ id: 'snap', asked: 9, shows: [], answered: null }] } });
  const d2 = (await without.call(ADA, 'GET', '/api/library/sessions/' + m2.body.id)).body;
  assert.deepEqual(d2.recording.questions.map((q) => q.id), ['snap'], 'no ledger events: the snapshot stands');
  // A ledger that cannot be read (no table, a store error) is the same: the page still opens with the snapshot.
  const down = setup({ events, ledgerDown: true });
  const m3 = await down.start(ADA, { ended: T0 + 900_000, recording: { v: 1, startedAt: T0, length: 60, clips: [], questions: [{ id: 'snap', asked: 9, shows: [], answered: null }] } });
  const r3 = await down.call(ADA, 'GET', '/api/library/sessions/' + m3.body.id);
  assert.equal(r3.status, 200);
  assert.deepEqual(r3.body.recording.questions.map((q) => q.id), ['snap']);
});

test('web timeline: events outside the session\'s own time window (an earlier visit of a reused room) are not counted', async () => {
  const ev = (seq, at) => ({ seq: String(seq), eid: 'e' + seq, kind: 'question', at, take_ms: 1000, take_no: 1, data: { qid: 'q' + seq }, by: { id: 'audience' } });
  const s = setup({ events: [ev(1, T0 - 30 * 24 * 3600_000), ev(2, T0 + 5000)] });
  const made = await s.start(ADA, { ended: T0 + 900_000 });
  const d = (await s.call(ADA, 'GET', '/api/library/sessions/' + made.body.id)).body;
  assert.deepEqual(d.recording.questions.map((q) => q.id), ['q2']);
});

// ---- live-truth.md LT24: Live means a host is there
function setupRooms({ rooms = {}, bootAt = T0 } = {}) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  let clockNow = bootAt;
  const library = makeLibrary({ auth, libFor: () => lib, roomLive: (k) => rooms[k] || '', clock: () => clockNow });
  const store = { async getSession() { return SESSION; }, async listQuestions() { return []; }, async listSessionEvents() { return []; } };
  const list = async (now) => (await library.handle({ method: 'GET', path: '/api/library/sessions', req: { user: ADA, headers: {} }, headers: {}, body: {}, store, now })).body.sessions;
  return { library, backend, lib, list, setClock: (n) => { clockNow = n; }, rooms };
}
const roomRow = (over = {}) => ({ code: '123456', owner_id: '1', owner_name: 'Ada', owner_email: 'ada@x.org', title: 'Stage', started: T0, ended: 0, session_key: SKEY, mode: 'stage', crew: '[]', ...over });

test('LT24: an open room row is Live only while its room is here and its host is not lost', async () => {
  const s = setupRooms({ rooms: { [SKEY]: 'live' } });
  await s.lib.insert('LibSession', roomRow());
  let r = (await s.list(T0 + 60_000))[0];
  assert.equal(r.open, true); assert.equal(r.canConsole, true); assert.equal(r.notEnded, undefined);
  s.rooms[SKEY] = 'lost';
  r = (await s.list(T0 + 60_000))[0];
  assert.equal(r.open, undefined); assert.equal(r.canConsole, undefined); assert.equal(r.notEnded, true);
});

test('LT24: after a restart (no room) the row is Not ended for 10 minutes, then Ended unexpectedly; never Live, no console', async () => {
  const s = setupRooms({ bootAt: T0 + 6_000_000 });
  await s.lib.insert('LibSession', roomRow());
  let r = (await s.list(T0 + 6_000_000 + 60_000))[0];
  assert.equal(r.notEnded, true); assert.equal(r.open, undefined); assert.equal(r.canConsole, undefined);
  r = (await s.list(T0 + 6_000_000 + 11 * 60_000))[0];
  assert.equal(r.endedUnexpectedly, true); assert.equal(r.notEnded, undefined); assert.equal(r.open, undefined);
});

test('LT24: a roomless open row stays open on the Mac\'s word (12 h rule only)', async () => {
  const s = setupRooms({ bootAt: T0 });
  await s.lib.insert('LibSession', roomRow({ code: '', session_key: 'l:rec', mode: 'record' }));
  const r = (await s.list(T0 + 3_600_000))[0];
  assert.equal(r.open, true); assert.equal(r.canConsole, undefined);
});

test('LT24: the sweep ends an open room row with no room, flags it lost, and its pending invites then read Didn\'t join; it leaves live, young and roomless rows', async () => {
  const s = setupRooms({ rooms: { liveKey: 'live' }, bootAt: T0 });
  await s.lib.insert('LibSession', roomRow({ title: 'Gone' }));
  await s.lib.insert('LibSession', roomRow({ title: 'Here', session_key: 'liveKey' }));
  await s.lib.insert('LibSession', roomRow({ title: 'Rec', code: '', session_key: 'l:rec' }));
  await s.lib.insert('LibSession', roomRow({ title: 'Young', session_key: 'young', started: T0 + 20 * 60_000 }));
  assert.equal(await s.library.sweepGone({}, T0 + 5 * 60_000), 0, 'not before 10 minutes after the server started');
  assert.equal(await s.library.sweepGone({}, T0 + 25 * 60_000), 1);
  const rows = s.backend.tables.LibSession;
  const gone = rows.find((r) => r.title === 'Gone');
  assert.ok(Number(gone.ended) > 0); assert.equal(gone.ended_by, 'lost');
  assert.equal(R.inviteState({ state: 'pending' }, stateOf(gone, T0 + 25 * 60_000)), 'missed');
  for (const t of ['Here', 'Rec', 'Young']) assert.equal(Number(rows.find((r) => r.title === t).ended), 0, t);
  assert.equal((await s.list(T0 + 25 * 60_000)).find((r) => r.title === 'Gone').endedUnexpectedly, true);
});

test('LT25: the owner closes an open row of its own with the Mac\'s end time; not another person, not a live room; twice is the same answer', async () => {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const rooms = {};
  const library = makeLibrary({ auth, libFor: () => lib, roomLive: (k) => rooms[k] || '' });
  const store = { async getSession() { return null; }, async listQuestions() { return []; }, async listSessionEvents() { return []; } };
  const call = (user, id, body) => library.handle({ method: 'POST', path: `/api/library/sessions/${id}/close`, req: { user, headers: PAGE }, headers: PAGE, body, store, now: T0 + 9_000_000 });
  const { id } = await lib.insert('LibSession', roomRow());
  await lib.insert('LibAccess', { session: id, email: 'ada@x.org', role: 'owner', user_id: '1' });
  rooms[SKEY] = 'live';
  assert.equal((await call(ADA, id, { ended: T0 + 100 })).status, 409);
  rooms[SKEY] = '';
  assert.equal((await call(BO, id, { ended: T0 + 100 })).status, 404);
  const r = await call(ADA, id, { ended: T0 + 3_000_000 });
  assert.equal(r.status, 200); assert.equal(r.body.ended, T0 + 3_000_000);
  assert.equal(Number(backend.tables.LibSession[0].ended), T0 + 3_000_000); assert.equal(R.inviteState({ state: 'pending' }, stateOf(backend.tables.LibSession[0], T0 + 9_000_000)), 'missed');
  assert.equal((await call(ADA, id, { ended: T0 + 4_000_000 })).body.already, true);
});

test('a session that ended with no take is `recorded: false` in the list; a take, or a live session, is not', async () => {
  const rec = (seq, kind, at) => ({ seq: String(seq), eid: 'r' + seq, kind, at, take_ms: 0, take_no: 1, data: {}, by: { id: 'host' } });
  const quiet = setup({ events: [{ seq: '1', eid: 'e1', kind: 'question', at: T0 + 1000, take_ms: 0, take_no: 0, data: { qid: 'q1' }, by: { id: 'audience' } }] });
  await quiet.start(ADA, { ended: T0 + 600_000 });
  const row = (await quiet.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(row.recorded, false);
  const taken = setup({ events: [rec(1, 'rec.start', T0 + 1000), rec(2, 'rec.stop', T0 + 9000)] });
  await taken.start(ADA, { ended: T0 + 600_000 });
  assert.equal((await taken.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0].recorded, undefined);
  const open = setup({ events: [] });
  await open.start(ADA);
  assert.equal((await open.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0].recorded, undefined);
  // A committed cloud copy that holds no video (length 0) is not a cloud copy: recorded:false wins, no `cloud` on the row.
  const id = (await quiet.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0].id;
  quiet.backend.tables.LibPackage = [{ id: '501', session: id, owner_id: '1', folder_id: 'F', state: 'ready', committed: 1, size: 2000, length_s: 0, pkg_key: 'k' }];
  const withPkg = (await quiet.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(withPkg.recorded, false); assert.equal(withPkg.cloud, undefined); assert.equal(withPkg.hasPackage, false);
  quiet.backend.tables.LibPackage[0].length_s = 600;
  const withVideo = (await quiet.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(withVideo.recorded, undefined); assert.ok(withVideo.cloud);
});
