'use strict';
// Two AppSail instances, one Data Store, one live cache (resilient-cloud-design.md Phase 4c): the Mac's mailbox and the acks work when the Mac streams
// from A and the crew member from B, and survive a restart of the Mac's instance. Real apps from scenarios/harness.js; the clock is the harness's.
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./scenarios/harness');

const ADA = 'ada@x.org', BOB = 'bob@x.org', CY = 'cy@x.org';
const V = { 'x-greenroom-version': '99.0.0' };
const withShared = async (fn) => { const h = await start({ shared: true }); try { await fn(h); } finally { await h.stop(); } };
const joinToken = (inv) => inv.link.split('#i=')[1];
const WEB = (email) => ({ 'x-test-user': email, 'x-greenroom': '1' });
const invite = async (h, s, email, role) => (await h.web(ADA).post('/api/plans/' + s.planned.body.plan.id + '/invites', { email, role, send: false })).body.invite;
const crew = async (h, s, email, inst) => {
  const tok = joinToken(await invite(h, s, email, 'operator'));
  const r = inst ? await inst.post('/api/invite/' + tok + '/join', {}, WEB(email)) : await h.web(email).post('/api/invite/' + tok + '/join', {});
  assert.equal(r.status, 200, r.text);
  return { id: r.body.id, token: r.body.cohostToken };
};
// Moves the fake clock in small steps, ticking every instance's fan-out and clock step, with a real pause for the cache and the sockets.
async function pump(h, insts, ms = 500) {
  for (let t = 0; t < ms; t += 100) { h.advance(100); for (const i of insts) { await i.app.modules.fanout.tick(); await i.app.tick(); } await new Promise((r) => setTimeout(r, 5)); }
}
// An SSE connection: frames [{event, id, data}] as they arrive.
async function sse(url, headers = {}) {
  const ac = new AbortController();
  const res = await fetch(url, { headers, signal: ac.signal });
  assert.equal(res.status, 200);
  const frames = []; let buf = '';
  const reader = res.body.getReader(); const dec = new TextDecoder();
  const pump = (async () => { try { for (;;) { const { value, done } = await reader.read(); if (done) return; buf += dec.decode(value); let i; while ((i = buf.indexOf('\n\n')) >= 0) { const raw = buf.slice(0, i); buf = buf.slice(i + 2); const f = {}; for (const line of raw.split('\n')) { const m = /^(event|id|data): ?(.*)$/.exec(line); if (m) f[m[1]] = m[2]; } if (f.event || f.data) { try { f.json = f.data ? JSON.parse(f.data) : null; } catch (_) { /* text */ } frames.push(f); } } } } catch (_) { /* aborted */ } })();
  return { frames, close: async () => { ac.abort(); await pump; } };
}
const hostFrames = (st, type) => st.frames.filter((f) => f.event === 'host' && f.json && f.json.type === type && f.json.seq > 0);
const act = (inst, s, c, id, on = true) => inst.post('/api/cohost/' + s.teamCode + '/action', { id, rev: 1, type: 'setPaused', on }, { 'x-cohost-token': c.token });
const ack = (inst, s, id, extra = {}) => inst.post('/api/cohost/' + s.teamCode + '/ack', { id, ok: true, ...extra }, { ...V, ...s.hk });

test('crew on B sends a command: the Mac on A gets it in order (id: is the seq) and acks; the sender on B sees the ack', () => withShared(async (h) => {
  const A = { app: h.app, url: h.url, post: (p, b, hd) => h.anon.post(p, b, hd), get: (p, hd) => h.anon.get(p, hd) };
  const B = await h.instance('instB');
  const s = await h.macStart(ADA);
  const c = await crew(h, s, BOB, B);
  const mac = await sse(A.url + '/api/cohost/' + s.teamCode + '/host/stream', { ...V, ...s.hk });
  const web = await sse(B.url + '/api/cohost/' + s.teamCode + '/stream?t=' + c.token);
  for (const id of ['a1', 'a2', 'a3']) { const r = await act(B, s, c, id); assert.equal(r.status, 200, r.text); assert.ok(Number.isSafeInteger(r.body.seq) && r.body.seq < 2 ** 53); }
  await pump(h, [A, B]);
  const got = hostFrames(mac, 'action');
  assert.deepEqual(got.map((f) => f.json.data.id), ['a1', 'a2', 'a3'], 'in the order sent');
  assert.deepEqual(got.map((f) => Number(f.id)), got.map((f) => f.json.seq), 'the SSE id is the seq, a number');
  assert.ok(got[0].json.seq < got[1].json.seq && got[1].json.seq < got[2].json.seq);
  assert.equal((await ack(A, s, 'a2', { received: true })).status, 200);
  assert.equal((await ack(A, s, 'a2')).status, 200);
  await pump(h, [A, B]);
  const acks = web.frames.filter((f) => f.event === 'ack');
  assert.ok(acks.some((f) => f.json.id === 'a2' && f.json.received), 'received reaches the sender on B');
  const final = acks.filter((f) => f.json.id === 'a2' && f.json.ok);
  assert.equal(final.length, 1);
  assert.equal(Number(final[0].id), final[0].json.seq);
  // The poll answer (B) carries the same ack, and a duplicate action id is one delivery.
  const poll = await B.get('/api/cohost/' + s.teamCode + '/poll?ack=0', { 'x-cohost-token': c.token });
  assert.deepEqual(poll.body.acks.map((a) => a.id), ['a2']);
  assert.equal((await act(B, s, c, 'a1')).body.duplicate, true);
  await pump(h, [A, B]);
  assert.equal(hostFrames(mac, 'action').length, 3);
  // An ack for an action nobody sent is 404, on either instance.
  assert.equal((await ack(A, s, 'nope')).status, 404);
  await mac.close(); await web.close();
}));

test('two instances sending at once lose nothing and the Mac sees them in one order, each once', () => withShared(async (h) => {
  const A = { app: h.app, url: h.url, post: (p, b, hd) => h.anon.post(p, b, hd) };
  const B = await h.instance('instB');
  const s = await h.macStart(ADA);
  const cb = await crew(h, s, BOB, B);
  const ca = await crew(h, s, CY);
  const mac = await sse(A.url + '/api/cohost/' + s.teamCode + '/host/stream', { ...V, ...s.hk });
  const sends = [];
  for (let i = 0; i < 6; i++) { sends.push(act(B, s, cb, 'b' + i, i % 2 === 0)); sends.push(act(A, s, ca, 'c' + i, i % 2 === 0)); }
  for (const r of await Promise.all(sends)) assert.equal(r.status, 200, r.text);
  await pump(h, [A, B], 800);
  const got = hostFrames(mac, 'action');
  assert.equal(got.length, 12);
  assert.equal(new Set(got.map((f) => f.json.data.id)).size, 12, 'each once');
  const seqs = got.map((f) => f.json.seq);
  assert.deepEqual(seqs, [...seqs].sort((x, y) => x - y), 'in seq order');
  // Each sender's own actions keep the order it sent them in.
  assert.deepEqual(got.filter((f) => f.json.data.id[0] === 'b').map((f) => f.json.data.id), ['b0', 'b1', 'b2', 'b3', 'b4', 'b5']);
  assert.deepEqual(got.filter((f) => f.json.data.id[0] === 'c').map((f) => f.json.data.id), ['c0', 'c1', 'c2', 'c3', 'c4', 'c5']);
  // The long-poll answer on B reads the same mailbox.
  const lp = await B.get('/api/cohost/' + s.teamCode + '/host/actions?after=0', { ...V, ...s.hk });
  assert.equal(lp.body.events.filter((e) => e.type === 'action').length, 12);
  await mac.close();
}));

test('the Mac\'s instance restarts mid-queue: nothing is lost and nothing already delivered comes again; acks still route; done seq survives', () => withShared(async (h) => {
  let B = await h.instance('instB');
  const s = await h.macStart(ADA);
  const c = await crew(h, s, BOB, B);
  let mac = await sse(h.url + '/api/cohost/' + s.teamCode + '/host/stream', { ...V, ...s.hk });
  assert.equal((await act(B, s, c, 'a1')).status, 200);
  assert.equal((await act(B, s, c, 'a2')).status, 200);
  await pump(h, [{ app: h.app }, B]);
  const first = hostFrames(mac, 'action');
  assert.deepEqual(first.map((f) => f.json.data.id), ['a1', 'a2']);
  const cursor = Number(first[1].id);
  assert.equal((await h.anon.post('/api/cohost/' + s.teamCode + '/records/done', { seq: '5' }, { ...V, ...s.hk })).status, 200);
  await mac.close();
  assert.equal((await act(B, s, c, 'a3')).status, 200);   // sent while the Mac has no stream
  await h.restart();   // the harness stops every instance with it: B comes back too (empty memory, the same id, the same cache)
  h.advance(2000);   // a restart takes time (and a new process has a new instance id; this harness reuses the id, so the clock must move on)
  B = await h.instance('instB');
  const instA = { app: h.app };
  assert.equal((await act(B, s, c, 'a4')).status, 200);   // sent while A has no room in memory
  mac = await sse(h.url + '/api/cohost/' + s.teamCode + '/host/stream?after=' + cursor, { ...V, ...s.hk });
  await pump(h, [instA, B], 800);
  assert.deepEqual(hostFrames(mac, 'action').map((f) => f.json.data.id), ['a3', 'a4'], 'only what the Mac had not seen, in order');
  const done = await h.anon.post('/api/cohost/' + s.teamCode + '/records/done', { seq: '3' }, { ...V, ...s.hk });
  assert.equal(done.body.done, '5', 'the done seq is not lowered by the restart');
  // The ack of an action sent before the restart reaches the sender on B.
  const web = await sse(B.url + '/api/cohost/' + s.teamCode + '/stream?t=' + c.token);
  assert.equal((await ack({ post: (p, b, hd) => h.anon.post(p, b, hd) }, s, 'a1')).status, 200);
  await pump(h, [instA, B]);
  assert.ok(web.frames.some((f) => f.event === 'ack' && f.json.id === 'a1' && f.json.ok), 'routed to B after the restart');
  await mac.close(); await web.close();
}));

test('the Mac\'s snapshot posted to A is on B; the watching count of B\'s operator reaches A', () => withShared(async (h) => {
  const B = await h.instance('instB');
  const s = await h.macStart(ADA);
  const c = await crew(h, s, BOB, B);
  const st = await h.anon.post('/api/cohost/' + s.teamCode + '/state', { rev: 3, state: { sessionName: 'Optics' } }, { ...V, ...s.hk });
  assert.equal(st.status, 200, st.text);
  const poll = await B.get('/api/cohost/' + s.teamCode + '/poll?rev=0', { 'x-cohost-token': c.token });
  assert.equal(poll.body.rev, 3, 'B reads rs');
  assert.equal((await h.anon.post('/api/cohost/' + s.teamCode + '/state', { rev: 2, state: {} }, { ...V, ...s.hk })).status, 409, 'a lower rev is stale on every instance');
  const web = await sse(B.url + '/api/cohost/' + s.teamCode + '/stream?t=' + c.token);
  await pump(h, [{ app: h.app }, B], 6000);
  const w = await h.anon.get('/api/cohost/' + s.teamCode + '/cohosts', { ...V, ...s.hk });
  assert.equal(w.body.watching, 1, 'A counts the operator whose stream is on B');
  await web.close();
}));
