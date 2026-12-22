'use strict';
// docs/specs/upcoming.md: the merged list (rules and route).
const test = require('node:test');
const assert = require('node:assert/strict');
const U = require('../appsail/upcoming-rules');
const C = require('../appsail/connections-rules');
const { makeAuth } = require('../appsail/auth');
const { makeUpcoming } = require('../appsail/upcoming');
const { fakeLib } = require('./helpers-lib');

const NOW = Date.UTC(2026, 11, 21, 12, 0, 0);
const iso = (ms) => new Date(ms).toISOString();
const H = 3600 * 1000;

test('U3 rows: scheduled kept, ended dropped, start_url never carried, odd join url dropped', () => {
  const rows = U.zoomRows([
    { id: 111, type: 2, topic: 'Standup', start_time: iso(NOW + H), duration: 30, join_url: 'https://zoom.us/j/111', start_url: 'https://zoom.us/s/111?zak=SECRET' },
    { id: 222, type: 2, topic: 'Old', start_time: iso(NOW - 5 * H), duration: 30 },
    { id: 333, type: 2, topic: 'Odd', start_time: iso(NOW + 2 * H), join_url: 'https://evil.example/j/1' },
    { id: 444, type: 3, topic: 'No fixed time' },
    { id: 555, type: 4, topic: 'Personal room' },
  ], NOW);
  assert.deepEqual(rows.map((r) => r.zoomMeetingId), ['111', '333']);
  assert.equal(rows[0].joinUrl, 'https://zoom.us/j/111'); assert.equal(rows[0].end, NOW + 1.5 * H); assert.equal(rows[1].joinUrl, undefined);
  assert.ok(!JSON.stringify(rows).includes('SECRET') && !JSON.stringify(rows).includes('start_url'));
});

test('U4 recurring: next occurrence only', () => {
  const rows = U.zoomRows([{ id: 9, type: 8, topic: 'Weekly', start_time: iso(NOW - 30 * 24 * H), duration: 60, occurrences: [
    { start_time: iso(NOW - 24 * H), duration: 60 }, { start_time: iso(NOW + 6 * 24 * H), duration: 60 }, { start_time: iso(NOW + 13 * 24 * H), duration: 60 }, { start_time: iso(NOW + 2 * 24 * H), duration: 60, status: 'deleted' }] }], NOW);
  assert.equal(rows.length, 1); assert.equal(rows[0].start, NOW + 6 * 24 * H); assert.equal(rows[0].recurring, true);
});

test('U5 S28 S29 S30 merge sorts by start, a session with the same zoom meeting id is one row, an unlinked Zoom row offers Set up', () => {
  const rows = U.sessionRows({ sessions: [{ id: '1', title: 'Stage', plannedAt: NOW + 3 * H, state: 'scheduled', invites: [], zoomMeetingId: '111' }, { id: '2', title: 'Later', plannedAt: NOW + 9 * H, state: 'scheduled', invites: [] }], invitedTo: [{ id: '5', title: 'Inv', plannedAt: NOW + H, state: 'scheduled' }], hosting: [{ id: '6', title: 'Host', plannedAt: NOW + 5 * H, state: 'scheduled', invites: [] }] });
  const zooms = U.zoomRows([{ id: 111, type: 2, topic: 'Same', start_time: iso(NOW + 3 * H) }, { id: 112, type: 2, topic: 'Other', start_time: iso(NOW + 2 * H) }], NOW);
  const m = U.merge(rows, zooms);
  assert.deepEqual(m.map((r) => r.title), ['Inv', 'Other', 'Stage', 'Host', 'Later']);
  assert.deepEqual(m.map((r) => r.kind), ['session', 'zoom', 'session', 'session', 'session']);
  assert.deepEqual(m.filter((r) => r.kind === 'session').map((r) => r.relation), ['invited', 'owner', 'hosting', 'owner']);
  assert.equal(m.filter((r) => r.zoomMeetingId === '111').length, 1);
  assert.deepEqual(m.map((r) => !!r.canSetUp), [false, true, false, false, false]);
});

// ---- the route
const ENV = { CONNECTIONS_KEY: Buffer.alloc(32, 9).toString('base64') };
const ADA = { user_id: 1, email_id: 'ada@x.org', first_name: 'Ada' };
async function setup({ fields, env = ENV, zoom } = {}) {
  const { lib } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  if (fields !== undefined) await lib.insert('ConnectionVault', { user_id: '1', service: 'zoom', creds: fields === 'removed' ? C.tombstone(5) : C.encryptFields(fields, '1', 'zoom', env), updated: 1, last_used: 0 });
  const calls = [];
  const fetchFn = async (url, opt = {}) => { calls.push({ url: String(url), opt }); return zoom(String(url), opt); };
  const sessions = { upcomingFor: async () => ({ sessions: [{ id: '1', title: 'My stage', plannedAt: NOW + 4 * H, state: 'scheduled', invites: [] }], invitedTo: [], hosting: [] }) };
  const state = { now: NOW };
  const up = makeUpcoming({ auth, libFor: () => lib, sessions, env, clock: () => state.now, fetchFn });
  return { calls, state, get: (user = ADA) => up.handle({ method: 'GET', path: '/api/schedule/upcoming', req: { user, headers: {} }, now: state.now }) };
}
const KEYS = { s2sAccountId: 'ACCT', s2sClientId: 'CID', s2sClientSecret: 'SECRET-VALUE' };
const json = (status, body) => ({ status, ok: status < 300, json: async () => body });
const okZoom = (u) => u.includes('oauth/token') ? json(200, { access_token: 'TOK', expires_in: 3600 }) : u.includes('/meetings?') ? json(200, { meetings: [{ id: 111, type: 2, topic: 'Zoom one', start_time: iso(NOW + H), duration: 30, join_url: 'https://zoom.us/j/111', start_url: 'https://zoom.us/s/1?zak=SECRET-START' }, { id: 9, type: 8, topic: 'Weekly', start_time: iso(NOW - 99 * H) }] }) : json(200, { id: 9, type: 8, topic: 'Weekly', occurrences: [{ start_time: iso(NOW + 30 * H), duration: 60 }] });

test('signed out is 401', async () => { const s = await setup({ zoom: okZoom }); assert.equal((await s.get(null)).status, 401); });

test('U7 ok: merged list sorted, recurring next occurrence, no secrets in the answer', async () => {
  const s = await setup({ fields: KEYS, zoom: okZoom });
  const r = await s.get();
  assert.equal(r.status, 200); assert.deepEqual(r.body.zoom, { status: 'ok' });
  assert.deepEqual(r.body.items.map((i) => i.title), ['Zoom one', 'My stage', 'Weekly']);
  const text = JSON.stringify(r.body);
  for (const bad of ['SECRET-VALUE', 'SECRET-START', 'TOK', 'ACCT', 'CID', 'start_url']) assert.ok(!text.includes(bad), bad);
  const token = s.calls[0]; assert.equal(token.opt.headers.Authorization, 'Basic ' + Buffer.from('CID:SECRET-VALUE').toString('base64'));
});

test('U8 cache: 2 minutes per user, token reused after', async () => {
  const s = await setup({ fields: KEYS, zoom: okZoom });
  await s.get(); const n = s.calls.length;
  s.state.now += 60000; await s.get(); assert.equal(s.calls.length, n);
  s.state.now += 70000; await s.get(); assert.ok(s.calls.length > n);
  assert.equal(s.calls.filter((c) => c.url.includes('oauth/token')).length, 1);
});

test('U9 status: no row, tombstone and half-filled are not_set_up', async () => {
  for (const fields of [undefined, 'removed', { s2sAccountId: 'A' }]) {
    const s = await setup({ fields, zoom: okZoom });
    const r = await s.get();
    assert.deepEqual(r.body.zoom, { status: 'not_set_up' }); assert.deepEqual(r.body.items.map((i) => i.title), ['My stage']); assert.equal(s.calls.length, 0);
  }
});

test('U10 status: broken with a plain message, plans still listed, nothing secret logged', async () => {
  const logged = []; const orig = console.error; console.error = (...a) => logged.push(a.join(' '));
  try {
    const cases = [
      [(u) => (u.includes('oauth') ? json(400, { reason: 'Invalid client_id or client_secret' }) : json(200, {})), 'keys'],
      [(u) => (u.includes('oauth') ? json(200, { access_token: 'TOK', expires_in: 3600 }) : json(403, { code: 4711 })), 'scope'],
      [() => json(500, {}), 'down'],
      [() => { throw new Error('ECONNRESET SECRET-VALUE'); }, 'down'],
    ];
    for (const [zoom, kind] of cases) {
      const s = await setup({ fields: KEYS, zoom });
      const r = await s.get();
      assert.deepEqual(r.body.zoom, { status: 'broken', message: U.MESSAGES[kind] }, kind);
      assert.deepEqual(r.body.items.map((i) => i.title), ['My stage']);
    }
    const s = await setup({ fields: KEYS, env: { CONNECTIONS_KEY: Buffer.alloc(32, 1).toString('base64') }, zoom: okZoom });
    await s.get();
  } finally { console.error = orig; }
  assert.ok(!logged.join('\n').includes('SECRET'));
});

test('U10 unreadable saved app is broken', async () => {
  const { lib } = fakeLib();
  const auth = makeAuth({ lookup: async (req) => req.user || null, libFor: () => lib });
  await lib.insert('ConnectionVault', { user_id: '1', service: 'zoom', creds: C.encryptFields(KEYS, '1', 'zoom', ENV), updated: 1 });
  const up = makeUpcoming({ auth, libFor: () => lib, sessions: { upcomingFor: async () => ({}) }, env: { CONNECTIONS_KEY: Buffer.alloc(32, 1).toString('base64') }, fetchFn: async () => { throw new Error('no'); } });
  const r = await up.handle({ method: 'GET', path: '/api/schedule/upcoming', req: { user: ADA, headers: {} }, now: NOW });
  assert.deepEqual(r.body.zoom, { status: 'broken', message: U.MESSAGES.unreadable });
});

test('U11 web: Scheduled is not in the nav, /app/scheduled/ redirects to Upcoming, the section offers Schedule a Stage session', () => {
  const fs = require('node:fs'), path = require('node:path');
  const site = path.join(__dirname, '../../short-link/site/app');
  assert.ok(!fs.readFileSync(path.join(site, 'rules.js'), 'utf8').includes('href: "/app/scheduled/"'));
  assert.ok(!fs.readFileSync(path.join(site, 'shell.js'), 'utf8').includes('"Scheduled"'));
  for (const old of ['scheduled', 'planned']) assert.ok(fs.readFileSync(path.join(site, old, 'index.html'), 'utf8').includes('location.replace("/app/sessions/#upcoming")'), old);
  assert.equal(require('../../short-link/site/app/rules.js').modeTag('meeting'), 'Meeting · Zoom');
  const up = fs.readFileSync(path.join(site, 'upcoming.js'), 'utf8');
  assert.ok(up.includes('R.modeTag') && up.includes('Set up') && up.includes('Start on your Mac') && up.includes('Add your Zoom app on your Mac to see your Zoom meetings here.') && up.includes('Schedule a Stage session'));
});
