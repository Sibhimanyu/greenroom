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
//   GET  /api/stage/<pc>/mode                                          -> {mode: 'share'|'room'|null}   (no token: the present page asks before its first click)
//   POST /api/stage/<pc>/mode          X-Host-Key {mode:'share'|'room'} -> {ok}   (S29: the Mac's Room screen mode; the knock answer carries it so the page knows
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
//   POST /api/stage/link               410 {error:'gone'}: presenting links were removed (2026-12-16)
//
// handle() returns { status, body } or { stream: {...} } (app.js hands that to subscribe()).

const crypto = require('node:crypto');
const R = require('./rules');
const S = require('./stage-rules');
const { hashKey, sameHash } = require('./core');
const { findTeamSession } = require('./team');
const { sessionKey } = require('./ledger-rules');

const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });

// roomState(code) -> the live-truth room state of that room (cohost.js owns it); onHostCall(code, now) hears a call with the host key (the Mac is there).
function makeStage({ randomBytes = crypto.randomBytes, setInterval: setIv = setInterval, sseHeartbeatMs = 5000, startSeq = Date.now(), roomState = () => null, onHostCall = null } = {}) {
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
  }
  // The hop device (one per room): same shape as the presenter's slot, its own token.
  function dropHop(state, now, { tell = true, reason = 'replaced' } = {}) {
    if (tell) endStreams(state, 'hop', { say: frame(byeItem(state, now, reason, 'hop')) });
    state.hopHash = null;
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
  function extend(st, now) { st.expiresAt = Math.max(st.expiresAt, now + R.SESSION_TTL_MS); }
  function hostConnected(st) { for (const e of st.streams) if (e.role === 'host') return true; return false; }
  function sweep(now) {
    for (const st of [...sessions.values()]) {
      if (hostConnected(st)) extend(st, now);
      if (st.expiresAt <= now) destroy(st, now); else sweepKnocks(st, now);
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
    const pendingKnock = (i) => i.type === 'knock' && state.knocks.get(i.data.id) && state.knocks.get(i.data.id).state === 'pending';
    state.box.items = state.box.items.filter((i) => pendingKnock(i) || !(i.to === role || (i.to === 'host' && S.fromOf(i) === role)));
  }
  // The Mac left Stage: the room closes, so nobody stays allowed and no knock waits (S12.5).
  function closeRoom(code, now = Date.now(), reason = 'closed') {
    const st = sessions.get(R.normalizeCode(code));
    if (st) destroy(st, now, true, reason === 'rotated' ? 'rotated' : 'closed');
  }

  // "New code": the same room under a new way in. The old code still reaches whoever is already let in (by their token) but
  // no longer takes a new knock.
  function rotate(oldCode, newCode) {
    const st = sessions.get(R.normalizeCode(oldCode));
    if (!st || !newCode) return;
    st.codes.add(newCode); st.presenterCode = newCode; sessions.set(newCode, st);
  }

  // The room state goes to the presenter and hop streams at once (SSE event `room`); an ended one is remembered for a day.
  const roomFrame = (st) => 'event: room\ndata: ' + JSON.stringify(st) + '\n\n';
  function pushRoom(code, st) {
    const c = R.normalizeCode(code);
    const state = c && sessions.get(c);
    if (st && st.ended) {
      endedStates.set(c, { at: Date.now(), state: st });
      for (const k of endedStates.keys()) { if (Date.now() - endedStates.get(k).at > 24 * 3600 * 1000) endedStates.delete(k); }
    }
    if (!state) return;
    for (const e of state.streams) if (e.role !== 'host') { try { e.res.write(roomFrame(st)); } catch (_) { /* gone */ } }
  }
  function push(state, item, now) {
    const it = S.pushSignal(state.box, item, now);
    for (const e of state.streams) if (e.role === item.to) { try { e.res.write(frame(it)); } catch (_) { /* gone */ } }
    return it;
  }

  function live(code, now, hostKey) {
    const c = R.normalizeCode(code);
    const st = c && sessions.get(c);
    if (!st) return null;
    if (hostKey !== undefined && hostOk(st, hostKey) && onHostCall) { try { onHostCall(c, now); } catch (_) { /* never fails a call */ } }
    if (hostConnected(st) || (hostKey !== undefined && hostOk(st, hostKey))) extend(st, now);
    if (st.expiresAt <= now) { destroy(st, now); return null; }
    sweepKnocks(st, now);
    return st;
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

  async function handle({ method, path, headers = {}, query = {}, body, store, now = Date.now(), ip = 'unknown', limits = null }) {
    const parts = String(path || '/').replace(/^\/api\/stage(?=\/|$)/, '').split('/').filter(Boolean).map((p) => { try { return decodeURIComponent(p); } catch (_) { return ''; } });
    const [a, b] = parts;
    if (sessions.size > S.MAX_SESSIONS / 2) sweep(now);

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
      if (old && body && body.resume === true) { extend(old, now); if (mode0) old.roomMode = mode0; return out(200, { presenterCode: old.presenterCode, existed: true }); }
      if (old) destroy(old, now);
      else if (sessions.size >= S.MAX_SESSIONS) return err(503, 'try again');
      const state = {
        sessionCode: code, presenterCode: code, expiresAt: Number(session.expires_at), hostHash: session.host_key_hash,
        key: sessionKey(session), codes: new Set([code]), slots: Object.fromEntries(S.PRESENTER_ROLES.map((r) => [r, null])), hopHash: null, box: { ...S.newMailbox(), seq: seqFor(code) }, streams: new Set(), knocks: new Map(), roomMode: mode0,
      };
      sessions.set(code, state);
      endedStates.delete(code);
      return out(200, { presenterCode: code, existed: false });
    }

    if (a === 'join' && parts.length === 1 && method === 'POST') {
      if (limits && !limits.allow('join', ip, now)) return err(429, 'Slow down a little, then try again.');
      if (guessed(limits, ip, now)) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      const st = live(body && body.presenterCode, now);
      if (!st) { if (!(await known(store, body && body.presenterCode))) missed(limits, ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage, Presentation).'); }
      // A reload with the allowed token resumes without knocking (S12.14), even under a code that has since been replaced.
      const kind = S.cleanKind(body && body.kind);
      const had = body && body.presenterToken;
      const resumeRole = typeof had === 'string' && had ? tokenRole(st, kind, had) : null;
      const resumes = !!resumeRole;
      if (!resumes && st.presenterCode !== R.normalizeCode(body && body.presenterCode)) { missed(limits, ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage, Presentation).'); }
      if (resumes) {
        clearMailbox(st, resumeRole);
        push(st, { to: 'host', type: 'joined', data: {}, from: resumeRole }, now);
        return out(200, { presenterToken: had, mode: st.roomMode || null });
      }
      // A presenter must say who they are (S12.11a); the hop device is a screen, not a person, and may knock without one.
      if (kind === 'presenter' && !S.cleanName(body && body.name)) return err(400, 'name_required');
      // Anyone else knocks: the token is pending and opens nothing until the host allows it (S12.11).
      if (pendingCount(st) >= S.MAX_PENDING_KNOCKS) return err(429, 'The host already has people waiting. Try again in a minute.');
      const token = randomBytes(32).toString('hex');
      const id = randomBytes(8).toString('hex');
      const label = S.knockLabel(body && body.name, headers['user-agent']);
      // The page's own words for its browser ("Chrome 131 on macOS") and that it can present; old pages send neither.
      const browser = S.cleanBrowser(body && body.browser);
      const canPresent = !!(body && body.canPresent === true);
      st.knocks.set(id, { id, label, browser, canPresent, kind, tokenHash: hashKey(token), at: now, state: 'pending' });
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
      if (!st) { if (!(await known(store, a))) missed(limits, ip, now); return err(404, 'not found'); }

      if (b === 'state' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        return out(200, roomState(R.normalizeCode(a)) || { host: 'live', ended: false, recording: 'off', takeNo: null, takes: 0, pausedTotalMs: 0, startedAt: null, pausedAt: null, now });
      }

      if (b === 'knock' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const t = query.t;
        const h = typeof t === 'string' && t ? hashKey(t) : null;
        const k = h && [...st.knocks.values()].find((x) => sameHash(h, x.tokenHash));
        if (!k) return err(403, 'forbidden');
        // An allowed knock is only "allowed" while its token is THE presenter token; a replaced presenter is out.
        const current = k.kind === 'hop' ? st.hopHash : st.slots[k.role || 'presenter'];
        const state = k.state === 'allowed' && current !== k.tokenHash ? 'expired' : k.state;
        return out(200, { state, mode: st.roomMode || null });
      }

      // The Room screen mode before any knock (the present page decides whether it needs a window of its own). Only "share" or "room".
      if (b === 'mode' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        return out(200, { mode: st.roomMode || null });
      }

      if (b === 'mode' && method === 'POST') {
        if (!hostOk(st, headers['x-host-key'])) return err(403, 'forbidden');
        const m = S.cleanMode(body && body.mode);
        if (!m) return err(400, 'mode must be share or room');
        st.roomMode = m;
        return out(200, { ok: true });
      }

      if (b === 'admit' && method === 'POST') {
        if (!hostOk(st, headers['x-host-key'])) return err(403, 'forbidden');
        const k = body && typeof body.id === 'string' ? st.knocks.get(body.id) : null;
        if (!k || k.state !== 'pending') return err(404, 'not found');
        const said = S.cleanMode(body.mode); if (said) st.roomMode = said;
        let role = 'presenter';
        if (body.slot !== undefined && k.kind !== 'hop') {
          role = S.presenterRole(body.slot);
          if (!role) return err(400, 'slot must be 1 to 4');
        }
        if (body.allow === true && k.kind === 'hop') {
          // One hop device per room: the one in is told `replaced` ("Another hop device took over") and its token dies.
          if (st.hopHash) dropHop(st, now);
          st.hopHash = k.tokenHash;
          k.state = 'allowed'; k.at = now;
          clearMailbox(st, 'hop');
          push(st, { to: 'host', type: 'joined', data: {}, from: 'hop' }, now);
        } else if (body.allow === true) {
          if (st.slots[role]) dropPresenter(st, now, { role });        // that slot's old presenter hears `bye` `replaced`; other slots stay
          st.slots[role] = k.tokenHash; byToken.set(k.tokenHash, st);
          k.state = 'allowed'; k.role = role; k.at = now;
          clearMailbox(st, role);
          push(st, { to: 'host', type: 'joined', data: {}, from: role }, now);
        } else { k.state = 'declined'; k.at = now; }
        return out(200, { ok: true });
      }

      if (b === 'kick' && method === 'POST') {
        if (!hostOk(st, headers['x-host-key'])) return err(403, 'forbidden');
        const reason = body && S.KICK_REASONS.includes(body.reason) ? body.reason : 'removed';
        if (body && body.role === 'hop') {
          const hadHop = !!st.hopHash;
          if (hadHop) {
            const dead = st.hopHash;
            dropHop(st, now, { reason });
            for (const k of st.knocks.values()) if (k.tokenHash === dead) { k.state = 'expired'; k.at = now; }
            clearMailbox(st, 'hop');
          }
          return out(200, { ok: true, removed: hadHop });
        }
        const role = body && body.role !== undefined && body.role !== null ? body.role : 'presenter';
        if (!S.isPresenterRole(role)) return err(400, 'bad role');
        const had = !!st.slots[role];
        if (had) {
          const dead = st.slots[role];
          dropPresenter(st, now, { reason, role });   // bye with the reason; token cleared, so the same token knocks again from scratch
          for (const k of st.knocks.values()) if (k.tokenHash === dead) { k.state = 'expired'; k.at = now; }
          clearMailbox(st, role);
        }
        return out(200, { ok: true, removed: had });
      }

      if (b === 'signal' && method === 'POST') {
        const from = authRole(st, headers, query, null);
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
        const actual = authRole(st, headers, query, role);
        if (!actual) return err(403, 'forbidden');
        role = actual;
        const after = S.parseAfter(query, headers);
        if (b === 'stream') return { status: 200, body: null, stream: { state: st, role, after, token: S.isPresenterRole(role) ? st.slots[role] : role === 'hop' ? st.hopHash : null } };
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        S.pruneMailbox(st.box, now);
        const items = S.signalsAfter(st.box, role, after, now).map((i) => ({ seq: i.seq, to: i.to, type: i.type, data: i.data, ...(i.from ? { from: i.from } : {}) }));
        return out(200, { signals: items, last: st.box.seq });
      }
    }
    return err(404, 'not found');
  }

  // Server-Sent Events for a role. Caps: 2 streams per role per session (a newer one replaces the oldest),
  // 8 per IP, 1000 in all. Returns false when refused.
  function subscribe(res, { state, role, after = 0 }, { ip = 'unknown', now = Date.now() } = {}) {
    if (streamTotal >= S.MAX_STREAMS_TOTAL || (perIp.get(ip) || 0) >= S.MAX_STREAMS_PER_IP) return false;
    const same = [...state.streams].filter((e) => e.role === role);
    while (same.length >= S.STREAMS_PER_ROLE) { const o = same.shift(); o.drop(); try { o.res.end(); } catch (_) { /* gone */ } }
    const entry = { res, role, ip, drop: null };
    // A comment for every stream; a browser's EventSource never sees one, so the presenter and hop pages also get a named `ping` they watch.
    const beat = setIv(() => { try { res.write(role === 'host' ? ': keep-alive\n\n' : ': keep-alive\n\nevent: ping\ndata: ' + JSON.stringify({ t: Date.now() }) + '\n\n'); } catch (_) { /* gone */ } }, sseHeartbeatMs);
    if (beat.unref) beat.unref();
    entry.drop = () => {
      clearInterval(beat);
      if (!state.streams.delete(entry)) return;
      streamTotal--; const n = (perIp.get(ip) || 1) - 1; if (n > 0) perIp.set(ip, n); else perIp.delete(ip);
    };
    state.streams.add(entry); streamTotal++; perIp.set(ip, (perIp.get(ip) || 0) + 1);
    res.on('close', entry.drop);
    // What this side has not seen yet.
    if (role !== 'host') { const rs = roomState(state.sessionCode); if (rs) res.write(roomFrame(rs)); }
    for (const it of S.signalsAfter(state.box, role, after, now)) res.write(frame(it));
    return true;
  }

  // A signed-in presenter whose email is on a presenter invite (crew-signin-only.md; plans.js has matched the account to the invite on a live plan bound to
  // this room, key = the session key). They are let in the way an allowed knock is: a slot, a token, and a knock record already `allowed`, so the page's
  // reload (GET .../knock?t=) and rejoin (POST /join with the token) work exactly as after Allow. The host hears `joined` from that slot. No code, no knock.
  // The same account again takes over its own slot (the older device hears `bye` `replaced`, as when a second presenter takes a slot); with every slot held by
  // other people it is a 409. -> {ok:true, code, presenterCode, presenterToken, mode, slot, role:'presenter'} | {ok:false, status, error}
  function admitInvited({ key, user, now = Date.now() }) {
    const st = key ? [...sessions.values()].find((s) => s.key === key) : null;
    if (!st || !live(st.sessionCode, now)) return { ok: false, status: 409, error: 'This session is not open for presenters yet. Check that Greenroom is running it.' };
    if (!user || !user.userId) return { ok: false, status: 401, error: 'Sign in first.' };
    let role = S.PRESENTER_ROLES.find((r) => st.slots[r] && st.slotUser && st.slotUser[r] === user.userId) || null;
    if (!role) role = S.PRESENTER_ROLES.find((r) => !st.slots[r]) || null;
    if (!role) return { ok: false, status: 409, error: 'The stage already has ' + S.MAX_PRESENTERS + ' presenters.' };
    if (st.slots[role]) dropPresenter(st, now, { role });
    const token = randomBytes(32).toString('hex');
    const id = randomBytes(8).toString('hex');
    const tokenHash = hashKey(token);
    st.slots[role] = tokenHash; byToken.set(tokenHash, st);
    (st.slotUser || (st.slotUser = {}))[role] = user.userId;
    st.knocks.set(id, { id, label: S.knockLabel(user.name || user.email, ''), browser: '', canPresent: false, kind: 'presenter', tokenHash, at: now, state: 'allowed', role, invited: true });
    clearMailbox(st, role);
    push(st, { to: 'host', type: 'joined', data: {}, from: role }, now);
    return { ok: true, code: st.presenterCode, presenterCode: st.presenterCode, presenterToken: token, mode: st.roomMode || null, slot: S.slotNumber(role), role: 'presenter' };
  }
  // The code of the room with this session key, when it is open here ('' when not): the wrong-email answer offers a knock with it (presenter invites only).
  function codeOfKey(key, now = Date.now()) { const st = key ? [...sessions.values()].find((s) => s.key === key) : null; return st && st.expiresAt > now ? st.presenterCode : ''; }

  const timer = setIv(() => sweep(Date.now()), 15000);
  if (timer.unref) timer.unref();
  return { handle, subscribe, sweep, closeRoom, rotate, pushRoom, admitInvited, codeOfKey, stats: () => ({ sessions: sessions.size, streams: streamTotal }) };
}

module.exports = { makeStage };
