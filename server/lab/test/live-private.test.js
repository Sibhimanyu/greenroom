'use strict';
// CR49: private messages. Only the two see them; nothing keeps them; they are gone when the session ends. Made-up people of example.com.
const test = require('node:test');
const assert = require('node:assert');
const { studio, must, emailOf } = require('./helpers-live');

const SECRET = 'Psst the quiet words';
const rows = (s) => JSON.stringify(s.w.fake.data.LabLiveEvent || []);

async function crew(t, opts) {
  const s = await studio(opts);
  t.after(() => s.w.close());
  await s.begin();
  const items = async (who) => must(await s.get(who)).items;
  const whisper = (from, to, text = SECRET) => s.do(from, 'say', { laptop: s.ids[0], kind: 'chat', text, to: emailOf(to) });
  const log = async (who) => must(await s.w.call(who, 'GET', `/api/labs/live/${s.id}/log`));
  return { ...s, items, whisper, log };
}

test('only the sender and the recipient see it, never the host, the log, the notes or the chat', async (t) => {
  const s = await crew(t);
  must(await s.whisper('grace', 'lin'));
  must(await s.do('ada', 'say', { laptop: s.ids[0], kind: 'chat', text: 'For everyone' }));
  for (const who of ['grace', 'lin']) {
    const m = (await s.items(who)).find((x) => x.private);
    assert.deepStrictEqual([m.text, m.email, m.to.email, m.take, m.t], [SECRET, emailOf('grace'), emailOf('lin'), 0, -1], who);
    assert.deepStrictEqual((await s.items(who)).map((x) => x.text), [SECRET, 'For everyone'], 'in order');
  }
  assert.ok(!JSON.stringify(await s.items('ada')).includes(SECRET), 'not the host');
  assert.ok(!JSON.stringify(await s.log('ada')).includes(SECRET), 'not the log');
  assert.ok(!JSON.stringify(await s.log('grace')).includes(SECRET), 'not even their own copy of the log');
  assert.ok(!JSON.stringify(await s.agent(0)).includes(SECRET), 'never the laptop');
});

test('who may be written to', async (t) => {
  const s = await crew(t);
  assert.strictEqual((await s.whisper('grace', 'grace')).status, 400);
  assert.strictEqual((await s.do('grace', 'say', { laptop: s.ids[0], kind: 'note', text: 'x', to: emailOf('lin') })).status, 400);
  assert.strictEqual((await s.whisper('grace', 'ravi')).body.code, 'not_crew');
});

test('ending the session deletes the words, also for both', async (t) => {
  const s = await crew(t);
  must(await s.whisper('grace', 'lin'));
  assert.ok(rows(s).includes(SECRET), 'held while it runs, to be delivered');
  must(await s.do('ada', 'end', {}));
  assert.ok(!rows(s).includes(SECRET));
  assert.ok(!JSON.stringify(await s.log('ada')).includes(SECRET));
});

test('a session that ends by itself deletes them too', async (t) => {
  const s = await crew(t);
  must(await s.whisper('grace', 'lin'));
  s.w.tick(31 * 60000);                       // nobody connected (CR14)
  await s.w.call('ada', 'GET', '/api/labs/live');
  assert.ok(rows(s).includes('idle'), 'ended for being idle');
  assert.ok(!rows(s).includes(SECRET));
});

test('a server that stopped before deleting: the purge does it', async (t) => {
  const s = await crew(t);
  must(await s.whisper('grace', 'lin'));
  const table = s.w.fake.ds.table.bind(s.w.fake.ds);
  let broken = true;
  s.w.fake.ds.table = (name) => { const t = table(name); return name === 'LabLiveEvent' && broken ? { ...t, updateRow: async () => { throw new Error('the server stopped'); } } : t; };
  must(await s.do('ada', 'end', {}));         // the end is written; emptying the words fails
  assert.ok(rows(s).includes(SECRET));
  broken = false;
  await s.w.made.modules.live.sweepWords({});
  assert.ok(!rows(s).includes(SECRET));
});
