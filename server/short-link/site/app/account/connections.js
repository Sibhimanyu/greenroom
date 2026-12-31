// The Connections cards of /app/account/ (docs/specs/connections.md, phase 1): Zoom, YouTube, WorkDrive, held by the Greenroom account.
// Secrets are write-only here: the server never sends them, so a saved secret shows "Saved" with Replace and Remove.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;
  const ICON = { zoom: "video", youtube: "film", workdrive: "cloud" };
  const BLURB = {
    zoom: "Greenroom’s own Zoom sign-in is waiting for Zoom’s review. Until then, Greenroom uses your own Zoom app.",
    youtube: "Connect your YouTube channel once, then upload any session from the web or your Mac.",
    workdrive: "Sessions you share with Can edit are kept in your own WorkDrive, and only the people you share with can get to them.",
  };

  function ownAppForm(ctx, svc, redraw, primary) {
    const own = svc.ownApp || { fields: {} };
    const typed = {}, clear = new Set();
    const rows = [];
    for (const [key, label] of R.OWN_APP_LABELS[svc.id]) {
      const f = (own.fields || {})[key] || {};
      const id = "own-" + svc.id + "-" + key;
      const row = el("div", { class: "ofield" }, el("label", { for: id }, label));
      if (f.secret && f.set && !clear.has(key)) {
        const rep = el("button", { class: "btn small", type: "button" }, "Replace");
        const rm = el("button", { class: "btn small ghost", type: "button", "aria-label": "Remove " + label }, "Remove");
        const saved = el("div", { class: "saved" }, el("span", { class: "badge" }, "Saved"), rep, rm);
        rep.addEventListener("click", () => { const inp = el("input", { class: "field", id, type: "password", autocomplete: "off", spellcheck: "false", placeholder: "Paste the new secret" }); inp.addEventListener("input", () => { typed[key] = inp.value; }); saved.replaceWith(inp); inp.focus(); });
        rm.addEventListener("click", () => { clear.add(key); saved.replaceWith(el("p", { class: "muted small" }, "Will be removed when you save.")); });
        row.append(saved);
      } else if (clear.has(key)) { row.append(el("p", { class: "muted small" }, "Will be removed when you save.")); }
      else {
        const inp = el("input", { class: "field", id, type: f.secret ? "password" : "text", autocomplete: "off", spellcheck: "false", value: f.secret ? null : (f.value || null) });
        inp.addEventListener("input", () => { typed[key] = inp.value; });
        row.append(inp);
      }
      rows.push(row);
    }
    const save = el("button", { class: "btn primary small", type: "submit" }, "Save");
    const off = own.set ? el("button", { class: "btn small ghost danger", type: "button" }, "Remove my app") : null;
    const form = el("form", { class: "oform", autocomplete: "off", novalidate: true }, ...rows, el("div", { class: "row" }, save, off, el("span", { class: "muted small" }, R.ownAppProgress(own))));
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      // A non-secret field the person emptied is sent as "" (clear); a secret left blank is kept.
      for (const [key] of R.OWN_APP_LABELS[svc.id]) { const f = (own.fields || {})[key] || {}; if (!f.secret && f.set && typed[key] === "") clear.add(key); }
      const patch = R.ownAppPatch(typed, clear);
      if (!Object.keys(patch).length) { Sh.toast("Nothing to save."); return; }
      save.disabled = true;
      const r = await S.api("/api/account/connections/" + svc.id + "/own-app", "POST", { fields: patch });
      if (r.status === 200) { Sh.toast("Saved to your Greenroom account."); redraw(); } else { save.disabled = false; Sh.toast(r.body.error || "Couldn’t save. Try again.", true); }
    });
    if (off) off.addEventListener("click", async () => {
      off.disabled = true;
      const r = await S.api("/api/account/connections/" + svc.id + "/own-app/remove", "POST", {});
      if (r.status === 200) { Sh.toast("Your app was removed from your account."); redraw(); } else { off.disabled = false; Sh.toast("Couldn’t remove it. Try again.", true); }
    });
    if (primary) return form;
    // Saved details stay folded away: the card shows one line, "Edit details" opens the IDs.
    const sum = el("summary", null, own.set ? (svc.id === "zoom" ? "Your own Zoom app" : "Your own app") : "Use your own app", own.set ? el("span", { class: "badge" }, R.ownAppProgress(own) || "Saved") : null, own.set ? el("span", { class: "muted small edit" }, "Edit details") : null);
    return el("details", { class: "own" }, sum, form);
  }

  function card(ctx, svc, redraw, vaultReady) {
    const st = R.connectionStatus(svc);
    const head = el("div", { class: "chead" }, el("span", { class: "tile", "aria-hidden": "true" }, ctx.icon(ICON[svc.id])), el("div", { class: "grow" }, el("h3", null, svc.name), svc.label ? el("p", { class: "muted small" }, svc.label + (svc.since ? " · since " + S.when(svc.since) : "")) : null), el("span", { class: "status " + st.tone }, st.text));
    const c = el("section", { class: "card conn", "aria-label": svc.name }, head, el("p", { class: "muted" }, BLURB[svc.id]));
    if (svc.id === "workdrive") {
      if (svc.configured === false) { c.append(el("p", { class: "muted" }, "WorkDrive isn’t set up on the server yet.")); return c; }
      if (svc.connected) {
        const off = el("button", { class: "btn small", type: "button" }, "Disconnect");
        off.addEventListener("click", async () => { off.disabled = true; const x = await S.api("/api/workdrive/disconnect", "POST", {}); if (x.status === 200) { Sh.toast("WorkDrive was disconnected."); redraw(); } else { off.disabled = false; Sh.toast("Couldn’t disconnect. Try again.", true); } });
        c.append(el("div", { class: "pad" }, off));
      } else {
        const on = el("button", { class: "btn primary", type: "button" }, ctx.icon("link"), "Connect WorkDrive");
        on.addEventListener("click", async () => {
          on.disabled = true;
          // The tab is opened inside the click, before the address is known (docs/specs/connect-when-needed.md CW1); the result page tells this one when it is done.
          const x = await Sh.connect.open("workdrive", { next: "/app/account/#connections" });
          if (!x.ok) { on.disabled = false; Sh.toast((x.body && (x.body.message || x.body.error)) || "Couldn’t start. Try again.", true); return; }
          const stop = Sh.connect.onDone(() => { stop(); redraw(); });
          let n = 0;
          const poll = setInterval(async () => { const y = await S.api("/api/workdrive/status"); if ((y.body && y.body.connected) || ++n > 100) { clearInterval(poll); stop(); redraw(); } }, 3000);
          on.disabled = false;
        });
        c.append(el("div", { class: "pad" }, on));
      }
      return c;
    }
    if (svc.id === "youtube") {
      // The server holds the one YouTube connection (youtube.js): Mac and web show the same card. Connect opens Google's consent page in a
      // new tab; the card repaints every 30 s while the page is visible, so a Connect or Disconnect done on the Mac appears without reload.
      const box = el("div", { class: "pad" }, el("p", { class: "muted small" }, "Checking…"));
      c.append(box);
      let busy = false;
      async function paint() {
        if (busy) return; busy = true;
        try {
          const r = await S.api("/api/connections/youtube/channels");
          if (r.status !== 200) return;
          const v = R.youtubeView(r.body), chans = v.channels;
          const configured = r.body.configured !== false;
          const badge = c.querySelector(".chead .status"); if (badge) { const st2 = R.connectionStatus(Object.assign({}, svc, { channelCount: chans.length })); badge.className = "status " + st2.tone; badge.textContent = st2.text; }
          const startConnect = (btn) => async () => {
            btn.disabled = true;
            const x = await Sh.connect.open("youtube", { next: "/app/account/#connections" });   // the tab opens inside the click (CW1)
            if (!x.ok) { btn.disabled = false; Sh.toast((x.body && (x.body.message || x.body.error)) || "Couldn’t start. Try again.", true); paint(); return; }
            const stop = Sh.connect.onDone(() => { stop(); paint(); });
            let n = 0;
            const poll = setInterval(async () => { const y = await S.api("/api/connections/youtube/channels"); if ((y.status === 200 && (y.body.channels || []).filter((k) => !k.needsReconnect).length > chans.filter((k) => !k.reconnect).length) || ++n > 100) { clearInterval(poll); stop(); paint(); } }, 3000);
            btn.disabled = false;
          };
          const connect = el("button", { class: chans.length || v.removeIsPrimary ? "btn small" : "btn small primary", type: "button" }, chans.length ? "Connect another channel" : "Connect YouTube");
          connect.disabled = !configured || v.blocked;
          connect.addEventListener("click", startConnect(connect));
          const out = [];
          if (v.appLine) {
            const rm = el("button", { class: v.removeIsPrimary ? "btn small primary" : "btn small ghost", type: "button" }, "Remove");
            rm.addEventListener("click", async () => { rm.disabled = true; const d = await S.api("/api/account/connections/youtube/own-app", "DELETE"); if (d.status !== 200) { rm.disabled = false; Sh.toast("Couldn’t remove it. Try again.", true); return; } Sh.toast("Your own Google app was removed. Greenroom’s is used now."); paint(); });
            out.push(el("div", { class: "soonrow" }, el("span", { class: "muted small" }, v.canRemoveOwn ? v.appLine + " \u00b7" : v.appLine), v.canRemoveOwn ? rm : null));
          }
          if (v.problem) out.push(el("p", { class: "small", role: "alert", style: "color:var(--danger)" }, v.problem));
          for (const ch of chans) {
            const off = el("button", { class: "btn small ghost", type: "button" }, "Disconnect");
            off.addEventListener("click", async () => { off.disabled = true; const d = await S.api("/api/connections/youtube/disconnect", "POST", { channelId: ch.id }); if (d.status !== 200) { off.disabled = false; Sh.toast("Couldn’t disconnect. Try again.", true); return; } paint(); });
            const again = ch.reconnect ? el("button", { class: "btn small", type: "button", disabled: v.blocked }, "Reconnect") : null;
            if (again) again.addEventListener("click", startConnect(again));
            out.push(el("div", { class: "soonrow" }, el("b", null, ch.name || ch.id), ch.reconnect ? el("span", { class: "muted small" }, "Needs reconnecting (the Google app changed)") : null, again, off));
          }
          out.push(el("div", { class: "soonrow" }, connect, configured ? null : el("span", { class: "muted small" }, "YouTube isn’t set up on the server yet.")));
          box.replaceChildren(...out);
        } finally { busy = false; }
      }
      paint();
      const off = Changes.on("connections", () => { if (!c.isConnected) { off(); return; } paint(); });
      return c;
    }
    const soon = el("button", { class: "btn small", type: "button", disabled: true }, svc.id === "zoom" ? "Sign in with Zoom" : "Connect YouTube");
    const soonLine = svc.id === "zoom" ? "Coming soon: waiting for Zoom’s review" : "Coming soon: connect from the Mac app for now";
    c.append(el("div", { class: "pad soonrow" }, soon, el("span", { class: "muted small" }, soonLine)));
    if (!vaultReady) { c.append(el("p", { class: "muted pad" }, "Saving your own app isn’t set up on the server yet.")); return c; }
    const zv = svc.id === "zoom" ? R.zoomCard(svc, Date.now()) : null;
    if (zv) {
      c.append(el("p", { class: "pad small " + (zv.connectedOnMac ? "" : "muted") }, zv.macLine));
      if (zv.problem) {
        const rm = el("button", { class: "btn small primary", type: "button" }, "Remove");
        rm.addEventListener("click", async () => { rm.disabled = true; const d = await S.api("/api/account/connections/zoom/own-app/remove", "POST", {}); if (d.status !== 200) { rm.disabled = false; Sh.toast("Couldn\u2019t remove it. Try again.", true); return; } Sh.toast("Your own Zoom app was removed."); redraw(); });
        c.append(el("div", { class: "pad soonrow" }, el("p", { class: "small", role: "alert", style: "color:var(--danger)" }, zv.problem), rm));
      }
    }
    if (svc.ownApp && svc.ownApp.broken) c.append(el("p", { class: "muted pad" }, "The saved details can’t be read any more. Save them again."));
    if (svc.id === "zoom") {
      // Not saved yet: the form is the point of the card, so it is open. Saved: one folded line (the IDs are noise once they work).
      const set = !!(svc.ownApp && svc.ownApp.set);
      if (!set) c.append(el("p", { class: "pad muted small" }, "Paste your Zoom app’s details here, or set them up in the Greenroom Mac app."));
      c.append(ownAppForm(ctx, svc, redraw, !set));
    } else c.append(ownAppForm(ctx, svc, redraw, false));
    return c;
  }

  // Draws into `host`: a heading, then one card per service.
  window.AppConnections = {
    mount(ctx, host) {
      async function draw() {
        const r = await S.api("/api/account/connections");
        host.replaceChildren(el("div", { class: "head" }, el("h2", { id: "connTitle" }, "Connections")), el("p", { class: "muted" }, "Connect once. Every Mac signed in to your Greenroom account uses the same connections, and disconnecting here disconnects them everywhere."));
        if (r.status !== 200) { host.append(el("p", { class: "muted pad" }, "Couldn’t load your connections. Reload to try again.")); return; }
        const open = new Set([...host.querySelectorAll("details[open]")].map((d) => d.parentNode && d.parentNode.getAttribute("aria-label")));
        const grid = el("div", { class: "conns" });
        for (const svc of r.body.services || []) grid.append(card(ctx, svc, draw, r.body.vaultReady));
        host.append(grid);
        for (const d of grid.querySelectorAll("details")) if (open.has(d.parentNode.getAttribute("aria-label"))) d.open = true;
      }
      Changes.on("connections", () => { if (host.isConnected) draw(); });
      return draw();
    },
  };
})();
