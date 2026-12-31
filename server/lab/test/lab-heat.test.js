'use strict';
// The heatmaps and tasks of the recording page (docs/specs/lab-web.md LW8): appsail/lab-heat-rules.js and GET sessions/<id>/heat.
const test = require('node:test');
const assert = require('node:assert/strict');
const H = require('../appsail/lab-heat-rules');
const LR = require('../appsail/lab-rules');
const { ADA, MEERA, VIC, OUT, D, setup, published, share, contents, MANIFEST } = require('./helpers-lab');

const file = (k) => `Take 1.${D}.${k}.json`;
const text = JSON.stringify;
const POINTER = { v: 1, t: [1000, 1100, 9000], x: [0.12345, 0.5, 1], y: [0.5, 0.6789, 0], clicks: { t: [2500, 12000], x: [0.25, 0.75], y: [0.5, 0.5], button: ['left', 'right'] } };
const view = (t, visit, tab = 't1') => ({ t, visit, tab, kind: 'view', on: true });
const start = (t, visit, url, title) => ({ t, visit, tab: 't1', kind: 'visit.start', url, title });
const layout = (t, visit, heading) => ({ t, visit, tab: 't1', kind: 'layout', els: [{ el: { key: 'k', tag: 'h1', name: heading }, rect: [0, 10, 100, 20] }] });
const WEB = { url: 'https://shop.example.com/', events: [
  start(1000, 'v1', 'https://shop.example.com/', '(3) Home'), layout(1100, 'v1', 'Welcome'), view(1200, 'v1'),
  { t: 4000, visit: 'v1', tab: 't1', kind: 'visit.end', how: 'link' },
  start(4000, 'v2', 'https://shop.example.com/pay', ''), view(4100, 'v2'),
  { t: 8000, visit: 'v2', tab: 't1', kind: 'visit.end', how: 'back' },
  start(8000, 'v3', 'https://shop.example.com/?utm_source=a', '(1) Home'), view(8000, 'v3'),
] };

test('clicks and dwell are the app’s numbers', () => {
  const a = H.heat({ pointer: text(POINTER), device: D, seconds: 20 });
  assert.deepEqual(a.clicks, [[2500, 0.25, 0.5], [12000, 0.75, 0.5]]);
  // until the next sample, at most 2 s; the last one 100 ms
  assert.deepEqual(a.pointer, [[1000, 0.123, 0.5, 0.1], [1100, 0.5, 0.679, 2], [9000, 1, 0, 0.1]]);
  assert.deepEqual([a.places, a.inputOff], [[], false]);
});

test('events.json gives the clicks only when the pointer log has none; a click without a position is left out', () => {
  const events = text({ clicks: [{ t: 1.5, x: 0.1, y: 0.2 }, { t: 2 }, { t: 3, x: 1.4, y: 0.2 }, { t: 4, x: null, y: 0 }], keys: [{ t: 1, text: 'a' }] });
  assert.deepEqual(H.heat({ events, device: D }).clicks, [[1500, 0.1, 0.2]]);
  assert.deepEqual(H.heat({ pointer: text({ ...POINTER, clicks: { t: [], x: [], y: [] } }), events, device: D }).clicks, [[1500, 0.1, 0.2]]);
  assert.equal(H.heat({ pointer: text(POINTER), events, device: D }).clicks.length, 2);
});

test('at most 20 000 pointer points, thinned evenly', () => {
  const n = 50000;
  const p = { t: Array.from({ length: n }, (_, i) => i * 100), x: Array(n).fill(0.5), y: Array(n).fill(0.5) };
  const a = H.heat({ pointer: text(p), device: D });
  assert.equal(a.pointer.length, H.MAX_POINTER);
  assert.deepEqual([a.pointer[0][0], a.pointer[1][0], a.pointer.at(-1)[0]], [0, 200, 4999700]);
});

test('places: pages in the order first seen, the same page once, another app’s time taken out', () => {
  const activity = text({ events: [{ t: 9000, kind: 'app', app: 'Notes', id: 'com.apple.Notes' }, { t: 10000, kind: 'app', app: 'Google Chrome' }] });
  const a = H.heat({ pointer: text(POINTER), web: text(WEB), activity, device: D, seconds: 20 });
  assert.deepEqual(a.places, [
    { id: 1, name: 'Home', spans: [[1200, 4000], [8000, 9000], [10000, 20000]], stillMs: 15000, clicks: 2 },
    { id: 2, name: 'Page 2', spans: [[4100, 8000]], stillMs: 6050, clicks: 0 },
  ]);
});

test('a title that is or holds an address is not used, and an email address is masked', () => {
  const named = (title) => H.heat({ web: text({ events: [start(0, 'v1', 'https://example.com/', title), view(1, 'v1')] }), device: D, seconds: 1 }).places[0].name;
  for (const t of ['https://example.com/reset?k=1', 'example.com', 'shop.example.com/a/b', 'Error at example.com/x', 'www.example.com - Home', '', 7]) assert.equal(named(t), 'Page 1', String(t));
  assert.equal(named('Inbox of ada@example.com'), 'Inbox of \u2026');
  assert.equal(named('Version 2.0 is here'), 'Version 2.0 is here');
});

test('inputOff: the take’s log, by the machine’s id or name, for that machine only', () => {
  const session = text({ devices: [{ id: 'AAA', name: 'Lab/Mac' }, { id: 'BBB', name: 'Lab-Mac' }] });
  const off = (device, e) => H.heat({ log: text([e]), session, device }).inputOff;
  const state = (id, status) => ({ kind: 'input.state', device: id, payload: { status } });
  assert.equal(off('Lab-Mac', state('AAA', 'off')), true);
  assert.equal(off('Lab-Mac (2)', state('BBB', 'off')), true);
  assert.equal(off('Lab-Mac (2)', state('AAA', 'off')), false);
  assert.equal(off('Lab-Mac', state('AAA', 'on')), false);
  assert.equal(off('Lab-Mac', { kind: 'permission.denied', device: 'AAA', payload: { detail: 'input' } }), true);
  assert.equal(off('Lab-Mac', { kind: 'device.lost', device: 'AAA', payload: { reason: 'input stopped' } }), true);
  assert.equal(off('Lab-Mac', { kind: 'device.lost', device: 'AAA', payload: { reason: 'link' } }), false);
});

test('broken files give an empty answer, never a throw', () => {
  const odd = ['', '{', 'null', '[]', '7', '{"t":1,"x":[],"y":[]}', '{"events":{}}', '{"events":[null,{},{"t":"1","kind":"view"},{"t":1,"kind":"layout","els":[null,{}]}]}', '{"clicks":[null]}', '['.repeat(100000)];
  for (const s of odd) {
    const a = H.heat({ pointer: s, events: s, web: s, activity: s, log: s, session: s, device: D, seconds: 5 });
    assert.deepEqual([a.clicks, a.pointer, a.inputOff], [[], [], false], s.slice(0, 20));
  }
});

test('tasks: checked, bad ones left out, and passed on by view', async () => {
  const good = { name: ' Sign up ', from: 0, to: 10, extra: 'x' };
  const raw = [good, null, { name: 'overlaps', from: 5, to: 20 }, { name: '', from: 11, to: 12 }, { name: 'x'.repeat(201), from: 11, to: 12 }, { name: 'back', from: 14, to: 13 },
    { name: 'text', from: '11', to: 12 }, { name: 'none', from: 11 }, { name: 'negative', from: -1, to: 12 }, { name: 'x'.repeat(200), from: 10, to: 12.5 }, { name: 'earlier', from: 1, to: 2 }];
  const tasksOf = (tasks) => LR.parse({ v: 1, takes: [{ no: 1, devices: [{ name: 'Lab-01', tasks }] }] }, []).takes[0].devices[0].tasks;
  assert.deepEqual(tasksOf(raw), [{ name: 'Sign up', from: 0, to: 10 }, { name: 'x'.repeat(200), from: 10, to: 12.5 }]);
  assert.equal(tasksOf('no'), undefined);
  assert.equal(tasksOf(Array.from({ length: 300 }, (_, i) => ({ name: 'n', from: i, to: i + 1 }))).length, 100);
  // The number a task had when it began is kept when it is one; anything else is dropped, not the task.
  const numbered = [3, 0, 1000, 1.5, '2'].map((n, i) => ({ name: 'n', n, from: i, to: i + 1 }));
  assert.deepEqual(tasksOf(numbered).map((t) => t.n), [3, undefined, undefined, undefined, undefined]);
  // Tasks on a take are not read: they belong to a device.
  assert.equal(LR.parse({ v: 1, takes: [{ no: 1, tasks: [good], devices: [] }] }, []).takes[0].tasks, undefined);
  const m = MANIFEST();
  m.takes[0].devices[0].tasks = [{ ...good, n: 2 }];
  const s = setup();
  const p = await published(s, { files: contents(m) });
  await share(s, p.id, VIC, 'view');
  assert.deepEqual((await s.call(VIC, 'GET', `/api/lab/sessions/${p.id}/view`)).body.takes[0].devices[0].tasks, [{ name: 'Sign up', from: 0, to: 10, n: 2 }]);
});

// Every field of every raw file that the answer must not carry holds a marker; only page titles are allowed through.
const S = (what) => `SECRET-${what}`;
function secretFiles() {
  const el = { key: S('elkey'), tag: 'button', role: S('role'), name: S('elname'), ctx: S('ctx'), id: S('elid'), href: S('href'), path: [S('path')], frame: S('frame') };
  const extra = Object.fromEntries(['secret', 'url', 'via', 'from', 'how', 'to', 'button', 'what', 'error', 'host', 'res', 'name', 'text', 'value', 'key'].map((k) => [k, S('web-' + k)]));
  const events = WEB.events.map((e) => ({ ...extra, ...e, ...(e.url ? { url: e.url + '?q=' + S('query') + '#/' + S('route') } : {}), el }));
  events.push({ ...extra, t: 9100, visit: 'v3', tab: 't1', kind: 'click', el }, { ...extra, t: 9200, visit: 'v3', tab: 't1', kind: 'health', status: S('status') },
    { ...extra, t: 9300, visit: 'v3', tab: 't1', kind: S('kind') }, { t: 9400, visit: S('visitid'), tab: S('tabid'), kind: 'field', el, name: S('typed') });
  events.push({ t: 9500, visit: 'v3', tab: 't1', kind: 'layout', els: [{ el, rect: [0, 0, 1, 1] }, { el: { ...el, tag: 'h1' }, rect: [0, 0, 1, 1] }] });
  const c = { ...contents(), 'lab-session.json': text({ name: S('sessionname'), webSalt: S('salt'), devices: [{ id: 'AAA', name: D, label: S('label') }] }) };
  c[file('pointer')] = text({ ...POINTER, secret: S('pointer'), t: [...POINTER.t, S('pt')], x: [...POINTER.x, S('px')], y: [...POINTER.y, S('py')], clicks: { ...POINTER.clicks, button: [S('button'), S('button2')], text: S('clicktext') } });
  c[file('events')] = text({ clicks: [{ t: 1, x: 0.1, y: 0.1, name: S('clickname') }], keys: [{ t: 1, text: S('keytext') }] });
  c[file('web')] = text({ url: 'https://example.com/' + S('startlink'), events });
  c[file('activity')] = text({ events: [{ t: 500, kind: 'app', app: S('app'), id: S('appid') }, { t: 700, kind: 'app', app: 'Chrome ' + S('chrome') }, { t: 800, kind: 'element', name: S('button'), ctx: S('ctx2'), role: S('role2') }] });
  c['Take 1.lab.json'] = text([{ v: 1, id: S('eid'), t: 1, kind: 'keys.typed', device: 'AAA', actor: S('actor'), payload: { detail: S('logdetail'), reason: S('logreason') } }, { kind: 'input.state', device: 'AAA', payload: { status: 'off', detail: S('logdetail2') } }]);
  return c;
}

test('view-only: the heatmaps, with no key, element, address, page problem or typed text, and the raw files still refused', async () => {
  const s = setup();
  const p = await published(s, { files: secretFiles() });
  await share(s, p.id, VIC, 'view');
  await share(s, p.id, MEERA, 'edit');
  const at = `/api/lab/sessions/${p.id}`;
  const r = await s.call(VIC, 'GET', `${at}/heat?take=1&device=0`);
  assert.equal(r.status, 200);
  assert.deepEqual(r.headers, { 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' });
  const said = text(r.body);
  assert.ok(!/SECRET|https?:|example\.com/i.test(said), said);
  assert.deepEqual(Object.keys(r.body), ['v', 'places', 'clicks', 'pointer', 'inputOff']);
  for (const place of r.body.places) assert.deepEqual(Object.keys(place), ['id', 'name', 'spans', 'stillMs', 'clicks']);
  for (const row of [...r.body.clicks, ...r.body.pointer]) assert.ok(row.every((n) => typeof n === 'number'), text(row));
  assert.deepEqual([r.body.places.map((x) => x.name), r.body.clicks.length, r.body.pointer.length, r.body.inputOff], [['Home', 'Page 2', 'Home', 'Page 4'], 2, 3, true]);
  // The same answer for everyone who may view.
  for (const who of [ADA, MEERA]) assert.deepEqual((await s.call(who, 'GET', `${at}/heat?take=1&device=0`)).body, r.body);
  for (const k of ['pointer', 'events', 'web', 'activity']) {
    const no = await s.call(VIC, 'GET', `${at}/file?path=${encodeURIComponent(file(k))}`);
    assert.deepEqual([no.status, no.body.code], [403, 'restricted'], k);
  }
});

test('heat: who may ask, what is not there, and what is too large', async () => {
  const s = setup();
  const p = await published(s);
  const at = `/api/lab/sessions/${p.id}`;
  const get = (who, q = 'take=1&device=0') => s.call(who, 'GET', `${at}/heat?${q}`);
  assert.equal((await get(null)).status, 401);
  assert.equal((await get(OUT)).status, 404);
  assert.equal((await s.call(ADA, 'POST', `${at}/heat?take=1&device=0`)).status, 405);
  for (const q of ['', 'take=1', 'take=2&device=0', 'take=1&device=1', 'take=1&device=-1', 'take=a&device=0']) assert.equal((await get(ADA, q)).status, 404, q);
  // The helper's data files are not heatmap data: an empty, honest answer.
  assert.deepEqual((await get(ADA)).body, H.empty());
  s.drive.down = true;
  assert.ok((await get(ADA)).status >= 500);
  s.drive.down = false;
  await s.call(ADA, 'POST', `${at}/trash`);
  await share(s, p.id, VIC, 'view');
  assert.equal((await get(VIC)).status, 404);
});

test('heat: a file over the limit, a hidden screen, a data file that is not listed', async () => {
  const big = setup();
  const p = await published(big, { files: { ...contents(), [file('web')]: 'x'.repeat(LR.MAX_FILE_BYTES + 1) } });
  assert.equal((await big.call(ADA, 'GET', `/api/lab/sessions/${p.id}/heat?take=1&device=0`)).status, 413);
  for (const change of [(d) => { delete d.screen; }, (d) => { delete d.data; }]) {
    const m = MANIFEST();
    change(m.takes[0].devices[0]);
    const s = setup();
    const q = await published(s, { files: { ...secretFiles(), 'lab-web.json': text(m) } });
    const a = (await s.call(ADA, 'GET', `/api/lab/sessions/${q.id}/heat?take=1&device=0`)).body;
    assert.deepEqual([a.places, a.clicks, a.pointer], [[], [], []]);
  }
});

test('heat: the take’s log missing or broken changes only inputOff', async () => {
  const s = setup();
  const p = await published(s, { files: { ...secretFiles(), 'Take 1.lab.json': '{nope' } });
  const a = (await s.call(ADA, 'GET', `/api/lab/sessions/${p.id}/heat?take=1&device=0`)).body;
  assert.deepEqual([a.inputOff, a.clicks.length, a.places.length], [false, 2, 4]);
});
