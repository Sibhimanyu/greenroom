"use strict";
// What a presenter is told, and in what order (night 4, decided after the first-time walk).
const test = require("node:test"), assert = require("node:assert");
const fs = require("node:fs"), path = require("node:path");
const Rules = require("../../short-link/site/present/rules.js");
const { page, WAY_IN } = require("./presenter-world");

const go = async (ops, opts) => { const p = await page(7, opts); for (const op of ops) await p.run(op); return p; };
const view = (more) => Rules.roomShareView(Object.assign({ room: { shown: true }, projector: true }, more));
const SHELL = fs.readFileSync(path.join(__dirname, "../../short-link/site/present/shell.html"), "utf8");

test("while sharing: one line, and the logo sentence only while the card is really there", () => {
  assert.strictEqual(view({ card: true }).line, "Everyone in the room sees your screen. This page shows as the Greenroom logo.");
  assert.strictEqual(view({ card: false }).line, "Everyone in the room sees your screen.");
  assert.strictEqual(view({ card: true, standby: true }).line, "The host can show it to everyone. This page shows as the Greenroom logo.");
  assert.strictEqual(view({ card: true, lost: true }).line, Rules.LOST_LINE);
});
test("the big step comes first, the card line and the chat link under it", () => {
  const at = (id) => SHELL.indexOf('id="' + id + '"');
  assert.ok(at("bigCard") < at("cardLine") && at("cardLine") < at("chatWrap"));
});
test("the host's ending of a share says so; a removal keeps its own words", () => {
  assert.strictEqual(Rules.byeAction({ reason: "ended" }).message, "The host stopped your share.");
  assert.strictEqual(Rules.byeAction({ reason: "removed" }).message, "The host removed you from presenting.");
});
test("removed from presenting, then the room closes: they are told the room closed", async () => {
  const p = await go(WAY_IN);
  await p.run("removed"); await p.run("wait");
  assert.deepStrictEqual(p.up(), ["room"]);
  await p.run("closeQuietly"); await p.run("long"); await p.run("long");
  assert.deepStrictEqual(p.up(), ["endedScreen"]);
  assert.strictEqual(p.el("endedTitle").textContent, "The room closed. Thank you.");
});
test("Safari and Firefox are told before sharing; Chrome is not", () => {
  const line = "Chat and the audience screen need Ulaa, Chrome or Edge.";
  assert.ok(Rules.roomStep("name", false, "mac", true).small.endsWith(line));
  assert.ok(Rules.roomStep("again", false, "mac", true).small.endsWith(line));
  assert.ok(!Rules.roomStep("name", false, "mac", false).small.includes(line));
  assert.strictEqual(Rules.roomStep("waiting", false, "mac", true).small, "", "only where there is a Share press");
});
test("\u2026and the page says it in Safari", async () => {
  const p = await go([], { ua: "Mozilla/5.0 (Macintosh) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15" });
  assert.ok(p.el("roomSmall").textContent.endsWith("need Ulaa, Chrome or Edge."));
});
test("Share again after a stop is the main button", async () => {
  const p = await go(WAY_IN);
  await p.run("stop"); await p.run("wait");
  assert.strictEqual(p.el("stepBtn").classList.contains("again"), true);
});
