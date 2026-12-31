'use strict';
// Stage presenter path (docs/specs/stage-webrtc.md): the introduction desk between the presenter's browser
// and the Mac. Everything here is in memory (signals are short-lived; a restart means both sides rejoin).
//
//   POST /api/stage/session            X-Host-Key, {code, resume?}   -> {presenterCode, existed}   (the presenter code IS the questions code, S12.10; again = reset, with resume:true again = keep the room as it is)
//   POST /api/stage/join               {presenterCode, name?, browser?, canPresent?, kind?}  -> {knockId, presenterToken}  (token pending until the host allows)
//                                      {presenterCode, presenterToken, kind?} -> {presenterToken}  (rejoin with an allowed token)
//                                      The presenter page never says which slot it is: the server finds the slot that owns its token.
//                                      kind 'hop' is the hop device (docs/specs/stage-hop.md): its own token slot, ONE per room (a newer one replaces it),
//                                      its signals reach the host marked from:'hop', and the host's reach it as to:'hop'.
//   GET  /api/stage/<pc>/knock?t=<token>                             -> {state: pending|allowed|declined|expired, mode: 'share'|'room'|null}
//   GET  /api/stage/<pc>/state                                         -> the room state {host, ended, endedBy?, recording, takeNo, takes, pausedTotalMs, startedAt, pausedAt, now} (live-truth.md; 404 for a code never known; ended:true for a day after the end)
//   (presenter and hop streams also carry SSE event `room` with that object, on connect and on every change, and a named `ping` every 5 s)
//   GET  /api/stage/<pc>/mode                                          -> {mode: 'share'|'room'|null, room?: true (a Rooms room)}   (no token: the present page asks before its first click)
//   POST /api/stage/<pc>/mode          X-Host-Key {mode:'share'|'room', laptop?: bool} -> {ok}   (laptop, day 31: the audience screen would
//                                      go on the next presenter's laptop; a room's GET mode and GET knock say it back)  (S29: the Mac's Room screen mode; the knock answer carries it so the page knows
//                                      which flow to guide before it shows any step. Also taken by session {mode} and admit {mode}. Unknown/missing = null)
//   POST /api/stage/<pc>/admit         X-Host-Key {id, allow, slot?:1..4, mode?} -> {ok}   (a presenter knock is let into slot `slot`, default 1; whoever held that slot hears `bye` `replaced`, the other slots are left alone; a bad slot is 400)
//   POST /api/stage/<pc>/kick          X-Host-Key {role?:'hop'|'presenter'|'presenter2'..'presenter4', reason?:'removed'|'ended'|'room-screen'} -> {ok, removed}
//                                      (that one device hears `bye` with the reason, default 'removed'; its token is dead, a reload must knock again; no role = 'presenter', slot 1; other slots are untouched)
//   Up to 4 presenters at once. Slot 1 has role `presenter`, slots 2..4 `presenter2`..`presenter4`: mail for a slot is addressed `to` that role,
//   and a slot's signals to the host are marked from:'presenter2' etc. (slot 1's carry no `from`, as before). The hop device is its own single slot.
//   POST /api/stage/<pc>/signal        {to,type,data}  X-Host-Key | X-Presenter-Token (browsers: ?t=)   -> {seq}
//   GET  /api/stage/<pc>/stream?role=host|presenter|hop[&t=<token>][&after=<seq>]   SSE, event "signal"
//   GET  /api/stage/<pc>/signals?role=...&after=<seq>                            polling fallback
//   (an invited presenter is let in by plans.js through admitInvited() below: no knock; the token it returns works with join, knock and the streams like an allowed knock's)
//   POST /api/stage/<pc>/handoff?t=<presenter token> {revoke?} -> {ticket}   (day 27: this presenter's place, for another browser; one at a time, once, 10 min)
//                                      POST /join {presenterCode, handoff} takes the place over: a new token, the old one hears bye `moved`; 410 {error:'handoff_gone'} when it no longer works.
//   POST /api/stage/link               410 {error:'gone'}: presenting links were removed (2026-12-16)
//
// handle() returns { status, body } or { stream: {...} } (app.js hands that to subscribe()).

const crypto = require('node:crypto');
const R = require('./rules');
const S = require('./stage-rules');
const { hashKey, sameHash } = require('./core');
const { findTeamSession } = require('./team');
const { sessionKey } = require('./ledger-rules');
const { makeMemoryCache } = require('./live-cache');
const { makeMailStore } = require('./mail-store');
const LV = require('./live-rules');
const { makeStageHost } = require('./stage-host');

const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });

// roomState(code) -> the live-truth room state of that room (cohost.js owns it); onHostCall(code, now) hears a call with the host key (the Mac is there).
// Phase 6 (resilient-cloud-design.md): with a poll fan-out (more than one AppSail instance) the room is shared through the Catalyst Cache; with the local fan-out
// (one instance) nothing below `shared` changes: the room, its mailbox and its numbers stay in this process exactly as before.
//
//   sm:<sk>  the room {rev, epoch, since, sessionCode, presenterCode, codes[], hostHash, expiresAt, key, slots{role: token hash}, hopHash, roomMode, slotUser, knocks{id: knock},
//            floors{role: seq}, drops{role: reason}, closed?}   12 h. Every change is a read-modify-write: rev + 1, putIfNewer, then (for a knock) a read back after a settle.
//   sc:<code> -> <sk> (the team code and every rotated one)   24 h        sr:<sk> {at, state} the room state the Mac's side last pushed (presenter `room` frames)   24 h
//   sl:/sj:/si:<sk>  the signals (mail-store.js, chan 'stage'): to = a role (host, presenter..presenter4, hop), from = the sender's role, in seq order.
//
// Streams stay in the instance that holds them. What reaches them: a hint (part `stage`, fanout.js) says "read again"; each instance also reads on a 1 s timer while it has streams.
// Dropping a presenter or the hop device is a change of `slots`/`hopHash` (with the reason in `drops`): the instance that holds that stream sees its token is no longer the slot's and says `bye`.
// A new presenter does not delete old signals: `floors[role]` (a seq) hides what was queued before it. A reset or a close is a new `epoch` or `closed`.
function makeStage({ randomBytes = crypto.randomBytes, setInterval: setIv = setInterval, sseHeartbeatMs = 5000, startSeq = Date.now(), roomState = () => undefined, onHostCall = null, onRemoved = null, onHostGone = null, onHostPhase = null,
  fanout = null, liveCache = null, clock = Date.now, instanceId = 'i', mailSettleMs = 300, knockSettleMs = 150 } = {}) {
  const shared = !!(fanout && fanout.kind === 'poll');
  const lcache = liveCache || makeMemoryCache({ clock });
  const ms = shared ? makeMailStore({ chan: 'stage', cache: lcache, clock, instanceId, settleMs: mailSettleMs }) : null;
  const hosts = makeStageHost({ cache: lcache, clock, instanceId });
  const stores = new Set();   // shared: the writes a request made, so its answer is said only once they are stored
  const sleep = (t) => new Promise((r) => setTimeout(r, t));
  const endedStates = new Map();   // code -> {at, state}: a room that ended, so GET /state still says so for a day
  const sessions = new Map();     // the one code (questions code = presenter code) -> state
  const byToken = new Map();      // sha256(presenterToken) -> state
  // S12: one code per Mac, so a stage room can be made again under the same code. Its signal numbers carry on from
  // the last room's, so a host that remembers "after = 57" never misses the new room's first signals.
  // After a restart the map is empty: every room then starts at the process start time (like the view cache's version), so a
  // browser or a Mac that remembers "after = 57" from before never sees a number repeat or a new signal hidden below it.
  const lastSeqByCode = new Map();
  const seqFor = (code) => Math.max(lastSeqByCode.get(code) || 0, startSeq);
  function rememberSeq(code, seq) {
    lastSeqByCode.delete(code); lastSeqByCode.set(code, seq);
    while (lastSeqByCode.size > S.MAX_SESSIONS * 2) lastSeqByCode.delete(lastSeqByCode.keys().next().value);
  }
  let streamTotal = 0;
  const perIp = new Map();

  // state: { sessionCode, presenterCode, expiresAt, hostHash, slots:{presenter, presenter2.. -> token hash|null}, hopHash, box, streams:Set<entry>,
  //          knocks: Map<id, {id, label, browser, canPresent, kind, role (the slot it was let into), tokenHash, at, state}> }   (state: pending | allowed | declined | expired)

  function frame(item) { return S.sseFrame(item); }
  // Server-made bye: data.reason says why (the Mac's own bye has no reason): replaced (another presenter joined) rotated (new code) or removed (the host kicked it).
  function byeItem(state, now, reason, role = 'presenter') { return { seq: state.box.seq + 1, to: role, type: 'bye', data: { reason }, at: now }; }

  function endStreams(state, role, { say = null } = {}) {
    for (const e of [...state.streams]) {
      if (e.role !== role) continue;
      if (say) { try { e.res.write(say); } catch (_) { /* gone */ } }
      e.drop(); try { e.res.end(); } catch (_) { /* gone */ }
    }
  }
  function dropPresenter(state, now, { tellPresenter = true, reason = 'replaced', role = 'presenter' } = {}) {
    if (tellPresenter) endStreams(state, role, { say: frame(byeItem(state, now, reason, role)) });
    if (state.slots[role]) byToken.delete(state.slots[role]);
    state.slots[role] = null;
    if (state.slotUser) delete state.slotUser[role];
    if (state.handoffs) delete state.handoffs[role];
    if (shared) (state.drops || (state.drops = {}))[role] = reason;
  }
  // The hop device (one per room): same shape as the presenter's slot, its own token.
  function dropHop(state, now, { tell = true, reason = 'replaced' } = {}) {
    if (tell) endStreams(state, 'hop', { say: frame(byeItem(state, now, reason, 'hop')) });
    state.hopHash = null;
    if (shared) (state.drops || (state.drops = {})).hop = reason;
  }
  function destroy(state, now, tell = true, reason = 'rotated') {
    rememberSeq(state.sessionCode, state.box.seq);
    for (const role of S.PRESENTER_ROLES) dropPresenter(state, now, { tellPresenter: tell, reason, role });
    dropHop(state, now, { tell, reason });
    endStreams(state, 'host');
    for (const c of state.codes) sessions.delete(c);
    sessions.delete(state.sessionCode);
  }
  // The room lives as long as the stored session does, and the stored session lives while the host is heard from: a host call or
  // a host stream still open pushes the room's expiry forward (it was copied once, at registration, and would end mid-session).
  function extend(st, now) {
    st.expiresAt = Math.max(st.expiresAt, now + R.SESSION_TTL_MS);
    // shared: another instance's copy of the room ends at the recorded time, so a long extension is written down (at most every 30 minutes)
    if (shared && st.expiresAt - (st.savedExp || 0) > 30 * 60 * 1000 && !st.savingExp) { st.savingExp = true; mutate(st, () => { st.expiresAt = Math.max(st.expiresAt, now + R.SESSION_TTL_MS); }).catch(() => {}).finally(() => { st.savingExp = false; }); }
  }
  function hostConnected(st) { for (const e of st.streams) if (e.role === 'host') return true; return false; }
  function sweep(now) {
    for (const st of [...sessions.values()]) {
      if (hostConnected(st)) extend(st, now);
      if (st.expiresAt <= now) destroy(st, now); else if (shared) sweepKnocksS(st, now).catch(() => {}); else sweepKnocks(st, now);
    }
  }

  // Pending knocks the host has not answered in 2 minutes expire (the host hears knock-gone); old answers are forgotten.
  function sweepKnocks(state, now) {
    for (const k of [...state.knocks.values()]) {
      if (k.state === 'pending' && now - k.at >= S.KNOCK_TTL_MS) {
        k.state = 'expired'; k.at = now;
        push(state, { to: 'host', type: 'knock-gone', data: { id: k.id } }, now);
      } else if (k.state !== 'pending' && now - k.at >= S.KNOCK_KEEP_MS) state.knocks.delete(k.id);
    }
  }
  const pendingCount = (state) => [...state.knocks.values()].filter((k) => k.state === 'pending').length;
  // A new presenter starts clean: whatever was queued belonged to the old one. Knocks still waiting stay queued for the host.
  // Only that role's own: the other role's signals (a hop device's, while the presenter is replaced) stay.
  function clearMailbox(state, role = 'presenter') {
    if (shared) { (state.floors || (state.floors = {}))[role] = mark(); return; }
    const pendingKnock = (i) => i.type === 'knock' && state.knocks.get(i.data.id) && state.knocks.get(i.data.id).state === 'pending';
    state.box.items = state.box.items.filter((i) => pendingKnock(i) || !(i.to === role || (i.to === 'host' && S.fromOf(i) === role)));
  }
  // What a `joined` says of the pass it came on: a short name, the same through a reload, so the Mac knows a presenter by it
  // and not by their slot. `was`: the pass this one takes over (another browser, or the same account again). Old Macs ignore both.
  const passOf = (hash) => String(hash || '').slice(0, 16);
  const joinedData = (hash, was) => ({ pass: passOf(hash), ...(was ? { was: passOf(was) } : {}) });
  // The Mac left Stage: the room closes, so nobody stays allowed and no knock waits (S12.5).
  function closeRoom(code, now = Date.now(), reason = 'closed') {
    if (shared) return closeRoomS(code, now, reason);
    const st = sessions.get(R.normalizeCode(code));
    if (st) destroy(st, now, true, reason === 'rotated' ? 'rotated' : 'closed');
  }

  // "New code": the same room under a new way in. The old code still reaches whoever is already let in (by their token) but
  // no longer takes a new knock.
  function rotate(oldCode, newCode) {
    if (shared) return rotateS(oldCode, newCode);
    const st = sessions.get(R.normalizeCode(oldCode));
    if (!st || !newCode) return;
    st.codes.add(newCode); st.presenterCode = newCode; sessions.set(newCode, st);
  }

  // The room state goes to the presenter and hop streams at once (SSE event `room`); an ended one is remembered for a day.
  const roomFrame = (st) => 'event: room\ndata: ' + JSON.stringify(st) + '\n\n';
  function pushRoom(code, st) {
    const c = R.normalizeCode(code);
    if (shared && c && st) persistRoom(c, st).catch(() => {});
    const state = c && sessions.get(c);
    if (st && st.ended) {
      endedStates.set(c, { at: Date.now(), state: st });
      for (const k of endedStates.keys()) { if (Date.now() - endedStates.get(k).at > 24 * 3600 * 1000) endedStates.delete(k); }
    }
    if (!state) return;
    if (shared) state.room = st;
    const said = st && !st.ended ? hostLostState(state, st, clock()) : st;
    for (const e of state.streams) if (e.role !== 'host') { try { e.res.write(roomFrame(said)); } catch (_) { /* gone */ } }
  }
  function push(state, item, now) {
    if (shared) {
      const it = ms.make(state.key, { to: item.to, type: item.type, data: item.data, ...(item.from && item.from !== 'presenter' ? { from: item.from } : {}) });
      const p = ms.put(state.key, it).then(() => { hint(state); return drain(state); }).catch(() => false);
      stores.add(p); p.then(() => stores.delete(p));
      return it;
    }
    const it = S.pushSignal(state.box, item, now);
    for (const e of state.streams) if (e.role === item.to) { try { e.res.write(frame(it)); } catch (_) { /* gone */ } }
    return it;
  }

  // ---- A Rooms room whose Mac is quiet (stage-host.js): every page is told 'lost', and after ten minutes the room is over.
  const hostLostState = (st, state, now) => (st.anytime && st.phase === 'lost' ? { ...(state || LV.emptyRoom(now)), host: 'lost' } : state);
  // What the room is now, for /state and the `room` event; null while not known (LS8).
  function truth(st, code, now) {
    const known = (shared && st.room) || roomState(R.normalizeCode(code));
    if (!st.anytime) return known;
    if (st.phase === 'lost') return hostLostState(st, known, now);
    return known ? { ...known, host: 'live' } : known === null ? null : LV.emptyRoom(now);
  }
  function tellRoom(st, now) {
    const state = truth(st, st.sessionCode, now);
    if (!state) return;
    for (const e of st.streams) if (e.role !== 'host') { try { e.res.write(roomFrame(state)); } catch (_) { /* gone */ } }
    if (onHostPhase) { try { onHostPhase({ audienceCode: st.audienceCode, state }); } catch (_) { /* nobody listening */ } }
  }
  // The room's host phase now; a change is told at once. 'gone' ends the room before this returns.
  async function hostCheck(st, now) {
    const { phase, last } = await hosts.look(st, now, hostConnected(st));
    if (phase === 'gone') { await hostGone(st, now, last); return 'gone'; }
    if (phase !== (st.phase || 'live')) { st.phase = phase; tellRoom(st, now); }
    return phase;
  }
  function hostGone(st, now, last) {
    if (!st.ending) st.ending = (async () => {
      const code = st.sessionCode;
      const state = { ...(truth(st, code, now) || LV.emptyRoom(now)), host: 'lost', ended: true };
      const won = await hosts.claimEnd(st);
      pushRoom(code, state);
      if (won && onHostGone) { try { await onHostGone({ code, key: st.key, at: last, store: st.store }); } catch (e) { console.error('stage: room not ended', e && e.message ? e.message : String(e)); } }
      await closeRoom(code, now, 'closed');
    })();
    return st.ending;
  }
  async function hostTick(now = clock()) {
    for (const st of new Set(sessions.values())) {
      try {
        if (!(await hosts.isRoom(st, null, now))) continue;
        await hostCheck(st, now);
      } catch (_) { /* next time */ }
    }
  }
  // For the audience's pages, on whichever instance they land: this code's room is read and judged before anything is said.
  async function look(session, store, now = clock()) {
    const code = session && session.anytime ? R.normalizeCode(session.team_code || session.code) : '';
    if (!code) return;
    const st = shared ? await hydrate(code).catch(() => null) : sessions.get(code);
    if (!st) return;
    st.anytime = true; st.audienceCode = session.code; st.store = store;
    await hostCheck(st, now);
  }
  const hostAway = (audienceCode) => [...sessions.values()].some((st) => st.audienceCode === audienceCode && st.phase === 'lost');

  function live(code, now, hostKey) {
    const c = R.normalizeCode(code);
    const st = c && sessions.get(c);
    if (!st) return null;
    if (hostKey !== undefined && hostOk(st, hostKey)) st.seenAt = Math.max(st.seenAt || 0, now);
    if (hostKey !== undefined && hostOk(st, hostKey) && onHostCall) { try { onHostCall(c, now); } catch (_) { /* never fails a call */ } }
    if (hostConnected(st) || (hostKey !== undefined && hostOk(st, hostKey))) extend(st, now);
    if (st.expiresAt <= now) { destroy(st, now); return null; }
    if (!shared) sweepKnocks(st, now);
    return st;
  }

  // ---- Shared room (Phase 6). Nothing here runs unless `shared`.
  const smKey = (sk) => 'sm:' + sk;
  const SM_HOURS = 12;
  const hint = (st) => { if (fanout && st && st.key) fanout.publish(st.key, { type: 'hint', part: 'stage', at: clock() }); };
  // The one thing a page not yet let in is told of the Mac's choice, and only once the Mac has said it.
  const laptopSaid = (st) => (typeof st.roomLaptop === 'boolean' ? { laptop: st.roomLaptop } : {});
  const recordOf = (st) => ({
    rev: st.rev, epoch: st.epoch, since: st.since || 0, sessionCode: st.sessionCode, presenterCode: st.presenterCode, codes: [...st.codes], hostHash: st.hostHash, expiresAt: st.expiresAt, key: st.key,
    slots: { ...st.slots }, hopHash: st.hopHash || null, roomMode: st.roomMode || null, roomLaptop: st.roomLaptop ?? null, slotUser: { ...(st.slotUser || {}) }, knocks: Object.fromEntries(st.knocks), floors: { ...(st.floors || {}) }, drops: { ...(st.drops || {}) }, handoffs: { ...(st.handoffs || {}) }, w: randomBytes(6).toString('hex'),
  });
  // A seq just below everything made from now on (seq = ms * 1000 + a slot: the slots of other instances must not fall under it in the same millisecond).
  const mark = () => Math.floor(clock()) * 1000 - 1;
  const floorOf = (st, role) => Math.max(st.since || 0, (st.floors && st.floors[role]) || 0);
  function fromRecord(rec) {
    const st = {
      sessionCode: rec.sessionCode, presenterCode: rec.presenterCode, expiresAt: rec.expiresAt, hostHash: rec.hostHash, key: rec.key, codes: new Set(rec.codes || [rec.sessionCode]),
      slots: Object.fromEntries(S.PRESENTER_ROLES.map((r) => [r, null])), hopHash: null, box: S.newMailbox(), streams: new Set(), knocks: new Map(), roomMode: null,
      rev: 0, epoch: rec.epoch, since: rec.since || 0, floors: {}, drops: {}, room: null, roomAt: 0,
    };
    applyRecord(st, rec);
    return st;
  }
  function applyRecord(st, rec) {
    st.rev = rec.rev; st.presenterCode = rec.presenterCode; st.hostHash = rec.hostHash; st.savedExp = rec.expiresAt; st.expiresAt = Math.max(st.expiresAt || 0, rec.expiresAt);
    for (const c of rec.codes || []) { st.codes.add(c); sessions.set(c, st); }
    for (const r of S.PRESENTER_ROLES) st.slots[r] = (rec.slots && rec.slots[r]) || null;
    st.hopHash = rec.hopHash || null; st.roomMode = rec.roomMode || null; st.roomLaptop = rec.roomLaptop ?? null; st.slotUser = { ...(rec.slotUser || {}) };
    st.knocks = new Map(Object.entries(rec.knocks || {})); st.floors = { ...(rec.floors || {}) }; st.drops = { ...(rec.drops || {}) }; st.handoffs = { ...(rec.handoffs || {}) }; st.since = rec.since || 0;
    st.hydratedAt = Date.now();
    reconcileStreams(st);
  }
  // A stream whose token is no longer its slot's (dropped here or on another instance) hears `bye` and ends.
  function reconcileStreams(st) {
    for (const e of [...st.streams]) {
      if (e.role === 'host' || !e.token) continue;
      const cur = e.role === 'hop' ? st.hopHash : st.slots[e.role];
      if (cur === e.token) continue;
      try { e.res.write(frame({ seq: ms.nextSeq(), to: e.role, type: 'bye', data: { reason: (st.drops && st.drops[e.role]) || 'replaced' } })); } catch (_) { /* gone */ }
      e.drop(); try { e.res.end(); } catch (_) { /* gone */ }
    }
  }
  // The room of a code, read from the cache when this process has none, or when its copy is older than `fresh` ms (or `force`). null when there is no such room.
  async function hydrate(code, { force = false, fresh = 500 } = {}) {
    const c = R.normalizeCode(code);
    if (!shared || !c) return c ? sessions.get(c) || null : null;
    const local = sessions.get(c);
    if (local && !force && Date.now() - (local.hydratedAt || 0) < fresh) return local;
    // LS9: a cache that did not answer is not "no such room": this instance's copy serves, else the caller answers 503.
    let asked = true;
    const read = async (k) => { if (!lcache.ask) return lcache.get(k); const r = await lcache.ask(k); if (!r.known) asked = false; return r.value; };
    const sk = (local && local.key) || await read('sc:' + c);
    const rec = typeof sk === 'string' && sk ? await read(smKey(sk)) : null;
    if (!rec || typeof rec !== 'object') { if (!local && !asked) throw Object.assign(new Error('cache unavailable'), { unasked: true }); return local || null; }
    if (rec.closed) { if (local) destroy(local, clock(), true, rec.closed === 'rotated' ? 'rotated' : 'closed'); return null; }
    if (local && local.epoch !== rec.epoch) { destroy(local, clock(), true, 'rotated'); return makeLocal(rec); }
    if (!local) return makeLocal(rec);
    if (rec.rev > local.rev) applyRecord(local, rec); else local.hydratedAt = Date.now();
    return local;
  }
  function makeLocal(rec) {
    if (sessions.size >= S.MAX_SESSIONS) return null;
    const st = fromRecord(rec);
    sessions.set(st.sessionCode, st);
    return st;
  }
  // One change of the room: fn(st) changes the local copy (and returns something); then rev + 1 is written when no other instance wrote first, else the newer copy is
  // read and fn runs on it again. `verify`: wait a moment and read back, to find a racing writer that overwrote ours (a knock, which any instance may add).
  async function mutate(st, fn, { verify = false } = {}) {
    if (!shared) return fn(st);
    let res;
    for (let i = 0; i < 4; i++) {
      res = fn(st);
      st.rev += 1;
      const rec = recordOf(st);
      const ok = await lcache.putIfNewer(smKey(st.key), rec, { ttlHours: SM_HOURS });
      let won = ok;
      if (ok && verify) { await sleep(knockSettleMs); const back = await lcache.get(smKey(st.key)); won = !!back && back.w === rec.w; }
      if (won) { st.savedExp = Math.max(st.savedExp || 0, rec.expiresAt); hint(st); return res; }
      const cur = await lcache.get(smKey(st.key));
      if (cur && cur.closed) return res;
      if (cur && !(cur.rev < st.rev) && cur.epoch === st.epoch) applyRecord(st, cur);
      else if (cur && cur.epoch === st.epoch) st.rev = cur.rev;   // (our rev was the same or higher: carry on from the cache's)
    }
    return res;
  }
  // Knocks past their time (shared: found and written down by whoever sees them first; the Mac hears `knock-gone` once from the one that wrote it).
  async function sweepKnocksS(st, now) {
    const due = (k) => (k.state === 'pending' && now - k.at >= S.KNOCK_TTL_MS) || (k.state !== 'pending' && now - k.at >= S.KNOCK_KEEP_MS);
    if (![...st.knocks.values()].some(due)) return;
    let gone = [];
    await mutate(st, () => {
      gone = [];
      for (const k of [...st.knocks.values()]) {
        if (k.state === 'pending' && now - k.at >= S.KNOCK_TTL_MS) { k.state = 'expired'; k.at = now; gone.push(k.id); }
        else if (k.state !== 'pending' && now - k.at >= S.KNOCK_KEEP_MS) st.knocks.delete(k.id);
      }
    });
    for (const id of gone) push(st, { to: 'host', type: 'knock-gone', data: { id } }, now);
  }
  async function closeRoomS(code, now, reason) {
    const c = R.normalizeCode(code);
    const st = await hydrate(c, { force: true }).catch(() => null);
    if (!st) return;
    const why = reason === 'rotated' ? 'rotated' : 'closed';
    st.rev += 1;
    await lcache.put(smKey(st.key), { ...recordOf(st), closed: why }, { ttlHours: 1 });
    hint(st);
    await ms.purge(st.key);
    destroy(st, now, true, why);
  }
  async function rotateS(oldCode, newCode) {
    const st = await hydrate(oldCode, { force: true }).catch(() => null);
    if (!st || !newCode) return;
    await mutate(st, () => { st.codes.add(newCode); st.presenterCode = newCode; });
    sessions.set(newCode, st);
    await lcache.put('sc:' + newCode, st.key, { ttlHours: 24 });
  }
  // The room state the Mac's side pushed, for every instance's presenter and hop streams. A room with no copy here still writes it (the instance that heard the Mac need not hold the room).
  let lastRoomAt = 0;
  async function persistRoom(code, st) {
    const local = sessions.get(code);
    const sk = (local && local.key) || await lcache.get('sc:' + code);
    if (typeof sk !== 'string' || !sk) return;
    const at = Math.max(clock(), lastRoomAt + 1); lastRoomAt = at;
    const rec = { at, state: st };
    if (local) { local.roomAt = at; }
    if (await lcache.putIfNewer('sr:' + sk, rec, { ttlHours: 24, field: 'at' })) fanout.publish(sk, { type: 'hint', part: 'stage', at: clock() });
  }
  async function readRoom(st) {
    const v = await lcache.get('sr:' + st.key);
    if (!v || typeof v !== 'object' || !v.state || !(v.at > (st.roomAt || 0))) return;
    st.roomAt = v.at; st.room = v.state;
    const said = v.state.ended ? v.state : hostLostState(st, v.state, clock());
    for (const e of st.streams) if (e.role !== 'host') { try { e.res.write(roomFrame(said)); } catch (_) { /* gone */ } }
  }
  // What the signals for a role look like to a reader of this room: nothing from before the role's floor, no knock that has been answered (a still-waiting knock always shows).
  function visible(st, role, items) {
    return items.filter((it) => {
      if (role !== 'host') return it.seq > floorOf(st, role);
      if (it.seq <= (st.since || 0)) return false;
      const k = it.type === 'knock' && it.data && st.knocks.get(it.data.id);
      if (k && k.state === 'pending') return true;
      return it.seq > floorOf(st, S.fromOf(it));
    });
  }
  // The streams held HERE get what the mailbox holds for their role, in seq order, once a message has settled.
  function drain(st) {
    if (!shared) return Promise.resolve();
    if (st.draining) { st.drainAgain = true; return st.draining; }
    st.draining = (async () => {
      await null;
      try {
        do {
          st.drainAgain = false;
          for (const role of new Set([...st.streams].map((e) => e.role))) {
            const ss = [...st.streams].filter((e) => e.role === role);
            const min = Math.min(...ss.map((e) => e.cursor || 0));
            const r = await ms.read(st.key, { to: role, after: min, settle: true });
            const top = r.items.reduce((m, it) => Math.max(m, it.seq), 0);
            for (const it of visible(st, role, r.items)) for (const e of ss) if (it.seq > (e.cursor || 0) && st.streams.has(e)) { try { e.res.write(frame(it)); } catch (_) { /* gone */ } }
            for (const e of ss) if (top > (e.cursor || 0)) e.cursor = top;
            if (r.later) later(st, r.later);
          }
        } while (st.drainAgain);
      } catch (_) { /* the next hint or timer tries again */ }
    })();
    const p = st.draining;
    p.then(() => { if (st.draining === p) st.draining = null; });
    return p;
  }
  function later(st, msLeft) {
    if (st.drainTimer) return;
    st.drainTimer = setTimeout(() => { st.drainTimer = null; drain(st).catch(() => {}); }, Math.min(msLeft, 1000) + 5);
    if (st.drainTimer.unref) st.drainTimer.unref();
  }
  // Every instance reads again on a timer while it has streams (a hint can be overwritten by another instance's before it is read).
  async function tick(now = clock()) {
    await hostTick(now);
    await readAll();
  }
  async function readAll() {
    if (!shared) return;
    for (const st of new Set(sessions.values())) {
      if (!st.streams.size) continue;
      try { await hydrate(st.sessionCode, { force: true }); await readRoom(st); await drain(st); } catch (_) { /* next time */ }
    }
  }
  if (shared && fanout.subscribe) {
    fanout.subscribe((key, msg, meta) => {
      if (!meta || !meta.remote || !msg || msg.type !== 'poke' || (msg.part !== 'stage' && msg.part !== '*')) return;
      for (const st of new Set(sessions.values())) if (st.key === key && st.streams.size) {
        hydrate(st.sessionCode, { force: true }).then(() => readRoom(st)).then(() => drain(st)).catch(() => {});
      }
    });
  }

  // A code lookup that guards against guessing (6 digits): an IP with too many misses is refused before the lookup.
  // Never for the host: a request with the room's host key is not a guess, whatever others behind the same address did.
  function guessed(limits, ip, now, st, hostKey) { return !!(limits && limits.blocked(ip, now)) && !(st && hostKey !== undefined && hostOk(st, hostKey)); }
  function missed(limits, ip, now) { if (limits) limits.miss(ip, now); }
  // A code that belongs to a session in the store (live or over) is a code someone really had: a page still holding it is not guessing.
  async function known(store, code) { const c = R.normalizeCode(code); return !!(c && store && await findTeamSession(store, c)); }
  // The presenter slot role (presenter, presenter2..) that owns this token, or null.
  function slotRole(state, token) {
    if (typeof token !== 'string' || !token) return null;
    const h = hashKey(token);
    for (const role of S.PRESENTER_ROLES) if (state.slots[role] && sameHash(h, state.slots[role])) return role;
    return null;
  }
  function hopOk(state, token) {
    return typeof token === 'string' && token.length > 0 && !!state.hopHash && sameHash(hashKey(token), state.hopHash);
  }
  // The role a resuming token holds for this kind of knock, or null.
  const tokenRole = (state, kind, token) => (kind === 'hop' ? (hopOk(state, token) ? 'hop' : null) : slotRole(state, token));
  function hostOk(state, key) {
    return typeof key === 'string' && key.length > 0 && sameHash(hashKey(key), state.hostHash);
  }
  // Which role the request proves it is, for a given wanted role (streams/polling) or inferred (signals).
  function authRole(state, headers, query, wanted) {
    const hk = headers['x-host-key'];
    const pt = headers['x-presenter-token'] || query.t;
    if ((!wanted || wanted === 'host') && hk !== undefined && hostOk(state, hk)) return 'host';
    if ((!wanted || wanted === 'presenter' || S.isPresenterRole(wanted)) && pt !== undefined) {
      const r = slotRole(state, pt);
      if (r && (!wanted || wanted === 'presenter' || wanted === r)) return r;   // `presenter` asks for whichever slot the token owns
    }
    if ((!wanted || wanted === 'hop') && pt !== undefined && hopOk(state, pt)) return 'hop';
    return null;
  }

  async function handle(req) {
    let r;
    try { r = await handleOne(req); } catch (e) { if (!(e && e.unasked)) throw e; r = err(503, 'Try again in a moment.'); }
    if (shared && stores.size) await Promise.all([...stores]);
    return r;
  }
  async function handleOne({ method, path, headers = {}, query = {}, body, store, now = Date.now(), ip = 'unknown', limits = null }) {
    const parts = String(path || '/').replace(/^\/api\/stage(?=\/|$)/, '').split('/').filter(Boolean).map((p) => { try { return decodeURIComponent(p); } catch (_) { return ''; } });
    const [a, b] = parts;
    if (sessions.size > S.MAX_SESSIONS / 2) sweep(now);
    if (shared && a !== 'link') await hydrate(a === 'session' && parts.length === 1 ? body && body.code : a === 'join' && parts.length === 1 ? body && body.presenterCode : a && b && parts.length === 2 ? a : null);

    if (a === 'session' && parts.length === 1 && method === 'POST') {
      if (limits && !limits.allow('stage', ip, now)) return err(429, 'Slow down a little, then try again.');
      const code = R.normalizeCode(body && body.code);
      // Presenters use the TEAM code only: the audience code finds no room here.
      const session = code && await findTeamSession(store, code);
      if (!session || R.isExpired(session, now)) return err(404, 'not found');
      const key = headers['x-host-key'];
      if (typeof key !== 'string' || !key || !sameHash(hashKey(key), session.host_key_hash)) return err(403, 'forbidden');
      const old = sessions.get(code);
      // {resume: true} is "make my room again if it is gone" (the Mac after a server restart): a room that exists is left as it
      // is (nobody is dropped, no knock lost) and the answer says so. Without it a repeat call is a reset, as before.
      const mode0 = S.cleanMode(body && body.mode);
      if (old && body && body.resume === true) {
        extend(old, now);
        old.ending = null;
        if (await hosts.isRoom(old, store, now, { fresh: true })) { await hosts.heard(old, now); await hostCheck(old, now); }
        if (mode0 && old.roomMode !== mode0) { if (shared) await mutate(old, () => { old.roomMode = mode0; }); else old.roomMode = mode0; }
        return out(200, { presenterCode: old.presenterCode, existed: true });
      }
      if (old) destroy(old, now);
      else if (sessions.size >= S.MAX_SESSIONS) return err(503, 'try again');
      const state = {
        sessionCode: code, presenterCode: code, expiresAt: Number(session.expires_at), hostHash: session.host_key_hash,
        key: sessionKey(session), codes: new Set([code]), slots: Object.fromEntries(S.PRESENTER_ROLES.map((r) => [r, null])), hopHash: null, box: { ...S.newMailbox(), seq: seqFor(code) }, streams: new Set(), knocks: new Map(), roomMode: mode0,
      };
      if (shared) {
        const prev = await lcache.get(smKey(state.key));
        Object.assign(state, { rev: ((prev && prev.rev) || 0) + 1, epoch: randomBytes(6).toString('hex'), since: mark(), floors: {}, drops: {}, room: null, roomAt: 0, hydratedAt: Date.now() });
        await lcache.put(smKey(state.key), recordOf(state), { ttlHours: SM_HOURS });
        await lcache.put('sc:' + code, state.key, { ttlHours: 24 });
        await lcache.del('sr:' + state.key);
        state.savedExp = state.expiresAt;
        hint(state);
      }
      sessions.set(code, state);
      endedStates.delete(code);
      await hosts.isRoom(state, store, now, { fresh: true });
      await hosts.heard(state, now);
      return out(200, { presenterCode: code, existed: false });
    }

    if (a === 'join' && parts.length === 1 && method === 'POST') {
      if (limits && !limits.allow('join', ip, now)) return err(429, 'Slow down a little, then try again.');
      if (guessed(limits, ip, now)) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      let st = live(body && body.presenterCode, now);
      if (st && (await hosts.isRoom(st, store, now)) && (await hostCheck(st, now)) === 'gone') st = null;
      if (!st) { if (!(await known(store, body && body.presenterCode))) missed(limits, ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage, Presentation).'); }
      // Another browser taking over this presenter's place (the link they copied): no name, no knock.
      if (body && typeof body.handoff === 'string' && body.handoff) return takeOver(st, body, now);
      // A reload with the allowed token resumes without knocking (S12.14), even under a code that has since been replaced.
      const kind = S.cleanKind(body && body.kind);
      const had = body && body.presenterToken;
      let resumeRole = typeof had === 'string' && had ? tokenRole(st, kind, had) : null;
      if (!resumeRole && shared && typeof had === 'string' && had) { await hydrate(st.sessionCode, { force: true }); resumeRole = tokenRole(st, kind, had); }
      const resumes = !!resumeRole;
      if (!resumes && st.presenterCode !== R.normalizeCode(body && body.presenterCode)) { missed(limits, ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage, Presentation).'); }
      if (resumes) {
        if (shared) await mutate(st, () => clearMailbox(st, resumeRole)); else clearMailbox(st, resumeRole);
        push(st, { to: 'host', type: 'joined', data: joinedData(hashKey(had)), from: resumeRole }, now);
        return out(200, { presenterToken: had, mode: st.roomMode || null });
      }
      // A presenter must say who they are (S12.11a); the hop device is a screen, not a person, and may knock without one.
      if (kind === 'presenter' && !S.cleanName(body && body.name)) return err(400, 'name_required');
      // Anyone else knocks: the token is pending and opens nothing until the host allows it (S12.11).
      if (shared) await sweepKnocksS(st, now);
      if (pendingCount(st) >= S.MAX_PENDING_KNOCKS) return err(429, 'The host already has people waiting. Try again in a minute.');
      const token = randomBytes(32).toString('hex');
      const id = randomBytes(8).toString('hex');
      const label = S.knockLabel(body && body.name, headers['user-agent']);
      // The page's own words for its browser ("Chrome 131 on macOS") and that it can present; old pages send neither.
      const browser = S.cleanBrowser(body && body.browser);
      const canPresent = !!(body && body.canPresent === true);
      const knock = { id, label, browser, canPresent, kind, tokenHash: hashKey(token), at: now, state: 'pending' };
      if (shared) await mutate(st, () => { st.knocks.set(id, knock); }, { verify: true }); else st.knocks.set(id, knock);
      push(st, { to: 'host', type: 'knock', data: { id, label, browser, canPresent, ...(kind === 'hop' ? { kind } : {}) }, from: kind }, now);
      return out(200, { knockId: id, presenterToken: token });
    }

    if (a === 'link' && parts.length === 1 && method === 'POST') return err(410, 'gone');

    if (a && b && parts.length === 2) {
      const hk = headers['x-host-key'];
      const st = live(a, now, hk);
      if (guessed(limits, ip, now, st, hk)) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      if (!st && b === 'state' && method === 'GET') {
        const e = endedStates.get(R.normalizeCode(a));
        if (e) return out(200, e.state);
      }
      if (!st && b === 'state' && method === 'GET' && shared) {
        // a room that ended on another instance: its tombstone and the last room state
        const c = R.normalizeCode(a); const sk = c && await lcache.get('sc:' + c); const r = sk ? await lcache.get('sr:' + sk) : null;
        if (r && r.state && r.state.ended) return out(200, r.state);
      }
      if (!st) { if (!(await known(store, a))) missed(limits, ip, now); return err(404, 'not found'); }
      if (shared) await sweepKnocksS(st, now);
      if (await hosts.isRoom(st, store, now, { fresh: b === 'mode' && method === 'GET' })) {
        if (hk !== undefined && hostOk(st, hk)) await hosts.heard(st, now);
        if ((await hostCheck(st, now)) === 'gone') {
          const e = endedStates.get(R.normalizeCode(a));
          return b === 'state' && method === 'GET' && e ? out(200, e.state) : err(404, 'not found');
        }
      }

      if (b === 'state' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const known = truth(st, a, now);
        if (known === null) return err(503, 'Try again in a moment.');   // not known yet (live-truth LS8): the page keeps what it showed
        return out(200, known || { host: 'live', ended: false, recording: 'off', takeNo: null, takes: 0, pausedTotalMs: 0, startedAt: null, pausedAt: null, now });
      }

      if (b === 'knock' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        if (shared) await hydrate(a, { force: true });   // the page polls this to learn it was let in: never from an old copy
        const t = query.t;
        const h = typeof t === 'string' && t ? hashKey(t) : null;
        let k = h && [...st.knocks.values()].find((x) => sameHash(h, x.tokenHash));
        if (!k && shared && h) { await hydrate(a, { force: true }); k = [...st.knocks.values()].find((x) => sameHash(h, x.tokenHash)); }
        if (!k) return err(403, 'forbidden');
        // An allowed knock is only "allowed" while its token is THE presenter token; a replaced presenter is out.
        const current = k.kind === 'hop' ? st.hopHash : st.slots[k.role || 'presenter'];
        const state = k.state === 'allowed' && current !== k.tokenHash ? 'expired' : k.state === 'pending' && shared && now - k.at >= S.KNOCK_TTL_MS ? 'expired' : k.state;
        return out(200, { state, mode: st.roomMode || null, ...laptopSaid(st) });
      }

      // The Room screen mode before any knock (the present page decides whether it needs a window of its own). Only "share" or "room".
      if (b === 'mode' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        // `room: true` for a Rooms room (its questions session carries `anytime`): the page asks for the screen before it knocks.
        // Additive: an everyday session's answer is as before, and a store that cannot say leaves the field out. A room also says
        // whether its Mac is there, so a reload never asks to share with nobody to see it.
        return out(200, { mode: st.roomMode || null, ...(st.anytime ? { room: true, host: st.phase === 'lost' ? 'lost' : 'live', ...laptopSaid(st) } : {}) });
      }

      if (b === 'mode' && method === 'POST') {
        if (!hostOk(st, headers['x-host-key'])) return err(403, 'forbidden');
        const m = S.cleanMode(body && body.mode);
        if (!m) return err(400, 'mode must be share or room');
        const set = () => { st.roomMode = m; if (typeof body.laptop === 'boolean') st.roomLaptop = body.laptop; };
        if (shared) await mutate(st, set); else set();
        return out(200, { ok: true });
      }

      if (b === 'admit' && method === 'POST') {
        if (!hostOk(st, headers['x-host-key'])) return err(403, 'forbidden');
        if (shared) await hydrate(a, { force: true });   // a knock another instance just wrote
        const k0 = body && typeof body.id === 'string' ? st.knocks.get(body.id) : null;
        if (!k0 || k0.state !== 'pending') return err(404, 'not found');
        let slotRole = 'presenter';
        if (body.slot !== undefined && k0.kind !== 'hop') {
          slotRole = S.presenterRole(body.slot);
          if (!slotRole) return err(400, 'slot must be 1 to 4');
        }
        const said = S.cleanMode(body.mode);
        // The change: shared, it is made again on the newest copy when another instance wrote first (the knock may have been answered meanwhile).
        const from = await mutate(st, () => {
          const k = st.knocks.get(body.id);
          if (!k || k.state !== 'pending') return null;
          const role = slotRole;
          if (said) st.roomMode = said;
          if (body.allow === true && k.kind === 'hop') {
            // One hop device per room: the one in is told `replaced` ("Another hop device took over") and its token dies.
            if (st.hopHash) dropHop(st, now);
            st.hopHash = k.tokenHash;
            k.state = 'allowed'; k.at = now;
            clearMailbox(st, 'hop');
            return 'hop';
          } else if (body.allow === true) {
            if (st.slots[role]) dropPresenter(st, now, { role });        // that slot's old presenter hears `bye` `replaced`; other slots stay
            st.slots[role] = k.tokenHash; byToken.set(k.tokenHash, st);
            k.state = 'allowed'; k.role = role; k.at = now;
            clearMailbox(st, role);
            return role;
          }
          k.state = 'declined'; k.at = now;
          return '';
        });
        if (from === null) return err(404, 'not found');
        if (from) push(st, { to: 'host', type: 'joined', data: from === 'hop' ? {} : joinedData(st.slots[from]), from }, now);
        return out(200, { ok: true });
      }

      if (b === 'kick' && method === 'POST') {
        if (!hostOk(st, headers['x-host-key'])) return err(403, 'forbidden');
        if (shared) await hydrate(a, { force: true });
        const reason = body && S.KICK_REASONS.includes(body.reason) ? body.reason : 'removed';
        if (body && body.role === 'hop') {
          const hadHop = await mutate(st, () => {
            const had = !!st.hopHash;
            if (had) {
              const dead = st.hopHash;
              dropHop(st, now, { reason });
              for (const k of st.knocks.values()) if (k.tokenHash === dead) { k.state = 'expired'; k.at = now; }
              clearMailbox(st, 'hop');
            }
            return had;
          });
          return out(200, { ok: true, removed: hadHop });
        }
        const role = body && body.role !== undefined && body.role !== null ? body.role : 'presenter';
        if (!S.isPresenterRole(role)) return err(400, 'bad role');
        let off = '';   // the account that was in the slot, when a signed-in presenter is taken off
        const had = await mutate(st, () => {
          const h = !!st.slots[role];
          if (h) off = (st.slotUser && st.slotUser[role]) || '';
          if (h) {
            const dead = st.slots[role];
            dropPresenter(st, now, { reason, role });   // bye with the reason; token cleared, so the same token knocks again from scratch
            for (const k of st.knocks.values()) if (k.tokenHash === dead) { k.state = 'expired'; k.at = now; }
            clearMailbox(st, role);
          }
          return h;
        });
        if (had && off && reason === 'removed' && onRemoved) await onRemoved({ key: st.key, userId: off }).catch((e) => console.error('presenter removal not noted', e && e.message ? e.message : String(e)));
        return out(200, { ok: true, removed: had });
      }

      if (b === 'handoff' && method === 'POST') {
        let role = authRole(st, headers, query, 'presenter');
        if (!role && shared) { await hydrate(a, { force: true }); role = authRole(st, headers, query, 'presenter'); }
        if (!role) return err(403, 'forbidden');
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const ticket = body && body.revoke === true ? '' : randomBytes(32).toString('hex');
        await mutate(st, () => {
          const all = st.handoffs || (st.handoffs = {});
          if (ticket) all[role] = { hash: hashKey(ticket), at: now }; else delete all[role];
        });
        return out(200, ticket ? { ticket } : { ok: true });
      }

      if (b === 'signal' && method === 'POST') {
        let from = authRole(st, headers, query, null);
        if (!from && shared) { await hydrate(a, { force: true }); from = authRole(st, headers, query, null); }
        if (!from) return err(403, 'forbidden');
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const v = S.validateSignal(body, from);
        if (!v.ok) return err(400, v.error);
        const it = push(st, { to: v.to, type: v.type, data: v.data, ...(from !== 'host' ? { from } : {}) }, now);
        return out(200, { seq: it.seq });
      }

      if ((b === 'stream' || b === 'signals') && method === 'GET') {
        let role = query.role;
        if (!S.isRole(role)) return err(400, 'role must be host, presenter or hop');
        // A presenter token names its own slot: `role=presenter` gets that slot's mail (and subscribe() the real role).
        let actual = authRole(st, headers, query, role);
        if (!actual && shared) { await hydrate(a, { force: true }); actual = authRole(st, headers, query, role); }
        if (!actual) return err(403, 'forbidden');
        role = actual;
        const after = S.parseAfter(query, headers);
        if (b === 'stream') return { status: 200, body: null, stream: { state: st, role, after, token: S.isPresenterRole(role) ? st.slots[role] : role === 'hop' ? st.hopHash : null } };
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        if (shared) {
          const r = await ms.read(st.key, { to: role, after: Math.max(after, floorOf(st, role)), settle: true });
          const got = visible(st, role, r.items);
          return out(200, { signals: got.map((i) => ({ seq: i.seq, to: i.to, type: i.type, data: i.data, ...(i.from ? { from: i.from } : {}) })), last: r.items.length ? r.items[r.items.length - 1].seq : after });
        }
        S.pruneMailbox(st.box, now);
        const items = S.signalsAfter(st.box, role, after, now).map((i) => ({ seq: i.seq, to: i.to, type: i.type, data: i.data, ...(i.from ? { from: i.from } : {}) }));
        return out(200, { signals: items, last: st.box.seq });
      }
    }
    return err(404, 'not found');
  }

  // The ticket's presenter moves here: their slot gets a new token, the old browser hears `bye` `moved`, and the Mac hears `joined` for the same slot.
  async function takeOver(st, body, now) {
    const gone = () => err(410, 'handoff_gone');
    const h = hashKey(body.handoff);
    const token = randomBytes(32).toString('hex');
    if (shared) await hydrate(st.sessionCode, { force: true });
    let was = '';
    const role = await mutate(st, () => {
      const r = S.PRESENTER_ROLES.find((x) => st.handoffs && st.handoffs[x] && sameHash(h, st.handoffs[x].hash));
      if (!r || !st.slots[r] || now - st.handoffs[r].at >= S.HANDOFF_TTL_MS) return null;
      const old = st.slots[r];
      was = old;
      endStreams(st, r, { say: frame(byeItem(st, now, 'moved', r)) });
      byToken.delete(old);
      st.slots[r] = hashKey(token); byToken.set(st.slots[r], st);
      for (const k of st.knocks.values()) if (k.tokenHash === old) { k.tokenHash = st.slots[r]; k.canPresent = body.canPresent === true; k.browser = S.cleanBrowser(body.browser); }
      delete st.handoffs[r];
      if (shared) (st.drops || (st.drops = {}))[r] = 'moved';
      clearMailbox(st, r);
      return r;
    }, { verify: true });
    if (!role) return gone();
    push(st, { to: 'host', type: 'joined', data: joinedData(st.slots[role], was), from: role }, now);
    const k = [...st.knocks.values()].find((x) => x.tokenHash === st.slots[role]);
    return out(200, { presenterToken: token, mode: st.roomMode || null, ...(k && k.label ? { name: k.label } : {}) });
  }

  // Server-Sent Events for a role. Caps: 2 streams per role per session (a newer one replaces the oldest),
  // 8 per IP, 1000 in all. Returns false when refused.
  function subscribe(res, { state, role, after = 0, token = null }, { ip = 'unknown', now = Date.now() } = {}) {
    if (streamTotal >= S.MAX_STREAMS_TOTAL || (perIp.get(ip) || 0) >= S.MAX_STREAMS_PER_IP) return false;
    const same = [...state.streams].filter((e) => e.role === role);
    while (same.length >= S.STREAMS_PER_ROLE) { const o = same.shift(); o.drop(); try { o.res.end(); } catch (_) { /* gone */ } }
    const entry = { res, role, ip, drop: null, token: token || null, cursor: shared ? Math.max(after, floorOf(state, role)) : 0 };
    // shared: this instance reads this room's hint at the Mac's tier (the Mac's stream) or the crew's (a presenter's)
    const release = shared && fanout.watch && state.key ? fanout.watch(state.key, role === 'host' ? 'host' : 'crew') : null;
    // A comment for every stream; a browser's EventSource never sees one, so the presenter and hop pages also get a named `ping` they watch.
    const beat = setIv(() => { if (role === 'host') hosts.heard(state, clock()).catch(() => {}); try { res.write(role === 'host' ? ': keep-alive\n\n' : ': keep-alive\n\nevent: ping\ndata: ' + JSON.stringify({ t: Date.now() }) + '\n\n'); } catch (_) { /* gone */ } }, sseHeartbeatMs);
    if (beat.unref) beat.unref();
    entry.drop = () => {
      clearInterval(beat);
      if (release) release();
      if (!state.streams.delete(entry)) return;
      streamTotal--; const n = (perIp.get(ip) || 1) - 1; if (n > 0) perIp.set(ip, n); else perIp.delete(ip);
    };
    state.streams.add(entry); streamTotal++; perIp.set(ip, (perIp.get(ip) || 0) + 1);
    res.on('close', entry.drop);
    // What this side has not seen yet.
    if (role === 'host') hosts.heard(state, now).then(() => (state.anytime ? hostCheck(state, now) : null)).catch(() => {});
    if (role !== 'host') { const rs = truth(state, state.sessionCode, now); if (rs) res.write(roomFrame(rs)); }
    if (shared) { readRoom(state).catch(() => {}); drain(state).catch(() => {}); return true; }
    for (const it of S.signalsAfter(state.box, role, after, now)) res.write(frame(it));
    return true;
  }

  // A signed-in presenter whose email is on a presenter invite (crew-signin-only.md; plans.js has matched the account to the invite on a live plan bound to
  // this room, key = the session key). They are let in the way an allowed knock is: a slot, a token, and a knock record already `allowed`, so the page's
  // reload (GET .../knock?t=) and rejoin (POST /join with the token) work exactly as after Allow. The host hears `joined` from that slot. No code, no knock.
  // The same account again takes over its own slot (the older device hears `bye` `replaced`, as when a second presenter takes a slot); with every slot held by
  // other people it is a 409. -> {ok:true, code, presenterCode, presenterToken, mode, slot, role:'presenter'} | {ok:false, status, error}
  function admitInvited(o) { return shared ? admitInvitedS(o) : admitInvitedLocal(o); }
  async function hydrateKey(key) {
    const rec = key ? await lcache.get(smKey(key)) : null;
    return rec && !rec.closed ? hydrate(rec.sessionCode, { force: true }) : null;
  }
  async function admitInvitedS({ key, user, now = Date.now() }) {
    const st = await hydrateKey(key);
    if (!st || st.expiresAt <= now) return { ok: false, status: 409, error: 'This session is not open for presenters yet. Check that Greenroom is running it.' };
    if (!user || !user.userId) return { ok: false, status: 401, error: 'Sign in first.' };
    const token = randomBytes(32).toString('hex');
    const id = randomBytes(8).toString('hex');
    const tokenHash = hashKey(token);
    let was = '';
    const role = await mutate(st, () => {
      const r = S.PRESENTER_ROLES.find((x) => st.slots[x] && st.slotUser && st.slotUser[x] === user.userId) || S.PRESENTER_ROLES.find((x) => !st.slots[x]) || null;
      if (!r) return null;
      was = st.slots[r] && st.slotUser && st.slotUser[r] === user.userId ? st.slots[r] : '';
      if (st.slots[r]) dropPresenter(st, now, { role: r });
      st.slots[r] = tokenHash; byToken.set(tokenHash, st);
      (st.slotUser || (st.slotUser = {}))[r] = user.userId;
      st.knocks.set(id, { id, label: S.knockLabel(user.name || user.email, ''), browser: '', canPresent: false, kind: 'presenter', tokenHash, at: now, state: 'allowed', role: r, invited: true });
      clearMailbox(st, r);
      return r;
    });
    if (!role) return { ok: false, status: 409, error: 'The stage already has ' + S.MAX_PRESENTERS + ' presenters.' };
    push(st, { to: 'host', type: 'joined', data: joinedData(tokenHash, was), from: role }, now);
    await Promise.all([...stores]);
    return { ok: true, code: st.presenterCode, presenterCode: st.presenterCode, presenterToken: token, mode: st.roomMode || null, slot: S.slotNumber(role), role: 'presenter' };
  }
  function admitInvitedLocal({ key, user, now = Date.now() }) {
    const st = key ? [...sessions.values()].find((s) => s.key === key) : null;
    if (!st || !live(st.sessionCode, now)) return { ok: false, status: 409, error: 'This session is not open for presenters yet. Check that Greenroom is running it.' };
    if (!user || !user.userId) return { ok: false, status: 401, error: 'Sign in first.' };
    let role = S.PRESENTER_ROLES.find((r) => st.slots[r] && st.slotUser && st.slotUser[r] === user.userId) || null;
    if (!role) role = S.PRESENTER_ROLES.find((r) => !st.slots[r]) || null;
    if (!role) return { ok: false, status: 409, error: 'The stage already has ' + S.MAX_PRESENTERS + ' presenters.' };
    const was = st.slots[role] && st.slotUser && st.slotUser[role] === user.userId ? st.slots[role] : '';
    if (st.slots[role]) dropPresenter(st, now, { role });
    const token = randomBytes(32).toString('hex');
    const id = randomBytes(8).toString('hex');
    const tokenHash = hashKey(token);
    st.slots[role] = tokenHash; byToken.set(tokenHash, st);
    (st.slotUser || (st.slotUser = {}))[role] = user.userId;
    st.knocks.set(id, { id, label: S.knockLabel(user.name || user.email, ''), browser: '', canPresent: false, kind: 'presenter', tokenHash, at: now, state: 'allowed', role, invited: true });
    clearMailbox(st, role);
    push(st, { to: 'host', type: 'joined', data: joinedData(tokenHash, was), from: role }, now);
    return { ok: true, code: st.presenterCode, presenterCode: st.presenterCode, presenterToken: token, mode: st.roomMode || null, slot: S.slotNumber(role), role: 'presenter' };
  }
  // The code of the room with this session key, when it is open here ('' when not): the wrong-email answer offers a knock with it (presenter invites only).
  function codeOfKey(key, now = Date.now()) {
    if (shared) return hydrateKey(key).then((st) => (st && st.expiresAt > now ? st.presenterCode : ''));
    const st = key ? [...sessions.values()].find((s) => s.key === key) : null; return st && st.expiresAt > now ? st.presenterCode : ''; }

  const timer = setIv(() => sweep(Date.now()), 15000);
  if (timer.unref) timer.unref();
  if (shared) { const reader = setIv(() => { readAll().catch(() => {}); }, 1000); if (reader.unref) reader.unref(); }
  const hostTimer = setIv(() => { hostTick().catch(() => {}); }, 2000);
  if (hostTimer.unref) hostTimer.unref();
  return { handle, subscribe, sweep, tick, closeRoom, rotate, pushRoom, look, hostAway, admitInvited, codeOfKey, stats: () => ({ sessions: sessions.size, streams: streamTotal }) };
}

module.exports = { makeStage };
