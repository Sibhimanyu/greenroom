'use strict';
// Who may do what with a saved session: the ONE place for the access policy (docs/specs/accounts.md A4 to A7, workdrive-sharing.md).
// library.js and packages.js ask this module; they never read LibAccess or compare roles themselves.
//
//   const access = makeSessionAccess({ lib });            // lib = libstore.js (the real store or the test's fake backend); one per request
//   access.grantFor(row, who)  -> null | {userId, role, isOwner, canEdit, canShare, canRemove, canSetVideo, canManagePackage}
//        who = {userId, email}; a preview ticket's claims map to it ({userId: c.u, email: c.e}). null = no access (callers answer 404,
//        the same as a session that is not there).
//        role: 'owner' | 'crew' | 'invited' | 'editor' (the LibAccess row; the owner is by owner_id).
//        canShare (W150): the owner, or anyone with Can edit (role 'editor'; an operator gets 'editor' from seedCrew). Only the LibAccess row
//        counts, never the row's old crew list. Can view ('invited') and moderators ('crew') cannot invite. An editor may invite as Can view or Can edit, but only the owner
//        changes the role of someone who already has access. canRemove, canSetVideo, canManagePackage: the owner only.
//        canEdit: owner or 'editor' (a saved version may be sent back).
//   access.seedCrew(sessionId, ownerEmail, crew, byUserId)  End session: owner row + every signed-in crew member
//        (operator -> 'editor', moderator -> 'crew'; an existing 'crew' row upgrades to 'editor' for an operator; nobody twice).
//   access.crewJoined(row, user, role) -> the LibAccess role written ('' = none: presenters, signed out, already has it)   S24, S25
// A Greenroom Rooms room (`room_rec`, the live room's `room: true`, or the Mac saving its recording) gives its Moderators and Operators NOTHING that
// lasts: only the owner's Send does. Joining writes a passing row, 'helper' or 'helper-edit', which counts as 'crew' / 'editor' (never canShare) while
// the session is open and as nothing once it ends; it is in no list of people, gives no WorkDrive permission, and also marks the session as a room's,
// so End session (seedCrew) writes the owner alone even when the live state is gone. Callers that look at LibAccess themselves skip `isPassing` rows.
//   access.planner(row, byUserId)  the planner's `editor` row once someone else owns the running session   S15
//   grantFor also answers a manager grant (planner 'editor', named host 'crew', canShare, not owner) on a scheduled or open row   S23
//   access.share(row, grant, email, 'view'|'edit') / access.unshare(row, grant, email) -> {status, body}
//        share: only 'invited'/'editor' rows change role; unshare: the owner row stays. `email` may be a function (read after the permission check).
//        grant.scope: {mode:'whole'} or {mode:'sections', video:'part'|'whole', sections:[ids]} (Can view rows only; owner, crew and Can edit are always whole); grant.scoped
//   access.share(row, grant, email, mode, scope?)  scope (already parsed by section-rules parseScope; undefined = leave as is): a sections scope is Can view only,
//        changing an EXISTING person's scope is the owner's, and every write that touches the scope is read back (503 not_ready, nothing kept, when the columns are missing).
//   access.people(row, me) -> [{email, role, canEdit, mine, scope}]   (what the share sheet lists)
//   access.sharedCount(sessionId, me) -> people besides the owner and me
//   access.grantedTo(me) -> [{session, role}]   sessions shared with my email (the Sessions list)
//   access.revokeAll(sessionId)                 every access row of a session (a package-only session going away)
//   access.revoke(row, email)                    take someone off: access row, open invites, WorkDrive permission and change signal (every removal goes through it)
//   access.editFor(row, grant) -> {state, message}   what the reader can do (W162): owner 'active'; Can edit = the grant's state (grants.js) with its words; everyone else 'view'
//   access.people rows also carry edit:{state, message} (the owner's wording); access.pendingRemovals(row) -> [{email, message}] (removed from Greenroom, WorkDrive access still going)
//   makeSessionAccess({ lib, onChange, saysRoom }): saysRoom(sessionKey) is the live room's word. onChange(sessionId, email|null) is awaited after share, unshare, a role change and seedCrew (grants.js checks WorkDrive; it never throws)
const GR = require('./grant-rules');
const { invitedAtOf } = require('./share-mail');
const SR = require('./section-rules');   // the share scope (sections.md SC12 to SC14, SC23)
const LS = require('./library-sync-rules');   // L13: a trashed session reads as not found to everyone but its owner
const MAX_PEOPLE = 50;
const EMAIL_RE = /^[A-Za-z0-9._+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}$/;
const normEmail = (e) => (typeof e === 'string' && EMAIL_RE.test(e.trim()) ? e.trim().toLowerCase() : '');
const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });
const NOT_READY_SCOPE = out(503, { error: "Greenroom can't share parts of a session yet (the LibAccess table needs its scope columns).", code: 'not_ready' });

const parseCrew = (v) => { try { const a = JSON.parse(v); return Array.isArray(a) ? a : []; } catch (_) { return []; } };
const roleOf = (r) => (r === 'operator' ? 'operator' : 'moderator');
// 'view' | 'edit' (default view) -> the LibAccess role.
const accessRole = (r) => (r === 'edit' ? 'editor' : 'invited');
const canEditRole = (role) => role === 'owner' || role === 'editor';
// A room helper's passing row -> what it counts as while the session is open.
const PASSING = { helper: 'crew', 'helper-edit': 'editor' };
const isPassing = (a) => !!a && Object.prototype.hasOwnProperty.call(PASSING, a.role);

// A row that has not ended and was not cancelled: scheduled (started 0) or running.
const openRow = (row) => !(Number(row.ended) > 0) && !(Number(row.cancelled) > 0);
// The planner edits (their LibAccess `editor` comes at start); the named host manages as crew. Only while the row is scheduled or open.
function manageRole(row, who, email) {
  if (!openRow(row)) return null;
  if (row.planner_id && String(row.planner_id) === String(who.userId)) return 'editor';
  if (row.host_email && normEmail(row.host_email) === email) return 'crew';
  return null;
}

function makeSessionAccess({ lib, onChange = null, saysRoom = null }) {
  // Can't be told (no mark, no live room, nothing from the Mac): an everyday session, which is what it always was.
  const isRoom = async (row, rows) => Number(row.room_rec) === 1 || rows.some(isPassing) || !!(saysRoom && row.session_key && await saysRoom(row.session_key));
  const notify = async (sessionId, email) => { if (onChange) { try { await onChange(String(sessionId), email || null); } catch (_) { /* a WorkDrive hiccup never fails the share */ } } };
  async function grantFor(row, who) {
    let role = null, a_ = null, passing = false;
    if (String(row.owner_id) === String(who.userId)) role = 'owner';
    else {
      if (LS.isTrashed(row)) return null;   // L13: in Recently deleted, only the owner can see it
      const email = normEmail(who.email);
      if (!email) return null;
      let a = (await lib.select('LibAccess', { session: row.id, email }))[0];
      if (isPassing(a)) { if (openRow(row)) { passing = true; a = { ...a, role: PASSING[a.role] }; } else a = null; }
      if (a) { role = a.role; a_ = a; }
      else {
        // S23: the planner and the named host manage a scheduled or live session even with no LibAccess row (before the session runs they have none).
        const manage = manageRole(row, who, email);
        if (!manage) return null;
        return { scope: SR.WHOLE, scoped: false, userId: who.userId, email, role: manage, isOwner: false, canEdit: manage === 'editor', canShare: true, canRemove: false, canSetVideo: false, canManagePackage: false, manager: true };
      }
    }
    const isOwner = role === 'owner';
    const scope = role === 'invited' ? SR.scopeOfRow(a_) : SR.WHOLE;
    return {
      scope, scoped: SR.isScoped(scope), userId: who.userId, email: normEmail(who.email), role, isOwner, canEdit: canEditRole(role), canShare: isOwner || (role === 'editor' && !passing), ...(passing ? { passing } : {}),   // LibAccess is the only source of rights: the row's old crew list grants nothing
      canRemove: isOwner, canSetVideo: isOwner, canManagePackage: isOwner,
    };
  }

  // Removed and not asked back: every invite they have here is withdrawn and carries the removed mark (revoke() below, sessions.js I33).
  async function wasRemoved(sessionId, email) {
    const invites = await lib.select('CrewInvite', { session: String(sessionId), email });
    return invites.length > 0 && invites.every((i) => i.state === 'revoked') && invites.some((i) => i.mail_state === 'removed');
  }
  // THE way a person is taken off a session: the access row, the open invites, then the WorkDrive permission and the change signal (onChange, grants.js).
  // Every step runs even when an earlier one failed, and the first failure is thrown, so calling it again finishes the job. The owner's row stays.
  async function revoke(row, rawEmail, { by = '' } = {}) {
    const email = normEmail(rawEmail);
    if (!email) return;
    const session = String(row.id);
    let failed = null;
    const step = async (fn) => { try { await fn(); } catch (e) { failed = failed || e; } };
    await step(async () => { for (const a of await lib.select('LibAccess', { session, email })) if (a.role !== 'owner') await lib.remove('LibAccess', a.id); });
    await step(async () => {
      const invites = await lib.select('CrewInvite', { session, email });
      for (const i of invites) if (i.state !== 'revoked') await lib.update('CrewInvite', i.id, { state: 'revoked', mail_state: 'removed' });
      // While it runs they may still be on the crew list End session seeds from: a person with no invite gets a withdrawn one as the mark.
      if (!invites.length && Number(row.started) > 0 && openRow(row)) await lib.insert('CrewInvite', { session, email, role: 'moderator', state: 'revoked', mail_state: 'removed', token_hash: '', invited_by: String(by), sent_at: 0, joined_at: 0, created: Date.now() });
    });
    await notify(session, email);
    if (failed) throw failed;
  }

  async function seedCrew(sessionId, ownerEmail, crew, byUserId, { room = false } = {}) {
    const existing = await lib.select('LibAccess', { session: sessionId });
    const helpers = room || existing.some(isPassing) ? [] : crew;   // a room: the owner alone
    const wanted = [[ownerEmail, 'owner'], ...helpers.filter((c) => c.email).map((c) => [c.email, c.role === 'operator' ? 'editor' : 'crew'])].filter(([e]) => e);
    for (const [email, role] of wanted) {
      const was = existing.find((a) => a.email === email);
      if (!was && role !== 'owner' && await wasRemoved(sessionId, email)) continue;   // removed while the session ran: End session never puts them back
      if (!was) await lib.insert('LibAccess', { session: sessionId, email, role, invited_by: byUserId });
      else if (was.role === 'crew' && role === 'editor' && was.id) await lib.update('LibAccess', was.id, { role });
    }
    await notify(sessionId, null);
  }

  // S24/S25: a signed-in person who joined the crew gets their access row at once (operator 'editor', moderator 'crew'); a presenter never does, nobody
  // without an email does. An existing row is never lowered; 'crew' becomes 'editor' for an operator. Returns the role written, or ''.
  async function crewJoined(row, user, role) {
    if (!row || !user || (role !== 'operator' && role !== 'moderator')) return '';
    const email = normEmail(user.email);
    if (!email || email === normEmail(row.owner_email)) return '';
    const rows = await lib.select('LibAccess', { session: String(row.id) });
    const room = await isRoom(row, rows);
    const want = room ? (role === 'operator' ? 'helper-edit' : 'helper') : role === 'operator' ? 'editor' : 'crew';
    const was = rows.find((a) => a.email === email);
    if (!was) await lib.insert('LibAccess', { session: String(row.id), email, role: want, invited_by: String(user.userId || user.id || '') });
    else if ((was.role === 'crew' && want === 'editor') || (was.role === 'helper' && want === 'helper-edit')) await lib.update('LibAccess', was.id, { role: want });
    else return '';   // a room never raises what somebody was given on purpose
    await notify(row.id, email);
    return want;
  }
  // S15: the planner keeps Can edit once someone else owns the running session.
  async function planner(row, byUserId) {
    const email = normEmail(row.planner_email);
    if (!email || email === normEmail(row.owner_email)) return;
    const was = (await lib.select('LibAccess', { session: String(row.id), email }))[0];
    if (!was) await lib.insert('LibAccess', { session: String(row.id), email, role: 'editor', invited_by: String(byUserId || '') });
    else if (was.role !== 'editor' && was.role !== 'owner') await lib.update('LibAccess', was.id, { role: 'editor' });
    await notify(row.id, email);
  }

  async function share(row, grant, rawEmail, mode, scope) {
    if (!grant.canShare) return err(403, 'Only the host and people who can edit can share.');
    const email = normEmail(typeof rawEmail === 'function' ? rawEmail() : rawEmail);
    if (!email) return err(400, 'Give an email address.');
    const role = accessRole(mode === 'edit' ? 'edit' : 'view');
    const wantsScope = SR.isScoped(scope);
    if (wantsScope && role !== 'invited') return err(400, 'Section sharing is for Can view.');
    const people = await lib.select('LibAccess', { session: row.id });
    let have = people.find((a) => a.email === email);
    // Shared on purpose with a room's helper: the passing row goes and a real one is made.
    if (isPassing(have)) { await lib.remove('LibAccess', have.id); have = null; }
    if (wantsScope && have && have.role !== 'invited' && have.role !== 'editor') return err(400, 'Section sharing is for Can view.');
    if (!have) {
      if (people.length >= MAX_PEOPLE) return err(409, 'This session is shared with the most people it can be (' + MAX_PEOPLE + ').');
      const cols = wantsScope ? SR.columnsOfScope(scope) : {};
      const made = await lib.insert('LibAccess', { session: row.id, email, role, invited_by: grant.userId, ...cols });
      if (wantsScope) {
        // Fail closed (SC23): a store that kept the row in memory, or does not hold the scope, must not leave a whole share behind.
        const back = made.stored === 'memory' ? null : (await lib.select('LibAccess', { id: made.id }))[0];
        if (!back || !SR.sameScope(SR.scopeOfRow(back), scope) || back.role !== role) { try { await lib.remove('LibAccess', made.id); } catch (_) { /* nothing more to undo */ } return NOT_READY_SCOPE; }
      }
      if (role === 'editor') await notify(row.id, email);
      return out(200, scope === undefined ? { ok: true } : { ok: true, scope: wantsScope ? scope : SR.WHOLE });
    }
    const current = have.role === 'invited' ? SR.scopeOfRow(have) : SR.WHOLE;
    // Given by hand now: it no longer counts as access they got by joining the crew (invited_by = themselves), so a live removal leaves it.
    if (have.role !== 'owner' && String(have.invited_by) !== String(grant.userId)) await lib.update('LibAccess', have.id, { invited_by: grant.userId });
    const changesScope = scope !== undefined && !SR.sameScope(scope, current);
    if (changesScope && !grant.isOwner) return err(403, 'Only the host can change what someone sees.');
    if ((have.role === 'invited' || have.role === 'editor') && have.role !== role && !grant.isOwner) return err(403, 'Only the host can change what someone can do.');
    const patch = {};
    if ((have.role === 'invited' || have.role === 'editor') && have.role !== role) patch.role = role;
    // Can edit people are never limited: a change to Can edit drops the scope.
    if (role === 'editor' && SR.isScoped(current)) Object.assign(patch, SR.columnsOfScope(SR.WHOLE));
    else if (changesScope) Object.assign(patch, SR.columnsOfScope(scope));
    if (Object.keys(patch).length) {
      const before = { role: have.role, ...SR.columnsOfScope(current) };
      await lib.update('LibAccess', have.id, patch);
      if ('scope' in patch) {
        const back = (await lib.select('LibAccess', { id: have.id }))[0];
        const wanted = role === 'editor' ? SR.WHOLE : scope;
        if (!back || !SR.sameScope(back.role === 'invited' ? SR.scopeOfRow(back) : SR.WHOLE, wanted)) {
          try { await lib.update('LibAccess', have.id, before); } catch (_) { /* the read-back below tells the truth */ }
          return NOT_READY_SCOPE;
        }
      }
      await notify(row.id, email);
    }
    return out(200, scope === undefined ? { ok: true } : { ok: true, scope: role === 'invited' ? (changesScope ? scope : current) : SR.WHOLE });
  }

  async function unshare(row, grant, rawEmail) {
    if (!grant.canRemove) return err(403, 'Only the host can remove people.');
    const email = normEmail(typeof rawEmail === 'function' ? rawEmail() : rawEmail);
    if (!email) return err(400, 'Give an email address.');
    const have = (await lib.select('LibAccess', { session: row.id })).find((a) => a.email === email);
    if (have && have.role === 'owner') return err(400, 'The owner stays.');
    await revoke(row, email, { by: grant.userId });   // also with no access row: an earlier, half-finished removal is finished
    return out(200, { ok: true });
  }

  async function editOf(row, role, email, who) {
    if (role === 'passing') return { state: 'view', message: '' };
    if (role === 'owner') return { state: 'active', message: '' };
    if (role !== 'editor') return { state: 'view', message: '' };
    const g = (await lib.select('LibGrant', { session: String(row.id), email }))[0];
    const state = g ? g.state : 'applying';
    return { state, message: GR.message(state, { owner: row.owner_name, code: g ? g.code : '', email, who }) };
  }
  const editFor = (row, grant) => editOf(row, grant.passing ? 'passing' : grant.role, normEmail(grant.email || ''), 'self');
  const people = async (row, me) => {
    const rows = (await lib.select('LibAccess', { session: row.id })).filter((a) => !isPassing(a));
    const out = [];
    for (const a of rows) out.push({ email: a.email, role: a.role, canEdit: canEditRole(a.role), mine: String(a.invited_by) === me.userId, invitedAt: invitedAtOf(a), scope: a.role === 'invited' ? SR.scopeOfRow(a) : SR.WHOLE, edit: await editOf(row, a.role, a.email, 'owner') });
    return out;
  };
  async function pendingRemovals(row) {
    const have = new Set((await lib.select('LibAccess', { session: row.id })).map((a) => a.email));
    return (await lib.select('LibGrant', { session: String(row.id), state: 'removing' })).filter((g) => !have.has(g.email)).map((g) => ({ email: g.email, message: GR.message('removing', { email: g.email, who: 'owner' }) }));
  }

  async function sharedCount(sessionId, me) {
    const own = normEmail(me.email);
    return (await lib.select('LibAccess', { session: String(sessionId) })).filter((a) => a.role !== 'owner' && !isPassing(a) && a.email !== own).length;
  }

  async function grantedTo(me) {
    const email = normEmail(me.email);
    const found = [];
    for (const g of email ? await lib.select('LibAccess', { email }) : []) {
      if (isPassing(g)) {
        const row = (await lib.select('LibSession', { id: String(g.session) }))[0];
        if (row && openRow(row)) found.push({ session: g.session, role: PASSING[g.role] });
      } else found.push({ session: g.session, role: g.role, ...(g.role === 'invited' && SR.isScoped(SR.scopeOfRow(g)) ? { scope: SR.scopeOfRow(g) } : {}) });
    }
    return found;
  }

  async function revokeAll(sessionId) {
    for (const a of await lib.select('LibAccess', { session: String(sessionId) })) await lib.remove('LibAccess', a.id);
  }

  return { grantFor, seedCrew, crewJoined, planner, share, unshare, revoke, people, sharedCount, grantedTo, revokeAll, editFor, pendingRemovals };
}

module.exports = { makeSessionAccess, isPassing, normEmail, EMAIL_RE, parseCrew, roleOf, accessRole, canEditRole, MAX_PEOPLE };
