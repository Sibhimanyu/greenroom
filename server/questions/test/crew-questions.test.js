'use strict';
// Crew question moderation straight to the server, reactions on notes, and the crew tables missing from the Data Store
// (docs/specs/crew-catalyst-sync.md K8, K2.2, K4.5; stage-cohost.md C8, C10). Built locally, not deployed.
const test = require('node:test');
const assert = require('node:assert');
const Module = require('node:module');
const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const { makeViewCache } = require('../appsail/viewcache');
const C = require('../appsail/cohost-rules');
const LR = require('../appsail/ledger-rules');

function fakeStore() {
  const s = { sessions: {}, qs: {}, votes: [], n: 100000, rows: [], memoryOnly: false };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { s.sessions[x.code] = x; },
    async closeSession(c) { s.sessions[c].is_open = false; },
    async openSession(c, openedMs, expiresAt) { Object.assign(s.sessions[c], { is_open: true, opened_ms: openedMs, expires_at: expiresAt }); },
    async getQuestion(id) { return s.qs[id] || null; },
    async listQuestions(c, since) { return Object.values(s.qs).filter((q) => q.session_code === c && (since == null || q.created > since)).sort((a, b) => b.created - a.created); },
    async insertQuestion(q) { const id = String(++s.n); s.qs[id] = { ...q, id, reply: '' }; return id; },
    async setStatus(id, st) { s.qs[id].status = st; },
    async countRecentQuestions(d, since) { return Object.values(s.qs).filter((q) => q.device_id === d && q.created > since).length; },
    async setReply(id, text) { s.qs[id].reply = text; },
    async setText(id, text) { s.qs[id].text = text; },
    async setEveryoneSees(c, on) { s.sessions[c].everyone_sees = on; },
    async countSessionQuestions(c) { return Object.values(s.qs).filter((q) => q.session_code === c).length; },
    async listFeatured(c) { return Object.values(s.qs).filter((q) => q.session_code === c && q.status === 'shown'); },
    async insertSessionEvent(key, ev) { if (s.memoryOnly) return false; const seq = String(53069000530566406n + BigInt(s.rows.length + 1)); s.rows.push({ code: key, item: JSON.parse(JSON.stringify({ ...ev, seq })) }); return { seq }; },
    async listSessionEvents(key, { after = '0' } = {}) { return s.rows.filter((r) => r.code === key && LR.seqGt(r.item.seq, after)).map((r) => JSON.parse(JSON.stringify(r.item))); },
    async upsertSessionState() { return true; },
    async listSessionState() { return []; },
    async deleteSessionLedger() {},
  });
}
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);
const noTimers = () => ({ unref() {} });
function fakeRes() {
  const r = new EventEmitter();
  r.chunks = []; r.ended = false;
  r.write = (c) => { r.chunks.push(c); return true; };
  r.end = () => { if (!r.ended) { r.ended = true; r.emit('close'); } };
  r.text = () => r.chunks.join('');
  return r;
}

async function setup(store = fakeStore(), { reuse = null, cache = makeViewCache() } = {}) {
  let aud, code, hostKey;
  if (reuse) ({ aud, code, hostKey } = reuse);
  else {
    const made = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
    ({ code: aud, teamCode: code, hostKey } = made.body);
    store.sessions[aud].is_open = true; store.sessions[aud].everyone_sees = false;
  }
  const cohost = makeCohost({ legacyKnock: true, randomBytes: crypto.randomBytes, setInterval: noTimers, startSeq: 0 });
  const events = [];
  let clock = 2000;
  const call = (method, path, o = {}) => cohost.handle({
    method, path: '/api/cohost' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, raw: null,
    store, now: o.now || (clock += 10), ip: '1.1.1.1', limits: null, cache, notify: (c) => events.push(c),
  });
  const host = { 'x-host-key': hostKey };
  await call('POST', `/${code}/open`, { headers: host, body: {} });
  return { store, cohost, call, aud, code, hostKey, host, events, cache };
}
async function joined(ctx, name, role = 'operator') {
  const j = await ctx.call('POST', '/join', { body: { code: ctx.code, name } });
  await ctx.call('POST', `/${ctx.code}/admit`, { headers: ctx.host, body: { id: j.body.knockId, allow: true, role } });
  return { q: { t: j.body.cohostToken }, id: j.body.knockId, name };
}
const qcall = (ctx, who, body) => ctx.call('POST', `/${ctx.code}/question`, { query: who.q, body });
async function crewStream(ctx, who) {
  const res = fakeRes();
  const r = await ctx.call('GET', `/${ctx.code}/stream`, { query: who.q });
  ctx.cohost.subscribe(res, r.stream, { ip: '1.1.1.1', now: 5000 });
  return res;
}
const qEvents = (res) => [...res.text().matchAll(/event: question\ndata: (.*)\n\n/g)].map((m) => JSON.parse(m[1]));
const hostList = async (ctx) => (await handle({ method: 'GET', path: `/api/questions/session/${ctx.aud}/questions`, headers: ctx.host, store: ctx.store, now: 3000 })).body.questions;
const note = (ctx, who, cid, text) => ctx.call('POST', `/${ctx.code}/note`, { query: who ? who.q : {}, headers: who ? {} : ctx.host, body: { cid, text } });
const react = (ctx, who, id, body) => ctx.call('POST', `/${ctx.code}/note/${id}/react`, { query: who ? who.q : {}, headers: who ? {} : ctx.host, body });

test('crew adds, edits, replies, shows, hides, answers, reopens, deletes and restores a question without the Mac', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'moderator');
  const stream = await crewStream(c, a);
  const add = await qcall(c, a, { cid: 'c1', action: 'add', text: '  How   does it work? ' });
  assert.strictEqual(add.status, 201);
  const id = add.body.id;
  assert.strictEqual(c.store.qs[id].text, 'How does it work?');
  assert.strictEqual(c.store.qs[id].name, '');
  assert.ok(c.events.length >= 1);   // the Mac's stream is nudged (bus.notify)
  assert.deepStrictEqual((await qcall(c, a, { cid: 'c1', action: 'add', text: 'again' })).body, { ok: true, id, duplicate: true });
  assert.strictEqual(Object.keys(c.store.qs).length, 1);
  assert.strictEqual((await qcall(c, a, { action: 'edit', questionId: id, text: 'How does it all work?' })).body.text, 'How does it all work?');
  assert.strictEqual((await qcall(c, a, { action: 'reply', questionId: id, text: 'Soon.' })).body.reply, 'Soon.');
  assert.strictEqual(c.store.qs[id].reply, 'Soon.');
  assert.strictEqual((await qcall(c, a, { action: 'show', questionId: id })).body.status, 'shown');
  assert.strictEqual(c.store.qs[id].status, 'shown');
  assert.strictEqual((await qcall(c, a, { action: 'hide', questionId: id })).body.status, 'new');
  assert.strictEqual((await qcall(c, a, { action: 'answered', questionId: id })).body.status, 'answered');
  assert.strictEqual((await qcall(c, a, { action: 'reopen', questionId: id })).body.status, 'new');
  assert.strictEqual((await qcall(c, a, { action: 'remove', questionId: id })).body.status, 'hidden');
  assert.strictEqual((await qcall(c, a, { action: 'restore', questionId: id })).body.status, 'new');
  assert.strictEqual((await qcall(c, a, { action: 'hide', questionId: id })).body.unchanged, true);
  assert.strictEqual((await qcall(c, a, { action: 'everyoneSees', on: true })).body.everyoneSees, true);
  assert.strictEqual(c.store.sessions[c.aud].everyone_sees, true);
  const ev = qEvents(stream);
  assert.deepStrictEqual(ev.map((e) => e.action), ['add', 'edit', 'reply', 'show', 'hide', 'answered', 'reopen', 'remove', 'restore', 'everyoneSees']);
  assert.deepStrictEqual(ev[0].by, { id: a.id, name: 'Ana' });
  assert.strictEqual(ev[3].status, 'shown');
});

test('showing a second question puts the first back to new: exactly one is on the audience screen; clear takes it off', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'moderator');
  const q1 = (await qcall(c, a, { cid: 'c1', action: 'add', text: 'one' })).body.id;
  const q2 = (await qcall(c, a, { cid: 'c2', action: 'add', text: 'two' })).body.id;
  await qcall(c, a, { action: 'show', questionId: q1 });
  const r = await qcall(c, a, { action: 'show', questionId: q2 });
  assert.deepStrictEqual(r.body.cleared, [q1]);
  assert.strictEqual(c.store.qs[q1].status, 'new');
  assert.strictEqual(c.store.qs[q2].status, 'shown');
  assert.strictEqual((await qcall(c, a, { action: 'show', questionId: q2 })).body.status, 'shown');   // again: still one shown
  assert.deepStrictEqual((await qcall(c, a, { action: 'clear' })).body.cleared, [q2]);
  assert.strictEqual(c.store.qs[q2].status, 'new');
  assert.deepStrictEqual((await hostList(c)).filter((q) => q.status === 'shown'), []);   // what the Mac reads from the server
});

test('roles: a moderator moderates questions but cannot start fresh; an operator can, and it opens a new empty visit', async () => {
  const c = await setup();
  const m = await joined(c, 'Mo', 'moderator'); const o = await joined(c, 'Op', 'operator');
  await qcall(c, m, { cid: 'c1', action: 'add', text: 'old' });
  const denied = await qcall(c, m, { action: 'startFresh' });
  assert.strictEqual(denied.status, 403);
  assert.strictEqual(denied.body.error, 'That needs an operator.');
  assert.strictEqual((await qcall(c, o, { action: 'startFresh' })).status, 200);
  assert.strictEqual((await hostList(c)).length, 0);
});

test('refusals: bad action, bad ids, another session\'s question, a closed session, a missing token', async () => {
  const store = fakeStore();
  const c = await setup(store);
  const a = await joined(c, 'Ana', 'moderator');
  assert.strictEqual((await qcall(c, a, { action: 'nuke' })).status, 400);
  assert.strictEqual((await qcall(c, a, { action: 'show', questionId: "1' OR '1" })).status, 400);
  assert.strictEqual((await qcall(c, a, { action: 'add', text: 'x' })).status, 400);   // no cid
  assert.strictEqual((await qcall(c, a, { cid: 'c9', action: 'add', text: '' })).status, 400);
  assert.strictEqual((await qcall(c, a, { action: 'show', questionId: '999999' })).status, 404);
  assert.strictEqual((await c.call('POST', `/${c.code}/question`, { body: { action: 'clear' } })).status, 403);
  const other = await handle({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store, now: 1000, randomBytes: rnd });
  store.sessions[other.body.code].is_open = true;
  const foreign = (await handle({ method: 'POST', path: `/api/questions/session/${other.body.code}/question`, body: { text: 'theirs', deviceId: 'device-zzzz9999' }, store, now: 1100 })).body.id;
  for (const action of ['show', 'edit', 'reply', 'remove']) assert.strictEqual((await qcall(c, a, { action, questionId: foreign, text: 'x' })).status, 404, action);
  assert.strictEqual(store.qs[foreign].status, 'new');
  store.sessions[c.aud].is_open = false;
  assert.strictEqual((await qcall(c, a, { cid: 'c8', action: 'add', text: 'late' })).status, 409);
});

test('works without the view cache too', async () => {
  const c = await setup(fakeStore(), { cache: null });
  const a = await joined(c, 'Ana', 'moderator');
  const id = (await qcall(c, a, { cid: 'c1', action: 'add', text: 'q' })).body.id;
  assert.strictEqual((await qcall(c, a, { action: 'show', questionId: id })).status, 200);
});

// ---- reactions
test('reactions: toggle on and off, one entry per person per reaction, two people, order kept', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben', 'moderator');
  const n1 = (await note(c, a, 'n1', 'point')).body.record;
  assert.deepStrictEqual(n1.reactions, {});
  const r1 = await react(c, a, n1.id, { cid: 'r1', reaction: '+1', on: true });
  assert.strictEqual(r1.status, 200);
  assert.deepStrictEqual(r1.body.record.reactions, { '+1': [{ id: a.id, name: 'Ana' }] });
  assert.ok(LR.seqGt(r1.body.record.seq, n1.seq));
  const r2 = await react(c, b, n1.id, { cid: 'r2', reaction: '+1', on: true });
  assert.deepStrictEqual(r2.body.record.reactions['+1'].map((p) => p.name), ['Ana', 'Ben']);
  const h = await react(c, null, n1.id, { cid: 'r3', reaction: 'important', on: true });
  assert.deepStrictEqual(h.body.record.reactions.important, [{ id: 'host', name: 'Host' }]);
  const off = await react(c, a, n1.id, { cid: 'r4', reaction: '+1', on: false });
  assert.deepStrictEqual(off.body.record.reactions['+1'], [{ id: b.id, name: 'Ben' }]);
  const gone = await react(c, b, n1.id, { cid: 'r5', reaction: '+1', on: false });
  assert.ok(!('+1' in gone.body.record.reactions));
  assert.ok(LR.seqGt(off.body.record.seq, r2.body.record.seq));
});

test('reactions: the same cid or the same state again changes nothing (no new version)', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana');
  const n1 = (await note(c, a, 'n1', 'point')).body.record;
  const r1 = await react(c, a, n1.id, { cid: 'r1', reaction: 'done', on: true });
  const again = await react(c, a, n1.id, { cid: 'r1', reaction: 'done', on: true });
  assert.strictEqual(again.body.duplicate, true);
  assert.strictEqual(again.body.record.seq, r1.body.record.seq);
  const same = await react(c, a, n1.id, { cid: 'r2', reaction: 'done', on: true });
  assert.strictEqual(same.body.unchanged, true);
  assert.strictEqual(same.body.record.seq, r1.body.record.seq);
  const recs = (await c.call('GET', `/${c.code}/records`, { query: { ...a.q, after: '0' } })).body;
  assert.strictEqual(recs.last, r1.body.record.seq);
});

test('reactions: unknown reaction 400, bad body 400, deleted or unknown note 404, a message is not a note', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben', 'moderator');
  const n1 = (await note(c, a, 'n1', 'point')).body.record;
  assert.strictEqual((await react(c, a, n1.id, { cid: 'r1', reaction: 'lol', on: true })).status, 400);
  assert.strictEqual((await react(c, a, n1.id, { cid: 'r1', reaction: '+1' })).status, 400);
  assert.strictEqual((await react(c, a, n1.id, { reaction: '+1', on: true })).status, 400);
  assert.strictEqual((await react(c, a, 'nzzz', { cid: 'r1', reaction: '+1', on: true })).status, 404);
  const m = (await c.call('POST', `/${c.code}/message`, { query: a.q, body: { cid: 'm1', to: b.id, text: 'hi' } })).body.record;
  assert.strictEqual((await react(c, a, m.id, { cid: 'r1', reaction: '+1', on: true })).status, 404);
  await c.call('POST', `/${c.code}/note/${n1.id}`, { query: a.q, body: { cid: 'd1', deleted: true } });
  assert.strictEqual((await react(c, b, n1.id, { cid: 'r2', reaction: '+1', on: true })).status, 404);
  assert.strictEqual((await c.call('POST', `/${c.code}/note/${n1.id}/react`, { body: { cid: 'r3', reaction: '+1', on: true } })).status, 403);
  assert.deepStrictEqual(C.REACTIONS, ['+1', 'done', 'on-it', 'important']);
});

test('reactions survive an edit, are stored, ride the record stream, and come back after a restart', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana'); const b = await joined(c, 'Ben', 'moderator');
  const stream = await crewStream(c, b);
  const n1 = (await note(c, a, 'n1', 'point')).body.record;
  await react(c, b, n1.id, { cid: 'r1', reaction: 'on-it', on: true });
  const ed = await c.call('POST', `/${c.code}/note/${n1.id}`, { query: a.q, body: { cid: 'e1', text: 'point, fixed' } });
  assert.deepStrictEqual(ed.body.record.reactions, { 'on-it': [{ id: b.id, name: 'Ben' }] });
  const frames = [...stream.text().matchAll(/event: record\ndata: (.*)\n\n/g)].map((m) => JSON.parse(m[1]).record);
  assert.strictEqual(frames.length, 3);
  assert.deepStrictEqual(frames[1].reactions, { 'on-it': [{ id: b.id, name: 'Ben' }] });
  assert.strictEqual(c.store.rows.length, 3);
  // restart: a new server process, the same store
  const again = await setup(c.store, { reuse: c });
  const recs = (await again.call('GET', `/${c.code}/records`, { headers: c.host, query: { after: '0' } })).body.records;
  assert.strictEqual(recs.length, 1);
  assert.strictEqual(recs[0].text, 'point, fixed');
  assert.deepStrictEqual(recs[0].reactions, { 'on-it': [{ id: b.id, name: 'Ben' }] });
});

// ---- tables not made yet
test('a store that says its crew table is missing: the record is answered, kept in memory, marked stored: "memory"', async () => {
  const store = fakeStore(); store.memoryOnly = true;
  const c = await setup(store);
  const a = await joined(c, 'Ana');
  const n1 = await note(c, a, 'n1', 'hello');
  assert.strictEqual(n1.status, 201);
  assert.strictEqual(n1.body.stored, 'memory');
  const r = await react(c, a, n1.body.record.id, { cid: 'r1', reaction: '+1', on: true });
  assert.strictEqual(r.body.stored, 'memory');
  const recs = (await c.call('GET', `/${c.code}/records`, { query: { ...a.q, after: '0' } })).body.records;
  assert.strictEqual(recs.length, 1);
  assert.deepStrictEqual(recs[0].reactions['+1'].length, 1);
  assert.strictEqual(store.rows.length, 0);
  store.memoryOnly = false;
  const ok = await note(c, a, 'n2', 'stored now');
  assert.ok(!('stored' in ok.body));
});

// store.js against a stand-in Catalyst SDK whose tables fail as told
function loadStore({ fail, existing = [] }) {
  const calls = { inserts: [], queries: [], logs: [] };
  const fake = { initialize: () => ({
    zcql: () => ({ executeZCQLQuery: async (q) => { calls.queries.push(q); if (fail && /FROM Crew/.test(q)) throw fail; return []; } }),
    datastore: () => ({ table: (t) => ({ insertRow: async (r) => { calls.inserts.push(t); if (fail && !existing.includes(t)) throw fail; return { ROWID: '1' }; }, deleteRow: async () => {} }) }),
  }) };
  const orig = Module._load; const origErr = console.error;
  Module._load = function (request, ...rest) { return request === 'zcatalyst-sdk-node' ? fake : orig.call(this, request, ...rest); };
  console.error = (...a) => calls.logs.push(a.join(' '));
  delete require.cache[require.resolve('../appsail/store')];
  const mod = require('../appsail/store');
  Module._load = orig;
  return { ...mod, store: mod.storeFor({}), calls, restore: () => { console.error = origErr; } };
}
const noteItem = { record: { kind: 'note', seq: 1, id: 'n1', by: { id: 'a', name: 'A', role: 'operator' }, text: 't', at: 1, take: null, editedAt: null, deleted: false, reactions: {} }, cid: 'c', cidBy: 'a', keyHash: 'h' };
const msgItem = { record: { kind: 'message', seq: 2, id: 'm1', from: { id: 'a', name: 'A', role: 'operator' }, to: 'host', text: 't', at: 1 }, cid: 'c2', cidBy: 'a', keyHash: 'h' };

test('store.js: a missing CrewNote/CrewMessage table or column returns false and logs once per table; other failures throw', async () => {
  for (const e of [new Error('INVALID_TABLE_NAME CrewNote'), Object.assign(new Error('x'), { code: 'TABLE_NOT_FOUND' }), new Error('Table CrewNote does not exist'), new Error('Invalid column name reactions')]) {
    const s = loadStore({ fail: e });
    try {
      assert.strictEqual(await s.store.insertCrewRecord('123456', noteItem), false);
      assert.strictEqual(await s.store.insertCrewRecord('123456', noteItem), false);
      assert.strictEqual(await s.store.insertCrewRecord('123456', msgItem), false);
      assert.strictEqual(s.calls.logs.length, 2);   // once for CrewNote, once for CrewMessage
      assert.deepStrictEqual(await s.store.listCrewRecords('123456'), []);
      await s.store.deleteCrewRecords('123456');
    } finally { s.restore(); }
  }
  const ok = loadStore({});
  try { assert.strictEqual(await ok.store.insertCrewRecord('123456', noteItem), true); } finally { ok.restore(); }
  for (const e of [new Error('network down'), new Error('Quota exceeded')]) {
    const s = loadStore({ fail: e });
    try { await assert.rejects(() => s.store.insertCrewRecord('123456', noteItem)); await assert.rejects(() => s.store.listCrewRecords('123456')); } finally { s.restore(); }
  }
  const t = loadStore({});
  try { assert.ok(t.isUnknownTable(new Error('invalid table name')) && !t.isUnknownTable(new Error('network down')) && !t.isUnknownTable(null)); } finally { t.restore(); }
});

test('a crew-added question carries its author (name and role) to the host list and the crew stream; an audience question has none', async () => {
  const c = await setup();
  const op = await joined(c, 'Meera S', 'operator');
  const mod = await joined(c, 'Ana', 'moderator');
  const stream = await crewStream(c, mod);
  const a = (await qcall(c, op, { cid: 'a1', action: 'add', text: 'From the operator' })).body.id;
  const b = (await qcall(c, mod, { cid: 'b1', action: 'add', text: 'From the moderator' })).body.id;
  const own = (await handle({ method: 'POST', path: `/api/questions/session/${c.aud}/question`, body: { text: 'From the room', name: 'Zed', deviceId: 'device-abcdef12' }, store: c.store, now: 2500 })).body.id;
  const list = await hostList(c);
  const by = (id) => list.find((q) => q.id === id);
  assert.deepStrictEqual(by(a).author, { id: op.id, name: 'Meera S', role: 'operator' });
  assert.deepStrictEqual(by(b).author, { id: mod.id, name: 'Ana', role: 'moderator' });
  assert.strictEqual(by(own).author, undefined);
  assert.strictEqual(by(own).name, 'Zed');
  assert.strictEqual(by(a).name, '', 'the card still shows no name');
  assert.deepStrictEqual(qEvents(stream).filter((e) => e.action === 'add').map((e) => e.author.role), ['operator', 'moderator']);
});

test('an audience call cannot claim a crew author', async () => {
  const c = await setup();
  const r = await handle({ method: 'POST', path: `/api/questions/session/${c.aud}/question`, body: { text: 'Sneaky', name: '', deviceId: 'device-abcdef12', author: { id: 'x', name: 'The Boss', role: 'operator' } }, store: c.store, now: 2500 });
  assert.strictEqual(r.status, 201);
  assert.strictEqual((await hostList(c)).find((q) => q.id === r.body.id).author, undefined);
});

// ---------------------------------------------------------------- "Add a question" (day 29): a helper's own, with a name or none
const roomState = (c) => c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev: 1, state: { room: true, recording: false } } });

for (const role of ['operator', 'moderator']) {
  test(`a room's ${role} adds a question with the asker's name, or none; a retry adds one`, async () => {
    const c = await setup();
    assert.ok((await roomState(c)).status < 300);
    const who = await joined(c, 'Priya', role);
    const named = await qcall(c, who, { cid: 'n1', action: 'add', text: 'Where do the clips go?', name: '  Ravi   K ' });
    assert.strictEqual(named.status, 201);
    assert.deepStrictEqual([c.store.qs[named.body.id].name, c.store.qs[named.body.id].status], ['Ravi K', 'new'], 'cleaned as the audience’s, and not on screen');
    assert.strictEqual((await qcall(c, who, { cid: 'n1', action: 'add', text: 'Where do the clips go?', name: 'Ravi K' })).body.duplicate, true);
    const none = await qcall(c, who, { cid: 'n2', action: 'add', text: 'Is each mic kept?' });
    assert.strictEqual(c.store.qs[none.body.id].name, '', 'never the helper’s own name');
    assert.strictEqual(Object.keys(c.store.qs).length, 2);
    const list = await hostList(c);
    assert.deepStrictEqual(list.map((q) => [q.team, q.name]).sort(), [['crew', ''], ['crew', 'Ravi K']]);
    assert.strictEqual(list[0].author.name, 'Priya');
    // Votes, show, answered and hide are every question's.
    for (const action of ['show', 'answered', 'remove']) assert.strictEqual((await qcall(c, who, { action, questionId: none.body.id })).status, 200, action);
  });
}

test('a name is checked as the audience’s; outside a room nothing marks the question', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana');
  assert.strictEqual((await qcall(c, a, { cid: 'x1', action: 'add', text: 'q', name: 'n'.repeat(41) })).status, 400);
  assert.strictEqual((await qcall(c, a, { cid: 'x2', action: 'add', text: 'q', name: 7 })).status, 400);
  assert.strictEqual((await qcall(c, a, { cid: 'x3', action: 'add', text: 'q' })).status, 201);
  assert.strictEqual((await hostList(c))[0].team, undefined, 'an everyday session’s list is as it was');
});

test('the Mac’s own room question is marked as the team’s, and a phone’s never is', async () => {
  const c = await setup();
  const ask = (deviceId, text) => handle({ method: 'POST', path: `/api/questions/session/${c.aud}/question`, body: { text, name: '', deviceId }, store: c.store, now: 2500, headers: {} });
  assert.strictEqual((await ask('room-host-0123456789', 'from the host')).status, 201);
  assert.strictEqual((await ask('phone-0123456789', 'from a phone')).status, 201);
  assert.deepStrictEqual((await hostList(c)).map((q) => [q.text, q.team]).sort(), [['from a phone', undefined], ['from the host', 'host']]);
  const seen = await handle({ method: 'GET', path: `/api/questions/session/${c.aud}?device=room-host-0123456789`, store: c.store, now: 3000, headers: {} });
  assert.ok((seen.body.questions || []).every((q) => q.team === undefined), 'the audience is never told');
});
