// A studio whose hosts have the pretend WorkDrive, and a laptop's whole upload of a recording. Used by recording-upload.test.js and live-words.test.js.
'use strict';
const assert = require('node:assert');
const crypto = require('node:crypto');
const { studio, must, emailOf } = require('./helpers-live');
const { fakeZoho, ENV, CHUNK } = require('./helpers-upload');
const { makeHttp } = require('../appsail/upload-http');
const WR = require('../appsail/workdrive-rules');

const ZOHO_ENV = { ZOHO_CLIENT_ID: 'client-id', ZOHO_CLIENT_SECRET: 'client-secret' };
const BIG = 2 * CHUNK;
const hashOf = (b) => 'sha256:' + crypto.createHash('sha256').update(b).digest('hex');
const said = [];
for (const k of ['log', 'warn', 'error']) {
  const real = console[k];
  console[k] = (...a) => { said.push(a.join(' ')); if (process.env.SAY) real(...a); };
}

// A studio whose hosts really have WorkDrive (the pretend one) and have allowed uploads.
async function setup({ laptops = 1, zoho = {}, env: more = {} } = {}) {
  let s = null;
  const z = await fakeZoho({ clock: () => (s ? s.w.clock.now : Date.now()), idPrefix: 'FILEID', ...zoho });
  // `s.breakAt(url, options)` true: that fetch gets no answer.
  const fetch = (url, o = {}) => { if (s && s.breakAt && s.breakAt(url, o)) return Promise.reject(new Error('network')); const to = z.rewrite(url); return globalThis.fetch(to.url, { ...o, headers: { ...(o && o.headers), ...to.headers } }); };
  const http = makeHttp({ rewrite: z.rewrite, headStart: 20 });
  // `s.fail(request)` true: that one call to WorkDrive is answered with an error.
  const uploadSend = async (o) => (s && s.fail && s.fail(o) ? { status: 500 } : http(o));
  s = await studio({ laptops, env: { ...ZOHO_ENV, ...more }, app: { fetch, uploadSend, uploadBig: BIG } });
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
// The recordings' own folders (not "Crew chats", which is beside them).
const folderOf = (z) => live(z).filter((f) => f.folder && z.files.get(f.parent) && z.files.get(f.parent).name === 'Greenroom Lab' && / [0-9a-f]{6}$/.test(f.name));
// Every recording's chat file (CR52), wherever it is; and the one of the recording in `folder`.
const chats = (z) => live(z).filter((f) => !f.folder && f.name.endsWith(' chat.jsonl'));
const chatOf = (z, folder) => chats(z).find((f) => f.name.slice(-23, -17) === folder.name.slice(-6));
const inFolder = (z, folder) => {
  const out = new Map();
  const go = (id, prefix) => { for (const f of live(z).filter((x) => x.parent === id)) if (f.folder) go(f.id, prefix + f.name + '/'); else out.set(prefix + f.name, f.data); };
  go(folder.id, '');
  return out;
};

module.exports = { setup, recording, sendWhole, sendChunk, sendFile, upload, live, pathOf, folderOf, inFolder, chats, chatOf, said, hashOf, BIG, ZOHO_ENV };
