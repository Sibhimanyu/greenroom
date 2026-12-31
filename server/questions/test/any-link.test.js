'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { Readable } = require('node:stream');
const { makeAnyLink, LIMITS } = require('../appsail/any-link');
const { fakeLib } = require('./helpers-lib');

const ENV = { ANYONE_LINK: '1', WORKDRIVE_ENC_KEY: 'k'.repeat(64), ZOHO_CLIENT_SECRET: 's'.repeat(40) };

async function setup({ env = ENV, missing = [] } = {}) {
  const { lib, backend } = fakeLib({ missing });
  const row = await lib.insert('LibSession', { code: '', owner_id: 'u1', owner_name: 'Sam', owner_email: 'sam@example.com', title: 'Talk', started: 1, ended: 2, youtube_id: '', crew: '[]' });
  const pkg = await lib.insert('LibPackage', { session: row.id, owner_id: 'u1', title: 'Monday', state: 'ready', committed: 5, folder_id: 'folder1234', length_s: 90 });
  const video = { kind: 'export', file: { id: 'file1', path: 'shared edit/talk edited.mp4', size: 10 }, url: 'https://download.example/file1', authorization: 'Zoho-oauthtoken secret' };
  const world = { now: 1000000, video, me: { userId: 'u1', deviceId: 'mac' } };
  const links = makeAnyLink({
    libFor: () => lib, env, clock: () => world.now,
    auth: { userFor: async () => world.me },
    packages: {
      videoFor: async ({ source }) => (world.video && world.video.kind === source ? world.video : { error: { status: 404 } }),
      posterFor: async ({ videoId }) => (world.poster === videoId ? { type: 'image/jpeg', url: 'https://download.example/poster', authorization: 'secret' } : null),
    },
    fetch: async (url) => (url.endsWith('/poster') ? { ok: true, status: 200, arrayBuffer: async () => Uint8Array.from([1, 2, 3]).buffer } : { status: 206, headers: { get: () => 'bytes 0-9/10' }, body: Readable.from([Buffer.from('0123456789')]) }),
  });
  const owner = (body, method = 'POST') => links.owner({ method, req: { headers: {} }, sessionId: row.id, body });
  const view = (token, ip = '1.1.1.1') => links.view({ req: { headers: {} }, token, ip });
  return { lib, backend, row, pkg, links, world, owner, view };
}
const ticketOf = (url) => new URL(url, 'https://x').searchParams.get('t');

test('a link gives the name, the length and a stream of that one video, and nothing of WorkDrive', async () => {
  const s = await setup();
  const made = await s.owner({ on: true });
  assert.equal(made.status, 200);
  assert.equal(made.body.token.length, 43);
  assert.equal(s.backend.tables.LibAnyLink.length, 1);
  assert.ok(!JSON.stringify(s.backend.tables.LibAnyLink).includes(made.body.token), 'only a hash is kept');
  const seen = await s.view(made.body.token);
  assert.equal(seen.status, 200);
  assert.deepEqual(Object.keys(seen.body).sort(), ['expiresAt', 'lengthSeconds', 'name', 'url']);
  assert.equal(seen.body.name, 'Talk');
  await s.lib.update('LibSession', s.row.id, { title: 'Renamed' });
  assert.equal((await s.view(made.body.token)).body.name, 'Renamed', 'a rename reaches the page');
  assert.equal(seen.body.lengthSeconds, 90);
  assert.ok(!/download\.example|secret|file1/.test(JSON.stringify(seen.body)));
  const bytes = await s.links.video({ req: { headers: {} }, token: made.body.token, ticket: ticketOf(seen.body.url), range: 'bytes=0-', ip: '1.1.1.1' });
  assert.equal(bytes.status, 206);
  assert.match(bytes.headers['X-Robots-Tag'], /noindex/);
  bytes.done();
});

test('turned off, it is off at once, for a page already open too', async () => {
  const s = await setup();
  const { body } = await s.owner({ on: true });
  const seen = await s.view(body.token);
  assert.equal((await s.owner({ on: false })).status, 200);
  assert.equal((await s.view(body.token)).status, 404);
  const bytes = await s.links.video({ req: { headers: {} }, token: body.token, ticket: ticketOf(seen.body.url), range: 'bytes=0-', ip: '1.1.1.1' });
  assert.equal(bytes.status, 404);
});

test('a copy that is gone, made anew or in Recently deleted opens nothing', async () => {
  const s = await setup();
  const { body } = await s.owner({ on: true });
  await s.lib.update('LibSession', s.row.id, { trashed: s.world.now });
  assert.equal((await s.view(body.token)).status, 404);
  await s.lib.update('LibSession', s.row.id, { trashed: 0 });
  await s.lib.remove('LibPackage', s.pkg.id);
  await s.lib.insert('LibPackage', { session: s.row.id, owner_id: 'u1', title: 'Again', state: 'ready', committed: 9, folder_id: 'folder5678' });
  assert.equal((await s.view(body.token)).status, 404);
});

test('another recording in place of the one it was made for does not play', async () => {
  const s = await setup();
  s.world.video = { ...s.world.video, kind: 'recording', file: { id: 'a', path: 'talk.mp4', size: 10 } };
  const { body } = await s.owner({ on: true });
  assert.equal((await s.view(body.token)).status, 200);
  s.world.video = { ...s.world.video, file: { id: 'b', path: 'other.mp4', size: 10 } };
  s.world.now += 61000;   // which file plays is remembered for a minute
  assert.equal((await s.view(body.token)).status, 404);
  s.world.video = null;
  s.world.now += 61000;
  assert.equal((await s.view(body.token)).status, 404);
});

test('only the owner makes or ends a link', async () => {
  const s = await setup();
  s.world.me = { userId: 'u2', deviceId: 'mac' };
  assert.equal((await s.owner({ on: true })).status, 404);
  s.world.me = null;
  assert.equal((await s.owner({ on: true })).status, 401);
  s.world.me = { userId: 'u1' };
  assert.equal((await s.owner({ on: true })).status, 403, 'a signed-in browser from elsewhere');
});

test('a link of a session that is gone can still be turned off, and only by its owner', async () => {
  const s = await setup();
  await s.owner({ on: true });
  s.world.me = { userId: 'u2', deviceId: 'mac' };
  assert.equal((await s.owner({ on: false })).status, 404);
  assert.equal(s.backend.tables.LibAnyLink.length, 1);
  s.world.me = { userId: 'u1', deviceId: 'mac' };
  await s.lib.remove('LibSession', s.row.id);
  assert.equal((await s.owner({ on: false })).status, 200);
  assert.equal(s.backend.tables.LibAnyLink.length, 0);
});

test('the picture is the copy\u2019s own poster for that video, or none, and goes off with the link', async () => {
  const s = await setup();
  const { body } = await s.owner({ on: true });
  assert.equal((await s.view(body.token)).body.picture, undefined);
  s.world.poster = 'file1';
  const seen = (await s.view(body.token)).body;
  assert.ok(seen.picture && !/download\.example|secret/.test(seen.picture));
  const ask = () => s.links.picture({ req: { headers: {} }, token: body.token, ticket: ticketOf(seen.picture), ip: '1.1.1.1' });
  const got = await ask();
  assert.equal(got.status, 200);
  assert.equal(got.headers['Content-Type'], 'image/jpeg');
  await s.owner({ on: false });
  assert.equal((await ask()).status, 404);
});

test('views and wrong guesses are limited per address', async () => {
  const s = await setup();
  const { body } = await s.owner({ on: true });
  for (let i = 0; i < LIMITS.viewsPerHour; i++) assert.equal((await s.view(body.token)).status, 200);
  assert.equal((await s.view(body.token)).status, 429);
  assert.equal((await s.view(body.token, '2.2.2.2')).status, 200);
  for (let i = 0; i < LIMITS.missesPerHour; i++) await s.view('x'.repeat(43), '3.3.3.3');
  assert.equal((await s.view(body.token, '3.3.3.3')).status, 429);
  s.world.now += 3600001;
  assert.equal((await s.view(body.token)).status, 200);
});

test('without the table nothing is promised, and without the setting no route answers', async () => {
  const s = await setup({ missing: ['LibAnyLink'] });
  assert.equal((await s.owner({ on: true })).status, 503);
  const off = await setup({ env: { ...ENV, ANYONE_LINK: '' } });
  let status = 0;
  await off.links.route({ method: 'GET', headers: {} }, { writeHead: (c) => { status = c; }, end() {} }, new URL('https://x/api/anylink/v/' + 'a'.repeat(43)), {});
  assert.equal(status, 404);
});

// Night 3.
const http = require('node:http');

test('the address travels in a header; the video and picture addresses are tickets that run out', async () => {
  const s = await setup();
  s.world.poster = 'file1';
  const { body } = await s.owner({ on: true });
  const paths = [];
  const server = http.createServer((req, res) => { paths.push(req.url); s.links.route(req, res, new URL(req.url, 'http://x'), { readBody: async () => ({}), ip: '1' }); });
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  const at = 'http://127.0.0.1:' + server.address().port;
  const seen = await (await fetch(at + '/api/anylink/v', { headers: { 'X-Watch-Token': body.token } })).json();
  assert.ok(!seen.url.includes(body.token) && !seen.picture.includes(body.token));
  assert.equal((await fetch(at + seen.url, { headers: { Range: 'bytes=0-' } })).status, 206);
  assert.equal((await fetch(at + '/api/anylink/v/' + body.token)).status, 404, 'the old shape is gone');
  assert.ok(paths.slice(0, 2).every((p) => !p.includes(body.token)));
  s.world.now += 10 * 60 * 1000 + 1;
  assert.equal((await fetch(at + seen.url, { headers: { Range: 'bytes=0-' } })).status, 404);
  server.close(); server.closeAllConnections();
});

test('one link has its own limit, and the owner\u2019s storage is asked once a minute, however many watch', async () => {
  const s = await setup();
  let asked = 0;
  const video = s.world.video;
  Object.defineProperty(s.world, 'video', { get: () => { asked += 1; return video; } });
  const { body } = await s.owner({ on: true });
  asked = 0;
  let n = 0;
  while ((await s.view(body.token, 'ip' + n)).status === 200 && n < 500) n += 1;
  assert.equal(n, LIMITS.perLinkPerMinute);
  assert.ok(asked <= 3, 'one look at the storage, asked ' + asked);
});

test('one address cannot take every place a video can play in', async () => {
  const s = await setup();
  const { body } = await s.owner({ on: true });
  const t = ticketOf((await s.view(body.token)).body.url);
  const play = (ip) => s.links.video({ req: { headers: {} }, ticket: t, range: 'bytes=0-', ip });
  const held = [];
  for (let i = 0; i < 10; i++) held.push(await play('greedy'));
  assert.equal(held.filter((r) => r.status === 206).length, LIMITS.streamsPerAddress);
  const other = await play('someone');
  assert.equal(other.status, 206);
  other.done(); held.forEach((r) => r.done());
});

test('forgetting a session, and the cleanup, remove its link and no other', async () => {
  const s = await setup();
  await s.owner({ on: true });
  await s.links.forget(s.lib, s.row.id);
  assert.equal(s.backend.tables.LibAnyLink.length, 0);
  await s.owner({ on: true });
  assert.equal(await s.links.purge(s.lib), 0);
  await s.lib.update('LibSession', s.row.id, { trashed: s.world.now });
  assert.equal(await s.links.purge(s.lib), 1);
  assert.equal(s.backend.tables.LibAnyLink.length, 0);
});

// The watch page wears the Rooms look only for a recording made in Greenroom Rooms; every other link is answered as before.
test('a Rooms recording says so in its answer and its address; any other says nothing new', async () => {
  const s = await setup();
  const plain = await s.owner({ on: true });
  assert.equal(plain.body.page, '/watch/#' + plain.body.token);
  assert.deepEqual(Object.keys((await s.view(plain.body.token)).body), ['name', 'lengthSeconds', 'url', 'expiresAt']);
  s.world.video = null;
  s.world.now += 60 * 1000 + 1;
  assert.deepEqual((await s.view(plain.body.token)).body, { error: 'The video is not ready. Try again later.' });

  const r = await setup();
  await r.lib.update('LibSession', r.row.id, { room_rec: 1 });
  const made = await r.owner({ on: true });
  assert.equal(made.body.page, '/watch/?rooms#' + made.body.token);
  const seen = await r.view(made.body.token);
  assert.equal(seen.body.rooms, true);
  assert.deepEqual(Object.keys(seen.body), ['name', 'lengthSeconds', 'url', 'expiresAt', 'rooms']);
  r.world.video = null;
  r.world.now += 60 * 1000 + 1;
  assert.equal((await r.view(made.body.token)).body.rooms, true, 'still being made, in the Rooms look');
  for (let i = 0; i < LIMITS.perLinkPerMinute; i++) await r.view(made.body.token, 'ip' + i);
  assert.equal((await r.view(made.body.token, 'other')).body.rooms, true, 'too many tries at the link');
  await r.owner({ on: false });
  assert.deepEqual((await r.view(made.body.token, 'late')).body, { error: 'This link is off, or never was.' }, 'off says nothing of what it was');
});
