'use strict';
// The hop device (docs/specs/stage-hop.md): the one device that shows the Projector's picture. Same room, same knock and allow,
// its own token slot, one per room, signals marked from:'hop' on the way to the Mac.
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const { handle } = require('../appsail/core');
const { makeStage } = require('../appsail/stage');
const S = require('../appsail/stage-rules');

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
let n = 100;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 37 + i * 11) % 251);

async function setup() {
  const store = fakeStore();
  const stage = makeStage({ randomBytes: rnd, setInterval: noTimers, startSeq: 0 });
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { teamCode: code, hostKey } = created.body;
  const call = (method, path, o = {}) => stage.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now || 2000, ip: '1.1.1.1', limits: null });
  const host = { 'x-host-key': hostKey };
  await call('POST', '/session', { headers: host, body: { code } });
  return { stage, call, code, host, store };
}
async function knockHop(c, o = {}) {
  const j = await c.call('POST', '/join', { body: { presenterCode: c.code, kind: 'hop', name: o.name, browser: 'Chrome 131 on Windows' } });
  return { id: j.body.knockId, token: j.body.presenterToken, hdr: { 'x-presenter-token': j.body.presenterToken }, j };
}
async function admit(c, id, allow = true) { return c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id, allow } }); }
async function hopIn(c) { const k = await knockHop(c); await admit(c, k.id); return k; }
async function presenterIn(c) {
  const j = await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat' } });
  await admit(c, j.body.knockId);
  return { token: j.body.presenterToken, hdr: { 'x-presenter-token': j.body.presenterToken } };
}
const hostSignals = async (c, after = 0) => (await c.call('GET', `/${c.code}/signals`, { headers: c.host, query: { role: 'host', after: String(after) } })).body.signals;
const streamOf = (c, role, token) => c.call('GET', `/${c.code}/stream`, { query: { role, t: token } });

test('rules: who may send to whom, and what a knock is for', () => {
  assert.ok(S.canSend('host', 'hop') && S.canSend('host', 'presenter') && S.canSend('hop', 'host') && S.canSend('presenter', 'host'));
  assert.ok(!S.canSend('hop', 'presenter') && !S.canSend('presenter', 'hop') && !S.canSend('hop', 'hop') && !S.canSend('host', 'host'));
  assert.strictEqual(S.cleanKind('hop'), 'hop');
  assert.strictEqual(S.cleanKind('x'), 'presenter');
  assert.strictEqual(S.cleanKind(undefined), 'presenter');
  assert.strictEqual(S.validateSignal({ to: 'hop', type: 'offer', data: { sdp: 'x' } }, 'host').ok, true);
  assert.strictEqual(S.validateSignal({ to: 'presenter', type: 'offer', data: {} }, 'hop').ok, false);
  assert.match(S.sseFrame({ seq: 4, to: 'host', type: 'ice', data: {}, from: 'hop' }), /"from":"hop"/);
  assert.doesNotMatch(S.sseFrame({ seq: 4, to: 'host', type: 'ice', data: {} }), /from/);
});

test('a hop knock reaches the Mac marked kind hop; nothing opens until the host allows it', async () => {
  const c = await setup();
  const k = await knockHop(c, { name: 'Room laptop' });
  assert.strictEqual(k.j.status, 200);
  const sig = (await hostSignals(c)).find((s) => s.type === 'knock');
  assert.strictEqual(sig.data.kind, 'hop');
  assert.strictEqual(sig.from, 'hop');
  assert.strictEqual(sig.data.label, 'Room laptop');
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: k.token } })).body.state, 'pending');
  assert.strictEqual((await streamOf(c, 'hop', k.token)).status, 403);
  await admit(c, k.id);
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: k.token } })).body.state, 'allowed');
  assert.strictEqual((await streamOf(c, 'hop', k.token)).status, 200);
});

test('a presenter knock is not a hop knock: it carries no kind and its token cannot open the hop stream', async () => {
  const c = await setup();
  const j = await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat' } });
  assert.strictEqual((await hostSignals(c)).find((s) => s.type === 'knock').data.kind, undefined, 'a presenter knock is shaped as before');
  await admit(c, j.body.knockId);
  const p = { token: j.body.presenterToken };
  assert.strictEqual((await streamOf(c, 'hop', p.token)).status, 403);
  assert.strictEqual((await streamOf(c, 'presenter', p.token)).status, 200);
});

test('the hop device and a presenter are in the room at the same time; neither replaces the other', async () => {
  const c = await setup();
  const p = await presenterIn(c);
  const h = await hopIn(c);
  assert.strictEqual((await streamOf(c, 'presenter', p.token)).status, 200);
  assert.strictEqual((await streamOf(c, 'hop', h.token)).status, 200);
});

test('signals: the host reaches the hop device as to hop; the hop device reaches the host marked from hop; never the presenter', async () => {
  const c = await setup();
  const p = await presenterIn(c);
  const h = await hopIn(c);
  const before = (await hostSignals(c)).length;
  assert.strictEqual((await c.call('POST', `/${c.code}/signal`, { headers: c.host, body: { to: 'hop', type: 'answer', data: { sdp: 'A' } } })).status, 200);
  const sent = await c.call('POST', `/${c.code}/signal`, { headers: h.hdr, body: { to: 'host', type: 'offer', data: { sdp: 'O' } } });
  assert.strictEqual(sent.status, 200);
  assert.strictEqual((await c.call('POST', `/${c.code}/signal`, { headers: h.hdr, body: { to: 'presenter', type: 'offer', data: {} } })).status, 400);
  const mine = (await c.call('GET', `/${c.code}/signals`, { headers: h.hdr, query: { role: 'hop' } })).body.signals;
  assert.deepStrictEqual(mine.map((s) => s.type), ['answer']);
  const presenters = (await c.call('GET', `/${c.code}/signals`, { headers: p.hdr, query: { role: 'presenter' } })).body.signals;
  assert.ok(!presenters.some((s) => s.type === 'answer'), 'the presenter never sees the hop answer');
  const offer = (await hostSignals(c)).slice(before).find((s) => s.type === 'offer');
  assert.strictEqual(offer.from, 'hop');
  assert.strictEqual(offer.to, 'host');
});

test('one hop device per room: a second one allowed replaces the first, which hears bye replaced and loses its token', async () => {
  const c = await setup();
  const one = await hopIn(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await streamOf(c, 'hop', one.token)).stream, { now: 2000 });
  const two = await hopIn(c);
  assert.match(res.text(), /"type":"bye","data":\{"reason":"replaced"\}/);
  assert.ok(res.ended);
  assert.strictEqual((await streamOf(c, 'hop', one.token)).status, 403);
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: one.token } })).body.state, 'expired');
  assert.strictEqual((await streamOf(c, 'hop', two.token)).status, 200);
});

test('the presenter being replaced leaves the hop device alone, and the hop device being replaced leaves the presenter alone', async () => {
  const c = await setup();
  const h = await hopIn(c);
  await presenterIn(c);
  const p2 = await presenterIn(c);
  assert.strictEqual((await streamOf(c, 'hop', h.token)).status, 200);
  await hopIn(c);
  assert.strictEqual((await streamOf(c, 'presenter', p2.token)).status, 200);
});

test('a hop device that reloads with its token comes back without knocking; the Mac hears joined from hop', async () => {
  const c = await setup();
  const h = await hopIn(c);
  const last = (await c.call('GET', `/${c.code}/signals`, { headers: c.host, query: { role: 'host' } })).body.last;
  const again = await c.call('POST', '/join', { body: { presenterCode: c.code, kind: 'hop', presenterToken: h.token } });
  assert.strictEqual(again.status, 200);
  assert.strictEqual(again.body.presenterToken, h.token);
  assert.strictEqual(again.body.knockId, undefined);
  const joinedSig = (await hostSignals(c, last)).find((s) => s.type === 'joined');
  assert.strictEqual(joinedSig.from, 'hop');
  // The same token claimed as a presenter's is a knock, not a resume.
  const wrong = await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat', presenterToken: h.token } });
  assert.ok(wrong.body.knockId);
});

test('a declined hop knock stays out', async () => {
  const c = await setup();
  const k = await knockHop(c);
  await admit(c, k.id, false);
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: k.token } })).body.state, 'declined');
  assert.strictEqual((await streamOf(c, 'hop', k.token)).status, 403);
});

test('kick with role hop ends only the hop device, with the reason the Mac gave (ended) or removed', async () => {
  const c = await setup();
  const p = await presenterIn(c);
  const h = await hopIn(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await streamOf(c, 'hop', h.token)).stream, { now: 2000 });
  assert.strictEqual((await c.call('POST', `/${c.code}/kick`, { body: { role: 'hop', reason: 'ended' } })).status, 403, 'only the host');
  const k = await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'hop', reason: 'ended' } });
  assert.deepStrictEqual(k.body, { ok: true, removed: true });
  assert.match(res.text(), /"reason":"ended"/);
  assert.strictEqual((await streamOf(c, 'hop', h.token)).status, 403);
  assert.strictEqual((await streamOf(c, 'presenter', p.token)).status, 200, 'the presenter stays');
  assert.deepStrictEqual((await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'hop' } })).body, { ok: true, removed: false });
  const h2 = await hopIn(c);
  const res2 = fakeRes();
  c.stage.subscribe(res2, (await streamOf(c, 'hop', h2.token)).stream, { now: 2000 });
  await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'hop', reason: 'bogus' } });
  assert.match(res2.text(), /"reason":"removed"/);
});

test('a plain kick (no role) still removes the presenter and leaves the hop device', async () => {
  const c = await setup();
  const p = await presenterIn(c);
  const h = await hopIn(c);
  assert.deepStrictEqual((await c.call('POST', `/${c.code}/kick`, { headers: c.host })).body, { ok: true, removed: true });
  assert.strictEqual((await streamOf(c, 'presenter', p.token)).status, 403);
  assert.strictEqual((await streamOf(c, 'hop', h.token)).status, 200);
});

test('the room closing (the session ended) ends the hop device with bye closed', async () => {
  const c = await setup();
  const h = await hopIn(c);
  const res = fakeRes();
  c.stage.subscribe(res, (await streamOf(c, 'hop', h.token)).stream, { now: 2000 });
  c.stage.closeRoom(c.code, 3000, 'closed');
  assert.match(res.text(), /"reason":"closed"/);
  assert.ok(res.ended);
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: h.token } })).status, 404);
});

test('hop signals wait while the presenter is replaced: the presenter swap does not clear the hop mailbox', async () => {
  const c = await setup();
  const h = await hopIn(c);
  await c.call('POST', `/${c.code}/signal`, { headers: c.host, body: { to: 'hop', type: 'offer', data: { sdp: 'S' } } });
  await presenterIn(c);
  const mine = (await c.call('GET', `/${c.code}/signals`, { headers: h.hdr, query: { role: 'hop' } })).body.signals;
  assert.deepStrictEqual(mine.map((s) => s.type), ['offer']);
});

test('a wrong role on the stream is refused', async () => {
  const c = await setup();
  assert.strictEqual((await c.call('GET', `/${c.code}/stream`, { headers: c.host, query: { role: 'projector' } })).status, 400);
});
