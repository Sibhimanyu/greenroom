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
  // The crew page's shell (docs/specs/stage-cohost.md C5): "phone" (<= 760 wide, or a phone turned on its side: <= 500 tall and <= 950 wide: tab bar),
  // "tablet" (<= 1200: the sidebar folds to an icon rail) and "desktop" (the full sidebar). The two interfaces differ by role, not by device.
  Rules.shellFor = (w, h) => (w <= 760 || (h != null && h <= 500 && w <= 950) ? "phone" : w <= 1200 ? "tablet" : "desktop");
  // The sidebar's pages and the phone's tab bar, per role. An operator opens on Stage; a moderator on Overview (no picture, no recording).
  Rules.homePage = (role) => (role === "moderator" ? "overview" : "stage");
  Rules.navItems = (role) => (role === "moderator"
    ? [{ id: "overview", label: "Overview", icon: "home" }, { id: "questions", label: "Questions", icon: "questions" }, { id: "notes", label: "Feedback", icon: "notes" }, { id: "messages", label: "Messages", icon: "messages" }, { id: "crew", label: "Crew", icon: "crew" }]
    : [{ id: "stage", label: "Stage", icon: "stage" }, { id: "questions", label: "Questions", icon: "questions" }, { id: "notes", label: "Feedback", icon: "notes" }, { id: "messages", label: "Messages", icon: "messages" }, { id: "crew", label: "Crew", icon: "crew" }]);
  Rules.tabItems = (role) => (role === "moderator"
    ? [{ id: "overview", label: "Home", icon: "home" }, { id: "questions", label: "Questions", icon: "questions" }, { id: "notes", label: "Feedback", icon: "notes" }, { id: "messages", label: "Messages", icon: "messages" }, { id: "crew", label: "Crew", icon: "crew" }]
    : [{ id: "stage", label: "Stage", icon: "stage" }, { id: "questions", label: "Questions", icon: "questions" }, { id: "notes", label: "Feedback", icon: "notes" }, { id: "more", label: "More", icon: "more" }]);
  // A page a role may not have falls back to its home (an operator has no Overview, a moderator no Stage); "more" is the phone operator's list.
  Rules.pageFor = (role, page, shell) => {
    const ok = Rules.navItems(role).map((i) => i.id).concat(role !== "moderator" && shell === "phone" ? ["more"] : []);
    return ok.indexOf(page) >= 0 ? page : Rules.homePage(role);
  };
  // Does the floating live preview show: operators only, off the Stage page (which has the picture), never on a phone, unless they hid it.
  Rules.pipShows = (role, page, shell, hidden) => role !== "moderator" && page !== "stage" && shell !== "phone" && !hidden;
  // "phone" or "desktop", for the line "Joining from your phone". The server decides the label itself from the user agent.
  Rules.deviceKind = (ua, width, touchPoints) => {
    const s = String(ua || "");
    if (/iPhone|iPod|Android.*Mobile|Windows Phone/i.test(s)) return "phone";
    if (/iPad|Android/i.test(s) || ((touchPoints || 0) > 1 && /Macintosh/.test(s))) return width >= Rules.BREAKPOINT ? "desktop" : "phone";
    return "desktop";
  };
  // Demo mode (cohost/demo.js) is for looking at the page on this computer only: localhost or 127.0.0.1, address /cohost/#demo.
  Rules.demoMode = (hostname, hash) => (hostname === "localhost" || hostname === "127.0.0.1") && /^#demo(&[A-Za-z0-9=_&-]*)?$/.test(hash || "");

  // ---------- the session code (the same six digits the audience and presenters use; owner, 2026-12-15) and the name
  Rules.cleanCode = (s) => String(s == null ? "" : s).replace(/[^0-9]/g, "").slice(0, 6);
  Rules.isCode = (s) => /^[0-9]{6}$/.test(String(s || ""));

  // A code arriving in the address is checked with the server (GET /api/questions/code/:code) before the page uses it. `wanted` is the
  // kind this page takes ("presenter" for Present, "audience" for Ask; the server's old word "team" counts as "presenter" for one release). "" when the code fits; else the short error to show.
  // (The crew page no longer takes a code; the copy stays because the three pages share one test.)
  Rules.codeProblem = (wanted, status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (body && body.ended) return "That session has ended. Ask the host for the new code.";
    if (status !== 200 || !body) return "That code is not valid. Check it in Greenroom.";
    const kind = body.kind === "team" ? "presenter" : body.kind, want = wanted === "team" ? "presenter" : wanted;
    if (kind === want) return "";
    return kind === "audience" ? "That code is for asking questions. Use the presenter code from Greenroom." : "That code is for presenters. Use the audience code to ask a question.";
  };
  // The crew gate (crew-signin-only.md): the invited items of GET /api/schedule/upcoming split into what the crew page shows. Crew roles only (operator, moderator): `live` first
  // (Join), then `soon` (scheduled, by time); `presenter` is true when the account has a live presenter invite (the page points at /present/).
  Rules.crewInvites = (list) => {
    const rows = Array.isArray(list) ? list : [];
    const crew = rows.filter((x) => x && (x.role === "operator" || x.role === "moderator"));
    return {
      live: crew.filter((x) => x.state === "live"),
      soon: crew.filter((x) => x.state === "scheduled").sort((a, b) => a.plannedAt - b.plannedAt),
      presenter: rows.some((x) => x && x.role === "presenter" && x.state === "live"),
    };
  };
  Rules.roleName = (role) => (role === "operator" ? "Operator" : role === "presenter" ? "Presenter" : "Moderator");
  // The link a presenter's laptop reads from the QR on the co-host's screen: the presenter code (the old team code), as the home page and /present/ take it.
  // "" when the code is not six digits.
  Rules.PRESENT_ORIGIN = "https://greenroom.catalystappsail.in";
  // `origin` is the site's address as the page knows it (GreenroomApi.SITE); production when omitted.
  Rules.presenterLink = (code, origin) => { const c = Rules.cleanCode(code); return c.length === 6 ? (origin || Rules.PRESENT_ORIGIN) + "/present/#" + c : ""; };
  Rules.groupCode = (s) => { const c = Rules.cleanCode(s); return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c; };
  Rules.cleanName = (s) => String(s || "").replace(/[\u0000-\u001F\u007F]/g, " ").replace(/\s+/g, " ").trim().slice(0, 40);

  // ---------- reconnect backoff: 1 s, 2 s, 4 s ... 15 s, with a little spread so three pages do not retry together
  Rules.backoff = (attempt, rand) => {
    const base = Math.min(15000, 1000 * Math.pow(2, Math.max(0, attempt)));
    return Math.round(base * (0.85 + 0.3 * (rand === undefined ? 0.5 : rand)));
  };

  // ---------- a stream that went quiet: the server pings every 20 s, so no event of any kind for 45 s means it is dead (an SSE comment never reaches the page)
  Rules.PING_MS = 5000; Rules.STALE_MS = 12000; Rules.WAKE_JUMP_MS = 30000; Rules.ACK_WAIT_MS = 5000;
  // The "Reconnecting…" chip waits: a drain or a short drop reconnects in 1-2 s, so it shows only after 3 s without a stream (resilient-cloud-design §5).
  Rules.CHIP_GRACE_MS = 3000;
  Rules.chipShows = (disconnectedAt, now) => !!disconnectedAt && now - disconnectedAt >= Rules.CHIP_GRACE_MS;
  Rules.streamStale = (lastEventAt, now, limit) => !lastEventAt || now - lastEventAt > (limit || Rules.STALE_MS);
  // A timer meant to tick every few seconds that suddenly reports a long gap: the device slept (or the tab was frozen).
  Rules.wakeJump = (lastTick, now, every) => !!lastTick && now - lastTick > Math.max(Rules.WAKE_JUMP_MS, 2 * (every || 0));
  // What to do about liveness: nothing, reopen because the stream is stale, or reopen because the device woke / came back online.
  Rules.liveness = (o) => (o.force || o.woke) ? "reopen" : Rules.streamStale(o.lastEventAt, o.now, o.limit) ? "reopen" : "ok";

  // ---------- why a stream ended (bye) and what an HTTP failure means
  Rules.byeMessage = (reason, owner) => {
    if (owner && (reason === "removed" || reason === "other")) return { title: "Control from the web ended", text: "The Mac removed this console or turned off control from the web. Open it again from your Sessions list if you want it back.", retry: false };
    if (reason === "rotated") return { title: "The host made a new code", text: "The old code stopped working. Ask the host for the new one and join again.", retry: false };
    if (reason === "removed") return { title: "You were removed", text: "The host took you off the crew.", retry: false };
    if (reason === "closed") return { title: "The session ended", text: "The host closed this session. Nothing more to do here.", retry: false };
    return { title: "Disconnected", text: "The host ended your connection.", retry: false };
  };
  // After a failed call: "ended" (404, stop and say so), "gone" (403, the token no longer works) or "retry".
  // A server restart drops the room (docs/specs/stage-cohost.md): the page knocks again with the same code every 3 s for up to 90 s
  // while the Mac makes the room again, then says the session ended.
  Rules.vanishGraceMs = 90000;
  Rules.vanishRetryMs = 3000;
  Rules.vanishedStillWaiting = (until, now) => until > 0 && now < until;
  Rules.failKind =(status) => (status === 410 ? "over" : status === 404 ? "ended" : status === 403 ? "gone" : "retry");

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
    const parts = [type, a.action, a.cameraId, a.preset, a.slideId, a.questionId, a.noteId, a.knockId, a.micId, a.on !== undefined ? String(a.on) : undefined, a.to !== undefined ? String(a.to) : undefined, a.minutes !== undefined ? String(a.minutes) : undefined];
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
    if (status === 403) return "You are no longer on the crew here.";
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
  Rules.controls = (st, macOnline) => {
    if (!st) return null;
    const on = macOnline !== false, W = Rules.MAC_WAIT;
    const p = pres(st);
    const idle = !st.countingDown && !st.saving && !st.takeBusy;
    const ask = st.endAsk || null;
    const slide = p.slide || null;
    return {
      mode: st.recording ? "recording" : st.countingDown ? "counting" : st.saving ? "saving" : "idle",
      recordEnabled: on && !st.recording && idle,
      recordHelp: on ? st.recordHelp || "" : W,
      pauseLabel: st.paused ? "Resume" : "Pause",
      pauseHelp: on ? st.pauseHelp || "" : W,
      pauseEnabled: on && !!st.recording && !st.takeBusy && !st.saving,
      stopEnabled: on && !!st.recording && !st.saving,
      endHelp: on ? st.endHelp || "" : W,
      macOnline: on,
      ask,
      // Only the host ends the session (owner, 2026-12-16): a co-host sees the host's end ask, with no button to confirm it.
      askConfirmType: ask && ask.kind !== "endSession" ? "stopRecording" : null,
      prevEnabled: on && !!slide && p.prevTarget != null,
      nextEnabled: on && !!slide && p.nextTarget != null,
      stopPresentingEnabled: on && (p.phase === "slides" || p.phase === "streaming"),
      removePresenterEnabled: on && !!p.connected,
      usePresentationEnabled: on && (p.phase === "slides" || p.phase === "streaming"),
      knock: p.knock || null,
      slideText: slide ? "Slide " + slide.current + " of " + slide.count : "",
      projector: st.projector || null,
      projectorEnabled: on && !!(st.projector && st.projector.enabled),
    };
  };

  // What the Questions card shows (owner, 2026-12-16; the Mac's QuestionsRules.listView): only while everyone sees all
  // questions can people vote, so only then are there a Top / New switch and vote counts. Off: newest first, no votes.
  Rules.questionView = (everyoneSees, mode) => everyoneSees
    ? { showsSwitch: true, mode: mode === "new" ? "new" : "top", showsVotes: true }
    : { showsSwitch: false, mode: "new", showsVotes: false };
  // Notes need a take that is open, rolling or paused (the Mac's NotesRules.block). The reason, or null.
  Rules.NOTES_BLOCK = "Start recording to add feedback.";
  Rules.notesBlock = (st) => (st && st.recording && !st.saving ? null : Rules.NOTES_BLOCK);

  // ---------- Clip (owner, 2026-12-17; the Mac's ClipRules): save the last 1, 2 or 5 minutes. Recording: marked now and cut after the
  // session (it shows in Recordings). Not recording: cut from the Mac's clip buffer. The Mac says whether it can, and why not.
  Rules.CLIP_MINUTES = [1, 2, 5];
  // A room offers every whole minute; `st.room` says it is one.
  Rules.ROOM_CLIP_MINUTES = [1, 2, 3, 4, 5];
  Rules.clipMinutes = (st) => (st && st.room ? Rules.ROOM_CLIP_MINUTES : Rules.CLIP_MINUTES);
  Rules.CLIP_SUB = "Save the last few minutes";
  Rules.CLIP_OLD_MAC = "Update Greenroom on the Mac to clip from here.";
  Rules.clipButtons = (st) => Rules.clipMinutes(st).map((minutes) => ({ minutes, label: "Last " + minutes + " min" }));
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
      id: q.id, text: q.text, name: q.name || "", votes: q.votes || 0, showsVotes: view.showsVotes, isLong: String(q.text || "").length > Rules.QUESTION_LONG,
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



  // ---------- Roles (C10): an Operator runs the show (2 at once); a Moderator runs the questions, notes and messages (15 at once); the host is the Mac.
  // The umbrella word for everyone helping is "Crew". The server refuses an operator-only action from a moderator with 403 NEEDS_OPERATOR.
  Rules.NEEDS_OPERATOR = "That needs an operator.";
  // Operators must be signed in (docs/specs/accounts.md A1). The server answers an operator-only call from an unsigned operator with 403
  // {error: NEEDS_SIGNIN, code: SIGNIN_CODE}; the crew list says `signedIn` for each person. Moderators are never asked.
  Rules.NEEDS_SIGNIN = "Sign in to run the show.";
  Rules.SIGNIN_CODE = "signin_required";
  Rules.needsSignIn = (role, signedIn) => role === "operator" && signedIn === false;
  Rules.isSigninRefusal = (status, body) => status === 403 && !!body && body.code === Rules.SIGNIN_CODE;
  Rules.SEATS = { operator: 2 };   // moderators have no cap
  // Must stay the same list as the server's CAPS (appsail/cohost-rules.js; the server is the source of truth, test/cohost-page.test.js compares them).
  const MOD_CAPS = ["questions", "questionShow", "notes", "messages", "audience", "joinCard"];   // no live feed for a moderator: no "preview", no "levels"
  const OP_CAPS = MOD_CAPS.concat(["rename", "preview", "record", "layout", "screen", "slides", "presenter", "addPresenter", "projector", "clip", "cameras", "sound", "startFresh", "levels", "fullPreview"]);
  Rules.CAPS = { host: OP_CAPS, operator: OP_CAPS, moderator: MOD_CAPS };
  Rules.can = (role, cap) => (Rules.CAPS[role] || []).indexOf(cap) >= 0;
  Rules.roleOf = (r) => (r === "operator" || r === "host" ? r : "moderator");   // same as the server's DEFAULT_ROLE: no or an unknown role is the LEAST privileged one
  // L11, the session owner's console from the web: the same person as the Mac host, an operator the 2-operator cap does not count.
  Rules.consoleLink = (hash) => { const m = /^#console=([0-9]{1,24})$/.exec(String(hash || "")); return m ? m[1] : null; };   // /cohost/#console=<library session id>
  // What a refused "Open console" says. The server's own words win when it sent some.
  Rules.consoleRefusal = (status, body) => (body && body.error === "host_update_required" ? body.message : status === 401 ? "Sign in to Greenroom on the web with the account that runs this session, then open the console from your Sessions list." : body && body.error ? String(body.error) : status === 0 ? "Couldn\u2019t reach Greenroom. Check your connection and try again." : "That did not work. Try again from your Sessions list.");
  Rules.OWNER_YOU = "You (from the web)";
  Rules.ownerName = (c, myId) => (c && c.id === myId ? Rules.OWNER_YOU : String((c && (c.name || c.label)) || "Owner") + " (owner, from the web)");
  Rules.crewLabel = (c, myId) => (c && c.owner ? Rules.ownerName(c, myId) : String((c && (c.label || c.name)) || "Crew"));
  Rules.labelled = (list, myId) => (list || []).map((c) => (c && c.owner ? Object.assign({}, c, { label: Rules.ownerName(c, myId) }) : c));
  Rules.invitedOnly = (list) => (list || []).filter((c) => c && !c.owner && c.role !== "presenter");   // who counts as crew, as seats and as people here (a presenter is not crew, I44)
  // I42/I43/I44: which roles the CREW page's Invite offers. The owner on the web: operator and moderator. An operator: moderator (never operator). A moderator: none.
  // A presenter is not crew, so it is never here: see presenterInviteAllowed.
  Rules.inviteRoles = (role, owner) => (owner ? ["operator", "moderator"] : role === "operator" ? ["moderator"] : []);
  // I44: the Stage page's "Invite a presenter": the owner and an operator may; a moderator may not.
  Rules.presenterInviteAllowed = (role, owner) => !!owner || role === "operator";
  // The presenter invites among a plan's invites (not withdrawn, not expired), newest last as the server gives them.
  Rules.presenterInvites = (invites) => (invites || []).filter((i) => i && i.role === "presenter" && (i.state === "pending" || i.state === "joined"));
  Rules.presenterInviteWords = (i) => (i.state === "joined" ? "Joined" : i.mail === "sent" ? "Invited" : "Invited, link not emailed");
  Rules.INVITE_ROLE_NAME = { operator: "Operator", moderator: "Moderator", presenter: "Presenter" };
  // One short line under the role choice; it changes with the role (the presenter has no choice, so its line stands alone).
  Rules.INVITE_ROLE_HELP = { operator: "Runs the show with you. Two at most.", moderator: "Looks after questions and notes.", presenter: "Shows their screen. Not part of the crew." };
  Rules.inviteRoleHelp = (role) => Rules.INVITE_ROLE_HELP[role] || "";
  Rules.inviteDefaultRole = (roles) => ((roles || []).indexOf("moderator") >= 0 ? "moderator" : (roles || [])[0] || "");
  // After Send: the result line. { ok, text }. "Invite sent to <email>" only when the mail really went; else the invite is kept and the reason is said.
  Rules.inviteResult = (i, wanted) => {
    const email = (i && i.email) || "";
    if (i && i.mail === "sent") return { ok: true, text: "Invite sent to " + email };
    const why = !wanted ? "you chose not to send it" : i && i.mail === "failed" ? "the email did not go out" : i && i.mail === "needs_mail" ? "your Zoho Mail is not allowed yet" : "email is not set up on this server";
    return { ok: false, text: "Invite added. Email not sent: " + why };
  };
  // The words under a sent invite (the same as the Scheduled page's).
  Rules.inviteMailResult = (i, wanted) => {
    if (i.mail === "sent") return i.mailFrom ? "Sent from " + i.mailFrom + " to " + i.email + "." : "Email sent to " + i.email + ".";
    if (i.mail === "failed") return "The email did not go out. Copy the link and send it yourself.";
    if (i.mail === "needs_mail") return "Copy the link and send it yourself.";
    return wanted ? "Email is not set up on this server yet. Copy the link and send it yourself." : "Not emailed. Copy the link and send it yourself.";
  };
  Rules.roleLabel = (role) => (role === "host" ? "Host" : role === "moderator" ? "Moderator" : "Operator");
  // Seats still free for a role: list is the crew [{role}] (never counting the host).
  Rules.seatsLeft = (list, role) => role === "moderator" ? Infinity : Math.max(0, (Rules.SEATS[role] || 0) - Rules.invitedOnly(list).filter((c) => Rules.roleOf(c.role) === role).length);
  Rules.seatsText = (list) => "Operators " + (Rules.SEATS.operator - Rules.seatsLeft(list, "operator")) + " of " + Rules.SEATS.operator + " \u00B7 Moderators " + (list || []).filter((c) => c && c.role !== "presenter" && Rules.roleOf(c.role) === "moderator").length;
  // "You · Moderator", for the top bar.
  Rules.youText = (role) => "You · " + Rules.roleLabel(role);
  // A moderator's top bar shows the recording as words, never a button.
  Rules.recordReadout = (st, clock) => { const rw = Rules.recordWords(st); return rw.on ? rw.text + " " + clock : rw.text; };

  // ---------- Notes: one shared thread (docs/specs/stage-cohost.md C8). state.notes: [{id, by:{id,name,role:"host"|"cohost"}, text, at, take, editedAt, deleted?}]
  // `me` is {id, role} (role "host" edits any note; every crew role only its own): the Mac's own rule for the host is the same function with role "host".
  Rules.canEdit = (note, me) => !!(note && me && me.id != null && ((note.by && note.by.id === me.id) || me.role === "host"));
  // "04:12" (or "1:04:12"): seconds into a take, mono chip. Zero padded minutes so the chips line up.
  Rules.takeStamp = (sec) => {
    const s = Math.max(0, Math.floor(sec)), h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60, two = (n) => (n < 10 ? "0" : "") + n;
    return h > 0 ? h + ":" + two(m) + ":" + two(r) : two(m) + ":" + two(r);
  };
  // The wall-clock time of a note or message, in the reader's locale. opts.locale and opts.timeZone are for tests.
  Rules.wallClock = (ms, opts) => {
    const o = opts || {};
    return new Date(ms).toLocaleTimeString(o.locale, { hour: "numeric", minute: "2-digit", timeZone: o.timeZone });
  };
  // The thread as the page draws it: oldest first (newest at the bottom), deleted ones hidden, each row says who, when and what it may do.
  // ---------- The session's name (operators rename it): 1 to 80 characters, spaces tidied.
  Rules.TITLE_MAX = 80;
  Rules.cleanTitle = (s) => String(s == null ? "" : s).replace(/\s+/g, " ").trim();
  Rules.titleOk = (s) => { const t = Rules.cleanTitle(s); return t.length >= 1 && t.length <= Rules.TITLE_MAX; };

  // ---------- Audience reactions (from the /ask page): five slots, each ONE emoji, all different; on or off. Counts come from the `reactions` event.
  Rules.AUDIENCE_DEFAULT = ["\u2764\uFE0F", "\uD83D\uDC4D", "\uD83D\uDC4F", "\uD83D\uDE02", "\uD83E\uDD14"];
  Rules.AUDIENCE_PICKS = ["\u2764\uFE0F", "\uD83D\uDC4D", "\uD83D\uDC4F", "\uD83D\uDE02", "\uD83E\uDD14", "\uD83D\uDE2E", "\uD83D\uDD25", "\uD83C\uDF89", "\uD83D\uDE4C", "\uD83D\uDCAF", "\uD83D\uDE0D", "\uD83E\uDD2F", "\uD83D\uDE22", "\uD83D\uDE0E", "\uD83D\uDE4F", "\uD83D\uDC4C", "\u2705", "\u2753", "\uD83D\uDC40", "\uD83E\uDD70", "\uD83D\uDE05", "\uD83D\uDE2D", "\uD83D\uDCA1", "\uD83D\uDC4E"];
  Rules.graphemes = (s) => (typeof Intl !== "undefined" && Intl.Segmenter ? Array.from(new Intl.Segmenter(undefined, { granularity: "grapheme" }).segment(String(s))).map((x) => x.segment) : Array.from(String(s)));
  // The emoji when the text is exactly one grapheme that is an emoji ("" otherwise): "\uD83D\uDC4D" yes, "ab", "\uD83D\uDC4D\uD83D\uDC4D", "1", "" no.
  Rules.oneEmoji = (s) => { const t = String(s == null ? "" : s).trim(), g = Rules.graphemes(t); return g.length === 1 && /\p{Extended_Pictographic}|\p{Regional_Indicator}/u.test(g[0]) ? g[0] : ""; };
  Rules.reactionSetOk = (list) => Array.isArray(list) && list.length === 5 && list.every((e) => Rules.oneEmoji(e) === e) && new Set(list).size === 5;
  // Slot i gets `emoji`; if another slot already has it the two swap, so the five stay different. Anything that is not one emoji changes nothing.
  Rules.setSlot = (list, i, emoji) => {
    const e = Rules.oneEmoji(emoji); if (!e || !Array.isArray(list) || i < 0 || i >= list.length) return list;
    const out = list.slice(), j = out.indexOf(e); if (j === i) return list; if (j >= 0) out[j] = out[i]; out[i] = e; return out;
  };
  // The live strip: one entry per slot with the last-10-seconds count and the running total.
  Rules.audienceChips = (set, recent, total) => (set || []).map((e) => ({ emoji: e, recent: (recent && recent[e]) | 0, total: (total && total[e]) | 0 }));
  // What POST /reaction-set takes: only what changed, and only when it is valid (null otherwise).
  Rules.reactionSetBody = (patch) => {
    const b = {}; if (patch && typeof patch.enabled === "boolean") b.enabled = patch.enabled;
    if (patch && patch.emoji !== undefined) { if (!Rules.reactionSetOk(patch.emoji)) return null; b.emoji = patch.emoji; }
    return Object.keys(b).length ? b : null;
  };
  // ---------- Reactions on notes: four fixed ones, anyone on the crew on any note (their own too). A note record carries
  // `reactions: { "<reaction>": [{id, name}] }`; a person is in a list once. Order is always this one.
  Rules.REACTIONS = [{ id: "+1", emoji: "\uD83D\uDC4D", label: "Agree" }, { id: "done", emoji: "\u2705", label: "Done" }, { id: "on-it", emoji: "\uD83D\uDC40", label: "On it" }, { id: "important", emoji: "\u2757", label: "Important" }];
  Rules.reactionIds = () => Rules.REACTIONS.map((r) => r.id);
  // The chips under a note: [{id, emoji, label, count, mine, who}] for those with at least one person; `who` is "Meera S, Arjun P".
  Rules.reactionChips = (reactions, myId) => Rules.REACTIONS.map((d) => {
    const list = (reactions && Array.isArray(reactions[d.id]) ? reactions[d.id] : []).filter((p) => p && p.id != null);
    return { id: d.id, emoji: d.emoji, label: d.label, count: list.length, mine: list.some((p) => p.id === myId), who: list.map((p) => String(p.name || "Someone")).join(", ") };
  }).filter((c) => c.count > 0);
  // All four choices for the picker, with which ones are mine (tapping a mine one takes it back).
  Rules.reactionChoices = (reactions, myId) => Rules.REACTIONS.map((d) => ({ id: d.id, emoji: d.emoji, label: d.label, mine: !!(reactions && Array.isArray(reactions[d.id]) && reactions[d.id].some((p) => p && p.id === myId)) }));
  // What POST /note/<id>/react takes.
  Rules.reactionPayload = (cid, reaction, on) => ({ cid, reaction, on: !!on });
  // The notes' reactions with me added or taken out (the optimistic toggle while it is in the outbox).
  Rules.applyReaction = (reactions, me, reaction, on) => {
    const out = {}; Object.keys(reactions || {}).forEach((k) => { out[k] = (reactions[k] || []).slice(); });
    const cur = (out[reaction] || []).filter((p) => p.id !== me.id);
    out[reaction] = on ? cur.concat([{ id: me.id, name: me.name || "You" }]) : cur;
    if (!out[reaction].length) delete out[reaction];
    return out;
  };
  // The single most-reacted-to count on a note, for the Overview's previews ("3").
  Rules.topReaction = (reactions) => Rules.reactionChips(reactions, null).sort((a, b) => b.count - a.count)[0] || null;
  Rules.noteRows = (notes, me, opts) => (notes || []).filter((n) => n && !n.deleted).slice()
    .sort((a, b) => (a.at || 0) - (b.at || 0) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
    .map((n) => {
      const by = n.by || {}, isMe = !!me && by.id === me.id, name = String(by.name || "Someone").trim() || "Someone";
      return {
        id: n.id, text: String(n.text || ""), name, label: isMe ? "You" : name, initial: (name[0] || "?").toUpperCase(), isMe, isHost: by.role === "host",
        time: Rules.wallClock(n.at, opts), take: n.take != null ? Rules.takeStamp(n.take) : null,
        takeText: n.take != null ? (n.takeEnd != null && n.takeEnd > n.take ? "from " + Rules.takeStamp(n.take) + " to " + Rules.takeStamp(n.takeEnd) + " in the take" : "at " + Rules.takeStamp(n.take) + " in the take") : "",
        // A note becomes a section ("Ends now") only on the take's clock: it needs a take time, and it ends once.
        ends: n.takeEnd != null && n.take != null && n.takeEnd > n.take, canEnd: n.take != null && n.takeEnd == null,
        edited: n.editedAt != null, canEdit: Rules.canEdit(n, me), reactions: n.reactions || {},
      };
    });

  // ---------- Private messages (C9): one-to-one threads between the host and each co-host. Never in the shared snapshot: a `dm` stream event
  // {id, from, to, text, at} reaches only the two people. `store` = {threads: {peerId: [msg]}, unread: {peerId: n}}; the host's id is "host".
  Rules.HOST_ID = "host";
  Rules.DM_MAX = 1000;
  Rules.dmOk = (text) => { const t = String(text || "").trim(); return t.length >= 1 && t.length <= Rules.DM_MAX; };
  Rules.dmStore = () => ({ threads: {}, unread: {} });
  // A message arrived (or our own echoed back). `viewing` is the peer whose thread is open AND visible, or null. Returns a new store; a repeat id changes nothing.
  Rules.dmIngest = (store, msg, myId, viewing) => {
    const s = store || Rules.dmStore();
    if (!msg || !msg.id || msg.from == null || msg.to == null) return s;
    const peer = msg.from === myId ? msg.to : msg.from, list = s.threads[peer] || [];
    if (list.some((m) => m.id === msg.id)) return s;
    const threads = Object.assign({}, s.threads, { [peer]: list.concat([msg]).sort((a, b) => (a.at || 0) - (b.at || 0)) });
    const unread = Object.assign({}, s.unread);
    if (msg.from !== myId && peer !== viewing) unread[peer] = (unread[peer] || 0) + 1;
    return Object.assign({}, s, { threads, unread });
  };
  Rules.dmRead = (store, peer) => { const s = store || Rules.dmStore(); if (!s.unread[peer]) return s; const unread = Object.assign({}, s.unread); delete unread[peer]; return Object.assign({}, s, { unread }); };
  // Remember each co-host's name, so a person who left can still be named above their old thread.
  Rules.dmRemember = (store, cohosts) => { const s = store || Rules.dmStore(), names = Object.assign({}, s.names); (cohosts || []).forEach((c) => { names[c.id] = c.label || c.name; }); return Object.assign({}, s, { names }); };
  Rules.dmUnreadTotal = (store) => Object.keys((store && store.unread) || {}).reduce((n, k) => n + (store.unread[k] || 0), 0);
  // The list of people to message: the host first, then the other co-hosts in the order given, never yourself. Someone who is gone but has a
  // thread stays in the list marked `left` (their words are still there to read). Each carries unread and the last line.
  Rules.peerList = (hostName, cohosts, myId, store) => {
    const s = store || Rules.dmStore(), out = [], seen = new Set([myId]);
    const add = (id, name, role, left) => {
      if (seen.has(id)) return; seen.add(id);
      const th = s.threads[id] || [], last = th[th.length - 1] || null;
      out.push({ id, name: String(name || "Crew"), role, left, unread: s.unread[id] || 0, last: last ? { text: last.text, at: last.at, mine: last.from === myId } : null });
    };
    const iAmOwner = (cohosts || []).some((c) => c && c.owner && c.id === myId);
    if (myId !== Rules.HOST_ID && !iAmOwner) add(Rules.HOST_ID, hostName || "Host", "host", false);
    (cohosts || []).forEach((c) => { if (!c.owner) add(c.id, c.label || c.name, Rules.roleOf(c.role), false); });   // the owner's web console is the host: nobody messages it apart
    Object.keys(s.threads).forEach((id) => { if (!seen.has(id)) add(id, (s.names && s.names[id]) || "Crew", "operator", true); });
    return out;
  };
  // The toast for a message that arrives while its thread is not in view: "Meera: first few words".
  Rules.dmToast = (name, text) => {
    const t = String(text || "").replace(/\s+/g, " ").trim(), cut = t.length > 48 ? t.slice(0, 48).replace(/\s+\S*$/, "") + "…" : t;
    return String(name || "Someone") + ": " + cut;
  };
  // Whether the composer for a person can send, and if not, why (DESIGN.md: a faded button says what is missing).
  Rules.dmComposer = (peer) => !peer ? { enabled: false, reason: "" } : peer.left ? { enabled: false, reason: peer.name + " left the session. You can read the thread, not add to it." } : { enabled: true, reason: "" };
  // Enter sends; Shift+Enter is a new line; Enter while an input method is composing (Japanese, Chinese) is for the method.
  Rules.enterSends = (key, shift, composing) => key === "Enter" && !shift && !composing;
  Rules.DM_EMPTY = "Private between the two of you. Saved with the session.";

  // ---------- Crew records from the server (docs/specs/crew-catalyst-sync.md K2, K3): notes and messages arrive as `record` events and from
  // GET /records?after=<seq>. Each carries the record's full latest form, so the page only upserts by id; a tombstone (`deleted: true`) hides a note
  // and a later record with `deleted: false` brings it back. The store is {notes: {id: rec}, messages: {id: rec}, last: seq (a digit string), any: bool}.
  // A seq is the row's ROWID: a DECIMAL STRING (about 5.3e16, past 2^53, so a Number would lose digits). Never Number() it; compare with these.
  const seqOf = (v) => (typeof v === "string" && /^[1-9][0-9]{0,19}$/.test(v) ? v : (typeof v === "number" && Number.isSafeInteger(v) && v > 0 ? String(v) : "0"));
  Rules.isSeq = (v) => seqOf(v) !== "0";   // a lossy Number (past 2^53) is not a seq
  Rules.seqCmp = (a, b) => { const x = seqOf(a), y = seqOf(b); return x.length !== y.length ? (x.length < y.length ? -1 : 1) : (x === y ? 0 : (x < y ? -1 : 1)); };
  Rules.seqGt = (a, b) => Rules.seqCmp(a, b) > 0;
  Rules.seqMax = (a, b) => (Rules.seqCmp(a, b) >= 0 ? seqOf(a) : seqOf(b));
  Rules.recStore = () => ({ notes: {}, messages: {}, last: "0", any: false });
  Rules.recIngest = (store, rec) => {
    const s = store || Rules.recStore();
    if (rec && rec.kind === "section") return Rules.sectionIngest(s, rec);
    if (!rec || rec.id == null || (rec.kind !== "note" && rec.kind !== "message")) return s;
    const bucket = rec.kind === "note" ? "notes" : "messages", cur = s[bucket][rec.id];
    const last = Rules.isSeq(rec.seq) && Rules.seqGt(rec.seq, s.last) ? seqOf(rec.seq) : s.last;
    if (cur && Rules.isSeq(cur.seq) && Rules.isSeq(rec.seq) && Rules.seqCmp(rec.seq, cur.seq) <= 0) return last === s.last ? s : Object.assign({}, s, { last });
    return Object.assign({}, s, { [bucket]: Object.assign({}, s[bucket], { [rec.id]: rec }), last, any: true });
  };
  Rules.recIngestAll = (store, list) => (list || []).reduce((s, r) => Rules.recIngest(s, r), store || Rules.recStore());
  // ---------- Live values (docs/specs/session-ledger.md L7): `live` events and the `state` of a catch-up answer carry the VALUE. The newest `at` wins,
  // so a late frame never undoes a newer one, and applying one needs no fetch. `map` is {key: {value, at}}.
  Rules.liveMerge = (map, key, value, at) => {
    const cur = (map || {})[key], t = Number.isFinite(at) ? at : 0;
    if (cur && cur.at > t) return map;
    return Object.assign({}, map || {}, { [key]: { value, at: t } });
  };
  // The server's {key: {value, at}} answer, merged in one go.
  Rules.liveMergeAll = (map, all) => Object.keys(all || {}).reduce((m, k) => Rules.liveMerge(m, k, all[k].value, all[k].at), map || {});
  // The question on screen and the join card as the "who did it" slot info the page already draws.
  Rules.liveToSlot = (slot, key, value, at) => {
    const base = slot || { question: null, joinCard: null, activity: [] };
    if (!value) return base;
    if (key === "question") return Object.assign({}, base, { question: { value: value.id == null ? null : value.id, by: value.by || null, at: value.at || at || 0 } });
    if (key === "joinCard") return Object.assign({}, base, { joinCard: { value: value.on === true, by: value.by || null, at: value.at || at || 0 } });
    return base;
  };
  // The Mac's snapshot with a live value laid over it: the take clock, the join card, the question on screen, the session's name.
  Rules.liveToState = (st, key, value) => {
    if (!st || !value) return st;
    if (key === "recording") {
      const on = value.state === "on" || value.state === "paused";
      return Object.assign({}, st, { recording: on, paused: value.state === "paused", takeStartedAt: on ? value.takeStartedAt : null, pausedAt: value.state === "paused" ? value.pausedAt : null, pausedTotalMs: on ? (value.pausedTotalMs || 0) : 0 });
    }
    if (key === "joinCard") return st.showJoinCard === (value.on === true) ? st : Object.assign({}, st, { showJoinCard: value.on === true });
    if (key === "title") return value.title && st.sessionName !== value.title ? Object.assign({}, st, { sessionName: value.title }) : st;
    if (key === "question") {
      const id = value.id == null ? null : String(value.id);
      const qs = Array.isArray(st.questions) ? st.questions.map((q) => {
        const isIt = id !== null && String(q.id) === id;
        return isIt && q.status !== "shown" ? Object.assign({}, q, { status: "shown" }) : (!isIt && q.status === "shown" ? Object.assign({}, q, { status: "new" }) : q);
      }) : st.questions;
      return Object.assign({}, st, { shownQuestion: id === null ? null : { id, text: value.text || "" }, questions: qs });
    }
    return st;
  };
  // A catch-up answer repeats the newest rows (the overlap): only rows past the cursor count as news (the loop stops when there are none).
  Rules.newRecords = (list, cursor) => (list || []).filter((x) => x && Rules.isSeq(x.seq) && Rules.seqGt(x.seq, cursor));
  // Tombstones stay in the list (noteRows hides them), so a restore has its words.
  Rules.recNotes = (store) => Object.keys((store && store.notes) || {}).map((k) => store.notes[k]);
  // The notes the page shows: the records once any arrived, else the snapshot's `notes` (a Mac from before the records).
  Rules.notesSource = (store, st) => (store && store.any ? Rules.recNotes(store) : (st && st.notes) || []);
  // A message record in the shape dmIngest takes.
  Rules.recToDm = (rec) => (rec && rec.kind === "message" && rec.from ? { id: rec.id, from: rec.from.id, to: rec.to, text: rec.text, at: rec.at } : null);
  Rules.recMessages = (store) => Object.keys((store && store.messages) || {}).map((k) => Rules.recToDm(store.messages[k])).filter(Boolean);

  // ---------- The outbox (K4.3): a note or message is kept (localStorage, by code + cid) until the server has stored it, shown at once as
  // "Sending…", sent again on reconnect, and shown "Not sent. Retry" if the server refused it or kept failing. Typed words are never dropped.
  Rules.OUTBOX_PREFIX = "gr.cohost.out:";
  Rules.OUTBOX_TRIES = 3;
  Rules.outboxKey = (code, cid) => Rules.OUTBOX_PREFIX + code + ":" + cid;
  Rules.outboxOwns = (key, code) => String(key || "").indexOf(Rules.OUTBOX_PREFIX + code + ":") === 0;
  // kind: note | noteEdit | noteDelete | noteRestore | noteReact | message. fields: {text, noteId, to, reaction, on}.
  Rules.outboxItem = (kind, cid, fields, now) => Object.assign({ kind, cid, at: now, state: "sending", tries: 0, error: "" }, fields || {});
  // What happened to a send. 200s: drop. No signal (status 0): stays quiet "sending" for the next reconnect. 429 and 5xx: counted, failed after three.
  // Any other refusal (400, 403, 404): failed at once with the server's words.
  Rules.outboxAfter = (item, res) => {
    if (res && res.ok) return { act: "drop" };
    const status = (res && res.status) || 0;
    if (status === 0) return { act: "keep", item: Object.assign({}, item, { state: "sending" }) };
    // Someone changed the note while it was being edited: stop and let the person choose (Keep theirs / Use mine).
    if (status === 409 && res.conflict && res.current) return { act: "keep", item: Object.assign({}, item, { state: "conflict", error: "", theirs: res.current }) };
    // The recording is not running (live-truth.md C): the words go back to the box, nothing is kept to send later.
    if (status === 409 && res && res.error === "not_recording") return { act: "gated", phase: res.phase || null };
    if (status === 429 || status >= 500) {
      const tries = (item.tries || 0) + 1;
      return { act: "keep", item: Object.assign({}, item, { tries, state: tries >= Rules.OUTBOX_TRIES ? "failed" : "sending", error: tries >= Rules.OUTBOX_TRIES ? Rules.failText(status, res.error) : "" }) };
    }
    return { act: "keep", item: Object.assign({}, item, { state: "failed", error: Rules.failText(status, res && res.error) }) };
  };
  // "Use mine": the same words again, now from the version that is there, forced. "Keep theirs" is a plain drop.
  Rules.outboxUseMine = (item) => Object.assign({}, item, { state: "sending", tries: 0, error: "", force: true, base: item.theirs && item.theirs.editedAt != null ? item.theirs.editedAt : null, theirs: undefined });
  // The body of a note edit or delete: the version it was edited from rides along so the server can tell a clash.
  Rules.noteChangeBody = (item) => {
    if (item.kind === "noteEdit") { const b = { cid: item.cid, text: item.text }; if (item.base !== undefined) b.base = item.base; if (item.force) b.force = true; return b; }
    if (item.kind === "noteEnd" || item.kind === "noteEndClear") return { cid: item.cid, end: item.kind === "noteEnd" };
    return { cid: item.cid, deleted: item.kind === "noteDelete" };
  };
  Rules.outboxRetry = (item) => Object.assign({}, item, { state: "sending", tries: 0, error: "" });
  // Oldest first, only those still to send and not already on their way.
  Rules.outboxFlushable = (items, inflight) => (items || []).filter((i) => i.state === "sending" && !(inflight && inflight.has(i.cid))).sort((a, b) => a.at - b.at);
  Rules.outboxStatusText = (state) => (state === "failed" ? "Not sent." : "Sending…");
  // The shared thread with what is still in the outbox laid over it: new notes at the bottom, edits and deletes applied at once.
  Rules.noteRowsWith = (notes, outbox, me, opts) => {
    const items = (outbox || []).filter((i) => /^note/.test(i.kind)).sort((a, b) => a.at - b.at);
    let list = (notes || []).slice();
    const mark = {};
    items.forEach((i) => {
      if (i.kind === "note") return;
      if (i.kind === "noteReact") { list = list.map((n) => (n.id !== i.noteId ? n : Object.assign({}, n, { reactions: Rules.applyReaction(n.reactions, me || {}, i.reaction, i.on) }))); return; }
      if (i.state === "conflict") { mark[i.noteId] = i; return; }   // the note shows what is there now; the choice is under it
      if (i.kind === "noteEnd" || i.kind === "noteEndClear") { mark[i.noteId] = i; return; }   // the server decides the end (its clock); the note shows it when the record comes back
      list = list.map((n) => (n.id !== i.noteId ? n : Object.assign({}, n, i.kind === "noteEdit" ? { text: i.text, editedAt: i.at } : { deleted: i.kind === "noteDelete" && i.state === "sending" })));
      mark[i.noteId] = i;
    });
    const rows = Rules.noteRows(list, me, opts).map((r) => (mark[r.id] ? Object.assign(r, { pending: mark[r.id].state, cid: mark[r.id].cid, error: mark[r.id].error, mine: mark[r.id].state === "conflict" ? mark[r.id].text : undefined }) : r));
    const name = String((me && me.name) || "You");
    items.filter((i) => i.kind === "note").forEach((i) => rows.push({
      id: "o:" + i.cid, cid: i.cid, pending: i.state, error: i.error, text: String(i.text || ""), name, label: "You", initial: (name[0] || "?").toUpperCase(), isMe: true,
      isHost: !!me && me.role === "host", time: Rules.wallClock(i.at, opts), take: null, takeText: "", edited: false, canEdit: false, reactions: {},
    }));
    return rows;
  };
  // One private thread with the unsent messages to that person at the end.
  Rules.dmThreadWith = (thread, outbox, peer, myId) => (thread || []).concat((outbox || []).filter((i) => i.kind === "message" && i.to === peer).sort((a, b) => a.at - b.at)
    .map((i) => ({ id: "o:" + i.cid, cid: i.cid, from: myId, to: peer, text: i.text, at: i.at, pending: i.state, error: i.error })));

  // ---------- Is the Mac there? (K5) `mac` = {online, seenAt} from the server's `mac` event; nothing known yet counts as online.
  Rules.MAC_OFFLINE = "The Mac is not connected. Feedback and messages still save. Recording controls wait for it.";
  Rules.MAC_WAIT = "Waiting for the Mac";
  Rules.macOnline = (mac) => !mac || mac.online !== false;
  // An action goes to the Mac; notes and messages do not (they are stored by the server), so they never wait for it.
  // Questions go straight to the server (POST /question), so they work with the Mac off too; only recording and the stage wait for the Mac.
  Rules.NO_MAC_TYPES = ["note", "message", "question", "addQuestion", "editQuestion", "replyQuestion", "setEveryoneSees", "startFresh"];
  Rules.needsMac = (type) => Rules.NO_MAC_TYPES.indexOf(type) < 0;
  // The body of POST /question: {cid?, action, questionId?, text?, on?}. Actions: add edit reply show hide answered remove reopen restore clear everyoneSees startFresh.
  Rules.QUESTION_ACTIONS = ["add", "edit", "reply", "show", "hide", "answered", "remove", "reopen", "restore", "clear", "everyoneSees", "startFresh", "editing"];
  Rules.questionBody = (action, args, cid) => {
    const a = args || {}, b = { action };
    if (cid && action === "add") b.cid = cid;
    if (a.questionId != null && action !== "add" && action !== "clear" && action !== "everyoneSees" && action !== "startFresh") b.questionId = a.questionId;
    if ((action === "add" || action === "edit" || action === "reply") && a.text != null) b.text = a.text;
    if (action === "everyoneSees" || action === "editing") b.on = !!a.on;
    // Two people at once: what was on screen when the person pressed Show, the words an edit started from, and "do it anyway".
    if (action === "show" && a.expect !== undefined) b.expect = a.expect;
    if (a.force === true && (action === "show" || action === "edit")) b.force = true;
    if (action === "edit" && typeof a.base === "string") b.base = a.base;
    return b;
  };
  // The crew stream's `question` event {action, by, at, id?, text?, reply?, status?, cleared?, on?} applied to a snapshot as a fast local change;
  // the Mac's next snapshot is the truth. Returns a new snapshot (the old one when nothing changes).
  Rules.applyQuestionEvent = (st, ev) => {
    if (!st || !ev) return st;
    const list = (st.questions || []).map((q) => Object.assign({}, q)), find = (id) => list.find((q) => q.id === id);
    const act = ev.action, id = ev.id != null ? ev.id : ev.questionId;
    const unshow = () => list.forEach((q) => { if (q.status === "shown") q.status = "new"; });
    let everyoneSees = st.everyoneSees;
    if (act === "add") { if (id == null || find(id)) return st; list.push({ id, text: String(ev.text || ""), name: (ev.by && ev.by.name) || "", status: "new", votes: 0, created: new Date(ev.at || 0).toISOString() }); }
    else if (act === "everyoneSees") everyoneSees = !!ev.on;
    else if (act === "startFresh") list.forEach((q) => { q.status = "hidden"; });
    else if (act === "clear") unshow();
    else {
      const q = find(id); if (!q) return st;
      if (act === "edit") q.text = String(ev.text || "");
      else if (act === "reply") { if (ev.reply) q.reply = String(ev.reply); else delete q.reply; }
      else if (act === "show") { unshow(); q.status = "shown"; q.shownAt = ev.at; }
      else if (act === "sync") { if (ev.status) q.status = ev.status; }   // the server's word for a call that changed nothing (hiding what was not on screen)
      else if (act === "hide") { if (q.status === "shown") q.status = "new"; }
      else if (act === "reopen") { if (q.status === "answered") q.status = "new"; }
      else if (act === "restore") { if (q.status === "hidden") q.status = "new"; }
      else if (act === "answered") { q.status = "answered"; q.answeredAt = ev.at; }
      else if (act === "remove") q.status = "hidden";
      else return st;
    }
    const on = list.filter((q) => q.status === "shown").sort((a, b) => (b.shownAt || 0) - (a.shownAt || 0))[0];
    return Object.assign({}, st, { questions: list, everyoneSees, shownQuestion: on ? { id: on.id, text: on.text, name: on.name } : null });
  };

  // ---------- Two people at once (stage-cohost.md "Two people at once"). Everything here is pure: the caller passes the clock.
  Rules.SLOT_NONE = "none";
  Rules.firstName = (n) => String(n || "").trim().split(/\s+/)[0] || "Someone";
  // Who, in a sentence: "The host" for the Mac, the first name for anyone else.
  Rules.whoWords = (by) => (!by ? "Someone" : by.role === "host" ? "The host" : Rules.firstName(by.name));
  // What the page saw on screen when it pressed Show: the id of the question on screen, or "none". Sent as `expect`.
  Rules.slotExpect = (st) => { const on = ((st && st.questions) || []).filter((q) => q.status === "shown").sort(newer)[0]; return on ? String(on.id) : Rules.SLOT_NONE; };
  // Debounce: the same press from the same person within `gap` ms is one press. last is {key, at}; returns {ok, last}.
  Rules.DEBOUNCE_MS = 500;
  Rules.pressGate = (last, key, now, gap) => (last && last.key === key && now - last.at < (gap == null ? Rules.DEBOUNCE_MS : gap) ? { ok: false, last } : { ok: true, last: { key, at: now } });
  // A 409 from the server, as the page's calm note. kind: slot | edit | note. Returns {kind, text, mineLabel, theirsLabel, current}.
  Rules.conflictNote = (kind, body) => {
    const cur = (body && body.current) || {};
    if (kind === "slot") {
      const who = Rules.whoWords(cur.by);
      return { kind, text: cur.id ? who + " just showed another question" : who + " just cleared the screen", mineLabel: "Show yours anyway", current: cur };
    }
    if (kind === "edit") return { kind, text: "This question changed while you were editing it", mineLabel: "Use mine", theirsLabel: "Keep theirs", current: cur };
    return { kind: "note", text: "This feedback changed while you were editing it", mineLabel: "Use mine", theirsLabel: "Keep theirs", current: cur };
  };
  // "Shown by Meera S · 4:12": who put the question on screen (info is the server's {value, by, at}); empty unless it is about this one.
  Rules.shownBy = (info, matches, opts) => {
    if (!info || !info.by || !matches || !info.at) return "";
    return "Shown by " + info.by.name + " \u00B7 " + Rules.wallClock(info.at, opts);
  };
  Rules.joinCardBy = (info, on, opts) => (on && info && info.value === true ? Rules.shownBy(info, true, opts) : "");
  // The last five things anyone did, newest first: "Meera showed a question", "Arjun hid the join card".
  Rules.ACTIVITY_WORDS = { "question.show": "showed a question", "question.hide": "hid the question", "question.clear": "cleared the question", "joinCard.on": "showed the join card", "joinCard.off": "hid the join card" };
  Rules.activityLines = (list, opts) => (list || []).filter((e) => e && Rules.ACTIVITY_WORDS[e.kind]).slice(-5).reverse()
    .map((e) => ({ text: Rules.whoWords(e.by) + " " + Rules.ACTIVITY_WORDS[e.kind], time: Rules.wallClock(e.at, opts) }));
  // Who is editing a question. store: {questionId: {editors:[{id,name}], at}}, filled from the server's `presence` events and expiring
  // 20 s after the last one (the server only repeats while the box stays open).
  Rules.PRESENCE_MS = 20000;
  Rules.PRESENCE_BEAT_MS = 8000;
  Rules.presenceApply = (store, ev, now) => {
    if (!ev || typeof ev.questionId !== "string") return store || {};
    const next = Object.assign({}, store || {});
    if (Array.isArray(ev.editors) && ev.editors.length) next[ev.questionId] = { editors: ev.editors.map((e) => ({ id: e.id, name: e.name })), at: now }; else delete next[ev.questionId];
    return next;
  };
  Rules.presenceLoad = (list, now) => (list || []).reduce((s, p) => Rules.presenceApply(s, p, now), {});
  Rules.editorsOn = (store, questionId, myId, now) => { const e = store && store[questionId]; return e && now - e.at < Rules.PRESENCE_MS ? e.editors.filter((x) => x.id !== myId) : []; };
  Rules.editingText = (editors) => {
    const n = (editors || []).map((e) => Rules.firstName(e.name));
    return !n.length ? "" : n.length === 1 ? n[0] + " is editing" : n.length === 2 ? n[0] + " and " + n[1] + " are editing" : n[0] + " and " + (n.length - 1) + " others are editing";
  };
  // The page's own guess at what an action will do, applied at once and put back if the Mac or the server says no. Only the set actions;
  // anything else is the Mac's to show. macNow is the Mac's clock (the take clock needs it for Pause).
  Rules.optimistic = (st, type, args, macNow) => {
    if (!st) return st;
    const a = args || {}, on = !!a.on;
    if (type === "setJoinCard") return st.showJoinCard === on ? st : Object.assign({}, st, { showJoinCard: on });
    if (type === "setMacSound") return st.macSound === on ? st : Object.assign({}, st, { macSound: on });
    if (type === "setProjector") return !st.projector || st.projector.lit === on ? st : Object.assign({}, st, { projector: Object.assign({}, st.projector, { lit: on }) });
    if (type === "setCamera") return (st.cameras || []).some((c) => c.id === a.cameraId && c.on !== on) ? Object.assign({}, st, { cameras: st.cameras.map((c) => (c.id === a.cameraId ? Object.assign({}, c, { on }) : c)) }) : st;
    if (type === "setPaused") {
      if (!st.recording || !!st.paused === on || !Number.isFinite(macNow)) return st;
      return on ? Object.assign({}, st, { paused: true, pausedAt: macNow })
        : Object.assign({}, st, { paused: false, pausedTotalMs: (st.pausedTotalMs || 0) + Math.max(0, macNow - (st.pausedAt || macNow)), pausedAt: null });
    }
    return st;
  };
  // What a stop that found nothing to stop says, from the Mac's ack message.
  Rules.ackNote = (ack) => (ack && ack.ok && typeof ack.message === "string" && ack.message ? ack.message : "");
  // The pause control is a state target: pressing it means "paused" (or "not paused"), never "flip".
  Rules.pauseAction = (st) => ({ act: "setPaused", args: { on: !(st && st.paused) } });

  // ---------- An action's life on the page (K6.1): sending -> received (the Mac got it) -> done. No `received` in 5 s: lost. No final answer in
  // 20 s after received: timeout. Both clocks stand still while the Mac is known to be offline.
  Rules.RECEIVED_MS = 5000;
  Rules.LOST_TEXT = "The Mac did not get that. Try again.";
  Rules.ackStart = (now) => ({ phase: "sending", at: now });
  Rules.ackReceived = (st, now) => (st && st.phase === "sending" ? { phase: "received", at: now } : st);
  Rules.ackDone = () => ({ phase: "done" });
  Rules.ackTick = (st, now, macOnline) => {
    if (!st || st.phase === "done" || st.phase === "lost" || st.phase === "timeout") return st;
    if (macOnline === false) return Object.assign({}, st, { at: now });
    if (st.phase === "sending" && now - st.at >= Rules.RECEIVED_MS) return { phase: "lost", at: now };
    if (st.phase === "received" && now - st.at >= Rules.ACK_TIMEOUT_MS) return { phase: "timeout", at: now };
    return st;
  };
  // A press with no answer is asked about once, with the SAME id and `again` (the server gives the kept answer, or tells the Mac again, which
  // runs an id once). And for what must not happen twice (a clip, an added question), the same press made again within REUSE_MS keeps the id.
  // `memory` is a Map of sig -> {id, until}: unanswered(memory, sig, id, now) keeps one, pressId() takes it, answered() forgets it.
  Rules.ONCE = ["clip", "addQuestion"];
  Rules.REUSE_MS = 120000;
  Rules.onceSig = (type, args) => (Rules.ONCE.indexOf(type) >= 0 ? type + ":" + JSON.stringify(args || {}) : "");
  Rules.pressId = (memory, sig, fresh, now) => { const k = sig ? memory.get(sig) : null; return k && now < k.until ? { id: k.id, again: true } : { id: fresh, again: false }; };
  Rules.unanswered = (memory, sig, id, now) => { if (sig) memory.set(sig, { id: id, until: now + Rules.REUSE_MS }); };
  Rules.answered = (memory, id) => { for (const [sig, k] of memory) if (k.id === id) memory.delete(sig); };
  Rules.ackBusy = (st) => !!st && st.phase === "sending";      // the control spins
  Rules.ackQuiet = (st) => !!st && st.phase === "received";    // "Sent to the Mac", nothing else blocked
  Rules.SENT_TEXT = "Sent to the Mac";

  // ---------- the phone and tablet quick controls: the tiles under the program picture (the data, not the markup)
  // -> { step: null (kept for callers), tiles: [{id, title, sub, on, enabled, act, args, local, kind}] }. `on` is a switch that is on (the tile
  // shows filled); kind "action" is a press with no state.
  // `macOnline` false: every tile that needs the Mac is faded and says why (K5.2). 
  Rules.tiles = (st, macOnline) => {
    const c = Rules.controls(st, macOnline);
    if (!c) return { step: null, tiles: [] };
    const on = c.macOnline, W = Rules.MAC_WAIT;
    const p = pres(st), pj = c.projector, tiles = [];
    if (pj) tiles.push({ id: "projector", title: pj.title || "Audience screen", sub: pj.lit ? "On" : "Off", on: !!pj.lit, enabled: c.projectorEnabled, act: "setProjector", args: { on: !pj.lit }, help: on ? pj.help || "" : W });
    tiles.push({ id: "joincard", title: "Join card", sub: st.showJoinCard ? "On" : "Off", on: !!st.showJoinCard, enabled: on, act: "setJoinCard", args: { on: !st.showJoinCard }, help: on ? "" : W });
    if (st.shownQuestion) tiles.push({ id: "clear", title: "Clear question", sub: String(st.shownQuestion.text || "").slice(0, 40), on: false, enabled: on, act: "clearQuestion", args: {}, kind: "action", help: on ? "" : W });
    tiles.push({ id: "note", title: "Feedback", sub: "Shared with the crew", on: false, enabled: true, local: "noteSheet", kind: "action" });   // notes work with the Mac offline
    const clip = Rules.clipState(st);
    tiles.push({ id: "clip", title: "Clip", sub: clip.available ? Rules.CLIP_SUB : clip.reason, help: on ? clip.reason || "" : W, on: false, enabled: on && clip.available, local: "clipSheet", kind: "action" });
    tiles.push({ id: "addslide", title: "Add slide", sub: "Photo, PDF or paste", on: false, enabled: on, local: "addSlide", kind: "action", help: on ? "" : W });
    tiles.push({ id: "presenter", title: "Add a presenter", sub: "Show a QR code", on: false, enabled: true, local: "addPresenter", kind: "action" });
    // No slide steppers here: presenting is screen share on the room screen only, so there are no slides to step.
    const step = null;
    return { step, tiles };
  };
  // The presenter's card in the Screen row and the "Room screen will show" preview: the Mac's live thumbnail when it sent one (`thumb` and
  // a `thumbRev` that bumps with each new picture), else a labelled placeholder that says why there is no picture.
  Rules.PRES_NONE = "No presenter yet";
  Rules.PRES_WAITING = "Waiting for the picture";
  Rules.PRES_STANDBY = "Standby \u00B7 not in the recording";
  // Which presenter cards draw the Mac's live picture: a presenter card that is not standing by (the Mac's picture is the on-air one).
  Rules.cardShowsLive = (c) => !!(c && c.isPresenter && c.standby !== true);
  Rules.cardSub = (c) => (c.onAir ? "Showing" : c.isPresenter ? (c.standby === true ? "Connected" : "Live from the presenter") : "Slide");
  Rules.presenterThumb = (st, card) => {
    const p = pres(st), c = card || ((st && st.slideCards) || []).find((x) => x.isPresenter) || {};
    if (c.standby === true) return { has: false, key: "", rev: 0, label: Rules.PRES_STANDBY };   // hot switch: connected, not feeding the room: no picture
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
    return (name ? name + " \u00B7 " : "") + "on the audience screen";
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


  // ---------- Sections (docs/specs/sections.md SC5 to SC8). A `section` record is one version of one section (`eid`): the highest `ver` wins and carries the full state.
  // The record (docs/specs/sections.md, API contract): {kind:"section", seq, id, ver, cid, by, at, takeNo, startMs, endMs (a manual end only), name, source, slot?, assignee, held, deleted, via}.
  // A held section (started while nothing recorded, SC8) has no time yet and starts at the next rec.start. Kept in store.sections, beside notes and messages; the store from recStore() gets the key lazily.
  Rules.NEEDS_SECTION = "Moderators can’t start sections.";
  Rules.canSection = (role) => role === "operator" || role === "host";
  Rules.SECTION_HELD = "Starts when recording starts.";
  Rules.SECTION_NAME_MAX = 60;
  Rules.cleanSectionName = (t) => String(t == null ? "" : t).replace(/\s+/g, " ").trim().slice(0, Rules.SECTION_NAME_MAX);
  const secNum = (v) => (typeof v === "number" && Number.isFinite(v) && v >= 0 ? v : null);
  Rules.sectionOfRecord = (rec) => {
    const id = String((rec && rec.id) || "");
    if (!id) return null;
    const start = secNum(rec.startMs);
    return { id, ver: Number(rec.ver) || 1, name: Rules.cleanSectionName(rec.name) || "Section", slot: rec.slot || null, source: rec.source === "manual" ? "manual" : "auto",
      startMs: start, endMs: secNum(rec.endMs), takeNo: Number(rec.takeNo) || 1, held: !!rec.held, deleted: !!rec.deleted, seq: rec.seq };
  };
  Rules.sectionIngest = (store, rec) => {
    const s = store || Rules.recStore(), x = Rules.sectionOfRecord(rec); if (!x) return s;
    const cur = (s.sections || {})[x.id];
    if (cur && cur.ver >= x.ver) return s;
    const last = Rules.isSeq(rec.seq) && Rules.seqGt(rec.seq, s.last) ? seqOf(rec.seq) : s.last;
    return Object.assign({}, s, { sections: Object.assign({}, s.sections || {}, { [x.id]: x }), last, any: true });
  };
  // The live sections in time order (held ones last).
  Rules.sectionsList = (store) => Object.values((store && store.sections) || {}).filter((x) => !x.deleted).sort((a, b) => (a.held - b.held) || (a.startMs || 0) - (b.startMs || 0));
  // "Now: <name>": the section the recording is in (the latest one started by `recMs`, not removed). Nothing recording: null. A held section reads as waiting.
  Rules.sectionNow = (store, recMs, recording) => {
    const list = Rules.sectionsList(store);
    if (!recording) { const held = list.find((x) => x.held); return held ? { name: held.name, held: true } : null; }
    let cur = null;
    for (const x of list) if (!x.held && x.startMs <= recMs + 500) cur = x;
    return cur ? { name: cur.name, held: false, startMs: cur.startMs } : null;
  };
  // The Sections block, the same words as the Mac's card (SectionConsoleRules): a heading, one plain line, the button, and a status line in secondary text.
  Rules.SECTIONS_TITLE = "Sections";
  Rules.SECTIONS_INTRO = "Split the recording into parts.";
  Rules.SECTION_BUTTON = "Start new section";
  // Before recording the button queues one (sections.md SC26): the same words on the Mac (SectionConsoleRules.queueHint).
  Rules.SECTION_QUEUE_HINT = "No section yet.";
  Rules.sectionPanel = (store, recMs, recording, open = true) => {
    const n = Rules.sectionNow(store, recMs, recording);
    let line;
    if (n && n.held) line = "\u201C" + n.name + "\u201D \u00B7 " + Rules.SECTION_HELD;
    else if (!recording) line = Rules.SECTION_QUEUE_HINT;
    else line = n ? "Now: " + n.name + (n.startMs != null ? " \u00B7 from " + Rules.formatClock(n.startMs) : "") : "No section yet.";
    return { enabled: !!open, line };
  };
  // The presenters of the room, for the New section picker: [{name, slot?}] from the Screen row's presenter cards (a standby one counts).
  // The person's `name` first (as the server's auto sections do): a lone presenter's card is titled "Presenter\u2019s screen", which names nobody.
  Rules.sectionPresenters = (st) => ((st && st.slideCards) || []).filter((c) => c.isPresenter)
    .map((c) => ({ name: Rules.cleanSectionName(c.name || (c.title === "Presenter\u2019s screen" ? "" : String(c.title || "").replace(/\s+screen$/i, ""))), slot: c.slot || null }))
    .filter((c) => c.name);
  Rules.sectionDefaultName = (store) => "Section " + (Rules.sectionsList(store).length + 1);
  Rules.sectionCall = (cid, name, slot, store) => { const body = { cid, name: Rules.cleanSectionName(name) || Rules.sectionDefaultName(store) }; if (slot >= 1 && slot <= 4) body.slot = slot; return body; };
  // Key S starts the New section sheet, outside text fields and with no modifier; moderators never.
  Rules.sectionKey = (key, mods, typing, role) => !typing && Rules.canSection(role) && !(mods && (mods.meta || mods.ctrl || mods.alt)) && String(key).toLowerCase() === "s";

  // ---------- Live truth (docs/specs/live-truth.md A to C): the room state the server pushes {host, ended, endedBy?, recording, takeNo, takes, pausedTotalMs, startedAt, pausedAt, now}.
  Rules.HOST_LOST_TEXT = "The host\u2019s Mac stopped responding. Anything recorded is safe on that Mac. Waiting for it to come back.";
  Rules.SESSIONS_LINK = "/app/sessions/";
  Rules.roomNorm = (m, localNow) => {
    if (!m || typeof m !== "object") return null;
    const n = (v) => (typeof v === "number" && Number.isFinite(v) ? v : null);
    return {
      host: m.host === "lost" ? "lost" : "live", ended: m.ended === true, endedBy: typeof m.endedBy === "string" ? m.endedBy : "",
      recording: m.recording === "on" || m.recording === "paused" ? m.recording : "off", takeNo: Number.isInteger(m.takeNo) ? m.takeNo : null,
      takes: Number.isInteger(m.takes) && m.takes >= 0 ? m.takes : (Number.isInteger(m.takeNo) ? m.takeNo : 0), pausedTotalMs: n(m.pausedTotalMs) || 0,
      startedAt: n(m.startedAt), pausedAt: n(m.pausedAt), skew: n(m.now) === null ? 0 : n(m.now) - (n(localNow) === null ? Date.now() : localNow),
    };
  };
  // Take time in ms from the room state: the server's clock (this browser's plus the skew taken at receipt). Frozen at pausedAt while paused; null with no open take.
  Rules.roomClockMs = (room, localNow) => {
    if (!room || room.recording === "off" || room.startedAt == null) return null;
    const at = room.recording === "paused" && room.pausedAt != null ? room.pausedAt : localNow + (room.skew || 0);
    return Math.max(0, at - room.startedAt - (room.pausedTotalMs || 0));
  };
  // Why notes and questions are shut: null when open (or no room state yet: an older server), else "lost" | "before" | "between".
  Rules.gatePhase = (room) => {
    if (!room) return null;
    if (room.host === "lost") return "lost";
    if (room.recording !== "off") return null;
    return room.takes > 0 ? "between" : "before";
  };
  Rules.GATE_TEXT = {
    note: { lost: "Notes are paused", before: "Notes open when the recording starts.", between: "Notes open again when recording restarts." },
    // A room's word for the same box. It opens with a recording: the Mac has nowhere to keep it before.
    feedback: { lost: "Feedback is paused", before: "Feedback opens when the recording starts.", between: "Feedback opens again when the recording restarts." },
    question: { off: "Questions are off.", lost: "Questions are paused", before: "Questions open when the recording starts.", between: "Questions open again when recording restarts." },
  };
  // The same for questions. A room that takes them any time (the Mac's snapshot says so) is shut only with its Questions off.
  Rules.questionPhase = (room, st) => (st && st.questionsAnytime ? (st.questionsOff ? "off" : null) : Rules.gatePhase(room));
  Rules.gateText = (phase, what) => (phase && Rules.GATE_TEXT[what] && Rules.GATE_TEXT[what][phase]) || "";
  // A new section while a take runs and the host is there (it starts now).
  Rules.canStartSection = (room, fallbackOn) => (room ? room.host !== "lost" && room.recording !== "off" : !!fallbackOn);
  // A section may be asked for at any time the host is there and the session is on: with no take running it is queued and opens the next take (SC26).
  Rules.canQueueSection = (room, fallbackOn) => (room ? room.host !== "lost" && !room.ended : !!fallbackOn);
  // A "Stop recording?" belongs to one take: its number (the service's) and when it began (the Mac's).
  Rules.takeNow = (room, st) => ({ no: room && room.recording !== "off" ? room.takeNo : null, at: (st && st.takeStartedAt) || null });
  // Over: nothing records, the number moved on, or (the gap between two takes missed) it began later. A pause moves the start by little.
  Rules.TAKE_DRIFT_MS = 10000;
  Rules.takeOver = (was, room, st) => {
    if (!Rules.recordWords(st).on) return true;
    const now = Rules.takeNow(room, st);
    if (was.no != null && now.no != null && now.no !== was.no) return true;
    return !!(was.at && now.at && Math.abs(now.at - was.at) > Rules.TAKE_DRIFT_MS);
  };
  // The ended screen: "Session ended", who ended it, and where to find it now.
  Rules.endedView = (body) => {
    const by = body && typeof body.endedBy === "string" && body.endedBy.trim() ? body.endedBy.trim().slice(0, 60) : "the host";
    return { title: "Session ended", text: by === "the host" ? "The host ended this session." : by + " ended this session.", link: Rules.SESSIONS_LINK, linkText: "Open in Sessions" };
  };

  Rules.who = (cohosts) => (cohosts || []).map((c) => c.label || c.name).join(", ");

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.CohostRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
