'use strict';
// The web sign-in helpers (server/short-link/site/shared/signin.js), the /app/ pages' headers, and the page rules for the sign-in step.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const S = require('../../short-link/site/shared/signin.js');
const R = require('../../short-link/site/cohost/rules.js');
const A = require('../appsail/cohost-rules.js');
const SR = require('../appsail/static-rules.js');

const SITE = path.join(__dirname, '..', '..', 'short-link', 'site');

test('safeNext keeps only paths on this site', () => {
  assert.strictEqual(S.safeNext('/cohost/#205236'), '/cohost/#205236');
  assert.strictEqual(S.safeNext('/app/?x=1'), '/app/?x=1');
  assert.strictEqual(S.safeNext('/ask/#483920'), '/ask/#483920');
  for (const bad of [undefined, null, '', 5, 'https://evil.example/', 'http://evil.example', '//evil.example', '/\\evil.example', '/\\\\evil', 'javascript:alert(1)', 'cohost/', '/a\nb', '/a\u0000b', '/' + 'x'.repeat(600), ' /app/']) {
    assert.strictEqual(S.safeNext(bad), '/app/', JSON.stringify(bad));
  }
  assert.strictEqual(S.safeNext('/%2F%2Fevil.example'), '/%2F%2Fevil.example', 'an encoded slash is still a path on this site');
});

test('the sign-in address and the Catalyst form config carry next, and use our stylesheet', () => {
  assert.strictEqual(S.signinUrl('/cohost/#205236'), '/app/signin/?next=%2Fcohost%2F%23205236');
  assert.strictEqual(S.signinUrl('https://evil.example'), '/app/signin/?next=%2Fapp%2F');
  const c = S.config('/cohost/#205236');
  assert.strictEqual(c.signin_providers_only, true);
  assert.strictEqual(c.css_url, '/css/embeddediframe.css');
  assert.strictEqual(c.service_url, '/app/index.html?next=%2Fcohost%2F%23205236');
  assert.ok(fs.existsSync(path.join(SITE, 'css', 'embeddediframe.css')), 'the stylesheet the config names exists');
  assert.strictEqual(S.config('//evil.example').service_url, '/app/index.html?next=%2Fapp%2F');
});

test('the landing words', () => {
  assert.strictEqual(S.signedInAs({ signedIn: true, name: 'Ada L', email: 'ada@x.org' }), 'Signed in as Ada L (ada@x.org)');
  assert.strictEqual(S.signedInAs({ signedIn: true, email: 'ada@x.org' }), 'Signed in as ada@x.org');
  assert.strictEqual(S.signedInAs({ signedIn: true }), 'Signed in as you');
  assert.strictEqual(S.signedInAs({ signedIn: false }), '');
});

test('the /app/ pages are served with a strict CSP; other pages are not', () => {
  const h = SR.extraHeaders('app/signin/index.html')['Content-Security-Policy'];
  assert.ok(h);
  assert.match(h, /default-src 'none'/);
  assert.match(h, /script-src 'self' https:\/\/static\.zohocdn\.com https:\/\/www\.youtube\.com https:\/\/heresay-sibhi\.web\.app(;|$)/);   // + Heresay, the Report button
  assert.doesNotMatch(h, /script-src[^;]*unsafe-(inline|eval)/);
  assert.match(h, /frame-ancestors 'none'/);
  assert.match(h, /frame-src 'self' [^;]*zoho/);
  assert.deepStrictEqual(SR.extraHeaders('cohost/index.html'), {});
  assert.deepStrictEqual(SR.extraHeaders('app'), {});
  assert.deepStrictEqual(SR.resolve('/app'), { redirect: '/app/', status: 301 });
  assert.deepStrictEqual(SR.resolve('/app/signin'), { redirect: '/app/signin/', status: 301 });
  assert.deepStrictEqual(SR.resolve('/app/signin/'), { file: 'app/signin/index.html', type: SR.TYPES.html });
  assert.deepStrictEqual(SR.resolve('/css/embeddediframe.css'), { file: 'css/embeddediframe.css', type: SR.TYPES.css });
});

test('the /app/ pages load only scripts the CSP allows (no inline script, no inline handler, only same-origin files)', () => {
  for (const f of ['app/index.html', 'app/signin/index.html', 'app/sessions/index.html', 'app/shared/index.html', 'app/account/index.html', 'app/session/index.html', 'app/link/index.html']) {
    const html = fs.readFileSync(path.join(SITE, f), 'utf8');
    assert.doesNotMatch(html, /<script(?![^>]*\ssrc=)/i, f + ' has an inline script');
    assert.doesNotMatch(html, /\son[a-z]+\s*=/i, f + ' has an inline handler');
    // Same-origin files only, plus the one Heresay tag (the Report button), whose host the CSP names.
    for (const m of html.matchAll(/<script[^>]*\ssrc="([^"]+)"/gi)) assert.ok(m[1].startsWith('/') || m[1] === 'https://heresay-sibhi.web.app/sdk/v1.js', m[1]);
    for (const m of html.matchAll(/<script[^>]*\ssrc="(\/[^"?]+)/gi)) assert.ok(fs.existsSync(path.join(SITE, m[1])), m[1] + ' exists');
  }
});

test('the page and the server agree on the sign-in words and code', () => {
  assert.strictEqual(R.NEEDS_SIGNIN, A.NEEDS_SIGNIN);
  assert.strictEqual(R.SIGNIN_CODE, A.SIGNIN_CODE);
});

test('page rules: only an operator who is known to be signed out is asked', () => {
  assert.strictEqual(R.needsSignIn('operator', false), true);
  assert.strictEqual(R.needsSignIn('operator', true), false);
  assert.strictEqual(R.needsSignIn('operator', null), false, 'unknown yet: the server still refuses, and the page asks then');
  assert.strictEqual(R.needsSignIn('moderator', false), false);
  assert.strictEqual(R.needsSignIn('host', false), false);
  assert.strictEqual(R.isSigninRefusal(403, { error: A.NEEDS_SIGNIN, code: A.SIGNIN_CODE }), true);
  assert.strictEqual(R.isSigninRefusal(403, { error: A.NEEDS_OPERATOR }), false);
  assert.strictEqual(R.isSigninRefusal(401, { code: A.SIGNIN_CODE }), false);
  assert.strictEqual(R.isSigninRefusal(403, null), false);
});

test('a presenter invite join answer is kept the way /present/ keeps an allowed knock, and carries on in this tab', () => {
  const mem = {}; const st = { setItem: (k, v) => { mem[k] = v; } };
  assert.strictEqual(S.savePresenter(st, { presenterCode: '205236', presenterToken: 'tok', path: '/present/' }), '/present/');
  assert.deepStrictEqual(JSON.parse(mem['gr.ptoken']), { code: '205236', token: 'tok' });
  assert.strictEqual(mem['gr.intab'], '1');
});
