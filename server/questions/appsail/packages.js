'use strict';
// Session packages (docs/specs/workdrive-sharing.md): a FULL session (recordings, voices, slides, notes, edits) lives in its
// owner's WorkDrive; Greenroom's own sharing (LibAccess) says who may use it. Big files go Mac <-> WorkDrive directly; this server
// only (a) mints short-lived download links with the OWNER's WorkDrive token (kept here, never sent out), (b) keeps small
// "versions" (a saved edit) beside the package, (c) remembers where the package is. Called from library.js (same sign-in and access rules).
//   POST /api/library/packages {key, title, lengthSeconds?}                 -> {id, existing}     (create the record before uploading)
//   POST /api/library/sessions/<id>/package {folderId, size, lengthSeconds, title?}  (owner)  -> {ok}   (the upload is done: remember where)
//   GET  .../package                                    -> {package: null | {title, ownerName, updated, size, lengthSeconds, canEdit, ready}, versions}
//   POST .../package/access {paths?}                    -> {files:[{path,size,url}], expiresAt, all?, truncated?}   (anyone with access)
//   POST .../package/versions {name, text}              (owner or can edit) -> {id}
//   GET  .../package/versions, GET .../package/versions/<vid> -> {name, by, at, text}
//   GET  /api/library/packages                          -> {packages: [{id, key, title, ready, size, lengthSeconds, updated, versions, sharedCount}]}   (the caller's own)
//   POST .../package/remove {deleteCopy}                (owner) -> {ok}
// UNVERIFIED WorkDrive calls (each in ONE function): createDownloadLink (POST links), the children list shape, the upload answer shape.
const R = require('./packages-rules');
const { fromOurPage } = require('./auth');
const { WdError } = require('./workdrive');

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const ID_RE = /^m?[0-9]{1,24}$/;
const num = (v) => Number(v) || 0;
const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');
const normEmail = (e) => (typeof e === 'string' ? e.trim().toLowerCase() : '');
const WD_TROUBLE = 'Zoho WorkDrive did not answer. Try again.';
const TREE_TTL_MS = 60 * 1000;
const MAX_DOWNLOAD_BYTES = 2500000;
const VERSIONS_PER_HOUR = 30;
const HOUR = 3600000;

class PkgError extends Error { constructor(res) { super('pkg'); this.res = res; } }

function makePackages({ libFor, workdrive, fetch = globalThis.fetch, clock = Date.now }) {
  const trees = new Map();       // folderId -> {until, files}
  const versionDirs = new Map(); // folderId -> versions folder id
  const rates = new Map();       // userId -> [ms]

  // ---- WorkDrive, with the owner's token (the token stays in this scope)
  async function owner(row, req) {
    try { return await workdrive.tokenFor(row.owner_id, req); } catch (e) {
      if (e instanceof WdError && (e.code === 'not_connected' || e.code === 'reconnect')) throw new PkgError(err(409, `${row.owner_name || 'The owner'} needs to reconnect WorkDrive in Greenroom.`, 'owner_not_connected'));
      if (e instanceof WdError && e.code === 'not_configured') throw new PkgError(err(503, "WorkDrive isn't set up on the server yet.", 'not_configured'));
      throw new PkgError(err(502, WD_TROUBLE));
    }
  }
  async function wd(t, method, url, { body, headers = {} } = {}) {
    let res;
    try { res = await fetch(url, { method, headers: { Authorization: 'Zoho-oauthtoken ' + t.accessToken, Accept: 'application/vnd.api+json', ...headers }, body }); } catch (_) { throw new PkgError(err(502, WD_TROUBLE)); }
    return res;
  }
  const api = (t, p) => `${t.api}/workdrive/api/v1/${p}`;
  async function wdJson(t, method, p, payload) {
    const res = await wd(t, method, api(t, p), payload === undefined ? {} : { body: JSON.stringify(payload), headers: { 'Content-Type': 'application/vnd.api+json' } });
    if (!res.ok) throw new PkgError(res.status === 404 ? err(404, 'not found') : err(502, WD_TROUBLE));
    try { return await res.json(); } catch (_) { return {}; }
  }
  async function children(t, folderId) {
    const all = [];
    for (let offset = 0; offset < 5000; offset += 50) {
      const page = R.parseChildren(await wdJson(t, 'GET', `files/${folderId}/files?page%5Blimit%5D=50&page%5Boffset%5D=${offset}`));
      all.push(...page);
      if (page.length < 50) break;
    }
    return all;
  }
  async function tree(t, folderId) {
    const hit = trees.get(folderId);
    if (hit && hit.until > clock()) return hit.files;
    const files = await R.flattenTree(folderId, (id) => children(t, id));
    trees.set(folderId, { until: clock() + TREE_TTL_MS, files });
    if (trees.size > 50) trees.delete(trees.keys().next().value);
    return files;
  }
  // UNVERIFIED (docs for POST /links were not readable): body shape, the role id for "view" ('34'), the expiry date format, and
  // which attribute holds the download address. The ONE place to fix.
  async function createDownloadLink(t, fileId, name, expiry) {
    const json = await wdJson(t, 'POST', 'links', { data: { attributes: { resource_id: fileId, link_name: 'greenroom-' + clean(name, 40), request_user_data: false, allow_download: true, role_id: '34', expiration_date: expiry }, type: 'links' } });
    const url = R.linkUrl(json);
    if (!url) throw new PkgError(err(502, WD_TROUBLE));
    return url;
  }
  async function versionsFolder(t, folderId) {
    if (versionDirs.has(folderId)) return versionDirs.get(folderId);
    const found = (await children(t, folderId)).find((c) => c.isFolder && c.name === 'versions');
    let id = found && found.id;
    if (!id) {
      const made = await wdJson(t, 'POST', 'files', { data: { attributes: { parent_id: folderId, name: 'versions' }, type: 'files' } });
      id = made && made.data && made.data.id;
      if (!id) throw new PkgError(err(502, WD_TROUBLE));
    }
    versionDirs.set(folderId, String(id));
    return String(id);
  }
  async function uploadText(t, parentId, name, text) {
    const boundary = 'greenroom-' + clock().toString(36) + Math.random().toString(36).slice(2);
    const body = Buffer.concat([
      Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="parent_id"\r\n\r\n${parentId}\r\n--${boundary}\r\nContent-Disposition: form-data; name="override-name-exist"\r\n\r\nfalse\r\n`),
      Buffer.from(`--${boundary}\r\nContent-Disposition: form-data; name="content"; filename="${name.replace(/"/g, "'")}"\r\nContent-Type: application/octet-stream\r\n\r\n`),
      Buffer.from(text, 'utf8'), Buffer.from(`\r\n--${boundary}--\r\n`)]);
    const res = await wd(t, 'POST', api(t, 'upload'), { body, headers: { 'Content-Type': 'multipart/form-data; boundary=' + boundary } });
    if (!res.ok) throw new PkgError(err(502, WD_TROUBLE));
    let json = {};
    try { json = await res.json(); } catch (_) { /* read below */ }
    const first = (json.data && json.data[0]) || {};
    const id = String(first.id || (first.attributes && first.attributes.resource_id) || '');
    if (!id) throw new PkgError(err(502, WD_TROUBLE));
    return id;
  }
  async function downloadText(t, fileId) {
    const res = await wd(t, 'GET', `${t.download}/v1/workdrive/download/${fileId}`, { headers: { Accept: '*/*' } });
    if (!res.ok) throw new PkgError(err(502, WD_TROUBLE));
    const buf = Buffer.from(await res.arrayBuffer());
    if (buf.length > MAX_DOWNLOAD_BYTES) throw new PkgError(err(502, 'That version is too large to open.'));
    return buf.toString('utf8');
  }

  // ---- rows
  const packageOf = async (lib, sessionId) => (await lib.select('LibPackage', { session: String(sessionId) }))[0] || null;
  const writeGate = (me, headers) => (me.deviceId || fromOurPage(headers) ? null : err(403, 'forbidden'));

  async function create({ lib, me, body, headers, now }) {
    const g = writeGate(me, headers); if (g) return g;
    const key = body && body.key;
    if (!R.isKey(key)) return err(400, 'Give the session a key.');
    const title = clean(body.title, 80) || 'Untitled session';
    const have = (await lib.select('LibPackage', { owner_id: me.userId, pkg_key: key }))[0];
    if (have) {
      const t = clean(body.title, 80);
      if (t) { await lib.update('LibPackage', have.id, { title: t }); await lib.update('LibSession', have.session, { title: t }); }
      return out(200, { id: String(have.session), existing: true });
    }
    // The Mac may say when the session happened (a plausible past time), so the web shows a real date and length.
    const at = Math.floor(num(body.started));
    const started = at > 0 && at <= now + HOUR ? at : now;
    const len = Math.max(0, Math.floor(num(body.lengthSeconds)));
    const s = await lib.insert('LibSession', { code: '', owner_id: me.userId, owner_name: clean(me.name, 80), owner_email: normEmail(me.email), title, started, ended: started + len * 1000, youtube_id: '', crew: '[]' });
    if (me.email) await lib.insert('LibAccess', { session: s.id, email: normEmail(me.email), role: 'owner', invited_by: me.userId });
    await lib.insert('LibPackage', { session: s.id, owner_id: me.userId, pkg_key: key, title, folder_id: '', dc: '', size: 0, length_s: len, updated: now, created: now });
    return out(200, { id: s.id, existing: false, ...(s.stored === 'memory' ? { stored: 'memory' } : {}) });
  }

  async function publish({ lib, me, row, body, headers, req, now }) {
    const g = writeGate(me, headers); if (g) return g;
    const pkg = await packageOf(lib, row.id);
    if (!pkg) return err(404, 'not found');
    const folderId = body && body.folderId;
    if (!R.isFolderId(folderId)) return err(400, 'That is not a WorkDrive folder.');
    const t = await owner(row, req);
    await wdJson(t, 'GET', `files/${folderId}`);   // the folder must exist in the owner's WorkDrive
    const patch = { folder_id: folderId, dc: t.dc, size: Math.max(0, Math.floor(num(body.size))), length_s: Math.max(0, Math.floor(num(body.lengthSeconds))), updated: now };
    const title = clean(body.title, 80);
    const sessionPatch = {};
    if (title) { patch.title = title; sessionPatch.title = title; }
    if (!row.code && patch.length_s > 0) sessionPatch.ended = num(row.started) + patch.length_s * 1000;
    if (Object.keys(sessionPatch).length) await lib.update('LibSession', row.id, sessionPatch);
    await lib.update('LibPackage', pkg.id, patch);
    trees.delete(folderId);
    return out(200, { ok: true });
  }

  // The caller's own packages (GET /api/library/packages): what the Mac asks to see what it has in the cloud.
  async function mine({ lib, me }) {
    const rows = await lib.select('LibPackage', { owner_id: me.userId });
    const packages = [];
    for (const p of rows) {
      const versions = (await lib.select('LibVersion', { session: String(p.session) })).length;
      const own = normEmail(me.email);
      const shared = (await lib.select('LibAccess', { session: String(p.session) })).filter((a) => a.role !== 'owner' && a.email !== own).length;
      packages.push({ id: String(p.session), key: String(p.pkg_key || ''), folderId: String(p.folder_id || ''), title: p.title || '', ready: !!p.folder_id, size: num(p.size), lengthSeconds: num(p.length_s), updated: num(p.updated), versions, sharedCount: shared });
    }
    packages.sort((a, b) => b.updated - a.updated);
    return out(200, { packages });
  }

  async function info({ lib, row, role }) {
    const pkg = await packageOf(lib, row.id);
    if (!pkg) return out(200, { package: null, versions: [] });
    const versions = await lib.select('LibVersion', { session: String(row.id) });
    versions.sort((a, b) => num(b.saved) - num(a.saved));
    return out(200, {
      package: { title: pkg.title || row.title, ownerName: row.owner_name || '', updated: num(pkg.updated), size: num(pkg.size), lengthSeconds: num(pkg.length_s), canEdit: R.canEdit(role), ready: !!pkg.folder_id },
      versions: versions.map((v) => ({ id: v.id, name: v.name, by: v.by_name || v.by_email || '', at: num(v.saved), size: num(v.size) })),
    });
  }

  async function access({ lib, row, body, req, now }) {
    const pkg = await packageOf(lib, row.id);
    if (!pkg || !pkg.folder_id) return err(404, 'not found');
    const paths = R.cleanPaths(body && body.paths);
    if (paths === false) return err(400, 'Those file names are not allowed.');
    const t = await owner(row, req);
    const files = await tree(t, pkg.folder_id);
    const pick = paths ? files.filter((f) => paths.includes(f.path)) : files;
    const sent = pick.slice(0, R.MAX_PATHS);
    const expiry = R.linkExpiry(now);
    const result = [];
    for (let i = 0; i < sent.length; i += 5) {
      result.push(...await Promise.all(sent.slice(i, i + 5).map(async (f) => ({ path: f.path, size: f.size, url: await createDownloadLink(t, f.id, f.path.split('/').pop(), expiry.param) }))));
    }
    return out(200, { files: result, expiresAt: expiry.expiresAt, ...(paths ? {} : { all: files.map((f) => ({ path: f.path, size: f.size })) }), ...(pick.length > sent.length ? { truncated: true } : {}) });
  }

  function allowVersion(userId, now) {
    const arr = (rates.get(userId) || []).filter((x) => now - x < HOUR);
    if (arr.length >= VERSIONS_PER_HOUR) { rates.set(userId, arr); return false; }
    arr.push(now); rates.set(userId, arr);
    return true;
  }
  async function saveVersion({ lib, me, row, role, body, headers, req, now }) {
    const g = writeGate(me, headers); if (g) return g;
    if (!R.canEdit(role)) return err(403, 'You can view this session but not save changes to it.');
    const pkg = await packageOf(lib, row.id);
    if (!pkg || !pkg.folder_id) return err(404, 'not found');
    const text = body && body.text;
    if (typeof text !== 'string' || !text || text.length > R.MAX_VERSION_CHARS) return err(400, 'That version is empty or too large.');
    if (!allowVersion(me.userId, now)) return err(429, 'Slow down a little, then try again.');
    const t = await owner(row, req);
    const fileName = R.versionFileName(now, me.name || me.email, body.name);
    const fileId = await uploadText(t, await versionsFolder(t, pkg.folder_id), fileName, text);
    const v = await lib.insert('LibVersion', { session: String(row.id), name: fileName, by_name: clean(me.name, 80), by_email: normEmail(me.email), by_id: me.userId, saved: now, file_id: fileId, size: Buffer.byteLength(text) });
    await lib.update('LibPackage', pkg.id, { updated: now });
    return out(200, { id: v.id });
  }
  async function readVersion({ lib, row, vid, req }) {
    if (!ID_RE.test(vid)) return err(404, 'not found');
    const v = (await lib.select('LibVersion', { id: vid }))[0];
    if (!v || String(v.session) !== String(row.id)) return err(404, 'not found');
    const t = await owner(row, req);
    return out(200, { name: v.name, by: v.by_name || v.by_email || '', at: num(v.saved), text: await downloadText(t, v.file_id) });
  }
  async function remove({ lib, me, row, body, headers, req }) {
    const g = writeGate(me, headers); if (g) return g;
    const pkg = await packageOf(lib, row.id);
    if (!pkg) return out(200, { ok: true });
    if (body && body.deleteCopy === true && pkg.folder_id) {
      const t = await owner(row, req);
      try { await wdJson(t, 'PATCH', `files/${pkg.folder_id}`, { data: { attributes: { status: '51' }, type: 'files' } }); } catch (e) {
        if (!(e instanceof PkgError && e.res.status === 404)) throw e;   // already gone from WorkDrive: that is what was wanted
      }
      trees.delete(pkg.folder_id); versionDirs.delete(pkg.folder_id);
    }
    for (const v of await lib.select('LibVersion', { session: String(row.id) })) await lib.remove('LibVersion', v.id);
    await lib.remove('LibPackage', pkg.id);
    if (!row.code) {   // a package-only session has nothing else in it
      for (const a of await lib.select('LibAccess', { session: String(row.id) })) await lib.remove('LibAccess', a.id);
      await lib.remove('LibSession', row.id);
    }
    return out(200, { ok: true });
  }

  // parts = what follows ".../package". ctx: {lib, me, row, role, headers, body, req, now}
  async function handle(method, parts, ctx) {
    try {
      const own = ctx.role === 'owner';
      if (parts.length === 0) {
        if (method === 'GET') return await info(ctx);
        if (method !== 'POST') return err(405, 'method not allowed');
        return own ? await publish(ctx) : err(403, 'Only the owner can do that.');
      }
      if (parts[0] === 'access' && parts.length === 1) return method === 'POST' ? await access(ctx) : err(405, 'method not allowed');
      if (parts[0] === 'remove' && parts.length === 1) {
        if (method !== 'POST') return err(405, 'method not allowed');
        return own ? await remove(ctx) : err(403, 'Only the owner can do that.');
      }
      if (parts[0] === 'versions') {
        if (parts.length === 1) {
          if (method === 'POST') return await saveVersion(ctx);
          if (method !== 'GET') return err(405, 'method not allowed');
          return await info(ctx).then((r) => out(200, { versions: r.body.versions }));
        }
        if (parts.length === 2) return method === 'GET' ? await readVersion({ ...ctx, vid: parts[1] }) : err(405, 'method not allowed');
      }
      return err(404, 'not found');
    } catch (e) {
      if (e instanceof PkgError) return e.res;
      throw e;
    }
  }
  return { mine: async (ctx) => await mine(ctx), create: async (ctx) => { try { return await create(ctx); } catch (e) { if (e instanceof PkgError) return e.res; throw e; } }, handle };
}

module.exports = { makePackages };
