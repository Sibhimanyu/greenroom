'use strict';
// Pure rules for session packages (a full session carried in the owner's WorkDrive; docs/specs/workdrive-sharing.md). No network.
const KEY_RE = /^[A-Za-z0-9._-]{1,80}$/;
const FOLDER_RE = /^[0-9A-Za-z]{6,64}$/;
const MAX_PATHS = 200;
const MAX_VERSION_CHARS = 2000000;
const LINK_HOURS = 24;
const S = require('./sealing');
const { deriveKey } = require('./workdrive-rules');   // the preview key borrows the WorkDrive salt (frozen: outstanding addresses depend on it)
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
  // An item in the trash (status 51) or deleted (61) is not in the folder any more, whatever the listing says.
  return ((json && json.data) || []).filter((d) => !['51', '61'].includes(String((d.attributes || {}).status))).map((d) => {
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
const RENDERS_DIR = 'renders';   // the package folder editors send their renders to (W169). Never an "export" (W170): the name hint must not see it.
const SECTIONS_DIR = 'sections';   // the package folder section clips go to (sections.md SC18). Never a video to play on its own.
const isSectionPath = (path) => { const parts = String(path).split('/'); return parts.length > 1 && parts[0] === SECTIONS_DIR; };
const isRenderPath = (path) => { const parts = String(path).split('/'); return parts.length > 1 && parts[0] === RENDERS_DIR; };
const isPiece = (path) => { const parts = path.split('/'); return PIECE_FILE.test(parts[parts.length - 1]) || parts.slice(0, -1).some((d) => PIECE_DIR.test(d)); };
const isExport = (path) => EXPORT_HINT.test(path);
const browserFriendly = (path) => extOf(path) !== 'mov';
const bestOf = (pool) => {
  const rank = (f) => [browserFriendly(f.path) ? 0 : 1, f.path.split('/').length, -(Number(f.size) || 0), f.path];
  return [...pool].sort((a, b) => { const x = rank(a), y = rank(b); for (let i = 0; i < x.length; i++) if (x[i] !== y[i]) return x[i] < y[i] ? -1 : 1; return 0; })[0] || null;
};
const videosOf = (files) => (files || []).filter((f) => f && videoType(f.path) && !isPiece(f.path) && !isRenderPath(f.path) && !isSectionPath(f.path));
function pickPreview(files) {
  const vids = videosOf(files);
  if (!vids.length) return null;
  const exports = vids.filter((f) => isExport(f.path));
  return { file: bestOf(exports.length ? exports : vids), kind: exports.length ? 'export' : 'recording' };
}
// ---- which video plays (W170). A "source" is 'render:<render id>', 'export' (the owner's own export, pickPreview's tier 1) or 'recording'.
const SOURCE_RE = /^(?:(export|recording)|render:(m?[0-9]{1,24}))$/;
function parseSource(s) {
  const m = typeof s === 'string' ? SOURCE_RE.exec(s) : null;
  return m ? (m[1] ? { kind: m[1] } : { kind: 'render', id: m[2] }) : null;
}
// One source exactly, or null when it is not there (not ready, file gone, no such video). `renders` = LibRender rows (any state).
function resolveSource(source, files, renders) {
  const p = parseSource(source);
  if (!p) return null;
  if (p.kind === 'render') {
    const r = (renders || []).find((x) => String(x.id) === p.id && x.state === 'ready');
    const f = r && (files || []).find((x) => x && isRenderPath(x.path) && videoType(x.path) && String(x.id) === String(r.file_id));
    return f ? { file: f, kind: 'render', source, render: r } : null;
  }
  const vids = videosOf(files), exports = vids.filter((f) => isExport(f.path));
  const pool = p.kind === 'export' ? exports : vids.filter((f) => !isExport(f.path));
  return pool.length ? { file: bestOf(pool), kind: p.kind, source: p.kind } : null;
}
// ---- takes (live-truth.md LT17): which video is which take. The recording videos of a package, each with the take it is: the number the Mac wrote into
// session.json (`takes: [{file, takeNo}]`, `file` a name or path), else a number in the name ("Take 2.mp4"), else the order of the paths (1, 2, ...).
// Never the biggest file. Two videos of one take: the browser-friendly, shallowest, biggest of them (bestOf). Returns [{takeNo, file}] by take number.
const takeInName = (path) => { const m = /(?:^|[^a-z0-9])take[ _-]?0*([0-9]{1,3})(?![0-9])/i.exec(String(path).split('/').pop()); return m ? Number(m[1]) : null; };
function takeVideos(files, meta = null) {
  const vids = videosOf(files).filter((f) => !isExport(f.path));
  const listed = new Map();
  for (const t of Array.isArray(meta) ? meta : []) {
    const no = t && Number.isInteger(t.takeNo) && t.takeNo >= 1 && t.takeNo < 1000 ? t.takeNo : 0;
    const name = t && typeof t.file === 'string' ? t.file.split('/').pop().toLowerCase() : '';
    if (no && name) listed.set(name, no);
  }
  const sorted = [...vids].sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
  const byNo = new Map();
  sorted.forEach((f, i) => {
    const no = listed.get(f.path.split('/').pop().toLowerCase()) || takeInName(f.path) || (listed.size ? 0 : i + 1);
    if (!no) return;
    byNo.set(no, [...(byNo.get(no) || []), f]);
  });
  return [...byNo.entries()].sort((a, b) => a[0] - b[0]).map(([takeNo, list]) => ({ takeNo, file: bestOf(list) }));
}

// An automatic video of a saved edit (SV8, SV9): it counts for its own take only. Rows made by hand, or before the columns existed, are not.
const isAutoRender = (r) => !!r && String(r.auto_edit) === '1' && Number(r.take_no) >= 1;
const newestReady = (renders) => (renders || []).filter((r) => r.state === 'ready').sort((a, b) => (Number(b.made) - Number(a.made)) || (Number(String(b.id).replace(/\D/g, '')) - Number(String(a.id).replace(/\D/g, ''))));
// What plays when nobody asks for a particular one: the session's `play` choice, else the latest ready render, else the owner's export, else the recording.
// `takeNos`: the session's takes. With several, an automatic video stands in only for the first (the one that would play without it).
function pickPlay({ files, renders, play, takeNos = [] }) {
  const hit = play && resolveSource(play, files, renders);
  if (hit) return hit;
  const first = takeNos.length > 1 ? Math.min(...takeNos) : 0;
  for (const r of newestReady(renders)) {
    if (first && isAutoRender(r) && Number(r.take_no) !== first) continue;
    const x = resolveSource('render:' + r.id, files, renders);
    if (x) return x;
  }
  return resolveSource('export', files, renders) || resolveSource('recording', files, renders) || null;
}
// One take of a session with several (SV9): the automatic video of that take, else null (its recording then plays). A pinned `play` choice
// stays the choice (SV10): only when it is itself an automatic video of this take does it play here.
function pickTakePlay({ files, renders, play, takeNo }) {
  const mine = (r) => isAutoRender(r) && Number(r.take_no) === Number(takeNo);
  if (play) { const x = resolveSource(play, files, renders); if (x) return x.render && mine(x.render) ? x : null; }
  for (const r of newestReady(renders).filter(mine)) { const x = resolveSource('render:' + r.id, files, renders); if (x) return x; }
  return null;
}
// A poster: an image at the root called thumbnail/poster/cover/preview (any case); null when there is none.
function pickPoster(files) {
  return (files || []).find((f) => f && imageType(f.path) && !f.path.includes('/') && /^(thumbnail|poster|cover|preview)\./i.test(f.path)) || null;
}
// The signed preview address: base64url(JSON{s session, f file id, k 'v'|'p', u user id, e email, x expiry}).hmac.
// `bucket` (thumbnails): the expiry snaps to the next-but-one hour edge, so every list answer within that hour carries the SAME address
// and the browser's cache keeps the picture (an address is valid for one to two hours).
// `purpose` picks the key: a second instance (lab.js) signs with its own, so an address of one never opens on the other's routes.
function signPreview(claims, env, now, bucket = false, purpose = 'preview-hmac') {
  const x = bucket ? (Math.floor(now / THUMB_BUCKET_MS) + 2) * THUMB_BUCKET_MS : now + PREVIEW_TTL_MS;
  return S.signer(deriveKey(env, purpose)).sign(claims, x);
}
function verifyPreview(ticket, env, now, purpose = 'preview-hmac') {
  if (typeof ticket !== 'string' || ticket.length >= 1500 || ticket.split('.').length !== 2) return null;
  const c = S.signer(deriveKey(env, purpose)).verify(ticket, now);
  return c && typeof c === 'object' && c.s && c.f && c.u ? c : null;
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

module.exports = { RENDERS_DIR, SECTIONS_DIR, isSectionPath, isRenderPath, parseSource, resolveSource, pickPlay, pickTakePlay, isAutoRender, THUMB_BUCKET_MS, THUMB_MAX_BYTES, PREVIEW_TTL_MS, CHUNK_BYTES, videoType, imageType, takeVideos, takeInName, pickPreview, pickPoster, signPreview, verifyPreview, previewRange, KEY_RE, FOLDER_RE, MAX_PATHS, MAX_VERSION_CHARS, LINK_HOURS, isKey, isFolderId, safePath, cleanPaths, stamp, safeName, versionFileName, linkExpiry, parseChildren, flattenTree, linkUrl };
