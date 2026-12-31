'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const { handle } = require('../appsail/core');
const { makeCohost, limitsFor } = require('../appsail/cohost');
const C = require('../appsail/cohost-rules');
const { makeLimits } = require('../appsail/limits');
const { hashKey } = require('../appsail/core');

function fakeStore() {
  const s = { sessions: {} };
  return Object.assign(s, { async getSession(c) { return s.sessions[c] || null; }, async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; }, async endSession(c, now) { s.sessions[c].expires_at = now; }, async closeSession(c) { s.sessions[c].is_open = false; }, async createSession(x) { s.sessions[x.code] = x; } });
}
function fakeRes() {
  const r = new EventEmitter();
  r.chunks = []; r.ended = false;
  r.write = (c) => { r.chunks.push(c); return true; };
  r.end = () => { if (!r.ended) { r.ended = true; r.emit('close'); } };
  r.text = () => r.chunks.join('');
  return r;
}
const noTimers = () => ({ unref() {} });
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);
const JPEG = (len = 100) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(len, 1)]);

async function setup() {
  const store = fakeStore();
  const cohost = makeCohost({ legacyKnock: true, randomBytes: rnd, setInterval: noTimers, startSeq: 0 });
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { code: audienceCode, teamCode: code, hostKey } = created.body;   // the stage and co-host rooms are the TEAM code's
  void audienceCode;
  let clock = 2000;
  const call = (method, path, o = {}) => cohost.handle({
    method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: o.raw || null,
    store, now: o.now || (clock += 1000), ip: o.ip || '1.1.1.1', limits: o.limits || null,
  });
  const host = { 'x-host-key': hostKey };
  const inv = await call('POST', `/${code}/open`, { headers: host, body: {} });
  return { store, cohost, call, code, audienceCode, hostKey, host, inv };
}
// A co-host who knocked and was allowed.
async function joined(ctx, name = 'Ravi', o = {}) {
  const j = await ctx.call('POST', '/join', { body: { code: ctx.code, name }, headers: o.headers });
  const admit = await ctx.call('POST', `/${ctx.code}/admit`, { headers: ctx.host, body: { id: j.body.knockId, allow: true, role: o.role || 'operator' } });
  return { token: j.body.cohostToken, q: { t: j.body.cohostToken }, id: j.body.knockId, j, admit };
}
const hostEvents = async (ctx, after = 0) => (await ctx.call('GET', `/${ctx.code}/host/actions`, { headers: ctx.host, query: { after: String(after) } })).body.events;
const act = (ctx, co, id, type, extra = {}) => ctx.call('POST', `/${ctx.code}/action`, { query: co.q, body: { id, rev: 1, type, ...extra } });

test('open: the code is six digits, the room needs the host key, and again changes nothing', async () => {
  const c = await setup();
  assert.match(c.code, /^[0-9]{6}$/);
  assert.strictEqual(c.inv.status, 200);
  assert.strictEqual((await c.call('POST', `/${c.code}/open`, { body: {} })).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.code}/open`, { headers: { 'x-host-key': 'wrong' }, body: {} })).status, 403);
  assert.strictEqual((await c.call('POST', '/999999/open', { headers: c.host, body: {} })).status, 404);
  assert.strictEqual((await c.call('POST', '/ABC234/open', { headers: c.host, body: {} })).status, 404);
  const a = await joined(c, 'A');
  assert.strictEqual((await c.call('POST', `/${c.code}/open`, { headers: c.host, body: {} })).status, 200);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q })).status, 200);
  // there is no invite route any more
  assert.strictEqual((await c.call('POST', `/${c.code}/invite`, { headers: c.host, body: {} })).status !== 200, true);
});

test('join takes the session code, typed with or without spaces; a wrong or letters code is 404', async () => {
  const c = await setup();
  const spaced = c.code.slice(0, 3) + ' ' + c.code.slice(3);
  const j = await c.call('POST', '/join', { body: { code: spaced, name: 'Ann' } });
  assert.strictEqual(j.status, 200);
  assert.strictEqual(j.body.code, c.code);
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code.slice(0, 3) + '-' + c.code.slice(3), name: 'Ann' } })).status, 200);
  assert.strictEqual((await c.call('POST', '/join', { body: { code: '000000', name: 'X' } })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { code: 'K7P2QM', name: 'X' } })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { name: 'X' } })).status, 404);
  const p = await c.call('POST', '/join', { body: { code: c.code, name: 'Pho', device: 'phone' } });
  assert.strictEqual((await hostEvents(c)).filter((e) => e.type === 'knock').pop().data.kind, 'phone');
  assert.strictEqual(p.status, 200);
});

test('guessing codes: an IP with 15 misses a minute is refused before any lookup', async () => {
  const c = await setup();
  const limits = makeLimits();
  for (let i = 0; i < 5; i++) assert.strictEqual((await c.call('POST', '/join', { body: { code: '1234' + (10 + i), name: 'x' }, limits, now: 50000 + i, ip: '9.9.9.9' })).status, 404);
  for (let i = 0; i < 10; i++) limits.miss('9.9.9.9', 50100 + i);
  // now even the right code is refused for this IP, and not for another
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code, name: 'x' }, limits, now: 51000, ip: '9.9.9.9' })).status, 429);
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code, name: 'x' }, limits, now: 51000, ip: '8.8.8.8' })).status, 200);
  // a minute later the IP is forgiven
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code, name: 'x' }, limits, now: 130000, ip: '9.9.9.9' })).status, 200);
});

test('knock then admit gives a token that works; the host hears the knock', async () => {
  const c = await setup();
  const j = await c.call('POST', '/join', { body: { code: c.code, name: '  Ravi\n ' }, headers: { 'user-agent': 'Mozilla/5.0 (iPhone; Mobile)' } });
  assert.strictEqual(j.status, 200);
  assert.match(j.body.cohostToken, /^[0-9a-f]{64}$/);
  const ev = await hostEvents(c);
  assert.strictEqual(ev[0].type, 'knock');
  assert.strictEqual(ev[0].data.label, 'Ravi · phone');
  // pending token opens nothing
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: j.body.cohostToken } })).body.state, 'pending');
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: { t: j.body.cohostToken } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.code}/action`, { query: { t: j.body.cohostToken }, body: { id: 'a1', type: 'record' } })).status, 403);
  await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true } });
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: j.body.cohostToken } })).body.state, 'allowed');
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: { t: j.body.cohostToken } })).status, 200);
  // a reload with the allowed token resumes without knocking
  const r = await c.call('POST', '/join', { body: { code: c.code, cohostToken: j.body.cohostToken } });
  assert.strictEqual(r.body.cohostToken, j.body.cohostToken);
  assert.strictEqual(r.body.knockId, undefined);
  // a name is required to knock
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code } })).status, 400);
  // admit needs the host key
  assert.strictEqual((await c.call('POST', `/${c.code}/admit`, { body: { id: j.body.knockId, allow: true } })).status, 403);
});

test('decline: the token stays closed', async () => {
  const c = await setup();
  const j = await c.call('POST', '/join', { body: { code: c.code, name: 'Sam' } });
  await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: false } });
  const t = j.body.cohostToken;
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t } })).body.state, 'declined');
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: { t } })).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true } })).status, 404);
});

test('knocks expire after 2 minutes and the host hears knock-gone; 5 pending at most', async () => {
  const c = await setup();
  const j = await c.call('POST', '/join', { body: { code: c.code, name: 'Late' }, now: 10000 });
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: j.body.cohostToken }, now: 10000 + 119000 })).body.state, 'pending');
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: j.body.cohostToken }, now: 10000 + 121000 })).body.state, 'expired');
  assert.strictEqual((await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true }, now: 10000 + 122000 })).status, 404);
  const types = (await hostEvents(c)).map((e) => e.type);
  assert.deepStrictEqual(types, ['knock', 'knock-gone']);
  const c2 = await setup();
  for (let i = 0; i < 5; i++) assert.strictEqual((await c2.call('POST', '/join', { body: { code: c2.code, name: 'P' + i }, now: 5000 })).status, 200);
  assert.strictEqual((await c2.call('POST', '/join', { body: { code: c2.code, name: 'P6' }, now: 5000 })).status, 429);
});

test('seats: 2 operators, moderators up to the ceiling; remove frees a place and says bye removed', async () => {
  const c = await setup();
  const a = await joined(c, 'A'); await joined(c, 'B');
  const d = await c.call('POST', '/join', { body: { code: c.code, name: 'D' } });
  const no = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: d.body.knockId, allow: true, role: 'operator' } });
  assert.strictEqual(no.status, 409);
  assert.strictEqual(no.body.error, 'Two operators are already in.');
  await joined(c, 'M1', { role: 'moderator' });
  const list = (await c.call('GET', `/${c.code}/cohosts`, { headers: c.host })).body;
  assert.strictEqual(list.cohosts.length, 3);
  assert.strictEqual(list.knocks.length, 1);
  assert.strictEqual((await c.call('GET', `/${c.code}/cohosts`)).status, 403);
  // A is connected, then removed
  const res = fakeRes();
  assert.ok(c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' }));
  const rm = await c.call('POST', `/${c.code}/remove`, { headers: c.host, body: { id: a.id } });
  assert.strictEqual(rm.status, 200);
  assert.match(res.text(), /event: bye\ndata: {"reason":"removed"}/);
  assert.ok(res.ended);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q })).status, 403);
  assert.strictEqual((await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: d.body.knockId, allow: true } })).status, 200);
  assert.strictEqual((await c.call('POST', `/${c.code}/remove`, { headers: c.host, body: { id: 'nope' } })).status, 404);
});

test('S9.14 New code: who is already in stays, the old code takes no new knock, the new one does', async () => {
  const c = await setup();
  const a = await joined(c, 'A');
  const res = fakeRes();
  c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' });
  c.cohost.rotate(c.code, '555555');
  assert.ok(!res.ended, 'nobody is signed out');
  assert.doesNotMatch(res.text(), /bye/);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q })).status, 200, 'the admitted co-host still works under the old code');
  assert.strictEqual((await c.call('GET', `/555555/poll`, { query: a.q })).status, 200, 'and under the new one');
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code, cohostToken: a.token } })).status, 200, 'a reload resumes');
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code, name: 'New' } })).status, 404, 'the old code opens nothing new');
  assert.strictEqual((await c.call('POST', '/join', { body: { code: '555555', name: 'New' } })).status, 200);
  c.cohost.closeRoom('555555', 9000, 'closed');
  assert.match(res.text(), /bye/);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q })).status, 404, 'ending the session ends every code');
});

test('the room closing (End session): every co-host hears bye, tokens die, the code opens nothing', async () => {
  const c = await setup();
  const a = await joined(c, 'A');
  const pending = await c.call('POST', '/join', { body: { code: c.code, name: 'W' } });
  const res = fakeRes();
  c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' });
  c.cohost.closeRoom(c.code, 9000, 'closed');
  assert.match(res.text(), /event: bye\ndata: {"reason":"closed"}/);
  assert.ok(res.ended);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q })).status, 404);
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: pending.body.cohostToken } })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code, cohostToken: a.token } })).status, 404);
});

test('auth failures: no or wrong host key, no or wrong co-host token', async () => {
  const c = await setup();
  const a = await joined(c);
  for (const [m, p] of [['POST', 'state'], ['POST', 'levels'], ['POST', 'preview'], ['POST', 'ack'], ['GET', 'host/actions'], ['GET', 'host/stream'], ['POST', 'remove']]) {
    assert.strictEqual((await c.call(m, `/${c.code}/${p}`, { body: {} })).status, 403, p);
    assert.strictEqual((await c.call(m, `/${c.code}/${p}`, { headers: { 'x-host-key': 'x' }, body: {} })).status, 403, p);
    assert.strictEqual((await c.call(m, `/${c.code}/${p}`, { query: a.q, body: {} })).status, 403, p + ' with a co-host token');
  }
  for (const [m, p] of [['GET', 'poll'], ['GET', 'stream'], ['GET', 'preview'], ['POST', 'action'], ['POST', 'upload']]) {
    assert.strictEqual((await c.call(m, `/${c.code}/${p}`, { body: {} })).status, 403, p);
    assert.strictEqual((await c.call(m, `/${c.code}/${p}`, { query: { t: 'f'.repeat(64) }, body: {} })).status, 403, p);
    assert.strictEqual((await c.call(m, `/${c.code}/${p}`, { headers: c.host, body: {} })).status, 403, p + ' with the host key');
  }
  assert.strictEqual((await c.call('POST', '/999999/action', { query: a.q, body: {} })).status, 404);
  // the header works too
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { headers: { 'x-cohost-token': a.token } })).status, 200);
});

test('actions reach the Mac in arrival order, with who sent them; acks go back to the sender only', async () => {
  const c = await setup();
  const a = await joined(c, 'A'); const b = await joined(c, 'B');
  await act(c, a, 'a1', 'record');
  await act(c, b, 'b1', 'pickLayout', { preset: 'side-by-side' });
  await act(c, a, 'a2', 'question', { action: 'show', questionId: 'q7' });
  await act(c, b, 'b2', 'note', { text: 'good point' });
  const ev = (await hostEvents(c)).filter((e) => e.type === 'action');
  assert.deepStrictEqual(ev.map((e) => e.data.id), ['a1', 'b1', 'a2', 'b2']);
  assert.deepStrictEqual(ev.map((e) => e.data.from.name), ['A', 'B', 'A', 'B']);
  assert.deepStrictEqual(ev.map((e) => e.seq), [...ev.map((e) => e.seq)].sort((x, y) => x - y));
  assert.strictEqual(ev[1].data.preset, 'side-by-side');
  // the same id again is not applied twice
  const dup = await act(c, a, 'a1', 'record');
  assert.strictEqual(dup.body.duplicate, true);
  assert.strictEqual((await hostEvents(c)).filter((e) => e.type === 'action').length, 4);
  // ack goes to A's stream and A's poll, not B's
  const ra = fakeRes(); const rb = fakeRes();
  c.cohost.subscribe(ra, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1', now: 40000 });
  c.cohost.subscribe(rb, (await c.call('GET', `/${c.code}/stream`, { query: b.q })).stream, { ip: '1.1.1.2', now: 40000 });
  assert.strictEqual((await c.call('POST', `/${c.code}/ack`, { headers: c.host, body: { id: 'a1', ok: false, error: 'No take is running' } })).status, 200);
  assert.match(ra.text(), /event: ack\ndata: {"seq":1,"id":"a1","ok":false,"error":"No take is running"}/);
  assert.doesNotMatch(rb.text(), /event: ack/);
  const poll = (await c.call('GET', `/${c.code}/poll`, { query: a.q })).body;
  assert.strictEqual(poll.acks.length, 1);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: { ...b.q, ack: '0' } })).body.acks.length, 0);
  assert.strictEqual((await c.call('POST', `/${c.code}/ack`, { headers: c.host, body: { id: 'nope', ok: true } })).status, 404);
  // an ack of a clip carries what happened, to the sender's stream and poll
  await act(c, a, 'a2', 'clip', { minutes: 2 });
  assert.strictEqual((await c.call('POST', `/${c.code}/ack`, { headers: c.host, body: { id: 'a2', ok: true, message: 'Clipped the last 2 min. It\u2019s in Recordings after the session.' } })).status, 200);
  assert.match(ra.text(), /"id":"a2","ok":true,"message":"Clipped the last 2 min/);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: { ...a.q, ack: '1' } })).body.acks[0].message, 'Clipped the last 2 min. It\u2019s in Recordings after the session.');
  // the Mac's own stream gets them too, in order
  const hr = fakeRes();
  const hs = await c.call('GET', `/${c.code}/host/stream`, { headers: c.host });
  c.cohost.subscribe(hr, hs.stream, { ip: '9.9.9.9', now: 45000 });
  assert.ok(hr.text().indexOf('"id":"a1"') < hr.text().indexOf('"id":"b2"'));
});

test('action validation: every type, bad arguments, server-only addSlide, Mac-only actions refused', async () => {
  const c = await setup();
  const a = await joined(c);
  assert.ok(C.ACTION_TYPES.includes('note'));
  for (const t of ['copyQuestionsLink', 'addCamera', 'addSlide', 'dropSlides', 'commitNote', 'nope']) {
    assert.strictEqual((await act(c, a, 'x' + t, t)).status, 400, t);
  }
  assert.strictEqual((await act(c, a, 'v1', 'goToSlide', { to: 'two' })).status, 400);
  assert.strictEqual((await act(c, a, 'v2', 'goToSlide', { to: 3 })).status, 200);
  assert.strictEqual((await act(c, a, 'v3', 'question', { action: 'destroy', questionId: 'q' })).status, 400);
  assert.strictEqual((await act(c, a, 'v4', 'note', { text: '   ' })).status, 400);
  assert.strictEqual((await act(c, a, 'v5', 'note', { text: 'x'.repeat(2001) })).status, 400);
  assert.ok(C.ACTION_TYPES.includes('setEveryoneSees') && C.ACTION_TYPES.includes('replyQuestion'));
  assert.strictEqual((await act(c, a, 's1', 'setEveryoneSees', { on: true })).status, 200);
  assert.strictEqual((await act(c, a, 's2', 'setEveryoneSees', { on: 'yes' })).status, 400);
  assert.strictEqual((await act(c, a, 'r1', 'replyQuestion', { questionId: '123456', text: ' thanks ' })).status, 200);
  assert.strictEqual((await act(c, a, 'r2', 'replyQuestion', { questionId: '123456', text: '' })).status, 200);
  assert.strictEqual((await act(c, a, 'r3', 'replyQuestion', { questionId: '123456', text: 'x'.repeat(501) })).status, 400);
  assert.strictEqual((await act(c, a, 'r4', 'replyQuestion', { text: 'no id' })).status, 400);
  assert.ok(C.ACTION_TYPES.includes('editQuestion'));
  assert.strictEqual((await act(c, a, 'e1', 'editQuestion', { questionId: '123456', text: '  Fixed   words ' })).status, 200);
  assert.strictEqual((await act(c, a, 'e2', 'editQuestion', { questionId: '123456', text: '   ' })).status, 400);
  assert.strictEqual((await act(c, a, 'e3', 'editQuestion', { questionId: '123456', text: 'x'.repeat(281) })).status, 400);
  assert.strictEqual((await act(c, a, 'e4', 'editQuestion', { text: 'no id' })).status, 400);
  assert.ok(C.ACTION_TYPES.includes('addQuestion'));
  assert.strictEqual((await act(c, a, 'q1', 'addQuestion', { text: '  Why now?  ' })).status, 200);
  assert.strictEqual((await act(c, a, 'q2', 'addQuestion', { text: '   ' })).status, 400);
  assert.strictEqual((await act(c, a, 'q3', 'addQuestion', { text: 'x'.repeat(281) })).status, 400);
  assert.strictEqual((await act(c, a, 'q4', 'addQuestion', {})).status, 400);
  assert.strictEqual((await act(c, a, 'v6', 'setJoinCard', { on: 'yes' })).status, 400);
  assert.strictEqual((await c.call('POST', `/${c.code}/action`, { query: a.q, body: { type: 'record' } })).status, 400);
  assert.strictEqual((await c.call('POST', `/${c.code}/action`, { query: a.q, body: { id: 'bad id!', type: 'record' } })).status, 400);
});

test('actions are limited per token', async () => {
  const c = await setup();
  const a = await joined(c); const b = await joined(c, 'B');
  let last;
  for (let i = 0; i < 121; i++) last = await c.call('POST', `/${c.code}/action`, { query: a.q, body: { id: 'r' + i, type: 'togglePause' }, now: 50000 });
  assert.strictEqual(last.status, 429);
  assert.strictEqual((await c.call('POST', `/${c.code}/action`, { query: b.q, body: { id: 'rb', type: 'togglePause' }, now: 50000 })).status, 200);
  assert.strictEqual((await c.call('POST', `/${c.code}/action`, { query: a.q, body: { id: 'late', type: 'togglePause' }, now: 50000 + 61000 })).status, 200);
});

test('state: rev must increase; co-hosts get the latest on connect and live; too large is refused', async () => {
  const c = await setup();
  const a = await joined(c);
  const put = (rev, state, now) => c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev, state }, now });
  assert.strictEqual((await put(1, { recording: false }, 10000)).status, 200);
  assert.strictEqual((await put(1, { recording: true }, 11000)).status, 409);
  const stale = await put(0, {}, 12000);
  assert.strictEqual(stale.status, 400);
  assert.strictEqual((await put(2, { recording: true }, 13000)).status, 200);
  const old = await put(2, { recording: false }, 14000);
  assert.strictEqual(old.status, 409);
  assert.strictEqual(old.body.rev, 2);
  assert.strictEqual((await c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev: 3, state: 'x' } })).status, 400);
  assert.strictEqual((await c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev: 3, state: { blob: 'x'.repeat(C.MAX_STATE_JSON) } }, now: 15000 })).status, 413);
  const res = fakeRes();
  c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' });
  assert.match(res.text(), /event: state\ndata: {"rev":2,"state":{"recording":true}}/);
  await put(3, { recording: false }, 20000);
  assert.match(res.text(), /"rev":3,"state":{"recording":false}/);
  // polling: only newer states come back
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: { ...a.q, rev: '3' } })).body.state, undefined);
  assert.deepStrictEqual((await c.call('GET', `/${c.code}/poll`, { query: { ...a.q, rev: '2' } })).body.state, { recording: false });
  // the Mac learns that someone is watching
  assert.ok((await hostEvents(c)).some((e) => e.type === 'watching' && e.data.count === 1));
});

test('levels only go while a co-host is connected, at most 4 a second', async () => {
  const c = await setup();
  const a = await joined(c);
  const lv = (now, v = 0.5) => c.call('POST', `/${c.code}/levels`, { headers: c.host, body: { levels: { microphone: v } }, now });
  assert.deepStrictEqual((await lv(10000)).body, { ok: true, watching: 0 });
  const res = fakeRes();
  c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' });
  assert.strictEqual((await lv(20000)).body.watching, 1);
  assert.strictEqual((await lv(20100, 0.6)).body.dropped, true);
  assert.strictEqual((await lv(20300, 7)).body.ok, true);
  const got = res.text().match(/event: levels/g) || [];
  assert.strictEqual(got.length, 2);
  assert.match(res.text(), /"microphone":1/);   // clamped
  assert.strictEqual((await c.call('POST', `/${c.code}/levels`, { headers: c.host, body: { levels: { m: 'x' } }, now: 30000 })).status, 400);
  res.end();
  assert.ok((await hostEvents(c)).some((e) => e.type === 'watching' && e.data.count === 0));
});

test('preview: latest only, JPEG only, at most 150 KB', async () => {
  const c = await setup();
  const a = await joined(c);
  const put = (raw, now) => c.call('POST', `/${c.code}/preview`, { headers: c.host, raw, now });
  assert.strictEqual((await c.call('GET', `/${c.code}/preview`, { query: a.q })).status, 404);
  assert.strictEqual((await put(JPEG(), 10000)).body.n, 1);
  assert.strictEqual((await put(Buffer.from('not a jpeg at all'), 11000)).status, 415);
  assert.strictEqual((await put(null, 12000)).status, 413);
  assert.strictEqual((await put(JPEG(200), 13000)).body.n, 2);
  assert.strictEqual((await put(JPEG(), 13100)).status, 429);
  const got = await c.call('GET', `/${c.code}/preview`, { query: a.q });
  assert.strictEqual(got.contentType, 'image/jpeg');
  assert.strictEqual(got.raw.length, 204);
  assert.strictEqual(got.headers['X-Preview-N'], '2');
  assert.strictEqual((await c.call('GET', `/${c.code}/preview`)).status, 403);
  assert.deepStrictEqual(limitsFor('POST', `/api/cohost/${c.code}/preview`), { raw: 150 * 1024 });
  assert.strictEqual(C.MAX_PREVIEW_BYTES, 150 * 1024);
  const res = fakeRes();
  c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' });
  assert.match(res.text(), /event: preview\ndata: {"n":2,"pic":"recording"}/);
});

// A Rooms room has two pictures (day 29): each operator's page says which it looks at, the Mac is told, and each is kept under its own name.
test('a room keeps two pictures, tells the Mac which are looked at, and gives each operator the one they ask for', async () => {
  const c = await setup();
  const a = await joined(c, 'Ada'), b = await joined(c, 'Bo'), m = await joined(c, 'Mo', { role: 'moderator' });
  const open = async (co) => { const res = fakeRes(); c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: co.q })).stream, { ip: '1.1.1.1' }); return res; };
  const state = (rev) => c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev, state: { room: true } } });
  const view = (co, picture, shown = true) => c.call('POST', `/${c.code}/view`, { query: co.q, body: { shown, ...(picture ? { picture } : {}) } });
  const put = (pic, len) => c.call('POST', `/${c.code}/preview`, { headers: c.host, raw: JPEG(len), query: pic ? { pic } : {} });
  const get = (co, pic) => c.call('GET', `/${c.code}/preview`, { query: { ...co.q, ...(pic ? { pic } : {}) } });
  assert.strictEqual((await state(1)).body.pictures.length, 0, 'nobody watching: none wanted');
  const ra = await open(a), rb = await open(b), rm = await open(m);
  assert.deepStrictEqual((await state(2)).body.pictures, ['recording'], 'a page that says nothing shows the recording');
  await view(b, 'audience');
  assert.deepStrictEqual((await state(3)).body.pictures, ['recording', 'audience']);
  const told = async () => (await hostEvents(c)).filter((e) => e.type === 'watching').pop().data.pictures;
  assert.deepStrictEqual(await told(), ['recording', 'audience'], 'the Mac is told at once');
  assert.strictEqual((await put(null, 10)).body.n, 1);
  assert.strictEqual((await put('audience', 20)).body.n, 1);
  assert.strictEqual((await get(a)).raw.length, 14);
  assert.strictEqual((await get(b, 'audience')).raw.length, 24, 'each under its own name');
  assert.match(ra.text(), /"n":1,"pic":"recording"/);
  assert.match(rb.text(), /"n":1,"pic":"audience"/);
  assert.ok(!/event: preview/.test(rm.text()), 'a moderator has no picture');
  assert.strictEqual((await get(m, 'audience')).status, 403);
  const poll = (await c.call('GET', `/${c.code}/poll`, { query: b.q })).body;
  assert.deepStrictEqual([poll.previewN, poll.previewPic, poll.audienceN], [1, 'recording', 1]);
  // A page put away is nobody looking; a moderator's page never counts.
  await view(a, 'recording', false);
  await view(m, 'audience');
  assert.deepStrictEqual(await told(), ['audience']);
  await view(b, 'audience', false);
  assert.deepStrictEqual(await told(), []);
  await view(a, 'recording');
  assert.deepStrictEqual(await told(), ['recording']);
  ra.end(); rb.end(); rm.end();
});

test('outside a room the Mac is told only how many watch', async () => {
  const c = await setup();
  const a = await joined(c);
  const res = fakeRes();
  c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' });
  const r = await c.call('POST', `/${c.code}/preview`, { headers: c.host, raw: JPEG() });
  assert.deepStrictEqual(r.body, { n: 1, watching: 1 });
  assert.ok((await hostEvents(c)).every((e) => e.type !== 'watching' || e.data.pictures === undefined));
  res.end();
});

test('thumbnails: host puts small JPEGs, co-hosts read them', async () => {
  const c = await setup();
  const a = await joined(c);
  const put = (key, raw) => c.call('POST', `/${c.code}/thumb/${key}`, { headers: c.host, raw });
  assert.strictEqual((await put('slide-1', JPEG())).body.rev, 1);
  assert.strictEqual((await put('slide-1', JPEG())).body.rev, 2);
  assert.strictEqual((await put('bad key!', JPEG())).status, 400);
  assert.strictEqual((await put('x', null)).status, 413);
  assert.strictEqual((await put('x', Buffer.from('nope nope'))).status, 415);
  assert.strictEqual((await c.call('GET', `/${c.code}/thumb/slide-1`, { query: a.q })).raw.length, 104);
  assert.strictEqual((await c.call('GET', `/${c.code}/thumb/none`, { query: a.q })).status, 404);
  assert.strictEqual((await c.call('POST', `/${c.code}/thumb/k`, { raw: JPEG() })).status, 403);
});

test('thumbnails: the presenter\'s live picture is one key that is replaced again and again, its rev bumping each time', async () => {
  const c = await setup();
  const a = await joined(c);
  const put = () => c.call('POST', `/${c.code}/thumb/slide-presenter`, { headers: c.host, raw: JPEG() });
  for (let i = 1; i <= 5; i++) assert.strictEqual((await put()).body.rev, i);
  const got = await c.call('GET', `/${c.code}/thumb/slide-presenter`, { query: a.q });
  assert.strictEqual(got.status, 200);
  assert.strictEqual(got.headers['X-Thumb-Rev'], '5');
  assert.strictEqual(C.MAX_THUMB_BYTES, 20 * 1024);
});

const PDF = (len) => Buffer.concat([Buffer.from('%PDF-1.4\n'), Buffer.alloc(len - 9, 0x20)]);
async function upload(c, a, buf, type = 'application/pdf', name = 'deck.pdf') {
  const st = await c.call('POST', `/${c.code}/upload`, { query: a.q, body: { name, size: buf.length, type } });
  if (st.status !== 200) return { st };
  const id = st.body.uploadId;
  for (let i = 0; i < st.body.chunks; i++) {
    const r = await c.call('POST', `/${c.code}/upload/${id}/chunk`, { query: { ...a.q, n: String(i) }, raw: buf.subarray(i * C.CHUNK_BYTES, (i + 1) * C.CHUNK_BYTES) });
    assert.strictEqual(r.status, 200);
  }
  const fin = await c.call('POST', `/${c.code}/upload/${id}/finish`, { query: a.q, body: {} });
  return { st, id, fin };
}

test('upload: chunks in, finish queues addSlide for the Mac, the Mac fetches then deletes', async () => {
  const c = await setup();
  const a = await joined(c);
  const buf = PDF(C.CHUNK_BYTES * 2 + 1000);
  const u = await upload(c, a, buf);
  assert.strictEqual(u.st.body.chunkBytes, C.CHUNK_BYTES);
  assert.strictEqual(u.st.body.chunks, 3);
  assert.strictEqual(u.fin.status, 200);
  const ev = (await hostEvents(c)).find((e) => e.type === 'action' && e.data.type === 'addSlide');
  assert.strictEqual(ev.data.uploadId, u.id);
  assert.strictEqual(ev.data.size, buf.length);
  assert.strictEqual(ev.data.mime, 'application/pdf');
  assert.strictEqual(ev.data.from.name, 'Ravi');
  assert.strictEqual((await c.call('GET', `/${c.code}/upload/${u.id}`, { query: a.q })).status, 403);   // co-hosts cannot fetch
  const got = await c.call('GET', `/${c.code}/upload/${u.id}`, { headers: c.host });
  const parts = []; for await (const p of got.pipe.chunks) parts.push(p);
  assert.ok(Buffer.concat(parts).equals(buf));
  assert.strictEqual(got.pipe.length, buf.length);
  assert.strictEqual(got.contentType, 'application/pdf');
  assert.strictEqual((await c.call('POST', `/${c.code}/upload/${u.id}/delete`, { headers: c.host })).status, 200);
  assert.strictEqual((await c.call('GET', `/${c.code}/upload/${u.id}`, { headers: c.host })).status, 404);
  // the Mac's ack of the addSlide reaches the sender
  assert.strictEqual((await c.call('POST', `/${c.code}/ack`, { headers: c.host, body: { id: ev.data.id, ok: true } })).status, 200);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q })).body.acks[0].id, ev.data.id);
  assert.deepStrictEqual(limitsFor('POST', `/api/cohost/${c.code}/upload/${u.id}/chunk`), { raw: C.CHUNK_BYTES });
});

test('upload caps: 25 MB, type, exact chunks, content sniffing, missing chunks, owner only', async () => {
  const c = await setup();
  const a = await joined(c); const b = await joined(c, 'B');
  const start = (body) => c.call('POST', `/${c.code}/upload`, { query: a.q, body });
  assert.strictEqual((await start({ name: 'a.pdf', size: 25 * 1024 * 1024, type: 'application/pdf' })).status, 200);
  assert.strictEqual((await start({ name: 'a.pdf', size: 25 * 1024 * 1024 + 1, type: 'application/pdf' })).status, 413);
  assert.strictEqual((await start({ name: 'a.exe', size: 10, type: 'application/x-msdownload' })).status, 415);
  assert.strictEqual((await start({ name: 'a.pdf', size: 0, type: 'application/pdf' })).status, 400);
  const s = await start({ name: 'a.pdf', size: 300000, type: 'application/pdf' });
  const id = s.body.uploadId;
  const chunk = (n, len, who = a) => c.call('POST', `/${c.code}/upload/${id}/chunk`, { query: { ...who.q, n: String(n) }, raw: PDF(len) });
  assert.strictEqual((await chunk(0, 1000)).status, 400);                    // not a full chunk
  assert.strictEqual((await chunk(5, C.CHUNK_BYTES)).status, 400);           // no such chunk
  assert.strictEqual((await chunk(0, C.CHUNK_BYTES, b)).status, 404);        // someone else's upload
  assert.strictEqual((await c.call('POST', `/${c.code}/upload/${id}/chunk`, { query: { ...a.q, n: '0' }, raw: null })).status, 413);
  assert.strictEqual((await c.call('POST', `/${c.code}/upload/${id}/finish`, { query: a.q, body: {} })).status, 409);   // chunk 1 missing
  await chunk(0, C.CHUNK_BYTES);
  assert.strictEqual((await chunk(1, 300000 - C.CHUNK_BYTES)).status, 200);
  // bytes that are not a PDF
  const s2 = await start({ name: 'b.pdf', size: 50, type: 'application/pdf' });
  await c.call('POST', `/${c.code}/upload/${s2.body.uploadId}/chunk`, { query: { ...a.q, n: '0' }, raw: Buffer.alloc(50, 65) });
  assert.strictEqual((await c.call('POST', `/${c.code}/upload/${s2.body.uploadId}/finish`, { query: a.q, body: {} })).status, 415);
  assert.strictEqual(C.sniff(Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.alloc(8)])), 'image/png');
  assert.strictEqual(C.sniff(Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from('ftypheic'), Buffer.alloc(8)])), 'image/heic');
});

test('upload: a removed co-host loses unfinished uploads', async () => {
  const c = await setup();
  const a = await joined(c);
  const u = await upload(c, a, PDF(2000));
  await c.call('POST', `/${c.code}/remove`, { headers: c.host, body: { id: a.id } });
  assert.strictEqual((await c.call('GET', `/${c.code}/upload/${u.id}`, { headers: c.host })).status, 404);
});

test('rooms end with the questions room; expiry follows the questions session', async () => {
  const c = await setup();
  const a = await joined(c);
  const res = fakeRes();
  c.cohost.subscribe(res, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' });
  c.cohost.closeRoom(c.code);
  assert.match(res.text(), /"reason":"closed"/);
  assert.strictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code, name: 'x' } })).status, 404);
});

test('stream caps: 50 per IP (a classroom behind one Wi-Fi), the 51st is refused, another IP is not', async () => {
  const c = await setup();
  assert.strictEqual(C.MAX_STREAMS_PER_IP, 50);
  const open = async (k, ip) => { const r = fakeRes(); return c.cohost.subscribe(r, (await c.call('GET', `/${c.code}/stream`, { query: k.q })).stream, { ip }); };
  const crew = [];
  for (let i = 0; i < 26; i++) crew.push(await joined(c, 'P' + i, { role: 'moderator' }));   // a co-host holds 2 streams at most: 25 people fill 50
  for (const k of crew.slice(0, 25)) { assert.ok(await open(k, '9.9.9.9')); assert.ok(await open(k, '9.9.9.9')); }
  assert.strictEqual(await open(crew[25], '9.9.9.9'), false);
  assert.strictEqual(await open(crew[25], '8.8.8.8'), true);
});

test('stream caps: 2 per co-host (newest wins)', async () => {
  const c = await setup();
  const a = await joined(c);
  const open = async (ip) => { const r = fakeRes(); const ok = c.cohost.subscribe(r, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip }); return { r, ok }; };
  const s1 = await open('2.2.2.2'); const s2 = await open('2.2.2.2'); await open('2.2.2.2');
  assert.ok(s1.r.ended);
  assert.ok(!s2.r.ended);
});

test('S9.14 the audience code opens no co-host room and cannot be joined with', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('POST', `/${c.audienceCode}/open`, { headers: c.host, body: {} })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.audienceCode, name: 'Ravi' } })).status, 404);
  assert.strictEqual((await c.call('POST', '/join', { body: { code: c.code, name: 'Ravi' } })).status, 200);
});

test('ending the session does not lock the venue: co-host pages holding the ended code are not guessing; the host is never blocked', async () => {
  const c = await setup();
  const limits = makeLimits();
  const lim = { limits, ip: '7.7.7.7' };
  await handle({ method: 'POST', path: `/api/questions/session/${c.audienceCode}/close`, headers: c.host, body: { end: true }, store: c.store, now: 3000 });
  c.cohost.closeRoom(c.code, 3000);
  for (let i = 0; i < 40; i++) {
    assert.equal((await c.call('POST', '/join', { body: { code: c.code, name: 'x' }, now: 4000 + i * 7000, ...lim })).status, 404);
    assert.equal((await c.call('GET', `/${c.code}/poll`, { query: { t: 'x' }, now: 4000 + i * 7000, ...lim })).status, 404);
  }
  assert.equal(limits.blocked("7.7.7.7", 4000 + 40 * 7000), false);
  for (let i = 0; i < 14; i++) limits.miss('7.7.7.7', 400000 + i);
  await c.call('POST', '/join', { body: { code: '999991', name: 'x' }, now: 400100, ...lim });   // the 15th: an unknown code does count
  assert.equal((await c.call('POST', '/join', { body: { code: '999990', name: 'x' }, now: 400200, ...lim })).status, 429);
});

test('the host key is never blocked by the wrong-code limit, and host calls keep the room alive past 12 hours', async () => {
  const c = await setup();
  const limits = makeLimits();
  for (let i = 0; i < 20; i++) limits.miss('8.8.4.4', 2000 + i);
  assert.equal((await c.call('GET', `/${c.code}/cohosts`, { limits, ip: '8.8.4.4', now: 2500 })).status, 429);
  assert.equal((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host, limits, ip: '8.8.4.4', now: 2500 })).status, 200);
  const H = 3600 * 1000;
  for (let h = 5; h <= 40; h += 5) assert.equal((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host, now: h * H })).status, 200, `at ${h} h`);
});

test('an open host stream keeps the room alive past 12 hours (the sweep does not drop it)', async () => {
  const c = await setup();
  const res = fakeRes();
  const r = await c.call('GET', `/${c.code}/host/stream`, { headers: c.host });
  assert.ok(c.cohost.subscribe(res, r.stream, { now: 2000 }));
  const H = 3600 * 1000;
  c.cohost.sweep(11 * H); c.cohost.sweep(20 * H); c.cohost.sweep(30 * H);
  assert.equal((await c.call('GET', `/${c.code}/cohosts`, { headers: c.host, now: 30 * H + 1 })).status, 200);
});

test('uploads: only the per-file cap is left (no room or all-rooms byte caps)', () => {
  const C = require('../appsail/cohost-rules.js');
  assert.equal(C.uploadRoomFor, undefined);
  assert.equal(C.MAX_UPLOAD_BYTES, 25 * 1024 * 1024);
});

// ---- a server restart (docs/specs/stage-cohost.md): the Mac opens the room again; numbers never repeat an older one
test('restart: open says created, a room made after a restart starts its numbers at the start time, and a co-host knocks again', async () => {
  const c = await setup();
  assert.strictEqual(c.inv.body.created, true);
  const again = await c.call('POST', `/${c.code}/open`, { headers: c.host, body: {} });
  assert.strictEqual(again.body.created, false);
  const a = await joined(c, 'A');
  const before = (await hostEvents(c)).map((e) => e.seq);
  assert.ok(before.length > 0);
  const cohost2 = makeCohost({ legacyKnock: true, randomBytes: rnd, setInterval: noTimers, startSeq: 7000000 });
  const call2 = (method, path, o = {}) => cohost2.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store: c.store, now: 9000, ip: '1.1.1.1' });
  assert.strictEqual((await call2('GET', `/${c.code}/knock`, { query: a.q })).status, 404);                       // the room is gone
  assert.strictEqual((await call2('POST', '/join', { body: { code: c.code, name: 'A', cohostToken: a.token } })).status, 404);
  const opened = await call2('POST', `/${c.code}/open`, { headers: c.host, body: {} });
  assert.strictEqual(opened.body.created, true);
  const k = await call2('POST', '/join', { body: { code: c.code, name: 'A', cohostToken: a.token } });   // the old token is unknown: a fresh knock
  assert.ok(k.body.knockId);
  const ev = (await call2('GET', `/${c.code}/host/actions`, { headers: c.host, query: { after: String(Math.max(...before)) } })).body.events;
  assert.ok(ev.length > 0 && ev.every((e) => e.seq > Math.max(...before)));
});

test('I46 invitesChanged: the crew stream and the Mac host stream both hear "invites"; a stranger key hears nothing', async () => {
  const c = await setup();
  const a = await joined(c, 'A');
  const key = require('../appsail/ledger-rules').sessionKey(c.store.sessions[c.code] || c.store.sessions[c.audienceCode]);
  const crew = fakeRes(), mac = fakeRes();
  c.cohost.subscribe(crew, (await c.call('GET', `/${c.code}/stream`, { query: a.q })).stream, { ip: '1.1.1.1' });
  c.cohost.subscribe(mac, (await c.call('GET', `/${c.code}/host/stream`, { headers: c.host })).stream, { ip: '9.9.9.9' });
  assert.doesNotMatch(crew.text(), /event: invites/);
  c.cohost.invitesChanged('zzzzzzzz');
  assert.doesNotMatch(crew.text(), /event: invites/);
  c.cohost.invitesChanged(key);
  assert.match(crew.text(), /event: invites\ndata: {"at":\d+}/);
  assert.match(mac.text(), /"type":"invites"/);
});
