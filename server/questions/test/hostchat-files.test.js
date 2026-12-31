// Pictures and videos in the presenter's chat with the team (day-28-chat-media.md): the rules and the pieces, no browser.
"use strict";
const test = require("node:test");
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");
const F = require("../../short-link/site/present/hostchat-files.js");
const R = require("../../short-link/site/present/hostchat-rules.js");

const bytes = (s, more) => Uint8Array.from([...s].map((c) => c.charCodeAt(0)).concat(Array(more || 0).fill(7)));
const PNG = "\x89PNG\r\n\x1A\n";

test("the first bytes say what a file is; its name never does", () => {
  const type = (s) => { const t = F.sniff(bytes(s, 16)); return t ? t.kind + " " + t.type : null; };
  assert.strictEqual(type(PNG), "picture image/png");
  assert.strictEqual(type("\xFF\xD8\xFF\xE0"), "picture image/jpeg");
  assert.strictEqual(type("GIF89a"), "picture image/gif");
  assert.strictEqual(type("RIFF\x00\x00\x00\x00WEBPVP8 "), "picture image/webp");
  assert.strictEqual(type("\x00\x00\x00\x18ftypheic"), "picture image/heic");
  assert.strictEqual(type("\x00\x00\x00\x18ftypisom"), "video video/mp4");
  assert.strictEqual(type("\x00\x00\x00\x14ftypqt  "), "video video/quicktime");
  assert.strictEqual(type("\x1A\x45\xDF\xA3"), "video video/webm");
  for (const no of ["<svg xmlns=", "<!doctype html>", "%PDF-1.7", "\x00\x00\x00\x18ftypavif", "hello"]) assert.strictEqual(type(no), null, no);
});

test("too large is said with the limit, and names are cleaned", () => {
  assert.strictEqual(F.refusal("picture", F.PICTURE_MAX), "");
  assert.match(F.refusal("picture", F.PICTURE_MAX + 1), /up to 20 MB/);
  assert.strictEqual(F.refusal("video", F.VIDEO_MAX), "");
  assert.match(F.refusal("video", F.VIDEO_MAX + 1), /up to 50 MB/);
  assert.ok(F.refusal("file", 10));
  assert.strictEqual(F.cleanName("../../etc/pa\u202eg.png"), "pag.png");
  assert.strictEqual(F.cleanName("C:\\a\\b\\c.mov"), "c.mov");
  assert.strictEqual(F.cleanName(".."), "file");
  assert.strictEqual(F.said("Maya", "video"), "Maya sent a video");
});

// Two ends of a data channel that hand over what is sent, a moment later.
function wire() {
  const end = () => ({ readyState: "open", bufferedAmount: 0, most: 0, got: [], addEventListener() {}, removeEventListener() {} });
  const a = end(), b = end();
  a.send = (d) => { a.got.push(d); setImmediate(() => b.on(d)); };
  b.send = (d) => { b.got.push(d); setImmediate(() => a.on(d)); };
  return [a, b];
}
function side(channel) {
  const seen = { states: [], arriving: [], arrived: [], dropped: [] };
  const pipe = F.pipe({ state: (id, p) => seen.states.push([id, p]), arriving: (h) => seen.arriving.push(h),
    arrived: (head, blob, what) => seen.arrived.push({ head, blob, what }), dropped: (id) => seen.dropped.push(id) });
  channel.on = (d) => pipe.heard(d);
  pipe.use(channel);
  return { pipe, seen, last: () => Object.assign({}, ...seen.states.map((s) => s[1])) };
}
const until = async (ok) => { for (let i = 0; i < 400 && !ok(); i++) await new Promise((r) => setTimeout(r, 5)); assert.ok(ok()); };
const file = (head, n) => { const data = bytes(head, n); const blob = new Blob([data]); return { id: "f1", name: "a.png", type: "image/png", bytes: blob.size, w: 3, h: 2, s: 0, blob }; };

test("a picture crosses in 16 KB pieces and is confirmed", async () => {
  const [a, b] = wire(), from = side(a), to = side(b);
  from.pipe.send({ id: "l1", text: "look", at: 5 }, file(PNG, 100000));
  await until(() => from.last().state === "sent");
  const got = to.seen.arrived[0];
  assert.strictEqual(got.blob.size, 100008);
  assert.deepStrictEqual(got.what, { kind: "picture", type: "image/png" });
  assert.strictEqual(got.head.chat.text, "look");
  assert.ok(a.got.filter((d) => typeof d !== "string").every((d) => d.byteLength <= F.PIECE));
  assert.deepStrictEqual(a.got.filter((d) => typeof d === "string").map((d) => JSON.parse(d).type), ["file", "file-end"]);
});

test("what is not a picture or video arrives as a file only, never drawn", async () => {
  const [a, b] = wire(), from = side(a), to = side(b);
  from.pipe.send({ id: "l1", text: "", at: 5 }, file("<svg onload=x>", 10));
  await until(() => from.last().state === "sent");
  assert.deepStrictEqual(to.seen.arrived[0].what, { kind: "file", type: "application/octet-stream" });
});

test("cancel stops it at both ends, and the next one still goes", async () => {
  const [a, b] = wire(), from = side(a), to = side(b);
  a.bufferedAmount = 1e9;   // nothing but the first words gets out yet
  from.pipe.send({ id: "l1", text: "", at: 1 }, file(PNG, 2000000));
  from.pipe.send({ id: "l2", text: "", at: 2 }, Object.assign(file(PNG, 10), { id: "f2" }));
  await until(() => to.seen.arriving.length === 1);
  from.pipe.cancel("l1");
  a.bufferedAmount = 0;
  await until(() => to.seen.arrived.length === 1);
  assert.deepStrictEqual(to.seen.dropped, ["l1"]);
  assert.strictEqual(to.seen.arrived[0].head.chat.id, "l2");
});

test("the link going says not sent; more bytes than said are refused", async () => {
  const [a, b] = wire(), from = side(a), to = side(b);
  a.bufferedAmount = 1e9;
  from.pipe.send({ id: "l1", text: "", at: 1 }, file(PNG, 500000));
  await until(() => to.seen.arriving.length === 1);
  from.pipe.use(null);
  assert.strictEqual(from.last().state, "failed");
  to.pipe.heard(JSON.stringify({ type: "file", id: "x", bytes: 4, chat: { id: "c" } }));
  to.pipe.heard(new ArrayBuffer(5));
  assert.deepStrictEqual(to.seen.dropped, ["l1", "c"]);
  assert.strictEqual(F.readHeader({ type: "file", id: "x", bytes: F.VIDEO_MAX + 1, chat: { id: "c" } }), null);
});

test("a file sent as a reply keeps its quote", () => {
  const head = F.readHeader({ type: "file", id: "a", bytes: 4, chat: { id: "c", reply: { name: "Maya", text: "which one?" } } });
  assert.deepStrictEqual(head.chat.quote, { name: "Maya", text: "which one?" });
  assert.strictEqual(R.filed({ id: "c", mine: false, text: "", at: 1, quote: head.chat.quote, file: {} }).quote.text, "which one?");
});

test("after a reload a line that held a file says so, and one still in memory is kept", () => {
  const log = { lines: [{ id: "a", mine: false, text: "", at: 1, gone: "picture" }, { id: "b", mine: true, text: "see", at: 2, gone: "video" }] };
  const fresh = R.log([], log);
  assert.deepStrictEqual(fresh.map((l) => [l.text, l.file.kind, l.file.gone]), [["", "picture", true], ["see", "video", true]]);
  assert.strictEqual(F.goneWords(fresh[0].file.kind), "Picture no longer here");
  const mine = [R.filed({ id: "a", mine: false, text: "", at: 1, state: "got", file: { kind: "picture", url: "blob:x" } })];
  assert.strictEqual(R.log(mine, log)[0].file.url, "blob:x");
});

test("nothing of a file is written anywhere", () => {
  for (const name of ["hostchat-files.js", "hostchat-media.js"]) {
    const src = fs.readFileSync(path.join(__dirname, "../../short-link/site/present", name), "utf8");
    assert.doesNotMatch(src, /localStorage|sessionStorage|indexedDB|caches\.|serviceWorker|fetch\(|XMLHttpRequest/, name);
  }
});
