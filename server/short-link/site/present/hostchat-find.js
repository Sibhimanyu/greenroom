// Looking for this page's marks in a captured picture (hostchat.js): a whole search, or only near the places they were
// last. No decisions here: hostchat-rules.js has them.
"use strict";
(function (root) {
  const canvas = (w, h) => { const c = new OffscreenCanvas(w, h); return { c, x: c.getContext("2d", { willReadFrequently: false }) }; };

  function create(R, stats) {
    let small = null, atlas = null, half = null, unsized = 0;
    // the marks in a whole frame, then each looked at again at full size. Half size when the frame is big and the marks are
    // known to stay readable so (three pixels a module or more). Not known: half size, and about four times a second full size
    // too when that shows none (a wide screen at one pixel a point loses the marks by halving; doing it every time is dear).
    // s: capture pixels to a CSS pixel as last seen (0: not known).
    function whole(frame, W, H, s) {
      const half = W > 2000 && (!s || s * R.MARK.module >= 6);
      const first = scan(frame, W, H, half ? 2 : 1);
      return half && !s && !first.marks.length && unsized++ % 8 === 0 ? scan(frame, W, H, 1) : first;
    }
    function scan(frame, W, H, k) {
      const w = Math.round(W / k), h = Math.round(H / k);
      if (!small || small.c.width !== w || small.c.height !== h) { small = canvas(w, h); small.x.imageSmoothingEnabled = false; }
      small.x.drawImage(frame, 0, 0, w, h);
      const data = small.x.getImageData(0, 0, w, h).data, found = R.findMarks(data, w, { x: 0, y: 0, w, h }, 2);
      stats.search++;
      const up = found.map((m) => ({ x: m.x * k, y: m.y * k, m: m.m * k }));
      // px: the colour at a place of the frame, from the picture already read
      const px = (list) => { const out = new Uint8ClampedArray(list.length * 4); list.forEach(([x, y], i) => { const at = (Math.floor(y / k) * w + Math.floor(x / k)) * 4; out.set(data.subarray(at, at + 3), i * 4); }); return out; };
      return { marks: k === 1 || !up.length ? up : near(frame, W, H, up), data, w, h, px };
    }
    // near each place in `places`, at full size. One read back.
    function near(frame, W, H, places) {
      const size = places.map((m) => Math.min(256, Math.ceil(m.m * 16)));
      const aw = Math.max(size.reduce((a, b) => a + b, 0), 1), ah = Math.max(1, ...size);
      if (!atlas || atlas.c.width < aw || atlas.c.height < ah) atlas = canvas(aw, ah);
      const x = atlas.x;
      x.clearRect(0, 0, atlas.c.width, atlas.c.height);
      x.imageSmoothingEnabled = false;
      const parts = [];
      let at = 0;
      places.forEach((m, i) => {
        const n = size[i], sx = Math.max(0, Math.min(W - n, Math.round(m.x - n / 2))), sy = Math.max(0, Math.min(H - n, Math.round(m.y - n / 2)));
        x.drawImage(frame, sx, sy, n, n, at, 0, n, n);
        parts.push({ at, sx, sy, n }); at += n;
      });
      const data = x.getImageData(0, 0, atlas.c.width, ah).data, found = [];
      parts.forEach((p) => R.findMarks(data, atlas.c.width, { x: p.at, y: 0, w: p.n, h: p.n }, 1).forEach((m) => {
        const hit = { x: m.x - p.at + p.sx, y: m.y + p.sy, m: m.m };
        if (!found.some((f) => Math.abs(f.x - hit.x) < 3 * hit.m && Math.abs(f.y - hit.y) < 3 * hit.m)) found.push(hit);
      }));
      return found;
    }
    // The colour at a few places of the frame. The frame is drawn once and read once, at half size: a draw for each place
    // costs about a millisecond apiece, hundreds of them a third of a second.
    function pick(frame, W, H, list) {
      const w = Math.round(W / 2), h = Math.round(H / 2);
      if (!half || half.c.width !== w || half.c.height !== h) { half = canvas(w, h); half.x.imageSmoothingEnabled = false; }
      half.x.drawImage(frame, 0, 0, w, h);
      const data = half.x.getImageData(0, 0, w, h).data, out = new Uint8ClampedArray(list.length * 4);
      list.forEach(([x, y], i) => { const at = (Math.floor(y / 2) * w + Math.floor(x / 2)) * 4; out.set(data.subarray(at, at + 3), i * 4); });
      return out;
    }
    // only where the four were: null unless they are all still there
    function again(frame, W, H, places) {
      const marks = near(frame, W, H, places);
      return R.pageRect(marks, W, H) ? { marks, data: null, w: 0, h: 0, px: (list) => pick(frame, W, H, list) } : null;
    }
    return { whole, again };
  }

  root.GreenroomHostChatFind = { create };
})(typeof window !== "undefined" ? window : globalThis);   // the page, or the cover's worker
