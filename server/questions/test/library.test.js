'use strict';
// accounts.md A4 to A7 (minimum): saving a session from a signed-in Mac, mine and shared, what a reader sees, sharing by email.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary, youtubeId, normEmail } = require('../appsail/library');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'Ada@X.org', first_name: 'Ada', last_name: 'L' };
const BO = { user_id: 2, email_id: 'bo@x.org', first_name: 'Bo' };
const CY = { user_id: 3, email_id: 'cy@x.org', first_name: 'Cy' };
const DI = { user_id: 4, email_id: 'di@x.org', first_name: 'Di' };
const PAGE = { 'x-greenroom': '1' };
const KEY = 'host-key-1';
const T0 = 1_700_000_000_000;

function fakeQuestionsStore() {
  return {
    async getSession(code) { return code === '123456' ? { code, team_code: '654321', title: 'Optics', host_key_hash: crypto.createHash('sha256').update(KEY).digest('hex') } : null; },
    async listQuestions(code, since, opened) {
      return [
        { id: 'q1', text: 'Why blue?', name: 'Sam', votes: 3, status: 'answered', created: T0 + 60_000, reply: 'private reply' },
        { id: 'q2', text: 'old visit', name: '', votes: 0, status: 'new', created: T0 - 999_999 },
        { id: 'q3', text: 'hidden one', name: '', votes: 0, status: 'hidden', created: T0 + 70_000 },
      ].filter((q) => q.created >= opened);
    },
    async listCrewRecords() {
      const n = (id, seq, text, extra = {}) => ({ record: { kind: 'note', seq, id, by: { id: 'k1', name: 'Bo', role: 'operator' }, text, at: T0 + 30_000, take: 12, deleted: false, reactions: { '+1': [{ id: 'host' }, { id: 'k2' }] }, ...extra } });
      const m = (id, from, to, text) => ({ record: { kind: 'message', seq: 5, id, from: { id: from, name: from === 'host' ? 'Ada' : 'Bo' }, to, text, at: T0 + 40_000 } });
      return [n('n1', 1, 'first draft'), n('n1', 2, 'Good point on slide 4'), n('n2', 3, 'gone', { deleted: true }), n('n3', 4, 'after the end', { at: T0 + 99_000_000 }),
        m('m1', 'host', 'k1', 'host to Bo'), m('m2', 'k1', 'host', 'Bo to host'), m('m3', 'k1', 'k2', 'Bo to Cy: private')];
    },
    async listReactionBuckets() { return [{ t: T0 + 20_000, take: 5, counts: { '👏': 4, '❤️': 1 } }, { t: T0 + 30_000, take: 15, counts: { '👏': 2 } }, { t: T0 + 99_000_000, take: null, counts: { '👏': 9 } }]; },
  };
}

function setup({ missing = [] } = {}) {
  const { lib, backend } = fakeLib({ missing });
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const crew = [{ id: 'k1', name: 'Bo', role: 'operator', userId: '2', email: 'bo@x.org' }, { id: 'k2', name: 'Cy', role: 'moderator', userId: '3', email: 'cy@x.org' }, { id: 'k3', name: 'Guest', role: 'moderator' }];
  const library = makeLibrary({ auth, libFor: () => lib, crewFor: (...codes) => (codes.includes('654321') ? crew : []) });
  const store = fakeQuestionsStore();
  const call = (user, method, path, o = {}) => library.handle({ method, path, req: { user, headers: o.headers || {} }, headers: o.headers || {}, body: o.body || {}, store, now: T0 + 3_600_000 });
  const save = (user, over = {}) => call(user, 'POST', '/api/library/sessions', { headers: { ...PAGE, 'x-host-key': KEY }, body: { code: '123 456', title: 'Optics, week 3', started: T0, ended: T0 + 600_000, crew: [{ name: 'Walk-in', role: 'moderator' }], ...over } });
  return { call, save, backend, lib };
}

test('a signed-out reader gets 401 everywhere', async () => {
  const s = setup();
  for (const [m, p] of [['GET', '/api/library/sessions'], ['POST', '/api/library/sessions'], ['GET', '/api/library/sessions/5']]) assert.equal((await s.call(null, m, p)).status, 401);
});

test('saving: the owner, the title, the crew with emails from the service, access rows for owner and signed-in crew', async () => {
  const s = setup();
  const r = await s.save(ADA);
  assert.equal(r.status, 200);
  const row = s.backend.tables.LibSession[0];
  assert.equal(row.owner_id, '1'); assert.equal(row.owner_email, 'ada@x.org', 'emails are kept in lower case');
  assert.equal(row.title, 'Optics, week 3'); assert.equal(row.code, '123456');
  const crew = JSON.parse(row.crew);
  assert.deepEqual(crew.map((c) => [c.name, c.role, c.email || null]), [['Bo', 'operator', 'bo@x.org'], ['Cy', 'moderator', 'cy@x.org'], ['Guest', 'moderator', null], ['Walk-in', 'moderator', null]]);
  assert.deepEqual(s.backend.tables.LibAccess.map((a) => [a.email, a.role]), [['ada@x.org', 'owner'], ['bo@x.org', 'editor'], ['cy@x.org', 'crew']]);
  assert.ok(s.backend.tables.LibAccess.every((a) => a.email !== 'bo@x.org' || a.role === 'editor'), 'an operator gets Can edit; a moderator stays Can view');
  // Saving again (the same visit) updates, never doubles, and keeps a video once known.
  await s.call(ADA, 'POST', `/api/library/sessions/${r.body.id}/video`, { headers: PAGE, body: { youtube: 'https://youtu.be/dQw4w9WgXcQ' } });
  const again = await s.save(ADA, { title: 'Renamed' });
  assert.equal(again.body.id, r.body.id);
  assert.equal(s.backend.tables.LibSession.length, 1); assert.equal(s.backend.tables.LibAccess.length, 3);
  assert.equal(s.backend.tables.LibSession[0].title, 'Renamed'); assert.equal(s.backend.tables.LibSession[0].youtube_id, 'dQw4w9WgXcQ');
  // Another visit with the same room code is another saved session.
  await s.save(ADA, { started: T0 + 5_000_000, ended: T0 + 5_100_000 });
  assert.equal(s.backend.tables.LibSession.length, 2);
});

test('saving needs the room’s host key, sane times and a code; the page header unless it is a device', async () => {
  const s = setup();
  assert.equal((await s.call(ADA, 'POST', '/api/library/sessions', { headers: { ...PAGE, 'x-host-key': 'wrong' }, body: { code: '123456', started: T0, ended: T0 + 1 } })).status, 403);
  assert.equal((await s.call(ADA, 'POST', '/api/library/sessions', { headers: PAGE, body: { code: '123456', started: T0, ended: T0 + 1 } })).status, 403);
  assert.equal((await s.call(ADA, 'POST', '/api/library/sessions', { headers: { ...PAGE, 'x-host-key': KEY }, body: { code: '999999', started: T0, ended: T0 + 1 } })).status, 403, 'a room that does not exist');
  assert.equal((await s.save(ADA, { code: 'abc' })).status, 400);
  assert.equal((await s.save(ADA, { ended: T0 - 1 })).status, 400);
  assert.equal((await s.save(ADA, { ended: T0 + 9e12 })).status, 400);
  assert.equal((await s.call(ADA, 'POST', '/api/library/sessions', { headers: { 'x-host-key': KEY }, body: { code: '123456', started: T0, ended: T0 + 1 } })).status, 403, 'a cookie call without the page header');
  assert.equal(s.backend.tables.LibSession, undefined);
});

test('mine and shared: the list, and who can open what', async () => {
  const s = setup();
  const id = (await s.save(ADA)).body.id;
  const adaList = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions;
  assert.equal(adaList.length, 1);
  assert.deepEqual([adaList[0].mine, adaList[0].role, adaList[0].title, adaList[0].crewCount], [true, 'owner', 'Optics, week 3', 4]);
  const cyList = (await s.call(CY, 'GET', '/api/library/sessions')).body.sessions;
  assert.deepEqual(cyList.map((x) => [x.id, x.mine, x.role, x.owner.name]), [[id, false, 'crew', 'Ada L']], 'a signed-in crew member has it shared with them');
  assert.ok(!('code' in cyList[0]));
  assert.equal((await s.call(DI, 'GET', '/api/library/sessions')).body.sessions.length, 0);
  assert.equal((await s.call(DI, 'GET', '/api/library/sessions/' + id)).status, 404, 'not shared = not there');
  assert.equal((await s.call(CY, 'GET', '/api/library/sessions/' + id)).status, 200);
  assert.equal((await s.call(ADA, 'GET', '/api/library/sessions/zzz')).status, 404);
});

test('what a reader sees: notes with authors, questions without hidden ones or private replies, reactions, and only their own chats', async () => {
  const s = setup();
  const id = (await s.save(ADA)).body.id;
  const owner = (await s.call(ADA, 'GET', '/api/library/sessions/' + id)).body;
  assert.deepEqual(owner.questions.map((q) => [q.text, q.name, q.votes, q.status]), [['Why blue?', 'Sam', 3, 'answered']]);
  assert.ok(!JSON.stringify(owner).includes('private reply'));
  assert.deepEqual(owner.notes.map((n) => [n.by, n.text, n.take, n.reactions]), [['Bo', 'Good point on slide 4', 12, { '+1': 2 }]], 'latest version, no deleted note, none after the end');
  assert.deepEqual(owner.reactions, { total: 7, byEmoji: { '👏': 6, '❤️': 1 }, buckets: [{ t: T0 + 20_000, take: 5, takeNo: null, n: 5 }, { t: T0 + 30_000, take: 15, takeNo: null, n: 2 }] });
  assert.deepEqual(owner.messages.map((m) => m.text), ['host to Bo', 'Bo to host'], 'the host sees the chats with the host, not Bo and Cy');
  assert.equal(owner.session.you.role, 'owner');
  assert.equal(owner.canShare, true);
  const bo = (await s.call(BO, 'GET', '/api/library/sessions/' + id)).body;
  assert.deepEqual(bo.messages.map((m) => m.text), ['host to Bo', 'Bo to host', 'Bo to Cy: private']);
  assert.equal(bo.canShare, true, 'an operator can share');
  const cy = (await s.call(CY, 'GET', '/api/library/sessions/' + id)).body;
  assert.deepEqual(cy.messages.map((m) => m.text), ['Bo to Cy: private']);
  assert.equal(cy.canShare, false); assert.equal(cy.people, undefined);
  assert.deepEqual(cy.messages[0], { id: 'm3', from: 'Bo', to: 'Cy', text: 'Bo to Cy: private', at: cy.messages[0].at });
});

test('sharing by email: owner and operators add, others cannot; remove; the list shows who', async () => {
  const s = setup();
  const id = (await s.save(ADA)).body.id;
  const share = (u, email, extra = {}) => s.call(u, 'POST', `/api/library/sessions/${id}/share`, { headers: PAGE, body: { email }, ...extra });
  assert.equal((await share(ADA, 'Di@X.org')).status, 200);
  assert.equal((await s.call(DI, 'GET', '/api/library/sessions')).body.sessions[0].role, 'invited');
  assert.equal((await share(ADA, 'di@x.org')).status, 200);
  assert.equal(s.backend.tables.LibAccess.filter((a) => a.email === 'di@x.org').length, 1, 'no double');
  assert.equal((await share(ADA, 'not an email')).status, 400);
  assert.equal((await share(CY, 'zed@x.org')).status, 403, 'a moderator cannot share');
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${id}/share`, { body: { email: 'q@x.org' } })).status, 403, 'page header');
  assert.equal((await share(BO, 'ed@x.org')).status, 200, 'an operator can');
  const people = (await s.call(ADA, 'GET', '/api/library/sessions/' + id)).body.people;
  assert.deepEqual(people.map((p) => p.email).sort(), ['ada@x.org', 'bo@x.org', 'cy@x.org', 'di@x.org', 'ed@x.org']);
  // Removing is the host's alone: an operator cannot, not even who they added; the owner row stays.
  assert.equal((await s.call(BO, 'POST', `/api/library/sessions/${id}/unshare`, { headers: PAGE, body: { email: 'di@x.org' } })).status, 403);
  assert.equal((await s.call(BO, 'POST', `/api/library/sessions/${id}/unshare`, { headers: PAGE, body: { email: 'ed@x.org' } })).status, 403, 'not even the one they added');
  assert.equal((await s.call(BO, 'DELETE', `/api/library/sessions/${id}/share/ed%40x.org`, { headers: PAGE })).status, 403);
  assert.equal((await s.call(CY, 'POST', `/api/library/sessions/${id}/unshare`, { headers: PAGE, body: { email: 'ed@x.org' } })).status, 403);
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { headers: PAGE, body: { email: 'ed@x.org' } })).status, 200);
  assert.equal((await s.call(ADA, 'DELETE', `/api/library/sessions/${id}/share/${encodeURIComponent('di@x.org')}`, { headers: PAGE })).status, 200);
  assert.equal((await s.call(DI, 'GET', `/api/library/sessions/${id}`)).status, 404);
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { headers: PAGE, body: { email: 'ada@x.org' } })).status, 400);
});

test('the video: only the owner, a link or an id', async () => {
  const s = setup();
  const id = (await s.save(ADA)).body.id;
  const set = (u, youtube) => s.call(u, 'POST', `/api/library/sessions/${id}/video`, { headers: PAGE, body: { youtube } });
  assert.equal((await set(CY, 'dQw4w9WgXcQ')).status, 403);
  assert.equal((await set(ADA, 'https://example.com/x')).status, 400);
  assert.equal((await set(ADA, 'https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=5')).body.youtubeId, 'dQw4w9WgXcQ');
  assert.equal((await s.call(CY, 'GET', '/api/library/sessions/' + id)).body.session.youtubeId, 'dQw4w9WgXcQ');
  assert.equal((await set(ADA, '')).body.youtubeId, '');
});

test('youtubeId and normEmail', () => {
  for (const v of ['dQw4w9WgXcQ', 'https://youtu.be/dQw4w9WgXcQ?si=x', 'youtube.com/watch?v=dQw4w9WgXcQ', 'https://m.youtube.com/embed/dQw4w9WgXcQ', 'https://www.youtube.com/shorts/dQw4w9WgXcQ']) assert.equal(youtubeId(v), 'dQw4w9WgXcQ', v);
  for (const v of ['', 'x', 'https://evil.example/watch?v=dQw4w9WgXcQ', 'https://youtube.com/watch?v=<script>', 5, null, 'javascript:alert(1)']) assert.equal(youtubeId(v), '', String(v));
  assert.equal(normEmail(' Ada@X.org '), 'ada@x.org');
  for (const v of ['a', "a'b@x.org", 'a b@x.org', 'a@x', '', null]) assert.equal(normEmail(v), '', String(v));
});

test('before the tables exist, saving and listing work in memory and the answer says so', async () => {
  const s = setup({ missing: ['LibSession', 'LibAccess', 'DeviceLink'] });
  const r = await s.save(ADA);
  assert.equal(r.body.stored, 'memory');
  assert.equal((await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions.length, 1);
  assert.equal((await s.call(CY, 'GET', '/api/library/sessions')).body.sessions.length, 1);
  assert.equal((await s.call(ADA, 'GET', '/api/library/sessions/' + r.body.id)).status, 200);
});

test('the list says how many notes and questions the newest sessions have, names the crew, and the detail carries the reaction series', async () => {
  const s = setup();
  await s.save(ADA);
  const list = (await s.call(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.equal(list.questionCount, 1, 'hidden and earlier questions are not counted');
  assert.equal(list.noteCount, 1, 'the latest version of a note, deleted and late ones left out');
  assert.ok(list.crew.some((c) => c.name === 'Bo'));
  assert.ok(list.crew.length <= 6);
  const d = (await s.call(ADA, 'GET', '/api/library/sessions/' + list.id)).body;
  assert.deepEqual(d.reactions.buckets.map((b) => [b.t, b.take, b.n]), [[T0 + 20_000, 5, 5], [T0 + 30_000, 15, 2]], 'one point per 10 s bucket, none after the end');
  assert.equal(d.reactions.total, 7);
});
