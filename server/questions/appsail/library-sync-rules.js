'use strict';
// Library sync, the pure decisions (docs/specs/session-ledger.md L13 to L24): the rev check for a rename, when a trashed session is
// due to be purged, the plan that merges a duplicate package-only row into the session it belongs to, and the cid cache that lets a
// Mac's outbox repeat a write safely. No Data Store, no clock of its own: everything is passed in.

const PURGE_AFTER_MS = 30 * 24 * 3600 * 1000;
const SLACK_MS = 10 * 60 * 1000;
const CID_MAX = 500;
const CID_RE = /^[A-Za-z0-9._:\-]{1,40}$/;
const num = (v) => Number(v) || 0;

// A client id: at most 40 plain characters, else none (a bad cid is ignored, never an error).
const cidOf = (v) => (typeof v === 'string' && CID_RE.test(v) ? v : '');

// A row's rev (a missing or broken column reads as 0).
const revOf = (row) => Math.max(0, Math.floor(num(row && row.rev)));

// A rename sent with the rev the client last saw: ok when it is still the row's rev.
function revCheck(row, baseRev) {
  const rev = revOf(row);
  const base = baseRev === undefined || baseRev === null || baseRev === '' ? NaN : Number(baseRev);
  return { ok: Number.isFinite(base) && Math.floor(base) === rev, rev };
}

// The moment a row was trashed, in ms (0 = not trashed). The column may be text (ISO, which is what this server writes), a Data Store
// date-time ("2026-12-20 10:00:00:000", read as UTC) or a number.
function trashedAt(v) {
  if (v === null || v === undefined || v === '') return 0;
  if (typeof v === 'number') return v > 0 ? Math.floor(v) : 0;
  const s = String(v).trim();
  if (/^[0-9]{10,}$/.test(s)) return Number(s);
  const m = /^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})(?::(\d{1,3}))?$/.exec(s);
  if (m) return Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6], m[7] ? +m[7].padEnd(3, '0') : 0);
  const t = Date.parse(s);
  return Number.isFinite(t) && t > 0 ? t : 0;
}
const isTrashed = (row) => trashedAt(row && row.trashed) > 0;
const iso = (ms) => new Date(ms).toISOString();
const purgeAtMs = (row) => trashedAt(row && row.trashed) + PURGE_AFTER_MS;
const purgeDue = (row, now) => isTrashed(row) && now >= purgeAtMs(row);

// What a trashed row looks like in the list.
const trashedView = (row) => ({ trashed: iso(trashedAt(row.trashed)), purgeAt: iso(purgeAtMs(row)) });

// ---- the merge planner
// A package-only row: no room, no session key, nothing but a cloud copy. rows: [{id, code, session_key, started, ended, hasPackage, trashed?}] of ONE owner.
// It merges into the room or roomless row whose time span overlaps its own (10 minutes of slack either side), that has no cloud copy yet.
// Each target takes one duplicate; the closest start wins. Returns [{from, into}].
const isPackageOnly = (r) => !r.code && !r.session_key && !!r.hasPackage;
function mergePlan(rows) {
  const live = rows.filter((r) => !isTrashed(r));
  const targets = live.filter((r) => !isPackageOnly(r) && !r.hasPackage && (r.code || r.session_key));
  const taken = new Set();
  const plan = [];
  const dups = live.filter(isPackageOnly).sort((a, b) => num(a.started) - num(b.started) || String(a.id).localeCompare(String(b.id)));
  for (const d of dups) {
    const d0 = num(d.started), d1 = Math.max(num(d.ended), d0);
    let best = null;
    for (const t of targets) {
      if (taken.has(String(t.id)) || String(t.id) === String(d.id)) continue;
      const t0 = num(t.started), t1 = num(t.ended) > 0 ? num(t.ended) : t0;   // an open session spans from its start
      if (!(d0 <= t1 + SLACK_MS && t0 <= d1 + SLACK_MS)) continue;
      const gap = Math.abs(t0 - d0);
      if (!best || gap < best.gap || (gap === best.gap && String(t.id) < String(best.t.id))) best = { t, gap };
    }
    if (best) { taken.add(String(best.t.id)); plan.push({ from: String(d.id), into: String(best.t.id) }); }
  }
  return plan;
}

// ---- the cid cache: the last CID_MAX answers per process, per person, replayed when the same cid comes again. Only answers that are
// settled are kept (not a 5xx or a 429: those the client should really try again).
function makeCidCache(max = CID_MAX) {
  const m = new Map();
  const k = (user, cid) => String(user) + '|' + cid;
  return {
    get(user, cid) { const c = cidOf(cid); return c ? m.get(k(user, c)) || null : null; },
    set(user, cid, answer) {
      const c = cidOf(cid);
      if (!c || !answer || answer.status >= 500 || answer.status === 429) return;
      const key = k(user, c);
      m.delete(key); m.set(key, answer);
      while (m.size > max) m.delete(m.keys().next().value);
    },
    get size() { return m.size; },
  };
}

// A weak ETag for a JSON answer, and whether an If-None-Match header names it. The web app's live lists ask again every 10 to 30 s; an unchanged answer is a 304.
const crypto = require('node:crypto');
const etagOf = (body) => 'W/"' + crypto.createHash('sha1').update(JSON.stringify(body)).digest('base64url').slice(0, 22) + '"';
const etagMatches = (header, etag) => typeof header === 'string' && header.split(',').some((t) => { const v = t.trim(); return v === '*' || v === etag || v === etag.replace(/^W\//, ''); });

module.exports = { etagOf, etagMatches, PURGE_AFTER_MS, SLACK_MS, CID_MAX, cidOf, revOf, revCheck, trashedAt, isTrashed, iso, purgeAtMs, purgeDue, trashedView, isPackageOnly, mergePlan, makeCidCache };
