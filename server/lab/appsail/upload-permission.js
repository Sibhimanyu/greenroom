'use strict';
// The second WorkDrive consent (lab-crew.md CR40): create files only (upload-permission-rules.js). The same Zoho client as the main
// connection, its own redirect address. Everything is in this process's memory: nothing is stored, logged or sent to a page.
//   POST /api/labs/upload-permission/start {kind?: 'bytes'} -> {url}: Zoho's consent page, and a cookie that ties the answer to this browser
//   GET  /api/labs/upload-permission/callback  -> 302 to `back`: keeps Zoho's code for `finish`, exchanges nothing
//   POST /api/labs/upload-permission/finish    -> {ok}: the signed-in person and browser that started it take the permission
// The approving account: Zoho's answer does not name it without one more scope. Here the data centre must be the main connection's, and
// sameAccount() proves the rest by writing where only the main account can.
//   grantFor(userId) -> {facts, access(signal), fresh(signal), drop()} | null
// A refresh token dropped here is not revoked: Zoho's documents do not say that revoking one leaves the client's other tokens (the main
// connection) alone.
const crypto = require('node:crypto');
const R = require('./upload-permission-rules');
const WR = require('./workdrive-rules');
const { isProduction } = require('./environment');

const out = (status, body, extra = {}) => ({ status, body, ...extra });
const err = (status, error, code) => out(status, { error, code });

function makeUploadPermission({ auth, libFor, env = process.env, clock = Date.now, send, back = '/upload-trial/' }) {
  const states = new Map();    // state -> {userId, nonce, until}
  const codes = new Map();     // userId -> {nonce, code, accounts, until}
  const grants = new Map();    // userId -> {refresh, access, accounts, dc, facts, until}

  const config = (req) => ({ ...WR.readConfig(env, { production: isProduction(req) }), origin: R.originOf(env) });
  const sweep = () => { for (const m of [states, codes, grants]) for (const [k, v] of m) if (v.until <= clock()) m.delete(k); };
  const linkOf = async (req, userId) => (await libFor(req).select('WorkDriveLink', { user_id: String(userId) }))[0] || null;
  const secure = () => R.originOf(env).startsWith('https:');
  const leave = (word) => out(302, null, { redirect: back + '?allow=' + word });

  async function token(accounts, fields, signal) {
    const c = config();
    const r = await send({ method: 'POST', url: accounts + '/oauth/v2/token', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ client_id: c.clientId, client_secret: c.clientSecret, ...fields }).toString(), signal });
    const j = r.json || {};
    return { status: r.status, ms: r.ms, json: j, ok: r.status === 200 && !j.error && !!j.access_token };
  }
  const factsOf = (j) => ({ expiresIn: Number(j.expires_in_sec || j.expires_in) || 0, scopes: R.scopesIn(j.scope), apiDc: j.api_domain ? WR.dcFromHost(j.api_domain) : '' });

  async function start({ me, req, body }) {
    const c = config(req);
    if (!c.configured || !c.origin) return err(503, 'The upload permission is not set up on the server.', 'not_configured');
    if (!(await linkOf(req, me.userId))) return err(409, 'Connect WorkDrive first.', 'not_connected');
    const state = crypto.randomBytes(32).toString('base64url'), nonce = crypto.randomBytes(32).toString('base64url');
    states.set(state, { userId: me.userId, nonce: R.hashOf(nonce), until: clock() + R.STATE_MS });
    return out(200, { url: R.authUrl({ accounts: WR.ENTRY_ACCOUNTS, clientId: c.clientId, origin: c.origin, state, kind: body && body.kind }) }, { headers: { 'Set-Cookie': R.cookie(nonce, secure()) } });
  }

  async function callback({ req, query }) {
    const s = states.get(String(query.state || ''));
    const nonce = R.cookieOf(req.headers);
    if (!s) return leave('expired');
    if (!nonce || R.hashOf(nonce) !== s.nonce) return leave('other');   // another browser cannot use it up
    // The sign-in cookie may not come along from Zoho's page (finish asks again); when it does, it must be the person who started.
    let me = null;
    try { me = await auth.userFor(req); } catch (_) { /* finish asks */ }
    if (me && me.userId !== s.userId) return leave('other');
    states.delete(String(query.state));
    if (query.error) return leave(query.error === 'access_denied' ? 'declined' : WR.looksLikeAdminBlock(query.error + ' ' + (query.error_description || '')) ? 'blocked' : 'failed');
    const server = String(query['accounts-server'] || '');
    const dc = server ? WR.dcFromHost(server) : WR.dcFromHost(WR.ENTRY_ACCOUNTS);
    if (!dc || typeof query.code !== 'string' || !query.code || query.code.length > 400) return leave('failed');
    codes.set(s.userId, { nonce: s.nonce, code: query.code, accounts: WR.hostsFor(dc).accounts, dc: server ? dc : WR.resolveDc({ location: query.location }) || dc, until: clock() + 2 * 60 * 1000 });
    return leave('finish');
  }

  async function finish({ me, req }) {
    const c = codes.get(me.userId);
    if (!c || R.hashOf(R.cookieOf(req.headers)) !== c.nonce) return err(410, 'That ran out. Press Allow uploads again.', 'expired');
    codes.delete(me.userId);
    const link = await linkOf(req, me.userId);
    if (!link) return err(409, 'Connect WorkDrive first.', 'not_connected');
    const t = await token(c.accounts, { grant_type: 'authorization_code', redirect_uri: R.redirectUri(R.originOf(env)), code: c.code });
    if (!t.ok || !t.json.refresh_token) return err(502, 'Zoho refused the permission. Press Allow uploads again.', 'refused');
    const facts = factsOf(t.json);
    const dc = facts.apiDc || c.dc;
    if (dc !== link.dc) return err(409, 'That was another Zoho account than the one WorkDrive is connected with. Sign in to that one and press Allow uploads again.', 'other_account');
    const life = facts.expiresIn || 3600;
    grants.set(me.userId, { refresh: String(t.json.refresh_token), access: String(t.json.access_token), accounts: c.accounts, dc, facts, accessUntil: clock() + life * 1000, until: clock() + R.GRANT_MS });
    return out(200, { ok: true }, { headers: { 'Set-Cookie': R.cookie('', secure(), 0) } });
  }

  // The permission of this person, for one run. A run that takes it holds it until drop(), however long that is.
  function grantFor(userId) {
    sweep();
    const g = grants.get(userId);
    if (!g) return null;
    const fresh = async (signal) => {
      const t = await token(g.accounts, { grant_type: 'refresh_token', refresh_token: g.refresh }, signal);
      if (t.ok) { g.access = String(t.json.access_token); g.facts = { ...g.facts, ...factsOf(t.json) }; }
      return { ok: t.ok, status: t.status, ms: t.ms, json: t.json, facts: factsOf(t.json), token: t.ok ? g.access : '' };
    };
    return { facts: g.facts, dc: g.dc, access: () => g.access, fresh, hold: () => { g.until = Infinity; }, drop: () => { grants.delete(userId); g.refresh = g.access = ''; } };
  }
  const has = (userId) => { sweep(); return grants.has(userId); };

  async function handle({ route, method, me, req, query = {}, body = {} }) {
    sweep();
    if (route === 'callback') return method === 'GET' ? callback({ req, query }) : err(405, 'method not allowed', 'method');
    if (method !== 'POST') return err(405, 'method not allowed', 'method');
    if (route === 'start') return start({ me, req, body });
    if (route === 'finish') return finish({ me, req });
    return err(404, 'not found', 'not_found');
  }

  return { handle, grantFor, has };
}

// True only if this token can write into a folder that only the main account can write into (one it has just made, shared with nobody).
async function sameAccount(upload, folderId) {
  const r = await upload(folderId);
  return r.status >= 200 && r.status < 300;
}

module.exports = { makeUploadPermission, sameAccount };
