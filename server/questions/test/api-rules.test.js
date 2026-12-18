'use strict';
// Which server a code lives on (server/short-link/site/shared/api.js): production first, development second.
const test = require('node:test');
const assert = require('node:assert');
const Api = require('../../short-link/site/shared/api.js');

// A fake fetch: one answer per origin, a number for a status, 'down' for no answer. Records what was asked.
function fake(answers) {
  const asked = [];
  const f = (url) => {
    const origin = Object.keys(answers).find((o) => url.startsWith(o));
    asked.push(url);
    const a = answers[origin];
    if (a === 'down') return Promise.reject(new Error('offline'));
    const [status, body] = Array.isArray(a) ? a : [a, {}];
    return Promise.resolve({ status, json: () => Promise.resolve(body) });
  };
  f.asked = asked;
  return f;
}
const A = (p, d) => fake({ [Api.PROD]: p, [Api.DEV]: d });

test('production is the AppSail app\'s own address, development the project one', () => {
  assert.equal(Api.PROD, 'https://greenroom.catalystappsail.in');
  assert.equal(Api.DEV, 'https://greenroom-50047860247.development.catalystappsail.in');
});

test('a code production knows stays on production and development is not asked', async () => {
  const f = A([200, { kind: 'audience' }], 200);
  const r = await Api.lookup('483920', f);
  assert.equal(r.origin, Api.PROD); assert.equal(r.status, 200); assert.equal(r.body.kind, 'audience');
  assert.equal(f.asked.length, 1);
  assert.ok(f.asked[0].startsWith(Api.PROD + '/api/questions/code/483920'));
});

test('a code production does not know goes to development', async () => {
  const r = await Api.lookup('483920', A(404, [200, { kind: 'team' }]));
  assert.equal(r.origin, Api.DEV); assert.equal(r.body.kind, 'team');
});

test('production unreachable or failing also goes to development', async () => {
  assert.equal((await Api.lookup('483920', A('down', 200))).origin, Api.DEV);
  assert.equal((await Api.lookup('483920', A(503, 200))).origin, Api.DEV);
});

test('unknown on both: the answer is production\'s, the origin production', async () => {
  const r = await Api.lookup('483920', A(404, 404));
  assert.equal(r.origin, Api.PROD); assert.equal(r.status, 404);
});

test('both unreachable: no status, origin production', async () => {
  const r = await Api.lookup('483920', A('down', 'down'));
  assert.equal(r.origin, Api.PROD); assert.equal(r.status, 0);
});

test('an ended session on production, and too many tries, are answers: development is not asked', async () => {
  for (const [p, status] of [[[404, { ended: true }], 404], [429, 429]]) {
    const f = A(p, 200);
    const r = await Api.lookup('483920', f);
    assert.equal(r.origin, Api.PROD); assert.equal(r.status, status); assert.equal(f.asked.length, 1);
  }
});

test('an ended session only development knows is development\'s answer', async () => {
  const r = await Api.lookup('483920', A(404, [404, { ended: true }]));
  assert.equal(r.origin, Api.DEV); assert.equal(r.body.ended, true);
});

test('find remembers where a code was found, and originFor then does not look again', async () => {
  await Api.find('111222', A(404, 200));
  assert.equal(Api.recall('111222'), Api.DEV);
  const f = A(200, 200);
  assert.equal(await Api.originFor('111222', f), Api.DEV);
  assert.equal(f.asked.length, 0);
  await Api.find('333444', A(404, 404));
  assert.equal(Api.recall('333444'), null, 'nothing remembered for a code nobody knows');
});

test('pin: only the two AppSail origins pin a page to themselves', () => {
  assert.equal(Api.pin(Api.PROD), Api.PROD);
  assert.equal(Api.pin(Api.DEV), Api.DEV);
  for (const o of ['https://greenroom.onslate.in', 'http://localhost:8080', '', null, undefined, Api.PROD + '/']) assert.equal(Api.pin(o), null, String(o));
  assert.equal(Api.PINNED, null, 'under node there is no location');
  assert.equal(Api.DEFAULT, Api.PROD);
});

test('a pinned page asks only its own server, whatever it answers', async () => {
  for (const pin of [Api.PROD, Api.DEV]) {
    const other = pin === Api.PROD ? Api.DEV : Api.PROD;
    for (const answer of [404, 'down', 503]) {
      const f = fake({ [pin]: answer, [other]: 200 });
      const r = await Api.lookup('483920', f, { pin });
      assert.equal(f.asked.length, 1, 'no fallback'); assert.ok(f.asked[0].startsWith(pin));
      assert.equal(r.origin, pin); assert.notEqual(r.status, 200);
    }
    const f = fake({ [pin]: [200, { kind: 'team' }], [other]: 404 });
    const r = await Api.lookup('483920', f, { pin });
    assert.equal(r.origin, pin); assert.equal(r.status, 200); assert.equal(r.body.kind, 'team');
  }
});

test('a page that is not pinned (localhost) keeps production first', async () => {
  const r = await Api.lookup('483920', A(404, 200), { pin: null });
  assert.equal(r.origin, Api.DEV);
});

test('the site address links use: the page\'s own origin (AppSail or localhost), else production, never onslate', () => {
  assert.equal(Api.ONSLATE, undefined);
  assert.equal(Api.siteOrigin(Api.PROD), Api.PROD);
  assert.equal(Api.siteOrigin(Api.DEV), Api.DEV);
  assert.equal(Api.siteOrigin('http://localhost:8080'), 'http://localhost:8080');
  for (const o of ['https://greenroom.onslate.in', 'https://evil.example', '', null, undefined]) assert.equal(Api.siteOrigin(o), Api.PROD, String(o));
  assert.equal(Api.siteHost(Api.PROD), 'greenroom.catalystappsail.in');
  assert.equal(Api.siteHost(Api.DEV), 'greenroom-50047860247.development.catalystappsail.in');
  assert.equal(Api.siteHost('https://elsewhere.example'), 'greenroom.catalystappsail.in');
  assert.equal(Api.siteHost('https://greenroom.onslate.in'), 'greenroom.catalystappsail.in');
  assert.equal(Api.SITE, Api.PROD, 'under node there is no location');
});
