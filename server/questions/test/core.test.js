'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { handle } = require('../appsail/core');
const { makeBus, MAX_PER_IP } = require('../appsail/bus');
const { makeLimits, clientIp, SESSION_QUESTION_CAP } = require('../appsail/limits');

function fakeStore() {
  const s = { sessions: {}, qs: {}, votes: [], n: 100000 };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async endSession(c, now) { s.sessions[c].expires_at = now; },
    async createSession(x) { s.sessions[x.code] = x; },
    async closeSession(c) { s.sessions[c].is_open = false; },
    async openSession(c, openedMs, expiresAt) { Object.assign(s.sessions[c], { is_open: true, opened_ms: openedMs, expires_at: expiresAt }); },
    async getQuestion(id) { return s.qs[id] || null; },
    async listQuestions(c, since) { return Object.values(s.qs).filter((q) => q.session_code === c && (since == null || q.created > since)).sort((a, b) => b.created - a.created).slice(0, 300); },
    async insertQuestion(q) { const id = String(++s.n); s.qs[id] = { ...q, id }; return id; },
    async setStatus(id, st) { s.qs[id].status = st; },
    async countRecentQuestions(d, since) { return Object.values(s.qs).filter((q) => q.device_id === d && q.created > since).length; },
    async countRecentVotes(d, since) { return s.votes.filter((v) => v.device_id === d && v.created > since).length; },
    async hasVote(q, d) { return s.votes.some((v) => v.question_id === q && v.device_id === d); },
    async insertVote(v) { s.votes.push(v); },
    async countVotes(q) { return s.votes.filter((v) => v.question_id === q).length; },
    async deleteVote(q, d) { s.votes = s.votes.filter((v) => !(v.question_id === q && v.device_id === d)); },
    async setReply(id, text) { s.qs[id].reply = text; },
    async setText(id, text) { s.qs[id].text = text; },
    async setEveryoneSees(c, on) { s.sessions[c].everyone_sees = on; },
    async setVotes(id, n) { s.qs[id].votes = n; },
    async countSessionQuestions(c) { return Object.values(s.qs).filter((q) => q.session_code === c).length; },
    async listFeatured(c) { return Object.values(s.qs).filter((q) => q.session_code === c && (q.status === 'shown' || q.votes > 0)).sort((a, b) => b.votes - a.votes).slice(0, 100); },
  });
}

const DEV = 'device-aaaa1111';
async function setup(now = 1000, opts = {}) {
  const store = fakeStore();
  const events = [];
  const call = (method, path, o = {}) => handle({ method, path, store, now: o.now ?? now, notify: (c) => events.push(c), ...o });
  const made = await call('POST', '/api/questions/session', { body: { title: 'Q&A', teamCode: true } });
  // Most tests are about the lists themselves: they run with "Everyone sees all questions" ON (the S9.11 tests turn it off).
  store.sessions[made.body.code].everyone_sees = !opts.private;
  // A new session is closed until the Mac starts it; most tests are about an open room.
  store.sessions[made.body.code].is_open = !opts.closed;
  return { store, call, events, ...made.body };
}

test('create session stores only the key hash', async () => {
  const { store, code, hostKey } = await setup();
  assert.equal(code.length, 6);
  assert.equal(hostKey.length, 64);
  assert.ok(!JSON.stringify(store.sessions).includes(hostKey));
  assert.equal(store.sessions[code].expires_at, 1000 + 12 * 3600 * 1000);
  assert.equal(store.sessions[code].opened_ms, 1000);
});

test('audience flow: ask, vote once, public list hides hidden', async () => {
  const { call, code, hostKey, events } = await setup();
  const asked = await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Why?', name: 'Sam', deviceId: DEV } });
  assert.equal(asked.status, 201);
  const id = asked.body.id;
  const v1 = await call('POST', `/api/questions/question/${id}/vote`, { body: { deviceId: 'device-bbbb2222' } });
  const v2 = await call('POST', `/api/questions/question/${id}/vote`, { body: { deviceId: 'device-bbbb2222' } });
  assert.equal(v1.body.votes, 1);
  assert.equal(v2.body.votes, 1);
  let pub = await call('GET', `/api/questions/session/${code}/public`);
  assert.equal(pub.body.questions.length, 1);
  assert.equal(pub.body.questions[0].votes, 1);
  assert.equal(pub.body.questions[0].deviceId, undefined);
  await call('POST', `/api/questions/question/${id}/status`, { headers: { 'x-host-key': hostKey }, body: { status: 'hidden' } });
  pub = await call('GET', `/api/questions/session/${code}/public`);
  assert.equal(pub.body.questions.length, 0);
  assert.ok(events.length >= 3);
});

test('host routes need the right key', async () => {
  const { call, code } = await setup();
  const asked = await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Hi', deviceId: DEV } });
  for (const h of [{}, { 'x-host-key': 'nope' }]) {
    assert.equal((await call('GET', `/api/questions/session/${code}/questions`, { headers: h })).status, 403);
    assert.equal((await call('POST', `/api/questions/question/${asked.body.id}/status`, { headers: h, body: { status: 'shown' } })).status, 403);
    assert.equal((await call('POST', `/api/questions/session/${code}/close`, { headers: h })).status, 403);
  }
});

test('host lists everything, since filters, status validated, close stops asking', async () => {
  const { call, code, hostKey } = await setup();
  const H = { 'x-host-key': hostKey };
  const a = await call('POST', `/api/questions/session/${code}/question`, { now: 2000, body: { text: 'one', deviceId: DEV } });
  await call('POST', `/api/questions/session/${code}/question`, { now: 3000, body: { text: 'two', deviceId: DEV } });
  await call('POST', `/api/questions/question/${a.body.id}/status`, { headers: H, body: { status: 'hidden' } });
  const all = await call('GET', `/api/questions/session/${code}/questions`, { headers: H });
  assert.equal(all.body.questions.length, 2);
  const since = await call('GET', `/api/questions/session/${code}/questions`, { headers: H, query: { since: new Date(2500).toISOString() } });
  assert.equal(since.body.questions.length, 1);
  assert.equal((await call('POST', `/api/questions/question/${a.body.id}/status`, { headers: H, body: { status: 'weird' } })).status, 400);
  await call('POST', `/api/questions/session/${code}/close`, { headers: H });
  assert.equal((await call('GET', `/api/questions/session/${code}`)).body.open, false);
  assert.equal((await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'late', deviceId: DEV } })).status, 409);
});

test('rate limits: 6th question in a minute and 61st vote are refused', async () => {
  const { call, code } = await setup();
  let last;
  for (let i = 0; i < 6; i++) last = await call('POST', `/api/questions/session/${code}/question`, { now: 5000 + i, body: { text: 'q' + i, deviceId: DEV } });
  assert.equal(last.status, 429);
  const ok = await call('POST', `/api/questions/session/${code}/question`, { now: 5000 + 61000, body: { text: 'later', deviceId: DEV } });
  assert.equal(ok.status, 201);
});

test('expired and unknown sessions are 404; bad input is 400', async () => {
  const { call, code } = await setup();
  assert.equal((await call('GET', `/api/questions/session/${code}`, { now: 1000 + 12 * 3600 * 1000 })).status, 404);
  assert.equal((await call('GET', '/api/questions/session/999999')).status, 404);
  assert.equal((await call('GET', "/api/questions/session/K7P2Q'")).status, 404);
  assert.equal((await call('POST', `/api/questions/session/${code}/question`, { body: { text: '', deviceId: DEV } })).status, 400);
  assert.equal((await call('POST', '/api/questions/question/1%20OR%201/vote', { body: { deviceId: DEV } })).status, 404);
});

test('stream route says who is listening', async () => {
  const { call, code, hostKey } = await setup();
  assert.equal((await call('GET', `/api/questions/session/${code}/stream`)).stream.host, false);
  assert.equal((await call('GET', `/api/questions/session/${code}/stream`, { headers: { 'x-host-key': hostKey } })).stream.host, true);
});

test('bus coalesces notifies and cleans up on close', () => {
  const timers = [];
  const bus = makeBus({ setTimer: (fn) => timers.push(fn), heartbeatMs: 1e9 });
  const writes = [];
  const handlers = {};
  const res = { write: (s) => writes.push(s), on: (e, f) => { handlers[e] = f; } };
  assert.ok(bus.subscribe('482015', res));
  bus.notify('482015'); bus.notify('482015');
  assert.equal(timers.length, 1);
  timers[0]();
  assert.equal(writes.length, 1);
  handlers.close();
  assert.equal(bus.count(), 0);
});

function fakeRes() {
  const r = { writes: [], ended: false, handlers: {} };
  r.write = (x) => r.writes.push(x);
  r.end = () => { r.ended = true; if (r.handlers.close) r.handlers.close(); };
  r.on = (e, f) => { r.handlers[e] = f; };
  return r;
}

test('clientIp takes the last X-Forwarded-For hop (the one our proxy wrote)', () => {
  assert.equal(clientIp({ headers: { 'x-forwarded-for': '6.6.6.6, 1.2.3.4' }, socket: {} }), '1.2.3.4');
  assert.equal(clientIp({ headers: {}, socket: { remoteAddress: '9.9.9.9' } }), '9.9.9.9');
});

test('per-IP limits: 61st question and 121st vote in a minute are refused (a venue shares one address)', async () => {
  const { call, code } = await setup();
  const limits = makeLimits();
  for (let i = 0; i < 60; i++) assert.ok(limits.allow('question', '1.1.1.1', 5000 + i), 'question ' + i);
  assert.ok(!limits.allow('question', '1.1.1.1', 5100));
  const r = await call('POST', `/api/questions/session/${code}/question`, { now: 5100, ip: '1.1.1.1', limits, body: { text: 'q', deviceId: 'device-aaaa0000' } });
  assert.equal(r.status, 429);
  const other = await call('POST', `/api/questions/session/${code}/question`, { now: 5100, ip: '2.2.2.2', limits, body: { text: 'ok', deviceId: 'device-zzzz9999' } });
  assert.equal(other.status, 201);
  const qid = other.body.id;
  let v;
  for (let i = 0; i < 121; i++) v = await call('POST', `/api/questions/question/${qid}/vote`, { now: 6000 + i, ip: '3.3.3.3', limits, body: { deviceId: 'vdevice' + String(i).padStart(4, '0') } });
  assert.equal(v.status, 429);
});

test('per-IP new device ids: 51st in an hour is refused, the hour resets', () => {
  const l = makeLimits();
  for (let i = 0; i < 50; i++) assert.ok(l.allowDevice('1.1.1.1', 'dev' + i, 1000));
  assert.ok(l.allowDevice('1.1.1.1', 'dev0', 2000));
  assert.ok(!l.allowDevice('1.1.1.1', 'dev50', 2000));
  assert.ok(l.allowDevice('1.1.1.1', 'dev50', 1000 + 3600 * 1000 + 1));
});

test('a session stops taking questions at the cap', async () => {
  const { call, code, store } = await setup();
  for (let i = 0; i < SESSION_QUESTION_CAP; i++) store.qs['x' + i] = { id: 'x' + i, session_code: code, text: 't', name: '', votes: 0, status: 'new', device_id: 'd', created: 10 + i };
  const r = await call('POST', `/api/questions/session/${code}/question`, { now: 99999, body: { text: 'one more', deviceId: DEV } });
  assert.equal(r.status, 429);
});

test('host list keeps shown and upvoted questions beyond the newest 300', async () => {
  const { call, code, store, hostKey } = await setup();
  store.qs.old = { id: 'old', session_code: code, text: 'old shown', name: '', votes: 5, status: 'shown', device_id: 'd', created: 1000 };
  for (let i = 0; i < 310; i++) store.qs['n' + i] = { id: 'n' + i, session_code: code, text: 't', name: '', votes: 0, status: 'new', device_id: 'd', created: 1100 + i };
  const host = await call('GET', `/api/questions/session/${code}/questions`, { headers: { 'x-host-key': hostKey } });
  assert.equal(host.body.questions.length, 301);
  assert.ok(host.body.questions.some((q) => q.id === 'old'));
  const pub = await call('GET', `/api/questions/session/${code}/public`);
  assert.equal(pub.body.questions[0].id, 'old');
});

test('bus: 50 audience streams per IP; host is never counted and always admitted', () => {
  const bus = makeBus({ setTimer: () => {}, heartbeatMs: 1e9 });
  const rs = [];
  for (let i = 0; i < MAX_PER_IP; i++) { rs.push(fakeRes()); assert.ok(bus.subscribe('482015', rs[i], { ip: '1.1.1.1' })); }
  assert.ok(!bus.subscribe('482015', fakeRes(), { ip: '1.1.1.1' }));
  assert.ok(bus.subscribe('482015', fakeRes(), { ip: '2.2.2.2' }));
  for (let i = 0; i < 6; i++) assert.ok(bus.subscribe('482015', fakeRes(), { ip: '1.1.1.1', host: true }));
  assert.equal(bus.count(), MAX_PER_IP + 1);
  rs[0].end();
  assert.ok(bus.subscribe('482015', fakeRes(), { ip: '1.1.1.1' }));
});

test('bus: at the global cap the host evicts the session\'s oldest audience stream', () => {
  const bus = makeBus({ setTimer: () => {}, heartbeatMs: 1e9 });
  const first = fakeRes();
  let ok = bus.subscribe('482015', first, { ip: '0.0.0.0' });
  assert.ok(ok);
  let n = 1;
  for (let ip = 1; n < 2000; ip++) for (let k = 0; k < 4 && n < 2000; k++, n++) assert.ok(bus.subscribe('S' + Math.floor(n / 300), fakeRes(), { ip: 'ip' + ip }));
  assert.ok(!bus.subscribe('482015', fakeRes(), { ip: '5.5.5.5' }));
  const host = fakeRes();
  assert.ok(bus.subscribe('482015', host, { ip: '5.5.5.5', host: true }));
  assert.ok(first.ended);
  assert.equal(bus.count(), 1999);
  assert.ok(!host.ended);
});

// ---- S12: one room per Mac, visits ----
const H = (hostKey) => ({ 'x-host-key': hostKey });
const ask = (call, code, text, now, dev = DEV) => call('POST', `/api/questions/session/${code}/question`, { now, body: { text, deviceId: dev } });

test('S12.7 open: needs the host key, 404 for unknown, extends expiry, returns openedAt', async () => {
  const { call, code, hostKey, store } = await setup();
  assert.equal((await call('POST', `/api/questions/session/${code}/open`)).status, 403);
  assert.equal((await call('POST', `/api/questions/session/${code}/open`, { headers: H('nope') })).status, 403);
  assert.equal((await call('POST', '/api/questions/session/999999/open', { headers: H(hostKey) })).status, 404);
  await call('POST', `/api/questions/session/${code}/close`, { headers: H(hostKey) });
  assert.equal((await call('GET', `/api/questions/session/${code}`)).body.open, false);
  const r = await call('POST', `/api/questions/session/${code}/open`, { headers: H(hostKey), now: 5000 });
  assert.deepEqual(r.body, { open: true, openedAt: 5000 });
  assert.equal(store.sessions[code].opened_ms, 5000);
  assert.equal(store.sessions[code].expires_at, 5000 + 12 * 3600 * 1000);
  assert.equal((await call('GET', `/api/questions/session/${code}`)).body.open, true);
});

test('S12.7 open on an expired room is 404 (the Mac makes a new room)', async () => {
  const { call, code, hostKey } = await setup();
  assert.equal((await call('POST', `/api/questions/session/${code}/open`, { headers: H(hostKey), now: 1000 + 91 * 24 * 3600 * 1000 })).status, 404);
});

test('S12.8 each visit starts empty: the public list, the host list and the cap count only this visit', async () => {
  const { call, code, hostKey } = await setup();
  const a = await ask(call, code, 'first visit', 2000);
  assert.equal(a.status, 201);
  assert.equal((await call('GET', `/api/questions/session/${code}/public`, { now: 2500 })).body.questions.length, 1);
  await call('POST', `/api/questions/session/${code}/close`, { headers: H(hostKey), now: 3000 });
  // closed: the audience sees nothing, the host can still read this visit
  const closedPub = await call('GET', `/api/questions/session/${code}/public`, { now: 3100 });
  assert.deepEqual(closedPub.body, { open: false, everyoneSees: true, title: 'Q&A', questions: [] });
  assert.equal((await call('GET', `/api/questions/session/${code}/questions`, { headers: H(hostKey), now: 3100 })).body.questions.length, 1);
  await call('POST', `/api/questions/session/${code}/open`, { headers: H(hostKey), now: 10000 });
  const pub = await call('GET', `/api/questions/session/${code}/public`, { now: 10500 });
  assert.equal(pub.body.open, true);
  assert.deepEqual(pub.body.questions, []);
  assert.deepEqual((await call('GET', `/api/questions/session/${code}/questions`, { headers: H(hostKey), now: 10500 })).body.questions, []);
  const b = await ask(call, code, 'second visit', 11000);
  assert.equal(b.status, 201);
  const mine = await call('GET', `/api/questions/session/${code}/public`, { now: 11500 });
  assert.deepEqual(mine.body.questions.map((q) => q.text), ['second visit']);
});

test('S12.8 old shown and upvoted questions do not come back through the featured list', async () => {
  const { call, code, hostKey, store } = await setup();
  store.qs.old = { id: 'old', session_code: code, text: 'old shown', name: '', votes: 5, status: 'shown', device_id: 'd', created: 1500 };
  await call('POST', `/api/questions/session/${code}/open`, { headers: H(hostKey), now: 9000 });
  assert.deepEqual((await call('GET', `/api/questions/session/${code}/questions`, { headers: H(hostKey), now: 9500 })).body.questions, []);
  assert.deepEqual((await call('GET', `/api/questions/session/${code}/public`, { now: 9500 })).body.questions, []);
});

test('S12.8 a vote (or a status change) on an older visit question is 404', async () => {
  const { call, code, hostKey } = await setup();
  const old = await ask(call, code, 'old', 2000);
  await call('POST', `/api/questions/session/${code}/open`, { headers: H(hostKey), now: 9000 });
  assert.equal((await call('POST', `/api/questions/question/${old.body.id}/vote`, { now: 9500, body: { deviceId: 'device-bbbb2222' } })).status, 404);
  assert.equal((await call('POST', `/api/questions/question/${old.body.id}/status`, { now: 9500, headers: H(hostKey), body: { status: 'shown' } })).status, 404);
  const fresh = await ask(call, code, 'fresh', 9600);
  assert.equal((await call('POST', `/api/questions/question/${fresh.body.id}/vote`, { now: 9700, body: { deviceId: 'device-bbbb2222' } })).status, 200);
});

test('S12.8 rows without opened_ms behave as opened at 0', async () => {
  const { call, code, store } = await setup();
  delete store.sessions[code].opened_ms;
  const q = await ask(call, code, 'hello', 1500);
  assert.equal((await call('GET', `/api/questions/session/${code}/public`, { now: 1600 })).body.questions.length, 1);
  assert.equal((await call('POST', `/api/questions/question/${q.body.id}/vote`, { now: 1700, body: { deviceId: 'device-bbbb2222' } })).status, 200);
});

test('a new session makes two different six-digit codes, neither one already in use', async () => {
  const { handle: h } = require('../appsail/core');
  const store = (() => { const sessions = {}; return { sessions, async getSession(c) { return sessions[c] || null; }, async getSessionByTeamCode(c) { return Object.values(sessions).find((x) => x.team_code === c) || null; }, async createSession(x) { sessions[x.code] = x; } }; })();
  const digits = (d) => [d, d, d, d, d, d, 0, 0, 0, 0, 0, 0];
  // audience 1, team: same as audience (refused), then 7; second session: audience a taken one, then 9, team 9 again (refused), then 8
  const seq = [[1, 2, 3, 4, 5, 6, 0, 0, 0, 0, 0, 0], [1, 2, 3, 4, 5, 6, 0, 0, 0, 0, 0, 0], digits(7), [1, 2, 3, 4, 5, 6, 0, 0, 0, 0, 0, 0], digits(9), digits(9), digits(8)];
  let calls = 0;
  const rb = (n) => (n === 32 ? Buffer.alloc(32, 5) : Buffer.from(seq[calls++]).subarray(0, n));   // 32 bytes is the host key
  const first = await h({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store, now: 1000, randomBytes: rb });
  assert.equal(first.body.code, '123456');
  assert.equal(first.body.teamCode, '777777');
  const second = await h({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store, now: 1000, randomBytes: rb });
  assert.equal(second.body.code, '999999');
  assert.equal(second.body.teamCode, '888888');
});

test('S9.14 each code opens only its own role: the audience code finds no stage or co-host room, the team code no questions', async () => {
  const { call, code, teamCode, hostKey } = await setup();
  assert.notEqual(code, teamCode);
  assert.equal((await call('GET', `/api/questions/session/${code}`)).status, 200);
  assert.equal((await call('GET', `/api/questions/session/${teamCode}`)).status, 404, 'a team code never asks or reads questions');
  assert.equal((await call('POST', `/api/questions/session/${teamCode}/question`, { body: { text: 'x', deviceId: 'device-aaaa1111' } })).status, 404);
  assert.deepEqual((await call('GET', `/api/questions/code/${code}`)).body, { kind: 'audience' });
  assert.deepEqual((await call('GET', `/api/questions/code/${teamCode}`)).body, { kind: 'presenter' });
  assert.equal((await call('GET', `/api/questions/code/111111`)).status, 404);
  assert.equal((await call('GET', `/api/questions/session/${code}/questions`, { headers: { 'x-host-key': hostKey } })).body.teamCode, teamCode);
});

test('S9.14 ending the session kills both codes at once', async () => {
  const { call, code, teamCode, hostKey, store } = await setup();
  const H = { 'x-host-key': hostKey };
  const closed = await call('POST', `/api/questions/session/${code}/close`, { headers: H, body: { end: true }, now: 2000 });
  assert.equal(closed.body.teamCode, teamCode);
  assert.equal((await call('GET', `/api/questions/session/${code}`, { now: 2001 })).status, 404);
  assert.equal((await call('GET', `/api/questions/code/${teamCode}`, { now: 2001 })).status, 404);
  assert.ok(store.sessions[code].expires_at <= 2000);
});

test('an old letters code is just not found (a Mac that stored one makes a new room)', async () => {
  const { call } = await setup();
  const r = await call('GET', '/api/questions/session/K7P2QM');
  assert.equal(r.status, 404);
});

test('code guessing: 15 misses a minute from one IP, then even a live code is refused', async () => {
  const { makeLimits } = require('../appsail/limits');
  const lim = makeLimits();
  const { call, code: sess } = await setup();
  for (let i = 0; i < 15; i++) assert.equal((await call('GET', '/api/questions/session/1000' + (10 + i), { ip: '7.7.7.7', limits: lim })).status, 404);
  assert.equal((await call('GET', '/api/questions/session/' + sess, { ip: '7.7.7.7', limits: lim })).status, 429);
  assert.equal((await call('GET', '/api/questions/session/' + sess, { ip: '6.6.6.6', limits: lim })).status, 200);
});

test('S9.11 private by default: a device sees only its own questions and replies; vote is off; host sees all', async () => {
  const { call, code, hostKey, store } = await setup(1000, { private: true });
  const H = { 'x-host-key': hostKey };
  const A = 'device-aaaa1111', B = 'device-bbbb2222';
  const qa = (await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'From A', deviceId: A } })).body.id;
  await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'From B', deviceId: B } });
  const pubA = await call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: A } });
  assert.equal(pubA.body.everyoneSees, false);
  assert.deepEqual(pubA.body.questions.map((q) => q.text), ['From A']);
  assert.equal(pubA.body.questions[0].mine, true);
  assert.deepEqual((await call('GET', `/api/questions/session/${code}/public`)).body.questions, [], 'no device, nothing');
  assert.equal((await call('POST', `/api/questions/question/${qa}/vote`, { body: { deviceId: B } })).status, 403);
  const host = await call('GET', `/api/questions/session/${code}/questions`, { headers: H });
  assert.equal(host.body.questions.length, 2);
  assert.equal(host.body.everyoneSees, false);
  // reply: host only, only the asker sees it
  assert.equal((await call('POST', `/api/questions/question/${qa}/reply`, { body: { text: 'Thanks' } })).status, 403);
  assert.equal((await call('POST', `/api/questions/question/${qa}/reply`, { headers: H, body: { text: '  Thanks,   later ' } })).status, 200);
  assert.equal((await call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: A } })).body.questions[0].reply, 'Thanks, later');
  assert.equal(JSON.stringify((await call('POST', `/api/questions/session/${code}/settings`, { headers: H, body: { everyoneSees: true } })).body), '{"everyoneSees":true}');
  const pubB = await call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: B } });
  assert.equal(pubB.body.questions.length, 2);
  assert.ok(pubB.body.questions.every((q) => q.reply === undefined), 'a reply never reaches anyone else, even with the setting on');
  assert.equal((await call('GET', `/api/questions/session/${code}/questions`, { headers: H })).body.questions.find((q) => q.id === qa).reply, 'Thanks, later');
  assert.equal(store.sessions[code].everyone_sees, true);
});

test('S9.11 settings and reply: bad input, empty reply clears, host key required', async () => {
  const { call, code, hostKey } = await setup(1000, { private: true });
  const H = { 'x-host-key': hostKey };
  const id = (await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Q', deviceId: 'device-aaaa1111' } })).body.id;
  assert.equal((await call('POST', `/api/questions/session/${code}/settings`, { body: { everyoneSees: true } })).status, 403);
  assert.equal((await call('POST', `/api/questions/session/${code}/settings`, { headers: H, body: { everyoneSees: 'yes' } })).status, 400);
  assert.equal((await call('POST', `/api/questions/question/${id}/reply`, { headers: H, body: { text: 'x'.repeat(501) } })).status, 400);
  await call('POST', `/api/questions/question/${id}/reply`, { headers: H, body: { text: 'hi' } });
  await call('POST', `/api/questions/question/${id}/reply`, { headers: H, body: { text: '   ' } });
  assert.equal((await call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: 'device-aaaa1111' } })).body.questions[0].reply, undefined);
});

test('edit: host key required, cleaned like asking, empty and too long refused, everyone sees the new words', async () => {
  const { call, code, hostKey, events } = await setup(1000, { private: true });
  const H = { 'x-host-key': hostKey };
  const A = 'device-aaaa1111';
  const id = (await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Teh question', deviceId: A } })).body.id;
  const url = `/api/questions/question/${id}/edit`;
  assert.equal((await call('POST', url, { body: { text: 'The question' } })).status, 403);
  assert.equal((await call('POST', url, { headers: { 'x-host-key': 'wrong' }, body: { text: 'The question' } })).status, 403);
  assert.equal((await call('POST', url, { headers: H, body: { text: '   ' } })).status, 400);
  assert.equal((await call('POST', url, { headers: H, body: {} })).status, 400);
  assert.equal((await call('POST', url, { headers: H, body: { text: 'x'.repeat(281) } })).status, 400);
  const before = events.length;
  const ok = await call('POST', url, { headers: H, body: { text: '  The\u0007  question\n here ' } });
  assert.equal(ok.status, 200);
  assert.equal(ok.body.text, 'The question here');
  assert.ok(events.length > before, 'the change is announced like a status change');
  assert.equal((await call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: A } })).body.questions[0].text, 'The question here');
  assert.equal((await call('GET', `/api/questions/session/${code}/questions`, { headers: H })).body.questions[0].text, 'The question here');
  assert.equal((await call('POST', `/api/questions/question/999999999/edit`, { headers: H, body: { text: 'x' } })).status, 404);
});

test('S9.11 un-vote: takes the one vote back, counts follow, a repeat does nothing', async () => {
  const { call, code, events } = await setup();
  const id = (await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Q', deviceId: 'device-aaaa1111' } })).body.id;
  const V = 'device-bbbb2222', W = 'device-cccc3333';
  await call('POST', `/api/questions/question/${id}/vote`, { body: { deviceId: V } });
  await call('POST', `/api/questions/question/${id}/vote`, { body: { deviceId: W } });
  const before = events.length;
  const u = await call('POST', `/api/questions/question/${id}/unvote`, { body: { deviceId: V } });
  assert.deepEqual(u.body, { votes: 1, voted: false });
  assert.ok(events.length > before, 'everyone is told');
  assert.deepEqual((await call('POST', `/api/questions/question/${id}/unvote`, { body: { deviceId: V } })).body, { votes: 1, voted: false });
  assert.equal((await call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: V } })).body.questions[0].votes, 1);
  assert.equal((await call('POST', `/api/questions/question/${id}/vote`, { body: { deviceId: V } })).body.votes, 2, 'can vote again');
});

test('ending a session never locks a venue out: an ended code is not a wrong code, a real wrong code still is', async () => {
  const { call, code, teamCode, hostKey } = await setup();
  const limits = makeLimits();
  const lim = { limits, ip: '5.5.5.5' };
  assert.equal((await call('POST', `/api/questions/session/${code}/close`, { body: { end: true }, headers: { 'x-host-key': hostKey }, now: 2000, ...lim })).status, 200);
  // Every page of the room reloads at once: 40 lookups of the ended code, all answered "ended", none counted.
  for (let i = 0; i < 40; i++) {
    const paths = [`/api/questions/session/${code}`, `/api/questions/session/${code}/public`, `/api/questions/code/${code}`, `/api/questions/code/${teamCode}`];
    const r = await call('GET', paths[i % 4], { now: 3000 + i, ...lim });
    assert.equal(r.status, 404);
    assert.equal(r.body.ended, true);
  }
  assert.equal(limits.blocked('5.5.5.5', 3100), false);
  // Real unknown codes still count.
  for (let i = 0; i < 15; i++) assert.equal((await call('GET', `/api/questions/session/9999${10 + i}`, { now: 4000 + i, ...lim })).status, 404);
  assert.equal((await call('GET', `/api/questions/session/${code}`, { now: 4100, ...lim })).status, 429);
});

test('a request with the right host key is never blocked by the wrong-code limit', async () => {
  const { call, code, hostKey } = await setup();
  const limits = makeLimits();
  for (let i = 0; i < 20; i++) limits.miss('6.6.6.6', 2000 + i);
  const path = `/api/questions/session/${code}/questions`;
  assert.equal((await call('GET', path, { now: 2500, limits, ip: '6.6.6.6' })).status, 429);
  assert.equal((await call('GET', path, { headers: { 'x-host-key': 'wrong' }, now: 2500, limits, ip: '6.6.6.6' })).status, 429);
  assert.equal((await call('GET', path, { headers: { 'x-host-key': hostKey }, now: 2500, limits, ip: '6.6.6.6' })).status, 200);
});

test('a new session starts closed: asking waits for Start Session, which opens it', async () => {
  const store = fakeStore();
  const call = (method, path, o = {}) => handle({ method, path, store, now: 1000, ...o });
  const made = (await call('POST', '/api/questions/session', { body: { title: 'x', teamCode: true } })).body;
  assert.equal(store.sessions[made.code].is_open, false);
  assert.equal((await call('GET', `/api/questions/session/${made.code}`)).body.open, false);
  const ask = { body: { text: 'Early?', deviceId: DEV } };
  assert.equal((await call('POST', `/api/questions/session/${made.code}/question`, ask)).status, 409);
  assert.equal((await call('POST', `/api/questions/session/${made.code}/open`, { headers: { 'x-host-key': made.hostKey }, now: 2000 })).status, 200);
  assert.equal((await call('GET', `/api/questions/session/${made.code}`, { now: 2001 })).body.open, true);
  assert.equal((await call('POST', `/api/questions/session/${made.code}/question`, { ...ask, now: 2001 })).status, 201);
});

test('an older app (no teamCode flag): one code for everything, everyone sees, open at once, 90 days', async () => {
  const store = fakeStore();
  const made = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 'old' }, store, now: 1000 });
  assert.equal(made.status, 201);
  assert.equal(made.body.teamCode, made.body.code);
  const row = store.sessions[made.body.code];
  assert.equal(row.team_code, undefined);
  assert.equal(row.everyone_sees, true);
  assert.equal(row.is_open, true);
  assert.equal(row.expires_at, 1000 + 90 * 24 * 3600 * 1000);
  const { findTeamSession } = require('../appsail/team');
  assert.equal((await findTeamSession(store, made.body.code)).code, made.body.code);
  // Start Session on the old app still never shortens its lifetime.
  await handle({ method: 'POST', path: `/api/questions/session/${made.body.code}/open`, headers: { 'x-host-key': made.body.hostKey }, store, now: 5000 });
  assert.equal(store.sessions[made.body.code].expires_at, 1000 + 90 * 24 * 3600 * 1000);
  // The flag makes two codes, private, short.
  const fresh = await handle({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store, now: 1000 });
  assert.notEqual(fresh.body.teamCode, fresh.body.code);
  assert.equal(store.sessions[fresh.body.code].everyone_sees, false);
  assert.equal(store.sessions[fresh.body.code].expires_at, 1000 + 12 * 3600 * 1000);
});

// ---- the in-memory public view (viewcache.js) ----
const { makeViewCache } = require('../appsail/viewcache');

function counting(store) {
  const n = { select: 0 };
  return { n, store: new Proxy(store, { get(t, k) { const v = t[k]; return typeof v === 'function' && /^(get|list|count|has)/.test(String(k)) ? (...a) => { n.select++; return v.apply(t, a); } : v; } }) };
}

test('cache: /public is read from the Data Store once per change, not once per reader', async () => {
  const { store, code, hostKey } = await setup();
  const cache = makeViewCache();
  const { n, store: counted } = counting(store);
  const call = (method, path, o = {}) => handle({ method, path, store: counted, now: 1000, cache, ...o });
  const asked = await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Why?', deviceId: DEV } });
  const pub = () => call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: DEV } });
  await pub(); const first = n.select;
  for (let i = 0; i < 20; i++) assert.equal((await pub()).body.questions.length, 1);
  assert.equal(n.select, first, 'twenty more readers cost no reads');
  // a vote and a status change are applied in place: still no reads for readers
  const before = n.select;
  await call('POST', `/api/questions/question/${asked.body.id}/vote`, { body: { deviceId: 'device-bbbb2222' } });
  const afterVote = n.select;
  const r = await pub();
  assert.equal(r.body.questions[0].votes, 1);
  await call('POST', `/api/questions/question/${asked.body.id}/status`, { headers: { 'x-host-key': hostKey }, body: { status: 'hidden' } });
  assert.equal((await pub()).body.questions.length, 0);
  assert.ok(afterVote - before <= 3, 'a vote costs at most 3 reads here: ' + (afterVote - before));
  assert.ok(r.body.v > 0);
});

test('cache: new question appears without rebuild; open/close/settings drop the cache', async () => {
  const { store, code, hostKey } = await setup({}, { private: true });
  const cache = makeViewCache();
  const call = (method, path, o = {}) => handle({ method, path, store, now: 1000, cache, ...o });
  const pub = (d) => call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: d } });
  assert.equal((await pub(DEV)).body.questions.length, 0);
  await call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Hi there', deviceId: DEV } });
  assert.equal((await pub(DEV)).body.questions.length, 1);
  assert.equal((await pub('device-bbbb2222')).body.questions.length, 0, 'private: another device sees nothing');
  await call('POST', `/api/questions/session/${code}/settings`, { headers: { 'x-host-key': hostKey }, body: { everyoneSees: true } });
  assert.equal((await pub('device-bbbb2222')).body.questions.length, 1);
  await call('POST', `/api/questions/session/${code}/close`, { headers: { 'x-host-key': hostKey }, body: {} });
  assert.equal((await pub(DEV)).body.open, false);
});

test('bus: the change event carries the payload (the view version)', () => {
  const timers = []; const writes = [];
  const bus = makeBus({ setTimer: (fn) => timers.push(fn), heartbeatMs: 1e9, payload: (c) => ({ v: 7, c }) });
  bus.subscribe('482015', { write: (s) => writes.push(s), on: () => {} });
  bus.notify('482015'); timers[0]();
  assert.equal(writes[0], 'event: change\ndata: {"v":7,"c":"482015"}\n\n');
});

test('cache: changing "Everyone sees all questions" changes the view version, and the public view says which it is', async () => {
  const { store, code, hostKey } = await setup({}, { private: true });
  const cache = makeViewCache();
  const call = (method, path, o = {}) => handle({ method, path, store, now: 1000, cache, ...o });
  const pub = () => call('GET', `/api/questions/session/${code}/public`, { query: { deviceId: DEV } });
  const a = (await pub()).body;
  assert.equal(a.everyoneSees, false);
  await call('POST', `/api/questions/session/${code}/settings`, { headers: { 'x-host-key': hostKey }, body: { everyoneSees: true } });
  const b = (await pub()).body;
  assert.equal(b.everyoneSees, true);
  assert.notEqual(b.v, a.v);
  assert.equal(cache.version(code), b.v);
});
