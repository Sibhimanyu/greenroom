'use strict';
// Section clips (docs/specs/sections.md SC17 to SC19): the routes the Mac uses to cut and send the part-only video, and what they refuse.
const test = require('node:test');
const assert = require('node:assert/strict');
const { ADA, VIC, WIL, ED, EVA, A, B, world, ticketOf, drain, PART_A, WHOLE_B, bytes } = require('./helpers-sections');

const clips = (w, who = ADA, q) => w.call(who, 'GET', w.base + '/sections/clips', null, q);
const SIZE = bytes.length;
const create = (w, o = {}, who = ADA) => w.call(who, 'POST', w.base + '/sections/clips', { section: A, startMs: 0, endMs: 30000, name: 's0000000a-1.mp4', size: SIZE, lengthMs: 30000, ...o });

test('wanted: a section is wanted when a part share includes it and no fresh clip exists; whole-video shares want nothing', async () => {
  const w = await world({ files: false });
  assert.deepEqual((await clips(w, ADA, { wanted: '1' })).body, { clips: [], wanted: [] });
  await w.share(VIC, PART_A); await w.share(WIL, WHOLE_B);
  const r = await clips(w, ADA, { wanted: '1' });
  assert.deepEqual(r.body.wanted, [{ section: A, name: 'Asha', takeNo: 1, startMs: 0, endMs: 30000, fileName: 's0000000a-1.mp4' }]);
  assert.equal((await clips(w)).body.wanted, undefined, 'only when asked');
  for (const who of [VIC, EVA]) assert.equal((await clips(w, who)).status, who === VIC ? 403 : 404);
});
test('the whole cut: create, progress, commit, then the part plays and the section is no longer wanted', async () => {
  const w = await world();
  await w.share(VIC, PART_A);
  const c = await create(w);
  assert.equal(c.status, 200, JSON.stringify(c.body));
  assert.equal(c.body.state, 'uploading'); assert.equal(c.body.existing, false); assert.equal(c.body.folderId, 'SECF'); assert.equal(c.body.upDone, 0);
  assert.equal((await w.lib.select('LibPackage', {}))[0].sections_folder, 'SECF', 'the folder is remembered');
  assert.equal((await create(w)).body.existing, true, 'the same upload again is the same row');
  const id = c.body.id;
  assert.equal((await w.call(VIC, 'GET', w.base + '/preview', null, { source: 'section:' + A })).body.code, 'clip_pending');
  assert.equal((await clips(w, ADA, { wanted: '1' })).body.wanted.length, 0, 'an upload under way is not asked for again');
  const p = await w.call(ADA, 'POST', `${w.base}/sections/clips/${id}/progress`, { doneBytes: SIZE / 2, fileId: 'clipA1' });
  assert.deepEqual(p.body, { ok: true, state: 'uploading', id, percent: 50 });
  assert.equal((await w.call(ADA, 'POST', `${w.base}/sections/clips/${id}/commit`, { fileId: 'clipA1', clipStartMs: 0, size: 5 })).body.code, 'size_mismatch');
  assert.equal((await w.call(ADA, 'POST', `${w.base}/sections/clips/${id}/commit`, { fileId: 'nothere1', clipStartMs: 0 })).body.code, 'verify_failed');
  assert.equal((await w.call(ADA, 'POST', `${w.base}/sections/clips/${id}/commit`, { fileId: 'clipA1', clipStartMs: 1 })).status, 400, 'a clip cannot begin after the start');
  assert.equal((await w.call(ADA, 'POST', `${w.base}/sections/clips/${id}/commit`, { fileId: 'clipA1', clipStartMs: 0 })).status, 200);
  const done = await w.call(ADA, 'POST', `${w.base}/sections/clips/${id}/commit`, { fileId: 'clipA1', clipStartMs: 0 });
  assert.deepEqual(done.body, { ok: true, state: 'ready', id, source: 'section:' + A }, 'a repeat answers the same');
  const play = await w.call(VIC, 'GET', w.base + '/preview', null, { source: 'section:' + A });
  assert.equal(play.status, 200); assert.equal(play.body.clipStartMs, 0);
  assert.equal((await w.call(VIC, 'GET', w.base)).body.sections[0].clip.state, 'ready');
  assert.equal((await clips(w, ADA, { wanted: '1' })).body.wanted.length, 0);
  const list = (await clips(w)).body.clips;
  assert.equal(list.length, 1); assert.equal(list[0].fresh, true); assert.equal(list[0].state, 'ready'); assert.equal(list[0].section, A);
  // the owner moves the section: the clip goes stale, and it is wanted again under a new number
  await w.call(ADA, 'POST', w.base + '/sections', { action: 'move', id: A, endMs: 20000, cid: 'mv' });
  const again = await clips(w, ADA, { wanted: '1' });
  assert.equal(again.body.wanted[0].endMs, 20000); assert.equal(again.body.wanted[0].fileName, 's0000000a-2.mp4');
  assert.equal((await clips(w)).body.clips[0].fresh, false);
  assert.equal((await w.call(ADA, 'GET', w.base + '/sections')).body.sections[0].clip.stale, true);
});
test('a clip start before the keyframe lead limit is refused; a keyframe a little earlier is fine', async () => {
  const w = await world();
  await w.share(VIC, { scope: { sections: [B], video: 'part' } });
  const c = await create(w, { section: B, startMs: 30000, endMs: 100000, name: 's0000000b-1.mp4' });
  assert.equal(c.status, 200);
  const commit = (clipStartMs) => w.call(ADA, 'POST', `${w.base}/sections/clips/${c.body.id}/commit`, { fileId: 'clipB1', clipStartMs });
  assert.equal((await commit(1000)).status, 400, 'more than 20 s early');
  assert.equal((await commit(29000)).status, 200);
  const p = await w.call(VIC, 'GET', w.base + '/preview', null, { source: 'section:' + B });
  assert.equal(p.body.clipStartMs, 29000); assert.equal(p.body.startMs, 30000);
});
test('create refuses a section that moved, one with no end, a bad name, and people who may not send', async () => {
  const w = await world();
  assert.equal((await create(w, { endMs: 29000 })).body.code, 'stale_section');
  assert.equal((await create(w, { section: 's0000000f', name: 's0000000f-1.mp4' })).status, 404);
  assert.equal((await create(w, { name: 'other.mp4' })).status, 400);
  assert.equal((await create(w, { size: 0 })).status, 400);
  await w.share(VIC, PART_A); await w.share(ED, { role: 'edit' });
  assert.equal((await create(w, {}, VIC)).status, 403);
  assert.equal((await create(w, {}, ED)).status, 403, 'a Can edit person whose WorkDrive edit is not active yet');
  assert.equal((await w.call(ADA, 'POST', w.base + '/sections/clips/999/commit', { fileId: 'clipA1', clipStartMs: 0 })).status, 404);
  const open = await world();
  open.store.events = open.store.events.filter((e) => e.kind !== 'rec.stop');
  await open.lib.update('LibSession', open.id, { timeline: '' });
  assert.equal((await create(open, { section: B, startMs: 30000, endMs: 100000, name: 's0000000b-1.mp4' })).body.code, 'open_section' );
});
test('cancel by the owner, and an upload nobody spoke for in 30 minutes reads as failed', async () => {
  const w = await world();
  const id = (await create(w)).body.id;
  const stalled = await world();
  const sid = (await create(stalled)).body.id;
  stalled.now.v += SIZE && 31 * 60 * 1000;
  const late = await stalled.call(ADA, 'POST', `${stalled.base}/sections/clips/${sid}/commit`, { fileId: 'clipA1', clipStartMs: 0 });
  assert.equal(late.status, 409); assert.equal(late.body.code, 'stale');
  assert.equal((await w.call(ADA, 'POST', `${w.base}/sections/clips/${id}/cancel`, {})).body.state, 'canceled');
  assert.equal((await clips(w)).body.clips.length, 0, 'a canceled clip is not listed');
  assert.equal((await create(w)).body.existing, false, 'a new one can start');
});
test('SC23: with no LibSectionClip table the routes answer not_ready and keep nothing in memory', async () => {
  const w = await world({ missing: ['LibSectionClip'] });
  const r = await create(w);
  assert.equal(r.status, 503); assert.equal(r.body.code, 'not_ready');
  assert.deepEqual((await clips(w)).body.clips, []);
  await w.share(VIC, PART_A);
  assert.equal((await w.call(VIC, 'GET', w.base + '/preview', null, { source: 'section:' + A })).body.code, 'clip_pending');
});
