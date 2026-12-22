'use strict';
// Routing and decisions, with the Data Store behind an injected `store` so the
// whole thing runs in node:test with an in-memory fake.
//
//   handle({ method, path, headers, query, body, store, now, randomBytes, notify })
//     -> { status, body }
//
// Routes (all under /api/questions; the prefix is optional here):
//   POST /session                          {title?}              -> {code, hostKey, teamCode}
//   GET  /code/:code                                             -> {kind: 'audience'|'presenter'}  (what a typed code is for; the team code is now the PRESENTER code: crew-signin-only.md. Clients still accept 'team' for one release)
//   GET  /session/:code                                          -> {title, open}
//   POST /session/:code/question           {text, name?, deviceId}
//   GET  /session/:code/public                                   -> {questions}
//   POST /question/:id/vote                {deviceId}            (only while everyoneSees)
//   POST /question/:id/unvote              {deviceId}
//   GET  /session/:code/public?deviceId=   -> {open, everyoneSees, questions}: private by default (own questions + their replies)
//   host (X-Host-Key):
//   GET  /session/:code/questions?since=<iso>                    -> {questions}
//   POST /question/:id/status              {status}
//   POST /question/:id/reply               {text}                (private reply to the asker; empty takes it back)
//   POST /question/:id/edit                {text}                (new words for the question; cleaned like asking, empty refused)
//   POST /session/:code/team-code                               -> {teamCode, previous}  (New code: same session)
//   POST /session/:code/settings           {everyoneSees: bool}
//   POST /session/:code/open                                     -> {open, openedAt}  (a new empty visit; S12.7)
//   POST /session/:code/close              {end?: true, reason?} (end: both codes die)
//   GET  /session/:code/stream  (SSE; host=true when X-Host-Key is right)
//   POST /:code/react  {emoji, device}                            (audience reaction; also /session/:code/react; reactions.js)
//   POST /session/:code/title  {title}                            (host key: the session's name, 1 to 80 characters)
//   GET /session/:code and /public also answer {title, reactions: {enabled, emoji: [5]}}

const crypto = require('node:crypto');
const R = require('./rules');
const { SESSION_QUESTION_CAP } = require('./limits');
const { findTeamSession } = require('./team');

// A client id for a ledger event: short enough for its column.
const evCid = (c) => (c.length <= 60 ? c : 'h:' + crypto.createHash('sha1').update(c).digest('hex').slice(0, 40));
const hashKey = (k) => crypto.createHash('sha256').update(String(k)).digest('hex');

const { sameHash } = require('./sealing');

const { questionKindFor: ledgerKind } = require('./ledger-rules');

const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });

function shape(q) {
  return { id: q.id, text: q.text, name: q.name, votes: q.votes, status: q.status, created: new Date(q.created).toISOString() };
}
// The host's and co-hosts' rows also carry the private reply.
const hostShape = (q) => ({ ...shape(q), reply: q.reply || '' });

// Who on the crew added a question (crew-catalyst-sync.md K8): {id, name, role}, kept in memory per store (the Data Store has no
// column for it; the question's device id `crew-<id>` is what persists). Only trusted calls (a crew call whose role was checked) set it.
const authorsOf = new WeakMap();
const MAX_AUTHORS = 2000;
function cleanAuthor(a) {
  if (!a || typeof a !== 'object') return null;
  const id = typeof a.id === 'string' ? a.id.slice(0, 64) : '';
  const name = typeof a.name === 'string' ? a.name.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 40) : '';
  if (!id || !name) return null;
  return { id, name, role: a.role === 'operator' ? 'operator' : 'moderator' };
}
function rememberAuthor(store, questionId, author) {
  if (!author) return;
  let m = authorsOf.get(store);
  if (!m) { m = new Map(); authorsOf.set(store, m); }
  m.set(String(questionId), author);
  while (m.size > MAX_AUTHORS) m.delete(m.keys().next().value);
}
const withAuthor = (store) => (q) => { const a = (authorsOf.get(store) || new Map()).get(String(q.id)); return a ? { ...hostShape(q), author: a } : hostShape(q); };

// The newest 300 plus everything on screen and the top 100 by votes, so a flood
// of new questions cannot push the ones that matter out of the list.
async function listWithFeatured(store, session, since) {
  const code = session.code, opened = R.openedAt(session);
  const recent = await store.listQuestions(code, since, opened);
  if (since != null || !store.listFeatured) return recent;
  const seen = new Set(recent.map((q) => q.id));
  return recent.concat((await store.listFeatured(code, opened)).filter((q) => !seen.has(q.id)));
}

// The session row, from the in-memory cache when there is one (it is dropped on every change to the row).
async function sessionRow(store, cache, c) {
  const hit = cache && cache.session(c);
  if (hit) return hit;
  const s = await store.getSession(c);
  if (s && cache) cache.putSession(c, s);
  return s;
}

async function liveSession(store, code, now, cache) {
  const c = R.normalizeCode(code);
  if (!c) return null;
  const s = await sessionRow(store, cache, c);
  return R.isExpired(s, now) ? null : s;
}

// A session found by its audience code, live or not: `ended` is a session that exists but is over (ended or expired). Its
// code is a code someone really had, so a page that still holds it is not guessing (it never counts as a wrong code).
async function findSession(store, code, now, cache) {
  const c = R.normalizeCode(code);
  if (!c) return { session: null, ended: false };
  const s = await sessionRow(store, cache, c);
  if (!s) return { session: null, ended: false };
  return R.isExpired(s, now) ? { session: null, ended: true } : { session: s, ended: false };
}
const gone = (ended) => ended ? out(404, { error: 'This session has ended.', ended: true }) : err(404, 'not found');
const TOO_MANY = 'Too many wrong codes. Wait a minute, then try again.';

// `trusted` is set only by code in this process (a crew call the server already checked the role of), never from a request.
function hostOk(session, headers, trusted = false) {
  if (trusted === true) return true;
  const key = headers['x-host-key'];
  return typeof key === 'string' && key.length > 0 && sameHash(hashKey(key), session.host_key_hash);
}

async function handle({ method, path, headers = {}, query = {}, body, store, now = Date.now(), randomBytes = crypto.randomBytes, notify = () => {}, ip = 'unknown', limits = null, cache = null, trusted = false, reactions = null, onQuestion = null, onCounts = null, hint = null, actor = null, qcid = '', gate = null, roomOf = null }) {
  const parts = String(path || '/').replace(/^\/api\/questions(?=\/|$)/, '').split('/').filter(Boolean).map(decodeURIComponent);
  // POST /api/questions/<code>/react is the audience's short form of /session/<code>/react.
  if (parts.length === 2 && parts[1] === 'react' && /^[0-9]{6}$/.test(parts[0])) parts.unshift('session');
  const [a, b, c] = parts;
  // Every change bumps the session's version (SSE events carry it) and nudges the listeners. A change to the session row
  // itself drops the cached copy; the next read rebuilds it from the Data Store.
  // Tell this instance's listeners, and the other instances (the hint: fanout.js part `q`, so their /public and open/closed are read again).
  const ping = (code) => { notify(code); if (hint) { try { hint(code, 'q', cache ? cache.version(code) : undefined); } catch (_) { /* a hint only */ } } };
  const changed = (code, rowChanged) => { if (cache) { if (rowChanged) cache.drop(code); else cache.bump(code); } ping(code); if (onCounts) { try { onCounts(code); } catch (_) { /* a hint only */ } } };

  // POST /session
  if (a === 'session' && parts.length === 1 && method === 'POST') {
    // With `teamCode: true` (the current app): two different codes (S9.14), the audience's for questions only and the team's for
    // presenters and co-hosts only, private by default, closed until Start Session opens it. Without it (an older app, which
    // ignores teamCode and opens every room with the one code it has): one code for everything, everyone sees, open at once,
    // and the old 90-day lifetime.
    const taken = async (x) => !!(await store.getSession(x)) || !!(await findTeamSession(store, x));
    const two = !!(body && body.teamCode === true);
    let code = null, teamCode = null;
    for (let i = 0; i < 8 && !code; i++) { const t = R.makeCode(randomBytes); if (!(await taken(t))) code = t; }
    if (two) for (let i = 0; i < 8 && !teamCode; i++) { const t = R.makeCode(randomBytes); if (t !== code && !(await taken(t))) teamCode = t; }
    if (!code || (two && !teamCode)) return err(503, 'try again');
    const hostKey = randomBytes(32).toString('hex');
    const row = { code, host_key_hash: hashKey(hostKey), title: R.cleanTitle(body && body.title), opened_ms: now };
    const stored = await store.createSession(two
      ? { ...row, team_code: teamCode, everyone_sees: false, is_open: false, expires_at: now + R.SESSION_TTL_MS }
      : { ...row, everyone_sees: true, is_open: true, expires_at: now + R.LEGACY_TTL_MS });
    // The store could not keep the new columns yet (they are added by hand): the one code does both jobs, as before.
    if (!two || stored === false) teamCode = code;
    return out(201, { code, hostKey, teamCode });
  }

  // What a typed code is for (the home page routes by it): the audience's opens Ask, the presenter's (the old team code) opens Present.
  if (a === 'code' && b && parts.length === 2 && method === 'GET') {
    if (limits && limits.blocked(ip, now)) return err(429, TOO_MANY);
    const typed = R.normalizeCode(b);
    const asked = typed ? await findSession(store, typed, now) : { session: null, ended: false };
    if (asked.session) return out(200, { kind: 'audience' });
    const team = typed && await findTeamSession(store, typed);
    if (team && !R.isExpired(team, now)) return out(200, { kind: 'presenter' });
    if (asked.ended || team) return gone(true);
    if (limits) limits.miss(ip, now);
    return err(404, 'not found');
  }

  if (a === 'session' && b) {
    // Too many wrong codes refuses the IP before any lookup, except a request that carries a host key: that one is looked up,
    // and goes on only if the key is right (the host's own Mac is never locked out by someone else's guesses).
    const blocked = !!(limits && limits.blocked(ip, now));
    if (blocked && typeof headers['x-host-key'] !== 'string') return err(429, TOO_MANY);
    const { session, ended } = await findSession(store, b, now, cache);
    if (blocked && !(session && hostOk(session, headers, trusted))) return err(429, TOO_MANY);
    if (!session) {
      if (!ended && limits) limits.miss(ip, now);   // an unknown code is a guess; a session that has ended is not
      return gone(ended);
    }

    if (parts.length === 2 && method === 'GET') {
      return out(200, { title: session.title || '', open: !!session.is_open, ...(reactions ? { reactions: reactions.config(session.code, session) } : {}) });
    }
    if (c === 'react' && method === 'POST') {
      if (!reactions) return err(404, 'not found');
      return reactions.react({ session, body, store, ip, limits, now });
    }
    if (c === 'public' && method === 'GET') {
      // A closed room shows nothing: the page says it is not taking questions (S12.2).
      const everyone = !!session.everyone_sees;
      const device = R.isValidDeviceId(query.deviceId) ? query.deviceId : null;
      const all = !session.is_open ? [] : cache
        ? await cache.questions(session.code, async () => (await listWithFeatured(store, session, null)).filter((q) => R.inVisit(q, session)))
        : (await listWithFeatured(store, session, null)).filter((q) => R.inVisit(q, session));
      const qs = all.filter((q) => q.status !== 'hidden');
      // Private by default (S9.11): without the setting a device sees only its own questions. A reply is only ever sent to its asker.
      const rows = R.publicView(qs, device, everyone).sort((x, y) => R.publicOrder(x.q, y.q))
        .map(({ q, mine }) => ({ ...shape(q), mine, ...(mine && q.reply ? { reply: q.reply } : {}) }));
      return out(200, { open: !!session.is_open, everyoneSees: everyone, title: session.title || '', ...(reactions ? { reactions: reactions.config(session.code, session) } : {}), ...(roomOf ? { room: roomOf(session.code) } : {}), ...(cache ? { v: cache.version(session.code) } : {}), questions: rows });
    }
    if (c === 'question' && method === 'POST') {
      if (!session.is_open) return err(409, 'This session is closed.');
      const v = R.validateQuestion(body);
      // LS5: the same words from the same device within 2 minutes is the same question (an answer that got lost, a second tap). From the
      // stored rows, so it holds after a restart; before the gate, so a retry is not told "not recording" about a question already taken.
      if (v.ok && (cache || store.listQuestions)) {
        const load = async () => (await listWithFeatured(store, session, null)).filter((q) => R.inVisit(q, session));
        const same = (cache ? await cache.questions(session.code, load) : await load()).find((q) => q.device_id === v.deviceId && q.text === v.text && now - q.created <= R.LIMITS.sameQuestionMs);
        if (same) return out(201, { id: same.id });
      }
      // Live truth (LT10): a question only while a take runs and the host is there. `gate` answers null (open), {phase}, or {unavailable} (LS10).
      if (gate) { const g = await gate({ session, store, now }); if (g) return g.unavailable ? err(503, 'Try again in a moment.') : out(409, { error: 'not_recording', phase: g.phase }); }
      if (!v.ok) return err(400, v.error);
      const recent = await store.countRecentQuestions(v.deviceId, now - R.LIMITS.windowMs);
      if (!R.rateAllowed('question', recent)) return err(429, 'Slow down a little, then try again.');
      if (limits && !(limits.allowDevice(ip, v.deviceId, now) && limits.allow('question', ip, now))) return err(429, 'Slow down a little, then try again.');
      if (store.countSessionQuestions && (await store.countSessionQuestions(session.code, R.openedAt(session))) >= SESSION_QUESTION_CAP) return err(429, 'This session has reached its question limit.');
      const id = await store.insertQuestion({
        session_code: session.code, text: v.text, name: v.name, votes: 0, status: 'new', device_id: v.deviceId, created: now,
      });
      if (cache) cache.addQuestion(session.code, { id, session_code: session.code, text: v.text, name: v.name, votes: 0, status: 'new', device_id: v.deviceId, created: now, reply: '' });
      const author = trusted === true ? cleanAuthor(body && body.author) : null;
      if (trusted === true) rememberAuthor(store, id, author);
      ping(session.code);
      // The ledger records that it was asked (a failure there never fails the question): not waited for, the asker is not kept.
      if (onQuestion) Promise.resolve(onQuestion({ session, store, now, kind: 'question', qid: id, text: v.text, name: v.name, by: author || { id: 'audience', name: v.name || '', role: 'audience' }, cid: 'qa:' + id })).catch(() => {});
      return out(201, { id });
    }
    if (c === 'stream' && method === 'GET') {
      // app.js turns this into a Server-Sent Events response.
      return { status: 200, body: null, stream: { code: session.code, host: hostOk(session, headers, trusted) } };
    }
    if (c === 'questions' && method === 'GET') {
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      // The Mac reads this while it is alive: that keeps the session from expiring (an abandoned one ends by itself).
      if (store.extendSession && Number(session.expires_at) - now < R.SESSION_TTL_MS - R.TOUCH_EVERY_MS) { await store.extendSession(session.code, now + R.SESSION_TTL_MS); if (cache) cache.drop(session.code); }
      const since = R.parseSince(query.since);
      const qs = (await listWithFeatured(store, session, since)).filter((q) => R.inVisit(q, session));
      return out(200, { open: !!session.is_open, everyoneSees: !!session.everyone_sees, teamCode: session.team_code || null, questions: qs.sort((x, y) => x.created - y.created).map(withAuthor(store)) });
    }
    if (c === 'team-code' && method === 'POST') {
      // "New code": a new way in for presenters and co-hosts, on the SAME session. Who is already in stays (app.js re-keys the rooms).
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      const previous = session.team_code || session.code;
      let fresh = null;
      for (let i = 0; i < 8 && !fresh; i++) {
        const t = R.makeCode(randomBytes);
        if (t !== session.code && t !== previous && !(await store.getSession(t)) && !(await findTeamSession(store, t))) fresh = t;
      }
      if (!fresh) return err(503, 'try again');
      try { await store.setTeamCode(session.code, fresh); } catch (_) { return err(503, 'not available yet'); }
      if (cache) cache.drop(session.code);
      return out(200, { teamCode: fresh, previous });
    }
    if (c === 'settings' && method === 'POST') {
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      if (!body || typeof body.everyoneSees !== 'boolean') return err(400, 'bad request');
      try { await store.setEveryoneSees(session.code, body.everyoneSees); } catch (_) { return err(503, 'not available yet'); }
      changed(session.code, true);
      return out(200, { everyoneSees: body.everyoneSees });
    }
    if (c === 'title' && method === 'POST') {
      // The session's name (the host's own key, or a crew call the server already checked: cohost.js). 1 to 80 characters.
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      const v = R.validateCrewTitle(body && body.title);
      if (!v.ok) return err(400, v.error);
      try { await store.setTitle(session.code, v.title); } catch (_) { return err(503, 'not available yet'); }
      if (reactions) reactions.setTitle(session.code, v.title);
      changed(session.code, true);
      return out(200, { title: v.title });
    }
    if (c === 'open' && method === 'POST') {
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      // Never shortens: an older app's session keeps its 90 days.
      await store.openSession(session.code, now, Math.max(Number(session.expires_at), now + R.SESSION_TTL_MS));
      changed(session.code, true);
      return out(200, { open: true, openedAt: now });
    }
    if (c === 'close' && method === 'POST') {
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      await store.closeSession(session.code);
      // {end: true}: the Stage session is over, so both codes stop working at once (the next session makes fresh ones).
      if (body && body.end === true) await store.endSession(session.code, now);
      changed(session.code, true);
      return out(200, { open: false, teamCode: session.team_code || session.code });
    }
    return err(404, 'not found');
  }

  if (a === 'question' && b && R.isValidRowId(b) && (c === 'vote' || c === 'unvote' || c === 'status' || c === 'reply' || c === 'edit') && method === 'POST') {
    const hit = cache && cache.findQuestion(b);
    const q = hit ? hit.q : await store.getQuestion(b);
    const session = q && (await liveSession(store, q.session_code, now, cache));
    if (!q || !session || !R.inVisit(q, session)) return err(404, 'not found');

    if (c === 'status') {
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      const to = body && body.status;
      if (!R.nextStatusAllowed(q.status, to)) return err(400, 'bad status');
      const was = q.status;   // read before the write: a cached or fake row is the same object the write changes
      await store.setStatus(q.id, to);
      if (cache) cache.patchQuestion(session.code, q.id, { status: to });
      ping(session.code);
      // What changed goes on the ledger where it happened (the Mac and the crew both come through here). Nothing changed: nothing written.
      const kind = onQuestion ? ledgerKind(was, to) : null;
      if (kind) {
        const by = actor || { id: 'host', name: 'Host', role: 'host' };
        try { await onQuestion({ session, store, now, kind, qid: q.id, text: q.text, from: was, to, by, cid: evCid(qcid ? `${qcid}:${q.id}:${to}` : `qt:${q.id}:${was}>${to}:${now}`) }); } catch (_) { /* the ledger never fails the action */ }
      }
      return out(200, { id: q.id, status: to });
    }

    if (c === 'edit') {
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      const v = R.cleanEdit(body);
      if (!v.ok) return err(400, v.error);
      try { await store.setText(q.id, v.text); } catch (_) { return err(503, 'not available yet'); }
      if (cache) cache.patchQuestion(session.code, q.id, { text: v.text });
      ping(session.code);
      return out(200, { id: q.id, text: v.text });
    }

    if (c === 'reply') {
      if (!hostOk(session, headers, trusted)) return err(403, 'forbidden');
      const v = R.cleanReply(body);
      if (!v.ok) return err(400, v.error);
      try { await store.setReply(q.id, v.text); } catch (_) { return err(503, 'not available yet'); }
      if (cache) cache.patchQuestion(session.code, q.id, { reply: v.text });
      ping(session.code);
      return out(200, { id: q.id, reply: v.text });
    }

    if (!session.is_open) return err(409, 'This session is closed.');
    if (q.status === 'hidden') return err(404, 'not found');
    const deviceId = body && body.deviceId;
    if (!R.isValidDeviceId(deviceId)) return err(400, 'bad device id');
    if (limits && !limits.allowDevice(ip, deviceId, now)) return err(429, 'Slow down a little, then try again.');
    if (c === 'unvote') {
      // Taking a vote back: one vote per person per question, so this removes theirs (always allowed, whatever the setting).
      if (await store.hasVote(q.id, deviceId)) {
        await store.deleteVote(q.id, deviceId);
        const left = await store.countVotes(q.id);
        await store.setVotes(q.id, left);
        if (cache) cache.patchQuestion(session.code, q.id, { votes: left });
        ping(session.code);
        return out(200, { votes: left, voted: false });
      }
      return out(200, { votes: q.votes, voted: false });
    }
    if (!session.everyone_sees) return err(403, 'Voting is off.');
    if (await store.hasVote(q.id, deviceId)) return out(200, { votes: q.votes, voted: true });
    // With the cache the per-device vote limit is counted in memory (one instance); without it, in the Data Store.
    const recent = cache ? cache.voteCount(deviceId, now, R.LIMITS.windowMs, false) : await store.countRecentVotes(deviceId, now - R.LIMITS.windowMs);
    if (!R.rateAllowed('vote', recent)) return err(429, 'Slow down a little, then try again.');
    if (limits && !limits.allow('vote', ip, now)) return err(429, 'Slow down a little, then try again.');
    if (cache) cache.voteCount(deviceId, now, R.LIMITS.windowMs, true);
    await store.insertVote({ question_id: q.id, device_id: deviceId, created: now });
    const votes = await store.countVotes(q.id);
    await store.setVotes(q.id, votes);
    if (cache) cache.patchQuestion(session.code, q.id, { votes });
    ping(session.code);
    return out(200, { votes, voted: true });
  }

  return err(404, 'not found');
}

module.exports = { handle, hashKey, sameHash };
