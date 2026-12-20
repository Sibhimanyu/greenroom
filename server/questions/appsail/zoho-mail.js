'use strict';
// Send an email FROM a person's own Zoho Mail account, with their own WorkDrive-link OAuth token (docs/specs/crew-invites.md I12, I35).
// Opt-in: the token only has the Mail scopes when the person pressed "Allow" (GET /api/workdrive/connect?mail=1). UNVERIFIED against the real
// Zoho Mail API: GET /api/accounts (data[].accountId, primaryEmailAddress, emailAddress[].mailId) and POST /api/accounts/<id>/messages.
//   makeZohoMail({ tokenFor, fetch, clock }) -> { sendAs({ userId, email, req, to, subject, html }) }
//   sendAs answers {status:'sent', from} | {status:'no_scope'} | {status:'failed'}. It never throws and never logs a token or a body.
const R = require('./workdrive-rules');

const DAY_MS = 24 * 60 * 60 * 1000;
const mailHost = (dc) => { const h = R.hostsFor(dc); return h ? h.accounts.replace('https://accounts.', 'https://mail.') : ''; };

// The account to send from: the one whose primary address (or any listed address) is the Greenroom email, else the first.
function pickAccount(list, email) {
  const accounts = (Array.isArray(list) ? list : []).filter((a) => a && a.accountId);
  const want = String(email || '').trim().toLowerCase();
  const addrs = (a) => [a.primaryEmailAddress, a.mailboxAddress, ...(Array.isArray(a.emailAddress) ? a.emailAddress.map((e) => (e && typeof e === 'object' ? e.mailId : e)) : [])]
    .filter((x) => typeof x === 'string').map((x) => x.trim().toLowerCase());
  const hit = want && accounts.find((a) => addrs(a).includes(want));
  const a = hit || accounts[0];
  if (!a) return null;
  const from = (hit && want) || (typeof a.primaryEmailAddress === 'string' && a.primaryEmailAddress) || addrs(a)[0] || '';
  return from ? { accountId: String(a.accountId), fromAddress: from } : null;
}

function makeZohoMail({ tokenFor, fetch = globalThis.fetch, clock = Date.now }) {
  const cache = new Map();   // userId -> {accountId, fromAddress, until}
  async function call(url, token, init) {
    const res = await fetch(url, { ...init, headers: { Authorization: 'Zoho-oauthtoken ' + token, Accept: 'application/json', ...((init && init.headers) || {}) } });
    let json = {};
    try { json = await res.json(); } catch (_) { /* no body */ }
    return { ok: res.status >= 200 && res.status < 300, status: res.status, json: json && typeof json === 'object' ? json : {} };
  }
  async function sendAs({ userId, email, req, to, subject, html }) {
    let t;
    try { t = await tokenFor(userId, req); } catch (_) { return { status: 'no_scope' }; }
    if (!R.hasMailScopes(t.scopes)) return { status: 'no_scope' };
    const base = mailHost(t.dc);
    if (!base) return { status: 'failed' };
    const key = String(userId);
    try {
      let acct = cache.get(key);
      if (!acct || acct.until <= clock()) {
        const r = await call(base + '/api/accounts', t.accessToken, { method: 'GET' });
        if (!r.ok) { console.error('zoho mail accounts failed', r.status); return { status: 'failed' }; }
        const p = pickAccount(r.json.data, email);
        if (!p) { console.error('zoho mail: no account'); return { status: 'failed' }; }
        acct = { ...p, until: clock() + DAY_MS };
        cache.set(key, acct);
      }
      const r = await call(base + '/api/accounts/' + encodeURIComponent(acct.accountId) + '/messages', t.accessToken, {
        method: 'POST', headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ fromAddress: acct.fromAddress, toAddress: to, subject, content: html, mailFormat: 'html' }),
      });
      if (!r.ok) { cache.delete(key); console.error('zoho mail send failed', r.status); return { status: 'failed' }; }
      return { status: 'sent', from: acct.fromAddress };
    } catch (_) { console.error('zoho mail error'); return { status: 'failed' }; }
  }
  return { sendAs };
}

module.exports = { makeZohoMail, pickAccount, mailHost };
