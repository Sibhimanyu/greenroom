"use strict";
// A slow computer (night-4): the card is kept by doing less, step by step, never by sending the page.
const test = require("node:test"), assert = require("node:assert");
const R = require("../../short-link/site/present/hostchat-rules.js");

// pictures of `ms` each, back to back, for `over` ms
function run(p, ms, over, t, whole) {
  for (const end = t + over; t < end; t += Math.max(ms, R.GAPS[p.level], 33)) p = R.pace(p, ms, whole !== false && (p.level === 0 || whole === true), t);
  return { p, t };
}

test("quick pictures: nothing changes", () => {
  assert.strictEqual(run(R.paceStart(), 15, 30000, 0).p.level, 0);
});
test("slow ones: a step at a time, down to 2 pictures a second", () => {
  let a = run(R.paceStart(), 90, 1500, 0); assert.strictEqual(a.p.level, 1);
  a = run(a.p, 90, 4000, a.t); assert.strictEqual(a.p.level, 3);
  a = run(a.p, 90, 30000, a.t); assert.strictEqual(a.p.level, 3, "90 ms still keeps up at 8 a second");
  a = run(a.p, 200, 10000, a.t); assert.strictEqual(a.p.level, 4);
  a = run(a.p, 400, 20000, a.t); assert.strictEqual(a.p.level, 5);
  assert.deepStrictEqual(R.GAPS.slice(-2), [250, 500]);
});
test("a computer that is always too slow is never given up: there is no such answer", () => {
  let a = run(R.paceStart(), 2000, 120000, 0);
  assert.strictEqual(a.p.level, R.GAPS.length - 1);
  assert.ok(!a.p.behind); assert.strictEqual(R.BEHIND_MS, undefined);
});
test("quick again: back up by itself, to the whole picture only when that is quick again", () => {
  let a = run(R.paceStart(), 90, 8000, 0);
  a = run(a.p, 5, 20000, a.t, false); assert.strictEqual(a.p.level, 1, "no whole picture was timed since: it stays looking near the marks");
  a = run(a.p, 10, 10000, a.t, true); assert.strictEqual(a.p.level, 0);
});
