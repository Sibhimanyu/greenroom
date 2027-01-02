'use strict';
// M4: a start whose first line cannot be written leaves nothing open, from a page or the Mac app.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, here, must } = require('./helpers-live');

const FP = 'b'.repeat(64);
const NEW = { mac: 1, tls: 'c'.repeat(64), bonjour: 'bonjour-1' };
const open = (w) => w.data('LabLive').filter((r) => r.state === 'open');

// The store refuses to write the log until put back.
function noLog(w) {
  const real = w.fake.ds.table;
  w.fake.ds.table = (name) => (name === 'LabLiveEvent' ? { ...real(name), insertRow: async () => { throw new Error('store down'); } } : real(name));
  return () => { w.fake.ds.table = real; };
}

test('a web start and a Mac start that fail leave no session open and the laptop free', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    must(await here(s.laptops[0], NEW));
    for (const start of [() => s.start('ada'), () => w.mac('ada')('POST', '/api/labs/live/mac', { place, laptop: s.ids[0], fingerprint: FP })]) {
      const back = noLog(w);
      assert.equal((await start()).status, 503);
      back();
      assert.deepEqual([open(w), w.data('LabLiveSlot').filter((r) => r.live_id !== 'nonce')], [[], []]);
    }
    must(await s.start('ada'));
  } finally { await w.close(); }
});

test('an open session with no line in its log, left from before, is closed once it is a few minutes old', async () => {
  const s = await studio();
  const { w, place } = s;
  try {
    const row = { ROWID: '53069000530599999', live_id: 'f'.repeat(32), place, state: 'open', host_email: 'ada@example.com', started_ms: w.clock.now, ended_ms: 0 };
    (w.fake.data.LabLive ||= []).push(row);
    // Anything that goes through the open sessions; here, removing somebody under People.
    const look = async () => {
      must(await w.call('ada', 'POST', `/api/labs/${place}/people`, { email: 'sam@example.com', role: 'admin' }));
      must(await w.call('ada', 'DELETE', `/api/labs/${place}/people/sam%40example.com`));
    };
    await look();
    assert.equal(open(w).length, 1, 'one being started this moment is left alone');
    w.tick(10 * 60000);
    await look();
    assert.equal(open(w).length, 0);
  } finally { await w.close(); }
});
