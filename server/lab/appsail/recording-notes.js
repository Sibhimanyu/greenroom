'use strict';
// Notes added to, or taken out of, a finished recording (API-live.md "Notes in a finished recording"; docs/specs/lab-web.md LW12): the
// recording's notes.jsonl in the owner's WorkDrive, written with the owner's connection. The other lines are kept exactly as they are, each
// file is replaced in one upload (a new version, so a write that is cut off leaves the old one), and the file list (greenroom-share.json)
// follows. Who may do what is checked by lab.js and here. Never log a note, a name, a token or an id.
//   add(x, body) / remove(x, noteId) -> {status, body}   x: {req, row, pkg, me, grant}
//   missing(owner, folder, req) -> [the notes file] for a folder listing that does not have it yet, else []
//   markOf(session, userId) -> who a line was added by, without saying who
const crypto = require('node:crypto');
const R = require('./packages-rules');
const LR = require('./lab-rules');
const U = require('./recording-upload-rules');
const { makeLocks } = require('./labs-store');

const MAX_TEXT = 1000;
const MAX_NOTES = 2000;
const MAX_BYTES = 4 * 1024 * 1024;
const TRIES = 3;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

class Refused extends Error { constructor(status, code, words) { super(code); this.answer = { status, body: { error: words, code } }; } }
const no = (status, code, words) => { throw new Refused(status, code, words); };
const unavailable = () => no(503, 'unavailable', 'WorkDrive did not answer. Try again.');

const markOf = (session, userId) => crypto.createHash('sha256').update(`note:${session}:${userId}`).digest('hex').slice(0, 20);

const parsed = (line) => { try { const v = JSON.parse(line); return v && typeof v === 'object' ? v : null; } catch (_) { return null; } };
const idOf = (line) => { const v = parsed(line); return v && typeof v.id === 'string' ? v.id.toUpperCase() : ''; };
const linesOf = (text) => text.split('\n').filter((l) => l !== '');
const joined = (lines) => lines.map((l) => l + '\n').join('');

function makeRecordingNotes({ workdrive, fetch = globalThis.fetch, clock = Date.now }) {
  const lock = makeLocks();

  async function drive(owner, req) {
    let t;
    try { t = await workdrive.tokenFor(owner, req); } catch (e) {
      if (e && (e.code === 'not_connected' || e.code === 'reconnect')) return no(409, 'host_workdrive', 'The owner of this recording has to connect WorkDrive again before notes can be saved.');
      return unavailable();
    }
    const send = async (url, o = {}) => {
      let r;
      try { r = await fetch(url, { ...o, headers: { Authorization: 'Zoho-oauthtoken ' + t.accessToken, Accept: 'application/vnd.api+json', ...o.headers }, signal: AbortSignal.timeout(30000) }); } catch (_) { return unavailable(); }
      return r.ok ? r : unavailable();
    };
    // The folder's own files. A listing that cannot be read is an error, never an empty folder.
    const list = async (folder) => {
      const all = [];
      for (let offset = 0; offset < 5000; offset += 50) {
        const r = await send(`${t.api}/workdrive/api/v1/files/${folder}/files?page%5Blimit%5D=50&page%5Boffset%5D=${offset}`);
        const page = R.parseChildren(await r.json().catch(unavailable));
        all.push(...page);
        if (page.length < 50) break;
      }
      return all.filter((c) => !c.isFolder);
    };
    // All of a file, or an error: a part of it must never be written back as the whole.
    const read = async (f) => {
      if (f.size > MAX_BYTES) no(409, 'full', 'This recording’s notes are too many to change here.');
      const r = await send(`${t.download}/v1/workdrive/download/${f.id}`, { headers: { Accept: '*/*' } });
      const buf = Buffer.from(await r.arrayBuffer().catch(unavailable));
      if (buf.length !== f.size) unavailable();
      return buf.toString('utf8');
    };
    const write = async (folder, name, text) => {
      const edge = 'greenroom-' + crypto.randomBytes(12).toString('hex');
      const body = Buffer.concat([
        Buffer.from(`--${edge}\r\nContent-Disposition: form-data; name="parent_id"\r\n\r\n${folder}\r\n--${edge}\r\nContent-Disposition: form-data; name="override-name-exist"\r\n\r\ntrue\r\n--${edge}\r\nContent-Disposition: form-data; name="content"; filename="${name}"\r\nContent-Type: application/octet-stream\r\n\r\n`),
        Buffer.from(text, 'utf8'), Buffer.from(`\r\n--${edge}--\r\n`)]);
      await send(`${t.api}/workdrive/api/v1/upload`, { method: 'POST', body, headers: { 'Content-Type': 'multipart/form-data; boundary=' + edge } });
    };
    return { list, read, write };
  }

  const notesIn = async (d, files) => {
    const found = files.filter((f) => f.name === U.NOTES);
    let lines = [];
    for (const f of found) lines = lines.concat(linesOf(await d.read(f)));
    return { lines, there: found.length > 0 };
  };

  // greenroom-share.json says each file's size and hash: put right for the files written here. Also after an earlier write that was cut off.
  async function settle(d, folder, texts) {
    const files = await d.list(folder);
    const f = files.find((x) => x.name === U.MANIFEST);
    const share = f && parsed(await d.read(f));
    if (!share || !Array.isArray(share.files)) return;
    let changed = false;
    for (const [path, text] of texts) {
      const want = { path, size: Buffer.byteLength(text), hash: U.hashOf(text) };
      const have = share.files.find((x) => x && x.path === path);
      if (have && have.size === want.size && have.hash === want.hash) continue;
      if (have) Object.assign(have, want); else share.files.push(want);
      changed = true;
    }
    if (!changed) return;
    share.updated = new Date(clock()).toISOString().slice(0, 19) + 'Z';
    await d.write(folder, U.MANIFEST, JSON.stringify(share));
  }

  // One change. edit(lines, take) -> {lines, changed, answer}; done(lines) -> is the change there?
  async function change(x, takeNo, edit, done) {
    const folder = String(x.pkg.folder_id);
    return lock(String(x.row.id), async () => {
      const d = await drive(String(x.row.owner_id), x.req);
      let files = await d.list(folder);
      const webFile = files.find((f) => f.name === LR.MANIFEST);
      if (!webFile || webFile.size > LR.MAX_MANIFEST_BYTES) no(409, 'no_view', 'Notes cannot be added to this recording.');
      let webText = await d.read(webFile);
      const web = parsed(webText.replace(/^\uFEFF/, ''));
      const plan = LR.parse(web, []);
      if (!plan || (web.notes !== undefined && web.notes !== U.NOTES)) no(409, 'no_view', 'Notes cannot be added to this recording.');
      const take = takeNo === null ? null : plan.takes.find((t) => t.no === takeNo);
      if (take === undefined) no(400, 'bad_request', 'That is not a take of this recording.');
      for (let n = 0; ; n++) {
        const now = await notesIn(d, files);
        const next = edit(now.lines, take);
        let lines = now.lines;
        if (next.changed) {
          await d.write(folder, U.NOTES, joined(next.lines));
          files = await d.list(folder);
          lines = (await notesIn(d, files)).lines;
          // Somebody on another server wrote between: do it again over theirs.
          if (!done(lines)) { if (n + 1 >= TRIES) unavailable(); continue; }
        }
        if (!now.there && !next.changed) return next.answer;
        if (web.notes !== U.NOTES) {
          web.notes = U.NOTES;
          webText = JSON.stringify(web);
          await d.write(folder, LR.MANIFEST, webText);
        }
        await settle(d, folder, [[U.NOTES, joined(lines)], [LR.MANIFEST, webText]]);
        return next.answer;
      }
    });
  }

  const answered = async (fn) => {
    try { return await fn(); } catch (e) {
      if (e instanceof Refused) return e.answer;
      console.error('recording notes error', e && (e.code || e.name) ? e.code || e.name : 'unknown');
      return { status: 503, body: { error: 'That did not work. Try again.', code: 'unavailable' } };
    }
  };
  const viewOnly = () => no(403, 'view_only', 'Only the owner and people who can edit can write notes.');

  const add = (x, body) => answered(async () => {
    if (!x.grant.canEdit) viewOnly();
    const text = typeof body.text === 'string' ? body.text.replace(/[\u0000-\u001f\u007f\u2028\u2029]/g, ' ').trim() : '';
    if ([...text].length > MAX_TEXT) no(400, 'too_long', `A note can be at most ${MAX_TEXT} characters.`);
    if (!text || !UUID.test(String(body.id)) || !Number.isInteger(body.take) || !Number.isFinite(body.atMs) || body.atMs < 0) no(400, 'bad_request', 'Write something to add.');
    const id = String(body.id).toUpperCase();
    const mine = (lines) => lines.map(parsed).find((v) => v && String(v.id).toUpperCase() === id);
    let line = null;
    return change(x, body.take, (lines, take) => {
      const had = mine(lines);
      if (had) return { lines, changed: false, answer: { status: 200, body: { note: had } } };
      if (lines.length >= MAX_NOTES || Buffer.byteLength(joined(lines)) > MAX_BYTES / 2) no(409, 'full', 'This recording has as many notes as it can hold.');
      if (!line) {
        const end = take.seconds > 0 ? take.seconds * 1000 : Number.MAX_SAFE_INTEGER;
        line = { v: 2, id, atMs: Math.round(Math.min(body.atMs, end)), text, markedAt: new Date(clock()).toISOString().slice(0, 19) + 'Z', timedFrom: 'Take ' + take.no, author: String(x.me.name || '').slice(0, 80), addedBy: markOf(x.row.id, x.me.userId) };
      }
      return { lines: [...lines, JSON.stringify(line)], changed: true, answer: { status: 200, body: { note: line } } };
    }, (lines) => !!mine(lines));
  });

  const remove = (x, noteId) => answered(async () => {
    if (!x.grant.canEdit) viewOnly();
    if (!UUID.test(String(noteId))) no(404, 'not_found', 'not found');
    const id = String(noteId).toUpperCase();
    return change(x, null, (lines) => {
      const its = lines.filter((l) => idOf(l) === id);
      if (!x.grant.isOwner && its.some((l) => parsed(l).addedBy !== markOf(x.row.id, x.me.userId))) no(403, 'not_yours', 'You can delete only the notes you added.');
      return { lines: lines.filter((l) => idOf(l) !== id), changed: its.length > 0, answer: { status: 200, body: { ok: true } } };
    }, (lines) => !lines.some((l) => idOf(l) === id));
  });

  // A folder listing kept for a minute (packages.js) may be from before the first note made the file.
  async function missing(owner, folder, req) {
    try {
      const d = await drive(String(owner), req);
      return (await d.list(String(folder))).filter((f) => f.name === U.NOTES).slice(0, 1).map((f) => ({ path: f.name, id: f.id, size: f.size }));
    } catch (_) { return []; }
  }

  return { add, remove, missing };
}

module.exports = { makeRecordingNotes, markOf, MAX_TEXT };
