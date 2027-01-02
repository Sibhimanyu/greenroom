// What the pages are told of a recording on its way, and notes added to a finished one (LW12; ../API-live.md), over a pretend Zoho.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { must, emailOf } = require('./helpers-live');
const { setup, upload, folderOf, inFolder, live, hashOf, said } = require('./helpers-recording');

const uuid = () => crypto.randomUUID().toUpperCase();

// A recording of Ada's that is in WorkDrive, shared with Grace (can edit) and Lin (can view).
async function published() {
  const s = await setup();
  await s.begin();
  const n = await s.take();
  await upload(s, n);
  s.w.tick(6000);
  const id = (await s.state('ada')).recordings[0].upload.recording;
  for (const [who, role] of [['grace', 'edit'], ['lin', 'view']]) must(await s.w.call('ada', 'POST', `/api/lab/sessions/${id}/share`, { email: emailOf(who), role }));
  const base = '/api/lab/sessions/' + id;
  const folder = () => inFolder(s.z, folderOf(s.z)[0]);
  const add = (who, text, more = {}) => s.w.call(who, 'POST', base + '/notes', { take: n, atMs: 3000, text, id: uuid(), ...more });
  const remove = (who, note) => s.w.call(who, 'DELETE', base + '/notes/' + note);
  const lines = () => String(folder().get('notes.jsonl') || '').split('\n').filter(Boolean);
  // The file list says what is really there.
  const checksOut = () => {
    const files = folder(), share = JSON.parse(files.get('greenroom-share.json'));
    for (const f of share.files) {
      assert.ok(files.get(f.path), f.path + ' is there');
      assert.equal(files.get(f.path).length, f.size, f.path);
      if (['notes.jsonl', 'lab-web.json'].includes(f.path)) assert.equal(f.hash, hashOf(files.get(f.path)), f.path);
    }
    return share;
  };
  return { s, n, id, base, folder, add, remove, lines, checksOut };
}

test('notes: the owner and Can edit add, Can view reads, each deletes their own, and the recording still checks out', async () => {
  const t = await published();
  const { s, base, folder, add, remove, lines, checksOut } = t;
  try {
    assert.equal(folder().has('notes.jsonl'), false);
    const view = must(await s.w.call('ada', 'GET', base + '/view'));
    assert.ok(view.you && !view.notes);

    const first = must(await add('ada', '  Looked at the\nbottom  ', { atMs: 10 ** 9 })).note;
    assert.equal(first.text, 'Looked at the bottom');
    assert.equal(first.atMs, 20000, 'never past the take');
    assert.equal(first.timedFrom, 'Take ' + t.n);
    assert.equal(first.addedBy, view.you);
    assert.equal(lines().length, 1);
    assert.equal(JSON.parse(folder().get('lab-web.json')).notes, 'notes.jsonl');
    assert.ok(checksOut().files.some((f) => f.path === 'notes.jsonl'));
    // Served at once, though the folder was listed a moment ago.
    const again = must(await s.w.call('lin', 'GET', base + '/view'));
    assert.ok(again.notes && again.you !== view.you);
    const read = await s.w.call('lin', 'GET', again.notes.url);
    assert.match(read.text || JSON.stringify(read.body), /bottom/);

    const second = must(await add('grace', 'Missed the basket')).note;
    assert.equal((await add('lin', 'no')).body.code, 'view_only');
    assert.equal((await remove('lin', first.id)).body.code, 'view_only');
    assert.equal((await remove('grace', first.id)).body.code, 'not_yours');
    assert.equal(lines().length, 2);
    checksOut();

    // A line from the session, and a broken one, stay exactly as they are.
    const file = live(s.z).find((f) => f.name === 'notes.jsonl');
    const old = '{"v":2,"id":"AAAAAAAA-0000-4000-8000-000000000001","atMs":1,"text":"from the session","extra":true}\n{"v":2,"id":"cut off';
    file.data = Buffer.from(old);
    must(await add('ada', 'after it'));
    assert.ok(String(file.data).startsWith(old + '\n'));
    assert.equal((await remove('grace', 'AAAAAAAA-0000-4000-8000-000000000001')).body.code, 'not_yours', 'no owner mark: the owner alone');
    must(await remove('ada', 'aaaaaaaa-0000-4000-8000-000000000001'));
    assert.doesNotMatch(String(file.data), /from the session/);
    assert.match(String(file.data), /cut off\n/);
    must(await remove('ada', second.id));
    must(await remove('ada', second.id));   // already gone
    checksOut();
    assert.doesNotMatch(said.join('\n'), /basket|bottom|after it/);
  } finally { await s.close(); }
});

test('notes: a bad one, a trashed recording, and an owner who disconnected', async () => {
  const { s, base, add, lines } = await published();
  try {
    for (const bad of [{ text: '   ' }, { id: 'x' }, { atMs: -1 }, { take: 99 }, { take: 'x' }]) assert.equal((await add('ada', 'ok', bad)).status, 400, JSON.stringify(bad));
    assert.equal((await add('ada', 'x'.repeat(1001))).body.code, 'too_long');
    must(await add('ada', 'é'.repeat(1000)));
    assert.equal((await s.w.call('ada', 'GET', base + '/notes')).status, 405);
    s.connect('ada', false);
    assert.equal((await add('grace', 'now?')).body.code, 'host_workdrive');
    assert.equal(lines().length, 1);
    must(await s.w.call('ada', 'POST', base + '/trash', {}));
    assert.equal((await add('ada', 'late')).body.code, 'trashed');
  } finally { await s.close(); }
});

test('notes: a write that fails half way loses nothing, and the same note sent again repairs the list', async () => {
  const { s, add, lines, checksOut, base } = await published();
  try {
    must(await add('ada', 'one'));
    const file = live(s.z).find((f) => f.name === 'greenroom-share.json');
    const before = String(file.data);
    // The manifest's write is lost: notes.jsonl has the note, the list is behind.
    let uploads = 0;
    s.breakAt = (url, o) => o.method === 'POST' && /\/api\/v1\/upload$/.test(url) && ++uploads === 2;
    const id = uuid();
    assert.equal((await add('ada', 'two', { id })).status, 503);
    assert.equal(lines().length, 2);
    assert.equal(String(file.data), before);
    s.breakAt = null;
    must(await add('ada', 'two', { id }));
    assert.equal(lines().length, 2, 'not twice');
    checksOut();
    // The notes cannot be read: nothing is written.
    s.breakAt = (url) => /\/download\//.test(url);
    assert.equal((await add('ada', 'three')).status, 503);
    s.breakAt = (url) => /\/files\?/.test(url);
    assert.equal((await add('ada', 'three')).status, 503);
    assert.equal((await s.w.call('ada', 'DELETE', base + '/notes/' + id)).status, 503);
    s.breakAt = null;
    assert.equal(lines().length, 2);
  } finally { await s.close(); }
});

test('notes: two people at once both get theirs', async () => {
  const { s, add, lines, checksOut } = await published();
  try {
    const all = await Promise.all(['ada', 'grace', 'ada', 'grace'].map((who, i) => add(who, 'note ' + i)));
    for (const r of all) must(r);
    assert.equal(lines().length, 4);
    checksOut();
  } finally { await s.close(); }
});

test('on its way: the list and the ended page say how far, which laptop is away, and what the host must do', async () => {
  const s = await setup({ laptops: 2 });
  try {
    await s.begin();
    const n = await s.take(0);
    await s.take(1);
    const list = async (who = 'ada', q = '') => must(await s.w.call(who, 'GET', '/api/lab/sessions' + q));
    let got = await list();
    assert.deepStrictEqual(got.waiting.map((w) => [w.device, w.upload]), [['Lab-02', { state: 'waiting' }], ['Lab-01', { state: 'waiting' }]]);
    assert.deepStrictEqual((await list('grace')).waiting, [], 'only for their owner');

    // Started, nothing sent yet: still no number anywhere.
    must(await s.up(n, 'start', { bytes: 1000 }));
    got = await list('ada', '?onway=');
    assert.deepStrictEqual(got.sessions, []);
    const id = (await list()).sessions[0].id;
    got = await list('ada', '?onway=' + id);
    assert.deepStrictEqual([got.sessions[0].upload, got.sessions[0].hasPackage, got.sessions[0].device, got.waiting.length], [{ state: 'uploading' }, false, 'Lab-01', 1]);
    assert.deepStrictEqual((await list('grace', '?onway=' + id)).sessions, [], 'nobody else’s');
    must(await s.up(n, 'progress', { done: 310, total: 1000 }));
    assert.deepStrictEqual((await list('ada', '?onway=' + id)).sessions[0].upload, { state: 'uploading', percent: 31 });

    // Both laptops fall asleep.
    const seen = s.w.clock.now;
    s.w.tick(4 * 60000);
    got = await list();
    const up = got.sessions[0].upload;
    assert.deepStrictEqual([up.offline, up.percent], [true, 31]);
    assert.ok(up.seen > 0 && up.seen <= seen);
    assert.equal(got.waiting[0].upload.offline, true);
    must(await s.do('ada', 'end'));
    const ended = must(await s.get('ada')).ended.takes;
    assert.equal(ended[0].upload.offline, true);
    assert.equal(ended[1].upload.offline, true);

    // The host takes the permission away.
    s.allow('ada', false);
    s.w.tick(6000);
    assert.equal((await list()).waiting[0].upload.need, 'permission');
    assert.equal(must(await s.get('ada')).ended.takes[0].upload.why, 'permission');
    s.connect('ada', false);
    assert.equal((await list()).waiting[0].upload.need, 'workdrive');
  } finally { await s.close(); }
});

test('notes: two servers writing in the same moment both keep theirs', async () => {
  const t = await published();
  const { s, base, add, lines, checksOut } = t;
  try {
    const two = await s.w.server();
    const other = (who, text) => two.call(who, 'POST', base + '/notes', { take: t.n, atMs: 4000, text, id: uuid() });
    for (let i = 0; i < 3; i++) for (const r of await Promise.all([add('ada', 'here ' + i), other('ada', 'there ' + i)])) must(r);
    assert.equal(lines().length, 6);
    checksOut();
  } finally { await s.close(); }
});
