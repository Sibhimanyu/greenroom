'use strict';
// The host's lasting second permission (lab-crew.md CR40): create files only, kept in LabUploadPermission with the refresh token encrypted as the
// main WorkDrive connection's is (WORKDRIVE_TOKEN_KEY), and the short-lived passes minted from it. It lives exactly as long as that connection:
// disconnected, reconnected or another account, and it is removed when next looked at. Zoho is not asked to revoke it (upload-permission.js).
// Never log a token, an id or an address.
const WR = require('./workdrive-rules');
const { sameAccount } = require('./upload-permission');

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
    const link = (await lib.select('WorkDriveLink', { user_id: String(userId) }))[0];
    if (link && row.dc === link.dc && String(row.zuid || '') === String(link.zuid || '') && !(Number(link.created) > Number(row.created))) return row;
    await forget(userId, req);
    return null;
  }
  const has = async (userId, req) => !!(await find(userId, req));

  // From the consent's finish. '' when kept; 'other_account' when the approving account is not the connected one.
  async function keep({ req, userId, link, dc, refresh, access, facts }) {
    const main = await workdrive.tokenFor(userId, req);
    const auth = (token) => ({ Authorization: 'Zoho-oauthtoken ' + token, Accept: 'application/vnd.api+json' });
    const api = (p) => `${main.api}/workdrive/api/v1/${p}`;
    const json = (method, url, data) => send({ method, url, headers: { ...auth(main.accessToken), 'Content-Type': 'application/vnd.api+json' }, body: JSON.stringify({ data }) });
    const who = await send({ url: api('users/me'), headers: auth(main.accessToken) });
    const me = who.json && who.json.data;
    const home = me && me.attributes && me.attributes.preferred_org_info && me.attributes.preferred_org_info.privatespace_id;
    const parent = home || await privateSpace(send, api, auth(main.accessToken), me && me.id);
    if (!parent) throw new Error('no private space');
    const made = await json('POST', api('files'), { attributes: { parent_id: parent, name: 'Greenroom upload check ' + clock().toString(36) }, type: 'files' });
    const folder = made.json && made.json.data && made.json.data.id;
    if (!folder) throw new Error('no folder');
    let same = false;
    try {
      same = await sameAccount((id) => {
        const edge = 'greenroom-' + clock().toString(36);
        const body = `--${edge}\r\nContent-Disposition: form-data; name="parent_id"\r\n\r\n${id}\r\n--${edge}\r\nContent-Disposition: form-data; name="override-name-exist"\r\n\r\nfalse\r\n--${edge}\r\nContent-Disposition: form-data; name="content"; filename="check.txt"\r\nContent-Type: application/octet-stream\r\n\r\ncheck\r\n--${edge}--\r\n`;
        return send({ method: 'POST', url: api('upload'), headers: { ...auth(access), 'Content-Type': 'multipart/form-data; boundary=' + edge }, body });
      }, folder);
    } finally {
      await json('PATCH', api(`files/${folder}`), { attributes: { status: '51' }, type: 'files' });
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

async function privateSpace(send, api, headers, zuid) {
  if (!zuid) return '';
  const r = await send({ url: api(`users/${zuid}/privatespace`), headers });
  const d = r.json && r.json.data;
  return String((Array.isArray(d) ? d[0] && d[0].id : d && d.id) || '');
}

module.exports = { makeUploadGrant, TABLE };
