'use strict';
// Pure rules of the people picker (docs/specs/people-picker.md P2 to P6). No I/O.
//   emailOk(v), norm(v)
//   makePool(me)                       -> {add(email, name, at), list()}   people met, merged by email (P2)
//   matchScore(person, q)              -> 0..3 or -1   (P3)
//   rankRecent(list, q, max)           -> [{email,name,source:'recent'}]   (P3, P4)
//   merge(recent, org, meEmail, max)   -> up to `max` people, each email once, never me (P5)
const RECENT_MAX = 5, ALL_MAX = 8, MIN_Q = 2;
const EMAIL_RE = /^[^\s@,;<>()]+@[^\s@,;<>()]+\.[^\s@,;<>()]+$/;
const norm = (v) => String(v || '').trim().toLowerCase();
const emailOk = (v) => EMAIL_RE.test(norm(v)) && norm(v).length <= 254;
const cleanName = (v) => String(v || '').replace(/[\u0000-\u001f\u007f<>]/g, '').trim().slice(0, 80);

function makePool(me) {
  const mine = norm(me);
  const by = new Map();
  return {
    add(email, name, at) {
      const e = norm(email);
      if (!emailOk(e) || e === mine) return;
      const n = cleanName(name);
      const p = by.get(e) || { email: e, name: '', at: 0, count: 0 };
      p.count += 1;
      if ((Number(at) || 0) > p.at) p.at = Number(at) || 0;
      if (n && n.toLowerCase() !== e && (!p.name || n.length > p.name.length)) p.name = n;
      by.set(e, p);
    },
    list: () => [...by.values()],
  };
}

// P3: 0 name starts with q, 1 a word of the name starts with q, 2 email starts with q, 3 email contains q; -1 no match. q is already trimmed.
function matchScore(p, q) {
  const s = norm(q);
  if (!s) return 4;
  const name = norm(p.name);
  if (name && name.startsWith(s)) return 0;
  if (name && name.split(/[\s.,_-]+/).some((w) => w && w.startsWith(s))) return 1;
  const e = norm(p.email);
  if (e.startsWith(s)) return 2;
  if (e.includes(s)) return 3;
  return -1;
}

// P4
function rankRecent(list, q, max = RECENT_MAX) {
  return (list || [])
    .map((p) => ({ p, s: matchScore(p, q) }))
    .filter((x) => x.s >= 0)
    .sort((a, b) => a.s - b.s || (b.p.at || 0) - (a.p.at || 0) || (b.p.count || 0) - (a.p.count || 0) || (a.p.email < b.p.email ? -1 : a.p.email > b.p.email ? 1 : 0))
    .slice(0, max)
    .map((x) => ({ email: x.p.email, name: x.p.name || '', source: 'recent' }));
}

// P27: Cliq answers in its own order and only a page at a time, so we ask for ORG_FETCH and keep the best: an exact name or address
// (before the @) first, then the P3 order; ties keep Cliq's order. "rajendran" finds rajendran@ even among 40 Rajendrans.
const ORG_FETCH = 50;
function rankOrg(list, q) {
  const s = norm(q);
  const score = (p) => {
    const name = norm(p.name), local = norm(p.email).split('@')[0];
    if (s && (name === s || local === s)) return -1;
    const m = matchScore(p, q);
    return m < 0 ? 5 : m;
  };
  return (list || []).map((p, i) => ({ p, i, s: score(p) })).sort((a, b) => a.s - b.s || a.i - b.i).map((x) => x.p);
}

// P5
function merge(recent, org, meEmail, max = ALL_MAX) {
  const seen = new Set([norm(meEmail)]);
  const out = [], at = new Map();
  const zuidOfP = (p) => zuidOf(p && p.zuid);
  for (const p of [...(recent || []), ...(org || [])]) {
    const e = norm(p && p.email);
    if (!emailOk(e)) continue;
    if (seen.has(e)) {   // P21: a recent person the organisation also knows gets the organisation's zuid
      const k = at.get(e);
      if (k && !k.zuid && zuidOfP(p)) k.zuid = zuidOfP(p);
      continue;
    }
    seen.add(e);
    const row = { email: e, name: cleanName(p.name), source: p.source === 'recent' ? 'recent' : 'org' };
    if (zuidOfP(p)) row.zuid = zuidOfP(p);
    at.set(e, row);
    out.push(row);
  }
  return out.slice(0, max);
}

// P8: what the Cliq reply says about the organisation.
function orgOfStatus(status) { return status >= 500 || !status ? 'unavailable' : 'refused'; }
function orgOfWorkDriveError(e) {
  const c = e && e.code;
  if (c === 'not_connected' || c === 'not_configured') return 'needs_connect';
  if (c === 'reconnect') return 'needs_reconnect';
  return 'unavailable';
}

// Photos P1: the contacts host of a data centre (the reader's browser loads pictures from it), the emails of a lookup, the cache lifetimes.
const SUFFIX = { us: 'zoho.com', eu: 'zoho.eu', in: 'zoho.in', au: 'zoho.com.au', jp: 'zoho.jp', ca: 'zohocloud.ca', cn: 'zoho.com.cn', sa: 'zoho.sa' };
const contactsHost = (dc) => (SUFFIX[dc] ? 'contacts.' + SUFFIX[dc] : '');
const LOOKUP_MAX = 50, LOOKUP_NEW_MAX = 20, LOOKUP_PARALLEL = 4, HIT_MS = 24 * 3600 * 1000, MISS_MS = 3600 * 1000;
// The picture's type when Cliq answered with a real image (never html, svg or json); '' otherwise.
const imageType = (ct) => { const m = /^\s*(image\/(?:jpeg|png|gif|webp))\s*(?:;|$)/i.exec(String(ct || '')); return m ? m[1].toLowerCase() : ''; };
const PHOTO_MAX_BYTES = 300 * 1024;
const zuidOf = (v) => (/^[0-9]{3,24}$/.test(String(v || '')) ? String(v) : '');
// "a@x.org, B@y.org,a@x.org,nope" -> ['a@x.org','b@y.org'] (lower-cased, each once, invalid dropped, at most max)
function parseEmails(v, max = LOOKUP_MAX) {
  const out = [], seen = new Set();
  for (const part of String(v || '').slice(0, 20000).split(',')) {
    const e = norm(part);
    if (!emailOk(e) || seen.has(e)) continue;
    seen.add(e); out.push(e);
    if (out.length >= max) break;
  }
  return out;
}
// A cache entry {at, zuid}: a hit (zuid) is fresh for 24 h, a miss for 1 h.
const entryFresh = (v, now) => !!v && now - v.at < (v.zuid ? HIT_MS : MISS_MS);

module.exports = { imageType, PHOTO_MAX_BYTES, ORG_FETCH, rankOrg, contactsHost, zuidOf, parseEmails, entryFresh, LOOKUP_MAX, LOOKUP_NEW_MAX, LOOKUP_PARALLEL, HIT_MS, MISS_MS, RECENT_MAX, ALL_MAX, MIN_Q, norm, emailOk, cleanName, makePool, matchScore, rankRecent, merge, orgOfStatus, orgOfWorkDriveError };
