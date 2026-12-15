'use strict';
// Stage presenter path (docs/specs/stage-webrtc.md): the introduction desk between the presenter's browser
// and the Mac. Everything here is in memory (signals are short-lived; a restart means both sides rejoin).
//
//   POST /api/stage/session            X-Host-Key, {code}            -> {presenterCode}   (again = rotate)
//   POST /api/stage/join               {presenterCode}               -> {presenterToken}  (one presenter at a time)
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

const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });

function makeStage({ randomBytes = crypto.randomBytes, probe = null, setInterval: setIv = setInterval, sseHeartbeatMs = 20000 } = {}) {
  const sessions = new Map();     // questions session code -> state
  const byPresenter = new Map();  // presenter code -> state
  const byToken = new Map();      // sha256(presenterToken) -> state
  const byMirror = new Map();     // mirror key -> state
  let streamTotal = 0;
  const perIp = new Map();

  // state: { sessionCode, presenterCode, expiresAt, hostHash, tokenHash, box, streams:Set<entry>, mirror:{key, origin}|null }

  function frame(item) { return S.sseFrame(item); }
  // Server-made bye: data.reason says why (the Mac's own bye has no reason): replaced (another presenter joined) or rotated (new code).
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
    dropPresenter(state, now, { tellPresenter: tell, reason });
    endStreams(state, 'host');
    sessions.delete(state.sessionCode);
    byPresenter.delete(state.presenterCode);
  }
  function sweep(now) {
    for (const st of [...sessions.values()]) if (st.expiresAt <= now) destroy(st, now);
  }

  function push(state, item, now) {
    const it = S.pushSignal(state.box, item, now);
    for (const e of state.streams) if (e.role === item.to) { try { e.res.write(frame(it)); } catch (_) { /* gone */ } }
    return it;
  }

  function live(code, now) {
    const c = R.normalizeCode(code);
    const st = c && byPresenter.get(c);
    if (!st) return null;
    if (st.expiresAt <= now) { destroy(st, now); return null; }
    return st;
  }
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
      const session = code && await store.getSession(code);
      if (!session || R.isExpired(session, now)) return err(404, 'not found');
      const key = headers['x-host-key'];
      if (typeof key !== 'string' || !key || !sameHash(hashKey(key), session.host_key_hash)) return err(403, 'forbidden');
      const old = sessions.get(code);
      if (old) destroy(old, now);
      else if (sessions.size >= S.MAX_SESSIONS) return err(503, 'try again');
      let presenterCode = null;
      for (let i = 0; i < 8 && !presenterCode; i++) {
        const c = R.makeCode(randomBytes);
        if (!byPresenter.has(c) && !(await store.getSession(c))) presenterCode = c;
      }
      if (!presenterCode) return err(503, 'try again');
      const state = {
        sessionCode: code, presenterCode, expiresAt: Number(session.expires_at), hostHash: session.host_key_hash,
        tokenHash: null, box: S.newMailbox(), streams: new Set(), mirror: null,
      };
      sessions.set(code, state); byPresenter.set(presenterCode, state);
      return out(200, { presenterCode });
    }

    if (a === 'join' && parts.length === 1 && method === 'POST') {
      if (limits && !limits.allow('join', ip, now)) return err(429, 'Slow down a little, then try again.');
      const st = live(body && body.presenterCode, now);
      if (!st) return err(404, 'That code is not valid. Check it in Greenroom (Stage, Presentation).');
      if (st.tokenHash) dropPresenter(st, now);          // the old presenter hears `bye`
      st.box.items = [];                                  // anything queued belongs to the old presenter
      const token = randomBytes(32).toString('hex');
      st.tokenHash = hashKey(token); byToken.set(st.tokenHash, st);
      push(st, { to: 'host', type: 'joined', data: {} }, now);
      return out(200, { presenterToken: token });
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
      const st = live(a, now);
      if (!st) return err(404, 'not found');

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

  const timer = setIv(() => sweep(Date.now()), 60000);
  if (timer.unref) timer.unref();
  return { handle, subscribe, mirrorFor, sweep, stats: () => ({ sessions: sessions.size, streams: streamTotal }) };
}

module.exports = { makeStage };
