'use strict';
// The hop device page's pure parts (server/short-link/site/hop/rules.js), run under node (docs/specs/stage-hop.md).
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs');
const path = require('node:path');
const Rules = require('../../short-link/site/hop/rules.js');
const { resolve } = require('../appsail/static-rules');

test('code: digits only, six at most, grouped for people; the link carries it after the #', () => {
  assert.strictEqual(Rules.cleanCode(' 483-920 x'), '483920');
  assert.strictEqual(Rules.cleanCode('48392012'), '483920');
  assert.strictEqual(Rules.cleanCode(null), '');
  assert.strictEqual(Rules.groupCode('483920'), '483 920');
  assert.strictEqual(Rules.groupCode('48'), '48');
  assert.ok(Rules.isCode('483920') && !Rules.isCode('48392') && !Rules.isCode('48392a'));
  assert.strictEqual(Rules.codeFromHash('#483920'), '483920');
  assert.strictEqual(Rules.codeFromHash('#483920&x=1'), '483920');
  assert.strictEqual(Rules.codeFromHash('#4839201'), '');
  assert.strictEqual(Rules.codeFromHash('#demo'), '');
  assert.strictEqual(Rules.codeFromHash(''), '');
});

test('demo: only on localhost, one named state each, anything else is no demo', () => {
  assert.strictEqual(Rules.demoMode('localhost', '#demo'), 'live');
  assert.strictEqual(Rules.demoMode('127.0.0.1', '#demo-reconnecting'), 'reconnecting');
  assert.strictEqual(Rules.demoMode('localhost', '#demo-taken'), 'taken');
  assert.strictEqual(Rules.demoMode('localhost', '#demo-nonsense'), '');
  assert.strictEqual(Rules.demoMode('greenroom.catalystappsail.in', '#demo'), '', 'production never runs it');
  assert.strictEqual(Rules.demoMode('localhost', '#483920'), '');
  for (const s of Rules.DEMO_STATES) assert.strictEqual(Rules.demoMode('localhost', '#demo-' + s), s);
});

test('reconnect: backoff doubles from half a second to five, the room-vanished grace is 90 s', () => {
  assert.deepStrictEqual([0, 1, 2, 3, 4, 9].map(Rules.backoff), [500, 1000, 2000, 4000, 5000, 5000]);
  assert.strictEqual(Rules.backoff(-3), 500);
  const until = 1000 + Rules.vanishGraceMs;
  assert.ok(Rules.vanishedStillWaiting(until, 50000) && !Rules.vanishedStillWaiting(until, until) && !Rules.vanishedStillWaiting(0, 5));
});

test('watchdog: no beat from the Mac for 7 seconds while up is a dead link; before the first beat there is nothing to judge', () => {
  assert.strictEqual(Rules.BEAT_EVERY_MS, 2000);
  assert.ok(!Rules.beatStale(0, 99999), 'no beat yet: the connect timeout judges that');
  assert.ok(!Rules.beatStale(10000, 16999));
  assert.ok(Rules.beatStale(10000, 17001));
  assert.ok(Rules.BEAT_DEAD_MS > Rules.BEAT_EVERY_MS * 3, 'two lost beats are not a dead link');
});

test('what shows: the stage while live or reconnecting, the veil words only while reconnecting, the button until full screen', () => {
  assert.ok(Rules.showsStage('live') && Rules.showsStage('reconnecting') && !Rules.showsStage('knock') && !Rules.showsStage('code'));
  assert.strictEqual(Rules.veilText('reconnecting'), 'Reconnecting…');
  assert.strictEqual(Rules.veilText('live'), '');
  assert.ok(Rules.fsButtonShown('live', false) && Rules.fsButtonShown('reconnecting', false));
  assert.ok(!Rules.fsButtonShown('live', true) && !Rules.fsButtonShown('knock', false));
});

test('cursor: never seen in full screen; hidden after a pause otherwise', () => {
  assert.ok(Rules.cursorHidden(true, 0));
  assert.ok(!Rules.cursorHidden(false, 100));
  assert.ok(Rules.cursorHidden(false, Rules.IDLE_HIDE_MS));
});

test('knock answers', () => {
  assert.strictEqual(Rules.knockView('pending').again, false);
  assert.match(Rules.knockView('declined').title, /didn’t let this device in/);
  assert.strictEqual(Rules.knockView('declined').again, true);
  assert.strictEqual(Rules.knockView('expired').again, true);
});

test('bye: each reason says plainly why, and none of them is a set-up screen', () => {
  assert.strictEqual(Rules.byeView('replaced').title, 'Another hop device took over');
  assert.strictEqual(Rules.byeView('removed').title, 'The host removed this device');
  assert.match(Rules.byeView('ended').title, /back on the host’s Mac/);
  assert.strictEqual(Rules.byeView('closed').title, 'The session ended');
  assert.match(Rules.byeView('rotated').title, /new session/);
  assert.match(Rules.byeView('gone').title, /no longer connected/);
  assert.match(Rules.byeView(undefined).title, /ended/);
  for (const r of ['replaced', 'removed', 'ended', 'closed', 'rotated', 'gone', undefined]) {
    const v = Rules.byeView(r);
    assert.ok(v.title && v.line && v.kind, 'every end has a title, a line and a kind');
  }
});

test('browser label: name, version, system; plain text of at most 40 characters', () => {
  const win = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  assert.strictEqual(Rules.browserLabel(win), 'Chrome 131 on Windows');
  assert.strictEqual(Rules.browserLabel(win + ' Edg/131.0.2903.51'), 'Edge 131 on Windows');
  assert.strictEqual(Rules.browserLabel('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.2 Safari/605.1.15'), 'Safari 17 on macOS');
  assert.strictEqual(Rules.browserLabel('Mozilla/5.0 (X11; Linux x86_64; rv:121.0) Gecko/20100101 Firefox/121.0'), 'Firefox 121 on Linux');
  assert.strictEqual(Rules.browserLabel(''), '');
  assert.ok(Rules.browserLabel('<b>' + 'x'.repeat(100)).length <= 40);
});

test('support: a desktop browser with WebRTC and video; a phone or an old browser is told so', () => {
  assert.ok(Rules.canHopHere({ hasRTC: true, hasVideo: true, mobile: false }));
  assert.ok(!Rules.canHopHere({ hasRTC: false, hasVideo: true, mobile: false }));
  assert.ok(!Rules.canHopHere({ hasRTC: true, hasVideo: true, mobile: true }));
  assert.ok(!Rules.canHopHere(null));
  assert.match(Rules.unsupportedLine, /laptop/);
});

test('kept token: only for the code it was made for', () => {
  const raw = JSON.stringify({ code: '483920', token: 'abc' });
  assert.strictEqual(Rules.keptToken(raw, '483920'), 'abc');
  assert.strictEqual(Rules.keptToken(raw, '111111'), '');
  assert.strictEqual(Rules.keptToken('junk', '483920'), '');
  assert.strictEqual(Rules.keptToken(null, '483920'), '');
  assert.strictEqual(Rules.keptToken(JSON.stringify({ code: '483920', token: '' }), '483920'), '');
});

test('codecs: H264 first, the rest keep their order', () => {
  const list = [{ mimeType: 'video/VP8' }, { mimeType: 'video/H264' }, { mimeType: 'video/VP9' }, { mimeType: 'video/h264' }];
  assert.deepStrictEqual(Rules.preferH264(list).map((c) => c.mimeType), ['video/H264', 'video/h264', 'video/VP8', 'video/VP9']);
  assert.deepStrictEqual(Rules.preferH264(null), []);
});

test('the site: /hop/ and its files are served, /hop gets the slash, and the pages exist with the files they load', () => {
  assert.deepStrictEqual(resolve('/hop/'), { file: 'hop/index.html', type: 'text/html; charset=utf-8' });
  assert.deepStrictEqual(resolve('/hop'), { redirect: '/hop/', status: 301 });
  assert.strictEqual(resolve('/hop/hop.js').file, 'hop/hop.js');
  const dir = path.join(__dirname, '..', '..', 'short-link', 'site', 'hop');
  for (const f of ['index.html', 'shell.html', 'hop.css', 'hop.js', 'rules.js']) assert.ok(fs.existsSync(path.join(dir, f)), f);
  const boot = fs.readFileSync(path.join(dir, 'index.html'), 'utf8');
  for (const f of ['/hop/shell.html', '/hop/hop.css', '/hop/rules.js', '/hop/hop.js', '/shared/api.js']) assert.ok(boot.includes(f), f);
  const shell = fs.readFileSync(path.join(dir, 'shell.html'), 'utf8');
  const js = fs.readFileSync(path.join(dir, 'hop.js'), 'utf8');
  for (const id of js.match(/\$\("([A-Za-z]+)"\)/g).map((m) => m.slice(3, -2))) assert.ok(shell.includes('id="' + id + '"'), 'shell.html has #' + id);
});

test('appsail-site.sh copies the whole site folder, so the hop folder goes with it', () => {
  const sh = fs.readFileSync(path.join(__dirname, '..', '..', '..', 'scripts', 'appsail-site.sh'), 'utf8');
  assert.match(sh, /rsync -a --delete .*"\$SRC" "\$DST"/);
  assert.match(sh, /SRC="\$ROOT\/server\/short-link\/site\/"/);
});

test('waiting for the picture: ask the Mac at 6 s and 10.5 s, reconnect at 15 s (H14)', () => {
  assert.strictEqual(Rules.pictureStep(0, 0), 'wait');
  assert.strictEqual(Rules.pictureStep(5999, 0), 'wait');
  assert.strictEqual(Rules.pictureStep(6000, 0), 'ask');
  assert.strictEqual(Rules.pictureStep(7000, 1), 'wait', 'asked once; the second ask is later');
  assert.strictEqual(Rules.pictureStep(10500, 1), 'ask');
  assert.strictEqual(Rules.pictureStep(12000, 2), 'wait', 'two asks are enough');
  assert.strictEqual(Rules.pictureStep(14999, 2), 'wait');
  assert.strictEqual(Rules.pictureStep(15000, 2), 'reconnect');
  assert.strictEqual(Rules.pictureStep(20000, 0), 'reconnect');
  assert.deepStrictEqual(JSON.parse(Rules.frameRequest), { type: 'frame' });
  assert.ok(/Connected/.test(Rules.connectedView.title) && /picture/.test(Rules.connectedView.title));
  assert.ok(/Connecting/.test(Rules.connectingView.title));
});

test('the console line says where the media stops (H14)', () => {
  assert.strictEqual(Rules.inboundSummary([]), null);
  assert.ok(/no video line/.test(Rules.pictureDiagnosis(null)));
  const entries = (o) => [{ id: 'RTCCodec_1', type: 'codec', mimeType: 'video/H264' }, Object.assign({ id: 'RTCInboundRTPVideoStream_1', type: 'inbound-rtp', kind: 'video', codecId: 'RTCCodec_1' }, o)];
  assert.ok(/no video packets/.test(Rules.pictureDiagnosis(Rules.inboundSummary(entries({})))));
  assert.ok(/key frame/.test(Rules.pictureDiagnosis(Rules.inboundSummary(entries({ packetsReceived: 40 })))));
  const nodecode = Rules.inboundSummary(entries({ packetsReceived: 40, framesReceived: 3 }));
  assert.strictEqual(nodecode.codec, 'video/H264');
  assert.ok(/none decoded/.test(Rules.pictureDiagnosis(nodecode)));
  const decoded = Rules.inboundSummary(entries({ packetsReceived: 40, framesReceived: 3, framesDecoded: 3, frameWidth: 1920, frameHeight: 1080 }));
  assert.strictEqual(decoded.width, 1920);
  assert.ok(/not played/.test(Rules.pictureDiagnosis(decoded)));
});

test('the stage is laid out (not display:none) while it waits, so the video can start (H14)', () => {
  const css = fs.readFileSync(path.join(__dirname, '../../short-link/site/hop/hop.css'), 'utf8');
  assert.ok(/#stage\[hidden\]\s*\{[^}]*display:\s*block !important/.test(css));
  assert.ok(/#stage\[hidden\]\s*\{[^}]*opacity:\s*0/.test(css));
});
