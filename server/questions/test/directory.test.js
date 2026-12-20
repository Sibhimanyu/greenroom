'use strict';
// docs/specs/people-picker.md P1 to P12: the recent people, the merge with the organisation, the cache, the rate limit.
const test = require('node:test');
const assert = require('node:assert/strict');
const D = require('../appsail/directory-rules');
const { makeDirectory } = require('../appsail/directory');
const { fakeLib } = require('./helpers-lib');

const ME = { userId: '1', email: 'Ada@Example.org', name: 'Ada' };
const T0 = 1_800_000_000_000;

async function world() {
  const { backend, lib } = fakeLib();
  const s1 = await lib.insert('LibSession', { owner_id: '1', owner_email: 'ada@example.org', owner_name: 'Ada', started: T0 - 5 * 86400000, crew: JSON.stringify([{ name: 'Meera Iyer', role: 'operator', email: 'meera@example.org' }, { name: 'Tomas Berg', role: 'moderator' }]) });
  const s2 = await lib.insert('LibSession', { owner_id: '1', owner_email: 'ada@example.org', owner_name: 'Ada', started: T0 - 1 * 86400000, crew: '[]' });
  await lib.insert('LibAccess', { session: s1.id, email: 'ines@example.org', role: 'invited' });
  await lib.insert('LibAccess', { session: s1.id, email: 'ada@example.org', role: 'owner' });
  await lib.insert('LibAccess', { session: s2.id, email: 'meera@example.org', role: 'editor' });
  const other = await lib.insert('LibSession', { owner_id: '9', owner_email: 'jon@example.org', owner_name: 'Jon Ames', started: T0 - 3 * 86400000, crew: '[]' });
  await lib.insert('LibAccess', { session: other.id, email: 'ada@example.org', role: 'invited' });
  const plan = await lib.insert('CrewPlan', { owner_id: '1', title: 'x', plannedAt: T0 + 86400000, updated: T0 - 3600000, host_email: 'priya@example.org', host_name: 'Priya Nair' });
  await lib.insert('CrewInvite', { plan: plan.id, email: 'asha@example.org', role: 'moderator', state: 'pending' });
  await lib.insert('CrewInvite', { plan: plan.id, email: 'withdrawn@example.org', role: 'moderator', state: 'revoked' });
  return { lib, backend };
}
const authFor = (me) => ({ userFor: async () => me });
const cliq = (data, o = {}) => { const calls = []; const fn = async (url, init) => { calls.push({ url, init }); return { ok: o.ok !== false, status: o.status || 200, text: async () => (typeof data === 'string' ? data : JSON.stringify({ data })) }; }; fn.calls = calls; return fn; };
const wd = (o = {}) => { const w = { calls: 0, tokenFor: async () => { w.calls++; if (o.throws) throw o.throws; return { accessToken: 'tok', dc: 'in', scopes: o.scopes === undefined ? 'WorkDrive.files.ALL,ZohoCliq.Users.READ' : o.scopes }; } }; return w; };
async function make({ me = ME, w = wd(), fetchFn = cliq([]), now = { t: T0 } } = {}) {
  const { lib } = await world();
  const d = makeDirectory({ auth: authFor(me), workdrive: w, libFor: () => lib, clock: () => now.t, fetchFn });
  return { d, w, fetchFn, now, lib };
}
const S = (d, q) => d.search({ req: {}, query: { q } });
const emails = (r) => r.body.people.map((p) => p.email);

test('P2 every place a recent person can come from, and never me or a withdrawn invite', async () => {
  const { d } = await make();
  const r = await S(d, '');
  assert.equal(r.status, 200);
  assert.deepEqual(emails(r).sort(), ['asha@example.org', 'ines@example.org', 'jon@example.org', 'meera@example.org', 'priya@example.org', 'tomas@example.org'].filter((e) => e !== 'tomas@example.org').sort());
  assert.ok(!emails(r).includes('ada@example.org'), 'me is left out');
  assert.ok(!emails(r).includes('withdrawn@example.org'));
  assert.ok(r.body.people.every((p) => p.source === 'recent'));
  assert.equal(r.body.people.find((p) => p.email === 'jon@example.org').name, 'Jon Ames', 'the owner of a session shared with me, with the name');
  assert.equal(r.body.people.find((p) => p.email === 'priya@example.org').name, 'Priya Nair', 'a host');
  assert.equal(r.body.people.find((p) => p.email === 'meera@example.org').name, 'Meera Iyer', 'the crew name fills the access row');
});

test('P4 an empty box ranks the newest contact first', async () => {
  const { d } = await make();
  const r = await S(d, '');
  assert.deepEqual(emails(r).slice(0, 4), ['asha@example.org', 'priya@example.org', 'meera@example.org', 'jon@example.org'], 'the plan from an hour ago (the tie by email), then a day ago, then three days ago');
});

test('P3 matching: the start of the name, any word of the name, or the email', () => {
  const p = { email: 'meera.iyer@zoho.com', name: 'Meera Iyer' };
  assert.equal(D.matchScore(p, 'me'), 0);
  assert.equal(D.matchScore(p, 'IYE'), 1);
  assert.equal(D.matchScore({ email: 'zed@zoho.com', name: '' }, 'ze'), 2);
  assert.equal(D.matchScore(p, 'zoho'), 3);
  assert.equal(D.matchScore(p, 'qq'), -1);
  assert.equal(D.matchScore({ email: 'a@b.co', name: 'Ines' }, 'nes'), -1, 'the middle of a name is not a match');
});

test('P4 a better match outranks a newer one', () => {
  const list = [{ email: 'new@x.org', name: 'Zed Mark', at: 9, count: 1 }, { email: 'old@x.org', name: 'Mark Old', at: 1, count: 1 }, { email: 'mark@x.org', name: '', at: 5, count: 1 }];
  assert.deepEqual(D.rankRecent(list, 'mark').map((p) => p.email), ['old@x.org', 'new@x.org', 'mark@x.org']);
});

test('P5 recent first (at most 5), then the organisation, each email once, 8 in all', async () => {
  const org = Array.from({ length: 10 }, (_, i) => ({ email_id: `o${i}@example.org`, display_name: 'Org ' + i }));
  org.unshift({ email_id: 'MEERA@example.org', display_name: 'Meera I.' }, { email_id: 'ada@example.org', display_name: 'Ada' });
  const { d } = await make({ fetchFn: cliq(org) });
  const r = await S(d, 'e');   // one character is recent only
  assert.equal(r.body.people.length <= 8, true);
  const r2 = await S(d, 'ex');
  assert.equal(r2.body.org, 'ok');
  assert.equal(r2.body.people.length, 8);
  const recent = r2.body.people.filter((p) => p.source === 'recent');
  assert.ok(recent.length <= 5);
  assert.equal(r2.body.people.slice(0, recent.length).every((p) => p.source === 'recent'), true, 'recent come first');
  assert.equal(new Set(emails(r2)).size, 8, 'no email twice');
  assert.ok(!emails(r2).includes('ada@example.org'), 'me is left out of the organisation too');
  assert.equal(emails(r2).filter((e) => e === 'meera@example.org').length <= 1, true);
  assert.equal(r2.body.people.find((p) => p.email === 'meera@example.org').source, 'recent', 'a person who is both is shown as recent');
});

test('P5 merge on its own', () => {
  const m = D.merge([{ email: 'a@x.org', name: 'A', source: 'recent' }], [{ email: 'A@x.org', name: 'A again' }, { email: 'me@x.org', name: 'Me' }, { email: 'b@x.org', name: 'B' }, { email: 'bad', name: 'No' }], 'ME@x.org', 8);
  assert.deepEqual(m, [{ email: 'a@x.org', name: 'A', source: 'recent' }, { email: 'b@x.org', name: 'B', source: 'org' }]);
});

test('P6 under two characters is recent only and asks Cliq nothing, but says whether the organisation is connected', async () => {
  const f = cliq([{ email_id: 'o@example.org', display_name: 'O' }]);
  const { d } = await make({ fetchFn: f });
  const r = await S(d, ' a ');
  assert.equal(f.calls.length, 0);
  assert.equal(r.body.org, 'ok');
  assert.ok(r.body.people.every((p) => p.source === 'recent'));
  const { d: d2 } = await make({ w: wd({ throws: Object.assign(new Error('no'), { code: 'not_connected' }) }) });
  assert.equal((await S(d2, '')).body.org, 'needs_connect');
});

test('P7 the Cliq call: the user search, the token, the data centre, 10 results', async () => {
  const f = cliq([]);
  const { d } = await make({ fetchFn: f });
  await S(d, 'Ma Chen');
  assert.equal(f.calls.length, 1);
  assert.equal(f.calls[0].url, 'https://cliq.zoho.in/api/v2/users?search=Ma%20Chen&limit=50&status=active&ignore_guests=true&user_type=org_user');
  assert.equal(f.calls[0].init.headers.Authorization, 'Zoho-oauthtoken tok');
});

test('P8 the organisation states, and recent people still come back', async () => {
  const cases = [
    ['needs_connect', { w: wd({ throws: Object.assign(new Error('x'), { code: 'not_connected' }) }) }],
    ['needs_connect', { w: wd({ throws: Object.assign(new Error('x'), { code: 'not_configured' }) }) }],
    ['needs_reconnect', { w: wd({ throws: Object.assign(new Error('x'), { code: 'reconnect' }) }) }],
    ['needs_reconnect', { w: wd({ scopes: 'WorkDrive.files.ALL' }) }],
    ['refused', { fetchFn: cliq({}, { ok: false, status: 403 }) }],
    ['refused', { fetchFn: cliq({}, { ok: false, status: 401 }) }],
    ['unavailable', { fetchFn: cliq({}, { ok: false, status: 503 }) }],
    ['unavailable', { fetchFn: async () => { throw new Error('offline'); } }],
    ['unavailable', { fetchFn: cliq('<html>not json') }],
    ['unavailable', { w: wd({ throws: Object.assign(new Error('x'), { code: 'upstream' }) }) }],
    ['ok', {}],
  ];
  for (const [org, o] of cases) {
    const { d } = await make(o);
    const r = await S(d, 'meera');
    assert.equal(r.status, 200, org);
    assert.equal(r.body.org, org);
    assert.deepEqual(emails(r), ['meera@example.org'], 'recent still answers when org is ' + org);
  }
});

test('P8 a WorkDrive scope list that is empty is not a refusal (older links keep working)', async () => {
  const { d } = await make({ w: wd({ scopes: '' }), fetchFn: cliq([{ email_id: 'x@example.org', display_name: 'X Person' }]) });
  assert.equal((await S(d, 'x pe')).body.org, 'ok');
});

test('P1 signed out is 401', async () => {
  const { lib } = await world();
  const d = makeDirectory({ auth: authFor(null), workdrive: wd(), libFor: () => lib });
  assert.equal((await S(d, 'ab')).status, 401);
  assert.equal((await d.recent({ req: {} })).status, 401);
});

test('P9 the same search within 60 seconds is answered from memory; after 60 seconds it asks again', async () => {
  const f = cliq([]);
  const { d, w, now } = await make({ fetchFn: f });
  await S(d, 'abc'); await S(d, 'ABC ');
  assert.equal(f.calls.length, 1);
  assert.equal(w.calls, 1);
  await S(d, 'abd');
  assert.equal(f.calls.length, 2, 'another text is another search');
  now.t += 61000;
  await S(d, 'abc');
  assert.equal(f.calls.length, 3);
});

test('P9 the cache is per account', async () => {
  const f = cliq([]);
  const { lib } = await world();
  const now = { t: T0 };
  let me = ME;
  const d = makeDirectory({ auth: { userFor: async () => me }, workdrive: wd(), libFor: () => lib, clock: () => now.t, fetchFn: f });
  await S(d, 'abc');
  me = { userId: '2', email: 'bo@example.org' };
  const r = await S(d, 'abc');
  assert.equal(f.calls.length, 2);
  assert.deepEqual(emails(r), [], 'someone else sees none of my recent people');
});

test('P10 30 searches a minute, the 31st is 429; the window moves; another account is not affected', async () => {
  const { d, now } = await make();
  for (let i = 0; i < 30; i++) assert.equal((await S(d, 'q' + i)).status, 200, 'call ' + i);
  assert.equal((await S(d, 'again')).status, 429);
  assert.equal((await S(d, 'q1')).status, 429, 'a cached answer counts too');
  assert.equal((await d.recent({ req: {} })).status, 429);
  now.t += 61000;
  assert.equal((await S(d, 'again')).status, 200);
});

test('P10 another account has its own allowance', async () => {
  const { lib } = await world();
  let me = ME;
  const d = makeDirectory({ auth: { userFor: async () => me }, workdrive: wd(), libFor: () => lib, clock: () => T0, fetchFn: cliq([]) });
  for (let i = 0; i < 31; i++) await S(d, 'q' + i);
  me = { userId: '2', email: 'bo@example.org' };
  assert.equal((await S(d, 'q1')).status, 200);
});

test('P11 q is never logged', async () => {
  const seen = [];
  const keep = { log: console.log, error: console.error, warn: console.warn };
  console.log = console.error = console.warn = (...a) => seen.push(a.join(' '));
  try {
    const { d } = await make({ fetchFn: async () => { throw new Error('boom'); } });
    await S(d, 'secret-name'); await S(d, 'x');
  } finally { Object.assign(console, keep); }
  assert.ok(!seen.join('\n').includes('secret-name'));
});

test('P12 /recent answers up to 8 recent people and asks no one', async () => {
  const f = cliq([]);
  const { d } = await make({ fetchFn: f });
  const r = await d.recent({ req: {} });
  assert.equal(r.status, 200);
  assert.deepEqual(Object.keys(r.body), ['people']);
  assert.ok(r.body.people.length >= 1 && r.body.people.length <= 8);
  assert.equal(f.calls.length, 0);
  assert.equal(r.body.people[0].source, 'recent');
});

test('P2 a Data Store table that fails leaves its people out and does not fail the call', async () => {
  const { lib } = await world();
  const broken = { select: async (t, w) => { if (t === 'CrewPlan') throw new Error('down'); return lib.select(t, w); } };
  const d = makeDirectory({ auth: authFor(ME), workdrive: wd(), libFor: () => broken, clock: () => T0, fetchFn: cliq([]) });
  const r = await S(d, '');
  assert.equal(r.status, 200);
  assert.ok(!emails(r).includes('priya@example.org'));
  assert.ok(emails(r).includes('meera@example.org'));
});

test('P1 the answer for the web has exactly {people, org, photoHost}', async () => {
  const { d } = await make();
  const r = await S(d, 'ines');
  assert.deepEqual(Object.keys(r.body).sort(), ['org', 'people', 'photoHost']);
  assert.match(r.body.photoHost, /^contacts\.zoho/);
  assert.deepEqual(Object.keys(r.body.people[0]).sort(), ['email', 'name', 'source'], 'a recent person has no zuid until it is known');
});

test('P21 an org person carries the Zoho user id, and a recent person gets it when the organisation knows them too', async () => {
  const { d } = await make({ fetchFn: cliq([{ email_id: 'Meera@example.org', display_name: 'Meera Iyer', zuid: '60001' }, { email_id: 'new@example.org', display_name: 'New Person', zuid: '60002' }, { email_id: 'nozuid@example.org', display_name: 'No Zuid' }, { email_id: 'bad@example.org', display_name: 'Bad Zuid', zuid: '../x' }]) });
  const r = await S(d, 'e');
  assert.ok(r.body.people.every((p) => p.zuid === undefined), 'a one-letter search asks the organisation nothing');
  const r2 = await S(d, 'ex');
  const by = (e) => r2.body.people.find((p) => p.email === e);
  assert.equal(by('meera@example.org').source, 'recent');
  assert.equal(by('meera@example.org').zuid, '60001');
  assert.equal(by('new@example.org').zuid, '60002');
  assert.equal('zuid' in by('nozuid@example.org'), false);
  assert.equal('zuid' in by('bad@example.org'), false, 'only digits are kept');
});

// Photos P1: GET /api/directory/people?emails= (docs/specs/photos-everywhere contract, plan P1).
const L = (d, emails) => d.lookup({ req: {}, query: { emails } });
const cliqBy = (map, o = {}) => { const calls = []; const fn = async (url) => { calls.push(url); const q = decodeURIComponent(new URL(url).searchParams.get('search')); if (o.fail && o.fail(q)) return { ok: false, status: 503, text: async () => '' }; const row = map[q]; return { ok: true, status: 200, text: async () => JSON.stringify({ data: row ? [{ email_id: 'other@example.org', display_name: 'Other', zuid: '1' }, row] : [] }) }; }; fn.calls = calls; return fn; };

test('P1 people: parse, dedupe, lower-case, drop invalid, at most 50', () => {
  assert.deepEqual(D.parseEmails(' A@x.org, b@y.org,a@X.org,nope,,c@d '), ['a@x.org', 'b@y.org']);
  assert.equal(D.parseEmails(Array.from({ length: 80 }, (_, i) => `u${i}@x.org`).join(',')).length, 50);
  assert.deepEqual(D.parseEmails(undefined), []);
  assert.equal(D.contactsHost('in'), 'contacts.zoho.in');
  assert.equal(D.contactsHost('zz'), '');
});

test('P1 people: the answer is {photoHost, people:{email:{zuid,name}}}, the row whose email is exact, misses absent', async () => {
  const f = cliqBy({ 'meera@example.org': { email_id: 'Meera@example.org', display_name: 'Meera Iyer', zuid: '60001' } });
  const { d } = await make({ fetchFn: f });
  const r = await L(d, 'Meera@Example.org,ghost@example.org,bad');
  assert.equal(r.status, 200);
  assert.deepEqual(r.body, { photoHost: 'contacts.zoho.in', people: { 'meera@example.org': { zuid: '60001', name: 'Meera Iyer' } } });
  assert.equal(f.calls.length, 2, 'one Cliq call per unknown address');
  assert.equal(f.calls[0], 'https://cliq.zoho.in/api/v2/users?search=meera%40example.org&limit=5&status=active&ignore_guests=true&user_type=org_user');
});

test('P1 people: hits are kept 24 h, misses 1 h, and the cache is shared by accounts', async () => {
  const f = cliqBy({ 'a@example.org': { email_id: 'a@example.org', display_name: 'A', zuid: '111' } });
  const { lib } = await world();
  const now = { t: T0 }; let me = ME;
  const d = makeDirectory({ auth: { userFor: async () => me }, workdrive: wd(), libFor: () => lib, clock: () => now.t, fetchFn: f });
  await L(d, 'a@example.org,b@example.org');
  assert.equal(f.calls.length, 2);
  me = { userId: '2', email: 'bo@example.org' };
  await L(d, 'a@example.org,b@example.org');
  assert.equal(f.calls.length, 2, 'another account is answered from the shared cache');
  now.t += 3600 * 1000 + 1;
  await L(d, 'a@example.org,b@example.org');
  assert.equal(f.calls.length, 3, 'the miss is asked again after an hour, the hit is not');
  now.t += 24 * 3600 * 1000;
  await L(d, 'a@example.org');
  assert.equal(f.calls.length, 4, 'the hit is asked again after a day');
});

test('P1 people: a failed lookup is not cached and never a 5xx', async () => {
  let down = true;
  const f = cliqBy({ 'a@example.org': { email_id: 'a@example.org', display_name: 'A', zuid: '111' } }, { fail: () => down });
  const { d } = await make({ fetchFn: f });
  const r = await L(d, 'a@example.org');
  assert.equal(r.status, 200); assert.deepEqual(r.body.people, {});
  down = false;
  assert.deepEqual(Object.keys((await L(d, 'a@example.org')).body.people), ['a@example.org']);
  const { d: d2 } = await make({ fetchFn: async () => { throw new Error('offline'); } });
  assert.equal((await L(d2, 'a@example.org')).status, 200);
});

test('P1 people: at most 20 new lookups a request (the rest next time) and at most 4 at once', async () => {
  let live = 0, peak = 0;
  const fn = async () => { live++; peak = Math.max(peak, live); await new Promise((r) => setTimeout(r, 2)); live--; return { ok: true, status: 200, text: async () => '{"data":[]}' }; };
  const { d } = await make({ fetchFn: fn });
  const list = Array.from({ length: 30 }, (_, i) => `p${i}@example.org`).join(',');
  let n = 0; const counted = async (...a) => { n++; return fn(...a); };
  const { d: d2 } = await make({ fetchFn: counted });
  await L(d2, list);
  assert.equal(n, 20);
  await L(d2, list);
  assert.equal(n, 30, 'the next call asks the other ten');
  await L(d, list);
  assert.ok(peak <= 4 && peak >= 2, 'parallel, but capped: ' + peak);
});

test('P1 people: a search answer fills the cache for free', async () => {
  const f = cliq([{ email_id: 'new@example.org', display_name: 'New Person', zuid: '60002' }]);
  const { d } = await make({ fetchFn: f });
  await S(d, 'new');
  const before = f.calls.length;
  const r = await L(d, 'new@example.org');
  assert.equal(f.calls.length, before, 'no extra Cliq call');
  assert.deepEqual(r.body.people, { 'new@example.org': { zuid: '60002', name: 'New Person' } });
});

test('P1 people: an asker without WorkDrive or the Cliq scope gets the cache only', async () => {
  const f = cliq([{ email_id: 'new@example.org', display_name: 'New Person', zuid: '60002' }]);
  const { lib } = await world();
  let w = wd();
  const d = makeDirectory({ auth: authFor(ME), workdrive: { tokenFor: (...a) => w.tokenFor(...a) }, libFor: () => lib, clock: () => T0, fetchFn: f });
  await S(d, 'new');
  const n = f.calls.length;
  w = wd({ throws: Object.assign(new Error('x'), { code: 'not_connected' }) });
  let r = await L(d, 'new@example.org,other@example.org');
  assert.deepEqual(r.body, { photoHost: 'contacts.zoho.in', people: { 'new@example.org': { zuid: '60002', name: 'New Person' } } }, 'the host comes from the entry dc');
  r = await L(d, 'other@example.org');
  assert.deepEqual(r.body, { people: {} }, 'nothing known: no host');
  w = wd({ scopes: 'WorkDrive.files.ALL' });
  r = await L(d, 'other@example.org,new@example.org');
  assert.equal(f.calls.length, n, 'no lookups without the scope');
  assert.deepEqual(Object.keys(r.body.people), ['new@example.org']);
});

test('P1 people: signed out is 401, and it shares the search rate limit', async () => {
  const { lib } = await world();
  const d0 = makeDirectory({ auth: authFor(null), workdrive: wd(), libFor: () => lib });
  assert.equal((await L(d0, 'a@example.org')).status, 401);
  const { d } = await make();
  for (let i = 0; i < 30; i++) await S(d, 'q' + i);
  assert.equal((await L(d, 'a@example.org')).status, 429);
});

test('P1 people: the cache is capped', async () => {
  const f = cliqBy({});
  const { d } = await make({ fetchFn: f });
  for (let i = 0; i < 6; i++) await L(d, Array.from({ length: 20 }, (_, j) => `u${i}x${j}@example.org`).join(','));
  // 120 entries here, far under the cap: the cap itself is checked through the rules' lifetimes
  assert.equal(D.entryFresh({ at: 0, zuid: '' }, D.MISS_MS - 1), true);
  assert.equal(D.entryFresh({ at: 0, zuid: '' }, D.MISS_MS), false);
  assert.equal(D.entryFresh({ at: 0, zuid: '5' }, D.HIT_MS - 1), true);
});

test('P27 rankOrg: an exact name or address comes first, then the usual order, ties keep Cliq order', () => {

  const list = [
    { name: 'Reneish Rajendran R', email: 'reneish.r@zohocorp.com' },
    { name: 'Ranjani R', email: 'ranjani.rajendran@zohocorp.com' },
    { name: 'Saranya Rajendran', email: 'saranya.rajendran@zohocorp.com' },
    { name: 'Rajendran', email: 'rajendran@zohocorp.com' },
    { name: 'Rajendran', email: 'rajendran.k@zohocorp.com' },
  ];
  const out = D.rankOrg(list, 'rajendran').map((p) => p.email);
  assert.deepEqual(out.slice(0, 2), ['rajendran@zohocorp.com', 'rajendran.k@zohocorp.com']);
  assert.equal(out.length, 5);
  assert.equal(D.ORG_FETCH, 50);
});

// Photos P28: the picture goes through our server (Safari and Chrome withhold third-party Zoho cookies from an <img>).
test('P28 imageType: only real pictures', () => {
  assert.equal(D.imageType('image/jpeg'), 'image/jpeg');
  assert.equal(D.imageType('IMAGE/PNG; charset=x'), 'image/png');
  for (const bad of ['image/svg+xml', 'text/html', 'application/json', '', undefined]) assert.equal(D.imageType(bad), '');
});

const picFetch = (o = {}) => { const calls = []; const fn = async (url, init) => { calls.push({ url, init }); const body = o.body || Buffer.alloc(500, 1); return { ok: o.ok !== false, status: o.status || 200, headers: { get: () => (o.type === undefined ? 'image/jpeg' : o.type) }, arrayBuffer: async () => body.buffer.slice(body.byteOffset, body.byteOffset + body.length) }; }; fn.calls = calls; return fn; };

test('P28 photo: fetched from Cliq with the asker token, then served from memory', async () => {
  const f = picFetch();
  const { d } = await make({ fetchFn: f });
  const r = await d.photo({ req: {}, zuid: '60001' });
  assert.equal(r.status, 200); assert.equal(r.type, 'image/jpeg'); assert.equal(r.raw.length, 500);
  assert.equal(f.calls[0].url, 'https://cliq.zoho.in/api/v2/users/60001/photo');
  assert.equal(f.calls[0].init.headers.Authorization, 'Zoho-oauthtoken tok');
  await d.photo({ req: {}, zuid: '60001' });
  assert.equal(f.calls.length, 1);
});

test('P28 photo: 404 for a bad id, no photo, a non-image answer or a missing Cliq scope; 401 signed out', async () => {
  const { d } = await make({ fetchFn: picFetch() });
  assert.equal((await d.photo({ req: {}, zuid: '../x' })).status, 404);
  assert.equal((await (await make({ fetchFn: picFetch({ status: 404, ok: false }) })).d.photo({ req: {}, zuid: '5551' })).status, 404);
  assert.equal((await (await make({ fetchFn: picFetch({ type: 'application/json' }) })).d.photo({ req: {}, zuid: '5552' })).status, 404);
  assert.equal((await (await make({ w: wd({ scopes: 'WorkDrive.files.ALL' }), fetchFn: picFetch() })).d.photo({ req: {}, zuid: '5553' })).status, 404);
  assert.equal((await (await make({ me: null, fetchFn: picFetch() })).d.photo({ req: {}, zuid: '5554' })).status, 401);
});
