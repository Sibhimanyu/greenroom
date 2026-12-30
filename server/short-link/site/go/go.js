// /go/: says whether the room is open, and takes people to its call. No sign-in. ES5 and XMLHttpRequest, for old phones.
"use strict";
(function () {
  var G = window.GoRules;
  var el = function (id) { return document.getElementById(id); };
  var name = G.name(location.hash), s = { state: name ? "looking" : "unknown", title: "" }, timer = 0, joining = false, asked = 0;

  function call(method, path, done) {
    var x = new XMLHttpRequest();
    x.open(method, path, true);
    x.setRequestHeader("X-Room-Name", name);
    x.timeout = 10000;
    x.onreadystatechange = function () {
      if (x.readyState !== 4) return;
      var body = null;
      try { body = JSON.parse(x.responseText); } catch (e) {}
      done(x.status, body || {});
    };
    x.send();
  }

  function draw(problem) {
    var v = G.view(s), pic = el("pic");
    if (el("title").textContent !== v.title) el("title").textContent = v.title;
    el("line").textContent = v.line;
    el("join").hidden = !v.join;
    el("join").disabled = joining;
    el("problem").textContent = problem || "";
    // While the first answer is on its way the mark stands for the words, which are still read out.
    var waiting = s.state === "looking" && !problem;
    el("line").className = waiting ? "visually" : "";
    if (!waiting) window.GrLoad.ready();
    var src = v.picture ? "/shared/pictures/" + v.picture + ".jpg" : "";
    if (src && pic.getAttribute("src") !== src) pic.setAttribute("src", src);
    pic.hidden = !src;
    document.title = s.title ? s.title + " - Greenroom" : "Greenroom";
  }

  function look() {
    clearTimeout(timer);
    if (!name || document.hidden) return;
    var mine = ++asked;
    call("GET", "/api/go", function (status, body) {
      if (mine !== asked) return;
      if (status === 200) { s = { state: body.open ? "open" : "shut", title: String(body.title || "") }; draw(); }
      else if (status === 404) { s = { state: "unknown", title: "" }; draw(); return; }
      else draw(status === 429 ? "" : "Can\u2019t reach Greenroom. Trying again.");
      timer = setTimeout(look, G.wait(status, Math.random()));
    });
  }

  el("join").onclick = function () {
    if (joining) return;
    joining = true;
    draw();
    call("POST", "/api/go/join", function (status, body) {
      joining = false;
      var url = status === 200 ? G.address(body.url) : "";
      if (url) { draw(); location.href = url; return; }
      if (status === 409) { s.state = "shut"; draw(); return look(); }
      if (status === 404) { s = { state: "unknown", title: "" }; return draw(); }
      draw(status === 429 ? "Too many tries. Wait a moment." : "That did not work. Try again.");
    });
  };

  document.addEventListener("visibilitychange", function () { if (!document.hidden && s.state !== "unknown") look(); });
  window.addEventListener("pageshow", function (e) { if (e.persisted) look(); });   // back from the call
  window.addEventListener("hashchange", function () { location.reload(); });
  draw();
  look();
})();
