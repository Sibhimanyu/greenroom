'use strict';
// Stage presenter path (docs/specs/stage-webrtc.md): the introduction desk between the presenter's browser
// and the Mac. Everything here is in memory (signals are short-lived; a restart means both sides rejoin).
//
//   POST /api/stage/session            X-Host-Key, {code}            -> {presenterCode}   (the presenter code IS the questions code, S12.10; again = reset)
//   POST /api/stage/join               {presenterCode, name?}        -> {knockId, presenterToken}  (token pending until the host allows)
//                                      {presenterCode, presenterToken} -> {presenterToken}  (rejoin with an allowed token)
//   GET  /api/stage/<pc>/knock?t=<token>                             -> {state: pending|allowed|declined|expired}
//   POST /api/stage/<pc>/admit         X-Host-Key {id, allow}        -> {ok}
//   POST /api/stage/<pc>/kick          X-Host-Key                    -> {ok, removed}   (the presenter hears `bye` `removed`; its token is dead, a reload must knock again)
//   POST /api/stage/<pc>/signal        {to,type,data}  X-Host-Key | X-Presenter-Token (browsers: ?t=)   -> {seq}
//   GET  /api/stage/<pc>/stream?role=host|presenter[&t=<token>][&after=<seq>]   SSE, event "signal"
//   GET  /api/stage/<pc>/signals?role=...&after=<seq>                            polling fallback
//   POST /api/stage/link               X-Presenter-Token (browsers: ?t=), {url}      -> probe answer (and a mirror at /m/)
//
// handle() returns { status, body } or { stream: {...} } (app.js hands that to subscribe()).

const crypto = require('node:crypto');
const R = require('./rules');
const S = require('./stage-rules');
const M = require('./mirror-rules');
const { hashKey, sameHash } = require('./core');
const { findTeamSession } = require('./team');

const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });

function makeStage({ randomBytes = crypto.randomBytes, probe = null, setInterval: setIv = setInterval, sseHeartbeatMs = 20000 } = {}) {
  const sessions = new Map();     // the one code (questions code = presenter code) -> state
  const byToken = new Map();      // sha256(presenterToken) -> state
  const byMirror = new Map();     // mirror key -> state
  // S12: one code per Mac, so a stage room can be made again under the same code. Its signal numbers carry on from
  // the last room's, so a host that remembers "after = 57" never misses the new room's first signals.
  const lastSeqByCode = new Map();
  function rememberSeq(code, seq) {
    lastSeqByCode.delete(code); lastSeqByCode.set(code, seq);
    while (lastSeqByCode.size > S.MAX_SESSIONS * 2) lastSeqByCode.delete(lastSeqByCode.keys().next().value);
  }
  let streamTotal = 0;
  const perIp = new Map();

  // state: { sessionCode, presenterCode, expiresAt, hostHash, tokenHash, box, streams:Set<entry>, mirror:{key, origin}|null,
  //          knocks: Map<id, {id, label, tokenHash, at, state}> }   (state: pending | allowed | declined | expired)

  function frame(item) { return S.sseFrame(item); }
  // Server-made bye: data.reason says why (the Mac's own bye has no reason): replaced (another presenter joined) rotated (new code) or removed (the host kicked it).
  function byeItem(state, now, reason) { return { seq: state.box.seq, to: 'presenter', type: 'bye', data: { reason }, at: now }; }

  function endStreams(state, role, { say = null } = {}) {
    for (const e of [...state.streams]) {
      if (e.role !== role) continue;
      if (say) { try { e.res.write(say); } catch (_) { /* gone */ } }
      e.drop(); try { e.res.end(); } catch (_) { /* gone */ }
    }
  }
  function dropPresenter(state, now, { tellPresenter = true, reason = 'replaced' } = {}) {
    if (tellPresenter) endStreams(state, 'presenter', { say: frame(byeItem(state, now, reason)) });
    if (state.tokenHash) byToken.delete(state.tokenHash);
    state.tokenHash = null;
    dropMirror(state);
  }
  function dropMirror(state) {
    if (state.mirror) byMirror.delete(state.mirror.key);
    state.mirror = null;
  }
  function destroy(state, now, tell = true, reason = 'rotated') {
    rememberSeq(state.sessionCode, state.box.seq);
    dropPresenter(state, now, { tellPresenter: tell, reason });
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
  function clearMailbox(state) {
    state.box.items = state.box.items.filter((i) => i.type === 'knock' && state.knocks.get(i.data.id) && state.knocks.get(i.data.id).state === 'pending');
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

  function push(state, item, now) {
    const it = S.pushSignal(state.box, item, now);
    for (const e of state.streams) if (e.role === item.to) { try { e.res.write(frame(it)); } catch (_) { /* gone */ } }
    return it;
  }

  function live(code, now, hostKey) {
    const c = R.normalizeCode(code);
    const st = c && sessions.get(c);
    if (!st) return null;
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
  function presenterOk(state, token) {
    return typeof token === 'string' && token.length > 0 && !!state.tokenHash && sameHash(hashKey(token), state.tokenHash);
  }
  function hostOk(state, key) {
    return typeof key === 'string' && key.length > 0 && sameHash(hashKey(key), state.hostHash);
  }
  // Which role the request proves it is, for a given wanted role (streams/polling) or inferred (signals).
  function authRole(state, headers, query, wanted) {
    const hk = headers['x-host-key'];
    const pt = headers['x-presenter-token'] || query.t;
    if ((!wanted || wanted === 'host') && hk !== undefined && hostOk(state, hk)) return 'host';
    if ((!wanted || wanted === 'presenter') && pt !== undefined && presenterOk(state, pt)) return 'presenter';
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
      if (old) destroy(old, now);
      else if (sessions.size >= S.MAX_SESSIONS) return err(503, 'try again');
      const state = {
        sessionCode: code, presenterCode: code, expiresAt: Number(session.expires_at), hostHash: session.host_key_hash,
        codes: new Set([code]), tokenHash: null, box: { ...S.newMailbox(), seq: lastSeqByCode.get(code) || 0 }, streams: new Set(), mirror: null, knocks: new Map(),
      };
      sessions.set(code, state);
      return out(200, { presenterCode: code });
    }

    if (a === 'join' && parts.length === 1 && method === 'POST') {
      if (limits && !limits.allow('join', ip, now)) return err(429, 'Slow down a little, then try again.');
      if (guessed(limits, ip, now)) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      const st = live(body && body.presenterCode, now);
      if (!st) { if (!(await known(store, body && body.presenterCode))) missed(limits, ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage, Presentation).'); }
      // A reload with the allowed token resumes without knocking (S12.14), even under a code that has since been replaced.
      const had = body && body.presenterToken;
      const resumes = typeof had === 'string' && had && presenterOk(st, had);
      if (!resumes && st.presenterCode !== R.normalizeCode(body && body.presenterCode)) { missed(limits, ip, now); return err(404, 'That code is not valid. Check it in Greenroom (Stage, Presentation).'); }
      if (resumes) {
        clearMailbox(st);
        push(st, { to: 'host', type: 'joined', data: {} }, now);
        return out(200, { presenterToken: had });
      }
      // Anyone else knocks: the token is pending and opens nothing until the host allows it (S12.11).
      if (pendingCount(st) >= S.MAX_PENDING_KNOCKS) return err(429, 'The host already has people waiting. Try again in a minute.');
      const token = randomBytes(32).toString('hex');
      const id = randomBytes(8).toString('hex');
      const label = S.knockLabel(body && body.name, headers['user-agent']);
      st.knocks.set(id, { id, label, tokenHash: hashKey(token), at: now, state: 'pending' });
      push(st, { to: 'host', type: 'knock', data: { id, label } }, now);
      return out(200, { knockId: id, presenterToken: token });
    }

    if (a === 'link' && parts.length === 1 && method === 'POST') {
      const token = headers['x-presenter-token'] || query.t;   // browsers send ?t= (a header would need a CORS preflight, which the gateway answers without CORS headers)
      const st = typeof token === 'string' && token ? byToken.get(hashKey(token)) : null;
      if (!st || st.expiresAt <= now || !presenterOk(st, token)) return err(403, 'forbidden');
      if (limits && !limits.allow('link', ip, now)) return err(429, 'Slow down a little, then try again.');
      const url = body && body.url;
      if (typeof url !== 'string' || url.length > 2000) return out(200, { mode: 'invalid', error: 'That does not look like a link.' });
      const answer = await (probe || require('./mirror').probeLink)(url, M.PRESENTER_ORIGIN);
      if (answer.mode !== 'mirror') return out(200, answer);
      dropMirror(st);
      const key = randomBytes(24).toString('hex');
      st.mirror = { key, origin: new URL(answer.origin) }; byMirror.set(key, st);
      return out(200, { mode: 'mirror', src: M.enterPathAndQuery(key, answer.target) });
    }

    if (a && b && parts.length === 2) {
      const hk = headers['x-host-key'];
      const st = live(a, now, hk);
      if (guessed(limits, ip, now, st, hk)) return err(429, 'Too many wrong codes. Wait a minute, then try again.');
      if (!st) { if (!(await known(store, a))) missed(limits, ip, now); return err(404, 'not found'); }

      if (b === 'knock' && method === 'GET') {
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const t = query.t;
        const h = typeof t === 'string' && t ? hashKey(t) : null;
        const k = h && [...st.knocks.values()].find((x) => sameHash(h, x.tokenHash));
        if (!k) return err(403, 'forbidden');
        // An allowed knock is only "allowed" while its token is THE presenter token; a replaced presenter is out.
        const state = k.state === 'allowed' && st.tokenHash !== k.tokenHash ? 'expired' : k.state;
        return out(200, { state });
      }

      if (b === 'admit' && method === 'POST') {
        if (!hostOk(st, headers['x-host-key'])) return err(403, 'forbidden');
        const k = body && typeof body.id === 'string' ? st.knocks.get(body.id) : null;
        if (!k || k.state !== 'pending') return err(404, 'not found');
        if (body.allow === true) {
          if (st.tokenHash) dropPresenter(st, now);        // the old presenter hears `bye` `replaced`
          st.tokenHash = k.tokenHash; byToken.set(k.tokenHash, st);
          k.state = 'allowed'; k.at = now;
          clearMailbox(st);
          push(st, { to: 'host', type: 'joined', data: {} }, now);
        } else { k.state = 'declined'; k.at = now; }
        return out(200, { ok: true });
      }

      if (b === 'kick' && method === 'POST') {
        if (!hostOk(st, headers['x-host-key'])) return err(403, 'forbidden');
        const had = !!st.tokenHash;
        if (had) {
          const dead = st.tokenHash;
          dropPresenter(st, now, { reason: 'removed' });   // bye `removed`; token cleared, so the same token knocks again from scratch
          for (const k of st.knocks.values()) if (k.tokenHash === dead) { k.state = 'expired'; k.at = now; }
          clearMailbox(st);
        }
        return out(200, { ok: true, removed: had });
      }

      if (b === 'signal' && method === 'POST') {
        const from = authRole(st, headers, query, null);
        if (!from) return err(403, 'forbidden');
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        const v = S.validateSignal(body, from);
        if (!v.ok) return err(400, v.error);
        const it = push(st, { to: v.to, type: v.type, data: v.data }, now);
        return out(200, { seq: it.seq });
      }

      if ((b === 'stream' || b === 'signals') && method === 'GET') {
        const role = query.role;
        if (!S.isRole(role)) return err(400, 'role must be host or presenter');
        if (!authRole(st, headers, query, role)) return err(403, 'forbidden');
        const after = S.parseAfter(query, headers);
        if (b === 'stream') return { status: 200, body: null, stream: { state: st, role, after, token: role === 'presenter' ? st.tokenHash : null } };
        if (limits && !limits.allow('signal', ip, now)) return err(429, 'Slow down a little, then try again.');
        S.pruneMailbox(st.box, now);
        const items = S.signalsAfter(st.box, role, after, now).map((i) => ({ seq: i.seq, to: i.to, type: i.type, data: i.data }));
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
    const beat = setIv(() => { try { res.write(': keep-alive\n\n'); } catch (_) { /* gone */ } }, sseHeartbeatMs);
    if (beat.unref) beat.unref();
    entry.drop = () => {
      clearInterval(beat);
      if (!state.streams.delete(entry)) return;
      streamTotal--; const n = (perIp.get(ip) || 1) - 1; if (n > 0) perIp.set(ip, n); else perIp.delete(ip);
    };
    state.streams.add(entry); streamTotal++; perIp.set(ip, (perIp.get(ip) || 0) + 1);
    res.on('close', entry.drop);
    // What this side has not seen yet.
    for (const it of S.signalsAfter(state.box, role, after, now)) res.write(frame(it));
    return true;
  }

  // The mirror a cookie key opens: { origin } or null.
  function mirrorFor(key, now = Date.now()) {
    const st = key && byMirror.get(key);
    if (!st || !st.mirror || st.expiresAt <= now) return null;
    return { origin: st.mirror.origin };
  }

  const timer = setIv(() => sweep(Date.now()), 15000);
  if (timer.unref) timer.unref();
  return { handle, subscribe, mirrorFor, sweep, closeRoom, rotate, stats: () => ({ sessions: sessions.size, streams: streamTotal }) };
}

module.exports = { makeStage };
