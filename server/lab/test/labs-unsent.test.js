'use strict';
// M3: removing a laptop, or deleting the lab, says how many finished recordings are still on it.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, must } = require('./helpers-live');
const { PEOPLE } = require('./helpers-labs');

test('finished recordings that are not uploaded are counted for the laptop and the lab', async () => {
  const s = await studio({ laptops: 2, hosts: ['sam'] });
  const { w, place } = s;
  const ofLaptop = (i, who = 'ada') => w.call(who, 'GET', `/api/labs/${place}/laptops/${s.ids[i]}/unsent`);
  const ofLab = (who = 'ada') => w.call(who, 'GET', `/api/labs/${place}/unsent`);
  try {
    assert.deepEqual([must(await ofLaptop(0)).unsent, must(await ofLab()).unsent], [0, 0]);
    s.id = must(await s.start('sam')).session;
    await s.beat();
    const takes = [await s.record(0, 'sam'), await s.record(1, 'sam')];
    assert.equal(must(await ofLab()).unsent, 0, 'one still being recorded is not a finished one');
    must(await s.do('sam', 'record', { laptops: s.ids, on: false }));
    for (const i of [0, 1]) await s.agent(i, { rec: { session: s.id, take: takes[i], state: 'off' } });
    assert.deepEqual([must(await ofLaptop(0)).unsent, must(await ofLab()).unsent], [1, 2]);

    // An upload under way is still on the laptop; a live copy is not.
    const pkg = { ROWID: 'p1', owner_id: PEOPLE.sam, pkg_key: `w-${s.id}-${s.ids[0]}-${takes[0]}`, state: 'uploading', committed: 0 };
    (w.fake.data.LabPackage ||= []).push(pkg);
    assert.equal(must(await ofLaptop(0)).unsent, 1);
    Object.assign(pkg, { state: 'ready', committed: 1 });
    assert.deepEqual([must(await ofLaptop(0)).unsent, must(await ofLab()).unsent], [0, 1]);

    // For admins; the lab's figure is for whoever may delete it.
    assert.deepEqual([(await ofLaptop(1, 'sam')).status, (await ofLab('sam')).status], [404, 404]);
    assert.equal((await w.call('grace', 'GET', `/api/labs/${place}/unsent`)).status, 404);
  } finally { await w.close(); }
});
