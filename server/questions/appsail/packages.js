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
//   POST .../package/versions {name, text}              (owner or can edit) -> {id}     the old relay (the OWNER's token writes the file); kept one release
//   POST .../package/versions/register {fileId, name, size, media:[{path,id,size}]}   (owner, ACTIVE editor; W168) -> {id, existing}
//        the Mac already wrote the version file into versions/ with its own token; this checks, with the UPLOADER's token, that WorkDrive holds that file in
//        versions/ with that size and every media file (path, id, size), then writes LibVersion (media kept as JSON). 400 wrong_folder, 409 verify_failed.
//   POST/GET /api/library/sessions/<id>/renders ...     renders.js (W169): create, progress, commit, cancel; GET lists them with what plays
//   POST /api/library/sessions/<id>/play {source}       (owner, can edit) -> {ok, play}   source = 'render:<id>' | 'export' | 'recording' | '' (automatic); W170
//   GET  .../package/versions, GET .../package/versions/<vid> -> {name, by, at, text}
//   GET  /api/library/packages                          -> {packages: [{id, key, title, ready, size, lengthSeconds, updated, versions, sharedCount}]}   (the caller's own)
//   POST .../package/remove {deleteCopy}                (owner) -> {ok}
//   GET  /api/library/sessions/<id>/preview[?source=]   -> {kind: render|export|recording, source, name, type, size, url, poster?, expiresAt, maybeUnplayable, render?:{id,by,at}}   (anyone with access; W127, W170)
//        404 code 'deleted': the video was deleted straight in WorkDrive (or on YouTube, with no copy here); gone.js. `cloud.gone` and `youtubeGone` say so in the library.
//        no source: the session's `play` choice, else the latest ready render, else the owner's export, else the recording (packages-rules.js pickPlay)
//   GET  /api/library/sessions/<id>/preview/stream?t=<ticket>   the bytes, through this server with the OWNER's token, Range only (app.js calls stream())
// UNVERIFIED WorkDrive calls (each in ONE function): createDownloadLink (POST links), the children list shape, the upload answer shape.
const R = require('./packages-rules');
const S = require('./package-state');
const { fromOurPage } = require('./auth');
const { makeSessionAccess, normEmail } = require('./session-access');
const { makeCloudCopies } = require('./cloud-copies');
const { WdError } = require('./workdrive');
const CR = require('./connect-rules');
const WDR = require('./workdrive-rules');
const RR = require('./renders-rules');
const TM = require('./timemap-rules');
const LS = require('./library-sync-rules');   // L13 to L24: trashed rows, rev
const { makeRenders } = require('./renders');
const { makeGone } = require('./gone');
const G = require('./gone-rules');
const SR = require('./section-rules');   // sections.md: scoped readers, section clips
const { makeSectionClips } = require('./section-clips');
const { Readable, Transform } = require('node:stream');
const MODES = ['meeting', 'stage', 'record'];   // LibSession.mode, as library.js has it

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
// connect-when-needed.md CW5: a connection problem says WHOSE it is: who 'you' (connect yours) or 'owner' (they have been told); `message` repeats `error`.
const whoErr = (status, message, code, who) => out(status, { error: message, code, who, message });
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

// takesFor(req, row) -> [{no, lengthMs|null}]: the takes the ledger knows (live-truth.md LT17), so the preview can say which take has no video in the cloud.
// sectionsFor(req, row, now) -> the resolved sections of a session (library-sections.js loadSectionData; app.js supplies it with the request's store).
function makePackages({ libFor, workdrive, grants = null, auth = null, sectionsFor = null, takesFor = null, notifyOwner = null, fetch = globalThis.fetch, clock = Date.now, env = process.env,
  // What a second instance (lab.js, docs/specs/lab-web.md) changes; the values here are Greenroom's.
  apiBase = '/api/library',            // where signed addresses point
  previewKey = 'preview-hmac',         // the signing key's name
  streamsPerUser = STREAMS_PER_USER, streamsTotal = STREAMS_TOTAL,   // this instance's own counters
  extraStreamTypes = null,             // {kind: (path) => content type or ''}: more kinds stream() serves than 'v' and 'p'
  visibleFiles = null,                 // async ({files, grant, read}) => files: which of the package's files `access` may name to this caller
  workingFolders = true,               // versions/, shared-media/ and renders/ made at commit
}) {
  const signTicket = (claims, now, bucket = false) => R.signPreview(claims, env, now, bucket, previewKey);
  const readTicket = (ticket, now) => R.verifyPreview(ticket, env, now, previewKey);
  const trees = new Map();       // folderId -> {until, files}
  const versionDirs = new Map(); // folderId -> versions folder id
  const rates = new Map();       // userId -> [ms]
  const live = new Map();        // userId -> streams open now
  let liveTotal = 0;

  // `store`: the saved connection could not be read (not WorkDrive saying no). An upload waits for it instead of failing (youtube-publish.js).
  const wdTrouble = (e) => new PkgError({ ...err(502, WD_TROUBLE), ...(!(e instanceof WdError) || e.code === 'unavailable' ? { store: true } : {}) });
  // ---- WorkDrive, with the owner's token (the token stays in this scope)
  // callerId: who is asking. Not the owner -> the problem is the owner's (who 'owner'); the owner, or no caller named (owner-only routes) -> yours.
  async function owner(row, req, callerId) {
    try { return await workdrive.tokenFor(row.owner_id, req); } catch (e) {
      if (e instanceof WdError && (e.code === 'not_connected' || e.code === 'reconnect')) {
        const theirs = callerId !== undefined && String(callerId) !== String(row.owner_id);
        const theirName = `${row.owner_name || 'The owner'} needs to reconnect WorkDrive in Greenroom.`;
        // Owner-only routes (the Mac) name no caller: the old words stay. The owner on the web is told it is theirs.
        throw new PkgError(theirs ? whoErr(409, theirName, 'owner_not_connected', 'owner') : whoErr(409, callerId === undefined ? theirName : 'Reconnect your WorkDrive in Greenroom to continue.', 'owner_not_connected', 'you'));
      }
      if (e instanceof WdError && e.code === 'not_configured') throw new PkgError(err(503, "WorkDrive isn't set up on the server yet.", 'not_configured'));
      throw wdTrouble(e);
    }
  }
  // A person's OWN WorkDrive token (an editor writing or reading with their own connection). Same errors as owner().
  async function ownTokenOf(userId, req) {
    try { return await workdrive.tokenFor(String(userId), req); } catch (e) {
      if (e instanceof WdError && (e.code === 'not_connected' || e.code === 'reconnect')) throw new PkgError(whoErr(409, 'Connect your WorkDrive in Greenroom to continue.', 'not_connected', 'you'));
      if (e instanceof WdError && e.code === 'not_configured') throw new PkgError(err(503, "WorkDrive isn't set up on the server yet.", 'not_configured'));
      throw wdTrouble(e);
    }
  }
  // CW5: tell the owner their WorkDrive needs reconnecting: one email per session in 24 hours, remembered in OwnerNudge (session, at) and in memory
  // (the memory copy holds when the table is missing). Returns true when the owner has been told (now or within the day).
  const nudged = new Map();   // session -> ms
  async function nudgeOwner(lib, row, me, req) {
    if (!notifyOwner || !row || !row.owner_email) return false;
    const key = String(row.id), now = clock();
    let last = nudged.get(key) || 0, saved = null;
    try { saved = (await lib.select('OwnerNudge', { session: key }))[0] || null; if (saved) last = Math.max(last, Number(saved.at) || 0); } catch (_) { /* the memory copy stands in */ }
    if (!CR.nudgeDue(last, now)) return true;
    nudged.set(key, now);   // set first: two readers at once send one email
    const origin = WDR.originOf((req && req.headers) || {}, env);
    const mail = CR.nudgeMail({ ownerName: row.owner_name, requesterName: me && (me.name || me.email), title: row.title, link: (origin || '') + '/app/account/#connections' });
    try { await notifyOwner({ req, to: row.owner_email, ...mail }); } catch (e) { nudged.delete(key); console.error('owner reconnect mail not sent', e && e.message ? e.message : String(e)); return false; }
    try { if (saved) await lib.update('OwnerNudge', saved.id, { at: now }); else await lib.insert('OwnerNudge', { session: key, at: now }); } catch (_) { /* memory only */ }
    return true;
  }
  // W171: reads use the OWNER's token. Only when it is broken (not connected, needs reconnecting) and the caller is an ACTIVE editor does the
  // caller's own token stand in, and `as` says so (the user id) so a ticket or a job can remember whose token it is. A viewer never gets
  // this (they have no WorkDrive permission), and nobody's token ever serves someone else (stream() holds a self ticket to its owner).
  async function reader(lib, row, who, req) {
    const caller = who && who.me ? who.me.userId : undefined;
    try { return { t: await owner(row, req, caller), as: '' }; } catch (e) {
      const broken = e instanceof PkgError && e.res.body && e.res.body.code === 'owner_not_connected';
      if (!broken) throw e;
      const theirs = caller !== undefined && String(caller) !== String(row.owner_id);
      const told = theirs ? await nudgeOwner(lib, row, who.me, req) : false;   // a viewer too: the owner needs to know, and it is once a day
      if (who && who.grant && who.grant.canEdit && !who.grant.isOwner && (await makeSessionAccess({ lib }).editFor(row, who.grant)).state === 'active') {
        try { return { t: await ownTokenOf(who.me.userId, req), as: String(who.me.userId) }; } catch (own) {
          // The editor's own connection is what is missing: say so (CW5), not the owner's message.
          if (own instanceof PkgError && own.res.body && own.res.body.code === 'not_connected') throw own;
        }
      }
      if (told && e.res.body.who === 'owner') e.res.body.error = e.res.body.message = `${row.owner_name || 'The owner'} needs to reconnect WorkDrive in Greenroom. Greenroom has told them.`;
      throw e;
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

  // ---- a video deleted straight in WorkDrive or on YouTube (gone.js): looked for when a recording is opened
  const gone = makeGone({
    owner: (row, req) => owner(row, req), fetch, clock,
    info: async (t, id) => { const res = await wd(t, 'GET', api(t, `files/${id}`)); let json = null; try { json = await res.json(); } catch (_) { /* unsure */ } return { status: res.status, json }; },
    list: async (t, folderId) => { trees.delete(folderId); return await tree(t, folderId); },
    read: (t, fileId) => downloadText(t, fileId),
  });
  const deleted = () => err(404, G.DELETED, 'deleted');

  // ---- rows
  const copiesOf = (lib) => makeCloudCopies({ lib });
  const writeGate = (me, headers) => (me.deviceId || fromOurPage(headers) ? null : err(403, 'forbidden'));

  async function create({ lib, me, body, headers, now }) {
    const g = writeGate(me, headers); if (g) return g;
    const key = body && body.key;
    if (!R.isKey(key)) return err(400, 'Give the session a key.');
    const title = clean(body.title, 80) || 'Untitled session';
    // The Mac says what kind of session the folder holds; without it a row with no room reads as "record", so a Stage or a meeting was labelled
    // Recording. A row that said the wrong thing is put right by the owner's next call. Its own write: a missing column never stops the copy.
    const mode = MODES.includes(body.mode) ? body.mode : '';
    const setMode = async (row) => { if (mode && row && !row.code && row.mode !== mode) { try { await lib.update('LibSession', row.id, { mode }); } catch (e) { console.error('package mode not saved', e && e.message ? e.message : String(e)); } } };
    const have = (await lib.select('LibPackage', { owner_id: me.userId, pkg_key: key }))[0];
    if (have) {
      if (mode) await setMode((await lib.select('LibSession', { id: String(have.session) }))[0]);
      const t = clean(body.title, 80);
      const srow = t ? (await lib.select('LibSession', { id: String(have.session) }))[0] : null;
      if (t) { await lib.update('LibPackage', have.id, { title: t }); if (!srow || LS.revOf(srow) === 0) await lib.update('LibSession', have.session, { title: t }); }   // a title renamed since stays (L15)
      return out(200, { id: String(have.session), existing: true });
    }
    // The Mac may say when the session happened (a plausible past time), so the web shows a real date and length.
    const at = Math.floor(num(body.started));
    const started = at > 0 && at <= now + HOUR ? at : now;
    const len = Math.max(0, Math.floor(num(body.lengthSeconds)));
    // L16: the copy attaches to the session's own row: the one the Mac names (its own, not in Recently deleted), else the owner's row with this key.
    let target = null;
    const sid = typeof body.sessionId === 'string' || typeof body.sessionId === 'number' ? String(body.sessionId) : '';
    if (sid) {
      if (!ID_RE.test(sid)) return err(404, 'not found');
      const r = (await lib.select('LibSession', { id: sid }))[0];
      if (!r || String(r.owner_id) !== String(me.userId) || LS.isTrashed(r)) return err(404, 'not found');
      target = r;
    } else {
      target = (await lib.select('LibSession', { owner_id: me.userId })).find((r) => r.session_key === 'l:' + key && !LS.isTrashed(r)) || null;
    }
    if (target) {
      await setMode(target);
      const there = await copiesOf(lib).of(target.id);
      if (there) return out(200, { id: String(target.id), existing: true });   // one cloud copy per session
      const ttl = LS.revOf(target) > 0 ? (target.title || title) : title;
      await lib.insert('LibPackage', { session: target.id, owner_id: me.userId, pkg_key: key, title: ttl, folder_id: '', dc: '', size: 0, length_s: len, updated: now, created: now, state: 'pending', committed: 0, up_done: 0, up_total: 0, up_at: now, poster_id: '' });
      return out(200, { id: String(target.id), existing: false, attached: true });
    }
    const s = await lib.insert('LibSession', { code: '', owner_id: me.userId, owner_name: clean(me.name, 80), owner_email: normEmail(me.email), title, started, ended: started + len * 1000, youtube_id: '', crew: '[]' });
    await setMode({ id: s.id, code: '', mode: '' });
    await makeSessionAccess({ lib }).seedCrew(s.id, normEmail(me.email), [], me.userId);   // the owner's own access row
    await lib.insert('LibPackage', { session: s.id, owner_id: me.userId, pkg_key: key, title, folder_id: '', dc: '', size: 0, length_s: len, updated: now, created: now, state: 'pending', committed: 0, up_done: 0, up_total: 0, up_at: now, poster_id: '' });
    return out(200, { id: s.id, existing: false, ...(s.stored === 'memory' ? { stored: 'memory' } : {}) });
  }

  // ---- the upload's life (package-state.js is the only thing that decides what may follow what)
  const illegal = () => err(409, 'That upload cannot do that right now.', 'illegal_transition');
  async function dropRow(lib, row, pkg) {
    for (const v of await lib.select('LibVersion', { session: String(row.id) })) await lib.remove('LibVersion', v.id);
    await lib.remove('LibPackage', pkg.id);
    if (!row.code && !row.session_key) {   // a package-only session has nothing else in it (a roomless Record row has its key: it stays)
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
      let v = S.verifyCommit(claimed, files);
      if (v.ok) {   // every file the manifest names, not only the ones the Mac listed. WorkDrive not handing the manifest over is "try again".
        const manifest = await downloadText(t, files.find((f) => f.path === S.MANIFEST_NAME).id);
        v = S.verifyManifest(manifest, files, v);
      }
      if (!v.ok) {
        const f = S.apply(pkg, 'fail', now);
        if (f.ok) await lib.update('LibPackage', pkg.id, f.patch);
        return err(409, 'The upload is not complete in WorkDrive yet. ' + v.reason, 'verify_failed');
      }
      r = S.apply(pkg, 'commit', now, { folder_id: b.folderId, dc: t.dc, size: Math.max(0, Math.floor(num(b.size))), length_s: Math.max(0, Math.floor(num(b.lengthSeconds))), poster_id: v.posterId });
      const title = clean(b.title, 80);
      const sessionPatch = {};
      if (title) { r.patch.title = title; if (LS.revOf(row) === 0) sessionPatch.title = title; }   // a renamed session keeps its title (L15)
      if (!row.code && r.patch.length_s > 0 && (!row.session_key || !num(row.ended))) sessionPatch.ended = num(row.started) + r.patch.length_s * 1000;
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
    // The copy moves to another folder (at begin; at commit when it replaces a deleted one): the working folders and the editors'
    // permissions were the old one's.
    const moved = !!(pkg.folder_id && r.patch.folder_id && r.patch.folder_id !== pkg.folder_id);
    if (moved) for (const k of ['versions_id', 'media_id', 'renders_id', 'sections_folder']) if (pkg[k]) r.patch[k] = '';
    await lib.update('LibPackage', pkg.id, r.patch);
    if (moved) for (const g2 of await lib.select('LibGrant', { session: String(row.id) })) await lib.update('LibGrant', g2.id, { perm_id: '', state: 'applying', code: '', next_at: 0 });
    if (event === 'commit') {   // the copy is ready: working folders, and the editors waiting on it get their WorkDrive access (W166)
      if (workingFolders) { try { await ensureFolders(lib, await owner(row, req), { ...pkg, ...r.patch }); } catch (_) { /* made on the first direct call */ } }
      if (grants) { try { await grants.check({ lib, sessionId: row.id, req }); } catch (_) { /* the sweep catches up */ } }
    }
    return out(200, { ok: true, removed: false, state: S.derive({ ...pkg, ...r.patch }, now).state });
  }

  // The caller's own packages (GET /api/library/packages): what the Mac asks to see what it has in the cloud.
  async function mine({ lib, me, now = clock(), req }) {
    const rows = await lib.select('LibPackage', { owner_id: me.userId });
    const copies = copiesOf(lib);
    const packages = [];
    for (const p of rows) {
      const versions = (await copies.versions(p.session)).length;
      const shared = await makeSessionAccess({ lib }).sharedCount(p.session, me);
      packages.push({ id: String(p.session), ...S.cloudView(p, now, true), title: p.title || '', versions, sharedCount: shared });
    }
    await gone.recheck({ lib, req, entries: packages.map((x) => ({ out: { cloud: x }, row: async () => (await lib.select('LibSession', { id: x.id }))[0] })) });
    packages.sort((a, b) => b.updated - a.updated);
    return out(200, { packages });
  }

  async function info({ lib, row, grant, now = clock() }) {
    const copies = copiesOf(lib);
    const pkg = await copies.of(row.id);
    if (!pkg) return out(200, { package: null, versions: [] });
    const versions = grant.scoped ? [] : await copies.versions(row.id);   // SC15: a scoped reader never sees the versions
    versions.sort((a, b) => num(b.saved) - num(a.saved));
    return out(200, {
      package: { title: pkg.title || row.title, ownerName: row.owner_name || '', updated: num(pkg.updated), size: num(pkg.size), lengthSeconds: num(pkg.length_s), canEdit: grant.canEdit, ready: S.isLive(pkg), state: S.derive(pkg, now).state },
      versions: versions.map((v) => ({ id: v.id, name: v.name, by: v.by_name || v.by_email || '', at: num(v.saved), size: num(v.size) })),
    });
  }

  const SECTION_ONLY = err(403, 'This session was shared with you in part. Watch it on the web.', 'section_only');
  async function access({ lib, row, grant, body, req, now }) {
    if (grant && grant.scoped) return SECTION_ONLY;   // SC16: no download of the package for a section-scoped reader
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return err(404, 'not found');
    const paths = R.cleanPaths(body && body.paths);
    if (paths === false) return err(400, 'Those file names are not allowed.');
    const t = await owner(row, req);
    const every = await tree(t, pkg.folder_id);
    const files = visibleFiles ? await visibleFiles({ files: every, grant, read: (f) => downloadText(t, f.id) }) : every;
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
  const grantOf = (lib, row, c) => makeSessionAccess({ lib }).grantFor(row, { userId: c.u, email: c.e });
  const hasAccess = async (lib, row, c) => !!(await grantOf(lib, row, c));
  const sectionsOf = async (req, row, now) => { if (!sectionsFor) throw new Error('no sections'); return await sectionsFor(req, row, now); };
  const previewUrl = (id, ticket) => `${apiBase}/sessions/${encodeURIComponent(id)}/preview/stream?t=${ticket}`;
  const rendersOf = async (lib, row, now) => (await lib.select('LibRender', { session: String(row.id) })).map((r) => ({ ...r, state: RR.derive(r, now) }));
  // The time map of the video picked (docs/specs/time-maps.md TM11): a render's own (its row, else its sidecar in renders/), an export's
  // sidecar beside it, the recording's identity. null when there is none: the page then decides by length (rules.js resolveMap).
  async function mapOfPick(t, files, pick, pkg, takeNo = 1, takeLen = null) {
    try {
      // The recording of one take: an identity map on that take's own clock (its length from the ledger when known; take 1 may use the package's length).
      if (pick.kind === 'recording') return takeLen ? TM.identity(takeLen / 1000, takeNo) : (takeNo === 1 ? TM.identity(num(pkg.length_s)) : null);
      if (pick.kind === 'render' && pick.render) { const m = RR.mapOf(pick.render); if (m) return m; }
      const side = TM.findSidecar(files, pick.file.path);
      if (!side || num(side.size) > 200000) return null;
      return TM.clean(await downloadText(t, side.id));
    } catch (_) { return null; }
  }
  // The take numbers of a session: what the ledger knows, else what the package's own videos say.
  const takeNosOf = (ledger, files) => (ledger.length ? ledger.map((t) => t.no) : R.takeVideos(files).map((t) => t.takeNo));
  const ledgerOf = async (req, row) => { if (!takesFor) return []; try { return await takesFor(req, row); } catch (_) { return []; } };
  // Which recording is which take: by the take number in session.json or the name, never by size. One rule for the web player and YouTube.
  async function takeVideosOf(t, files) {
    let meta = null;
    const sj = (files || []).find((f) => f && f.path === 'session.json' && num(f.size) < 200000);
    if (sj) { try { const j = JSON.parse(await downloadText(t, sj.id)); meta = Array.isArray(j.takes) ? j.takes : null; } catch (_) { meta = null; } }
    return R.takeVideos(files, meta);
  }
  async function preview({ lib, me, row, grant, req, now, query = {} }) {
    const pkg = await copiesOf(lib).live(row.id);
    const found = await gone.check({ lib, row, req });
    if (found.cloud || (!pkg && found.youtube)) return deleted();
    if (!pkg) return err(404, 'There is no cloud copy to play.', 'no_package');
    const asked = typeof query.source === 'string' && query.source ? query.source : '';
    const sid = SR.parseSectionSource(asked);
    if (grant.scoped && grant.scope.video === 'part' && !sid) return SECTION_ONLY;   // SC17: only a section clip plays in part mode
    if (sid) return await sectionPreview({ lib, me, row, grant, req, now, sid });
    if (asked && !R.parseSource(asked)) return err(400, 'That is not a video of this session.');
    const rd = await reader(lib, row, { me, grant }, req);
    const files = await tree(rd.t, pkg.folder_id);
    const renders = await rendersOf(lib, row, now);
    const ledgerTakes = await ledgerOf(req, row);
    let pick = asked ? R.resolveSource(asked, files, renders) : R.pickPlay({ files, renders, play: row.play || '', takeNos: takeNosOf(ledgerTakes, files) });
    // LT17: a recording is chosen by its take number, never by size. `take` names it (default: take 1).
    const wantTake = /^[0-9]{1,3}$/.test(String(query.take)) ? Number(query.take) : 0;
    let takeNo = 1, tv = [];
    // SV9: a take that has an automatic video plays that one; the other takes keep theirs.
    const edited = !asked && wantTake ? R.pickTakePlay({ files, renders, play: row.play || '', takeNo: wantTake }) : null;
    if (edited) { pick = edited; takeNo = wantTake; }
    if ((!asked && (!pick || pick.kind === 'recording' || wantTake)) || (asked && pick && pick.kind === 'recording')) {
      tv = await takeVideosOf(rd.t, files);
      const lists = [...new Set([...tv.map((x) => x.takeNo), ...ledgerTakes.map((x) => x.no)])].sort((a, b) => a - b);
      const want = wantTake || (tv.length ? tv[0].takeNo : 1);
      const hit = tv.find((x) => x.takeNo === want);
      const takes = lists.map((no) => ({ no, inCloud: tv.some((x) => x.takeNo === no) }));
      if (wantTake && !asked && !hit && !edited) return { status: 404, body: { error: 'Recording ' + wantTake + ' is only on the host\'s Mac.', code: 'no_take_video', takes } };
      if (!edited && hit && (!pick || pick.kind === 'recording' || wantTake)) { pick = { file: hit.file, kind: 'recording', source: 'recording' }; takeNo = hit.takeNo; }
      else if (pick && pick.kind === 'recording' && tv.length) { /* no number found: the picked file stays */ }
      pick = pick && { ...pick, takes };
    }
    // Never recorded: no video in the folder and no take in the server's ledger. Said plainly, not as a playback problem.
    if (!pick && !asked && !tv.length && !ledgerTakes.length && !(files || []).some((f) => f && R.videoType(f.path)) && !(renders || []).length) return err(404, 'Nothing was recorded in this session.', 'not_recorded');
    if (!pick) return asked ? err(404, 'That video is not in this cloud copy.', 'no_source') : err(404, 'This cloud copy has no video to play.', 'no_video');
    const claims = { s: String(row.id), u: String(me.userId), e: normEmail(me.email), ...(rd.as ? { o: 'self' } : {}) };
    const ticket = signTicket({ ...claims, f: pick.file.id, k: 'v' }, now);
    if (!ticket) return err(503, "Previews aren't set up on the server yet.", 'not_configured');
    const poster = R.pickPoster(files);
    const type = R.videoType(pick.file.path);
    const tl = (ledgerTakes.find((x) => x.no === takeNo) || {}).lengthMs || null;
    const timeMap = await mapOfPick(rd.t, files, pick, pkg, takeNo, tl);
    return out(200, {
      ...(pick.kind === 'recording' || edited ? { takeNo, takes: pick.takes || [{ no: 1, inCloud: true }] } : {}),
      kind: pick.kind, source: pick.source, name: pick.file.path.split('/').pop(), type, size: pick.file.size, timeMap,
      url: previewUrl(row.id, ticket), ...(poster ? { poster: previewUrl(row.id, signTicket({ ...claims, f: poster.id, k: 'p' }, now)) } : {}),
      expiresAt: now + R.PREVIEW_TTL_MS, maybeUnplayable: /quicktime/.test(type),
      ...(pick.render ? { render: { id: String(pick.render.id), by: pick.render.by_name || '', at: Number(pick.render.made) || 0 } } : {}),
    });
  }
  // The clip of one section (sections.md SC17): needs a ready clip cut for the section as it is now. The ticket carries the section (`sc`).
  async function sectionPreview({ lib, me, row, grant, req, now, sid }) {
    if (grant.scoped && !grant.scope.sections.includes(sid)) return SECTION_ONLY;
    let sections;
    try { sections = await sectionsOf(req, row, now); } catch (_) { return err(503, 'That did not work. Try again.'); }
    const s = sections.find((x) => x.id === sid);
    if (!s) return err(404, 'That part is not in this session.', 'no_source');
    const pending = err(404, 'That part is being prepared.', 'clip_pending');
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return err(404, 'There is no cloud copy to play.', 'no_package');
    const clip = SR.freshReady(await lib.select('LibSectionClip', { session: String(row.id), section: sid }), s, now);
    if (!clip) return pending;
    const rd = await reader(lib, row, { me, grant }, req);
    const files = await tree(rd.t, pkg.folder_id);
    const file = files.find((f) => f.id === String(clip.file_id) && R.isSectionPath(f.path) && R.videoType(f.path));
    if (!file) return pending;
    const claims = { s: String(row.id), u: String(me.userId), e: normEmail(me.email), ...(rd.as ? { o: 'self' } : {}), sc: sid };
    const ticket = signTicket({ ...claims, f: file.id, k: 'v' }, now);
    if (!ticket) return err(503, "Previews aren't set up on the server yet.", 'not_configured');
    const type = R.videoType(file.path);
    return out(200, {
      kind: 'section', source: SR.sectionSource(sid), name: file.path.split('/').pop(), type, size: file.size, url: previewUrl(row.id, ticket), expiresAt: now + R.PREVIEW_TTL_MS, maybeUnplayable: /quicktime/.test(type),
      clipStartMs: num(clip.clip_start_ms), startMs: s.startMs, endMs: s.endMs, section: { id: s.id, name: s.name },
      timeMap: TM.section(num(clip.clip_start_ms), s.endMs, s.takeNo),
    });
  }
  // One range request of the preview. Returns {status, headers, body (a Readable) | null, done()}; the caller pipes body to the response
  // and calls done() when the response ends or the client goes away. Nothing is buffered: WorkDrive's body is piped through a byte cap.
  async function stream({ sessionId, ticket, range, req }) {
    const bad = (status, error) => ({ status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }, body: Readable.from([JSON.stringify({ error })]), done() {} });
    const now = clock();
    const c = readTicket(ticket, now);
    const extra = c && extraStreamTypes && Object.hasOwn(extraStreamTypes, c.k) ? extraStreamTypes[c.k] : null;
    if (!c || String(c.s) !== String(sessionId) || (c.k !== 'v' && c.k !== 'p' && !extra)) return bad(403, 'This preview address has run out. Reload the page.');
    const rng = R.previewRange(range);
    if (!rng) return { status: 416, headers: { 'Content-Range': 'bytes */0', 'Cache-Control': 'no-store' }, body: null, done() {} };
    const lib = libFor(req);
    const row = (await lib.select('LibSession', { id: String(sessionId) }))[0];
    const grant = row ? await grantOf(lib, row, c) : null;
    if (!grant) return bad(404, 'not found');   // access is checked again on every request
    // Sections (SC17): the scope and the clip are checked again too. A ticket made before a share was narrowed, or before the section moved, stops here.
    if (c.sc) {
      if (c.k !== 'v' || (grant.scoped && !grant.scope.sections.includes(c.sc))) return bad(403, 'This preview address has run out. Reload the page.');
      try {
        const s = (await sectionsOf(req, row, now)).find((x) => x.id === c.sc);
        const clip = s && SR.freshReady(await lib.select('LibSectionClip', { session: String(row.id), section: c.sc }), s, now);
        if (!clip || String(clip.file_id) !== String(c.f)) return bad(403, 'This preview address has run out. Reload the page.');
      } catch (_) { return bad(503, 'That did not work. Try again.'); }
    } else if (grant.scoped && grant.scope.video === 'part') return bad(403, 'This session was shared with you in part. Watch it on the web.');
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return bad(404, 'not found');
    let t;
    try {
      if (c.o === 'self') {   // this address was made with its person's OWN token: only that person, signed in, may use it (W171)
        const who = auth && await auth.userFor(req);
        if (!who || String(who.userId) !== String(c.u)) return bad(403, 'This preview address is for someone else.');
        t = await ownTokenOf(c.u, req);
      } else t = await owner(row, req);
    } catch (e) { if (e instanceof PkgError) return bad(e.res.status, e.res.body.error); throw e; }
    let files;
    try { files = await tree(t, pkg.folder_id); } catch (e) { if (e instanceof PkgError) return bad(e.res.status, e.res.body.error); throw e; }
    const file = files.find((f) => f.id === String(c.f));
    const type = file && (extra ? extra(file.path) : c.k === 'p' ? R.imageType(file.path) : R.videoType(file.path));
    if (!file || !type || (R.isSectionPath(file.path) !== !!c.sc)) return bad(404, 'not found');
    const mine = live.get(String(c.u)) || 0;
    if (mine >= streamsPerUser || liveTotal >= streamsTotal) return { ...bad(429, 'Too many videos playing at once. Try again in a moment.'), headers: { 'Content-Type': 'application/json', 'Retry-After': '2', 'Cache-Control': 'no-store' } };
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
  const thumbUrl = (id, ticket) => `${apiBase}/sessions/${encodeURIComponent(id)}/thumb?t=${ticket}`;
  // Called by the library list for every session it returns; '' when there is nothing to show.
  function thumbFor({ me, row, pkg, now }) {
    if (!pkg || !S.isLive(pkg) || !pkg.poster_id) return '';
    const t = signTicket({ s: String(row.id), u: String(me.userId), e: normEmail(me.email), f: String(pkg.poster_id), k: 't', v: num(pkg.committed) }, now, true);
    return t ? thumbUrl(row.id, t) : '';
  }
  async function thumb({ sessionId, ticket, req }) {
    const bad = (status, error) => ({ status, headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }, body: Readable.from([JSON.stringify({ error })]), done() {} });
    const now = clock();
    const c = readTicket(ticket, now);
    if (!c || c.k !== 't' || String(c.s) !== String(sessionId)) return bad(403, 'This picture address has run out.');
    const lib = libFor(req);
    const row = (await lib.select('LibSession', { id: String(sessionId) }))[0];
    const grant = row ? await grantOf(lib, row, c) : null;
    if (!grant) return bad(404, 'not found');
    if (grant.scoped && grant.scope.video === 'part') return bad(403, 'This session was shared with you in part. Watch it on the web.');   // the poster is a picture of the whole video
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
  // ---- W168: a version the editor already wrote into versions/ with their own token. We check, with THEIR token, that it is really there.
  async function activeWriter({ lib, row, grant }) {
    if (grant.isOwner) return null;
    if (!grant.canEdit) return err(403, 'You can view this session but not save changes to it.');
    const e = await makeSessionAccess({ lib }).editFor(row, grant);
    return e.state === 'active' ? null : err(403, e.message || 'You cannot save changes to this session yet.', 'not_active');
  }
  const MAX_MEDIA = 200;
  async function registerVersion({ lib, me, row, grant, body, headers, req, now }) {
    const g = writeGate(me, headers); if (g) return g;
    const w = await activeWriter({ lib, row, grant }); if (w) return w;
    const pkg = await copiesOf(lib).live(row.id);
    if (!pkg) return err(404, 'not found');
    const b = body && typeof body === 'object' ? body : {};
    const size = Math.floor(num(b.size));
    if (!R.isFolderId(b.fileId) || !(size > 0)) return err(400, 'Say which file the version is and how big.');
    const rawMedia = b.media === undefined ? [] : b.media;
    if (!Array.isArray(rawMedia) || rawMedia.length > MAX_MEDIA) return err(400, 'Too many media files.');
    const media = [];
    for (const m of rawMedia) {
      if (!m || !R.safePath(m.path) || !R.isFolderId(m.id) || !(Math.floor(num(m.size)) >= 0)) return err(400, 'A media file is not described right.');
      media.push({ path: m.path, id: m.id, size: Math.floor(num(m.size)) });
    }
    const dup = (await lib.select('LibVersion', { session: String(row.id), file_id: b.fileId }))[0];
    if (dup) return out(200, { id: dup.id, existing: true });
    if (!allowVersion(me.userId, now)) return err(429, 'Slow down a little, then try again.');
    const t = await ownTokenOf(me.userId, req);
    const files = await R.flattenTree(pkg.folder_id, (id) => children(t, id));   // fresh, never the cached tree
    const f = files.find((x) => x.id === b.fileId);
    if (!f) return err(409, 'WorkDrive does not hold that version yet.', 'verify_failed');
    if (f.path.split('/').length !== 2 || !f.path.startsWith('versions/')) return err(400, 'That file is not in the versions folder.', 'wrong_folder');
    if (f.size !== size) return err(409, 'WorkDrive holds a different size than you said.', 'size_mismatch');
    for (const m of media) {
      const x = files.find((y) => y.id === m.id && y.path === m.path);
      if (!x) return err(409, 'A media file is not in WorkDrive: ' + m.path, 'verify_failed');
      if (x.size !== m.size) return err(409, 'A media file has a different size in WorkDrive: ' + m.path, 'size_mismatch');
    }
    const name = clean(b.name, 120) || f.path.split('/').pop();
    const v = await lib.insert('LibVersion', { session: String(row.id), name, by_name: clean(me.name, 80), by_email: normEmail(me.email), by_id: me.userId, saved: now, file_id: b.fileId, size, media: JSON.stringify(media) });
    if (v.stored === 'memory') { await lib.remove('LibVersion', v.id); return err(503, "Greenroom can't keep versions yet (the LibVersion table or its media column is missing on the server).", 'not_ready'); }
    await lib.update('LibPackage', pkg.id, { updated: now });
    trees.delete(pkg.folder_id);
    return out(200, { id: v.id, existing: false });
  }

  // ---- W170: which video plays by default (the session's `play`), chosen by the owner or anyone who can edit
  async function setPlay({ lib, me, row, grant, body, headers, req, now }) {
    const g = writeGate(me, headers); if (g) return g;
    if (!grant.canEdit) return err(403, 'Only the owner and people who can edit can choose the video.');
    const raw = body && body.source;
    const source = raw === undefined || raw === null || raw === '' ? '' : raw;
    if (source && !R.parseSource(source)) return err(400, 'That is not a video of this session.');
    if (source) {
      const pkg = await copiesOf(lib).live(row.id);
      if (!pkg) return err(404, 'There is no cloud copy.', 'no_package');
      const rd = await reader(lib, row, { me, grant }, req);
      if (!R.resolveSource(source, await tree(rd.t, pkg.folder_id), await rendersOf(lib, row, now))) return err(404, 'That video is not ready in this cloud copy.', 'no_source');
    }
    await lib.update('LibSession', row.id, { play: source });
    const back = (await lib.select('LibSession', { id: String(row.id) }))[0];
    if (source && (!back || (back.play || '') !== source)) return err(503, "Greenroom can't remember that choice yet (the LibSession table needs a play column).", 'not_ready');
    return out(200, { ok: true, play: source });
  }

  // ---- renders (renders.js keeps the rows; every WorkDrive call it needs is here)
  const renderOps = {
    async rendersFolder({ lib, me, row, grant, req }, pkg) {
      if (pkg.renders_id) return String(pkg.renders_id);
      return (await ensureFolders(lib, (await reader(lib, row, { me, grant }, req)).t, pkg)).renders;   // made with whoever's token reads; a viewer never gets here
    },
    async listFolder({ me, req }, folderId) { return await children(await ownTokenOf(me.userId, req), folderId); },
    async trash({ me, row, req }, fileId) {
      const attempt = async (t) => { await wdJson(t, 'PATCH', `files/${fileId}`, { data: { attributes: { status: '51' }, type: 'files' } }); };
      try { await attempt(await ownTokenOf(me.userId, req)); } catch (e) { await attempt(await owner(row, req)); }
    },
    changed(pkg) { trees.delete(pkg.folder_id); },
  };
  const renders = makeRenders({ ops: renderOps, copiesOf, writeGate, clock });
  // ---- section clips (section-clips.js keeps the rows; the WorkDrive calls are here). The `sections` folder is made with whoever's token reads.
  const clipOps = {
    async sectionsFolder({ lib, me, row, grant, req }, pkg) {
      if (pkg.sections_folder) return String(pkg.sections_folder);
      const t = (await reader(lib, row, { me, grant }, req)).t;
      const id = await folderNamed(t, pkg.folder_id, await children(t, pkg.folder_id), 'sections');
      try { await lib.update('LibPackage', pkg.id, { sections_folder: id }); } catch (_) { /* looked up again next time */ }
      trees.delete(pkg.folder_id);
      return id;
    },
    listFolder: renderOps.listFolder, trash: renderOps.trash, changed: renderOps.changed,
  };
  const sectionClips = makeSectionClips({ ops: clipOps, copiesOf, writeGate, clock });
  // GET .../renders: the list, what is playing, and which sources exist (WorkDrive is asked, with the reader's token; failing that, the list alone).
  async function rendersGet({ lib, me, row, grant, req, now, query = {} }) {
    if (grant.scoped && grant.scope.video === 'part') return out(200, { renders: [], play: '' });   // SC15
    const list = await renders.views({ lib, me, row, grant, now });
    const body = { renders: list, play: row.play || '' };
    try {
      const pkg = await copiesOf(lib).live(row.id);
      if (pkg) {
        const files = await tree((await reader(lib, row, { me, grant }, req)).t, pkg.folder_id);
        const rows = await rendersOf(lib, row, now);
        const nos = takeNosOf(await ledgerOf(req, row), files), want = nos.length > 1 && /^[0-9]{1,3}$/.test(String(query.take)) ? Number(query.take) : 0;
        const pick = want ? R.pickTakePlay({ files, renders: rows, play: row.play || '', takeNo: want }) || { source: 'recording' } : R.pickPlay({ files, renders: rows, play: row.play || '', takeNos: nos });
        body.default = pick ? pick.source : '';
        body.sources = { export: !!R.resolveSource('export', files, rows), recording: !!R.resolveSource('recording', files, rows) };
      }
    } catch (_) { /* the list is still true */ }
    return out(200, body);
  }
  async function handleRenders(method, parts, ctx) {
    try {
      if (parts.length === 0 && method === 'GET') return await rendersGet(ctx);
      return await renders.handle(method, parts, ctx);
    } catch (e) { if (e instanceof PkgError) return e.res; throw e; }
  }
  async function readVersion({ lib, row, grant, vid, req }) {
    if (grant && grant.scoped) return SECTION_ONLY;
    if (!ID_RE.test(vid)) return err(404, 'not found');
    const v = (await lib.select('LibVersion', { id: vid }))[0];
    if (!v || String(v.session) !== String(row.id)) return err(404, 'not found');
    const t = await owner(row, req);
    let media = [];
    try { const m = JSON.parse(v.media || '[]'); if (Array.isArray(m)) media = m; } catch (_) { /* none */ }
    return out(200, { name: v.name, by: v.by_name || v.by_email || '', at: num(v.saved), text: await downloadText(t, v.file_id), media });
  }
  // L17: the cloud copy of a session going away for good: the WorkDrive folder (status 51, same call as remove), then LibPackage, LibVersion, LibRender.
  // Throws when WorkDrive cannot be reached, so the session is kept and the purge tried again.
  async function purgeCopy({ lib, row, req }) {
    const pkg = await copiesOf(lib).of(row.id);
    // Section clips (sections.md): each ready clip is a file of its own in the package's `sections/` folder. They are trashed one by one first, so a clip
    // outside the package folder (or a session whose package row is gone) leaves nothing behind in WorkDrive; the rows go after the WorkDrive calls succeed.
    const clips = await lib.select('LibSectionClip', { session: String(row.id) }).catch(() => []);
    const withFile = clips.filter((c) => c.file_id);
    if (withFile.length) {
      const t = await owner(row, req);
      const seen = new Map();   // folder -> the file ids it holds; a clip's file id came from a Mac, so only one that is really in sections/ is trashed
      for (const c of withFile) {
        const folder = String(c.folder_id || (pkg && pkg.sections_folder) || '');
        if (!folder) continue;
        if (!seen.has(folder)) {
          try { seen.set(folder, new Set((await children(t, folder)).filter((x) => !x.isFolder).map((x) => String(x.id)))); } catch (e) {
            if (!(e instanceof PkgError && e.res.status === 404)) throw e;
            seen.set(folder, new Set());
          }
        }
        if (!seen.get(folder).has(String(c.file_id))) continue;
        try { await wdJson(t, 'PATCH', `files/${c.file_id}`, { data: { attributes: { status: '51' }, type: 'files' } }); } catch (e) {
          if (!(e instanceof PkgError && e.res.status === 404)) throw e;
        }
      }
    }
    if (pkg && pkg.folder_id) {
      const t = await owner(row, req);
      try { await wdJson(t, 'PATCH', `files/${pkg.folder_id}`, { data: { attributes: { status: '51' }, type: 'files' } }); } catch (e) {
        if (!(e instanceof PkgError && e.res.status === 404)) throw e;
      }
      trees.delete(pkg.folder_id); versionDirs.delete(pkg.folder_id);
    }
    for (const c of clips) await lib.remove('LibSectionClip', c.id);
    for (const v of await lib.select('LibVersion', { session: String(row.id) })) await lib.remove('LibVersion', v.id);
    for (const r of await lib.select('LibRender', { session: String(row.id) })) await lib.remove('LibRender', r.id);
    for (const p of await lib.select('LibPackage', { session: String(row.id) })) await lib.remove('LibPackage', p.id);
  }
  // Stop sharing (and delete the cloud copy): people lose access first, then the copy goes. The session stays in the owner's list, without a copy.
  async function remove({ lib, me, row, body, headers, req }) {
    const g = writeGate(me, headers); if (g) return g;
    const pkg = await copiesOf(lib).of(row.id);
    const access = makeSessionAccess({ lib, onChange: grants ? grants.changed(req) : null });
    try {
      for (const a of await lib.select('LibAccess', { session: String(row.id) })) if (a.role !== 'owner') await access.revoke(row, a.email, { by: me.userId });
    } catch (e) {
      console.error('stop sharing: access not removed', e && e.message ? e.message : String(e));
      return err(503, 'Could not stop sharing. Try again.');
    }
    if (!pkg) return out(200, { ok: true });
    if (body && body.deleteCopy === true && pkg.folder_id) {
      const t = await owner(row, req);
      try { await wdJson(t, 'PATCH', `files/${pkg.folder_id}`, { data: { attributes: { status: '51' }, type: 'files' } }); } catch (e) {
        if (!(e instanceof PkgError && e.res.status === 404)) return err(502, 'People can no longer see it. The cloud copy is still in your WorkDrive. Try again.');   // already gone: what was wanted
      }
      trees.delete(pkg.folder_id); versionDirs.delete(pkg.folder_id);
    }
    for (const t of ['LibRender', 'LibSectionClip', 'LibVersion']) for (const r of await lib.select(t, { session: String(row.id) })) await lib.remove(t, r.id);
    await lib.remove('LibPackage', pkg.id);
    // A row made for the copy alone: give it the Mac's key, so saving it to the cloud again finds this row.
    if (!row.code && !row.session_key && pkg.pkg_key) { try { await lib.update('LibSession', row.id, { session_key: 'l:' + pkg.pkg_key }); } catch (e) { console.error('session key not saved', e && e.message ? e.message : String(e)); } }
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
        if (parts.length === 2 && parts[1] === 'register') return method === 'POST' ? await registerVersion(ctx) : err(405, 'method not allowed');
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
  // A session's video for server-side use (youtube-publish.js streams it to YouTube): {file:{id,path,size}, kind, type, url, authorization, source, as, legacySame} or {error: {status, body}}. The token never leaves the server.
  //   source undefined: the old pick (pickPreview: an export, else the recording), for jobs made before sources existed
  //   source '':        what plays by default (the session's play choice, the latest ready render, the owner's export, the recording; W170)
  //   source 'render:<id>' | 'export' | 'recording': exactly that one, or {error 404 no_source}
  // Token (W171): the owner's; when it is broken and `me`+`grant` are an ACTIVE editor, theirs (`as` = their user id). `asUser` (a job that
  // started that way) goes straight to that person's own token.
  async function videoFor({ lib, row, req, source, me = null, grant = null, asUser = '', now = clock() }) {
    try {
      const pkg = await copiesOf(lib).live(row.id);
      if (!pkg) return { error: err(404, 'There is no cloud copy to upload.', 'no_package') };
      const rd = asUser ? { t: await ownTokenOf(asUser, req), as: String(asUser) } : await reader(lib, row, me && grant ? { me, grant } : null, req);
      const files = await tree(rd.t, pkg.folder_id);
      const legacy = R.pickPreview(files);
      let pick;
      if (source === undefined) pick = legacy && { file: legacy.file, kind: legacy.kind, source: legacy.kind };
      else if (source === '') pick = R.pickPlay({ files, renders: await rendersOf(lib, row, now), play: row.play || '', takeNos: takeNosOf(await ledgerOf(req, row), files) });
      else pick = R.resolveSource(source, files, await rendersOf(lib, row, now));
      if (source !== undefined && (pick ? pick.kind === 'recording' : !source)) {   // the recording is take 1, as in the player
        const first = (await takeVideosOf(rd.t, files))[0];
        if (first) pick = { file: first.file, kind: 'recording', source: 'recording' };
      }
      if (!pick) return { error: source ? err(404, 'That video is not in this cloud copy any more.', 'no_source') : err(404, 'This cloud copy has no video to upload.', 'no_video') };
      return { file: pick.file, kind: pick.kind, source: pick.source, as: rd.as, legacySame: !!legacy && legacy.file.id === pick.file.id, type: R.videoType(pick.file.path), url: `${rd.t.download}/v1/workdrive/download/${pick.file.id}`, authorization: 'Zoho-oauthtoken ' + rd.t.accessToken };
    } catch (e) { if (e instanceof PkgError) return { error: e.res }; throw e; }
  }
  // The poster.jpg already in the copy, only when `videoId` is the copy's one video: a picture of another could show
  // what an edit removed. For any-link.js; nothing is uploaded or changed for it.
  async function posterFor({ lib, row, req, videoId }) {
    try {
      const pkg = await copiesOf(lib).live(row.id);
      if (!pkg) return null;
      const rd = await reader(lib, row, null, req);
      const files = await tree(rd.t, pkg.folder_id);
      const poster = R.pickPoster(files);
      const videos = files.filter((f) => R.videoType(f.path));
      if (!poster || Number(poster.size) > R.THUMB_MAX_BYTES || videos.length !== 1 || String(videos[0].id) !== String(videoId)) return null;
      return { type: R.imageType(poster.path), url: `${rd.t.download}/v1/workdrive/download/${poster.id}`, authorization: 'Zoho-oauthtoken ' + rd.t.accessToken };
    } catch (e) { if (e instanceof PkgError) return null; throw e; }
  }
  // The live copy opened for this caller, for a second instance's own readers (lab.js): the same access to WorkDrive as `preview`, and `use`
  // never sees a token. use({files, read(file) -> text, fetchFile(file, signal) -> response, address(file, kind) -> signed stream address}).
  async function openCopy({ lib, me, row, grant, req, now = clock() }, use) {
    try {
      const pkg = await copiesOf(lib).live(row.id);
      const found = await gone.check({ lib, row, req });
      if (found.cloud) return deleted();
      if (!pkg) return err(404, 'There is no cloud copy to play.', 'no_package');
      const rd = await reader(lib, row, { me, grant }, req);
      const files = await tree(rd.t, pkg.folder_id);
      const claims = { s: String(row.id), u: String(me.userId), e: normEmail(me.email), ...(rd.as ? { o: 'self' } : {}) };
      return await use({
        files,
        read: (f) => downloadText(rd.t, f.id),
        fetchFile: (f, signal) => fetch(`${rd.t.download}/v1/workdrive/download/${f.id}`, { method: 'GET', headers: { Authorization: 'Zoho-oauthtoken ' + rd.t.accessToken, Accept: '*/*' }, signal }),
        address: (f, kind) => { const t = signTicket({ ...claims, f: f.id, k: kind }, now); return t ? previewUrl(row.id, t) : ''; },
      });
    } catch (e) { if (e instanceof PkgError) return e.res; throw e; }
  }
  const renderViews = async (ctx) => { try { return await renders.views(ctx); } catch (_) { return []; } };
  async function handleSectionClips(method, parts, ctx) {
    try { return await sectionClips.handle(method, parts, ctx); } catch (e) { if (e instanceof PkgError) return e.res; throw e; }
  }
  return { openCopy, checkGone: gone.check, recheckGone: gone.recheck, videoFor, posterFor, renderViews, renders: handleRenders, sectionClips: handleSectionClips, play: async (ctx) => { try { return await setPlay(ctx); } catch (e) { if (e instanceof PkgError) return e.res; throw e; } }, preview: async (ctx) => { try { return await preview(ctx); } catch (e) { if (e instanceof PkgError) return e.res; throw e; } }, stream, thumb, thumbFor, mine: async (ctx) => await mine(ctx), purgeCopy: async (ctx) => { try { await purgeCopy(ctx); return null; } catch (e) { if (e instanceof PkgError) return e.res; throw e; } }, create: async (ctx) => { try { return await create(ctx); } catch (e) { if (e instanceof PkgError) return e.res; throw e; } }, handle };
}

module.exports = { makePackages };
