'use strict';
// Stage co-host path (docs/specs/stage-cohost.md C7): a browser runs the console through this server; the Mac stays
// the one source of truth. Everything here is in memory (a restart means the Mac calls /open again and co-hosts
// rejoin with their saved tokens). Mirrors stage.js: same host key, same knock idea, SSE plus polling.
//
//  host (X-Host-Key of the questions session)
//   POST /api/cohost/<code>/open          {}                       -> {ok}   (makes the room; again = no change; `created` says which. A room made after a server restart starts its signal numbers at the process start time)
//   GET  /api/cohost/<code>/cohosts                                -> {cohosts, knocks}
//   POST /api/cohost/<code>/admit         {id, allow}              -> {ok}
//   POST /api/cohost/<code>/remove        {id}                     -> {ok}
//   POST /api/cohost/<code>/state         {rev, state}             -> {ok, watching}
//   POST /api/cohost/<code>/levels        {levels}                 -> {ok, watching}
//   POST /api/cohost/<code>/preview       raw JPEG <= 150 KB       -> {n, watching}
//   POST /api/cohost/<code>/thumb/<key>   raw JPEG <= 20 KB        -> {ok, rev}
//   GET  /api/cohost/<code>/host/stream?after=   SSE, event "host"   |   GET .../host/actions?after= polling
//   POST /api/cohost/<code>/ack           {id, ok, error?, message?} -> {ok}
//   GET  /api/cohost/<code>/upload/<id>   the uploaded file (raw)  |   POST .../upload/<id>/delete
//  co-host (browser: ?t=<cohostToken>, or header X-Cohost-Token)
//   POST /api/cohost/join                 {code, name, device?, cohostToken?} -> {code, id, knockId?, cohostToken}   (the code is the session code, digits; no invite link)
//   GET  /api/cohost/<code>/knock         -> {state}
//   GET  /api/cohost/<code>/stream        SSE: state, preview, cohosts, levels, ack, bye   |   GET .../poll?rev=&ack=
//   GET  /api/cohost/<code>/preview       latest JPEG        |   GET .../thumb/<key>
//   POST /api/cohost/<code>/action        {id, rev, type, ...args} -> {ok, seq}
//   POST /api/cohost/<code>/upload        {name, size, type}  -> {uploadId, chunkBytes, chunks}
//   POST /api/cohost/<code>/upload/<id>/chunk?n=   raw bytes   |   POST .../upload/<id>/finish
//
// handle() returns {status, body} | {status, raw, contentType, headers?} | {stream: {...}} (app.js hands that to subscribe()).

const crypto = require('node:crypto');
const R = require('./rules');
const C = require('./cohost-rules');
const { findTeamSession } = require('./team');
const S = require('./stage-rules');
const { hashKey, sameHash } = require('./core');

const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });

// How big a body app.js should read for a request: {raw: bytes} for binary routes, else {json: chars}.
function limitsFor(method, path) {
  if (method !== 'POST') return { json: 1000 };
  const p = String(path || '');
  if (/\/preview\/?$/.test(p)) return { raw: C.MAX_PREVIEW_BYTES };
  if (/\/thumb\/[^/]+\/?$/.test(p)) return { raw: C.MAX_THUMB_BYTES };
  if (/\/upload\/[^/]+\/chunk\/?$/.test(p)) return { raw: C.CHUNK_BYTES };
  if (/\/state\/?$/.test(p)) return { json: C.MAX_STATE_JSON + 1024 };
  return { json: 10000 };
}

function makeCohost({ randomBytes = crypto.randomBytes, setInterval: setIv = setInterval, sseHeartbeatMs = 20000, startSeq = Date.now() } = {}) {
  const rooms = new Map();      // questions code -> room
  let streamTotal = 0;
  const perIp = new Map();

  // room: { code, hostHash, expiresAt, box (host mailbox), hostStreams:Set, streams:Set (co-host),
  //         cohosts: Map<id, cohost>, state:{rev, state}|null, stateAt, preview:{n, buf, at}|null, thumbs: Map<key,{rev,buf}>,
  //         uploads: Map<id, upload>, owners: Map<actionId, cohostId>, acks: [{seq,to,id,ok,error,message}], ackSeq, levelsAt, lastWatching }
  // cohost: { id, name, kind, label, tokenHash, state: pending|allowed|declined|expired, at, joinedAt, rate:{...} }

  const hex = (n) => randomBytes(n).toString('hex');

  function hostPush(room, type, data, now) {
    const it = S.pushSignal(room.box, { to: 'host', type, data }, now);
    for (const e of room.hostStreams) { try { e.res.write(hostFrame(it)); } catch (_) { /* gone */ } }
    return it;
  }
  const hostFrame = (it) => C.frame('host', { seq: it.seq, type: it.type, data: it.data, at: it.at }, it.seq);

  const allowed = (room) => [...room.cohosts.values()].filter((c) => c.state === 'allowed');
  const connectedIds = (room) => new Set([...room.streams].map((e) => e.cohost.id));
  const watching = (room) => connectedIds(room).size;
  const publicList = (room) => {
    const on = connectedIds(room);
    return allowed(room).map((c) => ({ id: c.id, name: c.name, kind: c.kind, label: c.label, joinedAt: c.joinedAt, connected: on.has(c.id) }));
  };

  function send(room, event, data, { id = null, only = null } = {}) {
    const text = C.frame(event, data, id);
    for (const e of room.streams) {
      if (only && e.cohost.id !== only) continue;
      try { e.res.write(text); } catch (_) { /* gone */ }
    }
  }
  function endCohostStreams(room, cohostId, bye) {
    for (const e of [...room.streams]) {
      if (cohostId && e.cohost.id !== cohostId) continue;
      if (bye) { try { e.res.write(C.frame('bye', { reason: bye })); } catch (_) { /* gone */ } }
      e.drop(); try { e.res.end(); } catch (_) { /* gone */ }
    }
  }
  // Tell everybody who is connected (and the Mac) when the number of people watching changes.
  function announce(room, now) {
    const n = watching(room);
    send(room, 'cohosts', { cohosts: publicList(room) });
    if (n !== room.lastWatching) { room.lastWatching = n; hostPush(room, 'watching', { count: n }, now); }
  }

  function dropUploads(room, cohostId) {
    for (const [id, u] of [...room.uploads]) if (!cohostId || u.cohostId === cohostId) room.uploads.delete(id);
  }
  function destroy(room, now, reason) {
    endCohostStreams(room, null, reason);
    for (const e of [...room.hostStreams]) { e.drop(); try { e.res.end(); } catch (_) { /* gone */ } }
    for (const c of room.codes) rooms.delete(c);
    rooms.delete(room.code);
  }
  function sweepRoom(room, now) {
    for (const k of [...room.cohosts.values()]) {
      if (k.state === 'pending' && now - k.at >= C.KNOCK_TTL_MS) {
        k.state = 'expired'; k.at = now;
        hostPush(room, 'knock-gone', { id: k.id }, now);
      } else if ((k.state === 'declined' || k.state === 'expired') && now - k.at >= C.KNOCK_KEEP_MS) room.cohosts.delete(k.id);
    }
    for (const [id, u] of [...room.uploads]) {
      const t = u.ready ? u.readyAt + C.UPLOAD_READY_TTL_MS : u.at + C.UPLOAD_OPEN_TTL_MS;
      if (now >= t) room.uploads.delete(id);
    }
  }
  // The room lives as long as the stored session does, and the stored session lives while the host is heard from: a host call or
  // a host stream still open pushes the room's expiry forward (it was copied once, at open, and would end mid-session).
  function extend(r, now) { r.expiresAt = Math.max(r.expiresAt, now + R.SESSION_TTL_MS); }
  function sweep(now) {
    for (const r of [...rooms.values()]) {
      if (r.hostStreams.size > 0) extend(r, now);
      if (r.expiresAt <= now) destroy(r, now, 'closed'); else sweepRoom(r, now);
    }
  }
  // reason 'rotated' when the host made a new code, else 'closed' (Stage left). Every co-host hears `bye` with it.
  function closeRoom(code, now = Date.now(), reason = 'closed') {
    const r = rooms.get(R.normalizeCode(code));
    if (r) destroy(r, now, reason === 'rotated' ? 'rotated' : 'closed');
  }

  // "New code": the same room under a new way in. The old code still reaches whoever is already let in (by their token) but
  // no longer takes a new knock.
  function rotate(oldCode, newCode) {
    const r = rooms.get(R.normalizeCode(oldCode));
    if (!r || !newCode) return;
    r.codes.add(newCode); r.code = newCode; rooms.set(newCode, r);
  }

  function live(code, now, headers) {
    const c = R.normalizeCode(code);
    const r = c && rooms.get(c);
    if (!r) return null;
    if (r.hostStreams.size > 0 || (headers && hostOk(r, headers))) extend(r, now);
    if (r.expiresAt <= now) { destroy(r, now, 'closed'); return null; }
    sweepRoom(r, now);
    return r;
  }
  function hostOk(room, headers) {
    const k = headers['x-host-key'];
    return typeof k === 'string' && k.length > 0 && sameHash(hashKey(k), room.hostHash);
  }
  // A code that belongs to a session in the store (live or over) is a code someone really had: a page still holding it is not guessing.
  async function known(store, code) { const c = R.normalizeCode(code); return !!(c && store && await findTeamSession(store, c)); }
  const cohostByToken = (room, token) => {
    if (typeof token !== 'string' || !token) return null;
    const h = hashKey(token);
    for (const c of room.cohosts.values()) if (sameHash(h, c.tokenHash)) return c;
    return null;
  };
  const authCohost = (room, headers, query) => {
    const c = cohostByToken(room, headers['x-cohost-token'] || query.t);
    return c && c.state === 'allowed' ? c : null;
  };
  const newCohostRate = () => ({ actions: [], chunks: [], polls: [], uploads: [] });

  async function handle({ method, path, headers = {}, query = {}, body, raw = null, store, now = Date.now(), ip = 'unknown', limits = null }) {
    const parts = String(path || '/').replace(/^\/api\/cohost(?=\/|$)/, '').split('/').filter(Boolean).map((p) => { try { return decodeURIComponent(p); } catch (_) { return ''; } });
    if (rooms.size > C.MAX_ROOMS / 2) sweep(now);
    const [a, b, c, d] = parts;

    // ---- the browser joins with the session code (the same digits the audience and presenters use)
    if (a === 'join' && parts.length === 1 && method === 'POST') {
      if (limits && !limits.allow('join', ip, now)) return err(429, 'Slow down a little, then try again.');
      if (limits && limits.blocked(ip, now)) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      const room = live(body && body.code, now);
      if (!room) { if (limits && !(await known(store, body && body.code))) limits.miss(ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage).'); }
      const had = cohostByToken(room, body.cohostToken);
      // A replaced code (New code) still lets back in whoever was already let in, but takes no new knock.
      if (!(had && had.state === 'allowed') && room.code !== R.normalizeCode(body.code)) { if (limits) limits.miss(ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage).'); }
      if (had && had.state === 'allowed') {
        hostPush(room, 'joined', { id: had.id, name: had.name, kind: had.kind, label: had.label }, now);
        return out(200, { code: room.code, id: had.id, cohostToken: body.cohostToken });
      }
      const name = C.cleanName(body.name);
      if (!name) return err(400, 'Type your name first.');
      if ([...room.cohosts.values()].filter((k) => k.state === 'pending').length >= C.MAX_PENDING_KNOCKS) return err(429, 'The host already has people waiting. Try again in a minute.');
      const token = hex(32);
      const id = hex(8);
      const kind = body.device === 'phone' || body.device === 'desktop' ? body.device : C.deviceKind(headers['user-agent']);
      const k = { id, name, kind, label: C.label(name, kind), tokenHash: hashKey(token), state: 'pending', at: now, joinedAt: null, rate: newCohostRate() };
      room.cohosts.set(id, k);
      hostPush(room, 'knock', { id, label: k.label, name, kind }, now);
      return out(200, { code: room.code, id, knockId: id, cohostToken: token });
    }

    // ---- the Mac opens the co-host room for its session code (idempotent)
    if (a && b === 'open' && parts.length === 2 && method === 'POST') {
      if (limits && !limits.allow('stage', ip, now)) return err(429, 'Slow down a little, then try again.');
      const code = R.normalizeCode(a);
      const session = code && await findTeamSession(store, code);   // the TEAM code only; the audience code opens nothing here
      if (!session || R.isExpired(session, now)) return err(404, 'not found');
      const key = headers['x-host-key'];
      if (typeof key !== 'string' || !key || !sameHash(hashKey(key), session.host_key_hash)) return err(403, 'forbidden');
      if (!rooms.has(code)) {
        if (rooms.size >= C.MAX_ROOMS) return err(503, 'try again');
        rooms.set(code, {
          code, codes: new Set([code]), hostHash: session.host_key_hash, expiresAt: Number(session.expires_at), box: { ...S.newMailbox(), seq: startSeq },
          hostStreams: new Set(), streams: new Set(), cohosts: new Map(), state: null, stateAt: 0, preview: null, previewAt: 0,
          thumbs: new Map(), uploads: new Map(), owners: new Map(), acks: [], ackSeq: 0, levelsAt: 0, lastWatching: 0,
        });
      } else { extend(rooms.get(code), now); return out(200, { ok: true, created: false }); }
      return out(200, { ok: true, created: true });
    }

    if (a && b) {
      const room = live(a, now, headers);
      // Never for the host: a request with the room's host key is not a guess, whatever others behind the same address did.
      if (limits && limits.blocked(ip, now) && !(room && hostOk(room, headers))) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      if (!room) { if (limits && !(await known(store, a))) limits.miss(ip, now); return err(404, 'not found'); }
      const rest = parts.slice(2);

      // ================= host calls
      if (['cohosts', 'admit', 'remove', 'state', 'levels', 'ack', 'host'].includes(b) || (b === 'preview' && method === 'POST') ||
          (b === 'thumb' && method === 'POST') || (b === 'upload' && method === 'GET') || (b === 'upload' && c && rest[1] === 'delete')) {
        if (!hostOk(room, headers)) return err(403, 'forbidden');

        if (b === 'cohosts' && method === 'GET') {
          const knocks = [...room.cohosts.values()].filter((k) => k.state === 'pending').map((k) => ({ id: k.id, label: k.label, name: k.name, kind: k.kind, at: k.at }));
          return out(200, { cohosts: publicList(room), knocks, watching: watching(room) });
        }
        if (b === 'admit' && method === 'POST') {
          const k = body && typeof body.id === 'string' ? room.cohosts.get(body.id) : null;
          if (!k || k.state !== 'pending') return err(404, 'not found');
          if (body.allow === true) {
            if (allowed(room).length >= C.MAX_COHOSTS) return err(409, 'Three co-hosts are already in. Remove one first.');
            k.state = 'allowed'; k.at = now; k.joinedAt = now;
            hostPush(room, 'joined', { id: k.id, name: k.name, kind: k.kind, label: k.label }, now);
            send(room, 'cohosts', { cohosts: publicList(room) });
          } else { k.state = 'declined'; k.at = now; }
          return out(200, { ok: true });
        }
        if (b === 'remove' && method === 'POST') {
          const k = body && typeof body.id === 'string' ? room.cohosts.get(body.id) : null;
          if (!k || k.state !== 'allowed') return err(404, 'not found');
          endCohostStreams(room, k.id, 'removed');
          dropUploads(room, k.id);
          room.cohosts.delete(k.id);
          announce(room, now);
          return out(200, { ok: true });
        }
        if (b === 'state' && method === 'POST') {
          const v = C.validateState(body);
          if (!v.ok) return err(400, v.error);
          if (Buffer.byteLength(JSON.stringify(v.state)) > C.MAX_STATE_JSON) return err(413, 'state too large');
          if (room.state && v.rev <= room.state.rev) return out(409, { error: 'stale', rev: room.state.rev });
          if (room.stateAt && now - room.stateAt < C.RATE.stateMinGapMs) return out(429, { error: 'slow down', retryMs: C.RATE.stateMinGapMs });
          room.state = { rev: v.rev, state: v.state }; room.stateAt = now;
          send(room, 'state', room.state);
          return out(200, { ok: true, watching: watching(room) });
        }
        if (b === 'levels' && method === 'POST') {
          const n = watching(room);
          if (!n) return out(200, { ok: true, watching: 0 });
          const levels = C.validateLevels(body);
          if (!levels) return err(400, 'bad levels');
          if (room.levelsAt && now - room.levelsAt < C.RATE.levelsMinGapMs) return out(200, { ok: true, dropped: true, watching: n });
          room.levelsAt = now;
          send(room, 'levels', { levels, t: now });
          return out(200, { ok: true, watching: n });
        }
        if (b === 'preview' && method === 'POST') {
          if (!raw) return err(413, 'preview too large');
          if (!C.isJpeg(raw)) return err(415, 'preview must be a JPEG');
          if (room.previewAt && now - room.previewAt < C.RATE.previewMinGapMs) return out(429, { error: 'slow down', retryMs: C.RATE.previewMinGapMs });
          const n = (room.preview ? room.preview.n : 0) + 1;
          room.preview = { n, buf: raw, at: now }; room.previewAt = now;
          send(room, 'preview', { n });
          return out(200, { n, watching: watching(room) });
        }
        if (b === 'thumb' && method === 'POST') {
          if (!c || !C.THUMB_KEY_RE.test(c)) return err(400, 'bad key');
          if (!raw) return err(413, 'thumbnail too large');
          if (!C.isJpeg(raw)) return err(415, 'thumbnail must be a JPEG');
          if (!room.thumbs.has(c) && room.thumbs.size >= C.MAX_THUMBS) return err(409, 'too many thumbnails');
          const rev = (room.thumbs.get(c) ? room.thumbs.get(c).rev : 0) + 1;
          room.thumbs.set(c, { rev, buf: raw });
          return out(200, { ok: true, rev });
        }
        if (b === 'ack' && method === 'POST') {
          const id = body && body.id;
          const owner = typeof id === 'string' ? room.owners.get(id) : null;
          if (!owner) return err(404, 'unknown action');
          const item = { seq: ++room.ackSeq, to: owner, id, ok: body.ok === true };
          if (!item.ok) item.error = typeof body.error === 'string' ? body.error.slice(0, 200) : 'failed';
          else if (typeof body.message === 'string' && body.message) item.message = body.message.slice(0, 200);   // what happened, for actions that report (clip)
          room.acks.push(item);
          while (room.acks.length > C.ACK_KEEP) room.acks.shift();
          send(room, 'ack', { seq: item.seq, id: item.id, ok: item.ok, error: item.error, message: item.message }, { id: item.seq, only: owner });
          return out(200, { ok: true });
        }
        if (b === 'host' && c === 'stream' && method === 'GET') return { status: 200, body: null, stream: { kind: 'host', room, after: C.parseAfter(query, headers) } };
        if (b === 'host' && c === 'actions' && method === 'GET') {
          S.pruneMailbox(room.box, now);
          const items = S.signalsAfter(room.box, 'host', C.parseAfter(query, {}), now).map((i) => ({ seq: i.seq, type: i.type, data: i.data, at: i.at }));
          return out(200, { events: items, last: room.box.seq });
        }
        if (b === 'upload' && c && method === 'GET' && rest.length === 1) {
          const u = room.uploads.get(c);
          if (!u || !u.ready) return err(404, 'not found');
          return { status: 200, raw: u.buf, contentType: u.mime, headers: { 'X-File-Name': encodeURIComponent(u.name) } };
        }
        if (b === 'upload' && c && method === 'POST' && rest[1] === 'delete') {
          room.uploads.delete(c);
          return out(200, { ok: true });
        }
        return err(404, 'not found');
      }

      // ================= co-host calls
      if (b === 'knock' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const k = cohostByToken(room, headers['x-cohost-token'] || query.t);
        if (!k) return err(403, 'forbidden');
        return out(200, { state: k.state, id: k.id });
      }
      const me = authCohost(room, headers, query);
      if (!me) return err(403, 'forbidden');

      if (b === 'stream' && method === 'GET') return { status: 200, body: null, stream: { kind: 'cohost', room, cohost: me, after: C.parseAfter(query, headers) } };

      if (b === 'poll' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        if (!C.rateOk(me.rate.polls, now, C.RATE.pollsPerMinute)) return err(429, 'Slow down a little, then try again.');
        const rev = parseInt(query.rev, 10) || 0;
        const ack = parseInt(query.ack, 10) || 0;
        const res = {
          rev: room.state ? room.state.rev : 0, previewN: room.preview ? room.preview.n : 0,
          acks: room.acks.filter((x) => x.to === me.id && x.seq > ack).map((x) => ({ seq: x.seq, id: x.id, ok: x.ok, error: x.error, message: x.message })),
          lastAck: room.ackSeq, cohosts: publicList(room),
        };
        if (room.state && room.state.rev > rev) res.state = room.state.state;
        return out(200, res);
      }
      if (b === 'preview' && method === 'GET') {
        if (!room.preview) return err(404, 'no preview yet');
        return { status: 200, raw: room.preview.buf, contentType: 'image/jpeg', headers: { 'X-Preview-N': String(room.preview.n) } };
      }
      if (b === 'thumb' && method === 'GET') {
        const t = c && room.thumbs.get(c);
        if (!t) return err(404, 'not found');
        return { status: 200, raw: t.buf, contentType: 'image/jpeg', headers: { 'X-Thumb-Rev': String(t.rev), 'Cache-Control': 'private, max-age=300' } };
      }

      if (b === 'action' && method === 'POST') {
        if (!C.rateOk(me.rate.actions, now, C.RATE.actionsPerMinute)) return err(429, 'Slow down a little, then try again.');
        const v = C.validateAction(body);
        if (!v.ok) return err(400, v.error);
        if (room.owners.has(v.action.id)) return out(200, { ok: true, duplicate: true });
        room.owners.set(v.action.id, me.id);
        while (room.owners.size > 400) room.owners.delete(room.owners.keys().next().value);
        const it = hostPush(room, 'action', { ...v.action, from: { id: me.id, name: me.name }, at: now }, now);
        return out(200, { ok: true, seq: it.seq });
      }

      if (b === 'upload' && c === undefined && method === 'POST') {
        if (!C.rateOk(me.rate.uploads, now, C.RATE.uploadsPerHour, 3600 * 1000)) return err(429, 'Too many uploads. Try again later.');
        const v = C.validateUploadStart(body);
        if (!v.ok) return err(v.status, v.error);
        dropUploads(room, me.id);
        const total = [...room.uploads.values()].reduce((n, u) => n + u.size, 0);
        let all = 0;
        for (const rm of rooms.values()) for (const u of rm.uploads.values()) all += u.size;
        if (!C.uploadRoomFor(v.size, total, all)) return err(503, 'The server is busy with other uploads. Try again in a minute.');
        const id = hex(12);
        room.uploads.set(id, { id, cohostId: me.id, name: v.name, size: v.size, mime: v.type, chunks: new Map(), ready: false, at: now, readyAt: 0, buf: null });
        return out(200, { uploadId: id, chunkBytes: C.CHUNK_BYTES, chunks: v.chunks });
      }
      if (b === 'upload' && c && method === 'POST' && rest.length === 2) {
        const u = room.uploads.get(c);
        if (!u || u.cohostId !== me.id) return err(404, 'not found');
        if (rest[1] === 'chunk') {
          if (u.ready) return err(409, 'already finished');
          if (!C.rateOk(me.rate.chunks, now, C.RATE.chunksPerMinute)) return err(429, 'Slow down a little, then try again.');
          const n = /^\d+$/.test(String(query.n)) ? parseInt(query.n, 10) : -1;
          const count = Math.ceil(u.size / C.CHUNK_BYTES);
          if (n < 0 || n >= count) return err(400, 'bad chunk number');
          if (!raw) return err(413, 'chunk too large');
          if (raw.length !== C.chunkLength(u.size, n)) return err(400, 'bad chunk length');
          u.chunks.set(n, raw);
          return out(200, { received: u.chunks.size });
        }
        if (rest[1] === 'finish') {
          const count = Math.ceil(u.size / C.CHUNK_BYTES);
          if (u.ready) return out(200, { ok: true, actionId: 'up-' + u.id });
          for (let i = 0; i < count; i++) if (!u.chunks.has(i)) return err(409, 'missing chunk ' + i);
          const buf = Buffer.concat([...Array(count).keys()].map((i) => u.chunks.get(i)));
          const real = C.sniff(buf);
          if (!real || !C.sameFamily(u.mime, real)) { room.uploads.delete(u.id); return err(415, 'That file is not what it says it is. Use an image or a PDF.'); }
          u.buf = buf; u.mime = real; u.chunks = new Map(); u.ready = true; u.readyAt = now;
          const actionId = 'up-' + u.id;
          room.owners.set(actionId, me.id);
          hostPush(room, 'action', { id: actionId, rev: 0, type: 'addSlide', uploadId: u.id, name: u.name, size: u.size, mime: real, from: { id: me.id, name: me.name }, at: now }, now);
          return out(200, { ok: true, actionId });
        }
      }
    }
    return err(404, 'not found');
  }

  // Server-Sent Events. Host: 2 per room (newer drops oldest). Co-host: 2 each, 8 per IP, 400 in all. false = refused.
  function subscribe(res, stream, { ip = 'unknown', now = Date.now() } = {}) {
    const room = stream.room;
    const beat = setIv(() => { try { res.write(': keep-alive\n\n'); } catch (_) { /* gone */ } }, sseHeartbeatMs);
    if (beat.unref) beat.unref();
    if (stream.kind === 'host') {
      const same = [...room.hostStreams];
      while (same.length >= C.MAX_HOST_STREAMS) { const o = same.shift(); o.drop(); try { o.res.end(); } catch (_) { /* gone */ } }
      const entry = { res, drop: null };
      entry.drop = () => { clearInterval(beat); room.hostStreams.delete(entry); };
      room.hostStreams.add(entry);
      res.on('close', entry.drop);
      for (const it of S.signalsAfter(room.box, 'host', stream.after, now)) res.write(hostFrame(it));
      return true;
    }
    if (streamTotal >= C.MAX_STREAMS_TOTAL || (perIp.get(ip) || 0) >= C.MAX_STREAMS_PER_IP) { clearInterval(beat); return false; }
    const mine = [...room.streams].filter((e) => e.cohost.id === stream.cohost.id);
    while (mine.length >= C.MAX_STREAMS_PER_COHOST) { const o = mine.shift(); o.drop(); try { o.res.end(); } catch (_) { /* gone */ } }
    const entry = { res, cohost: stream.cohost, ip, drop: null };
    entry.drop = () => {
      clearInterval(beat);
      if (!room.streams.delete(entry)) return;
      streamTotal--; const n = (perIp.get(ip) || 1) - 1; if (n > 0) perIp.set(ip, n); else perIp.delete(ip);
      if (rooms.get(room.code) === room) announce(room, Date.now());
    };
    room.streams.add(entry); streamTotal++; perIp.set(ip, (perIp.get(ip) || 0) + 1);
    res.on('close', entry.drop);
    // What this side has not seen yet: the latest state and preview, the list, and the acks after Last-Event-ID.
    if (room.state) res.write(C.frame('state', room.state));
    if (room.preview) res.write(C.frame('preview', { n: room.preview.n }));
    for (const x of room.acks) if (x.to === stream.cohost.id && x.seq > stream.after) res.write(C.frame('ack', { seq: x.seq, id: x.id, ok: x.ok, error: x.error, message: x.message }, x.seq));
    announce(room, now);
    return true;
  }

  const timer = setIv(() => sweep(Date.now()), 15000);
  if (timer.unref) timer.unref();
  return { handle, subscribe, sweep, closeRoom, rotate, stats: () => ({ rooms: rooms.size, streams: streamTotal }) };
}

module.exports = { makeCohost, limitsFor };
