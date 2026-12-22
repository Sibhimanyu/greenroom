'use strict';
// A saved session with sections, people, a cloud copy with section clips, and the library, packages and ledger wired together (sections.md tests).
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { Readable } = require('node:stream');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makePackages } = require('../appsail/packages');
const { makeCohost } = require('../appsail/cohost');
const { loadSectionData } = require('../appsail/library-sections');
const SR = require('../appsail/section-rules');
const { fakeLib } = require('./helpers-lib');

const U = (id, email, name) => ({ user_id: id, email_id: email, first_name: name });
const ADA = U(1, 'ada@x.org', 'Ada'), VIC = U(3, 'vic@x.org', 'Vic'), WIL = U(5, 'wil@x.org', 'Wil'), EVA = U(6, 'eva@x.org', 'Eva'), ED = U(7, 'ed@x.org', 'Ed'), OUT = U(4, 'out@x.org', 'Out');
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000;
const ENV = { ZOHO_CLIENT_SECRET: 'test-secret' };
const A = 's0000000a', B = 's0000000b';
const bytes = Buffer.alloc(100000, 7);

const ev = (seq, eid, kind, at, o = {}) => ({ seq: String(seq), eid, kind, ver: o.ver || 1, cid: o.cid || 'c' + seq, by: { id: 'mac', name: 'Host', role: 'host' }, to: '', at, take_ms: o.take_ms ?? null, end_ms: o.end_ms ?? null, take_no: o.take_no ?? null, data: o.data || {}, deleted: !!o.deleted });

function fakeStore() {
  let seq = 100;
  const s = {
    events: [
      ev(1, 'r1', 'rec.start', T0 + 1000, { take_no: 1 }), ev(2, 'r2', 'rec.stop', T0 + 101000),
      ev(3, A, 'section.start', T0 + 1500, { take_ms: 0, take_no: 1, data: { name: 'Asha', source: 'auto' } }),
      ev(4, B, 'section.start', T0 + 31000, { take_ms: 30000, take_no: 1, data: { name: 'Ben', source: 'auto', assignee: { email: 'ben@x.org', name: 'Ben' } } }),
      ev(5, 'qq1', 'question', T0 + 11000, { take_ms: 10000, take_no: 1, data: { qid: '1', text: 'Q in A' } }),
      ev(6, 'qq2', 'question', T0 + 50000, { take_ms: 49000, take_no: 1, data: { qid: '2', text: 'Q in B' } }),
    ],
    readFails: false,
    async getSession() { return null; },
    async insertSessionEvent(key, e) { const q = String(++seq); s.events.push({ ...JSON.parse(JSON.stringify(e)), seq: q }); return { seq: q }; },
    async listSessionEvents() { if (s.readFails) throw new Error('store down'); return JSON.parse(JSON.stringify(s.events)); },
    async listQuestions() { return [{ id: '1', text: 'Q in A', name: 'x', votes: 1, status: 'answered', created: T0 + 11000 }, { id: '2', text: 'Q in B', name: 'y', votes: 0, status: 'new', created: T0 + 50000 }]; },
    async listCrewRecords() {
      const note = (id, at, take, text) => ({ record: { kind: 'note', id, seq: id, by: { name: 'Ana', role: 'operator' }, text, at, take, takeEnd: null, deleted: false, reactions: {} } });
      return [note('n1', T0 + 11000, 10, 'note in A'), note('n2', T0 + 41000, 40, 'note in B'), { record: { kind: 'message', id: 'm1', seq: 'm1', from: { id: 'host' }, to: 'c1', text: 'private', at: T0 + 12000 } }];
    },
    async listReactionBuckets() { return [{ t: T0 + 11000, take: 10, counts: { '👏': 2 } }, { t: T0 + 41000, take: 40, counts: { '👏': 5 } }]; },
  };
  return s;
}

async function world({ files = true, missing = [] } = {}) {
  const { lib, backend } = fakeLib({ missing });
  const now = { v: T0 + 3_600_000 };
  const store = fakeStore();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const st = { calls: [], connected: true };
  const kid = (name, id, size, folder = false) => ({ id, attributes: { name, is_folder: folder, storage_info: { size_in_bytes: size } } });
  const tree = {
    PKGFOLDER1: [kid('greenroom-share.json', 'mf', 7), kid('Take 1.mp4', 'vid1', bytes.length), kid('poster.jpg', 'img1', 50), kid('sections', 'SECF', 0, true)],
    SECF: files ? [kid('s0000000a-1.mp4', 'clipA1', bytes.length), kid('s0000000b-1.mp4', 'clipB1', bytes.length)] : [],
  };
  const fetch = async (url, o = {}) => {
    let m;
    st.calls.push({ url, auth: o.headers && o.headers.Authorization });
    if ((m = /\/files\/([^/?]+)\/files\?/.exec(url))) return { ok: true, status: 200, json: async () => ({ data: tree[m[1]] || [] }) };
    if (/\/files\/PKGFOLDER1$/.test(url)) return { ok: true, status: 200, json: async () => ({ data: { id: 'PKGFOLDER1' } }) };
    if (o.method === 'GET' && /\/v1\/workdrive\/download\/mf$/.test(url)) return { ok: true, status: 200, arrayBuffer: async () => new TextEncoder().encode('{"files":[]}').buffer };
    if ((m = /\/v1\/workdrive\/download\/(\w+)/.exec(url))) {
      const r = /bytes=(\d+)-(\d+)/.exec(o.headers.Range); const a = Number(r[1]), b = Math.min(Number(r[2]), bytes.length - 1);
      st.lastDownload = m[1];
      return { ok: true, status: 206, headers: new Map([['content-range', `bytes ${a}-${b}/${bytes.length}`]]), body: Readable.from([bytes.subarray(a, b + 1)]) };
    }
    return { ok: false, status: 404, json: async () => ({}) };
  };
  const workdrive = { async tokenFor() { return { accessToken: 'OWNER-TOKEN', dc: 'in', api: 'https://www.zohoapis.in', upload: 'https://upload.zoho.in', download: 'https://download.zoho.in' }; } };
  const packages = makePackages({ libFor: () => lib, workdrive, fetch, clock: () => now.v, env: ENV, sectionsFor: async (req, row) => (await loadSectionData({ store, row })).sections });
  const cohost = makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: () => ({ unref() {} }), startSeq: 0, clock: () => now.v });
  const library = makeLibrary({ auth, libFor: () => lib, packages, crewFor: () => [], appendSection: (a) => cohost.appendSectionEvent(a) });
  const call = (user, method, path, body, query) => library.handle({ method, path, req: { user, headers: PAGE }, headers: PAGE, body: body || {}, query: query || {}, store, now: now.v });
  const c = await call(ADA, 'POST', '/api/library/packages', { key: 'k1', title: 'Launch', lengthSeconds: 100 });
  const id = c.body.id;
  await call(ADA, 'POST', `/api/library/sessions/${id}/package/begin`, { folderId: 'PKGFOLDER1', totalBytes: 1 });
  const done = await call(ADA, 'POST', `/api/library/sessions/${id}/package/commit`, { folderId: 'PKGFOLDER1', size: 1, lengthSeconds: 100, files: [{ path: 'greenroom-share.json', id: 'mf', size: 7 }] });
  assert.equal(done.status, 200, JSON.stringify(done.body));
  const timeline = { v: 1, startedAt: T0 + 1000, length: 100, pauses: [[1, 2]], clips: [{ id: 'cl1', start: 5, end: 9 }, { id: 'cl2', start: 60, end: 70 }], questions: [{ id: '1', asked: 10, shows: [], answered: null }, { id: '2', asked: 49, shows: [], answered: null }] };
  await lib.update('LibSession', id, { code: '123456', owner_name: 'Ada', owner_email: 'ada@x.org', started: T0, ended: T0 + 200000, youtube_id: 'abcdefghijk', session_key: 'k1abc', timeline: JSON.stringify(timeline) });
  const clip = (sid, n, file, o = {}) => lib.insert('LibSectionClip', { session: id, section: sid, take_no: 1, start_ms: sid === A ? 0 : 30000, end_ms: sid === A ? 30000 : 100000, clip_start_ms: sid === A ? 0 : 29000, folder_id: 'SECF', file_id: file, name: `${sid}-${n}.mp4`, size: bytes.length, length_ms: 30000, state: 'ready', by_user: '1', by_name: 'Ada', made: now.v, updated: now.v, done_bytes: bytes.length, ...o });
  const share = (who, body) => call(ADA, 'POST', `/api/library/sessions/${id}/share`, { email: who.email_id, ...body });
  return { lib, backend, store, call, packages, library, id, now, st, clip, share, base: `/api/library/sessions/${id}`, cohost };
}
const ticketOf = (url) => new URL(url, 'http://x').searchParams.get('t');
async function drain(r) { const chunks = []; if (r.body) for await (const c of r.body) chunks.push(c); r.done(); return Buffer.concat(chunks); }
const PART_A = { scope: { mode: 'sections', sections: [A], video: 'part' } };
const WHOLE_B = { scope: { mode: 'sections', sections: [B], video: 'whole' } };


module.exports = { U, ADA, VIC, WIL, EVA, ED, OUT, PAGE, T0, ENV, A, B, bytes, ev, fakeStore, world, ticketOf, drain, PART_A, WHOLE_B };
