'use strict';
// Pure decisions for audience questions: no I/O, no clock, no randomness
// unless passed in. Everything here has node:test tests.

// Every code a person types is digits only (owner decision 2026-12-15): 6 digits, kept as a STRING (leading zeros count).
const CODE_LENGTH = 6;
// The room is the Mac's own and stays across Stage visits (S12.6): 90 days, extended on every open.
// A session lasts 12 hours past the last time the Mac was heard from (S9.15): End session, leaving Stage and quitting end it at
// once; a crash or a closed lid is covered by this. The Mac's list reads push it forward (core.js `touch`).
const SESSION_TTL_MS = 12 * 60 * 60 * 1000;
// An older app (no team code) keeps the lifetime it always had.
const LEGACY_TTL_MS = 90 * 24 * 60 * 60 * 1000;
const TOUCH_EVERY_MS = 30 * 60 * 1000;
const MAX_QUESTION = 280;
const MAX_NAME = 40;
const MAX_REPLY = 500;
const MAX_TITLE = 120;
const STATUSES = ['new', 'shown', 'answered', 'hidden'];
const LIMITS = { questionsPerMinute: 5, votesPerMinute: 60, windowMs: 60 * 1000 };

// randomBytes(n) -> iterable of n bytes. Rejection sampling keeps it unbiased (a byte under 250 -> byte % 10).
function makeCode(randomBytes) {
  let out = '';
  while (out.length < CODE_LENGTH) {
    for (const b of randomBytes(CODE_LENGTH * 2)) {
      if (b < 250 && out.length < CODE_LENGTH) out += String(b % 10);
    }
  }
  return out;
}

function isValidCode(c) {
  return typeof c === 'string' && new RegExp('^[0-9]{' + CODE_LENGTH + '}$').test(c);
}

// Typed codes: forgive spaces, dashes and dots ("483 920", "483-920"). Returns null when it cannot be a code, which
// includes every old letters-and-digits code (S9.x: those rooms are gone; the Mac makes a new one).
function normalizeCode(input) {
  if (typeof input !== 'string') return null;
  const c = input.trim().replace(/[\s.\-\u00A0]/g, '');
  return isValidCode(c) ? c : null;
}

// Control characters out, whitespace collapsed. HTML is NOT stripped: it is
// stored as plain text and the page renders with textContent only.
function cleanText(s) {
  return String(s).replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
}

function isValidDeviceId(id) {
  return typeof id === 'string' && /^[A-Za-z0-9_-]{8,64}$/.test(id);
}

function validateQuestion(body) {
  if (!body || typeof body !== 'object') return { ok: false, error: 'bad request' };
  if (typeof body.text !== 'string') return { ok: false, error: 'Write a question first.' };
  const text = cleanText(body.text);
  if (!text) return { ok: false, error: 'Write a question first.' };
  if (text.length > MAX_QUESTION) return { ok: false, error: `Keep it under ${MAX_QUESTION} characters.` };
  let name = '';
  if (body.name != null) {
    if (typeof body.name !== 'string') return { ok: false, error: 'bad name' };
    name = cleanText(body.name);
    if (name.length > MAX_NAME) return { ok: false, error: `Keep your name under ${MAX_NAME} characters.` };
  }
  if (!isValidDeviceId(body.deviceId)) return { ok: false, error: 'bad device id' };
  return { ok: true, text, name, deviceId: body.deviceId };
}

function cleanTitle(t) {
  if (typeof t !== 'string') return '';
  return cleanText(t).slice(0, MAX_TITLE);
}

// ids are Data Store ROWIDs: digits only. Anything else never reaches a query.
function isValidRowId(id) { return typeof id === 'string' && /^[0-9]{6,24}$/.test(id); }

// ISO string -> epoch ms, or null when absent or unparseable.
function parseSince(s) {
  if (s == null || s === '') return null;
  const t = Date.parse(s);
  return Number.isFinite(t) ? t : null;
}

function isExpired(session, now) { return !session || Number(session.expires_at) <= now; }

// S12.8: a question belongs to the current visit when it was asked at or after the last open. Rows without
// opened_ms behave as opened at 0.
function openedAt(session) { return Number(session && session.opened_ms) || 0; }
function inVisit(q, session) { return Number(q.created) >= openedAt(session); }

// recentCount = how many this device did inside the window.
function rateAllowed(kind, recentCount) {
  const limit = kind === 'vote' ? LIMITS.votesPerMinute : LIMITS.questionsPerMinute;
  return recentCount < limit;
}

function isValidStatus(s) { return STATUSES.includes(s); }
// The host can set any known status from any other (a mis-tap goes back).
function nextStatusAllowed(from, to) { return isValidStatus(from) && isValidStatus(to); }

// Audience order: answered sink, then most votes, then newest.
function publicOrder(a, b) {
  const rank = (q) => (q.status === 'answered' ? 1 : 0);
  return rank(a) - rank(b) || b.votes - a.votes || b.created - a.created;
}

// A private reply from the host or a co-host: control characters out, whitespace collapsed. Empty text takes the reply back.
function cleanReply(body) {
  if (!body || typeof body !== 'object' || typeof body.text !== 'string') return { ok: false, error: 'bad request' };
  const text = cleanText(body.text);
  if (text.length > MAX_REPLY) return { ok: false, error: `Keep it under ${MAX_REPLY} characters.` };
  return { ok: true, text };
}

// The host's or a co-host's rewording of a question: cleaned like a new question; empty is refused.
function cleanEdit(body) {
  if (!body || typeof body !== 'object' || typeof body.text !== 'string') return { ok: false, error: 'bad request' };
  const text = cleanText(body.text);
  if (!text) return { ok: false, error: 'A question cannot be empty.' };
  if (text.length > MAX_QUESTION) return { ok: false, error: `Keep it under ${MAX_QUESTION} characters.` };
  return { ok: true, text };
}

// What one audience device may see (S9.11). Everyone-sees ON: every question, and only the asker's own carry their reply.
// OFF (the default): only the device's own questions. `deviceId` never leaves the server. Hidden ones are already filtered.
function publicView(questions, deviceId, everyoneSees) {
  const mineOf = (q) => !!deviceId && q.device_id === deviceId;
  return questions.filter((q) => everyoneSees || mineOf(q)).map((q) => ({ q, mine: mineOf(q) }));
}

module.exports = {
  MAX_REPLY, cleanReply, cleanEdit, publicView,
  CODE_LENGTH, SESSION_TTL_MS, LEGACY_TTL_MS, TOUCH_EVERY_MS, MAX_QUESTION, MAX_NAME, STATUSES, LIMITS,
  makeCode, normalizeCode, isValidCode, validateQuestion, isValidDeviceId, cleanTitle,
  isValidRowId, parseSince, isExpired, openedAt, inVisit, cleanText, rateAllowed, isValidStatus, nextStatusAllowed, publicOrder,
};
