'use strict';
// The poll fanout (fanout.js makePollFanout, resilient-cloud-design.md section 3 (c)) with a fake clock and a shared memory cache: hint coalescing,
// tiers, a lost write healed by the 5 s refresh, the breaker fallback, and a question made on one instance reaching another's /public.
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { makePollFanout, makeLocalFanout } = require('../appsail/fanout');
const { makeMemoryCache } = require('../appsail/live-cache');
const { makeViewCache } = require('../appsail/viewcache');
const { makeBus } = require('../appsail/bus');
const { handle } = require('../appsail/core');

const quiet = () => {};
function world() {
  const w = { now: 1_000_000, ok: true, dropPuts: false, puts: 0, gets: 0 };
  const clock = () => w.now;
  const mem = makeMemoryCache({ clock, log: quiet });
  w.cache = {
    ...mem,
    healthy: async () => w.ok,
    put: async (k, v, o) => { w.puts++; if (w.dropPuts) return false; return mem.put(k, v, o); },
    get: async (k) => { w.gets++; return mem.get(k); },
  };
  w.clock = clock;
  w.fan = (id, o = {}) => makePollFanout({ liveCache: w.cache, instanceId: id, clock, log: quiet, setInterval: () => ({}), clearInterval: () => {}, ...o });
  w.advance = async (ms, fans, step = 50) => { for (let d = 0; d < ms; d += step) { w.now += step; for (const f of fans) await f.tick(); } };
  return w;
}
const collect = (fan) => { const got = []; fan.subscribe((key, msg, meta) => got.push({ key, msg, meta })); return got; };
const settle = () => new Promise((r) => setImmediate(r));

test('publish goes to local subscribers first, not marked remote; the hint is one PUT per 200 ms per key', async () => {
  const w = world();
  const A = w.fan('A');
  const got = collect(A);
  A.publish('k1', { type: 'record', event: { seq: 1 } });
  assert.equal(got.length, 1);
  assert.equal(got[0].meta.remote, false);
  await settle();
  assert.equal(w.puts, 1, 'the first of a burst goes at once');
  for (let i = 0; i < 20; i++) A.publish('k1', { type: 'record', event: { seq: 2 + i } });
  await settle();
  assert.equal(w.puts, 1, 'the burst inside 200 ms waits');
  await A.tick();                      // still inside the window
  assert.equal(w.puts, 1);
  w.now += 200; await A.tick();
  assert.equal(w.puts, 2, 'the whole burst is one write');
  const v = await w.cache.get('rv:k1');
  assert.equal(v.inst, 'A');
  assert.deepEqual(v.parts, ['record']);
  A.publish('k2', { type: 'hint', part: 'q' }); await settle();
  assert.equal(w.puts, 3, 'another key is its own window');
});

test('a change from another instance is delivered once as a remote poke naming the part; an instance ignores its own hint', async () => {
  const w = world();
  const A = w.fan('A'), B = w.fan('B');
  const gotA = collect(A), gotB = collect(B);
  A.watch('s', 'crew'); B.watch('s', 'crew');
  await w.advance(600, [A, B]);
  gotA.length = 0; gotB.length = 0;
  A.publish('s', { type: 'hint', part: 'q', v: 42 }); await settle();
  await w.advance(1000, [A, B]);
  const pokes = gotB.filter((g) => g.msg.type === 'poke' && g.msg.part === 'q');
  assert.equal(pokes.length, 1);
  assert.equal(pokes[0].meta.remote, true);
  assert.equal(pokes[0].msg.v, 42);
  assert.equal(gotA.filter((g) => g.msg.type === 'poke' && g.msg.part === 'q').length, 0, 'not echoed to the writer');
});

test('tiers: host 250 ms, crew 500 ms, audience 1 s; the fastest tier of a key wins; release stops the reading', async () => {
  const w = world();
  const A = w.fan('A', { fullMs: 1e9 });
  const reads = async (tier) => { const f = w.fan('R' + tier, { fullMs: 1e9 }); const rel = f.watch('k', tier); w.gets = 0; await w.advance(5000, [f]); rel(); return w.gets; };
  const host = await reads('host'), crew = await reads('crew'), aud = await reads('audience');
  assert.ok(host >= 19 && host <= 21, 'host ~20 GETs in 5 s: ' + host);
  assert.ok(crew >= 9 && crew <= 11, 'crew ~10: ' + crew);
  assert.ok(aud >= 4 && aud <= 6, 'audience ~5: ' + aud);
  const f = w.fan('M', { fullMs: 1e9 });
  const r1 = f.watch('k', 'audience'), r2 = f.watch('k', 'host');
  w.gets = 0; await w.advance(2000, [f]);
  assert.ok(w.gets >= 7, 'host wins: ' + w.gets);
  r2(); w.gets = 0; await w.advance(3000, [f]);
  assert.ok(w.gets <= 4, 'back to audience: ' + w.gets);
  r1(); w.gets = 0; await w.advance(3000, [f]);
  assert.equal(w.gets, 0, 'nobody listens, nothing is read');
  assert.equal(f.size().keys, 0);
  assert.ok(A);
});

test('listeners(): tiers can come from a callback instead of watch()', async () => {
  const w = world();
  let list = [{ key: 'x', tier: 'host' }];
  const f = w.fan('A', { listeners: () => list, fullMs: 1e9 });
  w.gets = 0; await w.advance(1000, [f]);
  assert.ok(w.gets >= 3);
  list = []; w.gets = 0; await w.advance(1000, [f]);
  assert.equal(w.gets, 0);
});

test('a read in flight is never doubled: a due read sets the dirty bit and one more read follows', async () => {
  const w = world();
  let release, inflight = 0, max = 0, reads = 0;
  const slow = { ...w.cache, get: async (k) => { reads++; inflight++; max = Math.max(max, inflight); await new Promise((r) => { release = r; }); inflight--; return null; } };
  const f = makePollFanout({ liveCache: slow, instanceId: 'A', clock: w.clock, log: quiet, setInterval: () => ({}), clearInterval: () => {} });
  f.watch('k', 'host');
  const t1 = f.tick();
  await settle();
  w.now += 300; const t2 = f.tick();       // due again while the first is out
  await settle(); release();
  await settle(); release();
  await Promise.all([t1, t2]);
  assert.equal(max, 1);
  assert.equal(reads, 2, 'the dirty bit asked for exactly one more read');
});

test('a lost hint write is healed by the 5 s full refresh (a "*" poke), not before', async () => {
  const w = world();
  const A = w.fan('A'), B = w.fan('B');
  const gotB = collect(B);
  B.watch('s', 'crew');
  await w.advance(1000, [B]);
  gotB.length = 0;
  w.dropPuts = true;
  A.publish('s', { type: 'record', event: {} }); await settle();
  await w.advance(4000, [B]);
  assert.equal(gotB.filter((g) => g.msg.type === 'poke').length, 0, 'nothing heard yet');
  await w.advance(1500, [B]);
  const stars = gotB.filter((g) => g.msg.type === 'poke' && g.msg.part === '*');
  assert.equal(stars.length, 1, 'the full refresh');
  assert.equal(stars[0].meta.remote, true);
});

test('breaker open: no cache reads or writes, a "*" poke every 2 s (today\'s Data Store refresh); closed again: hints resume', async () => {
  const w = world();
  const A = w.fan('A'), B = w.fan('B');
  const gotB = collect(B);
  B.watch('s', 'host');
  w.ok = false; w.gets = 0; w.puts = 0;
  A.publish('s', { type: 'record', event: {} }); await settle();
  await w.advance(6500, [A, B]);
  assert.equal(w.gets, 0); assert.equal(w.puts, 0);
  const stars = gotB.filter((g) => g.msg.part === '*').length;
  assert.ok(stars >= 3 && stars <= 4, 'about every 2 s: ' + stars);
  w.ok = true; gotB.length = 0;
  A.publish('s', { type: 'hint', part: 'q' }); await settle();
  await w.advance(1000, [A, B]);
  assert.equal(gotB.filter((g) => g.msg.part === 'q').length, 1);
});

test('start() runs the ticker through the injected interval; stop() clears it', () => {
  const w = world();
  let made = 0, cleared = 0;
  const f = w.fan('A', { setInterval: () => { made++; return { unref() {} }; }, clearInterval: () => { cleared++; } });
  f.start(); f.start(); f.stop(); f.stop();
  assert.equal(made, 1); assert.equal(cleared, 1);
  assert.ok(makeLocalFanout);
});

// ---- two instances, one Data Store: the audience's /public and close
function fakeStore(shared) {
  const s = shared;
  return {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { s.sessions[x.code] = x; },
    async closeSession(c) { s.sessions[c].is_open = false; },
    async getQuestion(id) { return s.qs[id] || null; },
    async listQuestions(c, since) { return Object.values(s.qs).filter((q) => q.session_code === c && (since == null || q.created > since)).sort((a, b) => b.created - a.created); },
    async insertQuestion(q) { const id = String(++s.n); s.qs[id] = { ...q, id }; return id; },
    async countRecentQuestions(d, since) { return Object.values(s.qs).filter((q) => q.device_id === d && q.created > since).length; },
    async countSessionQuestions(c) { return Object.values(s.qs).filter((q) => q.session_code === c).length; },
    async listFeatured(c) { return Object.values(s.qs).filter((q) => q.session_code === c && q.status === 'shown'); },
    async setEveryoneSees() {}, async endSession() {},
  };
}
function instance(w, id, data) {
  const cache = makeViewCache({ clock: w.clock });
  const bus = makeBus({ setTimer: () => 0 });
  const fanout = w.fan(id, { listeners: () => cache.codes().map((key) => ({ key, tier: 'audience' })) });
  const invalidated = [];
  // the same wiring as server-app.js
  fanout.subscribe((key, msg, meta) => {
    if (!meta || !meta.remote || msg.type !== 'poke') return;
    if (msg.part === 'q' || msg.part === '*') { cache.invalidate(key, msg.v); invalidated.push(key); }
  });
  const store = fakeStore(data);
  const hint = (code, part, v) => fanout.publish(code, { type: 'hint', part, ...(Number.isFinite(v) ? { v } : {}) });
  const call = (method, path, o = {}) => handle({ method, path, store, now: w.now, notify: bus.notify, hint, cache, ...o });
  return { call, cache, fanout, invalidated };
}

test('two instances: a question added on A is in B\'s /public within 1.5 s; the version is the same number on both', async () => {
  const w = world();
  const data = { sessions: {}, qs: {}, n: 100 };
  const A = instance(w, 'A', data), B = instance(w, 'B', data);
  const made = await A.call('POST', '/api/questions/session', { body: { title: 'T', teamCode: true }, randomBytes: crypto.randomBytes });
  const code = made.body.code;
  Object.assign(data.sessions[code], { is_open: true, everyone_sees: true });
  const pub = () => B.call('GET', `/api/questions/session/${code}/public`);
  assert.equal((await pub()).body.questions.length, 0, 'B now holds a copy');
  await w.advance(600, [A.fanout, B.fanout]);
  const asked = await A.call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Why?', name: 'Sam', deviceId: 'device-aaaa1111' } });
  assert.equal(asked.status, 201);
  assert.equal((await pub()).body.questions.length, 0, 'B has not heard yet');
  await w.advance(1500, [A.fanout, B.fanout]);
  assert.equal((await pub()).body.questions.length, 1, 'within 1.5 s');
  assert.ok(B.invalidated.includes(code));
  assert.equal(B.cache.version(code) >= A.cache.version(code), true, 'B never lags the hint\'s version');
});

test('two instances: closing on A refuses a question on B', async () => {
  const w = world();
  const data = { sessions: {}, qs: {}, n: 100 };
  const A = instance(w, 'A', data), B = instance(w, 'B', data);
  const made = await A.call('POST', '/api/questions/session', { body: { title: 'T', teamCode: true }, randomBytes: crypto.randomBytes });
  const { code, hostKey } = made.body;
  Object.assign(data.sessions[code], { is_open: true, everyone_sees: true });
  const ask = (I, d) => I.call('POST', `/api/questions/session/${code}/question`, { body: { text: 'Hi there', name: 'S', deviceId: d } });
  assert.equal((await ask(B, 'device-bbbb0001')).status, 201, 'open: B accepts');
  await w.advance(600, [A.fanout, B.fanout]);
  const closed = await A.call('POST', `/api/questions/session/${code}/close`, { headers: { 'x-host-key': hostKey }, body: {} });
  assert.equal(closed.status, 200);
  await w.advance(1500, [A.fanout, B.fanout]);
  const refused = await ask(B, 'device-bbbb0002');
  assert.notEqual(refused.status, 201, 'B refuses once it has heard');
  assert.equal((await B.call('GET', `/api/questions/session/${code}/public`)).body.open, false);
});
