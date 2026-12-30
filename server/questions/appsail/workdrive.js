'use strict';
// The WorkDrive carrier's sign-in (docs/specs/workdrive-sharing.md). One server-based Zoho client ("Greenroom Web"); its secret
// (env ZOHO_CLIENT_SECRET) never leaves this process. A person connects WorkDrive once per Greenroom account; the refresh token is
// kept ENCRYPTED in the WorkDriveLink table and the Mac only ever receives short-lived access tokens.
//   GET  /api/workdrive/status      -> {configured, connected, dc?, since?}
//   POST /api/workdrive/connect     -> {url}   (signed in) the address to open in the browser; carries a signed 10-minute ticket
//   GET  /api/workdrive/connect?t=  -> 302 to Zoho's consent page (the ticket, or a web sign-in, says who)
//   GET  /api/workdrive/callback    -> html page; exchanges the code and stores the link when the browser's sign-in is the ticket's person, or the Zoho
//                                       email that approved is theirs; otherwise it stores nothing and asks (AS2, connect-confirm.js)
//   POST /api/workdrive/confirm {value, cancel?} -> {ok, card, kind, next, tab}   (the question page: header X-Greenroom) | 410 {code:'expired'}
//   GET  /api/workdrive/token       -> {accessToken, expiresIn, dc}   (a Mac's device token ONLY: a web cookie gets 403, so no page script can ever read a token)
//   POST /api/workdrive/disconnect  -> {ok}
//   tokenFor(userId, req)           -> {accessToken, dc, api, upload, download, scopes}  (server-side use by packages.js and grants.js; throws WdError)
// Who is who (grants.js): the callback (and, for links made before, the first status/token call) asks WorkDrive `users/me` and keeps the
// Greenroom email, the Zoho user id (zuid) and the Zoho email in WorkDriveLink (email, zuid, zoho_email), then tells `onConnected` so
// waiting edit grants apply. UNVERIFIED: the users/me answer shape (data.id, data.attributes.email_id).
// Answers: {status, body} (json), {status, redirect} or {status, html}. Tokens and the secret are never logged or sent to a page.
const R = require('./workdrive-rules');
const { fromOurPage } = require('./auth');
const CR = require('./connect-rules');
const CC = require('./connect-confirm');
const { makeMemoryCache } = require('./live-cache');
const { isProduction } = require('./environment');

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const NOT_SET_UP = "WorkDrive isn't set up on the server yet.";
const Light = require('./light-only');
const Rooms = require('./connected-page');   // the same pages in the Rooms style, with ROOMS_FRONT
const REFRESH_LEAD_MS = 2 * 60 * 1000;

class WdError extends Error {
  constructor(status, code, message) { super(message); this.status = status; this.code = code; }
}
// The pages Zoho's consent lands on (connected, or why not): a Greenroom card in the portal's tokens (app.css, DESIGN.md), light and dark.
const PAGE_CSS = ':root{--bg:#FAFAF7;--soft:#FFFFFF;--ink:#101828;--body:#475467;--faint:#667085;--line:#EAECF0;--green:#78C000;--green-text:#2F6118;--on-green:#101828;--tint:#EEF6DC;--warn-bg:#FEF6E7;--warn:#96600A;--shadow:0 12px 40px rgba(16,24,40,.10);color-scheme:light dark}' +
  '@media (prefers-color-scheme:dark){:root{--bg:#0F1115;--soft:#171A20;--ink:#F2F4F7;--body:#C5CBD5;--faint:#98A2B3;--line:#2A2F38;--green:#72B60C;--green-text:#8FD14F;--tint:#1E2A12;--warn-bg:#2B2210;--warn:#F0B24A;--shadow:0 12px 40px rgba(0,0,0,.5)}.logo-l{display:none}.logo-d{display:block!important}}' +
  '*{box-sizing:border-box}body{margin:0;min-height:100vh;min-height:100dvh;display:grid;grid-template-rows:auto 1fr auto;background:var(--bg);color:var(--ink);font:15px/1.5 -apple-system,BlinkMacSystemFont,"SF Pro Text","Segoe UI",Roboto,Helvetica,Arial,sans-serif;' +
  'background-image:radial-gradient(60rem 30rem at 50% -10%,var(--tint),transparent 70%)}' +
  'header{padding:20px 28px}header img{height:26px;display:block}.logo-d{display:none}' +
  'main{display:grid;place-items:center;padding:24px}' +
  '.card{width:min(440px,100%);background:var(--soft);border:1px solid var(--line);border-radius:20px;box-shadow:var(--shadow);padding:40px 36px 32px;text-align:center}' +
  '.pair{display:flex;align-items:center;justify-content:center;gap:14px;margin-bottom:24px}' +
  '.tile{width:56px;height:56px;border-radius:16px;display:grid;place-items:center;background:var(--bg);border:1px solid var(--line)}.tile img{width:30px;height:30px}' +
  '.link{display:flex;gap:5px}.link i{width:6px;height:6px;border-radius:50%;background:var(--line)}.ok .link i{background:var(--green)}' +
  '.badge{width:56px;height:56px;border-radius:50%;display:grid;place-items:center}.ok .badge{background:var(--green);color:var(--on-green)}.no .badge{background:var(--warn-bg);color:var(--warn)}' +
  'h1{font-size:24px;line-height:1.25;letter-spacing:-.01em;margin:0 0 10px}p{margin:0 auto;max-width:30ch;color:var(--body)}' +
  '.btn{display:inline-flex;align-items:center;justify-content:center;min-height:44px;padding:0 20px;margin-top:28px;border-radius:12px;background:var(--green);color:var(--on-green);font-weight:700;text-decoration:none}' +
  '.btn:focus-visible{outline:3px solid var(--green-text);outline-offset:3px}.hint{margin-top:14px;font-size:13px;color:var(--faint)}' +
  '.btn.ghost{background:transparent;color:var(--ink);border:1px solid var(--line);margin-left:8px}.plain{margin-top:14px;font-size:14px}' +
  'footer{padding:20px;text-align:center;font-size:13px;color:var(--faint)}' +
  '@media (prefers-reduced-motion:no-preference){.ok .link i{animation:p 1.4s ease-in-out infinite}.ok .link i:nth-child(2){animation-delay:.15s}.ok .link i:nth-child(3){animation-delay:.3s}@keyframes p{0%,100%{opacity:.35}50%{opacity:1}}}';
const TICK = '<svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7.5"/></svg>';
const BANG = '<svg width="28" height="28" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" aria-hidden="true"><path d="M12 7v6"/><path d="M12 17h.01"/></svg>';
const DRIVE = '<svg width="30" height="30" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" aria-hidden="true" style="color:var(--body)"><path d="M3 7.5A2.5 2.5 0 0 1 5.5 5h4l2 2h7A2.5 2.5 0 0 1 21 9.5v8a2.5 2.5 0 0 1-2.5 2.5h-13A2.5 2.5 0 0 1 3 17.5z"/></svg>';
const escA = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
// The part of a result page that says where to go next (connect-when-needed.md CW3, CW4, CW8). opts: {next, tab, note, plain, kind}
//   ok + tab:   the page tells the tab that opened it (shared/connect-done.js, BroadcastChannel "greenroom-connect") and closes itself; the button is the fallback
//   ok + next:  goes back there by itself after a second (meta refresh: no script), and has the button
//   not ok:     "Back to <where you were>" when a next is known (else the account page); `plain` says what still works; `note` is the admin note to copy
function tail(ok, opts) {
  if (Rooms.isOn()) return Rooms.tail(ok, opts);
  const o = opts || {}, next = CR.cleanNext(o.next), label = CR.backLabel(next);
  const back = next ? `<a class="btn${ok ? '' : ' ghost'}" href="${escA(next)}">${escA(label)}</a>` : '';
  let head = '', body = '';
  if (ok) {
    if (o.tab) body = `<a class="btn" href="${escA(next || '/app/')}" id="back">${escA(next ? label : 'Go to your sessions')}</a><p class="hint" id="doneHint">You can close this tab. Greenroom is carrying on where you were.</p><script src="/shared/connect-done.js"></script>`;
    else if (next) { head = `<meta http-equiv="refresh" content="1;url=${escA(next)}">`; body = back + `<p class="hint">Taking you back…</p>`; }
    else body = o.kind === 'youtube' ? '<a class="btn" href="/app/">Go to your sessions</a><p class="hint">You can close this tab.</p>' : '<a class="btn" href="/app/">Go to your sessions</a><p class="hint">Or close this tab: the Mac app has already picked it up.</p>';
  } else {
    if (o.plain) body += `<p class="plain">${escA(o.plain)}</p>`;
    body += next ? back : '<a class="btn" href="/app/account/">Try again from your account</a>';
    if (o.note) body += `<button class="btn ghost" type="button" data-copy="${escA(o.note)}">Copy a note for your IT admin</button><script src="/shared/connect-done.js"></script>`;
  }
  return { head, body, attrs: ok && o.tab ? ` data-done="${escA(o.kind || 'workdrive')}"` : '' };
}
// The card of a result or question page; `card` alone is what the question page swaps in once Connect or Cancel was pressed.
const cardOf = (icon) => (title, message, ok, t) => Rooms.isOn() ? Rooms.card(icon, title, message, ok, t) : '<div class="pair"><div class="tile"><img src="/mark.svg" alt=""></div><div class="link"><i></i><i></i><i></i></div>' +
  `<div class="badge">${ok ? TICK : BANG}</div><div class="link"><i></i><i></i><i></i></div><div class="tile">${icon}</div></div>` +
  `<h1>${title}</h1><p>${message}</p>` + t.body;
const shellOf = (icon, footer) => (title, message, ok, t, status) => Rooms.isOn() ? Rooms.shell(icon, title, message, ok, t, status) : ({
  status,
  html: `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${t.head}<title>${title} · Greenroom</title>` +
    '<link rel="icon" href="/favicon.svg"><style>' + (Light.isOn() ? Light.text(PAGE_CSS) : PAGE_CSS) + '</style></head>' +
    `<body${t.attrs}><header><a href="/app/" aria-label="Greenroom home"><img class="logo-l" src="/logo.svg" alt="Greenroom"><img class="logo-d" src="/logo-dark.svg" alt=""></a></header>` +
    `<main><section class="card ${ok ? 'ok' : 'no'}" role="${ok ? 'status' : 'alert'}">` + cardOf(icon)(title, message, ok, t) +
    `</section></main><footer>${footer}</footer></body></html>`,
});
const shell = shellOf(DRIVE, 'Greenroom keeps your sessions in your own WorkDrive.');
const page = (title, message, ok, opts) => shell(title, message, ok, tail(ok, opts), ok ? 200 : 400);
const askPage = (q, value) => shell(q.title, q.message, false, { head: '', attrs: '', body: CC.buttons('/api/workdrive/confirm', value) }, 200);
// The answer to Connect or Cancel: the card the question page puts in its place.
const settled = (title, message, ok, opts) => { const t = tail(ok, opts); return out(200, { ok, card: cardOf(DRIVE)(title, message, ok, t), kind: (opts && opts.kind) || '', next: (opts && opts.next) || '', tab: !!(opts && opts.tab) }); };
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);

function makeWorkDrive({ auth, libFor, onConnected = null, fetch = globalThis.fetch, env = process.env, clock = Date.now, cache: used = makeMemoryCache({ clock }) } = {}) {
  const confirm = CC.makeConfirm({ provider: 'workdrive', keyOf: () => R.deriveKey(env, 'connect-confirm-aes'), cache: used, clock });
  const cache = new Map();     // userId -> {accessToken, dc, until}
  const inflight = new Map();  // userId -> Promise

  let warned = false;
  const cfg = (req) => {
    const c = R.readConfig(env, { production: isProduction(req) });
    if (c.configured && !warned && !String(env.WORKDRIVE_TOKEN_KEY || '').trim()) { warned = true; console.error('workdrive: WORKDRIVE_TOKEN_KEY is not set, using a key derived from the client secret (Development only; Production refuses)'); }
    return c;
  };
  const mailFromOf = () => String((env && env.MAIL_FROM) || '').trim();   // the fixed sender, told to the page so it can say where invites come from
  const form = (o) => new URLSearchParams(o).toString();
  async function zoho(url, fields) {
    let res;
    try { res = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: form(fields) }); } catch (_) { throw new WdError(502, 'upstream', 'Zoho did not answer. Try again.'); }
    let json = {};
    try { json = await res.json(); } catch (_) { /* a non-JSON answer reads as an error below */ }
    return { status: res.status, json: json && typeof json === 'object' ? json : {} };
  }
  const linkOf = async (lib, userId) => (await lib.select('WorkDriveLink', { user_id: String(userId) }))[0] || null;

  async function refresh(userId, req) {
    const c = cfg(req);
    if (!c.configured) throw new WdError(503, 'not_configured', NOT_SET_UP);
    const lib = libFor(req);
    const link = await linkOf(lib, userId);
    if (!link) throw new WdError(409, 'not_connected', 'WorkDrive is not connected. Connect it in Settings, Account.');
    const refreshToken = R.decryptToken(link.refresh_token, env);
    const hosts = R.hostsFor(link.dc);
    // AS1: a saved connection is deleted only when Zoho says the grant itself is gone. A row that cannot be opened is our key or server
    // problem: it stays, and works again the day that is fixed (or connecting again replaces it).
    if (!refreshToken || !hosts) throw new WdError(503, 'unavailable', 'Greenroom could not use the saved WorkDrive connection just now. Try again later, or connect WorkDrive again.');
    const { json } = await zoho(hosts.accounts + '/oauth/v2/token', { grant_type: 'refresh_token', client_id: c.clientId, client_secret: c.clientSecret, refresh_token: refreshToken });
    if (json.error || !json.access_token) {
      const e = String(json.error || '');
      const gone = e === 'invalid_grant' || e === 'invalid_code';
      // A wrong client or an admin block is not the grant: ask to reconnect, keep the row.
      if (gone || e === 'invalid_client' || R.looksLikeAdminBlock(`${e} ${json.error_description || ''}`)) {
        if (gone) await lib.remove('WorkDriveLink', link.id);
        throw new WdError(409, 'reconnect', 'WorkDrive needs to be connected again.');
      }
      throw new WdError(502, 'upstream', 'Zoho did not answer. Try again.');
    }
    const expiresIn = Number(json.expires_in_sec || json.expires_in) || 3600;
    const until = clock() + (expiresIn > 1000000 ? expiresIn : expiresIn * 1000);
    const hit = { accessToken: String(json.access_token), dc: link.dc, until, scopes: link.scopes || '' };
    cache.set(String(userId), hit);
    return hit;
  }
  // The user's access token: cached until two minutes before it runs out; one refresh at a time per user.
  async function access(userId, req) {
    const key = String(userId);
    const hit = cache.get(key);
    if (hit && hit.until - REFRESH_LEAD_MS > clock()) return hit;
    if (!inflight.has(key)) inflight.set(key, refresh(key, req).finally(() => inflight.delete(key)));
    return inflight.get(key);
  }
  async function tokenFor(userId, req) {
    const t = await access(userId, req);
    const h = R.hostsFor(t.dc);
    return { accessToken: t.accessToken, dc: t.dc, api: h.api, upload: h.upload, download: h.download, scopes: t.scopes };
  }
  const wdOut = (e) => (e instanceof WdError ? err(e.status, e.message, e.code) : null);

  // Who this WorkDrive account is (users/me): {zoho, zuid}, empty when Zoho does not say.
  async function zohoUser(dc, accessToken) {
    const hosts = R.hostsFor(dc);
    if (!hosts || !accessToken) return { zoho: '', zuid: '' };
    try {
      const res = await fetch(hosts.api + '/workdrive/api/v1/users/me', { method: 'GET', headers: { Authorization: 'Zoho-oauthtoken ' + accessToken, Accept: 'application/vnd.api+json' } });
      const json = res.ok ? await res.json() : {};
      const d = json && json.data && !Array.isArray(json.data) ? json.data : Array.isArray(json && json.data) ? json.data[0] : null;
      return { zoho: d && d.attributes ? String(d.attributes.email_id || d.attributes.email || '').trim().toLowerCase() : '', zuid: d && d.id ? String(d.id) : '' };
    } catch (_) { return { zoho: '', zuid: '' }; }   // tried again later
  }
  // The identity kept on the link. Best effort: a failure leaves the fields empty and is tried again later. `known` = an answer already had.
  const askedAt = new Map();   // userId -> ms of the last try (lazy fills wait five minutes between tries)
  async function identify(lib, link, userId, accessToken, greenroomEmail, known = null) {
    const patch = {};
    const email = String(greenroomEmail || '').trim().toLowerCase();
    if (email && link.email !== email) patch.email = email;
    const id = known || await zohoUser(link.dc, accessToken);
    if (id.zoho && link.zoho_email !== id.zoho) patch.zoho_email = id.zoho;
    if (id.zuid && String(link.zuid || '') !== id.zuid) patch.zuid = id.zuid;
    if (Object.keys(patch).length) { try { await lib.update('WorkDriveLink', link.id, patch); } catch (e) { console.error('workdrive identity not saved', e && e.message ? e.message : String(e)); return null; } }
    return { ...link, ...patch };
  }
  // The approved grant becomes the person's connection. d = {u, rt, dc, scopes, email, zoho, zuid}
  async function storeLink(d, req) {
    const userId = String(d.u), now = clock(), lib = libFor(req);
    const have = await linkOf(lib, userId);
    const row = { user_id: userId, dc: d.dc, refresh_token: R.encryptToken(d.rt, env), scopes: d.scopes, updated: now };
    if (have) await lib.update('WorkDriveLink', have.id, row); else await lib.insert('WorkDriveLink', { ...row, created: now });
    const link = await linkOf(lib, userId);
    const got = link ? await identify(lib, link, userId, '', d.email, { zoho: d.zoho, zuid: d.zuid }) : null;
    await connectedNow(lib, userId, (got && got.email) || d.email, req);
    cache.delete(userId);
  }
  const connectedWords = (mail) => Rooms.isOn() ? Rooms.WORKDRIVE_DONE : (mail ? 'Greenroom can now save and share your sessions through your WorkDrive, and send invites from your own Zoho Mail.' : 'Greenroom can now save and share your sessions through your WorkDrive.');
  async function connectedNow(lib, userId, email, req) {
    if (!onConnected) return;
    try { await onConnected({ lib, userId: String(userId), email, req }); } catch (e) { console.error('grants after connect failed', e && e.message ? e.message : String(e)); }
  }
  // A link made before identities were kept: fill them the first time its owner is seen again.
  async function fillLater(lib, me, link, req) {
    if (!link || (link.email && link.zoho_email) || clock() - (askedAt.get(String(me.userId)) || 0) < 5 * 60 * 1000) return;
    askedAt.set(String(me.userId), clock());
    try {
      const t = await access(me.userId, req);
      const got = await identify(lib, link, me.userId, t.accessToken, me.email);
      if (got && got.email && got.zoho_email) await connectedNow(lib, me.userId, got.email, req);
    } catch (_) { /* not now */ }
  }

  const ctxQuery = (ctx) => (ctx && ctx.next ? '&next=' + encodeURIComponent(ctx.next) : '') + (ctx && ctx.tab ? '&tab=1' : '');
  // The admin-blocked page (CW8): not a dead end. Says what still works, goes back to where the person was, and copies a note for their IT admin.
  const blockedPage = (ctx) => page('Your Zoho admin has not allowed Greenroom', "Your Zoho admin hasn't allowed Greenroom yet. Ask them to allow it, then try again.", false, {
    ...ctx, plain: "What still works: sharing a session to view, with invites sent from Greenroom's address. Saving to your WorkDrive and editing need your admin's okay.",
    note: CR.adminNote({ clientId: cfg().clientId, scopes: R.SCOPES.split(','), what: 'workdrive' }),
  });

  async function callback({ query, headers, req }) {
    const c = cfg(req);
    if (!c.configured) return page('WorkDrive is not set up', NOT_SET_UP, false, { retry: false });
    const q = query || {};
    const st = R.stateId(R.verifyTicket(q.state, env, clock()));
    const userId = st.userId, ctx = { next: st.next, tab: st.tab };
    if (!userId) return page('That link ran out', 'Go back to Greenroom and press Connect WorkDrive again.', false);
    // Mail is asked together with WorkDrive; when Zoho refuses because of the Mail scopes, go round again with WorkDrive only (and remember it).
    const retry = () => ({ status: 302, redirect: '/api/workdrive/connect?t=' + R.signTicket(CR.withCtx(userId, { who: st.who }), env, clock()) + '&nomail=1' + ctxQuery(ctx) });
    if (q.error) {
      if (R.shouldRetryWithoutMail(st, q.error, q.error_description)) return retry();
      const text = `${q.error} ${q.error_description || ''}`;
      if (R.looksLikeAdminBlock(text)) return blockedPage(ctx);
      if (q.error === 'access_denied') return page('Not connected', 'You chose not to connect WorkDrive. Go back to Greenroom and try again when you are ready.', false, ctx);
      return page('Not connected', 'Zoho could not finish connecting. Go back to Greenroom and try again.', false, ctx);
    }
    if (typeof q.code !== 'string' || !q.code || q.code.length > 400) return page('Not connected', 'Zoho sent no sign-in code. Go back to Greenroom and try again.', false, ctx);
    const dc = R.resolveDc({ accountsServer: q['accounts-server'], location: q.location }) || 'us';
    const accountsHost = q['accounts-server'] && R.dcFromHost(q['accounts-server']) ? R.hostsFor(R.dcFromHost(q['accounts-server'])).accounts : q['accounts-server'] ? null : R.ENTRY_ACCOUNTS;
    if (!accountsHost) return page('Not connected', 'Zoho answered from an address Greenroom does not know. Try again.', false, ctx);
    const origin = R.originOf(headers, env);
    let r;
    try { r = await zoho(accountsHost + '/oauth/v2/token', { grant_type: 'authorization_code', client_id: c.clientId, client_secret: c.clientSecret, redirect_uri: R.redirectUri(origin), code: q.code }); } catch (_) { return page('Not connected', 'Zoho did not answer. Go back to Greenroom and try again.', false, ctx); }
    if (r.json.error || !r.json.refresh_token) {
      if (R.shouldRetryWithoutMail(st, r.json.error, r.json.error_description)) return retry();
      if (R.looksLikeAdminBlock(`${r.json.error} ${r.json.error_description || ''}`)) return blockedPage(ctx);
      return page('Not connected', 'Zoho refused the sign-in. Go back to Greenroom and try again.', false, ctx);
    }
    const dcFinal = R.resolveDc({ apiDomain: r.json.api_domain, accountsServer: q['accounts-server'], location: q.location }) || dc;
    // AS2: is the person who approved the one who asked? Their browser sign-in says so, or the Zoho email that approved is the account's own.
    let mine = null;
    try { const u = await auth.userFor(req); if (u && String(u.userId) === String(userId)) mine = u; } catch (_) { /* not known: ask */ }
    const who = st.who || {};
    const d = { u: String(userId), rt: String(r.json.refresh_token), dc: dcFinal, scopes: R.scopesFor(st.mail, st.blocked), mail: !!st.mail, next: ctx.next || '', tab: !!ctx.tab };
    try {
      let email = String(who.email || (mine && mine.email) || ''), name = String(who.name || (mine && mine.name) || '');
      if (!email) { const dev = (await libFor(req).select('DeviceLink', { user_id: String(userId) }))[0]; if (dev) { email = dev.email || ''; name = name || dev.user_name || ''; } }
      Object.assign(d, await zohoUser(dcFinal, r.json.access_token), { email: email.trim().toLowerCase() });
      if (!mine && !(d.zoho && d.zoho === d.email)) return askPage(CC.question('WorkDrive', { name, email: d.email }), confirm.seal(userId, d));
      await storeLink(d, req);
    } catch (e) { console.error('workdrive store error', e && e.message ? e.message : String(e)); return page('Not connected', 'Greenroom could not save the connection. Try again.', false, ctx); }
    return page('WorkDrive is connected', connectedWords(st.mail), true, { ...ctx, kind: 'workdrive' });
  }

  // Connect or Cancel on the question page. The sealed value is the whole authority: nobody need be signed in in this browser.
  async function confirmRoute({ body, req }) {
    const value = body && body.value;
    const d = confirm.open(value);
    if (!d || !(await confirm.take(value))) return err(410, 'That link ran out. Go back to Greenroom and press Connect WorkDrive again.', 'expired');
    const ctx = { next: CR.cleanNext(d.next), tab: !!d.tab };
    if (body.cancel === true) {
      const hosts = R.hostsFor(d.dc);
      try { await fetch(hosts.accounts + '/oauth/v2/token/revoke?token=' + encodeURIComponent(d.rt), { method: 'POST' }); } catch (_) { /* best effort */ }
      return settled('Not connected', 'Nothing was connected. You can close this tab.', false, ctx);
    }
    try { await storeLink(d, req); } catch (e) {
      console.error('workdrive store error', e && e.message ? e.message : String(e));
      await confirm.release(value);
      return err(503, 'Greenroom could not save the connection. Try again.', 'unavailable');
    }
    return settled('WorkDrive is connected', connectedWords(d.mail), true, { ...ctx, kind: 'workdrive' });
  }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, query = {}, body = {} }) {
    const m = /^\/api\/workdrive\/([a-z]+)\/?$/.exec(path || '');
    if (!m) return null;
    const route = m[1];
    const c = cfg(req);
    try {
      if (route === 'callback') return method === 'GET' ? await callback({ query, headers, req }) : err(405, 'method not allowed');
      if (route === 'confirm') {
        if (method !== 'POST') return err(405, 'method not allowed');
        if (!fromOurPage(headers)) return err(403, 'forbidden');
        if (!c.configured) return err(503, NOT_SET_UP, 'not_configured');
        return await confirmRoute({ body, req });
      }
      if (route === 'connect' && method === 'GET') {
        if (!c.configured) return page('WorkDrive is not set up', NOT_SET_UP, false, { retry: false });
        const ticket = query.t ? CR.splitState(R.verifyTicket(query.t, env, clock()) || '') : null;
        let userId = ticket ? ticket.id : null;
        if (query.t && !userId) return page('That link ran out', 'Go back to Greenroom and press Connect WorkDrive again.', false);
        const ctx = ticket && (ticket.next || ticket.tab) ? { next: ticket.next, tab: ticket.tab } : CR.ctxFromRequest(query, null);
        let who = ticket && ticket.who;
        if (!userId) {
          const me = await auth.userFor(req);
          if (!me) { const q = new URLSearchParams(); if (query.mail === '1') q.set('mail', '1'); if (ctx.next) q.set('next', ctx.next); if (ctx.tab) q.set('tab', '1'); return { status: 302, redirect: '/app/signin/?next=' + encodeURIComponent('/api/workdrive/connect' + (q.toString() ? '?' + q.toString() : '')) }; }
          userId = me.userId;
          who = { name: me.name, email: me.email };
        }
        // WorkDrive is asked alone; Mail only when the person pressed "Allow Zoho Mail" (mail=1). Someone who already holds Mail keeps being asked
        // for it, and someone remembered as refused is not asked again. The retry (nomail=1) asks WorkDrive only and saves "mail not allowed".
        let mark = '';
        if (query.nomail === '1') mark = R.NOMAIL_MARK;
        else { try { mark = R.connectMark(await linkOf(libFor(req), userId), query.mail === '1'); } catch (_) { mark = query.mail === '1' ? R.MAIL_MARK : ''; } }
        const origin = R.originOf(headers, env);
        const state = R.signTicket(CR.withCtx(String(userId) + mark, { ...ctx, who }), env, clock());
        return { status: 302, redirect: R.authUrl({ clientId: c.clientId, origin, state, extra: mark === R.MAIL_MARK ? R.MAIL_SCOPES : '' }) };
      }
      const me = await auth.userFor(req);
      if (!me) return err(401, 'Sign in first.');
      if (route === 'status' && method === 'GET') {
        const lib = libFor(req);
        const link = await linkOf(lib, me.userId);
        if (link) await fillLater(lib, me, link, req);
        return out(200, { configured: c.configured, connected: !!link, ...(link ? { dc: link.dc, since: Number(link.created) || 0, mail: R.hasMailScopes(link.scopes), mailState: R.mailStateOf(link.scopes), ...(R.mailStateOf(link.scopes) === 'blocked' ? { adminNote: CR.adminNote({ clientId: c.clientId, scopes: R.MAIL_SCOPES.split(','), what: 'mail' }) } : {}) } : {}), ...(mailFromOf() ? { mailFrom: mailFromOf() } : {}), ...(link && link.scopes !== undefined && !require('./grant-rules').hasSharingScopes(link.scopes) ? { needsReconnect: true } : {}) });
      }
      if (route === 'connect' && method === 'POST') {
        if (!me.deviceId && !fromOurPage(headers)) return err(403, 'forbidden');
        if (!c.configured) return err(503, NOT_SET_UP, 'not_configured');
        const origin = R.originOf(headers, env);
        if (!origin) return err(400, 'bad request');
        return out(200, { url: origin + '/api/workdrive/connect?t=' + R.signTicket(CR.withCtx(me.userId, { ...CR.ctxFromRequest(query, body), who: { name: me.name, email: me.email } }), env, clock()) + (query.mail === '1' || (body && body.mail === true) ? '&mail=1' : '') });
      }
      if (route === 'token' && method === 'GET') {
        if (!me.deviceId) return err(403, 'forbidden');   // a Mac's device token only (W167): a web cookie never reads a WorkDrive token
        const t = await access(me.userId, req);
        return out(200, { accessToken: t.accessToken, expiresIn: Math.max(0, Math.floor((t.until - clock()) / 1000)), dc: t.dc });
      }
      if (route === 'disconnect' && method === 'POST') {
        if (!me.deviceId && !fromOurPage(headers)) return err(403, 'forbidden');
        if (isProduction(req) && !c.configured) return err(503, NOT_SET_UP, 'not_configured');
        const lib = libFor(req);
        const link = await linkOf(lib, me.userId);
        if (link) {
          const token = R.decryptToken(link.refresh_token, env), hosts = R.hostsFor(link.dc);
          if (token && hosts) { try { await fetch(hosts.accounts + '/oauth/v2/token/revoke?token=' + encodeURIComponent(token), { method: 'POST' }); } catch (_) { /* best effort */ } }
          await lib.remove('WorkDriveLink', link.id);
        }
        cache.delete(String(me.userId));
        return out(200, { ok: true });
      }
      return err(route === 'status' || route === 'connect' || route === 'token' || route === 'disconnect' ? 405 : 404, route === 'status' || route === 'connect' || route === 'token' || route === 'disconnect' ? 'method not allowed' : 'not found');
    } catch (e) {
      const w = wdOut(e);
      if (w) return w;
      console.error('workdrive error', e && e.message ? e.message : String(e));
      return err(503, 'That did not work. Try again.');
    }
  }
  return { handle, tokenFor, WdError };
}

module.exports = { makeWorkDrive, WdError, NOT_SET_UP, esc, PAGE_CSS, TICK, BANG, tail, cardOf, shellOf };
