'use strict';
// The change feed across instances (changes.js, Phase 5): two instances share one memory liveCache, on one hand-driven clock.
const test = require('node:test');
const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const { makeChanges } = require('../appsail/changes');
const { makeMemoryCache } = require('../appsail/live-cache');

function fakeTime() {
  let t = 1000, id = 0; const tasks = new Map();
  return {
    now: () => t,
    setTimeout: (fn, ms) => { const k = ++id; tasks.set(k, { at: t + ms, fn }); return k; },
    clearTimeout: (k) => tasks.delete(k),
    setInterval: (fn, ms) => { const k = ++id; tasks.set(k, { at: t + ms, fn, every: ms }); return k; },
    clearInterval: (k) => tasks.delete(k),
    async advance(ms) {
      const end = t + ms;
      for (;;) {
        const due = [...tasks].filter(([, x]) => x.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
        if (!due) break;
        const [k, x] = due; t = x.at; if (x.every) x.at += x.every; else tasks.delete(k); x.fn();
        for (let i = 0; i < 20; i++) await new Promise((r) => setImmediate(r));   // let the async cache calls settle
      }
      t = end;
    },
  };
}
function fakeRes() { const r = new EventEmitter(); r.out = []; r.writeHead = () => {}; r.write = (c) => { r.out.push(c); return true; }; r.end = () => r.emit('close'); return r; }
const frames = (res) => res.out.join('').split('\n\n').filter((f) => f.startsWith('event:')).map((f) => { const [e, d] = f.split('\n'); return { event: e.slice(7), data: JSON.parse(d.slice(6)) }; });
const settle = async (n = 20) => { for (let i = 0; i < n; i++) await new Promise((r) => setImmediate(r)); };

function pair(extra = {}) {
  const tm = fakeTime();
  const cache = extra.cache || makeMemoryCache({ clock: tm.now, log: () => {} });
  const mk = (id, e) => makeChanges({ ...tm, liveCache: cache, shared: true, instanceId: id, deployId: 'd1', warn: () => {}, ...e });
  return { tm, cache, mk };
}
const listen = (c, email) => { const res = fakeRes(); assert.equal(c.serve({ req: new EventEmitter(), res, email }), true); return res; };

test('a change on A reaches a listener on B within 2 s', async () => {
  const { tm, mk } = pair();
  const a = mk('aaaa'); await a.ready;
  const b = mk('bbbb'); await b.ready;
  await tm.advance(5000);   // both have beaten: each knows the other
  const res = listen(b, 'ada@x.org'); await settle();
  assert.equal(frames(res)[0].event, 'v');
  a.changed(['ada@x.org'], 'sessions', { ids: ['s1'] });
  await tm.advance(2600);   // journal write (250 ms) + B's poll (2 s) + coalescing (250 ms)
  const ch = frames(res).filter((f) => f.event === 'change');
  assert.equal(ch.length, 1);
  assert.equal(ch[0].data.topic, 'sessions');
  assert.deepEqual(ch[0].data.ids, ['s1']);
  a.closeAll(); b.closeAll();
});

test('a snapshot on B includes versions written on A', async () => {
  const { tm, mk } = pair();
  const a = mk('aaaa'); await a.ready;
  const b = mk('bbbb'); await b.ready;
  a.changed(['ada@x.org'], 'plans');
  await tm.advance(500);
  const sa = a.snapshot('ada@x.org'), sb = await b.snapshotAsync('ada@x.org');
  assert.equal(sb.topics.plans, sa.topics.plans);
  assert.equal(sb.topics.sessions, sa.topics.sessions, 'a topic nobody moved shows the same base on both');
  assert.equal(sb.epoch, sa.epoch);
  const res = listen(b, 'ada@x.org'); await settle();
  assert.equal(frames(res)[0].data.topics.plans, sa.topics.plans, 'the SSE first event reads the same union');
  a.closeAll(); b.closeAll();
});

test('versions merge with max: a lower write never lowers cv', async () => {
  const { tm, cache, mk } = pair();
  const a = mk('aaaa'); await a.ready;
  a.changed(['ada@x.org'], 'sessions'); await tm.advance(300);
  const ak = require('../appsail/change-rules').akOf('ada@x.org');
  const hi = (await cache.get('cv:' + ak)).sessions;
  await cache.put('cv:' + ak, { sessions: hi + 100000 }, { ttlHours: 1 });
  a.changed(['ada@x.org'], 'sessions'); await tm.advance(300);
  assert.equal((await cache.get('cv:' + ak)).sessions, hi + 100000);
  a.closeAll();
});

test('instance entries expire after 15 s without a beat', async () => {
  const { tm, mk } = pair();
  const a = mk('aaaa'); await a.ready;
  const b = mk('bbbb'); await b.ready;
  await tm.advance(5100);
  assert.equal(a.stats().instances, 2);
  b.closeAll();           // B stops beating
  await tm.advance(21000);
  assert.equal(a.stats().instances, 1);
  a.closeAll();
});

test('the journal keeps the last 256 changes', async () => {
  const { tm, cache, mk } = pair();
  const a = mk('aaaa'); await a.ready;
  for (let i = 0; i < 300; i++) a.changed(['u' + i + '@x.org'], 'sessions');
  await tm.advance(300);
  const j = await cache.get('cj:aaaa');
  assert.equal(j.entries.length, 256);
  assert.equal(j.entries[255].n, 300);
  assert.equal(a.stats().journal, 256);
  a.closeAll();
});

test('journal writes are at most one per 250 ms however many changes', async () => {
  const { tm, cache, mk } = pair();
  let puts = 0; const put = cache.put; cache.put = (k, ...r) => { if (k === 'cj:aaaa') puts++; return put(k, ...r); };
  const a = mk('aaaa'); await a.ready;
  for (let i = 0; i < 50; i++) { a.changed(['ada@x.org'], 'sessions'); await tm.advance(4); }
  await tm.advance(300);
  assert.ok(puts <= 2, 'puts ' + puts);
  a.closeAll();
});

test('no false epoch flip: a second instance of the same deploy adopts the epoch; a new deploy changes it', async () => {
  const { tm, cache, mk } = pair();
  const a = mk('aaaa', { epoch: 'ea' }); await a.ready;
  await tm.advance(100);
  const b = mk('bbbb', { epoch: 'eb' }); await b.ready;
  assert.equal(a.epoch, 'ea');
  assert.equal(b.epoch, 'ea', 'B adopted the deployment epoch');
  assert.equal((await a.snapshotAsync('ada@x.org')).epoch, (await b.snapshotAsync('ada@x.org')).epoch);
  const c = mk('cccc', { epoch: 'ec', deployId: 'd2' }); await c.ready;
  assert.equal(c.epoch, 'ec', 'a different deploy keeps its own epoch (clients re-fetch everything once)');
  a.closeAll(); b.closeAll(); c.closeAll();
});

test('breaker open: local only, nothing written, snapshot still answers', async () => {
  const tm = fakeTime();
  const base = makeMemoryCache({ clock: tm.now, log: () => {} });
  let up = true, calls = 0;
  const cache = { ...base, healthy: async () => up, get: (...a) => { calls++; return base.get(...a); }, put: (...a) => { calls++; return base.put(...a); }, mergeMap: (...a) => { calls++; return base.mergeMap(...a); } };
  const a = makeChanges({ ...tm, liveCache: cache, shared: true, instanceId: 'aaaa', warn: () => {} }); await a.ready;
  up = false; calls = 0;
  const res = listen(a, 'ada@x.org'); await settle();
  a.changed(['ada@x.org'], 'sessions');
  await tm.advance(6000);
  assert.equal(calls, 0, 'no cache call while unhealthy');
  assert.ok(frames(res).some((f) => f.event === 'change'), 'local listeners still hear local changes');
  assert.equal((await a.snapshotAsync('ada@x.org')).topics.sessions, a.snapshot('ada@x.org').topics.sessions);
  up = true;
  a.closeAll();
});

test('without a shared cache nothing starts: no timers, same interface', async () => {
  const tm = fakeTime();
  const c = makeChanges({ ...tm, epoch: 'e1' });
  c.changed(['ada@x.org'], 'sessions');
  assert.equal(c.epoch, 'e1');
  assert.equal((await c.snapshotAsync('ada@x.org')).epoch, 'e1');
});
