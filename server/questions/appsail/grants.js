'use strict';
// Edit grants (docs/specs/workdrive-sharing.md W160 to W167): Greenroom's list (LibAccess) is the authority; WorkDrive permissions follow it.
// For every Can edit person this keeps one LibGrant row per (session, email) and makes WorkDrive agree: the OWNER's token shares the
// session's package folder to the editor's Zoho email as Editor, or takes that permission away. Pure decisions are in grant-rules.js.
//   const grants = makeGrants({ libFor, tokenFor, fetch, clock })       tokenFor(userId, req) = workdrive.tokenFor (a lazy arrow: workdrive and grants refer to each other)
//   grants.check({lib, sessionId, email?, req, verify?, force?}) -> [{email, state}]   one session (all its editors and leftover grants, or one email)
//   grants.onUserConnected({lib, userId, email, req})   a person connected WorkDrive: apply everything granted to their email; an owner: finish their sessions' waiting grants
//   grants.sweep(req)                                   throttled (60 s) self-heal: waiting rows, rows unchecked for 6 h, editors who never got a row
//   grants.rowFor(lib, sessionId, email) -> the LibGrant row | null
// LibGrant (Data Store): session, email, user_id, zoho_email, perm_id, state, code, tries, next_at, checked, updated.
// Every check is safe to repeat and to run on two AppSail instances at once (there is no compare-and-swap): the folder's permission list is
// read before anything is added, so a second writer adopts instead of duplicating. A permission Greenroom did not create is never removed:
// it is recorded with an empty perm_id.
// UNVERIFIED in live Zoho: the permission list's shape (GET files/<folder>/permissions), the DELETE answer, folder role 5, and whether
// users/me's email equals the email WorkDrive accepts (see the spec).
const GR = require('./grant-rules');
const PS = require('./package-state');
const { normEmail } = require('./session-access');
const LS = require('./library-sync-rules');

const SWEEP_EVERY_MS = 60 * 1000;
const SWEEP_MAX = 20;
const CALL_TIMEOUT_MS = 10000;
const TRYING = 'trying';   // LibGrant.code while a share call of ours is unanswered

function makeGrants({ libFor, tokenFor, fetch = globalThis.fetch, clock = Date.now } = {}) {
  let lastSweep = 0;
  let sweeping = false;

  // ---- WorkDrive with the owner's token (token stays in this scope; never logged)
  async function call(t, method, path, payload) {
    const headers = { Authorization: 'Zoho-oauthtoken ' + t.accessToken, Accept: 'application/vnd.api+json' };
    if (payload !== undefined) headers['Content-Type'] = 'application/vnd.api+json';
    let res;
    try { res = await fetch(`${t.api}/workdrive/api/v1/${path}`, { method, headers, ...(payload === undefined ? {} : { body: JSON.stringify(payload) }), signal: AbortSignal.timeout(CALL_TIMEOUT_MS) }); } catch (_) { return { status: 0, json: {} }; }
    let json = {};
    try { json = await res.json(); } catch (_) { /* an empty answer (a DELETE) reads as {} */ }
    return { status: res.status, json: json && typeof json === 'object' ? json : {} };
  }
  async function ownerToken(row, req) {
    try {
      const t = await tokenFor(row.owner_id, req);
      if (t.scopes !== undefined && !GR.hasSharingScopes(t.scopes)) return null;   // connected before sharing scopes existed: reconnect
      return t;
    } catch (_) { return null; }
  }

  const rowFor = async (lib, sessionId, email) => (await lib.select('LibGrant', { session: String(sessionId), email }))[0] || null;
  async function save(lib, existing, session, email, patch, now) {
    const row = { session: String(session), email, ...patch, updated: now };
    if (existing) { await lib.update('LibGrant', existing.id, row); return { ...existing, ...row }; }
    const r = await lib.insert('LibGrant', row);
    return { ...row, id: r.id };
  }
  async function linkFor(lib, email) {
    const l = (await lib.select('WorkDriveLink', { email }))[0];
    return l && l.zoho_email ? l : null;
  }

  // One person on one session.
  async function checkOne({ lib, row, pkg, email, req, now, verify, force }) {
    const access = (await lib.select('LibAccess', { session: String(row.id), email }))[0];
    // In Recently deleted only the owner sees it, in WorkDrive too; a restore gives the permission back.
    const want = !!access && access.role === 'editor' && email !== normEmail(row.owner_email) && !LS.isTrashed(row);
    let g = await rowFor(lib, row.id, email);
    // We asked WorkDrive to share and never heard the answer: a permission found for them now is ours (AC6).
    const trying = !!g && g.code === TRYING;
    if (!want && !g) return null;
    const link = want ? await linkFor(lib, email) : null;
    const zoho = link ? String(link.zoho_email).trim().toLowerCase() : (g && g.zoho_email) || '';
    const sameZoho = !!g && !!link && String(g.zoho_email || '').toLowerCase() === zoho;
    const refused = !!g && g.state === 'refused' && sameZoho && !force;
    const d = GR.decide({ want, linked: !!link, copyReady: !!(pkg && PS.isLive(pkg)), permId: g ? g.perm_id || '' : '', state: g ? g.state : '', refused, verify });
    const base = { user_id: link ? String(link.user_id) : (g && g.user_id) || '', zoho_email: zoho, checked: now };
    const put = (patch) => save(lib, g, row.id, email, { perm_id: g ? g.perm_id || '' : '', code: trying ? TRYING : '', tries: 0, next_at: 0, ...base, ...patch }, now);
    const retry = (state, tries) => put({ state, tries, next_at: now + GR.backoffMs(tries) });

    if (d.action === 'forget' && !(trying && zoho && pkg && pkg.folder_id)) { if (g) await lib.remove('LibGrant', g.id); return { email, state: '' }; }
    if (d.action === 'none') {
      if (g && g.state === d.state && g.zoho_email === zoho) { if (g.checked !== now) await lib.update('LibGrant', g.id, { checked: now }); return { email, state: d.state, code: g.code || '' }; }
      const r = await put({ state: d.state, ...(d.state === 'refused' && g ? { code: g.code || '' } : {}), tries: g ? Number(g.tries) || 0 : 0 });
      return { email, state: r.state, code: r.code };
    }

    const t = await ownerToken(row, req);
    if (!t) {
      const state = d.action === 'forget' ? 'removing' : GR.ownerFailed(d.action);
      await put({ state, tries: (g ? Number(g.tries) || 0 : 0) + 1, next_at: now + GR.backoffMs((g ? Number(g.tries) || 0 : 0) + 1) });
      return { email, state };
    }
    const tries = (g ? Number(g.tries) || 0 : 0) + 1;
    const folder = pkg && pkg.folder_id;

    // Removed before the retry: find the permission our unanswered call may have made and take it away.
    if (d.action === 'forget') {
      const listed = await call(t, 'GET', `files/${folder}/permissions`);
      const lc = GR.classify(listed.status, listed.json);
      let gone = lc.kind === 'missing';
      if (lc.kind === 'ok') {
        const mine = GR.parsePerms(listed.json).find((p) => p.email === zoho);
        const c = mine ? GR.classify((await call(t, 'DELETE', `permissions/${encodeURIComponent(mine.id)}`)).status, {}) : { kind: 'ok' };
        gone = c.kind === 'ok' || c.kind === 'missing';
      }
      if (gone) { await lib.remove('LibGrant', g.id); return { email, state: '' }; }
      await retry('removing', tries);
      return { email, state: 'removing' };
    }

    if (d.action === 'remove') {
      const r = await call(t, 'DELETE', `permissions/${encodeURIComponent(g.perm_id)}`);
      const c = GR.classify(r.status, r.json);
      if (c.kind === 'ok' || c.kind === 'missing') { await lib.remove('LibGrant', g.id); return { email, state: '' }; }
      await retry('removing', tries);
      return { email, state: 'removing' };
    }

    // 'add' and 'verify' both read the folder's permissions first.
    const listed = await call(t, 'GET', `files/${folder}/permissions`);
    const lc = GR.classify(listed.status, listed.json);
    if (lc.kind !== 'ok') {
      const state = d.action === 'verify' ? 'active' : lc.kind === 'auth' ? 'owner_offline' : 'applying';
      await put({ state, perm_id: g ? g.perm_id || '' : '', tries, next_at: now + GR.backoffMs(tries) });
      return { email, state };
    }
    const perms = GR.parsePerms(listed.json);
    if (d.action === 'verify' && GR.present(perms, { permId: g.perm_id })) { await put({ state: 'active', perm_id: g.perm_id }); return { email, state: 'active' }; }
    const have = perms.find((p) => p.email === zoho);
    if (have && d.action === 'add') {   // there before any attempt of ours (shared by hand): record it, never remove it. After one of ours: it is ours.
      await put(trying ? { state: 'active', perm_id: have.id, code: '' } : { state: 'active', perm_id: '', code: 'existing' });
      return { email, state: 'active' };
    }
    // Recorded BEFORE the POST: if the answer is lost, the next run knows the permission it finds is ours.
    g = await save(lib, g, row.id, email, { ...base, state: d.action === 'verify' ? g.state : 'applying', perm_id: d.action === 'verify' ? g.perm_id : '', code: TRYING, tries, next_at: now + GR.backoffMs(tries) }, now);
    const res = await call(t, 'POST', 'permissions', { data: { type: 'permissions', attributes: { resource_id: folder, email_id: zoho, shared_type: 'personal', role_id: GR.EDITOR_ROLE, send_notification_mail: false } } });
    const c = GR.classify(res.status, res.json);
    if (c.kind === 'ok') {
      const id = String((res.json.data && res.json.data[0] && res.json.data[0].id) || '');
      if (!id) { await put({ state: 'applying', perm_id: '', code: TRYING, tries, next_at: now + GR.backoffMs(tries) }); return { email, state: 'applying' }; }   // the next run finds it
      await put({ state: 'active', perm_id: id, code: '' });
      return { email, state: 'active' };
    }
    if (c.kind === 'refused' || c.kind === 'unknown_email') { await put({ state: 'refused', code: c.code, perm_id: '' }); return { email, state: 'refused', code: c.code }; }
    const state = c.kind === 'auth' ? 'owner_offline' : 'applying';
    // 401 and 404 are answers: nothing was made. No answer, or a server error, may still have made it.
    const code = c.kind === 'auth' || c.kind === 'missing' ? '' : TRYING;
    await put({ state, perm_id: '', code, tries, next_at: now + GR.backoffMs(tries) });
    return { email, state };
  }

  async function check({ lib, sessionId, email = null, req, verify = false, force = false }) {
    const row = (await lib.select('LibSession', { id: String(sessionId) }))[0];
    if (!row) return [];
    const now = clock();
    const pkg = (await lib.select('LibPackage', { session: String(row.id) }))[0] || null;
    let emails;
    if (email) emails = [normEmail(email)];
    else {
      emails = new Set();
      for (const a of await lib.select('LibAccess', { session: String(row.id) })) if (a.role === 'editor') emails.add(a.email);
      for (const g of await lib.select('LibGrant', { session: String(row.id) })) emails.add(g.email);
      emails = [...emails];
    }
    const out = [];
    for (const e of emails) {
      if (!e) continue;
      try { const r = await checkOne({ lib, row, pkg, email: e, req, now, verify, force }); if (r) out.push(r); } catch (err) { console.error('grant check failed', err && err.message ? err.message : String(err)); }
    }
    return out;
  }

  // The hook the access module calls after share / unshare / role change / seedCrew: never throws.
  const changed = (req) => async (sessionId, email) => {
    try { await check({ lib: libFor(req), sessionId, email: email || null, req }); } catch (e) { console.error('grant hook failed', e && e.message ? e.message : String(e)); }
  };

  // A person (or an owner) connected WorkDrive: grants waiting on them apply now.
  async function onUserConnected({ lib, userId, email, req }) {
    const mail = normEmail(email);
    const sessions = new Set();
    if (mail) {
      for (const a of await lib.select('LibAccess', { email: mail })) if (a.role === 'editor') sessions.add(String(a.session));
      for (const g of await lib.select('LibGrant', { email: mail })) sessions.add(String(g.session));
    }
    for (const s of await lib.select('LibSession', { owner_id: String(userId) })) sessions.add(String(s.id));
    let n = 0;
    for (const id of sessions) {
      if (++n > 50) break;
      await check({ lib, sessionId: id, req, force: false });
    }
  }

  async function sweepRun(req) {
    const lib = libFor(req), now = clock();
    const due = new Map();   // session -> Set(email)
    const add = (g, verify) => { const k = String(g.session); if (!due.has(k)) due.set(k, new Map()); due.get(k).set(g.email, verify); };
    const seen = new Set();
    for (const state of ['applying', 'removing', 'owner_offline']) for (const g of await lib.select('LibGrant', { state })) { seen.add(`${g.session}|${g.email}`); if (Number(g.next_at) <= now) add(g, false); }
    for (const state of ['active', 'needs_connect', 'needs_copy', 'refused']) for (const g of await lib.select('LibGrant', { state })) { seen.add(`${g.session}|${g.email}`); if (now - Number(g.checked || 0) > GR.SWEEP_UNCHECKED_MS) add(g, state === 'active'); }
    for (const a of await lib.select('LibAccess', { role: 'editor' })) if (!seen.has(`${a.session}|${a.email}`)) add(a, false);
    let n = 0;
    for (const [session, emails] of due) {
      for (const [email, verify] of emails) {
        if (++n > SWEEP_MAX) return;
        await check({ lib, sessionId: session, email, req, verify });
      }
    }
  }
  async function sweep(req) {
    const now = clock();
    if (sweeping || now - lastSweep < SWEEP_EVERY_MS) return;
    lastSweep = now; sweeping = true;
    try { await sweepRun(req); } catch (e) { console.error('grant sweep failed', e && e.message ? e.message : String(e)); } finally { sweeping = false; }
  }

  return { check, changed, onUserConnected, sweep, rowFor };
}

module.exports = { makeGrants, SWEEP_EVERY_MS };
