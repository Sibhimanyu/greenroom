// /app/link?d=<device code> while ROOMS_FRONT is on: app/link/link.js in the Rooms look. The page a Mac opens to sign in.
// Signed out -> the sign-in page, coming back here. Signed in -> "Link <device name>?" and a button; the Mac, which is polling, gets its token.
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const $ = (id) => document.getElementById(id);
  const say = (text, bad) => { $("msg").textContent = text; $("msg").className = bad ? "problem" : ""; };
  const d = new URLSearchParams(location.search).get("d") || "";

  async function start() {
    $("title").focus({ preventScroll: true });
    // Local-only visual demo; no account or device is changed.
    if ((location.hostname === "localhost" || location.hostname === "127.0.0.1" || location.hostname === "[::1]") && location.hash === "#demo") {
      $("lede").textContent = "Signed in as Ada Lovelace (ada@example.org).";
      $("device").textContent = "Link “Ada’s MacBook Pro” to your account?";
      $("code").textContent = "Greenroom on your Mac shows the code RKJW-7TQP.";
      $("ask").hidden = false;
      $("link").addEventListener("click", () => { $("ask").hidden = true; $("title").textContent = "Linked"; $("lede").textContent = "This Mac is signed in now. You can close this tab."; });
      return;
    }
    if (!/^[0-9a-f]{40}$/.test(d)) { $("lede").textContent = "This link is not complete. Start again from Greenroom on your Mac (Settings, Account, Sign in)."; return; }
    const me = await S.me();
    if (me.error) { $("lede").textContent = "Couldn’t reach Greenroom. Check your connection and reload."; return; }
    if (!me.signedIn) { location.replace(S.signinUrl("/app/link?d=" + d)); return; }
    const r = await S.api("/api/account/link/" + d + "?peek=1");
    if (r.status === 404) { $("lede").textContent = "This link has expired. Start again from Greenroom on your Mac (Settings, Account, Sign in)."; return; }
    if (r.status !== 200) { $("lede").textContent = "Couldn’t check the link. Reload to try again."; return; }
    if (r.body.state === "approved") { $("lede").textContent = "That Mac is linked. You can close this tab."; return; }
    $("lede").textContent = S.signedInAs(me) + ".";
    $("device").textContent = "Link “" + (r.body.name || "this Mac") + "” to your account?";
    $("code").textContent = r.body.userCode ? "Greenroom on your Mac shows the code " + r.body.userCode + "." : "";
    $("ask").hidden = false;
    $("link").addEventListener("click", async () => {
      $("link").disabled = true; say("");
      const a = await S.api("/api/account/link/" + d + "/approve", "POST", {});
      if (a.status === 200) {
        $("ask").hidden = true; $("title").textContent = "Linked";
        $("lede").textContent = "This Mac is signed in now. You can close this tab.";
      } else if (a.status === 404) { $("ask").hidden = true; $("lede").textContent = "This link has expired. Start again from Greenroom on your Mac."; }
      else { $("link").disabled = false; say(a.body.error || "Couldn’t link. Check your connection and try again.", true); }
    });
  }
  start();
})();
