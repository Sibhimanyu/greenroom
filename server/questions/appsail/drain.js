'use strict';
// Graceful drain on SIGTERM (resilient-cloud-design §5). Before, server.close() waited for streams that never close, and the platform killed the process mid-write.
//   t+0      draining: /health 503, a new SSE gets 503 Retry-After 1 (short requests are still served). The flush starts and is awaited, at most 2 s.
//   t+0.5-3  every SSE response is ended in batches with 0-2 s of jitter: `retry: 500` + `event: moved`, then end. Never `bye` (the crew page treats it as removed).
//   t+3      stop timers, closeIdleConnections, close.
//   t+8      hard exit (unref'd timer).
// The registry holds every SSE response of the app (cohost crew and host streams, stage, audience, the account's change feed); server-app.js adds each where it writes the head,
// so the modules need no change. The same registry guards each stream's write buffer (sse-guard.js).
const { guardResponse } = require('./sse-guard');
const instance = require('./instance');   // the draining flag lives there (shared with the cache's instance entries)

const MOVED_FRAME = 'retry: 500\n\nevent: moved\ndata: {}\n\n';
const FLUSH_MS = 2000, END_FROM_MS = 500, JITTER_MS = 2000, CLOSE_AT_MS = 3000, EXIT_AT_MS = 8000, BATCHES = 10;

function makeRegistry() {
  const streams = new Set();
  return {
    add(res) { if (streams.has(res)) return res; streams.add(res); guardResponse(res); const gone = () => streams.delete(res); res.on('close', gone); res.on('error', gone); return res; },
    all: () => [...streams],
    size: () => streams.size,
    // Ends one response the polite way: the page's EventSource reconnects after 500 ms and the load balancer sends it to a live instance.
    moved(res) { try { if (!res.writableEnded) { res.write(MOVED_FRAME); res.end(); } } catch (_) { /* gone */ } streams.delete(res); },
  };
}

function makeDrain({ instance: inst = instance, registry, flushers = [], stopApp = () => {}, setTimer = setTimeout, random = Math.random, exit = (c) => process.exit(c), log = (m) => console.error(m) } = {}) {
  let started = false;
  const draining = () => inst.isDraining();
  const timers = [];
  const at = (ms, fn, unref) => { const t = setTimer(fn, ms); if (unref && t && t.unref) t.unref(); timers.push(t); return t; };

  // Resolves when every flusher is done or FLUSH_MS has passed, whichever is first; a failing flusher never stops the drain.
  function flush() {
    return new Promise((resolve) => {
      let left = flushers.length, done = false;
      const finish = () => { if (!done) { done = true; resolve(); } };
      if (!left) return finish();
      at(FLUSH_MS, finish);
      for (const f of flushers) (async () => f())().catch((e) => log('drain: flush failed ' + (e && e.message ? e.message : String(e)))).then(() => { if (--left === 0) finish(); });
    });
  }

  function start({ server } = {}) {
    if (started) return started;
    inst.setDraining(true);
    const flushed = flush();
    // The streams: batches at END_FROM_MS plus random jitter, so a thousand pages do not come back in one instant.
    const open = registry.all();
    const per = Math.max(1, Math.ceil(open.length / BATCHES));
    for (let i = 0; i < open.length; i += per) {
      const batch = open.slice(i, i + per);
      at(END_FROM_MS + Math.floor(random() * JITTER_MS), () => { for (const res of batch) registry.moved(res); });
    }
    const closed = new Promise((resolve) => at(CLOSE_AT_MS, () => flushed.then(() => {   // never stop the app under an unfinished flush (it ends by 2 s)
      for (const res of registry.all()) registry.moved(res);   // anything that slipped in
      try { stopApp(); } catch (_) { /* stopping */ }
      if (server) { try { server.closeIdleConnections && server.closeIdleConnections(); } catch (_) { /* old node */ } try { server.close(() => { exit(0); }); } catch (_) { exit(0); } }
      resolve();
    })));
    at(EXIT_AT_MS, () => exit(0), true);
    started = Promise.all([flushed, closed]);
    return started;
  }
  return { start, draining, timers: () => timers.slice() };
}

module.exports = { makeRegistry, makeDrain, MOVED_FRAME, FLUSH_MS, END_FROM_MS, JITTER_MS, CLOSE_AT_MS, EXIT_AT_MS };
