'use strict';
// In-memory fan-out for Server-Sent Events. A cache of who is listening, never
// the truth: an event only says "something changed", and the listener re-reads
// the Data Store through the normal API. A restart drops the listeners; their
// pages fall back to polling and reconnect.
//
// Caps apply to audience streams only: 50 per IP (a venue shares one NAT address), 1000 per session, 2000 in all.
// A stream with over 256 KB unsent (a slow reader) is dropped before the next write (sse-guard.js).
// The host's stream (valid X-Host-Key, checked by core.js) never counts and is
// always admitted; when a cap is full, the session's oldest audience stream is
// dropped to make room (that page falls back to polling and reconnects).

const { guardedWrite } = require('./sse-guard');

const MAX_PER_IP = 50;
const MAX_PER_SESSION = 1000;
const MAX_TOTAL = 2000;

// `payload(code)` is what each change event carries (core's view version); it defaults to nothing.
function makeBus({ coalesceMs = 150, heartbeatMs = 5000, setTimer = setTimeout, payload = () => ({}) } = {}) {
  const listeners = new Map(); // code -> Set<entry>, in connection order
  const perIp = new Map();     // ip -> audience count
  const pending = new Set();
  let total = 0;                // audience streams only

  function send(code) {
    pending.delete(code);
    const frame = 'event: change\ndata: ' + JSON.stringify(payload(code) || {}) + '\n\n';
    for (const e of [...(listeners.get(code) || [])]) if (!guardedWrite(e.res, frame)) e.drop();
  }
  function notify(code) {
    if (pending.has(code)) return;
    pending.add(code);
    setTimer(() => send(code), coalesceMs);
  }
  // A named event to every audience stream at once (no coalescing): a live value with its value in it (session-ledger.md L7).
  function push(code, event, data) {
    const frame = 'event: ' + event + '\ndata: ' + JSON.stringify(data) + '\n\n';
    for (const e of [...(listeners.get(code) || [])]) if (!e.host && !guardedWrite(e.res, frame)) e.drop();
  }
  function subscribe(code, res, { ip = 'unknown', host = false } = {}) {
    const set = listeners.get(code) || new Set();
    const audienceIn = () => [...set].filter((e) => !e.host);
    if (!host) {
      if ((perIp.get(ip) || 0) >= MAX_PER_IP) return false;
      if (audienceIn().length >= MAX_PER_SESSION || total >= MAX_TOTAL) return false;
    } else if (audienceIn().length >= MAX_PER_SESSION || total >= MAX_TOTAL) {
      const oldest = audienceIn()[0];
      if (oldest) { oldest.drop(); oldest.res.end && oldest.res.end(); }
    }
    const entry = { res, host, ip, drop: null };
    // A browser's EventSource never sees an SSE comment, so an audience page could not tell a live stream from a dead one (2026-12-18: a
    // question did not show until a reload). Audience streams get a named `ping` the page watches; the Mac's stream (host) keeps the comment.
    const beat = setInterval(() => { if (!guardedWrite(res, host ? ': keep-alive\n\n' : 'event: ping\ndata: ' + JSON.stringify({ t: Date.now() }) + '\n\n')) entry.drop(); }, heartbeatMs);
    if (beat.unref) beat.unref();
    entry.drop = () => {
      clearInterval(beat);
      if (!set.delete(entry)) return;
      if (!host) { total--; const n = (perIp.get(ip) || 1) - 1; if (n > 0) perIp.set(ip, n); else perIp.delete(ip); }
      if (!set.size && listeners.get(code) === set) listeners.delete(code);
    };
    set.add(entry); listeners.set(code, set);
    if (!host) { total++; perIp.set(ip, (perIp.get(ip) || 0) + 1); }
    res.on('close', entry.drop);
    // The live values at once, so a page that connects (or comes back) starts right.
    if (!host) { const live = payload(code) || {}; if (live.room) res.write('event: room\ndata: ' + JSON.stringify(live.room) + '\n\n'); if (live.live) for (const k of Object.keys(live.live)) res.write('event: live\ndata: ' + JSON.stringify({ key: k, ...live.live[k] }) + '\n\n'); }
    return true;
  }
  return { notify, push, subscribe, count: () => total, codes: () => [...listeners.keys()] };
}

module.exports = { makeBus, MAX_PER_IP, MAX_PER_SESSION, MAX_TOTAL };
