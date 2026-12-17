// Demo mode for the co-host page: ONLY on localhost / 127.0.0.1 at /cohost/#demo (cohost.js checks R.demoMode before loading this file),
// so production never runs it. A pretend Mac: it feeds a realistic snapshot, answers every action locally so the page reacts, and sends
// a knock 6 s after the Add a presenter sheet opens. No network, no join, no knock of its own.
"use strict";
(function () {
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
  function seed() {
    return {
      sessionName: "Intro to Rust, Evening Class", macNow: now(), recording: false, paused: false, countingDown: false, saving: false, takeBusy: false,
      takeStartedAt: null, pausedAt: null, pausedTotalMs: 0, endAsk: null, recordHelp: "", pauseHelp: "", endHelp: "",
      projector: { title: "Projector", compactTitle: "Projector on", lit: false, enabled: true, help: "" },
      showJoinCard: false, everyoneSees: true, questionsLink: ((window.GreenroomApi && window.GreenroomApi.SITE) || "https://greenroom.onslate.in") + "/ask/#483920",
      notesSaved: 0, noteStamp: "", clip: { available: true, reason: null }, cameraNote: "", questionsNote: "", questionsProblem: "",
      presenter: { phase: "streaming", text: "Priya’s MacBook · Presenting on the room screen", tone: "live", code: null, slide: null, prevTarget: null, nextTarget: null, knock: null, inRecording: false, tile: "", connected: true, stats: null },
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
  function presCard(on) { const c = st.slideCards.find((x) => x.isPresenter); if (!c) return; if (on) { c.thumb = "presenter"; c.thumbRev = (c.thumbRev || 0) + 1; } else { c.thumb = null; c.thumbRev = 0; } }
  function push() { st.macNow = now(); hooks.onState(++rev, JSON.parse(JSON.stringify(st))); }
  function nudge() { hooks.onPreview(++previewN); }
  const q = (id) => st.questions.find((x) => x.id === id);

  // ---------- an action from the page: do it on the fake state, then acknowledge it like the Mac would
  function handle(id, type, a) {
    let ok = true, error = "", message = "";
    const p = st.presenter;
    switch (type) {
      case "record": st.recording = true; st.paused = false; st.takeStartedAt = now(); st.pausedAt = null; st.pausedTotalMs = 0; break;
      case "togglePause":
        if (st.paused) { st.pausedTotalMs += now() - st.pausedAt; st.pausedAt = null; st.paused = false; } else { st.paused = true; st.pausedAt = now(); }
        break;
      case "stopRecording":
        if (st.endAsk) { st.endAsk = null; clearTimeout(askTimer); st.recording = false; st.paused = false; st.takeStartedAt = null; }
        else { st.endAsk = { kind: "stopRecording", title: "Stop recording?", detail: "It saves what you have so far.", keep: "Keep going", confirm: "Stop", startedAt: now(), timeoutSec: 8 }; askTimer = setTimeout(() => { st.endAsk = null; push(); }, 8000); }
        break;
      case "keepRecording": st.endAsk = null; clearTimeout(askTimer); break;
      case "toggleProjector": st.projector.lit = !st.projector.lit; break;
      case "setJoinCard": st.showJoinCard = !!a.on; break;
      case "clearQuestion": { const s = st.questions.find((x) => x.status === "shown"); if (s) s.status = "new"; st.shownQuestion = null; nudge(); break; }
      case "note": st.notesSaved++; st.noteStamp = new Date().toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }); break;
      case "clip": message = "Clipped the last " + a.minutes + " min. " + (st.recording ? "It\u2019s in Recordings after the session." : "It\u2019s saved with this session."); break;
      case "pickLayout": st.layoutCards.forEach((c) => { c.selected = c.id === a.preset; }); nudge(); break;
      case "pickSlide": st.slideCards.forEach((c) => { c.onAir = c.id === a.slideId; }); nudge(); break;
      case "removeSlide": st.slideCards = st.slideCards.filter((c) => c.id !== a.slideId); break;
      case "allowKnock": p.knock = null; presCard(true); p.connected = true; p.phase = "streaming"; p.text = "Safari on MacBook · Presenting on the room screen"; p.tone = "live"; break;
      case "declineKnock": p.knock = null; break;
      case "stopPresenting": presCard(false); p.phase = "stopped"; p.text = "Presenter stopped"; p.tone = "quiet"; p.inRecording = false; break;
      case "removePresenter": presCard(false); p.connected = false; p.phase = "waiting"; p.text = "No presenter"; p.tone = "quiet"; p.slide = null; p.prevTarget = p.nextTarget = null; p.inRecording = false; break;
      case "usePresentation": p.inRecording = true; break;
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
    setTimeout(() => hooks.onAck({ id, seq: ++seq, ok, error, message }), 220);
  }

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

  function start(h) {
    hooks = h; st = seed();
    hooks.onCohosts([{ id: "me", name: "Ravi K", label: "Ravi K" }, { id: "c2", name: "Meera S", label: "Meera S" }]);
    push(); nudge();
    setInterval(() => {
      const live = st.recording && !st.paused;
      hooks.onLevels({ microphone: live ? 0.25 + Math.random() * 0.5 : 0.04 + Math.random() * 0.05, macSound: st.macSound ? Math.random() * 0.4 : 0, phoneMic: 0.1 + Math.random() * 0.3 });
    }, 200);
    setInterval(() => push(), 1000 * 20);
    // The Mac refreshes the presenter's thumbnail about every 3 s while it changes: here it always changes.
    setInterval(() => { if (st.presenter.connected && st.presenter.phase === "streaming") { presCard(true); push(); } }, 3000);
  }
  window.CohostDemo = { start, handle, thumb, program, onPresenterSheet, addSlide };
})();
