'use strict';
// accounts.md A1: an operator acts as one only once the crew session is bound to a signed-in Catalyst user.
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const C = require('../appsail/cohost-rules');

function fakeStore() {
  const s = { sessions: {} };
  return Object.assign(s, { async getSession(c) { return s.sessions[c] || null; }, async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; }, async endSession(c, now) { s.sessions[c].expires_at = now; }, async closeSession(c) { s.sessions[c].is_open = false; }, async createSession(x) { s.sessions[x.code] = x; } });
}
const noTimers = () => ({ unref() {} });
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 37 + i * 11) % 251);
const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(100, 1)]);
function fakeRes() {
  const r = new EventEmitter(); r.chunks = [];
  r.write = (c) => { r.chunks.push(c); return true; }; r.end = () => r.emit('close'); r.text = () => r.chunks.join('');
  return r;
}

async function setup({ requireSignIn = true } = {}) {
  const store = fakeStore();
  const cohost = makeCohost({ legacyKnock: true, randomBytes: rnd, setInterval: noTimers, startSeq: 0, requireSignIn });
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { teamCode: code, hostKey } = created.body;
  let clock = 2000;
  // `user` is what the REQUEST is signed in as (app.js passes auth.userFor(req)); null = signed out.
  const call = (method, path, o = {}) => cohost.handle({
    method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: o.raw || null,
    store, now: o.now || (clock += 1000), ip: '1.1.1.1', limits: null, user: async () => (o.user === undefined ? null : o.user),
  });
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  const joined = async (name, role) => {
    const j = await call('POST', '/join', { body: { code, name } });
    const admit = await call('POST', `/${code}/admit`, { headers: host, body: { id: j.body.knockId, allow: true, role } });
    return { id: j.body.knockId, q: { t: j.body.cohostToken }, admit };
  };
  const state = (rev = 1) => call('POST', `/${code}/state`, { headers: host, body: { rev, state: { recording: false } } });
  return { cohost, call, code, host, joined, state };
}
const ADA = { userId: '42', email: 'ada@x.org', name: 'Ada L' };
const act = (c, p, id, type = 'record') => c.call('POST', `/${c.code}/action`, { query: p.q, body: { id, rev: 1, type } });

test('an operator who is not signed in is refused operator actions with the sign-in code; a moderator gets the usual refusal', async () => {
  const c = await setup(); await c.state();
  const op = await c.joined('Ravi', 'operator');
  assert.strictEqual(op.admit.body.needsSignIn, true, 'the host can still allow them: the sign-in comes next');
  const r = await act(c, op, 'a1');
  assert.strictEqual(r.status, 403);
  assert.deepStrictEqual(r.body, { error: C.NEEDS_SIGNIN, code: C.SIGNIN_CODE });
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: op.q })).body.signedIn, false);
  const mod = await c.joined('Meera', 'moderator');
  const m = await act(c, mod, 'a2');
  assert.deepStrictEqual(m.body, { error: C.NEEDS_OPERATOR });
});

test('signing in binds the crew session to the request user: operator actions now go through, and the Mac is told the user', async () => {
  const c = await setup(); await c.state();
  const op = await c.joined('Ravi', 'operator');
  assert.strictEqual((await c.call('POST', `/${c.code}/signin`, { query: op.q })).status, 401, 'no session on the request: nothing is bound');
  const r = await c.call('POST', `/${c.code}/signin`, { query: op.q, user: ADA });
  assert.strictEqual(r.status, 200);
  assert.strictEqual(r.body.signedIn, true);
  assert.strictEqual((await act(c, op, 'a1')).status, 200);
  const list = (await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.cohosts[0];
  assert.deepStrictEqual([list.signedIn, list.userId, list.email, list.needsSignIn], [true, '42', 'ada@x.org', false]);
  const ev = (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host, query: { after: '0' } })).body.events;
  const u = ev.find((e) => e.type === 'user');
  assert.deepStrictEqual([u.data.id, u.data.userId, u.data.email], [op.id, '42', 'ada@x.org']);
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: op.q })).body.signedIn, true);
});

test('what the page sends never counts: ids in the body or headers do not bind a user', async () => {
  const c = await setup(); await c.state();
  const op = await c.joined('Ravi', 'operator');
  const r = await c.call('POST', `/${c.code}/signin`, { query: op.q, body: { userId: '1', email: 'boss@x.org' }, headers: { 'x-user-id': '1' } });
  assert.strictEqual(r.status, 401);
  assert.strictEqual((await act(c, op, 'a1')).status, 403);
  // A bad token cannot bind either, whoever the request is signed in as.
  assert.strictEqual((await c.call('POST', `/${c.code}/signin`, { query: { t: 'nope' }, user: ADA })).status, 403);
});

test('crew browsers learn only signedIn; the user id and email go to the Mac (host key) alone', async () => {
  const c = await setup(); await c.state();
  const op = await c.joined('Ravi', 'operator'); const mod = await c.joined('Meera', 'moderator');
  await c.call('POST', `/${c.code}/signin`, { query: op.q, user: ADA });
  const poll = await c.call('GET', `/${c.code}/poll`, { query: { ...mod.q, rev: '1' } });
  const raven = poll.body.cohosts.find((x) => x.id === op.id);
  assert.deepStrictEqual([raven.signedIn, raven.userId, raven.email], [true, undefined, undefined]);
  assert.deepStrictEqual(poll.body.you, { signedIn: false, needsSignIn: false });
  assert.doesNotMatch(JSON.stringify(poll.body), /ada@x\.org/);
});

test('moderators are never asked: they work without signing in, and may sign in by choice (the user is recorded too)', async () => {
  const c = await setup(); await c.state();
  const mod = await c.joined('Meera', 'moderator');
  assert.strictEqual(mod.admit.body.needsSignIn, false);
  assert.strictEqual((await act(c, mod, 'n1', 'note')).status === 403, false, 'a moderator action is not refused for lack of sign-in');
  const poll = await c.call('GET', `/${c.code}/poll`, { query: { ...mod.q, rev: '0' } });
  assert.strictEqual(poll.body.you.needsSignIn, false);
  await c.call('POST', `/${c.code}/signin`, { query: mod.q, user: ADA });
  const list = (await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.cohosts[0];
  assert.deepStrictEqual([list.role, list.signedIn, list.userId], ['moderator', true, '42']);
});

test('promoting a moderator to operator: they need to sign in first unless already signed in', async () => {
  const c = await setup(); await c.state();
  const a = await c.joined('Meera', 'moderator'); const b = await c.joined('Kofi', 'moderator');
  await c.call('POST', `/${c.code}/signin`, { query: b.q, user: ADA });
  const ra = await c.call('POST', `/${c.code}/role`, { headers: c.host, body: { id: a.id, role: 'operator' } });
  assert.deepStrictEqual([ra.body.role, ra.body.needsSignIn], ['operator', true]);
  assert.strictEqual((await act(c, a, 'r1')).status, 403);
  const rb = await c.call('POST', `/${c.code}/role`, { headers: c.host, body: { id: b.id, role: 'operator' } });
  assert.strictEqual(rb.body.needsSignIn, false);
  assert.strictEqual((await act(c, b, 'r2')).status, 200);
});

test('an unsigned operator gets no live picture or levels and is not counted as watching; signing in turns them on', async () => {
  const c = await setup(); await c.state();
  const op = await c.joined('Ravi', 'operator');
  const res = fakeRes();
  const sub = await c.call('GET', `/${c.code}/stream`, { query: op.q });
  c.cohost.subscribe(res, sub.stream, { ip: '1.1.1.1' });
  const pv = await c.call('POST', `/${c.code}/preview`, { headers: c.host, raw: JPEG });
  assert.strictEqual(pv.body.watching, 0, 'the Mac is told nobody is watching, so it sends no pictures');
  assert.doesNotMatch(res.text(), /event: preview/);
  const got = await c.call('GET', `/${c.code}/preview`, { query: op.q });
  assert.deepStrictEqual([got.status, got.body.code], [403, C.SIGNIN_CODE]);
  const upload = await c.call('POST', `/${c.code}/upload`, { query: op.q, body: { name: 'a.png', size: 10, type: 'image/png' } });
  assert.deepStrictEqual([upload.status, upload.body.code], [403, C.SIGNIN_CODE]);
  const title = await c.call('POST', `/${c.code}/title`, { query: op.q, body: { title: 'x' } });
  assert.notStrictEqual(title.status, 200);
  await c.call('POST', `/${c.code}/signin`, { query: op.q, user: ADA });
  assert.match(res.text(), /event: preview/, 'the preview that was waiting is announced to them now');
  assert.strictEqual((await c.call('GET', `/${c.code}/preview`, { query: op.q })).status, 200);
  assert.strictEqual((await c.call('POST', `/${c.code}/preview`, { headers: c.host, raw: JPEG })).body.watching, 1);
});

test('signin is idempotent, and rejoining with the token keeps the user', async () => {
  const c = await setup(); await c.state();
  const op = await c.joined('Ravi', 'operator');
  await c.call('POST', `/${c.code}/signin`, { query: op.q, user: ADA });
  assert.strictEqual((await c.call('POST', `/${c.code}/signin`, { query: op.q, user: ADA })).status, 200);
  const back = await c.call('POST', '/join', { body: { code: c.code, cohostToken: op.q.t } });
  assert.strictEqual(back.body.signedIn, true);
  assert.strictEqual(back.body.needsSignIn, false);
});

test('without requireSignIn (older tests, no accounts) operators work as before', async () => {
  const c = await setup({ requireSignIn: false }); await c.state();
  const op = await c.joined('Ravi', 'operator');
  assert.strictEqual(op.admit.body.needsSignIn, false);
  assert.strictEqual((await act(c, op, 'a1')).status, 200);
});

// Phase 1b (one-session.md 1.6, audit A1): onCrewJoined fires once per signed-in crew person, never for the signed out, never for presenters.
const { makeMemoryCache } = require('../appsail/live-cache');
const hookSetup = async ({ shared = null } = {}) => {
  const calls = [];
  const store = fakeStore();
  const mk = () => makeCohost({ legacyKnock: true, randomBytes: rnd, setInterval: noTimers, startSeq: 0, requireSignIn: true, claimSettleMs: 5, onCrewJoined: async (o) => { calls.push(o); }, ...(shared ? { liveCache: shared } : {}) });
  const cohost = mk();
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { teamCode: code, hostKey } = created.body;
  let clock = 2000;
  const callOn = (co) => (method, path, o = {}) => co.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: null, store, now: o.now || (clock += 1000), ip: '1.1.1.1', limits: null, user: async () => (o.user === undefined ? null : o.user) });
  const call = callOn(cohost);
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  const knock = async (c, name, role) => {
    const j = await c('POST', '/join', { body: { code, name } });
    await c('POST', `/${code}/admit`, { headers: host, body: { id: j.body.knockId, allow: true, role } });
    return { id: j.body.knockId, q: { t: j.body.cohostToken } };
  };
  return { calls, cohost, mk, callOn, call, code, host, knock, store, now: () => (clock += 1000) };
};

test('onCrewJoined: fires once when a signed-in person is admitted, and not again on sign-in again', async () => {
  const c = await hookSetup();
  const m = await c.knock(c.call, 'Meera', 'moderator');
  assert.strictEqual(c.calls.length, 0, 'signed out so far: nothing');
  await c.call('POST', `/${c.code}/signin`, { query: m.q, user: ADA });
  await c.call('POST', `/${c.code}/signin`, { query: m.q, user: ADA });
  assert.strictEqual(c.calls.length, 1);
  assert.deepStrictEqual([c.calls[0].userId, c.calls[0].email, c.calls[0].name, c.calls[0].role, c.calls[0].code], ['42', 'ada@x.org', 'Ada L', 'moderator', c.code]);
  assert.ok(c.calls[0].sessionKey, 'carries the session key');
});

test('onCrewJoined: never for a signed-out crew member, and a presenter is not a crew role', async () => {
  const c = await hookSetup();
  await c.knock(c.call, 'Ravi', 'operator');
  await c.knock(c.call, 'Meera', 'moderator');
  assert.strictEqual(c.calls.length, 0);
  const j = await c.call('POST', '/join', { body: { code: c.code, name: 'Pat' } });
  const r = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true, role: 'presenter' } });
  assert.strictEqual(r.status, 400, 'presenter is refused as a crew role');
  assert.strictEqual(c.calls.length, 0);
});

test('onCrewJoined: once across two instances sharing the roster', async () => {
  const cache = makeMemoryCache({ clock: () => 5000 });
  const c = await hookSetup({ shared: cache });
  const m = await c.knock(c.call, 'Meera', 'moderator');
  const B = c.mk();
  const sess = await c.store.getSessionByTeamCode(c.code);
  const L = require('../appsail/ledger-rules');
  const skey = L.sessionKey(sess);
  await B.ensureKey(skey, c.store, 3000);
  const onB = c.callOn(B);
  const both = await Promise.all([
    c.call('POST', `/${c.code}/signin`, { query: m.q, user: ADA }),
    onB('POST', `/${c.code}/signin`, { query: m.q, user: ADA }),
  ]);
  assert.deepStrictEqual(both.map((r) => r.status), [200, 200], 'both instances accepted the sign-in');
  assert.strictEqual(c.calls.length, 1, 'two instances bind the same person at once: one call');
});
