'use strict';
// ROOMS_FRONT: with it on, a few old addresses show Rooms pages; without it every byte is as before, and no /api route
// reads it at all. The pages are walked by walk/rooms-front-walk.js.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path'), http = require('node:http');
const S = require('../appsail/static-rules');
const { serveStatic } = require('../appsail/static');
const F = require('../../short-link/site/rooms/front-rules.js');
const Named = require('../appsail/named');
const SITE = path.join(__dirname, '../../short-link/site');

const SWAPPED = [['/', 'home/front.html'], ['/index.html', 'home/front.html'], ['/app/', 'rooms/land/index.html'], ['/app/index.html', 'rooms/land/index.html'],
  ['/app/signin/', 'rooms/signin/index.html'], ['/app/link/', 'rooms/link/index.html']];

async function served(t, roomsFront) {
  const server = http.createServer((req, res) => serveStatic(req, res, new URL(req.url, 'http://x'), SITE, roomsFront === undefined ? undefined : { roomsFront }));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => server.close());
  return async (p) => {
    const res = await fetch('http://127.0.0.1:' + server.address().port + p, { redirect: 'manual' });
    const headers = Object.fromEntries(res.headers);
    for (const k of ['date', 'connection', 'keep-alive']) delete headers[k];
    return { status: res.status, headers, body: await res.text() };
  };
}

test('off: every address is served exactly as before', async (t) => {
  const plain = await served(t), off = await served(t, false);
  for (const [address] of SWAPPED.concat([['/app/link?d=x'], ['/app/session/?id=1'], ['/ask/'], ['/app']])) {
    assert.deepEqual(await off(address), await plain(address), address);
    if (address.endsWith('/')) assert.equal(S.resolve(address).file, (address.slice(1) + 'index.html'), address);
  }
});

test('on: the listed addresses show the Rooms page, the rest stay', async (t) => {
  const on = await served(t, true), off = await served(t, false);
  for (const [address, file] of SWAPPED) {
    assert.equal(S.resolve(address, true).file, file);
    const a = await on(address);
    assert.equal(a.status, 200, address);
    assert.equal(a.body, Named.sent(SITE, file, false).body.toString('utf8'), address);   // its files named (named.js)
  }
  for (const [address, to] of [['/app/sessions/', '/rooms/#recordings'], ['/app/sessions/?q=a', '/rooms/?q=a#recordings'], ['/app/shared/', '/rooms/#recordings'], ['/app/scheduled/', '/rooms/'], ['/app/planned/index.html', '/rooms/'], ['/app/account/?connected=1', '/rooms/account/?connected=1'], ['/app/deleted/', '/rooms/deleted/']]) {
    const a = await on(address);
    assert.deepEqual([a.status, a.headers.location], [302, to], address);
    assert.equal((await off(address)).status, 200, address);
  }
  for (const address of ['/app/session/?id=1', '/app/app.js', '/ask/', '/present/', '/cohost/', '/app/link?d=x']) assert.deepEqual(await on(address), await off(address), address);
});

test('where a sign-in ends', () => {
  for (const nowhere of [null, undefined, '', '/app/', '/app/index.html', '/app/?x=1', '/app/index.html?next=%2F']) assert.equal(F.dest(nowhere), '/rooms/', String(nowhere));
  for (const there of ['/rooms/setup/#new', '/app/session/?id=7', '/app/link?d=a', '/join/#t']) assert.equal(F.dest(there), there);
});

test('the Rooms pages that stand in lead nowhere into the old app', () => {
  for (const file of ['home/front.html', 'home/front.js', 'rooms/land/index.html', 'rooms/signin/index.html', 'rooms/link/index.html']) {
    const text = fs.readFileSync(path.join(SITE, file), 'utf8');
    for (const [, href] of text.matchAll(/href="(\/app\/[^"]*)"/g)) assert.match(href, /^\/app\/(signin|link|fonts)\b|\.css$/, file + ' ' + href);
    assert.doesNotMatch(text.replace(/<script[^>]*heresay[^>]*>/g, ''), /\b(Schedule|Stage|Sessions?|Studio)\b/, file);
  }
});

test('the recording and account pages: their decisions', () => {
  const L = require('../../short-link/site/rooms/library-rules.js');
  assert.equal(L.id('?id=m12&room=1'), 'm12');
  assert.equal(L.id('?id=<x>'), '');
  assert.equal(L.said('This session is live. Sessions stay.'), 'This recording is live. Recordings stay.');
  assert.equal(L.video({ youtubeId: 'abcdef12345' }), 'youtube');
  assert.equal(L.video({ hasPackage: true, cloud: { ready: true } }), 'cloud');
  assert.equal(L.video({}), 'none');
  assert.equal(L.serviceName({ id: 'zoom', name: 'Zoom' }), 'Meetings');
  assert.deepEqual(L.patch({ a: ' x ', b: '' }), { a: 'x' });
  assert.equal(L.email(' A@b.co '), 'a@b.co');
  assert.equal(L.email('nope'), '');
});
