// A publish moved on between this page and one of its files (the service refused the old name): load the page again, once for
// this load and no more than three times a minute. The service writes it into every Rooms page (appsail/named.js).
(function () {
  "use strict";
  var done = false;
  addEventListener("error", function (e) {
    var t = e.target, tag = t && t.tagName;
    if (done || (tag !== "SCRIPT" && !(tag === "LINK" && t.rel === "stylesheet"))) return;
    if (!/[?&]v=[0-9a-f]{12}$/.test(t.src || t.href)) return;
    var tries;
    try {
      var was = JSON.parse(sessionStorage.getItem("gr.reload") || "[0,0]"), now = Date.now();
      if (now - was[0] > 60000) was = [now, 0];
      if (was[1] >= 3) return;
      tries = was[1];
      sessionStorage.setItem("gr.reload", JSON.stringify([was[0], tries + 1]));
    } catch (_) { return; }   // nowhere to count: better a plain page than a loop
    done = true;
    setTimeout(function () { location.reload(); }, 1000 * tries);   // a publish may still be going round
  }, true);
})();
