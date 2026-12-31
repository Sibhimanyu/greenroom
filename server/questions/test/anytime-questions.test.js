'use strict';
// A room's questions before anything records (`anytime`): taken whenever Questions is on, not kept unless a take has them, deleted
// when the session ends. Over the real store and the in-memory Data Store, with two instances sharing it.
const test = require('node:test');
const assert = require('node:assert');
const Module = require('module');
// store.js asks for the Catalyst SDK at the top and these tests never call it: a stand-in where it isn't installed.
try { require.resolve('zcatalyst-sdk-node'); } catch (_) {
  const load = Module._load;
  Module._load = function (req, ...rest) { return req === 'zcatalyst-sdk-node' ? {} : load.apply(this, [req, ...rest]); };
}
const { handle, keepOnScreen } = require('../appsail/core');
const { makeStore } = require('../appsail/store');
const { makeTables } = require('../appsail/tables');
const { makeViewCache } = require('../appsail/viewcache');
const { sweep } = require('../functions/cleanup/sweep');
const { makeFakeDatastore } = require('./fake-datastore');

const DEVICE = 'device-one-0000';
const OTHER = 'device-two-0000';

async function world({ missingColumns } = {}) {
  const fake = makeFakeDatastore({ tables: { QSession: [], Question: [], QVote: [] }, missingColumns });
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds }));
  const history = [];   // what reached the session's history
  let recording = false, clock = 1_000_000;
  const instances = [makeViewCache(), makeViewCache()];
  // Each instance has its own cache; a change on one drops the other's copy, as the fan-out hint does.
  const on = (i) => async (method, path, body, host) => handle({
    method, path: '/api/questions' + path, body, store, now: (clock += 1000), cache: instances[i],
    headers: host ? { 'x-host-key': host } : {}, query: method === 'GET' ? { deviceId: DEVICE } : {},
    hint: (code) => instances[1 - i].invalidate(code),
    gate: async () => (recording === 'unknown' ? { unavailable: true } : recording ? null : { ok: false, phase: 'before' }),
    onQuestion: async (e) => { history.push({ kind: e.kind, qid: e.qid }); },
  });
  const a = on(0), b = on(1);
  const made = (await a('POST', '/session', { teamCode: true })).body;
  return {
    a, b, fake, store, history, code: made.code, key: made.hostKey,
    record(on) { recording = on; },
    open: (extra, at = a) => at('POST', `/session/${made.code}/open`, extra, made.hostKey),
    ask: (text, at = a, device = DEVICE) => at('POST', `/session/${made.code}/question`, { text, name: 'Mira', deviceId: device }),
    list: (at = a) => at('GET', `/session/${made.code}/questions`, undefined, made.hostKey),
    publicList: (at = a) => at('GET', `/session/${made.code}/public`),
    status: (id, status, at = a) => at('POST', `/question/${id}/status`, { status }, made.hostKey),
    end: (at = a) => at('POST', `/session/${made.code}/close`, { end: true }, made.hostKey),
    rows: () => fake.data.Question || [],
    onScreenAtStart: () => keepOnScreen({ store, code: made.code, onQuestion: async (e) => history.push({ kind: e.kind, qid: e.qid }), now: clock }),
  };
}

test('without the flag nothing changes: refused until a take runs, no new fields anywhere', async () => {
  const w = await world();
  const opened = await w.open({});
  assert.deepEqual(Object.keys(opened.body).sort(), ['open', 'openedAt']);
  assert.deepEqual((await w.ask('Early?')).body, { error: 'not_recording', phase: 'before' });
  w.record(true);
  assert.equal((await w.ask('Now?')).status, 201);
  assert.ok(!('kept' in w.rows()[0]) && !('anytime' in w.fake.data.QSession[0]));
  assert.ok(!('anytime' in (await w.publicList()).body));
});

test('with the flag: taken before anything records, kept false, nothing in the history, both instances agree', async () => {
  const w = await world();
  await w.publicList(w.b);   // the second instance has its copy of the closed session before the first opens it
  assert.equal((await w.open({ anytime: true })).body.anytime, true);
  const got = await w.ask('Before Record?', w.b);
  assert.equal(got.status, 201);
  assert.equal(w.rows()[0].kept, 'no');
  assert.equal(w.history.length, 0);
  const pub = (await w.publicList(w.a)).body;
  assert.equal(pub.anytime, true);
  assert.equal(pub.questions.length, 1);
  assert.ok(!('kept' in pub.questions[0]));
  await w.status(got.body.id, 'shown');
  await w.status(got.body.id, 'answered', w.b);
  assert.equal(w.history.length, 0);
});

test('asked during a take is kept at once; shown or answered during one is kept from then', async () => {
  const w = await world();
  await w.open({ anytime: true });
  const early = (await w.ask('One')).body.id;
  const later = (await w.ask('Two')).body.id;
  await w.list(w.b);   // the second instance holds its own copy, saying not kept
  w.record(true);
  const during = (await w.ask('Three')).body.id;
  assert.deepEqual(w.history, [{ kind: 'question', qid: during }]);
  await w.status(early, 'shown', w.a);
  assert.deepEqual(w.history.slice(1).map((e) => e.qid), [early, early]);
  assert.equal(w.history[1].kind, 'question');
  w.record(false);
  await w.status(early, 'answered', w.b);   // stale copy on the other instance: the history still hears of it
  assert.equal(w.history.length, 4);
  await w.status(later, 'answered');        // nothing records: still not kept
  assert.equal(w.history.length, 4);
});

test('on screen when the take begins: it is kept, once', async () => {
  const w = await world();
  await w.open({ anytime: true });
  const id = (await w.ask('Up already')).body.id;
  await w.status(id, 'shown');
  await w.onScreenAtStart();
  await w.onScreenAtStart();
  assert.equal(w.history.filter((e) => e.kind === 'question').length, 1);
  assert.equal(w.history.length, 2);
  assert.equal(w.rows()[0].kept, 'yes');
});

test('record, stop, record and off and on never empty the list; off means off, even while recording', async () => {
  const w = await world();
  const first = (await w.open({ anytime: true })).body;
  await w.ask('Stays');
  w.record(true); w.record(false);
  assert.equal((await w.open({ anytime: true }, w.b)).body.openedAt, first.openedAt);
  assert.equal((await w.list()).body.questions.length, 1);
  assert.equal((await w.open({ anytime: true, questions: false })).body.questions, false);
  w.record(true);
  const refused = await w.ask('While off', w.b);
  assert.deepEqual([refused.status, refused.body.error], [409, 'Questions are off.']);
  const pub = (await w.publicList(w.b)).body;
  assert.deepEqual([pub.open, pub.questionsOff, pub.everyoneSees, pub.questions.map((q) => [q.text, q.mine])], [true, true, false, [['Stays', true]]], 'their own, and nothing else to do with it');
  assert.equal((await w.list()).body.questions.length, 1);
  await w.open({ anytime: true, questions: true });
  assert.equal((await w.list(w.b)).body.questions.length, 1);
});

test('the end of the room deletes what was not kept, with its votes and names, and only that', async () => {
  const w = await world();
  await w.open({ anytime: true });
  await w.a('POST', `/session/${w.code}/settings`, { everyoneSees: true }, w.key);
  const unkept = (await w.ask('Gone')).body.id;
  w.record(true);
  const kept = (await w.ask('Stays', w.a, OTHER)).body.id;
  w.record(false);
  await w.a('POST', `/question/${unkept}/vote`, { deviceId: OTHER });
  await w.a('POST', `/question/${kept}/vote`, { deviceId: DEVICE });
  await w.end(w.b);
  assert.deepEqual(w.rows().map((r) => r.ROWID), [kept]);
  assert.deepEqual(w.fake.data.QVote.map((v) => v.question_id), [kept]);
});

test('a store without the two columns does not say anytime, and behaves as before', async () => {
  for (const missingColumns of [{ Question: ['kept'] }, { QSession: ['anytime'] }]) {
    const w = await world({ missingColumns });
    const opened = await w.open({ anytime: true });
    assert.equal(opened.body.anytime, undefined);
    assert.equal((await w.ask('Early?')).status, 409);
  }
});

test('a room that was never closed: found once expired, and the nightly job removes it from a session saved in a library', async () => {
  const w = await world();
  await w.open({ anytime: true });
  const unkept = (await w.ask('Left behind')).body.id;
  w.record(true);
  const kept = (await w.ask('In the take')).body.id;
  const row = w.fake.data.QSession[0];
  const now = Number(row.expires_at) + 1000;
  assert.deepEqual(await w.store.listEndedAnytime(now - 3600_000, now), [w.code]);
  assert.deepEqual(await w.store.listEndedAnytime(now - 3600_000, Number(row.expires_at) - 1), []);
  const run = async (q) => {
    if (/FROM LibSession/.test(q)) return [{ LibSession: { ROWID: '1' } }];
    if (/expires_at < \d+ LIMIT/.test(q) && !/anytime/.test(q) && Number(/expires_at < (\d+)/.exec(q)[1]) < Number(row.expires_at)) return [];
    return w.fake.zcql.executeZCQLQuery(q);
  };
  const del = async (table, ids) => { for (const id of ids) await w.fake.ds.table(table).deleteRow(id); };
  const done = await sweep({ run, del, now });
  assert.equal(done.unkept, 1);
  assert.deepEqual(w.rows().map((r) => r.ROWID), [kept]);
  assert.ok(!w.rows().some((r) => r.ROWID === unkept));
});

test('the pages: a room that takes questions any time is never shut by the recording, only by Questions off; no other page changes', () => {
  const Ask = require('../../short-link/site/ask/rules');
  const Crew = require('../../short-link/site/cohost/rules');
  for (const room of [Ask.DEMOS.before, Ask.DEMOS.between, Ask.DEMOS.lost]) {
    assert.deepEqual(Ask.questionGate(room, null), Ask.gate(room));
    assert.equal(Ask.questionGate(room, { anytime: true }).closed, false);
    assert.deepEqual(Ask.questionGate(room, { anytime: true, off: true }), { kind: 'off', closed: true, title: 'Questions are off.', line: 'This page opens up when the host turns them on.' });
    assert.equal(Crew.questionPhase(room, {}), Crew.gatePhase(room));
    assert.equal(Crew.questionPhase(room, { questionsAnytime: true }), null);
    assert.equal(Crew.gateText(Crew.questionPhase(room, { questionsAnytime: true, questionsOff: true }), 'question'), 'Questions are off.');
  }
  assert.equal(Ask.questionGate(Ask.DEMOS.ended, { anytime: true }).kind, 'ended');
});

test('the words on screen reach the saved live values only while a take runs, for such a room; any other room as before', async () => {
  const { makeCohost } = require('../appsail/cohost');
  for (const [anytime, recording, words] of [[true, false, ''], [true, true, 'Up now'], [false, false, 'Up now']]) {
    const w = await world();
    const saved = [];
    w.store.upsertSessionState = async (key, skey, value) => { saved.push([skey, value]); return true; };
    w.store.listSessionState = async () => [];
    let now = 2_000_000;
    const crew = makeCohost({ legacyKnock: true, setInterval: () => ({ unref() {} }), startSeq: 0, clock: () => now, refreshMs: 0 });
    const team = w.fake.data.QSession[0].team_code;
    const call = (path, body) => crew.handle({ method: 'POST', path: `/api/cohost/${team}${path}`, headers: { 'x-host-key': w.key }, query: {}, body, store: w.store, now: (now += 5000), ip: '1.1.1.1', limits: null });
    await call('/open', {});
    if (recording) await call('/event', { cid: 'r1', kind: 'rec.start', take_no: 1 });
    await call('/state', { rev: 1, state: { recording, shownQuestion: { id: '7', text: 'Up now', name: '' }, ...(anytime ? { questionsAnytime: true } : {}) } });
    await new Promise((r) => setTimeout(r, 20));
    assert.equal(saved.filter(([k]) => k === 'question').pop()[1].text, words, JSON.stringify({ anytime, recording }));
  }
});

test('when it is not known whether a take runs, the question is kept: a take never loses one', async () => {
  const w = await world();
  await w.open({ anytime: true });
  const early = (await w.ask('Early')).body.id;
  w.record('unknown');
  assert.equal((await w.ask('During?')).status, 201);
  await w.status(early, 'shown');
  assert.deepEqual(w.rows().map((r) => r.kept), ['yes', 'yes']);
});

test('the host puts in a guest\u2019s chat line before Record: it carries the guest\u2019s name and is not kept; without one, nameless', async () => {
  const w = await world();
  await w.open({ anytime: true });
  const add = (text, name) => w.a('POST', `/session/${w.code}/question`, { text, name, deviceId: 'mac-host-0000' }, w.key);
  assert.equal((await add('From the chat?', 'Asha')).status, 201);
  assert.equal((await add('My own?', '')).status, 201);
  assert.deepEqual((await w.list()).body.questions.map((q) => [q.text, q.name]).sort(), [['From the chat?', 'Asha'], ['My own?', '']]);
  assert.deepEqual(w.rows().map((r) => r.kept), ['no', 'no']);
  assert.deepEqual(w.history, []);
});

test('Questions off in a room shows nobody else\u2019s questions, even when everyone sees them', async () => {
  const w = await world();
  await w.open({ anytime: true });
  w.fake.data.QSession[0].everyone_sees = true;
  await w.ask('Mine');
  await w.ask('Theirs', w.a, OTHER);
  await w.open({ anytime: true, questions: false });
  const pub = (await w.publicList(w.b)).body;
  assert.deepEqual([pub.everyoneSees, pub.questions.map((q) => q.text)], [false, ['Mine']]);
});
