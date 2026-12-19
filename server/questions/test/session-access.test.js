'use strict';
// Who can do what with a saved session, asked through session-access.js only (no routes). One table, one row per kind of person.
const test = require('node:test');
const assert = require('node:assert/strict');
const { fakeLib } = require('./helpers-lib');
const { makeSessionAccess, normEmail, accessRole, canEditRole } = require('../appsail/session-access');

const OWNER = { userId: 'u1', email: 'ada@x.org' };
async function world() {
  const { lib } = fakeLib();
  const crew = [{ id: 'c1', name: 'Op', role: 'operator', email: 'op@x.org', userId: 'u2' }, { id: 'c2', name: 'Mod', role: 'moderator', email: 'mod@x.org', userId: 'u3' }];
  const { id } = await lib.insert('LibSession', { code: '123456', owner_id: 'u1', owner_email: 'ada@x.org', crew: JSON.stringify(crew) });
  const access = makeSessionAccess({ lib });
  await access.seedCrew(id, 'ada@x.org', crew, 'u1');
  const row = (await lib.select('LibSession', { id }))[0];
  return { lib, access, row, id };
}

test('grantFor: the who-can-do-what table', async () => {
  const { access, row } = await world();
  await access.share(row, await access.grantFor(row, OWNER), 'view@x.org', 'view');
  await access.share(row, await access.grantFor(row, OWNER), 'edit@x.org', 'edit');
  const flags = (g) => g && [g.role, g.isOwner, g.canEdit, g.canShare, g.canRemove, g.canSetVideo, g.canManagePackage];
  const table = [
    ['owner', OWNER, ['owner', true, true, true, true, true, true]],
    ['operator (crew)', { userId: 'u2', email: 'OP@x.org' }, ['editor', false, true, true, false, false, false]],
    ['moderator (crew)', { userId: 'u3', email: 'mod@x.org' }, ['crew', false, false, false, false, false, false]],
    ['invited to view', { userId: 'u4', email: 'view@x.org' }, ['invited', false, false, false, false, false, false]],
    ['invited to edit', { userId: 'u5', email: 'edit@x.org' }, ['editor', false, true, true, false, false, false]],
    ['stranger', { userId: 'u9', email: 'nobody@x.org' }, null],
    ['no email', { userId: 'u9', email: '' }, null],
    ['bad email', { userId: 'u9', email: 'not an email' }, null],
  ];
  for (const [name, who, want] of table) assert.deepEqual(flags(await access.grantFor(row, who)), want, name);
  assert.equal((await access.grantFor(row, OWNER)).userId, 'u1');
});

test('an operator whose access row is gone has no access, even though the crew list says operator', async () => {
  const { lib, access, row } = await world();
  const a = (await lib.select('LibAccess', { session: row.id, email: 'op@x.org' }))[0];
  await lib.remove('LibAccess', a.id);
  assert.equal(await access.grantFor(row, { userId: 'u2', email: 'op@x.org' }), null);
});

test('seedCrew: operator -> editor, moderator -> crew, owner -> owner; a crew row upgrades; nobody twice', async () => {
  const { lib, access, row, id } = await world();
  const roles = async () => Object.fromEntries((await lib.select('LibAccess', { session: id })).map((a) => [a.email, a.role]));
  assert.deepEqual(await roles(), { 'ada@x.org': 'owner', 'op@x.org': 'editor', 'mod@x.org': 'crew' });
  const crew2 = [{ email: 'mod@x.org', role: 'operator' }, { email: 'op@x.org', role: 'moderator' }, { name: 'no email', role: 'operator' }];
  await access.seedCrew(id, 'ada@x.org', crew2, 'u1');
  assert.deepEqual(await roles(), { 'ada@x.org': 'owner', 'op@x.org': 'editor', 'mod@x.org': 'editor' }, 'crew upgrades to editor; editor never drops to crew');
  assert.equal((await lib.select('LibAccess', { session: id })).length, 3);
});

test('share and unshare rules', async () => {
  const { lib, access, row } = await world();
  const owner = await access.grantFor(row, OWNER);
  const op = await access.grantFor(row, { userId: 'u2', email: 'op@x.org' });
  const mod = await access.grantFor(row, { userId: 'u3', email: 'mod@x.org' });
  const roles = async () => Object.fromEntries((await lib.select('LibAccess', { session: row.id })).map((a) => [a.email, a.role]));
  assert.deepEqual(await access.share(row, mod, 'x@x.org', 'view'), { status: 403, body: { error: 'Only the host and people who can edit can share.' } });
  assert.deepEqual(await access.share(row, op, 'bad', 'view'), { status: 400, body: { error: 'Give an email address.' } });
  assert.deepEqual(await access.share(row, op, ' New@X.org ', 'view'), { status: 200, body: { ok: true } });
  assert.equal((await roles())['new@x.org'], 'invited');
  assert.deepEqual(await access.share(row, op, 'new@x.org', 'edit'), { status: 403, body: { error: 'Only the host can change what someone can do.' } }, 'an editor never changes a role');
  assert.equal((await roles())['new@x.org'], 'invited');
  assert.deepEqual(await access.share(row, op, 'new@x.org', 'view'), { status: 200, body: { ok: true } }, 'asking for what they already have is fine');
  await access.share(row, owner, 'new@x.org', 'edit');
  assert.equal((await roles())['new@x.org'], 'editor', 'the owner: view -> edit changes the role');
  await access.share(row, owner, 'new@x.org', undefined);
  assert.equal((await roles())['new@x.org'], 'invited', 'and back');
  await access.share(row, owner, 'mod@x.org', 'view');
  assert.equal((await roles())['mod@x.org'], 'crew', 'crew rows are not re-roled by sharing');
  await access.share(row, owner, 'view@x.org', 'view'); await access.share(row, owner, 'edit@x.org', 'edit');
  const editor = await access.grantFor(row, { userId: 'u5', email: 'edit@x.org' });
  const viewer = await access.grantFor(row, { userId: 'u4', email: 'view@x.org' });
  assert.equal((await access.share(row, viewer, 'y@x.org', 'view')).status, 403, 'Can view cannot invite');
  assert.equal((await access.share(row, editor, 'y@x.org', 'edit')).status, 200, 'Can edit invites, even as Can edit');
  assert.equal((await roles())['y@x.org'], 'editor');
  assert.equal((await access.unshare(row, editor, 'y@x.org')).status, 403, 'only the owner removes');
  await access.share(row, op, 'ada@x.org', 'edit');
  assert.equal((await roles())['ada@x.org'], 'owner', 'the owner row stays');
  // unshare: the host only
  assert.deepEqual(await access.unshare(row, op, 'new@x.org'), { status: 403, body: { error: 'Only the host can remove people.' } });
  assert.deepEqual(await access.unshare(row, owner, 'ada@x.org'), { status: 400, body: { error: 'The owner stays.' } });
  assert.deepEqual(await access.unshare(row, owner, () => 'new@x.org'), { status: 200, body: { ok: true } });
  assert.equal((await roles())['new@x.org'], undefined);
  assert.deepEqual(await access.unshare(row, owner, 'gone@x.org'), { status: 200, body: { ok: true } }, 'removing someone who is not there is fine');
  assert.deepEqual(await access.unshare(row, owner, ''), { status: 400, body: { error: 'Give an email address.' } });
});

test('share stops at 50 people', async () => {
  const { lib, access, row } = await world();
  const owner = await access.grantFor(row, OWNER);
  for (let i = 0; i < 50; i++) await lib.insert('LibAccess', { session: row.id, email: `p${i}@x.org`, role: 'invited', invited_by: 'u1' });
  const r = await access.share(row, owner, 'late@x.org', 'view');
  assert.equal(r.status, 409);
  assert.match(r.body.error, /most people it can be \(50\)/);
});

test('people, sharedCount, grantedTo, revokeAll', async () => {
  const { lib, access, row, id } = await world();
  const owner = await access.grantFor(row, OWNER);
  await access.share(row, owner, 'view@x.org', 'view');
  assert.deepEqual((await access.people(row, OWNER)).map((p) => [p.email, p.role, p.canEdit, p.mine]).sort(),
    [['ada@x.org', 'owner', true, true], ['mod@x.org', 'crew', false, true], ['op@x.org', 'editor', true, true], ['view@x.org', 'invited', false, true]]);
  assert.equal(await access.sharedCount(id, OWNER), 3, 'everyone but the owner');
  assert.equal(await access.sharedCount(id, { userId: 'u2', email: 'op@x.org' }), 2, 'not counting me');
  assert.deepEqual(await access.grantedTo({ email: 'VIEW@x.org' }), [{ session: id, role: 'invited' }]);
  assert.deepEqual(await access.grantedTo({ email: '' }), []);
  await access.revokeAll(id);
  assert.equal((await lib.select('LibAccess', { session: id })).length, 0);
});

test('email and role helpers', () => {
  assert.equal(normEmail(' Ada@X.org '), 'ada@x.org');
  assert.equal(normEmail('nope'), '');
  assert.equal(accessRole('edit'), 'editor'); assert.equal(accessRole('view'), 'invited'); assert.equal(accessRole(undefined), 'invited');
  assert.ok(canEditRole('owner') && canEditRole('editor')); assert.ok(!canEditRole('invited') && !canEditRole('crew') && !canEditRole(null));
});
