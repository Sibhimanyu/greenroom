// /upload-trial/: Allow uploads, Run, the results, Copy (server: appsail/upload-trial.js). The page asks how the run goes every few
// seconds; that also keeps the server awake, so it has to stay open until the run ends. What it has shown it never takes away.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, el = S.el;
  const WORDS = {
    expired: "That took too long, or the server restarted. Press Allow uploads again.",
    other: "That answer was for another person or browser. Press Allow uploads again here.",
    declined: "You did not allow it.", blocked: "Your Zoho admin has not allowed this permission.", failed: "Zoho could not finish. Press Allow uploads again.",
  };

  async function start() {
    const ctx = await Sh.boot({ page: "trial", title: "Upload trial", nav: "", lab: () => "" });
    const msg = el("p", { class: "msg", role: "status" });
    const say = (text, bad) => { msg.textContent = text || ""; msg.className = "msg" + (bad ? " err" : ""); };
    const button = (label, kind, run) => {
      const b = el("button", { class: "btn " + kind, type: "button" }, label);
      b.addEventListener("click", async () => { b.disabled = true; try { await run(); } finally { b.disabled = false; refresh(); } });
      return b;
    };
    const post = async (path, data) => {
      const r = await S.api(path, "POST", data || {});
      if (r.status !== 200) say(r.body.error || "That did not work (" + r.status + ").", true);
      return r;
    };
    const ask = (kind) => async () => {
      const r = await post("/api/labs/upload-permission/start", { kind });
      if (r.status === 200) { location.assign(r.body.url); await new Promise(() => {}); }
    };
    const allow = button("1. Allow uploads", "primary", ask("bytes")), wider = button("Allow the wider permission", "white", ask("create"));
    const run = button("2. Run the trial", "primary", async () => { say(""); await post("/api/labs/upload-trial/run"); });
    const long = button("Run with the 70-minute wait", "white", async () => { say(""); await post("/api/labs/upload-trial/run", { wait: true }); });
    const stop = button("Stop", "stop", async () => { await post("/api/labs/upload-trial/stop"); });
    const connect = el("a", { class: "btn soft", href: "/api/workdrive/connect", target: "_blank", rel: "noopener" }, "Connect WorkDrive");
    const state = el("p", { class: "lb-muted" }, "Loading…");
    const out = el("div", null);
    ctx.content.classList.add("lb-page");
    ctx.content.replaceChildren(el("div", { class: "ut" },
      el("h1", null, "Upload trial"),
      el("p", { class: "lb-muted" }, "Tests whether a “create files only” WorkDrive permission is enough for a lab laptop to upload recordings. It puts junk files (up to 1.4 GB in all) in a new folder in your own WorkDrive, then moves that folder to the trash."),
      el("div", { class: "lb-card pad" }, state, el("div", { class: "lb-actions" }, connect, allow, run, long, wider, stop), msg),
      out));

    let shown = "", timer = 0, last = null;
    const cell = (text, cls) => el("td", cls ? { class: cls } : null, text);
    const factText = (r) => [r.what, ...Object.entries(r.facts || {}).map(([k, v]) => k + " " + (Array.isArray(v) ? v.join(" ") || "none" : v))].filter(Boolean).join(", ");
    function draw(res) {
      const text = JSON.stringify(res, null, 1);
      if (text === shown) return;
      shown = text;
      const v = res.verdict;
      const yes = (x) => (x === true ? "yes" : x === false ? "no" : "not known");
      const summary = v ? el("div", { class: "lb-card pad ut-verdict" }, el("h2", null, "What to build"), el("dl", null,
        ...[["Design", v.design], ["The narrow permission can also", (v.narrowCanAlso || []).join(", ") || "nothing else that was tried"], ["Approved with your own account", yes(v.sameAccount)],
          ["Chunks smaller than Zoho’s chunk size", yes(v.smallChunks)], ["Small files as one stream", yes(v.smallStream)], ["Can replace an existing file", yes(v.overwrite)], ["Resumed after 70 minutes", res.wait ? yes(v.resumeAfterWait) : "not tried"],
          ["Main connection still works", yes(v.mainStillWorks)], ["Trial folder moved to the trash", yes(v.folderTrashed)]].flatMap(([k, val]) => [el("dt", null, k), el("dd", null, val)]))) : null;
      const rows = res.rows.map((r) => el("tr", null, cell(r.step), cell(r.who || ""), cell(r.status === undefined ? "" : String(r.status), "mono"), cell(r.code || "", "mono"),
        cell(r.ms === undefined ? "" : (r.ms / 1000).toFixed(1) + " s"), cell(r.bytes === undefined ? "" : r.bytes >= 1048576 ? Math.round(r.bytes / 1048576) + " MiB" : String(r.bytes)), cell(factText(r))));
      const copy = el("button", { class: "btn white", type: "button" }, "Copy results");
      copy.disabled = !res.endedAt;
      copy.addEventListener("click", async () => {
        const all = JSON.stringify(res, null, 1);
        try { await navigator.clipboard.writeText(all); Sh.toast("Copied."); } catch (_) {
          const box = el("textarea", { class: "field mono", readonly: true, "aria-label": "Results" }, all);
          copy.after(box); box.select();
        }
      });
      out.replaceChildren(...[summary, el("div", { class: "lb-card pad" }, el("div", { class: "lb-actions" }, copy),
        el("table", null, el("thead", null, el("tr", null, ...["Step", "Token", "Status", "Code", "Time", "Size", "Details"].map((h) => el("th", { scope: "col" }, h)))), el("tbody", null, ...rows)))].filter(Boolean));
    }

    async function refresh() {
      clearTimeout(timer);
      const r = await S.api("/api/labs/upload-trial");
      let next = 0;
      if (r.status === 200) {
        const d = r.body;
        connect.hidden = d.connected;
        allow.hidden = wider.hidden = d.running; allow.disabled = wider.disabled = !d.connected || !d.configured;
        run.hidden = long.hidden = d.running; run.disabled = long.disabled = !d.allowed || d.busy;
        stop.hidden = !d.running;
        state.textContent = !d.configured ? "The server is not set up for this (LAB_ORIGIN and the Zoho client)." : !d.connected ? "Connect WorkDrive first, then come back here." :
          d.running ? "Running. Keep this page open and the screen on." : d.busy ? "Somebody else is running the trial." : d.allowed ? "Uploads are allowed. Run the trial." :
            d.results && d.results.endedAt ? "Done. Copy the results. To run again, allow uploads again." : "Press Allow uploads, and approve on Zoho’s page.";
        if (d.results) { last = d.results; draw(last); } else if (last && !last.endedAt) say("The server restarted during the run. What was recorded is below. The trial folder may still be in your WorkDrive.", true);
        next = d.running ? 3000 : d.busy ? 10000 : 0;
      } else { state.textContent = r.body.error || "Can’t reach the server."; next = 10000; }
      if (next) timer = setTimeout(refresh, next);
    }

    const word = new URLSearchParams(location.search).get("allow");
    if (word) {
      history.replaceState(null, "", "/upload-trial/");
      if (word === "finish") await post("/api/labs/upload-permission/finish"); else say(WORDS[word] || WORDS.failed, true);
    }
    window.addEventListener("focus", refresh);
    refresh();
  }
  start();
})();
