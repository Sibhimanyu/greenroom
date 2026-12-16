// Greenroom co-host page: the pure decisions (docs/specs/stage-cohost.md C5, C7). No DOM, no sockets, no clock of its own
// (every time is passed in), so they run under node too (server/questions/test/cohost-page.test.js).
"use strict";
(function (root) {
  const Rules = {};

  // ---------- layout and device
  Rules.BREAKPOINT = 900;
  Rules.layoutFor = (width) => (width >= Rules.BREAKPOINT ? "desktop" : "phone");
  // "phone" or "desktop", for the line "Joining from your phone". The server decides the label itself from the user agent.
  Rules.deviceKind = (ua, width, touchPoints) => {
    const s = String(ua || "");
    if (/iPhone|iPod|Android.*Mobile|Windows Phone/i.test(s)) return "phone";
    if (/iPad|Android/i.test(s) || ((touchPoints || 0) > 1 && /Macintosh/.test(s))) return width >= Rules.BREAKPOINT ? "desktop" : "phone";
    return "desktop";
  };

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
  Rules.failKind = (status) => (status === 404 ? "ended" : status === 403 ? "gone" : "retry");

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
    const parts = [type, a.action, a.cameraId, a.preset, a.slideId, a.questionId, a.knockId, a.micId, a.on !== undefined ? String(a.on) : undefined, a.to !== undefined ? String(a.to) : undefined];
    return parts.filter((x) => x !== undefined && x !== "").join(":");
  };
  Rules.NOTE_MAX = 2000;
  Rules.noteOk = (text) => { const t = String(text || "").trim(); return t.length >= 1 && t.length <= Rules.NOTE_MAX; };
  Rules.REPLY_MAX = 500;
  Rules.replyOk = (text) => String(text || "").trim().length <= Rules.REPLY_MAX;   // empty takes the reply back
  Rules.QUESTION_MAX = 280;   // the audience limit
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
  // Notes and markers need a take that is open, rolling or paused (the Mac's NotesRules.block). The reason, or null.
  Rules.NOTES_BLOCK = "Start recording to add notes.";
  Rules.notesBlock = (st) => (st && st.recording && !st.saving ? null : Rules.NOTES_BLOCK);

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
    const onScreen = on ? row(on, [act("answered", "Answered", true), act("hide", "Hide")], [],
      [on.name || "", votes(on), on.shownAt != null ? "up " + Rules.upFor(on.shownAt, nowMs) : ""]) : null;
    const open = live.filter((q) => (q.status === "new" || q.status === "shown") && !(on && q.id === on.id))
      .sort((a, b) => (view.mode === "top" && (a.votes || 0) !== (b.votes || 0) ? (b.votes || 0) - (a.votes || 0) : newer(a, b)))
      .map((q) => row(q, [act("show", "Show", true), btn("reply", q.reply ? "Edit reply" : "Reply")], [act("answered", "Mark answered"), act("remove", "Delete")],
        [q.name || "", votes(q), Rules.ago(q.created, nowMs)]));
    const answered = live.filter((q) => q.status === "answered")
      .sort((a, b) => {
        const x = a.answeredAt, y = b.answeredAt;
        if (x != null && y != null && x !== y) return y - x;
        if (x != null && y == null) return -1;
        if (x == null && y != null) return 1;
        return newer(a, b);
      })
      .map((q) => row(q, [], [act("reopen", "Reopen"), act("show", "Show again"), act("remove", "Delete")], [q.name || "", Rules.answeredLabel(q, opts)]));
    return {
      openCount: open.length + (onScreen ? 1 : 0), answeredCount: answered.length, onScreen, open, answered,
      showsSwitch: view.showsSwitch, mode: view.mode, showsVotes: view.showsVotes,
    };
  };
  Rules.questionEmpty = (pile, total) => (total === 0 ? "No questions yet." : pile === "open" ? "No open questions." : "Nothing answered yet.");

  // The newest snapshot wins; each one is complete, so a gap or a rev that goes backwards just replaces it.
  Rules.takeState = (current, rev, state) => (!current || !Number.isInteger(rev) || rev !== current.rev ? { rev, state } : current);

  Rules.who = (cohosts) => (cohosts || []).map((c) => c.label || c.name).join(", ");

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.CohostRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
