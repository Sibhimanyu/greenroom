'use strict';
// Greenroom Lab's own AppSail app (docs/specs/lab-web.md). The same Catalyst project as Greenroom, so the same Data Store and the same people;
// its own address, code and limits. Greenroom's modules come in by ../build.sh. It serves:
//   /, /session/?id=, /deleted/          the pages (files copied into ./public)
//   /api/lab/...                         lab.js
//   /api/labs/...                        labs.js (the pages) and, under /api/labs/agent/, labs-agent.js (the laptops)
//   /api/labs/live/...                   live.js (live sessions, ../API-live.md); the laptops' part of them comes through labs-agent.js
//   /api/labs/upload-permission/...      the host's create-only upload permission (CR40, upload-permission.js); laptops upload recordings
//                                        through /api/labs/agent/upload (recording-upload.js)
//   /api/account/me                      who is signed in: the web sign-in, or a linked Mac's device token
//   /app/link, /api/account/link...      signing the Lab Mac app in, on Lab's own page (auth.js: the same routes, limits and DeviceLink table as
//                                        Greenroom's); only an account of LAB_EMAIL_DOMAINS can allow it
//   /api/account/devices/current/revoke  the Mac app signs out
//   /upload-trial/, /api/labs/upload-trial...   the trial of that permission; only with LAB_UPLOAD_TRIAL=1, else 404
//   /api/workdrive/status, /api/directory/search|recent|people   what the Share dialog asks
//   /api/workdrive/connect, /app/account/...   sent on to Greenroom (GREENROOM_ORIGIN): Zoho's redirect address is registered there;
//                                        a POST connect answers that address
//   POST /api/internal/lab-purge         the scheduled purge and grants sweep (header x-purge-secret = PURGE_SECRET)
//   POST /api/internal/lab-create-link   a link to create a lab with, LA11 (header x-create-secret = CREATE_LINK_SECRET; ../create-link.sh)
//   /health
// makeLabApp({ storeFor, tablesFor?, libFor?, auth?, clock?, env?, fetch?, root? }) -> { handler, modules }. app.js passes the real store; tests pass fakes.
const crypto = require('node:crypto');
const { makeAuth, fromOurPage } = require('./auth');
const T = require('./store-trouble');
const { makeLib, makeMemory, OPTIONAL_READS } = require('./libstore');
const { LIB_TABLES } = require('./store');
const { makeLiveCache, makeMemoryCache } = require('./live-cache');
const { makeWorkDrive } = require('./workdrive');
const { makeDirectory } = require('./directory');
const { makeZohoMail } = require('./zoho-mail');
const { makeSessions } = require('./sessions');
const { readBody, readRaw } = require('./body');
const { serveStatic } = require('./static');
const { isProduction } = require('./environment');
const { clientIp, makeLimits } = require('./limits');
const { makeLab } = require('./lab');
const { makeLabLib, TABLES, LABS_TABLES, LIVE_TABLES, UPLOAD_TABLES } = require('./lab-lib');
const { makeRecordingList } = require('./recording-list');
const { makeLabs } = require('./labs');
const { makeLabsAgent, BODY_MAX, SIGNAL_BODY_MAX } = require('./labs-agent');
const { makeLabsStore } = require('./labs-store');
const { makeLaptopStatus, makeStatusCache } = require('./laptop-status');
const { makeCare } = require('./labs-care');
const { makeCodes } = require('./labs-codes');
const { makeLinks } = require('./labs-links');
const L = require('./labs-rules');
const { labDomains, mayUseLabs } = require('./lab-who');
const { refusal: oldApp, removed: gone } = require('./lab-version');
const { makeLive } = require('./live');
const { makeLiveLog } = require('./live-log');
const { makePermits } = require('./live-permit');
const { makeUploadTrial } = require('./upload-trial');
const { makeUploadPermission } = require('./upload-permission');
const { makeUploadGrant } = require('./upload-grant');
const { makeRecordingUpload } = require('./recording-upload');
const { makeHttp } = require('./upload-http');
const { BASE: PERMISSION } = require('./upload-permission-rules');
const { resolve: fileFor } = require('./static-rules');

// Greenroom's store only opens the tables it knows; Lab's four are added to this app's copy. Until they are made, reading one finds nothing.
for (const t of Object.values(TABLES)) {
  if (!LIB_TABLES.includes(t)) LIB_TABLES.push(t);
  OPTIONAL_READS.add(t);
}
// The tables of labs are not optional to read: until one is made, Production answers 503 rather than "nobody" or "free".
for (const t of [...LABS_TABLES, ...LIVE_TABLES, ...UPLOAD_TABLES]) if (!LIB_TABLES.includes(t)) LIB_TABLES.push(t);

function json(res, asked, said, headers = {}) {
  const { status, body } = T.answer(res.req, { status: asked, body: said });   // a failed store is 503, whatever the route made of it
  res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers });
  res.end(JSON.stringify(body));
}
const broke = (res, what, e) => {
  console.error(what, e && e.message ? e.message : String(e));
  if (!res.headersSent) json(res, 500, { error: 'internal error' }); else res.destroy();
};

function makeLabApp({ storeFor, tablesFor = null, libFor: libForIn = null, auth: authIn = null, clock = Date.now, env = process.env, fetch = undefined, root = undefined, trialOptions = {}, uploadSend = trialOptions.send || makeHttp(), uploadBig = undefined, cacheSegment = env.LIVE_CACHE_SEGMENT } = {}) {
  // Said at start, so that a forgotten setting is seen in the logs. Without it nobody may use Lab here (lab-who.js).
  if (!labDomains(env.LAB_EMAIL_DOMAINS).length) console.warn('LAB_EMAIL_DOMAINS has no domain: nobody may use Lab');
  let lastReq = null;
  const sdkFor = () => (lastReq ? require('zcatalyst-sdk-node').initialize(lastReq, { scope: 'admin' }) : null);
  const liveCache = cacheSegment ? makeLiveCache({ segment: cacheSegment, clock, sdkFor }) : makeMemoryCache({ clock });
  const memory = makeMemory();
  const libFor = libForIn || ((req) => makeLib({ backend: storeFor(req).lib, memory, strict: isProduction(req), onNotReady: (write) => T.mark(req, 'not_ready', write) }));
  // One Catalyst project, so a segment set on both apps is one store, and auth.js's keys are the same on both: Lab's sign-in links carry a prefix,
  // or Greenroom's approve page (which has no domain rule) could allow a sign-in that was started here.
  const linkCache = { get: (k) => liveCache.get('lab:' + k), put: (k, v, o) => liveCache.put('lab:' + k, v, o), del: (k) => liveCache.del('lab:' + k) };
  const auth = authIn || makeAuth({ libFor, clock, liveCache: linkCache });
  const limits = makeLimits();
  const net = fetch ? { fetch } : {};
  // The person's WorkDrive connection, made on Greenroom's address, is read (and its access token renewed) with the same keys.
  let uploads = null;
  const workdrive = makeWorkDrive({ auth, libFor, env, cache: liveCache, clock, ...net });
  const tokenFor = (userId, req) => workdrive.tokenFor(userId, req);
  const directory = makeDirectory({ auth, libFor: (req) => makeLabLib(libFor(req)), workdrive: { tokenFor }, ...net });
  // Greenroom's own way of sending (the person's Zoho Mail, else MAIL_FROM), from its sessions module; nothing else of that module is used.
  const zohoMail = makeZohoMail({ tokenFor, ...net });
  const sessions = makeSessions({ clock, auth, libFor, mailFrom: () => env.MAIL_FROM || '', inviterMail: ({ req, me, to, subject, html }) => zohoMail.sendAs({ userId: me.userId, email: me.email, req, to, subject, html }) });
  // live sessions are made below; the list of recordings asks them at the time of a request.
  const recordings = { session: (...x) => live.recordings.session(...x), ofPlace: (...x) => live.recordings.ofPlace(...x), recent: (...x) => live.recordings.recent(...x), gone: (...x) => live.recordings.gone(...x), laptop: (...x) => live.recordings.laptop(...x), needs: (...x) => uploads.needs(...x), sweepWords: (req) => live.sweepWords(req) };
  const lab = makeLab({ auth, libFor, workdrive, env, clock, live: recordings, ...net, deliver: (o) => sessions.deliver(o), notifyOwner: (o) => sessions.sendPlain(o) });

  // CR42: laptops' status goes to the cache only when there is a real one; else every check-in is written to its row.
  const status = makeLaptopStatus({ cache: cacheSegment ? makeStatusCache({ segment: cacheSegment, sdkFor, clock }) : null, clock });
  const labsStore = makeLabsStore({ libFor, tablesFor, clock, status });
  const codes = makeCodes({ env });
  const care = makeCare({ clock, ...net });
  const permits = makePermits({ env });
  // CR40: the host's second permission, and the uploads of recordings that use it.
  const grant = makeUploadGrant({ libFor: (req) => makeLabLib(libFor(req)), workdrive, env, clock, send: uploadSend });
  const permission = makeUploadPermission({ auth, libFor, env, clock, send: uploadSend, keep: grant.keep, trial: env.LAB_UPLOAD_TRIAL === '1' });
  const live = makeLive({ care,
    auth, store: labsStore, log: makeLiveLog({ tablesFor, clock }), permits, env, clock, deliver: (o) => sessions.deliver(o),
    mayUpload: grant.has, statuses: (req, session, takes) => uploads.statuses(req, session, takes),
  });
  uploads = makeRecordingUpload({ libFor, workdrive, grant, packages: lab.packages, takeFor: live.takeFor, filed: live.filed, laptopOf: recordings.laptop, env, clock, send: uploadSend, ...(uploadBig ? { big: uploadBig } : {}) });
  const list = makeRecordingList({ live: recordings, clock });
  const unsent = (req, place) => list.unsent({ lib: makeLabLib(libFor(req)), req, place });
  const links = makeLinks({ permits });
  const labs = makeLabs({ auth, store: labsStore, care, codes, links, live, unsent, env, clock, deliver: (o) => sessions.deliver(o) });
  const agent = makeLabsAgent({ store: labsStore, care, codes, live, status, uploads, env, clock, deliver: (o) => sessions.deliver(o) });

  const trial = env.LAB_UPLOAD_TRIAL === '1' ? makeUploadTrial({ auth, libFor, workdrive, env, clock, permission, send: uploadSend, ...trialOptions }) : null;

  const greenroom = String(env.GREENROOM_ORIGIN || '').replace(/\/+$/, '');
  const toGreenroom = (res, path) => {
    if (!greenroom) return json(res, 404, { error: 'not found' });
    res.writeHead(302, { Location: greenroom + path, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
    res.end();
  };

  // A route for whoever runs the server. The same answer for "no secret set", a wrong secret and a wrong method: nothing to learn from outside.
  const hasSecret = (req, header, want = '') => {
    const hash = (v) => crypto.createHash('sha256').update(String(v)).digest();
    return !!want && req.method === 'POST' && crypto.timingSafeEqual(hash(req.headers[header] || ''), hash(want));
  };

  // LA11: nothing here is logged, neither the link nor the address it is for.
  async function createLink(req, res) {
    if (!hasSecret(req, 'x-create-secret', env.CREATE_LINK_SECRET)) return json(res, 404, { error: 'not found' });
    const body = await readBody(req, 2000);
    const email = body && L.memberEmail(body.email, labDomains(env.LAB_EMAIL_DOMAINS));
    if (!email) return json(res, 400, { error: 'An email address of your company (LAB_EMAIL_DOMAINS) is needed.' });
    const origin = String(env.LAB_ORIGIN || '').replace(/\/+$/, '');
    if (!origin || !links.ready) return json(res, 503, { error: 'LAB_ORIGIN and LAB_PERMIT_KEY must be set.' });
    const { link, ends } = links.make(email, clock());
    return json(res, 200, { link: origin + '/new/#' + link, ends });
  }

  async function scheduledPurge(req, res) {
    if (!hasSecret(req, 'x-purge-secret', env.PURGE_SECRET)) return json(res, 404, { error: 'not found' });
    await grant.sweep(req).catch((e) => console.error('upload permission sweep failed', e && (e.code || e.name)));
    return json(res, 200, { purged: await lab.sweepNow(req) });
  }

  // The playing video and a list thumbnail: a signed address in place of the cookie, checked by packages.js (the same serving as server-app.js).
  async function media(req, res, url, id, what) {
    if (req.method !== 'GET' && req.method !== 'HEAD') return json(res, 405, { error: 'method not allowed' });
    const ticket = url.searchParams.get('t');
    const r = what === 'thumb' ? await lab.packages.thumb({ sessionId: id, ticket, req }) : await lab.packages.stream({ sessionId: id, ticket, range: req.headers.range, req });
    res.writeHead(r.status, r.headers);
    const done = r.done || (() => {});
    if (!r.body || req.method === 'HEAD') { done(); return res.end(); }
    res.on('close', done);
    r.body.on('error', () => res.destroy());
    r.body.pipe(res);
  }

  async function labRoute(req, res, url) {
    const found = /^\/api\/lab\/sessions\/([0-9m]{1,24})\/(preview\/stream|thumb)\/?$/.exec(url.pathname);
    if (found) return media(req, res, url, found[1], found[2]);
    const body = req.method === 'POST' || req.method === 'PATCH' ? await readBody(req, 20000) : {};
    if (body === null) return json(res, 400, { error: 'bad request' });
    const r = await lab.handle({ method: req.method, path: url.pathname, req, query: Object.fromEntries(url.searchParams), body });
    if (!r) return json(res, 404, { error: 'not found' });
    if (!r.stream) return json(res, r.status, r.body, r.headers);
    res.writeHead(r.status, r.headers);
    res.on('close', r.done);
    r.body.on('error', () => res.destroy());
    r.body.pipe(res);
  }

  async function labsRoute(req, res, url) {
    const p = url.pathname, ip = clientIp(req);
    if (p.startsWith(PERMISSION + '/')) {
      const body = req.method === 'POST' ? await readBody(req, 2000) : {};
      if (body === null) return json(res, 400, { error: 'bad request', code: 'bad_request' });
      const r = await permission.route({ method: req.method, path: p, req, query: Object.fromEntries(url.searchParams), body });
      if (!r.redirect) return json(res, r.status, r.body, r.headers);
      res.writeHead(r.status, { ...r.headers, Location: r.redirect, 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' });
      return res.end();
    }
    if (trial && trial.mine(p)) {
      const body = req.method === 'POST' ? await readBody(req, 2000) : {};
      if (body === null) return json(res, 400, { error: 'bad request', code: 'bad_request' });
      const r = await trial.route({ method: req.method, path: p, req, query: Object.fromEntries(url.searchParams), body });
      return json(res, r.status, r.body, r.headers);
    }
    if (p.startsWith('/api/labs/agent/')) {
      const raw = req.method === 'POST' ? await readRaw(req, /^\/api\/labs\/agent\/(signal|upload)/.test(p) ? SIGNAL_BODY_MAX : BODY_MAX) : Buffer.alloc(0);
      const r = await agent.handle({ method: req.method, path: p, req, raw, ip });
      return r ? json(res, r.status, r.body) : json(res, 404, { error: 'not found', code: 'not_found' });
    }
    const body = req.method === 'GET' || req.method === 'HEAD' ? {} : await readBody(req, 20000);
    if (body === null) return json(res, 400, { error: 'bad request', code: 'bad_request' });
    const pages = p === '/api/labs/live' || p.startsWith('/api/labs/live/') ? live : labs;
    const r = await pages.handle({ method: req.method, path: p, req, query: Object.fromEntries(url.searchParams), body, ip });
    return json(res, r.status, r.body);
  }

  // The account routes Lab serves: who is signed in, and signing a Mac in and out (accounts.md A3). Nothing else of auth.js's.
  const ACCOUNT = /^\/api\/account\/(me|link(\/[^/]+(\/approve)?)?|devices\/current\/revoke)\/?$/;
  async function accountRoute(req, res, url) {
    const p = url.pathname;
    const body = req.method === 'POST' ? await readBody(req, 2000) : {};
    if (body === null) return json(res, 400, { error: 'bad request' });
    // A Mac is allowed into Lab only by an account that may use Lab. Asked of the server's own sign-in, before a token is made.
    if (req.method === 'POST' && /\/approve\/?$/.test(p) && fromOurPage(req.headers)) {
      const me = await auth.cookieUser(req);
      const domains = labDomains(env.LAB_EMAIL_DOMAINS);
      if (me && !mayUseLabs(me.email, domains)) return json(res, 403, { error: 'Greenroom Lab is only for accounts of the company that runs it.', code: 'labs_domain', domains });
    }
    const r = await auth.handle({ method: req.method, path: p, req, query: Object.fromEntries(url.searchParams), body, ip: clientIp(req), limits });
    return r ? json(res, r.status, r.body) : json(res, 404, { error: 'not found' });
  }

  async function api(req, res, url) {
    const p = url.pathname;
    if (p === '/api/internal/lab-purge') return scheduledPurge(req, res);
    if (p === '/api/internal/lab-create-link') return createLink(req, res);
    const tooOld = gone(p, env.MIN_LAB_APP_VERSION) || oldApp(req.headers, env.MIN_LAB_APP_VERSION);
    if (tooOld) return json(res, 426, tooOld);
    lastReq = req;
    lab.sweep({ headers: req.headers }).catch(() => {});   // Recently deleted (hourly) and edit grants (ten minutes); throttled, and never this request's trouble
    if (p.startsWith('/api/lab/')) return labRoute(req, res, url);
    if (p === '/api/labs' || p.startsWith('/api/labs/')) return labsRoute(req, res, url);
    const query = Object.fromEntries(url.searchParams);
    if (ACCOUNT.test(p)) return accountRoute(req, res, url);
    if (p === '/api/workdrive/status' && req.method === 'GET') {
      const r = await workdrive.handle({ method: 'GET', path: p, req, query });
      return json(res, r.status, r.body);
    }
    // The pages' "Connect" buttons ask where to go (shell.js Shell.connect.open): Greenroom's own connect, where the person's Greenroom sign-in
    // decides whose WorkDrive it is. `next` is left out, for the reason below.
    if (p === '/api/workdrive/connect' && req.method === 'POST') {
      const body = await readBody(req, 2000);
      if (body === null) return json(res, 400, { error: 'bad request' });
      if (!(await auth.userFor(req))) return json(res, 401, { error: 'Sign in first.' });
      if (!fromOurPage(req.headers)) return json(res, 403, { error: 'forbidden' });
      if (!greenroom) return json(res, 503, { error: 'Connect WorkDrive in Greenroom, under Account.' });
      const q = new URLSearchParams();
      for (const k of ['mail', 'tab']) if (body[k] === true) q.set(k, '1');
      return json(res, 200, { url: greenroom + p + (q.toString() ? '?' + q : '') });
    }
    if (p === '/api/workdrive/connect' && req.method === 'GET') {
      // Only what was asked of the connect: not `next`, which names a page of this app and would be read as one of Greenroom's.
      const q = new URLSearchParams();
      for (const k of ['mail', 'tab']) if (query[k] === '1') q.set(k, '1');
      return toGreenroom(res, p + (q.toString() ? '?' + q : ''));
    }
    const dir = /^\/api\/directory\/(search|recent|people)$/.exec(p);
    if (dir && req.method === 'GET') {
      const r = await directory[dir[1] === 'people' ? 'lookup' : dir[1]]({ req, query });
      return json(res, r.status, r.body);
    }
    return json(res, 404, { error: 'not found' });
  }

  const handler = (req, res) => {
    const url = new URL(req.url, 'http://localhost');
    const p = url.pathname;
    if (p === '/health') return json(res, 200, { status: 'ok' });
    if (p === '/api' || p.startsWith('/api/')) return api(req, res, url).catch((e) => broke(res, 'api error', e));
    if (p === '/app/account' || p.startsWith('/app/account/')) return toGreenroom(res, '/app/account/');
    // Off, the trial's page is not there, however its address is written.
    const file = trial ? null : fileFor(p);
    if (file && /^\/?upload-trial\//i.test(file.file || file.redirect)) return serveStatic(req, res, new URL('/no-such-page', url), root);
    return serveStatic(req, res, url, root);
  };

  return { handler, modules: { auth, lab, labs, live, agent, workdrive, directory, sessions, libFor, trial } };
}

module.exports = { makeLabApp };
