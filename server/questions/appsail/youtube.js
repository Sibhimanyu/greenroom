'use strict';
// YouTube held by the server (docs/specs/youtube-publish.md Y1 to Y9; connections.md phase 2). A person connects a channel once through
// Google's consent screen; the refresh token is kept ENCRYPTED in ConnectionToken (one row per user and channel); this server uses it to
// upload from the owner's WorkDrive (youtube-publish.js). No token ever reaches a page.
//   GET  /api/connections/youtube/channels     -> {configured, channels:[{id, name, avatar, since, needsReconnect}], app:{own, clientIdTail}, problem}
//   POST /api/connections/youtube/token {channelId} -> {accessToken, expiresAt}  (Mac only) | 404 | 410 {error:'reconnect'}   (docs/specs/youtube-server.md)
//   POST /api/connections/youtube/connect      -> {url}  (page: X-Greenroom: 1)   an address with a signed 10-minute ticket
//   GET  /api/connections/youtube/connect?t=   -> 302 to Google's consent page (the ticket, or a web sign-in, says who)
//   GET  /api/connections/youtube/callback     -> html page; exchanges the code, reads the channel; stores the token when the browser's sign-in is the
//                                                 ticket's person, otherwise it stores nothing and asks (AS2, connect-confirm.js)
//   POST /api/connections/youtube/confirm {value, cancel?} -> {ok, card, kind, next, tab}   (the question page: header) | 410 {code:'expired'}
//   POST /api/connections/youtube/disconnect {channelId} -> {ok}   (page: header) revokes at Google, deletes the row
//   tokenFor(userId, channelId, req) -> access token (cached); throws YtError('not_connected' | 'reconnect' | 'youtube_not_configured' | 'upstream')
// Not configured (no Greenroom Google client in env, no own app saved by the user, or no CONNECTIONS_KEY): 503 `youtube_not_configured`.
// Table ConnectionToken (docs/specs/youtube-publish.md): until it exists connecting answers 503 `not_ready` and nothing is kept in memory.
const R = require('./youtube-rules');
const C = require('./connections-rules');
const WD = require('./workdrive-rules');
const { tail, cardOf, shellOf } = require('./workdrive');
const CR = require('./connect-rules');
const CC = require('./connect-confirm');
const Rooms = require('./connected-page');
const { makeMemoryCache } = require('./live-cache');
const { fromOurPage } = require('./auth');

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const NOT_SET_UP = "YouTube isn't set up on the server yet.";
const NOT_READY = "Greenroom can't keep YouTube connections yet (a table is missing on the server).";
const REFRESH_LEAD_MS = 2 * 60 * 1000;

class YtError extends Error { constructor(status, code, message) { super(message); this.status = status; this.code = code; } }

const YT_ICON = '<svg width="30" height="30" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" aria-hidden="true" style="color:var(--body)"><rect x="3" y="6" width="18" height="12" rx="3.5"/><path d="M10.5 9.5v5l4.2-2.5z"/></svg>';
const FOOT = 'Greenroom uploads straight from your cloud copy to your channel.';
const shell = shellOf(YT_ICON, FOOT);
const page = (title, message, ok, opts) => shell(title, message, ok, tail(ok, { ...opts, kind: 'youtube' }), ok ? 200 : 400);
const askPage = (q, value) => shell(q.title, q.message, false, { head: '', attrs: '', body: CC.buttons('/api/connections/youtube/confirm', value) }, 200);
const settled = (title, message, ok, opts) => { const t = tail(ok, { ...opts, kind: 'youtube' }); return out(200, { ok, card: cardOf(YT_ICON)(title, message, ok, t), kind: 'youtube', next: (opts && opts.next) || '', tab: !!(opts && opts.tab) }); };

function makeYouTube({ auth, libFor, fetch = globalThis.fetch, env = process.env, clock = Date.now, cache: used = makeMemoryCache({ clock }) } = {}) {
  const confirm = CC.makeConfirm({ provider: 'youtube', keyOf: () => R.confirmKey(env), cache: used, clock });
  const cache = new Map();      // userId|channelId -> {accessToken, until}
  const inflight = new Map();
  const form = (o) => new URLSearchParams(o).toString();

  async function google(url, fields) {
    let res;
    try { res = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: form(fields) }); } catch (_) { throw new YtError(502, 'upstream', 'Google did not answer. Try again.'); }
    let json = {};
    try { json = await res.json(); } catch (_) { /* read as an error below */ }
    return { status: res.status, json: json && typeof json === 'object' ? json : {} };
  }
  // The client this user's tokens are issued by: their own app (phase 1 vault) when saved, else Greenroom's from env. Needs CONNECTIONS_KEY.
  async function clientOf(lib, userId) {
    if (!C.keyOf(env)) return null;
    const row = (await lib.select('ConnectionVault', { user_id: String(userId), service: 'youtube' }))[0];
    const own = row ? C.decryptFields(row.creds, userId, 'youtube', env) : null;
    return R.clientFor(env, own);
  }
  // Health of the client in use (YT1.2): a refresh with a made-up token. Cached 10 minutes per client; a network failure reports nothing.
  const probes = new Map();
  const probeKey = (client) => client.clientId + '|' + require('node:crypto').createHash('sha256').update(client.clientSecret).digest('hex').slice(0, 12);
  async function problemOf(client) {
    if (!client) return null;
    const key = probeKey(client), hit = probes.get(key);
    if (hit && hit.until > clock()) return R.problemFor(client, hit.verdict);
    let verdict = 'unknown';
    try { verdict = R.probeVerdict((await google(R.TOKEN_ENDPOINT, { grant_type: 'refresh_token', client_id: client.clientId, client_secret: client.clientSecret, refresh_token: 'probe' })).json); } catch (_) { /* best effort */ }
    if (verdict !== 'unknown') { if (probes.size > 200) probes.clear(); probes.set(key, { verdict, until: clock() + R.PROBE_TTL_MS }); }
    return R.problemFor(client, verdict);
  }
  const tokenHits = new Map();   // userId -> [ms]: 30 token answers a minute per person
  const tokenAllowed = (userId) => { const now = clock(), a = (tokenHits.get(userId) || []).filter((t) => now - t < 60000); if (a.length >= 30) { tokenHits.set(userId, a); return false; } a.push(now); tokenHits.set(userId, a); return true; };
  const refuse = (problem) => { const r = R.PROBLEM_REFUSALS[problem]; return out(r.status, { error: problem, message: r.message }); };
  const rowsOf = (lib, userId) => lib.select('ConnectionToken', { user_id: String(userId), service: 'youtube' });
  const channelRow = async (lib, userId, channelId) => (await rowsOf(lib, userId)).find((r) => r.account_id === channelId) || null;
  const publicChannel = (r, client) => ({ id: r.account_id, name: r.label || r.account_id, avatar: r.avatar || '', since: Number(r.created) || 0, needsReconnect: R.needsReconnect(r.app, client) });
  const revoke = async (token) => { try { await fetch(R.REVOKE_ENDPOINT, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: form({ token }) }); } catch (_) { /* best effort */ } };

  async function refresh(userId, channelId, req) {
    const lib = libFor(req);
    const row = await channelRow(lib, userId, channelId);
    if (!row) throw new YtError(409, 'not_connected', 'That YouTube channel is not connected.');
    if (!C.keyOf(env)) throw new YtError(503, 'youtube_not_configured', NOT_SET_UP);
    const token = R.openToken(row.token, userId, channelId, env);
    // AS1: only Google saying the grant is gone deletes a connection. A token that does not open is our key or server problem: the row stays.
    if (!token) throw new YtError(503, 'unavailable', 'Greenroom could not use the saved YouTube connection just now. Try again later, or connect YouTube again.');
    const client = await clientOf(lib, userId);
    if (!client) throw new YtError(503, 'youtube_not_configured', NOT_SET_UP);
    // The token belongs to the client that issued it (YT1.6): when the client in use changed, the row stays and says "needs reconnect".
    if (R.needsReconnect(row.app, client)) throw new YtError(409, 'reconnect', 'YouTube needs to be connected again.');
    const { json } = await google(R.TOKEN_ENDPOINT, { grant_type: 'refresh_token', client_id: client.clientId, client_secret: client.clientSecret, refresh_token: token });
    if (json.error || !json.access_token) {
      if (json.error === 'invalid_grant' || json.error === 'invalid_code') { await lib.remove('ConnectionToken', row.id); throw new YtError(409, 'reconnect', 'YouTube needs to be connected again.'); }
      if (/^(admin_policy_enforced|org_internal)$/.test(String(json.error || ''))) throw new YtError(409, 'reconnect', 'YouTube needs to be connected again.');   // an admin block: keep the row
      if (/^(invalid|deleted|unauthorized|disabled)_client$/.test(String(json.error || ''))) { probes.delete(probeKey(client)); throw new YtError(409, 'reconnect', 'YouTube needs to be connected again.'); }   // the client is the problem, not the channel: keep the row
      throw new YtError(502, 'upstream', 'Google did not answer. Try again.');
    }
    const hit = { accessToken: String(json.access_token), until: clock() + (Number(json.expires_in) || 3600) * 1000 };
    cache.set(userId + '|' + channelId, hit);
    return hit;
  }
  async function tokenFor(userId, channelId, req, { fresh = false } = {}) {
    const key = userId + '|' + channelId;
    const hit = cache.get(key);
    if (!fresh && hit && hit.until - REFRESH_LEAD_MS > clock()) return hit.accessToken;
    if (!inflight.has(key)) inflight.set(key, refresh(String(userId), channelId, req).finally(() => inflight.delete(key)));
    return (await inflight.get(key)).accessToken;
  }

  async function callback({ query, headers, req }) {
    const q = query || {};
    const st = CR.splitState(R.verifyTicket('s', q.state, env, clock()) || '');
    const userId = st.id, ctx = { next: st.next, tab: st.tab };
    if (!userId) return page('That link ran out', 'Go back to Greenroom and press Connect YouTube again.', false);
    const lib = libFor(req);
    const client = await clientOf(lib, userId);
    if (!client) return page('YouTube is not set up', NOT_SET_UP, false, { ...ctx, retry: false });
    if (q.error) return page('Not connected', q.error === 'access_denied' ? 'You chose not to connect YouTube. Go back to Greenroom and try again when you are ready.' : 'Google could not finish connecting. Go back to Greenroom and try again.', false, ctx);
    if (typeof q.code !== 'string' || !q.code || q.code.length > 600) return page('Not connected', 'Google sent no sign-in code. Go back to Greenroom and try again.', false, ctx);
    const origin = WD.originOf(headers, env);
    let r;
    try { r = await google(R.TOKEN_ENDPOINT, { grant_type: 'authorization_code', client_id: client.clientId, client_secret: client.clientSecret, redirect_uri: R.redirectUri(origin), code: q.code }); } catch (_) { return page('Not connected', 'Google did not answer. Go back to Greenroom and try again.', false, ctx); }
    if (r.json.error || !r.json.refresh_token || !r.json.access_token) return page('Not connected', 'Google refused the sign-in. Go back to Greenroom and try again.', false, ctx);
    const refreshToken = String(r.json.refresh_token);
    let channel = null;
    try {
      const res = await fetch(R.CHANNELS_URL, { headers: { Authorization: 'Bearer ' + r.json.access_token } });
      if (res.ok) channel = R.channelFromList(await res.json());
    } catch (_) { /* no channel read: handled below */ }
    if (!channel) { await revoke(refreshToken); return page('No YouTube channel found', 'That Google account has no YouTube channel Greenroom can upload to. Brand-account channels you own or manage show up when Google asks which channel.', false, ctx); }
    // AS2: only the ticket's own person, signed in in this browser, is stored at once. A Google account says nothing about a Greenroom account.
    let mine = null;
    try { const u = await auth.userFor(req); if (u && String(u.userId) === String(userId)) mine = u; } catch (_) { /* not known: ask */ }
    const d = { u: String(userId), rt: refreshToken, channel, app: R.issuerOf(client), next: ctx.next || '', tab: !!ctx.tab };
    try {
      if (!mine) {
        let who = st.who;
        if (!who) { const dev = (await lib.select('DeviceLink', { user_id: String(userId) }))[0]; if (dev) who = { name: dev.user_name, email: dev.email }; }
        return askPage(CC.question('YouTube channel', who), confirm.seal(userId, d));
      }
      const stored = await storeChannel(lib, d);
      if (!stored) return page('Not connected', NOT_READY, false, { ...ctx, retry: false });
    } catch (e) { console.error('youtube store error', e && e.message ? e.message : String(e)); return page('Not connected', 'Greenroom could not save the connection. Try again.', false, ctx); }
    return page('YouTube is connected', connectedWords(channel), true, ctx);
  }
  const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
  const connectedWords = (channel) => Rooms.isOn() ? Rooms.uploadsTo(esc(channel.name)) : `Greenroom can now upload to ${esc(channel.name)}.`;
  // The approved grant becomes the person's channel. False: the table is missing and nothing was kept.
  async function storeChannel(lib, d) {
    const { u: userId, rt: refreshToken, channel } = d, now = clock();
    const have = await channelRow(lib, userId, channel.id);
    const row = { user_id: String(userId), service: 'youtube', account_id: channel.id, label: channel.name, avatar: channel.avatar, app: d.app, token: R.sealToken(refreshToken, userId, channel.id, env), updated: now };
    if (have) { await lib.update('ConnectionToken', have.id, row); const old = R.openToken(have.token, userId, channel.id, env); if (old && old !== refreshToken) await revoke(old); }
    else {
      const ins = await lib.insert('ConnectionToken', { ...row, created: now });
      if (ins.stored === 'memory') { await lib.remove('ConnectionToken', ins.id); await revoke(refreshToken); return false; }
    }
    cache.delete(userId + '|' + channel.id);
    return true;
  }
  async function confirmRoute({ body, req }) {
    const value = body && body.value;
    const d = confirm.open(value);
    if (!d || !(await confirm.take(value))) return err(410, 'That link ran out. Go back to Greenroom and press Connect YouTube again.', 'expired');
    const ctx = { next: CR.cleanNext(d.next), tab: !!d.tab };
    if (body.cancel === true) { await revoke(d.rt); return settled('Not connected', 'Nothing was connected. You can close this tab.', false, ctx); }
    let stored;
    try { stored = await storeChannel(libFor(req), d); } catch (e) {
      console.error('youtube store error', e && e.message ? e.message : String(e));
      await confirm.release(value);
      return err(503, 'Greenroom could not save the connection. Try again.', 'unavailable');
    }
    if (!stored) return settled('Not connected', NOT_READY, false, { ...ctx, retry: false });
    return settled('YouTube is connected', connectedWords(d.channel), true, ctx);
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {} }) {
    const m = /^\/api\/connections\/youtube\/([a-z]+)\/?$/.exec(path || '');
    if (!m) return null;
    const route = m[1];
    try {
      if (route === 'callback') return method === 'GET' ? await callback({ query, headers, req }) : err(405, 'method not allowed');
      if (route === 'confirm') return method !== 'POST' ? err(405, 'method not allowed') : !fromOurPage(headers) ? err(403, 'forbidden') : await confirmRoute({ body, req });
      if (route === 'connect' && method === 'GET') {
        const ticket = query.t ? CR.splitState(R.verifyTicket('t', query.t, env, clock()) || '') : null;
        let userId = ticket ? ticket.id : null;
        const ctx = ticket && (ticket.next || ticket.tab) ? { next: ticket.next, tab: ticket.tab } : CR.ctxFromRequest(query, null);
        if (query.t && !userId) return page('That link ran out', 'Go back to Greenroom and press Connect YouTube again.', false);
        let who = ticket && ticket.who;
        if (!userId) {
          const me = await auth.userFor(req);
          if (!me) return { status: 302, redirect: '/app/signin/?next=' + encodeURIComponent('/api/connections/youtube/connect' + (ctx.next || ctx.tab ? '?' + new URLSearchParams({ ...(ctx.next ? { next: ctx.next } : {}), ...(ctx.tab ? { tab: '1' } : {}) }).toString() : '')) };
          userId = me.userId;
          who = { name: me.name, email: me.email };
        }
        const client = await clientOf(libFor(req), userId);
        if (!client) return page('YouTube is not set up', NOT_SET_UP, false, { ...ctx, retry: false });
        const bad = await problemOf(client);
        if (bad) return page('Not connected', R.PROBLEM_REFUSALS[bad].message, false, ctx);
        const origin = WD.originOf(headers, env);
        if (!origin) return page('Not connected', 'Greenroom could not tell its own address. Try again.', false, ctx);
        return { status: 302, redirect: R.authUrl({ clientId: client.clientId, origin, state: R.signTicket('s', CR.withCtx(userId, { ...ctx, who }), env, clock()) }) };
      }
      const me = await auth.userFor(req);
      if (!me) return err(401, 'Sign in first.');
      const lib = libFor(req);
      const guard = () => (!me.deviceId && !fromOurPage(headers) ? err(403, 'forbidden') : null);
      if (route === 'channels' && method === 'GET') {
        const client = await clientOf(lib, me.userId);
        const problem = await problemOf(client);
        return out(200, { configured: !!client, channels: (await rowsOf(lib, me.userId)).map((r) => publicChannel(r, client)), app: { own: !!client && client.app === 'own', clientIdTail: client ? R.idTail(client.clientId) : '' }, problem });
      }
      if (route === 'connect' && method === 'POST') {
        const g = guard(); if (g) return g;
        const client = await clientOf(lib, me.userId);
        if (!client) return err(503, NOT_SET_UP, 'youtube_not_configured');
        const bad = await problemOf(client);
        if (bad) return refuse(bad);
        const origin = WD.originOf(headers, env);
        if (!origin) return err(400, 'bad request');
        return out(200, { url: origin + '/api/connections/youtube/connect?t=' + R.signTicket('t', CR.withCtx(me.userId, { ...CR.ctxFromRequest(query, body), who: { name: me.name, email: me.email } }), env, clock()) });
      }
      if (route === 'token' && method === 'POST') {
        // The Mac's own upload (YT4): an access token for a channel this person connected. Device token only: no token ever reaches a page.
        if (!me.deviceId) return err(403, 'Only a signed-in Mac can ask for this.', 'mac_only');
        if (!tokenAllowed(String(me.userId))) return err(429, 'Slow down a little, then try again.');
        const channelId = body && typeof body.channelId === 'string' ? body.channelId : '';
        const have = channelId ? await channelRow(lib, me.userId, channelId) : null;
        if (!have) return err(404, 'not found');
        if (R.needsReconnect(have.app, await clientOf(lib, me.userId))) { cache.delete(me.userId + '|' + channelId); return out(410, { error: 'reconnect' }); }
        try {
          const hit = await (async () => { await tokenFor(me.userId, channelId, req); return cache.get(String(me.userId) + '|' + channelId); })();
          return out(200, { accessToken: hit.accessToken, expiresAt: hit.until });
        } catch (e) {
          if (e instanceof YtError && e.code === 'reconnect') return out(410, { error: 'reconnect' });
          throw e;
        }
      }
      if (route === 'disconnect' && method === 'POST') {
        const g = guard(); if (g) return g;
        const channelId = body && typeof body.channelId === 'string' ? body.channelId : '';
        const row = channelId ? await channelRow(lib, me.userId, channelId) : null;
        if (row) {
          const token = R.openToken(row.token, me.userId, channelId, env);
          if (token) await revoke(token);
          await lib.remove('ConnectionToken', row.id);
        }
        cache.delete(me.userId + '|' + channelId);
        return out(200, { ok: true });
      }
      return err(['channels', 'connect', 'disconnect', 'token'].includes(route) ? 405 : 404, ['channels', 'connect', 'disconnect', 'token'].includes(route) ? 'method not allowed' : 'not found');
    } catch (e) {
      if (e instanceof YtError) return err(e.status, e.message, e.code);
      console.error('youtube error', e && e.message ? e.message : String(e));
      return err(503, 'That did not work. Try again.');
    }
  }
  return { handle, tokenFor, channelRow, YtError };
}

module.exports = { makeYouTube, YtError, NOT_SET_UP };
