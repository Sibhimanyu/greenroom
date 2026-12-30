'use strict';
// Pictures and videos in the chat of a Greenroom Rooms room, between the Host (the Mac), Moderators and Operators
// (plans/rooms/briefs/day-28-chat-media.md, "H"). Bytes go in chunks to the live files store (live-files.js), one small
// note per file to the live cache, so any instance can serve any of it. Never a Data Store row.
//
//   POST /api/cohost/<code>/file            {cid, to, name, size, type, w?, h?, s?, quote?: {name, text}, presenter?} -> {fileId, chunkBytes, chunks}
//        to: "all" | "host" | a crew id; with `presenter` (a presenter's team chat) the Host may give a list of crew ids
//   POST /api/cohost/<code>/file/<id>/chunk?n=   raw bytes
//   POST /api/cohost/<code>/file/<id>/finish     {text?} -> {ok, record?}
//   GET  /api/cohost/<code>/file/<id>            the bytes, to the people of that conversation only
//   GET  /api/cohost/<code>/file/<id>/state      the sender: {state: uploading | waiting | delivered | lost | gone}
//   POST /api/cohost/<code>/file/<id>/got        a receiver has it
//   POST /api/cohost/<code>/file/<id>/delete     the sender or the Host takes it back
//
// A PRIVATE file (anything but "all") only passes through: it goes as soon as every receiver says `got`, and after two
// minutes without that; what is left of it then is {state, from}, with no name. An Everyone file stays while the room is
// open (cohost.js deletes the room's folder), 24 hours at most.
const C = require('./cohost-rules');
const { keys: LK } = require('./live-files');

const PRIVATE_MS = 2 * 60 * 1000;
const EVERYONE_MS = 24 * 3600 * 1000;
const PICTURE_BYTES = 20 * 1024 * 1024;
const VIDEO_BYTES = 50 * 1024 * 1024;
const ROOM_BYTES = 300 * 1024 * 1024;
const PER_MINUTE = 20;
const TOUCH_MS = 20000;   // how often an upload under way says it is still going

const FULL = 'There is no room for more files right now.';
const CANNOT = 'They can\u2019t receive files here.';

// What a file answers, when it was sent as a reply. It is kept with the file\u2019s note and goes with it, never in a record.
function quoteOf(q) {
  if (!q || typeof q !== 'object') return null;
  const line = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, max) : '');
  const out = { name: line(q.name, 80), text: line(q.text, 200) };
  return out.name && out.text ? out : null;
}

// What the bytes really are: {kind, type} or null. Never SVG, never HTML, never the name's word for it.
function sniffMedia(b) {
  if (!Buffer.isBuffer(b) || b.length < 12) return null;
  const at = (from, to) => b.slice(from, to).toString('latin1');
  const picture = (type) => ({ kind: 'picture', type });
  const video = (type) => ({ kind: 'video', type });
  if (C.isJpeg(b)) return picture('image/jpeg');
  if (b.slice(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return picture('image/png');
  if (/^GIF8[79]a$/.test(at(0, 6))) return picture('image/gif');
  if (at(0, 4) === 'RIFF' && at(8, 12) === 'WEBP') return picture('image/webp');
  if (at(4, 8) === 'ftyp') {
    const brand = at(8, 12);
    if (brand === 'qt  ') return video('video/quicktime');
    return /^(isom|iso[2-9]|mp4[12]|avc1|M4V |MSNV|dash)$/.test(brand) ? video('video/mp4') : null;
  }
  if (b.slice(0, 4).equals(Buffer.from([0x1a, 0x45, 0xdf, 0xa3])) && at(0, 64).includes('webm')) return video('video/webm');
  return null;
}
const TYPES = { 'image/jpeg': 'picture', 'image/png': 'picture', 'image/gif': 'picture', 'image/webp': 'picture', 'video/mp4': 'video', 'video/quicktime': 'video', 'video/webm': 'video' };

const num = (v, max) => (typeof v === 'number' && Number.isFinite(v) && v > 0 && v <= max ? v : null);

// deps: bytes (live files), cache (live cache), clock, hex(n), canReceive(room, id) -> bool, everyCrew(room) -> [crew ids],
// write(room, store, actor, body, file, now) -> the answer of the record's write.
function makeChatFiles({ bytes, cache, clock, hex, canReceive, everyCrew, write }) {
  const out = (status, body) => ({ status, body });
  const err = (status, error) => out(status, { error });
  const sk = (room) => room.key || ('t' + room.storeCode);
  const metaKey = (room, id) => 'fm:' + sk(room) + ':' + id;
  const indexKey = (room) => 'fx:' + sk(room);
  const keep = (m) => ({ ttlHours: m && m.all ? 25 : 1 });

  // One change at a time to a room's notes in this process (the cache has no transactions).
  const tails = new Map();
  function locked(room, fn) {
    const key = sk(room);
    const run = (tails.get(key) || Promise.resolve()).then(fn, fn);
    const tail = run.catch(() => {});
    tails.set(key, tail);
    tail.then(() => { if (tails.get(key) === tail) tails.delete(key); });
    return run;
  }

  // The room's files: {id: {size, at, all, gone?}}. What is counted against the room and what the sweep looks at.
  const index = async (room) => (await cache.get(indexKey(room))) || {};
  const indexed = (room, id, e) => cache.mergeMap(indexKey(room), id, e, { ttlHours: 25, maxAgeMs: EVERYONE_MS });

  const isOver = (m, now) => (m.all ? now - m.at >= EVERYONE_MS : now - m.touched >= PRIVATE_MS);

  // The bytes and the note go; `state` is all that is left, for the sender to read.
  async function drop(room, id, m, state) {
    await bytes.delPrefix(LK.fileDir(sk(room), id));
    await cache.put(metaKey(room, id), { state, from: m.from }, { ttlHours: 1 });
    await indexed(room, id, { gone: true, size: 0, at: clock() });
  }
  async function read(room, id, now) {
    const m = await cache.get(metaKey(room, id));
    if (!m || m.state || !isOver(m, now)) return m;
    await drop(room, id, m, m.got.length ? 'delivered' : 'lost');
    return cache.get(metaKey(room, id));
  }

  const hostTakes = (room) => !!(room.state && room.state.state && room.state.state.files === true);

  // Who it is for, from the seat: {all} | {receivers, to} | {refused}.
  async function meant(room, actor, body) {
    const isHost = actor.id === 'host';
    const presenter = typeof body.presenter === 'string' && /^[A-Za-z0-9_.:-]{1,80}$/.test(body.presenter) ? body.presenter : '';
    // The Mac takes a file from a helper (to pass it on), so it has to be one that can.
    if (!isHost && (presenter || body.to === 'all' || body.to === 'host') && !hostTakes(room)) return { refused: err(409, CANNOT) };
    const able = async (ids) => (await Promise.all(ids.map(async (x) => ((await canReceive(room, x)) ? x : null)))).filter(Boolean);
    if (presenter) {
      const list = isHost ? (Array.isArray(body.to) ? body.to : [body.to]) : everyCrew(room).filter((x) => x !== actor.id);
      const receivers = await able(list.filter((x) => typeof x === 'string'));
      if (!isHost) receivers.unshift('host');
      return receivers.length ? { receivers, to: isHost ? '' : 'host', presenter } : { refused: err(409, CANNOT) };
    }
    if (body.to === 'all') return { all: true, receivers: [], to: 'all' };
    if (body.to === 'host') return isHost ? { refused: err(400, 'You cannot message yourself.') } : { receivers: ['host'], to: 'host' };
    if (typeof body.to !== 'string' || body.to === actor.id) return { refused: err(400, 'bad recipient') };
    return (await canReceive(room, body.to)) ? { receivers: [body.to], to: body.to } : { refused: err(409, CANNOT) };
  }

  async function start(room, actor, rate, body, now) {
    const b = body && typeof body === 'object' ? body : {};
    const cid = typeof b.cid === 'string' && C.ID_RE.test(b.cid) ? b.cid : '';
    if (!cid) return err(400, 'bad cid');
    const type = typeof b.type === 'string' ? b.type.toLowerCase() : '';
    const kind = TYPES[type];
    if (!kind) return err(415, 'Send a picture (JPEG, PNG, GIF or WebP) or a video (MP4, MOV or WebM).');
    const size = b.size;
    if (!Number.isInteger(size) || size < 1) return err(400, 'bad size');
    if (size > (kind === 'picture' ? PICTURE_BYTES : VIDEO_BYTES)) return err(413, kind === 'picture' ? 'A picture is at most 20 MB.' : 'A video is at most 50 MB.');
    const who = await meant(room, actor, b);
    if (who.refused) return who.refused;
    if (!C.rateOk(rate, now, PER_MINUTE)) return err(429, 'Slow down a little, then try again.');
    const name = C.cleanName(typeof b.name === 'string' ? b.name.replace(/[\\/]/g, '_') : '') || kind;
    const id = hex(16);
    return locked(room, async () => {
      const used = Object.values(await index(room)).reduce((n, e) => n + (e.gone ? 0 : e.size || 0), 0);
      if (used + size > ROOM_BYTES) return err(413, FULL);
      const m = {
        cid, from: actor.id, all: !!who.all, to: who.to, receivers: who.receivers, got: [], ...(who.presenter ? { presenter: who.presenter } : {}),
        name, size, type, kind, w: num(b.w, 20000), h: num(b.h, 20000), s: num(b.s, 86400), ...(quoteOf(b.quote) ? { quote: quoteOf(b.quote) } : {}), ready: false, at: now, touched: now,
      };
      await cache.put(metaKey(room, id), m, keep(m));
      await indexed(room, id, { size, at: now, all: m.all });
      return out(200, { fileId: id, chunkBytes: C.CHUNK_BYTES, chunks: Math.ceil(size / C.CHUNK_BYTES) });
    });
  }

  async function chunk(room, id, m, query, raw, now) {
    if (m.ready) return err(409, 'already finished');
    const n = /^\d+$/.test(String(query.n)) ? parseInt(query.n, 10) : -1;
    if (n < 0 || n >= Math.ceil(m.size / C.CHUNK_BYTES)) return err(400, 'bad chunk number');
    if (!raw) return err(413, 'chunk too large');
    if (raw.length !== C.chunkLength(m.size, n)) return err(400, 'bad chunk length');
    await bytes.put(LK.fileChunk(sk(room), id, n), raw);
    if (now - m.touched >= TOUCH_MS) await cache.put(metaKey(room, id), { ...m, touched: now }, keep(m));
    // Cancelled while this piece was on its way: the piece does not stay.
    const after = await cache.get(metaKey(room, id));
    if (!after || after.state) { await bytes.delPrefix(LK.fileDir(sk(room), id)); return err(404, 'gone'); }
    return out(200, { received: n + 1 });
  }

  async function finish(room, id, m, actor, store, body, now) {
    let done = m;
    if (!m.ready) {
      const count = Math.ceil(m.size / C.CHUNK_BYTES);
      for (let i = 0; i < count; i += 10) {
        const heads = await Promise.all(Array.from({ length: Math.min(10, count - i) }, (_, j) => bytes.head(LK.fileChunk(sk(room), id, i + j))));
        const gap = heads.indexOf(false);
        if (gap >= 0) return err(409, 'missing chunk ' + (i + gap));
      }
      const real = sniffMedia(await bytes.get(LK.fileChunk(sk(room), id, 0)));
      if (!real || real.kind !== m.kind) {
        await drop(room, id, m, 'removed');
        return err(415, 'That file is not what it says it is. Send a picture or a video.');
      }
      done = { ...m, type: real.type, ready: true, touched: now };
      await cache.put(metaKey(room, id), done, keep(done));
    }
    // The Host's own Everyone and team files are said by the Mac; the rest is a line in the records (with no name).
    if (actor.id === 'host' && (done.all || done.presenter)) return out(200, { ok: true });
    const file = { id, kind: done.kind, ...(done.presenter ? { presenter: done.presenter } : {}) };
    const r = await write(room, store, actor, { cid: done.cid, to: done.to, text: (body && body.text) || '', inZoom: !!(body && body.inZoom === true) }, file, now);
    return r.status < 300 ? out(200, { ok: true, record: r.body.record }) : r;
  }

  function download(room, id, m) {
    const count = Math.ceil(m.size / C.CHUNK_BYTES), dir = sk(room);
    const chunks = (async function* () {
      for (let i = 0; i < count; i++) {
        const part = await bytes.get(LK.fileChunk(dir, id, i));
        if (!part) throw new Error('chunk ' + i + ' missing');
        yield part;
      }
    })();
    const headers = {
      'X-Content-Type-Options': 'nosniff', 'Content-Disposition': "attachment; filename*=UTF-8''" + encodeURIComponent(m.name).replace(/['()*]/g, (c) => '%' + c.charCodeAt(0).toString(16)),
      'X-File-Name': encodeURIComponent(m.name), 'X-File-Shape': [m.w || '', m.h || '', m.s || ''].join(','),
    };
    if (m.quote) headers['X-File-Quote'] = encodeURIComponent(JSON.stringify(m.quote));
    return { status: 200, pipe: { chunks, length: m.size }, contentType: m.type, headers };
  }

  // One call: rest is the path after /file. `actor` is the seat: the Host or a crew member.
  async function handle({ room, actor, rate, method, rest, query, body, raw, store, now }) {
    const [id, verb] = rest;
    try {
      if (!id) return method === 'POST' ? await start(room, actor, rate, body, now) : err(404, 'not found');
      if (rest.length > 2 || !/^[0-9a-f]{32}$/.test(id)) return err(404, 'not found');
      const m = await read(room, id, now);
      const sender = !!m && m.from === actor.id, host = actor.id === 'host';
      if (method === 'GET' && !verb) {
        if (!m || m.state || !m.ready || !(m.all || m.receivers.includes(actor.id))) return err(404, 'gone');
        return download(room, id, m);
      }
      if (method === 'GET' && verb === 'state') {
        if (!m) return out(200, { state: 'gone' });
        if (!sender && !host) return err(404, 'not found');
        return out(200, { state: m.state || (m.ready ? 'waiting' : 'uploading') });
      }
      if (method !== 'POST') return err(404, 'not found');
      if (verb === 'got') {
        return await locked(room, async () => {
          const cur = await read(room, id, now);
          if (!cur || cur.state || cur.all || !cur.receivers.includes(actor.id)) return out(200, { ok: true });
          const got = cur.got.includes(actor.id) ? cur.got : cur.got.concat(actor.id);
          if (cur.receivers.every((x) => got.includes(x))) await drop(room, id, cur, 'delivered');
          else await cache.put(metaKey(room, id), { ...cur, got }, keep(cur));
          return out(200, { ok: true });
        });
      }
      if (!m || m.state) return verb === 'delete' ? out(200, { ok: true }) : err(404, 'gone');
      if (verb === 'delete') {
        if (!sender && !host) return err(404, 'not found');
        await drop(room, id, m, 'removed');
        return out(200, { ok: true });
      }
      if (!sender) return err(404, 'not found');
      if (verb === 'chunk') return await chunk(room, id, m, query, raw, now);
      if (verb === 'finish') return await finish(room, id, m, actor, store, body, now);
      return err(404, 'not found');
    } catch (e) {
      console.error('chat file', e && e.message ? e.message : String(e));
      return err(503, 'Try again in a moment.');
    }
  }

  // Deletes what is past its time, whether or not anybody asks for it again.
  async function sweep(room, now) {
    for (const [id, e] of Object.entries(await index(room))) if (!e.gone) await read(room, id, now);
  }
  // The room is over: every note with a name goes too (the bytes go with the room's folder).
  async function endRoom(room) {
    for (const id of Object.keys(await index(room))) await cache.del(metaKey(room, id));
    await cache.del(indexKey(room));
  }

  return { handle, sweep, endRoom };
}

module.exports = { makeChatFiles, sniffMedia, PRIVATE_MS, EVERYONE_MS, PICTURE_BYTES, VIDEO_BYTES, ROOM_BYTES, PER_MINUTE };
