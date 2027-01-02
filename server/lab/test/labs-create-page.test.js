'use strict';
// LA11 in a hidden browser: the link keeps through signing in, the three steps, the one way it fails, and no lab with no way to make one.
const test = require('node:test');
const assert = require('node:assert/strict');
const { world, must, emailOf, linkFor } = require('./helpers-labs');
const { browser, CHROME } = require('./helpers-browser');

const FAILS = /This link does not work\. Ask for a new one\./;
const clean = (p) => assert.deepEqual(p.errors.filter((e) => !/ERR_BLOCKED|heresay|catalyst|401|NOT_RESOLVED|favicon\.ico/i.test(e)), []);

test('a create link: signed out, signed in, the three steps; then it is used', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const w = await world();
  const b = await browser();
  t.after(async () => { await b.close(); await w.close(); });
  w.clock.now = Date.now();
  const link = linkFor(w, 'ada');
  const page = await b.page({ who: '' });

  // Signed out: to sign in, with the link in no address.
  await page.goto(w.base + '/new/#' + link);
  await page.until('location.pathname === "/app/signin/"');
  assert.equal(await page.eval('location.href.includes("#")'), false);
  assert.equal(page.requests.some((u) => u.includes(link.slice(0, 24))), false, 'in no request');
  assert.equal(await page.eval('decodeURIComponent(location.search)'), '?next=/new/');
  assert.equal(await page.eval(`JSON.stringify(localStorage).includes(${JSON.stringify(link.slice(0, 24))})`), false);

  // Signed in: the sign-in comes back to /app/, which sends on to /new/ in the same tab.
  await page.signIn('ada');
  await page.goto(w.base + '/app/index.html?next=%2Fnew%2F');
  await page.until('location.pathname === "/new/" && !!document.getElementById("labname")');
  assert.equal(await page.eval('location.hash + location.search'), '');
  await page.eval('document.getElementById("labname").value = "UX lab"');
  await page.click('Create lab');
  await page.until('/Add a laptop later/.test(document.body.innerText)');
  assert.equal(must(await w.call('ada', 'GET', '/api/labs')).labs[0].name, 'UX lab');
  await page.click('Add a laptop later');
  await page.until('/Add admins/.test(document.body.innerText) && !!document.getElementById("lb-email")');
  await page.click('Skip');
  await page.until('location.pathname === "/admin/"');
  assert.equal(page.requests.some((u) => u.includes(link.slice(0, 24))), false);

  // Used: the same words, by the link and without one.
  for (const address of ['/new/#' + link, '/new/', '/new/?place=' + w.data('LabPlace')[0].place + '&step=people']) {
    await page.goto(w.base + '/health');
    await page.goto(w.base + address);
    await page.until('/This link does not work/.test(document.body.innerText)');
    assert.match(await page.text(), FAILS);
    assert.equal(await page.eval('!!document.getElementById("labname") || !!document.getElementById("lb-email")'), false, address);
  }
  clean(page);
});

test('another person’s link says the same; where there is no lab, there is no way to make one', { skip: !CHROME && 'no Chrome here', timeout: 120000 }, async (t) => {
  const w = await world();
  const b = await browser();
  t.after(async () => { await b.close(); await w.close(); });
  w.clock.now = Date.now();
  const sam = await b.page({ who: 'sam' });
  await sam.goto(w.base + '/new/#' + linkFor(w, 'ada'));
  await sam.until('/This link does not work/.test(document.body.innerText)');
  assert.match(await sam.text(), FAILS);
  assert.ok(!(await sam.text()).includes(emailOf('ada')));

  await sam.goto(w.base + '/');
  await sam.until('/There is no lab yet/.test(document.body.innerText)');
  assert.equal(await sam.eval(`[...document.querySelectorAll('a[href^="/new"]')].length`), 0);
  assert.doesNotMatch(await sam.text(), /create/i);
  clean(sam);
});
