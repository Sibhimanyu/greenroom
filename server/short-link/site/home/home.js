// The chooser's code box (S9.14): a code opens what it is for. The audience's code goes to Ask; the team's code shows
// only Present and Co-host (the same six digits go on to that page). A code in the address (/?team=CODE from the console's QR,
// and the older /?c=CODE and /#CODE) is read the same way; a code that is over or wrong stays here and says so.
(function () {
  "use strict";
  var API = "https://greenroom-50047860247.development.catalystappsail.in";
  var $ = function (id) { return document.getElementById(id); };
  var input = $("hcode"), form = $("hform"), msg = $("hmsg"), title = $("homeTitle"), lede = $("homeLede");
  if (!input || !form) return;
  var TITLE = title.textContent, LEDE = lede.textContent;
  // One view at a time: the code box with all three ways in, or (for a team code) just the two a team code opens.
  function showTeam(code) {
    var on = !!code;
    form.hidden = on; msg.hidden = on; $("allPicks").hidden = on; $("teamPick").hidden = !on;
    title.textContent = on ? "You\u2019re on the team" : TITLE;
    lede.textContent = on ? "Code " + group(code) + ". What are you here to do?" : LEDE;
    if (on) title.focus();
  }
  function clean(s) { return String(s || "").replace(/[^0-9]/g, "").slice(0, 6); }
  function group(s) { var c = clean(s); return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c; }
  function say(t, bad) { msg.textContent = t; msg.className = "hmsg" + (bad ? " err" : ""); }
  input.addEventListener("input", function () { var g = group(input.value); if (input.value !== g) input.value = g; say(""); });
  function go(code) {
    if (clean(code).length !== 6) { say("The code has six digits. It is on the host\u2019s screen in Greenroom.", true); return; }
    code = clean(code);
    say("Checking\u2026");
    fetch(API + "/api/questions/code/" + code).then(function (r) { return r.json().then(function (b) { return { s: r.status, b: b }; }); }).then(function (r) {
      if (r.s === 200 && r.b.kind === "audience") { location.href = "/ask/#" + code; return; }
      if (r.s === 200 && r.b.kind === "team") {
        $("teamPresent").href = "/present/#" + code; $("teamCohost").href = "/cohost/#" + code;
        say(""); showTeam(code); return;
      }
      say(r.s === 429 ? "Too many tries. Wait a minute, then try again." : r.b && r.b.ended ? "That session has ended. Ask the host for the new code." : "That code is not valid. Check it in Greenroom.", true);
    }).catch(function () { say("Can\u2019t reach Greenroom. Check your connection.", true); });
  }
  form.addEventListener("submit", function (e) { e.preventDefault(); go(input.value); });
  $("teamBack").addEventListener("click", function () { showTeam(null); input.value = ""; say(""); input.focus(); });
  var m = /[?&](?:team|c)=([0-9+ %-]{6,12})/.exec(location.search) || /^#([0-9 %-]{6,12})$/.exec(location.hash);
  var given = m ? clean(m[1].replace(/%20/g, "")) : "";
  if (given.length === 6) {
    // Out of the address, so a bookmark or the browser's suggestion of this page is the plain home page.
    try { history.replaceState(null, "", "/"); } catch (_) {}
    input.value = group(given); go(given);
  }
})();
