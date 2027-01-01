'use strict';
// The upload trial's routes (lab-app.js mounts them only with LAB_UPLOAD_TRIAL=1), and the consent's beside them.
//   GET  /api/labs/upload-trial          -> {configured, connected, allowed, busy, running, results}
//   POST /api/labs/upload-trial/run {wait?}, /stop
// Signed in on the web, of the allowed domains. One run at a time, in this process, in the background: the page asks how it goes (and so
// keeps the instance awake, and gives the run a fresh request to reach the tables with). Results are in memory and only for who ran it.
const R = require('./upload-permission-rules');
const WR = require('./workdrive-rules');
const { makeUploadPermission } = require('./upload-permission');
const { makeHttp } = require('./upload-http');
const { runTrial } = require('./upload-trial-run');
const { verdict, codeOf } = require('./upload-trial-rules');
const { fromOurPage } = require('./auth');
const { mayUseLabs, labDomains } = require('./lab-who');
const { isProduction } = require('./environment');

const err = (status, error, code) => ({ status, body: { error, code } });
const PERMISSION = R.BASE + '/', TRIAL = '/api/labs/upload-trial';

function makeUploadTrial({ auth, libFor, workdrive, env = process.env, clock = Date.now, send = makeHttp(), sleep = (ms) => new Promise((r) => setTimeout(r, ms)), unit, waitMs }) {
  const permission = makeUploadPermission({ auth, libFor, env, clock, send });
  const results = new Map();   // userId -> {startedAt, endedAt, rows, verdict}
  let current = null;          // {userId, req, stop}

  const linkOf = async (req, userId) => (await libFor(req).select('WorkDriveLink', { user_id: String(userId) }))[0] || null;

  // Whether the main connection's own refresh token still works, asked past every cache. Nothing is stored or removed, whatever Zoho says.
  async function renewMain(userId, req, signal) {
    const c = WR.readConfig(env, { production: isProduction(req) });
    const link = await linkOf(req, userId);
    const hosts = link && WR.hostsFor(link.dc);
    if (!hosts) return { ok: false, status: 0, code: '' };
    const r = await send({ method: 'POST', url: hosts.accounts + '/oauth/v2/token', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ grant_type: 'refresh_token', client_id: c.clientId, client_secret: c.clientSecret, refresh_token: WR.decryptToken(link.refresh_token, env) || '' }).toString(), signal });
    return { ok: r.status === 200 && !!(r.json && r.json.access_token), status: r.status, code: codeOf(r.json) };
  }

  function start(me, req, wait) {
    const grant = permission.grantFor(me.userId);
    if (!grant) return err(409, 'Press Allow uploads first.', 'not_allowed');
    grant.hold();
    const stop = new AbortController();
    const res = { startedAt: clock(), endedAt: 0, wait, rows: [], verdict: null };
    const run = current = { userId: me.userId, req, stop };
    results.set(me.userId, res);
    const record = (row) => { if (res.rows.length < 400) res.rows.push({ at: Math.round((clock() - res.startedAt) / 1000), ...row }); };
    run.done = runTrial({
      main: () => workdrive.tokenFor(me.userId, run.req), grant, send, origin: R.originOf(env), record, signal: stop.signal, sleep, clock, wait,
      renewMain: (signal) => renewMain(me.userId, run.req, signal), ...(unit ? { unit } : {}), ...(waitMs !== undefined ? { waitMs } : {}),
    }).then((found) => { res.verdict = { ...verdict(found), mainStillWorks: found.mainStillWorks ?? null, folderTrashed: found.trashed ?? null }; })
      .catch((e) => console.error('upload trial failed', e && e.name))
      .finally(() => { grant.drop(); res.endedAt = clock(); current = null; });
    return { status: 200, body: { ok: true } };
  }

  async function route({ method, path, req, query, body }) {
    const headers = req.headers || {};
    const consent = path.startsWith(PERMISSION) ? path.slice(PERMISSION.length) : '';
    if (consent === 'callback') return permission.handle({ route: consent, method, req, query });
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.', 'signed_out');
    if (me.deviceId) return err(403, 'Open this in a browser.', 'forbidden');
    if (!mayUseLabs(me.email, labDomains(env.LAB_EMAIL_DOMAINS))) return err(403, 'This account cannot use Greenroom Lab.', 'labs_domain');
    if (method !== 'GET' && !fromOurPage(headers)) return err(403, 'forbidden', 'forbidden');
    if (current && current.userId === me.userId) current.req = req;
    if (consent) return permission.handle({ route: consent, method, me, req, body });
    if (method === 'GET' && path === TRIAL) {
      const running = !!current && current.userId === me.userId;
      const configured = !!(WR.readConfig(env, { production: isProduction(req) }).configured && R.originOf(env));
      return { status: 200, body: { configured, connected: running || !!(await linkOf(req, me.userId)), allowed: permission.has(me.userId), running, busy: !!current && !running, results: results.get(me.userId) || null } };
    }
    if (method === 'POST' && path === TRIAL + '/run') {
      if (current) return err(409, 'A trial is already running.', 'busy');
      if (!(await linkOf(req, me.userId))) return err(409, 'Connect WorkDrive first.', 'not_connected');
      if (current) return err(409, 'A trial is already running.', 'busy');
      return start(me, req, body.wait === true);
    }
    if (method === 'POST' && path === TRIAL + '/stop') {
      if (!current || current.userId !== me.userId) return err(409, 'Nothing is running.', 'idle');
      current.stop.abort();
      return { status: 200, body: { ok: true } };
    }
    return err(404, 'not found', 'not_found');
  }

  const mine = (path) => path === TRIAL || path.startsWith(TRIAL + '/') || path.startsWith(PERMISSION);
  return { mine, route, permission, idle: async () => { if (current) await current.done; } };
}

module.exports = { makeUploadTrial };
