'use strict';
// The home page's pure parts (server/short-link/site/home/rules.js): which ways in a checked code allows, going straight in
// when there is one, and the hand-off note the next page reads. Run under node.
const test = require('node:test');
const assert = require('node:assert');
const H = require('../../short-link/site/home/rules.js');
const P = require('../../short-link/site/present/rules.js');
const C = require('../../short-link/site/cohost/rules.js');

test('an audience code allows Ask only, and goes straight there', () => {
  assert.deepStrictEqual(H.optionsFor('audience').map((o) => o.id), ['ask']);
  const n = H.next('audience', '483 920');
  assert.strictEqual(n.step, 'go');
  assert.strictEqual(n.path, '/ask/#483920');
});

test('a presenter code (and the old word team) goes straight to Present: no choice, no crew option', () => {
  for (const kind of ['presenter', 'team']) {
    const n = H.next(kind, '483920');
    assert.strictEqual(n.step, 'go');
    assert.strictEqual(n.path, '/present/#483920');
    assert.deepStrictEqual(H.optionsFor(kind).map((o) => o.id), ['present']);
  }
  assert.strictEqual(H.OPTIONS.cohost, undefined);
  assert.strictEqual(H.CREW_PATH, '/cohost/');
});

test('an unknown kind allows nothing', () => {
  for (const k of [undefined, '', 'host', null]) assert.strictEqual(H.next(k, '483920').step, 'none');
});

test('error words: rate limit, ended, not valid', () => {
  assert.match(H.errorFor(429, {}), /Too many/);
  assert.match(H.errorFor(404, { ended: true }), /ended/);
  assert.match(H.errorFor(404, {}), /not valid/);
});

test('a code in the address: ?team=, ?c= and #CODE; nothing otherwise', () => {
  assert.strictEqual(H.codeFromAddress('?team=483920', ''), '483920');
  assert.strictEqual(H.codeFromAddress('?c=483%20920', ''), '483920');
  assert.strictEqual(H.codeFromAddress('', '#483 920'), '483920');
  assert.strictEqual(H.codeFromAddress('?home=1', ''), '');
  assert.strictEqual(H.codeFromAddress('?team=4839', ''), '');
});

test('a code in a page address is checked: right kind passes, wrong kind or ended says so; the three copies agree', () => {
  for (const f of [H.codeProblem, P.codeProblem, C.codeProblem]) {
    assert.strictEqual(f('presenter', 200, { kind: 'presenter' }), '');
    assert.strictEqual(f('team', 200, { kind: 'team' }), '');
    assert.strictEqual(f('presenter', 200, { kind: 'team' }), '');   // the old word, read for one release
    assert.strictEqual(f('team', 200, { kind: 'presenter' }), '');
    assert.strictEqual(f('audience', 200, { kind: 'audience' }), '');
    assert.match(f('presenter', 200, { kind: 'audience' }), /asking questions/);
    assert.match(f('audience', 200, { kind: 'presenter' }), /for presenters/);
    assert.match(f('audience', 200, { kind: 'team' }), /for presenters/);
    assert.match(f('team', 404, { ended: true }), /ended/);
    assert.match(f('team', 404, {}), /not valid/);
    assert.match(f('team', 429, {}), /Too many/);
    assert.match(f('team', 0, null), /not valid/);
  }
});

test('a scanned Greenroom QR gives the code, whichever page it points at', () => {
  const base = 'https://greenroom.onslate.in';
  for (const u of ['/ask/#483920', '/present/#483920', '/cohost/#483920', '/?team=483920', '/?c=483920', '/#483920', '/483920', '/ask/?c=483920', '/ask/#483%20920', '/?team=483+920']) {
    assert.strictEqual(H.codeFromScan(base + u), '483920', u);
  }
  assert.strictEqual(H.codeFromScan('http://greenroom.onslate.in/ask/#012345'), '012345');
});

test('a scanned bare code works, with spaces or dashes', () => {
  assert.strictEqual(H.codeFromScan('483920'), '483920');
  assert.strictEqual(H.codeFromScan(' 483 920 '), '483920');
  assert.strictEqual(H.codeFromScan('483-920'), '483920');
});

test('a scan that is not a Greenroom code gives nothing', () => {
  for (const t of ['', null, undefined, '48392', '4839201', 'hello', 'https://example.com/ask/#483920', 'https://greenroom.onslate.in/',
    'https://greenroom.onslate.in/other/#483920', 'https://greenroom.onslate.in/ask/#48392', 'javascript:alert(1)', 'ftp://greenroom.onslate.in/#483920', 'x'.repeat(3000)]) {
    assert.strictEqual(H.codeFromScan(t), '', String(t).slice(0, 40));
  }
});

test('links on the AppSail production and development hosts are ours, like Slate', () => {
  for (const h of ['greenroom.catalystappsail.in', 'greenroom-50047860247.development.catalystappsail.in']) {
    for (const u of ['/483920', '/483920/', '/ask/#483920', '/present/#483920', '/cohost/#483920', '/?team=483920']) {
      assert.strictEqual(H.codeFromScan('https://' + h + u), '483920', h + u);
    }
    assert.strictEqual(H.codeFromScan('https://' + h + '/other/#483920'), '');
  }
  assert.strictEqual(H.codeFromScan('https://greenroom.catalystappsail.in.evil.example/483920'), '');
  assert.strictEqual(H.codeFromScan('https://other.catalystappsail.in/483920'), '', 'only our two apps');
  assert.strictEqual(H.codeFromScan('https://greenroom.catalystappsail.in/483920', ['x.example']), '483920');
});

test('the Present pick no longer mentions slide links', () => {
  assert.strictEqual(H.OPTIONS.present.line, 'Show your laptop on the audience screen, with audience questions on top.');
});

test('scanTarget: a present link goes straight there; an old cohost link goes to the crew page with no code; anything else just gives the code', () => {
  const base = 'https://greenroom.onslate.in';
  assert.deepStrictEqual(H.scanTarget(base + '/present/#205236'), { code: '205236', path: '/present/#205236' });
  assert.deepStrictEqual(H.scanTarget(base + '/cohost/#205236'), { code: '205236', path: '/cohost/' });
  assert.deepStrictEqual(H.scanTarget(base + '/present/#205%20236'), { code: '205236', path: '/present/#205236' });
  assert.deepStrictEqual(H.scanTarget(base + '/ask/#205236'), { code: '205236', path: null });
  assert.deepStrictEqual(H.scanTarget(base + '/?team=205236'), { code: '205236', path: null });
  assert.deepStrictEqual(H.scanTarget('205236'), { code: '205236', path: null });
  assert.deepStrictEqual(H.scanTarget('https://example.com/present/#205236'), { code: '', path: null });
  assert.deepStrictEqual(H.scanTarget('hello'), { code: '', path: null });
});

test('the avatar initials', () => {
  assert.strictEqual(H.initials('Ada Lovelace'), 'AL');
  assert.strictEqual(H.initials('', 'bo@x.org'), 'B');
  assert.strictEqual(H.initials('', ''), '?');
});
