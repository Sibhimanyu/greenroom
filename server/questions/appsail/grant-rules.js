'use strict';
// Pure rules for edit grants (docs/specs/workdrive-sharing.md W160 to W167, W172): Greenroom's list (LibAccess) says who may edit;
// WorkDrive permissions follow it. No network, no tables. grants.js does the I/O and calls these.
//
//   decide({want, linked, copyReady, permId, state, refused, verify}) -> {action, state}
//        want       the person is Can edit (LibAccess role 'editor'; the owner never needs a grant)
//        linked     their WorkDrive is connected and their Zoho email is known
//        copyReady  the session's cloud copy is committed
//        permId     the WorkDrive permission id Greenroom made ('' = none, or one adopted from someone else: never ours to remove)
//        state      the LibGrant state now ('' = no row)
//        refused    Zoho refused this very email already (sticky until their Zoho email changes)
//        verify     read the folder's permissions and re-add ours when missing
//        action: 'add' | 'remove' | 'verify' | 'forget' (drop the row, nothing in WorkDrive) | 'none'; state = what the row says if the action is not done.
//   ownerFailed(action) -> the state when the OWNER's WorkDrive cannot be reached for that action
//   firstError(json) -> {id, title} | null     (Zoho: {errors:[{id:'R910', title}]})
//   isRefusal(code) / classify(status, json) -> {kind:'ok'|'auth'|'refused'|'unknown_email'|'missing'|'transient', code}
//   parsePerms(json) -> [{id, email, role}]    (GET files/<folder>/permissions)
//   present(perms, {permId, zohoEmail}) -> bool   match by permission id, else by the stored Zoho email
//   backoffMs(tries)
//   message(state, {owner, code, email, who}) -> the plain sentence (who 'self' = the person; 'owner' = the owner reading about someone)
//   hasSharingScopes(scopes)

const STATES = ['needs_connect', 'needs_copy', 'applying', 'active', 'refused', 'owner_offline', 'removing'];
const REFUSALS = ['R905', 'R910', 'R911', 'R914', 'R952', 'R953', 'R955', 'R956', 'R260', 'R971', 'R973', 'R974'];
const UNKNOWN_EMAIL = 'R214';
const SHARING_SCOPES = ['WorkDrive.files.sharing.CREATE', 'WorkDrive.files.sharing.READ', 'WorkDrive.files.sharing.DELETE'];
const EDITOR_ROLE = 5;   // UNVERIFIED for folders: the doc shows 5 = Edit for folders
const SWEEP_UNCHECKED_MS = 6 * 3600 * 1000;

const isRefusal = (code) => REFUSALS.includes(String(code || ''));

function decide({ want, linked, copyReady, permId = '', state = '', refused = false, verify = false }) {
  if (!want) return permId ? { action: 'remove', state: 'removing' } : { action: 'forget', state: '' };
  if (permId) return { action: verify ? 'verify' : 'none', state: 'active' };
  if (state === 'active') return { action: 'none', state: 'active' };   // an adopted permission (not ours): nothing to do
  if (refused) return { action: 'none', state: 'refused' };
  if (!linked) return { action: 'none', state: 'needs_connect' };
  if (!copyReady) return { action: 'none', state: 'needs_copy' };
  return { action: 'add', state: 'applying' };
}
const ownerFailed = (action) => (action === 'remove' ? 'removing' : action === 'verify' ? 'active' : 'owner_offline');

const firstError = (json) => {
  const e = json && Array.isArray(json.errors) ? json.errors[0] : null;
  return e && e.id ? { id: String(e.id), title: String(e.title || '') } : null;
};
function classify(status, json) {
  if (status >= 200 && status < 300) return { kind: 'ok', code: '' };
  const e = firstError(json);
  const code = e ? e.id : '';
  if (code === UNKNOWN_EMAIL) return { kind: 'unknown_email', code };
  if (isRefusal(code)) return { kind: 'refused', code };
  if (status === 401) return { kind: 'auth', code };
  if (status === 404) return { kind: 'missing', code };
  return { kind: 'transient', code };
}

function parsePerms(json) {
  const list = json && Array.isArray(json.data) ? json.data : [];
  return list.map((p) => {
    const a = (p && p.attributes) || {};
    return { id: String((p && p.id) || ''), email: String(a.email_id || a.email || a.user_email || '').trim().toLowerCase(), role: Number(a.role_id) || 0 };
  }).filter((p) => p.id || p.email);
}
function present(perms, { permId = '', zohoEmail = '' } = {}) {
  if (permId) return perms.some((p) => p.id === String(permId));
  const e = String(zohoEmail || '').trim().toLowerCase();
  return !!e && perms.some((p) => p.email === e);
}
const backoffMs = (tries) => Math.min(30 * 60 * 1000, 30000 * 2 ** Math.max(0, Math.min(6, tries - 1)));

const first = (name) => String(name || '').trim().split(/\s+/)[0] || 'The owner';
function message(state, { owner = '', code = '', email = '', who = 'self' } = {}) {
  const o = first(owner), x = email || 'that email';
  if (who === 'owner') {
    const p = String(email || 'They').split('@')[0] || 'They';
    switch (state) {
      case 'needs_connect': return `${p} hasn't connected WorkDrive yet, so they can only view for now.`;
      case 'needs_copy': return `${p} can edit once you save this session to the cloud.`;
      case 'applying': return `Getting WorkDrive edit access ready for ${p}...`;
      case 'refused': return code === UNKNOWN_EMAIL ? `Zoho doesn't know the email ${x}, so ${p} can only view.` : `${p} can only view: Zoho refused to share with them (outside the organisation).`;
      case 'owner_offline': return 'Reconnect WorkDrive in Greenroom so editors can get access.';
      case 'removing': return `${p} still has WorkDrive access until you reconnect WorkDrive.`;
      default: return '';
    }
  }
  switch (state) {
    case 'needs_connect': return 'Connect WorkDrive to edit this session. Until then you can view it.';
    case 'needs_copy': return `You can edit once ${o} saves this session to the cloud.`;
    case 'applying': return 'Getting edit access in WorkDrive...';
    case 'refused':
      return code === UNKNOWN_EMAIL
        ? `Zoho doesn't know the email ${x}. Connect WorkDrive with the account you use in Zoho.`
        : `${o}'s Zoho organisation doesn't allow sharing outside it, so you can view this session but not edit it. Ask ${o} to allow outside sharing, or connect a WorkDrive in the same organisation.`;
    case 'owner_offline': return `${o} needs to reconnect WorkDrive in Greenroom before you can edit.`;
    case 'removing': return '';
    default: return '';
  }
}
// What the person acts as: only an active grant edits; every other state acts as Can view (W162).
const actsAsEditor = (state) => state === 'active';
const hasSharingScopes = (scopes) => {
  const have = String(scopes || '').split(/[\s,]+/);
  return SHARING_SCOPES.every((s) => have.includes(s) || have.includes('WorkDrive.files.sharing.ALL'));
};

module.exports = { STATES, REFUSALS, UNKNOWN_EMAIL, SHARING_SCOPES, EDITOR_ROLE, SWEEP_UNCHECKED_MS, isRefusal, decide, ownerFailed, firstError, classify, parsePerms, present, backoffMs, message, actsAsEditor, hasSharingScopes };
