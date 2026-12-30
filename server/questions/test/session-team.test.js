'use strict';
// Who the owner is offered a quick send to after a room (day-27-team-suggestions), and rows made by joining taken away at its end.
const test = require('node:test');
const assert = require('node:assert');
const { makeSessionTeam } = require('../appsail/session-team');
const { makeSessionAccess } = require('../appsail/session-access');

function fakeLib() {
  const tables = {};
  let n = 0;
  const of = (t) => tables[t] || (tables[t] = []);
  return {
    select: async (t, where = {}) => of(t).filter((r) => Object.entries(where).every(([k, v]) => String(r[k]) === String(v))).map((r) => ({ ...r })),
    insert: async (t, row) => { const r = { id: String(++n), ...row }; of(t).push(r); return { ...r }; },
    update: async (t, id, patch) => { Object.assign(of(t).find((r) => r.id === String(id)), patch); },
    remove: async (t, id) => { tables[t] = of(t).filter((r) => r.id !== String(id)); },
  };
}
const HOUR = 3600000, T = 1800000000000, OWNER = 'ada@x.org';
// The room Control this room made, and the recording saved in a row of its own while it was open.
async function world({ room = true, live = [] } = {}) {
  const lib = fakeLib();
  const made = (o) => lib.insert('LibSession', { owner_id: 'u1', owner_email: OWNER, started: T, ended: 0, ...o });
  const session = await made({ code: '123456', session_key: 'k1', crew: '[]' });
  const recording = await made({ code: '', session_key: 'l:rec', started: T + 60000, ended: T + HOUR, crew: '[]', ...(room ? { room_rec: 1 } : {}) });
  const team = makeSessionTeam({ lib, saysRoom: async (k) => room && k === 'k1', crewNow: async () => live, clock: () => T + 2 * HOUR });
  const invite = (email, role, o = {}) => lib.insert('CrewInvite', { session: session.id, email, role, state: 'joined', mail_state: 'sent', ...o });
  const access = (email, role, by, on = session) => lib.insert('LibAccess', { session: on.id, email, role, invited_by: by });
  const row = async (id) => (await lib.select('LibSession', { id }))[0];
  return { lib, team, session, recording, invite, access, row };
}
const short = (list) => list.map((p) => [p.email.split('@')[0], p.role, p.has]);

test('a room: everybody who came, once, most responsible role first', async () => {
  const w = await world({ live: [{ id: 'c1', name: 'Dee', role: 'moderator', door: true, userId: 'u4', email: 'dee@x.org' }] });
  await w.invite('pia@x.org', 'presenter');
  await w.invite('pia@x.org', 'moderator');
  await w.invite('omar@x.org', 'operator', { state: 'pending' });
  await w.invite('rex@x.org', 'operator', { state: 'revoked', mail_state: 'removed' });
  await w.invite('lee@x.org', 'presenter', { mail_state: 'removed' });
  await w.invite(OWNER, 'operator');
  await w.access('nila@x.org', 'helper-edit', 'u3');
  await w.access('nila@x.org', 'invited', 'u1', w.recording);
  assert.deepStrictEqual(short(await w.team.team(await w.row(w.recording.id))), [['nila', 'operator', true], ['dee', 'moderator', false], ['pia', 'moderator', false]]);
});

test('an everyday session has no team', async () => {
  const w = await world({ room: false });
  await w.invite('pia@x.org', 'moderator');
  await w.access('nila@x.org', 'editor', 'u3');
  for (const id of [w.session.id, w.recording.id]) assert.deepStrictEqual(await w.team.team(await w.row(id)), []);
});

test('the end of a room takes away what joining made, never what was given', async () => {
  const w = await world();
  await w.lib.update('LibSession', w.session.id, { crew: JSON.stringify([{ name: 'Nila', role: 'operator', email: 'nila@x.org', userId: 'u3' }, { name: 'Sam', role: 'moderator', email: 'sam@x.org', userId: 'u5' }]) });
  await w.access('nila@x.org', 'editor', 'u3');
  await w.access('sam@x.org', 'editor', 'u1');   // the owner's own Can edit
  assert.strictEqual(await w.team.endRoom(await w.row(w.session.id)), 1);
  await w.lib.update('LibSession', w.session.id, { ended: T + HOUR });
  const access = makeSessionAccess({ lib: w.lib });
  const row = await w.row(w.session.id);
  assert.strictEqual(await access.grantFor(row, { userId: 'u3', email: 'nila@x.org' }), null);
  assert.strictEqual((await access.grantFor(row, { userId: 'u5', email: 'sam@x.org' })).role, 'editor');
  assert.deepStrictEqual(short(await w.team.team(await w.row(w.recording.id))).map((p) => p[0]), ['nila', 'sam']);
});

test('the host takes a presenter off, and lets them back; a door person removed is forgotten', async () => {
  const w = await world();
  await w.invite('pia@x.org', 'presenter');
  await w.lib.update('LibSession', w.session.id, { crew: JSON.stringify([{ name: 'Dee', role: 'moderator', came: 'dee@x.org', cameId: 'u4' }]) });
  const names = async () => (await w.team.team(await w.row(w.recording.id))).map((p) => p.email.split('@')[0]);
  await w.team.presenter('k1', 'pia@x.org', true);
  await w.team.struck('k1', 'dee@x.org');
  assert.deepStrictEqual(await names(), []);
  await w.team.presenter('k1', 'pia@x.org', false);
  assert.deepStrictEqual(await names(), ['pia']);
});
