// Greenroom co-host page (docs/specs/stage-cohost.md). The page holds no truth of its own: the Mac publishes one complete snapshot
// (C7.5), every press is an action with an id the Mac acknowledges (C7.4), and the page shows pending -> done or the error.
// Three separate layouts are built from the same data and actions: desktop (>= 1100 px: People and sources | Stage | a tabbed panel of Questions, Notes, Messages), tablet (640 to 1099: Stage | the same panel plus People) and phone (< 640:
// a remote control with five tabs, Live, Questions, Notes, Messages, People; recording lives in the top strip, never under a thumb). A fold or a rotation rebuilds the layout and carries the tab, sheets and drafts across.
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
  let code = null, token = null, myId = null;
  let state = null, rev = 0, offset = 0, cohosts = [];
  let levels = { microphone: 0, macSound: 0, phoneMic: 0 }, levelsAt = 0;
  let previewN = 0, previewAt = 0, previewBusy = false, previewAgain = false;
  let lastAck = 0, attempt = 0, streamGen = 0, knockGen = 0;
  let es = null, esOpen = false, pollTimer = 0, reopenTimer = 0, dead = false;
  let qSel = null, qEditOrig = "", kbOpen = false, dOpen = new Set(), qEdit = null, qEditDraft = "", noteDraft = "", connState = "connecting", sheet = null, sheetFrom = null, apOpen = false, apFrom = null, apAllowing = false, wakeLock = null, demo = null, tileSeen = {};
  let joinRole = null, builtRole = null;
  let dm = R.dmStore(), dmPeer = null, dmDrafts = {}, nEdit = null, nEditDraft = "", nUndo = null, stickNext = false;
  let layout = null, tab = "live", qMode = "top", qPile = "open", qAdd = false, qMenu = false, qReply = null, qDraft = "", qAddDraft = "", qUndo = null, qOpen = new Set(), armed = null, shownConsole = false;
  const pending = new Map();                // action id -> {key, type, timer, args, ack}  (ack: Rules.ackStart..., see K6.1)
  // Crew data (docs/specs/crew-catalyst-sync.md): records from the server, the outbox of unsent notes/messages, and whether the Mac is there.
  let recs = R.recStore(), outbox = [], macState = null, lastCatch = 0;
  const inflight = new Set();
  const macUp = () => R.macOnline(macState);
  const macDown = () => !macUp();
  let toastTimer = 0;

  // ---------- screens
  function screen(name) {
    for (const id of ["joinScreen", "knockScreen", "endScreen", "connectScreen", "console"]) $(id).hidden = id !== name;
    $("chip").hidden = name !== "console" && name !== "connectScreen";
    if (name !== "console") bodyMode(null);
    const h = { joinScreen: "joinTitle", knockScreen: "knockHead", endScreen: "endHead" }[name];
    if (h) { const e = $(h); if (e) e.focus({ preventScroll: true }); }
  }
  function setConn(s, text) {
    connState = s; document.querySelectorAll("[data-conn]").forEach((e) => { e.setAttribute("data-conn", s); });
    $("chip").dataset.state = s; $("chip").title = text || (s === "live" ? "Connected" : s === "problem" ? "Can’t reach the Mac’s server" : "Reconnecting…");
    $("chipText").textContent = text || (s === "live" ? "Connected" : s === "problem" ? "Can’t reach the Mac’s server" : "Reconnecting…");
  }
  function toast(text, isErr) {
    const t = $("toast"); t.textContent = text; t.className = "toast" + (isErr ? " err" : ""); t.hidden = false;
    clearTimeout(toastTimer); toastTimer = setTimeout(() => { t.hidden = true; }, isErr ? 7000 : 2500);
  }
  function endScreen(title, text, retry) {
    dead = true; stopAll();
    $("endHead").textContent = title; $("endText").textContent = text; $("endAgain").hidden = !retry;
    shownConsole = false; screen("endScreen");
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
      return { ok: r.ok, status: r.status, body: j };
    } catch (_) { return { ok: false, status: 0, body: null }; }
  }

  // Every crew call goes through here: the real server, or the pretend one in demo mode (cohost/demo.js answers the same paths).
  const api = (method, path, body, o) => (demo && demo.call ? demo.call(method, path, body) : call(method, path, body, o));

  // ---------- joining: the session code and a name, then the host allows (no private link, no #fragment)
  function saved() { try { return JSON.parse(store.get(SAVED) || "null"); } catch (_) { return null; } }
  function persist() { store.set(SAVED, JSON.stringify({ code, token, id: myId, role: joinRole })); }
  function forget() { code = token = myId = null; store.del(SAVED); }

  // Demo mode (localhost /cohost/#demo only): a fake Mac in cohost/demo.js feeds the page and answers its actions. Never loaded elsewhere.
  function startDemo() {
    const sc = document.createElement("script"); sc.src = "/cohost/demo.js?t=" + Date.now();
    sc.onerror = () => { showJoin("Couldn’t load the demo."); };
    sc.onload = () => {
      demo = window.CohostDemo; joinRole = demo.role; code = "205236"; token = "demo"; myId = "me"; dead = false; shownConsole = false; state = null; rev = 0;
      setConn("live");
      outboxLoad(); recs = R.recStore(); macState = null;
      demo.start({ onState, onCohosts, onLevels, onPreview, onAck, onDm, onRecord, onMac, toast });
      setTimeout(() => { catchUp(); flushOutbox(); }, 0);
    };
    document.body.appendChild(sc);
  }
  function boot() {
    if (R.demoMode(location.hostname, location.hash)) return startDemo();
    const kind = R.deviceKind(navigator.userAgent, window.innerWidth, navigator.maxTouchPoints);
    $("deviceWord").textContent = kind === "phone" ? "phone" : "computer";
    const s = saved();
    try { $("cname").value = localStorage.getItem("gr.cohost.name") || ""; } catch (_) {}
    const cc = $("ccode");
    { const fromLink = (location.hash || "").replace(/^#/, ""); if (R.isCode(fromLink)) cc.value = R.groupCode(fromLink); }   // /cohost/#CODE: from the home page or the team QR
    cc.addEventListener("input", () => { const g = R.groupCode(cc.value); if (cc.value !== g) cc.value = g; });
    // A saved co-host place resumes, unless the link carries a different code: a new QR or link always wins over an old session.
    const linked = fromHash();
    if (s && s.token && R.isCode(s.code) && (!R.isCode(linked) || linked === s.code)) { code = s.code; token = s.token; myId = s.id; joinRole = s.role || null; screen("connectScreen"); Api.originFor(s.code).then((o) => { useOrigin(o); watchKnock(true); }); }
    else { forget(); if (R.isCode(R.cleanCode(cc.value)) && R.isCode(fromHash())) checkLink(R.cleanCode(cc.value)); else showJoin(); }
  }
  function restart() { const c = R.cleanCode($("ccode").value); if (R.isCode(c) && R.isCode(fromHash())) checkLink(c); else showJoin(); }
  function fromHash() { return (location.hash || "").replace(/^#/, "").replace(/[^0-9]/g, ""); }
  // A link or QR to /cohost/#CODE: check the code with the server, then ask only for the name. A wrong-kind or ended code says so.
  async function checkLink(c) {
    screen("connectScreen");
    let r = { status: 0, body: null };
    try { r = await Api.find(c); if (r.status === 200) useOrigin(r.origin); if (!r.status) throw new Error("unreachable"); } catch (_) { return linkBad("Couldn\u2019t reach Greenroom. Check your connection."); }
    const bad = R.codeProblem("team", r.status, r.body);
    if (bad) return linkBad(bad);
    accepted = true; showJoin();
  }
  function linkBad(text) { accepted = false; showJoin(text); $("joinForm").hidden = true; $("joinLede").hidden = true; $("otherCode").hidden = false; }
  let accepted = false;
  // The name-only first screen (code accepted on the home page), or the full one (code and name) when the code is not accepted or went wrong.
  function joinLook() {
    $("ccodeField").hidden = accepted; $("otherCode").hidden = !accepted;
    $("joinTitle").textContent = accepted ? "What is your name?" : "Join the crew";
    $("joinLede").firstChild.textContent = accepted ? "Code " + R.groupCode($("ccode").value) + " is accepted. Your name tells the host who is asking. The host lets you in and picks your role, then you can help from this " : "Enter the session code and your name. The host lets you in and picks your role, then you can help from this ";
  }
  function showJoin(msg) { $("joinLede").hidden = false; if (msg) { accepted = false; $("joinForm").hidden = false; } joinLook(); dead = false; $("joinMsg").textContent = msg || ""; $("joinMsg").className = "msg" + (msg ? " err" : ""); busy($("joinBtn"), false); screen("joinScreen"); }
  function busy(b, on) { b.disabled = on; if (on) b.setAttribute("aria-busy", "true"); else b.removeAttribute("aria-busy"); }

  async function join(ev) {
    ev.preventDefault();
    const kind = R.deviceKind(navigator.userAgent, window.innerWidth, navigator.maxTouchPoints);
    const typed = R.cleanCode($("ccode").value);
    if (!R.isCode(typed)) { $("joinMsg").textContent = "The code has six digits. It is on the host’s screen in Greenroom."; $("joinMsg").className = "msg err"; $("ccode").focus(); return; }
    const name = R.cleanName($("cname").value);
    if (!name) { $("joinMsg").textContent = "Type your name so the host knows it is you."; $("joinMsg").className = "msg err"; $("cname").focus(); return; }
    try { localStorage.setItem("gr.cohost.name", name); } catch (_) {}
    busy($("joinBtn"), true); $("joinMsg").textContent = "";
    useOrigin(await Api.originFor(typed));
    const r = await call("POST", "/join", { code: typed, name, device: kind }, { noToken: true });
    if (r.status === 404) return showJoin("That code is not valid. Check it on the host’s screen in Greenroom.");
    if (!r.ok || !r.body || !r.body.cohostToken) return showJoin(r.status === 429 ? "Too many tries. Wait a minute, then try again." : (r.body && r.body.error) || "Couldn’t reach Greenroom. Check your connection and try again.");
    code = r.body.code; token = r.body.cohostToken; myId = r.body.id; joinRole = r.body.role || null; persist();
    $("knockName").textContent = name; screen("knockScreen");
    if (r.body.knockId) watchKnock(false); else enter();
  }

  async function watchKnock(resume) {
    const gen = ++knockGen;
    for (;;) {
      const r = await call("GET", "/" + code + "/knock");
      if (gen !== knockGen) return;
      // Resuming a saved place whose session is gone: start over at the join screen (with the link's code, if any), not a dead end.
      if (r.status === 404 && resume) { forget(); return restart(); }
      if (r.status === 404) return endScreen("The session ended", "The host closed this session, or the code no longer works.", false);
      if (r.status === 403) { forget(); return resume ? restart() : endScreen("You are no longer on the list", "Ask the host for the code.", false); }
      const st = r.ok && r.body && r.body.state;
      if (st === "allowed") {
        if (r.body.role) { joinRole = r.body.role; persist(); }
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
  function enter() { dead = false; shownConsole = false; state = null; rev = 0; lastAck = 0; attempt = 0; recs = R.recStore(); macState = null; outboxLoad(); screen("connectScreen"); setConn("connecting", "Connecting…"); openStream(); }
  function stopAll() { streamGen++; knockGen++; closeStream(); clearInterval(pollTimer); pollTimer = 0; clearTimeout(reopenTimer); for (const p of pending.values()) clearTimeout(p.timer); pending.clear(); }
  function closeStream() { if (es) { es.onopen = es.onerror = null; es.close(); es = null; } esOpen = false; }

  function openStream() {
    closeStream(); clearTimeout(reopenTimer);
    const gen = ++streamGen;
    if (typeof EventSource !== "undefined") {
      es = new EventSource(BASE + "/" + code + "/stream?t=" + enc(token) + "&after=" + lastAck);
      es.onopen = () => { if (gen !== streamGen) return; esOpen = true; attempt = 0; setConn("live"); catchUp(); flushOutbox(); };
      es.onerror = () => {
        if (gen !== streamGen) return;
        esOpen = false; closeStream(); setConn("connecting");
        reopenTimer = setTimeout(() => { if (gen === streamGen && !dead) openStream(); }, R.backoff(attempt++, Math.random()));
      };
      const on = (name, fn) => es.addEventListener(name, (ev) => { if (gen !== streamGen) return; let m; try { m = JSON.parse(ev.data); } catch (_) { return; } fn(m); });
      on("state", (m) => onState(m.rev, m.state)); on("preview", (m) => onPreview(m.n)); on("cohosts", (m) => onCohosts(m.cohosts));
      on("dm", onDm); on("record", (m) => onRecord(m && m.record)); on("mac", onMac); on("levels", (m) => onLevels(m.levels)); on("ack", onAck); on("bye", (m) => { const b = R.byeMessage(m && m.reason); endScreen(b.title, b.text, false); });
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
    const name = R.cleanName($("cname").value) || (() => { try { return R.cleanName(localStorage.getItem("gr.cohost.name") || ""); } catch (_) { return ""; } })() || "Crew";
    const kind = R.deviceKind(navigator.userAgent, window.innerWidth, navigator.maxTouchPoints);
    while (my === knockGen) {
      const r = await call("POST", "/join", { code, name, device: kind, cohostToken: token }, { noToken: true });
      if (my !== knockGen) return;
      if (r.ok && r.body && r.body.cohostToken) {
        vanished = false;
        token = r.body.cohostToken; myId = r.body.id; joinRole = r.body.role || joinRole; persist();
        if (r.body.knockId) { screen("knockScreen"); return watchKnock(false); }
        return enter();
      }
      if (!R.vanishedStillWaiting(until, Date.now()) || (r.status !== 404 && r.status !== 0 && r.status !== 429 && r.status < 500)) break;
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
    if (k === "ended") return roomVanished();
    if (k === "gone") { forget(); return endScreen("You are no longer on the crew", "The host removed you or made a new code. Ask them for the code.", false); }
    if (!r.ok || !r.body) { if (r.status !== 429) setConn("problem"); return; }
    setConn("live", "Connected (slow link)");
    if (Date.now() - lastCatch > 2500) { catchUp(); flushOutbox(); }
    const j = r.body;
    if (j.mac) onMac(j.mac);
    if (j.state && Number.isInteger(j.rev)) onState(j.rev, j.state);
    if (j.cohosts) onCohosts(j.cohosts);
    if (Number.isInteger(j.previewN)) onPreview(j.previewN);
    (j.acks || []).forEach(onAck);
  }

  // ---------- what arrives
  function onState(r, st) {
    if (!st || !r) return;
    if (r === rev && state) return;
    rev = r; state = st; offset = R.clockOffset(st.macNow, Date.now());
    if (!shownConsole) { shownConsole = true; screen("console"); buildLayout(true); }
    $("sessionName").textContent = st.sessionName || "";
    update();
  }
  function onCohosts(list) { cohosts = list || []; dm = R.dmRemember(dm, cohosts); if (shownConsole && builtRole && builtRole !== myRole()) return buildLayout(true); update(); }
  // My role: from the crew list the server sends (it can change while I am here: the host promotes or demotes), else what the join answer said.
  const myRole = () => { const m = cohosts.find((c) => c.id === myId); return R.roleOf((m && m.role) || joinRole); };
  const isMod = () => myRole() === "moderator";
  const nameOf = (id) => id === R.HOST_ID ? ((state && state.hostName) || "Host") : (cohosts.find((c) => c.id === id) || {}).label || (cohosts.find((c) => c.id === id) || {}).name || (dm.names && dm.names[id]) || "Co-host";
  // Whose private thread is open AND on screen right now (the Messages tab showing, the page in front), else null.
  const dmViewing = () => (shownConsole && layout && tab === "messages" && !document.hidden ? dmPeer : null);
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
  const myName = () => { const m = cohosts.find((c) => c.id === myId); return (m && (m.label || m.name)) || "You"; };
  // After a (re)connect: everything written since the last seq we saw.
  async function catchUp() {
    if (!code || dead) return;
    lastCatch = Date.now();
    for (let i = 0; i < 6; i++) {
      const r = await api("GET", "/" + code + "/records?after=" + recs.last);
      if (!r.ok || !r.body) return;
      const list = r.body.records || [];
      list.forEach((x) => onRecord(x, true));
      if (Number.isFinite(r.body.last) && r.body.last > recs.last) recs = Object.assign({}, recs, { last: r.body.last });
      if (!list.length) return;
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
    return { path: base + "/note/" + enc(it.noteId), body: it.kind === "noteEdit" ? { cid: it.cid, text: it.text } : { cid: it.cid, deleted: it.kind === "noteDelete" } };
  }
  async function outboxSend(it) {
    if (inflight.has(it.cid)) return 1;
    inflight.add(it.cid);
    const c = outboxCall(it), r = await api("POST", c.path, c.body);
    inflight.delete(it.cid);
    const cur = outbox.find((x) => x.cid === it.cid); if (!cur) return r.status;   // taken out meanwhile
    const res = R.outboxAfter(cur, { ok: r.ok, status: r.status, error: r.body && r.body.error });
    if (res.act === "drop") { outboxDrop(it.cid); if (r.body && r.body.record) onRecord(r.body.record); else update(); }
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
  const pendHtml = (r) => (!r.pending ? "" : r.pending === "failed"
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
    const p = pending.get(a.id); if (!p) return;
    clearTimeout(p.timer); pending.delete(a.id);
    if (p.type === "addSlide") { upload = null; if (p.item) p.item.resolve(a.ok ? { ok: true } : { ok: false, error: a.error || "The Mac could not add it." }); }
    if (p.type === "allowKnock" && a.ok && apOpen) { closeAP(); toast("Presenter let in"); }
    else if (p.type === "replyQuestion" && a.ok && sheet && sheet.kind === "reply") closeSheet();
    if (!a.ok) { toast(a.error || "The Mac could not do that.", true); giveBack(p); }
    else if (p.type === "clip") toast(R.clipDone(a));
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
    if (!p || !p.args || !p.args.text) return;
    if (p.type === "note") { const b = $("noteBox"); if (!noteDraft) { noteDraft = p.args.text; if (b && !b.value) { b.value = p.args.text; grow(b); } } }
    else if (p.type === "dm") { const to = p.args.to; if (!dmDrafts[to]) { dmDrafts[to] = p.args.text; const b = $("dmBox"); if (b && dmPeer === to && !b.value) { b.value = p.args.text; grow(b); } } }
  }
  const grow = (t) => { if (!t) return; t.style.height = "auto"; t.style.height = Math.min(t.scrollHeight + 2, 132) + "px"; };
  async function send(type, args) {
    const key = R.actionKey(type, args);
    if (pendingKeys().has(key)) return false;
    if (macDown() && R.needsMac(type)) { toast("The Mac is not connected. Try again when it is back.", true); return false; }
    const id = uid(), body = R.makeAction(type, args, rev, id);
    pending.set(id, { key, type, timer: 0, args, ack: R.ackStart(Date.now()) }); update();
    if (demo) { demo.handle(id, type, args || {}); return true; }
    let r = null;
    for (let i = 0; i < 3; i++) {
      r = await call("POST", "/" + code + "/action", body);
      if (r.status !== 0) break;
      await sleep(700);                    // same id again: the server queues it once
    }
    if (!pending.has(id)) return true;
    if (!r.ok) { if (r.status === 404) return endScreen("The session ended", "The host closed this session.", false); if (r.status === 403 && r.body && r.body.error === R.NEEDS_OPERATOR) { fail(id, R.NEEDS_OPERATOR); return false; } if (r.status === 403) { forget(); return endScreen("You are no longer on the crew", "Ask the host for the code.", false); } fail(id, R.failText(r.status, r.body && r.body.error)); return false; }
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
  async function sendFile(it) {
    const file = it.file, give = (t) => it.resolve({ ok: false, error: t });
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
    it.status = "adding"; it.pct = 100; if (upload) upload.phase = "adding";
    const aid = f.body.actionId;
    pending.set(aid, { key: "upload", type: "addSlide", item: it, timer: setTimeout(() => { fail(aid, "The Mac did not take the slide. Is Greenroom still open on it?"); it.resolve({ ok: false, error: "The Mac did not take it. Is Greenroom still open on it?" }); }, 90000) });
    renderRecv(); update(true);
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
        else if (st === "sending" || st === "adding") mid = '<span class="rbar"><i style="width:' + it.pct + '%"></i></span><span class="rsub">' + (st === "adding" ? "Adding on the Mac…" : it.pct + "%") + "</span>";
        else if (st === "done") mid = '<span class="rsub rok">Added</span>';
        else if (st === "failed") { mid = '<span class="rprob">' + esc(it.error) + "</span>"; right = '<button class="b" type="button" data-local="recvretry" data-val="' + i + '">Try again</button>'; }
        if (st === "done" && it.slideId && ph === "done") right = '<button class="b" type="button" data-local="recvshow" data-val="' + esc(it.slideId) + '">Show…</button>';
      }
      return '<li class="rfile' + (it.problem || it.status === "failed" ? " bad" : "") + '">' + thumb(it) + '<span class="rmid"><span class="rname ellip">' + esc(it.name) + "</span>" + mid + "</span>" + right + "</li>";
    };
    let title, lead = "", btns, empty = false;
    if (ph === "review" && !items.length) {
      empty = true; title = "Add to Screen"; lead = "These go in your Screen row. They will not show on the room screen until you switch to them.";
      btns = '<button class="b big wide" type="button" data-local="recvcancel">Cancel</button>';
    } else if (ph === "review") {
      const n = items.filter((x) => x.status === "ready").length;
      title = "Add to Screen"; lead = "These go in your Screen row. They will not show on the room screen until you switch to them.";
      btns = '<button class="b pri big wide" type="button" data-local="recvadd"' + (n ? "" : " disabled") + ">" + (n > 1 ? "Add " + n + " to Screen" : "Add to Screen") + '</button><button class="b big wide" type="button" data-local="pasteImage">Paste image</button><button class="b big wide" type="button" data-local="recvcancel">Cancel</button>';
    } else if (ph === "uploading") {
      title = "Adding to Screen…"; lead = sm.waiting + sm.busy > 1 ? "One after another. You can close this; it keeps going." : "You can close this; it keeps going.";
      btns = '<button class="b big wide" type="button" data-local="recvcancel"' + (sm.waiting ? "" : " disabled") + ">Cancel the rest</button><button class=\"b big wide\" type=\"button\" data-local=\"recvclose\">Close</button>";
    } else {
      title = sm.added ? R.addedText(sm.added) : "Nothing was added";
      lead = sm.failed ? sm.failed + (sm.failed === 1 ? " file" : " files") + " did not go through." : "They are in your Screen row, not on the room screen yet.";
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
  // A button that sends an action. Pending (same control) shows busy and ignores presses.
  function B(label, o) {
    o = o || {};
    const key = o.act ? R.actionKey(o.act, o.args) : "";
    const cs = key ? ctlState(key) : "", isBusy = cs === "busy", off = o.act ? offReason(o.act) : "";
    const arm = o.two && armed && armed.key === key && armed.until > Date.now();
    const a = [];
    a.push('class="b ' + (o.cls || "") + '"');
    if (o.act) { a.push('data-act="' + o.act + '"'); if (o.args) a.push('data-args="' + esc(JSON.stringify(o.args)) + '"'); if (o.two) a.push('data-two="1"'); }
    if (o.local) a.push('data-local="' + o.local + '"' + (o.val != null ? ' data-val="' + esc(o.val) + '"' : ""));
    if (o.pressed != null) a.push('aria-pressed="' + !!o.pressed + '"');
    if (off || cs === "sent") a.push('title="' + esc(off || R.SENT_TEXT) + '"'); else if (o.title) a.push('title="' + esc(o.title) + '"');
    if (isBusy) a.push('aria-busy="true"');
    if (cs === "sent") a[0] = a[0].replace('class="b ', 'class="b sent ');
    if (o.disabled || isBusy || cs === "sent" || off) a.push("disabled");
    const text = esc(arm ? (o.sure || "Sure?") : label);
    // A confirm shows the countdown draining: the page's own Are you sure? (3 s) and the Mac's mirrored ask.
    const d = o.drain || (arm ? R.drain(armed.until, ARM_MS, Date.now()) : null);
    if (d) { a[0] = a[0].replace('class="b ', 'class="b drain '); return "<button " + a.join(" ") + '><i style="--from:' + d.from + "%;animation-duration:" + d.ms + 'ms"></i><span>' + text + "</span></button>"; }
    return "<button " + a.join(" ") + ">" + text + "</button>";
  }
  function Sw(label, on, act, args, o) {
    o = o || {};
    const key = R.actionKey(act, args), cs = ctlState(key), isBusy = cs === "busy", off = offReason(act);
    return '<div class="switch"><span class="grow ellip">' + esc(label) + '</span><button class="tg" role="switch" aria-checked="' + !!on + '" aria-label="' + esc(label) + '" data-act="' + act + '" data-args="' + esc(JSON.stringify(args)) + '"' +
      (isBusy ? ' aria-busy="true"' : "") + (off ? ' title="' + esc(off) + '"' : "") + (o.disabled || cs || off ? " disabled" : "") + "></button></div>";
  }
  const card = (title, inner) => '<h2>' + esc(title) + "</h2>" + inner;

  // ---------- sections (shared by both layouts)
  const SEC = {
    cameras(st) {
      let h = (st.cameras || []).map((c) => Sw(c.name, c.on, "toggleCamera", { cameraId: c.id })).join("") || '<p class="small">No cameras yet.</p>';
      if (st.cameraNote) h += '<p class="small warn">' + esc(st.cameraNote) + "</p>";
      h += B("Add camera", { disabled: true, cls: "wide", title: "Needs the Mac’s screen" }) + '<p class="small">Needs the Mac’s screen.</p>';
      return card("Cameras", '<div class="stack">' + h + "</div>");
    },
    sound(st) {
      const mics = st.microphones || [];
      const has = mics.some((m) => m.id === "");
      const opts = (has ? "" : '<option value="">System default</option>') + mics.map((m) => '<option value="' + esc(m.id) + '"' + (m.id === st.micSelection ? " selected" : "") + ">" + esc(m.name || "System default") + "</option>").join("");
      let h = '<label class="small" for="micSel" style="margin:0">Microphone</label><select id="micSel" class="sel" data-pick="pickMic"' + (macDown() ? " disabled" : "") + '>' + opts + "</select>";
      h += '<div class="meterlab"><span>Microphone level</span></div><div class="meter" data-meter="microphone"><i></i></div>';
      h += Sw("Mac sound", st.macSound, "setMacSound", { on: !st.macSound });
      if (st.recordsMacSound) h += '<p class="small">Recorded with the video.</p>';
      h += '<div class="meterlab"><span>Mac sound level</span></div><div class="meter" data-meter="macSound"><i></i></div>';
      if (st.phoneMic) { h += '<div class="meterlab"><span>' + esc(st.phoneMic) + ' level</span></div><div class="meter" data-meter="phoneMic"><i></i></div><p class="small">Recorded on its own track</p>'; }
      return card("Sound", '<div class="stack">' + h + "</div>");
    },
  };


  // ---------- icons (24 px, drawn with currentColor)
  const IC = {
    live: '<circle cx="12" cy="12" r="3"/><path d="M7.5 7.5a6.4 6.4 0 0 0 0 9M16.5 7.5a6.4 6.4 0 0 1 0 9M4.7 4.7a10.4 10.4 0 0 0 0 14.6M19.3 4.7a10.4 10.4 0 0 1 0 14.6"/>',
    questions: '<path d="M4 5.5A2.5 2.5 0 0 1 6.5 3h11A2.5 2.5 0 0 1 20 5.5v8a2.5 2.5 0 0 1-2.5 2.5H11l-4.5 4v-4h0A2.5 2.5 0 0 1 4 13.5z"/><path d="M9 8h6M9 11.2h4"/>',
    people: '<circle cx="9" cy="8.5" r="3.3"/><path d="M2.8 20c.4-3.6 3-5.6 6.2-5.6s5.8 2 6.2 5.6"/><path d="M16 5.4a3.2 3.2 0 0 1 0 6.2M18.4 14.8c1.7.7 2.7 2.3 2.9 4.6"/>',
    messages: '<path d="M4 6.5A2.5 2.5 0 0 1 6.5 4h11A2.5 2.5 0 0 1 20 6.5v7a2.5 2.5 0 0 1-2.5 2.5h-6.2L7 19.8V16h-.5A2.5 2.5 0 0 1 4 13.5z"/><path d="M8.5 9h7M8.5 12h4.5"/>',
    send: '<path d="M4.5 12 20 4.5 15.5 20l-3.7-6.3z"/><path d="m11.8 13.7 3.2-3.5"/>',
    back: '<path d="m14.5 5.5-6.5 6.5 6.5 6.5"/>',
    edit: '<path d="M4 20h4L19 9a2.1 2.1 0 0 0-3-3L5 17z"/>',
    note: '<path d="M5 3.5h10l4 4V20a.5.5 0 0 1-.5.5h-13A.5.5 0 0 1 5 20z"/><path d="M14.5 3.5v4.5H19M8.5 12h7M8.5 15.5h7"/>',
    notes: '<path d="M5 3.5h10l4 4V20a.5.5 0 0 1-.5.5h-13A.5.5 0 0 1 5 20z"/><path d="M14.5 3.5v4.5H19M8.5 12h7M8.5 15.5h7"/>',
    projector: '<rect x="3" y="7" width="18" height="9" rx="2.5"/><circle cx="14.5" cy="11.5" r="2.4"/><path d="M6.5 11.5h2.5M7 16v2.5M17 16v2.5"/>',
    joincard: '<rect x="3.5" y="4.5" width="17" height="15" rx="2.5"/><path d="M7.5 9h4M7.5 12h3M7.5 15h5"/><rect x="14" y="9" width="3.5" height="3.5" rx=".6"/>',
    clear: '<circle cx="12" cy="12" r="8.5"/><path d="m9 9 6 6M15 9l-6 6"/>',
    clip: '<circle cx="6" cy="6.5" r="2.6"/><circle cx="6" cy="17.5" r="2.6"/><path d="M8.2 8l11.3 8.6M8.2 16l11.3-8.6"/>',
    presenter: '<circle cx="10" cy="8.5" r="3.5"/><path d="M3.5 20c.4-3.7 3-5.8 6.5-5.8M18 12.5v6M15 15.5h6"/>',
    prev: '<path d="m14.5 5.5-6.5 6.5 6.5 6.5"/>',
    next: '<path d="m9.5 5.5 6.5 6.5-6.5 6.5"/>',
    check: '<path d="m5 12.5 4.6 4.6L19 7.6"/>',
    more: '<circle cx="5.5" cy="12" r="1.6" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/><circle cx="18.5" cy="12" r="1.6" fill="currentColor" stroke="none"/>',
    plus: '<path d="M12 5v14M5 12h14"/>',
    addimage: '<rect x="3.5" y="4.5" width="17" height="15" rx="2.5"/><circle cx="9" cy="10" r="1.6"/><path d="m4 17 5-4.5 3.5 3 3-2.5 4.5 4"/>',
    display: '<rect x="3" y="4.5" width="18" height="12.5" rx="2.2"/><path d="M8.5 20.5h7M12 17v3.5"/>',
    photos: '<rect x="3.5" y="4.5" width="17" height="15" rx="2.5"/><circle cx="9" cy="10" r="1.6"/><path d="m4 17 5-4.5 3.5 3 3-2.5 4.5 4"/>',
    folder: '<path d="M3.5 7.5a2 2 0 0 1 2-2h4l2 2.2h7a2 2 0 0 1 2 2V17.5a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2z"/>',
    upload: '<path d="M12 16V4.5M7.5 9 12 4.5 16.5 9M4.5 15v3.5a1.5 1.5 0 0 0 1.5 1.5h12a1.5 1.5 0 0 0 1.5-1.5V15"/>',
    pasteimage: '<rect x="5" y="4.5" width="14" height="16.5" rx="2.5"/><path d="M9 4.5v-1h6v1M9 13l2 2 4-4.5"/>',
  };
  const icon = (n, cls) => '<svg class="ic ' + (cls || "") + '" viewBox="0 0 24 24" aria-hidden="true" focusable="false" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">' + (IC[n] || "") + "</svg>";
  // Opens the shared hold-to-confirm dialog (Stop recording, Remove presenter, Start fresh, a new Layout or Screen): a tap here only asks.
  const H = (label, kind, o) => '<button type="button" class="b big wide dangerbtn" data-local="confirm" data-val="' + kind + '"' + (o && o.disabled || macDown() ? " disabled" : "") + (macDown() ? ' title="' + R.MAC_WAIT + '"' : "") + ">" + esc(label) + "</button>";
  const initial = (s) => (String(s || "?").trim()[0] || "?").toUpperCase();
  const argsAttr = (o) => (o.act ? ' data-act="' + o.act + '" data-args="' + esc(JSON.stringify(o.args || {})) + '"' : o.local ? ' data-local="' + o.local + '"' + (o.val != null ? ' data-val="' + esc(o.val) + '"' : "") : "");
  const isBusy = (act, args) => !!act && !!ctlState(R.actionKey(act, args));
  const knockHtml = (c) => c.knock ? '<div class="knockb" role="alert"><div class="kt"><b class="ellip">' + esc(c.knock.label) + '</b><span>wants to present</span>' + (c.knock.browser ? '<span class="kbr">' + esc(c.knock.browser) + "</span>" : "") + '</div><div class="kbtn">' +
    B("Allow", { cls: "pri big", act: "allowKnock", args: { knockId: c.knock.id } }) + B("Decline", { cls: "big", act: "declineKnock", args: { knockId: c.knock.id } }) + "</div></div>" : "";
  const seg = (items, label) => '<div class="seg" role="group" aria-label="' + esc(label) + '">' + items.map((i) => '<button type="button" data-local="' + i.local + '" data-val="' + i.val + '" aria-pressed="' + i.on + '">' + i.text + "</button>").join("") + "</div>";
  // The presenter's card picture: the Mac's live thumbnail (a new URL per revision), else the monitor with the reason there is none.
  const presImg = (st, c) => { const th = R.presenterThumb(st, c); return th.has ? '<img class="thumbimg" data-pres alt="" src="' + thumbUrl(th.key, th.rev) + '">' : '<span class="thumbimg pres">' + icon("display") + '<span class="pl">' + esc(th.label) + "</span></span>"; };
  const thumbBox = (inner, on) => '<span class="tb">' + inner + (on ? '<span class="ck">' + icon("check") + "</span>" : "") + "</span>";

  // ---------- the phone and tablet sections (the desktop's are above)
  Object.assign(SEC, {
    upchip() {
      if (!recv || !recv.hidden || recv.phase !== "uploading") return "";
      const sm = R.recvSummary(recv.items), tot = sm.added + sm.busy + sm.waiting + sm.failed;
      return '<button type="button" class="upchip" data-local="recvopen" aria-label="Adding to Screen. Open"><i></i>' + (sm.added + 1 > tot ? tot : sm.added + 1) + "/" + tot + "</button>";
    },
    recpill(st) {
      if (isMod()) {
        const rw = R.recordWords(st), clk = R.formatClock(R.recordMs(st, offset, Date.now()));
        return '<span class="rread' + (rw.on ? " on" : "") + (rw.paused ? " paused" : "") + '" role="status" title="' + esc(R.recordReadout(st, clk)) + '"><i></i><span>' + esc(rw.text) + "</span>" + (rw.on ? ' <span class="clock" data-clock>' + clk + "</span>" : "") + "</span>";
      }
      const rw = R.recordWords(st), c = R.controls(st, macUp());
      const lab = rw.on ? (rw.paused ? "Paused" : "Recording") : "Record";
      const inner = rw.on ? (rw.paused ? '<span>Paused</span> ' : "") + '<span class="clock" data-clock>' + R.formatClock(R.recordMs(st, offset, Date.now())) + "</span>" : "<span>" + esc(rw.text === "Not recording" ? "Record" : rw.text) + "</span>";
      return '<button type="button" class="rpill' + (rw.on ? " on" : "") + (rw.paused ? " paused" : "") + '" data-local="recsheet" aria-haspopup="dialog" aria-label="' + esc(lab + ". Open the recording controls") + '"><i></i>' + inner + "</button>";
    },
    strip(st) {
      const ps = R.presenterShort(st);
      return SEC.recpill(st) + SEC.upchip() + '<span class="spres"><i class="pd ' + ps.state + '" aria-hidden="true"></i><span>' + esc(ps.text) + '</span></span><span class="sconn" data-conn="' + connState + '" role="img" aria-label="Connection"></span>';
    },
    // The host's "Are you sure?" with its countdown: at the TOP, never under a thumb.
    askb(st) {
      const c = R.controls(st, macUp()); if (!c.ask) return "";
      const left = R.askLeft(c.ask, offset, Date.now());
      return '<div class="askb" role="alert"><div class="at">' + esc(c.ask.title || "Are you sure?") + '</div><div class="ad">' + esc(c.ask.detail || "") + (left != null ? ' <span data-askleft>' + left + "s</span>" : "") + "</div>" +
        (c.askConfirmType ? '<div class="abtn">' + B(c.ask.keep || "Keep going", { act: "keepRecording", cls: "big" }) + B(c.ask.confirm || "Yes", { cls: "dng big", act: c.askConfirmType, drain: R.askDrain(c.ask, offset, Date.now()) }) + "</div>" : '<div class="ad">The host is ending the session.</div>') + "</div>";
    },
    knockB(st) { return knockHtml(R.controls(st, macUp())); },
    lrow(st) {
      const cards = (st.layoutCards || []).map((c) => '<button class="chip" data-local="confirm" data-val="layout:' + esc(c.id) + '" aria-pressed="' + !!c.selected + '"' +
        (isBusy("pickLayout", { preset: c.id }) ? ' aria-busy="true" disabled' : macDown() ? ' disabled title="' + R.MAC_WAIT + '"' : "") + ">" + thumbBox('<img class="thumbimg" alt="" loading="lazy" src="' + thumbUrl(c.thumb, c.thumbRev) + '">', c.selected) +
        '<span class="ct ellip">' + esc(c.title) + "</span></button>").join("");
      return '<h3 class="rh">Layout</h3><div class="hrow" role="group" aria-label="Layouts">' + cards + "</div>";
    },
    srow(st) {
      const cards = (st.slideCards || []).map((c) => '<div class="chip wrapchip' + (c.onAir ? " on" : "") + (flashId === c.id ? " flash" : "") + '" data-sid="' + esc(c.id) + '">' +
        '<button class="chipb" data-local="confirm" data-val="screen:' + esc(c.id) + '" aria-pressed="' + !!c.onAir + '"' + (isBusy("pickSlide", { slideId: c.id }) ? ' aria-busy="true" disabled' : macDown() ? ' disabled title="' + R.MAC_WAIT + '"' : "") + ">" +
        thumbBox(c.isPresenter ? presImg(st, c) : '<img class="thumbimg" alt="" loading="lazy" src="' + thumbUrl(c.thumb, c.thumbRev) + '">', c.onAir) +
        '<span class="ct ellip">' + esc(c.title) + '</span><span class="cs">' + (c.onAir ? "Showing" : "Tap to show") + "</span></button>" +
        (c.isPresenter ? "" : '<button class="chipmore" data-local="slidesheet" data-val="' + esc(c.id) + '" aria-label="More for ' + esc(c.title) + '">' + icon("more") + "</button>") + "</div>").join("");
      let up;
      if (upload) up = '<div class="chip addchip"><span class="ct ellip">' + esc(upload.name) + '</span><span class="bar2"><i style="width:' + upload.pct + '%"></i></span><span class="cs">' + (upload.phase === "adding" ? "Adding on the Mac…" : upload.pct + "%") + "</span></div>";
      else up = '<button class="chip addchip" data-local="addSlide">' + icon("plus") + '<span class="ct">Add slide</span><span class="cs">Photo, PDF or paste</span></button>';
      return '<h3 class="rh">Screen</h3><div class="hrow" role="group" aria-label="Screen">' + cards + up + "</div>";
    },
    tiles(st) {
      const t = R.tiles(st, macUp());
      // The desktop already has Add slide in the Screen row and Add a presenter in the left rail.
      if (layout === "desktop") t.tiles = t.tiles.filter((x) => x.id !== "addslide" && x.id !== "presenter");
      const tile = (x) => {
        const busy = isBusy(x.act, x.args), sw = !x.kind;
        const sub = !x.enabled && x.help ? x.help : x.sub;
        return '<button class="tile' + (x.on ? " on" : "") + '"' + argsAttr(x) + (sw ? ' aria-pressed="' + !!x.on + '"' : "") + (busy && ctlState(R.actionKey(x.act, x.args)) === "busy" ? ' aria-busy="true"' : "") + (!x.enabled || busy ? " disabled" : "") + ">" +
          icon(x.id, "ti") + '<span class="tt"><b>' + esc(x.title) + "</b><small>" + esc(sub) + "</small></span>" + (sw ? '<span class="tstate" aria-hidden="true">' + (x.on ? icon("check") : "") + "</span>" : "") + "</button>";
      };
      return '<div class="tgrid">' + t.tiles.map(tile).join("") + "</div>";
    },
    qtop(st) {
      const c = R.questionCard(st, qMode, Date.now() + offset);
      let h = "";
      if (c.onScreen) {
        const r = c.onScreen;
        h += '<div class="qon"><div class="qflag">On screen</div><div class="qtext clamp2">' + esc(r.text) + '</div><div class="qmeta">' + esc(r.meta) + '</div><div class="qacts2">' +
          r.buttons.map((b) => b.kind === "edit" ? B(b.title, { local: "edit", val: r.id, cls: "big" }) : B(b.title, { act: "question", args: { action: b.action, questionId: r.id }, cls: (b.prominent ? "pri " : "") + "big" })).join("") + "</div></div>";
      }
      h += '<div class="qsegs">' + seg([{ local: "qpile", val: "open", on: qPile === "open", text: "Open " + c.openCount }, { local: "qpile", val: "answered", on: qPile === "answered", text: "Answered " + c.answeredCount }], "Piles") +
        (c.showsSwitch && qPile === "open" ? seg([{ local: "qmode", val: "top", on: c.mode === "top", text: "Top" }, { local: "qmode", val: "new", on: c.mode === "new", text: "New" }], "Order") : "") +
        '<button class="b icob" data-local="qmenusheet" aria-label="More about questions">' + icon("more") + "</button></div>";
      return h;
    },
    qlist(st) {
      const c = R.questionCard(st, qMode, Date.now() + offset);
      const rows = qPile === "open" ? c.open : c.answered, total = c.openCount + c.answeredCount;
      const mainOf = (r) => qPile === "open" ? r.buttons.find((b) => b.kind === "action") : r.menu.find((b) => b.action === "show");
      let h = "";
      if (st.questionsNote) h += '<p class="small">' + esc(st.questionsNote) + "</p>";
      if (st.questionsProblem) h += '<p class="small err-t">' + esc(st.questionsProblem) + "</p>";
      h += rows.map((r) => {
        const open = qOpen.has(r.id), m = mainOf(r);
        return '<div class="qrow' + (qPile === "answered" ? " quiet" : "") + '" data-qid="' + esc(r.id) + '"><div class="qtext' + (open ? "" : " clamp") + '">' + esc(r.text) + "</div>" +
          (r.isLong ? '<button class="linkbtn" data-local="expand" data-val="' + esc(r.id) + '">' + (open ? "Show less" : "Show all") + "</button>" : "") +
          (r.meta ? '<div class="qmeta">' + esc(r.meta) + "</div>" : "") + (r.reply ? '<div class="small">Replied: ' + esc(r.reply) + "</div>" : "") +
          '<div class="qacts2">' + (m ? B(m.title, { act: "question", args: { action: m.action, questionId: r.id }, cls: "pri big" }) : "") + B("Edit", { local: "edit", val: r.id, cls: "big" }) +
          '<button class="b icob big" data-local="qsheet" data-val="' + esc(r.id) + '" aria-label="More actions">' + icon("more") + "</button></div></div>";
      }).join("");
      if (!rows.length) h += '<p class="empty">' + esc(R.questionEmpty(qPile, total)) + "</p>";
      if (qUndo && qUndo.until > Date.now()) h += '<div class="undo"><span class="grow">Question deleted</span>' + B("Undo", { act: "question", args: { action: "restore", questionId: qUndo.id } }) + "</div>";
      return h;
    },
    pres2(st) {
      const p = st.presenter || {}, c = R.controls(st, macUp());
      let h = layout === "desktop" ? "" : knockHtml(c);
      h += '<h3 class="rh">Presenter</h3><div class="pcard"><div class="line"><span class="dotl ' + (p.tone === "live" ? "live" : "") + '"></span><span class="grow"><b>' + esc(p.text || "No presenter") + "</b></span>" +
        (p.inRecording ? '<span class="badge">In the recording</span>' : "") + "</div>";
      if (p.stats) h += '<p class="small">' + esc(p.stats) + "</p>";
            if ((c.usePresentationEnabled) && !p.inRecording) h += B("Put the screen in the recording", { act: "usePresentation", cls: "wide big" });
      h += '<div class="pbtns">' + B("Stop presenting", { act: "stopPresenting", two: true, sure: "Sure? Stop", disabled: !c.stopPresentingEnabled, cls: "big" }) +
        "</div>" + (c.removePresenterEnabled ? H("Remove presenter\u2026", "removePresenter") : "") + "</div>" +
        '<button class="apbtn" data-local="addPresenter">' + icon("presenter", "ti") + '<span class="tt"><b>Add a presenter</b><small>Hold a QR code up to their laptop</small></span></button>';
      return h;
    },
    // The crew: the host, then everyone helping, each with a role badge and a message button (never one for yourself).
    hosts(st) {
      const dmBtn = (id, name) => { const u = dm.unread[id] || 0; return '<button class="b icob dmbtn" data-local="dmopen" data-val="' + esc(id) + '" aria-label="Message ' + esc(name) + (u ? ", " + u + " unread" : "") + '">' + icon("messages") + (u ? '<span class="n">' + u + "</span>" : "") + "</button>"; };
      const row = (id, name, role, me) => '<li class="prow"><span class="av' + (role === "host" ? " host" : "") + '" aria-hidden="true">' + esc(initial(name)) + '</span><span class="grow ellip">' + esc(name) + "</span>" +
        '<span class="badge' + (role === "host" ? "" : " muted") + '">' + R.roleLabel(role) + "</span>" + (me ? '<span class="you">You</span>' : dmBtn(id, name)) + "</li>";
      const rows = row(R.HOST_ID, st.hostName || "Host", "host", false) + cohosts.map((c) => row(c.id, c.label || c.name || "Crew", R.roleOf(c.role), c.id === myId)).join("");
      return '<h3 class="rh">Crew</h3><ul class="plist crew">' + rows + '</ul><p class="small seats">' + esc(R.seatsText(cohosts)) + "</p>";
    },
    // Notes: one thread for the host and the whole crew, newest at the bottom.
    clips() {
      const c = R.clipState(state), can = R.can(myRole(), "clip");
      if (!can) return "";
      return '<span class="clips">Clip last ' + R.CLIP_MINUTES.map((m) => '<button type="button" class="linkbtn" data-act="clip" data-args=\'{"minutes":' + m + "}'" + (c.available && macUp() ? "" : ' disabled title="' + esc(macUp() ? c.reason : R.MAC_WAIT) + '"') + ">" + m + "</button>").join(" · ") + " min</span>";
    },
    notesList(st) {
      const rows = R.noteRowsWith(notesNow(), outbox, { id: myId, role: myRole(), name: myName() }, {});
      let h = rows.map((r) => {
        const editing = nEdit === r.id;
        return '<article class="nrow' + (r.pending ? " pend" + (r.pending === "failed" ? " failed" : "") : "") + '" data-nid="' + esc(r.id) + '"><span class="av' + (r.isHost ? " host" : "") + '" aria-hidden="true">' + esc(r.initial) + '</span><div class="nb"><div class="nh"><b>' + esc(r.label) + "</b>" + (r.isHost ? '<span class="badge">Host</span>' : "") +
          '<span class="nt mono">' + esc(r.time) + "</span>" + (r.take ? '<span class="tchip mono" title="Time into the take">' + esc(r.takeText) + "</span>" : "") + (r.edited ? '<span class="ned">edited</span>' : "") + "</div>" +
          (editing ? '<div class="ied"><textarea id="nEditBox" class="note" rows="3" maxlength="' + (R.NOTE_MAX + 40) + '" aria-label="Edit the note">' + esc(nEditDraft) + '</textarea><div class="ibtns">' + B("Cancel", { local: "noteEditCancel" }) + B("Save", { local: "noteEditSave", cls: "pri" }) + "</div></div>"
            : '<p class="ntext">' + esc(r.text) + "</p>" + (r.canEdit ? '<div class="nacts"><button class="linkbtn" data-local="noteEdit" data-val="' + esc(r.id) + '">Edit</button><button class="linkbtn dl" data-local="noteDelete" data-val="' + esc(r.id) + '">Delete</button></div>' : "") + pendHtml(r)) + "</div></article>";
      }).join("");
      if (!rows.length) h = '<p class="empty">No notes yet. Everyone on the crew sees every note.</p>';
      if (nUndo && nUndo.until > Date.now()) h += '<div class="undo"><span class="grow">Note deleted</span>' + B("Undo", { local: "noteRestore", val: nUndo.id }) + "</div>";
      return h;
    },
    // Messages: the people to write to, or one private thread.
    dmHead(st) {
      const p = dmPeer ? peers().find((x) => x.id === dmPeer) : null;
      if (!p) return '<h3 class="rh">Private messages</h3>';
      return '<div class="dmth"><button class="b icob" data-local="dmback" aria-label="Back to the crew">' + icon("back") + '</button><span class="av' + (p.role === "host" ? " host" : "") + '" aria-hidden="true">' + esc(initial(p.name)) + '</span><span class="grow"><b class="ellip">' + esc(p.name) + "</b><small>" + (p.left ? "Left" : R.roleLabel(p.role)) + "</small></span></div>";
    },
    dmBody(st) {
      const list = peers(), p = dmPeer ? list.find((x) => x.id === dmPeer) : null;
      if (!p) {
        return '<ul class="plist peers">' + list.map((x) => '<li><button class="peer" data-local="dmopen" data-val="' + esc(x.id) + '"><span class="av' + (x.role === "host" ? " host" : "") + '" aria-hidden="true">' + esc(initial(x.name)) + '</span><span class="pm"><span class="pn"><b class="ellip">' + esc(x.name) + '</b><span class="badge muted">' + (x.left ? "Left" : R.roleLabel(x.role)) + "</span></span>" +
          '<small class="ellip">' + (x.last ? (x.last.mine ? "You: " : "") + esc(x.last.text) : "No messages yet") + "</small></span>" + (x.unread ? '<span class="n" aria-label="' + x.unread + ' unread">' + x.unread + "</span>" : "") + "</button></li>").join("") + "</ul>";
      }
      const th = R.dmThreadWith(dm.threads[p.id], outbox, p.id, myId);
      if (!th.length) return '<p class="empty quietnote">' + esc(R.DM_EMPTY) + "</p>";
      return th.map((m) => '<div class="bub ' + (m.from === myId ? "mine" : "theirs") + (m.pending ? " pend" : "") + '"><p>' + esc(m.text) + '</p>' + (m.pending ? pendHtml(m).replace(/class="nacts /, 'class="nacts bpend ') : '<span class="bt mono">' + esc(R.wallClock(m.at)) + "</span>") + "</div>").join("");
    },
  });

  // ---------- the desktop's sections: the Questions workspace (keyboard first) and collapsible Cameras and Sound
  const peers = () => R.peerList(state && state.hostName, cohosts, myId, dm);
  const editorHtml = (st, id) => {
    const q = (st.questions || []).find((x) => x.id === id), fresh = !!q && q.status === "new", n = R.cleanQuestion(qEditDraft).length;
    return '<div class="ied"><p class="small">Original</p><p class="orig">' + esc(qEditOrig) + '</p><textarea id="qEditBox" class="note qedit" rows="3" maxlength="' + (R.QUESTION_MAX + 40) + '" aria-label="The question’s words">' + esc(qEditDraft) + "</textarea>" +
      '<p class="small count"><span id="qEditCount" class="' + (n > R.QUESTION_MAX ? "err-t" : "") + '">' + n + "</span> / " + R.QUESTION_MAX + ' · The new words show everywhere, for everyone. ⌘/Ctrl+Enter saves.</p>' +
      '<div class="ibtns">' + B("Cancel", { local: "editCancel" }) + B("Save", { local: "editSave", cls: fresh ? "" : "pri" }) + (fresh ? B("Save and show", { local: "editSaveShow", cls: "pri" }) : "") + "</div></div>";
  };
  const qIds = (c) => (c.onScreen ? [c.onScreen.id] : []).concat((qPile === "open" ? c.open : c.answered).map((r) => r.id));
  const collapse = (key, title, inner) => '<details class="coll" data-coll="' + key + '"' + (dOpen.has(key) ? " open" : "") + "><summary>" + esc(title) + "</summary>" + inner + "</details>";
  Object.assign(SEC, {
    camsC(st) { return collapse("cams", "Cameras", SEC.cameras(st).replace(/^<h2>.*?<\/h2>/, "")); },
    sndC(st) { return collapse("snd", "Sound", SEC.sound(st).replace(/^<h2>.*?<\/h2>/, "")); },
    dqtop(st) {
      const c = R.questionCard(st, qMode, Date.now() + offset);
      const tools = '<span class="qtools"><span class="kbwrap"><button class="b" data-local="kbhelp" aria-label="Keyboard shortcuts" aria-expanded="' + kbOpen + '">?</button>' +
        (kbOpen ? '<div class="pop kbpop" role="dialog" aria-label="Keyboard shortcuts"><h3 class="rh">Shortcuts</h3>' + R.KEY_HELP.map((k) => '<div class="kbrow"><kbd>' + esc(k[0]) + "</kbd><span>" + esc(k[1]) + "</span></div>").join("") + "</div>" : "") + "</span>" +
        '<span class="qmenu"><button class="b" data-local="qmenu" aria-label="More about questions" aria-expanded="' + qMenu + '">\u2026</button>' +
        (qMenu ? '<div class="pop">' + Sw("Everyone sees all questions", !!st.everyoneSees, "setEveryoneSees", { on: !st.everyoneSees }) + (st.questionsLink ? B("Copy link", { local: "copy", val: st.questionsLink }) : "") +
          (R.can(myRole(), "startFresh") ? H("Start fresh\u2026", "startFresh") : "") + "</div>" : "") + "</span></span>";
      let h = "";
      if (c.onScreen) {
        const r = c.onScreen;
        h += '<div class="qon dq' + (qSel === r.id ? " sel" : "") + '" data-qid="' + esc(r.id) + '"><div class="qflag">On screen</div><div class="qtext">' + esc(r.text) + '</div><div class="qmeta">' + esc(r.meta) + "</div>" +
          (qEdit === r.id ? editorHtml(st, r.id) : '<div class="qacts">' + r.buttons.map((b) => b.kind === "edit" ? B(b.title, { local: "edit", val: r.id }) : B(b.title, { act: "question", args: { action: b.action, questionId: r.id }, cls: b.prominent ? "pri" : "" })).join("") + "</div>") + "</div>";
      }
      h += '<div class="qsegs">' + seg([{ local: "qpile", val: "open", on: qPile === "open", text: "Open " + c.openCount }, { local: "qpile", val: "answered", on: qPile === "answered", text: "Answered " + c.answeredCount }], "Piles") +
        (c.showsSwitch && qPile === "open" ? seg([{ local: "qmode", val: "top", on: c.mode === "top", text: "Top" }, { local: "qmode", val: "new", on: c.mode === "new", text: "New" }], "Order") : "") + tools + "</div>";
      if (st.questionsNote) h += '<p class="small">' + esc(st.questionsNote) + "</p>";
      if (st.questionsProblem) h += '<p class="small err-t">' + esc(st.questionsProblem) + "</p>";
      return h;
    },
    dqlist(st) {
      const c = R.questionCard(st, qMode, Date.now() + offset);
      const rows = qPile === "open" ? c.open : c.answered, total = c.openCount + c.answeredCount;
      let h = rows.map((r) => {
        const open = qOpen.has(r.id), editing = qEdit === r.id, replying = qReply === r.id;
        const main = qPile === "open" ? B("Show", { act: "question", args: { action: "show", questionId: r.id }, cls: "pri" }) : B("Show again", { act: "question", args: { action: "show", questionId: r.id }, cls: "pri" });
        const rp = r.buttons.find((b) => b.kind === "reply");
        return '<div class="qrow dq' + (qSel === r.id ? " sel" : "") + (qPile === "answered" ? " quiet" : "") + '" data-qid="' + esc(r.id) + '" aria-selected="' + (qSel === r.id) + '">' +
          '<div class="qtext' + (open || editing ? "" : " clamp") + '">' + esc(r.text) + "</div>" +
          (r.isLong && !editing ? '<button class="linkbtn" data-local="expand" data-val="' + esc(r.id) + '">' + (open ? "Show less" : "Show all") + "</button>" : "") +
          (r.meta ? '<div class="qmeta">' + esc(r.meta) + "</div>" : "") + (r.reply && !replying ? '<div class="small">Replied: ' + esc(r.reply) + "</div>" : "") +
          (editing ? editorHtml(st, r.id) :
            (replying ? '<div class="ied"><input id="qReplyBox" class="note" type="text" maxlength="' + R.REPLY_MAX + '" autocomplete="off" enterkeyhint="send" placeholder="Reply to the person who asked" aria-label="Reply" value="' + esc(qDraft) + '"><p class="small">Only the person who asked sees this. Empty takes it back.</p><div class="ibtns">' + B("Cancel", { local: "replyCancel" }) + B("Send reply", { local: "replySend", cls: "pri" }) + "</div></div>" : "") +
            '<div class="qacts">' + main + (qPile === "open" && rp ? B(rp.title, { local: "reply", val: r.id }) : "") + B("Edit", { local: "edit", val: r.id }) +
            (qPile === "open" ? B("Answered", { act: "question", args: { action: "answered", questionId: r.id } }) : "") +
            '<button class="b icob" data-local="qsheet" data-val="' + esc(r.id) + '" aria-label="More actions">…</button></div>') + "</div>";
      }).join("");
      if (!rows.length) h += '<p class="empty">' + esc(R.questionEmpty(qPile, total)) + "</p>";
      if (qUndo && qUndo.until > Date.now()) h += '<div class="undo"><span class="grow">Question deleted</span>' + B("Undo", { act: "question", args: { action: "restore", questionId: qUndo.id } }) + "</div>";
      return h;
    },
  });

  // Moves, shows, edits or answers the selected question from the keyboard (Rules.keyAction).
  function keyDo(act) {
    const c = R.questionCard(state, qMode, Date.now() + offset), ids = qIds(c);
    const row = c.onScreen && c.onScreen.id === qSel ? c.onScreen : c.open.concat(c.answered).find((r) => r.id === qSel);
    if (act === "next" || act === "prev") { qSel = R.moveSel(ids, qSel, act === "next" ? 1 : -1); update(true); const e = document.querySelector('.dq.sel'); if (e && e.scrollIntoView) e.scrollIntoView({ block: "nearest" }); return; }
    if (act === "help") { kbOpen = !kbOpen; return update(true); }
    if (act === "add") { const b = $("qAddBox"); if (b) b.focus(); return; }
    if (act === "cancel") { if (qEdit) return cancelEdit(); if (qReply) { qReply = null; qDraft = ""; return update(true); } if (kbOpen) { kbOpen = false; return update(true); } qSel = null; return update(true); }
    if (!row) return;
    if (act === "edit") return openEdit(row.id);
    if (act === "reply") { const q = (state.questions || []).find((x) => x.id === row.id); if (!q || q.status === "answered") return; qReply = row.id; qDraft = q.reply || ""; update(true); return focusBox("qReplyBox"); }
    if (act === "toggleShow") return send("question", { action: c.onScreen && c.onScreen.id === row.id ? "hide" : "show", questionId: row.id });
    if (act === "answered") { const q = (state.questions || []).find((x) => x.id === row.id); if (q && q.status !== "answered") send("question", { action: "answered", questionId: row.id }); }
  }

  const PREVIEWM = '<div class="progw"><div class="prog"><img id="progImg" alt="Program picture" hidden><div class="none" id="progNone">The picture shows up here once the Mac sends it.</div><span class="pbadge" id="progBadge"></span></div><p class="ago" id="progAgo"></p></div>';
  const QADD = '<div class="qadd"><input id="qAddBox" class="note" type="text" maxlength="' + R.QUESTION_MAX + '" autocomplete="off" enterkeyhint="send" placeholder="Add a question" aria-label="Add a question"><button class="b pri big" data-local="qaddSend">Add</button></div>';
  const COMPHINT = '<p class="chint">Enter sends · Shift+Enter for a new line</p>';
  const NCOMP = '<div class="compw"><div class="comp"><textarea id="noteBox" class="note" rows="1" maxlength="' + (R.NOTE_MAX + 40) + '" placeholder="Write a note for the crew" aria-label="Write a note"></textarea><button class="b pri send" data-local="noteSend" aria-label="Send note">' + icon("send") + "</button></div>" + COMPHINT + "</div>";
  const DMCOMP = '<div id="dmComp" class="compw" hidden><p id="dmWhy" class="small cwhy" hidden></p><div class="comp"><textarea id="dmBox" class="note" rows="1" maxlength="' + (R.DM_MAX + 40) + '" aria-label="Write a message"></textarea><button id="dmSendBtn" class="b pri send" data-local="dmSend" aria-label="Send message">' + icon("send") + "</button></div>" + COMPHINT + "</div>";
  const mod = () => isMod();
  const PANES = {
    live: () => sec("knockB", "knockw") + PREVIEWM + '<p class="minimsg">Layouts and quick controls need a wider screen. Record, the presenter and questions are here.</p>' + sec("lrow", "rowsec") + sec("srow", "rowsec") + sec("tiles", "tilesec"),
    questions: () => layout === "desktop" ? sec("dqtop", "dqtop") + sec("dqlist", "dqlist") + QADD : sec("qtop", "qtop") + sec("qlist", "qlist") + QADD,
    notes: () => '<div class="chatp"><div class="chead"><span class="eyebrow">Shared notes</span>' + sec("clips", "clipw") + "</div>" + sec("notesList", "thread", ' data-stick="1"') + NCOMP + "</div>",
    messages: () => '<div class="chatp">' + sec("dmHead", "dmhead") + sec("dmBody", "thread dmbody", ' data-stick="1"') + DMCOMP + "</div>",
    people: () => mod() ? sec("hosts", "psec") : sec("pres2", "psec") + sec("hosts", "psec") + sec("cameras", "psec card") + sec("sound", "psec card"),
  };
  const TAB_LABEL = { live: "Live", questions: "Questions", notes: "Notes", messages: "Messages" };
  const tabLabel = (id) => id === "people" ? (isMod() ? "Crew" : "People") : TAB_LABEL[id];
  // The tabs each layout has. A moderator has no Live tab, and on a desktop its Questions are the main column, not a tab.
  const tabIds = () => layout === "phone" ? (isMod() ? ["questions", "notes", "messages", "people"] : ["live", "questions", "notes", "messages", "people"])
    : layout === "tablet" ? ["questions", "notes", "messages", "people"] : isMod() ? ["notes", "messages", "people"] : ["questions", "notes", "messages"];
  const tabBtn = (id) => '<button role="tab" data-local="tab" data-val="' + id + '" aria-selected="false" aria-label="' + tabLabel(id) + '">' + icon(id) + '<span class="tl">' + tabLabel(id) + '</span><span class="n" data-n="' + id + '" hidden></span></button>';
  const paneEl = (id) => '<div class="pane' + (id === "questions" ? " qpane" : id === "notes" || id === "messages" ? " cpane" : "") + '" data-pane="' + id + '" role="tabpanel" hidden>' + PANES[id]() + "</div>";

  // ---------- layouts: separate builds from the same sections. Sections are filled by update().
  function sec(name, cls, extra) { return '<div data-sec="' + name + '" class="' + (cls || "") + '"' + (extra || "") + "></div>"; }
  const viewSegments = () => {
    try { if (window.viewport && window.viewport.segments) return window.viewport.segments.length; } catch (_) {}
    try { if (matchMedia("(horizontal-viewport-segments: 2)").matches || matchMedia("(vertical-viewport-segments: 2)").matches) return 2; } catch (_) {}
    return 1;
  };
  // By width; a device with a hinge (two segments) never gets the desktop layout, so nothing sits on the fold.
  function layoutNow() {
    // Demo only (localhost): ?layout=tablet shows the iPad landscape layout in a desktop browser.
    if (demo) { const m = /[?&]layout=(phone|tablet|desktop)/.exec(location.search); if (m) return m[1]; }
    let touch = false; try { touch = matchMedia("(pointer: coarse)").matches; } catch (_) {}
    const w = R.layoutFor(window.innerWidth, touch), l = w === "desktop" && viewSegments() === 2 ? "tablet" : w;
    return isMod() && l !== "phone" ? "desktop" : l; }
  function bodyMode(l) { document.body.classList.toggle("con-phone", l === "phone"); document.body.classList.toggle("con-tablet", l === "tablet"); document.body.classList.toggle("con-desk", l === "desktop"); document.body.classList.toggle("con-mod", !!l && isMod()); }
  const scrollKey = (e) => e.dataset.pane || e.dataset.scroll || "list";
  function buildLayout(force) {
    const want = layoutNow();
    if (!force && want === layout && builtRole === myRole()) return;
    // What a fold or a turn must not lose: the note being typed, the add-question draft, where each list was scrolled, the focused field.
    const nb = $("noteBox"), carry = { focus: document.activeElement && document.activeElement.id, scroll: {} };
    if (nb) noteDraft = nb.value;
    const skey = (e) => e.classList.contains("qlist") || e.classList.contains("dqlist") ? "qlist" : e.classList.contains("tleft") || e.classList.contains("dkc") ? "live" : e.classList.contains("dkl") ? "left" : e.classList.contains("thread") ? "t:" + e.dataset.sec : e.dataset.pane;
    const SC = ".pane, .qlist, .tleft, .dqlist, .dkc, .dkl, .thread";
    [$("phone"), $("tablet"), $("desk")].forEach((r) => r.querySelectorAll(SC).forEach((e) => { if (e.scrollTop) carry.scroll[skey(e)] = e.scrollTop; }));
    layout = want; builtRole = myRole(); bodyMode(want);
    $("desk").hidden = want !== "desktop"; $("tablet").hidden = want !== "tablet"; $("phone").hidden = want !== "phone";
    $("desk").innerHTML = ""; $("phone").innerHTML = ""; $("tablet").innerHTML = "";
    const ids = tabIds(), tabs = '<nav class="tsegs" role="tablist" aria-label="Sections">' + ids.map(tabBtn).join("") + '</nav><div class="tpanes">' + ids.map(paneEl).join("") + "</div>";
    if (want === "desktop" && isMod()) {
      // A moderator: Questions are the page; Notes, Messages and Crew sit in the right panel under a small picture. No stage controls, not even faded ones.
      $("desk").innerHTML = '<section class="dkc dkqm" aria-label="Questions"><div class="qhero"><h2 class="eyebrow">Questions</h2>' + sec("dqtop", "dqtop") + sec("dqlist", "dqlist") + QADD + '</div></section><aside class="dkr" aria-label="Notes, messages and crew">' + tabs + "</aside>";
    } else if (want === "desktop") {
      $("desk").innerHTML = '<aside class="dkl" aria-label="People and sources"><h2 class="eyebrow">People and sources</h2>' + sec("pres2", "psec") + sec("hosts", "psec") + sec("camsC", "psec") + sec("sndC", "psec") + "</aside>" +
        '<section class="dkc" aria-label="Stage"><div class="askw" data-sec="askb"></div><div class="knockw" data-sec="knockB"></div><div class="stagecol"><h2 class="eyebrow">Stage</h2>' + PREVIEWM + sec("lrow", "rowsec") + sec("srow", "rowsec") + sec("tiles", "tilesec") + "</div></section>" +
        '<aside class="dkr" aria-label="Questions, notes and messages">' + tabs + "</aside>";
    } else if (want === "phone") {
      $("phone").innerHTML = '<header class="strip" data-sec="strip"></header>' + (isMod() ? "" : '<div class="askw" data-sec="askb"></div>') + '<div class="pbody">' + ids.map(paneEl).join("") + "</div>" +
        '<nav class="tabbar" role="tablist" aria-label="Sections">' + ids.map(tabBtn).join("") + "</nav>";
    } else {
      $("tablet").innerHTML = '<div class="askw" data-sec="askb"></div><div class="tleft" data-scroll="live">' + PANES.live() + sec("pres2", "psec") + sec("hosts", "psec") + '</div><aside class="tright" aria-label="Questions, notes, messages and people">' + tabs + "</aside>";
    }
    showTab(tab);
    const qb = $("qAddBox"); if (qb) qb.value = qAddDraft;
    const nb2 = $("noteBox"); if (nb2) { nb2.value = noteDraft; grow(nb2); }
    if (previewN) loadPreview(true);
    stickNext = true; update(true);
    const back = () => {
      [$("phone"), $("tablet"), $("desk")].forEach((r) => r.querySelectorAll(SC).forEach((e) => { const k = skey(e); if (carry.scroll[k]) e.scrollTop = carry.scroll[k]; }));
      if (carry.focus && /^(noteBox|qAddBox|dmBox)$/.test(carry.focus)) { const f = $(carry.focus); if (f && !f.closest("[hidden]") && !f.disabled) f.focus({ preventScroll: true }); }
    };
    back(); requestAnimationFrame(back);
    if (apOpen) apStatus();
  }
  function showTab(t) {
    const root = layout === "tablet" ? $("tablet") : layout === "desktop" ? $("desk") : $("phone"), ids = tabIds();
    if (ids.indexOf(t) < 0) t = ids[0];
    tab = t;
    root.querySelectorAll("[data-pane]").forEach((p) => { p.hidden = p.dataset.pane !== t; });
    root.querySelectorAll('[data-local="tab"]').forEach((b) => { const on = b.dataset.val === t; b.setAttribute("aria-selected", String(on)); });
    if (t === "messages") { dmMarkRead(); dmSync(); }
    root.querySelectorAll(".pane:not([hidden]) .thread").forEach((e) => { e.scrollTop = e.scrollHeight; });
  }
  // Opens one private thread (from the crew list, or the Messages tab's own list).
  function openDm(peer) {
    dmPeer = peer; stickNext = true; showTab("messages"); update(true);
    const b = $("dmBox"); if (b && !b.disabled) b.focus({ preventScroll: true });
  }
  // The composer under a thread: shown only with one open; faded with the reason when the person has left; the draft follows the person.
  function dmSync() {
    const comp = $("dmComp"); if (!comp) return;
    const p = dmPeer ? peers().find((x) => x.id === dmPeer) : null;
    comp.hidden = !p; if (!p) { comp._peer = null; return; }
    const cfg = R.dmComposer(p), box = $("dmBox"), btn = $("dmSendBtn"), why = $("dmWhy");
    if (comp._peer !== dmPeer) { comp._peer = dmPeer; box.value = dmDrafts[dmPeer] || ""; grow(box); }
    box.disabled = !cfg.enabled; box.placeholder = cfg.enabled ? "Message " + p.name : "";
    btn.disabled = !cfg.enabled; btn.title = cfg.reason; why.textContent = cfg.reason; why.hidden = !cfg.reason;
  }
  function submitNote() {
    const b = $("noteBox"), t = ((b && b.value) || "").trim();
    if (!t) return;
    if (!R.noteOk(t)) return toast("Keep it under " + R.NOTE_MAX + " characters.", true);
    noteDraft = ""; b.value = ""; grow(b); stickNext = true;
    queueOut("note", { text: t });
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
    if (!R.noteOk(t)) return toast(t ? "Keep it under " + R.NOTE_MAX + " characters." : "A note needs some words. Delete it instead.", true);
    nEdit = null; nEditDraft = ""; update(true);
    if (t !== String(n.text || "").trim()) queueOut("noteEdit", { noteId: id, text: t });
  }

  // Each section is replaced only when its html changed, and never while something inside it has focus (an open mic picker).
  function update(all) {
    if (!state || !layout) return;
    claimSlides(); hcLive();
    dmMarkRead();
    const hu = $("hdrUp"), uh = layout !== "phone" && !isMod() ? SEC.upchip() : "";
    if (hu._h !== uh) { hu._h = uh; hu.innerHTML = uh; } hu.hidden = !uh;
    const hr = $("hdrRec"), hh = layout !== "phone" ? SEC.recpill(state) : "";
    if (hr._h !== hh) { hr._h = hh; hr.innerHTML = hh; } hr.hidden = layout === "phone";
    const hp = $("hdrPres"), ps = R.presenterShort(state), hw = layout === "desktop" && !isMod() ? '<i class="pd ' + ps.state + '" aria-hidden="true"></i><span>' + esc(R.presenterWords(state)) + "</span>" : "";
    if (hp._h !== hw) { hp._h = hw; hp.innerHTML = hw; } hp.hidden = layout !== "desktop" || isMod();
    renderWho();
    { const mb = $("macBanner"), up = macUp(); if (mb) { if (mb.hidden !== up) mb.hidden = up; if (!up && mb.textContent !== R.MAC_OFFLINE) mb.textContent = R.MAC_OFFLINE; document.documentElement.style.setProperty("--mb", up ? "0px" : mb.offsetHeight + "px"); }
      const sn = $("sentNote"); if (sn) sn.hidden = ![...pending.values()].some((p) => p.ack && R.ackQuiet(p.ack)); }
    const root = layout === "desktop" ? $("desk") : layout === "tablet" ? $("tablet") : $("phone");
    root.querySelectorAll("[data-sec]").forEach((el) => {
      const fn = SEC[el.dataset.sec]; if (!fn) return;
      const html = fn(state, { compact: layout !== "desktop" });
      if (el._h === html) return;
      if (!all && el.contains(document.activeElement) && /^(SELECT|INPUT|TEXTAREA)$/.test(document.activeElement.tagName)) return;
      const keep = [...el.querySelectorAll(".hrow")].map((r) => r.scrollLeft);
      const first = el._h == null;
      // A thread stays at its end when it was at its end (or we just wrote); a reader scrolled up is left where they are.
      const stuck = el.dataset.stick && (first || stickNext || el.scrollHeight - el.scrollTop - el.clientHeight < 80);
      el._h = html; el.innerHTML = html;
      if (stuck) el.scrollTop = el.scrollHeight;
      el.querySelectorAll(".hrow").forEach((r, i) => { r.scrollLeft = keep[i] || 0; if (first) centreOn(r); });
      if (!first && el.dataset.sec === "lrow") { const sel = el.querySelector('.chip[aria-pressed="true"]'), id = sel && sel.dataset.args; if (id !== tileSeen.lrow) { tileSeen.lrow = id; const r = el.querySelector(".hrow"); if (r) centreOn(r); } }
    });
    {
      const nq = (state.questions || []).filter((q) => q.status === "new").length, c = R.controls(state, macUp());
      root.querySelectorAll('[data-n="questions"]').forEach((n) => { n.textContent = nq > 99 ? "99+" : nq; n.hidden = !nq; });
      root.querySelectorAll('[data-n="people"]').forEach((n) => { n.textContent = "1"; n.hidden = !c.knock || isMod(); });
      const un = R.dmUnreadTotal(dm);
      root.querySelectorAll('[data-n="messages"]').forEach((n) => { n.textContent = un > 99 ? "99+" : un; n.hidden = !un; });
      const rw = R.recordWords(state), b = $("progBadge");
      if (b) { const t = rw.on ? rw.text : "Live"; b.className = "pbadge" + (rw.on ? " rec" : ""); if (b._t !== t) { b._t = t; b.innerHTML = "<i></i>" + esc(t) + (rw.on ? ' <span data-clock>' + R.formatClock(R.recordMs(state, offset, Date.now())) + "</span>" : ""); } }
    }
    if (pendingScroll) { const e = root.querySelector('[data-sid="' + pendingScroll + '"]'); if (e) { const row = e.closest(".hrow"); if (row) row.scrollLeft = Math.max(0, e.offsetLeft - 12); pendingScroll = null; } }
    if (sheet) renderSheet(false);
    if (apOpen) apStatus();
    applyLevels(); dmSync(); stickNext = false;
  }
  // The people avatars and "You \u00B7 Operator" in the top bar.
  function renderWho() {
    const w = $("who"); if (!state || !layout || layout === "phone") { w.hidden = true; return; }
    const av = (name, role, me) => '<span class="av sm' + (role === "host" ? " host" : "") + '" title="' + esc(name + " \u00B7 " + R.roleLabel(role) + (me ? " (you)" : "")) + '" role="img" aria-label="' + esc(name + ", " + R.roleLabel(role) + (me ? ", you" : "")) + '">' + esc(initial(name)) + "</span>";
    const html = '<span class="you">' + esc(R.youText(myRole())) + '</span><span class="avs" role="group" aria-label="The crew">' + av(state.hostName || "Host", "host", false) + cohosts.map((c) => av(c.label || c.name || "Crew", R.roleOf(c.role), c.id === myId)).join("") + "</span>";
    if (w._h !== html) { w._h = html; w.innerHTML = html; } w.hidden = false;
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
      const clock = rw.on ? '<p class="recbig' + (rw.paused ? " paused" : "") + '"><i></i><span data-clock>' + R.formatClock(R.recordMs(state, offset, Date.now())) + "</span>" + (rw.paused ? "<small>Paused</small>" : "") + "</p>" : "";
      let h = clock;
      if (c.mode === "idle") h += B("Start recording", { act: "record", cls: "pri big wide recbtn", disabled: !c.recordEnabled }) + (c.recordHelp ? '<p class="small">' + esc(c.recordHelp) + "</p>" : "");
      else if (c.mode === "recording") h += B(c.pauseLabel, { act: "togglePause", cls: "big wide", disabled: !c.pauseEnabled }) + H("Stop recording\u2026", "stop", { disabled: !c.stopEnabled }) + '<p class="small">You will be asked to hold a button for one second.</p>';
      else h += '<p class="small">' + (c.mode === "counting" ? "Starting\u2026" : "Saving\u2026") + "</p>";
      return { title: "Recording", html: h };
    }
    if (sheet.kind === "clip") {
      const c = R.clipState(state);
      if (!c.available) return { title: "Clip", html: '<p class="small">' + esc(c.reason) + "</p>" };
      return { title: "Clip", html: '<p class="small">Saves the last few minutes. It never changes the room.</p>' + R.clipButtons().map((b) => B(b.label, { act: "clip", args: { minutes: b.minutes }, cls: "wide big" + (b.minutes === 2 ? " pri" : "") })).join("") };
    }
    if (sheet.kind === "qmenu") {
      return { title: "Questions", html: Sw("Everyone sees all questions", !!state.everyoneSees, "setEveryoneSees", { on: !state.everyoneSees }) + '<p class="small">Off: only you see them, newest first.</p>' +
        (state.questionsLink ? B("Copy link", { local: "copy", val: state.questionsLink, cls: "wide big" }) : "") + (R.can(myRole(), "startFresh") ? H("Start fresh\u2026", "startFresh") : "") };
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
    const items = inOpen ? r.buttons.filter((b) => b.kind === "reply").map((b) => B(b.title, { local: "replyOpen", val: r.id, cls: "wide big" })).concat(r.menu.map((b) => B(b.title, { act: "question", args: { action: b.action, questionId: r.id }, cls: "wide big" + (b.action === "remove" ? " dangerlink" : "") })))
      : r.menu.filter((b) => b.kind !== "edit" && b.action !== "show").map((b) => B(b.title, { act: "question", args: { action: b.action, questionId: r.id }, cls: "wide big" + (b.action === "remove" ? " dangerlink" : "") }));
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
    document.querySelectorAll("[data-meter]").forEach((m) => { const v = live ? levels[m.dataset.meter] || 0 : 0; m.firstElementChild.style.width = Math.round(Math.max(0, Math.min(1, v)) * 100) + "%"; });
  }

  // ---------- the program still
  function loadPreview() {
    if (isMod()) return;
    if (previewBusy) { previewAgain = true; return; }
    const img = $("progImg"); if (!img) return;
    if (demo) { img.src = demo.program(state); img.hidden = false; const nn = $("progNone"); if (nn) nn.hidden = true; previewAt = Date.now(); return; }
    previewBusy = true; previewAgain = false;
    const n = previewN, probe = new Image();
    probe.onload = () => { previewBusy = false; const i = $("progImg"); if (i) { i.src = probe.src; i.hidden = false; $("progNone").hidden = true; } previewAt = Date.now(); if (previewAgain || n !== previewN) loadPreview(); };
    probe.onerror = () => { previewBusy = false; };
    probe.src = BASE + "/" + code + "/preview?t=" + enc(token) + "&n=" + n;
  }

  // ---------- timers: the clock, the ask countdown, "updated Ns ago", meter decay (no re-render)
  setInterval(() => {
    if (!state) return;
    const ms = R.recordMs(state, offset, Date.now());
    document.querySelectorAll("[data-clock]").forEach((e) => { e.textContent = R.formatClock(ms); });
    if (state.endAsk) { const l = R.askLeft(state.endAsk, offset, Date.now()); document.querySelectorAll("[data-askleft]").forEach((e) => { e.textContent = l + "s"; }); }
    const a = $("progAgo"); if (a) a.textContent = R.agoText(previewAt, Date.now());
    for (const [id, p] of pending) {
      if (!p.ack) continue;
      const n = R.ackTick(p.ack, Date.now(), macUp()); if (n === p.ack) continue;
      p.ack = n;
      if (n.phase === "lost") fail(id, R.LOST_TEXT); else if (n.phase === "timeout") fail(id, "The Mac did not answer. Is Greenroom still open on it?");
    }
    if (armed && armed.until <= Date.now()) { armed = null; update(); }
    if (qUndo && qUndo.until <= Date.now()) { qUndo = null; update(true); }
    if (nUndo && nUndo.until <= Date.now()) { nUndo = null; update(true); }
    if (levelsAt && Date.now() - levelsAt > 1500) applyLevels();
  }, 250);

  // ---------- events
  document.addEventListener("click", (ev) => {
    if (qMenu && !ev.target.closest(".qmenu")) { qMenu = false; update(true); }
    if (kbOpen && !ev.target.closest(".kbwrap")) { kbOpen = false; update(true); }
    { const row = ev.target.closest && ev.target.closest(".dq[data-qid]"); if (row && layout === "desktop" && qSel !== row.dataset.qid) { qSel = row.dataset.qid; document.querySelectorAll(".dq.sel").forEach((e) => { e.classList.remove("sel"); e.setAttribute("aria-selected", "false"); }); row.classList.add("sel"); row.setAttribute("aria-selected", "true"); } }
    const el = ev.target.closest("[data-act],[data-local]"); if (!el || el.disabled) return;
    if (el.dataset.local) {
      const v = el.dataset.val;
      if (el.dataset.local === "tab") return showTab(v);
      if (el.dataset.local === "addPresenter") return openAP();
      if (el.dataset.local === "confirm") return openConfirm(v);
      if (el.dataset.local === "holdclose") return closeConfirm();
      if (el.dataset.local === "recsheet") return openSheet({ kind: "rec" });
      if (el.dataset.local === "noteSheet") { showTab("notes"); const b = $("noteBox"); if (b) b.focus(); return; }
      if (el.dataset.local === "noteSend") return submitNote();
      if (el.dataset.local === "noteEdit") return openNoteEdit(v);
      if (el.dataset.local === "noteDelete") { nUndo = { id: v, until: Date.now() + R.UNDO_MS }; return queueOut("noteDelete", { noteId: v }); }
      if (el.dataset.local === "noteRestore") { nUndo = null; return queueOut("noteRestore", { noteId: v }); }
      if (el.dataset.local === "outRetry") return outRetry(v);
      if (el.dataset.local === "outDiscard") return outDiscard(v);
      if (el.dataset.local === "noteEditSave") return saveNoteEdit();
      if (el.dataset.local === "noteEditCancel") { nEdit = null; nEditDraft = ""; return update(true); }
      if (el.dataset.local === "dmopen") return openDm(v);
      if (el.dataset.local === "dmback") { dmPeer = null; return update(true); }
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
      if (el.dataset.local === "kbhelp") { kbOpen = !kbOpen; return update(true); }
      if (el.dataset.local === "edit") return openEdit(v);
      if (el.dataset.local === "editSave") return saveEdit(false);
      if (el.dataset.local === "editSaveShow") return saveEdit(true);
      if (el.dataset.local === "editCancel") return cancelEdit();
      if (el.dataset.local === "qaddSend") return submitAdd();
      if (el.dataset.local === "qmode") { qMode = v; return update(true); }
      if (el.dataset.local === "qpile") { qPile = v; return update(true); }
      if (el.dataset.local === "qadd") { qAdd = !qAdd; update(true); if (qAdd) focusBox("qAddBox"); return; }
      if (el.dataset.local === "qmenu") { qMenu = !qMenu; return update(true); }
      if (el.dataset.local === "expand") { if (qOpen.has(v)) qOpen.delete(v); else qOpen.add(v); return update(true); }
      if (el.dataset.local === "reply") {
        const q = ((state && state.questions) || []).find((x) => x.id === v); if (!q) return;
        if (qReply === v) { qReply = null; return update(true); }
        qReply = v; qDraft = q.reply || ""; update(true); focusBox("qReplyBox"); return;
      }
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
    // Delete has no "are you sure": the row goes and Undo shows for about 5 seconds (Q1.2).
    if (act === "question" && args.action === "remove") { qUndo = { id: args.questionId, until: Date.now() + R.UNDO_MS }; }
    else if (act === "question" && args.action === "restore") qUndo = null;
    if (act === "question" && qReply === args.questionId) qReply = null;
    qMenu = false;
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
    if (layout === "desktop") { qEdit = id; qSel = id; update(true); focusBox("qEditBox"); return; }
    openSheet({ kind: "edit", id, orig: q.text || "" });
    const t = $("qEditBox"); if (t) { t.focus(); t.setSelectionRange(t.value.length, t.value.length); }
  }
  function cancelEdit() { qEdit = null; qEditDraft = ""; if (sheet && sheet.kind === "edit") closeSheet(); else update(true); }
  async function saveEdit(show) {
    const id = qEdit || (sheet && sheet.kind === "edit" && sheet.id); if (!id) return;
    const t = R.editedText(qEditDraft);
    if (!t) return toast(R.cleanQuestion(qEditDraft) ? "Keep it under " + R.QUESTION_MAX + " characters." : "A question needs some words.", true);
    const q = ((state && state.questions) || []).find((x) => x.id === id);
    qEdit = null; qEditDraft = ""; if (sheet && sheet.kind === "edit") closeSheet();
    if (!q || t !== R.cleanQuestion(q.text)) { const ok = await send("editQuestion", { questionId: id, text: t }); if (!ok) return; }
    if (show) send("question", { action: "show", questionId: id });
  }
  // ---------- the shared hold-to-confirm dialog (Rules.hold*): Stop recording, Remove presenter, Start fresh, a new Layout, a new Screen.
  // A tap only asks; the change happens after a hold (or press, then press again for screen readers and switches).
  let hc = null, hcTimer = 0, hcPtr = 0;
  const thumbFor = (c, screen) => screen && c.isPresenter ? presImg(state, c) : '<img class="thumbimg" alt="" src="' + thumbUrl(c.thumb, c.thumbRev) + '">';
  function confirmCfg(key) {
    const i = key.indexOf(":"), kind = i < 0 ? key : key.slice(0, i), id = i < 0 ? "" : key.slice(i + 1);
    const msg = (t) => '<p class="holdmsg">' + esc(t) + "</p>";
    if (kind === "stop") return { title: "Stop recording?", body: msg("The recording stops and is saved."), verb: "stop", done: "Stopped", ms: R.HOLD_MS.danger, tone: "danger", run: () => send("stopRecording", {}) };
    if (kind === "removePresenter") return { title: "Remove the presenter?", body: msg("They leave the room screen and have to join again."), verb: "remove", done: "Removed", ms: R.HOLD_MS.danger, tone: "danger", run: () => send("removePresenter", {}) };
    if (kind === "startFresh") return { title: "Start fresh?", body: msg("This clears every question for everyone."), verb: "clear", done: "Cleared", ms: R.HOLD_MS.danger, tone: "danger", run: () => send("startFresh", {}) };
    if ((kind === "layout" || kind === "screen") && state) {
      const scr = kind === "screen", cards = (scr ? state.slideCards : state.layoutCards) || [];
      const to0 = cards.find((c) => c.id === id), cur0 = cards.find((c) => (scr ? c.onAir : c.selected));
      if (!to0 || to0 === cur0) return null;
      // Built from the newest state each time, so the presenter's preview can be redrawn while the dialog is open.
      const build = () => {
        const cs = (scr ? state.slideCards : state.layoutCards) || [], to = cs.find((c) => c.id === id) || to0, cur = cs.find((c) => (scr ? c.onAir : c.selected));
        const live = scr && to.isPresenter && R.presenterThumb(state, to).has ? '<span class="livetag"><i></i>Live</span>' : "";
        return '<p class="hlab">Room screen will show</p><div class="hbig tb">' + thumbFor(to, scr) + live + '</div><p class="hname">' + esc(to.title) + "</p>" +
          (cur ? '<div class="hnow"><span class="hsmall tb">' + thumbFor(cur, scr) + "</span><span>Now: " + esc(cur.title) + "</span></div>" : "");
      };
      const sig = () => { const cs = state.slideCards || [], pc = cs.find((c) => c.isPresenter), on = cs.find((c) => c.onAir); return { pt: pc ? R.presenterThumbSig(R.presenterThumb(state, pc)) : "", has: !!(pc && pc.thumb), on: on ? on.id : "" }; };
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
    send("replyQuestion", { questionId: qReply, text: t });
  }
  function submitAdd() {
    const i = $("qAddBox"), t = ((i && i.value) || "").trim();
    if (!t) return;
    if (!R.questionOk(t)) return toast("Keep it under " + R.QUESTION_MAX + " characters.", true);
    send("addQuestion", { text: t });   // the box stays open for the next one
  }
  document.addEventListener("keydown", (ev) => {
    if (ev.key === "Escape" && recv && !recv.hidden && !hc) { ev.preventDefault(); return recv.phase === "review" ? recvCancel() : recvHide(); }
    if (ev.key === "Tab" && recv && !recv.hidden && !hc) return trapTab(ev, $("recvPanel"));
    if (ev.key === "Escape" && hc) { ev.preventDefault(); return closeConfirm(); }
    if (ev.key === "Tab" && hc) return trapTab(ev, $("holdPanel"));
    if (ev.key === "Escape" && (apOpen || sheet)) { if (apOpen) closeAP(); else closeSheet(); return; }
    if (ev.key === "Tab" && (apOpen || sheet)) return trapTab(ev, apOpen ? $("apModal") : $("sheetPanel"));
    if (layout === "desktop" && state && (tab === "questions" || isMod()) && !apOpen && !sheet && !hc && !(recv && !recv.hidden)) {
      const tag = ev.target && ev.target.tagName, typing = /^(INPUT|TEXTAREA|SELECT)$/.test(tag || "") || (ev.target && ev.target.isContentEditable);
      const onBtn = (ev.key === "Enter" || ev.key === " ") && /^(BUTTON|A|SUMMARY)$/.test(tag || "");
      if (!typing && !onBtn) { const a = R.keyAction(ev.key, { meta: ev.metaKey, ctrl: ev.ctrlKey, alt: ev.altKey }); if (a && (a !== "cancel" || qEdit || qReply || kbOpen || qSel)) { ev.preventDefault(); return keyDo(a); } }
    }
    const id = ev.target && ev.target.id;
    if (id === "noteBox" || id === "dmBox" || id === "nEditBox") {
      if (id === "nEditBox" && ev.key === "Escape") { ev.preventDefault(); nEdit = null; nEditDraft = ""; return update(true); }
      // On a phone's keyboard Return is a new line and the Send button sends; with a real keyboard Enter sends and Shift+Enter breaks the line.
      if (R.enterSends(ev.key, ev.shiftKey, ev.isComposing) && (!coarsePointer() || ev.metaKey || ev.ctrlKey)) { ev.preventDefault(); return id === "noteBox" ? submitNote() : id === "dmBox" ? submitDm() : saveNoteEdit(); }
      return;
    }
    if (id === "qEditBox") {
      if (ev.key === "Escape") { ev.preventDefault(); return cancelEdit(); }
      if (ev.key === "Enter" && (ev.target.tagName === "INPUT" || ev.metaKey || ev.ctrlKey)) { ev.preventDefault(); return saveEdit(false); }
      return;
    }
    if (id !== "qAddBox" && id !== "qReplyBox") return;
    if (ev.key === "Escape") { ev.preventDefault(); if (id === "qAddBox") { qAdd = false; qAddDraft = ""; } else { qReply = null; qDraft = ""; } return update(true); }
    if (ev.key !== "Enter") return;
    ev.preventDefault();
    if (id === "qReplyBox") return submitReply();
    submitAdd();
  });
  document.addEventListener("visibilitychange", () => { if (apOpen && !document.hidden) wake(); if (!document.hidden && shownConsole) update(); });
  // A phone's on-screen keyboard covers the bottom of the page: shrink the layout to what is visible so a composer stays above it.
  (() => {
    const vv = window.visualViewport; if (!vv) return;
    const set = () => { const kb = Math.max(0, window.innerHeight - vv.height - vv.offsetTop); document.documentElement.style.setProperty("--kb", kb > 80 ? Math.round(kb) + "px" : "0px"); if (kb > 80) window.scrollTo(0, 0); };
    vv.addEventListener("resize", set); vv.addEventListener("scroll", set);
  })();
  document.addEventListener("toggle", (ev) => { const d = ev.target; if (d && d.dataset && d.dataset.coll) { if (d.open) dOpen.add(d.dataset.coll); else dOpen.delete(d.dataset.coll); } }, true);
  document.addEventListener("error", (ev) => { const t = ev.target; if (t && t.classList && t.classList.contains("thumbimg")) t.style.visibility = "hidden"; }, true);
  // A fold, an unfold or a turn: rebuild the layout (carrying the tab, sheets and drafts), also when a hinge appears or goes.
  let rz = 0;
  const refit = () => { clearTimeout(rz); rz = setTimeout(() => { if (shownConsole) buildLayout(false); }, 120); };
  window.addEventListener("resize", refit); window.addEventListener("orientationchange", refit);
  ["(horizontal-viewport-segments: 2)", "(vertical-viewport-segments: 2)"].forEach((q) => { try { matchMedia(q).addEventListener("change", refit); } catch (_) {} });
  if (window.viewport && window.viewport.addEventListener) { try { window.viewport.addEventListener("segmentschange", refit); } catch (_) {} }
  $("joinForm").addEventListener("submit", join);
  $("knockCancel").addEventListener("click", () => { knockGen++; forget(); showJoin(); });
  $("endAgain").addEventListener("click", () => { dead = false; forget(); showJoin(); });

  boot();
  }
})();
