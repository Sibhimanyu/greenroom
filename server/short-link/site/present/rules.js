// Greenroom presenter page: the pure decisions (docs/specs/stage-webrtc.md). No DOM, no sockets, so they run under node
// as well (server/questions/test/present.test.js). Since 2026-12-16 the page has one way to present: the laptop screen on the room
// screen. The link, own-tab, share-your-screen and upload paths and their rules are gone.
"use strict";
(function (root) {
  const Rules = {};

  // The browser's family from its user agent: "edge", "chrome", "firefox", "safari" or "other".
  Rules.browserOf = function (ua) {
    ua = String(ua || "");
    if (/Edg\//.test(ua)) return "edge";
    if (/Firefox\//.test(ua) || /FxiOS\//.test(ua)) return "firefox";
    if (/Chrome\//.test(ua) || /CriOS\//.test(ua)) return "chrome";
    if (/Safari\//.test(ua)) return "safari";
    return "other";
  };

  // What to tell the presenter when getDisplayMedia fails ("" = say nothing). Cancelling the picker and a refusal look the same to
  // the page (NotAllowedError), so only what is clearly the system's refusal shows an error: macOS Screen Recording off
  // (Chrome says "by system") or a SecurityError. Everything cancel-like (AbortError, a plain NotAllowedError) stays quiet.
  Rules.SCREEN_RECORDING_HELP = "Your browser isn\u2019t allowed to record the screen. Allow it in System Settings \u203A Privacy & Security \u203A Screen Recording, then quit and reopen your browser.";
  Rules.SCREEN_RECORDING_SETTINGS = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture";
  Rules.SCREEN_RECORDING_OTHER = "Your computer didn\u2019t let the browser record the screen. Check its privacy settings, then try again.";
  Rules.shareFailureText = function (err, again, platform) {
    const name = err && err.name, msg = String((err && err.message) || "");
    if (name === "AbortError") return "";
    if (name === "SecurityError" || (name === "NotAllowedError" && /system/i.test(msg))) return platform && platform !== "mac" ? Rules.SCREEN_RECORDING_OTHER : Rules.SCREEN_RECORDING_HELP;
    if (name === "NotAllowedError") return "";
    return "Could not share your screen" + (msg ? ": " + msg : ".") + " " + again;
  };

  // The session code as typed: digits only (owner, 2026-12-15); spaces and dashes are forgiven. At most 6, always a string.
  Rules.cleanCode = function (input) {
    return String(input == null ? "" : input).replace(/[^0-9]/g, "").slice(0, 6);
  };
  // As shown to people: "483 920".
  Rules.groupCode = function (input) {
    const c = Rules.cleanCode(input);
    return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c;
  };
  // The "Your name" the host sees when you knock: control characters out, spaces collapsed, at most 40 characters.
  Rules.NAME_MAX = 40;
  Rules.cleanName = function (input) {
    return String(input == null ? "" : input).replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, " ").replace(/\s+/g, " ").trim().slice(0, Rules.NAME_MAX).trim();
  };
  // The name is required (owner, 2026-12-20): "" when it is fine, else the plain words to show under the field. Same words for the server's name_required.
  Rules.NAME_MSG = "Enter your name so the host knows who is knocking.";
  Rules.nameProblem = function (input) { return Rules.cleanName(input) ? "" : Rules.NAME_MSG; };
  // What the page shows for each answer to a knock (S12.3). `again` says whether Try again is offered.
  Rules.KNOCK_WAIT_MS = 130000;   // the server expires a knock at 2 minutes; this is the page's own backstop
  Rules.knockView = function (state) {
    if (state === "declined") return { title: "The host didn\u2019t let you in.", again: true };
    if (state === "expired") return { title: "No answer from the host. Try again.", again: true };
    return { title: "Waiting for the host to let you in\u2026", again: false };
  };
  // ---------- A Rooms room (day 19): name and "Share my screen", one waiting screen, live. Only when GET .../mode says `room: true`;
  // anything else (an everyday session, an older service, no answer) keeps the flow above and below, unchanged.
  Rules.isRoomAnswer = (status, body) => status === 200 && !!body && body.room === true;
  Rules.ROOM_PEEK_MS = 2500;    // the code form: how long a press waits for that answer before carrying on as an everyday session
  Rules.ROOM_KNOCK_MS = 2 * 60 * 1000;   // a knock the host has not answered is dropped by the service after this
  Rules.ROOM_CAPS_MS = 4000;    // let in and connected: how long the screen waits for the Mac's word before going on
  // A knock still waiting is used again (reload, Cancel, a second tab), so one person is one knock and one row at the Mac.
  Rules.roomKnock = function (kept, o) {
    if (!kept || !o || typeof kept.token !== "string" || !kept.token) return "";
    if (kept.code !== o.code || kept.name !== o.name || !(o.now - kept.at >= 0 && o.now - kept.at < Rules.ROOM_KNOCK_MS)) return "";
    return kept.token;
  };
  // What GET .../knock says about that token: keep waiting, rejoin without knocking, or knock afresh.
  Rules.roomKnockNext = (status, state) => (status === 200 && state === "pending" ? "wait" : status === 200 && state === "allowed" ? "rejoin" : "fresh");
  Rules.ROOM_ENDED_LINE = "Sharing stopped before the host let you in. Share again when you are ready.";
  Rules.ROOM_ELSEWHERE_LINE = "You are asking from another tab. Carry on there.";
  // A room's screens before live: one screen that changes in place (day 21). `state`: "name" | "again" (a reload while this laptop's
  // knock waits: the name is not asked twice) | "waiting" | "connecting" | "problem" | "turnedaway" | "noanswer". A title, then the
  // name field or one `line`, one `button` ("" = none), `leave` (the second thing: a soft button when `soft`), `small` under it all.
  // `again`: offer "Try again".
  // `limited`: Safari or Firefox, which share a screen and nothing more: said before the press, small.
  Rules.roomStep = function (state, letIn, platform, limited) {
    const v = roomStepFor(state, letIn, platform);
    if (limited && v.button === "Share my screen") v.small = [v.small, "Chat and the audience screen need Ulaa, Chrome or Edge."].filter(Boolean).join(" ");
    return v;
  };
  const roomStepFor = function (state, letIn, platform) {
    const s = (title, more) => Object.assign({ title, line: "", field: false, button: "", leave: "Use a different code", soft: false, small: "", again: false }, more);
    const hidden = letIn ? "You\u2019re already let in. Your screen shows as soon as you pick it." : "Nothing is shown until the host lets you in.";
    if (state === "waiting") return s("Waiting for the host", { line: "They\u2019ll let you in in a moment.", leave: "Cancel", soft: true });
    if (state === "connecting") return s("Connecting", { line: "Your screen is not shown yet", leave: "Cancel", soft: true });
    if (state === "offline") return s("You\u2019re offline", { line: "Reconnecting\u2026", leave: "Cancel" });
    if (state === "problem") return s("Can\u2019t reach the Mac", { line: "Your screen is not shown yet", leave: "Cancel", again: true });
    if (state === "turnedaway") return s("The host didn\u2019t let you in", { line: "You can ask again.", button: "Ask again" });
    if (state === "noanswer") return s("No answer from the host", { line: "Ask again when they are ready.", button: "Ask again" });
    // Day 27: the host's Mac is gone. One calm screen; the picked screen stays on this laptop.
    if (state === "hostgone") return s("Waiting for the host", { line: "Their Mac lost its connection. Nobody can see your screen right now.", leave: "Leave", soft: true });
    if (state === "reconnecting") return s("Reconnecting\u2026", { line: "Your screen is not shown yet", leave: "Cancel", soft: true });
    // Day 27: the link a presenter copied to carry on in another browser, and the browser they left.
    if (state === "takeover") return s("Share your screen", { line: "Your other browser stops sharing when this one starts.", button: "Share my screen" });
    if (state === "moved") return s("You\u2019re presenting from the other browser", { line: "This tab has stopped sharing." });
    if (state === "left") return s("You left", { line: "Your screen is not shared.", button: "Share my screen" });
    if (state === "again") return s("Share your screen again", { line: hidden, button: "Share my screen" });
    // Linux opens a picker of the system's own: said before the first press too, not only on "Share again".
    return s("What\u2019s your name?", { field: true, button: "Share my screen", small: platform === "linux" ? hidden + " " + Rules.SHARE_ONLY_LINUX : hidden });
  };
  // The picture over each of those screens: the presenter's lectern, waiting, gone. None where the host said no.
  Rules.roomPicture = function (state) {
    if (state === "waiting" || state === "connecting" || state === "reconnecting" || state === "problem" || state === "offline" || state === "hostgone") return "coffee-break";
    if (state === "turnedaway" || state === "noanswer") return "";
    return state === "left" || state === "moved" ? "empty-chair" : "lectern";
  };
  // A room's presenter who is waiting: the line while Greenroom can't be reached, and the room closing under them.
  Rules.UNREACHED_LINE = "Can\u2019t reach Greenroom. Trying again.";
  Rules.ROOM_CLOSED_LINE = "This room has closed";
  Rules.HOST_ASK_MS = 3000;            // a lost host is asked about this often, quietly
  Rules.ROOM_PROBLEM_MS = 25000;       // a link down this long, with the service still hearing the Mac: only then is it a problem
  // Chrome's picker closed without a screen: cancelling says nothing, anything else says why.
  // `ms`: from the press to the refusal. Under half a second no picker can have been answered: the browser is set to refuse.
  Rules.SHARE_BLOCKED_LINE = "Your browser is blocking screen sharing for this page. Allow it in the browser\u2019s settings for this site.";
  Rules.roomPickerLine = (err, platform, ms) => {
    if (!err || (err.name !== "NotAllowedError" && err.name !== "AbortError") || /system/i.test(String(err.message || ""))) return Rules.shareFailureText(err, "Press Share my screen and pick your screen in the list.", platform);
    return err.name === "NotAllowedError" && ms < 500 ? Rules.SHARE_BLOCKED_LINE : "";
  };
  Rules.roomGoLive = (o) => !!o && o.controlOpen === true && (o.capsKnown === true || !!o.mode || o.liveFor >= Rules.ROOM_CAPS_MS);
  Rules.isCode = function (c) { return /^[0-9]{6}$/.test(String(c || "")); };

  // A code arriving in the address is checked with the server (GET /api/questions/code/:code) before the page uses it. `wanted` is the
  // kind this page takes ("presenter" for Present, "audience" for Ask; the server's old word "team" counts as "presenter" for one release). "" when the code fits; else the short error to show.
  Rules.codeProblem = (wanted, status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (body && body.ended) return body.room ? "That code has ended." : "That session has ended. Ask the host for the new code.";
    if (status !== 200 || !body) return "That code is not valid. Check it in Greenroom.";
    const kind = body.kind === "team" ? "presenter" : body.kind, want = wanted === "team" ? "presenter" : wanted;
    if (kind === want) return "";
    return kind === "audience" ? "That code is for asking questions. Use the presenter code from Greenroom." : "That code is for presenters. Use the audience code to ask a question.";
  };

  // The lines of this page that say "session", as a room says them. Only a page that knows it is in a room asks.
  Rules.said = function (line, room) {
    if (!room) return line;
    const WORDS = {
      "Session ended. Thank you.": "The room closed. Thank you.",
      "That session has ended. Enter the new code from the host.": "That room has closed. Enter the new code from the host.",
      "That session has ended. Ask the host for the new code.": "That room has closed. Ask the host for the new code.",
      "That code is not valid. Check it in Greenroom.": "That code is not valid. Check it with the host.",
      "The host ended the session.": "The host closed the room.",
      "Another presenter took over, or this code was replaced. Type the code again.": "You\u2019re no longer presenting. Press Share my screen to ask again.",
      "The host needs to let you in again. Enter the code to ask again.": "The host needs to let you in again. Press Share my screen.",
      "The host started a new session. Enter the code to ask to join again.": "The host opened the room again. Enter the code to ask to join.",
    };
    return Object.prototype.hasOwnProperty.call(WORDS, line) ? WORDS[line] : line;
  };
  // "Back on the audience screen": the screen went from off to on while sharing. In a room, only if it had been on in this share.
  Rules.backDue = (o) => !!(o.soLive && o.eff === true && o.was === false && (!o.room || o.wasOn));

  // Reconnect delay for attempt n (0-based): 0.5 s doubling to 5 s.
  Rules.backoff = function (n) { return Math.min(5000, 500 * Math.pow(2, Math.max(0, n))); };

  // A server restart drops the room (docs/specs/stage-webrtc.md S22): the page knocks again with the same code, asking every
  // 3 s for up to 90 s while the Mac makes the room again, then says the code no longer works.
  Rules.vanishGraceMs = 90000;
  Rules.vanishRetryMs = 3000;
  Rules.vanishedStillWaiting = function (until, now) { return until > 0 && now < until; };

  // A room is gone only after three 404s in a row over at least 3 s. A 503 ("could not ask"), another server error or no network says nothing;
  // any other answer starts the count again. goneStep(state, status, now) -> the next state ({n, since, gone}) or null.
  Rules.GONE_404S = 3;
  Rules.GONE_MS = 3000;
  Rules.goneStep = function (state, status, now) {
    if (status === 404) {
      var n = (state ? state.n : 0) + 1, since = state ? state.since : now;
      return { n: n, since: since, gone: n >= Rules.GONE_404S && now - since >= Rules.GONE_MS };
    }
    return !status || status === 429 || status >= 500 ? state : null;
  };

  // A knock that found no room. A code just typed is answered at once; a reconnect waits for three in a row, and a room
  // page then treats it as the poll does: the service restarted and the host's Mac is making the room again.
  Rules.knockMissed = function (seen, firstJoin, vanishedUntil, roomPage) {
    if (firstJoin) return "over";
    if (!seen || !seen.gone) return "retry";
    return roomPage && !vanishedUntil ? "vanished" : "over";
  };

  // Where a peer connection state means "lost" (reconnect) rather than "still trying".
  Rules.isLost = function (state) { return state === "failed" || state === "closed" || state === "disconnected"; };

  // Server bye -> what to tell the presenter and whether to rejoin. A bye from the Mac has no reason.
  Rules.byeAction = function (data) {
    const reason = data && data.reason;
    if (reason === "replaced") return { rejoin: false, message: "Another presenter took over." };
    if (reason === "ended") return { rejoin: false, message: "The host stopped your share." };
    if (reason === "removed") return { rejoin: false, message: "The host removed you from presenting." };
    if (reason === "closed") return { rejoin: false, message: "The host ended the session." };
    if (reason === "room-screen") return { rejoin: false, message: "The host switched the audience screen to the presenter\u2019s laptop. You\u2019re no longer needed on stage." };
    if (reason === "rotated") return { rejoin: false, message: "The host started a new session. Enter the code to ask to join again." };
    return { rejoin: false, message: "Greenroom ended the presentation." };
  };

  // ---------- Live truth (docs/specs/stage-webrtc.md, live-truth plan A, B, E): what the Mac's room state means for this page.
  Rules.HOST_LOST_LINE = "The host\u2019s Mac stopped responding. Anything recorded is safe on that Mac. Waiting for it to come back.";
  Rules.ENDED_LINE = "Session ended. Thank you.";
  Rules.STALE_LINE = "That session has ended. Enter the new code from the host.";
  Rules.STREAM_DEAD_MS = 12000;   // the server pings every 5 s: 12 s of silence and the stream is dead
  Rules.streamDead = function (lastAt, now) { return lastAt > 0 && now - lastAt >= Rules.STREAM_DEAD_MS; };
  // The `room` event / GET .../state object -> the cleaned view, or null when it is not one.
  Rules.roomView = function (r) {
    if (!r || typeof r !== "object") return null;
    const rec = r.recording === "on" || r.recording === "paused" ? r.recording : "off";
    return { host: r.host === "lost" ? "lost" : "live", ended: r.ended === true, endedBy: typeof r.endedBy === "string" ? r.endedBy : "", recording: rec, takeNo: Number.isInteger(r.takeNo) ? r.takeNo : null };
  };
  // What the page does about a room view: "end" (stop the share, show Session ended), "lost" (banner, share keeps running), "ok".
  Rules.roomAction = function (view) { return !view ? "ok" : view.ended ? "end" : view.host === "lost" ? "lost" : "ok"; };
  // A bye reason that is the end of the session itself (the others keep their own words and flow).
  Rules.byeIsEnd = function (data) { return !!(data && data.reason === "closed"); };
  // A remembered code is checked with GET .../mode before it is shown: 404 means the room is gone ("gone"); a network failure or any other answer
  // keeps the code ("keep": we cannot tell, and the join will say).
  Rules.codeCheck = function (status) { return status === 404 ? "gone" : "keep"; };
  // Which remembered codes to check, first wins: the link (#code or ?c=), then the stored one. Never more than one, never an invalid one.
  Rules.rememberedCode = function (hash, query, saved) {
    const list = [hash, query, saved].map((x) => Rules.cleanCode(x)).filter((x) => Rules.isCode(x));
    return list[0] || "";
  };

  // Splits `size` bytes into [start, end) chunks of at most `max` bytes (the still channel's 16 KB).
  Rules.chunks = function (size, max) {
    const out = [];
    for (let at = 0; at < size; at += max) out.push([at, Math.min(size, at + max)]);
    return out;
  };

  // Largest 1080p30 picture (S11 contract): the scale that brings a captured size inside 1920x1080, never up.
  // What to ask getDisplayMedia for (owner, 2026-12-15: sharp text): the full 1920x1080 as the ideal, never more than it.
  Rules.captureVideo = function (extra) {
    return Object.assign({ frameRate: { ideal: 60, max: 60 }, width: { ideal: 1920, max: 1920 }, height: { ideal: 1080, max: 1080 } }, extra || {});
  };
  // The room display shows the capture itself, so it is asked for at the screen's own pixels (owner, 2026-12-16: the 1080p cap made
  // it blurry full screen): ideal = screen size x pixel ratio, no max. A bad reading falls back to the 1080p ask.
  Rules.roomCaptureVideo = function (screen, extra) {
    const dpr = screen && screen.dpr > 0 ? screen.dpr : 1, w = Math.round((screen && screen.width || 0) * dpr), h = Math.round((screen && screen.height || 0) * dpr);
    if (!(w > 0 && h > 0)) return Rules.captureVideo(extra);
    return Object.assign({ frameRate: { ideal: 60, max: 60 }, width: { ideal: Math.max(w, 1920) }, height: { ideal: Math.max(h, 1080) } }, extra || {});
  };
  // Text on a screen: keep the pixels, drop frames before resolution.
  Rules.CONTENT_HINT = "text";
  Rules.DEGRADATION = "maintain-resolution";

  // The `stats` control message from two outbound-rtp readings (entries as Chrome's getStats gives them) `seconds` apart.
  Rules.statsMessage = function (cur, prev, seconds, scale, cap) {
    if (!cur) return null;
    const dt = seconds > 0 ? seconds : 5;
    const bytes = Math.max(0, (cur.bytesSent || 0) - ((prev && prev.bytesSent) || 0));
    return {
      type: "stats", w: cur.frameWidth || 0, h: cur.frameHeight || 0, fps: Math.round(cur.framesPerSecond || 0),
      limit: cur.qualityLimitationReason || "none", limits: cur.qualityLimitationDurations || {},
      target: Math.round((cur.targetBitrate || 0) / 1000), kbps: Math.round(bytes * 8 / 1000 / dt),
      encoder: cur.encoderImplementation || "", scale: scale || 1,
      capture: { w: (cap && cap.w) || 0, h: (cap && cap.h) || 0, fps: (cap && cap.fps) || 0, surface: (cap && cap.surface) || "", cfgW: cur.frameWidth || 0, cfgH: cur.frameHeight || 0, latency: "", mode: "" },
      small: !!(cap && Rules.captureSmall(cap.frameW || cap.w, cap.frameH || cap.h)),
    };
  };

  Rules.scaleDown = function (w, h) {
    if (!w || !h) return 1;
    return Math.max(1, w / 1920, h / 1080);
  };

  // ---------- Steady video over the data link (docs/specs/stage-webrtc.md S15)
  // The shared picture is encoded here with WebCodecs (H.264, fixed bitrate) and sent on the reliable "video" data channel; the
  // Mac decodes it with VideoToolbox. The WebRTC media track stays as the fallback. Only one path carries pictures at a time.
  const VIDEO = Rules.VIDEO = {
    MESSAGE_MAX: 16 * 1024,        // one data channel message, header included
    HEADER: 20,                    // seq u32, flags u8, reserved u8, index u16, timestamp u64 (microseconds), total u32; big-endian
    KEY: 1,                        // flags bit 0
    MAX_W: 1920, MAX_H: 1080, MAX_FPS: 60,
    BASE_BITRATE: 5e6,             // 5 Mbps at 1920x1080 at 30 fps (8 Mbps at 60: the 60 step's multiplier); the link is the limit, not the codec
    MIN_BITRATE: 1.5e6,            // smallest "full" bitrate for a small picture
    FLOOR_BITRATE: 1e6,            // no step goes below this
    KEY_EVERY_MS: 2000,
    BUFFER_LIMIT: 256 * 1024,      // skip a frame (before encoding) while this much waits in the channel: about 0.4 s at 5 Mbps
    BACKED_MS: 2000,               // backed up this long: one step down
    CALM_MS: 15000,                // calm this long: one step up
    MAX_FRAME: 8 * 1024 * 1024,
  };

  // The ladder, best first: frame rate falls first (60, 30, 20, 15), then bitrate (never below the floor); resolution changes
  // only once the bitrate is already at the floor. Step 0 is 60 fps with 1.6x the bitrate (8 Mbps at 1080p), only used while the
  // Mac asks for 60 (the Projector is open, the connection is great: `Rules.targetFps`); otherwise the ladder starts at step 1.
  const LADDER = [
    { fps: 60, bitrate: 1.6, scale: 1 }, { fps: 30, bitrate: 1, scale: 1 }, { fps: 20, bitrate: 1, scale: 1 }, { fps: 15, bitrate: 1, scale: 1 },
    { fps: 15, bitrate: 0.7, scale: 1 }, { fps: 15, bitrate: 0.5, scale: 1 }, { fps: 15, bitrate: 0.35, scale: 1 },
    { fps: 15, bitrate: 0.35, scale: 0.75 }, { fps: 12, bitrate: 0.35, scale: 0.5 },
  ];
  Rules.LADDER_SIZE = LADDER.length;
  // Bitrate for a picture of this size at ladder step `step`: 5 Mbps at 1080p, in proportion to the pixels below it, never under
  // the floor.
  Rules.videoBitrate = function (w, h, step) {
    const l = LADDER[Math.max(0, Math.min(LADDER.length - 1, step | 0))];
    const full = Math.min(VIDEO.BASE_BITRATE, Math.max(VIDEO.MIN_BITRATE, VIDEO.BASE_BITRATE * (w * h) / (VIDEO.MAX_W * VIDEO.MAX_H)));
    return Math.round(Math.max(VIDEO.FLOOR_BITRATE, full * l.bitrate));
  };
  // The frame rate the page aims for (docs/specs/stage-webrtc.md S18). `macFps` is what the Mac's `caps` says (60 only while its
  // Projector is open); the connection check's verdict may cap it: only a great (or not yet judged) connection keeps 60. Mirrors
  // `ProjectorPacing.targetFPS` on the Mac.
  // `standby` (several presenters, this one not on air): 2 fps, whatever else.
  Rules.targetFps = function (macFps, verdict, standby) { return standby === true ? 2 : macFps >= 60 && (!verdict || verdict === "great") ? 60 : 30; };
  // Hot switch between presenters (the Mac lets in up to 4; one is on air, the rest stand by). `caps.standby` is present only when
  // several presenters are possible. A standby page sends a small, slow picture so the next switch is instant.
  Rules.STANDBY = { width: 320, fps: 2, bitrate: 150000 };
  Rules.roleState = function (caps) { return caps && typeof caps.standby === "boolean" ? (caps.standby ? "standby" : "onair") : ""; };
  Rules.roleWords = function (state) {
    if (state === "standby") return { badge: "Standing by", line: "You\u2019re connected. The host will put you on." };
    if (state === "onair") return { badge: "On air", line: "" };
    return { badge: "", line: "" };
  };
  // After a hot switch (owner 2026-12-20): what the page says to a presenter whose role just changed, replacing the standby line until the next change.
  Rules.ROLE_OFF = "You\u2019re off the audience screen now.";
  Rules.ROLE_IN = "You\u2019re in the recording.";
  Rules.roleChangeLine = function (was, now) {
    if (was === "onair" && now === "standby") return Rules.ROLE_OFF;
    if (was === "standby" && now === "onair") return Rules.ROLE_IN;
    return "";
  };
  // The standby picture for a source of srcW x srcH: at most 320 wide, even numbers, never larger than the source, shape kept.
  Rules.standbyLevel = function (srcW, srcH) {
    const S = Rules.STANDBY;
    if (!(srcW > 0) || !(srcH > 0)) return { fps: S.fps, size: null, bitrate: S.bitrate };
    const k = Math.min(1, S.width / srcW);
    return { fps: S.fps, size: { w: Math.max(2, Math.floor(srcW * k / 2) * 2), h: Math.max(2, Math.floor(srcH * k / 2) * 2) }, bitrate: S.bitrate };
  };
  // The best ladder step for a target: 60 starts at step 0, 30 at step 1.
  Rules.startStep = function (fps) { return fps >= 60 ? 0 : 1; };
  // The step after the target changed from `oldFps` to `newFps`: a ceiling moves the step only when the target no longer
  // allows it (down) or when the sender was at the old best (up); a sender that had stepped further down stays where it is.
  Rules.stepAfterTarget = function (step, oldFps, newFps) {
    const lo = Rules.startStep(newFps);
    if (step < lo) return lo;
    if (newFps > oldFps && step === Rules.startStep(oldFps)) return lo;
    return step;
  };
  // What the track fallback may send (RTCRtpSender encoding): 6 Mbps at 30 fps, 9 at 60.
  Rules.trackTune = function (fps, standby) { if (standby === true) return { maxBitrate: Rules.STANDBY.bitrate + 100000, maxFramerate: Rules.STANDBY.fps }; return fps >= 60 ? { maxBitrate: 9000000, maxFramerate: 60 } : { maxBitrate: 6000000, maxFramerate: 30 }; };
  Rules.videoStep = function (step) { return LADDER[Math.max(0, Math.min(LADDER.length - 1, step | 0))]; };
  // A size inside 1920x1080 at `scale`, even numbers (H.264), never larger than the source.
  Rules.fitSize = function (w, h, scale) {
    if (!(w > 0) || !(h > 0)) return null;
    const k = Math.min(1, VIDEO.MAX_W / w, VIDEO.MAX_H / h) * (scale || 1);
    return { w: Math.max(2, Math.floor(w * k / 2) * 2), h: Math.max(2, Math.floor(h * k / 2) * 2) };
  };
  // Which way to get frames: MediaStreamTrackProcessor (Chrome, Edge), else a <video> element drawn through VideoFrame
  // (Safari, Firefox); null when this browser cannot encode, and the track path is used.
  Rules.frameSource = function (env) {
    if (!env || !env.videoEncoder || !env.videoFrame) return null;
    if (env.trackProcessor) return "processor";
    if (env.videoElement) return "video";
    return null;
  };
  Rules.avcCodecs = function (w, h) { return w * h > 1280 * 720 ? ["avc1.64002A", "avc1.640028", "avc1.42E028"] : ["avc1.64001F", "avc1.42E01F"]; };   // High 4.2 (1080p60), High 4.0, then Baseline
  // The encoder settings to try, best first (owner, 2026-12-15: soft text). Screen text is mostly still, and a "realtime" encoder
  // spends almost nothing on a still picture (0.4-0.8 Mbps of a 5 Mbps target), so the text between key frames is soft.
  // "quality" latency lets the encoder use the target for sharpness (a slide is not a video call: tens of ms more is fine) and
  // "variable" bitrate lets it spend more on a scroll and less on a still. Per-frame quantizer mode is left out: browsers give
  // it to software H.264 only, which would put 1080p text encoding on the presenter's CPU. Hardware first, then software; the
  // plain realtime setting stays as the last resort so an encoder that refuses "quality" still works.
  Rules.encoderConfigs = function (w, h, bitrate, fps) {
    const out = [];
    for (const codec of Rules.avcCodecs(w, h)) {
      for (const [latencyMode, hardwareAcceleration] of [["quality", "prefer-hardware"], ["realtime", "prefer-hardware"], ["quality", "no-preference"], ["realtime", "no-preference"]]) {
        out.push({ codec, width: w, height: h, bitrate, framerate: fps, bitrateMode: "variable", latencyMode, avc: { format: "avc" }, hardwareAcceleration });
      }
    }
    return out;
  };
  // An encoder can be set up, take frames and never give one back (Safari, 2026-12-16: no error either). After SILENT_MS without
  // a picture the next settings are tried, and after ENCODER_TRIES the media track takes over: "next" or "track".
  Rules.SILENT_MS = 1500;
  Rules.ENCODER_TRIES = 3;
  Rules.silentEncoder = function (tries) { return tries >= Rules.ENCODER_TRIES ? "track" : "next"; };
  // The picture behind a question or the join card is dimmed, once, while either is up (owner, 2026-12-16).
  Rules.dims = function (up) { return !!(up && (up.question || up.join)); };
  // A capture this small is shown small to the room (owner, 2026-12-15: a 640x413 capture). Under 1280x720 worth of pixels. It
  // rides on the `stats` message so the Mac's card can say so; a whole screen that arrives small is asked for again (`regrab`).
  Rules.captureSmall = function (w, h) { return w > 0 && h > 0 && w * h < 1280 * 720; };
  // The size a whole-screen capture should have: the screen in device pixels, fitted inside 1920x1080, never scaled up.
  Rules.screenCaptureSize = function (screenW, screenH, dpr) {
    const pw = screenW * (dpr || 1), ph = screenH * (dpr || 1);
    if (!(pw > 0 && ph > 0)) return null;
    const k = Math.min(1, 1920 / pw, 1080 / ph);
    return { w: Math.round(pw * k), h: Math.round(ph * k) };
  };
  Rules.REGRAB_TRIES = 2;       // asks for full size, then quietly nothing
  Rules.REGRAB_BELOW = 0.75;    // a capture under this share of the expected width is "well under"
  Rules.REGRAB_WAIT_MS = 2000;  // between asks, so the browser has time to hand over bigger frames
  // What to do about a capture's size: "ok" (fine, or not a whole screen), "ask" (apply constraints for `size`) or "giveUp"
  // (asked `tries` times already; say nothing more). `tries` counts asks since the size was last fine.
  Rules.regrab = function (o) {
    if (!o || o.surface !== "monitor" || !(o.capW > 0)) return { action: "ok" };
    const want = Rules.screenCaptureSize(o.screenW, o.screenH, o.dpr);
    if (!want || o.capW >= want.w * Rules.REGRAB_BELOW) return { action: "ok" };
    if ((o.tries || 0) >= Rules.REGRAB_TRIES) return { action: "giveUp" };
    return { action: "ask", size: want };
  };
  // The constraints for that ask: the size as the ideal (no max, which Safari reads as a reason to pick a small preset) and the
  // frame rate that is wanted now.
  Rules.regrabConstraints = function (size, fps) {
    return { frameRate: { ideal: fps || 30, max: fps || 30 }, width: { ideal: size.w }, height: { ideal: size.h } };
  };
  // Which of the first-start marks (ms since the code was entered, or null) are in, in order, as `{"type":"timing"}`.
  Rules.TIMING_MARKS = ["knock", "allowed", "ice", "channels", "picked", "hello", "firstFrame", "config", "firstEncoded"];
  Rules.timingMessage = function (marks, extra) {
    const ms = {};
    for (const k of Rules.TIMING_MARKS) if (marks && marks[k] != null) ms[k] = Math.round(marks[k]);
    return Object.assign({ type: "timing", ms }, extra || {});
  };
  // Is this frame due for the encoder at `fps`? (a little early is fine: the source clock is not exact)
  Rules.frameDue = function (lastMs, nowMs, fps) { return !(lastMs > 0) || nowMs - lastMs >= 1000 / Math.max(1, fps) - 4; };
  // A delta frame is skipped (before encoding) while the channel is backed up; a key frame never is.
  Rules.feedAction = function (o) { return !o.key && o.buffered > VIDEO.BUFFER_LIMIT ? "skip" : "encode"; };
  Rules.keyDue = function (forced, lastKeyMs, nowMs) { return !!forced || !(lastKeyMs > 0) || nowMs - lastKeyMs >= VIDEO.KEY_EVERY_MS; };
  // Called every 0.5 s with the channel's backlog. `st` = { backedSince, calmSince } (0 = not started), returns the new state and
  // the move: "down" after BACKED_MS of backlog, "up" after CALM_MS without any.
  Rules.stepDecision = function (st, buffered, now, step, minStep) {
    const backed = buffered > VIDEO.BUFFER_LIMIT / 2;
    let { backedSince, calmSince } = st;
    let move = "hold";
    if (backed) {
      calmSince = 0; if (!backedSince) backedSince = now;
      if (now - backedSince >= VIDEO.BACKED_MS && step < LADDER.length - 1) { move = "down"; backedSince = now; }
    } else {
      backedSince = 0; if (!calmSince) calmSince = now;
      if (now - calmSince >= VIDEO.CALM_MS && step > (minStep | 0)) { move = "up"; calmSince = now; }
    }
    return { state: { backedSince, calmSince }, move };
  };

  // The wire: every message is [header][payload bytes]. A frame is cut into messages of at most MESSAGE_MAX; each carries the
  // same seq, flags, timestamp and total frame length, and its own index.
  Rules.videoPack = function (h, payload) {
    const out = new Uint8Array(VIDEO.HEADER + payload.byteLength), dv = new DataView(out.buffer);
    dv.setUint32(0, h.seq >>> 0, false); dv.setUint8(4, h.key ? VIDEO.KEY : 0); dv.setUint8(5, 0); dv.setUint16(6, h.index, false);
    dv.setUint32(8, Math.floor((h.ts || 0) / 4294967296) >>> 0, false); dv.setUint32(12, (h.ts || 0) >>> 0, false);
    dv.setUint32(16, h.total >>> 0, false);
    out.set(payload, VIDEO.HEADER);
    return out;
  };
  Rules.videoUnpack = function (buf) {
    const u8 = buf instanceof Uint8Array ? buf : new Uint8Array(buf);
    if (u8.byteLength <= VIDEO.HEADER) return null;
    const dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
    return { seq: dv.getUint32(0, false), key: (dv.getUint8(4) & VIDEO.KEY) !== 0, index: dv.getUint16(6, false),
      ts: dv.getUint32(8, false) * 4294967296 + dv.getUint32(12, false), total: dv.getUint32(16, false), payload: u8.subarray(VIDEO.HEADER) };
  };
  // One encoded frame as the messages to send, in order.
  Rules.videoChunks = function (seq, key, ts, data) {
    const per = VIDEO.MESSAGE_MAX - VIDEO.HEADER, out = [];
    Rules.chunks(data.byteLength, per).forEach((r, i) => out.push(Rules.videoPack({ seq, key, ts, index: i, total: data.byteLength }, data.subarray(r[0], r[1]))));
    return out;
  };

  // The `stats` control message while the data path is live (same keys as statsMessage, so the Mac reads both alike).
  Rules.dataStatsMessage = function (o) {
    const dt = o.seconds > 0 ? o.seconds : 5;
    return { type: "stats", w: o.w || 0, h: o.h || 0, fps: Math.round((o.frames || 0) / dt), limit: o.backedUp ? "bandwidth" : "none", limits: {},
      target: Math.round((o.bitrate || 0) / 1000), kbps: Math.round((o.bytes || 0) * 8 / 1000 / dt), encoder: o.encoder || "", scale: o.scale || 1,
      // what the browser really captured (track settings and the frames seen), against what the encoder was set to
      capture: { w: (o.cap && o.cap.w) || 0, h: (o.cap && o.cap.h) || 0, fps: (o.cap && o.cap.fps) || 0, surface: (o.cap && o.cap.surface) || "", cfgW: o.cfgW || 0, cfgH: o.cfgH || 0, latency: o.latency || "", mode: o.bitrateMode || "" },
      small: !!(o.cap && Rules.captureSmall(o.cap.frameW || o.cap.w, o.cap.frameH || o.cap.h)) };
  };

  // ---------- S16: a sharp still when the picture stops moving (docs/specs/stage-webrtc.md)
  // The page watches the frames it captures. A 64x36 grey signature of each (sampled ten times a second) says whether the picture
  // changed; once it has not for QUIET_MS, one full-size lossless still goes on the "still" channel and the Mac shows it until
  // the page says `motion`. Only the page judges change (the Mac has no copy of these numbers).
  const STILL = Rules.STILL = {
    W: 64, H: 36,                  // the signature
    RENDER_W: 256, RENDER_H: 144,  // drawn this big first, then each cell averages a 4x4 block (the Mac does the same)
    SAMPLE_MS: 100,                // look at the picture this often
    QUIET_MS: 500,                 // unchanged this long: send the still
    MIN_GAP_MS: 3000,              // never two stills closer than this (also what stops a loop if the two sides disagree)
    MEAN_MAX: 1.5,                 // changed: mean grey difference per cell at or above this (0-255) ...
    CELL_DELTA: 24, CELLS_MAX: 3,  // ... or more than CELLS_MAX cells differing by more than CELL_DELTA (a cursor is under one cell)
    MAX_SIDE: 1920,                // the still is at most 1920x1080 (the capture size, never up)
    MAX_PNG: 3 * 1024 * 1024,      // a PNG larger than this goes as JPEG instead
    JPEG_QUALITY: 0.95,
    CHUNK: 16 * 1024, BUFFER_LIMIT: 1024 * 1024, MAX_BYTES: 16 * 1024 * 1024,
  };

  // RGBA pixels (any size at least 64x36, usually 256x144) to the grey signature: each cell is the average grey of its block.
  Rules.stillSignature = function (rgba, w, h) {
    if (!rgba || w < STILL.W || h < STILL.H || rgba.length < w * h * 4) return null;
    const out = new Uint8Array(STILL.W * STILL.H);
    for (let cy = 0; cy < STILL.H; cy++) {
      const y0 = Math.floor(cy * h / STILL.H), y1 = Math.max(y0 + 1, Math.floor((cy + 1) * h / STILL.H));
      for (let cx = 0; cx < STILL.W; cx++) {
        const x0 = Math.floor(cx * w / STILL.W), x1 = Math.max(x0 + 1, Math.floor((cx + 1) * w / STILL.W));
        let sum = 0;
        for (let y = y0; y < y1; y++) for (let x = x0, i = (y * w + x0) * 4; x < x1; x++, i += 4) sum += Math.floor((299 * rgba[i] + 587 * rgba[i + 1] + 114 * rgba[i + 2]) / 1000);
        out[cy * STILL.W + cx] = Math.min(255, Math.floor(sum / ((y1 - y0) * (x1 - x0))));
      }
    }
    return out;
  };
  Rules.sigDifference = function (a, b) {
    let total = 0, cells = 0;
    for (let i = 0; i < a.length; i++) { const d = Math.abs(a[i] - b[i]); total += d; if (d > STILL.CELL_DELTA) cells++; }
    return { mean: total / a.length, cells };
  };
  // A different picture, not codec noise and not a cursor.
  Rules.sigChanged = function (a, b) {
    if (!a || !b || a.length !== b.length) return true;
    const d = Rules.sigDifference(a, b);
    return d.mean >= STILL.MEAN_MAX || d.cells > STILL.CELLS_MAX;
  };
  // The PAGE is the one authority on whether the picture is still (owner, 2026-12-15, after a still loop): it sees the raw
  // captured frames, so it compares raw with raw. It says `{"type":"motion"}` when the picture changes while a still is up; the
  // Mac keeps the still until `motion`, a new still, a path change or a stop, and never compares video with a still itself.
  // State: ref (the picture being watched), since, sent, lastSentAt, shown (a still is on the Mac), sentSig (the last still that
  // was fully sent), pending (the signature of the still being sent).
  Rules.stillNew = function () { return { ref: null, since: 0, sent: false, lastSentAt: 0, shown: false, sentSig: null, pending: null }; };
  // One sample of the picture: returns { state, action: "none" | "capture" | "motion" }. A change restarts the quiet time and, if
  // a still is up, says "motion"; after QUIET_MS without a change a still is captured once: never the same picture twice (it
  // must differ from the last one sent), never closer than MIN_GAP_MS.
  Rules.stillStep = function (st, sig, now) {
    const s = Object.assign({}, st);
    if (!s.ref || Rules.sigChanged(s.ref, sig)) {
      const motion = !!s.shown;
      s.ref = sig; s.since = now; s.sent = false; s.shown = false;
      return { state: s, action: motion ? "motion" : "none" };
    }
    if (!s.sent && now - s.since >= STILL.QUIET_MS && (!(s.lastSentAt > 0) || now - s.lastSentAt >= STILL.MIN_GAP_MS)) {
      s.sent = true;
      if (s.sentSig && !Rules.sigChanged(s.sentSig, sig)) return { state: s, action: "none" };   // the picture the Mac last got
      s.lastSentAt = now; s.pending = sig;
      return { state: s, action: "capture" };
    }
    return { state: s, action: "none" };
  };
  // The whole still reached the channel: the Mac is showing it now (until `motion`).
  Rules.stillSent = function (st) { return Object.assign({}, st, { shown: true, sentSig: st.pending || st.sentSig }); };
  // The still's size: the capture size inside 1920x1080, never up (even numbers are not needed for an image).
  Rules.stillSize = function (w, h) {
    if (!(w > 0) || !(h > 0)) return null;
    const k = Math.min(1, STILL.MAX_SIDE / w, 1080 / h);
    return { w: Math.max(1, Math.floor(w * k)), h: Math.max(1, Math.floor(h * k)) };
  };
  // PNG (lossless) unless it is over MAX_PNG, then JPEG at 0.95.
  Rules.stillFormat = function (pngBytes) { return pngBytes != null && pngBytes <= STILL.MAX_PNG ? { mime: "image/png", quality: undefined } : { mime: "image/jpeg", quality: STILL.JPEG_QUALITY }; };
  Rules.stillHeader = function (seq, w, h, bytes, mime) { return { type: "still", seq: seq | 0, w, h, bytes, mime }; };
  // Stills only when the Mac said it takes them and the path is live.
  Rules.stillAllowed = function (o) { return !!(o && o.macStill && o.presenting && o.channelOpen && o.pathLive); };

  // ---------- S17: the connection check before sharing (docs/specs/stage-webrtc.md)
  // About five seconds over the data link: round trips on `control` (ping/pong), then filler on the "probe" channel that the Mac
  // counts and reports back, and the ICE path type. The verdict is plain words; sharing is never blocked. Numbers equal Swift
  // `ConnectionCheckRules`.
  const CHECK = Rules.CHECK = {
    GREAT_MBPS: 6, GREAT_RTT: 80, WEAK_MBPS: 2, WEAK_RTT: 300,
    PINGS: 8, PING_GAP_MS: 120, PING_TIMEOUT_MS: 1500,
    PROBE_MS: 3500, PROBE_WAIT_MS: 3000, FILLER_HIGH: 1024 * 1024, FILLER_LOW: 512 * 1024, CHUNK: 16 * 1024,
  };
  // Weak first (a slow or laggy link is weak whatever else is true), then great, else ok.
  Rules.checkVerdict = function (mbps, rttMs) {
    if (mbps < CHECK.WEAK_MBPS || rttMs > CHECK.WEAK_RTT) return "weak";
    if (mbps >= CHECK.GREAT_MBPS && rttMs < CHECK.GREAT_RTT) return "great";
    return "ok";
  };
  Rules.checkWords = function (verdict) {
    if (verdict === "great") return "Great connection \u2014 everything will look sharp";
    if (verdict === "ok") return "OK \u2014 the picture may be a little soft";
    return "Weak connection \u2014 move closer to the Wi-Fi, or join the Mac\u2019s Wi-Fi";
  };
  Rules.median = function (xs) {
    const a = xs.filter((x) => x >= 0).sort((p, q) => p - q);
    if (!a.length) return 0;
    const m = a.length >> 1;
    return a.length % 2 ? a[m] : (a[m - 1] + a[m]) / 2;
  };
  Rules.mbpsOf = function (bytes, ms) { return !(ms > 0) ? 0 : bytes * 8 / ms / 1000; };
  Rules.mbpsText = function (mbps) { return mbps >= 10 ? Math.round(mbps) + " Mbps" : (Math.round(mbps * 10) / 10).toFixed(1) + " Mbps"; };
  // Addresses that are on a local network (private, link-local, or a .local name).
  Rules.isLocalAddress = function (a) {
    a = String(a || "").toLowerCase();
    return /\.local$/.test(a) || /^10\./.test(a) || /^192\.168\./.test(a) || /^172\.(1[6-9]|2\d|3[01])\./.test(a) || /^169\.254\./.test(a) || /^f[cd][0-9a-f]{2}:/.test(a) || /^fe80:/.test(a);
  };
  // The selected candidate pair, each side { type, address }: "same-network" when neither side needed the internet.
  Rules.pathKind = function (local, remote) {
    const l = local || {}, r = remote || {};
    if (l.type === "relay" || r.type === "relay" || l.type === "srflx" || r.type === "srflx") return "internet";
    if (l.type === "host" && r.type === "host") return "same-network";
    return Rules.isLocalAddress(r.address) ? "same-network" : "internet";
  };
  Rules.pathWords = function (path) { return path === "same-network" ? "same Wi-Fi" : "over the internet"; };
  // What the page shows once it has numbers: { verdict, title, line }. line: "18 Mbps up, 12 ms, same Wi-Fi".
  Rules.checkView = function (mbps, rttMs, path) {
    const verdict = Rules.checkVerdict(mbps, rttMs);
    return { verdict, title: Rules.checkWords(verdict), line: Rules.mbpsText(mbps) + " up \u00b7 " + Math.round(rttMs) + " ms \u00b7 " + Rules.pathWords(path) };
  };
  // The message to the Mac.
  Rules.checkMessage = function (mbps, rttMs, path) {
    return { type: "check", verdict: Rules.checkVerdict(mbps, rttMs), mbps: Math.round(mbps * 10) / 10, rtt: Math.round(rttMs), path };
  };


  // ---------- S13: the states of the page, as plain decisions

  // The connecting screen. state: "connecting" | "reconnecting" | "problem" | "live". `again` offers Try again.
  Rules.connectView = function (state) {
    if (state === "live") return { title: "Connected", line: "", busy: false, again: false };
    if (state === "problem") return { title: "Could not reach the Mac", line: "Check that the Mac is on the same Wi-Fi and Greenroom is still in Stage.", busy: false, again: true };
    if (state === "reconnecting") return { title: "Connecting to the Mac\u2026", line: "The link dropped. Trying again.", busy: true, again: false };
    return { title: "Connecting to the Mac\u2026", line: "", busy: true, again: false };
  };

  // ---------- The guided set-up (owner, 2026-12-17; docs/specs/stage-webrtc.md S13)
  // A presenter opens the link and is set up with no help: one big line and a picture per step, and the page moves on by itself.
  // Every decision is here: which step shows, the words, the hints, what to ask the browser for, and what to tell the Mac.
  Rules.NEEDS_LAPTOP = { title: "Present from a laptop", line: "Presenting needs a laptop with Ulaa, Chrome or Edge. Open this page on your laptop and enter the code again." };
  // The one calm note under the live share-only screen: back on the room screen (for BACK_MS), the room screen off, or its display gone.
  Rules.shareOnlyNote = function (ctx) {
    ctx = ctx || {};
    if (ctx.quiet === true) return Rules.QUIET_LINE;
    // The room screen is a place on the Mac (this Mac or a hop device) that is not showing: projector stays true, `reason` says why.
    if (ctx.projector === true && ctx.reason === "noDisplay") return Rules.NO_DISPLAY_LINE;
    if (ctx.projector === true && ctx.reason === "off") return Rules.PROJECTOR_OFF_LINE;
    if (ctx.projector === true) return ctx.back ? Rules.BACK_LINE : "";
    if (ctx.projector === false) return ctx.reason === "noDisplay" ? Rules.NO_DISPLAY_LINE : Rules.PROJECTOR_OFF_LINE;
    return "";
  };
  Rules.PROJECTOR_OFF_LINE = "The audience screen is off on the Mac. Keep sharing: the recording still gets your screen.";
  Rules.PROJECTOR_ON_LINE = "Greenroom\u2019s audience screen is on. You can unplug the audience screen from this laptop and leave full screen.";
  Rules.NO_DISPLAY_LINE = "The audience screen isn\u2019t showing right now. Keep sharing.";
  Rules.QUIET_LINE = "Nothing new is coming from the window you share. Bring it back to show it on the audience screen.";
  Rules.BACK_LINE = "Back on the audience screen";
  Rules.SEND_FAIL = "Your browser could not send the picture. Try Ulaa, Chrome or Edge.";
  Rules.BACK_MS = 3000;       // how long "Back on the audience screen" stays
  Rules.CAPS_DEBOUNCE_MS = 2000;   // the flow changes only after the same caps held this long (a flicker restarts nothing)
  Rules.SHARE_ONLY_LINUX = "Your system opens its own screen picker. Choose Entire Screen (a window or tab works too), then press Share.";
  Rules.LEFT_LINE = "Greenroom left the audience screen.";
  Rules.STOPPED_LINE = "Presentation stopped. Nothing is going to the audience screen.";
  Rules.SETUP_STEPS = ["extend", "allow", "share", "go"];   // the thin step indicator; "live" is all of them done
  // Which screen to show, from what the page knows. Steps already satisfied are skipped by this order:
  //   canCapture        getDisplayMedia exists (a phone or tablet has none: "laptop")
  //   hasScreenDetails  `getScreenDetails` exists (Chrome, Edge, Ulaa; not Safari or Firefox: "browser")
  //   isExtended        `screen.isExtended` (one wide desktop; false when mirrored or when only one screen is plugged in)
  //   permission        "granted" once the window management permission is given (the screen list is loaded)
  //   shared            the laptop screen is being captured; surface: what `track.getSettings().displaySurface` said
  //   fullscreen        document.fullscreenElement is set; wasLive: the page was live before (so leaving is a loss)
  //   currentIsInternal / sameSize / currentIsTarget / asked: see bigScreenVerdict
  // Which flow the presenter is in. "share": the Mac's Projector draws the room screen, so the presenter only shares. "room": the
  // presenter's laptop drives the big screen (extend, allow, share, go). `projector` is caps.projector; `soLive` says the presenter is
  // already live in the share flow (it stays, whatever the Projector does next); `roomLive` says they are live in the room flow
  // and still full screen on the big screen (it stays until they leave full screen). An old Mac never says projector: always "room".
  // S29: `mode` ("share" | "room"), when the Mac said it, decides the flow and `projector` is only the old Mac's way of saying it. `soLive` and
  // `roomLive` still hold: live in the share flow stays share; live and full screen on the big screen stays room until they leave it.
  Rules.flowFor = function (o) {
    o = o || {};
    // A Rooms room only ever shares. The audience screen on this laptop is asked for by the card over the share (caps.big), never by a
    // set-up step, whatever `mode` or `projector` say: an older Rooms Mac says "room" until it has heard this page.
    if (o.roomPage === true) return "share";
    // The host chose this laptop for the audience screen (caps.big.want): the page shares, and the card over it does the rest (below).
    if (o.bigWant === true && o.roomLive !== true) return "share";
    if (o.soLive === true) return "share";
    if (o.mode === "share" && o.roomLive !== true) return "share";
    if (o.mode === "room") return "room";
    if (o.mode !== "share" && o.projector === true && o.roomLive !== true) return "share";
    return "room";
  };
  // ---------- S29: the Mac's mode, known before any step. `st` = { mode, from, seq }: mode null | "share" | "room"; from "" | "admit" | "caps"; seq the
  // newest caps number heard on this link (-1: none). Events: { kind: "admit", mode } (the knock answer), { kind: "caps", mode, projector, seq }.
  Rules.MODE_WAIT_MS = 8000;   // an old Mac that never says anything: after this the page goes on as if the audience screen were the laptop
  Rules.cleanMode = function (m) { return m === "share" || m === "room" ? m : null; };
  Rules.modeStart = function () { return { mode: null, from: "", seq: -1, changed: false, stale: false }; };
  Rules.modeEvent = function (st, ev) {
    st = st || Rules.modeStart(); ev = ev || {};
    const keep = Object.assign({}, st, { changed: false, stale: false });
    if (ev.kind === "admit") {
      const m = Rules.cleanMode(ev.mode);
      if (!m || st.from === "caps") return keep;          // the Mac's own caps are newer than the service's word
      return { mode: m, from: "admit", seq: st.seq, changed: m !== st.mode, stale: false };
    }
    if (ev.kind === "caps") {
      const seq = typeof ev.seq === "number" ? ev.seq : null;
      if (seq !== null && seq < st.seq) return Object.assign(keep, { stale: true });   // an older caps that arrived late
      const m = Rules.cleanMode(ev.mode) || (ev.projector === true ? "share" : ev.projector === false ? "room" : null);   // an old Mac: its projector word
      return { mode: m || st.mode, from: "caps", seq: seq !== null ? seq : st.seq, changed: !!m && m !== st.mode, stale: false };
    }
    return keep;
  };
  // A new link to the Mac numbers its caps from the start again; what is known stays.
  // The service's word on the join answer may then update it (a mode that changed while the link was down), and the first caps of the new link has the last word.
  Rules.modeNewLink = function (st) { st = st || Rules.modeStart(); return { mode: st.mode, from: st.mode ? "admit" : "", seq: -1, changed: false, stale: false }; };
  // True while the page knows nothing yet: it shows "Getting ready" and never a step. `projector` is the old Mac's debounced word (true/false/undefined).
  Rules.modeWaiting = function (o) {
    o = o || {};
    if (o.gaveUp === true || o.soLive === true || o.wasLive === true) return false;
    return !Rules.cleanMode(o.mode) && o.projector !== true && o.projector !== false;
  };
  // When to ask the Mac for caps again: `askedAt` the times it was asked (ms), `now`, still unknown. At most 3 asks, 2.5 s apart.
  Rules.capsAskAgain = function (o) {
    o = o || {};
    return o.known !== true && (o.asks | 0) < 3 && (o.asks | 0) > 0 && o.now - o.lastAt >= 2500;
  };
  // Live in the room flow and still really there: the tab is on the big screen and the screen is still extended. Unplugging the big
  // screen or leaving full screen ends it at once (then, with the Projector on, the presenter simply goes on in the share flow).
  Rules.roomLiveNow = function (o) {
    o = o || {};
    return o.wasLive === true && o.mode === "room" && o.fullscreen === true && o.extended !== false;
  };
  // The Mac's `caps` as the page acts on it. `st` = { eff, reason, raw, rawReason, since } (all null at first). The first caps is adopted at
  // once (nothing is on screen yet); after that a change counts only when the same value has held CAPS_DEBOUNCE_MS, so a Projector
  // flickering on and off moves nothing. Returns the new state; `eff` is what the page acts on, `changed` says it just moved.
  Rules.debounceCaps = function (st, caps, now) {
    st = st || { eff: null, reason: "", raw: null, rawReason: "", since: 0 };
    const v = caps && caps.projector === true ? true : caps && caps.projector === false ? false : null;
    if (v === null) return Object.assign({}, st, { changed: false });
    const reason = caps.reason === "noDisplay" || (v === true && caps.reason === "off") ? caps.reason : "";
    if (st.eff === null) return { eff: v, reason, raw: v, rawReason: reason, since: now, changed: true };
    if (v !== st.raw || reason !== st.rawReason) return { eff: st.eff, reason: st.reason, raw: v, rawReason: reason, since: now, changed: false };
    if ((v !== st.eff || reason !== st.reason) && now - st.since >= Rules.CAPS_DEBOUNCE_MS) return { eff: v, reason, raw: v, rawReason: reason, since: st.since, changed: true };
    return Object.assign({}, st, { changed: false });
  };
  Rules.setupStep = function (o) {
    o = o || {};
    if (o.canCapture === false) return "laptop";
    if (o.waiting === true) return "wait";   // S29: the Mac has not said which flow this is yet: no step at all
    // The Projector is on at the Mac (caps.projector): only Share, then Live. No extend, no Allow screens, no Go, no full screen; `isExtended`
    // and `hasScreenDetails` are ignored (owner, 2026-12-18), so Safari and Firefox can present too.
    if (Rules.flowFor(o) === "share") return o.shared ? "plive" : "pshare";
    if (!o.hasScreenDetails) return "browser";
    // the big screen went away while live (HDMI out, AirPlay dropped): a calm "lost" screen; the share and the link keep running
    if (o.isExtended !== true) return o.wasLive && o.shared ? "lost" : "extend";
    if (o.permission !== "granted") return "allow";
    if (!o.shared || o.surface !== "monitor") return "share";
    // Leaving full screen or the big screen, whatever the reason (Esc, a slideshow, a click elsewhere), is not known: always the Go step
    // again (full screen needs a tap). Only a disconnect is known, and that is "lost" above.
    if (!o.fullscreen) return "go";
    const v = Rules.bigScreenVerdict(o);
    if (v === "no") return "go";
    // A Mac that sends `big` never has the presenter asked: full screen on the screen that is not the primary one is the answer.
    if (v === "ask") return o.noAsk ? (o.secondary ? "live" : "go") : o.asked === "yes" ? "live" : "confirm";
    return "live";
  };
  // Is the full-screen tab on the big screen? `isInternal` false is the answer (true: still the laptop). Where the browser gives no
  // answer (it is not a boolean), the screens' sizes decide, unless the two are the same size: then they cannot be told apart and
  // the presenter is asked once ("ask"). `currentIsTarget`: the screen the tab is on is the one it was sent to.
  Rules.bigScreenVerdict = function (o) {
    o = o || {};
    if (o.currentIsInternal === false) return "yes";
    if (o.currentIsInternal === true) return "no";
    if (o.sameSize) return "ask";
    return o.currentIsTarget ? "yes" : "no";
  };
  // The thin indicator: each of SETUP_STEPS as done, now or todo for the step that shows.
  Rules.stepIndicator = function (step) {
    const at = step === "live" ? Rules.SETUP_STEPS.length : step === "confirm" ? Rules.SETUP_STEPS.indexOf("go") : Rules.SETUP_STEPS.indexOf(step);
    if (at < 0 && step !== "live") return [];
    return Rules.SETUP_STEPS.map((name, i) => ({ name, state: i < at ? "done" : i === at ? "now" : "todo" }));
  };
  // The presenter's computer: "mac", "windows" or "other". `platform` is navigator.userAgentData.platform (may be empty).
  // The presenter link a person copies to open this page in Chrome: `<origin>/present/#CODE` (the code and nothing else: no token, no name,
  // no other state), so it goes straight in. Without a valid code yet, the bare `<origin>/present/`.
  Rules.presenterLinkFor = function (origin, code) {
    const o = String(origin || "").replace(/\/+$/, ""), c = Rules.cleanCode(code);
    return o + "/present/" + (Rules.isCode(c) ? "#" + c : "");
  };
  // The link that carries a presenter's place to another browser. The ticket is in the fragment, which no server is sent.
  Rules.moveLinkFor = (origin, code, ticket) => Rules.presenterLinkFor(origin, code) + (ticket ? "&move=" + ticket : "");
  Rules.moveIn = (hash) => { const m = /^#?(\d{6})&move=([0-9a-f]{64})$/.exec(String(hash || "")); return m ? { code: m[1], ticket: m[2] } : null; };
  Rules.MOVE_FRESH_MS = 5 * 60 * 1000;   // a ticket older than this is made again before it is copied (the service keeps it 10 minutes)
  Rules.MOVE_GONE_LINE = "That link has already been used or has expired. Press Share my screen to ask the host again.";
  // A short plain label of this browser for the host's knock ("Chrome 131 on macOS", "Edge 131 on Windows", "Ulaa", "Brave on macOS"), at most 40
  // characters. `o` = { brands: navigator.userAgentData.brands, platform: userAgentData.platform, ua: navigator.userAgent, brave: bool }.
  // The brand list wins (it names Edge, Opera, Brave-less Chromium forks); the user agent is the fallback. "" when nothing is known.
  Rules.browserLabel = function (o) {
    o = o || {};
    const ua = String(o.ua || "");
    let name = "", ver = "";
    const brands = (Array.isArray(o.brands) ? o.brands : []).filter((b) => b && typeof b.brand === "string" && !/not.{0,3}a.{0,3}brand/i.test(b.brand));
    const pick = brands.find((b) => !/^(chromium|google chrome)$/i.test(b.brand)) || brands.find((b) => /^google chrome$/i.test(b.brand)) || brands[0];
    if (pick) {
      name = /^microsoft edge$/i.test(pick.brand) ? "Edge" : /^google chrome$/i.test(pick.brand) ? "Chrome" : pick.brand.trim();
      ver = String(pick.version || "").split(".")[0];
    } else {
      const m = (re) => re.exec(ua);
      let r;
      if ((r = m(/Ulaa\/(\d+)/))) { name = "Ulaa"; ver = r[1]; }
      else if ((r = m(/Edg(?:e|A|iOS)?\/(\d+)/))) { name = "Edge"; ver = r[1]; }
      else if ((r = m(/OPR\/(\d+)/))) { name = "Opera"; ver = r[1]; }
      else if ((r = m(/(?:Firefox|FxiOS)\/(\d+)/))) { name = "Firefox"; ver = r[1]; }
      else if ((r = m(/(?:Chrome|CriOS)\/(\d+)/))) { name = "Chrome"; ver = r[1]; }
      else if ((r = m(/Version\/(\d+)[^]*Safari\//))) { name = "Safari"; ver = r[1]; }
    }
    if (o.brave) { name = "Brave"; }
    const p = String(o.platform || "");
    let os = /^mac/i.test(p) ? "macOS" : /^win/i.test(p) ? "Windows" : /^chrome ?os/i.test(p) ? "ChromeOS" : /^android/i.test(p) ? "Android" : /^(ios|iphone|ipad)/i.test(p) ? "iOS" : /^linux/i.test(p) ? "Linux" : "";
    if (!os) os = /iPhone|iPad/.test(ua) ? "iOS" : /Android/.test(ua) ? "Android" : /CrOS/.test(ua) ? "ChromeOS" : /Windows/.test(ua) ? "Windows" : /Macintosh|Mac OS X/.test(ua) ? "macOS" : /Linux|X11/.test(ua) ? "Linux" : "";
    const lead = name ? name + (ver && /^\d+$/.test(ver) && name !== "Brave" ? " " + ver : "") : "";
    const label = lead && os ? lead + " on " + os : lead || os;
    return label.replace(/[\u0000-\u001f\u007f<>]+/g, " ").replace(/\s+/g, " ").trim().slice(0, 40).trim();
  };
  // Can this browser present at all? The check that runs BEFORE the page knocks, so the host never sees a knock it would have to refuse:
  // it needs `getScreenDetails` (Chrome, Edge, Ulaa) and `getDisplayMedia`, and it is not a phone or tablet.
  // `o` = { hasScreenDetails, canCapture, mobile, ua }.
  Rules.canPresentHere = function (o) {
    o = o || {};
    const ua = String(o.ua || "");
    const phone = o.mobile === true || /Android|iPhone|iPad|iPod|Mobile/.test(ua);
    return !!o.hasScreenDetails && !!o.canCapture && !phone;
  };
  Rules.platformOf = function (platform, ua) {
    const p = String(platform || "").toLowerCase(), u = String(ua || "");
    if (/mac/.test(p)) return "mac";
    if (/win/.test(p)) return "windows";
    if (/^linux/.test(p)) return "linux";   // "Linux" only: Android, Chrome OS and the rest are "other"
    if (p) return "other";
    if (/Windows/.test(u)) return "windows";
    if (/Macintosh|Mac OS X/.test(u)) return "mac";
    if (/Linux|X11/.test(u) && !/Android|CrOS/.test(u)) return "linux";
    return "other";
  };
  Rules.EXTEND_HINTS = {
    mac: "If both screens show the same thing, open System Settings \u203A Displays and choose Extended.",
    windows: "If both screens show the same thing, press Win+P and choose Extend.",
    linux: "If both screens show the same thing, open Settings \u203A Displays and choose Join Displays (or Extend).",
    other: "If both screens show the same thing, open your display settings and choose Extend.",
  };
  Rules.extendHint = function (platform) { return Rules.EXTEND_HINTS[platform] || Rules.EXTEND_HINTS.other; };
  // Day 29: keeps, the room holds its last 5 minutes (not said while it records: "Recording" says that).
  // Day 18: what only a room says, `caps.room` = { recording, shown (this laptop's screen is the one the room is shown),
  // taken (its screen is in the picture being recorded) }. null: not a room, and the words stay as they were.
  Rules.roomSaid = function (raw) {
    if (!raw || typeof raw !== "object") return null;
    return { recording: raw.recording === true, shown: raw.shown === true, taken: raw.recording === true && raw.taken === true, keeps: raw.keeps === true };
  };
  Rules.IN_TAKE = "You\u2019re in the recording.";
  // Sharing in a room: the page does not say the screen is up unless the Mac says so. `ctx` = { room, standby, projector, reason,
  // back, quiet }. On air: this laptop is the one the room is shown (`shown`) and the audience screen is really there.
  Rules.ROOM_HOST_LINE = "The host can show it to everyone.";
  Rules.ROOM_ON_LINE = "Everyone in the room sees your screen.";
  Rules.CARD_LINE = "This page shows as the Greenroom logo.";   // only while the card is really over this page (ctx.card)
  Rules.LOST_TITLE = "Reconnecting\u2026";
  Rules.LOST_LINE = "Your screen is not getting through. Keep this page open.";
  Rules.roomShareView = function (ctx) {
    const room = ctx.room, waiting = ctx.standby === true || !room.shown;
    const on = !waiting && ctx.projector === true && !ctx.reason;
    const note = ctx.quiet === true ? Rules.QUIET_LINE
      : [on && ctx.back ? Rules.BACK_LINE + "." : "", room.taken && !waiting ? Rules.IN_TAKE : ""].filter(Boolean).join(" ");
    if (ctx.lost === true) return { title: Rules.LOST_TITLE, line: Rules.LOST_LINE, button: "Stop sharing", note: "" };
    const line = (on ? Rules.ROOM_ON_LINE : Rules.ROOM_HOST_LINE) + (ctx.card ? " " + Rules.CARD_LINE : "");
    return { title: "You\u2019re sharing your screen", line, button: "Stop sharing", note };
  };
  // The words of each step: `title` is the one big line, `line` the quiet line under it, `button` the one button ("" none).
  // `ctx` = { platform }. "confirm" has two buttons (yes, no); "browser" copies the link.
  Rules.stepView = function (step, ctx) {
    ctx = ctx || {};
    switch (step) {
      case "wait": return { title: "Getting ready\u2026", line: "Greenroom is telling this page what to do next.", button: "" };
      // A room's phone is given what to open and what to type: it came by a link and never saw the code.
      case "laptop": return ctx.room && ctx.code
        ? { title: Rules.NEEDS_LAPTOP.title, line: "On a laptop with Ulaa, Chrome or Edge, open " + ctx.site + " and enter " + Rules.groupCode(ctx.code) + ".", button: "Copy link" }
        : { title: Rules.NEEDS_LAPTOP.title, line: Rules.NEEDS_LAPTOP.line, button: "" };
      case "browser": return { title: "Open this in Ulaa, Chrome or Edge", line: "Ulaa, Chrome and Edge can put slides on a second screen. Brave may need its Shields turned off for this page.", button: "Copy link" };
      case "extend": return { title: "Plug in the audience screen as an extended display", line: Rules.extendHint(ctx.platform), button: "" };
      case "lost": return { title: "The audience screen disconnected", line: (ctx.platform === "windows" || ctx.platform === "linux" ? "Plug it back in." : "Plug it back in, or turn AirPlay back on.") + " Greenroom will be ready to go back on.", button: "" };
      case "allow": return { title: "Let Greenroom use both screens", line: "When your browser asks, choose Allow. If you missed it, press the button again.", button: "Allow screens" };
      case "share": return { title: "Share your laptop screen", line: ctx.platform === "linux"
        ? "Your system opens its own screen picker. Choose Entire Screen, then your laptop screen only, then press Share. Picked the wrong one? Press Share again."
        : "In the list, pick your laptop screen, not the audience screen, then press Share. Picked the wrong one? Press Share again.", button: "Share screen" };
      case "go": return { title: "Put Greenroom on the audience screen", line: "One tap moves this page there. If nothing moves, press Go again.", button: "Go", note: ctx.left ? Rules.LEFT_LINE : "" };
      case "confirm": return { title: "Is the slide on the audience screen?", line: "", button: "Yes", no: "No" };
      case "pshare": if (ctx.room && ctx.stopped) return { title: "Your screen is not shared", line: "Share again when you are ready.", button: "Share again", leave: "Leave", note: ctx.platform === "linux" ? Rules.SHARE_ONLY_LINUX : "" };
        return { title: "Share your screen", line: ctx.room ? Rules.ROOM_HOST_LINE : "Greenroom shows it on the audience screen.", button: ctx.stopped ? "Share again" : "Share screen", note: ctx.platform === "linux" ? Rules.SHARE_ONLY_LINUX : "" };
      case "plive": return ctx.room ? Rules.roomShareView(ctx) : { title: "You\u2019re on the audience screen", line: "Greenroom is showing your screen there, with audience questions on top.", button: "Stop sharing", note: Rules.shareOnlyNote(ctx) };
      case "live": return { title: "You’re live", line: "The slides are on the audience screen, with audience questions on top.", button: "Stop presenting", note: ctx.projector === true ? Rules.PROJECTOR_ON_LINE : "" };
      default: return { title: "", line: "", button: "" };
    }
  };
  // ---------- The audience screen on this laptop, chosen at the Mac while the share goes on
  // (plans/rooms/briefs/day-13-screen-on-their-laptop.md). Mac to page: `caps.big` = { want, ask }. Page to Mac: `big` = { can, second,
  // state }. A Mac that sends no `big` gets none back and the page behaves as before.
  Rules.bigAsk = function (raw) {
    if (!raw || typeof raw !== "object" || typeof raw.want !== "boolean") return null;
    return { want: raw.want, ask: Number.isInteger(raw.ask) && raw.ask > 0 ? raw.ask : 0 };
  };
  // A new "Remind": the same wish, a higher number.
  Rules.bigReminded = function (was, now) { return !!(was && now && was.want && now.want && now.ask > was.ask); };
  // o: { want, can (this browser can drive a second screen), whole (a whole laptop screen is shared), second (screen.isExtended),
  //      onBig (full screen on the big screen), wasLive, refused }. A browser that cannot drive is always "idle": the Mac reads `can`.
  Rules.bigState = function (o) {
    o = o || {};
    if (!o.want || !o.can) return "idle";
    if (o.whole && o.second && o.onBig) return "live";
    if (o.wasLive) return "left";
    return Rules.bigNeed(o);
  };
  // What is still missing, first things first.
  // Plug in, then allow (`allowed` false: the browser has not been asked, so what is shared cannot be judged yet), then share.
  Rules.bigNeed = function (o) { return !o.second ? "plug" : o.refused ? "blocked" : !o.whole && o.allowed !== false ? "reshare" : "ready"; };
  // `why` (the Mac may say so; an old one ignores it): "stopped" their press, "unplugged" the display went.
  Rules.bigMessage = function (o) {
    const state = Rules.bigState(o), why = state === "live" ? "" : o.held ? "stopped" : o.wasLive && !o.second ? "unplugged" : "";
    // `click`: the window is waiting for one press of theirs (the Mac's card says so)
    const click = !!(o.want && o.waits && !o.held && o.second && (o.whole || o.up));
    return Object.assign({ type: "big", can: !!o.can, second: !!o.second, state, cards: true }, why ? { why } : null, click ? { click: true } : null);
  };   // cards: this page draws a room's `cards`
  // Full screen, but not (yet) on the audience screen. Going there moves the tab through the laptop's own screen for a moment, so one
  // look is not enough: "wait" until it has been so for BIG_SETTLE_MS, then "leave". The room picture is hidden meanwhile (roomVerdict).
  Rules.BIG_SETTLE_MS = 2500;
  Rules.bigLeave = function (o) {
    o = o || {};
    if (!o.want || !o.fullscreen || o.live || o.hidden) return "stay";   // a hidden tab may only be behind another window
    return o.offFor >= Rules.BIG_SETTLE_MS ? "leave" : "wait";
  };
  // The audience window (day 27): where it opens, and when it counts as covering that screen. With the browser's title bar on top it
  // is not quite all of it, and that is enough: the picture is there.
  // ---------- Display access (day 29, screens.js owns it). "failing": said granted and refused, silent, or no usable list.
  Rules.ACCESS_MS = 5000;
  Rules.accessState = function (o) {
    if (!o.supported) return "unsupported";
    const d = o.details;
    if (d) return d.currentScreen && d.screens && d.screens.length && (d.screens.length > 1 || o.isExtended !== true) ? "granted" : "failing";
    return o.permission === "denied" || o.refused ? "blocked" : o.failed ? "failing" : "ask";
  };
  // By hand, with no screen list: is the window they dragged off the laptop's screen? From the two windows' own `screen` and
  // place. o: { extended, win, tab: { availLeft, availTop, width, height, x, y }, share: { width, height }, dpr }.
  // "laptop" (never filled), "other", or "unknown" (the presenter is asked).
  Rules.handVerdict = function (o) {
    const w = o.win || {}, t = o.tab || {}, near = (a, b) => Math.abs(a - b) <= 2;
    if (o.extended === false) return "laptop";
    const keys = ["availLeft", "availTop", "width", "height"];
    if (!keys.every((k) => typeof w[k] === "number" && typeof t[k] === "number")) return "unknown";
    const same = keys.every((k) => near(w[k], t[k]));
    const inside = typeof w.x === "number" && w.x >= t.availLeft - 16 && w.x < t.availLeft + t.width && w.y >= t.availTop - 48 && w.y < t.availTop + t.height;
    if (same) return inside ? "laptop" : "unknown";
    // the laptop is the screen that is shared: where the tab's screen is not that shape, the tab is not on the laptop
    const shared = (s) => !o.share || !(o.share.width > 0) || Math.abs(s.width / s.height - o.share.width / o.share.height) < 0.01;
    if (!shared(t)) return shared(w) ? "laptop" : "unknown";
    return inside ? "unknown" : "other";
  };
  // What the small window says: its button only where a press there would show a picture.
  // The small window says one line at most, and has no button: any press in it fills.
  Rules.audienceWords = function (o) {
    const B = Rules.BIG;
    if (!o.second) return { title: o.wasLive ? B.left : B.plug };
    if (!o.whole) return { title: B.reshare };
    if (o.hand) return { title: o.hand === "laptop" ? B.handLaptop : B.windowDrag };
    return { title: B.goesThere };
  };
  Rules.AHEAD_MS = 60000;   // a window filled before the Mac wants the audience screen waits this long for the wish
  Rules.audienceFeatures = function (sc) {
    const n = (v, d) => Math.round(typeof v === "number" ? v : d);
    return "popup,left=" + n(sc.availLeft, sc.left) + ",top=" + n(sc.availTop, sc.top) + ",width=" + n(sc.availWidth, sc.width) + ",height=" + n(sc.availHeight, sc.height)
      // Chrome tried opening a popup already full under this word (an origin trial, 119 to 122, then dropped). Ignored today.
      + ",fullscreen";
  };
  // The small window (day 27, no bar): in the middle of this page's window, always wholly on a screen that is not the audience's.
  Rules.SMALL = { width: 460, height: 320 };
  Rules.audienceSmall = function (screens, current, target, w) {
    const i = current >= 0 && current !== target ? current : screens.findIndex((s, k) => k !== target), s = screens[i] || {};
    const n = (v, d) => (typeof v === "number" ? v : d), W = Rules.SMALL.width, H = Rules.SMALL.height;
    const left = n(s.availLeft, n(s.left, 0)), top = n(s.availTop, n(s.top, 0)), width = n(s.availWidth, n(s.width, W)), height = n(s.availHeight, n(s.height, H));
    const own = i === current && w;
    const x = own ? n(w.screenX, left) + (n(w.outerWidth, W) - W) / 2 : left + (width - W) / 2, y = own ? n(w.screenY, top) + (n(w.outerHeight, H) - H) / 2 : top + (height - H) / 2;
    const clamp = (v, a, b) => Math.round(Math.max(a, Math.min(b, v)));
    return { left: clamp(x, left, left + width - W), top: clamp(y, top, top + height - H), width: W, height: H };
  };
  Rules.smallFeatures = function (p) { return "popup,left=" + p.left + ",top=" + p.top + ",width=" + p.width + ",height=" + p.height; };
  Rules.windowCovers = function (o) {
    const s = o.screen || {};
    return !!o.full || (o.outerWidth >= 0.95 * (s.availWidth || s.width) && o.outerHeight >= 0.9 * (s.availHeight || s.height));
  };
  // Did the window go where it was put? Linux on Wayland may ignore left, top and moveTo and report 0,0 (day 27). Nothing is
  // shown in a window until this says yes, and at 0,0 it is never yes: there the tab itself goes full screen instead.
  Rules.PLACE_SETTLE_MS = 700;
  Rules.placedOn = function (o) {
    const s = o.screen, c = o.current;
    if (!s || (o.x === 0 && o.y === 0)) return false;
    if (c && (c.left !== s.left || c.top !== s.top)) return false;
    return o.x >= s.left - 16 && o.x < s.left + s.width && o.y >= s.top - 16 && o.y < s.top + s.height;
  };
  // getScreenDetails was rejected: the question closed without an answer ("again"), or the browser now blocks it ("blocked").
  Rules.bigRefusal = function (permission) { return permission === "prompt" ? "again" : "blocked"; };
  // The guide (plans/rooms/briefs/day-14-presenter-guide.md): one moment at a time, a picture, one title, at most one line and one button.
  Rules.BIG = {
    plug: "Plug in the audience screen", keys: "Give the audience screen its own picture", ready: "Ready", asking: "Click Allow", clickLine: "Click anywhere to fill the audience screen.",
    blocked: "Allow it here", reshare: "Share your whole screen", live: "You\u2019re on the audience screen", left: "The cable came out",
    browser: "Show the audience screen from this laptop", browserLine: "Open this link in Ulaa, Chrome or Edge. Your screen stays shared until then.", later: "Not now",
    button: "Show on the audience screen", choose: "Choose again", share: "Share screen", copy: "Copy link",
    settings: "Open display settings",
    keysMac: "Press \u2318 and Brightness Down", keysWindows: "Press Win + P, then choose Extend",
    blockedLine: "Click the icon left of the address, then allow window management.",
    keep: "Keep your slides on this laptop.",
    opening: "Opening it\u2026", allow: "Let Greenroom use both screens", allowButton: "Allow screens",
    back: "Not on the audience screen", backButton: "Put it back on the audience screen", unshow: "Take it off the audience screen",
    hiddenTitle: "Your screen is hidden", hiddenLine: "Everyone sees the Greenroom logo.", hiddenBlank: "Everyone sees a blank screen.", hiddenYes: "Yes, it is on the audience screen",
    tabs: "This whole window moves there, your other tabs too.", connected: "Connected.",
    windowTitle: "Ready for the audience screen", popups: "To skip this next time, allow pop-ups for this page.",
    popupsIcon: "To skip this press next time: click the blocked pop-up icon at the right of the address bar and choose Always allow.",
    waiting: "The host is waiting for you.",
    once: "Your browser asks once. Press Allow.",
    plugged: "It\u2019s plugged in, but nothing changed", notPlugged: "It isn\u2019t plugged in yet",
    // by hand (no screen list, or it cannot be trusted)
    hand: "Move it over by hand", handLine: "Open the small window, then drag it to the audience screen.", openWindow: "Open the window",
    windowDrag: "Drag this window to the audience screen, then click anywhere in it", handDrag: "Drag the small window to the audience screen",
    handDragLine: "Then click anywhere in that window.", handLaptop: "This is still your laptop\u2019s screen", handLaptopLine: "Drag the small window across, then try again.",
    handAdvice: "If it will not move there, try Ulaa, Chrome or Edge.", handAsk: "Is it on the audience screen?", yes: "Yes", no: "No",
    goesThere: "This window goes to the audience screen", closeThere: "Close it on that display",
    popupTitle: "Your browser stopped the window", tryAgain: "Try again", byHand: "Do it by hand",
  };
  // The computer's own display settings, opened from a press (other systems: none).
  Rules.DISPLAY_SETTINGS = { mac: "x-apple.systempreferences:com.apple.Displays-Settings.extension", windows: "ms-settings:display" };
  // o: bigState's facts plus { platform, sharing, asking (the browser's question is open), again, hint (a few seconds without a second screen), own (a window of its own), reminded }. `action`: "go" | "share" | "copy" | "". `hint`: still looking, the keys follow.
  // The page cannot tell a mirrored screen from none (`isExtended` is false for both), so no words here claim to know,
  // and the page never moves on to the keys by itself: the presenter says it is plugged in (`swap`, `o.hint`).
  Rules.bigMoment = function (o) {
    o = o || {};
    const B = Rules.BIG;
    // only after the browser has refused the window; where the icon in the address bar is known, it is named and drawn
    const noteIcon = !!o.popups && /^(Chrome|Ulaa|Edge)\b/.test(String(o.browser || "")), note = o.popups ? (noteIcon ? B.popupsIcon : B.popups) : "";
    const m = (moment, picture, title, more) => Object.assign({ moment, picture, title, line: "", button: "", action: "", swap: "", settings: "", note: "", noteIcon: !!(more && more.note) && noteIcon }, more);
    const keep = o.moveTab ? B.tabs : B.keep;   // moveTab: no window can be placed here, so the tab itself goes
    const waiting = o.reminded ? B.waiting : "";
    // Hidden (day 29) is the page's main state: one button shows them again, and the step that was next waits as a quiet link.
    if (o.hidden && o.can) {
      const next = Rules.bigMoment(Object.assign({}, o, { hidden: false }));
      return m("hidden", "hidden", B.hiddenTitle, { line: o.blank ? B.hiddenBlank : B.hiddenLine, button: Rules.HIDE.show, action: "show", swap: next.action === "yes" ? B.hiddenYes : next.button, swapAction: next.button ? next.action : "" });
    }
    if (!o.can) return m("browser", "browser", B.browser, { line: B.browserLine, button: B.copy, action: "copy" });
    // A window opened from a page keeps the browser's bar until a press made after it opened (Chrome's rule): asked for plainly.
    // moved back onto the display after a cable: the picture is up, and one quiet button (or their next press) hides the bar
    // Full screen is never a button or a choice. A window open and not full: the next press or key anywhere fills it.
    if (o.waits && !o.held && !o.lost && o.second && o.allowed !== false && (o.whole || o.up)) return m("click", "live", "", { line: B.clickLine });   // the picture with no button drawn in it
    if (Rules.bigState(o) === "live") return m("live", "live", B.live, { line: o.lost ? Rules.LOST_TITLE : B.connected, button: B.unshow, action: "unshow" });
    if (!o.second) {
      if (o.hint) {
        const keys = o.platform === "mac" ? B.keysMac : o.platform === "windows" ? B.keysWindows : "";
        return m("keys", keys ? "keys-" + (o.platform === "mac" ? "mac" : "win") : "plug", B.keys, { line: keys || Rules.extendHint(o.platform), settings: Rules.DISPLAY_SETTINGS[o.platform] || "", swap: B.notPlugged });
      }
      return o.wasLive ? m("left", "left", B.left, { line: waiting, swap: B.plugged }) : m("plug", "plug", B.plug, { line: waiting, swap: B.plugged });
    }
    // by hand: no screen list is needed, only a whole screen shared
    if (o.hand && o.whole && !o.up && !o.held) {
      if (o.popupRefused) return m("popup", "ready", B.popupTitle, { line: B.popups, button: B.openWindow, action: "go" });
      if (o.hand === "ask") return m("handask", "ready", B.handAsk, { button: B.yes, action: "yes", swap: B.no });
      // by hand the button is in the small window; here only what to do
      if (o.hand === "laptop") return m("handlaptop", "ready", B.handLaptop, { line: o.advice ? B.handAdvice : B.handLaptopLine });
      if (o.hand === "drag") return m("handdrag", "ready", B.handDrag, { line: o.advice ? B.handAdvice : B.handDragLine });
      return m("hand", "ready", B.hand, { line: waiting || B.handLine, button: B.openWindow, action: "go" });
    }
    if (o.asking && !o.hand) return m("asking", "asking", B.asking, o.slow ? { button: B.byHand, action: "hand" } : null);
    if (o.refused) return m("blocked", "blocked", B.blocked, { line: B.blockedLine, button: B.tryAgain, action: "go" });
    if (o.allowed === false) return m("allow", "ready", B.allow, { line: waiting || B.once, button: B.allowButton, action: "go" });
    if (!o.whole) return m("reshare", "reshare", B.reshare, { line: waiting, button: o.sharing ? B.choose : B.share, action: "share", swap: o.kept ? B.closeThere : "", swapAction: o.kept ? "close" : "" });
    if (o.up) return m("opening", "ready", B.opening, { line: waiting });
    if (o.popupRefused) return m("popup", "ready", B.popupTitle, { line: note || B.popups, button: B.openWindow, action: "go", note });
    if (o.held) return m("back", "ready", B.back, { line: waiting || keep, button: B.backButton, action: "go", note, swap: o.kept ? B.closeThere : "" });
    return m("ready", "ready", B.ready, { line: waiting || keep, button: B.button, action: "go", note });
  };
  // Chat beside the slides: { type: "side", chat: [{ name, text }] }. At most SIDE.lines lines (the newest), plain text only.
  // null: not a side message. An empty list clears the column.
  Rules.SIDE = { lines: 6, name: 40, text: 200 };
  // A Rooms room's cards for this page to draw over the screen it shows (the Mac's `cards`, day 29). Anything odd is no card.
  Rules.roomCards = function (m) {
    const q = m && m.question, j = m && m.join;
    return {
      question: q && typeof q.text === "string" && q.text ? Object.assign({ text: q.text, name: String(q.name || "") }, q.noName === "1" ? { noName: true } : null) : null,   // noName: a team question, no asker to name
      join: j && typeof j.code === "string" && j.code ? { address: String(j.address || ""), code: j.code, qr: String(j.qr || "") } : null,
      ground: m && /^#[0-9a-fA-F]{6}$/.test(m.ground) ? m.ground : "#F5F2EC",
    };
  };
  Rules.sideMessage = function (m) {
    if (!m || m.type !== "side" || !Array.isArray(m.chat)) return null;
    const clean = (s, max) => String(typeof s === "string" ? s : "").replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
    return m.chat.map((l) => ({ name: clean(l && l.name, Rules.SIDE.name), text: clean(l && l.text, Rules.SIDE.text) })).filter((l) => l.text).slice(-Rules.SIDE.lines);
  };

  // ---------- The set-up scenes (owner, 2026-12-17): each step is a full-window picture; these are its pure layout parts.
  // Chrome's screen picker (measured on a real Mac, 2026-12-17) is a tab-modal dialog about 606 wide and 532 tall, centred, its top edge at
  // the very top of the page. While it is open our page is covered there, so pointers sit in the gutters beside it. Returns the box and
  // the three places the steps point at: `tab` (the right third of the tab row: Entire screen), `panel` (the middle of the big panel: on
  // a Mac "Choose a screen"), `share` (the Share button, bottom right). `room` is the free width either side.
  Rules.pickerFootprint = function (vw, vh) {
    vw = Math.max(0, +vw || 0); vh = Math.max(0, +vh || 0);
    const width = Math.max(0, Math.min(606, vw - 32)), height = Math.max(0, Math.min(532, vh - 16));
    const left = Math.round((vw - width) / 2), top = 0;
    return {
      left, top, width, height,
      tab: { x: left + Math.round(width * 5 / 6), y: top + 95 },
      panel: { x: left + Math.round(width / 2), y: top + Math.round((125 + height - 70) / 2) },
      share: { x: left + width - 24 - 32, y: top + height - 36 },
      room: { left: left, right: Math.max(0, vw - left - width) },
    };
  };
  // The three numbered pointers' words. A Mac has no thumbnails in Chrome's picker: "Choose a screen" opens the system picker.
  Rules.pickerSteps = function (platform) { return ["Entire screen", platform === "mac" ? "Choose a screen" : "Your laptop", "Share"]; };
  // Chrome's permission bubble: 16 px from the left, flush with the top of the page, about 336 wide.
  Rules.BUBBLE = { left: 16, top: 0, width: 336, height: 212 };
  // An arrow from (x1,y1) to (x2,y2) bowing sideways by `bend` (px, negative the other way): a curve and the arrowhead's points.
  Rules.arrowPath = function (x1, y1, x2, y2, bend, head) {
    head = head || 14; bend = bend || 0;
    const dx = x2 - x1, dy = y2 - y1, len = Math.hypot(dx, dy) || 1, nx = -dy / len, ny = dx / len;
    const cx = (x1 + x2) / 2 + nx * bend, cy = (y1 + y2) / 2 + ny * bend;
    // the tangent at the end points from the control point to the tip
    let tx = x2 - cx, ty = y2 - cy; const tl = Math.hypot(tx, ty) || 1; tx /= tl; ty /= tl;
    const bx = x2 - tx * head, by = y2 - ty * head, wx = -ty * head * 0.55, wy = tx * head * 0.55;
    const f = (n) => Math.round(n * 10) / 10;
    return { d: "M" + f(x1) + " " + f(y1) + " Q" + f(cx) + " " + f(cy) + " " + f(bx) + " " + f(by),
      head: f(x2) + "," + f(y2) + " " + f(bx + wx) + "," + f(by + wy) + " " + f(bx - wx) + "," + f(by - wy) };
  };
  // What to ask getDisplayMedia for: the whole laptop screen, never this tab, no switching to another surface afterwards. The picture
  // goes to the big screen too, so it is asked for at the screen's own pixels (`screen` = { width, height, dpr }).
  // The computer's sound comes in the same picker as the screen (day 27): as music, nothing filtered. A member a browser does not
  // know is ignored, and a browser or screen with no sound to give just shares the picture.
  const withSound = (options, sound) => (sound ? Object.assign(options, {
    audio: { echoCancellation: false, noiseSuppression: false, autoGainControl: false, restrictOwnAudio: true },
    systemAudio: "include", windowAudio: "system",
  }) : options);
  // Stereo and a music bitrate for the sound's Opus line, in the Mac's answer (that is what our encoder follows).
  Rules.SOUND_BITRATE = 128000;
  Rules.musicSdp = function (sdp) {
    const want = { stereo: "1", "sprop-stereo": "1", maxaveragebitrate: String(Rules.SOUND_BITRATE) };
    const added = Object.keys(want).map((k) => k + "=" + want[k]);
    return String(sdp).split(/(?=^m=)/m).map((part) => {
      const rtp = part.indexOf("m=audio") === 0 && /^a=rtpmap:(\d+) opus\/48000[^\r\n]*/mi.exec(part);
      if (!rtp) return part;
      const fmtp = new RegExp("^a=fmtp:" + rtp[1] + " ([^\\r\\n]*)", "m");
      if (!fmtp.test(part)) return part.replace(rtp[0], () => rtp[0] + "\r\na=fmtp:" + rtp[1] + " " + added.join(";"));
      return part.replace(fmtp, (all, have) => "a=fmtp:" + rtp[1] + " " + have.split(";").filter((kv) => kv && !(kv.split("=")[0].trim() in want)).concat(added).join(";"));
    }).join("");
  };
  Rules.shareOptions = function (screen, sound) {
    return withSound({
      video: Rules.roomCaptureVideo(screen, { displaySurface: "monitor" }),
      // monitorTypeSurfaces must stay "include": "exclude" together with displaySurface "monitor" throws a TypeError.
      audio: false, selfBrowserSurface: "exclude", surfaceSwitching: "exclude", monitorTypeSurfaces: "include", preferCurrentTab: false,
    }, sound);
  };
  // The share-only flow (the Mac's Projector draws it): a whole screen is the default pick, but a window or a tab is fine, so `displaySurface`
  // is only a hint and nothing is judged afterwards (no laptop-versus-big-screen verdict). Never this tab; no switching afterwards.
  Rules.shareOnlyOptions = function (screen, sound) {
    return withSound({
      video: Rules.roomCaptureVideo(screen, { displaySurface: "monitor" }),
      // surfaceSwitching "include": the browser's own "share this tab/window instead" works here; the room flow keeps "exclude".
      audio: false, selfBrowserSurface: "exclude", surfaceSwitching: "include", monitorTypeSurfaces: "include", preferCurrentTab: false,
    }, sound);
  };
  // Can this browser knock at all? Any desktop browser that can capture a screen (Safari and Firefox too): whether it can ALSO do the
  // room flow (canPresentHere) only matters once the Mac says its Projector is off.
  Rules.canKnockHere = function (o) {
    o = o || {};
    const phone = o.mobile === true || /Android|iPhone|iPad|iPod|Mobile/.test(String(o.ua || ""));
    return !!o.canCapture && !phone;
  };
  // The picker pointers' words in the share-only flow: any screen, window or tab, so the middle one is not "your laptop".
  Rules.pickerStepsShareOnly = function (platform) { return ["Entire screen", platform === "mac" ? "Choose a screen" : "Your screen", "Share"]; };
  // The picker only hints, so after the pick the track says what was really shared: only a whole screen ("monitor"), and it must be
  // the laptop's own (internal) screen, never the big screen. o = { surface, settings: {width,height}, screens (plain copies), dpr }.
  Rules.PICK_SCREEN_NOTE = "Pick your laptop screen";
  Rules.BIG_SCREEN_PICKED_NOTE = "That is the audience screen. Pick your laptop screen";
  Rules.SHARE_AGAIN = "Share again";
  Rules.BOTH_SCREENS_NOTE = "That is both screens. Pick only your laptop screen";
  Rules.shareVerdict = function (o) {
    o = o || {};
    if (o.surface !== "monitor") return { ok: false, note: Rules.PICK_SCREEN_NOTE, again: Rules.SHARE_AGAIN };
    if (Rules.capturedWholeDesktop(o.settings, o.screens, o.dpr)) return { ok: false, note: Rules.BOTH_SCREENS_NOTE, again: Rules.SHARE_AGAIN };
    const idx = Rules.capturedScreenIndex(o.settings, o.screens, o.dpr), sc = idx >= 0 && o.screens ? o.screens[idx] : null;
    // "isInternal false" only means "the big screen" where the browser knows the built-in panel (some screen says true): on Linux
    // every screen says false, which is "unknown", never a refusal.
    if (sc && sc.isInternal === false && Rules.internalKnown(o.screens)) return { ok: false, note: Rules.BIG_SCREEN_PICKED_NOTE, again: Rules.SHARE_AGAIN };
    return { ok: true, note: null };
  };
  // What Stop does, in order, so the page and the tests agree: the Mac is told first, then the capture ends.
  Rules.STOP_STEPS = ["tell-mac", "end-capture", "leave-fullscreen", "back-to-ready"];

  // Which `share` kind follows a control message (null: none does). The Mac uses it to decide who draws the question and join
  // cards: `roomScreen` once the laptop screen is on the room screen, `none` after a stop. (An old Mac also knows greenroomTab,
  // otherTab, screen and pdf: this page no longer sends them.)
  Rules.shareKindFor = function (msg, mode) {
    if (!msg) return null;
    if (msg.type === "stop") return "none";
    if (msg.type !== "hello" || msg.mode !== "stream") return null;
    return mode === "room" ? "roomScreen" : "none";
  };

  // ---------- The big screen (owner, 2026-12-17)
  // The tab goes full screen on the external screen; the laptop shows only presenter controls (never a picture of the share,
  // which would be an endless mirror). The share is the whole laptop screen.
  Rules.ROOM = { leave: "Leave full screen", enter: "Full screen" };
  Rules.roomFsLabel = function (isFullscreen) { return isFullscreen ? Rules.ROOM.leave : Rules.ROOM.enter; };
  // screens: [{ isPrimary, isInternal, left, top, width, height }] (plain copies of ScreenDetailed); current: the index of the screen
  // this tab sits on. The big screen is not the one the tab is on: an external one first, then a non-primary one, then the first
  // other. `tried`: indexes already sent to that did not turn out to be the big screen (asked second, they are skipped unless
  // nothing else is left). -1 when there is no other screen.
  Rules.pickRoomScreen = function (screens, current, tried) {
    const skip = new Set(tried || []);
    const pick = (avoid) => {
      let best = -1, bestScore = -1;
      (screens || []).forEach((sc, i) => {
        if (i === current || (avoid && skip.has(i))) return;
        const score = (sc && sc.isInternal === false ? 2 : 0) + (sc && !sc.isPrimary ? 1 : 0);
        if (score > bestScore) { best = i; bestScore = score; }
      });
      return best;
    };
    const fresh = pick(true);
    return fresh >= 0 ? fresh : pick(false);
  };
  // Does the browser know which screen is the laptop's own panel? Only when some screen says isInternal === true (Chrome knows built-in
  // panels on Mac, Windows and ChromeOS; on Linux every screen says false, or nothing). Otherwise `isInternal` is UNKNOWN.
  Rules.internalKnown = function (screens) { return (screens || []).some((s) => s && s.isInternal === true); };
  // The screen list with `isInternal` made trustworthy. Known: unchanged. Unknown: the screen the tab sat on before it was sent anywhere
  // (`laptopIdx`: the laptop, since the page starts and shares there) becomes the internal one and the others not, when there is more
  // than one screen; with no such index every `isInternal` is left undefined (never false) so no rule reads it as "the big screen".
  Rules.resolveInternal = function (screens, laptopIdx) {
    const list = screens || [];
    if (!list.length || Rules.internalKnown(list)) return list;
    const ok = list.length > 1 && laptopIdx >= 0 && laptopIdx < list.length;
    return list.map((s, i) => Object.assign({}, s, { isInternal: ok ? i === laptopIdx : undefined }));
  };
  // The capture is the whole desktop (two screens stitched together, as "Entire screen" is on older X11): its size is the bounding box
  // of the screens (in CSS pixels or device pixels) and no single screen has that shape. Needs two or more screens.
  Rules.capturedWholeDesktop = function (settings, screens, dpr) {
    const w = settings && settings.width, h = settings && settings.height, list = (screens || []).filter((s) => s && s.width > 0 && s.height > 0);
    if (!(w > 0 && h > 0) || list.length < 2) return false;
    const x0 = Math.min(...list.map((s) => s.left || 0)), y0 = Math.min(...list.map((s) => s.top || 0));
    const bw = Math.max(...list.map((s) => (s.left || 0) + s.width)) - x0, bh = Math.max(...list.map((s) => (s.top || 0) + s.height)) - y0;
    const near = (a, b) => Math.abs(a - b) <= Math.max(4, b * 0.02);
    const scale = dpr > 0 ? dpr : 1;
    const wide = (near(w, bw) && near(h, bh)) || (near(w, bw * scale) && near(h, bh * scale));
    const single = list.some((s) => (near(w, s.width) && near(h, s.height)) || (near(w, s.width * scale) && near(h, s.height * scale)));
    return wide && !single;
  };
  // Which screen a capture shows, from its size: the one screen whose shape (and, if several share it, size) matches. -1 when
  // that cannot be told (two displays of the same size and shape).
  Rules.capturedScreenIndex = function (settings, screens, dpr) {
    const w = settings && settings.width, h = settings && settings.height;
    if (!(w > 0 && h > 0) || !screens || !screens.length) return -1;
    const scale = dpr > 0 ? dpr : 1;
    const shape = [];
    screens.forEach((sc, i) => { if (sc && sc.width > 0 && sc.height > 0 && Math.abs(sc.width / sc.height - w / h) < 0.01) shape.push(i); });
    if (shape.length === 1) return shape[0];
    const exact = shape.filter((i) => Math.round(screens[i].width * scale) === w && Math.round(screens[i].height * scale) === h);
    return exact.length === 1 ? exact[0] : -1;
  };
  // B (owner 2026-12-20, "what the people see is what the recording should see"): is a screen of the captured shape still in the list?
  // true when it cannot be told (no size, no list), so only a plain loss says false.
  Rules.screenListed = function (settings, screens) {
    const w = settings && settings.width, h = settings && settings.height;
    if (!(w > 0 && h > 0) || !screens || !screens.length) return true;
    return screens.some((sc) => sc && sc.width > 0 && sc.height > 0 && Math.abs(sc.width / sc.height - w / h) < 0.01);
  };
  // The state the Mac is told on `control` as {"type":"screen","state":...}: "none" when the shared picture is gone (the capture ended or
  // muted, or the display it shows is no longer listed, which a frozen capture does not report itself), else "live". A display that was
  // never matched at the start (`listedAtStart` false) cannot be called gone: a wrong "none" blacks out the recording.
  Rules.screenState = function (o) {
    o = o || {};
    if (o.ended || o.muted) return "none";
    if (o.listedAtStart === true && o.listedNow === false) return "none";
    return "live";
  };
  Rules.screenMessage = function (state) { return { type: "screen", state: state === "none" ? "none" : "live" }; };
  // Two screens of one size and shape cannot be told apart by comparing sizes.
  Rules.sameSize = function (a, b) { return !!a && !!b && a.width > 0 && a.height > 0 && a.width === b.width && a.height === b.height; };
  // What the Mac is told on `control` when the tab loses the big screen (hidden, or left full screen) and when it is back.
  Rules.roomState = function (o) { o = o || {}; return !o.hidden && !!o.fullscreen && o.onBig !== false && o.extended !== false ? "ok" : "lost"; };
  // The one rule: the room picture only ever shows on the big screen. It paints only when the tab is visible, full screen, the screen
  // list is known, the screen it is on is not the laptop's own (`currentIsInternal` === false) and the desktop is extended. Anything
  // else, or anything unknown, hides it at once (a full-screen tab that macOS moved to the laptop would show an endless mirror).
  Rules.roomVerdict = function (o) {
    o = o || {};
    // Where the browser cannot say (not a boolean), the screen the tab was sent to counts as the big one: it is another screen than the laptop's.
    const big = o.currentIsInternal === false || (typeof o.currentIsInternal !== "boolean" && o.currentIsTarget === true) || o.secondary === true;   // `secondary`: see roomFacts
    return !o.hidden && (!!o.fullscreen || !!o.covering) && !!o.detailsKnown && big && o.isExtended === true ? "show" : "hide";
  };
  Rules.roomMessage = function (state) { return state === "lost" || state === "ok" ? { type: "room", state } : null; };
  // The message to send when the state changed from `prev` to `next` (null: nothing changed, or not live yet).
  Rules.roomTransition = function (prev, next) { return prev === next ? null : Rules.roomMessage(next); };
  // Never a preview of the share on the laptop: only the big screen's own view (the full-screen element) holds the picture.
  Rules.showsPreview = function () { return false; };

  // The Allow step (owner, 2026-12-18): while Chrome's own prompt is expected the picture host carries data-asking="1" (the picture zooms into the prompt); if the
  // permission has not changed 6 s after the click, a line says where to look. `since`: ms time of the click (0: not waiting).
  Rules.ALLOW = { helpMs: 6000, helpLine: "Don\u2019t see it? Click the icon at the left of the address bar." };
  Rules.allowHelp = function (o) { return !!(o && o.waiting && o.since > 0 && o.now - o.since >= Rules.ALLOW.helpMs); };

  // ---------- Greenroom in its own window (owner, 2026-12-18; docs/specs/stage-webrtc.md S13.9)
  // requestFullscreen({screen}) moves the WHOLE browser window, with every tab in it. So before the page ever goes to the big screen it
  // runs in a popup of its own (window.open at the first click); only that window moves.
  const OWN = Rules.OWN_WINDOW = { name: "greenroom-present", width: 1100, height: 760 };
  // "own" (a window of its own: the popup this page opens, named `greenroom-present`, or any window without a toolbar) or "tab".
  // `opener` is kept for the caller's sake; it does not decide (a popup keeps its name after the tab that opened it is closed).
  Rules.ownWindowVerdict = function (o) {
    o = o || {};
    if (o.name === OWN.name) return "own";
    if (o.toolbarVisible === false) return "own";
    return "tab";
  };
  // The URL the popup opens: this page, with the code in the hash so the code carries (a #demo-setup preview keeps its hash and query).
  // `nonce` (a click's own number) goes in the query as `go=`: a window with this name that is already open is then given a different
  // address, so Chrome reloads it and it knocks afresh. With only the #hash changed (or nothing changed) it would stay where it was.
  Rules.ownWindowUrl = function (href, code, nonce) {
    const u = String(href || "").split("#");
    const hash = u.slice(1).join("#");
    if (hash === "demo-setup" || !Rules.isCode(code)) return String(href || "");
    let base = u[0].replace(/([?&])go=[^&]*&?/, "$1").replace(/[?&]$/, "");
    if (nonce) base += (base.indexOf("?") >= 0 ? "&" : "?") + "go=" + encodeURIComponent(String(nonce));
    return base + "#" + code;
  };
  // The own window's address changed to a (new) code after it loaded: "ignore" (no code, or it is the session it already has: it just
  // stays in front), or "restart" (another code, or the same one after the session ended or the page fell back to the code boxes).
  Rules.ownHashAction = function (o) {
    o = o || {};
    if (!Rules.isCode(o.given)) return "ignore";
    if (o.given === o.code && !o.ended && o.scr !== "code" && o.scr !== "trouble") return "ignore";
    return "restart";
  };
  // Which screen the page shows first (owner, 2026-12-18: "I was asked the code a second time"). Once a valid code is known the editable code form
  // is never the answer by itself:
  //   "code"    no valid code, or the presenter asked for the form (typed a code, or pressed "Use a different code": `typedByUser`)
  //   "knock"   an own window (or a tab that carries on itself) with a valid code: it asks the host at once, the browser check already passed
  //   "trouble" the same window, after an error (`lastError`): the message and Try again, never the code form
  //   "start"   a normal tab with a valid code: "Present on the big screen", the code as a line, one Start button (it opens the own window)
  Rules.startScreen = function (o) {
    o = o || {};
    if (!o.hasValidCode || o.typedByUser) return "code";
    if (o.inOwnWindow) return o.lastError ? "trouble" : "knock";
    return "start";
  };
  // The code the page starts from: the address (#CODE) first, then the one remembered for this tab. "" when neither is a code.
  Rules.startCode = function (fromHash, remembered) {
    const h = Rules.cleanCode(fromHash), r = Rules.cleanCode(remembered);
    return Rules.isCode(h) ? h : Rules.isCode(r) ? r : "";
  };
  Rules.START_VIEW = { title: "Present on the audience screen", button: "Start", other: "Use a different code", troubleTitle: "That didn\u2019t work", again: "Try again" };
  Rules.startLine = function (code) { return Rules.isCode(Rules.cleanCode(code)) ? "Code " + Rules.groupCode(code) : ""; };
  // What the trouble screen says: the page's own words, or a plain line when a path had none.
  Rules.troubleLine = function (message) { const m = String(message || "").trim(); return m || "Greenroom couldn\u2019t reach the host. Try again."; };
  // Centred on one screen: the laptop's own (isInternal) when screens are known, else `current`, else the first; with no list at all,
  // `fallback` (the page's own `window.screen` available area). Never bigger than the screen's available area.
  Rules.ownWindowPlacement = function (screens, current, fallback) {
    const list = screens || [];
    let at = list.findIndex((s) => s && s.isInternal === true);
    if (at < 0 && current >= 0 && current < list.length) at = current;
    if (at < 0 && list.length) at = 0;
    const s = at >= 0 ? list[at] : (fallback || null);
    const num = (v, d) => (typeof v === "number" && isFinite(v) ? v : d);
    const left = s ? num(s.availLeft, num(s.left, 0)) : 0, top = s ? num(s.availTop, num(s.top, 0)) : 0;
    const aw = s ? num(s.availWidth, num(s.width, 0)) : 0, ah = s ? num(s.availHeight, num(s.height, 0)) : 0;
    const width = aw > 0 ? Math.min(OWN.width, aw) : OWN.width, height = ah > 0 ? Math.min(OWN.height, ah) : OWN.height;
    return { left: Math.round(left + Math.max(0, (aw - width) / 2)), top: Math.round(top + Math.max(0, (ah - height) / 2)), width: Math.round(width), height: Math.round(height) };
  };
  Rules.ownWindowFeatures = function (p) { return "popup,width=" + p.width + ",height=" + p.height + ",left=" + p.left + ",top=" + p.top; };
  // The calm screen the original tab shows once the window is open.
  Rules.OWN_WINDOW_VIEW = {
    title: "Greenroom is in its own window", line: "So only that window moves to the audience screen. Your other tabs stay here.",
    button: "Show the Greenroom window", here: "Present from this tab instead", hereNote: "Go will then move this whole window, with its tabs, to the audience screen.",
  };
  // Shown above Go when the page is still in a tab (the pop-up was blocked, or "Present from this tab instead").
  Rules.GO_TAB_WARNING = "Go moves this whole window, with its other tabs, to the audience screen. Drag this tab out into its own window first, or press Go anyway.";
  Rules.goWarning = function (o) { return o && o.step === "go" && !o.own ? Rules.GO_TAB_WARNING : ""; };

  // ---------- The laptop controls window (owner, 2026-12-18; docs/specs/stage-webrtc.md S13.8)
  // One tap on Go puts this tab full screen on the big screen AND opens a small controls window on the laptop (`controls.html`).
  // The window carries no video: it talks to the tab over a BroadcastChannel and the tab keeps the capture.
  const CTL = Rules.CONTROLS = {
    path: "/present/controls.html", name: "greenroom-controls", width: 380, height: 520, margin: 16,
    beatMs: 2000, closedMs: 6000, closeAfterStopMs: 3000, tabMs: 5000,
  };
  // One channel per page load, so two presenters in one browser never hear each other and a reload reads as "closed".
  Rules.controlsChannel = function (id) { return "greenroom-present-" + String(id || "").replace(/[^A-Za-z0-9_-]/g, "").slice(0, 32); };
  // Where the window goes: the laptop's own screen (isInternal), else a screen that is not the big one (the tab's target, else the
  // tab's own), else the first. Top-right of that screen's available area (menu bar and Dock left out), clamped inside it.
  // `screens`: [{ isInternal, left, top, width, height, availLeft?, availTop?, availWidth?, availHeight? }]; `target`: index of the
  // big screen (-1 unknown); `current`: the index of the screen the tab is on now (-1 unknown).
  Rules.controlsPlacement = function (screens, target, current, size) {
    const list = screens || [], w0 = (size && size.width) || CTL.width, h0 = (size && size.height) || CTL.height;
    let at = list.findIndex((s) => s && s.isInternal === true);
    if (at < 0) at = list.findIndex((s, i) => i !== target && i === current);
    if (at < 0) at = list.findIndex((s, i) => i !== target);
    if (at < 0) at = list.length ? 0 : -1;
    const s = at >= 0 ? list[at] : null;
    const num = (v, d) => (typeof v === "number" && isFinite(v) ? v : d);
    const rect = s ? {
      left: num(s.availLeft, num(s.left, 0)), top: num(s.availTop, num(s.top, 0)),
      width: num(s.availWidth, num(s.width, 0)) || w0 + 2 * CTL.margin, height: num(s.availHeight, num(s.height, 0)) || h0 + 2 * CTL.margin,
    } : { left: 0, top: 0, width: w0 + 2 * CTL.margin, height: h0 + 2 * CTL.margin };
    const width = Math.min(w0, rect.width), height = Math.min(h0, rect.height);
    const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
    const left = clamp(rect.left + rect.width - width - CTL.margin, rect.left, rect.left + rect.width - width);
    const top = clamp(rect.top + CTL.margin, rect.top, rect.top + rect.height - height);
    return { screen: at, left: Math.round(left), top: Math.round(top), width: Math.round(width), height: Math.round(height) };
  };
  Rules.controlsFeatures = function (p) { return "popup,width=" + p.width + ",height=" + p.height + ",left=" + p.left + ",top=" + p.top; };
  // The tab's own state as the window needs it. live: the capture is running; roomState: "ok" on the big screen, "left" the tab left
  // full screen or the big screen, "lost" the big screen disconnected; conn: the link to the Mac; step: the guide's step.
  Rules.controlsRoomState = function (step, live) { return !live ? "left" : step === "lost" ? "lost" : step === "live" || step === "confirm" ? "ok" : "left"; };
  Rules.controlsConn = function (state) { return state === "live" ? "ok" : state === "connecting" ? "connecting" : "lost"; };
  Rules.controlsState = function (o) {
    o = o || {};
    const live = !!o.live;
    const st = { t: "state", live, roomState: o.roomState === "ok" || o.roomState === "lost" ? o.roomState : "left",
      conn: o.conn === "ok" || o.conn === "connecting" ? o.conn : "lost", step: String(o.step || "") };
    if (o.hidden === true) st.hidden = true;   // they have hidden their screen
    if (o.canHide === true) st.canHide = true;   // a room: "Hide my screen" is offered
    if (o.controlsOpen !== undefined) st.controlsOpen = o.controlsOpen === true;   // only the own window says it: is the laptop controls window open
    return st;
  };
  Rules.HIDE = { hide: "Hide my screen", show: "Show my screen" };
  Rules.controlsBeat = function () { return { t: "beat" }; };
  // Whatever arrives on the channel, checked: a message of a known shape (normalised), else null.
  Rules.controlsMessage = function (m) {
    if (!m || typeof m !== "object") return null;
    if (m.t === "state") return Rules.controlsState(m);
    if (m.t === "beat" || m.t === "stop" || m.t === "back" || m.t === "hello" || m.t === "bye" || m.t === "controls" || m.t === "focus" || m.t === "focused" || m.t === "unfocused" || m.t === "ended" || m.t === "hide" || m.t === "show") return { t: m.t };
    return null;
  };
  // The window has not heard the tab since `lastSeen` (ms): closed after CTL.closedMs.
  Rules.controlsClosed = function (lastSeen, now) { return !(now - lastSeen < CTL.closedMs); };
  // What the window shows. st: the last state heard (or null), seenLive: the capture was running at some point, closed: heartbeat gone.
  // key: live | off (not on the big screen) | starting | stopped | closed. dot: ok | wait | bad. stop/back: which buttons show.
  Rules.controlsView = function (st, seenLive, closed) {
    const base = { stop: false, back: false, close: false, conn: "" };
    if (closed) return Object.assign(base, { key: "closed", title: "Greenroom closed", line: "The page that was presenting is gone. Nothing is going to the audience screen.", dot: "bad", close: true });
    if (!st) return Object.assign(base, { key: "starting", title: "Getting ready…", line: "Waiting for the Greenroom page.", dot: "wait" });
    if (!st.live) {
      if (seenLive) return Object.assign(base, { key: "stopped", title: "Presentation stopped", line: "Nothing is going to the audience screen.", dot: "wait" });
      return Object.assign(base, { key: "starting", title: "Getting ready…", line: "Your slides are about to go to the audience screen.", dot: "wait", stop: true });
    }
    const conn = st.conn === "ok" ? "Connected to Greenroom" : st.conn === "connecting" ? "Connecting to Greenroom…" : "Connection lost. Trying again…";
    const dot = st.conn === "ok" ? "ok" : st.conn === "connecting" ? "wait" : "bad";
    if (st.roomState === "ok") return Object.assign(base, { key: "live", title: "You’re live", line: "Your slides are on the audience screen.", dot, conn, stop: true });
    if (st.roomState === "lost") return Object.assign(base, { key: "off", title: "The audience screen disconnected", line: "Plug it back in, or connect it again.", dot: "bad", conn, stop: true, back: true });
    return Object.assign(base, { key: "off", title: "Not on the audience screen", line: "Your slides left the audience screen. Press Go in the Greenroom tab to put them back.", dot: "wait", conn, stop: true, back: true });
  };

  // ---------- The way out on the big screen (owner, 2026-12-18; docs/specs/stage-webrtc.md S13.10)
  // While live and full screen, moving the mouse over the big-screen page (or a key, or a touch) shows a small bar: Stop presenting,
  // Exit full screen, and Open controls when the laptop controls window is not open. It hides after hideMs without movement. When the
  // controls window is closed while live the bar shows once for alertMs with Open controls lit. The bar is page markup on the big
  // screen: the capture is the laptop screen, so it is never in the picture and nothing about it goes to the Mac.
  const BAR = Rules.EXIT_BAR = { hideMs: 2500, alertMs: 4000, moveSlop: 4, settleMs: 600,
    stop: "Stop presenting", exit: "Exit full screen", controls: "Open controls" };
  // o: { live, fullscreen, msSinceMove (null = the mouse has not moved on this screen), controlsOpen, msSinceControlsClosed (null = it has
  // not just closed), hover (the pointer rests on the bar) } -> { visible, alert }.
  Rules.exitBarView = function (o) {
    o = o || {};
    const on = !!o.live && !!o.fullscreen;
    const within = (v, ms) => typeof v === "number" && isFinite(v) && v >= 0 && v < ms;
    // Closing the laptop controls never shows anything on the big screen by itself (owner, 2026-12-18: the audience would see it). The
    // bar shows only when the presenter's own mouse moves there; "Open controls" is then lit if no controller is open.
    const alert = on && !o.controlsOpen && within(o.msSinceMove, BAR.hideMs);
    return { visible: on && (!!o.hover || within(o.msSinceMove, BAR.hideMs)), alert };
  };
  Rules.exitBarButtons = function (o) { return { stop: true, exit: true, controls: !(o && o.controlsOpen) }; };
  // S is Stop only while the bar is showing and no modifier is held.
  Rules.exitBarKey = function (key, visible, mods) { return !!visible && !(mods && (mods.meta || mods.ctrl || mods.alt)) && (key === "s" || key === "S"); };
  // A mouse move counts when it really travelled (a window that just opened full screen can fire a stray, motionless move).
  Rules.exitBarMoved = function (dx, dy, sinceFullscreenMs) { return Math.hypot(dx || 0, dy || 0) >= BAR.moveSlop && !(sinceFullscreenMs < BAR.settleMs); };

  // The original tab while Greenroom runs in its own window (S13.9) can also stop it: the own window posts the same state messages on a
  // channel named for the code (the controls channel's id is random per page load, so the tab cannot know it) and the tab posts `stop`.
  Rules.ownChannel = function (code) { return Rules.controlsChannel("own-" + String(code || "").replace(/\D/g, "").slice(0, 6)); };
  // What the tab shows: st/seenLive/closed as for controlsView. live: key live or off (stop + status), else the plain words.
  Rules.OWN_TAB_LIVE_LINE = "You\u2019re live. Stop from the Greenroom controls window.";
  // ONE controller on the laptop (owner, 2026-12-18): in the own window flow the original tab is the controls while it is listening;
  // otherwise (presented from the tab itself, or the original tab is gone) the small controls window. An open controls window stays the one.
  Rules.controllerFor = function (o) {
    o = o || {};
    if (o.controlsOpen) return "controls";
    return o.ownWindow && o.tabAlive ? "tab" : "controls";
  };
  // The original tab was heard (any message on the own channel) at lastSeen: alive for tabMs.
  Rules.tabAlive = function (lastSeen, now) { return typeof lastSeen === "number" && lastSeen > 0 && now - lastSeen < CTL.tabMs; };
  // What the tab shows. sinceStopMs: time since the presentation stopped (null: not just stopped). Live: the same as controls.html (title,
  // line, connection, big Stop, Put it back). If the controls window is open as well it stays calm. After Stop: "Presentation stopped" for
  // closeAfterStopMs, then the plain S13.9 screen.
  Rules.ownTabView = function (st, seenLive, closed, sinceStopMs) {
    const base = Rules.OWN_WINDOW_VIEW, v = Rules.controlsView(st, seenLive, closed);
    const none = { live: false, title: base.title, line: base.line, conn: "", stop: false, back: false, show: true, controls: false, here: true, dot: "wait" };
    if (v.key === "live" || v.key === "off") {
      if (st && st.controlsOpen === true) return Object.assign({}, none, { live: true, line: Rules.OWN_TAB_LIVE_LINE, show: false, controls: true, here: false, dot: v.dot });
      return { live: true, title: v.title, line: v.line, conn: v.conn, stop: true, back: v.back, show: false, controls: false, here: false, dot: v.dot };
    }
    if (v.key === "stopped" && typeof sinceStopMs === "number" && sinceStopMs < CTL.closeAfterStopMs) return Object.assign({}, none, { title: v.title, line: v.line, show: false, here: false });
    return none;
  };

  // ---------- The host's slide on this page (docs/specs/stage-webrtc.md "The host's slide", stage-mode.md S15)
  // While the Mac has one of the host's own slides on air it sends it over `control`: `{"type":"hostslide","id":X}` (show X) or the
  // same with no id (take it off), `{"type":"hostslideData","id":X,"mime","size"}` followed by binary chunks of that picture once
  // this page asked for it (`{"type":"hostslideNeed","id":X}`; the page keeps a few, so the same picture is never sent twice).
  Rules.HOST_SLIDE = { keep: 4, maxBytes: 16 * 1024 * 1024, fadeMs: 220, caption: "Showing a slide from the host", mimes: ["image/jpeg", "image/png"] };
  const ID = /^[A-Za-z0-9_-]{1,64}$/;
  Rules.hostSlideMessage = function (m) {
    if (!m || typeof m !== "object") return null;
    if (m.type === "hostslide") {
      if (m.id == null || m.id === "") return { kind: "clear" };
      return typeof m.id === "string" && ID.test(m.id) ? { kind: "show", id: m.id } : null;
    }
    if (m.type === "hostslideData") {
      const H = Rules.HOST_SLIDE;
      if (typeof m.id !== "string" || !ID.test(m.id) || H.mimes.indexOf(m.mime) < 0) return null;
      if (!(Number.isInteger(m.size) && m.size > 0 && m.size <= H.maxBytes)) return null;
      return { kind: "data", id: m.id, mime: m.mime, size: m.size };
    }
    return null;
  };
  // Ask only when the picture is neither kept nor already on its way.
  Rules.hostSlideNeeds = function (id, cachedKeys, receivingId) { return (cachedKeys || []).indexOf(id) < 0 && receivingId !== id; };
  Rules.hostSlideKeepsReceiving = function (recv, shownId) { return !!recv && recv.id === shownId; };
  Rules.hostSlideAsk = function (id) { return { type: "hostslideNeed", id }; };
  Rules.hostSlideFeatures = function () { return { type: "features", hostSlide: true }; };
  // A header starts a fresh picture (a half-sent older one is dropped); chunks with no header are dropped; more than promised abandons it.
  Rules.hostSlideBegin = function (d) { return { id: d.id, mime: d.mime, size: d.size, got: 0 }; };
  Rules.hostSlideChunk = function (recv, bytes) {
    if (!recv) return { recv: null, done: false };
    const got = recv.got + bytes;
    if (got > recv.size) return { recv: null, done: false, bad: true };
    const next = { id: recv.id, mime: recv.mime, size: recv.size, got };
    return { recv: next, done: got === recv.size };
  };
  // A finished picture shows only if it is the one wanted now: the last click wins.
  Rules.hostSlideShows = function (wantedId, arrivedId) { return !!wantedId && wantedId === arrivedId; };
  // Least recently used goes first: `keys` in use order (oldest first); `id` becomes the newest.
  Rules.hostSlideCache = function (keys, id) {
    const next = (keys || []).filter((k) => k !== id); next.push(id);
    const evict = next.length > Rules.HOST_SLIDE.keep ? next.splice(0, next.length - Rules.HOST_SLIDE.keep) : [];
    return { keys: next, evict };
  };
  // Full bleed on the room picture; inside the page (never forcing full screen) on the Ready screen.
  Rules.hostSlidePlace = function (scr) {
    if (scr === "room") return "stage";
    if (scr === "ready") return "inline";
    return "hidden";
  };
  Rules.hostSlideFade = function (reduced) { return reduced ? 0 : Rules.HOST_SLIDE.fadeMs; };

  // ---------- Motion of the room-screen cards (owner, 2026-12-17: "questions coming in", a QR that assembles, a calm switch).
  // Everything here is a number or a pure function of time, so the Mac's drawing (StageCardDrawing) can play the same curves
  // frame by frame: opacity, translate, scale, wipe and per-module timing only. No blur, no physics. Times are milliseconds.
  Rules.EASE = {
    out: function (p) { p = Math.min(1, Math.max(0, p)); return 1 - Math.pow(1 - p, 3); },
    inOut: function (p) { p = Math.min(1, Math.max(0, p)); return p < .5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2; },
  };
  // CSS spellings of the same curves, for the page.
  Rules.EASE_CSS = { soft: "cubic-bezier(.22, 1, .36, 1)", out: "cubic-bezier(.215, .61, .355, 1)", inOut: "cubic-bezier(.645, .045, .355, 1)", in: "cubic-bezier(.55, .055, .675, .19)" };
  Rules.CARD_MOTION = {
    question: {
      in: { ms: 560, rise: 24 }, bar: { delay: 280, ms: 380 }, lineBase: 340, lineStagger: 90, lineMs: 380, lineRise: 4, nameGap: 220, nameMs: 200, maxLines: 6,
      switchOut: { ms: 220, rise: 6 }, height: { ms: 340 }, barRetract: { ms: 220 }, barRewipe: { ms: 280 }, switchBase: 160,
      out: { ms: 260, drop: 8 },
    },
    // The slide making room for the question card at the top (owner, 2026-12-17): it eases down and scales into the space below the
    // card's band. Plays with the card: in over the hop's time, out over the card's exit, and follows a switch's height change.
    room: { inMs: 560, outMs: 260, heightMs: 340 },
    // The join card. Its QR comes in as a "Flip board" (owner, 2026-12-17: chosen from four): every module is a pale tile on a departure
    // board; the tiles flip over, a diagonal cascade, to show their true colour, and the code's digits flip like a split-flap. Every
    // time below is ms from `qrStart`, and alone; `quick` (a question is already up, so the card is the small side panel) plays
    // everything in 0.65 of the time. t: the QR's own timing; k: unitless shape numbers (never scaled); digits: the code's,
    // left to right; addr: the address fade.
    join: { card: { ms: 480, rise: 12 }, qrStart: 80, out: { ms: 250, drop: 8 }, quick: .65,
      t: { boardIn: 160, flipStart: 120, flipSpan: 760, jitter: 80, flipMs: 340, total: 1300 },
      k: { gap: .88, shade: .3 },
      digits: { start: 800, each: 80, ms: 300, rolls: 2 }, addr: { start: 1000, ms: 320 } },
    scrim: { inMs: 250, outMs: 250 },
    glide: { ms: 320, questionDelay: 80, textFadeOut: 160, textFadeIn: 220, textFadeInDelay: 90 },
    reducedMs: 150,
  };

  // What a card's contents are, as one string (null = nothing up). Two cards with the same key are the same card.
  Rules.cardKey = function (kind, card) {
    if (!card) return null;
    if (kind === "question") return "q\n" + String(card.text || "") + "\n" + String(card.name || "");
    if (kind === "join") return "j\n" + String(card.code || "") + "\n" + String(card.address || "") + "\n" + String(card.qr || "").length;
    return "c\n" + String(card.title || "") + "\n" + String(card.body || "");
  };
  // What a change needs: "in" (nothing -> a card), "switch" (a card -> other contents; the card itself stays), "out", or "none".
  Rules.cardTransition = function (prevKey, nextKey) {
    if (prevKey == null && nextKey == null) return "none";
    if (prevKey == null) return "in";
    if (nextKey == null) return "out";
    return prevKey === nextKey ? "none" : "switch";
  };

  // Where the cards sit, as fractions of the room picture (the Mac's StageCardLayout takes the same numbers). x and w are percent of
  // the picture's width, top (question) / bottom (join) is percent of its height; heights follow the contents. A lone question sits at the TOP, wide (owner, 2026-12-17: the back rows could not see it at the bottom), a lone join
  // card in the middle; with both up they go side by side, bottom aligned: the question on the left, a compact join panel on the right
  // (scale = the lone join card's size, times this). `scrim` is the picture's dimming (0..1): lighter with both so the room still reads.
  Rules.CARD_LAYOUT = {
    question: { x: 18, w: 64, top: 3 },
    join: { x: 34, w: 32, scale: 1 },
    both: { question: { x: 3, w: 64, top: 3 }, join: { x: 71, w: 26, scale: 26 / 32, bottom: 5 } },
    scrim: { one: .55, both: .32 },
  };
  Rules.cardLayout = function (up) {
    const q = !!(up && up.question), j = !!(up && up.join), L = Rules.CARD_LAYOUT;
    if (q && j) return { question: Object.assign({}, L.both.question), join: Object.assign({ anchor: "bottom" }, L.both.join), scrim: L.scrim.both };
    if (q) return { question: Object.assign({}, L.question), join: null, scrim: L.scrim.one };
    if (j) return { question: null, join: Object.assign({ anchor: "center" }, L.join), scrim: L.scrim.one };
    return { question: null, join: null, scrim: 0 };
  };
  // The slide makes room for the question card at the top: the band is the card's top margin, its REAL height and a gap; the slide
  // (aspect kept, centred) scales into what is left below. `cardH` is the card's height as a fraction of the picture's height.
  // Returns the pose of the slide: `scale` and `y` (the fraction of the picture's height it moves down; the origin is its top centre).
  // `p` (0..1, default 1) is how far the room is made. Never smaller than SLIDE_ROOM.minScale, whatever the card.
  Rules.SLIDE_ROOM = { gap: 2, minScale: .4 };
  Rules.slideRoom = function (cardH, p) {
    const top = Rules.CARD_LAYOUT.question.top, q = p == null ? 1 : Math.min(1, Math.max(0, p));
    const band = (top + Rules.SLIDE_ROOM.gap) / 100 + Math.max(0, cardH || 0);
    const scale = Math.max(Rules.SLIDE_ROOM.minScale, 1 - band);
    return { scale: 1 + (scale - 1) * q, y: band * q };
  };

  // ---------- the picture inside the shared screen (owner, 2026-12-17)
  // A slideshow playing full screen on a 16:10 laptop has black bars inside the capture. The page samples a small RGBA frame
  // (160 x 100) about once a second, finds the picture's rectangle by trimming uniform borders, and the big screen shows only that.
  // All rects are { x, y, w, h } as fractions (0..1) of the frame, origin top left.
  Rules.CROP = { dark: 16, tol: 8, share: .98, minTrim: .01, maxTrim: .4, minSide: .25, minMove: .015, needSeen: 2, ease: 300, every: 1000, sampleW: 160, sampleH: 100 };
  Rules.CROP_FULL = { x: 0, y: 0, w: 1, h: 1 };
  // Edge removal is never done in a Greenroom Rooms room: the screen is shown whole, exactly as shared. Two signs of one: the service's
  // `room: true` for the code, and a room's words in the Mac's `caps`. Until the Mac has been heard nothing is cut.
  Rules.cropAllowed = function (c) { return !!c && !c.roomPage && !c.macRoom && !!c.heard; };
  Rules.cropFull = function (r) { return !r || (r.x <= 0 && r.y <= 0 && r.w >= 1 && r.h >= 1); };
  const lumaOf = (d, i) => .2126 * d[i] + .7152 * d[i + 1] + .0722 * d[i + 2];
  // Is the frame (nearly) all black? A slide transition: it never changes the crop.
  Rules.cropBlack = function (rgba, w, h) {
    const n = w * h; if (!rgba || n <= 0) return true;
    let dark = 0; for (let i = 0; i < n; i++) if (lumaOf(rgba, i * 4) < Rules.CROP.dark) dark++;
    return dark >= n * .995;
  };
  // The content rect of one frame: borders trimmed from each edge while ~98% of a line is near-black or near the edge's own colour.
  // A solid border that is not black only counts when the opposite edge has the same colour (a menu bar on top alone is not a
  // border). Trims under 1% are noise, never more than 40% a side, and an implausible result is the full frame.
  Rules.contentRect = function (rgba, w, h) {
    const C = Rules.CROP, full = Object.assign({}, Rules.CROP_FULL);
    if (!rgba || !(w >= 8) || !(h >= 8) || rgba.length < w * h * 4 || Rules.cropBlack(rgba, w, h)) return full;
    const px = (x, y) => (y * w + x) * 4;
    // reference colour of an edge: per-channel median of its outermost line
    const ref = (pts) => { const c = [[], [], []]; pts.forEach((i) => { for (let k = 0; k < 3; k++) c[k].push(rgba[i + k]); }); return c.map((a) => { a.sort((p, q) => p - q); return a[a.length >> 1]; }); };
    const near = (i, r) => Math.abs(rgba[i] - r[0]) <= C.tol && Math.abs(rgba[i + 1] - r[1]) <= C.tol && Math.abs(rgba[i + 2] - r[2]) <= C.tol;
    const isBorder = (idxs, r) => { let ok = 0; for (let k = 0; k < idxs.length; k++) { const i = idxs[k]; if (lumaOf(rgba, i) < C.dark || near(i, r)) ok++; } return ok >= idxs.length * C.share; };
    const row = (y, x0, x1) => { const a = []; for (let x = x0; x < x1; x++) a.push(px(x, y)); return a; };
    const col = (x, y0, y1) => { const a = []; for (let y = y0; y < y1; y++) a.push(px(x, y)); return a; };
    const trim = (line, max) => { const r = ref(line(0)); let n = 0; while (n < max && isBorder(line(n), r)) n++; return { n, r }; };
    const maxY = Math.floor(h * C.maxTrim), maxX = Math.floor(w * C.maxTrim);
    const T = trim((n) => row(n, 0, w), maxY), B = trim((n) => row(h - 1 - n, 0, w), maxY);
    const y0 = T.n, y1 = h - B.n;
    if (y1 - y0 < 4) return full;
    const L = trim((n) => col(n, y0, y1), maxX), R = trim((n) => col(w - 1 - n, y0, y1), maxX);
    const dark = (r) => .2126 * r[0] + .7152 * r[1] + .0722 * r[2] < C.dark;
    const alike = (p, q) => Math.abs(p[0] - q[0]) <= C.tol * 2 && Math.abs(p[1] - q[1]) <= C.tol * 2 && Math.abs(p[2] - q[2]) <= C.tol * 2;
    // a non-black solid border needs a matching one on the opposite edge
    const keep = (a, b) => (a.n > 0 && !dark(a.r) && !(b.n > 0 && alike(a.r, b.r)) ? 0 : a.n);
    const ta = { n: keep(T, B) }, ba = { n: keep(B, T) }, la = { n: keep(L, R) }, ra = { n: keep(R, L) };
    // a trim also takes one more sample line: the line where the border meets the picture is a blend of both, never black
    const sx = (n, dim) => (n < dim * C.minTrim ? 0 : Math.min(n + 1, Math.floor(dim * C.maxTrim)));
    const t = sx(ta.n, h), b = sx(ba.n, h), l = sx(la.n, w), r = sx(ra.n, w);
    const rect = { x: l / w, y: t / h, w: 1 - (l + r) / w, h: 1 - (t + b) / h };
    if (rect.w < C.minSide || rect.h < C.minSide) return full;
    if (rect.x === 0 && rect.y === 0 && rect.w === 1 && rect.h === 1) return full;
    return rect;
  };
  Rules.cropSame = function (a, b) {
    return Math.abs(a.x - b.x) <= Rules.CROP.minMove && Math.abs(a.y - b.y) <= Rules.CROP.minMove && Math.abs(a.w - b.w) <= Rules.CROP.minMove && Math.abs(a.h - b.h) <= Rules.CROP.minMove;
  };
  // The hysteresis step: `state` = { cur, pend, n } (start with Rules.cropStart()). A new rect must be seen twice in a row and differ
  // from the current by more than 1.5% before it replaces it; a black frame changes nothing. Returns a NEW state with `changed`.
  Rules.cropStart = function () { return { cur: Object.assign({}, Rules.CROP_FULL), pend: null, n: 0, changed: false }; };
  Rules.cropStep = function (state, rect, black) {
    const keep = { cur: state.cur, pend: state.pend, n: state.n, changed: false };
    if (black || !rect) return keep;
    if (Rules.cropSame(rect, state.cur)) { keep.pend = null; keep.n = 0; return keep; }
    const n = state.pend && Rules.cropSame(rect, state.pend) ? state.n + 1 : 1;
    if (n >= Rules.CROP.needSeen) return { cur: Object.assign({}, rect), pend: null, n: 0, changed: true };
    keep.pend = rect; keep.n = n; return keep;
  };
  // The wire message for the Mac.
  Rules.cropMessage = function (r) {
    const q = (v) => Math.round(v * 10000) / 10000, c = r || Rules.CROP_FULL;
    return { type: "crop", x: q(c.x), y: q(c.y), w: q(c.w), h: q(c.h) };
  };
  // Where to put the video so `rect` (fractions of the VIDEO FRAME) fills the box (bw x bh) with its aspect kept (contain on the
  // cropped picture). The video element is object-fit: contain in the same box, so the frame sits at its own contained place first.
  // Returns CSS for transform-origin 0 0: { s, tx, ty }.
  Rules.cropTransform = function (rect, vw, vh, bw, bh) {
    if (!(vw > 0 && vh > 0 && bw > 0 && bh > 0) || Rules.cropFull(rect)) return { s: 1, tx: 0, ty: 0 };
    const fit = Math.min(bw / vw, bh / vh), pw = vw * fit, ph = vh * fit, px = (bw - pw) / 2, py = (bh - ph) / 2;
    const cx = px + rect.x * pw, cy = py + rect.y * ph, cw = rect.w * pw, ch = rect.h * ph;
    const s = Math.min(bw / cw, bh / ch);
    return { s, tx: bw / 2 - s * (cx + cw / 2), ty: bh / 2 - s * (cy + ch / 2) };
  };

  // A card that stays up while the layout changes glides to its new place; same place, nothing to do.
  Rules.layoutMoved = function (a, b) { return !!a && !!b && JSON.stringify(a) !== JSON.stringify(b); };

  // The plan for a question card: every delay is from the start of that step (plus `extra`, ms). kind: "in", "switchOut", "switchIn",
  // "out". With reduced motion each is a plain 150 ms crossfade. Lines reveal one after another, capped so a long question is not slow.
  Rules.questionPlan = function (kind, lines, reduced, extra) {
    const M = Rules.CARD_MOTION.question, d = extra || 0, R = Rules.CARD_MOTION.reducedMs;
    const n = Math.min(Math.max(0, lines | 0), M.maxLines);
    const lineList = function (base) {
      const out = [];
      for (let i = 0; i < n; i++) out.push({ delay: base + i * M.lineStagger, ms: M.lineMs, rise: M.lineRise });
      return out;
    };
    const nameAt = function (base) { return base + (Math.max(n, 1) - 1) * M.lineStagger + M.nameGap; };
    if (kind === "in") {
      if (reduced) return { card: { delay: d, ms: R, rise: 0 }, bar: null, lines: [], name: null, total: d + R };
      const lines2 = lineList(d + M.lineBase), name = { delay: nameAt(d + M.lineBase), ms: M.nameMs };
      return { card: { delay: d, ms: M.in.ms, rise: M.in.rise }, bar: { delay: d + M.bar.delay, ms: M.bar.ms }, lines: lines2, name, total: Math.max(name.delay + name.ms, d + M.in.ms) };
    }
    if (kind === "switchOut") {
      if (reduced) return { text: { ms: R, rise: 0 }, bar: null, total: R };
      return { text: { ms: M.switchOut.ms, rise: M.switchOut.rise }, bar: { ms: M.barRetract.ms }, total: M.switchOut.ms };
    }
    if (kind === "switchIn") {
      if (reduced) return { height: null, bar: null, lines: [], name: null, fade: { ms: R }, total: R };
      const name = { delay: nameAt(M.switchBase), ms: M.nameMs };
      return { height: { ms: M.height.ms }, bar: { delay: 0, ms: M.barRewipe.ms }, lines: lineList(M.switchBase), name, fade: null, total: name.delay + name.ms };
    }
    if (kind === "out") return reduced ? { ms: R, drop: 0 } : { ms: M.out.ms, drop: M.out.drop };
    return null;
  };
  // A line's reveal as a time curve: a soft edge sweeps left to right behind a feathered mask. `p` is 0..1 of the line's time; the
  // result: `edge` (where the soft edge is, in line widths, 0 .. 1 + feather; a pixel at x, in line widths, has opacity
  // clamp((edge - x) / feather)), `feather` (line widths) and `rise` (px, 4 -> 0). The page does it with mask-position (overlay.js).
  Rules.REVEAL = { feather: .25 };
  Rules.lineReveal = function (p, rise) {
    const e = Rules.EASE.out(p), f = Rules.REVEAL.feather;
    return { edge: e * (1 + f), feather: f, rise: (rise == null ? Rules.CARD_MOTION.question.lineRise : rise) * (1 - e) };
  };
  // Lines that do not fit the card are folded into the last one, which then ends in an ellipsis.
  Rules.foldLines = function (lines) {
    const max = Rules.CARD_MOTION.question.maxLines, a = lines.slice();
    if (a.length <= max) return a;
    const rest = a.splice(max - 1);
    a.push(rest.reduce(function (acc, l) { return acc.concat(l); }, []));
    return a;
  };

  // The question card's entrance, a hop and landing: it starts 24 px HIGH and clear (it comes from the top), drops 6 px past its place (60% of the time),
  // settles back onto it with a barely-there vertical squash (1 -> .995 -> 1) at touchdown. Keyframed curves, no physics: each
  // channel is [progress, value, ease to the next key]. cardHop(p) -> { y (px, down is +), sy (vertical scale, about the card's
  // top edge), a (opacity) } for p in 0..1 of CARD_HOP.ms.
  Rules.CARD_HOP = { ms: 560,
    y: [[0, -24, "out"], [.6, 6, "inOut"], [1, 0]],
    sy: [[0, 1, "inOut"], [.85, 1, "inOut"], [.93, .995, "inOut"], [1, 1]],
    a: [[0, 0, "out"], [.4, 1], [1, 1]] };
  Rules.cardHop = function (p) {
    p = Math.min(1, Math.max(0, p));
    const at = function (keys) {
      for (let i = 0; i < keys.length - 1; i++) {
        const a = keys[i], b = keys[i + 1];
        if (p <= b[0]) { const u = b[0] === a[0] ? 1 : (p - a[0]) / (b[0] - a[0]); return a[1] + (b[1] - a[1]) * Rules.EASE[a[2] || "out"](u); }
      }
      return keys[keys.length - 1][1];
    };
    const H = Rules.CARD_HOP;
    return { y: at(H.y), sy: at(H.sy), a: at(H.a) };
  };

  // The plan for the join card; `quick` plays it in 0.65 of the time. `qr` is the QR entrance's timing (what Rules.qrFrame takes),
  // `digits` the code's, `addr` the address's, all from `qrStart`. Reduced motion: the card crossfades in with the QR whole.
  Rules.joinPlan = function (reduced, quick) {
    const J = Rules.CARD_MOTION.join, R = Rules.CARD_MOTION.reducedMs;
    if (reduced) return { card: { ms: R, rise: 0 }, qrStart: 0, qr: null, digits: null, addr: null, out: { ms: R, drop: 0 }, total: R };
    const q = quick ? J.quick : 1, scaled = function (o, keep) {
      const r = {}; Object.keys(o).forEach(function (k) { r[k] = typeof o[k] === "number" && !(keep && keep.indexOf(k) >= 0) ? o[k] * q : o[k]; }); return r;
    };
    const qr = Object.assign(scaled(J.t), J.k);
    const digits = scaled(J.digits, ["rolls"]); digits.total = digits.start + 5 * digits.each + digits.ms + 1;
    const addr = scaled(J.addr), qrStart = J.qrStart * q, card = { ms: J.card.ms * q, rise: J.card.rise };
    return { card, qrStart, qr, digits, addr, out: { ms: J.out.ms, drop: J.out.drop },
      total: Math.max(card.ms, qrStart + Math.max(qr.total, digits.total, addr.start + addr.ms)) };
  };
  Rules.glidePlan = function (reduced) {
    const G = Rules.CARD_MOTION.glide;
    return reduced ? { ms: Rules.CARD_MOTION.reducedMs, crossfade: true } : { ms: G.ms, crossfade: false, textFadeOut: G.textFadeOut, textFadeIn: G.textFadeIn, textFadeInDelay: G.textFadeInDelay };
  };
  Rules.scrimPlan = function (reduced) { const S = Rules.CARD_MOTION.scrim; return reduced ? { ms: Rules.CARD_MOTION.reducedMs } : { ms: S.inMs }; };

  // The QR's grid: modules per side from the dark area's width and the width of the first finder pattern (7 modules). 0 = not a QR
  // we can take apart (the code then just shows whole).
  Rules.qrGridSize = function (totalPx, finderPx) {
    if (!(totalPx > 0) || !(finderPx > 0)) return 0;
    const n = Math.round(totalPx / (finderPx / 7));
    return n >= 21 && n <= 177 && (n - 17) % 4 === 0 ? n : 0;
  };
  // ---- the QR entrance. Every frame is a pure function of the elapsed time, the code's seed and the true QR, so the Mac can draw
  // the same frame. Integer hash, no Math.random.
  Rules.hash32 = function (a, b, c, d) {
    let h = (a | 0) ^ Math.imul(b | 0, 0x9E3779B1) ^ Math.imul(c | 0, 0x85EBCA77) ^ Math.imul(d | 0, 0xC2B2AE3D);
    h ^= h >>> 16; h = Math.imul(h, 0x7feb352d); h ^= h >>> 15; h = Math.imul(h, 0x846ca68b); h ^= h >>> 16;
    return h >>> 0;
  };
  Rules.rand01 = function (a, b, c, d) { return Rules.hash32(a, b, c, d) / 4294967296; };
  // The seed from the code text (FNV-1a).
  Rules.seedOf = function (text) {
    let h = 0x811c9dc5; const s = String(text || "");
    for (let i = 0; i < s.length; i++) { h ^= s.charCodeAt(i); h = Math.imul(h, 0x01000193); }
    return h >>> 0;
  };
  // ---- one entrance frame. Pure: (the true QR, the code's seed, ms since qrStart, the plan's `qr`) -> what to draw for every module.
  // `matrix` = { n, dark: n*n of 0/1 }. The result (arrays of n*n, row by row) says, per module, in module units from its home:
  //   a (opacity), sx / sy (width / height as a fraction of a module, about its centre), face (0 = the pale back of a tile, 1 = its
  //   true colour: `on` is dark, else white), shade (0..1 black laid over it, a tile's edge as it turns), and `done`.
  // A module with a = 0 draws nothing. At T.total and after, every dark module is whole (a = sx = sy = face = 1, no shade) and the
  // rest draw nothing: exactly the real code. Before t = 0 nothing at all. Pass `out` (from qrBuffers) to reuse the arrays.
  Rules.qrBuffers = function (n) {
    const k = n * n;
    return { n, on: new Uint8Array(k), face: new Uint8Array(k), a: new Float32Array(k), sx: new Float32Array(k), sy: new Float32Array(k), shade: new Float32Array(k), done: false };
  };
  const qrPut = function (o, i, on, a, sx, sy, face, shade) { o.on[i] = on; o.a[i] = a; o.sx[i] = sx; o.sy[i] = sy; o.face[i] = face; o.shade[i] = shade; };
  const E = Rules.EASE;
  // Flap: pale tiles in a board, each flips over (scaleY 1 -> 0 -> 1, the back then the front) in a diagonal cascade.
  Rules.qrFrame = function (matrix, seed, t, T, out) {
    const o = out || Rules.qrBuffers(matrix.n), n = matrix.n, k = n * n;
    o.done = false;
    if (!(t >= 0)) { o.on.fill(0); o.a.fill(0); o.sx.fill(1); o.sy.fill(1); o.face.fill(1); o.shade.fill(0); return o; }
    if (t >= T.total) {
      for (let i = 0; i < k; i++) qrPut(o, i, matrix.dark[i], matrix.dark[i] ? 1 : 0, 1, 1, 1, 0);
      o.done = true; return o;
    }
    const ga = E.out(t / T.boardIn);
    for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) {
      const i = y * n + x, on = matrix.dark[i], p = (t - (T.flipStart + (x + y) / (2 * (n - 1)) * T.flipSpan + Rules.rand01(seed, x, y, 13) * T.jitter)) / T.flipMs;
      if (!(p > 0)) { qrPut(o, i, on, ga, T.gap, T.gap, 0, 0); continue; }
      if (p >= 1) { qrPut(o, i, on, 1, 1, 1, 1, 0); continue; }
      const c = Math.cos(E.inOut(p) * Math.PI), w = T.gap + (1 - T.gap) * p;
      qrPut(o, i, on, 1, w, Math.max(.02, Math.abs(c)) * w, c > 0 ? 0 : 1, (1 - Math.abs(c)) * T.shade);
    }
    return o;
  };
  // The code's digits at `t` (D = the plan's `digits`, grouped = "483 920"): one entry per digit (spaces skipped), { ch, a (opacity),
  // sy (vertical scale) }. A split-flap: each rolls through `rolls` seeded digits before landing, left to right.
  Rules.digitFrame = function (grouped, seed, t, D) {
    const out = []; let k = 0;
    String(grouped || "").split("").forEach(function (ch) {
      if (ch === " ") return;
      const u = (t - D.start - k * D.each) / D.ms; let e = { ch, a: 1, sy: 1 };
      if (!(u > 0)) e.a = 0;
      else if (u < 1) {
        const ph = u * D.rolls, idx = Math.min(D.rolls - 1, Math.floor(ph)), f = ph - idx, th = E.inOut(f) * Math.PI, c = Math.cos(th);
        const face = function (j) { return j >= D.rolls ? ch : String(Rules.hash32(seed, 1000 + k, j, 41) % 10); };
        e = { ch: face(c > 0 ? idx : idx + 1), a: (1 - .35 * (1 - Math.abs(c))) * Math.min(1, u * 8), sy: Math.max(.02, Math.abs(c)) };
      }
      out.push(e); k++;
    });
    return out;
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.GreenroomRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
