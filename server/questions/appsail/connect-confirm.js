'use strict';
// "Connect this to <name>'s Greenroom account?" (AS2, youtube-server.md YT2 and workdrive-sharing.md W70). When the browser that approved at
// Zoho or Google is not known to be the ticket's person, nothing is stored: the fresh grant rides back to Connect or Cancel inside a sealed
// value (AES-256-GCM, its own key, bound to the provider and the Greenroom user), good for ten minutes and once. The page never holds a token.
const crypto = require('node:crypto');
const S = require('./sealing');

const TTL_MS = 10 * 60 * 1000;
const aad = (provider, userId) => `connect-confirm|${provider}|${userId}`;
const b64 = (s) => Buffer.from(String(s)).toString('base64url');
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

// keyOf() -> 32 bytes | null. cache: the live cache (shared between instances), so a value used on one is used everywhere.
function makeConfirm({ provider, keyOf, cache, clock = Date.now }) {
  const taken = new Set();   // two presses at once on this instance
  const usedKey = (v) => 'cf:' + crypto.createHash('sha256').update(v).digest('hex');
  return {
    seal(userId, data) {
      const blob = S.box(keyOf()).seal(JSON.stringify({ ...data, u: String(userId), x: clock() + TTL_MS }), aad(provider, userId));
      return blob ? b64(userId) + '~' + blob : null;
    },
    open(value) {
      if (typeof value !== 'string' || value.length > 8000) return null;
      const at = value.indexOf('~');
      if (at < 1) return null;
      const userId = Buffer.from(value.slice(0, at), 'base64url').toString('utf8');
      const text = S.box(keyOf()).open(value.slice(at + 1), aad(provider, userId));
      if (!text) return null;
      try { const d = JSON.parse(text); return d && d.u === userId && Number(d.x) > clock() ? d : null; } catch (_) { return null; }
    },
    // True once per value.
    async take(value) {
      const k = usedKey(value);
      if (taken.has(k)) return false;
      if (taken.size > 2000) taken.clear();
      taken.add(k);
      if (await cache.get(k)) return false;
      await cache.put(k, { at: clock() }, { ttlHours: 1 });
      return true;
    },
    // The store failed after take(): the same page may try again.
    async release(value) { const k = usedKey(value); taken.delete(k); await cache.del(k); },
  };
}

// The words and buttons of the asking page. `what`: 'WorkDrive' | 'YouTube channel'. account: {name, email} of the Greenroom account that asked.
function question(what, account) {
  const a = account || {};
  const who = [a.name, a.email].filter(Boolean).join(', ') || 'another person';
  return { title: esc(`Connect this ${what} to ${who}'s Greenroom account?`), message: 'Only continue if this is your account.' };
}
const buttons = (path, value) => `<div data-confirm="${esc(path)}" data-sealed="${esc(value)}"><button class="btn" type="button" data-act="connect">Connect</button><button class="btn ghost" type="button" data-act="cancel">Cancel</button></div><script src="/shared/connect-done.js"></script>`;

module.exports = { makeConfirm, question, buttons, TTL_MS };
