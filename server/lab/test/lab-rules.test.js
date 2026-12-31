'use strict';
// lab-web.json read as untrusted input (appsail/lab-rules.js), and Lab's narrowed view of the Data Store (appsail/lab-lib.js).
const test = require('node:test');
const assert = require('node:assert/strict');
const LR = require('../appsail/lab-rules');
const { makeLabLib } = require('../appsail/lab-lib');
const { fakeLib } = require('../../questions/test/helpers-lib');
const { ADA, D, MANIFEST, contents, setup, published, share } = require('./helpers-lab');

const FILES = Object.entries(contents()).map(([path, c], i) => ({ path, id: 'F' + i, size: c.length }));

test('not a lab-web.json: null', () => {
  for (const bad of [null, 1, 'x', [], {}, { v: 2, takes: [] }, { v: 1 }, { v: 1, takes: {} }]) assert.equal(LR.parse(bad, FILES), null, JSON.stringify(bad));
});

test('bad entries are dropped, the good ones stay', () => {
  const p = LR.parse({
    v: 1, notes: '../notes.jsonl',
    takes: [null, 'x', { no: 0 }, { no: 1.5 }, {
      no: 1, name: 'A\u0000B' + 'x'.repeat(200), seconds: 'long', log: '/Take 1.lab.json', transcript: 'session.json\\', controlRoom: { path: `web/Take 1 - ${D}.mp4` },
      devices: [null, { name: 7, screen: 'notes.jsonl', camera: 'web/missing.mp4', mic: { path: `Take 1 voices/${D} mic.m4a`, offset: 1e12 }, sound: 5, data: { pointer: 'thumbnail.jpg', other: 'session.json', gaze: ['x'] } }],
    }, { no: 1 }],
  }, FILES);
  assert.equal(p.takes.length, 1);
  assert.equal(p.notes, undefined);
  const [t] = p.takes, [d] = t.devices;
  assert.equal(t.name.length, 80);
  assert.deepEqual([t.seconds, t.log, t.transcript, t.controlRoom], [undefined, undefined, undefined, undefined]);
  assert.deepEqual(Object.keys(d).sort(), ['mic', 'name']);
  assert.deepEqual([d.name, d.mic.offset], ['Device', 0]);
});

test('counts are capped', () => {
  const p = LR.parse({ v: 1, takes: Array.from({ length: 500 }, (_, i) => ({ no: i + 1, devices: Array.from({ length: 100 }, () => ({})) })) }, FILES);
  assert.deepEqual([p.takes.length, p.takes[0].devices.length], [50, 16]);
});

test('private files are private by name, and by where lab-web.json lists them', () => {
  const odd = LR.restricted({ takes: [{ devices: [{ data: { pointer: 'Odd Name.json' } }] }] });
  for (const p of ['Take 1.This Mac.pointer.json', 'x.events.jsonl', 'a/b.WEB.json', 'T.activity (1).json', 'odd name.json']) assert.ok(odd(p), p);
  for (const p of ['Take 1.lab.json', 'Take 1.gaze.json', 'web/Take 1.mp4', 'notes.jsonl']) assert.ok(!odd(p), p);
  assert.ok(LR.restricted(null)('a.pointer.json'), 'even with no lab-web.json');
});

test('a private file named as something else stays private', async () => {
  const s = setup();
  const m = MANIFEST();
  m.takes[0].devices[0].data.gaze = `Take 1.${D}.pointer.json`;
  m.takes[0].devices[0].screen = `web/Take 1 - ${D}.mp4`;
  const p = await published(s, { files: contents(m) });
  await share(s, p.id, { email_id: 'vic@x.org' }, 'view');
  const vic = { user_id: 3, email_id: 'vic@x.org', first_name: 'Vic' };
  const v = (await s.call(vic, 'GET', `/api/lab/sessions/${p.id}/view`)).body;
  assert.equal(v.takes[0].devices[0].data.gaze, undefined);
});

test('a broken, huge or absent lab-web.json answers plainly', async () => {
  for (const [files, note] of [
    [contents('{not json'), 'broken'],
    [contents(JSON.stringify({ v: 1, takes: [], pad: 'x'.repeat(LR.MAX_MANIFEST_BYTES) })), 'huge'],
    [Object.fromEntries(Object.entries(contents()).filter(([k]) => k !== 'lab-web.json')), 'absent'],
  ]) {
    const s = setup();
    const p = await published(s, { files });
    const r = await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/view`);
    assert.deepEqual([r.status, r.body.code], [404, 'no_view'], note);
    assert.equal((await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/file?path=notes.jsonl`)).status, 404, note);
  }
});

test('cleanLog: array, events object, lines; what cannot be read is not passed on', () => {
  const e = { v: 1, id: 'a', t: 1, kind: 'keys.typed', actor: 'observer', secret: 's', payload: { detail: 'hunter2', command: 'type_text' } };
  for (const text of [JSON.stringify([e]), JSON.stringify({ events: [e], other: 'hunter2' }), JSON.stringify(e) + '\nnot json hunter2\n']) {
    const out = LR.cleanLog(text, text.includes('\n'));
    assert.ok(out.includes('type_text') && !out.includes('hunter2') && !out.includes('secret'), out);
  }
  assert.equal(LR.cleanLog('hunter2', false), null);
  assert.equal(LR.cleanLog('{"text":"hunter2"}', false), null);
});

test('lab-lib: the four twins, the account’s own tables, and nothing else', async () => {
  const { lib, backend } = fakeLib();
  const lab = makeLabLib(lib);
  await lib.insert('LibSession', { owner_id: '1', title: 'Greenroom' });
  await lib.insert('CrewInvite', { session: '1', email: 'a@x.org' });
  await lab.insert('LibSession', { owner_id: '1', title: 'Lab' });
  assert.deepEqual((await lab.select('LibSession', { owner_id: '1' })).map((r) => r.title), ['Lab']);
  assert.deepEqual(backend.tables.LabSession.map((r) => r.title), ['Lab']);
  for (const t of ['CrewInvite', 'CrewPlan', 'LibVersion', 'LibRender', 'YouTubeJob', 'RoomCard']) {
    assert.deepEqual(await lab.select(t, {}), [], t);
    await assert.rejects(lab.insert(t, { session: '1' }), /Lab does not write/, t);
    await assert.rejects(lab.update(t, '1', {}), /Lab does not write/, t);
    await assert.rejects(lab.remove(t, '1'), /Lab does not write/, t);
  }
  await lab.insert('OwnerNudge', { session: '7', at: 5 });
  assert.equal(backend.tables.OwnerNudge[0].session, 'lab:7');
  assert.equal((await lab.select('OwnerNudge', { session: '7' })).length, 1);
  assert.equal((await lib.select('OwnerNudge', { session: '7' })).length, 0, 'Greenroom’s session 7 was not told');
});
