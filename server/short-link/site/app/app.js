// /app/ landing: signed in -> "Signed in as ..." with Sign out (or on to ?next= when a page sent the person here to sign in);
// signed out -> the sign-in page, remembering where to come back to.
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const $ = (id) => document.getElementById(id);
  async function start() {
    const me = await S.me();
    if (me.error) { $("lede").textContent = "Couldn’t reach Greenroom. Check your connection and reload."; return; }
    if (!me.signedIn) { location.replace(S.signinUrl(S.takeNext(location.search) || S.HOME)); return; }
    const next = S.takeNext(location.search);
    if (next && next !== S.HOME) { location.replace(next); return; }
    $("lede").hidden = true;
    $("who").textContent = S.signedInAs(me);
    $("signedIn").hidden = false;
    $("out").addEventListener("click", async () => {
      $("out").disabled = true;
      try { await S.signOut(S.SIGNIN); } catch (_) { $("out").disabled = false; $("msg").textContent = "Couldn’t sign out. Check your connection."; $("msg").className = "msg err"; }
    });
    $("title").focus({ preventScroll: true });
    library(); devices();
  }

  // The sessions saved to this account: mine, then shared with me.
  async function library() {
    const r = await S.api("/api/library/sessions");
    if (r.status !== 200) return;
    const box = $("sessions"); box.replaceChildren();
    const list = r.body.sessions || [];
    if (!list.length) box.append(S.el("li", { class: "fine" }, "Nothing here yet. A session you end in Greenroom while signed in shows up here."));
    for (const x of list) {
      box.append(S.el("li", null,
        S.el("a", { class: "txt", href: "/app/session/?id=" + encodeURIComponent(x.id) }, x.title),
        S.el("span", { class: "meta" }, [S.when(x.started), x.mine ? "" : "shared by " + (x.owner.name || "someone"), x.youtubeId ? "video" : ""].filter(Boolean).join(" \u00B7 "))));
    }
    $("library").hidden = false;
  }

  // The Macs signed in to this account, each with Remove.
  async function devices() {
    const r = await S.api("/api/account/devices");
    if (r.status !== 200) return;
    const box = $("deviceList"); box.replaceChildren();
    const list = r.body.devices || [];
    if (!list.length) box.append(S.el("li", { class: "fine" }, "No Mac is signed in. In Greenroom, Settings, Account, Sign in."));
    for (const d of list) {
      const rm = S.el("button", { type: "button", class: "btn small" }, "Remove");
      rm.addEventListener("click", async () => {
        rm.disabled = true;
        const x = await S.api("/api/account/devices/" + encodeURIComponent(d.id) + "/revoke", "POST", {});
        if (x.status === 200) devices(); else { rm.disabled = false; $("msg").textContent = "Couldn\u2019t remove it. Try again."; $("msg").className = "msg err"; }
      });
      box.append(S.el("li", null, S.el("span", { class: "txt" }, d.name), S.el("span", { class: "meta" }, d.lastSeen ? "last used " + S.when(d.lastSeen) : "never used"), rm));
    }
    $("devices").hidden = false;
  }
  start();
})();
