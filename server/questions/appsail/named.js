'use strict';
// The Rooms pages name their files by what is in them (/rooms/look.css?v=<hash>): a browser keeps each for a year and asks for
// nothing again. A page names only what this copy of the site holds, so after a publish:
//   the page asked again names the new files;
//   a script or style asked by an old name is refused (409) and the page loads itself again (site/rooms/guard.js, written
//   into the page itself so that it is never old and costs no request): never a mix;
//   a font, picture or list asked by an old name, as a page that is open may, is answered and not kept.
// Only the Rooms pages are rewritten. A file asked without such a name is answered as it always was.

const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const Light = require('./light-only');

const YEAR = 'public, max-age=31536000, immutable';
const GUARD = 'rooms/guard.js';
const GUARD_TAG = '<script src="/rooms/guard.js"></script>';
const rewritten = (file) => /^rooms\/.*\.(html|js|css)$/.test(file) || /^home\/front\.(html|css)$/.test(file);
// A file of this site written out in quotes: "/rooms/look.css", url("/rooms/mona-sans.woff2"), "/favicon.svg?v=2".
const REF = /(["'])\/([A-Za-z0-9_-]+(?:[./][A-Za-z0-9_-]+)*\.(?:js|css|json|svg|woff2|jpg|png|webp))(\?v=[0-9]+)?\1/g;

const hashOf = (body) => crypto.createHash('sha1').update(body).digest('hex').slice(0, 12);

// What `file` is sent as, made once and kept: this process also carries the live streams. A deployed file never changes; a
// local one does, so what was made is used only while every file it was made from has the same size and times (the change
// time moves even when somebody puts the other two back).
const made = new Map();
const stampOf = (full) => { try { const st = fs.statSync(full); return st.size + ':' + st.mtimeMs + ':' + st.ctimeMs; } catch (_) { return ''; } };
const current = (kept) => kept && kept.from.every(([full, stamp]) => stampOf(full) === stamp);

// {body, hash, from}: the bytes of `file`, light only if that is on, and the files it names given their names. `seen` stops a circle.
function sent(root, file, lightOnly, seen = new Set()) {
  const full = path.join(root, file), key = (lightOnly ? 'light ' : 'plain ') + full;
  const kept = made.get(key);
  if (current(kept)) return kept;
  const from = [[full, stampOf(full)]];
  let body = fs.readFileSync(full), circle = false;
  const light = lightOnly && Light.handles(file);
  if (light || rewritten(file)) {
    let text = body.toString('utf8');
    if (light) text = Light.text(text);
    if (file.endsWith('.html') && text.includes(GUARD_TAG)) {
      const watcher = sent(root, GUARD, false);
      from.push(...watcher.from);
      text = text.replace(GUARD_TAG, () => '<script>' + watcher.body.toString('utf8') + '</script>');
    }
    if (rewritten(file)) {
      seen.add(file);
      text = text.replace(REF, (whole, quote, ref) => {
        if (seen.has(ref)) { circle = true; return whole; }
        try {
          const other = sent(root, ref, lightOnly, seen);
          from.push(...other.from);
          circle = circle || !!other.circle;
          return quote + '/' + ref + '?v=' + other.hash + quote;
        } catch (_) { from.push([path.join(root, ref), '']); return whole; }   // not there: named when it is
      });
      seen.delete(file);
    }
    body = Buffer.from(text);
  }
  const out = { body, hash: hashOf(body), from, circle };
  if (!circle) made.set(key, out);   // inside a circle the answer depends on where one came in
  return out;
}

// A page's policy with that one script allowed, by what it says; nothing else inline is.
const allowed = new WeakMap();
function allowing(root, file, policy) {
  if (!policy || !file.endsWith('.html') || !rewritten(file)) return policy;
  const watcher = sent(root, GUARD, false);
  if (!allowed.has(watcher)) allowed.set(watcher, crypto.createHash('sha256').update(watcher.body).digest('base64'));
  return policy.replace("script-src 'self'", "script-src 'self' 'sha256-" + allowed.get(watcher) + "'");
}

// The name asked for, if the address carries one (the older pages' ?v=2 and ?t= are not names).
const asked = (search) => (/^\?v=([0-9a-f]{12})$/.exec(search || '') || [])[1];

module.exports = { YEAR, rewritten, sent, asked, allowing };
