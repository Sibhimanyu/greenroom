'use strict';
// The second WorkDrive consent (lab-crew.md CR40): create files only (upload-permission-rules.js). The same Zoho client as the main
// connection, its own redirect address. What is under way rides with the browser, encrypted (the state Zoho gives back, and a cookie), so any
// server instance can take the next step; nothing of it is stored or logged.
//   POST /api/labs/upload-permission/start {lasting: true, next?} -> {url}: Zoho's consent page, and a cookie that ties the answer to this browser
//   GET  /api/labs/upload-permission/callback  -> 302 to the page that asked: keeps Zoho's code for `finish`, exchanges nothing
//   POST /api/labs/upload-permission/finish    -> {ok}: the signed-in person and browser that started it take the permission
// The approving account: Zoho's answer does not name it without one more scope. Here the data centre must be the main connection's, and
// sameAccount() proves the rest by writing where only the main account can.
// finish hands the permission to `keep` (upload-grant.js), which holds it for as long as the WorkDrive connection.
// A refresh token dropped here is not revoked: Zoho's documents do not say that revoking one leaves the client's other tokens (the main
// connection) alone.
const crypto = require('node:crypto');
const S = require('./sealing');
const { fromOurPage } = require('./auth');
const { mayUseLabs, labDomains } = require('./lab-who');
const R = require('./upload-permission-rules');
const WR = require('./workdrive-rules');
const { isProduction } = require('./environment');

const out = (status, body, extra = {}) => ({ status, body, ...extra });
const err = (status, error, code) => out(status, { error, code });

// A page of the live session pages or the Recordings list, and nothing else.
const CODE_MS = 2 * 60 * 1000;   // from Zoho's answer to the page asking to finish
const pageOf = (v) => (typeof v === 'string' && /^(\/live\/(\?[A-Za-z0-9=&_-]{0,100})?|\/recordings\/)$/.test(v) ? v : '/live/');

function makeUploadPermission({ auth, libFor, env = process.env, clock = Date.now, send, keep }) {
  // WORKDRIVE_TOKEN_KEY is the same on every instance; Development without it derives from the client secret, as connecting does.
  const sealed = () => S.box(S.keyFrom(env.WORKDRIVE_TOKEN_KEY || env.ZOHO_CLIENT_SECRET || '', 'greenroom-lab', 'upload-consent'));
  const seal = (what, data, life) => sealed().seal(JSON.stringify({ ...data, x: clock() + life }), what);
  const open = (what, value) => {
    const text = sealed().open(value, what);
    if (!text) return null;
    const d = JSON.parse(text);
    return d.x > clock() ? d : null;
  };
  const config = (req) => ({ ...WR.readConfig(env, { production: isProduction(req) }), origin: R.originOf(env) });
  const linkOf = async (req, userId) => (await libFor(req).select('WorkDriveLink', { user_id: String(userId) }))[0] || null;
  const secure = () => R.originOf(env).startsWith('https:');
  const leave = (word, next = '') => {
    const to = next || '/live/';
    return out(302, null, { redirect: to + (to.includes('?') ? '&' : '?') + 'allow=' + word });
  };

  async function token(accounts, fields, signal) {
    const c = config();
    const r = await send({ method: 'POST', url: accounts + '/oauth/v2/token', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ client_id: c.clientId, client_secret: c.clientSecret, ...fields }).toString(), signal });
    const j = r.json || {};
    return { status: r.status, ms: r.ms, json: j, ok: r.status === 200 && !j.error && !!j.access_token };
  }
  const factsOf = (j) => ({ expiresIn: Number(j.expires_in_sec || j.expires_in) || 0, scopes: R.scopesIn(j.scope), apiDc: j.api_domain ? WR.dcFromHost(j.api_domain) : '' });

  async function start({ me, req, body }) {
    if (!body || body.lasting !== true) return err(404, 'not found', 'not_found');
    const c = config(req);
    if (!c.configured || !c.origin) return err(503, 'The upload permission is not set up on the server.', 'not_configured');
    if (!(await linkOf(req, me.userId))) return err(409, 'Connect WorkDrive first.', 'not_connected');
    const nonce = crypto.randomBytes(32).toString('base64url');
    const state = seal('state', { u: me.userId, h: R.hashOf(nonce), n: pageOf(body.next) }, R.STATE_MS);
    if (!state) return err(503, 'The upload permission is not set up on the server.', 'not_configured');
    return out(200, { url: R.authUrl({ accounts: WR.ENTRY_ACCOUNTS, clientId: c.clientId, origin: c.origin, state }) }, { headers: { 'Set-Cookie': R.cookie(nonce, secure()) } });
  }

  async function callback({ req, query }) {
    const s = open('state', String(query.state || ''));
    const nonce = R.cookieOf(req.headers);
    if (!s) return leave('expired');
    if (!nonce || R.hashOf(nonce) !== s.h) return leave('other', s.n);   // another browser cannot use it
    // The sign-in cookie may not come along from Zoho's page (finish asks again); when it does, it must be the person who started.
    let me = null;
    try { me = await auth.userFor(req); } catch (_) { /* finish asks */ }
    if (me && me.userId !== s.u) return leave('other', s.n);
    if (query.error) return leave(query.error === 'access_denied' ? 'declined' : WR.looksLikeAdminBlock(query.error + ' ' + (query.error_description || '')) ? 'blocked' : 'failed', s.n);
    const server = String(query['accounts-server'] || '');
    const dc = server ? WR.dcFromHost(server) : WR.dcFromHost(WR.ENTRY_ACCOUNTS);
    if (!dc || typeof query.code !== 'string' || !query.code || query.code.length > 400) return leave('failed', s.n);
    // Zoho takes a code once, so a finish played again gets nothing.
    const code = seal('code', { u: s.u, h: s.h, code: query.code, accounts: WR.hostsFor(dc).accounts, dc: server ? dc : WR.resolveDc({ location: query.location }) || dc }, CODE_MS);
    return { ...leave('finish', s.n), headers: { 'Set-Cookie': R.codeCookie(code, secure()) } };
  }

  async function finish({ me, req }) {
    const c = open('code', R.codeOf(req.headers));
    if (!c || c.u !== me.userId || R.hashOf(R.cookieOf(req.headers)) !== c.h) return err(410, 'That ran out. Press Allow uploads again.', 'expired');
    const link = await linkOf(req, me.userId);
    if (!link) return err(409, 'Connect WorkDrive first.', 'not_connected');
    const t = await token(c.accounts, { grant_type: 'authorization_code', redirect_uri: R.redirectUri(R.originOf(env)), code: c.code });
    if (!t.ok || !t.json.refresh_token) return err(502, 'Zoho refused the permission. Press Allow uploads again.', 'refused');
    const facts = factsOf(t.json);
    const dc = facts.apiDc || c.dc;
    if (dc !== link.dc) return err(409, 'That was another Zoho account than the one WorkDrive is connected with. Sign in to that one and press Allow uploads again.', 'other_account');
    const done = () => out(200, { ok: true }, { headers: { 'Set-Cookie': [R.cookie('', secure(), 0), R.codeCookie('', secure(), 0)] } });
    const why = await keep({ req, userId: me.userId, link, dc, refresh: String(t.json.refresh_token), access: String(t.json.access_token), facts }).catch(() => 'failed');
    if (why === 'other_account') return err(409, 'That was another Zoho account than the one WorkDrive is connected with. Sign in to that one and press Allow uploads again.', why);
    return why ? err(502, 'That did not work. Press Allow uploads again.', 'refused') : done();
  }

  async function handle({ route, method, me, req, query = {}, body = {} }) {
    if (route === 'callback') return method === 'GET' ? callback({ req, query }) : err(405, 'method not allowed', 'method');
    if (method !== 'POST') return err(405, 'method not allowed', 'method');
    if (route === 'start') return start({ me, req, body });
    if (route === 'finish') return finish({ me, req });
    return err(404, 'not found', 'not_found');
  }

  // The routes with their door: signed in on the web, of the allowed domains, from our page. The callback is Zoho's and has its own.
  async function route({ path, method, req, query = {}, body = {} }) {
    const what = path.slice(R.BASE.length + 1);
    if (what === 'callback') return handle({ route: what, method, req, query });
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.', 'signed_out');
    if (me.deviceId) return err(403, 'Open this in a browser.', 'forbidden');
    if (!mayUseLabs(me.email, labDomains(env.LAB_EMAIL_DOMAINS))) return err(403, 'This account cannot use Greenroom Lab.', 'labs_domain');
    if (method !== 'GET' && !fromOurPage(req.headers || {})) return err(403, 'forbidden', 'forbidden');
    return handle({ route: what, method, me, req, body });
  }

  return { handle, route };
}

// True only if this token can write into a folder that only the main account can write into (one it has just made, shared with nobody).
async function sameAccount(upload, folderId) {
  const r = await upload(folderId);
  return r.status >= 200 && r.status < 300;
}

module.exports = { makeUploadPermission, sameAccount };
