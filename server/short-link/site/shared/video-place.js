// Where a video was taken, blanked before it leaves the page: in an MP4 or MOV header the ©xyz and loci boxes and the
// com.apple.quicktime.location.* values become "free" boxes of zeros, so no size or offset changes and nothing is
// encoded again. A header that cannot be read is left as it is. The Mac's half is Store/RoomVideoPlace.swift.
"use strict";
(function (root) {
  const number = (b, at, length = 4) => { let n = 0; for (let i = 0; i < length; i += 1) n = n * 256 + b[at + i]; return n; };
  const word = (b, from, to) => String.fromCharCode(...b.subarray(from, to));

  // The boxes of one stretch, up to the first that cannot be read. `top`: a size of 0 means "to the end".
  function boxes(b, from, to, top) {
    const out = [];
    for (let at = from; to - at >= 8 && out.length < 10000;) {
      let size = number(b, at), head = 8;
      if (size === 1 && to - at >= 16) { size = number(b, at + 8, 8); head = 16; }
      else if (size === 0 && top) size = to - at;
      if (size < head || size > to - at) break;
      out.push({ start: at, body: at + head, end: at + size, type: word(b, at + 4, at + 8) });
      at += size;
    }
    return out;
  }
  function walk(b, from, to, depth, found) {
    if (depth >= 8) return;
    for (const box of boxes(b, from, to, depth === 0)) {
      if (box.type === "\u00a9xyz" || box.type === "loci") found.push(box);
      else if (/^(moov|trak|udta|mdia|minf)$/.test(box.type)) walk(b, box.body, box.end, depth + 1, found);
      else if (box.type === "meta") meta(b, box, found);
    }
  }
  function meta(b, box, found) {
    // QuickTime's starts with its boxes; MP4's has a version and flags first.
    const plain = box.end - box.body >= 8 && word(b, box.body + 4, box.body + 8) === "hdlr";
    const children = boxes(b, plain ? box.body : box.body + 4, box.end, false);
    // "keys": the names that the list's entries are numbered by.
    const places = new Set(), keys = children.find((c) => c.type === "keys");
    if (keys && keys.end - keys.body >= 8) {
      let at = keys.body + 8;
      for (let index = 1; index <= Math.min(number(b, keys.body + 4), 1000) && keys.end - at >= 8; index += 1) {
        const size = number(b, at);
        if (size < 8 || size > keys.end - at) break;
        if (word(b, at + 8, at + Math.min(size, 72)).startsWith("com.apple.quicktime.location")) places.add(index);
        at += size;
      }
    }
    const list = children.find((c) => c.type === "ilst");
    if (!list) return;
    for (const item of boxes(b, list.body, list.end, false)) {
      if (item.type === "\u00a9xyz" || places.has(number(b, item.start + 4))) found.push(item);
    }
  }

  // Blanks `bytes` (a Uint8Array) where it stands. True when something was.
  function blank(bytes) {
    const found = [];
    walk(bytes, 0, bytes.length, 0, found);
    for (const box of found) {
      bytes.set([0x66, 0x72, 0x65, 0x65], box.start + 4);   // "free"
      bytes.fill(0, box.body, box.end);
    }
    return found.length > 0;
  }

  if (typeof module !== "undefined" && module.exports) module.exports = { blank };
  else root.GreenroomVideoPlace = { blank };
})(this);
