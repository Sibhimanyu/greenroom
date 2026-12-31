'use strict';
// appsail/sealing.js: the one module that encrypts, signs and compares. The VECTORS below were produced by the code BEFORE the
// three copies were merged (fixed key material, fixed IV bytes of 7, fixed clock). They must keep opening: tokens already stored in the
// database and tickets already handed out depend on the exact derived keys and wire formats.
const test = require('node:test');
const assert = require('node:assert/strict');
const S = require('../appsail/sealing');
const W = require('../appsail/workdrive-rules');
const P = require('../appsail/packages-rules');
const C = require('../appsail/connections-rules');

const ENV_W = { WORKDRIVE_TOKEN_KEY: 'test-material-for-vectors' };
const ENV_C = { CONNECTIONS_KEY: Buffer.alloc(32, 9).toString('base64') };
const NOW = 1_700_000_000_000;
const fixed = (n) => Buffer.alloc(n, 7);
const V = {
  token: 'v1.BwcHBwcHBwcHBwcH.18zgFVHMfNOB0ycRuBvO2w.iKe6yr-nlghjJTcw7m3WIHeOwVNm7A',
  ticket: 'dXNlci00Mg.1700000600000.BwcHBwcHBwcH.O4H4tAdY5bqfqntV7AbS1VBzz_Cx1pmQBIE4Wh_wNx0',
  preview: 'eyJzIjoic2VzczEiLCJmIjoiZmlsZWlkIiwiayI6InYiLCJ1IjoidTkiLCJlIjoiYUBiLmNvIiwieCI6MTcwMDAwMzYwMDAwMH0.uy3qyx6TkqoMD6mDc4MyrTHnkuPYrc7LuZcHfmAwqZ0',
  thumb: 'eyJzIjoic2VzczEiLCJmIjoiZmlsZWlkIiwiayI6InAiLCJ1IjoidTkiLCJlIjoiYUBiLmNvIiwieCI6MTcwMDAwNjQwMDAwMH0.Lds5m37woQ409tpiejejDkCNikl0dTz3Xgngv0qjPog',
  vault: 'v1.BwcHBwcHBwcHBwcH.5Fvb3fbA14nvfIBF1pcu-Q.myVMyQHYTL0y7ZOxpBQ93PCRbJ4xUGR8qMbyIoERxzHcGBfDBV99',
};
const CLAIMS = { s: 'sess1', f: 'fileid', k: 'v', u: 'u9', e: 'a@b.co' };

test('old vectors: a WorkDrive refresh token sealed by the old code still opens, and sealing again gives the same bytes', () => {
  assert.equal(W.decryptToken(V.token, ENV_W), '1000.refresh-token-xyz');
  assert.equal(W.encryptToken('1000.refresh-token-xyz', ENV_W, fixed), V.token);
  assert.equal(W.decryptToken(V.token, { WORKDRIVE_TOKEN_KEY: 'other' }), null);
});
test('old vectors: a connect ticket from the old code still verifies (and expires at its time)', () => {
  assert.equal(W.verifyTicket(V.ticket, ENV_W, NOW), 'user-42');
  assert.equal(W.verifyTicket(V.ticket, ENV_W, NOW + 10 * 60 * 1000), null);
  assert.equal(W.signTicket('user-42', ENV_W, NOW, fixed), V.ticket);
});
test('old vectors: preview and thumbnail addresses from the old code still verify, with the same claims', () => {
  assert.deepEqual(P.verifyPreview(V.preview, ENV_W, NOW), { ...CLAIMS, x: NOW + 3600000 });
  assert.deepEqual(P.verifyPreview(V.thumb, ENV_W, NOW), { ...CLAIMS, k: 'p', x: 1_700_006_400_000 });
  assert.equal(P.signPreview(CLAIMS, ENV_W, NOW), V.preview);
  assert.equal(P.signPreview({ ...CLAIMS, k: 'p' }, ENV_W, NOW, true), V.thumb);
  assert.equal(P.verifyPreview(V.preview, ENV_W, NOW + 3600000), null);
});
test('old vectors: a Connections vault blob from the old code still opens, bound to its user and service', () => {
  assert.deepEqual(C.decryptFields(V.vault, 'u1', 'zoom', ENV_C), { clientId: 'abc', clientSecret: 'shh' });
  assert.equal(C.decryptFields(V.vault, 'u2', 'zoom', ENV_C), null);
  assert.equal(C.decryptFields(V.vault, 'u1', 'youtube', ENV_C), null);
  assert.equal(C.encryptFields({ clientId: 'abc', clientSecret: 'shh' }, 'u1', 'zoom', ENV_C, fixed), V.vault);
});

test('keyFrom: no material gives no key; the same inputs give the same 32 bytes; salt and label both matter', () => {
  assert.equal(S.keyFrom('', 's', 'l'), null);
  assert.equal(S.keyFrom(undefined, 's', 'l'), null);
  const k = S.keyFrom('m', 's', 'l');
  assert.equal(k.length, 32);
  assert.deepEqual(k, S.keyFrom(Buffer.from('m'), 's', 'l'));
  assert.notDeepEqual(k, S.keyFrom('m', 's2', 'l'));
  assert.notDeepEqual(k, S.keyFrom('m', 's', 'l2'));
});
test('box: round trip; aad must match; tampering, wrong key, junk and no key all give null', () => {
  const b = S.box(S.keyFrom('m', 's', 'l'));
  const blob = b.seal('héllo');
  assert.match(blob, /^v1\.[\w-]+\.[\w-]+\.[\w-]+$/);
  assert.equal(b.open(blob), 'héllo');
  assert.notEqual(b.seal('héllo'), blob);                     // a fresh IV each time
  const bound = b.seal('x', 'u1|zoom');
  assert.equal(b.open(bound, 'u1|zoom'), 'x');
  assert.equal(b.open(bound, 'u2|zoom'), null);
  assert.equal(b.open(bound), null);
  const parts = blob.split('.'); parts[3] = (parts[3][0] === 'A' ? 'B' : 'A') + parts[3].slice(1);   // always a real change
  assert.equal(b.open(parts.join('.')), null);
  assert.equal(b.open('v2.a.b.c'), null);
  assert.equal(b.open(null), null);
  assert.equal(S.box(S.keyFrom('other', 's', 'l')).open(blob), null);
  assert.equal(S.box(null).seal('x'), null);
  assert.equal(S.box(null).open(blob), null);
});
test('signer: tickets (a string subject) and claims (an object subject) both round trip, expire, and refuse a bad mac', () => {
  const g = S.signer(S.keyFrom('m', 's', 'l'));
  const t = g.sign('user-1', NOW + 1000, fixed);
  assert.equal(t.split('.').length, 4);
  assert.equal(g.verify(t, NOW), 'user-1');
  assert.equal(g.verify(t, NOW + 1000), null);
  const c = g.sign({ a: 1 }, NOW + 1000);
  assert.equal(c.split('.').length, 2);
  assert.deepEqual(g.verify(c, NOW), { a: 1, x: NOW + 1000 });
  assert.equal(g.verify(c, NOW + 1000), null);
  assert.equal(g.verify(t.slice(0, -2) + 'AA', NOW), null);
  assert.equal(g.verify('a.b.c', NOW), null);
  assert.equal(g.verify(undefined, NOW), null);
  assert.equal(S.signer(S.keyFrom('other', 's', 'l')).verify(c, NOW), null);
  assert.equal(S.signer(null).sign('u', NOW + 1), null);
  assert.equal(S.signer(null).verify(t, NOW), null);
});
test('safeEqual: equal strings, different lengths, different content, non-strings', () => {
  assert.equal(S.safeEqual('abc', 'abc'), true);
  assert.equal(S.safeEqual('abc', 'abd'), false);
  assert.equal(S.safeEqual('abc', 'abcd'), false);
  assert.equal(S.safeEqual(12, '12'), true);
  assert.equal(S.sameHash, S.safeEqual);
});
