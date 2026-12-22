'use strict';
// zoho-mail.js: the account pick, the send, every way it can fail; workdrive-rules: the Mail scopes and the connect address.
const test = require('node:test');
const assert = require('node:assert/strict');
const { makeZohoMail, pickAccount, mailHost } = require('../appsail/zoho-mail');
const R = require('../appsail/workdrive-rules');

const jres = (json, status = 200) => ({ status, json: async () => json });
const ACCTS = { data: [{ accountId: '111', primaryEmailAddress: 'other@x.org' }, { accountId: '222', primaryEmailAddress: 'Ada@X.org', emailAddress: [{ mailId: 'ada@x.org' }] }] };
const MAIL = { accessToken: 'AT-SECRET', dc: 'us', scopes: R.scopesFor(true) };

function setup({ token = MAIL, tokenThrows = false, routes = {} } = {}) {
  const calls = []; const st = { now: 1000 };
  const fetch = async (url, o = {}) => { calls.push({ url, o }); const key = (o.method || 'GET') + ' ' + new URL(url).pathname; return routes[key] ? routes[key](o) : jres({}, 404); };
  const logs = []; const orig = console.error; console.error = (...a) => logs.push(a.join(' '));
  const z = makeZohoMail({ tokenFor: async () => { if (tokenThrows) throw new Error('nope'); return token; }, fetch, clock: () => st.now });
  return { z, calls, st, logs, done: () => { console.error = orig; } };
}
const OK = { 'GET /api/accounts': () => jres(ACCTS), 'POST /api/accounts/222/messages': () => jres({ status: { code: 200 } }) };
const send = (s) => s.z.sendAs({ userId: 1, email: 'ada@x.org', req: {}, to: 'maya@zoho.com', subject: 'Hi', html: '<p>BODY-SECRET</p>' });

test('pickAccount: the account of the Greenroom email, else the first', () => {
  assert.deepEqual(pickAccount(ACCTS.data, 'ada@x.org'), { accountId: '222', fromAddress: 'ada@x.org' });
  assert.deepEqual(pickAccount(ACCTS.data, 'zed@x.org'), { accountId: '111', fromAddress: 'other@x.org' });
  assert.equal(pickAccount([], 'a@b.co'), null); assert.equal(pickAccount(undefined, 'a@b.co'), null);
  assert.deepEqual(pickAccount([{ accountId: '9', emailAddress: [{ mailId: 'only@x.org' }] }], 'q@x.org'), { accountId: '9', fromAddress: 'only@x.org' });
});
test('mailHost follows the data centre', () => {
  assert.equal(mailHost('us'), 'https://mail.zoho.com'); assert.equal(mailHost('eu'), 'https://mail.zoho.eu'); assert.equal(mailHost('au'), 'https://mail.zoho.com.au');
  assert.equal(mailHost('ca'), 'https://mail.zohocloud.ca'); assert.equal(mailHost('in'), 'https://mail.zoho.in'); assert.equal(mailHost('xx'), '');
});
test('sendAs: picks the account, posts the message with the user token, caches the account for 24 h', async () => {
  const s = setup({ routes: OK });
  try {
    assert.deepEqual(await send(s), { status: 'sent', from: 'ada@x.org' });
    const post = s.calls.find((c) => c.o.method === 'POST');
    assert.equal(post.url, 'https://mail.zoho.com/api/accounts/222/messages');
    assert.equal(post.o.headers.Authorization, 'Zoho-oauthtoken AT-SECRET');
    assert.deepEqual(JSON.parse(post.o.body), { fromAddress: 'ada@x.org', toAddress: 'maya@zoho.com', subject: 'Hi', content: '<p>BODY-SECRET</p>', mailFormat: 'html' });
    await send(s); assert.equal(s.calls.filter((c) => c.url.endsWith('/api/accounts')).length, 1, 'cached');
    s.st.now += 25 * 3600 * 1000; await send(s); assert.equal(s.calls.filter((c) => c.url.endsWith('/api/accounts')).length, 2, 'expired');
  } finally { s.done(); }
});
test('sendAs: uses the token\'s own data centre', async () => {
  const s = setup({ token: { ...MAIL, dc: 'eu' }, routes: { 'GET /api/accounts': () => jres(ACCTS), 'POST /api/accounts/222/messages': () => jres({}) } });
  try { await send(s); assert.ok(s.calls.every((c) => c.url.startsWith('https://mail.zoho.eu/'))); } finally { s.done(); }
});
test('sendAs: no Mail scopes, or no WorkDrive link, is no_scope and calls nothing', async () => {
  const a = setup({ token: { ...MAIL, scopes: R.SCOPES } });
  const b = setup({ tokenThrows: true });
  try { assert.deepEqual(await send(a), { status: 'no_scope' }); assert.deepEqual(await send(b), { status: 'no_scope' }); assert.equal(a.calls.length + b.calls.length, 0); } finally { a.done(); b.done(); }
});
test('sendAs: every failure is failed, never throws, and logs no token or body', async () => {
  const cases = [
    { 'GET /api/accounts': () => jres({}, 401) },
    { 'GET /api/accounts': () => jres({ data: [] }) },
    { 'GET /api/accounts': () => jres(ACCTS), 'POST /api/accounts/222/messages': () => jres({}, 500) },
    { 'GET /api/accounts': () => { throw new Error('AT-SECRET BODY-SECRET'); } },
  ];
  for (const routes of cases) {
    const s = setup({ routes });
    try { assert.deepEqual(await send(s), { status: 'failed' }); assert.ok(!s.logs.join('\n').match(/AT-SECRET|BODY-SECRET/)); } finally { s.done(); }
  }
  const bad = setup({ token: { ...MAIL, dc: 'zz' } });
  try { assert.deepEqual(await send(bad), { status: 'failed' }); } finally { bad.done(); }
});
test('a failed send forgets the cached account so the next try asks again', async () => {
  let fail = true;
  const s = setup({ routes: { 'GET /api/accounts': () => jres(ACCTS), 'POST /api/accounts/222/messages': () => (fail ? jres({}, 500) : jres({})) } });
  try { assert.equal((await send(s)).status, 'failed'); fail = false; assert.equal((await send(s)).status, 'sent'); assert.equal(s.calls.filter((c) => c.url.endsWith('/api/accounts')).length, 2); } finally { s.done(); }
});
test('rules: Mail scopes are detected, authUrl takes only the Mail extra, the state carries the wish', () => {
  assert.equal(R.MAIL_SCOPES, 'ZohoMail.accounts.READ,ZohoMail.messages.CREATE');
  assert.equal(R.hasMailScopes(R.SCOPES), false); assert.equal(R.hasMailScopes(R.scopesFor(true)), true); assert.equal(R.hasMailScopes(undefined), false);
  assert.equal(R.hasMailScopes('ZohoMail.accounts.READ'), false);
  const q = (u) => new URL(u).searchParams.get('scope');
  assert.equal(q(R.authUrl({ clientId: 'c', origin: 'https://o.x', state: 's' })), R.SCOPES);
  assert.equal(q(R.authUrl({ clientId: 'c', origin: 'https://o.x', state: 's', extra: R.MAIL_SCOPES })), R.SCOPES + ',' + R.MAIL_SCOPES);
  assert.throws(() => R.authUrl({ clientId: 'c', origin: 'https://o.x', state: 's', extra: 'ZohoMail.ALL' }));
  assert.deepEqual(R.stateId('12'), { userId: '12', mail: false, blocked: false }); assert.deepEqual(R.stateId('12' + R.MAIL_MARK), { userId: '12', mail: true, blocked: false });
  assert.equal(R.stateId(null).userId, '');
});
