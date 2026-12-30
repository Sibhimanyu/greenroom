'use strict';
// Who comes in without an account and who cannot (plans/rooms/briefs/day-23-roles.md), through the served routes.
// Presenters and people asking: a code and a name. Moderators and operators: an invite, signed in with its email.
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');

const HOST = 'ada@x.org';
const IDS = { [HOST]: '1001', 'mo@x.org': '1002', 'op@x.org': '1003', 'eve@x.org': '1004' };

async function app() {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = {};
  const lookup = async (req) => (IDS[req.headers['x-test-user']] ? { user_id: IDS[req.headers['x-test-user']], email_id: req.headers['x-test-user'], first_name: 'P' } : null);
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req) });
  h.app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test' } });
  const server = http.createServer(h.app.handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  let from = 0;   // each call from its own address, so the limit on tries never answers for a refusal
  h.call = async (method, path, { as = '', body, headers = {} } = {}) => {
    const res = await fetch('http://127.0.0.1:' + server.address().port + path, { method, headers: { 'content-type': 'application/json', 'x-forwarded-for': '10.0.' + (++from >> 8) + '.' + (from & 255), ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    const text = await res.text();
    let json = null; try { json = JSON.parse(text); } catch (_) { /* not JSON */ }
    return { status: res.status, body: json || {}, text };
  };
  h.stop = async () => { h.app.stop(); server.closeAllConnections(); await new Promise((r) => server.close(r)); };
  return h;
}

// A host's open room, saved to their account, with its presenter room: {code, teamCode, host, id}.
async function room(h) {
  const made = await h.call('POST', '/api/questions/session', { body: { title: 'Optics', teamCode: true } });
  const { code, teamCode, hostKey } = made.body;
  const host = { 'x-host-key': hostKey, 'x-greenroom-version': '9.0.0' };   // the Mac
  const ok = (r) => assert.ok(r.status < 300, r.status + ' ' + r.text);
  ok(await h.call('POST', `/api/questions/session/${code}/open`, { headers: host, body: { anytime: true } }));
  ok(await h.call('POST', `/api/cohost/${teamCode}/open`, { headers: host, body: {} }));
  ok(await h.call('POST', '/api/stage/session', { headers: host, body: { code: teamCode } }));
  const saved = await h.call('POST', '/api/library/sessions', { as: HOST, headers: host, body: { code, title: 'Optics', started: Date.now() - 60000 } });
  ok(saved);
  return { code, teamCode, host, id: saved.body.id };
}

async function invite(h, r, email, role) {
  const res = await h.call('POST', `/api/library/sessions/${r.id}/invites`, { as: HOST, body: { email, role, send: false, room: true } });
  assert.equal(res.status, 200, res.text);
  const token = /#i=([a-f0-9]+)/.exec(res.body.invite.link)[1];
  return { id: res.body.invite.id, token };
}

const refused = (res, status, what) => {
  assert.equal(res.status, status, what + ': ' + res.status + ' ' + res.text);
  assert.equal(res.body.cohostToken, undefined, what);
};

test('a presenter needs a code and a name, and a person asking needs no account at all', async () => {
  const h = await app();
  try {
    const r = await room(h);
    const knock = await h.call('POST', '/api/stage/join', { body: { presenterCode: r.teamCode, name: 'Priya' } });
    assert.equal(knock.status, 200, knock.text);
    assert.ok(knock.body.presenterToken);
    const asked = await h.call('POST', `/api/questions/session/${r.code}/question`, { body: { deviceId: 'd'.repeat(32), text: 'Why is the sky blue?' } });
    assert.ok(asked.status < 300, asked.text);
    // Hosting with a code works signed out, as before: the room above was made and opened with the host key alone.
  } finally { await h.stop(); }
});

test('no code lets anyone in as crew, signed in or not, the presenter code and a presenter\u2019s token included', async () => {
  const h = await app();
  try {
    const r = await room(h);
    const knock = await h.call('POST', '/api/stage/join', { body: { presenterCode: r.teamCode, name: 'Priya' } });
    for (const as of ['', 'eve@x.org', 'mo@x.org']) {
      for (const code of [r.teamCode, r.code]) {
        refused(await h.call('POST', '/api/cohost/join', { as, body: { code, name: 'Eve' } }), 410, 'code ' + as);
        refused(await h.call('POST', '/api/cohost/join', { as, body: { code, name: 'Eve', cohostToken: knock.body.presenterToken } }), 410, 'presenter token ' + as);
        refused(await h.call('POST', '/api/cohost/join', { as, body: { code, name: 'Eve', cohostToken: 'f'.repeat(64) } }), 410, 'made-up token ' + as);
      }
      const t = { 'x-cohost-token': knock.body.presenterToken };
      refused(await h.call('GET', `/api/cohost/${r.teamCode}/knock`, { as, headers: t }), 403, 'knock state');
      refused(await h.call('POST', `/api/cohost/${r.teamCode}/signin`, { as, headers: t, body: {} }), 403, 'sign in to a seat');
    }
    refused(await h.call('POST', `/api/library/sessions/${r.id}/console`, { as: 'eve@x.org', body: {} }), 404, 'not the owner');
    refused(await h.call('POST', `/api/library/sessions/${r.id}/console`, { body: {}, headers: { 'x-greenroom': '1' } }), 401, 'signed out');
  } finally { await h.stop(); }
});

test('a moderator\u2019s or operator\u2019s link works only signed in with the invited email, however it is forwarded', async () => {
  const h = await app();
  try {
    const r = await room(h);
    for (const [email, role] of [['mo@x.org', 'moderator'], ['op@x.org', 'operator']]) {
      const inv = await invite(h, r, email, role);
      const join = (as) => h.call('POST', `/api/invite/${inv.token}/join`, { as, body: {}, headers: { 'x-greenroom': '1' } });
      refused(await join(''), 401, role + ' signed out');
      const other = await join('eve@x.org');
      refused(other, 403, role + ' forwarded');
      assert.equal(other.body.code, 'wrong_email');
      assert.equal(other.body.knockPath, undefined, 'a crew invite offers no knock');
      refused(await h.call('POST', `/api/invites/${inv.id}/join`, { as: 'eve@x.org', body: {} }), 404, role + ' by id');
      const mine = await join(email);
      assert.equal(mine.status, 200, mine.text);
      assert.equal(mine.body.role, role);
      assert.ok(mine.body.cohostToken);
    }
  } finally { await h.stop(); }
});
