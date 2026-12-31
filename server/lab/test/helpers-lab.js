'use strict';
// Lab (appsail/lab.js, with the modules ../build.sh copied there) with a fake Data Store and a fake WorkDrive, beside Greenroom's own library
// (from server/questions) over the same two, so a test can see that neither touches the other.
const { Readable } = require('node:stream');
const { makeAuth } = require('../appsail/auth');
const { makeLab } = require('../appsail/lab');
const { makeLibrary } = require('../../questions/appsail/library');
const { makePackages } = require('../../questions/appsail/packages');
const { WdError } = require('../appsail/workdrive');
const { fakeLib } = require('../../questions/test/helpers-lib');

const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada', last_name: 'L' };
const MEERA = { user_id: 2, email_id: 'meera@x.org', first_name: 'Meera', last_name: 'Nair' };
const VIC = { user_id: 3, email_id: 'vic@x.org', first_name: 'Vic' };
const OUT = { user_id: 4, email_id: 'out@x.org', first_name: 'Out' };
const PAGE = { 'x-greenroom': '1' };
const ENV = { ZOHO_CLIENT_SECRET: 'test-secret', LAB_EMAIL_DOMAINS: 'x.org' };   // the signed addresses need a key
const T0 = 1_700_000_000_000;

const D = 'This Mac';
const MANIFEST = () => ({
  v: 1,
  takes: [{
    no: 1, name: 'Take 1', seconds: 20.4, log: 'Take 1.lab.json', transcript: 'Take 1.transcript.json', controlRoom: 'Take 1 voices/Control room.m4a',
    devices: [{
      name: D, screen: `web/Take 1 - ${D}.mp4`, camera: `web/cameras/Take 1 - ${D}.mp4`,
      mic: { path: `Take 1 voices/${D} mic.m4a`, offset: 0.12 }, sound: { path: `Take 1 voices/${D} sound.m4a`, offset: -0.1 },
      data: Object.fromEntries(['pointer', 'events', 'web', 'gaze', 'screens', 'activity', 'newbie'].map((k) => [k, `Take 1.${D}.${k}.json`])),
    }],
  }],
  notes: 'notes.jsonl',
});
const LOG = [
  { v: 1, id: 'a', t: 10, kind: 'control.click', actor: 'observer', device: D, payload: { x: 0.5, y: 0.25, button: 'left', ok: true } },
  { v: 1, id: 'b', t: 20, kind: 'keys.sent', actor: 'observer', payload: { detail: 'Command V', reason: 'SECRET-TYPED' } },
  { v: 1, id: 'c', t: 30, kind: 'command', actor: 'observer', payload: { command: 'open_url', detail: 'bank.example', ok: true } },
  { v: 1, id: 'd', t: 40, kind: 'network.switch', actor: 'observer', payload: { detail: 'HomeWifi' } },
  { v: 1, id: 'e', t: 50, kind: 'mark.begin', actor: 'observer', payload: { tool: 'pen', points: [[0, 1]], secretNew: 'x' } },
  { v: 1, id: 'f', t: 60, kind: 'gaze.calibration', actor: 'tester', payload: { x: 0.1, y: 0.1 } },
];

// The package's files: path -> content.
function contents(manifest = MANIFEST()) {
  const files = {
    'greenroom-share.json': '{"files":[]}', 'session.json': '{}', 'thumbnail.jpg': 'JPG', 'lab-web.json': typeof manifest === 'string' ? manifest : JSON.stringify(manifest),
    'Take 1.lab.json': JSON.stringify(LOG), 'Take 1.transcript.json': '{"words":[]}', 'notes.jsonl': '{"text":"a note"}\n',
    [`web/Take 1 - ${D}.mp4`]: 'SCREENVIDEO', [`web/cameras/Take 1 - ${D}.mp4`]: 'CAMERAVIDEO',
    'Take 1 voices/Control room.m4a': 'ROOM', [`Take 1 voices/${D} mic.m4a`]: 'MIC', [`Take 1 voices/${D} sound.m4a`]: 'SOUND',
  };
  for (const k of ['pointer', 'events', 'web', 'gaze', 'screens', 'activity', 'newbie']) files[`Take 1.${D}.${k}.json`] = JSON.stringify({ kind: k });
  return files;
}

function fakeDrive() {
  const d = { folders: {}, data: {}, sizes: {}, trashed: [], down: false, hold: false, held: [], n: 0 };
  // A folder tree under `root` from {path: content}.
  d.put = (root, files) => {
    d.folders[root] = [];
    for (const [path, content] of Object.entries(files)) {
      const parts = path.split('/');
      let at = root;
      for (const name of parts.slice(0, -1)) {
        let sub = d.folders[at].find((c) => c.name === name && c.folder);
        if (!sub) { sub = { id: 'DIR' + (++d.n), name, folder: true }; d.folders[at].push(sub); d.folders[sub.id] = []; }
        at = sub.id;
      }
      const id = 'FILE' + (++d.n);
      d.folders[at].push({ id, name: parts[parts.length - 1], size: Buffer.byteLength(content) });
      d.data[id] = content;
    }
  };
  d.idOf = (name) => Object.values(d.folders).flat().find((c) => c.name === name).id;
  const jres = (json, status = 200) => ({ ok: status < 400, status, json: async () => json, arrayBuffer: async () => Buffer.from(JSON.stringify(json)) });
  d.fetch = async (url, o = {}) => {
    if (d.down) throw new Error('network');
    let m;
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)\/files\?/.exec(url))) return jres({ data: (d.folders[m[1]] || []).map((c) => ({ id: c.id, attributes: { name: c.name, is_folder: !!c.folder, storage_info: { size_in_bytes: c.size || 0 } } })) });
    if (o.method === 'GET' && (m = /\/files\/([^/?]+)$/.exec(url))) return d.folders[m[1]] ? jres({ data: { id: m[1] } }) : jres({}, 404);
    if (o.method === 'POST' && url.endsWith('/links')) return jres({ data: { attributes: { download_url: 'https://dl.example/' + JSON.parse(o.body).data.attributes.resource_id } } });
    if (o.method === 'PATCH') { d.trashed.push(/files\/([^/?]+)$/.exec(url)[1]); return jres({ data: {} }); }
    if (o.method === 'GET' && (m = /\/v1\/workdrive\/download\/(\w+)$/.exec(url))) {
      const text = d.data[m[1]];
      if (text === undefined) return jres({}, 404);
      if (d.hold) { const body = new Readable({ read() {} }); d.held.push(body); body.push(text.slice(0, 1)); return { ok: true, status: 200, headers: new Headers({ 'content-length': String(text.length) }), body }; }
      return new Response(text, { status: 200, headers: { 'content-length': String(Buffer.byteLength(text)) } });
    }
    return jres({}, 404);
  };
  d.workdrive = { connected: new Set(['1']), async tokenFor(uid) {
    if (!d.workdrive.connected.has(String(uid))) throw new WdError(409, 'not_connected', 'x');
    return { accessToken: 'OWNER-TOKEN', dc: 'in', api: 'https://wd.example', upload: 'https://up.example', download: 'https://dl.example' };
  } };
  return d;
}

async function drain(r) {
  if (!r.body || typeof r.body.pipe !== 'function') return r;
  const parts = [];
  for await (const c of r.body) parts.push(Buffer.from(c));
  r.done();
  return { ...r, text: Buffer.concat(parts).toString('utf8') };
}

function setup({ deliver = null } = {}) {
  const { lib, backend } = fakeLib();
  const clock = { now: T0 + 60_000 };
  const drive = fakeDrive();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const lab = makeLab({ auth, libFor: () => lib, workdrive: drive.workdrive, fetch: drive.fetch, clock: () => clock.now, deliver, mailFrom: () => 'no-reply@x.org', origin: () => 'https://site.example', env: ENV });
  const packages = makePackages({ libFor: () => lib, workdrive: drive.workdrive, fetch: drive.fetch, clock: () => clock.now, env: ENV });
  const library = makeLibrary({ auth, libFor: () => lib, packages, crewFor: () => [], clock: () => clock.now, env: ENV });
  const run = (handler) => (user, method, path, o = {}) => {
    const url = new URL(path, 'http://x');
    const headers = o.headers || PAGE;
    return handler.handle({ method, path: url.pathname, query: Object.fromEntries(url.searchParams), req: { user, headers }, headers, body: o.body || {}, store: {}, now: clock.now });
  };
  return { lab, packages, library, call: run(lab), greenroom: run(library), backend, lib, drive, clock };
}

// A committed Lab recording of Ada's, as the Mac leaves it.
async function published(s, { key = 'run-1', title = 'Sign-up test', files = contents(), folder = 'PKGFOLDER1' } = {}) {
  s.drive.put(folder, files);
  const made = await s.call(ADA, 'POST', '/api/lab/packages', { body: { key, title, lengthSeconds: 20 } });
  const base = `/api/lab/sessions/${made.body.id}/package`;
  await s.call(ADA, 'POST', base + '/begin', { body: { folderId: folder, totalBytes: 100 } });
  const poster = s.drive.folders[folder].find((c) => c.name === 'thumbnail.jpg');
  const listed = s.drive.folders[folder].find((c) => c.name === 'greenroom-share.json');
  const done = await s.call(ADA, 'POST', base + '/commit', { body: { folderId: folder, size: 100, lengthSeconds: 20, files: [{ path: listed.name, id: listed.id, size: listed.size }, ...(poster ? [{ path: poster.name, id: poster.id, size: poster.size, poster: true }] : [])] } });
  return { id: made.body.id, made, done };
}
const share = (s, id, user, role, by = ADA) => s.call(by, 'POST', `/api/lab/sessions/${id}/share`, { body: { email: user.email_id, role } });
const ticketOf = (url) => new URL(url, 'http://x').searchParams.get('t');

module.exports = { fakeDrive, ADA, MEERA, VIC, OUT, PAGE, T0, D, LOG, MANIFEST, contents, setup, published, share, drain, ticketOf };
