'use strict';
const test = require('node:test');
const assert = require('node:assert');
const G = require('../appsail/guest-rules');

function fakeStore() {
  const rooms = {};
  return { rooms, async createGuestRoom(r) { rooms[r.room_id] = { ...r }; }, async getGuestRoom(id) { const r = rooms[id]; return r ? { host_key_hash: r.host_key_hash, used_ms: r.used_ms, retired: !!r.retired } : null; }, async touchGuestRoom(id, now) { rooms[id].used_ms = now; }, async retireGuestRoom(id) { rooms[id].retired = true; } };
}

// Every request goes through the real app over HTTP on this Mac, with all its checks: only the table, the Mac's sign-in
// and the clock are stood in for. The client's address is the header the platform sets.
const { makeApp } = require('../appsail/server-app');
const VERSION = /^ *MARKETING_VERSION: *"(.+)"/m.exec(require('node:fs').readFileSync(require('node:path').join(__dirname, '../../../project.yml'), 'utf8'))[1];
const servers = [];
test.after(() => { for (const { server, app } of servers) { server.close(); server.closeAllConnections(); app.stop(); } });

async function setup() {
  const store = fakeStore();
  let now = 1000;
  let signIn = null;
  const app = makeApp({ storeFor: () => store, env: { GUEST_ROOMS: '1' }, clock: () => now, libFor: () => ({ select: async () => [] }),
    auth: { userFor: async () => signIn(), handle: async () => null } });
  const server = require('node:http').createServer(app.handler);
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  servers.push({ server, app });
  const guests = app.modules.guests;
  // Tests write /<id>/leaf; on the wire the room is a header and the path says only "desk". The maker is a signed-in Mac.
  const call = async (method, path, { body, key, ticket, query, ip, user = async () => ({ userId: 'u1', deviceId: 'mac' }) } = {}) => {
    const m = /^\/([a-f0-9]{32})(\/.*)?$/.exec(path);
    signIn = user;
    const search = query ? '?' + new URLSearchParams(query) : '';
    const got = await fetch(`http://127.0.0.1:${server.address().port}/api/guests${m ? '/desk' + (m[2] || '') : path}${search}`, {
      method, body: method === 'POST' ? JSON.stringify(body || {}) : undefined,
      headers: { ...(m ? { 'x-room': m[1] } : {}), ...(key ? { 'x-host-key': key, 'x-greenroom-version': VERSION } : {}), ...(ticket ? { 'x-guest-ticket': ticket } : {}), ...(ip ? { 'x-forwarded-for': ip } : {}) },
    });
    return { status: got.status, body: await got.json() };
  };
  const made = (await call('POST', '/room')).body;
  const id = made.id, key = made.hostKey;
  const open = (extra = {}) => call('POST', `/${id}/open`, { key, body: { title: 'Hall', ...extra } });
  const probe = async () => (await call('POST', `/${id}/probe`)).body.ticket;
  return { store, guests, call, id, key, open, probe, tick: (ms) => { now += ms; } };
}

test('an address is long, stored without its key, and says nothing while closed', async () => {
  const s = await setup();
  assert.match(s.id, G.ROOM_ID);
  assert.ok(!JSON.stringify(s.store.rooms).includes(s.key));
  assert.deepStrictEqual((await s.call('GET', '/' + s.id)).body, { open: false });
  assert.strictEqual((await s.call('POST', `/${s.id}/probe`)).status, 404);
  assert.strictEqual((await s.call('GET', '/' + 'a'.repeat(32))).status, 404);
});

test('only the host key opens, admits and reads what pages send', async () => {
  const s = await setup();
  const wrong = 'b'.repeat(64);
  assert.strictEqual((await s.call('POST', `/${s.id}/open`, { key: wrong })).status, 403);
  await s.open();
  const ticket = await s.probe();
  assert.strictEqual((await s.call('POST', `/${s.id}/admit`, { key: wrong, body: { ticket, allow: true } })).status, 403);
  assert.strictEqual((await s.call('GET', `/${s.id}/signals`, { ticket: 'c'.repeat(32) })).status, 403);
});

test('probe, knock, admit and signals go each way', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  await s.call('POST', `/${s.id}/signal`, { ticket, body: { type: 'offer', data: { sdp: 'x' } } });
  let mail = (await s.call('GET', `/${s.id}/signals`, { key: s.key })).body.signals;
  assert.deepStrictEqual([mail[0].type, mail[0].from, mail[0].data.sdp], ['offer', ticket, 'x']);
  await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: ticket, type: 'answer', data: { sdp: 'y' } } });
  await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: '  Asha\u202e  R ' } });
  mail = (await s.call('GET', `/${s.id}/signals`, { key: s.key, query: { after: mail[0].seq } })).body.signals;
  assert.deepStrictEqual(mail.map((m) => [m.type, m.data && m.data.name]), [['knock', 'Asha R']]);
  await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket, allow: true } });
  const mine = (await s.call('GET', `/${s.id}/signals`, { ticket })).body.signals;
  assert.deepStrictEqual(mine.map((m) => m.type), ['answer', 'allowed']);
});

test('a page cannot send what only the host may, or too much', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  assert.strictEqual((await s.call('POST', `/${s.id}/signal`, { ticket, body: { type: 'allowed' } })).status, 400);
  assert.strictEqual((await s.call('POST', `/${s.id}/signal`, { ticket, body: { type: 'offer', data: { sdp: 'x'.repeat(40000) } } })).status, 400);
  for (let i = 1; i < G.MAX_TICKETS; i++) await s.probe();
  assert.strictEqual((await s.call('POST', `/${s.id}/probe`)).status, 429);
});

test('the meeting address is only for a ticket in an open room, and only the meeting service', async () => {
  const s = await setup();
  await s.open({ meetingURL: 'https://evil.example/j/1' });
  const ticket = await s.probe();
  assert.strictEqual((await s.call('GET', `/${s.id}/meeting`, { ticket })).status, 404);
  await s.open({ meetingURL: 'https://us05web.zoom.us/j/1?pwd=p' });
  assert.strictEqual((await s.call('GET', `/${s.id}/meeting`)).status, 403);
  assert.strictEqual((await s.call('GET', `/${s.id}/meeting`, { ticket })).status, 404, 'a ticket alone is not being let in');
  await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket, allow: true } });
  assert.match((await s.call('GET', `/${s.id}/meeting`, { ticket })).body.url, /^https:\/\/us05web\.zoom\.us\//);
  s.tick(G.OPEN_MS + 1);
  assert.strictEqual((await s.call('GET', `/${s.id}/meeting`, { ticket })).status, 404);
  assert.deepStrictEqual((await s.call('GET', '/' + s.id)).body, { open: false });
});

test('closing puts pages out, and a new link stops the old one for good', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  await s.call('POST', `/${s.id}/close`, { key: s.key });
  assert.strictEqual((await s.call('GET', `/${s.id}/signals`, { ticket })).body.signals.at(-1).type, 'bye');
  await s.call('POST', `/${s.id}/retire`, { key: s.key });
  assert.strictEqual((await s.call('GET', '/' + s.id)).status, 404);
});

test('a page that stops asking is taken off and the Mac told', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  s.tick(G.TICKET_IDLE_MS + 1);
  const mail = (await s.call('GET', `/${s.id}/signals`, { key: s.key })).body.signals;
  assert.deepStrictEqual([mail.at(-1).type, mail.at(-1).from], ['bye', ticket]);
});

test('guesses and floods are limited by address', async () => {
  const s = await setup();
  let last;
  for (let i = 0; i < 2000; i++) { last = await s.call('GET', '/' + s.id); if (last.status === 429) break; }
  assert.strictEqual(last.status, 429);
});

// Night 1, item 3: the sum. Eight guests and the Mac on one network address, the busiest minute there is.
test('eight guests and the Mac from one address are never told to slow down', async () => {
  const s = await setup();
  const seen = new Set();
  const ok = async (p) => { const got = await p; seen.add(got.status); return got; };
  const offer = { type: 'offer', data: { sdp: 'x'.repeat(8000) } };
  const ice = { type: 'ice', data: { candidate: 'c'.repeat(200) } };
  await ok(s.open());
  const tickets = [];
  for (let i = 0; i < 8; i++) {
    await ok(s.call('GET', '/' + s.id));
    const ticket = (await ok(s.call('POST', `/${s.id}/probe`))).body.ticket;
    tickets.push(ticket);
    await ok(s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'G' + i } }));
    for (const body of [offer, offer]) await ok(s.call('POST', `/${s.id}/signal`, { ticket, body }));
    for (let c = 0; c < 12; c++) await ok(s.call('POST', `/${s.id}/signal`, { ticket, body: ice }));
  }
  let after = 0;
  for (let second = 0; second < 60; second++) {
    if (second % 20 === 0) await ok(s.open());
    const mail = (await ok(s.call('GET', `/${s.id}/signals`, { key: s.key, query: { after } }))).body.signals;
    if (mail.length) after = mail.at(-1).seq;
    for (const ticket of tickets) await ok(s.call('GET', `/${s.id}/signals`, { ticket }));
    s.tick(1000);
  }
  for (const ticket of tickets) {
    await ok(s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket, allow: true } }));
    for (let c = 0; c < 14; c++) await ok(s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: ticket, ...ice } }));
  }
  assert.deepStrictEqual([...seen].sort(), [200, 201]);
});

// Item 4.
test('mail has a ceiling, goes once read, and only an offer or answer may be large', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  const send = (type, size) => s.call('POST', `/${s.id}/signal`, { ticket, body: { type, data: { sdp: 'x'.repeat(size) } } });
  assert.strictEqual((await send('ice', 5000)).status, 400);
  assert.strictEqual((await send('offer', 30000)).status, 200);
  let status = 200;
  for (let i = 0; i < 20 && status === 200; i++) status = (await send('offer', 30000)).status;
  assert.strictEqual(status, 429, 'a full box says try again');
  assert.ok(s.guests.bytes() <= G.HOST_BOX_BYTES + 200);
  const mail = (await s.call('GET', `/${s.id}/signals`, { key: s.key })).body.signals;
  await s.call('GET', `/${s.id}/signals`, { key: s.key, query: { after: mail.at(-1).seq } });
  assert.strictEqual(s.guests.bytes(), 0);
});

test('one address makes only so many rooms', async () => {
  const s = await setup();
  let status = 201, n = 0;
  while (status === 201 && n < 100) { status = (await s.call('POST', '/room')).status; n += 1; }
  assert.strictEqual(status, 429);
  assert.strictEqual(n, G.ROOMS_PER_ADDRESS_HOUR);
});

test('a row unused for a year answers like none; the table is read once; a retired row is forgotten', async () => {
  const s = await setup();
  let reads = 0;
  const get = s.store.getGuestRoom;
  s.store.getGuestRoom = async (id) => { reads += 1; return get(id); };
  await s.open();
  await s.call('GET', '/' + s.id);
  await s.call('GET', '/' + s.id);
  assert.strictEqual(reads, 1);
  await s.call('POST', `/${s.id}/retire`, { key: s.key });
  assert.strictEqual((await s.call('GET', '/' + s.id)).status, 404);
  const old = await setup();
  old.tick(G.UNUSED_MS + 1);
  assert.strictEqual((await old.call('GET', '/' + old.id)).status, 404);
});

// Items 7 and 8.
test('a full room sends the page to the call, and a page with no connection can still knock', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'Asha', away: true } });
  const mail = (await s.call('GET', `/${s.id}/signals`, { key: s.key })).body.signals;
  assert.strictEqual(mail[0].data.away, true);
  await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket, allow: false, reason: 'full' } });
  assert.strictEqual((await s.call('GET', `/${s.id}/signals`, { ticket })).body.signals.at(-1).type, 'full');
});

// Item 10.
test('a new link shuts out the old one, and only the old one', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  await s.call('POST', `/${s.id}/retire`, { key: s.key });
  assert.strictEqual((await s.call('GET', '/' + s.id)).status, 404);
  assert.strictEqual((await s.call('POST', `/${s.id}/probe`)).status, 404);
  assert.strictEqual((await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'A' } })).status, 404);
  assert.strictEqual((await s.call('POST', `/${s.id}/open`, { key: s.key })).status, 404, 'its own Mac cannot reopen it');
  const fresh = (await s.call('POST', '/room')).body;
  assert.notStrictEqual(fresh.id, s.id);
  assert.strictEqual((await s.call('POST', `/${fresh.id}/open`, { key: fresh.hostKey })).status, 200);
});

// Everyone in one place.
test('a page learns that a call is on, and is told to move or that it could not start', async () => {
  const s = await setup();
  await s.open();
  assert.strictEqual((await s.call('GET', '/' + s.id)).body.call, false);
  const ticket = await s.probe();
  await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: ticket, type: 'nocall' } });
  await s.open({ meetingURL: 'https://us05web.zoom.us/j/1?pwd=p' });
  assert.strictEqual((await s.call('GET', '/' + s.id)).body.call, true);
  await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: ticket, type: 'move', data: { url: 'https://us05web.zoom.us/j/1' } } });
  const mine = (await s.call('GET', `/${s.id}/signals`, { ticket })).body.signals;
  assert.deepStrictEqual(mine.map((m) => m.type), ['nocall', 'move']);
  assert.strictEqual((await s.call('POST', `/${s.id}/signal`, { ticket, body: { type: 'move' } })).status, 400, 'only the host moves');
});

// Night 3.
const mailOf = async (s, who) => (await s.call('GET', `/${s.id}/signals`, who)).body.signals;

test('only a signed-in Mac makes a room', async () => {
  const s = await setup();
  for (const user of [async () => null, async () => ({ userId: 'u1' })]) assert.strictEqual((await s.call('POST', '/room', { user })).status, 401);
  assert.strictEqual((await s.call('POST', '/room', { user: async () => { throw new Error('down'); } })).status, 503);
});

test('a bye carries nothing and counts against the limits like any other signal', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  await s.call('POST', `/${s.id}/signal`, { ticket, body: { type: 'bye', data: { junk: 'x'.repeat(40000) } } });
  assert.ok(s.guests.bytes() <= G.MAIL_ITEM_BYTES, 'nothing of what came with it is held');
  assert.strictEqual((await mailOf(s, { key: s.key }))[0].data, null);
  const other = await s.probe();
  for (let i = 0; i < 20; i++) await s.call('POST', `/${s.id}/signal`, { ticket: other, body: { type: 'offer', data: { sdp: 'x'.repeat(30000) } } });
  const held = s.guests.bytes();
  let last = 200;
  for (let i = 0; i < 40 && last === 200; i++) last = (await s.call('POST', `/${s.id}/signal`, { ticket: other, body: { type: 'ice', data: { candidate: 'c'.repeat(1000) } } })).status;
  assert.strictEqual(last, 429);
  assert.ok(s.guests.bytes() <= G.HOST_BOX_BYTES + G.MAIL_ITEM_BYTES && s.guests.bytes() >= held);
});

test('a signal keeps only its named text fields, each with a length', () => {
  assert.deepStrictEqual(G.signalData({ sdp: 'v=0', more: 'x' }, 'offer'), { sdp: 'v=0' });
  assert.deepStrictEqual(G.signalData({ candidate: 'c', sdpMid: '0', sdpMLineIndex: 0, usernameFragment: null, deep: { a: 1 } }, 'ice'), { candidate: 'c', sdpMid: '0', sdpMLineIndex: 0 });
  for (const bad of [{ candidate: 'c'.repeat(2000) }, { candidate: 'c', sdpMid: 'm'.repeat(40) }, { candidate: 'c', sdpMLineIndex: 'x' }, { candidate: {} }]) assert.strictEqual(G.signalData(bad, 'ice'), undefined);
  assert.strictEqual(G.signalData({ sdp: ['x'] }, 'answer'), undefined);
  for (const type of ['bye', 'allowed', 'declined', 'nocall']) assert.strictEqual(G.signalData({ a: 'x'.repeat(9999) }, type), null);
  assert.strictEqual(G.signalData({ url: 'https://evil.example/j' }, 'move'), undefined);
  assert.deepStrictEqual(G.signalData({ url: 'https://zoom.us/j/1', x: 1 }, 'move'), { url: 'https://zoom.us/j/1' });
});

// The count is of bytes of heap: a child process fills boxes and reads what V8 really holds.
test('what is counted covers what the heap holds', () => {
  const script = `
    const G = require(${JSON.stringify(require.resolve('../appsail/guest-rules'))});
    const measure = (make) => {
      const box = []; global.gc(); const before = process.memoryUsage().heapUsed;
      let counted = 0;
      for (let i = 0; i < 4000; i++) { const json = make(i); const size = G.heapSize(json); counted += size; box.push({ seq: i + 1700000000000, from: 'host', type: 'ice', json, size }); }
      global.gc(); const held = process.memoryUsage().heapUsed - before;
      return { held, counted, n: box.length };
    };
    console.log(JSON.stringify([
      measure(() => ''),
      measure((i) => JSON.stringify({ candidate: 'c'.repeat(200) + i })),
      measure((i) => JSON.stringify({ sdp: 'x'.repeat(4000) + i })),
      measure((i) => JSON.stringify({ name: '\\u0905'.repeat(40) + i })),
    ]));`;
  const got = require('node:child_process').execFileSync(process.execPath, ['--expose-gc', '-e', script], { encoding: 'utf8' });
  for (const m of JSON.parse(got)) assert.ok(m.held <= m.counted * 1.1, `held ${m.held}, counted ${m.counted}`);
});

test('the address of the call is only for someone the host let in or moved', async () => {
  const s = await setup();
  await s.open({ meetingURL: 'https://zoom.us/j/1' });
  const [asked, moved, full] = [await s.probe(), await s.probe(), await s.probe()];
  const address = async (ticket) => (await s.call('GET', `/${s.id}/meeting`, { ticket })).status;
  await s.call('POST', `/${s.id}/knock`, { ticket: asked, body: { name: 'A', away: true } });
  assert.strictEqual(await address(asked), 404, 'waiting is not being let in');
  await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: moved, type: 'move', data: { url: 'https://zoom.us/j/1' } } });
  await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket: full, allow: false, reason: 'full' } });
  assert.deepStrictEqual([await address(moved), await address(full)], [200, 200]);
  assert.strictEqual((await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: asked, type: 'move', data: { url: 'https://evil.example' } } })).status, 400);
});

test('refused or removed, the ticket is good for reading that once and nothing more', async () => {
  for (const [reason, word] of [[undefined, 'declined'], ['removed', 'removed']]) {
    const s = await setup();
    await s.open({ meetingURL: 'https://zoom.us/j/1' });
    const ticket = await s.probe();
    await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket, allow: true } });
    await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket, allow: false, reason } });
    assert.strictEqual((await s.call('GET', `/${s.id}/meeting`, { ticket })).status, 403);
    assert.strictEqual((await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'A' } })).status, 403);
    assert.deepStrictEqual((await s.call('GET', `/${s.id}/signals`, { ticket })).body.signals.map((m) => m.type), [word]);
    assert.strictEqual((await s.call('GET', `/${s.id}/signals`, { ticket })).status, 403);
    assert.strictEqual(s.guests.bytes(), 0);
  }
});

test('turned away twice, not again while the room lasts, by the browser or by the name from that address', async () => {
  const s = await setup();
  await s.open();
  const device = 'd'.repeat(32);
  const probe = (body, ip = 'a') => s.call('POST', `/${s.id}/probe`, { body, ip });
  const refuse = (ticket) => s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket, allow: false } });
  for (let i = 0; i < 2; i++) {
    const ticket = (await probe({ device })).body.ticket;
    await s.call('POST', `/${s.id}/knock`, { ticket, ip: 'a', body: { name: 'Mal' } });
    await refuse(ticket);
  }
  assert.strictEqual((await probe({ device })).status, 403);
  const fresh = (await probe({ device: 'e'.repeat(32) })).body.ticket;
  assert.strictEqual((await s.call('POST', `/${s.id}/knock`, { ticket: fresh, ip: 'a', body: { name: 'mal' } })).status, 403);
  assert.strictEqual((await s.call('POST', `/${s.id}/knock`, { ticket: fresh, ip: 'a', body: { name: 'Neha' } })).status, 200, 'the rest of the address is not shut out');
});

test('one address cannot take every place or every turn to wait', async () => {
  const s = await setup();
  await s.open();
  const take = (ip) => s.call('POST', `/${s.id}/probe`, { ip });
  const mine = [];
  for (let i = 0; i < G.TICKETS_PER_ADDRESS; i++) mine.push((await take('class')).body.ticket);
  assert.strictEqual((await take('class')).status, 429);
  const other = await take('elsewhere');
  assert.strictEqual(other.status, 201);
  let waiting = 0;
  for (const ticket of mine) if ((await s.call('POST', `/${s.id}/knock`, { ticket, ip: 'class', body: { name: 'P' + waiting } })).status === 200) waiting += 1;
  assert.strictEqual(waiting, G.PENDING_PER_ADDRESS);
  // A whole class waits at once, and the room's own total still holds against more.
  assert.strictEqual(waiting, 40);
  assert.strictEqual((await s.call('POST', `/${s.id}/knock`, { ticket: other.body.ticket, ip: 'elsewhere', body: { name: 'Q' } })).status, G.MAX_PENDING_KNOCKS > waiting ? 200 : 429);
});

test('the cleanup removes rooms retired or a year unused, and no other', async () => {
  const s = await setup();
  const rows = [{ id: 'r1', room_id: 'a', used_ms: 0, retired: false }, { id: 'r2', room_id: 'b', used_ms: G.UNUSED_MS * 2, retired: true }, { id: 'r3', room_id: 'c', used_ms: G.UNUSED_MS * 2, retired: false }];
  const gone = [];
  const store = { staleGuestRooms: async (before) => rows.filter((r) => r.retired || r.used_ms < before), deleteGuestRoom: async (id) => { gone.push(id); } };
  assert.strictEqual(await s.guests.purge(store, G.UNUSED_MS * 2), 2);
  assert.deepStrictEqual(gone, ['r1', 'r2']);
});

test('the server has no guest desk unless its switch is on', async () => {
  for (const [env, want] of [[{}, 404], [{ GUEST_ROOMS: '1' }, 401]]) {
    const app = makeApp({ storeFor: () => ({}), env, libFor: () => ({ select: async () => [] }), auth: { userFor: async () => null, handle: async () => null } });
    const server = require('node:http').createServer(app.handler || app);
    await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
    const got = await fetch(`http://127.0.0.1:${server.address().port}/api/guests/room`, { method: 'POST', body: '{}' });
    assert.strictEqual(got.status, want);
    server.close(); server.closeAllConnections();
    if (app.stop) await app.stop();
  }
});

// Night 6, fault 1. The real app, with the real version gate, and the version Greenroom Rooms says it has.
test('the Mac reaches its desk through the real app: its own version passes the gate, none does not', async () => {
  const mine = VERSION;
  const store = fakeStore();
  const app = makeApp({ storeFor: () => store, env: { GUEST_ROOMS: '1' }, libFor: () => ({ select: async () => [] }), auth: { userFor: async () => ({ userId: 'u', deviceId: 'mac' }), handle: async () => null } });
  const server = require('node:http').createServer(app.handler);
  await new Promise((ok) => server.listen(0, '127.0.0.1', ok));
  try {
    const send = (path, headers) => fetch(`http://127.0.0.1:${server.address().port}${path}`, { method: 'POST', headers, body: '{}' });
    const made = await (await send('/api/guests/room', { 'x-greenroom-version': mine })).json();
    const host = { 'x-room': made.id, 'x-host-key': made.hostKey };
    for (const leaf of ['open', 'admit', 'signal', 'close', 'retire']) assert.strictEqual((await send('/api/guests/desk/' + leaf, host)).status, 426, leaf + ' with no version');
    assert.strictEqual((await send('/api/guests/desk/open', { ...host, 'x-greenroom-version': mine })).status, 200, `the server's minimum must not be above ${mine}`);
    assert.strictEqual((await send('/api/guests/desk/retire', { ...host, 'x-greenroom-version': mine })).status, 200);
  } finally { server.close(); server.closeAllConnections(); app.stop(); }
});

// Night 6, fault 2.
test('half an emoji never reaches the Mac', async () => {
  const s = await setup();
  await s.open();
  const ticket = await s.probe();
  await s.call('POST', `/${s.id}/signal`, { ticket, body: { type: 'offer', data: { sdp: 'v\ud800' } } });
  await s.call('POST', `/${s.id}/signal`, { ticket, body: { type: 'ice', data: { candidate: 'c\udc00', sdpMid: '\ud800' } } });
  await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'a'.repeat(G.cleanName('x'.repeat(99)).length - 1) + '\u{1F600}\ud800' } });
  const mail = (await s.call('GET', `/${s.id}/signals`, { key: s.key })).body.signals;
  assert.strictEqual(mail.length, 3);
  for (const m of mail) for (const v of Object.values(m.data)) if (typeof v === 'string') assert.ok(v.isWellFormed(), m.type);
  assert.ok(mail[2].data.name.endsWith('\u{1F600}'), 'cut between characters');
});

// Night 6, fault 3.
async function letIn(s, device) {
  const ticket = (await s.call('POST', `/${s.id}/probe`, { body: { device } })).body.ticket;
  await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'Asha' } });
  await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket, allow: true } });
  return ticket;
}
const hostBox = async (s) => (await s.call('GET', `/${s.id}/signals`, { key: s.key })).body.signals;
const call = 'https://us05web.zoom.us/j/1?pwd=x';

test('a ticket ends with the room: the next call’s address needs a new Let in', async () => {
  const s = await setup();
  for (const reopen of ['close', 'fresh']) {
    await s.open();
    const ticket = await letIn(s, 'd'.repeat(32));
    if (reopen === 'close') await s.call('POST', `/${s.id}/close`, { key: s.key });
    await s.open({ meetingURL: call, ...(reopen === 'fresh' ? { fresh: true } : {}) });
    assert.strictEqual((await s.call('GET', `/${s.id}/meeting`, { ticket })).status, 403, reopen);
    const heard = (await s.call('GET', `/${s.id}/signals`, { ticket })).body.signals.map((m) => m.type);
    assert.deepStrictEqual(heard, ['bye'], reopen);
    assert.strictEqual((await s.call('GET', `/${s.id}/signals`, { ticket })).status, 403);
  }
});

test('dropped by the Mac: the ticket ends, and the same browser comes straight back in that opening only', async () => {
  const s = await setup();
  await s.open({ fresh: true });
  const device = 'e'.repeat(32);
  const first = await letIn(s, device);
  await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: first, type: 'lost' } });
  await s.open({ meetingURL: call });
  assert.strictEqual((await s.call('GET', `/${s.id}/meeting`, { ticket: first })).status, 403);
  const again = async () => {
    const ticket = (await s.call('POST', `/${s.id}/probe`, { body: { device } })).body.ticket;
    await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'Asha', back: true } });
    return (await hostBox(s)).filter((m) => m.from === ticket && m.type === 'knock')[0].data.back;
  };
  assert.strictEqual(await again(), true);
  assert.strictEqual(await again(), undefined, 'once; and never because the page says so');
  await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: await letIn(s, device), type: 'lost' } });
  await s.call('POST', `/${s.id}/close`, { key: s.key });
  await s.open({ fresh: true });
  assert.strictEqual(await again(), undefined, 'a new opening knows nobody');
});

// The page gave up on a lost line and said nothing: its old ticket is the pass, whether or not the Mac got to say so.
test('a cut-off page comes straight back with its old ticket; one that left or was removed never does', async () => {
  const s = await setup();
  await s.open({ fresh: true });
  const device = 'd'.repeat(32), other = 'c'.repeat(32);
  const knockWith = async (was, dev = device) => {
    const ticket = (await s.call('POST', `/${s.id}/probe`, { body: { device: dev } })).body.ticket;
    assert.strictEqual((await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'Asha', was } })).status, 200);
    const mail = await hostBox(s);
    return { ticket, back: mail.filter((m) => m.from === ticket && m.type === 'knock')[0].data.back, mail };
  };
  const first = await letIn(s, device);
  assert.strictEqual((await knockWith(first, other)).back, undefined, 'another browser has no use for it');
  const again = await knockWith(first);
  assert.strictEqual(again.back, true);
  assert.ok(again.mail.findIndex((m) => m.from === first && m.type === 'bye') < again.mail.findIndex((m) => m.from === again.ticket), 'the dead one is taken off first');
  assert.strictEqual((await knockWith(first)).back, undefined, 'once');

  const left = await letIn(s, device);
  await s.call('POST', `/${s.id}/signal`, { ticket: left, body: { type: 'bye' } });
  assert.strictEqual((await knockWith(left)).back, undefined, 'left');
  const removed = await letIn(s, device);
  await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket: removed, allow: false, reason: 'removed' } });
  assert.strictEqual((await knockWith(removed)).back, undefined, 'removed, with the word still unread');
});

test('no place at the Mac ends the ticket with nothing held against them', async () => {
  const s = await setup();
  await s.open();
  const device = 'f'.repeat(32);
  for (let i = 0; i <= G.TURNED_AWAY_TIMES; i++) {
    const ticket = (await s.call('POST', `/${s.id}/probe`, { body: { device } })).body.ticket;
    await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: ticket, type: 'busy' } });
    assert.deepStrictEqual((await s.call('GET', `/${s.id}/signals`, { ticket })).body.signals.map((m) => m.type), ['busy']);
  }
});

// Night 6, fault 4. A class of 40 behind one address, waiting for the room to open, then all coming in.
test('a class of 40 on one Wi-Fi is never told to slow down while it waits', async () => {
  const R = require('../../short-link/site/room/rules');
  const s = await setup();
  const at = { ip: 'class' };
  const looksEach = Math.ceil(60000 / R.CLOSED_POLL_MS);
  assert.ok(40 * looksEach + 80 <= G.PER_ADDRESS, `${40 * looksEach} looks and 80 to come in, of ${G.PER_ADDRESS}`);
  for (let look = 0; look < looksEach; look++) {
    for (let i = 0; i < 40; i++) assert.strictEqual((await s.call('GET', '/' + s.id, at)).status, 200);
  }
  await s.open();
  const tickets = [];
  for (let i = 0; i < 40; i++) {
    assert.strictEqual((await s.call('GET', '/' + s.id, at)).status, 200);
    const got = await s.call('POST', `/${s.id}/probe`, at);
    assert.strictEqual(got.status, 201);
    tickets.push(got.body.ticket);
  }
  // With a ticket each is counted by itself.
  for (const ticket of tickets) assert.strictEqual((await s.call('GET', `/${s.id}/signals`, { ...at, ticket })).status, 200);
});

test('the code on the Mac reaches it once, for five minutes, and that page is never sent to the meeting', async () => {
  const s = await setup();
  await s.open({ meetingURL: 'https://us05web.zoom.us/j/1?pwd=p' });
  const code = 'd'.repeat(32);
  assert.strictEqual((await s.call('POST', `/${s.id}/here`, { key: 'b'.repeat(64), body: { code } })).status, 403);
  assert.strictEqual((await s.call('POST', `/${s.id}/here`, { key: s.key, body: { code: 'short' } })).status, 400);
  await s.call('POST', `/${s.id}/here`, { key: s.key, body: { code } });
  let after = 0;
  const knock = async (body) => {
    const ticket = await s.probe();
    await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'Maya', ...body } });
    const mail = (await s.call('GET', `/${s.id}/signals`, { key: s.key, query: { after } })).body.signals;
    after = mail[mail.length - 1].seq;
    return { ticket, data: mail[mail.length - 1].data };
  };
  assert.deepStrictEqual((await knock({ here: 'e'.repeat(32) })).data, { name: 'Maya', here: true }, 'a wrong code only marks the page');
  const first = await knock({ here: code, away: true });
  assert.deepStrictEqual(first.data, { name: 'Maya', here: true, once: code });
  assert.deepStrictEqual((await knock({ here: code })).data, { name: 'Maya', here: true }, 'used');
  await s.call('POST', `/${s.id}/admit`, { key: s.key, body: { ticket: first.ticket, allow: true } });
  assert.strictEqual((await s.call('GET', `/${s.id}/meeting`, { ticket: first.ticket })).status, 404);
  await s.call('POST', `/${s.id}/here`, { key: s.key, body: { code } });
  s.tick(5 * 60 * 1000 + 1);
  await s.open();
  assert.deepStrictEqual((await knock({ here: code })).data, { name: 'Maya', here: true }, 'too late');
});

// Day 28: a phone that was the second camera brings its key back; one that may not come in is told to scan again.
test('a kept key reaches the Mac from a phone page only, and rescan ends that page', async () => {
  const s = await setup();
  await s.open({});
  const again = 'c'.repeat(32);
  let after = 0;
  const knock = async (body) => {
    const ticket = await s.probe();
    await s.call('POST', `/${s.id}/knock`, { ticket, body: { name: 'iPhone', ...body } });
    const mail = (await s.call('GET', `/${s.id}/signals`, { key: s.key, query: { after } })).body.signals;
    after = mail[mail.length - 1].seq;
    return { ticket, data: mail[mail.length - 1].data };
  };
  assert.deepStrictEqual((await knock({ again })).data, { name: 'iPhone' }, 'not a phone page');
  assert.deepStrictEqual((await knock({ here: 'e'.repeat(32), again: 'no' })).data, { name: 'iPhone', here: true });
  const phone = await knock({ here: 'e'.repeat(32), again });
  assert.deepStrictEqual(phone.data, { name: 'iPhone', here: true, again });
  assert.strictEqual((await s.call('POST', `/${s.id}/signal`, { key: s.key, body: { to: phone.ticket, type: 'rescan' } })).status, 200);
  const told = await s.call('GET', `/${s.id}/signals`, { ticket: phone.ticket });
  assert.deepStrictEqual(told.body.signals.map((x) => x.type), ['rescan']);
});
