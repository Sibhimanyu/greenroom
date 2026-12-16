// The home page: one code box. The code is checked, then only what it allows is offered (S9.14): the audience's code goes
// straight to Ask; the team's code asks Present or Co-host. The page it opens takes the code from its address and
// checks it again itself, so it never asks for the code again. A code in the address (/?team=CODE from the console's QR, and the
// older /?c=CODE and /#CODE) is checked the same way; a code that is over or wrong stays here and says so.
// index.html is a bootstrap that never changes (Slate caches it for a year) and loads only this file, so this file loads rules.js itself, with a fresh ?t=.
(function () {
  "use strict";
  // The server a code lives on (production first, then development) is decided by shared/api.js, loaded here with a fresh ?t=.
  if (window.HomeRules && window.GreenroomApi) return start();
  var left = 2;
  function loaded() { if (--left === 0) start(); }
  function failed() { var m = document.getElementById("hmsg"); if (m) { m.textContent = "Couldn\u2019t load the page. Check your connection and reload."; m.className = "hmsg err"; } }
  ["/home/rules.js", "/shared/api.js"].forEach(function (src) {
    var s = document.createElement("script"); s.src = src + "?t=" + Date.now(); s.onload = loaded; s.onerror = failed;
    document.body.appendChild(s);
  });
  function start() {
  var R = window.HomeRules;
  var $ = function (id) { return document.getElementById(id); };
  var input = $("hcode"), form = $("hform"), msg = $("hmsg"), title = $("homeTitle"), lede = $("homeLede");
  if (!input || !form || !R) return;
  var TITLE = title.textContent, LEDE = lede.textContent;
  // One view at a time: the code box, or the choice a team code has.
  function showChoice(code) {
    var on = !!code;
    form.hidden = on; msg.hidden = on; $("teamPick").hidden = !on;
    title.textContent = on ? "You’re on the team" : TITLE;
    lede.textContent = on ? "Code " + R.groupCode(code) + ". What are you here to do?" : LEDE;
    if (on) title.focus();
  }
  function say(t, bad) { msg.textContent = t; msg.className = "hmsg" + (bad ? " err" : ""); }
  function busy(on) { $("hgo").disabled = on; input.readOnly = on; }
  function leave(path) { location.href = path; }
  input.addEventListener("input", function () { var g = R.groupCode(input.value); if (input.value !== g) input.value = g; say(""); });
  function go(raw) {
    var code = R.cleanCode(raw);
    if (!R.isCode(code)) { say("The code has six digits. It is on the host’s screen in Greenroom.", true); return; }
    say("Checking…"); busy(true);
    window.GreenroomApi.find(code).then(function (f) { return { s: f.status, b: f.body || {} }; }).then(function (r) {
      var n = r.s === 200 ? R.next(r.b.kind, code) : { step: "none" };
      if (n.step === "go") { say("Opening…"); leave(n.path); return; }
      busy(false);
      if (n.step === "choose") {
        $("pickPresent").href = R.pathFor(R.OPTIONS.present, code); $("pickCohost").href = R.pathFor(R.OPTIONS.cohost, code);
        say(""); showChoice(code); return;
      }
      say(R.errorFor(r.s, r.b), true);
    }).catch(function () { busy(false); say("Can’t reach Greenroom. Check your connection.", true); });
  }
  form.addEventListener("submit", function (e) { e.preventDefault(); go(input.value); });
  ["pickPresent", "pickCohost"].forEach(function (id) {
    $(id).addEventListener("click", function (e) {
      if (e.metaKey || e.ctrlKey || e.shiftKey || e.button) return;
      e.preventDefault(); leave($(id).getAttribute("href"));
    });
  });
  $("teamBack").addEventListener("click", function () { showChoice(null); input.value = ""; say(""); input.focus(); });
  var given = R.codeFromAddress(location.search, location.hash);
  if (given) {
    // Out of the address, so a bookmark or the browser's suggestion of this page is the plain home page.
    try { history.replaceState(null, "", "/"); } catch (_) {}
    input.value = R.groupCode(given); go(given);
  }
  }
})();
