// The chooser's code box (S9.14): a code opens what it is for. The audience's code goes to Ask; the team's code asks
// Present or Co-host (the same six digits go on to that page). /?team=CODE (the console's QR) lands here too.
(function () {
  "use strict";
  var API = "https://greenroom-50047860247.development.catalystappsail.in";
  var $ = function (id) { return document.getElementById(id); };
  var input = $("hcode"), form = $("hform"), msg = $("hmsg"), pick = $("teamPick");
  if (!input || !form) return;
  function clean(s) { return String(s || "").replace(/[^0-9]/g, "").slice(0, 6); }
  function group(s) { var c = clean(s); return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c; }
  function say(t, bad) { msg.textContent = t; msg.className = "hmsg" + (bad ? " err" : ""); }
  input.addEventListener("input", function () { var g = group(input.value); if (input.value !== g) input.value = g; pick.hidden = true; say(""); });
  function go(code) {
    if (clean(code).length !== 6) { say("The code has six digits. It is on the host\u2019s screen in Greenroom.", true); return; }
    code = clean(code);
    say("Checking\u2026");
    fetch(API + "/api/questions/code/" + code).then(function (r) { return r.json().then(function (b) { return { s: r.status, b: b }; }); }).then(function (r) {
      if (r.s === 200 && r.b.kind === "audience") { location.href = "/ask/#" + code; return; }
      if (r.s === 200 && r.b.kind === "team") {
        $("teamPresent").href = "/present/#" + code; $("teamCohost").href = "/cohost/#" + code;
        pick.hidden = false; say("This code is for the team. What are you here to do?"); return;
      }
      say(r.s === 429 ? "Too many tries. Wait a minute, then try again." : "That code is not valid. Check it in Greenroom.", true);
    }).catch(function () { say("Can\u2019t reach Greenroom. Check your connection.", true); });
  }
  form.addEventListener("submit", function (e) { e.preventDefault(); go(input.value); });
  var m = /[?&]team=(\d{6})/.exec(location.search);
  if (m) { input.value = group(m[1]); go(m[1]); }
})();
