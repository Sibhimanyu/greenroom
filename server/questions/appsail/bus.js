'use strict';
// In-memory fan-out for Server-Sent Events. A cache of who is listening, never
// the truth: an event only says "something changed", and the listener re-reads
// the Data Store through the normal API. A restart drops the listeners; their
// pages fall back to polling and reconnect.
//
// Caps apply to audience streams only: 4 per IP, 400 per session, 2000 in all.
// The host's stream (valid X-Host-Key, checked by core.js) never counts and is
// always admitted; when a cap is full, the session's oldest audience stream is
// dropped to make room (that page falls back to polling and reconnects).

const MAX_PER_IP = 4;
const MAX_PER_SESSION = 400;
const MAX_TOTAL = 2000;

// `payload(code)` is what each change event carries (core's view version); it defaults to nothing.
function makeBus({ coalesceMs = 150, heartbeatMs = 20000, setTimer = setTimeout, payload = () => ({}) } = {}) {
  const listeners = new Map(); // code -> Set<entry>, in connection order
  const perIp = new Map();     // ip -> audience count
  const pending = new Set();
  let total = 0;                // audience streams only

  function send(code) {
    pending.delete(code);
    const frame = 'event: change\ndata: ' + JSON.stringify(payload(code) || {}) + '\n\n';
    for (const e of listeners.get(code) || []) e.res.write(frame);
  }
  function notify(code) {
    if (pending.has(code)) return;
    pending.add(code);
    setTimer(() => send(code), coalesceMs);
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
    const beat = setInterval(() => res.write(': keep-alive\n\n'), heartbeatMs);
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
    return true;
  }
  return { notify, subscribe, count: () => total };
}

module.exports = { makeBus, MAX_PER_IP, MAX_PER_SESSION, MAX_TOTAL };
