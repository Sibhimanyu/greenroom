'use strict';
// Lab as the server serves it (server-app.js): the routes, the headers the Lab Mac sends, the scheduled purge, and what the schema check
// and the change feed say about Lab's tables.
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const { makeStore } = require('../appsail/store');
const { makeTables } = require('../appsail/tables');
const { makeSchemaCheck } = require('../appsail/schema-check');
const { SCHEMA } = require('../appsail/schema');
const CH = require('../appsail/change-rules');
const { makeFakeDatastore } = require('./fake-datastore');
const { fakeLib } = require('./helpers-lib');
const { contents } = require('./helpers-lab');

const IDS = { 'ada@x.org': '1', 'vic@x.org': '3' };

async function app() {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const { lib, backend } = fakeLib();
  const h = { backend };
  const lookup = async (req) => (IDS[req.headers['x-test-user']] ? { user_id: IDS[req.headers['x-test-user']], email_id: req.headers['x-test-user'], first_name: 'P' } : null);
  const auth = makeAuth({ lookup, libFor: () => lib });
  // The fake WorkDrive of helpers-lab, through the app's own fetch.
  const files = contents();
  const rows = Object.keys(files).filter((p) => !p.includes('/'));
  rows.push('web');
  const kids = { PKGFOLDER1: rows.map((n) => ({ id: n === 'web' ? 'WEBDIR' : 'F_' + n.replace(/\W/g, '_'), name: n, folder: n === 'web' })), WEBDIR: [{ id: 'SCREEN', name: 'Take 1 - This Mac.mp4' }] };
  const fetch = async (url) => {
    let m;
    if ((m = /\/files\/([^/?]+)\/files\?/.exec(url))) return new Response(JSON.stringify({ data: (kids[m[1]] || []).map((c) => ({ id: c.id, attributes: { name: c.name, is_folder: !!c.folder, storage_info: { size_in_bytes: 11 } } })) }));
    if (/\/v1\/workdrive\/download\/SCREEN$/.test(url)) return new Response('SCREENVIDEO', { headers: { 'content-length': '11' } });
    if ((m = /\/v1\/workdrive\/download\/(\w+)$/.exec(url))) return new Response(files[rows.find((n) => 'F_' + n.replace(/\W/g, '_') === m[1])] || '', {});
    return new Response('{"data":{}}');
  };
  h.app = makeApp({ storeFor: () => store, libFor: () => lib, auth, fetch, env: { MAIL_FROM: '', PURGE_SECRET: 'sweep', ZOHO_CLIENT_SECRET: 'test-secret' } });
  h.app.modules.workdrive.tokenFor = async () => ({ accessToken: 't', dc: 'in', api: 'https://wd.example', upload: 'https://up.example', download: 'https://dl.example' });
  const server = http.createServer(h.app.handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  h.call = async (method, path, { as = 'ada@x.org', body, headers = { 'x-greenroom': '1' } } = {}) => {
    const res = await globalThis.fetch('http://127.0.0.1:' + server.address().port + path, { method, headers: { 'x-test-user': as, ...(body ? { 'content-type': 'application/json' } : {}), ...headers }, body: body ? JSON.stringify(body) : undefined });
    const text = await res.text();
    let json = null; try { json = JSON.parse(text); } catch (_) { /* bytes */ }
    return { status: res.status, headers: res.headers, body: json, text };
  };
  h.close = async () => { h.app.stop(); server.closeAllConnections(); await new Promise((r) => server.close(r)); };
  return h;
}
const LAB_MAC = { authorization: 'Bearer unknown', 'x-greenroom-version': '0.1.8', 'x-greenroom-lab': '0.1.8' };

test('the routes, from upload to playing to the scheduled purge', async () => {
  const h = await app();
  try {
    const made = await h.call('POST', '/api/lab/packages', { headers: { 'x-greenroom': '1', 'x-greenroom-lab': '0.1.8' }, body: { key: 'k1', title: 'T' } });
    assert.equal(made.status, 200);
    const at = `/api/lab/sessions/${made.body.id}`;
    assert.equal((await h.call('POST', at + '/package/begin', { body: { folderId: 'PKGFOLDER1', totalBytes: 1 } })).status, 200);
    const commit = await h.call('POST', at + '/package/commit', { body: { folderId: 'PKGFOLDER1', files: [{ path: 'greenroom-share.json', id: 'F_greenroom_share_json', size: 11 }] } });
    assert.equal(commit.status, 200, commit.text);
    const list = await h.call('GET', '/api/lab/sessions');
    assert.equal(list.body.sessions.length, 1);
    assert.equal(list.headers.get('access-control-allow-origin'), null, 'no CORS: the session cookie is not offered to other origins');
    assert.deepEqual((await h.call('GET', '/api/library/sessions')).body.sessions, []);
    assert.equal((await h.call('GET', '/api/lab/sessions', { as: '' })).status, 401);
    assert.equal((await h.call('GET', '/api/lab/nothing')).status, 404);
    const preview = await h.call('GET', at + '/preview');
    const bytes = await h.call('GET', preview.body.url, { as: '', headers: { range: 'bytes=0-' } });
    assert.deepEqual([bytes.status, bytes.text], [206, 'SCREENVIDEO']);
    assert.equal((await h.call('GET', preview.body.url.replace('/api/lab/', '/api/library/'), { headers: { range: 'bytes=0-' } })).status, 403);
    const note = await h.call('GET', at + '/file?path=notes.jsonl');
    assert.deepEqual([note.status, note.headers.get('content-type'), note.text], [200, 'application/x-ndjson', '{"text":"a note"}\n']);
    await h.call('POST', at + '/trash', { body: {} });
    assert.equal((await h.call('POST', '/api/internal/library-purge', { headers: { 'x-purge-secret': 'sweep' } })).body.lab, undefined, 'not 30 days yet');
    h.backend.tables.LabSession[0].trashed = new Date(Date.now() - 31 * 86400000).toISOString();
    const purge = await h.call('POST', '/api/internal/library-purge', { headers: { 'x-purge-secret': 'sweep' } });
    assert.deepEqual([purge.body.ok, purge.body.lab], [true, 1]);
    assert.deepEqual(h.backend.tables.LabSession, []);
  } finally { await h.close(); }
});

test('as served: the Lab header opens no door, and elsewhere the minimum stands', async () => {
  const h = await app();
  try {
    assert.equal((await h.call('GET', '/api/lab/sessions', { as: '', headers: LAB_MAC })).status, 401, 'still has to sign in');
    assert.equal((await h.call('GET', '/api/account/me', { headers: LAB_MAC })).status === 426, false);
    assert.equal((await h.call('GET', '/api/library/sessions', { headers: LAB_MAC })).status, 426);
    assert.equal((await h.call('GET', '/api/lab/sessions', { headers: { authorization: 'Bearer unknown' } })).status, 426);
    assert.equal((await h.call('POST', '/api/lab/packages', { headers: { 'x-greenroom-lab': '0.1.8' }, body: { key: 'k' } })).status, 403, 'the header is not the page’s');
  } finally { await h.close(); }
});

test('Lab’s tables: missing ones leave the schema check ok, and writes to them tell no Greenroom page', async () => {
  const lab = ['LabSession', 'LabPackage', 'LabAccess', 'LabGrant'];
  const check = makeSchemaCheck({ env: {} });
  const r = await check.run({ columns: async (t) => (lab.includes(t) ? null : SCHEMA[t]) });
  assert.deepEqual([r.ok, r.missingTables, r.optionalTables], [true, [], lab]);
  const all = await check.run({ columns: async (t) => SCHEMA[t] });
  assert.deepEqual([all.ok, all.optionalTables], [true, undefined]);
  for (const [t, twin] of [['LabSession', 'LibSession'], ['LabPackage', 'LibPackage'], ['LabAccess', 'LibAccess'], ['LabGrant', 'LibGrant']]) {
    assert.deepEqual(SCHEMA[t], SCHEMA[twin]);
    assert.ok(CH.NO_TOPIC.includes(t));
    assert.deepEqual(await CH.resolve({ table: t, id: '1', kind: 'insert', rowOrPatch: { email: 'a@x.org', session: '1' } }, { select: async () => { throw new Error('read'); } }), []);
  }
});
