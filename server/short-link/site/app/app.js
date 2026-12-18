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
  }
  start();
})();
