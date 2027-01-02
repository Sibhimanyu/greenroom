'use strict';
// A laptop joining, saying it is there and leaving (docs/specs/lab-admin.md LA5), and the code an admin types.
const test = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const { world, laptop, lab, joined, slot, must, ENV, linkFor } = require('./helpers-labs');
const { hostOf, parseKey, signedText, signatureOk } = require('../appsail/labs-rules');

test('join, the code, the yes on the laptop, here and leave', async () => {
  const w = await world();
  try {
    const place = await lab(w), l = laptop(w);
    const code = must(await l.join());
    assert.match(code.code, /^[0-9]{6}$/);
    assert.deepEqual([code.expires, code.time], [w.clock.now + 600000, w.clock.now]);
    assert.ok(!JSON.stringify(w.data('LabJoin')).includes(code.code), 'only a keyed hash is stored');
    assert.equal(must(await l.call('joined', { fingerprint: l.fingerprint })).state, 'waiting');
    assert.equal((await l.call('confirm', { fingerprint: l.fingerprint, yes: true })).status, 404, 'nobody has typed the code');

    const claim = must(await w.call('ada', 'POST', `/api/labs/${place}/laptops/claim`, { code: code.code }));
    assert.deepEqual([claim.state, claim.name, claim.os], ['claimed', 'Lins-ThinkPad', 'Windows 11']);
    assert.equal((await w.call('ada', 'POST', `/api/labs/${place}/laptops/claim`, { code: code.code })).status, 404, 'a code works once');
    let page = must(await w.call('ada', 'GET', `/api/labs/${place}/laptops`));
    assert.deepEqual([page.laptops.length, page.joining[0].state, page.joining[0].join], [0, 'claimed', claim.join]);
    assert.deepEqual(must(await l.call('joined', { fingerprint: l.fingerprint })), { state: 'claimed', lab: 'Design lab', time: w.clock.now });
    assert.equal(w.data('LabLaptop').length, 0, 'typing the code alone adds nothing');

    const id = must(await l.call('confirm', { fingerprint: l.fingerprint, yes: true })).laptop;
    assert.equal(must(await l.call('confirm', { fingerprint: l.fingerprint, yes: true })).laptop, id, 'the same yes again');
    assert.equal(w.data('LabLaptop').length, 1);
    page = must(await w.call('ada', 'GET', `/api/labs/${place}/laptops`));
    assert.deepEqual([page.laptops[0].join, page.laptops[0].online, page.laptops[0].state, page.joining.length], [claim.join, true, 'free', 0]);

    w.tick(4 * 60000);
    const list = () => w.call('grace', 'GET', '/api/labs').then((r) => must(r).labs[0].laptops[0]);
    assert.equal((await list()).state, 'not_ready', 'not seen for 3 minutes');
    assert.equal(must(await l.call('here', { laptop: id, version: '0.1.1' })).state, 'linked');
    assert.equal((await list()).state, 'free');
    assert.equal(w.data('LabLaptop')[0].version, '0.1.1');

    assert.equal(must(await l.call('leave', { laptop: id })).state, 'removed');
    assert.equal(must(await l.call('here', { laptop: id, version: '0.1.1' })).state, 'removed');
    assert.equal(must(await w.call('ada', 'GET', `/api/labs/${place}/laptops`)).laptops.length, 0);
    assert.equal((await w.call('ada', 'PATCH', `/api/labs/${place}/laptops/${id}`, { name: 'x' })).status, 404);
  } finally { await w.close(); }
});

test('a no on the laptop, a code that ran out, and a second join', async () => {
  const w = await world();
  try {
    const place = await lab(w), l = laptop(w), claim = (code) => w.call('ada', 'POST', `/api/labs/${place}/laptops/claim`, { code });
    const old = must(await l.join()).code, code = must(await l.join()).code;
    assert.equal(w.data('LabJoin').length, 1, 'a new join replaces the earlier code');
    if (old !== code) assert.equal((await claim(old)).status, 404);
    must(await claim(code));
    assert.equal(must(await l.call('confirm', { fingerprint: l.fingerprint, yes: false })).state, 'refused');
    assert.equal(must(await w.call('ada', 'GET', `/api/labs/${place}/laptops`)).joining[0].state, 'refused');
    assert.equal(must(await l.call('joined', { fingerprint: l.fingerprint })).state, 'expired');
    assert.equal((await l.call('confirm', { fingerprint: l.fingerprint, yes: true })).status, 404);

    const late = must(await l.join()).code;
    w.tick(10 * 60000 + 1);
    assert.equal((await claim(late)).status, 404);
    assert.equal(must(await l.call('joined', { fingerprint: l.fingerprint })).state, 'expired');
    assert.equal(w.data('LabLaptop').length, 0);
  } finally { await w.close(); }
});

test('only the laptop’s own signature, once, on time', async () => {
  const w = await world();
  try {
    const place = await lab(w), l = await joined(w, place, 'A'), other = laptop(w, 'B');
    const here = { laptop: l.id, version: '0.1.0' };
    const sent = l.sign('here', here);
    assert.equal((await l.post(sent)).status, 200);
    assert.deepEqual([(await l.post(sent)).status, (await l.post(sent)).body.code], [401, 'replay']);
    const code = async (r) => [r.status, r.body.code, typeof r.body.time];
    assert.deepEqual(await code(await l.call('here', here, { signer: other.privateKey })), [401, 'signature', 'number']);
    assert.deepEqual(await code(await l.call('here', here, { signed: '{}' })), [401, 'signature', 'number'], 'another body');
    assert.deepEqual(await code(await l.call('here', here, { host: 'other.example.com' })), [401, 'signature', 'number'], 'signed for another server');
    // The request's own Host header decides nothing.
    const elsewhere = l.sign('here', here, { host: new URL(w.base).host });
    assert.equal((await l.post(elsewhere)).status, 401);
    // Signed for one path, sent to another.
    const moved = l.sign('here', { laptop: l.id });
    assert.equal((await w.send('POST', '/api/labs/agent/leave', moved.headers, moved.text)).status, 401);
    assert.deepEqual(await code(await l.call('here', here, { time: w.clock.now - 5 * 60000 - 1 })), [401, 'clock', 'number']);
    assert.equal((await l.call('here', here, { time: w.clock.now + 5 * 60000 })).status, 200);
    assert.equal((await l.call('here', { laptop: 'f'.repeat(32) })).status, 404, 'an id that is not there changes nothing');
    assert.equal((await l.call('here', { ...here, pad: 'x'.repeat(9000) })).status, 400, 'at most 8 KB');
    assert.equal((await w.send('GET', '/api/labs/agent/here', {})).status, 405);
    assert.equal(w.data('LabLaptop')[0].state, 'linked');

    // join: the key in the body has to make the signature and match the fingerprint.
    assert.equal((await other.join({ fingerprint: l.fingerprint })).status, 400);
    assert.equal((await other.call('join', { key: l.key, fingerprint: l.fingerprint, name: 'x' })).status, 401);
    const rsa = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 }).publicKey.export({ format: 'der', type: 'spki' }).toString('base64');
    assert.equal((await other.join({ key: rsa })).status, 400);
    // A fingerprint that is joining answers nothing to somebody else's key.
    must(await other.join());
    assert.equal((await l.call('joined', { fingerprint: other.fingerprint })).status, 401);
    assert.equal((await l.call('confirm', { fingerprint: other.fingerprint, yes: true })).status, 401);
  } finally { await w.close(); }
});

test('wrong codes are limited for the person and for the address; only admins type them', async () => {
  const w = await world();
  try {
    const place = await lab(w), l = laptop(w);
    const code = must(await l.join()).code, wrong = code === '000000' ? '111111' : '000000';
    const claim = (who, c) => w.call(who, 'POST', `/api/labs/${place}/laptops/claim`, { code: c });
    assert.equal((await claim('grace', code)).status, 404, 'not an admin of this lab');
    assert.equal((await claim('ada', '12')).status, 400);
    for (let i = 0; i < 15; i++) assert.equal((await claim('ada', wrong)).status, 404);
    const blocked = await claim('ada', code);
    assert.deepEqual([blocked.status, blocked.body.code], [429, 'slow_down'], 'even the right one');
    w.tick(61000);
    assert.equal((await claim('ada', code)).status, 200);
  } finally { await w.close(); }
});

test('a laptop belongs to one lab; a removed one and a deleted lab tell the agent to forget', async () => {
  const w = await world();
  try {
    const one = await lab(w, 'One'), two = must(await w.call('grace', 'POST', '/api/labs', { name: 'Two', link: linkFor(w, 'grace') })).place;
    const l = await joined(w, one, 'Desk');
    must(await w.call('ada', 'POST', `/api/labs/${one}/schedule`, { email: 'sam@example.com', laptops: [l.id], days: [slot(w, 1)] }));
    const code = must(await l.join()).code;
    must(await w.call('grace', 'POST', `/api/labs/${two}/laptops/claim`, { code }));
    const next = must(await l.call('confirm', { fingerprint: l.fingerprint, yes: true })).laptop;
    assert.equal(must(await l.call('here', { laptop: l.id })).state, 'removed');
    assert.equal(w.data('LabBooking')[0].state, 'cancelled');
    assert.equal(must(await l.call('here', { laptop: next })).state, 'linked');

    must(await w.call('grace', 'DELETE', `/api/labs/${two}`, { name: 'Two' }));
    assert.equal(must(await l.call('here', { laptop: next })).state, 'removed');
    assert.equal((await w.call('grace', 'GET', `/api/labs/${two}/laptops`)).status, 404);

    const removed = await joined(w, one, 'Other');
    must(await w.call('ada', 'DELETE', `/api/labs/${one}/laptops/${removed.id}`, {}));
    assert.equal(must(await removed.call('here', { laptop: removed.id })).state, 'removed');
  } finally { await w.close(); }
});

test('LAB_ORIGIN not set: the agent gets 503, whatever Host it signed for', async () => {
  const w = await world({ env: { ...ENV, LAB_ORIGIN: '' } });
  try {
    const l = laptop(w);
    for (const [what, body] of [['join', { key: l.key, fingerprint: l.fingerprint, name: 'x' }], ['joined', { fingerprint: l.fingerprint }], ['here', { laptop: 'a'.repeat(32) }]]) {
      const r = await l.call(what, body, { host: new URL(w.base).host });
      assert.deepEqual([r.status, r.body.code], [503, 'not_ready'], what);
    }
    assert.equal(w.data('LabJoin').length, 0);
  } finally { await w.close(); }
});

test('the host that is signed: from LAB_ORIGIN, lower case, no port when it is the usual one', () => {
  for (const [origin, host] of [['https://Lab.Example.com:443/', 'lab.example.com'], ['https://lab.example.com:8443', 'lab.example.com:8443'], ['http://localhost:9000', 'localhost:9000'], ['lab.example.com', ''], ['', ''], [undefined, '']]) assert.equal(hostOf(origin), host, String(origin));
});

test('no secret to hash codes with: nothing can join', async () => {
  const w = await world({ env: { LAB_EMAIL_DOMAINS: 'example.com', LAB_ORIGIN: 'https://lab.example.com' } });
  try {
    const r = await laptop(w).join();
    assert.deepEqual([r.status, r.body.code], [503, 'not_ready']);
    assert.equal(w.data('LabJoin').length, 0);
  } finally { await w.close(); }
});

// The vector both sides check (a copy of Lab/Agent/tests/data/lab-signature.json): the Rust agent's text and DER signature, read here.
test('the agent’s shared test vector: the same key, fingerprint, signed text and signature', () => {
  const v = require('./data/lab-signature.json');
  const key = parseKey(v.public_key_spki);
  assert.equal(key.fingerprint, v.fingerprint);
  const parts = { host: hostOf('https://lab.example.com'), method: v.method, path: v.path, time: String(v.time), nonce: v.nonce, body: Buffer.from(v.body) };
  assert.equal(signedText(parts), v.signed_text);
  assert.equal(signatureOk(key.key, parts, v.signature), true);
  assert.equal(signatureOk(key.key, { ...parts, host: 'other.example.com' }, v.signature), false);
});
