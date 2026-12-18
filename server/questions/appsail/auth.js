'use strict';
// Who is signed in (docs/specs/accounts.md A1, A2). The ONLY source is the request itself: the Catalyst session cookie that the
// gateway and zcatalyst-sdk-node read from it. Nothing the page sends (an id, an email, a name) is ever believed.
//   userFor(req)  -> {userId, email, name} | null     (never throws; null = signed out, a Catalyst admin/collaborator, or any failure)
//   handle({method, path, req})  -> {status, body} | null   GET /api/account/me -> {signedIn, userId?, email?, name?}
// The lookup is injectable so tests need no Catalyst: makeAuth({ lookup: async (req) => ({ user_id, email_id, first_name, last_name }) }).

// The Catalyst user (user scope): catalyst.initialize(req) reads the session from the request; getCurrentUser() is null for a project
// collaborator (not an app user). The SDK is required here, not at the top, so tests and tools can load this file without it.
async function catalystLookup(req) {
  const catalyst = require('zcatalyst-sdk-node');
  const app = catalyst.initialize(req);
  return app.userManagement().getCurrentUser();
}

const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, '').trim().slice(0, max) : '');

// Catalyst's user record (snake_case from the API, sometimes camelCase from the SDK) -> ours, or null when it has no id.
function normalizeUser(u) {
  if (!u || typeof u !== 'object') return null;
  const id = u.user_id !== undefined ? u.user_id : u.userId !== undefined ? u.userId : u.zuid;
  if (id === undefined || id === null || String(id) === '') return null;
  const email = clean(u.email_id || u.emailId || u.email, 254);
  const first = clean(u.first_name || u.firstName, 80), last = clean(u.last_name || u.lastName, 80);
  const name = [first, last].filter(Boolean).join(' ') || email.split('@')[0] || '';
  return { userId: String(id), email, name };
}

function makeAuth({ lookup = catalystLookup } = {}) {
  const seen = new WeakMap();   // one lookup per request, even when a route asks twice
  function userFor(req) {
    if (!req || typeof req !== 'object') return Promise.resolve(null);
    if (!seen.has(req)) seen.set(req, Promise.resolve().then(() => lookup(req)).then(normalizeUser, () => null));
    return seen.get(req);
  }
  async function handle({ method, path, req }) {
    if (path !== '/api/account/me') return null;
    if (method !== 'GET' && method !== 'HEAD') return { status: 405, body: { error: 'method not allowed' } };
    const u = await userFor(req);
    return { status: 200, body: u ? { signedIn: true, userId: u.userId, email: u.email, name: u.name } : { signedIn: false } };
  }
  return { userFor, handle };
}

module.exports = { makeAuth, normalizeUser, catalystLookup };
