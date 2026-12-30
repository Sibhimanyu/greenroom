"use strict";
// What the page tells the Mac about its logo card (present/hostchat-status.js): numbers and fixed words only, on a change, at most
// every 5 s, a summary at the end; and when the share has stood still long enough for the page to say so.
const test = require("node:test");
const assert = require("node:assert");

const root = {};
global.window = root;
require("../../short-link/site/present/hostchat-status.js");

function status() {
  let at = 0;
  const sent = [], paused = [];
  const s = root.GreenroomHostChatStatus.create({ now: () => at, send: (m) => sent.push(m), browser: () => "Chrome 140", screens: () => 1, size: () => ({ w: 1000, h: 700 }), paused: (on) => paused.push(on) });
  const frame = (t, phase, action, more) => { at = t; s.frame(Object.assign({ phase, action, marks: 4, w: 1512, h: 982 }, more)); };
  return { s, sent, paused, frame };
}

test("said when the card's state changes, at most one every 5 s, with numbers and fixed words only", () => {
  const a = status();
  a.frame(0, "found", "card");
  assert.strictEqual(a.sent.length, 1);
  assert.deepStrictEqual(a.sent[0], { type: "chat-ack", id: "page-status", status: { phase: "found", marks: 4, cap: "1512x982", win: "1000x700", screens: 1, held: 0, longest: 0, passes: {}, browser: "Chrome 140", summary: false } });
  a.frame(1000, "shown", "card"); a.frame(2000, "off", "pass");
  assert.strictEqual(a.sent.length, 1, "too soon");
  a.frame(5000, "off", "pass");
  assert.strictEqual(a.sent.length, 2);
  assert.deepStrictEqual([a.sent[1].status.phase, a.sent[1].status.passes], ["off", { off: 1 }]);
  a.frame(11000, "off", "pass");
  assert.strictEqual(a.sent.length, 2, "nothing changed");
});

test("a summary at the end: how long it was held and why the page went out as it was", () => {
  const a = status();
  a.frame(0, "clear", "hold"); a.frame(900, "clear", "pass", { marks: 0, unreadable: true });
  a.frame(1000, "found", "card"); a.frame(2000, "hold", "hold", { marks: 0 }); a.frame(4500, "gone", "pass", { marks: 0 });
  a.s.end();
  const last = a.sent[a.sent.length - 1].status;
  assert.deepStrictEqual([last.summary, last.longest, last.passes], [true, 2500, { unread: 1, gone: 1 }]);
  const n = a.sent.length;
  a.s.end();
  assert.strictEqual(a.sent.length, n, "once");
});

test("held over 3 s: the page is told to say the share is paused, until it goes on", () => {
  const a = status();
  a.frame(0, "shown", "card"); a.frame(100, "hold", "hold"); a.frame(3100, "hold", "hold");
  assert.deepStrictEqual(a.paused, []);
  a.frame(3200, "hold", "hold"); a.frame(8000, "hold", "hold");
  assert.deepStrictEqual(a.paused, [true]);
  a.frame(8100, "part", "card");
  assert.deepStrictEqual(a.paused, [true, false]);
  a.frame(8200, "hold", "hold"); a.frame(12000, "hold", "hold"); a.s.end();
  assert.deepStrictEqual(a.paused, [true, false, true, false]);
});

test("the card given up (an error): said at once, and in the summary", () => {
  const a = status();
  a.frame(0, "shown", "card");
  a.s.gaveUp("error TypeError"); assert.strictEqual(a.sent.length, 2); a.s.end();
  assert.deepStrictEqual(a.sent[a.sent.length - 1].status.passes, { "error TypeError": 1 });
});

test("how long the pictures took since the last time it was said: average, worst and the step, and a new step is said", () => {
  const a = status();
  a.frame(0, "shown", "card", { ms: 20, step: 0 });
  a.frame(100, "shown", "card", { ms: 40, step: 0 }); a.frame(5100, "shown", "card", { ms: 300, step: 1 });
  const s = a.sent[1].status;
  assert.deepStrictEqual([s.ms, s.worst, s.step], [170, 300, 1]);
});
