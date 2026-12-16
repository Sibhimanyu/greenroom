// Greenroom co-host page (docs/specs/stage-cohost.md). The page holds no truth of its own: the Mac publishes one complete snapshot
// (C7.5), every press is an action with an id the Mac acknowledges (C7.4), and the page shows pending -> done or the error.
// Two separate layouts are built from the same section functions: desktop (>= 900 px) and phone (tabs, pinned Record bar).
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
  let API = Api.PROD;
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
  let layout = null, tab = "live", qMode = "top", qPile = "open", qAdd = false, qMenu = false, qReply = null, qDraft = "", qAddDraft = "", qUndo = null, qOpen = new Set(), armed = null, upload = null, shownConsole = false;
  const pending = new Map();                // action id -> {key, type, timer}
  let toastTimer = 0;

  // ---------- screens
  function screen(name) {
    for (const id of ["joinScreen", "knockScreen", "endScreen", "connectScreen", "console"]) $(id).hidden = id !== name;
    $("chip").hidden = name !== "console" && name !== "connectScreen";
    const h = { joinScreen: "joinTitle", knockScreen: "knockHead", endScreen: "endHead" }[name];
    if (h) { const e = $(h); if (e) e.focus({ preventScroll: true }); }
  }
  function setConn(s, text) {
    $("chip").dataset.state = s;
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

  // ---------- joining: the session code and a name, then the host allows (no private link, no #fragment)
  function saved() { try { return JSON.parse(store.get(SAVED) || "null"); } catch (_) { return null; } }
  function persist() { store.set(SAVED, JSON.stringify({ code, token, id: myId })); }
  function forget() { code = token = myId = null; store.del(SAVED); }

  function boot() {
    const kind = R.deviceKind(navigator.userAgent, window.innerWidth, navigator.maxTouchPoints);
    $("deviceWord").textContent = kind === "phone" ? "phone" : "computer";
    const s = saved();
    try { $("cname").value = localStorage.getItem("gr.cohost.name") || ""; } catch (_) {}
    const cc = $("ccode");
    { const fromLink = (location.hash || "").replace(/^#/, ""); if (R.isCode(fromLink)) cc.value = R.groupCode(fromLink); }   // /cohost/#CODE: from the home page or the team QR
    cc.addEventListener("input", () => { const g = R.groupCode(cc.value); if (cc.value !== g) cc.value = g; });
    if (s && s.token && R.isCode(s.code)) { code = s.code; token = s.token; myId = s.id; screen("connectScreen"); Api.originFor(s.code).then((o) => { useOrigin(o); watchKnock(true); }); }
    else { forget(); if (R.isCode(R.cleanCode(cc.value)) && R.isCode(fromHash())) checkLink(R.cleanCode(cc.value)); else showJoin(); }
  }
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
    $("joinTitle").textContent = accepted ? "What is your name?" : "Co-host this session";
    $("joinLede").firstChild.textContent = accepted ? "Code " + R.groupCode($("ccode").value) + " is accepted. Your name tells the host who is asking. The host lets you in, then you can run the recording from this " : "Enter the session code and your name. The host lets you in, then you can run the recording from this ";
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
    code = r.body.code; token = r.body.cohostToken; myId = r.body.id; persist();
    $("knockName").textContent = name; screen("knockScreen");
    if (r.body.knockId) watchKnock(false); else enter();
  }

  async function watchKnock(resume) {
    const gen = ++knockGen;
    for (;;) {
      const r = await call("GET", "/" + code + "/knock");
      if (gen !== knockGen) return;
      if (r.status === 404) return endScreen("The session ended", "The host closed this session, or the code no longer works.", false);
      if (r.status === 403) { forget(); return resume ? showJoin() : endScreen("You are no longer on the list", "Ask the host for the code.", false); }
      const st = r.ok && r.body && r.body.state;
      if (st === "allowed") {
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
  function enter() { dead = false; shownConsole = false; state = null; rev = 0; lastAck = 0; attempt = 0; screen("connectScreen"); setConn("connecting", "Connecting…"); openStream(); }
  function stopAll() { streamGen++; knockGen++; closeStream(); clearInterval(pollTimer); pollTimer = 0; clearTimeout(reopenTimer); for (const p of pending.values()) clearTimeout(p.timer); pending.clear(); }
  function closeStream() { if (es) { es.onopen = es.onerror = null; es.close(); es = null; } esOpen = false; }

  function openStream() {
    closeStream(); clearTimeout(reopenTimer);
    const gen = ++streamGen;
    if (typeof EventSource !== "undefined") {
      es = new EventSource(BASE + "/" + code + "/stream?t=" + enc(token) + "&after=" + lastAck);
      es.onopen = () => { if (gen !== streamGen) return; esOpen = true; attempt = 0; setConn("live"); };
      es.onerror = () => {
        if (gen !== streamGen) return;
        esOpen = false; closeStream(); setConn("connecting");
        reopenTimer = setTimeout(() => { if (gen === streamGen && !dead) openStream(); }, R.backoff(attempt++, Math.random()));
      };
      const on = (name, fn) => es.addEventListener(name, (ev) => { if (gen !== streamGen) return; let m; try { m = JSON.parse(ev.data); } catch (_) { return; } fn(m); });
      on("state", (m) => onState(m.rev, m.state)); on("preview", (m) => onPreview(m.n)); on("cohosts", (m) => onCohosts(m.cohosts));
      on("levels", (m) => onLevels(m.levels)); on("ack", onAck); on("bye", (m) => { const b = R.byeMessage(m && m.reason); endScreen(b.title, b.text, false); });
    }
    clearInterval(pollTimer);
    pollTimer = setInterval(() => { if (gen === streamGen && !esOpen) poll(gen); }, 1000);
    if (typeof EventSource === "undefined") poll(gen);
  }
  async function poll(gen) {
    const r = await call("GET", "/" + code + "/poll?rev=" + rev + "&ack=" + lastAck);
    if (gen !== streamGen || dead) return;
    const k = r.status === 0 ? "retry" : R.failKind(r.status);
    if (k === "ended") return endScreen("The session ended", "The host closed this session.", false);
    if (k === "gone") { forget(); return endScreen("You are no longer a co-host", "The host removed you or made a new code. Ask them for the code.", false); }
    if (!r.ok || !r.body) { if (r.status !== 429) setConn("problem"); return; }
    setConn("live", "Connected (slow link)");
    const j = r.body;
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
  function onCohosts(list) { cohosts = list || []; const w = $("who"); const t = cohosts.map((c) => (c.id === myId ? "You" : c.label || c.name)).join(" · "); w.textContent = t; w.hidden = !t; }
  function onLevels(l) { if (!l) return; levels = { microphone: +l.microphone || 0, macSound: +l.macSound || 0, phoneMic: +l.phoneMic || 0 }; levelsAt = Date.now(); applyLevels(); }
  function onPreview(n) { if (n === previewN || !Number.isInteger(n)) return; previewN = n; loadPreview(); }
  function onAck(a) {
    if (!a) return;
    if (Number.isInteger(a.seq) && a.seq > lastAck) lastAck = a.seq;
    const p = pending.get(a.id); if (!p) return;
    clearTimeout(p.timer); pending.delete(a.id);
    if (p.type === "addSlide") upload = null;
    if (!a.ok) toast(a.error || "The Mac could not do that.", true);
    else if (p.type === "note") { const n = $("noteBox"); if (n) n.value = ""; toast("Note saved"); noteStat(); }
    else if (p.type === "addSlide") toast("Slide added");
    else if (p.type === "addQuestion") { qAddDraft = ""; const b = $("qAddBox"); if (b) b.value = ""; }
    else if (p.type === "replyQuestion") { qReply = null; qDraft = ""; }
    update();
  }

  // ---------- sending actions: every press has an id; pending until the Mac's ack
  let idN = 0;
  const uid = () => "c" + Date.now().toString(36) + (++idN).toString(36) + Math.random().toString(36).slice(2, 6);
  function pendingKeys() { const s = new Set(); for (const p of pending.values()) s.add(p.key); return s; }
  function fail(id, text) { const p = pending.get(id); if (p) { clearTimeout(p.timer); pending.delete(id); } toast(text, true); update(); }
  async function send(type, args) {
    const key = R.actionKey(type, args);
    if (pendingKeys().has(key)) return false;
    const id = uid(), body = R.makeAction(type, args, rev, id);
    pending.set(id, { key, type, timer: 0 }); update();
    let r = null;
    for (let i = 0; i < 3; i++) {
      r = await call("POST", "/" + code + "/action", body);
      if (r.status !== 0) break;
      await sleep(700);                    // same id again: the server queues it once
    }
    if (!pending.has(id)) return true;
    if (!r.ok) { if (r.status === 404) return endScreen("The session ended", "The host closed this session.", false); if (r.status === 403) { forget(); return endScreen("You are no longer a co-host", "Ask the host for the code.", false); } fail(id, R.failText(r.status, r.body && r.body.error)); return false; }
    const p = pending.get(id); if (p) p.timer = setTimeout(() => fail(id, "The Mac did not answer. Is Greenroom still open on it?"), R.ACK_TIMEOUT_MS);
    return true;
  }

  // ---------- uploads (C7.6): 256 KB chunks, one at a time
  async function startUpload(file) {
    if (upload) return toast("One file at a time. Wait for the first to finish.", true);
    const prob = R.uploadProblem(file); if (prob) return toast(prob, true);
    upload = { name: file.name, pct: 0, phase: "sending" }; update();
    const give = (t) => { upload = null; toast(t, true); update(); };
    const r = await call("POST", "/" + code + "/upload", { name: file.name, size: file.size, type: R.uploadMime(file.name, file.type) });
    if (!r.ok || !r.body) return give(R.failText(r.status, r.body && r.body.error));
    const id = r.body.uploadId;
    for (const c of R.chunkPlan(file.size, r.body.chunkBytes)) {
      let ok = false;
      for (let t = 0; t < 4 && !ok; t++) {
        const rr = await call("POST", "/" + code + "/upload/" + id + "/chunk?n=" + c.n, file.slice(c.start, c.end), { raw: true });
        if (rr.ok) ok = true; else if (rr.status && rr.status < 500 && rr.status !== 429) return give(R.failText(rr.status, rr.body && rr.body.error)); else await sleep(800 * (t + 1));
      }
      if (!ok) return give("The upload stopped. Check your connection and add the slide again.");
      upload.pct = R.uploadPercent(c.end, file.size); update();
    }
    const f = await call("POST", "/" + code + "/upload/" + id + "/finish", {});
    if (!f.ok || !f.body) return give(R.failText(f.status, f.body && f.body.error));
    upload.phase = "adding"; upload.pct = 100;
    const aid = f.body.actionId;
    pending.set(aid, { key: "upload", type: "addSlide", timer: setTimeout(() => { fail(aid, "The Mac did not take the slide. Is Greenroom still open on it?"); upload = null; update(); }, 90000) });
    update();
  }

  // ---------- html helpers
  const thumbUrl = (key, v) => BASE + "/" + code + "/thumb/" + enc(key) + "?t=" + enc(token) + "&v=" + (v || 0);
  // A button that sends an action. Pending (same control) shows busy and ignores presses.
  function B(label, o) {
    o = o || {};
    const key = o.act ? R.actionKey(o.act, o.args) : "";
    const isBusy = key && pendingKeys().has(key);
    const arm = o.two && armed && armed.key === key && armed.until > Date.now();
    const a = [];
    a.push('class="b ' + (o.cls || "") + '"');
    if (o.act) { a.push('data-act="' + o.act + '"'); if (o.args) a.push('data-args="' + esc(JSON.stringify(o.args)) + '"'); if (o.two) a.push('data-two="1"'); }
    if (o.local) a.push('data-local="' + o.local + '"' + (o.val != null ? ' data-val="' + esc(o.val) + '"' : ""));
    if (o.pressed != null) a.push('aria-pressed="' + !!o.pressed + '"');
    if (o.title) a.push('title="' + esc(o.title) + '"');
    if (isBusy) a.push('aria-busy="true"');
    if (o.disabled || isBusy) a.push("disabled");
    const text = esc(arm ? (o.sure || "Sure?") : label);
    // A confirm shows the countdown draining: the page's own Are you sure? (3 s) and the Mac's mirrored ask.
    const d = o.drain || (arm ? R.drain(armed.until, ARM_MS, Date.now()) : null);
    if (d) { a[0] = a[0].replace('class="b ', 'class="b drain '); return "<button " + a.join(" ") + '><i style="--from:' + d.from + "%;animation-duration:" + d.ms + 'ms"></i><span>' + text + "</span></button>"; }
    return "<button " + a.join(" ") + ">" + text + "</button>";
  }
  function Sw(label, on, act, args, o) {
    o = o || {};
    const key = R.actionKey(act, args), isBusy = pendingKeys().has(key);
    return '<div class="switch"><span class="grow ellip">' + esc(label) + '</span><button class="tg" role="switch" aria-checked="' + !!on + '" aria-label="' + esc(label) + '" data-act="' + act + '" data-args="' + esc(JSON.stringify(args)) + '"' +
      (isBusy ? ' aria-busy="true"' : "") + (o.disabled || isBusy ? " disabled" : "") + "></button></div>";
  }
  const card = (title, inner) => '<h2>' + esc(title) + "</h2>" + inner;

  // ---------- sections (shared by both layouts)
  const SEC = {
    presenter(st) {
      const p = st.presenter || {}, c = R.controls(st);
      let h = '<div class="line"><span class="dotl ' + (p.tone === "live" ? "live" : "") + '"></span><span class="grow"><b>' + esc(p.text || "No presenter") + "</b></span></div>";
      if (p.stats) h += '<p class="small">' + esc(p.stats) + "</p>";
      if (p.code) h += '<p class="small">Presenter code <span class="mono">' + esc(p.code) + "</span></p>";
      if (c.knock) h += '<div class="knockbox"><div class="ellip"><b>' + esc(c.knock.label) + '</b></div><p class="small">wants to present</p><div class="line" style="margin-top:8px">' +
        B("Allow", { cls: "pri", act: "allowKnock", args: { knockId: c.knock.id } }) + B("Decline", { act: "declineKnock", args: { knockId: c.knock.id } }) + "</div></div>";
      if (p.slide) h += '<div class="line">' + B("‹ Previous", { act: "goToSlide", args: { to: p.prevTarget }, disabled: !c.prevEnabled }) + '<span class="grow small" style="text-align:center;margin:0">' + esc(c.slideText) + "</span>" +
        B("Next ›", { act: "goToSlide", args: { to: p.nextTarget }, disabled: !c.nextEnabled }) + "</div>";
      if (c.usePresentationEnabled || p.inRecording) h += p.inRecording ? '<p class="small"><span class="badge">In the recording</span></p>' : B("Put slides in the recording", { act: "usePresentation", cls: "wide" });
      h += B("Stop presenting", { act: "stopPresenting", two: true, sure: "Sure? Stop", disabled: !c.stopPresentingEnabled, cls: "wide" });
      if (c.removePresenterEnabled) h += B("Remove presenter", { act: "removePresenter", two: true, sure: "Remove the presenter?", cls: "wide" });
      return card("Presenter", '<div class="stack">' + h + "</div>");
    },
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
      let h = '<label class="small" for="micSel" style="margin:0">Microphone</label><select id="micSel" class="sel" data-pick="pickMic">' + opts + "</select>";
      h += '<div class="meterlab"><span>Microphone level</span></div><div class="meter" data-meter="microphone"><i></i></div>';
      h += Sw("Mac sound", st.macSound, "setMacSound", { on: !st.macSound });
      if (st.recordsMacSound) h += '<p class="small">Recorded with the video.</p>';
      h += '<div class="meterlab"><span>Mac sound level</span></div><div class="meter" data-meter="macSound"><i></i></div>';
      if (st.phoneMic) { h += '<div class="meterlab"><span>' + esc(st.phoneMic) + ' level</span></div><div class="meter" data-meter="phoneMic"><i></i></div><p class="small">Recorded on its own track</p>'; }
      return card("Sound", '<div class="stack">' + h + "</div>");
    },
    screen(st) {
      const q = st.shownQuestion;
      let h = Sw("Show the join card", st.showJoinCard, "setJoinCard", { on: !st.showJoinCard });
      h += q ? '<div class="qrow shown"><div class="qtext">' + esc(q.text) + '</div><div class="qmeta">' + esc(q.name || "Anonymous") + "</div>" + B("Clear", { act: "clearQuestion" }) + "</div>" : '<p class="small">No question on the screen.</p>';
      return card("On the screen", '<div class="stack">' + h + "</div>");
    },
    layouts(st) {
      const lay = (st.layoutCards || []).map((c) => '<button class="lc" data-act="pickLayout" data-args="' + esc(JSON.stringify({ preset: c.id })) + '" aria-pressed="' + !!c.selected + '"' + (pendingKeys().has(R.actionKey("pickLayout", { preset: c.id })) ? ' aria-busy="true" disabled' : "") + ">" +
        '<img class="thumbimg" alt="" loading="lazy" src="' + thumbUrl(c.thumb, c.thumbRev) + '"><span class="t">' + esc(c.title) + "</span></button>").join("");
      return card("Layout", '<div class="cards" role="group" aria-label="Layouts">' + lay + "</div>");
    },
    // The screen row: its own choice, apart from the layout. The presenter's screen first, then the host's own slides.
    slides(st) {
      const sl = (st.slideCards || []).map((c) => '<div class="sc' + (c.onAir ? " on" : "") + '">' +
        (c.isPresenter ? '<div class="thumbimg pres" aria-hidden="true">Presenter</div>' : '<img class="thumbimg" alt="" loading="lazy" src="' + thumbUrl(c.thumb, c.thumbRev) + '">') +
        '<div class="t ellip">' + esc(c.title) + '</div><div class="acts">' +
        B(c.onAir ? "Showing" : "Show", { act: "pickSlide", args: { slideId: c.id }, cls: c.onAir ? "on" : "", pressed: c.onAir }) +
        (c.isPresenter ? "" : B("Remove", { act: "removeSlide", args: { slideId: c.id }, two: true, sure: "Sure?" })) + "</div></div>").join("");
      let up = "";
      if (upload) up = '<div class="up"><div class="ellip">' + esc(upload.name) + '</div><div class="bar2"><i style="width:' + upload.pct + '%"></i></div><div>' + (upload.phase === "adding" ? "Adding on the Mac…" : upload.pct + "%") + "</div></div>";
      else up = '<div class="up"><button class="b" data-local="addSlide">Add slide</button><span class="small" style="margin:0">Image or PDF, up to 25 MB</span></div>';
      return card("Screen", '<div class="cards" role="group" aria-label="Screen">' + sl + up + "</div>");
    },
    questions(st) {
      const nowMs = Date.now() + offset;
      const c = R.questionCard(st, qMode, nowMs);
      const rows = qPile === "open" ? c.open : c.answered;
      const total = c.openCount + c.answeredCount;
      const onScreen = qPile === "open" ? c.onScreen : null;
      const ctl = (b, r) => b.kind === "reply"
        ? B(b.title, { local: "reply", val: r.id })
        : B(b.title, { act: "question", args: { action: b.action, questionId: r.id }, cls: b.prominent ? "pri" : "" });
      const more = (r) => (r.menu.length ? '<details class="more"><summary class="b" aria-label="More actions">\u2026</summary><div class="pop">' +
        r.menu.map((b) => B(b.title, { act: "question", args: { action: b.action, questionId: r.id }, cls: b.action === "remove" ? "dangerlink" : "" })).join("") + "</div></details>" : "");
      const rowHtml = (r, on) => {
        const open = qOpen.has(r.id);
        const quiet = qPile === "answered";
        let h = '<div class="qrow' + (on ? " shown" : "") + (quiet ? " quiet" : "") + '" data-qid="' + esc(r.id) + '">';
        if (on) h += '<div class="qflag">On screen</div>';
        h += '<div class="qtext' + (open ? "" : " clamp") + '">' + esc(r.text) + "</div>";
        if (r.isLong) h += '<button class="linkbtn" data-local="expand" data-val="' + esc(r.id) + '">' + (open ? "Show less" : "Show all") + "</button>";
        if (r.meta || !r.buttons.length) h += '<div class="qmeta"><span class="grow">' + esc(r.meta) + "</span>" + (r.buttons.length ? "" : more(r)) + "</div>";
        if (r.reply && qReply !== r.id) h += '<div class="small">Replied: ' + esc(r.reply) + "</div>";
        if (qReply === r.id) h += '<input id="qReplyBox" class="note" type="text" maxlength="' + R.REPLY_MAX + '" autocomplete="off" enterkeyhint="send" placeholder="Reply to the person who asked" aria-label="Reply" value="' + esc(qDraft) + '"><p class="small">Only the person who asked sees this reply. Empty takes it back.</p>';
        if (r.buttons.length) h += '<div class="qacts">' + r.buttons.map((b) => ctl(b, r)).join("") + more(r) + "</div>";
        return h + "</div>";
      };
      let h = '<div class="qhead"><h2>Questions</h2><span class="grow"></span>' +
        '<button class="b" data-local="qadd" aria-pressed="' + qAdd + '">' + (qAdd ? "Close" : "+ Add") + "</button>" +
        '<span class="qmenu"><button class="b" data-local="qmenu" aria-label="More about questions" aria-expanded="' + qMenu + '">\u2026</button>' +
        (qMenu ? '<div class="pop">' + Sw("Everyone sees all questions", !!st.everyoneSees, "setEveryoneSees", { on: !st.everyoneSees }) +
          (st.questionsLink ? B("Copy link", { local: "copy", val: st.questionsLink }) : "") +
          B("Start fresh", { act: "startFresh", two: true, sure: "Sure? Clear all" }) + "</div>" : "") + "</span></div>";
      if (qAdd) h += '<input id="qAddBox" class="note" type="text" maxlength="' + R.QUESTION_MAX + '" autocomplete="off" enterkeyhint="send" placeholder="Add a question" aria-label="Add a question" value="' + esc(qAddDraft) + '">';
      if (st.questionsNote) h += '<p class="small">' + esc(st.questionsNote) + "</p>";
      if (st.questionsProblem) h += '<p class="small err-t">' + esc(st.questionsProblem) + "</p>";
      h += '<div class="qpiles"><div class="tabs2" role="group" aria-label="Piles">' +
        ["open", "answered"].map((p) => '<button data-local="qpile" data-val="' + p + '" aria-pressed="' + (qPile === p) + '">' + (p === "open" ? "Open " + c.openCount : "Answered " + c.answeredCount) + "</button>").join("") + "</div>" +
        (c.showsSwitch && qPile === "open" ? '<div class="tabs2" role="group" aria-label="Order"><button data-local="qmode" data-val="top" aria-pressed="' + (c.mode === "top") + '">Top</button><button data-local="qmode" data-val="new" aria-pressed="' + (c.mode === "new") + '">New</button></div>' : "") + "</div>";
      h += '<div class="qlist">' + (onScreen ? rowHtml(onScreen, true) : "") + rows.map((r) => rowHtml(r, false)).join("") +
        (!rows.length && !onScreen ? '<p class="small">' + esc(R.questionEmpty(qPile, total)) + "</p>" : "") + "</div>";
      if (qUndo && qUndo.until > Date.now()) h += '<div class="undo"><span class="grow">Question deleted</span>' + B("Undo", { act: "question", args: { action: "restore", questionId: qUndo.id } }) + "</div>";
      return '<div class="qwrap">' + h + "</div>";
    },
    bar(st, o) {
      const c = R.controls(st), compact = o && o.compact;
      if (c.ask) {
        const left = R.askLeft(c.ask, offset, Date.now());
        return '<div class="ask"><div class="grow" style="min-width:0"><div class="at">' + esc(c.ask.title || "Are you sure?") + '</div><div class="ad">' + esc(c.ask.detail || "") + (left != null ? ' <span data-askleft>' + left + "s</span>" : "") + "</div></div>" +
          (c.askConfirmType ? B(c.ask.keep || "Keep going", { act: "keepRecording" }) + B(c.ask.confirm || "Yes", { cls: "dng", act: c.askConfirmType, drain: R.askDrain(c.ask, offset, Date.now()) }) : '<span class="small">The host is ending the session.</span>') + "</div>";
      }
      let rec;
      if (c.mode === "recording") rec = '<span class="rec' + (st.paused ? " paused" : "") + '"><i></i><span class="clock" data-clock>' + R.formatClock(R.recordMs(st, offset, Date.now())) + "</span></span>" +
        B(c.pauseLabel, { act: "togglePause", disabled: !c.pauseEnabled, title: c.pauseHelp }) + B("Stop", { act: "stopRecording", disabled: !c.stopEnabled });
      else if (c.mode === "idle") rec = B("Record", { cls: "pri", act: "record", disabled: !c.recordEnabled, title: c.recordHelp });
      else rec = B(c.mode === "counting" ? "Starting…" : "Saving…", { disabled: true });
      let h = '<div class="rbar">' + rec;
      if (!compact) {
        const pj = c.projector;
        h += '<span class="sep"></span>' + (pj ? B(pj.title || "Projector", { act: "toggleProjector", cls: pj.lit ? "on" : "", pressed: pj.lit, disabled: !c.projectorEnabled, title: pj.help }) : "");
        if (pj && !c.projectorEnabled && pj.help) h += '<span class="small" style="margin:0">' + esc(pj.help) + "</span>";
      }
      return h + "</div>";
    },
    // phone only
    projector(st) {
      const c = R.controls(st), pj = c.projector;
      if (!pj) return "";
      return card("Projector", '<div class="stack">' + B(pj.lit ? (pj.compactTitle || pj.title) : pj.title || "Projector", { act: "toggleProjector", cls: (pj.lit ? "on " : "") + "wide", pressed: pj.lit, disabled: !c.projectorEnabled }) + (pj.help ? '<p class="small">' + esc(pj.help) + "</p>" : "") + "</div>");
    },
  };

  const NOTES = '<div class="card"><h2>Notes</h2><p class="small" id="noteReason" hidden></p><div class="stack" id="noteBody"><textarea id="noteBox" class="note" maxlength="2000" placeholder="Write a note for this moment" aria-label="Note"></textarea>' +
    '<div class="line"><button class="b pri" id="noteSave" data-local="noteSave">Save note</button><button class="b" data-act="markMoment">Add marker</button><span class="grow"></span></div><p id="noteStat" class="small"></p></div></div>';
  const PREVIEW = '<div><div class="prog"><img id="progImg" alt="Program picture" hidden><div class="none" id="progNone">The picture shows up here once the Mac sends it.</div></div><p class="ago" id="progAgo"></p></div>';

  // ---------- layouts: separate builds. Sections are filled by update().
  function sec(name, cls, extra) { return '<div data-sec="' + name + '" class="' + (cls || "") + '"' + (extra || "") + "></div>"; }
  function buildLayout(force) {
    const want = R.layoutFor(window.innerWidth);
    if (!force && want === layout) return;
    layout = want;
    $("desk").hidden = want !== "desktop"; $("phone").hidden = want !== "phone";
    $("desk").innerHTML = ""; $("phone").innerHTML = "";
    if (want === "desktop") {
      $("desk").innerHTML = '<aside class="side" aria-label="Controls">' + sec("presenter", "card") + sec("cameras", "card") + sec("sound", "card") + sec("screen", "card") + "</aside>" +
        '<section class="centre" aria-label="Program">' + PREVIEW + sec("layouts", "card") + sec("slides", "card") + "</section>" +
        '<aside class="rightc" aria-label="Questions and notes">' + sec("questions", "card") + NOTES + "</aside>" +
        '<footer class="bottom">' + sec("bar", "grow", ' style="min-width:0"') + "</footer>";
    } else {
      const tabs = [["live", "Live"], ["questions", "Questions"], ["sources", "Sources"], ["notes", "Notes"]];
      $("phone").innerHTML =
        '<div class="pane" data-pane="live">' + PREVIEW + sec("layouts", "card") + sec("slides", "card") + "</div>" +
        '<div class="pane" data-pane="questions" hidden>' + sec("questions", "card") + "</div>" +
        '<div class="pane" data-pane="sources" hidden>' + sec("presenter", "card") + sec("cameras", "card") + sec("sound", "card") + sec("screen", "card") + sec("projector", "card") + "</div>" +
        '<div class="pane" data-pane="notes" hidden>' + NOTES + "</div>" +
        '<div class="pbottom"><div class="rbarwrap" data-sec="bar"></div><nav class="tabbar" role="tablist">' + tabs.map((t) => '<button role="tab" data-local="tab" data-val="' + t[0] + '" aria-selected="false">' + t[1] + '<span class="n" data-n="' + t[0] + '" hidden></span></button>').join("") + "</nav></div>";
      showTab(tab);
    }
    if (previewN) loadPreview(true);
    noteStat(); update(true);
  }
  function showTab(t) {
    tab = t;
    $("phone").querySelectorAll("[data-pane]").forEach((p) => { p.hidden = p.dataset.pane !== t; });
    $("phone").querySelectorAll(".tabbar button").forEach((b) => b.setAttribute("aria-selected", String(b.dataset.val === t)));
    window.scrollTo(0, 0);
  }

  // Each section is replaced only when its html changed, and never while something inside it has focus (an open mic picker).
  function update(all) {
    if (!state || !layout) return;
    const root = layout === "desktop" ? $("desk") : $("phone");
    root.querySelectorAll("[data-sec]").forEach((el) => {
      const fn = SEC[el.dataset.sec]; if (!fn) return;
      const html = fn(state, { compact: layout === "phone" });
      if (el._h === html) return;
      if (!all && el.contains(document.activeElement) && /^(SELECT|INPUT|TEXTAREA)$/.test(document.activeElement.tagName)) return;
      el._h = html; el.innerHTML = html;
    });
    if (layout === "phone") {
      const nq = (state.questions || []).filter((q) => q.status === "new").length, n = root.querySelector('[data-n="questions"]');
      if (n) { n.textContent = nq > 99 ? "99+" : nq; n.hidden = !nq; }
    }
    applyLevels(); noteStat();
  }
  function focusBox(id) { const e = $(id); if (e) { e.focus({ preventScroll: false }); const n = e.value.length; try { e.setSelectionRange(n, n); } catch (_) {} } }
  // Notes fold to their title and one quiet line while no take is open (R.notesBlock).
  function noteFold() {
    const why = state ? R.notesBlock(state) : R.NOTES_BLOCK;
    const r = $("noteReason"), b = $("noteBody");
    if (r) { r.textContent = why || ""; r.hidden = !why; }
    if (b) b.hidden = !!why;
  }
  function noteStat() { noteFold(); const e = $("noteStat"); if (e && state) e.textContent = (state.notesSaved || 0) + " saved" + (state.noteStamp ? " · last at " + state.noteStamp : ""); }
  function applyLevels() {
    const live = Date.now() - levelsAt < 1500;
    document.querySelectorAll("[data-meter]").forEach((m) => { const v = live ? levels[m.dataset.meter] || 0 : 0; m.firstElementChild.style.width = Math.round(Math.max(0, Math.min(1, v)) * 100) + "%"; });
  }

  // ---------- the program still
  function loadPreview() {
    if (previewBusy) { previewAgain = true; return; }
    const img = $("progImg"); if (!img) return;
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
    if (armed && armed.until <= Date.now()) { armed = null; update(); }
    if (qUndo && qUndo.until <= Date.now()) { qUndo = null; update(true); }
    if (levelsAt && Date.now() - levelsAt > 1500) applyLevels();
  }, 250);

  // ---------- events
  document.addEventListener("click", (ev) => {
    if (qMenu && !ev.target.closest(".qmenu")) { qMenu = false; update(true); }
    const el = ev.target.closest("[data-act],[data-local]"); if (!el || el.disabled) return;
    if (el.dataset.local) {
      const v = el.dataset.val;
      if (el.dataset.local === "tab") return showTab(v);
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
      if (el.dataset.local === "addSlide") return $("fileIn").click();
      if (el.dataset.local === "copy") { try { navigator.clipboard.writeText(v).then(() => toast("Link copied"), () => toast("Copy it by hand from the box", true)); } catch (_) { toast("Copy it by hand from the box", true); } return; }
      if (el.dataset.local === "noteSave") {
        const why = R.notesBlock(state);
        if (why) return toast(why, true);
        const t = ($("noteBox").value || "").trim();
        if (!R.noteOk(t)) return toast("Write a note first.", true);
        return send("note", { text: t });
      }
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
    send(act, args);
  });
  document.addEventListener("change", (ev) => {
    const t = ev.target;
    if (t && t.dataset && t.dataset.pick === "pickMic") send("pickMic", { micId: t.value });
    if (t && t.id === "fileIn") { const f = t.files && t.files[0]; t.value = ""; if (f) startUpload(f); }
  });
  document.addEventListener("input", (ev) => {
    const t = ev.target;
    if (t && t.id === "qAddBox") qAddDraft = t.value;
    if (t && t.id === "qReplyBox") qDraft = t.value;
  });
  document.addEventListener("keydown", (ev) => {
    const id = ev.target && ev.target.id;
    if (id !== "qAddBox" && id !== "qReplyBox") return;
    if (ev.key === "Escape") { ev.preventDefault(); if (id === "qAddBox") { qAdd = false; qAddDraft = ""; } else { qReply = null; qDraft = ""; } return update(true); }
    if (ev.key !== "Enter") return;
    ev.preventDefault();
    const t = (ev.target.value || "").trim();
    if (id === "qReplyBox") {
      if (!R.replyOk(t)) return toast("Keep it under " + R.REPLY_MAX + " characters.", true);
      return send("replyQuestion", { questionId: qReply, text: t });
    }
    if (!t) return;
    if (!R.questionOk(t)) return toast("Keep it under " + R.QUESTION_MAX + " characters.", true);
    send("addQuestion", { text: t });   // the box stays open for the next one
  });
  document.addEventListener("error", (ev) => { const t = ev.target; if (t && t.classList && t.classList.contains("thumbimg")) t.style.visibility = "hidden"; }, true);
  let rz = 0;
  window.addEventListener("resize", () => { clearTimeout(rz); rz = setTimeout(() => { if (shownConsole) buildLayout(false); }, 120); });
  $("joinForm").addEventListener("submit", join);
  $("knockCancel").addEventListener("click", () => { knockGen++; forget(); showJoin(); });
  $("endAgain").addEventListener("click", () => { dead = false; forget(); showJoin(); });

  boot();
  }
})();
