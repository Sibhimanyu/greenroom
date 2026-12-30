// How the logo card is doing, for a real Mac where headless Chrome cannot look (night-4): a small status with numbers and a few
// fixed words, to the Mac's log. No text of the page or the chat, no names, addresses or pictures. When the card's state
// changes, at most one every 5 s (with the average and worst time of the pictures since the last one), and a summary when the share ends. Also: how long the share has stood still, for the page's
// own line about it. It rides as a `chat-ack`, which every Mac knows and only a room's Mac with this reads further.
"use strict";
(function (root) {
  const EVERY = 5000, PAUSED = 3000, ID = "page-status";

  // opts: { send(message), now(), browser() -> "Chrome 140", screens() -> number, size() -> { w, h }, paused(on) }
  function create(opts) {
    let live = false, key = "", last = -1e9, due = false, info = null, since = 0, longest = 0, passing = false, passes = {}, paused = false, sum = 0, count = 0, worst = 0, step = 0;
    const setPaused = (on) => { if (on !== paused) { paused = on; opts.paused(on); } };
    const status = (summary) => {
      const s = opts.size();
      return { type: "chat-ack", id: ID, status: Object.assign({ phase: info.phase, marks: info.marks, cap: info.w + "x" + info.h, win: s.w + "x" + s.h, screens: opts.screens(),
        held: since ? Math.round(opts.now() - since) : 0, longest: Math.round(longest), passes, browser: opts.browser(), summary: !!summary },
        count ? { ms: Math.round(sum / count), worst: Math.round(worst), step } : null) };
    };
    function send(summary) { due = false; last = opts.now(); opts.send(status(summary)); sum = count = worst = 0; }
    return {
      // every picture: { phase, action: "card"|"hold"|"pass", marks, w, h, unreadable, ms, step }
      frame(next) {
        const t = opts.now();
        live = true; info = next;
        if (next.ms >= 0) { sum += next.ms; count++; worst = Math.max(worst, next.ms); step = next.step | 0; }
        if (since) longest = Math.max(longest, t - since);   // up to the picture that ends it
        since = next.action === "hold" ? since || t : 0;
        setPaused(!!since && t - since > PAUSED);
        const pass = next.action === "pass";
        if (pass && !passing) { const why = next.unreadable ? "unread" : next.phase; passes[why] = (passes[why] || 0) + 1; }
        passing = pass;
        const k = next.action + " " + next.phase + " " + step;
        if (k !== key) { key = k; due = true; }
        if (due && t - last >= EVERY) send(false);
      },
      // the card is given up (an error, "error <its name>"): from here the share goes out as captured. Said at once.
      gaveUp(why) {
        passes[why] = (passes[why] || 0) + 1;
        if (!info) info = { phase: "error", marks: 0, w: 0, h: 0 };
        live = true; send(false);
      },
      // the copy of the share has ended
      end() {
        if (!live) return;
        setPaused(false);
        send(true);
        live = false; info = null; key = ""; since = 0; longest = 0; passing = false; passes = {};
      },
    };
  }

  root.GreenroomHostChatStatus = { create };
})(window);
