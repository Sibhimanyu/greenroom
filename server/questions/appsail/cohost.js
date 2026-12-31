'use strict';
// Stage co-host path (docs/specs/stage-cohost.md C7): a browser runs the console through this server; the Mac stays
// the one source of truth. Everything here is in memory (a restart means the Mac calls /open again and co-hosts
// rejoin with their saved tokens). Mirrors stage.js: same host key, same knock idea, SSE plus polling.
//
//  host (X-Host-Key of the questions session)
//   POST /api/cohost/<code>/open          {}                       -> {ok}   (makes the room; again = no change; `created` says which. A room made after a server restart starts its signal numbers at the process start time)
//   GET  /api/cohost/<code>/cohosts                                -> {cohosts, knocks}
//   POST /api/cohost/<code>/admit         {id, allow, role?}       -> {ok, role}   (role operator|moderator, default moderator; operators <= 2, moderators <= 15: 409; C10)
//   POST /api/cohost/<code>/role          {id, role}               -> {ok, role}   (promote or demote a crew member; same seat limits)
//   POST /api/cohost/<code>/remove        {id}                     -> {ok}
//   POST /api/cohost/<code>/owner-control {allow}                  -> {ok, allow}   (L11: "Allow owner remote control", default on; off removes the owner's web consoles and refuses new ones)
//   POST /api/cohost/<code>/state         {rev, state}             -> {ok, watching}
//   POST /api/cohost/<code>/levels        {levels}                 -> {ok, watching}
//   POST /api/cohost/<code>/preview       raw JPEG <= 150 KB       -> {n, watching}   (a room's audience screen: ?pic=audience; `pictures` says which are looked at)
//   POST /api/cohost/<code>/thumb/<key>   raw JPEG <= 20 KB        -> {ok, rev}
//   GET  /api/cohost/<code>/host/stream?after=   SSE, event "host"   |   GET .../host/actions?after= polling
//   POST /api/cohost/<code>/ack           {id, ok, error?, message?} -> {ok}
//   POST /api/cohost/<code>/records/done  {seq}                    -> {ok, done}   (the Mac has everything up to seq: K4.2)
//   host GET .../records?after=  every note and message {records, last}; host POST .../note, .../note/<id>, .../message: as the crew's, `by`/`from` is the host
//   (the host stream also carries event `record` {record}, SSE id = seq, replayed after ?records=<seq>; built locally, not deployed: docs/specs/crew-catalyst-sync.md)
//   GET  /api/cohost/<code>/reactions?after=<bucket_ms>   closed audience-reaction buckets {buckets:[{t,take,counts}], last, more, open}   (host key; the Mac saves them)
//   host stream and host/actions also carry {type:"taps", data:{recent:{emoji:n}}}: questions-page taps since the last one, at most 1/s
//   host stream also nudges (seq 0, no SSE id): {type:"reactions"} at most every 5 s, {type:"reactionSet", data:{enabled, emoji}}, {type:"title", data:{title, by}}
//   GET  /api/cohost/<code>/upload/<id>   the uploaded file (raw)  |   POST .../upload/<id>/delete
//  co-host (browser: ?t=<cohostToken>, or header X-Cohost-Token)
//   POST /api/cohost/join                 {code, cohostToken} -> {code, id, cohostToken, role}   (REJOIN only, with a token allowed before the sign-in-only change; anything else is 410 {code:'invite_only'}: the crew joins through an invite, joinInvited() below)
//   the owner's console (L11): library.js POST /api/library/sessions/<id>/console -> ownerJoin() below: {code, id, cohostToken, role: operator, owner: true}; no knock, not counted in the cap
//   GET  /api/cohost/<code>/knock         -> {state}
//   GET  /api/cohost/<code>/stream        SSE: state, preview, cohosts, levels, ack, bye   |   GET .../poll?rev=&ack=
//   GET  /api/cohost/<code>/preview       latest JPEG        |   GET .../thumb/<key>   (403 "Only operators see the live picture." for a moderator: no preview, thumbnail or levels for moderators; `watching` counts operators only)
//   POST /api/cohost/<code>/action        {id, rev, type, ...args} -> {ok, seq}   (403 "That needs an operator." for an operator-only type from a moderator)
//   GET|POST /api/cohost/<code>/reaction-set  {enabled?: bool, emoji?: [5 distinct single emoji]} -> {ok, enabled, emoji}   (host key or ANY crew member; GET reads; audience reactions, stage-mode.md S9)
//   POST /api/cohost/<code>/title    {title}   -> {ok, title}   (host key or an operator; 403 "That needs an operator." for a moderator; 1 to 80 characters; the session's name)
//   the crew stream also carries `reactions` {t, recent, total} (<= 1/s while taps come in), `reactionSet` {enabled, emoji, by?} and `title` {title, by}
//   POST /api/cohost/<code>/question {cid?, action, questionId?, text?, on?} -> {ok, ...}   (crew question moderation, straight to the server; crew.md K8)
//   POST /api/cohost/<code>/note          {cid, text}              -> 201 {record}   (K2/K3; the same cid again returns the first record)
//   POST /api/cohost/<code>/note/<id>     {cid, text} | {cid, deleted}  -> {record}   (author or host only)
//   POST /api/cohost/<code>/note/<id>/react {cid, reaction, on}  -> {record}   (reaction: +1|done|on-it|important; one entry per person per reaction; a new version of the note; 404 on a deleted note)
//   POST /api/cohost/<code>/message       {cid, to, text}          -> 201 {record}   (to = a crew id or "host"; private to the two)
//   POST /api/cohost/<code>/view          {shown}                  -> {ok}           (the page is on screen or not: crew-view.js)
//   GET  /api/cohost/<code>/records?after=<seq>  -> {records, last}   (all notes, only this person's messages)
//   the crew stream also carries `record` {record} (SSE id = seq, replayed after ?records=<seq>) and `mac` {online, seenAt} (K5)
//   POST /api/cohost/<code>/upload        {name, size, type}  -> {uploadId, chunkBytes, chunks}
//   POST /api/cohost/<code>/upload/<id>/chunk?n=   raw bytes   |   POST .../upload/<id>/finish
//
// handle() returns {status, body} | {status, raw, contentType, headers?} | {stream: {...}} (app.js hands that to subscribe()).

const crypto = require('node:crypto');
const R = require('./rules');
const C = require('./cohost-rules');
const { findTeamSession } = require('./team');
const S = require('./stage-rules');
const { hashKey, sameHash, handle: coreHandle, keepOnScreen } = require('./core');
const L = require('./ledger-rules');
const SR = require('./section-rules');
const LV = require('./live-rules');   // live-truth.md: host liveness, room state, the gate, take stamps   // sections.md: section events on the ledger
const { makeLedger } = require('./ledger');
const { makeLocalFanout } = require('./fanout');
const { makeMemoryFiles, keys: LK } = require('./live-files');
const { makeChatFiles } = require('./chat-files');
const { makeCrewView } = require('./crew-view');
const { makeMemoryCache } = require('./live-cache');
const { makeRoomStore } = require('./room-store');
const { makeCrewStore, toRecord, fromRecord } = require('./crew-store');
const { makeMailStore } = require('./mail-store');
const { instanceId } = require('./instance');

const PREVIEW_LOCAL_MS = 1000;    // a preview this instance received in the last second is served from memory
const THUMB_LOCAL_MS = 30 * 1000;
const ETAG_N = (v) => (typeof v === 'string' ? (/^(?:W\/)?"?(\d+)"?$/.exec(v.trim()) || [])[1] : undefined);

// ?records=<seq> on a stream asks for the records after seq to be replayed (absent: none, the page pulls GET /records).
const recordsAfterOf = (q) => (q && q.records !== undefined && /^\d+$/.test(String(q.records)) ? L.cursorOf(q.records) : null);   // a digit string
const out = (status, body) => ({ status, body });
const err = (status, error, extra = {}) => out(status, { error, ...extra });
const INVITE_ONLY = 'The crew joins by invite now. Ask the host to add your email.';

// How big a body app.js should read for a request: {raw: bytes} for binary routes, else {json: chars}.
function limitsFor(method, path) {
  if (method !== 'POST') return { json: 1000 };
  const p = String(path || '');
  if (/\/preview\/?$/.test(p)) return { raw: C.MAX_PREVIEW_BYTES };
  if (/\/thumb\/[^/]+\/?$/.test(p)) return { raw: C.MAX_THUMB_BYTES };
  if (/\/(upload|file)\/[^/]+\/chunk\/?$/.test(p)) return { raw: C.CHUNK_BYTES };
  if (/\/state\/?$/.test(p)) return { json: C.MAX_STATE_JSON + 1024 };
  if (/\/(note|message)(\/[^/]+)?\/?$/.test(p) || /\/file\/[^/]+\/finish\/?$/.test(p)) return { json: 16000 };
  return { json: 10000 };
}

// requireSignIn (accounts.md A1): an OPERATOR counts as an operator only once the crew session is bound to a signed-in Catalyst user
// (POST .../signin reads the user from the request's own session, never from anything the page sends). Until then the server treats
// the person as a moderator for every gate and answers an operator-only call with NEEDS_SIGNIN. app.js turns it on; tests opt in.
// `fanout` carries what happened to every stream that cares (fanout.js: in this process, or relayed between AppSail instances); `onLive(audienceCode, key, publicValue, at, states)` is
// the audience's side of a live value (app.js pushes it to the ask pages at once); `ledger` is injectable for tests.
function makeCohost({ randomBytes = crypto.randomBytes, setInterval: setIv = setInterval, sseHeartbeatMs = LV.BEAT_MS, startSeq = Date.now(), clock = Date.now, requireSignIn = false, fanout = makeLocalFanout(), onLive = null, onRemoved = null, beforeRemove = null, doorOpen = async () => false, doorQuiet = async () => false, doorOff = async () => false, onLeft = null, onAway = null, onRole = null, onRoomState = null, onRoom = null, onEnded = null, onCrewJoined = null, changes = null, liveTruth = false, ledger: injected = null, refreshMs, legacyKnock = false, liveCache = null, files = null, claimSettleMs = 300, crewSettleMs = 0, mailSettleMs = 300, instanceId: INSTANCE = instanceId } = {}) {
  // Phase 3 (resilient-cloud-design.md): the live bytes (upload chunks, thumbnails, the preview) go to `files` (Stratus: live-files.js), their small facts to `liveCache`
  // (get/put/del, never throw; phase 1's live-cache.js). Both default to this process, which is right while AppSail runs one instance.
  const lcache = liveCache || makeMemoryCache({ clock });
  // Phase 4a: the shared half of a room (rm, rc, rh, rx, re) lives in room-store.js over the same cache.
  const rs = makeRoomStore({ cache: lcache, clock, instanceId: INSTANCE, settleMs: claimSettleMs });
  // Phase 4b: the crew roster (cm, cr, ct) is shared the same way (crew-store.js). room.cohosts stays this instance's working copy (streams, rate limits).
  const cs = makeCrewStore({ cache: lcache, clock, settleMs: crewSettleMs });
  // Phase 4c: the Mac's mailbox, the acks and the shared small facts (mail-store.js). Only when the fan-out reaches other instances (fanout.kind 'poll'); with one
  // instance everything below stays in this process exactly as before (room.box, room.acks, room.owners).
  const shared = fanout.kind === 'poll';
  const ACK_CAP = shared ? Infinity : 1e12;
  const ms = makeMailStore({ cache: lcache, clock, instanceId: INSTANCE, settleMs: mailSettleMs });
  const CREW_FRESH_MS = 10000;   // a member's record is read again after this long (a removal on another instance is also pushed by the `crew` hint)
  const bytes = files || makeMemoryFiles();
  // legacyKnock (crew-signin-only.md): off in production. The crew joins by invite only; a code takes no new knock (410 invite_only), and only a token
  // that was already allowed before this change rejoins. Tests that exercise the admit side (seats, roles, records) switch it on to make crew quickly.
  // liveTruth (live-truth.md): the gate for items, host liveness (lost after 20 s, ended after 10 min), the auto section and the 410 for an ended code. app.js turns it on; tests opt in.
  const rooms = new Map();      // questions code -> room
  const roomByKey = new Map();  // session key -> room (the ledger and the fan-out speak in session keys)
  const ledger = injected || makeLedger({
    clock,
    ...(refreshMs !== undefined ? { refreshMs } : {}),
    // A version or a value another instance wrote (found by a refresh) only reaches THIS process's streams; the ones made here also go to the fan-out.
    onEvent: (key, ev, o) => (o && o.foreign ? deliverLocal(key, { type: 'record', event: ev }) : fanout.publish(key, { type: 'record', event: ev })),
    onState: (key, stateKey, value, seq, at, o) => (o && o.foreign ? deliverLocal(key, { type: 'live', key: stateKey, value, at }) : fanout.publish(key, { type: 'live', key: stateKey, value, at })),
  });
  const deliverLocal = (key, msg) => { const r = roomByKey.get(key); if (r) deliverTo(r, msg); };

  let streamTotal = 0;
  const perIp = new Map();

  // room: { code, hostHash, expiresAt, box (host mailbox), hostStreams:Set, streams:Set (co-host),
  //         cohosts: Map<id, cohost>, state:{rev, state}|null, stateAt, preview:{n, buf, at}|null, thumbs: Map<key,{rev,buf}>,
  //         uploads: Map<id, upload>, owners: Map<actionId, cohostId>, acks: [{seq,to,id,ok,error,message}], ackSeq, levelsAt, lastWatching }
  // cohost: { id, name, kind, label, tokenHash, state: pending|allowed|declined|expired, at, joinedAt, rate:{...} }

  const hex = (n) => randomBytes(n).toString('hex');

  function hostPush(room, type, data, now) {
    if (shared && room.key) {
      // The message is stored for every instance (it.stored resolves when a 200 may be said), then the Mac's stream (here or on another instance) delivers it in order.
      const it = ms.make(sk(room), { to: 'host', type, data });   // stamped with this instance's clock, not the caller's `now`: settle compares them
      it.stored = ms.put(sk(room), it).then(() => { fanout.publish(room.key, { type: 'hint', part: 'mail', at: clock() }); return drainMail(room); }).catch(() => false);
      return it;
    }
    const it = S.pushSignal(room.box, { to: 'host', type, data }, now);
    for (const e of room.hostStreams) { try { e.res.write(hostFrame(it)); } catch (_) { /* gone */ } }
    return it;
  }
  // LS4: the page sent the same action again (`again`): the answer it may have missed is given again; with no answer kept, the Mac is told
  // again (it runs an id once and answers a repeat with what it answered before). Only the sender's own id.
  async function repeatAction(room, me, action, now) {
    let owner = room.owners.get(action.id);
    if (!owner && shared) owner = await lcache.get('ao:' + sk(room) + ':' + action.id);
    if (owner !== me.id) return;
    if (shared) {
      const kept = (await ms.read(sk(room), { to: me.id, after: 0, settle: false, types: ['ack'] })).items.filter((x) => x.data.id === action.id).pop();
      if (kept) { await ms.send(sk(room), { to: me.id, type: 'ack', data: kept.data, ref: action.id }); fanout.publish(room.key, { type: 'hint', part: 'mail', at: clock() }); drainMail(room).catch(() => {}); return; }
    } else {
      const kept = room.acks.filter((x) => x.to === me.id && x.id === action.id).pop();
      if (kept) {
        const item = { ...kept, seq: ++room.ackSeq };
        room.acks.push(item);
        while (room.acks.length > C.ACK_KEEP) room.acks.shift();
        send(room, 'ack', { seq: item.seq, id: item.id, ok: item.ok, error: item.error, message: item.message }, { id: item.seq, only: me.id });
        return;
      }
    }
    const it = hostPush(room, 'action', action, now);
    if (it.stored) await it.stored;
  }
  // ---- Delivery of the shared mailbox to the streams held HERE. The Mac's stream has a cursor (messages come in seq order, only once settled); a crew stream
  // has the set of ack seqs it has sent (an ack written a moment late with a lower seq is still delivered).
  function drainMail(room) {
    if (!shared || !room.key) return Promise.resolve();
    if (room.draining) { room.drainAgain = true; return room.draining; }
    room.draining = (async () => {
      await null;   // never finish before `room.draining` is set
      try {
        do {
          room.drainAgain = false;
          if (room.hostStreams.size) {
            const streams = [...room.hostStreams];
            const min = Math.min(...streams.map((e) => e.cursor || 0));
            const r = await ms.read(sk(room), { to: 'host', after: min, settle: true });
            for (const it of r.items) for (const e of streams) if (it.seq > (e.cursor || 0) && room.hostStreams.has(e)) { try { e.res.write(hostFrame(it)); } catch (_) { /* gone */ } e.cursor = it.seq; }
            if (r.later) later(room, r.later);
          }
          if (room.streams.size) {
            const ids = new Set([...room.streams].map((e) => e.cohost.id));
            for (const id of ids) {
              const mineStreams = [...room.streams].filter((e) => e.cohost.id === id);
              const r = await ms.read(sk(room), { to: id, after: Math.min(...mineStreams.map((e) => e.after || 0)), settle: false, skip: (seq) => mineStreams.every((e) => e.sent.has(seq) || seq <= (e.after || 0)) });
              for (const it of r.items) for (const e of mineStreams) {
                if (e.sent.has(it.seq) || it.seq <= (e.after || 0)) continue;
                if (it.type === 'ack-received' && clock() - it.at > 10000) continue;
                e.sent.add(it.seq); if (e.sent.size > 300) e.sent.delete(e.sent.values().next().value);
                try { e.res.write(ackFrame(it)); } catch (_) { /* gone */ }
              }
            }
          }
        } while (room.drainAgain);
      } catch (_) { /* the next poke tries again */ }
    })();
    const p = room.draining;
    p.then(() => { if (room.draining === p) room.draining = null; });
    return p;
  }
  // A hint is one key per room, so a hint from another instance can overwrite ours before it is read: while a stream is open here the mailbox is also read on a timer.
  function mailTimer(room) {
    if (!shared || room.mailTimer) return;
    room.mailTimer = setIv(() => {
      if (!room.hostStreams.size && !room.streams.size) { clearInterval(room.mailTimer); room.mailTimer = null; return; }
      drainMail(room).catch(() => {});
      if (room.streams.size) syncState(room, true).catch(() => {});
    }, 1000);
    if (room.mailTimer && room.mailTimer.unref) room.mailTimer.unref();
  }
  // A message young enough to be unsettled: look again when it is old enough (a real timer; tests also drain from the room's clock step).
  function later(room, msLeft) {
    if (room.drainTimer) return;
    room.drainTimer = setTimeout(() => { room.drainTimer = null; drainMail(room).catch(() => {}); }, Math.min(msLeft, 1000) + 5);
    if (room.drainTimer.unref) room.drainTimer.unref();
  }
  const ackFrame = (it) => (it.type === 'ack-received' ? C.frame('ack', { id: it.data.id, received: true }) : C.frame('ack', { seq: it.seq, id: it.data.id, ok: it.data.ok, error: it.data.error, message: it.data.message }, it.seq));
  const hostFrame = (it) => C.frame('host', { seq: it.seq, type: it.type, data: it.data, at: it.at }, it.seq);

  const allowed = (room) => [...room.cohosts.values()].filter((c) => c.state === 'allowed');
  const connectedIds = (room) => new Set([...room.streams].map((e) => e.cohost.id));
  // The Mac sends previews and levels only while an OPERATOR watches: moderators never get the live feed.
  const localWatchers = (room) => [...room.streams].filter((e) => roleNow(e.cohost) !== 'moderator').map((e) => e.cohost.id);
  // Operators connected anywhere: this instance's streams, plus what the others wrote in rk:<sk> within 15 s (room.remoteWatch, kept fresh by the poller).
  const WATCH_FRESH_MS = 15000;
  const watcherIds = (room) => {
    const ids = new Set(localWatchers(room));
    if (shared && room.remoteWatch) { const t = clock(); for (const [inst, v] of Object.entries(room.remoteWatch)) if (inst !== INSTANCE && v && v.at >= t - WATCH_FRESH_MS) for (const id of v.ids || []) ids.add(id); }
    return ids;
  };
  const watching = (room) => watcherIds(room).size;
  // A Rooms room has two live pictures (day 29): what the recording has, and what the audience screen has. Each page says which it
  // shows (crew-view.js; one that never says shows the recording), so the Mac sends only what somebody is looking at.
  const PICS = ['recording', 'audience'];
  const picOf = (v) => (v === 'audience' ? 'audience' : 'recording');
  const HELD = { recording: ['preview', 'previewAt', 'rp:'], audience: ['previewA', 'previewAAt', 'rpa:'] };
  const lookedAt = (room) => {
    const set = new Set();
    for (const id of watcherIds(room)) {
      const k = room.cohosts.get(id);
      if (!k || views.inView(k) !== false) set.add(picOf(k && k.view && k.view.pic));
    }
    return PICS.filter((p) => set.has(p));
  };
  // What the Mac is told about who watches; outside a room, the count alone as before.
  const forMac = (room) => (room.ofRooms ? { pictures: lookedAt(room) } : {});
  const watched = (room) => ({ count: watching(room), ...forMac(room) });
  // This instance's entry in rk:<sk> (on change, and every 10 s while it has streams); the others read it on the `watch` hint.
  async function shareWatching(room, now = clock()) {
    if (!shared || !room.key) return;
    room.watchAt = now;
    const m = await lcache.mergeMap('rk:' + sk(room), INSTANCE, { ids: localWatchers(room), at: now }, { ttlHours: 1, maxAgeMs: 60000 });
    if (m) room.remoteWatch = m;   // no hint: the others read rk on the 5 s refresh (one hint key per room: another hint would overwrite a crew or mail one)
  }
  async function readWatching(room) {
    const m = await lcache.get('rk:' + sk(room));
    if (m && typeof m === 'object') { room.remoteWatch = m; const n = watching(room); if (n !== room.lastWatching) { room.lastWatching = n; hostPush(room, 'watching', watched(room), clock()); } }
  }
  // The role a person may act as right now: an operator without a signed-in user acts as a moderator (accounts.md A1).
  // A guest at a room's door is exempt: the host's yes is what lets them in (day-27-helpers-again).
  const needsSignIn = (c) => requireSignIn && (c.role || C.DEFAULT_ROLE) === 'operator' && !c.user && !c.guest;
  const roleNow = (c) => (needsSignIn(c) ? 'moderator' : (c.role || C.DEFAULT_ROLE));
  // The refusal for an operator-only call: the sign-in words (with a code the page acts on) for an operator who has not signed in.
  const noOperator = (c) => (needsSignIn(c) ? out(403, { error: C.NEEDS_SIGNIN, code: C.SIGNIN_CODE }) : err(403, C.NEEDS_OPERATOR));
  // A room's Moderator has no switches. Only in a room: an everyday crew moderator keeps what they have.
  async function noSwitches(room, c) {
    if (roleNow(c) !== 'moderator') return false;
    if (shared) await syncState(room, false);
    return !!(room.state && room.state.state && room.state.state.room === true);
  }
  // The crew browsers learn only whether someone is signed in; the Mac (host key) also gets the user id and email.
  const userPart = (c, forHost) => ({ signedIn: !!c.user, needsSignIn: needsSignIn(c), ...(forHost && c.user ? { userId: c.user.id, email: c.user.email } : {}) });
  const publicList = (room, forHost = false) => {
    const on = connectedIds(room);
    return allowed(room).map((c) => ({ id: c.id, name: c.name, kind: c.kind, label: c.label, joinedAt: c.joinedAt, connected: on.has(c.id), role: c.role || C.DEFAULT_ROLE, ...(c.owner ? { owner: true } : {}), ...(c.files ? { files: true } : {}), ...(c.door && forHost ? { door: true } : {}), ...(forHost && c.view ? { inView: views.inView(c) } : {}), ...userPart(c, forHost) }));
  };
  // Binds a crew session to the signed-in user, then tells everybody (the watching count can change) and the Mac.
  function bindUser(room, k, user, now) {
    k.user = { id: user.userId, email: user.email, name: user.name };
    announce(room, now);
    hostPush(room, 'user', { id: k.id, userId: k.user.id, email: k.user.email, name: k.user.name }, now);
    if (roleNow(k) !== 'moderator') for (const pic of PICS) { const had = room[HELD[pic][0]]; if (had) send(room, 'preview', { n: had.n, pic }, { only: k.id }); }
  }

  function send(room, event, data, { id = null, only = null, filter = null } = {}) {
    const text = C.frame(event, data, id);
    for (const e of room.streams) {
      if (only && e.cohost.id !== only) continue;
      if (filter && !filter(e)) continue;
      try { e.res.write(text); } catch (_) { /* gone */ }
    }
  }
  // ---- A room's helper who goes (Leave, or a tab shut for good) is taken off the list. Not a removal: nothing is barred.
  const AWAY_SEAT_MS = 2 * 60000;
  const roomSeat = (room, k) => !k.owner && !!(k.door || (room.state && room.state.state && room.state.state.room === true));
  // When somebody was last heard from, on any instance (their stream may be on another one).
  const seenKey = (room, id) => 'sn:' + sk(room) + ':' + id;
  const seen = (room, k) => {
    const t = clock();
    if (!shared || t - (k.seenPut || 0) < 30000) return;
    k.seenPut = t;
    lcache.put(seenKey(room, k.id), { at: t }, { ttlHours: 1 }).catch(() => {});
  };
  // Whether each page is on its screen: kept with the seat, and the Mac reads the list again when it changes.
  const views = makeCrewView({ cache: lcache, shared, clock, key: (room, id) => 'vw:' + sk(room) + ':' + id, told: (room) => hostPush(room, 'watching', watched(room), clock()) });
  // Who the seat's person is to whoever remembers the host's yes (rooms-helpers): their account, their browser.
  async function tellHelpers(fn, room, k, more) {
    for (const who of fn ? [k.user, k.guest ? { id: k.guest } : null].filter(Boolean) : []) await fn({ key: room.key, user: who, ...more }).catch((e) => console.error('seat not remembered', e && e.message ? e.message : String(e)));
  }
  // `away`: freed for being gone, which frees the place and no more. A Leave also spends the yes.
  async function seatLeft(room, k, now, away = false) {
    await tellHelpers(away ? onAway : onLeft, room, k);
    if (!room.cohosts.has(k.id)) return;
    endCohostStreams(room, k.id, null);
    dropUploads(room, k.id);
    room.cohosts.delete(k.id);
    if (k.rev) { await cs.update(sk(room), k.id, (m) => ({ ...m, left: true })); await cs.remove(sk(room), k.id); }
    crewHint(room);
    announce(room, now);
    hostPush(room, 'watching', watched(room), now);   // the Mac reads the list again on this, a Moderator's going included
  }
  async function freeAway(room) {
    const now = clock();
    for (const k of [...room.cohosts.values()]) {
      if ([...room.streams].some((e) => e.cohost.id === k.id)) { seen(room, k); continue; }
      if (!k.droppedAt || now - k.droppedAt < AWAY_SEAT_MS || !roomSeat(room, k)) continue;
      const last = shared ? await lcache.get(seenKey(room, k.id)) : null;
      if (last && now - last.at < AWAY_SEAT_MS) continue;
      await seatLeft(room, k, now, true);
    }
  }

  // Is this door seat's person gone right now? Their page was here and its stream shut, with nothing heard since; or, on an
  // instance that never had it, unheard of for as long as frees a seat. A seat that never opened a stream has only just arrived.
  async function seatGone(key, crewId) {
    const room = await ensureKey(key);
    if (!room) return false;
    await syncCrew(room);
    const k = room.cohosts.get(crewId);
    if (!k || [...room.streams].some((e) => e.cohost.id === crewId)) return false;
    const last = shared ? await lcache.get(seenKey(room, crewId)) : null;
    if (k.droppedAt) return !last || last.at <= k.droppedAt;
    return !!last && clock() - last.at >= AWAY_SEAT_MS;
  }

  // A room's waiting card and its "… is back." line (what would be shared, and its answer) are the owner's and the operators' alone.
  const OPERATORS_ONLY = ['ask', 'again', 'displays', 'displayChoices', 'shares', 'countdown', 'roomCameras', 'secondCameras', 'background', 'audienceReactions', 'recordingReactions', 'shownReactions'];
  const stateFor = (state, moderator) => {
    if (!moderator || !state.state || state.state.room !== true) return state;
    const people = Array.isArray(state.state.people) ? state.state.people : [];
    const acts = people.some((p) => p && (p.sound || p.video || p.stop));
    if (!acts && !OPERATORS_ONLY.some((k) => state.state[k] !== undefined)) return state;
    const rest = { ...state.state };
    for (const k of OPERATORS_ONLY) delete rest[k];
    // What can be done to a person's sound and camera, and stopping the second camera, is an operator's too.
    if (acts) rest.people = people.map((p) => { if (!p) return p; const { sound, video, stop, ...who } = p; return who; });
    return { rev: state.rev, state: rest };
  };
  function sendState(room) {
    const trimmed = stateFor(room.state, true);
    if (trimmed === room.state) return send(room, 'state', room.state);
    const moderator = (e) => roleNow(e.cohost) === 'moderator';
    send(room, 'state', room.state, { filter: (e) => !moderator(e) });
    send(room, 'state', trimmed, { filter: moderator });
  }
  function endCohostStreams(room, cohostId, bye) {
    for (const e of [...room.streams]) {
      if (cohostId && e.cohost.id !== cohostId) continue;
      if (bye) { try { e.res.write(C.frame('bye', { reason: bye })); } catch (_) { /* gone */ } }
      e.drop(); try { e.res.end(); } catch (_) { /* gone */ }
    }
  }
  // Tell everybody who is connected (and the Mac) when the number of people watching changes.
  function announce(room, now) {
    const n = watching(room);
    send(room, 'cohosts', { cohosts: publicList(room) });
    if (n !== room.lastWatching) { room.lastWatching = n; hostPush(room, 'watching', watched(room), now); }
    if (shared) shareWatching(room, now).catch(() => {});
  }

  // ---- The shared crew roster (crew-store.js). room.cohosts is this instance's working copy; the store is the truth.
  const crewHint = (room) => { cs.invalidate(sk(room)); fanout.publish(room.key, { type: 'hint', part: 'crew', at: clock() }); };
  // onCrewJoined({code, sessionKey, email, userId, name, role}): once per signed-in crew person (operator or moderator; presenters never come through here). The mark is
  // `accessSeeded` on the member's shared record, written with a compare-and-set update, so a rejoin, a second tab or another instance does not fire it again.
  async function crewJoined(room, k) {
    // A seat given at the door (a helper code) is live control only: it never writes who may open the saved session.
    if (!onCrewJoined || !k || !k.user || !k.user.id || !k.rev || k.door) return;
    if (!C.isRole(k.role || C.DEFAULT_ROLE)) return;
    const cur = await cs.get(sk(room), k.id);
    if (!cur || cur.accessSeeded || cur.removed || !cur.userId) return;
    // Two instances (or two tabs) can reach here together: the claim (write, wait, read back) lets exactly one go on; the flag then keeps every later join quiet.
    if (!(await lcache.claim('cs:' + sk(room) + ':' + k.id, INSTANCE + ':' + hex(4), { ttlHours: cs.HOURS, settleMs: claimSettleMs }))) return;
    const w = await cs.update(sk(room), k.id, (m) => ({ ...m, accessSeeded: true }));
    if (w) { k.rev = w.rev; k.vAt = clock(); }
    try { await onCrewJoined({ code: room.code, sessionKey: room.key, email: k.user.email || '', userId: String(k.user.id), name: k.user.name || k.name || '', role: k.keeps || (w && w.role) || k.role || C.DEFAULT_ROLE }); } catch (_) { /* the End-time seedCrew pass still covers it */ }
  }
  const persist = async (room, k) => { const r = await cs.create(sk(room), toRecord(k, 0)); k.rev = r.rev; k.vAt = clock(); return k; };
  // Folds records from the store into the room's copy: new people, newer records, removals. What this instance did not do itself, it tells its own streams and the Mac.
  function applyRecords(room, recs, now = clock()) {
    let changed = false;
    for (const rec of recs) {
      const had = room.cohosts.get(rec.id);
      if (rec.removed) {
        if (had && had.state === 'allowed') { endCohostStreams(room, had.id, rec.left ? null : 'removed'); dropUploads(room, had.id); room.cohosts.delete(had.id); changed = true; }
        continue;
      }
      if (rec.state !== 'allowed') continue;
      if (!had) {
        const k = fromRecord(rec, newCohostRate); k.vAt = clock(); room.cohosts.set(k.id, k); changed = true;
        hostPush(room, 'joined', { id: k.id, name: k.name, kind: k.kind, label: k.label, role: k.role || C.DEFAULT_ROLE, ...(k.owner ? { owner: true } : {}), ...(k.door ? { door: true } : {}), ...userPart(k, true) }, now);
      } else if ((rec.rev || 0) > (had.rev || 0)) {
        const roleChanged = had.role !== rec.role, userChanged = (had.user && had.user.id) !== (rec.userId || undefined);
        const n = fromRecord(rec, () => had.rate);
        Object.assign(had, { name: n.name, label: n.label, role: n.role, user: n.user, moreHashes: n.moreHashes, tokenHash: had.tokenHash || n.tokenHash, rev: n.rev, vAt: clock() });
        if (!n.user) delete had.user;
        if (n.door) had.door = n.door; else delete had.door;
        if (n.keeps !== undefined) had.keeps = n.keeps;
        if (n.said) had.said = n.said;
        if (n.files) had.files = true;
        for (const h of [n.tokenHash, ...n.moreHashes]) if (h && h !== had.tokenHash && !had.moreHashes.includes(h)) had.moreHashes.push(h);
        changed = true;
        if (roleChanged) hostPush(room, 'role', { id: had.id, role: had.role, ...userPart(had, true) }, now);
        else if (userChanged && had.user) hostPush(room, 'user', { id: had.id, userId: had.user.id, email: had.user.email, name: had.user.name }, now);
      } else had.vAt = clock();
    }
    if (changed) announce(room, now);
    return changed;
  }
  async function syncCrew(room) {
    if (!room || !room.key) return false;
    const recs = await cs.list(sk(room));
    // A member this instance holds that the index lost (a racing write) is put back.
    for (const k of room.cohosts.values()) if (k.state === 'allowed' && k.rev && !recs.some((r) => r.id === k.id)) { const r = await cs.get(sk(room), k.id); if (r) { recs.push(r); cs.heal(sk(room), r).catch(() => {}); } }
    return applyRecords(room, recs);
  }
  // A member of this room by token: this process's copy, else the shared roster (ct -> cm). No state filter. A copy not read for CREW_FRESH_MS is read again.
  async function findCohost(room, token) {
    const c = await seatOf(room, token);
    return c && c.door && !(await doorOpen(c.door)) ? null : c;
  }
  // A door seat whose Mac says nothing at all, neither here nor to its room, and never said the room closed: out of reach, not
  // over. Its calls are still refused, but with a 503 that says so, and its stream stays to hear what happens next.
  const unreached = async (room, c) => !!(c && c.door && liveTruth && LV.hostPhase(room.hostSeenAt, clock()) !== 'live' && (await doorQuiet(c.door)));
  const AWAY = () => out(503, { error: 'Can\u2019t reach the host. Try again in a moment.', away: true });
  async function seatOf(room, token) {
    if (typeof token !== 'string' || !token) return null;
    let c = cohostByToken(room, token);
    if (c) {
      if (c.state === 'allowed' && c.rev && clock() - (c.vAt || 0) > CREW_FRESH_MS) {
        const r = await cs.get(sk(room), c.id);
        if (r) applyRecords(room, [r]);
        c = room.cohosts.get(c.id) || null;
      }
      return c;
    }
    const ref = await cs.byToken(hashKey(token));
    if (!ref || ref.sk !== sk(room)) return null;
    const r = await cs.get(ref.sk, ref.crewId);
    if (!r || r.removed) return null;
    const h = hashKey(token);
    applyRecords(room, [{ ...r, tokenHashes: [...(r.tokenHashes || []).filter((x) => x !== h), h] }]);
    return room.cohosts.get(r.id) || null;
  }
  // The room a door seat was given in has closed: the seat goes. Not a removal by the host, so no invite is touched.
  // `why` 'removed': the host took the person's link back (rooms-picks.js).
  async function dropDoorSeat(key, crewId, now = clock(), why = 'closed') {
    const rec = await cs.get(key, crewId);
    if (!rec || rec.removed || !rec.door) return;
    const room = await ensureKey(key);
    if (room) { endCohostStreams(room, crewId, why); dropUploads(room, crewId); room.cohosts.delete(crewId); }
    await cs.remove(key, crewId);
    if (room) { crewHint(room); announce(room, now); hostPush(room, 'watching', watched(room), now); }
  }
  // The same member found again after the seat check demoted it: the copy follows the store.
  async function seatCheck(room, k) {
    if ((k.role || C.DEFAULT_ROLE) !== 'operator' || k.owner) return false;
    const r = await cs.enforceSeats(sk(room), k.id, C.MAX_OPERATORS);
    if (r.demoted) { k.role = 'moderator'; if (r.rev) k.rev = r.rev; }
    return r.demoted;
  }

  // ---- Live truth (live-truth.md): the host is judged by the time of its LAST CALL; the room state comes from the ledger's rec.* events.
  // null while unknown (LS8): this room's ledger could not be read yet, so nothing is said and the pages keep what they showed.
  const roomStateOf = (room, now = clock()) => (liveTruth && !ledger.isLoaded(room.key) ? null : LV.roomState({ events: ledger.recEvents(room.key), hostLost: room.hostLost, now }));
  // Tell every side (crew streams, the presenter stage streams, the audience pages) when the room state changed.
  function publishRoom(room, now = clock(), force = false) {
    const st = roomStateOf(room, now);
    if (!st || (!force && LV.sameRoom(room.lastRoom, st))) return st;
    room.lastRoom = st;
    if (changes) changes.forKey(room.key, 'sessions');   // lost, regained, recording and ended all change what a library list says (one-truth B1)
    send(room, 'room', st);
    if (onRoomState) for (const c of room.codes) { try { onRoomState(c, st); } catch (_) { /* a stage room that is gone */ } }
    if (onRoom) { try { onRoom(room.audienceCode, LV.publicRoom(st)); } catch (_) { /* nobody listening */ } }
    return st;
  }
  // Any call with the host key: the host is there (and a lost host is back).
  // The call is also written to the shared rh (at most every 2 s per instance, at once when the host had been lost); the promise is for callers that want it settled.
  function touchHost(room, now) {
    const wasLost = !!room.hostLost;
    room.hostSeenAt = Math.max(room.hostSeenAt || 0, now);
    if (wasLost) { room.hostLost = false; publishRoom(room, now); }
    return rs.seen(sk(room), now, { force: wasLost }).catch(() => false);
  }
  // Host lost with a take open: a synthetic rec.stop at the last host call time, so no item is stamped into a take that may have ended.
  async function writeSyntheticStop(room, now) {
    const store = room.store;
    await serial(room, async () => {
      try { await loadRecords(room, store); await ledger.refresh(room.key, store); } catch (_) { return; }
      const syn = LV.syntheticStop(ledger.recEvents(room.key), room.hostSeenAt);
      if (!syn) return;
      const ev = { eid: syn.eid, kind: 'rec.stop', cid: syn.cid, by: { id: 'mac', name: hostActor(room).name, role: 'host' }, to: '', at: syn.at, take_ms: syn.take_ms, end_ms: null, take_no: syn.take_no, data: syn.data, deleted: false };
      if (ledger.duplicate(room.key, 'mac', syn.cid)) return;
      try { await ledger.commit(room.key, store, ev); } catch (e) { console.error('live: synthetic stop not written (' + (e && e.message ? e.message : String(e)) + ')'); }
    });
    await closeSectionsAfterStop(room, now);
  }
  // LS3: the host was quiet for a while and the service wrote a synthetic stop, but the Mac says this take still records. The stop is voided
  // (a newer version of the same event), the section it closed is opened again, and the room is published. A real stop is never undone.
  async function reopenTake(room, takeNo, now) {
    const store = room.store;
    const stopMs = await serial(room, async () => {
      const recs = ledger.recEvents(room.key);
      const stop = LV.reopenableStop(recs, takeNo);
      if (!stop) { const was = LV.voidedStop(recs, takeNo); return was && LV.takeState(recs).takeNo === takeNo ? was.take_ms : null; }   // voided before: its section may still be closed
      const ev = { eid: stop.eid, kind: 'rec.void', cid: 'unsyn-' + takeNo + '-' + stop.ver, by: { ...stop.by }, to: '', at: stop.at, take_ms: stop.take_ms, end_ms: null, take_no: takeNo, data: { voids: 'rec.stop' }, deleted: false };
      try { await ledger.commit(room.key, store, ev); } catch (e) { console.error('live: take not opened again (' + (e && e.message ? e.message : String(e)) + ')'); return null; }
      return stop.take_ms;
    });
    const c = stopMs == null ? null : LV.sectionToReopen(ledger.all(room.key), takeNo, stopMs);
    if (!c) return;
    await writeSection(room, store, { id: 'mac', name: hostActor(room).name, role: 'host' }, { cid: 'reopen-' + c.eid + '-' + c.end_ms, kind: 'section.edit', eid: c.eid, take_ms: null, take_no: null, end_ms: null, deleted: false, data: { closedAtStop: false } }, now).catch(() => {});
  }
  // The server closes the open section of a take at its rec.stop (real or synthetic).
  async function closeSectionsAfterStop(room, now) {
    const store = room.store;
    const recs = LV.recsOf(ledger.recEvents(room.key));
    for (const stop of recs.filter((e) => e.kind === 'rec.stop' && e.take_ms != null)) {
      const c = LV.sectionToClose(ledger.all(room.key), stop.take_no, stop.take_ms);
      if (!c) continue;
      await writeSection(room, store, { id: 'mac', name: hostActor(room).name, role: 'host' }, { cid: 'close-' + c.eid + '-' + c.end_ms, kind: 'section.edit', eid: c.eid, take_ms: null, take_no: null, end_ms: c.end_ms, deleted: false, data: { closedAtStop: true } }, now).catch(() => {});
    }
  }
  // The queued section (started while nothing recorded) becomes the first section of the take that just began: take_ms 0, no longer held. True when there was one.
  async function consumeQueuedSection(room, takeNo, now) {
    const store = room.store;
    await ledger.refresh(room.key, store).catch(() => {});
    const q = SR.pendingQueued(ledger.all(room.key));
    if (!q || takeNo == null) return false;
    const w = await writeSection(room, store, { id: 'mac', name: hostActor(room).name, role: 'host' }, { cid: 'queued-' + q.eid + '-' + takeNo, kind: 'section.edit', eid: q.eid, take_ms: 0, take_no: takeNo, end_ms: undefined, deleted: false, data: {} }, now).catch(() => null);
    return !!(w && !w.status);
  }
  // The auto section a take opens with (named for the on-air presenter, else "Part N"); deduped by take number.
  async function writeAutoSection(room, takeNo, now) {
    if (!liveTruth) return;
    const store = room.store;
    await ledger.refresh(room.key, store).catch(() => {});
    const a = LV.autoSectionFor({ events: ledger.all(room.key), takeNo, name: LV.onAirName(room.state && room.state.state) });
    if (!a) return;
    await writeSection(room, store, { id: 'mac', name: hostActor(room).name, role: 'host' }, { cid: a.cid, kind: 'section.start', take_ms: a.take_ms, take_no: a.take_no, end_ms: undefined, deleted: false, data: { name: a.name, source: 'auto', opening: true } }, now).catch(() => {});
  }
  // The gate for items (questions, notes, reactions, chat): null when a take is open and the host is there, else {phase}.
  function gateOf(room, key) {
    if (!liveTruth) return null;
    const g = LV.gate(ledger.recEvents(key), !!(room && room.hostLost));
    return g.ok ? null : g;
  }
  // The shared host liveness (rh) folded into this room: the newest call any instance heard. Local memory alone never decides (the Mac may ping another instance).
  async function refreshHost(room) {
    const rh = await rs.host(sk(room));
    if (rh && rh.seenAt > (room.hostSeenAt || 0)) room.hostSeenAt = rh.seenAt;
    return rh;
  }
  // Called every few seconds: lost after 20 s without a host call, ended by the server after 10 min. Decided from the shared rh. The end claim (rx) makes
  // exactly one instance end the session for everybody (onEnded once); the others only close their own copy of the room.
  async function liveCheck(room, now) {
    if (!liveTruth) return;
    const phase = LV.hostPhase(room.hostSeenAt, now);
    if (phase === 'live') {
      if (room.hostLost) { room.hostLost = false; publishRoom(room, now); }
      return;
    }
    if (!room.hostLost) {
      room.hostLost = true;
      rs.markLost(sk(room), now).catch(() => {});
      writeSyntheticStop(room, now).catch(() => {}).then(() => publishRoom(room, clock()));   // deduped by cid synth-<take>, so every instance may try
      publishRoom(room, now);
    }
    if (phase === 'gone' && !room.ending) {
      room.ending = true;
      const won = await rs.claimEnd(sk(room));
      if (roomByKey.get(room.key) !== room) return;   // already closed meanwhile
      if (won) endRoom(room, now, { reason: 'closed', endedBy: '', at: room.hostSeenAt, unexpected: true }).catch(() => {});
      else { room.noShare = true; endRoom(room, now, { reason: 'closed', endedBy: '', at: room.hostSeenAt, unexpected: false }).catch(() => {}); }
    }
  }

  // ---- Is the Mac there? (K5.1) Online while a host stream is open or a host call came within MAC_ONLINE_MS.
  const macOnline = (room, now) => room.hostStreams.size > 0 || (room.hostSeenAt > 0 && now - room.hostSeenAt <= C.MAC_ONLINE_MS);
  const macFrame = (room, now) => C.frame('mac', { online: macOnline(room, now), seenAt: room.hostSeenAt || null });
  function macCheck(room, now) {
    const on = macOnline(room, now);
    if (on === room.macOn) return;
    room.macOn = on;
    send(room, 'mac', { online: on, seenAt: room.hostSeenAt || null });
  }

  // ---- Crew records on the session ledger (session-ledger.md; the page-facing shapes and calls are still crew-catalyst-sync.md K2/K3).
  // room.key is the session key (never the room code); `room.recs` only keeps what the Mac said it has (K4.2).
  const newRecs = () => ({ doneSeq: '0' });
  const loadRecords = (room, store) => ledger.load(room.key, store, room.storeCode);
  const serial = (room, fn) => ledger.serial(room.key, fn);
  // A person's records after `after` (their notes and their own messages; the host also gets every other kind of event), as the pages know them.
  function recordsFor(room, personId, isHost, after, overlap = true) {
    return ledger.since(room.key, after, { personId, isHost, pageOnly: !isHost, overlap }).map(L.recordFromEvent);
  }
  // A version arrived (made here, or told by another instance): the crew streams that may see it, and a nudge for the Mac.
  function publishRecord(room, ev) {
    const rec = L.recordFromEvent(ev);
    if (ev.kind.startsWith('rec.')) publishRoom(room, clock());
    if (L.isPageKind(ev)) {
      const text = C.frame('record', { record: rec }, rec.seq);
      for (const e of room.streams) if (L.visibleTo(ev, e.cohost.id, false)) { try { e.res.write(text); } catch (_) { /* gone */ } }
    }
    // The Mac reads only `host` frames and keeps its own action seq from their SSE ids: a record is a nudge to pull
    // (GET records), sent with NO SSE id so it never moves the Mac's action position.
    const nudge = C.frame('host', { seq: 0, type: 'record', data: { seq: rec.seq, kind: rec.kind }, at: Date.now() });
    for (const e of room.hostStreams) { try { e.res.write(nudge); } catch (_) { /* gone */ } }
  }
  // A live value arrived: to the crew streams at once, with its value; the audience hook gets the public part of it.
  function publishLive(room, stateKey, value, at) {
    send(room, 'live', L.stateFrame(stateKey, value, at));
    if (onLive) onLive(room.audienceCode, stateKey, L.publicState(stateKey, value), at, ledger.states(room.key));
  }
  // Hands a message to this process's streams.
  function deliverTo(room, msg) {
    if (msg.type === 'invites') { send(room, 'invites', { at: msg.at }); hostNudge(room, 'invites', {}, msg.at); }   // I46: the invite list changed, read it again
    else if (msg.type === 'record') publishRecord(room, msg.event);
    else if (msg.type === 'live') publishLive(room, msg.key, msg.value, msg.at);
  }
  // What the fan-out says reaches this process's streams (a message from another instance first goes into the ledger's memory).
  fanout.subscribe((key, msg, meta) => {
    const room = roomByKey.get(key);
    if (!room) return;
    const remote = !!(meta && meta.remote);
    if (msg.type === 'poke') {
      if (remote) {
        if (msg.part === 'stage') return;   // the Stage's own hint (stage.js)
        if (msg.part === 'mail') { drainMail(room).catch(() => {}); return; }
        if (msg.part === 'taps') { sendTaps(room); return; }
        if (msg.part === 'snap') { syncState(room, true).catch(() => {}); return; }
        if (msg.part === '*') { drainMail(room).catch(() => {}); readWatching(room).catch(() => {}); syncState(room, true).catch(() => {}); }
        ledger.refresh(key, room.store, { force: true }).catch(() => {});
        if (msg.part === 'crew') { cs.invalidate(key); syncCrew(room).catch(() => {}); }
        else if (msg.part === '*' && (room.streams.size || room.hostStreams.size)) syncCrew(room).catch(() => {});
      }
      return;
    }
    if (remote && msg.type !== 'invites') ledger.ingest(key, msg);
    deliverTo(room, msg);
  });
  const hostActor = (room) => ({ id: 'host', role: 'host', name: (room.state && room.state.state && typeof room.state.state.hostName === 'string' && room.state.state.hostName) || 'Host' });
  const crewActor = (c) => ({ id: c.id, role: c.role || C.DEFAULT_ROLE, name: c.name, ...(c.owner ? { owner: true } : {}) });
  const whoOf = (a) => ({ id: a.id, name: a.name, role: a.role });

  // ---- Two people at once: who put the question on screen and the join card there, the last few things anyone did, and who is editing.
  // Kept in the room's memory, sent to the crew as a `slot` event and to the Mac as a nudge (seq 0, no SSE id).
  const slotPayload = (room) => ({ question: C.slotView(room.slot), joinCard: C.slotView(room.joinCard), activity: C.activityRecent(room.activity) });
  function publishSlot(room, now) {
    const data = slotPayload(room);
    send(room, 'slot', data);
    hostNudge(room, 'slot', data, now);
  }
  const noteActivity = (room, kind, who, now) => C.activityPush(room.activity, { kind, by: who, at: now });
  // A crew change of the on-screen question or the join card, with who did it.
  function setSlot(room, which, value, who, now, kind, text = '') {
    room[which] = { value, by: whoOf(who), at: now };
    if (kind) noteActivity(room, kind, whoOf(who), now);
    publishSlot(room, now);
    liveSlot(room, which, value, whoOf(who), now, text);
  }
  // The store refused what the screen already showed: put the screen back.
  function restoreSlot(room, before, now) {
    room.slot = before;
    publishSlot(room, now);
    liveSlot(room, 'slot', before.value, before.by || whoOf(hostActor(room)), now, '');
  }
  // The same change as a live value of the ledger (L7): pushed with its value at once, saved after.
  function liveSlot(room, which, value, by, now, text = '') {
    // A room that takes questions any time: words nothing has recorded stay out of the history, which only learns which one is up.
    const unrecorded = !!(room.state && room.state.state && room.state.state.questionsAnytime) && !LV.takeState(ledger.recEvents(room.key)).open;
    if (which === 'slot') ledger.setState(room.key, room.store, 'question', { id: value == null ? null : value, text: unrecorded ? '' : text, by, at: now }, now);
    else ledger.setState(room.key, room.store, 'joinCard', { on: value === true, by, at: now }, now);
  }
  // The Mac's own snapshot: a change nobody on the crew made was made at the Mac.
  function reconcileFromState(room, st, now) {
    const host = whoOf(hostActor(room));
    let changed = false;
    const seenQ = st && st.shownQuestion && st.shownQuestion.id != null ? String(st.shownQuestion.id) : null;
    const q = C.reconcileSlot(room.slot, seenQ, now, host);
    if (q !== room.slot) { room.slot = q; noteActivity(room, seenQ ? 'question.show' : 'question.hide', host, now); changed = true; liveSlot(room, 'slot', seenQ, host, now, st && st.shownQuestion && typeof st.shownQuestion.text === 'string' ? st.shownQuestion.text : ''); }
    if (st && typeof st.showJoinCard === 'boolean') {
      const j = C.reconcileSlot(room.joinCard, st.showJoinCard, now, host);
      if (j !== room.joinCard) { room.joinCard = j; noteActivity(room, st.showJoinCard ? 'joinCard.on' : 'joinCard.off', host, now); changed = true; liveSlot(room, 'joinCard', st.showJoinCard, host, now); }
    }
    if (changed) publishSlot(room, now);
  }
  // The Mac's snapshot is in rs:<sk> for every instance. Folds a newer one into this room; `tell` also sends it to this instance's crew streams.
  async function syncState(room, tell) {
    const v = await lcache.get('rs:' + sk(room));
    if (!v || typeof v !== 'object' || !Number.isFinite(v.rev) || (room.state && room.state.rev >= v.rev)) return false;
    room.state = { rev: v.rev, state: v.state };
    if (v.state && v.state.room === true) room.ofRooms = true;
    if (tell) sendState(room);
    return true;
  }
  const presenceFrame = (room, questionId, now) => ({ questionId, editors: C.presenceActive(room.presence, questionId, now) });
  // One call at a time per room for question moderation, so a show/hide pair is decided against the screen as the one before it left it.
  function qserial(room, fn) {
    const run = room.qchain.then(fn, fn);
    room.qchain = run.catch(() => {});
    return run;
  }
  // Pictures and videos in the chat (chat-files.js). Its line in the records is written as any message is.
  const chatFiles = makeChatFiles({
    bytes, cache: lcache, clock, hex: (n) => hex(n),
    canReceive: async (room, id) => { if (!room.cohosts.has(id)) await syncCrew(room); const k = room.cohosts.get(id); return !!(k && k.state === 'allowed' && k.files); },
    everyCrew: (room) => allowed(room).map((c) => c.id),
    write: (room, store, actor, body, file, now) => writeRecord(room, store, actor, [], 'message', null, body, now, file),
  });
  const FILES_LOOK_MS = 15000;
  // A page that can take files says so on its stream or its polls; the others are told.
  async function takesFiles(room, k, query) {
    if (query.files !== '1' || k.files) return;
    k.files = true;
    if (k.rev) { const w = await cs.update(sk(room), k.id, (m) => ({ ...m, files: true })); if (w) { k.rev = w.rev; k.vAt = clock(); } crewHint(room); }
    announce(room, clock());
  }
  const SAVE_FAILED = 'That could not be saved. Try again.';
  // Every record write: POST /note, /note/<id>, /message (crew or host). One at a time per session in this process, so what is checked stays true until it is stored.
  function writeRecord(room, store, actor, rate, kind, noteId, body, now, file = null) {
    return serial(room, async () => {
      try { await loadRecords(room, store); await ledger.refresh(room.key, store); } catch (_) { return err(503, SAVE_FAILED); }
      const key = room.key;
      const v = kind === 'react' ? C.validateReaction(body) : kind === 'message' ? (file ? C.validateFileMessage(body) : C.validateMessage(body)) : noteId ? C.validateNoteChange(body) : C.validateNoteCreate(body);
      if (!v.ok) return err(400, v.error);
      const dupEv = ledger.duplicate(key, actor.id, v.cid);
      if (dupEv) return out(200, { record: { ...L.recordFromEvent(dupEv), cid: v.cid }, duplicate: true });
      let prev = null;
      const prevOf = (id) => { const e = ledger.latest(key, id); return e && e.kind === 'note' ? L.recordFromEvent(e) : null; };
      if (kind === 'react') {
        prev = prevOf(noteId);
        if (!prev || prev.deleted) return err(404, 'That note is gone.');
        const have = (prev.reactions && prev.reactions[v.reaction]) || [];
        if (have.some((p) => p.id === actor.id) === v.on) return out(200, { record: { ...prev, cid: v.cid }, unchanged: true });
      } else if (kind === 'note' && noteId) {
        prev = prevOf(noteId);
        if (!prev) return err(404, 'That note is gone.');
        if (!C.canChangeNote(prev, actor)) return err(403, 'Only the author or the host can change this note.');
        if (typeof v.deleted !== 'boolean' && typeof v.end !== 'boolean') {
          const clash = C.noteConflict({ base: v.base, force: v.force, prev });
          if (clash) return out(409, { error: 'That note was changed while you were editing it.', conflict: true, kind: 'note', current: { ...prev, cid: undefined } });
        }
      }
      if (kind === 'message') {
        if (v.to === actor.id) return err(400, 'You cannot message yourself.');
        if (file && v.to === 'all') { /* Everyone, for the Mac to pass on */ }
        else if (v.to !== 'host') { const k = room.cohosts.get(v.to); if (!k || k.state !== 'allowed') return err(404, 'That person is not in the session.'); }
        else if (actor.id === 'host') return err(400, 'You cannot message yourself.');
        if (ledger.count(key, 'message') >= C.MAX_MESSAGES_PER_SESSION) return err(413, 'This session has reached 2000 messages.');
      } else if (!noteId && ledger.count(key, 'note') >= C.MAX_NOTES_PER_SESSION) return err(413, 'This session has reached 600 notes.');
      if (!C.rateOk(rate, now, C.RECORD_WRITES_PER_MINUTE)) return err(429, 'Slow down a little, then try again.');
      let rec;
      if (kind === 'react') {
        const reactions = { ...(prev.reactions || {}) };
        const list = (reactions[v.reaction] || []).filter((p) => p.id !== actor.id);
        if (v.on) list.push({ id: actor.id, name: actor.name });
        if (list.length) reactions[v.reaction] = list; else delete reactions[v.reaction];
        rec = { ...prev, seq: 0, reactions };
      } else if (kind === 'message') rec = { kind: 'message', seq: 0, id: 'm' + hex(6), from: whoOf(actor), to: v.to, text: v.text, at: now, ...(file ? { file } : {}), ...(v.inZoom && actor.id === 'host' ? { inZoom: true } : {}) };
      else if (!noteId) {
        // LT10, LT11: a note only while a take runs; its place is the ledger's take number and time (ms).
        const g = gateOf(room, key);
        if (g) return out(409, LV.gateBody(g));
        const at = LV.stamp(ledger.recEvents(key), now);
        rec = { kind: 'note', seq: 0, id: 'n' + hex(6), by: whoOf(actor), text: v.text, at: now, take: at ? at.take_ms / 1000 : null, takeNo: at ? at.take_no : null, takeEnd: null, editedAt: null, deleted: false, reactions: {} };
      }
      else if (typeof v.deleted === 'boolean') rec = { ...prev, seq: 0, deleted: v.deleted, editedAt: now };
      else if (typeof v.end === 'boolean') {
        // A note becomes a section only on the take's own clock, so it can only end while recording and never before it began.
        let takeEnd = null;
        if (v.end) {
          const st = LV.stamp(ledger.recEvents(key), now);
          const t = st && (prev.takeNo == null || st.take_no === prev.takeNo) ? st.take_ms / 1000 : null;
          if (prev.take == null) return err(409, 'This note was written when nothing was recording, so it has no place in the video.');
          if (t === null) return err(409, 'A note can end only while recording.');
          takeEnd = Math.max(prev.take, t);
        }
        rec = { ...prev, seq: 0, takeEnd };
      }
      else rec = { ...prev, seq: 0, text: v.text, editedAt: now };
      let done;
      try { done = await ledger.commit(key, store, L.eventFromRecord(rec, { cid: v.cid, actor: whoOf(actor) })); } catch (_) { return err(503, SAVE_FAILED); }
      const made = { ...L.recordFromEvent(done.event), cid: v.cid };   // the writer's client id rides on every version, so a page can match a stream echo to its outbox item
      return out(noteId ? 200 : 201, done.memory ? { record: made, stored: 'memory' } : { record: made });
    });
  }
  // A rec.* event from the Mac (live-truth.md LT3 to LT6): the take number is the server's count of rec.start; a real rec.stop of a take whose
  // stop is synthetic replaces it (a newer version of the same eid, the real time wins). {event, duplicate?, memory?} | an error answer.
  function writeRecEvent(room, store, v, now) {
    return serial(room, async () => {
      try { await loadRecords(room, store); } catch (_) { return err(503, SAVE_FAILED); }
      const key = room.key;
      const dupEv = ledger.duplicate(key, 'mac', v.cid);
      if (dupEv) return { event: dupEv, duplicate: true };
      const recs = ledger.recEvents(key);
      const take_no = LV.takeNoFor(v.kind, v.take_no, recs);
      const at = L.macAt(v, now);
      const syn = v.kind === 'rec.stop' ? LV.replaceableStop(recs, take_no) : null;
      let take_ms = v.take_ms;
      if (take_ms === null) { const t = v.kind === 'rec.start' ? 0 : L.takeMsAt(recs.filter((e) => !syn || e.eid !== syn.eid), at); if (t !== null) take_ms = t; }
      const ev = { eid: syn ? syn.eid : (v.eid || 'e' + hex(8)), kind: v.kind, cid: v.cid, by: { id: 'mac', name: whoOf(hostActor(room)).name, role: 'host' }, to: '', at, take_ms, end_ms: v.end_ms == null ? null : v.end_ms, take_no, data: v.data || {}, deleted: false };
      let done;
      try { done = await ledger.commit(key, store, ev); } catch (_) { return err(503, SAVE_FAILED); }
      return { event: done.event, memory: done.memory };
    });
  }
  // ---- Sections on the ledger (docs/specs/sections.md SC2, SC7, SC8). The crew's POST /section and the Mac's POST /event with a section.* kind end here:
  // a new section is stamped from the recording clock, or HELD (take_ms null, data.held) while nothing records; an edit merges onto the latest version.
  // v: {cid, kind, eid?, take_ms, take_no, end_ms (undefined = keep), deleted, data}. Returns {record, held?, duplicate?} or an error answer.
  const MAX_SECTIONS = SR.MAX_SECTIONS;
  function writeSection(room, store, actor, v, now) {
    return serial(room, async () => {
      try { await loadRecords(room, store); await ledger.refresh(room.key, store); } catch (_) { return err(503, SAVE_FAILED); }
      const key = room.key;
      const dupEv = ledger.duplicate(key, actor.id, v.cid);
      if (dupEv) return { record: L.recordFromEvent(dupEv), duplicate: true };
      const all = ledger.all(key), recs = ledger.recEvents(key);
      let eid = v.eid, prevEv = v.eid ? ledger.latest(key, v.eid) : null;
      // LS1: an edit of a start that was folded into the take's opening (the Mac, or an older Mac, still knows its own eid).
      if (eid && !prevEv && v.kind !== 'section.start') { const folded = all.find((e) => SR.isSectionEvent(e) && e.data && e.data.alias === eid); if (folded) { eid = folded.eid; prevEv = folded; } }
      let ev, renamed = true;
      if (!v.eid || (v.kind === 'section.start' && !prevEv)) {
        if (SR.foldSections(all).filter((e) => !e.deleted).length >= MAX_SECTIONS) return err(413, 'This session has reached ' + MAX_SECTIONS + ' sections.');
        // A section starts only while recording (live-truth.md LT13): the stamp comes from the ledger's rec events, or from the Mac's own (take_ms, take_no).
        const stamp = v.take_ms != null && v.take_no != null ? { take_ms: v.take_ms, take_no: v.take_no } : LV.stamp(recs, now);
        if (!stamp) {
          // Nothing records (presection rule, sections.md SC26): a section a person starts is QUEUED. One queue per session: a newer one is a new version of the same eid.
          // It becomes the take's first section at the next rec.start (consumeQueuedSection). An automatic one is still refused: the opening of the next take covers it.
          if ((v.data.source || 'manual') !== 'manual') return out(409, LV.gateBody(gateOf(room, key) || { phase: 'between' }));
          const queued = SR.pendingQueued(all);
          const qdata = { ...v.data, name: v.data.name || SR.defaultName(SR.resolveSections(all, recs, null)), source: 'manual', held: true };
          const qev = queued
            ? SR.newEvent({ eid: queued.eid, kind: 'section.edit', cid: v.cid, by: whoOf(actor), at: now, data: qdata })
            : SR.newEvent({ eid: 's' + hex(4), kind: 'section.start', cid: v.cid, by: whoOf(actor), at: now, data: qdata });
          let qdone;
          try { qdone = await ledger.commit(key, store, qev); } catch (_) { return err(503, SAVE_FAILED); }
          return { record: L.recordFromEvent(qdone.event), held: true, ...(qdone.memory ? { memory: true } : {}) };
        }
        const dupOpening = LV.openingDuplicate({ events: all, takeNo: stamp.take_no, take_ms: stamp.take_ms, source: v.data.source || 'manual', name: v.data.name });
        if (dupOpening) {
          // The Mac's own opening of a take whose opening the server already made: the same section, with the Mac's name (deduped by take_no).
          const cur = ledger.latest(key, dupOpening.eid);
          // The Mac's own eid is kept on the opening (LS1): its later edits name it.
          const alias = v.eid && v.eid !== dupOpening.eid && cur && cur.data.alias !== v.eid ? v.eid : null;
          renamed = !!cur && cur.data.name !== dupOpening.name;
          if (!cur || (!renamed && !alias)) return { record: L.recordFromEvent(cur), duplicate: true };
          ev = SR.newEvent({ eid: dupOpening.eid, kind: 'section.edit', cid: v.cid, by: whoOf(actor), at: now, take_ms: cur.take_ms, take_no: cur.take_no, end_ms: cur.end_ms, data: { ...cur.data, name: dupOpening.name, ...(alias ? { alias } : {}) } });
        } else {
          const data = { ...v.data, name: v.data.name || SR.defaultName(SR.resolveSections(all, recs, null)), source: v.data.source || 'manual' };
          ev = SR.newEvent({ eid: v.eid || 's' + hex(4), kind: 'section.start', cid: v.cid, by: whoOf(actor), at: now, take_ms: stamp.take_ms, end_ms: v.end_ms === undefined ? null : v.end_ms, take_no: stamp.take_no, data });
        }
      } else {
        if (!prevEv || prevEv.deleted || !SR.isSectionEvent(prevEv)) return err(404, 'section not found');
        const resolved = SR.resolveSections(all, recs, null).find((x) => x.id === eid) || null;
        const m = SR.mergeEdit(prevEv, resolved, v);
        ev = SR.newEvent({ eid, kind: v.kind === 'section.assign' ? 'section.assign' : 'section.edit', cid: v.cid, by: whoOf(actor), at: now, ...m });
      }
      let done;
      try { done = await ledger.commit(key, store, ev); } catch (_) { return err(503, SAVE_FAILED); }
      if (changes) changes.forKey(key, 'sessions');   // session pages and editors that are open read the sections again
      return { record: L.recordFromEvent(done.event), ...(renamed ? {} : { duplicate: true }), ...(done.event.data && done.event.data.held ? { held: true } : {}), ...(done.memory ? { memory: true } : {}) };
    });
  }
  // The library's edit after the session (library-sections.js): the ledger of any saved session, by its key. {event, duplicate?, memory?}
  async function appendSectionEvent({ key, store, ev, legacyCode = null }) {
    if (!key || !L.isKey(key) || !SR.isSectionEvent(ev)) throw new Error('bad section event');
    await ledger.load(key, store, legacyCode);
    await ledger.refresh(key, store);
    return ledger.append(key, store, ev, legacyCode);
  }
  // The session is over (it expired): forget the memory copy. The rows stay in the Data Store (the web reads them after the session: L5;
  // the nightly cleanup removes them with the session, and phase 4 archives them first).
  function forgetRecords(room) { ledger.forget(room.key); }

  // The bytes and facts of one upload (any instance's): chunks out of Stratus, the facts out of the cache. Never throws.
  const sk = (room) => room.key || ('t' + room.storeCode);
  function removeUpload(room, id) {
    room.uploads.delete(id);
    bytes.delPrefix(LK.upDir(sk(room), id)).catch(() => {});
    lcache.del('ru:' + sk(room) + ':' + id).catch(() => {});
  }
  // A person's earlier upload goes when they start another (the pointer rc: lives in the cache, so it works from any instance).
  async function dropUploads(room, cohostId) {
    for (const [id, u] of [...room.uploads]) if (!cohostId || u.cohostId === cohostId) removeUpload(room, id);
    if (cohostId) {
      const prev = await lcache.get('rc:' + sk(room) + ':' + cohostId).catch(() => null);
      if (prev && typeof prev === 'string' && !room.uploads.has(prev)) removeUpload(room, prev);
    }
  }
  // Who was on the crew when a room ended, kept a day so the Mac's library save (A4) can still ask after Stage closed the room.
  const ended = new Map();   // code -> {at, crew}
  const crewList = (room) => allowed(room).filter((c) => !c.owner).map((c) => ({ id: c.id, name: c.name, role: c.role || C.DEFAULT_ROLE, ...(c.door ? { door: true } : {}), ...(c.keeps ? { keeps: c.keeps } : {}), ...(c.user ? { userId: c.user.id, email: c.user.email } : {}) }));
  function destroy(room, now, reason) {
    if (changes) changes.forKey(room.key, 'sessions');
    const crew = crewList(room);
    for (const c of ended.keys()) if (now - ended.get(c).at > 24 * 3600 * 1000) ended.delete(c);
    if (ended.size > 200) ended.delete(ended.keys().next().value);
    for (const c of room.codes) ended.set(c, { at: now, crew, state: room.endedState || null });
    ended.set(room.code, { at: now, crew, state: room.endedState || null });
    if (room.audienceCode) ended.set(room.audienceCode, { at: now, crew, state: room.endedState || null });
    // The same answer for every instance (re:<code>, 24 h), then the shared room is gone (rm, rc, rh, rx). Only the instance that ended the room writes it (noShare: a copy closing because another one ended it).
    if (!room.noShare) {
      const codes = [...room.codes, room.code, room.audienceCode];
      sharedTail = sharedTail.then(() => rs.putEnded(codes, { at: now, crew, state: room.endedState || null })).then(() => rs.delRoom(sk(room), codes)).then(() => cs.purge(sk(room))).catch(() => {});
    }
    if (!room.noShare) chatFiles.endRoom(room).catch(() => {});
    bytes.delPrefix(LK.room(sk(room))).catch(() => {});   // every live byte of the room goes with it
    if (shared) { if (room.drainTimer) { clearTimeout(room.drainTimer); room.drainTimer = null; } if (room.mailTimer) { clearInterval(room.mailTimer); room.mailTimer = null; } if (room.noShare) ms.forget(sk(room)); else sharedTail = sharedTail.then(() => Promise.all([ms.purge(sk(room)), lcache.del('rs:' + sk(room)), lcache.del('rk:' + sk(room)), lcache.del('rd:' + sk(room))])).catch(() => {}); }
    endCohostStreams(room, null, reason);
    for (const e of [...room.hostStreams]) { e.drop(); try { e.res.end(); } catch (_) { /* gone */ } }
    for (const c of room.codes) rooms.delete(c);
    rooms.delete(room.code);
    if (roomByKey.get(room.key) === room) roomByKey.delete(room.key);
  }
  function sweepRoom(room, now) {
    for (const q of C.presenceSweep(room.presence, now)) send(room, 'presence', presenceFrame(room, q, now));
    for (const k of [...room.cohosts.values()]) {
      if (k.state === 'pending' && now - k.at >= C.KNOCK_TTL_MS) {
        k.state = 'expired'; k.at = now;
        hostPush(room, 'knock-gone', { id: k.id }, now);
      } else if ((k.state === 'declined' || k.state === 'expired') && now - k.at >= C.KNOCK_KEEP_MS) room.cohosts.delete(k.id);
    }
    for (const [id, u] of [...room.uploads]) {
      const t = u.ready ? u.readyAt + C.UPLOAD_READY_TTL_MS : u.at + C.UPLOAD_OPEN_TTL_MS;
      if (now >= t) removeUpload(room, id);
    }
    if (room.ofRooms && clock() - (room.filesLookedAt || 0) >= FILES_LOOK_MS) {
      room.filesLookedAt = clock();
      chatFiles.sweep(room, clock()).catch((e) => console.error('chat files not swept', e && e.message ? e.message : String(e)));
    }
    // The preview picture is held here for a second at most (then a read goes to Stratus); its number stays.
    for (const [at] of Object.values(HELD)) if (room[at] && room[at].buf && now - room[at].at > PREVIEW_LOCAL_MS) room[at].buf = null;
  }
  // The room lives as long as the stored session does, and the stored session lives while the host is heard from: a host call or
  // a host stream still open pushes the room's expiry forward (it was copied once, at open, and would end mid-session).
  function extend(r, now) { r.expiresAt = Math.max(r.expiresAt, now + R.SESSION_TTL_MS); }
  // Resolves when every room's clock step (the shared host liveness, who is online, who is lost or gone) has run; the timer and handle() let it go, tests wait for it.
  function sweep(now) {
    const steps = [];
    for (const r of [...new Set(rooms.values())]) {
      if (r.hostStreams.size > 0) extend(r, now);
      if (r.expiresAt <= now) { forgetRecords(r); r.noShare = r.noShare || !!r.shell; destroy(r, now, 'closed'); } else { sweepRoom(r, now); steps.push(roomClock(r, now).catch(() => {}), sweepShared(r, now).catch(() => {})); }
    }
    return Promise.all(steps).then(() => undefined);
  }
  // A local copy of a room made from the shared meta (hydrate): dropped after 2 minutes with nobody listening on it (and no crew roster only this copy holds: until
  // phase 4b the roster is per instance). A room another instance ended (re: exists) is closed here too, so its streams hear it. Hourly: the meta's TTL is renewed.
  async function sweepShared(r, now) {
    if (r.noShare && r.ending) return;
    if (now - (r.sharedAt || 0) < 10000) return;
    r.sharedAt = now;
    if (r.shell && r.hostStreams.size === 0 && r.streams.size === 0 && r.cohosts.size === 0 && now - (r.lastUse || 0) > SHELL_IDLE_MS) { dropLocal(r); return; }
    const e = await rs.ended(r.code);
    if (e && e.state && rooms.get(r.code) === r) { r.noShare = true; r.endedState = e.state; await endRoom(r, now, { reason: (e.state && e.state.reason) || 'closed', endedBy: (e.state && e.state.endedBy) || '', unexpected: false }); return; }
  }
  const SHELL_IDLE_MS = 2 * 60 * 1000;
  function dropLocal(room) {
    for (const c of room.codes) rooms.delete(c);
    rooms.delete(room.code);
    if (roomByKey.get(room.key) === room) roomByKey.delete(room.key);
  }
  // The one clock step of a room: fold the shared host liveness in, then who is online and who is lost.
  async function roomClock(r, now) {
    await refreshHost(r);
    if (liveTruth && r.store && !ledger.isLoaded(r.key)) { try { await loadRecords(r, r.store); publishRoom(r, now); } catch (_) { /* still unknown */ } }
    macCheck(r, now);
    // A door seat whose room closed (or whose Mac vanished) stops hearing: its calls are refused already (findCohost).
    for (const c of new Set([...r.streams].map((e) => e.cohost))) if (c.door && !(await doorOpen(c.door)) && !(await unreached(r, c))) endCohostStreams(r, c.id, (await doorOff(c.door)) ? 'web_off' : 'closed');
    if (shared) { drainMail(r).catch(() => {}); if (r.streams.size && now - (r.watchAt || 0) >= 10000) shareWatching(r, now).catch(() => {}); }
    await liveCheck(r, now);
    await views.check(r);
    await freeAway(r);
  }
  const metaOf = (room, now) => ({ key: room.key, code: room.code, codes: [...room.codes], audienceCode: room.audienceCode, hostHash: room.hostHash, expiresAt: room.expiresAt, ownerControl: room.ownerControl !== false, epoch: room.epoch || now });
  function putMeta(room, now = clock()) { room.metaAt = now; return rs.putMeta(sk(room), metaOf(room, now)).catch(() => false); }
  // reason 'rotated' when the host made a new code, else 'closed' (Stage left). Every co-host hears `bye` with it.
  // Any close but a rotation is the end of the session for everybody: every side hears the ended room state first, at once, then `bye`.
  // Greenroom Rooms: private messages last as long as the room is open. A second look takes one another instance was still writing; only what was
  // written before the end goes, so a room opened again keeps its new ones. An everyday session keeps its messages.
  const LATE_MESSAGE_MS = 10000;
  function dropPrivate(room) {
    if (!room.ofRooms || room.noShare) return;
    const until = clock();
    const drop = () => ledger.dropMessages(room.key, room.store, until).catch((e) => console.error('private messages not removed (' + (e && e.message ? e.message : String(e)) + ')'));
    sharedTail = sharedTail.then(drop);
    const again = setTimeout(drop, LATE_MESSAGE_MS);
    if (again.unref) again.unref();
  }
  async function endRoom(room, now, { reason = 'closed', endedBy = '', at = now, unexpected = false } = {}) {
    const st = { ...(roomStateOf(room, now) || LV.emptyRoom(now)), ended: true, ...(reason === 'web_off' ? { reason } : {}), endedBy: String(endedBy || hostActor(room).name || '').slice(0, 80) };
    room.endedState = st; room.lastRoom = st;
    if (changes) changes.forKey(room.key, 'sessions');
    send(room, 'room', st);
    if (onRoomState) for (const c of room.codes) { try { onRoomState(c, st); } catch (_) { /* gone */ } }
    if (onRoom) { try { onRoom(room.audienceCode, LV.publicRoom(st)); } catch (_) { /* nobody listening */ } }
    const info = { key: room.key, code: room.code, audienceCode: room.audienceCode, at, unexpected, endedBy: st.endedBy };
    destroy(room, now, reason);
    dropPrivate(room);
    if (onEnded && unexpected) { try { await onEnded(info); } catch (e) { console.error('live: session not ended (' + (e && e.message ? e.message : String(e)) + ')'); } }
  }
  function closeRoom(code, now = Date.now(), reason = 'closed', opts = {}) {
    const r = rooms.get(R.normalizeCode(code));
    if (!r) return;
    if (reason === 'rotated') destroy(r, now, 'rotated');
    else endRoom(r, now, { reason: reason === 'web_off' ? reason : 'closed', endedBy: opts && opts.endedBy }).catch(() => {});
  }
  // 410 for a code whose room just ended (kept a day): the pages show the ended screen, not "not found".
  const endedFor = (code) => { if (!liveTruth) return null; const e = ended.get(R.normalizeCode(code)); return e && e.state ? e : null; };
  // The same, from the shared re:<code> when this instance did not end the room (any instance answers 410 "ended").
  async function endedForShared(code) {
    const e = endedFor(code);
    if (e || !liveTruth) return e;
    const c = R.normalizeCode(code);
    const x = c ? await rs.ended(c) : null;
    return x && x.state ? x : null;
  }
  const endedAnswer = (e) => out(410, { error: 'ended', ended: true, ...(e.state && e.state.endedBy ? { endedBy: e.state.endedBy } : {}), ...(e.state && e.state.reason ? { reason: e.state.reason } : {}) });

  // "New code": the same room under a new way in. The old code still reaches whoever is already let in (by their token) but
  // no longer takes a new knock.
  function rotate(oldCode, newCode) {
    const r = rooms.get(R.normalizeCode(oldCode));
    if (!r || !newCode) return;
    r.codes.add(newCode); r.code = newCode; rooms.set(newCode, r);
    if (!r.noShare) rs.addCode(sk(r), newCode).catch(() => {});
  }

  // The room of a code: this instance's, else a local copy made from the shared meta (rc -> rm; no streams, no roster: hydrate).
  async function live(code, now, headers, store = null) {
    const c = R.normalizeCode(code);
    if (!c) return null;
    const r = rooms.get(c) || (ended.has(c) ? null : await hydrate(c, now, store));   // a code this instance just ended is not made again from a rm still being deleted
    if (!r) return null;
    r.lastUse = now;
    if (headers && hostOk(r, headers)) await touchHost(r, now);
    if (r.hostStreams.size > 0 || (headers && hostOk(r, headers))) extend(r, now);
    if (r.expiresAt <= now) { forgetRecords(r); r.noShare = r.noShare || !!r.shell; destroy(r, now, 'closed'); return null; }
    sweepRoom(r, now);
    macCheck(r, now);
    return r;
  }
  let sharedTail = Promise.resolve();   // the shared writes of rooms that ended here, in order: a new /open waits for them
  const hydrating = new Map();   // code -> the promise of a copy being made, so two calls at once make one room
  function hydrate(code, now, store = null) {
    if (hydrating.has(code)) return hydrating.get(code);
    const p = (async () => {
      const found = await rs.byCode(code);
      if (!found || !found.meta || !(Number(found.meta.expiresAt) > now)) return null;
      const again = rooms.get(code) || roomByKey.get(found.meta.key);
      if (again) { rooms.set(code, again); return again; }
      if (rooms.size >= C.MAX_ROOMS) return null;
      const rh = await rs.host(found.sk);
      const room = newRoom({ meta: found.meta, store, now, seenAt: rh ? rh.seenAt : now, lost: !!(rh && rh.lost) });
      room.shell = true;
      if (code !== room.audienceCode) room.codes.add(code);
      // LS8: the ledger is read before the room is seen by anyone, so it never says "nothing records" for a take it has not looked at.
      // A read that fails leaves the state unknown (roomStateOf) until a later call reads it.
      if (liveTruth && store) { try { await loadRecords(room, store); } catch (_) { /* unknown */ } }
      const made = rooms.get(code) || roomByKey.get(room.key);   // /open made it while the ledger was read
      if (made) return made;
      for (const c of room.codes) rooms.set(c, room);
      rooms.set(room.code, room);
      roomByKey.set(room.key, room);
      return room;
    })().finally(() => hydrating.delete(code));
    hydrating.set(code, p);
    return p;
  }
  // LS8: an audience read after a restart makes the room's copy (and reads its ledger) before it says anything about recording. When the cache
  // cannot be asked, the state is unknown for a moment (roomStateFor answers null). A code with no room is not asked about again for a few seconds.
  const unsure = new Map();   // code -> until when the state is unknown
  const noRoom = new Map();   // code -> until when "no room" stands
  const NO_ROOM_MS = 5000;
  async function warm(code, store = null, now = clock()) {
    const c = R.normalizeCode(code);
    if (!liveTruth || !c || rooms.has(c) || roomOfAudience(c) || ended.has(c) || (noRoom.get(c) || 0) > clock()) return;
    try {
      const r = await hydrate(c, now, store);
      unsure.delete(c);
      if (r) { r.lastUse = now; return; }
      noRoom.set(c, clock() + NO_ROOM_MS);
      if (noRoom.size > 2000) noRoom.delete(noRoom.keys().next().value);
    } catch (_) {
      unsure.set(c, clock() + NO_ROOM_MS);
      if (unsure.size > 2000) unsure.delete(unsure.keys().next().value);
    }
  }
  // A session key that has a room on another instance gets a local copy too (the owner's console and invite joins land on any instance).
  async function ensureKey(key, store = null, now = clock()) {
    if (!key || roomByKey.has(key)) return roomByKey.get(key) || null;
    const m = await rs.meta(key);
    return m && m.code ? hydrate(m.code, now, store).catch(() => null) : null;
  }
  function newRoom({ meta, store, now, seenAt = now, lost = false }) {
    return {
      code: meta.code, codes: new Set([...(meta.codes || []), meta.code]), hostHash: meta.hostHash, expiresAt: Number(meta.expiresAt), box: { ...S.newMailbox(), seq: startSeq },
      hostStreams: new Set(), streams: new Set(), cohosts: new Map(), state: null, stateAt: 0, preview: null, previewAt: 0, previewA: null, previewAAt: 0,
      thumbs: new Map(), uploads: new Map(), owners: new Map(), acks: [], ackSeq: 0, levelsAt: 0, lastWatching: 0,
      recs: newRecs(), storeCode: meta.code, key: meta.key, audienceCode: meta.audienceCode, qcids: new Map(), store, hostSeenAt: seenAt, hostLost: lost, lastRoom: null, macOn: false, hostRate: [],
      slot: { value: null, by: null, at: 0 }, joinCard: { value: false, by: null, at: 0 }, activity: [], presence: {}, qchain: Promise.resolve(), hostAct: { actions: [] }, ownerControl: meta.ownerControl !== false, epoch: meta.epoch || now, lastUse: now,
    };
  }
  function hostOk(room, headers) {
    const k = headers['x-host-key'];
    return typeof k === 'string' && k.length > 0 && sameHash(hashKey(k), room.hostHash);
  }
  // A code that belongs to a session in the store (live or over) is a code someone really had: a page still holding it is not guessing.
  async function known(store, code) { const c = R.normalizeCode(code); return !!(c && store && await findTeamSession(store, c)); }
  const cohostByToken = (room, token) => {
    if (typeof token !== 'string' || !token) return null;
    const h = hashKey(token);
    for (const c of room.cohosts.values()) if (sameHash(h, c.tokenHash) || (c.moreHashes && c.moreHashes.some((x) => sameHash(h, x)))) return c;
    return null;
  };
  const authCohost = async (room, headers, query) => {
    const c = await findCohost(room, headers['x-cohost-token'] || query.t);
    return c && c.state === 'allowed' ? c : null;
  };
  const newCohostRate = () => ({ actions: [], chunks: [], views: [], polls: [], uploads: [], records: [], titles: [], sets: [] });

  // ---- Audience reactions and the session's name: fan-out to the crew stream and a nudge to the Mac (reactions.js calls these hooks).
  const roomOfAudience = (code) => { for (const r of rooms.values()) if (r.audienceCode === code) return r; return null; };
  // A nudge on the host stream: seq 0 and NO SSE id, so it never moves the Mac's action position (like `record`).
  function hostNudge(room, type, data, now) {
    const text = C.frame('host', { seq: 0, type, data, at: now });
    for (const e of room.hostStreams) { try { e.res.write(text); } catch (_) { /* gone */ } }
  }
  // The reaction hooks (reactions.js): the stamp {take_ms, take_no} of a tap, and the gate (null = open; else {phase}). Both from this process's ledger memory.
  const takeFor = (code, now) => { const r = roomOfAudience(code); return r ? LV.stamp(ledger.recEvents(r.key), now) : null; };
  const gateFor = (code) => { const r = roomOfAudience(code); return r ? gateOf(r, r.key) : { phase: 'before' }; };
  // The gate for a question (core.js calls it before taking one): the ledger is topped up first, since another instance may have the take.
  async function questionGate({ session, store }) {
    const key = L.sessionKey(session);
    const room = roomOfAudience(session.code);
    try { if (key && L.isKey(key)) await ledger.refresh(key, store); } catch (_) { /* memory is what we know */ }
    if (!liveTruth) return null;
    if (key && L.isKey(key) && !ledger.isLoaded(key)) return { unavailable: true };   // LS10: never read is not "not recording"
    const g = LV.gate(key ? ledger.recEvents(key) : [], !!(room && room.hostLost));
    return g.ok ? null : g;
  }
  // The room state for a code (team or audience code): live, or what it was when it ended; a room never opened says nothing records.
  function roomStateFor(code) {
    const c = R.normalizeCode(code);
    const r = c && (rooms.get(c) || roomOfAudience(c));
    if (r) return roomStateOf(r);
    const e = c && endedFor(c);
    if (e) return e.state;
    return c && (unsure.get(c) || 0) > clock() ? null : LV.emptyRoom(clock());
  }
  const reactionsEvent = (code, payload) => { const r = roomOfAudience(code); if (r) send(r, 'reactions', payload); };
  const reactionsNudge = (code) => { const r = roomOfAudience(code); if (r) hostNudge(r, 'reactions', {}, clock()); };
  // The questions page's taps, to the Mac as they come (`taps`, a new type an older Mac leaves alone; the buckets stay as they were).
  // `tapsSince` is reactions.js's: it sums every instance, so the one holding the Mac's stream is only told that there is something.
  let tapsSince = null;
  const tapsFrom = (fn) => { tapsSince = fn; };
  const tapsOf = (room) => room.taps || (room.taps = { sent: new Map(), at: 0, timer: null, chain: Promise.resolve() });
  const newTaps = (room) => { const t = tapsOf(room), p = t.chain.then(() => tapsSince(room.audienceCode, t.sent)).catch(() => ({})); t.chain = p; return p; };
  function sendTaps(room) {
    const t = tapsOf(room);
    if (!tapsSince || t.timer || !room.hostStreams.size) return;
    const wait = t.at + 1000 - clock();
    if (wait > 0) { t.timer = setTimeout(() => { t.timer = null; t.at = 0; sendTaps(room); }, Math.min(wait, 1000)); if (t.timer.unref) t.timer.unref(); return; }
    t.at = clock();
    newTaps(room).then((recent) => { if (Object.keys(recent).length) hostNudge(room, 'taps', { recent }, clock()); });
  }
  function reactionsTapped(code) {
    const r = roomOfAudience(code);
    if (!r) return;
    sendTaps(r);
    if (shared && r.key) fanout.publish(r.key, { type: 'hint', part: 'taps', at: clock() });
  }

  // ---- Questions on the ledger (session-ledger.md phase 2). core.js calls this where the action happens (the audience asking, the Mac or the crew changing a
  // status), on any instance: the session is found by its row, the ledger is read from the store, and the take time is stamped from the recording clock (L4):
  // the Mac's latest snapshot when it is fresh, else the rec.* events (the same on every instance). Never throws: a question is never lost to its history.
  async function recordQuestionEvent({ session, store, now = clock(), kind, qid, text = '', name = '', from, to, by, cid }) {
    try {
      const key = L.sessionKey(session);
      if (!key || !L.isKey(key)) return null;
      await ledger.refresh(key, store);   // loads on first use (old crew rows of the room code too), tops up what another instance wrote
      const recTake = L.takeAt(ledger.recEvents(key), now);
      // LT11: the stamp comes only from the ledger's rec events (no snapshot fallback): nothing recording, no stamp.
      const take_ms = recTake ? recTake.take_ms : null, take_no = recTake ? recTake.take_no : null;
      const ev = L.questionEvent(kind, { qid, text, name, from, to, eid: kind === 'question' ? 'q' + qid : 'qe' + hex(8), cid, by, at: now, take_ms, take_no });
      const done = await ledger.append(key, store, ev, session.team_code || session.code);
      return done.event;
    } catch (e) { console.error('ledger: question event not written (' + (e && e.message ? e.message : String(e)) + ')'); return null; }
  }

  // ---- Question moderation by the crew, straight to the server (the Mac follows through the question stream). The same code as the
  // host's own calls (core.js) runs with `trusted`, after the role is checked here. A question must belong to this room's session.
  const questionCall = (room, me, body, store, now, cache, notify) => qserial(room, () => questionCallNow(room, me, body, store, now, cache, notify));
  async function questionCallNow(room, me, body, store, now, cache, notify) {
    const v = C.validateQuestionCall(body);
    if (!v.ok) return err(400, v.error);
    const call = v.call;
    if (!C.can(roleNow(me), C.questionCap(call.action))) return noOperator(me);
    if (call.action === 'everyoneSees' && await noSwitches(room, me)) return noOperator(me);
    if (!C.rateOk(me.rate.actions, now, C.RATE.actionsPerMinute)) return err(429, 'Slow down a little, then try again.');
    const aud = room.audienceCode;
    const run = (method, path, b) => coreHandle({ method, path: '/api/questions' + path, body: b, store, now, cache, notify, trusted: true, headers: {}, limits: null, ip: 'crew', onQuestion: recordQuestionEvent, gate: questionGate, actor: { id: me.id, name: me.name, role: me.role || 'host' }, qcid: call.cid ? me.id + '.' + call.cid : '' });
    const by = { id: me.id, name: me.name };
    const tell = (data) => send(room, 'question', { action: call.action, by, at: now, ...data });
    const fail = (r) => (r.status === 409 && r.body && r.body.error === LV.GATE_ERROR ? out(409, r.body) : err(r.status, (r.body && r.body.error) || 'That did not go through.'));
    if (call.action === 'add') {
      const key = me.id + ':' + call.cid;
      if (room.qcids.has(key)) return out(200, { ok: true, id: room.qcids.get(key), duplicate: true });
      if (shared) { const seen = await lcache.get('qc:' + sk(room) + ':' + key); if (seen) return out(200, { ok: true, id: seen, duplicate: true }); }
      // A room's marks the question as its team's own (core.js teamOf): no name line where no name was typed.
      const own = room.state && room.state.state && room.state.state.room ? 'room-crew-' : 'crew-';
      const r = await run('POST', `/session/${aud}/question`, { text: call.text, name: call.name || '', deviceId: own + me.id, author: { id: me.id, name: me.name, role: me.role || C.DEFAULT_ROLE } });
      if (r.status !== 201) return fail(r);
      room.qcids.set(key, r.body.id);
      if (shared) await lcache.put('qc:' + sk(room) + ':' + key, r.body.id, { ttlHours: 1 });
      while (room.qcids.size > 500) room.qcids.delete(room.qcids.keys().next().value);
      tell({ id: r.body.id, text: C.cleanQuestionText(call.text), status: 'new', author: { id: me.id, name: me.name, role: me.role || C.DEFAULT_ROLE } });
      return out(201, { ok: true, id: r.body.id, status: 'new' });
    }
    if (call.action === 'everyoneSees') {
      const r = await run('POST', `/session/${aud}/settings`, { everyoneSees: call.on });
      if (r.status !== 200) return fail(r);
      tell({ on: call.on });
      return out(200, { ok: true, everyoneSees: call.on });
    }
    if (call.action === 'startFresh') {
      const r = await run('POST', `/session/${aud}/open`, {});
      if (r.status !== 200) return fail(r);
      tell({});
      return out(200, { ok: true });
    }
    const shownIds = async () => {
      const r = await run('GET', `/session/${aud}/questions`, undefined);
      return r.status === 200 ? r.body.questions.filter((q) => q.status === 'shown').map((q) => q.id) : null;
    };
    const setStatus = (id, status) => run('POST', `/question/${id}/status`, { status });
    if (call.action === 'clear') {
      const ids = await shownIds();
      if (!ids) return err(503, 'Try again in a moment.');
      for (const id of ids) { const r = await setStatus(id, 'new'); if (r.status !== 200) return fail(r); }
      if (ids.length) setSlot(room, 'slot', null, me, now, 'question.clear');
      tell({ cleared: ids });
      return out(200, { ok: true, cleared: ids });
    }
    // Every other action names a question, which must be this session's own.
    const hit = cache && cache.findQuestion(call.questionId);
    const q = hit ? hit.q : await store.getQuestion(call.questionId);
    if (!q || q.session_code !== aud) return err(404, 'That question is gone.');
    if (call.action === 'editing') {
      const before = C.presenceActive(room.presence, q.id, now).map((x) => x.id).join(',');
      C.presenceSet(room.presence, q.id, me, call.on, now);
      if (C.presenceActive(room.presence, q.id, now).map((x) => x.id).join(',') !== before) send(room, 'presence', presenceFrame(room, q.id, now));
      return out(200, { ok: true, id: q.id, editors: C.presenceActive(room.presence, q.id, now).filter((x) => x.id !== me.id) });
    }
    if (call.action === 'edit') {
      const c = C.editConflict({ base: call.base, force: call.force, current: q.text });
      if (c) return out(409, { error: 'That question was changed while you were editing it.', conflict: true, kind: 'edit', id: q.id, current: { text: c.current } });
    }
    if (call.action === 'edit' || call.action === 'reply') {
      if (call.action === 'edit' && C.presenceSet(room.presence, q.id, me, false, now) && !C.presenceActive(room.presence, q.id, now).some((x) => x.id === me.id)) send(room, 'presence', presenceFrame(room, q.id, now));
      const r = await run('POST', `/question/${q.id}/${call.action}`, { text: call.text });
      if (r.status !== 200) return fail(r);
      tell({ id: q.id, ...(call.action === 'edit' ? { text: r.body.text } : { reply: r.body.reply }) });
      return out(200, { ok: true, id: q.id, ...(call.action === 'edit' ? { text: r.body.text } : { reply: r.body.reply }) });
    }
    const to = C.Q_STATUS[call.action];
    const need = C.Q_FROM[call.action];
    if (need && !need.includes(q.status)) return out(200, { ok: true, id: q.id, status: q.status, unchanged: true });   // hiding what is no longer on screen is no error
    if (q.status === to && call.action !== 'show') return out(200, { ok: true, id: q.id, status: to, unchanged: true });
    let cleared = [];
    if (call.action === 'show') {
      // Exactly one question is on the room screen: whatever else was shown goes back to new first, as on the Mac.
      const ids = await shownIds();
      if (!ids) return err(503, 'Try again in a moment.');
      const clash = C.slotConflict({ expect: call.expect, force: call.force, shownIds: ids, targetId: q.id });
      if (clash) {
        const cur = C.slotView(room.slot);
        const by = clash.currentId !== null && room.slot.value === clash.currentId ? cur.by : C.HOST_WHO;
        return out(409, { error: 'Someone just put another question on screen.', conflict: true, kind: 'slot', current: { id: clash.currentId, by, at: by === cur.by ? cur.at : 0 } });
      }
      cleared = ids.filter((id) => id !== q.id);
      // The screen changes for everybody NOW (L7); the store catches up behind it, and the screen goes back if it cannot.
      const before = room.slot;
      const pushed = q.status !== 'shown' || cleared.length > 0 || room.slot.value !== q.id;
      if (pushed) setSlot(room, 'slot', q.id, me, now, 'question.show', q.text);
      const undo = () => { if (pushed) restoreSlot(room, before, now); };
      for (const id of cleared) { const r = await setStatus(id, 'new'); if (r.status !== 200) { undo(); return fail(r); } }
      if (q.status === 'shown') { tell({ id: q.id, status: 'shown', cleared }); return out(200, { ok: true, id: q.id, status: 'shown', cleared }); }
      const rs = await setStatus(q.id, to);
      if (rs.status !== 200) { undo(); return fail(rs); }
      tell({ id: q.id, status: to, cleared });
      return out(200, { ok: true, id: q.id, status: to, ...(cleared.length ? { cleared } : {}) });
    }
    const wasShown = q.status === 'shown';
    const before = room.slot;
    if (wasShown) setSlot(room, 'slot', null, me, now, call.action === 'hide' ? 'question.hide' : null);
    const r = await setStatus(q.id, to);
    if (r.status !== 200) { if (wasShown) restoreSlot(room, before, now); return fail(r); }
    tell({ id: q.id, status: to, cleared });
    return out(200, { ok: true, id: q.id, status: to, ...(cleared.length ? { cleared } : {}) });
  }

  // LS9: a room that could not be looked up (the cache did not answer) is 503 "try again", never "no such room".
  async function handle(req) {
    try { return await handleOne(req); } catch (e) { if (e && e.unasked) return err(503, 'Try again in a moment.'); throw e; }
  }
  async function handleOne({ method, path, headers = {}, query = {}, body, raw = null, store, now = Date.now(), ip = 'unknown', limits = null, cache = null, notify = () => {}, reactions = null, user = async () => null }) {
    const parts = String(path || '/').replace(/^\/api\/cohost(?=\/|$)/, '').split('/').filter(Boolean).map((p) => { try { return decodeURIComponent(p); } catch (_) { return ''; } });
    if (rooms.size > C.MAX_ROOMS / 2) sweep(now);
    const [a, b, c, d] = parts;

    // ---- the browser joins with the session code (the same digits the audience and presenters use)
    if (a === 'join' && parts.length === 1 && method === 'POST') {
      if (limits && !limits.allow('join', ip, now)) return err(429, 'Slow down a little, then try again.');
      // The crew joins by invite (crew-signin-only.md): no token, no knock, whatever the code (so the answer is no oracle for codes either).
      const tokenGiven = !!(body && typeof body.cohostToken === 'string' && body.cohostToken);
      if (!legacyKnock && !tokenGiven) return err(410, INVITE_ONLY, { code: 'invite_only' });
      if (limits && limits.blocked(ip, now)) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      const room = await live(body && body.code, now, undefined, store);
      if (!room) { const gone = await endedForShared(body && body.code); if (gone) return endedAnswer(gone); if (limits && !(await known(store, body && body.code))) limits.miss(ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage).'); }
      const had = await findCohost(room, body.cohostToken);
      if (!legacyKnock && !(had && had.state === 'allowed')) return err(410, INVITE_ONLY, { code: 'invite_only' });   // an old pending knock gets no further either
      // A replaced code (New code) still lets back in whoever was already let in, but takes no new knock.
      if (!(had && had.state === 'allowed') && room.code !== R.normalizeCode(body.code)) { if (limits) limits.miss(ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage).'); }
      if (had && had.state === 'allowed') {
        hostPush(room, 'joined', { id: had.id, name: had.name, kind: had.kind, label: had.label, role: had.role || C.DEFAULT_ROLE, ...userPart(had, true) }, now);
        return out(200, { code: room.code, id: had.id, cohostToken: body.cohostToken, role: had.role || C.DEFAULT_ROLE, ...userPart(had, false) });
      }
      const name = C.cleanName(body.name);
      if (!name) return err(400, 'Type your name first.');
      if ([...room.cohosts.values()].filter((k) => k.state === 'pending').length >= C.MAX_PENDING_KNOCKS) return err(429, 'The host already has people waiting. Try again in a minute.');
      const token = hex(32);
      const id = hex(8);
      const kind = body.device === 'phone' || body.device === 'desktop' ? body.device : C.deviceKind(headers['user-agent']);
      const k = { id, name, kind, label: C.label(name, kind), tokenHash: hashKey(token), state: 'pending', at: now, joinedAt: null, rate: newCohostRate() };
      room.cohosts.set(id, k);
      hostPush(room, 'knock', { id, label: k.label, name, kind }, now);
      return out(200, { code: room.code, id, knockId: id, cohostToken: token });
    }

    // ---- the Mac opens the co-host room for its session code (idempotent)
    if (a && b === 'open' && parts.length === 2 && method === 'POST') {
      if (limits && !limits.allow('stage', ip, now)) return err(429, 'Slow down a little, then try again.');
      const code = R.normalizeCode(a);
      const session = code && await findTeamSession(store, code);   // the TEAM code only; the audience code opens nothing here
      if (!session || R.isExpired(session, now)) return err(404, 'not found');
      const key = headers['x-host-key'];
      if (typeof key !== 'string' || !key || !sameHash(hashKey(key), session.host_key_hash)) return err(403, 'forbidden');
      // A room that exists on any instance (rm) is not made again: created:false, so the Mac keeps its action position.
      await sharedTail;
      const existing = rooms.get(code) || await hydrate(code, now, store);
      if (!existing) {
        if (rooms.size >= C.MAX_ROOMS) return err(503, 'try again');
        const fresh = newRoom({ meta: { key: L.sessionKey(session), code, codes: [code], audienceCode: session.code, hostHash: session.host_key_hash, expiresAt: Number(session.expires_at), ownerControl: true, epoch: now }, store, now });
        rooms.set(code, fresh);
      } else {
        const had = existing; extend(had, now); had.store = store; await touchHost(had, now); macCheck(had, now);
        try { await loadRecords(had, store); } catch (_) { /* unknown until a read works (LS8) */ }
        publishRoom(had, now, true); putMeta(had, now);
        return out(200, { ok: true, created: false, room: roomStateOf(had, now) });
      }
      // The session's ledger is read once the room exists, so the first push after a restart already knows what was there.
      const made = rooms.get(code);
      roomByKey.set(made.key, made);
      await putMeta(made, now);
      await rs.seen(sk(made), now, { force: true });
      rs.delEnded(code).catch(() => {});
      if (changes) changes.forKey(made.key, 'sessions');   // room /open: the row is live for everyone who sees it
      ended.delete(code);   // a new room under a code that ended: it is live again
      try { await loadRecords(made, store); } catch (_) { /* the first call that needs it tries again */ }
      publishRoom(made, now, true);
      return out(200, { ok: true, created: true, room: roomStateOf(made, now) });
    }

    if (a && b) {
      const room = await live(a, now, headers, store);
      // Never for the host: a request with the room's host key is not a guess, whatever others behind the same address did.
      if (limits && limits.blocked(ip, now) && !(room && hostOk(room, headers))) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      if (!room) { const gone = await endedForShared(a); if (gone) return endedAnswer(gone); if (limits && !(await known(store, a))) limits.miss(ip, now); return err(404, 'not found'); }
      const rest = parts.slice(2);
      if (store) room.store = store;

      // ================= notes and messages: the host (X-Host-Key) or a crew member (token), same calls
      if ((b === 'note' || b === 'message' || b === 'records') && !(b === 'records' && c === 'done')) {
        const isHost = hostOk(room, headers);
        const crew = isHost ? null : await authCohost(room, headers, query);
        if (!isHost && !crew) return err(403, 'forbidden');
        const actor = isHost ? hostActor(room) : crewActor(crew);
        if (b === 'records') {
          if (method !== 'GET') return err(404, 'not found');
          if (crew && !C.rateOk(crew.rate.polls, now, C.RATE.pollsPerMinute)) return err(429, 'Slow down a little, then try again.');
          try { await loadRecords(room, store); await ledger.refresh(room.key, store); } catch (_) { return err(503, 'Try again in a moment.'); }
          const after = L.cursorOf(query && query.after);   // a digit string: the cursor is past 2^53
          const all = recordsFor(room, actor.id, isHost, after);
          const cut = all.length > C.RECORDS_PER_CALL;
          const records = cut ? all.slice(0, C.RECORDS_PER_CALL) : all;
          // `last` is the cursor to ask from next (a ROWID): the newest row there is, or where a cut answer stopped. Rows just under the cursor that committed late
          // come back in the overlap of the next answer; the reader dedupes by id and seq. `state`: every live value with the time it was set.
          return out(200, { records, last: cut ? records[records.length - 1].seq : L.seqMax(after, ledger.last(room.key)), state: ledger.states(room.key) });
        }
        if (method !== 'POST') return err(404, 'not found');
        if (b === 'note' && rest.length > 1 && !(rest.length === 2 && rest[1] === 'react')) return err(404, 'not found');
        return writeRecord(room, store, actor, isHost ? room.hostRate : crew.rate.records, b === 'note' && rest[1] === 'react' ? 'react' : b, b === 'note' ? c : null, body, now);
      }

      // ================= pictures and videos in the chat: the host (X-Host-Key) or a crew member (token)
      if (b === 'file') {
        const isHost = hostOk(room, headers);
        const crew = isHost ? null : await authCohost(room, headers, query);
        if (!isHost && !crew) return err(403, 'forbidden');
        if (shared) await syncState(room, false);
        const rate = isHost ? (room.hostFiles || (room.hostFiles = [])) : (crew.rate.files || (crew.rate.files = []));
        return chatFiles.handle({ room, actor: isHost ? hostActor(room) : crewActor(crew), rate, method, rest, query, body, raw, store, now });
      }

      // ================= a new section (sections.md SC7): the host or an operator. {cid, name?, slot?}
      if (b === 'section' && parts.length === 2) {
        if (method !== 'POST') return err(404, 'not found');
        const isHost = hostOk(room, headers);
        const crew = isHost ? null : await authCohost(room, headers, query);
        if (!isHost && !crew) return err(403, 'forbidden');
        if (crew && roleNow(crew) === 'moderator') return noOperator(crew);
        const bd = body && typeof body === 'object' && !Array.isArray(body) ? body : {};
        if (typeof bd.cid !== 'string' || !SR.CID_RE.test(bd.cid)) return err(400, 'bad cid');
        const cd = L.cleanSectionData({ ...(bd.name !== undefined && L.cleanSectionName(bd.name) ? { name: bd.name } : {}), ...(bd.slot !== undefined && bd.slot !== null ? { slot: bd.slot } : {}), source: 'manual' });
        if (!cd.ok) return err(400, cd.error);
        const rate = isHost ? room.hostRate : crew.rate.records;
        if (!C.rateOk(rate, now, 20)) return err(429, 'Slow down a little, then try again.');
        const w = await writeSection(room, store, isHost ? hostActor(room) : crewActor(crew), { cid: bd.cid, kind: 'section.start', take_ms: null, take_no: null, end_ms: undefined, deleted: false, data: cd.data }, now);
        if (w.status) return w;
        return out(w.duplicate ? 200 : 201, { section: w.record, ...(w.held ? { held: true } : {}), ...(w.duplicate ? { duplicate: true } : {}) });
      }

      // ================= audience reactions and the session's name: the host (X-Host-Key) or a crew member (token)
      if ((b === 'reaction-set' || b === 'title') && parts.length === 2) {
        const isHost = hostOk(room, headers);
        const crew = isHost ? null : await authCohost(room, headers, query);
        if (!isHost && !crew) return err(403, 'forbidden');
        if (!reactions) return err(404, 'not found');
        const row = reactions.known(room.audienceCode) || !store ? undefined : await store.getSession(room.audienceCode);
        if (b === 'reaction-set' && method === 'GET') return out(200, { ok: true, ...reactions.config(room.audienceCode, row) });
        if (method !== 'POST') return err(404, 'not found');
        if (b === 'reaction-set' && crew && await noSwitches(room, crew)) return noOperator(crew);
        const by = isHost ? { id: 'host', name: hostActor(room).name } : { id: crew.id, name: crew.name };
        if (b === 'title') {
          if (crew && roleNow(crew) === 'moderator') return noOperator(crew);
          const rate = isHost ? (room.titleRate || (room.titleRate = [])) : crew.rate.titles;
          if (!C.rateOk(rate, now, C.RATE.titlesPerMinute)) return err(429, 'Slow down a little, then try again.');
          const r = await coreHandle({ method: 'POST', path: `/api/questions/session/${room.audienceCode}/title`, body: { title: body && body.title }, store, now, cache, notify, reactions, trusted: true, headers: {}, limits: null, ip: 'crew' });
          if (r.status !== 200) return err(r.status, (r.body && r.body.error) || 'That did not go through.');
          send(room, 'title', { title: r.body.title, by });
          ledger.setState(room.key, store, 'title', { title: r.body.title, by }, now);
          hostNudge(room, 'title', { title: r.body.title, by }, now);
          return out(200, { ok: true, title: r.body.title });
        }
        const patch = {};
        if (!body || typeof body !== 'object' || (body.enabled === undefined && body.emoji === undefined)) return err(400, 'Send enabled, emoji, or both.');
        if (body.enabled !== undefined) { if (typeof body.enabled !== 'boolean') return err(400, 'enabled must be true or false.'); patch.enabled = body.enabled; }
        if (body.emoji !== undefined) { const v = R.validateReactionSet(body.emoji); if (!v.ok) return err(400, v.error); patch.emoji = v.emoji; }
        const rate = isHost ? (room.setRate || (room.setRate = [])) : crew.rate.sets;
        if (!C.rateOk(rate, now, C.RATE.reactionSetsPerMinute)) return err(429, 'Slow down a little, then try again.');
        let cfg;
        try { cfg = await reactions.setConfig(store, room.audienceCode, row, patch); } catch (_) { return err(503, 'That could not be saved. Try again.'); }
        const { stored, ...pub } = cfg;
        send(room, 'reactionSet', { ...pub, by });
        hostNudge(room, 'reactionSet', pub, now);
        notify(room.audienceCode);
        return out(200, { ok: true, ...pub, ...(stored === 'memory' ? { stored: 'memory' } : {}) });
      }

      // ================= the host's own question calls: the same door as the crew's (the Mac asks, the server decides against the screen)
      if (b === 'question' && parts.length === 2 && method === 'POST' && hostOk(room, headers)) {
        touchHost(room, now);
        return questionCall(room, { ...hostActor(room), rate: room.hostAct }, body, store, now, cache, notify);
      }

      // ================= the Mac's heartbeat (live-truth.md LT1): every 5 s with the host key; the answer is the room state
      if (b === 'ping' && parts.length === 2 && method === 'POST') {
        if (!hostOk(room, headers)) return err(403, 'forbidden');
        await touchHost(room, now);
        if (now - (room.metaAt || 0) > 3600000) { putMeta(room, now); cs.renew(sk(room)).catch(() => {}); }   // the meta's TTL, renewed hourly by the ping
        try {
          await loadRecords(room, store); await ledger.refresh(room.key, store);
          // LS3: what the Mac says it is doing. An older Mac says nothing and changes nothing.
          if (liveTruth && body && (body.recording === 'on' || body.recording === 'paused') && Number.isInteger(body.takeNo)) { room.store = store || room.store; await reopenTake(room, body.takeNo, now); }
        } catch (_) { /* the state below is what this process knows */ }
        return out(200, { ok: true, ...(roomStateOf(room, now) || {}) });
      }

      // ================= the Mac as a producer (session-ledger.md L2, L4): rec.start / rec.pause / rec.resume / rec.stop, idempotent by cid
      if (b === 'event' && parts.length === 2 && method === 'POST') {
        if (!hostOk(room, headers)) return err(403, 'forbidden');
        touchHost(room, now);
        const v = L.validateProducerEvent(body);
        if (!v.ok) return err(400, v.error);
        if (L.SECTION_KINDS.includes(v.kind)) {
          const w = await writeSection(room, store, { id: 'mac', name: whoOf(hostActor(room)).name, role: 'host' }, v, now);
          if (w.status) return w;
          return out(w.duplicate ? 200 : 201, { event: w.record, ...(w.duplicate ? { duplicate: true } : {}), ...(w.memory ? { stored: 'memory' } : {}) });
        }
        // A rec event is judged against the whole take, so it is read now: this copy's ledger may be older than another instance's rec.start.
        try { await loadRecords(room, store); await ledger.refresh(room.key, store, { force: v.kind.startsWith('rec.') }); } catch (_) { return err(503, SAVE_FAILED); }
        if (v.kind.startsWith('rec.')) {
          const r = await writeRecEvent(room, store, v, now);
          if (r.status) return r;
          const answer = out(r.duplicate ? 200 : 201, { event: L.recordFromEvent(r.event), takeNo: r.event.take_no, ...(r.duplicate ? { duplicate: true } : {}), ...(r.memory ? { stored: 'memory' } : {}) });
          if (!r.duplicate) {
            if (v.kind === 'rec.start') { if (!(await consumeQueuedSection(room, r.event.take_no, now))) await writeAutoSection(room, r.event.take_no, now); }
            if (v.kind === 'rec.stop') await closeSectionsAfterStop(room, now);
            // A room's question already on screen is in this take (core.js, `anytime`). Never fails the rec event.
            if (v.kind === 'rec.start' || v.kind === 'rec.resume') await keepOnScreen({ store, code: room.audienceCode, onQuestion: recordQuestionEvent, now }).catch((e) => console.error('question on screen not kept', e && e.message ? e.message : String(e)));
          }
          return answer;
        }
        if (v.kind === 'chat' || v.kind === 'zreaction') { const g = gateOf(room, room.key); if (g) return out(409, LV.gateBody(g)); }   // LT10: Zoom chat and reactions outside a take stay on the Mac
        const host = whoOf(hostActor(room));
        // The wall clock is the server's; the take time is what the Mac says, else what the server works out from the rec.* events so far (L4).
        const ev = { eid: v.eid || 'e' + hex(8), kind: v.kind, cid: v.cid, by: { id: 'mac', name: host.name, role: 'host' }, to: '', at: L.macAt(v, now), take_ms: v.take_ms, end_ms: v.end_ms == null ? null : v.end_ms, take_no: v.take_no, data: v.data, deleted: false };
        if (L.MAC_KINDS.includes(v.kind) && ledger.count(room.key, v.kind) >= L.MAC_KIND_CAP[v.kind]) return err(429, 'Too many of those in one session.');
        if (ev.take_ms === null && v.kind !== 'rec.start' && !L.MAC_KINDS.includes(v.kind)) { const t = L.takeMsAt(ledger.recEvents(room.key), now); if (t !== null) ev.take_ms = t; }
        if (v.kind === 'rec.start' && ev.take_ms === null) ev.take_ms = 0;
        let done;
        try { done = await ledger.append(room.key, store, ev, room.storeCode); } catch (_) { return err(503, SAVE_FAILED); }
        return out(done.duplicate ? 200 : 201, { event: L.recordFromEvent(done.event), ...(done.duplicate ? { duplicate: true } : {}), ...(done.memory ? { stored: 'memory' } : {}) });
      }

      // ================= host calls
      if (['reactions', 'role', 'records', 'cohosts', 'admit', 'remove', 'owner-control', 'state', 'levels', 'ack', 'host'].includes(b) || (b === 'preview' && method === 'POST') ||
          (b === 'thumb' && method === 'POST') || (b === 'upload' && method === 'GET') || (b === 'upload' && c && rest[1] === 'delete')) {
        if (!hostOk(room, headers)) return err(403, 'forbidden');

        if (b === 'cohosts' && method === 'GET') {
          await syncCrew(room);
          await views.read(room);
          const knocks = [...room.cohosts.values()].filter((k) => k.state === 'pending').map((k) => ({ id: k.id, label: k.label, name: k.name, kind: k.kind, at: k.at }));
          return out(200, { cohosts: publicList(room, true), knocks, watching: watching(room), ...forMac(room) });
        }
        if (b === 'admit' && method === 'POST') {
          const k = body && typeof body.id === 'string' ? room.cohosts.get(body.id) : null;
          if (!k || k.state !== 'pending') return err(404, 'not found');
          if (body.allow === true) {
            if (body.role !== undefined && !C.isRole(body.role)) return err(400, 'bad role');
            const role = body.role || C.DEFAULT_ROLE;
            await syncCrew(room);
            const full = C.seatFree(allowed(room), role);
            if (full) return err(409, full);
            k.state = 'allowed'; k.at = now; k.joinedAt = now; k.role = role;
            await persist(room, k);
            if (await seatCheck(room, k)) { crewHint(room); return err(409, 'Two operators are already in.'); }
            crewHint(room);
            hostPush(room, 'joined', { id: k.id, name: k.name, kind: k.kind, label: k.label, role, ...userPart(k, true) }, now);
            send(room, 'cohosts', { cohosts: publicList(room) });
            await crewJoined(room, k);
            return out(200, { ok: true, role, needsSignIn: needsSignIn(k) });
          } else { k.state = 'declined'; k.at = now; }
          return out(200, { ok: true });
        }
        if (b === 'role' && method === 'POST') {
          if (body && typeof body.id === 'string' && !room.cohosts.has(body.id)) await syncCrew(room);
          const k = body && typeof body.id === 'string' ? room.cohosts.get(body.id) : null;
          if (!k || k.state !== 'allowed') return err(404, 'not found');
          if (!C.isRole(body.role)) return err(400, 'bad role');
          if (k.role !== body.role) {
            await syncCrew(room);
            const full = C.seatFree(allowed(room), body.role, k.id);
            if (full) return err(409, full);
            k.role = body.role;
            if (k.rev) { const w = await cs.update(sk(room), k.id, (m) => ({ ...m, role: body.role })); if (w) { k.rev = w.rev; k.vAt = clock(); } }
            if (await seatCheck(room, k)) { crewHint(room); announce(room, now); return err(409, 'Two operators are already in.'); }
            if (k.door) await tellHelpers(onRole, room, k, { role: k.role });
            crewHint(room);
            hostPush(room, 'role', { id: k.id, role: k.role, ...userPart(k, true) }, now);
            announce(room, now);
          }
          return out(200, { ok: true, role: k.role, needsSignIn: needsSignIn(k) });
        }
        if (b === 'reactions' && method === 'GET') {
          if (!reactions) return err(404, 'not found');
          const after = /^\d+$/.test(String(query.after)) ? parseInt(query.after, 10) : 0;
          return out(200, await reactions.closedAfter(store, room.audienceCode, after));
        }
        if (b === 'records' && c === 'done' && method === 'POST') {
          const seq = C.parseDoneSeq(body);
          if (seq === null) return err(400, 'bad seq');
          if (shared) { const cur = await lcache.get('rd:' + sk(room)); room.recs.doneSeq = L.seqMax(room.recs.doneSeq, cur && typeof cur.doneSeq === 'string' ? cur.doneSeq : '0'); }
          room.recs.doneSeq = L.seqMax(room.recs.doneSeq, seq);
          if (shared) await lcache.put('rd:' + sk(room), { doneSeq: room.recs.doneSeq }, { ttlHours: 12 });
          return out(200, { ok: true, done: room.recs.doneSeq });
        }
        if (b === 'owner-control' && method === 'POST') {
          if (!body || typeof body.allow !== 'boolean') return err(400, 'Send allow as true or false.');
          await setOwnerControl(room, body.allow, now);
          return out(200, { ok: true, allow: room.ownerControl });
        }
        if (b === 'remove' && method === 'POST') {
          if (body && typeof body.id === 'string' && !room.cohosts.has(body.id)) await syncCrew(room);
          const k = body && typeof body.id === 'string' ? room.cohosts.get(body.id) : null;
          if (!k || k.state !== 'allowed') return err(404, 'not found');
          const kept = k.rev ? await cs.get(sk(room), k.id) : null;
          const door = !!(kept ? kept.door : k.door);
          const mark = await lcache.get(helperMark(room, k.id));
          const byHelper = !!mark && now - mark.at < HELPER_REMOVE_MS && !!(k.user || k.guest) && !k.owner;
          if (mark) await lcache.del(helperMark(room, k.id));
          // Whom the removal is remembered for: the account, and for somebody who came without one, the door's id of them.
          const gone = k.owner ? [] : [k.user, k.guest ? { id: k.guest, name: k.name, email: '' } : null].filter(Boolean);
          if (byHelper) for (const who of gone) await lcache.put(barKey(room.key, who), { at: now }, { ttlHours: 12 });
          // Told before the seat goes, so whoever remembers the removal knows it before the person's page asks again (rooms-helpers.js).
          for (const who of beforeRemove ? gone : []) await beforeRemove({ key: room.key, user: who }).catch((e) => console.error('removal not remembered', e && e.message ? e.message : String(e)));
          // Another Remove of the same person finished while this one waited: they are gone, and it is not said twice.
          if (!room.cohosts.has(k.id)) return err(404, 'not found');
          endCohostStreams(room, k.id, 'removed');
          dropUploads(room, k.id);
          room.cohosts.delete(k.id);
          if (k.rev) await cs.remove(sk(room), k.id);
          crewHint(room);
          // crew-invites.md I33: a signed-in person the host removes cannot come back through their invite (plans.js marks it).
          if (onRemoved && k.user && !k.owner && !door && !byHelper) Promise.resolve().then(() => onRemoved({ key: room.key, user: k.user, now })).catch((e) => console.error('invite not closed', e && e.message ? e.message : String(e)));
          announce(room, now);
          return out(200, { ok: true });
        }
        if (b === 'state' && method === 'POST') {
          const v = C.validateState(body);
          if (!v.ok) return err(400, v.error);
          if (Buffer.byteLength(JSON.stringify(v.state)) > C.MAX_STATE_JSON) return err(413, 'state too large');
          if (shared) await syncState(room, false);
          if (v.state.room === true && v.state.chat !== undefined) v.state.chat = C.roomChat(v.state.chat);
          if (room.state && v.rev <= room.state.rev) return out(409, { error: 'stale', rev: room.state.rev });
          if (room.stateAt && now - room.stateAt < C.RATE.stateMinGapMs) return out(429, { error: 'slow down', retryMs: C.RATE.stateMinGapMs });
          room.state = { rev: v.rev, state: v.state }; room.stateAt = now;
          if (v.state && v.state.room === true) room.ofRooms = true;   // stays: the last picture before closing no longer says so
          if (shared) { await lcache.putIfNewer('rs:' + sk(room), { rev: v.rev, state: v.state, at: now }, { ttlHours: 12 }); fanout.publish(room.key, { type: 'hint', part: 'snap', at: clock() }); }
          sendState(room);
          // The take clock and the session's name go out as live values (with their value, at once); nothing is sent when they said the same.
          const rv = L.recordingFromSnapshot(v.state, now);
          if (rv) ledger.setState(room.key, store, 'recording', rv, now);
          if (typeof v.state.sessionName === 'string' && v.state.sessionName) ledger.setState(room.key, store, 'title', { title: v.state.sessionName, by: { id: 'host', name: hostActor(room).name } }, now);
          reconcileFromState(room, v.state, now);
          return out(200, { ok: true, watching: watching(room), ...forMac(room) });
        }
        if (b === 'levels' && method === 'POST') {
          const n = watching(room);
          if (!n) return out(200, { ok: true, watching: 0 });
          const levels = C.validateLevels(body);
          if (!levels) return err(400, 'bad levels');
          if (room.levelsAt && now - room.levelsAt < C.RATE.levelsMinGapMs) return out(200, { ok: true, dropped: true, watching: n, ...forMac(room) });
          room.levelsAt = now;
          send(room, 'levels', { levels, t: now }, { filter: (e) => roleNow(e.cohost) !== 'moderator' });
          return out(200, { ok: true, watching: n, ...forMac(room) });
        }
        if (b === 'preview' && method === 'POST') {
          if (!raw) return err(413, 'preview too large');
          if (!C.isJpeg(raw)) return err(415, 'preview must be a JPEG');
          const pic = picOf(query.pic), [at, sentAt, key] = HELD[pic];
          if (room[sentAt] && now - room[sentAt] < C.RATE.previewMinGapMs) return out(429, { error: 'slow down', retryMs: C.RATE.previewMinGapMs });
          // The number comes from the room's last preview (this instance's, else the cache's: another instance may have received the earlier ones).
          let last = room[at] ? room[at].n : 0;
          if (!last) { const m = await lcache.get(key + sk(room)); last = m && Number.isInteger(m.n) ? m.n : 0; }
          const n = last + 1;
          try {
            await bytes.put(LK.preview(sk(room), pic), raw, { contentType: 'image/jpeg' });
            await lcache.put(key + sk(room), { n, at: now }, { ttlHours: 1 });
          } catch (e) { console.error('preview not stored', e && e.message ? e.message : String(e)); return out(503, { error: 'try again', retryMs: 2000 }); }
          room[at] = { n, buf: raw, at: now }; room[sentAt] = now;
          send(room, 'preview', { n, pic }, { filter: (e) => roleNow(e.cohost) !== 'moderator' });
          return out(200, { n, watching: watching(room), ...forMac(room) });
        }
        if (b === 'thumb' && method === 'POST') {
          if (!c || !C.THUMB_KEY_RE.test(c)) return err(400, 'bad key');
          if (!raw) return err(413, 'thumbnail too large');
          if (!C.isJpeg(raw)) return err(415, 'thumbnail must be a JPEG');
          if (!room.thumbs.has(c) && room.thumbs.size >= C.MAX_THUMBS) return err(409, 'too many thumbnails');
          let last = room.thumbs.get(c) ? room.thumbs.get(c).rev : 0;
          if (!last) { const m = await lcache.get('rt:' + sk(room) + ':' + c); last = m && Number.isInteger(m.rev) ? m.rev : 0; }
          const rev = last + 1;
          try {
            await bytes.put(LK.thumb(sk(room), c), raw, { contentType: 'image/jpeg' });
            await lcache.put('rt:' + sk(room) + ':' + c, { rev }, { ttlHours: 1 });
          } catch (e) { console.error('thumbnail not stored', e && e.message ? e.message : String(e)); return err(503, 'try again'); }
          room.thumbs.set(c, { rev, buf: raw, at: now });
          return out(200, { ok: true, rev });
        }
        if (b === 'ack' && method === 'POST') {
          const id = body && body.id;
          let owner = typeof id === 'string' ? room.owners.get(id) : null;
          if (!owner && shared && typeof id === 'string' && id) { const o = await lcache.get('ao:' + sk(room) + ':' + id); owner = typeof o === 'string' && o ? o : null; }
          if (!owner) return err(404, 'unknown action');
          if (body.received !== true && body.ok !== true) await pressFailed(room, id);
          if (shared) {
            // The sender's stream may be on another instance: the ack is a message to the sender, delivered by whichever instance holds the stream.
            if (body.received === true) await ms.send(sk(room), { to: owner, type: 'ack-received', data: { id } });
            else {
              const data = { id, ok: body.ok === true };
              if (!data.ok) data.error = typeof body.error === 'string' ? body.error.slice(0, 200) : 'failed';
              else if (typeof body.message === 'string' && body.message) data.message = body.message.slice(0, 200);
              await ms.send(sk(room), { to: owner, type: 'ack', data, ref: id });
            }
            fanout.publish(room.key, { type: 'hint', part: 'mail', at: clock() });
            drainMail(room).catch(() => {});
            return out(200, { ok: true });
          }
          // K6.1: "received" is not the answer: it goes to the sender at once and is not kept for replay (a reconnect only needs the final one).
          if (body.received === true) { send(room, 'ack', { id, received: true }, { only: owner }); return out(200, { ok: true }); }
          const item ={ seq: ++room.ackSeq, to: owner, id, ok: body.ok === true };
          if (!item.ok) item.error = typeof body.error === 'string' ? body.error.slice(0, 200) : 'failed';
          else if (typeof body.message === 'string' && body.message) item.message = body.message.slice(0, 200);   // what happened, for actions that report (clip)
          room.acks.push(item);
          while (room.acks.length > C.ACK_KEEP) room.acks.shift();
          send(room, 'ack', { seq: item.seq, id: item.id, ok: item.ok, error: item.error, message: item.message }, { id: item.seq, only: owner });
          return out(200, { ok: true });
        }
        if (b === 'host' && c === 'stream' && method === 'GET') {
          try { await loadRecords(room, store); } catch (_) { return err(503, 'Try again in a moment.'); }
          const after = C.parseAfter(query, headers, ACK_CAP);
          const backlog = shared ? (await ms.read(sk(room), { to: 'host', after, settle: true })).items : null;
          return { status: 200, body: null, stream: { kind: 'host', room, after, backlog, recordsAfter: recordsAfterOf(query) } };
        }
        if (b === 'host' && c === 'actions' && method === 'GET') {
          // The taps ride the answer as the stream's own nudge does: seq 0, so `last` never moves for them.
          const recent = tapsSince ? await newTaps(room) : {};
          const taps = Object.keys(recent).length ? [{ seq: 0, type: 'taps', data: { recent }, at: now }] : [];
          if (shared) {
            const r = await ms.read(sk(room), { to: 'host', after: C.parseAfter(query, {}, ACK_CAP), settle: true });
            return out(200, { events: r.items.map((i) => ({ seq: i.seq, type: i.type, data: i.data, at: i.at })).concat(taps), last: r.items.length ? r.items[r.items.length - 1].seq : C.parseAfter(query, {}, ACK_CAP) });
          }
          S.pruneMailbox(room.box, now);
          const items = S.signalsAfter(room.box, 'host', C.parseAfter(query, {}, ACK_CAP), now).map((i) => ({ seq: i.seq, type: i.type, data: i.data, at: i.at }));
          return out(200, { events: items.concat(taps), last: room.box.seq });
        }
        if (b === 'upload' && c && method === 'GET' && rest.length === 1) {
          const u = await lcache.get('ru:' + sk(room) + ':' + c);
          if (!u || !u.ready) return err(404, 'not found');
          // Streamed chunk by chunk: the server never holds more than one chunk of the file (app.js writes `pipe.chunks`).
          const count = Math.ceil(u.size / C.CHUNK_BYTES), dir = sk(room);
          const chunks = (async function* () {
            for (let i = 0; i < count; i++) {
              const part = await bytes.get(LK.chunk(dir, c, i));
              if (!part) throw new Error('chunk ' + i + ' missing');
              yield part;
            }
          })();
          return { status: 200, pipe: { chunks, length: u.size }, contentType: u.mime, headers: { 'X-File-Name': encodeURIComponent(u.name) } };
        }
        if (b === 'upload' && c && method === 'POST' && rest[1] === 'delete') {
          removeUpload(room, c);
          return out(200, { ok: true });
        }
        return err(404, 'not found');
      }

      // ================= co-host calls
      // Leave. Asked twice, or with a seat that is gone already, it is simply done. Allowed while the Mac is out of reach.
      if (b === 'leave' && parts.length === 2 && method === 'POST') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const k = await seatOf(room, headers['x-cohost-token'] || query.t);
        if (!k || k.state !== 'allowed') return out(200, { ok: true });
        if (shared) await syncState(room, false);
        if (!roomSeat(room, k)) return err(404, 'not found');
        await seatLeft(room, k, now);
        return out(200, { ok: true });
      }
      if (await unreached(room, await seatOf(room, headers['x-cohost-token'] || query.t))) return AWAY();
      if (b === 'knock' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const k = await findCohost(room, headers['x-cohost-token'] || query.t);
        if (!k) return err(403, 'forbidden');
        return out(200, { state: k.state, id: k.id, role: k.state === 'allowed' ? (k.role || C.DEFAULT_ROLE) : null, ...userPart(k, false) });
      }
      // Sign-in (A1): bind this crew session to the Catalyst user the REQUEST is signed in as. Any state, any role; the page sends nothing to trust.
      if (b === 'signin' && parts.length === 2 && method === 'POST') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const k = await findCohost(room, headers['x-cohost-token'] || query.t);
        if (!k) return err(403, 'forbidden');
        const u = await user();
        if (!u) return out(401, { error: C.NEEDS_SIGNIN, code: C.SIGNIN_CODE });
        if (!k.user || k.user.id !== u.userId) { bindUser(room, k, u, now); if (k.rev) { const w = await cs.update(sk(room), k.id, (m) => ({ ...m, userId: String(u.userId), email: u.email || '', userName: u.name || '' })); if (w) { k.rev = w.rev; k.vAt = clock(); } crewHint(room); }
          if (k.state === 'allowed') await crewJoined(room, k); }
        return out(200, { ok: true, role: k.role || C.DEFAULT_ROLE, ...userPart(k, false), name: u.name });
      }
      const me = await authCohost(room, headers, query);
      if (!me) return err(403, 'forbidden');
      me.droppedAt = me.droppedAt && clock(); seen(room, me);   // still there: a page on the slow way has no stream
      if (b === 'view' && parts.length === 2 && method === 'POST') {
        if (!C.rateOk(me.rate.views || (me.rate.views = []), now, 60)) return err(429, 'Slow down a little, then try again.');
        await views.said(room, me, !!(body && body.shown === true), body && body.picture);
        return out(200, { ok: true });
      }

      if (b === 'stream' && method === 'GET') {
        await takesFiles(room, me, query);
        try { await loadRecords(room, store); await ledger.refresh(room.key, store); } catch (_) { return err(503, 'Try again in a moment.'); }
        if (shared) await syncState(room, false);
        const ackAfter = C.parseAfter(query, headers, ACK_CAP);
        const acksBack = shared ? (await ms.read(sk(room), { to: me.id, after: ackAfter, settle: false, types: ['ack'] })).items : null;
        return { status: 200, body: null, stream: { kind: 'cohost', acksBack, room, cohost: me, reactionSet: reactions ? reactions.config(room.audienceCode, reactions.known(room.audienceCode) || !store ? undefined : await store.getSession(room.audienceCode)) : null, after: C.parseAfter(query, headers, ACK_CAP), recordsAfter: recordsAfterOf(query) } };
      }

      if (b === 'poll' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        if (!C.rateOk(me.rate.polls, now, C.RATE.pollsPerMinute)) return err(429, 'Slow down a little, then try again.');
        await takesFiles(room, me, query);
        const rev = parseInt(query.rev, 10) || 0;
        const ack = parseInt(query.ack, 10) || 0;
        let sharedAcks = null;
        if (shared) { await syncState(room, false); sharedAcks = (await ms.read(sk(room), { to: me.id, after: ack, settle: false, types: ['ack'] })).items; }
        const res = {
          rev: room.state ? room.state.rev : 0, previewN: room.preview && roleNow(me) !== 'moderator' ? room.preview.n : 0,
          previewPic: 'recording', audienceN: room.previewA && roleNow(me) !== 'moderator' ? room.previewA.n : 0,
          acks: shared ? sharedAcks.map((x) => ({ seq: x.seq, id: x.data.id, ok: x.data.ok, error: x.data.error, message: x.data.message })) : room.acks.filter((x) => x.to === me.id && x.seq > ack).map((x) => ({ seq: x.seq, id: x.id, ok: x.ok, error: x.error, message: x.message })),
          ...(roomStateOf(room, now) ? { room: roomStateOf(room, now) } : {}), slot: slotPayload(room), live: ledger.states(room.key), presence: C.presenceAll(room.presence, now),
          lastAck: shared ? (sharedAcks.length ? sharedAcks[sharedAcks.length - 1].seq : ack) : room.ackSeq, cohosts: publicList(room), you: userPart(me, false), mac: { online: macOnline(room, now), seenAt: room.hostSeenAt || null },
        };
        if (room.state && room.state.rev > rev) res.state = stateFor(room.state, roleNow(me) === 'moderator').state;
        return out(200, res);
      }
      if ((b === 'preview' || b === 'thumb') && method === 'GET' && roleNow(me) === 'moderator') return needsSignIn(me) ? noOperator(me) : err(403, C.OPERATORS_SEE_PICTURE);
      if (b === 'preview' && method === 'GET') {
        // A picture this instance got in the last second comes from memory; else the latest one is in Stratus (its number in the cache).
        const have = ETAG_N(headers['if-none-match']);
        const pic = picOf(query.pic), [at, , key] = HELD[pic];
        const local = room[at] && room[at].buf && now - room[at].at <= PREVIEW_LOCAL_MS ? room[at] : null;
        let n = local ? local.n : 0;
        if (!local) { const m = await lcache.get(key + sk(room)); n = m && Number.isInteger(m.n) ? m.n : 0; }
        if (!n) return err(404, 'no preview yet');
        const hd = { 'X-Preview-N': String(n), ETag: '"' + n + '"' };
        if (have !== undefined && Number(have) === n) return { status: 304, raw: Buffer.alloc(0), contentType: 'image/jpeg', headers: hd };
        const buf = local ? local.buf : await bytes.get(LK.preview(sk(room), pic));
        if (!buf) return err(404, 'no preview yet');
        return { status: 200, raw: buf, contentType: 'image/jpeg', headers: hd };
      }
      if (b === 'thumb' && method === 'GET') {
        if (!c || !C.THUMB_KEY_RE.test(c)) return err(404, 'not found');
        let t = room.thumbs.get(c);
        if (!t || !t.buf || now - (t.at || 0) > THUMB_LOCAL_MS) {
          const m = await lcache.get('rt:' + sk(room) + ':' + c);
          if (t && t.buf && m && m.rev === t.rev) t.at = now;     // still the newest: keep the local copy
          else {
            const buf = await bytes.get(LK.thumb(sk(room), c));
            if (!buf) return err(404, 'not found');
            t = { rev: m && Number.isInteger(m.rev) ? m.rev : (t ? t.rev : 1), buf, at: now };
            room.thumbs.set(c, t);
          }
        }
        return { status: 200, raw: t.buf, contentType: 'image/jpeg', headers: { 'X-Thumb-Rev': String(t.rev), 'Cache-Control': 'private, max-age=300' } };
      }

      if (b === 'action' && method === 'POST') {
        if (!C.rateOk(me.rate.actions, now, C.RATE.actionsPerMinute)) return err(429, 'Slow down a little, then try again.');
        // A room's own controls (cohost-rules ROOM_ACTIONS) are judged by what the Mac says it can do now. Outside a room they do not exist.
        let v = null;
        if (body && C.isRoomAction(body.type)) {
          if (shared) await syncState(room, false);
          const st = room.state && room.state.state;
          if (st && st.room === true) {
            v = C.validateRoomAction(body, st, { role: roleNow(me), owner: me.owner === true });
            if (!v.ok) return v.error === C.NEEDS_OPERATOR ? noOperator(me) : err(v.status, v.error);
            v.from = { id: me.id, name: me.name, ...(me.owner ? { owner: true } : {}) };
          }
        }
        if (!v) {
          v = C.validateAction(body);
          if (!v.ok) return err(400, v.error);
          if (!C.actionAllowed(roleNow(me), v.action.type)) return noOperator(me);
          if (C.ROOM_SWITCHES.includes(v.action.type) && await noSwitches(room, me)) return noOperator(me);
        }
        const from = v.from || { id: me.id, name: me.name };
        if (v.from) await notePress(room, me, v.action, now);
        // Stop names the take it was asked about. Refused only while a later-numbered one records, else it goes to the Mac.
        if (v.action.type === 'stopRecording' && v.action.take && LV.takeState(ledger.recEvents(room.key)).takeNo > v.action.take) return err(409, 'That recording has already stopped.');
        if (room.owners.has(v.action.id) || (shared && await lcache.get('ao:' + sk(room) + ':' + v.action.id))) {
          if (body.again === true) await repeatAction(room, me, { ...v.action, from, at: now }, now);
          return out(200, { ok: true, duplicate: true });
        }
        room.owners.set(v.action.id, me.id);
        while (room.owners.size > 400) room.owners.delete(room.owners.keys().next().value);
        if (shared) await lcache.put('ao:' + sk(room) + ':' + v.action.id, me.id, { ttlHours: 1 });
        const it = hostPush(room, 'action', { ...v.action, from, at: now }, now);
        if (it.stored) await it.stored;
        // The join card is on or off by whoever pressed last; say who (the Mac's next snapshot confirms it).
        if (v.action.type === 'setJoinCard' && room.joinCard.value !== v.action.on) setSlot(room, 'joinCard', v.action.on, me, now, v.action.on ? 'joinCard.on' : 'joinCard.off');
        return out(200, { ok: true, seq: it.seq });
      }

      if (b === 'question' && parts.length === 2 && method === 'POST') return questionCall(room, me, body, store, now, cache, notify);

      if (b === 'upload' && c === undefined && method === 'POST') {
        if (!C.rateOk(me.rate.uploads, now, C.RATE.uploadsPerHour, 3600 * 1000)) return err(429, 'Too many uploads. Try again later.');
        if (!C.can(roleNow(me), 'slides')) return noOperator(me);
        const v = C.validateUploadStart(body);
        if (!v.ok) return err(v.status, v.error);
        await dropUploads(room, me.id);
        const id = hex(12);
        const meta = { cohostId: me.id, name: v.name, size: v.size, mime: v.type, ready: false, at: now, readyAt: 0 };
        await lcache.put('ru:' + sk(room) + ':' + id, meta, { ttlHours: 1 });
        await lcache.put('rc:' + sk(room) + ':' + me.id, id, { ttlHours: 1 });
        room.uploads.set(id, { id, cohostId: me.id, ready: false, at: now, readyAt: 0 });   // this instance's index, for its sweep
        return out(200, { uploadId: id, chunkBytes: C.CHUNK_BYTES, chunks: v.chunks });
      }
      if (b === 'upload' && c && method === 'POST' && rest.length === 2) {
        const dir = sk(room), mk = 'ru:' + dir + ':' + c;
        const u = await lcache.get(mk);
        // LS4: the same finish asked again for an answer that never came (the Mac may already have fetched and dropped the file).
        if (rest[1] === 'finish' && body && body.again === true && (!u || u.ready)) {
          const actionId = 'up-' + c;
          const owner = room.owners.get(actionId) || (shared ? await lcache.get('ao:' + dir + ':' + actionId) : null);
          if (owner === me.id) {
            await repeatAction(room, me, { id: actionId, rev: 0, type: 'addSlide', uploadId: c, name: u ? u.name : '', size: u ? u.size : 0, mime: u ? u.mime : '', from: { id: me.id, name: me.name }, at: now }, now);
            return out(200, { ok: true, actionId });
          }
        }
        if (!u || u.cohostId !== me.id) return err(404, 'not found');
        if (rest[1] === 'chunk') {
          if (u.ready) return err(409, 'already finished');
          if (!C.rateOk(me.rate.chunks, now, C.RATE.chunksPerMinute)) return err(429, 'Slow down a little, then try again.');
          const n = /^\d+$/.test(String(query.n)) ? parseInt(query.n, 10) : -1;
          const count = Math.ceil(u.size / C.CHUNK_BYTES);
          if (n < 0 || n >= count) return err(400, 'bad chunk number');
          if (!raw) return err(413, 'chunk too large');
          if (raw.length !== C.chunkLength(u.size, n)) return err(400, 'bad chunk length');
          try { await bytes.put(LK.chunk(dir, c, n), raw); } catch (e) { console.error('chunk not stored', e && e.message ? e.message : String(e)); return err(503, 'Try again in a moment.'); }
          return out(200, { received: n + 1 });
        }
        if (rest[1] === 'finish') {
          const count = Math.ceil(u.size / C.CHUNK_BYTES);
          if (u.ready) return out(200, { ok: true, actionId: 'up-' + c });
          // Every chunk is there (a HEAD each, a few at a time), and the first one says what the file is: no file is ever put together here.
          for (let i = 0; i < count; i += 10) {
            const heads = await Promise.all(Array.from({ length: Math.min(10, count - i) }, (_, j) => bytes.head(LK.chunk(dir, c, i + j)).catch(() => false)));
            const gap = heads.indexOf(false);
            if (gap >= 0) return err(409, 'missing chunk ' + (i + gap));
          }
          const first = await bytes.get(LK.chunk(dir, c, 0));
          const real = C.sniff(first);
          if (!real || !C.sameFamily(u.mime, real)) { removeUpload(room, c); return err(415, 'That file is not what it says it is. Use an image or a PDF.'); }
          const done = { ...u, mime: real, ready: true, readyAt: now };
          await lcache.put(mk, done, { ttlHours: 1 });
          room.uploads.set(c, { id: c, cohostId: me.id, ready: true, at: u.at, readyAt: now });
          const actionId = 'up-' + c;
          room.owners.set(actionId, me.id);
          if (shared) await lcache.put('ao:' + sk(room) + ':' + actionId, me.id, { ttlHours: 1 });
          const upIt = hostPush(room, 'action', { id: actionId, rev: 0, type: 'addSlide', uploadId: c, name: u.name, size: u.size, mime: real, from: { id: me.id, name: me.name }, at: now }, now);
          if (upIt.stored) await upIt.stored;
          return out(200, { ok: true, actionId });
        }
      }
    }
    return err(404, 'not found');
  }

  // Server-Sent Events. Host: 2 per room (newer drops oldest). Co-host: 2 each, 50 per IP, 600 in all. false = refused.
  function subscribe(res, stream, { ip = 'unknown', now = Date.now() } = {}) {
    const room = stream.room;
    // A browser's EventSource never sees an SSE comment, so a crew page could not tell a live stream from a dead one (2026-12-18:
    // a co-host could not show a question until they reloaded). Crew streams get a named `ping` the page watches; the Mac keeps
    // the comment (its idle timeout counts bytes, and an unknown event would only be ignored).
    const beatText = stream.kind === 'host' ? ': keep-alive\n\n' : null;
    const beat = setIv(() => { try { res.write(beatText || C.frame('ping', { t: clock() })); } catch (_) { /* gone */ } }, sseHeartbeatMs);
    if (beat.unref) beat.unref();
    if (stream.kind === 'host') {
      const same = [...room.hostStreams];
      while (same.length >= C.MAX_HOST_STREAMS) { const o = same.shift(); o.drop(); try { o.res.end(); } catch (_) { /* gone */ } }
      const entry = { res, drop: null };
      entry.drop = () => { clearInterval(beat); room.hostStreams.delete(entry); };
      room.hostStreams.add(entry);
      // The Mac's stream is here: this key is polled at the host tier (fanout.watch), until the stream closes.
      const release = fanout.watch && room.key ? fanout.watch(room.key, 'host') : null;
      if (release) { const was = entry.drop; entry.drop = () => { release(); was(); }; }
      res.on('close', entry.drop);
      macCheck(room, now);
      if (shared) {
        entry.cursor = stream.after || 0;
        for (const it of stream.backlog || []) { if (it.seq > entry.cursor) { res.write(hostFrame(it)); entry.cursor = it.seq; } }
        drainMail(room).catch(() => {}); mailTimer(room);
      } else for (const it of S.signalsAfter(room.box, 'host', stream.after, now)) res.write(hostFrame(it));
      if (stream.recordsAfter !== null && stream.recordsAfter !== undefined) for (const rec of recordsFor(room, 'host', true, stream.recordsAfter, false)) res.write(C.frame('record', { record: rec }, rec.seq));
      return true;
    }
    if (streamTotal >= C.MAX_STREAMS_TOTAL || (perIp.get(ip) || 0) >= C.MAX_STREAMS_PER_IP) { clearInterval(beat); return false; }
    const mine = [...room.streams].filter((e) => e.cohost.id === stream.cohost.id);
    while (mine.length >= C.MAX_STREAMS_PER_COHOST) { const o = mine.shift(); o.drop(); try { o.res.end(); } catch (_) { /* gone */ } }
    const entry = { res, cohost: stream.cohost, ip, drop: null, after: stream.after || 0, sent: new Set() };
    entry.drop = () => {
      clearInterval(beat);
      if (!room.streams.delete(entry)) return;
      streamTotal--; const n = (perIp.get(ip) || 1) - 1; if (n > 0) perIp.set(ip, n); else perIp.delete(ip);
      if (rooms.get(room.code) !== room) return;
      announce(room, Date.now());
      const k = room.cohosts.get(entry.cohost.id);
      if (k && roomSeat(room, k) && ![...room.streams].some((e) => e.cohost.id === k.id)) {
        k.droppedAt = clock();   // shut, or only reloading: freed if they stay away (freeAway)
        hostPush(room, 'watching', watched(room), Date.now());
      }
    };
    stream.cohost.droppedAt = 0; seen(room, stream.cohost);
    room.streams.add(entry); streamTotal++; perIp.set(ip, (perIp.get(ip) || 0) + 1);
    // A crew stream on this instance: its room's `crew` hints are read at the crew tier while it is open (a removal on another instance ends it).
    const releaseCrew = fanout.watch && room.key ? fanout.watch(room.key, 'crew') : null;
    if (releaseCrew) { const was = entry.drop; entry.drop = () => { releaseCrew(); was(); }; }
    res.on('close', entry.drop);
    // What this side has not seen yet: the latest state and preview, the list, and the acks after Last-Event-ID.
    const known = roomStateOf(room, now);
    if (known) res.write(C.frame('room', known));
    if (room.state) res.write(C.frame('state', stateFor(room.state, roleNow(stream.cohost) === 'moderator')));
    if (roleNow(stream.cohost) !== 'moderator') for (const pic of PICS) { const had = room[HELD[pic][0]]; if (had) res.write(C.frame('preview', { n: had.n, pic })); }
    if (shared) { mailTimer(room); for (const it of stream.acksBack || []) { entry.sent.add(it.seq); res.write(ackFrame(it)); } }
    else for (const x of room.acks) if (x.to === stream.cohost.id && x.seq > stream.after) res.write(C.frame('ack', { seq: x.seq, id: x.id, ok: x.ok, error: x.error, message: x.message }, x.seq));
    macCheck(room, now);
    res.write(macFrame(room, now));
    if (stream.reactionSet) res.write(C.frame('reactionSet', stream.reactionSet));
    res.write(C.frame('slot', slotPayload(room)));
    { const st = ledger.states(room.key); for (const k of Object.keys(st)) res.write(C.frame('live', L.stateFrame(k, st[k].value, st[k].at))); }
    for (const p of C.presenceAll(room.presence, now)) res.write(C.frame('presence', p));
    if (stream.recordsAfter !== null && stream.recordsAfter !== undefined) for (const rec of recordsFor(room, stream.cohost.id, false, stream.recordsAfter, false)) res.write(C.frame('record', { record: rec }, rec.seq));
    announce(room, now);
    // A Moderator arriving changes no count, and the Mac reads the list again only on this, as for their leaving.
    if (roomSeat(room, stream.cohost) && !mine.length) hostPush(room, 'watching', watched(room), now);
    return true;
  }

  // L11: the session's owner opens the operator console from the web. library.js has already matched the signed-in user to the LibSession row of this
  // session (key = the row's session_key); here the room is found by that key and the owner is let in with no code and no knock, as an operator that the
  // 2-operator cap does not count (cohost-rules seatFree). One seat per person: every tab and browser of the owner is the same crew member (one id, one
  // token per browser). The Mac may switch it off ("Allow owner remote control"); remove on the Mac kicks the console out, and the web can open it again.
  // -> {ok:true, code, id, cohostToken, role} | {ok:false, status, error}
  // Rooms (review n2-V13). A Remove pressed on the web by a moderator or operator ends that person's seat and keeps them out of this
  // session until the owner lets them in; only the owner's Remove revokes an email invite. The Mac removes either way, so the press is
  // remembered here for the Mac's /remove that follows it.
  const HELPER_REMOVE_MS = 2 * 60000;
  const helperMark = (room, crewId) => 'hx:' + sk(room) + ':' + crewId;
  const barKey = (key, user) => 'hv:' + key + ':' + crypto.createHash('sha1').update(String((user && (user.email || user.id || user.userId)) || '').toLowerCase()).digest('hex');
  const unbar = (key, user) => lcache.del(barKey(key, user));
  async function notePress(room, me, action, now) {
    const crewId = action.type === 'removePerson' && /^crew:/.test(action.personId) ? action.personId.slice(5) : '';
    if (!crewId) return;
    if (me.owner) return lcache.del(helperMark(room, crewId));
    await lcache.put(helperMark(room, crewId), { at: now }, { ttlHours: 1 });
    await lcache.put('hy:' + sk(room) + ':' + action.id, { crewId }, { ttlHours: 1 });
  }
  // The Mac could not do it: the person is still in, and the next Remove is judged afresh.
  async function pressFailed(room, actionId) {
    const p = await lcache.get('hy:' + sk(room) + ':' + actionId);
    if (p) await lcache.del(helperMark(room, p.crewId));
  }
  // The rooms web app lists no card for a session whose owner control is off (rooms-web.js).
  async function ownerMayControl(key) {
    const m = await rs.sure('rm:' + key).catch(() => null);
    const room = roomByKey.get(key);
    return m ? m.ownerControl !== false : !room || room.ownerControl !== false;
  }
  async function setOwnerControl(room, allow, now) {
    room.ownerControl = allow;
    putMeta(room, now);
    if (!allow) {
      for (const k of [...room.cohosts.values()]) if (k.owner) { endCohostStreams(room, k.id, 'removed'); dropUploads(room, k.id); room.cohosts.delete(k.id); await cs.remove(sk(room), k.id); }
      crewHint(room);
      announce(room, now);
    }
  }

  async function ownerJoin({ key, user, now = clock() }) {
    const room = roomByKey.get(key);
    if (!room || room.expiresAt <= now) return { ok: false, status: 409, error: 'This session is not open on the web yet. Check that Greenroom is running it.' };
    if (!user || !user.userId) return { ok: false, status: 401, error: 'Sign in first.' };
    if (room.ownerControl === false) return { ok: false, status: 403, error: 'The Mac turned off control from the web for this session.' };
    const token = hex(32);
    await syncCrew(room);   // a re-seat after a restart, or on another instance, finds the owner's seat in the shared roster
    let k = [...room.cohosts.values()].find((c) => c.owner && c.state === 'allowed' && c.user && String(c.user.id) === String(user.userId));
    if (k) {
      k.moreHashes = [...(k.moreHashes || []), hashKey(token)].slice(-20);
      await cs.addToken(sk(room), k.id, hashKey(token));
    } else {
      const name = C.cleanName(user.name) || C.cleanName(user.email) || 'Owner';
      k = { id: hex(8), name, kind: 'desktop', label: C.label(name, 'desktop'), tokenHash: hashKey(token), state: 'allowed', at: now, joinedAt: now, rate: newCohostRate(), role: 'operator', owner: true, user: { id: user.userId, email: user.email, name: user.name } };
      room.cohosts.set(k.id, k);
      await persist(room, k);
      hostPush(room, 'joined', { id: k.id, name: k.name, kind: k.kind, label: k.label, role: 'operator', owner: true, ...userPart(k, true) }, now);
      announce(room, now);
    }
    crewHint(room);
    await crewJoined(room, k);
    if (changes) changes.forKey(key, 'sessions');   // crew counts changed
    return { ok: true, code: room.code, id: k.id, cohostToken: token, role: 'operator', owner: true };
  }

  // Crew invites (docs/specs/crew-invites.md I20 to I22): plans.js has matched the signed-in account to an invite on a live plan bound to this room (key = the
  // session key). The person is let in with the invite's role, no code and no knock, as a crew member whose session is already bound to their account (so an
  // operator needs no second sign-in). The 2-operator cap holds: an operator invite that finds both seats taken joins as a moderator (`notice`); a full room says so.
  // The same account again is the same crew member (one seat, one more token). -> {ok:true, code, id, cohostToken, role, signedIn, needsSignIn, notice?, requested?} | {ok:false, status, error}
  // `door` ({u, room}): the seat is the host's yes to a helper code, good while that room is. Without it: an invite. An invite joined onto a door seat
  // makes it an invite's seat, and `keeps` is what that invite gives the saved session, whatever the host chose at the door.
  // `user.guest`: somebody who came with the helper code and no account. Their seat has no `user` and carries `guest`, the id the door knows them
  // by. Only ever a door seat; its role is the host's pick.
  async function joinInvited({ key, user, role, door = null, now = clock() }) {
    const room = roomByKey.get(key);
    if (!room || room.expiresAt <= now) return { ok: false, status: 409, error: 'This session is not open on the web yet. Check that Greenroom is running it.' };
    if (!user || !user.userId) return { ok: false, status: 401, error: 'Sign in first.' };
    if (!C.isRole(role) || (user.guest && !door)) return { ok: false, status: 400, error: 'bad role' };
    const token = hex(32);
    if (await lcache.get(barKey(key, user))) return { ok: false, status: 403, error: 'The host removed you from this room. Ask them to let you back in.' };
    await syncCrew(room);
    let k = [...room.cohosts.values()].find((c) => c.state === 'allowed' && (user.guest ? c.guest === user.userId : c.user && String(c.user.id) === String(user.userId)));
    if (k) {
      k.moreHashes = [...(k.moreHashes || []), hashKey(token)].slice(-20);
      await cs.addToken(sk(room), k.id, hashKey(token));
      let notice = '';
      // An invite's seat and a yes at the door: the role the host picked there holds for this visit. The invite, and what it gives
      // the saved session (`keeps`), stay. Once for each yes (`said`), so a later change of role by the host is not undone by a reload.
      if (door && !k.door && k.said !== door.ask) {
        const was = k.role || C.DEFAULT_ROLE;
        let given = role;
        if (given === 'operator' && was !== 'operator' && C.seatFree(allowed(room).filter((c) => c !== k), 'operator')) { given = was; notice = C.SEATS_FULL_NOTICE; }
        if (k.keeps === undefined) k.keeps = was;
        k.role = given; k.said = door.ask;
        const w = await cs.update(sk(room), k.id, (m) => ({ ...m, role: given, keeps: k.keeps, said: k.said }));
        if (w) { k.rev = w.rev; k.vAt = clock(); }
        if (given !== was) {
          if (given === 'operator' && await seatCheck(room, k)) { k.role = was; notice = C.SEATS_FULL_NOTICE; }
          hostPush(room, 'role', { id: k.id, role: k.role, ...userPart(k, true) }, now);
          announce(room, now);
        }
      }
      if (k.door) {
        const free = k.role === 'operator' || !C.seatFree(allowed(room).filter((c) => c !== k), 'operator');
        if (door) k.door = door;
        else { k.keeps = role === 'operator' && free ? 'operator' : 'moderator'; delete k.door; }
        const w = await cs.update(sk(room), k.id, (m) => { const n = { ...m, ...(door ? { door } : { keeps: k.keeps }) }; if (!door) delete n.door; return n; });
        if (w) { k.rev = w.rev; k.vAt = clock(); }
      }
      crewHint(room);
      await crewJoined(room, k);
      return { ok: true, code: room.code, id: k.id, cohostToken: token, role: k.role || C.DEFAULT_ROLE, ...(user.guest ? userPart(k, false) : { signedIn: true, needsSignIn: false }), ...(notice ? { notice } : {}), ...(k.keeps ? { keeps: k.keeps } : {}) };
    }
    let given = role, notice = '';
    if (role === 'operator' && C.seatFree(allowed(room), 'operator')) { given = 'moderator'; notice = C.SEATS_FULL_NOTICE; }
    const full = C.seatFree(allowed(room), given);
    if (full) return { ok: false, status: 409, error: full };
    const name = C.cleanName(user.name) || C.cleanName(user.email) || 'Crew';
    k = { id: hex(8), name, kind: 'desktop', label: C.label(name, 'desktop'), tokenHash: hashKey(token), state: 'allowed', at: now, joinedAt: now, rate: newCohostRate(), role: given, ...(user.guest ? { guest: user.userId } : { user: { id: user.userId, email: user.email, name: user.name } }), ...(door ? { door } : {}) };
    room.cohosts.set(k.id, k);
    await persist(room, k);
    // Two operator joins at once on two instances: each reads the roster back, and the later joiner demotes itself.
    if (given === 'operator' && await seatCheck(room, k)) { given = 'moderator'; notice = C.SEATS_FULL_NOTICE; }
    hostPush(room, 'joined', { id: k.id, name: k.name, kind: k.kind, label: k.label, role: given, ...(door ? { door: true } : {}), ...userPart(k, true) }, now);
    announce(room, now);
    crewHint(room);
    k.role = given;
    await crewJoined(room, k);
    if (changes) changes.forKey(key, 'sessions');   // crew counts changed
    return { ok: true, code: room.code, id: k.id, cohostToken: token, role: given, signedIn: !user.guest, needsSignIn: false, ...(notice ? { notice, requested: role } : {}) };
  }
  // The room's code for a normal knock, when this session key is open here ('' when not).
  // LT24: 'live' | 'lost' | '' (no room of this key in memory): what a library row's Live is judged by.
  // Sync (the lifecycle and every list read it): this instance's room, else what primeLive last read from the shared meta and rh (at most a minute old).
  const sharedLive = new Map();   // key -> {at, state, code}
  const SHARED_FRESH_MS = 5000, SHARED_MAX_MS = 60000;
  function liveOf(key) {
    const room = roomByKey.get(key);
    if (room) return room.expiresAt <= clock() ? '' : (room.hostLost ? 'lost' : 'live');
    const s = sharedLive.get(key);
    if (!s || clock() - s.at > SHARED_MAX_MS) { if (L.isKey(key)) primeLive([key]).catch(() => {}); return ''; }
    if (clock() - s.at > SHARED_FRESH_MS) primeLive([key]).catch(() => {});
    return s.state;
  }
  // Reads rm and rh of session keys that have no room here: library lists, plans and sweepGone call it first, so "no room in this process" never means gone.
  async function primeLive(keys) {
    const now = clock();
    await Promise.all([...new Set(keys)].filter((k) => k && L.isKey(k) && !roomByKey.has(k)).map(async (k) => {
      let m;
      // LS9: a cache that could not be asked is not a room that is gone (sweepGone would end the row): what was known stays, else "lost".
      try { m = await rs.sure('rm:' + k); } catch (_) { const had = sharedLive.get(k); sharedLive.set(k, had && had.state ? { ...had, at: now } : { at: now, state: 'lost', code: '' }); return; }
      if (!m || !(Number(m.expiresAt) > now)) { sharedLive.set(k, { at: now, state: '', code: '' }); return; }
      const rh = await rs.host(k);
      const lost = rh ? LV.hostPhase(rh.seenAt, now) !== 'live' : false;
      sharedLive.set(k, { at: now, state: lost ? 'lost' : 'live', code: m.code });
    }));
    if (sharedLive.size > 2000) sharedLive.delete(sharedLive.keys().next().value);
  }
  async function liveOfShared(key) { await primeLive([key]); return liveOf(key); }
  // I46: plans.js says an invite was made, sent again, withdrawn or joined: every crew stream and the Mac's host stream (any instance) read the list again.
  function invitesChanged(key) { if (key) fanout.publish(key, { type: 'invites', at: clock() }); }
  // A Greenroom Rooms room? The Mac's own snapshot says so: this instance's copy, else the shared one. Nothing is stored for it.
  async function saysRoom(key) {
    if (!key) return false;
    const here = roomByKey.get(key);
    if (here && here.state) return here.state.state.room === true;
    const v = await lcache.get('rs:' + key);
    return !!(v && v.state && v.state.room === true);
  }
  function codeOfKey(key) {
    const room = roomByKey.get(key);
    if (room) return room.expiresAt > clock() ? room.code : '';
    const s = sharedLive.get(key);
    return s && clock() - s.at <= SHARED_MAX_MS ? s.code : '';
  }
  async function codeOfKeyShared(key) { await primeLive([key]); return codeOfKey(key); }

  // The crew of a room, live or just ended: [{id, name, role, userId?, email?}] (only signed-in people carry an email).
  function crewOf(...codes) {
    for (const code of codes) {
      const c = R.normalizeCode(code);
      if (!c) continue;
      const r = rooms.get(c);
      if (r) return crewList(r);
      const e = ended.get(c);
      if (e) return e.crew;
    }
    return [];
  }

  // The same, reading the shared ended answer (re:<code>) when this instance did not end the room.
  async function crewOfShared(...codes) {
    for (const code of codes) { const r = rooms.get(R.normalizeCode(code)); if (r && !r.noShare) { await syncCrew(r).catch(() => {}); break; } }
    const here = crewOf(...codes);
    if (here.length) return here;
    for (const code of codes) {
      const c = R.normalizeCode(code);
      if (!c || rooms.get(c)) continue;
      const e = await rs.ended(c);
      if (e && Array.isArray(e.crew)) return e.crew;
    }
    return here;
  }

  const timer = setIv(() => sweep(Date.now()), 15000);
  if (timer.unref) timer.unref();
  // The room clock's step (every 2 s): who is online, who is lost, who is gone for good. The scenario harness calls it by hand after moving its fake clock.
  async function tick(t = clock()) { await Promise.all([...new Set(rooms.values())].map((r) => roomClock(r, t).catch(() => {}))); }
  const macTimer = setIv(() => { tick().catch(() => {}); }, 2000);
  if (macTimer.unref) macTimer.unref();
  // What the audience may see of a session's live values: {key: {value, at}} (no crew names); {} when the room is not here.
  function liveFor(audienceCode) {
    const r = roomOfAudience(audienceCode);
    if (!r) return {};
    const out = {};
    for (const [k, x] of Object.entries(ledger.states(r.key))) { const v = L.publicState(k, x.value); if (v) out[k] = { value: v, at: x.at }; }
    return out;
  }
  // After a reconnect of the relay: read every room's ledger again from the Data Store (nothing is assumed about what was missed).
  async function refreshAll() { for (const r of [...rooms.values()]) { try { await ledger.refresh(r.key, r.store, { force: true }); } catch (_) { /* the next call tries again */ } } }
  // The audience's view of a code's room state (no names), for the public answers and the change payload.
  const roomPublicFor = (code) => LV.publicRoom(roomStateFor(code));
  // A call with the host key that reached the stage side (stage.js): the Mac is there.
  function hostCall(code, now) {
    const c = R.normalizeCode(code);
    const r = rooms.get(c);
    if (r) touchHost(r, now);
    else if (c) rs.byCode(c).then((f) => (f ? rs.seen(f.sk, now) : null)).catch(() => {});   // a call that reached the stage side of another instance still counts
  }
  function hostUpdate(code, blocked) { const room = rooms.get(R.normalizeCode(code)); const st = room && roomStateOf(room); if (room && (st || blocked)) send(room, 'room', { ...(st || {}), hostUpdateRequired: blocked }); }
  return { handle, subscribe, sweep, tick, closeRoom, hostCall, hostUpdate, roomPublicFor, roomStateFor, warm, questionGate, gateFor, rotate, crewOf, crewOfShared, ensureKey, primeLive, liveOfShared, codeOfKeyShared, roomStore: rs, crewStore: cs, ownerJoin, joinInvited, dropDoorSeat, seatGone, unbar, ownerMayControl, ownerControlOff: async (key, store, now = clock()) => { await ensureKey(key, store); const room = roomByKey.get(key); if (room) await setOwnerControl(room, false, now); }, codeOfKey, invitesChanged, liveOf, saysRoom, liveFor, refreshAll, recordQuestionEvent, appendSectionEvent, ledger, takeFor, reactionsEvent, reactionsNudge, reactionsTapped, tapsFrom, hasKey: (key) => roomByKey.has(key), stats: () => ({ rooms: rooms.size, streams: streamTotal }) };
}

module.exports = { makeCohost, limitsFor };
