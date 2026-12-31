'use strict';
// Night 2, round 15: the invited moderator and operator of a Greenroom Rooms room. Every change hangs on "this is a room";
// each test that says so also holds the everyday answer as it was.
const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const C = require('../appsail/cohost-rules');
const SR = require('../appsail/session-rules');
const R = require('../../short-link/site/cohost/rules.js');
const J = require('../../short-link/site/join/rules.js');

const HOST = 'ada@x.org';
const IDS = { [HOST]: '1001', 'mo@x.org': '1002', 'op@x.org': '1003' };

// The real service on the fake Data Store, over loopback, and the Mac's side of one live session: a room or an everyday one.
async function live(t, { room = true } = {}) {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = {};
  const lookup = async (req) => { const e = req.headers['x-test-user']; return IDS[e] ? { user_id: IDS[e], email_id: e, first_name: e.split('@')[0] } : null; };
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req) });
  h.app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test' } });
  const server = http.createServer((req, res) => h.app.handler(req, res));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => { h.app.stop(); server.closeAllConnections(); server.close(); });
  const base = 'http://127.0.0.1:' + server.address().port;
  let from = 0;
  const call = async (method, p, { as = '', body, headers = {} } = {}) => {
    const res = await fetch(base + p, { method, headers: { 'content-type': 'application/json', 'x-forwarded-for': '10.1.0.' + (++from & 255), ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, body: await res.json().catch(() => ({})) };
  };
  const ok = (r) => { assert.ok(r.status < 300, r.status + ' ' + JSON.stringify(r.body)); return r; };
  const made = ok(await call('POST', '/api/questions/session', { body: { title: 'Optics', teamCode: true } }));
  const { code, teamCode, hostKey } = made.body;
  const host = { 'x-host-key': hostKey, 'x-greenroom-version': '9.0.0' };
  ok(await call('POST', `/api/questions/session/${code}/open`, { headers: host, body: { anytime: true } }));
  ok(await call('POST', `/api/cohost/${teamCode}/open`, { headers: host, body: {} }));
  const started = Date.now() - 60000;
  const id = ok(await call('POST', '/api/library/sessions', { as: HOST, headers: host, body: { code, title: 'Optics', started } })).body.id;
  ok(await call('POST', `/api/cohost/${teamCode}/state`, { headers: host, body: { rev: 1, state: { recording: false, ...(room ? { room: true } : {}) } } }));
  const invite = async (email, role) => ok(await call('POST', `/api/library/sessions/${id}/invites`, { as: HOST, body: { email, role, send: false } })).body.invite;
  const tokenOf = (inv) => /#i=([a-f0-9]+)/.exec(inv.link)[1];
  const close = async () => { ok(await call('POST', '/api/library/sessions', { as: HOST, headers: host, body: { code, title: 'Optics', started, ended: Date.now(), crew: [] } })); ok(await call('POST', `/api/questions/session/${code}/close`, { headers: host, body: {} })); };
  return { call, ok, teamCode, host, id, invite, tokenOf, close };
}

test('Stop names its take; an everyday Stop says nothing new', () => {
  assert.deepStrictEqual(C.validateAction({ id: 'a1', rev: 3, type: 'stopRecording', take: 2 }).action, { id: 'a1', rev: 3, type: 'stopRecording', take: 2 });
  assert.deepStrictEqual(C.validateAction({ id: 'a1', rev: 3, type: 'stopRecording' }).action, { id: 'a1', rev: 3, type: 'stopRecording' });
  assert.deepStrictEqual(C.validateAction({ id: 'a1', rev: 3, type: 'stopRecording', take: 'x' }).action, { id: 'a1', rev: 3, type: 'stopRecording' });
});

test('a Stop asked about take 1 never reaches the Mac once take 2 has started', async (t) => {
  const s = await live(t);
  const inv = await s.invite('op@x.org', 'operator');
  const j = s.ok(await s.call('POST', `/api/invite/${s.tokenOf(inv)}/join`, { as: 'op@x.org', body: {} })).body;
  const event = async (kind, n) => s.ok(await s.call('POST', `/api/cohost/${s.teamCode}/event`, { headers: s.host, body: { kind, cid: 'c-' + kind + n, take_no: n } }));
  const stop = (id, extra) => s.call('POST', `/api/cohost/${s.teamCode}/action?t=${j.cohostToken}`, { as: 'op@x.org', body: { id, rev: 1, type: 'stopRecording', ...extra } });
  await event('rec.start', 1);
  assert.strictEqual((await stop('p1', { take: 1 })).status, 200);
  await event('rec.stop', 1);
  assert.strictEqual((await stop('p2', { take: 1 })).status, 200);   // nothing newer: the Mac answers "Already stopped" itself
  await event('rec.start', 2);
  const old = await stop('p3', { take: 1 });
  assert.strictEqual(old.status, 409);
  assert.strictEqual(old.body.error, 'That recording has already stopped.');
  assert.strictEqual((await stop('p4', { take: 2 })).status, 200);
  assert.strictEqual((await stop('p5', {})).status, 200);   // an everyday page
  const got = (await s.call('GET', `/api/cohost/${s.teamCode}/host/actions?after=0`, { headers: s.host })).body.events.filter((e) => e.type === 'action').map((e) => e.data.id);
  assert.deepStrictEqual(got, ['p1', 'p2', 'p4', 'p5']);
});

test('the page knows when the take a Stop sheet was opened on is over', () => {
  const room = (takeNo, recording = 'on') => ({ recording, takeNo });
  const st = (o) => ({ recording: true, takeStartedAt: 100000, ...o });
  const was = R.takeNow(room(1), st());
  assert.strictEqual(R.takeOver(was, room(1), st()), false);
  assert.strictEqual(R.takeOver(was, room(1, 'paused'), st({ paused: true, takeStartedAt: 100900 })), false);
  assert.strictEqual(R.takeOver(was, room(1), st({ recording: false, takeStartedAt: null })), true);   // it ended
  assert.strictEqual(R.takeOver(was, room(2), st()), true);                                            // the next one, the off moment missed
  assert.strictEqual(R.takeOver(was, null, st({ takeStartedAt: 200000 })), true);                      // no take number: its start says so
  assert.strictEqual(R.takeOver(R.takeNow(null, st()), room(2), st()), false);                         // the number arriving late is not a new take
});

test('the service knows a live room is a room, for invite and resend', async (t) => {
  const mails = [];
  const real = SR.mailFor;
  SR.mailFor = (o) => { mails.push(o.room); return real(o); };
  t.after(() => { SR.mailFor = real; });
  for (const room of [true, false]) {
    const s = await live(t, { room });
    const inv = await s.invite('mo@x.org', 'moderator');   // the page says nothing about a room
    const again = s.ok(await s.call('POST', `/api/library/sessions/${s.id}/invites/${inv.id}/resend`, { as: HOST, body: {} })).body.invite;
    for (const link of [inv.link, again.link]) assert.strictEqual(/&room=1$/.test(link), room, link);
  }
});

test('a listed live room says it is a room; an everyday one is as it was', async (t) => {
  for (const room of [true, false]) {
    const s = await live(t, { room });
    await s.invite('mo@x.org', 'moderator');
    const item = s.ok(await s.call('GET', '/api/schedule/upcoming', { as: 'mo@x.org' })).body.items.find((i) => i.relation === 'invited');
    assert.strictEqual(item.room, room ? true : undefined);
  }
});

test('after the room closes, somebody who had joined is told so, only on a room’s link', async (t) => {
  const s = await live(t);
  const a = await s.invite('mo@x.org', 'moderator'), b = await s.invite('op@x.org', 'operator');
  s.ok(await s.call('POST', `/api/invite/${s.tokenOf(a)}/join`, { as: 'mo@x.org', body: {} }));
  await s.close();
  const look = async (inv, q = '') => (await s.call('GET', `/api/invite/${s.tokenOf(inv)}${q}`)).body;
  const join = async (inv, as, body) => (await s.call('POST', `/api/invite/${s.tokenOf(inv)}/join`, { as, body })).body;
  assert.strictEqual((await look(a, '?room=1')).joined, true);
  assert.strictEqual((await join(a, 'mo@x.org', { room: true })).joined, true);
  assert.strictEqual((await look(b, '?room=1')).joined, undefined);
  assert.strictEqual((await join(b, 'op@x.org', { room: true })).joined, undefined);
  assert.strictEqual('joined' in (await look(a)), false);
  assert.strictEqual('joined' in (await join(a, 'mo@x.org', {})), false);
});

test('the ended words for somebody who had joined', () => {
  assert.strictEqual(J.plain('ended', { joined: true }).title, 'This room has closed.');
  assert.doesNotMatch(J.plain('ended', { joined: true }).lede, /before you joined|used up/);
  assert.strictEqual(J.plain('ended').title, 'This session ended before you joined.');
  assert.strictEqual(J.plain('ended', {}).title, 'This session ended before you joined.');
});

test('a room’s shut feedback box says feedback; notes keep their words', () => {
  assert.strictEqual(R.gateText('before', 'feedback'), 'Feedback opens when the recording starts.');
  assert.strictEqual(R.gateText('between', 'feedback'), 'Feedback opens again when the recording restarts.');
  assert.strictEqual(R.gateText('lost', 'feedback'), 'Feedback is paused');
  assert.strictEqual(R.gateText('before', 'note'), 'Notes open when the recording starts.');
});
