// Greenroom co-host page: the pure decisions (docs/specs/stage-cohost.md C5, C7). No DOM, no sockets, no clock of its own
// (every time is passed in), so they run under node too (server/questions/test/cohost-page.test.js).
"use strict";
(function (root) {
  const Rules = {};

  // ---------- layout and device
  // phone < 640, tablet 640 to 1099 (iPad portrait and landscape), desktop >= 1100.
  Rules.TABLET = 640;
  Rules.BREAKPOINT = 1100;
  // `touch`: the main pointer is a finger (iPad landscape is 1180 to 1194 wide): such a screen stays a tablet up to 1399.
  Rules.TOUCH_TABLET_MAX = 1400;
  Rules.layoutFor = (width, touch) => (width >= Rules.BREAKPOINT ? (touch && width < Rules.TOUCH_TABLET_MAX ? "tablet" : "desktop") : width >= Rules.TABLET ? "tablet" : "phone");
  // "phone" or "desktop", for the line "Joining from your phone". The server decides the label itself from the user agent.
  Rules.deviceKind = (ua, width, touchPoints) => {
    const s = String(ua || "");
    if (/iPhone|iPod|Android.*Mobile|Windows Phone/i.test(s)) return "phone";
    if (/iPad|Android/i.test(s) || ((touchPoints || 0) > 1 && /Macintosh/.test(s))) return width >= Rules.BREAKPOINT ? "desktop" : "phone";
    return "desktop";
  };
  // Demo mode (cohost/demo.js) is for looking at the page on this computer only: localhost or 127.0.0.1, address /cohost/#demo.
  Rules.demoMode = (hostname, hash) => (hostname === "localhost" || hostname === "127.0.0.1") && hash === "#demo";

  // ---------- the session code (the same six digits the audience and presenters use; owner, 2026-12-15) and the name
  Rules.cleanCode = (s) => String(s == null ? "" : s).replace(/[^0-9]/g, "").slice(0, 6);
  Rules.isCode = (s) => /^[0-9]{6}$/.test(String(s || ""));

  // A code arriving in the address is checked with the server (GET /api/questions/code/:code) before the page uses it. `wanted` is the
  // kind this page takes ("team" for Present and Co-host, "audience" for Ask). "" when the code fits; else the short error to show.
  Rules.codeProblem = (wanted, status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (body && body.ended) return "That session has ended. Ask the host for the new code.";
    if (status !== 200 || !body) return "That code is not valid. Check it in Greenroom.";
    if (body.kind === wanted) return "";
    return body.kind === "audience" ? "That code is for asking questions. Use the team code from Greenroom." : "That code is for the team. Use the audience code to ask a question.";
  };
  // The link a presenter's laptop reads from the QR on the co-host's screen: the TEAM code, as the home page and /present/ take it.
  // "" when the code is not six digits.
  Rules.PRESENT_ORIGIN = "https://greenroom.onslate.in";
  // `origin` is the site's address as the page knows it (GreenroomApi.SITE); Slate when omitted.
  Rules.presenterLink = (code, origin) => { const c = Rules.cleanCode(code); return c.length === 6 ? (origin || Rules.PRESENT_ORIGIN) + "/present/#" + c : ""; };
  Rules.groupCode = (s) => { const c = Rules.cleanCode(s); return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c; };
  Rules.cleanName = (s) => String(s || "").replace(/[\u0000-\u001F\u007F]/g, " ").replace(/\s+/g, " ").trim().slice(0, 40);

  // ---------- reconnect backoff: 1 s, 2 s, 4 s ... 15 s, with a little spread so three pages do not retry together
  Rules.backoff = (attempt, rand) => {
    const base = Math.min(15000, 1000 * Math.pow(2, Math.max(0, attempt)));
    return Math.round(base * (0.85 + 0.3 * (rand === undefined ? 0.5 : rand)));
  };

  // ---------- why a stream ended (bye) and what an HTTP failure means
  Rules.byeMessage = (reason) => {
    if (reason === "rotated") return { title: "The host made a new code", text: "The old code stopped working. Ask the host for the new one and join again.", retry: false };
    if (reason === "removed") return { title: "You were removed", text: "The host took you off the co-host list.", retry: false };
    if (reason === "closed") return { title: "The session ended", text: "The host closed this session. Nothing more to do here.", retry: false };
    return { title: "Disconnected", text: "The host ended your connection.", retry: false };
  };
  // After a failed call: "ended" (404, stop and say so), "gone" (403, the token no longer works) or "retry".
  // A server restart drops the room (docs/specs/stage-cohost.md): the page knocks again with the same code every 3 s for up to 90 s
  // while the Mac makes the room again, then says the session ended.
  Rules.vanishGraceMs = 90000;
  Rules.vanishRetryMs = 3000;
  Rules.vanishedStillWaiting = (until, now) => until > 0 && now < until;
  Rules.failKind =(status) => (status === 404 ? "ended" : status === 403 ? "gone" : "retry");

  // ---------- the clock: the Mac's, via an offset taken when each snapshot arrives
  Rules.clockOffset = (macNow, localNow) => (Number.isFinite(macNow) ? macNow - localNow : 0);
  // Elapsed recording time in ms, or null when there is no take. Frozen at pausedAt while paused.
  Rules.recordMs = (st, offset, localNow) => {
    if (!st || st.takeStartedAt == null) return null;
    const now = st.pausedAt != null ? st.pausedAt : localNow + offset;
    return Math.max(0, now - st.takeStartedAt - (st.pausedTotalMs || 0));
  };
  Rules.formatClock = (ms) => {
    if (ms == null) return "0:00";
    const s = Math.floor(ms / 1000), h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
    const two = (n) => (n < 10 ? "0" : "") + n;
    return h > 0 ? h + ":" + two(m) + ":" + two(r) : m + ":" + two(r);
  };
  // Seconds left on the Mac's "Are you sure?" (it cancels itself after timeoutSec).
  Rules.askLeft = (ask, offset, localNow) => {
    if (!ask || ask.startedAt == null || !ask.timeoutSec) return null;
    return Math.max(0, Math.ceil((ask.startedAt + ask.timeoutSec * 1000 - (localNow + offset)) / 1000));
  };
  // The draining fill on a confirm button: where it starts (percent of full, from what is LEFT so a redraw never restarts it)
  // and how long it takes to reach empty. endsAt and now are on the same clock (the caller adds the Mac's offset to a Mac time).
  Rules.drain = (endsAt, totalMs, now) => {
    if (endsAt == null || !(totalMs > 0)) return null;
    const left = Math.min(totalMs, Math.max(0, endsAt - now));
    return { from: Math.round((left / totalMs) * 1000) / 10, ms: Math.round(left) };
  };
  Rules.askDrain = (ask, offset, localNow) => (!ask || ask.startedAt == null || !ask.timeoutSec ? null
    : Rules.drain(ask.startedAt + ask.timeoutSec * 1000, ask.timeoutSec * 1000, localNow + offset));
  // "updated 3s ago" for the program still.
  Rules.agoText = (updatedAt, now) => {
    if (!updatedAt) return "No picture yet";
    const s = Math.max(0, Math.round((now - updatedAt) / 1000));
    if (s < 2) return "Updated just now";
    if (s < 90) return "Updated " + s + "s ago";
    return "Updated " + Math.round(s / 60) + " min ago";
  };

  // ---------- actions (C7.4)
  // Builds {id, rev, type, ...args}. `uid` is a string the caller makes unique (A-Za-z0-9_.:-, up to 64).
  Rules.makeAction = (type, args, rev, uid) => {
    const a = Object.assign({}, args || {});
    delete a.id; delete a.rev; delete a.type;
    return Object.assign({ id: String(uid).replace(/[^A-Za-z0-9_.:-]/g, "").slice(0, 64), rev: Number.isInteger(rev) ? rev : 0, type }, a);
  };
  // Two presses of the same control are one pending thing: the key names the control.
  Rules.actionKey = (type, args) => {
    const a = args || {};
    const parts = [type, a.action, a.cameraId, a.preset, a.slideId, a.questionId, a.knockId, a.micId, a.on !== undefined ? String(a.on) : undefined, a.to !== undefined ? String(a.to) : undefined, a.minutes !== undefined ? String(a.minutes) : undefined];
    return parts.filter((x) => x !== undefined && x !== "").join(":");
  };
  Rules.NOTE_MAX = 2000;
  Rules.noteOk = (text) => { const t = String(text || "").trim(); return t.length >= 1 && t.length <= Rules.NOTE_MAX; };
  Rules.REPLY_MAX = 500;
  Rules.replyOk = (text) => String(text || "").trim().length <= Rules.REPLY_MAX;   // empty takes the reply back
  Rules.QUESTION_MAX = 280;   // the audience limit
  // An edit of a question's words is cleaned like a new one (trim, collapse whitespace); null when it is empty or too long.
  Rules.cleanQuestion = (text) => String(text == null ? "" : text).replace(/\s+/g, " ").trim();
  Rules.editedText = (text) => { const t = Rules.cleanQuestion(text); return t.length >= 1 && t.length <= Rules.QUESTION_MAX ? t : null; };
  Rules.questionOk = (text) => { const t = String(text || "").trim(); return t.length >= 1 && t.length <= Rules.QUESTION_MAX; };
  Rules.ACK_TIMEOUT_MS = 20000;
  // What to say when the Mac did not answer in time or the server refused.
  Rules.failText = (status, serverError) => {
    if (serverError) return String(serverError);
    if (status === 429) return "Slow down a little, then try again.";
    if (status === 403) return "You are no longer a co-host here.";
    if (status === 404) return "The session ended.";
    return "That did not go through. Check your connection and try again.";
  };

  // ---------- uploads (C7.6)
  Rules.CHUNK_BYTES = 262144;
  Rules.MAX_UPLOAD_BYTES = 25 * 1024 * 1024;
  const IMG_EXT = { jpg: "image/jpeg", jpeg: "image/jpeg", png: "image/png", gif: "image/gif", webp: "image/webp", heic: "image/heic", heif: "image/heif", pdf: "application/pdf" };
  const MIME_OK = ["image/jpeg", "image/png", "image/gif", "image/webp", "image/heic", "image/heif", "application/pdf"];
  Rules.uploadMime = (name, type) => {
    const t = String(type || "").toLowerCase();
    if (MIME_OK.indexOf(t) >= 0) return t;
    const m = /\.([A-Za-z0-9]+)$/.exec(String(name || ""));
    return (m && IMG_EXT[m[1].toLowerCase()]) || null;
  };
  // null when the file may go, else the words to show.
  Rules.uploadProblem = (file) => {
    if (!file || !file.size) return "That file is empty.";
    if (file.size > Rules.MAX_UPLOAD_BYTES) return "That file is bigger than 25 MB.";
    if (!Rules.uploadMime(file.name, file.type)) return "Use an image or a PDF.";
    return null;
  };
  // [{n, start, end}] covering [0, size): every chunk but the last is exactly CHUNK_BYTES.
  Rules.chunkPlan = (size, chunkBytes) => {
    const cb = chunkBytes || Rules.CHUNK_BYTES, out = [];
    for (let n = 0, s = 0; s < size; n++, s += cb) out.push({ n, start: s, end: Math.min(size, s + cb) });
    return out;
  };
  Rules.uploadPercent = (done, total) => (total > 0 ? Math.min(100, Math.floor((done / total) * 100)) : 0);

  // ---------- dropping or picking files: what each one is, and the order they go
  // files: [{name, size, type}] in the order given -> [{name, size, type, kind: "image" | "pdf", problem: string | null}]. A problem file stays in the list
  // (marked) and is never sent.
  Rules.dropPlan = (files) => (files || []).map((f) => {
    const mime = Rules.uploadMime(f && f.name, f && f.type);
    return { name: String((f && f.name) || "file"), size: (f && f.size) || 0, type: mime || String((f && f.type) || ""), kind: mime === "application/pdf" ? "pdf" : "image", problem: Rules.uploadProblem(f) };
  });
  Rules.fileSize = (n) => (n < 1024 ? n + " B" : n < 1048576 ? Math.round(n / 1024) + " KB" : (Math.round((n / 1048576) * 10) / 10) + " MB");
  // The next item to send: the first still "ready" (statuses: ready, rejected, sending, adding, done, failed, cancelled).
  Rules.queueNext = (items) => (items || []).findIndex((i) => i.status === "ready");
  Rules.addedText = (n) => "Added " + n + " slide" + (n === 1 ? "" : "s") + " to Screen";
  Rules.recvSummary = (items) => {
    const c = (st) => (items || []).filter((i) => i.status === st).length;
    const added = c("done"), failed = c("failed"), busy = c("sending") + c("adding"), waiting = c("ready");
    return { added, failed, busy, waiting, finished: busy === 0 && waiting === 0 };
  };
  // ---------- pasting images (keyboard paste, the Paste image button, the paste target)
  // list: [{kind?, type}] (DataTransferItems, files or clipboard item types) -> the indexes that are images. Only image/* counts; text, html and the rest are left alone.
  Rules.pickImages = (list) => { const out = []; (list || []).forEach((x, i) => { if (x && (x.kind == null || x.kind === "file") && /^image\//i.test(String(x.type || ""))) out.push(i); }); return out; };
  const PASTE_EXT = { "image/png": "png", "image/jpeg": "jpg", "image/jpg": "jpg", "image/gif": "gif", "image/webp": "webp", "image/heic": "heic", "image/heif": "heif" };
  // "Pasted image 3.png": n is 1-based; the type is kept (an unknown image type falls back to png).
  Rules.pasteName = (type, n) => "Pasted image " + n + "." + (PASTE_EXT[String(type || "").toLowerCase()] || "png");
  Rules.PASTE_NONE = "Nothing to paste. Copy an image first.";
  // After the clipboard was read: what to do. count = images found; failed = the read was refused or is missing.
  Rules.pasteOutcome = (count, failed) => (count > 0 ? "add" : failed ? "target" : "none");
  // While a file is dragged over the page only its type is known: { count, ok, text } for the overlay.
  Rules.dragVerdict = (types) => {
    const list = types || [], okN = list.filter((t) => !t || MIME_OK.indexOf(String(t).toLowerCase()) >= 0).length;
    const kind = list.length === 1 ? (/pdf/i.test(list[0]) ? "PDF" : list[0] ? "image" : "file") : list.length + " files";
    return okN ? { count: list.length, ok: true, text: "Drop to add to Screen", sub: kind } : { count: list.length, ok: false, text: "Only images and PDFs can go on Screen", sub: kind };
  };

  // ---------- the snapshot, as the page shows it (C7.5)
  const pres = (st) => st.presenter || {};
  // Everything a button needs: its words and whether it may be pressed. Disabled mirrors the snapshot.
  Rules.controls = (st) => {
    if (!st) return null;
    const p = pres(st);
    const idle = !st.countingDown && !st.saving && !st.takeBusy;
    const ask = st.endAsk || null;
    const slide = p.slide || null;
    return {
      mode: st.recording ? "recording" : st.countingDown ? "counting" : st.saving ? "saving" : "idle",
      recordEnabled: !st.recording && idle,
      recordHelp: st.recordHelp || "",
      pauseLabel: st.paused ? "Resume" : "Pause",
      pauseHelp: st.pauseHelp || "",
      pauseEnabled: !!st.recording && !st.takeBusy && !st.saving,
      stopEnabled: !!st.recording && !st.saving,
      endHelp: st.endHelp || "",
      ask,
      // Only the host ends the session (owner, 2026-12-16): a co-host sees the host's end ask, with no button to confirm it.
      askConfirmType: ask && ask.kind !== "endSession" ? "stopRecording" : null,
      prevEnabled: !!slide && p.prevTarget != null,
      nextEnabled: !!slide && p.nextTarget != null,
      stopPresentingEnabled: p.phase === "slides" || p.phase === "streaming",
      removePresenterEnabled: !!p.connected,
      usePresentationEnabled: p.phase === "slides" || p.phase === "streaming",
      knock: p.knock || null,
      slideText: slide ? "Slide " + slide.current + " of " + slide.count : "",
      projector: st.projector || null,
      projectorEnabled: !!(st.projector && st.projector.enabled),
    };
  };

  // What the Questions card shows (owner, 2026-12-16; the Mac's QuestionsRules.listView): only while everyone sees all
  // questions can people vote, so only then are there a Top / New switch and vote counts. Off: newest first, no votes.
  Rules.questionView = (everyoneSees, mode) => everyoneSees
    ? { showsSwitch: true, mode: mode === "new" ? "new" : "top", showsVotes: true }
    : { showsSwitch: false, mode: "new", showsVotes: false };
  // Notes need a take that is open, rolling or paused (the Mac's NotesRules.block). The reason, or null.
  Rules.NOTES_BLOCK = "Start recording to add notes.";
  Rules.notesBlock = (st) => (st && st.recording && !st.saving ? null : Rules.NOTES_BLOCK);

  // ---------- Clip (owner, 2026-12-17; the Mac's ClipRules): save the last 1, 2 or 5 minutes. Recording: marked now and cut after the
  // session (it shows in Recordings). Not recording: cut from the Mac's clip buffer. The Mac says whether it can, and why not.
  Rules.CLIP_MINUTES = [1, 2, 5];
  Rules.CLIP_SUB = "Save the last few minutes";
  Rules.CLIP_OLD_MAC = "Update Greenroom on the Mac to clip from here.";
  Rules.clipButtons = () => Rules.CLIP_MINUTES.map((minutes) => ({ minutes, label: "Last " + minutes + " min" }));
  Rules.clipOk = (minutes) => Rules.CLIP_MINUTES.indexOf(minutes) >= 0;
  // The snapshot's `clip: {available, reason}`. A Mac from before Clip sends none: say so instead of offering a button that fails.
  Rules.clipState = (st) => {
    const c = st && st.clip;
    if (!c || typeof c.available !== "boolean") return { available: false, reason: Rules.CLIP_OLD_MAC };
    return c.available ? { available: true, reason: "" } : { available: false, reason: String(c.reason || "Clipping isn\u2019t available right now.") };
  };
  // What the toast says once the Mac answered a clip: its own sentence (the ack's `message`), else a fixed line.
  Rules.CLIP_DONE = "Clipped. It\u2019s in Recordings after the session.";
  Rules.clipDone = (ack) => (ack && typeof ack.message === "string" && ack.message ? ack.message : Rules.CLIP_DONE);

  // ---------- the Questions card (docs/specs/stage-questions.md Q1 and Q4): the same rules as the Mac's QuestionsCardRules.
  // Open = new + shown, Answered = answered, deleted ("hidden") is neither. The one on screen is its own row on top of Open.
  Rules.QUESTION_LONG = 120;     // more than this many characters: clamp to 3 lines, a click shows all
  Rules.UNDO_MS = 5000;          // Undo after a delete
  const stamp = (q) => String(q.created || "");
  const newer = (a, b) => (stamp(a) !== stamp(b) ? (stamp(a) < stamp(b) ? 1 : -1) : (a.id < b.id ? 1 : a.id > b.id ? -1 : 0));
  Rules.upFor = (sinceMs, nowMs) => {
    const s = Math.max(0, (nowMs - sinceMs) / 1000);
    return s < 60 ? "just now" : s < 3600 ? Math.floor(s / 60) + " min" : Math.floor(s / 3600) + " h";
  };
  Rules.ago = (createdIso, nowMs) => {
    const t = Date.parse(createdIso);
    if (!Number.isFinite(t)) return "";
    const s = Math.max(0, (nowMs - t) / 1000);
    return s < 60 ? "just now" : s < 3600 ? Math.floor(s / 60) + " min ago" : s < 86400 ? Math.floor(s / 3600) + " h ago" : Math.floor(s / 86400) + " d ago";
  };
  // "Answered 12:48" in recording time when a take ran, else the time of day, else just "Answered".
  Rules.answeredLabel = (q, opts) => {
    if (q.answeredTake != null) return "Answered " + Rules.formatClock(q.answeredTake * 1000);
    if (q.answeredAt != null) {
      const o = opts || {};
      return "Answered " + new Date(q.answeredAt).toLocaleTimeString(o.locale, { hour: "numeric", minute: "2-digit", timeZone: o.timeZone });
    }
    return "Answered";
  };
  // st: the snapshot (questions, everyoneSees). mode: the person's last "top" / "new". nowMs: the Mac's clock.
  Rules.questionCard = (st, mode, nowMs, opts) => {
    const view = Rules.questionView(!!st.everyoneSees, mode);
    const live = ((st && st.questions) || []).filter((q) => q.status !== "hidden");
    const shownList = live.filter((q) => q.status === "shown");
    const on = shownList.sort(newer)[0] || null;
    const btn = (kind, title, extra) => Object.assign({ kind, title }, extra);
    const act = (action, title, prominent) => btn("action", title, { action, prominent: !!prominent });
    const votes = (q) => (view.showsVotes ? (q.votes || 0) + " vote" + (q.votes === 1 ? "" : "s") : "");
    const row = (q, buttons, menu, line) => ({
      id: q.id, text: q.text, isLong: String(q.text || "").length > Rules.QUESTION_LONG,
      meta: line.filter(Boolean).join(" \u00B7 "), reply: q.reply || "", buttons, menu,
    });
    const onScreen = on ? row(on, [act("answered", "Answered", true), act("hide", "Hide"), btn("edit", "Edit")], [],
      [on.name || "", votes(on), on.shownAt != null ? "up " + Rules.upFor(on.shownAt, nowMs) : ""]) : null;
    const open = live.filter((q) => (q.status === "new" || q.status === "shown") && !(on && q.id === on.id))
      .sort((a, b) => (view.mode === "top" && (a.votes || 0) !== (b.votes || 0) ? (b.votes || 0) - (a.votes || 0) : newer(a, b)))
      .map((q) => row(q, [act("show", "Show", true), btn("reply", q.reply ? "Edit reply" : "Reply"), btn("edit", "Edit")], [act("answered", "Mark answered"), act("remove", "Delete")],
        [q.name || "", votes(q), Rules.ago(q.created, nowMs)]));
    const answered = live.filter((q) => q.status === "answered")
      .sort((a, b) => {
        const x = a.answeredAt, y = b.answeredAt;
        if (x != null && y != null && x !== y) return y - x;
        if (x != null && y == null) return -1;
        if (x == null && y != null) return 1;
        return newer(a, b);
      })
      .map((q) => row(q, [], [btn("edit", "Edit"), act("reopen", "Reopen"), act("show", "Show again"), act("remove", "Delete")], [q.name || "", Rules.answeredLabel(q, opts)]));
    return {
      openCount: open.length + (onScreen ? 1 : 0), answeredCount: answered.length, onScreen, open, answered,
      showsSwitch: view.showsSwitch, mode: view.mode, showsVotes: view.showsVotes,
    };
  };
  Rules.questionEmpty = (pile, total) => (total === 0 ? "No questions yet." : pile === "open" ? "No open questions." : "Nothing answered yet.");

  // ---------- the phone and tablet quick controls: the tiles under the program picture (the data, not the markup)
  // -> { step: null (kept for callers), tiles: [{id, title, sub, on, enabled, act, args, local, kind}] }. `on` is a switch that is on (the tile
  // shows filled); kind "action" is a press with no state.
  Rules.tiles = (st) => {
    const c = Rules.controls(st);
    if (!c) return { step: null, tiles: [] };
    const p = pres(st), pj = c.projector, tiles = [];
    if (pj) tiles.push({ id: "projector", title: pj.title || "Projector", sub: pj.lit ? "On" : "Off", on: !!pj.lit, enabled: c.projectorEnabled, act: "toggleProjector", args: {}, help: pj.help || "" });
    tiles.push({ id: "joincard", title: "Join card", sub: st.showJoinCard ? "On" : "Off", on: !!st.showJoinCard, enabled: true, act: "setJoinCard", args: { on: !st.showJoinCard } });
    if (st.shownQuestion) tiles.push({ id: "clear", title: "Clear question", sub: String(st.shownQuestion.text || "").slice(0, 40), on: false, enabled: true, act: "clearQuestion", args: {}, kind: "action" });
    const block = Rules.notesBlock(st);
    tiles.push({ id: "note", title: "Note", sub: block ? "Needs a recording" : "Write a note", on: false, enabled: true, local: "noteSheet", kind: "action" });
    const clip = Rules.clipState(st);
    tiles.push({ id: "clip", title: "Clip", sub: clip.available ? Rules.CLIP_SUB : clip.reason, help: clip.reason || "", on: false, enabled: clip.available, local: "clipSheet", kind: "action" });
    tiles.push({ id: "addslide", title: "Add slide", sub: "Photo, PDF or paste", on: false, enabled: true, local: "addSlide", kind: "action" });
    tiles.push({ id: "presenter", title: "Add a presenter", sub: "Show a QR code", on: false, enabled: true, local: "addPresenter", kind: "action" });
    // No slide steppers here: presenting is screen share on the room screen only, so there are no slides to step.
    const step = null;
    return { step, tiles };
  };
  // The presenter's card in the Screen row and the "Room screen will show" preview: the Mac's live thumbnail when it sent one (`thumb` and
  // a `thumbRev` that bumps with each new picture), else a labelled placeholder that says why there is no picture.
  Rules.PRES_NONE = "No presenter yet";
  Rules.PRES_WAITING = "Waiting for the picture";
  Rules.presenterThumb = (st, card) => {
    const p = pres(st), c = card || ((st && st.slideCards) || []).find((x) => x.isPresenter) || {};
    if (c.thumb) return { has: true, key: c.thumb, rev: c.thumbRev || 0, label: "" };
    return { has: false, key: "", rev: 0, label: p.connected ? Rules.PRES_WAITING : Rules.PRES_NONE };
  };
  // A change of what the open "Change the screen?" dialog must redraw: "" when the picture is the same.
  Rules.presenterThumbSig = (th) => (th.has ? th.key + "@" + th.rev : "none:" + th.label);

  // The presenter in a few words, for the phone's top strip.
  Rules.presenterWords = (st) => {
    const p = (st && st.presenter) || {};
    if (p.knock && !p.connected) return (String(p.knock.label || "").trim() || "Someone") + " wants to present";
    if (!p.connected || p.phase === "waiting" || p.phase === "stopped" || p.phase === "disconnected") return "Waiting for a presenter";
    const name = String(p.text || "").split(" \u00B7 ")[0].trim();
    return (name ? name + " \u00B7 " : "") + "on the room screen";
  };
  // The phone strip's short form: the presenter's name and a state for the dot ("live", "knock", "none").
  Rules.presenterShort = (st) => {
    const p = (st && st.presenter) || {};
    if (p.knock && !p.connected) return { text: (String(p.knock.label || "").trim() || "Someone") + " is knocking", state: "knock" };
    if (!p.connected || p.phase === "waiting" || p.phase === "stopped" || p.phase === "disconnected") return { text: "No presenter", state: "none" };
    return { text: String(p.text || "").split(" \u00B7 ")[0].trim() || "Presenter", state: "live" };
  };
  // The one line the strip shows for the recording: { on, paused, text } (text is "Not recording" or the word before the clock).
  Rules.recordWords = (st) => (!st || !st.recording ? { on: false, paused: false, text: st && (st.countingDown || st.saving) ? (st.countingDown ? "Starting\u2026" : "Saving\u2026") : "Not recording" } : { on: true, paused: !!st.paused, text: st.paused ? "Paused" : "Recording" });

  // ---------- the desktop keyboard (the Questions workspace): the key -> what it means; the page applies it to the selected question.
  Rules.KEYS = { ArrowDown: "next", j: "next", ArrowUp: "prev", k: "prev", Enter: "toggleShow", s: "toggleShow", e: "edit", r: "reply", a: "answered", Escape: "cancel", "?": "help", n: "add", "/": "add" };
  Rules.keyAction = (key, mods) => {
    if (mods && (mods.meta || mods.ctrl || mods.alt)) return null;
    const k = String(key == null ? "" : key);
    return Rules.KEYS[k] || (k.length === 1 ? Rules.KEYS[k.toLowerCase()] : null) || null;
  };
  Rules.KEY_HELP = [["\u2191 \u2193  or  J K", "Move between questions"], ["Enter  or  S", "Show on screen (Hide the one that is up)"], ["E", "Edit the words"], ["R", "Reply"], ["A", "Mark answered"], ["N  or  /", "Add a question"], ["Esc", "Cancel"], ["?", "This list"]];
  // The selection after a move of `delta` (+1 / -1) among `ids`: stays inside the list; with nothing selected, down picks the first and up the last.
  Rules.moveSel = (ids, cur, delta) => {
    if (!ids || !ids.length) return null;
    const i = ids.indexOf(cur);
    if (i < 0) return delta > 0 ? ids[0] : ids[ids.length - 1];
    return ids[Math.max(0, Math.min(ids.length - 1, i + delta))];
  };

  // ---------- hold-to-confirm: ONE state machine for every delicate action (Stop recording, Remove presenter, Start fresh, a new Layout or
  // Screen). Pure: the caller passes the clock. phases: idle -> holding -> done; a release too soon goes "early" (says "Keep holding" for a
  // moment) and back to idle; the second deliberate way for screen readers and switch control is press once (armed, 3 s) then press again.
  Rules.HOLD_MS = { switch: 800, danger: 1000 };
  Rules.PRESS_AGAIN_MS = 3000;
  Rules.EARLY_MS = 1200;
  Rules.holdIdle = () => ({ phase: "idle" });
  Rules.holdStart = (st, now, ms, via) => (st && (st.phase === "idle" || st.phase === "early") ? { phase: "holding", at: now, ms, via: via || "pointer" } : st);
  Rules.holdProgress = (st, now) => (!st ? 0 : st.phase === "done" ? 1 : st.phase === "holding" ? Math.max(0, Math.min(1, (now - st.at) / st.ms)) : 0);
  // The clock moved on: holding that reached its time is done; early and armed fall back to idle when their moment passes.
  Rules.holdTick = (st, now) => {
    if (!st) return Rules.holdIdle();
    if (st.phase === "holding" && now - st.at >= st.ms) return { phase: "done", at: now, via: st.via };
    if (st.phase === "early" && now - st.at >= Rules.EARLY_MS) return Rules.holdIdle();
    if (st.phase === "armed" && now - st.at >= Rules.PRESS_AGAIN_MS) return Rules.holdIdle();
    return st;
  };
  Rules.holdCancel = (st, now) => (st && st.phase === "holding" ? { phase: "early", at: now } : st);
  // Keyboard: Space or Enter held down is a hold; letting go early cancels; auto-repeat does nothing.
  Rules.holdKeyDown = (st, now, ms, repeat) => (repeat ? st : Rules.holdStart(st, now, ms, "key"));
  Rules.holdKeyUp = (st, now) => Rules.holdCancel(st, now);
  // The second path: a plain press (what a screen reader's or switch's activation gives) arms the button; a second one inside 3 s completes it.
  Rules.pressOnce = (st, now) => {
    const t = Rules.holdTick(st, now);
    if (t.phase === "armed") return { phase: "done", at: now, via: "press" };
    if (t.phase === "done" || t.phase === "holding") return t;
    return { phase: "armed", at: now };
  };
  // The button's words. `verb` is "switch", "stop", ...; reduced: a text countdown replaces the sweep.
  Rules.holdLabel = (st, now, verb, doneText, reduced) => {
    const p = st || Rules.holdIdle();
    if (p.phase === "done") return doneText || "Done";
    if (p.phase === "early") return "Keep holding";
    if (p.phase === "armed") return "Press again to " + verb;
    if (p.phase === "holding") { const left = Math.max(0, Math.ceil((p.ms - (now - p.at)) / 100) / 10); return reduced ? "Keep holding\u2026 " + left.toFixed(1) + " s" : "Keep holding\u2026"; }
    return "Hold to " + verb;
  };
  // Milestones worth announcing to a screen reader: "start", "half", "done", "cancel", "armed"; null when nothing new.
  Rules.holdAnnounce = (prev, next) => {
    const a = (prev && prev.phase) || "idle", b = (next && next.phase) || "idle";
    if (a === b) return null;
    return b === "holding" ? "start" : b === "done" ? "done" : b === "early" ? "cancel" : b === "armed" ? "armed" : null;
  };

  // The newest snapshot wins; each one is complete, so a gap or a rev that goes backwards just replaces it.
  Rules.takeState = (current, rev, state) => (!current || !Number.isInteger(rev) || rev !== current.rev ? { rev, state } : current);

  Rules.who = (cohosts) => (cohosts || []).map((c) => c.label || c.name).join(", ");

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.CohostRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
