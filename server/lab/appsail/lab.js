'use strict';
// Greenroom Lab on the web (docs/specs/lab-web.md): everything under /api/lab/, in Lab's own AppSail app (lab-app.js). Its own four tables
// (lab-lib.js), its own instances of Greenroom's sharing and upload modules (copied here by ../build.sh), its own signing key and stream counters.
//   POST|GET packages                         the Mac's upload, the same requests and answers as /api/library/packages
//   GET sessions[?trashed=1]                  the list
//   GET|PATCH|DELETE sessions/<id>            detail, rename, delete for good from Recently deleted
//   POST sessions/<id>/trash|restore|share|unshare, DELETE sessions/<id>/share/<email>
//   GET sessions/<id>/package, POST .../package/begin|progress|commit|cancel|fail|access
//   GET sessions/<id>/preview, preview/stream, thumb, view, file?path=, heat?take=&device=
// Never log what a recording holds, an email, a token or a title.
const { Readable, Transform } = require('node:stream');
const R = require('./packages-rules');
const { makeRecordingList } = require('./recording-list');
const LR = require('./lab-rules');
const { makeRecordingNotes, markOf } = require('./recording-notes');
const H = require('./lab-heat-rules');
const LS = require('./library-sync-rules');
const SM = require('./share-mail');
const { makeLabLib } = require('./lab-lib');
const { makePackages } = require('./packages');
const { makeSessionAccess, normEmail, canEditRole } = require('./session-access');
const D = require('./lab-drive');
const { makeCloudCopies } = require('./cloud-copies');
const { makeGrants } = require('./grants');
const { stateOf, wordOf } = require('./lifecycle');
const { fromOurPage } = require('./auth');
const { originOf } = require('./sessions');
const { mayUseLabs, labDomains } = require('./lab-who');

const API = '/api/lab';
const PAGE = '/session/';   // on Lab's own address (LAB_ORIGIN)
const KEY = 'lab-preview-hmac';
// A Lab page plays up to five things at once (screen, camera, mic, computer sound, control room) and a track for each crew voice (CR48, up to
// seventeen, though a test has a few), so one person may hold twelve. The instance has
// 512 MB (app-config.json) and a stream is a backpressured pipe holding a few hundred KB, so twenty-four, with the data files below, stay far inside
// it. Lab is its own app, so none of this is counted against Greenroom's streams.
const STREAMS_PER_USER = 12;
const STREAMS_TOTAL = 24;
const FILES_PER_USER = 8;          // data files are fetched several at once, and are small
const FILES_TOTAL = 16;
const CLEANING_TOTAL = 2;          // a log being cleaned is held whole in memory (MAX_LOG_BYTES each)
const HEAT_PER_USER = 2;           // a heatmap holds several data files in memory while it is worked out
const HEAT_TOTAL = 3;
const FILE_MS = 60000;
const HOUR = 3600000;
const GRANTS_EVERY_MS = 10 * 60 * 1000;
const STEPS = new Set(['begin', 'progress', 'commit', 'cancel', 'fail', 'access']);   // Lab has no saved versions, renders or sections
const ID_RE = /^m?[0-9]{1,24}$/;
const WD_TROUBLE = 'Zoho WorkDrive did not answer. Try again.';

const num = (v) => Number(v) || 0;
const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');
const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const failed = (e) => { console.error('lab error', e && e.message ? e.message : String(e)); return err(503, 'That did not work. Try again.'); };
// The address people open: LAB_ORIGIN, else the request's own host.
const addressOf = (env) => (req) => String(env.LAB_ORIGIN || '').replace(/\/+$/, '') || originOf(req);
const manifestOf = async (files, read) => {
  const f = files.find((x) => x.path === LR.MANIFEST);
  if (!f || num(f.size) > LR.MAX_MANIFEST_BYTES) return null;
  try { return JSON.parse((await read(f)).replace(/^\uFEFF/, '')); } catch (e) { if (e instanceof SyntaxError) return null; throw e; }
};

function makeLab({ auth, libFor, workdrive, env = process.env, fetch = globalThis.fetch, clock = Date.now, deliver = null, mailFrom = () => env.MAIL_FROM || '', origin = addressOf(env), notifyOwner = null, live = null }) {
  const recordings = makeRecordingList({ live, clock });
  const notes = makeRecordingNotes({ workdrive, fetch, clock });
  const labLib = (req) => makeLabLib(libFor(req));
  const grants = makeGrants({ libFor: labLib, tokenFor: (userId, req) => workdrive.tokenFor(userId, req), fetch, clock });
  const packages = makePackages({
    libFor: labLib, workdrive, grants, auth, notifyOwner, fetch, clock, env,
    apiBase: API, previewKey: KEY, streamsPerUser: STREAMS_PER_USER, streamsTotal: STREAMS_TOTAL, workingFolders: false,
    extraStreamTypes: { a: (path) => (/\.m4a$/i.test(path) ? 'audio/mp4' : '') },
    visibleFiles: async ({ files, grant, read }) => (grant.canEdit ? files.filter((f) => !LR.hidden(f.path)) : LR.viewerFiles(files, await manifestOf(files, read))),
  });
  const cids = LS.makeCidCache();
  const rowOf = async (lib, id) => (await lib.select('LibSession', { id: String(id) }))[0] || null;
  const writeGate = (me, headers) => (me.deviceId || fromOurPage(headers) ? null : err(403, 'forbidden'));
  const accessOf = (lib, req) => makeSessionAccess({ lib, onChange: grants.changed(req) });

  // ---- the list and one recording
  function summary(row, mine, role, now) {
    const state = stateOf(row, now);
    return {
      id: row.id, state, stateWord: wordOf(state), title: row.title || 'Untitled session', started: num(row.started), ended: num(row.ended), mode: 'record', rev: LS.revOf(row),
      ...(mine && LS.isTrashed(row) ? LS.trashedView(row) : {}),
      owner: { name: row.owner_name || row.owner_email || '' }, mine, role,
    };
  }
  // The rows this person owns or was sent (and may still see).
  async function theirs({ lib, access, me }) {
    const rows = (await lib.select('LibSession', { owner_id: me.userId })).filter((r) => !LS.isTrashed(r)).map((row) => ({ row, role: 'owner' }));
    for (const g of await access.grantedTo(me)) {
      if (!ID_RE.test(String(g.session)) || rows.some((x) => String(x.row.id) === String(g.session))) continue;
      const row = await rowOf(lib, g.session);
      if (row && !LS.isTrashed(row)) rows.push({ row, role: g.role });
    }
    return rows;
  }
  async function decorate({ lib, access, me, row, role, now, req }) {
    const mine = role === 'owner', canEdit = canEditRole(role);
    const copies = makeCloudCopies({ lib, thumbFor: packages.thumbFor });
    const v = await copies.view(row, { mine, me, now, canEdit });
    const pkg = v.cloud ? await copies.of(row.id) : null;
    const base = summary(row, mine, role, now);
    const length = num(v.cloud && v.cloud.lengthSeconds) || Math.max(0, Math.round((base.ended - base.started) / 1000)) || 0;
    const upload = v.hasPackage ? null : await recordings.upload(req, pkg);
    return {
      ...base, ...(length ? { length } : {}), ...await recordings.about(req, pkg, { search: mine }), ...(upload ? { upload } : {}), hasPackage: v.hasPackage, canEdit, edit: await access.editFor(row, { role, email: me.email }),
      ...(v.cloud ? { cloud: v.cloud } : {}), ...(mine ? { sharedCount: await access.sharedCount(row.id, me) } : {}),
    };
  }
  async function list({ lib, access, me, now, req }) {
    const found = await theirs({ lib, access, me });
    const sessions = [];
    for (const f of found) sessions.push(await decorate({ lib, access, me, row: f.row, role: f.role, now, req }));
    await packages.recheckGone({ lib, req, entries: sessions.map((s, i) => ({ out: s, row: () => found[i].row })) });
    sessions.sort((a, b) => b.started - a.started);
    // Apart from `sessions`, so that a page or an app that does not know of them never offers to open one.
    let waiting = [];
    try { waiting = await recordings.waiting({ lib, req, me }); } catch (e) { console.error('lab waiting list failed', e && e.code ? e.code : 'unknown'); }
    return out(200, { sessions, waiting });
  }
  // Only what a page that already has the list is waiting for (API-live.md "The list of recordings").
  async function onWay({ lib, access, me, now, req }, ids) {
    const sessions = [];
    for (const id of [...new Set(String(ids).split(',').filter((x) => ID_RE.test(x)))].slice(0, 30)) {
      const row = await rowOf(lib, id);
      const grant = row && !LS.isTrashed(row) ? await access.grantFor(row, me) : null;
      if (grant) sessions.push(await decorate({ lib, access, me, row, role: grant.role, now, req }));
    }
    let waiting = [];
    try { waiting = await recordings.waiting({ lib, req, me }); } catch (e) { console.error('lab waiting list failed', e && e.code ? e.code : 'unknown'); }
    return out(200, { sessions, waiting });
  }
  async function listTrashed({ lib, me, req, now }) {
    const trashedOf = async () => (await lib.select('LibSession', { owner_id: me.userId })).filter((r) => LS.isTrashed(r));
    let rows = await trashedOf();
    if (await purgeDueOf({ lib, rows, req, now })) rows = await trashedOf();
    rows.sort((a, b) => LS.trashedAt(b.trashed) - LS.trashedAt(a.trashed));
    return out(200, { sessions: rows.map((r) => summary(r, true, 'owner', now)) });
  }
  async function detail({ lib, access, me, row, grant, now, req }) {
    await packages.checkGone({ lib, row, req });
    const session = { ...await decorate({ lib, access, me, row, role: grant.role, now, req }), you: { role: grant.role } };
    const body = { session, canShare: grant.canShare };
    if (grant.canShare) body.people = await access.people(row, me);
    if (grant.isOwner) { const gone = await access.pendingRemovals(row); if (gone.length) body.pendingRemovals = gone; }
    return out(200, body);
  }

  // ---- rename, Recently deleted, delete for good
  const tryUpdate = async (lib, id, patch) => { try { await lib.update('LibSession', id, patch); } catch (e) { console.error('lab column not saved', e && e.message ? e.message : String(e)); } };
  const bump = async (lib, row, now) => { const rev = LS.revOf(row) + 1; await tryUpdate(lib, row.id, { rev }); await tryUpdate(lib, row.id, { updated: now }); return rev; };
  const notReady = () => err(503, "Lab's cloud isn't ready on the server yet.", 'not_ready');
  const grantsFollow = async (req, row) => { try { await grants.changed(req)(String(row.id), null); } catch (_) { /* the sweep tries again */ } };

  async function rename({ lib, row, grant, body, now }) {
    if (!grant.canEdit) return err(403, 'Only the owner and people who can edit can rename a session.');
    if (LS.isTrashed(row)) return err(404, 'not found');
    const title = clean(body.title, 80);
    if (!title) return err(400, 'Give the session a name.');
    const c = LS.revCheck(row, body.baseRev);
    if (!c.ok) return out(409, { error: 'conflict', title: row.title || 'Untitled session', rev: c.rev });
    await lib.update('LibSession', row.id, { title });
    return out(200, { id: String(row.id), title, rev: await bump(lib, row, now) });
  }
  async function trash({ lib, me, row, req, now }) {
    if (String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can delete a session.');
    if (LS.isTrashed(row)) return out(200, { id: String(row.id), ...LS.trashedView(row), rev: LS.revOf(row) });
    let stored = false;
    // The column may be text or a date-time (library.js writes the same way).
    for (const v of [now, new Date(now).toISOString(), new Date(now).toISOString().replace('T', ' ').replace('Z', '').replace('.', ':')]) {
      try { await lib.update('LibSession', row.id, { trashed: v }); } catch (_) { continue; }
      if (LS.isTrashed(await rowOf(lib, row.id))) { stored = true; break; }
    }
    if (!stored) return notReady();
    const rev = await bump(lib, row, now);
    await grantsFollow(req, row);
    return out(200, { id: String(row.id), ...LS.trashedView(await rowOf(lib, row.id)), rev });
  }
  async function restore({ lib, me, row, req, now }) {
    if (String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can restore a session.');
    if (!LS.isTrashed(row)) return out(200, { id: String(row.id), rev: LS.revOf(row) });
    await lib.update('LibSession', row.id, { trashed: null });
    if (LS.isTrashed(await rowOf(lib, row.id))) { await lib.update('LibSession', row.id, { trashed: '' }); if (LS.isTrashed(await rowOf(lib, row.id))) return notReady(); }
    await grantsFollow(req, row);
    return out(200, { id: String(row.id), rev: await bump(lib, row, now) });
  }
  // People first, then the copy in WorkDrive (it can fail: then the rows stay and the purge is tried again), then the rows.
  async function purgeRow({ lib, row, req }) {
    const access = accessOf(lib, req);
    for (const a of await lib.select('LibAccess', { session: String(row.id) })) if (a.role !== 'owner') await access.revoke(row, a.email);
    const pkg = (await lib.select('LibPackage', { session: String(row.id) }))[0];
    // CR52: its chat is not in its folder, so it goes first and on its own.
    try { if (live && live.dropChat) await live.dropChat(req, pkg); } catch (e) {
      console.error('lab chat not removed', e && e.code ? e.code : 'unknown');
      return err(503, 'The cloud copy could not be removed yet. Try again.');
    }
    const bad = await packages.purgeCopy({ lib, row, req });
    if (bad) return bad;
    try { await recordings.forget(req, pkg); } catch (e) { console.error('lab recording not forgotten', e && e.code ? e.code : 'unknown'); }
    for (const a of await lib.select('LibAccess', { session: String(row.id) })) await lib.remove('LibAccess', a.id);
    for (const g of await lib.select('LibGrant', { session: String(row.id) })) await lib.remove('LibGrant', g.id);
    await lib.remove('LibSession', row.id);
    return null;
  }
  async function purgeNow({ lib, me, row, req }) {
    if (String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can delete a session for good.');
    if (!LS.isTrashed(row)) return err(409, 'not_trashed');
    const bad = await purgeRow({ lib, row, req });
    return bad && bad.status >= 400 ? err(503, 'The cloud copy could not be removed yet. Try again.') : out(200, { ok: true, id: String(row.id) });
  }
  async function purgeDueOf({ lib, rows, req, now, max = 5 }) {
    let n = 0;
    for (const r of rows) {
      if (n >= max) break;
      if (!LS.purgeDue(r, now)) continue;
      n++;
      try { await purgeRow({ lib, row: r, req }); } catch (e) { console.error('lab purge failed', e && e.message ? e.message : String(e)); }
    }
    return n;
  }
  let lastPurge = 0, purging = false, lastGrants = 0;
  async function purge(req, max) {
    if (purging) return 0;
    purging = true; lastPurge = clock();
    try {
      // CR42: words whose recording is safely in WorkDrive leave the session logs.
      if (live && live.sweepWords) await live.sweepWords(req).catch((e) => console.error('lab words sweep failed', e && (e.code || e.name)));
      const lib = labLib(req); return await purgeDueOf({ lib, rows: (await lib.select('LibSession', {})).filter((r) => LS.isTrashed(r)), req, now: clock(), max }); } finally { purging = false; }
  }
  // Rides on any request, like Greenroom's own sweeps: the trash hourly, the edit grants every ten minutes.
  async function sweep(req) {
    if (clock() - lastPurge >= HOUR) await purge(req, 10);
    if (clock() - lastGrants >= GRANTS_EVERY_MS) await sweepGrants(req);
  }
  // People connect WorkDrive on Greenroom's address, which tells this app nothing: an editor who was waiting for that is looked for here.
  async function connected(req) {
    const lib = labLib(req);
    let n = 0;
    for (const g of await lib.select('LibGrant', { state: 'needs_connect' })) {
      if (n >= 20) break;
      if (!(await D.connectedByEmail(lib, g.email))) continue;
      n++;
      await grants.check({ lib, sessionId: g.session, email: g.email, req });
    }
  }
  async function sweepGrants(req) { lastGrants = clock(); await connected(req); await grants.sweep(req); }
  // The scheduled purge (lab-app.js /api/internal/lab-purge).
  async function sweepNow(req) { const purged = await purge(req, 25); await sweepGrants(req); return purged; }

  // ---- what the Lab page plays and reads (LW5, LW6)
  // The first note added to a recording makes its file: a listing from a moment before does not have it yet.
  async function withNotes(ctx, files, json) {
    if (!json || json.notes !== 'notes.jsonl' || files.some((f) => f.path === 'notes.jsonl')) return files;
    const pkg = await makeCloudCopies({ lib: ctx.lib }).live(ctx.row.id);
    return pkg ? files.concat(await notes.missing(ctx.row.owner_id, pkg.folder_id, ctx.req)) : files;
  }
  // A note added to, or deleted from, the finished recording (LW12).
  async function writeNote(ctx, noteId) {
    const pkg = await makeCloudCopies({ lib: ctx.lib }).live(ctx.row.id);
    if (!pkg || !pkg.folder_id) return err(404, 'Nothing is uploaded yet.', 'no_package');
    // Asked of the row itself: an access token may still be at hand after the owner disconnected.
    if (ctx.grant.canEdit && !(await D.connected(ctx.lib, ctx.row.owner_id))) return err(409, 'The owner of this recording has to connect WorkDrive again before notes can be saved.', 'host_workdrive');
    const x = { req: ctx.req, lib: ctx.lib, row: ctx.row, pkg, me: ctx.me, grant: ctx.grant };
    return noteId === null ? notes.add(x, ctx.body) : notes.remove(x, noteId);
  }
  async function view(ctx) {
    return packages.openCopy(ctx, async ({ files: listed, read, address }) => {
      const json = await manifestOf(listed, read);
      const files = await withNotes(ctx, listed, json);
      const plan = LR.parse(json, files);
      if (!plan) return err(404, 'This recording has nothing to show here yet.', 'no_view');
      const isPrivate = ctx.grant.canEdit ? () => false : LR.restricted(json);
      let unsigned = false;
      const media = (f, kind, extra = {}) => {
        if (!f || isPrivate(f.path)) return undefined;
        const url = address(f, kind);
        if (!url) unsigned = true;
        return { url, type: kind === 'a' ? 'audio/mp4' : R.videoType(f.path), ...extra };
      };
      const data = (f) => (f && !isPrivate(f.path) ? { url: `${API}/sessions/${encodeURIComponent(ctx.row.id)}/file?path=${encodeURIComponent(f.path)}` } : undefined);
      const soundOf = (s) => (s ? media(s.file, 'a', { offset: s.offset }) : undefined);
      // JSON leaves out whatever is undefined: a missing thing is left out, never null.
      const takes = plan.takes.map((t) => ({
        no: t.no, name: t.name, seconds: t.seconds, log: data(t.log), transcript: data(t.transcript), controlRoom: soundOf(t.controlRoom),
        voices: t.voices && t.voices.map((v) => { const m = soundOf(v); return m && { name: v.name, ...m }; }).filter(Boolean),
        devices: t.devices.map((d) => {
          const kept = Object.fromEntries(Object.entries(d.data || {}).map(([k, f]) => [k, data(f)]).filter(([, v]) => v));
          return { name: d.name, screen: media(d.screen, 'v'), camera: media(d.camera, 'v'), mic: soundOf(d.mic), sound: soundOf(d.sound), data: Object.keys(kept).length ? kept : undefined, tasks: d.tasks };
        }),
      }));
      if (unsigned) return err(503, "Previews aren't set up on the server yet.", 'not_configured');
      return out(200, JSON.parse(JSON.stringify({ takes, notes: data(plan.notes), canEdit: ctx.grant.canEdit, you: markOf(ctx.row.id, ctx.me.userId) })));
    });
  }

  const open = new Map();   // userId -> data files open now
  let openTotal = 0, cleaning = 0;
  const busy = () => ({ status: 429, headers: { 'Content-Type': 'application/json', 'Retry-After': '1', 'Cache-Control': 'no-store' }, body: Readable.from([JSON.stringify({ error: 'Too many files at once. Try again in a moment.' })]), done() {}, stream: true });
  // One data file named by lab-web.json, from the owner's WorkDrive: {stream, status, headers, body, done} or an ordinary {status, body}.
  async function file(ctx, path) {
    return packages.openCopy(ctx, async ({ files: listed, read, fetchFile }) => {
      const json = await manifestOf(listed, read);
      const files = path === 'notes.jsonl' ? await withNotes(ctx, listed, json) : listed;
      const plan = LR.parse(json, files);
      const f = plan && typeof path === 'string' && LR.named(plan).get(path.normalize('NFC'));
      if (!f) return err(404, 'not found');
      if (!ctx.grant.canEdit && LR.restricted(json)(f.path)) return err(403, 'Only the owner and people who can edit can see this.', 'restricted');
      if (num(f.size) > LR.MAX_FILE_BYTES) return err(413, 'That file is too large to open here.');
      const strip = !ctx.grant.canEdit && LR.logs(json)(f.path);
      if (strip && num(f.size) > LR.MAX_LOG_BYTES) return err(413, 'That file is too large to open here.');
      const who = String(ctx.me.userId), mine = open.get(who) || 0;
      if (mine >= FILES_PER_USER || openTotal >= FILES_TOTAL || (strip && cleaning >= CLEANING_TOTAL)) return busy();
      open.set(who, mine + 1); openTotal++; if (strip) cleaning++;
      const ctl = new AbortController(), timer = setTimeout(() => ctl.abort(), FILE_MS);
      let released = false;
      const done = () => {
        if (released) return;
        released = true; clearTimeout(timer); ctl.abort();
        open.set(who, Math.max(0, (open.get(who) || 1) - 1)); openTotal = Math.max(0, openTotal - 1); if (strip) cleaning = Math.max(0, cleaning - 1);
      };
      const lines = /\.jsonl$/i.test(f.path);
      const headers = { 'Content-Type': lines ? 'application/x-ndjson' : 'application/json', 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' };
      let up;
      try { up = await fetchFile(f, ctl.signal); } catch (_) { done(); return err(502, WD_TROUBLE); }
      if (!up.ok || !up.body) { done(); return err(502, WD_TROUBLE); }
      const src = typeof up.body.pipe === 'function' ? up.body : Readable.fromWeb(up.body);
      // Never more than the limit, whatever size the folder listing claimed.
      let seen = 0;
      const limit = strip ? LR.MAX_LOG_BYTES : LR.MAX_FILE_BYTES;
      const body = new Transform({
        transform(chunk, _enc, cb) { seen += chunk.length; if (seen > limit) return cb(new Error('too large')); cb(null, chunk); },
        destroy(e, cb) { done(); cb(e); },
      });
      src.on('error', (e) => body.destroy(e));
      body.on('close', done);
      if (!strip) { src.pipe(body); return { status: 200, headers, body, done, stream: true }; }
      try {
        const parts = [];
        src.pipe(body);
        for await (const chunk of body) parts.push(chunk);
        const text = LR.cleanLog(Buffer.concat(parts).toString('utf8'), lines);
        if (text === null) return err(404, 'That file cannot be read.');
        const buf = Buffer.from(text, 'utf8');
        return { status: 200, headers: { ...headers, 'Content-Length': buf.length }, body: Readable.from([buf]), done() {}, stream: true };
      } catch (_) { return err(502, WD_TROUBLE); } finally { done(); }
    });
  }

  // ---- the heatmaps (LW8): for everyone who may view, worked out here from files a view-only person may not read. Only what
  // lab-heat-rules.js builds leaves; nothing of a file is logged or passed on.
  const heating = new Map();   // userId -> heatmaps being worked out now
  let heatTotal = 0;
  const TOO_BIG = 'That file is too large to open here.';
  // A data file's text, never more than the limit whatever size the folder listing claimed. {text} or {res}.
  async function textOf(f, fetchFile, signal) {
    try { return await readText(f, fetchFile, signal); } catch (_) { return { res: err(502, WD_TROUBLE) }; }
  }
  async function readText(f, fetchFile, signal) {
    if (num(f.size) > LR.MAX_FILE_BYTES) return { res: err(413, TOO_BIG) };
    const up = await fetchFile(f, signal);
    if (!up.ok || !up.body) return { res: err(502, WD_TROUBLE) };
    const parts = [];
    let seen = 0;
    for await (const chunk of up.body) {
      seen += chunk.length;
      if (seen > LR.MAX_FILE_BYTES) return { res: err(413, TOO_BIG) };
      parts.push(Buffer.from(chunk));
    }
    return { text: Buffer.concat(parts).toString('utf8') };
  }
  async function heat(ctx) {
    const { take, device } = ctx.query;
    if (!/^[0-9]{1,3}$/.test(String(take)) || !/^[0-9]{1,2}$/.test(String(device))) return err(404, 'not found');
    const answer = (body) => ({ status: 200, body, headers: { 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' } });
    return packages.openCopy(ctx, async ({ files, read, fetchFile }) => {
      const plan = LR.parse(await manifestOf(files, read), files);
      if (!plan) return err(404, 'This recording has nothing to show here yet.', 'no_view');
      const t = plan.takes.find((x) => x.no === Number(take));
      const d = t && t.devices[Number(device)];
      if (!d) return err(404, 'not found');
      if (!d.screen) return answer(H.empty());   // no screen picture (hidden, or none): nothing to lay a map on
      const who = String(ctx.me.userId), mine = heating.get(who) || 0;
      if (mine >= HEAT_PER_USER || heatTotal >= HEAT_TOTAL) return { status: 429, body: { error: 'Too many files at once. Try again in a moment.' }, headers: { 'Retry-After': '1' } };
      heating.set(who, mine + 1); heatTotal++;
      const ctl = new AbortController(), timer = setTimeout(() => ctl.abort(), FILE_MS);
      try {
        const data = d.data || {};
        const texts = {};
        for (const [key, f] of [['pointer', data.pointer], ['web', data.web], ['activity', data.activity], ['log', t.log], ['session', files.find((x) => x.path === 'lab-session.json')]]) {
          if (!f) continue;
          // A log or session file too large to read only leaves `inputOff` unsaid; the others would make the map say something untrue.
          const got = await textOf(f, fetchFile, ctl.signal);
          if (got.res && !(got.res.status === 413 && (key === 'log' || key === 'session'))) return got.res;
          texts[key] = got.text;
        }
        // The clicks of a take whose pointer log has none are in events.json.
        if (data.events && !H.pointerOf(texts.pointer).clicks.length) {
          const got = await textOf(data.events, fetchFile, ctl.signal);
          if (got.res) return got.res;
          texts.events = got.text;
        }
        return answer(H.heat({ ...texts, device: d.name, seconds: t.seconds }));
      } finally {
        clearTimeout(timer); ctl.abort();
        heating.set(who, Math.max(0, (heating.get(who) || 1) - 1)); heatTotal = Math.max(0, heatTotal - 1);
      }
    });
  }

  // ---- the routes
  // In Recently deleted: nothing is added to it, by upload or by invitation, and the answer says why. It is not "no access": the Mac and
  // the page can tell the two apart.
  const trashed = () => err(409, 'This recording is in Recently deleted on the web. Restore it there, or delete it for good.', 'trashed');
  // Would this upload land in a recording of the person's own that is in Recently deleted?
  async function trashedCopy({ lib, me, key }) {
    if (!R.isKey(key)) return false;
    const have = (await lib.select('LibPackage', { owner_id: me.userId, pkg_key: key }))[0];
    const row = have && await rowOf(lib, have.session);
    return !!row && LS.isTrashed(row);
  }
  // What the Mac has in the cloud. A trashed one is left out, so Lab forgets its copy.
  async function mine({ lib, me, now, req }) {
    const r = await packages.mine({ lib, me, now, req });
    if (r.status !== 200) return r;
    const gone = new Set((await lib.select('LibSession', { owner_id: me.userId })).filter((x) => LS.isTrashed(x)).map((x) => String(x.id)));
    return out(200, { packages: r.body.packages.filter((p) => !gone.has(p.id)) });
  }

  async function share({ lib, access, me, row, grant, body, req }) {
    const email = normEmail(body.email);
    const had = !!email && (await lib.select('LibAccess', { session: row.id })).some((a) => a.email === email);
    // "Send again" is for people still on the list: it never adds back somebody who was removed meanwhile.
    if (body.resend === true && !had) return out(409, { error: 'That person no longer has access, so nothing was sent.', code: 'no_access' });
    if (email && !mayUseLabs(email, env.LAB_EMAIL_DOMAINS)) return out(400, { error: 'Lab recordings can only be shared with people of your own company.', code: 'share_domain' });
    const r = await access.share(row, grant, body.email, body.role);
    if (r.status !== 200 || !email || !deliver || (had && body.resend !== true)) return r;
    const content = SM.mailFor({ ownerName: me.name || me.email, title: row.title || 'Untitled session', mode: body.role === 'edit' ? 'edit' : 'view', link: SM.sessionLink(origin(req), row.id, false, PAGE), lab: true });
    let sent = { mail: 'failed' };
    try { sent = await deliver({ req, me, to: email, what: 'share', content }); } catch (e) { console.error('lab share mail not sent', e && e.message ? e.message : String(e)); }
    return out(200, { ...r.body, delivery: SM.deliveryOf(email, sent, { from: mailFrom() }) });
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {}, now = clock() }) {
    const m = /^\/api\/lab\/(packages|sessions(?:\/(.*?))?)\/?$/.exec(path || '');
    if (!m) return null;
    try {
      const me = await auth.userFor(req);
      if (!me) return err(401, 'Sign in first.');
      if (!mayUseLabs(me.email, env.LAB_EMAIL_DOMAINS)) return out(403, { error: 'Greenroom Lab is only for accounts of the company that runs it.', code: 'labs_domain', domains: labDomains(env.LAB_EMAIL_DOMAINS) });
      const lib = labLib(req);
      const access = accessOf(lib, req);
      const b = body || {};
      if (m[1] === 'packages') {
        if (method === 'POST') return writeGate(me, headers) || (await trashedCopy({ lib, me, key: b.key }) ? trashed() : await packages.create({ lib, me, body: b, headers, now }));
        return method === 'GET' ? await mine({ lib, me, now, req }) : err(405, 'method not allowed');
      }
      const parts = (m[2] || '').split('/').filter(Boolean);
      if (!parts.length) {
        if (method !== 'GET') return err(405, 'method not allowed');
        if (String(query.trashed) === '1') return await listTrashed({ lib, me, req, now });
        return query.onway !== undefined ? await onWay({ lib, access, me, now, req }, query.onway) : await list({ lib, access, me, now, req });
      }
      const id = parts[0];
      // A recording still on its laptop has no row: its id is the package key it would have (CR33).
      if (parts.length === 1 && method === 'DELETE' && id.startsWith('w-')) {
        const g = writeGate(me, headers); if (g) return g;
        const done = await recordings.drop({ lib, req, me }, id);
        if (done === 'uploading') return out(409, { error: 'It has started to upload. Reload, then delete it from the list.', code: 'uploading' });
        return done === 'ok' ? out(200, { ok: true }) : err(404, 'not found');
      }
      if (!ID_RE.test(id)) return err(404, 'not found');
      const row = await rowOf(lib, id);
      const grant = row ? await access.grantFor(row, me) : null;
      if (!grant) return err(404, 'not found');   // one you may not see is the same answer as one that is not there
      const ctx = { lib, me, row, grant, body: b, headers, req, query, now };
      if (parts.length === 1) {
        if (method === 'GET') return await detail({ lib, access, me, row, grant, now, req });
        if (method !== 'PATCH' && method !== 'DELETE') return err(405, 'method not allowed');
        const g = writeGate(me, headers); if (g) return g;
        if (method === 'DELETE') return await purgeNow({ lib, me, row, req });
        const cid = LS.cidOf(b.cid), ck = me.userId + ':' + id + ':patch';
        const seen = cid && cids.get(ck, cid); if (seen) return seen;
        const r = await rename({ lib, row, grant, body: b, now });
        if (cid) cids.set(ck, cid, r);
        return r;
      }
      const what = parts[1];
      if ((what === 'trash' || what === 'restore') && parts.length === 2) {
        if (method !== 'POST') return err(405, 'method not allowed');
        const g = writeGate(me, headers); if (g) return g;
        const cid = LS.cidOf(b.cid), ck = me.userId + ':' + id + ':' + what;
        const seen = cid && cids.get(ck, cid); if (seen) return seen;
        const r = what === 'trash' ? await trash(ctx) : await restore(ctx);
        if (cid) cids.set(ck, cid, r);
        return r;
      }
      if (what === 'share' || what === 'unshare') {
        const del = method === 'DELETE' && what === 'share';
        if (!del && method !== 'POST') return err(405, 'method not allowed');
        const g = writeGate(me, headers); if (g) return g;
        if (what === 'unshare' || del) return await access.unshare(row, grant, () => (del ? decodeURIComponent(parts[2] || '') : b.email));
        return LS.isTrashed(row) ? trashed() : await share({ lib, access, me, row, grant, body: b, req });
      }
      if (what === 'package' && (parts.length === 2 || (parts.length === 3 && STEPS.has(parts[2])))) {
        // cancel still works there: it is how a half-done upload is cleared away.
        if (LS.isTrashed(row) && ['begin', 'progress', 'commit', 'fail'].includes(parts[2])) return trashed();
        return await packages.handle(method, parts.slice(2), ctx);
      }
      if (what === 'preview' && parts.length === 2) return method === 'GET' ? await packages.preview(ctx) : err(405, 'method not allowed');
      if (what === 'notes' && (parts.length === 2 || parts.length === 3)) {
        const noteId = parts.length === 3 ? parts[2] : null;
        if (method !== (noteId === null ? 'POST' : 'DELETE')) return err(405, 'method not allowed');
        const g = writeGate(me, headers); if (g) return g;
        return LS.isTrashed(row) ? trashed() : await writeNote(ctx, noteId);
      }
      if (what === 'view' && parts.length === 2) return method === 'GET' ? await view(ctx) : err(405, 'method not allowed');
      if (what === 'heat' && parts.length === 2) return method === 'GET' ? await heat(ctx) : err(405, 'method not allowed');
      if (what === 'file' && parts.length === 2) return method === 'GET' ? await file(ctx, query.path) : err(405, 'method not allowed');
      return err(404, 'not found');
    } catch (e) { return failed(e); }
  }

  return { handle, packages, grants, sweep, sweepNow };
}

module.exports = { makeLab, STREAMS_PER_USER, STREAMS_TOTAL };
