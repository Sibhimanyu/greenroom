'use strict';
// GET /health/deep (resilient-cloud-design.md Phase 9): 404 without the secret, a real round trip to the cache and the live files with it, no secrets in the answer.
const test = require('node:test');
const assert = require('node:assert/strict');
const { start } = require('./scenarios/harness');
const { makeLiveCache } = require('../appsail/live-cache');
const { makeFakeSegment } = require('./fake-cache');

const SECRET = 'hunter2-purge-secret';

test('no secret, a wrong secret, a longer wrong secret, or no PURGE_SECRET set: 404 and nothing else', async () => {
  const h = await start({ env: { PURGE_SECRET: SECRET } });
  try {
    for (const hd of [{}, { 'x-purge-secret': 'nope' }, { 'x-purge-secret': SECRET + 'x' }, { 'x-purge-secret': SECRET.slice(0, -1) }]) {
      const r = await h.anon.get('/health/deep', hd);
      assert.equal(r.status, 404); assert.deepEqual(r.body, { error: 'not found' });
    }
    assert.equal((await h.anon.post('/health/deep', {}, { 'x-purge-secret': SECRET })).status, 404, 'GET only');
    assert.equal((await h.anon.get('/health')).status, 200, 'the plain check is untouched');
  } finally { await h.stop(); }
  const off = await start();
  try { assert.equal((await off.anon.get('/health/deep', { 'x-purge-secret': '' })).status, 404, 'no secret configured: off'); } finally { await off.stop(); }
});

test('with the secret: the shape, a real probe on both, and no secret or env value in the body', async () => {
  const h = await start({ env: { PURGE_SECRET: SECRET, OPS_TOKEN: 'ops-token-value' } });
  try {
    const r = await h.anon.get('/health/deep', { 'x-purge-secret': SECRET });
    assert.equal(r.status, 200, r.text);
    const b = r.body;
    assert.deepEqual(Object.keys(b).sort(), ['cache', 'draining', 'files', 'instance', 'memory', 'streams']);
    assert.equal(typeof b.instance, 'string'); assert.equal(b.draining, false); assert.equal(b.streams, 0);
    assert.deepEqual(Object.keys(b.cache).sort(), ['breaker', 'mode', 'ms', 'ok']);
    assert.equal(b.cache.mode, 'memory'); assert.equal(b.cache.ok, true); assert.equal(b.cache.breaker, 'closed'); assert.ok(b.cache.ms >= 0);
    assert.deepEqual(Object.keys(b.files).sort(), ['mode', 'ms', 'ok']);
    assert.equal(b.files.mode, 'memory'); assert.equal(b.files.ok, true);
    assert.ok(b.memory.rssMb > 0 && b.memory.heapMb > 0); assert.equal(b.memory.level, 'ok');
    assert.ok(!r.text.includes(SECRET) && !r.text.includes('ops-token-value'));
    // The probes clean up after themselves.
    assert.equal(h.app.modules.liveFiles.objects.size, 0, 'the probe object is deleted');
  } finally { await h.stop(); }
});

test('a Catalyst cache that is failing: ok false, breaker open after the failures; files failing: ok false; neither leaks the error', async () => {
  const seg = makeFakeSegment();
  const cache = makeLiveCache({ segment: seg, log: () => {} });
  const files = { kind: 'stratus', put: async () => { throw new Error('SECRET-BUCKET-ERROR'); }, head: async () => false, del: async () => {}, get: async () => null };
  const h2 = await start({ env: { PURGE_SECRET: SECRET }, liveCache: cache, files });
  try {
    const ok = await h2.anon.get('/health/deep', { 'x-purge-secret': SECRET });
    assert.equal(ok.body.cache.mode, 'catalyst'); assert.equal(ok.body.cache.ok, true);
    assert.equal(ok.body.files.mode, 'stratus'); assert.equal(ok.body.files.ok, false);
    assert.ok(!ok.text.includes('SECRET-BUCKET-ERROR'));
    seg.failing = true;
    const bad = await h2.anon.get('/health/deep', { 'x-purge-secret': SECRET });
    assert.equal(bad.body.cache.ok, false);
    for (let i = 0; i < 3; i++) await h2.anon.get('/health/deep', { 'x-purge-secret': SECRET });
    const open = await h2.anon.get('/health/deep', { 'x-purge-secret': SECRET });
    assert.equal(open.body.cache.breaker, 'open');
    assert.equal(open.body.cache.ok, false);
  } finally { await h2.stop(); }
});

test('draining shows in the deep answer', async () => {
  const h = await start({ env: { PURGE_SECRET: SECRET } });
  try {
    h.app.drain.start({ server: null }).catch(() => {});
    const r = await h.anon.get('/health/deep', { 'x-purge-secret': SECRET });
    assert.equal(r.body.draining, true);
  } finally { await h.stop(); }
});
