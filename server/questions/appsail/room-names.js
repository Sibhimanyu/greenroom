'use strict';
// What a room's own link may be called. Pure; the Mac has the same rule in Swift, and both read test/room-names.json.

// The site's folders and the old forwarder's (a test reads them), and words that would pass for Greenroom itself.
const RESERVED = new Set(('app ask cohost css feedback home hop join mail present room rooms shared watch ' +
  'api go health link phone greenroom zoho zoom admin login signin help support www about privacy terms').split(' '));

// As the field shows it while typing: a "-" at the end stays, so the next word can follow.
const typed = (text) => String(text == null ? '' : text).normalize('NFKD').replace(/[\u0300-\u036f]/g, '').toLowerCase()
  .replace(/['’]/g, '').replace(/[^a-z0-9]+/g, '-').replace(/^-/, '');
const nameOf = (text) => typed(text).replace(/-$/, '');
function why(name) {
  if (name.length < 3) return 'short';
  if (name.length > 40) return 'long';
  if (!/[a-z]/.test(name)) return 'letters';
  return RESERVED.has(name) ? 'reserved' : null;
}

module.exports = { RESERVED, typed, nameOf, why };
