'use strict';
// S2 (resilient-cloud-design.md section 8): one instance of three dies mid-session. Mac on A, crew on B, presenter on C, audience on A and B.
// Nothing sent is lost, nothing is delivered twice, and every client that was on A comes back (on a new instance, new id) by its cursor.
const test = require('node:test');
const assert = require('node:assert/strict');
const L = require('./lib');

test('A dies: the Mac, the audience on A reconnect to a new instance D; crew on B and the presenter on C never notice; no action lost or run twice', () => L.withShared(async (h) => {
  const P = { app: h.app, url: h.url, get: (p, hd) => h.anon.get(p, hd), post: (p, b, hd) => h.anon.post(p, b, hd) };   // the harness's own app: the quiet fourth
  const A = await h.instance('instA'); const B = await h.instance('instB'); const C = await h.instance('instC');
  const s = await L.macUp(h);
  const crew = await L.crew(h, s, L.BOB, B);
  const alive = [P, B, C];
  // The stage: the presenter knocks on C, the Mac (A) lets it in.
  assert.equal((await A.post('/api/stage/session', { code: s.teamCode }, s.hk)).status, 200);
  const j = await C.post('/api/stage/join', { presenterCode: s.teamCode, name: 'Pat' });
  assert.equal(j.status, 200, j.text);
  assert.equal((await A.post('/api/stage/' + s.teamCode + '/admit', { id: j.body.knockId, allow: true }, s.hk)).status, 200);
  const pres = await L.sse(C.url + '/api/stage/' + s.teamCode + '/stream?role=presenter&t=' + j.body.presenterToken);
  const webB = await L.sse(B.url + '/api/cohost/' + s.teamCode + '/stream?t=' + crew.token);
  const audA = await L.sse(A.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-aaaaaaaa');
  const audB = await L.sse(B.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-bbbbbbbb');
  let stageMac = await L.sse(A.url + '/api/stage/' + s.teamCode + '/stream?role=host', s.hk);
  let mac = await L.sse(A.url + '/api/cohost/' + s.teamCode + '/host/stream', { ...L.V, ...s.hk });
  await L.pump(h, [P, A, B, C]);

  // Before: two actions from crew on B reach the Mac on A; the Mac acks one. Two questions come in, on A and on B.
  for (const id of ['a1', 'a2']) assert.equal((await L.act(B, s, crew, id)).status, 200);
  assert.equal((await L.ask(A, s, 'Q from A', 'dev-12345678')).status, 201);
  assert.equal((await L.ask(B, s, 'Q from B', 'dev-12345678')).status, 201);
  await L.pump(h, [P, A, B, C]);
  assert.deepEqual(L.hostFrames(mac, 'action').map((f) => f.json.data.id), ['a1', 'a2']);
  assert.equal((await L.ack(A, s, 'a1')).status, 200);
  await L.pump(h, [P, A, B, C], 300);
  const cursor = Number(L.hostFrames(mac, 'action').slice(-1)[0].id);

  // Two more are sent, then A is killed with no warning (no flush, no `moved` frame).
  for (const id of ['a3', 'a4']) assert.equal((await L.act(B, s, crew, id)).status, 200);
  await A.kill();
  await mac.ended; await audA.ended; await stageMac.ended;
  assert.ok(!audA.frames.some((f) => f.event === 'moved'), 'a killed process says nothing');
  // While the Mac has no stream, the crew keeps sending and the audience keeps asking (on B).
  assert.equal((await L.act(B, s, crew, 'a5')).status, 200);
  assert.equal((await L.ask(B, s, 'Q while A is down', 'dev-12345678')).status, 201);

  // A new instance (new id) comes up; the Mac and the audience that were on A come back to it.
  const D = await h.instance('instD');
  alive.push(D);
  h.advance(2000);
  mac = await L.sse(D.url + '/api/cohost/' + s.teamCode + '/host/stream?after=' + cursor, { ...L.V, ...s.hk });
  stageMac = await L.sse(D.url + '/api/stage/' + s.teamCode + '/stream?role=host', s.hk);
  const audD = await L.sse(D.url + '/api/questions/session/' + s.code + '/stream?deviceId=dev-aaaaaaaa');
  await L.pump(h, alive, 1200);
  assert.deepEqual(L.hostFrames(mac, 'action').map((f) => f.json.data.id), ['a3', 'a4', 'a5'], 'what the Mac had not seen: all of it, in order, none of the first two again');
  // The ack of a2 (sent before the kill) is still routed to its sender on B, once.
  assert.equal((await L.ack(D, s, 'a2')).status, 200);
  assert.equal((await L.ack(D, s, 'a3')).status, 200);
  await L.pump(h, alive, 600);
  for (const id of ['a1', 'a2', 'a3']) assert.equal(webB.frames.filter((f) => f.event === 'ack' && f.json.id === id && f.json.ok).length, 1, 'ack ' + id + ' reaches the sender once');
  // Crew on B and the presenter on C were never cut off.
  assert.ok(!webB.frames.some((f) => f.event === 'bye' || f.event === 'moved'));
  assert.equal(webB.ended.constructor, Promise);
  // The Mac (now on D) and the presenter (on C) still talk.
  assert.equal((await D.post('/api/stage/' + s.teamCode + '/signal', { to: 'presenter', type: 'ice', data: { n: 1 } }, s.hk)).status, 200);
  assert.equal((await C.post('/api/stage/' + s.teamCode + '/signal', { to: 'host', type: 'ice', data: { n: 2 } }, { 'x-presenter-token': j.body.presenterToken })).status, 200);
  await L.pump(h, alive, 1200);
  assert.equal(L.sig(pres, 'ice').length, 1); assert.equal(L.sig(stageMac, 'ice').length, 1);
  // Audience: all three questions are in every instance's /public (the Data Store is the truth); the stream on D hears a new one.
  const before = audD.frames.filter((f) => f.event === 'change').length;
  assert.equal((await L.ask(B, s, 'Q after', 'dev-12345678')).status, 201);
  await L.pump(h, alive, 800); await new Promise((r) => setTimeout(r, 300));   // the audience stream coalesces on a real 150 ms timer
  assert.ok(audD.frames.filter((f) => f.event === 'change').length > before, 'the audience that came back to D hears changes');
  for (const inst of [P, B, C, D]) {
    const texts = (await inst.get('/api/questions/session/' + s.code + '/public?deviceId=dev-12345678')).body.questions.map((q) => q.text).sort();
    assert.deepEqual(texts, ['Q after', 'Q from A', 'Q from B', 'Q while A is down'], 'every question, on every instance');
  }
  // The session was not marked lost and was not ended by the gap.
  const row = (await h.web(L.ADA).get('/api/library/sessions')).body.sessions.find((r) => r.id === s.id);
  assert.ok(row && row.open, 'the session is still live');
  for (const x of [stageMac, mac, webB, audB, audD, pres]) await x.close();
}));
