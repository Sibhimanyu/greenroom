'use strict';
// Day 26: an old "Stop recording?" in an everyday session. Stop says which recording; the service and the Mac refuse only
// when certain it was an earlier one. Any doubt: it stops.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path'), http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');

const HOST = 'ada@x.org';
const IDS = { [HOST]: '1001', 'op@x.org': '1003' };

// An everyday session with an operator in it, and the Mac's side of it.
async function everyday(t) {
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
    const res = await fetch(base + p, { method, headers: { 'content-type': 'application/json', 'x-forwarded-for': '10.2.0.' + (++from & 255), ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, body: await res.json().catch(() => ({})) };
  };
  const ok = (r) => { assert.ok(r.status < 300, r.status + ' ' + JSON.stringify(r.body)); return r; };
  const { code, teamCode, hostKey } = ok(await call('POST', '/api/questions/session', { body: { title: 'Optics', teamCode: true } })).body;
  const host = { 'x-host-key': hostKey, 'x-greenroom-version': '9.0.0' };
  ok(await call('POST', `/api/questions/session/${code}/open`, { headers: host, body: { anytime: true } }));
  ok(await call('POST', `/api/cohost/${teamCode}/open`, { headers: host, body: {} }));
  const id = ok(await call('POST', '/api/library/sessions', { as: HOST, headers: host, body: { code, title: 'Optics', started: Date.now() - 60000 } })).body.id;
  ok(await call('POST', `/api/cohost/${teamCode}/state`, { headers: host, body: { rev: 1, state: { recording: false } } }));
  const inv = ok(await call('POST', `/api/library/sessions/${id}/invites`, { as: HOST, body: { email: 'op@x.org', role: 'operator', send: false } })).body.invite;
  const j = ok(await call('POST', `/api/invite/${/#i=([a-f0-9]+)/.exec(inv.link)[1]}/join`, { as: 'op@x.org', body: {} })).body;
  const event = async (kind, cid, extra) => ok(await call('POST', `/api/cohost/${teamCode}/event`, { headers: host, body: { kind, cid, ...extra } })).body;
  const stop = (aid, take) => call('POST', `/api/cohost/${teamCode}/action?t=${j.cohostToken}`, { as: 'op@x.org', body: { id: aid, rev: 1, type: 'stopRecording', ...(take ? { take } : {}) } });
  return { event, stop };
}

test('everyday: a Stop asked about an earlier recording is refused while a later one records', async (t) => {
  const s = await everyday(t);
  await s.event('rec.start', 'a');
  assert.strictEqual((await s.stop('p1', 1)).status, 200);
  await s.event('rec.stop', 'b');
  assert.strictEqual((await s.stop('p2', 1)).status, 200);   // nothing records: the Mac says "Already stopped" itself
  await s.event('rec.start', 'c');
  assert.strictEqual((await s.stop('p3', 1)).status, 409);
  assert.strictEqual((await s.stop('p4', 2)).status, 200);
  assert.strictEqual((await s.stop('p5')).status, 200);      // an older page
});

// A start that arrives late (an earlier time) is numbered after the one already running: the count is then ahead of the
// running recording's own number, and that number is what a page sends.
test('when the numbers leave any doubt, it stops', async (t) => {
  const s = await everyday(t);
  const now = Date.now();
  assert.strictEqual((await s.event('rec.start', 'live', { at: now })).takeNo, 1);
  await s.event('rec.start', 'late', { at: now - 30000 });
  assert.strictEqual((await s.stop('p1', 1)).status, 200);
});

test('the page says which recording, in every session, and closes the sheet with it', () => {
  const page = fs.readFileSync(path.join(__dirname, '../../short-link/site/cohost/cohost.js'), 'utf8');
  assert.match(page, /const take = R\.takeNow\(room, state\), over = \(\) => R\.takeOver\(take, room, state\);/);
  assert.match(page, /args: c\.askConfirmType === "stopRecording" && room && room\.takeNo \? \{ take: room\.takeNo \} : undefined/);
});
