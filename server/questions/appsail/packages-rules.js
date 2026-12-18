'use strict';
// Pure rules for session packages (a full session carried in the owner's WorkDrive; docs/specs/workdrive-sharing.md). No network.
const KEY_RE = /^[A-Za-z0-9._-]{1,80}$/;
const FOLDER_RE = /^[0-9A-Za-z]{6,64}$/;
const MAX_PATHS = 200;
const MAX_VERSION_CHARS = 2000000;
const LINK_HOURS = 24;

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

module.exports = { KEY_RE, FOLDER_RE, MAX_PATHS, MAX_VERSION_CHARS, LINK_HOURS, isKey, isFolderId, safePath, cleanPaths, accessRole, roleName, canEdit, stamp, safeName, versionFileName, linkExpiry, parseChildren, flattenTree, linkUrl };
