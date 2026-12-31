'use strict';
// The old greenroom.onslate.in addresses and where redirect-site sends them (server/short-link/redirect-site/redirect.js).
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { slateTarget } = require('../../short-link/redirect-site/redirect.js');
const O = 'https://greenroom.catalystappsail.in';
const t = (p, s, h) => slateTarget(p, s || '', h || '');

test('old QR shapes keep path, query and hash', () => {
  assert.strictEqual(t('/ask/', '', '#483920'), O + '/ask/#483920');
  assert.strictEqual(t('/ask/', '?c=483920'), O + '/ask/?c=483920');
  assert.strictEqual(t('/present/', '', '#483920'), O + '/present/#483920');
  assert.strictEqual(t('/cohost/', '', '#483920'), O + '/cohost/#483920');
  assert.strictEqual(t('/', '?team=483920'), O + '/?team=483920');
  assert.strictEqual(t('/', '?c=483920'), O + '/?c=483920');
});

test('a bare six-digit path becomes /ask/#code; other numbers do not', () => {
  assert.strictEqual(t('/483920'), O + '/ask/#483920');
  assert.strictEqual(t('/483920/'), O + '/ask/#483920');
  assert.strictEqual(t('/48392'), O + '/48392');
});

test('old /?home=1 goes to /, other query parts stay', () => {
  assert.strictEqual(t('/', '?home=1'), O + '/');
  assert.strictEqual(t('/', '?home=1&c=483920'), O + '/?c=483920');
});

test('a trailing index.html is dropped', () => {
  assert.strictEqual(t('/present/index.html', '', '#1'), O + '/present/#1');
  assert.strictEqual(t('/index.html'), O + '/');
});

test('every other old path keeps path, query and hash (/m/..., /hop/, /app/, assets)', () => {
  assert.strictEqual(t('/m/abc123', '?x=1', '#y'), O + '/m/abc123?x=1#y');
  assert.strictEqual(t('/hop/', '', '#483920'), O + '/hop/#483920');
  assert.strictEqual(t('/app/signin/'), O + '/app/signin/');
  assert.strictEqual(t('/ask/ask.css'), O + '/ask/ask.css');
});

test('Slate serves only redirects: no stale page copy, and the config points at redirect-site', () => {
  const root = path.join(__dirname, '../../short-link');
  assert.strictEqual(JSON.parse(fs.readFileSync(path.join(root, 'catalyst.json'), 'utf8')).slate[0].source, 'redirect-site');
  const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)]));
  for (const f of walk(path.join(root, 'redirect-site'))) {
    const body = fs.readFileSync(f, 'utf8');
    if (/\.(js|html|css)$/.test(f)) assert.ok(body.length < 3000, f + ' is bigger than a redirect stub');
  }
});

test('never leaves the AppSail production origin', () => {
  for (const p of ['//evil.com/x', '/\\evil.com', 'evil.com', '///evil.com', '', undefined]) {
    assert.ok(slateTarget(p, '', '').startsWith(O + '/'), String(p));
  }
  assert.strictEqual(t('//evil.com/x'), O + '/evil.com/x');
});

test('generated redirect-site files run the same function', () => {
  const root = path.join(__dirname, '../../short-link/redirect-site');
  for (const f of ['ask/page.js', 'present/present.js', 'shared/api.js', 'cohost/cohost.js']) {
    let went = null;
    const ctx = { location: { pathname: '/ask/', search: '?c=1', hash: '#483920', replace: (u) => { went = u; } } };
    vm.runInNewContext(fs.readFileSync(path.join(root, f), 'utf8'), ctx);
    assert.strictEqual(went, O + '/ask/?c=1#483920', f);
  }
  for (const f of ['index.html', 'ask/index.html', 'present/index.html', 'cohost/index.html', '404.html']) {
    const html = fs.readFileSync(path.join(root, f), 'utf8');
    assert.ok(html.includes('location.replace('), f);
    assert.ok(html.includes('<noscript><meta http-equiv="refresh"'), f);
  }
});
