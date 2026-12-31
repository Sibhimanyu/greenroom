// The one owner of display access (plans/rooms/briefs/day-29-screen-access.md). Nobody else calls the tab's getScreenDetails or
// keeps its list: they ask here. A reset or a refusal clears the list at once. What the call itself does decides; the
// Permissions API may be missing or wrong. State (rules.js accessState): unsupported | ask | granted | blocked | failing.
"use strict";
(function (root) {
  // opts: { win, nav, rules, onChange(why) ("permission" | "list" | "moved" | "screens") }
  function create(opts) {
    const win = opts.win, nav = opts.nav, Rules = opts.rules;
    const supported = typeof win.getScreenDetails === "function";
    // `lied`: a call worked while the Permissions API said it would not, so its word is not taken again.
    let list = null, status = null, failed = false, refused = false, slow = false, lied = false, gen = 0, waiting = null, heard = null;
    const permission = () => (status && !lied ? status.state : "unknown");
    const state = () => Rules.accessState({ supported, permission: permission(), details: list, failed, refused, isExtended: win.screen.isExtended });
    function listen(d, on) {
      if (on) heard = { screens: () => opts.onChange("screens"), moved: () => opts.onChange("moved") };
      if (!d || !heard) return;
      try { const way = on ? "addEventListener" : "removeEventListener"; d[way]("screenschange", heard.screens); d[way]("currentscreenchange", heard.moved); } catch (_) {}
    }
    // The new list, or null. Said only when something a reader can see has changed.
    function keep(d, why) {
      const before = state(), was = list;
      if (d !== list) { listen(list, false); list = d; listen(list, true); }
      if (d) { failed = false; refused = false; if (status && status.state !== "granted") lied = true; }
      if (was !== list || before !== state() || why === "permission") opts.onChange(why || "list");
    }
    // One call, which always ends: with the list, refused, or (past TIMEOUT_MS) "noanswer". A late list is still taken.
    function call(onTimeout) {
      const my = ++gen;
      return new Promise((done) => {
        let timer = 0;
        const end = (v) => { clearTimeout(timer); done(v); };
        timer = setTimeout(() => { if (my === gen && onTimeout()) done("noanswer"); }, Rules.ACCESS_MS);
        let p; try { p = win.getScreenDetails(); } catch (err) { p = Promise.reject(err); }
        p.then((d) => { if (my === gen) keep(d); end("ok"); }, () => end(my === gen ? "no" : "old"));
      });
    }
    // Without a press: on load, on return to the tab, at a press that shows the audience screen, when the window's call fails.
    function check() {
      if (!supported || waiting) return Promise.resolve(state());
      const said = permission();
      if (said === "prompt" || said === "denied") { gen++; keep(null); return Promise.resolve(state()); }
      if (!list && said !== "granted") return Promise.resolve(state());
      const failing = () => { failed = true; const had = list; keep(null); if (!had) opts.onChange("list"); };
      return call(() => { failing(); return true; }).then((r) => {
        if (r === "no") { if (permission() === "granted") failing(); else keep(null); }
        return state();
      });
    }
    // From a press. A promise of "granted" | "again" (closed with no answer) | "blocked" | "failing".
    function request() {
      if (!supported) return Promise.resolve("failing");
      if (waiting) return waiting;
      failed = false; refused = false; slow = false;
      // While the browser's own question is up the person is reading it: not a failure, but `slow` offers another way.
      const late = () => { if (permission() === "prompt") { slow = true; opts.onChange("list"); return false; } failed = true; waiting = null; keep(null); opts.onChange("list"); return true; };
      const one = call(late).then((r) => {
        waiting = null; slow = false;
        if (r === "no" || r === "old") {
          const said = permission();
          keep(null);
          if (said === "granted") failed = true; else if (Rules.bigRefusal(said) !== "again") refused = true;
          opts.onChange("list");
          return said === "prompt" ? "again" : state() === "failing" ? "failing" : "blocked";
        }
        return state() === "granted" ? "granted" : "failing";
      });
      waiting = one;
      return one;
    }
    if (supported && nav.permissions && nav.permissions.query) {
      try {
        nav.permissions.query({ name: "window-management" }).then((st) => {
          status = st;
          st.onchange = () => {
            lied = false; refused = false; failed = false; slow = false;
            if (st.state === "granted") { opts.onChange("permission"); check(); return; }
            gen++; waiting = null; keep(null, "permission");
          };
          if (st.state === "granted") check(); else opts.onChange("list");
        }, () => {});
      } catch (_) {}
    }
    return { supported, state, permission, check, request, details: () => (state() === "granted" ? list : null), slow: () => slow };
  }
  root.GreenroomScreens = { create };
})(window);
