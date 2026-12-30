'use strict';
// The web app shows light only while ROOMS_FRONT is on; the dark styles stay in the files and WEB_DARK=1 brings them back.
const test = require('node:test'), assert = require('node:assert'), fs = require('node:fs'), path = require('node:path'), http = require('node:http');
const Light = require('../appsail/light-only');
const { serveStatic } = require('../appsail/static');
const SITE = path.join(__dirname, '../../short-link/site');
const DARK = /prefers-color-scheme|light dark/;

test('it goes with the Rooms site, and one setting brings dark back', () => {
  assert.equal(Light.isOn({}), false);
  assert.equal(Light.isOn({ ROOMS_FRONT: '1' }), true);
  assert.equal(Light.isOn({ ROOMS_FRONT: '1', WEB_DARK: '1' }), false);
});

test('no page, style or script of the site can turn dark, and nothing else in it changes', () => {
  let dark = 0;
  for (const f of fs.readdirSync(SITE, { recursive: true }).map(String).filter(Light.handles)) {
    const was = fs.readFileSync(path.join(SITE, f), 'utf8'), is = Light.text(was);
    if (DARK.test(was)) dark++; else assert.equal(is, was, f);
    assert.doesNotMatch(is.replace(/\/\*[\s\S]*?\*\/|\/\/.*$/gm, ''), DARK, f);
  }
  assert.ok(dark > 10, 'the dark styles are still kept: ' + dark);
});

test('served light, with its own tag; without it every byte is as before', async (t) => {
  const server = http.createServer((req, res) => { const u = new URL(req.url, 'http://x'); serveStatic(req, res, u, SITE, { roomsFront: true, lightOnly: u.searchParams.has('light') }); });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => server.close());
  const get = (p, o) => fetch('http://127.0.0.1:' + server.address().port + p, o);
  for (const p of ['/rooms/', '/rooms/look.css', '/rooms/recording/', '/app/app.css', '/css/embeddediframe.css']) {
    const plain = await get(p), light = await get(p + '?light'), body = await light.text();
    assert.equal(light.status, 200, p);
    assert.equal(Number(light.headers.get('content-length')), Buffer.byteLength(body), p);
    const bare = (words) => words.replace(/\?v=[0-9a-f]{12}/g, '');   // a file's name follows what is sent (named.js)
    assert.equal(bare(body), bare(Light.text(await plain.text())), p);
    assert.notEqual(light.headers.get('etag'), plain.headers.get('etag'), p);
    assert.equal((await get(p + '?light', { headers: { 'If-None-Match': light.headers.get('etag') } })).status, 304, p);
    assert.equal((await get(p + '?light', { headers: { 'If-None-Match': plain.headers.get('etag') } })).status, 200, p);
  }
  const lost = await get('/no-such-page?light');
  assert.equal(lost.status, 404);
  assert.doesNotMatch(await lost.text(), DARK);
});
