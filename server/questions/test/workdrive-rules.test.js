'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const R = require('../appsail/workdrive-rules');

const ENV = { ZOHO_CLIENT_ID: '1000.X', ZOHO_CLIENT_SECRET: 'sekret' };

test('data centres: hosts copied from the app, resolved from accounts-server, api_domain, location', () => {
  assert.equal(R.hostsFor('in').accounts, 'https://accounts.zoho.in');
  assert.equal(R.hostsFor('in').api, 'https://www.zohoapis.in');
  assert.equal(R.hostsFor('ca').upload, 'https://upload.zohocloud.ca');
  assert.equal(R.hostsFor('sa').download, 'https://files.zoho.sa');
  assert.equal(R.hostsFor('xx'), null);
  assert.equal(R.dcFromHost('https://accounts.zoho.com.au'), 'au', 'the longest suffix wins');
  assert.equal(R.dcFromHost('accounts.zoho.com'), 'us');
  assert.equal(R.dcFromHost('https://accounts.zoho.com.evil.net'), '');
  assert.equal(R.dcFromHost('https://evilzoho.com'), '');
  assert.equal(R.resolveDc({ accountsServer: 'https://accounts.zoho.eu' }), 'eu');
  assert.equal(R.resolveDc({ apiDomain: 'https://www.zohoapis.in' }), 'in');
  assert.equal(R.resolveDc({ location: 'JP' }), 'jp');
  assert.equal(R.resolveDc({}), '');
});

test('refresh tokens: encrypted round trip, tamper, wrong key, no key', () => {
  const blob = R.encryptToken('1000.refresh.token', ENV);
  assert.match(blob, /^v1\.[\w-]+\.[\w-]+\.[\w-]+$/);
  assert.ok(!blob.includes('refresh'));
  assert.equal(R.decryptToken(blob, ENV), '1000.refresh.token');
  assert.notEqual(R.encryptToken('1000.refresh.token', ENV), blob, 'a fresh iv each time');
  const parts = blob.split('.'); parts[3] = parts[3].slice(0, -2) + (parts[3].endsWith('AA') ? 'BB' : 'AA');
  assert.equal(R.decryptToken(parts.join('.'), ENV), null);
  assert.equal(R.decryptToken(blob, { ZOHO_CLIENT_SECRET: 'other' }), null);
  assert.equal(R.decryptToken(blob, { ...ENV, WORKDRIVE_TOKEN_KEY: 'k2' }), null, 'WORKDRIVE_TOKEN_KEY wins over the secret');
  const own = { ...ENV, WORKDRIVE_TOKEN_KEY: 'k2' };
  assert.equal(R.decryptToken(R.encryptToken('t', own), own), 't');
  assert.equal(R.encryptToken('t', {}), null);
  assert.equal(R.decryptToken('garbage', ENV), null);
});

test('tickets: signed, expire after ten minutes, tamper refused, keyed differently from tokens', () => {
  const t = R.signTicket('42', ENV, 1000);
  assert.equal(R.verifyTicket(t, ENV, 1000 + 60000), '42');
  assert.equal(R.verifyTicket(t, ENV, 1000 + R.TICKET_TTL_MS + 1), null);
  const p = t.split('.');
  assert.equal(R.verifyTicket([Buffer.from('43').toString('base64url'), p[1], p[2], p[3]].join('.'), ENV, 2000), null, 'another user id');
  assert.equal(R.verifyTicket([p[0], String(Number(p[1]) + 99999999), p[2], p[3]].join('.'), ENV, 2000), null, 'a longer life');
  assert.equal(R.verifyTicket(t, { ZOHO_CLIENT_SECRET: 'other' }, 2000), null);
  assert.equal(R.verifyTicket('a.b.c', ENV, 2000), null);
  assert.equal(R.verifyTicket(undefined, ENV, 2000), null);
  assert.equal(R.signTicket('1', {}, 1), null);
});

test('config, origin and the Zoho address', () => {
  assert.equal(R.readConfig({}).configured, false);
  assert.equal(R.readConfig({ ZOHO_CLIENT_ID: 'a' }).configured, false);
  assert.equal(R.readConfig(ENV).configured, true);
  assert.equal(R.originOf({ host: 'x.catalystappsail.in' }, {}), 'https://x.catalystappsail.in');
  assert.equal(R.originOf({ host: 'x.in', 'x-forwarded-host': 'y.in', 'x-forwarded-proto': 'https' }, {}), 'https://y.in');
  assert.equal(R.originOf({ host: 'x.in', 'x-forwarded-proto': 'http' }, {}), 'https://x.in', 'not local: always https');
  assert.equal(R.originOf({ host: 'localhost:9000' }, {}), 'http://localhost:9000');
  assert.equal(R.originOf({ host: 'x.in' }, { PUBLIC_ORIGIN: 'https://greenroom.example/' }), 'https://greenroom.example');
  assert.equal(R.originOf({ host: 'bad host!' }, {}), '');
  const u = new URL(R.authUrl({ clientId: '1000.X', origin: 'https://o.in', state: 'S' }));
  assert.equal(u.origin, 'https://accounts.zoho.com'); assert.equal(u.pathname, '/oauth/v2/auth');
  assert.equal(u.searchParams.get('scope'), 'WorkDrive.users.READ,WorkDrive.team.READ,WorkDrive.files.ALL,WorkDrive.files.sharing.CREATE,WorkDrive.files.sharing.READ,WorkDrive.files.sharing.DELETE,ZohoFiles.files.ALL,ZohoCliq.Users.READ');
  assert.equal(u.searchParams.get('redirect_uri'), 'https://o.in/api/workdrive/callback');
  assert.equal(u.searchParams.get('access_type'), 'offline'); assert.equal(u.searchParams.get('prompt'), 'consent');
  assert.equal(u.searchParams.get('response_type'), 'code'); assert.equal(u.searchParams.get('state'), 'S');
  assert.ok(R.looksLikeAdminBlock('Access restricted by your administrator')); assert.ok(!R.looksLikeAdminBlock('invalid_code'));
});

// Owner decision 2026-12-20: Mail rides with WorkDrive; a refusal because of the Mail scopes retries without them.
test('mail scope set, blocked marker and the link state', () => {
  const R = require('../appsail/workdrive-rules');
  assert.equal(R.scopesFor(true), R.SCOPES + ',' + R.MAIL_SCOPES);
  assert.equal(R.scopesFor(false), R.SCOPES);
  assert.equal(R.scopesFor(false, true), R.SCOPES + ',' + R.MAIL_BLOCKED);
  assert.equal(R.mailStateOf(R.scopesFor(true)), 'on');
  assert.equal(R.mailStateOf(R.scopesFor(false, true)), 'blocked');
  assert.equal(R.mailStateOf(R.SCOPES), 'off');
  assert.equal(R.hasMailScopes(R.scopesFor(false, true)), false);
  assert.equal(R.connectMark({ scopes: R.scopesFor(false, true) }), R.NOMAIL_MARK);
  assert.equal(R.connectMark({ scopes: R.SCOPES }), R.MAIL_MARK);
  assert.equal(R.connectMark(null), R.MAIL_MARK);
  assert.equal(R.connectMark(null, true), R.MAIL_MARK);
  assert.equal(R.connectMark({ scopes: R.scopesFor(false, true) }, true), R.MAIL_MARK);
  assert.equal(R.connectMark({ scopes: R.scopesFor(true) }), R.MAIL_MARK);
});
test('refused-scope detection and the single retry', () => {
  const R = require('../appsail/workdrive-rules');
  assert.equal(R.mailRefused('access_denied', 'user said no'), false);
  assert.equal(R.mailRefused('', ''), false);
  assert.equal(R.mailRefused('invalid_scope', ''), true);
  assert.equal(R.mailRefused('unauthorized_scope', ''), true);
  assert.equal(R.mailRefused('access_denied_by_admin', 'Your administrator has restricted this'), true);
  assert.equal(R.mailRefused('server_error', 'try later'), false);
  assert.equal(R.shouldRetryWithoutMail({ mail: true }, 'invalid_scope'), true);
  assert.equal(R.shouldRetryWithoutMail({ mail: false, blocked: true }, 'invalid_scope'), false, 'the retry itself is never retried');
  assert.equal(R.shouldRetryWithoutMail({ mail: true }, 'access_denied'), false);
  assert.deepEqual(R.stateId('7~x'), { userId: '7', mail: false, blocked: true });
  assert.deepEqual(R.stateId('7~m'), { userId: '7', mail: true, blocked: false });
  assert.deepEqual(R.stateId('7'), { userId: '7', mail: false, blocked: false });
});
