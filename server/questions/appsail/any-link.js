'use strict';
// "Anyone with the link" for one recording's cloud copy (Greenroom Rooms; plans/rooms/ANYONE-LINK-DEPLOY.md). A long random address opens a
// page that plays that one video, with its name and length and nothing else: no people, chat, questions, notes or files. Off unless this
// server's ANYONE_LINK is "1": every route below answers 404 otherwise. Nothing of the signed-in sharing is read or changed here.
//   GET    /api/anylink/owner/<sessionId>                 (owner)  -> {on}
//   POST   /api/anylink/owner/<sessionId>  {on:true}      (owner)  -> {token, page} a new address; any earlier one of this session stops
//   POST   /api/anylink/owner/<sessionId>  {on:false}     (owner)  -> {ok}         off at once
//   GET    /api/anylink/v          (X-Watch-Token)                 -> {name, lengthSeconds, url, picture?, expiresAt, rooms?}; 404 code 'deleted'
//   GET    /api/anylink/picture?t=<ticket>                            the copy's own poster, when it has one
//   GET    /api/anylink/video?t=<ticket>                              the bytes, Range only, through this server
// The address is never in a request's path (paths are logged): it goes in a header, and the media addresses hold a
// signed ticket that names the link and runs out.
// Only a hash of the address is kept (table LibAnyLink). No answer carries a WorkDrive address or token. Limits are this process's own
// memory, per address and per link, and touch none of the others.
const crypto = require('node:crypto');
const { Readable, Transform } = require('node:stream');
const { fromOurPage } = require('./auth');
const { makeCloudCopies } = require('./cloud-copies');
const R = require('./packages-rules');
const S = require('./sealing');
const LS = require('./library-sync-rules');
const { DELETED } = require('./gone-rules');
const { deriveKey } = require('./workdrive-rules');

const TABLE = 'LibAnyLink';
const TOKEN_RE = /^[A-Za-z0-9_-]{43}$/;
const MIN = 60 * 1000, HOUR = 60 * MIN;
const TICKET_MS = 10 * MIN;                 // the page asks again when it runs out
const CHOSEN_MS = MIN;                      // which file a link plays is asked of the owner's storage this often
const LIMITS = { viewsPerHour: 30, picturesPerHour: 60, missesPerHour: 30, streamsPerAddress: 2, streamsPerLink: 4, streamsTotal: 6, perLinkPerMinute: 120 };
const FIRST_BYTE_MS = 15000, STALL_MS = 30000;
const HEADERS = { 'Cache-Control': 'private, no-store', 'X-Robots-Tag': 'noindex, nofollow', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer' };

const hashOf = (token) => crypto.createHash('sha256').update(token).digest('hex');
const out = (status, body) => ({ status, body });
const gone = () => out(404, { error: 'This link is off, or never was.' });
// A recording made in Greenroom Rooms (`room_rec`, library.js): the watch page wears the Rooms look for it, and only for it.
// Said as one flag in an answer, and as `?rooms` in the address handed out, so a link that is later off can look the same.
const roomsLook = (row) => (Number(row.room_rec) === 1 ? { rooms: true } : {});

function makeAnyLink({ libFor, auth, packages, env = process.env, clock = Date.now, fetch = globalThis.fetch }) {
  const views = new Map(), misses = new Map(), pictures = new Map(), playing = new Map();
  const linkAsks = new Map(), linkPlaying = new Map(), chosen = new Map();
  let playingTotal = 0;
  const recent = (map, ip, now) => { const a = (map.get(ip) || []).filter((t) => now - t < HOUR); if (map.size > 20000) map.clear(); map.set(ip, a); return a; };
  const signer = () => S.signer(deriveKey(env, 'anylink-hmac'));

  async function owned(req, sessionId) {
    const me = await auth.userFor(req);
    if (!me) return { res: out(401, { error: 'Sign in first.' }) };
    const lib = libFor(req);
    const row = (await lib.select('LibSession', { id: sessionId }))[0];
    if (!row || String(row.owner_id) !== String(me.userId) || LS.isTrashed(row)) return { res: out(404, { error: 'not found' }) };
    return { me, lib, row };
  }
  const rowsOf = (lib, sessionId) => lib.select(TABLE, { session: String(sessionId) });
  const off = async (lib, sessionId) => { for (const r of await rowsOf(lib, sessionId)) await lib.remove(TABLE, r.id); };

  // The one video: the owner's edited one when there is one, else the recording. Never a render (it may have chat drawn on it).
  async function videoOf(lib, row, req) {
    for (const source of ['export', 'recording']) {
      const v = await packages.videoFor({ lib, row, req, source });
      if (v && !v.error) return v;
    }
    return null;
  }

  // Off needs no session row: a purged or trashed one can still be turned off. "ok" only when no address is left for it.
  async function turnOff(req, sessionId, body) {
    const me = await auth.userFor(req);
    if (!me) return out(401, { error: 'Sign in first.' });
    if (!(me.deviceId || fromOurPage(req.headers))) return out(403, { error: 'forbidden' });
    const lib = libFor(req);
    const rows = await rowsOf(lib, sessionId);
    const mine = rows.filter((r) => String(r.owner_id) === String(me.userId));
    for (const r of mine) await lib.remove(TABLE, r.id);
    return rows.length > mine.length ? out(404, { error: 'not found' }) : out(200, { ok: true });
  }

  async function owner({ method, req, sessionId, body }) {
    if (method === 'POST' && (!body || body.on !== true)) return turnOff(req, sessionId, body);
    const o = await owned(req, sessionId);
    if (o.res) return o.res;
    if (method === 'GET') return out(200, { on: (await rowsOf(o.lib, sessionId)).length > 0 });
    if (method !== 'POST') return out(405, { error: 'method not allowed' });
    if (!(o.me.deviceId || fromOurPage(req.headers))) return out(403, { error: 'forbidden' });
    const { lib } = o;
    const pkg = await makeCloudCopies({ lib }).live(sessionId);
    const video = pkg && await videoOf(lib, o.row, req);
    if (!video) return out(409, { error: 'There is no video in the cloud copy yet.', code: 'no_video' });
    await off(lib, sessionId);
    const token = crypto.randomBytes(32).toString('base64url');
    const saved = await lib.insert(TABLE, { session: String(sessionId), owner_id: o.me.userId, pkg: String(pkg.id), path: video.file.path, token_hash: hashOf(token), made: clock() });
    if (saved.stored === 'memory' && env.ANYONE_LINK_MEMORY !== '1') { await lib.remove(TABLE, saved.id); return out(503, { error: "Greenroom can't keep this link yet (the LibAnyLink table is missing on the server).", code: 'not_ready' }); }
    return out(200, { token, page: '/watch/' + (roomsLook(o.row).rooms ? '?rooms' : '') + '#' + token });   // the page to hand out, whole but for the site's address
  }

  // One link's requests, whoever makes them: none can spend the owner's storage limits.
  function tooBusy(link, now) {
    const key = String(link.id);
    const asked = (linkAsks.get(key) || []).filter((t) => now - t < MIN);
    if (linkAsks.size > 5000) linkAsks.clear();
    linkAsks.set(key, asked);
    if (asked.length >= LIMITS.perLinkPerMinute) return true;
    asked.push(now);
    return false;
  }
  async function chosenVideo(o, req, now) {
    const key = String(o.link.id);
    const kept = chosen.get(key);
    if (kept && now - kept.at < CHOSEN_MS) return kept.video;
    const video = await videoOf(o.lib, o.row, req);
    if (chosen.size > 2000) chosen.clear();
    if (video) chosen.set(key, { at: now, video }); else chosen.delete(key);
    return video;
  }

  // What a link opens now, or null: turned off, the cloud copy gone or made anew, the session in Recently deleted.
  // `by`: {token} from the page, or {id} from a ticket.
  async function opened(req, by) {
    if (by.token !== undefined && !TOKEN_RE.test(by.token)) return null;
    const lib = libFor(req);
    const link = (await lib.select(TABLE, by.token !== undefined ? { token_hash: hashOf(by.token) } : { id: String(by.id) }))[0];
    if (!link) return null;
    const row = (await lib.select('LibSession', { id: String(link.session) }))[0];
    if (!row || LS.isTrashed(row) || String(row.owner_id) !== String(link.owner_id)) return null;
    const pkg = await makeCloudCopies({ lib }).live(row.id);
    return pkg && String(pkg.id) === String(link.pkg) ? { lib, link, row, pkg } : null;
  }
  // The video a link may play: the edited one, or the very file it was made for.
  const allowed = (link, v) => !!v && (v.kind === 'export' || v.file.path === link.path);

  async function view({ req, token, ip }) {
    const now = clock();
    const seen = recent(views, ip, now), wrong = recent(misses, ip, now);
    if (seen.length >= LIMITS.viewsPerHour || wrong.length >= LIMITS.missesPerHour) return out(429, { error: 'Too many tries from here. Try again later.' });
    const o = await opened(req, { token });
    if (!o) { wrong.push(now); return gone(); }
    if (tooBusy(o.link, now)) return out(429, { error: 'Too many tries at this link. Try again in a minute.', ...roomsLook(o.row) });
    // Deleted straight in WorkDrive (gone.js). A link plays only the cloud copy, so YouTube makes no difference here.
    if (packages.checkGone && (await packages.checkGone({ lib: o.lib, row: o.row, req })).cloud) {
      chosen.delete(String(o.link.id));
      return out(404, { error: DELETED, code: 'deleted', ...roomsLook(o.row) });
    }
    const v = await chosenVideo(o, req, now);
    if (!allowed(o.link, v)) return out(404, { error: 'The video is not ready. Try again later.', ...roomsLook(o.row) });
    const ticket = signer().sign({ a: String(o.link.id), f: String(v.file.id) }, now + TICKET_MS);
    if (!ticket) return out(503, { error: 'That did not work. Try again.' });
    seen.push(now);
    const poster = packages.posterFor && await packages.posterFor({ lib: o.lib, row: o.row, req, videoId: v.file.id });
    return out(200, { name: o.row.title || o.pkg.title || '', lengthSeconds: Number(o.pkg.length_s) || 0, url: `/api/anylink/video?t=${ticket}`,
      ...(poster ? { picture: `/api/anylink/picture?t=${ticket}` } : {}), expiresAt: now + TICKET_MS, ...roomsLook(o.row) });
  }

  // The poster's bytes: {status, headers, body (a Readable)}. Asked the same way as the video, so off is off.
  async function picture({ req, ticket, ip }) {
    const bad = (status) => ({ status, headers: { ...HEADERS }, body: null });
    const now = clock();
    const c = signer().verify(ticket, now);
    const o = c && await opened(req, { id: c.a });
    if (!o) return bad(404);
    if (tooBusy(o.link, now)) return bad(429);
    const asked = recent(pictures, ip, now);
    if (asked.length >= LIMITS.picturesPerHour) return bad(429);
    asked.push(now);
    const v = await chosenVideo(o, req, now);
    if (!allowed(o.link, v) || String(v.file.id) !== String(c.f)) return bad(404);
    const poster = packages.posterFor && await packages.posterFor({ lib: o.lib, row: o.row, req, videoId: v.file.id });
    if (!poster) return bad(404);
    let up;
    try { up = await fetch(poster.url, { headers: { Authorization: poster.authorization, Accept: '*/*' }, signal: AbortSignal.timeout(FIRST_BYTE_MS) }); } catch (_) { up = null; }
    if (!up || !up.ok) return bad(502);
    const bytes = Buffer.from(await up.arrayBuffer());
    if (bytes.length > R.THUMB_MAX_BYTES) return bad(502);
    return { status: 200, headers: { 'Content-Type': poster.type, 'Content-Length': bytes.length, ...HEADERS }, body: Readable.from([bytes]) };
  }

  // {status, headers, body (a Readable) | null, done()}
  async function video({ req, ticket, range, ip }) {
    const bad = (status, error, extra = {}) => ({ status, headers: { 'Content-Type': 'application/json', ...HEADERS, ...extra }, body: Readable.from([JSON.stringify({ error })]), done() {} });
    const now = clock();
    const c = signer().verify(ticket, now);
    const o = c && await opened(req, { id: c.a });   // asked again on every request: turning it off stops a video that is playing
    if (!o) return bad(404, 'This link is off, or the page needs reloading.');
    if (tooBusy(o.link, now)) return bad(429, 'Too many tries at this link. Try again in a minute.', { 'Retry-After': '10' });
    const rng = R.previewRange(range);
    if (!rng) return { status: 416, headers: { 'Content-Range': 'bytes */0', ...HEADERS }, body: null, done() {} };
    const v = await chosenVideo(o, req, now);
    const type = allowed(o.link, v) && String(v.file.id) === String(c.f) && R.videoType(v.file.path);
    if (!type) return bad(404, 'not found');
    const mine = playing.get(ip) || 0;
    const linkKey = String(o.link.id), ofLink = linkPlaying.get(linkKey) || 0;
    if (mine >= LIMITS.streamsPerAddress || ofLink >= LIMITS.streamsPerLink || playingTotal >= LIMITS.streamsTotal) return bad(429, 'Too many videos playing at once. Try again in a moment.', { 'Retry-After': '2' });
    playing.set(ip, mine + 1); linkPlaying.set(linkKey, ofLink + 1); playingTotal++;
    const ctl = new AbortController();
    let released = false;
    const done = () => { if (released) return; released = true; ctl.abort(); playing.set(ip, Math.max(0, (playing.get(ip) || 1) - 1)); linkPlaying.set(linkKey, Math.max(0, (linkPlaying.get(linkKey) || 1) - 1)); playingTotal = Math.max(0, playingTotal - 1); };
    const first = setTimeout(() => ctl.abort(), FIRST_BYTE_MS);
    let up;
    try { up = await fetch(v.url, { headers: { Authorization: v.authorization, Accept: '*/*', Range: `bytes=${rng.start}-${rng.end}` }, signal: ctl.signal }); } catch (_) { up = null; }
    clearTimeout(first);
    if (!up || !(up.status === 206 || (up.status === 200 && rng.start === 0)) || !up.body) { done(); return bad(502, 'That did not work. Try again.'); }
    const cr = /^bytes (\d+)-(\d+)\/(\d+)$/.exec((up.headers && up.headers.get('content-range')) || '');
    const total = cr ? Number(cr[3]) : Number(v.file.size) || 0;
    const want = Math.max(0, Math.min(rng.end - rng.start + 1, R.CHUNK_BYTES, total - rng.start));
    let left = want, stall;
    const arm = () => { clearTimeout(stall); stall = setTimeout(() => body.destroy(new Error('stalled')), STALL_MS); };
    const body = new Transform({
      transform(chunk, _enc, cb) {
        if (left === 0) return cb();
        arm();
        if (chunk.length >= left) { this.push(chunk.subarray(0, left)); left = 0; ctl.abort(); clearTimeout(stall); this.push(null); return cb(); }
        left -= chunk.length; cb(null, chunk);
      },
      flush(cb) { clearTimeout(stall); cb(); },
      destroy(e, cb) { clearTimeout(stall); done(); cb(e); },
    });
    const src = typeof up.body.pipe === 'function' ? up.body : Readable.fromWeb(up.body);
    src.on('error', (e) => { if (left > 0) body.destroy(e); }); body.on('close', done); arm();
    src.pipe(body);
    return { status: 206, headers: { 'Content-Type': type, 'Content-Length': want, 'Content-Range': `bytes ${rng.start}-${rng.start + want - 1}/${total}`, 'Accept-Ranges': 'bytes', ...HEADERS }, body, done };
  }

  // The HTTP side. `readBody` and `ip` come from server-app.js.
  async function route(req, res, url, { readBody, ip }) {
    const send = (r) => { res.writeHead(r.status, { 'Content-Type': 'application/json', ...HEADERS }); res.end(JSON.stringify(r.body)); };
    if (env.ANYONE_LINK !== '1') return send(out(404, { error: 'not found' }));
    try {
      let m = /^\/api\/anylink\/owner\/([0-9]{1,24})$/.exec(url.pathname);
      if (m) {
        const body = req.method === 'POST' ? await readBody(req, 1000) : {};
        if (body === null) return send(out(400, { error: 'bad request' }));
        return send(await owner({ method: req.method, req, sessionId: m[1], body }));
      }
      m = /^\/api\/anylink\/(v|video|picture)$/.exec(url.pathname);
      if (!m || (req.method !== 'GET' && req.method !== 'HEAD')) return send(gone());
      if (m[1] === 'v') return send(await view({ req, token: String(req.headers['x-watch-token'] || ''), ip }));
      if (m[1] === 'picture') {
        const p = await picture({ req, ticket: url.searchParams.get('t'), ip });
        res.writeHead(p.status, p.headers);
        return p.body && req.method !== 'HEAD' ? p.body.pipe(res) : res.end();
      }
      const r = await video({ req, ticket: url.searchParams.get('t'), range: req.headers.range, ip });
      res.writeHead(r.status, r.headers);
      if (!r.body || req.method === 'HEAD') { r.done(); return res.end(); }
      res.on('close', r.done);
      r.body.on('error', () => res.destroy());
      r.body.pipe(res);
    } catch (e) {
      console.error('anylink error', e && e.message ? e.message : String(e));
      if (!res.headersSent) send(out(e && e.status === 503 ? 503 : 500, { error: 'That did not work. Try again.' })); else res.destroy();
    }
  }
  // The recording went to Recently deleted, or for good: its link's row goes, so a restore brings none back.
  const forget = (lib, sessionId) => off(lib, sessionId);
  // For the scheduled cleanup: rows of recordings that are gone or deleted. Only LibAnyLink is written.
  async function purge(lib, max = 100) {
    let removed = 0;
    for (const link of await lib.select(TABLE, {})) {
      if (removed >= max) break;
      const row = (await lib.select('LibSession', { id: String(link.session) }))[0];
      if (!row || LS.isTrashed(row)) { await lib.remove(TABLE, link.id); removed += 1; }
    }
    return removed;
  }
  return { route, owner, view, video, picture, forget, purge };
}

module.exports = { makeAnyLink, TABLE, LIMITS, hashOf };
