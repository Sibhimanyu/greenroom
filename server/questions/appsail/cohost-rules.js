'use strict';
// Pure decisions for the co-host path (docs/specs/stage-cohost.md C7): limits, action validation, file sniffing,
// SSE frames. No I/O, no clock, no randomness.

const MAX_COHOSTS = 3;                 // admitted at once
const MAX_PENDING_KNOCKS = 5;
const KNOCK_TTL_MS = 2 * 60 * 1000;
const KNOCK_KEEP_MS = 10 * 60 * 1000;
const MAX_NAME = 40;
const ID_RE = /^[A-Za-z0-9_.:-]{1,64}$/;

const MAX_STATE_JSON = 64 * 1024;      // a full snapshot
const MAX_PREVIEW_BYTES = 150 * 1024;
const MAX_THUMB_BYTES = 20 * 1024;
const MAX_THUMBS = 48;
const THUMB_KEY_RE = /^[A-Za-z0-9_-]{1,64}$/;
const CHUNK_BYTES = 256 * 1024;        // upload chunk; every chunk but the last is exactly this long
const MAX_UPLOAD_BYTES = 25 * 1024 * 1024;
const MAX_UPLOAD_TOTAL = 80 * 1024 * 1024;   // memory guard across a room
const MAX_UPLOAD_ALL_ROOMS = 160 * 1024 * 1024;   // and across every room together (AppSail has 512 MB)
const UPLOAD_OPEN_TTL_MS = 10 * 60 * 1000;
const UPLOAD_READY_TTL_MS = 10 * 60 * 1000;
const MAX_NOTE = 2000;
const MAX_REPLY = 500;      // rules.js
const MAX_QUESTION = 280;   // the audience limit (rules.js)

const RATE = {
  actionsPerMinute: 120, chunksPerMinute: 400, pollsPerMinute: 120, uploadsPerHour: 12,
  previewMinGapMs: 250, levelsMinGapMs: 250, stateMinGapMs: 50,
};
const MAX_STREAMS_PER_COHOST = 2;
const MAX_HOST_STREAMS = 2;
const MAX_STREAMS_TOTAL = 400;
const MAX_STREAMS_PER_IP = 8;
const MAX_ROOMS = 2000;
const ACK_KEEP = 50;
const ACTION_STALE_MS = 30 * 1000;     // the Mac refuses actions older than this (spec C7)

// One entry per action type a co-host may send. Each validates the arguments and returns the cleaned ones or null.
const str = (v, max = 64) => (typeof v === 'string' && v.length >= 1 && v.length <= max ? v : null);
const idv = (v) => (typeof v === 'string' && ID_RE.test(v) ? v : null);
const bool = (v) => (typeof v === 'boolean' ? v : null);
const none = () => ({});
const ACTIONS = {
  record: none, togglePause: none, stopRecording: none, keepRecording: none, end: none,
  pickLayout: (a) => { const preset = idv(a.preset); return preset ? { preset } : null; },
  toggleCamera: (a) => { const cameraId = str(a.cameraId, 200); return cameraId ? { cameraId } : null; },
  usePresentation: none, stopPresenting: none, removePresenter: none,
  goToSlide: (a) => (Number.isInteger(a.to) && a.to >= 0 && a.to <= 100000 ? { to: a.to } : null),
  setJoinCard: (a) => { const on = bool(a.on); return on === null ? null : { on }; },
  clearQuestion: none,
  question: (a) => { const questionId = idv(a.questionId); return questionId && ['show', 'hide', 'answered', 'remove', 'reopen', 'restore'].includes(a.action) ? { action: a.action, questionId } : null; },
  startFresh: none,
  setEveryoneSees: (a) => { const on = bool(a.on); return on === null ? null : { on }; },
  replyQuestion: (a) => {
    const questionId = idv(a.questionId);
    if (!questionId || typeof a.text !== 'string') return null;
    const text = a.text.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
    return text.length <= MAX_REPLY ? { questionId, text } : null;   // empty takes the reply back
  },
  editQuestion: (a) => {
    const questionId = idv(a.questionId);
    if (!questionId || typeof a.text !== 'string') return null;
    const text = a.text.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
    return text && text.length <= MAX_QUESTION ? { questionId, text } : null;
  },
  addQuestion: (a) => {
    if (typeof a.text !== 'string') return null;
    const text = a.text.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
    return text && text.length <= MAX_QUESTION ? { text } : null;
  },
  allowKnock: (a) => { const knockId = idv(a.knockId); return knockId ? { knockId } : null; },
  declineKnock: (a) => { const knockId = idv(a.knockId); return knockId ? { knockId } : null; },
  pickMic: (a) => (typeof a.micId === 'string' && a.micId.length <= 200 ? { micId: a.micId } : null),
  setMacSound: (a) => { const on = bool(a.on); return on === null ? null : { on }; },
  toggleProjector: none,
  clip: (a) => (a.minutes === 1 || a.minutes === 2 || a.minutes === 5 ? { minutes: a.minutes } : null),   // clipping: the last 1, 2 or 5 minutes, nothing else
  pickSlide: (a) => { const slideId = idv(a.slideId); return slideId ? { slideId } : null; },
  toggleSlideCamera: none,
  removeSlide: (a) => { const slideId = idv(a.slideId); return slideId ? { slideId } : null; },
  note: (a) => {
    if (typeof a.text !== 'string') return null;
    const text = a.text.replace(/\u0000/g, '').trim();
    return text && text.length <= MAX_NOTE ? { text } : null;
  },
};
const ACTION_TYPES = Object.keys(ACTIONS);
// Made by the server when an upload finishes; a co-host may not send it.
const SERVER_ACTIONS = ['addSlide'];

// Body of POST .../action: {id, rev, type, ...args}. Returns {ok, action:{id, rev, type, ...args}} or {ok:false, error}.
function validateAction(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'bad request' };
  const id = idv(body.id);
  if (!id) return { ok: false, error: 'bad id' };
  if (typeof body.type !== 'string' || !Object.prototype.hasOwnProperty.call(ACTIONS, body.type)) return { ok: false, error: 'unknown action' };
  const rev = Number.isInteger(body.rev) && body.rev >= 0 ? body.rev : 0;
  const args = {};
  for (const k of Object.keys(body)) if (!['id', 'rev', 'type'].includes(k)) args[k] = body[k];
  const clean = ACTIONS[body.type](args);
  if (clean === null) return { ok: false, error: 'bad arguments' };
  return { ok: true, action: { id, rev, type: body.type, ...clean } };
}

function cleanName(name) {
  if (typeof name !== 'string') return '';
  return name.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, MAX_NAME).trim();
}
function deviceKind(ua) { return /iPhone|Android.*Mobile|Mobile/.test(typeof ua === 'string' ? ua : '') ? 'phone' : 'desktop'; }
const label = (name, kind) => name + ' \u00B7 ' + kind;

// The state snapshot: {rev: integer >= 1, state: object}.
function validateState(body) {
  if (!body || typeof body !== 'object') return { ok: false, error: 'bad request' };
  if (!Number.isInteger(body.rev) || body.rev < 1) return { ok: false, error: 'bad rev' };
  if (!body.state || typeof body.state !== 'object' || Array.isArray(body.state)) return { ok: false, error: 'bad state' };
  return { ok: true, rev: body.rev, state: body.state };
}
function validateLevels(body) {
  const l = body && body.levels;
  if (!l || typeof l !== 'object' || Array.isArray(l)) return null;
  const out = {};
  for (const k of Object.keys(l).slice(0, 8)) {
    const v = l[k];
    if (typeof v !== 'number' || !Number.isFinite(v)) return null;
    out[k.slice(0, 32)] = Math.max(0, Math.min(1, v));
  }
  return out;
}

const isJpeg = (b) => Buffer.isBuffer(b) && b.length > 4 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff;

// Upload start: {name, size, type}. type is the mime the browser says; sniff() checks the bytes at the end.
const MIME_OK = ['image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/heic', 'image/heif', 'application/pdf'];
function validateUploadStart(body) {
  if (!body || typeof body !== 'object') return { ok: false, status: 400, error: 'bad request' };
  const size = body.size;
  if (!Number.isInteger(size) || size < 1) return { ok: false, status: 400, error: 'bad size' };
  if (size > MAX_UPLOAD_BYTES) return { ok: false, status: 413, error: 'That file is bigger than 25 MB.' };
  const type = typeof body.type === 'string' ? body.type.toLowerCase() : '';
  if (!MIME_OK.includes(type)) return { ok: false, status: 415, error: 'Use an image or a PDF.' };
  const name = cleanName(typeof body.name === 'string' ? body.name.replace(/[\\/]/g, '_') : '') || 'slide';
  return { ok: true, name, size, type, chunks: Math.ceil(size / CHUNK_BYTES) };
}
function chunkLength(size, n) { const full = Math.floor(size / CHUNK_BYTES); return n < full ? CHUNK_BYTES : size - full * CHUNK_BYTES; }
// What the bytes really are, or null.
function sniff(b) {
  if (!Buffer.isBuffer(b) || b.length < 12) return null;
  if (isJpeg(b)) return 'image/jpeg';
  if (b.slice(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (b.slice(0, 4).toString('latin1') === 'GIF8') return 'image/gif';
  if (b.slice(0, 4).toString('latin1') === 'RIFF' && b.slice(8, 12).toString('latin1') === 'WEBP') return 'image/webp';
  if (b.slice(4, 8).toString('latin1') === 'ftyp' && /^(heic|heix|hevc|mif1|msf1|heim|heis)/.test(b.slice(8, 12).toString('latin1'))) return 'image/heic';
  if (b.slice(0, 5).toString('latin1') === '%PDF-') return 'application/pdf';
  return null;
}
const sameFamily = (declared, real) => declared === real || (/^image\/hei[cf]$/.test(declared) && real === 'image/heic');

// A sliding window of ms timestamps; records and returns true when under the limit.
function rateOk(arr, now, limit, windowMs = 60 * 1000) {
  while (arr.length && now - arr[0] >= windowMs) arr.shift();
  if (arr.length >= limit) return false;
  arr.push(now);
  return true;
}

function frame(event, data, id) {
  return (id != null ? 'id: ' + id + '\n' : '') + 'event: ' + event + '\ndata: ' + JSON.stringify(data) + '\n\n';
}
function parseAfter(query, headers) {
  const raw = (query && query.after) != null ? query.after : headers && headers['last-event-id'];
  const n = parseInt(raw, 10);
  return Number.isFinite(n) && n > 0 ? n : 0;
}

// Room for a new upload of `size` bytes? `roomBytes` is what this room already holds, `allBytes` what every room holds.
function uploadRoomFor(size, roomBytes, allBytes) {
  return roomBytes + size <= MAX_UPLOAD_TOTAL && allBytes + size <= MAX_UPLOAD_ALL_ROOMS;
}

module.exports = {
  MAX_COHOSTS, MAX_PENDING_KNOCKS, KNOCK_TTL_MS, KNOCK_KEEP_MS, MAX_NAME, MAX_STATE_JSON, MAX_PREVIEW_BYTES, MAX_THUMB_BYTES, MAX_THUMBS,
  CHUNK_BYTES, MAX_UPLOAD_BYTES, MAX_UPLOAD_TOTAL, MAX_UPLOAD_ALL_ROOMS, uploadRoomFor, UPLOAD_OPEN_TTL_MS, UPLOAD_READY_TTL_MS, MAX_NOTE, RATE, MAX_STREAMS_PER_COHOST,
  MAX_HOST_STREAMS, MAX_STREAMS_TOTAL, MAX_STREAMS_PER_IP, MAX_ROOMS, ACK_KEEP, ACTION_STALE_MS, ACTION_TYPES, SERVER_ACTIONS,
  THUMB_KEY_RE, ID_RE, validateAction, cleanName, deviceKind, label, validateState, validateLevels, isJpeg,
  validateUploadStart, chunkLength, sniff, sameFamily, rateOk, frame, parseAfter,
};
