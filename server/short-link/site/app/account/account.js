// /app/account/: who is signed in, the Macs signed in to this account (Remove), the WorkDrive connection, Sign out (docs/specs/accounts.md A3, A7; workdrive-sharing.md W70).
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;

  async function start() {
    const ctx = await Sh.boot({ page: "account", narrow: true, search: false });
    const c = ctx.content, me = ctx.me, now = Date.now();
    const out = el("button", { class: "btn", type: "button" }, ctx.icon("logout"), "Sign out");
    out.addEventListener("click", async () => { out.disabled = true; try { await S.signOut(S.SIGNIN); } catch (_) { out.disabled = false; Sh.toast("Couldn’t sign out. Check your connection.", true); } });
    const profile = el("section", { class: "card", "aria-labelledby": "profTitle" },
      el("div", { class: "prof" }, Sh.avatar(me.name, me.email, "big"), el("div", { class: "grow" }, el("h2", { id: "profTitle" }, me.name || me.email || "You"), me.name && me.email ? el("p", { class: "muted" }, me.email) : null), out));
    const macs = el("section", { class: "card", id: "macs", "aria-labelledby": "macsTitle" }, el("div", { class: "head" }, el("h2", { id: "macsTitle" }, "Signed-in Macs")), el("p", { class: "muted" }, "Loading…"));
    const wd = el("section", { class: "card", id: "workdrive", "aria-labelledby": "wdTitle" }, el("div", { class: "head" }, el("h2", { id: "wdTitle" }, "WorkDrive")), el("p", { class: "muted" }, "Loading…"));
    c.append(el("div", { class: "stack" }, profile, macs, wd));
    c.focus({ preventScroll: true });
    if (location.hash === "#macs") macs.scrollIntoView();

    // ---- Macs
    async function drawMacs() {
      const r = await S.api("/api/account/devices");
      const body = r.status === 200 ? (r.body.devices || []) : null;
      macs.replaceChildren(el("div", { class: "head" }, el("h2", { id: "macsTitle" }, "Signed-in Macs")));
      if (body === null) { macs.append(el("p", { class: "muted" }, "Couldn’t load your Macs. Reload to try again.")); return; }
      if (!body.length) { macs.append(el("p", { class: "muted" }, "No Mac is signed in. In Greenroom on your Mac, open Settings, Account, then Sign in.")); return; }
      const ul = el("ul", { class: "list" });
      for (const d of body) {
        const rm = el("button", { class: "btn small", type: "button", "aria-label": "Remove " + d.name }, "Remove");
        rm.addEventListener("click", async () => {
          rm.disabled = true;
          const x = await S.api("/api/account/devices/" + encodeURIComponent(d.id) + "/revoke", "POST", {});
          if (x.status === 200) { Sh.toast(d.name + " was removed."); drawMacs(); } else { rm.disabled = false; Sh.toast("Couldn’t remove it. Try again.", true); }
        });
        ul.append(el("li", null, el("span", { class: "av t0", "aria-hidden": "true" }, ctx.icon("laptop")), el("div", { class: "grow" }, el("b", null, d.name), el("span", null, R.lastSeenLabel(d.lastSeen, now))), d.current ? el("span", { class: "badge" }, "This device") : null, rm));
      }
      macs.append(ul, el("p", { class: "muted pad" }, "A removed Mac is signed out the next time it connects."));
    }

    // ---- WorkDrive
    let poll = 0;
    async function drawWd() {
      const r = await S.api("/api/workdrive/status");
      const st = r.status === 200 ? r.body : null;
      wd.replaceChildren(el("div", { class: "head" }, el("h2", { id: "wdTitle" }, "WorkDrive")));
      if (!st) { wd.append(el("p", { class: "muted" }, "Couldn’t check WorkDrive. Reload to try again.")); return; }
      if (!st.configured) { wd.append(el("p", { class: "muted" }, "WorkDrive isn’t set up on the server yet.")); return; }
      wd.append(el("p", { class: "status " + (st.connected ? "on" : "off") }, st.connected ? "Connected" : "Not connected"),
        el("p", { class: "muted" }, st.connected ? "Sessions you share with Can edit are kept in your WorkDrive, and only the people you share with can get to them." : "Connect once so you can share a full, editable session from the Mac app. Recordings go to your own WorkDrive."));
      if (st.connected) {
        const off = el("button", { class: "btn small", type: "button" }, "Disconnect");
        off.addEventListener("click", async () => { off.disabled = true; const x = await S.api("/api/workdrive/disconnect", "POST", {}); if (x.status === 200) { Sh.toast("WorkDrive was disconnected."); drawWd(); } else { off.disabled = false; Sh.toast("Couldn’t disconnect. Try again.", true); } });
        wd.append(el("div", { class: "pad" }, off));
      } else {
        const on = el("button", { class: "btn primary", type: "button" }, ctx.icon("link"), "Connect WorkDrive");
        on.addEventListener("click", async () => {
          on.disabled = true;
          const x = await S.api("/api/workdrive/connect", "POST", {});
          if (x.status !== 200 || !x.body.url) { on.disabled = false; Sh.toast(x.body.error || "Couldn’t start. Try again.", true); return; }
          window.open(x.body.url, "_blank", "noopener");
          clearInterval(poll); let n = 0;
          poll = setInterval(async () => { const y = await S.api("/api/workdrive/status"); if ((y.body && y.body.connected) || ++n > 100) { clearInterval(poll); drawWd(); } }, 3000);
          on.disabled = false;
        });
        wd.append(el("div", { class: "pad" }, on));
      }
    }
    drawMacs(); drawWd();
  }
  start();
})();
