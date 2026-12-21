// /app/account/: who is signed in, the Macs signed in to this account (Remove), the Connections (Zoom, YouTube, WorkDrive; connections.js), Sign out (docs/specs/accounts.md A3, A7; workdrive-sharing.md W70).
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;

  async function start() {
    const ctx = await Sh.boot({ page: "account", narrow: true, search: false });
    const c = ctx.content, me = ctx.me, now = Date.now();
    c.classList.add("account-page");
    const out = el("button", { class: "btn", type: "button" }, ctx.icon("logout"), "Sign out");
    out.addEventListener("click", async () => { out.disabled = true; try { await S.signOut(S.SIGNIN); } catch (_) { out.disabled = false; Sh.toast("Couldn’t sign out. Check your connection.", true); } });
    const profile = el("section", { class: "card", id: "profile", "aria-labelledby": "profTitle" },
      el("div", { class: "prof" }, Sh.avatar(me.name, me.email, "big"), el("div", { class: "grow" }, el("h2", { id: "profTitle" }, me.name || me.email || "You"), me.name && me.email ? el("p", { class: "muted" }, me.email) : null), out));
    const macs = el("section", { class: "card", id: "macs", "aria-labelledby": "macsTitle" }, el("div", { class: "head" }, el("h2", { id: "macsTitle" }, "Signed-in Macs")), el("p", { class: "muted" }, "Loading…"));
    const wd = el("section", { class: "card", id: "connections", "aria-labelledby": "connTitle" }, el("div", { class: "head" }, el("h2", { id: "connTitle" }, "Connections")), el("p", { class: "muted" }, "Loading…"));
    const nav = el("nav", { class: "account-nav", "aria-label": "Account sections" }, el("a", { href: "#profile" }, "Profile"), el("a", { href: "#macs" }, "Signed-in Macs"), el("a", { href: "#connections" }, "Connections"));
    c.append(el("h2", { class: "account-title" }, "Account"), el("div", { class: "account-layout" }, nav, el("div", { class: "stack" }, profile, macs, wd)));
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

    // ---- Connections (Zoom, YouTube, WorkDrive): connections.js
    window.AppConnections.mount(ctx, wd);
    drawMacs();
    Changes.on("devices", drawMacs);   // a Mac linked or removed elsewhere
  }
  start();
})();
