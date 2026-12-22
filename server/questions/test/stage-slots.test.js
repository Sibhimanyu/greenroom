'use strict';
// Up to four presenters at once (slot 1 = role `presenter`, slots 2..4 = `presenter2`..`presenter4`); the hop device stays its own slot.
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const { handle } = require('../appsail/core');
const { makeStage } = require('../appsail/stage');
const S = require('../appsail/stage-rules');
const CR = require('../appsail/cohost-rules');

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
let n = 300;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 41 + i * 13) % 251);

async function setup() {
  const store = fakeStore();
  const stage = makeStage({ randomBytes: rnd, setInterval: noTimers, startSeq: 0 });
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { teamCode: code, hostKey } = created.body;
  const call = (method, path, o = {}) => stage.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now || 2000, ip: '1.1.1.1', limits: null });
  const host = { 'x-host-key': hostKey };
  await call('POST', '/session', { headers: host, body: { code } });
  return { stage, call, code, host };
}
// Knock and let in (slot omitted = old behaviour).
async function enter(c, slot) {
  const j = await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat' } });
  const body = { id: j.body.knockId, allow: true };
  if (slot !== undefined) body.slot = slot;
  const a = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body });
  return { id: j.body.knockId, token: j.body.presenterToken, hdr: { 'x-presenter-token': j.body.presenterToken }, admit: a };
}
// A live stream as the presenter page opens it: role=presenter, token only.
async function open(c, p, role = 'presenter') {
  const r = await c.call('GET', `/${c.code}/stream`, { query: { role, t: p.token } });
  assert.strictEqual(r.status, 200);
  const res = fakeRes();
  assert.ok(c.stage.subscribe(res, r.stream, { ip: '2.2.2.' + (n++ % 200) }));
  return res;
}
const toHost = (c, p, type = 'offer', data = {}) => c.call('POST', `/${c.code}/signal`, { headers: p.hdr, body: { to: 'host', type, data } });
const fromHost = (c, role, type = 'answer', data = {}) => c.call('POST', `/${c.code}/signal`, { headers: c.host, body: { to: role, type, data } });
const hostSignals = async (c) => (await c.call('GET', `/${c.code}/signals`, { headers: c.host, query: { role: 'host' } })).body.signals;
const knockState = async (c, p) => (await c.call('GET', `/${c.code}/knock`, { query: { t: p.token } })).body.state;
const byes = (res) => [...res.text().matchAll(/"type":"bye","data":\{"reason":"([^"]+)"\}/g)].map((m) => m[1]);

test('rules: presenterRole, isPresenterRole, slotNumber, canSend and validateSignal know the four slots', () => {
  assert.strictEqual(S.MAX_PRESENTERS, 4);
  assert.deepStrictEqual([1, 2, 3, 4].map(S.presenterRole), ['presenter', 'presenter2', 'presenter3', 'presenter4']);
  for (const bad of [0, 5, -1, 1.5, '2', null, undefined, NaN]) assert.strictEqual(S.presenterRole(bad), null);
  assert.ok(['presenter', 'presenter2', 'presenter3', 'presenter4'].every(S.isPresenterRole));
  for (const bad of ['host', 'hop', 'presenter5', 'presenter1', '', undefined]) assert.ok(!S.isPresenterRole(bad));
  assert.deepStrictEqual(['presenter', 'presenter3', 'presenter4', 'hop', 'x'].map(S.slotNumber), [1, 3, 4, null, null]);
  assert.deepStrictEqual(S.ROLES, ['host', 'presenter', 'presenter2', 'presenter3', 'presenter4', 'hop']);
  assert.ok(S.KICK_REASONS.includes('room-screen'));
  for (const r of S.PRESENTER_ROLES) {
    assert.ok(S.canSend('host', r) && S.canSend(r, 'host'));
    assert.ok(!S.canSend(r, r) && !S.canSend(r, 'hop') && !S.canSend('hop', r) && !S.canSend(r, 'presenter3'));
  }
  assert.ok(!S.canSend('host', 'host') && !S.canSend('host', 'presenter5') && !S.canSend('presenter5', 'host'));
  assert.deepStrictEqual(S.validateSignal({ to: 'presenter2', type: 'offer', data: {} }, 'host'), { ok: true, to: 'presenter2', type: 'offer', data: {} });
  assert.strictEqual(S.validateSignal({ to: 'host', type: 'ice', data: {} }, 'presenter4').ok, true);
  assert.strictEqual(S.validateSignal({ to: 'presenter3', type: 'ice', data: {} }, 'presenter2').ok, false);
  const box = S.newMailbox();
  assert.strictEqual(S.pushSignal(box, { to: 'host', type: 'ice', data: {}, from: 'presenter2' }, 1).from, 'presenter2');
  assert.strictEqual(S.pushSignal(box, { to: 'host', type: 'ice', data: {}, from: 'presenter' }, 1).from, undefined);
  assert.strictEqual(S.fromOf({}), 'presenter');
  for (let i = 0; i < S.MAILBOX_CAP + 5; i++) S.pushSignal(box, { to: 'presenter3', type: 'ice', data: {} }, 1);
  assert.strictEqual(box.items.filter((i) => i.to === 'presenter3').length, S.MAILBOX_CAP);   // per-role cap covers the new roles
});

test('cohost rules: pickSlide takes the four slot ids; removePresenter takes an optional slot 1..4', () => {
  for (const id of ['presenter', 'presenter2', 'presenter3', 'presenter4']) assert.ok(CR.validateAction({ id: 'a1', type: 'pickSlide', slideId: id }).ok, id);
  assert.deepStrictEqual(CR.validateAction({ id: 'a1', rev: 0, type: 'removePresenter' }).action, { id: 'a1', rev: 0, type: 'removePresenter' });
  assert.strictEqual(CR.validateAction({ id: 'a1', type: 'removePresenter', slot: 3 }).action.slot, 3);
  for (const bad of [0, 5, 2.5, '2', null]) assert.strictEqual(CR.validateAction({ id: 'a1', type: 'removePresenter', slot: bad }).ok, false, String(bad));
});

test('four presenters are in at once, each with its own token and stream; each stream only gets its own mail', async () => {
  const c = await setup();
  const ps = [await enter(c), await enter(c, 2), await enter(c, 3), await enter(c, 4)];
  const roles = ['presenter', 'presenter2', 'presenter3', 'presenter4'];
  assert.strictEqual(new Set(ps.map((p) => p.token)).size, 4);
  const streams = [];
  for (const p of ps) streams.push(await open(c, p));           // every page asks for plain `presenter`
  for (const r of roles) assert.strictEqual((await fromHost(c, r, 'answer', { sdp: r })).status, 200);
  streams.forEach((res, i) => {
    assert.strictEqual((res.text().match(/event: signal/g) || []).length, 1);
    assert.ok(res.text().includes(`"to":"${roles[i]}"`));
    assert.ok(res.text().includes(`"sdp":"${roles[i]}"`));
  });
  // the polling fallback gives each token its own slot's mail too
  for (let i = 0; i < 4; i++) {
    const got = (await c.call('GET', `/${c.code}/signals`, { headers: ps[i].hdr, query: { role: 'presenter' } })).body.signals;
    assert.deepStrictEqual(got.map((s) => s.to), [roles[i]]);
  }
  // asking for another slot's role with the wrong token is refused
  assert.strictEqual((await c.call('GET', `/${c.code}/stream`, { query: { role: 'presenter2', t: ps[0].token } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${c.code}/stream`, { query: { role: 'presenter2', t: ps[1].token } })).status, 200);
  assert.strictEqual((await c.call('GET', `/${c.code}/stream`, { query: { role: 'hop', t: ps[1].token } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${c.code}/stream`, { headers: c.host, query: { role: 'presenter', t: 'nope' } })).status, 403);
  for (const p of ps) assert.strictEqual(await knockState(c, p), 'allowed');
});

test('mail from slot 2 reaches the host marked from presenter2; slot 1 stays unmarked; the hop device still marks itself', async () => {
  const c = await setup();
  const p1 = await enter(c);
  const p2 = await enter(c, 2);
  await toHost(c, p1, 'offer', { sdp: 'one' });
  await toHost(c, p2, 'offer', { sdp: 'two' });
  const offers = (await hostSignals(c)).filter((s) => s.type === 'offer');
  assert.strictEqual(offers.find((s) => s.data.sdp === 'two').from, 'presenter2');
  assert.strictEqual(offers.find((s) => s.data.sdp === 'one').from, undefined);
  const joined = (await hostSignals(c)).filter((s) => s.type === 'joined');
  assert.deepStrictEqual(joined.map((s) => s.from), [undefined, 'presenter2']);
  // a slot cannot talk to another slot
  assert.strictEqual((await c.call('POST', `/${c.code}/signal`, { headers: p2.hdr, body: { to: 'presenter', type: 'offer', data: {} } })).status, 400);
  // a hop device alongside the four
  const j = await c.call('POST', '/join', { body: { presenterCode: c.code, kind: 'hop' } });
  await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true } });
  await toHost(c, { hdr: { 'x-presenter-token': j.body.presenterToken } }, 'offer', { sdp: 'hop' });
  assert.strictEqual((await hostSignals(c)).find((s) => s.data.sdp === 'hop').from, 'hop');
});

test('admit into slot 2 does not drop slot 1; admit into an occupied slot replaces only that one', async () => {
  const c = await setup();
  const p1 = await enter(c);
  const r1 = await open(c, p1);
  const p2 = await enter(c, 2);
  const r2 = await open(c, p2);
  assert.deepStrictEqual(byes(r1), []);
  assert.strictEqual(await knockState(c, p1), 'allowed');
  const p2b = await enter(c, 2);
  assert.strictEqual(p2b.admit.status, 200);
  assert.deepStrictEqual(byes(r2), ['replaced']);
  assert.ok(r2.ended);
  assert.deepStrictEqual(byes(r1), []);
  assert.ok(!r1.ended);
  assert.strictEqual(await knockState(c, p1), 'allowed');
  assert.strictEqual(await knockState(c, p2), 'expired', 'the knock GET of a replaced slot is expired');
  assert.strictEqual(await knockState(c, p2b), 'allowed');
  assert.strictEqual((await c.call('GET', `/${c.code}/stream`, { query: { role: 'presenter', t: p2.token } })).status, 403);
  assert.strictEqual((await c.call('GET', `/${c.code}/stream`, { query: { role: 'presenter', t: p2b.token } })).status, 200);
  assert.strictEqual((await toHost(c, p2, 'offer')).status, 403);
});

test('no slot given behaves as before: a new presenter replaces slot 1 with bye replaced', async () => {
  const c = await setup();
  const a = await enter(c);
  const ra = await open(c, a);
  const b = await enter(c);
  assert.deepStrictEqual(byes(ra), ['replaced']);
  assert.strictEqual(await knockState(c, a), 'expired');
  assert.strictEqual(await knockState(c, b), 'allowed');
  const j = (await hostSignals(c)).filter((s) => s.type === 'joined');
  assert.ok(j.every((s) => s.from === undefined));
  // slot 1 explicit is the same thing
  const d = await enter(c, 1);
  assert.strictEqual(await knockState(c, b), 'expired');
  assert.strictEqual(await knockState(c, d), 'allowed');
});

test('invalid slot is 400 and leaves the knock pending', async () => {
  const c = await setup();
  const j = await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat' } });
  for (const slot of [0, 5, 2.5, '2', null, -1]) {
    const r = await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true, slot } });
    assert.strictEqual(r.status, 400, String(slot));
  }
  assert.strictEqual(await knockState(c, { token: j.body.presenterToken }), 'pending');
  assert.strictEqual((await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true, slot: 4 } })).status, 200);
  assert.strictEqual((await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'presenter9' } })).status, 400);
});

test('kick presenter3 with room-screen sends only that bye and leaves the rest', async () => {
  const c = await setup();
  const ps = [await enter(c), await enter(c, 2), await enter(c, 3), await enter(c, 4)];
  const rs = [];
  for (const p of ps) rs.push(await open(c, p));
  const k = await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'presenter3', reason: 'room-screen' } });
  assert.deepStrictEqual(k.body, { ok: true, removed: true });
  assert.deepStrictEqual(byes(rs[2]), ['room-screen']);
  assert.ok(rs[2].ended);
  for (const i of [0, 1, 3]) { assert.deepStrictEqual(byes(rs[i]), []); assert.ok(!rs[i].ended); assert.strictEqual(await knockState(c, ps[i]), 'allowed'); }
  assert.strictEqual(await knockState(c, ps[2]), 'expired');
  assert.strictEqual((await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'presenter3' } })).body.removed, false);
  assert.strictEqual((await c.call('POST', `/${c.code}/kick`, { headers: { 'x-host-key': 'no' }, body: { role: 'presenter3' } })).status, 403);
});

test('kick: no role is slot 1 with reason removed (as before); an unknown reason falls back to removed', async () => {
  const c = await setup();
  const p1 = await enter(c);
  const p2 = await enter(c, 2);
  const r1 = await open(c, p1);
  const r2 = await open(c, p2);
  const k = await c.call('POST', `/${c.code}/kick`, { headers: c.host });
  assert.deepStrictEqual(k.body, { ok: true, removed: true });
  assert.deepStrictEqual(byes(r1), ['removed']);
  assert.deepStrictEqual(byes(r2), []);
  await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'presenter2', reason: 'bogus' } });
  assert.deepStrictEqual(byes(r2), ['removed']);
  const p3 = await enter(c, 3);
  const r3 = await open(c, p3);
  await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'presenter3', reason: 'ended' } });
  assert.deepStrictEqual(byes(r3), ['ended']);
  // hop kick is unchanged and does not touch the presenters
  const p4 = await enter(c, 4);
  const r4 = await open(c, p4);
  const j = await c.call('POST', '/join', { body: { presenterCode: c.code, kind: 'hop' } });
  await c.call('POST', `/${c.code}/admit`, { headers: c.host, body: { id: j.body.knockId, allow: true } });
  const kh = await c.call('POST', `/${c.code}/kick`, { headers: c.host, body: { role: 'hop', reason: 'room-screen' } });
  assert.deepStrictEqual(kh.body, { ok: true, removed: true });
  assert.deepStrictEqual(byes(r4), []);
});

test('resume join with slot 2 token: clears only that slot mail and says joined from presenter2', async () => {
  const c = await setup();
  const p1 = await enter(c);
  const p2 = await enter(c, 2);
  await fromHost(c, 'presenter', 'offer', { sdp: 'for1' });
  await fromHost(c, 'presenter2', 'offer', { sdp: 'for2' });
  await toHost(c, p1, 'ice', { x: 1 });
  await toHost(c, p2, 'ice', { x: 2 });
  const r = await c.call('POST', '/join', { body: { presenterCode: c.code, name: 'Pat', presenterToken: p2.token } });
  assert.strictEqual(r.status, 200);
  assert.strictEqual(r.body.presenterToken, p2.token);
  const mine2 = (await c.call('GET', `/${c.code}/signals`, { headers: p2.hdr, query: { role: 'presenter' } })).body.signals;
  assert.deepStrictEqual(mine2, []);
  const mine1 = (await c.call('GET', `/${c.code}/signals`, { headers: p1.hdr, query: { role: 'presenter' } })).body.signals;
  assert.deepStrictEqual(mine1.map((s) => s.data.sdp), ['for1']);
  const hs = await hostSignals(c);
  assert.ok(!hs.some((s) => s.type === 'ice' && s.from === 'presenter2'), 'its own mail to the host was cleared');
  assert.ok(hs.some((s) => s.type === 'ice' && s.from === undefined), 'slot 1 mail to the host stays');
  assert.strictEqual(hs[hs.length - 1].type, 'joined');
  assert.strictEqual(hs[hs.length - 1].from, 'presenter2');
});

test('room closed: all four presenters hear bye closed; rotated says rotated', async () => {
  for (const [how, reason] of [['close', 'closed'], ['rotated', 'rotated']]) {
    const c = await setup();
    const ps = [await enter(c), await enter(c, 2), await enter(c, 3), await enter(c, 4)];
    const rs = [];
    for (const p of ps) rs.push(await open(c, p));
    c.stage.closeRoom(c.code, 3000, how);
    for (const r of rs) { assert.deepStrictEqual(byes(r), [reason]); assert.ok(r.ended); }
  }
});

test('room mode (the presenter\u2019s laptop) lets a second presenter into slot 2 and leaves slot 1 alone', async () => {
  const c = await setup();
  const mode = await c.call('POST', `/${c.code}/mode`, { headers: c.host, body: { mode: 'room' } });
  assert.strictEqual(mode.status, 200);
  const p1 = await enter(c, 1), p2 = await enter(c, 2);
  assert.strictEqual(p1.admit.status, 200); assert.strictEqual(p2.admit.status, 200);
  assert.strictEqual(await knockState(c, p1), 'allowed');
  assert.strictEqual(await knockState(c, p2), 'allowed');
  assert.strictEqual((await c.call('GET', `/${c.code}/knock`, { query: { t: p2.token } })).body.mode, 'room');
  const r1 = await open(c, p1), r2 = await open(c, p2);
  assert.strictEqual((await fromHost(c, 'presenter2', 'answer', { sdp: 'two' })).status, 200);
  assert.ok(r2.text().includes('"sdp":"two"'));
  assert.ok(!r1.text().includes('"sdp":"two"'));
  assert.deepStrictEqual(byes(r1), []);
});

test('Phase 1b: a presenter is not crew, so no crew-joined hook exists on the stage and the presenter roles are not crew roles', () => {
  for (const r of ['presenter', 'presenter2', 'presenter3', 'presenter4']) assert.strictEqual(CR.isRole(r), false);
});
