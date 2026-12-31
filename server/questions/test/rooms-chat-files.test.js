'use strict';
// Pictures and videos in a room's chat, between the Host, Moderators and Operators (appsail/chat-files.js, day-28-chat-media.md).
const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const { makeMemoryCache } = require('../appsail/live-cache');

const IDS = { 'ada@x.org': '1001', 'asha@x.org': '2001', 'bo@x.org': '2002', 'cy@x.org': '2003', 'di@x.org': '2004' };
for (let i = 0; i < 14; i++) IDS['p' + i + '@x.org'] = String(3000 + i);
const ROOM = 'opening-aaaaaaaa-0001';
const ROOM2 = 'opening-aaaaaaaa-0002';

// `servers` apps over one Data Store and one live cache, as AppSail instances are.
async function service(t, { servers = 1, holdMs = 30, stepMs = 10 } = {}) {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  let skew = 0;
  const clock = () => Date.now() + skew;
  const shared = makeMemoryCache({ clock });
  const libs = require('../appsail/libstore');
  const memory = libs.makeMemory();
  const libFor = () => libs.makeLib({ backend: store.lib, memory, strict: false, onNotReady: () => {} });
  const lookup = async (req) => { const e = req.headers['x-test-user']; return IDS[e] ? { user_id: IDS[e], email_id: e, first_name: e.split('@')[0] } : null; };
  const bases = [], apps = [];
  const files = require('../appsail/live-files').makeMemoryFiles();   // one store for every instance, as the bucket is
  for (let i = 0; i < servers; i++) {
    const h = {};
    const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req), clock, liveCache: shared });
    h.app = makeApp({ storeFor: () => store, libFor, liveCache: shared, files, auth, clock, instanceId: 'i' + i, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test' }, roomsOptions: { holdMs, stepMs } });
    const server = http.createServer((req, res) => h.app.handler(req, res));
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    t.after(() => { h.app.stop(); server.closeAllConnections(); server.close(); });
    bases.push('http://127.0.0.1:' + server.address().port);
    apps.push(h.app);
  }
  const call = async (method, p, { as = '', body, headers = {}, on = 0 } = {}) => {
    const res = await fetch(bases[on] + p, { method, headers: { 'content-type': 'application/json', ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, body: await res.json().catch(() => ({})) };
  };
  const ok = (r) => { assert.ok(r.status < 300, r.status + ' ' + JSON.stringify(r.body)); return r; };
  const later = (ms) => { skew += ms; };

  // A Mac signed in as `email` with a room open.
  const mac = async (email = 'ada@x.org', room = ROOM) => {
    const dc = ok(await call('POST', '/api/account/link', { body: { name: 'A Mac' } })).body.deviceCode;
    ok(await call('POST', `/api/account/link/${dc}/approve`, { as: email, body: {} }));
    const token = ok(await call('GET', `/api/account/link/${dc}`)).body.token;
    const headers = { authorization: 'Bearer ' + token, 'x-greenroom-version': '9.0.0' };
    let seq = 0, session = '';
    const m = { headers, room };
    m.here = (o = {}, on = 0) => call('POST', '/api/rooms/here', { on, headers, body: { room: m.room, seq: ++seq, name: 'Design weekly', since: 1000, recording: 'off', recordingMs: 0, people: 3, session, ...o } });
    m.close = () => call('POST', '/api/rooms/here', { headers, body: { room: m.room, closed: true } });
    m.helpers = (o = {}, on = 0) => call('POST', '/api/rooms/helpers', { on, headers, body: { room: m.room, ...o } });
    // What Control this room does: a questions session, its library row, the cohost room, then `session` in here.
    m.connect = async () => {
      const made = ok(await call('POST', '/api/questions/session', { body: { title: 'Design weekly', teamCode: true } })).body;
      const host = { ...headers, 'x-host-key': made.hostKey };
      const started = Date.now() - 60000;
      const id = String(ok(await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, title: 'Design weekly', started } })).body.id);
      // End session: the take is saved, and the service seeds who may open it from its own crew list.
      m.save = async () => ok(await call('POST', '/api/library/sessions', { headers: host, body: { code: made.code, title: 'Design weekly', started, ended: Date.now(), crew: [{ name: 'asha', role: 'operator' }] } }));
      m.id = id;
      m.code = made.teamCode; m.audience = made.code; m.host = host;
      ok(await call('POST', `/api/cohost/${m.code}/open`, { headers: host, body: {} }));
      session = id;
      ok(await m.here());
    };
    m.remove = (id, on = 0) => call('POST', `/api/cohost/${m.code}/remove`, { on, headers: m.host, body: { id } });
    m.crew = async (on = 0) => ok(await call('GET', `/api/cohost/${m.code}/cohosts`, { on, headers: m.host })).body.cohosts;
    m.admit = async (who, role = 'moderator', on = 0) => {
      const a = ok(await m.helpers()).body.asks.find((x) => x.email === who);
      assert.ok(a, who + ' is not at the door');
      return m.helpers({ answer: { person: a.person, ask: a.ask, role } }, on);
    };
    ok(await m.here());
    return m;
  };
  const codeFor = async (m, o) => ok(await m.helpers(o)).body.code;
  const look = (code, on = 0) => call('GET', `/api/rooms/helper/${code}`, { on });
  const post = (code, as, body = {}, on = 0) => call('POST', `/api/rooms/helper/${code}`, { as, body, on });
  const ask = (code, as = 'asha@x.org', extra = {}, on = 0) => post(code, as, { ask: true, ...extra }, on);
  const sit = (code, as = 'asha@x.org', on = 0) => post(code, as, { sit: true }, on);
  return { base: (i) => bases[i], call, ok, mac, codeFor, look, post, ask, sit, later, apps, shared, store, fake };
}
const crypto = require('node:crypto');
const F = require('../appsail/chat-files');
const C = require('../appsail/cohost-rules');

const jpeg = (size) => { const b = crypto.randomBytes(size); Buffer.from([0xff, 0xd8, 0xff, 0xe0]).copy(b); return b; };
const mp4 = (size) => { const b = crypto.randomBytes(size); Buffer.from('\0\0\0\x18ftypisom', 'latin1').copy(b); return b; };

// A room with a Mac that takes files, and three helpers: asha and bo on a page that does, cy on an older one.
async function room(t, options) {
  const s = await service(t, options);
  const m = await s.mac();
  const door = await s.codeFor(m);
  await m.connect();
  let rev = 0;
  const say = async (state) => s.ok(await s.call('POST', `/api/cohost/${m.code}/state`, { headers: m.host, body: { rev: ++rev, state: { room: true, files: true, ...state } } }));
  const seat = async (who, files = true, role = 'moderator') => {
    s.ok(await s.ask(door, who));
    s.ok(await m.admit(who, role));
    const k = s.ok(await s.sit(door, who)).body.seat;
    assert.ok(k, who + ' has no seat');
    s.ok(await s.call('GET', `/api/cohost/${m.code}/poll?t=${k.cohostToken}${files ? '&files=1' : ''}`));
    return { id: k.id, token: k.cohostToken };
  };
  await say({});
  const asha = await seat('asha@x.org'), bo = await seat('bo@x.org'), cy = await seat('cy@x.org', false);
  const url = (who, path, on = 0) => s.base(on) + `/api/cohost/${m.code}/file${path}` + (who === 'host' ? '' : (path.includes('?') ? '&' : '?') + 't=' + who.token);
  const send = async (who, method, path, { body, raw, on = 0 } = {}) => {
    const res = await fetch(url(who, path, on), { method, headers: { ...(who === 'host' ? m.host : {}), ...(body ? { 'content-type': 'application/json' } : {}) }, body: raw || (body ? JSON.stringify(body) : undefined) });
    const bytes = Buffer.from(await res.arrayBuffer());
    let json = {}; try { json = JSON.parse(bytes.toString()); } catch (_) {}
    return { status: res.status, body: json, bytes, headers: res.headers };
  };
  const start = (who, to, data, more = {}) => send(who, 'POST', '', { body: { cid: crypto.randomUUID(), to, name: 'holiday secret.jpg', type: 'image/jpeg', size: data.length, ...more } });
  const upload = async (who, to, data, more = {}, text = '') => {
    const made = s.ok(await start(who, to, data, more)).body;
    for (let n = 0; n < made.chunks; n++) s.ok(await send(who, 'POST', `/${made.fileId}/chunk?n=${n}`, { raw: data.subarray(n * made.chunkBytes, (n + 1) * made.chunkBytes), on: s.apps.length - 1 }));
    const done = s.ok(await send(who, 'POST', `/${made.fileId}/finish`, { body: { text } })).body;
    return { id: made.fileId, record: done.record };
  };
  const stored = () => [...s.apps[0].modules.liveFiles.objects.keys()].filter((k) => k.includes('/file/'));
  const records = async (who) => s.ok(await s.call('GET', `/api/cohost/${m.code}/records?after=0${who === 'host' ? '' : '&t=' + who.token}`, who === 'host' ? { headers: m.host } : {})).body.records.filter((r) => r.kind === 'message');
  const state = async (who, id) => (await send(who, 'GET', `/${id}/state`)).body.state;
  // Time passes while the Mac goes on saying the room is open.
  const later = async (ms) => { s.later(ms); s.ok(await m.here()); await say({}); };
  return { later, s, m, asha, bo, cy, send, start, upload, stored, records, state, say };
}
// Every row of every table, as one string.
const rows = (s) => JSON.stringify(s.fake.data, (_, v) => (v instanceof Map ? [...v] : v));

test('a private picture passes through: nothing of it is left once it is delivered, and no row ever held it or its name', async (t) => {
  const r = await room(t);
  const data = jpeg(C.CHUNK_BYTES + 100);
  const sent = await r.upload('host', r.asha.id, data);
  assert.deepStrictEqual(sent.record.file, { id: sent.id, kind: 'picture' });
  assert.strictEqual(r.stored().length, 2);
  assert.strictEqual(await r.state('host', sent.id), 'waiting');
  const lines = await r.records(r.asha);
  assert.deepStrictEqual(lines.map((l) => [l.to, l.text, l.file]), [[r.asha.id, '', { id: sent.id, kind: 'picture' }]]);
  for (const other of [r.bo, r.cy]) assert.strictEqual((await r.send(other, 'GET', `/${sent.id}`)).status, 404);
  const got = await r.send(r.asha, 'GET', `/${sent.id}`);
  assert.strictEqual(got.status, 200);
  assert.ok(got.bytes.equals(data));
  assert.strictEqual(got.headers.get('content-type'), 'image/jpeg');
  assert.strictEqual(got.headers.get('x-content-type-options'), 'nosniff');
  assert.match(got.headers.get('content-disposition'), /^attachment; filename\*=UTF-8''holiday%20secret\.jpg$/);
  assert.match(got.headers.get('cache-control'), /no-store/);
  // Somebody else's "got" deletes nothing.
  r.s.ok(await r.send(r.bo, 'POST', `/${sent.id}/got`, { body: {} }));
  assert.strictEqual(r.stored().length, 2);
  r.s.ok(await r.send(r.asha, 'POST', `/${sent.id}/got`, { body: {} }));
  assert.deepStrictEqual(r.stored(), []);
  assert.strictEqual(await r.state('host', sent.id), 'delivered');
  assert.strictEqual((await r.send(r.asha, 'GET', `/${sent.id}`)).status, 404);
  assert.ok(!rows(r.s).includes('holiday'), 'no row has the name');
});

test('a private reply\u2019s quote goes with the file and is not kept', async (t) => {
  const r = await room(t);
  const sent = await r.upload('host', r.asha.id, jpeg(300), { quote: { name: 'Asha', text: 'the whiteboard?' } });
  const got = await r.send(r.asha, 'GET', `/${sent.id}`);
  assert.deepStrictEqual(JSON.parse(decodeURIComponent(got.headers.get('x-file-quote'))), { name: 'Asha', text: 'the whiteboard?' });
  assert.ok(!rows(r.s).includes('whiteboard'));
  r.s.ok(await r.send(r.asha, 'POST', `/${sent.id}/got`, { body: {} }));
  assert.ok(!rows(r.s).includes('whiteboard') && !JSON.stringify(sent.record).includes('whiteboard'));
  assert.deepStrictEqual(r.stored(), []);
});

test('not fetched within two minutes: gone, and the sender is told it was not delivered', async (t) => {
  const r = await room(t);
  const sent = await r.upload(r.asha, 'host', jpeg(500), {}, 'look');
  const other = await r.upload(r.asha, r.bo.id, mp4(900), { type: 'video/mp4', name: 'clip.mp4' });
  await r.later(F.PRIVATE_MS - 5000);
  assert.strictEqual(await r.state(r.asha, sent.id), 'waiting');
  await r.later(6000);
  assert.strictEqual(await r.state(r.asha, sent.id), 'lost');
  assert.strictEqual((await r.send(r.bo, 'GET', `/${other.id}`)).status, 404);
  assert.deepStrictEqual(r.stored(), []);
  // The words stay, with no name of the file.
  assert.deepStrictEqual((await r.records('host')).map((l) => l.text), ['look', '']);
  assert.ok(!rows(r.s).includes('holiday') && !rows(r.s).includes('clip.mp4'));
});

test('an upload left half done does not stay, and one cancelled goes at once', async (t) => {
  const r = await room(t);
  const data = jpeg(C.CHUNK_BYTES * 2);
  const half = r.s.ok(await r.start(r.asha, r.bo.id, data)).body;
  r.s.ok(await r.send(r.asha, 'POST', `/${half.fileId}/chunk?n=0`, { raw: data.subarray(0, C.CHUNK_BYTES) }));
  assert.strictEqual((await r.send(r.bo, 'GET', `/${half.fileId}`)).status, 404, 'not before it is all there');
  await r.later(F.PRIVATE_MS + 1000);
  assert.strictEqual(await r.state(r.asha, half.fileId), 'lost');
  assert.deepStrictEqual(r.stored(), []);
  const next = r.s.ok(await r.start(r.asha, r.bo.id, data)).body;
  r.s.ok(await r.send(r.asha, 'POST', `/${next.fileId}/chunk?n=0`, { raw: data.subarray(0, C.CHUNK_BYTES) }));
  assert.strictEqual((await r.send(r.bo, 'POST', `/${next.fileId}/delete`, { body: {} })).status, 404, 'not theirs to take back');
  r.s.ok(await r.send(r.asha, 'POST', `/${next.fileId}/delete`, { body: {} }));
  assert.deepStrictEqual(r.stored(), []);
});

test('an Everyone file stays for those who come later, and goes when the room closes', async (t) => {
  const r = await room(t);
  const sent = await r.upload('host', 'all', jpeg(700));
  assert.strictEqual(sent.record, undefined, 'the Mac says it in the chat itself');
  const theirs = await r.upload(r.asha, 'all', jpeg(800));
  assert.strictEqual(theirs.record.to, 'all');
  assert.deepStrictEqual(await r.records(r.bo), [], 'a helper\u2019s Everyone file reaches the others through the chat');
  assert.strictEqual((await r.records('host')).length, 1);
  await r.later(F.PRIVATE_MS * 3);
  for (const who of [r.bo, r.cy, 'host']) {
    assert.strictEqual((await r.send(who, 'GET', `/${sent.id}`)).status, 200);
    r.s.ok(await r.send(who, 'POST', `/${sent.id}/got`, { body: {} }));
  }
  assert.strictEqual(r.stored().length, 2);
  r.s.ok(await r.s.call('POST', `/api/questions/session/${r.m.audience}/close`, { headers: r.m.host, body: {} }));
  for (let i = 0; i < 100 && r.stored().length; i++) await new Promise((ok) => setTimeout(ok, 10));
  assert.deepStrictEqual(r.stored(), []);
});

test('the Mac\u2019s snapshot names an Everyone file by its id and nothing else gets through', () => {
  const id = 'a'.repeat(32);
  const [line] = C.roomChat([{ id: '1', name: 'Maya', text: '', at: 1, file: { id, kind: 'picture', name: 'x.jpg', bytes: 10, w: 4, h: 3, path: '/Users/x' } }]);
  assert.deepStrictEqual(line.file, { id, kind: 'picture', name: 'x.jpg', bytes: 10, w: 4, h: 3, s: 0 });
  assert.strictEqual(C.roomChat([{ text: 'a', file: { id: '../x', kind: 'picture' } }])[0].file, undefined);
});

test('a presenter\u2019s team chat is private: the Host and every helper who can take it, and gone when all have it', async (t) => {
  const r = await room(t);
  const sent = await r.upload(r.asha, 'host', jpeg(600), { presenter: 'p1' });
  assert.deepStrictEqual(sent.record.file, { id: sent.id, kind: 'picture', presenter: 'p1' });
  assert.strictEqual((await r.send(r.cy, 'GET', `/${sent.id}`)).status, 404, 'an older page');
  r.s.ok(await r.send('host', 'POST', `/${sent.id}/got`, { body: {} }));
  assert.strictEqual(r.stored().length, 1);
  assert.strictEqual((await r.send(r.bo, 'GET', `/${sent.id}`)).status, 200);
  r.s.ok(await r.send(r.bo, 'POST', `/${sent.id}/got`, { body: {} }));
  assert.deepStrictEqual(r.stored(), []);
  const passed = await r.upload('host', [r.asha.id, r.cy.id], jpeg(600), { presenter: 'p1' });
  assert.strictEqual(passed.record, undefined);
  r.s.ok(await r.send(r.asha, 'POST', `/${passed.id}/got`, { body: {} }));
  assert.deepStrictEqual(r.stored(), []);
});

test('only what can be received now is offered, and only true pictures and videos are taken', async (t) => {
  const r = await room(t);
  const data = jpeg(600);
  assert.strictEqual((await r.start('host', r.cy.id, data)).status, 409, 'an older page');
  assert.strictEqual((await r.start(r.asha, r.cy.id, data)).status, 409);
  assert.strictEqual((await r.start(r.asha, 'deadbeefdeadbeef', data)).status, 409, 'somebody who is not here');
  assert.strictEqual((await r.start(r.asha, r.asha.id, data)).status, 400);
  assert.strictEqual((await r.start('host', r.asha.id, data, { type: 'image/svg+xml' })).status, 415);
  assert.strictEqual((await r.start('host', r.asha.id, data, { size: F.PICTURE_BYTES + 1 })).status, 413);
  assert.strictEqual((await r.start('host', r.asha.id, data, { type: 'video/mp4', size: F.VIDEO_BYTES + 1 })).status, 413);
  assert.strictEqual((await r.send({ token: 'x' }, 'POST', '', { body: {} })).status, 403);
  // The words for it are not believed.
  const html = Buffer.from('<html><script>alert(1)</script></html>');
  const lie = r.s.ok(await r.start(r.asha, r.bo.id, html)).body;
  r.s.ok(await r.send(r.asha, 'POST', `/${lie.fileId}/chunk?n=0`, { raw: html }));
  assert.strictEqual((await r.send(r.asha, 'POST', `/${lie.fileId}/finish`, { body: {} })).status, 415);
  assert.deepStrictEqual(r.stored(), []);
  // An older Mac says nothing about files: nothing can be handed to it.
  await r.say({ files: false });
  for (const to of ['host', 'all']) assert.strictEqual((await r.start(r.asha, to, data)).status, 409, to);
});

test('twenty a minute, and 300 MB waiting in a room', async (t) => {
  const r = await room(t);
  const big = { type: 'video/mp4', size: F.VIDEO_BYTES };
  for (let i = 0; i < 6; i++) r.s.ok(await r.start(r.asha, r.bo.id, Buffer.alloc(1), big));
  assert.strictEqual((await r.start(r.bo, r.asha.id, Buffer.alloc(1), big)).status, 413);
  await r.later(F.PRIVATE_MS + 1000);
  r.s.ok(await r.send(r.asha, 'GET', '/' + 'a'.repeat(32) + '/state'));
  await r.later(20000);
  for (let i = 0; i < F.PER_MINUTE; i++) {
    const made = await r.start(r.cy, 'host', Buffer.alloc(10));
    assert.strictEqual(made.status, 200);
  }
  assert.strictEqual((await r.start(r.cy, 'host', Buffer.alloc(10))).status, 429);
});

test('two instances: any one of them serves it, and it is gone from both', async (t) => {
  const r = await room(t, { servers: 2 });
  const data = jpeg(C.CHUNK_BYTES * 2 + 7);
  const sent = await r.upload(r.asha, r.bo.id, data);   // the pieces go to the second instance, the rest to the first
  const got = await r.send(r.bo, 'GET', `/${sent.id}`, { on: 1 });
  assert.ok(got.bytes.equals(data));
  r.s.ok(await r.send(r.bo, 'POST', `/${sent.id}/got`, { body: {}, on: 1 }));
  assert.strictEqual(await r.state(r.asha, sent.id), 'delivered');
  assert.deepStrictEqual(r.stored(), []);
});

test('the file types', () => {
  assert.strictEqual(F.sniffMedia(jpeg(20)).type, 'image/jpeg');
  assert.strictEqual(F.sniffMedia(mp4(20)).type, 'video/mp4');
  assert.strictEqual(F.sniffMedia(Buffer.from('\0\0\0\x18ftypheic0000', 'latin1')), null, 'HEIC is sent on as JPEG');
  assert.strictEqual(F.sniffMedia(Buffer.from('<svg xmlns="x"></svg>')), null);
});

// ---------- the control page (site/rooms/chat-media.js, rules.js)
const M = require('../../short-link/site/rooms/chat-media.js');
const R = require('../../short-link/site/rooms/rules.js');

test('the page offers a picture only where it can arrive now', () => {
  const m = { live: true, state: { files: true, chat: [], presenters: [{ id: 'p1', files: true }, { id: 'p2' }] }, cohosts: [{ id: 'c1', files: true }, { id: 'c2' }] };
  assert.deepStrictEqual(['', 'host', 'c1', 'c2', 'gone'].map((t) => M.canSend(m, t)), [true, true, true, false, false]);
  assert.deepStrictEqual([M.canSend(m, 'p1', true), M.canSend(m, 'p2', true)], [true, false]);
  assert.deepStrictEqual(['', 'host', 'c1'].map((t) => M.canSend({ ...m, state: { chat: [] } }, t)), [false, false, true], 'an older Mac');
  assert.strictEqual(M.canSend({ ...m, live: false }, 'c1'), false);
});

test('the page says a file is too large before it is sent', () => {
  assert.strictEqual(M.refusal('image/png', M.PICTURE), '');
  assert.match(M.refusal('image/png', M.PICTURE + 1), /20 MB/);
  assert.match(M.refusal('video/mp4', M.VIDEO + 1), /50 MB/);
  assert.match(M.refusal('image/svg+xml', 10), /Only pictures and videos/);
  assert.strictEqual(M.said('Maya', 'picture'), 'Maya sent a picture');
});

test('the records the Mac reads are not private lines on a page, and a line keeps its file', () => {
  const rec = (id, to, file) => ({ kind: 'message', id, from: { id: 'me', name: 'Me' }, to, text: '', at: 1, file });
  let messages = {};
  for (const r of [rec('1', 'all', { id: 'f1', kind: 'picture' }), rec('2', 'host', { id: 'f2', kind: 'picture', presenter: 'p' }), rec('3', 'c1', { id: 'f3', kind: 'video' })]) messages = R.message(messages, r, 'me');
  assert.deepStrictEqual(Object.keys(messages), ['3']);
  assert.deepStrictEqual(R.talks(messages, 'me', {})[0].lines[0].file, { id: 'f3', kind: 'video' });
  assert.strictEqual(R.presenterLines({ id: 'p', lines: [{ id: '1', by: 'x', text: '', file: { id: 'f4' } }] }, 'me')[0].file.id, 'f4');
});

test('the page keeps a file in memory only, and gives up its address', () => {
  const code = require('node:fs').readFileSync(require.resolve('../../short-link/site/rooms/chat-media.js'), 'utf8');
  assert.ok(!/localStorage|sessionStorage|indexedDB|caches\./.test(code));
  assert.ok(code.includes('URL.revokeObjectURL'));
});

test('the helper pages blank where a video was taken before it is sent', () => {
  const fs = require('node:fs'), path = require('node:path'), site = path.join(__dirname, '../../short-link/site/rooms');
  assert.match(fs.readFileSync(path.join(site, 'chat-media.js'), 'utf8'), /GreenroomVideoPlace\.blank\(bytes\)/);
  for (const page of ['control/index.html', 'helper/index.html']) {
    const html = fs.readFileSync(path.join(site, page), 'utf8');
    assert.ok(html.indexOf('/shared/video-place.js') > 0 && html.indexOf('/shared/video-place.js') < html.indexOf('/rooms/chat-media.js'), page);
  }
});

test('the helper pages may play a video held in memory; the everyday pages are as before', () => {
  const S = require('../appsail/static-rules');
  assert.match(S.extraHeaders('rooms/helper/index.html')['Content-Security-Policy'], /media-src 'self' blob:/);
  assert.doesNotMatch(S.extraHeaders('app/index.html')['Content-Security-Policy'], /media-src 'self' blob:/);
});
