'use strict';
// The session library (docs/specs/accounts.md A4 to A7, minimum): sessions a signed-in Mac saved when a Stage session ended, owned by
// the account and shared with people by email. Everything needs a signed-in user (the web cookie or a Mac's device token, auth.js).
//   POST   /api/library/sessions                     {code, title, started, ended, youtubeId?, crew?: [{name, role}], recording?: {...}}   (the Mac; proves the room with X-Host-Key; `recording` is the clips, question spans and start of the take, timeline-rules.js)
//   POST   /api/library/sessions with {key, title, started, ended?, mode?: 'meeting'|'record'} and no code: a roomless session (Meeting or Record), key `l:<key>`, idempotent by key; the answer is the row id (L12)
//   POST   /api/library/sessions/<id>/close         {ended?}   the owner's Mac ends its own open row when it runs no session (relaunched after a quit or crash; LT25)
//   POST   /api/library/sessions/<id>/discard       {}   the owner's empty roomless session (nothing recorded, no events, not shared) takes its row back (L12)
//   POST   /api/library/sessions/<id>/event          {cid, kind: chat|zreaction|clip|reactsum, at?, take_ms?, take_no?, end_ms?, data}   the owner's Mac writes a ledger event of the session (L12; for a room session the same events also go through /api/cohost/<code>/event)
//   GET    /api/library/sessions                     -> {sessions: [...]}   mine plus shared with my email (each with `mode`, `rev`); sessions in Recently deleted are not listed (L13)
//   GET    /api/library/sessions?trashed=1           -> {sessions: [...]}   my own sessions in Recently deleted, newest first, each with `trashed` and `purgeAt` (L14)
//   PATCH  /api/library/sessions/<id>                {title, baseRev, cid?}   rename, owner or can edit: 200 {id, title, rev}, or 409 {error: 'conflict', title, rev} when the title was renamed since baseRev (L15)
//   POST   /api/library/sessions/<id>/trash          {cid?}   owner: into Recently deleted for 30 days -> {id, trashed, purgeAt, rev}; everyone else gets 404 from then on (L13)
//   POST   /api/library/sessions/<id>/restore        {cid?}   owner: out of Recently deleted -> {id, rev}
//   DELETE /api/library/sessions/<id>                owner: a session in Recently deleted goes for good now (409 not_trashed otherwise), the same purge that runs after 30 days (L17)
//   POST   /api/library/merge-duplicates             {}   the caller's own package-only rows merge into the session they duplicate -> {merged: [{from, into}]} (L18)
//   GET    /api/library/sessions/<id>                -> {session, notes, questions, reactions, messages, people?}
//   POST   /api/library/sessions/<id>/share          {email}   the host (owner) and the session's operators
//   POST   /api/library/sessions/<id>/unshare        {email}   the host only (also DELETE /api/library/sessions/<id>/share/<email>)
//   POST   /api/library/sessions/<id>/video          {youtube}  owner: a YouTube id or link
//   GET|POST|DELETE /api/library/sessions/<id>/youtube   upload the cloud video to YouTube from the server: owner or can edit (youtube-publish.js)
//   share takes an optional role: 'view' (default) or 'edit' (LibAccess.role 'invited' or 'editor'); rows say hasPackage and canEdit.
//   GET    /api/library/sessions/<id>/preview        -> a signed, short-lived address to play the cloud video in the browser (packages.js; the bytes come from .../preview/stream)
//   GET|POST /api/library/sessions/<id>/renders[/<rid>/progress|commit|cancel], POST .../play {source}   renders and which video plays (packages.js, renders.js; W169, W170); the session answer carries `renders` and `play`
//   POST   /api/library/sessions/<id>/console       {}  -> {code, id, cohostToken, role: 'operator', owner: true}   L11: the OWNER of a session that is open (no end, not "ended unexpectedly") opens the operator console from the web: no code, no knock (cohost.ownerJoin)
//   GET|POST .../sections[/clips[/<id>/progress|commit|cancel]]   sections of a session and their clips (library-sections.js, section-clips.js; sections.md); the answers of a section-scoped reader are cut down there
//   GET    /api/library/packages                     -> {packages: [...]}   the caller's own cloud packages
//   POST   /api/library/packages and /api/library/sessions/<id>/package/...   a full session carried in the owner's WorkDrive (packages.js)
// Tables (Data Store, made by hand; libstore.js keeps rows in memory until they exist):
//   LibSession (code, owner_id, owner_name, owner_email, title, started, ended, youtube_id, crew, timeline Long Text, optional until made)
//   LibAccess  (session, email, role owner|crew|invited|editor, invited_by)
//   LibAccess also: scope ('' | 'sections'), section_ids (comma list), video_mode ('part' | 'whole') (sections.md SC12; missing columns fail closed, SC23)
//   LibSectionClip (session, section, take_no, start_ms, end_ms, clip_start_ms, folder_id, file_id, name, size, length_ms, state, by_user, by_name, made, updated, done_bytes) and LibPackage.sections_folder: section clips (section-clips.js)
//   LibGrant   (session, email, user_id, zoho_email, perm_id, state, code, tries, next_at, checked, updated)  WorkDrive edit grants (grants.js); rows say edit:{state,message}
// Notes, questions and reactions are read from the questions tables by the session's code and its time window when the page asks (visit-rules.js: a
// visit ends where the room's next visit starts);
// private messages are cut down to the chats the reader was in (A6).
const crypto = require('node:crypto');
const { fromOurPage } = require('./auth');
const SM = require('./share-mail');
const { originOf } = require('./sessions');
const SRL = require('./session-rules');   // invite words for the list's invites summary (S8)
const { makeSessionAccess, isPassing, normEmail, EMAIL_RE, parseCrew, roleOf, canEditRole } = require('./session-access');
const TL = require('./timeline-rules');
const { makeCloudCopies } = require('./cloud-copies');
const LR = require('./ledger-rules');
const SR = require('./section-rules');
const { seqCmp, sessionKey, isKey: isLedgerKey, QUESTION_KINDS: LEDGER_QUESTION_KINDS } = LR;
const { makeSessionTeam } = require('./session-team');   // who helped run a room, and the end of one
const { makeLibrarySections, ledgerKeyOf } = require('./library-sections');   // sections.md: scope cuts, the sections routes
const LS = require('./library-sync-rules');   // L13 to L24: rev, trash, purge, merge plan, cid cache
const { isMissing } = require('./tables');
const { GRACE_MS, makeVisits, eventsOfVisit, eventsToPurge } = require('./visit-rules');   // which items are this visit's, and not the next one's
const G = require('./gone-rules');
const { isKey } = require('./packages-rules');   // a seq is a decimal string (a ROWID is past 2^53)

const MAX_CREW = 30;
const MODES = ['meeting', 'stage', 'record'];   // LibSession.mode (one-truth.md Phase A)
// A row's mode: the column, else what its shape says (a room is Stage; a Mac-only or package-only session is a plain recording).
const modeOf = (row) => (MODES.includes(row.mode) ? row.mode : row.code ? 'stage' : 'record');
const COUNT_ROWS = 12;
const NOT_RECORDED_ROWS = 40;
const ID_RE = /^m?[0-9]{1,24}$/;
const YT_RE = /^[A-Za-z0-9_-]{6,20}$/;
const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });
const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');
const hashKey = (k) => crypto.createHash('sha256').update(String(k)).digest('hex');
const { sameHash } = require('./sealing');
const num = (v) => Number(v) || 0;

// A YouTube id from an id or a pasted link (watch?v=, youtu.be/, embed/, shorts/); '' when it is none of those.
function youtubeId(v) {
  const s = typeof v === 'string' ? v.trim() : '';
  if (!s) return '';
  if (YT_RE.test(s)) return s;
  let u;
  try { u = new URL(/^https?:\/\//i.test(s) ? s : 'https://' + s); } catch (_) { return ''; }
  const host = u.hostname.replace(/^www\.|^m\./, '');
  let id = '';
  if (host === 'youtu.be') id = u.pathname.split('/')[1] || '';
  else if (host === 'youtube.com' || host === 'youtube-nocookie.com') id = u.searchParams.get('v') || (/^\/(embed|shorts|live)\/([^/]+)/.exec(u.pathname) || [])[2] || '';
  return YT_RE.test(id) ? id : '';
}

const { OPEN_MAX_MS, GONE_MS, ROOM_KEY, statusOf, stateOf, wordOf, makeLifecycle } = require('./lifecycle');   // the one place that decides live / not ended / ended (one-truth rule 1)
function summary(row, mine, role, now = 0, ctx = {}) {
  const st = stateOf(row, now, ctx);   // S5: scheduled, cancelled and missed too; the server's word, never the client's
  return {
    id: row.id, state: st, stateWord: wordOf(st), title: row.title || 'Untitled session', started: num(row.started), ended: num(row.ended), mode: modeOf(row), rev: LS.revOf(row),
    ...(num(row.planned_at) > 0 ? { plannedAt: num(row.planned_at), planner: { name: row.planner_name || row.owner_name || '' } } : {}),
    ...(num(row.cancelled) > 0 ? { cancelledAt: num(row.cancelled) } : {}),
    ...(row.host_email ? { host: { email: row.host_email, name: row.host_name || '' } } : {}),
    ...(row.zoom_meeting_id ? { zoomMeetingId: String(row.zoom_meeting_id) } : {}),
    ...(mine && LS.isTrashed(row) ? LS.trashedView(row) : {}),
    ...(mine && row.session_key ? { sessionKey: row.session_key } : {}),
    ...(st === 'live' && num(row.ended) === 0 ? { open: true } : st === 'unexpected' ? { endedUnexpectedly: true } : st === 'notEnded' ? { notEnded: true } : {}),
    ...(st === 'live' && num(row.ended) === 0 && mine && ROOM_KEY.test(row.session_key || '') ? { canConsole: true } : {}),   // L11: a live room can be opened from the web (not a roomless session: its key is 'l:...')
    owner: { name: row.owner_name || row.owner_email || '' }, mine, role, youtubeId: row.youtube_id || '', ...(G.youtubeGone(row) ? { youtubeGone: true } : {}),
    crewCount: parseCrew(row.crew).length, crew: parseCrew(row.crew).slice(0, 6).map((c) => ({ name: clean(c && c.name, 40), role: roleOf(c && c.role) })).filter((c) => c.name),
  };
}

// libFor(req) -> lib (libstore.js); crewFor(code) -> [{id, name, role, userId?, email?}] (cohost.crewOf).
function makeLibrary({ codeOfKey = () => '', saysRoom = null, hostUpdateRequired = async () => false, deliver = null, mailFrom = () => process.env.MAIL_FROM || '', origin = originOf, ledger = null, auth, libFor, crewFor = () => [], ownerConsole = null, crewConsole = null, canConsole = null, packages = null, publisher = null, grants = null, appendSection = null, onSections = null, onStarted = null, roomLive = null, roomLiveShared = null, primeLive = null, clock = Date.now, lifecycle = null, onLifecycle = null, storeFor = null, onGone = null }) {
  const life = lifecycle || makeLifecycle({ clock, roomLive, primeLive });   // the one lifecycle (lifecycle.js); the app passes the same one to plans
  const bootAt = life.bootAt;
  roomLive = roomLive || life.roomLive;
  const ctx = { liveOf: roomLive, bootAt };
  const sec = makeLibrarySections({ appendSection, packages });
  // L10 (session-ledger.md): a session is in the library from its START, so a record may come with no `ended` (the session is open), and End session
  // sends the same `code` + `started` again: that finds the same row and finishes it. A session with no room (a plain recording, or one made signed out and
  // added later) comes as `{key, title, started, ended?}` with no code: it needs the signed-in person only (it makes their own row), keyed by the Mac's own
  // key. The row's `session_key` (an optional column, written apart so a Data Store without it still saves) is the QSession's key for a room, `l:<key>` for none.
  const teamFor = (lib, onChange = null) => makeSessionTeam({ lib, saysRoom, onChange, clock, crewNow: (row) => crewFor(codeOfKey(row.session_key), row.code) });
  async function endOfRoom({ lib, req, id, room = false, also = [] }) {
    try {
      const [row] = await lib.select('LibSession', { id: String(id) });
      const team = teamFor(lib, grants ? grants.changed(req) : null);
      if (row && (room || await team.isRoomRow(row))) await team.endRoom(row, also);
    } catch (e) { console.error('room end not tidied', e && e.message ? e.message : String(e)); }
  }
  async function save({ lib, access, me, body, headers, store, req, now }) {
    const codeIn = typeof body.code === 'string' ? body.code.replace(/[\s-]/g, '') : '';
    const roomless = !codeIn;
    const code = codeIn;
    let session = null, skey = '';
    if (roomless) {
      if (!isKey(body.key)) return err(400, 'bad code');
      skey = 'l:' + body.key;
    } else {
      if (!/^[0-9]{6}$/.test(code)) return err(400, 'bad code');
      session = store && await store.getSession(code);
      const key = headers['x-host-key'];
      if (!session || typeof key !== 'string' || !key || !sameHash(hashKey(key), session.host_key_hash)) return err(403, 'forbidden');
      skey = sessionKey(session);
    }
    const started = Math.floor(num(body.started)), ended = Math.floor(num(body.ended));
    const open = !(ended > 0);   // no end yet: the session is still running (or the Mac never said)
    if (!(started > 0) || started > now + 3600000 || (!open && (ended < started || ended > now + 3600000))) return err(400, 'bad times');
    const yt = body.youtubeId ? youtubeId(String(body.youtubeId)) : '';
    // Who was on the crew: the service's own list knows who signed in (and their email); the Mac adds the names it saw.
    const known = roomless ? [] : (await crewFor(session.team_code || code, code)) || [];
    const crew = known.slice(0, MAX_CREW).map((c) => ({ id: String(c.id || ''), name: clean(c.name, 40), role: roleOf(c.keeps || c.role), ...(c.email && !c.door ? { email: normEmail(c.email), userId: String(c.userId || '') } : {}), ...(c.email && c.door ? { came: normEmail(c.email), cameId: String(c.userId || '') } : {}) }));   // a door seat (helper code) is named, never given the saved session: `came` is read by session-team.js alone
    for (const c of Array.isArray(body.crew) ? body.crew.slice(0, MAX_CREW) : []) {
      const name = clean(c && c.name, 40);
      if (name && crew.length < MAX_CREW && !crew.some((x) => x.name === name)) crew.push({ id: '', name, role: roleOf(c.role) });
    }
    const mode = MODES.includes(body.mode) ? body.mode : '';
    const row = {
      code, owner_id: me.userId, owner_name: clean(me.name, 80), owner_email: normEmail(me.email) || '',
      title: clean(body.title, 80) || (session && session.title) || 'Untitled session', started, ended: open ? 0 : ended, youtube_id: yt, crew: JSON.stringify(crew),
    };
    // The same session again (End session after the start; a retry). A room's key is the QSession's, shared by every visit of that room, so a visit is its
    // room code and start time; a session with no room is found by its own key (or, with no `session_key` column, by its start time).
    const zoomId = String(body.zoomMeetingId === undefined || body.zoomMeetingId === null ? '' : body.zoomMeetingId).replace(/[^0-9]/g, '').slice(0, 14);
    if (zoomId) row.zoom_meeting_id = zoomId;
    // S14/S17: a start that names a scheduled session (or, for a Meeting, a Zoom meeting id) turns THAT row live: same id, same invites.
    let attach = null, retried = null;
    const mayStart = (r) => String(r.owner_id) === String(me.userId) || String(r.planner_id) === String(me.userId) || (!!r.host_email && r.host_email === normEmail(me.email));
    if (body.session !== undefined && body.session !== null && body.session !== '') {
      const t = ID_RE.test(String(body.session)) ? await rowOf(lib, body.session) : null;
      if (!t || LS.isTrashed(t) || !mayStart(t)) return err(404, 'not found');
      const st = stateOf(t, now, ctx);
      if (st === 'scheduled') attach = t;
      else if (num(t.started) > 0 && (roomless ? t.session_key === skey : t.code === code && num(t.started) === started)) retried = t;   // a retry of the start
      else if (st === 'cancelled') return out(409, { error: 'This scheduled session was cancelled.', code: 'cancelled' });
      else if (st === 'missed') return out(409, { error: 'This scheduled session was missed.', code: 'missed' });
      else return out(409, { error: 'This scheduled session has already been used.', code: 'used' });
    } else if (roomless && zoomId) {
      const near = [];
      for (const r of await lib.select('LibSession', { zoom_meeting_id: zoomId })) if (!LS.isTrashed(r) && mayStart(r) && stateOf(r, now, ctx) === 'scheduled' && Math.abs(num(r.planned_at) - started) <= 12 * 3600000) near.push(r);
      near.sort((a, b) => Math.abs(num(a.planned_at) - started) - Math.abs(num(b.planned_at) - started));
      attach = near[0] || null;
    }
    const early = attach ? SRL.earlyStartMin(attach, now) : 0;
    const mineRows = attach || retried ? [] : await lib.select('LibSession', roomless ? { owner_id: me.userId } : { code, owner_id: me.userId });
    const have = attach || retried || (roomless
      ? mineRows.find((r) => r.session_key === skey) || mineRows.find((r) => !r.session_key && !r.code && num(r.started) === started)
      : mineRows.find((r) => num(r.started) === started));
    let id, stored = 'datastore', saved = row;
    if (have) {
      id = have.id;
      // An ended row never goes back to open (a late start retry), and a title the person set stays when the Mac sends none.
      const patch = { ...row, youtube_id: yt || have.youtube_id || '', ...(attach ? { updated: now } : {}) };
      if (retried) { delete patch.owner_id; delete patch.owner_name; delete patch.owner_email; }   // a retry never moves the owner again
      if (LS.revOf(have) > 0) delete patch.title;   // renamed since: End session never takes the title back (L15)
      if (num(have.planned_at) > 0 && have.title) delete patch.title;   // one row: the planner's title stands; the Mac's room title never replaces it (PATCH renames)
      if (open && num(have.ended) > 0) { delete patch.ended; delete patch.started; }
      else if (have.ended_by === 'lost' && num(patch.ended) < num(have.ended)) delete patch.ended;   // a swept end only ever moves later
      saved = patch;
      // I36: the named host who starts it and has no name yet gets theirs.
      if (attach && !have.host_name && me.name && have.host_email && have.host_email === normEmail(me.email) && String(have.planner_id) !== String(me.userId)) patch.host_name = clean(me.name, 80);
      await lib.update('LibSession', id, patch);
    } else { const r = await lib.insert('LibSession', row); id = r.id; stored = r.stored; }
    // The mode: a separate write too (a Data Store without the `mode` column never stops the save). A room is Stage unless the Mac says otherwise; a session
    // with no room is Record unless it says Meeting. A mode set once is not taken back by a later save that says nothing.
    const wantMode = mode || (have && MODES.includes(have.mode) ? have.mode : roomless ? 'record' : 'stage');
    if (!have || have.mode !== wantMode) { try { await lib.update('LibSession', id, { mode: wantMode }); } catch (e) { console.error('library mode not saved', e && e.message ? e.message : String(e)); } }
    // The session key: a separate write, so a Data Store without the `session_key` column never stops the save above.
    if (skey && (!have || have.session_key !== skey)) { try { await lib.update('LibSession', id, { session_key: skey }); } catch (e) { console.error('library session_key not saved', e && e.message ? e.message : String(e)); } }
    // S14/S15: the scheduled row went live: the planner gets Can edit, and an early start tells the invitees who have not joined (sessions.js started). Never stops the save.
    if (attach && onStarted) {
      try { await onStarted({ lib, access, me, row: { ...attach, ...saved, id, session_key: skey, mode: wantMode }, early, req, now }); } catch (e) { console.error('start not announced', e && e.message ? e.message : String(e)); }
    }
    // Access: the owner and every signed-in crew member (session-access.js seedCrew).
    // A room gives its helpers nothing that lasts. What the Mac says and the row's mark stand when the live room is gone.
    const room = body.roomRecording === true || Number((have || {}).room_rec) === 1 || !!(saysRoom && skey && await saysRoom(skey));
    await access.seedCrew(id, row.owner_email, crew, me.userId, { room });
    // The end of a room: rows made by joining, before the Mac had said it was one, stop giving anything.
    if (!open) await endOfRoom({ lib, req, id, room, also: parseCrew((have || {}).crew) });
    // The recording's clips and question spans (T3): a separate write, so a Data Store without the `timeline` column never stops the save above.
    const rec = TL.cleanRecording(body.recording);
    if (rec) { try { await lib.update('LibSession', id, { timeline: JSON.stringify(rec) }); } catch (e) { console.error('library timeline not saved', e && e.message ? e.message : String(e)); } }
    // A Greenroom Rooms recording (the Mac says so when a room's take is saved): the rooms web app lists these (rooms-web.js). An optional column.
    // Written through a copy of the request: a Data Store without the column must not turn the whole save into "not ready" (store-trouble.js).
    if (body.roomRecording === true) { try { await libFor({ headers: req.headers }).update('LibSession', id, { room_rec: 1 }); } catch (e) { console.error('library room_rec not saved', e && e.message ? e.message : String(e)); } }
    return out(200, { id, open, rev: have ? LS.revOf(have) : 0, ...(attach ? { scheduled: true } : {}), ...(stored === 'memory' ? { stored: 'memory' } : {}) });
  }

  // The host's Mac went silent for 10 minutes (live-truth.md LT2): the open row of this session ends at the host's last call and says why.
  // `ended_by` ('lost') is an optional column (made by hand): without it the row still ends, only the flag is missing.
  async function endRow(lib, r, at) {
    await lib.update('LibSession', r.id, { ended: Math.max(Math.floor(num(at)), num(r.started) + 1) });
    try { await lib.update('LibSession', r.id, { ended_by: 'lost' }); } catch (e) { console.error('library ended_by not saved', e && e.message ? e.message : String(e)); }
  }
  // When a session nobody ended was last heard from: its newest question, note, chat, reaction or ledger event, no later than now. Nothing
  // recorded: its start (endRow adds the millisecond). The owner's Mac may later say a later end (closeRow, save), never an earlier one.
  async function lastSeenOf({ lib, store, row, now }) {
    if (!store) return num(row.started);
    const window = await makeVisits(lib, now)(row), { from, to } = window;
    const read = async (fn) => { try { return (await fn()) || []; } catch (e) { if (isMissing(e)) return []; throw e; } };
    const times = [];
    if (row.code) {
      if (store.listQuestions) times.push(...(await read(() => store.listQuestions(row.code, null, from))).filter((q) => q.kept !== false).map((q) => q.created));
      if (store.listCrewRecords) times.push(...(await read(() => store.listCrewRecords(row.code))).map((x) => x && x.record && x.record.at));
      if (store.listReactionBuckets) times.push(...(await read(() => store.listReactionBuckets(row.code, from - 1))).map((b) => b.t));
    }
    if (store.listSessionEvents) {
      const key = await ledgerKeyOf({ store, row });
      if (key && isLedgerKey(key)) times.push(...(await read(() => store.listSessionEvents(key))).map((e) => e.at));
    }
    const last = Math.min(to, now);
    return times.reduce((max, t) => (num(t) >= from && num(t) <= last && num(t) > max ? num(t) : max), num(row.started));
  }
  async function endedByServer({ key, at, lib }) {
    if (!key || !lib) return 0;
    let n = 0;
    for (const r of await lib.select('LibSession', { session_key: key })) {
      if (num(r.ended) > 0) continue;
      await endRow(lib, r, at);
      n++;
    }
    return n;
  }
  // LT24: after a restart no room is in memory, so nothing would ever end an open room row. Every minute or so: a room session still open with no room
  // here, 10 minutes after the later of server start and its own start, ends (at its start: the last host call is gone with the memory), flagged lost,
  // (S18: ending the row is all there is to end). A roomless row is left alone (the Mac ends it; the 12 h rule labels it).
  // The timer (app.tick, every minute) and the cleanup job's endpoint (`force`) call this: it needs no incoming request. Lifecycle also changes with no write:
  // an open row past the 12 h rule reads "Ended unexpectedly" from the clock alone, so the feed is told once (onLifecycle) and every list re-reads.
  let lastGone = 0, goneRunning = false;
  const told12h = new Set();
  async function sweepGone(req, now = clock(), { force = false } = {}) {
    if (!roomLive || goneRunning || (!force && now - lastGone < 60000)) return 0;
    lastGone = now; goneRunning = true;
    let n = 0;
    try {
      const lib = libFor(req);
      for (const r of await lib.select('LibSession', {})) {
        if (num(r.ended) > 0 || !(num(r.started) > 0) || LS.isTrashed(r)) continue;
        if (now - num(r.started) > OPEN_MAX_MS && !told12h.has(String(r.id))) {
          told12h.add(String(r.id));
          if (onLifecycle) { try { onLifecycle(r); } catch (_) { /* the next refresh catches it */ } }
        }
        if (now - bootAt < GONE_MS || !ROOM_KEY.test(r.session_key || '')) continue;
        if (now - Math.max(bootAt, num(r.started)) <= GONE_MS) continue;
        // "No room in this process" is not gone: the shared room (rm) and its host liveness (rh) say whether another instance has it.
        if ((roomLiveShared ? await roomLiveShared(r.session_key) : roomLive(r.session_key)) !== '') continue;
        let at;
        try { at = await lastSeenOf({ lib, store: storeFor && storeFor(req), row: r, now }); } catch (e) { console.error('open row not swept yet', e && e.message ? e.message : String(e)); continue; }   // next round
        await endRow(lib, r, at); n++;
      }
    } catch (e) { console.error('open rows not swept', e && e.message ? e.message : String(e)); } finally { goneRunning = false; }
    return n;
  }

  // `recorded: false` on an ended row (not live, not "not ended") that holds no video, so the lists say "Not recorded" and never show a cloud copy.
  // Cheap, from what the list already has: (1) a committed cloud copy whose length is 0 holds only session.json / reactions.json (the Mac commits
  // lengthSeconds of its video; none means none); the row then drops its `cloud` so it is not shown as a cloud copy. (2) No cloud copy at all: the
  // ledger is read (one lookup, the newest NOT_RECORDED_ROWS rows only) and a row whose ledger has events but no rec.start never had a take.
  // A row with neither answer (no ledger, copy still uploading) is left without the flag: unknown is not "not recorded".
  async function markUnrecorded({ rows, raw, store, visitOf }) {
    let looked = 0;
    for (const r of rows) {
      if (!r.mine || !(r.ended > 0) || r.open || r.notEnded) continue;
      if (r.cloud) {
        if (r.cloud.ready && !(r.cloud.lengthSeconds > 0)) { r.recorded = false; r.hasPackage = false; delete r.cloud; }
        continue;
      }
      const row = raw.get(String(r.id));
      if (!row || looked >= NOT_RECORDED_ROWS) continue;
      looked++;
      const events = await ledgerEvents({ store, window: await visitOf(row) });
      if (events.length && !events.some((e) => e.kind === 'rec.start')) r.recorded = false;
    }
  }

  // S33: Open console for someone who is not the owner. Asked only of a live row with a room.
  async function crewCanConsole(lib, row, me, now) {
    if (!canConsole || String(row.owner_id) === String(me.userId) || num(row.ended) > 0 || !ROOM_KEY.test(row.session_key || '') || stateOf(row, now, ctx) !== 'live') return false;
    try { return await canConsole({ lib, row, me }); } catch (_) { return false; }   // no button rather than no page
  }
  async function list({ lib, access, copies, me, store, now, req }) {
    const mine = (await lib.select('LibSession', { owner_id: me.userId })).filter((r) => !LS.isTrashed(r));
    await life.prime(mine.filter((r) => !(num(r.ended) > 0)).map((r) => r.session_key));
    const rows = mine.map((r) => summary(r, true, 'owner', now, ctx));
    const raw = new Map(mine.map((r) => [String(r.id), r]));
    const scoped = new Map();   // session id -> a sections scope (sections.md SC12)
    for (const g of await access.grantedTo(me)) {
      if (rows.some((r) => r.id === String(g.session)) || !ID_RE.test(String(g.session))) continue;
      const r = (await lib.select('LibSession', { id: g.session }))[0];
      if (r && !LS.isTrashed(r)) { rows.push({ ...summary(r, false, g.role, now, ctx), ...(await crewCanConsole(lib, r, me, now) ? { canConsole: true } : {}) }); raw.set(String(r.id), r); if (g.scope) scoped.set(String(r.id), g.scope); }
    }
    for (const r of rows) {
      const v = await copies.view(raw.get(String(r.id)), { mine: r.mine, me, now, canEdit: canEditRole(r.role) });
      r.hasPackage = v.hasPackage;
      r.canEdit = canEditRole(r.role);
      r.edit = await access.editFor(raw.get(String(r.id)), { role: r.role, email: me.email });
      if (v.cloud) r.cloud = v.cloud;
      if (r.mine) r.sharedCount = await access.sharedCount(r.id, me);
    }
    if (packages && packages.recheckGone) await packages.recheckGone({ lib, req, entries: rows.map((r) => ({ out: r, row: () => raw.get(String(r.id)) })) });
    rows.sort((a, b) => (b.started || b.plannedAt || 0) - (a.started || a.plannedAt || 0));
    // Who was invited, in the words S8 derives: on every scheduled session, and on the newest others (an ad-hoc live session takes invites too, S16).
    for (const [n, r] of rows.entries()) {
      if (!r.mine || !(r.plannedAt || n < COUNT_ROWS)) continue;
      const inv = (await lib.select('CrewInvite', { session: String(r.id) })).filter((i) => i.state !== 'revoked');
      if (inv.length || r.plannedAt) r.invites = SRL.applyInviteStates(inv.map((i) => ({ id: String(i.id), email: i.email, role: i.role, state: i.state === 'joined' ? 'joined' : 'pending' })), r.state);
    }
    const visitOf = makeVisits(lib, now);
    await markUnrecorded({ rows, raw, store, visitOf });
    // The web app's cards show how many notes and questions a session has: counted for the newest few only (each count is a lookup).
    for (const r of rows.slice(0, COUNT_ROWS)) {
      const row = raw.get(String(r.id));
      if (!row || !row.code || !store) continue;
      const { from, to } = await visitOf(row);
      try {
        if (typeof store.listQuestions === 'function') r.questionCount = (await store.listQuestions(row.code, null, from)).filter((q) => q.created <= to && q.status !== 'hidden' && q.kept !== false).length;
        if (r.canEdit && typeof store.listCrewRecords === 'function') r.noteCount = latest(await store.listCrewRecords(row.code)).filter((x) => x.kind === 'note' && !x.deleted && x.at >= from && x.at <= to).length;
      } catch (_) { /* a count that cannot be had is left out */ }
    }
    if (scoped.size) await sec.decorateList({ lib, rows, raw, scoped, store, now });
    return out(200, { sessions: rows });
  }

  // Latest version of every crew record (one row per version, highest seq wins); deleted notes drop out.
  function latest(items) {
    const byId = new Map();
    for (const it of items || []) { const r = it && it.record; if (r && (!byId.has(r.id) || seqCmp(byId.get(r.id).seq, r.seq) < 0)) byId.set(r.id, r); }
    return [...byId.values()].sort((a, b) => a.at - b.at);
  }

  // The question events of this session on the ledger (phase 2), or [] when there is no ledger for it (no room, no table, an older session).
  // The ledger is keyed by the session, not the room code: the row's own `session_key` when it has one, else the key of the room it was saved from
  // (a code is reused over time, so only events inside the session's own window count).
  async function ledgerEvents({ store, window }) {
    const row = window.row;
    if (!store || typeof store.listSessionEvents !== 'function') return [];
    try {
      const key = await ledgerKeyOf({ store, row });   // the room's key, or x + the row id for a session with none (SC22: a Meeting or Record session)
      if (!key || !isLedgerKey(key)) return [];
      const kinds = [...LEDGER_QUESTION_KINDS, ...LR.MAC_KINDS, 'rec.start', 'rec.pause', 'rec.resume', 'rec.stop', 'rec.void'];
      return TL.latestVersions(eventsOfVisit((await store.listSessionEvents(key)).filter((e) => kinds.includes(e.kind)), window));
    } catch (_) { return []; }
  }

  // Every take the ledger knows (live-truth.md LT17): those with clips or questions, plus those the rec.* events say began, with their length (ms; null while unknown).
  function withLengths(takes, events) {
    const table = SR.takeTable((events || []).filter((e) => e.kind.startsWith('rec.')));
    const by = new Map((takes || []).map((t) => [t.no, { ...t, lengthMs: null }]));
    for (const t of table) by.set(t.no, { clips: 0, questions: 0, ...(by.get(t.no) || {}), no: t.no, lengthMs: t.lengthMs });
    return [...by.values()].sort((a, b) => a.no - b.no);
  }

  async function detail({ lib, access, copies, me, row, grant, store, now, req }) {
    if (packages && packages.checkGone) await packages.checkGone({ lib, row, req });   // somebody opened it: is the video still there?
    const role = grant.role;
    const window = await makeVisits(lib, now)(row), { from, to } = window, code = row.code;
    const crew = parseCrew(row.crew);
    const email = normEmail(me.email);
    // The chat ids the reader had: the host's is 'host'; a crew member's is the id the service gave them.
    const mine = new Set(role === 'owner' ? ['host'] : []);
    for (const c of crew) if (c.id && email && normEmail(c.email) === email) mine.add(c.id);
    const nameOf = (id) => (id === 'host' ? (row.owner_name || 'Host') : (crew.find((c) => c.id === id) || {}).name || 'Someone');
    const safe = async (fn, fallback) => { try { return await fn(); } catch (_) { return fallback; } };
    const noRoom = !code;   // a package-only session has no live room, so no questions, notes or reactions to look up
    const events = await ledgerEvents({ store, window });   // a roomless session (Meeting, Record) keeps its chat, Zoom reactions and clips here too
    const qEvent = new Map(events.filter((e) => e.kind === 'question' && e.data && e.data.qid != null).map((e) => [String(e.data.qid), e]));   // LT11: where in which take a question was asked
    const questions = noRoom ? [] : (await safe(() => store.listQuestions(code, null, from), [])).filter((q) => q.created <= to && q.status !== 'hidden' && q.kept !== false)
      .sort((a, b) => a.created - b.created).map((q) => { const e = qEvent.get(String(q.id)); return { id: q.id, text: q.text, name: q.name, ...(/^room-/.test(q.device_id || '') ? { team: true } : {}), votes: q.votes, status: q.status, at: q.created, takeNo: e && e.take_no != null ? e.take_no : null, take: e && e.take_ms != null ? e.take_ms / 1000 : null }; });
    const recs = noRoom ? [] : latest(typeof store.listCrewRecords === 'function' ? await safe(() => store.listCrewRecords(code), []) : []).filter((r) => r.at >= from && r.at <= to);
    // Feedback is read by the owner and the people who can edit, never by somebody the recording was only sent to. A share of chosen
    // sections is the exception (sections.md): its reader is there for that section's feedback, and gets no other.
    const notes = !(grant.canEdit || grant.scoped) ? [] : recs.filter((r) => r.kind === 'note' && !r.deleted).map((r) => ({
      id: r.id, by: r.by && r.by.name || '', role: r.by && r.by.role || '', text: r.text, at: r.at, take: r.take == null ? null : r.take, takeNo: r.takeNo == null ? null : r.takeNo, takeEnd: r.takeEnd == null ? null : r.takeEnd,
      reactions: Object.fromEntries(Object.entries(r.reactions || {}).map(([k, v]) => [k, Array.isArray(v) ? v.length : 0]).filter(([, n]) => n > 0)),
    }));
    const messages = recs.filter((r) => r.kind === 'message' && ((r.from && mine.has(r.from.id)) || mine.has(r.to)))
      .map((r) => ({ id: r.id, from: r.from.name, to: nameOf(r.to), text: r.text, at: r.at }));
    const buckets = !noRoom && typeof store.listReactionBuckets === 'function' ? await safe(() => store.listReactionBuckets(code, from - 1), []) : [];
    const totals = {};
    const series = [];
    let total = 0;
    for (const b of buckets) {
      if (b.t > to) continue;
      let here = 0;
      for (const [k, n] of Object.entries(b.counts || {})) { totals[k] = (totals[k] || 0) + num(n); total += num(n); here += num(n); }
      if (here > 0 && series.length < 600) series.push({ t: b.t, take: b.take == null ? null : b.take, takeNo: b.take_no == null ? null : b.take_no, n: here });
    }
    const zr = TL.zoomReactionsFromEvents(events);
    if (zr.total) {
      total += zr.total;
      for (const [k, n] of Object.entries(zr.byEmoji)) totals[k] = (totals[k] || 0) + n;
      series.push(...zr.buckets); series.sort((a, b) => a.t - b.t); series.splice(600);
    }
    // A room recording's reactions are its owner's to see: nobody it was sent to is sent any number of them.
    const ofRoom = Number(row.room_rec) === 1, ownRoom = ofRoom && grant.isOwner;
    const graph = ownRoom ? TL.reactionGraph(events, buckets.filter((b) => b.t <= to)) : null;
    const canShare = grant.canShare, viaCrew = await crewCanConsole(lib, row, me, now);
    const takes = withLengths(TL.takesFromEvents(events), events);
    const body = {
      session: { ...summary(row, role === 'owner', role, now, ctx), ...(viaCrew ? { canConsole: true } : {}), crew: crew.map((c) => ({ name: c.name, role: c.role })), you: { role } },
      notes, questions, messages, chat: TL.chatFromEvents(events), reactions: ofRoom && !grant.isOwner ? { total: 0, byEmoji: {}, buckets: [] } : { total, byEmoji: totals, buckets: series }, canShare,
      ...(graph ? { reactionGraph: graph } : {}),
      recording: TL.withLedgerQuestions(TL.parseRecording(row.timeline), events, num(row.started)),
      ...(takes.length ? { takes } : {}),
    };
    const v = await copies.view(row, { mine: grant.isOwner, me, now, canEdit: grant.canEdit });
    body.session.hasPackage = v.hasPackage; body.session.canEdit = grant.canEdit;
    body.session.edit = await access.editFor(row, grant);
    if (v.cloud) body.session.cloud = v.cloud;
    if (v.hasPackage && packages) { body.renders = await packages.renderViews({ lib, me, row, grant, now }); body.play = row.play || ''; }   // W169, W170
    if (grant.isOwner) body.session.sharedCount = await access.sharedCount(row.id, me);
    if (canShare) body.people = await access.people(row, me);
    if (grant.isOwner) { const gone = await access.pendingRemovals(row); if (gone.length) body.pendingRemovals = gone; }
    return out(200, await sec.decorateDetail({ lib, body, row, grant, store, now }));   // sections, and the cut for a section-scoped reader (SC15)
  }

  // L12: an empty session (nothing happened: the Mac removed its folder) takes its row back. Only the owner's own roomless row, with no cloud copy, no
  // YouTube link, no events on its ledger and nobody shared with. Anything else is refused (409) and stays.
  // LT25: the owner's Mac closes a row of its own that is still open while it runs no session (it was quit or relaunched): the same end End session
  // makes, without the room (gone with the restart, so there is no host key). A room that is live right now is not closed this way.
  async function closeRow({ lib, me, row, body, now }) {
    if (String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can end a session.');
    // Swept as lost: the server only knew the last thing it heard. The Mac knows when the session really ended, and may move the end later.
    const real = Math.min(Math.floor(num(body.ended)), now);
    if (row.ended_by === 'lost' && num(row.ended) > 0 && real > num(row.ended)) { await lib.update('LibSession', row.id, { ended: real }); return out(200, { id: row.id, ended: real }); }
    if (num(row.ended) > 0) return out(200, { id: row.id, ended: num(row.ended), already: true });
    if (!(num(row.started) > 0)) return err(409, 'This session has not started.');   // a scheduled session has nothing to close
    await life.prime([row.session_key]);
    if (roomLive && ROOM_KEY.test(row.session_key || '') && roomLive(row.session_key) === 'live') return err(409, 'This session is live.');
    const at = Math.min(Math.max(Math.floor(num(body.ended)) || now, num(row.started) + 1), now);
    await lib.update('LibSession', row.id, { ended: at });
    return out(200, { id: row.id, ended: at });
  }
  async function discard({ lib, access, me, row, grant, store }) {
    if (!grant.isOwner || String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can remove a session.');
    if (row.code || row.youtube_id || num(row.planned_at) > 0) return err(409, 'This session has something in it.');
    if ((await lib.select('LibPackage', { session: row.id })).length) return err(409, 'This session has a cloud copy.');
    const key = await ledgerKeyOf({ store, row });
    if (key && store && typeof store.listSessionEvents === 'function') {
      try { if ((await store.listSessionEvents(key)).length) return err(409, 'This session has a timeline.'); } catch (_) { return err(503, 'That did not work. Try again.'); }
    }
    if (await access.sharedCount(row.id, me)) return err(409, 'This session is shared.');
    for (const a of await lib.select('LibAccess', { session: row.id })) await lib.remove('LibAccess', a.id);
    await lib.remove('LibSession', row.id);
    return out(200, { ok: true });
  }

  // L12: the owner's Mac writes one ledger event of its own session: public Zoom chat, Zoom reactions, a clip. Needs no room: the key is the row's `session_key`
  // (the QSession's for a room; `x` + the row id in base 36 for a Meeting or Record session, SC22). Idempotent by cid; `at` is the Mac's clock when it is plausible.
  async function macEvent({ me, row, grant, body, store, now }) {
    if (!ledger) return err(404, 'not found');
    if (!grant.isOwner || String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can add to the timeline.');
    const key = await ledgerKeyOf({ store, row });
    if (!key || !isLedgerKey(key)) return err(409, 'This session has no timeline key yet.');
    const v = LR.validateProducerEvent(body);
    if (!v.ok) return err(400, v.error);
    if (!LR.MAC_KINDS.includes(v.kind)) return err(400, 'unknown kind');
    try {
      await ledger.load(key, store, null);
      if (ledger.count(key, v.kind) >= LR.MAC_KIND_CAP[v.kind]) return err(429, 'Too many of those in one session.');
      // `reactsum` keeps its take's time however late the upload, so it stays with its visit.
      const ev = { eid: v.eid || 'e' + crypto.randomBytes(6).toString('hex'), kind: v.kind, cid: v.cid, by: { id: 'mac', name: clean(me.name, 40) || 'Mac', role: 'host' }, to: '', at: v.kind === 'reactsum' ? Math.min(v.at || now, now) : LR.macAt(v, now), take_ms: v.take_ms, end_ms: v.end_ms == null ? null : v.end_ms, take_no: v.take_no, data: v.data, deleted: false };
      const done = await ledger.append(key, store, ev, null);
      return out(done.duplicate ? 200 : 201, { event: LR.recordFromEvent(done.event), ...(done.duplicate ? { duplicate: true } : {}), ...(done.memory ? { stored: 'memory' } : {}) });
    } catch (e) { console.error('ledger event not saved', e && e.message ? e.message : String(e)); return err(503, 'That did not work. Try again.'); }
  }

  // L11: only the account that owns the row, only while the session is open, and only the live room that row is tied to (its `session_key`).
  async function openConsole({ me, row, now, store, lib, headers, req }) {
    if (!ownerConsole) return err(404, 'not found');
    if (String(row.owner_id) !== String(me.userId)) {   // S33: an invited operator or the planner takes a crew seat
      if (crewConsole) await life.prime([row.session_key]);
      const r = crewConsole && statusOf(row, now, ctx) === 'live' ? await crewConsole({ lib, row, me, headers, now, store, req }) : null;
      if (r) return r;
    }
    if (String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can open the console from the web.');
    if (await hostUpdateRequired(store, row.session_key)) return out(409, { error: 'host_update_required', message: "The host's Greenroom app needs updating before this session can run." });
    await life.prime([row.session_key]);
    if (statusOf(row, now, ctx) !== 'live' || num(row.ended) > 0) return err(409, 'This session is not live.');
    if (!/^[0-9a-z]{1,13}$/.test(row.session_key || '')) return err(409, 'This session has no room to control from the web.');
    const r = await ownerConsole({ key: row.session_key, user: me, now });
    if (!r || !r.ok) return err((r && r.status) || 409, (r && r.error) || 'This session is not open on the web yet.');
    return out(200, { code: r.code, id: r.id, cohostToken: r.cohostToken, role: r.role, owner: true });
  }

  // ---- L13 to L24: rename with a rev, Recently deleted, purge, merge
  const cids = LS.makeCidCache();
  let lastSweep = 0, sweeping = false;
  const rowOf = async (lib, id) => (await lib.select('LibSession', { id: String(id) }))[0] || null;
  // Writes that may hit a column the Data Store does not have yet are made one at a time (a missing column drops the whole write), like `mode`.
  const tryUpdate = async (lib, id, patch) => { try { await lib.update('LibSession', id, patch); } catch (e) { console.error('library column not saved', e && e.message ? e.message : String(e)); } };
  const bump = async (lib, row, now) => { const rev = LS.revOf(row) + 1; await tryUpdate(lib, row.id, { rev }); await tryUpdate(lib, row.id, { updated: now }); return rev; };
  const NOT_READY = () => out(503, { error: "Greenroom can't move sessions to Recently deleted yet (the LibSession table needs its trashed column).", code: 'not_ready' });
  const dsTime = (ms) => new Date(ms).toISOString().replace('T', ' ').replace('Z', '').replace('.', ':');

  async function rename({ lib, me, row, grant, body, now }) {
    if (!grant.canEdit) return err(403, 'Only the owner and people who can edit can rename a session.');
    if (LS.isTrashed(row)) return err(404, 'not found');
    const title = clean(body.title, 80);
    if (!title) return err(400, 'Give the session a name.');
    const c = LS.revCheck(row, body.baseRev);
    if (!c.ok) return out(409, { error: 'conflict', title: row.title || 'Untitled session', rev: c.rev });
    await lib.update('LibSession', row.id, { title });
    const rev = await bump(lib, row, now);
    return out(200, { id: String(row.id), title, rev });
  }

  // The WorkDrive permissions follow: gone while it is in Recently deleted, back when it is restored. A hiccup is retried by the grants sweep.
  const grantsFollow = async (req, row) => { if (grants) { try { await grants.changed(req)(String(row.id), null); } catch (_) { /* the sweep tries again */ } } };
  // What hangs off a session that is leaving (a link open to anyone). Never in the way of the delete itself.
  async function gone(lib, row) {
    try { if (onGone) await onGone(lib, row); } catch (e) { console.error('library: not everything of a session was removed', e && e.message ? e.message : String(e)); }
  }

  async function trash({ lib, me, row, req, now }) {
    if (String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can delete a session.');
    if (LS.isTrashed(row)) return out(200, { id: String(row.id), ...LS.trashedView(row), rev: LS.revOf(row) });
    let stored = false;
    for (const v of [now, new Date(now).toISOString(), dsTime(now)]) {
      try { await lib.update('LibSession', row.id, { trashed: v }); } catch (_) { continue; }
      if (LS.isTrashed(await rowOf(lib, row.id))) { stored = true; break; }
    }
    if (!stored) return NOT_READY();
    await gone(lib, row);
    const rev = await bump(lib, row, now);
    await grantsFollow(req, row);
    const back = await rowOf(lib, row.id);
    return out(200, { id: String(row.id), ...LS.trashedView(back), rev });
  }

  async function restore({ lib, me, row, req, now }) {
    if (String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can restore a session.');
    if (!LS.isTrashed(row)) return out(200, { id: String(row.id), rev: LS.revOf(row) });
    await lib.update('LibSession', row.id, { trashed: null });
    if (LS.isTrashed(await rowOf(lib, row.id))) { await lib.update('LibSession', row.id, { trashed: '' }); if (LS.isTrashed(await rowOf(lib, row.id))) return NOT_READY(); }
    await grantsFollow(req, row);
    return out(200, { id: String(row.id), rev: await bump(lib, row, now) });
  }

  // L17: everything of a session, for good. WorkDrive first (it can fail: then nothing else is touched and the purge is tried again).
  async function purgeRow({ lib, row, store, req }) {
    // People first: every share and WorkDrive permission goes before the copy does (grants retries a permission WorkDrive would not give up).
    const access = makeSessionAccess({ lib, onChange: grants ? grants.changed(req) : null });
    for (const a of await lib.select('LibAccess', { session: String(row.id) })) if (a.role !== 'owner') await access.revoke(row, a.email);
    if (packages && packages.purgeCopy) { const bad = await packages.purgeCopy({ lib, row, req }); if (bad) return bad; }
    else for (const t of ['LibVersion', 'LibRender', 'LibPackage', 'LibSectionClip']) for (const r of await lib.select(t, { session: String(row.id) })) await lib.remove(t, r.id);
    for (const a of await lib.select('LibAccess', { session: String(row.id) })) await lib.remove('LibAccess', a.id);
    for (const g of await lib.select('LibGrant', { session: String(row.id) })) await lib.remove('LibGrant', g.id);
    // The ledger, the notes and the audience's questions belong to the room (its code, its session key), shared by every visit of it. With no other
    // visit left they all go; while another row uses the room, only this visit's own items do (visit-rules.js).
    if (store) {
      try {
        const key = await ledgerKeyOf({ store, row });
        const visit = await makeVisits(lib, clock(), { strict: true })({ ...row, session_key: isLedgerKey(row.session_key) ? row.session_key : key });
        const shared = visit.others.length > 0 || (!!row.code && (await lib.select('LibSession', { code: row.code })).some((r) => String(r.id) !== String(row.id)));
        if (!shared) {
          if (key && isLedgerKey(key) && typeof store.deleteSessionLedger === 'function') await store.deleteSessionLedger(key);
          if (row.code && typeof store.deleteCrewRecords === 'function') await store.deleteCrewRecords(row.code);
          if (row.code && typeof store.deleteQuestions === 'function') await store.deleteQuestions(row.code);
        } else if (num(row.started) > 0) {
          if (key && isLedgerKey(key) && typeof store.deleteSessionEvents === 'function') await store.deleteSessionEvents(key, eventsToPurge(await store.listSessionEvents(key), visit).map((e) => e.eid));
          if (row.code && typeof store.deleteCrewRecordsBetween === 'function') await store.deleteCrewRecordsBetween(row.code, visit.from, visit.to);
          if (row.code && typeof store.deleteQuestionsBetween === 'function') await store.deleteQuestionsBetween(row.code, visit.from, visit.to);
        }
      } catch (e) { console.error('library purge: ledger not removed', e && e.message ? e.message : String(e)); }
    }
    await gone(lib, row);
    await lib.remove('LibSession', row.id);
    return null;
  }

  async function purgeNow({ lib, me, row, store, req }) {
    if (String(row.owner_id) !== String(me.userId)) return err(403, 'Only the owner can delete a session for good.');
    if (!LS.isTrashed(row)) return err(409, 'not_trashed');
    const bad = await purgeRow({ lib, row, store, req });
    return bad && bad.status >= 400 ? err(503, 'The cloud copy could not be removed yet. Try again.') : out(200, { ok: true, id: String(row.id) });
  }

  // Trashed more than 30 days ago: purged, a few at a time, never stopping the caller.
  async function purgeDueOf({ lib, rows, store, req, now, max = 5 }) {
    let n = 0;
    for (const r of rows) {
      if (n >= max) break;
      if (!LS.purgeDue(r, now)) continue;
      n++;
      try { await purgeRow({ lib, row: r, store, req }); } catch (e) { console.error('library purge failed', e && e.message ? e.message : String(e)); }
    }
    return n;
  }
  async function sweep(req, store) {
    const now = clock();
    if (sweeping || now - lastSweep < 3600000) return;
    lastSweep = now; sweeping = true;
    try { const lib = libFor(req); await purgeDueOf({ lib, rows: (await lib.select('LibSession', {})).filter((r) => LS.isTrashed(r)), store, req, now, max: 10 }); } finally { sweeping = false; }
  }
  // The scheduled purge (the cleanup cron calls it through an AppSail endpoint): not throttled by the hourly request sweep, a few more rows at a time.
  // Answers how many rows it purged; `busy` when a sweep is already running.
  async function sweepNow(req, store, max = 25) {
    if (sweeping) return { busy: true, purged: 0 };
    sweeping = true; lastSweep = clock();
    try { const lib = libFor(req); const purged = await purgeDueOf({ lib, rows: (await lib.select('LibSession', {})).filter((r) => LS.isTrashed(r)), store, req, now: clock(), max }); return { busy: false, purged }; } finally { sweeping = false; }
  }

  async function listTrashed({ lib, me, store, req, now }) {
    const trashedOf = async () => (await lib.select('LibSession', { owner_id: me.userId })).filter((r) => LS.isTrashed(r));
    let rows = await trashedOf();
    if (await purgeDueOf({ lib, rows, store, req, now })) rows = await trashedOf();
    rows.sort((a, b) => LS.trashedAt(b.trashed) - LS.trashedAt(a.trashed));
    return out(200, { sessions: rows.map((r) => summary(r, true, 'owner', now, ctx)) });
  }

  // L18: the caller's own rows only.
  async function mergeDuplicates({ lib, me }) {
    const mine = await lib.select('LibSession', { owner_id: me.userId });
    const pk = new Set((await lib.select('LibPackage', { owner_id: me.userId })).map((p) => String(p.session)));
    const plan = LS.mergePlan(mine.map((r) => ({ id: String(r.id), code: r.code || '', session_key: r.session_key || '', started: num(r.started), ended: num(r.ended), hasPackage: pk.has(String(r.id)), trashed: r.trashed })));
    const merged = [];
    for (const { from, into } of plan) {
      const dup = mine.find((r) => String(r.id) === from), target = mine.find((r) => String(r.id) === into);
      for (const t of ['LibPackage', 'LibVersion', 'LibRender']) for (const r of await lib.select(t, { session: from })) await lib.update(t, r.id, { session: into });
      const have = new Set((await lib.select('LibAccess', { session: into })).map((a) => a.email));
      for (const a of await lib.select('LibAccess', { session: from })) { if (have.has(a.email)) await lib.remove('LibAccess', a.id); else { await lib.update('LibAccess', a.id, { session: into }); have.add(a.email); } }
      const gHave = new Set((await lib.select('LibGrant', { session: into })).map((g) => g.email));
      for (const g of await lib.select('LibGrant', { session: from })) { if (gHave.has(g.email)) await lib.remove('LibGrant', g.id); else { await lib.update('LibGrant', g.id, { session: into }); gHave.add(g.email); } }
      if (dup && target && dup.youtube_id && !target.youtube_id) await lib.update('LibSession', into, { youtube_id: dup.youtube_id });
      await lib.remove('LibSession', from);
      merged.push({ from, into });
    }
    return out(200, { merged });
  }

  async function writeGate(me, headers) { return me.deviceId || fromOurPage(headers) ? null : err(403, 'forbidden'); }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {}, store, now = clock() }) {
    const isPk = /^\/api\/library\/packages\/?$/.test(path || '');
    const isMerge = /^\/api\/library\/merge-duplicates\/?$/.test(path || '');
    const m = isPk || isMerge ? [null, ''] : /^\/api\/library\/sessions(?:\/(.*?))?\/?$/.exec(path || '');
    if (!m) return null;
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    const lib = libFor(req);
    const access = makeSessionAccess({ lib, onChange: grants ? grants.changed(req) : null });
    const copies = makeCloudCopies({ lib, thumbFor: packages && packages.thumbFor });
    if (isMerge) {
      if (method !== 'POST') return err(405, 'method not allowed');
      const g = await writeGate(me, headers); if (g) return g;
      try { return await mergeDuplicates({ lib, me }); } catch (e) { console.error('library error', e && e.message ? e.message : String(e)); return err(503, 'That did not work. Try again.'); }
    }
    if (isPk) {
      if (!packages) return err(404, 'not found');
      if (method === 'POST') return await packages.create({ lib, me, body: body || {}, headers, now });
      if (method === 'GET') { try { return await packages.mine({ lib, me, now, req }); } catch (e) { console.error('library error', e && e.message ? e.message : String(e)); return err(503, 'That did not work. Try again.'); } }
      return err(405, 'method not allowed');
    }
    const parts = (m[1] || '').split('/').filter(Boolean);
    try {
      if (parts.length === 0) {
        if (method === 'GET' && query && String(query.trashed) === '1') return await listTrashed({ lib, me, store, req, now });
        if (method === 'GET') return await list({ lib, access, copies, me, store, now, req });
        if (method === 'POST') { const g = await writeGate(me, headers); return g || await save({ lib, access, me, body: body || {}, headers, store, req, now }); }
        return err(405, 'method not allowed');
      }
      const id = parts[0];
      if (!ID_RE.test(id)) return err(404, 'not found');
      const row = (await lib.select('LibSession', { id }))[0];
      const grant = row ? await access.grantFor(row, me) : null;
      // A session the reader may not see is the same answer as one that is not there.
      if (!row || !grant) return err(404, 'not found');
      if (parts.length === 1) {
        if (method === 'GET') return await detail({ lib, access, copies, me, row, grant, store, now, req });
        if (method === 'PATCH' || method === 'DELETE') {
          const g = await writeGate(me, headers); if (g) return g;
          if (method === 'DELETE') return await purgeNow({ lib, me, row, store, req });
          const cid = LS.cidOf((body || {}).cid), ck = me.userId + ':' + id + ':patch';
          const seen = cid && cids.get(ck, cid); if (seen) return seen;
          const r = await rename({ lib, me, row, grant, body: body || {}, now });
          if (cid) cids.set(ck, cid, r);
          return r;
        }
        return err(405, 'method not allowed');
      }
      if ((parts[1] === 'trash' || parts[1] === 'restore') && parts.length === 2) {
        if (method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        const cid = LS.cidOf((body || {}).cid), ck = me.userId + ':' + id + ':' + parts[1];
        const seen = cid && cids.get(ck, cid); if (seen) return seen;
        const r = parts[1] === 'trash' ? await trash({ lib, me, row, req, now }) : await restore({ lib, me, row, req, now });
        if (cid) cids.set(ck, cid, r);
        return r;
      }
      if (parts[1] === 'team' && parts.length === 2) {
        if (method !== 'GET') return err(405, 'method not allowed');
        return grant.isOwner ? out(200, { team: await teamFor(lib).team(row) }) : err(404, 'not found');
      }
      if (parts[1] === 'preview' && parts.length === 2) return method === 'GET' && packages ? await packages.preview({ lib, me, row, grant, req, now, query }) : err(405, 'method not allowed');
      if (parts[1] === 'sections') {
        if (method === 'POST') { const g = await writeGate(me, headers); if (g) return g; }
        const r = await sec.handle(method, parts.slice(2), { lib, me, row, grant, body: body || {}, headers, req, query, store, now });
        // A section change (the ledger is not the Data Store, so the feed hears nothing by itself): everyone who sees this row, ended or not.
        if (method === 'POST' && parts.length === 2 && r.status < 300 && onSections) { try { await onSections(row); } catch (_) { /* the next refresh shows it */ } }
        return r;
      }
      if (parts[1] === 'renders') return packages ? await packages.renders(method, parts.slice(2), { lib, me, row, grant, body: body || {}, headers, req, query, now }) : err(404, 'not found');
      if (parts[1] === 'play' && parts.length === 2) return method === 'POST' && packages ? await packages.play({ lib, me, row, grant, body: body || {}, headers, req, now }) : err(405, 'method not allowed');
      if (parts[1] === 'package') return packages ? await packages.handle(method, parts.slice(2), { lib, me, row, grant, body: body || {}, headers, req, now }) : err(404, 'not found');
      if (parts[1] === 'youtube') return publisher ? await publisher.handle(method, parts.slice(2), { lib, me, row, grant, body: body || {}, headers, req, now }) : err(404, 'not found');
      if (parts[1] === 'share' || parts[1] === 'unshare') {
        const del = method === 'DELETE' && parts[1] === 'share';
        if (!del && method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        if (parts[1] === 'unshare' || del) return await access.unshare(row, grant, () => (del ? decodeURIComponent(parts[2] || '') : (body || {}).email));
        const sc = await sec.prepareScope({ lib, row, body: body || {}, store, now });
        if (sc.error) return sc.error;
        const email = normEmail((body || {}).email);
        const had = !!email && (await lib.select('LibAccess', { session: row.id })).some((a) => a.email === email && !isPassing(a));
        // "Send again" is for people still on the list: it never adds back somebody who was removed meanwhile.
        if ((body || {}).resend === true && !had) return out(409, { error: 'That person no longer has access, so nothing was sent.', code: 'no_access' });
        const r = await access.share(row, grant, (body || {}).email, (body || {}).role, sc.scope);
        // The person is told by email when they are new (or the sharer asks again with resend); what happened rides on the answer and never fails the share.
        if (r.status === 200 && email && deliver && (!had || (body || {}).resend === true)) {
          const mode = (body || {}).role === 'edit' ? 'edit' : 'view';
          let sent = { mail: 'failed' };
          try { sent = await deliver({ req, me, to: email, what: 'share', content: SM.mailFor({ ownerName: me.name || me.email, title: row.title || 'Untitled session', mode, link: SM.sessionLink(origin(req), row.id, (body || {}).room === true), room: (body || {}).room === true }) }); } catch (e) { console.error('share mail not sent', e && e.message ? e.message : String(e)); }
          return out(200, { ...r.body, delivery: SM.deliveryOf(email, sent, { from: mailFrom() }) });
        }
        return r;
      }
      if (parts[1] === 'close' && parts.length === 2) {
        if (method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        const closed = await closeRow({ lib, me, row, body: body || {}, now });
        if (closed.status === 200) await endOfRoom({ lib, req, id: row.id });
        return closed;
      }
      if (parts[1] === 'discard' && parts.length === 2) {
        if (method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        return await discard({ lib, access, me, row, grant, store });
      }
      if (parts[1] === 'event' && parts.length === 2) {
        if (method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        return await macEvent({ me, row, grant, body: body || {}, store, now });
      }
      if (parts[1] === 'console' && parts.length === 2) {
        if (method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        return await openConsole({ me, row, now, store, lib, headers, req });
      }
      if (parts[1] === 'video' && parts.length === 2) {
        if (method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        if (!grant.canSetVideo) return err(403, 'Only the owner can set the video.');
        const raw = (body || {}).youtube;
        const yt = raw === '' ? '' : youtubeId(String(raw || ''));
        if (raw !== '' && !yt) return err(400, 'That is not a YouTube link.');
        // An upload still owing this session its link (youtube-publish.js) must not undo what the owner sets now, so that goes first.
        for (const j of await lib.select('YouTubeJob', { session: String(row.id), state: 'done' })) if (j.error_code === 'link') await lib.update('YouTubeJob', j.id, { error_code: '' });
        await lib.update('LibSession', row.id, { youtube_id: yt });
        return out(200, { ok: true, youtubeId: yt });
      }
      return err(404, 'not found');
    } catch (e) {
      console.error('library error', e && e.message ? e.message : String(e));
      return err(503, 'That did not work. Try again.');
    }
  }
  return { handle, sweep, sweepNow, sweepGone, endedByServer, teamFor };
}

module.exports = { makeLibrary, youtubeId, normEmail, EMAIL_RE };
