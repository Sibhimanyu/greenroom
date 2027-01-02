// CR42: a recording's chat goes to WorkDrive beside its notes, and their words then leave the session's log, never before the file is there and
// checked. Over the pretend Zoho of recording-upload.test.js.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { must } = require('./helpers-live');
const { setup, recording, upload, live, folderOf, inFolder, chats, chatOf, said } = require('./helpers-recording');

const HOUR = 3600000, DAY = 24 * HOUR;
const PURGE = { 'x-purge-secret': 'purge-me' };

async function words({ laptops = 1 } = {}) {
  const s = await setup({ laptops, env: { PURGE_SECRET: 'purge-me' } });
  await s.begin();
  s.say = async (who, kind, text, i = 0) => { s.w.tick(1000); must(await s.do(who, 'say', { kind, text, laptop: s.ids[i] })); };
  s.end = async () => { must(await s.do('ada', 'end')); await s.agent(0); };
  s.sweep = async () => { const r = await s.w.send('POST', '/api/internal/lab-purge', PURGE); assert.equal(r.status, 200, r.text); };
  // The words still in the log's rows.
  s.kept = () => s.w.data('LabLiveEvent').filter((r) => r.event === 'say').map((r) => JSON.parse(r.about).text).filter(Boolean).sort();
  s.log = async (who = 'ada', on = s.w) => must(await on.call(who, 'GET', `${s.L}/${s.id}/log`)).items.map((m) => m.text).sort();
  s.lines = (i, name) => {
    const folder = folderOf(s.z)[i];
    const f = name === 'chat.jsonl' ? (chatOf(s.z, folder) || {}).data : inFolder(s.z, folder).get(name);
    return f ? f.toString().trim().split('\n').map(JSON.parse) : [];
  };
  s.recordNow = async (i = 0) => { const take = await s.record(i); s.w.tick(1000); return take; };
  return s;
}

test('chat goes up beside the notes, by its own span; nothing names or serves it', async () => {
  const s = await words({ laptops: 2 });
  try {
    await s.say('grace', 'chat', 'before anything');
    s.w.tick(1000);
    const one = await s.recordNow(0);
    await s.say('grace', 'chat', 'only the first');
    s.w.tick(1000);
    const two = await s.recordNow(1);
    await s.say('lin', 'chat', 'both of them', 1);
    await s.say('grace', 'note', 'a note on the first');
    await s.stop(0);
    s.w.tick(1000);
    await s.say('grace', 'chat', 'only the second');
    await s.stop(1);
    await s.say('grace', 'chat', 'after everything');
    await upload(s, one, 0);
    await upload(s, two, 1);
    assert.deepStrictEqual(s.lines(0, 'chat.jsonl').map((l) => l.text), ['only the first', 'both of them']);
    assert.deepStrictEqual(s.lines(1, 'chat.jsonl').map((l) => l.text), ['both of them', 'only the second']);
    const [line] = s.lines(0, 'chat.jsonl');
    assert.deepStrictEqual(Object.keys(line), ['v', 'id', 'atMs', 'text', 'markedAt', 'timedFrom', 'author']);
    assert.deepStrictEqual([line.author, line.timedFrom, line.atMs > 0], ['Grace', 'Take ' + one, true]);
    const files = inFolder(s.z, folderOf(s.z)[0]);
    // CR52: not in the recording's folder, but in "Crew chats" beside it, one a recording, named after it.
    for (const folder of folderOf(s.z)) {
      assert.deepStrictEqual([...inFolder(s.z, folder).keys()].filter((p) => /chat/.test(p)), []);
      const chat = chatOf(s.z, folder), dir = s.z.files.get(chat.parent);
      assert.equal(dir.name, 'Crew chats');
      assert.equal(s.z.files.get(dir.parent).name, 'Greenroom Lab');
      assert.ok(chat.name.startsWith(folder.name.slice(0, -6)), 'the same session, date and take as its folder');
    }
    assert.equal(chats(s.z).length, 2);
    assert.doesNotMatch(files.get('lab-web.json').toString(), /chat/);
    assert.deepStrictEqual(JSON.parse(files.get('greenroom-share.json')).files.map((f) => f.path).filter((p) => /chat/.test(p)), []);

    // By name, from the file route and the download, for the owner and somebody it is shared with.
    const first = must(await s.w.call('ada', 'GET', '/api/lab/sessions')).sessions.map((x) => x.id);
    for (const id of first) {
      must(await s.w.call('ada', 'POST', `/api/lab/sessions/${id}/share`, { email: 'sam@example.com', role: 'view' }));
      for (const who of ['ada', 'sam']) {
        assert.equal((await s.w.call(who, 'GET', `/api/lab/sessions/${id}/file?path=chat.jsonl`)).status, 404);
        const all = await s.w.call(who, 'POST', `/api/lab/sessions/${id}/package/access`, {});
        assert.equal(all.status, 200, all.text);
        assert.doesNotMatch(all.text, /chat\.jsonl/);
        assert.match(all.text, /notes\.jsonl|lab-web\.json/);
        const named = must(await s.w.call(who, 'POST', `/api/lab/sessions/${id}/package/access`, { paths: ['chat.jsonl'] }));
        assert.deepStrictEqual(named.files, []);
        assert.doesNotMatch(must(await s.w.call(who, 'GET', `/api/lab/sessions/${id}/view`)) && JSON.stringify(must(await s.w.call(who, 'GET', `/api/lab/sessions/${id}/view`))), /chat/);
      }
    }
    // Deleting the recording for good takes the folder, and the file in it.
    const folder = folderOf(s.z)[0];
    const id = first.at(-1);
    for (const x of first) {
      must(await s.w.call('ada', 'POST', `/api/lab/sessions/${x}/trash`, {}));
      must(await s.w.call('ada', 'DELETE', `/api/lab/sessions/${x}`));
    }
    assert.ok(id);
    assert.equal(s.z.files.get(folder.id).status === '1', false);
    assert.deepStrictEqual(folderOf(s.z), []);
    assert.deepStrictEqual(chats(s.z), []);
  } finally { await s.close(); }
});

test('words leave the log only after the session ended and their recording is checked; the rows and numbers stay', async () => {
  const s = await words();
  try {
    await s.say('grace', 'chat', 'outside chat');
    await s.say('grace', 'note', 'outside note');
    const n = await s.recordNow();
    await s.say('grace', 'chat', 'in chat');
    await s.say('grace', 'note', 'in note');
    await s.stop();
    await upload(s, n);
    assert.deepStrictEqual(s.kept(), ['in chat', 'in note', 'outside chat', 'outside note'], 'the session is still on');
    const rows = s.w.data('LabLiveEvent').length;
    const other = await s.w.server();
    assert.equal((await s.log('ada', other)).length, 4);
    await s.end();
    assert.deepStrictEqual(s.kept(), ['outside chat', 'outside note']);
    assert.deepStrictEqual(await s.log(), ['outside chat', 'outside note']);
    // A server that had the words in memory lets go of them too.
    s.w.tick(5000);
    assert.deepStrictEqual(await s.log('ada', other), ['outside chat', 'outside note']);
    assert.ok(s.w.data('LabLiveEvent').length >= rows);
    const numbers = s.w.data('LabLiveEvent').map((r) => Number(r.seq_no)).sort((a, b) => a - b);
    assert.deepStrictEqual(numbers, numbers.map((_, i) => i + 1));
    // The recording still says its laptop and is listed.
    assert.equal(must(await s.w.call('ada', 'GET', '/api/lab/sessions')).sessions[0].device, 'Lab-01');
    assert.equal(must(await s.w.call('ada', 'GET', `${s.L}/${s.id}`)).ended.takes.length, 1);
    // Chat outside every recording: a day later. The note stays.
    await s.sweep();
    assert.deepStrictEqual(s.kept(), ['outside chat', 'outside note']);
    s.w.tick(DAY);
    await s.sweep(); await s.sweep();
    assert.deepStrictEqual(s.kept(), ['outside note']);
    assert.deepStrictEqual(await s.log(), ['outside note']);
    assert.equal(s.w.data('LabLive')[0].state, 'clean');
  } finally { await s.close(); }
});

test('two takes, one uploaded, and later than the session’s end: each keeps its words until its own file is there', async () => {
  const s = await words();
  try {
    const one = await s.recordNow();
    await s.say('grace', 'chat', 'first chat');
    await s.say('grace', 'note', 'first note');
    await s.stop();
    const two = await s.recordNow();
    await s.say('grace', 'chat', 'second chat');
    await s.say('grace', 'note', 'second note');
    await s.stop();
    await s.end();
    s.w.tick(3 * DAY);
    await s.sweep();
    assert.equal(s.kept().length, 4, 'waiting to upload: they stay');
    await upload(s, one);
    assert.deepStrictEqual(s.kept(), ['second chat', 'second note']);
    assert.deepStrictEqual(s.lines(0, 'chat.jsonl').map((l) => l.text), ['first chat']);
    await s.sweep();
    assert.equal(s.kept().length, 2);
    assert.equal(s.w.data('LabLive')[0].state, 'ended', 'still something to go');
    await upload(s, two);
    assert.deepStrictEqual(s.kept(), []);
    assert.deepStrictEqual(await s.log(), []);
    await s.sweep();
    assert.equal(s.w.data('LabLive')[0].state, 'clean');
  } finally { await s.close(); }
});

test('stopped between writing the files and saying so, or between that and emptying: nothing is lost, and the next try finishes', async () => {
  const s = await words();
  try {
    const n = await s.recordNow();
    await s.say('grace', 'chat', 'in chat');
    await s.say('grace', 'note', 'in note');
    await s.stop();
    await s.end();
    // The package is committed, then the log cannot be written.
    const events = s.w.fake.data.LabLiveEvent;
    let broken = true;
    const push = events.push;
    events.push = function (row) { if (broken && row.event === 'filed') throw new Error('stopped'); return push.call(this, row); };
    const r = recording(n);
    must(await s.up(n, 'start', { bytes: r.list.reduce((a, f) => a + f.size, 0) }));
    for (const [path, data] of r.files) await require('./helpers-recording').sendFile(s, n, path, data);
    assert.equal((await s.up(n, 'finish', { entry: r.entry, files: r.list })).status, 503);
    assert.equal(s.kept().length, 2);
    await s.sweep();
    assert.equal(s.kept().length, 2, 'not known to be there: they stay');
    broken = false;
    // Emptying fails too: the upload is still done, and the sweep does it.
    s.w.data('LabLiveEvent').filter((x) => x.event === 'say').forEach((x) => { const about = x.about; Object.defineProperty(x, 'about', { configurable: true, enumerable: true, get: () => about, set: () => { throw new Error('stopped'); } }); });
    assert.equal(must(await s.up(n, 'start', { bytes: 1 })).done, true);
    assert.equal(s.kept().length, 2);
    for (const x of s.w.data('LabLiveEvent').filter((y) => y.event === 'say')) Object.defineProperty(x, 'about', { value: x.about, writable: true, enumerable: true, configurable: true });
    await s.sweep(); await s.sweep();
    assert.deepStrictEqual(s.kept(), []);
    assert.deepStrictEqual(s.lines(0, 'notes.jsonl').map((l) => l.text), ['in note']);
    for (const line of said) assert.doesNotMatch(line, /in chat|in note|Grace/);
  } finally { await s.close(); }
});

test('uploaded before this (no chat file): the chat stays; a recording deleted before its upload has its chat counted as outside', async () => {
  const s = await words();
  try {
    const n = await s.recordNow();
    await s.say('grace', 'chat', 'old chat');
    await s.stop();
    await upload(s, n);
    // As one uploaded before: no chat.jsonl, and the log never said so.
    const [chat] = chats(s.z);
    chat.status = '51';
    const filed = s.w.data('LabLiveEvent').find((x) => x.event === 'filed');
    filed.event = 'seen'; filed.about = '{}';
    const again = await s.w.server();
    // A server that never read that it was.
    must(await again.call('ada', 'POST', `${s.L}/${s.id}/end`, {}));
    s.w.tick(3 * DAY);
    must(await s.laptops[0].post(s.laptops[0].sign('upload', { laptop: s.ids[0], session: s.id, take: n, do: 'start', bytes: 1 }), again));
    assert.equal((await again.send('POST', '/api/internal/lab-purge', PURGE)).status, 200);
    assert.deepStrictEqual(s.kept(), ['old chat']);
  } finally { await s.close(); }
  const t = await words();
  try {
    const n = await t.recordNow();
    await t.say('grace', 'chat', 'gone chat');
    await t.say('grace', 'note', 'gone note');
    await t.stop();
    await t.end();
    t.w.tick(2 * DAY);
    await t.sweep();
    assert.equal(t.kept().length, 2);
    await t.w.made.modules.live.recordings.gone({ headers: {} }, t.id, t.ids[0], n);
    await t.sweep();
    assert.deepStrictEqual(t.kept(), ['gone note']);
  } finally { await t.close(); }
});

// ---- CR52
const uploadOf = async (s, n) => { const r = recording(n); must(await s.up(n, 'start', { bytes: 1 })); for (const [path, data] of r.files) await require('./helpers-recording').sendFile(s, n, path, data); return () => s.up(n, 'finish', { entry: r.entry, files: r.list }); };
const dirs = (z) => live(z).filter((f) => f.folder && f.name === 'Crew chats');
const sessionsOf = async (s) => must(await s.w.call('ada', 'GET', '/api/lab/sessions')).sessions.map((x) => x.id);
async function forGood(s, id) {
  must(await s.w.call('ada', 'POST', `/api/lab/sessions/${id}/trash`, {}));
  return s.w.call('ada', 'DELETE', `/api/lab/sessions/${id}`);
}
async function oneTake(s, text, i = 0) {
  const take = await s.recordNow(i);
  await s.say('grace', 'chat', text, i);
  await s.stop(i);
  return take;
}

test('two recordings uploading at the same moment make one "Crew chats"', async () => {
  const s = await words({ laptops: 2 });
  try {
    const one = await s.recordNow(0), two = await s.recordNow(1);
    await s.say('grace', 'chat', 'both');
    await s.stop(0); await s.stop(1);
    const up = (n, i) => upload(s, n, i);
    await Promise.all([up(one, 0), up(two, 1)]);
    assert.equal(dirs(s.z).length, 1);
    assert.equal(live(s.z).filter((f) => f.folder && f.name === 'Greenroom Lab').length, 1);
    assert.equal(chats(s.z).length, 2);
  } finally { await s.close(); }
});

test('Recently deleted and back leaves the chat; deleted for good takes it, also from a "Crew chats" the host renamed', async () => {
  const s = await words();
  try {
    const one = await oneTake(s, 'first');
    await upload(s, one);
    const [old] = dirs(s.z);
    old.name = 'Old talk';
    const two = await oneTake(s, 'second');
    await upload(s, two);
    assert.equal(dirs(s.z).length, 1, 'renamed: a new one');
    assert.notEqual(dirs(s.z)[0].id, old.id);
    // And one the host deleted is made again.
    dirs(s.z)[0].status = '51';
    const three = await oneTake(s, 'third');
    await upload(s, three);
    assert.equal(dirs(s.z).length, 1);

    const ids = await sessionsOf(s);
    const before = chats(s.z).map((f) => f.id).sort();
    for (const id of ids) {
      must(await s.w.call('ada', 'POST', `/api/lab/sessions/${id}/trash`, {}));
      must(await s.w.call('ada', 'POST', `/api/lab/sessions/${id}/restore`, {}));
    }
    assert.deepStrictEqual(chats(s.z).map((f) => f.id).sort(), before);
    // Moved out of every folder that is looked in: the server still knows which file it is.
    const third = chats(s.z).find((f) => f.data.includes('third'));
    third.parent = 'ID-OF-MYFOLDERS';
    for (const id of ids) must(await forGood(s, id));
    assert.deepStrictEqual(chats(s.z), []);
    assert.deepStrictEqual(folderOf(s.z), []);
  } finally { await s.close(); }
});

test('a chat WorkDrive will not delete keeps the recording, and the next try removes both', async () => {
  const s = await words();
  try {
    await upload(s, await oneTake(s, 'kept'));
    const [id] = await sessionsOf(s);
    const [chat] = chats(s.z);
    s.fail = (o) => o.method === 'PATCH' && o.url.includes(chat.id);
    assert.equal((await forGood(s, id)).status, 503);
    assert.equal(folderOf(s.z).length, 1);
    s.fail = null;
    must(await s.w.call('ada', 'DELETE', `/api/lab/sessions/${id}`));
    assert.deepStrictEqual([chats(s.z), folderOf(s.z)], [[], []]);
  } finally { await s.close(); }
});

test('the upload cut off after the chat was written leaves one file, and deleting before it finishes takes that too', async () => {
  const s = await words();
  try {
    const n = await oneTake(s, 'cut off');
    const finish = await uploadOf(s, n);
    const events = s.w.fake.data.LabLiveEvent, push = events.push;
    let broken = true;
    events.push = function (row) { if (broken && row.event === 'filed') throw new Error('stopped'); return push.call(this, row); };
    assert.equal((await finish()).status, 503);
    assert.equal(chats(s.z).length, 1);
    broken = false;
    assert.equal(must(await s.up(n, 'start', { bytes: 1 })).done, true);
    assert.equal(chats(s.z).length, 1);
    assert.equal(s.w.data('LabLiveEvent').filter((r) => r.event === 'filed').length, 1);
    assert.match(s.w.data('LabLiveEvent').find((r) => r.event === 'filed').about, new RegExp(chats(s.z)[0].id));
  } finally { await s.close(); }
});

test('a chat saved in the recording’s folder before this counts as written, and goes with the folder', async () => {
  const s = await words();
  try {
    const n = await oneTake(s, 'saved before');
    const finish = await uploadOf(s, n);
    const events = s.w.fake.data.LabLiveEvent, push = events.push;
    let broken = true;
    events.push = function (row) { if (broken && row.event === 'filed') throw new Error('stopped'); return push.call(this, row); };
    assert.equal((await finish()).status, 503);
    broken = false;
    // As an older server left it: in the recording's own folder, by the old name.
    const [chat] = chats(s.z), [folder] = folderOf(s.z);
    chat.parent = folder.id; chat.name = 'chat.jsonl';
    assert.equal(must(await s.up(n, 'start', { bytes: 1 })).done, true);
    assert.equal(s.w.data('LabLiveEvent').filter((r) => r.event === 'filed').length, 1);
    const [id] = await sessionsOf(s);
    must(await forGood(s, id));
    assert.deepStrictEqual(live(s.z).filter((f) => f.id === chat.id && s.z.files.get(f.parent).status === '1'), []);
  } finally { await s.close(); }
});
