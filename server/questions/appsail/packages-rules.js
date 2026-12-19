'use strict';
// Pure rules for session packages (a full session carried in the owner's WorkDrive; docs/specs/workdrive-sharing.md). No network.
const KEY_RE = /^[A-Za-z0-9._-]{1,80}$/;
const FOLDER_RE = /^[0-9A-Za-z]{6,64}$/;
const MAX_PATHS = 200;
const MAX_VERSION_CHARS = 2000000;
const LINK_HOURS = 24;
const crypto = require('node:crypto');
const { deriveKey } = require('./workdrive-rules');
const PREVIEW_TTL_MS = 60 * 60 * 1000;   // a preview address works for an hour
const THUMB_BUCKET_MS = 60 * 60 * 1000;
const THUMB_MAX_BYTES = 2 * 1024 * 1024;   // a poster is a ~640 px JPEG; anything bigger is not served as a thumbnail
const CHUNK_BYTES = 32 * 1024 * 1024;     // one answer carries at most this much (the player asks again for the rest)

const isKey = (k) => typeof k === 'string' && KEY_RE.test(k);
const isFolderId = (f) => typeof f === 'string' && FOLDER_RE.test(f);

// A relative path inside the package: no leading slash, no .., no empty parts, no backslash or control characters.
function safePath(p) {
  if (typeof p !== 'string' || !p || p.length > 400 || /[\u0000-\u001f\u007f\\]/.test(p) || p.startsWith('/')) return false;
  return p.split('/').every((s) => s && s !== '.' && s !== '..');
}
// null when there are none given (= all files); [] is not allowed to mean all; false when any is bad or too many.
function cleanPaths(v) {
  if (v === undefined || v === null) return null;
  if (!Array.isArray(v) || v.length > MAX_PATHS || !v.every(safePath)) return false;
  return [...new Set(v)];
}

// 'view' | 'edit' (default view) -> the LibAccess role, and back.
const accessRole = (r) => (r === 'edit' ? 'editor' : 'invited');
const roleName = (accessRoleValue) => (accessRoleValue === 'editor' ? 'edit' : 'view');
const canEdit = (role) => role === 'owner' || role === 'editor';

const stamp = (ms) => new Date(ms).toISOString().replace(/[-:]/g, '').replace(/\.\d+Z$/, 'Z');
const safeName = (n) => (String(n || '').normalize('NFKD').replace(/[^A-Za-z0-9._-]+/g, '-').replace(/^[-.]+|[-]+$/g, '').slice(0, 60) || 'version');
// '<UTC stamp>-<by first name>-<safe name>': sorts by time, says who.
function versionFileName(ms, byName, name) {
  const first = safeName(String(byName || '').trim().split(/\s+/)[0] || 'someone').slice(0, 20);
  return `${stamp(ms)}-${first}-${safeName(name)}`;
}
// WorkDrive link expiry is a DATE. UNVERIFIED format (YYYY-MM-DD); the one place to change. Returns {param, expiresAt (ms, end of that UTC day)}.
function linkExpiry(now, hours = LINK_HOURS) {
  const d = new Date(now + hours * 3600000);
  const day = d.toISOString().slice(0, 10);
  return { param: day, expiresAt: Date.parse(day + 'T23:59:59Z') };
}
// Zoho's children list (data[]) -> [{id, name, isFolder, size}].
function parseChildren(json) {
  return ((json && json.data) || []).map((d) => {
    const a = d.attributes || {}, info = a.storage_info || {};
    return { id: String(d.id || ''), name: String(a.name || a.display_attr_name || ''), isFolder: a.is_folder === true || a.type === 'folder', size: Number(info.size_in_bytes) || Number(a.size) || 0 };
  }).filter((x) => x.id && x.name);
}
// Folder tree -> flat files with their relative path. `walk(folderId)` gives the children.
async function flattenTree(rootId, walk, { maxFiles = 5000, maxDepth = 8 } = {}) {
  const files = [];
  async function go(id, prefix, depth) {
    for (const c of await walk(id)) {
      if (files.length >= maxFiles) return;
      if (!safePath(prefix + c.name)) continue;
      if (c.isFolder) { if (depth < maxDepth) await go(c.id, prefix + c.name + '/', depth + 1); } else files.push({ path: prefix + c.name, id: c.id, size: c.size });
    }
  }
  await go(rootId, '', 0);
  return files;
}
// The download address from the links answer; '' when it has none.
function linkUrl(json) {
  const a = (json && json.data && json.data.attributes) || {};
  const u = a.download_url || a.link || a.url || '';
  return typeof u === 'string' && /^https:\/\//.test(u) ? u : '';
}

// ---- web preview (docs/specs/workdrive-sharing.md W127 and on): which file plays, and the signed address the <video> tag uses.
// Rule: video files only (.mp4 .m4v .webm .mov), never the editor's pieces (a folder ending " layers" or " voices", or named screen/camera/camera2/mask*).
// Tier 1 = an export/rendered video (the name or a folder says edited, export or render); tier 2 = the main recording. Inside a tier:
// a format browsers play (.mp4 .m4v .webm) before .mov, then the shallowest path, then the biggest, then the name. Nothing = no preview.
const VIDEO_TYPES = { mp4: 'video/mp4', m4v: 'video/mp4', webm: 'video/webm', mov: 'video/quicktime' };
const IMAGE_TYPES = { jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', webp: 'image/webp' };
const extOf = (path) => (/\.([A-Za-z0-9]+)$/.exec(String(path)) || [])[1]?.toLowerCase() || '';
const videoType = (path) => VIDEO_TYPES[extOf(path)] || '';
const imageType = (path) => IMAGE_TYPES[extOf(path)] || '';
const PIECE_DIR = /(^| )(layers|voices|frames|versions)$/i;
const PIECE_FILE = /^(screen|camera2?|mask2?)\.[a-z0-9]+$/i;
const EXPORT_HINT = /(edited|export|render)/i;
const isPiece = (path) => { const parts = path.split('/'); return PIECE_FILE.test(parts[parts.length - 1]) || parts.slice(0, -1).some((d) => PIECE_DIR.test(d)); };
const isExport = (path) => EXPORT_HINT.test(path);
const browserFriendly = (path) => extOf(path) !== 'mov';
function pickPreview(files) {
  const vids = (files || []).filter((f) => f && videoType(f.path) && !isPiece(f.path));
  if (!vids.length) return null;
  const exports = vids.filter((f) => isExport(f.path));
  const pool = exports.length ? exports : vids;
  const rank = (f) => [browserFriendly(f.path) ? 0 : 1, f.path.split('/').length, -(Number(f.size) || 0), f.path];
  const best = [...pool].sort((a, b) => { const x = rank(a), y = rank(b); for (let i = 0; i < x.length; i++) if (x[i] !== y[i]) return x[i] < y[i] ? -1 : 1; return 0; })[0];
  return { file: best, kind: exports.length ? 'export' : 'recording' };
}
// A poster: an image at the root called thumbnail/poster/cover/preview (any case); null when there is none.
function pickPoster(files) {
  return (files || []).find((f) => f && imageType(f.path) && !f.path.includes('/') && /^(thumbnail|poster|cover|preview)\./i.test(f.path)) || null;
}
// The signed preview address: base64url(JSON{s session, f file id, k 'v'|'p', u user id, e email, x expiry}).hmac.
// `bucket` (thumbnails): the expiry snaps to the next-but-one hour edge, so every list answer within that hour carries the SAME address
// and the browser's cache keeps the picture (an address is valid for one to two hours).
function signPreview(claims, env, now, bucket = false) {
  const key = deriveKey(env, 'preview-hmac');
  if (!key) return null;
  const x = bucket ? (Math.floor(now / THUMB_BUCKET_MS) + 2) * THUMB_BUCKET_MS : now + PREVIEW_TTL_MS;
  const body = Buffer.from(JSON.stringify({ ...claims, x })).toString('base64url');
  return body + '.' + crypto.createHmac('sha256', key).update(body).digest('base64url');
}
function verifyPreview(ticket, env, now) {
  const key = deriveKey(env, 'preview-hmac');
  const p = typeof ticket === 'string' && ticket.length < 1500 ? ticket.split('.') : [];
  if (!key || p.length !== 2) return null;
  const want = crypto.createHmac('sha256', key).update(p[0]).digest('base64url');
  const a = Buffer.from(want), b = Buffer.from(p[1]);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return null;
  let c; try { c = JSON.parse(Buffer.from(p[0], 'base64url').toString('utf8')); } catch (_) { return null; }
  return c && typeof c === 'object' && Number(c.x) > now && c.s && c.f && c.u ? c : null;
}
// The Range header the owner's WorkDrive is asked for. One range only; no range or an open end means "from there, one chunk";
// never more than CHUNK_BYTES. Returns {start, end} (end inclusive) or null for a header that cannot be served (suffix ranges, lists, junk).
function previewRange(header) {
  if (header === undefined || header === null || header === '') return { start: 0, end: CHUNK_BYTES - 1 };
  const m = /^bytes=(\d{1,15})-(\d{0,15})$/.exec(String(header).trim());
  if (!m) return null;
  const start = Number(m[1]);
  const end = m[2] === '' ? start + CHUNK_BYTES - 1 : Number(m[2]);
  if (end < start) return null;
  return { start, end: Math.min(end, start + CHUNK_BYTES - 1) };
}

module.exports = { THUMB_BUCKET_MS, THUMB_MAX_BYTES, PREVIEW_TTL_MS, CHUNK_BYTES, videoType, imageType, pickPreview, pickPoster, signPreview, verifyPreview, previewRange, KEY_RE, FOLDER_RE, MAX_PATHS, MAX_VERSION_CHARS, LINK_HOURS, isKey, isFolderId, safePath, cleanPaths, accessRole, roleName, canEdit, stamp, safeName, versionFileName, linkExpiry, parseChildren, flattenTree, linkUrl };
