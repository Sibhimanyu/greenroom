'use strict';
// A session's cloud copy (its LibPackage row) as the rest of the server sees it: is there a live one, and what do the Sessions list and
// a session page say about it. package-state.js stays the pure state machine; this module only reads rows through `lib`.
//   const copies = makeCloudCopies({ lib, thumbFor })      // thumbFor({me, row, pkg, now}) -> signed picture address or '' (packages.js; optional)
//   copies.of(sessionId)        -> the LibPackage row (live or not) | null
//   copies.live(sessionId)      -> the row only when a committed copy people can open exists | null
//   copies.versions(sessionId)  -> the saved-version rows
//   copies.view(row, {mine, me, now}) -> {hasPackage, cloud?}   row = the LibSession row; no package at all gives {hasPackage: false}
//        cloud (only when a package row exists, live or not) = PS.cloudView + versions count + thumb; key only when `mine`; folderId and dc when `mine` or `canEdit` (Can edit people have the folder shared to them in WorkDrive, W156).
const PS = require('./package-state');

function makeCloudCopies({ lib, thumbFor = null }) {
  const of = async (sessionId) => (await lib.select('LibPackage', { session: String(sessionId) }))[0] || null;
  const live = async (sessionId) => { const p = await of(sessionId); return p && PS.isLive(p) ? p : null; };
  const versions = (sessionId) => lib.select('LibVersion', { session: String(sessionId) });

  async function view(row, { mine, me, now, canEdit = false }) {
    const p = await of(row.id);
    if (!p) return { hasPackage: false };
    const count = (await versions(p.session)).length;
    const thumb = thumbFor && row ? thumbFor({ me, row, pkg: p, now }) : '';
    return { hasPackage: PS.isLive(p), cloud: { ...PS.cloudView(p, now, mine, mine || canEdit), versions: count, ...(thumb ? { thumb } : {}) } };
  }
  return { of, live, versions, view };
}

module.exports = { makeCloudCopies };
