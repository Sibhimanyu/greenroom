'use strict';
// A laptop uploading a finished recording of a live session straight to the host's WorkDrive (lab-crew.md CR40; API-live.md "Uploading"), and
// what the pages are told about it. The server does everything that needs the host's main connection: the folder, the package, the upload
// sessions, their commit, the check of every file and the package's commit. The laptop only sends bytes, with a create-only pass.
// That pass can replace or copy a file, make folders and share links if somebody knows an id: so the ONLY WorkDrive ids a laptop is ever told
// are its recording's own new folder and its own uploads. Never log a token, an id, an address, a title or a file name.
//   agent(v, laptop, body, req) -> {status, body}      (labs-agent.js has checked that it is this laptop)
//   statuses(req, session, takes) -> Map(take -> {state, percent?, why?, recording?})
const S = require('./package-state');
const R = require('./packages-rules');
const LS = require('./library-sync-rules');
const WR = require('./workdrive-rules');
const D = require('./lab-drive');
const W = require('./recording-where');
const U = require('./recording-upload-rules');
const L = require('./labs-rules');
const { makeLabLib } = require('./lab-lib');
const { makeLocks } = require('./labs-store');
const { makeShared } = require('./lab-shared');

const ROOT = 'Greenroom Lab';            // in My Folders, as the Mac app names it (Lab/App/LabUploadStore.swift)
const STATUS_MS = 5000;
const UPLOAD_ID = /^[A-Za-z0-9._-]{1,200}$/;

class Refused extends Error { constructor(status, code) { super(code); this.answer = { status, body: { error: 'The upload was refused.', code } }; } }
const no = (status, code) => { throw new Refused(status, code); };
const ok = (body = {}) => ({ status: 200, body: { ok: true, ...body } });
const num = (v) => Number(v) || 0;

function makeRecordingUpload({ libFor, workdrive, grant, packages, takeFor, filed = async () => {}, chatOf = async () => '', laptopOf = async () => null, env = process.env, clock = Date.now, send, big = U.BIG }) {
  const lock = makeLocks();
  const shared = makeShared({ clock });
  const ONCE = ['start', 'finish'];   // these make folders and files: one server at a time, so that two make one of each
  const seen = new Map();   // session -> {at, map}
  const labLib = (req) => makeLabLib(libFor(req));

  // ---- WorkDrive with the owner's main connection; the token stays here
  async function driveOf(owner, req) {
    const { t, problem } = await D.tokenOf(workdrive, owner, req);
    if (problem) no(problem === 'host_workdrive' ? 409 : 503, problem);
    const api = (p) => D.api(t, p);
    const call = async (method, url, { json, headers = {}, body } = {}) => {
      const r = await send({ method, url, headers: { Authorization: 'Zoho-oauthtoken ' + t.accessToken, Accept: 'application/vnd.api+json', ...(json ? { 'Content-Type': 'application/vnd.api+json' } : {}), ...headers }, body: json ? JSON.stringify({ data: json }) : body });
      if (!r.status || r.status >= 500 || r.status === 429) no(503, 'unavailable');
      return r;
    };
    const must = async (...a) => { const r = await call(...a); if (r.status >= 300) no(503, 'unavailable'); return r; };
    async function write(parent, name, text) {
      const edge = 'greenroom-' + clock().toString(36) + Math.random().toString(36).slice(2);
      const u = D.uploadOf(t, parent, name, text, { replace: false, edge });
      await must('POST', u.url, { body: u.body, headers: u.headers });
    }
    return { t, api, call, write, ...D.foldersOf(t, must, () => no(503, 'unavailable')) };
  }

  // Where a file of the recording is. Already in its place, or still under its part name in the recording's own folder (moved there now).
  // A wrong size is no file: it goes to the trash. -> {there, dir} where dir is the id of the folder it belongs in.
  async function place(d, root, path, size, dirs = new Map()) {
    const dirPath = U.dirOf(path);
    if (!dirs.has(dirPath)) {
      let at = root;
      for (const part of dirPath ? dirPath.split('/') : []) at = await d.folder(at, part);
      dirs.set(dirPath, at);
    }
    const dir = dirs.get(dirPath), name = U.baseOf(path), part = U.partName(path);
    for (const f of (await d.list(dir)).filter((x) => !x.isFolder && x.name === name)) {
      if (f.size === size) return { there: true, dir };
      await d.trash(f.id);
    }
    // The part may be in the root, or moved and not yet renamed.
    for (const where of [...new Set([root, dir])]) {
      for (const f of (await d.list(where)).filter((x) => !x.isFolder && x.name === part)) {
        if (f.size !== size) { await d.trash(f.id); continue; }
        if (where !== dir) await d.patch(f.id, { parent_id: dir });
        await d.patch(f.id, { name });
        return { there: true, dir };
      }
    }
    return { there: false, dir };
  }

  // ---- the folders every recording of one person shares: found or made by one upload at a time, so that there is one of each.
  const ownFolder = (d, lib, owner, ...names) => lock('folders:' + owner, () => shared.holding(lib, 'folders:' + owner, async () => {
    let at = await d.home();
    for (const name of names) at = await d.folder(at, name);
    return at;
  }));

  // ---- a recording's chat (CR52). Looked for in every folder beside the recordings' own, so that a "Crew chats" the host renamed is still read.
  async function chatsOf(d, key) {
    const root = (await d.list(await d.home())).find((c) => c.isFolder && c.name === ROOT);
    if (!root) return [];
    const tail = U.chatTail(key), found = [];
    for (const dir of (await d.list(root.id)).filter((c) => c.isFolder && !U.isRecordingFolder(c.name))) {
      found.push(...(await d.list(dir.id)).filter((f) => !f.isFolder && f.name.endsWith(tail)));
    }
    return found;
  }
  async function trashChat(d, id) {
    const r = await d.call('PATCH', d.api(`files/${id}`), { json: { attributes: { status: '51' }, type: 'files' } });
    if (r.status >= 300 && r.status !== 404) no(503, 'unavailable');
  }
  // Written afresh, and seen there in its size before anything is said of it. -> its id.
  async function keepChat(d, x, text) {
    for (const f of await chatsOf(d, x.key)) await trashChat(d, f.id);
    const dir = await ownFolder(d, x.lib, x.me.userId, ROOT, U.CHATS);
    await d.write(dir, U.chatName(x.key, x.session, x.take.tester, x.take.take, x.take.started), text);
    const made = (await d.list(dir)).find((f) => !f.isFolder && f.name.endsWith(U.chatTail(x.key)) && f.size === Buffer.byteLength(text));
    return made ? made.id : no(503, 'unavailable');
  }
  // The recording is deleted for good (lab.js, before its folder): its chat goes too. Throws when WorkDrive did not do it.
  async function dropChat(req, pkg) {
    const m = pkg && pkg.folder_id ? /^w-([0-9a-f]{32})-([0-9a-f]{32})-([0-9]{1,6})$/.exec(String(pkg.pkg_key)) : null;
    if (!m) return;
    const known = await chatOf(req, m[1], m[2], Number(m[3]));
    const d = await driveOf(String(pkg.owner_id), req);
    const ids = new Set((await chatsOf(d, pkg.pkg_key)).map((f) => f.id));
    if (known) ids.add(known);
    for (const id of ids) await trashChat(d, id);
  }

  // ---- the recording
  async function packageOf(lib, owner, key) {
    const pkg = (await lib.select('LibPackage', { owner_id: owner, pkg_key: key }))[0];
    return { pkg: pkg || null, row: pkg ? (await lib.select('LibSession', { id: String(pkg.session) }))[0] || null : null };
  }
  const ctxOf = (x, body) => ({ lib: x.lib, me: x.me, row: x.row, grant: { isOwner: true, canEdit: true, canManagePackage: true }, headers: {}, body, req: x.req, query: {}, now: clock() });
  const lifecycle = async (x, event, body) => packages.handle('POST', [event], ctxOf(x, body));

  // Everything but `start` needs an upload under way.
  async function open(x) {
    const { pkg, row } = await packageOf(x.lib, x.me.userId, x.key);
    if (!pkg || !row || !pkg.folder_id || S.stored(pkg) !== 'uploading') no(409, 'not_started');
    return { ...x, pkg, row };
  }
  async function passFor(x, fresh) {
    const p = await grant.pass(x.me.userId, x.req, { fresh }).catch(() => no(503, 'unavailable'));
    if (!p) no(409, 'host_upload');
    const hosts = WR.hostsFor(p.dc);
    return { pass: p.token, expires_in: p.expiresIn, dc: p.dc, api: hosts.api, upload_host: hosts.upload };
  }

  async function start(x, body) {
    if (!Number.isSafeInteger(body.bytes) || body.bytes < 0) no(400, 'bad_request');
    const name = U.title(x.session, x.take.tester);
    const made = await packages.create({
      lib: x.lib, me: x.me, headers: {}, now: clock(),
      body: { key: x.key, title: name, mode: 'record', started: x.take.started, lengthSeconds: Math.round(Math.max(0, x.take.ended - x.take.started) / 1000) },
    });
    if (made.status !== 200) no(503, 'unavailable');
    const { pkg, row } = await packageOf(x.lib, x.me.userId, x.key);
    if (!pkg || !row) no(503, 'unavailable');
    if (!(await grant.has(x.me.userId, x.req))) no(409, 'host_upload');
    const d = await driveOf(x.me.userId, x.req);
    let folder = String(pkg.folder_id || '');
    if (folder) {
      // Deleted in WorkDrive since: a new one, and the laptop starts again.
      const r = await d.call('GET', d.api(`files/${folder}`));
      const status = r.json && r.json.data && r.json.data.attributes && String(r.json.data.attributes.status);
      if (r.status === 404 || status === '51' || status === '61') folder = '';
    }
    if (!folder) folder = await d.folder(await ownFolder(d, x.lib, x.me.userId, ROOT), U.folderName(x.key, x.session, x.take.tester, x.take.take, x.take.started));
    const r = await lifecycle({ ...x, row }, 'begin', { folderId: folder, totalBytes: body.bytes });
    if (r.status !== 200) no(503, 'unavailable');
    return ok({ folder });
  }

  // Before every small file and before a big one's session: is it there already? Else what to send, and where.
  async function file(x, body) {
    const y = await open(x);
    const size = body.size;
    if (typeof body.path !== 'string' || !U.allowed(body.path, x.take.take) || !Number.isSafeInteger(size) || size < 0) no(400, 'bad_request');
    const d = await driveOf(x.me.userId, x.req);
    if ((await place(d, y.pkg.folder_id, body.path, size)).there) return ok({ have: true });
    const name = U.partName(body.path);
    const answer = { folder: y.pkg.folder_id, name, ...(await passFor(x, false)) };
    if (size < big) return ok({ ...answer, whole: true });
    const q = new URLSearchParams({ parent_id: y.pkg.folder_id, file_name: name, size: String(size), name_conflict: 'fail' });
    const r = await d.call('POST', d.api('uploadsession/create?' + q));
    const found = find(r.json, 'upload_id'), chunk = Number(find(r.json, 'chunk_size'));
    if (r.status >= 300 || !UPLOAD_ID.test(String(found)) || !(chunk > 0)) no(503, 'unavailable');
    return ok({ ...answer, upload: String(found), chunk });
  }

  const pass = async (x, body) => { await open(x); return ok(await passFor(x, body.fresh === true)); };

  async function commit(x, body) {
    const y = await open(x);
    const size = body.size;
    if (typeof body.path !== 'string' || !U.allowed(body.path, x.take.take) || !Number.isSafeInteger(size) || size < 0 || !UPLOAD_ID.test(String(body.upload))) no(400, 'bad_request');
    const d = await driveOf(x.me.userId, x.req);
    const dirs = new Map();
    if ((await place(d, y.pkg.folder_id, body.path, size, dirs)).there) return ok();
    const q = new URLSearchParams({ upload_id: body.upload, parent_id: y.pkg.folder_id, file_name: U.partName(body.path), name_conflict: 'fail' });
    const r = await d.call('POST', d.api('uploadsession/commit?' + q));
    if (r.status === 412) no(409, 'incomplete');
    if (r.status >= 300) no(409, 'expired');
    // A file of another size was trashed by place(): the laptop sends it again.
    if (!(await place(d, y.pkg.folder_id, body.path, size, dirs)).there) no(409, 'size');
    return ok();
  }

  async function progress(x, body) {
    const y = await open(x);
    const r = await lifecycle(y, 'progress', { doneBytes: body.done, totalBytes: body.total });
    return r.status === 200 ? ok() : no(409, 'not_started');
  }

  async function fail(x) {
    const y = await open(x);
    await lifecycle(y, 'fail', {});
    return ok();
  }

  // What the server writes into a recording from the session's log: never sent to the laptop (CR16).
  const wordsOf = (x, seconds) => [[U.NOTES, U.notesFile(x.notes(x.take, seconds), x.key, x.take.take)], [U.CHAT, U.chatFile(x.chat(x.take, seconds), x.key, x.take.take)]].filter(([, text]) => text);

  async function finish(x, body) {
    const y = await open(x);
    const files = U.fileList(body.files, x.take.take);
    const words = wordsOf(x, body.entry && body.entry.seconds);
    const web = files && U.labWeb(body.entry, x.take.take, files, x.tasks(x.take, body.entry && body.entry.seconds), words.some(([name]) => name === U.NOTES), x.nameOf);
    if (!web) no(400, 'bad_request');
    const d = await driveOf(x.me.userId, x.req);
    const root = y.pkg.folder_id, dirs = new Map();
    for (const f of files) if (!(await place(d, root, f.path, f.size, dirs)).there) no(409, 'missing');
    const own = [...words.filter(([name]) => name !== U.CHAT), [U.WEB, web]];
    const chat = words.find(([name]) => name === U.CHAT);
    const sized = ([path, text]) => ({ path, size: Buffer.byteLength(text) });
    const all = [...files, ...own.map(([path, text]) => ({ ...sized([path, text]), hash: U.hashOf(text) }))];
    const link = (await D.linkOf(x.lib, x.me.userId)) || {};
    const share = U.manifest({ title: y.row.title || '', owner: x.me.name, zuid: String(link.zuid || ''), started: x.take.started, seconds: JSON.parse(web).takes[0].seconds, files: all });
    // Written afresh each time: one of an earlier, cut off try may be there.
    for (const c of await d.list(root)) if (!c.isFolder && [U.WEB, U.MANIFEST, U.NOTES, U.CHAT].includes(c.name)) await d.trash(c.id);
    for (const [name, text] of own) await d.write(root, name, text);
    await d.write(root, U.MANIFEST, share);
    // The chat is not in the recording's folder and nothing there names it (CR52): nobody it is shared with is given it.
    const chatId = chat ? await keepChat(d, x, chat[1]) : '';
    const main = U.mainVideo(files);
    const claimed = [{ path: U.MANIFEST, size: Buffer.byteLength(share) }, ...own.map(sized), ...(main ? [main] : []),
      ...files.filter((f) => f.path === 'thumbnail.jpg').map((f) => ({ ...f, poster: true }))];
    const r = await lifecycle(y, 'commit', {
      folderId: root, size: all.reduce((n, f) => n + f.size, 0), lengthSeconds: Math.round(JSON.parse(web).takes[0].seconds),
      fileCount: all.length + 1, files: claimed.map(({ path, size, poster }) => ({ path, size, poster })),
    });
    if (r.status !== 200) no(...(r.body && r.body.code === 'verify_failed' ? [409, 'verify'] : [503, 'unavailable']));
    // Checked, with these files in it: said in the session's log, and the words may then leave it. A failure here fails the call, and the next one checks again.
    await x.filed(body.entry.seconds, chatId);
    return ok({ done: true });
  }

  // The recording is up but the log does not say its words are in it (the server stopped in between): look in WorkDrive, and say so only if they are.
  async function recheck(x, pkg) {
    const words = wordsOf(x);
    let chatId = '';
    if (words.length) {
      const d = await driveOf(x.me.userId, x.req);
      const there = await d.list(pkg.folder_id);
      for (const [name, text] of words) {
        const size = Buffer.byteLength(text);
        // The notes, or a chat saved in the recording's folder before CR52.
        if (there.some((f) => !f.isFolder && f.name === name && f.size === size)) continue;
        if (name !== U.CHAT) return;
        const chat = (await chatsOf(d, x.key)).find((f) => f.size === size);
        if (!chat) return;
        chatId = chat.id;
      }
    }
    await x.filed(undefined, chatId);
  }

  const DO = { start, file, pass, commit, progress, fail, finish };

  async function agent(v, laptop, body, req) {
    try {
      if (!L.isId(body.session) || !Number.isInteger(body.take) || body.take < 1 || !Object.hasOwn(DO, body.do)) no(400, 'bad_request');
      const found = await takeFor(v, body.session, laptop.laptop, body.take);
      // Not this laptop's recording, or none: one answer. The owner is whoever was host when it started, never a later one.
      if (!found || !found.take.owner || !found.take.owner.user) no(404, 'no_take');
      const owner = found.take.owner;
      if (found.take.gone) no(409, 'deleted_for_good');   // unlike 'deleted' (Recently deleted) nobody can bring it back
      const key = U.keyOf(body.session, laptop.laptop, body.take);
      const lib = labLib(req);
      const run = async () => {
        const { pkg, row } = await packageOf(lib, owner.user, key);
        if (row && LS.isTrashed(row)) no(409, 'deleted');
        const x = { lib, req, key, session: found.name, take: found.take, tasks: found.tasks, nameOf: found.nameOf, notes: found.notes, chat: found.chat, filed: (seconds, chat) => filed(v, body.session, found.take.laptop, found.take.take, found.upto, found.till(seconds), chat), me: { userId: owner.user, email: owner.email, name: owner.name, deviceId: 'lab-agent' } };
        if (pkg && S.isLive(pkg)) {
          // A disconnected host has nothing to be looked at: the words stay. Anything else that fails is tried again by the laptop.
          if (!found.filed) try { await recheck(x, pkg); } catch (e) { if (!(e instanceof Refused) || e.answer.body.code !== 'host_workdrive') throw e; }
          return ok({ done: true });
        }
        // Asked of the row itself: an access token may still be at hand after the host disconnected.
        if (!(await D.connected(lib, owner.user))) no(409, 'host_workdrive');
        return DO[body.do](x, body);
      };
      return await lock(key, () => (ONCE.includes(body.do) ? shared.holding(lib, 'upload:' + key, run) : run()));
    } catch (e) {
      if (e instanceof Refused) return e.answer;
      console.error('recording upload error', e && (e.code || e.name) ? e.code || e.name : 'unknown');
      return { status: 503, body: { error: 'Try again later.', code: 'unavailable' } };
    }
  }

  // ---- what the pages say. Read from the package rows, so any instance can answer.
  // What the owner has to do before their laptops can upload: 'workdrive', 'permission' or ''.
  async function needs(req, owner) {
    if (!(await D.connected(labLib(req), owner))) return 'workdrive';
    return (await grant.has(owner, req)) ? '' : 'permission';
  }
  async function one(lib, req, session, take) {
    const owner = take.owner.user;
    const { pkg } = await packageOf(lib, owner, U.keyOf(session, take.laptop, take.take));
    const where = W.where(pkg, clock());
    if (where.state === 'uploaded') return W.forTake(where);
    const laptop = U.laptopFacts(await laptopOf(req, take.laptop), clock());
    return W.forTake(where, { need: await needs(req, owner), laptop });
  }
  async function statuses(req, session, takes) {
    let hit = seen.get(session);
    if (!hit || clock() - hit.at >= STATUS_MS) {
      if (seen.size > 200) seen.clear();
      hit = { at: clock(), map: new Map() };
      seen.set(session, hit);
    }
    const lib = labLib(req);
    for (const t of takes) {
      if (hit.map.has(t.take)) continue;
      try { hit.map.set(t.take, t.owner && t.owner.user ? await one(lib, req, session, t) : { state: 'waiting' }); } catch (_) { hit.map.set(t.take, { state: 'waiting' }); }
    }
    return hit.map;
  }

  return { agent, statuses, needs, dropChat };
}

// A key anywhere in Zoho's answer: the documents do not say where upload_id and chunk_size sit.
function find(v, key) {
  if (!v || typeof v !== 'object') return undefined;
  if (v[key] !== undefined) return v[key];
  for (const x of Object.values(v)) { const f = find(x, key); if (f !== undefined) return f; }
  return undefined;
}

module.exports = { makeRecordingUpload, ROOT };
