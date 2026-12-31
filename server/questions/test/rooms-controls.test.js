'use strict';
// A room's own controls (part C): the door, the people, the Mac's screen, layout, audience screen, chat, questions, the countdown, close room.
// The service takes each only from who may use it and only while the Mac's snapshot lists it; the page offers only the same.
const test = require('node:test');
const assert = require('node:assert');
const http = require('node:http');
const { makeFakeDatastore } = require('./fake-datastore');
const { makeTables } = require('../appsail/tables');
const { makeStore } = require('../appsail/store');
const { makeApp } = require('../appsail/server-app');
const { makeAuth } = require('../appsail/auth');
const C = require('../appsail/cohost-rules');
const R = require('../../short-link/site/rooms/rules.js');

const IDS = { 'ada@x.org': '1001', 'mo@x.org': '1002', 'bo@x.org': '1003' };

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
  return { call, ok, live, rows: (table) => fake.data[table] || [] };
}


const CAN = ['mic', 'door', 'muteEveryone', 'lock', 'whoShares', 'remove', 'personMedia', 'shareStart', 'shareStop', 'layout', 'audience', 'audiencePart', 'chat', 'questions', 'cancelCountdown', 'mark', 'close', 'shareAsk', 'shareAgain', 'presenterChat',
  'display', 'sharePick', 'countdown', 'micPick', 'cameraPick', 'secondCamera', 'background', 'stopSecondCamera',
  'lowerHand', 'audienceReactions', 'recordingReactions', 'shownReactions'];
// The Mac's card waiting for an answer, as it sends it.
const ASK = { id: 'q1', title: 'Share your screen and start recording?', what: 'Keynote', record: true,
  buttons: [{ id: 'start', title: 'Start', main: true }, { id: 'recordWithout', title: 'Record without sharing' }, { id: 'notNow', title: 'Not now' }] };
const roomFacts = (o = {}) => ({
  can: CAN, micOn: true, door: [{ id: 'd1', name: 'Noor' }, { id: 'd2', name: 'Ravi' }],
  people: [{ id: 'me', name: 'Ada', you: true }, { id: 'u1', name: 'Priya', role: 'operator', remove: true }, { id: 'u2', name: 'Omar', role: '', micOn: false, remove: true, sound: 'ask', video: 'stop', hand: 1, lowerHand: true }, { id: 'second-camera', name: 'iPhone', micOn: false, tier: 'team', device: 'camera', stop: true }],
  share: { id: 's1', name: 'Keynote', on: false }, layouts: [{ id: 'same', title: 'Same as my view' }, { id: 'auto', title: 'Auto' }], layout: 'auto',
  audience: { on: false, parts: [{ id: 'chat', title: 'Chat', on: false }] },
  chat: [{ id: 'l1', name: 'Maya', text: 'Hello', at: 1, mine: false }],
  displays: [{ id: 'd1', name: 'LG TV', at: 'display', show: { kind: 'new', title: 'What should it show?', tiles: [] }, choices: ['nothing'] }],
  displayChoices: [{ id: 'nothing', title: 'Nothing', kind: 'nothing', tiles: [] }],
  shares: [{ id: 'whiteboard', name: 'Whiteboard', kind: 'whiteboard', on: false }], countdown: { seconds: 0, choices: [0, 3] },
  microphones: [{ id: 'm1', name: 'Mic' }], roomCameras: [{ id: 'cam1', name: 'Camera', on: true }, { id: 'cam2', name: 'Wide', on: false }],
  secondCameras: [{ id: '', name: 'Off', on: true }, { id: 'cam2', name: 'Wide', on: false }], background: [{ id: 'blur', name: 'Blur', on: false }],
  audienceReactions: false, recordingReactions: false, shownReactions: { list: ['\u{1F44F}'], everything: false },
  close: { token: 't1', title: 'End the room?', text: 'Priya will be disconnected.', button: 'End' }, ...o,
});
// One of each, with arguments the snapshot above allows: the list the Mac's test reads too.
const SHARED = require('./rooms-actions-fixtures.json');
const CALLS = Object.fromEntries(Object.entries(SHARED.commands).map(([type, c]) => [type, c.args]));
const PRESENTERS = [{ id: 'present:p1', name: 'Kiran', lines: [] }];
const FULL = () => roomFacts({ ask: ASK, again: 'LG TV is back.', presenters: PRESENTERS });
const MODERATOR = Object.keys(SHARED.commands).filter((type) => SHARED.commands[type].who === 'mod');

test('the rules: the service and the Mac share one list of room commands', () => {
  // A command added on one side only is caught here, before the Mac refuses it.
  assert.deepStrictEqual(Object.keys(C.ROOM_ACTIONS).sort(), Object.keys(SHARED.commands).sort());
  for (const [type, c] of Object.entries(SHARED.commands)) {
    assert.ok(C.isRoomAction(type), type + ' is not a room command here');
    const def = C.ROOM_ACTIONS[type];
    assert.deepStrictEqual([def.can, def.who], [c.can, c.who], type);
    assert.deepStrictEqual(def.args(c.args), c.args, type);
    const { type: wrong, ...args } = c.wrong;
    assert.ok(!C.isRoomAction(wrong) || C.ROOM_ACTIONS[wrong].args(args) === null, type + ' takes its wrong example');
  }
  const takes = (type, args) => C.ROOM_ACTIONS[type].args(args) !== null;
  const { door, chat, again } = SHARED.limits;
  for (const [n, ok] of [[0, true], [1, false]]) {
    assert.strictEqual(takes('door', { allow: true, ids: Array.from({ length: door + n }, (_, i) => 'd' + i) }), ok, 'door ' + (door + n));
    assert.strictEqual(takes('chatSend', { text: 'x'.repeat(chat + n) }), ok, 'chat ' + (chat + n));
    assert.strictEqual(takes('shareAgain', { words: 'x'.repeat(again + n) }), ok, 'again ' + (again + n));
    const theirs = SHARED.limits.presenterChat;
    assert.strictEqual(takes('presenterChat', { presenter: 'present:p1', text: 'x'.repeat(theirs + n) }), ok, 'presenter ' + (theirs + n));
  }
  for (const choice of SHARED.shareChoices) assert.ok(takes('shareAnswer', { askId: 'q1', choice }), choice);
});

test('the rules: every room control has a call here, none is an everyday action, and each needs the Mac\u2019s word', () => {
  assert.deepStrictEqual(Object.keys(CALLS).sort(), Object.keys(C.ROOM_ACTIONS).sort());
  const owner = { role: 'operator', owner: true };
  for (const [type, args] of Object.entries(CALLS)) {
    assert.ok(!C.ACTION_TYPES.includes(type), type + ' is also an everyday action');
    assert.deepStrictEqual(C.validateRoomAction({ id: 'a', rev: 2, type, ...args }, FULL(), owner), { ok: true, action: { id: 'a', rev: 2, type, ...args } }, type);
    for (const can of [undefined, [], 'mic']) assert.strictEqual(C.validateRoomAction({ id: 'a', type, ...args }, roomFacts({ ask: ASK, presenters: PRESENTERS, can }), owner).status, 409, type + ' with can ' + can);
    const op = C.validateRoomAction({ id: 'a', type, ...args }, FULL(), { role: 'operator' });
    assert.strictEqual(op.ok, type !== 'closeRoom', type + ' from an operator');
    const mod = C.validateRoomAction({ id: 'a', type, ...args }, FULL(), { role: 'moderator' });
    assert.strictEqual(mod.ok, MODERATOR.includes(type), type + ' from a moderator');
    if (!mod.ok) assert.strictEqual(mod.status, 403);
  }
});

test('the rules: only the owner removes an operator; nothing acts on what is no longer there', () => {
  const act = (body, state, who = { role: 'operator' }) => C.validateRoomAction({ id: 'a', ...body }, state || roomFacts(), who);
  assert.strictEqual(act({ type: 'removePerson', personId: 'u1' }).status, 403);
  assert.strictEqual(act({ type: 'removePerson', personId: 'u1' }, null, { role: 'moderator' }).status, 403);
  assert.ok(act({ type: 'removePerson', personId: 'u1' }, null, { role: 'operator', owner: true }).ok);
  assert.strictEqual(act({ type: 'removePerson', personId: 'me' }, null, { role: 'operator', owner: true }).status, 409, 'the host is never removed');
  assert.strictEqual(act({ type: 'removePerson', personId: 'gone' }).status, 409);
  assert.deepStrictEqual(act({ type: 'door', allow: true, ids: ['d2', 'gone', 'd2'] }).action.ids, ['d2']);
  assert.strictEqual(act({ type: 'door', allow: true, ids: ['gone'] }).status, 409);
  for (const stale of [{ type: 'shareStart', shareId: 's0' }, { type: 'closeRoom', token: 't0' }, { type: 'setRoomLayout', layout: 'x' }, { type: 'setAudiencePart', part: 'code', on: true }]) {
    assert.strictEqual(act(stale, null, { role: 'operator', owner: true }).status, 409, stale.type);
  }
  for (const bad of [{ type: 'door', allow: true, ids: [] }, { type: 'door', ids: ['d1'] }, { type: 'setRoomMic', on: 'yes' }, { type: 'chatSend', text: '  ' }, { type: 'chatSend', text: 'x'.repeat(501) }, { type: 'removePerson' }]) {
    assert.strictEqual(act(bad).status, 400, JSON.stringify(bad));
  }
  assert.strictEqual(act({ type: 'chatSend', text: ' two\nlines ' }).action.text, 'two lines');
});

// A running room with everybody in it: the owner, an invited operator, a moderator; the Mac reads what it was sent.
async function room(t, { room: isRoom = true, facts = FULL() } = {}) {
  const s = await service(t);
  const r = await s.live('Design weekly', { room: isRoom, state: facts });
  const join = async (email, role) => {
    const made = (await r.invite(email, role)).body;
    return s.ok(await s.call('POST', `/api/invites/${made.invite.id}/join`, { as: email, body: {} })).body;
  };
  const owner = s.ok(await s.call('POST', `/api/library/sessions/${r.id}/console`, { as: 'ada@x.org', body: {} })).body;
  const seats = { owner, moderator: await join('mo@x.org', 'moderator'), operator: await join('bo@x.org', 'operator') };
  let n = 0;
  const press = (who, type, args) => s.call('POST', `/api/cohost/${r.teamCode}/action?t=${seats[who].cohostToken}`, { as: who === 'owner' ? 'ada@x.org' : who === 'moderator' ? 'mo@x.org' : 'bo@x.org', body: { id: 'p' + ++n, rev: 1, type, ...args } });
  const sent = async () => s.ok(await s.call('GET', `/api/cohost/${r.teamCode}/host/actions?after=0`, { headers: r.host })).body.events.filter((e) => e.type === 'action').map((e) => e.data);
  return { s, r, seats, press, sent };
}

test('the service: each person gets their own controls, and the Mac hears who pressed', async (t) => {
  const { press, sent, seats } = await room(t);
  assert.deepStrictEqual([seats.moderator.role, seats.operator.role], ['moderator', 'operator']);
  for (const [type, args] of Object.entries(CALLS)) {
    const got = await press('moderator', type, args);
    assert.strictEqual(got.status, MODERATOR.includes(type) ? 200 : 403, 'moderator ' + type + ' ' + JSON.stringify(got.body));
  }
  for (const [type, args] of Object.entries(CALLS)) assert.strictEqual((await press('operator', type, args)).status, type === 'closeRoom' ? 403 : 200, 'operator ' + type);
  for (const [type, args] of Object.entries(CALLS)) assert.strictEqual((await press('owner', type, args)).status, 200, 'owner ' + type);
  assert.strictEqual((await press('operator', 'removePerson', { personId: 'u1' })).status, 403);
  assert.strictEqual((await press('owner', 'removePerson', { personId: 'u1' })).status, 200);
  const all = await sent();
  assert.strictEqual(all.length, MODERATOR.length + (Object.keys(CALLS).length - 1) + Object.keys(CALLS).length + 1, 'nothing refused reached the Mac');
  const close = all.filter((a) => a.type === 'closeRoom');
  assert.deepStrictEqual([close.length, close[0].from.owner, close[0].token], [1, true, 't1']);
  assert.ok(all.filter((a) => a.from.id !== seats.owner.id).every((a) => !('owner' in a.from)));
});

test('the service: an older Mac offers nothing, and an everyday session knows none of these', async (t) => {
  const older = await room(t, { facts: {} });
  for (const [type, args] of Object.entries(CALLS)) assert.strictEqual((await older.press('owner', type, args)).status, 409, type);
  assert.deepStrictEqual(await older.sent(), []);
  const everyday = await room(t, { room: false });
  for (const [type, args] of Object.entries(CALLS)) {
    const got = await everyday.press('owner', type, args);
    assert.deepStrictEqual([got.status, got.body], [400, { error: 'unknown action' }], type);
  }
});

test('the service: chat keeps the latest lines to everyone and drops anything marked private; an everyday state is left as sent', async (t) => {
  const lines = Array.from({ length: 60 }, (_, i) => ({ id: 'l' + i, name: 'Maya', text: 'line ' + i, at: i, mine: false }));
  const secret = [{ id: 'p1', name: 'Omar', text: 'only for Ada', privateWith: 'Ada' }, { id: 'p2', name: 'Omar', text: 'only for Priya', to: 'u1' }, { id: 'p3', name: 'Omar', text: 'whisper', private: true }];
  const read = async (w) => w.s.ok(await w.s.call('GET', `/api/cohost/${w.r.teamCode}/poll?t=${w.seats.moderator.cohostToken}&rev=0&ack=0`, { as: 'mo@x.org' })).body.state.chat;
  const rooms = await room(t, { facts: roomFacts({ chat: lines.concat(secret) }) });
  const kept = await read(rooms);
  assert.deepStrictEqual([kept.length, kept[0].id, kept[kept.length - 1].id], [C.CHAT_KEEP, 'l20', 'l59']);
  const everyday = await room(t, { room: false, facts: { chat: secret } });
  assert.deepStrictEqual(await read(everyday), secret);
});

// ---------------------------------------------------------------- what the page offers

const NOW = 1000000000;
const snap = (o = {}) => ({ room: true, sessionName: 'Design weekly', recording: false, paused: false, cameras: [{ id: 'c1', name: 'Camera', on: true }], microphones: [], presenter: { knock: null }, slideCards: [], questions: [{ id: '1', text: 'Q?', status: 'new', votes: 0, created: '1' }], questionsAnytime: true, questionsLink: 'x', clip: { available: false }, ...roomFacts(), ...o });
const model = (o = {}) => ({ state: snap(), room: { host: 'live', recording: 'off', now: NOW }, roomAt: NOW, role: 'operator', own: true, owner: true, narrow: true, chatSeen: '', mac: true, live: true, cohosts: [], myId: 'me', pending: {}, heard: [], notes: {}, panel: null, lastCamera: '', now: NOW, ...o });
// Every press on the page: the room's buttons and their arrows, the strip, and every tab (a laptop's panels hold the same).
function presses(o) {
  const out = [];
  for (const panel of [null, 'controls', 'people', 'chat', 'questions', 'feedback']) {
    const v = R.view(model({ ...o, panel }));
    for (const p of v.cards || [v.panel]) {
      const rows = [].concat(v.bar.filter((b) => !b.choose), ...v.bar.map((b) => ((b.menu || {}).items || []).map((i) => i.press).filter(Boolean)), ...(p.groups || []).flatMap((g) => (g.displays || []).map((d) => d.choices)), p.door || [], p.people || [], p.team || [], p.laptops || [], ...(p.groups || []).map((g) => g.rows));
      for (const x of rows.concat(...rows.map((y) => y.presses || []), ...rows.map((y) => (y.presses || []).flatMap((z) => (z.menu ? z.menu.items.map((i) => i.press) : []))), p.doorAll || [], p.muteAll || [], p.security || [], rows.flatMap((y) => (y.which ? y.dots.concat(y.more, y.all ? { press: y.all } : []).map((d) => d.press) : [])), (v.ask && v.ask.presses) || [])) if (x && x.type) out.push(x);
      if (p.id === 'chat' && p.canWrite) out.push(p.presenter ? { type: 'presenterChat', args: { presenter: p.talk, text: 'Hi' } } : { type: 'chatSend', args: { text: 'Hi' } });
    }
  }
  return out;
}
const offered = (o) => [...new Set(presses(o).map((p) => p.type).filter((t) => C.ROOM_ACTIONS[t]))].sort();
const without = (...types) => Object.keys(CALLS).filter((t) => !types.includes(t)).sort();

test('the page: each person is offered what the service takes from them, and no more', () => {
  const counting = snap({ countingDown: true });
  // A Mac from before Displays and the Share menu: its audience switches and its one share.
  const older = snap({ can: CAN.filter((c) => c !== 'display' && c !== 'sharePick') });
  const all = [...new Set([...offered({}), ...offered({ state: counting }), ...offered({ state: snap({ recording: true }), room: { host: 'live', recording: 'on', takeNo: 1, startedAt: NOW, now: NOW } }), ...offered({ state: snap({ share: { id: 's1', on: true } }) }), ...offered({ state: snap({ ask: ASK }) }), ...offered({ state: older }), ...offered({ state: snap({ recordingReactions: true }) }), ...offered({ state: snap({ again: 'LG TV is back.' }) }), ...offered({ state: snap({ presenters: PRESENTERS }), talk: 'present:p1' })])].sort();
  assert.deepStrictEqual(all, without());
  for (const who of [{ role: 'operator', owner: true }, { role: 'operator', owner: false, own: false }, { role: 'moderator', owner: false, own: false }]) {
    for (const state of [snap(), counting, snap({ share: { id: 's1', on: true }, recording: true }), snap({ ask: ASK }), snap({ again: 'LG TV is back.' })]) {
      for (const p of presses({ ...who, state })) if (C.ROOM_ACTIONS[p.type]) {
        const got = C.validateRoomAction({ id: 'a', type: p.type, ...p.args }, state, who);
        assert.ok(got.ok, who.role + ' is offered ' + p.type + ': ' + got.error);
      }
    }
  }
  const theirs = offered({ role: 'moderator', owner: false, state: snap({ presenters: PRESENTERS }), talk: 'present:p1' });
  assert.deepStrictEqual([...new Set([...offered({ role: 'moderator', owner: false }), ...theirs])].sort(), MODERATOR.slice().sort());
  assert.ok(!offered({ owner: false }).includes('closeRoom'));
});

test('the page: nothing without the Mac\u2019s word, from an older Mac, or while it is quiet', () => {
  assert.deepStrictEqual(offered({ state: snap({ can: undefined }) }), []);
  assert.deepStrictEqual(R.view(model({ state: snap({ can: [], people: undefined, door: undefined }) })).bar.map((b) => b.id), ['camera', 'record']);
  for (const what of CAN) {
    const state = snap({ can: CAN.filter((c) => c !== what), countingDown: what === 'cancelCountdown', share: { id: 's1', on: what === 'shareStop' } });
    for (const t of offered({ state })) assert.notStrictEqual(C.ROOM_ACTIONS[t].can, what, t + ' is offered without ' + what);
  }
  assert.ok(presses({ mac: false }).filter((p) => C.ROOM_ACTIONS[p.type] && p.type !== 'chatSend').every((p) => p.disabled));
  assert.strictEqual(R.view(model({ mac: false, panel: 'chat' })).panel.canWrite, false);
});

test('the page: the operator\u2019s Remove is missing beside an operator', () => {
  const names = (o) => R.view(model({ ...o, panel: 'people' })).panel.people.filter((p) => p.presses.some((x) => x.type === 'removePerson')).map((p) => p.name);
  assert.deepStrictEqual(names({}), ['Omar', 'Priya']);   // Omar's hand is up: first
  assert.deepStrictEqual(names({ owner: false }), ['Omar']);
});

test('the page: what asks first, and in which words', () => {
  const asks = (o) => R.view(model({ ...o, panel: 'controls' })).asks;
  const a = asks({ state: snap({ can: CAN.filter((c) => c !== 'sharePick') }) });
  assert.deepStrictEqual([...new Set(Object.values(a).map((p) => p.type))].sort(), ['closeRoom', 'removePerson', 'setQuestions', 'shareStart', 'stopSecondCamera']);
  assert.match(a.shareStart.confirm.text, /^Your Mac\u2019s screen will be shown to everyone\./);
  assert.match(asks({ own: false, owner: false, state: snap({ can: CAN.filter((c) => c !== 'sharePick') }) }).shareStart.confirm.text, /^The host\u2019s screen will/);
  assert.deepStrictEqual([a.closeRoom.confirm.title, a.closeRoom.confirm.text, a.closeRoom.confirm.presses[0].words], ['End the room?', 'Priya will be disconnected.', 'End']);
  assert.strictEqual(a.questions.confirm.text, '1 question is waiting. It is cleared.');
  assert.ok(!asks({ state: snap({ questions: [] }) }).questions, 'with none waiting, nothing to lose');
  assert.ok(R.view(model({ panel: 'people' })).asks['removePerson:u2'].confirm);
  // One press undoes these: they never ask.
  for (const p of presses({})) if (['setRoomMic', 'door', 'muteEveryone', 'shareStop', 'setRoomLayout', 'setAudience', 'roomMark', 'cancelCountdown'].includes(p.type)) assert.ok(!p.confirm, p.type);
});

test('the page: chat counts what others wrote since it was open; the door counts who waits', () => {
  const chat = [{ id: 'a', text: '1', mine: false }, { id: 'b', text: '2', mine: false }, { id: 'c', text: '3', mine: true }];
  const count = (o, id) => R.view(model({ state: snap({ chat }), ...o })).tabs.find((b) => b.id === id).count;
  assert.deepStrictEqual([count({ chatSeen: '' }, 'chat'), count({ chatSeen: 'a' }, 'chat'), count({ chatSeen: 'c' }, 'chat'), count({ panel: 'chat' }, 'chat')], [2, 1, 0, 0]);
  assert.strictEqual(count({ state: snap({ door: [{ id: 'd1' }, { id: 'd2', waiting: true }] }) }, 'people'), 1);
});

test('the page: a phone has one panel and its tabs; a laptop has any of the dock\u2019s panels, in its order', () => {
  const full = snap({ recording: true }), room = { host: 'live', recording: 'on', takeNo: 1, startedAt: NOW, now: NOW };
  const bare = snap({ can: [], people: undefined, door: undefined, chat: undefined, questions: [], cameras: [] });
  const ids = (v) => v.tabs.map((t) => t.id);
  for (const state of [full, bare]) {
    const phone = R.view(model({ state, room }));
    assert.deepStrictEqual([ids(phone), phone.tab, phone.cards], [['controls', 'chat', 'questions', 'feedback', 'people'], 'controls', null]);
  }
  const wide = (o) => R.view(model({ narrow: false, room, ...o }));
  // Only the panels there is something for, and Chat alone on a first visit.
  const layouts = snap({ can: ['layout'], layouts: [{ id: 'auto', title: 'Auto' }], layout: 'auto', audience: undefined });
  assert.deepStrictEqual(ids(wide({ state: bare })), ['chat', 'questions', 'feedback', 'people']);
  assert.deepStrictEqual(ids(wide({ state: layouts })), ['chat', 'questions', 'feedback', 'people', 'recording']);
  assert.deepStrictEqual(wide({ state: layouts }).cards.map((c) => c.id), ['chat']);
  assert.deepStrictEqual(wide({ state: layouts, open: ['recording', 'people', 'nonsense'] }).cards.map((c) => c.id), ['people', 'recording']);
  assert.deepStrictEqual(wide({ state: layouts, open: [] }).cards, []);
  const who = { state: full, role: 'moderator', own: false, owner: false };
  const mod = wide(who), phone = R.view(model({ ...who, room }));
  assert.deepStrictEqual([ids(mod), mod.cards.map((c) => c.id), mod.panel], [['chat', 'questions', 'feedback', 'people'], ['chat', 'people'], null]);
  assert.deepStrictEqual([phone.tabs.map((t) => t.id), phone.tab, phone.cards], [['chat', 'questions', 'feedback', 'people'], 'chat', null]);
  assert.deepStrictEqual([mod.bar, phone.bar], [[], []]);
});

test('the page: a count sits on a switch only while its panel is closed; the panels keep their room, the picture the most', () => {
  const chat = [{ id: 'a', text: '1', mine: false }];
  const count = (open) => R.view(model({ narrow: false, state: snap({ chat }), open })).tabs.find((t) => t.id === 'chat').count;
  assert.deepStrictEqual([count([]), count(['chat'])], [1, 0]);
  assert.deepStrictEqual([R.stage(false, 1, 1392, 700).max, R.stage(false, 4, 1392, 700).cols, R.stage(false, 4, 1052, 560).cols], [760, 4, 2]);
  for (const [w, h] of [[1392, 700], [1052, 560]]) for (let n = 1; n <= 6; n++) {
    const g = R.stage(true, n, w, h);
    assert.ok(w - g.width - 12 >= w * 0.4 - 1, n + ' panels at ' + w + ' leave the picture ' + (w - g.width));
    assert.ok((g.width - (g.cols - 1) * 12) / g.cols >= 300, n + ' panels at ' + w + ' are narrower than 300');
  }
});

test('the page: layouts and displays are the Mac\u2019s, drawn from its tiles, never twice; a press shows as chosen at once', () => {
  const tiles = [{ x: 0, y: 0, w: 1, h: 1, k: 'person' }];
  const state = snap({ can: ['layout', 'display'], layouts: [{ id: 'auto', title: 'Auto', tiles }, { id: 'auto', title: 'Auto again', tiles }, { id: 'x', title: 'Auto', tiles }, { id: 'sideBySide', title: 'Side by side', tiles }], layout: 'auto',
    displays: [{ id: 'd1', name: 'Desk', show: { kind: 'audience', layout: 'audience:room', title: 'Your room', tiles }, choices: ['audience:room', 'nothing'] }, { id: 'd2', name: 'LG TV', show: { kind: 'new', title: 'What should it show?', tiles: [] }, choices: ['nothing'] }],
    displayChoices: [{ id: 'audience:room', title: 'Your room', kind: 'audience', tiles }, { id: 'nothing', title: 'Nothing', kind: 'nothing', tiles: [] }] });
  const v = R.view(model({ narrow: false, state, open: ['recording', 'displays'], pending: { a: { key: 'setRoomLayout:sideBySide', type: 'setRoomLayout', args: { layout: 'sideBySide' } } } }));
  const [rec, shows] = v.cards;
  assert.deepStrictEqual(rec.cards.map((c) => [c.id, c.chosen]), [['auto', false], ['sideBySide', true]]);
  assert.deepStrictEqual(shows.displays.map((d) => [d.title, d.who, d.open]), [['LG TV was connected. What should it show?', '', true], ['Desk', 'Everyone sees this', false]]);
  assert.deepStrictEqual(shows.displays[1].choices.map((c) => [c.args.displayId, c.args.choice, c.chosen]), [['d1', 'audience:room', true], ['d1', 'nothing', false]]);
});

test('the page: "Same as my view" and Auto are drawn from who is here and what is shared', () => {
  const layouts = [{ id: 'same', title: 'Same as my view', tiles: [] }, { id: 'auto', title: 'Auto', tiles: [{ x: 0, y: 0, w: 1, h: 1, k: 'auto' }] }];
  const people = (n) => Array.from({ length: n }, (_, i) => ({ id: 'p' + i, name: 'P' + i }));
  const kinds = (o) => R.view(model({ narrow: false, open: ['recording'], state: snap({ can: ['layout'], layouts, layout: 'auto', ...o }) })).cards[0].cards.map((c) => c.tiles.map((t) => t.k).join());
  assert.deepStrictEqual(kinds({ people: people(3), shares: [] }), ['person,person,person', 'person']);
  assert.deepStrictEqual(kinds({ people: people(7), shares: [{ id: 's', name: 'Keynote', on: true }] }), ['screen,person,person,person,person', 'screen,person']);
  assert.deepStrictEqual(kinds({ people: people(1), shares: [], slideCards: [{ id: 'presenter', isPresenter: true, onAir: true }] }), ['screen,person', 'screen,person']);
});

test('the page: the count for the tab\u2019s title is what is new and not being looked at', () => {
  const state = snap({ chat: [{ id: 'l1', name: 'Maya', text: 'Hello', at: 1 }], door: [{ id: 'd1', name: 'Noor' }] });
  const at = (o) => R.view(model({ state, role: 'moderator', own: false, owner: false, narrow: false, open: ['chat', 'questions', 'people'], ...o })).unread;
  assert.strictEqual(at({ chatSeen: 'l1' }), 0);
  assert.strictEqual(at({ chatSeen: 'l1', away: true }), 2);   // the question waiting, somebody at the door
  assert.strictEqual(at({ away: true }), 3);
  assert.strictEqual(at({ open: ['chat'], chatSeen: 'l1' }), 2);
});

test('the page: a Moderator has no switch anywhere, and nothing stands above the four', () => {
  const off = snap({ questionsOff: true, questions: [], door: [{ id: 'd1', name: 'Noor' }] });
  const v = R.view(model({ state: off, role: 'moderator', own: false, owner: false, narrow: false, open: ['chat', 'questions', 'feedback', 'people'] }));
  assert.strictEqual(v.strip, null);
  const q = v.cards.find((c) => c.id === 'questions');
  assert.deepStrictEqual([q.empty, q.turnOn], ['Questions are off. The host or an Operator turns them on.', null]);
  assert.ok(!JSON.stringify(v).match(/setQuestions|muteEveryone|setRoomLayout|setAudience/));
  const op = R.view(model({ state: off, own: false, owner: false }));
  assert.deepStrictEqual([op.strip.title, op.strip.presses.map((p) => p.label)], ['Noor is here'.replace('is here', 'wants to come in'), ['Let in', 'Not now']]);
});

// ---------------------------------------------------------------- where today's features meet (day 26, part W)

test('hiding a question asks first, in the Mac\u2019s words', () => {
  const v = R.view(model({ panel: 'questions' })), hide = v.panel.rows[0].presses.find((p) => p.args.action === 'remove');
  assert.deepStrictEqual(hide.confirm, R.PROMPTS.hideQuestion());
  assert.strictEqual(v.asks[hide.key], hide);
  for (const p of v.panel.rows[0].presses) if (p.args.action !== 'remove') assert.ok(!p.confirm, p.label);
});

test('the Mac\u2019s problem is a line on the page, gone when it is gone', () => {
  const at = (o, who) => R.view(model({ state: snap(o), ...who }));
  assert.strictEqual(at({ alert: 'Greenroom can\u2019t hear you.' }).alert, 'Greenroom can\u2019t hear you.');
  assert.strictEqual(at({ alert: 'Greenroom can\u2019t hear you.' }, { role: 'moderator', owner: false }).alert, 'Greenroom can\u2019t hear you.');
  for (const o of [{}, { alert: '' }, { alert: 5 }]) assert.strictEqual(at(o).alert, '');
  assert.strictEqual(R.view(model({ state: null })).alert || '', '');
});

test('the Mac\u2019s waiting card is the same question here, and Record is not shown as idle', () => {
  const v = R.view(model({ state: snap({ ask: ASK }) }));
  assert.deepStrictEqual([v.ask.title, v.ask.what, v.ask.presses.map((p) => p.label)], [ASK.title, 'Keynote', ['Start', 'Record without sharing', 'Not now']]);
  assert.deepStrictEqual(v.ask.presses.map((p) => [p.type, p.args.askId, p.args.choice]), [['shareAnswer', 'q1', 'start'], ['shareAnswer', 'q1', 'recordWithout'], ['shareAnswer', 'q1', 'notNow']]);
  assert.strictEqual(new Set(v.ask.presses.map((p) => p.key)).size, 3, 'each waits on its own');
  const record = v.bar.find((b) => b.id === 'record');
  assert.deepStrictEqual([record.label, record.status, record.type], ['Not recording yet', true, undefined]);
  assert.ok(!v.bar.some((b) => b.id === 'share'), 'one question, one place');
  const share = R.view(model({ state: snap({ ask: { ...ASK, record: false } }) }));
  assert.strictEqual(share.bar.find((b) => b.id === 'record').type, 'record', 'a question about sharing alone leaves Record');
  for (const who of [{ role: 'moderator', owner: false }, { state: snap({ ask: ASK, can: CAN.filter((c) => c !== 'shareAsk') }) }, { state: snap() }]) {
    assert.strictEqual(R.view(model({ state: snap({ ask: ASK }), ...who })).ask, null);
  }
  assert.ok(R.view(model({ state: snap({ ask: ASK }), mac: false })).ask.presses.every((p) => p.disabled));
});

test('the service: the card\u2019s answer comes from the owner or an operator, and only for the card that is up', async (t) => {
  const act = (body, who = { role: 'operator' }) => C.validateRoomAction({ id: 'a', type: 'shareAnswer', ...body }, FULL(), who);
  assert.strictEqual(act({ askId: 'q0', choice: 'start' }).status, 409);
  assert.strictEqual(act({ askId: 'q1', choice: 'share' }).status, 409, 'a button the card does not have');
  assert.strictEqual(act({ askId: 'q1' }).status, 400);
  assert.strictEqual(act({ askId: 'q1', choice: 'start' }, { role: 'moderator' }).status, 403);
  // A moderator is not sent the card at all.
  const w = await room(t);
  const read = async (who, as) => w.s.ok(await w.s.call('GET', `/api/cohost/${w.r.teamCode}/poll?t=${w.seats[who].cohostToken}&rev=0&ack=0`, { as })).body.state;
  assert.strictEqual((await read('moderator', 'mo@x.org')).ask, undefined);
  assert.strictEqual((await read('operator', 'bo@x.org')).ask.id, 'q1');
  assert.strictEqual((await read('owner', 'ada@x.org')).ask.id, 'q1');
});

test('"LG TV is back." is the Mac\u2019s line in the question\u2019s place, for the owner and operators, with both answers', () => {
  const state = (o) => snap({ again: 'LG TV is back.', ...o });
  const v = R.view(model({ state: state() }));
  assert.deepStrictEqual([v.ask.title, v.ask.what, v.ask.presses.map((p) => [p.label, p.type, p.args.words, p.kind])],
    ['LG TV is back.', '', [['Share again', 'shareAgain', 'LG TV is back.', 'main'], ['Not now', 'shareAgainNotNow', 'LG TV is back.', 'wayOut']]]);
  assert.strictEqual(new Set(v.ask.presses.map((p) => p.key)).size, 2, 'each waits on its own');
  assert.strictEqual(v.bar.find((b) => b.id === 'record').type, 'record', 'it is no question about recording');
  // One place: the Mac\u2019s question wins it.
  assert.strictEqual(R.view(model({ state: state({ ask: ASK }) })).ask.title, ASK.title);
  // A moderator, an older Mac (no word, or no line): nothing.
  for (const who of [{ role: 'moderator', owner: false }, { state: state({ can: CAN.filter((c) => c !== 'shareAgain') }) }, { state: state({ again: undefined }) }, { state: state({ again: 7 }) }]) {
    assert.strictEqual(R.view(model({ state: state(), ...who })).ask, null);
  }
});

test('the service: Share again is for who may share, only for the line that is up, and a moderator is not sent it', async (t) => {
  for (const type of ['shareAgain', 'shareAgainNotNow']) {
    const act = (body, who = { role: 'operator' }) => C.validateRoomAction({ id: 'a', type, ...body }, FULL(), who);
    assert.strictEqual(act({ words: 'Projector is back.' }).status, 409);
    assert.strictEqual(act({}).status, 400);
    assert.strictEqual(act({ words: 'x'.repeat(201) }).status, 400);
    assert.strictEqual(act({ words: 'LG TV is back.' }, { role: 'moderator' }).status, 403);
    assert.strictEqual(C.validateRoomAction({ id: 'a', type, words: 'LG TV is back.' }, roomFacts({ again: undefined }), { role: 'operator' }).status, 409, 'gone since');
    assert.strictEqual(C.validateAction({ id: 'a', type, words: 'LG TV is back.' }).error, 'unknown action', 'everyday sessions are as they were');
  }
  const w = await room(t);
  const read = async (who, as) => w.s.ok(await w.s.call('GET', `/api/cohost/${w.r.teamCode}/poll?t=${w.seats[who].cohostToken}&rev=0&ack=0`, { as })).body.state;
  assert.strictEqual((await read('moderator', 'mo@x.org')).again, undefined);
  assert.strictEqual((await read('operator', 'bo@x.org')).again, 'LG TV is back.');
});

test('after Stop: Saved with the length once the Mac says so, and the failure when it could not', () => {
  const at = (o) => R.view(model({ state: snap(o) })).saved;
  assert.strictEqual(at({ saved: { id: 's.1', seconds: 754 } }), 'Saved on your Mac, 12:34');
  assert.strictEqual(R.view(model({ state: snap({ saved: { id: 's.1', seconds: 754 } }), own: false, owner: false })).saved, 'Saved, 12:34');
  assert.strictEqual(at({ saved: { id: 'none', seconds: 0, failed: true } }), 'Nothing usable was saved.');
  for (const o of [{}, { saved: null }, { saving: true, saved: { id: 's.1', seconds: 9 } }, { recording: true, saved: { id: 's.1', seconds: 9 } }, { countingDown: true, saved: { id: 's.1', seconds: 9 } }]) assert.strictEqual(at(o), '', JSON.stringify(o));
});

// ---------- private conversations (day-27-one-chat)
const msg = (id, from, to, text, at) => ({ kind: 'message', id, seq: at, from: { id: from, name: from === 'host' ? 'Ada' : 'Priya' }, to, text, at });
const helper = (o = {}) => model({ own: false, owner: false, myId: 'me', panel: 'chat', cohosts: [{ id: 'me', name: 'Lee', role: 'moderator' }, { id: 'p', name: 'Priya', role: 'operator' }, { id: 'o', name: 'Ada', role: 'operator', owner: true }], messages: {}, seen: {}, talk: '', names: {}, state: snap({ chat: [{ id: 'c1', name: 'Maya', text: 'To everyone', at: 1 }] }), ...o });
const two = () => [msg('m1', 'host', 'me', 'from the host', 2), msg('m2', 'me', 'p', 'to Priya', 3), msg('m3', 'p', 'me', 'from Priya', 4), msg('m4', 'p', 'x', 'not yours', 5)].reduce((all, r) => R.message(all, r, 'me'), {});

test('private conversations: one with each person by id, never in Everyone, newest first', () => {
  const all = R.view(helper({ messages: two() })).panel;
  assert.deepStrictEqual(all.rows.map((l) => l.text), ['To everyone']);
  assert.deepStrictEqual(all.chips.map((c) => [c.label, c.count]), [['Everyone', 0], ['Priya', 1], ['Ada', 1]]);
  assert.deepStrictEqual(all.menu.map((w) => w.head || [w.id, w.role]), ['Participants', ['host', 'Host'], 'Team', ['p', 'Operator']]);
  const priya = R.view(helper({ messages: two(), talk: 'p' })).panel;
  assert.deepStrictEqual([priya.rows.map((l) => l.text), priya.place, priya.private, priya.canWrite], [['to Priya', 'from Priya'], 'Message Priya', true, true]);
  assert.strictEqual(R.view(helper({ talk: 'host' })).panel.empty, 'Only you and the host see this.');
});

test('private conversations: somebody who left stays readable and cannot be written to; a quiet Mac stops only Everyone', () => {
  const gone = R.view(helper({ messages: two(), talk: 'p', cohosts: [], names: { p: 'Priya' } })).panel;
  assert.deepStrictEqual([gone.rows.length, gone.place, gone.canWrite], [2, 'Priya has left', false]);
  assert.strictEqual(R.view(helper({ talk: 'p', mac: false })).panel.canWrite, true);
  assert.strictEqual(R.view(helper({ mac: false })).panel.canWrite, false);
  assert.strictEqual(R.view(helper({ talk: 'p', live: false })).panel.canWrite, false);
});

test('private conversations: the owner’s own page is the host’s, so it has none; People says who can be written to', () => {
  const own = R.view(helper({ own: true, owner: true }));
  assert.deepStrictEqual([own.panel.chips, own.panel.menu], [[], []]);
  const panel = R.view(helper({ panel: 'people', cohosts: [{ id: 'me', name: 'Lee', role: 'moderator' }, { id: 's', name: 'Sam', role: 'moderator', signedIn: false }] })).panel;
  const told = (p) => [p.name, p.line, p.presses.filter((x) => x.talk).map((x) => x.talk)];
  assert.deepStrictEqual(panel.people.slice(0, 1).map(told), [['Ada', 'Host', ['host']]]);
  assert.deepStrictEqual(panel.team.map(told), [['Lee', 'Moderator, you', []], ['Sam', 'Moderator', ['s']], ['iPhone', 'Second camera \u00B7 Muted', []]]);
});

// Day 28: Participants and Team. The Mac says who is Team (`tier`).
test('the Team is its own group: presenters, the second camera, moderators and operators; a role in the room is a tag', () => {
  const people = [
    { id: 'you', name: 'Ada', you: true, micOn: true },
    { id: 'u1', name: 'Maya', role: 'moderator', micOn: false, remove: true },
    { id: 'crew:s', name: 'Sam', role: 'operator', micOn: false, tier: 'team', remove: true },
    { id: 'direct:p', name: 'Kiran', role: '', micOn: false, away: true, tier: 'team' },
    { id: 'laptop:2', name: 'Lee\u2019s laptop', role: '', micOn: false, tier: 'team' },
    { id: 'second-camera', name: 'iPhone', role: '', micOn: false, tier: 'team' },
    { id: 'joining:7', name: 'Asha', role: '', micOn: false, tier: 'team' },
  ];
  const of = (o) => R.view(helper({ panel: 'people', own: true, owner: true, role: 'operator', cohosts: [], state: snap({ can: CAN, people, ...o }) })).panel;
  const lines = (list) => list.map((p) => [p.name, p.line]);
  assert.deepStrictEqual(lines(of().people), [['Ada', 'Host, you'], ['Maya', 'Moderator \u00B7 Muted']]);
  assert.deepStrictEqual(lines(of().team), [['Sam', 'Operator'], ['Kiran', 'Presenter \u00B7 Away'], ['Lee\u2019s laptop', 'Presenter'], ['iPhone', 'Second camera \u00B7 Muted'], ['Asha', 'Joining']]);
  // A laptop with a box of its own is not listed twice.
  const boxed = of({ slideCards: [{ id: 'presenter', title: 'Lee\u2019s laptop', name: 'Lee\u2019s laptop', isPresenter: true, slot: 2 }] });
  assert.deepStrictEqual([boxed.laptops.map((l) => l.name), boxed.team.map((p) => p.name)], [['Lee\u2019s laptop'], ['Sam', 'Kiran', 'iPhone', 'Asha']]);
  // The one laptop with a card that names it otherwise is still the same laptop.
  assert.deepStrictEqual(of({ slideCards: [{ id: 'presenter', title: 'Presenter screen', isPresenter: true }] }).team.map((p) => p.name), ['Sam', 'Kiran', 'iPhone', 'Asha']);
});

test('an older Mac says no tier: everyone it lists is a participant, and moderators and operators are still the Team', () => {
  const state = snap({ people: [{ id: 'you', name: 'Ada', you: true, micOn: true }, { id: 'u1', name: 'Maya', role: '', micOn: true }, { id: 'u2', name: 'Kiran', role: '', micOn: false, away: true }] });
  const panel = R.view(helper({ panel: 'people', state, cohosts: [{ id: 'me', name: 'Lee', role: 'moderator' }] })).panel;
  assert.deepStrictEqual(panel.people.map((p) => [p.name, p.line]), [['Ada', 'Host'], ['Maya', 'Participant'], ['Kiran', 'Presenter \u00B7 Away']]);
  assert.deepStrictEqual(panel.team.map((p) => p.name), ['Lee']);
  const none = R.view(helper({ panel: 'people', own: true, owner: true, role: 'operator', cohosts: [], state })).panel;
  assert.deepStrictEqual([none.team, none.laptops], [[], []]);
});

// Day 28: the second camera is stopped from here. `device` says which row it is, `stop` that the Mac can.
test('the second camera\u2019s row can be stopped by an operator, asked first; any other paired phone reads "Phone"', () => {
  const people = [
    { id: 'you', name: 'Ada', you: true, micOn: true },
    { id: 'second-camera', name: 'iPhone', role: '', micOn: false, tier: 'team', device: 'camera', stop: true },
    { id: 'phone.1', name: 'Hall phone', role: '', micOn: false, tier: 'team', device: 'phone' },
  ];
  const of = (o, more = {}) => R.view(model({ panel: 'people', state: snap({ people, ...more }), ...o }));
  const team = (v) => v.panel.team.filter((p) => p.id === 'second-camera' || p.id === 'phone.1');
  for (const who of [{}, { own: false, owner: false }]) {
    const v = of(who), [camera, phone] = team(v);
    assert.deepStrictEqual([camera.line, phone.line], ['Second camera \u00B7 Muted', 'Phone']);
    assert.deepStrictEqual([camera.presses.map((p) => p.label), phone.presses], [['Stop using this camera'], []]);
    const q = v.asks[camera.presses[0].key].confirm;
    assert.deepStrictEqual([q.title, R.order(q.presses).map((i) => q.presses[i].words), camera.presses[0].args], ['Stop using iPhone as the second camera?', ['Stop using it', 'Cancel'], {}]);
  }
  const none = (v) => assert.deepStrictEqual(team(v)[0].presses, []);
  none(of({ role: 'moderator', own: false, owner: false }));
  none(of({}, { can: CAN.filter((c) => c !== 'stopSecondCamera') }));
  none(of({}, { people: people.map(({ stop, device, ...p }) => p) }));
});

// Private messages last as long as the room is open (27 Dec). Everything else of the session stays, and an everyday session keeps its messages.
for (const room of [true, false]) test(`the end of ${room ? 'a room removes' : 'an everyday session keeps'} its private messages`, async (t) => {
  const s = await service(t);
  const a = await s.live('Book reading', { room });
  const made = (await a.invite('mo@x.org', 'moderator')).body;
  const mo = s.ok(await s.call('POST', `/api/invites/${made.invite.id}/join`, { as: 'mo@x.org', body: {} })).body;
  const wrote = s.ok(await s.call('POST', `/api/cohost/${a.teamCode}/message?t=${mo.cohostToken}`, { as: 'mo@x.org', body: { cid: 'pm-0001', to: 'host', text: 'Only for you' } }));
  assert.strictEqual(wrote.body.record.text, 'Only for you');
  const kept = () => s.rows('SessionEvent').filter((x) => x.kind === 'message').length;
  const others = () => s.rows('SessionEvent').filter((x) => x.kind !== 'message').length;
  assert.strictEqual(kept(), 1);
  const before = others();
  if (room) s.ok(await s.call('POST', `/api/cohost/${a.teamCode}/state`, { headers: a.host, body: { rev: 3, state: { recording: false } } }));   // the last picture has no room
  await a.close();
  for (let i = 0; i < 50 && room && kept(); i++) await new Promise((r) => setTimeout(r, 20));
  assert.strictEqual(kept(), room ? 0 : 1);
  assert.ok(others() >= before, 'nothing else goes');
});

test('a presenter\u2019s conversation: one for each, shared by the helpers, with who wrote each line', () => {
  const lines = [
    { id: 'a', by: 'presenter', name: 'Kiran', text: 'Ready', at: 1 },
    { id: 'b', by: 'host', name: 'Ada', role: 'host', text: 'Go', at: 2 },
    { id: 'c', by: 'me', name: 'Ravi', role: 'moderator', text: 'Speak up', at: 3 },
    { id: 'd', by: 'o', name: 'Omar', role: 'operator', text: 'Lights', at: 4 },
  ];
  const state = snap({ can: CAN, presenters: [{ id: 'present:p1', name: 'Kiran', lines }] });
  const helper = { state, own: false, owner: false, role: 'moderator', panel: 'chat', talk: 'present:p1', seen: {}, messages: {} };
  const chatOf = (o) => { const v = R.view(model(o)); return v.panel || v.cards.find((x) => x.id === 'chat'); };
  const p = chatOf(helper);
  assert.strictEqual(p.note, 'You, Moderators and Operators see this.');
  assert.deepStrictEqual(p.rows.map((l) => l.name), ['Kiran', 'Ada, Host', 'You', 'Omar, Operator']);
  assert.strictEqual(p.canWrite, true);
  assert.ok(p.menu.some((w) => w.id === 'present:p1' && w.role === 'Presenter'));
  assert.ok(p.chips.some((c) => c.id === 'present:p1' && c.label === 'Kiran'));
  // Lines of others not yet read are counted, on the chip from another conversation.
  const away = chatOf({ ...helper, talk: '' }).chips.find((c) => c.id === 'present:p1');
  assert.strictEqual(away.count, 3);
  // They left: the box says so and takes nothing.
  const gone = chatOf({ ...helper, state: snap({ can: CAN.filter((c) => c !== 'presenterChat'), presenters: [] }), names: { 'present:p1': 'Kiran' } });
  assert.deepStrictEqual([gone.canWrite, gone.place], [false, 'Kiran has left']);
  assert.strictEqual(C.validateRoomAction({ id: 'a', type: 'presenterChat', presenter: 'present:p1', text: 'hi' }, roomFacts({ presenters: [] }), { role: 'moderator' }).error, 'Not sent. They have left.');
});

test('the service: an operator’s picks go through only for what the Mac listed, and a moderator is sent none of it', async (t) => {
  const { s, r, seats, press } = await room(t);
  const read = async (who, as) => s.ok(await s.call('GET', `/api/cohost/${r.teamCode}/poll?t=${seats[who].cohostToken}&rev=0&ack=0`, { as })).body.state;
  const theirs = await read('moderator', 'mo@x.org');
  for (const k of ['displays', 'displayChoices', 'shares', 'countdown', 'roomCameras', 'secondCameras', 'background']) assert.strictEqual(theirs[k], undefined, k);
  assert.strictEqual((await read('operator', 'bo@x.org')).displays.length, 1);
  // Stopping the second camera is an operator's: a moderator sees the row and neither its Stop nor the command.
  assert.deepStrictEqual(theirs.people.filter((p) => p.stop), []);
  assert.strictEqual((await read('operator', 'bo@x.org')).people.filter((p) => p.stop).length, 1);
  assert.strictEqual((await press('moderator', 'stopSecondCamera', {})).status, 403);
  const picks = Object.entries(SHARED.commands).filter(([type]) => /^room(Display|Share|Countdown|MicPick|CameraPick|SecondCamera|Background)$/.test(type));
  assert.strictEqual(picks.length, 7);
  for (const [type, c] of picks) {
    assert.strictEqual((await press('moderator', type, c.args)).status, 403, type);
    const key = Object.keys(c.args).find((k) => k !== 'displayId');
    const no = await press('operator', type, { ...c.args, [key]: key === 'seconds' ? 59 : 'gone' });
    assert.deepStrictEqual([no.status, no.body.error], [409, 'That changed. Press again.'], type);
  }
});

// Day 28: one person's sound and camera. An Operator's, by what the Mac says of that person now.
test('a person\u2019s sound and camera: offered by their state, to an Operator only', () => {
  const state = snap({ people: [{ id: 'a', name: 'Maya', sound: 'mute', video: 'stop' }, { id: 'b', name: 'Omar', sound: 'ask', video: 'ask' }, { id: 'c', name: 'Noor' }] });
  const rows = (o = {}) => Object.fromEntries(R.view(model({ state, panel: 'people', ...o })).panel.people.map((p) => [p.name, p.presses.filter((x) => x.menu).flatMap((x) => x.menu.items.map((i) => i.name))]));
  assert.deepStrictEqual(rows(), { Maya: ['Mute', 'Turn off camera'], Omar: ['Ask to unmute', 'Ask to turn on camera'], Noor: [] });
  assert.ok(Object.values(rows({ role: 'moderator', owner: false, own: false })).every((x) => !x.length));
  const act = (personId, what, who = { role: 'operator' }) => C.validateRoomAction({ id: 'x', type: 'personMedia', personId, what }, state, who).status || 200;
  assert.deepStrictEqual([act('a', 'mute'), act('a', 'askUnmute'), act('b', 'askVideo'), act('b', 'stopVideo'), act('c', 'mute'), act('gone', 'mute'), act('a', 'mute', { role: 'moderator' })], [200, 409, 200, 409, 409, 409, 403]);
});

test('the service: a Moderator is not told what could be done to a person', async (t) => {
  const { s, r, seats } = await room(t);
  const people = async (who, as) => s.ok(await s.call('GET', `/api/cohost/${r.teamCode}/poll?t=${seats[who].cohostToken}&rev=0&ack=0`, { as })).body.state.people;
  assert.ok((await people('operator', 'bo@x.org')).some((p) => p.sound === 'ask'));
  assert.ok((await people('moderator', 'mo@x.org')).every((p) => !('sound' in p) && !('video' in p)));
});

// ---- day 28: reactions and raised hands
test('a hand is lowered only where the Mac says it can; a moderator may, and never turns the Reactions switches', () => {
  const act = (body, state, who = { role: 'moderator' }) => C.validateRoomAction({ id: 'a', ...body }, state || roomFacts(), who);
  assert.ok(act({ type: 'lowerHand', personId: 'u2' }).ok);
  assert.strictEqual(act({ type: 'lowerHand', personId: 'u1' }).status, 409, 'no hand, or one this Mac cannot lower');
  assert.strictEqual(act({ type: 'lowerHand', personId: 'gone' }).status, 409);
  for (const type of ['setAudienceReactions', 'setRecordingReactions']) assert.strictEqual(act({ type, on: true }).status, 403, type);
});
test('a moderator\u2019s snapshot keeps the reactions and hands and loses the two switches, off or on', async (t) => {
  const facts = FULL();
  facts.crowd = [{ emoji: '\u{1F44F}', count: 12 }];
  facts.people[2].reaction = '\u{1F389}';
  Object.assign(facts, { audienceReactions: false, recordingReactions: false, shownReactions: { list: [], everything: false } });
  const s = await room(t, { facts });
  const seen = async (who) => (await s.s.call('GET', `/api/cohost/${s.r.teamCode}/poll?t=${who.cohostToken}&rev=0`, {})).body.state;
  const mod = await seen(s.seats.moderator), op = await seen(s.seats.operator);
  assert.deepStrictEqual(mod.crowd, facts.crowd);
  const omar = mod.people.find((p) => p.id === 'u2');
  assert.deepStrictEqual([omar.reaction, omar.hand, omar.lowerHand], ['\u{1F389}', 1, true]);
  assert.ok(!('audienceReactions' in mod) && !('recordingReactions' in mod) && !('shownReactions' in mod));
  assert.deepStrictEqual(op.shownReactions, facts.shownReactions);
  assert.deepStrictEqual([op.audienceReactions, op.recordingReactions], [false, false]);
});

test('the page: hands go to the top in their order, the emoji stay only while the Mac is heard, a switch is an Operator’s', () => {
  const state = snap({
    crowd: [{ emoji: '\u{1F44F}', count: 12 }, { emoji: '\u{1F389}', count: 1 }],
    people: [{ id: 'me', name: 'Ada', you: true, reaction: '\u{1F44D}' }, { id: 'u1', name: 'Priya' }, { id: 'u2', name: 'Omar', hand: 2, lowerHand: true }, { id: 'u3', name: 'Maya', hand: 1 }],
  });
  const view = (o) => R.view(model({ state, ...o, panel: 'people' }));
  const rows = view({}).panel.people;
  assert.deepStrictEqual(rows.map((p) => [p.name, p.hand, p.reaction]), [['Ada', 0, '\u{1F44D}'], ['Maya', 1, ''], ['Omar', 2, ''], ['Priya', 0, '']]);
  assert.deepStrictEqual(rows.map((p) => p.presses.some((x) => x.type === 'lowerHand')), [false, false, true, false], 'only where the Mac can');
  assert.strictEqual(view({ narrow: false }).tabs.find((t) => t.id === 'people').hands, 2);
  assert.deepStrictEqual(view({}).crowd.map((g) => [g.text, g.spoken]), [['\u{1F44F} 12', '12 claps from the audience'], ['\u{1F389}', '1 cheer from the audience']]);
  const quiet = view({ mac: false });
  assert.deepStrictEqual([quiet.crowd, quiet.panel.people[0].reaction, quiet.panel.people[1].hand], [[], '', 1]);
  const mod = { role: 'moderator', owner: false, own: false };
  assert.ok(presses({ ...mod, state }).some((p) => p.type === 'lowerHand'));
  assert.ok(!presses({ ...mod, state }).some((p) => /Reactions$/.test(p.type)));
  const flips = presses({ state }).filter((p) => /Reactions$/.test(p.type));
  assert.deepStrictEqual([...new Set(flips.map((p) => p.type + ':' + p.label + ':' + p.args.on))].sort(), ['setAudienceReactions:Reactions:true', 'setRecordingReactions:Reactions:true']);
  const older = R.view(model({ state: snap({ can: CAN, audienceReactions: undefined, recordingReactions: undefined, people: [{ id: 'u1', name: 'Priya' }] }), panel: 'people' }));
  assert.deepStrictEqual([older.crowd, older.panel.people.map((p) => [p.hand, p.reaction, p.presses.length]).flat().slice(0, 2)], [[], [0, '']]);
});

test('which reactions show: an operator\u2019s, the whole choice, one emoji each', () => {
  const st = snap({ can: CAN.concat('shownReactions'), shownReactions: { list: ['\u{1F44F}'], everything: false } });
  const send = (body, who) => C.validateRoomAction({ id: 'a1', type: 'setShownReactions', ...body }, st, who || { role: 'operator', owner: false });
  assert.deepStrictEqual(send({ list: ['\u{1F44F}', '\u2764', '\u2764\uFE0F', '\u{1F44D}\u{1F3FD}'], everything: true }).action.list, ['\u{1F44F}', '\u2764\uFE0F', '\u{1F44D}\u{1F3FD}']);
  assert.deepStrictEqual(send({ list: [], everything: false }).action.list, []);
  assert.strictEqual(send({ list: [], everything: false }, { role: 'moderator' }).status, 403);
  for (const bad of [{ list: ['hi'], everything: false }, { list: ['\u{1F44F}\u{1F44F}'], everything: false }, { list: '\u{1F44F}', everything: false },
    { list: [1], everything: false }, { list: Array(25).fill('\u{1F44F}'), everything: false }, { list: [] }, { everything: true }]) assert.strictEqual(send(bad).status, 400, JSON.stringify(bad));
});

test('which reactions show on the page: under each switch while on, for an operator', () => {
  const state = snap({ can: CAN.concat('shownReactions'), audienceReactions: true, recordingReactions: false,
    shownReactions: { list: ['\u{1F44F}', '\u2764\uFE0F'], everything: false, came: [{ emoji: '\u2764', count: 9 }, { emoji: '\u{1F525}', count: 2 }, { emoji: '\u{1F62E}\u{1F3FD}', count: 5 }] } });
  const all = (over) => R.view(model(Object.assign({ state, narrow: false, open: ['recording', 'displays'] }, over))).cards.flatMap((p) => p.rows || []).filter((r) => r.which);
  const rows = all();
  assert.deepStrictEqual(rows.map((r) => r.place), ['audience']);   // Recording\u2019s switch is off
  const row = rows[0];
  assert.deepStrictEqual(row.dots.map((d) => [d.emoji, d.on, d.count]), [['\u{1F44F}', true, 0], ['\u2764\uFE0F', true, 0], ['\u{1F62E}\u{1F3FD}', false, 5], ['\u{1F525}', false, 2]]);
  assert.deepStrictEqual(row.dots[0].press.args, { list: ['\u2764\uFE0F'], everything: false });
  assert.deepStrictEqual(row.dots[3].press.args.list, ['\u{1F44F}', '\u2764\uFE0F', '\u{1F525}']);
  assert.ok(!row.more.some((d) => ['\u{1F44F}', '\u{1F525}'].includes(d.emoji)));
  // The next press builds on the one still on its way.
  const next = all({ pending: { a: { type: 'setShownReactions', key: 'x', args: { list: [], everything: false } } } })[0];
  assert.deepStrictEqual([next.now, next.none], ['None', 'None will show.']);
  assert.deepStrictEqual(all({ pending: { a: { type: 'setShownReactions', key: 'x', args: { list: [], everything: true } } } })[0].dots, []);
  assert.deepStrictEqual(all({ role: 'moderator', open: ['people'] }), []);
});

test('the picture is named for what it is: the recording, or the audience screen while the Mac draws one', () => {
  const pics = (state, o = {}) => R.view(model({ state: snap(state), picNamed: true, ...o })).pics;
  const two = { previews: ['recording', 'audience'] };
  assert.deepStrictEqual(pics({ previews: ['recording'] }), { two: false, pick: 'recording', rolling: false, names: { recording: 'Recording preview', audience: 'Audience screen' } });
  assert.strictEqual(pics({ previews: ['recording'], recording: true }).names.recording, 'Recording');
  assert.strictEqual(pics({ previews: ['recording'], recording: true }).rolling, true);
  assert.strictEqual(pics(two).two, true);
  assert.strictEqual(pics(two).pick, 'recording', 'the recording to begin with');
  assert.strictEqual(pics(two, { picture: 'audience' }).pick, 'audience');
  assert.strictEqual(pics({ previews: ['recording'] }, { picture: 'audience' }).pick, 'recording', 'the screen went: back by itself');
  assert.strictEqual(pics(two, { picNamed: false, picture: 'audience' }).two, false, 'an older service cannot tell the two apart');
  assert.strictEqual(pics(two, { role: 'moderator' }).two, false);
  // An older Mac lists none, and sends the host's own view.
  assert.deepStrictEqual([pics({ recording: true }).two, pics({}).names.recording, pics({}).rolling], [false, 'Your view on the Mac', false]);
  assert.strictEqual(pics({}, { own: false }).names.recording, 'The host\u2019s view');
});
