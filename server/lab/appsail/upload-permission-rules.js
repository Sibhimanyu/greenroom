'use strict';
// Pure rules for the second WorkDrive consent (lab-crew.md CR40): create files only, apart from the main connection, which this never touches.
const crypto = require('node:crypto');

const SCOPES = 'WorkDrive.files.CREATE,ZohoFiles.files.CREATE';
// Only what sending bytes may need: the first trial (2027-01-01) showed that WorkDrive.files.CREATE also copies, replaces and makes links.
const SCOPES_BYTES = 'ZohoFiles.files.CREATE';
const scopesFor = (kind) => (kind === 'bytes' ? SCOPES_BYTES : SCOPES);
const COOKIE = 'lab_upload';
const BASE = '/api/labs/upload-permission';
const STATE_MS = 10 * 60 * 1000;    // Zoho's page must be answered within this
const GRANT_MS = 30 * 60 * 1000;    // an approved permission that no run has used is forgotten

// Only the LAB_ORIGIN setting: the address Zoho answers to is registered there, never taken from a request.
function originOf(env) {
  const o = String((env && env.LAB_ORIGIN) || '').trim().replace(/\/+$/, '');
  return /^https?:\/\/[A-Za-z0-9.\-]+(:\d{1,5})?$/.test(o) ? o : '';
}
const redirectUri = (origin) => origin + BASE + '/callback';
function authUrl({ accounts, clientId, origin, state, kind }) {
  const q = new URLSearchParams({ scope: scopesFor(kind), client_id: clientId, response_type: 'code', redirect_uri: redirectUri(origin), access_type: 'offline', prompt: 'consent', state });
  return accounts + '/oauth/v2/auth?' + q.toString();
}
const hashOf = (v) => crypto.createHash('sha256').update(String(v)).digest('hex');
// Lax: the browser sends it when Zoho leads back here, and on no other site's requests.
const cookie = (value, secure, maxAge = STATE_MS / 1000) => `${COOKIE}=${value}; Path=${BASE}; HttpOnly; SameSite=Lax; Max-Age=${maxAge}${secure ? '; Secure' : ''}`;
const codeCookie = (value, secure, maxAge = 120) => `${COOKIE}_code=${value}; Path=${BASE}; HttpOnly; SameSite=Lax; Max-Age=${maxAge}${secure ? '; Secure' : ''}`;
// Zoho's code on its way from the callback to finish, sealed.
function codeOf(headers) {
  const m = new RegExp('(?:^|;\\s*)' + COOKIE + '_code=([A-Za-z0-9_.-]{20,2000})(?:;|$)').exec(String((headers && headers.cookie) || ''));
  return m ? m[1] : '';
}
function cookieOf(headers) {
  const m = new RegExp('(?:^|;\\s*)' + COOKIE + '=([A-Za-z0-9_-]{20,100})(?:;|$)').exec(String((headers && headers.cookie) || ''));
  return m ? m[1] : '';
}
// The scope names Zoho says a token holds; anything else in that field is dropped.
const scopesIn = (text) => String(text || '').split(/[\s,]+/).filter((s) => /^(WorkDrive|ZohoFiles|ZohoCliq|ZohoMail)(\.[A-Za-z]+){1,4}$/.test(s)).slice(0, 12);

module.exports = { SCOPES, SCOPES_BYTES, COOKIE, BASE, STATE_MS, GRANT_MS, originOf, redirectUri, authUrl, hashOf, cookie, cookieOf, codeCookie, codeOf, scopesIn };
