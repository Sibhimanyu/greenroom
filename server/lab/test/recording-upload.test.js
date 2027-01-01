// A laptop uploading a recording to the host's WorkDrive (CR40; ../API-live.md "Uploading"), over a pretend Zoho: whose it is, what the laptop is
// told, repeats and lost answers, and the host's lasting permission.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const crypto = require('node:crypto');
const { studio, here, must, emailOf } = require('./helpers-live');
const { fakeZoho, app, ENV, CHUNK, SECRETS } = require('./helpers-upload');
const { makeHttp } = require('../appsail/upload-http');
const WR = require('../appsail/workdrive-rules');
const U = require('../appsail/recording-upload-rules');

const ZOHO_ENV = { ZOHO_CLIENT_ID: 'client-id', ZOHO_CLIENT_SECRET: 'client-secret' };
const BIG = 2 * CHUNK;
const hashOf = (b) => 'sha256:' + crypto.createHash('sha256').update(b).digest('hex');
const said = [];
for (const k of ['log', 'warn', 'error']) {
  const real = console[k];
  console[k] = (...a) => { said.push(a.join(' ')); if (process.env.SAY) real(...a); };
}

// A studio whose hosts really have WorkDrive (the pretend one) and have allowed uploads.
async function setup({ laptops = 1, zoho = {} } = {}) {
  let s = null;
  const z = await fakeZoho({ clock: () => (s ? s.w.clock.now : Date.now()), idPrefix: 'FILEID', ...zoho });
  const fetch = (url, o) => { const to = z.rewrite(url); return globalThis.fetch(to.url, { ...o, headers: { ...(o && o.headers), ...to.headers } }); };
  const http = makeHttp({ rewrite: z.rewrite, headStart: 20 });
  // `s.fail(request)` true: that one call to WorkDrive is answered with an error.
  const uploadSend = async (o) => (s && s.fail && s.fail(o) ? { status: 500 } : http(o));
  s = await studio({ laptops, env: ZOHO_ENV, app: { fetch, uploadSend, uploadBig: BIG } });
  const env = { ...ENV, ...ZOHO_ENV };
  for (const who of ['ada', 'grace']) {
    s.connect(who, false);
    const user = { ada: '1', grace: '2' }[who];
    s.w.fake.data.WorkDriveLink.push({ ROWID: 'wd' + user, user_id: user, dc: 'in', zuid: 'z' + user, refresh_token: WR.encryptToken('MAIN-RT', env), email: emailOf(who), created: 1 });
    (s.w.fake.data.LabUploadPermission ||= []).push({ ROWID: 'up' + user, user_id: user, dc: 'in', zuid: 'z' + user, refresh_token: WR.encryptToken('NARROW-RT', env), created: 2 });
  }
  s.z = z;
  s.answers = [];
  // What laptop i asks about one of its takes.
  s.up = async (take, what, body = {}, i = 0, session = s.id) => {
    const l = s.laptops[i];
    const r = await l.call('upload', { laptop: s.ids[i], session, take, do: what, ...body });
    s.answers.push(r.text);
    return r;
  };
  s.stop = async (i = 0) => {
    must(await s.do('ada', 'record', { laptops: [s.ids[i]], on: false }));
    const take = (await s.agent(i)).session.take;
    await s.agent(i, { rec: { session: s.id, take, state: 'off' } });
  };
  s.take = async (i = 0) => { const take = await s.record(i); s.w.tick(20000); await s.beat(); await s.stop(i); return take; };
  s.close = async () => { await s.w.close(); await z.close(); };
  return s;
}

// What the recorder leaves for take n: the video is big enough for a session.
function recording(n) {
  const bytes = (size, seed) => Buffer.alloc(size, seed);
  const files = new Map([
    [`web/Take ${n} - Lab-01.mp4`, bytes(BIG + 100, 1)], [`web/cameras/Take ${n} - Lab-01.mp4`, bytes(3000, 2)],
    [`Take ${n} voices/Lab-01 mic.m4a`, bytes(2000, 3)], [`Take ${n}.lab.json`, Buffer.from('[]')], ['thumbnail.jpg', bytes(500, 4)],
  ]);
  const entry = {
    no: n, name: 'Tester 1', seconds: 20, log: `Take ${n}.lab.json`,
    devices: [{ name: 'Lab-01', screen: `web/Take ${n} - Lab-01.mp4`, camera: `web/cameras/Take ${n} - Lab-01.mp4`, mic: { path: `Take ${n} voices/Lab-01 mic.m4a`, offset: 0 } }],
  };
  return { files, entry, list: [...files].map(([path, b]) => ({ path, size: b.length, hash: hashOf(b) })) };
}

// The laptop's own sending, with the pass: a whole small file, or a big one's chunks.
async function sendWhole(z, a, data) {
  const edge = 'edge' + crypto.randomBytes(6).toString('hex');
  const body = Buffer.concat([Buffer.from(`--${edge}\r\nContent-Disposition: form-data; name="parent_id"\r\n\r\n${a.folder}\r\n--${edge}\r\nContent-Disposition: form-data; name="override-name-exist"\r\n\r\nfalse\r\n--${edge}\r\nContent-Disposition: form-data; name="content"; filename="${a.name}"\r\nContent-Type: application/octet-stream\r\n\r\n`), data, Buffer.from(`\r\n--${edge}--\r\n`)]);
  const to = z.rewrite(a.api + '/workdrive/api/v1/upload');
  return (await fetch(to.url, { method: 'POST', body, headers: { ...to.headers, Authorization: 'Zoho-oauthtoken ' + a.pass, 'Content-Type': 'multipart/form-data; boundary=' + edge } })).status;
}
async function sendChunk(z, a, data, from, pass = a.pass) {
  const piece = data.subarray(from, from + CHUNK);
  const to = z.rewrite(a.upload_host + '/workdrive-api/v1/stream/upload');
  const r = await fetch(to.url, { method: 'POST', body: piece, headers: { ...to.headers, Authorization: 'Zoho-oauthtoken ' + pass, 'upload-id': a.upload, 'Content-Range': `bytes ${from}-${from + piece.length - 1}/${data.length}`, 'x-streammode': '1' } });
  return { status: r.status, body: await r.json() };
}
async function sendFile(s, n, path, data, i = 0) {
  const a = must(await s.up(n, 'file', { path, size: data.length }, i));
  if (a.have) return;
  if (a.whole) return assert.equal(await sendWhole(s.z, a, data), 200);
  for (let at = 0; at < data.length; at += CHUNK) assert.equal((await sendChunk(s.z, a, data, at)).status, 200);
  must(await s.up(n, 'commit', { path, size: data.length, upload: a.upload }, i));
}
async function upload(s, n, i = 0) {
  const r = recording(n);
  const began = must(await s.up(n, 'start', { bytes: r.list.reduce((a, f) => a + f.size, 0) }, i));
  if (began.done) return began;
  for (const [path, data] of r.files) await sendFile(s, n, path, data, i);
  return must(await s.up(n, 'finish', { entry: r.entry, files: r.list }, i));
}

const live = (z) => [...z.files.values()].filter((f) => f.status === '1');
const pathOf = (z, f) => { const p = z.files.get(f.parent); return p && p.name !== 'Greenroom Lab' && p.parent && z.files.get(p.parent).name !== 'Greenroom Lab' ? pathOf(z, p) + '/' + f.name : f.name; };
const folderOf = (z) => live(z).filter((f) => f.folder && z.files.get(f.parent) && z.files.get(f.parent).name === 'Greenroom Lab');
const inFolder = (z, folder) => {
  const out = new Map();
  const go = (id, prefix) => { for (const f of live(z).filter((x) => x.parent === id)) if (f.folder) go(f.id, prefix + f.name + '/'); else out.set(prefix + f.name, f.data); };
  go(folder.id, '');
  return out;
};

test('the rules: what may be in a recording, and its names', () => {
  assert.ok(U.allowed('web/cameras/Take 1 - Mac.mp4', 1) && U.allowed('Take 1 voices/voices.json', 1) && U.allowed('thumbnail.jpg', 1) && U.allowed('Take 1.lab.json', 1));
  for (const bad of ['lab-web.json', 'greenroom-share.json', 'Take 10.lab.json', 'web/Take 2 - Mac.mp4', '../Take 1.x', 'other/Take 1.x', 'Take 1 "x".json', '/Take 1.x']) assert.equal(U.allowed(bad, 1), false, bad);
  assert.match(U.partName('web/Take 1 - Müller.mp4'), /^part-[0-9a-f]{20}\.mp4$/);
  assert.notEqual(U.partName('web/Take 1 - A.mp4'), U.partName('web/cameras/Take 1 - A.mp4'));
  assert.equal(U.fileList([{ path: 'Take 1.a', size: 1, hash: 'no' }], 1), null);
  const web = JSON.parse(U.labWeb({ no: 1, name: 'T', log: '../x', devices: [{ name: 'D', screen: 'not/listed.mp4' }] }, 1, [], []));
  assert.deepStrictEqual(web.takes[0].devices, [{ name: 'D' }]);
  assert.equal(U.labWeb({ no: 2 }, 1, [], []), null);
});

test('a recording goes up, plays on the recording page, and the laptop learns no id but its own folder’s and uploads’', async () => {
  const s = await setup({ zoho: { noSmallSessions: true, strictChunks: true } });
  try {
    await s.begin();
    must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: true }));
    const n = (await s.agent(0)).session.take;
    await s.agent(0, { rec: { session: s.id, take: n, state: 'on' } });
    must(await s.do('ada', 'section', { do: 'add', laptop: s.ids[0], name: 'Checkout' }));
    s.w.tick(20000); await s.beat(); await s.stop(0);
    assert.deepStrictEqual((await s.state()).recordings.map((t) => t.upload), [{ state: 'waiting' }]);
    assert.deepStrictEqual(await upload(s, n), { ok: true, done: true, state: 'linked', time: s.w.clock.now });
    const [folder, ...more] = folderOf(s.z);
    assert.equal(more.length, 0);
    const got = inFolder(s.z, folder);
    for (const [path, data] of recording(n).files) assert.ok(got.get(path) && got.get(path).equals(data), path);
    assert.deepStrictEqual([...got.keys()].filter((p) => p.includes('part-')), []);
    assert.equal(JSON.parse(got.get('lab-web.json')).takes[0].devices[0].tasks[0].name, 'Checkout');
    assert.equal(JSON.parse(got.get('greenroom-share.json')).files.length, recording(n).files.size + 1);

    // Said on the pages; the link is the owner's alone.
    s.w.tick(6000);
    const mine = (await s.state('ada')).recordings[0].upload;
    assert.equal(mine.state, 'done');
    assert.deepStrictEqual((await s.state('grace')).recordings[0].upload, { state: 'done' });
    const page = must(await s.w.call('ada', 'GET', '/api/lab/sessions/' + mine.recording));
    assert.match(JSON.stringify(page), /Checkout/);
    must(await s.do('ada', 'end'));
    assert.equal(must(await s.get('ada')).ended.takes[0].upload.recording, mine.recording);

    // No answer names a file, the parent folder or My Folders; nothing said out loud holds a token, an id or a name.
    const ids = new Set(s.answers.join(' ').match(/(ID-OF-|FILEID)[A-Z0-9-]+/g));
    for (const id of ids) assert.ok(id === folder.id || /^ID-OF-UPLOAD-/.test(id), id);
    assert.ok(!s.answers.join(' ').includes(mine.recording), 'nor the recording');
    assert.doesNotMatch(s.answers.join(' '), /MAIN-|RT\b|client-secret|example\.com/);
    assert.doesNotMatch(said.join('\n'), SECRETS);
    assert.doesNotMatch(said.join('\n'), /FILEID|Take |Checkout/);
  } finally { await s.close(); }
});

test('repeats and lost answers make nothing twice', async () => {
  const s = await setup();
  try {
    await s.begin();
    const n = await s.take();
    const r = recording(n);
    const one = must(await s.up(n, 'start', { bytes: 10 })), two = must(await s.up(n, 'start', { bytes: 10 }));
    assert.equal(one.folder, two.folder);
    // A small file sent, its answer lost: asking again finds it.
    const cam = `web/cameras/Take ${n} - Lab-01.mp4`, data = r.files.get(cam);
    const a = must(await s.up(n, 'file', { path: cam, size: data.length }));
    assert.equal(await sendWhole(s.z, a, data), 200);
    assert.equal(must(await s.up(n, 'file', { path: cam, size: data.length })).have, true);
    // A big one whose commit was answered to nobody.
    const video = `web/Take ${n} - Lab-01.mp4`, big = r.files.get(video);
    const b = must(await s.up(n, 'file', { path: video, size: big.length }));
    assert.equal((await s.up(n, 'commit', { path: video, size: big.length, upload: b.upload })).body.code, 'incomplete');
    assert.equal((await sendChunk(s.z, b, big, 0)).status, 200);
    const again = await sendChunk(s.z, b, big, 0);
    assert.deepStrictEqual([again.status, again.body.next_chunk.split('-')[0]], [412, String(CHUNK)]);
    for (let at = CHUNK; at < big.length; at += CHUNK) await sendChunk(s.z, b, big, at);
    must(await s.up(n, 'commit', { path: video, size: big.length, upload: b.upload }));
    must(await s.up(n, 'commit', { path: video, size: big.length, upload: b.upload }));
    await upload(s, n);
    assert.equal(must(await s.up(n, 'finish', { entry: r.entry, files: r.list })).done, true);
    assert.equal(must(await s.up(n, 'start', { bytes: 10 })).done, true);
    assert.equal(folderOf(s.z).length, 1);
    const names = live(s.z).filter((f) => !f.folder).map((f) => pathOf(s.z, f));
    assert.equal(names.length, new Set(names).size, names.join());
    assert.equal(s.w.data('LabPackage').length, 1);
    assert.equal(s.w.data('LabSession').length, 1);
  } finally { await s.close(); }
});

test('the recording is the host’s who started it; another laptop, session or take gets nothing', async () => {
  const s = await setup({ laptops: 2 });
  try {
    await s.begin();
    const first = await s.take(0);
    await s.pass(60000, ['grace', 'lin']);
    must(await s.do('grace', 'host', { do: 'takeover' }));
    for (const [take, i, session] of [[first, 1, s.id], [first, 0, 'f'.repeat(32)], [first + 5, 0, s.id]]) {
      assert.equal((await s.up(take, 'start', { bytes: 1 }, i, session)).body.code, 'no_take');
    }
    await upload(s, first);
    assert.equal(s.w.data('LabPackage')[0].owner_id, '1', 'still Ada’s');
    must(await s.do('grace', 'record', { laptops: [s.ids[0]], on: true }));
    const second = (await s.agent(0)).session.take;
    await s.agent(0, { rec: { session: s.id, take: second, state: 'on' } });
    s.w.tick(5000);
    must(await s.do('grace', 'record', { laptops: [s.ids[0]], on: false }));
    await s.agent(0, { rec: { session: s.id, take: second, state: 'off' } });
    must(await s.up(second, 'start', { bytes: 1 }));
    assert.equal(s.w.data('LabPackage')[1].owner_id, '2');
  } finally { await s.close(); }
});

test('without the connection or the permission nothing goes, and nothing records', async () => {
  const s = await setup();
  try {
    await s.begin();
    const n = await s.take();
    const r = recording(n);
    must(await s.up(n, 'start', { bytes: 1 }));
    const path = `Take ${n}.lab.json`;
    const a = must(await s.up(n, 'file', { path, size: 2 }));
    assert.ok(a.pass);
    s.allow('ada', false);
    s.w.tick(6000);
    assert.equal((await s.up(n, 'pass')).body.code, 'host_upload');
    assert.equal((await s.up(n, 'start', { bytes: 1 })).body.code, 'host_upload');
    assert.deepStrictEqual((await s.state()).recordings[0].upload, { state: 'problem', why: 'permission' });
    assert.equal((await s.do('ada', 'record', { laptops: [s.ids[0]], on: true })).body.code, 'host_upload');
    const lab = must(await s.w.call('ada', 'GET', `${s.L}/laptops?place=${s.place}`));
    assert.deepStrictEqual([lab.workdrive, lab.uploads], [true, false]);
    s.connect('ada', false);
    s.w.tick(6000);
    assert.equal((await s.up(n, 'file', { path, size: 2 })).body.code, 'host_workdrive');
    assert.deepStrictEqual((await s.state()).recordings[0].upload, { state: 'problem', why: 'workdrive' });
    assert.equal((await s.up(n, 'finish', { entry: r.entry, files: r.list })).status, 409);
  } finally { await s.close(); }
});

test('a file of the wrong size is not a recording: trashed, said, and not finished', async () => {
  const s = await setup();
  try {
    await s.begin();
    const n = await s.take();
    const r = recording(n);
    must(await s.up(n, 'start', { bytes: 1 }));
    const path = `web/cameras/Take ${n} - Lab-01.mp4`, data = r.files.get(path);
    const a = must(await s.up(n, 'file', { path, size: data.length }));
    assert.equal(await sendWhole(s.z, a, data.subarray(0, 10)), 200);
    assert.equal((await s.up(n, 'finish', { entry: r.entry, files: r.list })).body.code, 'missing');
    assert.ok(!must(await s.up(n, 'file', { path, size: data.length })).have);
    assert.equal(live(s.z).filter((f) => f.name === a.name).length, 0);
    assert.equal(s.w.data('LabPackage')[0].committed, 0);
    // A session that WorkDrive no longer knows (they last seven days).
    assert.equal((await s.up(n, 'commit', { path: `web/Take ${n} - Lab-01.mp4`, size: BIG, upload: 'ID-OF-UPLOAD-none' })).status >= 400, true);
    for (const bad of [{ path: 'Take 99.x', size: 1 }, { path, size: -1 }]) assert.equal((await s.up(n, 'file', bad)).status, 400);
    assert.equal((await s.up(n, 'nothing')).status, 400);
  } finally { await s.close(); }
});

test('the permission: allowed once, kept encrypted, gone with the connection', async () => {
  const h = await app({ env: { ...ENV, LAB_UPLOAD_TRIAL: '' } });
  try {
    const rows = () => h.fake.data.LabUploadPermission || [];
    assert.equal((await h.call('POST', '/api/labs/upload-permission/start', { body: {} })).status, 404, 'the trial’s form, with the trial off');
    const r = await h.allow('ada@example.com', {}, { lasting: true, next: '/live/?place=abc' });
    assert.equal(r.status, 200);
    assert.equal(r.back.headers.get('location'), '/live/?place=abc&allow=finish');
    assert.equal(new URL(r.start.body.url).searchParams.get('scope'), 'WorkDrive.files.CREATE,ZohoFiles.files.CREATE');
    assert.equal(rows().length, 1);
    assert.doesNotMatch(JSON.stringify(rows()), /NARROW-RT|NARROW-AT/);
    await h.allow('ada@example.com', {}, { lasting: true, next: 'https://elsewhere.example/' });
    assert.equal(rows().length, 1);
    // The probe left nothing behind.
    assert.deepStrictEqual(live(h.z).filter((f) => f.folder && f.parent === 'ID-OF-MYFOLDERS'), []);
    h.z.mainAccount = false;
    const other = await h.allow('ada@example.com', {}, { lasting: true });
    assert.deepStrictEqual([other.status, other.body.code], [409, 'other_account']);
    // Disconnected (in Greenroom): the next look removes it.
    h.fake.data.WorkDriveLink.length = 0;
    assert.equal((await h.call('POST', '/api/internal/lab-purge', { headers: {} })).status, 404);
  } finally { await h.close(); }
});

// ---- crew notes (CR17) go with the recording, as the Mac app's notes.jsonl
const notesOf = (got) => String(got.get('notes.jsonl') || '').split('\n').filter(Boolean).map((l) => JSON.parse(l));

test('the crew’s notes on that laptop’s recording go up with it; not chat, not another’s, not one written after', async () => {
  const s = await setup({ laptops: 2 });
  try {
    await s.begin();
    const n = await s.record(0);
    await s.record(1);
    const say = async (who, kind, text, i = 0) => must(await s.do(who, 'say', { kind, laptop: s.ids[i], text }));
    s.w.tick(5000); await s.beat();
    await say('grace', 'note', 'Missed the basket icon.');
    await say('ada', 'chat', 'Chat stays here');
    await say('ada', 'note', 'Other laptop', 1);
    s.w.tick(7000); await s.beat();
    await say('lin', 'note', 'Found it');
    s.w.tick(8000); await s.beat();
    await s.stop(0);
    await say('ada', 'note', 'After it stopped');

    // The first try fails while the notes are written; the next writes one file, with each note once.
    const r = recording(n);
    must(await s.up(n, 'start', { bytes: 10 }));
    for (const [path, data] of r.files) await sendFile(s, n, path, data);
    let failed = 0;
    s.fail = (o) => o.method === 'POST' && o.url.endsWith('/upload') && String(o.body).includes('filename="lab-web.json"') && !failed++;
    assert.equal((await s.up(n, 'finish', { entry: r.entry, files: r.list })).status, 503);
    assert.equal(notesOf(inFolder(s.z, folderOf(s.z)[0])).length, 2, 'the notes were already written');
    assert.equal(must(await s.up(n, 'finish', { entry: r.entry, files: r.list })).done, true);

    const [folder] = folderOf(s.z), got = inFolder(s.z, folder);
    assert.equal(live(s.z).filter((f) => f.name === 'notes.jsonl').length, 1);
    const notes = notesOf(got);
    assert.deepStrictEqual(notes.map((x) => [x.atMs, x.text, x.author, x.laptop, x.tester, x.timedFrom, x.v]),
      [[5000, 'Missed the basket icon.', 'Grace', 'Lab-01', 'Tester 1', `Take ${n}`, 2], [12000, 'Found it', 'Lin', 'Lab-01', 'Tester 1', `Take ${n}`, 2]]);
    for (const x of notes) { assert.match(x.id, /^[0-9A-F]{8}-[0-9A-F]{4}-4[0-9A-F]{3}-8[0-9A-F]{3}-[0-9A-F]{12}$/); assert.match(x.markedAt, /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/); }
    assert.notEqual(notes[0].id, notes[1].id);
    assert.doesNotMatch(String(got.get('notes.jsonl')), /@|Chat stays|Other laptop|After it/);
    assert.equal(JSON.parse(got.get('lab-web.json')).notes, 'notes.jsonl');
    assert.ok(JSON.parse(got.get('greenroom-share.json')).files.some((f) => f.path === 'notes.jsonl' && f.size === got.get('notes.jsonl').length));
    // The laptop is told nothing of them (CR16).
    assert.doesNotMatch(s.answers.join(' '), /basket|Found it|Grace|notes/);

    // The recording page: the owner, and somebody who may only view.
    s.w.tick(6000);
    const id = (await s.state('ada')).recordings.find((x) => x.upload.state === 'done').upload.recording;
    must(await s.w.call('ada', 'POST', `/api/lab/sessions/${id}/share`, { email: emailOf('sam'), role: 'view' }));
    for (const who of ['ada', 'sam']) {
      const view = must(await s.w.call(who, 'GET', `/api/lab/sessions/${id}/view`));
      assert.equal(view.canEdit, who === 'ada');
      assert.ok(view.notes && view.notes.url, who);
      const text = (await s.w.call(who, 'GET', view.notes.url)).text;
      assert.match(text, /Missed the basket icon/);
    }
  } finally { await s.close(); }
});

test('a recording with no notes gets no notes file', async () => {
  const s = await setup();
  try {
    await s.begin();
    const n = await s.take();
    await upload(s, n);
    const got = inFolder(s.z, folderOf(s.z)[0]);
    assert.ok(!got.has('notes.jsonl'));
    assert.ok(!('notes' in JSON.parse(got.get('lab-web.json'))));
  } finally { await s.close(); }
});

test('the list of recordings says where each one is: on the laptop, going up, in WorkDrive; one deleted for good stays deleted', async () => {
  const s = await setup();
  try {
    await s.begin();
    must(await s.do('ada', 'record', { laptops: [s.ids[0]], on: true }));
    const n = (await s.agent(0)).session.take;
    await s.agent(0, { rec: { session: s.id, take: n, state: 'on' } });
    must(await s.do('ada', 'section', { do: 'add', laptop: s.ids[0], name: 'Checkout' }));
    const list = async (who = 'ada') => must(await s.w.call(who, 'GET', '/api/lab/sessions'));
    // Still recording: nothing to list.
    assert.deepStrictEqual((await list()).waiting, []);
    s.w.tick(20000); await s.beat(); await s.stop(0);

    let got = await list();
    assert.deepStrictEqual(got.sessions, []);
    assert.equal(got.waiting.length, 1);
    const w = got.waiting[0];
    assert.match(w.id, /^w-[0-9a-f]{32}-[0-9a-f]{32}-\d+$/);
    assert.deepStrictEqual(w.parts.map((p) => [p.n, p.from, p.to, typeof p.name]), [[1, w.parts[0].from, 20, 'string']]);
    assert.deepStrictEqual({ device: w.device, sections: w.sections, length: w.length, upload: w.upload }, { device: 'Lab-01', sections: 1, length: 20, upload: { state: 'waiting' } });
    assert.deepStrictEqual((await list('grace')).waiting, [], 'only the person whose recording it is');

    const r = recording(n);
    const total = r.list.reduce((a, f) => a + f.size, 0);
    must(await s.up(n, 'start', { bytes: total }));
    got = await list();
    assert.deepStrictEqual(got.waiting, []);
    assert.equal(got.sessions.length, 1);
    assert.deepStrictEqual(got.sessions[0].upload, { state: 'uploading' }, 'no percentage before the laptop says one');
    assert.equal(got.sessions[0].hasPackage, false);
    assert.equal(got.sessions[0].device, 'Lab-01');
    must(await s.up(n, 'progress', { done: Math.round(total * 0.4), total }));
    const percent = (await list()).sessions[0].upload.percent;
    assert.ok(percent >= 39 && percent <= 40, String(percent));

    for (const [path, data] of r.files) await sendFile(s, n, path, data);
    must(await s.up(n, 'finish', { entry: r.entry, files: r.list }));
    got = await list();
    const [done] = got.sessions;
    assert.equal(done.upload, undefined);
    assert.strictEqual(done.parts, undefined, 'the copy says its own sections');
    assert.deepStrictEqual({ hasPackage: done.hasPackage, device: done.device, sections: done.sections, length: done.length }, { hasPackage: true, device: 'Lab-01', sections: 1, length: 20 });
    assert.equal(must(await s.w.call('ada', 'GET', '/api/lab/sessions/' + done.id)).session.device, 'Lab-01');

    must(await s.w.call('ada', 'POST', `/api/lab/sessions/${done.id}/trash`, {}));
    assert.deepStrictEqual((await list()).waiting, [], 'in Recently deleted is not waiting');
    must(await s.w.call('ada', 'DELETE', `/api/lab/sessions/${done.id}`, {}));
    s.w.tick(2000);
    got = await list();
    assert.deepStrictEqual([got.sessions, got.waiting], [[], []]);
    assert.equal(JSON.parse((await s.up(n, 'start', { bytes: total })).text).code, 'deleted_for_good', 'the laptop does not send it again');
  } finally { await s.close(); }
});
