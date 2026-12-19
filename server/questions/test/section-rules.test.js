'use strict';
// Pure rules for sections (docs/specs/sections.md SC1 to SC24). The fixtures in section-fixtures.json are shared with the Mac's tests.
const test = require('node:test');
const assert = require('node:assert/strict');
const SR = require('../appsail/section-rules');
const L = require('../appsail/ledger-rules');
const FIX = require('./section-fixtures.json');

const view = (s) => ({ id: s.id, name: s.name, takeNo: s.takeNo, startMs: s.startMs, endMs: s.endMs, source: s.source });
for (const c of FIX.resolve) {
  test('resolve (SC3): ' + c.name, () => {
    assert.deepEqual(SR.resolveSections(c.events, c.recEvents, c.length).map(view), c.expect);
  });
}
for (const c of FIX.autoAction) {
  test('autoAction (SC5): ' + c.name, () => assert.deepEqual(SR.autoAction(c.in), c.expect));
}

const rec = (kind, at, take_no, seq) => ({ eid: 'r' + seq, kind, ver: 1, seq: String(seq), at, take_ms: null, end_ms: null, take_no, data: {}, deleted: false });
const RECS = [rec('rec.start', 1000, 1, 1), rec('rec.stop', 21000, null, 2), rec('rec.start', 60000, null, 3), rec('rec.stop', 90000, null, 4)];

test('takeStamp: while a take runs, else null (held, SC8); a start with no take_no is numbered by order', () => {
  assert.deepEqual(SR.takeStamp(RECS, 6000), { take_ms: 5000, take_no: 1 });
  assert.equal(SR.takeStamp(RECS, 30000), null, 'between takes');
  assert.deepEqual(SR.takeStamp(RECS, 70000), { take_ms: 10000, take_no: 2 }, 'the second start has no take_no: it is take 2');
  assert.equal(SR.takeStamp([], 5000), null);
});
test('takeOf (SC9): an explicit take, the take running then, the latest take before it, or none', () => {
  assert.equal(SR.takeOf({ takeNo: 4, at: 1 }, RECS), 4);
  assert.equal(SR.takeOf({ at: 6000, take: 5000 }, RECS), 1);
  assert.equal(SR.takeOf({ at: 70000, take: 10000 }, RECS), 2);
  assert.equal(SR.takeOf({ at: 30000, take: 99999 }, RECS), 1, 'made between takes but with a take time: the latest take before it');
  assert.equal(SR.takeOf({ at: 30000 }, RECS), null, 'made between takes, no take time');
  assert.equal(SR.takeOf({ at: 500 }, RECS), null, 'before any take');
  assert.equal(SR.takeOf({ at: 5, take: 3000 }, []), 1, 'no rec events: the only take');
});
test('sectionOf (SC9): [start, end) in its own take; an open end holds everything after', () => {
  const secs = [{ id: 'a', takeNo: 1, startMs: 0, endMs: 1000 }, { id: 'b', takeNo: 1, startMs: 1000, endMs: null }, { id: 'c', takeNo: 2, startMs: 0, endMs: 500 }];
  assert.equal(SR.sectionOf(secs, 1, 0).id, 'a');
  assert.equal(SR.sectionOf(secs, 1, 999).id, 'a');
  assert.equal(SR.sectionOf(secs, 1, 1000).id, 'b');
  assert.equal(SR.sectionOf(secs, 1, 9e9).id, 'b');
  assert.equal(SR.sectionOf(secs, 2, 600), null);
  assert.equal(SR.sectionOf(secs, null, 5), null);
  assert.equal(SR.sectionOf(secs, 1, null), null);
});

test('ledger-rules: section kinds are page and producer kinds; the record shape; data validation (name 60, slot 1 to 4, source)', () => {
  for (const k of L.SECTION_KINDS) { assert.ok(L.PAGE_KINDS.includes(k)); assert.ok(L.PRODUCER_KINDS.includes(k)); }
  const ev = SR.newEvent({ eid: 's0000000a', kind: 'section.start', cid: 'c1', by: { id: 'host', name: 'Ada', role: 'host' }, at: 5, take_ms: 100, take_no: 1, data: { name: 'Opening', source: 'auto', slot: 2 } });
  ev.seq = '9';
  assert.deepEqual(L.recordFromEvent(ev), { kind: 'section', seq: '9', id: 's0000000a', ver: 1, cid: 'c1', by: { id: 'host', name: 'Ada', role: 'host' }, at: 5, takeNo: 1, startMs: 100, endMs: null, name: 'Opening', source: 'auto', slot: 2, assignee: null, held: false, deleted: false, via: 'section.start' });
  assert.equal(L.cleanSectionData({ name: 'x'.repeat(80) }).data.name.length, 60);
  for (const bad of [{ name: '  ' }, { slot: 0 }, { slot: 5 }, { slot: 1.5 }, { source: 'robot' }, { assignee: { email: 'nope' } }, []]) assert.equal(L.cleanSectionData(bad).ok, false, JSON.stringify(bad));
  assert.deepEqual(L.cleanSectionData({ assignee: { email: ' ASHA@X.org ' } }).data.assignee, { email: 'asha@x.org', name: 'asha' });
  assert.equal(L.cleanSectionData({ assignee: null }).data.assignee, null);
  const v = (o) => L.validateProducerEvent({ cid: 'c', ...o });
  assert.equal(v({ kind: 'section.start', data: { name: 'A' } }).ok, true);
  assert.equal(v({ kind: 'section.edit' }).ok, false, 'an edit names its section');
  assert.equal(v({ kind: 'section.edit', eid: 'bad' }).ok, false);
  assert.equal(v({ kind: 'section.edit', eid: 's0000000a', end_ms: null }).end_ms, null);
  assert.equal(v({ kind: 'section.edit', eid: 's0000000a' }).end_ms, undefined, 'left out keeps the value');
  assert.equal(v({ kind: 'section.edit', eid: 's0000000a', end_ms: -1 }).ok, false);
  assert.equal(v({ kind: 'section.start', data: { slot: 9 } }).ok, false);
});

test('validateSectionBody: each action asks for what it needs', () => {
  const ok = (b) => SR.validateSectionBody({ cid: 'c1', ...b });
  assert.equal(SR.validateSectionBody({ action: 'add' }).ok, false, 'no cid');
  assert.equal(ok({ action: 'add', takeNo: 1, startMs: 5000, name: 'X' }).ok, true);
  assert.equal(ok({ action: 'add', startMs: 5000 }).ok, false);
  assert.equal(ok({ action: 'add', takeNo: 1, startMs: -5 }).ok, false);
  assert.equal(ok({ action: 'rename', id: 's0000000a', name: ' ' }).ok, false);
  assert.equal(ok({ action: 'rename', id: 'nope', name: 'x' }).ok, false);
  assert.equal(ok({ action: 'move', id: 's0000000a' }).ok, false, 'move what');
  assert.equal(ok({ action: 'move', id: 's0000000a', endMs: null }).p.endMs, null);
  assert.equal(ok({ action: 'move', id: 's0000000a', startMs: 3 }).p.endMs, undefined);
  assert.equal(ok({ action: 'assign', id: 's0000000a', email: '' }).p.assignee, null);
  assert.equal(ok({ action: 'assign', id: 's0000000a', email: 'bad' }).ok, false);
  assert.equal(ok({ action: 'assign', id: 's0000000a', email: 'a@x.org', name: 'Asha' }).p.assignee.name, 'Asha');
  assert.equal(ok({ action: 'fly', id: 's0000000a' }).ok, false);
});

test('applyAction: add, rename, move (clearing an end), assign, remove; refusals', () => {
  const evs = [rec('rec.start', 1000, 1, 1), rec('rec.stop', 101000, null, 2),
    { ...SR.newEvent({ eid: 's0000000a', kind: 'section.start', cid: 'x', by: { id: 'mac' }, at: 1500, take_ms: 0, take_no: 1, data: { name: 'Opening', source: 'auto' } }), seq: '3' }];
  const sections = SR.resolveSections(evs, evs, null);
  const prev = evs[2];
  const run = (p) => SR.applyAction({ p: { cid: 'k', ...p }, prev: p.action === 'add' ? null : prev, sections, recEvents: evs, recordingLength: null, by: { id: 'u1', name: 'Ada', role: 'owner' }, now: 9, eid: 's0000000b' });
  const add = run({ action: 'add', takeNo: 1, startMs: 40000 });
  assert.equal(add.event.data.name, 'Section 2'); assert.equal(add.event.data.source, 'manual'); assert.equal(add.event.take_ms, 40000);
  assert.equal(run({ action: 'add', takeNo: 1, startMs: 100000 }).status, 400, 'at the end of the take');
  assert.equal(run({ action: 'add', takeNo: 3, startMs: 5 }).status, 400, 'no such take');
  const mv = run({ action: 'move', id: 's0000000a', startMs: 5000, endMs: 20000 });
  assert.equal(mv.event.take_ms, 5000); assert.equal(mv.event.end_ms, 20000); assert.equal(mv.event.data.source, 'manual'); assert.equal(mv.event.data.name, 'Opening');
  assert.equal(run({ action: 'move', id: 's0000000a', endMs: 0 }).status, 400, 'an end before the start');
  assert.equal(run({ action: 'move', id: 's0000000a', startMs: 200000 }).status, 400, 'a start past the take');
  assert.equal(run({ action: 'rename', id: 's0000000a', name: 'Intro' }).event.data.name, 'Intro');
  assert.equal(run({ action: 'rename', id: 's0000000a', name: 'Intro' }).event.take_ms, 0, 'the full state rides on every version');
  const as = run({ action: 'assign', id: 's0000000a', assignee: { email: 'a@x.org', name: 'Asha' } });
  assert.equal(as.event.kind, 'section.assign'); assert.equal(as.event.data.assignee.email, 'a@x.org');
  assert.equal(run({ action: 'remove', id: 's0000000a' }).event.deleted, true);
  assert.equal(run({ action: 'rename', id: 's0000000z', name: 'x' }).status, 404);
});

test('scope rows: empty means whole; anything else shows less, never more (SC12, SC23)', () => {
  assert.deepEqual(SR.scopeOfRow({}), { mode: 'whole' });
  assert.deepEqual(SR.scopeOfRow({ scope: '' }), { mode: 'whole' });
  assert.deepEqual(SR.scopeOfRow({ scope: null }), { mode: 'whole' });
  assert.deepEqual(SR.scopeOfRow({ scope: 'sections', section_ids: 's0000000a,s0000000b', video_mode: 'whole' }), { mode: 'sections', video: 'whole', sections: ['s0000000a', 's0000000b'] });
  assert.deepEqual(SR.scopeOfRow({ scope: 'sections', section_ids: 's0000000a', video_mode: '' }).video, 'part', 'an unknown video mode is the narrow one');
  assert.deepEqual(SR.scopeOfRow({ scope: 'sections', section_ids: '' }), { mode: 'sections', video: 'part', sections: [] }, 'no sections left: sees nothing');
  assert.deepEqual(SR.scopeOfRow({ scope: 'weird', section_ids: 's0000000a, junk' }).sections, ['s0000000a']);
  assert.equal(SR.isScoped(SR.scopeOfRow({ scope: 'weird' })), true);
  assert.deepEqual(SR.columnsOfScope({ mode: 'sections', video: 'part', sections: ['s0000000a'] }), { scope: 'sections', section_ids: 's0000000a', video_mode: 'part' });
  assert.deepEqual(SR.columnsOfScope({ mode: 'whole' }), { scope: '', section_ids: '', video_mode: '' });
});
test('parseScope: whole, sections with a default video, and the refusals', () => {
  const known = ['s0000000a', 's0000000b'];
  assert.equal(SR.parseScope(undefined).scope, undefined);
  assert.deepEqual(SR.parseScope(null).scope, { mode: 'whole' });
  assert.deepEqual(SR.parseScope({ mode: 'whole' }).scope, { mode: 'whole' });
  assert.deepEqual(SR.parseScope({ sections: ['s0000000a'] }, known).scope, { mode: 'sections', video: 'part', sections: ['s0000000a'] });
  assert.equal(SR.parseScope({ mode: 'sections', sections: [] }).error, 'Pick at least one section.');
  assert.equal(SR.parseScope({ sections: ['s0000000c'] }, known).error, 'That section is not in this session.');
  assert.equal(SR.parseScope({ sections: ['s0000000a'], video: 'all' }, known).ok, false);
  assert.equal(SR.parseScope({ sections: Array.from({ length: 25 }, (_, i) => 's' + String(i).padStart(8, '0')) }).ok, false);
  assert.equal(SR.parseScope('sections').ok, false);
});

test('scopeDetail (SC15): items outside the scope go; names, messages, pauses, renders and the YouTube id go; own sections stay', () => {
  const evs = [rec('rec.start', 1000, 1, 1), rec('rec.stop', 101000, null, 2)];
  const sections = [
    { id: 's0000000a', name: 'Asha', takeNo: 1, startMs: 0, endMs: 30000, source: 'auto', assignee: { email: 'asha@x.org' } },
    { id: 's0000000b', name: 'Ben', takeNo: 1, startMs: 30000, endMs: 100000, source: 'auto', assignee: null },
  ];
  const body = {
    session: { id: '5', youtubeId: 'abcdefghijk', cloud: { thumb: '/t', state: 'ready' } },
    notes: [{ id: 'n1', at: 11000, take: 10 }, { id: 'n2', at: 41000, take: 40 }, { id: 'n3', at: 500, take: null }],
    questions: [{ id: '1', at: 12000 }, { id: '2', at: 50000 }, { id: '3', at: 300000 }],
    messages: [{ id: 'm1' }], reactions: { total: 9, byEmoji: { x: 9 }, buckets: [] }, people: [{ email: 'q' }],
    recording: { v: 1, startedAt: 1000, length: 100, pauses: [[1, 2]], clips: [{ id: 'c1', start: 5, end: 9 }, { id: 'c2', start: 60, end: 70 }], questions: [{ id: '1', asked: 10, shows: [], answered: null }, { id: '2', asked: 50, shows: [], answered: null }] },
    renders: [{}], play: 'export',
  };
  const ctx = { recEvents: evs, buckets: [{ t: 11000, take: 10, counts: { a: 2 } }, { t: 51000, take: 50, counts: { a: 5 } }, { t: 3, take: null, counts: { a: 1 } }], questionEvents: [{ kind: 'question', at: 12000, take_ms: 11000, take_no: 1, data: { qid: '1' } }, { kind: 'question', at: 50000, take_ms: 49000, take_no: 1, data: { qid: '2' } }] };
  const part = SR.scopeDetail(body, { mode: 'sections', video: 'part', sections: ['s0000000a'] }, sections, ctx);
  assert.deepEqual(part.notes.map((n) => n.id), ['n1']);
  assert.deepEqual(part.questions.map((q) => q.id), ['1']);
  assert.deepEqual(part.reactions, { total: 2, byEmoji: { a: 2 }, buckets: [{ t: 11000, take: 10, n: 2 }] });
  assert.deepEqual(part.messages, []);
  assert.deepEqual(part.recording.clips.map((c) => c.id), ['c1']);
  assert.deepEqual(part.recording.questions.map((q) => q.id), ['1']);
  assert.equal(part.recording.pauses, undefined);
  assert.equal(part.recording.length, 30);
  assert.deepEqual(part.sections, [{ id: 's0000000a', name: 'Asha', takeNo: 1, startMs: 0, endMs: 30000, source: 'auto' }], 'own section, no assignee');
  assert.deepEqual(part.scope, { mode: 'sections', video: 'part', sections: ['s0000000a'] });
  assert.equal(part.session.youtubeId, ''); assert.equal(part.session.cloud.thumb, undefined); assert.equal(part.session.scoped, true);
  assert.equal(part.renders, undefined); assert.equal(part.play, undefined); assert.equal(part.people, undefined);
  assert.equal(JSON.stringify(part).includes('Ben'), false, 'the other section is not named anywhere');
  assert.equal(JSON.stringify(part).includes('asha@x.org'), false);
  const whole = SR.scopeDetail(body, { mode: 'sections', video: 'whole', sections: ['s0000000b'] }, sections, ctx);
  assert.deepEqual(whole.notes.map((n) => n.id), ['n2']);
  assert.equal(whole.session.youtubeId, 'abcdefghijk', 'whole video mode keeps the video');
  assert.equal(whole.recording.length, 100);
  assert.deepEqual(SR.scopeDetail(body, { mode: 'sections', video: 'part', sections: [] }, sections, ctx).notes, [], 'no sections: nothing');
  assert.equal(SR.scopeDetail(body, { mode: 'whole' }, sections, ctx), body);
});

test('clips: fresh means cut for the section as it is now; stale ones never count; stale uploads read as failed', () => {
  const s = { id: 's0000000a', takeNo: 1, startMs: 1000, endMs: 5000 };
  const row = (o) => ({ id: '1', session: '5', section: 's0000000a', take_no: 1, start_ms: 1000, end_ms: 5000, state: 'ready', size: 10, made: 1, updated: 1, ...o });
  assert.equal(SR.clipFresh(row(), s), true);
  for (const o of [{ start_ms: 999 }, { end_ms: 5001 }, { take_no: 2 }, { section: 's0000000b' }]) assert.equal(SR.clipFresh(row(o), s), false, JSON.stringify(o));
  assert.equal(SR.clipFresh(row(), { ...s, endMs: null }), false);
  assert.equal(SR.freshReady([row({ state: 'uploading' }), row({ id: '2', start_ms: 5 })], s, 10), null);
  assert.equal(SR.freshReady([row({ id: '3', made: 5 }), row({ id: '4', made: 9 })], s, 10).id, '4');
  assert.deepEqual(SR.clipState([row()], s, 10), { state: 'ready', percent: 100 });
  assert.deepEqual(SR.clipState([row({ end_ms: 9 })], s, 10), { state: 'none', percent: 0, stale: true });
  assert.equal(SR.clipDerive(row({ state: 'uploading', updated: 1 }), 1 + SR.CLIP_STALE_MS + 1), 'failed');
  assert.equal(SR.clipApply(row({ state: 'ready' }), 'progress', 5, {}).ok, false);
  assert.equal(SR.clipApply(row({ state: 'uploading' }), 'commit', 5, { fileId: 'f', clipStartMs: 900 }).patch.clip_start_ms, 900);
});
test('parseClipCreate: the name must be the section id, a number and a video type', () => {
  const b = { section: 's0000000a', startMs: 1, endMs: 5, name: 's0000000a-1.mp4', size: 10 };
  assert.equal(SR.parseClipCreate(b).name, 's0000000a-1.mp4');
  for (const bad of [{ name: 's0000000b-1.mp4' }, { name: 's0000000a-1.txt' }, { name: '../s0000000a-1.mp4' }, { endMs: 1 }, { size: 0 }, { section: 'x' }]) assert.ok(SR.parseClipCreate({ ...b, ...bad }).error, JSON.stringify(bad));
});
