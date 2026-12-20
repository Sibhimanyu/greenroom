'use strict';
// Two people at once (docs/specs/stage-cohost.md "Two people at once"): the one on-screen question is compare-and-set, switches are set
// never toggled, an edit knows the version it started from, presence expires, and everything says who did it.
const test = require('node:test');
const assert = require('node:assert');
const Module = require('node:module');
const { EventEmitter } = require('node:events');
const crypto = require('node:crypto');
const { handle } = require('../appsail/core');
const { makeCohost } = require('../appsail/cohost');
const { makeViewCache } = require('../appsail/viewcache');
const C = require('../appsail/cohost-rules');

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
    async insertSessionEvent(key, ev) { if (s.memoryOnly) return false; const seq = s.rows.length + 1; s.rows.push({ code: key, item: JSON.parse(JSON.stringify({ ...ev, seq })) }); return { seq }; },
    async listSessionEvents(key, { after = 0 } = {}) { return s.rows.filter((r) => r.code === key && r.item.seq > after).map((r) => JSON.parse(JSON.stringify(r.item))); },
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

const evs = (res, name) => [...res.text().matchAll(new RegExp('event: ' + name + '\\ndata: (.*)\\n\\n', 'g'))].map((m) => JSON.parse(m[1]));
const note = (ctx, who, cid, text) => ctx.call('POST', `/${ctx.code}/note`, { query: who.q, body: { cid, text } });
const hostQ = (ctx, body) => ctx.call('POST', `/${ctx.code}/question`, { headers: ctx.host, body });
const act = (ctx, who, id, type, extra = {}) => ctx.call('POST', `/${ctx.code}/action`, { query: who.q, body: { id, rev: 1, type, ...extra } });
async function twoQuestions(ctx, who) {
  const q1 = (await qcall(ctx, who, { cid: 'c1', action: 'add', text: 'one' })).body.id;
  const q2 = (await qcall(ctx, who, { cid: 'c2', action: 'add', text: 'two' })).body.id;
  return [q1, q2];
}

test('moderators may show and hide the join card; the Mac is told with the target value and the crew hears who did it', async () => {
  const c = await setup();
  const mod = await joined(c, 'Meera S', 'moderator'); const op = await joined(c, 'Arjun', 'operator');
  const stream = await crewStream(c, op);
  const r = await act(c, mod, 'j1', 'setJoinCard', { on: true });
  assert.strictEqual(r.status, 200);
  const sent = (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host })).body.events.filter((e) => e.type === 'action');
  assert.deepStrictEqual(sent.map((e) => [e.data.type, e.data.on, e.data.from.name]), [['setJoinCard', true, 'Meera S']]);
  const slot = evs(stream, 'slot').pop();
  assert.strictEqual(slot.joinCard.value, true);
  assert.strictEqual(slot.joinCard.by.name, 'Meera S');
  assert.strictEqual(slot.joinCard.by.role, 'moderator');
  assert.deepStrictEqual(slot.activity.map((a) => a.kind), ['joinCard.on']);
  // the operator turns it off: one entry more, by the operator
  await act(c, op, 'j2', 'setJoinCard', { on: false });
  const slot2 = evs(stream, 'slot').pop();
  assert.strictEqual(slot2.joinCard.value, false);
  assert.deepStrictEqual(slot2.activity.map((a) => [a.kind, a.by.name]), [['joinCard.on', 'Meera S'], ['joinCard.off', 'Arjun']]);
  // a moderator still cannot do the rest of the stage
  assert.strictEqual((await act(c, mod, 'j3', 'setProjector', { on: true })).status, 403);
  assert.strictEqual((await act(c, mod, 'j4', 'setPaused', { on: true })).status, 403);
});

test('set, never toggle: two people pressing the same thing send the same target and both succeed', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'operator'); const b = await joined(c, 'Ben', 'operator');
  assert.strictEqual((await act(c, a, 'p1', 'setPaused', { on: true })).status, 200);
  assert.strictEqual((await act(c, b, 'p2', 'setPaused', { on: true })).status, 200);
  assert.strictEqual((await act(c, a, 'p3', 'setJoinCard', { on: true })).status, 200);
  assert.strictEqual((await act(c, b, 'p4', 'setJoinCard', { on: true })).status, 200);
  const sent = (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host })).body.events.filter((e) => e.type === 'action').map((e) => [e.data.type, e.data.on]);
  assert.deepStrictEqual(sent, [['setPaused', true], ['setPaused', true], ['setJoinCard', true], ['setJoinCard', true]]);
  // the same press of the join card twice changes nothing and does not add a second line of activity
  const slot = (await c.call('GET', `/${c.code}/poll`, { query: a.q })).body.slot;
  assert.strictEqual(slot.activity.length, 1);
  // a set action must carry the target; the old toggles still work for pages already open
  assert.strictEqual((await act(c, a, 'p5', 'setPaused', {})).status, 400);
  assert.strictEqual((await act(c, a, 'p6', 'setProjector', { on: 'yes' })).status, 400);
  assert.strictEqual((await act(c, a, 'p7', 'setCamera', { cameraId: 'cam' })).status, 400);
  assert.strictEqual((await act(c, a, 'p8', 'setCamera', { cameraId: 'cam', on: false })).status, 200);
  assert.strictEqual((await act(c, a, 'p9', 'setSlideCamera', { on: true })).status, 200);
  assert.strictEqual((await act(c, a, 'p10', 'togglePause')).status, 200);
  assert.strictEqual((await act(c, a, 'p11', 'toggleProjector')).status, 200);
  assert.strictEqual((await act(c, a, 'p12', 'toggleCamera', { cameraId: 'cam' })).status, 200);
});

test('seq order: actions from two people get one strictly increasing order, replays are not run twice', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'operator'); const b = await joined(c, 'Ben', 'operator');
  const rs = await Promise.all([act(c, a, 'o1', 'setPaused', { on: true }), act(c, b, 'o2', 'setPaused', { on: false }), act(c, a, 'o3', 'setProjector', { on: true }), act(c, b, 'o4', 'setPaused', { on: true })]);
  const seqs = rs.map((r) => r.body.seq);
  assert.deepStrictEqual(seqs, [...seqs].sort((x, y) => x - y));
  assert.strictEqual(new Set(seqs).size, 4);
  const dup = await act(c, a, 'o1', 'setPaused', { on: true });
  assert.strictEqual(dup.body.duplicate, true);
  const list = (await c.call('GET', `/${c.code}/host/actions`, { headers: c.host })).body.events.filter((e) => e.type === 'action');
  assert.deepStrictEqual(list.map((e) => e.data.id), ['o1', 'o2', 'o3', 'o4']);
  assert.deepStrictEqual(list.map((e) => e.seq), seqs);
});

test('the on-screen question is compare-and-set: the second person gets a 409 naming who got there first; "Show yours anyway" forces it', async () => {
  const c = await setup();
  const meera = await joined(c, 'Meera S', 'moderator'); const arjun = await joined(c, 'Arjun', 'moderator');
  const [q1, q2] = await twoQuestions(c, meera);
  const sa = await crewStream(c, arjun);
  // both looked at an empty screen; Meera presses first
  assert.strictEqual((await qcall(c, meera, { action: 'show', questionId: q1, expect: null })).status, 200);
  const late = await qcall(c, arjun, { action: 'show', questionId: q2, expect: 'none' });
  assert.strictEqual(late.status, 409);
  assert.strictEqual(late.body.conflict, true);
  assert.strictEqual(late.body.kind, 'slot');
  assert.strictEqual(late.body.current.id, q1);
  assert.strictEqual(late.body.current.by.name, 'Meera S');
  assert.strictEqual(late.body.current.by.role, 'moderator');
  assert.ok(late.body.current.at > 0);
  assert.strictEqual(c.store.qs[q1].status, 'shown');   // nothing changed
  assert.strictEqual(c.store.qs[q2].status, 'new');
  // Arjun saw q1 on screen and presses Show on q2: fine
  assert.strictEqual((await qcall(c, arjun, { action: 'show', questionId: q2, expect: q1 })).status, 200);
  assert.strictEqual(c.store.qs[q1].status, 'new');
  // Meera, still looking at q1, presses Show on q1 again: a conflict (q2 is up now), forced it goes through
  assert.strictEqual((await qcall(c, meera, { action: 'show', questionId: q1, expect: q1 })).status, 409);
  const forced = await qcall(c, meera, { action: 'show', questionId: q1, expect: q1, force: true });
  assert.strictEqual(forced.status, 200);
  assert.deepStrictEqual(forced.body.cleared, [q2]);
  const slot = evs(sa, 'slot').pop();
  assert.strictEqual(slot.question.value, q1);
  assert.strictEqual(slot.question.by.name, 'Meera S');
  assert.deepStrictEqual(slot.activity.map((a) => [a.kind, a.by.name]), [['question.show', 'Meera S'], ['question.show', 'Arjun'], ['question.show', 'Meera S']]);
  // a call without `expect` (an older page) is last writer wins, as before
  assert.strictEqual((await qcall(c, arjun, { action: 'show', questionId: q2 })).status, 200);
});

test('two people showing the same question both succeed with one effect; hiding what is no longer on screen is a no-op, not an error', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'moderator'); const b = await joined(c, 'Ben', 'moderator');
  const [q1, q2] = await twoQuestions(c, a);
  const s = await crewStream(c, b);
  assert.strictEqual((await qcall(c, a, { action: 'show', questionId: q1, expect: 'none' })).status, 200);
  const again = await qcall(c, b, { action: 'show', questionId: q1, expect: 'none' });
  assert.strictEqual(again.status, 200);
  assert.strictEqual(again.body.status, 'shown');
  assert.strictEqual(evs(s, 'slot').pop().activity.filter((x) => x.kind === 'question.show').length, 1);   // one effect
  // Ben hides it; Ana then hides it too (she still saw it): no error, nothing changes, no second line
  assert.strictEqual((await qcall(c, b, { action: 'hide', questionId: q1 })).body.status, 'new');
  const late = await qcall(c, a, { action: 'hide', questionId: q1 });
  assert.strictEqual(late.status, 200);
  assert.strictEqual(late.body.unchanged, true);
  assert.deepStrictEqual(evs(s, 'slot').pop().activity.map((x) => x.kind), ['question.show', 'question.hide']);
  // hiding q2 while q1 is what is on screen leaves q1 alone
  await qcall(c, a, { action: 'show', questionId: q1 });
  assert.strictEqual((await qcall(c, b, { action: 'hide', questionId: q2 })).body.unchanged, true);
  assert.strictEqual(c.store.qs[q1].status, 'shown');
});

test('Show is serialized: two shows that land together leave exactly one question on screen and one loser with a 409', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'moderator'); const b = await joined(c, 'Ben', 'moderator');
  const [q1, q2] = await twoQuestions(c, a);
  const [ra, rb] = await Promise.all([qcall(c, a, { action: 'show', questionId: q1, expect: 'none' }), qcall(c, b, { action: 'show', questionId: q2, expect: 'none' })]);
  assert.deepStrictEqual([ra.status, rb.status], [200, 409]);
  assert.strictEqual(Object.values(c.store.qs).filter((q) => q.status === 'shown').length, 1);
  assert.strictEqual(rb.body.current.by.name, 'Ana');
});

test('the Mac uses the same door: its Show is checked against the screen and carries its name; a change at the Mac is attributed to the host', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'moderator');
  const [q1, q2] = await twoQuestions(c, a);
  const s = await crewStream(c, a);
  await qcall(c, a, { action: 'show', questionId: q1, expect: 'none' });
  const clash = await hostQ(c, { action: 'show', questionId: q2, expect: 'none' });
  assert.strictEqual(clash.status, 409);
  assert.strictEqual(clash.body.current.by.name, 'Ana');
  assert.strictEqual((await hostQ(c, { action: 'show', questionId: q2, expect: q1 })).status, 200);
  const slot = evs(s, 'slot').pop();
  assert.strictEqual(slot.question.by.role, 'host');
  assert.strictEqual(slot.question.value, q2);
  // a host call needs the host key; a crew token on the host route is just the crew route
  assert.strictEqual((await c.call('POST', `/${c.code}/question`, { headers: { 'x-host-key': 'nope' }, body: { action: 'hide', questionId: q2 } })).status, 403);
  // the Mac's snapshot shows a join card and a question nobody on the crew asked for: that is the host. A snapshot right after a crew change is not.
  const put = (rev, state, now) => c.call('POST', `/${c.code}/state`, { headers: c.host, body: { rev, state }, now });
  const t0 = 100000;
  await c.call('POST', `/${c.code}/question`, { query: a.q, now: t0, body: { action: 'hide', questionId: q2 } });
  await put(1, { shownQuestion: { id: q2 }, showJoinCard: true }, t0 + 100);   // stale snapshot: the crew's hide is only 0.1 s old, ignored for the question
  const j = evs(s, 'slot').pop();
  assert.strictEqual(j.joinCard.value, true);
  assert.strictEqual(j.joinCard.by.role, 'host');
  assert.strictEqual(j.activity.pop().kind, 'joinCard.on');
});

test('editing a question or a note: the version you edited from rides along; a clash is a 409 with the current words; forcing keeps yours', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'moderator'); const b = await joined(c, 'Ben', 'moderator');
  const [q1] = await twoQuestions(c, a);
  assert.strictEqual((await qcall(c, a, { action: 'edit', questionId: q1, text: 'one, clearer', base: 'one' })).status, 200);
  const clash = await qcall(c, b, { action: 'edit', questionId: q1, text: 'one (Ben)', base: 'one' });
  assert.strictEqual(clash.status, 409);
  assert.deepStrictEqual([clash.body.kind, clash.body.current.text], ['edit', 'one, clearer']);
  assert.strictEqual(c.store.qs[q1].text, 'one, clearer');
  const mine = await qcall(c, b, { action: 'edit', questionId: q1, text: 'one (Ben)', base: 'one, clearer', force: true });
  assert.strictEqual(mine.status, 200);
  assert.strictEqual(c.store.qs[q1].text, 'one (Ben)');
  assert.strictEqual((await qcall(c, a, { action: 'edit', questionId: q1, text: 'no base given' })).status, 200);   // an older page: last writer wins
  // notes: the version is editedAt
  const n = (await note(c, a, 'n1', 'first')).body.record;
  assert.strictEqual(n.editedAt, null);
  const edit = (who, body) => c.call('POST', `/${c.code}/note/${n.id}`, { query: who.q, body });
  const host = (body) => c.call('POST', `/${c.code}/note/${n.id}`, { headers: c.host, body });
  assert.strictEqual((await edit(a, { cid: 'e1', text: 'first, edited', base: null })).status, 200);
  const edited = (await edit(a, { cid: 'e2', text: 'again', base: null }));   // the author on a second tab, still on the old version
  assert.strictEqual(edited.status, 409);
  assert.strictEqual(edited.body.kind, 'note');
  assert.strictEqual(edited.body.current.text, 'first, edited');
  const v = edited.body.current.editedAt;
  assert.ok(v > 0);
  // the host edits any note: a host who edited from the old version clashes too; a reaction in between is not a clash
  await c.call('POST', `/${c.code}/note/${n.id}/react`, { query: b.q, body: { cid: 'r1', reaction: '+1', on: true } });
  assert.strictEqual((await edit(a, { cid: 'e3', text: 'again', base: v })).status, 200);
  assert.strictEqual((await host({ cid: 'h1', text: 'host', base: v })).status, 409);
  assert.strictEqual((await host({ cid: 'h2', text: 'host', base: v, force: true })).status, 200);
  assert.strictEqual((await edit(a, { cid: 'e5', deleted: true })).status, 200);   // deleting never clashes
});

test('presence: "Arjun is editing" appears when an edit box opens, is shared, repeats keep it, and it expires after 20 s without a heartbeat', async () => {
  const c = await setup();
  const a = await joined(c, 'Ana', 'moderator'); const b = await joined(c, 'Arjun', 'moderator');
  const [q1] = await twoQuestions(c, a);
  const s = await crewStream(c, a);
  const T = 50000;
  assert.strictEqual((await c.call('POST', `/${c.code}/question`, { query: b.q, now: T, body: { action: 'editing', questionId: q1, on: true } })).status, 200);
  const first = evs(s, 'presence').pop();
  assert.deepStrictEqual(first, { questionId: q1, editors: [{ id: b.id, name: 'Arjun' }] });
  const before = evs(s, 'presence').length;
  await c.call('POST', `/${c.code}/question`, { query: b.q, now: T + 8000, body: { action: 'editing', questionId: q1, on: true } });
  assert.strictEqual(evs(s, 'presence').length, before);   // a heartbeat is not news
  // a new page sees it on poll and when its stream opens
  assert.deepStrictEqual((await c.call('GET', `/${c.code}/poll`, { query: a.q, now: T + 9000 })).body.presence, [first]);
  const late = await crewStream(c, a);
  assert.deepStrictEqual(evs(late, 'presence').pop(), first);
  // the box stays open (heartbeat at +8 s), so +25 s from the first is still fine, and 20 s after the last it is gone
  c.cohost.sweep(T + 8000 + 19000);
  assert.deepStrictEqual(evs(s, 'presence').pop().editors.length, 1);
  c.cohost.sweep(T + 8000 + 21000);
  assert.deepStrictEqual(evs(s, 'presence').pop(), { questionId: q1, editors: [] });
  // closing the box, or saving, clears it at once
  await c.call('POST', `/${c.code}/question`, { query: b.q, now: T + 40000, body: { action: 'editing', questionId: q1, on: true } });
  await c.call('POST', `/${c.code}/question`, { query: b.q, now: T + 41000, body: { action: 'editing', questionId: q1, on: false } });
  assert.deepStrictEqual(evs(s, 'presence').pop(), { questionId: q1, editors: [] });
  await c.call('POST', `/${c.code}/question`, { query: b.q, now: T + 42000, body: { action: 'editing', questionId: q1, on: true } });
  await c.call('POST', `/${c.code}/question`, { query: b.q, now: T + 43000, body: { action: 'edit', questionId: q1, text: 'done' } });
  assert.deepStrictEqual(evs(s, 'presence').pop(), { questionId: q1, editors: [] });
  // presence is for the question's own session, and not for strangers
  assert.strictEqual((await c.call('POST', `/${c.code}/question`, { body: { action: 'editing', questionId: q1, on: true } })).status, 403);
});

test('pure rules: slot compare-and-set, edit and note versions, presence, reconcile, activity', () => {
  assert.strictEqual(C.slotConflict({ expect: undefined, shownIds: ['9'], targetId: '1' }), null);        // older page: no check
  assert.strictEqual(C.slotConflict({ expect: 'none', shownIds: [], targetId: '1' }), null);
  assert.deepStrictEqual(C.slotConflict({ expect: 'none', shownIds: ['9'], targetId: '1' }), { currentId: '9' });
  assert.strictEqual(C.slotConflict({ expect: '9', shownIds: ['9'], targetId: '1' }), null);
  assert.deepStrictEqual(C.slotConflict({ expect: '9', shownIds: [], targetId: '1' }), { currentId: null });
  assert.strictEqual(C.slotConflict({ expect: 'none', shownIds: ['1'], targetId: '1' }), null);          // already what you want
  assert.strictEqual(C.slotConflict({ expect: 'none', shownIds: ['9'], targetId: '1', force: true }), null);
  assert.strictEqual(C.editConflict({ base: 'a  b', current: 'a b' }), null);
  assert.deepStrictEqual(C.editConflict({ base: 'a', current: 'b' }), { current: 'b' });
  assert.strictEqual(C.editConflict({ base: 'a', current: 'b', force: true }), null);
  assert.strictEqual(C.noteConflict({ base: null, prev: { editedAt: null } }), null);
  assert.ok(C.noteConflict({ base: null, prev: { editedAt: 5 } }));
  assert.strictEqual(C.noteConflict({ base: 5, prev: { editedAt: 5 } }), null);
  assert.strictEqual(C.noteConflict({ prev: { editedAt: 5 } }), null);
  const m = {};
  C.presenceSet(m, 'q', { id: 'a', name: 'Ana' }, true, 1000);
  C.presenceSet(m, 'q', { id: 'b', name: 'Ben' }, true, 5000);
  assert.deepStrictEqual(C.presenceActive(m, 'q', 20999).map((x) => x.name), ['Ana', 'Ben']);
  assert.deepStrictEqual(C.presenceActive(m, 'q', 21000).map((x) => x.name), ['Ben']);
  assert.deepStrictEqual(C.presenceSweep(m, 21000), ['q']);
  assert.deepStrictEqual(C.presenceSweep(m, 25000), ['q']);
  assert.deepStrictEqual(m, {});
  const slot = { value: 'q1', by: { id: 'a', name: 'Ana', role: 'moderator' }, at: 1000 };
  assert.strictEqual(C.reconcileSlot(slot, 'q1', 99999), slot);
  assert.strictEqual(C.reconcileSlot(slot, 'q2', 1000 + C.SLOT_GUARD_MS - 1), slot);
  const host = C.reconcileSlot(slot, 'q2', 1000 + C.SLOT_GUARD_MS);
  assert.deepStrictEqual([host.value, host.by.role], ['q2', 'host']);
  const list = [];
  for (let i = 0; i < 30; i++) C.activityPush(list, { kind: 'question.show', by: {}, at: i });
  assert.strictEqual(list.length, C.ACTIVITY_KEEP);
  assert.deepStrictEqual(C.activityRecent(list).map((x) => x.at), [25, 26, 27, 28, 29]);
  assert.strictEqual(C.activityText('joinCard.off'), 'hid the join card');
  assert.strictEqual(C.validateQuestionCall({ action: 'show', questionId: '123456', expect: 'abc' }).ok, false);
  assert.strictEqual(C.validateQuestionCall({ action: 'show', questionId: '123456', expect: null }).call.expect, 'none');
  assert.strictEqual(C.validateQuestionCall({ action: 'editing', questionId: '123456', on: 'x' }).ok, false);
});

test('every page script parses (a stray quote once broke the whole crew page)', () => {
  const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
  const dir = path.join(__dirname, '..', '..', 'short-link', 'site', 'cohost');
  for (const f of ['cohost.js', 'rules.js', 'demo.js']) assert.doesNotThrow(() => new vm.Script(fs.readFileSync(path.join(dir, f), 'utf8'), { filename: f }), f);
});

// ---------- the page's own rules (server/short-link/site/cohost/rules.js)
const R = require('../../short-link/site/cohost/rules.js');
const UTC = { timeZone: 'UTC' };

test('page: a moderator has the join card; the switches send a target, never "flip"', () => {
  assert.strictEqual(R.can('moderator', 'joinCard'), true);
  assert.strictEqual(R.can('moderator', 'projector'), false);
  const st = { recording: true, paused: false, showJoinCard: false, projector: { lit: false, enabled: true, title: 'P' }, cameras: [{ id: 'c', name: 'C', on: true }] };
  assert.deepStrictEqual(R.pauseAction(st), { act: 'setPaused', args: { on: true } });
  assert.deepStrictEqual(R.pauseAction({ ...st, paused: true }).args, { on: false });
  const tiles = R.tiles(st, true).tiles;
  assert.deepStrictEqual([tiles[0].act, tiles[0].args], ['setProjector', { on: true }]);
  assert.deepStrictEqual(tiles.find((t) => t.id === 'joincard').args, { on: true });
  assert.notStrictEqual(R.actionKey('setPaused', { on: true }), R.actionKey('setPaused', { on: false }));
});

test('page: optimistic changes, and the old state comes back untouched', () => {
  const st = { recording: true, paused: false, pausedTotalMs: 0, showJoinCard: false, macSound: false, projector: { lit: false }, cameras: [{ id: 'c', on: true }, { id: 'd', on: false }] };
  assert.strictEqual(R.optimistic(st, 'setJoinCard', { on: true }).showJoinCard, true);
  assert.strictEqual(R.optimistic(st, 'setJoinCard', { on: false }), st, 'already so: same object');
  assert.strictEqual(R.optimistic(st, 'setProjector', { on: true }).projector.lit, true);
  assert.deepStrictEqual(R.optimistic(st, 'setCamera', { cameraId: 'd', on: true }).cameras.map((c) => c.on), [true, true]);
  const p = R.optimistic(st, 'setPaused', { on: true }, 5000);
  assert.deepStrictEqual([p.paused, p.pausedAt], [true, 5000]);
  const r = R.optimistic(p, 'setPaused', { on: false }, 9000);
  assert.deepStrictEqual([r.paused, r.pausedAt, r.pausedTotalMs], [false, null, 4000]);
  const idle = { ...st, recording: false };
  assert.strictEqual(R.optimistic(idle, 'setPaused', { on: true }, 1), idle);
  assert.strictEqual(st.showJoinCard, false);
  assert.strictEqual(R.optimistic(st, 'pickLayout', { preset: 'x' }), st);
});

test('page: Show carries what was on screen; the 409 becomes a calm note; hide of something not on screen changes nothing', () => {
  const st = { questions: [{ id: '11', status: 'shown', created: '2026-01-01T00:00:00Z' }, { id: '12', status: 'new', created: '2026-01-01T00:01:00Z' }] };
  assert.strictEqual(R.slotExpect(st), '11');
  assert.strictEqual(R.slotExpect({ questions: [{ id: '12', status: 'new' }] }), 'none');
  assert.deepStrictEqual(R.questionBody('show', { questionId: '12', expect: '11' }), { action: 'show', questionId: '12', expect: '11' });
  assert.deepStrictEqual(R.questionBody('show', { questionId: '12', force: true }), { action: 'show', questionId: '12', force: true });
  assert.deepStrictEqual(R.questionBody('edit', { questionId: '12', text: 'x', base: 'y' }), { action: 'edit', questionId: '12', text: 'x', base: 'y' });
  assert.deepStrictEqual(R.questionBody('editing', { questionId: '12', on: true }), { action: 'editing', questionId: '12', on: true });
  const n = R.conflictNote('slot', { current: { id: '11', by: { name: 'Meera S', role: 'moderator' } } });
  assert.strictEqual(n.text, 'Meera just showed another question');
  assert.strictEqual(n.mineLabel, 'Show yours anyway');
  assert.strictEqual(R.conflictNote('slot', { current: { id: null, by: { name: 'Host', role: 'host' } } }).text, 'The host just cleared the screen');
  const e = R.conflictNote('edit', { current: { text: 'theirs' } });
  assert.deepStrictEqual([e.theirsLabel, e.mineLabel], ['Keep theirs', 'Use mine']);
  const hid = R.applyQuestionEvent(st, { action: 'hide', id: '12' });
  assert.strictEqual(hid.questions.find((q) => q.id === '12').status, 'new');
  assert.strictEqual(R.applyQuestionEvent(st, { action: 'hide', id: '12' }).questions.find((q) => q.id === '11').status, 'shown');
  assert.strictEqual(R.applyQuestionEvent(st, { action: 'sync', id: '11', status: 'answered' }).questions[0].status, 'answered');
});

test('page: who showed what, the last five things, who is editing (and when it fades)', () => {
  const at = Date.UTC(2026, 0, 1, 4, 12);
  const info = { value: '11', by: { name: 'Meera S', role: 'moderator' }, at };
  assert.strictEqual(R.shownBy(info, true, UTC), 'Shown by Meera S · 4:12');
  assert.strictEqual(R.shownBy(info, false, UTC), '');
  assert.strictEqual(R.joinCardBy({ value: true, by: info.by, at }, true, UTC), 'Shown by Meera S · 4:12');
  assert.strictEqual(R.joinCardBy({ value: true, by: info.by, at }, false, UTC), '');
  const list = [];
  for (let i = 0; i < 7; i++) list.push({ kind: i % 2 ? 'joinCard.off' : 'question.show', by: { name: i === 6 ? 'Host' : 'Arjun K', role: i === 6 ? 'host' : 'operator' }, at: at + i * 60000 });
  const lines = R.activityLines(list, UTC);
  assert.strictEqual(lines.length, 5);
  assert.strictEqual(lines[0].text, 'The host showed a question');
  assert.strictEqual(lines[1].text, 'Arjun hid the join card');
  assert.strictEqual(lines[0].time, '4:18');
  let store = R.presenceApply({}, { questionId: 'q', editors: [{ id: 'b', name: 'Arjun K' }, { id: 'me', name: 'Me' }] }, 1000);
  assert.deepStrictEqual(R.editorsOn(store, 'q', 'me', 1000).map((x) => x.name), ['Arjun K']);
  assert.strictEqual(R.editingText(R.editorsOn(store, 'q', 'me', 1000)), 'Arjun is editing');
  assert.strictEqual(R.editorsOn(store, 'q', 'me', 1000 + R.PRESENCE_MS).length, 0, 'gone 20 s after the last word from the server');
  assert.strictEqual(R.editingText([{ name: 'A B' }, { name: 'C D' }]), 'A and C are editing');
  assert.strictEqual(R.editingText([{ name: 'A' }, { name: 'C' }, { name: 'D' }]), 'A and 2 others are editing');
  store = R.presenceApply(store, { questionId: 'q', editors: [] }, 2000);
  assert.deepStrictEqual(store, {});
});

test('page: a double click is one press; a note that clashed waits for Keep theirs / Use mine', () => {
  let g = R.pressGate(null, 'k', 1000);
  assert.strictEqual(g.ok, true);
  assert.strictEqual(R.pressGate(g.last, 'k', 1300).ok, false);
  assert.strictEqual(R.pressGate(g.last, 'other', 1300).ok, true);
  assert.strictEqual(R.pressGate(g.last, 'k', 1000 + R.DEBOUNCE_MS).ok, true);
  const item = R.outboxItem('noteEdit', 'c1', { noteId: 'n1', text: 'mine', base: null }, 1);
  assert.deepStrictEqual(R.noteChangeBody(item), { cid: 'c1', text: 'mine', base: null });
  const after = R.outboxAfter(item, { ok: false, status: 409, conflict: true, current: { id: 'n1', text: 'theirs', editedAt: 77 } });
  assert.strictEqual(after.item.state, 'conflict');
  assert.deepStrictEqual(R.outboxFlushable([after.item], new Set()), [], 'nothing is sent again until the person chooses');
  const rows = R.noteRowsWith([{ id: 'n1', by: { id: 'me', name: 'Me' }, text: 'theirs', at: 5, editedAt: 77 }], [after.item], { id: 'me', role: 'moderator', name: 'Me' }, UTC);
  assert.deepStrictEqual([rows[0].text, rows[0].pending, rows[0].mine], ['theirs', 'conflict', 'mine']);
  const again = R.outboxUseMine(after.item);
  assert.deepStrictEqual(R.noteChangeBody(again), { cid: 'c1', text: 'mine', base: 77, force: true });
  assert.strictEqual(R.ackNote({ ok: true, message: 'Already stopped by Ravi' }), 'Already stopped by Ravi');
  assert.strictEqual(R.ackNote({ ok: false, message: 'x' }), '');
});
