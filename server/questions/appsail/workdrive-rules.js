'use strict';
// Pure rules for the WorkDrive carrier (docs/specs/workdrive-sharing.md): data centres, the encrypted refresh token, the signed
// connect ticket and state, the Zoho sign-in address, the config and the public origin. Node built-ins only; no network.
const crypto = require('node:crypto');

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
const SCOPES = 'WorkDrive.users.READ,WorkDrive.team.READ,WorkDrive.files.ALL,ZohoFiles.files.ALL';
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

// ---- keys: derived, never the raw secret
function deriveKey(env, label) {
  const material = (env && (env.WORKDRIVE_TOKEN_KEY || env.ZOHO_CLIENT_SECRET)) || '';
  if (!material) return null;
  return Buffer.from(crypto.hkdfSync('sha256', Buffer.from(String(material)), Buffer.from('greenroom-workdrive'), Buffer.from(label), 32));
}
const b64 = (b) => Buffer.from(b).toString('base64url');

// 'v1.<iv>.<tag>.<ct>' (base64url). null when there is no key.
function encryptToken(plain, env, rand = crypto.randomBytes) {
  const key = deriveKey(env, 'refresh-token-aes');
  if (!key) return null;
  const iv = rand(12);
  const c = crypto.createCipheriv('aes-256-gcm', key, iv);
  const ct = Buffer.concat([c.update(String(plain), 'utf8'), c.final()]);
  return ['v1', b64(iv), b64(c.getAuthTag()), b64(ct)].join('.');
}
// The plain token, or null (wrong key, tampered, not ours).
function decryptToken(blob, env) {
  const key = deriveKey(env, 'refresh-token-aes');
  const p = typeof blob === 'string' ? blob.split('.') : [];
  if (!key || p.length !== 4 || p[0] !== 'v1') return null;
  try {
    const d = crypto.createDecipheriv('aes-256-gcm', key, Buffer.from(p[1], 'base64url'));
    d.setAuthTag(Buffer.from(p[2], 'base64url'));
    return Buffer.concat([d.update(Buffer.from(p[3], 'base64url')), d.final()]).toString('utf8');
  } catch (_) { return null; }
}

// ---- the signed ticket (connect link and OAuth state): userId.exp.nonce.hmac
const same = (a, b) => { const x = Buffer.from(String(a)); const y = Buffer.from(String(b)); return x.length === y.length && crypto.timingSafeEqual(x, y); };
function signTicket(userId, env, now, rand = crypto.randomBytes) {
  const key = deriveKey(env, 'ticket-hmac');
  if (!key) return null;
  const body = [b64(String(userId)), String(now + TICKET_TTL_MS), rand(9).toString('base64url')].join('.');
  return body + '.' + crypto.createHmac('sha256', key).update(body).digest('base64url');
}
// The user id, or null (bad shape, signature, expired).
function verifyTicket(ticket, env, now) {
  const key = deriveKey(env, 'ticket-hmac');
  const p = typeof ticket === 'string' ? ticket.split('.') : [];
  if (!key || p.length !== 4) return null;
  const body = p.slice(0, 3).join('.');
  if (!same(crypto.createHmac('sha256', key).update(body).digest('base64url'), p[3])) return null;
  const exp = Number(p[1]);
  if (!(exp > now)) return null;
  try { return Buffer.from(p[0], 'base64url').toString('utf8') || null; } catch (_) { return null; }
}

// ---- config and addresses
function readConfig(env) {
  const clientId = String((env && env.ZOHO_CLIENT_ID) || '').trim(), clientSecret = String((env && env.ZOHO_CLIENT_SECRET) || '').trim();
  return { configured: !!(clientId && clientSecret), clientId, clientSecret };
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
function authUrl({ clientId, origin, state }) {
  const q = new URLSearchParams({ scope: SCOPES, client_id: clientId, response_type: 'code', redirect_uri: redirectUri(origin), access_type: 'offline', prompt: 'consent', state });
  return ENTRY_ACCOUNTS + '/oauth/v2/auth?' + q.toString();
}
const looksLikeAdminBlock = (t) => /restricted|administrator|admin has|not allowed by|blocked by/i.test(String(t || ''));

module.exports = { deriveKey, DCS, ENTRY_ACCOUNTS, SCOPES, TICKET_TTL_MS, dcFromHost, resolveDc, hostsFor, encryptToken, decryptToken, signTicket, verifyTicket, readConfig, originOf, redirectUri, authUrl, looksLikeAdminBlock };
