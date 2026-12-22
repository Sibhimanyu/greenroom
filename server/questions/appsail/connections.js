'use strict';
// Connections under the Greenroom account (docs/specs/connections.md, phase 1): one list for the web page and the Mac, WorkDrive's
// state in it, and the encrypted per-account vault of the "use your own app" credentials (Zoom, YouTube).
//   GET    /api/account/connections                       -> {vaultReady, services: [...]}   (cookie or device token; no secret, ever)
//   GET    /api/account/connections/own-app               -> {ownApps: {zoom, youtube}}      DEVICE TOKEN ONLY (the Mac): the fields in full
//   PUT|POST /api/account/connections/<zoom|youtube>/own-app  {fields:{key:value}}   -> the service's public view   ('' clears a field; absent keeps it)
//   DELETE | POST .../<service>/own-app/remove            -> {ok}
//   POST   .../zoom/presence {connected, name, at, ownAppBroken}  -> {ok}   DEVICE TOKEN ONLY: the Mac's Zoom sign-in and own-app health (CM1)
// Who is the Mac: auth.userFor sets `deviceId` only for a valid `Authorization: Bearer <device token>` (a DeviceLink row). A browser
// session (cookie) never has one, and a bearer header replaces the cookie, so a page cannot be a Mac. The secret route and the secrets
// in it answer 403 `mac_only` to a cookie, and these routes send no CORS headers. Writes from a page also need `X-Greenroom: 1`.
// Removing keeps a tombstone row (`creds` = `removed.<ms>`); GET own-app answers {removed:true, at} for it until a save clears it.
// Table ConnectionVault (columns in server/questions/README.md): one row per user and service; `creds` is the encrypted blob.
const R = require('./connections-rules');
const { fromOurPage } = require('./auth');
const WD = require('./workdrive-rules');
const { isProduction } = require('./environment');

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });

function makeConnections({ auth, libFor, env = process.env, clock = Date.now } = {}) {
  const rowOf = async (lib, userId, service) => (await lib.select('ConnectionVault', { user_id: String(userId), service }))[0] || null;

  // The fields of a row: {fields} | {broken: true} (a row we cannot read: the key changed or the blob is damaged) | {} (no row).
  function open(row, userId, service) {
    if (!row) return {};
    const removed = R.tombstoneAt(row.creds);
    if (removed) return { removed, row };
    const fields = R.decryptFields(row.creds, userId, service, env);
    return fields ? { fields, row } : { broken: true, row };
  }
  const ownAppView = (service, o) => {
    const set = !!(o.fields && Object.values(o.fields).some((v) => v));
    return { set, broken: !!o.broken, removed: !!o.removed, fields: R.publicFields(service, o.fields), updated: o.row ? Number(o.row.updated) || 0 : 0, lastUsed: o.row ? Number(o.row.last_used) || 0 : 0 };
  };

  async function list(me, req) {
    const lib = libFor(req);
    const services = [];
    for (const id of R.SERVICES) {
      if (id === 'workdrive') {
        const link = (await lib.select('WorkDriveLink', { user_id: me.userId }))[0] || null;
        const dc = link && link.dc ? String(link.dc).toUpperCase() : '';
        services.push({ id, name: R.NAMES[id], connected: !!link, mail: !!link && WD.hasMailScopes(link.scopes), mailState: link ? WD.mailStateOf(link.scopes) : '', configured: WD.readConfig(env, { production: isProduction(req) }).configured, label: link ? (dc ? 'Zoho WorkDrive · ' + dc : 'Zoho WorkDrive') : '', since: link ? Number(link.created) || 0 : 0, lastUsed: 0, comingSoon: false, ownApp: null });
      } else {
        const ownApp = ownAppView(id, open(await rowOf(lib, me.userId, id), me.userId, id));
        const svc = { id, name: R.NAMES[id], connected: false, configured: true, label: '', since: 0, lastUsed: 0, comingSoon: true, ownApp };
        if (id === 'zoom') {
          // What this person's Mac says about Zoom (CM1); an own app that failed its check is a problem only while it is still saved.
          const pr = R.readPresence(((await rowOf(lib, me.userId, R.PRESENCE_SERVICE)) || {}).creds);
          svc.mac = pr ? { connected: pr.connected, name: pr.name, at: pr.at } : null;
          svc.problem = pr && pr.ownAppBroken && ownApp.set ? 'own_app_broken' : null;
        }
        services.push(svc);
      }
    }
    return out(200, { vaultReady: !!R.keyOf(env), services });
  }

  async function macPull(me, req) {
    if (!me.deviceId) return err(403, 'Only a signed-in Mac can read these.', 'mac_only');
    const lib = libFor(req), now = clock();
    const ownApps = {};
    for (const s of R.OWN_APP_SERVICES) {
      const o = open(await rowOf(lib, me.userId, s), me.userId, s);
      if (o.fields) {
        ownApps[s] = { fields: R.macFields(s, o.fields), updated: Number(o.row.updated) || 0 };
        libFor({ headers: req.headers }).update('ConnectionVault', o.row.id, { last_used: now }).catch(() => {});
      } else if (o.removed) ownApps[s] = { removed: true, at: o.removed, fields: R.macFields(s, {}), updated: 0 };
      else ownApps[s] = { fields: R.macFields(s, {}), updated: 0, ...(o.broken ? { broken: true } : {}) };
    }
    return out(200, { ownApps });
  }

  async function write(me, req, service, body) {
    if (!R.hasOwnApp(service)) return err(404, 'not found');
    if (!R.keyOf(env)) return err(503, "Saving your own app isn't set up on the server yet.", 'not_configured');
    const s = R.sanitizePatch(service, body);
    if (s.error) return err(400, s.error);
    const lib = libFor(req), now = clock();
    const o = open(await rowOf(lib, me.userId, service), me.userId, service);
    const fields = R.mergeFields(service, o.fields, s.patch);
    if (!Object.keys(fields).length) {
      if (o.row && !o.removed) await tombstoneRow(lib, me.userId, service, o.row, now);
      return out(200, { ownApp: ownAppView(service, {}) });
    }
    const creds = R.encryptFields(fields, me.userId, service, env);
    if (service === 'zoom') await clearBroken(lib, me.userId, now);
    if (o.row) await lib.update('ConnectionVault', o.row.id, { creds, updated: now });
    else await lib.insert('ConnectionVault', { user_id: String(me.userId), service, creds, created: now, updated: now, last_used: 0 });
    return out(200, { ownApp: ownAppView(service, { fields, row: { updated: now, last_used: o.row ? o.row.last_used : 0 } }) });
  }

  // Removing leaves a tombstone (see connections-rules.js) so the removal sticks on every Mac.
  async function tombstoneRow(lib, userId, service, row, now) {
    const creds = R.tombstone(now);
    if (row) await lib.update('ConnectionVault', row.id, { creds, updated: now });
    else await lib.insert('ConnectionVault', { user_id: String(userId), service, creds, created: now, updated: now, last_used: 0 });
  }

  // The Mac's own report (device token only): signed in to Zoom or not, as whom, and whether its own Zoom app keys failed their check.
  async function presence(me, req, body) {
    if (!me.deviceId) return err(403, 'Only a signed-in Mac can say this.', 'mac_only');
    const lib = libFor(req), now = clock();
    const p = R.presenceFrom(body, now);
    const creds = R.presenceBlob(p);
    const row = await rowOf(lib, me.userId, R.PRESENCE_SERVICE);
    if (row) await lib.update('ConnectionVault', row.id, { creds, updated: now });
    else await lib.insert('ConnectionVault', { user_id: String(me.userId), service: R.PRESENCE_SERVICE, creds, created: now, updated: now, last_used: 0 });
    return out(200, { ok: true });
  }

  // New keys are untried: the Mac's earlier "broken" no longer says anything about them (CM3).
  async function clearBroken(lib, userId, now) {
    const row = await rowOf(lib, userId, R.PRESENCE_SERVICE), pr = row && R.readPresence(row.creds);
    if (pr && pr.ownAppBroken) await lib.update('ConnectionVault', row.id, { creds: R.presenceBlob({ c: pr.connected, n: pr.name, a: pr.at, b: 0 }), updated: now });
  }

  async function remove(me, req, service) {
    if (!R.hasOwnApp(service)) return err(404, 'not found');
    const lib = libFor(req), now = clock();
    await tombstoneRow(lib, me.userId, service, await rowOf(lib, me.userId, service), now);
    return out(200, { ok: true });
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, body = {} }) {
    const m = /^\/api\/account\/connections((?:\/[a-z-]+)*)\/?$/.exec(path || '');
    if (!m) return null;
    const parts = m[1].split('/').filter(Boolean);
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    // A cookie-signed write must come from our own page (custom header, no CORS preflight allowed); a device token is not ambient.
    const guard = () => (!me.deviceId && !fromOurPage(headers) ? err(403, 'forbidden') : null);
    try {
      if (parts.length === 0) return method === 'GET' || method === 'HEAD' ? await list(me, req) : err(405, 'method not allowed');
      if (parts.length === 1 && parts[0] === 'own-app') return method === 'GET' ? await macPull(me, req) : err(405, 'method not allowed');
      if (parts.length === 2 && parts[0] === 'zoom' && parts[1] === 'presence') return method === 'POST' ? await presence(me, req, body) : err(405, 'method not allowed');
      if (parts.length >= 2 && parts[1] === 'own-app' && R.isService(parts[0])) {
        const service = parts[0];
        if (parts.length === 2) {
          if (method === 'PUT' || method === 'POST') return guard() || await write(me, req, service, body);
          if (method === 'DELETE') return guard() || await remove(me, req, service);
          return err(405, 'method not allowed');
        }
        if (parts.length === 3 && parts[2] === 'remove') return method === 'POST' ? guard() || await remove(me, req, service) : err(405, 'method not allowed');
      }
      return err(404, 'not found');
    } catch (e) {
      console.error('connections error', e && e.message ? e.message : String(e));
      return err(503, 'That did not work. Try again.');
    }
  }
  return { handle };
}

module.exports = { makeConnections };
