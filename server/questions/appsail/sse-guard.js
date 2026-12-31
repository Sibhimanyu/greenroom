'use strict';
// SSE back-pressure (resilient-cloud-design §6): a client that does not read lets its socket buffer grow in this process's memory.
// Over 256 KB queued, the stream is dropped; the client reconnects and catches up by its cursor (or polls).
const MAX_BUFFERED = 256 * 1024;

const isSlow = (res) => !!res && typeof res.writableLength === 'number' && res.writableLength > MAX_BUFFERED;

// Writes a frame unless the stream is a slow reader. Returns false when the stream was dropped (or the write failed).
function guardedWrite(res, frame) {
  if (isSlow(res)) { try { res.destroy ? res.destroy() : res.end(); } catch (_) { /* gone */ } return false; }
  try { res.write(frame); return true; } catch (_) { return false; }
}

// Wraps res.write in place, so every stream written through it is guarded (used for the streams of modules that call res.write directly).
function guardResponse(res) {
  if (res.__guarded) return res;
  const w = res.write.bind(res);
  res.write = (...a) => { if (isSlow(res)) { try { res.destroy(); } catch (_) { /* gone */ } return false; } return w(...a); };
  res.__guarded = true;
  return res;
}

module.exports = { MAX_BUFFERED, isSlow, guardedWrite, guardResponse };
