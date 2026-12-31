// Greenroom co-host page (docs/specs/stage-cohost.md). The page holds no truth of its own: the Mac publishes one complete snapshot
// (C7.5), every press is an action with an id the Mac acknowledges (C7.4), and the page shows pending -> done or the error.
// Two interfaces, one per role, built from the same data and actions (crew-v2): the OPERATOR opens on Stage (Stage, Questions, Feedback, Messages, Crew; the
// record split-button in the top bar; a floating preview off the Stage page) and the MODERATOR on its own Overview (Questions, Feedback, Messages, Crew; no
// picture, no recording controls). The shell folds by width: a sidebar, an icon rail (tablet), a tab bar (phone). Questions go through questionAct().
"use strict";
(function () {
  // The server a code lives on (production first, then development) comes from shared/api.js, loaded here with a fresh ?t=.
  if (window.GreenroomApi) return main();
  var s = document.createElement("script"); s.src = "/shared/api.js?t=" + Date.now(); s.onload = main;
  s.onerror = function () { var a = document.getElementById("app"); if (a) a.innerHTML = '<p id="boot-msg">Couldn\u2019t load the page. Check your connection and reload.</p>'; };
  document.body.appendChild(s);
  function main() {
  const R = window.CohostRules;
  const Api = window.GreenroomApi;
  // Production unless the code is only known to development (shared/api.js); set before any call with a code.
  let API = Api.DEFAULT;
  Array.prototype.forEach.call(document.querySelectorAll("[data-site-host]"), function (el) { el.textContent = Api.siteHost(Api.SITE); });
  let BASE = API + "/api/cohost";
  const useOrigin = (o) => { API = o; BASE = o + "/api/cohost"; };
  const $ = (id) => document.getElementById(id);
  const enc = encodeURIComponent;
  const store = { get(k) { try { return sessionStorage.getItem(k); } catch (_) { return null; } }, set(k, v) { try { sessionStorage.setItem(k, v); } catch (_) {} }, del(k) { try { sessionStorage.removeItem(k); } catch (_) {} } };
  const esc = (s) => String(s == null ? "" : s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  const ARM_MS = 3000;
  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const SAVED = "gr.cohost";

  // ---------- state
  let code = null, token = null, myId = null, inviteId = null, sessionId = null;   // inviteId: the invite this crew seat came from (a restarted server is rejoined through it)
  let state = null, rev = 0, offset = 0, cohosts = [];
  let levels = { microphone: 0, macSound: 0, phoneMic: 0 }, levelsAt = 0;
  let previewN = 0, previewAt = 0, previewBusy = false, previewAgain = false;
  let lastAck = 0, attempt = 0, streamGen = 0, knockGen = 0;
  let es = null, esOpen = false, pollTimer = 0, reopenTimer = 0, dead = false;
  let qSel = null, qEditOrig = "", qEdit = null, qEditDraft = "", noteDraft = "", connState = "connecting", sheet = null, sheetFrom = null, apOpen = false, apFrom = null, apAllowing = false, wakeLock = null, demo = null, tileSeen = {};
  let joinRole = null, builtRole = null, ownerOpen = false, ownerLib = null;
  let dm = R.dmStore(), dmPeer = null, dmDrafts = {}, nEdit = null, nEditDraft = "", nUndo = null, stickNext = false;
  let layout = null, page = null, stageTab = "show", recMenu = false, sideOpen = false, rxOpen = null, pipHidden = false, pipMini = window.innerWidth < 1360, pipPos = null, qnDraft = "", titleEdit = null, titleDraft = "", titleLocal = null, rx = { enabled: true, emoji: R.AUDIENCE_DEFAULT.slice(), recent: {}, total: {} }, slotPick = null, qMode = "top", qPile = "open", qReply = null, qDraft = "", qAddDraft = "", qUndo = null, qOpen = new Set(), armed = null, shownConsole = false;
  // Two people at once: who put the question and the join card on screen, the last things anyone did, who is editing, a note about a clash.
  let slotInfo = { question: null, joinCard: null, activity: [] }, presence = {}, qConflict = null, lastPress = null, editBeat = 0, editBeatId = null;
  const pending = new Map();                // action id -> {key, type, timer, args, ack}  (ack: Rules.ackStart..., see K6.1)
  const unanswered = new Map();             // presses that must not happen twice and got no answer (Rules.pressId)
  // Crew data (docs/specs/crew-catalyst-sync.md): records from the server, the outbox of unsent notes/messages, and whether the Mac is there.
  let recs = R.recStore(), outbox = [], macState = null, lastCatch = 0, liveVals = {};
  const inflight = new Set();
  // Room state from the server (live-truth.md): host live or lost, recording off/on/paused, how many takes. null until the first `room` event (an older server never sends one).
  let room = null;
  const macUp = () => R.macOnline(macState);
  const rolling = () => R.canStartSection(room, R.recordWords(state).on && macUp());
  const recMsNow = () => { const x = room ? R.roomClockMs(room, Date.now()) : null; return x !== null ? x : R.recordMs(state, offset, Date.now()); };
  const macDown = () => !macUp();
  // A section may be asked for before recording too: it is queued (sections.md SC26).
  const sectionOpen = () => R.canQueueSection(room, macUp());
  let toastTimer = 0;

  // ---------- screens
  function screen(name) {
    for (const id of ["crewScreen", "knockScreen", "endScreen", "signinScreen", "connectScreen", "console"]) $(id).hidden = id !== name;
    $("chip").hidden = name !== "console" && name !== "connectScreen";
    if (name !== "console") bodyMode(null); else document.body.classList.add("con");
    const h = { crewScreen: "crewHead", knockScreen: "knockHead", endScreen: "endHead", signinScreen: "signinHead" }[name];
    if (h) { const e = $(h); if (e) e.focus({ preventScroll: true }); }
  }
  // The chip says "Reconnecting…" only after 3 s disconnected (R.chipShows); until then the page looks connected. Never connected yet: shown at once.
  let discAt = 0, chipTimer = 0;
  const connShown = () => (connState === "connecting" && shownConsole && !R.chipShows(discAt, Date.now())) ? "live" : connState;
  function setConn(s, text) {
    connState = s;
    if (s === "live") { discAt = 0; clearTimeout(chipTimer); chipTimer = 0; } else if (!discAt) discAt = Date.now();
    if (s === "connecting" && shownConsole && !chipTimer) chipTimer = setTimeout(() => { chipTimer = 0; if (connState === "connecting") setConn(connState, text); }, Math.max(0, R.CHIP_GRACE_MS - (Date.now() - discAt)) + 20);
    const shown = connShown();
    document.querySelectorAll("[data-conn]").forEach((e) => { e.setAttribute("data-conn", shown); });
    $("chip").dataset.state = shown; $("chip").title = text || (shown === "live" ? "Connected" : shown === "problem" ? "Can’t reach the Mac’s server" : "Reconnecting…");
    $("chipText").textContent = text || (shown === "live" ? "Connected" : shown === "problem" ? "Can’t reach the Mac’s server" : "Reconnecting…");
    if (typeof shownConsole !== "undefined" && shownConsole && state && layout) update();
  }
  function toast(text, isErr) {
    const t = $("toast"); t.textContent = text; t.className = "toast" + (isErr ? " err" : ""); t.hidden = false;
    clearTimeout(toastTimer); toastTimer = setTimeout(() => { t.hidden = true; }, isErr ? 7000 : 2500);
  }
  // A room: nothing asked over the page stays on top of the screen that says it is over.
  function closeAsked() {
    closeConfirm(); closeSheet(); closeAP();
    const w = $("inviteW"); if (w) w.remove();
    $("sheet").hidden = true; $("main").inert = false; recMenu = false; rxOpen = null;
  }
  function endScreen(title, text, retry, link) {
    dead = true; stopAll();
    if (inRoom()) closeAsked();
    $("endHead").textContent = title; $("endText").textContent = text; $("endAgain").hidden = !retry;
    { const l = $("endLink"); if (l) { l.hidden = !link; if (link) { l.href = link.href; l.textContent = link.text; } } }
    shownConsole = false; screen("endScreen");
  }

  // The session is over (a `room` with ended, a 410 on any call): the ended screen at once, who ended it, a way to the saved session. Nothing reconnects after it.
  function sessionOver(body) {
    const es0 = $("endScreen"); if (dead && es0 && !es0.hidden) return;
    const v = R.endedView(body);
    // Somebody else's room is not in this person's own list: it is under "Shared with me".
    const helper = inRoom() && !ownerMe() && !(saved() || {}).owner;
    forget(); room = null;
    endScreen(v.title, v.text, false, helper ? { href: "/app/shared/", text: "Open shared with me" } : { href: v.link, text: v.linkText });
  }

  // ---------- talking to the server
  async function call(method, path, body, o) {
    const sep = path.indexOf("?") >= 0 ? "&" : "?";
    const url = BASE + path + (o && o.noToken ? "" : sep + "t=" + enc(token || ""));
    try {
      const init = { method, cache: "no-store" };
      if (body !== undefined) { init.headers = { "Content-Type": "text/plain;charset=UTF-8" }; init.body = o && o.raw ? body : JSON.stringify(body); }
      const r = await fetch(url, init);
      let j = null; try { j = await r.json(); } catch (_) {}
      if (j && j.error === "host_update_required") { endScreen("Session unavailable", j.message, false); }
      return { ok: r.ok, status: r.status, body: j };
    } catch (_) { return { ok: false, status: 0, body: null }; }
  }

  // Every crew call goes through here: the real server, or the pretend one in demo mode (cohost/demo.js answers the same paths).
  const api = (method, path, body, o) => (demo && demo.call ? demo.call(method, path, body) : call(method, path, body, o));

  // ---------- joining: by invite, signed in (the crew gate below); a seat is kept here in sessionStorage
  function saved() { try { return JSON.parse(store.get(SAVED) || "null"); } catch (_) { return null; } }
  function persist() { store.set(SAVED, JSON.stringify(Object.assign({ code, token, id: myId, role: joinRole }, inviteId ? { inv: inviteId } : {}, sessionId ? { sid: sessionId } : {}, ownerOpen ? { owner: true, lib: ownerLib } : {}, roomWords ? { room: 1 } : {}))); }
  function forget() { code = token = myId = inviteId = sessionId = null; ownerOpen = false; store.del(SAVED); }

  // A Greenroom Rooms room (the invite said so, or the Mac's snapshot does): the page's fixed words become a room's.
  let roomWords = false;
  // Every change for a room hangs on this: the Mac's snapshot once it is here, the invite before that.
  const inRoom = () => (state ? !!state.room : roomWords);
  // This browser has helped in a room: with nothing listed, the gate cannot tell which app it is for, so its words are neutral.
  const ROOM_SEEN = "gr.cohost.room";
  const roomSeen = (set) => { try { if (set === false) localStorage.removeItem(ROOM_SEEN); else if (set) localStorage.setItem(ROOM_SEEN, "1"); return roomWords || !!localStorage.getItem(ROOM_SEEN); } catch (_) { return roomWords; } };
  const pageName = (id, label) => (id === "stage" && inRoom() ? "Room" : label);
  const noteKind = () => (inRoom() ? "feedback" : "note");
  function useRoomWords() {
    roomSeen(true);
    if (roomWords) return;
    roomWords = true;
    const sc = document.createElement("script"); sc.src = "/shared/room-words.js?t=" + Date.now();
    sc.onload = () => { window.RoomWords.use(document); };
    document.body.appendChild(sc);
  }
  if ((saved() || {}).room) useRoomWords();

  // Demo mode (localhost /cohost/#demo only): a fake Mac in cohost/demo.js feeds the page and answers its actions. Never loaded elsewhere.
  function startDemo() {
    const sc = document.createElement("script"); sc.src = "/cohost/demo.js?t=" + Date.now();
    sc.onerror = () => { showGate(); };
    sc.onload = () => {
      demo = window.CohostDemo; joinRole = demo.role; code = "205236"; token = "demo"; myId = "me"; dead = false; shownConsole = false; state = null; rev = 0;
      setConn("live");
      outboxLoad(); recs = R.recStore(); macState = null;
      const hk = { onPing() {}, onRoom, onState, onCohosts, onLevels, onPreview, onAck, onDm, onRecord, onMac, onReactions, toast };
      for (const k of Object.keys(hk)) { if (k === "toast") continue; const f = hk[k]; hk[k] = (...a) => { lastEvt = Date.now(); return f(...a); }; }
      lastEvt = Date.now(); watchdogStart();
      demo.start(hk);
      if (INV_DEMO && !/nodialog/.test(location.hash)) setTimeout(() => openInvite(INV_DEMO === "presenter" ? "presenter" : undefined), 600);
      setTimeout(() => { catchUp(); flushOutbox(); }, 0);
    };
    document.body.appendChild(sc);
  }
  function boot() {
    if (R.demoMode(location.hostname, location.hash)) return startDemo();
    { const lib = R.consoleLink(location.hash); if (lib) return openOwnerConsole(lib); }
    const s = saved();
    // A saved place (an invite join made it) resumes. A code in the address means nothing any more (crew-signin-only.md): an old link or QR lands on the gate.
    if (s && s.token && R.isCode(s.code)) { code = s.code; token = s.token; myId = s.id; joinRole = s.role || null; inviteId = s.inv || null; sessionId = s.sid || null; screen("connectScreen"); Api.originFor(s.code).then((o) => { useOrigin(o); watchKnock(true); }); }
    else { forget(); showGate(); }
  }
  // L11: /cohost/#console=<library session id> from the web app's "Open console". The signed-in account is the session's owner (the server checks that against
  // the live session's row): no code, no knock. Every tab of the owner is the same seat; a reload opens the console again with the saved place.
  async function openOwnerConsole(libId) {
    screen("connectScreen"); setConn("connecting", "Opening your console…");
    const saved0 = saved();
    if (saved0 && saved0.owner && saved0.token && saved0.lib === libId && R.isCode(saved0.code)) {
      code = saved0.code; token = saved0.token; myId = saved0.id; joinRole = "operator"; ownerOpen = true; ownerLib = libId;
      useOrigin(await Api.originFor(code));
      const k = await call("GET", "/" + code + "/knock");
      if (k.ok && k.body && k.body.state === "allowed") return watchKnock(true);
      forget();   // removed on the Mac, or the room is gone: opening the console again asks the server afresh (it says so if the Mac turned it off)
    }
    let r = { ok: false, status: 0, body: null };
    try {
      const x = await fetch("/api/library/sessions/" + libId + "/console", { method: "POST", cache: "no-store", credentials: "include", headers: { "X-Greenroom": "1", "Content-Type": "text/plain;charset=UTF-8" }, body: "{}" });
      let j = null; try { j = await x.json(); } catch (_) {}
      r = { ok: x.ok, status: x.status, body: j };
    } catch (_) { /* r stays a failure */ }
    if (!r.ok || !r.body || !r.body.cohostToken) return endScreen("Couldn\u2019t open the console", R.consoleRefusal(r.status, r.body), false);
    code = String(r.body.code); token = r.body.cohostToken; myId = r.body.id;
    // S33: not the owner (an invited operator, or who planned it): an ordinary crew seat, held by their invite.
    if (r.body.owner) { joinRole = "operator"; ownerOpen = true; ownerLib = libId; }
    else { joinRole = r.body.role || null; ownerOpen = false; ownerLib = null; inviteId = r.body.invite ? String(r.body.invite) : null; sessionId = String(r.body.session || libId); knownSigned = true; }
    persist();
    useOrigin(await Api.originFor(code));
    if (r.body.notice) toast(r.body.notice);
    enter();
  }
  // The owner's seat token stopped working (a server restart forgets the room's crew; the Mac opens the room again): ask the library for a fresh seat,
  // as a reload would. If the Mac really turned control from the web off, that answer says so. At most once a minute, so a real refusal never loops.
  let lastReseat = 0;
  function ownerReseat() {
    const lib = ownerLib;
    if (!lib || Date.now() - lastReseat < 60000) { const o = R.byeMessage("removed", true); forget(); return endScreen(o.title, o.text, false); }
    lastReseat = Date.now(); streamGen++; forget();
    return openOwnerConsole(lib);
  }
  function restart() { showGate(); }
  function busy(b, on) { b.disabled = on; if (on) b.setAttribute("aria-busy", "true"); else b.removeAttribute("aria-busy"); }

  // ---------- the crew gate (docs/specs/crew-invites.md, crew-signin-only.md): the crew joins by invite, signed in. No code, no name, no knock.
  // Signed out: sign in. Signed in: the invites that are live (Join), then the ones still to come with a countdown; none: "Ask the host to add <email>".
  // localhost only: /cohost/#gate=out|none|live|soon draws those states with made-up answers.
  const GATE_DEMO = (location.hostname === "localhost" || location.hostname === "127.0.0.1") && /^#gate=(out|none|live|soon)$/.test(location.hash || "") ? location.hash.slice(6) : "";
  const GATE_POLL_MS = 15000;
  let gateGen = 0, gateTimer = 0, gateTick = 0, gateWatch = false;   // gateWatch: the invite list is on screen, so a "plans" change redraws it
  function gateSay(t, bad) { $("crewMsg").textContent = t || ""; $("crewMsg").className = "msg" + (bad ? " err" : ""); }
  function gateShow(o) {
    $("crewHead").textContent = o.head; $("crewLede").textContent = o.lede || "";
    $("crewSignin").hidden = !o.signin; $("crewList").hidden = !(o.items && o.items.length); $("crewAsk").hidden = !o.ask;
    $("crewPresent").hidden = !o.present; $("crewOther").hidden = !o.other;
    if (o.ask) $("crewEmail").textContent = o.ask;
    screen("crewScreen");
  }
  async function gateWho() {
    if (GATE_DEMO) return GATE_DEMO === "out" ? { signedIn: false } : { signedIn: true, email: "maya@zoho.com", name: "Maya" };
    const Si = await loadSignin();
    return Si.me();
  }
  async function gateInvites() {
    const now = Date.now();
    if (GATE_DEMO === "live") return { status: 200, body: { invitedTo: [{ id: "1", title: "Optics, week 3", plannedAt: now - 600000, ownerName: "Ada Lovelace", role: "operator", state: "live", inviteState: "pending" }] } };
    if (GATE_DEMO === "soon") return { status: 200, body: { invitedTo: [{ id: "2", title: "Optics, week 4", plannedAt: now + 26 * 3600000, ownerName: "Ada Lovelace", role: "moderator", state: "scheduled", inviteState: "pending" }, { id: "3", title: "Open house", plannedAt: now + 3 * 86400000, ownerName: "Raj Patel", role: "operator", state: "scheduled", inviteState: "pending" }] } };
    if (GATE_DEMO === "none") return { status: 200, body: { invitedTo: [] } };
    const r = await (await loadSignin()).api("/api/schedule/upcoming");
    return r.status === 200 && r.body && Array.isArray(r.body.items) ? { status: 200, body: { invitedTo: r.body.items.filter((i) => i.relation === "invited") } } : { status: r.status || 0, body: {} };
  }
  async function showGate(msg) {
    const gen = ++gateGen; clearTimeout(gateTimer); clearInterval(gateTick); dead = false; gateWatch = false;
    gateShow({ head: "Join the crew", lede: "Checking your account\u2026" }); gateSay(msg || "", !!msg);
    if (!GATE_DEMO && API !== location.origin) { gateShow({ head: "Join the crew", lede: "Crew join by invite, signed in on Greenroom\u2019s own address.", other: true }); $("crewOtherLink").href = API + "/cohost/"; return; }
    let me, Si;
    try { Si = GATE_DEMO ? null : await loadSignin(); me = await gateWho(); } catch (_) { if (gen === gateGen) { gateShow({ head: "Join the crew", lede: "Couldn\u2019t reach Greenroom. Check your connection." }); gateSay("", false); gateTimer = setTimeout(() => showGate(), GATE_POLL_MS); } return; }
    if (gen !== gateGen) return;
    if (!me || !me.signedIn) {
      gateShow({ head: roomSeen() ? "Sign in to help" : "Sign in to join the crew", lede: "Operators and moderators join by invite. Sign in with the email address the host invited.", signin: true });
      if (GATE_DEMO) { $("crewSignin").hidden = false; $("crewSignin").innerHTML = ""; return; }
      $("crewSignin").innerHTML = ""; gateSay("Loading sign-in\u2026");
      try { await Si.mount("crewSignin", "/cohost/"); gateSay(msg || "", !!msg); } catch (_) { gateSay("Couldn\u2019t load the sign-in form. Check your connection.", true); }
      return;
    }
    try { if (!window.PlanCountdown) await loadScript("/shared/countdown.js"); } catch (_) { /* the words just stay empty */ }
    const r = await gateInvites();
    if (gen !== gateGen) return;
    if (r.status !== 200) { gateShow({ head: "Join the crew", lede: "Couldn\u2019t reach Greenroom. Check your connection." }); gateTimer = setTimeout(() => showGate(), GATE_POLL_MS); return; }
    const mine = R.crewInvites((r.body && r.body.invitedTo) || []);
    const email = me.email || "your email";
    if (!mine.live.length && !mine.soon.length) {
      const neutral = roomSeen();
      if (neutral) document.title = "Greenroom";
      gateShow({ head: neutral ? "Nobody has asked you to help yet" : "You are not on a crew yet", lede: neutral ? "Ask the host to invite your email as an Operator or a Moderator. Then come back to this page." : "Ask the host to add your email to their session as an operator or a moderator. Then come back to this page.", ask: email, present: mine.presenter });
      gateWatch = true; watchPlans();   // an invite added live shows up by itself (the change feed)
      return;
    }
    // A listed room says it is one. All rooms: a room's words. None: as ever. Both: words that fit either.
    const all = mine.live.concat(mine.soon), rooms = all.filter((x) => x.room).length, on = mine.live.length;
    if (rooms === all.length) useRoomWords(); else if (!rooms) roomSeen(false);
    const said = rooms === all.length ? { head: on ? "Help in a room" : "You are invited", lede: on ? (all.length === 1 ? "This room is open." : "These rooms are open.") : "The Join button appears when the host opens the room." }
      : rooms ? { head: "You are invited", lede: on ? "Press Join on the one you are helping with." : "The Join button appears when the host is ready." }
      : { head: on ? "Join the crew" : "You are invited", lede: on ? "These sessions are live." : "The Join button appears when the host starts the session." };
    gateShow({ head: said.head, lede: "Signed in as " + email + ". " + said.lede, items: all, present: mine.presenter });
    drawGateList(mine.live.concat(mine.soon));
    gateTick = setInterval(() => { for (const n of document.querySelectorAll("#crewList .cd[data-at]")) n.textContent = window.PlanCountdown.short(Number(n.dataset.at), Date.now(), n.dataset.state); }, 30000);
    gateWatch = true; watchPlans();
  }
  function drawGateList(items) {
    const ul = $("crewList"); ul.replaceChildren();
    const C = window.PlanCountdown;
    for (const x of items) {
      const li = document.createElement("li"); li.className = "crewitem" + (x.state === "live" ? " live" : "");
      const t = document.createElement("div"); t.className = "ci-main";
      const b = document.createElement("b"); b.textContent = x.title; t.append(b);
      const w = document.createElement("span"); w.className = "ci-when";
      const cd = document.createElement("i"); cd.className = "cd"; cd.dataset.at = String(x.plannedAt); cd.dataset.state = x.state; cd.textContent = C ? C.short(x.plannedAt, Date.now(), x.state) : "";
      w.append(cd); if (C && x.state !== "live") w.append(document.createTextNode(" \u00B7 " + C.absolute(x.plannedAt))); t.append(w);
      const who = document.createElement("span"); who.className = "ci-who"; who.textContent = R.roleName(x.role) + (x.ownerName ? ", hosted by " + x.ownerName : ""); t.append(who);
      li.append(t);
      if (x.state === "live") { const j = document.createElement("button"); j.type = "button"; j.className = "btn primary small"; j.textContent = "Join"; j.addEventListener("click", () => joinInvite(x, j)); li.append(j); }
      ul.append(li);
    }
  }
  async function joinInvite(x, btn) {
    busy(btn, true); gateSay("");
    const r = GATE_DEMO ? { status: 0, body: {} } : await (await loadSignin()).api("/api/invites/" + enc(x.id) + "/join", "POST", {});
    busy(btn, false);
    if (r.status === 200 && r.body && r.body.cohostToken) {
      code = String(r.body.code); token = r.body.cohostToken; myId = r.body.id; joinRole = r.body.role || null; inviteId = String(x.id); sessionId = String(r.body.session || x.session || "") || null;
      knownSigned = typeof r.body.signedIn === "boolean" ? r.body.signedIn : true; if (x.room) useRoomWords(); persist();
      clearTimeout(gateTimer); clearInterval(gateTick); gateGen++; gateWatch = false;
      useOrigin(await Api.originFor(code));
      if (r.body.notice) toast(r.body.notice);
      return enter();
    }
    if (r.status === 200 && r.body && r.body.presenterToken) { location.href = "/present/"; return; }   // a presenter invite does not belong here
    if (r.body && r.body.error === "host_update_required") return gateSay(r.body.message, true);
    if (r.status === 401) return showGate();
    gateSay((r.body && r.body.error) || "Couldn\u2019t join. Try again.", true);
  }
  $("crewCopy").addEventListener("click", async () => {
    const t = $("crewEmail").textContent;
    try { await navigator.clipboard.writeText(t); gateSay("Copied. Send it to the host."); } catch (_) { gateSay("Select the address and copy it.", true); }
  });

  async function watchKnock(resume) {
    const gen = ++knockGen;
    for (;;) {
      const r = await call("GET", "/" + code + "/knock");
      if (gen !== knockGen) return;
      // Resuming a saved place whose session is gone: start over at the join screen (with the link's code, if any), not a dead end.
      if (r.status === 410 && r.body && r.body.ended) return sessionOver(r.body);
      if (r.status === 404 && resume && ownerOpen) { forget(); return endScreen("The session ended", "This session is not live any more. Open the console again from your Sessions list if it is.", false); }
      if (r.status === 404 && resume) { forget(); return restart(); }
      if (r.status === 404) return endScreen("The session ended", "The host closed this session.", false);
      if (r.status === 403 && ownerOpen) return ownerReseat();
      if (r.status === 403) { forget(); return resume ? restart() : endScreen("You are no longer on the list", "Ask the host to invite you again.", false); }
      const st = r.ok && r.body && r.body.state;
      if (st === "allowed") {
        if (r.body.role) { joinRole = r.body.role; persist(); }
        if (typeof r.body.signedIn === "boolean") knownSigned = r.body.signedIn;
        if (resume) call("POST", "/join", { code, cohostToken: token }, { noToken: true });   // tells the Mac we are back; failure is harmless
        return enter();
      }
      if (st === "declined") { forget(); return endScreen("The host said no", "You were not let in. If that was a mistake, ask them and try again.", true); }
      if (st === "expired") { forget(); return endScreen("No answer yet", "The host did not answer in time. Try again.", true); }
      if (resume && st === "pending") { $("knockName").textContent = ""; screen("knockScreen"); resume = false; }
      await sleep(2000);
      if (gen !== knockGen) return;
    }
  }

  // ---------- the live connection: SSE with a polling fallback and a backed-off reopen
  // ---------- the watchdog: the server pings every 20 s; no event of any kind for 45 s means the stream is dead without telling us
  let lastEvt = Date.now(), lastTick = Date.now(), wdTimer = 0;
  function liveness(why, o) {
    if (dead || !code || vanished || !shownConsole && !es && !demo) return;
    const act = R.liveness({ lastEventAt: lastEvt, now: Date.now(), force: !!(o && o.force), woke: !!(o && o.woke), limit: o && o.limit });
    if (act !== "reopen") return;
    lastEvt = Date.now();
    if (demo) { setConn("connecting", "Reconnecting…"); setTimeout(() => { if (demo.reconnect) demo.reconnect(); setConn("live"); catchUp(); flushOutbox(); }, 600); return; }
    closeStream(); attempt = 0; setConn("connecting", "Reconnecting…");
    openStream();
    poll(streamGen);   // state (rev) now, without waiting for the new stream's first event
  }
  function watchdogStart() {
    clearInterval(wdTimer);
    wdTimer = setInterval(() => { const n = Date.now(), woke = R.wakeJump(lastTick, n, 5000); lastTick = n; liveness("tick", { woke }); }, 5000);
  }
  document.addEventListener("visibilitychange", () => { if (!document.hidden) { liveness("visible"); if (previewN) loadPreview(); } });
  window.addEventListener("online", () => liveness("online", { force: true }));
  window.addEventListener("pageshow", (ev) => { if (ev.persisted) liveness("pageshow", { force: true }); });
  // An action went through but nothing came back: check the stream (a shorter limit than the watchdog's)
  const checkAfterPost = () => setTimeout(() => liveness("post", { limit: R.PING_MS + 5000 }), R.ACK_WAIT_MS);
  function enter() { dead = false; shownConsole = false; state = null; rev = 0; lastAck = 0; attempt = 0; recs = R.recStore(); liveVals = {}; macState = null; outboxLoad(); screen("connectScreen"); setConn("connecting", "Connecting…"); openStream(); }
  function stopAll() { streamGen++; knockGen++; closeStream(); clearInterval(pollTimer); pollTimer = 0; clearTimeout(reopenTimer); for (const p of pending.values()) clearTimeout(p.timer); pending.clear(); }
  function closeStream() { if (es) { es.onopen = es.onerror = null; es.close(); es = null; } esOpen = false; }

  function openStream() {
    closeStream(); clearTimeout(reopenTimer); lastEvt = Date.now(); watchdogStart();
    const gen = ++streamGen;
    if (typeof EventSource !== "undefined") {
      es = new EventSource(BASE + "/" + code + "/stream?t=" + enc(token) + "&after=" + lastAck);
      es.onopen = () => { if (gen !== streamGen) return; lastEvt = Date.now(); esOpen = true; attempt = 0; setConn("live"); catchUp(); flushOutbox(); };
      es.onerror = () => {
        if (gen !== streamGen) return;
        esOpen = false; closeStream(); setConn("connecting");
        reopenTimer = setTimeout(() => { if (gen === streamGen && !dead) openStream(); }, R.backoff(attempt++, Math.random()));
      };
      const on = (name, fn) => es.addEventListener(name, (ev) => { if (gen !== streamGen) return; lastEvt = Date.now(); let m; try { m = JSON.parse(ev.data); } catch (_) { return; } fn(m); });
      on("ping", () => {}); on("room", onRoom); on("state", (m) => onState(m.rev, m.state)); on("preview", (m) => onPreview(m.n)); on("cohosts", (m) => onCohosts(m.cohosts));
      on("dm", onDm); on("question", onQuestion); on("slot", onSlot); on("presence", onPresence); on("title", onTitle); on("reactions", onReactions); on("reactionSet", onReactionSet); on("record", (m) => onRecord(m && m.record)); on("live", (m) => m && onLive(m.key, m.value, m.at)); on("mac", onMac); on("invites", () => loadPlanInvites(true)); on("levels", (m) => onLevels(m.levels)); on("ack", onAck); on("bye", (m) => { const b = R.byeMessage(m && m.reason, ownerMe()); endScreen(b.title, b.text, false); });
    }
    clearInterval(pollTimer);
    pollTimer = setInterval(() => { if (gen === streamGen && !esOpen) poll(gen); }, 1000);
    if (typeof EventSource === "undefined") poll(gen);
  }
  // The service forgot the room while we were in it (a restart of the server): the Mac makes it again under the same code. Knock again
  // with it (the old token is gone, so the host lets us in again), asking every 3 s for up to 90 s, then say the session ended.
  async function roomVanished() {
    if (dead || vanished) return;
    vanished = true; stopAll(); setConn("connecting", "Reconnecting…");
    const until = Date.now() + R.vanishGraceMs, my = ++knockGen;
    // The crew joins by invite (crew-signin-only.md): the invite (or the owner's console) is used again, signed in, every 3 s while the Mac makes the room again.
    // A seat from before the sign-in-only change has no invite to use; its saved token is tried by code, which the server still honours while the room lives.
    while (my === knockGen) {
      let r;
      if (inviteId) r = await (await loadSignin()).api("/api/invites/" + enc(inviteId) + "/join", "POST", {});
      else if (ownerOpen && ownerLib) r = await (await loadSignin()).api("/api/library/sessions/" + enc(ownerLib) + "/console", "POST", {});
      else { const x = await call("POST", "/join", { code, cohostToken: token }, { noToken: true }); r = { status: x.status, body: x.body || {} }; }
      if (my !== knockGen) return;
      if (r.status === 200 && r.body && r.body.cohostToken) {
        vanished = false;
        token = r.body.cohostToken; myId = r.body.id; joinRole = r.body.role || joinRole; if (r.body.session) sessionId = String(r.body.session); persist();
        return enter();
      }
      if (!R.vanishedStillWaiting(until, Date.now()) || (r.status !== 404 && r.status !== 409 && r.status !== 0 && r.status !== 429 && r.status < 500)) break;
      await sleep(R.vanishRetryMs);
    }
    if (my !== knockGen) return;
    vanished = false;
    forget(); endScreen("The session ended", "The host closed this session.", false);
  }
  let vanished = false;
  async function poll(gen) {
    const r = await call("GET", "/" + code + "/poll?rev=" + rev + "&ack=" + lastAck);
    if (gen !== streamGen || dead) return;
    const k = r.status === 0 ? "retry" : R.failKind(r.status);
    if (k === "over") return sessionOver(r.body);
    if (k === "ended") return roomVanished();
    if (k === "gone" && ownerOpen && ownerLib) return ownerReseat();
    if (k === "gone") { const mine = ownerMe(); forget(); const b = R.byeMessage("removed", mine); return mine ? endScreen(b.title, b.text, false) : endScreen("You are no longer on the crew", "The host removed you. Ask them to invite you again.", false); }
    if (!r.ok || !r.body) { if (r.status !== 429) setConn("problem"); return; }
    setConn("live", "Connected (slow link)");
    if (Date.now() - lastCatch > 2500) { catchUp(); flushOutbox(); }
    const j = r.body;
    if (j.room) onRoom(j.room);
    if (j.mac) onMac(j.mac);
    if (j.state && Number.isInteger(j.rev)) onState(j.rev, j.state);
    if (j.you && typeof j.you.signedIn === "boolean") knownSigned = j.you.signedIn;
    if (j.cohosts) onCohosts(j.cohosts);
    if (j.slot) onSlot(j.slot);
    if (j.live) onLiveAll(j.live);
    if (j.presence) { presence = R.presenceLoad(j.presence, Date.now()); update(); }
    if (Number.isInteger(j.previewN)) onPreview(j.previewN);
    (j.acks || []).forEach(onAck);
  }

  // ---------- what arrives
  function onRoom(m) {
    if (m && m.hostUpdateRequired) return endScreen("Session unavailable", "The host's Greenroom app needs updating before this session can run.", false);
    const r = R.roomNorm(m, Date.now());
    if (!r) return;
    if (r.ended) return sessionOver({ endedBy: r.endedBy });
    room = r;
    if (shownConsole) update(true);
  }
  function onState(r, st) {
    if (!st || !r || dead) return;
    if (r === rev && state) return;
    rev = r; state = st; offset = R.clockOffset(st.macNow, Date.now());
    if (st.room) useRoomWords(); else roomSeen(false);
    if (titleLocal != null && st.sessionName === titleLocal) titleLocal = null;
    if (gateSignin()) return;
    if (!shownConsole) { shownConsole = true; screen("console"); buildLayout(true); }
    update();
  }
  // A live value (session-ledger.md L7): it carries its value, so it is applied at once with nothing fetched. The newest `at` wins.
  function onLive(key, value, at) {
    const next = R.liveMerge(liveVals, key, value, at);
    if (next === liveVals) return;
    liveVals = next;
    slotInfo = R.liveToSlot(slotInfo, key, value, at);
    if (state) { const st = R.liveToState(state, key, value); if (st !== state) state = st; }
    if (key === "title" && value && value.title) titleLocal = value.title;
    if (shownConsole) update(key === "title");
  }
  function onLiveAll(all) { Object.keys(all || {}).forEach((k) => onLive(k, all[k].value, all[k].at)); }
  function onSlot(m) { if (!m) return; slotInfo = { question: m.question || null, joinCard: m.joinCard || null, activity: Array.isArray(m.activity) ? m.activity : [] }; update(); }
  function onPresence(m) { presence = R.presenceApply(presence, m, Date.now()); update(); }
  // "Shown by Meera S · 4:12" under the question that is on the room screen; the join card's line is the same words.
  const shownByHtml = (qid) => { const t = R.shownBy(slotInfo.question, !!slotInfo.question && String(slotInfo.question.value) === String(qid)); return t ? '<div class="by shown-by">' + esc(t) + "</div>" : ""; };
  const joinCardSub = (st) => (st.showJoinCard && R.joinCardBy(slotInfo.joinCard, true)) || "Shows how to ask a question";
  // The last five things anyone did, on the operator's Stage page and the moderator's Overview.
  const activityHtml = () => { const l = R.activityLines(slotInfo.activity); return l.length ? '<ul class="activity" aria-label="Recent activity">' + l.map((e) => "<li><span>" + esc(e.text) + "</span><time>" + esc(e.time) + "</time></li>").join("") + "</ul>" : ""; };
  // The Stage page's note on what the room screen shows and who put it there, with the activity under it.
  const roomScreenHtml = (st, tile) => {
    const q = (st.questions || []).filter((x) => x.status === "shown")[0], act = activityHtml();
    if (!q && !st.showJoinCard && !act) return tile ? '<p class="small rs-off">Nothing is on the audience screen.</p>' : "";
    return (tile ? "" : '<div class="aud-h"><b>Audience screen</b></div>') + (q ? '<div class="rs-line"><span class="eyebrow">Question</span><p>' + esc(q.text) + "</p>" + shownByHtml(q.id) + "</div>" : "") +
      (st.showJoinCard ? '<div class="rs-line"><span class="eyebrow">Join card</span>' + (R.joinCardBy(slotInfo.joinCard, true) ? '<div class="by shown-by">' + esc(R.joinCardBy(slotInfo.joinCard, true)) + "</div>" : "<p>On</p>") + "</div>" : "") + act;
  };
  const editorsOn = (id) => R.editorsOn(presence, id, myId, Date.now());
  // "Arjun is editing", on the question's row and in its detail.
  const editingChip = (id) => { const t = R.editingText(editorsOn(id)); return t ? '<span class="badge editing">' + esc(t) + "</span>" : ""; };
  function onCohosts(list) { cohosts = R.labelled(list, myId); dm = R.dmRemember(dm, cohosts); if (gateSignin()) return; if (shownConsole && builtRole && builtRole !== myRole()) return buildLayout(true); update(); }
  // My role: from the crew list the server sends (it can change while I am here: the host promotes or demotes), else what the join answer said.
  const ownerMe = () => { const m = cohosts.find((c) => c.id === myId); return !!(m && m.owner) || ownerOpen; };
  const myRole = () => { const m = cohosts.find((c) => c.id === myId); return R.roleOf((m && m.role) || joinRole); };
  const isMod = () => myRole() === "moderator";
  // ---------- signing in (accounts.md A1): an operator must be signed in; a moderator may be. The sign-in form is Catalyst's, embedded
  // (shared/signin.js); the server binds this crew session to the signed-in user (POST /signin), reading the user from the request itself.
  let knownSigned = null, signinOpen = false, signinOptional = false;
  const mySigned = () => { const m = cohosts.find((c) => c.id === myId); return m && typeof m.signedIn === "boolean" ? m.signedIn : knownSigned; };
  const needsSignin = () => !demo && R.needsSignIn(myRole(), mySigned());
  // true while the sign-in step has the screen (the caller then draws nothing else)
  function gateSignin() {
    if (needsSignin()) { if (!signinOpen || signinOptional) showSignin(false); return true; }
    if (signinOpen && !signinOptional) { leaveSignin(); return true; }
    return signinOpen;
  }
  function leaveSignin() {
    signinOpen = false;
    if (state) { shownConsole = true; screen("console"); buildLayout(true); update(); } else { shownConsole = false; screen("connectScreen"); }
  }
  function signinMsg(t, bad) { $("signinMsg").textContent = t || ""; $("signinMsg").className = "msg" + (bad ? " err" : ""); }
  async function showSignin(optional) {
    signinOpen = true; signinOptional = !!optional; shownConsole = false;
    $("signinHead").textContent = optional ? "Sign in" : "Sign in to run the show";
    $("signinLede").textContent = optional ? "Signing in is optional for a moderator. It ties your name to your Zoho account." : "Operators sign in with a Zoho account, so the host knows who is running the show.";
    $("signinSkip").hidden = !optional; $("signinBox").innerHTML = ""; signinMsg("");
    const other = API !== location.origin;   // the sign-in session lives on the address that serves the API
    $("signinOther").hidden = !other; $("signinBox").hidden = other;
    if (other) { $("signinOtherLink").href = API + "/cohost/#" + code; screen("signinScreen"); return; }
    screen("signinScreen");
    try {
      const Si = await loadSignin();
      const me = await Si.me();
      if (!signinOpen) return;
      if (me.signedIn) return bindSignin();
      signinMsg("Loading sign-in\u2026");
      await Si.mount("signinBox", "/cohost/#" + code);
      signinMsg("");
    } catch (_) { signinMsg("Couldn\u2019t load the sign-in form. Check your connection.", true); }
  }
  const loadScript = (src) => new Promise((ok, no) => { const e = document.createElement("script"); e.src = src + "?t=" + Date.now(); e.onload = ok; e.onerror = no; document.body.appendChild(e); });
  function loadSignin() {
    if (window.GreenroomSignin) return Promise.resolve(window.GreenroomSignin);
    return new Promise((ok, no) => { const s = document.createElement("script"); s.src = "/shared/signin.js?t=" + Date.now(); s.onload = () => ok(window.GreenroomSignin); s.onerror = no; document.body.appendChild(s); });
  }
  // Signed in on this browser: tell the server, which reads the user from the request and binds it to this crew session.
  async function bindSignin() {
    signinMsg("Signing you in\u2026");
    const r = await call("POST", "/" + code + "/signin");
    if (r.ok) { knownSigned = true; cohosts = cohosts.map((c) => (c.id === myId ? Object.assign({}, c, { signedIn: true, needsSignIn: false }) : c)); signinMsg(""); if (signinOpen) leaveSignin(); return; }
    signinMsg(r.status === 401 ? "That sign-in did not reach Greenroom. Try again." : (r.body && r.body.error) || "Couldn\u2019t sign you in. Try again.", true);
  }
  const nameOf = (id) => id === R.HOST_ID ? ((state && state.hostName) || "Host") : (cohosts.find((c) => c.id === id) || {}).label || (cohosts.find((c) => c.id === id) || {}).name || (dm.names && dm.names[id]) || "Co-host";
  // Whose private thread is open AND on screen right now (the Messages tab showing, the page in front), else null.
  const dmViewing = () => (shownConsole && layout && page === "messages" && !document.hidden ? dmPeer : null);
  function dmMarkRead() { const v = dmViewing(); if (v && dm.unread[v]) dm = R.dmRead(dm, v); }
  // A private message (C9): only the two people and the Mac ever get one. Our own comes back as an echo, so both sides draw the same way.
  function onDm(m) {
    if (!m) return;
    const before = dm; dm = R.dmIngest(dm, m, myId, dmViewing());
    if (dm === before) return;
    if (m.from !== myId) { if (m.from !== dmViewing()) toast(R.dmToast(nameOf(m.from), m.text)); } else stickNext = true;
    update();
  }
  // ---------- crew records (K3): a `record` event or a catch-up answer. Upsert by id; a message goes into its thread like a `dm`.
  function onRecord(rec, quiet) {
    if (!rec) return;
    if (rec.cid && outbox.some((i) => i.cid === rec.cid)) outboxDrop(rec.cid);
    const before = recs; recs = R.recIngest(recs, rec);
    if (recs === before) return update();
    if (rec.kind === "message") {
      const m = R.recToDm(rec), was = dm; if (!m) return;
      dm = R.dmIngest(dm, m, myId, dmViewing());
      if (dm !== was) { if (m.from !== myId) { if (!quiet && m.from !== dmViewing()) toast(R.dmToast(nameOf(m.from), m.text)); } else stickNext = true; }
    } else if (rec.by && rec.by.id === myId) stickNext = true;
    update();
  }
  const notesNow = () => R.notesSource(recs, state);
  const myName = () => { const m = cohosts.find((c) => c.id === myId); return (m && (m.owner ? m.name : (m.label || m.name))) || "You"; };   // an owner's notes carry their own name; "You (from the web)" is only how the lists show them
  // After a (re)connect: everything written since the last seq we saw.
  async function catchUp() {
    if (!code || dead) return;
    lastCatch = Date.now();
    for (let i = 0; i < 6; i++) {
      const cursor = recs.last;
      const r = await api("GET", "/" + code + "/records?after=" + encodeURIComponent(cursor));
      if (!r.ok || !r.body) return;
      const list = r.body.records || [];
      list.forEach((x) => onRecord(x, true));   // the answer repeats the newest rows (the overlap): upserting by id and seq makes that harmless
      if (r.body.state) onLiveAll(r.body.state);
      if (R.isSeq(r.body.last) && R.seqGt(r.body.last, recs.last)) recs = Object.assign({}, recs, { last: r.body.last });
      if (!R.newRecords(list, cursor).length) return;
    }
  }
  // K5: the Mac's presence. Offline fades the recording and stage controls and shows one calm line; notes and messages keep working.
  function onMac(m) {
    if (!m) return;
    const was = macUp(); macState = { online: m.online !== false, seenAt: m.seenAt || null };
    if (macUp() !== was) update(true);
  }
  // ---------- the outbox (K4.3): kept in localStorage by code + cid until the server has stored it.
  function outboxLoad() {
    outbox = [];
    try { for (let i = 0; i < localStorage.length; i++) { const k = localStorage.key(i); if (R.outboxOwns(k, code)) { const it = JSON.parse(localStorage.getItem(k)); if (it && it.cid && it.kind) outbox.push(it); } } } catch (_) {}
    outbox.sort((a, b) => a.at - b.at);
  }
  function outboxPut(it) {
    const i = outbox.findIndex((x) => x.cid === it.cid); if (i >= 0) outbox[i] = it; else outbox.push(it);
    try { localStorage.setItem(R.outboxKey(code, it.cid), JSON.stringify(it)); } catch (_) {}
  }
  function outboxDrop(cid) { outbox = outbox.filter((i) => i.cid !== cid); try { localStorage.removeItem(R.outboxKey(code, cid)); } catch (_) {} }
  function outboxCall(it) {
    const base = "/" + code;
    if (it.kind === "note") return { path: base + "/note", body: { cid: it.cid, text: it.text } };
    if (it.kind === "message") return { path: base + "/message", body: { cid: it.cid, to: it.to, text: it.text } };
    if (it.kind === "noteReact") return { path: base + "/note/" + enc(it.noteId) + "/react", body: R.reactionPayload(it.cid, it.reaction, it.on) };
    return { path: base + "/note/" + enc(it.noteId), body: R.noteChangeBody(it) };
  }
  async function outboxSend(it) {
    if (inflight.has(it.cid)) return 1;
    inflight.add(it.cid);
    const c = outboxCall(it), r = await api("POST", c.path, c.body);
    inflight.delete(it.cid);
    const cur = outbox.find((x) => x.cid === it.cid); if (!cur) return r.status;   // taken out meanwhile
    if (r.status === 409 && r.body && r.body.error === "not_recording") {
      outboxDrop(it.cid); if (it.kind === "note") giveBack({ type: "note", args: { text: it.text } });
      toast(R.gateText(R.gatePhase(room) || r.body.phase || "before", noteKind()), true); update(true); return r.status;
    }
    const res = R.outboxAfter(cur, { ok: r.ok, status: r.status, error: r.body && r.body.error, conflict: !!(r.body && r.body.conflict), current: r.body && r.body.current });
    if (res.act === "drop") { outboxDrop(it.cid); if (r.body && r.body.record) onRecord(r.body.record); else update(); }
    else if (res.item.kind === "noteReact" && res.item.state === "failed") { outboxDrop(it.cid); toast(res.item.error || "That reaction did not go through.", true); update(true); }   // the optimistic reaction goes back
    else { outboxPut(res.item); if (res.item.state === "failed") toast(res.item.error, true); update(); }
    return r.status;
  }
  let flushing = false;
  async function flushOutbox() {
    if (flushing || !code) return; flushing = true;
    try { for (const it of R.outboxFlushable(outbox, inflight)) { if ((await outboxSend(it)) === 0) break; } } finally { flushing = false; }
  }
  // Puts a note or message in the outbox (shown at once as Sending…) and sends it.
  function queueOut(kind, fields) { outboxPut(R.outboxItem(kind, uid(), fields, Date.now())); stickNext = true; update(true); flushOutbox(); }
  function outRetry(cid) { const it = outbox.find((i) => i.cid === cid); if (!it) return; outboxPut(R.outboxRetry(it)); update(true); flushOutbox(); }
  function outDiscard(cid) {
    const it = outbox.find((i) => i.cid === cid); if (!it) return;
    outboxDrop(cid);
    if (it.kind === "note") giveBack({ type: "note", args: { text: it.text } }); else if (it.kind === "message") giveBack({ type: "dm", args: { to: it.to, text: it.text } });
    update(true);
  }
  // "Sending…" (quiet) or "Not sent. Retry" under a note or message that is not stored yet.
  const pendHtml = (r) => (!r.pending ? "" : r.pending === "conflict"
    ? '<div class="nacts pendl cnote"><span class="nst">This feedback changed while you were editing it. Yours: \u201C' + esc(String(r.mine || "").slice(0, 80)) + '\u201D</span><button class="linkbtn" data-local="outTheirs" data-val="' + esc(r.cid) + '">Keep theirs</button><button class="linkbtn" data-local="outMine" data-val="' + esc(r.cid) + '">Use mine</button></div>'
    : r.pending === "failed"
    ? '<div class="nacts pendl"><span class="nst err">' + esc(r.error || "Not sent.") + '</span><button class="linkbtn" data-local="outRetry" data-val="' + esc(r.cid) + '">Retry</button><button class="linkbtn" data-local="outDiscard" data-val="' + esc(r.cid) + '">Discard</button></div>'
    : '<div class="nacts pendl"><span class="nst">Sending\u2026</span></div>');
  function onLevels(l) { if (!l || isMod()) return;   // a moderator has no live feed
   levels = { microphone: +l.microphone || 0, macSound: +l.macSound || 0, phoneMic: +l.phoneMic || 0 }; levelsAt = Date.now(); applyLevels(); }
  function onPreview(n) { if (isMod()) return; if (n === previewN || !Number.isInteger(n)) return; previewN = n; loadPreview(); }
  function onAck(a) {
    if (!a) return;
    // K6.1: `received` means the Mac has it and is running it. The control goes quiet ("Sent to the Mac"); the final answer comes later.
    if (a.received) { const q = pending.get(a.id); if (q && q.ack) { q.ack = R.ackReceived(q.ack, Date.now()); update(); } return; }
    if (Number.isInteger(a.seq) && a.seq > lastAck) lastAck = a.seq;
    R.answered(unanswered, a.id);
    const p = pending.get(a.id); if (!p) return;
    clearTimeout(p.timer); pending.delete(a.id);
    if (p.type === "addSlide") { upload = null; if (p.item) p.item.resolve(a.ok ? { ok: true } : { ok: false, error: a.error || "The Mac could not add it." }); }
    if (p.type === "allowKnock" && a.ok && apOpen) { closeAP(); toast("Presenter let in"); }
    else if (p.type === "replyQuestion" && a.ok && sheet && sheet.kind === "reply") closeSheet();
    if (!a.ok) { toast(a.error || "The Mac could not do that.", true); giveBack(p); }
    else if (p.type === "clip") toast(R.clipDone(a));
    else if (R.ackNote(a)) toast(R.ackNote(a));   // e.g. "Already stopped by Ravi"
    else if (p.type === "addQuestion") { qAddDraft = ""; const b = $("qAddBox"); if (b) b.value = ""; }
    else if (p.type === "replyQuestion") { qReply = null; qDraft = ""; }
    update();
  }

  // ---------- sending actions: every press has an id; pending until the Mac's ack
  let idN = 0;
  const uid = () => "c" + Date.now().toString(36) + (++idN).toString(36) + Math.random().toString(36).slice(2, 6);
  // "busy" until the Mac says received; then "sent" (quiet) until the final answer. Only that one control waits.
  function ctlState(key) { for (const p of pending.values()) if (p.key === key) return !p.ack || R.ackBusy(p.ack) ? "busy" : "sent"; return ""; }
  const offReason = (act) => (macDown() && R.needsMac(act) ? R.MAC_WAIT : "");
  function pendingKeys() { const s = new Set(); for (const p of pending.values()) s.add(p.key); return s; }
  function fail(id, text) { const p = pending.get(id); if (p) { clearTimeout(p.timer); pending.delete(id); giveBack(p); } toast(text, true); update(); }
  // A note or message is cleared from its box the moment it is sent, like a chat; if it did not go through the words come back (unless something new was typed).
  function giveBack(p) {
    if (p && p.prev && state === p.opt) state = p.prev;
    if (!p || !p.args || !p.args.text) return;
    if (p.type === "note") { const b = $("noteBox"); if (!noteDraft) { noteDraft = p.args.text; if (b && !b.value) { b.value = p.args.text; grow(b); } } }
    else if (p.type === "dm") { const to = p.args.to; if (!dmDrafts[to]) { dmDrafts[to] = p.args.text; const b = $("dmBox"); if (b && dmPeer === to && !b.value) { b.value = p.args.text; grow(b); } } }
  }
  // ---------- sections (docs/specs/sections.md SC7): operators and the host start one by hand; the Mac starts them by itself when the presenter changes.
  let secDraft = "", secSlot = 0;
  function openSection() {
    if (!R.canSection(myRole()) || !state || sheet || inRoom()) return;
    if (!sectionOpen()) return toast(R.MAC_WAIT, true);
    secDraft = ""; secSlot = 0; recMenu = false; openSheet({ kind: "section" });
  }
  async function startSection() {
    const b = $("secBox"), name = R.cleanSectionName(b && b.value), slot = secSlot;
    const r = await api("POST", "/" + code + "/section", R.sectionCall(uid(), name, slot, recs));
    if (!r.ok) {
      if (R.isSigninRefusal(r.status, r.body)) { knownSigned = false; closeSheet(); showSignin(false); return; }
      return toast((r.status === 403 ? R.NEEDS_SECTION : r.body && r.body.error) || "That did not go through.", true);
    }
    if (r.body && r.body.section) onRecord(r.body.section);
    closeSheet(); toast(r.body && r.body.held ? "Section queued. " + R.SECTION_HELD : "Section started.");
  }
  const grow = (t) => { if (!t) return; t.style.height = "auto"; t.style.height = Math.min(t.scrollHeight + 2, 132) + "px"; };
  async function send(type, args) {
    const key = R.actionKey(type, args);
    if (pendingKeys().has(key)) return false;
    if (macDown() && R.needsMac(type)) { toast("The Mac is not connected. Try again when it is back.", true); return false; }
    const gate = R.pressGate(lastPress, key, Date.now()); if (!gate.ok) return false; lastPress = gate.last;   // a fast double-click is one press
    const sig = R.onceSig(type, args), press = R.pressId(unanswered, sig, uid(), Date.now());
    const id = press.id, body = R.makeAction(type, args, rev, id);
    if (press.again) body.again = true;
    // Applied at once; put back (with the reason) if the Mac or the server says no. A newer snapshot from the Mac is the truth and wins.
    const before = state, opt = R.optimistic(state, type, args, Date.now() + offset);
    if (opt !== before && !demo) state = opt;
    pending.set(id, { key, type, timer: 0, args, body, sig, ack: R.ackStart(Date.now()), prev: opt !== before && !demo ? before : null, opt: opt !== before && !demo ? opt : null }); update();
    if (demo) { demo.handle(id, type, args || {}); return true; }
    let r = null;
    for (let i = 0; i < 3; i++) {
      r = await call("POST", "/" + code + "/action", body);
      if (r.status !== 0) break;
      await sleep(700);                    // same id again: the server queues it once
    }
    if (!pending.has(id)) return true;
    if (!r.ok) { if (r.status === 404) return endScreen("The session ended", "The host closed this session.", false); if (R.isSigninRefusal(r.status, r.body)) { knownSigned = false; fail(id, R.NEEDS_SIGNIN); showSignin(false); return false; } if (r.status === 403 && r.body && r.body.error === R.NEEDS_OPERATOR) { fail(id, R.NEEDS_OPERATOR); return false; } if (r.status === 403) { forget(); return endScreen("You are no longer on the crew", "Ask the host to invite you again.", false); } fail(id, R.failText(r.status, r.body && r.body.error)); return false; }
    checkAfterPost();
    const p = pending.get(id); if (p && p.ack) p.ack = R.ackStart(Date.now());   // the 5 s and 20 s clocks run from here (ticked below), never as a per-button timer
    return true;
  }

  // ---------- adding images and PDFs to the Screen row (C7.6): dropped on the page, or picked; reviewed, sent one after another
  let upload = null, recv = null, flashId = null, flashTimer = 0, pendingScroll = null;
  const kindIcon = '<svg viewBox="0 0 24 24" width="26" height="26" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M6 3.5h8l4 4V20a.5.5 0 0 1-.5.5h-11A.5.5 0 0 1 6 20z"/><path d="M14 3.5V8h4"/></svg>';
  function receive(files) {
    if (!state) return;
    const plan = R.dropPlan(files.map((f) => ({ name: f.name, size: f.size, type: f.type })));
    const items = plan.map((p, i) => ({ file: files[i], name: p.name, size: p.size, kind: p.kind, problem: p.problem, status: p.problem ? "rejected" : "ready", pct: 0, url: !p.problem && p.kind === "image" && !/hei[cf]/i.test(p.type) ? URL.createObjectURL(files[i]) : "", slideId: null, error: "" }));
    if (recv && (recv.phase === "review" || recv.phase === "uploading")) { recv.items = recv.items.concat(items); if (recv.phase === "uploading") runQueue(); }
    else { if (recv) recvFree(); recv = { phase: "review", items, hidden: false, running: false }; }
    recv.hidden = false; recv.pasteBox = false; recv.msg = ""; recvOpen();
  }
  // "Add slide": OUR dialog first (a drop zone and three choices), never the system picker straight away.
  function openAddSlide() {
    if (!state) return;
    if (recv && (recv.phase === "review" || recv.phase === "uploading")) return recvShow();
    if (recv) recvFree();
    recv = { phase: "review", items: [], hidden: false, running: false, pasteBox: false, msg: "" }; recvOpen();
  }
  const coarsePointer = () => { try { return matchMedia("(pointer: coarse)").matches; } catch (_) { return false; } };
  const recvFree = () => { if (recv) recv.items.forEach((i) => { if (i.url) URL.revokeObjectURL(i.url); }); recv = null; };
  function recvOpen() { const w = $("recv"); w.hidden = false; $("main").inert = true; renderRecv(); const f = $("recvPanel").querySelector("button:not([disabled])"); if (f && !w._open) f.focus({ preventScroll: true }); w._open = true; }
  function recvHide() {
    if (!recv) return;
    if (recv.phase === "review") return recvCancel();
    recv.hidden = true; const w = $("recv"); w.hidden = true; w._open = false; $("main").inert = !!(apOpen || sheet || hc); update(true);
  }
  function recvShow() { if (!recv) return; recv.hidden = false; recvOpen(); update(true); }
  function recvCancel() {
    if (!recv) return;
    if (recv.phase === "uploading") { recv.items.forEach((i) => { if (i.status === "ready") i.status = "cancelled"; }); renderRecv(); return; }
    recvDone();
  }
  function recvDone() { const w = $("recv"); w.hidden = true; w._open = false; $("main").inert = !!(apOpen || sheet || hc); recvFree(); update(true); }
  function recvRemove(i) { if (!recv || recv.phase !== "review") return; const it = recv.items[i]; if (it && it.url) URL.revokeObjectURL(it.url); recv.items.splice(i, 1); if (!recv.items.length) return recvDone(); renderRecv(); }
  function recvRetry(i) { if (!recv) return; const it = recv.items[i]; if (!it) return; it.status = "ready"; it.error = ""; it.pct = 0; runQueue(); }
  function recvGo() { if (recv && recv.phase === "review") runQueue(); }
  async function runQueue() {
    if (!recv || recv.running) return;
    recv.running = true; recv.phase = "uploading"; renderRecv(); update(true);
    for (;;) {
      const i = R.queueNext(recv.items); if (i < 0) break;
      await uploadOne(recv.items[i]); renderRecv();
    }
    recv.running = false; recv.phase = "done";
    const sm = R.recvSummary(recv.items);
    if (recv.hidden) toast(sm.added ? R.addedText(sm.added) : "Nothing was added.", !sm.added);
    renderRecv(); update(true);
  }
  function uploadOne(it) {
    return new Promise((resolve) => {
      it.resolve = (r) => { if (it.status === "done" || it.status === "failed") return; if (r.ok) { it.status = "done"; it.pct = 100; } else { it.status = "failed"; it.error = r.error || "That did not go through."; } upload = null; resolve(); renderRecv(); update(true); };
      it.status = "sending"; it.pct = 0; it.before = new Set(((state && state.slideCards) || []).map((c) => c.id));
      upload = { name: it.name, pct: 0, phase: "sending" }; renderRecv(); update(true);
      if (demo) return demoUpload(it);
      sendFile(it);
    });
  }
  function demoUpload(it) {
    let p = 0;
    const t = setInterval(() => {
      p += 12 + Math.random() * 10; if (p < 100) { it.pct = Math.round(p); upload.pct = it.pct; renderRecv(); update(true); return; }
      clearInterval(t); it.pct = 100; it.status = "adding"; upload.phase = "adding"; renderRecv(); update(true);
      setTimeout(() => { demo.addSlide(it.name, it.url, it.kind === "pdf"); it.resolve({ ok: true }); }, 700);
    }, 160);
  }
  // The answer for a sent file never came: ask again for that same upload, so the slide is added once.
  function waitForSlide(it, aid, uploadId) {
    it.status = "adding"; it.pct = 100; if (upload) upload.phase = "adding";
    pending.set(aid, { key: "upload", type: "addSlide", item: it, timer: setTimeout(() => { it.sent = { aid, uploadId }; fail(aid, "The Mac did not take the slide. Is Greenroom still open on it?"); it.resolve({ ok: false, error: "The Mac did not take it. Is Greenroom still open on it?" }); }, 90000) });
    renderRecv(); update(true);
  }
  async function sendFile(it) {
    const file = it.file, give = (t) => it.resolve({ ok: false, error: t });
    if (it.sent) {
      const { uploadId } = it.sent; it.sent = null;
      const f = await call("POST", "/" + code + "/upload/" + uploadId + "/finish", { again: true });
      if (f.ok && f.body) return waitForSlide(it, f.body.actionId, uploadId);
      return give(f.status === 404 ? "The Mac may already have this one. Check the Screen row before sending it again." : R.failText(f.status, f.body && f.body.error));
    }
    const r = await call("POST", "/" + code + "/upload", { name: file.name, size: file.size, type: R.uploadMime(file.name, file.type) });
    if (!r.ok || !r.body) return give(R.failText(r.status, r.body && r.body.error));
    const id = r.body.uploadId;
    for (const c of R.chunkPlan(file.size, r.body.chunkBytes)) {
      let ok = false;
      for (let t = 0; t < 4 && !ok; t++) {
        const rr = await call("POST", "/" + code + "/upload/" + id + "/chunk?n=" + c.n, file.slice(c.start, c.end), { raw: true });
        if (rr.ok) ok = true; else if (rr.status && rr.status < 500 && rr.status !== 429) return give(R.failText(rr.status, rr.body && rr.body.error)); else await sleep(800 * (t + 1));
      }
      if (!ok) return give("The upload stopped. Check your connection and try again.");
      it.pct = R.uploadPercent(c.end, file.size); if (upload) upload.pct = it.pct; renderRecv(); update(true);
    }
    const f = await call("POST", "/" + code + "/upload/" + id + "/finish", {});
    if (!f.ok || !f.body) return give(R.failText(f.status, f.body && f.body.error));
    waitForSlide(it, f.body.actionId, id);
  }
  // A finished upload's new card shows up in the next snapshot: pair it with its file, flash it and bring it into view.
  function claimSlides() {
    if (!recv || !state) return;
    let any = false;
    recv.items.forEach((it) => {
      if (it.status !== "done" || it.slideId || !it.before) return;
      const c = (state.slideCards || []).find((x) => !it.before.has(x.id));
      if (c) { it.slideId = c.id; it.thumb = c.thumb; any = true; flashId = c.id; pendingScroll = c.id; clearTimeout(flashTimer); flashTimer = setTimeout(() => { flashId = null; update(true); }, 2600); }
    });
    if (any) renderRecv();
  }
  function renderRecv() {
    if (!recv) return;
    const w = $("recv"), items = recv.items, sm = R.recvSummary(items), ph = recv.phase;
    const thumb = (it) => '<span class="rth">' + (it.url ? '<img alt="" src="' + esc(it.url) + '">' : kindIcon + (it.kind === "pdf" ? "<b>PDF</b>" : "")) + "</span>";
    const row = (it, i) => {
      let right = "", mid = "";
      if (ph === "review") {
        right = '<button class="rx" type="button" data-local="recvremove" data-val="' + i + '" aria-label="Remove ' + esc(it.name) + '">×</button>';
        mid = it.problem ? '<span class="rprob">' + esc(it.problem) + " Not sent.</span>" : '<span class="rsub">' + esc(R.fileSize(it.size)) + (it.kind === "pdf" ? " · PDF" : "") + "</span>";
      } else {
        const st = it.status;
        if (st === "rejected") mid = '<span class="rprob">' + esc(it.problem) + " Not sent.</span>";
        else if (st === "ready") mid = '<span class="rsub">Waiting</span>';
        else if (st === "cancelled") mid = '<span class="rsub">Cancelled</span>';
        else if (st === "sending" || st === "adding") mid = '<span class="rbar"><i style="transform:scaleX(' + (it.pct / 100) + ')"></i></span><span class="rsub">' + (st === "adding" ? "Adding on the Mac…" : it.pct + "%") + "</span>";
        else if (st === "done") mid = '<span class="rsub rok">Added</span>';
        else if (st === "failed") { mid = '<span class="rprob">' + esc(it.error) + "</span>"; right = '<button class="b" type="button" data-local="recvretry" data-val="' + i + '">Try again</button>'; }
        if (st === "done" && it.slideId && ph === "done") right = '<button class="b" type="button" data-local="recvshow" data-val="' + esc(it.slideId) + '">Show…</button>';
      }
      return '<li class="rfile' + (it.problem || it.status === "failed" ? " bad" : "") + '">' + thumb(it) + '<span class="rmid"><span class="rname ellip">' + esc(it.name) + "</span>" + mid + "</span>" + right + "</li>";
    };
    let title, lead = "", btns, empty = false;
    if (ph === "review" && !items.length) {
      empty = true; title = "Add to Screen"; lead = "These go in your Screen row. They will not show on the audience screen until you switch to them.";
      btns = '<button class="b big wide" type="button" data-local="recvcancel">Cancel</button>';
    } else if (ph === "review") {
      const n = items.filter((x) => x.status === "ready").length;
      title = "Add to Screen"; lead = "These go in your Screen row. They will not show on the audience screen until you switch to them.";
      btns = '<button class="b pri big wide" type="button" data-local="recvadd"' + (n ? "" : " disabled") + ">" + (n > 1 ? "Add " + n + " to Screen" : "Add to Screen") + '</button><button class="b big wide" type="button" data-local="pasteImage">Paste image</button><button class="b big wide" type="button" data-local="recvcancel">Cancel</button>';
    } else if (ph === "uploading") {
      title = "Adding to Screen…"; lead = sm.waiting + sm.busy > 1 ? "One after another. You can close this; it keeps going." : "You can close this; it keeps going.";
      btns = '<button class="b big wide" type="button" data-local="recvcancel"' + (sm.waiting ? "" : " disabled") + ">Cancel the rest</button><button class=\"b big wide\" type=\"button\" data-local=\"recvclose\">Close</button>";
    } else {
      title = sm.added ? R.addedText(sm.added) : "Nothing was added";
      lead = sm.failed ? sm.failed + (sm.failed === 1 ? " file" : " files") + " did not go through." : "They are in your Screen row, not on the audience screen yet.";
      const one = items.filter((x) => x.status === "done" && x.slideId);
      btns = (sm.added === 1 && one.length === 1 ? '<button class="b pri big wide" type="button" data-local="recvshow" data-val="' + esc(one[0].slideId) + '">Show it now…</button>' : "") + '<button class="b big wide" type="button" data-local="recvdone">Done</button>';
    }
    $("recvTitle").innerHTML = (ph === "done" && sm.added ? '<span class="rcheck" aria-hidden="true">' + icon("check") + "</span>" : "") + esc(title);
    const touch = coarsePointer(), key = /Mac|iPhone|iPad/.test(navigator.platform || "") ? "\u2318V" : "Ctrl+V";
    const choice = (loc, ic, text) => '<button class="rchoice" type="button" data-local="' + loc + '">' + icon(ic) + "<span>" + text + "</span></button>";
    const zone = empty ? '<div class="dz" role="button" tabindex="0" data-local="pickfiles" aria-label="Choose files, or drop them here">' + icon("upload", "dzi") + "<b>" + (touch ? "Add photos or a PDF" : "Drop images or a PDF here") + "</b>" +
      (touch ? "" : "<span>or click to choose. " + key + " pastes.</span>") + '</div><div class="rchoices">' + choice("pickphoto", "photos", "Photo library") + choice("pasteImage", "pasteimage", "Paste") + choice("pickfiles", "folder", "Files") + "</div>" : "";
    const body = (lead ? '<p class="holdmsg">' + esc(lead) + "</p>" : "") + zone + (items.length ? '<ul class="rlist">' + items.map(row).join("") + "</ul>" : "")
      + (recv.pasteBox && ph === "review" ? '<div id="pasteBox" class="pastebox" contenteditable="true" role="textbox" aria-label="Paste an image here" spellcheck="false" autocapitalize="off" data-ph="Touch and hold here, then tap Paste"></div>' : "")
      + (recv.msg ? '<p class="rprob pmsg" role="status">' + esc(recv.msg) + "</p>" : "");
    const rb = $("recvBody"); if (rb._h !== body) { rb._h = body; rb.innerHTML = body; }
    const bb = $("recvBtns"); if (bb._h !== btns) { bb._h = btns; bb.innerHTML = btns; }
    $("recvPanel").dataset.phase = ph;
    w.classList.toggle("empty", empty);
    if (recv.pasteBox && ph === "review" && !w.hidden) { const pb = $("pasteBox"); if (pb && document.activeElement !== pb) pb.focus({ preventScroll: true }); }
    if (!w.hidden) hcSayRecv(ph, sm);
  }
  let lastRecvSay = "";
  function hcSayRecv(ph, sm) { const t = ph === "done" ? R.addedText(sm.added) : ph === "uploading" ? "Adding to Screen" : "Add to Screen"; if (t !== lastRecvSay) { lastRecvSay = t; $("holdSay").textContent = t; } }

  // ---------- pasting images: Cmd/Ctrl+V anywhere, the Paste image button (clipboard.read from the tap), or the paste target when that is refused
  let pasteN = 0;
  const asPasted = (blob) => new File([blob], R.pasteName(blob.type, ++pasteN), { type: blob.type });
  function clipFiles(dt) {
    if (!dt) return [];
    const fs = [...(dt.files || [])], viaFiles = R.pickImages(fs.map((f) => ({ kind: "file", type: f.type }))).map((i) => fs[i]);
    if (viaFiles.length) return viaFiles.map(asPasted);
    const its = [...(dt.items || [])], out = [];
    R.pickImages(its.map((i) => ({ kind: i.kind, type: i.type }))).forEach((i) => { const f = its[i].getAsFile && its[i].getAsFile(); if (f) out.push(asPasted(f)); });
    return out;
  }
  const pasteLive = () => shownConsole && !hc && !apOpen && !!state;
  function pasteNote(text) { if (recv && !recv.hidden) { recv.msg = text; renderRecv(); } else toast(text, true); }
  function openPasteTarget() {
    if (!recv || recv.phase !== "review") { if (recv) recvFree(); recv = { phase: "review", items: [], hidden: false, running: false }; }
    recv.pasteBox = true; recv.msg = ""; recv.hidden = false; recvOpen(); const b = $("pasteBox"); if (b) b.focus({ preventScroll: true });
  }
  async function pasteFromClipboard() {
    if (!pasteLive()) return;
    let files = [], failed = false;
    try {
      if (!navigator.clipboard || !navigator.clipboard.read) throw new Error("no read");
      const items = await navigator.clipboard.read();
      for (const it of items) { for (const t of it.types) if (/^image\//i.test(t)) { files.push(asPasted(await it.getType(t))); break; } }
    } catch (e) { failed = true; }
    const o = R.pasteOutcome(files.length, failed);
    if (o === "add") { if (recv) recv.msg = ""; return receive(files); }
    if (o === "target") return openPasteTarget();
    if (!recv) { toast(R.PASTE_NONE, true); return; }
    pasteNote(R.PASTE_NONE);
  }
  document.addEventListener("paste", (ev) => {
    const box = ev.target && ev.target.id === "pasteBox";
    if (!pasteLive()) return;
    const files = clipFiles(ev.clipboardData);
    if (box) { ev.preventDefault(); if (files.length) { if (recv) recv.msg = ""; receive(files); } else pasteNote(R.PASTE_NONE); return; }
    if (!files.length) return; // text only: a normal paste
    ev.preventDefault(); if (recv) recv.msg = ""; receive(files);
  });
  document.addEventListener("keydown", (ev) => { const z = ev.target && ev.target.classList && ev.target.classList.contains("dz"); if (z && (ev.key === "Enter" || ev.key === " ")) { ev.preventDefault(); $("fileIn").click(); } });
  document.addEventListener("input", (ev) => { if (ev.target && ev.target.id === "pasteBox") ev.target.textContent = ""; });

  // ---------- dropping files on the page (desktop and tablet): an overlay says what will happen; a stray drop never navigates away
  (() => {
    let depth = 0;
    const hasFiles = (ev) => ev.dataTransfer && [...(ev.dataTransfer.types || [])].indexOf("Files") >= 0;
    const hide = () => { depth = 0; $("dropOv").hidden = true; };
    const live = () => shownConsole && layout && layout !== "phone" && !hc && !apOpen;
    // With the empty Add to Screen dialog open the zone lights up instead of the page-wide overlay; a drop anywhere takes the files.
    const zoneOpen = () => !!(recv && !recv.hidden && recv.phase === "review" && !recv.items.length);
    const over = (on) => $("recv").classList.toggle("dragging", on);
    window.addEventListener("dragenter", (ev) => {
      if (!hasFiles(ev)) return; ev.preventDefault(); depth++;
      if (!live()) return;
      if (zoneOpen()) { over(true); return; }
      const types = [...(ev.dataTransfer.items || [])].filter((i) => i.kind === "file").map((i) => i.type), v = R.dragVerdict(types.length ? types : [""]);
      $("dropT").textContent = v.text; $("dropS").textContent = v.sub ? v.sub[0].toUpperCase() + v.sub.slice(1) : ""; $("dropOv").className = "dropov" + (v.ok ? "" : " no"); $("dropOv").hidden = false;
    });
    window.addEventListener("dragover", (ev) => { if (hasFiles(ev)) { ev.preventDefault(); ev.dataTransfer.dropEffect = live() ? "copy" : "none"; } });
    window.addEventListener("dragleave", (ev) => { if (!hasFiles(ev)) return; depth = Math.max(0, depth - 1); if (!depth) { $("dropOv").hidden = true; over(false); } });
    window.addEventListener("drop", (ev) => {
      if (!hasFiles(ev)) return; ev.preventDefault(); hide(); over(false);
      const fs = [...(ev.dataTransfer.files || [])];
      if (live() && fs.length) receive(fs);
    });
  })();
  // ---------- html helpers
  const thumbUrl = (key, v) => isMod() ? "" : demo ? demo.thumb(key, v) : BASE + "/" + code + "/thumb/" + enc(key) + "?t=" + enc(token) + "&v=" + (v || 0);
  const MAPC = { pri: "pri primary", dng: "dng danger", wide: "wide block" };
  // A button that sends an action. Pending (same control) shows busy and ignores presses.
  function B(label, o) {
    o = o || {};
    const key = o.act ? R.actionKey(o.act, o.args) : "";
    const cs = key ? ctlState(key) : "", isBusy = cs === "busy", off = o.act ? offReason(o.act) : "";
    const arm = o.two && armed && armed.key === key && armed.until > Date.now();
    const d = o.drain || (arm ? R.drain(armed.until, ARM_MS, Date.now()) : null);
    const cl = ["b", "btn"].concat((o.cls || "").split(/\s+/).filter(Boolean).map((c) => MAPC[c] || c));
    if (cs === "sent") cl.push("sent"); if (d) cl.push("drain");
    const a = ['class="' + cl.join(" ") + '"'];
    if (o.act) { a.push('data-act="' + o.act + '"'); if (o.args) a.push('data-args="' + esc(JSON.stringify(o.args)) + '"'); if (o.two) a.push('data-two="1"'); }
    if (o.local) a.push('data-local="' + o.local + '"' + (o.val != null ? ' data-val="' + esc(o.val) + '"' : ""));
    if (o.pressed != null) a.push('aria-pressed="' + !!o.pressed + '"');
    if (off || cs === "sent") a.push('title="' + esc(off || R.SENT_TEXT) + '"'); else if (o.title) a.push('title="' + esc(o.title) + '"');
    if (isBusy) a.push('aria-busy="true"');
    if (o.disabled || isBusy || cs === "sent" || off) a.push("disabled");
    const text = esc(arm ? (o.sure || "Sure?") : label);
    if (d) return "<button " + a.join(" ") + '><i style="--from:' + (d.from / 100) + ";animation-duration:" + d.ms + 'ms"></i><span>' + text + "</span></button>";
    return "<button " + a.join(" ") + ">" + text + "</button>";
  }
  function Sw(label, on, act, args, o) {
    o = o || {};
    const key = R.actionKey(act, args), cs = ctlState(key), isBusy = cs === "busy", off = offReason(act);
    return '<div class="switch"><span class="grow ellip">' + esc(label) + '</span><button class="tg" role="switch" aria-checked="' + !!on + '" aria-label="' + esc(label) + '" data-act="' + act + '" data-args="' + esc(JSON.stringify(args)) + '"' +
      (isBusy ? ' aria-busy="true"' : "") + (off ? ' title="' + esc(off) + '"' : "") + (o.disabled || cs || off ? " disabled" : "") + "></button></div>";
  }
  // A settings row of the Room settings panel: icon, words, a switch.
  function Srow(icn, title, sub, on, act, args) {
    const key = R.actionKey(act, args), cs = ctlState(key), off = offReason(act);
    return '<div class="srow"><span class="ic">' + ic(icn, "sm") + '</span><div class="tx"><b>' + esc(title) + "</b><span>" + esc(sub) + '</span></div><button class="sw" role="switch" aria-checked="' + !!on + '" aria-label="' + esc(title) + '" data-act="' + act + '" data-args="' + esc(JSON.stringify(args)) + '"' +
      (cs === "busy" ? ' aria-busy="true"' : "") + (off ? ' title="' + esc(off) + '"' : "") + (cs || off ? " disabled" : "") + "></button></div>";
  }

  // ---------- icons: the crew set (24 px, 1.75 stroke, drawn with currentColor)
  const P = {
    home: '<rect x="4" y="4" width="7" height="7" rx="1.5"/><rect x="13" y="4" width="7" height="7" rx="1.5"/><rect x="4" y="13" width="7" height="7" rx="1.5"/><rect x="13" y="13" width="7" height="7" rx="1.5"/>',
    stage: '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M8 20h8M12 16v4"/>',
    questions: '<path d="M5.5 4.5h13a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H11l-4.5 3v-3h-1a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2z"/><path d="M10 9.2a2 2 0 1 1 2.9 1.8c-.6.3-.9.7-.9 1.3"/><circle cx="12" cy="14.6" r=".4" fill="currentColor"/>',
    notes: '<path d="M6 3h9l4 4v14H6z"/><path d="M15 3v4h4M9 12h7M9 16h7"/>',
    messages: '<path d="M21 4H3v13h5v3l4-3h9z"/>',
    crew: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c0-3.6 2.9-6 6.5-6s6.5 2.4 6.5 6"/><circle cx="17" cy="9" r="2.5"/><path d="M17 14c2.8 0 4.5 1.9 4.5 5"/>',
    play: '<path d="M7 5l12 7-12 7z"/>', rec: '<circle cx="12" cy="12" r="6"/>', pause: '<path d="M8 5v14M16 5v14"/>', stop: '<rect x="6" y="6" width="12" height="12" rx="2"/>',
    chevD: '<path d="M6 9l6 6 6-6"/>', chevR: '<path d="M9 6l6 6-6 6"/>', chevL: '<path d="M15 6l-6 6 6 6"/>',
    check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>', more: '<circle cx="5" cy="12" r="1.3"/><circle cx="12" cy="12" r="1.3"/><circle cx="19" cy="12" r="1.3"/>',
    eye: '<path d="M2.5 12S6 6 12 6s9.5 6 9.5 6-3.5 6-9.5 6S2.5 12 2.5 12z"/><circle cx="12" cy="12" r="2.8"/>',
    eyeoff: '<path d="M3 3l18 18M10.6 6.2A9.7 9.7 0 0 1 12 6c6 0 9.5 6 9.5 6a15 15 0 0 1-3.1 3.5M6.5 7.6A15 15 0 0 0 2.5 12S6 18 12 18c1.5 0 2.8-.4 4-.9"/>',
    plus: '<path d="M12 5v14M5 12h14"/>', x: '<path d="M6 6l12 12M18 6L6 18"/>',
    scissors: '<circle cx="6" cy="6" r="2.5"/><circle cx="6" cy="18" r="2.5"/><path d="M8 7.5L20 18M8 16.5L20 6"/>',
    proj: '<rect x="3" y="7" width="18" height="10" rx="2"/><circle cx="8.5" cy="12" r="2"/><path d="M14 11h4M14 13.5h3M6 17v2M18 17v2"/>',
    qr: '<rect x="4" y="4" width="6" height="6"/><rect x="14" y="4" width="6" height="6"/><rect x="4" y="14" width="6" height="6"/><path d="M14 14h2v2h-2zM18 14h2v6h-4M14 18v2"/>',
    vol: '<path d="M4 9.5h4l5-4v13l-5-4H4z"/><path d="M16.5 9a4 4 0 0 1 0 6M19 6.5a7.5 7.5 0 0 1 0 11"/>',
    cam: '<rect x="3" y="6" width="13" height="12" rx="2"/><path d="M16 10l5-3v10l-5-3"/>',
    phone: '<rect x="7" y="2.5" width="10" height="19" rx="2.5"/><path d="M11 18.5h2"/>',
    laptop: '<rect x="4" y="5" width="16" height="11" rx="1.5"/><path d="M2 19h20"/>',
    up: '<path d="M12 19V6M6 11l6-6 6 6"/>', pencil: '<path d="M4 20l1-4L16 5l3 3L8 19z"/>',
    trash: '<path d="M5 7h14M10 7V4h4v3M7 7l1 13h8l1-13"/>', reply: '<path d="M9 14L4 9l5-5"/><path d="M4 9h10a6 6 0 0 1 6 6v3"/>',
    send: '<path d="M21 3L10 14M21 3l-7 18-4-8-8-4z"/>', panel: '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M9 4v16"/>',
    alert: '<path d="M12 4l9 16H3z"/><path d="M12 10v4M12 17v.01"/>', flag: '<path d="M5 21V4h12l-2 4 2 4H5"/>', min: '<path d="M5 12h14"/>',
    lock: '<rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
    react: '<path d="M20.5 11A8.5 8.5 0 1 1 13 3.5"/><path d="M8.5 14a4 4 0 0 0 7 0M9 10v.01M15 10v.01M18 2v6M15 5h6"/>',
    display: '<rect x="3" y="4.5" width="18" height="12.5" rx="2.2"/><path d="M8.5 20.5h7M12 17v3.5"/>',
  };
  const ic = (n, c) => '<svg class="i ' + (c || "") + '" viewBox="0 0 24 24" aria-hidden="true">' + (P[n] || "") + "</svg>";
  // The 22 px set the dialogs (Add to Screen, sheets) were drawn with.
  const IC = {
    check: '<path d="m5 12.5 4.6 4.6L19 7.6"/>', plus: '<path d="M12 5v14M5 12h14"/>',
    display: '<rect x="3" y="4.5" width="18" height="12.5" rx="2.2"/><path d="M8.5 20.5h7M12 17v3.5"/>',
    photos: '<rect x="3.5" y="4.5" width="17" height="15" rx="2.5"/><circle cx="9" cy="10" r="1.6"/><path d="m4 17 5-4.5 3.5 3 3-2.5 4.5 4"/>',
    folder: '<path d="M3.5 7.5a2 2 0 0 1 2-2h4l2 2.2h7a2 2 0 0 1 2 2V17.5a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z"/>',
    upload: '<path d="M12 16V4.5M7.5 9 12 4.5 16.5 9M4.5 15v3.5a1.5 1.5 0 0 0 1.5 1.5h12a1.5 1.5 0 0 0 1.5-1.5V15"/>',
    pasteimage: '<rect x="5" y="4.5" width="14" height="16.5" rx="2.5"/><path d="M9 4.5v-1h6v1M9 13l2 2 4-4.5"/>',
  };
  const icon = (n, cls) => '<svg class="ic ' + (cls || "") + '" viewBox="0 0 24 24" aria-hidden="true" focusable="false" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">' + (IC[n] || "") + "</svg>";
  // Opens the shared hold-to-confirm dialog (Stop recording, Remove presenter, Start fresh, a new Layout or Screen): a tap here only asks.
  const H = (label, kind, o) => '<button type="button" class="b btn ' + (o && o.inline ? "sm" : "big wide block") + ' dangerbtn" data-local="confirm" data-val="' + kind + '"' + (o && o.disabled || (macDown() && R.needsMac(kind)) ? " disabled" : "") + (macDown() && R.needsMac(kind) ? ' title="' + R.MAC_WAIT + '"' : "") + ">" + esc(label) + "</button>";
  const initial = (s) => (String(s || "?").trim()[0] || "?").toUpperCase();
  const initials = (s) => String(s || "?").trim().split(/\s+/).slice(0, 2).map((w) => (w[0] || "").toUpperCase()).join("") || "?";
  const av = (name, role, cls) => '<span class="av ' + (cls || "") + (role === "host" ? " host" : "") + '" aria-hidden="true">' + esc(initials(name)) + "</span>";
  const isBusy = (act, args) => !!act && !!ctlState(R.actionKey(act, args));
  const seg = (items, label) => '<div class="seg-c" role="group" aria-label="' + esc(label) + '">' + items.map((i) => '<button type="button" data-local="' + i.local + '" data-val="' + i.val + '" aria-pressed="' + i.on + '">' + i.text + "</button>").join("") + "</div>";
  const knockHtml = (c) => c.knock ? '<div class="knockb" role="alert"><div class="kt"><b class="ellip">' + esc(c.knock.label) + '</b><span>wants to present</span>' + (c.knock.browser ? '<span class="kbr">' + esc(c.knock.browser) + "</span>" : "") + '</div><div class="kbtn">' +
    B("Allow", { cls: "pri", act: "allowKnock", args: { knockId: c.knock.id } }) + B("Decline", { act: "declineKnock", args: { knockId: c.knock.id } }) + "</div></div>" : "";
  // The presenter's card picture: the Mac's live thumbnail (a new URL per revision), else the monitor with the reason there is none.
  const presImg = (st, c) => { const th = R.presenterThumb(st, c); return th.has ? '<img class="thumbimg" data-pres alt="" src="' + thumbUrl(th.key, th.rev) + '">' : '<span class="thumbimg pres">' + icon("display") + '<span class="pl">' + esc(th.label) + "</span></span>"; };
  const thumbBox = (inner, on) => '<span class="tb">' + inner + (on ? '<span class="ck">' + icon("check") + "</span>" : "") + "</span>";
  const peers = () => R.peerList(state && state.hostName, cohosts, myId, dm);
  const TITLES = { more: "More", overview: "Overview", stage: "Stage", questions: "Questions", notes: "Feedback", messages: "Messages", crew: "Crew" };
  const layoutTitle = (st) => ((st.layoutCards || []).find((c) => c.selected) || {}).title || "";
  const onAirTitle = (st) => ((st.slideCards || []).find((c) => c.onAir) || {}).title || "Nothing";
  const openQs = (st) => (st.questions || []).filter((q) => q.status === "new" || q.status === "shown");
  // I44: "Invite a presenter" under the presenter card, and the presenter invites (email and state). Owner and operators only.
  function presenterInviteHtml() {
    if (!canInvitePresenter()) return "";
    return '<button type="button" class="btn block" style="margin-top:8px" data-local="invitePresenter">' + ic("plus", "sm") + 'Invite a presenter</button><div class="invmount" data-kind="presenter" aria-label="Invited presenters"></div>';
  }
  const crewHere = () => 1 + R.invitedOnly(cohosts).length;   // the owner's web console is the host, not one more person

  // ---------- the program picture: one still, shown in the Stage page and in the floating preview
  let previewSrc = "";
  const shotHtml = (st) => {
    const rw = R.recordWords(st), mac = macUp();
    // No frame address and no running clock in the markup: the section's HTML stays the same from frame to frame, so a new picture
    // never rebuilds the page around it (paintLive() puts the picture and the clock in after every render).
    return '<div class="shot"><img data-prog alt="' + (inRoom() ? "Recording" : "Program") + ' picture"' + (previewSrc ? "" : " hidden") + '><div class="prognone"' + (previewSrc ? " hidden" : "") + ">The picture shows up here once the Mac sends it.</div>" +
      '<span class="live pbadge' + (rw.on && !rw.paused && mac ? " rec" : "") + '"><i></i>' + (!mac ? "Offline" : rw.on ? esc(rw.text) + ' <span data-clock></span>' : "Live") + "</span>" +
      (mac ? "" : '<div class="paused-o">Preview paused.<br>Waiting for the Mac.</div>') + "</div>";
  };

  // ---------- the session's name (operators rename it; a moderator reads it) and the audience's reactions
  const sessionName = (st) => (titleLocal != null ? titleLocal : st.sessionName) || "Session";
  function titleHtml(st, where) {
    if (titleEdit === where) return '<input id="titleBox" class="field tbox" maxlength="' + R.TITLE_MAX + '" value="' + esc(titleDraft) + '" aria-label="Session name. Enter saves, Escape cancels." autocomplete="off">';
    return '<b class="tn">' + esc(sessionName(st)) + "</b>" + (R.can(myRole(), "rename") ? '<button type="button" class="tedit" data-local="titleedit" data-val="' + where + '" aria-label="Rename the session" title="Rename the session">' + ic("pencil", "sm") + "</button>" : "");
  }
  function startTitle(where) { if (!R.can(myRole(), "rename") || !state) return; titleEdit = where; titleDraft = sessionName(state); update(true); const b = $("titleBox"); if (b) { b.focus(); b.select(); } }
  function endTitle() { if (titleEdit) { titleEdit = null; update(true); } }
  async function saveTitle() {
    const t = R.cleanTitle(titleDraft);
    if (!R.titleOk(t)) return toast("A name is 1 to " + R.TITLE_MAX + " characters.", true);
    const prev = titleLocal; titleEdit = null;
    if (t === sessionName(state)) return update(true);
    titleLocal = t; update(true);
    const r = await api("POST", "/" + code + "/title", { title: t });
    if (!r.ok) { titleLocal = prev; toast((r.body && r.body.error) || "Couldn\u2019t rename the session.", true); update(true); return; }
    if (r.body && r.body.title) { titleLocal = r.body.title; update(true); }
  }
  function onTitle(m) { if (m && typeof m.title === "string" && m.title) { titleLocal = m.title; update(true); } }
  function onReactions(m) { if (!m) return; rx.recent = m.recent || {}; rx.total = m.total || {}; paintStrips(); }
  function onReactionSet(m) { if (!m) return; if (typeof m.enabled === "boolean") rx.enabled = m.enabled; if (R.reactionSetOk(m.emoji)) rx.emoji = m.emoji.slice(); update(true); }
  // The live strip is painted in place (a second-by-second event must not rebuild a page under a finger).
  function paintStrips() {
    R.audienceChips(rx.emoji, rx.recent, rx.total).forEach((c) => document.querySelectorAll('.rs[data-e="' + c.emoji + '"]').forEach((e) => { const b = e.querySelector("b"); const t = String(c.recent); if (b && b.textContent !== t) { b.textContent = t; e.classList.toggle("hot", c.recent > 0); } e.title = "Last 10 s: " + c.recent + ". Total: " + c.total; }));
  }
  const stripHtml = () => !rx.enabled ? '<p class="small rs-off">Audience reactions are off.</p>' : '<div class="rstrip" role="group" aria-label="Audience reactions in the last 10 seconds">' + R.audienceChips(rx.emoji, rx.recent, rx.total).map((c) => '<span class="rs' + (c.recent ? " hot" : "") + '" data-e="' + esc(c.emoji) + '" title="Last 10 s: ' + c.recent + ". Total: " + c.total + '"><span class="e">' + c.emoji + "</span><b>" + c.recent + "</b></span>").join("") + '<span class="rs-l">last 10 s</span></div>';
  const audienceSettings = () => '<div class="srow"><span class="ic">' + ic("up", "sm") + '</span><div class="tx"><b>Audience reactions</b><span>People on the ask page can send them</span></div><button type="button" class="sw" role="switch" aria-checked="' + rx.enabled + '" aria-label="Audience reactions" data-local="audon"></button></div>' +
    '<div class="slots" role="group" aria-label="The five reactions">' + rx.emoji.map((e, i) => '<button type="button" class="slot" data-local="slotpick" data-val="' + i + '" aria-label="Reaction ' + (i + 1) + ", " + esc(e) + '. Change it"' + (rx.enabled ? "" : " disabled") + '><span class="e">' + e + "</span></button>").join("") + "</div>";
  // One call for both settings: applied at once, put back with a toast if the server says no.
  async function audienceSet(patch) {
    const body = R.reactionSetBody(patch); if (!body) return toast("Pick one emoji, different from the other four.", true);
    const prev = { enabled: rx.enabled, emoji: rx.emoji.slice() };
    if (body.enabled !== undefined) rx.enabled = body.enabled; if (body.emoji) rx.emoji = body.emoji.slice(); update(true);
    const r = await api("POST", "/" + code + "/reaction-set", body);
    if (!r.ok) { rx.enabled = prev.enabled; rx.emoji = prev.emoji; toast((r.body && r.body.error) || "That did not go through.", true); update(true); return false; }
    const b = r.body || {}; if (typeof b.enabled === "boolean") rx.enabled = b.enabled; if (R.reactionSetOk(b.emoji)) rx.emoji = b.emoji.slice(); update(true); return true;
  }
  // ---------- the pages' sections. Each is filled by update(); a section is replaced only when its html changed.
  const SEC = {
    // ----- the shell
    side(st) {
      const role = myRole(), un = R.dmUnreadTotal(dm), nq = (st.questions || []).filter((q) => q.status === "new").length;
      const cnt = (id) => id === "questions" ? (nq ? '<span class="count new">' + nq + '<span class="lbl"> new</span></span>' : '<span class="count">' + openQs(st).length + "</span>")
        : id === "notes" ? '<span class="count">' + R.noteRows(notesNow(), null).length + "</span>" : id === "messages" ? (un ? '<span class="count new">' + un + "</span>" : "") : id === "crew" ? '<span class="count">' + crewHere() + "</span>" : "";
      const nav = R.navItems(role).map((i) => '<button type="button" class="ni' + (page === i.id ? " on" : "") + '" data-local="page" data-val="' + i.id + '" title="' + pageName(i.id, i.label) + '"' + (page === i.id ? ' aria-current="page"' : "") + ">" + ic(i.icon) + '<span class="lbl">' + pageName(i.id, i.label) + "</span>" + cnt(i.id) + "</button>").join("");
      const dms = peers().map((p) => '<button type="button" class="dm' + (page === "messages" && dmPeer === p.id ? " on" : "") + (p.left ? " left" : "") + '" data-local="dmopen" data-val="' + esc(p.id) + '" title="' + esc(p.name) + '">' + av(p.name, p.role, "sm") + '<span class="lbl">' + esc(p.name) + "</span>" + (p.left ? "<small>Left</small>" : p.unread ? '<i class="udot" title="Unread"></i>' : "") + "</button>").join("");
      return '<div class="side-in"><div class="sess"><picture><img class="logo-m" src="/mark.svg" alt="Greenroom" width="24" height="25"></picture><div class="tname">' + titleHtml(st, "side") + '<span class="code">' + esc(R.groupCode(code)) + "</span></div></div>" +
        '<nav class="nav" aria-label="Sections">' + nav + '</nav><div class="side-label"><span>Direct messages</span></div><div class="dms">' + dms + "</div>" +
        '<div class="me"><div class="me-row">' + av(myName(), role) + "<div><b>" + esc(myName()) + '</b><span class="r">' + (ownerMe() ? "Owner \u00B7 from the web" : R.roleLabel(role)) + '</span></div></div>' + (mySigned() === false && !demo ? '<button type="button" class="textbtn" data-local="signin">Sign in</button>' : "") + '<button type="button" class="report" data-heresay-open aria-label="App feedback"><span data-heresay-mark="currentColor"></span><span class="lbl">App feedback</span></button></div></div>' +
        (sideOpen ? '<div class="side-scrim" data-local="sideclose"></div>' : "");
    },
    top(st) {
      const role = myRole(), peer = dmPeer && peers().find((x) => x.id === dmPeer);
      const title = page === "messages" && dmPeer && layout === "phone" && peer ? peer.name : pageName(page, TITLES[page]);
      const back = page === "messages" && dmPeer && layout === "phone" ? '<button type="button" class="ibtn" data-local="dmback" aria-label="Back to messages">' + ic("chevL") + "</button>" : "";
      const pipBtn = R.pipShows(role, page, layout, false) ? '<button type="button" class="ibtn' + (pipHidden ? "" : " on") + '" data-local="piptoggle" title="' + (pipHidden ? "Show" : "Hide") + ' live preview" aria-label="' + (pipHidden ? "Show" : "Hide") + ' live preview">' + ic(pipHidden ? "eyeoff" : "eye") + "</button>" : "";
      const up = macUp();
      const conn = connShown() !== "live" ? '<span class="conn off">' + ic("alert", "sm") + '<span class="t">' + (connState === "problem" ? "Can’t reach the server" : "Reconnecting…") + "</span></span>"
        : up ? '<span class="conn on-d"><i></i>Mac connected</span>' : '<span class="conn off">' + ic("alert", "sm") + '<span class="t">Mac offline</span></span>';
      return back + '<button type="button" class="ibtn side-toggle" data-local="sidetoggle" aria-label="Toggle sidebar" aria-expanded="' + sideOpen + '">' + ic("panel") + '</button><div class="ttl"><h1>' + esc(title) + '</h1><span class="tsub">' + titleHtml(st, "top") + '</span></div><span class="sp"></span><div class="top-r">' + SEC.upchip() + pipBtn + conn + SEC.air(st) + "</div>";
    },
    // The record control: status, then (operators) Record / Pause / Resume and a chevron with Stop and Clip.
    air(st) {
      const rw = R.recordWords(st), c = R.controls(st, macUp()), off = macDown();
      const cls = off ? "off-state" : rw.on ? (rw.paused ? "paused" : "rec") : "";
      const hasT = !off && rw.on;
      const status = '<span class="seg"><i class="dot"></i><span class="lbl-air">' + esc(off ? "Status unknown" : rw.text) + "</span>" + (hasT ? '<span class="t" data-clock></span>' : "") + "</span>";
      if (!R.can(myRole(), "record")) return '<span class="air ro ' + cls + (hasT ? " has-t" : "") + '" role="status">' + status + "</span>";
      let act = null, actArgs = {}, label, icn, dis;
      if (c.mode === "idle") { act = "record"; label = "Start recording"; icn = "rec"; dis = !c.recordEnabled; }
      else if (c.mode === "recording") { act = "setPaused"; actArgs = R.pauseAction(st).args; label = c.pauseLabel; icn = st.paused ? "play" : "pause"; dis = !c.pauseEnabled; }
      else { label = c.mode === "counting" ? "Starting…" : "Saving…"; icn = "rec"; dis = true; }
      const why = off ? R.MAC_WAIT : act === "record" ? c.recordHelp : act ? c.pauseHelp : "", busy = act && ctlState(R.actionKey(act, actArgs)) === "busy";
      const main = '<button type="button" class="seg" ' + (act === "record" ? 'data-local="confirm" data-val="record" ' : act ? 'data-act="' + act + '" ' + (act === "setPaused" ? 'data-args="' + esc(JSON.stringify(actArgs)) + '" ' : "") : "") + (dis || off ? "disabled " : "") + (busy ? 'aria-busy="true" ' : "") + (why ? 'title="' + esc(why) + '"' : "") + ">" + ic(icn, "sm" + (icn === "rec" ? " fill" : "")) + '<span class="act-l">' + esc(label) + "</span></button>";
      const chev = '<button type="button" class="seg chev" data-local="recmenu" aria-label="More recording actions" aria-haspopup="menu" aria-expanded="' + recMenu + '"' + (off ? ' disabled title="' + R.MAC_WAIT + '"' : "") + ">" + ic("chevD", "sm") + "</button>";
      const cl = R.clipState(state);
      const menu = recMenu ? '<div class="recmenu" role="menu">' + (inRoom() ? "" : '<button type="button" role="menuitem" data-local="sectionopen"' + (off ? " disabled" : "") + ">" + ic("plus", "sm") + "<span>"+ R.SECTION_BUTTON +"</span></button>") +
        (R.can(myRole(), "clip") ? '<button type="button" role="menuitem" data-act="clip" data-args=\'{"minutes":2}\'' + (cl.available && macUp() ? "" : ' disabled title="' + esc(macUp() ? cl.reason : R.MAC_WAIT) + '"') + ">" + ic("scissors", "sm") + "<span>Clip last 2 min</span></button>" : "") + "</div>" : "";
      // Idle: one plain "Start recording" button (no "Not recording" next to an unlabelled dot). Recording: the clock, Pause, and Stop as
      // its own button (it opens the hold-to-confirm); the chevron keeps only Start new section and Clip.
      const stopB = c.mode === "recording" ? '<button type="button" class="seg stopseg" data-local="confirm" data-val="stop"' + (c.stopEnabled && !off ? "" : " disabled") + ">" + ic("stop", "sm") + '<span class="act-l">Stop</span></button>' : "";
      const lead = c.mode === "idle" && !off ? "" : status;
      return '<span class="air-wrap"><span class="air ' + cls + (hasT ? " has-t" : "") + (c.mode === "idle" && !off ? " idle" : "") + '">' + lead + main + stopB + chev + "</span>" + menu + "</span>";
    },
    // Sections (docs/specs/sections.md SC7, SC8): "Now: <name>", or the held name until the recording starts.
    secnow(st) {
      const rw = R.recordWords(st), n = R.sectionNow(recs, recMsNow(), rolling());
      if (!n || inRoom()) return "";
      return '<span class="secnow' + (n.held ? " held" : "") + '" role="status" title="' + esc(n.held ? R.SECTION_HELD : "The section the recording is in") + '"><span class="k">' + (n.held ? "Next" : "Now") + ':</span> <b>' + esc(n.name) + "</b></span>";
    },
    // The Sections block in the Program card: heading, one plain line, the button (live only while recording), and where the recording is now.
    secbtn(st) {
      if (!R.canSection(myRole()) || inRoom()) return "";
      const rw = R.recordWords(st), on = rw.on && macUp(), p = R.sectionPanel(recs, recMsNow(), rolling(), sectionOpen());
      const off = macDown() || !p.enabled, why = macDown() ? R.MAC_WAIT : p.enabled ? "Start a new section (S)" : R.MAC_WAIT;
      return '<div class="secblock"><b class="sech">' + R.SECTIONS_TITLE + '</b><p class="secintro">' + esc(R.SECTIONS_INTRO) + '</p><div class="secrow"><button type="button" class="b sm" data-local="sectionopen" title="' + esc(why) + '"' + (off ? " disabled" : "") + ">" + ic("plus", "sm") + "<span>" + R.SECTION_BUTTON + '</span></button><span class="secline" role="status">' + esc(p.line) + "</span></div></div>";
    },
    upchip() {
      if (isMod() || !recv || !recv.hidden || recv.phase !== "uploading") return "";
      const sm = R.recvSummary(recv.items), tot = sm.added + sm.busy + sm.waiting + sm.failed;
      return '<button type="button" class="upchip" data-local="recvopen" aria-label="Adding to Screen. Open"><i></i>' + (sm.added + 1 > tot ? tot : sm.added + 1) + "/" + tot + "</button>";
    },
    tabbar(st) {
      const role = myRole(), un = R.dmUnreadTotal(dm), nq = (st.questions || []).filter((q) => q.status === "new").length;
      return R.tabItems(role).map((t) => {
        const on = page === t.id || (t.id === "more" && (page === "messages" || page === "crew"));
        const bd = t.id === "questions" ? nq : (t.id === "messages" || t.id === "more") ? un : 0;
        return '<button type="button" class="' + (on ? "on" : "") + '" data-local="page" data-val="' + t.id + '"' + (on ? ' aria-current="page"' : "") + ">" + ic(t.icon) + "<span>" + pageName(t.id, t.label) + "</span>" + (bd ? '<span class="bd">' + (bd > 99 ? "99+" : bd) + "</span>" : "") + "</button>";
      }).join("");
    },
    // The host's "Are you sure?" with its countdown, and a presenter knocking: operators only.
    askb(st) {
      if (isMod()) return "";
      const c = R.controls(st, macUp());
      let h = knockHtml(c);
      if (c.ask) {
        const left = R.askLeft(c.ask, offset, Date.now());
        h += '<div class="askb" role="alert"><div class="at">' + esc(c.ask.title || "Are you sure?") + '</div><div class="ad">' + esc(c.ask.detail || "") + (left != null ? ' <span data-askleft>' + left + "s</span>" : "") + "</div>" +
          (c.askConfirmType ? '<div class="abtn">' + B(c.ask.keep || "Keep going", { act: "keepRecording" }) + B(c.ask.confirm || "Yes", { cls: "dng", act: c.askConfirmType, args: c.askConfirmType === "stopRecording" && room && room.takeNo ? { take: room.takeNo } : undefined, drain: R.askDrain(c.ask, offset, Date.now()) }) + "</div>" : '<div class="ad">The host is ending the session.</div>') + "</div>";
      }
      return h;
    },
    pip(st) {
      if (!R.pipShows(myRole(), page, layout, pipHidden)) return "";
      const style = pipPos ? ' style="left:' + pipPos.x + "px;top:" + pipPos.y + 'px;right:auto;bottom:auto"' : "";
      return '<div class="pip' + (pipMini ? " mini" : "") + (page === "notes" || page === "messages" ? " nudge" : "") + '"' + style + '><div class="pip-h" data-drag><b>Live preview</b><button type="button" class="ibtn" data-local="pipmini" aria-label="' + (pipMini ? "Enlarge" : "Shrink") + ' preview">' + ic(pipMini ? "plus" : "min", "sm") +
        '</button><button type="button" class="ibtn" data-local="piphide" aria-label="Hide preview">' + ic("x", "sm") + "</button></div>" + shotHtml(st) + '<div class="pip-f"><span data-ago></span><span>' + esc(layoutTitle(st)) + "</span></div></div>";
    },

    // ----- Stage (operator)
    sttabs() { return '<div class="seg-c"><button type="button" aria-pressed="' + (stageTab === "show") + '" data-local="stagetab" data-val="show">Show</button><button type="button" aria-pressed="' + (stageTab === "room") + '" data-local="stagetab" data-val="room">Room settings</button></div>'; },
    stageMain(st) {
      const cards = (st.layoutCards || []).map((c) => '<button type="button" class="lopt" aria-pressed="' + !!c.selected + '" data-local="confirm" data-val="layout:' + esc(c.id) + '"' + (isBusy("pickLayout", { preset: c.id }) ? ' aria-busy="true" disabled' : macDown() ? ' disabled title="' + R.MAC_WAIT + '"' : "") +
        '><span class="pic"><img class="thumbimg" alt="" loading="lazy" src="' + thumbUrl(c.thumb, c.thumbRev) + '"></span><span class="nm">' + esc(c.title) + '</span><span class="tick">' + ic("check") + "</span></button>").join("");
      const thumbs = (st.slideCards || []).map((c) => '<div class="thumbw' + (flashId === c.id ? " flash" : "") + '" data-sid="' + esc(c.id) + '"><button type="button" class="thumb" aria-pressed="' + !!c.onAir + '" data-local="confirm" data-val="screen:' + esc(c.id) + '"' + (isBusy("pickSlide", { slideId: c.id }) ? ' aria-busy="true" disabled' : macDown() ? ' disabled title="' + R.MAC_WAIT + '"' : "") + '><span class="pic">' + (c.isPresenter ? presImg(st, c) : '<img class="thumbimg" alt="" loading="lazy" src="' + thumbUrl(c.thumb, c.thumbRev) + '">') +
        '<span class="tick">' + ic("check") + '</span></span><span class="nm">' + esc(c.title) + '</span><span class="sub">' + R.cardSub(c) + "</span></button>" +
        (c.isPresenter ? "" : '<button type="button" class="ibtn tmore" data-local="slidesheet" data-val="' + esc(c.id) + '" aria-label="More for ' + esc(c.title) + '">' + ic("more", "sm") + "</button>") + "</div>").join("");
      const add = upload ? '<div class="drop"><b>' + esc(upload.name) + "</b><span>" + (upload.phase === "adding" ? "Adding on the Mac…" : upload.pct + "%") + "</span></div>"
        : '<button type="button" class="drop" data-local="addSlide"' + (macDown() ? ' disabled title="' + R.MAC_WAIT + '"' : "") + ">" + ic("plus") + 'Add slide<span style="font-weight:400;font-size:12px">Photo, PDF or paste</span></button>';
      const rw = R.recordWords(st);
      const sec = SEC.secbtn(st), lay = layoutTitle(st), on = (st.slideCards || []).find((c) => c.onAir);
      const inR = inRoom();
      // A room: the heading says Recording, so the badge says only how far (or that it is paused). No sections, no reactions, and
      // "Audience screen" is the settings' heading: this card is there only with something to say.
      const badge = rw.on && macUp() ? '<span class="badge live">' + (inR ? (rw.paused ? "Paused " : "") : esc(rw.text) + " ") + "<span data-clock></span></span>" : "";
      const aud = inR ? (st.showJoinCard || (st.questions || []).some((x) => x.status === "shown") || activityHtml() ? '<div class="tc t-sand"><h3>On screen now</h3>' + roomScreenHtml(st, true) + "</div>" : "")
        : '<div class="tc t-honey"><h3>Audience</h3>' + stripHtml() + '</div><div class="tc t-sand"><h3>Audience screen</h3>' + roomScreenHtml(st, true) + "</div>";
      const trio = (sec ? '<div class="tc t-sage">' + sec + "</div>" : "") + aud;
      return '<div class="in"><div class="card prog"><div class="prog-h"><b>' + (inR ? "Recording" : "Program") + "</b>" + badge + '<span class="sp"></span><span class="muted ago" data-ago></span></div>' + shotHtml(st) +
        '<div class="prog-f">' + (lay ? "<span>Layout: " + esc(lay) + "</span>" : "") + (on && (!st.room || st.roomShown) ? "<span>Showing " + esc(on.title) + "</span>" : "") + "</div></div>" +
        (trio ? '<div class="trio">' + trio + "</div>" : "") +
        (st.room ? "" : '<div class="sec blk"><div class="sec-h"><h3>Layout</h3><span>Pick one</span></div><div class="lopts">' + cards + "</div></div>") +
        // A room has no layouts and no slides of its own: only the laptops that are connected (day 18).
        (st.room && !thumbs ? "" : '<div class="sec blk"><div class="sec-h"><h3>' + (st.room ? "Laptops" : "On screen") + "</h3><span>" + (st.room ? "Whose screen to show" : "What fills the picture") + '</span></div><div class="thumbs">' + thumbs + (st.room ? "" : add) + "</div></div>") + "</div>";
    },
    stageRoom(st) {   // presenter invites (I44) sit in its Presenter section: `presenterInviteHtml`
      const p = st.presenter || {}, c = R.controls(st, macUp());
      const tiles = R.tiles(st, macUp()).tiles, T = (id) => tiles.find((x) => x.id === id);
      const pj = T("projector"), jc = T("joincard");
      const pres = '<div class="pres"><div style="display:flex;gap:12px;align-items:center">' + av(p.text && p.connected ? String(p.text).split(" · ")[0] : "?", "", "lg") + "<div><b>" + esc(String(p.text || "No presenter").split(" · ")[0] || "No presenter") + '</b><div class="muted" style="font-size:13px">' + esc(p.connected ? (st.room ? (st.roomShown ? "Their screen is shared" : "Connected, not shared") : p.stats || "Presenting on the audience screen") : "Add someone to share their screen.") + "</div></div>" + (p.inRecording ? '<span class="badge live">In the recording</span>' : "") + "</div>" +
        (c.usePresentationEnabled && !(st.room ? st.roomShown : p.inRecording) ? '<div class="btns">' + B(st.room ? "Show their screen" : "Put the screen in the recording", { act: "usePresentation", cls: "sm" }) + "</div>" : "") +
        (p.connected ? '<div class="btns">' + (st.room && !st.roomShown ? "" : B(st.room ? "Stop sharing" : "Stop presenting", { act: "stopPresenting", two: true, sure: "Sure? Stop", disabled: !c.stopPresentingEnabled, cls: "sm" })) + (c.removePresenterEnabled ? H("Remove\u2026", "removePresenter", { inline: true }) : "") + "</div>" : "") + "</div>";
      const mics = st.microphones || [], hasDef = mics.some((m) => m.id === "");
      const opts = (hasDef ? "" : '<option value="">System default</option>') + mics.map((m) => '<option value="' + esc(m.id) + '"' + (m.id === st.micSelection ? " selected" : "") + ">" + esc(m.name || "System default") + "</option>").join("");
      const meter = (k, lab) => '<div class="meter" role="img" aria-label="' + esc(lab) + ' level" data-meter="' + k + '"><i></i></div>';
      const camIcon = (n) => /phone|iphone/i.test(n) ? "phone" : /mac|built|laptop/i.test(n) ? "laptop" : "cam";
      return (macUp() ? "" : '<p class="why">Waiting for the Mac</p>') +
        '<div class="rsec"><h3>Presenter</h3>' + knockHtml(c) + pres + '<button type="button" class="btn block" style="margin-top:12px" data-local="addPresenter">' + ic("qr", "sm") + "Add a presenter</button>" + presenterInviteHtml() + "</div>" +
        '<div class="rsec"><h3>Audience screen</h3>' + (pj ? Srow("proj", inRoom() ? pj.title.replace(/^Audience screen:\s*(.)/, (m, c) => c.toUpperCase()) : pj.title, pj.on ? "On" : "Opens on the Mac’s second screen", pj.on, pj.act, pj.args) : "") + (jc ? Srow("qr", "Join card", joinCardSub(st), jc.on, jc.act, jc.args) : "") + "</div>" +
        (inRoom() ? "" : '<div class="rsec"><h3>Audience reactions</h3>' + audienceSettings() + "</div>") +
        '<div class="rsec"><h3>Cameras</h3>' + ((st.cameras || []).map((cm) => Srow(camIcon(cm.name), cm.name, cm.on ? "On" : "Off", cm.on, "setCamera", { cameraId: cm.id, on: !cm.on })).join("") || '<p class="muted" style="font-size:13px">No cameras yet.</p>') + (st.cameraNote ? '<p class="small warn">' + esc(st.cameraNote) + "</p>" : "") + "</div>" +
        '<div class="rsec"><h3>Sound</h3><div class="srow" style="display:block"><label for="micSel" style="font-weight:600;display:block;margin-bottom:8px">Microphone</label><select id="micSel" class="field" data-pick="pickMic"' + (macDown() ? " disabled" : "") + ">" + opts + "</select>" + meter("microphone", "Microphone") + "</div>" +
        Srow("vol", "Mac sound", st.recordsMacSound ? "Recorded with the video" : "Play the Mac’s audio in the room", st.macSound, "setMacSound", { on: !st.macSound }) + meter("macSound", "Mac sound") +
        (st.phoneMic ? '<div class="srow" style="display:block"><b>' + esc(st.phoneMic) + '</b><span class="muted" style="font-size:13px;display:block">Recorded on its own track</span>' + meter("phoneMic", st.phoneMic) + "</div>" : "") + "</div>" +
        (R.can(myRole(), "clip") ? '<div class="rsec"><h3>Clip</h3><div class="muted" style="font-size:13px">Save the last few minutes. It is in Recordings after the session.</div><div class="clips">' + R.clipMinutes(st).map((m) => B(m + " min", { act: "clip", args: { minutes: m }, disabled: !R.clipState(st).available, title: R.clipState(st).available ? "" : R.clipState(st).reason })).join("") + "</div></div>" : "");
    },

    // ----- Overview (moderator): equal cards, no picture
    overview(st) {
      const rw = R.recordWords(st), oq = R.questionCard(st, qMode, Date.now() + offset), top = oq.open.slice(0, 3);
      const notes = R.noteRows(notesNow(), { id: myId }).slice(-3);
      const ps = R.presenterShort(st);
      const go = (p, extra) => '<button type="button" class="more" data-local="page" data-val="' + p + '">Open ' + ic("chevR", "sm") + "</button>";
      const live = '<section class="card ocard"><div class="ocard-h"><h3>Live</h3><span class="sp"></span>' + (macUp() ? '<span class="badge live">Mac connected</span>' : '<span class="badge">Mac offline</span>') + "</div>" +
        '<div class="stat"><b>' + esc(macDown() ? "Status unknown" : rw.text) + "</b>" + (macUp() && rw.on ? '<span class="mono" data-clock></span>' : "") + "</div>" +
        (st.room ? "" : '<div class="lrow"><div class="tx"><b>Layout</b><span>' + esc(layoutTitle(st) || "None yet") + "</span></div></div>") + '<div class="lrow"><div class="tx"><b>Presenting</b><span>' + esc(ps.state === "live" ? ps.text + (st.room ? (st.roomShown ? ", screen shared" : ", connected") : ", on the audience screen") : "Nobody is presenting") + "</span></div></div>" +
        '<div class="onscreen-mini"><span class="eyebrow">Question on screen</span><p>' + (oq.onScreen ? esc(oq.onScreen.text) : "No question on screen.") + "</p>" + (oq.onScreen ? shownByHtml(oq.onScreen.id) : "") + "</div>" + activityHtml() + '<div class="foot"><span class="muted" style="font-size:13px">' + ic("lock", "sm") + " The picture is for operators only.</span></div></section>";
      const nq = (st.questions || []).filter((q) => q.status === "new").length;
      const jcTile = R.can(myRole(), "joinCard") ? R.tiles(st, macUp()).tiles.find((x) => x.id === "joincard") : null;
      const qc = '<section class="card ocard"><div class="ocard-h"><h3>Questions</h3>' + (nq ? '<span class="count new" style="margin:0">' + nq + " new</span>" : "") + '<span class="sp"></span>' + go("questions") + '</div><div class="stat"><b>' + oq.openCount + "</b><span>open</span></div>" +
        (jcTile ? Srow("qr", "Join card", joinCardSub(st), jcTile.on, jcTile.act, jcTile.args) : "") +
        top.map((r) => '<button type="button" class="lrow" data-local="page" data-val="questions">' + (r.showsVotes ? '<span class="votes" style="width:40px">' + ic("up", "sm") + "<b>" + r.votes + "</b></span>" : "") + '<div class="tx"><b>' + esc(r.text) + "</b><span>" + esc(r.meta) + "</span></div></button>").join("") + "</section>";
      const nc = '<section class="card ocard"><div class="ocard-h"><h3>Feedback</h3><span class="sp"></span>' + go("notes") + "</div>" + (notes.map((n) => {
        const tr = R.topReaction(n.reactions);
        return '<div class="lrow">' + av(n.name, n.isHost ? "host" : "", "sm") + '<div class="tx"><b>' + esc(n.label) + ' <span class="mono faint" style="display:inline;font-weight:500;font-size:12px">' + esc(n.time) + "</span></b><span>" + esc(n.text) + "</span></div>" + (tr ? '<span class="xr static" title="' + esc(tr.who) + '"><span class="e">' + tr.emoji + "</span><b>" + tr.count + "</b></span>" : "") + "</div>";
      }).join("") || '<p class="muted" style="margin:0">No feedback yet.</p>') + '<div class="foot"><input class="field" id="quickNote" placeholder="Add feedback for the crew" aria-label="Add feedback for the crew" value="' + esc(qnDraft) + '"><button type="button" class="btn" data-local="quickNote">Add</button></div></section>';
      const un = R.dmUnreadTotal(dm), pl = peers().filter((p) => p.last).slice(0, 3);
      const mc = '<section class="card ocard"><div class="ocard-h"><h3>Messages</h3>' + (un ? '<span class="count new" style="margin:0">' + un + " unread</span>" : "") + '<span class="sp"></span>' + go("messages") + "</div>" +
        (pl.map((p) => '<button type="button" class="lrow" data-local="dmopen" data-val="' + esc(p.id) + '">' + av(p.name, p.role, "sm") + '<div class="tx"><b>' + esc(p.name) + "</b><span>" + esc(p.last.text) + "</span></div>" + (p.unread ? '<i class="udot"></i>' : "") + "</button>").join("") || '<p class="muted" style="margin:0">No messages yet.</p>') + "</section>";
      const crewList = R.invitedOnly(cohosts), ops = crewList.filter((c) => R.roleOf(c.role) === "operator").length, mods = crewList.length - ops;
      const cc = '<section class="card ocard"><div class="ocard-h"><h3>Crew</h3><span class="sp"></span>' + go("crew") + '</div><div class="stat"><b>' + crewHere() + '</b><span>here now</span></div><div class="muted" style="font-size:13px;margin-bottom:12px">Host ' + esc(st.hostName || "Host") + " · " + ops + " operator" + (ops === 1 ? "" : "s") + " · " + mods + " moderator" + (mods === 1 ? "" : "s") + '</div><div style="display:flex;gap:8px;flex-wrap:wrap">' +
        av(st.hostName || "Host", "host") + cohosts.slice(0, 9).map((c) => av(c.label || c.name || "Crew", R.roleOf(c.role))).join("") + "</div></section>";
      const ac = inRoom() ? "" : '<section class="card ocard"><div class="ocard-h"><h3>Audience</h3></div><div class="aud-h"><b>Reactions right now</b></div>' + stripHtml() + '<div style="margin-top:12px">' + audienceSettings() + "</div></section>";
      return '<div class="page-h"><div><h2>Overview</h2><p>' + esc(sessionName(st)) + ' · code <span class="mono">' + esc(R.groupCode(code)) + '</span></p></div></div><div class="grid">' + live + qc + nc + mc + cc + ac + "</div>";
    },

    // ----- Questions
    qtop(st) {
      const c = R.questionCard(st, qMode, Date.now() + offset);
      let h = "";
      if (c.onScreen) {
        const r = c.onScreen;
        h += '<div class="screen-banner" data-local="qselect" data-val="' + esc(r.id) + '"><div class="tx"><span class="eyebrow"><i></i>On the audience screen now</span><p>' + esc(r.text) + '</p><div class="by">' + esc(r.meta) + "</div>" + shownByHtml(r.id) + (editingChip(r.id) ? '<div class="by">' + editingChip(r.id) + "</div>" : "") + "</div>" +
          B("Hide", { act: "question", args: { action: "hide", questionId: r.id }, cls: "sm" }) + B("Answered", { act: "question", args: { action: "answered", questionId: r.id }, cls: "sm pri" }) + "</div>";
      }
      h += cnoteHtml();
      h += '<div class="q-bar"><div class="seg-c" role="group" aria-label="Piles"><button type="button" data-local="qpile" data-val="open" aria-pressed="' + (qPile === "open") + '">Open <span class="n">' + c.openCount + '</span></button><button type="button" data-local="qpile" data-val="answered" aria-pressed="' + (qPile === "answered") + '">Answered <span class="n">' + c.answeredCount + "</span></button></div>" +
        '<div class="q-tools">' + (c.showsSwitch && qPile === "open" ? seg([{ local: "qmode", val: "top", on: c.mode === "top", text: "Top" }, { local: "qmode", val: "new", on: c.mode === "new", text: "New" }], "Order") : "") +
        '<button type="button" class="ibtn kbbtn" data-local="kbhelp" title="Keyboard shortcuts" aria-label="Keyboard shortcuts"><span class="kbd">?</span></button><button type="button" class="ibtn" data-local="qmenusheet" title="More about questions" aria-label="More about questions">' + ic("more") + "</button></div></div>";
      if (st.questionsNote) h += '<p class="small">' + esc(st.questionsNote) + "</p>";
      if (st.questionsProblem) h += '<p class="small err-t">' + esc(st.questionsProblem) + "</p>";
      return h;
    },
    qrows(st) {
      const c = R.questionCard(st, qMode, Date.now() + offset), rows = qPile === "open" ? c.open : c.answered, total = c.openCount + c.answeredCount;
      let h = rows.map((r) => {
        const sel = layout !== "phone" && qSel === r.id, ans = qPile === "answered";
        const act = ans ? B("Reopen", { act: "question", args: { action: "reopen", questionId: r.id }, cls: "sm" })
          : B("Show", { act: "question", args: { action: "show", questionId: r.id }, cls: "sm" }) + '<button type="button" class="ibtn" data-act="question" data-args="' + esc(JSON.stringify({ action: "answered", questionId: r.id })) + '" title="Mark answered" aria-label="Mark answered">' + ic("check") + "</button>";
        return '<div class="qrow' + (sel ? " sel" : "") + '" data-local="qselect" data-val="' + esc(r.id) + '" data-qid="' + esc(r.id) + '" tabindex="0" role="button" aria-label="' + esc(r.text) + '">' +
          (r.showsVotes ? '<span class="votes">' + ic("up", "sm") + "<b>" + r.votes + "</b></span>" : "") + '<div class="tx"><p>' + esc(r.text) + '</p><div class="meta"><span>' + esc(r.meta) + "</span>" + (r.reply ? '<span class="badge">Replied</span>' : "") + editingChip(r.id) + '</div></div><div class="acts">' + act +
          '<button type="button" class="ibtn" data-local="qsheet" data-val="' + esc(r.id) + '" title="More" aria-label="More actions">' + ic("more") + "</button></div></div>";
      }).join("");
      if (!rows.length) h = '<div class="empty"><span class="eic">' + ic(qPile === "open" ? "questions" : "check") + "</span><b>" + esc(R.questionEmpty(qPile, total)) + "</b><p>" + (qPile === "open" ? "New questions from the room land here. You can also add one yourself above." : "Questions you mark answered move here.") + "</p></div>";
      if (qUndo && qUndo.until > Date.now()) h += '<div class="undo"><span class="grow">Question deleted</span>' + B("Undo", { act: "question", args: { action: "restore", questionId: qUndo.id }, cls: "sm" }) + "</div>";
      return h;
    },
    qdetail(st) {
      const c = R.questionCard(st, qMode, Date.now() + offset);
      const r = (c.onScreen && c.onScreen.id === qSel ? c.onScreen : null) || c.open.find((x) => x.id === qSel) || c.answered.find((x) => x.id === qSel);
      if (!r) return '<div class="empty"><span class="eic">' + ic("questions") + "</span><b>Select a question</b><p>See the full text, reply privately to who asked, or put it on the audience screen.</p>" + '<p class="muted" style="font-size:13px"><span class="kbd">j</span> <span class="kbd">k</span> to move, <span class="kbd">?</span> for all shortcuts</p></div>';
      const onS = c.onScreen && c.onScreen.id === r.id, ans = c.answered.some((x) => x.id === r.id), editing = qEdit === r.id;
      const q = (st.questions || []).find((x) => x.id === r.id) || {};
      const A = (action, label, o) => B(label, Object.assign({ act: "question", args: { action, questionId: r.id } }, o));
      const main = onS ? A("hide", "Hide from screen") + A("answered", "Mark answered", { cls: "pri" }) : ans ? A("show", "Show again", { cls: "pri" }) + A("reopen", "Reopen") : A("show", "Show on screen", { cls: "pri" }) + A("answered", "Mark answered");
      const body = editing ? '<textarea class="field" id="qEditBox" rows="4" style="margin:16px 0 8px" maxlength="' + (R.QUESTION_MAX + 40) + '" aria-label="The question’s words">' + esc(qEditDraft) + '</textarea><p class="small count"><span id="qEditCount" class="' + (R.cleanQuestion(qEditDraft).length > R.QUESTION_MAX ? "err-t" : "") + '">' + R.cleanQuestion(qEditDraft).length + "</span> / " + R.QUESTION_MAX + ' · The new words show everywhere, for everyone.</p><div class="btnrow">' + B("Save", { local: "editSave", cls: "pri sm" }) + (q.status === "new" ? B("Save and show", { local: "editSaveShow", cls: "pri sm" }) : "") + B("Cancel", { local: "editCancel", cls: "sm" }) + "</div>"
        : "<h3>" + esc(r.text) + "</h3>";
      return '<span class="badge ' + (onS ? "live" : "") + '">' + (onS ? "On the audience screen" : ans ? "Answered" : "Open") + "</span>" + editingChip(r.id) + (onS ? shownByHtml(r.id) : "") + body +
        '<dl class="dl">' + (r.name ? "<dt>Asked by</dt><dd>" + esc(r.name) + "</dd>" : "") + (r.showsVotes ? '<dt>Votes</dt><dd class="mono">' + r.votes + "</dd>" : "") + "<dt>When</dt><dd>" + esc(r.meta.split(" · ").slice(-1)[0] || "") + "</dd></dl>" +
        '<div class="btnrow">' + main + "</div>" +
        (ans ? "" : '<div class="dsec"><h4>Reply privately' + (r.name ? " to " + esc(r.name) : "") + '</h4><textarea class="field" id="qReplyBox" rows="3" maxlength="' + R.REPLY_MAX + '" placeholder="' + (r.name ? "Only " + esc(r.name) + " sees this" : "Only the person who asked sees this") + '. Empty takes it back.">' + esc(qDraft) + '</textarea><div class="btnrow" style="margin-top:8px">' + B("Send privately", { local: "replySend", cls: "sm" }) + "</div></div>") +
        '<div class="dsec"><div class="btnrow">' + B("Edit", { local: "edit", val: r.id, cls: "sm" }) + A("remove", "Delete", { cls: "sm dangerlink" }) + "</div></div>";
    },

    // ----- Notes
    notesList(st) {
      const rows = R.noteRowsWith(notesNow(), outbox, { id: myId, role: myRole(), name: myName() }, {});
      const clip = R.can(myRole(), "clip") ? '<span class="muted" style="font-size:13px">Clip last ' + R.clipMinutes(state).map((m) => '<button type="button" class="btn link" data-act="clip" data-args=\'{"minutes":' + m + "}\'" + (R.clipState(state).available && macUp() ? "" : ' disabled title="' + esc(macUp() ? R.clipState(state).reason : R.MAC_WAIT) + '"') + ">" + m + "</button>").join(" · ") + " min</span>" : "";
      let h = '<div class="feed-in"><div class="page-h" style="margin-bottom:0"><div><h2 style="font-size:20px">Feedback</h2><p style="font-size:13px">One thread for the host and the crew. Saved with the session.</p></div>' + clip + '</div><div class="sep">Today</div>';
      h += rows.map((r, i) => noteRow(r, rows[i - 1])).join("");
      if (!rows.length) h += '<div class="empty"><span class="eic">' + ic("notes") + "</span><b>No feedback yet</b><p>Everyone on the crew sees all of it.</p></div>";
      if (nUndo && nUndo.until > Date.now()) h += '<div class="delrow">Feedback deleted. ' + B("Undo", { local: "noteRestore", val: nUndo.id, cls: "link" }) + "</div>";
      return h + "</div>";
    },
    notesHint() {
      const rw = R.recordWords(state), on = macUp() && rw.on;
      return "<span>Enter to send · Shift+Enter for a new line</span><span>" + (on ? 'Stamped at <span class="mono" data-clock></span> in the take' : "Not recording, no take time") + "</span>";
    },

    // ----- Messages
    convs() {
      const rows = peers().map((p) => '<button type="button" class="conv' + (dmPeer === p.id ? " on" : "") + '" data-local="dmopen" data-val="' + esc(p.id) + '">' + av(p.name, p.role, "lg") + '<div class="tx"><b>' + esc(p.name) + ' <span class="badge">' + (p.left ? "Left" : R.roleLabel(p.role)) + "</span></b><span>" + (p.left ? "Left the session" : p.last ? (p.last.mine ? "You: " : "") + esc(p.last.text) : "No messages yet") + "</span></div>" + (p.unread ? '<i class="udot" aria-label="' + p.unread + ' unread"></i>' : "") + "</button>").join("");
      return "<h4>Conversations</h4>" + rows;
    },
    dmhead() {
      const p = dmPeer ? peers().find((x) => x.id === dmPeer) : null;
      if (!p) return "";
      return av(p.name, p.role, "lg") + "<div><b>" + esc(p.name) + '</b> <span class="badge">' + (p.left ? "Left" : R.roleLabel(p.role)) + '</span><div class="sub">' + (p.left ? "Left the session" : "Private, saved with the session") + "</div></div>";
    },
    dmbody() {
      const p = dmPeer ? peers().find((x) => x.id === dmPeer) : null;
      if (!p) return '<div class="feed-in"><div class="empty" style="margin-top:96px"><span class="eic">' + ic("messages") + "</span><b>Pick a conversation</b><p>Messages here are private between two people.</p></div></div>";
      const th = R.dmThreadWith(dm.threads[p.id], outbox, p.id, myId);
      if (!th.length) return '<div class="feed-in"><div class="empty" style="margin-top:48px"><span class="eic">' + ic("lock") + "</span><b>Private between the two of you.</b><p>" + esc(R.DM_EMPTY) + "</p></div></div>";
      return '<div class="feed-in"><div class="bub-t">Today</div>' + th.map((m) => '<div class="bub-row ' + (m.from === myId ? "mine" : "") + (m.pending ? " pend" : "") + '"><div class="bub">' + esc(m.text) + "</div></div>" + (m.pending ? pendHtml(m) : '<div class="bub-meta" style="' + (m.from === myId ? "text-align:right" : "") + '">' + esc(R.wallClock(m.at)) + "</div>")).join("") + "</div>";
    },

    // ----- Crew
    crew(st) {
      const row = (id, name, role, me, owner, avName) => '<div class="tr"><div class="who">' + av(avName || name, role) + '<div style="min-width:0"><b>' + esc(name) + '</b></div></div><div class="c c-role"><span class="badge ' + (role === "host" || owner ? "host" : "") + '">' + (owner ? "Owner" : R.roleLabel(role)) + "</span>" + (me && !owner ? ' <span class="badge you">You</span>' : "") + '</div><div class="c c-msg" style="text-align:right">' + (me || owner ? "" : '<button type="button" class="btn sm" data-local="dmopen" data-val="' + esc(id) + '">' + ic("messages", "sm") + "Message</button>") + "</div></div>";
      const crewList = R.invitedOnly(cohosts), ops = crewList.filter((c) => R.roleOf(c.role) === "operator").length, mods = crewList.length - ops;
      return '<div class="page-h"><div><h2>Crew</h2><p>' + crewHere() + " here: host, " + ops + " operator" + (ops === 1 ? "" : "s") + ", " + mods + " moderator" + (mods === 1 ? "" : "s") + '</p></div>' + (inviteRoles().length ? '<button type="button" class="b pri" data-local="invite">' + ic("plus", "sm") + "Invite</button>" : "") + '</div>' +
        '<div class="invmount" data-kind="crew" aria-label="Pending invites"></div>' + '<div class="seats"><div class="seat"><b>' + ops + "/" + R.SEATS.operator + "</b><span>Operators<br>run the show</span></div><div class=\"seat\"><b>" + mods + "</b><span>Moderators<br>look after questions</span></div><div class=\"seat\"><b>1</b><span>Host " + esc(st.hostName || "") + "<br>on the Mac</span></div></div>" +
        '<div class="table tr3" role="table"><div class="tr th" role="row"><div>Name</div><div>Role</div><div></div></div>' + row(R.HOST_ID, st.hostName || "Host", "host", false) + cohosts.map((c) => row(c.id, c.label || c.name || "Crew", R.roleOf(c.role), c.id === myId, !!c.owner, c.name)).join("") + "</div>";
    },
    // ----- More (an operator's phone)
    more(st) {
      const un = R.dmUnreadTotal(dm), cl = R.clipState(st), can = R.can(myRole(), "clip");
      return '<div class="page-h"><div><h2>More</h2><p>' + esc(st.sessionName || "") + "</p></div></div>" +
        '<div class="card"><button type="button" class="lrow bigrow" data-local="page" data-val="messages">' + ic("messages") + '<div class="tx"><b>Messages</b><span>Private, one to one</span></div>' + (un ? '<span class="count new" style="margin:0">' + un + "</span>" : "") + ic("chevR", "sm") + "</button>" +
        '<button type="button" class="lrow bigrow" data-local="page" data-val="crew">' + ic("crew") + '<div class="tx"><b>Crew</b><span>' + crewHere() + " here</span></div>" + ic("chevR", "sm") + "</button>" +
        (can ? '<button type="button" class="lrow bigrow" data-act="clip" data-args=\'{"minutes":2}\'' + (cl.available && macUp() ? "" : ' disabled title="' + esc(macUp() ? cl.reason : R.MAC_WAIT) + '"') + ">" + ic("scissors") + '<div class="tx"><b>Clip last 2 min</b><span>Saved to Recordings</span></div></button>' : "") +
        '<button type="button" class="lrow bigrow" data-heresay-open><span data-heresay-mark="currentColor"></span><div class="tx"><b>App feedback</b><span>Tell the Greenroom team</span></div></button></div>';
    },
  };
  // The notes thread row: who, when, the words, reactions, and (the author's) edit and delete.
  // True while the Mac says a take is rolling (the same test the notes box uses for "Stamped at"): only then can a note end on the take's clock.
  const macRolling = () => { const rw = R.recordWords(state); return macUp() && rw.on; };
  function noteRow(r, prev) {
    const run = prev && prev.name === r.name && prev.isMe === r.isMe && !prev.pending && !r.pending;
    const editing = nEdit === r.id;
    if (editing) return '<div class="nrow first">' + av(r.name, r.isHost ? "host" : "", "sm") + '<div class="body"><textarea class="field" id="nEditBox" rows="2" maxlength="' + (R.NOTE_MAX + 40) + '" aria-label="Edit the feedback">' + esc(nEditDraft) + '</textarea><div class="btnrow" style="margin-top:8px">' + B("Save", { local: "noteEditSave", cls: "pri sm" }) + B("Cancel", { local: "noteEditCancel", cls: "sm" }) + '<span class="faint" style="font-size:12px;align-self:center">Enter saves, Esc cancels</span></div></div></div>';
    const tools = r.canEdit && !r.pending ? '<button type="button" class="ibtn more-p" data-local="notemore" data-val="' + esc(r.id) + '" aria-label="Feedback actions">' + ic("more") + '</button><div class="tools">' + (r.canEnd && macRolling() && !inRoom() ? '<button type="button" class="ibtn txt" data-local="noteEnd" data-val="' + esc(r.id) + '" title="Make this feedback a section that ends now" aria-label="This feedback ends now">Ends now</button>' : r.ends ? '<button type="button" class="ibtn txt" data-local="noteEndClear" data-val="' + esc(r.id) + '" title="Make this a single moment again" aria-label="Take the end back">Open again</button>' : "") + '<button type="button" class="ibtn" data-local="noteEdit" data-val="' + esc(r.id) + '" title="Edit" aria-label="Edit feedback">' + ic("pencil", "sm") + '</button><button type="button" class="ibtn" data-local="noteDelete" data-val="' + esc(r.id) + '" title="Delete" aria-label="Delete feedback">' + ic("trash", "sm") + "</button></div>" : "";
    const head = run ? "" : '<div class="nhead"><b>' + esc(r.label === "You" ? r.name : r.label) + "</b>" + (r.isHost ? '<span class="badge host">Host</span>' : "") + (r.isMe ? '<span class="badge you">You</span>' : "") + '<span class="tm">' + esc(r.time) + "</span>" + (r.take ? '<span class="tchip" title="Time into the take">' + esc(r.takeText) + "</span>" : "") + (r.edited ? '<span class="edited">edited</span>' : "") + "</div>";
    return '<div class="nrow ' + (run ? "" : "first") + (r.pending ? " state" : "") + '" data-nid="' + esc(r.id) + '">' + (run ? '<span class="gut"><span>' + esc(r.time) + "</span></span>" : av(r.name, r.isHost ? "host" : "", "sm")) + '<div class="body">' + head + '<p class="ntext">' + esc(r.text) + (run && r.edited ? ' <span class="edited">edited</span>' : "") + "</p>" + (r.pending ? pendHtml(r) : reactionRow(r)) + "</div>" + tools + "</div>";
  }
  function reactionRow(r) {
    const chips = R.reactionChips(r.reactions, myId), open = rxOpen === r.id;
    const c = chips.map((x) => '<button type="button" class="xr' + (x.mine ? " mine" : "") + '" data-local="react" data-val="' + esc(r.id + "|" + x.id) + '" aria-pressed="' + x.mine + '" data-who="' + esc(x.who) + '" title="' + esc(x.who) + '" aria-label="' + esc(x.label + ", " + x.count + ", " + x.who + (x.mine ? ". Press to take yours back" : ". Press to add yours")) + '"><span class="e">' + x.emoji + "</span><b>" + x.count + "</b></button>").join("");
    const pick = open ? '<div class="xr-pick" role="menu">' + R.reactionChoices(r.reactions, myId).map((x) => '<button type="button" role="menuitemcheckbox" aria-checked="' + x.mine + '" class="' + (x.mine ? "mine" : "") + '" data-local="react" data-val="' + esc(r.id + "|" + x.id) + '"><span class="e">' + x.emoji + "</span><span>" + x.label + "</span></button>").join("") + "</div>" : "";
    return '<div class="xr-row' + (chips.length ? "" : " none") + '">' + c + '<span class="xr-wrap"><button type="button" class="xr add" data-local="reactpick" data-val="' + esc(r.id) + '" aria-haspopup="menu" aria-expanded="' + open + '" aria-label="Add a reaction">' + ic("react", "sm") + "</button>" + pick + "</span></div>";
  }

  // ---------- the pages: skeletons with the sections the page fills (scrolling containers live in the skeleton, not in a replaced section)
  const COMPOSE_N = '<div class="composer"><div class="composer-in"><div class="cbox"><textarea id="noteBox" rows="1" maxlength="' + (R.NOTE_MAX + 40) + '" placeholder="Write feedback for the crew" aria-label="Write feedback"></textarea><button type="button" class="sendb" data-local="noteSend" aria-label="Send feedback">' + ic("send") + '</button></div><div class="chint" data-sec="notesHint"></div></div></div>';
  const COMPOSE_D = '<div id="dmComp" class="composer" hidden><div class="composer-in"><div class="cbox" id="dmCbox"><textarea id="dmBox" rows="1" maxlength="' + (R.DM_MAX + 40) + '" aria-label="Write a message"></textarea><button type="button" id="dmSendBtn" class="sendb" data-local="dmSend" aria-label="Send message">' + ic("send") + '</button></div><div class="chint"><span id="dmWhy" hidden></span><span id="dmHint">Enter to send · Shift+Enter for a new line</span></div></div></div>';
  const QADD = '<div class="addq"><input class="field" id="qAddBox" maxlength="' + R.QUESTION_MAX + '" autocomplete="off" enterkeyhint="send" placeholder="Add a question" aria-label="Add a question"><button type="button" class="btn primary" data-local="qaddSend">' + ic("plus", "sm") + "Add</button></div>";
  const PAGES = {
    stage: () => '<div class="stage tab-show" id="stagewrap"><div class="st-tabs" data-sec="sttabs"></div><div class="stage-main" data-sec="stageMain"></div><aside class="stage-room" data-sec="stageRoom" aria-label="Room settings"></aside></div>',
    overview: () => '<div class="page" data-sec="overview"></div>',
    questions: () => '<div class="page fill qpage"><div class="q-wrap"><div class="q-list"><div class="q-top">' + QADD + '<div data-sec="qtop"></div></div><div class="q-rows" data-sec="qrows"></div></div><aside class="q-detail" data-sec="qdetail" aria-label="Question detail"></aside></div></div>',
    notes: () => '<div class="page fill"><div class="feed" data-sec="notesList" data-stick="1"></div>' + COMPOSE_N + "</div>",
    messages: () => '<div class="page fill"><div class="msgwrap" id="msgwrap"><div class="convlist" data-sec="convs"></div><div class="thread"><div class="thread-head" data-sec="dmhead"></div><div class="feed" data-sec="dmbody" data-stick="1"></div>' + COMPOSE_D + "</div></div></div>",
    crew: () => '<div class="page" data-sec="crew"></div>',
    more: () => '<div class="page" data-sec="more"></div>',
  };

  // ---------- the shell: one build per role and per phone or not; pages are built on every page change
  const isPhoneShell = () => layout === "phone";
  function shellNow() { return R.shellFor(window.innerWidth, window.innerHeight); }
  function bodyMode(l) { document.body.classList.toggle("con", !!l); document.body.classList.toggle("con-phone", l === "phone"); document.body.classList.toggle("con-mod", !!l && isMod()); }
  function buildLayout(force) {
    const want = shellNow();
    if (!force && want === layout && builtRole === myRole()) return;
    const was = layout; layout = want; builtRole = myRole(); bodyMode(want);
    if (demo && !page) page = (/[?&#]page=([a-z]+)/.exec(location.search + location.hash) || [])[1] || null;   // demo only: #demo&page=questions
    if (demo && !dmPeer) { const w = (/[?&#]dm=(\w+)/.exec(location.search + location.hash) || [])[1]; if (w) dmPeer = w; }   // demo only: #demo&page=messages&dm=c2
    page = R.pageFor(builtRole, page || R.homePage(builtRole), layout);
    if (layout !== "phone" && page === "more") page = R.homePage(builtRole);
    if (force || was !== layout) buildPage();
    else update(true);
  }
  function goPage(p, peer) {
    p = R.pageFor(myRole(), p, layout);
    sideOpen = false; recMenu = false; rxOpen = null;
    if (p === "messages") { if (peer) dmPeer = peer; else if (!dmPeer && layout !== "phone") { const l = peers(); const f = l.find((x) => x.unread) || l[0]; dmPeer = f ? f.id : null; } }
    if (p !== "messages" && peer == null) { /* the open thread is kept for when they come back */ }
    page = p; buildPage();
    if (p === "messages") { dmMarkRead(); dmSync(); }
    const m = $("xmain"); if (m) m.scrollTop = 0;
  }
  function buildPage() {
    const nb = $("noteBox"); if (nb) noteDraft = nb.value;
    const x = $("xmain"); x.className = "pg-" + page; x.innerHTML = PAGES[page]();
    const qb = $("qAddBox"); if (qb) qb.value = qAddDraft;
    const nb2 = $("noteBox"); if (nb2) { nb2.value = noteDraft; grow(nb2); }
    if (page === "questions" && layout !== "phone") ensureSel();
    stickNext = true; update(true);
    if (previewN || demo) loadPreview(true);
  }
  // Moves the selection onto a question that is on the list (the first, when the one picked is gone).
  function ensureSel() {
    if (!state) return;
    const ids = qIds(R.questionCard(state, qMode, Date.now() + offset));
    if (!ids.length) { qSel = null; return; }
    if (ids.indexOf(qSel) < 0) selectQ(ids[0]);
  }
  function selectQ(id) {
    qSel = id; qEdit = null;
    const q = ((state && state.questions) || []).find((x) => x.id === id); qReply = null; qDraft = (q && q.reply) || "";
  }
  const qIds = (c) => (c.onScreen ? [c.onScreen.id] : []).concat((qPile === "open" ? c.open : c.answered).map((r) => r.id));
  function editorHtmlUnused() { return ""; }
  // Moves, shows, edits or answers the selected question from the keyboard (Rules.keyAction).
  function keyDo(act) {
    const c = R.questionCard(state, qMode, Date.now() + offset), ids = qIds(c);
    const row = c.onScreen && c.onScreen.id === qSel ? c.onScreen : c.open.concat(c.answered).find((r) => r.id === qSel);
    if (act === "next" || act === "prev") { const n = R.moveSel(ids, qSel, act === "next" ? 1 : -1); if (n !== qSel) selectQ(n); update(true); const e = document.querySelector(".qrow.sel"); if (e && e.scrollIntoView) e.scrollIntoView({ block: "nearest" }); return; }
    if (act === "help") return openSheet({ kind: "kbhelp" });
    if (act === "add") { const b = $("qAddBox"); if (b) b.focus(); return; }
    if (act === "cancel") { if (qEdit) return cancelEdit(); qSel = null; return update(true); }
    if (!row) return;
    if (act === "edit") return openEdit(row.id);
    if (act === "reply") { const q = (state.questions || []).find((x) => x.id === row.id); if (!q || q.status === "answered") return; update(true); return focusBox("qReplyBox"); }
    if (act === "toggleShow") return questionAct(c.onScreen && c.onScreen.id === row.id ? "hide" : "show", { questionId: row.id });
    if (act === "answered") { const q = (state.questions || []).find((x) => x.id === row.id); if (q && q.status !== "answered") questionAct("answered", { questionId: row.id }); }
  }
  // The ONE door for everything a person does to a question. Today it calls POST /question on the server (it works with the Mac off) and applies
  // the answer at once; the Mac's next snapshot is the truth. The UI only ever calls this, never fetch.
  async function questionAct(action, args) {
    args = args || {};
    const id = args.questionId, key = R.actionKey("question", Object.assign({ action }, id != null ? { questionId: id } : {}, action === "everyoneSees" ? { on: !!args.on } : {}));
    if (pendingKeys().has(key)) return false;
    const gate = R.pressGate(lastPress, key, Date.now()); if (!gate.ok) return false; lastPress = gate.last;   // a fast double-click is one press
    if (action === "remove") qUndo = { id, until: Date.now() + R.UNDO_MS }; else if (action === "restore") qUndo = null;
    if (qReply === id) qReply = null;
    // Show carries what this person saw on screen (compare-and-set); "Show yours anyway" (force) skips the check.
    if (action === "show") { qConflict = null; if (!args.force && args.expect === undefined) args = Object.assign({}, args, { expect: R.slotExpect(state) }); }
    const sig = action === "add" ? "question:add:" + String(args.text || "") : "";
    const pid = uid(), cid = action === "add" ? R.pressId(unanswered, sig, uid(), Date.now()).id : "";
    // The change shows at once; the answer confirms it or puts it back.
    const before = state;
    if (action !== "add") state = R.applyQuestionEvent(state, { action, by: { id: myId, name: myName() }, at: Date.now() + offset, id, text: args.text, reply: action === "reply" ? args.text : undefined, on: action === "everyoneSees" ? !!args.on : undefined });
    const guess = state;
    pending.set(pid, { key, type: "question", timer: 0, args, ack: null, direct: true }); update(true);
    const r = await api("POST", "/" + code + "/question", R.questionBody(action, args, cid));
    pending.delete(pid);
    if (r.status === 0 || r.status >= 500) R.unanswered(unanswered, sig, cid, Date.now()); else if (cid) R.answered(unanswered, cid);
    if (!r.ok) {
      if (state === guess) state = before;
      if (action === "remove") qUndo = null;
      if (r.status === 409 && r.body && r.body.conflict) { questionClash(action, args, r.body); update(true); return false; }
      if (r.status === 410 && r.body && r.body.ended) return sessionOver(r.body);
      if (r.status === 409 && r.body && r.body.error === "not_recording") { toast(R.gateText(R.questionPhase(room, state) || r.body.phase || "before", "question"), true); update(true); return false; }
      if (r.status === 404 && r.body && /ended|session/i.test(String(r.body.error || ""))) return endScreen("The session ended", "The host closed this session.", false);
      toast((r.body && r.body.error) || (r.status === 0 ? "Couldn’t reach the server. Try again." : "That did not go through."), true); update(true); return false;
    }
    checkAfterPost();
    const b = r.body || {};
    if (action === "add") { qAddDraft = ""; const bx = $("qAddBox"); if (bx) bx.value = ""; }
    if (action === "reply") { qReply = null; qDraft = String(b.reply != null ? b.reply : args.text || ""); if (sheet && sheet.kind === "reply") closeSheet(); }
    if (b.unchanged && b.status) state = R.applyQuestionEvent(state, { action: "sync", id: b.id != null ? b.id : id, status: b.status });   // e.g. hiding what is no longer on screen: nothing to do, no error
    else state = R.applyQuestionEvent(state, { action, by: { id: myId, name: myName() }, at: Date.now() + offset, id: b.id != null ? b.id : id, text: b.text != null ? b.text : args.text, reply: b.reply != null ? b.reply : action === "reply" ? args.text : undefined, on: action === "everyoneSees" ? !!args.on : undefined });
    update(true); return true;
  }
  // A 409: someone else got there first. A calm note under the list's header, never a modal; "Show yours anyway" / "Use mine" decide it.
  function questionClash(action, args, body) {
    const kind = body.kind === "edit" || action === "edit" ? "edit" : "slot", note = R.conflictNote(kind, body);
    qConflict = { kind, questionId: args.questionId, mine: args.text, theirs: body.current && body.current.text, note, until: Date.now() + 20000 };
    if (kind === "edit" && qConflict.theirs != null) state = R.applyQuestionEvent(state, { action: "edit", id: args.questionId, text: qConflict.theirs });
  }
  const cnoteHtml = () => {
    const c = qConflict; if (!c || c.until <= Date.now()) return "";
    const n = c.note;
    return '<div class="cnote" role="status"><span class="grow">' + esc(n.text) + "</span>" +
      (c.kind === "slot" ? B(n.mineLabel, { local: "qforce", val: c.questionId, cls: "sm" })
        : B(n.theirsLabel, { local: "qkeeptheirs", cls: "sm" }) + B(n.mineLabel, { local: "qusemine", val: c.questionId, cls: "sm pri" })) +
      '<button type="button" class="ibtn" data-local="qcdismiss" aria-label="Dismiss">' + ic("x", "sm") + "</button></div>";
  };
  // Presence: while an edit box is open, a heartbeat tells the others ("Arjun is editing"); the server forgets us 20 s after the last one.
  function sendEditing(id, on) { if (demo || !id) return; api("POST", "/" + code + "/question", R.questionBody("editing", { questionId: id, on })); }
  function editBeatStart(id) { editBeatStop(false); editBeatId = id; sendEditing(id, true); editBeat = setInterval(() => { if (!qEdit && !(sheet && sheet.kind === "edit")) return editBeatStop(true); sendEditing(id, true); }, R.PRESENCE_BEAT_MS); }
  function editBeatStop(tell) { clearInterval(editBeat); editBeat = 0; const id = editBeatId; editBeatId = null; if (id && tell) sendEditing(id, false); }
  // The crew stream's `question` event, from someone else (or from me: already applied, so a repeat does nothing).
  function onQuestion(ev) { if (!ev || !state) return; const n = R.applyQuestionEvent(state, ev); if (n !== state) { state = n; update(); } }
  function openDm(peer) { dmPeer = peer; stickNext = true; goPage("messages", peer); const b = $("dmBox"); if (b && !b.disabled && layout !== "phone") b.focus({ preventScroll: true }); }
  // The composer under a thread: shown only with one open; faded with the reason when the person has left; the draft follows the person.
  function dmSync() {
    const comp = $("dmComp"); if (!comp) return;
    const p = dmPeer ? peers().find((x) => x.id === dmPeer) : null;
    comp.hidden = !p; if (!p) { comp._peer = null; return; }
    const cfg = R.dmComposer(p), box = $("dmBox"), btn = $("dmSendBtn"), why = $("dmWhy");
    if (comp._peer !== dmPeer) { comp._peer = dmPeer; box.value = dmDrafts[dmPeer] || ""; grow(box); }
    box.disabled = !cfg.enabled; box.placeholder = cfg.enabled ? "Message " + p.name.split(" ")[0] : "You cannot reply"; btn.disabled = !cfg.enabled; btn.title = cfg.reason; why.textContent = cfg.reason; why.hidden = !cfg.reason;
    $("dmHint").hidden = !cfg.enabled; $("dmCbox").classList.toggle("dis", !cfg.enabled);
  }
  function submitNote() {
    const b = $("noteBox"), t = ((b && b.value) || "").trim();
    if (!t) return;
    if (R.gatePhase(room)) return toast(R.gateText(R.gatePhase(room), noteKind()), true);
    if (!R.noteOk(t)) return toast("Keep it under " + R.NOTE_MAX + " characters.", true);
    noteDraft = ""; b.value = ""; grow(b); stickNext = true;
    queueOut("note", { text: t });
  }
  function submitQuick() {
    const b = $("quickNote"), t = ((b && b.value) || "").trim();
    if (!t) return b && b.focus();
    if (R.gatePhase(room)) return toast(R.gateText(R.gatePhase(room), noteKind()), true);
    if (!R.noteOk(t)) return toast("Keep it under " + R.NOTE_MAX + " characters.", true);
    qnDraft = ""; b.value = ""; queueOut("note", { text: t }); toast("Feedback added");
  }
  function submitDm() {
    const b = $("dmBox"), to = dmPeer, t = ((b && b.value) || "").trim();
    if (!t || !to) return;
    if (!R.dmOk(t)) return toast("Keep it under " + R.DM_MAX + " characters.", true);
    dmDrafts[to] = ""; b.value = ""; grow(b); stickNext = true;
    queueOut("message", { to, text: t });
  }
  function openNoteEdit(id) { const n = notesNow().find((x) => x.id === id); if (!n) return; nEdit = id; nEditDraft = n.text || ""; update(true); focusBox("nEditBox"); }
  function saveNoteEdit() {
    const id = nEdit, n = notesNow().find((x) => x.id === id), t = String(nEditDraft || "").trim();
    if (!id || !n) { nEdit = null; return update(true); }
    if (!R.noteOk(t)) return toast(t ? "Keep it under " + R.NOTE_MAX + " characters." : "Feedback needs some words. Delete it instead.", true);
    nEdit = null; nEditDraft = ""; update(true);
    if (t !== String(n.text || "").trim()) queueOut("noteEdit", { noteId: id, text: t, base: n.editedAt == null ? null : n.editedAt });
  }
  // A reaction on a note: toggled at once (shown through the outbox), taken back with a toast if the server refuses.
  function reactTo(val) {
    const i = String(val).lastIndexOf("|"), noteId = val.slice(0, i), reaction = val.slice(i + 1);
    const n = notesNow().find((x) => x.id === noteId); if (!n || R.reactionIds().indexOf(reaction) < 0) return;
    const rows = R.noteRowsWith(notesNow(), outbox, { id: myId, role: myRole(), name: myName() }, {}), row = rows.find((x) => x.id === noteId);
    const mine = !!row && R.reactionChips(row.reactions, myId).some((c) => c.id === reaction && c.mine);
    rxOpen = null; queueOut("noteReact", { noteId, reaction, on: !mine });
  }

  // Each section is replaced only when its html changed, and never while something inside it has focus (an open mic picker).
  function update(all) {
    if (!state || !layout) return;
    if (hc && hc.cfg.over && !hc.closeAt && hc.st.phase !== "done" && hc.cfg.over()) { toast("That recording has already stopped."); return closeConfirm(); }
    claimSlides(); hcLive();
    dmMarkRead();
    { const hb = $("hostBanner"), lost = !!(room && room.host === "lost"); if (hb) { if (hb.hidden === lost) hb.hidden = !lost; if (lost && hb.textContent !== R.HOST_LOST_TEXT) hb.textContent = R.HOST_LOST_TEXT; } }
    { const mb = $("macBanner"), up = macUp() || !!(room && room.host === "lost"); if (mb) { if (mb.hidden !== up) mb.hidden = up; if (!up && mb.textContent !== R.MAC_OFFLINE) mb.textContent = R.MAC_OFFLINE; }
      const sn = $("sentNote"); if (sn) sn.hidden = ![...pending.values()].some((p) => p.ack && R.ackQuiet(p.ack)); }
    if (page === "questions" && layout !== "phone") ensureSel();
    const root = $("console");
    const app = $("xapp"); app.classList.toggle("side-open", sideOpen);
    const sw = $("stagewrap"); if (sw) sw.className = "stage tab-" + stageTab;
    const mw = $("msgwrap"); if (mw) mw.classList.toggle("in-thread", !!dmPeer);
    root.querySelectorAll("[data-sec]").forEach((el) => {
      const fn = SEC[el.dataset.sec]; if (!fn) return;
      const html = fn(state);
      if (el._h === html) return;
      if (!all && el.contains(document.activeElement) && /^(SELECT|INPUT|TEXTAREA)$/.test(document.activeElement.tagName)) return;
      const first = el._h == null;
      // A thread stays at its end when it was at its end (or we just wrote); a reader scrolled up is left where they are.
      const stuck = el.dataset.stick && (first || stickNext || el.scrollHeight - el.scrollTop - el.clientHeight < 80);
      el._h = html; el.innerHTML = html;
      if (stuck) el.scrollTop = el.scrollHeight;
    });
    if (page === "messages" && dmPeer) { const th = root.querySelector('[data-sec="dmbody"]'); if (th && stickNext) th.scrollTop = th.scrollHeight; }
    root.classList.toggle("is-mod", isMod());
    if (page === "stage" || page === "crew") loadPlanInvites(false);
    mountInvites();
    if (sheet) renderSheet(false);
    if (apOpen) apStatus();
    applyLevels(); dmSync(); stickNext = false;
    paintGate();
    paintLive();
  }
  // Notes and questions open only while a take runs (live-truth.md C): the boxes are shut, with the words why, outside it.
  function paintGate() {
    const notes = R.gatePhase(room), questions = R.questionPhase(room, state);
    const shut = (el, what, ask) => {
      if (!el) return;
      const ph = what === "question" ? questions : notes;
      const text = R.gateText(ph, what === "note" ? noteKind() : what);
      el.disabled = !!ph; el.title = text; el.placeholder = ph ? text : ask;
      const btn = el.parentElement && el.parentElement.querySelector("button"); if (btn) { btn.disabled = !!ph; btn.title = text; }
      const box = el.closest(".cbox"); if (box) box.classList.toggle("dis", !!ph);
    };
    shut($("noteBox"), "note", "Write feedback for the crew"); shut($("qAddBox"), "question", "Add a question"); shut($("quickNote"), "note", "Add feedback for the crew");
  }
  // The live bits kept out of the sections' HTML: the program picture and the record clock.
  function paintLive() {
    if (previewSrc) document.querySelectorAll("img[data-prog]").forEach((i) => { if (i.getAttribute("src") !== previewSrc) i.src = previewSrc; if (i.hidden) i.hidden = false; });
    if (state) { const t = R.formatClock(recMsNow()); document.querySelectorAll("[data-clock]").forEach((e) => { if (e.textContent !== t) e.textContent = t; }); }
  }
  // Brings the chosen chip of a scrolling row into view (by scrolling the row itself, never the page).
  function centreOn(row) {
    const sel = row.querySelector('[aria-pressed="true"], .on'); if (!sel) return;
    const el = sel.closest(".chip") || sel;
    if (el.offsetLeft >= row.scrollLeft && el.offsetLeft + el.offsetWidth <= row.scrollLeft + row.clientWidth) return;
    row.scrollLeft = Math.max(0, el.offsetLeft - (row.clientWidth - el.offsetWidth) / 2);
  }

  // ---------- bottom sheets (overflow menus on phone and tablet) and the Add a presenter sheet
  const reducedMotion = () => { try { return matchMedia("(prefers-reduced-motion: reduce)").matches; } catch (_) { return false; } };
  const FOCUSABLE = 'a[href], button:not([disabled]), input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])';
  function trapTab(ev, box) {
    const f = [...box.querySelectorAll(FOCUSABLE)].filter((e) => e.offsetParent !== null || e === document.activeElement);
    if (!f.length) { ev.preventDefault(); return; }
    const first = f[0], last = f[f.length - 1];
    if (ev.shiftKey && (document.activeElement === first || !box.contains(document.activeElement))) { ev.preventDefault(); last.focus(); }
    else if (!ev.shiftKey && (document.activeElement === last || !box.contains(document.activeElement))) { ev.preventDefault(); first.focus(); }
  }
  function sheetContent() {
    if (!sheet || !state) return null;
    if (sheet.kind === "rec") {
      const c = R.controls(state, macUp()), rw = R.recordWords(state);
      const clock = rw.on ? '<p class="recbig' + (rw.paused ? " paused" : "") + '"><i></i><span data-clock>' + R.formatClock(recMsNow()) + "</span>" + (rw.paused ? "<small>Paused</small>" : "") + "</p>" : "";
      let h = clock;
      if (c.mode === "idle") h += B("Start recording\u2026", { local: "confirm", val: "record", cls: "pri big wide recbtn", disabled: !c.recordEnabled }) + (c.recordHelp ? '<p class="small">' + esc(c.recordHelp) + "</p>" : "");
      else if (c.mode === "recording") h += B(c.pauseLabel, { act: "setPaused", args: R.pauseAction(st).args, cls: "big wide", disabled: !c.pauseEnabled }) + H("Stop recording\u2026", "stop", { disabled: !c.stopEnabled }) + '<p class="small">You will be asked to hold a button for one second.</p>';
      else h += '<p class="small">' + (c.mode === "counting" ? "Starting\u2026" : "Saving\u2026") + "</p>";
      return { title: "Recording", html: h };
    }
    if (sheet.kind === "clip") {
      const c = R.clipState(state);
      if (!c.available) return { title: "Clip", html: '<p class="small">' + esc(c.reason) + "</p>" };
      return { title: "Clip", html: '<p class="small">Saves the last few minutes. It never changes the room.</p>' + R.clipButtons(state).map((b) => B(b.label, { act: "clip", args: { minutes: b.minutes }, cls: "wide big" + (b.minutes === 2 ? " pri" : "") })).join("") };
    }
    if (sheet.kind === "qmenu") {
      return { title: "Questions", html: Sw("Everyone sees all questions", !!state.everyoneSees, "question", { action: "everyoneSees", on: !state.everyoneSees }) + '<p class="small">Off: only you see them, newest first.</p>' +
        (R.can(myRole(), "joinCard") ? Sw("Join card", !!state.showJoinCard, "setJoinCard", { on: !state.showJoinCard }) + '<p class="small">' + esc(joinCardSub(state)) + "</p>" : "") + (state.questionsLink ? B("Copy link", { local: "copy", val: state.questionsLink, cls: "wide big" }) : "") + (R.can(myRole(), "startFresh") ? H("Start fresh\u2026", "startFresh") : "") };
    }
    if (sheet.kind === "emoji") return { title: "Pick a reaction", html: '<p class="small">Slot ' + ((slotPick || 0) + 1) + " of 5. If you pick one that is already there, the two swap.</p>" + '<div class="egrid">' + R.AUDIENCE_PICKS.map((e) => '<button type="button" class="eb' + (e === rx.emoji[slotPick] ? " on" : "") + '" data-local="emojiuse" data-val="' + esc(e) + '" aria-label="' + esc(e) + '">' + e + "</button>").join("") + '</div><input id="emojiBox" class="note" type="text" autocomplete="off" placeholder="Or type any emoji" aria-label="Type any emoji" style="margin-top:12px"><p id="emojiMsg" class="small err-t" role="status"></p><button type="button" class="b pri big wide" data-local="emojitype">Use it</button>' };
    if (sheet.kind === "section") {
      const rolling0 = rolling(), pr = R.sectionPresenters(state);
      const chips = pr.length ? '<p class="small">Name it after a presenter, or type a name.</p><div class="secpick">' + pr.map((x) => '<button type="button" class="b" data-local="sectionpick" data-val="' + esc(x.name) + '" data-slot="' + (x.slot || "") + '">' + esc(x.name) + "</button>").join("") + "</div>" : "";
      return { title: R.SECTION_BUTTON, html: '<p class="small">' + esc(rolling0 ? "It starts now, at " + R.formatClock(recMsNow()) + " in the recording." : R.SECTION_HELD) + "</p>" + chips +
        '<input id="secBox" class="note" type="text" maxlength="' + R.SECTION_NAME_MAX + '" autocomplete="off" enterkeyhint="done" placeholder="' + esc(R.sectionDefaultName(recs)) + '" aria-label="Section name" value="' + esc(secDraft) + '">' +
        '<button class="b pri big wide" data-local="sectionstart">Start section</button>' };
    }
    if (sheet.kind === "kbhelp") return { title: "Keyboard shortcuts", html: R.KEY_HELP.map((k) => '<div class="kbrow"><kbd>' + esc(k[0]) + "</kbd><span>" + esc(k[1]) + "</span></div>").join("") };
    if (sheet.kind === "note") {
      const n = notesNow().find((x) => x.id === sheet.id); if (!n) return null;
      return { title: "Feedback", html: '<p class="sq">' + esc(n.text) + "</p>" + (n.canEnd && macRolling() && !inRoom() ? B("This feedback ends now", { local: "noteEnd", val: n.id, cls: "wide big" }) : n.ends ? B("Make it a single moment again", { local: "noteEndClear", val: n.id, cls: "wide big" }) : "") + B("Edit", { local: "noteEdit", val: n.id, cls: "wide big" }) + B("Delete", { local: "noteDelete", val: n.id, cls: "wide big dangerlink" }) };
    }
    if (sheet.kind === "slide") {
      const c = (state.slideCards || []).find((x) => x.id === sheet.id); if (!c) return null;
      return { title: c.title, html: B(c.onAir ? "Showing now" : "Show on screen\u2026", { local: "confirm", val: "screen:" + c.id, cls: "wide big pri", disabled: c.onAir }) +
        B("Remove slide", { act: "removeSlide", args: { slideId: c.id }, two: true, sure: "Sure? Remove", cls: "wide big dangerlink" }) };
    }
    const cd = R.questionCard(state, qMode, Date.now() + offset);
    const inOpen = cd.open.find((r) => r.id === sheet.id), inAns = cd.answered.find((r) => r.id === sheet.id), r = inOpen || inAns || (cd.onScreen && cd.onScreen.id === sheet.id ? cd.onScreen : null);
    if (!r) return null;
    if (sheet.kind === "edit") {
      const q = (state.questions || []).find((x) => x.id === sheet.id), fresh = !!q && q.status === "new", n = R.cleanQuestion(qEditDraft).length;
      return { title: "Edit question", html: '<p class="small">Original</p><p class="sq orig">' + esc(sheet.orig) + '</p><textarea id="qEditBox" class="note qedit" maxlength="' + (R.QUESTION_MAX + 40) + '" rows="5" aria-label="The question\u2019s words">' + esc(qEditDraft) + '</textarea>' +
        '<p class="small count"><span id="qEditCount" class="' + (n > R.QUESTION_MAX ? "err-t" : "") + '">' + n + "</span> / " + R.QUESTION_MAX + ' <span>The new words show everywhere, for everyone.</span></p>' +
        '<div class="editbtns"><button class="b big" data-local="editCancel">Cancel</button><button class="b big' + (fresh ? "" : " pri") + '" data-local="editSave">Save</button>' + (fresh ? '<button class="b pri big" data-local="editSaveShow">Save and show</button>' : "") + "</div>" };
    }
    const head = '<p class="sq">' + esc(r.text) + "</p>";
    if (sheet.kind === "reply") {
      return { title: r.reply ? "Edit reply" : "Reply", html: head + '<input id="qReplyBox" class="note" type="text" maxlength="' + R.REPLY_MAX + '" autocomplete="off" enterkeyhint="send" placeholder="Reply to the person who asked" aria-label="Reply" value="' + esc(qDraft) + '">' +
        '<p class="small">Only the person who asked sees this reply. Empty takes it back.</p>' + '<button class="b pri big wide" data-local="replySend">Send reply</button>' };
    }
    const act = (b) => B(b.title, { act: "question", args: { action: b.action, questionId: r.id }, cls: "wide big" + (b.action === "show" || b.prominent ? " pri" : "") + (b.action === "remove" ? " dangerlink" : "") });
    const one = (b) => b.kind === "reply" ? B(b.title, { local: "replyOpen", val: r.id, cls: "wide big" }) : b.kind === "edit" ? B("Edit", { local: "edit", val: r.id, cls: "wide big" }) : act(b);
    const items = inOpen ? r.buttons.map(one).concat(r.menu.map(one)) : inAns ? r.menu.map(one) : r.buttons.map(one);
    return { title: "Question", html: head + items.join("") };
  }
  function renderSheet(force) {
    const r = sheetContent(); if (!r) { if (sheet) closeSheet(); return; }
    const body = $("sheetBody");
    if (!force && body._h === r.html) return;
    if (!force && body.contains(document.activeElement) && /^(SELECT|INPUT|TEXTAREA)$/.test(document.activeElement.tagName)) return;
    $("sheetTitle").textContent = r.title; body._h = r.html; body.innerHTML = r.html;
  }
  function openSheet(s) {
    if (sheet) return;
    sheet = s; sheetFrom = document.activeElement;
    const w = $("sheet"); renderSheet(true);
    if (!sheet) return;
    w.hidden = false; $("main").inert = true;
    requestAnimationFrame(() => requestAnimationFrame(() => w.classList.add("open")));
    const inp = $("sheetBody").querySelector("input"); (inp || $("sheetPanel")).focus({ preventScroll: true });
  }
  function closeSheet() {
    if (!sheet) return;
    if (sheet.kind === "reply") { qReply = null; qDraft = ""; }
    sheet = null; $("main").inert = !!apOpen;
    const w = $("sheet"); w.classList.remove("open");
    if (reducedMotion()) w.hidden = true; else setTimeout(() => { if (!sheet) w.hidden = true; }, 240);
    if (sheetFrom && sheetFrom.focus && document.contains(sheetFrom)) sheetFrom.focus({ preventScroll: true });
    sheetFrom = null; update(true);
  }
  const loadEncoder = () => window.GRQR ? Promise.resolve() : new Promise((res, rej) => { const s = document.createElement("script"); s.src = "/ask/qrencode.js?t=" + Date.now(); s.onload = res; s.onerror = rej; document.head.appendChild(s); });
  function wake() { try { if (navigator.wakeLock && navigator.wakeLock.request) navigator.wakeLock.request("screen").then((l) => { if (apOpen) wakeLock = l; else l.release(); }, () => {}); } catch (_) {} }
  function apStatus() {
    const el = $("apStatus"); if (!el || !state) return;
    const c = R.controls(state, macUp());
    const html = c && c.knock ? '<div class="apk"><p class="apkt"><b>' + esc(c.knock.label) + "</b> wants to present" + (c.knock.browser ? '<br><span class="kbr">' + esc(c.knock.browser) + "</span>" : "") + "</p><div class=\"apkb\">" + B("Allow", { cls: "pri big", act: "allowKnock", args: { knockId: c.knock.id } }) + B("Decline", { cls: "big", act: "declineKnock", args: { knockId: c.knock.id } }) + "</div></div>"
      : '<p class="apwait"><i aria-hidden="true"></i>Waiting for the presenter to scan…</p>';
    if (el._h !== html) { el._h = html; el.innerHTML = html; }
  }
  function openAP() {
    if (apOpen) return;
    apOpen = true; apFrom = document.activeElement;
    const link = R.presenterLink(code, Api.SITE), m = $("apModal");
    $("apCode").textContent = R.groupCode(code);
    $("apLink").textContent = link.replace(/^https:\/\//, ""); $("apCopy").dataset.val = link;
    m.hidden = false; $("main").inert = true; document.body.classList.add("ap-open");
    apStatus(); $("apClose").focus({ preventScroll: true });
    const svg = $("apQr"); svg.hidden = !link;
    if (link) loadEncoder().then(() => {
      const p = window.GRQR.svgPath(window.GRQR.encode(link), 4);
      svg.setAttribute("viewBox", "0 0 " + p.size + " " + p.size); svg.firstChild.setAttribute("d", p.d);
    }).catch(() => { svg.hidden = true; });
    wake();
    if (demo && demo.onPresenterSheet) demo.onPresenterSheet(true);
  }
  function closeAP() {
    if (!apOpen) return;
    apOpen = false; $("apModal").hidden = true; $("main").inert = !!sheet; document.body.classList.remove("ap-open");
    if (wakeLock) { try { wakeLock.release(); } catch (_) {} wakeLock = null; }
    if (apFrom && apFrom.focus && document.contains(apFrom)) apFrom.focus({ preventScroll: true });
    apFrom = null;
    if (demo && demo.onPresenterSheet) demo.onPresenterSheet(false);
  }
  function focusBox(id) { const e = $(id); if (e) { e.focus({ preventScroll: false }); const n = e.value.length; try { e.setSelectionRange(n, n); } catch (_) {} } }
  function applyLevels() {
    const live = Date.now() - levelsAt < 1500;
    document.querySelectorAll("[data-meter]").forEach((m) => { const v = live ? levels[m.dataset.meter] || 0 : 0; m.firstElementChild.style.transform = "scaleX(" + Math.max(0, Math.min(1, v)).toFixed(3) + ")"; });
  }

  // ---------- the program still
  // At most 4 pulls a second, and none while the tab is hidden (it pulls once when it is shown again). The number n is the picture's ETag on the server.
  let previewPullAt = 0, previewTimer = 0;
  function loadPreview() {
    if (isMod()) return;
    if (!demo && document.hidden) { previewAgain = true; return; }
    const wait = previewPullAt + 250 - Date.now();
    if (!demo && wait > 0) { if (!previewTimer) previewTimer = setTimeout(() => { previewTimer = 0; loadPreview(); }, wait); return; }
    if (previewBusy) { previewAgain = true; return; }
    previewPullAt = Date.now();
    // A new frame only swaps the pictures' address (already decoded by the probe): nothing else on the page is redrawn.
    const show = (src) => { const first = !previewSrc; previewSrc = src; previewAt = Date.now(); if (first) update(); paintLive(); };
    if (demo) { if (state && !dead) show(demo.program(state)); return; }
    previewBusy = true; previewAgain = false;
    const n = previewN, probe = new Image();
    probe.onload = () => { previewBusy = false; show(probe.src); if (previewAgain || n !== previewN) loadPreview(); };
    probe.onerror = () => { previewBusy = false; };
    probe.src = BASE + "/" + code + "/preview?t=" + enc(token) + "&n=" + n;
  }

  // ---------- timers: the clock, the ask countdown, "updated Ns ago", meter decay (no re-render)
  setInterval(() => {
    if (!state) return;
    const ms = R.recordMs(state, offset, Date.now());
    document.querySelectorAll("[data-clock]").forEach((e) => { e.textContent = R.formatClock(ms); });
    if (state.endAsk) { const l = R.askLeft(state.endAsk, offset, Date.now()); document.querySelectorAll("[data-askleft]").forEach((e) => { e.textContent = l + "s"; }); }
    { const t = previewAt ? R.agoText(previewAt, Date.now()) : ""; document.querySelectorAll("[data-ago]").forEach((a) => { if (a.textContent !== t) a.textContent = t; }); }
    for (const [id, p] of pending) {
      if (!p.ack) continue;
      const n = R.ackTick(p.ack, Date.now(), macUp()); if (n === p.ack) continue;
      p.ack = n;
      if (n.phase !== "lost" && n.phase !== "timeout") continue;
      // Ask once before saying so: the answer may only have been lost on the way.
      if (p.body && !p.asked) { p.asked = n.phase; p.ack = R.ackStart(Date.now()); call("POST", "/" + code + "/action", Object.assign({}, p.body, { again: true })); update(); continue; }
      R.unanswered(unanswered, p.sig, id, Date.now());
      fail(id, (p.asked || n.phase) === "lost" ? R.LOST_TEXT : "The Mac did not answer. Is Greenroom still open on it?");
    }
    if (armed && armed.until <= Date.now()) { armed = null; update(); }
    if (qUndo && qUndo.until <= Date.now()) { qUndo = null; update(true); }
    if (nUndo && nUndo.until <= Date.now()) { nUndo = null; update(true); }
    if (qConflict && qConflict.until <= Date.now()) { qConflict = null; update(true); }
    { const ks = Object.keys(presence).filter((k) => Date.now() - presence[k].at >= R.PRESENCE_MS); if (ks.length) { presence = Object.assign({}, presence); ks.forEach((k) => delete presence[k]); update(true); } }
    if (levelsAt && Date.now() - levelsAt > 1500) applyLevels();
  }, 250);

  // ---------- events
  let holdRx = 0, longRx = false;   // a long press on a reaction names who reacted instead of toggling it
  document.addEventListener("pointerdown", (ev) => {
    const x = ev.target.closest && ev.target.closest(".xr[data-who]"); longRx = false; clearTimeout(holdRx);
    if (x && ev.pointerType === "touch") holdRx = setTimeout(() => { longRx = true; toast(x.dataset.who + " reacted"); }, 480);
  });
  ["pointerup", "pointercancel", "pointermove"].forEach((t) => document.addEventListener(t, () => clearTimeout(holdRx)));
  document.addEventListener("click", (ev) => {
    if (recMenu && !ev.target.closest(".air-wrap")) { recMenu = false; update(true); }
    if (rxOpen && !ev.target.closest(".xr-wrap")) { rxOpen = null; update(true); }
    if (longRx && ev.target.closest(".xr[data-who]")) { longRx = false; ev.preventDefault(); return; }
    const el = ev.target.closest("[data-act],[data-local]"); if (!el || el.disabled) return;
    if (el.dataset.local) {
      const v = el.dataset.val;
      if (sheet && sheet.kind === "note" && /^note(Edit|Delete)$/.test(el.dataset.local)) closeSheet();
      if (el.dataset.local === "page") return goPage(v);
      if (el.dataset.local === "sidetoggle") { sideOpen = !sideOpen; return update(true); }
      if (el.dataset.local === "sideclose") { sideOpen = false; return update(true); }
      if (el.dataset.local === "piptoggle") { pipHidden = !pipHidden; return update(true); }
      if (el.dataset.local === "pipmini") { pipMini = !pipMini; return update(true); }
      if (el.dataset.local === "piphide") { pipHidden = true; return update(true); }
      if (el.dataset.local === "recmenu") { recMenu = !recMenu; return update(true); }
      if (el.dataset.local === "sectionopen") return openSection();
      if (el.dataset.local === "sectionpick") { secSlot = +el.dataset.slot || 0; const b = $("secBox"); if (b) { b.value = v; b.focus(); } return; }
      if (el.dataset.local === "sectionstart") return startSection();
      if (el.dataset.local === "stagetab") { stageTab = v; return update(true); }
      if (el.dataset.local === "titleedit") return startTitle(v);
      if (el.dataset.local === "audon") return audienceSet({ enabled: !rx.enabled });
      if (el.dataset.local === "slotpick") { slotPick = +v; return openSheet({ kind: "emoji" }); }
      if (el.dataset.local === "emojiuse") { const list = R.setSlot(rx.emoji, slotPick, v); closeSheet(); if (list !== rx.emoji) audienceSet({ emoji: list }); return; }
      if (el.dataset.local === "emojitype") { const b = $("emojiBox"), e = R.oneEmoji(b && b.value); if (!e) { const m = $("emojiMsg"); if (m) m.textContent = "Type one emoji, nothing else."; return; } const list = R.setSlot(rx.emoji, slotPick, e); closeSheet(); if (list !== rx.emoji) audienceSet({ emoji: list }); return; }
      if (el.dataset.local === "signin") return showSignin(true);
      if (el.dataset.local === "quickNote") return submitQuick();
      if (el.dataset.local === "reactpick") { rxOpen = rxOpen === v ? null : v; return update(true); }
      if (el.dataset.local === "react") return reactTo(v);
      if (el.dataset.local === "notemore") return openSheet({ kind: "note", id: v });
      if (el.dataset.local === "qselect") { if (layout === "phone") return openSheet({ kind: "q", id: v }); if (qSel !== v) selectQ(v); return update(true); }
      if (el.dataset.local === "addPresenter") return openAP();
      if (el.dataset.local === "confirm") return openConfirm(v);
      if (el.dataset.local === "holdclose") return closeConfirm();
      if (el.dataset.local === "invite") return openInvite();
      if (el.dataset.local === "invitePresenter") return openInvite("presenter");
      if (el.dataset.local === "noteSend") return submitNote();
      if (el.dataset.local === "noteEdit") return openNoteEdit(v);
      if (el.dataset.local === "noteEnd") { if (sheet) closeSheet(); return queueOut("noteEnd", { noteId: v }); }
      if (el.dataset.local === "noteEndClear") { if (sheet) closeSheet(); return queueOut("noteEndClear", { noteId: v }); }
      if (el.dataset.local === "noteDelete") { nUndo = { id: v, until: Date.now() + R.UNDO_MS }; return queueOut("noteDelete", { noteId: v }); }
      if (el.dataset.local === "noteRestore") { nUndo = null; return queueOut("noteRestore", { noteId: v }); }
      if (el.dataset.local === "outRetry") return outRetry(v);
      if (el.dataset.local === "outDiscard") return outDiscard(v);
      if (el.dataset.local === "noteEditSave") return saveNoteEdit();
      if (el.dataset.local === "noteEditCancel") { nEdit = null; nEditDraft = ""; return update(true); }
      if (el.dataset.local === "dmopen") return openDm(v);
      if (el.dataset.local === "dmback") { dmPeer = null; return update(true); }
      if (el.dataset.local === "replyCancelX") return;
      if (el.dataset.local === "dmSend") return submitDm();
      if (el.dataset.local === "clipSheet") return openSheet({ kind: "clip" });
      if (el.dataset.local === "apclose") return closeAP();
      if (el.dataset.local === "sheetclose") return closeSheet();
      if (el.dataset.local === "qsheet") return openSheet({ kind: "q", id: v });
      if (el.dataset.local === "slidesheet") return openSheet({ kind: "slide", id: v });
      if (el.dataset.local === "qmenusheet") return openSheet({ kind: "qmenu" });
      if (el.dataset.local === "replyOpen") {
        const q = ((state && state.questions) || []).find((x) => x.id === v); if (!q) return;
        qReply = v; qDraft = q.reply || ""; sheet = { kind: "reply", id: v }; renderSheet(true); const i = $("qReplyBox"); if (i) i.focus(); return;
      }
      if (el.dataset.local === "replySend") return submitReply();
      if (el.dataset.local === "replyCancel") { qReply = null; qDraft = ""; return update(true); }
      if (el.dataset.local === "kbhelp") return openSheet({ kind: "kbhelp" });
      if (el.dataset.local === "edit") return openEdit(v);
      if (el.dataset.local === "editSave") return saveEdit(false);
      if (el.dataset.local === "editSaveShow") return saveEdit(true);
      if (el.dataset.local === "editCancel") return cancelEdit();
      if (el.dataset.local === "qaddSend") return submitAdd();
      if (el.dataset.local === "qmode") { qMode = v; return update(true); }
      if (el.dataset.local === "qpile") { qPile = v; return update(true); }
      if (el.dataset.local === "expand") { if (qOpen.has(v)) qOpen.delete(v); else qOpen.add(v); return update(true); }
      if (el.dataset.local === "reply") {
        const q = ((state && state.questions) || []).find((x) => x.id === v); if (!q) return;
        if (qReply === v) { qReply = null; return update(true); }
        qReply = v; qDraft = q.reply || ""; update(true); focusBox("qReplyBox"); return;
      }
      if (el.dataset.local === "qforce") { qConflict = null; questionAct("show", { questionId: v, force: true }); return; }
      if (el.dataset.local === "qusemine") { const c = qConflict; qConflict = null; if (c) questionAct("edit", { questionId: c.questionId, text: c.mine, base: c.theirs, force: true }); return; }
      if (el.dataset.local === "qkeeptheirs" || el.dataset.local === "qcdismiss") { qConflict = null; return update(true); }
      if (el.dataset.local === "outTheirs") { outboxDrop(v); return update(true); }
      if (el.dataset.local === "outMine") { const it = outbox.find((i) => i.cid === v); if (!it) return; outboxPut(R.outboxUseMine(it)); update(true); flushOutbox(); return; }
      if (el.dataset.local === "addSlide") return openAddSlide();
      if (el.dataset.local === "pickphoto") return $("photoIn").click();
      if (el.dataset.local === "pickfiles") return $("fileIn").click();
      if (el.dataset.local === "pasteImage") return pasteFromClipboard();
      if (el.dataset.local === "recvclose") return recvHide();
      if (el.dataset.local === "recvadd") return recvGo();
      if (el.dataset.local === "recvcancel") return recvCancel();
      if (el.dataset.local === "recvdone") return recvDone();
      if (el.dataset.local === "recvremove") return recvRemove(+v);
      if (el.dataset.local === "recvretry") return recvRetry(+v);
      if (el.dataset.local === "recvshow") { recvDone(); return openConfirm("screen:" + v); }
      if (el.dataset.local === "recvopen") return recvShow();
      if (el.dataset.local === "copy") { try { navigator.clipboard.writeText(v).then(() => toast("Link copied"), () => toast("Copy it by hand from the box", true)); } catch (_) { toast("Copy it by hand from the box", true); } return; }
      return;
    }
    let args = {}; try { args = el.dataset.args ? JSON.parse(el.dataset.args) : {}; } catch (_) {}
    const act = el.dataset.act, key = R.actionKey(act, args);
    // Everything about a question goes through the one function (no "are you sure": a delete shows Undo for about 5 seconds, Q1.2).
    if (act === "question") { const { action, ...rest } = args; questionAct(action, rest); if (sheet && sheet.kind !== "reply" && !el.closest(".switch")) closeSheet(); return; }
    recMenu = false;
    if (el.dataset.two && !(armed && armed.key === key && armed.until > Date.now())) { armed = { key, until: Date.now() + ARM_MS }; return update(true); }
    armed = null;
    if (act === "allowKnock" && apOpen) apAllowing = true;
    send(act, args);
    if (sheet && sheet.kind !== "reply" && !el.closest(".switch")) closeSheet();
  });
  document.addEventListener("change", (ev) => {
    const t = ev.target;
    if (t && t.dataset && t.dataset.pick === "pickMic") send("pickMic", { micId: t.value });
    if (t && (t.id === "fileIn" || t.id === "photoIn")) { const fs = [...(t.files || [])]; t.value = ""; if (fs.length) receive(fs); }
  });
  document.addEventListener("input", (ev) => {
    const t = ev.target;
    if (t && t.id === "qAddBox") qAddDraft = t.value;
    if (t && t.id === "titleBox") titleDraft = t.value;
    if (t && t.id === "quickNote") qnDraft = t.value;
    if (t && t.id === "qReplyBox") qDraft = t.value;
    if (t && t.id === "noteBox") { noteDraft = t.value; grow(t); }
    if (t && t.id === "dmBox") { dmDrafts[dmPeer] = t.value; grow(t); }
    if (t && t.id === "nEditBox") nEditDraft = t.value;
    if (t && t.id === "qEditBox") { qEditDraft = t.value; const c = $("qEditCount"); if (c) { const n = R.cleanQuestion(t.value).length; c.textContent = n; c.className = n > R.QUESTION_MAX ? "err-t" : ""; } }
  });
  function openEdit(id) {
    const q = ((state && state.questions) || []).find((x) => x.id === id); if (!q) return;
    qEditDraft = q.text || "";
    qEditOrig = q.text || "";
    editBeatStart(id);
    if (layout !== "phone") { qEdit = id; qSel = id; update(true); focusBox("qEditBox"); return; }
    if (sheet) { sheet = { kind: "edit", id, orig: q.text || "" }; renderSheet(true); const t0 = $("qEditBox"); if (t0) t0.focus(); return; }
    openSheet({ kind: "edit", id, orig: q.text || "" });
    const t = $("qEditBox"); if (t) { t.focus(); t.setSelectionRange(t.value.length, t.value.length); }
  }
  function cancelEdit() { editBeatStop(true); qEdit = null; qEditDraft = ""; if (sheet && sheet.kind === "edit") closeSheet(); else update(true); }
  async function saveEdit(show) {
    const id = qEdit || (sheet && sheet.kind === "edit" && sheet.id); if (!id) return;
    const t = R.editedText(qEditDraft);
    if (!t) return toast(R.cleanQuestion(qEditDraft) ? "Keep it under " + R.QUESTION_MAX + " characters." : "A question needs some words.", true);
    const q = ((state && state.questions) || []).find((x) => x.id === id);
    const base = qEditOrig;
    editBeatStop(true); qEdit = null; qEditDraft = ""; if (sheet && sheet.kind === "edit") closeSheet();
    if (!q || t !== R.cleanQuestion(q.text)) { const ok = await questionAct("edit", { questionId: id, text: t, base }); if (!ok) return; }
    if (show) questionAct("show", { questionId: id });
  }
  // ---------- the shared hold-to-confirm dialog (Rules.hold*): Stop recording, Remove presenter, Start fresh, a new Layout, a new Screen.
  // A tap only asks; the change happens after a hold (or press, then press again for screen readers and switches).
  let hc = null, hcTimer = 0, hcPtr = 0;
  const thumbFor = (c, screen) => screen && c.isPresenter ? presImg(state, c) : '<img class="thumbimg" alt="" src="' + thumbUrl(c.thumb, c.thumbRev) + '">';
  function confirmCfg(key) {
    const i = key.indexOf(":"), kind = i < 0 ? key : key.slice(0, i), id = i < 0 ? "" : key.slice(i + 1);
    const msg = (t) => '<p class="holdmsg">' + esc(t) + "</p>";
    if (kind === "record") return { title: "Start recording?", body: msg("The Mac starts recording this session."), verb: "start", done: "Starting", ms: R.HOLD_MS.switch, tone: "",
      run: () => { if (R.controls(state, macUp()).mode === "idle") send("record", {}); } };   // someone else may have started it while this was open
    if (kind === "stop") {
      // The sheet is about the take that was rolling when it opened, and Stop says which.
      const take = R.takeNow(room, state), over = () => R.takeOver(take, room, state);
      return { title: "Stop recording?", body: msg("The recording stops and is saved."), verb: "stop", done: "Stopped", ms: R.HOLD_MS.danger, tone: "danger", over,
        run: () => { if (!over()) send("stopRecording", take.no != null ? { take: take.no } : {}); } };
    }
    if (kind === "removePresenter") return { title: "Remove the presenter?", body: msg("They leave the audience screen and have to join again."), verb: "remove", done: "Removed", ms: R.HOLD_MS.danger, tone: "danger", run: () => send("removePresenter", {}) };
    if (kind === "startFresh") return { title: "Start fresh?", body: msg("This clears every question for everyone."), verb: "clear", done: "Cleared", ms: R.HOLD_MS.danger, tone: "danger", run: () => questionAct("startFresh", {}) };
    if ((kind === "layout" || kind === "screen") && state) {
      const scr = kind === "screen", cards = (scr ? state.slideCards : state.layoutCards) || [];
      const to0 = cards.find((c) => c.id === id), cur0 = cards.find((c) => (scr ? c.onAir : c.selected));
      if (!to0 || to0 === cur0) return null;
      // Built from the newest state each time, so the presenter's preview can be redrawn while the dialog is open.
      const build = () => {
        const cs = (scr ? state.slideCards : state.layoutCards) || [], to = cs.find((c) => c.id === id) || to0, cur = cs.find((c) => (scr ? c.onAir : c.selected));
        const live = scr && to.isPresenter && R.presenterThumb(state, to).has ? '<span class="livetag"><i></i>Live</span>' : "";
        return '<p class="hlab">Audience screen will show</p><div class="hbig tb">' + thumbFor(to, scr) + live + '</div><p class="hname">' + esc(to.title) + "</p>" +
          (cur ? '<div class="hnow"><span class="hsmall tb">' + thumbFor(cur, scr) + "</span><span>Now: " + esc(cur.title) + "</span></div>" : "");
      };
      const sig = () => { const cs = state.slideCards || [], pcs = cs.filter((c) => c.isPresenter), on = cs.find((c) => c.onAir); return { pt: pcs.map((pc) => pc.id + ":" + R.presenterThumbSig(R.presenterThumb(state, pc))).join(","), has: pcs.some((pc) => pc.thumb), on: on ? on.id : "" }; };
      const body = build();
      return { title: scr ? "Change what is on the screen?" : "Change the layout?", body, rebody: scr ? build : null, sig: scr ? sig : null, verb: "switch", done: "Switched", ms: R.HOLD_MS.switch, tone: "", run: () => send(scr ? "pickSlide" : "pickLayout", scr ? { slideId: id } : { preset: id }) };
    }
    return null;
  }
  const hcSay = (t) => { $("holdSay").textContent = t; };
  function renderHold() {
    if (!hc) return;
    const now = Date.now(), b = $("holdBtn"), ph = hc.st.phase, red = reducedMotion();
    const label = R.holdLabel(hc.st, now, hc.cfg.verb, hc.cfg.done, red);
    const t = $("holdTxt"); if (t._v !== label) { t._v = label; t.textContent = label; b.setAttribute("aria-label", label + (ph === "idle" ? ". Press and hold, or press twice." : "")); }
    b.className = "hbtn " + ph; b.style.setProperty("--p", red ? 0 : R.holdProgress(hc.st, now));
    $("holdPanel").classList.toggle("danger", hc.cfg.tone === "danger");
  }
  function hcSet(next) {
    const prev = hc.st; hc.st = next;
    const a = R.holdAnnounce(prev, next);
    if (a === "start") hcSay("Holding. Keep holding to " + hc.cfg.verb + ".");
    else if (a === "cancel") hcSay("Cancelled. Keep holding to " + hc.cfg.verb + ".");
    else if (a === "armed") hcSay("Press again within 3 seconds to " + hc.cfg.verb + ".");
    else if (a === "done") { hcSay(hc.cfg.done + "."); hc.cfg.run(); hc.closeAt = Date.now() + 650; }
    renderHold();
  }
  function hcTick() {
    if (!hc) return;
    const now = Date.now();
    if (hc.closeAt && now >= hc.closeAt) return closeConfirm();
    if (!hc.half && R.holdProgress(hc.st, now) >= 0.5 && hc.st.phase === "holding") { hc.half = true; hcSay("Halfway. Keep holding."); }
    if (hc.st.phase !== "holding") hc.half = false;
    const next = R.holdTick(hc.st, now);
    if (next !== hc.st) hcSet(next); else renderHold();
  }
  // While "Change the screen?" is open the presenter's picture keeps moving: a new revision swaps the image once it has loaded (no flash);
  // a change of whether there is a picture, or of what is on air, redraws the body.
  function hcLive() {
    if (!hc || !hc.cfg.sig || hc.closeAt) return;
    const n = hc.cfg.sig(), o = hc.sig; if (!o || (n.pt === o.pt && n.on === o.on)) return;
    hc.sig = n;
    const imgs = [...$("holdBody").querySelectorAll("img[data-pres]")], th = R.presenterThumb(state);
    if (n.has && o.has && n.on === o.on && imgs.length && th.has) {
      const url = thumbUrl(th.key, th.rev), pre = new Image();
      pre.onload = () => { if (hc) $("holdBody").querySelectorAll("img[data-pres]").forEach((i) => { i.src = url; }); };
      pre.src = url; return;
    }
    $("holdBody").innerHTML = hc.cfg.rebody();
  }
  // ---------- Invite (docs/specs/crew-invites.md I42, I43, I44): the Crew page's Invite offers Operator and Moderator (the owner) or Moderator (an operator); a
  // moderator has no button. A presenter is not crew: "Invite a presenter" is on the Stage page (owner and operators), with the role fixed. The server decides again (an operator asking for operator is a 403). Invites go on the session's own row
  // (the owner: the console's library row; an operator: the `session` their join answered), through the signed-in cookie, never with the Mac's key. No new scheduled card is made.
  const inviteRoles = () => (INV_DEMO ? (INV_DEMO === "operator" ? ["moderator"] : INV_DEMO === "crew" ? ["operator", "moderator"] : []) : GATE_DEMO ? [] : ownerOpen && ownerLib ? R.inviteRoles(null, true) : inviteId ? R.inviteRoles(myRole(), false) : []);
  const canInvitePresenter = () => INV_DEMO === "presenter" || !INV_DEMO && !GATE_DEMO && ((ownerOpen && !!ownerLib) || !!inviteId) && R.presenterInviteAllowed(ownerOpen ? null : myRole(), ownerOpen && !!ownerLib);
  // The session's invites, ONE list for every console (crew-invites.md I46): the server is the source. Read when the Crew or Stage page opens, whenever the crew stream
  // says "invites" (anyone invited, resent, withdrew or joined), and every 20 s as a safety. An operator sees all of them, and may act on the ones they sent (`mine`).
  const canSeeInvites = () => canInvitePresenter() || inviteRoles().length > 0;
  let planInvites = [], planInvitesFor = null, planInvitesBusy = false, planInvitesAt = 0;
  const demoInvites = () => { const n = Date.now(); return [
    { id: "d1", email: "ravi.menon@zoho.com", role: "moderator", state: "pending", mail: "sent", sentAt: n - 5 * 60000, by: "Meera Iyer", mine: false },
    { id: "d2", email: "asha@greenroom.example", role: "operator", state: "pending", mail: "needs_mail", sentAt: 0, by: "You", mine: true },
    { id: "d3", email: "lee.park@zoho.com", role: "presenter", state: "pending", mail: "sent", sentAt: n - 2 * 3600000, by: "You", mine: true },
    { id: "d4", email: "sam.ortiz@zoho.com", role: "moderator", state: "joined", mail: "sent", sentAt: n - 26 * 3600000, by: "You", mine: true }]; };
  async function loadPlanInvites(force) {
    if (!canSeeInvites() || planInvitesBusy) return;
    planInvitesBusy = true;   // read every time the page asks; "plans" in the change feed asks again
    planInvitesFor = inviteSid() || "demo";
    watchPlans();
    try {
      if (INV_DEMO) { planInvites = demoInvites(); await loadInviteUI(); update(true); return; }
      if (!inviteSid()) { planInvitesFor = null; return; }
      const r = await (await loadSignin()).api(invitesPath(), "GET");
      if (r.status === 200 && r.body && r.body.invites) { planInvites = r.body.invites; planInvitesAt = Date.now(); await loadInviteUI(); update(true); } else planInvitesFor = null;
    } finally { planInvitesBusy = false; }
  }
  // The change feed (shared/changes.js): a session or invite moved (the Mac, another operator, the owner's web page) -> read the invites again.
  let plansWatch = false;
  function watchPlans() {
    if (plansWatch || INV_DEMO || GATE_DEMO || demo) return;
    plansWatch = true;
    loadScript("/shared/changes.js").then(() => {
      window.Changes.on("plans", () => { if (planInvitesFor && (page === "crew" || page === "stage")) loadPlanInvites(true); if (gateWatch) showGate(); });
    }).catch(() => { plansWatch = false; });
  }
  let iuLoad = null;
  function loadInviteUI() {
    if (window.GreenroomInviteUI && window.GreenroomInviteUI.inviteRows) return Promise.resolve();
    if (iuLoad) return iuLoad;
    const l = document.createElement("link"); l.rel = "stylesheet"; l.href = "/shared/invite-ui.css?t=" + Date.now(); document.head.appendChild(l);
    iuLoad = new Promise((ok) => { const x = document.createElement("script"); x.src = "/shared/invite-ui.js?t=" + Date.now(); x.onload = ok; x.onerror = ok; document.body.appendChild(x); });
    return iuLoad;
  }
  const BTN = { base: "b", primary: "pri", ghost: "ghost", small: "sm", danger: "dng" };
  // Fills the `.invmount` boxes the pages leave (Crew: pending crew invites; Stage: the presenters). Only when the list changed, never over an open "Withdraw?" or a "Sent again".
  function mountInvites() {
    const IU = window.GreenroomInviteUI; if (!IU || !IU.inviteRows) return;
    document.querySelectorAll("#console .invmount").forEach((m) => {
      const kind = m.dataset.kind, list = planInvites.filter((i) => (kind === "presenter" ? i.role === "presenter" : i.role !== "presenter"));
      const sig = JSON.stringify([kind, list, ownerOpen, Math.floor(Date.now() / 60000)]);
      if (m._sig === sig || m.querySelector(".iu-ask, .iu-acts .done, .iu-say:not(:empty)")) return;
      m._sig = sig; m.replaceChildren();
      if (!list.length || (kind === "crew" && !list.some((i) => i.state === "pending" || i.state === "expired"))) return;
      m.append(IU.inviteRows({
        invites: list, only: kind === "crew" ? "pending" : "", buttons: BTN, onChange: () => loadPlanInvites(true),
        canAct: (i) => ownerOpen || i.mine !== false,
        resend: async (i) => {
          if (INV_DEMO) return { status: 200, body: { invite: { mail: "sent" } } };
          const Si = await loadSignin();
          const r = await Si.api(invitesPath() + "/" + enc(i.id) + "/resend", "POST", {});
          if (r.status === 200 && r.body.invite.mail !== "sent" && r.body.invite.link) { try { await navigator.clipboard.writeText(r.body.invite.link); toast("Email not sent. The new link is copied."); } catch (_) { /* the dialog's Copy link is the way */ } }
          return r;
        },
        revoke: async (i) => { if (INV_DEMO) { planInvites = planInvites.filter((x) => x.id !== i.id); return { status: 200, body: {} }; } const Si = await loadSignin(); return Si.api(invitesPath() + "/" + enc(i.id) + "/revoke", "POST", {}); },
      }));
    });
  }
  // The session row this console invites to: the owner's console has its library id, an invited operator has the `session` of the join answer. "" when neither.
  const inviteSid = () => String((ownerOpen && ownerLib) || sessionId || "");
  const invitesPath = () => "/api/library/sessions/" + enc(inviteSid()) + "/invites";
  // The email box is the shared people picker (shared/people-field.js: suggestions from the organisation's directory and recent people, through the signed-in
  // cookie, the same call every console call already makes). Loaded when the dialog first opens, so the console's start-up does not carry it.
  let pfLoad = null;
  function loadPeopleField() {
    if (window.GreenroomPeopleField) return Promise.resolve();
    if (pfLoad) return pfLoad;
    const one = (src) => new Promise((ok) => { const x = document.createElement("script"); x.src = src + "?t=" + Date.now(); x.async = false; x.onload = ok; x.onerror = ok; document.body.appendChild(x); });
    const l = document.createElement("link"); l.rel = "stylesheet"; l.href = "/shared/people-field.css?t=" + Date.now(); document.head.appendChild(l);
    pfLoad = loadSignin().then(() => one("/shared/people-field-rules.js")).then(() => one("/shared/photos.js")).then(() => one("/shared/people-field.js")).catch(() => {});
    return pfLoad;
  }
  // Localhost only: /cohost/#demo&invite=crew (or =presenter, =operator) opens the dialog over the demo console, with pretend answers, for looking at it.
  const INV_DEMO = (location.hostname === "localhost" || location.hostname === "127.0.0.1") ? ((/[#&]invite=(crew|operator|presenter)/.exec(location.hash || "") || [])[1] || "") : "";
  async function openInvite(kind) {
    const presenter = kind === "presenter", roles = presenter ? (canInvitePresenter() ? ["presenter"] : []) : inviteRoles(); if (!roles.length || $("inviteW")) return;
    const from = document.activeElement;
    await Promise.all([loadPeopleField(), loadInviteUI()]); if ($("inviteW")) return;
    const Si = await loadSignin();
    const w = document.createElement("div"); w.id = "inviteW"; w.className = "holdw";
    w.innerHTML = '<div class="holdbg" data-local="inviteclose"></div><div class="holdp invp" role="dialog" aria-modal="true" aria-labelledby="invT" tabindex="-1"><h2 class="holdh" id="invT">' + (presenter ? "Invite a presenter" : "Invite crew") + '</h2><div id="invBody"></div></div>';
    document.body.append(w); $("main").inert = true;
    const close = () => { w.remove(); $("main").inert = !!(apOpen || sheet || hc); if (from && from.focus) from.focus({ preventScroll: true }); };
    const f = window.GreenroomInviteUI.inviteForm({
      id: "inv", roles, buttons: BTN, onCancel: close,
      copy: async (t) => { await navigator.clipboard.writeText(t); toast("Link copied"); },
      send: async (email, role, wanted) => {
        if (INV_DEMO) return { status: 200, body: { invite: { email, role, link: "https://greenroom.catalystappsail.in/join/#i=demo", mail: wanted ? "sent" : "none" } } };
        if (!inviteSid()) return { status: 0, body: { error: "Couldn\u2019t find this session. Reload the page and try again." } };
        return Si.api(invitesPath(), "POST", { email, role, send: wanted });
      },
      onSent: () => { loadPlanInvites(true); },
    });
    $("invBody").append(f.form);
    w.addEventListener("click", (e) => { if (e.target.closest('[data-local="inviteclose"]')) close(); });
    w.addEventListener("keydown", (e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(); } });
    setTimeout(() => f.focus(), 0);
  }

  function openConfirm(key) {
    const cfg = confirmCfg(key); if (!cfg || hc) return;
    if (sheet) { const w = $("sheet"); sheet = null; w.classList.remove("open"); w.hidden = true; }
    hc = { cfg, st: R.holdIdle(), from: document.activeElement, half: false, closeAt: 0, sig: cfg.sig ? cfg.sig() : null };
    $("holdTitle").textContent = cfg.title; $("holdBody").innerHTML = cfg.body;
    const w = $("hold"); w.hidden = false; $("main").inert = true; document.body.classList.add("hc-open");
    renderHold(); $("holdBtn").focus({ preventScroll: true });
    hcTimer = setInterval(hcTick, 50);
    hcSay(cfg.title + " Press and hold the button to " + cfg.verb + ".");
  }
  function closeConfirm() {
    if (!hc) return;
    clearInterval(hcTimer); const from = hc.from; hc = null;
    $("hold").hidden = true; $("main").inert = !!(apOpen || sheet); document.body.classList.remove("hc-open");
    if (from && from.focus && document.contains(from)) from.focus({ preventScroll: true });
    update(true);
  }
  (() => {
    const hb = $("holdBtn"), inside = (ev) => { const r = hb.getBoundingClientRect(); return ev.clientX >= r.left - 24 && ev.clientX <= r.right + 24 && ev.clientY >= r.top - 24 && ev.clientY <= r.bottom + 24; };
    hb.addEventListener("pointerdown", (ev) => {
      if (!hc || ev.button !== 0) return; hcPtr = Date.now();
      try { hb.setPointerCapture(ev.pointerId); } catch (_) {}
      hcSet(R.holdStart(hc.st, Date.now(), hc.cfg.ms, "pointer"));
    });
    hb.addEventListener("pointermove", (ev) => { if (hc && hc.st.phase === "holding" && !inside(ev)) hcSet(R.holdCancel(hc.st, Date.now())); });
    ["pointerup", "pointercancel"].forEach((t) => hb.addEventListener(t, () => { if (hc && hc.st.phase === "holding") hcSet(R.holdCancel(hc.st, Date.now())); }));
    hb.addEventListener("keydown", (ev) => {
      if (ev.key !== " " && ev.key !== "Enter") return;
      ev.preventDefault(); hcPtr = Date.now();
      if (hc) hcSet(R.holdKeyDown(hc.st, Date.now(), hc.cfg.ms, ev.repeat));
    });
    hb.addEventListener("keyup", (ev) => { if ((ev.key === " " || ev.key === "Enter") && hc && hc.st.via === "key") hcSet(R.holdKeyUp(hc.st, Date.now())); });
    // A click with no hold before it is what a screen reader's or switch's activation sends: press once to arm, again to confirm.
    hb.addEventListener("click", () => { if (!hc || Date.now() - hcPtr < 2500) return; hcSet(R.pressOnce(hc.st, Date.now())); });
    hb.addEventListener("contextmenu", (ev) => ev.preventDefault());
  })();
  function submitReply() {
    const i = $("qReplyBox"), t = ((i && i.value) || "").trim();
    if (!R.replyOk(t)) return toast("Keep it under " + R.REPLY_MAX + " characters.", true);
    const id = qReply || qSel; if (!id) return;
    questionAct("reply", { questionId: id, text: t });
  }
  function submitAdd() {
    const i = $("qAddBox"), t = ((i && i.value) || "").trim();
    if (!t) return;
    if (R.questionPhase(room, state)) return toast(R.gateText(R.questionPhase(room, state), "question"), true);
    if (!R.questionOk(t)) return toast("Keep it under " + R.QUESTION_MAX + " characters.", true);
    questionAct("add", { text: t });   // the box stays open for the next one
  }
  document.addEventListener("keydown", (ev) => {
    if (ev.key === "Escape" && recv && !recv.hidden && !hc) { ev.preventDefault(); return recv.phase === "review" ? recvCancel() : recvHide(); }
    if (ev.key === "Tab" && recv && !recv.hidden && !hc) return trapTab(ev, $("recvPanel"));
    if (ev.key === "Escape" && hc) { ev.preventDefault(); return closeConfirm(); }
    if (ev.key === "Tab" && hc) return trapTab(ev, $("holdPanel"));
    if (ev.key === "Escape" && (recMenu || rxOpen) && !apOpen && !sheet) { recMenu = false; rxOpen = null; return update(true); }
    if (ev.key === "Escape" && sideOpen && !apOpen && !sheet) { sideOpen = false; return update(true); }
    if (ev.key === "Escape" && (apOpen || sheet)) { if (apOpen) closeAP(); else closeSheet(); return; }
    if (ev.key === "Tab" && (apOpen || sheet)) return trapTab(ev, apOpen ? $("apModal") : $("sheetPanel"));
    if (layout !== "phone" && state && page === "questions" && !apOpen && !sheet && !hc && !(recv && !recv.hidden)) {
      const tag = ev.target && ev.target.tagName, typing = /^(INPUT|TEXTAREA|SELECT)$/.test(tag || "") || (ev.target && ev.target.isContentEditable);
      const onBtn = (ev.key === "Enter" || ev.key === " ") && /^(BUTTON|A|SUMMARY)$/.test(tag || "");
      if (!typing && !onBtn) { const a = R.keyAction(ev.key, { meta: ev.metaKey, ctrl: ev.ctrlKey, alt: ev.altKey }); if (a && (a !== "cancel" || qEdit || qReply || qSel)) { ev.preventDefault(); return keyDo(a); } }
    }
    if (ev.target && ev.target.id === "secBox") { if (ev.key === "Enter") { ev.preventDefault(); return startSection(); } return; }
    // Key S: New section, outside text fields. The Questions workspace keeps S for "show on screen" (its own keys win there).
    if (state && page !== "questions" && !apOpen && !sheet && !hc && !(recv && !recv.hidden)) {
      const tg = ev.target && ev.target.tagName, typing = /^(INPUT|TEXTAREA|SELECT)$/.test(tg || "") || (ev.target && ev.target.isContentEditable);
      if (R.sectionKey(ev.key, { meta: ev.metaKey, ctrl: ev.ctrlKey, alt: ev.altKey }, typing, myRole())) { ev.preventDefault(); return openSection(); }
    }
    const id = ev.target && ev.target.id;
    if (id === "noteBox" || id === "dmBox" || id === "nEditBox") {
      if (id === "nEditBox" && ev.key === "Escape") { ev.preventDefault(); nEdit = null; nEditDraft = ""; return update(true); }
      // On a phone's keyboard Return is a new line and the Send button sends; with a real keyboard Enter sends and Shift+Enter breaks the line.
      if (R.enterSends(ev.key, ev.shiftKey, ev.isComposing) && (!coarsePointer() || ev.metaKey || ev.ctrlKey)) { ev.preventDefault(); return id === "noteBox" ? submitNote() : id === "dmBox" ? submitDm() : saveNoteEdit(); }
      return;
    }
    if (id === "titleBox") { if (ev.key === "Enter") { ev.preventDefault(); return saveTitle(); } if (ev.key === "Escape") { ev.preventDefault(); ev.stopPropagation(); return endTitle(); } return; }
    if (id === "emojiBox" && ev.key === "Enter") { ev.preventDefault(); const b = document.querySelector('[data-local="emojitype"]'); if (b) b.click(); return; }
    if (id === "qEditBox") {
      if (ev.key === "Escape") { ev.preventDefault(); return cancelEdit(); }
      if (ev.key === "Enter" && (ev.target.tagName === "INPUT" || ev.metaKey || ev.ctrlKey)) { ev.preventDefault(); return saveEdit(false); }
      return;
    }
    if (id === "quickNote" && ev.key === "Enter") { ev.preventDefault(); return submitQuick(); }
    if (id !== "qAddBox" && id !== "qReplyBox") return;
    if (ev.key === "Escape") { ev.preventDefault(); if (id === "qAddBox") { qAddDraft = ""; ev.target.value = ""; } else { qReply = null; qDraft = ""; } return update(true); }
    if (ev.key !== "Enter" || (ev.shiftKey && id === "qReplyBox")) return;
    ev.preventDefault();
    if (id === "qReplyBox") return submitReply();
    submitAdd();
  });
  document.addEventListener("focusout", (ev) => { if (ev.target && ev.target.id === "titleBox") setTimeout(() => { if (titleEdit && document.activeElement !== $("titleBox")) endTitle(); }, 120); });
  document.addEventListener("visibilitychange", () => { if (apOpen && !document.hidden) wake(); if (!document.hidden && shownConsole) update(); });
  // A phone's on-screen keyboard covers the bottom of the page: shrink the layout to what is visible so a composer stays above it.
  (() => {
    const vv = window.visualViewport; if (!vv) return;
    const set = () => { const kb = Math.max(0, window.innerHeight - vv.height - vv.offsetTop); document.documentElement.style.setProperty("--kb", kb > 80 ? Math.round(kb) + "px" : "0px"); if (kb > 80) window.scrollTo(0, 0); };
    vv.addEventListener("resize", set); vv.addEventListener("scroll", set);
  })();
  document.addEventListener("error", (ev) => { const t = ev.target; if (t && t.classList && t.classList.contains("thumbimg")) t.style.visibility = "hidden"; }, true);
  // A fold, an unfold or a turn: rebuild the layout (carrying the tab, sheets and drafts), also when a hinge appears or goes.
  let rz = 0;
  const refit = () => { clearTimeout(rz); rz = setTimeout(() => { if (shownConsole) buildLayout(false); }, 120); };
  window.addEventListener("resize", refit); window.addEventListener("orientationchange", refit);
  ["(horizontal-viewport-segments: 2)", "(vertical-viewport-segments: 2)"].forEach((q) => { try { matchMedia(q).addEventListener("change", refit); } catch (_) {} });
  if (window.viewport && window.viewport.addEventListener) { try { window.viewport.addEventListener("segmentschange", refit); } catch (_) {} }
  $("signinSkip").addEventListener("click", () => { if (signinOpen && signinOptional) leaveSignin(); });
  $("knockCancel").addEventListener("click", () => { knockGen++; forget(); showGate(); });
  $("endAgain").addEventListener("click", () => { dead = false; forget(); showGate(); });

  boot();
  }
})();
