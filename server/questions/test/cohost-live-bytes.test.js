'use strict';
// Phase 3 (resilient-cloud-design.md): the live bytes are in a shared bucket, their facts in a shared cache, so two instances behave as one.
const test = require('node:test');
const assert = require('node:assert');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const C = require('../appsail/cohost-rules');
const { makeMemoryFiles, makeLiveFiles } = require('../appsail/live-files');
const { makeMemoryCache } = require('../appsail/live-cache');

const noTimers = () => ({ unref() {} });
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);
const JPEG = (len = 100) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(len, 1)]);
const PDF = (len) => Buffer.concat([Buffer.from('%PDF-1.4\n'), Buffer.alloc(len - 9, 0x20)]);

function fakeStore() {
  const s = { sessions: {} };
  return Object.assign(s, { async getSession(c) { return s.sessions[c] || null; }, async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; }, async endSession(c, now) { s.sessions[c].expires_at = now; }, async closeSession(c) { s.sessions[c].is_open = false; }, async createSession(x) { s.sessions[x.code] = x; } });
}

// Two instances (A, B) over one store, one bucket and one cache. Each has its own rooms: the room is opened on both.
async function setup({ files = makeMemoryFiles(), clockStart = 2000 } = {}) {
  const store = fakeStore();
  const liveCache = makeMemoryCache();
  // Both instances draw the same "random" ids, so the crew member has the same id and token on each (the crew list is the other phases' business).
  const seq = () => { let k = 0; return (len) => Buffer.alloc(len, 0).map((_, i) => (++k * 31 + i * 7) % 251); };
  const mk = () => makeCohost({ legacyKnock: true, randomBytes: seq(), setInterval: noTimers, startSeq: 0, liveCache, files });
  const A = mk(), B = mk();
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { teamCode: code, hostKey } = created.body;
  let clock = clockStart;
  const callOn = (inst) => (method, path, o = {}) => inst.handle({ method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: o.raw || null, store, now: o.now || (clock += 1000), ip: '1.1.1.1' });
  const a = callOn(A), b = callOn(B);
  const host = { 'x-host-key': hostKey };
  await a('POST', `/${code}/open`, { headers: host, body: {} });
  await b('POST', `/${code}/open`, { headers: host, body: {} });
  const j = await a('POST', '/join', { body: { code, name: 'Ravi' } });
  await a('POST', `/${code}/admit`, { headers: host, body: { id: j.body.knockId, allow: true, role: 'operator' } });
  const jb = await b('POST', '/join', { body: { code, name: 'Ravi' } });
  await b('POST', `/${code}/admit`, { headers: host, body: { id: jb.body.knockId, allow: true, role: 'operator' } });
  return { a, b, A, B, code, host, files, liveCache, qa: { t: j.body.cohostToken }, qb: { t: jb.body.cohostToken }, store };
}
const collect = async (it) => { const parts = []; for await (const p of it) parts.push(p); return Buffer.concat(parts); };

test('upload: chunks posted to two instances sharing a bucket and a cache finish, and the Mac reads it from either', async () => {
  const c = await setup();
  const buf = PDF(C.CHUNK_BYTES * 2 + 1000);
  const st = await c.a('POST', `/${c.code}/upload`, { query: c.qa, body: { name: 'deck.pdf', size: buf.length, type: 'application/pdf' } });
  assert.strictEqual(st.status, 200);
  const id = st.body.uploadId;
  // chunk 0 and 2 on A, chunk 1 on B (a different instance knows nothing but the cache and the bucket)
  const post = (call, q, i) => call('POST', `/${c.code}/upload/${id}/chunk`, { query: { ...q, n: String(i) }, raw: buf.subarray(i * C.CHUNK_BYTES, (i + 1) * C.CHUNK_BYTES) });
  assert.strictEqual((await post(c.a, c.qa, 0)).status, 200);
  assert.strictEqual((await post(c.b, c.qb, 1)).status, 200);
  assert.strictEqual((await c.a('POST', `/${c.code}/upload/${id}/finish`, { query: c.qa, body: {} })).status, 409);   // chunk 2 missing
  assert.strictEqual((await post(c.a, c.qa, 2)).status, 200);
  const fin = await c.a('POST', `/${c.code}/upload/${id}/finish`, { query: c.qa, body: {} });
  assert.strictEqual(fin.status, 200);
  assert.ok([...c.files.objects.keys()].every((k) => k.startsWith('live/')));
  // the Mac asks the OTHER instance: the facts and bytes are shared
  const got = await c.b('GET', `/${c.code}/upload/${id}`, { headers: c.host });
  assert.strictEqual(got.status, 200);
  assert.ok((await collect(got.pipe.chunks)).equals(buf));
  assert.strictEqual(got.contentType, 'application/pdf');
  assert.strictEqual((await c.b('POST', `/${c.code}/upload/${id}/delete`, { headers: c.host })).status, 200);
  assert.strictEqual((await c.a('GET', `/${c.code}/upload/${id}`, { headers: c.host })).status, 404);
});

test('upload finish: the first chunk is sniffed, a lie is refused and its chunks are removed', async () => {
  const c = await setup();
  const lie = Buffer.alloc(500, 0x41);
  const st = await c.a('POST', `/${c.code}/upload`, { query: c.qa, body: { name: 'a.pdf', size: lie.length, type: 'application/pdf' } });
  await c.a('POST', `/${c.code}/upload/${st.body.uploadId}/chunk`, { query: { ...c.qa, n: '0' }, raw: lie });
  const fin = await c.a('POST', `/${c.code}/upload/${st.body.uploadId}/finish`, { query: c.qa, body: {} });
  assert.strictEqual(fin.status, 415);
  await new Promise((r) => setImmediate(r));
  assert.strictEqual(c.files.objects.size, 0);
});

test('the Mac GET streams: only one chunk is read at a time, and the file is never put together', async () => {
  const files = makeMemoryFiles();
  let reading = 0, maxAtOnce = 0, biggest = 0, gets = 0;
  const spy = { ...files, async get(k) { gets++; reading++; maxAtOnce = Math.max(maxAtOnce, reading); const v = await files.get(k); reading--; if (v) biggest = Math.max(biggest, v.length); return v; } };
  const c = await setup({ files: spy });
  const buf = PDF(C.CHUNK_BYTES * 4 + 5);
  const st = await c.a('POST', `/${c.code}/upload`, { query: c.qa, body: { name: 'd.pdf', size: buf.length, type: 'application/pdf' } });
  for (let i = 0; i < st.body.chunks; i++) await c.a('POST', `/${c.code}/upload/${st.body.uploadId}/chunk`, { query: { ...c.qa, n: String(i) }, raw: buf.subarray(i * C.CHUNK_BYTES, (i + 1) * C.CHUNK_BYTES) });
  await c.a('POST', `/${c.code}/upload/${st.body.uploadId}/finish`, { query: c.qa, body: {} });
  gets = 0;
  const got = await c.a('GET', `/${c.code}/upload/${st.body.uploadId}`, { headers: c.host });
  assert.strictEqual(gets, 0, 'nothing is read until the response is consumed');
  let seen = 0;
  for await (const part of got.pipe.chunks) { seen += part.length; assert.ok(part.length <= C.CHUNK_BYTES); assert.strictEqual(gets, Math.ceil(seen / C.CHUNK_BYTES), 'one chunk read per chunk written'); }
  assert.strictEqual(seen, buf.length);
  assert.strictEqual(maxAtOnce, 1);
  assert.ok(biggest <= C.CHUNK_BYTES);
});

test('preview: stored in the bucket, read from another instance, 304 on the number it already has', async () => {
  const c = await setup();
  const put = (call, raw, now) => call('POST', `/${c.code}/preview`, { headers: c.host, raw, now });
  assert.strictEqual((await put(c.a, JPEG(), 10000)).body.n, 1);
  assert.ok([...c.files.objects.keys()].some((k) => /^live\/[^/]+\/preview\.jpg$/.test(k)));
  // B never saw the picture: it reads the number from the cache and the bytes from the bucket
  const got = await c.b('GET', `/${c.code}/preview`, { query: c.qb, now: 20000 });
  assert.strictEqual(got.status, 200);
  assert.strictEqual(got.raw.length, 104);
  assert.strictEqual(got.headers.ETag, '"1"');
  const same = await c.b('GET', `/${c.code}/preview`, { query: c.qb, headers: { 'if-none-match': '"1"' }, now: 20500 });
  assert.strictEqual(same.status, 304);
  assert.strictEqual(same.raw.length, 0);
  // a new frame on B continues the numbering, and the old ETag no longer matches
  assert.strictEqual((await put(c.b, JPEG(200), 30000)).body.n, 2);
  const next = await c.a('GET', `/${c.code}/preview`, { query: c.qa, headers: { 'if-none-match': '"1"' }, now: 40000 });
  assert.strictEqual(next.status, 200);
  assert.strictEqual(next.headers['X-Preview-N'], '2');
  assert.strictEqual(next.raw.length, 204);
});

test('preview: a frame this instance received a second ago is served from memory, not from the bucket', async () => {
  const files = makeMemoryFiles();
  let gets = 0;
  const c = await setup({ files: { ...files, async get(k) { gets++; return files.get(k); } } });
  await c.a('POST', `/${c.code}/preview`, { headers: c.host, raw: JPEG(), now: 10000 });
  assert.strictEqual((await c.a('GET', `/${c.code}/preview`, { query: c.qa, now: 10900 })).status, 200);
  assert.strictEqual(gets, 0);
  assert.strictEqual((await c.a('GET', `/${c.code}/preview`, { query: c.qa, now: 12000 })).status, 200);
  assert.strictEqual(gets, 1);
});

test('thumbnails: written on one instance, read from the other, rev continues', async () => {
  const c = await setup();
  assert.strictEqual((await c.a('POST', `/${c.code}/thumb/slide-1`, { headers: c.host, raw: JPEG() })).body.rev, 1);
  const got = await c.b('GET', `/${c.code}/thumb/slide-1`, { query: c.qb });
  assert.strictEqual(got.status, 200);
  assert.strictEqual(got.headers['X-Thumb-Rev'], '1');
  assert.strictEqual((await c.b('POST', `/${c.code}/thumb/slide-1`, { headers: c.host, raw: JPEG() })).body.rev, 2);
  assert.strictEqual((await c.b('GET', `/${c.code}/thumb/none`, { query: c.qb })).status, 404);
});

test('live-files over a fake Stratus bucket: put, get, head, del, delPrefix; a missing key is null/false and never throws', async () => {
  const objs = new Map(); const calls = [];
  const nf = () => Object.assign(new Error('Object not found'), { statusCode: 404 });
  const bucket = {
    async putObject(k, body, o) { calls.push(['put', k, o]); objs.set(k, Buffer.from(body)); return true; },
    async getObject(k) { if (!objs.has(k)) throw nf(); return require('node:stream').Readable.from([objs.get(k)]); },
    async headObject(k) { return objs.has(k); },
    async deleteObject(k) { if (!objs.has(k)) throw nf(); objs.delete(k); return {}; },
    async deletePath(p) { for (const k of [...objs.keys()]) if (k.startsWith(p)) objs.delete(k); return {}; },
  };
  const names = [];
  const f = makeLiveFiles({ bucket: 'greenroom-live', sdkFor: () => ({ stratus: () => ({ bucket: (nm) => { names.push(nm); return bucket; } }) }) });
  await f.put('live/k/a', Buffer.from('hi'), { contentType: 'image/jpeg' });
  assert.deepStrictEqual(calls[0][2], { overwrite: true, contentType: 'image/jpeg' });
  assert.strictEqual((await f.get('live/k/a')).toString(), 'hi');
  assert.strictEqual(await f.head('live/k/a'), true);
  assert.strictEqual(await f.get('live/k/zz'), null);
  assert.strictEqual(await f.getStream('live/k/zz'), null);
  assert.strictEqual(await f.head('live/k/zz'), false);
  await f.del('live/k/zz');
  await f.put('live/k/b', Buffer.from('x'));
  await f.delPrefix('live/k/');
  assert.strictEqual(objs.size, 0);
  await assert.rejects(f.delPrefix('live/k'));
  assert.ok(names.every((x) => x === 'greenroom-live'));
  const boom = makeLiveFiles({ bucket: 'b', sdkFor: () => ({ stratus: () => ({ bucket: () => ({ getObject: async () => { throw Object.assign(new Error('boom'), { statusCode: 500 }); } }) }) }) });
  await assert.rejects(boom.get('k'));
  assert.throws(() => makeLiveFiles({ sdkFor: () => ({}) }));
});

test('the memory files have the same interface and delPrefix removes a room', async () => {
  const f = makeMemoryFiles();
  await f.put('live/s/up/1/0', Buffer.from('a')); await f.put('live/s/preview.jpg', Buffer.from('b')); await f.put('live/t/preview.jpg', Buffer.from('c'));
  assert.strictEqual(await f.head('live/s/up/1/0'), true);
  assert.strictEqual((await collect(await f.getStream('live/s/preview.jpg'))).toString(), 'b');
  await f.delPrefix('live/s/');
  assert.strictEqual(f.objects.size, 1);
});
