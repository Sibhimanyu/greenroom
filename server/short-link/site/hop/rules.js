// The hop device page's pure decisions (docs/specs/stage-hop.md). No DOM, no network: the page (hop.js) runs in a browser,
// the tests (server/questions/test/hop.test.js) run this file under node. Words are plain and short; they are the page's copy.
"use strict";
(function (root) {
  const Rules = {};

  // ---- the code
  Rules.cleanCode = (input) => String(input == null ? "" : input).replace(/[^0-9]/g, "").slice(0, 6);
  Rules.groupCode = (input) => { const c = Rules.cleanCode(input); return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c; };
  Rules.isCode = (c) => /^[0-9]{6}$/.test(String(c || ""));
  // The link from Greenroom carries the team code after the #: /hop/#483920. "" when the address carries none.
  Rules.codeFromHash = (hash) => { const m = /^#([0-9]{6})(?:[^0-9]|$)/.exec(String(hash || "")); return m ? m[1] : ""; };

  // ---- the local demo (like the presenter's #demo): ONLY on localhost, so production never runs it. "#demo" is the live picture;
  // "#demo-code", "#demo-start", "#demo-knock", "#demo-reconnecting", "#demo-ended", "#demo-taken" show one state each.
  Rules.DEMO_STATES = ["live", "code", "start", "knock", "connecting", "reconnecting", "ended", "taken", "removed", "closed"];
  Rules.demoMode = (hostname, hash) => {
    if (hostname !== "localhost" && hostname !== "127.0.0.1") return "";
    const m = /^#demo(?:-([a-z]+))?$/.exec(String(hash || ""));
    if (!m) return "";
    return !m[1] ? "live" : Rules.DEMO_STATES.indexOf(m[1]) >= 0 ? m[1] : "";
  };

  // ---- timing
  Rules.backoff = (n) => Math.min(5000, 500 * Math.pow(2, Math.max(0, n)));   // 0.5 s doubling to 5 s, as the presenter page
  Rules.KNOCK_WAIT_MS = 130000;
  Rules.CONNECT_TIMEOUT_MS = 20000;
  Rules.vanishGraceMs = 90000;       // a restarted service: knock again every 3 s for up to 90 s
  Rules.vanishRetryMs = 3000;
  Rules.vanishedStillWaiting = (until, now) => until > 0 && now < until;
  Rules.DISCONNECT_GRACE_MS = 4000;  // ICE "disconnected" this long counts as lost (a blink does not)
  // The Mac says `beat` on `control` every 2 s; no beat for 7 s while the link claims to be up is a dead link (the watchdog).
  Rules.BEAT_EVERY_MS = 2000;
  Rules.BEAT_DEAD_MS = 7000;
  Rules.beatStale = (lastBeatAt, now) => lastBeatAt > 0 && now - lastBeatAt > Rules.BEAT_DEAD_MS;
  Rules.IDLE_HIDE_MS = 2500;

  // ---- what to say to a knock's answer
  Rules.knockView = (state) => {
    if (state === "declined") return { title: "The host didn’t let this device in.", again: true };
    if (state === "expired") return { title: "No answer from the host. Try again.", again: true };
    return { title: "Waiting for the host to let this device in…", again: false };
  };

  // ---- the page's phase -> what shows
  //   code | start | knock | connecting | live | reconnecting | ended | trouble
  Rules.showsStage = (phase) => phase === "live" || phase === "reconnecting" || phase === "connecting-stage";
  // The words over the picture: nothing while it is live.
  Rules.veilText = (phase) => (phase === "reconnecting" ? "Reconnecting…" : "");
  // The full-screen button is offered while the stage is up and the page is not full screen yet.
  Rules.fsButtonShown = (phase, fullscreen) => (phase === "live" || phase === "reconnecting") && !fullscreen;
  // The pointer is never seen on the room screen: always hidden in full screen, and after a pause otherwise.
  Rules.cursorHidden = (fullscreen, idleMs) => !!fullscreen || idleMs >= Rules.IDLE_HIDE_MS;

  // ---- the host ended this device's visit (server bye -> what the page says; none of these rejoin by themselves)
  Rules.byeView = (reason) => {
    if (reason === "replaced") return { kind: "taken", title: "Another hop device took over", line: "This laptop is no longer showing the audience screen." };
    if (reason === "removed") return { kind: "removed", title: "The host removed this device", line: "Open the link again to ask to be let in." };
    if (reason === "ended") return { kind: "ended", title: "The audience screen is back on the host’s Mac", line: "You can close this page." };
    if (reason === "closed") return { kind: "closed", title: "The session ended", line: "You can close this page." };
    if (reason === "rotated") return { kind: "closed", title: "The host started a new session", line: "Open the new link from Greenroom to connect again." };
    if (reason === "gone") return { kind: "removed", title: "This device is no longer connected", line: "Open the link from Greenroom again to ask to be let in." };
    return { kind: "ended", title: "Greenroom ended the audience screen here", line: "You can close this page." };
  };

  // ---- what the host reads on the knock: "Chrome 131 on Windows" (plain text, one line, at most 40 characters)
  Rules.browserLabel = (ua) => {
    const s = String(ua || "");
    const pick = (re) => { const m = re.exec(s); return m ? m[1] : ""; };
    let name = "", ver = "";
    if (/Edg(e|A|iOS)?\//.test(s)) { name = "Edge"; ver = pick(/Edg(?:e|A|iOS)?\/(\d+)/); }
    else if (/OPR\//.test(s)) { name = "Opera"; ver = pick(/OPR\/(\d+)/); }
    else if (/Firefox\//.test(s)) { name = "Firefox"; ver = pick(/Firefox\/(\d+)/); }
    else if (/Chrome\//.test(s)) { name = "Chrome"; ver = pick(/Chrome\/(\d+)/); }
    else if (/Safari\//.test(s)) { name = "Safari"; ver = pick(/Version\/(\d+)/); }
    const os = /Windows/.test(s) ? "Windows" : /Macintosh|Mac OS X/.test(s) ? "macOS" : /CrOS/.test(s) ? "ChromeOS" : /Android/.test(s) ? "Android" : /Linux|X11/.test(s) ? "Linux" : "";
    const first = name ? (ver ? name + " " + ver : name) : "";
    return (first && os ? first + " on " + os : first || os).replace(/[\u0000-\u001f\u007f<>]+/g, " ").slice(0, 40).trim();
  };

  // ---- can this browser do it at all (a desktop browser that plays WebRTC video; nothing to install)
  Rules.canHopHere = (o) => !!(o && o.hasRTC && o.hasVideo && !o.mobile);
  Rules.unsupportedLine = "This browser can’t show the audience screen. Open the link in Chrome, Edge, Firefox or Safari on a laptop.";

  // ---- a kept token (sessionStorage): rejoin without knocking after a reload; only for the code it was made for
  Rules.keptToken = (raw, code) => {
    let o = null; try { o = JSON.parse(raw || "null"); } catch (_) {}
    return o && Rules.isCode(o.code) && o.code === code && typeof o.token === "string" && o.token ? o.token : "";
  };

  // ---- waiting for the picture (H14): the control channel is open, but nothing has played yet
  Rules.PICTURE_ASK_MS = 6000;       // still nothing: ask the Mac for a fresh frame ({"type":"frame"} on control)
  Rules.PICTURE_ASK_AGAIN_MS = 10500; // and once more
  Rules.PICTURE_GIVEUP_MS = 15000;   // still nothing: make a new connection
  Rules.STATS_EVERY_MS = 3000;       // the console line while waiting
  Rules.connectedView = { title: "Connected. Waiting for the picture…", line: "The Mac is sending it. This can take a few seconds." };
  Rules.connectingView = { title: "Connecting to the Mac…", line: "Both need to be on the same Wi-Fi." };
  // `since`: ms since the control channel opened without a picture; `asks`: how many times the Mac was already asked.
  Rules.pictureStep = (since, asks) => {
    if (since >= Rules.PICTURE_GIVEUP_MS) return "reconnect";
    if (asks === 0 && since >= Rules.PICTURE_ASK_MS) return "ask";
    if (asks === 1 && since >= Rules.PICTURE_ASK_AGAIN_MS) return "ask";
    return "wait";
  };
  // The Mac's request for a fresh frame, and what the page reads out of getStats() (an array of the report's entries).
  Rules.frameRequest = JSON.stringify({ type: "frame" });
  Rules.inboundSummary = (entries) => {
    const list = Array.isArray(entries) ? entries : [];
    const rtp = list.find((e) => e && e.type === "inbound-rtp" && (e.kind || e.mediaType) === "video");
    if (!rtp) return null;
    const codec = rtp.codecId ? list.find((e) => e && e.id === rtp.codecId) : null;
    return {
      packets: rtp.packetsReceived || 0, bytes: rtp.bytesReceived || 0, received: rtp.framesReceived || 0, decoded: rtp.framesDecoded || 0,
      dropped: rtp.framesDropped || 0, keyframes: rtp.keyFramesDecoded || 0, width: rtp.frameWidth || 0, height: rtp.frameHeight || 0,
      codec: codec ? codec.mimeType || "" : "", decoder: rtp.decoderImplementation || "",
    };
  };
  // One plain line for the console, and what it means.
  Rules.pictureDiagnosis = (s) => {
    if (!s) return "no video in the stats: the Mac's answer had no video line for this page";
    if (!s.packets) return "no video packets have arrived: the Mac is not sending, or the path blocks media";
    if (!s.received) return "packets arrive but no frame was assembled: waiting for a key frame";
    if (!s.decoded) return "frames arrive but none decoded: the decoder (" + (s.codec || "?") + ") cannot read them";
    return "frames decode (" + s.decoded + ") but the video element has not played";
  };

  // The H264 first  // The H264 first (hardware decoders are common, and the Mac encodes H264 on its own hardware), the rest after, in their own order.
  Rules.preferH264 = (codecs) => {
    const list = Array.isArray(codecs) ? codecs : [];
    return list.filter((c) => /h264/i.test(c.mimeType)).concat(list.filter((c) => !/h264/i.test(c.mimeType)));
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules; else root.GreenroomHopRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
