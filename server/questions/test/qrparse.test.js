'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { parseQr, clean } = require('../../short-link/site/ask/qrparse.js');

const H = 'greenroom-50047860247.development.catalystappsail.in';

test('bare codes, with spaces or dashes', () => {
  assert.equal(parseQr('483920'), '483920');
  assert.equal(parseQr('  483920\n'), '483920');
  assert.equal(parseQr('483 920'), '483920');
  assert.equal(parseQr('483-920'), '483920');
  assert.equal(parseQr('K7P2QM'), null);
});
test('this app URL: path, hash, query', () => {
  assert.equal(parseQr(`https://${H}/483920`, H), '483920');
  assert.equal(parseQr(`https://${H}/483920/`, H), '483920');
  assert.equal(parseQr(`https://${H}/#483920`, H), '483920');
  assert.equal(parseQr(`https://${H}/?c=483920`, H), '483920');
});
test('the page on onslate: /ask/ with hash or query, and a list of hosts', () => {
  const O = 'greenroom.onslate.in';
  assert.equal(parseQr(`https://${O}/ask/#483920`, [O, H]), '483920');
  assert.equal(parseQr(`https://${O}/ask/?c=483920`, [O, H]), '483920');
  assert.equal(parseQr(`https://${O}/ask/#483920`, O), '483920');
  assert.equal(parseQr(`https://${H}/483920`, [O, H]), '483920');
  assert.equal(parseQr(`https://${O}/ask/`, [O, H]), null);
  assert.equal(parseQr(`https://evil.example/ask/#483920`, [O, H]), null);
  assert.equal(parseQr(`https://${O}.evil.example/ask/#483920`, [O, H]), null);
});
test('another host is refused when a host is given', () => {
  assert.equal(parseQr('https://evil.example/483920', H), null);
  assert.equal(parseQr('https://evil.example/483920'), '483920');
});
test('anything else is refused', () => {
  for (const s of ['', null, undefined, 'hello', 'K7P2Q', '483920X', 'K7P20M', 'ILOVE1', 'javascript:alert(1)',
    `https://${H}/health`, `https://${H}/`, `https://${H}/?c=nope`, 'WIFI:S:x;T:WPA;P:y;;', 'x'.repeat(5000)]) {
    assert.equal(parseQr(s, H), null, String(s).slice(0, 30));
  }
});
test('clean keeps digits only, caps at six; group shows 483 920', () => {
  assert.equal(clean('48-39 2091'), '483920');
  assert.equal(clean('k7p2qm'), '72');
  assert.equal(require('../../short-link/site/ask/qrparse.js').group('483920'), '483 920');
  assert.equal(clean(null), '');
});

test('layoutFor: everyone sees -> Top/New and votes; private -> "Your questions", no order switch', () => {
  const { layoutFor, group } = require('../../short-link/site/ask/qrparse.js');
  assert.deepEqual([layoutFor(true).heading, layoutFor(true).showOrder, layoutFor(true).showVotes], ['Questions', true, true]);
  for (const off of [false, undefined, null]) {
    const l = layoutFor(off);
    assert.deepEqual([l.heading, l.showOrder, l.showVotes], ['Your questions', false, false]);
    assert.ok(!/class/i.test(JSON.stringify(l)));
  }
  assert.equal(group('483920'), '483 920');
});

test('joinLink uses the origin the page gives, production when none (never onslate); old onslate links still read', () => {
  const { joinLink, SITE_HOSTS, RETIRED_HOSTS, parseQr } = require('../../short-link/site/ask/qrparse.js');
  assert.equal(joinLink('483920'), 'https://greenroom.catalystappsail.in/ask/#483920');
  assert.ok(!SITE_HOSTS.some((h) => /onslate/.test(h)));
  assert.deepEqual(RETIRED_HOSTS, ['greenroom.onslate.in']);
  for (const u of ['https://greenroom.onslate.in/ask/#483920', 'https://greenroom.onslate.in/483920', 'https://greenroom.onslate.in/ask/?c=483920']) assert.equal(parseQr(u, SITE_HOSTS.concat(RETIRED_HOSTS)), '483920', u);
  assert.equal(joinLink('483 920', 'https://greenroom.catalystappsail.in'), 'https://greenroom.catalystappsail.in/ask/#483920');
  assert.equal(joinLink('483920', 'https://greenroom-50047860247.development.catalystappsail.in'), 'https://greenroom-50047860247.development.catalystappsail.in/ask/#483920');
  for (const h of SITE_HOSTS) {
    assert.equal(parseQr('https://' + h + '/ask/#483920', SITE_HOSTS), '483920', h);
    assert.equal(parseQr('https://' + h + '/483920', SITE_HOSTS), '483920', h);
    assert.equal(parseQr(joinLink('483920', 'https://' + h), SITE_HOSTS), '483920', h);
  }
  assert.equal(SITE_HOSTS.length, 2);
});
