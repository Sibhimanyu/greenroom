'use strict';
// Edit grants, the pure part (grant-rules.js): (wanted, actual) -> action, Zoho's answers, words.
const test = require('node:test');
const assert = require('node:assert/strict');
const GR = require('../appsail/grant-rules');

const base = { want: true, linked: true, copyReady: true, permId: '', state: '', refused: false, verify: false };

test('decide: the table of (wanted, actual) -> action and state', () => {
  const rows = [
    ['Can edit, all ready, nothing yet', {}, 'add', 'applying'],
    ['Can edit, WorkDrive not connected', { linked: false }, 'none', 'needs_connect'],
    ['Can edit, copy not saved yet', { copyReady: false }, 'none', 'needs_copy'],
    ['not connected wins over copy not ready', { linked: false, copyReady: false }, 'none', 'needs_connect'],
    ['already granted, plain check', { permId: 'P1', state: 'active' }, 'none', 'active'],
    ['already granted, verify', { permId: 'P1', state: 'active', verify: true }, 'verify', 'active'],
    ['granted but the copy is gone: still granted', { permId: 'P1', state: 'active', copyReady: false }, 'none', 'active'],
    ['adopted (not ours), verify: leave alone', { state: 'active', verify: true }, 'none', 'active'],
    ['refused once: sticky', { state: 'refused', refused: true }, 'none', 'refused'],
    ['applying, retried', { state: 'applying' }, 'add', 'applying'],
    ['no longer Can edit, we made a permission', { want: false, permId: 'P1', state: 'active' }, 'remove', 'removing'],
    ['no longer Can edit, nothing of ours', { want: false, permId: '', state: 'needs_connect' }, 'forget', ''],
    ['no longer Can edit, an adopted permission: never removed', { want: false, permId: '', state: 'active' }, 'forget', ''],
  ];
  for (const [name, o, action, state] of rows) assert.deepEqual(GR.decide({ ...base, ...o }), { action, state }, name);
});

test('ownerFailed: what the row says when the owner cannot be reached', () => {
  assert.equal(GR.ownerFailed('add'), 'owner_offline');
  assert.equal(GR.ownerFailed('remove'), 'removing');
  assert.equal(GR.ownerFailed('verify'), 'active');
});

test('classify: Zoho answers become one of a few kinds; every refusal code in W172 is a refusal', () => {
  assert.equal(GR.classify(200, {}).kind, 'ok');
  for (const code of ['R905', 'R910', 'R911', 'R914', 'R952', 'R953', 'R955', 'R956', 'R260', 'R971', 'R973', 'R974']) assert.deepEqual(GR.classify(422, { errors: [{ id: code }] }), { kind: 'refused', code }, code);
  assert.deepEqual(GR.classify(422, { errors: [{ id: 'R214' }] }), { kind: 'unknown_email', code: 'R214' });
  assert.equal(GR.classify(401, {}).kind, 'auth');
  assert.equal(GR.classify(404, {}).kind, 'missing');
  assert.equal(GR.classify(500, {}).kind, 'transient');
  assert.equal(GR.classify(422, { errors: [{ id: 'R012' }] }).kind, 'transient');
  assert.equal(GR.classify(0, {}).kind, 'transient');
});

test('perms: parsed from the folder listing; matched by permission id, else by the stored Zoho email', () => {
  const perms = GR.parsePerms({ data: [{ id: 'F-1', attributes: { email_id: 'Meera@Zoho.com', role_id: 5 } }, { id: 'F-2', attributes: { email_id: 'x@y.org' } }, null] });
  assert.deepEqual(perms[0], { id: 'F-1', email: 'meera@zoho.com', role: 5 });
  assert.equal(GR.present(perms, { permId: 'F-1' }), true);
  assert.equal(GR.present(perms, { permId: 'F-9', zohoEmail: 'meera@zoho.com' }), false, 'a stored id that is gone is missing even if the email is there');
  assert.equal(GR.present(perms, { zohoEmail: 'MEERA@zoho.com' }), true);
  assert.equal(GR.present(perms, { zohoEmail: 'nobody@zoho.com' }), false);
  assert.deepEqual(GR.parsePerms({}), []);
});

test('words: W172, no em dashes', () => {
  const all = [];
  for (const state of GR.STATES) for (const who of ['self', 'owner']) for (const code of ['', 'R910', 'R214']) all.push(GR.message(state, { owner: 'Ada Lovelace', code, email: 'meera@x.org', who }));
  for (const m of all) assert.ok(!/[\u2014\u2013]/.test(m), m);
  assert.equal(GR.message('needs_connect', {}), 'Connect WorkDrive to edit this session. Until then you can view it.');
  assert.equal(GR.message('needs_copy', { owner: 'Ada Lovelace' }), 'You can edit once Ada saves this session to the cloud.');
  assert.equal(GR.message('applying', {}), 'Getting edit access in WorkDrive...');
  assert.equal(GR.message('refused', { owner: 'Ada', code: 'R910' }), "Ada's Zoho organisation doesn't allow sharing outside it, so you can view this session but not edit it. Ask Ada to allow outside sharing, or connect a WorkDrive in the same organisation.");
  assert.equal(GR.message('refused', { code: 'R214', email: 'meera@x.org' }), "Zoho doesn't know the email meera@x.org. Connect WorkDrive with the account you use in Zoho.");
  assert.equal(GR.message('owner_offline', { owner: 'Ada' }), 'Ada needs to reconnect WorkDrive in Greenroom before you can edit.');
  assert.equal(GR.message('refused', { code: 'R910', email: 'meera@x.org', who: 'owner' }), 'meera can only view: Zoho refused to share with them (outside the organisation).');
  assert.equal(GR.message('removing', { email: 'ravi@x.org', who: 'owner' }), 'ravi still has WorkDrive access until you reconnect WorkDrive.');
});

test('backoff grows and stops growing; only an active grant edits; sharing scopes are recognised', () => {
  assert.ok(GR.backoffMs(1) < GR.backoffMs(2) && GR.backoffMs(2) < GR.backoffMs(3));
  assert.equal(GR.backoffMs(40), GR.backoffMs(41));
  for (const s of GR.STATES) assert.equal(GR.actsAsEditor(s), s === 'active');
  assert.equal(GR.hasSharingScopes('WorkDrive.files.ALL,ZohoFiles.files.ALL'), false);
  assert.equal(GR.hasSharingScopes('WorkDrive.files.ALL,WorkDrive.files.sharing.CREATE,WorkDrive.files.sharing.READ,WorkDrive.files.sharing.DELETE'), true);
});
