'use strict';
// Session packages (docs/specs/workdrive-sharing.md): a FULL session (recordings, voices, slides, notes, edits) lives in its
// owner's WorkDrive; Greenroom's own sharing (LibAccess) says who may use it. Big files go Mac <-> WorkDrive directly; this server
// only (a) mints short-lived download links with the OWNER's WorkDrive token (kept here, never sent out), (b) keeps small
// "versions" (a saved edit) beside the package, (c) remembers where the package is. Called from library.js (same sign-in and access rules).
//   POST /api/library/packages {key, title, lengthSeconds?}                 -> {id, existing}     (create the record before uploading)
//   POST .../package/begin    {folderId?, totalBytes?}   (owner, Mac)  -> {ok, state}   pending|uploading|ready|canceled|failed -> uploading
//   POST .../package/progress {doneBytes, totalBytes}    (owner, Mac)  -> {ok, state}   uploading only
//   POST .../package/commit   {folderId, size, lengthSeconds, title?, fileCount, files:[{path,id,size,poster?}]}  (owner, Mac) -> {ok, state}
//        uploading -> ready, only after WorkDrive holds the manifest, the main video and the poster with those sizes (package-state.js)
//   POST .../package/cancel   {}                         (owner, Mac)  -> {ok, removed}   a canceled FIRST upload is forgotten (partial folder trashed); an update keeps the live copy
//   POST .../package/fail     {}                         (owner, Mac)  -> {ok, state}
//   GET  .../package                                    -> {package: null | {title, ownerName, updated, size, lengthSeconds, canEdit, ready}, versions}
//   POST .../package/access {paths?}                    -> {files:[{path,size,url}], expiresAt, all?, truncated?}   (anyone with access)
//   GET  .../package/direct                             -> {folderId, dc, grant:{state,message}, folders:{versions,media,renders}, files:[{path,id,size}]}   (owner, Can edit; W166/W167)
//        checks the caller's WorkDrive grant first. Only an owner or an ACTIVE editor gets folders and files (the folders are made with the owner's token and kept on LibPackage); anyone else gets the grant and empty values.
//   POST .../package/versions {name, text}              (owner or can edit) -> {id}
//   GET  .../package/versions, GET .../package/versions/<vid> -> {name, by, at, text}
//   GET  /api/library/packages                          -> {packages: [{id, key, title, ready, size, lengthSeconds, updated, versions, sharedCount}]}   (the caller's own)
//   POST .../package/remove {deleteCopy}                (owner) -> {ok}
//   GET  /api/library/sessions/<id>/preview             -> {kind: export|recording, name, type, size, url, poster?, expiresAt, maybeUnplayable}   (anyone with access; W127)
//   GET  /api/library/sessions/<id>/preview/stream?t=<ticket>   the bytes, through this server with the OWNER's token, Range only (app.js calls stream())
// UNVERIFIED WorkDrive calls (each in ONE function): createDownloadLink (POST links), the children list shape, the upload answer shape.
const R = require('./packages-rules');
const S = require('./package-state');
const { fromOurPage } = require('./auth');
const { makeSessionAccess, normEmail } = require('./session-access');
const { makeCloudCopies } = require('./cloud-copies');
const { WdError } = require('./workdrive');
const { Readable, Transform } = require('node:stream');

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const ID_RE = /^m?[0-9]{1,24}$/;
const num = (v) => Number(v) || 0;
const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');
const WD_TROUBLE = 'Zoho WorkDrive did not answer. Try again.';
const TREE_TTL_MS = 60 * 1000;
const MAX_DOWNLOAD_BYTES = 2500000;
const VERSIONS_PER_HOUR = 30;
const HOUR = 3600000;
const STREAMS_PER_USER = 4;
const STREAMS_TOTAL = 8;           // AppSail has 512 MB: a few pipes at a time, each moving small chunks
const FIRST_BYTE_MS = 15000;       // WorkDrive must start answering within this
const STALL_MS = 30000;            // and must not go quiet for longer than this mid-chunk

class PkgError extends Error { constructor(res) { super('pkg'); this.res = res; } }

function makePackages({ libFor, workdrive, grants = null, fetch = globalThis.fetch, clock = Date.now, env = process.env }) {
  const trees = new Map();       // folderId -> {until, files}
  const versionDirs = new Map(); // folderId -> versions folder id
  const rates = new Map();       // userId -> [ms]
  const live = new Map();        // userId -> streams open now
  let liveTotal = 0;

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
  // The package's three working folders (versions, shared-media, renders), made with the OWNER's token and remembered on LibPackage
  // (versions_id, media_id, renders_id) so editors writing straight to WorkDrive know where to put things. A missing column just means
  // they are looked up (and made once) again next time.
  async function folderNamed(t, folderId, kids, name) {
    const found = kids.find((c) => c.isFolder && c.name === name);
    if (found) return String(found.id);
    const made = await wdJson(t, 'POST', 'files', { data: { attributes: { parent_id: folderId, name }, type: 'files' } });
    const id = made && made.data && made.data.id;
    if (!id) throw new PkgError(err(502, WD_TROUBLE));
    return String(id);
  }
  async function ensureFolders(lib, t, pkg) {
    if (pkg.versions_id && pkg.media_id && pkg.renders_id) return { versions: String(pkg.versions_id), media: String(pkg.media_id), renders: String(pkg.renders_id) };
    const kids = await children(t, pkg.folder_id);
    const f = { versions: await folderNamed(t, pkg.folder_id, kids, 'versions'), media: await folderNamed(t, pkg.folder_id, kids, 'shared-media'), renders: await folderNamed(t, pkg.folder_id, kids, 'renders') };
    versionDirs.set(pkg.folder_id, f.versions);
    await lib.update('LibPackage', pkg.id, { versions_id: f.versions, media_id: f.media, renders_id: f.renders });
    trees.delete(pkg.folder_id);
    return f;
  }
  async function direct({ lib, me, row, grant, req, now }) {
    const pkg = await copiesOf(lib).of(row.id);
    if (!pkg || !S.isLive(pkg)) return err(404, 'There is no cloud copy to edit.', 'no_package');
    let g = { state: 'active', message: '' };
    if (!grant.isOwner) {
      if (!grant.canEdit) return err(403, 'You can view this session but not edit it.');
      if (grants) await grants.check({ lib, sessionId: row.id, email: me.email, req, verify: true });
      g = await makeSessionAccess({ lib }).editFor(row, grant);
    }
    const base = { folderId: String(pkg.folder_id), dc: pkg.dc || '', grant: g };
    if (g.state !== 'active') return out(200, { ...base, folders: { versions: '', media: '', renders: '' }, files: [] });
    const t = await owner(row, req);
    const folders = await ensureFolders(lib, t, pkg);
    trees.delete(pkg.folder_id);
    const files = (await tree(t, pkg.folder_id)).map((f) => ({ path: f.path, id: f.id, size: f.size }));
    return out(200, { ...base, folders, files });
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
  const copiesOf = (lib) => makeCloudCopies({ lib });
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
    await makeSessionAccess({ lib }).seedCrew(s.id, normEmail(me.email), [], me.userId);   // the owner's own access row
    await lib.insert('LibPackage', { session: s.id, owner_id: me.userId, pkg_key: key, title, folder_id: '', dc: '', size: 0, length_s: len, updated: now, created: now, state: 'pending', committed: 0, up_done: 0, up_total: 0, up_at: now, poster_id: '' });
    return out(200, { id: s.id, existing: false, ...(s.stored === 'memory' ? { stored: 'memory' } : {}) });
  }

  // ---- the upload's life (package-state.js is the only thing that decides what may follow what)
  const illegal = () => err(409, 'That upload cannot do that right now.', 'illegal_transition');
  async function dropRow(lib, row, pkg) {
    for (const v of await lib.select('LibVersion', { session: String(row.id) })) await lib.remove('LibVersion', v.id);
    await lib.remove('LibPackage', pkg.id);
    if (!row.code) {   // a package-only session has nothing else in it
      await makeSessionAccess({ lib }).revokeAll(row.id);
      await lib.remove('LibSession', row.id);
    }
  }
  async function lifecycle(event, { lib, me, row, body, headers, req, now }) {
    const g = writeGate(me, headers); if (g) return g;
    const pkg = await copiesOf(lib).of(row.id);
    if (!pkg) return err(404, 'not found');
    const b = body || {};
    const data = { totalBytes: b.totalBytes, doneBytes: b.doneBytes };
    if (event === 'begin' && b.folderId !== undefined && b.folderId !== '') {
      if (!R.isFolderId(b.folderId)) return err(400, 'That is not a WorkDrive folder.');
      data.folderId = b.folderId;
    }
    let r = S.apply(pkg, event, now, data);
    if (!r.ok) return illegal();
    if (event === 'begin' && data.folderId && data.folderId !== pkg.folder_id) {
      const t = await owner(row, req);
      await wdJson(t, 'GET', `files/${data.folderId}`);   // the folder must exist in the owner's WorkDrive
    }
    if (event === 'commit') {
      if (!R.isFolderId(b.folderId)) return err(400, 'That is not a WorkDrive folder.');
      const t = await owner(row, req);
      trees.delete(b.folderId);
      const files = await tree(t, b.folderId);
      const claimed = Array.isArray(b.files) ? b.files.slice(0, 40).map((f) => ({ path: String((f && f.path) || ''), id: String((f && f.id) || ''), size: num(f && f.size), poster: !!(f && f.poster) })) : [];
      const v = S.verifyCommit(claimed, files);
      if (!v.ok) {
        const f = S.apply(pkg, 'fail', now);
        if (f.ok) await lib.update('LibPackage', pkg.id, f.patch);
        return err(409, 'The upload is not complete in WorkDrive yet. ' + v.reason, 'verify_failed');
      }
      r = S.apply(pkg, 'commit', now, { folder_id: b.folderId, dc: t.dc, size: Math.max(0, Math.floor(num(b.size))), length_s: Math.max(0, Math.floor(num(b.lengthSeconds))), poster_id: v.posterId });
      const title = clean(b.title, 80);
      const sessionPatch = {};
      if (title) { r.patch.title = title; sessionPatch.title = title; }
      if (!row.code && r.patch.length_s > 0) sessionPatch.ended = num(row.started) + r.patch.length_s * 1000;
      if (Object.keys(sessionPatch).length) await lib.update('LibSession', row.id, sessionPatch);
      trees.delete(b.folderId);
    }
    if (r.remove) {   // a canceled first upload: nothing complete was ever there
      if (pkg.folder_id) {
        try { const t = await owner(row, req); await wdJson(t, 'PATCH', `files/${pkg.folder_id}`, { data: { attributes: { status: '51' }, type: 'files' } }); } catch (_) { /* best effort: the partial folder may stay in WorkDrive */ }
        trees.delete(pkg.folder_id); versionDirs.delete(pkg.folder_id);
      }
      await dropRow(lib, row, pkg);
      return out(200, { ok: true, removed: true });
    }
    await lib.update('LibPackage', pkg.id, r.patch);
    if (event === 'commit') {   // the copy is ready: working folders, and the editors waiting on it get their WorkDrive access (W166)
      try { await ensureFolders(lib, await owner(row, req), { ...pkg, ...r.patch }); } catch (_) { /* made on the first direct call */ }
      if (grants) { try { await grants.check({ lib, sessionId: row.id, req }); } catch (_) { /* the sweep catches up */ } }
    }
    return out(200, { ok: true, removed: false, state: S.derive({ ...pkg, ...r.patch }, now).state });
  }

  // The caller's own packages (GET /api/library/packages): what the Mac asks to see what it has in the cloud.
  async function mine({ lib, me, now = clock() }) {
    const rows = await lib.select('LibPackage', { owner_id: me.userId });
    const copies = copiesOf(lib);
    const packages = [];
    for (const p of rows) {
      const versions = (await copies.versions(p.session)).length;
      const shared = await makeSessionAccess({ lib }).sharedCount(p.session, me);
      packages.push({ id: String(p.session), ...S.cloudView(p, now, true), title: p.title || '', versions, sharedCount: shared });
    }
    packages.sort((a, b) => b.updated - a.updated);
    return out(200, { packages });
  }

  async function info({ lib, row, grant, now = clock() }) {
    const copies = copiesOf(lib);
    const pkg = await copies.of(row.id);
    if (!pkg) return out(200, { package: null, versions: [] });
    const versions = await copies.versions(row.id);
    versions.sort((a, b) => num(b.saved) - num(a.saved));
    return out(200, {
      package: { title: pkg.title || row.title, ownerName: row.owner_name || '', updated: num(pkg.updated), size: num(pkg.size), lengthSeconds: num(pkg.length_s), canEdit: grant.canEdit, ready: S.isLive(pkg), state: S.derive(pkg, now).state },
      versions: versions.map((v) => ({ id: v.id, name: v.name, by: v.by_name || v.by_email || '', at: num(v.saved), size: num(v.size) })),
    });
  }

  async function access({ lib, row, body, req, now }) {
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return err(404, 'not found');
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

  // ---- web preview (W127 and on): a signed address for the best video, and the proxy that serves it.
  // A ticket's claims say who asked; whether they still may is decided again by session-access.js on every request.
  const hasAccess = async (lib, row, c) => !!(await makeSessionAccess({ lib }).grantFor(row, { userId: c.u, email: c.e }));
  const previewUrl = (id, ticket) => `/api/library/sessions/${encodeURIComponent(id)}/preview/stream?t=${ticket}`;
  async function preview({ lib, me, row, req, now }) {
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return err(404, 'There is no cloud copy to play.', 'no_package');
    const t = await owner(row, req);
    const files = await tree(t, pkg.folder_id);
    const pick = R.pickPreview(files);
    if (!pick) return err(404, 'This cloud copy has no video to play.', 'no_video');
    const claims = { s: String(row.id), u: String(me.userId), e: normEmail(me.email) };
    const ticket = R.signPreview({ ...claims, f: pick.file.id, k: 'v' }, env, now);
    if (!ticket) return err(503, "Previews aren't set up on the server yet.", 'not_configured');
    const poster = R.pickPoster(files);
    const type = R.videoType(pick.file.path);
    return out(200, {
      kind: pick.kind, name: pick.file.path.split('/').pop(), type, size: pick.file.size,
      url: previewUrl(row.id, ticket), ...(poster ? { poster: previewUrl(row.id, R.signPreview({ ...claims, f: poster.id, k: 'p' }, env, now)) } : {}),
      expiresAt: now + R.PREVIEW_TTL_MS, maybeUnplayable: /quicktime/.test(type),
    });
  }
  // One range request of the preview. Returns {status, headers, body (a Readable) | null, done()}; the caller pipes body to the response
  // and calls done() when the response ends or the client goes away. Nothing is buffered: WorkDrive's body is piped through a byte cap.
  async function stream({ sessionId, ticket, range, req }) {
    const bad = (status, error) => ({ status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }, body: Readable.from([JSON.stringify({ error })]), done() {} });
    const now = clock();
    const c = R.verifyPreview(ticket, env, now);
    if (!c || String(c.s) !== String(sessionId) || (c.k !== 'v' && c.k !== 'p')) return bad(403, 'This preview address has run out. Reload the page.');
    const rng = R.previewRange(range);
    if (!rng) return { status: 416, headers: { 'Content-Range': 'bytes */0', 'Cache-Control': 'no-store' }, body: null, done() {} };
    const lib = libFor(req);
    const row = (await lib.select('LibSession', { id: String(sessionId) }))[0];
    if (!row || !(await hasAccess(lib, row, c))) return bad(404, 'not found');   // access is checked again on every request
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return bad(404, 'not found');
    let t;
    try { t = await owner(row, req); } catch (e) { if (e instanceof PkgError) return bad(e.res.status, e.res.body.error); throw e; }
    let files;
    try { files = await tree(t, pkg.folder_id); } catch (e) { if (e instanceof PkgError) return bad(e.res.status, e.res.body.error); throw e; }
    const file = files.find((f) => f.id === String(c.f));
    const type = file && (c.k === 'p' ? R.imageType(file.path) : R.videoType(file.path));
    if (!file || !type) return bad(404, 'not found');
    const mine = live.get(String(c.u)) || 0;
    if (mine >= STREAMS_PER_USER || liveTotal >= STREAMS_TOTAL) return { ...bad(429, 'Too many videos playing at once. Try again in a moment.'), headers: { 'Content-Type': 'application/json', 'Retry-After': '2', 'Cache-Control': 'no-store' } };
    live.set(String(c.u), mine + 1); liveTotal++;
    let released = false;
    const ctl = new AbortController();
    const done = () => { if (released) return; released = true; ctl.abort(); live.set(String(c.u), Math.max(0, (live.get(String(c.u)) || 1) - 1)); liveTotal = Math.max(0, liveTotal - 1); };
    const first = setTimeout(() => ctl.abort(), FIRST_BYTE_MS);
    let up;
    try {
      up = await fetch(`${t.download}/v1/workdrive/download/${file.id}`, { method: 'GET', headers: { Authorization: 'Zoho-oauthtoken ' + t.accessToken, Accept: '*/*', Range: `bytes=${rng.start}-${rng.end}` }, signal: ctl.signal });
    } catch (_) { clearTimeout(first); done(); return bad(502, WD_TROUBLE); }
    clearTimeout(first);
    const cr = /^bytes (\d+)-(\d+)\/(\d+|\*)$/.exec(up.headers && up.headers.get && up.headers.get('content-range') || '');
    const total = cr && cr[3] !== '*' ? Number(cr[3]) : (up.status === 200 ? Number(up.headers.get('content-length')) || file.size : file.size);
    if (up.status === 416) { done(); return { status: 416, headers: { 'Content-Range': `bytes */${total || file.size}`, 'Cache-Control': 'no-store' }, body: null, done() {} }; }
    // WorkDrive that ignores Range answers 200 with everything: fine from the start (we cut it at one chunk), impossible from the middle.
    if (!(up.status === 206 || (up.status === 200 && rng.start === 0)) || !up.body) { done(); return bad(502, WD_TROUBLE); }
    const start = up.status === 206 && cr ? Number(cr[1]) : rng.start;
    const want = Math.min(rng.end - start + 1, R.CHUNK_BYTES, Math.max(0, (total || Infinity) - start));
    let left = want, stall;
    const arm = () => { clearTimeout(stall); stall = setTimeout(() => body.destroy(new Error('stalled')), STALL_MS); };
    const body = new Transform({
      transform(chunk, _enc, cb) {
        if (left === 0) return cb();
        arm();
        if (chunk.length >= left) { this.push(chunk.subarray(0, left)); left = 0; ctl.abort(); clearTimeout(stall); this.push(null); return cb(); }
        left -= chunk.length; cb(null, chunk);
      },
      flush(cb) { clearTimeout(stall); cb(); },
      destroy(e, cb) { clearTimeout(stall); done(); cb(e); },
    });
    const src = typeof up.body.pipe === 'function' ? up.body : Readable.fromWeb(up.body);
    src.on('error', (e) => { if (left > 0) body.destroy(e); }); body.on('close', done); arm();
    src.pipe(body);
    return { status: 206, headers: { 'Content-Type': type, 'Content-Length': want, 'Content-Range': `bytes ${start}-${start + want - 1}/${total || '*'}`, 'Accept-Ranges': 'bytes', 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' }, body, done };
  }


  // ---- list thumbnails: a small, cacheable picture per session (the poster.jpg the Mac put in the package; its id is kept in the row,
  // so a list never walks WorkDrive). Own small path with its own caps: a thumbnail is under 2 MB and never a Range stream.
  const THUMBS_PER_USER = 6, THUMBS_TOTAL = 12;
  let thumbsTotal = 0; const thumbsLive = new Map();
  const thumbUrl = (id, ticket) => `/api/library/sessions/${encodeURIComponent(id)}/thumb?t=${ticket}`;
  // Called by the library list for every session it returns; '' when there is nothing to show.
  function thumbFor({ me, row, pkg, now }) {
    if (!pkg || !S.isLive(pkg) || !pkg.poster_id) return '';
    const t = R.signPreview({ s: String(row.id), u: String(me.userId), e: normEmail(me.email), f: String(pkg.poster_id), k: 't', v: num(pkg.committed) }, env, now, true);
    return t ? thumbUrl(row.id, t) : '';
  }
  async function thumb({ sessionId, ticket, req }) {
    const bad = (status, error) => ({ status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }, body: Readable.from([JSON.stringify({ error })]), done() {} });
    const now = clock();
    const c = R.verifyPreview(ticket, env, now);
    if (!c || c.k !== 't' || String(c.s) !== String(sessionId)) return bad(403, 'This picture address has run out.');
    const lib = libFor(req);
    const row = (await lib.select('LibSession', { id: String(sessionId) }))[0];
    if (!row || !(await hasAccess(lib, row, c))) return bad(404, 'not found');
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg || String(pkg.poster_id) !== String(c.f)) return bad(404, 'not found');
    const mine = thumbsLive.get(String(c.u)) || 0;
    if (mine >= THUMBS_PER_USER || thumbsTotal >= THUMBS_TOTAL) return { ...bad(429, 'Too many pictures at once.'), headers: { 'Content-Type': 'application/json', 'Retry-After': '1', 'Cache-Control': 'no-store' } };
    thumbsLive.set(String(c.u), mine + 1); thumbsTotal++;
    let released = false;
    const done = () => { if (released) return; released = true; thumbsLive.set(String(c.u), Math.max(0, (thumbsLive.get(String(c.u)) || 1) - 1)); thumbsTotal = Math.max(0, thumbsTotal - 1); };
    try {
      const t = await owner(row, req);
      const res = await fetch(`${t.download}/v1/workdrive/download/${pkg.poster_id}`, { method: 'GET', headers: { Authorization: 'Zoho-oauthtoken ' + t.accessToken, Accept: '*/*' }, signal: AbortSignal.timeout(FIRST_BYTE_MS) });
      if (!res.ok) { done(); return bad(502, WD_TROUBLE); }
      const buf = Buffer.from(await res.arrayBuffer());
      done();
      if (!buf.length || buf.length > R.THUMB_MAX_BYTES) return bad(404, 'not found');
      const type = buf[0] === 0x89 ? 'image/png' : 'image/jpeg';
      return { status: 200, headers: { 'Content-Type': type, 'Content-Length': buf.length, 'Cache-Control': 'private, max-age=3000', 'X-Content-Type-Options': 'nosniff' }, body: Readable.from([buf]), done() {} };
    } catch (e) {
      done();
      if (e instanceof PkgError) return bad(e.res.status, e.res.body.error);
      return bad(502, WD_TROUBLE);
    }
  }

  function allowVersion(userId, now) {
    const arr = (rates.get(userId) || []).filter((x) => now - x < HOUR);
    if (arr.length >= VERSIONS_PER_HOUR) { rates.set(userId, arr); return false; }
    arr.push(now); rates.set(userId, arr);
    return true;
  }
  async function saveVersion({ lib, me, row, grant, body, headers, req, now }) {
    const g = writeGate(me, headers); if (g) return g;
    if (!grant.canEdit) return err(403, 'You can view this session but not save changes to it.');
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return err(404, 'not found');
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
    const pkg = await copiesOf(lib).of(row.id);
    if (!pkg) return out(200, { ok: true });
    if (body && body.deleteCopy === true && pkg.folder_id) {
      const t = await owner(row, req);
      try { await wdJson(t, 'PATCH', `files/${pkg.folder_id}`, { data: { attributes: { status: '51' }, type: 'files' } }); } catch (e) {
        if (!(e instanceof PkgError && e.res.status === 404)) throw e;   // already gone from WorkDrive: that is what was wanted
      }
      trees.delete(pkg.folder_id); versionDirs.delete(pkg.folder_id);
    }
    await dropRow(lib, row, pkg);
    return out(200, { ok: true });
  }

  // parts = what follows ".../package". ctx: {lib, me, row, grant, headers, body, req, now}
  async function handle(method, parts, ctx) {
    try {
      const own = ctx.grant.canManagePackage;
      if (parts.length === 0) {
        return method === 'GET' ? await info(ctx) : err(405, 'method not allowed');
      }
      if (S.TRANSITIONS[parts[0]] && parts.length === 1) {
        if (method !== 'POST') return err(405, 'method not allowed');
        return own ? await lifecycle(parts[0], ctx) : err(403, 'Only the owner can do that.');
      }
      if (parts[0] === 'direct' && parts.length === 1) return method === 'GET' ? await direct(ctx) : err(405, 'method not allowed');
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
  // The best video of a session's live cloud copy, with the OWNER's WorkDrive token, for server-side use only (youtube-publish.js streams it
  // to YouTube): {file:{id,path,size}, kind, type, url, headers(range)} or {error: {status, body}}. The token never leaves the server.
  async function videoFor({ lib, row, req }) {
    try {
      const pkg = await copiesOf(lib).live(row.id);
      if (!pkg) return { error: err(404, 'There is no cloud copy to upload.', 'no_package') };
      const t = await owner(row, req);
      const pick = R.pickPreview(await tree(t, pkg.folder_id));
      if (!pick) return { error: err(404, 'This cloud copy has no video to upload.', 'no_video') };
      return { file: pick.file, kind: pick.kind, type: R.videoType(pick.file.path), url: `${t.download}/v1/workdrive/download/${pick.file.id}`, authorization: 'Zoho-oauthtoken ' + t.accessToken };
    } catch (e) { if (e instanceof PkgError) return { error: e.res }; throw e; }
  }
  return { videoFor, preview: async (ctx) => { try { return await preview(ctx); } catch (e) { if (e instanceof PkgError) return e.res; throw e; } }, stream, thumb, thumbFor, mine: async (ctx) => await mine(ctx), create: async (ctx) => { try { return await create(ctx); } catch (e) { if (e instanceof PkgError) return e.res; throw e; } }, handle };
}

module.exports = { makePackages };
