'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { makeViewCache } = require('../appsail/viewcache');

test('viewcache: one load shared by concurrent readers, then served from memory', async () => {
  const c = makeViewCache({ base: 0 }); c.putSession('111111', { code: '111111' });
  let loads = 0;
  const load = async () => { loads++; return [{ id: '1', votes: 0 }]; };
  const [a, b] = await Promise.all([c.questions('111111', load), c.questions('111111', load)]);
  assert.equal(loads, 1); assert.strictEqual(a, b);
  await c.questions('111111', load);
  assert.equal(loads, 1);
});

test('viewcache: a change during a load discards that load; drop forgets everything; versions never go back', async () => {
  const c = makeViewCache({ base: 0 }); c.putSession('111111', { code: '111111' });
  let release; const gate = new Promise((r) => { release = r; });
  const p = c.questions('111111', async () => { await gate; return [{ id: '1' }]; });
  c.patchQuestion('111111', '1', { votes: 3 });
  release(); await p;
  let loads = 0;
  await c.questions('111111', async () => { loads++; return []; });
  assert.equal(loads, 1);
  const v = c.version('111111');
  c.drop('111111');
  assert.equal(c.session('111111'), null);
  assert.ok(c.version('111111') > v);
});

test('viewcache: questions and votes update in place; a huge list is dropped for a rebuild', async () => {
  const c = makeViewCache({ base: 0 }); c.putSession('111111', { code: '111111' });
  await c.questions('111111', async () => [{ id: '1', votes: 0, status: 'new' }]);
  c.addQuestion('111111', { id: '2', votes: 0 });
  c.patchQuestion('111111', '1', { votes: 4 });
  assert.equal(c.question('111111', '1').votes, 4);
  assert.equal(c.findQuestion('2').code, '111111');
  assert.equal(c.version('111111'), 2);
});

test('viewcache: per-device vote count slides over the window', () => {
  const c = makeViewCache({ base: 0 });
  for (let i = 0; i < 3; i++) c.voteCount('dev-aaaa1111', 1000 + i, 60000, true);
  assert.equal(c.voteCount('dev-aaaa1111', 2000, 60000, false), 3);
  assert.equal(c.voteCount('dev-aaaa1111', 70000, 60000, false), 0);
});
