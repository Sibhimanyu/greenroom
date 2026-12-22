'use strict';
// Three AppSail instances, one Data Store, one live cache (resilient-cloud-design.md Phase 6): the Stage works when the presenter, the crew and the Mac are on
// different instances, and survives a restart. Real apps from scenarios/harness.js; the clock is the harness's.
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./scenarios/harness');

const ADA = 'ada@x.org', BOB = 'bob@x.org';
const V = { 'x-greenroom-version': '99.0.0' };
const withShared = async (fn) => { const h = await start({ shared: true }); try { await fn(h); } finally { await h.stop(); } };
const joinToken = (inv) => inv.link.split('#i=')[1];
const WEB = (email) => ({ 'x-test-user': email, 'x-greenroom': '1' });
async function pump(h, insts, ms = 800) {
  for (let t = 0; t < ms; t += 100) { h.advance(100); for (const i of insts) { await i.app.modules.fanout.tick(); await i.app.tick(); } await new Promise((r) => setTimeout(r, 5)); }
}
async function sse(url, headers = {}) {
  const ac = new AbortController();
  const res = await fetch(url, { headers, signal: ac.signal });
  assert.equal(res.status, 200);
  const frames = []; let buf = '';
  const reader = res.body.getReader(); const dec = new TextDecoder();
  const loop = (async () => { try { for (;;) { const { value, done } = await reader.read(); if (done) return; buf += dec.decode(value); let i; while ((i = buf.indexOf('\n\n')) >= 0) { const raw = buf.slice(0, i); buf = buf.slice(i + 2); const f = {}; for (const line of raw.split('\n')) { const m = /^(event|id|data): ?(.*)$/.exec(line); if (m) f[m[1]] = m[2]; } if (f.event || f.data) { try { f.json = f.data ? JSON.parse(f.data) : null; } catch (_) { /* text */ } frames.push(f); } } } } catch (_) { /* aborted */ } })();
  return { frames, close: async () => { ac.abort(); await loop; } };
}
const sig = (st, type) => st.frames.filter((f) => f.event === 'signal' && f.json && f.json.type === type);
const rooms = (st) => st.frames.filter((f) => f.event === 'room').map((f) => f.json);

const macUp = async (h) => { const s = await h.macStart(ADA); s.hk = { ...V, ...s.hk }; return s; };
// The Mac on A makes the stage room; a presenter on B knocks, the Mac (A) lets it in.
async function stageUp(h, B) {
  const s = await macUp(h);
  const tc = s.teamCode;
  assert.equal((await h.anon.post('/api/stage/session', { code: tc }, s.hk)).status, 200);
  const j = await B.post('/api/stage/join', { presenterCode: tc, name: 'Pat' });
  assert.equal(j.status, 200, j.text);
  return { s, tc, knockId: j.body.knockId, token: j.body.presenterToken };
}
const admit = (h, tc, s, id, extra = {}) => h.anon.post('/api/stage/' + tc + '/admit', { id, allow: true, ...extra }, s.hk);
const fromMac = (inst, tc, s, to, type, data = {}) => inst.post('/api/stage/' + tc + '/signal', { to, type, data }, s.hk);
const fromPresenter = (inst, tc, token, type, data = {}) => inst.post('/api/stage/' + tc + '/signal', { to: 'host', type, data }, { 'x-presenter-token': token });

test('presenter on B knocks, the Mac on A hears it, lets it in, and the signals go both ways in order', () => withShared(async (h) => {
  const A = { app: h.app, url: h.url };
  const B = await h.instance('instB');
  const r = await stageUp(h, B);
  const macStream = await sse(A.url + '/api/stage/' + r.tc + '/stream?role=host', r.s.hk);
  await pump(h, [A, B]);
  const knocks = sig(macStream, 'knock');
  assert.equal(knocks.length, 1, 'the knock reached the Mac on A');
  assert.equal(knocks[0].json.data.id, r.knockId);
  assert.equal((await B.get('/api/stage/' + r.tc + '/knock?t=' + r.token)).body.state, 'pending');
  assert.equal((await admit(h, r.tc, r.s, r.knockId)).status, 200);
  assert.equal((await B.get('/api/stage/' + r.tc + '/knock?t=' + r.token)).body.state, 'allowed', 'B sees the slot taken on A');
  const pres = await sse(B.url + '/api/stage/' + r.tc + '/stream?role=presenter&t=' + r.token);
  const join = await B.post('/api/stage/join', { presenterCode: r.tc, presenterToken: r.token });
  assert.equal(join.status, 200);
  await pump(h, [A, B]);
  assert.ok(sig(macStream, 'joined').length >= 1, 'the Mac sees the presenter on B join');
  // Twelve signals each way, sent from alternating instances: each side sees its own in the order sent.
  const C = await h.instance('instC');
  for (let i = 0; i < 6; i++) {
    h.advance(2);   // one sender's calls are a few ms apart; seq is time-based, so two instances within one millisecond would tie on the instance's slot
    assert.equal((await fromPresenter(i % 2 ? C : B, r.tc, r.token, 'ice', { n: i })).status, 200);
    assert.equal((await fromMac(i % 2 ? B : h.anon, r.tc, r.s, 'presenter', 'ice', { n: i })).status, 200);
  }
  await pump(h, [A, B, C], 1200);
  assert.deepEqual(sig(macStream, 'ice').map((f) => f.json.data.n), [0, 1, 2, 3, 4, 5], 'the Mac gets the presenter\'s in order');
  assert.deepEqual(sig(pres, 'ice').map((f) => f.json.data.n), [0, 1, 2, 3, 4, 5], 'the presenter gets the Mac\'s in order');
  const seqs = sig(macStream, 'ice').map((f) => Number(f.id));
  assert.deepEqual(seqs, sig(macStream, 'ice').map((f) => f.json.seq), 'the SSE id is the seq');
  // The poll answer on C reads the same mailbox.
  const lp = await C.get('/api/stage/' + r.tc + '/signals?role=presenter&after=0', { 'x-presenter-token': r.token });
  assert.equal(lp.body.signals.filter((x) => x.type === 'ice').length, 6);
  // The Mac kicks the presenter on A: the stream on B hears `bye removed`, and the token is dead everywhere.
  assert.equal((await h.anon.post('/api/stage/' + r.tc + '/kick', { role: 'presenter' }, r.s.hk)).status, 200);
  await pump(h, [A, B, C], 1500);
  const bye = pres.frames.filter((f) => f.event === 'signal' && f.json.type === 'bye');
  assert.equal(bye.length >= 1 && bye[0].json.data.reason, 'removed');
  assert.equal((await C.get('/api/stage/' + r.tc + '/knock?t=' + r.token)).body.state, 'expired');
  await macStream.close(); await pres.close();
}));

test('the Mac\'s room state posted through C and A reaches the presenter on B in order; the crew on another instance drives it', () => withShared(async (h) => {
  const A = { app: h.app, url: h.url };
  const B = await h.instance('instB');
  const C = await h.instance('instC');
  const r = await stageUp(h, B);
  await admit(h, r.tc, r.s, r.knockId);
  const pres = await sse(B.url + '/api/stage/' + r.tc + '/stream?role=presenter&t=' + r.token);
  // A crew member on C sends a command; the Mac records and pauses (its events land on different instances).
  const inv = (await h.web(ADA).post('/api/plans/' + r.s.planned.body.plan.id + '/invites', { email: BOB, role: 'operator', send: false })).body.invite;
  const jn = await C.post('/api/invite/' + joinToken(inv) + '/join', {}, WEB(BOB));
  assert.equal(jn.status, 200, jn.text);
  assert.equal((await C.post('/api/cohost/' + r.tc + '/action', { id: 'x1', rev: 1, type: 'setPaused', on: true }, { 'x-cohost-token': jn.body.cohostToken })).status, 200);
  const ev = (inst, body) => inst.post('/api/cohost/' + r.tc + '/event', body, { ...V, ...r.s.hk });
  assert.equal((await ev({ post: (p, b, hd) => h.anon.post(p, b, hd) }, { cid: 'r1', kind: 'rec.start' })).status, 201);
  await pump(h, [A, B, C], 1500);
  assert.equal((await ev(C, { cid: 'r2', kind: 'rec.pause' })).status, 201);
  await pump(h, [A, B, C], 1500);
  const states = rooms(pres).map((s) => s.recording);
  assert.ok(states.includes('on') && states.includes('paused'), 'both states reached B: ' + states);
  assert.ok(states.indexOf('on') < states.lastIndexOf('paused'), 'in order');
  assert.equal(states[states.length - 1], 'paused');
  assert.equal((await B.get('/api/stage/' + r.tc + '/state')).body.recording, 'paused');
  await pres.close();
}));

test('two presenters knock at once on two instances: both knocks reach the Mac, and the Mac can let each into its own slot', () => withShared(async (h) => {
  const A = { app: h.app, url: h.url };
  const B = await h.instance('instB');
  const C = await h.instance('instC');
  const s = await macUp(h);
  const tc = s.teamCode;
  await h.anon.post('/api/stage/session', { code: tc }, s.hk);
  const [j1, j2] = await Promise.all([B.post('/api/stage/join', { presenterCode: tc, name: 'Pat' }), C.post('/api/stage/join', { presenterCode: tc, name: 'Quinn' })]);
  const mac = await sse(A.url + '/api/stage/' + tc + '/stream?role=host', s.hk);
  await pump(h, [A, B, C]);
  assert.deepEqual(sig(mac, 'knock').map((f) => f.json.data.label).sort(), ['Pat', 'Quinn']);
  assert.equal((await admit(h, tc, s, j1.body.knockId, { slot: 1 })).status, 200);
  assert.equal((await admit(h, tc, s, j2.body.knockId, { slot: 2 })).status, 200);
  assert.equal((await C.get('/api/stage/' + tc + '/knock?t=' + j1.body.presenterToken)).body.state, 'allowed');
  assert.equal((await B.get('/api/stage/' + tc + '/knock?t=' + j2.body.presenterToken)).body.state, 'allowed');
  await mac.close();
}));

test('a restart mid-stage keeps the room, the slots and every queued signal; nothing already delivered comes again', () => withShared(async (h) => {
  let B = await h.instance('instB');
  const r = await stageUp(h, B);
  await admit(h, r.tc, r.s, r.knockId);
  let mac = await sse(h.url + '/api/stage/' + r.tc + '/stream?role=host', r.s.hk);
  assert.equal((await fromPresenter(B, r.tc, r.token, 'offer', { n: 1 })).status, 200);
  assert.equal((await fromPresenter(B, r.tc, r.token, 'ice', { n: 2 })).status, 200);
  await pump(h, [{ app: h.app }, B]);
  const first = sig(mac, 'offer').concat(sig(mac, 'ice'));
  assert.equal(first.length, 2);
  const cursor = Math.max(...sig(mac, 'ice').map((f) => Number(f.id)));
  await mac.close();
  assert.equal((await fromPresenter(B, r.tc, r.token, 'ice', { n: 3 })).status, 200);   // sent while the Mac has no stream
  await h.restart();
  h.advance(2000);
  B = await h.instance('instB');
  assert.equal((await B.get('/api/stage/' + r.tc + '/knock?t=' + r.token)).body.state, 'allowed', 'the slot survived');
  assert.equal((await fromPresenter(B, r.tc, r.token, 'ice', { n: 4 })).status, 200);   // the new process has no room in memory
  mac = await sse(h.url + '/api/stage/' + r.tc + '/stream?role=host&after=' + cursor, r.s.hk);
  const pres = await sse(B.url + '/api/stage/' + r.tc + '/stream?role=presenter&t=' + r.token);
  assert.equal((await fromMac(h.anon, r.tc, r.s, 'presenter', 'answer', { n: 5 })).status, 200);
  await pump(h, [{ app: h.app }, B], 1200);
  assert.deepEqual(sig(mac, 'ice').map((f) => f.json.data.n), [3, 4], 'only what the Mac had not seen, in order');
  assert.deepEqual(sig(pres, 'answer').map((f) => f.json.data.n), [5]);
  // Closing the room ends it everywhere.
  assert.equal((await h.anon.post('/api/questions/session/' + r.s.code + '/close', {}, r.s.hk)).status, 200);
  await pump(h, [{ app: h.app }, B], 800);
  assert.equal((await B.post('/api/stage/join', { presenterCode: r.tc, presenterToken: r.token })).status, 404);
  await mac.close(); await pres.close();
}));

test('the Mac making the room again (a reset) on A ends the presenter\'s stream on B with `bye`, and old signals do not reach the new room', () => withShared(async (h) => {
  const A = { app: h.app, url: h.url };
  const B = await h.instance('instB');
  const r = await stageUp(h, B);
  await admit(h, r.tc, r.s, r.knockId);
  assert.equal((await fromPresenter(B, r.tc, r.token, 'offer', { n: 1 })).status, 200);
  const pres = await sse(B.url + '/api/stage/' + r.tc + '/stream?role=presenter&t=' + r.token);
  await pump(h, [A, B]);
  assert.equal((await h.anon.post('/api/stage/session', { code: r.tc }, r.s.hk)).body.existed, false);
  await pump(h, [A, B], 1500);
  assert.equal(pres.frames.filter((f) => f.event === 'signal' && f.json.type === 'bye').map((f) => f.json.data.reason)[0], 'rotated');
  const mac = await sse(A.url + '/api/stage/' + r.tc + '/stream?role=host', r.s.hk);
  await pump(h, [A, B], 800);
  assert.equal(sig(mac, 'offer').length, 0, 'the old room\'s offer is not in the new room');
  assert.equal((await B.get('/api/stage/' + r.tc + '/knock?t=' + r.token)).status, 403);
  await mac.close(); await pres.close();
}));
