'use strict';
// The /app/ pages of accounts.md A3 and A7 (link, session), their addresses and headers, and the library store's memory fallback.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const SR = require('../appsail/static-rules');
const S = require('../../short-link/site/shared/signin.js');
const { makeLib, makeMemory } = require('../appsail/libstore');

const SITE = path.join(__dirname, '..', '..', 'short-link', 'site');

test('the link and session pages resolve, a folder without its slash is redirected, and they carry the strict policy', () => {
  assert.equal(SR.resolve('/app/link/').file, 'app/link/index.html');
  assert.equal(SR.resolve('/app/session/').file, 'app/session/index.html');
  assert.deepEqual(SR.resolve('/app/link'), { redirect: '/app/link/', status: 301 });
  assert.deepEqual(SR.resolve('/app/session'), { redirect: '/app/session/', status: 301 });
  assert.ok(SR.resolve('/app/link/link.js'));
  assert.ok(SR.extraHeaders('app/session/index.html')['Content-Security-Policy']);
  assert.match(SR.APP_CSP, /frame-src 'self' https:\/\/www\.youtube-nocookie\.com https:\/\/www\.youtube\.com /, 'the video frame');
  assert.match(SR.APP_CSP, /script-src 'self' https:\/\/static\.zohocdn\.com https:\/\/www\.youtube\.com https:\/\/heresay-sibhi\.web\.app;/, 'the player API and Heresay, nothing else new');
  assert.match(SR.APP_CSP, /img-src 'self' data: blob: https:\/\/static\.zohocdn\.com https:\/\/i\.ytimg\.com https:\/\/heresay-sibhi\.web\.app https:\/\/contacts\.zoho\.com https:\/\/contacts\.zoho\.in[^;]*;/, 'video thumbnails and Heresay');
  assert.match(SR.APP_CSP, /media-src 'self';/, 'the cloud video plays from this server only');
  assert.doesNotMatch(SR.APP_CSP, /default-src[^;]*(\*|http)/);
  assert.match(SR.APP_CSP, /frame-ancestors 'none'/);
  for (const dir of ['/app/', '/app/sessions/', '/app/shared/', '/app/account/', '/app/signin/']) assert.ok(SR.extraHeaders(SR.resolve(dir).file)['Content-Security-Policy'], dir);
  for (const dir of ['/app/sessions', '/app/shared', '/app/account']) assert.deepEqual(SR.resolve(dir), { redirect: dir + '/', status: 301 });
});

test('the pages load only their own scripts and never write HTML from data', () => {
  const pages = [['app/link', ['link/link.js']], ['app/session', ['session/session.js', 'session/timeline.js', 'shell.js']], ['app/account', ['account/account.js']], ['app/sessions', ['list.js']], ['app/shared', ['list.js']], ['app/lab', ['lab/lab.js']], ['app/lab/session', ['lab/session/session.js', 'share-dialog.js']], ['app', ['app.js', 'demo.js', 'rules.js']], ['app/signin', ['signin/signin.js']]];
  for (const [dir, js] of pages) {
    const html = fs.readFileSync(path.join(SITE, dir, 'index.html'), 'utf8');
    assert.ok(html.includes('/shared/signin.js'));
    assert.ok(!/<script(?![^>]*\ssrc=)[^>]*>/.test(html), dir + ' has no inline script (the policy forbids it)');
    assert.ok(!/Back to Greenroom/i.test(html), dir + ': this is Greenroom, nothing says "Back to Greenroom"');
    for (const f of js) {
      const code = fs.readFileSync(path.join(SITE, 'app', f), 'utf8');
      assert.ok(!/innerHTML|insertAdjacentHTML|document\.write|eval\(/.test(code), f + ' builds text nodes only');
      assert.ok(!/Back to Greenroom/i.test(code), f);
    }
  }
  for (const f of ['app.css']) assert.ok(!/#78C000/i.test(fs.readFileSync(path.join(SITE, 'app', f), 'utf8').split('\n').filter((l) => /color\s*:/.test(l) && !/background|border|fill/.test(l)).join('\n')), 'lime is a fill, never text');
});

test('the page helpers: the API header, the clock and the date', () => {
  assert.equal(S.clock(75), '1:15');
  assert.equal(S.clock(-3), '0:00');
  assert.equal(S.clock('x'), '0:00');
  assert.equal(S.when(0), '');
  assert.ok(S.when(1_700_000_000_000).length > 6);
  assert.ok(/X-Greenroom/.test(fs.readFileSync(path.join(SITE, 'shared', 'signin.js'), 'utf8')), 'every page call sends the header the server asks for');
  assert.equal(S.safeNext('/app/link?d=' + 'a'.repeat(40)), '/app/link?d=' + 'a'.repeat(40), 'the link page can come back to itself after sign-in');
});

test('libstore: rows go to the Data Store when it has the table, to memory when it does not, and both are read', async () => {
  const calls = [];
  let has = false;
  const backend = {
    async insert(t, r) { calls.push(['insert', t]); if (!has) throw Object.assign(new Error('INVALID_TABLE'), { missingTable: true }); return '7'; },
    async select(t) { calls.push(['select', t]); if (!has) throw Object.assign(new Error('INVALID_TABLE'), { missingTable: true }); return [{ id: '7', k: 'a' }]; },
    async update(t, id) { calls.push(['update', id]); }, async remove(t, id) { calls.push(['remove', id]); },
  };
  const warned = [];
  const lib = makeLib({ backend, memory: makeMemory(), warn: (t) => warned.push(t) });
  const a = await lib.insert('LibAccess', { k: 'a' });
  assert.deepEqual([a.stored, /^m\d+$/.test(a.id)], ['memory', true]);
  await lib.insert('LibAccess', { k: 'b' });
  assert.deepEqual(warned, ['LibAccess'], 'said once');
  assert.deepEqual((await lib.select('LibAccess', { k: 'a' })).map((r) => r.id), [a.id]);
  await lib.update('LibAccess', a.id, { k: 'z' });
  assert.equal((await lib.select('LibAccess', { k: 'z' })).length, 1);
  await lib.remove('LibAccess', a.id);
  assert.equal((await lib.select('LibAccess', { k: 'z' })).length, 0);
  assert.ok(!calls.some(([c]) => c === 'update' || c === 'remove'), 'a memory row never reaches the Data Store');
  has = true;
  const b = await lib.insert('LibAccess', { k: 'c' });
  assert.deepEqual([b.id, b.stored], ['7', 'datastore']);
  assert.deepEqual((await lib.select('LibAccess', { k: 'a' })).map((r) => r.id), ['7', ], 'the Data Store rows, and the one memory row left');
});

test('libstore: a failure that is not a missing table is a failure', async () => {
  const lib = makeLib({ backend: { async insert() { throw new Error('network down'); }, async select() { throw new Error('network down'); } }, memory: makeMemory() });
  await assert.rejects(() => lib.insert('LibAccess', {}), /network down/);
  await assert.rejects(() => lib.select('LibAccess', {}), /network down/);
});
