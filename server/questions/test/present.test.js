'use strict';
// The presenter page's pure parts (server/short-link/site/present/rules.js and unzip.js), run under node.
const test = require('node:test');
const assert = require('node:assert');
const zlib = require('node:zlib');
const Rules = require('../../short-link/site/present/rules.js');
const U = require('../../short-link/site/present/unzip.js');

test('rules: links, like the Mac page', () => {
  const g = Rules.normalizeLink('https://docs.google.com/presentation/d/AbC123/edit#slide=id.p2');
  assert.strictEqual(g.url, 'https://docs.google.com/presentation/d/AbC123/embed?start=false&loop=false&delayms=60000&slide=id.p2');
  assert.strictEqual(g.site, 'googleSlides'); assert.ok(g.look && !g.probe);
  assert.strictEqual(Rules.normalizeLink('show.zoho.in/show/publish/x').site, 'zohoEmbed');
  assert.strictEqual(Rules.normalizeLink('https://show.zoho.com/show/open/x').site, 'zohoShow');
  assert.strictEqual(Rules.normalizeLink('https://x.sharepoint.com/p').site, 'powerPoint');
  const o = Rules.normalizeLink('canva.com/design/1'); assert.ok(o.probe && o.site === 'other' && o.url === 'https://canva.com/design/1');
  assert.strictEqual(Rules.normalizeLink('a b'), null);
  assert.strictEqual(Rules.normalizeLink('mailto:a@b.c'), null);
  assert.strictEqual(Rules.normalizeLink('localhost'), null);
});

test('rules: sandbox words per site, and none of allow-same-origin for a single html deck', () => {
  assert.match(Rules.frameSandbox('googleSlides'), /allow-storage-access-by-user-activation/);
  assert.match(Rules.frameAllow('googleSlides'), /storage-access/);
  assert.doesNotMatch(Rules.frameSandbox('other'), /storage-access/);
  assert.doesNotMatch(Rules.frameAllow('other'), /storage-access/);
  assert.match(Rules.frameSandbox('other'), /allow-same-origin/);
  assert.doesNotMatch(Rules.frameSandbox('deckFile'), /allow-same-origin/);
});

test('rules: keys, taps, swipes, slide clamp, width', () => {
  assert.strictEqual(Rules.keyStep('ArrowRight'), 1); assert.strictEqual(Rules.keyStep('ArrowLeft'), -1);
  assert.strictEqual(Rules.keyStep(' ', false), 1); assert.strictEqual(Rules.keyStep(' ', true), -1);
  assert.strictEqual(Rules.keyStep('x'), 0);
  assert.strictEqual(Rules.tapStep(10, 300), -1); assert.strictEqual(Rules.tapStep(250, 300), 1);
  assert.strictEqual(Rules.swipeStep(-80, 10), 1); assert.strictEqual(Rules.swipeStep(80, 10), -1);
  assert.strictEqual(Rules.swipeStep(30, 0), 0); assert.strictEqual(Rules.swipeStep(60, 60), 0);
  assert.strictEqual(Rules.clampSlide(0, -1, 5), 0); assert.strictEqual(Rules.clampSlide(4, 1, 5), 4); assert.strictEqual(Rules.clampSlide(2, 1, 5), 3);
  assert.strictEqual(Rules.clampSlide(2, 1, 0), 0);
  assert.strictEqual(Rules.slideWidth(1280, 2), 2560); assert.strictEqual(Rules.slideWidth(100, 1), 200); assert.strictEqual(Rules.slideWidth(3000, 2), 4096);
});

test('rules: help cards, browsers, codes, bye, chunks, scale', () => {
  assert.match(Rules.blockCard('google-private', 'safari').browserStep, /^Safari/);
  assert.match(Rules.blockCard('google-private', 'weird').browserStep, /Allow cookies/);
  assert.strictEqual(Rules.blockCard('zoho-private', 'chrome').browserStep, '');
  assert.strictEqual(Rules.blockCard('nope', 'chrome'), null);
  assert.strictEqual(Rules.browserOf('Mozilla/5.0 Chrome/120 Safari/537 Edg/120'), 'edge');
  assert.strictEqual(Rules.browserOf('Mozilla/5.0 Version/17 Safari/605'), 'safari');
  assert.strictEqual(Rules.cleanCode(' pat-pa9 '), 'PATPA9');
  assert.strictEqual(Rules.cleanCode('abcdefghij'), 'ABCDEF');
  assert.ok(Rules.isCode('PATPA9')); assert.ok(!Rules.isCode('PATPA0')); assert.ok(!Rules.isCode('PAT'));
  assert.deepStrictEqual([0, 1, 2, 3, 4, 9].map(Rules.backoff), [500, 1000, 2000, 4000, 5000, 5000]);
  assert.ok(Rules.isLost('failed') && Rules.isLost('disconnected') && !Rules.isLost('connecting') && !Rules.isLost('connected'));
  assert.match(Rules.byeAction({ reason: 'replaced' }).message, /Another presenter/);
  assert.match(Rules.byeAction({ reason: 'rotated' }).message, /new session/);
  assert.match(Rules.byeAction({}).message, /ended/);
  assert.strictEqual(Rules.cleanName('  Priya \n  Raman '), 'Priya Raman');
  assert.strictEqual(Rules.cleanName('x'.repeat(60)), 'x'.repeat(40));
  assert.strictEqual(Rules.cleanName(null), '');
  assert.strictEqual(Rules.knockView('pending').again, false);
  assert.match(Rules.knockView('pending').title, /Waiting for the host to let you in/);
  assert.deepStrictEqual(Rules.knockView('declined'), { title: 'The host didn\u2019t let you in.', again: true });
  assert.match(Rules.knockView('expired').title, /No answer from the host\. Try again/);
  assert.deepStrictEqual(Rules.chunks(40000, 16384), [[0, 16384], [16384, 32768], [32768, 40000]]);
  assert.deepStrictEqual(Rules.chunks(0, 16384), []);
  assert.strictEqual(Rules.scaleDown(3840, 2160), 2); assert.strictEqual(Rules.scaleDown(1280, 720), 1); assert.strictEqual(Rules.scaleDown(0, 0), 1);
});

test('rules: sharp text, full-size capture and the stats message', () => {
  for (const o of [Rules.ownTabOptions(), Rules.screenOptions(), Rules.thisTabOptions('chrome'), Rules.thisTabOptions('safari')]) {
    assert.deepStrictEqual(o.video.width, { ideal: 1920, max: 1920 });
    assert.deepStrictEqual(o.video.height, { ideal: 1080, max: 1080 });
  }
  assert.strictEqual(Rules.CONTENT_HINT, 'text');
  assert.strictEqual(Rules.DEGRADATION, 'maintain-resolution');
  const m = Rules.statsMessage({ frameWidth: 1280, frameHeight: 720, framesPerSecond: 11.6, qualityLimitationReason: 'bandwidth', bytesSent: 1250000, targetBitrate: 2000000, encoderImplementation: 'VideoToolbox' }, { bytesSent: 0 }, 5, 1.5);
  assert.deepStrictEqual(m, { type: 'stats', w: 1280, h: 720, fps: 12, limit: 'bandwidth', limits: {}, target: 2000, kbps: 2000, encoder: 'VideoToolbox', scale: 1.5 });
  assert.strictEqual(Rules.statsMessage(null, null, 5, 1), null);
});

test('rules S13: connecting views', () => {
  assert.strictEqual(Rules.connectView('connecting').busy, true);
  assert.strictEqual(Rules.connectView('reconnecting').busy, true);
  assert.deepStrictEqual([Rules.connectView('live').title, Rules.connectView('live').busy, Rules.connectView('live').again], ['Connected', false, false]);
  const p = Rules.connectView('problem'); assert.ok(p.again && !p.busy); assert.match(p.line, /same Wi-Fi/);
  assert.strictEqual(Rules.connectView('connecting').title, 'Connecting to the Mac\u2026');
  assert.strictEqual(Rules.connectView('connecting').line, '');
  assert.strictEqual(Rules.stepStates, undefined);   // the step timeline is gone (S13.6)
});

test('rules S13: what Stop keeps, and what Start says', () => {
  assert.strictEqual(Rules.savedAfterStop(null, null, 0, 0, null), null);
  const pdf = Rules.savedAfterStop('pdf', { name: 'talk.pdf' }, 12, 4, null);
  assert.deepStrictEqual(pdf, { kind: 'pdf', name: 'talk.pdf', count: 12, at: 4 });
  const v = Rules.resumeView(pdf, true);
  assert.strictEqual(v.title, 'Presentation stopped'); assert.match(v.detail, /talk\.pdf . slide 5 of 12/); assert.strictEqual(v.action, 'Start from slide 5');
  const link = Rules.savedAfterStop('link', null, 0, 0, { original: 'https://www.canva.com/design/1', url: 'https://www.canva.com/design/1' });
  assert.strictEqual(link.kind, 'link'); assert.strictEqual(link.host, 'canva.com');
  assert.strictEqual(Rules.savedAfterStop('tab', null, 0, 0, { original: 'https://docs.google.com/presentation/d/x/edit', tab: true }).host, 'docs.google.com');
  assert.strictEqual(Rules.savedAfterStop('link', null, 0, 0, { deckSrc: 'blob:x', label: 'deck.html' }).host, 'deck.html');
  assert.strictEqual(Rules.resumeView(link, true).action, 'Present it again');
  assert.strictEqual(Rules.resumeView(null, false), null);
  assert.strictEqual(Rules.resumeView(null, true).action, '');
  assert.strictEqual(Rules.resumeView(Rules.savedAfterStop('pdf', { name: '' }, 3, 99, null), false).detail, 'Your deck \u00b7 slide 3 of 3');
  assert.deepStrictEqual(Rules.STOP_STEPS, ['tell-mac', 'end-capture', 'leave-fullscreen', 'back-to-choose']);
});

test('rules S13: private decks present from their own tab', () => {
  assert.strictEqual(Rules.offersOwnTab({ mode: 'blocked', reason: 'google-private' }), true);
  assert.strictEqual(Rules.offersOwnTab({ mode: 'direct' }), false);
  assert.strictEqual(Rules.offersOwnTab(null), false);
  const o = Rules.ownTabOptions();
  assert.strictEqual(o.video.displaySurface, 'browser'); assert.strictEqual(o.selfBrowserSurface, 'exclude'); assert.strictEqual(o.surfaceSwitching, 'include'); assert.strictEqual(o.audio, false);
  assert.strictEqual(Rules.thisTabOptions().preferCurrentTab, true);
  assert.strictEqual(Rules.hostOf('https://www.example.com/a?b'), 'example.com'); assert.strictEqual(Rules.hostOf('nope'), '');
});

// A minimal zip writer for the tests: stored or deflated entries, optional unix mode.
function crc32(b) { let c, crc = ~0; for (const x of b) { c = (crc ^ x) & 0xff; for (let k = 0; k < 8; k++) c = c & 1 ? (c >>> 1) ^ 0xedb88320 : c >>> 1; crc = (crc >>> 8) ^ c; } return ~crc >>> 0; }
function makeZip(entries) {
  const parts = [], central = []; let offset = 0;
  for (const e of entries) {
    const name = Buffer.from(e.name), raw = Buffer.from(e.data || ''), deflate = e.method !== 0 && !e.dir;
    const body = deflate ? zlib.deflateRawSync(raw) : raw;
    const lh = Buffer.alloc(30); lh.writeUInt32LE(0x04034b50, 0); lh.writeUInt16LE(20, 4); lh.writeUInt16LE(deflate ? 8 : 0, 8);
    lh.writeUInt32LE(crc32(raw), 14); lh.writeUInt32LE(body.length, 18); lh.writeUInt32LE(raw.length, 22); lh.writeUInt16LE(name.length, 26);
    parts.push(lh, name, body);
    const ch = Buffer.alloc(46); ch.writeUInt32LE(0x02014b50, 0); ch.writeUInt16LE(20, 4); ch.writeUInt16LE(20, 6); ch.writeUInt16LE(e.flags || 0, 8); ch.writeUInt16LE(deflate ? 8 : 0, 10);
    ch.writeUInt32LE(crc32(raw), 16); ch.writeUInt32LE(body.length, 20); ch.writeUInt32LE(raw.length, 24); ch.writeUInt16LE(name.length, 28);
    ch.writeUInt32LE(e.mode ? (e.mode << 16) >>> 0 : 0, 38); ch.writeUInt32LE(offset, 42);
    central.push(ch, name);
    offset += 30 + name.length + body.length;
  }
  const cd = Buffer.concat(central);
  const end = Buffer.alloc(22); end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(cd.length, 12); end.writeUInt32LE(offset, 16);
  return new Uint8Array(Buffer.concat([...parts, cd, end]));
}

test('unzip: lists, inflates and stores; skips macOS junk; finds the entry page', async () => {
  const zip = makeZip([
    { name: 'deck/', dir: true }, { name: 'deck/index.html', data: '<h1>hi</h1>'.repeat(50) }, { name: 'deck/css/a.css', data: 'a{}', method: 0 },
    { name: '__MACOSX/deck/._index.html', data: 'x' }, { name: 'deck/.DS_Store', data: 'x' },
  ]);
  const list = U.list(zip);
  assert.deepStrictEqual(list.map((e) => e.name), ['deck', 'deck/index.html', 'deck/css/a.css']);
  assert.deepStrictEqual(list.filter((e) => e.dir).map((e) => e.name), ['deck']);
  const idx = list.find((e) => e.name === 'deck/index.html');
  assert.strictEqual(Buffer.from(await U.read(zip, idx)).toString(), '<h1>hi</h1>'.repeat(50));
  assert.strictEqual(Buffer.from(await U.read(zip, list.find((e) => e.name === 'deck/css/a.css'))).toString(), 'a{}');
  assert.strictEqual(U.commonRoot(list.filter((e) => !e.dir).map((e) => e.name)), 'deck/');
  assert.strictEqual(U.entryPage(['deck/index.html', 'deck/a/b.html']), 'deck/index.html');
  assert.strictEqual(U.entryPage(['a/b/x.html', 'y.html']), 'y.html');
  assert.strictEqual(U.entryPage(['a.css']), null);
  assert.strictEqual(U.commonRoot(['a/x', 'b/y']), '');
  assert.strictEqual(U.commonRoot(['x.html']), '');
});

test('unzip: refuses unsafe zips before unpacking anything', () => {
  const bad = (entries, re) => assert.throws(() => U.list(makeZip(entries)), re);
  bad([{ name: '../evil.html', data: 'x' }], /file name/);
  bad([{ name: '/abs.html', data: 'x' }], /file name/);
  bad([{ name: 'a/../../b.html', data: 'x' }], /file name/);
  bad([{ name: 'a\\b.html', data: 'x' }], /file name/);
  bad([{ name: 'link', data: 'target', mode: 0o120777 }], /symlink/);
  bad([{ name: 'secret.html', data: 'x', flags: 1 }], /password/);
  assert.throws(() => U.list(new Uint8Array(100)), /zip/);
  const many = Array.from({ length: U.MAX_ENTRIES + 1 }, (_, i) => ({ name: 'f' + i, data: '', method: 0 }));
  bad(many, /too many/);
});

test('unzip: names, mime types, rewriting root-relative references', () => {
  assert.strictEqual(U.safeName('a//b/./c.html'), 'a/b/c.html');
  assert.strictEqual(U.safeName('..'), null);
  assert.strictEqual(U.mimeFor('x.HTML'), 'text/html; charset=utf-8');
  assert.strictEqual(U.mimeFor('a/b.woff2'), 'font/woff2');
  assert.strictEqual(U.mimeFor('noext'), 'application/octet-stream');
  const p = '/present/deck/ab12/';
  const html = U.rewriteHtml('<link href="/css/a.css"><script src=/js/x.js></script><img src="img/rel.png"><a href="//cdn.com/x">c</a><a href="https://x.com/">e</a><div style="background:url(/bg.png)">', p);
  assert.ok(html.includes('href="/present/deck/ab12/css/a.css"'));
  assert.ok(html.includes('src=/present/deck/ab12/js/x.js'));
  assert.ok(html.includes('src="img/rel.png"'));
  assert.ok(html.includes('href="//cdn.com/x"'));
  assert.ok(html.includes('url(/present/deck/ab12/bg.png)'));
  assert.strictEqual(U.rewriteCss('@import "/a.css"; b{background:url("/c.png")}', p), '@import "/present/deck/ab12/a.css"; b{background:url("/present/deck/ab12/c.png")}');
});

test('S13: share asks follow the browser (Chrome/Edge: this tab; Safari/Firefox: this window), and a whole screen is called out', () => {
  assert.strictEqual(Rules.thisTabOptions('chrome').preferCurrentTab, true);
  assert.strictEqual(Rules.thisTabOptions('safari').preferCurrentTab, undefined);
  assert.strictEqual(Rules.thisTabOptions('safari').video.displaySurface, 'window');
  assert.match(Rules.sharePick('edge'), /This tab/);
  assert.match(Rules.sharePick('safari'), /Safari window/);
  assert.match(Rules.sharePick('firefox'), /Firefox window/);
  assert.strictEqual(Rules.shareButton('chrome'), 'Share this tab');
  assert.strictEqual(Rules.shareButton('safari'), 'Share this window');
  assert.match(Rules.surfaceWarning('monitor'), /whole screen/);
  assert.strictEqual(Rules.surfaceWarning('browser'), null);
});

test('Share your screen: asks for the whole screen without this page, and the presenting screen says so', () => {
  const o = Rules.screenOptions();
  assert.strictEqual(o.video.displaySurface, 'monitor');
  assert.strictEqual(o.selfBrowserSurface, 'exclude');
  assert.strictEqual(o.audio, false);
  assert.match(Rules.liveWords(true).title, /screen/);
  assert.match(Rules.liveWords(false).title, /tab/);
  assert.strictEqual(Rules.savedAfterStop('tab', null, 0, 0, { tab: true, screen: true, label: 'Your screen' }).host, 'Your screen');
});

test('Safari and Firefox go full screen before sharing the window; Chrome and Edge share the tab first', () => {
  assert.strictEqual(Rules.fullscreenBeforeShare('safari'), true);
  assert.strictEqual(Rules.fullscreenBeforeShare('firefox'), true);
  assert.strictEqual(Rules.fullscreenBeforeShare('chrome'), false);
  assert.strictEqual(Rules.fullscreenBeforeShare('edge'), false);
});


test('rules: the share kind that follows hello and stop', () => {
  assert.strictEqual(Rules.shareKindFor({ type: 'hello', mode: 'pdf' }, 'pdf', null), 'pdf');
  assert.strictEqual(Rules.shareKindFor({ type: 'hello', mode: 'stream' }, 'link', { url: 'x' }), 'greenroomTab');
  assert.strictEqual(Rules.shareKindFor({ type: 'hello', mode: 'stream' }, 'tab', { tab: true }), 'otherTab');
  assert.strictEqual(Rules.shareKindFor({ type: 'hello', mode: 'stream' }, 'tab', { tab: true, screen: true }), 'screen');
  assert.strictEqual(Rules.shareKindFor({ type: 'stop' }, 'tab', { tab: true }), 'none');
  assert.strictEqual(Rules.shareKindFor({ type: 'goto', slide: 1 }, 'pdf', null), null);
});
