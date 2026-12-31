'use strict';
// Sections in a live session (docs/specs/lab-web.md LW9, lab-crew.md CR38; API-live.md): added while recording, one laptop's one take each,
// and the LW8 `tasks` they become.
const test = require('node:test');
const assert = require('node:assert/strict');
const { studio, opened, must, emailOf } = require('./helpers-live');
const F = require('../appsail/live-fold');
const LR = require('../appsail/lab-rules');

const codes = (r) => [r.status, r.body.code];
const section = (s, who, body, on) => s.do(who, 'section', body, on);
const add = (s, who, i = 0, more = {}, on) => section(s, who, { do: 'add', laptop: s.ids[i], ...more }, on);
const list = async (s, i = 0, who = 'ada') => (await s.laptop(i, who)).sections;
const names = async (s, i = 0) => (await list(s, i)).map((x) => [x.n, x.name]);
const events = (s) => s.events().filter((e) => e.event.startsWith('sec'));
const stop = async (s, i = 0, take) => {
  must(await s.do('ada', 'record', { laptops: [s.ids[i]], on: false }));
  await s.agent(i, { rec: { session: s.id, take, state: 'off' } });
};

test('add, rename and remove: by Host or Operator, while recording, with the server’s time', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    assert.equal('sections' in await s.laptop(), false, 'nothing before a recording');
    assert.deepEqual(codes(await add(s, 'ada')), [409, 'not_recording']);
    must(await s.do('ada', 'record', { laptops: s.ids, on: true }));
    assert.deepEqual(codes(await add(s, 'ada')), [409, 'not_recording'], 'asked, and the laptop has not said so yet');
    const take = (await s.agent(0)).session.take;
    await s.agent(0, { rec: { session: s.id, take, state: 'on' } });
    assert.deepEqual(await list(s), []);

    await s.pass(30000);
    assert.deepEqual(codes(await add(s, 'lin')), [403, 'role']);
    assert.deepEqual(codes(await add(s, 'sam')), [404, 'not_found']);
    const made = must(await add(s, 'grace', 0, { ago: 4000 })).sections;
    assert.deepEqual(made.map((x) => [x.laptop, x.take, x.n]), [[s.ids[0], take, 1]]);
    assert.deepEqual(await list(s, 0, 'lin'), [{ id: made[0].id, n: 1, name: 'Section 1', from: 26 }], 'the press, not when the request came');
    await s.pass(30000);
    must(await add(s, 'ada', 0, { name: '  Find a\n bread tin  ' }));
    await s.pass(12000);
    must(await add(s, 'ada', 0, { ago: 999999 }));
    assert.deepEqual((await list(s)).map((x) => [x.name, x.from]), [['Section 1', 26], ['Find a bread tin', 60], ['Section 3', 62]], 'back-dated by 10 s at most');
    for (const bad of [{ ago: -1 }, { ago: 'now' }, { name: 'x'.repeat(201) }, { name: 7 }, { laptop: 'x' }, { laptop: undefined }]) {
      assert.equal((await add(s, 'ada', 0, bad)).status, 400, JSON.stringify(bad));
    }
    assert.equal((await section(s, 'ada', { do: 'nothing' })).status, 400);

    const of = [{ laptop: s.ids[0], take, id: made[0].id }];
    const rename = (who, name, sections = of) => section(s, who, { do: 'rename', sections, name });
    assert.deepEqual(codes(await rename('lin', 'x')), [403, 'role']);
    assert.deepEqual(codes(await section(s, 'lin', { do: 'remove', sections: of })), [403, 'role']);
    must(await rename('ada', 'Sign up'));
    const rows = events(s).length;
    must(await rename('grace', 'Sign up'));
    assert.equal(events(s).length, rows, 'the same name again is nothing');
    assert.equal((await list(s))[0].name, 'Sign up');
    must(await rename('grace', ''));
    assert.equal((await list(s))[0].name, 'Section 1', 'an empty name is the number again');
    assert.equal((await rename('ada', 'x'.repeat(201))).status, 400);
    for (const sections of [[], 'x', [{ laptop: s.ids[0], take, id: 'x' }]]) assert.equal((await rename('ada', 'x', sections)).status, 400);
    assert.deepEqual(codes(await rename('ada', 'x', [{ laptop: s.ids[0], take: take + 1, id: made[0].id }])), [409, 'not_recording']);

    must(await section(s, 'grace', { do: 'remove', sections: of }));
    must(await section(s, 'ada', { do: 'remove', sections: of }));
    assert.equal(events(s).filter((e) => e.event === 'secDel').length, 1, 'removed twice is once');
    assert.deepEqual(codes(await rename('ada', 'x')), [409, 'no_section']);
    must(await add(s, 'ada'));
    assert.equal((await list(s)).at(-1).n, 4, 'a number is not used again');

    // Stop: a name still being typed is kept while the laptop saves; nothing is added, and afterwards nothing changes.
    const last = [{ laptop: s.ids[0], take, id: (await list(s)).at(-1).id }];
    await s.pass(5000);
    must(await s.do('ada', 'record', { laptops: s.ids, on: false }));
    assert.deepEqual(codes(await add(s, 'ada')), [409, 'not_recording']);
    must(await rename('ada', 'Checkout', last));
    assert.equal((await list(s)).at(-1).name, 'Checkout');
    await s.agent(0, { rec: { session: s.id, take, state: 'off' } });
    assert.deepEqual(codes(await rename('ada', 'x', last)), [409, 'not_recording']);
    assert.deepEqual(codes(await section(s, 'ada', { do: 'remove', sections: last })), [409, 'not_recording']);

    // The laptop is never told a section.
    assert.ok(!JSON.stringify(await s.agent(0)).includes('Checkout'));
    // The full log keeps the take's, as the recording will store them.
    const [t] = must(await w.call('lin', 'GET', `${s.L}/${s.id}/log`)).takes;
    assert.deepEqual(t.tasks.map((x) => [x.name, x.n]), [['Find a bread tin', 2], ['Section 3', 3], ['Checkout', 4]]);
    assert.ok(t.tasks.every((x, i) => x.to > x.from && (!i || x.from === t.tasks[i - 1].to)), 'in order, not overlapping');
  } finally { await w.close(); }
});

test('two recordings: each its own, all at once, and a new one starts empty', async () => {
  const s = await studio({ laptops: 2 });
  const { w } = s;
  try {
    await s.begin();
    const a = await s.record(0);
    assert.deepEqual(codes(await section(s, 'ada', { do: 'add', laptop: 'f'.repeat(32) })), [409, 'gone']);
    assert.deepEqual(codes(await add(s, 'ada', 1)), [409, 'not_recording']);
    assert.equal(must(await section(s, 'ada', { do: 'add', all: true })).sections.length, 1, 'all that are recording');
    const b = await s.record(1);
    await s.pass(10000);
    const made = must(await section(s, 'grace', { do: 'add', all: true })).sections;
    assert.deepEqual(made.map((x) => [x.take, x.n]), [[a, 2], [b, 1]]);
    must(await section(s, 'grace', { do: 'rename', sections: made, name: 'Pay' }));
    assert.deepEqual(await names(s, 0), [[1, 'Section 1'], [2, 'Pay']]);
    assert.deepEqual(await names(s, 1), [[1, 'Pay']]);
    must(await section(s, 'ada', { do: 'rename', sections: [made[1]], name: 'Only here' }));
    assert.deepEqual((await names(s, 0))[1], [2, 'Pay']);

    await s.pass(5000);
    await stop(s, 0, a);
    assert.equal('sections' in await s.laptop(0), false);
    await s.record(0);
    assert.deepEqual(await list(s, 0), [], 'a new recording has none');
    await stop(s, 1, b);
    assert.deepEqual(codes(await section(s, 'ada', { do: 'rename', sections: made, name: 'x' })), [409, 'not_recording']);
    await stop(s, 0, (await s.laptop(0)).rec.take);
    assert.deepEqual(codes(await section(s, 'ada', { do: 'add', all: true })), [409, 'not_recording']);
    const takes = must(await w.call('ada', 'GET', `${s.L}/${s.id}/log`)).takes;
    assert.deepEqual(takes.map((t) => t.tasks.map((x) => x.name)), [['Section 1', 'Pay'], ['Only here'], []], 'earlier takes keep theirs');
    must(await s.do('ada', 'end'));
    assert.ok(must(await s.get('ada')).ended.takes.every((t) => !('sections' in t) && !('made' in t)));
  } finally { await w.close(); }
});

for (const unique of [true, false]) {
  test(`pressed twice, or by two people at once, is one section${unique ? '' : ' (also without the unique column)'}`, async () => {
    const s = await studio({ unique });
    const { w } = s;
    try {
      await s.begin();
      await s.record();
      const other = await w.server();
      await s.pass(10000);
      const two = await Promise.all([add(s, 'ada'), add(s, 'grace', 0, {}, other)]);
      assert.deepEqual(two.map((r) => r.status), [200, 200]);
      assert.deepEqual(two[0].body.sections, two[1].body.sections, 'both name the same one');
      w.tick(1900);
      assert.deepEqual(must(await add(s, 'ada')).sections, two[0].body.sections);
      assert.equal(events(s).length, 1);
      w.tick(200);
      assert.equal(must(await add(s, 'ada')).sections[0].n, 2);
      // Removed, and pressed again at once: a new one.
      const made = must(await add(s, 'ada')).sections;
      must(await section(s, 'ada', { do: 'remove', sections: made }));
      assert.equal(must(await add(s, 'ada')).sections[0].n, 3);
    } finally { await w.close(); }
  });
}

test('a recording holds 100 sections, and every event fits a line of the log', async () => {
  const s = await studio();
  const { w } = s;
  try {
    await s.begin();
    await s.record();
    for (let i = 0; i < F.MAX_SECTIONS; i++) {
      w.tick(2500);
      must(await add(s, 'ada', 0, { name: '"'.repeat(200) }));
    }
    w.tick(2500);
    assert.deepEqual(codes(await add(s, 'ada')), [409, 'full']);
    assert.equal((await list(s)).length, 100);
    assert.ok(events(s).every((e) => e.about.length < 700));
  } finally { await w.close(); }
});

test('an old session’s log with tasks still folds, and an old page’s tasks are ignored at start', async () => {
  const state = F.empty();
  const host = { user: '1', email: emailOf('ada'), name: 'Ada' };
  F.apply(state, { n: 1, at: 1000, event: 'start', about: { place: 'p', lab: 'L', name: 'Old', site: '', tasks: ['Find a bread tin'], host, laptops: [{ laptop: 'a', name: 'Lab-01' }], nightAt: 9e12 } });
  F.apply(state, { n: 2, at: 2000, event: 'rec', about: { laptops: ['a'], on: true, owner: host } });
  F.apply(state, { n: 3, at: 3000, event: 'recOn', about: { laptop: 'a', take: 1 } });
  F.apply(state, { n: 4, at: 4000, event: 'secAdd', about: { on: [{ laptop: 'a', take: 1, at: 4000 }] } });
  assert.deepEqual(['tasks' in state, state.takes[0].sections.length], [false, 1]);

  const s = await studio();
  const { w } = s;
  try {
    s.id = must(await s.start('ada', { tasks: Array.from({ length: 25 }, () => 'x'.repeat(300)) })).session;
    const got = await s.state('ada');
    assert.equal('tasks' in got, false);
    assert.equal(s.events()[0].about.includes('tasks'), false);
    assert.equal('tasks' in (await s.agent(0)).session, false);
  } finally { await w.close(); }
});

test('sections as LW8 stores them: in order, not overlapping, from the recording’s start', () => {
  const at = (id, n, sec, name = '') => ({ id, n, name, at: 10000 + sec * 1000 });
  const tasks = F.sectionTasks([at(5, 2, 20.5, 'Pay'), at(4, 1, 5), at(6, 3, 60), at(7, 4, 60), at(8, 5, 100)], 10000, 100000);
  assert.deepEqual(tasks, [
    { name: 'Section 1', n: 1, from: 5, to: 20.5 }, { name: 'Pay', n: 2, from: 20.5, to: 60 }, { name: 'Section 4', n: 4, from: 60, to: 90 },
  ]);
  assert.deepEqual(F.sectionTasks([at(1, 1, -3)], 10000, 12000), [{ name: 'Section 1', n: 1, from: 0, to: 2 }], 'never before the start');
  assert.deepEqual([F.sectionTasks([], 1, 2), F.sectionTasks(undefined, 1, 2), F.sectionTasks([at(1, 1, 1)], 0, 0), F.sectionTasks([at(1, 1, 1)], 10000, 10000)], [[], [], [], []]);
  // What the upload's reader keeps, unchanged.
  const parsed = LR.parse({ v: 1, takes: [{ no: 1, devices: [{ name: 'Lab-01', tasks }] }] }, []);
  assert.deepEqual(parsed.takes[0].devices[0].tasks, tasks.map(({ n, ...t }) => ({ ...t, n })));
});
