'use strict';
// The second consent: create files only, tied to the person and browser that asked, once.
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../appsail/upload-permission-rules');
const { app, withCode, ENV, SECRETS } = require('./helpers-upload');

const CALLBACK = '/api/labs/upload-permission/callback';
const LASTING = { body: { lasting: true } };

test('the rules: two create scopes, its own redirect address, only from LAB_ORIGIN', () => {
  assert.equal(R.SCOPES, 'WorkDrive.files.CREATE,ZohoFiles.files.CREATE');
  assert.equal(R.originOf({ LAB_ORIGIN: 'https://lab.example/' }), 'https://lab.example');
  for (const bad of ['', 'lab.example', 'https://lab.example/x', undefined]) assert.equal(R.originOf({ LAB_ORIGIN: bad }), '');
  const u = new URL(R.authUrl({ accounts: 'https://accounts.zoho.com', clientId: 'c', origin: 'https://lab.example', state: 's' }));
  assert.deepEqual(Object.fromEntries(u.searchParams), { scope: R.SCOPES, client_id: 'c', response_type: 'code', redirect_uri: 'https://lab.example' + CALLBACK, access_type: 'offline', prompt: 'consent', state: 's' });
  assert.equal(R.cookieOf({ cookie: 'a=1; lab_upload=' + 'x'.repeat(43) }), 'x'.repeat(43));
  assert.deepEqual(R.scopesIn('WorkDrive.files.CREATE 1000.abc.def'), ['WorkDrive.files.CREATE']);
});

test('allow: consent page, cookie, code exchanged at finish, main connection untouched', async () => {
  const h = await app();
  try {
    const before = JSON.stringify(h.fake.data.WorkDriveLink);
    const r = await h.allow();
    assert.equal(r.status, 200, r.text);
    const u = new URL(r.start.body.url);
    assert.equal(u.searchParams.get('scope'), R.SCOPES);
    assert.match(r.start.headers.get('set-cookie'), /^lab_upload=.{43}; Path=\/api\/labs\/upload-permission; HttpOnly; SameSite=Lax; Max-Age=600; Secure$/);
    assert.equal(r.back.headers.get('location'), '/live/?allow=finish');
    assert.deepEqual(h.fake.data.LabUploadPermission.map((x) => x.user_id), ['1'], 'kept for who allowed it, nobody else');
    assert.equal(JSON.stringify(h.fake.data.WorkDriveLink), before, 'the main connection is not changed');
    assert.doesNotMatch(r.text + r.back.text, SECRETS);
    assert.equal(h.z.seen.filter((c) => c.path.includes('revoke')).length, 0);
  } finally { await h.close(); }
});

test('a state is used once, runs out, and belongs to one person and one browser', async () => {
  const h = await app({ connected: ['1', '3'] });
  try {
    const first = await h.allow();
    assert.match(first.headers.get('set-cookie'), /lab_upload=; .*Max-Age=0.*lab_upload_code=; .*Max-Age=0/, 'both cookies go with the finish');
    const q = (state) => CALLBACK + '?state=' + state + '&code=the-code';
    const back = (state, o) => h.call('GET', q(state), { headers: {}, ...o });
    const where = async (state, o) => (await back(state, o)).headers.get('location');
    assert.equal(await where(first.state, {}), '/live/?allow=other', 'its cookie is gone from the browser');

    const s = await h.call('POST', '/api/labs/upload-permission/start', LASTING);
    const state = new URL(s.body.url).searchParams.get('state'), cookie = s.headers.get('set-cookie').split(';')[0];
    assert.equal(await where(state, {}), '/live/?allow=other', 'no cookie');
    assert.equal(await where(state, { cookie: 'lab_upload=' + 'y'.repeat(43) }), '/live/?allow=other', 'another browser');
    assert.equal(await where(state, { cookie, as: 'vic@example.com' }), '/live/?allow=other', 'another person');
    assert.equal(await where(state.slice(0, -4) + 'AAAA', { cookie }), '/live/?allow=expired', 'tampered with');
    const returned = await back(state, { cookie, as: '' });
    assert.equal(returned.headers.get('location'), '/live/?allow=finish', 'no sign-in cookie on the way back: finish asks');
    assert.doesNotMatch(returned.headers.get('set-cookie'), /the-code/, 'Zoho’s code is not readable');
    const both = withCode(cookie, returned);
    const finish = async (o) => (await h.call('POST', '/api/labs/upload-permission/finish', o)).status;
    assert.equal(await finish({ as: 'vic@example.com', cookie: both }), 410, 'another person cannot finish it');
    assert.equal(await finish({}), 410, 'nor another browser');
    assert.equal(await finish({ cookie: 'lab_upload=' + 'y'.repeat(43) + '; ' + both.split('; ')[1] }), 410, 'nor with another browser’s cookie beside the code');
    assert.equal(await finish({ cookie: both }), 200);
    assert.equal(await finish({ cookie }), 410, 'once');

    const t = await h.call('POST', '/api/labs/upload-permission/start', LASTING);
    h.later(11 * 60 * 1000);
    assert.equal(await where(new URL(t.body.url).searchParams.get('state'), { cookie: t.headers.get('set-cookie').split(';')[0] }), '/live/?allow=expired');
  } finally { await h.close(); }
});

test('refusals: who may ask, another data centre, no to Zoho', async () => {
  const h = await app({ zoho: { apiDomain: 'https://www.zohoapis.eu' } });
  try {
    const start = (o) => h.call('POST', '/api/labs/upload-permission/start', { ...LASTING, ...o });
    assert.equal((await start({ as: '' })).status, 401);
    assert.equal((await start({ as: 'out@other.example' })).body.code, 'labs_domain');
    assert.equal((await start({ headers: {} })).status, 403, 'not from our page');
    assert.equal((await start({ as: 'vic@example.com' })).body.code, 'not_connected');
    const other = await h.allow();
    assert.equal(other.body.code, 'other_account');
    assert.equal((h.fake.data.LabUploadPermission || []).length, 0);
    const no = await h.allow('ada@example.com', { error: 'access_denied' });
    assert.equal(no.back.headers.get('location'), '/live/?allow=declined');
  } finally { await h.close(); }
  const bare = await app({ env: { ...ENV, LAB_ORIGIN: '' } });
  try { assert.equal((await bare.call('POST', '/api/labs/upload-permission/start', LASTING)).body.code, 'not_configured'); } finally { await bare.close(); }
});

test('the three steps can each meet another server', async () => {
  const h = await app();
  try {
    const two = await h.server(), three = await h.server();
    const s = await h.call('POST', '/api/labs/upload-permission/start', LASTING);
    const state = new URL(s.body.url).searchParams.get('state'), cookie = s.headers.get('set-cookie').split(';')[0];
    const back = await h.call('GET', CALLBACK + '?state=' + state + '&code=the-code&location=in&accounts-server=https%3A%2F%2Faccounts.zoho.in', { headers: {}, cookie, on: two });
    assert.equal(back.headers.get('location'), '/live/?allow=finish');
    assert.equal((await h.call('POST', '/api/labs/upload-permission/finish', { cookie: withCode(cookie, back), on: three })).status, 200);
  } finally { await h.close(); }
});
