// The Mac app's quick tags on a note, and the words about a booking ending (docs/specs/lab-same.md "Settled differences").
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { studio } = require('./helpers-live');
const R = require('../web/live/live-rules.js');

test('a note can be marked, with words or without; chat cannot', async (t) => {
  const s = await studio({ laptops: 1 });
  t.after(() => s.w.close());
  await s.begin();
  const say = (body) => s.do('ada', 'say', { laptop: s.ids[0], ...body });
  assert.equal((await say({ kind: 'note', text: '', tag: 'bug' })).status, 200);
  assert.equal((await say({ kind: 'note', text: 'lost here', tag: 'confused' })).status, 200);
  assert.equal((await say({ kind: 'note', text: '' })).status, 400);
  assert.equal((await say({ kind: 'chat', text: 'x', tag: 'bug' })).status, 400);
  assert.equal((await say({ kind: 'note', text: 'x', tag: 'constructor' })).status, 400);
  const got = (await s.w.call('ada', 'GET', '/api/labs/live/' + s.id + '/changes?since=0')).body.items;
  assert.deepEqual(got.map((m) => [m.text, m.tag, !!m.bare]), [['Bug', 'bug', true], ['lost here', 'confused', false]]);
});

test('ending soon is said at ten minutes and again at two, once each', () => {
  const snap = { you: { email: 'a' }, laptops: [{ laptop: 'l', name: 'Lab-01', until: 20 * 60000 }] };
  const at = (min, hidden) => { const b = R.banner(snap, null, hidden, min * 60000); return b && b.title; };
  assert.equal(at(5), null);
  assert.equal(at(11), 'The booking of Lab-01 ends in 10 minutes.');
  assert.equal(at(11, new Set(['ends:l:10:' + 20 * 60000])), null);
  assert.equal(at(18.5, new Set(['ends:l:10:' + 20 * 60000])), 'The booking of Lab-01 ends in 2 minutes.');
  assert.equal(at(20), null);
});
