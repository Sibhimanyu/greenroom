// The home page: six code boxes (3 + 3), or a QR scan. The code is checked, then only what it allows is offered (S9.14): the audience's code goes
// straight to Ask; the presenter's code goes straight to Present (there is no choice screen: the crew joins by invite at /cohost/). The page it opens takes the code from its address and
// checks it again itself, so it never asks for the code again. A code in the address (/?team=CODE from the console's QR, and the
// older /?c=CODE and /#CODE) is checked the same way; a code that is over or wrong stays here and says so.
// index.html is a bootstrap that never changes (Slate caches it for a year) and loads only this file, so this file loads rules.js itself, with a fresh ?t=.
(function () {
  "use strict";
  // The server a code lives on (production first, then development) is decided by shared/api.js, loaded here with a fresh ?t=.
  var rooms = !!document.getElementById("roomsLink");   // the Rooms front page (front.html)
  if (window.HomeRules && window.GreenroomApi && window.GreenroomFlow && (!rooms || window.RoomsCode)) return start();
  var need = ["/home/rules.js", "/shared/api.js", "/shared/flow.js", "/shared/enter.js"].concat(rooms ? ["/rooms/code.js"] : []), left = need.length;
  function loaded() { if (--left === 0) start(); }
  function failed() { var m = document.getElementById("hmsg"); if (m) { m.textContent = "Couldn\u2019t load the page. Check your connection and reload."; m.className = "gj-msg err"; } }
  need.forEach(function (src) {
    var s = document.createElement("script"); s.src = src + "?t=" + Date.now(); s.onload = loaded; s.onerror = failed;
    document.body.appendChild(s);
  });
  function start() {
  var R = window.HomeRules, Flow = window.GreenroomFlow, state = Flow.start("");
  var $ = function (id) { return document.getElementById(id); };
  var input = $("hcode"), boxesEl = $("hboxes"), form = $("hform"), msg = $("hmsg");
  if (!input || !form || !R) return;
  var hasCam = !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia) && window.isSecureContext !== false;
  // Scanning is for a phone held up to the screen; a laptop types the code.
  $("scanWrap").hidden = !(hasCam && window.matchMedia && window.matchMedia("(pointer: coarse)").matches);
  function say(t, bad) { msg.textContent = t; msg.className = "gj-msg" + (bad ? " err" : ""); }
  function busy(on) { $("hgo").disabled = on; boxes.forEach(function (b) { b.readOnly = on; }); }
  function leave(path) { if (window.GreenroomEnter) window.GreenroomEnter(path); else location.href = path; }
  // ---- the code: six boxes, as on the presenter and audience pages. The hidden #hcode holds the joined value.
  var boxes = [];
  for (var i = 0; i < 6; i++) {
    var b = document.createElement("input");
    b.type = "text"; b.maxLength = 6; b.inputMode = "numeric"; b.autocomplete = i === 0 ? "one-time-code" : "off"; b.spellcheck = false;
    b.setAttribute("pattern", "[0-9 ]*"); b.setAttribute("autocorrect", "off"); b.setAttribute("aria-label", "Digit " + (i + 1));
    boxesEl.appendChild(b); boxes.push(b);
  }
  function getCode() { return boxes.map(function (x) { return x.value; }).join(""); }
  function syncCode() { input.value = getCode(); if (state.code !== getCode()) state = Flow.step(state, { type: "edit", code: getCode() }); boxes.forEach(function (x) { x.classList.toggle("has", !!x.value); }); boxesEl.classList.remove("bad"); }
  function setCodeValue(c) { var v = R.cleanCode(c); boxes.forEach(function (x, k) { x.value = v[k] || ""; }); syncCode(); }
  // Fills from box `from`; when the sixth digit is in, the code is submitted.
  function fillBoxes(str, from) {
    var c = R.cleanCode(str);
    for (var k = 0; k < c.length && from + k < 6; k++) boxes[from + k].value = c[k];
    syncCode(); boxes[Math.min(from + c.length, 5)].focus();
    if (R.isCode(getCode())) go(getCode());
  }
  boxes.forEach(function (b, i) {
    b.addEventListener("input", function () {
      var v = R.cleanCode(b.value); b.value = ""; say("");
      if (!v) { boxes[i].value = ""; syncCode(); return; }
      if (v.length === 1) boxes[i].value = "";
      fillBoxes(v, i);
    });
    b.addEventListener("keydown", function (e) {
      if (e.key === "Backspace" && !b.value && i > 0) { e.preventDefault(); boxes[i - 1].value = ""; syncCode(); boxes[i - 1].focus(); }
      else if (e.key === "ArrowLeft" && i > 0) { e.preventDefault(); boxes[i - 1].focus(); }
      else if (e.key === "ArrowRight" && i < 5) { e.preventDefault(); boxes[i + 1].focus(); }
    });
    b.addEventListener("focus", function () { b.select(); });
    b.addEventListener("paste", function (e) {
      var t = (e.clipboardData || window.clipboardData).getData("text"); e.preventDefault();
      if (R.cleanCode(t).length === 6) { setCodeValue(""); fillBoxes(t, 0); } else fillBoxes(t, i);
    });
  });
  // Setting #hcode from outside (a script, autofill) fills the boxes.
  input.addEventListener("input", function () { setCodeValue(input.value); say(""); });
  // code -> look up what it is for -> Present or Ask (shared/flow.js). A late answer, or one for a code since changed, does nothing.
  function go(raw, straight) {
    var code = R.cleanCode(raw);
    if (!R.isCode(code)) { say(rooms ? window.RoomsCode.SHORT : "The code has six digits. It is on the host\u2019s screen in Greenroom.", true); boxesEl.classList.add("bad"); boxes[Math.min(code.length, 5)].focus(); return; }
    if (state.at === "looking" && state.code === code) return;
    setCodeValue(code);
    state = Flow.step(state, { type: "submit", code: code });
    var attempt = state.attempt;
    say("Checking\u2026"); busy(true);
    var failed = function (message) {
      state = Flow.step(state, { type: "failed", attempt: attempt, message: message });
      if (state.attempt !== attempt) return;
      busy(false); say(state.error, true); boxesEl.classList.add("bad");   // the code stays as typed
    };
    // Rooms' front page says what the boxes on Your rooms say (rooms/code.js).
    if (rooms) return window.RoomsCode.check(code, window.GreenroomApi.find).then(function (a) {
      if (state.attempt !== attempt) return;
      if (a.error) return failed(a.error);
      if (a.helper) return leave(R.helperPath(code));
      var n = R.next(a.kind, code);
      state = Flow.step(state, { type: "found", attempt: attempt, kind: a.kind });
      say("");
      leave(straight && n.option.id === "present" ? straight : n.path);
    });
    window.GreenroomApi.find(code).then(function (r) {
      if (state.attempt !== attempt) return;
      var n = r.status === 200 ? R.next((r.body || {}).kind, code) : { step: "none" };
      if (n.step !== "go") {
        var no = function () { failed(R.errorFor(r.status, r.body || {})); };
        // Not a code anybody asks or presents with: it may be a Rooms helper code, which has its own page.
        if (r.status !== 404 || (r.body || {}).ended) { no(); return; }
        fetch("/api/rooms/helper/" + code, { cache: "no-store" }).then(function (h) {
          if (state.attempt !== attempt) return;
          if (h.ok) leave(R.helperPath(code)); else no();
        }).catch(no);
        return;
      }
      state = Flow.step(state, { type: "found", attempt: attempt, kind: r.body.kind });
      say("");
      // A scanned /present/ or an old /cohost/ link: that page, after the same check (an old crew QR lands on the crew sign-in page).
      if (straight && n.option.id === "present") leave(straight); else leave(n.path);
    }).catch(function () { failed("Can\u2019t reach Greenroom. Check your connection."); });
  }
  form.addEventListener("submit", function (e) { e.preventDefault(); go(input.value); });

  // ---- scan a QR code (the audience page's scanner): the camera opens full screen, a Greenroom link or code runs the typed-code check.
  var sheet = $("sheet"), cam = $("cam"), stream = null, scanning = false, detector = null, canvas = null, opener = null, errTimer = null;
  var IDLE = "Point the camera at the QR code on the screen.";
  var HOSTS = [location.host].concat(((window.GreenroomApi && [window.GreenroomApi.PROD, window.GreenroomApi.DEV]) || []).filter(Boolean).map(function (o) { return String(o).replace(/^https?:\/\//, ""); }));
  function scanSay(t, bad) { var m = $("scanMsg"); m.textContent = t; m.classList.toggle("err", !!bad); }
  function loadJsQR() {
    if (window.jsQR) return Promise.resolve();
    return new Promise(function (res, rej) {
      var s = document.createElement("script"); s.src = "/ask/vendor/jsqr.js?t=" + Date.now(); s.onload = res; s.onerror = rej; document.head.appendChild(s);
    });
  }
  function openScanner() {
    opener = document.activeElement;
    scanSay("Starting the camera\u2026");
    sheet.hidden = false; $("scanCancel").focus();
    var want = { video: { facingMode: { ideal: "environment" }, width: { ideal: 1280 } }, audio: false };
    navigator.mediaDevices.getUserMedia(want).catch(function (e) {
      if (e && e.name === "OverconstrainedError") return navigator.mediaDevices.getUserMedia({ video: true, audio: false });
      throw e;
    }).then(function (s) {
      if (sheet.hidden) { s.getTracks().forEach(function (t) { t.stop(); }); return; }
      stream = s; cam.srcObject = s;
      return cam.play().then(startDecoding);
    }).catch(function (e) {
      var n = e && e.name;
      if (sheet.hidden) return;
      if (n === "NotAllowedError" || n === "SecurityError") scanSay("The camera is blocked. Allow it in your browser settings, or type the code.", true);
      else if (n === "NotFoundError" || n === "DevicesNotFoundError") scanSay("No camera found. Type the code instead.", true);
      else scanSay("The camera would not start. Type the code instead.", true);
    });
  }
  function startDecoding() {
    if ("BarcodeDetector" in window) { try { detector = new window.BarcodeDetector({ formats: ["qr_code"] }); } catch (e) { detector = null; } }
    return (detector ? Promise.resolve() : loadJsQR()).then(function () { scanSay(IDLE); scanning = true; tick(); }).catch(function () {
      scanSay("The scanner could not load. Type the code instead.", true);
    });
  }
  function decode() {
    if (detector) return detector.detect(cam).then(function (r) { return r && r[0] ? r[0].rawValue : null; }).catch(function () { return null; });
    var w = cam.videoWidth, h = cam.videoHeight;
    if (!w || !h) return Promise.resolve(null);
    var k = Math.min(1, 640 / Math.max(w, h));
    canvas = canvas || document.createElement("canvas");
    canvas.width = Math.round(w * k); canvas.height = Math.round(h * k);
    var ctx = canvas.getContext("2d", { willReadFrequently: true });
    ctx.drawImage(cam, 0, 0, canvas.width, canvas.height);
    var img = ctx.getImageData(0, 0, canvas.width, canvas.height);
    var hit = window.jsQR(img.data, img.width, img.height, { inversionAttempts: "dontInvert" });
    return Promise.resolve(hit ? hit.data : null);
  }
  function tick() {
    if (!scanning) return;
    decode().then(function (raw) {
      if (!scanning) return;
      if (raw) {
        var helper = R.helperScan(raw, HOSTS);
        if (helper) { closeScanner(true); leave(helper); return; }
        var t = R.scanTarget(raw, HOSTS), c = t.code;
        if (c) { closeScanner(true); setCodeValue(c); go(c, t.path); return; }
        scanSay("That isn\u2019t a Greenroom code.", true);
        clearTimeout(errTimer); errTimer = setTimeout(function () { if (scanning) scanSay(IDLE); }, 2500);
      }
      setTimeout(tick, 120);
    });
  }
  function closeScanner(scanned) {
    scanning = false; detector = null; clearTimeout(errTimer);
    if (stream) { stream.getTracks().forEach(function (t) { t.stop(); }); stream = null; }
    cam.srcObject = null; sheet.hidden = true;
    if (scanned !== true && opener && opener.focus) opener.focus();
  }
  $("scan").addEventListener("click", openScanner);
  $("scanCancel").addEventListener("click", function () { closeScanner(); });
  document.addEventListener("keydown", function (e) { if (e.key === "Escape" && !sheet.hidden) closeScanner(); });
  document.addEventListener("visibilitychange", function () { if (document.hidden && !sheet.hidden) closeScanner(); });
  window.addEventListener("pagehide", function () { if (!sheet.hidden) closeScanner(); });
  var given = R.codeFromAddress(location.search, location.hash);
  if (given) {
    // Out of the address, so a bookmark or the browser's suggestion of this page is the plain home page.
    try { history.replaceState(null, "", "/"); } catch (_) {}
    setCodeValue(given); go(given);
  }
  }
})();

// The account corner: "Sign in" top right for someone signed out; for someone signed in, "Your sessions" and an avatar menu. The code box above
// never needs an account, so a failed lookup just leaves "Sign in" there. (Plain DOM calls; the name goes in as text.)
(function () {
  "use strict";
  var box = document.getElementById("acct");
  if (!box || !window.fetch) return;
  fetch("/api/account/me", { cache: "no-store", credentials: "include" }).then(function (r) { return r.ok ? r.json() : null; }).then(function (me) {
    // Heresay knows the reporter from the Greenroom sign-in (signed out: anonymous).
    var hs = function () { var H = window.Heresay; if (!H || typeof H.identify !== "function") return false; if (me && me.signedIn) H.identify({ id: me.userId || undefined, label: me.name || undefined, email: me.email || undefined }); else H.identify(); return true; };
    if (!hs()) window.addEventListener("load", hs, { once: true });
    if (!me || !me.signedIn) return;
    var R = window.HomeRules, who = me.name || me.email || "You";
    var yours = document.createElement("a"); yours.className = "yours"; yours.href = "/app/sessions/"; yours.textContent = "Your sessions";
    var btn = document.createElement("button"); btn.type = "button"; btn.className = "avbtn"; btn.setAttribute("aria-haspopup", "menu"); btn.setAttribute("aria-expanded", "false");
    btn.setAttribute("aria-label", "Account menu for " + who); btn.textContent = R && R.initials ? R.initials(me.name, me.email) : who[0].toUpperCase();
    // The photo over the initials (shared/photos.js; this page loads it itself because index.html never changes).
    if (me.email) {
      var lay = function () { if (window.GreenroomPhotos) window.GreenroomPhotos.decorate(btn, me.email); };
      if (window.GreenroomPhotos) lay(); else { var ps = document.createElement("script"); ps.src = "/shared/photos.js?t=" + Date.now(); ps.onload = lay; document.body.appendChild(ps); }
    }
    var menu = null;
    function close() { if (menu) { menu.remove(); menu = null; btn.setAttribute("aria-expanded", "false"); } }
    btn.addEventListener("click", function () {
      if (menu) { close(); return; }
      menu = document.createElement("div"); menu.className = "amenu"; menu.setAttribute("role", "menu");
      var n = document.createElement("b"); n.textContent = who; menu.appendChild(n);
      if (me.name && me.email) { var e = document.createElement("span"); e.textContent = me.email; menu.appendChild(e); }
      [["Home", "/app/"], ["Your sessions", "/app/sessions/"], ["Account", "/app/account/"]].forEach(function (x) { var a = document.createElement("a"); a.href = x[1]; a.textContent = x[0]; a.setAttribute("role", "menuitem"); menu.appendChild(a); });
      box.appendChild(menu); btn.setAttribute("aria-expanded", "true"); menu.querySelector("a").focus();
    });
    document.addEventListener("click", function (e) { if (menu && !box.contains(e.target)) close(); });
    document.addEventListener("keydown", function (e) { if (e.key === "Escape" && menu) { close(); btn.focus(); } });
    box.replaceChildren(yours, btn);
  }).catch(function () { /* stays "Sign in" */ });
})();
