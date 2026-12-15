'use strict';
const test = require('node:test');
const assert = require('node:assert');
const M = require('../appsail/mirror-rules');

const site = new URL('https://site.example.com');

test('hosts: IP literals in any spelling, local names and bare names are refused', () => {
  for (const h of ['localhost', 'a.localhost', 'printer.local', 'x.internal', '127.0.0.1', '0x7f.1', '0x7f.0.0.1', '2130706433', '[::1]', '::1', '10.1.2.3', 'example', '', '12.34', '1.2.3.4.']) {
    assert.strictEqual(M.isBlockedHost(h), true, h);
  }
  for (const h of ['example.com', 'sub.example.co.uk', 'canva.com', '1e100.net', 'Example.COM.']) assert.strictEqual(M.isBlockedHost(h), false, h);
});

test('addresses: private, loopback, shared, link-local, multicast, ULA and hidden IPv4 are refused', () => {
  for (const a of ['0.0.0.0', '10.0.0.1', '127.0.0.1', '100.64.0.1', '100.127.255.255', '169.254.169.254', '172.16.0.1', '172.31.255.1', '192.168.1.1',
    '192.0.0.1', '198.18.0.1', '224.0.0.1', '255.255.255.255', '::', '::1', 'fd00::1', 'fc00::1', 'fe80::1', 'ff02::1', '::ffff:10.0.0.1',
    '::ffff:127.0.0.1', '::10.0.0.1', '64:ff9b::a00:1', '2002:0a00:0001::', '2001:db8::1', 'nonsense', '']) {
    assert.strictEqual(M.isBlockedAddress(a), true, a);
  }
  for (const a of ['8.8.8.8', '1.1.1.1', '100.63.255.255', '100.128.0.1', '172.15.0.1', '172.32.0.1', '192.169.0.1', '203.0.113.5', '2606:4700::1111', '::ffff:8.8.8.8', '2a00:1450::1']) {
    assert.strictEqual(M.isBlockedAddress(a), false, a);
  }
});

test('redirects stay on the same host (www. forgiven)', () => {
  const u = (s) => new URL(s);
  assert.ok(M.mayFollowRedirect(u('https://a.com/x'), u('https://www.a.com/y')));
  assert.ok(M.mayFollowRedirect(u('https://www.a.com/x'), u('http://a.com/y')));
  assert.ok(!M.mayFollowRedirect(u('https://a.com/x'), u('https://b.com/y')));
  assert.ok(!M.mayFollowRedirect(u('https://a.com/x'), u('ftp://a.com/y')));
});

test('normalizeLink: Google Slides becomes the embed player, others keep their address', () => {
  const g = M.normalizeLink('https://docs.google.com/presentation/d/AbC_123-x/edit#slide=id.p5');
  assert.strictEqual(g.url, 'https://docs.google.com/presentation/d/AbC_123-x/embed?start=false&loop=false&delayms=60000&slide=id.p5');
  assert.strictEqual(g.site, 'googleSlides');
  const pub = M.normalizeLink('docs.google.com/presentation/d/e/2PACX-1vQ/pub?start=true');
  assert.strictEqual(pub.url, 'https://docs.google.com/presentation/d/e/2PACX-1vQ/embed?start=false&loop=false&delayms=60000');
  assert.strictEqual(M.normalizeLink('https://docs.google.com/document/d/abc/edit').site, 'other');
  assert.strictEqual(M.normalizeLink('https://show.zoho.com/show/open/abc').site, 'zohoShow');
  assert.strictEqual(M.normalizeLink('https://show.zoho.in/show/publish/abc').site, 'zohoEmbed');
  assert.strictEqual(M.normalizeLink('https://contoso.sharepoint.com/:p:/s/x').site, 'powerPoint');
  assert.strictEqual(M.normalizeLink('1drv.ms/p/abc').site, 'powerPoint');
  assert.strictEqual(M.normalizeLink('canva.com/design/x').url, 'https://canva.com/design/x');
  assert.strictEqual(M.normalizeLink('not a link'), null);
  assert.strictEqual(M.normalizeLink('ftp://x.com/a'), null);
  assert.strictEqual(M.normalizeLink('localhost'), null);
  assert.strictEqual(M.normalizeLink(''), null);
});

test('framing: X-Frame-Options and frame-ancestors decide direct or mirror', () => {
  const p = M.PRESENTER_ORIGIN;
  assert.ok(M.framingAllowed(null, null, p));
  assert.ok(!M.framingAllowed('DENY', null, p));
  assert.ok(!M.framingAllowed('sameorigin', null, p));
  assert.ok(!M.framingAllowed('ALLOW-FROM https://greenroom.onslate.in', null, p));
  assert.ok(!M.framingAllowed(null, "default-src 'self'; frame-ancestors 'none'", p));
  assert.ok(!M.framingAllowed(null, "frame-ancestors 'self'", p));
  assert.ok(!M.framingAllowed(null, 'frame-ancestors https://other.com', p));
  assert.ok(M.framingAllowed(null, 'frame-ancestors *', p));
  assert.ok(M.framingAllowed(null, 'frame-ancestors https://greenroom.onslate.in', p));
  assert.ok(M.framingAllowed(null, "default-src 'self'", p));
  assert.strictEqual(M.frameMode(new URL('http://a.com/'), null, null), 'mirror');
  assert.strictEqual(M.frameMode(new URL('https://a.com/'), 'DENY', null), 'mirror');
  assert.strictEqual(M.frameMode(new URL('https://a.com/'), null, null), 'direct');
});

test('sign-in look: verdicts', () => {
  const v = (o) => M.signInVerdict({ finalHost: 'docs.google.com', finalPath: '/presentation/d/x/embed', body: '', ...o });
  assert.deepStrictEqual(v({ site: 'googleSlides', status: 200 }), { open: true });
  assert.deepStrictEqual(v({ site: 'googleSlides', status: 404 }), { blocked: 'google-private' });
  assert.deepStrictEqual(v({ site: 'googleSlides', status: 200, finalHost: 'accounts.google.com' }), { blocked: 'google-private' });
  assert.deepStrictEqual(v({ site: 'googleSlides', status: 200, body: 'Sorry, we can\u2019t access this content' }), { blocked: 'google-private' });
  assert.deepStrictEqual(v({ site: 'googleSlides', status: 500 }), { open: true });
  assert.deepStrictEqual(v({ site: 'googleSlides', status: 429 }), { open: true });
  assert.deepStrictEqual(v({ site: 'zohoShow', status: 403, finalHost: 'show.zoho.com' }), { blocked: 'zoho-private' });
  assert.deepStrictEqual(v({ site: 'zohoShow', status: 200, finalHost: 'accounts.zoho.com', finalPath: '/signin' }), { blocked: 'zoho-private' });
  assert.deepStrictEqual(v({ site: 'powerPoint', status: 302, finalHost: 'login.live.com' }), { blocked: 'powerpoint-private' });
  assert.deepStrictEqual(v({ site: 'other', status: 403 }), { open: true });
  assert.ok(M.mayFollowLook('googleSlides', 'accounts.google.com'));
  assert.ok(!M.mayFollowLook('googleSlides', 'evil.com'));
  assert.ok(!M.mayFollowLook('other', 'docs.google.com'));
});

test('enter target: only a path on this origin', () => {
  assert.strictEqual(M.enterTarget(''), '/');
  assert.strictEqual(M.enterTarget(null), '/');
  assert.strictEqual(M.enterTarget('/a/b?x=1#y'), '/a/b?x=1#y');
  for (const bad of ['//evil.com', 'https://evil.com', '/a\\b', 'a/b', '/x\r\nSet-Cookie: a=b', '/redir?u=http://x']) assert.strictEqual(M.enterTarget(bad), null, bad);
});

test('mirrorTarget keeps path, query and the pasted fragment', () => {
  assert.strictEqual(M.mirrorTarget(new URL('https://a.com/deck/1?x=2'), new URL('https://a.com/old#slide-3')), '/deck/1?x=2#slide-3');
  assert.strictEqual(M.mirrorTarget(new URL('https://a.com'), new URL('https://a.com')), '/');
});

test('cookie: set value and read back', () => {
  assert.match(M.setCookieValue('abc'), /^gr_mirror=abc; Path=\/m; HttpOnly; Secure; SameSite=None/);
  assert.strictEqual(M.cookieKey('a=1; gr_mirror=abc; b=2'), 'abc');
  assert.strictEqual(M.cookieKey('a=1'), null);
  assert.strictEqual(M.cookieKey(undefined), null);
  assert.strictEqual(M.enterPathAndQuery('k1', '/a b?c=1'), '/m/__enter?k=k1&to=%2Fa%20b%3Fc%3D1');
});

test('upstreamURL: always the session origin; anything that could leave it is refused', () => {
  assert.strictEqual(M.upstreamURL(site, '/a/b.css', '?v=1').href, 'https://site.example.com/a/b.css?v=1');
  assert.strictEqual(M.upstreamURL(site, '/').href, 'https://site.example.com/');
  for (const bad of ['//evil.com/x', 'a/b', '/a/../b', '/%2e%2e/b', '/a/..%2fb', '/a\\b', '/x%5Cy', '/https://evil.com', '/a%00b']) assert.strictEqual(M.upstreamURL(site, bad), null, bad);
  assert.strictEqual(M.upstreamURL(site, '/x', '?a\r\nb'), null);
  assert.strictEqual(M.upstreamURL(new URL('https://site.example.com:8443'), '/x').port, '8443');
});

test('rewriteLocation: same-site redirects go under /m, others are refused', () => {
  assert.strictEqual(M.rewriteLocation('/login?next=/', site), '/m/login?next=/');
  assert.strictEqual(M.rewriteLocation('https://site.example.com/a#b', site), '/m/a#b');
  assert.strictEqual(M.rewriteLocation('//site.example.com/a', site), '/m/a');
  assert.strictEqual(M.rewriteLocation('https://evil.com/a', site), null);
  assert.strictEqual(M.rewriteLocation('//evil.com/a', site), null);
  assert.strictEqual(M.rewriteLocation('', site), null);
  assert.strictEqual(M.rewriteLocation('/a\r\nX: y', site), null);
  assert.strictEqual(M.rewriteLocation('next', site), '/m/next');
});

test('rewriteHtml: root-relative references move under /m; others are left alone', () => {
  const html = '<link href="/a.css"><a href=\'/p?q=1\'>x</a><img src="//site.example.com/i.png" srcset="/s1.png 1x, /s2.png 2x">'
    + '<script src="https://cdn.other.com/x.js"></script><a href="relative/page">r</a><a href="#top">t</a><a href=/bare>b</a>'
    + '<form action="/go"></form><a href="//cdn.other.com/z">p</a><a href="/m/already">ok</a><div style="background:url(/bg.png)"></div>';
  const out = M.rewriteHtml(html, site);
  assert.ok(out.includes('href="/m/a.css"'));
  assert.ok(out.includes("href='/m/p?q=1'"));
  assert.ok(out.includes('src="/m/i.png"'));
  assert.ok(out.includes('srcset="/m/s1.png 1x, /m/s2.png 2x"'));
  assert.ok(out.includes('src="https://cdn.other.com/x.js"'));
  assert.ok(out.includes('href="relative/page"'));
  assert.ok(out.includes('href="#top"'));
  assert.ok(out.includes('href=/m/bare'));
  assert.ok(out.includes('action="/m/go"'));
  assert.ok(out.includes('href="//cdn.other.com/z"'));
  assert.ok(out.includes('href="/m/already"'));
  assert.ok(out.includes('url(/m/bg.png)'));
});

test('rewriteCss: url() and @import', () => {
  const css = '@import "/base.css"; a{background:url("/i/a.png")} b{background:url( \'/i/b.png\' )} c{background:url(data:image/png;base64,AAA)} d{background:url(//site.example.com/x.png)} e{background:url(https://other.com/y.png)} f{background:url(rel.png)}';
  const out = M.rewriteCss(css, site);
  assert.ok(out.includes('@import "/m/base.css"'));
  assert.ok(out.includes('url("/m/i/a.png")'));
  assert.ok(out.includes("url('/m/i/b.png')"));
  assert.ok(out.includes('url(data:image/png;base64,AAA)'));
  assert.ok(out.includes('url(/m/x.png)'));
  assert.ok(out.includes('url(https://other.com/y.png)'));
  assert.ok(out.includes('url(rel.png)'));
});

test('contentKind and responseHeaders: framing and cookie headers never pass', () => {
  assert.strictEqual(M.contentKind('text/html; charset=utf-8'), 'html');
  assert.strictEqual(M.contentKind('text/css'), 'css');
  assert.strictEqual(M.contentKind('image/png'), null);
  const h = M.responseHeaders({
    'content-type': 'text/html', 'x-frame-options': 'DENY', 'content-security-policy': "frame-ancestors 'none'", 'content-security-policy-report-only': 'x',
    'set-cookie': ['a=b'], 'strict-transport-security': 'max-age=1', 'content-length': '10', 'cache-control': 'public, max-age=9999999',
  });
  for (const k of ['x-frame-options', 'content-security-policy-report-only', 'set-cookie', 'strict-transport-security']) assert.strictEqual(h[k], undefined, k);
  assert.strictEqual(h['content-type'], 'text/html');
  assert.strictEqual(h['content-length'], '10');
  assert.match(h['cache-control'], /^private/);
  assert.strictEqual(h['content-security-policy'], 'frame-ancestors https://greenroom.onslate.in');
  assert.strictEqual(M.responseHeaders({ 'content-length': '10' }, { dropLength: true })['content-length'], undefined);
});

test('originOf keeps only scheme, host and port', () => {
  assert.strictEqual(M.originOf(new URL('https://u:p@a.com:8443/x?y#z')).href, 'https://a.com:8443/');
  assert.strictEqual(M.originOf(new URL('ftp://a.com/')), null);
});
