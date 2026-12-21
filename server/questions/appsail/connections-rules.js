'use strict';
// Pure rules for Connections (docs/specs/connections.md): which services there are, which own-app fields each keeps, how a write is
// cleaned and merged, what a browser may see (never a secret), and the AES-256-GCM vault blob. Node built-ins only; no network.
const S = require('./sealing');

const SERVICES = ['zoom', 'youtube', 'workdrive'];
const OWN_APP_SERVICES = ['zoom', 'youtube'];
const NAMES = { zoom: 'Zoom', youtube: 'YouTube', workdrive: 'WorkDrive' };
// The fields the Mac keeps today (App/Zoom/ZoomOwnKeys.swift, CoordinatorController.youtubeClientID/Secret). `secret` fields are
// write-only for the web: the list says only whether they are set.
const OWN_APP = {
  zoom: [
    { key: 'sdkClientId', secret: false },
    { key: 'sdkClientSecret', secret: true },
    { key: 's2sAccountId', secret: false },
    { key: 's2sClientId', secret: false },
    { key: 's2sClientSecret', secret: true },
  ],
  youtube: [
    { key: 'clientId', secret: false },
    { key: 'clientSecret', secret: true },
  ],
};
const MAX_FIELD = 300;

const isService = (s) => SERVICES.includes(s);
const hasOwnApp = (s) => OWN_APP_SERVICES.includes(s);
const fieldDefs = (service) => OWN_APP[service] || [];
const clean = (v) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, '').trim() : null);

// A write body {fields: {key: string}} -> {patch} or {error}. Unknown keys are refused (so a typo is not silently dropped);
// '' means "clear this field"; a key that is absent means "keep it".
function sanitizePatch(service, body) {
  const defs = fieldDefs(service);
  if (!defs.length) return { error: 'That service has no own app.' };
  const f = body && typeof body === 'object' ? body.fields : null;
  if (!f || typeof f !== 'object' || Array.isArray(f)) return { error: 'Send {"fields": {...}}.' };
  const patch = {};
  for (const [k, v] of Object.entries(f)) {
    if (!defs.some((d) => d.key === k)) return { error: 'Unknown field: ' + String(k).slice(0, 40) };
    const c = clean(v);
    if (c === null) return { error: 'Each field must be text.' };
    if (c.length > MAX_FIELD) return { error: 'A field is too long.' };
    patch[k] = c;
  }
  if (!Object.keys(patch).length) return { error: 'Nothing to save.' };
  return { patch };
}

// existing fields + patch -> the new set (empty values are dropped).
function mergeFields(service, existing, patch) {
  const out = {};
  for (const d of fieldDefs(service)) {
    const v = Object.prototype.hasOwnProperty.call(patch || {}, d.key) ? patch[d.key] : (existing || {})[d.key];
    if (typeof v === 'string' && v) out[d.key] = v;
  }
  return out;
}

// What a browser may see: set flags for everything, values only for non-secret fields. Never a secret.
function publicFields(service, fields) {
  const out = {};
  for (const d of fieldDefs(service)) {
    const v = (fields || {})[d.key];
    const set = typeof v === 'string' && v !== '';
    out[d.key] = d.secret ? { secret: true, set } : { secret: false, set, ...(set ? { value: v } : {}) };
  }
  return out;
}
// What the signed-in Mac may see: every field in full (every field, set or not, so it can clear its own).
function macFields(service, fields) {
  const out = {};
  for (const d of fieldDefs(service)) out[d.key] = typeof (fields || {})[d.key] === 'string' ? fields[d.key] : '';
  return out;
}

// ---- the vault blob: 'v1.<iv>.<tag>.<ct>' (base64url), bound to user and service so a row cannot be moved to another account.
// CONNECTIONS_KEY = 32 random bytes, base64. Shorter or not base64 reads as no key.
function rawKeyOf(env) {
  const raw = String((env && env.CONNECTIONS_KEY) || '').trim();
  if (!raw || !/^[A-Za-z0-9+/_-]+={0,2}$/.test(raw)) return null;
  const bytes = Buffer.from(raw, 'base64');
  return bytes.length < 32 ? null : bytes;
}
function keyOf(env) {
  const bytes = rawKeyOf(env);
  return bytes ? S.keyFrom(bytes, 'greenroom-connections', 'vault-aes') : null;
}
const aad = (userId, service) => `${userId}|${service}`;
const encryptFields = (fields, userId, service, env, rand) => S.box(keyOf(env)).seal(JSON.stringify(fields), aad(userId, service), rand);
// The fields object, or null (no key, wrong key, tampered, other user's row, not ours).
function decryptFields(blob, userId, service, env) {
  const text = S.box(keyOf(env)).open(blob, aad(userId, service));
  if (text === null) return null;
  try { const j = JSON.parse(text); return j && typeof j === 'object' && !Array.isArray(j) ? j : null; } catch (_) { return null; }
}

// A removed own app leaves a tombstone, not a hole: the row stays with `creds` = `removed.<ms>` (no new column), so a Mac that still
// holds the fields learns they were removed instead of pushing them back up.
const TOMBSTONE = 'removed.';
const tombstone = (at) => TOMBSTONE + String(Math.max(0, Math.floor(Number(at) || 0)));
function tombstoneAt(blob) {
  if (typeof blob !== 'string' || !blob.startsWith(TOMBSTONE)) return 0;
  const n = Number(blob.slice(TOMBSTONE.length));
  return Number.isFinite(n) && n > 0 ? n : 0;
}

module.exports = { tombstone, tombstoneAt, SERVICES, OWN_APP_SERVICES, NAMES, OWN_APP, MAX_FIELD, isService, hasOwnApp, fieldDefs, sanitizePatch, mergeFields, publicFields, macFields, rawKeyOf, keyOf, encryptFields, decryptFields };
