'use strict';
// The co-host page's pure parts (server/short-link/site/cohost/rules.js), run under node.
const test = require('node:test');
const assert = require('node:assert');
const R = require('../../short-link/site/cohost/rules.js');
const A = require('../appsail/cohost-rules.js');

test('layout breakpoints: phone under 640, tablet 640 to 1099, desktop from 1100', () => {
  assert.strictEqual(R.layoutFor(260), 'phone');
  assert.strictEqual(R.layoutFor(390), 'phone');
  assert.strictEqual(R.layoutFor(639), 'phone');
  assert.strictEqual(R.layoutFor(640), 'tablet');
  assert.strictEqual(R.layoutFor(673), 'tablet');   // an unfolded foldable, nearly square
  assert.strictEqual(R.layoutFor(841), 'tablet');
  assert.strictEqual(R.layoutFor(1099), 'tablet');
  assert.strictEqual(R.layoutFor(1100), 'desktop');
  assert.strictEqual(R.layoutFor(1440), 'desktop');
  assert.strictEqual(R.layoutFor(1180, true), 'tablet');   // iPad landscape: a finger, not a mouse
  assert.strictEqual(R.layoutFor(1180, false), 'desktop');
  assert.strictEqual(R.layoutFor(1600, true), 'desktop');
});

test('demo mode only on localhost and 127.0.0.1 at #demo', () => {
  assert.ok(R.demoMode('localhost', '#demo')); assert.ok(R.demoMode('127.0.0.1', '#demo'));
  assert.ok(!R.demoMode('greenroom.onslate.in', '#demo')); assert.ok(!R.demoMode('localhost', '')); assert.ok(!R.demoMode('localhost', '#demo2'));
  assert.ok(!R.demoMode('evil.localhost.example.com', '#demo'));
});

test('the presenter link carries the team code, grouped or not', () => {
  assert.strictEqual(R.presenterLink('205236'), 'https://greenroom.catalystappsail.in/present/#205236');
  assert.strictEqual(R.presenterLink('205 236'), 'https://greenroom.catalystappsail.in/present/#205236');
  assert.strictEqual(R.presenterLink('205236', 'https://greenroom.catalystappsail.in'), 'https://greenroom.catalystappsail.in/present/#205236');
  assert.strictEqual(R.presenterLink('205236', 'https://greenroom-50047860247.development.catalystappsail.in'), 'https://greenroom-50047860247.development.catalystappsail.in/present/#205236');
  assert.strictEqual(R.presenterLink('2052', 'https://greenroom.catalystappsail.in'), '');
  assert.strictEqual(R.presenterLink('2052'), ''); assert.strictEqual(R.presenterLink(null), '');
  assert.ok(R.presenterLink('205236').length <= 106, 'fits the QR encoder');
});

test('tiles: projector, join card, clear (only with a question up), note, Clip, Add a presenter; never slide steps', () => {
  const base = { recording: false, clip: { available: true, reason: null }, projector: { title: 'Audience screen', lit: false, enabled: true }, showJoinCard: false, presenter: {} };
  let t = R.tiles(base);
  assert.deepStrictEqual(t.tiles.map((x) => x.id), ['projector', 'joincard', 'note', 'clip', 'addslide', 'presenter']);
  assert.strictEqual(t.step, null);
  assert.strictEqual(t.tiles[0].on, false); assert.strictEqual(t.tiles[1].args.on, true);
  assert.strictEqual(t.tiles.find((x) => x.id === 'marker'), undefined, 'Add marker is gone');
  const clipTile = t.tiles.find((x) => x.id === 'clip');
  assert.deepStrictEqual([clipTile.title, clipTile.sub, clipTile.enabled, clipTile.local, clipTile.act], ['Clip', 'Save the last few minutes', true, 'clipSheet', undefined]);
  t = R.tiles(Object.assign({}, base, { recording: true, projector: { title: 'Audience screen', lit: true, enabled: true }, shownQuestion: { text: 'Why?' }, showJoinCard: true,
    presenter: { slide: { current: 4, count: 12 }, prevTarget: 3, nextTarget: 5 } }));
  assert.deepStrictEqual(t.tiles.map((x) => x.id), ['projector', 'joincard', 'clear', 'note', 'clip', 'addslide', 'presenter']);
  assert.ok(t.tiles[0].on && t.tiles[1].on && t.tiles.find((x) => x.id === 'clip').enabled);
  assert.strictEqual(t.step, null, 'no slide steppers: presenting is screen share only');
  assert.strictEqual(t.tiles.find((x) => x.id === 'note').local, 'noteSheet');
  assert.strictEqual(R.tiles({ recording: false, presenter: {} }).tiles.find((x) => x.id === 'projector'), undefined);
});

test('the strip words: recording and presenter', () => {
  assert.deepStrictEqual(R.recordWords({ recording: false }), { on: false, paused: false, text: 'Not recording' });
  assert.deepStrictEqual(R.recordWords({ recording: true, paused: true }), { on: true, paused: true, text: 'Paused' });
  assert.strictEqual(R.recordWords({ recording: false, countingDown: true }).text, 'Starting\u2026');
  const on = { connected: true, phase: "streaming", text: 'Priya\u2019s MacBook \u00B7 Presenting on the audience screen' };
  assert.strictEqual(R.presenterWords({ presenter: on }), 'Priya\u2019s MacBook \u00B7 on the audience screen');
  assert.ok(!/slide|\d\/\d/i.test(R.presenterWords({ presenter: Object.assign({ slide: { current: 4, count: 12 } }, on) })));
  assert.strictEqual(R.presenterWords({ presenter: {} }), 'Waiting for a presenter');
  assert.strictEqual(R.presenterWords({ presenter: { phase: 'waiting', connected: false } }), 'Waiting for a presenter');
  assert.strictEqual(R.presenterWords({ presenter: { knock: { id: 'k', label: 'Safari on MacBook' }, connected: false } }), 'Safari on MacBook wants to present');
});

test('presenterShort: the name and a dot state, never slide counts', () => {
  assert.deepStrictEqual(R.presenterShort({ presenter: { connected: true, phase: 'streaming', text: 'Priya\u2019s MacBook \u00B7 Presenting on the audience screen' } }), { text: 'Priya\u2019s MacBook', state: 'live' });
  assert.deepStrictEqual(R.presenterShort({ presenter: {} }), { text: 'No presenter', state: 'none' });
  assert.strictEqual(R.presenterShort({ presenter: { knock: { label: 'Safari' }, connected: false } }).state, 'knock');
});

test('desktop keys: J K and arrows move, Enter or S shows, E edit, R reply, A answered, ? help; modifiers are left to the browser', () => {
  assert.strictEqual(R.keyAction('j'), 'next'); assert.strictEqual(R.keyAction('ArrowUp'), 'prev'); assert.strictEqual(R.keyAction('K'), 'prev');
  assert.strictEqual(R.keyAction('Enter'), 'toggleShow'); assert.strictEqual(R.keyAction('s'), 'toggleShow');
  assert.strictEqual(R.keyAction('e'), 'edit'); assert.strictEqual(R.keyAction('r'), 'reply'); assert.strictEqual(R.keyAction('a'), 'answered');
  assert.strictEqual(R.keyAction('Escape'), 'cancel'); assert.strictEqual(R.keyAction('?'), 'help'); assert.strictEqual(R.keyAction('/'), 'add');
  assert.strictEqual(R.keyAction('r', { meta: true }), null); assert.strictEqual(R.keyAction('s', { ctrl: true }), null); assert.strictEqual(R.keyAction('x'), null);
  assert.ok(R.KEY_HELP.length >= 7);
});

test('moveSel stays inside the list; nothing selected: down is first, up is last', () => {
  const ids = ['a', 'b', 'c'];
  assert.strictEqual(R.moveSel(ids, 'a', 1), 'b'); assert.strictEqual(R.moveSel(ids, 'c', 1), 'c'); assert.strictEqual(R.moveSel(ids, 'a', -1), 'a');
  assert.strictEqual(R.moveSel(ids, null, 1), 'a'); assert.strictEqual(R.moveSel(ids, 'gone', -1), 'c'); assert.strictEqual(R.moveSel([], 'a', 1), null);
});

test('hold to confirm: a full hold completes, an early release cancels and says Keep holding, then goes idle', () => {
  let st = R.holdStart(R.holdIdle(), 1000, 800);
  assert.strictEqual(st.phase, 'holding'); assert.strictEqual(R.holdProgress(st, 1400), 0.5); assert.strictEqual(R.holdLabel(st, 1000, 'switch'), 'Keep holding\u2026');
  assert.strictEqual(R.holdTick(st, 1799).phase, 'holding'); assert.strictEqual(R.holdTick(st, 1800).phase, 'done');
  assert.strictEqual(R.holdProgress(R.holdTick(st, 2000), 2000), 1); assert.strictEqual(R.holdLabel(R.holdTick(st, 1800), 1800, 'switch', 'Switched'), 'Switched');
  const early = R.holdCancel(st, 1300);
  assert.strictEqual(early.phase, 'early'); assert.strictEqual(R.holdLabel(early, 1300, 'switch'), 'Keep holding'); assert.strictEqual(R.holdProgress(early, 1300), 0);
  assert.strictEqual(R.holdTick(early, 2000).phase, 'early'); assert.strictEqual(R.holdTick(early, 2500).phase, 'idle');
  assert.strictEqual(R.holdStart(early, 1400, 800).phase, 'holding', 'a new hold may begin while "Keep holding" shows');
  assert.strictEqual(R.holdCancel(R.holdIdle(), 5).phase, 'idle');
  assert.strictEqual(R.holdStart(R.holdTick(st, 1800), 1900, 800).phase, 'done', 'a finished hold is not restarted');
  assert.strictEqual(R.holdLabel(R.holdIdle(), 0, 'stop'), 'Hold to stop');
  assert.match(R.holdLabel(st, 1500, 'stop', '', true), /Keep holding\u2026 0\.3 s/);
  assert.strictEqual(R.HOLD_MS.danger, 1000); assert.strictEqual(R.HOLD_MS.switch, 800);
});

test('hold to confirm by keyboard: Space held, repeat ignored, keyup early cancels', () => {
  let st = R.holdKeyDown(R.holdIdle(), 0, 1000, false);
  assert.strictEqual(st.phase, 'holding'); assert.strictEqual(st.via, 'key');
  assert.strictEqual(R.holdKeyDown(st, 100, 1000, true), st, 'auto-repeat changes nothing');
  assert.strictEqual(R.holdKeyUp(st, 400).phase, 'early');
  assert.strictEqual(R.holdTick(R.holdKeyDown(R.holdIdle(), 0, 1000, false), 1000).phase, 'done');
});

test('the second way: press once to arm for 3 s, press again to confirm; a late second press only re-arms', () => {
  let st = R.pressOnce(R.holdIdle(), 0);
  assert.strictEqual(st.phase, 'armed'); assert.strictEqual(R.holdLabel(st, 10, 'switch'), 'Press again to switch');
  assert.strictEqual(R.pressOnce(st, 2999).phase, 'done');
  assert.strictEqual(R.holdTick(st, 3000).phase, 'idle');
  assert.strictEqual(R.pressOnce(st, 3500).phase, 'armed');
  assert.strictEqual(R.holdAnnounce(R.holdIdle(), st), 'armed'); assert.strictEqual(R.holdAnnounce(st, st), null);
  assert.strictEqual(R.holdAnnounce(R.holdIdle(), R.holdStart(R.holdIdle(), 0, 800)), 'start');
});

test('dropped files: each is judged on its own, order is kept, a bad one is marked and not sent', () => {
  const plan = R.dropPlan([{ name: 'a.png', size: 1000, type: 'image/png' }, { name: 'notes.docx', size: 10, type: 'application/msword' }, { name: 'big.pdf', size: 26 * 1024 * 1024, type: 'application/pdf' }, { name: 'p.heic', size: 5, type: '' }, { name: 'empty.jpg', size: 0, type: 'image/jpeg' }]);
  assert.deepStrictEqual(plan.map((p) => p.name), ['a.png', 'notes.docx', 'big.pdf', 'p.heic', 'empty.jpg']);
  assert.deepStrictEqual(plan.map((p) => !!p.problem), [false, true, true, false, true]);
  assert.match(plan[1].problem, /image or a PDF/); assert.match(plan[2].problem, /25 MB/); assert.strictEqual(plan[2].kind, 'pdf'); assert.strictEqual(plan[0].kind, 'image');
  assert.strictEqual(R.queueNext([{ status: 'rejected' }, { status: 'done' }, { status: 'ready' }, { status: 'ready' }]), 2);
  assert.strictEqual(R.queueNext([{ status: 'done' }]), -1);
  assert.strictEqual(R.fileSize(900), '900 B'); assert.strictEqual(R.fileSize(2048), '2 KB'); assert.strictEqual(R.fileSize(1572864), '1.5 MB');
  assert.strictEqual(R.addedText(1), 'Added 1 slide to Screen'); assert.strictEqual(R.addedText(2), 'Added 2 slides to Screen');
  assert.deepStrictEqual(R.recvSummary([{ status: 'done' }, { status: 'failed' }, { status: 'adding' }, { status: 'ready' }, { status: 'rejected' }]), { added: 1, failed: 1, busy: 1, waiting: 1, finished: false });
  assert.strictEqual(R.recvSummary([{ status: 'done' }, { status: 'cancelled' }]).finished, true);
});

test('dragging over the page: the overlay says what happens from the types alone', () => {
  assert.deepStrictEqual(R.dragVerdict(['image/png']), { count: 1, ok: true, text: 'Drop to add to Screen', sub: 'image' });
  assert.strictEqual(R.dragVerdict(['application/pdf']).sub, 'PDF');
  assert.strictEqual(R.dragVerdict(['image/png', 'application/pdf']).sub, '2 files');
  assert.strictEqual(R.dragVerdict(['text/plain']).ok, false); assert.strictEqual(R.dragVerdict(['']).ok, true, 'unknown type: let the drop decide');
});

test('editing a question: cleaned like a new one, 1 to 280 characters', () => {
  assert.strictEqual(R.editedText('  Whats   the\n difference?  '), 'Whats the difference?');
  assert.strictEqual(R.editedText('   '), null); assert.strictEqual(R.editedText(''), null);
  assert.strictEqual(R.editedText('x'.repeat(280)).length, 280); assert.strictEqual(R.editedText('x'.repeat(281)), null);
});

test('device kind is auto-detected', () => {
  assert.strictEqual(R.deviceKind('Mozilla/5.0 (iPhone; CPU iPhone OS 17_0)', 390, 5), 'phone');
  assert.strictEqual(R.deviceKind('Mozilla/5.0 (Linux; Android 14; Pixel 8) Mobile', 412, 5), 'phone');
  assert.strictEqual(R.deviceKind('Mozilla/5.0 (Macintosh; Intel Mac OS X)', 1440, 0), 'desktop');
  assert.strictEqual(R.deviceKind('Mozilla/5.0 (Macintosh)', 820, 5), 'phone');
  assert.strictEqual(R.deviceKind('Mozilla/5.0 (Macintosh)', 1180, 5), 'desktop');
});

test('the co-host code is six digits: typed with spaces or dashes, shown grouped, no letters', () => {
  assert.strictEqual(R.cleanCode(' 483 920 '), '483920');
  assert.strictEqual(R.cleanCode('483-920'), '483920');
  assert.strictEqual(R.cleanCode('K7P2QM'), '72');
  assert.strictEqual(R.cleanCode('4839201234'), '483920');
  assert.strictEqual(R.groupCode('483920'), '483 920');
  assert.strictEqual(R.groupCode('4839'), '483 9');
  assert.strictEqual(R.groupCode('48'), '48');
  assert.strictEqual(R.groupCode('000123'), '000 123');
  assert.ok(R.isCode('000123')); assert.ok(!R.isCode('12345')); assert.ok(!R.isCode('K7P2QM'));
  assert.ok(A, 'server rules load');
  assert.strictEqual(require('../appsail/rules').normalizeCode(R.groupCode('483920')), '483920');
  assert.strictEqual(R.inviteFromHash, undefined);
});

test('names are cleaned to 40 characters', () => {
  assert.strictEqual(R.cleanName('  Ravi \n  K  '), 'Ravi K');
  assert.strictEqual(R.cleanName('x'.repeat(60)).length, 40);
  assert.strictEqual(R.cleanName(null), '');
});

test('reconnect backoff doubles to a 15 s ceiling', () => {
  assert.deepStrictEqual([0, 1, 2, 3, 4, 5, 9].map((n) => R.backoff(n, 0.5)), [1000, 2000, 4000, 8000, 15000, 15000, 15000]);
  assert.ok(R.backoff(0, 0) < 1000 && R.backoff(0, 1) > 1000);
  assert.ok(R.backoff(20, 1) <= 15000 * 1.15);
});

test('bye reasons say why and never retry', () => {
  for (const r of ['rotated', 'removed', 'closed', 'other']) {
    const m = R.byeMessage(r);
    assert.ok(m.title && m.text); assert.strictEqual(m.retry, false);
  }
  assert.match(R.byeMessage('rotated').title, /new code/);
  assert.match(R.byeMessage('removed').title, /removed/);
  assert.strictEqual(R.failKind(404), 'ended');
  assert.strictEqual(R.failKind(403), 'gone');
  assert.strictEqual(R.failKind(500), 'retry');
});

test('record clock: offset to the Mac, frozen while paused', () => {
  const off = R.clockOffset(1_000_000, 400_000);       // the Mac is 600 s ahead
  assert.strictEqual(off, 600_000);
  const st = { takeStartedAt: 940_000, pausedAt: null, pausedTotalMs: 10_000 };
  assert.strictEqual(R.recordMs(st, off, 400_000 + 70_000), 1_070_000 - 940_000 - 10_000);
  const p = { takeStartedAt: 940_000, pausedAt: 1_000_000, pausedTotalMs: 5_000 };
  assert.strictEqual(R.recordMs(p, off, 9_999_999), 55_000);
  assert.strictEqual(R.recordMs({ takeStartedAt: null }, 0, 1), null);
  assert.strictEqual(R.recordMs({ takeStartedAt: 10_000, pausedTotalMs: 0 }, 0, 5_000), 0);
  assert.strictEqual(R.clockOffset(undefined, 5), 0);
});

test('clock text', () => {
  assert.strictEqual(R.formatClock(null), '0:00');
  assert.strictEqual(R.formatClock(61_000), '1:01');
  assert.strictEqual(R.formatClock(3_725_000), '1:02:05');
});

test('the Mac ask counts down on the Mac clock', () => {
  const ask = { startedAt: 1_000_000, timeoutSec: 8 };
  assert.strictEqual(R.askLeft(ask, 0, 1_003_000), 5);
  assert.strictEqual(R.askLeft(ask, 0, 1_009_000), 0);
  assert.strictEqual(R.askLeft({ startedAt: null, timeoutSec: 8 }, 0, 1), null);
});

test('"updated Ns ago"', () => {
  assert.strictEqual(R.agoText(0, 1000), 'No picture yet');
  assert.strictEqual(R.agoText(1000, 1500), 'Updated just now');
  assert.strictEqual(R.agoText(1000, 13_000), 'Updated 12s ago');
  assert.strictEqual(R.agoText(1000, 301_000), 'Updated 5 min ago');
});

test('actions: shape fits the server rules, and args cannot override id/rev/type', () => {
  const a = R.makeAction('toggleCamera', { cameraId: 'cam1', id: 'x', rev: 9, type: 'end' }, 7, 'c1:abc');
  assert.deepStrictEqual(a, { id: 'c1:abc', rev: 7, type: 'toggleCamera', cameraId: 'cam1' });
  assert.match(a.id, /^[A-Za-z0-9_.:-]{1,64}$/);
  assert.strictEqual(R.makeAction('record', null, undefined, 'i').rev, 0);
  assert.strictEqual(R.makeAction('record', {}, 1, 'a b/c!' + 'z'.repeat(80)).id.length, 64);
  // every type the page sends is one the server accepts
  for (const t of ['record', 'togglePause', 'stopRecording', 'keepRecording', 'usePresentation', 'stopPresenting', 'clearQuestion', 'startFresh', 'toggleProjector', 'removePresenter']) {
    assert.ok(A.validateAction(R.makeAction(t, {}, 1, 'i1')).ok, t);
  }
  const good = [['toggleCamera', { cameraId: 'c1' }], ['pickLayout', { preset: 'p' }], ['goToSlide', { to: 2 }], ['setJoinCard', { on: true }], ['setMacSound', { on: false }],
    ['pickMic', { micId: '' }], ['pickSlide', { slideId: 's' }], ['pickSlide', { slideId: 'presenter' }], ['removeSlide', { slideId: 's' }], ['allowKnock', { knockId: 'k' }], ['declineKnock', { knockId: 'k' }], ['note', { text: 'hello' }]];
  for (const [t, args] of good) assert.ok(A.validateAction(R.makeAction(t, args, 1, 'i1')).ok, t);
  assert.ok(!A.validateAction(R.makeAction('addSlide', { uploadId: 'u', name: 'n', size: 1, mime: 'image/png' }, 1, 'i1')).ok, 'addSlide is server-made only');
});

test('action keys name the control', () => {
  assert.strictEqual(R.actionKey('record'), 'record');
  assert.strictEqual(R.actionKey('question', { action: 'show', questionId: 'q1' }), 'question:show:q1');
  assert.notStrictEqual(R.actionKey('question', { action: 'show', questionId: 'q1' }), R.actionKey('question', { action: 'hide', questionId: 'q1' }));
  assert.strictEqual(R.actionKey('goToSlide', { to: 0 }), 'goToSlide:0');
  assert.strictEqual(R.actionKey('pickMic', { micId: '' }), 'pickMic');
});

test('notes: 1 to 2000 characters', () => {
  assert.ok(R.replyOk('') && R.replyOk('x'.repeat(500)) && !R.replyOk('x'.repeat(501)));
  assert.ok(!R.questionOk('  ')); assert.ok(R.questionOk('x'.repeat(280))); assert.ok(!R.questionOk('x'.repeat(281)));
  assert.ok(!R.noteOk('   ')); assert.ok(R.noteOk('hi')); assert.ok(R.noteOk('x'.repeat(2000))); assert.ok(!R.noteOk('x'.repeat(2001)));
});

test('failure text prefers the server words', () => {
  assert.strictEqual(R.failText(409, 'Three co-hosts are already in.'), 'Three co-hosts are already in.');
  assert.match(R.failText(429), /Slow down/);
  assert.match(R.failText(0), /connection/);
});

test('uploads: size, type, and 256 KB chunks that cover the file exactly', () => {
  assert.strictEqual(R.CHUNK_BYTES, A.CHUNK_BYTES);
  assert.strictEqual(R.MAX_UPLOAD_BYTES, A.MAX_UPLOAD_BYTES);
  assert.strictEqual(R.uploadProblem({ name: 'a.pdf', size: 10, type: 'application/pdf' }), null);
  assert.strictEqual(R.uploadProblem({ name: 'IMG_1.HEIC', size: 10, type: '' }), null);
  assert.match(R.uploadProblem({ name: 'a.zip', size: 10, type: 'application/zip' }), /image or a PDF/);
  assert.match(R.uploadProblem({ name: 'a.png', size: 26 * 1024 * 1024, type: 'image/png' }), /25 MB/);
  assert.match(R.uploadProblem({ name: 'a.png', size: 0, type: 'image/png' }), /empty/);
  const size = 2 * R.CHUNK_BYTES + 5, plan = R.chunkPlan(size);
  assert.strictEqual(plan.length, 3);
  assert.deepStrictEqual(plan.map((c) => c.n), [0, 1, 2]);
  assert.strictEqual(plan[0].end - plan[0].start, R.CHUNK_BYTES);
  assert.strictEqual(plan[2].end - plan[2].start, 5);
  assert.strictEqual(plan[2].end, size);
  assert.strictEqual(R.chunkPlan(R.CHUNK_BYTES).length, 1);
  assert.strictEqual(R.uploadPercent(50, 200), 25);
  assert.strictEqual(R.uploadPercent(5, 0), 0);
});

const snap = (o) => Object.assign({
  recording: false, paused: false, countingDown: false, saving: false, takeBusy: false, takeStartedAt: null, endAsk: null,
  presenter: { phase: 'waiting', slide: null, prevTarget: null, nextTarget: null, knock: null, inRecording: false },
  projector: { title: 'Audience screen', lit: false, enabled: true, help: '' }, pauseHelp: 'Pause recording',
}, o);

test('controls mirror the snapshot', () => {
  let c = R.controls(snap());
  assert.strictEqual(c.mode, 'idle'); assert.ok(c.recordEnabled); assert.ok(!c.pauseEnabled); assert.ok(!c.stopEnabled); assert.ok(c.projectorEnabled);
  c = R.controls(snap({ countingDown: true }));
  assert.strictEqual(c.mode, 'counting'); assert.ok(!c.recordEnabled);
  c = R.controls(snap({ recording: true, paused: true, takeStartedAt: 1 }));
  assert.strictEqual(c.mode, 'recording'); assert.strictEqual(c.pauseLabel, 'Resume'); assert.ok(c.pauseEnabled && c.stopEnabled && !c.recordEnabled);
  c = R.controls(snap({ recording: true, saving: true }));
  assert.ok(!c.stopEnabled);
  c = R.controls(snap({ projector: { enabled: false, title: 'P', help: 'Needs a second screen' } }));
  assert.ok(!c.projectorEnabled);
  assert.strictEqual(R.controls(null), null);
});

test('presenter controls: slide targets, knock, stop', () => {
  const p = { phase: 'slides', slide: { current: 3, count: 12 }, prevTarget: 1, nextTarget: null, knock: { id: 'k1', label: 'Asha' }, inRecording: false };
  const c = R.controls(snap({ presenter: p }));
  assert.ok(c.prevEnabled && !c.nextEnabled && c.stopPresentingEnabled);
  assert.strictEqual(c.slideText, 'Slide 3 of 12'); assert.strictEqual(c.knock.id, 'k1');
  const w = R.controls(snap());
  assert.ok(!w.prevEnabled && !w.stopPresentingEnabled);
  assert.ok(!w.removePresenterEnabled, 'no presenter: no Remove');
  assert.ok(R.controls(snap({ presenter: { phase: 'waiting', connected: true } })).removePresenterEnabled, 'connected in any phase');
});

test('the "Are you sure?" mirrors the Mac ask and confirms the right action', () => {
  let c = R.controls(snap({ recording: true, endAsk: { kind: 'stopRecording', title: 'Stop?', keep: 'Keep', confirm: 'Stop', startedAt: 5, timeoutSec: 8 } }));
  assert.strictEqual(c.askConfirmType, 'stopRecording');
  c = R.controls(snap({ endAsk: { kind: 'endSession', title: 'End?' } }));
  assert.strictEqual(c.askConfirmType, null, 'only the host ends the session');
  assert.strictEqual(R.controls(snap()).askConfirmType, null);
});

const Q = (id, status, o) => Object.assign({ id, text: 'Question ' + id, name: '', votes: 0, status, created: '2026-12-16T10:0' + id + ':00Z', reply: '' }, o || {});
const NOW = Date.parse('2026-12-16T10:30:00Z');
const card = (qs, everyone, mode) => R.questionCard({ questions: qs, everyoneSees: !!everyone }, mode || 'top', NOW, { locale: 'en-US', timeZone: 'UTC' });

test('Q4.3: the piles count new + shown as Open and answered as Answered; deleted is neither', () => {
  const c = card([Q('1', 'new'), Q('2', 'shown'), Q('3', 'answered'), Q('4', 'hidden'), Q('5', 'new')]);
  assert.strictEqual(c.openCount, 3);
  assert.strictEqual(c.answeredCount, 1);
});

test('Q4.4: the one on screen is its own row with Answered and Hide, and is left out of the Open rows', () => {
  const c = card([Q('1', 'new'), Q('2', 'shown', { shownAt: NOW - 125000, name: 'Priya' }), Q('3', 'new')]);
  assert.strictEqual(c.onScreen.id, '2');
  assert.deepStrictEqual(c.open.map((r) => r.id), ['3', '1']);
  assert.deepStrictEqual(c.onScreen.buttons.map((b) => b.action), ['answered', 'hide', undefined]);
  assert.strictEqual(c.onScreen.buttons[2].kind, 'edit');
  assert.strictEqual(c.onScreen.buttons[0].prominent, true);
  assert.strictEqual(c.onScreen.meta, 'Priya \u00B7 up 2 min');
  assert.strictEqual(card([Q('1', 'new')]).onScreen, null);
});

test('Q1 table: the buttons of an Open row and an Answered row', () => {
  const o = card([Q('1', 'new')]).open[0];
  assert.deepStrictEqual(o.buttons.map((b) => b.title), ['Show', 'Reply', 'Edit']);
  assert.deepStrictEqual(o.menu.map((b) => b.title), ['Mark answered', 'Delete']);
  assert.deepStrictEqual(o.menu.map((b) => b.action), ['answered', 'remove']);
  assert.strictEqual(card([Q('1', 'new', { reply: 'Thanks' })]).open[0].buttons[1].title, 'Edit reply');
  const a = card([Q('1', 'answered')]).answered[0];
  assert.deepStrictEqual(a.buttons, []);
  assert.deepStrictEqual(a.menu.map((b) => b.title), ['Edit', 'Reopen', 'Show again', 'Delete']);
  assert.strictEqual(a.menu[0].kind, 'edit');
  assert.deepStrictEqual(a.menu.slice(1).map((b) => b.action), ['reopen', 'show', 'remove']);
});

test('Q4.7: Open is newest first; by votes only while everyone sees all questions and Top is chosen', () => {
  const qs = [Q('1', 'new', { votes: 9 }), Q('2', 'new', { votes: 0 }), Q('3', 'new', { votes: 5 })];
  const off = card(qs, false, 'top');
  assert.deepStrictEqual(off.open.map((r) => r.id), ['3', '2', '1']);
  assert.strictEqual(off.showsSwitch, false);
  assert.ok(!off.open[0].meta.includes('vote'));
  const top = card(qs, true, 'top');
  assert.deepStrictEqual(top.open.map((r) => r.id), ['1', '3', '2']);
  assert.strictEqual(top.showsSwitch, true);
  assert.ok(top.open[0].meta.includes('9 votes'));
  assert.deepStrictEqual(card(qs, true, 'new').open.map((r) => r.id), ['3', '2', '1']);
  assert.deepStrictEqual(card([Q('1', 'new', { votes: 2 }), Q('2', 'new', { votes: 2 })], true, 'top').open.map((r) => r.id), ['2', '1']);
});

test('Q4.6: Answered is latest answered first, in recording time when a take ran, else time of day', () => {
  const c = card([Q('1', 'answered', { answeredAt: NOW - 300000, answeredTake: 10 }), Q('2', 'answered', { answeredAt: NOW - 60000, answeredTake: 768, name: 'Maya' }), Q('3', 'answered')]);
  assert.deepStrictEqual(c.answered.map((r) => r.id), ['2', '1', '3']);
  assert.strictEqual(c.answered[0].meta, 'Maya \u00B7 Answered 12:48');
  assert.strictEqual(c.answered[2].meta, 'Answered');
  assert.strictEqual(R.answeredLabel({ answeredAt: NOW }, { locale: 'en-US', timeZone: 'UTC' }).replace(/\s/g, ' '), 'Answered 10:30 AM');
  assert.strictEqual(R.answeredLabel({ answeredTake: 3723 }), 'Answered 1:02:03');
});

test('the card words: asked ago, long text, empty states', () => {
  assert.strictEqual(R.ago('2026-12-16T10:29:40Z', NOW), 'just now');
  assert.strictEqual(R.ago('2026-12-16T10:27:00Z', NOW), '3 min ago');
  assert.strictEqual(R.ago('2026-12-16T08:29:00.123Z', NOW), '2 h ago');
  assert.strictEqual(R.ago('2026-12-14T10:30:00Z', NOW), '2 d ago');
  assert.strictEqual(R.ago('nonsense', NOW), '');
  const c = card([Q('1', 'new', { text: 'word '.repeat(40) }), Q('2', 'new', { text: 'Short?' })]);
  assert.strictEqual(c.open.find((r) => r.id === '1').isLong, true);
  assert.strictEqual(c.open.find((r) => r.id === '2').isLong, false);
  assert.strictEqual(R.questionEmpty('open', 0), 'No questions yet.');
  assert.strictEqual(R.questionEmpty('open', 3), 'No open questions.');
  assert.strictEqual(R.questionEmpty('answered', 3), 'Nothing answered yet.');
  assert.strictEqual(R.UNDO_MS, 5000);
});

test('every question action the card sends is accepted by the server, and the console decodes the same names', () => {
  for (const b of ['show', 'hide', 'answered', 'remove', 'reopen', 'restore']) assert.ok(A.validateAction(R.makeAction('question', { action: b, questionId: 'q' }, 1, 'i1')).ok, b);
  assert.ok(!A.validateAction(R.makeAction('question', { action: 'purge', questionId: 'q' }, 1, 'i2')).ok);
});

test('the newest snapshot replaces the current one, even when rev goes backwards', () => {
  const cur = { rev: 5, state: { a: 1 } };
  assert.strictEqual(R.takeState(cur, 5, { a: 2 }), cur);
  assert.deepStrictEqual(R.takeState(cur, 2, { a: 3 }), { rev: 2, state: { a: 3 } });
  assert.deepStrictEqual(R.takeState(null, 1, { a: 4 }).rev, 1);
});

test('the confirm fill drains from what is left, on the Mac clock', () => {
  const ask = { startedAt: 10000, timeoutSec: 6 };
  assert.deepStrictEqual(R.askDrain(ask, 0, 10000), { from: 100, ms: 6000 });
  assert.deepStrictEqual(R.askDrain(ask, 0, 13000), { from: 50, ms: 3000 });
  // A redraw at 4.5 s in resumes from 25%, not from full.
  assert.deepStrictEqual(R.askDrain(ask, 0, 14500), { from: 25, ms: 1500 });
  // This device's clock is 2 s behind the Mac's: offset corrects it.
  assert.deepStrictEqual(R.askDrain(ask, 2000, 11000), { from: 50, ms: 3000 });
  // Past the end: empty. Before the start: capped at full.
  assert.deepStrictEqual(R.askDrain(ask, 0, 20000), { from: 0, ms: 0 });
  assert.deepStrictEqual(R.askDrain(ask, 0, 9000), { from: 100, ms: 6000 });
  assert.strictEqual(R.askDrain(null, 0, 0), null);
  assert.strictEqual(R.askDrain({ startedAt: null, timeoutSec: 6 }, 0, 0), null);
  // The page's own two-step: a 3 s window.
  assert.deepStrictEqual(R.drain(8000, 3000, 6500), { from: 50, ms: 1500 });
});

test('the Top / New switch and vote counts exist only while everyone sees all questions', () => {
  assert.deepStrictEqual(R.questionView(true, 'top'), { showsSwitch: true, mode: 'top', showsVotes: true });
  assert.deepStrictEqual(R.questionView(true, 'new'), { showsSwitch: true, mode: 'new', showsVotes: true });
  assert.deepStrictEqual(R.questionView(false, 'top'), { showsSwitch: false, mode: 'new', showsVotes: false });
  assert.strictEqual(R.questionView(true, 'top').mode, 'top', 'the last choice comes back');
});

test('notes need an open take (rolling or paused)', () => {
  assert.strictEqual(R.notesBlock({ recording: true, paused: false, saving: false }), null);
  assert.strictEqual(R.notesBlock({ recording: true, paused: true, saving: false }), null);
  assert.strictEqual(R.notesBlock({ recording: false }), 'Start recording to add feedback.');
  assert.strictEqual(R.notesBlock({ recording: false, saving: true }), 'Start recording to add feedback.');
  assert.strictEqual(R.notesBlock(null), 'Start recording to add feedback.');
});

test('Clip: the tile says why it is off, a Mac without Clip says so, and the sheet offers 1, 2 and 5 minutes', () => {
  const off = { available: false, reason: 'The clip buffer isn\u2019t running. Start recording to clip.' };
  const tile = (clip) => R.tiles({ recording: false, clip, presenter: {} }).tiles.find((x) => x.id === 'clip');
  assert.deepStrictEqual([tile(off).enabled, tile(off).sub, tile(off).help], [false, off.reason, off.reason]);
  assert.strictEqual(tile(undefined).enabled, false, 'a Mac from before Clip sends no field');
  assert.strictEqual(tile(undefined).sub, R.CLIP_OLD_MAC);
  assert.deepStrictEqual(R.clipState({ clip: { available: false } }), { available: false, reason: 'Clipping isn\u2019t available right now.' });
  assert.deepStrictEqual(R.clipState({ clip: { available: true, reason: null } }), { available: true, reason: '' });
  assert.deepStrictEqual(R.clipButtons().map((b) => [b.minutes, b.label]), [[1, 'Last 1 min'], [2, 'Last 2 min'], [5, 'Last 5 min']]);
  assert.deepStrictEqual(R.clipButtons({ room: true }).map((b) => b.minutes), [1, 2, 3, 4, 5]);
  assert.ok(R.clipOk(5) && !R.clipOk(3) && !R.clipOk('2'));
  // the toast is the Mac's sentence when the ack carries one
  assert.strictEqual(R.clipDone({ ok: true, message: 'Clipped the last 2 min. It\u2019s in Recordings after the session.' }), 'Clipped the last 2 min. It\u2019s in Recordings after the session.');
  assert.strictEqual(R.clipDone({ ok: true }), R.CLIP_DONE);
  // two clip lengths are two different controls (so a tap on 1 min is not swallowed by a pending 2 min)
  assert.notStrictEqual(R.actionKey('clip', { minutes: 1 }), R.actionKey('clip', { minutes: 2 }));
});

test('clip is an action the server accepts for 1 to 5 whole minutes only', () => {
  for (const m of [1, 2, 3, 4, 5]) {
    const v = A.validateAction(R.makeAction('clip', { minutes: m }, 3, 'i1'));
    assert.ok(v.ok, String(m));
    assert.deepStrictEqual(v.action, { id: 'i1', rev: 3, type: 'clip', minutes: m });
  }
  for (const bad of [0, 6, 10, -1, '2', 2.5, null, undefined, true, [2]]) assert.ok(!A.validateAction(R.makeAction('clip', { minutes: bad }, 1, 'i1')).ok, String(bad));
  assert.ok(!A.validateAction(R.makeAction('clip', {}, 1, 'i1')).ok);
  assert.ok(!A.validateAction(R.makeAction('markMoment', {}, 1, 'i1')).ok, 'Add marker is no longer an action');
  assert.ok(!A.ACTION_TYPES.includes('markMoment'));
  // extra arguments do not travel
  assert.deepStrictEqual(A.validateAction({ id: 'i1', rev: 1, type: 'clip', minutes: 2, path: '/etc' }).action, { id: 'i1', rev: 1, type: 'clip', minutes: 2 });
});

test('only the host ends the session: a co-host sees the host ending, with no button to confirm it', () => {
  const ending = R.controls(snap({ endAsk: { kind: 'endSession', title: 'End the session?', keep: 'Keep', confirm: 'End', startedAt: 5, timeoutSec: 8 } }));
  assert.ok(ending.ask, 'the ask is shown');
  assert.strictEqual(ending.askConfirmType, null);
  assert.strictEqual(R.controls(snap({ recording: true, endAsk: { kind: 'stopRecording', title: 'Stop?', startedAt: 5, timeoutSec: 8 } })).askConfirmType, 'stopRecording');
  assert.strictEqual('endEnabled' in R.controls(snap()), false);
});

test('paste: only image items are picked, named by type, and the outcome is decided', () => {
  assert.deepStrictEqual(R.pickImages([{ kind: 'string', type: 'text/plain' }, { kind: 'file', type: 'image/png' }, { kind: 'file', type: 'application/pdf' }, { kind: 'file', type: 'IMAGE/jpeg' }]), [1, 3]);
  assert.deepStrictEqual(R.pickImages([{ type: 'image/heic' }, { type: 'text/html' }]), [0]);
  assert.deepStrictEqual(R.pickImages([{ kind: 'string', type: 'image/png' }]), []);
  assert.deepStrictEqual(R.pickImages(null), []);
  assert.strictEqual(R.pasteName('image/png', 1), 'Pasted image 1.png');
  assert.strictEqual(R.pasteName('image/jpeg', 2), 'Pasted image 2.jpg');
  assert.strictEqual(R.pasteName('image/heic', 3), 'Pasted image 3.heic');
  assert.strictEqual(R.pasteName('image/x-weird', 4), 'Pasted image 4.png');
  assert.strictEqual(R.pasteOutcome(2, false), 'add');
  assert.strictEqual(R.pasteOutcome(0, false), 'none');
  assert.strictEqual(R.pasteOutcome(0, true), 'target');
  assert.strictEqual(R.PASTE_NONE, 'Nothing to paste. Copy an image first.');
});

test('presenterThumb: the live picture when there is one, else why there is none', () => {
  const card = (o) => ({ id: 'presenter', isPresenter: true, ...o });
  const st = (connected, c) => ({ presenter: { connected }, slideCards: [c] });
  const live = R.presenterThumb(st(true, card({ thumb: 'slide-presenter', thumbRev: 4 })));
  assert.deepStrictEqual(live, { has: true, key: 'slide-presenter', rev: 4, label: '' });
  assert.strictEqual(R.presenterThumb(st(true, card({ thumb: null, thumbRev: 0 }))).label, 'Waiting for the picture');
  assert.strictEqual(R.presenterThumb(st(false, card({ thumb: null }))).label, 'No presenter yet');
  assert.strictEqual(R.presenterThumb({ slideCards: [] }).has, false);
});

test('presenterThumbSig: changes with each new picture and when the picture appears or goes', () => {
  const a = R.presenterThumbSig({ has: true, key: 'k', rev: 1, label: '' });
  assert.notStrictEqual(a, R.presenterThumbSig({ has: true, key: 'k', rev: 2, label: '' }));
  assert.strictEqual(a, R.presenterThumbSig({ has: true, key: 'k', rev: 1, label: '' }));
  assert.notStrictEqual(a, R.presenterThumbSig({ has: false, key: '', rev: 0, label: 'No presenter yet' }));
});

test('a server restart: the page knocks again every 3 s for 90 s while the Mac makes the room again', () => {
  assert.strictEqual(R.vanishGraceMs, 90000);
  assert.strictEqual(R.vanishRetryMs, 3000);
  assert.strictEqual(R.vanishedStillWaiting(50000, 49999), true);
  assert.strictEqual(R.vanishedStillWaiting(50000, 50000), false);
  assert.strictEqual(R.failKind(404), 'ended');   // the page treats this as "the room vanished" before it says the session ended
});

// ---------- Notes thread and private messages (stage-cohost C8, C9)
const T0 = Date.UTC(2026, 11, 18, 12, 31);
const ME = { id: 'me', role: 'cohost' }, HOST = { id: 'host', role: 'host' };
const NOTES = [
  { id: 'n2', by: { id: 'host', name: 'Meera S', role: 'host' }, text: 'Slide 3 is next', at: T0 + 60000, take: 252, editedAt: null },
  { id: 'n1', by: { id: 'me', name: 'Ravi K', role: 'cohost' }, text: 'Echo on the mic', at: T0, take: null, editedAt: T0 + 5000 },
  { id: 'n3', by: { id: 'c2', name: 'Arjun P', role: 'cohost' }, text: 'Gone', at: T0 + 120000, take: 3700, editedAt: null, deleted: true },
  { id: 'n4', by: { id: 'c2', name: 'Arjun P', role: 'cohost' }, text: 'Q4 is a good one', at: T0 + 180000, take: 3700, editedAt: null },
];

test('note permissions: authors edit their own, the host edits any, a co-host never edits another person\'s', () => {
  assert.strictEqual(R.canEdit(NOTES[1], ME), true);
  assert.strictEqual(R.canEdit(NOTES[0], ME), false);
  assert.strictEqual(R.canEdit(NOTES[0], HOST), true);
  assert.strictEqual(R.canEdit(NOTES[1], HOST), true);
  assert.strictEqual(R.canEdit(null, ME), false);
  assert.strictEqual(R.canEdit(NOTES[1], null), false);
  assert.strictEqual(R.canEdit(NOTES[1], { id: undefined, role: 'cohost' }), false);
});

test('note rows: oldest first, deleted hidden, author label, wall-clock time and the take chip', () => {
  const rows = R.noteRows(NOTES, ME, { locale: 'en-GB', timeZone: 'UTC' });
  assert.deepStrictEqual(rows.map((r) => r.id), ['n1', 'n2', 'n4']);
  const [mine, host, other] = rows;
  assert.deepStrictEqual([mine.label, mine.isMe, mine.isHost, mine.time, mine.take, mine.takeText, mine.edited, mine.canEdit], ['You', true, false, '12:31', null, '', true, true]);
  assert.deepStrictEqual([host.label, host.isMe, host.isHost, host.time, host.take, host.takeText, host.edited, host.canEdit], ['Meera S', false, true, '12:32', '04:12', 'at 04:12 in the take', false, false]);
  assert.deepStrictEqual([other.label, other.initial, other.take, other.canEdit], ['Arjun P', 'A', '1:01:40', false]);
  assert.strictEqual(R.noteRows(NOTES, HOST, { timeZone: 'UTC' }).every((r) => r.canEdit), true, 'the host may edit every note');
  assert.deepStrictEqual(R.noteRows(null, ME), []);
});

test('take stamps are mm:ss, and h:mm:ss from an hour', () => {
  assert.strictEqual(R.takeStamp(0), '00:00'); assert.strictEqual(R.takeStamp(252), '04:12'); assert.strictEqual(R.takeStamp(3599.9), '59:59'); assert.strictEqual(R.takeStamp(3725), '1:02:05');
  assert.strictEqual(R.wallClock(Date.UTC(2026, 0, 1, 0, 5), { locale: 'en-GB', timeZone: 'UTC' }), '0:05');
  assert.strictEqual(R.wallClock(Date.UTC(2026, 0, 1, 0, 5), { locale: 'en-US', timeZone: 'UTC' }).replace(/\s/g, ' '), '12:05 AM');
});

test('note and message actions are told apart by note id and recipient', () => {
  assert.notStrictEqual(R.actionKey('noteDelete', { noteId: 'a' }), R.actionKey('noteDelete', { noteId: 'b' }));
  assert.notStrictEqual(R.actionKey('dm', { to: 'host' }), R.actionKey('dm', { to: 'c2' }));
  assert.strictEqual(R.noteOk('  '), false); assert.strictEqual(R.noteOk('hi'), true);
});

test('message unread counting: only theirs, only when that thread is not in view, never twice for one id', () => {
  let s = R.dmStore();
  const m = (id, from, to, at) => ({ id, from, to, text: 't' + id, at });
  s = R.dmIngest(s, m('1', 'c2', 'me', 1), 'me', null);
  s = R.dmIngest(s, m('2', 'c2', 'me', 2), 'me', null);
  s = R.dmIngest(s, m('3', 'host', 'me', 3), 'me', null);
  assert.deepStrictEqual(s.unread, { c2: 2, host: 1 });
  assert.strictEqual(R.dmUnreadTotal(s), 3);
  s = R.dmIngest(s, m('2', 'c2', 'me', 2), 'me', null);
  assert.strictEqual(R.dmUnreadTotal(s), 3, 'a repeat id is ignored');
  assert.strictEqual(s.threads.c2.length, 2);
  s = R.dmIngest(s, m('4', 'me', 'c2', 4), 'me', null);
  assert.strictEqual(R.dmUnreadTotal(s), 3, 'our own message is never unread');
  assert.deepStrictEqual(s.threads.c2.map((x) => x.id), ['1', '2', '4']);
  s = R.dmIngest(s, m('5', 'c2', 'me', 5), 'me', 'c2');
  assert.strictEqual(s.unread.c2, 2, 'the open thread in view does not count');
  s = R.dmRead(s, 'c2');
  assert.deepStrictEqual(s.unread, { host: 1 });
  assert.strictEqual(R.dmRead(s, 'nobody'), s);
  assert.strictEqual(R.dmIngest(s, { id: 'x' }, 'me', null), s, 'a malformed message changes nothing');
});

test('peer list: host first, other co-hosts in order, never yourself, people who left are marked', () => {
  let s = R.dmStore();
  s = R.dmRemember(s, [{ id: 'me', name: 'Ravi K' }, { id: 'c2', name: 'Arjun P' }, { id: 'c3', name: 'Zoya' }]);
  s = R.dmIngest(s, { id: '1', from: 'c3', to: 'me', text: 'bye', at: 1 }, 'me', null);
  s = R.dmIngest(s, { id: '2', from: 'host', to: 'me', text: 'Ready?', at: 2 }, 'me', null);
  s = R.dmIngest(s, { id: '3', from: 'me', to: 'c2', text: 'Hi', at: 3 }, 'me', null);
  const list = R.peerList('Meera S', [{ id: 'me', name: 'Ravi K' }, { id: 'c2', name: 'Arjun P' }], 'me', s);
  assert.deepStrictEqual(list.map((p) => p.id), ['host', 'c2', 'c3']);
  assert.deepStrictEqual(list.map((p) => p.name), ['Meera S', 'Arjun P', 'Zoya']);
  assert.deepStrictEqual(list.map((p) => p.left), [false, false, true]);
  assert.deepStrictEqual(list.map((p) => p.unread), [1, 0, 1]);
  assert.deepStrictEqual(list[1].last, { text: 'Hi', at: 3, mine: true });
  assert.strictEqual(list.find((p) => p.id === 'me'), undefined);
  assert.strictEqual(R.peerList(null, [], 'me', null)[0].name, 'Host');
  assert.deepStrictEqual(R.peerList('Meera S', [{ id: 'c2', name: 'Arjun P' }], 'host', null).map((p) => p.id), ['c2'], 'the host sees only co-hosts');
});

test('the composer: disabled with the reason for someone who left; Enter sends, Shift+Enter does not', () => {
  assert.deepStrictEqual(R.dmComposer({ name: 'Arjun', left: false }), { enabled: true, reason: '' });
  const gone = R.dmComposer({ name: 'Zoya', left: true });
  assert.strictEqual(gone.enabled, false); assert.match(gone.reason, /Zoya left the session/);
  assert.strictEqual(R.dmComposer(null).enabled, false);
  assert.strictEqual(R.enterSends('Enter', false, false), true);
  assert.strictEqual(R.enterSends('Enter', true, false), false);
  assert.strictEqual(R.enterSends('Enter', false, true), false);
  assert.strictEqual(R.enterSends('a', false, false), false);
  assert.strictEqual(R.dmOk(' '), false); assert.strictEqual(R.dmOk('x'.repeat(R.DM_MAX + 1)), false); assert.strictEqual(R.dmOk('hello'), true);
});

test('the message toast shows the name and the first words', () => {
  assert.strictEqual(R.dmToast('Meera', 'Ready when you are'), 'Meera: Ready when you are');
  const t = R.dmToast('Meera', 'Could you put the agenda slide up as soon as Priya finishes sharing her screen please');
  assert.ok(t.startsWith('Meera: Could you put the agenda') && t.endsWith('…') && t.length < 64, t);
});

// ---------- Roles (C10)
test('role capabilities: operators run everything, moderators only the questions, notes and messages', () => {
  const stage = ['record', 'layout', 'screen', 'slides', 'presenter', 'addPresenter', 'projector', 'clip', 'cameras', 'sound', 'startFresh', 'levels', 'fullPreview'];
  const talk = ['questions', 'questionShow', 'notes', 'messages', 'joinCard'];
  talk.forEach((c) => { ['host', 'operator', 'moderator'].forEach((r) => assert.strictEqual(R.can(r, c), true, r + ' ' + c)); });
  stage.forEach((c) => { assert.strictEqual(R.can('operator', c), true, 'operator ' + c); assert.strictEqual(R.can('host', c), true); assert.strictEqual(R.can('moderator', c), false, 'moderator ' + c); });
  assert.strictEqual(R.can('stranger', 'questions'), false); assert.strictEqual(R.can(undefined, 'record'), false);
  assert.strictEqual(R.can('moderator', 'addPresenter'), false, 'a moderator cannot add a presenter');
  assert.strictEqual(R.can('moderator', 'preview'), false, 'a moderator never sees the live feed');
  assert.strictEqual(R.can('moderator', 'levels'), false);
  ['host', 'operator'].forEach((r) => assert.strictEqual(R.can(r, 'preview'), true, r + ' preview'));
});

test('role words and the default: no role, or an unknown one, is the least privileged (moderator)', () => {
  assert.deepStrictEqual(['host', 'operator', 'moderator'].map(R.roleLabel), ['Host', 'Operator', 'Moderator']);
  assert.strictEqual(R.roleOf(undefined), 'moderator'); assert.strictEqual(R.roleOf('operator'), 'operator'); assert.strictEqual(R.roleOf('moderator'), 'moderator'); assert.strictEqual(R.roleOf('weird'), 'moderator'); assert.strictEqual(R.roleOf('host'), 'host');
  assert.strictEqual(R.youText('moderator'), 'You · Moderator');
  assert.match(R.NEEDS_OPERATOR, /needs an operator/);
});

test('seats: 2 operators at once; moderators have no cap and show a plain count', () => {
  const crew = (ops, mods) => [].concat(Array(ops).fill({ role: 'operator' }), Array(mods).fill({ role: 'moderator' }));
  assert.strictEqual(R.seatsLeft([], 'operator'), 2); assert.strictEqual(R.seatsLeft([], 'moderator'), Infinity, 'no cap on moderators');
  assert.strictEqual(R.seatsLeft(crew(1, 3), 'operator'), 1); assert.strictEqual(R.seatsLeft(crew(1, 3), 'moderator'), Infinity);
  assert.strictEqual(R.seatsLeft(crew(2, 0), 'operator'), 0); assert.strictEqual(R.seatsLeft(crew(5, 0), 'operator'), 0, 'never below zero');
  assert.strictEqual(R.seatsLeft([{}], 'operator'), 2, 'no role counts as moderator, so it takes no operator seat');
  assert.strictEqual(R.seatsLeft(crew(0, 40), 'moderator'), Infinity); assert.strictEqual(R.seatsLeft(null, 'bogus'), 0);
  assert.strictEqual(R.seatsText(crew(2, 3)), 'Operators 2 of 2 · Moderators 3');
});

test('a moderator\'s top bar reads the recording as words', () => {
  assert.strictEqual(R.recordReadout({ recording: true }, '12:04'), 'Recording 12:04');
  assert.strictEqual(R.recordReadout({ recording: true, paused: true }, '12:04'), 'Paused 12:04');
  assert.strictEqual(R.recordReadout({ recording: false }, '0:00'), 'Not recording');
});

test('peer list carries each person\'s role (none means moderator)', () => {
  const l = R.peerList('Meera S', [{ id: 'a', name: 'A', role: 'moderator' }, { id: 'b', name: 'B' }], 'me', null);
  assert.deepStrictEqual(l.map((p) => p.role), ['host', 'moderator', 'moderator']);
});

// ---------- crew sync (docs/specs/crew-catalyst-sync.md)
const note = (id, seq, o) => Object.assign({ kind: 'note', seq, id, by: { id: 'me', name: 'Ravi', role: 'operator' }, text: 't' + id, at: 1000 * seq, take: null, editedAt: null, deleted: false }, o);
const msg = (id, seq, from, to, text) => ({ kind: 'message', seq, id, from: { id: from, name: from, role: 'operator' }, to, text, at: 1000 * seq });

test('K3 records: upsert by id, an older seq never overwrites, a tombstone hides and a restore brings it back', () => {
  let s = R.recStore();
  s = R.recIngest(s, note('a', 1)); s = R.recIngest(s, note('b', 2));
  assert.strictEqual(R.recNotes(s).length, 2); assert.strictEqual(s.last, '2'); assert.strictEqual(s.any, true);
  const same = R.recIngest(s, note('a', 1, { text: 'old' }));
  assert.strictEqual(same, s, 'a repeat changes nothing');
  s = R.recIngest(s, note('a', 3, { text: 'edited', editedAt: 3000 }));
  assert.strictEqual(R.recNotes(s).find((n) => n.id === 'a').text, 'edited');
  assert.strictEqual(R.recIngest(s, note('a', 2, { text: 'stale' })).notes.a.text, 'edited', 'stale seq ignored');
  s = R.recIngest(s, note('a', 4, { deleted: true, at: 1000 }));
  assert.deepStrictEqual(R.noteRows(R.recNotes(s), { id: 'me', role: 'operator' }, { timeZone: 'UTC' }).map((r) => r.id), ['b']);
  s = R.recIngest(s, note('a', 5, { deleted: false, at: 1000 }));
  assert.deepStrictEqual(R.noteRows(R.recNotes(s), { id: 'me', role: 'operator' }, { timeZone: 'UTC' }).map((r) => r.id), ['a', 'b']);
  assert.strictEqual(s.last, '5');
  assert.strictEqual(R.recIngest(s, { kind: 'bogus', id: 'x', seq: 9 }), s);
});

test('K3 records: messages are kept apart from notes and turn into thread messages', () => {
  const s = R.recIngestAll(null, [note('a', 1), msg('m1', 2, 'c2', 'me', 'hi'), msg('m2', 3, 'me', 'c2', 'yo')]);
  assert.strictEqual(R.recNotes(s).length, 1);
  assert.deepStrictEqual(R.recMessages(s).map((m) => [m.id, m.from, m.to, m.text]), [['m1', 'c2', 'me', 'hi'], ['m2', 'me', 'c2', 'yo']]);
  const dm = R.recMessages(s).reduce((st, m) => R.dmIngest(st, m, 'me', null), R.dmStore());
  assert.strictEqual(dm.unread.c2, 1); assert.strictEqual(dm.threads.c2.length, 2);
});

test('K3 records: notes come from records once any arrived, else from state.notes', () => {
  const st = { notes: [note('old', 1)] };
  assert.strictEqual(R.notesSource(R.recStore(), st)[0].id, 'old');
  assert.strictEqual(R.notesSource(null, null).length, 0);
  assert.strictEqual(R.notesSource(R.recIngest(R.recStore(), note('new', 1)), st)[0].id, 'new');
  assert.strictEqual(R.notesSource(R.recIngest(R.recStore(), msg('m', 1, 'c2', 'me', 'x')), st).length, 0, 'once records flow, the server is the truth, even with no notes');
});

test('K4.3 outbox: no signal keeps it quietly sending, a refusal fails at once, server errors fail after three, success drops', () => {
  const it = R.outboxItem('note', 'cid1', { text: 'hello' }, 5);
  assert.deepStrictEqual([it.state, it.tries, it.kind, it.text], ['sending', 0, 'note', 'hello']);
  assert.strictEqual(R.outboxAfter(it, { ok: true, status: 201 }).act, 'drop');
  let r = R.outboxAfter(it, { ok: false, status: 0 });
  assert.strictEqual(r.item.state, 'sending'); assert.strictEqual(r.item.tries, 0, 'no signal is not a try');
  r = R.outboxAfter(it, { ok: false, status: 403, error: 'Only the author or the host can change this note.' });
  assert.strictEqual(r.item.state, 'failed'); assert.strictEqual(r.item.error, 'Only the author or the host can change this note.');
  let x = it; for (let i = 0; i < 2; i++) x = R.outboxAfter(x, { ok: false, status: 500 }).item;
  assert.strictEqual(x.state, 'sending'); x = R.outboxAfter(x, { ok: false, status: 503 }).item;
  assert.strictEqual(x.state, 'failed'); assert.strictEqual(x.text, 'hello', 'the typed words are kept');
  assert.strictEqual(R.outboxRetry(x).state, 'sending'); assert.strictEqual(R.outboxRetry(x).tries, 0);
  assert.strictEqual(R.outboxAfter(it, { ok: false, status: 429 }).item.tries, 1);
});

test('K4.3 outbox: keys by code and cid; resend is oldest first, only unsent and not already on the way', () => {
  assert.strictEqual(R.outboxKey('205236', 'c1'), 'gr.cohost.out:205236:c1');
  assert.strictEqual(R.outboxOwns('gr.cohost.out:205236:c1', '205236'), true);
  assert.strictEqual(R.outboxOwns('gr.cohost.out:111111:c1', '205236'), false);
  assert.strictEqual(R.outboxOwns('gr.cohost', '205236'), false);
  const items = [R.outboxItem('note', 'b', {}, 20), R.outboxItem('message', 'a', {}, 10), Object.assign(R.outboxItem('note', 'f', {}, 5), { state: 'failed' }), R.outboxItem('note', 'c', {}, 30)];
  assert.deepStrictEqual(R.outboxFlushable(items, new Set(['c'])).map((i) => i.cid), ['a', 'b']);
});

test('K4.3 outbox merge: unsent notes at the bottom as Sending, failed ones say so, edits and deletes show at once', () => {
  const me = { id: 'me', role: 'operator', name: 'Ravi' }, notes = [note('a', 1), note('b', 2, { by: { id: 'c2', name: 'Arjun', role: 'operator' } })];
  const ob = [R.outboxItem('note', 'k1', { text: 'new one' }, 5000), Object.assign(R.outboxItem('note', 'k2', { text: 'bad' }, 6000), { state: 'failed', error: 'Not sent.' })];
  const rows = R.noteRowsWith(notes, ob, me, { timeZone: 'UTC' });
  assert.deepStrictEqual(rows.map((r) => r.id), ['a', 'b', 'o:k1', 'o:k2']);
  assert.deepStrictEqual(rows.slice(2).map((r) => [r.pending, r.label, r.canEdit]), [['sending', 'You', false], ['failed', 'You', false]]);
  assert.strictEqual(rows[0].pending, undefined);
  const edit = R.noteRowsWith(notes, [R.outboxItem('noteEdit', 'e', { noteId: 'a', text: 'changed' }, 9)], me, {});
  assert.deepStrictEqual([edit[0].text, edit[0].edited, edit[0].pending], ['changed', true, 'sending']);
  assert.deepStrictEqual(R.noteRowsWith(notes, [R.outboxItem('noteDelete', 'd', { noteId: 'a' }, 9)], me, {}).map((r) => r.id), ['b'], 'a delete hides it at once');
  const failedDel = R.noteRowsWith(notes, [Object.assign(R.outboxItem('noteDelete', 'd', { noteId: 'a' }, 9), { state: 'failed' })], me, {});
  assert.deepStrictEqual([failedDel.length, failedDel[0].pending], [2, 'failed']);
  const gone = [note('a', 1, { deleted: true }), notes[1]];
  assert.deepStrictEqual(R.noteRowsWith(gone, [R.outboxItem('noteRestore', 'r', { noteId: 'a' }, 9)], me, {}).map((r) => r.id), ['a', 'b'], 'undo shows it at once');
});

test('K4.3 outbox merge: unsent messages sit at the end of that person\'s thread only', () => {
  const th = [{ id: 'm1', from: 'c2', to: 'me', text: 'hi', at: 1 }];
  const ob = [R.outboxItem('message', 'k', { to: 'c2', text: 'later' }, 5), R.outboxItem('message', 'j', { to: 'host', text: 'elsewhere' }, 6), R.outboxItem('note', 'n', { text: 'x' }, 7)];
  const t = R.dmThreadWith(th, ob, 'c2', 'me');
  assert.deepStrictEqual(t.map((m) => [m.id, m.pending, m.from]), [['m1', undefined, 'c2'], ['o:k', 'sending', 'me']]);
  assert.deepStrictEqual(R.dmThreadWith(null, [], 'c2', 'me'), []);
});

test('K5.2 the Mac offline: nothing known counts as online; controls and tiles fade with the reason; notes stay', () => {
  assert.strictEqual(R.macOnline(null), true); assert.strictEqual(R.macOnline({ online: true }), true); assert.strictEqual(R.macOnline({ online: false }), false);
  assert.strictEqual(R.needsMac('note'), false); assert.strictEqual(R.needsMac('message'), false); assert.strictEqual(R.needsMac('record'), true);
  const st = { recording: true, presenter: { connected: true, phase: 'streaming' }, projector: { enabled: true, title: 'Audience screen' }, shownQuestion: { text: 'Why?' } };
  const on = R.controls(st, true), off = R.controls(st, false);
  assert.ok(on.pauseEnabled && on.stopEnabled && on.stopPresentingEnabled && on.removePresenterEnabled && on.projectorEnabled);
  assert.ok(!off.pauseEnabled && !off.stopEnabled && !off.stopPresentingEnabled && !off.removePresenterEnabled && !off.projectorEnabled && !off.recordEnabled);
  assert.strictEqual(off.pauseHelp, R.MAC_WAIT); assert.strictEqual(R.controls({ recording: false }, false).recordHelp, R.MAC_WAIT);
  assert.strictEqual(R.controls(st).recordHelp, '', 'no argument means online');
  const tiles = R.tiles(st, false).tiles;
  const needs = tiles.filter((t) => t.id !== 'note' && t.id !== 'presenter');   // the QR is the server's, not the Mac's
  assert.ok(needs.every((t) => !t.enabled && t.help === R.MAC_WAIT), 'every tile that needs the Mac is faded and says why');
  assert.strictEqual(tiles.find((t) => t.id === 'note').enabled, true, 'notes keep working');
  assert.ok(R.tiles(st, true).tiles.find((t) => t.id === 'joincard').enabled);
  assert.match(R.MAC_OFFLINE, /Feedback and messages still save/);
});

test('K6.1 an action: busy until received, quiet until done; no received in 5 s is lost; 20 s after received is a timeout', () => {
  let a = R.ackStart(1000);
  assert.ok(R.ackBusy(a) && !R.ackQuiet(a));
  assert.strictEqual(R.ackTick(a, 5999, true), a);
  assert.strictEqual(R.ackTick(a, 6000, true).phase, 'lost');
  assert.match(R.LOST_TEXT, /did not get that/);
  a = R.ackReceived(a, 1400);
  assert.ok(!R.ackBusy(a) && R.ackQuiet(a), 'other controls and this one are not spinning, just quiet');
  assert.strictEqual(R.ackTick(a, 20000, true), a, 'the 5 s no longer applies');
  assert.strictEqual(R.ackTick(a, 21400, true).phase, 'timeout');
  assert.strictEqual(R.ackReceived(R.ackReceived(a, 9000), 9500).at, 1400, 'a second received changes nothing');
  assert.strictEqual(R.ackDone().phase, 'done');
  assert.strictEqual(R.ackTick(R.ackDone(), 99999, true).phase, 'done');
  assert.strictEqual(R.ACK_TIMEOUT_MS, 20000);
});

test('K5.2 no per-button timeouts while the Mac is offline: the clocks stand still, then run from the moment it is back', () => {
  let a = R.ackStart(0);
  a = R.ackTick(a, 30000, false); assert.strictEqual(a.phase, 'sending');
  assert.strictEqual(R.ackTick(a, 34000, true).phase, 'sending');
  assert.strictEqual(R.ackTick(a, 35000, true).phase, 'lost');
  let b = R.ackReceived(R.ackStart(0), 100);
  b = R.ackTick(b, 60000, false); assert.strictEqual(b.phase, 'received');
  assert.strictEqual(R.ackTick(b, 79999, true).phase, 'received');
  assert.strictEqual(R.ackTick(b, 80000, true).phase, 'timeout');
});

test('roles: the UI gates with can(); a 403 for an operator action has fixed words', () => {
  assert.strictEqual(R.can('moderator', 'record'), false); assert.strictEqual(R.can('operator', 'record'), true);
  assert.strictEqual(R.can('moderator', 'notes'), true); assert.strictEqual(R.can('moderator', 'messages'), true);
  assert.strictEqual(R.NEEDS_OPERATOR, 'That needs an operator.');
  assert.strictEqual(R.failText(403, R.NEEDS_OPERATOR), 'That needs an operator.');
  assert.strictEqual(R.roleOf('moderator'), 'moderator'); assert.strictEqual(R.roleOf(undefined), 'moderator');
});

test('shell: phone, tablet rail or desktop from the window size, landscape phones fold too', () => {
  assert.strictEqual(R.shellFor(1440, 900), 'desktop');
  assert.strictEqual(R.shellFor(1180, 820), 'tablet');
  assert.strictEqual(R.shellFor(820, 1180), 'tablet');
  assert.strictEqual(R.shellFor(390, 844), 'phone');
  assert.strictEqual(R.shellFor(844, 390), 'phone');
});

test('two interfaces: nav, tabs, home and the picture per role', () => {
  const ids = (l) => l.map((i) => i.id);
  assert.deepStrictEqual(ids(R.navItems('operator')), ['stage', 'questions', 'notes', 'messages', 'crew']);
  assert.deepStrictEqual(ids(R.navItems('moderator')), ['overview', 'questions', 'notes', 'messages', 'crew']);
  assert.strictEqual(R.navItems('operator').find((i) => i.id === 'notes').label, 'Feedback');
  assert.strictEqual(R.tabItems('moderator').find((i) => i.id === 'notes').label, 'Feedback');
  assert.deepStrictEqual(ids(R.tabItems('operator')), ['stage', 'questions', 'notes', 'more']);
  assert.deepStrictEqual(ids(R.tabItems('moderator')), ['overview', 'questions', 'notes', 'messages', 'crew']);
  assert.strictEqual(R.homePage('operator'), 'stage'); assert.strictEqual(R.homePage('moderator'), 'overview');
  assert.strictEqual(R.pageFor('moderator', 'stage', 'desktop'), 'overview');
  assert.strictEqual(R.pipShows('moderator', 'notes', 'desktop', false), false);
  assert.strictEqual(R.pipShows('operator', 'notes', 'desktop', false), true);
  assert.strictEqual(R.pipShows('operator', 'stage', 'desktop', false), false);
  assert.strictEqual(R.pipShows('operator', 'notes', 'desktop', true), false);
});

test('note reactions: chips in fixed order with counts and mine, toggle payload, optimistic apply', () => {
  const chips = R.reactionChips({ done: [{ id: 'b', name: 'B' }], '+1': [{ id: 'a', name: 'A' }, { id: 'me', name: 'M' }] }, 'me');
  assert.deepStrictEqual(chips.map((c) => [c.id, c.count, c.mine]), [['+1', 2, true], ['done', 1, false]]);
  assert.deepStrictEqual(R.reactionPayload('c1', '+1', true), { cid: 'c1', reaction: '+1', on: true });
  const on = R.applyReaction({}, { id: 'me', name: 'M' }, '+1', true);
  assert.deepStrictEqual(on['+1'], [{ id: 'me', name: 'M' }]);
  assert.strictEqual(R.reactionChips(R.applyReaction(on, { id: 'me', name: 'M' }, '+1', false), 'me').length, 0);
  assert.strictEqual(R.topReaction({ '+1': [{ id: 'a' }, { id: 'b' }] }).count, 2);
});

test('questions go straight to the server: body per action, local update from the event, no Mac needed', () => {
  assert.deepStrictEqual(R.questionBody('add', { text: 'hi' }, 'c1'), { action: 'add', cid: 'c1', text: 'hi' });
  assert.deepStrictEqual(R.questionBody('show', { questionId: 'q1' }, 'c1'), { action: 'show', questionId: 'q1' });
  assert.deepStrictEqual(R.questionBody('everyoneSees', { on: true }, 'c1'), { action: 'everyoneSees', on: true });
  const st = { questions: [{ id: 'q1', status: 'new', text: 'a' }, { id: 'q2', status: 'new', text: 'b' }], everyoneSees: false };
  const shown = R.applyQuestionEvent(st, { action: 'show', id: 'q1' });
  assert.strictEqual(shown.questions[0].status, 'shown'); assert.strictEqual(shown.shownQuestion.id, 'q1');
  assert.strictEqual(st.questions[0].status, 'new');
  assert.strictEqual(R.needsMac('question'), false); assert.strictEqual(R.needsMac('record'), true);
});

test('session name: 1 to 80 characters, operators rename', () => {
  assert.strictEqual(R.cleanTitle('  a   b '), 'a b');
  assert.strictEqual(R.titleOk(''), false); assert.strictEqual(R.titleOk('x'.repeat(81)), false); assert.strictEqual(R.titleOk('Intro'), true);
  assert.strictEqual(R.can('operator', 'rename'), true); assert.strictEqual(R.can('moderator', 'rename'), false);
  assert.strictEqual(R.can('moderator', 'audience'), true);
});

test('audience reactions: one emoji per slot, five distinct, swap on a duplicate, strip chips', () => {
  assert.strictEqual(R.oneEmoji('👍'), '👍'); assert.ok(!R.oneEmoji('👍👍'));
  assert.ok(!R.oneEmoji('ab')); assert.ok(!R.oneEmoji(''));
  assert.strictEqual(R.reactionSetOk(R.AUDIENCE_DEFAULT), true);
  assert.strictEqual(R.reactionSetOk(['👍', '👍', '❤️', '😂', '🤔']), false);
  assert.strictEqual(R.reactionSetOk(['👍', '❤️']), false);
  assert.deepStrictEqual(R.setSlot(R.AUDIENCE_DEFAULT, 0, '👍'), ['👍', '❤️', '👏', '😂', '🤔']);
  assert.deepStrictEqual(R.reactionSetBody({ enabled: false }), { enabled: false });
  const chips = R.audienceChips(R.AUDIENCE_DEFAULT, { '👍': 2 }, { '👍': 5 });
  assert.strictEqual(chips.length, 5); assert.deepStrictEqual([chips[1].recent, chips[1].total], [2, 5]);
});

test('watchdog: a stream with no event (ping included) for 12 s is stale; a long timer gap means the device woke', () => {
  assert.strictEqual(R.PING_MS, 5000); assert.strictEqual(R.STALE_MS, 12000);
  assert.strictEqual(R.streamStale(1000, 1000 + 12000), false);
  assert.strictEqual(R.streamStale(1000, 1000 + 12001), true);
  assert.strictEqual(R.streamStale(0, 5), true);
  assert.strictEqual(R.streamStale(1000, 1000 + 26000, 25000), true);
  assert.strictEqual(R.wakeJump(1000, 1000 + 5200, 5000), false);
  assert.strictEqual(R.wakeJump(1000, 1000 + 31000, 5000), true);
  assert.strictEqual(R.wakeJump(0, 99999, 5000), false);
  assert.strictEqual(R.liveness({ lastEventAt: 1000, now: 2000 }), 'ok');
  assert.strictEqual(R.liveness({ lastEventAt: 1000, now: 20000 }), 'reopen');
  assert.strictEqual(R.liveness({ lastEventAt: 1000, now: 2000, woke: true }), 'reopen');
  assert.strictEqual(R.liveness({ lastEventAt: 1000, now: 2000, force: true }), 'reopen');
});

test('crew page: no floating Heresay pill; "App feedback" is our own item (sidebar and More tab) using Heresay\'s own attributes', () => {
  const fs = require('node:fs'), path = require('node:path');
  const dir = path.join(__dirname, '../../short-link/site/cohost');
  const idx = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  const tag = idx.match(/<script[^>]*heresay[^>]*>/)[0];
  assert.ok(/data-position="none"/.test(tag), tag);
  const js = fs.readFileSync(path.join(dir, 'cohost.js'), 'utf8');
  const items = js.match(/<button[^>]*data-heresay-open[^>]*>.*?<\/button>/g) || [];
  assert.strictEqual(items.length, 2, 'sidebar and More tab');
  for (const i of items) { assert.ok(i.includes('data-heresay-mark'), i); assert.ok(i.includes('App feedback'), i); }
});

test('hot switch: only a presenter card that is not standing by shows the live picture', () => {
  const st = { presenter: { connected: true } };
  assert.strictEqual(R.cardShowsLive({ isPresenter: true, onAir: true }), true);
  assert.strictEqual(R.cardShowsLive({ isPresenter: true, standby: false }), true);
  assert.strictEqual(R.cardShowsLive({ isPresenter: true, standby: true }), false);
  assert.strictEqual(R.cardShowsLive({ id: 'slide1' }), false);
  const sb = R.presenterThumb(st, { isPresenter: true, standby: true, thumb: 'presenter', thumbRev: 3 });
  assert.strictEqual(sb.has, false);
  assert.strictEqual(sb.label, 'Standby \u00B7 not in the recording');
  assert.strictEqual(R.presenterThumb(st, { isPresenter: true, thumb: 'presenter', thumbRev: 3 }).has, true);
  assert.strictEqual(R.cardSub({ isPresenter: true, standby: true }), 'Connected');
  assert.strictEqual(R.cardSub({ isPresenter: true }), 'Live from the presenter');
  assert.strictEqual(R.cardSub({ isPresenter: true, onAir: true }), 'Showing');
  assert.strictEqual(R.cardSub({ id: 's' }), 'Slide');
});

test('notes as sections: a note with an end says so, "ends" and "canEnd" follow the take clock, and the outbox bodies are end true/false', () => {
  const R = require('../../short-link/site/cohost/rules.js');
  const me = { id: 'u1' }, by = { id: 'u1', name: 'Ana', role: 'operator' };
  const rows = R.noteRows([{ id: 'a', by, text: 'x', at: 1, take: 65, takeEnd: 130 }, { id: 'b', by, text: 'y', at: 2, take: 70 }, { id: 'c', by, text: 'z', at: 3, take: null }], me, {});
  assert.deepEqual(rows.map((r) => [r.ends, r.canEnd]), [[true, false], [false, true], [false, false]]);
  assert.match(rows[0].takeText, /from 01:05 to 02:10 in the take/);
  assert.match(rows[1].takeText, /^at /);
  assert.deepEqual(R.noteChangeBody({ kind: 'noteEnd', cid: 'k' }), { cid: 'k', end: true });
  assert.deepEqual(R.noteChangeBody({ kind: 'noteEndClear', cid: 'k' }), { cid: 'k', end: false });
});

test('the crew page and the server agree on roles: same capabilities per role, same default (the server is the source of truth)', () => {
  for (const role of ['host', 'operator', 'moderator']) {
    assert.deepStrictEqual([...R.CAPS[role]].sort(), [...A.CAPS[role]].sort(), role + ' capabilities differ between site/cohost/rules.js and appsail/cohost-rules.js');
  }
  assert.deepStrictEqual(Object.keys(R.CAPS).sort(), Object.keys(A.CAPS).sort());
  assert.deepStrictEqual([...A.ROLES].sort(), ['moderator', 'operator']);
  assert.strictEqual(A.DEFAULT_ROLE, 'moderator');
  for (const unknown of [undefined, null, '', 'weird', 'cohost']) assert.strictEqual(R.roleOf(unknown), A.DEFAULT_ROLE, 'unknown role ' + String(unknown));
  for (const r of A.ROLES) assert.strictEqual(R.roleOf(r), r);
  // The owner's decision: moderators show questions and the join card; they never see the picture.
  for (const cap of ['questions', 'questionShow', 'joinCard', 'audience']) assert.ok(A.can('moderator', cap) && R.can('moderator', cap), cap);
  for (const cap of ['preview', 'levels', 'fullPreview', 'record']) assert.ok(!A.can('moderator', cap) && !R.can('moderator', cap), cap);
  // Every server action gate is a capability both sides know.
  for (const cap of new Set(Object.values(A.ACTION_CAP))) for (const role of ['host', 'operator', 'moderator']) assert.strictEqual(R.can(role, cap), A.can(role, cap), role + ' ' + cap);
});

test('L11 the owner\'s console: the link, the names and the seats (the owner is the host, not one more crew member)', () => {
  assert.strictEqual(R.consoleLink('#console=53069000530566407'), '53069000530566407');
  assert.strictEqual(R.consoleLink('#console=12;x'), null);
  assert.strictEqual(R.consoleLink('#123456'), null);
  const me = { id: 'o', name: 'Ada Lovelace', label: 'Ada Lovelace', role: 'operator', owner: true };
  const ana = { id: 'a', name: 'Ana', label: 'Ana', role: 'operator' };
  assert.strictEqual(R.ownerName(me, 'o'), 'You (from the web)');
  assert.strictEqual(R.ownerName(me, 'a'), 'Ada Lovelace (owner, from the web)');
  assert.deepStrictEqual(R.labelled([me, ana], 'a').map((c) => c.label), ['Ada Lovelace (owner, from the web)', 'Ana']);
  assert.deepStrictEqual(R.labelled([me, ana], 'o').map((c) => c.label), ['You (from the web)', 'Ana']);
  // two invited operators still fit when the owner is in; the owner does not use a seat
  const two = [me, ana, { id: 'b', role: 'operator' }];
  assert.strictEqual(R.seatsLeft(two, 'operator'), 0);
  assert.strictEqual(R.seatsLeft([me, ana], 'operator'), 1);
  assert.match(R.seatsText([me, ana]), /^Operators 1 of 2/);
  assert.strictEqual(R.invitedOnly(two).length, 2);
  // nobody messages the owner's console apart from the host: it is not a peer, and the owner has no "Host" to write to
  assert.deepStrictEqual(R.peerList('Ada', [me, ana], 'a').map((p) => p.id), ['host']);
  assert.deepStrictEqual(R.peerList('Ada', [me, ana], 'o').map((p) => p.id), ['a']);
  assert.match(R.byeMessage('removed', true).title, /web/);
  assert.match(R.byeMessage('removed', false).title, /removed/);
  assert.match(R.consoleRefusal(401, null), /Sign in/);
  assert.strictEqual(R.consoleRefusal(409, { error: 'This session is not live.' }), 'This session is not live.');
});

// ---- Sections on the crew page (docs/specs/sections.md SC5 to SC8)
test('section records: the highest version wins, a removal hides, a held one waits for the recording', () => {
  const rec = (id, ver, extra) => ({ kind: 'section', id, ver, seq: String(ver + 100), name: 'Opening', takeNo: 1, startMs: 0, endMs: null, source: 'auto', assignee: null, held: false, deleted: false, ...extra });
  let s = R.recStore();
  s = R.recIngest(s, rec('s1', 1)); s = R.recIngest(s, rec('s1', 2, { name: 'Asha', startMs: 5000 }));
  assert.strictEqual(R.recIngest(s, rec('s1', 1)), s, 'an older version changes nothing');
  assert.equal(R.sectionsList(s)[0].name, 'Asha');
  assert.deepEqual(R.sectionNow(s, 4000, true), null, 'before the section starts: no section');
  assert.deepEqual(R.sectionNow(s, 9000, true), { name: 'Asha', held: false, startMs: 5000 });
  assert.equal(R.sectionNow(s, 9000, false), null, 'not recording: nothing is "now"');
  s = R.recIngest(s, rec('s2', 1, { startMs: null, held: true, name: 'Ben' }));
  assert.deepEqual(R.sectionNow(s, 0, false), { name: 'Ben', held: true });
  assert.equal(R.SECTION_HELD, 'Starts when recording starts.');
  assert.equal(R.sectionPanel(s, 724000, true).line, 'Now: Asha \u00B7 from 0:05', 'now line carries the start');
  assert.deepEqual(R.sectionPanel(R.recStore(), 0, false), { enabled: true, line: 'No section yet.' }, 'before recording the button queues one (SC26)');
  assert.equal(R.sectionPanel(R.recStore(), 0, false, false).enabled, false, 'host lost or session ended: off');
  assert.equal(R.sectionPanel(s, 0, false).line, '\u201CBen\u201D \u00B7 Starts when recording starts.', 'a queued name shows as the web has always said it');
  assert.equal(R.canQueueSection({ host: 'live', recording: 'off' }, false), true);
  assert.equal(R.canQueueSection({ host: 'lost', recording: 'off' }, true), false);
  assert.equal(R.canQueueSection({ host: 'live', ended: true }, true), false);
  assert.equal(R.canQueueSection(null, true), true);
  assert.equal(R.sectionPanel(R.recStore(), 0, true).line, 'No section yet.');
  assert.equal(R.SECTION_BUTTON, 'Start new section');
  s = R.recIngest(s, rec('s1', 3, { deleted: true }));
  assert.equal(R.sectionsList(s).length, 1, 'a removed section is gone');
  assert.equal(R.recStore().notes && Object.keys(R.recIngest(R.recStore(), rec('x', 1)).notes).length, 0, 'sections never land among the notes');
});

test('sections: only operators and the host start one; the key is S outside text and with no modifier; the body is named and capped', () => {
  assert.equal(R.canSection('operator'), true); assert.equal(R.canSection('host'), true); assert.equal(R.canSection('moderator'), false);
  assert.equal(R.canSection(undefined), false);
  assert.equal(R.sectionKey('s', {}, false, 'operator'), true); assert.equal(R.sectionKey('S', {}, false, 'operator'), true);
  assert.equal(R.sectionKey('s', {}, true, 'operator'), false, 'typing');
  assert.equal(R.sectionKey('s', { meta: true }, false, 'operator'), false);
  assert.equal(R.sectionKey('s', {}, false, 'moderator'), false);
  const store = R.recStore();
  assert.deepEqual(R.sectionCall('c1', '  ', 0, store), { cid: 'c1', name: 'Section 1' });
  assert.deepEqual(R.sectionCall('c1', 'Q  &  A', 2, store), { cid: 'c1', name: 'Q & A', slot: 2 });
  assert.equal(R.sectionCall('c1', 'x'.repeat(90), 9, store).name.length, 60); assert.equal(R.sectionCall('c1', 'x', 9, store).slot, undefined);
  assert.deepEqual(R.sectionPresenters({ slideCards: [{ id: 'a', title: 'Asha screen', isPresenter: true, slot: 1 }, { id: 'b', title: 'Slide', isPresenter: false }] }), [{ name: 'Asha', slot: 1 }]);
  assert.ok(!R.CAPS.operator.includes('section'), 'the server’s caps list is the one the page mirrors; sections have their own check');
});

test('crew gate (crew-signin-only.md): live crew invites first, then the ones to come by time; presenter invites are not crew', () => {
  const list = [
    { id: '1', role: 'moderator', state: 'scheduled', plannedAt: 300 }, { id: '2', role: 'operator', state: 'live', plannedAt: 50 },
    { id: '3', role: 'operator', state: 'scheduled', plannedAt: 100 }, { id: '4', role: 'presenter', state: 'live', plannedAt: 10 }, null,
  ];
  const g = R.crewInvites(list);
  assert.deepStrictEqual(g.live.map((x) => x.id), ['2']);
  assert.deepStrictEqual(g.soon.map((x) => x.id), ['3', '1']);
  assert.strictEqual(g.presenter, true);
  assert.deepStrictEqual(R.crewInvites(undefined), { live: [], soon: [], presenter: false });
  assert.strictEqual(R.crewInvites([{ role: 'presenter', state: 'scheduled' }]).presenter, false);
  assert.deepStrictEqual([R.roleName('operator'), R.roleName('moderator'), R.roleName('presenter')], ['Operator', 'Moderator', 'Presenter']);
});

test('site standard: no page has the floating Heresay pill, and each has its own "App feedback" opener', () => {
  const fs = require('node:fs'), path = require('node:path');
  const site = path.join(__dirname, '../../short-link/site');
  const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).flatMap((e) => e.isDirectory() ? walk(path.join(d, e.name)) : [path.join(d, e.name)]);
  const files = walk(site);
  const pages = files.filter((f) => f.endsWith('.html') && /<script[^>]*heresay[^>]*sdk/.test(fs.readFileSync(f, 'utf8')));
  assert.ok(pages.length >= 13, 'found ' + pages.length);   // the Scheduled page is now a redirect (one-session)
  for (const f of pages) {
    const tag = fs.readFileSync(f, 'utf8').match(/<script[^>]*heresay[^>]*sdk[^>]*>/)[0];
    assert.ok(/data-position="none"/.test(tag), f + ': ' + tag);
    assert.ok(!/data-panel=/.test(tag), f + ': the panel stays centred');
    const dir = path.dirname(f);
    const own = files.filter((g) => path.dirname(g) === dir && /\.(html|js)$/.test(g)).concat(files.filter((g) => /[\\/](app[\\/]shell\.js|home[\\/]shell\.html)$/.test(g) && (dir === path.join(site, 'app') || dir.startsWith(path.join(site, 'app')) || dir === site)));
    assert.ok(own.some((g) => fs.readFileSync(g, 'utf8').includes('data-heresay-open')), f + ' needs a data-heresay-open item');
  }
});

test('I42/I43/I44 the Crew Invite: owner operator+moderator, operator moderator, moderator none; a presenter is never crew', () => {
  assert.deepStrictEqual(R.inviteRoles('operator', true), ['operator', 'moderator']);
  assert.deepStrictEqual(R.inviteRoles('operator', false), ['moderator']);
  assert.deepStrictEqual(R.inviteRoles('moderator', false), []);
  assert.deepStrictEqual(R.inviteRoles(undefined, false), []);
  assert.ok(!R.inviteRoles('operator', true).includes('presenter'));
  assert.strictEqual(R.presenterInviteAllowed(null, true), true);
  assert.strictEqual(R.presenterInviteAllowed('operator', false), true);
  assert.strictEqual(R.presenterInviteAllowed('moderator', false), false);
  assert.strictEqual(R.presenterInviteAllowed(undefined, false), false);
  // The dialog's one line under the role changes with the choice; the presenter has no choice.
  assert.strictEqual(R.inviteRoleHelp('operator'), 'Runs the show with you. Two at most.');
  assert.strictEqual(R.inviteRoleHelp('moderator'), 'Looks after questions and notes.');
  assert.match(R.inviteRoleHelp('presenter'), /not part of the crew/i);
  assert.strictEqual(R.inviteRoleHelp('nobody'), '');
  assert.strictEqual(R.inviteDefaultRole(['operator', 'moderator']), 'moderator');
  assert.strictEqual(R.inviteDefaultRole(['presenter']), 'presenter');
  assert.strictEqual(R.inviteDefaultRole([]), '');
  // The result after Send says whether the mail went.
  assert.deepStrictEqual(R.inviteResult({ email: 'a@b.c', mail: 'sent' }, true), { ok: true, text: 'Invite sent to a@b.c' });
  assert.strictEqual(R.inviteResult({ email: 'a@b.c', mail: 'failed' }, true).text, 'Invite added. Email not sent: the email did not go out');
  assert.strictEqual(R.inviteResult({ email: 'a@b.c', mail: 'needs_mail' }, true).ok, false);
  assert.match(R.inviteResult({ email: 'a@b.c', mail: 'none' }, false).text, /^Invite added\. Email not sent: you chose not to/);
  assert.match(R.inviteResult({ email: 'a@b.c' }, true).text, /not set up/);
  // Presenters are not crew: not counted, no seat; the presenter list keeps live invites only.
  const mixed = [{ id: 'a', role: 'operator' }, { id: 'b', role: 'presenter' }, { id: 'c', role: 'moderator' }, { id: 'o', owner: true, role: 'operator' }];
  assert.deepStrictEqual(R.invitedOnly(mixed).map((c) => c.id), ['a', 'c']);
  assert.strictEqual(R.seatsLeft(mixed, 'operator'), 1);
  assert.deepStrictEqual(R.presenterInvites([{ id: 1, role: 'presenter', state: 'pending' }, { id: 2, role: 'presenter', state: 'revoked' }, { id: 3, role: 'moderator', state: 'pending' }, { id: 4, role: 'presenter', state: 'joined' }]).map((i) => i.id), [1, 4]);
  assert.strictEqual(R.presenterInviteWords({ state: 'joined' }), 'Joined');
  assert.strictEqual(R.presenterInviteWords({ state: 'pending', mail: 'sent' }), 'Invited');
assert.match(R.inviteMailResult({ mail: 'sent', email: 'a@b.c' }, true), /Email sent to a@b\.c/);
  assert.match(R.inviteMailResult({ mail: 'failed', email: 'a@b.c' }, true), /did not go out/);
});

test('the invite dialog is the shared one: picker, a segmented role, plain labels, Cancel and Send invite (source check, I47)', () => {
  const fs = require('fs'), path = require('path');
  const site = path.join(__dirname, '../../short-link/site');
  const src = fs.readFileSync(path.join(site, 'cohost/cohost.js'), 'utf8');
  const i = src.indexOf('async function openInvite'), body = src.slice(i, src.indexOf('function openConfirm', i));
  assert.match(body, /GreenroomInviteUI\.inviteForm/);
  const ui = fs.readFileSync(path.join(site, 'shared/invite-ui.js'), 'utf8');
  assert.match(ui, /GreenroomPeopleField\.create/);
  assert.match(ui, /role: "radiogroup"/);
  assert.doesNotMatch(ui, /<select|"select"|>Email<|"Done"/);
  assert.match(ui, /"Cancel"/);
  assert.match(ui, /"Send invite"/);
  assert.match(ui, /"Email them the link"|Email them the link/);
  // a scheduled session builds the very same form, and both use the one session routes
  assert.match(fs.readFileSync(path.join(site, 'app/schedule.js'), 'utf8'), /IU\.inviteForm/);
  assert.match(src, /"\/api\/library\/sessions\/" \+ enc\(inviteSid\(\)\) \+ "\/invites"/);
  assert.match(src, /ownerOpen && ownerLib\) \|\| sessionId/, 'the console session id: the library row, or the one the join answered');
  assert.match(src, /r\.body\.session \|\| x\.session/);
});

test('crew gate: an invite to a live unscheduled session is found, for crew and for a presenter', () => {
  const x = { id: '1', session: '9', relation: 'invited', state: 'live', unscheduled: true, plannedAt: 1 };
  const crew = R.crewInvites([{ ...x, role: 'operator' }]);
  assert.deepStrictEqual([crew.live.length, crew.soon.length, crew.presenter], [1, 0, false]);
  assert.strictEqual(R.crewInvites([{ ...x, role: 'presenter' }]).presenter, true);
});

test('Start recording asks first: both buttons open the hold-to-confirm, nothing sends "record" straight away', () => {
  const src = require('node:fs').readFileSync(require('node:path').join(__dirname, '../../short-link/site/cohost/cohost.js'), 'utf8');
  assert.ok(src.includes('data-local="confirm" data-val="record"') && src.includes('{ local: "confirm", val: "record"'));
  assert.ok(!/act: "record"/.test(src));
  assert.equal((src.match(/send\("record"/g) || []).length, 1);
});
