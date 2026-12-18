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
  assert.strictEqual(R.presenterLink('205236'), 'https://greenroom.onslate.in/present/#205236');
  assert.strictEqual(R.presenterLink('205 236'), 'https://greenroom.onslate.in/present/#205236');
  assert.strictEqual(R.presenterLink('205236', 'https://greenroom.catalystappsail.in'), 'https://greenroom.catalystappsail.in/present/#205236');
  assert.strictEqual(R.presenterLink('205236', 'https://greenroom-50047860247.development.catalystappsail.in'), 'https://greenroom-50047860247.development.catalystappsail.in/present/#205236');
  assert.strictEqual(R.presenterLink('2052', 'https://greenroom.catalystappsail.in'), '');
  assert.strictEqual(R.presenterLink('2052'), ''); assert.strictEqual(R.presenterLink(null), '');
  assert.ok(R.presenterLink('205236').length <= 106, 'fits the QR encoder');
});

test('tiles: projector, join card, clear (only with a question up), note, Clip, Add a presenter; never slide steps', () => {
  const base = { recording: false, clip: { available: true, reason: null }, projector: { title: 'Projector', lit: false, enabled: true }, showJoinCard: false, presenter: {} };
  let t = R.tiles(base);
  assert.deepStrictEqual(t.tiles.map((x) => x.id), ['projector', 'joincard', 'note', 'clip', 'addslide', 'presenter']);
  assert.strictEqual(t.step, null);
  assert.strictEqual(t.tiles[0].on, false); assert.strictEqual(t.tiles[1].args.on, true);
  assert.strictEqual(t.tiles.find((x) => x.id === 'marker'), undefined, 'Add marker is gone');
  const clipTile = t.tiles.find((x) => x.id === 'clip');
  assert.deepStrictEqual([clipTile.title, clipTile.sub, clipTile.enabled, clipTile.local, clipTile.act], ['Clip', 'Save the last few minutes', true, 'clipSheet', undefined]);
  t = R.tiles(Object.assign({}, base, { recording: true, projector: { title: 'Projector', lit: true, enabled: true }, shownQuestion: { text: 'Why?' }, showJoinCard: true,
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
  const on = { connected: true, phase: "streaming", text: 'Priya\u2019s MacBook \u00B7 Presenting on the room screen' };
  assert.strictEqual(R.presenterWords({ presenter: on }), 'Priya\u2019s MacBook \u00B7 on the room screen');
  assert.ok(!/slide|\d\/\d/i.test(R.presenterWords({ presenter: Object.assign({ slide: { current: 4, count: 12 } }, on) })));
  assert.strictEqual(R.presenterWords({ presenter: {} }), 'Waiting for a presenter');
  assert.strictEqual(R.presenterWords({ presenter: { phase: 'waiting', connected: false } }), 'Waiting for a presenter');
  assert.strictEqual(R.presenterWords({ presenter: { knock: { id: 'k', label: 'Safari on MacBook' }, connected: false } }), 'Safari on MacBook wants to present');
});

test('presenterShort: the name and a dot state, never slide counts', () => {
  assert.deepStrictEqual(R.presenterShort({ presenter: { connected: true, phase: 'streaming', text: 'Priya\u2019s MacBook \u00B7 Presenting on the room screen' } }), { text: 'Priya\u2019s MacBook', state: 'live' });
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
  for (const t of ['record', 'togglePause', 'stopRecording', 'keepRecording', 'end', 'usePresentation', 'stopPresenting', 'clearQuestion', 'startFresh', 'toggleProjector', 'toggleSlideCamera', 'removePresenter']) {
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
  projector: { title: 'Projector', lit: false, enabled: true, help: '' }, pauseHelp: 'Pause recording',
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
  assert.strictEqual(R.notesBlock({ recording: false }), 'Start recording to add notes.');
  assert.strictEqual(R.notesBlock({ recording: false, saving: true }), 'Start recording to add notes.');
  assert.strictEqual(R.notesBlock(null), 'Start recording to add notes.');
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
  assert.ok(R.clipOk(5) && !R.clipOk(3) && !R.clipOk('2'));
  // the toast is the Mac's sentence when the ack carries one
  assert.strictEqual(R.clipDone({ ok: true, message: 'Clipped the last 2 min. It\u2019s in Recordings after the session.' }), 'Clipped the last 2 min. It\u2019s in Recordings after the session.');
  assert.strictEqual(R.clipDone({ ok: true }), R.CLIP_DONE);
  // two clip lengths are two different controls (so a tap on 1 min is not swallowed by a pending 2 min)
  assert.notStrictEqual(R.actionKey('clip', { minutes: 1 }), R.actionKey('clip', { minutes: 2 }));
});

test('clip is an action the server accepts for 1, 2 and 5 minutes only', () => {
  for (const m of [1, 2, 5]) {
    const v = A.validateAction(R.makeAction('clip', { minutes: m }, 3, 'i1'));
    assert.ok(v.ok, String(m));
    assert.deepStrictEqual(v.action, { id: 'i1', rev: 3, type: 'clip', minutes: m });
  }
  for (const bad of [0, 3, 10, -1, '2', 2.5, null, undefined, true, [2]]) assert.ok(!A.validateAction(R.makeAction('clip', { minutes: bad }, 1, 'i1')).ok, String(bad));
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
