// Demo mode for the co-host page: ONLY on localhost / 127.0.0.1 at /cohost/#demo (cohost.js checks R.demoMode before loading this file),
// so production never runs it. A pretend Mac: it feeds a realistic snapshot, answers every action locally so the page reacts, and sends
// a knock 6 s after the Add a presenter sheet opens. No network, no join, no knock of its own.
"use strict";
(function () {
  // Demo only: /cohost/?role=moderator#demo shows the moderator's page; the default is an operator.
  const ROLE = /[?&]role=moderator/.test(location.search) ? "moderator" : "operator";
  // /cohost/?owner=1#demo: the session owner's console from the web (L11): the same person as the host, an operator outside the seat count.
  const OWNER = /[?&]owner=1/.test(location.search);
  // Demo only: ?mac=offline starts with the Mac not connected; Alt+O flips it while the page is open.
  let macOnline = !/[?&]mac=offline/.test(location.search), recSeq = 0;
  const records = [], cids = {};
  let hooks = null, rev = 0, previewN = 0, seq = 0, st = null, knockTimer = 0, askTimer = 0;
  const now = () => Date.now();
  const iso = (minAgo) => new Date(now() - minAgo * 60000).toISOString();

  // ---------- pictures: inline SVG, so nothing is fetched
  const uri = (svg) => "data:image/svg+xml;utf8," + encodeURIComponent(svg);
  const BG = '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#1D2939"/><stop offset="1" stop-color="#0B0F14"/></linearGradient></defs><rect width="320" height="180" fill="url(#g)"/>';
  const slideBox = (x, y, w, h, n) => '<rect x="' + x + '" y="' + y + '" width="' + w + '" height="' + h + '" rx="6" fill="#F9FAFB"/><rect x="' + (x + 12) + '" y="' + (y + 14) + '" width="' + w * 0.5 + '" height="9" rx="3" fill="#101828"/>' +
    '<rect x="' + (x + 12) + '" y="' + (y + 32) + '" width="' + w * 0.72 + '" height="6" rx="3" fill="#98A2B3"/><rect x="' + (x + 12) + '" y="' + (y + 46) + '" width="' + w * 0.6 + '" height="6" rx="3" fill="#D0D5DD"/>' +
    (n ? '<text x="' + (x + w - 12) + '" y="' + (y + h - 10) + '" text-anchor="end" font-family="sans-serif" font-size="12" fill="#667085">' + n + "</text>" : "");
  const person = (cx, cy, r, c) => '<circle cx="' + cx + '" cy="' + cy + '" r="' + r + '" fill="' + c + '"/><path d="M' + (cx - r * 1.6) + " " + (cy + r * 3) + "a" + r * 1.6 + " " + r * 1.6 + " 0 0 1 " + r * 3.2 + ' 0z" fill="' + c + '"/>';
  const LAYOUT_ART = {
    slide: () => slideBox(30, 18, 260, 144, ""),
    pip: () => slideBox(30, 18, 260, 144, "") + '<circle cx="258" cy="130" r="26" fill="#78C000"/>' + person(258, 124, 8, "#101828"),
    side: () => slideBox(14, 30, 186, 120, "") + '<rect x="208" y="30" width="98" height="120" rx="6" fill="#344054"/>' + person(257, 80, 14, "#78C000"),
    cutout: () => slideBox(30, 18, 260, 144, "") + person(250, 100, 20, "#78C000"),
    cam: () => '<rect x="60" y="14" width="200" height="152" rx="8" fill="#344054"/>' + person(160, 76, 26, "#78C000"),
  };
  const art = (id) => (LAYOUT_ART[id] || LAYOUT_ART.slide)();
  // The presenter's screen changes every few seconds, like the Mac's live thumbnail: three pictures that take turns (code, a chart, a slide).
  const PRES_FRAMES = [
    '<rect x="14" y="14" width="292" height="152" rx="6" fill="#0F172A"/><rect x="14" y="14" width="292" height="16" rx="6" fill="#1E293B"/><g fill="#78C000"><rect x="28" y="44" width="70" height="6" rx="3"/><rect x="40" y="58" width="110" height="6" rx="3" fill="#7DD3FC"/><rect x="40" y="72" width="84" height="6" rx="3" fill="#FDE68A"/><rect x="28" y="86" width="50" height="6" rx="3"/><rect x="40" y="100" width="130" height="6" rx="3" fill="#7DD3FC"/><rect x="40" y="114" width="96" height="6" rx="3" fill="#F9A8D4"/></g>',
    '<rect x="14" y="14" width="292" height="152" rx="6" fill="#F9FAFB"/><rect x="30" y="26" width="120" height="9" rx="3" fill="#101828"/><g fill="#78C000"><rect x="40" y="110" width="28" height="42"/><rect x="82" y="86" width="28" height="66" fill="#2F6118"/><rect x="124" y="64" width="28" height="88"/><rect x="166" y="96" width="28" height="56" fill="#2F6118"/><rect x="208" y="48" width="28" height="104"/></g><rect x="30" y="152" width="220" height="2" fill="#D0D5DD"/>',
    '<rect x="14" y="14" width="292" height="152" rx="6" fill="#EEF6DC"/><rect x="36" y="40" width="170" height="14" rx="4" fill="#2F6118"/><rect x="36" y="68" width="230" height="8" rx="4" fill="#78C000"/><rect x="36" y="86" width="190" height="8" rx="4" fill="#BEE27A"/><rect x="36" y="104" width="210" height="8" rx="4" fill="#BEE27A"/><circle cx="262" cy="138" r="14" fill="#2F6118"/>',
  ];
  const presFrame = (rev) => uri('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 180">' + BG + PRES_FRAMES[(Math.max(rev, 1) - 1) % PRES_FRAMES.length] + "</svg>");
  const uploads = {};
  const DOC = '<rect x="110" y="20" width="100" height="140" rx="8" fill="#F9FAFB"/><rect x="126" y="44" width="60" height="8" rx="3" fill="#98A2B3"/><rect x="126" y="62" width="68" height="6" rx="3" fill="#D0D5DD"/><rect x="126" y="76" width="50" height="6" rx="3" fill="#D0D5DD"/><text x="160" y="140" text-anchor="middle" font-family="sans-serif" font-weight="700" font-size="16" fill="#B42318">PDF</text>';
  function thumb(key, rev) {
    if (uploads[key]) return uploads[key];
    if (key === "presenter") return presFrame(rev || (st && st.slideCards[0] ? st.slideCards[0].thumbRev : 1));
    if (/^slide/.test(key)) { const n = key.replace(/\D/g, "") || "1"; return uri('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 180">' + BG + slideBox(40, 22, 240, 136, "Image " + n) + "</svg>"); }
    return uri('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 180">' + BG + art(key) + "</svg>");
  }
  function program(s) {
    const sel = (s.layoutCards.find((c) => c.selected) || {}).id || "pip";
    const on = (s.slideCards.find((c) => c.onAir) || {}).id;
    const sl = "";
    let body = art(sel);
    if (on === "presenter" && /slide|pip|side|cutout/.test(sel)) body = body.replace(/>(<\/text>)/, ">$1");
    return uri('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 180">' + BG + body + (sl ? '<text x="40" y="172" font-family="sans-serif" font-size="9" fill="#98A2B3">' + sl + "</text>" : "") +
      (s.shownQuestion ? '<rect x="20" y="144" width="200" height="26" rx="6" fill="#78C000"/><rect x="30" y="154" width="150" height="6" rx="3" fill="#101828"/>' : "") + "</svg>");
  }

  // ---------- the pretend Mac's snapshot
  const MEERA = { id: "host", name: "Meera S", role: "host" }, ME = { id: "me", name: OWNER ? "Meera S" : "Ravi K", role: ROLE }, ARJUN = { id: "c2", name: "Arjun P", role: "operator" };
  function seedNotes() {
    const t = (min) => now() - min * 60000;
    return [
      { id: "n1", by: MEERA, text: "Welcome everyone. Priya shares her screen in about five minutes.", at: t(26), take: null, editedAt: null },
      { id: "n2", by: ARJUN, text: "Mic level on the desk camera is low. Might need to move it closer.", at: t(19), take: 252, editedAt: null },
      { id: "n3", by: ME, text: "Fixed the desk mic. Clip this part for the recap?", at: t(18), take: 311, editedAt: t(17) },
      { id: "n4", by: MEERA, text: "Yes, clip the last 2 min once the borrow checker example ends.", at: t(12), take: 704, editedAt: null, reactions: { "+1": [{ id: "c2", name: "Arjun P" }, { id: "me", name: "Ravi K" }, { id: "host", name: "Meera S" }], "done": [{ id: "me", name: "Ravi K" }] } },
      { id: "n5", by: ARJUN, text: "Neha's question about Box and Rc is a good one. Worth answering on screen.", at: t(6), take: 1021, editedAt: null, reactions: { "important": [{ id: "host", name: "Meera S" }], "on-it": [{ id: "c3", name: "Divya N" }] } },
    ];
  }
  function seed() {
    return {
      sessionName: "Intro to Rust, Evening Class", hostName: "Meera S", macNow: now(), recording: false, paused: false, countingDown: false, saving: false, takeBusy: false,
      takeStartedAt: null, pausedAt: null, pausedTotalMs: 0, endAsk: null, recordHelp: "", pauseHelp: "", endHelp: "",
      projector: { title: "Audience screen", compactTitle: "Audience screen on", lit: false, enabled: true, help: "" },
      showJoinCard: false, everyoneSees: true, questionsLink: ((window.GreenroomApi && window.GreenroomApi.SITE) || "https://greenroom.catalystappsail.in") + "/ask/#483920",
      clip: { available: true, reason: null }, cameraNote: "", questionsNote: "", questionsProblem: "",
      presenter: { phase: "streaming", text: "Priya’s MacBook · Presenting on the audience screen", tone: "live", code: null, slide: null, prevTarget: null, nextTarget: null, knock: null, inRecording: false, tile: "", connected: true, stats: null },
      layoutCards: [{ id: "slide", title: "Screen only", selected: false, thumb: "slide" }, { id: "pip", title: "Screen and you", selected: true, thumb: "pip" }, { id: "side", title: "Side by side", selected: false, thumb: "side" }, { id: "cutout", title: "Cut-out", selected: false, thumb: "cutout" }, { id: "cam", title: "Just you", selected: false, thumb: "cam" }],
      slideCards: [{ id: "presenter", title: "Priya’s screen", isPresenter: true, onAir: true, thumb: "presenter", thumbRev: 1 }, { id: "slide1", title: "Welcome", onAir: false, thumb: "slide1" }, { id: "slide2", title: "Agenda", onAir: false, thumb: "slide2" }],
      cameras: [{ id: "c1", name: "FaceTime HD Camera", on: true }, { id: "c2", name: "Desk camera", on: false }],
      microphones: [{ id: "", name: "System default" }, { id: "m1", name: "MacBook Pro Microphone" }, { id: "m2", name: "Blue Yeti" }], micSelection: "m1", macSound: false, recordsMacSound: false, phoneMic: "Meera’s phone",
      shownQuestion: { id: "q1", text: "How does the borrow checker decide a reference is still alive?", name: "Arjun" },
      questions: [
        { id: "q1", text: "How does the borrow checker decide a reference is still alive?", name: "Arjun", status: "shown", votes: 9, created: iso(14), shownAt: now() - 3 * 60000 },
        { id: "q2", text: "Whats the diffrence between a Box and an Rc, and when whould I pick one?", name: "Neha", status: "new", votes: 6, created: iso(9) },
        { id: "q3", text: "Can we see a real example of lifetimes in a struct?", name: "Imran", status: "new", votes: 4, created: iso(7) },
        { id: "q4", text: "Is async Rust worth learning as a first project?", name: "", status: "new", votes: 2, created: iso(4) },
        { id: "q5", text: "Where do I find the slides afterwards?", name: "Divya", status: "answered", votes: 1, created: iso(30), answeredAt: now() - 20 * 60000 },
        { id: "q6", text: "What editor setup do you recommend?", name: "Kabir", status: "answered", votes: 3, created: iso(40), answeredAt: now() - 35 * 60000 },
      ],
    };
  }

  // The presenter card carries a picture only while a presenter is there (the Mac sends none otherwise).
  // ?presenters=3: Priya on air, Marcus and Lena standing by (hot switch between presenters), plus the own slides.
  function threePresenters(s) {
    s.slideCards = [{ id: "presenter", title: "Priya", isPresenter: true, onAir: true, standby: false, thumb: "presenter", thumbRev: 1 },
      { id: "presenter2", title: "Marcus", isPresenter: true, onAir: false, standby: true },
      { id: "presenter3", title: "Lena", isPresenter: true, onAir: false, standby: true }].concat(s.slideCards.filter((c) => !c.isPresenter));
    return s;
  }
  // A pick among several presenters: the picked presenter feeds the room (on air), the others stand by; a slide on air puts all of them on standby.
  function pickAmong(id) {
    const many = st.slideCards.filter((c) => c.isPresenter).length > 1;
    st.slideCards.forEach((c) => { c.onAir = c.id === id; if (many && c.isPresenter) { c.standby = c.id !== id; if (!c.standby) { c.thumb = "presenter"; c.thumbRev = (c.thumbRev || 0) + 1; } else { c.thumb = null; c.thumbRev = 0; } } });
  }
  function presCard(on) { const c = st.slideCards.find((x) => x.isPresenter && x.standby !== true) || st.slideCards.find((x) => x.isPresenter); if (!c) return; if (on) { c.thumb = "presenter"; c.thumbRev = (c.thumbRev || 0) + 1; } else { c.thumb = null; c.thumbRev = 0; } }
  function push() { st.macNow = now(); hooks.onState(++rev, JSON.parse(JSON.stringify(st))); }
  function nudge() { if (ROLE !== "moderator") hooks.onPreview(++previewN); }   // a moderator gets no live feed
  const q = (id) => st.questions.find((x) => x.id === id);
  // Seconds into the take for a note written now, or null when no take is rolling.
  const takeSec = () => (st.recording && st.takeStartedAt ? Math.max(0, Math.floor(((st.paused ? st.pausedAt : now()) - st.takeStartedAt - st.pausedTotalMs) / 1000)) : null);
  // The two other people in the room, and what they say back. Private messages never touch the snapshot: they go through hooks.onDm.
  let dmN = 0;
  const PEERS = {
    host: { replies: ["Got it, thanks.", "Good call. Let's do that after this slide.", "Perfect, I'll watch for it."] },
    c3: { replies: ["Noted, thanks.", "Will do.", "Got it. I'll flag the good ones."] },
    c2: { replies: ["On it.", "Sure. Give me a minute and I'll do it.", "Sounds good. I'll keep an eye on the questions too."] },
  };

  // ---------- an action from the page: do it on the fake state, then acknowledge it like the Mac would
  function handle(id, type, a) {
    let ok = true, error = "", message = "";
    const p = st.presenter;
    switch (type) {
      case "record":
        st.recording = true; st.paused = false; st.takeStartedAt = now(); st.pausedAt = null; st.pausedTotalMs = 0;
        // Sections: a held one starts now (SC8), and with auto start on the Mac opens one at rec.start (SC6) named after the on-air presenter, else "Opening".
        { const held = records.filter((r) => r.kind === "section" && r.held && !r.deleted);
          if (held.length) held.forEach((r) => emit(Object.assign({}, r, { ver: r.ver + 1, held: false, startMs: 0, via: "section.edit" })));
          else emit({ kind: "section", id: "s" + now().toString(36), ver: 1, by: HOST_BY, at: now(), takeNo: 1, startMs: 0, endMs: null, name: "Opening", source: "auto", assignee: null, held: false, deleted: false, via: "section.start" }); }
        break;
      case "setPaused":
        if (!!a.on === !!st.paused) break;   // already so: nothing to do
        a = {}; // falls through to the flip below
      case "togglePause":
        if (st.paused) { st.pausedTotalMs += now() - st.pausedAt; st.pausedAt = null; st.paused = false; } else { st.paused = true; st.pausedAt = now(); }
        break;
      case "stopRecording":
        if (st.endAsk) { st.endAsk = null; clearTimeout(askTimer); st.recording = false; st.paused = false; st.takeStartedAt = null; }
        else { st.endAsk = { kind: "stopRecording", title: "Stop recording?", detail: "It saves what you have so far.", keep: "Keep going", confirm: "Stop", startedAt: now(), timeoutSec: 8 }; askTimer = setTimeout(() => { st.endAsk = null; push(); }, 8000); }
        break;
      case "keepRecording": st.endAsk = null; clearTimeout(askTimer); break;
      case "toggleProjector": st.projector.lit = !st.projector.lit; break;
      case "setProjector": st.projector.lit = !!a.on; break;
      case "setJoinCard": st.showJoinCard = !!a.on; break;
      case "clearQuestion": { const s = st.questions.find((x) => x.status === "shown"); if (s) s.status = "new"; st.shownQuestion = null; nudge(); break; }
      case "clip": message = "Clipped the last " + a.minutes + " min. " + (st.recording ? "It\u2019s in Recordings after the session." : "It\u2019s saved with this session."); break;
      case "pickLayout": st.layoutCards.forEach((c) => { c.selected = c.id === a.preset; }); nudge(); break;
      case "pickSlide": pickAmong(a.slideId); nudge(); break;
      case "removeSlide": st.slideCards = st.slideCards.filter((c) => c.id !== a.slideId); break;
      case "allowKnock": p.knock = null; presCard(true); p.connected = true; p.phase = "streaming"; p.text = "Safari on MacBook · Presenting on the audience screen"; p.tone = "live"; break;
      case "declineKnock": p.knock = null; break;
      case "stopPresenting": presCard(false); p.phase = "stopped"; p.text = "Presenter stopped"; p.tone = "quiet"; p.inRecording = false; break;
      case "removePresenter": presCard(false); p.connected = false; p.phase = "waiting"; p.text = "No presenter"; p.tone = "quiet"; p.slide = null; p.prevTarget = p.nextTarget = null; p.inRecording = false; break;
      case "usePresentation": p.inRecording = true; break;
      case "setCamera": { const c = st.cameras.find((x) => x.id === a.cameraId); if (c) c.on = !!a.on; break; }
      case "toggleCamera": { const c = st.cameras.find((x) => x.id === a.cameraId); if (c) c.on = !c.on; break; }
      case "setMacSound": st.macSound = !!a.on; break;
      case "pickMic": st.micSelection = a.micId; break;
      case "setEveryoneSees": st.everyoneSees = !!a.on; break;
      case "startFresh": st.questions = []; st.shownQuestion = null; break;
      case "addQuestion": st.questions.push({ id: "n" + now(), text: a.text, name: "You", status: "new", votes: 0, created: new Date().toISOString() }); break;
      case "editQuestion": { const x = q(a.questionId); if (x) { x.text = a.text; if (st.shownQuestion && st.shownQuestion.id === x.id) st.shownQuestion.text = a.text; } else ok = false; break; }
      case "replyQuestion": { const x = q(a.questionId); if (x) x.reply = a.text; break; }
      case "question": {
        const x = q(a.questionId); if (!x) { ok = false; error = "That question is gone."; break; }
        if (a.action === "show") { st.questions.forEach((y) => { if (y.status === "shown") y.status = "new"; }); x.status = "shown"; x.shownAt = now(); st.shownQuestion = { id: x.id, text: x.text, name: x.name }; nudge(); }
        else if (a.action === "answered") { x.status = "answered"; x.answeredAt = now(); if (st.shownQuestion && st.shownQuestion.id === x.id) st.shownQuestion = null; nudge(); }
        else if (a.action === "hide") { x.status = "new"; if (st.shownQuestion && st.shownQuestion.id === x.id) st.shownQuestion = null; nudge(); }
        else if (a.action === "remove") x.status = "hidden";
        else if (a.action === "restore") x.status = "new";
        else if (a.action === "reopen") x.status = "new";
        break;
      }
      default: break;
    }
    push();
    // K6.1: `received` at once, the answer a little later.
    setTimeout(() => hooks.onAck({ id, received: true }), 150);
    setTimeout(() => hooks.onAck({ id, seq: ++seq, ok, error, message }), 900);
  }

  // ---------- the pretend server's crew calls (K3): the page calls these paths exactly as it would the real server.
  // ?lag=2500 makes the pretend server slow, so the Sending state can be looked at.
  const LAG = +((/[?&]lag=(\d+)/.exec(location.search) || [])[1]) || 120;
  const done = (status, body) => new Promise((res) => setTimeout(() => res({ ok: status >= 200 && status < 300, status, body }), LAG));
  const byId = (id) => records.find((r) => r.id === id);
  function emit(rec, cid) { if (cid) rec.cid = cid; rec.seq = ++recSeq; const i = records.findIndex((r) => r.id === rec.id); if (i >= 0) records[i] = rec; else records.push(rec); setTimeout(() => hooks.onRecord(rec), LAG + 30); return rec; }
  // POST /question: the questions' own door (they work with the Mac off too).
  function questionCall(b) {
    const x = b.questionId ? st.questions.find((y) => y.id === b.questionId) : null, a = b.action;
    const gone = () => done(404, { error: "That question is gone." });
    if (a === "add") { const t = String(b.text || "").trim(); if (!t || t.length > 280) return done(400, { error: "A question is 1 to 280 characters." }); if (b.cid && cids["q" + b.cid]) return done(200, Object.assign({ duplicate: true }, cids["q" + b.cid])); const id = "q" + now() + (++seq); st.questions.push({ id, text: t, name: "You", status: "new", votes: 0, created: new Date().toISOString() }); push(); const r = { ok: true, id, status: "new" }; if (b.cid) cids["q" + b.cid] = r; return done(201, r); }
    if (a === "everyoneSees") { st.everyoneSees = !!b.on; push(); return done(200, { ok: true, everyoneSees: st.everyoneSees }); }
    if (a === "startFresh") { if (ROLE === "moderator") return done(403, { error: "That needs an operator." }); st.questions = []; st.shownQuestion = null; push(); return done(200, { ok: true }); }
    if (a === "clear") { st.questions.forEach((y) => { if (y.status === "shown") y.status = "new"; }); st.shownQuestion = null; push(); return done(200, { ok: true, cleared: true }); }
    if (!x) return gone();
    if (a === "edit") { const t = String(b.text || "").trim(); if (!t) return done(400, { error: "A question needs some words." }); x.text = t; if (st.shownQuestion && st.shownQuestion.id === x.id) st.shownQuestion.text = t; push(); return done(200, { ok: true, id: x.id, text: t }); }
    if (a === "reply") { const t = String(b.text || "").trim(); if (t) x.reply = t; else delete x.reply; push(); return done(200, { ok: true, id: x.id, reply: t }); }
    if (a === "show") { const was = st.questions.some((y) => y.status === "shown"); st.questions.forEach((y) => { if (y.status === "shown") y.status = "new"; }); x.status = "shown"; x.shownAt = now(); st.shownQuestion = { id: x.id, text: x.text, name: x.name }; push(); nudge(); return done(200, { ok: true, id: x.id, status: "shown", cleared: was }); }
    const to = { hide: "new", answered: "answered", remove: "hidden", reopen: "new", restore: "new" }[a];
    if (!to) return done(400, { error: "Unknown action." });
    x.status = to; if (a === "answered") x.answeredAt = now(); if (st.shownQuestion && st.shownQuestion.id === x.id && to !== "shown") st.shownQuestion = null;
    push(); return done(200, { ok: true, id: x.id, status: to });
  }
  // Audience reactions and the session's name (pretend): the same shapes the server answers with.
  const aud = { enabled: true, emoji: ["\u2764\uFE0F", "\uD83D\uDC4D", "\uD83D\uDC4F", "\uD83D\uDE02", "\uD83E\uDD14"] }, audTotal = {}, audWin = [];
  function audTick() {
    if (!aud.enabled || !hooks) return;
    const n = Math.floor(Math.random() * 4);
    for (let i = 0; i < n; i++) { const e = aud.emoji[Math.floor(Math.random() * aud.emoji.length)]; audTotal[e] = (audTotal[e] || 0) + 1; audWin.push([now(), e]); }
    while (audWin.length && audWin[0][0] < now() - 10000) audWin.shift();
    const recent = {}; audWin.forEach((x) => { recent[x[1]] = (recent[x[1]] || 0) + 1; });
    hooks.onReactions && hooks.onReactions({ t: now(), recent, total: Object.assign({}, audTotal) });
  }
  function call(method, path, body) {
    if (method === "POST" && /\/title$/.test(path)) { const t = String((body || {}).title || "").replace(/\s+/g, " ").trim(); if (!t || t.length > 80) return done(400, { error: "A name is 1 to 80 characters." }); if (ROLE === "moderator") return done(403, { error: "That needs an operator." }); st.sessionName = t; push(); return done(200, { ok: true, title: t }); }
    if (method === "POST" && /\/reaction-set$/.test(path)) {
      const b = body || {};
      if (b.emoji !== undefined) { if (!Array.isArray(b.emoji) || b.emoji.length !== 5 || new Set(b.emoji).size !== 5) return done(400, { error: "Pick five different emoji." }); aud.emoji = b.emoji.slice(); }
      if (typeof b.enabled === "boolean") aud.enabled = b.enabled;
      return done(200, { ok: true, enabled: aud.enabled, emoji: aud.emoji });
    }
    if (method === "POST" && /\/section$/.test(path)) {
      if (ROLE === "moderator") return done(403, { error: "That needs an operator." });
      const b = body || {}, name = String(b.name || "").replace(/\s+/g, " ").trim().slice(0, 60);
      if (!name) return done(400, { error: "A section needs a name." });
      if (b.cid && cids[b.cid]) return done(200, { duplicate: true, section: cids[b.cid] });
      const secs = records.filter((r) => r.kind === "section" && !r.deleted), id = "s" + now().toString(36) + (++seq);
      const sec = st.recording ? { startMs: (takeSec() || 0) * 1000, held: false } : { startMs: null, held: true };
      const rec = emit(Object.assign({ kind: "section", id, ver: 1, cid: b.cid || "", by: { id: ME.id, name: ME.name, role: ME.role }, at: now(), takeNo: 1, endMs: null, name, source: "manual", assignee: null, deleted: false, via: "section.start", n: secs.length + 1 }, b.slot ? { slot: b.slot } : {}, sec), b.cid);
      if (b.cid) cids[b.cid] = rec;
      return done(st.recording ? 201 : 200, Object.assign({ section: rec }, st.recording ? {} : { held: true }));
    }
    if (method === "POST" && /\/question$/.test(path)) return questionCall(body || {});
    const m = /\/(?:note\/([^/?]+)\/(react)|note\/([^/?]+)|(note)|(message)|records)(?:\?after=(\d+))?$/.exec(path);
    body = body || {};
    if (!m) return done(404, { error: "Not found." });
    if (method === "GET") { const after = +m[6] || 0; return done(200, { records: records.filter((r) => r.seq > after && (r.kind === "note" || r.kind === "section" || (r.from && r.from.id === ME.id) || r.to === ME.id)), last: recSeq }); }
    if (body.cid && cids[body.cid]) return done(200, { record: cids[body.cid] });
    let rec;
    if (m[2]) {
      const n = byId(m[1]); if (!n) return done(404, { error: "That feedback is gone." });
      if (["+1", "done", "on-it", "important"].indexOf(body.reaction) < 0) return done(400, { error: "That reaction is not one of the four." });
      const r = Object.assign({}, n.reactions || {}), cur = (r[body.reaction] || []).filter((p) => p.id !== ME.id);
      r[body.reaction] = body.on ? cur.concat([{ id: ME.id, name: ME.name }]) : cur; if (!r[body.reaction].length) delete r[body.reaction];
      rec = emit(Object.assign({}, n, { reactions: r }), body.cid);
    } else if (m[4]) {
      const t = String(body.text || "").trim(); if (!t || t.length > 2000) return done(400, { error: "Feedback is 1 to 2000 characters." });
      rec = emit({ kind: "note", id: "n" + now() + (++seq), by: ME, text: t, at: now(), take: takeSec(), editedAt: null, deleted: false }, body.cid);
    } else if (m[3]) {
      const n = byId(m[3]); if (!n) return done(404, { error: "That feedback is gone." });
      if (n.by.id !== ME.id) return done(403, { error: "Only the author or the host can change this feedback." });
      rec = emit(Object.assign({}, n, typeof body.deleted === "boolean" ? { deleted: body.deleted } : { text: String(body.text || "").trim(), editedAt: now() }), body.cid);
    } else {
      if (!PEERS[body.to]) return done(404, { error: "That person is not in the session." });
      const t = String(body.text || "").trim(); if (!t || t.length > 1000) return done(400, { error: "A message is 1 to 1000 characters." });
      rec = emit({ kind: "message", id: "d" + now() + (++seq), from: ME, to: body.to, text: t, at: now() }, body.cid);
      const to = body.to;
      setTimeout(() => emit({ kind: "message", id: "d" + now() + (++seq), from: PEER_WHO[to], to: ME.id, text: PEERS[to].replies[dmN++ % PEERS[to].replies.length], at: now() }), 2000 + Math.random() * 2000);
    }
    if (body.cid) cids[body.cid] = rec;
    return done(rec.kind === "note" && m[4] ? 201 : 200, { record: rec });
  }
  const HOST_BY = { id: "host", name: "Meera S", role: "host" };
  const PEER_WHO = { host: MEERA, c2: ARJUN, c3: { id: "c3", name: "Divya N", role: "moderator" } };
  function setMac(on) { macOnline = on; hooks.onMac({ online: on, seenAt: on ? now() : now() - 30000 }); }

  let upN = 0;
  // A file added from the page: the card appears in the Screen row (not on air), its picture the file itself.
  function addSlide(name, url, isPdf) {
    const id = "up" + (++upN);
    uploads[id] = url && !isPdf ? url : uri('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 180">' + BG + DOC + "</svg>");
    st.slideCards.push({ id, title: name.replace(/\.[^.]+$/, ""), onAir: false, thumb: id }); push();
  }

  // The knock arrives 6 s after the Add a presenter sheet opens.
  function onPresenterSheet(open) {
    clearTimeout(knockTimer);
    if (!open) return;
    knockTimer = setTimeout(() => { st.presenter.knock = { id: "k" + now(), label: "Safari on MacBook" }; push(); }, 6000);
  }

  // ?stall=1: after 5 s the pretend stream goes silent (no events, no pings) until the page notices and calls reconnect().
  const STALL = /[?&]stall=1/.test(location.search); let saved = null;
  function stallNow() { if (saved) return; saved = hooks; const q = {}; for (const k of Object.keys(hooks)) q[k] = k === "toast" ? hooks[k] : () => {}; hooks = q; }
  function reconnect() { if (!saved) return; hooks = saved; saved = null; push(); }
  function start(h) {
    hooks = h; st = seed(); if (/[?&]presenters=3/.test(location.search)) threePresenters(st);
    if (STALL) setTimeout(stallNow, 5000);
    setInterval(() => { if (hooks && hooks.onPing) hooks.onPing(); }, 5000);
    hooks.onCohosts([OWNER ? { id: "me", name: "Meera S", label: "Meera S", role: "operator", owner: true, signedIn: true } : { id: "me", name: "Ravi K", label: "Ravi K", role: ROLE, signedIn: true }, { id: "c2", name: "Arjun P", label: "Arjun P", role: "operator" }, { id: "c3", name: "Divya N", label: "Divya N", role: "moderator" }]);
    // ?state= (or #demo&state=): ended, lost, before, between. Default: recording take 1 (live-truth.md).
    { const w = (/[?&#]state=([a-z]+)/.exec(location.search + location.hash) || [])[1] || "";
      const base = { host: "live", ended: false, recording: "on", takeNo: 1, takes: 1, pausedTotalMs: 0, startedAt: now() - 252000, pausedAt: null, now: now() };
      const rooms = { ended: { ended: true, endedBy: "Meera S" }, lost: { host: "lost" }, before: { recording: "off", takeNo: null, takes: 0, startedAt: null }, between: { recording: "off", takeNo: null, takes: 1, startedAt: null } };
      hooks.onRoom(Object.assign(base, rooms[w] || {})); }
    push(); nudge(); hooks.onMac({ online: macOnline, seenAt: now() });
    // The records the server already holds: the earlier notes.
    seedNotes().forEach((n) => { n.kind = "note"; n.deleted = false; n.seq = ++recSeq; records.push(n); hooks.onRecord(n, true); });
    setInterval(audTick, 1000);
    document.addEventListener("keydown", (ev) => { if (ev.altKey && ev.code === "KeyO") setMac(!macOnline); });
    // Arjun writes first, 10 s after the page loads, so an unread badge shows without anyone asking.
    setTimeout(() => emit({ kind: "message", id: "d-first", from: ARJUN, to: "me", text: "Can you put the Agenda slide up once Priya is done?", at: now() }), 10000);
    setInterval(() => {
      const live = st.recording && !st.paused;
      if (ROLE !== "moderator") hooks.onLevels({ microphone: live ? 0.25 + Math.random() * 0.5 : 0.04 + Math.random() * 0.05, macSound: st.macSound ? Math.random() * 0.4 : 0, phoneMic: 0.1 + Math.random() * 0.3 });
    }, 200);
    setInterval(() => push(), 1000 * 20);
    // The Mac refreshes the presenter's thumbnail about every 3 s while it changes: here it always changes.
    setInterval(() => { if (st.presenter.connected && st.presenter.phase === "streaming") { presCard(true); push(); } }, 3000);
  }
  window.CohostDemo = { role: ROLE, call, start, handle, thumb, program, onPresenterSheet, addSlide, reconnect };
})();
