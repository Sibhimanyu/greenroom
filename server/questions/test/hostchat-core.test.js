"use strict";
// The cover's engine (present/hostchat-core.js) on a clock of its own, with made-up pictures: in its worker the page takes the
// words off a moment after the worker says so, and until it says it has, nothing of the page may go as captured.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs"), path = require("node:path"), vm = require("node:vm");

function load() {
  const clock = { t: 1000 };
  const context = vm.createContext({ console, setTimeout: () => 0, clearTimeout: () => {}, performance: { now: () => clock.t, timeOrigin: 0 } });
  context.VideoFrame = class { constructor(src) { this.of = src.of || src; } clone() { return new context.VideoFrame(this); } close() {} };
  context.OffscreenCanvas = class { constructor(w, h) { this.width = w; this.height = h; } getContext() { return new Proxy({}, { get: () => () => {}, set: () => true }); } };
  for (const f of ["hostchat-rules.js", "hostchat-core.js"]) vm.runInContext(fs.readFileSync(path.join(__dirname, "../../short-link/site/present", f), "utf8"), context);
  // the page's four marks, or none, in a 1512 x 982 picture (one capture pixel to a CSS pixel)
  const R = context.GreenroomHostChatRules, c = R.MARK.centre, at = (x, y) => ({ x: 40 + x, y: 40 + y, m: R.MARK.module });
  const marks = [at(c, c), at(1000 - c, c), at(c, 700 - c), at(1000 - c, 700 - c)];
  const see = { marks, front: false };
  const found = () => ({ marks: see.marks, data: new Uint8ClampedArray(4), w: 1, h: 1, px: (l) => new Uint8ClampedArray(l.length * 4).fill(see.front ? 0 : 255) });
  context.GreenroomHostChatFind = { create: () => ({ whole: found, again: found }) };
  const written = [];
  const writer = { desiredSize: 1, write: (f) => { written.push(f.of.of || f.of); return Promise.resolve(); }, close: () => Promise.resolve() };
  const core = context.GreenroomHostChatCore.create({ R, writer, ask: () => {}, opts: {
    window: false, state: () => ({ hidden: false, focused: true, two: false, place: "1,1" }), free: () => false, recoloured: () => false, here: () => true,
    size: () => ({ w: 1000, h: 700 }), points: () => ({ w: 1000, h: 700, list: [[200, 200], [300, 300], [400, 400], [500, 500]] }), card: () => {},
    onState: () => {}, onFail: (why) => { throw new Error(why); },
  } });
  let n = 0;
  const picture = () => { clock.t += 33; const name = "screen" + ++n; core.take({ of: name, displayWidth: 1512, displayHeight: 982, timestamp: clock.t * 1000, close() {} }); return name; };
  const run = (ms) => { const names = []; for (const end = clock.t + ms; clock.t < end;) names.push(picture()); return names; };
  return { core, see, run, written };
}
const bare = (w, names) => w.written.filter((x) => names.includes(x)).length;

test("words taken off are counted as on until the page says so, then as long again as they take to leave the capture", () => {
  const w = load();
  w.run(1000);
  assert.strictEqual(w.core.words, true, "the card is on and the words are up");
  // something lies over the page: without the page's word the picture would go as captured after a moment
  w.see.front = true;
  w.core.unsaid(true);
  const before = w.run(2000);
  assert.strictEqual(w.core.words, false);
  assert.strictEqual(bare(w, before), 0, "nothing as captured while the page has not said");
  w.core.unsaid(false);
  const just = w.run(250);
  assert.strictEqual(bare(w, just), 0, "nor at once when it has");
  const after = w.run(500);
  assert.ok(bare(w, after) > 0, "then the picture goes as captured");
});

test("speed: pictures a second, and from capture to sent", () => {
  const w = load();
  w.run(990);
  const s = w.core.speed();
  assert.ok(s.frames >= 29 && s.captured > 25 && s.looked > 25 && s.sent > 25, JSON.stringify(s));
  assert.strictEqual(s.ms, 0);
  assert.strictEqual(w.core.speed().frames, 0);
});
