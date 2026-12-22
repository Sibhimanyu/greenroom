'use strict';
// Pure rules for the WorkDrive carrier (docs/specs/workdrive-sharing.md): data centres, the encrypted refresh token, the signed
// connect ticket and state, the Zoho sign-in address, the config and the public origin. Node built-ins only; no network.
const S = require('./sealing');

// Copied from App/Share/ZohoRules.swift (ZohoRegion). suffix = the domain tail Zoho uses for that centre's accounts host.
const DCS = {
  us: { accounts: 'https://accounts.zoho.com', api: 'https://www.zohoapis.com', upload: 'https://upload.zoho.com', download: 'https://download.zoho.com', suffixes: ['zoho.com', 'zohoapis.com'] },
  eu: { accounts: 'https://accounts.zoho.eu', api: 'https://www.zohoapis.eu', upload: 'https://upload.zoho.eu', download: 'https://download.zoho.eu', suffixes: ['zoho.eu', 'zohoapis.eu'] },
  in: { accounts: 'https://accounts.zoho.in', api: 'https://www.zohoapis.in', upload: 'https://upload.zoho.in', download: 'https://download.zoho.in', suffixes: ['zoho.in', 'zohoapis.in'] },
  au: { accounts: 'https://accounts.zoho.com.au', api: 'https://www.zohoapis.com.au', upload: 'https://upload.zoho.com.au', download: 'https://download.zoho.com.au', suffixes: ['zoho.com.au', 'zohoapis.com.au'] },
  jp: { accounts: 'https://accounts.zoho.jp', api: 'https://www.zohoapis.jp', upload: 'https://upload.zoho.jp', download: 'https://download.zoho.jp', suffixes: ['zoho.jp', 'zohoapis.jp'] },
  ca: { accounts: 'https://accounts.zohocloud.ca', api: 'https://www.zohoapis.ca', upload: 'https://upload.zohocloud.ca', download: 'https://download.zohocloud.ca', suffixes: ['zohocloud.ca', 'zohoapis.ca'] },
  cn: { accounts: 'https://accounts.zoho.com.cn', api: 'https://www.zohoapis.com.cn', upload: 'https://upload.zoho.com.cn', download: 'https://download.zoho.com.cn', suffixes: ['zoho.com.cn', 'zohoapis.com.cn'] },
  sa: { accounts: 'https://accounts.zoho.sa', api: 'https://www.zohoapis.sa', upload: 'https://files.zoho.sa', download: 'https://files.zoho.sa', suffixes: ['zoho.sa', 'zohoapis.sa'] },
  ae: { accounts: 'https://accounts.zoho.ae', api: 'https://www.zohoapis.ae', upload: 'https://files.zoho.ae', download: 'https://files.zoho.ae', suffixes: ['zoho.ae', 'zohoapis.ae'] },
};
const ENTRY_ACCOUNTS = 'https://accounts.zoho.com';
// The sharing scopes (grants.js shares a session folder to Can edit people, lists and removes those permissions) joined in 2026-12-19: a link
// made before has no `scopes` containing them, so its owner connects again (grant-rules.js hasSharingScopes).
const SCOPES = 'WorkDrive.users.READ,WorkDrive.team.READ,WorkDrive.files.ALL,WorkDrive.files.sharing.CREATE,WorkDrive.files.sharing.READ,WorkDrive.files.sharing.DELETE,ZohoFiles.files.ALL,ZohoCliq.Users.READ';
// Owner decision 2026-12-20 (crew-invites.md I12): Mail is asked for when it is needed (an invite or share goes out without it: "Allow Zoho Mail",
// connect?mail=1), never up front. WorkDrive connects ask WorkDrive only. When Zoho refuses because of the Mail scopes the connect is retried with WorkDrive only, and the link remembers "mail not allowed"
// (MAIL_BLOCKED, a marker kept in the link's `scopes` text: no new column) so it is not asked again on every connect.
const MAIL_SCOPES = 'ZohoMail.accounts.READ,ZohoMail.messages.CREATE';
const MAIL_BLOCKED = 'Greenroom.mail.blocked';
const haveOf = (scopes) => String(scopes || '').split(/[\s,]+/);
const hasMailScopes = (scopes) => { const have = haveOf(scopes); return MAIL_SCOPES.split(',').every((x) => have.includes(x)); };
const mailBlockedIn = (scopes) => haveOf(scopes).includes(MAIL_BLOCKED);
// What the link says about sending from the person's own Zoho Mail: 'on' | 'blocked' (their org refused it) | 'off' (connected before Mail was part of it).
const mailStateOf = (scopes) => (hasMailScopes(scopes) ? 'on' : mailBlockedIn(scopes) ? 'blocked' : 'off');
// The scopes a link is saved with: WorkDrive's, plus Mail's when asked, plus the blocked marker when Zoho refused Mail.
const scopesFor = (mail, blocked = false) => SCOPES + (mail ? ',' + MAIL_SCOPES : blocked ? ',' + MAIL_BLOCKED : '');
// The sign-in state carries how this attempt asks: '<userId>' = WorkDrive only (the retry), '<userId>~m' = with Mail, '<userId>~x' = WorkDrive only
// because Mail was refused before (the link is saved as "mail not allowed").
const MAIL_MARK = '~m', NOMAIL_MARK = '~x';
const CR = require('./connect-rules');
// The state may also carry where to go back to ('^<ctx>' after the mark, connect-rules.js): {next, tab} come back with the user id.
const stateId = (v) => {
  const sp = CR.splitState(v), s = sp.id, ctx = { ...(sp.next || sp.tab ? { next: sp.next, tab: sp.tab } : {}), ...(sp.who ? { who: sp.who } : {}) };
  if (s.endsWith(MAIL_MARK)) return { userId: s.slice(0, -MAIL_MARK.length), mail: true, blocked: false, ...ctx };
  if (s.endsWith(NOMAIL_MARK)) return { userId: s.slice(0, -NOMAIL_MARK.length), mail: false, blocked: true, ...ctx };
  return { userId: s, mail: false, blocked: false, ...ctx };
};
// How a connect asks (the state mark to sign): Mail when asked (`wantMail`) or already held; WorkDrive only ('') otherwise; 'refused before' keeps the marker.
const connectMark = (link, wantMail = false) => (wantMail ? MAIL_MARK : link && hasMailScopes(link.scopes) ? MAIL_MARK : link && mailBlockedIn(link.scopes) ? NOMAIL_MARK : '');
// True when Zoho's answer (callback error, or the token call's error) is a refusal because of the scopes asked, not the person saying no.
function mailRefused(error, description) {
  const e = String(error || '').toLowerCase();
  if (!e || e === 'access_denied') return false;
  const text = e + ' ' + String(description || '');
  return looksLikeAdminBlock(text) || e === 'invalid_scope' || e === 'unauthorized_scope' || /scope|zohomail/i.test(text);
}
// A refused Mail ask is retried (with WorkDrive only) exactly once: only an attempt that asked for Mail can be retried.
const shouldRetryWithoutMail = (st, error, description) => !!(st && st.mail) && mailRefused(error, description);
const TICKET_TTL_MS = 10 * 60 * 1000;

// The data centre named by an accounts-server / api_domain URL or host, '' when it is none we know. Longest suffix wins (zoho.com.au before zoho.com).
function dcFromHost(value) {
  let host = '';
  try { host = new URL(/^https?:\/\//i.test(String(value)) ? String(value) : 'https://' + value).hostname.toLowerCase(); } catch (_) { return ''; }
  let best = '', bestLen = 0;
  for (const [dc, d] of Object.entries(DCS)) for (const s of d.suffixes) if ((host === s || host.endsWith('.' + s)) && s.length > bestLen) { best = dc; bestLen = s.length; }
  return best;
}
// accounts-server first, then api_domain, then `location`; '' when nothing says.
function resolveDc({ accountsServer, apiDomain, location } = {}) {
  return (accountsServer && dcFromHost(accountsServer)) || (apiDomain && dcFromHost(apiDomain)) || (typeof location === 'string' && DCS[location.toLowerCase()] ? location.toLowerCase() : '') || '';
}
const hostsFor = (dc) => DCS[dc] || null;

// ---- keys: derived, never the raw secret (sealing.js holds the crypto; the salt and labels below are frozen: stored tokens depend on them)
const SALT = 'greenroom-workdrive';
function deriveKey(env, label) {
  return S.keyFrom((env && (env.WORKDRIVE_TOKEN_KEY || env.ZOHO_CLIENT_SECRET)) || '', SALT, label);
}

// 'v1.<iv>.<tag>.<ct>' (base64url). null when there is no key.
const encryptToken = (plain, env, rand) => S.box(deriveKey(env, 'refresh-token-aes')).seal(plain, undefined, rand);
// The plain token, or null (wrong key, tampered, not ours).
const decryptToken = (blob, env) => S.box(deriveKey(env, 'refresh-token-aes')).open(blob);

// ---- the signed ticket (connect link and OAuth state): userId.exp.nonce.hmac
const signTicket = (userId, env, now, rand) => S.signer(deriveKey(env, 'ticket-hmac')).sign(String(userId), now + TICKET_TTL_MS, rand);
// The user id, or null (bad shape, signature, expired).
function verifyTicket(ticket, env, now) {
  const p = typeof ticket === 'string' ? ticket.split('.') : [];
  return p.length === 4 ? S.signer(deriveKey(env, 'ticket-hmac')).verify(ticket, now) : null;
}

// ---- config and addresses
// Production needs its own WORKDRIVE_TOKEN_KEY (AS1): no key derived from the client secret there, so without it WorkDrive is not set up.
// Development keeps that fallback (workdrive.js warns once).
function readConfig(env, { production = false } = {}) {
  const clientId = String((env && env.ZOHO_CLIENT_ID) || '').trim(), clientSecret = String((env && env.ZOHO_CLIENT_SECRET) || '').trim();
  const keyed = !production || !!String((env && env.WORKDRIVE_TOKEN_KEY) || '').trim();
  return { configured: !!(clientId && clientSecret) && keyed, clientId, clientSecret };
}
function originOf(headers, env) {
  const fixed = String((env && env.PUBLIC_ORIGIN) || '').trim().replace(/\/+$/, '');
  if (/^https?:\/\/[A-Za-z0-9.\-:]+$/.test(fixed)) return fixed;
  const h = headers || {};
  const host = String(h['x-forwarded-host'] || h.host || '').split(',')[0].trim();
  if (!/^[A-Za-z0-9.\-]+(:[0-9]{1,5})?$/.test(host)) return '';
  const local = /^(localhost|127\.0\.0\.1)(:|$)/.test(host);
  const proto = String(h['x-forwarded-proto'] || '').split(',')[0].trim();
  return (proto === 'http' || proto === 'https' ? (local ? proto : 'https') : local ? 'http' : 'https') + '://' + host;
}
const redirectUri = (origin) => origin + '/api/workdrive/callback';
function authUrl({ clientId, origin, state, extra = '' }) {
  if (extra && extra !== MAIL_SCOPES) throw new Error('unknown extra scopes');
  const q = new URLSearchParams({ scope: extra ? SCOPES + ',' + extra : SCOPES, client_id: clientId, response_type: 'code', redirect_uri: redirectUri(origin), access_type: 'offline', prompt: 'consent', state });
  return ENTRY_ACCOUNTS + '/oauth/v2/auth?' + q.toString();
}
const looksLikeAdminBlock = (t) => /restricted|administrator|admin has|not allowed by|blocked by/i.test(String(t || ''));

module.exports = { deriveKey, DCS, ENTRY_ACCOUNTS, SCOPES, MAIL_SCOPES, MAIL_BLOCKED, hasMailScopes, mailBlockedIn, mailStateOf, scopesFor, stateId, connectMark, mailRefused, shouldRetryWithoutMail, MAIL_MARK, NOMAIL_MARK, TICKET_TTL_MS, dcFromHost, resolveDc, hostsFor, encryptToken, decryptToken, signTicket, verifyTicket, readConfig, originOf, redirectUri, authUrl, looksLikeAdminBlock };
