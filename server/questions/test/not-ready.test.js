'use strict';
// AS4: no memory fallback in Production. A table or column the Data Store does not have answers 503 {code: 'not_ready'} and nothing is reported saved.
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables, isUnknownColumn, isUnknownTable } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const { makeLib, OPTIONAL_READS } = require('../appsail/libstore');
const { SCHEMA } = require('../appsail/schema');
const { fakeBackend } = require('./helpers-lib');

process.env.CONNECTIONS_KEY = Buffer.alloc(32, 7).toString('base64');
const ADA = 'ada@x.org';
const sha = (s) => crypto.createHash('sha256').update(String(s)).digest('hex');
const TOKEN = sha('mac-token');

async function app({ missingColumns = {}, missing = [], env = {} } = {}) {
  const fake = makeFakeDatastore({ missingColumns, missing });
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = { fake, store, broken: false };
  // `broken`: from now on the Data Store lacks a column of every table that is written.
  const real = { insert: store.lib.insert, update: store.lib.update };
  const gone = () => Object.assign(new Error('Invalid column name x'), { missingTable: true });
  store.lib.insert = async (...a) => { if (h.broken) throw gone(); return real.insert(...a); };
  store.lib.update = async (...a) => { if (h.broken) throw gone(); return real.update(...a); };
  const lookup = async (req) => (req.headers['x-test-user'] ? { user_id: '1001', email_id: String(req.headers['x-test-user']), first_name: 'Ada' } : null);
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req) });
  h.app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test', ...env } });
  const server = http.createServer(h.app.handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const url = 'http://127.0.0.1:' + server.address().port;
  h.call = async (method, p, { body, headers = {}, production = true } = {}) => {
    const res = await fetch(url + p, { method, headers: { 'content-type': 'application/json', ...(production ? { 'x-zc-environment': 'Production' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    const text = await res.text();
    let json = null; try { json = JSON.parse(text); } catch (_) { /* not JSON */ }
    return { status: res.status, body: json, text };
  };
  h.web = (method, p, body, o) => h.call(method, p, { body, headers: { 'x-test-user': ADA, 'x-greenroom': '1' }, ...o });
  h.stop = async () => { h.app.stop(); server.closeAllConnections(); await new Promise((r) => server.close(r)); };
  return h;
}

test('a dropped column: every write route answers 503 not_ready in Production; reads still work', async () => {
  const h = await app();
  try {
    const made = await h.web('POST', '/api/library/sessions/schedule', { title: 'Later', plannedAt: Date.now() + 3600000, mode: 'stage' });
    assert.ok(made.status < 300, made.text);
    const id = made.body.session.id;
    const linked = await h.call('POST', '/api/account/link', { body: { name: 'Mac' } });
    h.broken = true;
    const writes = [
      ['POST', '/api/library/sessions/schedule', { title: 'Again', plannedAt: Date.now() + 7200000, mode: 'stage' }],
      ['PATCH', '/api/library/sessions/' + id, { title: 'New name', baseRev: 0 }],
      ['POST', '/api/library/sessions/' + id + '/invites', { email: 'bo@x.org', role: 'presenter' }],
      ['POST', '/api/library/sessions/' + id + '/share', { email: 'bo@x.org' }],
      ['POST', '/api/library/sessions/' + id + '/video', { youtube: 'dQw4w9WgXcQ' }],
      ['POST', '/api/library/sessions/' + id + '/cancel', {}],
      ['POST', '/api/account/link/' + linked.body.deviceCode + '/approve', {}],
      ['PUT', '/api/account/connections/zoom/own-app', { fields: { sdkClientId: 'a', sdkClientSecret: 'b' } }],
    ];
    const answers = [];
    for (const [method, p, body] of writes) answers.push([method + ' ' + p, await h.web(method, p, body)]);
    const bad = answers.filter(([, r]) => !(r.status === 503 && r.body && r.body.code === 'not_ready')).map(([p, r]) => p + ' → ' + r.status + ' ' + r.text);
    assert.deepEqual(bad, []);
    assert.equal((await h.web('GET', '/api/library/sessions')).status, 200);
  } finally { await h.stop(); }
});

test('Development keeps the memory fallback', async () => {
  const h = await app();
  try {
    h.broken = true;
    const r = await h.web('POST', '/api/library/sessions/schedule', { title: 'Later', plannedAt: Date.now() + 3600000, mode: 'stage' }, { production: false });
    assert.ok(r.status < 300, r.text);
  } finally { await h.stop(); }
});

test('strict lib: writes throw, core reads throw, optional reads are empty, OwnerNudge stays in memory', async () => {
  const marks = [];
  const lib = makeLib({ backend: fakeBackend({ missing: ['LibSession', 'LibRender', 'OwnerNudge'] }), strict: true, onNotReady: (w) => marks.push(w), warn: () => {} });
  await assert.rejects(lib.insert('LibSession', { code: '' }), { status: 503, code: 'not_ready' });
  await assert.rejects(lib.update('LibSession', '1', { title: 't' }), { code: 'not_ready' });
  await assert.rejects(lib.select('LibSession', {}), { code: 'not_ready' });
  assert.ok(OPTIONAL_READS.has('LibRender'));
  assert.deepEqual(await lib.select('LibRender', {}), []);
  assert.equal((await lib.insert('OwnerNudge', { session: 's', at: 1 })).stored, 'memory');
  assert.deepEqual(marks, [true, true, false]);
});

test('a bad value is not a missing column or table; a missing one still is', () => {
  for (const message of ['Invalid value for column title', 'invalid input value for column name', 'Value for column title is too long', 'Column size exceeds the maximum length', 'INVALID_COLUMN_VALUE', 'Invalid data type for column ended in table LibSession', 'Duplicate value for unique column code']) {
    assert.equal(isUnknownColumn({ message }), false, message); assert.equal(isUnknownTable({ message }), false, message);
  }
  for (const message of ['Invalid column name mode', 'Unknown column mode', 'INVALID_COLUMN', 'column mode does not exist', 'No such column']) assert.equal(isUnknownColumn({ message }), true, message);
  assert.equal(isUnknownTable({ message: 'No such table LibRender' }), true);
});

test('schema.js: every table the server knows is declared, and every literal row the code writes uses declared columns', () => {
  const dir = path.join(__dirname, '../appsail');
  const store = fs.readFileSync(path.join(dir, 'store.js'), 'utf8');
  const tables = /const LIB_TABLES = \[([^\]]+)\]/.exec(store)[1].match(/\w+/g).concat([...store.matchAll(/(?:table\(|\.insert\(|\.update\(|\.scan\()'(\w+)'/g)].map((m) => m[1]));
  assert.deepEqual([...new Set(tables)].filter((t) => !SCHEMA[t]), []);
  const unknown = [];
  for (const file of fs.readdirSync(dir).filter((f) => f.endsWith('.js'))) {
    const src = fs.readFileSync(path.join(dir, file), 'utf8');
    for (const m of src.matchAll(/(?:\.insert\('(\w+)', |\.update\('(\w+)', [^,{()]+, |table\('(\w+)'\)\.(?:insert|update)Row\()\{/g)) {
      const table = m[1] || m[2] || m[3];
      // The top-level keys of the object that starts here.
      let depth = 1, i = m.index + m[0].length, top = '';
      for (; i < src.length && depth; i++) {
        const c = src[i];
        if ('{[('.includes(c)) depth++; else if ('}])'.includes(c)) depth--; else if (depth === 1) top += c;
        if (depth === 2 && '{[('.includes(c)) top += '_';
      }
      for (const part of top.split(',')) {
        const key = /^\s*([A-Za-z_]\w*)\s*(?::|$)/.exec(part);
        if (key && key[1] !== 'ROWID' && !(SCHEMA[table] || []).includes(key[1])) unknown.push(file + ' ' + table + '.' + key[1]);
      }
    }
  }
  assert.deepEqual(unknown, []);
});

test('the schema route: ops token only; lists what is missing', async () => {
  const h = await app({ env: { OPS_TOKEN: 'ops-secret' }, missing: ['LibRender'], missingColumns: { LibSession: ['session_key'], CrewInvite: ['mail_state'] } });
  try {
    assert.equal((await h.call('GET', '/api/internal/schema')).status, 403);
    assert.equal((await h.call('GET', '/api/internal/schema', { headers: { authorization: 'Bearer nope' } })).status, 403);
    const r = await h.call('GET', '/api/internal/schema', { headers: { authorization: 'Bearer ops-secret' } });
    assert.equal(r.status, 200);
    assert.deepEqual(r.body, { production: true, ok: false, missingTables: ['LibRender'], missingColumns: { LibSession: ['session_key'], CrewInvite: ['mail_state'] }, unchecked: [] });
  } finally { await h.stop(); }
  const off = await app();
  try { assert.equal((await off.call('GET', '/api/internal/schema')).status, 404); } finally { await off.stop(); }
});
