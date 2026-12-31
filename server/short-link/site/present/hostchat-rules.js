// The presenter's chat with the team (plans/rooms/briefs/day-27-host-chat.md, Part C): every decision, no page and no browser.
// hostchat.js moves pixels and elements; this says what the lines are, where this page is in a captured picture, what goes out
// of it, and whether words may be drawn (day-27-chat-in-tab.md).
"use strict";
(function (root) {
  const R = {};
  R.MAX_TEXT = 2000;
  R.ACK_MS = 5000;
  R.KEEP = 200;

  // ---------- the lines
  R.cleanText = function (t) {
    if (typeof t !== "string") return "";
    const s = t.replace(/\r\n?/g, "\n").trim();
    return s.length >= 1 && s.length <= R.MAX_TEXT ? s : "";
  };
  R.newId = () => "p" + Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  R.ROLES = { host: "Host", moderator: "Moderator", operator: "Operator" };
  // "Maya, Moderator". An unknown or missing role: the name only. No name at all: "Team".
  R.writer = function (from) {
    const name = from && typeof from.name === "string" ? from.name.trim().slice(0, 80) : "";
    if (!name) return "Team";
    const role = from && R.ROLES.hasOwnProperty(from.role) ? R.ROLES[from.role] : "";
    return role ? name + ", " + role : name;
  };
  const line = (id, mine, text, at, from, state) => ({ id, mine, text, at: Number(at) || 0, who: mine ? "" : R.writer(from), state });
  const goodId = (id) => typeof id === "string" && id.length > 0 && id.length <= 80;
  R.add = function (lines, l) {
    if (lines.some((x) => x.id === l.id)) return { lines, added: false };
    return { lines: lines.concat([l]).slice(-R.KEEP), added: true };
  };
  // A line from the Mac. `ack` is sent for every good one, the second time too; `added` only the first time.
  R.incoming = function (lines, m, now) {
    const text = m && R.cleanText(m.text);
    if (!m || !goodId(m.id) || !text) return { lines, added: false, ack: null };
    const out = R.add(lines, line(m.id, false, text, m.at || now, m.from, "got"));
    return { lines: out.lines, added: out.added, ack: { type: "chat-ack", id: m.id } };
  };
  R.outgoing = (id, text, now) => line(id, true, text, now, null, "sending");
  R.wire = (l) => ({ type: "chat", id: l.id, text: l.text, at: l.at });
  // A line that holds a picture or video: its words may be empty. `file` stays in this page's memory (hostchat-media.js).
  R.filed = (l) => Object.assign(line(l.id, l.mine, l.text, l.at, l.from, l.state), { file: l.file }, l.quote ? { quote: l.quote } : null);
  R.setState = (lines, id, state) => lines.map((l) => (l.id === id && l.mine && l.state !== "sent" ? Object.assign({}, l, { state }) : l));
  // After a reload: the Mac's last lines. Mine that the Mac does not have yet stay.
  // `gone`: the line held a file, which is never kept: only a page that had it still has it.
  R.GONE = ["picture", "video", "file"];
  R.log = function (lines, m) {
    let out = [];
    ((m && Array.isArray(m.lines)) ? m.lines.slice(-50) : []).forEach((x) => {
      if (!x || !goodId(x.id)) return;
      const had = lines.find((l) => l.id === x.id && l.file), gone = R.GONE.includes(x.gone) ? x.gone : "";
      const text = R.cleanText(x.text);
      if (!text && !had && !gone) return;
      const l = line(x.id, x.mine === true, text, x.at, x.from, x.mine === true ? "sent" : "got");
      if (had) { l.file = had.file; if (had.quote) l.quote = had.quote; } else if (gone) l.file = { kind: gone, gone: true };
      out = R.add(out, l).lines;
    });
    lines.forEach((l) => { if ((l.mine && l.state !== "sent") || l.file) out = R.add(out, l).lines; });
    return out.sort((a, b) => a.at - b.at);
  };
  R.title = (title, unread) => (unread > 0 ? "(" + unread + ") " : "") + String(title).replace(/^\(\d+\) /, "");

  // ---------- the mark: a 5 x 5 square of modules, deep green / honey / deep green, in all four corners of this page.
  // Inset: a window on a Mac has round lower corners, and what lies right in the corner is cut off (seen on a real share, 27 Dec).
  R.MARK = { module: 3, inset: 8, deep: "#00401C", honey: "#EBC183" };
  R.MARK.size = R.MARK.module * 5;
  R.MARK.centre = R.MARK.inset + R.MARK.size / 2;   // from the page's corner, CSS px
  R.EDGE = 1;   // the card goes this much past the page's edge, CSS px: rounding, and colour smeared by the capture
  // 1 deep, 2 honey, 0 anything else. Wide enough for capture colour conversion and scaled edges.
  R.classify = function (r, g, b) {
    const y = (r * 3 + g * 6 + b) / 10;
    if (y < 122) return g - r >= 8 && g >= b ? 1 : 0;
    return y <= 225 && r - b >= 50 && r >= g ? 2 : 0;
  };
  const fits = (len, u) => len >= u * 0.5 && len <= u * 1.6;
  // The colour runs along a line of pixels: [[class, start, length]]. Video capture keeps colour at half the resolution, so where
  // deep green meets honey there is a pixel or two of neither: such a seam is shared out between its neighbours.
  R.runs = function (at, from, to) {
    const runs = [];
    for (let i = from; i < to; i++) {
      const c = at(i), last = runs[runs.length - 1];
      if (last && last[0] === c) last[2]++; else runs.push([c, i, 1]);
    }
    for (let i = 1; i < runs.length - 1; i++) {
      const [cls, , len] = runs[i], a = runs[i - 1], b = runs[i + 1];
      if (cls !== 0 || len > 2 || !a[0] || !b[0] || a[0] === b[0]) continue;
      a[2] += len / 2; b[1] -= len / 2; b[2] += len / 2;
      runs.splice(i, 1); i--;
    }
    return runs;
  };
  // deep, honey, deep, honey, deep, all about one module long (the outer two may run on into something dark): the module, or 0
  const five = (runs, i) => {
    for (let k = 0; k < 5; k++) if (!runs[i + k] || runs[i + k][0] !== (k % 2 ? 2 : 1)) return 0;
    const u = (runs[i + 1][2] + runs[i + 2][2] + runs[i + 3][2]) / 3;
    return u >= 1.5 && [1, 2, 3].every((k) => fits(runs[i + k][2], u)) && runs[i][2] >= u * 0.5 && runs[i + 4][2] >= u * 0.5 ? u : 0;
  };
  // The marks in an RGBA picture (or a part of it, box {x,y,w,h}): [{x, y, m}] centre and module size in its pixels.
  R.findMarks = function (data, width, box, step) {
    const x0 = box.x, y0 = box.y, x1 = box.x + box.w, y1 = box.y + box.h, found = [];
    const at = (x, y) => { const i = (y * width + x) * 4; return R.classify(data[i], data[i + 1], data[i + 2]); };
    const vertical = (cx, y, u) => {
      const reach = Math.ceil(u * 5);
      const runs = R.runs((j) => at(cx, j), Math.max(y0, y - reach), Math.min(y1, y + reach));
      const i = runs.findIndex((r) => y >= r[1] && y < r[1] + r[2]), m = i >= 2 ? five(runs, i - 2) : 0;
      return m && fits(m, u) ? { y: runs[i][1] + runs[i][2] / 2, m } : null;
    };
    const corners = (cx, cy, u) => [[1, 2], [2, 1]].every(([k, cls]) => [[-1, -1], [1, -1], [-1, 1], [1, 1]].every(([sx, sy]) => {
      const x = Math.floor(cx + sx * k * u), y = Math.floor(cy + sy * k * u);
      return x >= x0 && x < x1 && y >= y0 && y < y1 && at(x, y) === cls;
    }));
    for (let y = y0; y < y1; y += step || 1) {
      // most rows have no honey at all: looked for first, so a whole picture stays cheap
      let honey = false;
      for (let x = x0, i = (y * width + x0) * 4; x < x1; x++, i += 4) if (data[i] - data[i + 2] >= 50 && R.classify(data[i], data[i + 1], data[i + 2]) === 2) { honey = true; break; }
      if (!honey) continue;
      const runs = R.runs((x) => at(x, y), x0, x1);
      for (let i = 0; i + 4 < runs.length; i++) {
        const u = five(runs, i); if (!u) continue;
        const cx = runs[i + 2][1] + runs[i + 2][2] / 2;
        if (found.some((f) => Math.abs(f.x - cx) < 3 * u && Math.abs(f.y - y) < 3 * u)) continue;
        const v = vertical(Math.floor(cx), y, u);
        if (!v || v.m < u * 0.7 || v.m > u * 1.4) continue;
        const m = (u + v.m) / 2;
        if (corners(cx, v.y, m)) found.push({ x: cx, y: v.y, m });
      }
    }
    return found;
  };
  // The mark's shape by light and dark alone: three nested squares, whatever an extension or a filter made of the colours. Not
  // for placing the card: only to know that this page, recoloured, is in the picture. Box = the whole RGBA picture.
  R.findShape = function (data, width, height) {
    const luma = (x, y) => { const i = (y * width + x) * 4; return (data[i] * 3 + data[i + 1] * 6 + data[i + 2]) / 10; };
    const near = (a, b) => Math.abs(a - b) <= 30;
    const row = (get, from, to) => {
      const out = [];
      for (let i = from, s = from, v = get(from); i <= to; i++) if (i === to || !near(get(i), v)) { out.push([v, s, i - s]); s = i; if (i < to) v = get(i); }
      return out;
    };
    const shape = (runs, i) => {
      const p = runs.slice(i, i + 5);
      if (p.length < 5) return 0;
      const m = (p[0][2] + p[1][2] + p[2][2] + p[3][2] + p[4][2]) / 5;
      const even = m >= 2 && m <= 24 && p.every((r) => r[2] >= m * 0.6 && r[2] <= m * 1.45);
      return even && near(p[0][0], p[2][0]) && near(p[2][0], p[4][0]) && near(p[1][0], p[3][0]) && Math.abs(p[0][0] - p[1][0]) > 35 ? m : 0;
    };
    for (let y = 0; y < height; y += 2) {
      const runs = row((x) => luma(x, y), 0, width);
      for (let i = 0; i + 4 < runs.length; i++) {
        const u = shape(runs, i);
        if (!u) continue;
        const cx = Math.floor(runs[i + 2][1] + runs[i + 2][2] / 2), top = Math.max(0, y - Math.ceil(u * 5)), down = row((j) => luma(cx, j), top, Math.min(height, y + Math.ceil(u * 5)));
        const at = down.findIndex((r) => y >= r[1] && y < r[1] + r[2]), m = at >= 2 ? shape(down, at - 2) : 0;
        if (!m || m < u * 0.7 || m > u * 1.4) continue;
        const cy = down[at][1] + down[at][2] / 2, mid = luma(cx, Math.floor(cy)), k = (u + m) / 2;
        const ok = [1, 2].every((n) => [[-1, -1], [1, -1], [-1, 1], [1, 1]].every(([sx, sy]) => {
          const px = Math.floor(cx + sx * n * k), py = Math.floor(cy + sy * n * k);
          return px >= 0 && px < width && py >= 0 && py < height && near(luma(px, py), mid) === (n === 2);
        }));
        if (ok) return true;
      }
    }
    return false;
  };
  // Is the captured screen surely the one this page is on? Only when the browser told of every screen, and this one alone has
  // the captured picture's shape.
  R.onCaptured = function (screens, current, W, H) {
    const like = (s) => !!s && s.width > 0 && s.height > 0 && Math.abs(s.width / s.height - W / H) < 0.01;
    return !!screens && screens.length > 1 && like(current) && screens.filter(like).length === 1;
  };
  // The page as a captured picture shows it, from its four marks: whole pixels, inside W x H, and the capture pixels to a CSS
  // pixel. null unless they are all one size, at the corners of a rectangle. Three corners say where the fourth is (a pointer or a
  // window edge may lie on it); fewer say nothing.
  R.fourth = function (marks) {
    for (const c of marks) {
      const [a, b] = marks.filter((k) => k !== c), near = (p, q) => Math.abs(p - q) <= 2 * c.m;
      if (near(a.x, c.x) && near(b.y, c.y)) return { x: b.x, y: a.y, m: c.m };
      if (near(b.x, c.x) && near(a.y, c.y)) return { x: a.x, y: b.y, m: c.m };
    }
    return null;
  };
  R.pageRect = function (marks, W, H) {
    if (marks.length === 3) { const k = R.fourth(marks); marks = k ? marks.concat([k]) : marks; }
    if (marks.length !== 4) return null;
    const at = marks.slice().sort((a, b) => a.x + a.y - b.x - b.y), tl = at[0], br = at[3], m = (tl.m + at[1].m + at[2].m + br.m) / 4, s = m / R.MARK.module;
    const near = (a, b) => Math.abs(a - b) <= 2 * m;
    const sized = marks.every((k) => k.m > m * 0.8 && k.m < m * 1.25) && br.x - tl.x > 100 * s && br.y - tl.y > 40 * s;
    const a = at[1], b = at[2], right = near(a.x, br.x) ? a : b, left = right === a ? b : a;
    if (!sized || !near(right.x, br.x) || !near(right.y, tl.y) || !near(left.x, tl.x) || !near(left.y, br.y)) return null;
    const c = (R.MARK.centre + R.EDGE) * s;
    const x = Math.max(0, Math.floor(tl.x - c)), y = Math.max(0, Math.floor(tl.y - c)), x1 = Math.min(W, Math.ceil(br.x + c)), y1 = Math.min(H, Math.ceil(br.y + c));
    return { x, y, w: Math.max(0, x1 - x), h: Math.max(0, y1 - y), s };
  };
  R.sameRect = (a, b) => !!a && !!b && Math.abs(a.x - b.x) <= 2 && Math.abs(a.y - b.y) <= 2 && Math.abs(a.w - b.w) <= 2 && Math.abs(a.h - b.h) <= 2;

  // Is something lying over the page? `px`: RGBA of points the page knows to be its bare background, as this picture has them.
  // The background is their middle value, whatever the screen's colours made of white. A mouse pointer spoils one or two.
  R.SPOILT = 3;
  R.inFront = function (px) {
    const n = px.length / 4;
    if (!n) return false;
    const mid = [0, 1, 2].map((k) => { const v = []; for (let i = 0; i < n; i++) v.push(px[i * 4 + k]); return v.sort((a, b) => a - b)[n >> 1]; });
    if (mid[0] < 225 || mid[1] < 205 || mid[2] < 170) return true;   // not close to our white at all
    let off = 0;
    for (let i = 0; i < n; i++) if (mid.some((v, k) => Math.abs(px[i * 4 + k] - v) > 10)) off++;
    return off >= R.SPOILT;
  };

  R.FOLLOW_MS = 80;   // pictures further apart than this say nothing of each other: a flick crosses a third of the page in about 90 ms
  // ---------- where the page lies when only some of its marks are in the picture (night-4-card.md)
  // marks: what was found (not a whole page's worth). page: { w, h } in CSS px. s: capture pixels to a CSS pixel as last seen
  // with all four (0: not known, the marks' own size says, roughly). last: the places the page may last have been [{x,y}]. W x H: the picture.
  // Each mark may be any of the four corners. -> { rect (every place the page may be, as one rectangle, inside the picture),
  //    occluded (in every such place some corner should be in the picture and is not: something lies on it),
  //    at (those places) } | null
  R.partRect = function (marks, page, s, last, W, H) {
    if (!marks.length || marks.length > 4 || !page || !(page.w > 0) || !(page.h > 0)) return null;
    const m = marks.reduce((a, k) => a + k.m, 0) / marks.length, rough = m / R.MARK.module, c = R.MARK.centre;
    const corners = [[c, c], [page.w - c, c], [c, page.h - c], [page.w - c, page.h - c]], all = [];
    // the size last seen with all four, and the marks' own where that says otherwise (a page shrinking, or on another screen)
    const known = s > 0 && Math.abs(rough - s) < s * 0.3;
    const sizes = !known ? [[rough, 0.15]] : Math.abs(rough - s) > s * 0.07 ? [[s, 0.02], [rough, 0.15]] : [[s, 0.02]];
    sizes.forEach(([sc, slack]) => {
      const tx = 3 * m + slack * page.w * sc, ty = 3 * m + slack * page.h * sc, half = (R.MARK.size / 2 + 2) * sc;
      marks.forEach((k) => corners.forEach(([ax, ay]) => {
        const x = k.x - ax * sc, y = k.y - ay * sc;
        const at = corners.map(([bx, by]) => [x + bx * sc, y + by * sc]);
        const shows = (px, py) => marks.some((o) => Math.abs(o.x - px) <= tx && Math.abs(o.y - py) <= ty);
        if (!marks.every((o) => at.some(([px, py]) => Math.abs(o.x - px) <= tx && Math.abs(o.y - py) <= ty))) return;
        // corners well inside the picture that show no mark
        const bare = at.some(([px, py]) => px > half + tx && px < W - half - tx && py > half + ty && py < H - half - ty && !shows(px, py));
        all.push({ x, y, s: sc, slack, bare });
      }));
    });
    if (!all.length) return null;
    // Where the page may have been a picture ago says which: the places near there, and only those. Near nowhere, or not
    // known (no mark in that picture): every place. So the true one is never dropped while it moves less than a third of
    // its width from one picture to the next.
    const near = (h) => (last || []).some((l) => Math.abs(h.x - l.x) < page.w * h.s * 0.3 && Math.abs(h.y - l.y) < page.h * h.s * 0.3);
    const by = all.filter(near), use = by.length ? by : all;
    const px = (h) => (R.EDGE + h.slack * page.w) * h.s + 2, py = (h) => (R.EDGE + h.slack * page.h) * h.s + 2;
    const x = Math.max(0, Math.floor(Math.min(...use.map((h) => h.x - px(h))))), y = Math.max(0, Math.floor(Math.min(...use.map((h) => h.y - py(h)))));
    const x1 = Math.min(W, Math.ceil(Math.max(...use.map((h) => h.x + page.w * h.s + px(h))))), y1 = Math.min(H, Math.ceil(Math.max(...use.map((h) => h.y + page.h * h.s + py(h)))));
    if (x1 <= x || y1 <= y) return null;
    return { rect: { x, y, w: x1 - x, h: y1 - y, s: use[0].s }, occluded: use.every((h) => h.bare), at: use.map((h) => ({ x: h.x, y: h.y })) };
  };

  // ---------- what goes out of this frame, and may words be drawn?
  // While any part of the page can be in the picture, what goes out is the card over it, or the last picture that was clean.
  // The page is shown only with the words off and: something lies over it (seen by marks or bare points), or it is surely gone.
  // seen = { rect | null (all four marks), part | null (R.partRect), any (some mark), unreadable (recoloured: no mark by its colours, and none to be had),
  //          inFront (this picture shows something over the whole page's bare points),
  //          window (one window is shared, which may or may not be this page's),
  //          free (the page is visible, in focus and on a computer with two screens, so nothing lies over it),
  //          doubt (the marks may not look right here, or the page is known to be on the captured screen: never "elsewhere"),
  //          hidden, unfocused (ms the browser has said so without a break; 0: not so), place (where the window says it is; "" not told),
  //          fresh (a newly captured picture, not the last one looked at again), moved (the window or capture changed since the last) }
  // action: "card" (over `at`), "hold" (nothing new: the last clean one again), "pass" (as captured).
  // words: the lines and the typed text may be on the page: only under the whole card, or with the page proven off the screen.
  R.BLANK_MS = 300;    // after words are taken off, until they are surely out of the captured picture
  R.STILL_MS = 300;    // the page found in one place this long before words come
  R.FRONT_MS = 350;    // something over the page this long, in one place, before the card gives way to it
  R.LOST_MS = 1200;    // the same where two or more marks are gone: a pop-up, a glitch or a slow picture loses them for a moment
  R.OTHER_MS = 600;    // a shared window that has shown no mark this long is another window
  R.AWAY_MS = 1000;    // a page free to be seen whose marks are nowhere in the shared screen this long is on the other screen
  R.GONE_MS = 700;     // hidden this long with no mark: it has left the screen (a swipe between desktops is over)
  R.UNFOCUS_MS = 1500; // or something else is being used this long, and no mark
  R.NEVER_MS = 1200;   // never yet found in this share: not to be found at all (marks are drawn as the share is taken up, and show within a few pictures)
  R.start = (now, blank) => ({ phase: blank ? "blank" : "clear", since: now, began: now, rect: null, cands: null, at: null, place: null, placedAt: 0, s: 0, seen: false, quiet: null, front: null, offAt: blank ? now : -1e9, spoke: false });
  R.step = function (st, seen, now) {
    const rect = seen.rect || null, part = !rect && seen.part ? seen.part.rect : null, here = rect || part;
    // since when the window has said it is where it says now
    const place = seen.place || "", placedAt = st.place === null ? -1e9 : st.place === place ? st.placedAt : now;
    const out = (phase, action, words, more) => {
      const spoke = !!words;
      return { st: Object.assign({}, st, { phase, since: phase === st.phase ? st.since : now, rect: here || st.rect, place, placedAt,
        // where the window was when the page was last in the picture, and had not just moved there: a capture runs a moment behind
        at: (here || seen.any) && now - placedAt >= R.BLANK_MS ? place : st.at, s: rect ? rect.s : st.s, cands: rect ? [{ x: rect.x, y: rect.y }] : part ? seen.part.at : seen.any ? st.cands : null,
        seen: st.seen || !!here || !!seen.any, quiet: null, front: null, spoke, offAt: !spoke && st.spoke ? now : st.offAt }, more), action, words: spoke, rect: action === "card" ? here : null };
    };
    // words are still surely in the captured picture for a moment after they were taken off
    const blanked = () => now - (st.spoke ? now : st.offAt) >= R.BLANK_MS;
    // taken to be off the shared screen: at the first sign it may not be, the picture is held and it starts again
    if (st.phase === "away" && !here) return seen.any || seen.unreadable || seen.moved || seen.doubt ? out("hold", "hold", false) : out("away", "pass", true);
    if (st.phase === "away") return out("part", "card", false);
    const over = rect ? seen.inFront : !!part && seen.part.occluded;
    if (here) {
      // something is over the page: only one that stays in one place counts, never a page on the move
      const front = over ? (st.front !== null && R.sameRect(st.rect, here) ? st.front : now) : null;
      if (front !== null && now - front >= (rect ? R.FRONT_MS : R.LOST_MS)) return blanked() ? out("off", "pass", false, { front }) : out("found", "card", false, { front });
      if (st.phase === "off" && front !== null && front < now) return out("off", "pass", false, { front });
      if (!rect) return out("part", "card", false, { front });
      if (st.phase === "shown" && R.sameRect(st.rect, rect)) return out("shown", "card", true, { front });
      if (st.phase === "shown" && st.spoke) return out("shown", "card", true, { front });   // moved or resized: the card follows the marks
      const same = st.phase === "found" && R.sameRect(st.rect, rect);
      if (same && now - st.since >= R.STILL_MS && front === null) return out("shown", "card", true);
      return out("found", "card", false, { front, since: same ? st.since : now });
    }
    // recoloured so that no mark can be read: nothing to place a card by. As captured, the words off.
    if (seen.unreadable && !seen.any) return blanked() ? out("clear", "pass", false) : out("hold", "hold", false);
    if (seen.any) return out("hold", "hold", false);   // marks that place nothing
    if (seen.window && !st.seen) {
      if (st.phase === "other") return out("other", "pass", true);
      if (now - st.began >= R.OTHER_MS && blanked()) return out("other", "pass", true);
      return out("clear", "pass", false);
    }
    // nothing of the page in this picture. Where can it be?
    const gone = seen.hidden >= R.GONE_MS || seen.unfocused >= R.UNFOCUS_MS;
    // elsewhere: free to be seen, not to be seen, and (once found here) its window has gone somewhere else since
    const left = !st.seen || !seen.place || seen.place !== st.at;
    const quiet = seen.free && !seen.window && !seen.moved && !seen.doubt && left ? (st.quiet === null ? now : st.quiet) : null;
    if (quiet !== null && seen.fresh && now - quiet >= (st.seen ? R.AWAY_MS : R.NEVER_MS)) return out("away", "pass", true);
    if (!blanked()) return out("hold", "hold", false, { quiet });
    if (!st.seen) {
      // not found yet in this share: hidden pages are not in it; else a moment for the marks to arrive
      if (seen.hidden > 0 || now - st.began >= R.NEVER_MS) return out("clear", "pass", false, { quiet });
      return out("clear", "hold", false, { quiet });
    }
    if (gone) return out("gone", "pass", false, { quiet });
    return out("hold", "hold", false, { quiet });
  };

  // ---------- a slow computer (night-4): fewer things are done, in steps, and it goes back up by itself. The card is NEVER
  // given up for slowness: slower still only means fewer pictures a second, each of them looked at. 0 and 1: every picture
  // (1: the whole picture is only searched when the four spots no longer hold the marks, or every FULL_MS; so is 0 while the
  // window has not moved). 2 to 5: 15, 8, 4 and 2 a second.
  R.GAPS = [0, 0, 66, 125, 250, 500];   // ms from the start of one picture to the start of the next
  R.FULL_MS = 5000;
  R.DOWN_MS = 1000;      // too slow for a step this long: one step down
  R.UP_MS = 4000;        // quick enough this long: one step up
  const DOWN = [40, 40, 60, 125, 250], UP = [0, 30, 20, 30, 90, 180];   // ms a picture may take / must take, by step
  R.paceStart = () => ({ level: 0, ms: null, full: 0, slow: null, quick: null });
  // ms: what the last picture took; whole: it searched the whole picture. -> the new state
  R.pace = function (p, ms, whole, now) {
    const avg = p.ms === null ? ms : p.ms * 0.7 + ms * 0.3;
    const full = whole ? (p.full ? p.full * 0.5 + ms * 0.5 : ms) : p.full;
    const over = avg > DOWN[p.level], under = p.level > 0 && (p.level === 1 ? full : avg) < UP[p.level];
    const q = { level: p.level, ms: avg, full, slow: over ? (p.slow === null ? now : p.slow) : null, quick: under ? (p.quick === null ? now : p.quick) : null };
    if (p.level < R.GAPS.length - 1 && q.slow !== null && now - q.slow >= R.DOWN_MS) return Object.assign(q, { level: p.level + 1, slow: null, quick: null });
    if (q.quick !== null && now - q.quick >= R.UP_MS) return Object.assign(q, { level: p.level - 1, slow: null, quick: null });
    return q;
  };

  // The size a covered picture is sent at: inside 1920x1080, even, never up (as rules.js fitSize, which the page's encoder uses).
  R.fit = function (w, h) {
    if (!(w > 0) || !(h > 0)) return null;
    const k = Math.min(1, 1920 / w, 1080 / h);
    return k === 1 ? { w, h } : { w: Math.max(2, Math.floor(w * k / 2) * 2), h: Math.max(2, Math.floor(h * k / 2) * 2) };
  };

  // Where this page's window says it is. A browser that will not say (Wayland) reports 0,0: that counts as not known.
  R.placed = (w) => !!w && typeof w.screenX === "number" && !(w.screenX === 0 && w.screenY === 0);
  // Does any of the window lie on `screen` ({ left, top, width, height })? false while the place is not known.
  R.over = function (w, screen) {
    if (!screen || !R.placed(w)) return false;
    const across = Math.min(w.screenX + (w.outerWidth || 1), screen.left + screen.width) - Math.max(w.screenX, screen.left);
    const down = Math.min(w.screenY + (w.outerHeight || 1), screen.top + screen.height) - Math.max(w.screenY, screen.top);
    return across > 4 && down > 4;
  };

  root.GreenroomHostChatRules = R;
  if (typeof module !== "undefined" && module.exports) module.exports = R;
})(typeof window !== "undefined" ? window : globalThis);
