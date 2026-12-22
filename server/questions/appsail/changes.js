'use strict';
// The per-account change feed (one-truth plan B1), single instance: a version per (account, topic) that moves whenever something that account draws
// has changed, and a stream (SSE) or a JSON snapshot to learn it. Clients re-fetch a topic's endpoint when its version differs from the one they hold.
//   changed(emails[], topic, {ids})    set v[ak][topic] and tell the account's open streams (coalesced 250 ms per account)
//   forKey(sessionKey, topic, {ids})   the same for everyone who sees the session with that key (library row, shares, crew, plan invitees); audience cached 60 s
//   forRow(row, topic)                   the same for one library row (a section change on an ended session)
//   forCode(code, topic, {throttleMs}) the same by audience code, at most once per throttleMs (default 30 s) per code (question and note counts)
//   onWrite(table, id, kind, rowOrPatch)  libstore.js calls this after every Data Store write; resolved after the response, never throws
//   snapshot(email) -> {epoch, topics}    serve({req,res,email,ip}) -> bool   the SSE stream (false: a cap is full, say 429)    closeAll()
// A version is a number compared only for inequality (a clock skew between instances does no harm). `epoch` is the boot id: a new epoch means
// "re-fetch everything", which covers whatever a restart forgot.
// More than one instance (one-truth B1/B4 Phase 5), on when a shared liveCache is passed (`shared`): the same interface, three Cache keys behind it.
//   cj:<inst>  this instance's journal: its last 256 {n, ak, topic, t, v, ids}, written at most every 250 ms while something changed (TTL 1 h)
//   cv:<ak>    the account's topic -> version map, merged with max (TTL 24 h): a snapshot on ANY instance is local union cv:<ak>
//   ci:        the live instances, instanceId -> {at}, refreshed every 5 s, entries over 15 s old ignored
//   ce:        the deployment-wide epoch {epoch, base, deploy} (see adoptEpoch)
// Every 2 s an instance reads the OTHER live instances' journals (only while it has a local listener) and pushes entries newer than its cursor
// for accounts it holds streams for. liveCache.healthy() false: local only; clients fall back to the JSON poll and the 10-minute safety refresh.
const crypto = require('node:crypto');
const CR = require('./change-rules');
const { isSlow } = require('./sse-guard');

const MAX_STREAMS_PER_ACCOUNT = 6;
const MAX_STREAMS_PER_IP = 20;
const MAX_ACCOUNTS = 100000;   // memory guard: the oldest accounts' versions are dropped (their clients re-fetch on the next epoch or safety refresh)

function frame(event, data) { return `event: ${event}\ndata: ${JSON.stringify(data)}\n\n`; }

function makeChanges({ select = async () => [], now = Date.now, setTimeout: setT = setTimeout, clearTimeout: clearT = clearTimeout, setInterval: setI = setInterval, clearInterval: clearI = clearInterval, coalesceMs = 250, hbMs = 25000, maxStreamMs = 15 * 60 * 1000, keyCacheMs = 60000, epoch: epochIn = crypto.randomBytes(6).toString('hex'), liveCache = null, shared = false, instanceId = '', deployId = process.env.DEPLOY_ID || '', journalMs = 250, hbInstMs = 5000, pollMs = 2000, instTtlMs = 15000, journalMax = 256, warn = (m) => console.error(m) } = {}) {
  let epoch = epochIn;
  let bootV = now();             // the version of a topic that never moved: deployment-wide once ce: is read, so another instance agrees on it
  const multi = !!(shared && liveCache && instanceId);
  const journal = [];            // this instance's last journalMax changes
  let seq = 0, journalDirty = false, journalTimer = null, writing = false;
  const dirtyV = new Map();      // ak -> Map(topic -> v) not yet merged into cv:<ak>
  const cursors = new Map();     // other instance id -> highest journal n already applied
  let others = [];               // the other live instances, from the last ci: refresh
  let hbTimer = null, pollTimer = null, closedAll = false;
  const versions = new Map();    // ak -> Map(topic -> v)
  const streams = new Map();     // ak -> Set(stream)
  const perIp = new Map();       // ip -> count
  const pending = new Map();     // ak -> {timer, topics: Map(topic -> {v, ids:Set|null})}
  const keyCache = new Map();    // session key -> {at, emails, ids}
  const users = new Map();       // user id -> email, learned from sign-ins (the connection tables name a user id only)
  const jobs = new Set();        // writes being resolved (idle())
  const queue = [];
  let draining = false;

  const learn = (userId, email) => { if (userId && email) { users.set(String(userId), CR.normEmail(email)); if (users.size > 50000) users.delete(users.keys().next().value); } };
  const io = { select: (t, w) => select(t, w), knownEmail: (id) => users.get(String(id)) || '' };

  function bump(ak, topic) {
    let m = versions.get(ak);
    if (!m) { m = new Map(); versions.set(ak, m); if (versions.size > MAX_ACCOUNTS) versions.delete(versions.keys().next().value); }
    const v = Math.max(now(), (m.get(topic) || bootV) + 1);   // strictly more than before, so "changed" always differs even inside one millisecond
    m.set(topic, v);
    return v;
  }
  function flush(ak) {
    const p = pending.get(ak);
    if (!p) return;
    pending.delete(ak);
    clearT(p.timer);
    const set = streams.get(ak);
    if (!set) return;
    for (const [topic, e] of p.topics) for (const s of [...set]) s.send('change', { topic, v: e.v, ...(e.ids && e.ids.size ? { ids: [...e.ids] } : {}) });
  }
  // Tell the account's open streams (coalesced) that `topic` is now at version v.
  function notify(ak, topic, v, ids) {
    if (!streams.has(ak)) return;   // nobody listening: the version alone is enough for the next snapshot
    let p = pending.get(ak);
    if (!p) { p = { topics: new Map(), timer: null }; p.timer = setT(() => flush(ak), coalesceMs); if (p.timer && p.timer.unref) p.timer.unref(); pending.set(ak, p); }
    const have = p.topics.get(topic);
    // ids narrow a detail page's re-fetch; a change without ids (the whole list) wins over any ids merged before it.
    if (!have) p.topics.set(topic, { v, ids: ids && ids.length ? new Set(ids.map(String)) : null });
    else { have.v = v; if (!ids || !ids.length) have.ids = null; else if (have.ids) for (const i of ids) have.ids.add(String(i)); }
  }
  // Record a change in this instance's journal and the pending cv: merge (multi-instance only).
  function record(ak, topic, v, ids) {
    if (!multi) return;
    journal.push({ n: ++seq, ak, topic, t: now(), v, ...(ids && ids.length && ids.length <= 20 ? { ids: ids.map(String) } : {}) });
    if (journal.length > journalMax) journal.splice(0, journal.length - journalMax);
    let d = dirtyV.get(ak); if (!d) { d = new Map(); dirtyV.set(ak, d); }
    d.set(topic, v);
    journalDirty = true;
    if (!journalTimer && !closedAll) { journalTimer = setT(() => { journalTimer = null; writeJournal().catch(() => {}); }, journalMs); if (journalTimer && journalTimer.unref) journalTimer.unref(); }
  }
  function changed(emails, topic, { ids } = {}) {
    if (!CR.TOPICS.includes(topic)) return;
    const seen = new Set();
    for (const email of Array.isArray(emails) ? emails : [emails]) {
      const e = CR.normEmail(email);
      if (!e) continue;
      const ak = CR.akOf(e);
      if (seen.has(ak)) continue;
      seen.add(ak);
      const v = bump(ak, topic);
      record(ak, topic, v, ids);
      notify(ak, topic, v, ids);
    }
  }
  const flushAll = () => { for (const ak of [...pending.keys()]) flush(ak); };

  // ---- audience of a session key / code
  async function audienceOfKey(key) {
    const c = keyCache.get(key);
    if (c && now() - c.at < keyCacheMs) return c;
    const a = await CR.keyEmails(key, io);
    if (a.emails.length) keyCache.set(key, { at: now(), ...a });   // an empty answer is not kept: the row or plan may be written a moment later
    if (keyCache.size > 2000) keyCache.delete(keyCache.keys().next().value);
    return a;
  }
  const track = (p) => { jobs.add(p); const gone = () => jobs.delete(p); p.then(gone, gone); return p; };
  const forKey = (key, topic = 'sessions', o) => track(forKeyNow(key, topic, o));
  async function forKeyNow(key, topic = 'sessions', { ids } = {}) {
    if (!key) return;
    try { const a = await audienceOfKey(String(key)); changed(a.emails, topic, { ids: ids || a.ids }); } catch (e) { warn('changes: forKey ' + (e && e.message ? e.message : String(e))); }
  }
  // The same for one library row, by its id: a session that has ended (no room) or has no session key.
  const forRow = (row, topic = 'sessions') => track((async () => { changed(await CR.sessionEmails(row, io), topic, { ids: [String(row.id)] }); })());
  const codeTimes = new Map();   // code -> {at, timer}
  function forCode(code, topic = 'sessions', { throttleMs = 30000 } = {}) {
    if (!code) return;
    const c = String(code), t = now(), have = codeTimes.get(c) || { at: 0, timer: null };
    const run = async () => {
      have.at = now(); have.timer = null;
      try {
        const rows = await select('LibSession', { code: c });
        const emails = []; for (const r of rows) emails.push(...await CR.sessionEmails(r, io));
        changed(emails, topic, { ids: rows.map((r) => String(r.id)) });
      } catch (e) { warn('changes: forCode ' + (e && e.message ? e.message : String(e))); }
    };
    codeTimes.set(c, have);
    if (t - have.at >= throttleMs) { track(run()); return; }
    if (!have.timer) { have.timer = setT(() => track(run()), throttleMs - (t - have.at)); if (have.timer && have.timer.unref) have.timer.unref(); }   // one trailing push for what came inside the window
    if (codeTimes.size > 5000) codeTimes.delete(codeTimes.keys().next().value);
  }

  // ---- writes (libstore.js onWrite): resolved one after another, after the response
  function onWrite(table, id, kind, rowOrPatch) {
    if (table === 'DeviceLink' && rowOrPatch) learn(rowOrPatch.user_id, rowOrPatch.email);
    if ((table === 'LibSession' || table === 'CrewPlan') && rowOrPatch) learn(rowOrPatch.owner_id, rowOrPatch.owner_email);
    if (['LibSession', 'LibAccess', 'CrewPlan', 'CrewInvite'].includes(table)) keyCache.clear();   // who sees a session just changed
    queue.push({ table, id: String(id), kind, rowOrPatch });
    if (!draining) { draining = true; const done = new Promise((r) => setImmediate(() => drain().then(r, r))); jobs.add(done); done.then(() => jobs.delete(done)); }
  }
  async function drain() {
    while (queue.length) {
      const j = queue.shift();
      try { for (const o of await CR.resolve(j, io)) changed(o.emails, o.topic, { ids: o.ids }); }
      catch (e) { warn('changes: ' + j.table + ' ' + j.kind + ' not resolved (' + (e && e.message ? e.message : String(e)) + ')'); }
    }
    draining = false;
  }
  const idle = async () => { while (jobs.size || queue.length || draining) await Promise.all([...jobs]); };

  // ---- reading
  function snapshot(email) {
    const m = versions.get(CR.akOf(email)) || new Map();
    const topics = {};
    for (const t of CR.TOPICS) topics[t] = m.get(t) || bootV;   // never moved since this boot: the boot time (equal for everyone, different next boot)
    return { epoch, topics };
  }
  // The snapshot every instance agrees on: local versions, each raised to the max in cv:<ak> (and kept, so the next change here is strictly newer).
  async function snapshotAsync(email) {
    if (multi) await ready;
    const ak = CR.akOf(email);
    if (multi && await cacheUp()) {
      const cv = await liveCache.get('cv:' + ak);
      if (cv && typeof cv === 'object') {
        let m = versions.get(ak); if (!m) { m = new Map(); versions.set(ak, m); }
        for (const t of CR.TOPICS) if (Number.isFinite(cv[t]) && cv[t] > (m.get(t) || bootV)) m.set(t, cv[t]);
      }
    }
    return snapshot(email);
  }
  function serve({ req, res, email, ip = 'unknown' }) {
    const ak = CR.akOf(email);
    const set = streams.get(ak) || new Set();
    if (set.size >= MAX_STREAMS_PER_ACCOUNT || (perIp.get(ip) || 0) >= MAX_STREAMS_PER_IP) return false;
    res.writeHead(200, { 'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store, no-transform', Connection: 'keep-alive', 'X-Accel-Buffering': 'no' });
    let hb = null, max = null, closed = false;
    let held = multi ? [] : null;   // frames waiting for the first snapshot (it is read from the cache), so 'v' is always first
    const s = {
      send(event, data) { if (held && event !== 'v') { if (held.length < 200) held.push([event, data]); return; } if (isSlow(res)) { close(true); try { res.destroy && res.destroy(); } catch (_) { /* gone */ } return; } try { res.write(frame(event, data)); } catch (_) { close(); } },   // a slow reader (over 256 KB unsent) is dropped; it reconnects with a new epoch snapshot
      end() { close(true); },
    };
    function close(endRes) {
      if (closed) return;
      closed = true;
      clearI(hb); clearT(max);
      const cur = streams.get(ak);
      if (cur) { cur.delete(s); if (!cur.size) streams.delete(ak); }
      const n = (perIp.get(ip) || 1) - 1; if (n > 0) perIp.set(ip, n); else perIp.delete(ip);
      if (endRes) { try { res.end(); } catch (_) { /* gone */ } }
    }
    set.add(s); streams.set(ak, set); perIp.set(ip, (perIp.get(ip) || 0) + 1);
    res.write('retry: 3000\n\n');
    if (multi) snapshotAsync(email).then((v) => { const h = held; held = null; if (!closed) { s.send('v', v); for (const [e, d] of h) s.send(e, d); } }, () => { const h = held; held = null; if (!closed) { s.send('v', snapshot(email)); for (const [e, d] of h) s.send(e, d); } });
    else s.send('v', snapshot(email));   // registered first, so a change between the snapshot and the first push is not lost
    hb = setI(() => { if (isSlow(res)) { s.send('hb', {}); return; } try { res.write(': hb\n\n'); } catch (_) { close(); } }, hbMs); if (hb && hb.unref) hb.unref();
    max = setT(() => close(true), maxStreamMs); if (max && max.unref) max.unref();   // the client reconnects: a clean drain for a deploy
    if (req && req.on) req.on('close', () => close());
    if (res.on) res.on('close', () => close());
    return true;
  }
  function closeAll() {
    closedAll = true;
    if (hbTimer) clearI(hbTimer); if (pollTimer) clearI(pollTimer); if (journalTimer) clearT(journalTimer);
    hbTimer = pollTimer = journalTimer = null;
    for (const set of [...streams.values()]) for (const s of [...set]) s.end();
    for (const p of pending.values()) clearT(p.timer);
    pending.clear();
    for (const c of codeTimes.values()) if (c.timer) clearT(c.timer);
    codeTimes.clear();
  }
  const stats = () => ({ accounts: versions.size, streams: [...streams.values()].reduce((n, s) => n + s.size, 0), epoch, instances: others.length + 1, journal: journal.length });

  // ---- more than one instance
  const cacheUp = async () => { try { return !!(await liveCache.healthy()); } catch (_) { return false; } };
  async function writeJournal() {
    if (!multi || writing || !journalDirty) return;
    writing = true;
    try {
      if (!(await cacheUp())) { dirtyV.clear(); journalDirty = false; return; }   // breaker open: local only
      journalDirty = false;
      await liveCache.put('cj:' + instanceId, { inst: instanceId, entries: journal.slice() }, { ttlHours: 1 });
      const batch = [...dirtyV]; dirtyV.clear();
      for (const [ak, d] of batch) {   // max-merge, one read and one write per account per window; a lost race is healed by the journals
        const cur = (await liveCache.get('cv:' + ak)) || {};
        for (const [t, v] of d) if (!(cur[t] >= v)) cur[t] = v;
        await liveCache.put('cv:' + ak, cur, { ttlHours: 24 });
      }
    } catch (e) { warn('changes: journal ' + (e && e.message ? e.message : String(e))); }
    finally { writing = false; if (journalDirty && !journalTimer && !closedAll) { journalTimer = setT(() => { journalTimer = null; writeJournal().catch(() => {}); }, journalMs); if (journalTimer && journalTimer.unref) journalTimer.unref(); } }
  }
  async function beat() {
    if (!(await cacheUp())) { others = []; return; }
    const map = await liveCache.mergeMap('ci:', instanceId, { at: now() }, { ttlHours: 1, maxAgeMs: instTtlMs });
    if (!map) return;
    others = Object.keys(map).filter((k) => k !== instanceId && map[k] && map[k].at >= now() - instTtlMs);
    for (const k of [...cursors.keys()]) if (!others.includes(k)) cursors.delete(k);
  }
  async function poll() {
    if (!streams.size || !others.length || !(await cacheUp())) return;   // nobody listening here, or nobody else to hear: no reads
    for (const inst of others) {
      const j = await liveCache.get('cj:' + inst);
      if (!j || !Array.isArray(j.entries)) continue;
      const from = cursors.get(inst) || 0;
      let top = from;
      for (const e of j.entries) {
        if (!(e.n > from)) continue;
        if (e.n > top) top = e.n;
        if (!streams.has(e.ak) || !CR.TOPICS.includes(e.topic)) continue;
        let m = versions.get(e.ak); if (!m) { m = new Map(); versions.set(e.ak, m); }
        if (!(e.v > (m.get(e.topic) || bootV))) continue;   // already known here (from cv: or an earlier entry)
        m.set(e.topic, e.v);
        notify(e.ak, e.topic, e.v, e.ids);
      }
      cursors.set(inst, top);
    }
  }
  // The epoch is one value for the whole deployment, so a client that reconnects to another instance sees no false "re-fetch everything".
  // The first instance of a deploy writes ce: {epoch, base, deploy}; an instance that starts while another is alive and the deploy id matches adopts it
  // (and its base, the version of a never-moved topic). Cold start, a different deploy, or a down cache: this process's own boot id (the fallback is a
  // harmless extra re-fetch). A new deploy therefore still changes the epoch, which is what the epoch is for.
  async function adoptEpoch() {
    if (!(await cacheUp())) return;
    await beat();
    const cur = await liveCache.get('ce:');
    if (cur && cur.epoch && cur.deploy === deployId && others.length) { epoch = cur.epoch; if (Number.isFinite(cur.base)) bootV = cur.base; return; }
    await liveCache.put('ce:', { epoch, base: bootV, deploy: deployId }, { ttlHours: 24 });
  }
  const ready = multi ? Promise.race([adoptEpoch().catch((e) => warn('changes: epoch ' + (e && e.message ? e.message : String(e)))), new Promise((r) => { const t = setT(r, 1500); if (t && t.unref) t.unref(); })]) : Promise.resolve();
  if (multi) {
    hbTimer = setI(() => { beat().catch(() => {}); }, hbInstMs); if (hbTimer && hbTimer.unref) hbTimer.unref();
    pollTimer = setI(() => { poll().catch(() => {}); }, pollMs); if (pollTimer && pollTimer.unref) pollTimer.unref();
  }

  return { get epoch() { return epoch; }, ready, snapshotAsync, writeJournal, changed, forRow, forKey, forCode, onWrite, learn, snapshot, serve, closeAll, flushAll, idle, stats, MAX_STREAMS_PER_ACCOUNT };
}

module.exports = { makeChanges, frame, MAX_STREAMS_PER_ACCOUNT, MAX_STREAMS_PER_IP };
