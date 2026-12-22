'use strict';
// Memory guard (resilient-cloud-design §6). Samples this process's rss every 2 s against the platform's limit
// (X_ZOHO_CATALYST_RUNTIME_MEMORY, in MB; 1024 when unset) and sheds load in two steps:
//   soft, at 85%: no new audience SSE (pages poll), the Mac's preview POST gets 429 {retryMs: 2000}, and the caches shrink (onSoft(true));
//   hard, at 92%: 503 Retry-After 2 for everything except host-key calls and crew writes.
// Both sit above the 80% autoscale trigger, so shedding never hides the signal to scale up. Back under 85%, the caches get their size back (onSoft(false)).
const SOFT = 0.85, HARD = 0.92, EVERY_MS = 2000, DEFAULT_MB = 1024;

function limitBytes(env = process.env) {
  const mb = Number(env.X_ZOHO_CATALYST_RUNTIME_MEMORY);
  return (Number.isFinite(mb) && mb > 0 ? mb : DEFAULT_MB) * 1024 * 1024;
}

function makeMemguard({ env = process.env, rss = () => process.memoryUsage().rss, setInterval: setIv = setInterval, clearInterval: clearIv = clearInterval, onSoft = () => {}, onHard = () => {} } = {}) {
  const limit = limitBytes(env);
  let level = 'ok', timer = null;
  function sample() {
    const used = rss(), next = used >= limit * HARD ? 'hard' : used >= limit * SOFT ? 'soft' : 'ok';
    if (next !== level) {
      const wasShedding = level !== 'ok';
      level = next;
      if (next !== 'ok' && !wasShedding) onSoft(true);   // entering soft (directly, or on the way to hard): shrink once
      if (next === 'ok') onSoft(false);
      if (next === 'hard') onHard(true); else onHard(false);
    }
    return level;
  }
  function start() { if (!timer) { timer = setIv(sample, EVERY_MS); if (timer && timer.unref) timer.unref(); } }
  function stop() { if (timer) { clearIv(timer); timer = null; } }
  return { sample, start, stop, level: () => level, soft: () => level !== 'ok', hard: () => level === 'hard', limitBytes: () => limit };
}

module.exports = { makeMemguard, limitBytes, SOFT, HARD, EVERY_MS, DEFAULT_MB };
