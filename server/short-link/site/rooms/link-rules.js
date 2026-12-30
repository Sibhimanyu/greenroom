// The "Room link" part of the setup page: its words, and what typed text becomes. No DOM and no network, so it runs under
// node too. The same transform as the Mac's and the service's (server/questions/test/room-names.json).
"use strict";
(function (root) {
  const L = {};
  // As the field shows it while typing: a "-" at the end stays, so the next word can follow. A long one is not cut.
  L.typed = (text) => String(text == null ? "" : text).normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase()
    .replace(/['\u2019]/g, "").replace(/[^a-z0-9]+/g, "-").replace(/^-/, "");
  L.name = (text) => L.typed(text).replace(/-$/, "");
  L.shown = (base) => String(base || "").replace(/^https?:\/\//, "");
  // What this room has: the one it gives out now, and its older ones that still work.
  L.mine = (names, room) => {
    const all = (Array.isArray(names) ? names : []).filter((n) => n && n.room === room);
    return { current: (all.find((n) => n.current) || { name: "" }).name, older: all.filter((n) => !n.current).map((n) => n.name) };
  };
  const WHY = { taken: "Taken", reserved: "Kept for Greenroom", short: "At least 3 letters", long: "40 letters at most", letters: "Add a letter" };
  // The words beside the address, from the check's answer.
  L.answer = (a) => (a.free ? { text: a.from ? "Another room of yours has it. It moves here." : "Free", tone: "ok" } : { text: WHY[a.why] || "Not free", tone: "bad" });
  // The service says why in words; ours are for when it can't be reached.
  L.failed = (status, body) => (body && body.message ? body.message : status === 0 ? "Can\u2019t reach Greenroom. Try again." : "That did not work. Try again.");
  L.WORDS = { title: "Short link", hint: "Easy to say and type, and the same every time this room opens.", older: "Also works",
    create: "Create short link", change: "Change short link", copy: "Copy", copied: "Copied", remove: "Remove link", wait: "Looking\u2026" };
  L.removing = (address) => ({ title: "Remove " + address + "?", text: "It stops working at once, and anyone else can take the name.", presses: [{ words: "Remove link", kind: "destructive" }, { words: "Cancel", kind: "wayOut" }] });
  if (typeof module !== "undefined" && module.exports) module.exports = L; else root.RoomsLinkRules = L;
})(this);
