'use strict';
// L13 to L24 through library.js and packages.js: rename with a rev, trash and restore, Recently deleted, purge, merge, create attaching.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'L' };
const BO = { user_id: 2, email_id: 'bo@x.org', first_name: 'Bo' };
const CY = { user_id: 3, email_id: 'cy@x.org', first_name: 'Cy' };
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000;
const DAY = 86_400_000;
const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json, arrayBuffer: async () => Buffer.from(JSON.stringify(json)) });

function setup({ wdDown = false } = {}) {
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const calls = [];
  const fetch = async (url, o = {}) => { calls.push({ url, method: o.method }); if (wdDown) throw new Error('network'); return jres(/\/files\/SECF\/files\?/.test(url) ? { data: [{ id: 'CLIPF1', attributes: { name: 's1-1.mp4' } }] } : { data: {} }); };
  const workdrive = { async tokenFor() { return { accessToken: 'T', dc: 'in', api: 'https://www.zohoapis.in', upload: 'u', download: 'd' }; } };
  const packages = makePackages({ libFor: () => lib, workdrive, fetch, clock: () => T0 });
  const ledgerGone = [], notesGone = [], questionsGone = [];
  const store = { async getSession() { return null; }, async listSessionEvents() { return []; }, async listQuestions() { return []; }, async deleteSessionLedger(k) { ledgerGone.push(k); }, async deleteCrewRecords(c) { notesGone.push(c); }, async deleteQuestions(c) { questionsGone.push(c); } };
  const library = makeLibrary({ auth, libFor: () => lib, packages, crewFor: () => [] });
  const call = (user, method, path, o = {}) => library.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, body: o.body || {}, query: o.query || {}, store, now: o.now || T0 });
  return { call, backend, lib, calls, ledgerGone, notesGone, questionsGone, library };
}
const start = (s, user, key = 'k1', title = 'Standup') => s.call(user, 'POST', '/api/library/sessions', { body: { key, title, started: T0 - 3600_000, ended: T0 - 1800_000 } });
const S = (id, tail = '') => `/api/library/sessions/${id}${tail}`;

test('rename: baseRev must match; a match bumps rev, a stale one answers 409 with the current title', async () => {
  const s = setup();
  const id = (await start(s, ADA)).body.id;
  const a = await s.call(ADA, 'PATCH', S(id), { body: { title: '  Board  meeting ', baseRev: 0 } });
  assert.deepEqual(a.body, { id, title: 'Board meeting', rev: 1 });
  const stale = await s.call(ADA, 'PATCH', S(id), { body: { title: 'Mine', baseRev: 0 } });
  assert.equal(stale.status, 409);
  assert.deepEqual(stale.body, { error: 'conflict', title: 'Board meeting', rev: 1 });
  assert.equal((await s.call(ADA, 'PATCH', S(id), { body: { title: '', baseRev: 1 } })).status, 400);
  const list = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
  assert.equal(list[0].rev, 1);
});

test('rename: can-edit people may, viewers and strangers may not; a replayed cid answers the same without a second bump', async () => {
  const s = setup();
  const id = (await start(s, ADA)).body.id;
  await s.call(ADA, 'POST', S(id, '/share'), { body: { email: 'bo@x.org', role: 'edit' } });
  await s.call(ADA, 'POST', S(id, '/share'), { body: { email: 'cy@x.org', role: 'view' } });
  assert.equal((await s.call(CY, 'PATCH', S(id), { body: { title: 'x', baseRev: 0 } })).status, 403);
  assert.equal((await s.call({ user_id: 9, email_id: 'z@x.org' }, 'PATCH', S(id), { body: { title: 'x', baseRev: 0 } })).status, 404);
  const first = await s.call(BO, 'PATCH', S(id), { body: { title: 'Bo title', baseRev: 0, cid: 'c-1' } });
  const again = await s.call(BO, 'PATCH', S(id), { body: { title: 'Bo title', baseRev: 0, cid: 'c-1' } });
  assert.deepEqual(again, first);
  assert.equal(first.body.rev, 1);
  assert.equal(s.backend.tables.LibSession[0].rev, 1);
});

test('save (End session) never takes back a title renamed since', async () => {
  const s = setup();
  const id = (await start(s, ADA, 'k1', 'Original')).body.id;
  await s.call(ADA, 'PATCH', S(id), { body: { title: 'Renamed', baseRev: 0 } });
  const again = await s.call(ADA, 'POST', '/api/library/sessions', { body: { key: 'k1', title: 'Original', started: T0 - 3600_000, ended: T0 - 1000 } });
  assert.equal(again.body.id, id);
  assert.equal(s.backend.tables.LibSession[0].title, 'Renamed');
  assert.equal(again.body.rev, 1);
});

test('trash: owner only, idempotent, hides the session from everyone else everywhere, the owner still reads it', async () => {
  const s = setup();
  const id = (await start(s, ADA)).body.id;
  await s.call(ADA, 'POST', S(id, '/share'), { body: { email: 'bo@x.org', role: 'edit' } });
  assert.equal((await s.call(BO, 'POST', S(id, '/trash'))).status, 403);
  const t = await s.call(ADA, 'POST', S(id, '/trash'), { body: { cid: 'c-t' } });
  assert.equal(t.status, 200);
  assert.equal(t.body.id, id); assert.equal(t.body.rev, 1);
  assert.equal(t.body.trashed, new Date(T0).toISOString());
  assert.equal(t.body.purgeAt, new Date(T0 + 30 * DAY).toISOString());
  const twice = await s.call(ADA, 'POST', S(id, '/trash'), { now: T0 + 5000 });
  assert.deepEqual(twice.body, t.body, 'already trashed: the same answer, no second bump');
  // Others: 404 on every read, and gone from their list.
  assert.equal((await s.call(BO, 'GET', S(id))).status, 404);
  assert.equal((await s.call(BO, 'GET', S(id, '/preview'))).status, 404);
  assert.equal((await s.call(BO, 'GET', S(id, '/package'))).status, 404);
  assert.equal((await s.call(BO, 'PATCH', S(id), { body: { title: 'x', baseRev: 1 } })).status, 404);
  assert.equal((await s.call(BO, 'GET', '/api/library/sessions')).body.sessions.length, 0);
  // The owner: not listed, still readable, rename refused (404), in the trashed list.
  assert.equal((await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions.length, 0);
  const own = await s.call(ADA, 'GET', S(id));
  assert.equal(own.status, 200); assert.ok(own.body.session.trashed);
  assert.equal((await s.call(ADA, 'PATCH', S(id), { body: { title: 'x', baseRev: 1 } })).status, 404);
  const bin = (await s.call(ADA, 'GET', '/api/library/sessions', { query: { trashed: '1' } })).body.sessions;
  assert.deepEqual(bin.map((r) => [r.id, r.purgeAt]), [[id, t.body.purgeAt]]);
  assert.equal((await s.call(BO, 'GET', '/api/library/sessions', { query: { trashed: '1' } })).body.sessions.length, 0, 'only the caller\'s own');
});

test('restore: owner only, brings it back for everyone, rev + 1; not trashed is a plain 200', async () => {
  const s = setup();
  const id = (await start(s, ADA)).body.id;
  await s.call(ADA, 'POST', S(id, '/share'), { body: { email: 'bo@x.org', role: 'view' } });
  assert.deepEqual((await s.call(ADA, 'POST', S(id, '/restore'))).body, { id, rev: 0 });
  await s.call(ADA, 'POST', S(id, '/trash'));
  assert.equal((await s.call(BO, 'POST', S(id, '/restore'))).status, 404);
  const r = await s.call(ADA, 'POST', S(id, '/restore'));
  assert.deepEqual(r.body, { id, rev: 2 });
  assert.equal((await s.call(BO, 'GET', S(id))).status, 200);
  assert.equal((await s.call(ADA, 'GET', '/api/library/sessions', { query: { trashed: '1' } })).body.sessions.length, 0);
});

test('trash with no trashed column answers 503 not_ready and keeps the session live', async () => {
  const s = setup();
  const id = (await start(s, ADA)).body.id;
  const real = s.backend.update;
  s.backend.update = async (t, i, patch) => { if ('trashed' in patch) throw Object.assign(new Error('no column'), { missingTable: true }); return real(t, i, patch); };
  const r = await s.call(ADA, 'POST', S(id, '/trash'));
  assert.equal(r.status, 503); assert.equal(r.body.code, 'not_ready');
  assert.equal((await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions.length, 1);
});

test('rev and updated columns missing: rename still works (rev stays 0)', async () => {
  const s = setup();
  const id = (await start(s, ADA)).body.id;
  const real = s.backend.update;
  s.backend.update = async (t, i, patch) => { if ('rev' in patch || 'updated' in patch) throw Object.assign(new Error('no column'), { missingTable: true }); return real(t, i, patch); };
  assert.equal((await s.call(ADA, 'PATCH', S(id), { body: { title: 'New', baseRev: 0 } })).status, 200);
  assert.equal(s.backend.tables.LibSession[0].title, 'New');
});

// A room session with a cloud copy, versions, a render, access, a grant, crew notes.
async function full(s) {
  const id = (await start(s, ADA)).body.id;
  const row = s.backend.tables.LibSession[0]; row.code = '123456';
  await s.call(ADA, 'POST', S(id, '/share'), { body: { email: 'bo@x.org', role: 'view' } });
  s.backend.tables.LibPackage = [{ id: '501', session: id, owner_id: '1', folder_id: 'FOLD1', state: 'ready', committed: 1 }];
  s.backend.tables.LibVersion = [{ id: '601', session: id }];
  s.backend.tables.LibRender = [{ id: '701', session: id }];
  s.backend.tables.LibGrant = [{ id: '801', session: id, email: 'bo@x.org' }];
  return id;
}

test('DELETE: owner only, only from Recently deleted, removes WorkDrive then every row', async () => {
  const s = setup();
  const id = await full(s);
  assert.equal((await s.call(ADA, 'DELETE', S(id))).body.error, 'not_trashed');
  assert.equal((await s.call(ADA, 'DELETE', S(id))).status, 409);
  await s.call(ADA, 'POST', S(id, '/trash'));
  assert.equal((await s.call(BO, 'DELETE', S(id))).status, 404);
  const r = await s.call(ADA, 'DELETE', S(id));
  assert.equal(r.status, 200);
  assert.ok(s.calls.some((c) => c.method === 'PATCH' && c.url.includes('FOLD1')), 'the WorkDrive folder was trashed');
  for (const t of ['LibSession', 'LibPackage', 'LibVersion', 'LibRender', 'LibAccess', 'LibGrant']) assert.equal((s.backend.tables[t] || []).length, 0, t);
  assert.deepEqual(s.ledgerGone.length, 1);
  assert.deepEqual(s.notesGone, ['123456']);
  assert.deepEqual(s.questionsGone, ['123456'], 'the audience questions, votes and reactions of the room go with it');
});

test('DELETE: the session\'s section clips go too (rows and their own WorkDrive files); a failing WorkDrive keeps them', async () => {
  const s = setup();
  const id = await full(s);
  s.backend.tables.LibSectionClip = [
    { id: '801', session: id, file_id: 'CLIPF1', folder_id: 'SECF', state: 'ready' }, { id: '802', session: id, file_id: '', state: 'failed' },
    { id: '803', session: 'other', file_id: 'CLIPF9', state: 'ready' },
  ];
  await s.call(ADA, 'POST', S(id, '/trash'));
  assert.equal((await s.call(ADA, 'DELETE', S(id))).status, 200);
  assert.ok(s.calls.some((c) => c.method === 'PATCH' && c.url.includes('CLIPF1')), 'the clip file was trashed in WorkDrive');
  assert.ok(!s.calls.some((c) => c.url.includes('CLIPF9')), 'another session\'s clip is not touched');
  assert.deepEqual(s.backend.tables.LibSectionClip.map((r) => r.id), ['803']);
  const d = setup({ wdDown: true });
  const id2 = await full(d);
  d.backend.tables.LibSectionClip = [{ id: '811', session: id2, file_id: 'CLIPF2', state: 'ready' }];
  await d.call(ADA, 'POST', S(id2, '/trash'));
  assert.equal((await d.call(ADA, 'DELETE', S(id2))).status, 503);
  assert.equal(d.backend.tables.LibSectionClip.length, 1, 'kept until WorkDrive says yes');
});

test('DELETE: WorkDrive unreachable keeps everything and says so; a room shared with another row keeps its ledger', async () => {
  const s = setup({ wdDown: true });
  const id = await full(s);
  await s.call(ADA, 'POST', S(id, '/trash'));
  const r = await s.call(ADA, 'DELETE', S(id));
  assert.equal(r.status, 503);
  assert.equal(s.backend.tables.LibSession.length, 1); assert.equal(s.backend.tables.LibPackage.length, 1);
  const s2 = setup();
  const id2 = await full(s2);
  s2.backend.tables.LibSession.push({ id: '999', owner_id: '1', code: '123456', started: T0 - 9 * DAY, title: 'Earlier visit' });
  await s2.call(ADA, 'POST', S(id2, '/trash'));
  assert.equal((await s2.call(ADA, 'DELETE', S(id2))).status, 200);
  assert.equal(s2.ledgerGone.length, 0); assert.equal(s2.notesGone.length, 0); assert.equal(s2.questionsGone.length, 0, 'questions stay while another row uses the room code');
});

test('purge after 30 days: the owner\'s list call and the sweep remove due rows only', async () => {
  const s = setup();
  const a = await full(s);
  const b = (await start(s, ADA, 'k2', 'Newer')).body.id;
  await s.call(ADA, 'POST', S(a, '/trash'), { now: T0 });
  await s.call(ADA, 'POST', S(b, '/trash'), { now: T0 + 20 * DAY });
  const bin = (await s.call(ADA, 'GET', '/api/library/sessions', { query: { trashed: '1' }, now: T0 + 31 * DAY })).body.sessions;
  assert.deepEqual(bin.map((r) => r.id), [b], 'the old one is purged by the list call');
  assert.equal(s.backend.tables.LibPackage.length, 0);
  // The sweep (the AppSail timer) does the same for rows nobody lists.
  const s2 = setup();
  const c = (await start(s2, ADA)).body.id;
  await s2.call(ADA, 'POST', S(c, '/trash'));
  await s2.library.sweep({}, {});   // the library's own clock is the real one: a 2023 trash is long due
  assert.equal(s2.backend.tables.LibSession.length, 0);
  await s2.library.sweep({}, {});   // throttled: a second call right away does nothing and does not throw
});

test('merge-duplicates: moves copy, versions, renders and access into the room row, removes the duplicate, is idempotent, own rows only', async () => {
  const s = setup();
  const room = (await start(s, ADA, 'k1', 'Room talk')).body.id;
  s.backend.tables.LibSession[0].code = '123456';
  const dup = (await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'cloud-1', title: 'Room talk (cloud)', started: T0 - 3600_000 + 120_000, lengthSeconds: 1500 } })).body.id;
  assert.notEqual(dup, room);
  s.backend.tables.LibVersion = [{ id: '601', session: dup }];
  await s.call(ADA, 'POST', S(dup, '/share'), { body: { email: 'bo@x.org', role: 'view' } });
  // another person's lookalike is never touched
  const other = (await s.call(BO, 'POST', '/api/library/packages', { body: { key: 'cloud-9', title: 'Bo', started: T0 - 3600_000, lengthSeconds: 60 } })).body.id;
  const r = await s.call(ADA, 'POST', '/api/library/merge-duplicates', { body: {} });
  assert.deepEqual(r.body, { merged: [{ from: dup, into: room }] });
  assert.ok(!s.backend.tables.LibSession.some((x) => x.id === dup));
  assert.ok(s.backend.tables.LibSession.some((x) => x.id === other));
  assert.equal(s.backend.tables.LibPackage.find((p) => p.pkg_key === 'cloud-1').session, room);
  assert.equal(s.backend.tables.LibVersion[0].session, room);
  assert.equal(s.backend.tables.LibAccess.filter((a) => String(a.session) === room && a.email === 'bo@x.org').length, 1);
  assert.equal(s.backend.tables.LibAccess.filter((a) => a.email === 'ada@x.org' && String(a.session) === room).length, 1, 'the owner is not doubled');
  assert.deepEqual((await s.call(ADA, 'POST', '/api/library/merge-duplicates', { body: {} })).body, { merged: [] });
});

test('packages create: attaches to the named row (own, not trashed), else to the row with the same session key; never a second copy', async () => {
  const s = setup();
  const id = (await start(s, ADA, 'folder-1', 'Real title')).body.id;
  const a = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'folder-1', title: 'Other title', sessionId: id, started: 5 } });
  assert.equal(a.body.id, id); assert.equal(a.body.existing, false);
  assert.equal(s.backend.tables.LibSession.length, 1, 'no new row');
  assert.equal(s.backend.tables.LibPackage[0].session, id);
  const again = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'folder-1', sessionId: id } });
  assert.deepEqual(again.body, { id, existing: true });
  // by session key, no sessionId
  const id2 = (await start(s, ADA, 'folder-2', 'Two')).body.id;
  assert.equal((await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'folder-2', title: 'Two' } })).body.id, id2);
  // not someone else's row, not a trashed row
  assert.equal((await s.call(BO, 'POST', '/api/library/packages', { body: { key: 'bo-1', sessionId: id2 } })).status, 404);
  const id3 = (await start(s, ADA, 'folder-3', 'Three')).body.id;
  await s.call(ADA, 'POST', S(id3, '/trash'));
  assert.equal((await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'folder-3', sessionId: id3 } })).status, 404);
  const fresh = await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'folder-3', title: 'Three' } });
  assert.notEqual(fresh.body.id, id3, 'a trashed row is not matched by key');
});

test('removing the cloud video keeps a roomless Record row (it has its key); a package-only row stays too (AC4)', async () => {
  const s = setup();
  const id = (await start(s, ADA, 'folder-1')).body.id;
  await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'folder-1', sessionId: id } });
  await s.call(ADA, 'POST', S(id, '/package/remove'), { body: {} });
  assert.equal(s.backend.tables.LibSession.length, 1);
  assert.equal((s.backend.tables.LibPackage || []).length, 0);
  const lone = (await s.call(ADA, 'POST', '/api/library/packages', { body: { key: 'lonely', title: 'L' } })).body.id;
  await s.call(ADA, 'POST', S(lone, '/package/remove'), { body: {} });
  assert.ok(s.backend.tables.LibSession.some((r) => r.id === lone));
});

test('sweepNow (the scheduled purge): purges due rows even right after the hourly sweep was throttled, with the room\'s questions', async () => {
  const s = setup();
  const b = (await start(s, ADA, 'k2', 'Fresh')).body.id;
  await s.call(ADA, 'POST', S(b, '/trash'), { now: Date.now() });
  await s.library.sweep({}, {});   // nothing is due; the hourly throttle is now on
  const a = (await start(s, ADA, 'k1', 'Old')).body.id;
  s.backend.tables.LibSession.find((r) => r.id === a).code = '654321';
  await s.call(ADA, 'POST', S(a, '/trash'), { now: T0 });
  await s.library.sweep({}, {});   // throttled: does nothing
  assert.equal(s.backend.tables.LibSession.length, 2);
  const store = { async getSession() { return null; }, async deleteQuestions(c) { s.questionsGone.push(c); }, async deleteCrewRecords() {}, async deleteSessionLedger() {} };
  const r = await s.library.sweepNow({}, store);
  assert.equal(r.busy, false);
  assert.deepEqual(s.backend.tables.LibSession.map((x) => x.id), [b], 'only the row trashed over 30 days ago is gone');
  assert.deepEqual(s.questionsGone, ['654321']);
});

test('a session trashed or purged says so to whatever hangs off it; a restore brings nothing back', async () => {
  const s = setup();
  const gone = [];
  const library = makeLibrary({ auth: makeAuth({ lookup: async (req) => req.user || null, libFor: () => s.lib }), libFor: () => s.lib, crewFor: () => [], onGone: async (_lib, row) => { gone.push(String(row.id)); } });
  const call = (method, path) => library.handle({ method, path, req: { user: ADA, headers: PAGE }, headers: PAGE, body: {}, query: {}, store: {}, now: T0 });
  const id = (await start(s, ADA)).body.id;
  await call('POST', S(id, '/trash'));
  await call('POST', S(id, '/restore'));
  assert.deepEqual(gone, [String(id)]);
  await call('POST', S(id, '/trash'));
  assert.equal((await call('DELETE', S(id))).status, 200);
  assert.deepEqual(gone, [String(id), String(id), String(id)]);
});
