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

// P5
function merge(recent, org, meEmail, max = ALL_MAX) {
  const seen = new Set([norm(meEmail)]);
  const out = [], at = new Map();
  const zuidOf = (p) => (/^[0-9]{3,24}$/.test(String(p && p.zuid || '')) ? String(p.zuid) : '');
  for (const p of [...(recent || []), ...(org || [])]) {
    const e = norm(p && p.email);
    if (!emailOk(e)) continue;
    if (seen.has(e)) {   // P21: a recent person the organisation also knows gets the organisation's zuid
      const k = at.get(e);
      if (k && !k.zuid && zuidOf(p)) k.zuid = zuidOf(p);
      continue;
    }
    seen.add(e);
    const row = { email: e, name: cleanName(p.name), source: p.source === 'recent' ? 'recent' : 'org' };
    if (zuidOf(p)) row.zuid = zuidOf(p);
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

module.exports = { RECENT_MAX, ALL_MAX, MIN_Q, norm, emailOk, cleanName, makePool, matchScore, rankRecent, merge, orgOfStatus, orgOfWorkDriveError };
