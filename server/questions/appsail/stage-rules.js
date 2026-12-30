'use strict';
// Pure decisions for the Stage presenter path (docs/specs/stage-webrtc.md): signal validation, the
// mailbox, and who may do what. No I/O, no clock, no randomness unless passed in.

// `knock` and `knock-gone` are made by the server only (S12.13): a client may not send them.
const SIGNAL_TYPES = ['offer', 'answer', 'ice', 'bye', 'joined', 'knock', 'knock-gone'];
const CLIENT_SIGNAL_TYPES = ['offer', 'answer', 'ice', 'bye', 'joined'];
const MAX_PENDING_KNOCKS = 5;
const KNOCK_TTL_MS = 2 * 60 * 1000;     // a knock the host does not answer in 2 minutes expires
const HANDOFF_TTL_MS = 10 * 60 * 1000;   // a presenter's "carry on in another browser" link works this long, once
const KNOCK_KEEP_MS = 10 * 60 * 1000;   // answered or expired knocks stay readable this long
const MAX_LABEL = 40;
const MAX_PRESENTERS = 4;                     // presenter slots per room: slot 1 is role `presenter`, slots 2..4 are `presenter2`..`presenter4`
// Role of presenter slot n (1..4), or null. Slot 1 keeps the plain name so old pages and old Macs keep working.
function presenterRole(n) { return Number.isInteger(n) && n >= 1 && n <= MAX_PRESENTERS ? (n === 1 ? 'presenter' : 'presenter' + n) : null; }
const PRESENTER_ROLES = Array.from({ length: MAX_PRESENTERS }, (_, i) => presenterRole(i + 1));
function isPresenterRole(role) { return PRESENTER_ROLES.includes(role); }
function slotNumber(role) { const i = PRESENTER_ROLES.indexOf(role); return i < 0 ? null : i + 1; }
const ROLES = ['host', ...PRESENTER_ROLES, 'hop'];   // `hop`: the one device that shows the audience screen's picture (docs/specs/stage-hop.md)
const KINDS = ['presenter', 'hop'];           // what a knock is for
const KICK_REASONS = ['removed', 'ended', 'room-screen'];    // the host's own reasons for ending a device (`ended`: the audience screen is back on the Mac; `room-screen`: this slot became the audience screen)
const MAX_SIGNAL_BYTES = 32 * 1024;   // an offer with video is ~6 KB; this is generous
const MAILBOX_CAP = 200;              // signals kept per direction
const MAILBOX_BYTES = 512 * 1024;     // all signals kept for one session
const MAILBOX_TTL_MS = 5 * 60 * 1000; // signals are short-lived
const MAX_SESSIONS = 2000;
const STREAMS_PER_ROLE = 2;           // per session; a newer one drops the oldest
const MAX_STREAMS_TOTAL = 1000;
const MAX_STREAMS_PER_IP = 8;

// Who a role talks to: a presenter or a hop device talks to the host only; the host may talk to either.
function canSend(from, to) { return from === 'host' ? (to !== 'host' && isRole(to)) : to === 'host' && isRole(from); }
function isRole(r) { return ROLES.includes(r); }
function cleanKind(k) { return KINDS.includes(k) ? k : 'presenter'; }
// Who a signal to the host came from. Items made before `from` existed (and every presenter's) have none: they are the presenter's.
const fromOf = (item) => item.from || 'presenter';

// Body of POST .../signal sent by `from`. The only legal destination is the other side.
function validateSignal(body, from) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'bad request' };
  if (!isRole(body.to) || !canSend(from, body.to)) return { ok: false, error: 'bad destination' };
  if (!CLIENT_SIGNAL_TYPES.includes(body.type)) return { ok: false, error: 'bad type' };
  let data = body.data === undefined ? {} : body.data;
  if (data === null || typeof data !== 'object' || Array.isArray(data)) return { ok: false, error: 'bad data' };
  if (Buffer.byteLength(JSON.stringify(data)) > MAX_SIGNAL_BYTES) return { ok: false, error: 'too large' };
  return { ok: true, to: body.to, type: body.type, data };
}

// A mailbox is { seq, items: [{seq, to, type, data, at}] } shared by both directions; each item is
// addressed. Appends, then drops expired items and keeps at most MAILBOX_CAP per destination.
function pushSignal(box, { to, type, data, from }, now) {
  const item = { seq: ++box.seq, to, type, data, at: now, ...(from && from !== 'presenter' ? { from } : {}), size: Buffer.byteLength(JSON.stringify(data)) + 64 };
  box.items.push(item);
  pruneMailbox(box, now);
  return item;
}
function pruneMailbox(box, now) {
  box.items = box.items.filter((i) => now - i.at < MAILBOX_TTL_MS);
  let total = box.items.reduce((n, i) => n + i.size, 0);
  while (total > MAILBOX_BYTES && box.items.length > 1) total -= box.items.shift().size;
  for (const role of ROLES) {
    const mine = box.items.filter((i) => i.to === role);
    if (mine.length > MAILBOX_CAP) {
      const drop = new Set(mine.slice(0, mine.length - MAILBOX_CAP));
      box.items = box.items.filter((i) => !drop.has(i));
    }
  }
}
function signalsAfter(box, role, after, now) {
  const a = Number.isFinite(after) && after > 0 ? after : 0;
  return box.items.filter((i) => i.to === role && i.seq > a && now - i.at < MAILBOX_TTL_MS);
}
function parseAfter(query, headers) {
  const raw = (query && query.after) != null ? query.after : headers && headers['last-event-id'];
  const n = parseInt(raw, 10);
  return Number.isFinite(n) && n > 0 ? n : 0;
}
// What the host sees on a knock: the cleaned name (at most 40 characters) or, without one, "Chrome on Windows".
function cleanName(name) {
  if (typeof name !== 'string') return '';
  return name.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, MAX_LABEL).trim();
}
function describeAgent(ua) {
  const s = typeof ua === 'string' ? ua : '';
  const browser = /Edg(e|A|iOS)?\//.test(s) ? 'Edge'
    : /OPR\/|Opera/.test(s) ? 'Opera'
    : /Firefox\/|FxiOS\//.test(s) ? 'Firefox'
    : /Chrome\/|CriOS\//.test(s) ? 'Chrome'
    : /Safari\//.test(s) ? 'Safari' : '';
  const os = /iPhone/.test(s) ? 'iPhone'
    : /iPad/.test(s) ? 'iPad'
    : /Android/.test(s) ? 'Android'
    : /CrOS/.test(s) ? 'ChromeOS'
    : /Windows/.test(s) ? 'Windows'
    : /Macintosh|Mac OS X/.test(s) ? 'Mac'
    : /Linux|X11/.test(s) ? 'Linux' : '';
  if (browser && os) return `${browser} on ${os}`;
  return browser || os || 'A browser';
}
// The browser label the presenter page sends with a knock ("Chrome 131 on macOS"): plain text, one line, at most 40 characters, no markup.
function cleanBrowser(b) {
  if (typeof b !== 'string') return '';
  return b.replace(/[\u0000-\u001f\u007f\u2028\u2029<>]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, MAX_LABEL).trim();
}
// The Room screen mode the Mac says (docs/specs/stage-webrtc.md S29): 'share' | 'room'; anything else is null (unknown).
const cleanMode = (m) => (m === 'share' || m === 'room' ? m : null);
function knockLabel(name, ua) { return cleanName(name) || describeAgent(ua); }

const newMailbox = () => ({ seq: 0, items: [] });

// One SSE frame for a signal.
function sseFrame(item) {
  const o = { seq: item.seq, to: item.to, type: item.type, data: item.data };
  if (item.from) o.from = item.from;
  return `id: ${item.seq}\nevent: signal\ndata: ${JSON.stringify(o)}\n\n`;
}

module.exports = {
  HANDOFF_TTL_MS,
  SIGNAL_TYPES, CLIENT_SIGNAL_TYPES, MAX_PENDING_KNOCKS, KNOCK_TTL_MS, KNOCK_KEEP_MS, MAX_LABEL, cleanName, describeAgent, cleanBrowser, cleanMode, knockLabel, ROLES, MAX_SIGNAL_BYTES, MAILBOX_CAP, MAILBOX_BYTES, MAILBOX_TTL_MS, MAX_SESSIONS, STREAMS_PER_ROLE, MAX_STREAMS_TOTAL, MAX_STREAMS_PER_IP,
  KINDS, KICK_REASONS, MAX_PRESENTERS, PRESENTER_ROLES, presenterRole, isPresenterRole, slotNumber, canSend, cleanKind, fromOf, isRole, validateSignal, newMailbox, pushSignal, pruneMailbox, signalsAfter, parseAfter, sseFrame,
};
