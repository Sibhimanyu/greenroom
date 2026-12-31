'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { EventEmitter } = require('node:events');
const { makeRegistry, makeDrain, MOVED_FRAME } = require('../appsail/drain');
const { makeMemguard } = require('../appsail/memguard');
const { makeBus } = require('../appsail/bus');
const { makeChanges } = require('../appsail/changes');
const { makeLedger } = require('../appsail/ledger');
const { makeHostVersions, TTL_MS, MAX_ENTRIES } = require('../appsail/host-version');
const { MAX_BUFFERED } = require('../appsail/sse-guard');
const Rules = require('../../short-link/site/cohost/rules.js');

function res() { const r = new EventEmitter(); r.writes = []; r.writableLength = 0; r.writableEnded = false; r.write = (x) => { r.writes.push(x); return true; }; r.end = () => { r.writableEnded = true; r.emit('close'); }; r.destroy = () => { r.destroyed = true; r.emit('close'); }; return r; }
// A manual clock for timers.
function timers() {
  let now = 0, id = 0; const q = [];
  return { now: () => now, setTimer: (fn, ms) => { const t = { fn, at: now + ms, id: ++id, unref() {} }; q.push(t); return t; },
    advance(ms) { const end = now + ms; for (;;) { q.sort((a, b) => a.at - b.at || a.id - b.id); const t = q.find((x) => x.at <= end); if (!t) break; q.splice(q.indexOf(t), 1); now = t.at; t.fn(); } now = end; } };
}
const inst = () => { let d = false; return { isDraining: () => d, setDraining: (v) => { d = !!v; } }; };

test('drain: flag first, flush awaited, every stream ended with retry + moved (never bye), server closed at 3 s, exit by 8 s', async () => {
  const T = timers(), log = [], registry = makeRegistry();
  const streams = Array.from({ length: 25 }, () => registry.add(res()));
  let flushDone = false, exits = [], i = inst();
  const drain = makeDrain({ instance: i, registry, setTimer: T.setTimer, random: () => 0.99, exit: (c) => exits.push([c, T.now()]),
    flushers: [() => { log.push('flush:start draining=' + i.isDraining()); return new Promise((r) => T.setTimer(() => { flushDone = true; log.push('flush:done'); r(); }, 100)); }],
    stopApp: () => log.push('stop') });
  const server = { closeIdleConnections: () => log.push('idle'), close: (cb) => { log.push('close'); setImmediate(cb); } };
  assert.equal(drain.draining(), false);
  const p = drain.start({ server });
  assert.equal(drain.draining(), true);
  assert.deepStrictEqual(log, ['flush:start draining=true']);
  assert.ok(streams.every((s) => !s.writableEnded), 'nothing ended at t+0');
  T.advance(499); assert.ok(streams.every((s) => !s.writableEnded));
  T.advance(2000);   // t+2.5 s: every batch (jitter at most 2 s) has gone
  assert.ok(streams.every((s) => s.writableEnded), 'every stream ended');
  for (const s of streams) { assert.deepStrictEqual(s.writes, [MOVED_FRAME]); assert.ok(s.writes[0].startsWith('retry: 500')); assert.ok(!s.writes[0].includes('bye')); }
  T.advance(501); await p; await new Promise((r) => setImmediate(r));
  assert.ok(true);
  assert.ok(flushDone);
  assert.deepStrictEqual(log.slice(0, 2), ['flush:start draining=true', 'flush:done']);
  assert.deepStrictEqual(log.slice(2, 5), ['stop', 'idle', 'close']);
  assert.strictEqual(exits.length, 1); assert.strictEqual(exits[0][0], 0);
  T.advance(6000); assert.ok(exits.length >= 1 && exits.every(([, t]) => t <= 8000));
});

test('drain: a flusher that hangs does not hold the drain past 2 s, and the hard exit comes at 8 s', async () => {
  const T = timers(), exits = [], registry = makeRegistry(), i = inst();
  const drain = makeDrain({ instance: i, registry, setTimer: T.setTimer, exit: (c) => exits.push(T.now()), flushers: [() => new Promise(() => {}), () => { throw new Error('boom'); }], log: () => {} });
  const p = drain.start({ server: { close() {}, closeIdleConnections() {} } });   // close never calls back
  T.advance(3000); await p;
  assert.deepStrictEqual(exits, []);
  T.advance(5000); assert.deepStrictEqual(exits, [8000]);
  assert.strictEqual(drain.start({}), p, 'a second SIGTERM does nothing');
});

test('registry: a stream that closes by itself leaves; a slow reader is dropped on the next write', () => {
  const registry = makeRegistry(), a = registry.add(res()), b = registry.add(res());
  a.emit('close'); assert.equal(registry.size(), 1);
  b.writableLength = MAX_BUFFERED + 1;
  assert.strictEqual(b.write('x'), false); assert.ok(b.destroyed); assert.equal(registry.size(), 0);
});

test('memguard: soft at 85%, hard at 92% of X_ZOHO_CATALYST_RUNTIME_MEMORY (1024 MB default); callbacks fire on the way', () => {
  const MB = 1024 * 1024; let used = 0; const ev = [];
  const g = makeMemguard({ env: { X_ZOHO_CATALYST_RUNTIME_MEMORY: '1000' }, rss: () => used, onSoft: (v) => ev.push('soft:' + v), onHard: (v) => ev.push('hard:' + v) });
  used = 849 * MB; assert.equal(g.sample(), 'ok');
  used = 850 * MB; assert.equal(g.sample(), 'soft'); assert.ok(g.soft() && !g.hard());
  used = 919 * MB; assert.equal(g.sample(), 'soft');
  used = 920 * MB; assert.equal(g.sample(), 'hard'); assert.ok(g.hard());
  used = 500 * MB; assert.equal(g.sample(), 'ok');
  assert.deepStrictEqual(ev.filter((e) => e.startsWith('soft')), ['soft:true', 'soft:false']);
  assert.deepStrictEqual(ev.filter((e) => e.startsWith('hard')), ['hard:false', 'hard:true', 'hard:false']);
  const d = makeMemguard({ env: {}, rss: () => 880 * MB }); assert.equal(d.sample(), 'soft', '1024 MB default: 880 MB is 86%');
  assert.equal(makeMemguard({ env: { X_ZOHO_CATALYST_RUNTIME_MEMORY: 'x' } }).limitBytes(), 1024 * MB);
});

test('memguard: the timer samples every 2 s', () => {
  const calls = []; const g = makeMemguard({ rss: () => 0, setInterval: (fn, ms) => { calls.push(ms); return { unref() {} }; }, clearInterval() {} });
  g.start(); g.start(); assert.deepStrictEqual(calls, [2000]);
});

test('bus: a slow writer (over 256 KB unsent) is dropped, the others still get the frame', () => {
  const bus = makeBus({ setTimer: () => {}, heartbeatMs: 1e9 });
  const slow = res(), fine = res();
  bus.subscribe('482015', slow, { ip: '1.1.1.1' }); bus.subscribe('482015', fine, { ip: '2.2.2.2' });
  slow.writableLength = MAX_BUFFERED + 1;
  bus.push('482015', 'live', { a: 1 });
  assert.ok(slow.destroyed); assert.equal(bus.count(), 1);
  assert.ok(fine.writes.some((w) => w.startsWith('event: live')));
});

test('changes feed: a slow stream is dropped', () => {
  const ch = makeChanges({ coalesceMs: 0 }); const r = res(); r.writeHead = () => {};
  assert.ok(ch.serve({ req: new EventEmitter(), res: r, email: 'a@x.org' }));
  assert.equal(ch.stats().streams, 1);
  r.writableLength = MAX_BUFFERED + 1;
  ch.changed('a@x.org', 'sessions'); ch.flushAll();
  assert.equal(ch.stats().streams, 0); assert.ok(r.destroyed);
  ch.closeAll();
});

test('ledger: over the cap or idle, sessions leave after their saves; a pinned (room) session stays', async () => {
  let t = 0; const l = makeLedger({ clock: () => t });
  const pins = new Set(['k0']); l.setPinned((k) => pins.has(k));
  l.setMax(3);
  for (let i = 0; i < 5; i++) { await l.load('k' + i, null); t += 10; }
  await new Promise((r) => setImmediate(r));
  assert.ok(l.size() <= 3, 'size ' + l.size()); assert.ok(l.isLoaded('k0'), 'pinned kept'); assert.ok(l.isLoaded('k4'), 'newest kept');
  t += 16 * 60 * 1000; await l.sweepIdle();
  assert.equal(l.size(), 1); assert.ok(l.isLoaded('k0'));
  pins.clear(); t += 16 * 60 * 1000; await l.sweepIdle(); assert.equal(l.size(), 0);
});

test('ledger: eviction waits for the unsaved states to be written', async () => {
  let t = 0, saved = false; const l = makeLedger({ clock: () => t });
  const store = { upsertSessionState: () => new Promise((r) => setTimeout(() => { saved = true; r(); }, 20)), listSessionState: async () => [], insertSessionEvent: async () => ({ seq: '1' }), listSessionEvents: async () => [] };
  await l.load('k', store); l.setState('k', store, 'joinCard', { on: true, by: 'x', at: 1 }, 5);
  t += 16 * 60 * 1000; const gone = await l.sweepIdle(); assert.ok(saved, 'saved before it went'); assert.deepStrictEqual(gone, [true]);
});

test('host-version: the cached flag expires after 60 s, is capped, and invalidate(key) drops it at once', async () => {
  let t = 1000; const hv = makeHostVersions({ clock: () => t });
  const session = { id: '7', code: '111111', team_code: '222222', host_key_hash: 'h' };
  const store = { upsertSessionState: async () => {}, listSessionState: async () => [] };
  await hv.set(store, session, true);
  assert.equal(hv.cached('111111'), true);
  t += TTL_MS - 1; assert.equal(hv.cached('111111'), true);
  t += 2; assert.equal(hv.cached('111111'), false, 'expired');
  await hv.set(store, session, true); hv.invalidate(require('../appsail/ledger-rules').sessionKey(session));
  assert.equal(hv.cached('111111'), false);
  for (let i = 0; i < MAX_ENTRIES + 50; i++) await hv.set(store, { id: 'x' + i, code: String(100000 + i), host_key_hash: 'h' }, true);
  assert.ok(hv.size().memory <= MAX_ENTRIES && hv.size().codes <= MAX_ENTRIES);
});

test('cohost page: the Reconnecting chip waits 3 s', () => {
  assert.strictEqual(Rules.CHIP_GRACE_MS, 3000);
  assert.strictEqual(Rules.chipShows(0, 10000), false);
  assert.strictEqual(Rules.chipShows(1000, 3999), false);
  assert.strictEqual(Rules.chipShows(1000, 4000), true);
});
