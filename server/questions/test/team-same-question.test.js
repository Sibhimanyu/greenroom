// "The same question again" (core.js, LS5): a room's team may add a removed one again, and two askers' equal words stay two.
// A phone's resend is as before.
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { handle } = require('../appsail/core.js');

function fakeStore() {
  const s = { sessions: {}, qs: {}, n: 100000 };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async createSession(x) { s.sessions[x.code] = x; },
    async openSession(c, openedMs, expiresAt) { Object.assign(s.sessions[c], { is_open: true, opened_ms: openedMs, expires_at: expiresAt }); },
    async getQuestion(id) { return s.qs[id] || null; },
    async listQuestions(c) { return Object.values(s.qs).filter((q) => q.session_code === c); },
    async insertQuestion(q) { const id = String(++s.n); s.qs[id] = { ...q, id }; return id; },
    async setStatus(id, st) { s.qs[id].status = st; },
    async countRecentQuestions() { return 0; },
  });
}

async function setup() {
  const store = fakeStore();
  const made = await handle({ method: 'POST', path: '/api/questions/session', body: {}, store, now: 1000 });
  const { code, hostKey } = made.body;
  const key = { 'x-host-key': hostKey };
  const call = (path, body, more) => handle({ method: 'POST', path: '/api/questions' + path, body, store, now: 2000, ...more });
  await call(`/session/${code}/open`, {}, { headers: key, now: 1500 });
  const add = async (body, more) => {
    const r = await call(`/session/${code}/question`, body, more);
    assert.strictEqual(r.status, 201);
    return r.body.id;
  };
  const remove = async (id) => assert.strictEqual((await call(`/question/${id}/status`, { status: 'hidden' }, { headers: key })).status, 200);
  return { store, add, remove, key };
}

const TEAM = [
  ['the host’s Mac', 'room-host-aaaa1111', (c) => ({ headers: c.key })],
  ['a helper', 'room-crew-bbbb2222', () => ({ trusted: true })],
];

for (const [who, deviceId, as] of TEAM) {
  test(`${who}: add, remove, add again is a new visible question`, async () => {
    const c = await setup();
    const q = { text: 'Where do the clips go?', deviceId };
    const first = await c.add(q, as(c));
    await c.remove(first);
    const again = await c.add(q, as(c));
    assert.notStrictEqual(again, first);
    assert.strictEqual(c.store.qs[again].status, 'new');
    assert.strictEqual(await c.add(q, as(c)), again, 'and a second send of that one adds nothing');
  });

  test(`${who}: the same words for two askers are two questions; a double send is one`, async () => {
    const c = await setup();
    const ravi = { text: 'When is lunch?', name: 'Ravi', deviceId };
    const first = await c.add(ravi, as(c));
    assert.strictEqual(await c.add(ravi, as(c)), first);
    const second = await c.add({ ...ravi, name: 'Ana' }, as(c));
    assert.notStrictEqual(second, first);
    assert.deepStrictEqual([c.store.qs[first].name, c.store.qs[second].name], ['Ravi', 'Ana']);
    assert.strictEqual(Object.keys(c.store.qs).length, 2);
  });
}

test('a participant resending a removed question gets the old id, whatever name or device id it sends', async () => {
  const c = await setup();
  for (const deviceId of ['phone-cccc3333', 'room-host-dddd4444']) {
    const q = { text: 'from ' + deviceId, name: 'Sam', deviceId };
    const first = await c.add(q);
    await c.remove(first);
    assert.strictEqual(await c.add(q), first);
    assert.strictEqual(await c.add({ ...q, name: 'Other' }), first);
  }
  assert.strictEqual(Object.keys(c.store.qs).length, 2);
});
