// A whole screen shared in a room with chat: the covered picture is what goes out, chat open or closed, whatever changes. A small fake page; no browser.
"use strict";
const test = require("node:test");
const assert = require("node:assert");
const path = require("node:path");
const fs = require("node:fs");
const vm = require("node:vm");

const PRESENT = path.join(__dirname, "../../short-link/site/present");

function element() {
  const listeners = {};
  const e = {
    dataset: {}, style: {}, classList: { add() {} }, children: [], textContent: "", value: "", listeners,
    appendChild(c) { e.children.push(c); return c; }, append(...c) { e.children.push(...c); },
    setAttribute() {}, insertBefore(c) { e.children.push(c); return c; }, addEventListener(n, f) { listeners[n] = f; }, remove() {}, focus() {},
  };
  return e;
}
const doc = () => ({ createElement: element, querySelector: () => null, head: element(), body: element(), hasFocus: () => true, documentElement: element(), title: "", addEventListener() {} });
const track = (surface) => ({ readyState: "live", getSettings: () => ({ displaySurface: surface }), clone() { return track(surface); }, stop() {}, addEventListener() {} });

function page(without) {
  const window = {
    document: doc(), location: { href: "https://example.test/present/" }, screen: { width: 1512, height: 982 },
    sessionStorage: { getItem: () => "", setItem() {}, removeItem() {} },
    MediaStreamTrackProcessor: class { constructor() { this.readable = { getReader: () => ({ read: () => new Promise(() => {}), cancel: () => Promise.resolve() }) }; } },
    MediaStreamTrackGenerator: class { constructor() { const t = track("monitor"); t.writable = { getWriter: () => ({ desiredSize: 1, write: () => Promise.resolve(), close: () => Promise.resolve() }) }; return t; } },
    VideoFrame: class {}, OffscreenCanvas: class {},
  };
  if (without) delete window[without];
  const context = vm.createContext({ window, performance, setTimeout, clearTimeout, setInterval: (f, ms) => setInterval(f, ms).unref(), clearInterval, console: { info() {} }, URL, Blob });
  for (const file of ["hostchat-rules.js", "hostchat-files.js", "hostchat-media.js", "hostchat-find.js", "hostchat-core.js", "hostchat-panel.js", "hostchat-look.js", "hostchat.js"]) vm.runInContext(fs.readFileSync(path.join(PRESENT, file), "utf8"), context);
  const button = element();
  let shared = null, sent = null;
  const chat = window.GreenroomHostChat.create({ button, send: () => true, onChange: () => { if (shared) sent = chat.cover(shared); return Promise.resolve(); } });
  chat.caps({ chat: true });
  return {
    chat,
    document: window.document,
    press: () => button.listeners.click(),
    share: (t) => { shared = t; sent = chat.cover(t); return sent; },
    sent: () => sent,
    settle: () => new Promise((ok) => setTimeout(ok, 20)),
  };
}

test("a screen shared with the panel open is covered", async () => {
  const p = page(), screen = track("monitor");
  p.press();
  p.share(screen);
  await p.settle();
  assert.strictEqual(p.chat.state().covering, true);
  assert.notStrictEqual(p.sent(), screen, "the raw screen is not what goes out");
  p.chat.close();
});

test("chat closed or open, and another screen picked: no screen goes out raw; a tab goes as it is", async () => {
  const p = page(), first = track("monitor"), second = track("monitor"), tab = track("browser");
  assert.notStrictEqual(p.share(first), first, "covered with the chat closed");
  p.press();
  await p.settle();
  assert.notStrictEqual(p.sent(), first);
  p.share(second);
  await p.settle();
  assert.notStrictEqual(p.sent(), second, "the raw screen is not what goes out");
  assert.strictEqual(p.share(tab), tab, "another tab cannot hold this page");
  assert.strictEqual(p.chat.state().shows, true);
  p.chat.close();
});

test("a browser that cannot cover: no words over a shared screen", async () => {
  const p = page("MediaStreamTrackGenerator");
  p.share(track("monitor"));
  p.press();
  assert.strictEqual(p.chat.state().open, true);
  const said = (e) => [e.textContent || ""].concat(...(e.children || []).map(said));
  assert.ok(said(p.document.body).includes("To chat while you share, use Ulaa, Chrome or Edge."), "why, and where it works");
  p.chat.close();
});
