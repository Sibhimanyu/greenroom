// /app/signin/: sends anyone already signed in on to ?next=, else shows the Catalyst sign-in form. Not a place anyone is left stuck:
// if the form cannot load, the page says so and offers a retry.
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const msg = document.getElementById("msg");
  const next = S.safeNext(new URLSearchParams(location.search).get("next"));
  function say(text, bad) { msg.textContent = text; msg.className = "msg" + (bad ? " err" : ""); }
  // Localhost demo only (/greenroom/preview/wa/app/signin/#demo): the Catalyst form cannot load there, so draw what it looks like for review.
  function demoForm() {
    const box = document.getElementById("signinBox");
    box.dataset.state = "ready"; box.replaceChildren();
    for (const n of ["Continue with Zoho", "Continue with Google"]) { const b = document.createElement("button"); b.type = "button"; b.className = "btn pbtn"; b.textContent = n; box.append(b); }
  }
  async function start() {
    say("");
    if (window.AppRules && window.AppRules.demoMode(location.hostname, location.hash, null)) { demoForm(); return; }
    const me = await S.me();
    if (me.signedIn) { location.replace(next); return; }
    say("Loading sign-in…");
    try { await S.mount("signinBox", next); say(""); }
    catch (_) {
      document.getElementById("signinBox").dataset.state = "error";
      say("Couldn’t load the sign-in form. Check your connection.", true);
      const b = document.createElement("button"); b.type = "button"; b.className = "btn"; b.textContent = "Try again";
      b.addEventListener("click", () => { b.remove(); start(); });
      msg.after(b);
    }
  }
  document.getElementById("title").focus({ preventScroll: true });
  start();
})();
