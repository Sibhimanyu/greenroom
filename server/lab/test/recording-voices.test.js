// CR48 (PROTOCOL.md 6.29): the crew's voices stay in lab-web.json under their session names, never their ids, and the page plays them.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { must } = require('./helpers-live');
const { PEOPLE, emailOf } = require('./helpers-labs');
const U = require('../appsail/recording-upload-rules');
const { setup, recording, sendFile, folderOf, inFolder, hashOf } = require('./helpers-recording');

test('the rules: only listed voices, named by the server, no person left', () => {
  const files = [{ path: 'Take 1 voices/Crew voice 1.m4a' }, { path: 'Take 1 voices/Control room.m4a' }];
  const voices = [
    { person: 'p1', name: 'Crew', path: 'Take 1 voices/Crew voice 1.m4a', offset: 0.5 },
    { name: 'Control room', path: 'Take 1 voices/Control room.m4a', offset: 0 },
    { person: 'p1', name: 'Crew', path: 'Take 1 voices/missing.m4a' },
  ];
  const web = (names) => JSON.parse(U.labWeb({ no: 1, devices: [], voices }, 1, files, [], false, names)).takes[0].voices;
  assert.deepStrictEqual(web((p) => (p === 'p1' ? 'Grace' : '')), [
    { name: 'Grace', path: 'Take 1 voices/Crew voice 1.m4a', offset: 0.5 }, { name: 'Control room', path: 'Take 1 voices/Control room.m4a', offset: 0 }]);
  assert.equal(web(() => '')[0].name, 'Crew', 'a person it does not know');
  assert.equal(JSON.parse(U.labWeb({ no: 1, devices: [] }, 1, [], [])).takes[0].voices, undefined);
});

test('a voice goes up with the recording and the page is given its name and address, also after its speaker was removed', async () => {
  const s = await setup();
  try {
    await s.begin();
    const n = await s.take();
    const r = recording(n);
    const path = `Take ${n} voices/Crew voice 1.m4a`, data = Buffer.alloc(900, 7);
    r.files.set(path, data);
    r.list.push({ path, size: data.length, hash: hashOf(data) });
    r.entry.voices = [{ person: String(PEOPLE.grace), name: 'Crew', path, offset: 0 }];
    must(await s.do('ada', 'crew/remove', { email: emailOf('grace') }));
    must(await s.up(n, 'start', { bytes: 10 }));
    for (const [p, b] of r.files) await sendFile(s, n, p, b);
    assert.equal(must(await s.up(n, 'finish', { entry: r.entry, files: r.list })).done, true);
    const web = inFolder(s.z, folderOf(s.z)[0]).get('lab-web.json').toString();
    assert.deepStrictEqual(JSON.parse(web).takes[0].voices, [{ name: 'Grace', path, offset: 0 }]);
    assert.doesNotMatch(web, /person|@/);
    s.w.tick(6000);
    const id = (await s.state('ada')).recordings[0].upload.recording;
    const [voice] = must(await s.w.call('ada', 'GET', '/api/lab/sessions/' + id + '/view')).takes[0].voices;
    assert.deepStrictEqual([voice.name, voice.type, voice.offset], ['Grace', 'audio/mp4', 0]);
    assert.ok(voice.url);
  } finally { await s.close(); }
});
