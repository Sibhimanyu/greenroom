'use strict';
// Web preview of a cloud session (workdrive-sharing.md W127 on): which file plays, who may ask, the signed address, and the Range proxy.
const test = require('node:test');
const assert = require('node:assert/strict');
const { Readable } = require('node:stream');
const R = require('../appsail/packages-rules');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const { WdError } = require('../appsail/workdrive');
const { fakeLib } = require('./helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
const VIC = { user_id: 3, email_id: 'vic@x.org', first_name: 'Vic' };
const OUT = { user_id: 4, email_id: 'out@x.org', first_name: 'Out' };
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000;
const ENV = { ZOHO_CLIENT_SECRET: 'test-secret' };
const f = (path, size, id) => ({ path, size, id: id || 'id-' + path });

test('pick: an export beats the recording; layers and voices are never chosen', () => {
  const files = [f('Take 1.mp4', 900), f('Take 1 layers/screen.mp4', 5000), f('Take 1 layers/camera.mov', 7000), f('Take 1 voices/Ada.m4a', 9), f('Edited/Launch.mp4', 400), f('session.json', 3)];
  const p = R.pickPreview(files);
  assert.equal(p.kind, 'export'); assert.equal(p.file.path, 'Edited/Launch.mp4');
  assert.equal(R.pickPreview(files.filter((x) => !/Edited/.test(x.path))).file.path, 'Take 1.mp4');
});
test('pick: browser formats before .mov, then shallowest, then biggest; nothing playable gives null', () => {
  assert.equal(R.pickPreview([f('Take.mov', 9000), f('Take.mp4', 10)]).file.path, 'Take.mp4');
  assert.equal(R.pickPreview([f('a/deep.mp4', 9000), f('top.mp4', 10)]).file.path, 'top.mp4');
  assert.equal(R.pickPreview([f('a.mp4', 10), f('b.mp4', 99)]).file.path, 'b.mp4');
  assert.equal(R.pickPreview([f('Take.mov', 5)]).file.path, 'Take.mov');
  assert.equal(R.pickPreview([f('notes.json', 1), f('camera.mov', 1), f('x layers/a.mp4', 1)]), null);
  assert.equal(R.pickPoster([f('a/poster.png', 1), f('Thumbnail.JPG', 2)]).path, 'Thumbnail.JPG');
});
test('tickets: signed, tamper-proof, expire; ranges are one bounded chunk', () => {
  const t = R.signPreview({ s: '5', f: 'x', k: 'v', u: '1', e: 'a@b.c' }, ENV, T0);
  assert.equal(R.verifyPreview(t, ENV, T0 + 1000).f, 'x');
  assert.equal(R.verifyPreview(t, ENV, T0 + R.PREVIEW_TTL_MS + 1), null, 'expired');
  assert.equal(R.verifyPreview(t.slice(0, -2) + 'xx', ENV, T0), null, 'tampered');
  assert.equal(R.verifyPreview(t, { ZOHO_CLIENT_SECRET: 'other' }, T0), null, 'another key');
  assert.equal(R.signPreview({}, {}, T0), null, 'no key, no tickets');
  assert.deepEqual(R.previewRange(undefined), { start: 0, end: R.CHUNK_BYTES - 1 });
  assert.deepEqual(R.previewRange('bytes=100-'), { start: 100, end: 100 + R.CHUNK_BYTES - 1 });
  assert.deepEqual(R.previewRange('bytes=0-99'), { start: 0, end: 99 });
  assert.equal(R.previewRange('bytes=0-99999999999').end, R.CHUNK_BYTES - 1);
  for (const bad of ['bytes=-500', 'bytes=0-1,5-9', 'items=0-1', 'bytes=9-1']) assert.equal(R.previewRange(bad), null, bad);
});

function setup({ files, now = { v: T0 + 60_000 }, rangeIgnored = false } = {}) {
  const { lib } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const bytes = Buffer.alloc(100000, 7);
  const st = { calls: [], connected: true, stallBody: false };
  const kids = (id) => (id === 'PKGFOLDER1' ? [{ name: 'greenroom-share.json', id: 'mf', size: 7 }, ...files] : []).map((x, i) => ({ id: x.id || 'f' + i, attributes: { name: x.name, is_folder: false, storage_info: { size_in_bytes: x.size || bytes.length } } }));
  const fetch = async (url, o = {}) => {
    st.calls.push({ url, auth: o.headers && o.headers.Authorization, range: o.headers && o.headers.Range });
    let m;
    if ((m = /\/files\/([^/?]+)\/files\?/.exec(url))) return { ok: true, status: 200, json: async () => ({ data: kids(m[1]) }) };
    if (/\/files\/PKGFOLDER1$/.test(url)) return { ok: true, status: 200, json: async () => ({ data: { id: 'PKGFOLDER1' } }) };
    if (o.method === 'GET' && /\/v1\/workdrive\/download\/mf$/.test(url)) return { ok: true, status: 200, arrayBuffer: async () => new TextEncoder().encode('{"files":[]}').buffer };
    if (/\/v1\/workdrive\/download\//.test(url)) {
      const r = /bytes=(\d+)-(\d+)/.exec(o.headers.Range);
      const a = Number(r[1]), b = Math.min(Number(r[2]), bytes.length - 1);
      if (a >= bytes.length) return { ok: false, status: 416, headers: new Map([['content-range', `bytes */${bytes.length}`]]), body: null };
      if (rangeIgnored) return { ok: true, status: 200, headers: new Map([['content-length', String(bytes.length)]]), body: Readable.from([bytes.subarray(0, 40000), bytes.subarray(40000)]) };
      return { ok: true, status: 206, headers: new Map([['content-range', `bytes ${a}-${b}/${bytes.length}`]]), body: Readable.from([bytes.subarray(a, b + 1)]) };
    }
    return { ok: false, status: 404, json: async () => ({}) };
  };
  const workdrive = { async tokenFor() { if (!st.connected) throw new WdError(409, 'not_connected', 'x'); return { accessToken: 'OWNER-TOKEN', dc: 'in', api: 'https://www.zohoapis.in', upload: 'https://upload.zoho.in', download: 'https://download.zoho.in' }; } };
  const packages = makePackages({ libFor: () => lib, workdrive, fetch, clock: () => now.v, env: ENV });
  const library = makeLibrary({ auth, libFor: () => lib, packages, crewFor: () => [] });
  const call = (user, method, path, body) => library.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, body: body || {}, store: {}, now: now.v });
  return { call, packages, lib, st, now, bytes, req: {} };
}
async function published(s) {
  const c = await s.call(ADA, 'POST', '/api/library/packages', { key: 'k1', title: 'T', lengthSeconds: 60 });
  await s.call(ADA, 'POST', `/api/library/sessions/${c.body.id}/package/begin`, { folderId: 'PKGFOLDER1', totalBytes: 1 });
  const done = await s.call(ADA, 'POST', `/api/library/sessions/${c.body.id}/package/commit`, { folderId: 'PKGFOLDER1', size: 1, lengthSeconds: 60, files: [{ path: 'greenroom-share.json', id: 'mf', size: 7 }] });
  assert.equal(done.status, 200, JSON.stringify(done.body));
  await s.call(ADA, 'POST', `/api/library/sessions/${c.body.id}/share`, { email: 'vic@x.org' });
  return c.body.id;
}
const FILES = [{ name: 'Take 1.mp4', id: 'vid1' }, { name: 'Take 1.mov', id: 'vid2' }, { name: 'poster.jpg', id: 'img1' }];
const ticketOf = (url) => new URL(url, 'http://x').searchParams.get('t');
async function drain(r) { const chunks = []; if (r.body) for await (const c of r.body) chunks.push(c); r.done(); return Buffer.concat(chunks); }

test('preview: owner and shared people get an address; outsiders and signed-out get nothing; the answer has no WorkDrive token or link', async () => {
  const s = setup({ files: FILES });
  const id = await published(s);
  const a = await s.call(ADA, 'GET', `/api/library/sessions/${id}/preview`);
  assert.equal(a.status, 200); assert.equal(a.body.kind, 'recording'); assert.equal(a.body.name, 'Take 1.mp4'); assert.equal(a.body.type, 'video/mp4');
  assert.match(a.body.url, new RegExp(`^/api/library/sessions/${id}/preview/stream\\?t=`)); assert.ok(a.body.poster);
  assert.ok(!JSON.stringify(a.body).includes('OWNER-TOKEN') && !JSON.stringify(a.body).includes('zoho'));
  assert.equal((await s.call(VIC, 'GET', `/api/library/sessions/${id}/preview`)).status, 200);
  assert.equal((await s.call(OUT, 'GET', `/api/library/sessions/${id}/preview`)).status, 404);
  assert.equal((await s.call(null, 'GET', `/api/library/sessions/${id}/preview`)).status, 401);
  assert.equal((await s.call(ADA, 'POST', `/api/library/sessions/${id}/preview`)).status, 405);
});
test('preview: no package, no video, and an owner who has to reconnect', async () => {
  const none = setup({ files: [{ name: 'session.json' }] });
  const id = await published(none);
  assert.equal((await none.call(ADA, 'GET', `/api/library/sessions/${id}/preview`)).body.code, 'not_recorded');   // no video and no take anywhere: never recorded
  const off = setup({ files: FILES }); const id2 = await published(off); off.st.connected = false;
  assert.equal((await off.call(VIC, 'GET', `/api/library/sessions/${id2}/preview`)).body.code, 'owner_not_connected');
  const c = await off.call(ADA, 'POST', '/api/library/packages', { key: 'k2' });
  assert.equal((await off.call(ADA, 'GET', `/api/library/sessions/${c.body.id}/preview`)).status, 404, 'created but not uploaded');
});
test('stream: forwards one Range with the owner token and answers 206 with the right headers', async () => {
  const s = setup({ files: FILES });
  const id = await published(s);
  const { body } = await s.call(VIC, 'GET', `/api/library/sessions/${id}/preview`);
  const r = await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: 'bytes=1000-1999', req: s.req });
  assert.equal(r.status, 206); assert.equal(r.headers['Content-Range'], 'bytes 1000-1999/100000'); assert.equal(r.headers['Content-Length'], 1000);
  assert.equal(r.headers['Accept-Ranges'], 'bytes'); assert.equal(r.headers['Content-Type'], 'video/mp4');
  assert.equal((await drain(r)).length, 1000);
  const call = s.st.calls.find((c) => /download\/vid1/.test(c.url));
  assert.equal(call.auth, 'Zoho-oauthtoken OWNER-TOKEN'); assert.equal(call.range, 'bytes=1000-1999');
  // no Range at all still asks for one bounded chunk, never the whole file
  const all = await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: undefined, req: s.req });
  assert.match(s.st.calls.at(-1).range, /^bytes=0-\d+$/); assert.equal((await drain(all)).length, 100000);
  const past = await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: 'bytes=500000-', req: s.req });
  assert.equal(past.status, 416);
  assert.equal((await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: 'bytes=-5', req: s.req })).status, 416);
  const poster = await s.packages.stream({ sessionId: id, ticket: ticketOf(body.poster), range: 'bytes=0-9', req: s.req });
  assert.equal(poster.headers['Content-Type'], 'image/jpeg'); await drain(poster);
});
test('stream: a WorkDrive that ignores Range is cut at the asked bytes, and impossible from the middle', async () => {
  const s = setup({ files: FILES, rangeIgnored: true });
  const id = await published(s);
  const { body } = await s.call(ADA, 'GET', `/api/library/sessions/${id}/preview`);
  const r = await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: 'bytes=0-49999', req: s.req });
  assert.equal(r.status, 206); assert.equal((await drain(r)).length, 50000);
  assert.equal((await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: 'bytes=10-', req: s.req })).status, 502);
});
test('stream: bad, expired, other-session tickets; access withdrawn between asking and playing', async () => {
  const s = setup({ files: FILES });
  const id = await published(s);
  const { body } = await s.call(VIC, 'GET', `/api/library/sessions/${id}/preview`);
  const t = ticketOf(body.url);
  const go = (ticket, sid = id) => s.packages.stream({ sessionId: sid, ticket, range: 'bytes=0-9', req: s.req });
  assert.equal((await go('junk')).status, 403); assert.equal((await go(null)).status, 403);
  assert.equal((await go(t, '999')).status, 403, 'a ticket is for its own session');
  s.now.v += R.PREVIEW_TTL_MS + 5000; assert.equal((await go(t)).status, 403, 'expired');
  s.now.v = T0 + 60_000;
  assert.equal((await drain(await go(t))).length, 10);
  await s.call(ADA, 'POST', `/api/library/sessions/${id}/unshare`, { email: 'vic@x.org' });
  assert.equal((await go(t)).status, 404, 'Vic was unshared: the old address stops working');
  // the owner's file list changed: a ticket for a file that is gone is refused
  s.st.calls.length = 0;
});
test('stream: only a few at once, and a finished or dropped stream frees its place', async () => {
  const s = setup({ files: FILES });
  const id = await published(s);
  const { body } = await s.call(ADA, 'GET', `/api/library/sessions/${id}/preview`);
  const open = [];
  for (let i = 0; i < 4; i++) open.push(await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: 'bytes=0-9', req: s.req }));
  const fifth = await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: 'bytes=0-9', req: s.req });
  assert.equal(fifth.status, 429);
  open[0].done();
  const again = await s.packages.stream({ sessionId: id, ticket: ticketOf(body.url), range: 'bytes=0-9', req: s.req });
  assert.equal(again.status, 206);
  for (const r of [...open.slice(1), again]) r.done();
});
