// The loading mark (shared/loading.{css,js}): it waits 300 ms to show, never holds an answer back, and the invite page
// only wears it under ROOMS_FRONT.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const { resolve } = require('../appsail/static-rules');

const SITE = path.join(__dirname, '../../short-link/site');
const read = (f) => fs.readFileSync(path.join(SITE, f), 'utf8');

test('the invite page is as it was with the flag off, and the front copy differs only while loading', () => {
  assert.strictEqual(resolve('/join/').file, 'join/index.html');
  assert.strictEqual(resolve('/join/', true).file, 'join/front.html');
  const old = read('join/index.html'), front = read('join/front.html');
  assert.ok(!old.includes('grload'));
  const plain = front.replace(/<div id="loading">.*<\/div>\n/, '<p class="skeleton-line" id="loading">Checking your invite…</p>\n')
    .replace('<link rel="stylesheet" href="/shared/loading.css">\n', '');
  assert.strictEqual(plain, old);
});

test('nothing shows before 300 ms, and "Still trying" only after 8 s', () => {
  const css = read('shared/loading.css');
  assert.match(css, /\.grload \{[^}]*opacity: 0; animation: gr-in 220ms ease-out 300ms forwards/);
  assert.match(css, /\.ghosts \{ opacity: 0; animation: gr-in 220ms ease-out 300ms forwards/);
  assert.match(css, /\.grload \.still \{[^}]*visibility: hidden; animation: gr-still 220ms ease-out 8s forwards/);
});

test('a quick answer takes the mark away at once; a slow one fades it over the page; no copy shares a mask', () => {
  let now = 1000, later = [];
  const el = (tag) => ({ tag, attrs: {}, childNodes: [], className: '', setAttribute(k, v) { this.attrs[k] = String(v); },
    appendChild(c) { if (c.parentNode) c.parentNode.removeChild(c); c.parentNode = this; this.childNodes.push(c); return c; },
    removeChild(c) { this.childNodes.splice(this.childNodes.indexOf(c), 1); c.parentNode = null; } });
  const body = el('body');
  const window = {};
  vm.runInNewContext(read('shared/loading.js'), { window, document: { body, createElement: el, createElementNS: (_, t) => el(t), querySelector: () => null },
    Date: { now: () => now }, setTimeout: (f) => later.push(f) });
  const L = window.GrLoad, page = el('div');
  const quick = page.appendChild(L.mark()), other = L.mark();
  const maskId = (m) => m.childNodes[0].childNodes[0].attrs.id;
  assert.notStrictEqual(maskId(quick), maskId(other));
  now += 100; L.ready(quick);
  assert.deepStrictEqual([page.childNodes.length, body.childNodes.length, later.length], [0, 0, 0]);
  const slow = page.appendChild(L.mark());
  now += 900; L.ready(slow);
  assert.strictEqual(page.childNodes.length, 0, 'the page is free at once');
  assert.match(slow.className, /leaving/);
  later.forEach((f) => f());
  assert.strictEqual(body.childNodes.length, 0);
});

test('no "Loading…" word is left on screen in the Rooms pages', () => {
  const files = ['rooms', 'go', 'shared'].flatMap((d) => fs.readdirSync(path.join(SITE, d), { recursive: true }).map((f) => d + '/' + f));
  for (const f of files.filter((n) => /\.(js|html)$/.test(n) && !/demo\.js$/.test(n))) assert.ok(!/['">](Loading|Connecting)(…|\\u2026)/.test(read(f)), f);
});
