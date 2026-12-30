'use strict';
const test = require('node:test');
const assert = require('node:assert');
const { handle } = require('../appsail/core');
const { makeStage } = require('../appsail/stage');

function fakeStore() {
  const s = { sessions: {} };
  return Object.assign(s, { async getSession(c) { return s.sessions[c] || null; }, async getSessionByTeamCode(c) { return Object.values(s.sessions).find((x) => x.team_code === c) || null; }, async endSession(c, now) { s.sessions[c].expires_at = now; }, async closeSession(c) { s.sessions[c].is_open = false; }, async createSession(x) { s.sessions[x.code] = x; } });
}
const noTimers = () => ({ unref() {} });
let n = 0;
const rnd = (len) => Buffer.alloc(len, 0).map((_, i) => (++n * 31 + i * 7) % 251);

async function setup(opts = {}) {
  const store = fakeStore();
  const stage = makeStage({ randomBytes: rnd, setInterval: noTimers, startSeq: 0 });
  const created = await handle({ method: 'POST', path: '/api/questions/session', body: { title: 't', teamCode: true }, store, now: 1000, randomBytes: rnd });
  const { code: audienceCode, teamCode: code, hostKey } = created.body;   // the stage and co-host rooms are the TEAM code's
  void audienceCode;
  const call = (method, path, o = {}) => stage.handle({ method, path: '/api/stage' + path, headers: o.headers || {}, query: o.query || {}, body: o.body, store, now: o.now || 2000, ip: o.ip || '1.1.1.1', limits: o.limits || null });
  const host = { 'x-host-key': hostKey };
  const reg = await call('POST', '/session', { headers: host, body: { code } });
  return { store, stage, call, code, audienceCode, hostKey, host, presenterCode: reg.body.presenterCode, reg };
}
// A presenter who knocked and was allowed.
async function joined(ctx, o = {}) {
  const j = await ctx.call('POST', '/join', { body: { presenterCode: ctx.presenterCode, name: o.name === undefined ? 'Pat' : o.name, browser: o.browser, canPresent: o.canPresent }, headers: o.headers, now: o.now });
  const admit = await ctx.call('POST', `/${ctx.presenterCode}/admit`, { headers: ctx.host, body: { id: j.body.knockId, allow: true }, now: o.now });
  return { token: j.body.presenterToken, pres: { 'x-presenter-token': j.body.presenterToken }, j, admit, id: j.body.knockId };
}
// A presenter is who their pass says, through a reload (plans/rooms/briefs/day-29-same-presenter.md): `joined` names it.
const signals = async (c) => (await c.call('GET', `/${c.presenterCode}/signals`, { headers: c.host, query: { role: 'host', after: '0' } })).body.signals;
const passes = async (c) => (await signals(c)).filter((s) => s.type === 'joined').map((s) => s.data);

test('a reload says the same pass; somebody else in that slot says another; nothing of the token is said', async () => {
  const c = await setup();
  const a = await joined(c, { name: 'sibhi' });
  const [first] = await passes(c);
  assert.match(first.pass, /^[0-9a-f]{16}$/);
  assert.ok(!a.token.includes(first.pass));
  await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, presenterToken: a.token } });
  assert.deepStrictEqual((await passes(c)).at(-1), { pass: first.pass });
  await joined(c, { name: 'sibhi' });   // let into the same slot
  assert.notStrictEqual((await passes(c)).at(-1).pass, first.pass);
});

test('moved to another browser: the new pass says which it takes over', async () => {
  const c = await setup();
  const a = await joined(c, { name: 'sibhi' });
  const [first] = await passes(c);
  const ticket = (await c.call('POST', `/${c.presenterCode}/handoff`, { headers: a.pres, query: { t: a.token }, body: {} })).body.ticket;
  await c.call('POST', '/join', { body: { presenterCode: c.presenterCode, handoff: ticket } });
  const last = (await passes(c)).at(-1);
  assert.strictEqual(last.was, first.pass);
  assert.notStrictEqual(last.pass, first.pass);
});
