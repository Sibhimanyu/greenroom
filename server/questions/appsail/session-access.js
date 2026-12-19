'use strict';
// Who may do what with a saved session: the ONE place for the access policy (docs/specs/accounts.md A4 to A7, workdrive-sharing.md).
// library.js and packages.js ask this module; they never read LibAccess or compare roles themselves.
//
//   const access = makeSessionAccess({ lib });            // lib = libstore.js (the real store or the test's fake backend); one per request
//   access.grantFor(row, who)  -> null | {userId, role, isOwner, canEdit, canShare, canRemove, canSetVideo, canManagePackage}
//        who = {userId, email}; a preview ticket's claims map to it ({userId: c.u, email: c.e}). null = no access (callers answer 404,
//        the same as a session that is not there).
//        role: 'owner' | 'crew' | 'invited' | 'editor' (the LibAccess row; the owner is by owner_id).
//        canShare (W150): the owner, or anyone with Can edit (role 'editor'; an operator gets 'editor' from seedCrew; a crew-list operator also
//        counts). Can view ('invited') and moderators ('crew') cannot invite. An editor may invite as Can view or Can edit, but only the owner
//        changes the role of someone who already has access. canRemove, canSetVideo, canManagePackage: the owner only.
//        canEdit: owner or 'editor' (a saved version may be sent back).
//   access.seedCrew(sessionId, ownerEmail, crew, byUserId)  End session: owner row + every signed-in crew member
//        (operator -> 'editor', moderator -> 'crew'; an existing 'crew' row upgrades to 'editor' for an operator; nobody twice).
//   access.share(row, grant, email, 'view'|'edit') / access.unshare(row, grant, email) -> {status, body}
//        share: only 'invited'/'editor' rows change role; unshare: the owner row stays. `email` may be a function (read after the permission check).
//   access.people(row, me) -> [{email, role, canEdit, mine}]   (what the share sheet lists)
//   access.sharedCount(sessionId, me) -> people besides the owner and me
//   access.grantedTo(me) -> [{session, role}]   sessions shared with my email (the Sessions list)
//   access.revokeAll(sessionId)                 every access row of a session (a package-only session going away)
//   access.editFor(row, grant) -> {state, message}   what the reader can do (W162): owner 'active'; Can edit = the grant's state (grants.js) with its words; everyone else 'view'
//   access.people rows also carry edit:{state, message} (the owner's wording); access.pendingRemovals(row) -> [{email, message}] (removed from Greenroom, WorkDrive access still going)
//   makeSessionAccess({ lib, onChange }): onChange(sessionId, email|null) is awaited after share, unshare, a role change and seedCrew (grants.js checks WorkDrive; it never throws)
const GR = require('./grant-rules');
const MAX_PEOPLE = 50;
const EMAIL_RE = /^[A-Za-z0-9._+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}$/;
const normEmail = (e) => (typeof e === 'string' && EMAIL_RE.test(e.trim()) ? e.trim().toLowerCase() : '');
const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });

const parseCrew = (v) => { try { const a = JSON.parse(v); return Array.isArray(a) ? a : []; } catch (_) { return []; } };
const roleOf = (r) => (r === 'operator' ? 'operator' : 'moderator');
// 'view' | 'edit' (default view) -> the LibAccess role.
const accessRole = (r) => (r === 'edit' ? 'editor' : 'invited');
const canEditRole = (role) => role === 'owner' || role === 'editor';

function makeSessionAccess({ lib, onChange = null }) {
  const notify = async (sessionId, email) => { if (onChange) { try { await onChange(String(sessionId), email || null); } catch (_) { /* a WorkDrive hiccup never fails the share */ } } };
  const crewRole = (row, who) => {
    const email = normEmail(who.email);
    const c = parseCrew(row.crew).find((x) => email && normEmail(x.email) === email);
    return c ? roleOf(c.role) : null;
  };

  async function grantFor(row, who) {
    let role = null;
    if (String(row.owner_id) === String(who.userId)) role = 'owner';
    else {
      const email = normEmail(who.email);
      if (!email) return null;
      const a = (await lib.select('LibAccess', { session: row.id, email }))[0];
      if (!a) return null;
      role = a.role;
    }
    const isOwner = role === 'owner';
    return {
      userId: who.userId, email: normEmail(who.email), role, isOwner, canEdit: canEditRole(role), canShare: isOwner || role === 'editor' || crewRole(row, who) === 'operator',
      canRemove: isOwner, canSetVideo: isOwner, canManagePackage: isOwner,
    };
  }

  async function seedCrew(sessionId, ownerEmail, crew, byUserId) {
    const wanted = [[ownerEmail, 'owner'], ...crew.filter((c) => c.email).map((c) => [c.email, c.role === 'operator' ? 'editor' : 'crew'])].filter(([e]) => e);
    const existing = await lib.select('LibAccess', { session: sessionId });
    for (const [email, role] of wanted) {
      const was = existing.find((a) => a.email === email);
      if (!was) await lib.insert('LibAccess', { session: sessionId, email, role, invited_by: byUserId });
      else if (was.role === 'crew' && role === 'editor' && was.id) await lib.update('LibAccess', was.id, { role });
    }
    await notify(sessionId, null);
  }

  async function share(row, grant, rawEmail, mode) {
    if (!grant.canShare) return err(403, 'Only the host and people who can edit can share.');
    const email = normEmail(typeof rawEmail === 'function' ? rawEmail() : rawEmail);
    if (!email) return err(400, 'Give an email address.');
    const role = accessRole(mode === 'edit' ? 'edit' : 'view');
    const people = await lib.select('LibAccess', { session: row.id });
    const have = people.find((a) => a.email === email);
    if (!have) {
      if (people.length >= MAX_PEOPLE) return err(409, 'This session is shared with the most people it can be (' + MAX_PEOPLE + ').');
      await lib.insert('LibAccess', { session: row.id, email, role, invited_by: grant.userId });
      if (role === 'editor') await notify(row.id, email);
    } else if ((have.role === 'invited' || have.role === 'editor') && have.role !== role) {
      if (!grant.isOwner) return err(403, 'Only the host can change what someone can do.');
      await lib.update('LibAccess', have.id, { role });
      await notify(row.id, email);
    }
    return out(200, { ok: true });
  }

  async function unshare(row, grant, rawEmail) {
    if (!grant.canRemove) return err(403, 'Only the host can remove people.');
    const email = normEmail(typeof rawEmail === 'function' ? rawEmail() : rawEmail);
    if (!email) return err(400, 'Give an email address.');
    const have = (await lib.select('LibAccess', { session: row.id })).find((a) => a.email === email);
    if (!have) return out(200, { ok: true });
    if (have.role === 'owner') return err(400, 'The owner stays.');
    await lib.remove('LibAccess', have.id);
    await notify(row.id, email);
    return out(200, { ok: true });
  }

  async function editOf(row, role, email, who) {
    if (role === 'owner') return { state: 'active', message: '' };
    if (role !== 'editor') return { state: 'view', message: '' };
    const g = (await lib.select('LibGrant', { session: String(row.id), email }))[0];
    const state = g ? g.state : 'applying';
    return { state, message: GR.message(state, { owner: row.owner_name, code: g ? g.code : '', email, who }) };
  }
  const editFor = (row, grant) => editOf(row, grant.role, normEmail(grant.email || ''), 'self');
  const people = async (row, me) => {
    const rows = await lib.select('LibAccess', { session: row.id });
    const out = [];
    for (const a of rows) out.push({ email: a.email, role: a.role, canEdit: canEditRole(a.role), mine: String(a.invited_by) === me.userId, edit: await editOf(row, a.role, a.email, 'owner') });
    return out;
  };
  async function pendingRemovals(row) {
    const have = new Set((await lib.select('LibAccess', { session: row.id })).map((a) => a.email));
    return (await lib.select('LibGrant', { session: String(row.id), state: 'removing' })).filter((g) => !have.has(g.email)).map((g) => ({ email: g.email, message: GR.message('removing', { email: g.email, who: 'owner' }) }));
  }

  async function sharedCount(sessionId, me) {
    const own = normEmail(me.email);
    return (await lib.select('LibAccess', { session: String(sessionId) })).filter((a) => a.role !== 'owner' && a.email !== own).length;
  }

  async function grantedTo(me) {
    const email = normEmail(me.email);
    return email ? (await lib.select('LibAccess', { email })).map((g) => ({ session: g.session, role: g.role })) : [];
  }

  async function revokeAll(sessionId) {
    for (const a of await lib.select('LibAccess', { session: String(sessionId) })) await lib.remove('LibAccess', a.id);
  }

  return { grantFor, seedCrew, share, unshare, people, sharedCount, grantedTo, revokeAll, editFor, pendingRemovals };
}

module.exports = { makeSessionAccess, normEmail, EMAIL_RE, parseCrew, roleOf, accessRole, canEditRole, MAX_PEOPLE };
