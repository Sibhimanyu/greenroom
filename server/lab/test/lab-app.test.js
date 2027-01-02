'use strict';
// Lab's app as served (appsail/lab-app.js): what it mounts and what it does not, the pages, the store, and the scheduled purge.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const http = require('node:http');
const path = require('node:path');
const { makeLabApp } = require('../appsail/lab-app');
const { makeStore, LIB_TABLES } = require('../appsail/store');
const { makeTables } = require('../appsail/tables');
const { makeAuth, sha } = require('../appsail/auth');
const SR = require('../appsail/static-rules');
const { makeFakeDatastore } = require('../../questions/test/fake-datastore');
const { fakeDrive, contents } = require('./helpers-lab');

const IDS = { 'ada@x.org': '1', 'vic@x.org': '3' };
const APP = path.join(__dirname, '..', 'appsail');
const ENV = { PURGE_SECRET: 'sweep', ZOHO_CLIENT_SECRET: 'test-secret', GREENROOM_ORIGIN: 'https://greenroom.example', LAB_ORIGIN: 'https://lab.example', LAB_EMAIL_DOMAINS: 'x.org' };
const TOKEN = 'a'.repeat(64);

// The app over the real store (the copy build.sh made) and a fake Data Store, so the tables it names are the ones Catalyst would be asked for.
async function app(env = ENV) {
  const fake = makeFakeDatastore({ tables: { DeviceLink: [{ user_id: '1', email: 'ada@x.org', user_name: 'Ada', name: 'Mac', token_hash: sha(TOKEN), created: 1, last_seen: 1 }] } });
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const lookup = async (req) => (IDS[req.headers['x-test-user']] ? { user_id: IDS[req.headers['x-test-user']], email_id: req.headers['x-test-user'], first_name: 'P' } : null);
  let lib = null;
  const auth = makeAuth({ lookup, libFor: (req) => lib(req) });
  const drive = fakeDrive();
  drive.put('PKGFOLDER1', contents());
  const made = makeLabApp({ storeFor: () => store, auth, env, fetch: drive.fetch });
  lib = made.modules.libFor;
  made.modules.workdrive.tokenFor = drive.workdrive.tokenFor;
  const server = http.createServer(made.handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const h = { fake, drive };
  h.call = async (method, url, { as = 'ada@x.org', body, headers = { 'x-greenroom': '1' } } = {}) => {
    const res = await globalThis.fetch('http://127.0.0.1:' + server.address().port + url, { method, redirect: 'manual', headers: { 'x-test-user': as, ...(body ? { 'content-type': 'application/json' } : {}), ...headers }, body: body ? JSON.stringify(body) : undefined });
    const text = await res.text();
    let json = null; try { json = JSON.parse(text); } catch (_) { /* a page or bytes */ }
    return { status: res.status, headers: res.headers, body: json, text };
  };
  h.close = async () => { server.closeAllConnections(); await new Promise((r) => server.close(r)); };
  return h;
}

test('an app older than the server works with is told to update; with no minimum none is', async () => {
  const h = await app({ ...ENV, MIN_LAB_APP_VERSION: '0.2.0' });
  const mac = (v) => ({ authorization: 'Bearer ' + TOKEN, ...(v === undefined ? {} : { 'x-greenroom-lab': v }) });
  try {
    for (const old of ['0.1.9', '0', 'junk']) {
      const r = await h.call('GET', '/api/lab/sessions', { as: '', headers: mac(old) });
      assert.deepEqual([r.status, r.body.error, r.body.minVersion], [426, 'lab_update_required', '0.2.0'], old);
    }
    for (const fine of ['0.2', '0.2.0', '0.10.0', '1.0', undefined]) {
      assert.notEqual((await h.call('GET', '/api/lab/sessions', { as: '', headers: mac(fine) })).status, 426, String(fine));
    }
  } finally { await h.close(); }
  const open = await app();
  try { assert.notEqual((await open.call('GET', '/api/lab/sessions', { as: '', headers: mac('0.0.1') })).status, 426); } finally { await open.close(); }
});

test('Lab’s sign-in links are kept apart from Greenroom’s in a cache both may share', async () => {
  const kept = new Map();
  const segment = { put: async (k, v) => { kept.set(k, v); }, get: async (k) => ({ cache_value: kept.get(k) ?? null }), delete: async (k) => { kept.delete(k); } };
  // The app's own sign-in, not the tests' one: it is what is given the cache.
  const fake = makeFakeDatastore({ tables: {} });
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const server = http.createServer(makeLabApp({ storeFor: () => store, env: { ...ENV, LIVE_CACHE_SEGMENT: segment } }).handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const at = 'http://127.0.0.1:' + server.address().port + '/api/account/link';
  try {
    const start = await (await globalThis.fetch(at, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"name":"Mac"}' })).json();
    assert.equal((await globalThis.fetch(`${at}/${start.deviceCode}`)).status, 200);
    assert.equal(kept.size, 2, 'the link and its code went to the shared cache');
    assert.deepEqual([...kept.keys()].filter((k) => !k.startsWith('lab:')), []);
  } finally { server.closeAllConnections(); await new Promise((r) => server.close(r)); }
});

test('from upload to playing to the scheduled purge, in Lab’s own tables', async () => {
  const h = await app();
  try {
    const mac = { authorization: 'Bearer ' + TOKEN, 'x-greenroom-lab': '0.1.8' };   // as the Mac sends it: no X-Greenroom-Version
    const made = await h.call('POST', '/api/lab/packages', { as: '', headers: mac, body: { key: 'k1', title: 'T' } });
    assert.equal(made.status, 200, made.text);
    const at = `/api/lab/sessions/${made.body.id}`;
    const listed = h.drive.folders.PKGFOLDER1.find((c) => c.name === 'greenroom-share.json');
    assert.equal((await h.call('POST', at + '/package/begin', { as: '', headers: mac, body: { folderId: 'PKGFOLDER1', totalBytes: 1 } })).status, 200);
    const commit = await h.call('POST', at + '/package/commit', { as: '', headers: mac, body: { folderId: 'PKGFOLDER1', files: [{ path: listed.name, id: listed.id, size: listed.size }] } });
    assert.equal(commit.status, 200, commit.text);
    assert.equal(h.fake.data.LabSession.length, 1);
    assert.equal(h.fake.data.LabPackage.length, 1);
    for (const t of ['LibSession', 'LibPackage', 'LibAccess', 'LibGrant']) assert.equal((h.fake.data[t] || []).length, 0, t);

    const list = await h.call('GET', '/api/lab/sessions');
    assert.equal(list.body.sessions.length, 1);
    assert.equal(list.headers.get('access-control-allow-origin'), null, 'no CORS');
    assert.equal((await h.call('GET', '/api/lab/sessions', { as: '' })).status, 401);
    const preview = await h.call('GET', at + '/preview');
    const bytes = await h.call('GET', preview.body.url, { as: '', headers: { range: 'bytes=0-' } });
    assert.deepEqual([bytes.status, bytes.text], [206, 'SCREENVIDEO']);
    const note = await h.call('GET', at + '/file?path=notes.jsonl');
    assert.deepEqual([note.status, note.headers.get('content-type'), note.text], [200, 'application/x-ndjson', '{"text":"a note"}\n']);

    await h.call('POST', at + '/trash', { body: {} });
    const purge = (headers, method = 'POST') => h.call(method, '/api/internal/lab-purge', { headers });
    assert.equal((await purge({})).status, 404);
    assert.equal((await purge({ 'x-purge-secret': 'wrong' })).status, 404);
    assert.equal((await purge({ 'x-purge-secret': 'sweep' }, 'GET')).status, 404);
    assert.deepEqual((await purge({ 'x-purge-secret': 'sweep' })).body, { purged: 0 }, 'not 30 days yet');
    h.fake.data.LabSession[0].trashed = new Date(Date.now() - 31 * 86400000).toISOString();
    assert.deepEqual((await purge({ 'x-purge-secret': 'sweep' })).body, { purged: 1 });
    assert.deepEqual(h.fake.data.LabSession, []);
  } finally { await h.close(); }
});

test('what is mounted: sign-in, what the Share dialog asks, health; nothing else of Greenroom', async () => {
  const h = await app();
  try {
    assert.deepEqual((await h.call('GET', '/health', { as: '' })).body, { status: 'ok' });
    assert.equal((await h.call('GET', '/api/account/me')).body.email, 'ada@x.org');
    const mac = await h.call('GET', '/api/account/me', { as: '', headers: { authorization: 'Bearer ' + TOKEN } });
    assert.equal(mac.body.signedIn, true, 'a linked Mac’s token is accepted');
    assert.equal((await h.call('GET', '/api/workdrive/status')).status, 200);
    assert.equal((await h.call('GET', '/api/directory/search?q=vi')).status, 200);
    for (const [method, url] of [['GET', '/api/library/sessions'], ['GET', '/api/account/devices'], ['GET', '/api/workdrive/token'], ['POST', '/api/workdrive/disconnect'], ['POST', '/api/questions/session'], ['GET', '/api/lab/has'], ['GET', '/api/lab/nothing']]) {
      assert.equal((await h.call(method, url, { body: method === 'POST' ? {} : undefined })).status, 404, method + ' ' + url);
    }
    const connect = await h.call('GET', '/api/workdrive/connect?mail=1&tab=1&next=%2Fsession%2F');
    assert.deepEqual([connect.status, connect.headers.get('location')], [302, 'https://greenroom.example/api/workdrive/connect?mail=1&tab=1']);
    const press = await h.call('POST', '/api/workdrive/connect', { body: { mail: true, tab: true, next: '/session/?id=1' } });
    assert.deepEqual(press.body, { url: 'https://greenroom.example/api/workdrive/connect?mail=1&tab=1' });
    assert.equal((await h.call('POST', '/api/workdrive/connect', { as: '', body: {} })).status, 401);
    assert.equal((await h.call('POST', '/api/workdrive/connect', { headers: {}, body: {} })).status, 403);
    for (const url of ['/app/account', '/app/account/']) assert.equal((await h.call('GET', url)).headers.get('location'), 'https://greenroom.example/app/account/');
  } finally { await h.close(); }
  const bare = await app({ ZOHO_CLIENT_SECRET: 'test-secret' });
  try {
    assert.equal((await bare.call('GET', '/app/account/')).status, 404, 'no Greenroom address set: nowhere to send');
    assert.equal((await bare.call('POST', '/api/internal/lab-purge', { headers: { 'x-purge-secret': '' } })).status, 404);
  } finally { await bare.close(); }
});

test('the pages: each address, its headers, every file it names, and no HTML from data', async () => {
  const h = await app();
  try {
    for (const url of ['/', '/session/?id=1', '/deleted/', '/app/', '/app/signin/', '/app/link/']) {
      const page = await h.call('GET', url, { as: '' });
      assert.equal(page.status, 200, url);
      assert.match(page.headers.get('content-security-policy'), /frame-ancestors 'none'/, url);
      assert.ok(!/<script(?![^>]*\ssrc=)[^>]*>/.test(page.text), url + ': no inline script');
      for (const [, ref] of page.text.matchAll(/(?:src|href)="(\/[^"]+\.(?:js|css|svg|webp)(?:\?v=\d)?)"/g)) assert.equal((await h.call('GET', ref, { as: '' })).status, 200, url + ' names ' + ref);
    }
    assert.equal((await h.call('GET', '/app/fonts/mona-sans.woff2', { as: '' })).status, 200);
    for (const [url, to] of [['/session?id=7', '/session/?id=7'], ['/deleted', '/deleted/']]) assert.equal((await h.call('GET', url)).headers.get('location'), to);
    for (const url of ['/123456', '/rooms/', '/app/sessions/', '/ask/', '/../app.js', '/lab-app.js']) assert.equal((await h.call('GET', url)).status, 404, url);
  } finally { await h.close(); }
  const web = path.join(__dirname, '..', 'web');
  for (const f of ['frame.js', 'list.js', 'deleted.js', 'session/session.js', 'app/return.js', 'app/link/link.js']) assert.ok(!/innerHTML|insertAdjacentHTML|document\.write|eval\(/.test(fs.readFileSync(path.join(web, f), 'utf8')), f);
  assert.equal(SR.resolve('/session/').file, 'session/index.html');
});

test('the four table names are added to this app’s store, and the build holds only what is Lab’s or required', () => {
  for (const t of ['LabSession', 'LabPackage', 'LabAccess', 'LabGrant']) assert.ok(LIB_TABLES.includes(t), t);
  for (const f of ['server-app.js', 'core.js', 'cohost.js', 'stage.js', 'library.js', 'app-routes.js']) assert.ok(!fs.existsSync(path.join(APP, f)), f);
  const greenroom = fs.readFileSync(path.join(__dirname, '..', '..', 'questions', 'appsail', 'server-app.js'), 'utf8');
  assert.ok(!/require\('\.\/lab|\/api\/lab/.test(greenroom), 'Greenroom mounts nothing of Lab');
});

test('401 only for a token that is missing, revoked or not good; a sign-in check that fails is 503; no permission is 403 or 404', async () => {
  // Signed in with a token issued by Greenroom's own account service (server/questions), over the same Data Store.
  let down = false;
  const fake = makeFakeDatastore({ fail: (q) => (down && /FROM DeviceLink/.test(q) ? Object.assign(new Error('socket hang up'), { statusCode: 500 }) : null) });
  const tables = () => makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} });
  const clock = { now: Date.now() };
  const greenroomStore = require('../../questions/appsail/store').makeStore(tables());
  const greenroomLib = require('../../questions/appsail/libstore').makeLib({ backend: greenroomStore.lib });
  const greenroom = require('../../questions/appsail/auth').makeAuth({ lookup: async (req) => req.user || null, libFor: () => greenroomLib, clock: () => clock.now });
  const account = (method, path, req, body) => greenroom.handle({ method, path, req, headers: req.headers, body });
  const link = async (email, id) => {
    const user = { user_id: id, email_id: email, first_name: 'P' };
    const start = (await account('POST', '/api/account/link', { headers: {} }, { name: 'Lab on a Mac' })).body;
    await account('POST', `/api/account/link/${start.deviceCode}/approve`, { headers: { 'x-greenroom': '1' }, user });
    return (await account('GET', `/api/account/link/${start.deviceCode}`, { headers: {} })).body.token;
  };
  const ada = await link('ada@x.org', '1'), vic = await link('vic@x.org', '3');

  const store = makeStore(tables());
  const made = makeLabApp({ storeFor: () => store, env: ENV, clock: () => clock.now });
  const server = http.createServer(made.handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const call = async (method, url, token, body) => {
    const res = await globalThis.fetch('http://127.0.0.1:' + server.address().port + url, { method, headers: { 'x-greenroom-lab': '0.1.9', ...(token ? { authorization: 'Bearer ' + token } : {}) }, body: body ? JSON.stringify(body) : undefined });
    return { status: res.status, body: await res.json() };
  };
  try {
    const up = await call('POST', '/api/lab/packages', ada, { key: 'k', title: 'T' });
    assert.equal(up.status, 200, JSON.stringify(up.body));
    assert.equal((await call('GET', '/api/account/me', ada)).body.email, 'ada@x.org');
    const at = `/api/lab/sessions/${up.body.id}`;

    assert.equal((await call('GET', '/api/lab/sessions')).status, 401, 'no token');
    assert.equal((await call('GET', '/api/lab/sessions', 'b'.repeat(64))).status, 401, 'a token nobody issued');
    assert.equal((await call('GET', '/api/lab/sessions', 'junk')).status, 401);

    assert.equal((await call('GET', at, vic)).status, 404, 'not shared with them');
    assert.equal((await call('POST', `${at}/share`, ada, { email: 'vic@x.org', role: 'view' })).status, 200);
    assert.equal((await call('PATCH', at, vic, { title: 'mine', baseRev: 0 })).status, 403);
    assert.equal((await call('POST', `${at}/trash`, vic, {})).status, 403);

    // The sign-in check cannot be made (and the minute of memory for good tokens has passed).
    down = true; clock.now += 2 * 60 * 1000;
    for (const url of ['/api/lab/sessions', '/api/lab/packages', '/api/account/me', '/api/workdrive/status', '/api/directory/search?q=a']) assert.equal((await call('GET', url, ada)).status, 503, url);
    assert.equal((await call('POST', '/api/lab/packages', ada, { key: 'k2' })).status, 503);
    down = false;
    assert.equal((await call('GET', '/api/lab/sessions', ada)).status, 200, 'and signed in again as soon as it works');

    // Revoked on Greenroom's side: this app forgets the token within a minute.
    await greenroom.handle({ method: 'POST', path: '/api/account/devices/current/revoke', req: { headers: { authorization: 'Bearer ' + ada } } });
    clock.now += 2 * 60 * 1000;
    assert.equal((await call('GET', '/api/lab/sessions', ada)).status, 401);
  } finally { server.closeAllConnections(); await new Promise((r) => server.close(r)); }
});
