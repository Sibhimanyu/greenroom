// Greenroom Rooms: the phone's screens. The camera, the encoder and the socket are cam.js; this file only draws what
// they are doing, and says when the page is left for good. It runs before cam.js, so its presses are heard first.
"use strict";
(function () {
  const $ = (id) => document.getElementById(id);
  const body = document.body;
  const token = new URLSearchParams(location.search).get("k") || "";
  const ua = navigator.userAgent || "";
  const isApple = /iPhone|iPad|iPod/i.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1);
  const isAndroid = /Android/i.test(ua);
  const WAIT_MS = 1800;        // a connection that takes longer than this gets a screen of its own
  const REST_MS = 5000;        // the controls rest after this long without a touch

  // Storage can be refused (private browsing): the page then simply remembers nothing.
  const store = (area) => ({
    get: (k) => { try { return window[area].getItem(k) || ""; } catch (_) { return ""; } },
    set: (k, v) => { try { v ? window[area].setItem(k, v) : window[area].removeItem(k); } catch (_) {} },
  });
  const visit = store("sessionStorage"), kept = store("localStorage");
  const GONE = "greenroomRoomGone", RESUME = "greenroomRoomResume", MAC = "greenroomMac", MIC = "greenroomRoomMic";

  const given = document.querySelector('meta[name="greenroom-mac"]').content;
  let macName = /[{}_]{2}/.test(given) ? "" : given;
  if (!macName) macName = kept.get(MAC);
  const mac = () => macName || "your Mac";

  let engine = null;
  let leaving = false, reloading = false;
  let linked = false;          // the Mac has taken this camera at least once
  let running = false;         // Start was pressed and nothing has ended it
  let lost = false;            // the Mac cannot be found; shown until it answers again
  let inUse = false, conn = "";
  let micWanted = kept.get(MIC) !== "off", micProblem = "";
  let waitTimer = 0, restTimer = 0;

  // ---------- the full screens ----------
  const svg = (inner) => '<svg viewBox="0 0 48 48">' + inner + "</svg>";
  const ICONS = {
    camera: svg('<path d="M8 16h7l3-5h12l3 5h7a2 2 0 0 1 2 2v18a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V18a2 2 0 0 1 2-2Z"/><circle cx="24" cy="26" r="7"/>'),
    mac: svg('<rect x="9" y="10" width="30" height="21" rx="3"/><path d="M4 37h40"/>'),
    search: svg('<rect x="9" y="10" width="30" height="21" rx="3"/><path d="M4 37h40M24 16v5M24 25.5v.5"/>'),
    phones: svg('<rect x="8" y="9" width="17" height="30" rx="4"/><path d="M30 14h6a4 4 0 0 1 4 4v18a4 4 0 0 1-4 4h-7"/>'),
    stopped: svg('<circle cx="24" cy="24" r="16"/><rect x="18" y="18" width="12" height="12" rx="2.5"/>'),
    scan: svg('<path d="M8 17v-6a3 3 0 0 1 3-3h6M31 8h6a3 3 0 0 1 3 3v6M40 31v6a3 3 0 0 1-3 3h-6M17 40h-6a3 3 0 0 1-3-3v-6"/><path d="M17 17h5v5h-5zM27 17h4M31 21v1M17 27v4h5M27 27h4v4h-4z"/>'),
    paused: svg('<circle cx="24" cy="24" r="16"/><path d="M20 18v12M28 18v12"/>'),
    off: svg('<path d="M8 16h7l3-5h12l3 5h7a2 2 0 0 1 2 2v18a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2V18a2 2 0 0 1 2-2Z"/><path d="M9 7l31 35"/>'),
  };

  function deniedSteps() {
    if (/CriOS|FxiOS|EdgiOS/.test(ua)) {
      const app = /CriOS/.test(ua) ? "Chrome" : /EdgiOS/.test(ua) ? "Edge" : "Firefox";
      return ["Open the iPhone’s <b>Settings</b>.", "Choose <b>" + app + "</b> and turn on <b>Camera</b>.", "Come back and press <b>Try again</b>."];
    }
    if (isApple) return ["Tap the <b>menu button beside the address</b>.", "Open <b>Website Settings</b>.", "Set <b>Camera</b> to <b>Allow</b>, then press <b>Try again</b>."];
    if (isAndroid) return ["Tap the <b>icon to the left of the address</b>.", "Open <b>Permissions</b>.", "Turn on <b>Camera</b>, then press <b>Try again</b>."];
    return ["Open the site settings beside the address.", "Set <b>Camera</b> to <b>Allow</b>.", "Press <b>Try again</b>."];
  }

  function screenFor(name, extra) {
    switch (name) {
      case "allow": return { art: "camera", title: "Use this phone as a camera", line: "Your phone will ask to use the camera. Choose Allow.",
        go: ["Allow camera", allow], small: "Nothing is sent until you press Start." };
      case "asking": return { art: "camera", title: "Choose Allow", line: "Your phone is asking to use the camera." };
      case "waiting": return { art: "mac", busy: true, title: "Looking for " + mac(), line: "Keep this page open. It connects by itself.", quiet: ["Stop camera", askStop] };
      case "unreachable": return { art: "search", title: "Can’t find " + mac(), line: "Check that this phone is on the same Wi-Fi as the Mac, and that Greenroom is open.",
        go: ["Try now", () => { lost = false; engine.retryNow(); }], quiet: ["Stop camera", askStop], small: "It also keeps trying by itself." };
      case "busy": return { art: "phones", title: "Another phone is the camera", line: "Greenroom takes one phone at a time. Stop the other one, then try here.",
        go: ["Try again", () => $("noticeBtn").click()], quiet: ["Stop camera", askStop] };
      case "replaced": return { art: "phones", title: "This camera is open somewhere else", line: "Another tab or window took it over.",
        go: ["Use this one", () => $("noticeBtn").click()], quiet: ["Stop camera", askStop] };
      case "stopped": return { art: "stopped", photo: "/room-stopped.jpg", title: "Camera stopped", line: "To use this phone again, scan the code in Greenroom." };
      case "closed": return { art: "stopped", photo: "/room-stopped.jpg", title: "The room closed", line: "To use this phone again, scan the code in Greenroom." };
      case "rescan": return { art: "scan", title: "Scan the code again", line: "To use this phone, scan the code in Greenroom." };
      case "paused": return { art: "paused", title: "Paused on " + mac(), line: "Nothing is being sent.", go: ["Start camera", () => $("startBtn").click()] };
      case "denied": return { art: "off", title: "The camera is turned off for this page", line: "Turn it on like this:", steps: deniedSteps(), go: ["Try again", again] };
      case "nocamera": return { art: "off", title: "No camera found", line: "This phone has no camera Greenroom can use.", go: ["Try again", again] };
      case "cambusy": return { art: "off", title: "The camera is busy", line: "Close other apps that use the camera, then try again.", go: ["Try again", again] };
      case "camfail": return { art: "off", title: "The camera did not start", line: "Try again. If it keeps happening, close the browser and scan the code.", go: ["Try again", again], small: extra };
      default: return { art: "scan", title: "Open this from the code", line: "Scan the code in Greenroom again. The address has to start with https." };
    }
  }

  let shownPage = "";
  function page(name, extra) {
    body.dataset.view = "page";
    $("page").hidden = false;
    closeAsk(name === shownPage);
    if (name === shownPage) return;
    shownPage = name;
    const s = screenFor(name, extra);
    $("page").dataset.page = name;
    $("art").innerHTML = s.photo ? '<img src="' + s.photo + '" alt="">' : ICONS[s.art];
    $("art").classList.toggle("photo", !!s.photo);
    // A picture that did not arrive leaves the drawing in its place.
    if (s.photo) $("art").firstChild.onerror = () => { $("art").classList.remove("photo"); $("art").innerHTML = ICONS[s.art]; };
    $("art").classList.toggle("busy", !!s.busy);
    $("pageTitle").textContent = s.title;
    $("pageLine").textContent = s.line;
    $("pageSteps").hidden = !s.steps;
    $("pageSteps").innerHTML = (s.steps || []).map((t) => "<li><span>" + t + "</span></li>").join("");
    for (const [id, act] of [["pageGo", s.go], ["pageQuiet", s.quiet]]) {
      const b = $(id);
      b.hidden = !act;
      b.textContent = act ? act[0] : "";
      b.onclick = act ? act[1] : null;
    }
    $("pageSmall").hidden = !s.small;
    $("pageSmall").textContent = s.small || "";
    $("page").scrollTop = 0;
  }
  function camera(view) {
    shownPage = "";
    $("page").hidden = true;
    body.dataset.view = view;
    draw();
  }

  // ---------- the camera view ----------
  function draw() {
    const view = body.dataset.view;
    if (view !== "ready" && view !== "on") return;
    let title, sub, state;
    if (view === "ready") { title = "Ready"; sub = "Camera for " + mac(); state = "ready"; }
    else if (conn !== "open") { title = conn === "reconnecting" ? "Reconnecting…" : "Connecting…"; sub = mac(); state = "wait"; }
    else if (inUse) { title = "On in Greenroom"; sub = mac(); state = "used"; }
    else { title = "Connected"; sub = mac(); state = "linked"; }
    body.dataset.state = state;
    $("capTitle").textContent = title;
    $("capSub").textContent = sub;
    $("shutterWord").textContent = view === "ready" ? "Start" : "Stop";
    drawMic();
  }
  function drawMic() {
    const b = $("micBtn"), on = micWanted && !micProblem;
    b.setAttribute("aria-pressed", String(on));
    b.textContent = !micWanted ? "Mic off" : micProblem ? "No mic" : "Mic on";
  }

  // The one signature moment: the honey start button opens out into the ring round the picture.
  function bloom(from) {
    const ring = $("ring");
    if (!ring.animate || matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    requestAnimationFrame(() => {
      const to = ring.getBoundingClientRect(), round = getComputedStyle(ring).borderRadius;
      if (!to.width) return;
      ring.animate([
        { left: from.left + "px", top: from.top + "px", width: from.width + "px", height: from.height + "px", borderRadius: "50%", borderWidth: "8px", borderColor: "#EBC183", opacity: 1 },
        { left: to.left + "px", top: to.top + "px", width: to.width + "px", height: to.height + "px", borderRadius: round, opacity: 1 },
      ], { duration: 380, easing: "cubic-bezier(.16,1,.3,1)" });
    });
  }

  // Controls rest to a small bar while the camera is on, and come back on a touch.
  function wake() {
    body.classList.remove("rest");
    clearTimeout(restTimer);
    restTimer = setTimeout(() => {
      if (body.dataset.view !== "on" || conn !== "open" || !$("sheet").hidden || !$("noticeBtn").hidden && !$("notice").hidden) return wake();
      if (!document.querySelector("#controls :focus-visible")) body.classList.add("rest");
    }, REST_MS);
  }

  // ---------- presses ----------
  function allow() {
    page("asking");
    engine.peek().then(() => { if (!running) camera("ready"); }, failed);
  }
  // A browser that said no only asks again after the page is loaded again. Nothing is connected then, so nothing is left behind.
  function again() { reloading = true; location.reload(); }
  function askStop() {
    $("sheet").hidden = false;
    wake();
    $("keepBtn").focus({ preventScroll: true, focusVisible: false });
  }
  function closeAsk(keep) { if (!keep) $("sheet").hidden = true; }

  $("startBtn").addEventListener("click", () => {
    running = true; lost = false; conn = "connecting"; micProblem = "";
    visit.set(GONE, "");
    const from = $("startBtn").getBoundingClientRect();
    camera("on");
    if (from.width) bloom(from);
    wake();
  });
  $("askBtn").addEventListener("click", askStop);
  $("keepBtn").addEventListener("click", () => closeAsk());
  $("sheet").addEventListener("click", (e) => { if (e.target === $("sheet")) closeAsk(); });
  document.addEventListener("keydown", (e) => { if (e.key === "Escape") closeAsk(); wake(); });
  // Stopped for good: cam.js hears this press after us, and its goodbye asks leaving().
  $("stopBtn").addEventListener("click", () => {
    leaving = true; running = false; linked = false;
    visit.set(GONE, token || "yes");
    clearTimeout(waitTimer);
    setTimeout(() => page("stopped"), 0);
  });
  $("micBtn").addEventListener("click", () => {
    micWanted = micProblem ? true : !micWanted;
    micProblem = "";
    kept.set(MIC, micWanted ? "on" : "off");
    drawMic();
    if (running) engine.setMic(micWanted);
  });
  document.addEventListener("pointerdown", wake);
  window.addEventListener("online", () => { if (engine) engine.online(); });
  document.addEventListener("visibilitychange", () => {
    if (document.hidden) return;
    wake();
    if (body.dataset.view === "ready" && !engine.live()) engine.peek().catch(failed);
  });

  // Left for good (the tab closed, another address): say so. A page only put aside (persisted) or reloading has not left.
  window.addEventListener("pagehide", (e) => {
    if (e.persisted || reloading) return;
    leaving = true;
    if (linked) visit.set(GONE, token || "yes");
  });
  window.addEventListener("pageshow", (e) => { if (e.persisted) leaving = false; });
  if (window.navigation && window.navigation.addEventListener) {
    window.navigation.addEventListener("navigate", (e) => { if (e.navigationType === "reload") reloading = true; });
  }

  function failed(e) {
    running = false; linked = false; clearTimeout(waitTimer);
    const name = (e && e.name) || "";
    if (name === "NotAllowedError" || name === "SecurityError") page("denied");
    else if (name === "NotFoundError" || name === "DevicesNotFoundError") page("nocamera");
    else if (name === "NotReadableError" || name === "TrackStartError") page("cambusy");
    else page("camfail", name);
  }

  // ---------- what cam.js tells and asks ----------
  window.GreenroomRoomPage = {
    leaving: () => leaving,
    wantsMic: () => micWanted,
    failed: failed,
    // The one line said just after Start.
    tip: (staysAwake) => !staysAwake ? "Turn off Auto-Lock, or the picture stops when the screen sleeps."
      : matchMedia("(orientation: landscape)").matches ? "Keep this page open." : "Turn the phone sideways for a wide picture.",
    mic(why) { micProblem = why === "on" ? "" : why; drawMic(); },
    reloading(wasRunning) { reloading = true; if (wasRunning) visit.set(RESUME, "1"); },
    state(next, used, name) {
      if (name && name !== macName) { macName = name; kept.set(MAC, name); shownPage = ""; }
      conn = next; inUse = used;
      if (next === "open") { lost = false; linked = true; }
      if (next === "unreachable") lost = true;
      if (next === "connecting" || next === "reconnecting") {
        if (lost) return;
        if (!waitTimer) waitTimer = setTimeout(() => { waitTimer = 0; if (running && !lost && (conn === "connecting" || conn === "reconnecting")) page("waiting"); }, WAIT_MS);
        if (shownPage === "waiting") return;
        return camera("on");
      }
      clearTimeout(waitTimer); waitTimer = 0;
      if (lost) return page("unreachable");
      if (next === "busy" || next === "replaced") return page(next);
      camera("on");
      wake();
    },
    ended(why) {
      running = false; linked = false; clearTimeout(waitTimer);
      if (why === "removed") { visit.set(GONE, token || "yes"); return page("stopped"); }
      if (why === "closed") visit.set(GONE, token || "yes");
      page(why === "paused" || why === "closed" ? why : "rescan");
    },
    attach(e) {
      engine = e;
      if (!window.isSecureContext || !navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) return page("insecure");
      if (visit.get(GONE) === (token || "yes")) return page("stopped");
      if (visit.get(RESUME)) { visit.set(RESUME, ""); return $("startBtn").click(); }
      page("allow");
      // A browser that already has the yes goes straight to the picture.
      if (navigator.permissions && navigator.permissions.query) {
        navigator.permissions.query({ name: "camera" }).then((p) => { if (p.state === "granted" && shownPage === "allow") allow(); }, () => {});
      }
    },
  };
})();
