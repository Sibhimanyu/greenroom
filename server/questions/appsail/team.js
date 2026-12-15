'use strict';
// Finding a session by its TEAM code (presenters and co-hosts), safe while the Data Store is being changed by hand.
//   - a session that has a team code is found only by that code (the audience code opens no stage or co-host room);
//   - a session made before team codes existed (no team_code stored) keeps working with its one code, so a live session
//     survives the publish;
//   - a store that cannot answer the team-code query yet (the column is not there) falls back to the same legacy lookup.

async function findTeamSession(store, code) {
  if (!code) return null;
  let found = null;
  try { found = await store.getSessionByTeamCode(code); } catch (_) { found = null; }
  if (found) return found;
  const legacy = await store.getSession(code);
  return legacy && !legacy.team_code ? legacy : null;
}

module.exports = { findTeamSession };
