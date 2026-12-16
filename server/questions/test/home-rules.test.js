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

test('a team code allows Present and Co-host only, and shows the choice', () => {
  const n = H.next('team', '483920');
  assert.strictEqual(n.step, 'choose');
  assert.deepStrictEqual(n.options.map((o) => o.id), ['present', 'cohost']);
  assert.strictEqual(H.pathFor(H.OPTIONS.present, '483920'), '/present/#483920');
  assert.strictEqual(H.pathFor(H.OPTIONS.cohost, '483920'), '/cohost/#483920');
});

test('an unknown kind allows nothing', () => {
  for (const k of [undefined, '', 'host', null]) assert.strictEqual(H.next(k, '483920').step, 'none');
});

test('only Co-host needs a name', () => {
  assert.deepStrictEqual(Object.values(H.OPTIONS).filter((o) => o.needsName).map((o) => o.id), ['cohost']);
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
    assert.strictEqual(f('team', 200, { kind: 'team' }), '');
    assert.strictEqual(f('audience', 200, { kind: 'audience' }), '');
    assert.match(f('team', 200, { kind: 'audience' }), /asking questions/);
    assert.match(f('audience', 200, { kind: 'team' }), /for the team/);
    assert.match(f('team', 404, { ended: true }), /ended/);
    assert.match(f('team', 404, {}), /not valid/);
    assert.match(f('team', 429, {}), /Too many/);
    assert.match(f('team', 0, null), /not valid/);
  }
});
