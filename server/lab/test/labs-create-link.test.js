'use strict';
// LA11: a lab is created from a link only. Made for one address, once, 7 days. Made-up people of example.com.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { execFile } = require('node:child_process');
const { world, lab, must, emailOf, linkFor, ENV, KEY, DAY } = require('./helpers-labs');
const { makePermits } = require('../appsail/live-permit');

const SECRET = 'made-up-create-secret';
const NO = [403, { error: 'This link does not work. Ask for a new one.', code: 'link' }];
const make = (w, who, link, name = 'UX lab') => w.call(who, 'POST', '/api/labs', link === undefined ? { name } : { name, link });
const refused = async (r, why) => { const x = await r; assert.deepEqual([x.status, x.body], NO, why); };
const good = async (w, who, link) => must(await w.call(who, 'POST', '/api/labs/link', { link })).good;
const labs = (w) => w.data('LabPlace').length;
async function open(t, options = {}) {
  const w = await world({ ...options, env: { ...ENV, CREATE_LINK_SECRET: SECRET, ...options.env } });
  t.after(() => w.close());
  return w;
}

test('with a good link: one lab, once; the check says good until then', async (t) => {
  const w = await open(t);
  const link = linkFor(w, 'ada');
  assert.equal(await good(w, 'ada', link), true);
  assert.equal(labs(w), 0, 'the check changes nothing');
  const made = must(await make(w, 'ada', link));
  assert.equal(must(await w.call('ada', 'GET', '/api/labs')).labs[0].place, made.place);
  assert.equal(await good(w, 'ada', link), false);
  await refused(make(w, 'ada', link, 'Second'), 'used twice');
  assert.equal(labs(w), 1);
  // Also after the lab was deleted.
  must(await w.call('ada', 'DELETE', `/api/labs/${made.place}`, { name: 'UX lab' }));
  assert.equal(await good(w, 'ada', link), false);
  await refused(make(w, 'ada', link), 'after the lab was deleted');
});

test('no link, another person’s, an ended one, a changed one, and other things we sign: all the same answer', async (t) => {
  const w = await open(t);
  await refused(make(w, 'ada', undefined), 'no link');
  await refused(w.call('ada', 'POST', '/api/labs', {}), 'nothing at all: the link is looked at before the name');
  for (const link of ['', null, 5, 'x', 'a.b', 'a'.repeat(5000), ['x']]) await refused(make(w, 'ada', link), JSON.stringify(link).slice(0, 20));
  const hers = linkFor(w, 'grace');
  assert.equal(await good(w, 'ada', hers), false);
  await refused(make(w, 'ada', hers), 'another person’s');
  assert.equal(await good(w, 'grace', hers), true, 'still theirs');

  const link = linkFor(w, 'ada'), [head, sig] = link.split('.');
  const about = JSON.parse(Buffer.from(head, 'base64url').toString('utf8'));
  const forged = (more) => Buffer.from(JSON.stringify({ ...about, ...more })).toString('base64url') + '.' + sig;
  const changed = [forged({ email: emailOf('grace') }), forged({ ends: about.ends + DAY }), forged({ id: 'f'.repeat(32) }),
    head + '.' + (sig[9] === 'A' ? 'B' : 'A') + sig.slice(1, 9) + sig.slice(10), head + '.' + sig.slice(0, -8), head, head + '.' + sig + '.x'];
  for (const bad of changed) await refused(make(w, 'ada', bad), 'changed');
  await refused(make(w, 'grace', forged({ email: emailOf('grace') })), 'the address was changed');

  const permits = makePermits({ env: { LAB_PERMIT_KEY: KEY } });
  for (const kind of ['permit', 'mac', 'create']) await refused(make(w, 'ada', permits.sign(kind, about, w.clock.now)), 'a signed ' + kind);

  const other = require('node:crypto').generateKeyPairSync('ed25519').privateKey.export({ format: 'der', type: 'pkcs8' }).toString('base64');
  const elsewhere = require('../appsail/labs-links').makeLinks({ permits: makePermits({ env: { LAB_PERMIT_KEY: other } }) }).make(emailOf('ada'), w.clock.now).link;
  await refused(make(w, 'ada', elsewhere), 'another server’s key');

  w.tick(7 * DAY - 1000);
  assert.equal(await good(w, 'ada', link), true, 'a second before it ends');
  w.tick(2000);
  assert.equal(await good(w, 'ada', link), false);
  await refused(make(w, 'ada', link), 'ended');
  assert.equal(labs(w), 0);
});

test('used twice at once makes one lab, also on two servers', async (t) => {
  const w = await open(t);
  const one = linkFor(w, 'ada');
  const same = await Promise.all([make(w, 'ada', one, 'A'), make(w, 'ada', one, 'B'), make(w, 'ada', one, 'C')]);
  assert.deepEqual(same.map((r) => r.status).sort(), [200, 403, 403]);
  assert.equal(labs(w), 1);
  const b = await w.server();
  for (let i = 0; i < 2; i++) {
    const link = linkFor(w, i ? 'grace' : 'sam'), who = i ? 'grace' : 'sam';
    const two = await Promise.all([make(w, who, link, 'A'), b.call(who, 'POST', '/api/labs', { name: 'B', link })]);
    assert.deepEqual(two.map((r) => r.status).sort(), [200, 403]);
  }
  assert.equal(labs(w), 3);
  assert.equal(w.data('LabMember').length, 3);
});

test('a lab that could not be made leaves the link usable', async (t) => {
  const w = await open(t);
  const link = linkFor(w, 'ada');
  const ds = w.fake.ds, table = ds.table.bind(ds);
  ds.table = (name) => (name === 'LabMember' ? { insertRow: async () => { throw new Error('down'); } } : table(name));
  const real = console.error; console.error = () => {};
  try { assert.equal((await make(w, 'ada', link)).status, 503); } finally { console.error = real; ds.table = table; }
  assert.equal(labs(w), 0);
  must(await make(w, 'ada', link));
});

test('the internal route makes a link: the secret, our addresses only, and nothing logged', async (t) => {
  const w = await open(t);
  const ask = (body, headers = { 'x-create-secret': SECRET }, method = 'POST') => w.send(method, '/api/internal/lab-create-link', headers, method === 'GET' ? undefined : JSON.stringify(body));
  const said = [];
  const real = { log: console.log, warn: console.warn, error: console.error };
  for (const k of Object.keys(real)) console[k] = (...a) => said.push(a.join(' '));
  try {
    for (const r of [await ask({ email: emailOf('ada') }, {}), await ask({ email: emailOf('ada') }, { 'x-create-secret': 'no' }), await ask(undefined, { 'x-create-secret': SECRET }, 'GET')]) assert.deepEqual([r.status, r.body], [404, { error: 'not found' }]);
    for (const email of ['out@elsewhere.org', 'nobody', '', 5]) assert.equal((await ask({ email })).status, 400, String(email));
    const r = must(await ask({ email: 'ADA@example.com' }));
    const [page, link] = r.link.split('#');
    assert.equal(page, 'https://lab.example.com/new/');
    assert.equal(r.ends, w.clock.now + 7 * DAY);
    assert.equal(await good(w, 'ada', link), true);
    must(await make(w, 'ada', link));
    await refused(make(w, 'ada', link), 'used');
    assert.ok(!said.join('\n').includes(link.slice(0, 20)) && !said.join('\n').includes('ada@'), 'neither the link nor the address is logged');
  } finally { Object.assign(console, real); }

  const off = await open(t, { env: { CREATE_LINK_SECRET: '' } });
  assert.equal((await off.send('POST', '/api/internal/lab-create-link', { 'x-create-secret': '' }, '{}')).status, 404, 'unset: off');
  for (const env of [{ LAB_PERMIT_KEY: '' }, { LAB_ORIGIN: '' }]) {
    const no = await open(t, { env });
    const real2 = console.warn; console.warn = () => {};
    try { assert.equal((await no.send('POST', '/api/internal/lab-create-link', { 'x-create-secret': SECRET }, JSON.stringify({ email: emailOf('ada') }))).status, 503); } finally { console.warn = real2; }
  }
});

test('create-link.sh prints only the link, and never the secret', async (t) => {
  const env = { ...ENV, CREATE_LINK_SECRET: SECRET };
  const w = await world({ env });
  t.after(() => w.close());
  env.LAB_ORIGIN = w.base;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'grlab-env-'));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const file = path.join(dir, 'dev.env');
  fs.writeFileSync(file, `LAB_ORIGIN=${w.base}\nCREATE_LINK_SECRET="${SECRET}"\n`);
  const run = (args, envFile = file) => new Promise((done) => execFile('/bin/bash', [path.join(__dirname, '../create-link.sh'), ...args], { env: { ...process.env, LAB_DEV_ENV: envFile } },
    (error, stdout, stderr) => done({ code: error ? error.code : 0, stdout, stderr })));
  const r = await run([emailOf('ada')]);
  assert.equal(r.code, 0, r.stderr);
  assert.match(r.stdout, new RegExp('^' + w.base + '/new/#[\\w-]+\\.[\\w-]+\\n$'));
  assert.equal(r.stderr, '');
  assert.equal(await good(w, 'ada', r.stdout.trim().split('#')[1]), true);
  for (const bad of [await run(['out@elsewhere.org']), await run([]), await run([emailOf('ada')], path.join(dir, 'none'))]) {
    assert.notEqual(bad.code, 0);
    assert.equal(bad.stdout, '');
    assert.ok(!bad.stderr.includes(SECRET));
  }
  // The secret is not sent in the clear to another computer.
  fs.writeFileSync(file, `LAB_ORIGIN=http://lab.example.com\nCREATE_LINK_SECRET=${SECRET}\n`);
  const clear = await run([emailOf('ada')]);
  assert.notEqual(clear.code, 0);
  assert.match(clear.stderr, /https/);
});

test('nothing but the page of the three steps has a way to create a lab', () => {
  const web = path.join(__dirname, '../web');
  const files = fs.readdirSync(web, { recursive: true }).filter((f) => /\.(js|html)$/.test(f) && !/^new[/\\]/.test(f));
  assert.ok(files.length > 20);
  for (const f of files) {
    const text = fs.readFileSync(path.join(web, f), 'utf8');
    const found = /["'`]\/new(?:[/"'`?#])|\bCreate (?:a |one|your )|Create (?:a )?lab|Make a lab/i.exec(text);
    assert.equal(found && found[0], null, f);
  }
});
