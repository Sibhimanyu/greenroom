'use strict';
// Photos P3 (plan photos-everywhere): the pure rules of shared/photos.js, and that every page that draws avatars loads it.
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const SITE = path.join(__dirname, '..', '..', 'short-link', 'site');
const P = require(path.join(SITE, 'shared/photos.js'));

test('P3 the photo address: only a digits-only zuid on a Zoho contacts host', () => {
  assert.equal(P.photoUrl('60012345', 'contacts.zoho.in'), 'https://contacts.zoho.in/file?t=user&ID=60012345&fs=thumb&nps=404');
  assert.equal(P.photoUrl('60012345', 'contacts.zohocloud.ca'), 'https://contacts.zohocloud.ca/file?t=user&ID=60012345&fs=thumb&nps=404');
  assert.equal(P.photoUrl('60012345', 'evil.example.com'), '');
  assert.equal(P.photoUrl('60012345', 'contacts.zoho.in.evil.com'), '');
  assert.equal(P.photoUrl('60012345', ''), '');
  assert.equal(P.photoUrl('../x', 'contacts.zoho.in'), '');
  assert.equal(P.photoUrl('', 'contacts.zoho.in'), '');
});

test('P3 batches: valid, lower-cased, each once, not known yet, at most 50 each', () => {
  assert.deepEqual(P.batches(['A@x.org', 'a@x.org', 'bad', '', 'b@x.org', 'known@x.org'], { 'known@x.org': '' }), [['a@x.org', 'b@x.org']]);
  const many = Array.from({ length: 120 }, (_, i) => `u${i}@x.org`);
  assert.deepEqual(P.batches(many, {}).map((b) => b.length), [50, 50, 20]);
  assert.deepEqual(P.batches([], {}), []);
});

test('P3 the session store is kept an hour and only in its own shape', () => {
  const now = 1_800_000_000_000;
  const fresh = JSON.stringify({ v: 1, at: now - 1000, host: 'contacts.zoho.in', map: { 'a@x.org': '1', 'b@x.org': '' } });
  assert.deepEqual(P.readStore(fresh, now).map, { 'a@x.org': '1', 'b@x.org': '' }, 'misses are remembered too');
  assert.equal(P.readStore(fresh, now).host, 'contacts.zoho.in');
  assert.deepEqual(P.readStore(JSON.stringify({ v: 1, at: now - P.KEEP_MS - 1, host: 'h', map: { x: '1' } }), now).map, {});
  assert.deepEqual(P.readStore('{not json', now).map, {});
  assert.deepEqual(P.readStore(JSON.stringify({ v: 2, at: now, map: { x: '1' } }), now).map, {});
  assert.deepEqual(P.readStore(null, now).map, {});
});

test('P3 the photo rules in code: no referrer, gone on error or a tiny image, nothing asked in demo mode', () => {
  const code = fs.readFileSync(path.join(SITE, 'shared/photos.js'), 'utf8');
  assert.ok(/referrerPolicy = "no-referrer"/.test(code));
  assert.ok(/addEventListener\("error", \(\) => img\.remove\(\)\)/.test(code));
  assert.ok(/naturalWidth < 8/.test(code));
  assert.ok(/#demo/.test(code));
  assert.ok(/\/api\/directory\/people\?emails=/.test(code));
});

test('P3 every page that draws avatars or the people box loads photos.js', () => {
  const pages = ['app/index.html', 'app/shared/index.html', 'app/sessions/index.html', 'app/planned/index.html', 'app/scheduled/index.html', 'app/account/index.html', 'app/session/index.html'];
  for (const f of pages) {
    const html = fs.readFileSync(path.join(SITE, f), 'utf8');
    const at = html.indexOf('/shared/photos.js');
    assert.ok(at > 0, f + ' loads photos.js');
    assert.ok(at < html.indexOf('/app/shell.js'), f + ': before shell.js');
    if (html.includes('people-field.js')) assert.ok(at < html.indexOf('/shared/people-field.js'), f + ': before the people box');
  }
  assert.ok(/shared\/photos\.js/.test(fs.readFileSync(path.join(SITE, 'home/home.js'), 'utf8')), 'the home page loads it itself (index.html never changes)');
  const shell = fs.readFileSync(path.join(SITE, 'app/shell.js'), 'utf8');
  assert.ok(/GreenroomPhotos\.decorate\(a, email\)/.test(shell), 'Shell.avatar decorates when it has an email');
});

test('P3 one CSS rule lays the photo over the initials, with tokens only', () => {
  const css = fs.readFileSync(path.join(SITE, 'app/app.css'), 'utf8');
  assert.ok(/\.av \.photo, \.pf-av \.photo \{[^}]*position: absolute; inset: 0;[^}]*object-fit: cover/.test(css));
  assert.ok(/\.av \{ position: relative; overflow: hidden;/.test(css));
});
