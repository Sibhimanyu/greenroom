// /app/link/?d=<device code>: the page the Lab Mac app opens in the browser to sign in (docs/specs/accounts.md A3, on Lab's own address).
// Signed out -> Lab's sign-in, coming back here. An account that may not use Lab is told so. Else Allow, and the Mac, which is polling,
// gets its token. Nothing here leads out of Lab.
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const $ = (id) => document.getElementById(id);
  const d = new URLSearchParams(location.search).get("d") || "";
  const here = "/app/link?d=" + d;
  const AGAIN = "Go back to Greenroom Lab and press Sign in again.";

  function page(title, text) {
    $("title").textContent = title; $("lede").textContent = text;
    $("ask").hidden = true; $("msg").textContent = "";
  }
  const expired = () => { page("This sign-in ran out", AGAIN); $("acct").hidden = true; };
  const done = () => { page("You’re signed in", "Go back to Greenroom Lab."); $("acct").hidden = true; };
  // Which account this is, and the way to another one.
  function account(me) {
    $("who").textContent = "Signed in as " + (me.email || me.name || "you");
    $("acct").hidden = false;
    $("other").addEventListener("click", async () => {
      try { await S.signOut(S.signinUrl(here)); } catch (_) { $("msg").textContent = "Couldn’t sign out. Check your connection."; $("msg").className = "msg err"; }
    });
  }
  function refused(domains) {
    page("This account can’t use Greenroom Lab", domains && domains.length ? "It is for " + domains.map((x) => "@" + x).join(" or ") + " accounts." : "");
    $("other").className = "btn primary";   // now the one thing to do
  }

  async function start() {
    $("title").focus({ preventScroll: true });
    if (!/^[0-9a-f]{40}$/.test(d)) return page("This link is not complete", AGAIN);
    const me = await S.sure(() => S.me());
    if (me.error) return page("Couldn’t reach Greenroom Lab", "Check your connection and reload this page.");
    if (!me.signedIn) return location.replace(S.signinUrl(here));
    account(me);
    // Lab says first whether this account may use it.
    const may = await S.api("/api/labs");
    if (may.status === 403 && may.body.code === "labs_domain") return refused(may.body.domains);
    const r = await S.api("/api/account/link/" + d + "?peek=1");
    if (r.status === 404) return expired();
    if (may.status !== 200 || r.status !== 200) return page("Couldn’t check this sign-in", "Reload this page to try again.");
    if (r.body.state === "approved") return done();

    page("Sign in to Greenroom Lab on this Mac?", "");
    $("device").textContent = r.body.name || "A Mac";
    $("codeBox").hidden = !r.body.userCode;
    $("code").textContent = r.body.userCode || "";
    $("ask").hidden = false;
    $("notme").addEventListener("click", () => page("Nothing was signed in", "You can close this tab."));
    $("allow").addEventListener("click", async () => {
      $("allow").disabled = $("notme").disabled = true; $("msg").textContent = "";
      const a = await S.api("/api/account/link/" + d + "/approve", "POST", {});
      if (a.status === 200) return done();
      if (a.status === 404) return expired();
      if (a.status === 403 && a.body.code === "labs_domain") return refused(a.body.domains);
      $("allow").disabled = $("notme").disabled = false;
      $("msg").textContent = a.body.error || "Couldn’t sign in. Check your connection and try again.";
      $("msg").className = "msg err";
    });
  }
  start();
})();
