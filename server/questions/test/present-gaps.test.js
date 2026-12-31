"use strict";
// The presenter page where it left a person stuck (plans/rooms/reports/n4-gaps-web.md, gaps 2, 3, 4, 5, 7, 8, 9 and 12).
const test = require("node:test");
const assert = require("node:assert");
const Rules = require("../../short-link/site/present/rules.js");
const { page, WAY_IN } = require("./presenter-world");

const go = async (ops, opts) => { const p = await page(7, opts); for (const op of ops) await p.run(op); return p; };
// does closing or reloading the tab ask first?
const asks = (p) => { let asked = false; p.window.fire("beforeunload", { preventDefault: () => { asked = true; } }); return asked; };

test("closing or reloading asks first only while a screen is shared or held", async () => {
  let p = await go([]);
  assert.strictEqual(asks(p), false, "nothing picked yet");
  p = await go(["name", "share", "wait"]);
  assert.strictEqual(asks(p), true, "held, waiting for the host");
  await p.run("leave");
  assert.strictEqual(asks(p), false, "they pressed Cancel");
  p = await go(WAY_IN);
  assert.strictEqual(asks(p), true, "live");
  await p.run("hostLost");
  assert.strictEqual(asks(p), true, "the host is away and the screen is kept");
  await p.run("close"); await p.run("wait");
  assert.strictEqual(asks(p), false, "the room is over");
  p = await go(WAY_IN); await p.run("stop");
  assert.strictEqual(asks(p), false, "they pressed Stop");
});

test("already let in and back after a reload: the page says the screen shows as soon as it is picked", async () => {
  let p = await go(["name", "share", "wait", "allow", "wait"]);
  p = await p.reload();
  assert.strictEqual(p.el("roomLine").textContent, "You\u2019re already let in. Your screen shows as soon as you pick it.");
  assert.strictEqual(p.el("roomSmall").textContent, "");
  p = await go(["name", "share", "wait"]);
  p = await p.reload();
  assert.strictEqual(p.el("roomLine").textContent, "Nothing is shown until the host lets you in.", "still waiting: as before");
});

test("a refusal too quick for anybody to have answered is the browser blocking the page; a Cancel stays quiet", () => {
  const no = { name: "NotAllowedError", message: "Permission denied" };
  const blocked = "Your browser is blocking screen sharing for this page. Allow it in the browser\u2019s settings for this site.";
  assert.strictEqual(Rules.roomPickerLine(no, "mac", 40), blocked);
  assert.strictEqual(Rules.roomPickerLine(no, "mac", 4000), "");
  assert.strictEqual(Rules.roomPickerLine(no, "mac"), "");
  assert.strictEqual(Rules.roomPickerLine({ name: "AbortError" }, "mac", 40), "");
});
test("\u2026and the page says so", async () => {
  const p = await go(["name"]);
  p.el("roomShare").click = p.el("roomShare").click.bind(p.el("roomShare"));
  await p.run("refuse"); await p.run("share"); await p.run("wait");
  assert.match(p.el("roomMsg").textContent, /blocking screen sharing/);
});

test("Screen Recording off: a Mac gets a press to the settings and is told to reopen; others get no link", async () => {
  assert.match(Rules.SCREEN_RECORDING_HELP, /Screen Recording, then quit and reopen your browser\.$/);
  for (const [ua, shown] of [["Mozilla/5.0 (Macintosh) Chrome/130 Safari/537.36", true], ["Mozilla/5.0 (Windows NT 10.0) Chrome/130 Safari/537.36", false]]) {
    const p = await go(["name"], { ua, shareError: { name: "NotAllowedError", message: "Permission denied by system" } });
    await p.run("share"); await p.run("wait");
    assert.strictEqual(p.el("roomSettings").hidden, !shown, ua);
    if (shown) assert.strictEqual(p.el("roomSettings").getAttribute("href"), "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture");
  }
});

test("their own internet gone: it says they are offline, not that the Mac cannot be reached", async () => {
  const p = await go(WAY_IN);
  p.window.navigator.onLine = false;
  await p.run("offline"); await p.run("chanClose"); await p.run("long"); await p.run("long");
  const said = p.el("chipText").textContent;
  assert.strictEqual(said, "You\u2019re offline. Reconnecting\u2026");
  p.window.navigator.onLine = true;
  await p.run("long");
  assert.doesNotMatch(p.el("chipText").textContent, /offline/);
});

test("the line under a refused pop-up names the way in that browser", () => {
  const bigOn = { can: true, want: true, allowed: true, second: true, whole: true, sharing: true, popups: true };
  const line = (browser) => Rules.bigMoment(Object.assign({ browser }, bigOn));
  for (const b of ["Chrome 140", "Ulaa 3", "Edge 140"]) {
    assert.match(line(b).note, /blocked pop-up icon.*address bar.*Always allow/, b);
    assert.strictEqual(line(b).noteIcon, true, b);
  }
  assert.strictEqual(line("Brave 1").note, "To skip this next time, allow pop-ups for this page.");
  assert.strictEqual(line("Brave 1").noteIcon, false);
  assert.strictEqual(Rules.bigMoment(Object.assign({ browser: "Chrome 140" }, bigOn, { popups: false })).note, "", "only after a real refusal");
});

test("Linux: the picker of its own is told about before the first press, not only on Share again", async () => {
  const linux = "Mozilla/5.0 (X11; Linux x86_64) Chrome/140 Safari/537.36";
  const p = await go([], { ua: linux });
  assert.strictEqual(p.el("roomSmall").textContent, "Nothing is shown until the host lets you in. " + Rules.SHARE_ONLY_LINUX);
  assert.strictEqual((await go([])).el("roomSmall").textContent, "Nothing is shown until the host lets you in.");
});

test("the step after plugging in names the audience screen, not \"it\"", () => {
  assert.strictEqual(Rules.bigMoment({ can: true, want: true, sharing: true, hint: true, second: false, platform: "mac" }).title, "Give the audience screen its own picture");
});
