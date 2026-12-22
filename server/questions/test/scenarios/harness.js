'use strict';
// The cross-surface scenario harness (docs/plans one-truth B3). It builds the REAL app (appsail/server-app.js makeApp) on an in-memory
// Data Store, listens on port 0 and answers as each surface would draw it. Fakes: sign-in (`x-test-user: <email>` stands for a web
// session cookie; the Mac is a real DeviceLink row and a Bearer token) and the clock (`advance(ms)`).
//   const h = await start();
//   h.web(email).get('/api/plans')          a signed-in browser (sends x-greenroom: 1, as the pages do)
//   h.mac(email).post('/api/library/sessions', body, { 'x-host-key': k })    the Mac with its device token
//   h.anon.get('/api/invite/<token>')       no sign-in
//   await h.restart()                       a new app on the SAME Data Store; every in-memory room, cache and timer is gone
//   h.advance(ms)                           moves the fake clock the app reads (sleep-free)
//   await h.surfaces(email)                 what the library list, trash, plans, upcoming and connections would draw for that person
//   await h.stop()
const http = require('node:http');
const crypto = require('node:crypto');
const { makeFakeDatastore } = require('../fake-datastore');
const { makeTables } = require('../../appsail/tables');
const { makeStore } = require('../../appsail/store');
const { makeApp } = require('../../appsail/server-app');

const sha = (s) => crypto.createHash('sha256').update(String(s)).digest('hex');
const userIdOf = (email) => String(1000 + (parseInt(sha(email).slice(0, 6), 16) % 9000));
const nameOf = (email) => email.split('@')[0].replace(/^./, (c) => c.toUpperCase());
const macTokenOf = (email) => sha('mac:' + email);

async function start({ now = Date.now(), env = {}, fetch: fetchFn = undefined, shared = false, liveCache = null, files = null, rss = undefined } = {}) {
  const fake = makeFakeDatastore();
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const clock = { t: now };
  const h = { fake, store, clock, url: '', app: null, server: null, macs: new Set(), extra: [] };
  // shared: true puts every app of this harness on ONE memory live cache (the poll fanout between them is on), the way AppSail instances share the Catalyst Cache segment.
  // The cache outlives restart(), as the real one does. h.instance(id) adds another app on the same Data Store, clock and cache.
  const { makeMemoryCache } = require('../../appsail/live-cache');
  // liveCache: a cache to share instead (makeLiveCache over a fake segment, to fail it); files: the live-bytes twin; rss: a memory reading for the guard.
  if (shared || liveCache) h.liveCache = liveCache || makeMemoryCache({ clock: () => clock.t, log: () => {} });
  if (files) h.files = files;

  // Fake sign-in: the lookup is what Catalyst's cookie check would answer.
  const lookup = async (req) => {
    const email = req.headers['x-test-user'];
    return email ? { user_id: userIdOf(String(email)), email_id: String(email), first_name: nameOf(String(email)), last_name: '' } : null;
  };
  const extra = () => ({ ...(h.liveCache ? { liveCache: h.liveCache } : {}), ...(h.files ? { files: h.files } : {}), ...(rss ? { rss } : {}) });
  const { makeAuth } = require('../../appsail/auth');
  const { makeLib, makeMemory } = require('../../appsail/libstore');

  async function boot() {
    const memory = makeMemory();
    const libFor = () => makeLib({ backend: store.lib, memory, warn: () => {} });
    // auth writes (DeviceLink) must reach the change feed too, so it asks the app's own wrapped libFor (set once makeApp has returned).
    const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req), clock: () => clock.t });
    h.app = makeApp({ storeFor: () => store, libFor, auth, clock: () => clock.t, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test', ...(shared ? { LIVE_CACHE_SEGMENT: 'test' } : {}), ...env }, ...(shared ? { instanceId: 'instA' } : {}), ...extra(), ...(fetchFn ? { fetch: fetchFn } : {}) });
    h.server = http.createServer(h.app.handler);
    await new Promise((r) => h.server.listen(0, '127.0.0.1', r));
    h.url = 'http://127.0.0.1:' + h.server.address().port;
  }
  async function shutdown() {
    for (const x of h.extra.splice(0)) await x.stop();
    h.app.stop();
    h.server.closeAllConnections && h.server.closeAllConnections();
    await new Promise((r) => h.server.close(r));
  }

  async function call(method, path, { headers = {}, body } = {}) {
    const res = await fetch(h.url + path, { method, headers: { ...(body !== undefined ? { 'content-type': 'application/json' } : {}), ...headers }, body: body !== undefined ? JSON.stringify(body) : undefined });
    const text = await res.text();
    let json = null; try { json = text ? JSON.parse(text) : null; } catch (_) { /* not JSON */ }
    return { status: res.status, body: json, text, headers: res.headers };
  }
  const client = (base) => ({
    get: (p, headers) => call('GET', p, { headers: { ...base, ...headers } }),
    post: (p, body = {}, headers) => call('POST', p, { headers: { ...base, ...headers }, body }),
    patch: (p, body = {}, headers) => call('PATCH', p, { headers: { ...base, ...headers }, body }),
    del: (p, headers) => call('DELETE', p, { headers: { ...base, ...headers } }),
  });
  // Another AppSail instance: its own app, server and in-memory state; the Data Store, the clock and (shared) the live cache are the first one's.
  h.instance = async (id = 'instB', { drainOptions } = {}) => {
    const libFor = () => makeLib({ backend: store.lib, memory: makeMemory(), warn: () => {} });
    const auth = makeAuth({ lookup, libFor: (req) => app.libFor(req), clock: () => clock.t });
    const app = makeApp({ storeFor: () => store, libFor, auth, clock: () => clock.t, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test', ...(shared ? { LIVE_CACHE_SEGMENT: 'test' } : {}), ...env }, instanceId: id, ...extra(), ...(drainOptions ? { drainOptions } : {}) });
    const server = http.createServer(app.handler);
    await new Promise((r) => server.listen(0, '127.0.0.1', r));
    const url = 'http://127.0.0.1:' + server.address().port;
    const go = async (method, path, { headers = {}, body } = {}) => {
      const res = await fetch(url + path, { method, headers: { ...(body !== undefined ? { 'content-type': 'application/json' } : {}), ...headers }, body: body !== undefined ? JSON.stringify(body) : undefined });
      const text = await res.text(); let json = null; try { json = text ? JSON.parse(text) : null; } catch (_) { /* not JSON */ }
      return { status: res.status, body: json, text };
    };
    const inst = { app, url, get: (p, headers) => go('GET', p, { headers }), post: (p, body = {}, headers) => go('POST', p, { headers, body }),
      stop: async () => { if (inst.dead) return; inst.dead = true; app.stop(); server.closeAllConnections && server.closeAllConnections(); await new Promise((r) => server.close(r)); } };
    inst.kill = inst.stop;   // the process is gone: its timers stop, its sockets reset, no flush, no `moved` frame (the chaos tests)
    h.extra.push(inst);
    return inst;
  };
  h.anon = client({});
  h.web = (email) => client({ 'x-test-user': email, 'x-greenroom': '1' });
  // The Mac: a linked device. The DeviceLink row is what linking writes (the token itself is never stored, only its SHA-256).
  let linking = Promise.resolve();
  h.mac = (email) => {
    if (!h.macs.has(email)) {
      h.macs.add(email);
      const token = macTokenOf(email);
      linking = linking.then(() => store.lib.insert('DeviceLink', { token_hash: sha(token), user_id: userIdOf(email), email, user_name: nameOf(email), name: 'Test Mac', created: clock.t, last_seen: clock.t }));
    }
    const c = client({ authorization: 'Bearer ' + macTokenOf(email), 'x-greenroom-version': '99.0.0' });
    const wrap = (f) => async (...a) => { await linking; return f(...a); };
    return { get: wrap(c.get), post: wrap(c.post), patch: wrap(c.patch), del: wrap(c.del) };
  };
  h.userId = userIdOf;
  // The change feed as an account sees it: wait for the writes the last step made to be resolved, then read the versions (JSON snapshot).
  h.feed = async (email) => { await h.app.modules.changes.idle(); return (await h.web(email).get('/api/account/changes')).body; };
  // Which accounts' versions moved between two feeds, for one topic: feeds = {email: snapshot}.
  h.moved = (before, after, topic) => Object.keys(after).filter((e) => after[e].topics[topic] !== before[e].topics[topic]);
  h.feeds = async (emails) => Object.fromEntries(await Promise.all(emails.map(async (e) => [e, await h.feed(e)])));

  h.advance = (ms) => { clock.t += ms; return clock.t; };
  // The timers of the app, run by hand on the fake clock (rooms losing and ending their host, the sweep of open rows whose room is gone), then wait for the
  // writes they made. No request is made, so nothing but the timers can have moved anything.
  h.tick = async () => { await h.app.tick(); for (let i = 0; i < 5; i++) await new Promise((r) => setImmediate(r)); await h.app.modules.changes.idle(); };
  h.now = () => clock.t;
  h.restart = async () => { await shutdown(); await boot(); };
  h.stop = shutdown;

  // What each surface would draw for this person, from the real endpoints.
  h.surfaces = async (email) => {
    const w = h.web(email);
    const [sessions, trash, plans, upcoming, connections] = await Promise.all([
      w.get('/api/library/sessions'), w.get('/api/library/sessions?trashed=1'), w.get('/api/plans'), w.get('/api/schedule/upcoming'), w.get('/api/account/connections'),
    ]);
    const rows = (sessions.body && sessions.body.sessions) || [];
    // The live/ended word of each session: the library's own answer (open = live, otherwise ended).
    const words = Object.fromEntries(rows.map((r) => [r.id, r.open ? 'live' : 'ended']));
    return { sessions, trash, plans, upcoming, connections, rows, words };
  };

  // The Mac starts a session: a room (host key), opened, saved to the library and, when asked, bound to a plan. Returns what later steps need.
  h.macStart = async (email, { title = 'Optics', plan = true } = {}) => {
    const mac = h.mac(email);
    const made = await mac.post('/api/questions/session', { title, teamCode: true });
    if (made.status !== 201) throw new Error('create session ' + made.status + ' ' + made.text);
    const { code, teamCode, hostKey } = made.body;
    const hk = { 'x-host-key': hostKey };
    const opened = await mac.post('/api/cohost/' + teamCode + '/open', {}, hk);
    const started = h.now();
    const saved = await mac.post('/api/library/sessions', { code, title, started }, hk);
    let planned = null;
    if (plan) planned = await mac.post('/api/plans', { title, live: { code } }, hk);
    return { code, teamCode, hostKey, hk, opened, saved, planned, id: saved.body && saved.body.id, started, mac };
  };
  // The Mac ends it: the room closes, then the library row.
  h.macEnd = async (email, s) => {
    const closed = await h.mac(email).post('/api/questions/session/' + s.code + '/close', {}, s.hk);
    const ended = await h.mac(email).post('/api/library/sessions/' + s.id + '/close', { ended: h.now() });
    return { closed, ended };
  };

  await boot();
  return h;
}

module.exports = { start, userIdOf };
