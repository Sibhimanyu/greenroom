'use strict';
// The trial over a pretend Zoho: what it finds when the narrow permission is enough, and each way it can be refused.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const http = require('node:http');
const T = require('../appsail/upload-trial-rules');
const { makeHttp } = require('../appsail/upload-http');
const { app, UNIT, CHUNK, SECRETS } = require('./helpers-upload');

const logged = [];
for (const k of ['log', 'warn', 'error']) { const was = console[k]; console[k] = (...a) => { logged.push(a.join(' ')); was(...a); }; }

async function trial(options, body) {
  const h = await app(options);
  const a = await h.allow();
  assert.equal(a.status, 200, a.text);
  const res = await h.run(body);
  return { h, res, row: (step) => res.rows.find((r) => r.step === step), rows: (step) => res.rows.filter((r) => r.step === step) };
}
const clean = (res) => { assert.doesNotMatch(JSON.stringify(res), SECRETS); assert.doesNotMatch(logged.join('\n'), SECRETS); };
const left = (z) => [...z.files.values()].filter((f) => f.status === '1').map((f) => f.name);

test('the rules: codes, field names, expiry, junk made again from any place', () => {
  assert.equal(T.codeOf({ errors: [{ id: 'D9233', title: 'x' }] }), 'D9233');
  assert.equal(T.codeOf({ error: 'invalid_code' }), 'invalid_code');
  assert.equal(T.codeOf({ error: '1000.abc123.def' }), '');
  assert.equal(T.codeOf({ error: 'Chunk upload is not allowed for this file size' }), 'file_too_small');
  assert.deepEqual(T.keysOf({ data: { id: '1000.x', 'ada@example.com': 1, attributes: { name: 'n' } } }), ['data.id', 'data.attributes.name']);
  assert.equal(T.minutesLeft(String(1_700_000_600_000), 1_700_000_000_000), 10);
  assert.equal(T.minutesLeft('soon', 0), null);
  const whole = Buffer.concat([...T.pieces('s', 0, 200000)]);
  assert.deepEqual(Buffer.concat([...T.pieces('s', 70001, 140000)]), whole.subarray(70001, 140000));
  assert.deepEqual(T.hashes('s', 200000).sha256, crypto.createHash('sha256').update(whole).digest());
});

test('an early refusal is read although the body was not finished', async () => {
  const server = http.createServer((req, res) => { res.writeHead(401, { Connection: 'close' }); res.end('{"errors":[{"id":"X1"}]}'); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  try {
    const r = await makeHttp({ headStart: 100 })({ method: 'POST', url: 'http://127.0.0.1:' + server.address().port + '/', headers: { 'Content-Length': 64 * 1024 * 1024 }, body: T.pieces('s', 0, 64 * 1024 * 1024) });
    assert.equal(r.status, 401);
    assert.equal(T.codeOf(r.json), 'X1');
  } finally { server.closeAllConnections(); server.close(); }
});

test('success: the laptop only sends chunks, or does it all; the folder alone goes to the trash', async () => {
  const { h, res, row, rows } = await trial();
  try {
    assert.match(res.verdict.design, /^Server creates and commits.*could also do all/);
    assert.deepEqual(res.verdict.narrowCanAlso, ['createFolder']);
    assert.deepEqual([res.verdict.sameAccount, res.verdict.smallChunks, res.verdict.overwrite, res.verdict.mainStillWorks, res.verdict.folderTrashed], [true, true, false, true, true]);
    assert.equal(row('b progress').status, 401);
    assert.equal(row('a session 200 MiB').facts.chunkSize, CHUNK);
    assert.equal(row('a session 200 MiB').facts.expiresInMinutes, 1440);
    assert.deepEqual(rows('d main creates, narrow sends result')[0].facts, { sizeExpected: 2 * CHUNK + UNIT, ok: true });
    assert.equal(row('d main creates, narrow sends download').facts.sha256Matches, true);
    assert.deepEqual(row('d narrow does all info').facts.checksumMatches, ['md5']);
    assert.equal(row('c chunk 1 again').code, 'D9238');
    assert.equal(row('c chunk 2 first (out of order)').code, 'D9233');
    assert.equal(row('c commit early').status, 412);
    assert.equal(row('c commit again').status, 412);
    assert.equal(row('c session, same name (fail)').status, 409);
    assert.ok(row('total').facts.bytes <= 1400 * UNIT);
    // My Folders was listed once, by the narrow token, and only its status kept.
    assert.deepEqual(row('e list My Folders (status only)'), { at: row('e list My Folders (status only)').at, step: 'e list My Folders (status only)', who: 'narrow', status: 401, code: 'INVALID_OAUTHSCOPE', ms: row('e list My Folders (status only)').ms });
    assert.equal(h.z.seen.filter((c) => c.path.includes('ID-OF-MYFOLDERS')).length, 1);
    // Every change outside the upload calls names the trial folder or what is inside it.
    const made = [...h.z.files.values()].find((f) => f.name.startsWith('Greenroom Lab upload trial '));
    const trashes = h.z.seen.filter((c) => c.method === 'PATCH' && c.who === 'main');
    assert.deepEqual(trashes.map((c) => c.path), ['/workdrive/api/v1/files/' + made.id]);
    assert.equal(made.status, '51');
    assert.ok(left(h.z).includes('private.txt'));
    assert.equal(h.z.seen.filter((c) => c.method === 'DELETE' || c.path.includes('revoke')).length, 0);
    for (const c of h.z.seen.filter((x) => x.path === '/workdrive-api/v1/stream/upload' && x.method === 'POST')) assert.deepEqual([c.host, c.who, c.headers['x-streammode']], ['upload.zoho.in', 'narrow', '1']);
    assert.equal(h.trial.permission.has('1'), false, 'the narrow token is dropped');
    clean(res);
  } finally { await h.close(); }
});

test('a permission that can read, replace and share says so', async () => {
  const { h, res } = await trial({ zoho: { narrow: new Set(['upload', 'session', 'chunk', 'commit', 'mkdir', 'overwrite', 'list', 'read', 'download', 'link', 'copy', 'change']) } });
  try {
    assert.equal(res.verdict.overwrite, true);
    for (const k of ['listMyFolders', 'listFolder', 'readInfo', 'download', 'shareLink', 'rename', 'copy', 'move', 'trash', 'overwrite']) assert.ok(res.verdict.narrowCanAlso.includes(k), k);
    assert.doesNotMatch(JSON.stringify(res), /private\.txt|link\.example/);
    clean(res);
  } finally { await h.close(); }
});

test('the smaller permission: bytes only, nothing else', async () => {
  const h = await app({ zoho: { narrow: new Set(['chunk']), scope: 'ZohoFiles.files.CREATE', noSmallSessions: true } });
  try {
    const a = await h.allow('ada@example.com', {}, { kind: 'bytes' });
    assert.equal(new URL(a.start.body.url).searchParams.get('scope'), 'ZohoFiles.files.CREATE');
    const res = await h.run();
    assert.equal(res.verdict.design, 'Server creates and commits, the laptop only sends chunks (CR40)');
    assert.equal(res.verdict.smallStream, true);
    assert.deepEqual([res.verdict.narrowCanAlso, res.verdict.sameAccount, res.verdict.overwrite, res.verdict.folderTrashed], [[], null, false, true]);
    assert.deepEqual(res.rows.filter((r) => r.step === 'a smallest session').map((r) => [r.what, r.status]), [['40 MiB', 401], ['64 MiB', 200]]);
    clean(res);
  } finally { await h.close(); }
});

test('refused to create: the laptop only sends chunks', async () => {
  const { h, res } = await trial({ zoho: { narrow: new Set(['upload', 'chunk']) } });
  try {
    assert.equal(res.verdict.design, 'Server creates and commits, the laptop only sends chunks (CR40)');
    assert.equal(res.verdict.folderTrashed, true);
    clean(res);
  } finally { await h.close(); }
});

test('refused to send chunks, or everything: not possible', async () => {
  for (const narrow of [['upload', 'session', 'commit'], []]) {
    const { h, res } = await trial({ zoho: { narrow: new Set(narrow) } });
    try {
      assert.match(res.verdict.design, /^Not possible/, narrow.join());
      assert.equal(res.verdict.folderTrashed, true);
      clean(res);
    } finally { await h.close(); }
  }
});

test('another account in the same data centre is not taken as proven', async () => {
  const { h, res } = await trial({ zoho: { mainAccount: false, narrow: new Set() } });
  try {
    assert.equal(res.verdict.sameAccount, false);
    assert.match(res.verdict.design, /another Zoho account/);
  } finally { await h.close(); }
});

test('small sessions and small chunks refused', async () => {
  const { h, res, row } = await trial({ zoho: { noSmallSessions: true, strictChunks: true } });
  try {
    assert.deepEqual([row('a session 1 MiB').status, row('a session 1 MiB').code], [401, 'F6016']);
    assert.equal(row('a small file, one request').status, 200);
    assert.equal(res.verdict.smallChunks, false);
    clean(res);
  } finally { await h.close(); }
});

test('the wait: the old token is refused, a new one finishes the upload', async () => {
  const { h, res, row } = await trial({ zoho: { tokenLife: 60 * 60 * 1000 } }, { wait: true });
  try {
    assert.equal(row('g chunk 2 with the old token').code, 'INVALID_OAUTHTOKEN');
    assert.equal(row('g next chunk with a new token').status, 200);
    assert.equal(res.verdict.resumeAfterWait, true);
    assert.ok(row('g commit').at >= 70 * 60);
    assert.ok(row('total').facts.bytes <= 1400 * UNIT);
    clean(res);
  } finally { await h.close(); }
});

test('one run at a time, only its owner sees it or stops it, and Stop still cleans up', async () => {
  let wake;
  const h = await app({ connected: ['1', '3'], trial: { sleep: () => new Promise((r) => { wake = r; setTimeout(r, 1500).unref(); }) } });
  try {
    assert.equal((await h.call('POST', '/api/labs/upload-trial/run', { body: {} })).body.code, 'not_allowed');
    await h.allow();
    assert.equal((await h.call('POST', '/api/labs/upload-trial/run', { body: { wait: true } })).status, 200);
    while (!wake) await new Promise((r) => setTimeout(r, 20));
    assert.equal((await h.call('POST', '/api/labs/upload-trial/run', { body: {} })).body.code, 'busy');
    const theirs = (await h.call('GET', '/api/labs/upload-trial', { as: 'vic@example.com' })).body;
    assert.deepEqual([theirs.busy, theirs.running, theirs.results], [true, false, null]);
    assert.equal((await h.call('POST', '/api/labs/upload-trial/stop', { as: 'vic@example.com' })).status, 409);
    assert.equal((await h.call('POST', '/api/labs/upload-trial/stop')).status, 200);
    wake();
    await h.trial.idle();
    const res = (await h.call('GET', '/api/labs/upload-trial')).body.results;
    assert.ok(res.rows.some((r) => r.step === 'stop'));
    assert.equal(res.verdict.folderTrashed, true);
    assert.equal(h.trial.permission.has('1'), false);
    clean(res);
  } finally { await h.close(); }
});

test('a folder that could not be trashed is said', async () => {
  const { h, res } = await trial({ zoho: { noTrash: true } });
  try {
    assert.equal(res.verdict.folderTrashed, false);
    assert.ok(res.rows.some((r) => /NOT TRASHED.*Greenroom Lab upload trial /.test(r.what || '')));
  } finally { await h.close(); }
});

test('the main connection stopping is reported, and its row is not removed', async () => {
  const h = await app();
  try {
    await h.allow();
    h.z.mainRefresh = false;
    const res = await h.run();
    assert.equal(res.rows.find((r) => r.what === 'the main connection still renews after the second approval').code, 'invalid_code');
    assert.equal(h.fake.data.WorkDriveLink.length, 1);
    clean(res);
  } finally { await h.close(); }
});
