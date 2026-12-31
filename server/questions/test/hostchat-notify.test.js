"use strict";
// Telling the presenter a message from the team has come (present/hostchat-notify.js): a notification with no words or names, asked
// for inside a press they make anyway, never where that press is for the browser; a count and dots without it.
const test = require("node:test");
const assert = require("node:assert");
const { page, WAY_IN } = require("./presenter-world");

// opts: permission ("default"), chat (the Mac says chat is on), ua, throws (Android), answer
async function room(opts = {}) {
  const log = [], shown = [];
  class Notification {
    constructor(title, o) { if (opts.throws) throw new TypeError("Illegal constructor"); Object.assign(this, o, { title, closed: false }); shown.push(this); }
    close() { this.closed = true; }
  }
  Notification.permission = opts.permission || "default";
  Notification.requestPermission = () => { log.push("notify"); Notification.permission = opts.answer || "granted"; return Promise.resolve(Notification.permission); };
  const screens = [{ isPrimary: true, isInternal: true, left: 0, top: 0, width: 1512, height: 982 }, { left: 1512, top: 0, width: 1920, height: 1080 }];
  const globals = { Notification, getScreenDetails: async () => { log.push("screens"); return { screens, currentScreen: screens[0], addEventListener() {} }; } };
  const p = await page(7, { globals, ua: opts.ua });
  for (const op of WAY_IN) await p.run(op);
  const c = p.w.peer().channels.control;
  const say = async (m) => { c.onmessage({ data: JSON.stringify(m) }); await p.w.advance(200); };
  let seq = 100, n = 0;
  const caps = (over) => say(Object.assign({ type: "caps", mode: "share", projector: false, seq: ++seq, room: { shown: true, recording: false }, chat: opts.chat !== false }, over));
  await caps();
  const line = (text) => say({ type: "chat", id: "line" + (++n) + "xxxxxxx", text: text || "Slow down a little", from: { name: "Priya", role: "Moderator" }, at: 1 });
  const hidden = () => { p.document.visibilityState = "hidden"; p.document.hidden = true; };
  const front = () => { p.document.visibilityState = "visible"; p.document.hidden = false; };
  const press = async (target) => { p.document.fire("click", { target: target || { closest: () => null } }); await p.w.advance(100); };
  const button = p.el("chatBtn");
  return { p, log, shown, Notification, caps, line, hidden, front, press, button, say, el: p.el };
}
const own = (id) => ({ closest: (list) => (list.split(",").includes("#" + id) ? {} : null) });

test("the notification says only that a message came: no words, no name, silent, one tag", async () => {
  const a = await room({ permission: "granted" });
  a.hidden();
  await a.line("The secret code is 4411");
  assert.strictEqual(a.shown.length, 1);
  const n = a.shown[0];
  assert.deepStrictEqual([n.title, n.body, n.tag, n.silent, n.renotify], ["Greenroom", "New message from the team", "greenroom-chat", true, true]);
  assert.ok(!JSON.stringify(n).includes("4411") && !JSON.stringify(n).includes("Priya"));
  assert.strictEqual(a.button.dataset.dot, "1");
  assert.match(a.button.textContent, /\(1\)/);
});

test("none while the page is in front, or for the Mac's earlier lines", async () => {
  const a = await room({ permission: "granted" });
  await a.line();
  assert.strictEqual(a.shown.length, 0);
  assert.strictEqual(a.button.dataset.dot, "1");
  a.hidden();
  await a.say({ type: "chat-log", lines: [{ id: "earlier0001", text: "hello", mine: false }] });
  assert.strictEqual(a.shown.length, 0);
});

test("reading the lines (nothing shared that holds the page): the notification closes and the dot goes", async () => {
  const a = await room({ permission: "granted" });
  a.hidden();
  await a.line();
  await a.p.run("screenBar"); a.front();
  a.button.click(); await a.p.w.advance(1500);
  assert.strictEqual(a.shown[0].closed, true);
  assert.strictEqual(a.button.dataset.dot, "");
  await a.line("another");
  assert.strictEqual(a.shown.length, 1);
});

test("the room ending closes it", async () => {
  const a = await room({ permission: "granted" });
  a.hidden();
  await a.line();
  await a.p.run("close"); await a.p.run("wait");
  assert.strictEqual(a.shown[0].closed, true);
});

test("the tab's icon has a dot while a shared screen hides the page's own, and goes back when read", async () => {
  const a = await room({ permission: "granted" });
  const link = a.p.document.querySelector('link[rel="icon"]');
  link.setAttribute("href", "/favicon.svg?v=2");
  await a.line();
  assert.strictEqual(link.getAttribute("href"), "/present/img/favicon-chat.svg");
  await a.p.run("screenBar");
  a.button.click(); await a.p.w.advance(1500);
  assert.strictEqual(link.getAttribute("href"), "/favicon.svg?v=2");
});

test("asked once, on the first press that needs nothing else from the browser", async () => {
  const a = await room();
  for (const id of ["stepBtn", "bigBtn", "chatBtn", "roomShare", "stage", "ctlBtn"]) await a.press(own(id));
  assert.deepStrictEqual(a.log, []);
  await a.press();
  await a.press();
  assert.deepStrictEqual(a.log, ["notify"]);
});

test("Allow screens: the screens are asked for first, then notifications, in the one press", async () => {
  const a = await room();
  a.p.window.screen.isExtended = true;
  await a.caps({ big: { want: true, ask: 1 } });
  assert.strictEqual(a.el("bigBtn").textContent, "Allow screens");
  a.el("bigBtn").click(); await a.p.w.advance(300);
  assert.deepStrictEqual(a.log.slice(0, 2), ["screens", "notify"]);
});

test("chat off (the everyday page): nothing is asked, shown or marked", async () => {
  const a = await room({ chat: false });
  await a.press();
  a.hidden();
  await a.line();
  assert.deepStrictEqual(a.log, []);
  assert.strictEqual(a.shown.length, 0);
});

test("refused: not asked again, and one line in the chat says how to turn it on", async () => {
  const a = await room({ permission: "denied" });
  await a.press();
  assert.deepStrictEqual(a.log, []);
  a.button.click(); await a.p.w.advance(1500);
  const words = (e) => [e.textContent].concat((e.children || []).map(words)).join(" ");
  assert.ok(words(a.p.document.body).includes("Notifications are off for this page."));
});

test("the notification opens the panel: no window of its own", async () => {
  const a = await room({ permission: "granted" });
  a.hidden();
  await a.line();
  a.shown[0].onclick(); await a.p.w.advance(500);
  assert.strictEqual(a.button.getAttribute("aria-expanded"), "true");
  assert.strictEqual(a.shown[0].closed, true);
});

test("no Notification that works (Android): quietly off, the count stays", async () => {
  const a = await room({ permission: "granted", throws: true });
  a.hidden();
  await a.line(); await a.line();
  assert.match(a.button.textContent, /\(2\)/);
  assert.strictEqual(a.p.w.errors.length, 0);
});

test("the question dismissed once: the panel offers to ask again, from a press of its own", async () => {
  const a = await room({ answer: "default" });
  await a.press();
  assert.deepStrictEqual(a.log, ["notify"]);
  await a.p.run("screenBar");
  a.button.click(); await a.p.w.advance(600);
  const all = (e) => [e].concat(...(e.children || []).map(all));
  const find = () => all(a.p.document.body).find((e) => e.textContent === "Turn on notifications");
  const offer = find();
  assert.ok(offer && !offer.hidden, "offered");
  a.Notification.requestPermission = () => { a.log.push("notify"); a.Notification.permission = "granted"; return Promise.resolve("granted"); };
  offer.click(); await a.p.w.advance(600);
  assert.deepStrictEqual(a.log, ["notify", "notify"]);
  assert.ok(find().hidden, "allowed: gone");
});
