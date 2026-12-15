'use strict';
// In-memory fan-out for Server-Sent Events. A cache of who is listening, never
// the truth: an event only says "something changed", and the listener re-reads
// the Data Store through the normal API. A restart drops the listeners; their
// pages fall back to polling and reconnect.

const MAX_PER_SESSION = 400;
const MAX_TOTAL = 2000;

function makeBus({ coalesceMs = 150, heartbeatMs = 20000, setTimer = setTimeout } = {}) {
  const listeners = new Map(); // code -> Set<res>
  const pending = new Set();
  let total = 0;

  function send(code) {
    pending.delete(code);
    for (const res of listeners.get(code) || []) res.write('event: change\ndata: {}\n\n');
  }
  function notify(code) {
    if (pending.has(code)) return;
    pending.add(code);
    setTimer(() => send(code), coalesceMs);
  }
  function subscribe(code, res) {
    const set = listeners.get(code) || new Set();
    if (set.size >= MAX_PER_SESSION || total >= MAX_TOTAL) return false;
    set.add(res); listeners.set(code, set); total++;
    const beat = setInterval(() => res.write(': keep-alive\n\n'), heartbeatMs);
    const done = () => {
      clearInterval(beat);
      if (set.delete(res)) total--;
      if (!set.size) listeners.delete(code);
    };
    res.on('close', done);
    return true;
  }
  return { notify, subscribe, count: () => total };
}

module.exports = { makeBus };
