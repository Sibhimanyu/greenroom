'use strict';
// Upload to YouTube from the server (docs/specs/youtube-publish.md): through library.handle and the connect routes, with fakes for the
// owner's WorkDrive (Range reads) and YouTube (a resumable endpoint that records chunk ranges, fails, crashes and reports its offset).
const test = require('node:test');
const assert = require('node:assert/strict');
const { Readable } = require('node:stream');
const { makeAuth } = require('../appsail/auth');
const { makeLibrary } = require('../appsail/library');
const { makeYouTube } = require('../appsail/youtube');
const { makePublisher } = require('../appsail/youtube-publish');
const R = require('../appsail/youtube-rules');
const { fakeLib } = require('./helpers-lib');

const KEY = Buffer.alloc(32, 7).toString('base64');
const ENV = { CONNECTIONS_KEY: KEY, GOOGLE_CLIENT_ID: 'gid', GOOGLE_CLIENT_SECRET: 'gsecret', PUBLIC_ORIGIN: 'https://gr.example' };
const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };      // owner
const VIC = { user_id: 3, email_id: 'vic@x.org', first_name: 'Vic' };      // can edit
const WES = { user_id: 4, email_id: 'wes@x.org', first_name: 'Wes' };      // can view
const OUT = { user_id: 5, email_id: 'out@x.org', first_name: 'Out' };      // stranger
const PAGE = { 'x-greenroom': '1' };
const T0 = 1_700_000_000_000;
const SESSION_URL = 'https://upload.example/session-1';
const BODY = { channelId: 'UCada', title: 'Launch <b>day</b>', description: 'About it', privacy: 'unlisted', madeForKids: false };
const CHUNK = 256 * 1024;

const SOURCE = Buffer.alloc(700001); for (let i = 0; i < SOURCE.length; i++) SOURCE[i] = (i * 31 + 7) % 251;   // an odd size on purpose

// A YouTube resumable endpoint. Options say how it misbehaves; everything it saw is in `log`.
function fakeYouTube(opts = {}) {
  const st = { committed: 0, bytes: Buffer.alloc(0), puts: [], queries: 0, starts: [], metadata: null, deleted: false, refreshes: 0, done: false, hung: false, opts, putCount: 0 };
  st.fetch = async (url, o = {}) => {
    const h = o.headers || {};
    if (url === R.TOKEN_ENDPOINT) { st.refreshes++; return { ok: true, status: 200, json: async () => ({ access_token: 'YTACCESS' + st.refreshes, expires_in: 3600 }) }; }
    if (url === R.UPLOAD_START_URL) {
      st.starts.push({ auth: h.Authorization, len: h['X-Upload-Content-Length'] });
      st.metadata = JSON.parse(o.body);
      if (opts.startError) return { ok: false, status: 403, headers: new Map(), json: async () => ({ error: { errors: [{ reason: opts.startError }], message: 'x' } }) };
      return { ok: true, status: 200, headers: new Map([['location', SESSION_URL]]), json: async () => ({}) };
    }
    if (url === SESSION_URL && o.method === 'DELETE') { st.deleted = true; return { ok: false, status: 499, headers: new Map(), json: async () => ({}) }; }
    if (url === SESSION_URL && o.method === 'PUT') {
      const cr = h['Content-Range'];
      if (/^bytes \*\//.test(cr)) {
        st.queries++;
        if (st.done) return { ok: true, status: 200, headers: new Map(), json: async () => ({ id: 'vidYT12345' }) };
        return { ok: false, status: 308, headers: new Map(st.committed ? [['range', `bytes=0-${st.committed - 1}`]] : []), json: async () => ({}) };
      }
      const m = /^bytes (\d+)-(\d+)\/(\d+)$/.exec(cr);
      const a = Number(m[1]), b = Number(m[2]), total = Number(m[3]);
      st.puts.push({ a, b, auth: h.Authorization, len: o.body.length });
      st.putCount++;
      if (opts.gate && st.putCount === opts.gate.at) await opts.gate.promise;
      if (opts.fail503 && opts.fail503.includes(st.putCount)) return { ok: false, status: 503, headers: new Map(), json: async () => ({}) };
      if (opts.quota && st.putCount === opts.quota) return { ok: false, status: 403, headers: new Map(), json: async () => ({ error: { errors: [{ reason: 'quotaExceeded' }], message: 'q' } }) };
      if (a !== st.committed) return { ok: false, status: 400, headers: new Map(), json: async () => ({ error: { message: 'offset mismatch' } }) };
      if (opts.crash && st.putCount === opts.crash.at) {      // commits part of the chunk, then the instance dies: this answer never comes
        st.bytes = Buffer.concat([st.bytes, o.body.subarray(0, opts.crash.commit)]); st.committed += opts.crash.commit; st.hung = true;
        return new Promise(() => {});
      }
      st.bytes = Buffer.concat([st.bytes, o.body]); st.committed = b + 1;
      if (st.committed === total) { st.done = true; return { ok: true, status: 200, headers: new Map(), json: async () => ({ id: 'vidYT12345' }) }; }
      return { ok: false, status: 308, headers: new Map([['range', `bytes=0-${b}`]]), json: async () => ({}) };
    }
    throw new Error('unexpected fetch ' + url);
  };
  return st;
}

// WorkDrive's Range reads through the fake packages.videoFor.
function fakeSource({ size = SOURCE.length } = {}) {
  const st = { reads: [], error: null, size, asked: [], as: '', legacySame: true };
  st.packages = {
    async videoFor(a) {
      st.asked.push({ source: a.source, asUser: a.asUser, hasMe: !!a.me });
      if (st.error) return { error: st.error };
      return { file: { id: 'vid1', path: 'Take 1.mp4', size: st.size }, kind: 'recording', source: a.source || 'recording', as: a.asUser || st.as, legacySame: st.legacySame, type: 'video/mp4', url: 'https://dl.example/v1/workdrive/download/vid1', authorization: 'Zoho-oauthtoken OWNER' };
    },
  };
  st.fetch = async (url, o) => {
    const m = /bytes=(\d+)-(\d+)/.exec(o.headers.Range);
    const a = Number(m[1]), b = Math.min(Number(m[2]), SOURCE.length - 1);
    st.reads.push({ a, b, auth: o.headers.Authorization });
    return { ok: true, status: 206, headers: new Map(), body: Readable.from([SOURCE.subarray(a, a + 1000), SOURCE.subarray(a + 1000, b + 1)]) };
  };
  return st;
}

async function setup({ env = ENV, missing = [], yt = {}, src = {}, publisherOpts = {} } = {}) {
  const { lib, backend } = fakeLib({ missing });
  const state = { now: T0 };
  const ytf = fakeYouTube(yt), wd = fakeSource(src);
  const fetch = (url, o) => (String(url).includes('dl.example') ? wd.fetch(url, o) : ytf.fetch(url, o));
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  const youtube = makeYouTube({ auth, libFor: () => lib, fetch, env, clock: () => state.now });
  const mkPublisher = (instanceId) => makePublisher({ libFor: () => lib, packages: wd.packages, youtube, fetch, env, clock: () => state.now, sleep: async () => { await new Promise((r) => setImmediate(r)); }, instanceId, chunkBytes: CHUNK, heartbeatMs: 0, claimSettleMs: 0, ...publisherOpts });
  const pub = mkPublisher('A');
  const library = makeLibrary({ auth, libFor: () => lib, packages: wd.packages, publisher: pub, crewFor: () => [] });
  const call = (user, method, path, body, headers = PAGE) => library.handle({ method, path, req: { user, headers }, headers, body: body || {}, store: {}, now: state.now });
  const yc = (user, method, path, { body, query, headers = PAGE } = {}) => youtube.handle({ method, path, req: { user, headers }, headers, query: query || {}, body: body || {} });
  // a session owned by Ada, shared: Vic can edit, Wes can view
  const sess = await lib.insert('LibSession', { code: '', owner_id: '1', owner_name: 'Ada', owner_email: 'ada@x.org', title: 'Launch', started: 1, ended: 2, youtube_id: '', crew: '[]' });
  await lib.insert('LibAccess', { session: sess.id, email: 'ada@x.org', role: 'owner', invited_by: '1' });
  await lib.insert('LibAccess', { session: sess.id, email: 'vic@x.org', role: 'editor', invited_by: '1' });
  await lib.insert('LibAccess', { session: sess.id, email: 'wes@x.org', role: 'invited', invited_by: '1' });
  const connect = (userId, channelId, name = 'Chan ' + channelId) => lib.insert('ConnectionToken', { user_id: String(userId), service: 'youtube', account_id: channelId, label: name, avatar: '', app: 'greenroom', token: R.sealToken('REFRESH-' + channelId, String(userId), channelId, ENV), created: T0, updated: T0 });
  await connect(1, 'UCada'); await connect(3, 'UCvic');
  const path = `/api/library/sessions/${sess.id}/youtube`;
  const settle = async (id, states = ['done', 'failed', 'canceled']) => { for (let i = 0; i < 400; i++) { const r = (await lib.select('YouTubeJob', { id }))[0]; if (r && states.includes(r.state)) return r; await new Promise((r2) => setImmediate(r2)); } throw new Error('job did not settle: ' + JSON.stringify((await lib.select('YouTubeJob', { id }))[0])); };
  const callVia = (publisher, user, method, path2) => makeLibrary({ auth, libFor: () => lib, packages: wd.packages, publisher, crewFor: () => [] }).handle({ method, path: path2, req: { user, headers: PAGE }, headers: PAGE, body: {}, store: {}, now: state.now });
  return { callVia, lib, backend, state, ytf, wd, call, yc, sess, path, pub, mkPublisher, library, settle, connect, youtube, fetch };
}

test('full upload: the video goes in 256 KiB-aligned chunks with the owner\'s and the uploader\'s tokens, then the session carries the link', async () => {
  const s = await setup();
  const r = await s.call(ADA, 'POST', s.path, BODY);
  assert.equal(r.status, 202, JSON.stringify(r.body));
  assert.equal(r.body.job.state, 'uploading'); assert.ok(!JSON.stringify(r.body).includes('upload.example'));
  const job = await s.settle(r.body.job.id);
  assert.equal(job.state, 'done', job.error);
  assert.deepEqual(s.ytf.bytes, SOURCE);                                   // byte for byte
  assert.deepEqual(s.ytf.puts.map((p) => p.a), [0, CHUNK, CHUNK * 2]);
  assert.ok(s.ytf.puts.every((p) => p.a % CHUNK === 0 && p.len <= CHUNK));
  assert.ok(s.ytf.puts.every((p) => p.auth === 'Bearer YTACCESS1'));
  assert.ok(s.wd.reads.every((x) => x.auth === 'Zoho-oauthtoken OWNER') && s.wd.reads.length === 3);
  assert.equal(s.ytf.metadata.snippet.title, 'Launch bday/b'); assert.equal(s.ytf.metadata.status.privacyStatus, 'unlisted'); assert.equal(s.ytf.metadata.status.selfDeclaredMadeForKids, false);
  assert.equal(s.ytf.starts[0].len, String(SOURCE.length));
  assert.equal((await s.lib.select('LibSession', { id: s.sess.id }))[0].youtube_id, 'vidYT12345');
  const g = await s.call(VIC, 'GET', s.path);
  assert.equal(g.body.job.state, 'done'); assert.equal(g.body.job.percent, 100); assert.equal(g.body.job.url, 'https://www.youtube.com/watch?v=vidYT12345');
  assert.equal(job.upload_url, '');                                       // the bearer address is gone once done
});

test('the upload address is stored sealed, never in the clear', async () => {
  let gate; const held = new Promise((r) => { gate = r; });
  const s = await setup({ yt: { gate: { at: 1, promise: held } } });
  const r = await s.call(ADA, 'POST', s.path, BODY);
  const row = (await s.lib.select('YouTubeJob', { id: r.body.job.id }))[0];
  assert.match(row.upload_url, /^v1\./); assert.ok(!row.upload_url.includes('upload.example'));
  assert.equal(R.openUploadUrl(row.upload_url, '1', s.sess.id, ENV), SESSION_URL);
  assert.equal(R.openUploadUrl(row.upload_url, '2', s.sess.id, ENV), null, 'bound to the user');
  gate(); await s.settle(r.body.job.id);
});

test('transient trouble is retried from what YouTube has; a quota refusal fails the job with a clear message', async () => {
  let s = await setup({ yt: { fail503: [2, 3] } });
  let r = await s.call(ADA, 'POST', s.path, BODY);
  let job = await s.settle(r.body.job.id);
  assert.equal(job.state, 'done', job.error); assert.deepEqual(s.ytf.bytes, SOURCE); assert.ok(s.ytf.queries >= 1);
  s = await setup({ yt: { quota: 2 } });
  r = await s.call(ADA, 'POST', s.path, BODY);
  job = await s.settle(r.body.job.id);
  assert.equal(job.state, 'failed'); assert.equal(job.error_code, 'quota'); assert.match(job.error, /daily upload limit/);
  assert.equal((await s.lib.select('LibSession', { id: s.sess.id }))[0].youtube_id, '');
  s = await setup({ yt: { startError: 'forbidden' } });
  r = await s.call(ADA, 'POST', s.path, BODY);
  assert.equal(r.status, 502); assert.equal(r.body.code, 'channel');
});

test('resume after a crash at an odd offset: a second instance asks YouTube what it has and reads WorkDrive from there', async () => {
  const s = await setup({ yt: { crash: { at: 2, commit: 100001 } } });
  const r = await s.call(ADA, 'POST', s.path, BODY);
  assert.equal(r.status, 202);
  for (let i = 0; i < 200 && !s.ytf.hung; i++) await new Promise((x) => setImmediate(x));
  assert.ok(s.ytf.hung); assert.equal(s.ytf.committed, CHUNK + 100001);   // odd on purpose
  s.ytf.opts.crash = null;
  const readsBefore = s.wd.reads.length, putsBefore = s.ytf.puts.length;
  // instance A is gone mid-chunk. B sees a job with a live lease: it must not touch it.
  const B = s.mkPublisher('B');
  assert.equal(await B.sweep({}), 0);
  assert.equal(s.ytf.puts.length, putsBefore);
  s.state.now += R.LEASE_MS + 1;                                           // the lease runs out
  assert.equal(await B.sweep({}), 1);
  const job = await s.settle(r.body.job.id);
  assert.equal(job.state, 'done', job.error);
  assert.deepEqual(s.ytf.bytes, SOURCE);
  assert.equal(s.ytf.puts[putsBefore].a, CHUNK + 100001, 'continues at the committed offset, not at a chunk boundary');
  assert.equal(s.wd.reads[readsBefore].a, CHUNK + 100001);
  assert.ok(s.ytf.queries >= 1);
});

test('lease: an instance never works a job another instance holds; a status poll adopts one whose lease ran out', async () => {
  const s = await setup({ yt: { crash: { at: 1, commit: CHUNK } } });
  const r = await s.call(ADA, 'POST', s.path, BODY);
  for (let i = 0; i < 200 && !s.ytf.hung; i++) await new Promise((x) => setImmediate(x));
  s.ytf.opts.crash = null;
  const B = s.mkPublisher('B');
  const before = s.ytf.puts.length + s.ytf.queries;
  await B.drive(r.body.job.id, {});
  assert.equal(s.ytf.puts.length + s.ytf.queries, before, 'B did nothing');
  assert.equal((await s.lib.select('YouTubeJob', { id: r.body.job.id }))[0].lease_owner, 'A');
  // two instances start together on an expired lease: only one carries on, the video is whole and each byte went in once
  s.state.now += R.LEASE_MS + 1;
  const C = s.mkPublisher('C');
  await Promise.all([B.drive(r.body.job.id, {}), C.drive(r.body.job.id, {})]);
  const job = await s.settle(r.body.job.id);
  assert.equal(job.state, 'done', job.error);
  assert.deepEqual(s.ytf.bytes, SOURCE);
  // and a poll from a different instance would have adopted it too
  const s2 = await setup({ yt: { crash: { at: 1, commit: CHUNK } } });
  const r2 = await s2.call(ADA, 'POST', s2.path, BODY);
  for (let i = 0; i < 200 && !s2.ytf.hung; i++) await new Promise((x) => setImmediate(x));
  s2.ytf.opts.crash = null; s2.state.now += R.LEASE_MS + 1;
  const poll = await s2.callVia(s2.mkPublisher('B'), VIC, 'GET', s2.path);
  assert.equal(poll.status, 200);
  assert.equal((await s2.settle(r2.body.job.id)).state, 'done');
});

test('cancel: the uploader or the owner may; the driver stops at its next check and YouTube\'s session is dropped', async () => {
  let release; const held = new Promise((r) => { release = r; });
  const s = await setup({ yt: { gate: { at: 2, promise: held } } });
  const r = await s.call(VIC, 'POST', s.path, { ...BODY, channelId: 'UCvic' });
  assert.equal(r.status, 202, JSON.stringify(r.body));
  for (let i = 0; i < 200 && s.ytf.puts.length < 2; i++) await new Promise((x) => setImmediate(x));
  assert.equal((await s.call(WES, 'DELETE', s.path)).status, 403);
  assert.equal((await s.call(OUT, 'DELETE', s.path)).status, 404);
  assert.equal((await s.call(VIC, 'DELETE', s.path, {}, {})).status, 403, 'needs the page header');
  const c = await s.call(VIC, 'DELETE', s.path);
  assert.equal(c.status, 200); assert.equal(c.body.job.state, 'canceled');
  release();
  for (let i = 0; i < 100; i++) await new Promise((x) => setImmediate(x));
  assert.equal((await s.lib.select('YouTubeJob', { id: r.body.job.id }))[0].state, 'canceled');
  assert.ok(s.ytf.puts.length <= 2, 'no chunk after the cancel'); assert.ok(s.ytf.deleted);
  assert.equal((await s.lib.select('LibSession', { id: s.sess.id }))[0].youtube_id, '');
  // the owner may cancel an editor's upload; then a new one may start
  const r2 = await s.call(VIC, 'POST', s.path, { ...BODY, channelId: 'UCvic' });
  assert.equal(r2.status, 202);
  assert.equal((await s.call(ADA, 'POST', s.path + '/cancel', {})).body.job.state, 'canceled');
});

test('who may: owner and editor start and read; a viewer is refused; a stranger sees nothing; signed out is 401', async () => {
  const s = await setup();
  assert.equal((await s.call(null, 'GET', s.path)).status, 401);
  assert.equal((await s.call(OUT, 'GET', s.path)).status, 404);
  assert.equal((await s.call(OUT, 'POST', s.path, BODY)).status, 404);
  assert.equal((await s.call(WES, 'POST', s.path, BODY)).status, 403);
  assert.equal((await s.call(WES, 'GET', s.path)).status, 403);
  assert.equal((await s.call(ADA, 'POST', s.path, BODY, {})).status, 403, 'a page must send X-Greenroom');
  assert.equal((await s.call(VIC, 'POST', s.path, BODY)).status, 409, "Vic has not connected Ada's channel");
  assert.equal((await s.call(VIC, 'POST', s.path, BODY)).body.code, 'channel_not_connected');
  const v = await s.call(VIC, 'POST', s.path, { ...BODY, channelId: 'UCvic' });
  assert.equal(v.status, 202);
  await s.settle(v.body.job.id);
  const sees = await s.call(ADA, 'GET', s.path);
  assert.equal(sees.body.job.mine, false);
  assert.equal((await s.call(ADA, 'PATCH', s.path)).status, 405);
});

test('limits: one active job per session, one per person, a size cap, and the form must be complete', async () => {
  let release; const held = new Promise((r) => { release = r; });
  const s = await setup({ yt: { gate: { at: 1, promise: held } } });
  const first = await s.call(ADA, 'POST', s.path, BODY);
  assert.equal(first.status, 202);
  const again = await s.call(VIC, 'POST', s.path, { ...BODY, channelId: 'UCvic' });
  assert.equal(again.status, 409); assert.equal(again.body.code, 'already_running');
  const other = await s.lib.insert('LibSession', { code: '', owner_id: '1', owner_name: 'Ada', owner_email: 'ada@x.org', title: 'Two', started: 1, ended: 2, youtube_id: '', crew: '[]' });
  const busy = await s.call(ADA, 'POST', `/api/library/sessions/${other.id}/youtube`, BODY);
  assert.equal(busy.status, 409); assert.equal(busy.body.code, 'user_busy');
  release(); await s.settle(first.body.job.id);
  const big = await setup({ publisherOpts: { maxBytes: 1000 } });
  const b = await big.call(ADA, 'POST', big.path, BODY);
  assert.equal(b.status, 413); assert.equal(b.body.code, 'too_big'); assert.match(b.body.error, /most Greenroom uploads/);
  assert.equal((await big.lib.select('YouTubeJob', {})).length, 0);
  for (const bad of [{ ...BODY, madeForKids: undefined }, { ...BODY, madeForKids: 'no' }, { ...BODY, privacy: 'secret' }, { ...BODY, channelId: '' }]) assert.equal((await big.call(ADA, 'POST', big.path, bad)).status, 400);
  assert.equal((await big.call(ADA, 'POST', big.path, { ...BODY, privacy: undefined, title: '   ' })).status, 413, 'defaults: unlisted, title Recording; fails only on size here');
});

test('no cloud copy or an owner who lost WorkDrive: the owner\'s own message comes through', async () => {
  const s = await setup();
  s.wd.error = { status: 409, body: { error: 'Ada needs to reconnect WorkDrive in Greenroom.', code: 'owner_not_connected' } };
  const r = await s.call(VIC, 'POST', s.path, { ...BODY, channelId: 'UCvic' });
  assert.equal(r.status, 409); assert.equal(r.body.code, 'owner_not_connected');
});

test('not configured: no Google client or no key answers youtube_not_configured', async () => {
  const s = await setup({ env: { CONNECTIONS_KEY: KEY, PUBLIC_ORIGIN: 'https://gr.example' } });
  const ch = await s.yc(ADA, 'GET', '/api/connections/youtube/channels');
  assert.equal(ch.body.configured, false); assert.equal(ch.body.channels.length, 1);
  const c = await s.yc(ADA, 'POST', '/api/connections/youtube/connect');
  assert.equal(c.status, 503); assert.equal(c.body.code, 'youtube_not_configured');
  assert.match((await s.yc(ADA, 'GET', '/api/connections/youtube/callback', { query: { state: 'x', code: 'y' } })).html || '', /ran out|not set up/);
  const nokey = await setup({ env: { GOOGLE_CLIENT_ID: 'a', GOOGLE_CLIENT_SECRET: 'b' } });
  assert.equal((await nokey.yc(ADA, 'POST', '/api/connections/youtube/connect')).body.code, 'youtube_not_configured');
  const up = await nokey.call(ADA, 'POST', nokey.path, BODY);
  assert.equal(up.status, 503); assert.equal(up.body.code, 'youtube_not_configured');
  // the user's own Google app (phase 1 vault) stands in for Greenroom's
  const own = await setup({ env: { CONNECTIONS_KEY: KEY, PUBLIC_ORIGIN: 'https://gr.example' } });
  const C = require('../appsail/connections-rules');
  await own.lib.insert('ConnectionVault', { user_id: '1', service: 'youtube', creds: C.encryptFields({ clientId: 'ownid', clientSecret: 'ownsecret' }, '1', 'youtube', { CONNECTIONS_KEY: KEY }), created: 1, updated: 1, last_used: 0 });
  const go = await own.yc(ADA, 'GET', '/api/connections/youtube/connect', { query: { t: R.signTicket('t', '1', { CONNECTIONS_KEY: KEY }, T0) } });
  assert.equal(go.status, 302); assert.match(go.redirect, /client_id=ownid/);
});

test('table missing: the job table answers not_ready and nothing is kept in memory', async () => {
  const s = await setup({ missing: ['YouTubeJob'] });
  const r = await s.call(ADA, 'POST', s.path, BODY);
  assert.equal(r.status, 503); assert.equal(r.body.code, 'not_ready');
  assert.equal(s.ytf.starts.length, 0, 'YouTube was never asked');
  const g = await s.call(ADA, 'GET', s.path);
  assert.equal(g.status, 200); assert.equal(g.body.job, null);
  assert.equal(await s.pub.sweep({}), 0);
});

test('connect a channel: signed ticket, Google consent address, callback stores the token sealed; disconnect revokes and deletes', async () => {
  const s = await setup();
  const c = await s.yc(ADA, 'POST', '/api/connections/youtube/connect');
  assert.equal(c.status, 200); assert.match(c.body.url, /^https:\/\/gr\.example\/api\/connections\/youtube\/connect\?t=/);
  const t = new URL(c.body.url).searchParams.get('t');
  assert.equal((await s.yc(ADA, 'POST', '/api/connections/youtube/connect', { headers: {} })).status, 403);
  const go = await s.yc(null, 'GET', '/api/connections/youtube/connect', { query: { t } });
  assert.equal(go.status, 302);
  const u = new URL(go.redirect);
  assert.equal(u.origin + u.pathname, R.AUTH_ENDPOINT); assert.equal(u.searchParams.get('access_type'), 'offline'); assert.equal(u.searchParams.get('scope'), R.SCOPE);
  assert.equal(u.searchParams.get('redirect_uri'), 'https://gr.example/api/connections/youtube/callback');
  assert.equal((await s.yc(null, 'GET', '/api/connections/youtube/connect', { query: { t: t.slice(0, -3) + 'abc' } })).status, 400, 'a tampered ticket');
  const state = u.searchParams.get('state');
  const calls = [];
  const fetch = async (url, o) => {
    calls.push(String(url));
    if (url === R.TOKEN_ENDPOINT) return { ok: true, status: 200, json: async () => ({ access_token: 'AT', refresh_token: 'RT-NEW', expires_in: 3600 }) };
    if (url === R.CHANNELS_URL) return { ok: true, status: 200, json: async () => ({ items: [{ id: 'UCnew', snippet: { title: 'My <Channel>', thumbnails: { default: { url: 'https://img.example/a.jpg' } } } }] }) };
    return { ok: true, status: 200, json: async () => ({}) };
  };
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => s.lib });
  const yt2 = makeYouTube({ auth, libFor: () => s.lib, fetch, env: ENV, clock: () => T0 });
  const cb = await yt2.handle({ method: 'GET', path: '/api/connections/youtube/callback', req: { user: ADA }, headers: {}, query: { state, code: 'abc' } });
  assert.equal(cb.status, 200); assert.match(cb.html, /YouTube is connected/); assert.ok(!cb.html.includes('My <Channel>'), 'escaped');
  const row = (await s.lib.select('ConnectionToken', { account_id: 'UCnew' }))[0];
  assert.ok(row && row.token.startsWith('v1.') && !row.token.includes('RT-NEW'));
  assert.equal(R.openToken(row.token, '1', 'UCnew', ENV), 'RT-NEW');
  assert.equal(R.openToken(row.token, '2', 'UCnew', ENV), null, 'bound to the user');
  assert.equal(R.openToken(row.token, '1', 'UCother', ENV), null, 'bound to the channel');
  const list = await yt2.handle({ method: 'GET', path: '/api/connections/youtube/channels', req: { user: ADA, headers: {} } });
  assert.deepEqual(list.body.channels.map((x) => x.id).sort(), ['UCada', 'UCnew']);
  assert.ok(!JSON.stringify(list.body).includes('RT-NEW') && !JSON.stringify(list.body).includes('v1.'));
  const bob = await yt2.handle({ method: 'GET', path: '/api/connections/youtube/channels', req: { user: WES, headers: {} } });
  assert.equal(bob.body.channels.length, 0);
  const del = await yt2.handle({ method: 'POST', path: '/api/connections/youtube/disconnect', req: { user: ADA, headers: PAGE }, headers: PAGE, body: { channelId: 'UCnew' } });
  assert.equal(del.status, 200); assert.ok(calls.includes(R.REVOKE_ENDPOINT));
  assert.equal((await s.lib.select('ConnectionToken', { account_id: 'UCnew' })).length, 0);
  // a callback with an old or foreign state, and the token table missing
  assert.match((await yt2.handle({ method: 'GET', path: '/api/connections/youtube/callback', req: { user: ADA }, headers: {}, query: { state: 'junk', code: 'abc' } })).html, /ran out/);
  const gone = await setup({ missing: ['ConnectionToken'] });
  const yt3 = makeYouTube({ auth, libFor: () => gone.lib, fetch, env: ENV, clock: () => T0 });
  const cb3 = await yt3.handle({ method: 'GET', path: '/api/connections/youtube/callback', req: { user: ADA }, headers: {}, query: { state, code: 'abc' } });
  assert.equal(cb3.status, 400); assert.match(cb3.html, /table is missing/);
  assert.equal((await gone.lib.select('ConnectionToken', {})).filter((x) => x.account_id === 'UCnew').length, 0);
});

test('rules: offsets, chunks, form, tickets', () => {
  assert.equal(R.committedFromRange(undefined), 0); assert.equal(R.committedFromRange('bytes=0-524287'), 524288); assert.equal(R.committedFromRange('junk'), null);
  assert.deepEqual(R.nextChunk(0, 10, 4), { start: 0, end: 3, length: 4 }); assert.deepEqual(R.nextChunk(8, 10, 4), { start: 8, end: 9, length: 2 }); assert.equal(R.nextChunk(10, 10, 4), null);
  assert.equal(R.CHUNK_BYTES % R.KIB256, 0);
  assert.equal(R.cleanTitle('<x>'), 'x'); assert.equal(R.cleanTitle('  '), 'Recording'); assert.equal(R.cleanTitle('a'.repeat(300)).length, 100);
  assert.equal(R.parseUpload({ channelId: 'UC1', madeForKids: true }).details.privacy, 'unlisted');
  assert.equal(R.parseUpload({ channelId: 'UC1', madeForKids: true, privacy: 'public' }).details.privacy, 'public');
  assert.equal(R.parseUpload({ channelId: 'UC 1', madeForKids: true }).error, 'Choose a YouTube channel.');
  const t = R.signTicket('s', '9', ENV, T0);
  assert.equal(R.verifyTicket('s', t, ENV, T0 + 1), '9'); assert.equal(R.verifyTicket('t', t, ENV, T0 + 1), null, 'a state is not a connect ticket'); assert.equal(R.verifyTicket('s', t, ENV, T0 + R.TICKET_TTL_MS + 1), null);
  assert.equal(R.percentOf(50, 200), 25); assert.equal(R.percentOf(1, 0), 0);
});

test('source (W170): the job keeps the chosen video and whose token reads it; a bad source is 400; the upload asks for exactly that source', async () => {
  const s = await setup();
  assert.equal((await s.call(ADA, 'POST', s.path, { ...BODY, source: 'banana' })).status, 400);
  const r = await s.call(ADA, 'POST', s.path, { ...BODY, source: 'render:7' });
  assert.equal(r.status, 202, JSON.stringify(r.body));
  assert.equal(r.body.job.source, 'render:7');
  assert.deepEqual(s.wd.asked[0], { source: 'render:7', asUser: undefined, hasMe: true }, 'start asks with the caller, so the editor fallback can apply');
  const job = await s.settle(r.body.job.id);
  assert.equal(job.state, 'done', job.error);
  assert.deepEqual([job.source, job.src_user], ['render:7', '']);
  const driven = s.wd.asked.slice(1);
  assert.ok(driven.length > 0 && driven.every((a) => a.source === 'render:7' && a.asUser === ''), 'every chunk reads the same source with the owner token');
});
test('source: no source means what plays by default; an editor on their own token is remembered and used for every chunk', async () => {
  const s = await setup();
  s.wd.as = '3';   // the owner's token is broken; Vic's own carries the read
  const r = await s.call(VIC, 'POST', s.path, { ...BODY, channelId: 'UCvic' });
  assert.equal(r.status, 202, JSON.stringify(r.body));
  assert.equal(s.wd.asked[0].source, '', 'default');
  const job = await s.settle(r.body.job.id);
  assert.equal(job.state, 'done', job.error);
  assert.deepEqual([job.source, job.src_user], ['recording', '3']);
  assert.ok(s.wd.asked.slice(1).every((a) => a.asUser === '3'));
});
test('source: a missing source column still takes an old-style job, but never one that needs it', async () => {
  const s = await setup();
  const real = s.lib.insert;
  s.lib.insert = async (t, row) => (t === 'YouTubeJob' && 'source' in row ? { id: 'm1', stored: 'memory' } : real(t, row));   // what a missing column does
  const ok = await s.call(ADA, 'POST', s.path, BODY);
  assert.equal(ok.status, 202, JSON.stringify(ok.body));
  await s.settle(ok.body.job.id);
  s.wd.as = '3';
  const need = await s.call(VIC, 'POST', s.path, { ...BODY, channelId: 'UCvic' });
  assert.deepEqual([need.status, need.body.code], [503, 'not_ready']);
  s.wd.as = ''; s.wd.legacySame = false;
  assert.equal((await s.call(ADA, 'POST', s.path, { ...BODY, source: 'render:1' })).body.code, 'not_ready');
});

// AS5: a Data Store write that fails never loses the upload, and never the id YouTube gave.
const failing = (lib, table, nth, times = 1) => {
  const real = lib.update;
  let seen = 0;
  lib.update = async (t, id, patch) => { if (t === table) { seen++; if (seen >= nth && seen < nth + times) throw new Error('INTERNAL_SERVER_ERROR'); } return real(t, id, patch); };
  return { restore: () => { lib.update = real; }, seen: () => seen };
};
const sessionLink = async (s) => (await s.lib.select('LibSession', { id: s.sess.id }))[0].youtube_id;
const linked = async (s) => { for (let i = 0; i < 400; i++) { if (await sessionLink(s)) return sessionLink(s); await new Promise((r) => setImmediate(r)); } return sessionLink(s); };

test('AS5: each job write, and the session write, failing once still gives one video with its link', async () => {
  const clean = await setup();
  const count = failing(clean.lib, 'YouTubeJob', Infinity);
  await clean.settle((await clean.call(ADA, 'POST', clean.path, BODY)).body.job.id);
  await linked(clean);
  assert.ok(count.seen() > 4);
  for (const [table, writes] of [['YouTubeJob', count.seen()], ['LibSession', 1]]) {
    for (let nth = 1; nth <= writes; nth++) {
      const s = await setup();
      failing(s.lib, table, nth);
      const r = await s.call(ADA, 'POST', s.path, BODY);
      assert.equal(r.status, 202, table + ' write ' + nth);
      const job = await s.settle(r.body.job.id);
      assert.equal(job.state, 'done', table + ' write ' + nth + ' ' + job.error);
      assert.equal(await linked(s), 'vidYT12345', table + ' write ' + nth);
      assert.equal(s.ytf.starts.length, 1); assert.deepEqual(s.ytf.bytes, SOURCE);
    }
  }
});

test('AS5: a Data Store that stays down leaves the job to be adopted, never failed, and the finished video is found', async () => {
  const s = await setup();
  const real = s.lib.update;
  s.lib.update = async (t, id, patch) => { if (t === 'YouTubeJob' && patch.state === 'done') throw new Error('INTERNAL_SERVER_ERROR'); return real(t, id, patch); };
  const id = (await s.call(ADA, 'POST', s.path, BODY)).body.job.id;
  for (let i = 0; i < 200; i++) await new Promise((r) => setImmediate(r));
  const job = (await s.lib.select('YouTubeJob', { id }))[0];
  assert.equal(job.state, 'uploading'); assert.ok(job.upload_url); assert.equal(await sessionLink(s), '');
  s.lib.update = real;
  s.state.now += 10 * 60 * 1000;
  assert.equal(await s.mkPublisher('B').sweep({}), 1);
  assert.equal((await s.settle(id)).state, 'done');
  assert.equal(await linked(s), 'vidYT12345'); assert.equal(s.ytf.starts.length, 1);
});

test('AS5: a done job owing its link gets it from the sweep, unless the owner has since removed the link', async () => {
  const broken = async () => {
    const s = await setup();
    const real = s.lib.update;
    s.lib.update = async (t, id, patch) => { if (t === 'LibSession') throw new Error('INTERNAL_SERVER_ERROR'); return real(t, id, patch); };
    const id = (await s.call(ADA, 'POST', s.path, BODY)).body.job.id;
    await s.settle(id);
    for (let i = 0; i < 200; i++) await new Promise((r) => setImmediate(r));
    s.lib.update = real;
    return s;
  };
  const owed = await broken();
  assert.equal(await sessionLink(owed), '');
  await owed.mkPublisher('B').sweep({});
  assert.equal(await sessionLink(owed), 'vidYT12345');
  const removed = await broken();
  assert.equal((await removed.call(ADA, 'POST', `/api/library/sessions/${removed.sess.id}/video`, { youtube: '' })).status, 200);
  await removed.mkPublisher('B').sweep({});
  assert.equal(await sessionLink(removed), '');
});
