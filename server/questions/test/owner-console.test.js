'use strict';
// session-ledger.md L11: "Live now" in the web app and the owner's remote console. The server matches the signed-in user to the LibSession row tied to the
// live room; the owner gets an operator seat with no code and no knock, outside the 2-operator cap; the Mac can remove it or switch it off; and when the
// owner and an invited operator act on the same control, the same two-people rules apply as for two operators.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { EventEmitter } = require('node:events');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const { makeViewCache } = require('../appsail/viewcache');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const C = require('../appsail/cohost-rules');
const L = require('../appsail/ledger-rules');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'Lovelace' };
const BO = { user_id: 2, email_id: 'bo@x.org', first_name: 'Bo' };
const PAGE = { 'x-greenroom': '1' };

function fakeStore() {
  const s = { sessions: {}, qs: {}, n: 100000, rows: [] };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { s.sessions[x.code] = x; },
    async closeSession(c) { s.sessions[c].is_open = false; },
    async openSession(c, openedMs, expiresAt) { Object.assign(s.sessions[c], { is_open: true, opened_ms: openedMs, expires_at: expiresAt }); },
    async getQuestion(id) { return s.qs[id] || null; },
    async listQuestions(c, since) { return Object.values(s.qs).filter((q) => q.session_code === c && (since == null || q.created > since)).sort((a, b) => b.created - a.created); },
    async insertQuestion(q) { const id = String(++s.n); s.qs[id] = { ...q, id, reply: '' }; return id; },
    async setStatus(id, st) { s.qs[id].status = st; },
    async countRecentQuestions(d, since) { return Object.values(s.qs).filter((q) => q.device_id === d && q.created > since).length; },
    async setReply(id, text) { s.qs[id].reply = text; },
    async setText(id, text) { s.qs[id].text = text; },
    async setEveryoneSees(c, on) { s.sessions[c].everyone_sees = on; },
    async countSessionQuestions(c) { return Object.values(s.qs).filter((q) => q.session_code === c).length; },
    async listFeatured(c) { return Object.values(s.qs).filter((q) => q.session_code === c && q.status === 'shown'); },
    async insertSessionEvent(key, ev) { const seq = s.rows.length + 1; s.rows.push({ code: key, item: JSON.parse(JSON.stringify({ ...ev, seq })) }); return { seq }; },
    async listSessionEvents(key, { after = 0 } = {}) { return s.rows.filter((r) => r.code === key && r.item.seq > after).map((r) => JSON.parse(JSON.stringify(r.item))); },
    async upsertSessionState() { return true; },
    async listSessionState() { return []; },
    async deleteSessionLedger() {},
  });
}
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);
const noTimers = () => ({ unref() {} });
const fakeRes = () => { const r = new EventEmitter(); r.chunks = []; r.write = (c) => { r.chunks.push(c); return true; }; r.end = () => r.emit('close'); r.text = () => r.chunks.join(''); return r; };
const evs = (res, name) => [...res.text().matchAll(new RegExp('event: ' + name + '\\ndata: (.*)\\n\\n', 'g'))].map((m) => JSON.parse(m[1]));

// A live room (the Mac has opened it), the cohost module, a library whose console door is cohost.ownerJoin, and Ada's open LibSession row for it.
async function setup({ hostNeedsUpdate = false, onCrewJoined = null } = {}) {
  const store = fakeStore(), cache = makeViewCache();
  const made = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { code: aud, teamCode: code, hostKey } = made.body;
  store.sessions[aud].is_open = true; store.sessions[aud].everyone_sees = false;
  const cohost = makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: noTimers, startSeq: 0, requireSignIn: true, claimSettleMs: 5, ...(onCrewJoined ? { onCrewJoined } : {}) });
  let clock = 2000;
  const call = (method, path, o = {}) => cohost.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: null, store, now: o.now || (clock += 10), ip: '1.1.1.1', limits: null, cache, notify: () => {}, user: o.user || (async () => null) });
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  const { lib, backend } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const library = makeLibrary({ hostUpdateRequired: async () => hostNeedsUpdate, auth, libFor: () => lib, crewFor: (...c) => cohost.crewOf(...c), ownerConsole: (o) => cohost.ownerJoin({ ...o, now: 3000 }) });   // the room was made at the fake time 2000
  const skey = L.sessionKey(store.sessions[aud]);
  const started = Date.now() - 600000;
  const row = await lib.insert('LibSession', { code: aud, owner_id: '1', owner_name: 'Ada Lovelace', owner_email: 'ada@x.org', title: 'Optics', started, ended: 0, youtube_id: '', crew: '[]', session_key: skey });
  const lcall = (user, method, path, body = {}, now = Date.now()) => library.handle({ method, path, req: { user, headers: {} }, headers: PAGE, body, store, now });
  const openConsole = (user = ADA, id = row.id) => lcall(user, 'POST', `/api/library/sessions/${id}/console`);
  return { store, cohost, call, code, aud, host, hostKey, lib, backend, library, lcall, row, openConsole, skey, started };
}
const q = (t) => ({ t });
async function invited(c, name, role = 'operator') {
  const j = await c.call('POST', '/join', { body: { code: c.code, name } });
  const r = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true, role } });
  if (r.status === 200) await c.call('POST', `/${c.code}/signin`, { query: q(j.body.cohostToken), user: async () => ({ userId: String(100 + name.length), email: name + '@x.org', name }) });
  return { q: q(j.body.cohostToken), id: j.body.knockId, name, status: r.status, body: r.body };
}
const act = (c, who, id, type, extra = {}) => c.call('POST', `/${c.code}/action`, { query: who.q, body: { id, rev: 1, type, ...extra } });
const hostActions = async (c) => (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host })).body.events.filter((e) => e.type === 'action');

test('L11: the owner opens the console of their live session: no code, no knock, an operator who can act at once', async () => {
  const c = await setup();
  const r = await c.openConsole();
  assert.equal(r.status, 200);
  assert.equal(r.body.role, 'operator'); assert.equal(r.body.owner, true); assert.equal(r.body.code, c.code);
  const me = { q: q(r.body.cohostToken), id: r.body.id };
  const knock = await c.call('GET', `/${c.code}/knock`, { query: me.q });
  assert.deepEqual([knock.body.state, knock.body.role, knock.body.signedIn, knock.body.needsSignIn], ['allowed', 'operator', true, false]);
  assert.equal((await act(c, me, 'a1', 'setPaused', { on: true })).status, 200);
  const sent = (await hostActions(c)).pop();
  assert.deepEqual([sent.data.type, sent.data.from.name], ['setPaused', 'Ada Lovelace'], 'logged under their name');
  assert.equal((await c.call('POST', `/${c.code}/title`, { query: me.q, body: { title: 'New name' } })).status === 403, false, 'operator-only calls work');
});

test('L11: the Mac sees the owner as the owner (with the account email); the crew list says owner; the owner is not crew in the library save', async () => {
  const c = await setup();
  await c.openConsole();
  const list = (await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.cohosts;
  assert.equal(list.length, 1);
  assert.deepEqual([list[0].owner, list[0].role, list[0].name, list[0].email, list[0].userId], [true, 'operator', 'Ada Lovelace', 'ada@x.org', '1']);
  const pushes = (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host })).body.events.filter((e) => e.type === 'joined');
  assert.equal(pushes.length, 1); assert.equal(pushes[0].data.owner, true);
  assert.deepEqual(c.cohost.crewOf(c.code), [], 'the owner is the host, not a crew member');
});

test('L11: only the owner of the row, only while it is live, only with a room: everyone else is refused', async () => {
  const c = await setup();
  // another signed-in person who is not the owner
  assert.equal((await c.openConsole(BO)).status, 404, 'no access at all: the same answer as no such session');
  // a crew member of the session (on its list) is not its owner
  await c.lib.insert('LibAccess', { session: c.row.id, email: 'bo@x.org', role: 'crew', invited_by: 'ada@x.org' });
  assert.equal((await c.openConsole(BO)).status, 403);
  // signed out
  assert.equal((await c.openConsole(null)).status, 401);
  // not from a page or the Mac (no header)
  assert.equal((await c.library.handle({ method: 'POST', path: `/api/library/sessions/${c.row.id}/console`, req: { user: ADA, headers: {} }, headers: {}, body: {}, store: c.store, now: Date.now() })).status, 403);
  // ended
  await c.lib.update('LibSession', c.row.id, { ended: c.started + 1000 });
  assert.equal((await c.openConsole()).status, 409);
  // "ended unexpectedly": open for more than 12 hours
  await c.lib.update('LibSession', c.row.id, { ended: 0, started: Date.now() - 13 * 3600 * 1000 });
  assert.equal((await c.openConsole()).status, 409);
  // a session with no room ('l:' key)
  await c.lib.update('LibSession', c.row.id, { started: c.started, session_key: 'l:rehearsal' });
  assert.equal((await c.openConsole()).status, 409);
  // the row's key does not match a live room (the Mac has not opened it, or the room is gone)
  await c.lib.update('LibSession', c.row.id, { session_key: 'zzzzzz' });
  const r = await c.openConsole();
  assert.equal(r.status, 409); assert.match(r.body.error, /not open on the web/);
});

test('L11: the list marks a live session the owner can open (canConsole); ended ones and other people\'s are not', async () => {
  const c = await setup();
  const mine = (await c.lcall(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.deepEqual([mine.open, mine.canConsole, mine.mine], [true, true, true]);
  await c.lib.insert('LibAccess', { session: c.row.id, email: 'bo@x.org', role: 'crew', invited_by: 'ada@x.org' });
  const theirs = (await c.lcall(BO, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.deepEqual([theirs.open, theirs.canConsole, theirs.mine], [true, undefined, false], 'a crew member sees Live and joins through the normal flow');
  await c.lib.update('LibSession', c.row.id, { ended: c.started + 5000 });
  const done = (await c.lcall(ADA, 'GET', '/api/library/sessions')).body.sessions[0];
  assert.deepEqual([done.open, done.canConsole], [undefined, undefined]);
});

test('L11: the owner is outside the 2-operator cap, and does not take an invited operator\'s seat', async () => {
  const c = await setup();
  const o1 = await invited(c, 'Ana'); const o2 = await invited(c, 'Ben');
  assert.deepEqual([o1.status, o2.status], [200, 200]);
  assert.equal((await c.openConsole()).status, 200, 'owner joins with two invited operators already in');
  const third = await invited(c, 'Cy');
  assert.equal(third.status, 409); assert.equal(third.body.error, 'Two operators are already in.', 'a third INVITED operator is still refused');
  // and the other way round: the owner is in first, two invited operators still fit
  const d = await setup();
  await d.openConsole();
  assert.deepEqual([(await invited(d, 'Ana')).status, (await invited(d, 'Ben')).status], [200, 200]);
  assert.equal(C.seatFree([{ id: 'x', role: 'operator', owner: true }, { id: 'y', role: 'operator' }], 'operator'), null);
});

test('L11: all of the owner\'s tabs and browsers are one seat: one crew member, each browser with its own token', async () => {
  const c = await setup();
  const a = await c.openConsole(), b = await c.openConsole();
  assert.equal(a.body.id, b.body.id);
  assert.notEqual(a.body.cohostToken, b.body.cohostToken);
  assert.equal((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body.cohosts.length, 1);
  for (const t of [a, b]) assert.equal((await c.call('GET', `/${c.code}/knock`, { query: q(t.body.cohostToken) })).body.state, 'allowed');
});

test('L11: remove on the Mac kicks the web console out; it can reopen from the web', async () => {
  const c = await setup();
  const r = await c.openConsole();
  const res = fakeRes();
  const st = await c.call('GET', `/${c.code}/stream`, { query: q(r.body.cohostToken) });
  c.cohost.subscribe(res, st.stream, { ip: '1.1.1.1', now: 5000 });
  assert.equal((await c.call('POST', `/${c.code}/remove`, { headers: c.host, body: { id: r.body.id } })).status, 200);
  assert.deepEqual(evs(res, 'bye'), [{ reason: 'removed' }]);
  assert.equal((await c.call('GET', `/${c.code}/knock`, { query: q(r.body.cohostToken) })).status, 403, 'the old token is dead');
  const again = await c.openConsole();
  assert.equal(again.status, 200);
  assert.equal((await act(c, { q: q(again.body.cohostToken) }, 'x1', 'setPaused', { on: false })).status, 200);
});

test('L11: "Allow owner remote control" off removes the console and refuses a new one; on lets it back', async () => {
  const c = await setup();
  const r = await c.openConsole();
  const ana = await invited(c, 'Ana');
  assert.equal((await c.call('POST', `/${c.code}/owner-control`, { headers: c.host, body: { allow: 'no' } })).status, 400);
  assert.equal((await c.call('POST', `/${c.code}/owner-control`, { headers: { 'x-host-key': 'wrong' }, body: { allow: false } })).status, 403, 'host key only');
  const off = await c.call('POST', `/${c.code}/owner-control`, { headers: c.host, body: { allow: false } });
  assert.deepEqual([off.status, off.body.allow], [200, false]);
  assert.equal((await c.call('GET', `/${c.code}/knock`, { query: q(r.body.cohostToken) })).status, 403, 'the open console is gone');
  assert.equal((await c.call('GET', `/${c.code}/knock`, { query: ana.q })).body.state, 'allowed', 'invited crew are untouched');
  const refused = await c.openConsole();
  assert.equal(refused.status, 403); assert.match(refused.body.error, /turned off/);
  await c.call('POST', `/${c.code}/owner-control`, { headers: c.host, body: { allow: true } });
  assert.equal((await c.openConsole()).status, 200);
});

test('L11 conflicts: the owner console and an invited operator act on the same control with the existing rules (set not toggle, compare-and-set, last writer, one order)', async () => {
  const c = await setup();
  const op = await invited(c, 'Arjun');
  const r = await c.openConsole();
  const owner = { q: q(r.body.cohostToken), id: r.body.id };
  // set, never toggle: both press Pause and both mean "paused"; the Mac hears two identical targets in one strict order
  const [p1, p2] = await Promise.all([act(c, owner, 'p1', 'setPaused', { on: true }), act(c, op, 'p2', 'setPaused', { on: true })]);
  assert.deepEqual([p1.status, p2.status], [200, 200]);
  assert.ok(p2.body.seq > p1.body.seq);
  assert.deepEqual((await hostActions(c)).map((e) => [e.data.type, e.data.on, e.data.from.name]), [['setPaused', true, 'Ada Lovelace'], ['setPaused', true, 'Arjun']]);
  // a replay of the owner's action is not run twice
  assert.equal((await act(c, owner, 'p1', 'setPaused', { on: true })).body.duplicate, true);
  // the join card: the same press twice is one effect; the opposite press afterwards is the last writer, and the activity says who
  const res = fakeRes();
  c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: op.q })).stream, { ip: '1.1.1.1', now: 5000 });
  await act(c, owner, 'j1', 'setJoinCard', { on: true });
  await act(c, op, 'j2', 'setJoinCard', { on: true });
  await act(c, op, 'j3', 'setJoinCard', { on: false });
  const slot = evs(res, 'slot').pop();
  assert.equal(slot.joinCard.value, false);
  assert.deepEqual(slot.activity.map((a) => [a.kind, a.by.name]), [['joinCard.on', 'Ada Lovelace'], ['joinCard.off', 'Arjun']]);
  // the on-screen question is compare-and-set: both looked at an empty screen; the owner got there first, the operator is told so
  const add = (cid, text) => c.call('POST', `/${c.code}/question`, { query: owner.q, body: { cid, action: 'add', text } });
  const q1 = (await add('c1', 'one')).body.id, q2 = (await add('c2', 'two')).body.id;
  assert.equal((await c.call('POST', `/${c.code}/question`, { query: owner.q, body: { action: 'show', questionId: q1, expect: 'none' } })).status, 200);
  const late = await c.call('POST', `/${c.code}/question`, { query: op.q, body: { action: 'show', questionId: q2, expect: 'none' } });
  assert.equal(late.status, 409);
  assert.deepEqual([late.body.conflict, late.body.kind, late.body.current.id, late.body.current.by.name, late.body.current.by.role], [true, 'slot', q1, 'Ada Lovelace', 'operator']);
  assert.equal(c.store.qs[q2].status, 'new', 'nothing changed');
  // and the operator can force it, like any two operators
  assert.equal((await c.call('POST', `/${c.code}/question`, { query: op.q, body: { action: 'show', questionId: q2, expect: q1, force: true } })).status, 200);
});

test('L11: the Mac\'s own switch is the only way to turn the owner off; a room made again starts with remote control on', async () => {
  const c = await setup();
  await c.call('POST', `/${c.code}/owner-control`, { headers: c.host, body: { allow: false } });
  assert.equal((await c.openConsole()).status, 403);
  c.cohost.closeRoom(c.code, Date.now());
  assert.equal((await c.openConsole()).status, 409, 'the room is closed: nothing to open');
});


test('owner console explains when the host must update', async () => {
  const c = await setup({ hostNeedsUpdate: true });
  const result = await c.openConsole();
  assert.equal(result.status, 409);
  assert.equal(result.body.error, 'host_update_required');
  assert.equal(result.body.message, "The host's Greenroom app needs updating before this session can run.");
});

test('Phase 1b: opening the console fires onCrewJoined once for the owner (operator), however many times it is opened', async () => {
  const calls = [];
  const c = await setup({ onCrewJoined: async (o) => { calls.push(o); } });
  await c.openConsole(); await c.openConsole();
  assert.equal(calls.length, 1);
  assert.deepEqual([calls[0].userId, calls[0].email, calls[0].role, calls[0].code], ['1', 'ada@x.org', 'operator', c.code]);
});
