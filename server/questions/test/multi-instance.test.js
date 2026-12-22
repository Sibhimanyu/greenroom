'use strict';
// Two AppSail instances, one Data Store, one live cache (resilient-cloud-design.md Phase 4a): the room's meta and the host's liveness are shared, so a
// request or a ping that lands on the other instance neither ends the session nor makes a second room. Real apps from scenarios/harness.js.
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./scenarios/harness');

const ADA = 'ada@x.org';
const MIN = 60 * 1000;
const withShared = async (fn) => { const h = await start({ shared: true }); try { await fn(h); } finally { await h.stop(); } };
const rows = (h) => h.store.lib.select('LibSession', {});
// The Mac's call to another instance with the host key.
const V = { 'x-greenroom-version': '99.0.0' };   // the Mac's app version (older ones are refused 426)
const ping = (inst, s) => inst.post('/api/cohost/' + s.teamCode + '/ping', {}, { ...V, ...s.hk });
const tickAll = (...inst) => Promise.all(inst.map((i) => i.app.tick()));
// Moves the clock in 5 s steps; `pings` are the instances the Mac pings each step, `ticks` run their timers each step.
async function run(h, ms, { pings = [], ticks = [], s }) {
  for (let t = 0; t < ms; t += 5000) {
    h.advance(5000);
    for (const p of pings) await ping(p, s);
    await tickAll(...ticks);
  }
}

test('the Mac pings B: A (which made the room) never ends the session, and /open on B is created:false', () => withShared(async (h) => {
  const A = { app: h.app, get: (p, hd) => h.anon.get(p, hd), post: (p, b, hd) => h.anon.post(p, b, hd) };
  const B = await h.instance('instB');
  const s = await h.macStart(ADA, { plan: false });
  assert.equal(s.opened.body.created, true);
  const again = await B.post('/api/cohost/' + s.teamCode + '/open', {}, { ...V, ...s.hk });
  assert.equal(again.status, 200);
  assert.equal(again.body.created, false, 'the room exists on another instance: the Mac keeps its action position');
  await run(h, 12 * MIN, { pings: [B], ticks: [A, B], s });
  assert.equal(Number((await rows(h))[0].ended), 0, 'twelve minutes of pings to B: A never ended the session');
  assert.equal((await h.web(ADA).get('/api/library/sessions')).body.sessions[0].open, true);
  const there = await ping(A, s);
  assert.equal(there.status, 200, 'A still answers for the room');
}));

test('sweepGone on A leaves a session only B holds', () => withShared(async (h) => {
  const A = { app: h.app };
  const B = await h.instance('instB');
  // The room is made on B (never on A); the row is saved through A.
  const made = await h.mac(ADA).post('/api/questions/session', { title: 'Optics', teamCode: true });
  const { code, teamCode, hostKey } = made.body;
  const hk = { ...V, 'x-host-key': hostKey };
  const s = { teamCode, hk };
  assert.equal((await B.post('/api/cohost/' + teamCode + '/open', {}, hk)).body.created, true);
  const saved = await h.mac(ADA).post('/api/library/sessions', { code, title: 'Optics', started: h.now() }, hk);
  assert.equal(saved.status, 200);
  await run(h, 15 * MIN, { pings: [B], ticks: [A, B], s });
  await A.app.modules.library.sweepGone({ headers: {} }, h.now(), { force: true });
  assert.equal(Number((await rows(h))[0].ended), 0, 'A has no room in its memory, but the shared room is live');
  assert.equal(A.app.modules.cohost.liveOf((await rows(h))[0].session_key), 'live', 'and it says so from the shared meta and liveness');
}));

test('the host vanishes: at 10 minutes exactly one instance ends the session, once', () => withShared(async (h) => {
  const A = { app: h.app };
  const B = await h.instance('instB');
  const s = await h.macStart(ADA, { plan: false });
  await B.post('/api/cohost/' + s.teamCode + '/open', {}, { ...V, ...s.hk });   // B holds a copy too
  let ends = 0;
  for (const x of [A, B]) { const lib = x.app.modules.library; const was = lib.endedByServer; lib.endedByServer = async (o) => { ends++; return was(o); }; }
  await run(h, 9 * MIN, { pings: [B], ticks: [A, B], s });
  assert.equal(ends, 0);
  await run(h, 11 * MIN, { pings: [], ticks: [A, B], s });
  assert.equal(ends, 1, 'the end claim lets one instance call onEnded');
  const row = (await rows(h))[0];
  assert.ok(Number(row.ended) > 0);
  assert.equal(row.ended_by, 'lost');
  // Every instance now answers 410 "ended" for the code (the ended answer is shared).
  for (const inst of [{ post: (p, b, hd) => h.anon.post(p, b, hd) }, B]) {
    const r = await inst.post('/api/cohost/' + s.teamCode + '/ping', {}, { ...V, ...s.hk });
    assert.ok(r.status === 410 || r.status === 404, 'gone: ' + r.status);
  }
}));

test('a host stream on this instance makes its key poll at the host tier', async () => {
  const { makeCohost } = require('../appsail/cohost');
  const watched = [];
  const fanout = { publish() {}, subscribe() { return () => {}; }, watch: (key, tier) => { const rec = { key, tier, released: false }; watched.push(rec); return () => { rec.released = true; }; } };
  const { EventEmitter } = require('node:events');
  const cohost = makeCohost({ fanout, setInterval: () => ({ unref() {} }), liveTruth: true });
  const res = new EventEmitter(); res.write = () => true; res.end = () => res.emit('close');
  const room = { key: 'k1', code: '123456', hostStreams: new Set(), streams: new Set(), box: require('../appsail/stage-rules').newMailbox() };
  assert.equal(cohost.subscribe(res, { kind: 'host', room, after: 0 }, { now: 1 }), true);
  assert.deepEqual(watched.map((w) => [w.key, w.tier, w.released]), [['k1', 'host', false]]);
  res.end();
  assert.equal(watched[0].released, true, 'released when the stream closes');
});

test('a question made on app A is in app B\'s /public (makeApp level, one cache, one Data Store)', () => withShared(async (h) => {
  const B = await h.instance('instB');
  const s = await h.macStart(ADA, { plan: false });
  const pub = () => B.get('/api/questions/session/' + s.code + '/public?deviceId=dev-12345678');
  assert.equal((await h.mac(ADA).post('/api/questions/session/' + s.code + '/open', {}, s.hk)).status, 200);
  const rec = await h.mac(ADA).post('/api/cohost/' + s.teamCode + '/event', { cid: 'r1', kind: 'rec.start' }, s.hk);   // items are taken only while a take runs
  assert.equal(rec.status, 201, rec.text);
  assert.equal((await pub()).body.questions.length, 0);   // B now holds a view copy and listens
  const asked = await h.anon.post('/api/questions/session/' + s.code + '/question', { text: 'Why is the sky blue?', deviceId: 'dev-12345678' });
  assert.equal(asked.status, 201, asked.text);
  for (let i = 0; i < 40; i++) { h.advance(50); await h.app.modules.fanout.tick(); await B.app.modules.fanout.tick(); }
  const seen = (await pub()).body.questions.map((q) => q.text);
  assert.ok(seen.includes('Why is the sky blue?'), 'B read the hint and dropped its stale copy: ' + JSON.stringify(seen));
}));

// ---- Phase 4b: the crew roster in the shared cache (crew-store.js)
const BOB = 'bob@x.org', CY = 'cy@x.org', DEE = 'dee@x.org';
const joinToken = (inv) => inv.link.split('#i=')[1];
const WEB = (email) => ({ 'x-test-user': email, 'x-greenroom': '1' });
const invite = async (h, s, email, role) => (await h.web(ADA).post('/api/plans/' + s.planned.body.plan.id + '/invites', { email, role, send: false })).body.invite;
const knock = (inst, s, tok) => inst.get('/api/cohost/' + s.teamCode + '/knock?t=' + tok);
const hostRoster = async (inst, s) => (await inst.get('/api/cohost/' + s.teamCode + '/cohosts', { ...V, ...s.hk })).body.cohosts;
const ticks = async (h, ...inst) => { for (let i = 0; i < 12; i++) { h.advance(100); for (const x of inst) await x.app.modules.fanout.tick(); } };

test('an invite joined on A authenticates a crew call on B (one GET of ct, then the member)', () => withShared(async (h) => {
  const B = await h.instance('instB');
  const s = await h.macStart(ADA);
  const joined = await h.web(BOB).post('/api/invite/' + joinToken(await invite(h, s, BOB, 'moderator')) + '/join', {});
  assert.equal(joined.status, 200, joined.text);
  const tok = joined.body.cohostToken;
  const k = await knock(B, s, tok);
  assert.equal(k.status, 200, 'B has no local member: the shared roster answers: ' + k.text);
  assert.deepEqual([k.body.state, k.body.id, k.body.role], ['allowed', joined.body.id, 'moderator']);
  const act = await B.post('/api/cohost/' + s.teamCode + '/action', { id: 'a1', rev: 1, type: 'setPaused', on: true }, { 'x-cohost-token': tok });
  assert.ok(act.status < 400 || act.status === 403, 'an action reaches B\'s room: ' + act.status);   // a moderator may not act; the point is authentication passed
  assert.notEqual((await knock(B, s, 'not-a-token')).status, 200);
  assert.equal((await hostRoster(B, s)).some((c) => c.id === joined.body.id), true, 'and the host reading B\'s roster sees them');
}));

test('three operator invites joined at once on A and B: two operators and one demoted to a moderator with the notice', () => withShared(async (h) => {
  const B = await h.instance('instB');
  const s = await h.macStart(ADA);
  const toks = [];
  for (const e of [BOB, CY, DEE]) toks.push(joinToken(await invite(h, s, e, 'operator')));
  const post = (inst, email, tok) => (inst === 'A' ? h.web(email).post('/api/invite/' + tok + '/join', {}) : B.post('/api/invite/' + tok + '/join', {}, WEB(email)));
  const rs = await Promise.all([post('A', BOB, toks[0]), post('B', CY, toks[1]), post('A', DEE, toks[2])]);
  for (const r of rs) assert.equal(r.status, 200, r.text);
  const roles = rs.map((r) => r.body.role).sort();
  assert.deepEqual(roles, ['moderator', 'operator', 'operator']);
  const demoted = rs.find((r) => r.body.role === 'moderator');
  assert.ok(demoted.body.notice, 'the demoted one is told');
  assert.equal(demoted.body.requested, 'operator');
  const stored = await A_crew(h, s);
  assert.deepEqual(stored.map((m) => m.role).sort(), ['moderator', 'operator', 'operator'], 'the shared roster agrees');
}));
const A_crew = (h, s) => h.app.modules.cohost.crewOfShared(s.teamCode, s.code);

test('remove on A: B rejects the token within the hint interval and ends the person\'s stream', () => withShared(async (h) => {
  const B = await h.instance('instB');
  const s = await h.macStart(ADA);
  const joined = await h.web(BOB).post('/api/invite/' + joinToken(await invite(h, s, BOB, 'moderator')) + '/join', {});
  const tok = joined.body.cohostToken;
  assert.equal((await knock(B, s, tok)).status, 200);   // B holds a copy now
  const ac = new AbortController();
  const stream = await fetch(B.url + '/api/cohost/' + s.teamCode + '/stream?t=' + tok, { signal: ac.signal });
  assert.equal(stream.status, 200);
  let bye = false;
  const reader = stream.body.getReader(); const dec = new TextDecoder();
  const pump = (async () => { try { for (;;) { const { value, done } = await reader.read(); if (done) return; if (/event: bye/.test(dec.decode(value))) bye = true; } } catch (_) { /* aborted */ } })();
  const rm = await h.anon.post('/api/cohost/' + s.teamCode + '/remove', { id: joined.body.id }, { ...V, ...s.hk });
  assert.equal(rm.status, 200, rm.text);
  await ticks(h, h.app && { app: h.app }, B);   // within a second of fake time, a few ticks
  await new Promise((r) => setTimeout(r, 50));
  assert.equal((await knock(B, s, tok)).status, 403, 'B no longer authenticates the removed token');
  assert.equal(bye, true, 'and B told the open stream');
  ac.abort(); await pump;
  assert.equal((await knock(h.app && { get: (p) => h.anon.get(p) }, s, tok)).status, 403, 'A too');
}));

test('owner re-seat after a restart keeps the seat: same crew id, the earlier token still works', () => withShared(async (h) => {
  const s = await h.macStart(ADA);
  const first = await h.web(ADA).post('/api/library/sessions/' + s.id + '/console', {});
  assert.equal(first.status, 200, first.text);
  await h.restart();   // every in-memory room is gone; the cache is not
  const again = await h.web(ADA).post('/api/library/sessions/' + s.id + '/console', {});
  assert.equal(again.status, 200, again.text);
  assert.equal(again.body.id, first.body.id, 'one seat per person, across the restart');
  assert.equal(again.body.owner, true);
  const old = await knock({ get: (p) => h.anon.get(p) }, s, first.body.cohostToken);
  assert.equal(old.status, 200, 'the first browser\'s token is still good: ' + old.text);
  assert.equal(old.body.id, first.body.id);
}));
