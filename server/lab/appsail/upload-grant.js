'use strict';
// The host's lasting second permission (lab-crew.md CR40): create files only, kept in LabUploadPermission with the refresh token encrypted as the
// main WorkDrive connection's is (WORKDRIVE_TOKEN_KEY), and the short-lived passes minted from it. It lives exactly as long as that connection:
// disconnected, reconnected or another account, and it is removed when next looked at. Zoho is not asked to revoke it (upload-permission.js).
// Never log a token, an id or an address.
const WR = require('./workdrive-rules');
const { sameAccount } = require('./upload-permission');
const D = require('./lab-drive');

const TABLE = 'LabUploadPermission';
const SPARE_MS = 5 * 60 * 1000;    // a pass with less life than this is not handed out again
const AGAIN_MS = 60 * 1000;        // a laptop that asks for a new one cannot make Zoho mint more often than this
const GONE = ['invalid_code', 'invalid_grant', 'invalid_token'];

function makeUploadGrant({ libFor, workdrive, env = process.env, clock = Date.now, send }) {
  const passes = new Map();   // userId -> {token, until, at, row}
  const rowsOf = (lib, userId) => lib.select(TABLE, { user_id: String(userId) });

  async function forget(userId, req) {
    const lib = libFor(req);
    for (const r of await rowsOf(lib, userId)) await lib.remove(TABLE, r.id);
    passes.delete(String(userId));
  }

  // The permission that still stands beside this person's connection, or null.
  async function find(userId, req) {
    if (!userId) return null;
    const lib = libFor(req);
    const row = (await rowsOf(lib, userId))[0];
    if (!row) return null;
    const link = await D.linkOf(lib, userId);
    if (link && row.dc === link.dc && String(row.zuid || '') === String(link.zuid || '') && !(Number(link.created) > Number(row.created))) return row;
    await forget(userId, req);
    return null;
  }
  const has = async (userId, req) => !!(await find(userId, req));

  // From the consent's finish. '' when kept; 'other_account' when the approving account is not the connected one.
  async function keep({ req, userId, link, dc, refresh, access, facts }) {
    const main = await workdrive.tokenFor(userId, req);
    const auth = (token) => ({ Authorization: 'Zoho-oauthtoken ' + token, Accept: 'application/vnd.api+json' });
    const fail = () => { throw new Error('no folder'); };
    const must = async (method, url, { json } = {}) => {
      const r = await send({ method, url, headers: { ...auth(main.accessToken), ...(json ? { 'Content-Type': 'application/vnd.api+json' } : {}) }, ...(json ? { body: JSON.stringify({ data: json }) } : {}) });
      if (!r.status || r.status >= 300) fail();
      return r;
    };
    const drive = D.foldersOf(main, must, fail);
    const folder = await drive.make(await drive.home(), 'Greenroom upload check ' + clock().toString(36));
    let same = false;
    try {
      same = await sameAccount((id) => {
        const u = D.uploadOf(main, id, 'check.txt', 'check', { replace: false, edge: 'greenroom-' + clock().toString(36) });
        return send({ method: 'POST', url: u.url, headers: { ...auth(access), ...u.headers }, body: u.body });
      }, folder);
    } finally {
      await drive.trash(folder).catch(() => {});   // a leftover folder is not a reason to lose the answer
    }
    if (!same) return 'other_account';
    await forget(userId, req);
    await libFor(req).insert(TABLE, { user_id: String(userId), dc, zuid: String(link.zuid || ''), refresh_token: WR.encryptToken(refresh, env), scopes: facts.scopes.join(',').slice(0, 255), created: clock() });
    return '';
  }

  // A pass for a laptop: {token, expiresIn (seconds), dc} | null (no permission). Held in memory until it is nearly over.
  async function pass(userId, req, { fresh = false } = {}) {
    const row = await find(userId, req);
    if (!row) return null;
    const now = clock();
    let p = passes.get(String(userId));
    if (!p || p.row !== row.id || p.until - now < SPARE_MS || (fresh && now - p.at >= AGAIN_MS)) {
      const c = WR.readConfig(env);
      const r = await send({
        method: 'POST', url: WR.hostsFor(row.dc).accounts + '/oauth/v2/token', headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ client_id: c.clientId, client_secret: c.clientSecret, grant_type: 'refresh_token', refresh_token: WR.decryptToken(row.refresh_token, env) || '' }).toString(),
      });
      const j = r.json || {};
      if (GONE.includes(j.error)) { await forget(userId, req); return null; }
      if (r.status !== 200 || !j.access_token) throw Object.assign(new Error('no pass'), { code: 'zoho' });
      p = { token: String(j.access_token), until: now + (Number(j.expires_in_sec || j.expires_in) || 3600) * 1000, at: now, row: row.id };
      passes.set(String(userId), p);
    }
    return { token: p.token, expiresIn: Math.max(0, Math.floor((p.until - now) / 1000)), dc: row.dc };
  }

  // What the purge sweeps: permissions whose connection has gone, for hosts who never came back.
  async function sweep(req) {
    for (const r of await libFor(req).select(TABLE, {})) await find(r.user_id, req);
  }

  return { has, keep, pass, forget, sweep };
}

module.exports = { makeUploadGrant, TABLE };
