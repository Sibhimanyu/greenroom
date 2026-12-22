'use strict';
// Upload a cloud session to YouTube from the server (docs/specs/youtube-publish.md Y10 to Y30). The video goes straight from the OWNER's
// WorkDrive (Range reads with the owner's token) into a YouTube resumable upload made with the uploader's channel token, one chunk at a time
// (never the whole file in memory, nothing sent to the browser).
//   POST   /api/library/sessions/<id>/youtube {channelId, title, description, privacy, madeForKids, source?} -> 202 {job}   owner or can edit
//        source (W170): 'render:<id>' | 'export' | 'recording'; absent = what plays by default. The job keeps it (YouTubeJob.source) so a later change
//        of the session's choice never moves a running upload, and src_user: the user whose OWN WorkDrive token reads the video, set only when the
//        owner's token is broken and the editor who started the job is active (W171); '' = the owner's token.
//   GET    /api/library/sessions/<id>/youtube    -> {job: null | {state, percent, ...}}   the latest job (owner or can edit)
//   DELETE /api/library/sessions/<id>/youtube    -> {job}   cancel the active job (the uploader or the owner); POST .../youtube/cancel too
// library.js calls handle(method, parts, ctx) with parts = what follows ".../youtube".
// A job lives in the Data Store table YouTubeJob so any AppSail instance can carry it on: one instance holds a LEASE (lease_owner,
// lease_until, renewed at every chunk and by a timer); a job whose lease ran out is adopted by whichever instance sees it first (a status
// poll, or sweep() on a request). On adoption the committed offset is asked from YouTube (`Content-Range: bytes */total`) and the
// WorkDrive read continues from there. The lease is claimed with write-then-read-back: the Data Store has no compare-and-swap, so two
// instances can in rare races both believe they hold it for one chunk; every PUT carries an explicit offset, so YouTube refuses the second
// writer's mismatched chunk and the loser stops at its next lease check. Nothing is uploaded twice into the video.
const R = require('./youtube-rules');
const { youtubeId } = require('./library');
const { parseSource } = require('./packages-rules');
const { YtError } = require('./youtube');

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const NOT_READY = out(503, { error: "Greenroom can't upload to YouTube yet (a table is missing on the server).", code: 'not_ready' });
const FOR_EDITORS = 'Only the owner and people who can edit can upload to YouTube.';
const MAX_TRIES = 5;            // consecutive failed chunk attempts before the job fails
const SWEEP_EVERY_MS = 30 * 1000;

class JobFail extends Error { constructor(message, code) { super(message); this.code = code; } }
class Transient extends Error {}
// The Data Store would not answer. Not the upload's fault: the job stays as it is (address, offset, lease) and is adopted once the lease runs out.
class StoreDown extends Error {}

function makePublisher({
  libFor, packages, youtube, fetch = globalThis.fetch, env = process.env, clock = Date.now,
  sleep = (ms) => new Promise((r) => setTimeout(r, ms)), instanceId = require('node:crypto').randomBytes(6).toString('hex'),
  chunkBytes = R.CHUNK_BYTES, maxBytes = R.MAX_BYTES, heartbeatMs = 10000, claimSettleMs = 300,
} = {}) {
  const running = new Set();           // job ids this process is driving
  let lastSweep = 0;

  const jobRow = async (lib, id) => (await lib.select('YouTubeJob', { id: String(id) }))[0] || null;
  const latestFor = async (lib, session) => (await lib.select('YouTubeJob', { session: String(session) })).sort((a, b) => (Number(b.created) - Number(a.created)) || (Number(b.id.replace(/\D/g, '')) - Number(a.id.replace(/\D/g, ''))))[0] || null;
  const activeOf = async (lib, where) => [...await lib.select('YouTubeJob', { ...where, state: 'pending' }), ...await lib.select('YouTubeJob', { ...where, state: 'uploading' })];

  // Data Store trouble is waited out like network trouble, then given up as StoreDown: a job never fails for it. Only reads and updates,
  // which are safe to repeat.
  async function again(fn) {
    for (let i = 1; ; i++) {
      try { return await fn(); } catch (e) {
        if (i >= MAX_TRIES) { console.error('youtube job store', e && e.message ? e.message : String(e)); throw new StoreDown('data store'); }
        await sleep(R.backoffMs(i));
      }
    }
  }
  const durable = (lib) => ({ ...lib, select: (...a) => again(() => lib.select(...a)), update: (...a) => again(() => lib.update(...a)) });

  // ---- the lease
  async function claim(lib, id) {
    const row = await jobRow(lib, id);
    const now = clock();
    if (!row || !R.ACTIVE.includes(row.state) || !R.leaseFree(row, instanceId, now)) return null;
    await lib.update('YouTubeJob', id, { lease_owner: instanceId, lease_until: now + R.LEASE_MS, updated: now });
    if (claimSettleMs) await sleep(claimSettleMs);
    const back = await jobRow(lib, id);
    return back && back.lease_owner === instanceId && R.ACTIVE.includes(back.state) ? back : null;
  }
  // Still mine and still wanted? Renews the lease. {ok: true, row} | {ok: false, row, canceled}
  async function beat(lib, id) {
    const row = await jobRow(lib, id);
    if (!row) return { ok: false, row, canceled: true };
    if (row.state === 'canceled') return { ok: false, row, canceled: true };
    if (!R.ACTIVE.includes(row.state) || row.lease_owner !== instanceId) return { ok: false, row, canceled: false };
    const now = clock();
    await lib.update('YouTubeJob', id, { lease_until: now + R.LEASE_MS, updated: now });
    return { ok: true, row };
  }

  // ---- YouTube
  const parse = async (res) => { try { return await res.json(); } catch (_) { return {}; } };
  async function ytToken(userId, channelId, req, fresh) {
    try { return await youtube.tokenFor(userId, channelId, req, { fresh }); } catch (e) {
      if (e && e.code === 'upstream') throw new Transient(e.message);
      if (!(e instanceof YtError) || e.code === 'unavailable') throw new StoreDown(e && e.message ? e.message : String(e));   // the store or the key, not the channel
      throw new JobFail(e && e.message ? e.message : 'YouTube needs to be connected again.', e && e.code === 'not_connected' ? 'reconnect' : (e && e.code) || 'reconnect');
    }
  }
  async function startSession(token, details, total, type) {
    let res;
    try {
      res = await fetch(R.UPLOAD_START_URL, { method: 'POST', headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json; charset=UTF-8', 'X-Upload-Content-Type': type || 'video/mp4', 'X-Upload-Content-Length': String(total) }, body: JSON.stringify(R.metadata(details)) });
    } catch (_) { return { error: err(502, 'YouTube did not answer. Try again.', 'upstream') }; }
    const loc = res.headers && res.headers.get && res.headers.get('location');
    if (!res.ok || !loc || !/^https:\/\//.test(loc)) {
      const f = R.upstreamFailure(res.status, await parse(res));
      return { error: err(f.code === 'quota' ? 429 : 502, f.message, f.code) };
    }
    return { url: loc };
  }
  // "How much do you have?" -> {done: true, json} | {offset}. Throws Transient (retry) or JobFail.
  async function queryOffset(url, token, total) {
    let res;
    try { res = await fetch(url, { method: 'PUT', headers: { Authorization: 'Bearer ' + token, 'Content-Range': R.statusRange(total), 'Content-Length': '0' } }); } catch (_) { throw new Transient('network'); }
    if (res.status === 200 || res.status === 201) return { done: true, json: await parse(res) };
    if (res.status === 308) { const o = R.committedFromRange(res.headers && res.headers.get && res.headers.get('range')); if (o === null) throw new Transient('bad range'); return { offset: o }; }
    if (res.status === 404 || res.status === 410) throw new JobFail('YouTube dropped the upload. Start it again.', 'upload_expired');
    if (res.status >= 500 || res.status === 429) throw new Transient('HTTP ' + res.status);
    const f = R.upstreamFailure(res.status, await parse(res));
    throw new JobFail(f.message, f.code);
  }
  // PUT one chunk -> {done, json} | {offset} (308). Throws Transient / JobFail; `unauthorized` when the token needs refreshing.
  async function putChunk(url, token, buf, c, total) {
    let res;
    try { res = await fetch(url, { method: 'PUT', headers: { Authorization: 'Bearer ' + token, 'Content-Range': R.contentRange(c.start, c.end, total), 'Content-Type': 'application/octet-stream' }, body: buf }); } catch (_) { throw new Transient('network'); }
    if (res.status === 200 || res.status === 201) return { done: true, json: await parse(res) };
    if (res.status === 308) { const o = R.committedFromRange(res.headers && res.headers.get && res.headers.get('range')); if (o === null) throw new Transient('bad range'); return { offset: o }; }
    if (res.status === 401) return { unauthorized: true };
    if (res.status === 404 || res.status === 410) throw new JobFail('YouTube dropped the upload. Start it again.', 'upload_expired');
    if (res.status >= 500 || res.status === 429) throw new Transient('HTTP ' + res.status);
    const f = R.upstreamFailure(res.status, await parse(res));
    throw new JobFail(f.message, f.code);
  }

  // ---- WorkDrive: one Range read of the owner's video (owner's token is looked up again per chunk; it is cached and refreshed there)
  async function readSource(lib, sessionRow, req, c, expectTotal, jobRow0) {
    let src;
    try { src = await packages.videoFor({ lib, row: sessionRow, req, source: jobRow0.source || undefined, asUser: jobRow0.src_user || '' }); } catch (e) { throw new StoreDown(e && e.message ? e.message : String(e)); }
    if (src.error) {
      if (src.error.store) throw new StoreDown('workdrive connection');
      const s = src.error.status;
      if (s === 502) throw new Transient('workdrive');
      throw new JobFail(src.error.body.error, src.error.body.code || 'workdrive');
    }
    if (Number(src.file.size) !== expectTotal) throw new JobFail('The video changed while uploading. Start it again.', 'source_changed');
    let res;
    try { res = await fetch(src.url, { method: 'GET', headers: { Authorization: src.authorization, Accept: '*/*', Range: `bytes=${c.start}-${c.end}` } }); } catch (_) { throw new Transient('workdrive'); }
    if (res.status === 416) throw new JobFail('The video changed while uploading. Start it again.', 'source_changed');
    if (!(res.status === 206 || (res.status === 200 && c.start === 0)) || !res.body) throw new Transient('workdrive HTTP ' + res.status);
    const parts = []; let got = 0;
    try {
      for await (const part of res.body) {
        const b = Buffer.isBuffer(part) ? part : Buffer.from(part);
        const room = c.length - got;
        if (room <= 0) break;
        parts.push(b.length > room ? b.subarray(0, room) : b);
        got += Math.min(b.length, room);
      }
    } catch (_) { throw new Transient('workdrive stream'); }
    if (got !== c.length) throw new Transient('short read');
    return Buffer.concat(parts, got);
  }

  // ---- the driver: runs one job to its end on this instance (or stops quietly when it does not hold the lease)
  async function drive(jobId, req) {
    jobId = String(jobId);
    if (running.has(jobId)) return;
    running.add(jobId);
    const lib = durable(libFor(req));
    let timer = null, lost = false;
    try {
      let row = await claim(lib, jobId);
      if (!row) return;
      const total = Number(row.total);
      const sessionRow = (await lib.select('LibSession', { id: String(row.session) }))[0];
      const fail = async (message, code) => { const now = clock(); await lib.update('YouTubeJob', jobId, { state: 'failed', error: String(message || '').slice(0, 250), error_code: code || '', upload_url: '', lease_until: 0, updated: now }); };
      if (!sessionRow) return await fail('The session is gone.', 'gone');
      const url = row.upload_url ? R.openUploadUrl(row.upload_url, row.user_id, row.session, env) : null;
      if (!url) return await fail('The upload was not started. Start it again.', 'upload_expired');
      if (heartbeatMs) { timer = setInterval(() => { beat(lib, jobId).then((b) => { if (!b.ok) lost = true; }, () => {}); }, heartbeatMs); if (timer.unref) timer.unref(); }
      let token = await ytToken(row.user_id, row.channel_id, req, false);
      let offset = Number(row.bytes_done) || 0, fails = 0, refreshed = false, result = null;
      let needQuery = true;            // after a takeover, and after any failure, ask YouTube what it really has
      while (!result) {
        const b = await beat(lib, jobId);
        if (!b.ok || lost) {
          if (b.canceled) { try { await fetch(url, { method: 'DELETE', headers: { Authorization: 'Bearer ' + token } }); } catch (_) { /* best effort */ } }
          return;
        }
        try {
          if (needQuery) {
            const q = await queryOffset(url, token, total);
            if (q.done) { result = q.json; break; }
            offset = q.offset; needQuery = false;
            await lib.update('YouTubeJob', jobId, { bytes_done: offset, updated: clock() });
          }
          const c = R.nextChunk(offset, total, chunkBytes);
          if (!c) { needQuery = true; if (++fails >= MAX_TRIES) throw new JobFail('YouTube did not confirm the upload. Try again.', 'upload_interrupted'); await sleep(R.backoffMs(fails)); continue; }
          const buf = await readSource(lib, sessionRow, req, c, total, row);
          const r = await putChunk(url, token, buf, c, total);
          if (r.unauthorized) {
            if (refreshed) throw new JobFail('YouTube needs to be connected again.', 'reconnect');
            refreshed = true; token = await ytToken(row.user_id, row.channel_id, req, true); continue;
          }
          fails = 0;
          if (r.done) { result = r.json; break; }
          offset = r.offset;
          await lib.update('YouTubeJob', jobId, { bytes_done: offset, updated: clock() });
        } catch (e) {
          if (!(e instanceof Transient)) throw e;
          if (++fails >= MAX_TRIES) throw new JobFail('The upload was interrupted. Try again.', 'upload_interrupted');
          needQuery = true;
          await sleep(R.backoffMs(fails));
        }
      }
      const vid = result && typeof result.id === 'string' ? result.id : '';
      if (!vid) return await fail('YouTube finished but did not say which video it is.', 'youtube');
      const now = clock();
      // `error_code: 'link'` with no error: the session has not been given the link yet. sweep() gives it if this instance cannot.
      const yt = youtubeId(vid);
      await lib.update('YouTubeJob', jobId, { state: 'done', video_id: vid, bytes_done: total, upload_url: '', lease_until: 0, error: '', error_code: yt ? 'link' : '', updated: now });
      if (yt) { await lib.update('LibSession', row.session, { youtube_id: yt }); await lib.update('YouTubeJob', jobId, { error_code: '' }); }   // everyone with the session now sees the link
    } catch (e) {
      if (e instanceof StoreDown) return;
      try {
        const msg = e instanceof JobFail ? e.message : 'The upload did not work. Try again.', code = e instanceof JobFail ? e.code : 'internal';
        if (!(e instanceof JobFail)) console.error('youtube job error', e && e.message ? e.message : String(e));
        const now = await jobRow(lib, jobId);
        if (now && R.ACTIVE.includes(now.state)) await lib.update('YouTubeJob', jobId, { state: 'failed', error: msg, error_code: code, upload_url: '', lease_until: 0, updated: clock() });   // a cancel stays a cancel
      } catch (_) { /* the lease will run out and the job is adopted again */ }
    } finally {
      if (timer) clearInterval(timer);
      running.delete(jobId);
    }
  }
  const kick = (jobId, req) => { drive(jobId, { headers: (req && req.headers) || {} }).catch((e) => console.error('youtube drive', e && e.message ? e.message : String(e))); };

  // Jobs whose instance went away: any request lets this instance adopt them (throttled; one read of two small lists).
  async function sweep(req) {
    const now = clock();
    if (now - lastSweep < SWEEP_EVERY_MS) return 0;
    lastSweep = now;
    const lib = libFor(req);
    let n = 0;
    for (const j of await activeOf(lib, {})) if (Number(j.lease_until) <= now && !running.has(j.id)) { kick(j.id, req); n++; }
    for (const j of await lib.select('YouTubeJob', { state: 'done', error_code: 'link' })) if (!running.has(j.id)) await giveLink(lib, j);
    return n;
  }

  // A finished upload whose session never got the link. A link somebody has set since is left alone.
  async function giveLink(lib, job) {
    const yt = youtubeId(job.video_id);
    const session = (await lib.select('LibSession', { id: String(job.session) }))[0];
    if (yt && session && !session.youtube_id) await lib.update('LibSession', session.id, { youtube_id: yt });
    await lib.update('YouTubeJob', job.id, { error_code: '' });
  }

  // ---- routes
  async function start({ lib, me, row, grant, body, req }) {
    if (!grant.canEdit) return err(403, FOR_EDITORS);
    const p = R.parseUpload(body);
    if (p.error) return err(400, p.error);
    const d = p.details;
    if (!(await youtube.channelRow(lib, me.userId, d.channelId))) return err(409, 'Connect that YouTube channel first.', 'channel_not_connected');
    if ((await activeOf(lib, { session: String(row.id) })).length) return err(409, 'This session is already uploading to YouTube.', 'already_running');
    if ((await activeOf(lib, { user_id: String(me.userId) })).length) return err(409, 'You are already uploading a video to YouTube. Wait for it to finish.', 'user_busy');
    const wanted = body && body.source !== undefined && body.source !== null ? body.source : '';
    if (wanted !== '' && !parseSource(wanted)) return err(400, 'That is not a video of this session.');
    const src = await packages.videoFor({ lib, row, req, source: wanted, me, grant });
    if (src.error) return src.error;
    const total = Number(src.file.size) || 0;
    if (total <= 0) return err(404, 'This cloud copy has no video to upload.', 'no_video');
    if (total > maxBytes) return err(413, `That video is ${(total / 1073741824).toFixed(1)} GB; the most Greenroom uploads to YouTube is ${Math.floor(maxBytes / 1073741824)} GB.`, 'too_big');
    let token;
    try { token = await youtube.tokenFor(me.userId, d.channelId, req); } catch (e) {
      if (e && e.status) return err(e.status, e.message, e.code);
      throw e;
    }
    const now = clock();
    const base = {
      session: String(row.id), user_id: String(me.userId), channel_id: d.channelId, channel_name: '', title: d.title, privacy: d.privacy, kids: d.madeForKids ? 'true' : 'false',
      file_name: src.file.path.split('/').pop().slice(0, 200), upload_url: '', bytes_done: 0, total, state: 'pending', video_id: '', error: '', error_code: '',
      lease_owner: instanceId, lease_until: now + R.LEASE_MS, created: now, updated: now,
    };
    let made = await lib.insert('YouTubeJob', { ...base, source: src.source, src_user: src.as });
    if (made.stored === 'memory') {
      // A Data Store without the `source` and `src_user` columns takes the job as before, as long as the old way would pick this same video with the owner's token.
      await lib.remove('YouTubeJob', made.id);
      if (src.as || !src.legacySame) return err(503, "Greenroom can't upload that video yet (YouTubeJob needs the source and src_user columns).", 'not_ready');
      made = await lib.insert('YouTubeJob', base);
      if (made.stored === 'memory') { await lib.remove('YouTubeJob', made.id); return NOT_READY; }
    }
    const id = made.id, sure = durable(lib);
    try {
      const ch = await youtube.channelRow(lib, me.userId, d.channelId);
      const s = await startSession(token, d, total, src.type);
      if (s.error) { await lib.update('YouTubeJob', id, { state: 'failed', error: s.error.body.error, error_code: s.error.body.code || '', lease_until: 0, updated: clock() }); return s.error; }
      await sure.update('YouTubeJob', id, { channel_name: (ch && ch.label) || '', upload_url: R.sealUploadUrl(s.url, me.userId, row.id, env), state: 'uploading', lease_owner: '', lease_until: 0, updated: clock() });
    } catch (e) { await lib.update('YouTubeJob', id, { state: 'failed', error: 'Could not start the upload.', error_code: 'internal', lease_until: 0, updated: clock() }).catch(() => {}); throw e; }
    kick(id, req);
    return out(202, { job: R.jobView(await jobRow(lib, id), me.userId) });
  }

  async function status({ lib, me, row, grant, req }) {
    if (!grant.canEdit) return err(403, FOR_EDITORS);
    const job = await latestFor(lib, row.id);
    if (job && R.ACTIVE.includes(job.state) && Number(job.lease_until) <= clock() && !running.has(job.id)) kick(job.id, req);   // its instance went away
    return out(200, { job: R.jobView(job, me.userId) });
  }

  async function cancel({ lib, me, row, grant }) {
    if (!grant.canEdit) return err(403, FOR_EDITORS);
    const job = await latestFor(lib, row.id);
    if (!job || !R.ACTIVE.includes(job.state)) return out(200, { job: R.jobView(job, me.userId) });
    if (!grant.isOwner && String(job.user_id) !== String(me.userId)) return err(403, 'Only the person who started the upload, or the owner, can cancel it.');
    await lib.update('YouTubeJob', job.id, { state: 'canceled', upload_url: '', lease_until: 0, updated: clock() });
    return out(200, { job: R.jobView(await jobRow(lib, job.id), me.userId) });
  }

  async function handle(method, parts, ctx) {
    const { me, headers } = ctx;
    const page = me.deviceId || (headers && headers['x-greenroom'] === '1');
    if (parts.length === 0) {
      if (method === 'GET') return await status(ctx);
      if (method === 'POST') return page ? await start(ctx) : err(403, 'forbidden');
      if (method === 'DELETE') return page ? await cancel(ctx) : err(403, 'forbidden');
      return err(405, 'method not allowed');
    }
    if (parts.length === 1 && parts[0] === 'cancel') return method === 'POST' ? (page ? await cancel(ctx) : err(403, 'forbidden')) : err(405, 'method not allowed');
    return err(404, 'not found');
  }

  return { handle, drive, sweep, instanceId };
}

module.exports = { makePublisher };
