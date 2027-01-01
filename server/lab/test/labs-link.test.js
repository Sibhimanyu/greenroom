'use strict';
// Signing the Lab Mac app in on Lab's own server: the account link routes, the page, and who may allow.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { world, must, emailOf } = require('./helpers-labs');

const bearer = (token) => ({ authorization: 'Bearer ' + token });
const start = async (w, name = 'Lin’s MacBook') => must(await w.send('POST', '/api/account/link', {}, JSON.stringify({ name })));
const approve = (w, who, dc, headers) => w.call(who, 'POST', `/api/account/link/${dc}/approve`, {}, headers);

test('a Mac starts, a person of the company allows it, the token is handed out once, and it signs out', async () => {
  const w = await world();
  try {
    const s = await start(w);
    // The same answers as Greenroom's (auth.js), which the app reads.
    assert.deepEqual(Object.keys(s).sort(), ['deviceCode', 'expiresIn', 'interval', 'url', 'userCode']);
    assert.equal(s.url, '/app/link?d=' + s.deviceCode);
    const seen = must(await w.call(null, 'GET', `/api/account/link/${s.deviceCode}?peek=1`));
    assert.deepEqual(Object.keys(seen).sort(), ['expiresIn', 'name', 'state', 'userCode']);
    assert.deepEqual([seen.state, seen.name, seen.userCode], ['pending', 'Lin’s MacBook', s.userCode]);

    assert.equal((await approve(w, null, s.deviceCode)).status, 401);
    assert.equal((await approve(w, 'lin', s.deviceCode, {})).status, 403, 'only from our own page');
    assert.deepEqual(must(await approve(w, 'lin', s.deviceCode)), { ok: true, name: 'Lin’s MacBook' });
    const got = must(await w.call(null, 'GET', `/api/account/link/${s.deviceCode}`));
    assert.deepEqual([Object.keys(got).sort(), got.state], [['state', 'token'], 'approved']);
    assert.equal((await w.call(null, 'GET', `/api/account/link/${s.deviceCode}`)).status, 404, 'once');
    assert.equal(w.data('DeviceLink').length, 1);
    assert.ok(!JSON.stringify(w.data('DeviceLink')).includes(got.token), 'only its hash is kept');

    const me = must(await w.send('GET', '/api/account/me', bearer(got.token)));
    assert.deepEqual([me.signedIn, me.email, me.device.name], [true, emailOf('lin'), 'Lin’s MacBook']);
    assert.equal((await w.send('GET', '/api/labs', bearer(got.token))).status, 200);
    assert.deepEqual(must(await w.send('POST', '/api/account/devices/current/revoke', bearer(got.token), '{}')), { ok: true });
    assert.equal(w.data('DeviceLink').length, 0);
    assert.equal(must(await w.send('GET', '/api/account/me', bearer(got.token))).signedIn, false);
  } finally { await w.close(); }
});

test('an account of another domain cannot allow a Mac, and nothing else of the account routes is served', async () => {
  const w = await world();
  try {
    const s = await start(w);
    const no = await approve(w, 'out', s.deviceCode);
    assert.deepEqual([no.status, no.body.code, no.body.domains], [403, 'labs_domain', ['example.com']]);
    assert.equal(w.data('DeviceLink').length, 0);
    assert.equal(must(await w.call(null, 'GET', `/api/account/link/${s.deviceCode}?peek=1`)).state, 'pending');
    for (const p of ['/api/account/devices', '/api/account/connections']) assert.equal((await w.call('ada', 'GET', p)).status, 404, p);
    assert.equal((await w.call('ada', 'POST', '/api/account/devices/7/revoke', {})).status, 404);
    assert.equal((await w.call(null, 'GET', '/api/account/link/' + 'a'.repeat(40))).status, 404);
  } finally { await w.close(); }
});

test('starting is limited per address, and a link ends after ten minutes', async () => {
  const w = await world();
  try {
    const s = await start(w);
    for (let i = 1; i < 10; i++) await start(w);
    assert.equal((await w.send('POST', '/api/account/link', {}, '{}')).status, 429);
    w.tick(11 * 60000);
    assert.equal((await approve(w, 'lin', s.deviceCode)).status, 404);
  } finally { await w.close(); }
});

test('the page is Lab’s own, keeps its query, and sign-in may come back to it', async () => {
  const w = await world();
  try {
    const moved = await fetch(w.base + '/app/link?d=' + 'a'.repeat(40), { redirect: 'manual' });
    assert.deepEqual([moved.status, moved.headers.get('location')], [301, '/app/link/?d=' + 'a'.repeat(40)]);
    const page = await w.call(null, 'GET', '/app/link/');
    assert.equal(page.status, 200);
    assert.match(page.text, /Greenroom Lab/);
    for (const f of ['link/index.html', 'link/link.js', 'signin/index.html']) {
      const text = fs.readFileSync(path.join(__dirname, '../web/app', f), 'utf8');
      assert.doesNotMatch(text, /logo\.svg|\/rooms|\/app\/sessions|\/app\/account/, f + ' leads nowhere in Greenroom');
    }
    const back = fs.readFileSync(path.join(__dirname, '../web/app/return.js'), 'utf8');
    const to = (next) => { let went = ''; new Function('window', 'location', back)({ GreenroomSignin: { HOME: '/app/', takeNext: () => next } }, { search: '', replace: (u) => { went = u; } }); return went; };
    assert.equal(to('/app/link?d=' + 'a'.repeat(40)), '/app/link?d=' + 'a'.repeat(40));
    assert.equal(to('/app/account/'), '/');
    assert.equal(to('/admin/?place=x'), '/admin/?place=x');
  } finally { await w.close(); }
});
