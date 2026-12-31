// /go/#<name>: a room's own link. What the page says, as data; no DOM, so it runs under node too. Written for old phones:
// no syntax newer than ES5.
"use strict";
(function (root) {
  var G = {};
  // The name in the address: "#book-reading", however it was typed or pasted.
  G.name = function (hash) {
    var h = String(hash || "").replace(/^#/, "").replace(/\/+$/, "").toLowerCase();
    return /^[a-z0-9-]{3,40}$/.test(h) && /[a-z]/.test(h) ? h : "";
  };
  // s: {state: "looking" | "unknown" | "shut" | "open", title}
  G.view = function (s) {
    var title = s.title || "This room";
    if (s.state === "unknown") return { title: "We don\u2019t know this link", line: "Check the address, or ask whoever sent it.", join: false, picture: "empty-chair" };
    if (s.state === "shut") return { title: title + " isn\u2019t open", line: "Keep this page open. The Join button shows here by itself.", join: false, picture: "coffee-break" };
    if (s.state === "open") return { title: title, line: "The room is open.", join: true, picture: "small-meeting" };
    return { title: "", line: "Looking for the room\u2026", join: false, picture: "" };
  };
  // How long until the next look, in ms: spread out, so a whole class does not ask at once.
  G.wait = function (status, random) { return (status === 429 ? 30000 : 8000) + Math.floor(random * 4000); };
  // Only a web address is ever followed.
  G.address = function (url) { return /^https:\/\/[^\s]+$/i.test(String(url || "")) ? String(url) : ""; };
  if (typeof module !== "undefined" && module.exports) module.exports = G; else root.GoRules = G;
})(this);
