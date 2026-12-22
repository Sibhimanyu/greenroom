'use strict';
// S5 (resilient-cloud-design.md section 8): the Catalyst Cache fails, then comes back. Delivery degrades (the breaker opens, an in-process Map answers),
// and when the cache is back nothing queued during the outage is lost. Slow cache: latency under the timeout only slows; over it, the breaker opens.
const test = require('node:test');
const assert = require('node:assert/strict');
const L = require('./lib');
const { makeLiveCache, OPEN_MS } = require('../../appsail/live-cache');
const { makeFakeSegment } = require('../fake-cache');

// One fake Catalyst segment for every instance, behind a REAL circuit breaker per instance (as in production: each instance has its own client).
async function withCatalyst(fn, { timeoutMs = 300 } = {}) {
  let hh = null; const t0 = Date.now();
  const clock = () => (hh ? hh.now() : t0);
  const seg = makeFakeSegment({ clock });
  const caches = [];
  const mk = () => { const c = makeLiveCache({ segment: seg, clock, timeoutMs, log: () => {} }); caches.push(c); return c; };
  // The harness gives every instance h.liveCache; here each instance gets its own client over the one segment.
  const first = mk();
  await L.withShared(async (h) => { hh = h; await fn(h, seg, caches, mk); }, { liveCache: first });
}

test('cache outage mid-session: the breaker opens, actions still flow on one instance, and after recovery the mail queued during the outage reaches the Mac', () => withCatalyst(async (h, seg) => {
  const A = await h.instance('instA'); const B = await h.instance('instB');
  const insts = [A, B];
  const s = await L.macUp(h);
  const crew = await L.crew(h, s, L.BOB, B);
  const mac = await L.sse(A.url + '/api/cohost/' + s.teamCode + '/host/stream', { ...L.V, ...s.hk });
  assert.equal((await L.act(B, s, crew, 'a1')).status, 200);
  await L.pump(h, insts);
  assert.deepEqual(L.hostFrames(mac, 'action').map((f) => f.json.data.id), ['a1'], 'before the outage');

  seg.failing = true;
  for (const id of ['a2', 'a3']) assert.equal((await L.act(B, s, crew, id)).status, 200, 'a crew write is still accepted during the outage');
  await L.pump(h, insts, 1000);
  const mid = L.hostFrames(mac, 'action').map((f) => f.json.data.id);
  assert.ok(mid.length <= 3 && mid[0] === 'a1', 'the Mac is not sent garbage while degraded');
  assert.equal((await A.get('/health')).status, 200, 'health stays 200 while the cache is down');
  assert.equal(A.app.modules.liveCache.kind, 'catalyst');
  assert.equal(await A.app.modules.liveCache.healthy(), false, 'the breaker is open on A');

  // The cache comes back: after the open window, the next calls close the breaker, and a2 and a3 still reach the Mac, once, in order.
  seg.failing = false;
  h.advance(OPEN_MS + 1000);
  await L.pump(h, insts, 3000);
  assert.equal((await L.act(B, s, crew, 'a4')).status, 200);
  await L.pump(h, insts, 2000);
  const got = L.hostFrames(mac, 'action').map((f) => f.json.data.id);
  assert.deepEqual(got, ['a1', 'a2', 'a3', 'a4'], 'nothing queued during the outage was lost, nothing twice');
  assert.equal(await A.app.modules.liveCache.healthy(), true, 'the breaker closed again');
  await mac.close();
}));

test('cache outage with the Mac and the crew on ONE instance: mail written while the breaker is open survives the recovery', () => withCatalyst(async (h, seg) => {
  const A = await h.instance('instA');
  const s = await L.macUp(h);
  const crew = await L.crew(h, s, L.BOB, A);
  const mac = await L.sse(A.url + '/api/cohost/' + s.teamCode + '/host/stream', { ...L.V, ...s.hk });
  await L.pump(h, [A], 300);
  seg.failing = true;
  for (let i = 1; i <= 6; i++) assert.equal((await L.act(A, s, crew, 'o' + i)).status, 200);
  await L.pump(h, [A], 800);
  seg.failing = false;
  h.advance(OPEN_MS + 1000);
  await L.pump(h, [A], 2500);
  const ids = L.hostFrames(mac, 'action').map((f) => f.json.data.id);
  assert.deepEqual(ids, ['o1', 'o2', 'o3', 'o4', 'o5', 'o6'], 'every action sent during the outage reaches the Mac, in order, once');
  // And the poll path (a Mac that has no stream) reads them too.
  const lp = await A.get('/api/cohost/' + s.teamCode + '/host/actions?after=0', { ...L.V, ...s.hk });
  assert.equal(lp.body.events.filter((e) => e.type === 'action').length, 6);
  await mac.close();
}));

test('slow cache (latency injected): under the timeout everything still works, only slower; over it the breaker opens and calls stay fast', () => withCatalyst(async (h, seg) => {
  const A = await h.instance('instA');
  const s = await L.macUp(h);
  const crew = await L.crew(h, s, L.BOB, A);
  seg.delayMs = 60;
  const t = Date.now();
  assert.equal((await L.act(A, s, crew, 's1')).status, 200);
  const slowMs = Date.now() - t;
  assert.ok(slowMs >= 60, 'the injected latency is really paid (' + slowMs + ' ms)');
  assert.equal(await A.app.modules.liveCache.healthy(), true, 'below the timeout the breaker stays closed');
  // Over the 300 ms timeout: every call times out; five of them open the breaker; then calls answer from memory at once.
  seg.delayMs = 450;
  for (let i = 0; i < 6 && await A.app.modules.liveCache.healthy(); i++) await A.app.modules.liveCache.get('probe' + i);
  assert.equal(await A.app.modules.liveCache.healthy(), false, 'timeouts open the breaker');
  const t2 = Date.now();
  assert.equal((await L.act(A, s, crew, 's2')).status, 200);
  assert.ok(Date.now() - t2 < 300, 'with the breaker open a write does not wait on the slow cache (' + (Date.now() - t2) + ' ms)');
  seg.delayMs = 0;
  h.advance(OPEN_MS + 1000);
  await A.app.modules.liveCache.get('trial');
  assert.equal(await A.app.modules.liveCache.healthy(), true, 'the next call is the trial and closes it');
}));
