'use strict';
// The pure rules of labs (docs/specs/lab-admin.md): who is what, whose time it is, what may be sent, and the text a laptop signs. No store,
// no clock of its own. API-labs.md has the shapes.
const crypto = require('node:crypto');
const { mayUseLabs } = require('./lab-who');

const DAY = 86400000;
const MINUTE = 60000;
const MAX_LAPTOPS = 20;            // in one request
const MAX_DAYS = 31;               // in one request
const MAX_AHEAD = 366 * DAY;
const MAX_LIST = 200;              // laptops on one member
const NAME_MAX = 80;
const ABOUT_MAX = 1000;
const KEEP_PAST = 14 * DAY;        // after this a finished booking is marked 'ended' and no list reads it again
const ONLINE_MS = 3 * MINUTE;      // LA5: online = seen in the last 3 minutes
const SKEW_MS = 5 * MINUTE;        // how far a laptop's clock may be off
const CODE_MS = 10 * MINUTE;
const SIGN_TAG = 'greenroom-lab-agent-v1';

const ID_RE = /^[0-9a-f]{32}$/;
// Only what libstore.js may put in a query, so that an address can always be looked up.
const EMAIL_RE = /^[a-z0-9._+\-]{1,64}@[a-z0-9\-]+(\.[a-z0-9\-]+)+$/;

const num = (v) => Number(v) || 0;
const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');
const isId = (v) => typeof v === 'string' && ID_RE.test(v);
const lower = (v) => (typeof v === 'string' ? v.trim().toLowerCase() : '');
const newId = () => crypto.randomBytes(16).toString('hex');

// An address that may be added to a lab, or ''.
function memberEmail(v, domains) {
  const e = lower(v);
  return e.length <= 254 && EMAIL_RE.test(e) && mayUseLabs(e, domains) ? e : '';
}

// ---- people
const active = (member, now) => !!member && (num(member.until) === 0 || num(member.until) > now);
const offeredOf = (member) => (member && (member.offered === 'admin' || member.offered === 'owner') ? member.offered : '');
// The lab's row says who the owner is, so there is always exactly one, and handing over is one write.
function isOwnerRow(place, member) {
  if (!member) return false;
  if (member.user_id) return String(member.user_id) === String(place.owner_id);
  return lower(member.email) === lower(place.owner_email);
}
function roleOf(place, member, now) {
  if (!member) return '';
  if (isOwnerRow(place, member)) return 'owner';
  if (!active(member, now)) return '';
  return member.role === 'owner' || member.role === 'admin' ? 'admin' : 'host';
}
const isAdmin = (role) => role === 'owner' || role === 'admin';
function laptopList(v) {
  if (Array.isArray(v)) return v.filter(isId);
  try { const a = JSON.parse(v || '[]'); return Array.isArray(a) ? a.filter(isId) : []; } catch (_) { return []; }
}
// Does this member's role cover these laptops? Admins: every laptop. A host: theirs ([] = all).
function covers(place, member, laptops, now) {
  const role = roleOf(place, member, now);
  if (!role) return false;
  const own = laptopList(member.laptops);
  return isAdmin(role) || !own.length || laptops.every((l) => own.includes(l));
}
// CR23: a role with no end date books free time without asking.
const booksAtOnce = (place, member, laptops, now) => covers(place, member, laptops, now) && (roleOf(place, member, now) === 'owner' || num(member.until) === 0);

// A booking is a person's by their account, or by their address while it has none (an admin scheduled it before they ever signed in, LA8).
const isTheirs = (booking, userId, email) => (booking.user_id ? String(booking.user_id) === String(userId) : lower(booking.email) === lower(email));

// ---- time
// An end equal to the next start is not an overlap.
const overlaps = (a, b) => num(a.starts) < num(b.ends) && num(b.starts) < num(a.ends);
// LA3: who was there first. Lowest `updated`, then lowest `booking`.
const first = (a, b) => num(a.updated) - num(b.updated) || (a.booking < b.booking ? -1 : a.booking > b.booking ? 1 : 0);
// May this person use this laptop now? A booking of theirs running now is enough by itself, and so is a role that covers the laptop.
// `held`: that person's held bookings.
const mayUseNow = (place, member, laptop, held, now) => covers(place, member, [laptop], now) ||
  held.some((b) => b.laptop === laptop && num(b.starts) <= now && num(b.ends) > now);
// Is this booking within what a member row gives, whatever the time is now?
function within(member, booking) {
  const own = laptopList(member.laptops);
  return (!own.length || own.includes(booking.laptop)) && (num(member.until) === 0 || num(booking.ends) <= num(member.until));
}
// When a laptop booked now is next free: the end of the bookings that run on from now without a gap. 0: free now.
function freeAt(held, now) {
  let at = now;
  for (const b of [...held].sort((x, y) => num(x.starts) - num(y.starts))) if (num(b.starts) <= at && num(b.ends) > at) at = num(b.ends);
  return at === now ? 0 : at;
}
const online = (laptop, now) => num(laptop.seen) > 0 && now - num(laptop.seen) < ONLINE_MS;
const laptopState = (laptop, held, now) => (!online(laptop, now) ? 'not_ready' : freeAt(held, now) ? 'in_use' : 'free');

// ---- what was sent. Each answers {value} or {error: 'words'}.
function parseDays(days, now) {
  if (!Array.isArray(days) || !days.length) return { error: 'Choose at least one day.' };
  if (days.length > MAX_DAYS) return { error: `Ask for at most ${MAX_DAYS} days at a time.` };
  const out = [];
  for (const d of days) {
    const starts = d && d.starts, ends = d && d.ends;
    if (!Number.isSafeInteger(starts) || !Number.isSafeInteger(ends) || starts <= 0 || ends <= starts) return { error: 'Each day needs a start and a later end.' };
    if (ends - starts > DAY) return { error: 'One day is at most 24 hours.' };
    if (ends <= now) return { error: 'That time has passed.' };
    if (starts > now + MAX_AHEAD) return { error: 'That is more than a year away.' };
    out.push({ starts, ends });
  }
  out.sort((a, b) => a.starts - b.starts);
  if (out.some((d, i) => i && overlaps(out[i - 1], d))) return { error: 'Two of those days overlap.' };
  return { value: out };
}
function parseLaptops(v, max = MAX_LAPTOPS) {
  if (!Array.isArray(v) || !v.every(isId)) return { error: 'Choose laptops from the list.' };
  const out = [...new Set(v)];
  return out.length > max ? { error: `At most ${max} laptops.` } : { value: out };
}
const parseUntil = (v, now) => (v === 0 || (Number.isSafeInteger(v) && v > now) ? { value: v } : { error: 'The end date must be in the future, or none.' });

// ---- a laptop's key and signature (LA5)
const fingerprintOf = (der) => crypto.createHash('sha256').update(der).digest('hex');
// SPKI DER in base64 -> {key, fingerprint, der64} for a P-256 public key, else null.
function parseKey(v) {
  if (typeof v !== 'string' || v.length > 400 || !/^[A-Za-z0-9+/]+={0,2}$/.test(v)) return null;
  try {
    const key = crypto.createPublicKey({ key: Buffer.from(v, 'base64'), format: 'der', type: 'spki' });
    if (key.asymmetricKeyType !== 'ec' || key.asymmetricKeyDetails.namedCurve !== 'prime256v1') return null;
    const der = key.export({ format: 'der', type: 'spki' });   // one spelling of one key, whatever was sent
    return { key, der64: der.toString('base64'), fingerprint: fingerprintOf(Buffer.from(v, 'base64')) };
  } catch (_) { return null; }
}
// The host a laptop signs for, from LAB_ORIGIN: lower case, without the port when it is the usual one. '' when the setting is missing or not an address.
function hostOf(origin) {
  try { const u = new URL(String(origin || '')); return u.protocol === 'https:' || u.protocol === 'http:' ? u.host : ''; } catch (_) { return ''; }
}
const signedText = ({ host, method, path, time, nonce, body }) => [SIGN_TAG, host, method, path, time, nonce, crypto.createHash('sha256').update(body).digest('hex')].join('\n');
function signatureOk(key, parts, signature) {
  if (typeof signature !== 'string' || signature.length > 200 || !/^[A-Za-z0-9+/]+={0,2}$/.test(signature)) return false;
  try { return crypto.verify('sha256', Buffer.from(signedText(parts), 'utf8'), key, Buffer.from(signature, 'base64')); } catch (_) { return false; }
}

module.exports = {
  DAY, MINUTE, MAX_LAPTOPS, MAX_DAYS, MAX_LIST, NAME_MAX, ABOUT_MAX, KEEP_PAST, ONLINE_MS, SKEW_MS, CODE_MS, SIGN_TAG,
  num, clean, isId, lower, newId, memberEmail, EMAIL_RE,
  active, offeredOf, isOwnerRow, roleOf, isAdmin, laptopList, covers, booksAtOnce, mayUseNow, within,
  isTheirs, overlaps, first, freeAt, online, laptopState,
  parseDays, parseLaptops, parseUntil,
  fingerprintOf, parseKey, hostOf, signedText, signatureOk,
};
