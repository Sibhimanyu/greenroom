'use strict';
// Pure parts of the upload trial: what of an answer may go into the results (step, status, Zoho's error code, times, sizes, field names),
// the junk bytes, and what the results say to build. Nothing from an answer is kept unless a rule here lets it through.
const crypto = require('node:crypto');

// Zoho's error codes: F7003, R008, INVALID_OAUTHTOKEN, invalid_code. A token or an id never looks like these.
const CODE = /^(?:[A-Z][A-Z0-9_]{1,39}|[0-9]{1,6}|[a-z]+(?:_[a-z]+){0,5})$/;
function codeOf(json) {
  if (!json || typeof json !== 'object') return '';
  if (/not allowed for this file size/i.test(JSON.stringify(json))) return 'file_too_small';
  const e = Array.isArray(json.errors) ? json.errors[0] || {} : {};
  const d = json.data && !Array.isArray(json.data) ? json.data : {};
  for (const v of [e.id, e.code, json.error, json.error_code, json.code, d.error_code, json.status, d.status, d.attributes && d.attributes.status]) {
    if ((typeof v === 'string' || typeof v === 'number') && CODE.test(String(v))) return String(v);
  }
  return '';
}

// The first value under this key, at any depth.
function find(json, key, depth = 0) {
  if (!json || typeof json !== 'object' || depth > 5) return undefined;
  if (!Array.isArray(json) && json[key] !== undefined) return json[key];
  for (const v of Object.values(json)) { const r = find(v, key, depth + 1); if (r !== undefined) return r; }
  return undefined;
}
// The names of the fields of an answer (never a value), so that its shape is known afterwards.
function keysOf(json, at = '', found = new Set(), depth = 0) {
  if (!json || typeof json !== 'object' || depth > 4) return [...found];
  if (Array.isArray(json)) { keysOf(json[0], at, found, depth + 1); return [...found]; }
  for (const [k, v] of Object.entries(json)) {
    if (!/^[A-Za-z][A-Za-z0-9_ -]{0,39}$/.test(k) || k.replace(/\D/g, '').length > 3 || found.size >= 60) continue;   // an id used as a name has many digits
    const path = at ? at + '.' + k : k;
    if (v && typeof v === 'object') keysOf(v, path, found, depth + 1); else found.add(path);
  }
  return [...found];
}
const num = (v) => (Number.isFinite(Number(v)) && v !== '' && v !== null && v !== undefined ? Number(v) : null);
// How many minutes from now an expiry says (milliseconds, seconds or a date in words); null when it cannot be read.
function minutesLeft(value, now) {
  let at = num(value);
  if (at === null) at = typeof value === 'string' ? Date.parse(value) : NaN;
  else if (at < 1e11) at *= 1000;
  return Number.isFinite(at) && at > 1e12 ? Math.round((at - now) / 60000) : null;
}
function sessionFacts(json, now) {
  const f = {};
  for (const [key, as] of [['chunk_size', 'chunkSize'], ['total_chunks', 'totalChunks'], ['uploaded_chunks', 'uploadedChunks'], ['remaining_chunks', 'remainingChunks'], ['received_bytes', 'receivedBytes'], ['file_size', 'fileSize']]) {
    const v = num(find(json, key));
    if (v !== null) f[as] = v;
  }
  const next = String(find(json, 'next_chunk') || '');
  if (/^\d{1,15}-\d{1,15}$/.test(next)) f.nextChunk = next;
  const expiry = find(json, 'expiry_time_in_millis') ?? find(json, 'expiry_time');
  if (expiry !== undefined) f.expiresInMinutes = minutesLeft(expiry, now) ?? 'unreadable';
  return f;
}

// Junk that can be made again from any place in it: AES-CTR over zeros. `pieces` is what is sent; nothing larger than 64 KiB is held.
function* pieces(seed, start, end) {
  const key = crypto.createHash('sha256').update('greenroom-junk ' + seed).digest();
  const iv = Buffer.alloc(16);
  iv.writeBigUInt64BE(BigInt(Math.floor(start / 16)), 8);
  const cipher = crypto.createCipheriv('aes-256-ctr', key, iv);
  cipher.update(Buffer.alloc(start % 16));
  const zeros = Buffer.alloc(64 * 1024);
  for (let at = start; at < end; at += zeros.length) yield cipher.update(zeros.subarray(0, Math.min(zeros.length, end - at)));
}
function hashes(seed, size) {
  const h = { md5: crypto.createHash('md5'), sha1: crypto.createHash('sha1'), sha256: crypto.createHash('sha256') };
  for (const p of pieces(seed, 0, size)) for (const x of Object.values(h)) x.update(p);
  return Object.fromEntries(Object.entries(h).map(([k, x]) => [k, x.digest()]));
}
// Fields of a file's info that look like a checksum, and whether one equals ours (hex or base64). The values are not kept.
function checksumFields(json, mine) {
  const names = keysOf(json).filter((k) => /md5|sha|checksum|hash|digest|etag|crc/i.test(k.split('.').pop()) && !/shar/i.test(k.split('.').pop()));
  const values = names.map((n) => String(find(json, n.split('.').pop())));
  const same = Object.entries(mine).filter(([, d]) => values.some((v) => v.toLowerCase() === d.toString('hex') || v === d.toString('base64'))).map(([k]) => k);
  return { checksumFields: names, checksumMatches: same };
}

// What the results mean. `f` is the run's findings.
function verdict(f) {
  const can = Object.entries(f.can || {}).filter(([, v]) => v === true).map(([k]) => k);
  let design;
  if (f.sameAccount === false && f.chunksOnly !== true && f.narrowAll !== true) design = 'Not possible, or approved with another Zoho account: the narrow permission could write nothing in the trial folder';
  else if (f.chunksOnly === true) design = 'Server creates and commits, the laptop only sends chunks (CR40)' + (f.narrowAll === true ? '. The narrow permission could also do all of it' : '');
  else if (f.narrowAll === true) design = 'The narrow permission must do everything: create, chunks and commit';
  else if (f.chunksOnly === false && f.narrowAll === false) design = 'Not possible with this permission';
  else design = 'Unknown: the run did not get far enough';
  return { design, narrowCanAlso: can, sameAccount: f.sameAccount ?? null, smallChunks: f.smallChunks ?? null, smallStream: f.smallStream ?? null, overwrite: f.can ? f.can.overwrite ?? null : null, resumeAfterWait: f.resume ?? null };
}

module.exports = { codeOf, find, keysOf, num, minutesLeft, sessionFacts, pieces, hashes, checksumFields, verdict };
