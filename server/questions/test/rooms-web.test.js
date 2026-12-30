'use strict';
// The rooms web app (site/rooms/, /rooms/): its pure rules, its one read (/api/rooms/open) through the real service, how its pages are
// served, and that it loads nothing of the everyday pages. The pages themselves are walked in a browser by walk/rooms-walk.js.
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path'), http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const C = require('../appsail/cohost-rules');
const S = require('../appsail/static-rules');
const R = require('../../short-link/site/rooms/rules.js');

const SITE = path.join(__dirname, '../../short-link/site');
const IDS = { 'ada@x.org': '1001', 'mo@x.org': '1002', 'bo@x.org': '1003' };

// ---------------------------------------------------------------- the service

async function service(t) {
  const fake = makeFakeDatastore({});
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const h = {};
  const lookup = async (req) => { const e = req.headers['x-test-user']; return IDS[e] ? { user_id: IDS[e], email_id: e, first_name: e.split('@')[0] } : null; };
  const auth = makeAuth({ lookup, libFor: (req) => h.app.libFor(req) });
  h.app = makeApp({ storeFor: () => store, auth, env: { MAIL_FROM: '', PUBLIC_ORIGIN: 'http://greenroom.test' } });
  const server = http.createServer((req, res) => h.app.handler(req, res));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  t.after(() => { h.app.stop(); server.closeAllConnections(); server.close(); });
  const base = 'http://127.0.0.1:' + server.address().port;
  let from = 0;
  const call = async (method, p, { as = '', body, headers = {} } = {}) => {
    const res = await fetch(base + p, { method, headers: { 'content-type': 'application/json', 'x-forwarded-for': '10.2.0.' + (++from & 255), ...(as ? { 'x-test-user': as, 'x-greenroom': '1' } : {}), ...headers }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: res.status, headers: res.headers, body: await res.json().catch(() => ({})) };
  };
  const ok = (r) => { assert.ok(r.status < 300, r.status + ' ' + JSON.stringify(r.body)); return r; };
  // The Mac's side of one live session, a room or an everyday one, with its library row.
  const live = async (title, { room = true, state = {} } = {}) => {
    const made = ok(await call('POST', '/api/questions/session', { body: { title, teamCode: true } }));
    const { code, teamCode, hostKey } = made.body;
    const host = { 'x-host-key': hostKey, 'x-greenroom-version': '9.0.0' };
    ok(await call('POST', `/api/questions/session/${code}/open`, { headers: host, body: { anytime: true } }));
    ok(await call('POST', `/api/cohost/${teamCode}/open`, { headers: host, body: {} }));
    const started = Date.now() - 60000;
    const id = ok(await call('POST', '/api/library/sessions', { as: 'ada@x.org', headers: host, body: { code, title, started } })).body.id;
    ok(await call('POST', `/api/cohost/${teamCode}/state`, { headers: host, body: { rev: 1, state: { recording: false, ...(room ? { room: true } : {}), ...state } } }));
    const invite = (email, role) => call('POST', `/api/library/sessions/${id}/invites`, { as: 'ada@x.org', body: { email, role, send: false } }).then(ok);
    const close = async () => { ok(await call('POST', '/api/library/sessions', { as: 'ada@x.org', headers: host, body: { code, title, started, ended: Date.now(), crew: [] } })); ok(await call('POST', `/api/questions/session/${code}/close`, { headers: host, body: {} })); };
    return { id: String(id), teamCode, host, invite, close };
  };
  return { call, ok, live };
}

test('the open list asks for a sign-in, and only reads', async (t) => {
  const s = await service(t);
  assert.strictEqual((await s.call('GET', '/api/rooms/open')).status, 401);
  assert.strictEqual((await s.call('POST', '/api/rooms/open', { as: 'ada@x.org', body: {} })).status, 405);
  const none = await s.call('GET', '/api/rooms/open', { as: 'ada@x.org' });
  assert.deepStrictEqual(none.body, { open: [], helping: [], recordings: [] });
  assert.strictEqual(none.headers.get('access-control-allow-origin'), null, 'the cookie is never offered to another origin');
});

test('the owner’s open rooms are listed; an everyday session and a closed room are not', async (t) => {
  const s = await service(t);
  const everyday = await s.live('Everyday', { room: false });
  const mine = await s.call('GET', '/api/rooms/open', { as: 'ada@x.org' });
  assert.deepStrictEqual(mine.body.open, [], 'an everyday session is never a room');
  await everyday.close();
  const room = await s.live('Design weekly');
  const r = s.ok(await s.call('GET', '/api/rooms/open', { as: 'ada@x.org' })).body;
  assert.strictEqual(r.open.length, 1);
  assert.deepStrictEqual([r.open[0].id, r.open[0].title, r.open[0].room.recording], [room.id, 'Design weekly', 'off']);
  // The id is what the control page asks for a seat with.
  const seat = s.ok(await s.call('POST', `/api/library/sessions/${room.id}/console`, { as: 'ada@x.org', body: {} })).body;
  assert.strictEqual(seat.code, room.teamCode);
  assert.deepStrictEqual((await s.call('GET', '/api/rooms/open', { as: 'bo@x.org' })).body, { open: [], helping: [], recordings: [] }, 'nobody else sees it');
  await room.close();
  assert.deepStrictEqual((await s.call('GET', '/api/rooms/open', { as: 'ada@x.org' })).body.open, []);
});

test('the list says when a take is recording', async (t) => {
  const s = await service(t);
  const room = await s.live('Design weekly');
  s.ok(await s.call('POST', `/api/cohost/${room.teamCode}/event`, { headers: room.host, body: { kind: 'rec.start', cid: 'c1', take_no: 1 } }));
  const got = s.ok(await s.call('GET', '/api/rooms/open', { as: 'ada@x.org' })).body.open[0].room;
  assert.strictEqual(got.recording, 'on');
  assert.ok(got.startedAt > 0 && got.now >= got.startedAt);
});

test('a helper sees the rooms they help in, with their role; a presenter does not', async (t) => {
  const s = await service(t);
  const room = await s.live('Design weekly');
  await room.invite('mo@x.org', 'moderator');
  await room.invite('bo@x.org', 'presenter');
  const mo = s.ok(await s.call('GET', '/api/rooms/open', { as: 'mo@x.org' })).body;
  assert.deepStrictEqual(mo.open, []);
  assert.strictEqual(mo.helping.length, 1);
  assert.deepStrictEqual([mo.helping[0].title, mo.helping[0].role, mo.helping[0].ownerName, mo.helping[0].room.recording], ['Design weekly', 'moderator', 'ada', 'off']);
  const seat = s.ok(await s.call('POST', `/api/invites/${mo.helping[0].invite}/join`, { as: 'mo@x.org', body: {} })).body;
  assert.deepStrictEqual([seat.code, seat.role], [room.teamCode, 'moderator']);
  assert.deepStrictEqual(s.ok(await s.call('GET', '/api/rooms/open', { as: 'bo@x.org' })).body.helping, []);
});

test('everyday sessions never reach a helper’s list', async (t) => {
  const s = await service(t);
  const everyday = await s.live('Everyday', { room: false });
  await everyday.invite('mo@x.org', 'operator');
  assert.deepStrictEqual(s.ok(await s.call('GET', '/api/rooms/open', { as: 'mo@x.org' })).body, { open: [], helping: [], recordings: [] });
});

// ---------------------------------------------------------------- how the pages are served, and what they load

test('the addresses: /rooms/ and /rooms/control/, signed in like the account pages; the page kept nowhere', () => {
  assert.strictEqual(S.resolve('/rooms/').file, 'rooms/index.html');
  assert.strictEqual(S.resolve('/rooms/control/').file, 'rooms/control/index.html');
  assert.deepStrictEqual(S.resolve('/rooms'), { redirect: '/rooms/', status: 301 });
  assert.deepStrictEqual(S.resolve('/rooms/control'), { redirect: '/rooms/control/', status: 301 });
  for (const f of ['rooms/index.html', 'rooms/control/index.html', 'rooms/catalogue.json']) {
    const h = S.extraHeaders(f);
    assert.strictEqual(h['Content-Security-Policy'], S.HELPER_CSP);
    assert.strictEqual(h['Cache-Control'], 'no-store');
  }
  // Scripts and styles are kept and asked about every time; only the font is kept for long.
  for (const f of ['rooms/rules.js', 'rooms/look.css']) assert.deepStrictEqual([S.extraHeaders(f)['Cache-Control'], S.extraHeaders(f)['Content-Security-Policy']], ['no-cache', S.HELPER_CSP]);
  assert.strictEqual(S.extraHeaders('rooms/mona-sans.woff2')['Cache-Control'], 'public, max-age=2592000');
  assert.strictEqual(S.extraHeaders('room/index.html')['Content-Security-Policy'], S.ROOMS_CSP);
  assert.deepStrictEqual(S.extraHeaders('cohost/index.html'), {});
  assert.strictEqual(S.typeOf('rooms/mona-sans.woff2'), 'font/woff2');
});

const files = (dir) => fs.readdirSync(dir, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? files(path.join(dir, e.name)) : [path.join(dir, e.name)]));

test('nothing of the everyday pages is loaded: only /rooms/ and the shared files named here', () => {
  const shared = ['/shared/signin.js', '/shared/changes.js', '/shared/loading.js', '/shared/loading.css', '/shared/menu.js', '/shared/menu.css', '/shared/video-place.js', '/shared/player.js', '/shared/player.css', '/shared/composer.js', '/shared/composer.css'];
  const pages = files(path.join(SITE, 'rooms')).filter((f) => /\.(html|js|css)$/.test(f));
  assert.ok(pages.length >= 7);
  for (const f of pages) {
    const text = fs.readFileSync(f, 'utf8'), name = path.relative(SITE, f);
    for (const m of text.matchAll(/(?:src|href)=["']([^"'#?]+\.(?:js|css|woff2))/g)) assert.ok(m[1].startsWith('/rooms/') || shared.includes(m[1]), name + ' loads ' + m[1]);
    if (f.endsWith('.css')) for (const m of text.matchAll(/url\(["']?([^"')]+)/g)) assert.ok(m[1].startsWith('/rooms/'), name + ' loads ' + m[1]);
    for (const m of text.matchAll(/["'](\/(?:app|cohost|join|present|home|ask|hop|room|watch)\/[^"']*)["']/g)) assert.strictEqual(/^\/app\/(sessions?\/|link\?)/.test(m[1]), true, name + ' names ' + m[1]);
  }
  // And the shared ones load nothing of the everyday pages either.
  for (const f of shared) assert.doesNotMatch(fs.readFileSync(path.join(SITE, f), 'utf8'), /\.src\s*=\s*['"]\/(app|cohost)\//);
});

test('no old words on the pages', () => {
  const home = R.homeView({ open: [], helping: [] }, [], 0, 0);
  const text = JSON.stringify(home) + files(path.join(SITE, 'rooms')).filter((f) => f.endsWith('.html')).map((f) => fs.readFileSync(f, 'utf8').replace(/<[^>]+>/g, ' ')).join(' ');
  assert.doesNotMatch(text, /\b(session|stage|meeting|crew|live now)\b/i);
});

// ---------------------------------------------------------------- the pure rules

test('the demo is for this computer only', () => {
  assert.deepStrictEqual(R.demo('localhost', '#demo=ready&panel=people'), { state: 'ready', panel: 'people' });
  assert.ok(R.demo('127.0.0.1', '#demo=ready'));
  assert.strictEqual(R.demo('greenroom.catalystappsail.in', '#demo=ready'), null);
  assert.strictEqual(R.demo('localhost', '#r=4'), null);
});

test('which room a control address is for', () => {
  assert.deepStrictEqual(R.target('#r=41'), { kind: 'own', id: '41' });
  assert.deepStrictEqual(R.target('#i=7'), { kind: 'help', id: '7' });
  for (const bad of ['', '#r=', '#r=a', '#x=1', '#r=1&y']) assert.strictEqual(R.target(bad), null);
  assert.strictEqual(R.controlHref('own', '41'), '/rooms/control/#r=41');
});

const NOW = 1000000000;
const roomState = (o = {}) => ({ host: 'live', ended: false, recording: 'off', takeNo: null, startedAt: null, pausedAt: null, pausedTotalMs: 0, now: NOW, ...o });
const snap = (o = {}) => ({ room: true, sessionName: 'Design weekly', recording: false, paused: false, cameras: [{ id: 'c1', name: 'Camera', on: true }], microphones: [{ id: '', name: 'Same as the Mac' }, { id: 'm1', name: 'Desk' }], micSelection: '', roomMicSafe: true, presenter: { knock: null }, slideCards: [], questions: [], questionsAnytime: true, questionsLink: 'https://greenroom.test/ask/#000000', clip: { available: false }, ...o });
const model = (o = {}) => ({ state: snap(), room: roomState(), roomAt: NOW, role: 'operator', own: true, narrow: true, mac: true, live: true, cohosts: [{ id: 'p', name: 'Priya', role: 'operator' }], myId: 'me', pending: {}, heard: [], notes: {}, panel: null, lastCamera: '', now: NOW, ...o });
const bar = (o) => R.view(model(o)).bar;
const ids = (o) => bar(o).filter((b) => !b.status).map((b) => b.id);
const item = (o, id) => bar(o).find((b) => b.id === id);
const allTypes = (v) => [...v.bar.map((b) => b.type), ...(v.cards || [v.panel]).flatMap((p) => [
  ...(p.knock ? p.knock.presses : []), ...(p.laptops || []).flatMap((l) => l.presses), ...(p.groups || []).flatMap((g) => g.rows),
].map((x) => x.type))].filter(Boolean);

test('the buttons under the picture are in the Mac’s order, and every action on the page is one the service takes', () => {
  assert.deepStrictEqual(ids(), ['camera', 'record']);
  const everything = model({
    state: snap({ recording: true, clip: { available: true }, presenter: { knock: { id: 'k1', label: 'Sam' } }, slideCards: [{ id: 'presenter', isPresenter: true, onAir: true, slot: 1, name: 'Lee' }, { id: 'presenter2', isPresenter: true, onAir: false, slot: 2, name: 'Kim' }] }),
    room: roomState({ recording: 'on', takeNo: 1, startedAt: NOW - 5000 }),
  });
  for (const panel of ['controls', 'people', 'questions', 'feedback']) {
    for (const t of allTypes(R.view({ ...everything, panel }))) assert.ok(C.actionAllowed('operator', t), t + ' is not an action');
  }
});

test('Stop names its take and asks first', () => {
  const stop = item({ state: snap({ recording: true }), room: roomState({ recording: 'on', takeNo: 3, startedAt: NOW - 1000 }) }, 'record');
  assert.deepStrictEqual([stop.label, stop.type, stop.args, stop.ask, stop.tone], ['Stop', 'stopRecording', { take: 3 }, 'stop', 'stop']);
  assert.deepStrictEqual(C.validateAction({ id: 'a1', rev: 1, type: stop.type, ...stop.args }).action.take, 3);
});

test('a button is there only if the Mac says it can be done now', () => {
  assert.strictEqual(item({}, 'record').type, 'record');
  assert.deepStrictEqual(item({ state: snap({ countingDown: true }) }, 'record'), { id: 'record', label: 'Starting\u2026', status: true });
  assert.strictEqual(item({ state: snap({ saving: true }) }, 'record').type, undefined);
  const moreOf = (o) => R.view(model({ ...o, panel: 'controls' })).panel.groups.flatMap((g) => g.rows.map((r) => r.label));
  assert.ok(moreOf({ state: snap({ recording: true }), room: roomState({ recording: 'on' }) }).includes('Pause recording'));
  assert.ok(!moreOf({}).some((l) => /recording|clip/.test(l)));
  assert.ok(!ids({ state: snap({ cameras: [] }) }).includes('camera'));
});

test('a moderator and an operator: the moderator has no picture and no buttons under it', () => {
  const rec = { state: snap({ recording: true }), room: roomState({ recording: 'on' }) };
  assert.deepStrictEqual([ids({ ...rec, role: 'moderator', own: false }), ids({ ...rec, role: 'operator', own: false })], [[], ['camera', 'record', 'pause']]);
  assert.deepStrictEqual(['moderator', 'operator'].map((role) => R.view(model({ ...rec, role, own: false })).role), ['You\u2019re a Moderator', 'You\u2019re an Operator']);
  assert.strictEqual(R.view(model(rec)).role, '');
  // What a moderator’s page offers, the service takes from a moderator; the same for an operator.
  const full = { state: snap({ recording: true, presenter: { knock: { id: 'k1', label: 'Sam' } }, slideCards: [{ id: 'presenter', isPresenter: true, onAir: true, slot: 1 }] }), room: roomState({ recording: 'on' }) };
  for (const role of ['moderator', 'operator']) {
    for (const panel of ['controls', 'people', 'questions', 'feedback']) {
      for (const type of allTypes(R.view(model({ ...full, role, panel })))) assert.ok(C.actionAllowed(role, type), role + ' is offered ' + type);
    }
  }
});

test('the Mac gone quiet: said plainly, buttons off, and back by itself', () => {
  const quiet = R.view(model({ mac: false, own: false }));
  assert.strictEqual(quiet.link.text, 'Waiting for the host. Their connection was lost.');
  assert.strictEqual(quiet.off, true);
  assert.match(quiet.notice, /come back/);
  assert.ok(quiet.bar.filter((b) => b.type).every((b) => b.disabled), 'nothing can be pressed');
  assert.strictEqual(R.view(model({ live: false, offline: true })).link.text, 'You\u2019re offline. Reconnecting\u2026');
  const back = R.view(model());
  assert.deepStrictEqual([back.link.text, back.off], ['', false]);
  assert.strictEqual(R.view(model({ room: roomState({ host: 'lost' }) })).off, true);
});

test('a press waits for the Mac and cannot be pressed twice; no answer is said', () => {
  const key = item({}, 'record').key;
  const waiting = item({ pending: { a: { key, at: NOW, received: false } } }, 'record');
  assert.deepStrictEqual([waiting.busy, waiting.disabled], [true, true]);
  assert.strictEqual(R.overdue({ a: { key, at: NOW, received: false } }, NOW + 1000).length, 0);
  assert.strictEqual(R.overdue({ a: { key, at: NOW, received: false } }, NOW + R.RECEIVED_MS + 1).length, 1);
  assert.strictEqual(R.overdue({ a: { key, at: NOW, received: true } }, NOW + R.RECEIVED_MS + 1).length, 0);
  assert.strictEqual(R.overdue({ a: { key, at: NOW, received: true } }, NOW + R.ANSWER_MS + 1).length, 1);
});

test('the take clock stands still while paused', () => {
  assert.strictEqual(R.takeWords(R.take(roomState({ recording: 'on', startedAt: NOW - 65000 }), NOW), NOW), 'Recording 1:05');
  const paused = roomState({ recording: 'paused', startedAt: NOW - 65000, pausedAt: NOW - 5000 });
  assert.strictEqual(R.takeWords(R.take(paused, NOW), NOW + 60000), 'Paused 1:00');
});

test('the first screen says what to do when nothing is open, and drops empty parts', () => {
  const v = R.homeView({ open: [], helping: [] }, [], NOW, NOW);
  assert.strictEqual(v.open.length + v.helping.length + v.recordings.length, 0);
  assert.strictEqual(v.empty, true);
  assert.match(fs.readFileSync(path.join(SITE, 'rooms/home.js'), 'utf8'), /Open a room on your Mac and it shows here\./);
  assert.strictEqual(R.homeView({ open: [{ id: '1', title: 'A', room: null }], helping: [] }, [], NOW, NOW).empty, false);
});

// ---------------------------------------------------------------- one way to ask

// The same file Tests/RoomPromptTests.swift reads: one act, one question on the Mac and the web.
const ASKED = require('./rooms-prompts-fixtures.json');
const AS_WEB = {
  stop: () => R.PROMPTS.stop(),
  'remove-person': () => R.PROMPTS.removePerson('Maya', 'you'),
  'questions-off': () => R.PROMPTS.questionsOff(2),
  'hide-question': () => R.PROMPTS.hideQuestion(),
  close: () => R.PROMPTS.closeRoom({ title: ASKED.close.title, text: ASKED.close.text, button: 'End' }),
  door: () => R.PROMPTS.door('Maya'),
  'door-helper': () => R.PROMPTS.helper('Maya', ['moderator', 'operator']),
  'share-again': () => R.PROMPTS.shareAgain('LG TV is back.'),
};
const drawn = (q) => R.order(q.presses).map((i) => [q.presses[i].words, q.presses[i].kind]);

test('every question the Mac also asks reads and looks the same', () => {
  assert.deepStrictEqual(Object.keys(ASKED).filter((k) => k !== '_').sort(), Object.keys(AS_WEB).sort());
  for (const [id, make] of Object.entries(AS_WEB)) {
    const q = make();
    assert.deepStrictEqual([q.title, q.text, drawn(q)], [ASKED[id].title, ASKED[id].text, ASKED[id].presses], id);
  }
});

test('every question has one way out, drawn last, and only what ends or removes is red', () => {
  const all = [R.PROMPTS.stop(), R.PROMPTS.share('Your Mac', 'Keynote'), R.PROMPTS.removeLaptop(), R.PROMPTS.stopCamera('iPhone'), R.PROMPTS.removePerson('Maya', 'the host'),
    R.PROMPTS.questionsOff(1), R.PROMPTS.hideQuestion(), R.PROMPTS.closeRoom({ title: 'Close Hall?', text: '' }), R.PROMPTS.door('Maya'),
    R.PROMPTS.laptop('Sam'), R.PROMPTS.helper('Maya', ['operator', 'moderator']), R.PROMPTS.shareAgain('LG TV is back.')];
  for (const q of all) {
    const order = R.order(q.presses), out = R.wayOut(q.presses);
    assert.strictEqual(q.presses.filter((p) => p.kind === 'wayOut').length, 1, q.title);
    assert.strictEqual(order[order.length - 1], out, q.title);
    assert.ok(['Cancel', 'Not now', 'Keep recording'].includes(q.presses[out].words), q.title);
    assert.strictEqual(R.cls(q.presses[out].kind), 'quiet', q.title);
    for (const p of q.presses) assert.strictEqual(R.cls(p.kind) === 'danger', /^(Stop and save|Remove|Turn off|Hide|End|Stop using it)$/.test(p.words), q.title + ': ' + p.words);
  }
});

test('a room’s helpers can open the session while it is open and never after; an everyday session still gives it to them', async (t) => {
  for (const room of [true, false]) {
    const s = await service(t);
    const run = await s.live('Design weekly', { room });
    await run.invite('mo@x.org', 'moderator');
    const invite = s.ok(await s.call('GET', `/api/library/sessions/${run.id}/invites`, { as: 'ada@x.org' })).body.invites[0];
    s.ok(await s.call('POST', `/api/invites/${invite.id}/join`, { as: 'mo@x.org', body: {} }));
    const page = () => s.call('GET', `/api/library/sessions/${run.id}`, { as: 'mo@x.org' });
    const listed = async () => s.ok(await s.call('GET', '/api/library/sessions', { as: 'mo@x.org' })).body.sessions.map((x) => String(x.id));
    assert.strictEqual((await page()).status, 200);
    assert.deepStrictEqual(await listed(), [run.id]);
    await run.close();
    assert.strictEqual((await page()).status, room ? 404 : 200, 'room ' + room);
    assert.deepStrictEqual(await listed(), room ? [] : [run.id]);
  }
});

test('the connection pill: nothing while all is well; our own loss only after a wait; a helper never reads of a Mac', () => {
  assert.strictEqual(R.view(model()).link.text, '');
  assert.strictEqual(R.view(model({ live: false, downAt: NOW - 1000 })).link.text, '', 'a blink is not said');
  assert.strictEqual(R.view(model({ live: false, downAt: NOW - R.DOWN_MS })).link.text, 'Can\u2019t reach the room. Reconnecting\u2026');
  assert.strictEqual(R.view(model({ live: false, offline: true, downAt: NOW - R.DOWN_MS })).link.text, 'You\u2019re offline. Reconnecting\u2026');
  assert.strictEqual(R.view(model({ mac: false })).link.text, 'Your Mac is offline. Waiting for it\u2026');
  const helper = [R.view(model({ own: false, mac: false })), R.overdue({ a: { at: 0 }, b: { at: 0, received: true } }, NOW, true), R.bye('removed', true), R.refusal(403, { error: 'The Mac turned off control' }, false),
    R.refusal(409, { error: 'host_update_required' }, false), R.view(model({ own: false, state: snap({ can: ['shareStart'], share: { id: 's', on: false }, saved: { id: 's.1', seconds: 5 } }), panel: 'controls' }))];
  // the microphone's name comes from the Mac itself and stays as it is sent
  assert.doesNotMatch(JSON.stringify(helper).replace(/Same as the Mac/g, ''), /Mac\b/);
});

test('feedback: the count is what somebody else wrote and has not been read; only the writer and the owner may change a line', () => {
  const notes = { a: { kind: 'note', id: 'a', at: 1, take: 5, takeNo: 1, by: { id: 'me', name: 'Priya' }, text: 'Mine', editedAt: 7 }, b: { kind: 'note', id: 'b', at: 2, take: 9, takeNo: 2, by: { id: 'x', name: 'Sam' }, text: 'Theirs' } };
  const at = (o) => R.view(model({ own: false, myId: 'me', notes, ...o }));
  const count = (v) => v.tabs.find((b) => b.id === 'feedback').count;
  assert.strictEqual(count(at()), 1);
  assert.strictEqual(count(at({ noteSeen: { b: true } })), 0);
  assert.strictEqual(count(at({ panel: 'feedback' })), 0);
  const rows = at({ panel: 'feedback' }).panel.rows;
  assert.deepStrictEqual(rows.map((r) => [r.can, r.base, r.by]), [[true, 7, 'You, recording 1 at 0:05'], [false, null, 'Sam, recording 2 at 0:09']]);
  assert.ok(at({ panel: 'feedback', owner: true }).panel.rows.every((r) => r.can));
  const { canChangeNote } = require('../appsail/cohost-rules');
  const theirs = { by: { id: 'x' } };
  assert.deepStrictEqual([canChangeNote(theirs, { id: 'me', role: 'operator' }), canChangeNote(theirs, { id: 'me', role: 'operator', owner: true })], [false, true]);
});

test('why the page ends: the meeting, a removal and help from the web turned off each have their own words', () => {
  assert.deepStrictEqual([R.bye('closed', true).title, R.bye('closed', true).text], ['The meeting has ended', 'Thanks for helping.']);
  assert.strictEqual(R.bye('closed', false).title, 'The room closed');
  // Control from the web turned off ends the room on the service while it stays open on the Mac; an older Mac sends no reason.
  for (const why of [R.over({ ended: true, reason: 'web_off' }, true), R.bye('web_off', true)]) assert.strictEqual(why.title, 'The host turned off help from the web');
  assert.strictEqual(R.over({ ended: true }, true).title, 'The meeting has ended');
  assert.strictEqual(R.over(undefined, false).title, 'The room closed');
  assert.strictEqual(R.bye('removed', true).title, 'The host removed you');
  for (const w of [R.bye('removed', false), R.bye('off', true), R.bye('off', false)]) assert.strictEqual(w.title, 'The host turned off help from the web');
  assert.strictEqual(R.bye('rotated', true).title, 'The host made a new code');
  assert.strictEqual(R.refusal(409, { state: 'full' }, false).title, 'The room is full');
  assert.deepStrictEqual(R.refusal(409, { state: 'full' }, false), { title: 'The room is full', text: 'This page tries again by itself.', retry: true, wait: true });
  assert.strictEqual(R.refusal(409, { state: 'connecting' }, false).title, 'The host isn\u2019t ready yet');
  assert.strictEqual(R.refusal(409, {}, false).title, 'This room isn\u2019t open');
});

test('every menu, picker and dialog on the rooms pages is ours, never the browser’s', () => {
  const pages = ['rooms', 'join', 'go', 'shared', 'present'].flatMap((d) => files(path.join(SITE, d))).filter((f) => /\.(js|html)$/.test(f));
  assert.ok(pages.length > 30);
  for (const f of pages) {
    const text = fs.readFileSync(f, 'utf8'), name = path.relative(SITE, f);
    assert.doesNotMatch(text, /<(select|datalist)\b|\b(el|h|createElement)\(\s*["'](select|datalist)["']/i, name + ' has the browser’s own list');
    assert.doesNotMatch(text, /(?<![\w.$])(window\.)?(prompt|confirm|alert)\(/, name + ' asks in the browser’s own box');
  }
});

test('every page that draws the control page loads everything it needs, in the same order', () => {
  const site = require('node:path').join(__dirname, '../../short-link/site/rooms');
  const loads = (page) => require('node:fs').readFileSync(require('node:path').join(site, page, 'index.html'), 'utf8').match(/(?<=<script src="|<link rel="stylesheet" href=")[^"]+/g);
  assert.deepStrictEqual(loads('helper'), loads('control'));
});

test('one way from a code into a room: the same words on the front page and on Your rooms', async () => {
  const C = require(path.join(SITE, 'rooms/code.js'));
  const find = (status, body) => async () => ({ status, body });
  const real = globalThis.fetch;
  let helper = 404;
  globalThis.fetch = async () => ({ ok: helper === 200, status: helper, json: async () => ({}) });
  try {
    assert.deepStrictEqual(await C.check('483920', find(200, { kind: 'audience' })), { kind: 'audience' });
    assert.strictEqual((await C.check('483920', find(404, {}))).error, 'That code isn’t valid. Check the code on the host’s screen.');
    helper = 200;
    assert.deepStrictEqual(await C.check('483920', find(404, {})), { helper: true });
    assert.strictEqual((await C.check('483920', find(404, { ended: true }))).error, 'That code has ended. Ask the host for the new code.');
    helper = 503;
    assert.strictEqual((await C.check('483920', find(404, {}))).error, C.OFFLINE);
    assert.strictEqual((await C.check('483920', find(503, {}))).error, C.OFFLINE);
    assert.strictEqual((await C.check('483920', async () => { throw new Error('down'); })).error, C.OFFLINE);
    assert.match(C.words(429, {}), /Too many/);
    assert.strictEqual(C.SHORT, 'The code has six digits. It is on the host’s screen.');
  } finally { globalThis.fetch = real; }
});
