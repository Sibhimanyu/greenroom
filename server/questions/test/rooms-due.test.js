// The control page draws only when something changes, so what changes with the clock alone has a timer of its own. A moment
// that passes while the page is still drawing must not be lost (site/rooms/control.js, later).
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const fs = require('node:fs'), path = require('node:path'), vm = require('node:vm');
const ROOMS = path.join(__dirname, '../../short-link/site/rooms');

// Anything the page asks of a node or a helper file, it gets: only what this test reads is made by hand.
function stub(own = {}) {
  const made = Object.assign({ contains: () => false, querySelector: () => null, querySelectorAll: () => [] }, own);
  return new Proxy(function () {}, {
    get: (_, k) => (k === Symbol.toPrimitive ? () => '' : k in made ? made[k] : (made[k] = stub())),
    set: (_, k, v) => { made[k] = v; return true; },
    apply: () => stub(),
  });
}

test('“Can’t reach the room” is still said when its moment passes while the page is drawing', async () => {
  let now = 1000000, slow = 0, timers = [], link = '';
  const listeners = {};
  const care = stub({ text: (node, words) => { if (node === parts.link) { link = words; now += slow; slow = 0; } }, door: () => null });
  const parts = stub();
  const window = {
    matchMedia: () => stub({ matches: false }),
    addEventListener: (name, fn) => { listeners[name] = fn; },
    RoomsCare: () => care, RoomsChatMedia: () => stub(), RoomsFeedback: () => stub(), RoomsAskBox: () => stub(), RoomsPatch: () => {},
    RoomsCard: Object.assign(() => stub(), { icon: () => stub(), crowd: () => stub() }),
    RoomsPanels: () => stub({ frame: () => parts, load: () => [] }),
    RoomsPicture: () => stub({ named: () => false, pic: () => '', here: () => false }),
    GrComposer: stub(), GrLoad: stub(),
    GreenroomSignin: { sure: (fn) => fn() },
    RoomsNet: { start: (run) => run(stub({ el: () => stub(), seat: async () => ({ status: 200, body: { cohostToken: 't', id: 'me', role: 'operator' } }), connect: () => stub({ close: () => {} }), chat: async () => ({ status: 0, body: {} }) }), null) },
  };
  const context = vm.createContext({
    window, location: { hash: '#r=1' }, navigator: { onLine: true },
    document: stub({ hidden: false, activeElement: null, getElementById: () => stub() }),
    Date: class extends Date { static now() { return now; } },
    setTimeout: (fn, ms) => { const t = { fn, at: now + ms }; timers.push(t); return t; },
    clearTimeout: (t) => { timers = timers.filter((x) => x !== t); },
    setInterval: () => 1, clearInterval: () => {}, requestAnimationFrame: () => 1,
  });
  window.window = window;
  for (const file of ['rules.js', 'rules-view.js', 'control.js']) vm.runInContext(fs.readFileSync(path.join(ROOMS, file), 'utf8'), context, { filename: file });
  const R = window.RoomsRules;
  await new Promise((r) => setImmediate(r));
  assert.strictEqual(link, '', 'a line just lost is not spoken of');

  now += R.DOWN_MS - 10;   // drawn just before the moment, and done just after it
  slow = 50;
  listeners.online();
  assert.strictEqual(link, '');
  assert.strictEqual(timers.length, 1, 'the moment still has its timer');
  const due = timers.shift(); now = Math.max(now, due.at); due.fn();
  assert.match(link, /Reconnecting/);
  assert.strictEqual(timers.length, 0, 'once said, nothing is left to wait for');
});
