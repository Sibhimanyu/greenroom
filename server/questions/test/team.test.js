'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { findTeamSession } = require('../appsail/team');
const { handle } = require('../appsail/core');

const rnd = (() => { let n = 0; return (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 37 + i * 11) % 251); })();

// A store that behaves like the Data Store before the hand-made columns exist: no team_code query, createSession keeps no new columns.
function oldStore() {
  const s = { sessions: {}, qs: {}, n: 100000 };
  return Object.assign(s, {
    async getSession(c) { return s.sessions[c] || null; },
    async getSessionByTeamCode() { throw new Error('no such column team_code'); },
    async createSession(x) { const { team_code, everyone_sees, ...legacy } = x; s.sessions[x.code] = legacy; return false; },
    async countSessionQuestions() { return 0; }, async listQuestions() { return []; },
  });
}

test('S9.14 a live session from before team codes keeps working with its one code', async () => {
  const store = oldStore();
  store.sessions['123456'] = { code: '123456', host_key_hash: 'h', expires_at: 9e12, is_open: true, opened_ms: 0 };   // no team_code
  assert.strictEqual((await findTeamSession(store, '123456')).code, '123456');
  assert.strictEqual(await findTeamSession(store, '654321'), null);
  assert.strictEqual(await findTeamSession(store, ''), null);
});

test('S9.14 a session that has a team code is found only by it, never by its audience code', async () => {
  const store = { async getSession(c) { return c === '111111' ? { code: '111111', team_code: '222222' } : null; },
    async getSessionByTeamCode(c) { return c === '222222' ? { code: '111111', team_code: '222222' } : null; } };
  assert.strictEqual((await findTeamSession(store, '222222')).code, '111111');
  assert.strictEqual(await findTeamSession(store, '111111'), null);
});

test('S9.14 publishing before the columns exist: a new session still works, with one code for both jobs', async () => {
  const store = oldStore();
  const made = await handle({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store, now: 1000, randomBytes: rnd });
  assert.strictEqual(made.status, 201);
  assert.strictEqual(made.body.teamCode, made.body.code);
  assert.strictEqual((await handle({ method: 'GET', path: `/api/questions/code/${made.body.code}`, store, now: 1001 })).body.kind, 'audience');
  // the setting and the reply columns are missing: a clear refusal, not a crash, and the audience sees everything as before
  store.setEveryoneSees = async () => { throw new Error('no column'); };
  const H = { 'x-host-key': made.body.hostKey };
  assert.strictEqual((await handle({ method: 'POST', path: `/api/questions/session/${made.body.code}/settings`, headers: H, body: { everyoneSees: true }, store, now: 1002 })).status, 503);
});

test('S9.15 the session expires 12 hours after the Mac was last heard from, and the Mac keeps it alive', async () => {
  const store = oldStore();
  store.extendSession = async (c, at) => { store.sessions[c].expires_at = at; };
  const made = await handle({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store, now: 0, randomBytes: rnd });
  const H = { 'x-host-key': made.body.hostKey };
  const HOUR = 3600 * 1000;
  assert.strictEqual(store.sessions[made.body.code].expires_at, 12 * HOUR);
  await handle({ method: 'GET', path: `/api/questions/session/${made.body.code}/questions`, headers: H, store, now: 5 * HOUR });
  assert.strictEqual(store.sessions[made.body.code].expires_at, 17 * HOUR, 'a read by the Mac pushes it forward');
  await handle({ method: 'GET', path: `/api/questions/session/${made.body.code}/questions`, headers: H, store, now: 5 * HOUR + 1000 });
  assert.strictEqual(store.sessions[made.body.code].expires_at, 17 * HOUR, 'but not on every read');
  assert.strictEqual((await handle({ method: 'GET', path: `/api/questions/session/${made.body.code}`, store, now: 18 * HOUR })).status, 404, 'abandoned: gone by itself');
});

test('S9.14 New code: a fresh team code on the same session, host only; the old one finds nothing', async () => {
  const store = { sessions: {}, async getSession(c) { return this.sessions[c] || null; },
    async getSessionByTeamCode(c) { return Object.values(this.sessions).find((x) => x.team_code === c) || null; },
    async createSession(x) { this.sessions[x.code] = x; }, async setTeamCode(c, t) { this.sessions[c].team_code = t; } };
  const made = await handle({ method: 'POST', path: '/api/questions/session', body: { teamCode: true }, store, now: 1000, randomBytes: rnd });
  const path = `/api/questions/session/${made.body.code}/team-code`;
  assert.strictEqual((await handle({ method: 'POST', path, store, now: 1001, randomBytes: rnd })).status, 403);
  const r = await handle({ method: 'POST', path, headers: { 'x-host-key': made.body.hostKey }, store, now: 1002, randomBytes: rnd });
  assert.strictEqual(r.status, 200);
  assert.strictEqual(r.body.previous, made.body.teamCode);
  assert.notStrictEqual(r.body.teamCode, made.body.teamCode);
  assert.notStrictEqual(r.body.teamCode, made.body.code);
  assert.strictEqual((await handle({ method: 'GET', path: `/api/questions/code/${made.body.teamCode}`, store, now: 1003 })).status, 404);
  assert.strictEqual((await handle({ method: 'GET', path: `/api/questions/code/${r.body.teamCode}`, store, now: 1003 })).body.kind, 'presenter');
  assert.strictEqual(store.sessions[made.body.code].code, made.body.code, 'the audience code is untouched');
});
