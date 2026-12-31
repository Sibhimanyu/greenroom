// Greenroom presenter page (docs/specs/stage-webrtc.md). Plain JS, no libraries.
// The page and the Mac meet through the Greenroom AppSail app (presenter code -> token, WebRTC signals over SSE), then talk
// straight over the local Wi-Fi: data channels `control`, `video`, `still`, `probe`, and one video track.
// One way to present (owner, 2026-12-17): a guided set-up. Browser check, plug in and extend, allow the screens,
// share the laptop screen (getDisplayMedia), then one tap puts this tab full screen on the external screen (the big screen). The laptop
// shows presenter controls only, never a picture of the share. Stop tells the Mac, ends the capture and goes back to the set-up
// without dropping the WebRTC link. Every decision (which step, the words, the options) is in rules.js.
"use strict";
(function () {
  // The server a code lives on (production first, then development) comes from shared/api.js, loaded here with a fresh ?t=.
  // Also overlay.js (the cards' look and motion, shared with motion.html), loaded the same way.
  var have = { "/shared/api.js": "GreenroomApi", "/shared/flow.js": "GreenroomFlow", "/shared/enter.js": "GreenroomEnter", "/present/overlay.js": "GreenroomOverlay", "/present/audience.js": "GreenroomAudience", "/present/screens.js": "GreenroomScreens", "/present/hide.js": "GreenroomHide", "/present/laptop-picture.js": "GreenroomLaptopPicture", "/present/hostchat-rules.js": "GreenroomHostChatRules", "/present/hostchat-files.js": "GreenroomHostChatFiles", "/present/hostchat-media.js": "GreenroomHostChatMedia", "/shared/video-place.js": "GreenroomVideoPlace", "/present/hostchat-notify.js": "GreenroomHostChatNotify", "/present/hostchat-status.js": "GreenroomHostChatStatus", "/present/hostchat-find.js": "GreenroomHostChatFind", "/present/hostchat-core.js": "GreenroomHostChatCore", "/present/hostchat-panel.js": "GreenroomHostChatPanel", "/present/hostchat-look.js": "GreenroomHostChatLook", "/present/hostchat.js": "GreenroomHostChat" };
  var pending = Object.keys(have).filter(function (src) { return !window[have[src]]; });
  // The loading mark index.html drew: gone with the first real screen.
  function bootDone() { var m = document.getElementById("boot-load"); if (m && m.parentNode) m.parentNode.removeChild(m); }
  if (!pending.length) return main();
  var left = pending.length;
  pending.forEach(function (src) {
    var s = document.createElement("script"); s.src = src + (window.GreenroomStamp == null ? "?t=" + Date.now() : window.GreenroomStamp); s.onload = function () { if (--left === 0) main(); };
    s.onerror = function () { bootDone(); var a = document.getElementById("app"); if (a) a.innerHTML = '<p id="boot-msg">Couldn\u2019t load the page. Check your connection and reload.</p>'; };
    document.body.appendChild(s);
  });
  function main() {
  const Rules = window.GreenroomRules;
  const $ = (id) => document.getElementById(id);
  // Written only when it changes: the page is looked over on timers, and an unchanged page costs nothing to leave alone.
  const put = (node, key, value) => { if (node[key] !== value) node[key] = value; };
  const Api = window.GreenroomApi;
  const Flow = window.GreenroomFlow, attempts = Flow.attempts();
  // Production unless the code is only known to development (shared/api.js); set before any call with a code.
  let API = Api.DEFAULT;
  let STAGE = API + "/api/stage";
  const useOrigin = (o) => { API = o; STAGE = o + "/api/stage"; };
  const ICE_SERVERS = [{ urls: ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"] }];
  const CONNECT_TIMEOUT = 20000;
  const el = {
    chrome: $("chrome"), stage: $("stage"), chip: $("chip"), chipText: $("chipText"), orb: $("orb"), knockMark: $("knockMark"), boxes: $("boxes"),
    screens: { hand: $("hand"), room: $("room"), ended: $("endedScreen"), code: $("codeScreen"), start: $("start"), trouble: $("trouble"), knock: $("knock"), connect: $("connect"), ownwin: $("ownwin"), ready: $("ready") },
    heads: { room: $("roomTitle"), ended: $("endedTitle"), start: $("startTitle"), trouble: $("troubleTitle"), knock: $("knockHead"), connect: $("connectTitle"), ownwin: $("ownwinTitle"), ready: $("readyTitle") },
    ownwinShow: $("ownwinShow"), ownwinHere: $("ownwinHere"), goWarn: $("goWarn"), ownwinStop: $("ownwinStop"), ownwinCtl: $("ownwinCtl"), ownwinBack: $("ownwinBack"), ownwinConn: $("ownwinConn"), ownwinConnText: $("ownwinConnText"), ownwinTitle: $("ownwinTitle"), ownwinLine: $("ownwinLine"), ownwinNote: $("ownwinNote"),
    exitBar: $("exitBar"), exitStop: $("exitStop"), exitFs: $("exitFs"), exitCtl: $("exitCtl"),
    roomPic: $("roomPic"), endedPic: $("endedPic"),
    roomTitle: $("roomTitle"), roomForm: $("roomForm"), roomName: $("roomName"), roomNameMsg: $("roomNameMsg"), roomShare: $("roomShare"), roomSmall: $("roomSmall"), roomMsg: $("roomMsg"), roomSettings: $("roomSettings"), roomAgain: $("roomAgain"), roomLeave: $("roomLeave"),
    startLine: $("startLine"), startName: $("startName"), startNameMsg: $("startNameMsg"), pnameMsg: $("pnameMsg"), startBtn: $("startBtn"), startOther: $("startOther"), troubleLine: $("troubleLine"), troubleAgain: $("troubleAgain"), troubleOther: $("troubleOther"),
    codeForm: $("codeForm"), pcode: $("pcode"), codeBtn: $("codeBtn"), codeMsg: $("codeMsg"), pname: $("pname"),
    knockHead: $("knockHead"), knockAgain: $("knockAgain"), knockCancel: $("knockCancel"), knockCode: $("knockCode"), knockName: $("knockName"),
    connectTitle: $("connectTitle"), connectLine: $("connectLine"), connectAgain: $("connectAgain"), connectLeave: $("connectLeave"),
    leave: $("leaveBtn"), readyTitle: $("readyTitle"), readyLine: $("readyLine"), stoppedLine: $("stoppedLine"), stepBtn: $("stepBtn"), copyLink: $("copyLink"), stepNo: $("stepNo"), pic: $("pic"), steps: $("steps"), cap: $("cap"), fixBtn: $("fixBtn"), leftLine: $("leftLine"), arrows: $("arrows"), chipA: $("chipA"), chipB: $("chipB"), chipC: $("chipC"), liveStatus: $("liveStatus"), roleBadge: $("roleBadge"), roleLine: $("roleLine"),
    pill: $("pill"), pillText: $("pillText"), ctlBtn: $("ctlBtn"), allowHelp: $("allowHelp"), foot: document.querySelector("#ready .foot"), ctlNote: $("ctlNote"),
    ovCard: $("ovCard"), ovTitle: $("ovTitle"), ovBody: $("ovBody"), ovQuestion: $("ovQuestion"), qText: $("qText"), qName: $("qName"),
    ovJoin: $("ovJoin"), ovScrim: $("ovScrim"), jQr: $("jQr"), jAddr: $("jAddr"), jCode: $("jCode"),
    hostLost: $("hostLost"),
    error: $("error"), errorAgain: $("errorAgain"),
    roomVideo: $("roomVideo"), roomFrame: $("roomFrame"),
    hsStage: $("hsStage"), hsInline: $("hsInline"), hsInlineBox: $("hsInlineBox"), hsCaption: $("hsCaption"),
    check: $("check"), checkText: $("checkText"), checkLine: $("checkLine"), checkAgain: $("checkAgain"),
    bigCard: $("bigCard"), bigPic: $("bigPic"), bigWords: $("bigWords"), bigTitle: $("bigTitle"), bigLine: $("bigLine"), bigBtn: $("bigBtn"), bigLink: $("bigLink"), bigLater: $("bigLater"), bigSwap: $("bigSwap"), endedOther: $("endedOther"), roomField: $("roomField"), roomLine: $("roomLine"), roomStopLeave: $("roomStopLeave"), bigSettings: $("bigSettings"), bigShare: $("bigShare"), bigShareText: $("bigShareText"), bigStop: $("bigStop"), sideChat: $("sideChat"),
  };
  let PLATFORM = Rules.platformOf(navigator.userAgentData && navigator.userAgentData.platform, navigator.userAgent);
  const canCapture = !!(navigator.mediaDevices && navigator.mediaDevices.getDisplayMedia);
  // This browser in a few words for the host's knock, and whether it can present at all (rules.js browserLabel, canPresentHere).
  const uad = navigator.userAgentData || {};
  const BROWSER = Rules.browserLabel({ brands: uad.brands, platform: uad.platform, ua: navigator.userAgent, brave: !!(navigator.brave && navigator.brave.isBrave) });
  // Any desktop browser that can capture a screen may knock (Safari and Firefox too). CAN_PRESENT: it can ALSO do the room flow (extend, allow
  // screens, go full screen), which only matters when the Mac says its Projector is off (rules.js setupStep -> "browser").
  const CAN_KNOCK = Rules.canKnockHere({ canCapture, mobile: uad.mobile, ua: navigator.userAgent });
  const CAN_PRESENT = Rules.canPresentHere({ hasScreenDetails: typeof window.getScreenDetails === "function", canCapture, mobile: uad.mobile, ua: navigator.userAgent });
  let blocked = false, blockedCode = "";   // the code of a visit that cannot present here (a phone or tablet): the page shows "Present from a laptop" and never knocks
  const store = { get(k) { try { return sessionStorage.getItem(k); } catch (_) { return null; } }, set(k, v) { try { sessionStorage.setItem(k, v); } catch (_) {} }, del(k) { try { sessionStorage.removeItem(k); } catch (_) {} } };

  // ---------- Greenroom in its own window (S13.9). Full screen moves the WHOLE browser window with all its tabs, so the page first runs in a
  // popup of its own; only that window goes to the big screen. The tab that opened it never knocks or connects.
  // A link from the presenter's other browser (rules.js moveIn): kept for this tab, taken off the address bar at once.
  let moveTicket = "";
  const move = { ticket: "", at: 0, tried: 0, asking: false, later: -1, plain: false };   // the ticket this tab made for another browser
  {
    const m = Rules.moveIn(location.hash);
    if (m) { store.set("gr.move", location.hash); try { history.replaceState(null, "", location.pathname + location.search + "#" + m.code); } catch (_) {} }
    const kept = Rules.moveIn(store.get("gr.move"));
    if (kept && String(location.hash || "").replace(/^#/, "") === kept.code) moveTicket = kept.ticket;
  }
  const IN_OWN = Rules.ownWindowVerdict({ name: window.name, toolbarVisible: window.toolbar && window.toolbar.visible, opener: !!window.opener }) === "own" || store.get("gr.own") === "1";
  if (IN_OWN) { try { window.name = Rules.OWN_WINDOW.name; } catch (_) {} store.set("gr.own", "1"); }
  let inTab = !IN_OWN && store.get("gr.intab") === "1";      // this tab carries on itself (the pop-up was blocked, or "Present from this tab instead")
  let ownWin = null, ownGo = null;                           // the window this tab opened; what to do when the presenter picks "from this tab"
  const hereNow = () => IN_OWN || inTab;
  function openOwnWindow(c) {
    const own = window.screen || {};
    const fallback = { availLeft: own.availLeft, availTop: own.availTop, availWidth: own.availWidth || own.width, availHeight: own.availHeight || own.height };
    const place = Rules.ownWindowPlacement(plainScreens(), curIdx(), fallback);
    store.del("gr.ptoken"); store.del("gr.intab");   // sessionStorage is copied into the new window: it does the knock itself
    let w = null;
    // Called straight from the click or key press, before any await: that is the user activation the pop-up blocker wants. The `go` number
    // makes a window left open from an earlier try load afresh instead of staying on its old screen.
    try { w = window.open(Rules.ownWindowUrl(location.href, c, Date.now().toString(36)), Rules.OWN_WINDOW.name, Rules.ownWindowFeatures(place)); } catch (_) {}
    if (w && w.closed) w = null;
    try { if (w) w.focus(); } catch (_) {}
    return w || null;
  }
  // Called from the first click, after the browser check and before anything is sent. True: the flow carries on in the new window.
  // The room's Room screen mode, asked as soon as a whole code is known (before the click, which must open any window at once).
  // "share" (the room screen is on the host's Mac or a hop device): this laptop never goes full screen on the big screen, so the
  // page stays in this tab and no window of its own opens. Unknown (an old service, no answer yet): the own window as before.
  const peeked = { code: "", mode: null, room: false, lost: false, wait: null };
  function peekMode(c) {
    if (!Rules.isCode(c) || peeked.code === c) return;
    peeked.code = c; peeked.mode = null; peeked.room = false; peeked.lost = false;
    peeked.wait = Api.originFor(c).then((o) => { useOrigin(o); return fetch(STAGE + "/" + c + "/mode", { cache: "no-store", signal: timeoutSignal(6000) }); })
      .then((r) => (r.ok ? r.json() : null)).then((j) => {
        if (peeked.code !== c || !j) return;
        if (j.mode === "share" || j.mode === "room") peeked.mode = j.mode;
        peeked.room = Rules.isRoomAnswer(200, j);
      }).catch(() => {}).then(() => { peeked.wait = null; });
  }
  function moveToOwnWindow(c, carryOn) {
    if (hereNow()) return false;
    if (peeked.code === c && peeked.mode === "share") { inTab = true; store.set("gr.intab", "1"); return false; }   // hop device or this Mac: no own window
    const w = openOwnWindow(c);
    if (!w) { inTab = true; store.set("gr.intab", "1"); return false; }   // blocked: keep going here, the Go step warns
    ownWin = w; ownGo = carryOn; busy(el.codeBtn, false); screen("ownwin"); ownListen(c);
    return true;
  }
  // The tab is also a way to stop (S13.10): the own window posts its state on a channel named for the code, the tab shows "You're live"
  // with Stop presenting while it is live, and posts `stop` (the window runs its own Stop path). The tab sends nothing to the Mac.
  const own = { ch: null, st: null, seenLive: false, last: 0, stopping: false, demo: false, stoppedAt: 0 };
  function ownTabDraw() {
    const closed = !own.demo && own.last !== 0 && Rules.controlsClosed(own.last, Date.now());
    const v = Rules.ownTabView(own.st, own.seenLive, closed, own.demo ? (own.stoppedAt ? 0 : null) : own.stoppedAt ? Date.now() - own.stoppedAt : null);
    if (!v.live) own.stopping = false;
    el.ownwinTitle.textContent = v.title; el.ownwinLine.textContent = v.line;
    el.ownwinStop.hidden = !v.stop; el.ownwinStop.disabled = own.stopping; el.ownwinStop.textContent = own.stopping ? "Stopping\u2026" : Rules.EXIT_BAR.stop;
    el.ownwinShow.hidden = !v.show; el.ownwinCtl.hidden = !v.controls; el.ownwinBack.hidden = !v.back;
    el.ownwinConn.hidden = !v.conn; el.ownwinConn.dataset.dot = v.dot; el.ownwinConnText.textContent = v.conn;
    document.title = (v.live ? "Live \u00b7 " : "") + "Greenroom";
    el.ownwinHere.hidden = !v.here; el.ownwinNote.hidden = !v.here;
    el.ownwinShow.classList.toggle("primary", !v.live);
  }
  function ownListen(c) {
    if (IN_OWN || own.ch || !window.BroadcastChannel) return;
    try { own.ch = new BroadcastChannel(Rules.ownChannel(c)); } catch (_) { return; }
    own.ch.onmessage = (e) => {
      const m = Rules.controlsMessage(e.data); if (!m) return;
      if (m.t === "ended") { try { if (ownWin && !ownWin.closed) ownWin.close(); } catch (_) {} sessionEnd(); return; }
      if (m.t === "bye") own.last = -Infinity;
      else if (m.t === "state" || m.t === "beat") { own.last = Date.now(); if (m.t === "state") { if (own.st && own.st.live && !m.live) own.stoppedAt = Date.now(); if (m.live) own.stoppedAt = 0; own.st = m; if (m.live) own.seenLive = true; } }
      else if (m.t === "hello") { try { own.ch.postMessage({ t: "beat" }); } catch (_) {} }   // the own window asks "is the tab there?" before Go
      else if (m.t === "focus") { try { window.focus(); } catch (_) {} setTimeout(() => { try { own.ch.postMessage({ t: document.hasFocus() ? "focused" : "unfocused" }); } catch (_) {} }, 150); }
      ownTabDraw();
    };
    const hello = () => { try { own.ch.postMessage({ t: "hello" }); } catch (_) {} };
    hello(); setInterval(() => { if (!own.st) hello(); else { try { own.ch.postMessage({ t: "beat" }); } catch (_) {} } ownTabDraw(); }, Rules.CONTROLS.beatMs / 2);
  }
  el.ownwinCtl.addEventListener("click", () => { try { if (own.ch) own.ch.postMessage({ t: "controls" }); } catch (_) {} });   // the own window focuses or reopens its controls
  el.ownwinStop.addEventListener("click", () => { own.stopping = true; ownTabDraw(); try { if (own.ch) own.ch.postMessage({ t: "stop" }); } catch (_) {} });
  el.ownwinBack.addEventListener("click", () => { showOwnWindow(); try { if (own.ch) own.ch.postMessage({ t: "back" }); } catch (_) {} });   // focus it: its Go step waits there
  el.ownwinShow.addEventListener("click", showOwnWindow);
  function showOwnWindow() {
    let ok = false;
    try { if (ownWin && !ownWin.closed) { ownWin.focus(); ok = true; } } catch (_) {}
    // Closed: open it again as its OWN window (same popup features as the first click; without them Chrome opens a tab in this window,
    // and Go would then carry this window's other tabs to the big screen).
    if (!ok) { const w = openOwnWindow(Rules.cleanCode(getCode())); if (w) { ownWin = w; ownListen(Rules.cleanCode(getCode())); } }
  }
  el.ownwinHere.addEventListener("click", () => {
    inTab = true; store.set("gr.intab", "1");
    const go = ownGo; ownGo = null; if (go) go(); else { screen("code"); }
  });

  // ---------- state
  const reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)");
  const hs = { wanted: null, recv: null, parts: [], keys: [], urls: new Map() };   // the host's slide (see below)
  let code = "", token = "", ended = true;                  // ended: no session (before the code is accepted, or it was ended on purpose)
  let connGen = 0, retryN = 0, retryTimer = 0, connectTimer = 0, lostTimer = 0, firstJoin = null;
  let es = null, esOpen = false, pollTimer = 0, lastSeq = 0, sigQueue = Promise.resolve(), pendingIce = [], haveRemote = false;
  let pc = null, videoTx = null, chan = { control: null, video: null, still: null, probe: null }, controlOpen = false;
  // The Projector, as the Mac's `caps` says it (S27): what the page acts on is `pdb.eff`, which moves only after the same caps held 2 s.
  let screenSent = "live", listedAtStart = false, screenTimer = 0;   // B: the shared screen's state told to the Mac
  let screenWasOn = false;   // the audience screen has been on while this share was up
  let pdb = Rules.debounceCaps(null, null, 0), pdbTimer = 0, capsKnown = false, soLive = false, backUntil = 0, trackQuiet = false;
  let demoRole = "";
  // S29: which flow the Mac says this is (share | room), known before any step. null = not said yet: the page shows "Getting ready", never a step.
  let mdb = Rules.modeStart(), modeGaveUp = false, modeWaitTimer = 0, capsAsk = { n: 0, at: 0, timer: 0 };
  let room = null;                                 // day 18: what only a room says (rules.js roomSaid)
  let standby = false, roleKnown = false, roleNote = "";          // hot switch (several presenters): the Mac's `caps.standby` (boolean only when the Mac draws the audience screen)
  let macFps = 30, chkVerdict = "";               // the Mac's frame rate ask in `caps` (60 only while its audience screen is open) / the connection check's verdict (S18)
  let macStill = false, macCheck = false;         // the Mac said it takes sharp stills (S16) / answers the connection check (S17)
  let macDataVideo = false, dataVideoOK = true;   // the Mac said it can decode the data path / it said it cannot (until the page reloads)
  let mode = null;                                          // null | "room" (the laptop screen is shared and goes to the audience screen)
  let scr = "code", shareGen = 0, told = false;             // the screen shown; which share question is current; the Mac has been sent `hello`
  let advanceTimer = 0, connLiveAt = 0;
  // The guided set-up (rules.js setupStep): what the page knows about the screens and where the presenter is in the steps.
  let fake = null;                                          // the localhost crop/disconnect demo: pretend screen facts { fs, ext }
  let details = null, wasLost = false, wasLive = false, tried = [], targetIdx = -1, asked = null, roomSent = "ok", surface = "", stopped = false, copied = false;
  let stream = null, presenting = false, tuneTimer = 0, lastTune = "", idleTimer = 0;
  let sf = null;                                            // the sharp-still watcher of the live picture (S16)
  // The audience screen on this laptop (rules.js big*): what the Mac asks (`ask`, null from an older Mac) and where the card stands.
  const big = { ask: null, sent: "", wasLive: false, refused: false, again: false, reminded: false, copied: false, title: "",
    asking: false, pending: false, hand: false, refusals: 0, popPress: false, autos: 0, said: "", coming: false, reload: false, hint: false, need: "", autoFs: false, shown: "", held: false, picking: false, filling: false, fromList: false, listWhy: "", listAt: 0, wrongAt: 0, escaped: false, aheadTimer: 0, refusedOpen: false, standby: false, dropped: false, pressed: "", placed: false, noPlace: false, misses: 0, direct: false, placeTimer: 0, tabWas: false, offSince: 0, offTimer: 0 };
  const bigWanted = () => !!(big.ask && big.ask.want);
  big.reload = store.get("gr.big") === "1";   // it was up when this page was reloaded
  // The screens, from their one owner (screens.js): `details` is its list, gone the moment access goes.
  const access = window.GreenroomScreens.create({ win: window, nav: navigator, rules: Rules, onChange: accessChanged });
  if (big.reload) setTimeout(() => access.check().then(() => preOpen()), 0);
  // Asked to show the audience screen: with the screen list, or in any browser here that sees a second screen (by hand).
  const bigCan = () => CAN_PRESENT || (canCapture && !uad.mobile && typeof window.getScreenDetails !== "function" && window.screen.isExtended === true);
  const byHand = () => big.hand || access.state() === "failing" || access.state() === "unsupported";
  // A second screen. A browser that does not say is taken at its list, or (no list to be had) the by-hand way finds out.
  const second = () => { const x = window.screen.isExtended; return typeof x === "boolean" ? x : details ? details.screens.length > 1 : access.state() !== "unsupported"; };
  // The laptop controls window (rules.js controls*, S13.8): carries no video, talks to this tab over a BroadcastChannel.
  let allowSince = 0, allowTimer = 0;   // the click on Allow screens, until the permission resolves
  const ctl = { id: Math.random().toString(36).slice(2, 10), ch: null, win: null, last: "", msg: null, blocked: false, demo: false };
  try { if (window.BroadcastChannel) ctl.ch = new BroadcastChannel(Rules.controlsChannel(ctl.id)); } catch (_) {}
  // First-start timing (owner, 2026-12-15: slow connection start): ms since the code was entered, sent once as `timing`.
  const T = { t0: 0, marks: {}, sent: false, pair: "" };
  function tMark(k) { if (T.t0 && T.marks[k] == null) T.marks[k] = performance.now() - T.t0; }
  function tShare() { ["picked", "hello", "firstFrame", "config", "firstEncoded"].forEach((k) => { delete T.marks[k]; }); T.sent = false; }
  function tFlush(path) {
    if (T.sent || T.marks.firstEncoded == null) return;
    T.sent = true;
    const msg = Rules.timingMessage(T.marks, { pair: T.pair, path });
    sendControl(msg); console.info("greenroom: timing", JSON.stringify(msg.ms), T.pair, path);
  }
  function tPair() {
    if (!pc) return;
    pc.getStats().then((rep) => {
      const byId = {}; let pair = null;
      rep.forEach((r) => { byId[r.id] = r; });
      rep.forEach((r) => { if (r.type === "transport" && r.selectedCandidatePairId && byId[r.selectedCandidatePairId]) pair = byId[r.selectedCandidatePairId]; });
      if (pair) { const l = byId[pair.localCandidateId] || {}, r = byId[pair.remoteCandidateId] || {}; T.pair = (l.candidateType || "?") + "/" + (r.candidateType || "?"); }
    }).catch(() => {});
  }
  const chk = { run: 0, running: false, done: false, pingId: 0, pings: new Map(), probeId: 0, probeWait: null };   // the connection check (S17)

  // ---------- small helpers
  function showError(text) { el.error.textContent = text; el.error.hidden = !text; if (el.errorAgain) el.errorAgain.hidden = true; }
  // A button that starts work: disabled with a spinner and its own words until it ends. Safe to call twice.
  function busy(btn, on, text) {
    const t = btn.querySelector(".t");
    btn.disabled = !!on; btn.setAttribute("aria-busy", on ? "true" : "false");
    if (!t) return;
    if (on) { if (btn._t == null) btn._t = t.textContent; if (text) t.textContent = text; }
    else if (btn._t != null) { t.textContent = btn._t; btn._t = null; }
  }
  // The connection, in three places: the chip in the header, the strip on the stage, and the Connecting screen.
  function setConn(state, text) {
    el.chip.dataset.state = state; el.chipText.textContent = text;
    setPill(state, state === "live" ? "Connected" : text);
    ctlSync();
    if (scr === "connect") showConnect(state === "connecting" && retryN > 0 ? "reconnecting" : state);
    if (roomPage && scr === "room" && token) {
      roomDraw(state !== "live" && navigator.onLine === false ? "offline" : state === "problem" ? "problem" : downSince && state !== "live" ? "reconnecting" : "connecting");
      if (state === "live") roomGo(); else { clearTimeout(roomTimer); roomLiveAt = 0; }
    }
  }
  function setPill(state, text) {
    el.pill.dataset.state = state; el.pillText.textContent = text;
    if (roomPage && scr === "ready") Promise.resolve().then(render);   // a room has no pill: the words follow the link
  }
  // A room that is sharing, and the picture is not arriving.
  const pictureLost = () => roomPage && (!controlOpen || el.pill.dataset.state === "problem");
  function showConnect(state) {
    const v = Rules.connectView(state);
    el.connectTitle.textContent = v.title; el.connectLine.textContent = v.line; el.connectAgain.hidden = !v.again;
    el.orb.dataset.s = state === "live" ? "done" : state === "problem" ? "bad" : "busy";
    el.connectLeave.hidden = state === "live";
    clearTimeout(advanceTimer);
    // Connected stays on screen for a moment, steady, then the page moves on by itself.
    // ...and only once the Mac has said whether its Projector is on (`caps`), so a presenter never sees the room steps flash first. An old Mac
    // never says: after 4 s the page goes on as if it were off.
    if (state === "live") {
      connLiveAt = connLiveAt || Date.now();
      advanceTimer = setTimeout(() => { if (scr === "connect") { if (capsKnown || mdb.mode || Date.now() - connLiveAt > 4000) toReady("", false); else showConnect("live"); } }, capsKnown ? 1000 : 250);
    }
  }
  function inFullscreen() { return fake ? fake.fs : !!(document.fullscreenElement || document.webkitFullscreenElement); }
  // The Full screen button shows on the room picture; its words follow whether the page is full screen. Leaving full screen never
  // pauses anything (owner, 2026-12-15).
  function leaveFullscreen() { if (fake) { fake.fs = false; return; } try { if (inFullscreen()) (document.exitFullscreen || document.webkitExitFullscreen).call(document); } catch (_) {} }
  // The audience screen on this laptop is a window of its own (audience.js): small on this screen until a press fills the other
  // one, and #stage moves in only then. This tab never goes full screen for it.
  const aud = window.GreenroomAudience.create({ room: () => roomPage || macRoom, stage: el.stage, onShown: audienceShown, onClosed: audienceClosed, onPlaced: audiencePlaced,
    words: () => Rules.audienceWords(Object.assign(bigFactsNow(), { wasLive: big.wasLive, hand: aud.byHand() ? aud.handSpot() : "" })),
    held: () => big.held,
    verdict: (w) => handVerdict(w),
    // the screen the window says it is on is not the laptop's
    proof: (sc) => { const list = plainScreens(), i = list.findIndex((x) => Math.abs(x.left - sc.left) <= 2 && Math.abs(x.top - sc.top) <= 2); return i >= 0 && list[i].isInternal !== true && (i === targetIdx || list[i].isInternal === false); },
    // this window was refused: a fresh look says whether the tab still has them; if it does, by hand
    onDenied: () => { access.check().then(() => { if (access.state() === "granted") { big.hand = true; aud.toHand(); } render(); }); },
    picture: () => bigWanted() && !big.held && bigFactsNow().whole,
    onReady: () => { if (big.autoFs && !big.direct && !big.held) aud.fillNow(); },
    onPress: () => { big.held = false; big.again = false; showError(""); access.check(); render(); },
    // out of full screen while the browser's list of screens is up is the browser's doing (day 29), never theirs
    onLeft: (byUs) => { if (!byUs && !big.picking && second()) big.held = true; big.offSince = 0; audienceMoved(); },
    // full, but not on the audience screen: said again once, then the window is put there the old way
    // Out of full screen with no picture, and not by us: the list's doing while it is up; else, ahead of the picture, their Esc.
    onDropped: () => {
      if (big.picking) { big.dropped = true; return; }
      if (big.ahead && second() && Date.now() - big.listAt > 1500 && Date.now() - big.wrongAt > 1500) { big.escaped = true; aud.close(); }
    },
    onReturned: (seen) => cableBack(seen),
    onScreens: () => againFull(),
    // their press was not enough for full screen: the layout goes there at once, and the next press or key fills it
    onRefused: (handed) => { if (handed) comeBack("after their press"); },
    onWrong: () => { big.wrongAt = Date.now(); big.misses += 1; big.again = true; if (big.misses >= 2) { big.direct = true; aud.close(); } access.check(); render(); },
    onChange: () => { enforceRoom(); hostSlideRender(); render(); barUpdate(); } });
  const stageUp = () => inFullscreen() || aud.showing();
  // Full screen asked for with no press (day 29): Chromium may allow it just after the screens change. Refused, nothing is said
  // here and today's one button stands. The Mac's log is told either way (its timing line is the one that takes words).
  const fullSaid = (why, ok) => {
    const words = "audience full screen with no press, " + why + ": " + (ok ? "granted" : "refused");
    console.info("greenroom: " + words); sendControl({ type: "timing", ms: {}, path: words });
  };
  const mayFill = () => bigWanted() && !big.held && !big.noPlace;
  // `find()`: the screen to fill, or null. `again`: the event can come before the screen has settled, so once more.
  function silentFull(why, find, again) {
    if (!mayFill()) return;
    const sc = find(), asked = sc ? aud.tryFull(sc) : null;
    const later = () => { if (again) setTimeout(() => silentFull(why + ", again", find, false), 500); };
    if (!asked) { if (!sc) later(); return; }
    asked.then((ok) => { fullSaid(why, ok); if (!ok) later(); });
  }
  // The window's own screen list says a second screen is back. Only what was live and not stopped by them.
  function cableBack(seen) { if (big.wasLive) comeBack("cable back", seen); }
  // Back with no press (a cable, a display waking, a reload, a refused press): full where the browser allows it, asked at the very
  // moment; else the window is moved there, the picture goes in with the browser's bar, and their next press or key fills it.
  function comeBack(why, seen) {
    if (big.coming || !mayFill() || !aud.isOpen()) return;
    // the tab's list can be a moment behind the window's own: either will do
    const find = () => {
      const list = details && details.screens.length > 1 ? details.screens : seen && seen.screens;
      if (!list || list.length < 2 || !bigFactsNow().whole) return null;
      const laptop = details && curIdx() >= 0 ? details.screens[curIdx()] : null;
      const t = details && details.screens.length > 1 ? Rules.pickRoomScreen(plainScreens(), curIdx(), tried) : -1;
      const sc = t >= 0 && plainScreens()[t].isInternal !== true && t !== curIdx() ? details.screens[t] : list.find((x) => x.isInternal === false || (x.isInternal !== true && (!laptop || x.left !== laptop.left)));
      if (sc && t >= 0) targetIdx = t;
      return sc || null;
    };
    const t0 = performance.now(), full = () => { const sc = find(), asked = sc ? aud.tryFull(sc) : null; return asked || Promise.resolve(false); };
    const tell = (how) => {
      const words = why + ": " + how + ", " + Math.round(performance.now() - t0) + " ms" + (how !== "full" && aud.why() ? ", " + aud.why() : "");
      console.info("greenroom: " + words); sendControl({ type: "timing", ms: {}, path: words });
    };
    big.coming = true; big.backAt = Date.now(); big.backTries = 0;
    full().then((ok) => {
      if (ok) return "full";
      return aud.comeBack(find).then((up) => { if (!up) return "refused"; big.placed = true; render(); return full().then((f) => (f || aud.filled() ? "full" : "placed")); });
    }).then((how) => { big.coming = false; tell(how); render(); });
  }
  // A further screen event soon after: what the browser allows just after one is tried again, three times at most.
  function againFull() {
    if (!(Date.now() - big.backAt < 6000) || big.backTries >= 3 || !mayFill() || aud.filled()) return;
    const sc = details && details.screens[targetIdx];
    if (!sc) return;
    big.backTries += 1;
    const asked = aud.tryFull(sc);
    if (asked) asked.then(() => render());
  }
  // One line in the Mac's log at every change between full and not full, with the reason.
  function fillLog() {
    if (!controlOpen) return;
    const full = aud.filled() || tabUp();
    if (!full && !big.filling) big.fromList = false;
    if (full) big.listWhy = "";
    const why = full && big.fromList ? "from the screen list" : big.listWhy || aud.why();
    const words = "audience: " + (full ? "full" : "not full" + (!bigWanted() ? ", not asked for" : !aud.isOpen() ? ", no window" : big.held ? ", taken off" : !second() ? ", no second screen" : aud.waits() ? ", waits for a click" : "")) + (why ? " (" + why + ")" : "");
    if (words === big.fullSaid || (!big.fullSaid && !aud.isOpen() && !full)) return;
    if (sendControl({ type: "timing", ms: {}, path: words })) { big.fullSaid = words; console.info("greenroom: " + words); }
  }
  // The screen list has just closed on a picked screen, and Chrome (139) counts that as a new press: the small window is filled by
  // it, logo only, whether or not the Mac has said it wants the audience screen. Called before anything is awaited. Where the
  // screens are not allowed yet, the same press asks for them first. Never the laptop's own display.
  function fillFromList() {
    big.listAt = Date.now(); big.listWhy = "";
    if (!(bigWanted() || roomLaptop) || !navigator.userActivation || !aud.isOpen() || window.screen.isExtended !== true || byHand() || aud.byHand() || access.state() === "blocked" || big.direct || big.noPlace || big.held || aud.filled() || aud.showing()) return;
    const done = (why) => { big.filling = false; if (why) big.listWhy = why; render(); };
    const go = () => {
      if (!aud.isOpen() || !details) return done("");
      if (!navigator.userActivation.isActive) return done("no press left after the screen list");
      if (!aud.spot()) { big.filling = true; setTimeout(go, 100); return; }   // the window is still loading (a very quick pick)
      const t = targetIdx >= 0 && targetIdx !== curIdx() && details.screens[targetIdx] ? targetIdx : Rules.pickRoomScreen(plainScreens(), curIdx(), tried);
      if (t < 0 || t === curIdx() || plainScreens()[t].isInternal === true) return done("");
      targetIdx = t; big.fromList = true; big.filling = true;
      aud.askFull(details.screens[t]);
      setTimeout(() => done(""), 800);
    };
    if (details) return go();
    if (!navigator.userActivation.isActive) return done("no press left after the screen list");
    big.filling = true;
    access.request().then((r) => { if (r !== "granted") return done("screens not allowed: " + r); details = access.details(); go(); });
  }
  // The screen list took the full screen away and has now closed with a good pick: asked once more, with the press if a quick
  // pick left it, else without.
  function afterList() {
    const was = big.dropped; big.dropped = false;
    const sc = was && details && details.screens[targetIdx];
    if (!sc || !aud.isOpen() || aud.filled() || big.filling) return;
    if (navigator.userActivation && navigator.userActivation.isActive) { aud.askFull(sc); setTimeout(() => fullSaid("after the screen list", aud.filled()), 500); }
    else silentFull("after the screen list", () => sc, false);
  }
  // Any press or key of theirs anywhere on this page, the chat too, fills a window that waits (handed over: typing and focus
  // stay where they are). Not the presses that take it away.
  const AWAY = '#bigStop, #hideStop, #roomStopLeave, #roomLeave, [data-action="unshow"]';
  const NO_PRESS = /^(Escape|Tab|Shift|Control|Alt|Meta|CapsLock)$/;
  function fillFromPress(e) {
    if (!(details || byHand()) || !bigWanted() || big.held || big.noPlace || !aud.waits() || !second() || (e.type === "keydown" && NO_PRESS.test(e.key))) return;
    if (e.target && e.target.closest && e.target.closest(AWAY)) return;
    if (!bigFactsNow().whole && !aud.showing()) return;
    aud.askFull(details && targetIdx >= 0 ? details.screens[targetIdx] : undefined);
  }
  ["pointerdown", "keydown"].forEach((t) => document.addEventListener(t, fillFromPress, true));
  // After a reload with it up: the window is opened at once, small (only where pop-ups are allowed), so the Share press fills it.
  function preOpen() {
    if (big.preTried || !big.reload || !details || !second() || byHand() || aud.isOpen()) return;
    big.preTried = true;
    const t = Rules.pickRoomScreen(plainScreens(), curIdx(), tried);
    if (t < 0) return;
    targetIdx = t; big.standby = true;
    const place = audienceSpot(true);
    aud.open(Rules.smallFeatures(place), { screen: details.screens[t], place });
  }
  // The press on the name screen's Share: the audience screen it was up on before this page was reloaded is filled by it, with
  // the logo until the picture is picked. Where no window could wait, it is put there now and the next press fills it.
  function shareFills() {
    if (!roomLaptop) return;   // not wanted here, or not known: nothing opens and nothing is touched
    if (!big.reload) { openAhead(); return; }
    if (!second() || !(details || byHand())) return;
    big.standby = true;
    if (aud.isOpen()) { if (details && targetIdx >= 0) aud.askFull(details.screens[targetIdx]); }
    else openFromPress();
  }
  // The first Share of all, with a second display known to be there and the room's choice known to be this laptop: the window
  // to be filled has to exist before the Mac asks. Opened from this press (the picker first: it
  // does not use the press up), with the logo, over there where the screens are already allowed. One display: no window. Not
  // asked for after all: it goes (bigHeard).
  function openAhead() {
    if (aud.isOpen() || window.screen.isExtended !== true || typeof window.getScreenDetails !== "function" || !bigCan() || byHand() || access.permission() === "denied") return;
    big.standby = true; big.ahead = true; big.escaped = false;
    if (details) { openFromPress(); return; }
    const place = audienceSpot(true);
    aud.open(Rules.smallFeatures(place), { place });
  }
  // a moved video stops
  function audienceMoved() { try { const p = el.roomVideo.play(); if (p && p.catch) p.catch(() => {}); } catch (_) {} }
  function audienceShown(w) {
    audienceMoved();
    if (big.autoFs && big.direct) { try { const p = w.document.documentElement.requestFullscreen(); if (p && p.catch) p.catch(() => {}); } catch (_) {} }
    cropApply(true); bar.fsAt = Date.now(); bar.lastMove = -1;
  }
  // A moment after it opened or moved: is it where it was put? (rules.js placedOn; only Linux is known to ignore that.)
  function audiencePlaced() {
    big.placed = false; clearTimeout(big.placeTimer);
    big.placeTimer = setTimeout(() => {
      const spot = aud.spot(), sc = details && details.screens[targetIdx];
      if (!spot) return;
      if (!sc) { if (!aud.showing()) { big.hand = true; aud.toHand(); render(); } return; }
      if (PLATFORM === "linux" && !Rules.placedOn({ x: spot.x, y: spot.y, screen: sc, current: spot.current })) {
        big.noPlace = true; aud.close();   // never left lying in the share: from now on the tab itself goes, on a press
      } else {
        big.placed = true;
        if (aud.isOpen() && !aud.full() && spot.current && !Rules.windowCovers(Object.assign({ screen: sc }, aud.facts()))) aud.fit(sc);
        // not proven to be over there: the window is not where it was put (over there with only the logo so far is fine)
        const there = !!spot.current && Math.abs(spot.current.left - sc.left) <= 2 && Math.abs(spot.current.top - sc.top) <= 2;
        if (aud.isOpen() && !aud.showing() && !there) { big.hand = true; aud.toHand(); }
      }
      enforceRoom(); render();
    }, Rules.PLACE_SETTLE_MS);
  }
  // `byUs` false: they closed it, or pressed Esc out of it. It does not go back by itself then.
  function audienceClosed(byUs) {
    big.ahead = false; big.filling = false; big.fromList = false; clearTimeout(big.aheadTimer); big.aheadTimer = 0;
    if (!byUs) big.held = true;
    big.standby = false; big.offSince = 0;
    audienceMoved();
    enforceRoom(); hostSlideRender(); render();
  }
  // Only the buttons send the window over: a press anywhere else is the presenter's own (typing in the chat).
  // The card's button may change its meaning between the press and its click (filled: "Take it off the audience screen"): the click means what was pressed.
  ["pointerdown", "keydown"].forEach((t) => document.addEventListener(t, (e) => { big.pressed = el.bigBtn.dataset.action || ""; big.autos = 0; }, true));
  ["pointerup", "pointercancel", "keyup"].forEach((t) => document.addEventListener(t, () => setTimeout(() => { big.pressed = ""; }, 0), true));
  window.addEventListener("pagehide", () => aud.close());
  function screen(which) {                                  // "code" | "knock" | "connect" | "ready"
    if (which === "code" || which === "ended" || which === "trouble") { dropHeld(); if (aud.isOpen()) aud.close(); big.wasLive = false; }   // left, ended or a dead code: the capture stops at once, the audience window goes
    scr = which; document.body.dataset.scr = which;
    if (which !== "hand") bootDone();
    if (which !== "ready") { ctlSync(); document.body.removeAttribute("data-roomlook"); }
    if (which !== "ready") checkAbort();   // the check's filler must never compete with a share
    Object.keys(el.screens).forEach((k) => { el.screens[k].hidden = k !== which; });
    el.chip.hidden = which !== "ready" || roomPage || blocked;   // a small dot, once connected (a room says it in words)
    const h = el.heads[which]; if (h) { try { h.focus({ preventScroll: true }); } catch (_) {} }
    window.scrollTo(0, 0);
    hostSlideRender();
    if (which === "ready") render();
  }

  document.addEventListener("fullscreenchange", () => { enforceRoom(); hostSlideRender(); render(); });
  document.addEventListener("visibilitychange", () => { if (document.visibilityState === "visible") access.check(); enforceRoom(); syncRoom(); render(); });
  window.addEventListener("resize", () => { enforceRoom(); render(); });
  setInterval(() => { if (presenting) { render(); barUpdate(); } }, 500);   // the events can lag: while live the verdict is also checked twice a second
  // The screens changed (a plug, an unplug, Extend or Mirror): look again. One second of polling is the fallback for browsers that miss the event.
  try { window.screen.addEventListener("change", () => { enforceRoom(); render(); }); } catch (_) {}
  setInterval(() => { if (scr === "ready") render(); }, 1000);

  // ---------- the code: six boxes (the audience page's behaviour: typing advances, paste fills all, digits only).
  // The hidden #pcode holds the joined value.
  const boxes = [];
  for (let i = 0; i < 6; i++) {
    const b = document.createElement("input");
    b.type = "text"; b.maxLength = 6; b.inputMode = "numeric"; b.autocomplete = i === 0 ? "one-time-code" : "off"; b.spellcheck = false;
    b.setAttribute("pattern", "[0-9 ]*"); b.setAttribute("autocorrect", "off");
    b.setAttribute("aria-label", "Character " + (i + 1) + " of 6");
    el.boxes.appendChild(b); boxes.push(b);
  }
  function getCode() { return boxes.map((x) => x.value).join(""); }
  function syncCode() { el.pcode.value = getCode(); peekMode(Rules.cleanCode(getCode())); boxes.forEach((x) => x.classList.toggle("has", !!x.value)); el.boxes.classList.remove("bad"); }
  function setBox(i, ch) { boxes[i].value = ch; }
  function fillBoxes(str, from) {
    const c = Rules.cleanCode(str);
    for (let k = 0; k < c.length && from + k < 6; k++) boxes[from + k].value = c[k];
    syncCode(); boxes[Math.min(from + c.length, 5)].focus();
    goIfRoom();
  }
  // A room's code needs no Continue: it goes at the sixth digit. Any other waits for the press, as before.
  function goIfRoom() {
    const c = getCode();
    if (!Rules.isCode(c) || el.codeBtn.disabled) return;
    Promise.resolve(peeked.wait).then(() => { if (peeked.room && peeked.code === c && getCode() === c && scr === "code" && !el.codeBtn.disabled) lookUp(c); });
  }
  function setCodeValue(c) { const v = Rules.cleanCode(c); boxes.forEach((x, k) => { x.value = v[k] || ""; }); syncCode(); }
  boxes.forEach((b, i) => {
    b.addEventListener("input", () => {
      const v = Rules.cleanCode(b.value); b.value = ""; codeMsg("");
      if (!v) { setBox(i, ""); syncCode(); return; }
      if (v.length === 1) setBox(i, "");
      fillBoxes(v, i);
    });
    b.addEventListener("keydown", (e) => {
      if (e.key === "Backspace" && !b.value && i > 0) { e.preventDefault(); setBox(i - 1, ""); syncCode(); boxes[i - 1].focus(); }
      else if (e.key === "ArrowLeft" && i > 0) { e.preventDefault(); boxes[i - 1].focus(); }
      else if (e.key === "ArrowRight" && i < 5) { e.preventDefault(); boxes[i + 1].focus(); }
    });
    b.addEventListener("focus", () => b.select());
    b.addEventListener("paste", (e) => {
      const t = (e.clipboardData || window.clipboardData).getData("text"); e.preventDefault();
      if (Rules.cleanCode(t).length === 6) { setCodeValue(""); fillBoxes(t, 0); } else fillBoxes(t, i);
    });
  });
  // Setting #pcode from outside (a script, autofill) fills the boxes.
  el.pcode.addEventListener("input", () => { const c = Rules.cleanCode(el.pcode.value); setCodeValue(c); codeMsg(""); });
  // A remembered code is never shown, pre-filled or resumed before it has been checked with GET .../mode (404 = the session is gone). The link code
  // (#code or ?c=) and the stored one are checked the same way; `checked` is what the rest of the page waits for.
  function forgetCode() {
    store.del("gr.pcode"); store.del("gr.ptoken"); setCodeValue("");
    try { history.replaceState(null, "", location.pathname + location.search.replace(/([?&])c=[^&]*&?/, "$1").replace(/[?&]$/, "")); } catch (_) {}
  }
  // This tab has seen that the code was a room's: what is said about it later is in a room's words.
  const wasRoom = (c) => store.get("gr.room") === c;
  function staleShow(line) { const c = startCode(); const room = wasRoom(c); forgetCode(); screen("code"); codeMsg(line || Rules.said(Rules.STALE_LINE, room), true); }
  const addressCode = () => Rules.rememberedCode((location.hash || "").replace(/^#/, ""), new URLSearchParams(location.search).get("c"), "");
  const startCode = () => Flow.startCode(addressCode(), Rules.rememberedCode("", null, store.get("gr.pcode")), store.get("gr.ptoken"));
  // The knock's state for a kept token: "pending" | "allowed" | "" (anything else) | null (not reached).
  function knockState(c, t) {
    return fetch(STAGE + "/" + c + "/knock?t=" + encodeURIComponent(t), { cache: "no-store", signal: timeoutSignal(8000) })
      .then((r) => r.json().catch(() => ({})).then((j) => (r.status === 200 && j && (j.state === "pending" || j.state === "allowed") ? j.state : "")), () => null);
  }
  const checked = (async () => {
    const none = { c: "", allowed: "", again: false };
    const c = startCode();
    if (!c || /^(localhost|127\.0\.0\.1)$/.test(location.hostname) && /^#demo/.test(location.hash)) return none;
    const kept = Flow.kept(store.get("gr.ptoken"), c);
    if (!kept) store.del("gr.ptoken");                     // another code's token: dropped, quietly
    const soon = (u, o) => fetch(u, { ...o, signal: timeoutSignal(6000) });   // no answer is an answer too: the page never waits for ever
    let status = 0, lost = false;
    try {
      const o = await Api.originFor(c, soon); useOrigin(o);
      const r = await fetch(STAGE + "/" + c + "/mode", { cache: "no-store", signal: timeoutSignal(8000) });
      status = r.status;
      const said = status === 200 ? await r.json().catch(() => null) : null;
      roomPage = Rules.isRoomAnswer(status, said); lost = roomPage && said.host === "lost";
      laptopCode = c; roomLaptop = roomPage && said.laptop === true;
    } catch (_) { status = status || 0; }
    if (Rules.codeCheck(status) === "gone") {
      // What it was is asked: a room that has closed says so, whether this tab saw it or not.
      const was = await Api.find(c, soon).catch(() => null);
      const over = !!(was && was.body && was.body.ended && was.body.room);
      if (over && wasRoom(c)) { roomPage = true; code = c; sessionEnd(); return none; }   // a reload of this very tab: the room has closed
      staleShow(over ? "That code has ended." : "");
      return none;
    }
    setCodeValue(c);   // /present/#CODE comes from the home page or the team QR
    let allowed = "", again = false;
    if (kept) {
      const state = await knockState(c, kept.token);
      if (state === "allowed") allowed = kept.token; else if (state !== null) store.del("gr.ptoken");
    }
    if (roomPage && !allowed) {                            // a knock of this laptop's still unanswered: the name is not asked again
      const k = keptKnock.get(), t = k && Rules.roomKnock(k, { code: c, name: k.name, now: Date.now() });
      if (t) { const state = await knockState(c, t); if (state) { again = true; el.roomName.value = k.name; } }
    }
    return { c, allowed, again, lost };
  })();
  function codeMsg(text, bad) { el.codeMsg.textContent = text; el.codeMsg.className = "gj-msg" + (bad ? " err" : ""); el.boxes.classList.toggle("bad", !!bad); }
  // The name is required: an empty one is not sent. The field is focused and the reason sits under it (aria-invalid + aria-describedby).
  function nameCheck(input, msg) {
    const bad = Rules.nameProblem(input.value);
    msg.textContent = bad;
    if (bad) { input.setAttribute("aria-invalid", "true"); input.setAttribute("aria-describedby", msg.id); try { input.focus(); } catch (_) {} }
    else { input.removeAttribute("aria-invalid"); input.removeAttribute("aria-describedby"); }
    return !bad;
  }
  for (const [i, m] of [[el.startName, el.startNameMsg]]) i.addEventListener("input", () => { if (Rules.cleanName(i.value)) { m.textContent = ""; i.removeAttribute("aria-invalid"); i.removeAttribute("aria-describedby"); } });
  el.pname.value = store.get("gr.pname") || ""; el.startName.value = el.pname.value;
  // The own window was pointed at a code after it loaded (a window left open from an earlier try, reused by name): restart it cleanly,
  // or leave it alone when it is already on that very session.
  window.addEventListener("hashchange", () => {
    if (!IN_OWN) return;
    const given = Rules.cleanCode((location.hash || "").replace(/^#/, ""));
    if (Rules.ownHashAction({ given, code, ended, scr }) !== "restart") return;
    store.del("gr.ptoken"); location.reload();
  });
  { const q = new URLSearchParams(location.search); if (q.has("go")) { q.delete("go"); const qs = q.toString(); try { history.replaceState(null, "", location.pathname + (qs ? "?" + qs : "") + location.hash); } catch (_) {} } }
  el.codeForm.addEventListener("submit", (e) => {
    e.preventDefault();
    const c = Rules.cleanCode(getCode());
    if (!Rules.isCode(c)) { codeMsg("The code has six digits.", true); boxes[Math.min(c.length, 5)].focus(); return; }
    lookUp(c);
  });
  // The code first (day 21): what it is for decides what comes next, on this same page. A wrong one is said under the boxes and
  // stays typed; an audience code opens Ask; a presenter code asks the name. A late answer is ignored (attempts).
  function lookUp(c) {
    const mine = attempts.next(); formChosen = false; codeMsg(""); busy(el.codeBtn, true, "Checking the code\u2026");
    const no = (text) => { busy(el.codeBtn, false); codeMsg(text, true); };
    Api.find(c).then((r) => {
      if (!attempts.current(mine)) return;
      if (r.status === 200) useOrigin(r.origin);
      if (r.status === 200 && r.body && !r.body.ended && Flow.route(r.body.kind) === "ask") {
        const path = Flow.path("ask", c);
        if (window.GreenroomEnter) window.GreenroomEnter(path); else location.href = path;
        return;
      }
      const bad = Rules.codeProblem("team", r.status, r.body);
      if (bad) { no(bad); return; }
      if (browserBlocks(c)) return;
      try { history.replaceState(null, "", location.pathname + location.search + "#" + c); } catch (_) {}
      peekMode(c);
      return Promise.race([peeked.wait, new Promise((ok) => setTimeout(ok, Rules.ROOM_PEEK_MS))]).then(() => {
        if (!attempts.current(mine)) return;
        busy(el.codeBtn, false);
        if (peeked.code === c && peeked.room) enterRoom(c); else showStart(c);
      });
    }).catch(() => { if (attempts.current(mine)) no("Can\u2019t reach Greenroom. Check your connection."); });
  }
  // The first click of a tab (Ask to present on the code form, or Start on the ready screen): browser check, then the own window, which knocks.
  function ask(c) {
    attempts.next(); formChosen = false;
    store.set("gr.pname", Rules.cleanName(el.pname.value));
    if (browserBlocks(c)) return;                          // the browser check comes first: nothing opens, nothing is sent
    peekMode(c);
    const go = () => {
      if (peeked.code === c && peeked.room) { enterRoom(c); return; }   // a Rooms room: never a window of its own, and the share is asked first
      if (moveToOwnWindow(c, () => begin(c))) return;      // the window carries on: knock, steps, share, Go
      begin(c);
    };
    // Not answered yet: wait a little (well inside the click's activation, so a window can still open), then today's flow.
    if (peeked.code === c && peeked.wait) { busy(el.codeBtn, true, "Checking the code\u2026"); Promise.race([peeked.wait, new Promise((ok) => setTimeout(ok, Rules.ROOM_PEEK_MS))]).then(() => { busy(el.codeBtn, false); go(); }); }
    else go();
  }
  // ---------- the start screen (a tab with a valid code) and the trouble screen (an own window after an error). Pure choice: rules.js startScreen.
  let formChosen = false, startCodeNow = "", troubleCodeNow = "";   // formChosen: the presenter asked for the code form (typed, or "Use a different code")
  function showStart(c) {
    peekMode(c); startCodeNow = c; el.startLine.textContent = Rules.startLine(c); el.startName.value = el.pname.value;
    screen("start"); try { el.startBtn.focus({ preventScroll: true }); } catch (_) {}
  }
  function chooseOtherCode() {
    busy(el.codeBtn, false); attempts.next(); formChosen = true; ended = true; connGen++; knockGen++; clearTimeout(knockTimer); firstJoin = null;
    if (roomPage) { roomPage = false; inTab = false; store.del("gr.intab"); }
    setCodeValue(""); store.del("gr.pcode"); busy(el.codeBtn, false);
    try { history.replaceState(null, "", location.pathname + location.search); } catch (_) {}
    screen("code"); codeMsg(""); boxes[0].focus();
  }
  // An error in a window that carries on itself never lands on the code form (it has a valid code): the message and Try again.
  let nameNeeded = false;   // the server wanted a name (this window had none): back to a field, never to "Try again"
  function backToCode(message) {
    const c = Rules.cleanCode(code || getCode()), line = Rules.troubleLine(message);
    busy(el.codeBtn, false);
    if (roomPage && !formChosen && Rules.isCode(c)) { const named = nameNeeded; nameNeeded = false; showRoom(c, named ? "" : message); if (named) nameCheck(el.roomName, el.roomNameMsg); return; }
    if (nameNeeded) {
      nameNeeded = false;
      if (Rules.isCode(c)) { showStart(c); el.startName.value = ""; nameCheck(el.startName, el.startNameMsg); return; }
      screen("code"); return;
    }
    const which = Rules.startScreen({ inOwnWindow: hereNow(), hasValidCode: Rules.isCode(c), typedByUser: formChosen, lastError: line });
    if (which === "trouble") { troubleCodeNow = c; el.troubleLine.textContent = line; screen("trouble"); return; }
    screen("code"); codeMsg(message || "", !!message);
  }
  el.endedOther.addEventListener("click", () => { store.del("gr.ptoken"); store.del("gr.pcode"); location.href = "/"; });
  el.startBtn.addEventListener("click", () => { if (!nameCheck(el.startName, el.startNameMsg)) return; el.pname.value = el.startName.value; ask(startCodeNow); });
  el.startName.addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); el.startBtn.click(); } });
  el.startOther.addEventListener("click", chooseOtherCode);
  el.troubleOther.addEventListener("click", chooseOtherCode);
  el.troubleAgain.addEventListener("click", () => { knockOwn(troubleCodeNow); });
  // Ask to join with this code: the host sees a knock and answers Allow or Decline (docs/specs/stage-webrtc.md, S12).
  // The order is: code, browser check, knock, (allowed), extend, allow, share, go. A browser that cannot present never knocks.
  function browserBlocks(c) {
    if (CAN_KNOCK) return false;
    blocked = true; blockedCode = Rules.isCode(c) ? c : ""; copied = false; busy(el.codeBtn, false); codeMsg(""); screen("ready");
    return true;
  }
  function begin(c, waiting) { if (browserBlocks(c)) return; Api.originFor(c).then((o) => { useOrigin(o); beginOn(c, waiting); }); }
  function beginOn(c, waiting) {
    code = c; ended = false; retryN = 0; downSince = 0; busy(el.codeBtn, true, "Contacting Greenroom…"); codeMsg("");
    T.t0 = performance.now(); T.marks = {}; T.sent = false; T.pair = ""; tMark("entered");
    el.knockCode.textContent = Rules.groupCode(c); el.knockName.textContent = Rules.cleanName(el.pname.value);
    firstJoin = (ok, message) => {
      firstJoin = null; busy(el.codeBtn, false);
      if (!ok) { ended = true; backToCode(message); return; }
      store.set("gr.pcode", code); codeMsg(""); showError("");
      if (roomPage) { roomDraw("connecting"); setConn("connecting", "Connecting"); return; }   // the same screen; its one line changes
      screen("connect"); setConn("connecting", "Connecting");
    };
    if (waiting) waitForHost(++connGen, waiting);          // a room knock still unanswered: wait on it, no second one
    else connect();
  }

  // ---------- A Rooms room (rules.js roomStep): the name and "Share my screen" (Chrome's picker straight from the press), the knock once a
  // screen is picked, one waiting screen, live. The picked screen stays on this laptop (`held`) until the host has let them in.
  let roomPage = false, held = null, roomCode = "", roomState_ = "name", roomLiveAt = 0, roomTimer = 0;
  const tabId = Math.random().toString(36).slice(2);
  const keptKnock = {
    get() { try { return JSON.parse(localStorage.getItem("gr.knock") || "null"); } catch (_) { return null; } },
    set(c, name, token) { try { localStorage.setItem("gr.knock", JSON.stringify({ code: c, name, token, at: Date.now(), tab: tabId })); } catch (_) {} },
    take() { const k = keptKnock.get(); if (k) { k.tab = tabId; try { localStorage.setItem("gr.knock", JSON.stringify(k)); } catch (_) {} } },
    del() { try { localStorage.removeItem("gr.knock"); } catch (_) {} },
    name() { try { return localStorage.getItem("gr.name") || ""; } catch (_) { return ""; } },
    saveName(n) { try { localStorage.setItem("gr.name", n); } catch (_) {} },
  };
  function dropHeld() { const s = held; held = null; clearTimeout(roomTimer); roomLiveAt = 0; if (s) s.getTracks().forEach((t) => t.stop()); }
  // The keyboard goes with the screen: to the one thing to press, else to the title. The name screen places its own.
  function roomFocus() {
    if (scr !== "room" || !el.roomField.hidden) return;
    const to = !el.roomShare.hidden ? el.roomShare : !el.roomAgain.hidden ? el.roomAgain : el.roomTitle;
    try { to.focus({ preventScroll: true }); } catch (_) {}
  }
  // A room's picture; an everyday session never asks for one, and none is loaded for it.
  function art(img, name) {
    if (!img) return;
    const src = name ? "/shared/pictures/" + name + ".jpg" : "";
    if (src && img.getAttribute("src") !== src) img.setAttribute("src", src);
    img.hidden = !name;
  }
  // Is the token kept here for this room one the host has already said yes to?
  function letInAlready() { try { const a = JSON.parse(store.get("gr.ptoken") || "null"); return !!a && a.code === roomCode && !!a.token; } catch (_) { return false; } }
  function roomDraw(state, message) {
    const v = Rules.roomStep(state, letInAlready(), PLATFORM, /^(Safari|Firefox)/.test(BROWSER)), changed = state !== roomState_;
    roomState_ = state;
    art(el.roomPic, Rules.roomPicture(state));
    el.roomTitle.textContent = v.title; el.roomSmall.textContent = v.small;
    el.roomField.hidden = !v.field; el.roomLine.textContent = v.line; el.roomLine.hidden = !v.line;
    el.roomShare.hidden = !v.button; const t = el.roomShare.querySelector(".t"); if (t && v.button) t.textContent = v.button;
    el.roomAgain.hidden = !v.again; el.roomLeave.textContent = v.leave; el.roomLeave.className = v.soft ? "gj-btn soft" : "gj-link";
    message = Rules.said(message || "", true);
    el.roomMsg.textContent = message; el.roomMsg.className = "gj-msg" + (message ? " err" : "");
    el.roomSettings.hidden = !(message === Rules.SCREEN_RECORDING_HELP && PLATFORM === "mac");
    if (!el.roomSettings.hidden) el.roomSettings.setAttribute("href", Rules.SCREEN_RECORDING_SETTINGS);
    if (changed) roomFocus();
  }
  // Day 31: would the room give this laptop the audience screen? Asked of the room's code while the name screen waits, so
  // the Share press knows with nothing awaited. No answer, or an older Mac: no.
  let roomLaptop = false, laptopCode = "", laptopTimer = 0;
  function askLaptop(c) {
    clearTimeout(laptopTimer);
    if (c !== laptopCode) { laptopCode = c; roomLaptop = false; }
    laptopTimer = setTimeout(() => {
      if (scr !== "room" || roomCode !== c) return;
      if (window.screen.isExtended !== true || held) return askLaptop(c);   // one display, or already pressed
      fetch(STAGE + "/" + c + "/mode", { cache: "no-store", signal: timeoutSignal(6000) }).then((r) => (r.ok ? r.json() : null))
        .then((j) => { if (j && laptopCode === c) roomLaptop = j.laptop === true; }, () => {}).then(() => { if (laptopCode === c) askLaptop(c); });
    }, 3000);
  }
  function showRoom(c, message, state) {
    // Back at the name screen nothing is held, and a screen still being picked is let go when it comes.
    dropHeld(); shareGen++;
    roomPage = true; roomCode = c; inTab = true; store.set("gr.intab", "1");
    busy(el.roomShare, false);
    if (!el.roomName.value) el.roomName.value = keptKnock.name() || el.pname.value;
    store.set("gr.room", c);
    roomDraw(state === "takeover" || state === "moved" || (state && Rules.cleanName(el.roomName.value)) ? state : "name", message);
    if (scr !== "room") { screen("room"); roomFocus(); }
    askLaptop(c);
    // With a keyboard, typing goes straight into the one thing to do. Not on touch, where it would raise the keyboard.
    if (!el.roomField.hidden && !window.matchMedia("(pointer: coarse)").matches) el.roomName.focus({ preventScroll: true });
  }
  // Back to the name screen with nothing running. The knock or the token is kept, so the next press does not knock again.
  function roomRest(message, state) {
    connGen++; knockGen++; clearTimeout(knockTimer); clearTimeout(retryTimer); firstJoin = null; ended = true;
    teardownPeer(); token = "";
    if (big.ahead) aud.close();   // nothing is being shared any more
    dropHeld(); showRoom(roomCode, message, state);
  }
  function roomJoin(c) {
    if (moveTicket) { roomDraw("connecting"); token = ""; code = c; ended = false; begin(c); return; }   // their place is waiting: no name, no knock
    const name = Rules.cleanName(el.pname.value);
    let allowed = "";
    try { const a = JSON.parse(store.get("gr.ptoken") || "null"); if (a && a.code === c) allowed = String(a.token || ""); } catch (_) {}
    const waiting = allowed || Rules.roomKnock(keptKnock.get(), { code: c, name, now: Date.now() });
    roomDraw("waiting");
    token = ""; code = c; ended = false;
    if (!waiting) { begin(c); return; }
    const my = ++knockGen, s = held;
    Api.originFor(c).then((o) => { useOrigin(o); return fetch(STAGE + "/" + c + "/knock?t=" + encodeURIComponent(waiting), { cache: "no-store", signal: timeoutSignal(8000) }); })
      .then((r) => r.json().catch(() => ({})).then((j) => Rules.roomKnockNext(r.status, j && j.state)))
      .catch(() => "wait")                                 // not reached: wait on the same token, the poll settles it
      .then((next) => {
        if (my !== knockGen || held !== s) return;
        if (next === "rejoin") { keptKnock.del(); token = waiting; roomDraw("connecting"); begin(c); }
        else if (next === "wait") { keptKnock.take(); begin(c, waiting); }
        else { keptKnock.del(); store.del("gr.ptoken"); begin(c); }
      });
  }
  // The press: the picker opens straight from it (nothing awaited first), and only a picked screen is followed by the knock.
  function roomShareMine() {
    if (el.roomShare.disabled || (!moveTicket && !nameCheck(el.roomName, el.roomNameMsg))) return;
    const name = Rules.cleanName(el.roomName.value);
    if (name) { el.pname.value = name; store.set("gr.pname", name); keptKnock.saveName(name); }
    dropHeld(); el.roomMsg.textContent = ""; el.roomSettings.hidden = true;
    const media = askScreen(Rules.shareOnlyOptions({ width: window.screen.width, height: window.screen.height, dpr: window.devicePixelRatio }, soundAsk()));
    shareFills();
    const my = ++shareGen, pressedAt = Date.now();
    busy(el.roomShare, true, "Waiting for your browser\u2026");
    media.then((s) => {
      busy(el.roomShare, false);
      if (my !== shareGen || scr !== "room" || away) { s.getTracks().forEach((t) => t.stop()); return; }
      held = s;
      fillFromList();
      s.getVideoTracks()[0].addEventListener("ended", () => { if (held !== s) return; if (away) dropHeld(); else roomRest(Rules.ROOM_ENDED_LINE); });
      roomJoin(roomCode);
    }, (err) => { soundFailed(err); busy(el.roomShare, false); if (!bigWanted() && aud.isOpen()) aud.close(); if (my === shareGen) { roomDraw(roomState_, Rules.roomPickerLine(err, PLATFORM, Date.now() - pressedAt)); roomFocus(); } });
  }
  // Let in and connected: the picture goes up with no further press.
  function roomGo() {
    clearTimeout(roomTimer);
    if (scr !== "room" || !held || !controlOpen) return;
    roomLiveAt = roomLiveAt || Date.now();
    if (!Rules.roomGoLive({ controlOpen, capsKnown, mode: mdb.mode, liveFor: Date.now() - roomLiveAt })) { roomTimer = setTimeout(roomGo, 250); return; }
    const s = held; held = null; roomLiveAt = 0;
    useStream(s, true);
    toReady("", false);
  }
  el.roomShare.addEventListener("click", roomShareMine);
  el.roomName.addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); el.roomShare.click(); } });
  el.roomName.addEventListener("input", () => { if (Rules.cleanName(el.roomName.value)) { el.roomNameMsg.textContent = ""; el.roomName.removeAttribute("aria-invalid"); el.roomName.removeAttribute("aria-describedby"); } });
  el.roomAgain.addEventListener("click", () => { retryN = 0; clearTimeout(retryTimer); roomDraw("connecting"); setConn("connecting", "Connecting"); connect(); });
  el.roomLeave.addEventListener("click", () => {
    if (away) { const c = roomCode; code = c; keptKnock.del(); dropHeld(); endSession("", false, true, "left"); showRoom(c, "", "left"); return; }
    if (Rules.roomStep(roomState_).leave !== "Cancel") { chooseOtherCode(); return; }
    if (token) { byeNow("left"); store.del("gr.ptoken"); hostChat.close(); }         // let in already: tell the Mac they have gone
    roomRest("");
  });
  // Another tab of this laptop took the same knock over: this one steps back, so there is one asker.
  window.addEventListener("storage", (e) => {
    if (e.key !== "gr.knock" || !e.newValue || scr !== "room" || roomState_ !== "waiting") return;
    let k = null; try { k = JSON.parse(e.newValue); } catch (_) {}
    if (k && k.tab !== tabId && k.code === roomCode) roomRest(Rules.ROOM_ELSEWHERE_LINE);
  });

  // ---------- A room whose Mac is gone (day 27): one calm screen, nothing sent, the picked screen kept, and a quiet question until it is back.
  let away = false, awayTimer = 0, downSince = 0;
  function enterRoom(c) { const lost = peeked.lost; peeked.lost = false; showRoom(c); if (lost) hostAway(); }
  function hostAway() {
    if (away || sessionOver || !roomPage || !(roomCode || code)) return;
    away = true; connGen++; knockGen++; clearTimeout(retryTimer); clearTimeout(knockTimer); clearTimeout(roomTimer);
    roomLiveAt = 0; retryN = 0; downSince = 0; firstJoin = null; ended = true;
    if (code) store.set("gr.pcode", code);
    teardownPeer(); leaveFullscreen(); hostLostShow(false); showError(""); busy(el.codeBtn, false); busy(el.roomShare, false);
    roomDraw("hostgone");
    if (scr !== "room") screen("room");
    roomFocus();
    awayTimer = setInterval(askHost, Rules.HOST_ASK_MS);
  }
  function awayStop() { away = false; downSince = 0; clearInterval(awayTimer); }
  // Removed from presenting: no stream of theirs is left, so the room is asked now and then whether it has closed, while they
  // still sit on the name screen. Closed: "The room closed. Thank you." as everybody else gets.
  let closedTimer = 0;
  function watchClosed(c) {
    clearInterval(closedTimer);
    closedTimer = setInterval(() => {
      if (sessionOver || scr !== "room" || roomCode !== c || roomState_ !== "name") { clearInterval(closedTimer); return; }
      fetch(STAGE + "/" + c + "/state", { cache: "no-store" })
        .then((r) => (r.status === 404 ? Api.find(c).then((f) => ({ ended: !!(f.body && f.body.ended) })) : r.ok ? r.json() : null))
        .then((j) => { if (j && j.ended && scr === "room" && roomCode === c) { clearInterval(closedTimer); code = c; sessionEnd(); } }).catch(() => {});
    }, Rules.HOST_ASK_MS * 3);
  }
  // What the service says of the Mac, asked without a key (so asking never counts as the host).
  function askHost() {
    const c = roomCode || code, gen = connGen;
    fetch(STAGE + "/" + c + "/state", { cache: "no-store", signal: timeoutSignal(8000) })
      .then((r) => (r.status === 404 ? Api.find(c).then((f) => ({ ended: !!(f.body && f.body.ended) })) : r.ok ? r.json() : null))
      .then((j) => {
        if (!j || gen !== connGen || (roomCode || code) !== c) return;
        if (j.ended) sessionEnd();
        else if (j.host === "lost") hostAway();
        else if (j.host === "live") hostBack();
      }).catch(() => {});
  }
  // Back: a shared or held screen carries on by itself; otherwise the one press a browser needs.
  function hostBack() {
    if (!away) return;
    awayStop(); ended = false; code = code || roomCode;
    if (stream && mode === "room") { roomDraw("connecting"); setConn("connecting", "Connecting"); connect(); }
    else if (held) { roomDraw("connecting"); roomJoin(roomCode); }
    else showRoom(roomCode, "", moveTicket ? "takeover" : Rules.cleanName(el.roomName.value) || keptKnock.name() ? "again" : "name");
  }

  // ---------- the knock: waiting for the host
  let knockGen = 0, knockTimer = 0;
  function showKnock(state) {
    const v = Rules.knockView(state);
    if (roomPage && scr === "room") {                        // declined or expired: stop the capture, say it on the name screen
      if (v.again) { keptKnock.del(); roomRest("", state === "declined" ? "turnedaway" : "noanswer"); }
      return;
    }
    el.knockHead.textContent = v.title; el.knockAgain.hidden = !v.again;
    el.knockCancel.textContent = v.again ? "Use a different code" : "Cancel";
    el.knockMark.classList.toggle("pulse", !v.again); el.knockMark.classList.toggle("still", v.again);
    if (v.again) { knockGen++; clearTimeout(knockTimer); busy(el.codeBtn, false); firstJoin = null; ended = true; connGen++; }
  }
  function waitForHost(gen, pendingToken) {
    const my = ++knockGen, started = Date.now();
    let missed = 0, asks = 0;                                // a room: polls in a row that did not reach Greenroom; polls, to ask after the Mac
    if (roomPage && scr === "room") roomDraw("waiting"); else { screen("knock"); showKnock("pending"); }
    const stale = () => my !== knockGen || gen !== connGen || ended;
    const again = () => { knockTimer = setTimeout(tick, 2000); };
    const unreached = () => { if (roomPage && scr === "room" && ++missed === 2) roomDraw("waiting", Rules.UNREACHED_LINE); again(); };
    // A room that says no more may have closed: its state is asked before the host is blamed.
    const over = (state) => {
      if (!roomPage) { showKnock(state); return; }
      // With no helper in the room the service keeps no state after the close; the code itself then says it has ended.
      const ended = () => Api.find(code).then((r) => !!(r.body && r.body.ended));
      fetch(STAGE + "/" + code + "/state", { cache: "no-store", signal: timeoutSignal(8000) })
        .then((r) => (r.status === 404 ? ended() : r.ok ? r.json().then((j) => !!(j && j.ended)) : false)).catch(() => false)
        .then((closed) => { if (stale()) return; if (closed) { sessionEnd(); el.heads.ended.textContent = Rules.ROOM_CLOSED_LINE; } else showKnock(state); });
    };
    const tick = () => {
      if (stale()) return;
      if (!missed && Date.now() - started > Rules.KNOCK_WAIT_MS) { showKnock("expired"); return; }
      if (roomPage && asks++ % 3 === 0) askHost();
      fetch(STAGE + "/" + code + "/knock?t=" + encodeURIComponent(pendingToken), { cache: "no-store", ...(roomPage ? { signal: timeoutSignal(8000) } : {}) })
        .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })))
        .then((r) => {
          if (stale()) return;
          if (roomPage && r.status >= 500) { unreached(); return; }
          if (missed >= 2 && scr === "room") roomDraw("waiting");
          missed = 0;
          const state = r.status === 200 && r.body ? r.body.state : "";
          // the choice was taken back while they wait: what was opened ahead goes at once
          if (r.status === 200 && r.body && r.body.laptop === false) { roomLaptop = false; if (big.ahead && !bigWanted()) aud.close(); }
          if (state === "allowed") { clearTimeout(knockTimer); knockGen++; admitted(gen, pendingToken, r.body.mode); }
          else if (state === "declined") showKnock(state);
          else if (state === "expired" || r.status === 403 || r.status === 404) over("expired");
          else again();
        }).catch(() => { if (!stale()) unreached(); });
    };
    tick();
  }
  function admitted(gen, t, said) {
    tMark("allowed"); modeHeard("admit", said);
    token = t; store.set("gr.ptoken", JSON.stringify({ code, token }));
    if (roomPage) keptKnock.del();
    if (firstJoin) firstJoin(true);
    openSignals(gen); makePeer(gen);
  }
  el.knockAgain.addEventListener("click", () => { begin(code); });
  el.knockCancel.addEventListener("click", () => {
    chooseOtherCode();   // an explicit choice, in any window
  });
  el.leave.addEventListener("click", () => { formChosen = true; endSession("", false, false, "left"); });
  // A room, after Stop sharing: leave. The Mac hears "bye", as from Cancel, and the name screen says so.
  el.roomStopLeave.addEventListener("click", () => { const c = code; endSession("", false, true, "left"); showRoom(c, "", "left"); });

  // ---------- signalling (AppSail)
  // Cross-origin from here to the AppSail app, so every call is a "simple" request (text/plain body, no custom headers, the
  // presenter token in ?t=): a custom header would need a CORS preflight, and AppSail's gateway answers that without CORS headers.
  function timeoutSignal(ms) { try { return AbortSignal.timeout(ms); } catch (_) { return undefined; } }
  function apiPost(path, body, withToken) {
    return fetch(STAGE + path + (withToken ? "?t=" + encodeURIComponent(withToken) : ""), { method: "POST", cache: "no-store", signal: timeoutSignal(15000), headers: { "Content-Type": "text/plain;charset=UTF-8" }, body: JSON.stringify(body) })
      .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })));
  }
  // One at a time and in order: the offer must reach the Mac before the first ICE candidate.
  function sendSignal(type, data) {
    const t = token, c = code;
    sigQueue = sigQueue.then(() => apiPost("/" + c + "/signal", { to: "host", type, data: data || {} }, t)).catch(() => {});
    return sigQueue;
  }
  function openSignals(gen) {
    closeSignals();
    lastSeq = 0; pendingIce = []; haveRemote = false;
    if (typeof EventSource !== "undefined") {
      openEs(gen);
    }
    // The polling fallback: runs whenever the stream is not open (and as a safety net it asks anyway every few seconds).
    let ticks = 0;
    pollTimer = setInterval(() => { if (gen !== connGen) return; if (!esOpen || ++ticks % 5 === 0) poll(gen); }, 1500);
    clearInterval(deadTimer);
    deadTimer = setInterval(() => { if (gen === connGen && es && Rules.streamDead(streamAt, Date.now())) { openEs(gen); } }, 3000);   // the server pings every 5 s: 12 s of silence = a dead stream
  }
  // The stream, with the room state (`room`) and the keep-alive (`ping`) it carries. Opened again when it goes quiet.
  let streamAt = 0, deadTimer = 0;
  function openEs(gen) {
    if (es) { es.onerror = es.onopen = null; try { es.close(); } catch (_) {} }
    streamAt = Date.now();
    es = new EventSource(STAGE + "/" + code + "/stream?role=presenter&t=" + encodeURIComponent(token));
    es.onopen = () => { esOpen = true; streamAt = Date.now(); };
    es.onerror = () => { esOpen = false; };
    es.addEventListener("signal", (ev) => { streamAt = Date.now(); if (gen !== connGen) return; let m; try { m = JSON.parse(ev.data); } catch (_) { return; } onSignal(m); });
    es.addEventListener("ping", () => { streamAt = Date.now(); });
    es.addEventListener("room", (ev) => { streamAt = Date.now(); if (gen !== connGen) return; let m; try { m = JSON.parse(ev.data); } catch (_) { return; } roomState(m); });
  }
  // The Mac's room state: ended stops the share at once; host lost shows the banner and the share keeps running.
  function roomState(raw) {
    const view = Rules.roomView(raw), act = Rules.roomAction(view);
    if (act === "end") sessionEnd();
    else if (!roomPage) hostLostShow(act === "lost");
    else if (act === "lost") hostAway();                    // a room has a screen of its own for this, not a banner
    else if (view) hostBack();
  }
  function hostLostShow(on) { el.hostLost.textContent = on ? Rules.HOST_LOST_LINE : ""; el.hostLost.hidden = !on; }
  // The session is over (End session, or ten minutes without the host): stop everything the page holds and say so. No way back from here.
  let sessionOver = false;
  // Everything this page may be capturing: the screen a room is holding, what is being sent, and the shared stream.
  function stopAllCapture() {
    try { dropHeld(); } catch (_) {}
    try { if (pc) pc.getSenders().forEach((x) => { try { if (x.track) x.track.stop(); } catch (_) {} }); } catch (_) {}
    try { if (stream) stream.getTracks().forEach((t) => t.stop()); } catch (_) {}
  }
  function sessionEnd() {
    if (sessionOver) return;
    stopAllCapture();                           // first of all: no fault below may leave a screen shared
    awayStop();
    sessionOver = true; ended = true; connGen++; knockGen++; clearTimeout(retryTimer); clearTimeout(knockTimer); clearInterval(deadTimer); firstJoin = null;
    hostLostShow(false);
    el.heads.ended.textContent = Rules.said(Rules.ENDED_LINE, roomPage || wasRoom(code));
    try { hostChat.close(); } catch (_) {}     // the lines go with the room
    try { resetPresenting(); } catch (_) {}   // clearStage: stops the capture, leaves full screen, clears the cards
    teardownPeer();                             // the peer, its channels and the stream
    token = ""; store.del("gr.ptoken"); store.del("gr.pcode"); store.del("gr.intab");
    try { ctlPost({ t: "ended" }); } catch (_) {}
    try { if (ctl.win && !ctl.win.closed) ctl.win.close(); } catch (_) {}
    try { if (ownWin && !ownWin.closed) ownWin.close(); } catch (_) {}
    el.chip.hidden = true; showError(""); busy(el.codeBtn, false);
    art(el.endedPic, roomPage || wasRoom(code) ? "after-the-talk" : "");
    screen("ended"); document.title = (roomPage || wasRoom(code) ? "Room closed" : "Session ended") + " \u00b7 Greenroom";
  }
  function closeSignals() { clearInterval(deadTimer); if (es) { es.onerror = es.onopen = null; es.close(); es = null; } esOpen = false; clearInterval(pollTimer); pollTimer = 0; }
  function poll(gen) {
    fetch(STAGE + "/" + code + "/state", { cache: "no-store" }).then((r) => (r.ok ? r.json() : null)).then((j) => { if (j && gen === connGen) roomState(j); }).catch(() => {});
    fetch(STAGE + "/" + code + "/signals?role=presenter&after=" + lastSeq + "&t=" + encodeURIComponent(token), { cache: "no-store" })
      .then((r) => { if (gen !== connGen) return null; if (r.status === 403 && move.ticket) { movedAway(); return null; } if (r.status === 403) { endSession(Rules.said("Another presenter took over, or this code was replaced. Type the code again.", roomPage)); return null; } goneSeen = Rules.goneStep(goneSeen, r.status, Date.now()); if (goneSeen && goneSeen.gone) { goneSeen = null; roomVanished(gen); return null; } return r.ok ? r.json() : null; })
      .then((j) => { if (j && gen === connGen) j.signals.forEach(onSignal); }).catch(() => {});
  }
  // The service forgot the room while we were in it (a restart of the server): the Mac makes the room again under the same code, and
  // this page knocks again with that code (the old token is gone) and waits to be let in, for a minute and a half, before it gives up.
  let vanishedUntil = 0, goneSeen = null;   // goneSeen: the 404s in a row (Rules.goneStep)
  function roomVanished(gen) {
    if (ended || gen !== connGen || vanishedUntil) return;
    vanishedUntil = Date.now() + Rules.vanishGraceMs;
    token = ""; store.del("gr.ptoken");
    closeSignals(); teardownPeer(); resetPresenting();
    if (scr === "ready") screen("connect");   // never the setup steps while the room is gone: the session may have ended
    setConn("connecting", "Reconnecting…");
    begin(code);
  }
  function onSignal(m) {
    if (!m || typeof m.seq !== "number") return;
    // A bye is final whatever its number: the service's own bye reuses the last number the page already has, and a seq check dropped it,
    // so an ended session fell into "the room vanished" and showed the setup steps for 90 s (S12.5).
    if (m.type === "bye" && m.data && m.data.reason === "moved" && roomPage) { movedAway(); return; }
    if (m.type === "bye") {
      if (Rules.byeIsEnd(m.data)) { sessionEnd(); return; }
      const gone = roomPage && m.data && m.data.reason === "removed" ? code : "";
      endSession(Rules.byeAction(m.data).message, true);
      if (gone) watchClosed(gone);
      return;
    }
    if (m.seq <= lastSeq) return;
    lastSeq = m.seq;
    if (m.type === "answer" && pc && m.data && m.data.sdp) {
      pc.setRemoteDescription({ type: "answer", sdp: soundTx ? Rules.musicSdp(m.data.sdp) : m.data.sdp }).then(() => { haveRemote = true; const q = pendingIce; pendingIce = []; q.forEach(addIce); }).catch(() => lost("The Mac's answer did not fit."));
    } else if (m.type === "ice") {
      if (!m.data || !m.data.candidate) return;
      if (haveRemote) addIce(m.data); else pendingIce.push(m.data);
    }
  }
  function addIce(c) { if (pc) pc.addIceCandidate(c).catch(() => {}); }

  // ---------- the connection: join, then offer
  function connect() {
    const gen = ++connGen;
    teardownPeer();
    if (firstJoin === null) setConn("connecting", retryN ? "Reconnecting…" : "Connecting");
    const join = { presenterCode: code };
    if (token) join.presenterToken = token;                // a reconnect or reload with the allowed token does not knock again
    else if (moveTicket) join.handoff = moveTicket;        // taking over from the other browser, now that a screen is picked
    join.name = Rules.cleanName(el.pname.value);   // required: the server answers name_required without one
    if (BROWSER) join.browser = BROWSER; join.canPresent = CAN_PRESENT;   // the room flow works here; the share flow works in any browser that can knock
    apiPost("/join", join).then((r) => {
      if (roomPage && r.status === 200 && r.body && r.body.knockId && r.body.presenterToken) keptKnock.set(join.presenterCode, join.name, r.body.presenterToken);
      if (gen !== connGen || ended) return;
      if (join.handoff && r.status === 410) { moveTicket = ""; store.del("gr.move"); firstJoin = null; busy(el.codeBtn, false); roomRest(Rules.MOVE_GONE_LINE); return; }
      if (join.handoff && r.status === 200) {
        moveTicket = ""; store.del("gr.move");
        const n = Rules.cleanName(r.body && r.body.name);
        if (n) { el.pname.value = n; el.roomName.value = n; store.set("gr.pname", n); keptKnock.saveName(n); }
      }
      if (r.status === 404 && Rules.vanishedStillWaiting(vanishedUntil, Date.now())) { clearTimeout(retryTimer); retryTimer = setTimeout(() => { if (!ended) connect(); }, Rules.vanishRetryMs); return; }   // the Mac is making the room again
      // A reconnect's 404 ends nothing until it has been said three times (goneStep); a code just typed is answered at once.
      goneSeen = Rules.goneStep(goneSeen, r.status, Date.now());
      const missed = r.status === 404 ? Rules.knockMissed(goneSeen, firstJoin, vanishedUntil, roomPage) : "";
      if (missed === "retry") { retryLater(gen); return; }
      if (missed === "vanished") { goneSeen = null; roomVanished(gen); return; }
      if (r.status === 404) { goneSeen = null; vanishedUntil = 0; const f = firstJoin; if (f) { forgetCode(); code = ""; f(false, Rules.STALE_LINE); } else endSession("That code no longer works. Ask the host for the code."); return; }
      if (r.status === 200 && r.body && r.body.knockId && r.body.presenterToken) {
        tMark("knock"); vanishedUntil = 0;
        if (firstJoin) { token = ""; waitForHost(gen, r.body.presenterToken); }
        else endSession("The host needs to let you in again. Enter the code to ask again.");
        return;
      }
      if (r.status === 400 && r.body && r.body.error === "name_required" && firstJoin) { nameNeeded = true; firstJoin(false, Rules.NAME_MSG); return; }
      if (r.status !== 200 || !r.body || !r.body.presenterToken) {
        if (firstJoin && r.status === 429) { firstJoin(false, (r.body && r.body.error) || "Too many tries. Wait a minute, then try again."); return; }
        retryLater(gen); return;
      }
      tMark("allowed"); modeHeard("admit", r.body.mode);
      token = r.body.presenterToken; store.set("gr.ptoken", JSON.stringify({ code, token }));
      if (firstJoin) firstJoin(true);
      openSignals(gen);
      makePeer(gen);
    }).catch(() => { if (gen !== connGen || ended) return; if (firstJoin) firstJoin(false, "Could not reach Greenroom. Check your internet connection, then press Ask to present again."); else retryLater(gen); });
  }
  function retryLater(gen) {
    if (ended || gen !== connGen) return;
    clearTimeout(retryTimer);
    // On the first connection one failed try is already a problem to show (with Try again); later ones get three.
    // A room asks after the Mac at once, and says "Reconnecting\u2026" until the service has had time to call it lost.
    if (roomPage) { downSince = downSince || Date.now(); askHost(); }
    const problem = roomPage ? Date.now() - downSince > Rules.ROOM_PROBLEM_MS : retryN >= 3 || (scr === "connect" && retryN >= 1);
    setConn(problem ? "problem" : "connecting", navigator.onLine === false ? "You\u2019re offline. Reconnecting\u2026" : problem ? "Can’t reach the Mac" : "Reconnecting…");
    retryTimer = setTimeout(() => { if (!ended) connect(); }, Rules.backoff(retryN++));
  }
  function lost(why) {
    if (ended) return;
    const gen = connGen;
    clearTimeout(connectTimer); clearTimeout(lostTimer);
    controlOpen = false; hostSlideDrop();
    retryLater(gen);
    if (why) console.info("greenroom: reconnecting:", why);
  }
  // ---------- The computer's sound with the screen (day 27, rooms only). Asked for in the same picker; sent on its own line, only to a
  // Mac that says `caps.sound`; one switch turns it off and on. No sound given: the share is as it always was.
  let soundTx = null, soundPut = null, macSound = false, macNoSound = false, soundRefused = false, soundOff = false, soundSent = "";
  const soundAsk = () => roomPage && !macNoSound && !soundRefused;
  const soundOf = (s) => { const t = s && s.getAudioTracks ? s.getAudioTracks()[0] : null; return t && t.readyState !== "ended" ? t : null; };
  const soundDrop = (s) => { const t = soundOf(s); if (t) t.stop(); };   // nobody to take it: the computer is not listened to
  const soundFailed = (err) => { if (/audio/i.test(String((err && err.message) || ""))) soundRefused = true; };   // the next press asks for the picture only
  function soundHeard(said) { macSound = said === true; macNoSound = !macSound; if (macNoSound) { soundDrop(held); soundDrop(stream); } soundSync(); }
  function soundSync() {
    const track = mode === "room" && stream ? soundOf(stream) : null, has = !!track && macSound && !!soundTx;
    if (track) track.enabled = !soundOff && !hidden;   // hidden is silent too
    const want = has && !hidden ? track : null;
    if (soundTx && want !== soundPut) {   // the picture does not wait for this
      const sender = soundTx.sender; soundPut = want;
      sender.replaceTrack(want).then(() => {
        if (!want) return null;
        const p = sender.getParameters(); if (!p.encodings || !p.encodings.length) p.encodings = [{}];
        p.encodings[0].maxBitrate = Rules.SOUND_BITRATE; return sender.setParameters(p);
      }).catch(() => {});
    }
    const b = $("soundBtn"), on = has && !soundOff && !hidden;
    put(b, "hidden", !has); if (b.getAttribute("aria-checked") !== String(on)) b.setAttribute("aria-checked", String(on)); put($("soundText"), "textContent", soundOff ? "Sound off" : "Sound on");
    if (!macSound || !controlOpen || !(told || soundSent)) return;
    const key = on + "|" + has;
    if (key !== soundSent && sendControl({ type: "sound", on, has })) soundSent = key;
  }
  $("soundBtn").addEventListener("click", () => { soundOff = !soundOff; soundSync(); });
  // ---------- "Chat with the team" (hostchat.js): a panel beside this page, and while a screen is shared every picture
  // that leaves this page is taken from hostTrack(), never from the captured track: the data video, the track, the stills (they are
  // made from those two) and the audience window.
  const hostChat = window.GreenroomHostChat.create({ button: $("chatBtn"), send: (m) => sendControl(m), onChange: () => hostApply(), audience: () => audienceScreen(), platform: () => PLATFORM, screens: () => details && { list: details.screens, current: details.currentScreen }, line: $("cardLine"), said: $("chatSaid"), onCard: () => render(), paused: $("pausedLine"), browser: () => BROWSER, soundShared: () => !!soundOf(stream) && !soundOff });
  // While they hide their screen (day 29) every path gets the card here instead, never anything made from the screen.
  const hider = window.GreenroomHide.create(document);
  // The audience screen as the Mac draws it (laptop-picture.js): the page's own screen goes where each picture says.
  const lap = window.GreenroomLaptopPicture.create({ win: window, frame: el.roomFrame, local: el.roomVideo, iceServers: ICE_SERVERS, send: (m) => sendControl(m), hidden: () => hidden, shown: () => sideDraw(), log: (words) => { if (controlOpen) sendControl({ type: "timing", ms: {}, path: words }); } });
  let hidden = store.get("gr.hidden") === "1";   // a reload while hidden comes back hidden
  const hostTrack = (track) => { if (!track) { hider.stop(); return hostChat.cover(track); } return hidden ? hider.card(track) || track : hostChat.cover(track); };
  // The press. Everything that reads the screen is cut in this same turn, before anything is put in its place: the track is
  // switched off (black to anyone still holding it), the chat's cover, the encoder and its queue, and the still on its way.
  function hideSet(on) {
    if (on === hidden) return;
    hidden = on;
    if (on) store.set("gr.hidden", "1"); else store.del("gr.hidden");
    const raw = mode === "room" && stream ? stream.getVideoTracks()[0] : null;
    if (on) el.stage.dataset.hidden = "1"; else delete el.stage.dataset.hidden;
    if (raw) {
      raw.enabled = !on;
      el.roomVideo.srcObject = null;
      if (on) { cropStop(true); hostChat.cover(null); } else hider.stop();
      stillMotion(); stillStop(); dvStop(); trackGo++; clearInterval(statsTimer); clearInterval(tuneTimer); lastTune = "";
      const out = hostTrack(raw), sender = videoTx && videoTx.sender;
      const off = sender && sender.track && sender.track !== out ? sender.replaceTrack(null).catch(() => {}) : null;
      // where no card can be made the switched-off track is what goes, and the audience window keeps the card drawn over it
      el.roomVideo.srcObject = out === raw ? stream : new MediaStream([out]);
      try { const p = el.roomVideo.play(); if (p && p.catch) p.catch(() => {}); } catch (_) {}
      if (!on) cropBegin();
      if (on && trackQuiet) sendControl({ type: "quiet", on: false });
      Promise.resolve(off).then(() => { if (presenting && controlOpen && videoTx && stream) return startVideo(); });
    }
    lap.repaint();
    sendControl({ type: "hidden", hidden: on });
    soundSync(); render(); ctlSync();
  }
  // The share is over: the next one is their own new choice.
  function hideForget() { hidden = false; store.del("gr.hidden"); delete el.stage.dataset.hidden; hider.stop(); lap.repaint(); hideSync(); }
  // Hide my screen is a room's: everyday Greenroom stays as it was. A "hidden" left in this browser sends the card until the page
  // knows which it is (cropAllowed: known to be everyday), and is dropped there.
  const canHide = () => roomPage || macRoom;
  function hideOnlyInRoom() { if (hidden && cropAllowed()) hideSet(false); }
  // Hidden is the page's main state (rules.js bigMoment, and render below): the corner button is there only to hide.
  const dark = () => hidden && mode === "room" && !!stream;
  const blank = () => dark() && hostTrack(stream.getVideoTracks()[0]) === stream.getVideoTracks()[0];
  function hideSync() {
    put($("hideBar"), "hidden", !(scr === "ready" && mode === "room" && !!stream) || hidden || !canHide());
  }
  // The screen the audience looks at, while it is in use (the window on it, or about to be): no chat words while this
  // page lies there, taken off too, for the projector still shows that screen.
  function audienceScreen() {
    if (window.screen.isExtended !== true || !(aud.isOpen() || tabUp() || bigWanted())) return null;
    const facts = aud.facts();
    let sc = facts && facts.screen;
    if (!sc && details) {
      const t = aud.isOpen() || tabUp() ? targetIdx : Rules.pickRoomScreen(plainScreens(), curIdx(), tried);
      sc = t >= 0 ? details.screens[t] : null;
    }
    return { rect: sc ? { left: sc.left, top: sc.top, width: sc.width, height: sc.height } : null };
  }
  // The chat panel opened or left the picture: what goes out changes now, link or no link. Nothing made from the old picture is sent after.
  function hostApply() {
    const raw = mode === "room" && stream ? stream.getVideoTracks()[0] : null; if (!raw || hidden) return;   // hidden: the chat changes nothing that goes out
    const out = hostTrack(raw), shown = el.roomVideo.srcObject && el.roomVideo.srcObject.getVideoTracks()[0];
    if (shown && shown !== out) { el.roomVideo.srcObject = out === raw ? stream : new MediaStream([out]); try { const p = el.roomVideo.play(); if (p && p.catch) p.catch(() => {}); } catch (_) {} }
    stillMotion(); stillStop(); dvStop(); clearInterval(statsTimer);
    const sender = videoTx && videoTx.sender;
    const off = sender && sender.track && sender.track !== out ? sender.replaceTrack(null).catch(() => {}) : null;
    return Promise.resolve(off).then(() => { if (presenting && controlOpen && videoTx && stream) return startVideo(); });
  }
  function teardownPeer() {
    soundTx = null; soundPut = null; macSound = false; soundSent = "";
    clearTimeout(connectTimer); clearTimeout(lostTimer); closeSignals();
    controlOpen = false; hostSlideDrop(); sideShow([]); roomCardsOver(); big.sent = ""; hostChat.files(null);
    lap.lost(); dvStop(); stillStop(); macDataVideo = false; macStill = false; macCheck = false; macFps = 30; chkVerdict = ""; checkReset();
    const old = pc; pc = null; videoTx = null; haveRemote = false; pendingIce = [];
    Object.keys(chan).forEach((k) => { const c = chan[k]; chan[k] = null; if (c) { c.onopen = c.onclose = c.onmessage = c.onerror = null; try { c.close(); } catch (_) {} } });
    if (old) { old.onicecandidate = old.onconnectionstatechange = null; try { old.close(); } catch (_) {} }
  }
  function makePeer(gen) {
    mdb = Rules.modeNewLink(mdb); capsAsk.n = 0;   // a new link to the Mac numbers its caps from the start
    if (!modeWaitTimer && mdb.mode === null && !capsKnown) {
      // An old Mac never says anything: after a while the page goes on as if the room screen were the presenter's laptop.
      modeWaitTimer = setTimeout(() => { modeWaitTimer = 0; if (!ended && mdb.mode === null && pdb.eff === null) { modeGaveUp = true; console.info("greenroom: mode: the Mac never said; going on as room (an old Mac)"); hideOnlyInRoom(); render(); } }, Rules.MODE_WAIT_MS);
    }
    const conn = new RTCPeerConnection({ iceServers: ICE_SERVERS });
    pc = conn;
    chan.control = conn.createDataChannel("control", { ordered: true });
    chan.video = conn.createDataChannel("video", { ordered: true });   // steady H.264 (S15); an older Mac ignores it
    chan.still = conn.createDataChannel("still", { ordered: true });   // sharp stills when the picture stops moving (S16)
    chan.probe = conn.createDataChannel("probe", { ordered: true });   // filler for the connection check (S17)
    chan.files = conn.createDataChannel("files", { ordered: true });   // chat pictures and videos; an older Mac ignores it
    chan.files.binaryType = "arraybuffer";
    chan.files.onopen = () => { if (gen === connGen) hostChat.files(chan.files); };
    chan.files.onclose = () => { if (gen === connGen) hostChat.files(null); };
    chan.files.onmessage = (ev) => { if (gen === connGen) hostChat.fileData(ev.data); };
    chan.video.binaryType = "arraybuffer"; chan.still.binaryType = "arraybuffer"; chan.probe.binaryType = "arraybuffer";
    chan.video.onmessage = (ev) => { if (gen === connGen && typeof ev.data === "string") onVideoControl(ev.data); };
    chan.still.onmessage = (ev) => { if (gen === connGen && typeof ev.data === "string") onStillControl(ev.data); };
    // The first offer already carries a send-only video line, with no picture yet: the room-screen click later puts the shared
    // screen on it (replaceTrack), so nothing has to be negotiated again and nothing reaches the Mac before that click.
    if (canCapture) {
      videoTx = conn.addTransceiver("video", { direction: "sendonly" });
      try {
        const caps = RTCRtpSender.getCapabilities("video");
        if (caps && videoTx.setCodecPreferences) {
          const h264 = caps.codecs.filter((c) => /h264/i.test(c.mimeType)), rest = caps.codecs.filter((c) => !/h264/i.test(c.mimeType));
          if (h264.length) videoTx.setCodecPreferences(h264.concat(rest));
        }
      } catch (_) {}
    }
    // The sound's line is in the first offer too (after the picture's), so nothing is negotiated again. Empty until the Mac takes it.
    if (canCapture && roomPage) soundTx = conn.addTransceiver("audio", { direction: "sendonly" });
    conn.onicecandidate = (e) => { if (e.candidate && gen === connGen) sendSignal("ice", e.candidate.toJSON()); };
    conn.onconnectionstatechange = () => {
      if (gen !== connGen) return;
      const s = conn.connectionState;
      clearTimeout(lostTimer);
      if (s === "connected") { tMark("ice"); tPair(); }
      if (s === "failed" || s === "closed") lost("peer " + s);
      else if (s === "disconnected") lostTimer = setTimeout(() => { if (gen === connGen && conn.connectionState === "disconnected") lost("peer disconnected"); }, 4000);
    };
    const c = chan.control;
    c.onopen = () => { if (gen === connGen) onControlOpen(); };
    c.onclose = () => { if (gen === connGen && controlOpen) lost("control closed"); };
    c.onmessage = (ev) => { if (gen !== connGen) return; if (typeof ev.data === "string") onControl(ev.data); else hostSlideChunk(ev.data); };
    chan.control.binaryType = "arraybuffer";   // the host's slide arrives in chunks on `control` (an older page ignores them)
    connectTimer = setTimeout(() => { if (gen === connGen && !controlOpen) lost("no answer from the Mac"); }, CONNECT_TIMEOUT);
    conn.createOffer().then((offer) => conn.setLocalDescription(offer)).then(() => {
      if (gen !== connGen) return;
      sendSignal("offer", { type: "offer", sdp: conn.localDescription.sdp });
    }).catch(() => lost("could not make an offer"));
  }
  // S29: the mode from the service (the knock or join answer) or from the Mac's `caps`. Logged, and the page redraws when it moved.
  function modeHeard(kind, said, extra) {
    const was = mdb.mode;
    const ev = Rules.modeEvent(mdb, Object.assign({ kind, mode: said }, extra));
    if (ev.stale) { console.info("greenroom: mode ignored a stale caps", extra && extra.seq, "<", mdb.seq); return false; }
    mdb = ev;
    if (ev.changed) console.info("greenroom: mode", was, "->", ev.mode, "(" + kind + (extra && typeof extra.seq === "number" ? " #" + extra.seq : "") + ")");
    if (ev.changed || (was === null && ev.mode !== null)) { render(); }
    return true;
  }
  // Ask the Mac for its caps now (it always answers), and again every 2.5 s, up to three asks, while the page still knows nothing.
  function askCaps() {
    clearTimeout(capsAsk.timer);
    if (!controlOpen) return;
    capsAsk.n++; capsAsk.at = Date.now();
    sendControl({ type: "capsPlease" });
    console.info("greenroom: mode: asked the Mac for caps (" + capsAsk.n + ")", "known:", mdb.mode);
    capsAsk.timer = setTimeout(() => { if (controlOpen && Rules.capsAskAgain({ known: capsKnown, asks: capsAsk.n, lastAt: capsAsk.at, now: Date.now() })) askCaps(); }, 2600);
  }
  function onControlOpen() {
    clearTimeout(connectTimer);
    capsAsk.n = 0; askCaps();   // every (re)connect: the Mac may have said its caps before this page was listening
    controlOpen = true; retryN = 0; downSince = 0; tMark("channels");
    setConn("live", "Connected to Greenroom");
    sendControl(Rules.hostSlideFeatures());   // the Mac sends the host's slide only to a page that says it can show it
    hostChat.opened();
    roomSent = "ok"; syncRoom();              // after a reconnect the Mac hears again whether the audience screen has the slides
    if (mode === "room") applyStream();       // after a reconnect, the same shared screen keeps going
    if (roomPage && scr === "room" && stream && mode === "room") toReady("", false);
  }
  // Every hello and stop is followed by `{"type":"share","kind":...}` so the Mac knows who must draw the question and join cards
  // (stage-webrtc.md: the share message; here `roomScreen`, then `none` after a stop). It rides on the hello, so it is also sent
  // again after every reconnect.
  function sendControl(obj) {
    const c = chan.control; if (!(c && c.readyState === "open")) return false;
    c.send(JSON.stringify(obj));
    const kind = Rules.shareKindFor(obj, mode);
    if (kind) c.send(JSON.stringify({ type: "share", kind }));
    if (obj.type === "hello" && hidden) c.send(JSON.stringify({ type: "hidden", hidden: true }));   // again after every reconnect
    if (obj.type === "hello" && !Rules.cropFull(cs.st.cur)) c.send(JSON.stringify(Rules.cropMessage(cs.st.cur)));   // the Mac forgets the crop on every hello
    return true;
  }
  function onControl(text) {
    let m; try { m = JSON.parse(text); } catch (_) { return; }
    if (hostChat.heard(m)) return;
    if (m.type === "picture" || m.type === "floats") { lap.heard(m); return; }
    if (m.type === "caps") {
      if (!modeHeard("caps", m.mode, { projector: m.projector, seq: typeof m.seq === "number" ? m.seq : undefined })) return;   // an older caps arriving late
      capsKnown = true; capsDebounce({ projector: m.projector, reason: m.reason });
      macRoom = !!(m.big || m.room); if (macRoom) cropStop(false); hideOnlyInRoom();
      hostChat.caps(m);
      if (scr === "connect") showConnect("live");
      macDataVideo = !!m.videoData; macStill = !!m.still; macCheck = !!m.check;
      const wasStandby = standby, wasKnown = roleKnown; roleKnown = typeof m.standby === "boolean"; standby = m.standby === true;
      if (wasKnown && roleKnown && standby !== wasStandby) roleNote = Rules.roleChangeLine(wasStandby ? "standby" : "onair", standby ? "standby" : "onair");
      if (standby !== wasStandby) standbyChanged(); if (roleKnown !== wasKnown || standby !== wasStandby) render();
      const before = targetFps(); macFps = (m.fps | 0) >= 60 ? 60 : 30; if (targetFps() !== before) fpsChanged(before);   // live: the audience screen opened or closed
      if (macDataVideo && mode && presenting && stream && !dv) startVideo();
      checkMaybe();
      bigHeard(m.big);
      roomHeard(m.room);
      soundHeard(m.sound);
      if (scr === "room") roomGo();
    }
    else if (m.type === "side") { const lines = Rules.sideMessage(m); if (lines) sideShow(lines); }
    else if (m.type === "pong") { const f = chk.pings.get(m.id | 0); if (f) { chk.pings.delete(m.id | 0); f(); } }
    else if (m.type === "probeResult") { const w = chk.probeWait; if (w && w.id === (m.id | 0)) { chk.probeWait = null; w.res(m); } }
    else if (m.type === "cards") roomCards(m);
    // A room's question and join cards come as `cards` alone: an everyday one is never drawn there, so nothing shows until they do.
    else if (m.type === "overlay") { if (!(roomPage || inRoomCards) || (m.kind !== "question" && m.kind !== "join")) setOverlay(m.kind, m.card); }
    else if (m.type === "hostslide" || m.type === "hostslideData") hostSlideControl(m);
    else if (m.type === "error") {
      showError(String(m.message || "The Mac reported a problem."));
    }
  }

  // `why` "left": their own Leave, so the Mac says at once that they went. A reload or a closed tab says nothing of why.
  function byeNow(why) {
    try { fetch(STAGE + "/" + code + "/signal?t=" + encodeURIComponent(token), { method: "POST", keepalive: true, headers: { "Content-Type": "text/plain;charset=UTF-8" }, body: JSON.stringify({ to: "host", type: "bye", data: why ? { why } : {} }) }).catch(() => {}); } catch (_) {}
  }

  // The session is over for good (the Mac or another presenter ended it, or the code died): back to the code screen.
  function endSession(message, quiet, stay, why) {
    if (stream) hideForget();
    lap.off(); store.del("gr.big");
    ended = true; connGen++; awayStop(); clearTimeout(retryTimer); capsKnown = false; macRoom = false; mdb = Rules.modeStart(); modeGaveUp = false; clearTimeout(modeWaitTimer); modeWaitTimer = 0; clearTimeout(capsAsk.timer); standby = false; roleKnown = false; roleNote = ""; pdb = Rules.debounceCaps(null, null, 0); clearTimeout(pdbTimer); blocked = false; blockedCode = ""; vanishedUntil = 0;
    bigHeard(undefined); big.sent = ""; roomHeard(undefined);
    if (!quiet && token && code) { byeNow(why); }
    teardownPeer(); token = ""; store.del("gr.ptoken");
    hostChat.close(); resetPresenting();
    showError(""); if (!stay) backToCode(message);
  }

  // The top layer: cards the Mac pushes over the slides (or the framed page); a null card clears that kind. Text only,
  // never HTML. Kinds are independent: a question and the join card can both be up. The look is present.css.
  // The motion and layout are overlay.js (numbers in rules.js); the same code runs in motion.html.
  el.slideNodes = [el.roomFrame, el.hsStage];   // the pictures that make room for the question card at the top
  const Overlay = window.GreenroomOverlay.create(el);
  const setOverlay = Overlay.set;
  // A Rooms room says its own cards (`cards`); its Mac's everyday question and join words are then left alone.
  let inRoomCards = false;
  function roomCards(m) {
    if (!inRoomCards) { inRoomCards = true; Overlay.clear(); }
    const cards = Rules.roomCards(m);
    el.stage.style.setProperty("--ground", cards.ground);
    Overlay.room(cards);
  }
  function roomCardsOver() { if (inRoomCards) { inRoomCards = false; Overlay.clear(); Overlay.everyday(); } }
  // ---------- The host's slide (stage-webrtc.md "The host's slide"): the Mac has one of its own slides on air. It shows full bleed above
  // the room picture (below the cards), or, on the Ready screen, small inside the page with one line. Pictures
  // arrive on `control`, once each (kept by id: a few); the newest wish wins and a half-sent older picture never shows.
  function hostSlideDrop() { hs.wanted = null; hs.recv = null; hs.parts = []; hostSlideRender(); }
  function hostSlideControl(m) {
    const h = Rules.hostSlideMessage(m);
    if (!h) return;
    if (h.kind === "clear") { hostSlideDrop(); return; }
    if (h.kind === "show") {
      hs.wanted = h.id;
      if (!Rules.hostSlideKeepsReceiving(hs.recv, h.id)) { hs.recv = null; hs.parts = []; }   // the Mac cut the older picture short
      if (hs.urls.has(h.id)) hs.keys = Rules.hostSlideCache(hs.keys, h.id).keys;
      else if (Rules.hostSlideNeeds(h.id, hs.keys, hs.recv && hs.recv.id)) sendControl(Rules.hostSlideAsk(h.id));
      hostSlideRender(); return;
    }
    hs.recv = Rules.hostSlideBegin(h); hs.parts = [];   // a picture half sent before is dropped here
  }
  function hostSlideChunk(buf) {
    const r = Rules.hostSlideChunk(hs.recv, buf.byteLength || 0);
    if (!hs.recv) return;
    if (r.bad) { hs.recv = null; hs.parts = []; return; }
    hs.parts.push(buf);
    const got = hs.recv; hs.recv = r.recv;
    if (!r.done) return;
    const url = URL.createObjectURL(new Blob(hs.parts, { type: got.mime }));
    hs.parts = []; hs.recv = null;
    const c = Rules.hostSlideCache(hs.keys, got.id); hs.keys = c.keys;
    c.evict.forEach((k) => { const u = hs.urls.get(k); if (u && !el.hsStage.querySelector('img[src="' + u + '"]') && !el.hsInlineBox.querySelector('img[src="' + u + '"]')) URL.revokeObjectURL(u); hs.urls.delete(k); });
    hs.urls.set(got.id, url);
    if (Rules.hostSlideShows(hs.wanted, got.id)) hostSlideRender();
  }
  // One picture on one box: a new one fades in over the one before (a plain swap with reduced motion); none fades the box out.
  function hostSlidePaint(box, id, url) {
    const ms = Rules.hostSlideFade(!!(reduceMotion && reduceMotion.matches));
    clearTimeout(box._t);
    if (!url) {
      if (box.hidden) return;
      box._id = null;
      box.querySelectorAll("img").forEach((i) => { i.style.opacity = "0"; });
      box._t = setTimeout(() => { box.textContent = ""; box.hidden = true; }, ms);
      return;
    }
    if (box._id === id && !box.hidden) return;
    box._id = id; box.hidden = false;
    const img = document.createElement("img");
    img.alt = ""; img.draggable = false; img.src = url;
    img.style.transition = ms ? "opacity " + ms + "ms ease" : "none";
    const old = Array.from(box.querySelectorAll("img"));
    box.appendChild(img); void img.offsetWidth; img.style.opacity = "1";
    box._t = setTimeout(() => old.forEach((i) => i.remove()), ms);
  }
  function hostSlideRender() {
    const place = Rules.hostSlidePlace(stageUp() ? "room" : scr), id = hs.wanted, url = id && hs.urls.get(id) || null;
    hostSlidePaint(el.hsStage, id, place === "stage" ? url : null);
    hostSlidePaint(el.hsInlineBox, id, place === "inline" ? url : null);
    put(el.hsInline, "hidden", !(place === "inline" && url));
    put(el.hsCaption, "textContent", Rules.HOST_SLIDE.caption);
  }
  function clearOverlays() { Overlay.clear(); }

  // ---------- the picture inside the shared screen (rules.js contentRect, cropStep, cropTransform)
  // A slideshow playing full screen on a 16:10 laptop has black bars inside the capture. About once a second the live video is drawn
  // onto a 160 x 100 canvas, the picture's rectangle is found, and the big screen shows only that, filling the screen (the video is
  // moved and scaled inside #roomFrame; the question card moves the frame, so the two compose). The Mac is told on `control` so the
  // recording and the Projector match. It changes only after the same new rectangle is seen twice (hysteresis), never on a black frame.
  const cs = { st: Rules.cropStart(), timer: 0, canvas: null, ctx: null };
  // Edge removal is the everyday Greenroom's only: this is the one place that asks (rules.js cropAllowed). `heard` is the Mac's `caps`
  // (or an old Mac that never says them; `fake` is the localhost demo, with no Mac).
  let macRoom = false;                                     // the Mac's caps carry a room's words: a Greenroom Rooms Mac
  const cropAllowed = () => Rules.cropAllowed({ roomPage, macRoom, heard: capsKnown || modeGaveUp || !!fake });
  function cropBox() {
    const f = el.roomFrame, w = f.clientWidth, h = f.clientHeight;
    return w > 50 && h > 50 ? { w, h } : { w: window.screen.width, h: window.screen.height };   // the stage is 1 px until it is full screen
  }
  function cropApply(instant) {
    const v = el.roomVideo, b = cropBox(), t = Rules.cropTransform(cs.st.cur, v.videoWidth, v.videoHeight, b.w, b.h);
    v.style.transition = instant || (reduceMotion && reduceMotion.matches) ? "none" : "transform " + Rules.CROP.ease + "ms cubic-bezier(.2,.7,.2,1)";
    v.style.transform = t.s === 1 && !t.tx && !t.ty ? "" : "translate(" + (t.tx / b.w * 100) + "%," + (t.ty / b.h * 100) + "%) scale(" + t.s + ")";
    document.body.dataset.crop = Rules.cropFull(cs.st.cur) ? "full" : JSON.stringify(Rules.cropMessage(cs.st.cur));
  }
  function cropSample() {
    if (!cropAllowed()) return;
    const v = el.roomVideo; if (!(v.readyState >= 2 && v.videoWidth > 0)) return;
    const W = Rules.CROP.sampleW, H = Rules.CROP.sampleH;
    try {
      if (!cs.canvas) { cs.canvas = document.createElement("canvas"); cs.canvas.width = W; cs.canvas.height = H; cs.ctx = cs.canvas.getContext("2d", { willReadFrequently: true }); }
      cs.ctx.drawImage(v, 0, 0, W, H);
      const d = cs.ctx.getImageData(0, 0, W, H).data;
      cs.st = Rules.cropStep(cs.st, Rules.contentRect(d, W, H), Rules.cropBlack(d, W, H));
    } catch (_) { return; }
    if (cs.st.changed) { cropApply(false); sendControl(Rules.cropMessage(cs.st.cur)); }
  }
  function cropBegin() { clearInterval(cs.timer); cs.st = Rules.cropStart(); cropApply(true); cs.timer = roomPage || macRoom ? 0 : setInterval(cropSample, Rules.CROP.every); }
  // `tell`: the Mac gets the full frame again (Stop).
  function cropStop(tell) {
    clearInterval(cs.timer); cs.timer = 0;
    const had = !Rules.cropFull(cs.st.cur); cs.st = Rules.cropStart(); cropApply(true);
    if (tell && had) sendControl(Rules.cropMessage(Rules.CROP_FULL));
  }
  window.addEventListener("resize", () => { if (!Rules.cropFull(cs.st.cur)) cropApply(true); });
  document.addEventListener("fullscreenchange", () => { if (!Rules.cropFull(cs.st.cur)) cropApply(true); });

  // ---------- leaving a presentation
  // Everything on the big screen goes quiet: no capture, no full screen, no cards.
  // `again`: only the share stopped, so an audience window that has been up stays, full with the logo, for the next Share.
  function clearStage(again) {
    presenting = false; clearInterval(tuneTimer); clearInterval(statsTimer);
    stopCapture();
    leaveFullscreen();
    if (!again || !(big.wasLive || aud.filled())) aud.close(); else if (aud.filled() || aud.showing()) aud.hide();
    clearOverlays();
    soLive = false; screenWasOn = false; trackQuiet = false; backUntil = 0; screenWatchStop();
    surface = ""; wasLive = false; wasLost = false; tried = []; targetIdx = -1; asked = null; roomSent = "ok";
  }
  // The end of the session: forget everything.
  function resetPresenting() {
    shareGen++; mode = null; told = false; stopped = false; shownStep = "";
    clearStage();
  }

  // ---------- Stop and the set-up again
  // Stop is a real stop, and the WebRTC link is kept: the Mac is told {"type":"stop"} on `control` first (it draws its own
  // "stopped" card, S13.5), then the capture ends, full screen is left, and the page is back at the set-up (the share step).
  // `failed`: a message instead of a stop (the share was refused): nothing was being shown, so there is no "stopped" line.
  function stopPresenting(message, failed) {
    if (stream) hideForget();
    store.del("gr.big");
    if (mode === null && !told && !message && !failed) return;
    cropStop(told);
    if (told) sendControl({ type: "stop" });
    const had = told || mode !== null;
    shareGen++; mode = null; told = false; big.standby = false;
    if (big.ahead) aud.close();
    clearStage(!away);
    if (away) return;                           // the waiting screen stays: there is nothing to set up again
    toReady(message || "", had && !failed);
  }
  function toReady(message, wasStopped) {
    clearTimeout(advanceTimer); connLiveAt = 0;
    stopped = !!wasStopped;
    screen("ready"); showError(message || "");
    checkMaybe();
  }
  el.connectAgain.addEventListener("click", () => { retryN = 0; clearTimeout(retryTimer); setConn("connecting", "Connecting"); connect(); });
  el.connectLeave.addEventListener("click", () => { formChosen = true; endSession("", false, false, "left"); });
  // A file dropped off the page must not navigate away from it (and end the session).
  window.addEventListener("dragover", (e) => e.preventDefault());
  window.addEventListener("drop", (e) => e.preventDefault());

  // The shared screen goes onto the send-only video line, once the Mac is there. Runs again after a reconnect (the same shared
  // screen keeps going).
  function applyStream() {
    if (mode !== "room" || !presenting || !stream) return;
    if (!controlOpen || !videoTx) { setPill("connecting", "Connecting…"); return; }
    sendControl({ type: "hello", mode: "stream" }); told = true; tMark("hello");
    big.sent = ""; bigSync();
    const track = stream.getVideoTracks()[0];
    if (!track || track.readyState !== "live") { stopPresenting("Sharing stopped. Present again to share it.", true); return; }
    try { track.contentHint = Rules.CONTENT_HINT; } catch (_) {}   // the room-screen capture ends here
    if (dv && dv.track === hostTrack(track) && dv.channel === chan.video && !dv.stopped) return;   // already sending it
    startVideo();
  }
  // Which path carries the picture: steady H.264 over the "video" data channel when this browser can encode it and the Mac can
  // decode it, else the media track as before. Only one at a time.
  function startVideo() {
    const raw = stream && stream.getVideoTracks()[0]; if (!raw) return;
    const track = hostTrack(raw);
    dvStop();
    const env = { videoEncoder: typeof VideoEncoder !== "undefined", videoFrame: typeof VideoFrame !== "undefined", trackProcessor: typeof MediaStreamTrackProcessor !== "undefined", videoElement: typeof HTMLVideoElement !== "undefined" };
    const src = Rules.frameSource(env), ch = chan.video;
    if (src && macDataVideo && dataVideoOK && ch && ch.readyState === "open") dvStart(track, src, ch); else return useTrack(track);
  }
  let trackGo = 0;
  function useTrack(track) {
    dvStop(); stillStop(); clearInterval(statsTimer);
    sendControl({ type: "video", path: "track" });
    const mine = ++trackGo;   // a later path (or another picture) must not get this one's still watcher
    return videoTx.sender.replaceTrack(track).then(() => { if (mine !== trackGo) return; tMark("firstEncoded"); tFlush("track"); tune(true); clearInterval(tuneTimer); tuneTimer = setInterval(() => tune(false), 2000); startStats(); stillWatchTrack(track); setPill("live", "Streaming"); })
      .catch(() => { setPill("problem", "Could not send the picture"); if (soLive || Rules.setupStep(setupInputs()) === "plive") showError(Rules.SEND_FAIL); });
  }
  // The Mac asks for a key frame, or says it cannot decode this stream (then the track path takes over for this page load).
  function onVideoControl(text) {
    let m; try { m = JSON.parse(text); } catch (_) { return; }
    if (m.type === "keyframe" && dv) dv.forceKey = true;
    else if (m.type === "unusable") { dataVideoOK = false; console.info("greenroom: the Mac cannot decode the data video; using the track"); if (dv) dvFail("the Mac cannot decode it"); }
  }

  // ---------- S18: 60 fps only while the Mac's Projector wants it
  // The flow changes only after the same caps held 2 s (rules.js debounceCaps); a timer looks again when the wait is over.
  function capsDebounce(caps) {
    const was = pdb.eff, wasReason = pdb.reason;
    pdb = Rules.debounceCaps(pdb, caps, Date.now());
    clearTimeout(pdbTimer);
    if (pdb.raw !== pdb.eff || pdb.rawReason !== pdb.reason) pdbTimer = setTimeout(() => capsDebounce(caps), Rules.CAPS_DEBOUNCE_MS - (Date.now() - pdb.since) + 20);
    if (pdb.changed) {
      if (Rules.backDue({ soLive, eff: pdb.eff, was, room: roomPage, wasOn: screenWasOn })) { backUntil = Date.now() + Rules.BACK_MS; setTimeout(() => render(), Rules.BACK_MS + 50); }
      if (soLive && pdb.eff === true) screenWasOn = true;
      console.info("greenroom: projector", was, wasReason, "->", pdb.eff, pdb.reason);
      render();
    }
  }
  function targetFps() { return Rules.targetFps(macFps, chkVerdict, standby); }
  // On air <-> standing by, live and without reconnecting: the data video is set up again at the new size (a key frame at once, so
  // the switch to on air shows a picture), the track fallback is tuned again, and no still goes while standing by.
  function standbyChanged() {
    console.info("greenroom: role", standby ? "standing by" : "on air");
    if (dv) { dv.srcSize = ""; dv.forceKey = true; }
    if (standby) { stillMotion(); sf = null; }
    tune(true);
  }
  // What the data video sends right now: the ladder step, or the small slow standby picture.
  function dvLevel(d, srcW, srcH) {
    if (standby) { const s = Rules.standbyLevel(srcW, srcH); return { fps: s.fps, size: s.size, bitrate: s.bitrate }; }
    const l = Rules.videoStep(d.step), size = Rules.fitSize(srcW, srcH, l.scale);
    return { fps: l.fps, size, bitrate: size ? Rules.videoBitrate(size.w, size.h, d.step) : 0 };
  }
  // The target changed (the Mac's `caps`, or the connection verdict): the steady encoder moves along the ladder at once, the
  // capture follows (a lower rate is not captured for nothing), and the track fallback is tuned again.
  function fpsChanged(before) {
    const now = targetFps();
    console.info("greenroom: frame rate target", before, "->", now);
    if (dv) { dv.step = Rules.stepAfterTarget(dv.step, before, now); dv.forceKey = true; dvApplyStep(dv); }
    const track = stream && stream.getVideoTracks()[0];
    // the size asks stay (applyConstraints replaces the whole set: a frame rate alone would drop them and the browser may hand over a smaller picture)
    if (track && track.applyConstraints) track.applyConstraints(Rules.captureVideo({ frameRate: { ideal: now, max: now } })).catch(() => {});
    tune(true);
  }

  // ---------- steady video over the data link (S15): WebCodecs H.264 at a fixed bitrate, ordered and reliable
  let dv = null, encFrom = 0;   // encFrom: the first encoder settings worth trying (earlier ones gave no picture on this page load)
  function dvStart(track, source, channel) {
    trackGo++; stillStop();
    const d = dv = { track, channel, source, stopped: false, step: Rules.startStep(targetFps()), st: { backedSince: 0, calmSince: 0 }, seq: 0, enc: null, cfg: null, size: null, srcSize: "", configuring: false,
      forceKey: true, lastKeyAt: 0, lastFeedAt: 0, lastConfig: null, last: null, lastAt: 0, sawFrame: false, reader: null, video: null, vfc: 0, canvas: null, ctx: null, timer: 0, houseTimer: 0, frames: 0, bytes: 0, backedNow: false, codec: "", announced: false, tries: 0, cfgAt: 0, silentTimer: 0 };
    d.timer = setTimeout(() => { if (dv === d && !d.cfg) dvFail("no picture from the capture"); }, 6000);
    d.houseTimer = setInterval(() => {
      if (dv !== d) return;
      // A still screen sends no frames: a key frame (asked for, or due) is made from the kept picture instead of waiting.
      if (d.last && d.enc && d.enc.state === "configured" && !d.configuring && performance.now() - d.lastAt >= 250 && Rules.keyDue(d.forceKey, d.lastKeyAt, performance.now())) encodeKept(d);
      const r = Rules.stepDecision(d.st, channel.bufferedAmount, performance.now(), d.step, Rules.startStep(targetFps()));
      d.st = r.state; d.backedNow = channel.bufferedAmount > Rules.VIDEO.BUFFER_LIMIT;
      if (r.move === "down" || r.move === "up") { d.step += r.move === "down" ? 1 : -1; d.forceKey = true; console.info("greenroom: video step", d.step); dvApplyStep(d); }
    }, 250);
    setPill("live", "Streaming");
    const feedFrame = (f) => dvFrame(d, f);
    if (source === "processor") {
      try {
        d.reader = new MediaStreamTrackProcessor({ track }).readable.getReader();
        (async () => { for (;;) { const r = await d.reader.read().catch(() => ({ done: true })); if (r.done || !r.value) break; if (d.stopped) { r.value.close(); break; } feedFrame(r.value); } })();
      } catch (_) { dvFail("no frames from the capture"); }
    } else {
      // Safari: frames are read in a worker, straight off the capture (MediaStreamTrackProcessor exists there, not on the page), so
      // nothing depends on this window being drawn. Covered or in the background, a page's <video> stops updating and the room
      // screen froze on the last picture (2026-12-20). No worker support: the <video> path below.
      dvWorkerFrames(d, track, feedFrame, () => dvVideoFrames(d, track, feedFrame));
    }
  }
  function dvWorkerFrames(d, track, feed, fallback) {
    let settled = false, w = null, t = null;
    const give = () => { if (settled) return; settled = true; dvEndWorker(d); if (!d.stopped && dv === d) fallback(); };
    try {
      const src = "let r=null,tr=null;onmessage=async(e)=>{const m=e.data||{};" +
        "if(m.stop){try{r&&r.cancel()}catch(_){}try{tr&&tr.stop()}catch(_){}return;}" +
        "tr=m.track;if(typeof MediaStreamTrackProcessor==='undefined'||!tr){postMessage({no:1});return;}" +
        "try{r=new MediaStreamTrackProcessor({track:tr}).readable.getReader();}catch(_){postMessage({no:1});return;}" +
        "postMessage({ok:1});for(;;){const x=await r.read().catch(()=>({done:true}));if(x.done||!x.value)break;postMessage({frame:x.value},[x.value]);}};";
      w = d.frameWorker = new Worker(URL.createObjectURL(new Blob([src], { type: "text/javascript" })));
      w.onmessage = (e) => {
        const m = e.data || {};
        if (m.frame) { if (d.stopped || dv !== d) { try { m.frame.close(); } catch (_) {} return; } settled = true; feed(m.frame); return; }
        if (m.ok) { console.info("greenroom: frames from a worker"); return; }
        if (m.no) give();
      };
      w.onerror = () => give();
      t = track.clone();
      w.postMessage({ track: t }, [t]);
    } catch (_) { try { if (t) t.stop(); } catch (_) {} give(); return; }
    // No frame within 1.5 s (a still screen still sends its first frame at once): the <video> path.
    setTimeout(() => { if (!settled) give(); }, 1500);
  }
  function dvEndWorker(d) {
    const w = d.frameWorker; if (!w) return; d.frameWorker = null;
    try { w.postMessage({ stop: 1 }); } catch (_) {}
    setTimeout(() => { try { w.terminate(); } catch (_) {} }, 100);
  }
  function dvVideoFrames(d, track, feedFrame) {
    {
      const v = d.video = document.createElement("video");
      v.muted = true; v.playsInline = true; v.srcObject = new MediaStream([track]);
      // Full-size and off screen, not 2 px: Safari may size the capture to the element that shows it (2026-12-16: 640x412 from a 1496x966 screen).
      v.style.cssText = "position:fixed;left:-99999px;top:0;width:1920px;height:1080px;opacity:0;pointer-events:none";
      document.body.appendChild(v);
      const hasVfc = "requestVideoFrameCallback" in v;
      d.lastPull = 0;
      const pull = () => {
        if (d.stopped || !(v.videoWidth > 0 && v.readyState >= 2)) return;
        d.lastPull = performance.now();
        try { feedFrame(new VideoFrame(v, { timestamp: Math.round(performance.now() * 1000) })); } catch (_) {}
      };
      const tick = () => { if (d.stopped) return; schedule(); pull(); };
      const schedule = () => { if (hasVfc) d.vfc = v.requestVideoFrameCallback(tick); else d.vfc = requestAnimationFrame(tick); };
      v.play().then(schedule).catch(() => dvFail("the capture would not play"));
      // Safari (and any browser) stops frame callbacks once this window is hidden, covered or loses focus, though the capture goes on:
      // the presenter clicks over to their slides and the room screen froze. A worker's timer is not paused, so it pulls the frames
      // whenever the callbacks have gone quiet.
      try {
        const src = "let t=0;onmessage=(e)=>{clearInterval(t);if(e.data>0)t=setInterval(()=>postMessage(0),e.data);};";
        const w = d.ticker = new Worker(URL.createObjectURL(new Blob([src], { type: "text/javascript" })));
        w.onmessage = () => {
          if (d.stopped) { try { w.terminate(); } catch (_) {} return; }
          const gap = 1000 / Math.max(5, targetFps());
          if (v.paused && !d.stopped) v.play().catch(() => {});   // Safari pauses a hidden video element
          if (performance.now() - d.lastPull > gap * 1.5) pull();
        };
        w.postMessage(Math.max(15, Math.round(1000 / Math.max(5, targetFps()))));
      } catch (_) {}
    }
  }
  function dvFrame(d, frame) {
    try {
      if (d.stopped || dv !== d) return;
      if (d.blank) return;   // the shared display is gone: a frozen capture must not keep sending its old picture
      if (!d.sawFrame) { d.sawFrame = true; tMark("firstFrame"); }
      stillObserve(frame, frame.displayWidth, frame.displayHeight);
      keepFrame(d, frame);
      dvEncode(d, frame, false);
    } catch (e) { dvFail("encode failed: " + (e && e.message)); } finally { frame.close(); }
  }
  // The newest captured frame is kept (a clone), so a key frame can be made at once when the screen is still: a capture of a
  // still window sends no frames for seconds, and the Mac's key frame request (or the 2 s key) would wait for the next one.
  function keepFrame(d, frame) {
    if (d.blank) return;
    try { const c = frame.clone(); if (d.last) d.last.close(); d.last = c; d.lastAt = performance.now(); } catch (_) {}
  }
  // Encodes the kept frame as a key frame now (a fresh timestamp; the picture is the same).
  function encodeKept(d) {
    if (!d.last || d.stopped || dv !== d || d.blank) return;
    let f = null;
    try { f = new VideoFrame(d.last, { timestamp: Math.round(performance.now() * 1000) }); dvEncode(d, f, true); }
    catch (e) { dvFail("encode failed: " + (e && e.message)); } finally { if (f) f.close(); }
  }
  // Does not close `frame` (the caller does). `force`: a key frame for the kept picture, whatever the frame rate.
  function dvEncode(d, frame, force) {
    const now = performance.now(), l = { fps: standby ? Rules.STANDBY.fps : Rules.videoStep(d.step).fps };
    const key = force || Rules.keyDue(d.forceKey, d.lastKeyAt, now);
    if (!d.configuring && (!d.enc || d.srcSize !== frame.displayWidth + "x" + frame.displayHeight)) { dvConfigure(d, frame.displayWidth, frame.displayHeight); return; }
    if (!d.enc || d.configuring || d.enc.state !== "configured") return;
    if (!Rules.frameDue(d.lastFeedAt, now, l.fps) && !key) return;
    if (Rules.feedAction({ key, buffered: d.channel.bufferedAmount }) === "skip") return;
    if (d.enc.encodeQueueSize > 4 && !key) return;
    let input = frame;
    if (d.size.w !== frame.displayWidth || d.size.h !== frame.displayHeight) {   // a smaller step: drawn smaller first
      if (!d.canvas || d.canvas.width !== d.size.w || d.canvas.height !== d.size.h) { d.canvas = document.createElement("canvas"); d.canvas.width = d.size.w; d.canvas.height = d.size.h; d.ctx = d.canvas.getContext("2d", { alpha: false }); }
      d.ctx.drawImage(frame, 0, 0, d.size.w, d.size.h);
      input = new VideoFrame(d.canvas, { timestamp: frame.timestamp });
    }
    d.lastFeedAt = now; if (key) { d.forceKey = false; d.lastKeyAt = now; }
    try { d.enc.encode(input, { keyFrame: key }); } finally { if (input !== frame) input.close(); }
  }
  // What the browser really captured (the track's settings and the frames seen) against what the encoder was set to.
  function captureNow(d) {
    const track = d && d.track || (stream && stream.getVideoTracks()[0]), st = track && track.getSettings ? track.getSettings() : {};
    const fw = d && d.srcSize ? parseInt(d.srcSize, 10) : 0, fh = d && d.srcSize ? parseInt(d.srcSize.split("x")[1], 10) : 0;
    return { w: st.width || 0, h: st.height || 0, fps: st.frameRate || 0, surface: st.displaySurface || "", frameW: fw || st.width || 0, frameH: fh || st.height || 0 };
  }
  // A capture that is small is shown small: the Mac's card says so (from `stats`); a whole screen that arrives well under the
  // screen's size is asked for at full size again.
  function smallCheck(d) { regrabCheck(captureNow(d)); }
  // A whole screen that arrives well under the screen's size: ask for full size again (a couple of times, then quietly stop).
  // The encoder follows by itself: a frame of a new size is a new configuration (dvEncode), so no frame is lost to the old one.
  let regrabTries = 0, regrabAt = 0;
  function regrabCheck(cap) {
    const track = stream && stream.getVideoTracks()[0];
    if (!track || !track.applyConstraints) return;
    const act = Rules.regrab({ surface: cap.surface, capW: cap.frameW, capH: cap.frameH, screenW: window.screen.width, screenH: window.screen.height, dpr: window.devicePixelRatio || 1, tries: regrabTries });
    if (act.action === "ok") { regrabTries = 0; return; }
    if (act.action !== "ask" || performance.now() - regrabAt < Rules.REGRAB_WAIT_MS) return;
    regrabTries++; regrabAt = performance.now();
    console.info("greenroom: the screen capture is small (" + cap.frameW + "x" + cap.frameH + "); asking for " + act.size.w + "x" + act.size.h, "try", regrabTries);
    track.applyConstraints(Rules.regrabConstraints(act.size, targetFps())).catch(() => {});
  }
  async function dvConfigure(d, srcW, srcH) {
    d.configuring = true; d.srcSize = srcW + "x" + srcH;
    try {
      const l = dvLevel(d, srcW, srcH), size = l.size;
      if (!size) throw new Error("no size");
      const bitrate = l.bitrate;
      let cfg = null;
      const list = Rules.encoderConfigs(size.w, size.h, bitrate, l.fps);   // sharp text first (variable bitrate, quality latency), then plainer
      for (let i = encFrom; i < list.length; i++) {
        try { const r = await VideoEncoder.isConfigSupported(list[i]); if (r && r.supported) { cfg = list[i]; d.cfgAt = i; break; } } catch (_) {}
      }
      if (d.stopped || dv !== d) return;
      if (!cfg) throw new Error("no H.264 encoder");
      if (d.enc) { try { d.enc.close(); } catch (_) {} }
      d.enc = new VideoEncoder({
        output: (chunk, meta) => dvOutput(d, chunk, meta),
        error: (e) => dvFail("encoder error " + (e && e.message)),
      });
      d.enc.configure(cfg); d.cfg = cfg; d.size = size; d.codec = cfg.codec + " " + cfg.hardwareAcceleration; d.forceKey = true; d.lastConfig = null;
      tMark("config");
      console.info("greenroom: data video", size.w + "x" + size.h, "from capture", srcW + "x" + srcH, Math.round(bitrate / 1000) + " kbps", cfg.codec, cfg.hardwareAcceleration, cfg.latencyMode, cfg.bitrateMode, JSON.stringify(captureNow(d)));
      smallCheck(d);
      // The frame that made us configure is not thrown away: a still screen may not send another for seconds.
      d.configuring = false;
      watchSilent(d);
      if (d.last) encodeKept(d);
    } catch (e) { dvFail((e && e.message) || "could not set up the encoder"); }
    finally { d.configuring = false; }
  }
  // Set up, fed, and nothing comes out (no error either): the next settings, then the media track. The room must get a picture.
  function watchSilent(d) {
    clearTimeout(d.silentTimer);
    if (d.announced) return;
    d.silentTimer = setTimeout(() => {
      if (dv !== d || d.stopped || d.announced) return;
      d.tries++;
      console.info("greenroom: the encoder gave no picture", d.codec, d.cfg && d.cfg.latencyMode, "try", d.tries);
      if (Rules.silentEncoder(d.tries) === "track") { dvFail("the encoder gave no picture"); return; }
      encFrom = d.cfgAt + 1;
      const at = d.srcSize.split("x");
      if (!d.configuring && at.length === 2) dvConfigure(d, +at[0], +at[1]);
    }, Rules.SILENT_MS);
  }
  function dvApplyStep(d) {      // frame rate is the feed's; bitrate changes in place; a new size is a new configuration
    const l = d.size && d.srcSize ? dvLevel(d, parseInt(d.srcSize, 10), parseInt(d.srcSize.split("x")[1], 10)) : null, size = l && l.size;
    if (!size || !d.cfg) return;
    if (size.w !== d.size.w || size.h !== d.size.h) { d.srcSize = ""; return; }   // the next frame reconfigures
    try { if (d.enc.state === "configured") { d.cfg = Object.assign({}, d.cfg, { bitrate: l.bitrate, framerate: l.fps }); d.enc.configure(d.cfg); } } catch (_) {}
  }
  function dvOutput(d, chunk, meta) {
    if (d.stopped || dv !== d || d.channel.readyState !== "open") return;
    const key = chunk.type === "key";
    if (meta && meta.decoderConfig && meta.decoderConfig.description) {
      const x = meta.decoderConfig.description, u8 = new Uint8Array(x.buffer ? x.buffer.slice(x.byteOffset, x.byteOffset + x.byteLength) : x);
      let b = ""; for (let i = 0; i < u8.length; i++) b += String.fromCharCode(u8[i]);
      d.lastConfig = JSON.stringify({ type: "config", codec: d.cfg.codec, width: d.cfg.width, height: d.cfg.height, description: btoa(b) });
    }
    if (!d.lastConfig) return;   // a delta before any config cannot be decoded; the encoder starts with a key frame
    if (!d.announced) { d.announced = true; tMark("firstEncoded"); sendControl({ type: "video", path: "data", codec: d.cfg.codec, w: d.cfg.width, h: d.cfg.height }); startStats(); tFlush("data"); }
    const data = new Uint8Array(chunk.byteLength); chunk.copyTo(data);
    try {
      if (key) d.channel.send(d.lastConfig);   // the config always precedes a key frame (the Mac keeps its decoder when it is unchanged)
      Rules.videoChunks(d.seq++ >>> 0, key, Math.round(chunk.timestamp), data).forEach((m) => d.channel.send(m));
    } catch (e) { dvFail("send failed: " + (e && e.message)); return; }
    d.frames++; d.bytes += data.byteLength;
  }
  function dvStop() {
    const d = dv; if (!d) return; dv = null; d.stopped = true; dvEndWorker(d); if (d.ticker) { try { d.ticker.terminate(); } catch (_) {} d.ticker = null; }
    clearTimeout(d.timer); clearTimeout(d.silentTimer); clearInterval(d.houseTimer);
    try { if (d.reader) d.reader.cancel().catch(() => {}); } catch (_) {}
    if (d.video) { try { if (d.video.cancelVideoFrameCallback && d.vfc) d.video.cancelVideoFrameCallback(d.vfc); else cancelAnimationFrame(d.vfc); d.video.pause(); d.video.srcObject = null; d.video.remove(); } catch (_) {} }
    try { if (d.enc && d.enc.state !== "closed") d.enc.close(); } catch (_) {}
    try { if (d.last) d.last.close(); d.last = null; } catch (_) {}
  }
  // Anything wrong with the data path: this page load goes on with the media track instead.
  function dvFail(why) {
    console.info("greenroom: data video failed, using the track:", why);
    const d = dv; if (!d) return;
    const track = d.track; dvStop(); dataVideoOK = false;
    if (stream && presenting && track && track.readyState === "live") useTrack(track);
  }
  // ---------- The set-up: what the page knows, and the one step it shows (rules.js setupStep)
  const hasScreenDetails = typeof window.getScreenDetails === "function";
  const screensOf = () => details ? details.screens : [];
  const curIdx = () => details ? details.screens.indexOf(details.currentScreen) : -1;
  // Where the tab sat before it was sent anywhere: the laptop's screen. Where the browser cannot name the laptop's panel (Chrome on Linux
  // says isInternal false for every screen) this is the answer instead (rules.js resolveInternal). Kept while the page is not full screen.
  let laptopIdx = -1;
  function noteLaptop() { if (!fake && details && !inFullscreen() && !wasLive) { const i = curIdx(); if (i >= 0) laptopIdx = i; } }
  function plainScreens() { return Rules.resolveInternal(rawScreens(), laptopIdx); }
  function rawScreens() { return screensOf().map((sc) => ({ isPrimary: !!sc.isPrimary, isInternal: sc.isInternal, left: sc.left, top: sc.top, width: sc.width, height: sc.height, availLeft: sc.availLeft, availTop: sc.availTop, availWidth: sc.availWidth, availHeight: sc.availHeight })); }
  // The facts the verdict needs about the screen the (full-screen) tab is on now.
  function roomHeard(raw) {
    const next = Rules.roomSaid(raw);
    if (JSON.stringify(next) === JSON.stringify(room)) return;
    room = next;
    $("recChip").hidden = !(room && room.recording);
    $("keepsLine").hidden = !(room && room.keeps && !room.recording);
    render();
  }
  function bigFacts() {
    const cur = details && details.currentScreen, i = curIdx();
    const sameSize = !!cur && screensOf().some((sc, k) => k !== i && Rules.sameSize(sc, cur));
    const ps = plainScreens();
    return { currentIsInternal: i >= 0 && ps[i] ? ps[i].isInternal : undefined, sameSize, currentIsTarget: i >= 0 && i === targetIdx };
  }
  function setupInputs() {
    const projector = pdb.eff === true ? true : pdb.eff === false ? false : undefined;
    const proj = { projector, soLive, bigWant: bigWanted() || undefined, mode: mdb.mode || undefined, roomPage: roomPage || undefined, waiting: !fake && !roomPage && Rules.modeWaiting({ mode: mdb.mode, projector, soLive, wasLive, gaveUp: modeGaveUp }),
      secondary: secondaryNow(), noAsk: !!big.ask,
      roomLive: Rules.roomLiveNow({ wasLive, mode, fullscreen: inFullscreen(), extended: fake ? fake.ext : window.screen.isExtended }) };
    if (fake) return Object.assign({ canCapture: true, hasScreenDetails: true, isExtended: fake.ext, permission: "granted", shared: true, surface: "monitor", fullscreen: fake.fs, wasLive, wasLost,
      currentIsInternal: false, sameSize: false, currentIsTarget: true, asked }, proj);
    const f = bigFacts();
    return Object.assign({ canCapture, hasScreenDetails, isExtended: window.screen.isExtended, permission: access.state() === "granted" ? "granted" : access.state() === "blocked" ? "denied" : "prompt",
      shared: !!(mode === "room" && stream), surface, fullscreen: inFullscreen(), wasLive, wasLost,
      currentIsInternal: f.currentIsInternal, sameSize: f.sameSize, currentIsTarget: f.currentIsTarget, asked }, proj);
  }
  // Draw the step: one big line, one quiet line, the picture, one button. Called on every event that could change the answer.
  let shownStep = "", demoStep = "";
  // The room picture shows only on the big screen: decided from the facts NOW and applied before anything else, in the same frame as
  // the event (rules.js roomVerdict). Every signal ends here first.
  function roomFacts() {
    if (fake) return { hidden: false, fullscreen: fake.fs, detailsKnown: true, currentIsInternal: false, isExtended: fake.ext };
    if (aud.showing()) return aud.byHand() ? handFacts() : audienceFacts();
    const cur = details && details.currentScreen;
    const f = bigFacts();
    return { hidden: document.visibilityState === "hidden", fullscreen: inFullscreen(), detailsKnown: !!cur, currentIsInternal: f.currentIsInternal, currentIsTarget: f.currentIsTarget, isExtended: window.screen.isExtended, secondary: secondaryNow() };
  }
  // By hand: the window only holds the picture once it has been proven off the laptop (audience.js), and it gives it up when that ends.
  function handFacts() { return { hidden: false, fullscreen: aud.filled() || aud.placed(), detailsKnown: true, currentIsInternal: false, isExtended: second() }; }
  function handVerdict(w) {
    const of = (x) => { const c = x.screen || {}; return { availLeft: c.availLeft, availTop: c.availTop, width: c.width, height: c.height, x: x.screenX, y: x.screenY }; };
    const track = mode === "room" && stream ? stream.getVideoTracks()[0] : null;
    return Rules.handVerdict({ extended: window.screen.isExtended, win: of(w), tab: of(window), share: track && track.getSettings ? track.getSettings() : null });
  }
  // The same question for the audience window: which screen it is on, and whether it covers it.
  function audienceFacts() {
    const a = aud.facts(), ps = plainScreens();
    const near = (x, y) => Math.abs(x - y) <= 2, i = a ? ps.findIndex((s) => near(s.left, a.screen.left) && near(s.top, a.screen.top) && near(s.width, a.screen.width)) : -1;   // scaled screens round
    const internal = i >= 0 ? ps[i].isInternal : undefined;
    return { hidden: !!a && a.hidden, covering: !!a && (PLATFORM !== "linux" || big.placed || a.full) && Rules.windowCovers(a), detailsKnown: i >= 0, currentIsInternal: internal, currentIsTarget: i >= 0 && i === targetIdx,
      isExtended: second() };   // no "any second screen" guess: with an external screen as primary that could be the laptop
  }
  // Only for a Mac that sends `big`: the tab is on a screen that is not the primary one (and not known to be the laptop's own panel).
  function secondaryNow() { const cur = details && details.currentScreen; return !!big.ask && !!cur && cur.isPrimary === false && bigFacts().currentIsInternal !== true; }
  function enforceRoom() {
    // In the audience window nothing shows but a whole laptop screen.
    const show = Rules.roomVerdict(roomFacts()) === "show" && (!aud.showing() || bigFactsNow().whole);
    el.roomFrame.style.visibility = show ? "" : "hidden";
    put(document.body.dataset, "roomShown", show ? "1" : "0");
    document.body.classList.toggle("fakefs", !!(fake && fake.fs));
  }
  // ---------- The guide's pictures (pictures.js): one rendered picture, or an A/B pair, under the words of every step.
  let picHost = null, picWait = null;
  function guidePictures(step, name) {
    if (!picWait) picWait = import("./pictures.js").then((m) => { picHost = m.createPictures(el.pic); }).catch((e) => console.info("greenroom: guide pictures off", e && e.message));
    picWait.then(() => { if (picHost && shownStep === step) picHost.setState(name); });
  }
  function render() {
    hideSync();
    preOpen();
    el.stage.toggleAttribute("data-room", roomPage);
    noteLaptop();
    enforceRoom();
    bigSync();
    soundSync();
    if (scr !== "ready") return;
    put($("chatWrap"), "hidden", !stream && !hostChat.state().open);
    const inp = setupInputs(), step = demoStep || (blocked ? "laptop" : Rules.setupStep(inp));
    if (step === "live") { wasLive = true; wasLost = false; }
    const bigTakes = bigWanted() && bigCan();   // a browser that cannot drive the screen is only asked, beside its share
    if (step === "plive") {   // live in the share flow: it stays so, whatever the audience screen does next (rules.js flowFor)
      if (!soLive) { soLive = true; screenWasOn = pdb.eff === true; if (inFullscreen()) leaveFullscreen(); }
    }
    if (step === "lost") { wasLost = true; leaveFullscreen(); }   // the tab was moved to the laptop: off full screen, the share and the link stay
    let v = Rules.stepView(step, { platform: PLATFORM, left: wasLive && !wasLost, stopped,
      projector: pdb.eff === null ? undefined : pdb.eff, reason: pdb.reason, back: Date.now() < backUntil, quiet: trackQuiet, lost: pictureLost(), room: room || (roomPage ? Rules.roomSaid({}) : null), standby, code: blockedCode || code, site: location.host, card: !$("cardLine").hidden });
    const shareStep = step === "pshare" || step === "plive", off = dark();
    if (off) v = Object.assign({}, v, { title: Rules.BIG.hiddenTitle, line: blank() ? Rules.BIG.hiddenBlank : Rules.BIG.hiddenLine, button: Rules.HIDE.show, no: "", note: "" });
    // A Rooms room keeps the look of its other screens (white, the mark, one column). The audience-screen guide has its own.
    document.body.toggleAttribute("data-roomlook", roomPage && !bigTakes && (shareStep || step === "wait"));
    put($("mayRecord"), "hidden", !(room && step === "pshare"));
    put(el.roomStopLeave, "hidden", !(v.leave && roomPage && !bigTakes));
    if (step !== shownStep || ((shareStep || step === "laptop" || off || el.readyTitle.dataset.dark === "1") && el.readyTitle.dataset.k !== v.title + "|" + v.button)) {
      shownStep = step; el.readyTitle.dataset.k = v.title + "|" + v.button; showError(""); busy(el.stepBtn, false);
      el.readyTitle.textContent = v.title; el.readyTitle.classList.toggle("long", v.title.length > 40); el.readyLine.textContent = v.line;
      document.body.dataset.step = step; delete el.pic.dataset.fix;
      el.readyTitle.dataset.dark = off ? "1" : "";
      guidePictures(step, off ? "hidden" : step);
      el.pic.hidden = step === "laptop" && !off;
      el.fixBtn.hidden = !(step === "extend" && (PLATFORM === "mac" || PLATFORM === "windows")); el.fixBtn.textContent = "Show me where";
      const ind = Rules.stepIndicator(step);
      el.steps.hidden = !ind.length; el.steps.textContent = "";
      ind.forEach((it) => { const i = document.createElement("i"); i.dataset.s = it.state; el.steps.appendChild(i); });
      const nowAt = ind.findIndex((it) => it.state === "now");
      if (ind.length) { const n = document.createElement("span"); n.textContent = nowAt >= 0 ? "Step " + (nowAt + 1) + " of " + ind.length : "All set"; el.steps.appendChild(n); }
      el.stepBtn.hidden = !v.button; if (v.button) el.stepBtn.querySelector(".t").textContent = v.button;
      el.stepBtn.classList.toggle("again", v.button === "Share again");   // the one thing to do there: the main look
      el.stepNo.hidden = !v.no; if (v.no) el.stepNo.textContent = v.no;
      el.stoppedLine.hidden = !(stopped && step === "share");   // (the share flow says it on its button: "Share again")
      try { el.readyTitle.focus({ preventScroll: true }); } catch (_) {}
    }
    put(el.readyLine, "textContent", v.line);   // the title can stay while the line moves (on air or not, in a room)
    put(el.leftLine, "textContent", v.note || ""); put(el.leftLine, "hidden", !v.note); el.leftLine.classList.toggle("roomnote", !!room);
    if (step === "browser" || (step === "laptop" && v.button)) {
      const link = presenterLink();
      put(el.stepBtn.querySelector(".t"), "textContent", copied ? "Copied" : v.button);
      put(el.copyLink, "textContent", link); put(el.copyLink, "hidden", !copied);
    } else put(el.copyLink, "hidden", true);
    const gw = Rules.goWarning({ step, own: IN_OWN }); put(el.goWarn, "textContent", gw); put(el.goWarn, "hidden", !gw);
    put(el.allowHelp, "textContent", Rules.ALLOW.helpLine);
    put(el.allowHelp, "hidden", !(step === "allow" && Rules.allowHelp({ waiting: allowSince > 0, since: allowSince, now: Date.now() })));
    put(el.liveStatus, "hidden", roomPage || !(step === "live" || step === "go" || step === "confirm" || step === "plive"));
    { const rs = room ? "" : demoRole || (roleKnown ? (standby ? "standby" : "onair") : ""), rw = Rules.roleWords(rs);   // hot switch: only when the Mac says so
      put(el.roleBadge, "hidden", !rw.badge || el.liveStatus.hidden); put(el.roleBadge, "textContent", rw.badge); put(el.roleBadge.dataset, "role", rs);
      const line = roleNote && rs ? roleNote : rw.line;   // the switch's own words stay until the next change
      put(el.roleLine, "hidden", !line || el.liveStatus.hidden); put(el.roleLine, "textContent", line); }
    const ctlWanted = !!(presenting && mode === "room" && (step === "go" || step === "lost" || step === "confirm"));
    const ctlMine = ctlWanted && !ctlIsOpen() && controller() === "controls";
    put(el.ctlBtn, "hidden", !ctlMine); put(el.ctlNote, "hidden", !(ctlMine && ctl.blocked));
    ctlSync(step);
    syncRoom(step);
    if (step === "confirm" || step === "live" || step === "go" || step === "plive") hostSlideRender();
    const bigOnly = bigRender(step);   // the audience screen's card takes the foot's place
    put($("hideStop"), "hidden", !off || !!bigOnly);
    put(el.foot, "hidden", bigOnly || step === "live" || step === "lost" || step === "plive" || step === "laptop");   // "Use a different code" is for the set-up steps
    layoutScene();
  }
  // ---------- The callouts: arrows and chips round Chrome's own prompt and picker, computed from the real window (rules.js pickerFootprint, arrowPath)
  function setArrow(i, x1, y1, x2, y2, bend) {
    const a = Rules.arrowPath(x1, y1, x2, y2, bend, 18), ps = el.arrows.querySelectorAll("path"), hs = el.arrows.querySelectorAll("polygon");
    ps[i].setAttribute("d", a.d); hs[i].setAttribute("points", a.head); ps[i].style.display = hs[i].style.display = "";
  }
  function chip(node, text, left, top) { node.textContent = text; node.hidden = false; node.style.left = Math.max(10, left) + "px"; node.style.top = top + "px"; }
  // The guide's frame (same numbers as the css --fx / --py): arrows and chips that are not Chrome's own align to it.
  function frame() {
    const vw = document.documentElement.clientWidth, vh = window.innerHeight, c = (lo, v, hi) => Math.max(lo, Math.min(hi, v));
    return { vw, vh, fx: Math.max(c(48, vw * 0.07, 128), (vw - 1280) / 2), py: c(40, vh * 0.06, 96) };
  }
  function layoutScene() {
    if (scr !== "ready" || el.pic.hidden) return;
    const F = frame(), vw = F.vw, vh = F.vh, wide = vw >= 901, step = document.body.dataset.step || "";
    const cap = el.cap.getBoundingClientRect();
    put(el.pic.dataset, "arrows", "0"); [el.chipA, el.chipB, el.chipC].forEach((c) => put(c, "hidden", true));
    el.arrows.querySelectorAll("path,polygon").forEach((n) => { n.style.display = "none"; });
    let openCap = false, capBelow = 0;
    const busyNow = el.stepBtn.getAttribute("aria-busy") === "true";   // Chrome's real prompt or picker is open: only pointers round its predicted box
    if ((step === "share" || step === "pshare") && busyNow && PLATFORM !== "linux") {   // Linux: the picker is the system's own (Wayland) or differs by desktop; the words say it, no arrows
      // numbered pointers round the predicted dialog: beside it when a gutter has room, else one row below it, arrows up
      const fp = Rules.pickerFootprint(vw, vh), names = step === "pshare" ? Rules.pickerStepsShareOnly(PLATFORM) : Rules.pickerSteps(PLATFORM), gut = Math.min(fp.room.left, fp.room.right), right = fp.left + fp.width, chips = [el.chipA, el.chipB, el.chipC];
      const labels = names.map((n, i) => (i + 1) + "  " + n);
      if (gut >= 170) {
        chip(chips[0], labels[0], 0, 130); chip(chips[1], labels[1], 0, fp.panel.y - 14);
        chips.slice(0, 2).forEach((c) => { c.style.left = Math.max(10, fp.left - 46 - c.offsetWidth) + "px"; });
        setArrow(0, fp.left - 46, 144, fp.left - 6, fp.tab.y + 4, -14);
        setArrow(1, fp.left - 46, fp.panel.y, fp.left - 6, fp.panel.y, 0);
        chip(chips[2], labels[2], right + 46, fp.share.y - 14);
        setArrow(2, right + 46, fp.share.y, right + 6, fp.share.y, 0);
      } else {
        const y = fp.height + 44, xs = [fp.left + fp.width / 6, fp.left + fp.width / 2, fp.left + fp.width * 5 / 6];
        chips.forEach((c, i) => { chip(c, labels[i], 0, y); c.style.left = Math.max(8, xs[i] - c.offsetWidth / 2) + "px"; setArrow(i, xs[i], y - 4, xs[i], fp.height + 6, 0); });
        capBelow = fp.height + 96;
      }
      el.pic.dataset.arrows = "1"; openCap = true;
    }
    // while Chrome's picker is open the words shrink to the big line, below the dialog; they come back when it closes
    document.body.toggleAttribute("data-open", openCap);
    el.cap.style.top = capBelow && wide ? capBelow + "px" : ""; el.cap.style.bottom = capBelow && wide ? "auto" : ""; el.cap.style.marginTop = "";
    if (capBelow && !wide) el.cap.style.marginTop = Math.max(0, capBelow - el.cap.getBoundingClientRect().top) + "px";
  }
  window.addEventListener("resize", () => layoutScene());
  new MutationObserver(() => layoutScene()).observe(el.stepBtn, { attributes: true, attributeFilter: ["aria-busy"] });
  el.fixBtn.addEventListener("click", () => { if (el.pic.dataset.fix === "1") delete el.pic.dataset.fix; else el.pic.dataset.fix = "1"; el.fixBtn.textContent = el.pic.dataset.fix === "1" ? "Hide" : "Show me where"; layoutScene(); });
  // B: the shared screen going away (the capture ended or muted, or its display is unplugged) is told to the Mac at once as
  // {"type":"screen","state":"none"} and the kept picture is dropped, so the recording and the room screen go black instead of keeping
  // the last slide; {"state":"live"} when it is back. A still slide on a display that is there is not "gone": it keeps its key frames.
  function screenWatchStart(track) {
    screenSent = "live"; clearInterval(screenTimer);
    listedAtStart = Rules.screenListed(track.getSettings && track.getSettings(), plainScreens()) && !!(details && screensOf().length);
    screenTimer = setInterval(screenCheck, 1000);
  }
  function screenWatchStop() { clearInterval(screenTimer); screenTimer = 0; screenSent = "live"; }
  function screenCheck() {
    if (!stream || mode !== "room" || !presenting || hidden) return;   // hidden: the card is what goes, never "no picture"
    const track = stream.getVideoTracks()[0]; if (!track) return;
    const state = Rules.screenState({ ended: track.readyState !== "live", muted: track.muted === true, listedAtStart,
      listedNow: Rules.screenListed(track.getSettings && track.getSettings(), plainScreens()) });
    if (state === screenSent) return;
    if (!sendControl(Rules.screenMessage(state))) return;   // not sent (the link is down): asked again on the next tick
    screenSent = state;
    if (dv && !dv.stopped) {
      if (state === "none") { dv.blank = true; try { if (dv.last) dv.last.close(); } catch (_) {} dv.last = null; }
      else { dv.blank = false; dv.forceKey = true; }
    }
    console.info("greenroom: screen", state);
  }
  try { window.screen.addEventListener("change", () => screenCheck()); } catch (_) {}
  // Tell the Mac when the big screen loses the slides, and when it has them again.
  function syncRoom(step) {
    if (!wasLive || mode !== "room" || soLive) return;
    const onBig = fake ? true : Rules.bigScreenVerdict(bigFacts()) !== "no";
    const state = Rules.roomState({ hidden: document.visibilityState === "hidden", fullscreen: inFullscreen(), onBig, extended: fake ? fake.ext : window.screen.isExtended });
    put(document.body.dataset, "roomState", state);
    const msg = Rules.roomTransition(roomSent, state);
    if (msg && sendControl(msg)) roomSent = state;
  }
  // The screen list changed hands (screens.js). Lost: the window keeps the picture only where it can still show it is over there.
  function accessChanged(why) {
    const had = details; details = access.details();
    preOpen();
    if (why === "screens") { enforceRoom(); screenCheck(); render(); return; }
    if (why === "permission") { big.refused = false; big.refusals = 0; big.hand = false; big.misses = 0; big.direct = false; }
    if (had && !details) {
      const failing = access.state() === "failing";
      // a picture proven over there stays; a window with only the logo goes, so the next step is the right one (failing: by hand)
      if (aud.isOpen() && (failing || aud.showing())) aud.toHand();
      if (aud.isOpen() && !failing && !aud.showing()) aud.close();
      if (!failing) big.hand = false;
    }
    // by hand is over once the list is back, unless a picture is up in that window
    if (!had && details && aud.byHand() && !aud.showing() && !big.hand) aud.close();
    // Chrome empties the list before it says the permission is gone: a window that went by hand for that goes too, unless
    // by hand is what they are on
    const st = access.state();
    if ((st === "blocked" || (st === "ask" && !big.ahead)) && !big.hand && aud.isOpen() && !aud.showing()) aud.close();
    if (details) aud.learn();   // a window opened before the screens were allowed reads them now
    enforceRoom(); render();
  }
  function askingSet(on) { if (on) el.pic.dataset.asking = "1"; else delete el.pic.dataset.asking; }   // Chrome\u2019s prompt is expected: the picture zooms into it
  function allowDone() { allowSince = 0; clearTimeout(allowTimer); askingSet(false); }
  function allowScreens() {
    busy(el.stepBtn, true, "Waiting for your browser…");
    allowSince = Date.now(); askingSet(true); clearTimeout(allowTimer); allowTimer = setTimeout(() => render(), Rules.ALLOW.helpMs + 50);
    const p = access.request();
    hostChat.askNotify();   // the same press, after the screens' own question
    p.then((r) => { allowDone(); busy(el.stepBtn, false); if (r !== "granted") showError("Your browser did not let this page see your screens. Press Allow screens and choose Allow."); render(); });
  }
  function fsStage(opts) {
    try {
      const r = el.stage.requestFullscreen ? el.stage.requestFullscreen(opts) : el.stage.webkitRequestFullscreen && el.stage.webkitRequestFullscreen();
      return r && r.then ? r : Promise.resolve();
    } catch (err) { return Promise.reject(err); }
  }
  // One tap: this tab full screen on the big screen (the external one first, then any other that is not this one).
  function goBig() {
    showError("");
    access.check();
    if (fake) { fake.fs = true; render(); return; }
    const t = Rules.pickRoomScreen(plainScreens(), curIdx(), tried);
    if (t < 0) { showError("The audience screen is not there. Plug it in and set it to Extend."); return; }
    targetIdx = t;
    fsStage({ screen: details.screens[t] }).catch(() => { showError("The audience screen did not open. Press Go again."); });
    if (controller() === "controls") ctlOpen();   // the same click: full screen first, then the controls (the original tab is them while it listens)
  }
  // ---------- The laptop controls window
  // In the own window the same messages also go to the original tab's channel (named for the code), so that tab can show Stop too.
  let ownCh = null;
  // The original tab is the controller while it listens (any message on the own channel: its beat, or its answer to our hello).
  const tab = { seen: 0, focusTimer: 0 };
  const tabAlive = () => Rules.tabAlive(tab.seen, Date.now());
  const controller = () => Rules.controllerFor({ ownWindow: IN_OWN, tabAlive: tabAlive(), controlsOpen: ctlIsOpen() });
  function focusDone(ok) { if (!tab.focusTimer) return; clearTimeout(tab.focusTimer); tab.focusTimer = 0; if (!ok) { ctlOpen(); render(); } }
  // The bar's Open controls: bring the original tab forward when it is the controller (opener.focus() inside this click, plus a message
  // so the tab calls window.focus() itself); if it says it could not, or stays silent, open the controls window.
  function openControls() {
    if (fake) return;
    if (controller() !== "tab") { ctlOpen(); return; }
    try { if (window.opener && !window.opener.closed) window.opener.focus(); } catch (_) {}
    clearTimeout(tab.focusTimer); tab.focusTimer = setTimeout(() => focusDone(false), 800);
    try { if (ownCh) ownCh.postMessage({ t: "focus" }); } catch (_) {}
  }
  function ownChan() {
    if (!IN_OWN || ownCh || !window.BroadcastChannel) return ownCh;
    const c = Rules.cleanCode(code || getCode()); if (c.length !== 6) return null;
    try { ownCh = new BroadcastChannel(Rules.ownChannel(c)); ownCh.onmessage = (e) => { tab.seen = Date.now(); const m = Rules.controlsMessage(e.data); if (m && m.t === "focused") focusDone(true); else if (m && m.t === "unfocused") focusDone(false); else ctlOnMessage(e); }; ctl.last = ""; } catch (_) { ownCh = null; }
    return ownCh;
  }
  function ctlPost(msg) { try { if (ctl.ch) ctl.ch.postMessage(msg); const o = ownChan(); if (o) o.postMessage(msg); } catch (_) {} }
  function ctlIsOpen() { try { return !!(ctl.win && !ctl.win.closed); } catch (_) { return false; } }
  // Tell the window what the tab knows, whenever it changes (render, connection, leaving the ready screen).
  function ctlSync(step) {
    if (!ctl.ch) return;
    ownChan();
    step = step || document.body.dataset.step || "";
    const live = !!(presenting && mode === "room" && scr === "ready" && !soLive);
    const msg = Rules.controlsState({ live, roomState: Rules.controlsRoomState(step, live), conn: ctl.demo ? "ok" : Rules.controlsConn(el.chip.dataset.state), step, controlsOpen: ctlIsOpen(), hidden, canHide: canHide() });
    const key = JSON.stringify(msg); ctl.msg = msg;
    if (key !== ctl.last) { ctl.last = key; ctlPost(msg); }
  }
  // Must run inside the click. A blocked pop-up is remembered: the Go step then says so, and offers the button again.
  function ctlOpen() {
    if (ctlIsOpen()) { try { ctl.win.focus(); } catch (_) {} return true; }
    const p = Rules.controlsPlacement(plainScreens(), targetIdx, curIdx(), Rules.CONTROLS);
    let w = null;
    try { w = window.open(Rules.CONTROLS.path + "#" + ctl.id, Rules.CONTROLS.name, Rules.controlsFeatures(p)); } catch (_) {}
    ctl.win = w || null; ctl.blocked = !w; ctl.last = "";
    return !!w;
  }
  function ctlOnMessage(e) {
    const m = Rules.controlsMessage(e.data); if (!m) return;
    if (m.t === "hello") { ctl.last = ""; ctlSync(); }
    else if (m.t === "stop") stopPresenting("");   // the same path as the Stop button
    else if (m.t === "hide" || m.t === "show") { if (stream && (canHide() || m.t === "show")) hideSet(m.t === "hide"); }
    else if (m.t === "controls") { if (!ctlOpen()) render(); }   // the original tab's "Show controls": focus it, or reopen it (a browser may want a click)
    else if (m.t === "back") { try { window.focus(); } catch (_) {} render(); }   // a window cannot grant full screen: the Go step shows here
    else if (m.t === "bye") render();
  }
  if (ctl.ch) ctl.ch.onmessage = ctlOnMessage;
  setInterval(() => { ctlPost(Rules.controlsBeat()); try { const o = ownChan(); if (o) o.postMessage({ t: "hello" }); } catch (_) {} }, Rules.CONTROLS.beatMs);   // hello: the tab answers with a beat, so we know it is there
  window.addEventListener("pagehide", () => ctlPost({ t: "bye" }));
  el.ctlBtn.addEventListener("click", () => { if (fake) return; const ok = ctlOpen(); render(); if (!ok) showError("Your browser blocked the controls window. Allow pop-ups for this page, then press the button again."); });
  // ---------- The way out on the big screen (S13.10; rules.js exitBarView). Part of #stage, so never in the capture (that is the laptop screen)
  // and nothing here is sent to the Mac except the existing Stop. Shown for 2.5 s after the mouse, a key or a touch on THIS screen.
  const bar = { timer: 0, lastMove: -1, closedAt: -1, wasOpen: false, fsAt: 0, force: "", fakeOpen: null, visible: false, x: null, y: null };
  const barLive = () => (fake ? true : !!(presenting && mode === "room" && (!soLive || bigWanted())));
  function barUpdate() {
    const now = Date.now(), live = barLive(), fs = stageUp();
    // While the big screen is ours the controls window can close and the pointer can rest or leave with no event: looked at
    // every 200 ms then, and no timer at any other time.
    if (live && fs) { if (!bar.timer) bar.timer = setInterval(barUpdate, 200); } else if (bar.timer) { clearInterval(bar.timer); bar.timer = 0; }
    put(el.exitFs, "textContent", aud.showing() ? Rules.BIG.unshow : "Exit full screen");
    const shut = bar.fakeOpen != null ? bar.fakeOpen : ctlIsOpen();   // the controls window (what the button row looks at)
    const open = bar.fakeOpen != null ? bar.fakeOpen : shut || (IN_OWN && tabAlive());   // a controller of any kind (what the alert looks at)
    if (live && fs) { if (bar.wasOpen && !open) bar.closedAt = now; bar.wasOpen = open; } else { bar.wasOpen = false; bar.closedAt = -1; }
    const v = Rules.exitBarView({
      live, fullscreen: fs, controlsOpen: open, hover: el.exitBar.matches(":hover"),
      msSinceMove: bar.force ? 0 : bar.lastMove < 0 ? null : now - bar.lastMove,
      msSinceControlsClosed: bar.force === "alert" ? 0 : bar.closedAt < 0 ? null : now - bar.closedAt,
    });
    const b = Rules.exitBarButtons({ controlsOpen: shut });
    bar.visible = v.visible;
    put(el.exitBar.dataset, "show", v.visible ? "1" : "0");
    put(el.exitCtl, "hidden", !!(!b.controls || (soLive && bigWanted()))); put(el.exitCtl.dataset, "alert", v.alert ? "1" : "0");
    [el.exitStop, el.exitFs, el.exitCtl].forEach((x) => put(x, "tabIndex", v.visible ? 0 : -1));
    el.stage.classList.toggle("nocursor", live && fs && !v.visible);
  }
  function barTouch() { bar.lastMove = Date.now(); barUpdate(); }
  el.stage.addEventListener("mousemove", (e) => {
    let dx = e.movementX, dy = e.movementY;
    if (dx === undefined) { dx = bar.x == null ? 0 : e.clientX - bar.x; dy = bar.y == null ? 0 : e.clientY - bar.y; }
    bar.x = e.clientX; bar.y = e.clientY;
    if (Rules.exitBarMoved(dx, dy, Date.now() - bar.fsAt)) barTouch();
  });
  el.stage.addEventListener("pointerdown", (e) => { if (e.pointerType === "touch") barTouch(); });
  el.stage.addEventListener("touchstart", barTouch, { passive: true });
  document.addEventListener("keydown", (e) => {
    if (!(barLive() && inFullscreen())) return;
    if (Rules.exitBarKey(e.key, bar.visible, { meta: e.metaKey, ctrl: e.ctrlKey, alt: e.altKey })) { e.preventDefault(); barStop(); return; }
    barTouch();
  });
  document.addEventListener("fullscreenchange", () => { bar.fsAt = Date.now(); bar.lastMove = -1; barUpdate(); });
  function barStop() { if (fake) { fake.fs = false; render(); } else stopPresenting(""); barUpdate(); }
  el.exitStop.addEventListener("click", barStop);
  el.exitFs.addEventListener("click", () => { if (aud.showing()) bigHold(); else { leaveFullscreen(); render(); } barUpdate(); });   // the page then shows the Go step: "Greenroom left the audience screen."
  el.exitCtl.addEventListener("click", () => { openControls(); render(); barUpdate(); });
  barUpdate();

  // The same-size question: No tries the other screen, and does not ask again.
  function notThisScreen() {
    tried.push(targetIdx);
    const t = Rules.pickRoomScreen(plainScreens(), curIdx(), tried);
    asked = "yes";
    if (t < 0) { leaveFullscreen(); showError("The audience screen is not there. Plug it in and set it to Extend."); return; }
    targetIdx = t;
    fsStage({ screen: details.screens[t] }).catch(() => { showError("The audience screen did not open. Press Go again."); });
    render();
  }

  // ---------- Share the laptop screen (owner, 2026-12-17)
  // The whole laptop screen, asked for straight from the click (nothing awaited before getDisplayMedia: browsers only allow it from a user
  // click). The capture goes to the big screen (the stage's <video>, hidden on the laptop) and to the Mac. The laptop never shows it.
  // `forBig` (the big screen card): a whole laptop screen is needed; when something else is already shared it is swapped only after the new
  // picture is here, so the Mac never loses it.
  function shareScreen(forBig) {
    const btn = forBig ? el.bigBtn : el.stepBtn;
    if ((mode && !forBig) || btn.disabled) return;
    noteLaptop();
    checkAbort();
    showError("");
    if (!controlOpen) { showError("Still connecting to the Mac. Wait a moment, then try again."); return; }
    const so = !forBig && Rules.setupStep(setupInputs()) === "pshare";   // the share flow: any screen, window or tab, no verdict
    const media = askScreen((so ? Rules.shareOnlyOptions : Rules.shareOptions)({ width: window.screen.width, height: window.screen.height, dpr: window.devicePixelRatio }, soundAsk()));
    const my = ++shareGen;
    // The same press serves the audience screen (day 29): a small window already there is filled, with the logo until the picture
    // is picked; else it is opened now, in the corner. The screen list is asked for first: it does not use the press up.
    if (bigWanted()) access.check();
    if (bigWanted() && bigCan() && (details || byHand()) && second()) {
      big.held = false; big.picking = true; big.dropped = false;
      const had = aud.isOpen();
      openFromPress();
      if (had && details && !byHand() && !big.direct && !big.noPlace && targetIdx >= 0) { aud.place(audienceSpot(true)); aud.askFull(details.screens[targetIdx]); }
    }
    busy(btn, true, "Waiting for your browser…");
    // Nothing usable was picked: the audience screen is let go, and the small window waits for another go.
    const letGo = () => { if (aud.isOpen()) { big.standby = true; if (!(big.wasLive && aud.filled())) aud.leave(); } };
    media.then((s) => {
      big.picking = false;
      busy(btn, false);
      if (my !== shareGen || (mode && !forBig)) { s.getTracks().forEach((t) => t.stop()); return; }
      const track = s.getVideoTracks()[0];
      // With the audience screen on this laptop, its own screen is not to be picked: the cards on it would go out and get a second set.
      const verdict = so && !(bigWanted() && (track.getSettings() || {}).displaySurface === "monitor") ? { ok: true } : Rules.shareVerdict({ surface: (track.getSettings() || {}).displaySurface, settings: track.getSettings(), screens: plainScreens(), dpr: window.devicePixelRatio });
      if (!verdict.ok) {   // a tab, a window, or the audience screen when the laptop screen is needed: stop it, say so, offer another go
        s.getTracks().forEach((t) => t.stop());
        showError(verdict.note); el.errorAgain.textContent = verdict.again; el.errorAgain.hidden = false;
        el.errorAgain.onclick = () => shareScreen(forBig);
        letGo(); render();
        return;
      }
      fillFromList();
      useStream(s, so);
      afterList();
    }).catch((err) => { soundFailed(err); big.picking = false; letGo(); busy(btn, false); if (my === shareGen) showError(Rules.shareFailureText(err, "Press Share screen and pick your laptop screen in the list.", PLATFORM)); render(); });
  }
  // The one place a screen is asked for. Always called straight from a press (nothing awaited before it).
  function askScreen(options) { try { return navigator.mediaDevices.getDisplayMedia(options); } catch (err) { return Promise.reject(err); } }
  // A picked screen becomes the one shown: from the share button, or (a room) once the host has let the presenter in.
  function useStream(s, so) {
      const track = s.getVideoTracks()[0];
      const old = stream;
      if (old) { cropStop(told); screenWatchStop(); if (trackQuiet) sendControl({ type: "quiet", on: false }); }
      if (hidden) { track.enabled = false; el.roomVideo.srcObject = null; hider.stop(); el.stage.dataset.hidden = "1"; }
      stream = s; surface = so ? ((track.getSettings() || {}).displaySurface || "") : "monitor"; trackQuiet = false; regrabTries = 0; tShare(); tMark("picked"); mode = "room"; presenting = true; stopped = false;
      track.addEventListener("ended", () => { if (stream === s && mode === "room") stopPresenting(""); });   // the browser's "Stop sharing", or the shared window or screen went away
      // A hidden or minimised window may stop its frames while the track lives: the Mac shows the calm card after 3 s and tells the crew after 10 s.
      track.addEventListener("mute", () => { if (stream !== s) return; trackQuiet = true; if (!hidden) sendControl({ type: "quiet", on: true }); screenCheck(); render(); });
      track.addEventListener("unmute", () => { if (stream !== s) return; trackQuiet = false; sendControl({ type: "quiet", on: false }); screenCheck(); render(); });
      screenWatchStart(track);
      const sound = soundOf(s); if (sound) { if (macNoSound) sound.stop(); else { try { sound.contentHint = "music"; } catch (_) {} sound.addEventListener("ended", () => { if (stream === s) render(); }); } }
      const out = hostTrack(track);
      el.roomVideo.srcObject = out === track ? s : new MediaStream([out]); el.roomVideo.muted = true;   // plays on the audience screen only; hidden here, so there is no mirror
      try { const p = el.roomVideo.play(); if (p && p.catch) p.catch(() => {}); } catch (_) {}
      if (!hidden) cropBegin();
      if (old && told) { sendControl(Rules.screenMessage("live")); startVideo(); } else applyStream();   // a swap says no second `hello`
      if (old) old.getTracks().forEach((t) => t.stop());
      render();
  }

  // ---------- The audience screen on this laptop (rules.js big*): the card over the share, and what the Mac is told
  function bigFactsNow() {
    const track = mode === "room" && stream ? stream.getVideoTracks()[0] : null;
    const whole = !!track && surface === "monitor" && (!details || Rules.shareVerdict({ surface, settings: track.getSettings(), screens: plainScreens(), dpr: window.devicePixelRatio }).ok);
    const hand = byHand() || aud.byHand(), state = access.state();
    return { want: bigWanted(), can: bigCan(), whole, sharing: !!track, second: second(), onBig: Rules.roomVerdict(roomFacts()) === "show",
      wasLive: big.wasLive, refused: !hand && (big.refused || state === "blocked"), again: big.again, asking: big.asking, hint: big.hint, reminded: big.reminded, platform: PLATFORM,
      hand: hand ? (aud.byHand() ? aud.handSpot() : "open") : "", advice: aud.tries() >= 2, slow: access.slow(), popupRefused: big.refusedOpen && big.popPress,
      allowed: hand || state === "granted", placed: aud.placed(), waits: aud.waits() && !big.filling, kept: aud.kept(), popups: big.refusedOpen, browser: BROWSER, held: big.held, up: aud.showing() || tabUp(), full: aud.full() || tabUp(), moveTab: big.noPlace, lost: pictureLost(), hidden: dark(), blank: blank() };
  }
  // Where no window can be placed, the tab itself is what goes to the audience screen.
  const tabUp = () => big.noPlace && inFullscreen();
  function bigSync() {
    if (!big.ask) return;
    let f = bigFactsNow();
    const live = Rules.bigState(f) === "live";
    if (live) { big.wasLive = true; big.standby = false; big.ahead = false; big.again = false; big.reminded = false; store.set("gr.big", "1"); }
    // The big screen went away under a full-screen tab, or the tab never got there: off full screen, the share stays. Not at the first
    // look: on its way there the tab is on the laptop's screen for a moment (rules.js bigLeave).
    if (live || !(aud.showing() || tabUp())) big.offSince = 0; else if (!big.offSince) big.offSince = Date.now();
    clearTimeout(big.offTimer); big.offTimer = 0;
    let next = "stay";
    // The cable came out (or the screens mirror): the window is not closed. It waits, small, so that one press puts it back.
    const unplugged = !f.second && !tabUp(), ahead = big.picking || big.standby;
    // Sharing stopped or being started again: a window that has been up stays, full with the logo, so Share is one press.
    const unshared = !f.whole && !ahead, keep = unshared && aud.isOpen() && (big.wasLive || aud.filled());
    // opened ahead of the Mac's wish: it waits for it (bigHeard), logo only
    if (big.ahead && !f.want && big.aheadTimer) { if (!f.second) aud.close(); }
    else if (!f.want || !f.can || (unshared && !keep) || (unplugged && !(big.wasLive || big.standby))) { if (aud.isOpen()) aud.close(); if (tabUp()) leaveFullscreen(); }
    else if (unplugged) aud.leave();
    else if (keep) { if (aud.filled() || aud.showing()) aud.hide(); if (tabUp()) leaveFullscreen(); }
    else next = Rules.bigLeave({ want: true, fullscreen: aud.showing() || tabUp(), hidden: big.noPlace ? document.visibilityState === "hidden" : !!(aud.facts() || {}).hidden, live, offFor: big.offSince ? Date.now() - big.offSince : 0 });
    if (next === "leave") {
      console.info("greenroom: off the audience screen", JSON.stringify({ whole: f.whole, second: f.second, room: roomFacts() }));
      if (!big.wasLive && f.second) { if (targetIdx >= 0) tried.push(targetIdx); big.again = true; }   // it opened on the wrong screen: the other one next
      if (big.wasLive && f.second) big.held = true;   // moved off it: theirs to put back
      big.offSince = 0; if (big.direct) aud.close(); else aud.leave(); if (tabUp()) leaveFullscreen();
    } else if (next === "wait") big.offTimer = setTimeout(render, Math.max(50, Rules.BIG_SETTLE_MS - (Date.now() - big.offSince) + 20));
    if (big.noPlace && big.tabWas && !inFullscreen() && f.second) big.held = true;   // they left full screen: theirs to put back
    big.tabWas = tabUp();
    f = bigFactsNow();
    if (f.second) big.hint = false;
    const msg = Rules.bigMessage(f);
    if (lap.can) Object.assign(msg, { picture: true }, bigPixels());
    const key = JSON.stringify(msg);
    // The Mac is not told of a moment on the way: it would take the screen back and give it again.
    if (controlOpen && key !== big.sent && next !== "wait" && !(f.up && msg.state !== "live") && sendControl(msg)) big.sent = key;
    said(f); fillLog();
    // As soon as nothing is missing, it goes (without a press only where this site may open windows: otherwise the card's button).
    const need = f.want && f.can ? (f.allowed ? Rules.bigNeed(f) : "allow") : "", was = big.need; big.need = need;
    // at most twice between presses, whatever the facts do
    if (need === "ready" && was !== "ready" && !big.held && !big.noPlace && big.autos < 2) { big.autos += 1; bigOpen(); }   // the tab cannot go without a press
    if (big.reload && f.whole && f.second && aud.isOpen() && !aud.showing() && !aud.filled()) { big.reload = false; setTimeout(() => comeBack("after a reload"), 300); }
    aud.refresh();
  }
  // The pixels of the display the audience screen is on, for the Mac to draw its picture at that shape. Nothing until known.
  function bigPixels() {
    const s = (aud.facts() || {}).screen;
    return s && s.width && s.height ? { width: Math.round(s.width * (s.devicePixelRatio || 1)), height: Math.round(s.height * (s.devicePixelRatio || 1)) } : {};
  }
  // One line in the Mac's log for each change of the access state and the way used (its timing line takes words).
  function said(f) {
    if (!f.want || !controlOpen) return;
    const way = tabUp() ? "tab" : aud.byHand() || byHand() ? "by hand" : big.direct ? "placed" : "named screen";
    const words = "screens: " + access.state() + " \u00b7 way: " + way + " \u00b7 proven: " + (f.up && f.onBig ? "yes" : "no") + (BROWSER ? " \u00b7 " + BROWSER : "");
    if (words !== big.said && sendControl({ type: "timing", ms: {}, path: words })) { big.said = words; console.info("greenroom: " + words); }
  }
  // `raw`: caps.big (undefined from an older Mac).
  function bigHeard(raw) {
    const was = big.ask, now = Rules.bigAsk(raw);
    // A window opened ahead of the Mac's word goes if the Mac does not come to want it: in 8 s, or, filled, in AHEAD_MS (the host
    // often picks late). A wish taken back closes it at once (below).
    if (now && now.want) { clearTimeout(big.aheadTimer); big.aheadTimer = 0; }
    else if (!(was && was.want) && aud.isOpen() && !big.aheadTimer) {
      const drop = () => { big.aheadTimer = 0; if (!bigWanted() && aud.isOpen()) aud.close(); };
      big.aheadTimer = setTimeout(() => { if (big.ask && aud.filled()) big.aheadTimer = setTimeout(drop, Rules.AHEAD_MS - 8000); else drop(); }, 8000);
    }
    if (!was && !now) return;
    big.ask = now;
    if (Rules.bigReminded(was, now)) big.reminded = true;
    if (bigWanted() && !(was && was.want)) { big.held = big.escaped; big.escaped = false; big.need = ""; }   // asked anew
    if (was && was.want && !bigWanted()) {   // the host took the audience screen back
      lap.off(); aud.close(); if (tabUp()) leaveFullscreen(); big.held = false; big.standby = false; big.tabWas = false; big.misses = 0; big.direct = false; big.hand = false; big.refusals = 0; store.del("gr.big");
      moveTicketDrop(); move.later = -1;
      big.wasLive = false; big.refused = false; big.again = false; big.reminded = false; big.copied = false; big.hint = false;
      showError("");
    }
    render();
    if (scr !== "ready") bigRender("");
  }
  // The guide's pictures: the set-up guide's own renders (pictures.js PICS_BIG), loaded when a Mac first asks.
  let bigHost = null, bigLoading = null, bigPicture = "";
  function bigPictureShow(name) {
    bigPicture = name;
    if (!bigLoading) bigLoading = import("./pictures.js").then((m) => { bigHost = m.createPictures(el.bigPic, m.PICS_BIG); }).catch((e) => console.info("greenroom: guide pictures off", e && e.message));
    bigLoading.then(() => { if (bigHost) bigHost.setState(bigPicture); });
  }
  function bigRender(step) {
    const aside = bigWanted() && !bigCan();    // asked to open another browser: a card beside the share
    const later = aside && move.later >= big.ask.ask;
    const on = bigWanted() && scr === "ready" && (step === "plive" || step === "pshare") && !later;
    put(el.bigCard, "hidden", !on);
    if (on && !aside) put(document.body.dataset, "big", "1"); else delete document.body.dataset.big;
    put(el.bigLater, "hidden", !(on && aside));
    if (on && aside) moveTicketMake();
    const state = bigWanted() ? Rules.bigState(bigFactsNow()) : "idle";
    if (bigWanted() && !later && state !== "live") { if (!big.title) big.title = document.title; put(document, "title", (big.reminded ? "The host is waiting" : "Audience screen") + " \u00b7 Greenroom"); }
    else if (big.title) { document.title = big.title; big.title = ""; }
    if (!on) { big.shown = ""; return; }
    const v = Rules.bigMoment(bigFactsNow());
    const say = (node, text) => { put(node, "textContent", text); put(node, "hidden", !text); };
    say(el.bigTitle, v.title); say(el.bigLine, v.line);
    say(el.bigBtn, v.action === "copy" && big.copied ? "Copied" : v.button); put(el.bigBtn.dataset, "action", v.action);
    put(el.bigBtn, "className", v.quiet ? "textbtn" : "btn primary");
    say(el.bigLink, v.action === "copy" && move.plain ? presenterLink() : v.note);   // never the ticket: this screen is being shared
    el.bigLink.classList.toggle("pop-note", !!v.noteIcon);
    say(el.bigSwap, v.swap); put(el.bigSwap.dataset, "action", v.swapAction || (v.moment === "handask" ? "no" : v.moment === "back" ? "close" : ""));
    put(el.bigSettings, "hidden", !v.settings); if (v.settings && el.bigSettings.getAttribute("href") !== v.settings) el.bigSettings.setAttribute("href", v.settings);
    put(el.bigShare, "hidden", aside || !(mode === "room" && stream));
    say(el.bigShareText, dark() ? "" : pictureLost() ? Rules.LOST_TITLE : "Your screen is still being shared");
    if (v.moment !== big.shown) {
      big.shown = el.bigCard.dataset.moment = v.moment; if (!aside) bigPictureShow(v.picture);
      el.bigWords.classList.remove("in"); void el.bigWords.offsetWidth; el.bigWords.classList.add("in");
    }
    return !aside;
  }
  // One button. With the screens already allowed this press sends the small window over, or opens it if there is none. The first time the browser asks: if the answer
  // takes too long the press is used up (Chrome keeps it about 5 s), and the guide asks for one more.
  function bigGo() {
    showError(""); big.again = false; big.held = false;
    access.check();   // looked at afresh at every press (what it finds is drawn when it answers)
    // the window is still over there with the logo: the picture just goes back in
    if (aud.kept() && bigFactsNow().whole) { aud.show(); render(); return; }
    if (byHand() || aud.byHand()) {
      if (bigFactsNow().whole) { if (aud.byHand()) aud.askFull(); else openFromPress(); }
      render(); return;
    }
    if (details) {
      if (!bigFactsNow().whole) { render(); return; }
      // a placed window that lost its place (a cable) is put there again, from this press
      if (aud.isOpen() && big.direct && !aud.showing()) aud.close();
      if (aud.isOpen() && !big.direct) aud.askFull(details.screens[targetIdx]);
      else if (!aud.isOpen()) openFromPress();
      render(); return;
    }
    if (big.pending) return;
    big.pending = true; big.asking = access.permission() !== "granted"; render();
    const p = access.request();
    hostChat.askNotify();
    p.then((r) => {
      big.pending = false; big.asking = false;
      const clicked = !navigator.userActivation || navigator.userActivation.isActive;
      if (r !== "granted") {
        if (big.hand) {}   // they chose by hand while it was asking
        else { if (r === "again") big.again = true; else if (r === "blocked") big.refused = true;
          // two presses that got nowhere: the other way, which needs no permission
          if (++big.refusals >= 2) big.hand = true; }
        if (byHand() && bigWanted() && clicked && bigFactsNow().whole) openFromPress();
        render(); return;
      }
      big.refused = false; big.refusals = 0;
      if (!bigWanted()) return;
      if (!clicked) big.again = true;
      // The Allow press is the earliest that can open the small window: with it there, Share needs nothing more (day 29).
      if (clicked && second() && !bigFactsNow().whole) big.standby = true;
      if (clicked && (bigFactsNow().whole || big.standby)) {
        const had = aud.isOpen();
        openFromPress();
        if (had && details && targetIdx >= 0) aud.askFull(details.screens[targetIdx]);
      }
      render();
    });
  }
  // Where the small window rests. `corner`: out of the way of the browser's list of screens, and of the card it was opened from.
  function audienceSpot(corner) {
    // no screen list: the middle of this page's own window
    const own = window.screen, here = [{ availLeft: own.availLeft, availTop: own.availTop, availWidth: own.availWidth, availHeight: own.availHeight, width: own.width, height: own.height }];
    const place = details ? Rules.audienceSmall(plainScreens(), curIdx(), targetIdx, window) : Rules.audienceSmall(here, 0, -1, window), t = targetIdx;
    if (corner && details) {
      const sc = details.screens[curIdx() >= 0 && curIdx() !== t ? curIdx() : details.screens.findIndex((_, k) => k !== t)] || details.screens[t];
      place.left = Math.round((sc.availLeft || 0) + (sc.availWidth || sc.width) - place.width); place.top = Math.round((sc.availTop || 0) + (sc.availHeight || sc.height) - place.height);
    }
    return place;
  }
  function bigOpen(pressed) {
    if (byHand() || aud.byHand()) {
      if (aud.isOpen()) { aud.toHand(); return true; }
      const place = audienceSpot(true), ok = aud.open(Rules.smallFeatures(place), { hand: true, place });
      refusedOpen(ok);
      return ok;
    }
    const t = details ? Rules.pickRoomScreen(plainScreens(), curIdx(), tried) : -1;
    if (aud.isOpen()) {   // there already: the screens may have changed under it
      if (t >= 0 && !big.direct) { targetIdx = t; aud.aim(details.screens[t]); if (big.autoFs && !big.held) aud.fillNow(); }
      return true;
    }
    if (t < 0) return false;
    targetIdx = t; big.offSince = 0;
    if (big.noPlace) { fsStage({ screen: details.screens[t] }).then(render, () => { big.again = true; render(); }); return true; }
    const sc = details.screens[t], place = audienceSpot(true);
    const ok = big.direct || pressed ? aud.open(Rules.audienceFeatures(sc), { screen: sc, direct: true }) : aud.open(Rules.smallFeatures(place), { screen: sc, place });
    refusedOpen(ok);
    if (ok) { try { window.focus(); } catch (_) {} }
    return ok;
  }
  // Refused from a press of theirs: said in so many words, with the one button.
  function refusedOpen(ok) { big.refusedOpen = !ok; if (ok) big.popPress = false; }
  function openFromPress() { const ok = bigOpen(true); if (!ok && big.refusedOpen) big.popPress = true; return ok; }
  // "Take it off the audience screen": only this stops, the share stays. The window stays over there with the logo; a small one is closed.
  function bigHold() {
    big.held = true; big.standby = false; store.del("gr.big");
    lap.off();   // the logo only: no line and no picture of the Mac's kept; "Put it back" is asked for anew
    if (aud.filled() || aud.showing()) aud.hide(); else aud.close();
    if (tabUp()) leaveFullscreen(); render();
  }
  // What the card's button does, and its quiet link while hidden (the step that waits).
  function bigDo(action) {
    if (action === "go") bigGo();
    else if (action === "fill") aud.askFull();   // the press is handed to the small window
    else if (action === "yes") aud.answer(true);
    else if (action === "hand") { big.hand = true; if (bigFactsNow().whole) openFromPress(); render(); }
    else if (action === "unshow") bigHold();
    else if (action === "share") shareScreen(true);
    else if (action === "copy") copyMoveLink();
    else if (action === "show") hidePress(false);
  }
  el.bigBtn.addEventListener("click", () => { const action = big.pressed || el.bigBtn.dataset.action; big.pressed = ""; bigDo(action); });
  el.bigSwap.addEventListener("click", () => {
    const a = el.bigSwap.dataset.action;
    if (a === "no") aud.answer(false); else if (a === "close") aud.close(); else if (a) bigDo(a); else big.hint = !big.hint;
    render();
  });
  el.bigLater.addEventListener("click", () => { move.later = big.ask ? big.ask.ask : 0; big.copied = false; moveTicketDrop(); render(); });
  // ---------- Carrying on in another browser (day 27). The ticket is made before the press: a browser only lets a press itself write the clipboard.
  function moveTicketMake() {
    if (!roomPage || !token || move.asking || (move.ticket && Date.now() - move.at < Rules.MOVE_FRESH_MS)) return;
    if (move.tried && Date.now() - move.tried < 5000) return;
    move.asking = true; move.tried = Date.now();
    apiPost("/" + code + "/handoff", {}, token).then((r) => { move.asking = false; if (r.status === 200 && r.body && r.body.ticket) { move.ticket = r.body.ticket; move.at = Date.now(); } }, () => { move.asking = false; });
  }
  function moveTicketDrop() {
    if (move.ticket && token) apiPost("/" + code + "/handoff", { revoke: true }, token).catch(() => {});
    move.ticket = ""; move.at = 0; move.plain = false; move.tried = 0;
  }
  function copyMoveLink() {
    const text = Rules.moveLinkFor(location.origin, code, move.ticket);
    const no = () => { move.plain = true; render(); };   // no clipboard: the plain address, and the host lets them in there
    try { navigator.clipboard.writeText(text).then(() => { big.copied = true; render(); }, no); } catch (_) { no(); }
  }
  // The other browser has this presenter's place: nothing more is shared from here.
  function movedAway() {
    const c = roomCode || code;
    move.ticket = ""; endSession("", true, true); showRoom(c, "", "moved");
  }
  el.bigStop.addEventListener("click", () => stopPresenting(""));
  function hidePress(on) {
    hideSet(on);
    const to = !on ? $("hideBtn") : el.bigCard.hidden ? el.stepBtn : el.bigBtn;
    try { to.focus({ preventScroll: true }); } catch (_) {}
  }
  $("hideBtn").addEventListener("click", () => hidePress(true));
  $("hideStop").addEventListener("click", () => stopPresenting(""));
  if (hidden) el.stage.dataset.hidden = "1";
  try {   // Chrome 128+: full screen with no press, where the computer's owner has allowed it
    navigator.permissions.query({ name: "fullscreen", allowWithoutGesture: true }).then((st) => { const load = () => { big.autoFs = st.state === "granted"; }; load(); st.onchange = load; }, () => {});
  } catch (_) {}
  // Chat beside the slides (rules.js sideMessage): a column of its own on the big screen; the slides move over, never under it.
  // While this laptop shows the Mac's own picture, the chat is in that picture: none beside it then.
  let sideLines = [];
  function sideShow(lines) { sideLines = lines; sideDraw(); }
  function sideDraw() {
    const lines = lap.showing() ? [] : sideLines;
    const had = !!el.stage.dataset.side;
    el.sideChat.textContent = "";
    lines.forEach((l) => {
      const p = document.createElement("p"), b = document.createElement("b"), t = document.createElement("span");
      b.textContent = l.name; t.textContent = l.text; p.append(b, t); el.sideChat.appendChild(p);
    });
    el.sideChat.hidden = !lines.length;
    if (lines.length) el.stage.dataset.side = "1"; else delete el.stage.dataset.side;
    if (had !== !!lines.length && !Rules.cropFull(cs.st.cur)) cropApply(true);
  }

  // The link the browser step copies: this page with the code (and nothing else), so Chrome goes straight in.
  function presenterLink() { return Rules.presenterLinkFor(location.origin, blockedCode || code || Rules.cleanCode(getCode())); }
  // The one button, by step.
  el.stepBtn.addEventListener("click", () => {
    if (dark()) { hidePress(false); return; }
    const step = blocked ? "laptop" : Rules.setupStep(setupInputs());
    if (ctl.demo && step !== "browser" && !demoStep && moveToOwnWindow("", () => { screen("ready"); })) return;   // the localhost demo behaves the same: its own window first
    if (step === "browser" || step === "laptop") { try { navigator.clipboard.writeText(presenterLink()).then(() => { copied = true; render(); }, () => {}); } catch (_) {} }
    else if (step === "allow") allowScreens();
    else if (step === "share" || step === "pshare") shareScreen();
    else if (step === "go") goBig();
    else if (step === "confirm") { asked = "yes"; render(); }
    else if (step === "live" || step === "plive") stopPresenting("");
  });
  el.stepNo.addEventListener("click", () => notThisScreen());
  // Every 5 s while video is sent: what the encoder is really doing, to the Mac's session log (nothing shown here).
  let statsTimer = 0, lastOut = null, lastOutAt = 0;
  function startStats() {
    clearInterval(statsTimer); lastOut = null; lastOutAt = 0;
    statsTimer = setInterval(() => {
      if (dv && dv.cfg) {   // the data path: counted here, from what was sent in the last 5 s
        const d = dv, now = Date.now(), secs = lastOutAt ? (now - lastOutAt) / 1000 : 5;
        sendControl(Rules.dataStatsMessage({ w: d.size.w, h: d.size.h, frames: d.frames, bytes: d.bytes, seconds: secs, bitrate: d.cfg.bitrate, backedUp: d.backedNow, encoder: d.codec, scale: Rules.scaleDown(parseInt(d.srcSize, 10), parseInt(d.srcSize.split("x")[1], 10)), cap: captureNow(d), cfgW: d.cfg.width, cfgH: d.cfg.height, latency: d.cfg.latencyMode, bitrateMode: d.cfg.bitrateMode }));
        smallCheck(d);
        d.frames = 0; d.bytes = 0; lastOutAt = now; return;
      }
      const sender = videoTx && videoTx.sender; if (!sender || !stream || !sender.getStats) return;
      sender.getStats().then((rep) => {
        let out = null; rep.forEach((r) => { if (r.type === "outbound-rtp" && r.kind === "video") out = r; });
        const now = Date.now(), msg = Rules.statsMessage(out, lastOut, lastOutAt ? (now - lastOutAt) / 1000 : 5, scaleNow(), captureNow(null));
        lastOut = out; lastOutAt = now;
        if (msg) sendControl(msg);
      }).catch(() => {});
    }, 5000);
  }
  function scaleNow() {
    const track = stream && stream.getVideoTracks()[0], st = track && track.getSettings ? track.getSettings() : {};
    return Rules.scaleDown(st.width, st.height);
  }
  function detachTrack() { trackGo++; dvStop(); stillStop(); clearInterval(statsTimer); clearInterval(tuneTimer); lastTune = ""; try { if (videoTx && videoTx.sender) videoTx.sender.replaceTrack(null).catch(() => {}); } catch (_) {} }
  function stopCapture() { lap.off(); cropStop(false); detachTrack(); try { el.roomVideo.srcObject = null; } catch (_) {} if (stream) { stream.getTracks().forEach((t) => t.stop()); stream = null; } hostTrack(null); }
  // 1080p30 (60 while the Mac asks for it) at most, 6 Mbps (9 at 60), whatever the tab's real size: the picture is scaled down, never up.
  function tune(force) {
    const sender = videoTx && videoTx.sender, track = stream && stream.getVideoTracks()[0];
    if (!sender || !track) return;
    const sent = sender.track && sender.track.getSettings ? sender.track : track, st = sent.getSettings ? sent.getSettings() : {};   // the covered picture is smaller than the captured one (hostchat.js)
    let scale = Rules.scaleDown(st.width, st.height); const fps = targetFps();
    if (standby && st.width > 0) scale = Math.max(scale, st.width / Rules.STANDBY.width);   // about 320 wide while standing by
    const sig = scale + "|" + (st.frameRate || 0) + "|" + fps + "|" + standby;
    if (!force && sig === lastTune) return;
    const p = sender.getParameters();
    if (!p.encodings || !p.encodings.length) p.encodings = [{}];
    const t = Rules.trackTune(fps, standby); p.encodings[0].maxBitrate = t.maxBitrate; p.encodings[0].maxFramerate = t.maxFramerate; p.encodings[0].scaleResolutionDownBy = scale;
    p.degradationPreference = Rules.DEGRADATION;   // under a thin link, drop frames, not pixels
    sender.setParameters(p).then(() => { lastTune = sig; }).catch(() => {});
  }

  // Waits until a data channel's send buffer is low again (or 250 ms, so a missed event never stalls it).
  function waitLow(c) {
    return new Promise((resolve) => { const t = setTimeout(resolve, 250); c.onbufferedamountlow = () => { clearTimeout(t); c.onbufferedamountlow = null; resolve(); }; });
  }

  // ---------- S16: a sharp still when the picture stops moving
  // Both roads give frames: the data path hands every captured frame to dvFrame, the track path is watched through a hidden
  // <video>. Ten times a second a 64x36 grey signature of the frame is compared with the last (Rules.stillStep); after 500 ms of
  // the same picture one full-size still (PNG, or JPEG at 0.95 over 3 MB) goes on the "still" channel. The video keeps running.
  // When the picture changes the page says `motion` on the same channel; the Mac keeps the still until then.
  function stillAllowed() {
    const track = stream && stream.getVideoTracks()[0];
    if (standby) return false;
    return Rules.stillAllowed({ macStill, presenting, channelOpen: !!(chan.still && chan.still.readyState === "open"), pathLive: !!(track && track.readyState === "live") });
  }
  function drawCanvas(w, h) {
    if (typeof OffscreenCanvas !== "undefined") return new OffscreenCanvas(w, h);
    const c = document.createElement("canvas"); c.width = w; c.height = h; return c;
  }
  function canvasBlob(c, type, quality) {
    if (c.convertToBlob) return c.convertToBlob({ type, quality });
    return new Promise((resolve) => c.toBlob(resolve, type, quality));
  }
  function stillObserve(src, w, h) {
    if (!(w > 0 && h > 0) || !stillAllowed()) return;
    const S = Rules.STILL, now = performance.now();
    if (!sf) sf = { st: Rules.stillNew(), lastAt: 0, seq: 0, small: null, ctx: null, timer: 0, video: null };
    if (now - sf.lastAt < S.SAMPLE_MS - 4) return;
    sf.lastAt = now;
    let sig = null;
    try {
      if (!sf.small) { sf.small = drawCanvas(S.RENDER_W, S.RENDER_H); sf.ctx = sf.small.getContext("2d", { willReadFrequently: true }); }
      sf.ctx.drawImage(src, 0, 0, S.RENDER_W, S.RENDER_H);
      sig = Rules.stillSignature(sf.ctx.getImageData(0, 0, S.RENDER_W, S.RENDER_H).data, S.RENDER_W, S.RENDER_H);
    } catch (_) { return; }
    if (!sig) return;
    const before = sf.st.ref, r = Rules.stillStep(sf.st, sig, now);
    sf.st = r.state;
    if (r.state.ref !== before) sf.seq++;   // the picture changed: a still still being sent is out of date
    if (r.action === "motion") stillMotion();
    else if (r.action === "capture") stillCapture(src, w, h);
  }
  // The picture changed while a still is up (or on its way): the Mac goes back to the video. The page is the one authority on this.
  function stillMotion() {
    const ch = chan.still;
    if (ch && ch.readyState === "open") { try { ch.send(JSON.stringify({ type: "motion" })); } catch (_) {} }
  }
  function stillCapture(src, w, h) {
    const size = Rules.stillSize(w, h), mine = sf, seq = ++sf.seq;
    if (!size) return;
    let big;
    try { big = drawCanvas(size.w, size.h); big.getContext("2d", { alpha: false }).drawImage(src, 0, 0, size.w, size.h); } catch (_) { return; }   // copied now: the frame closes right after
    (async () => {
      let blob = await canvasBlob(big, "image/png");
      const f = Rules.stillFormat(blob && blob.size);
      if (blob && f.mime !== "image/png") blob = await canvasBlob(big, f.mime, f.quality);
      if (!blob || sf !== mine || mine.seq !== seq) return;
      await stillSend(mine, seq, size, blob);
    })().catch(() => {});
  }
  async function stillSend(mine, seq, size, blob) {
    const ch = chan.still;
    if (!ch || ch.readyState !== "open" || blob.size > Rules.STILL.MAX_BYTES) return;
    const bytes = new Uint8Array(await blob.arrayBuffer()), live = () => sf === mine && mine.seq === seq && ch.readyState === "open";
    if (!live()) return;
    ch.bufferedAmountLowThreshold = Rules.STILL.BUFFER_LIMIT / 2;
    ch.send(JSON.stringify(Rules.stillHeader(seq, size.w, size.h, bytes.length, blob.type)));
    for (const range of Rules.chunks(bytes.length, Rules.STILL.CHUNK)) {
      while (live() && ch.bufferedAmount > Rules.STILL.BUFFER_LIMIT) await waitLow(ch);
      if (!live()) return;
      ch.send(bytes.subarray(range[0], range[1]));
    }
    mine.st = Rules.stillSent(mine.st);   // the Mac shows it until we say `motion`
    console.info("greenroom: sharp still", size.w + "x" + size.h, blob.type, Math.round(bytes.length / 1024) + " KB");
  }
  // The Mac no longer decides anything about stills (an old Mac's `stillDropped` is ignored): nothing to read on this channel.
  function onStillControl() {}
  // The track path has no frames of its own: a hidden <video> on the captured track, sampled ten times a second.
  function stillWatchTrack(track) {
    stillStop();
    if (typeof HTMLVideoElement === "undefined") return;
    const v = document.createElement("video");
    v.muted = true; v.playsInline = true; v.srcObject = new MediaStream([track]);
    v.style.cssText = "position:fixed;left:-9999px;top:0;width:2px;height:2px;opacity:0;pointer-events:none";
    document.body.appendChild(v);
    sf = { st: Rules.stillNew(), lastAt: 0, seq: 0, small: null, ctx: null, timer: 0, video: v };
    const mine = sf;
    v.play().then(() => {
      if (sf !== mine) return;
      mine.timer = setInterval(() => { if (sf === mine && v.videoWidth > 0 && v.readyState >= 2) stillObserve(v, v.videoWidth, v.videoHeight); }, Rules.STILL.SAMPLE_MS);
    }).catch(() => {});
  }
  function stillStop() {
    const x = sf; if (!x) return; sf = null;
    clearInterval(x.timer);
    if (x.video) { try { x.video.pause(); x.video.srcObject = null; x.video.remove(); } catch (_) {} }
  }

  // ---------- S17: the connection check before sharing (about 5 s over the data link, never blocks)
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  function checkReset() { chk.run++; chk.running = false; chk.done = false; chk.pings.clear(); chk.probeWait = null; el.check.hidden = true; }
  function checkRender(state, view) {
    const c = el.check;
    if (state === "hidden") { c.hidden = true; return; }
    c.hidden = false; c.dataset.state = state;
    if (state === "busy") { el.checkText.textContent = "Checking your connection…"; el.checkLine.hidden = true; el.checkAgain.hidden = true; return; }
    if (state === "failed") { el.checkText.textContent = "Could not check your connection. You can still present."; el.checkLine.hidden = true; el.checkAgain.hidden = false; return; }
    el.checkText.textContent = view.title; el.checkLine.textContent = view.line; el.checkLine.hidden = false; el.checkAgain.hidden = false;
  }
  function checkMaybe() { if (macCheck && controlOpen && scr === "ready" && !mode && !chk.done && !chk.running) runCheck(); }
  function checkAbort() { if (!chk.running) return; chk.run++; chk.running = false; if (!chk.done) checkRender("hidden"); }
  function pingOnce() {
    return new Promise((resolve) => {
      const id = ++chk.pingId, t0 = performance.now();
      const to = setTimeout(() => { chk.pings.delete(id); resolve(-1); }, Rules.CHECK.PING_TIMEOUT_MS);
      chk.pings.set(id, () => { clearTimeout(to); resolve(performance.now() - t0); });
      if (!sendControl({ type: "ping", id })) { clearTimeout(to); chk.pings.delete(id); resolve(-1); }
    });
  }
  // Filler on "probe" for PROBE_MS with a small queue; the Mac counts from the first byte to the last and answers on control.
  async function probeRun(live) {
    const C = Rules.CHECK, ch = chan.probe;
    if (!ch || ch.readyState !== "open") return null;
    const id = ++chk.probeId, filler = new Uint8Array(C.CHUNK);
    const answer = new Promise((res) => { chk.probeWait = { id, res }; setTimeout(() => { if (chk.probeWait && chk.probeWait.id === id) { chk.probeWait = null; res(null); } }, C.PROBE_MS + C.PROBE_WAIT_MS); });
    ch.bufferedAmountLowThreshold = C.FILLER_LOW;
    ch.send(JSON.stringify({ type: "probe", id }));
    const t0 = performance.now(); let sent = 0;
    while (live() && performance.now() - t0 < C.PROBE_MS && ch.readyState === "open") {
      if (ch.bufferedAmount > C.FILLER_HIGH) { await waitLow(ch); continue; }
      ch.send(filler); sent += filler.length;
    }
    const secs = performance.now() - t0, queued = ch.readyState === "open" ? ch.bufferedAmount : 0;
    if (ch.readyState === "open") ch.send(JSON.stringify({ type: "probeEnd", id }));
    const r = await answer;
    return r && r.bytes > 0 ? Rules.mbpsOf(r.bytes, r.ms) : Rules.mbpsOf(Math.max(0, sent - queued), secs);   // the Mac's count, else what left this page
  }
  // The ICE path of the selected candidate pair (host to host is the same network, anything reflected is the internet).
  async function selectedPath() {
    try {
      const rep = await pc.getStats(), byId = {}; let pair = null;
      rep.forEach((r) => { byId[r.id] = r; });
      rep.forEach((r) => { if (r.type === "transport" && r.selectedCandidatePairId && byId[r.selectedCandidatePairId]) pair = byId[r.selectedCandidatePairId]; });
      if (!pair) rep.forEach((r) => { if (r.type === "candidate-pair" && (r.selected || (r.nominated && r.state === "succeeded"))) pair = r; });
      const side = (id) => { const c = byId[id] || {}; return { type: c.candidateType, address: c.address || c.ip }; };
      return pair ? Rules.pathKind(side(pair.localCandidateId), side(pair.remoteCandidateId)) : "internet";
    } catch (_) { return "internet"; }
  }
  async function runCheck() {
    const C = Rules.CHECK, run = ++chk.run, gen = connGen;
    const live = () => chk.run === run && gen === connGen && controlOpen;
    chk.running = true; checkRender("busy");
    try {
      const rtts = [];
      for (let i = 0; i < C.PINGS && live(); i++) {
        const ms = await pingOnce(); if (ms >= 0) rtts.push(ms);
        if (i === 1 && !rtts.length) break;   // no answers: an older Mac
        await sleep(C.PING_GAP_MS);
      }
      if (!live()) return;
      if (!rtts.length) throw new Error("no answer to ping");
      const rtt = Rules.median(rtts), mbps = await probeRun(live);
      if (!live()) return;
      const path = await selectedPath();
      if (!live()) return;
      chk.done = true;
      const view = Rules.checkView(mbps, rtt, path);
      { const before = targetFps(); chkVerdict = view.verdict; if (targetFps() !== before) fpsChanged(before); }
      checkRender(view.verdict, view); sendControl(Rules.checkMessage(mbps, rtt, path));
      console.info("greenroom: connection check", view.verdict, Rules.mbpsText(mbps), Math.round(rtt) + " ms", path);
    } catch (e) {
      if (live()) { chk.done = true; checkRender("failed"); console.info("greenroom: connection check failed:", e && e.message); }
    } finally { if (chk.run === run) chk.running = false; }
  }
  el.checkAgain.addEventListener("click", () => { if (chk.running || mode || scr !== "ready") return; chk.done = false; checkMaybe(); });

  window.addEventListener("pagehide", () => { if (!ended && token) { byeNow(); } });
  // A swipe back, \u2318W or a reload ends a room's share: while a screen is shared or held the browser asks first.
  window.addEventListener("beforeunload", (e) => {
    if (!roomPage || sessionOver || ![held, stream].some((s) => s && s.getVideoTracks().some((t) => t.readyState === "live"))) return;
    e.preventDefault(); e.returnValue = "";
  });
  // An address with a code: the header alone until the code is checked (no code form flashing past on the way from the home page).
  screen(startCode() ? "hand" : "code");
  // Day 18: a phone or tablet cannot present, and is told so at once, before any code or name.
  if (!CAN_KNOCK) { blocked = true; screen("ready"); render(); }
  // Invited as a presenter (crew-signin-only.md): a signed-in visitor whose email is on a live presenter invite joins with no code and no knock. The server lets
  // them in like an allowed knock and answers with the token; the page keeps it the way it does after Allow and reloads, which resumes in this tab.
  (function offerInvite() {
    if (!window.fetch) return;
    const box = $("inviteBox"); if (!box) return;
    const sayInv = (t, bad) => { $("inviteMsg").textContent = t || ""; $("inviteMsg").className = "msg" + (bad ? " err" : ""); };
    fetch("/api/account/me", { cache: "no-store", credentials: "include" }).then((r) => (r.ok ? r.json() : null)).then((me) => {
      if (!me || !me.signedIn) return null;
      return fetch("/api/schedule/upcoming", { cache: "no-store", credentials: "include" }).then((r) => (r.ok ? r.json() : null)).then((d) => {
        const x = d && (d.items || []).find((i) => i.relation === "invited" && i.role === "presenter" && i.state === "live");
        if (!x) return;
        $("inviteLine").textContent = "You are invited to present in \u201C" + x.title + "\u201D" + (x.ownerName ? ", hosted by " + x.ownerName : "") + ".";
        box.hidden = false;
        $("inviteBtn").addEventListener("click", () => {
          busy($("inviteBtn"), true); sayInv("");
          fetch("/api/invites/" + encodeURIComponent(x.id) + "/join", { method: "POST", cache: "no-store", credentials: "include", headers: { "X-Greenroom": "1", "Content-Type": "text/plain;charset=UTF-8" }, body: "{}" })
            .then((r) => r.json().catch(() => ({})).then((j) => ({ status: r.status, body: j })))
            .then((r) => {
              if (r.status === 200 && r.body.presenterToken) {
                store.set("gr.ptoken", JSON.stringify({ code: String(r.body.presenterCode || r.body.code), token: String(r.body.presenterToken) })); store.set("gr.intab", "1"); store.del("gr.pcode");
                try { history.replaceState(null, "", location.pathname + "#" + String(r.body.presenterCode || r.body.code)); } catch (_) {}
                location.reload(); return;
              }
              busy($("inviteBtn"), false); sayInv((r.body && r.body.error) || "Couldn\u2019t join. Try again.", true);
            }).catch(() => { busy($("inviteBtn"), false); sayInv("Couldn\u2019t reach Greenroom. Check your connection.", true); });
        });
      });
    }).catch(() => { /* signed out or offline: the code form is all there is */ });
  })();
  // A valid code (the address /present/#CODE, else the one this tab remembers): never the editable form (rules.js startScreen). An own window
  // asks the host at once; a tab shows "Present on the big screen" with Start, which opens the own window.
  function knockOwn(given) {
    formChosen = false; troubleCodeNow = given; code = given;
    screen("knock");
    el.knockHead.textContent = "Checking the code\u2026"; el.knockAgain.hidden = true; el.knockCancel.hidden = true;
    el.knockMark.classList.add("pulse"); el.knockMark.classList.remove("still");
    el.knockCode.textContent = Rules.groupCode(given); el.knockName.textContent = Rules.cleanName(el.pname.value);
    const mine = attempts.next();
    Api.find(given)
      .then((r) => {
        if (!attempts.current(mine)) return;
        if (r.status === 200) useOrigin(r.origin);
        const bad = Rules.codeProblem("team", r.status, r.body);
        if (!bad) { el.knockCancel.hidden = false; showKnock("pending"); begin(given); return; }
        backToCode(bad);
      }).catch(() => { if (attempts.current(mine)) backToCode("Can\u2019t reach Greenroom. Check your connection."); });
  }
  const firstAttempt = attempts.now();
  checked.then(({ c: given, allowed, again, lost }) => {
    if (!attempts.current(firstAttempt)) return;           // the person has pressed something since: their screen stands
    if (window.RTCPeerConnection && given && !sessionOver) {
      if (roomPage) { setCodeValue(given); if (!browserBlocks(given)) { showRoom(given, "", moveTicket ? "takeover" : allowed || again ? "again" : "name"); if (lost) { code = given; token = allowed; hostAway(); } } return; }
      setCodeValue(given);
      // A reload of a presenter who was already let in: rejoin, no knock and no name asked. The tab that opened the own window never does.
      if (allowed && hereNow()) { token = allowed; if (!browserBlocks(given)) begin(given); return; }
      store.del("gr.ptoken");
      const which = Rules.startScreen({ inOwnWindow: hereNow(), hasValidCode: true, typedByUser: false, lastError: "" });
      if (browserBlocks(given)) { /* code, then the browser check: no knock from a browser that cannot present */ }
      else if (which === "start") showStart(given);
      else knockOwn(given);
    } else if (scr === "hand") screen("code"); });
  function backToCodeDemo(msg) { troubleCodeNow = "397773"; el.troubleLine.textContent = Rules.troubleLine(msg || "That code is not valid, or the host is not in Stage right now."); screen("trouble"); }
  // Localhost preview of the crop (/present/?step=live&fake=letterbox#demo-setup): the room view is fed a canvas stream that draws a
  // 1512 x 982 "laptop screen" and cycles every 4 s through a 16:9 slide letterboxed in black, a 4:3 slide pillarboxed, and a
  // desktop with a menu bar (which must NOT be cropped), with 0.5 s of black between them. Nothing is sent anywhere.
  function fakeLetterbox() {
    const W = 1512, H = 982, cv = document.createElement("canvas"); cv.width = W; cv.height = H;
    const g = cv.getContext("2d"), t0 = performance.now(), hold = /^[0-2]$/.test(new URLSearchParams(location.search).get("phase") || "") ? +new URLSearchParams(location.search).get("phase") : -1;   // &phase=0|1|2 holds one picture
    const slide = (x, y, w, h, title, hue) => {
      const bg = g.createLinearGradient(x, y, x + w, y + h); bg.addColorStop(0, "hsl(" + hue + ",70%,94%)"); bg.addColorStop(1, "hsl(" + hue + ",60%,82%)");
      g.fillStyle = bg; g.fillRect(x, y, w, h);
      g.fillStyle = "hsl(" + hue + ",55%,38%)"; g.fillRect(x, y, w * .02, h);
      g.fillStyle = "#101828"; g.font = "700 " + Math.round(h * .085) + "px system-ui, sans-serif"; g.textBaseline = "top";
      g.fillText(title, x + w * .06, y + h * .06);
      g.fillStyle = "rgba(16,24,40,.55)"; g.font = Math.round(h * .04) + "px system-ui, sans-serif";
      for (let i = 0; i < 4; i++) g.fillText("\u2022 A line of the talk, point " + (i + 1), x + w * .08, y + h * (.3 + i * .12));
      g.strokeStyle = "hsl(" + hue + ",55%,38%)"; g.lineWidth = 6; g.strokeRect(x + w * .12, y + h * .78, w * .76, h * .12);
    };
    const draw = () => {
      const t = performance.now() - t0, phase = hold >= 0 ? hold : Math.floor(t / 4000) % 3, local = hold >= 0 ? 4000 : t % 4000;
      g.fillStyle = "#000"; g.fillRect(0, 0, W, H);
      if (local < 500) return;   // the black transition
      if (phase === 0) { const h = Math.round(W * 9 / 16); slide(0, Math.round((H - h) / 2), W, h, "Letterboxed 16:9 slide", 150); }
      else if (phase === 1) { const w = Math.round(H * 4 / 3); slide(Math.round((W - w) / 2), 0, w, H, "Pillarboxed 4:3 slide", 28); }
      else {
        const bg = g.createLinearGradient(0, 0, W, H); bg.addColorStop(0, "#3a6ea5"); bg.addColorStop(.5, "#7a5aa6"); bg.addColorStop(1, "#d98b6a");
        g.fillStyle = bg; g.fillRect(0, 0, W, H);
        g.fillStyle = "rgba(240,240,245,.92)"; g.fillRect(0, 0, W, 30);
        g.fillStyle = "#111"; g.font = "600 15px system-ui, sans-serif"; g.textBaseline = "middle";
        ["\uF8FF", "Keynote", "File", "Edit", "View", "Play", "Window", "Help"].forEach((s, i) => g.fillText(s, 18 + i * 76, 16));
        g.fillStyle = "#fff"; g.fillRect(260, 140, 700, 480); g.fillStyle = "#eef0f4"; g.fillRect(260, 140, 700, 36);
        g.fillStyle = "#111"; g.font = "700 28px system-ui, sans-serif"; g.fillText("Desktop with a menu bar (no crop)", 290, 260);
        g.fillStyle = "rgba(255,255,255,.35)"; g.fillRect(W / 2 - 260, H - 78, 520, 62);
      }
    };
    draw(); setInterval(draw, 1000 / 30);
    el.roomVideo.srcObject = cv.captureStream(30); el.roomVideo.muted = true;
    try { const p = el.roomVideo.play(); if (p && p.catch) p.catch(() => {}); } catch (_) {}
    presenting = true; cropBegin();
  }

  // The test-mode button of the localhost demo (key D too): drives the same code as a real unplug (extended false, full screen kept).
  function fakeButton() {
    const b = document.createElement("button"); b.type = "button"; b.id = "fakeDisc";
    b.style.cssText = "position:fixed;left:12px;bottom:12px;z-index:60;padding:10px 14px;border-radius:10px;border:1px solid #888;background:#fff;color:#101828;font:600 14px system-ui,sans-serif;cursor:pointer";
    const sync = () => { b.textContent = fake.ext ? "Pretend the audience screen disconnected" : "Pretend the audience screen reconnected"; };
    const flip = () => { fake.ext = !fake.ext; sync(); enforceRoom(); render(); };
    b.addEventListener("click", flip); document.addEventListener("keydown", (e) => { if (e.key === "d" && !e.metaKey && !e.ctrlKey) flip(); });
    sync(); document.body.appendChild(b);
  }

  // Live truth states, for screenshots (localhost only, no network): /present/#demo-ended | #demo-lost | #demo-stale
  if (/^(localhost|127\.0\.0\.1)$/.test(location.hostname) && /^#demo-(ended|lost|stale)$/.test(location.hash)) {
    const w = location.hash.slice(6);
    if (w === "ended") sessionEnd();
    else if (w === "lost") { el.chip.hidden = true; screen("ready"); hostLostShow(true); }
    else { el.pname.value = "Priya"; staleShow(); }
    return;
  }
  // Preview of the set-up steps (localhost only, no network): /present/?step=<name>#demo-setup. Never active on a real address.
  { const q = new URLSearchParams(location.search);
    if (/^(localhost|127\.0\.0\.1)$/.test(location.hostname) && location.hash === "#demo-setup") {
      // ?step=<name> shows one screen with fixed words; no step (or ?step=auto) walks the REAL steps with this browser's real state
      // (screens, permission, window share, full screen), with no code, no network and nothing sent to a Mac.
      const st = q.get("step") || "auto";
      if (st === "start") { setCodeValue("397773"); el.chip.hidden = true; showStart("397773"); if (q.get("noname") === "1") { el.startName.value = ""; el.startBtn.click(); } return; }   // the tab with a valid code (localhost only; screenshots in .context/codeagain/)
      if (st === "trouble") { code = "397773"; el.chip.hidden = true; backToCodeDemo(q.get("msg")); return; }
      if (st === "ownwindow") {   // the original tab's screen, for screenshots (localhost only); &live=1 shows it while the own window is live
        el.chip.hidden = true; screen("ownwin");
        if (q.get("live") === "1") { own.demo = true; own.seenLive = true; own.st = Rules.controlsState({ live: true, roomState: q.get("room") === "left" ? "left" : "ok", conn: "ok", step: "live", controlsOpen: q.get("ctl") === "1" }); if (q.get("stopped") === "1") { own.st = Rules.controlsState({ live: false }); own.stoppedAt = Date.now(); } }
        ownTabDraw(); return;
      }
      if (q.get("bar")) { bar.force = q.get("bar") === "alert" ? "alert" : "1"; bar.fakeOpen = bar.force === "alert" || q.get("ctl") === "0" ? false : true; }
      stopped = q.get("stopped") === "1"; if (q.get("platform")) PLATFORM = q.get("platform");
      // The Projector, for screenshots: ?projector=1|0 (&reason=noDisplay, &back=1, &quiet=1). Pins what the Mac's `caps` would say.
      if (q.get("projector") !== null) { pdb = Rules.debounceCaps(null, { projector: q.get("projector") === "1", reason: q.get("reason") || "" }, Date.now()); capsKnown = true; }
      if (q.get("mode") === "share" || q.get("mode") === "room") { mdb = Rules.modeEvent(Rules.modeStart(), { kind: "caps", mode: q.get("mode"), seq: 1 }); capsKnown = true; }   // S29: pins the Mac's mode for screenshots
      if (q.get("role") === "onair" || q.get("role") === "standby") demoRole = q.get("role");   // ?role=onair|standby (with projector=1): pins the role badge
      if (q.get("back") === "1") backUntil = Date.now() + 36e5;
      if (q.get("quiet") === "1") trackQuiet = true;
      if (q.get("fake") === "letterbox" || bar.force) { fake = { fs: true, ext: true }; fakeLetterbox(); wasLive = true; mode = "room"; document.body.classList.add("fakeroom"); fakeButton(); }
      if (st === "auto") { ctl.demo = true; controlOpen = true; ended = true; setPill("live", "Test mode: nothing is sent"); } else if (!fake) demoStep = st;
      if (st !== "auto") {   // a pinned step never moves on by itself: say so, and offer the real check
        const pv = document.createElement("p"); pv.className = "preview";
        pv.append("Preview of one step: it won\u2019t move on."); const a = document.createElement("a"); a.href = "/present/#demo-setup"; a.textContent = "Run the real check"; pv.appendChild(a);
        document.body.appendChild(pv);
      }
      el.chip.hidden = true; screen("ready"); return;
    } }
  if (!window.RTCPeerConnection) { busy(el.codeBtn, true); codeMsg("This browser cannot present. Try Ulaa, Chrome or Edge.", true); }
  }
})();
