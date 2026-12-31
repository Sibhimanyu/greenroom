'use strict';
// Greenroom audience questions: one AppSail app (Node 20, node:http). It serves the web pages AND their API, so each
// environment (development, production) has its own pages talking to its own API.
//   /, /ask/, /present/, /cohost/, ...  the pages (static.js; files copied into ./public by scripts/appsail-site.sh)
//   /<CODE>      302 to /ask/#<CODE> (the old audience links)
//   /api/questions/...  the JSON API (core.js), /api/questions/session/:code/stream is SSE; POST /api/questions/<code>/react is an audience reaction (reactions.js)
//   /api/stage/...      the presenter path and the hop device's: knock, admit, WebRTC signals (stage.js), link check (the presenter code is the questions code)
//   /api/cohost/...     the co-host path: join with the session code, knock, state relay, actions, preview, uploads (cohost.js)
//   /api/account/...   who is signed in (me), the Mac's device link and the devices list (auth.js); the crew's POST /api/cohost/<code>/signin binds a crew session to that user
//   /api/library/...   saved sessions: mine and shared with me (library.js); packages (a full session in the owner's WorkDrive, packages.js)
//   /api/library/sessions/schedule, /<id>/cancel, /<id>/invites..., /api/invites/<id>/join, /api/invite/...   scheduled sessions and crew invites on the one session row (sessions.js; docs/specs/one-session.md)
//   /api/rooms/cards, /share, /shared/<token>   a room's settings on the web and its share link (rooms-cards.js)
//   /api/rooms/names, /api/go    a room's own link, and where it leads (rooms-names.js)
//   /api/schedule/upcoming       One Upcoming: scheduled sessions + own Zoom meetings (upcoming.js)
//   /api/account/connections/... Connections: WorkDrive's state and the encrypted own-app credentials (connections.js)
//   /api/workdrive/... connect WorkDrive once per account (the server-side Zoho client), short-lived tokens for the Mac (workdrive.js)
//   /health      health check
// Data lives in the Data Store; nothing here is the truth.
// makeApp({ storeFor, libFor?, auth?, clock?, env? }) builds every module and returns { handler, modules, stop }. app.js passes the real backends and listens; tests pass fakes.
const http = require('node:http');
const { makeMacVersionGate } = require('./mac-version');
const { makeHostVersions, HOST_MESSAGE } = require('./host-version');
const { handle } = require('./core');
const { makeBus } = require('./bus');
const { makeViewCache } = require('./viewcache');
const { makeLimits, clientIp } = require('./limits');
const { makeStage } = require('./stage');
const { findTeamSession } = require('./team');
const { makeGuests } = require('./guests');
const { makeAnyLink } = require('./any-link');
const { serveStatic } = require('./static');
const { readBody, readRaw } = require('./body');
const { makeCohost, limitsFor: cohostLimits } = require('./cohost');
const { makeLiveFilesFromEnv } = require('./live-files');
const { makeLocalFanout, makePollFanout } = require('./fanout');
const LR = require('./ledger-rules');
const { makeReactions } = require('./reactions');
const { makeAuth } = require('./auth');
const T = require('./store-trouble');
const { makeLib, makeMemory, withOnWrite } = require('./libstore');
const { makeChanges } = require('./changes');
const LibSync = require('./library-sync-rules');
const { makeLibrary } = require('./library');
const { loadSectionData } = require('./library-sections');
const SR = require('./section-rules');
const { makeWorkDrive } = require('./workdrive');
const { makeDirectory } = require('./directory');
const { makeConnections } = require('./connections');
const { makePackages } = require('./packages');
const { makeLab } = require('./lab');
const { makeGrants } = require('./grants');
const { makeYouTube } = require('./youtube');
const { makePublisher } = require('./youtube-publish');
const { makeSessions, originOf } = require('./sessions');
const { makeGuestMail } = require('./guest-mail');
const { makeRoomsWeb } = require('./rooms-web');
const { makeRoomsHere, OFF: ROOMS_OFF } = require('./rooms-here');
const { makeRoomsHelpers } = require('./rooms-helpers');
const { makeRoomsCards } = require('./rooms-cards');
const { makeRoomsNames } = require('./rooms-names');
const { makeSessionAccess } = require('./session-access');
const { makeLifecycle } = require('./lifecycle');
const { makeUpcoming } = require('./upcoming');
const { makeMigration } = require('./migrate-sessions');
const { makeSchemaCheck } = require('./schema-check');
const { isProduction } = require('./environment');
const { makeZohoMail } = require('./zoho-mail');
const { makeRegistry, makeDrain } = require('./drain');
const { makeMemguard } = require('./memguard');
const { SOFT_SESSIONS: LEDGER_SOFT, MAX_SESSIONS: LEDGER_MAX } = require('./ledger');
const { SOFT_SESSIONS: CACHE_SOFT, MAX_SESSIONS: CACHE_MAX } = require('./viewcache');
const { makeLiveCache, makeMemoryCache } = require('./live-cache');


function json(res, asked, said, headers = {}) {
  const { status, body } = T.answer(res.req, { status: asked, body: said });   // a failed store is 503, whatever the route made of it (AS3, AS4)
  res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store', ...headers });
  res.end(JSON.stringify(body));
}

function makeApp({ storeFor, liveCache: liveCacheIn = null, files: filesIn = null, libFor: libForIn = null, auth: authIn = null, clock = Date.now, env = process.env, fetch: fetchIn = undefined, instanceId: instanceIdIn = null, rss = undefined, drainOptions = {}, roomsOptions = {} } = {}) {
  const instanceId = instanceIdIn || require('./instance').instanceId;
  const timers = [];   // every interval and delayed start of this app, so stop() can end them
  const setIv = (fn, ms) => { const t = setInterval(fn, ms); timers.push(t); return t; };
  const hostVersions = makeHostVersions();
  // The shared live state (live-cache.js). Real Catalyst Cache when LIVE_CACHE_SEGMENT is set, else in this process (right for one instance).
  // Context: the SDK needs a request to act as the app, so the app object is built from the most recent request (`lastReq`, below, set on every
  // request) with admin scope, and rebuilt per call so a background timer after the last request still gets one. No request yet: the cache serves from memory.
  const liveCache = liveCacheIn || (env.LIVE_CACHE_SEGMENT
    ? makeLiveCache({ segment: env.LIVE_CACHE_SEGMENT, clock, sdkFor: () => (lastReq ? require('zcatalyst-sdk-node').initialize(lastReq, { scope: 'admin' }) : null) })
    : makeMemoryCache({ clock }));
  // The live bytes (upload chunks, thumbnails, the preview): Stratus bucket LIVE_BUCKET (live-files.js), else this process (right for one instance).
  const liveFiles = filesIn || makeLiveFilesFromEnv(env, () => { if (!lastReq) throw new Error('no request yet'); return require('zcatalyst-sdk-node').initialize(lastReq, { scope: 'admin' }); });
  const macVersion = makeMacVersionGate(env === process.env ? undefined : { minimum: env.MIN_MAC_VERSION || undefined, opsToken: env.OPS_TOKEN });
  const cache = makeViewCache({ clock });
  const reactions = makeReactions({ liveCache, instance: instanceId });
  // A change event carries the view version, and (once set) the session's reactions and name, so an ask page applies them at once.
  // It also carries the session's live values (the question on screen, the join card, the take clock), so a page that connects starts right.
  // null while the room state is unknown (live-truth LS8): the ask page keeps what it showed.
  // (A Rooms room with no co-host room: the stage side knows whether its Mac is there.)
  const roomFor = (code, blocked) => { const r = cohost.roomPublicFor(code); const away = stage.hostAway(code); return r || blocked || away ? { ...r, ...(away ? { host: 'lost' } : {}), ...(blocked ? { hostUpdateRequired: true } : {}) } : null; };
  const bus = makeBus({ payload: (code) => ({ v: cache.version(code), ...reactions.live(code), live: cohost.liveFor(code), room: roomFor(code, hostVersions.cached(code)) }) });
  const limits = makeLimits();
  const streamsOpen = makeRegistry();   // every SSE response of this app (drain.js ends them; each is guarded against a slow reader)
  // Draining is this app's own flag (one process holds one app in production; the chaos tests hold several), mirrored to instance.js.
  const drainState = { d: false, isDraining: () => drainState.d, setDraining: (v = true) => { drainState.d = !!v; require('./instance').setDraining(v); } };
  const audienceStreams = new Set();   // the audience's SSE responses (not the Mac's, not the crew's): shed first at the memory guard's hard level
  const refuseStream = (res) => json(res, 503, { error: 'draining', retryMs: 1000 }, { 'Retry-After': '1' });   // draining: a new SSE goes elsewhere
  // The room state (live-truth.md) is the co-host room's: the stage streams ask it and are told when it changes; a call with the host key there counts as a host call.
  // The account and library tables (DeviceLink, LibSession, LibAccess) live in the Data Store once made in the console; until then in this memory.
  const libMemory = makeMemory();
  const libBase = libForIn || ((req) => makeLib({ backend: storeFor(req).lib, memory: libMemory, strict: isProduction(req), onNotReady: (write) => T.mark(req, 'not_ready', write) }));
  // The change feed (changes.js, one-truth B1): every write through libFor tells it, so every account's versions move; the in-memory room state calls it directly (cohost.js).
  let lastReq = null;   // the most recent request: the Catalyst SDK needs one to act as the app (publishing and the token pair)
  const changes = makeChanges({ select: (t, w) => libBase(lastReq).select(t, w), liveCache, shared: liveCache.kind !== 'memory', instanceId: require('./instance').instanceId, deployId: env.DEPLOY_ID || '' });   // more than one instance: journal, versions and epoch through the shared cache (Phase 5)
  const libFor = (req) => withOnWrite(libBase(req), changes.onWrite);
  const auth = authIn || makeAuth({ libFor, clock, liveCache });
  // Operators must be signed in (accounts.md A1): the crew session is bound to the Catalyst user the request is signed in as.
  // Between AppSail instances (fanout.js makePollFanout): a hint per session in the shared cache, polled by the instances that have listeners.
  // LIVE_CACHE_SEGMENT unset: this process only, which is right while AppSail runs one instance.
  const fanout = env.LIVE_CACHE_SEGMENT
    ? makePollFanout({
      liveCache, instanceId, clock, setInterval: setIv,
      // Who listens here: the audience codes with a view copy or a stream; the rooms the ledger holds (the crew tier; the Mac's stream declares 'host' with fanout.watch).
      listeners: () => [
        ...cache.codes().map((key) => ({ key, tier: 'audience' })), ...bus.codes().map((key) => ({ key, tier: 'audience' })),
        ...cohost.ledger.keys().filter((key) => cohost.hasKey(key)).map((key) => ({ key, tier: 'crew' })),
      ],
    })
    : makeLocalFanout();
  // The Stage (stage.js): shared between instances through the same cache and fan-out when there is more than one (Phase 6). cohost is made below; the arrows run later.
  // A room's one link (guests.js): its own desk, so nothing of the Stage changes.
  const guests = makeGuests({ clock });
  const stage = makeStage({ setInterval: setIv, roomState: (code) => cohost.roomStateFor(code), onHostCall: (code, now) => cohost.hostCall(code, now), onRemoved: async ({ key, userId }) => {
    const who = await liveCache.get('pi:' + key + ':' + userId);
    if (who && lastReq) await library.teamFor(libFor(lastReq)).presenter(key, who.email, true);
  }, onHostPhase: ({ audienceCode }) => { if (audienceCode) { bus.push(audienceCode, 'room', roomFor(audienceCode, false)); notifyAll(audienceCode); } },
  // A room with no helpers whose Mac was gone ten minutes (stage.js): the co-host room, if any, goes first, then the same end.
  onHostGone: async ({ code, key, at }) => {
    const session = await findTeamSession(storeFor(lastReq), code);
    await cohost.ensureKey(key, storeFor(lastReq));
    cohost.closeRoom(code, clock(), 'closed');
    if (session) await roomEnded({ audienceCode: session.code, at, key, code });
  }, fanout, liveCache, clock, instanceId });
  // What another instance did (a poke from the poll fanout): the audience's view copy is dropped and its pages told; a host version is read again.
  fanout.subscribe((key, msg, meta) => {
    if (!meta || !meta.remote || !msg || msg.type !== 'poke') return;
    if (msg.part === 'q' || msg.part === '*') { cache.invalidate(key, msg.v); if (msg.part === 'q') bus.notify(key); }
    if (msg.part === 'meta') hostVersions.invalidate(key);
  });
  // A change the audience can see (core.js changed(), crew calls, the end of a session): tell the other instances.
  const qHint = (code, part = 'q', v) => fanout.publish(code, { type: 'hint', part, ...(Number.isFinite(v) ? { v } : {}) });
  const notifyAll = (code) => { bus.notify(code); qHint(code, 'q', cache.version(code)); };
  const cohost = makeCohost({ setInterval: setIv, clock, instanceId, changes, liveCache, files: liveFiles, requireSignIn: true, liveTruth: true, crewSettleMs: 150, fanout, beforeRemove: async (o) => { await roomsHelpers.removing(o); try { await library.teamFor(libFor(lastReq)).struck(o.key, o.user && o.user.email); } catch (e) { console.error('crew not struck', e && e.message ? e.message : String(e)); } }, doorOpen: (d) => roomsHelpers.doorOpen(d), doorQuiet: (d) => roomsHelpers.doorQuiet(d), doorOff: (d) => roomsHelpers.doorOff(d), onLeft: (o) => roomsHelpers.left(o), onAway: (o) => roomsHelpers.seatAway(o), onRole: (o) => roomsHelpers.seatRole(o), onRemoved: (o) => sessions.onRemoved({ ...o, lib: libFor(lastReq), req: lastReq }), onCrewJoined: (x) => sessions.crewJoined({ ...x, key: x.sessionKey, lib: libFor(lastReq) }), onLive: (code, key, value, at) => bus.push(code, 'live', { key, value, at }),
    onRoomState: (code, st) => stage.pushRoom(code, st), onRoom: (code, st) => { bus.push(code, 'room', st); bus.notify(code); },
    onEnded: (o) => roomEnded(o) });
  // The host went silent for 10 minutes: the library row ends at its last call (flagged), both codes die, the audience page says so.
  async function roomEnded({ audienceCode, at, key, code }) {
    stage.closeRoom(code, Date.now(), 'closed');
    const store = storeFor(lastReq);
    try { await store.closeSession(audienceCode); await store.endSession(audienceCode, Date.now()); } catch (e) { console.error('session not closed', e && e.message ? e.message : String(e)); }
    // A room's questions that nothing recorded go with it (core.js, `anytime`).
    try { const s = store.deleteUnkept && await store.getSession(audienceCode); if (s && s.anytime) await store.deleteUnkept(audienceCode); } catch (e) { console.error('unkept questions not deleted', e && e.message ? e.message : String(e)); }
    cache.drop(audienceCode); notifyAll(audienceCode);
    await library.endedByServer({ key, at, lib: libFor(lastReq) });
  }
  if (fanout.start) fanout.start();   // a timer made through setIv, so stop() ends it
  // A room whose Mac never closed it (quit, asleep, offline) ends by expiring, with nothing to say so: every 10 minutes, what such a room
  // did not keep is deleted. Two days back covers a restart; the nightly job takes anything older.
  setIv(async () => {
    try {
      const store = lastReq && storeFor(lastReq);
      if (!store || !store.listEndedAnytime) return;
      for (const code of await store.listEndedAnytime(Date.now() - 48 * 3600 * 1000, Date.now())) await store.deleteUnkept(code);
    } catch (e) { console.error('unkept questions not swept', e && e.message ? e.message : String(e)); }
  }, 10 * 60 * 1000);
  // grants.js and workdrive.js refer to each other (a connect applies waiting grants; a grant needs the owner's token): lazy arrows tie the knot.
  const workdrive = makeWorkDrive({ auth, libFor, onConnected: async (a) => { await grants.onUserConnected(a); try { await lab.onUserConnected(a); } catch (e) { console.error('lab grants', e && e.message ? e.message : String(e)); } }, env, cache: liveCache });
  const directory = makeDirectory({ auth, libFor, workdrive: { tokenFor: (u, r) => workdrive.tokenFor(u, r) } });
  const grants = makeGrants({ libFor, tokenFor: (userId, req) => workdrive.tokenFor(userId, req) });
  const connections = makeConnections({ auth, libFor });
  // (notifyOwner: sessions is made below; the arrow runs later)
  const packages = makePackages({
    libFor, workdrive, grants, auth, notifyOwner: (o) => sessions.sendPlain(o), sectionsFor: async (req, row) => (await loadSectionData({ store: storeFor(req), row, lib: libFor(req), now: clock() })).sections,
    takesFor: async (req, row) => SR.takeTable((await loadSectionData({ store: storeFor(req), row, lib: libFor(req), now: clock() })).recEvents).map((t) => ({ no: t.no, lengthMs: t.lengthMs })),
  });
  const youtube = makeYouTube({ auth, libFor, env, clock, cache: liveCache, ...(fetchIn ? { fetch: fetchIn } : {}) });
  // "Anyone with the link" (any-link.js): its own routes, off unless ANYONE_LINK=1.
  const anyLink = makeAnyLink({ libFor, auth, packages, env, clock, ...(fetchIn ? { fetch: fetchIn } : {}) });
  const publisher = makePublisher({ libFor, packages, youtube });
  // Greenroom Lab's recordings (lab.js, docs/specs/lab-web.md): its own tables, routes, signing key and stream counters.
  const lab = makeLab({ auth, libFor, workdrive, env, clock, ...(fetchIn ? { fetch: fetchIn } : {}), deliver: (o) => sessions.deliver(o), notifyOwner: (o) => sessions.sendPlain(o) });
  const zohoMail = makeZohoMail({ tokenFor: (u, r) => workdrive.tokenFor(u, r) });
  const lifecycle = makeLifecycle({ clock, roomLive: (k) => cohost.liveOf(k), primeLive: (ks) => cohost.primeLive(ks) });   // one answer to "is it live?" for the library, the sessions and Upcoming (one-truth rule 1)
  const sessions = makeSessions({ clock, lifecycle, accessFor: (lib, req) => makeSessionAccess({ lib, onChange: req ? grants.changed(req) : null, saysRoom: (k) => cohost.saysRoom(k) }), mailFrom: () => env.MAIL_FROM || '', hostUpdateRequired: (store, key) => hostVersions.blockedKey(store, key), auth, libFor, inviterMail: ({ req, me, to, subject, html }) => zohoMail.sendAs({ userId: me.userId, email: me.email, req, to, subject, html }), joinInvited: async (o) => { await cohost.ensureKey(o.key, lastReq ? storeFor(lastReq) : null); return cohost.joinInvited(o); }, crewFor: (...c) => cohost.crewOf(...c), crewForShared: (...c) => cohost.crewOfShared(...c), codeOfKey: (k) => cohost.codeOfKey(k), saysRoom: (k) => cohost.saysRoom(k), onInvitesChanged: (k) => cohost.invitesChanged(k), onLetBack: (key, user) => cohost.unbar(key, user), joinPresenter: async (o) => {
    const r = await stage.admitInvited(o);
    // Who sits in which account's slot, so that the host taking them off the stage can be remembered against their invite.
    if (r.ok && o.user.email) {
      try {
        await liveCache.put('pi:' + o.key + ':' + o.user.userId, { email: o.user.email }, { ttlHours: 12 });
        if (lastReq) await library.teamFor(libFor(lastReq)).presenter(o.key, o.user.email, false);
      } catch (e) { console.error('presenter not remembered', e && e.message ? e.message : String(e)); }
    }
    return r;
  }, presenterCodeOfKey: (k) => stage.codeOfKey(k) });
  const guestMail = makeGuestMail({ clock, auth, deliver: (o) => sessions.deliver(o), origin: originOf, publicOrigin: () => env.PUBLIC_ORIGIN || '' });
  const migration = makeMigration({ libFor, env, clock });   // one-session S32: the one-time move from CrewPlan
  const schemaCheck = makeSchemaCheck({ storeFor, env });
  const upcoming = makeUpcoming({ auth, libFor, sessions, env, clock, ...(fetchIn ? { fetchFn: fetchIn } : {}) });
  const library = makeLibrary({ codeOfKey: (k) => cohost.codeOfKey(k), saysRoom: (k) => cohost.saysRoom(k), clock, lifecycle, storeFor, onGone: (lib, row) => (env.ANYONE_LINK === '1' ? anyLink.forget(lib, row.id) : null), onLifecycle: (r) => { if (r.session_key) { changes.forKey(r.session_key, 'sessions'); changes.forKey(r.session_key, 'plans'); } }, mailFrom: () => env.MAIL_FROM || '', hostUpdateRequired: (store, key) => hostVersions.blockedKey(store, key), deliver: (o) => sessions.deliver(o), ledger: cohost.ledger, auth, libFor, packages, publisher, grants, onStarted: (o) => sessions.started(o), appendSection: (a) => cohost.appendSectionEvent(a), onSections: (row) => changes.forRow(row), roomLive: (k) => cohost.liveOf(k), roomLiveShared: (k) => cohost.liveOfShared(k), crewFor: (...codes) => cohost.crewOfShared(...codes), canConsole: (o) => sessions.canConsole(o), crewConsole: (o) => sessions.crewConsole(o), ownerConsole: async (o) => { await cohost.ensureKey(o.key, lastReq ? storeFor(lastReq) : null); return cohost.ownerJoin(o); } });
  const roomsHere = makeRoomsHere({
    auth, libFor, liveCache, limits, clock, ...roomsOptions,
    onClosed: async ({ req, session }) => {   // the room is over (day-27-team-suggestions)
      const lib = libFor(req);
      const [row] = await lib.select('LibSession', { id: String(session) });
      if (row) await library.teamFor(lib, grants.changed(req)).endRoom(row);
    },
    onSwitchedOff: async ({ req, session }) => {
      const [row] = await libFor(req).select('LibSession', { id: String(session) });
      if (row && row.session_key) await cohost.ownerControlOff(row.session_key, storeFor(req));
    },
  });
  const roomsHelpers = makeRoomsHelpers({ auth, libFor, storeFor, liveCache, roomsHere, cohost, env, clock, ...roomsOptions });
  const roomsCards = makeRoomsCards({ auth, libFor, liveCache, env, clock });
  const roomsNames = makeRoomsNames({ auth, libFor, liveCache, roomsHere, env, clock });
  const roomsWeb = makeRoomsWeb({ auth, libFor, library, sessions, cohost, roomsHere, clock });
  reactions.attach({ takeFor: cohost.takeFor, gate: cohost.gateFor,
    // A room's tap on any instance: the room here (so the Mac is told) and its ledger read, to know whether a take has it.
    anytimeGate: async ({ session, store }) => { await cohost.warm(session.code, store); return cohost.questionGate({ session, store }); }, crew: cohost.reactionsEvent, mac: cohost.reactionsNudge, tapped: cohost.reactionsTapped });
  cohost.tapsFrom(reactions.tapsSince);
  // Allow-Origin * is deliberate: the Mac app calls from no origin at all, and a page on one AppSail app asking the other
  // calls this API cross-origin. Do NOT also turn on Catalyst "Authorized Domains" for this app: the gateway would add its own
  // Access-Control-Allow-Origin and browsers refuse a response that carries the header twice (catalyst-appsail reference,
  // appsail-crossorigin.md). If that is ever wanted, delete this function first.
  function cors(res) {
    res.setHeader('Access-Control-Allow-Origin', '*');
    res.setHeader('Access-Control-Allow-Methods', 'GET, POST, PATCH, DELETE, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', 'Content-Type, X-Host-Key, X-Presenter-Token, X-Cohost-Token, Last-Event-ID');
    res.setHeader('Access-Control-Max-Age', '600');
  }


  // The preview bytes (packages.js stream): the signed address in the URL stands in for the cookie, so a <video> tag can play it. Range only; one chunk per answer.
  async function previewStream(req, res, url, id, from = packages) {
    if (req.method !== 'GET' && req.method !== 'HEAD') return json(res, 405, { error: 'method not allowed' });
    try {
      const r = await from.stream({ sessionId: id, ticket: url.searchParams.get('t'), range: req.headers.range, req });
      res.writeHead(r.status, r.headers);
      if (!r.body || req.method === 'HEAD') { r.done(); return res.end(); }
      res.on('close', r.done);
      r.body.on('error', () => res.destroy());
      r.body.pipe(res);
    } catch (e) {
      console.error('preview error', e && e.message ? e.message : String(e));
      if (!res.headersSent) json(res, 500, { error: 'internal error' }); else res.destroy();
    }
  }

  // A list thumbnail (packages.js thumb): small, cacheable, signed address instead of the cookie so an <img> can load it.
  async function thumbStream(req, res, url, id, from = packages) {
    if (req.method !== 'GET' && req.method !== 'HEAD') return json(res, 405, { error: 'method not allowed' });
    try {
      const r = await from.thumb({ sessionId: id, ticket: url.searchParams.get('t'), req });
      res.writeHead(r.status, r.headers);
      if (!r.body || req.method === 'HEAD') return res.end();
      r.body.on('error', () => res.destroy());
      r.body.pipe(res);
    } catch (e) {
      console.error('thumb error', e && e.message ? e.message : String(e));
      if (!res.headersSent) json(res, 500, { error: 'internal error' }); else res.destroy();
    }
  }

  // The scheduled purge (docs/specs/session-ledger.md L17): the nightly cleanup Job calls this with the shared secret, so sessions trashed over 30 days ago
  // go even when nobody opens the site. Off (404) until PURGE_SECRET is set. The request itself carries the admin context the Data Store and the owners'
  // WorkDrive tokens need, which is why a timer inside AppSail (no request, no SDK context) would not do.
  // The rooms tables' own leftovers, only where the feature is on. A trouble here is not the everyday job's.
  async function cleanRooms(req) {
    const tidy = async (on, what, run) => { if (on) { try { await run(); } catch (e) { console.error(what, e && e.message ? e.message : String(e)); } } };
    await tidy(env.GUEST_ROOMS === '1', 'guest rooms not cleaned', () => guests.purge(storeFor(req), clock()));
    await tidy(env.ANYONE_LINK === '1', 'watch links not cleaned', () => anyLink.purge(libFor(req)));
  }

  async function scheduledPurge(req, res) {
    const want = env.PURGE_SECRET || '';
    if (!want) return json(res, 404, { error: 'not found' });
    if (req.method !== 'POST') return json(res, 405, { error: 'method not allowed' });
    const got = String(req.headers['x-purge-secret'] || '');
    const a = Buffer.from(got), b = Buffer.from(want);
    if (a.length !== b.length || !require('node:crypto').timingSafeEqual(a, b)) return json(res, 403, { error: 'forbidden' });
    lastReq = req;
    try {
      const r = await library.sweepNow(req, storeFor(req));
      const gone = await library.sweepGone(req, clock(), { force: true });   // the same job also ends open room rows whose room is gone (D1), so no new console step
      await cleanRooms(req);
      let labPurged = 0;
      try { labPurged = await lab.sweepNow(req); } catch (e) { console.error('lab purge error', e && e.message ? e.message : String(e)); }   // never in the way of Greenroom's
      return json(res, 200, { ok: true, ...r, gone, ...(labPurged ? { lab: labPurged } : {}) });
    }
    catch (e) { console.error('scheduled purge error', e && e.message ? e.message : String(e)); return json(res, 500, { error: 'internal error' }); }
  }

  // Greenroom Lab (lab.js). Same-origin pages and the Lab Mac, so no CORS headers.
  async function labApi(req, res, url) {
    const media = /^\/api\/lab\/sessions\/([0-9m]{1,24})\/(preview\/stream|thumb)\/?$/.exec(url.pathname);
    if (media) return (media[2] === 'thumb' ? thumbStream : previewStream)(req, res, url, media[1], lab.packages);
    const body = req.method === 'POST' || req.method === 'PATCH' ? await readBody(req, 20000) : {};
    if (body === null) return json(res, 400, { error: 'bad request' });
    try {
      const r = await lab.handle({ method: req.method, path: url.pathname, req, query: Object.fromEntries(url.searchParams), body });
      if (!r) return json(res, 404, { error: 'not found' });
      if (!r.stream) return json(res, r.status, r.body);
      res.writeHead(r.status, r.headers);
      res.on('close', r.done);
      r.body.on('error', () => res.destroy());
      r.body.pipe(res);
    } catch (e) {
      console.error('lab api error', e && e.message ? e.message : String(e));
      if (!res.headersSent) json(res, 500, { error: 'internal error' }); else res.destroy();
    }
  }

  // GET /api/account/changes: the account's change feed (changes.js). SSE for `Accept: text/event-stream`, else a JSON snapshot {epoch, topics}.
  async function accountChanges(req, res) {
    if (req.method !== 'GET') return json(res, 405, { error: 'method not allowed' });
    let me = null;
    try { me = await auth.userFor(req); } catch (e) { return json(res, 503, { error: T.WORDS.unavailable, code: 'unavailable' }); }
    if (!me || !me.email) return json(res, 401, { error: 'Sign in first.' });
    changes.learn(me.userId, me.email);
    if (!String(req.headers.accept || '').includes('text/event-stream')) return json(res, 200, await changes.snapshotAsync(me.email));
    if (drain.draining()) return refuseStream(res);
    streamsOpen.add(res);
    if (!changes.serve({ req, res, email: me.email, ip: clientIp(req) })) return json(res, 429, { error: 'too_many_streams' });
  }

  async function api(req, res, url) {
    // Memory guards (memguard.js). Hard: everything but the host's own calls and the crew's writes is told to come back in 2 s.
    if (guard.hard() && !req.headers['x-host-key'] && !(/^\/api\/cohost\//.test(url.pathname) && (req.method !== 'GET' && req.method !== 'OPTIONS' || req.headers['x-cohost-token'] || url.searchParams.get('t')))) return json(res, 503, { error: 'busy', retryMs: 2000 }, { 'Retry-After': '2' });
    // Soft: the Mac's preview pictures slow down.
    if (guard.soft() && req.method === 'POST' && /^\/api\/cohost\/[^/]+\/preview\/?$/.test(url.pathname)) return json(res, 429, { error: 'busy', retryMs: 2000 }, { 'Retry-After': '2' });
    if (url.pathname === '/api/internal/library-purge') return scheduledPurge(req, res);
    if (url.pathname === '/api/internal/migrate-sessions') { lastReq = req; return migration.route(req, res, url); }
    if (url.pathname === '/api/internal/schema') return schemaCheck.route(req, res);
    if (url.pathname === '/api/admin/versions') { const r = macVersion.admin(req.method, req.headers); return json(res, r.status, r.body); }
    if (req.method !== 'OPTIONS') {
      const refusal = macVersion.check(req.headers, url.pathname);
      const hostPath = /^\/api\/(?:cohost|stage|questions\/session)\/([^/]+)\//.exec(url.pathname);
      if (hostPath && req.headers['x-host-key']) {
        try { const r = await hostVersions.hostCall(storeFor(req), hostPath[1], req.headers['x-host-key'], !!refusal); if (r && r.changed) { bus.notify(r.session.code); fanout.publish(LR.sessionKey(r.session), { type: 'hint', part: 'meta' }); cohost.hostUpdate(r.session.team_code || r.session.code, !!refusal); } } catch (_) { /* version response still applies */ }
      }
      if (refusal) return json(res, 426, refusal);
    }
    if (url.pathname === '/api/mac-version' && req.method === 'GET') return json(res, 200, { ok: true });
    lastReq = req;
    if (url.pathname.startsWith('/api/anylink/')) return anyLink.route(req, res, url, { readBody, ip: clientIp(req) });
    const bg = { headers: req.headers };   // the background sweeps ride on this request: their store trouble is not its answer
    publisher.sweep(bg).catch(() => {});   // adopt an upload whose instance went away (throttled)
    library.sweep(bg, storeFor(bg)).catch(() => {});   // trashed more than 30 days ago: purged (throttled to an hour, L17)
    library.sweepGone(bg).catch(() => {});   // open room rows with no room here after a restart end (LT24)
    grants.sweep(bg).catch(() => {});      // edit grants: retry what is waiting, re-check old ones (throttled to a minute, W166)
    lab.sweep(bg).catch(() => {});         // Lab's own trash (hourly) and edit grants (ten minutes)
    if (url.pathname.startsWith('/api/lab/')) return labApi(req, res, url);
    const pv = /^\/api\/library\/sessions\/([0-9m]{1,24})\/preview\/stream\/?$/.exec(url.pathname);
    if (pv) return previewStream(req, res, url, pv[1]);
    const th = /^\/api\/library\/sessions\/([0-9m]{1,24})\/thumb\/?$/.exec(url.pathname);
    if (th) return thumbStream(req, res, url, th[1]);
    // The signed-in user and the session library (A1 to A7): same-origin pages and the Mac (no origin), so no CORS headers (the session
    // cookie must never be offered to other origins). The Mac signs its calls with `Authorization: Bearer <device token>`.
    // Scheduled sessions and crew invites (sessions.js): same-origin pages and the Mac (no origin), so no CORS headers either.
    // Live email suggestions for every email box (directory.js, docs/specs/people-picker.md).
    if (url.pathname === '/api/directory/search' || url.pathname === '/api/directory/recent' || url.pathname === '/api/directory/people') {
      try { const q = Object.fromEntries(url.searchParams); const r = url.pathname.endsWith('/recent') ? await directory.recent({ req }) : url.pathname.endsWith('/people') ? await directory.lookup({ req, query: q }) : await directory.search({ req, query: q }); return json(res, r.status, r.body); }
      catch (e) { console.error('directory error', e && e.message ? e.message : String(e)); return json(res, 500, { error: 'internal error' }); }
    }
    // One Upcoming (upcoming.js): sessions and the person's own Zoom meetings in one list. Same-origin pages and the Mac, so no CORS headers.
    if (url.pathname === '/api/schedule/upcoming') {
      try { const r = await upcoming.handle({ method: req.method, path: url.pathname, req }); return json(res, r.status, r.body); }
      catch (e) { console.error('api error', e && e.message ? e.message : String(e)); return json(res, 500, { error: 'internal error' }); }
    }
    // A host emails a guest the room's link (guest-mail.js). Same-origin pages and the Mac, so no CORS headers.
    if (url.pathname === '/api/rooms/guest-mail') {
      const body = req.method === 'POST' ? await readBody(req, 4000) : {};
      if (body === null) return json(res, 400, { error: 'bad request' });
      try { const r = T.answer(req, await guestMail.handle({ method: req.method, req, body })); return json(res, r.status, r.body); }
      catch (_) { console.error('guest mail error'); return json(res, 500, { error: 'internal error' }); }
    }
    // A room whose Mac switched Control from the web off says so to its owner, also once the Mac has ended the session made for it.
    const roomConsole = /^\/api\/library\/sessions\/([^/]+)\/console$/.exec(url.pathname);
    if (roomConsole && req.method === 'POST') {
      try { const me = await auth.userFor(req); if (me && await roomsHere.switchedOff(me.userId, roomConsole[1])) return json(res, 403, { error: ROOMS_OFF }); }
      catch (e) { console.error('rooms web error', e && e.message ? e.message : String(e)); }
    }
    // The rooms web app's list of open rooms (rooms-web.js, /rooms/). Same-origin only, so no CORS headers.
    if (url.pathname === '/api/rooms/open') {
      try { const r = await roomsWeb.handle({ method: req.method, req, query: Object.fromEntries(url.searchParams), store: storeFor(req) }); return json(res, r.status, r.body); }
      catch (e) { console.error('rooms web error', e && e.message ? e.message : String(e)); return json(res, 500, { error: 'internal error' }); }
    }
    // A room open on a Mac, and Control this room (rooms-here.js). The Mac and same-origin pages, so no CORS headers.
    const roomControl = /^\/api\/rooms\/([^/]+)\/control$/.exec(url.pathname);
    if (url.pathname === '/api/rooms/here' || roomControl) {
      if (req.method !== 'POST') return json(res, 405, { error: 'method not allowed' });
      const body = await readBody(req, 2000);
      if (body === null) return json(res, 400, { error: 'bad request' });
      try {
        const gone = new Promise((ok) => res.on('close', ok));
        const r = roomControl ? await roomsHere.control({ req, room: roomControl[1], body }) : await roomsHere.here({ req, body, gone });
        if (!roomControl && body.closed === true && r.status === 200) await roomsHelpers.closed({ req, room: body.room, off: body.off === true });   // door seats die with the room
        if (res.writableEnded || res.destroyed) return undefined;
        return json(res, r.status, r.body);
      } catch (e) {
        if (e && e.code === 'unavailable') return json(res, 503, { error: 'unavailable', retryMs: 5000 });
        console.error('rooms here error', e && e.message ? e.message : String(e)); return json(res, 500, { error: 'internal error' });
      }
    }
    // Room cards and their share links (rooms-cards.js). The Mac and same-origin pages, so no CORS headers.
    // A room's own link too (rooms-names.js), with its open routes under /api/go.
    const rooms = [roomsCards, roomsNames].find((m) => m.match(url.pathname));
    if (rooms) {
      try {
        const r = await rooms.handle({ route: rooms.match(url.pathname), req, ip: clientIp(req), read: () => readBody(req, 20000) });
        return json(res, r.status, r.body);
      } catch (e) { console.error('room cards error', e && e.message ? e.message : String(e)); return json(res, 500, { error: 'internal error' }); }
    }
    // A moderator's or operator's helper code (rooms-helpers.js). The Mac and same-origin pages, so no CORS headers.
    const helperCode = /^\/api\/rooms\/helper\/([^/]+)$/.exec(url.pathname);
    if (helperCode || url.pathname === '/api/rooms/helpers' || url.pathname === '/api/rooms/pick') {
      if (req.method !== 'POST' && !(helperCode && req.method === 'GET')) return json(res, 405, { error: 'method not allowed' });
      const body = req.method === 'POST' ? await readBody(req, 2000) : {};
      if (body === null) return json(res, 400, { error: 'bad request' });
      try {
        const gone = new Promise((ok) => res.on('close', ok));
        const ip = clientIp(req);
        const r = url.pathname === '/api/rooms/pick' ? await roomsHelpers.pick({ req, body, ip }) : !helperCode ? await roomsHelpers.host({ req, body, gone }) : req.method === 'GET' ? await roomsHelpers.look({ code: helperCode[1], ip }) : await roomsHelpers.ask({ req, code: helperCode[1], body, ip });
        if (res.writableEnded || res.destroyed) return undefined;
        return json(res, r.status, r.body);
      } catch (e) {
        if (e && e.code === 'unavailable') return json(res, 503, { error: 'unavailable', retryMs: 5000 });
        console.error('rooms helpers error', e && e.message ? e.message : String(e)); return json(res, 500, { error: 'internal error' });
      }
    }
    if (url.pathname.startsWith('/api/invite/') || url.pathname.startsWith('/api/invites/')) {
      const body = req.method === 'POST' ? await readBody(req, 10000) : {};
      if (body === null) return json(res, 400, { error: 'bad request' });
      try {
        const r = await sessions.handle({ method: req.method, path: url.pathname, req, query: Object.fromEntries(url.searchParams), body, store: storeFor(req), ip: clientIp(req), limits });
        return r ? json(res, r.status, r.body) : json(res, 404, { error: 'not found' });
      } catch (e) {
        console.error('api error', e && e.message ? e.message : String(e));
        return json(res, 500, { error: 'internal error' });
      }
    }
    if (url.pathname.startsWith('/api/account/') || url.pathname.startsWith('/api/library/') || url.pathname.startsWith('/api/workdrive/') || url.pathname.startsWith('/api/connections/youtube/')) {
      if (/^\/api\/account\/changes\/?$/.test(url.pathname)) return accountChanges(req, res);
      // A saved edit version is the one big body (up to 2,000,000 characters of JSON text).
      const big = /^\/api\/library\/sessions\/[0-9m]+\/package\/versions\/?$/.test(url.pathname);
      const body = req.method === 'POST' || req.method === 'PUT' || req.method === 'PATCH' ? await readBody(req, big ? 3000000 : 20000) : {};
      if (body === null) return json(res, 400, { error: 'bad request' });
      try {
        const kind = url.pathname.startsWith('/api/account/') ? 'account' : url.pathname.startsWith('/api/workdrive/') ? 'workdrive' : 'library';
        const query = Object.fromEntries(url.searchParams);
        let r = url.pathname.startsWith('/api/connections/youtube/')
          ? await youtube.handle({ method: req.method, path: url.pathname, req, query, body })
          : kind === 'account' && url.pathname.startsWith('/api/account/connections')
          ? await connections.handle({ method: req.method, path: url.pathname, req, body })
          : kind === 'account'
          ? await auth.handle({ method: req.method, path: url.pathname, req, query, body, ip: clientIp(req), limits })
          : kind === 'workdrive'
            ? await workdrive.handle({ method: req.method, path: url.pathname, req, query, body })
            : (kind === 'library' && await sessions.handle({ method: req.method, path: url.pathname, req, query, body, store: storeFor(req), ip: clientIp(req), limits })) || await library.handle({ method: req.method, path: url.pathname, req, query, body, store: storeFor(req) });
        r = T.answer(req, r);
        if (r && r.redirect) { res.writeHead(r.status, { Location: r.redirect, 'Cache-Control': 'no-store' }); return res.end(); }
        if (r && kind === 'library' && req.method === 'GET' && r.status === 200 && /^\/api\/library\/sessions(\/[^/]+)?\/?$/.test(url.pathname)) {
          // The live lists and the live session page re-ask often: an unchanged answer is a 304 (the browser keeps the body and revalidates).
          const tag = LibSync.etagOf(r.body), head = { 'Content-Type': 'application/json', 'Cache-Control': 'private, no-cache', ETag: tag };
          if (LibSync.etagMatches(req.headers['if-none-match'], tag)) { res.writeHead(304, head); return res.end(); }
          res.writeHead(200, head); return res.end(JSON.stringify(r.body));
        }
        if (r && r.html) {
          res.writeHead(r.status, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Content-Security-Policy': require('./connected-page').csp("default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"), 'Referrer-Policy': 'no-referrer' });
          return res.end(r.html);
        }
        return r ? json(res, r.status, r.body) : json(res, 404, { error: 'not found' });
      } catch (e) {
        console.error('api error', e && e.message ? e.message : String(e));
        return json(res, 500, { error: 'internal error' });
      }
    }
    cors(res);
    if (req.method === 'OPTIONS') { res.writeHead(204); return res.end(); }
    const isStage = url.pathname === '/api/stage' || url.pathname.startsWith('/api/stage/');
    const isCohost = url.pathname === '/api/cohost' || url.pathname.startsWith('/api/cohost/');
    const lim = isCohost ? cohostLimits(req.method, url.pathname) : null;
    const rawBody = lim && lim.raw ? await readRaw(req, lim.raw) : null;
    const isGuests = url.pathname.startsWith('/api/guests/');
    const body = lim && lim.raw ? {} : req.method === 'POST' ? await readBody(req, isCohost ? lim.json : isStage || isGuests ? 48000 : 10000) : {};
    if (body === null) return json(res, 400, { error: 'bad request' });
    try {
      const store = storeFor(req);
      if (isCohost) {
        const part = url.pathname.split('/')[3];
        const code = part === 'join' ? body && body.code : part;
        const session = code && await hostVersions.find(store, code);
        if (session && await hostVersions.blocked(store, session)) return json(res, 409, { error: 'host_update_required', message: HOST_MESSAGE });
        const result = await cohost.handle({
          method: req.method, path: url.pathname, headers: req.headers, query: Object.fromEntries(url.searchParams),
          body, raw: rawBody, store: storeFor(req), now: clock(), ip: clientIp(req), limits, cache, notify: notifyAll, reactions, user: () => auth.userFor(req),
        });
        if (result.stream) {
          if (drain.draining()) return refuseStream(res);
          res.writeHead(200, {
            'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store, no-transform',
            Connection: 'keep-alive', 'X-Accel-Buffering': 'no',
          });
          streamsOpen.add(res);
          res.write('retry: 3000\n\n');
          if (!cohost.subscribe(res, result.stream, { ip: clientIp(req) })) res.end();
          return;
        }
        if (result.pipe) {
          // A file streamed chunk by chunk (an upload for the Mac): never more than one chunk is held here.
          res.writeHead(result.status, { 'Content-Type': result.contentType, 'Content-Length': result.pipe.length, 'Cache-Control': 'no-store', ...(result.headers || {}) });
          try {
            for await (const part of result.pipe.chunks) { if (!res.write(part)) await new Promise((ok) => res.once('drain', ok)); }
            return res.end();
          } catch (e) { console.error('file stream failed', e && e.message ? e.message : String(e)); return res.destroy(); }
        }
        if (result.raw) {
          res.writeHead(result.status, { 'Content-Type': result.contentType, 'Content-Length': result.raw.length, 'Cache-Control': 'no-store', ...(result.headers || {}) });
          return res.end(result.raw);
        }
        return json(res, result.status, result.body);
      }
      if (isGuests) {
        // Off unless this server's GUEST_ROOMS is "1", as "anyone with the link" is.
        if (env.GUEST_ROOMS !== '1') return json(res, 404, { error: 'not found' });
        const result = await guests.handle({
          method: req.method, path: url.pathname, headers: req.headers, query: Object.fromEntries(url.searchParams),
          body, store, now: clock(), ip: clientIp(req), user: () => auth.userFor(req),
        });
        return json(res, result.status, result.body);
      }
      if (isStage) {
        const result = await stage.handle({
          method: req.method, path: url.pathname, headers: req.headers, query: Object.fromEntries(url.searchParams),
          body, store: storeFor(req), now: clock(), ip: clientIp(req), limits,
        });
        if (result.stream) {
          if (drain.draining()) return refuseStream(res);
          res.writeHead(200, {
            'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store, no-transform',
            Connection: 'keep-alive', 'X-Accel-Buffering': 'no',
          });
          streamsOpen.add(res);
          res.write('retry: 3000\n\n');
          if (!stage.subscribe(res, result.stream, { ip: clientIp(req) })) res.end();
          return;
        }
        return json(res, result.status, result.body);
      }
      const audienceMatch = /^\/api\/questions\/session\/([^/]+)\/(?:public|stream)\/?$/.exec(url.pathname);
      const audienceSession = audienceMatch ? await hostVersions.find(store, audienceMatch[1]) : null;
      const hostBlocked = audienceSession && await hostVersions.blocked(store, audienceSession);
      if (audienceSession) await cohost.warm(audienceMatch[1], store);   // after a restart: the room and its ledger before anything is said about recording
      if (audienceSession) await stage.look(audienceSession, store, clock()).catch(() => {});
      const result = await handle({
        method: req.method, path: url.pathname, headers: req.headers,
        query: Object.fromEntries(url.searchParams), body, store: storeFor(req), notify: bus.notify, hint: qHint, ip: clientIp(req), limits, cache, reactions, onQuestion: cohost.recordQuestionEvent, onCounts: (c) => changes.forCode(c, 'sessions'), gate: cohost.questionGate, roomOf: (c) => roomFor(c, hostBlocked),
      });
      if (req.method === 'POST' && url.pathname === '/api/questions/session' && result.status === 201) {
        const created = await hostVersions.find(store, result.body.code);
        await hostVersions.set(store, created, !req.headers['x-greenroom-version']);
      }
      if (result.stream) {
        if (drain.draining() || guard.soft()) return json(res, 503, { error: drain.draining() ? 'draining' : 'busy', retryMs: 1000 }, { 'Retry-After': '1' });   // memory soft limit: the page polls instead
        res.writeHead(200, {
          'Content-Type': 'text/event-stream', 'Cache-Control': 'no-store, no-transform',
          Connection: 'keep-alive', 'X-Accel-Buffering': 'no',
        });
        streamsOpen.add(res);
        if (!result.stream.host) { audienceStreams.add(res); res.on('close', () => audienceStreams.delete(res)); }   // the memory guard's hard level ends these first
        res.write('retry: 4000\n\n');
        if (!bus.subscribe(result.stream.code, res, { ip: clientIp(req), host: result.stream.host })) return res.end();
        return;
      }
      // Leaving Stage ends the visit: nobody stays allowed and no knock waits (S12.5).
      if (req.method === 'POST' && result.status === 200 && /^\/api\/questions\/session\/[^/]+\/close\/?$/.test(url.pathname)) {
        // {"reason":"rotated"} (the host made a New code) tells every co-host `bye rotated`; "web_off" (Rooms: control from the web was
        // turned off and what served only it ends, the room stays open) `bye web_off`; otherwise, and from an older Mac, `bye closed`.
        const why = body && (body.reason === 'rotated' || body.reason === 'web_off') ? body.reason : 'closed';
        // The stage and co-host rooms are keyed by the TEAM code, which the close answer carries.
        const team = result.body && result.body.teamCode;
        // The co-host room goes first: it tells every side the room ended (and by whom) before the stage room says `bye`.
        if (team) { cohost.closeRoom(team, Date.now(), why, { endedBy: body && typeof body.endedBy === 'string' ? body.endedBy.slice(0, 80) : '' }); await stage.closeRoom(team, Date.now(), why); }
      }
      // New code: the rooms keep everyone who is in and learn the new way in (core.js answers {teamCode, previous}).
      if (req.method === 'POST' && result.status === 200 && /^\/api\/questions\/session\/[^/]+\/team-code\/?$/.test(url.pathname) && result.body && result.body.previous) {
        await stage.rotate(result.body.previous, result.body.teamCode);
        cohost.rotate(result.body.previous, result.body.teamCode);
      }
      json(res, result.status, result.body);
    } catch (e) {
      console.error('api error', e && e.message ? e.message : String(e));
      json(res, 500, { error: 'internal error' });
    }
  }


  // Shrinks under memory pressure (soft) and gives the sizes back; the ledger also sheds idle sessions every minute.
  const guard = makeMemguard({ env, ...(rss ? { rss } : {}), onHard: (on) => { if (on) for (const res of [...audienceStreams]) { audienceStreams.delete(res); streamsOpen.moved(res); } }, onSoft: (on) => { cache.setMax(on ? CACHE_SOFT : CACHE_MAX); cohost.ledger.setMax(on ? LEDGER_SOFT : LEDGER_MAX); if (on) directory.shrink(); } });
  cohost.ledger.setPinned((key) => cohost.hasKey(key));   // a session with a room here keeps its ledger
  const idleTimer = setIv(() => { cohost.ledger.sweepIdle().catch(() => {}); }, 60000); if (idleTimer.unref) idleTimer.unref();
  // The drain (drain.js): flush what only this process holds, within 2 s; then the streams end with `retry: 500` + `moved`. app.js calls drain.start({ server }) on SIGTERM.
  const drain = makeDrain({ ...drainOptions, instance: drainState, registry: streamsOpen, stopApp: () => stop(), flushers: [() => roomsHere.release(), () => roomsHelpers.release(), () => cohost.ledger.flushAll(), () => reactions.flushAll(), () => sessions.idle(), () => { changes.flushAll(); return changes.idle(); }] });
  if (env === process.env) guard.start();
  // GET /health/deep: what an operator checks after a deploy. 404 without the secret (the same PURGE_SECRET the cleanup job uses); then a real round trip to the
  // Catalyst Cache (put, get, del of a probe key) and to Stratus (put, head, delete of a tiny object). Numbers and words only: never an env value or an error text.
  async function deepHealth(req, res) {
    const want = env.PURGE_SECRET || '';
    const hash = (v) => require('node:crypto').createHash('sha256').update(String(v)).digest();
    if (!want || req.method !== 'GET' || !require('node:crypto').timingSafeEqual(hash(req.headers['x-purge-secret'] || ''), hash(want))) return json(res, 404, { error: 'not found' });
    lastReq = req;
    const timed = async (fn) => { const t = Date.now(); let ok = false; try { ok = !!(await Promise.race([fn(), new Promise((_, no) => { const x = setTimeout(() => no(new Error('timeout')), 3000); if (x.unref) x.unref(); })])); } catch (_) { ok = false; } return { ok, ms: Date.now() - t }; };
    const probe = 'hp:' + instanceId + ':' + require('node:crypto').randomBytes(4).toString('hex');
    const cacheR = await timed(async () => {
      if (liveCache.probe) return (await liveCache.probe(probe)) && (await liveCache.healthy());   // the real Catalyst Cache, never the fallback Map
      if (!(await liveCache.put(probe, { n: probe }, { ttlHours: 1 }))) return false;
      const back = await liveCache.get(probe);
      await liveCache.del(probe);
      return !!back && back.n === probe;
    });
    const fileKey = 'live/_health/' + instanceId + '-' + probe.slice(-8);
    const filesR = await timed(async () => {
      await liveFiles.put(fileKey, Buffer.from('ok'), { contentType: 'text/plain' });
      const there = await liveFiles.head(fileKey);
      await liveFiles.del(fileKey);
      return there;
    });
    const mu = process.memoryUsage();
    return json(res, 200, {
      instance: instanceId, draining: drain.draining(),
      cache: { mode: liveCache.kind === 'catalyst' ? 'catalyst' : 'memory', ok: cacheR.ok, ms: cacheR.ms, breaker: (await liveCache.healthy()) ? 'closed' : 'open' },
      files: { mode: liveFiles.kind === 'stratus' ? 'stratus' : 'memory', ok: filesR.ok, ms: filesR.ms },
      memory: { rssMb: Math.round(mu.rss / 1048576), heapMb: Math.round(mu.heapUsed / 1048576), level: guard.level() },
      streams: streamsOpen.size(),
    });
  }
  const handler = (req, res) => {
    const url = new URL(req.url, 'http://localhost');
    const p = url.pathname;
    if (p === '/health/deep') return deepHealth(req, res).catch(() => json(res, 500, { error: 'internal error' }));
    if (p === '/health') return drain.draining() ? json(res, 503, { status: 'draining' }, { 'Retry-After': '1' }) : json(res, 200, { status: 'ok' });
    if (guard.hard() && p !== '/api' && !p.startsWith('/api/')) return json(res, 503, { error: 'busy', retryMs: 2000 }, { 'Retry-After': '2' });
    if (p === '/api' || p.startsWith('/api/')) return api(req, res, url);
    // Everything else is a page (static.js): GET and HEAD only, /<CODE> redirects to /ask/#<CODE>.
    serveStatic(req, res, url, undefined, { roomsFront: env.ROOMS_FRONT === '1', lightOnly: require('./light-only').isOn(env) });
  };
  // The lifecycle clock (D1/D2): rooms lose and end their host, and open rows whose room is gone end, with no request needed. Every minute in the process
  // (it borrows the last request's SDK context, as the host-loss ending already does) and from the cleanup job's endpoint (a fresh context after a restart).
  async function tick() { await cohost.tick(); await stage.tick(); if (lastReq) await library.sweepGone(lastReq, clock()); }
  const tickTimer = setIv(() => { tick().catch(() => {}); }, 60000);
  if (tickTimer.unref) tickTimer.unref();
  const stop = () => { guard.stop(); roomsHere.release(); roomsHelpers.release(); changes.closeAll(); for (const t of timers) { clearInterval(t); clearTimeout(t); } timers.length = 0; };
  return { handler, stop, tick, libFor, drain, guard, streamsOpen, modules: { liveCache, liveFiles, changes, cohost, stage, bus, cache, reactions, limits, auth, sessions, upcoming, library, packages, workdrive, directory, grants, connections, youtube, publisher, hostVersions, macVersion, fanout, guests, lab } };
}

module.exports = { makeApp };
