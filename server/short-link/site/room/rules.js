// One link for a room: the page's pure decisions (plans/rooms/briefs/step20-L-design.md). No DOM and no sockets, so
// they run under node too (server/questions/test/room-page.test.js).
"use strict";
(function (root) {
  const Rules = {
    PROBE_MS: 6000,        // no direct connection by then: the meeting link
    RESTART_MS: 5000,      // a connection gone this long is made again
    GIVE_UP_MS: 20000,     // and after this the page offers to join again
    POLL_MS: 1000,
    SLOW_POLL_MS: 5000,    // once the direct channel carries what matters
    GONE_MS: 15000,        // a room not open this long, with no connection: the host's Mac has gone
    CLOSED_POLL_MS: 8000,  // a class behind one address asks here together (guest-rules.js PER_ADDRESS)
    AWAY_POLL_MS: 3000,    // waiting with no channel to the Mac
    BUSY_MS: 10000,        // then tried again, with up to half as much more so a class does not return at once
  };
  // The room's address is the part after #, so it is never sent to a server log. A code scanned on the Mac adds
  // parts after "&": the room is the first.
  Rules.roomId = (hash) => {
    const id = String(hash || "").replace(/^#\/?/, "").split("&")[0].toLowerCase();
    return /^[a-f0-9]{32}$/.test(id) ? id : "";
  };
  // The Mac's own camera page, followed only when it is on this network.
  Rules.cameraURL = (url) => {
    let u;
    try { u = new URL(String(url || "")); } catch (_) { return ""; }
    const host = u.hostname, four = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(host);
    const a = four ? +four[1] : 0, b = four ? +four[2] : 0;
    const near = a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168) || (a === 169 && b === 254);
    return u.protocol === "https:" && !u.username && !u.password && (near || /^[a-z0-9-]+(\.[a-z0-9-]+)*\.local$/.test(host)) ? u.href : "";
  };
  // What a code scanned on the Mac carries: `code` lets this one phone in once, `camera` is the older camera page.
  // null for the link that was sent.
  Rules.scan = (hash) => {
    const parts = String(hash || "").replace(/^#\/?/, "").split("&").slice(1);
    const part = (key) => (parts.find((p) => p.indexOf(key + "=") === 0) || "").slice(key.length + 1);
    const code = part("phone");
    if (!/^[a-f0-9]{32}$/.test(code)) return null;
    let camera = "";
    try { camera = Rules.cameraURL(decodeURIComponent(part("cam"))); } catch (_) {}
    return { code, camera };
  };
  // Cut by characters: half an emoji is a message the Mac cannot read.
  const cut = (text, most) => Array.from(String(text || "").replace(/\s+/g, " ").trim()).slice(0, most).join("");
  Rules.name = (text) => cut(text, 40);
  // Camera and microphone as the guest left them: kept for this tab, and for this room alone.
  Rules.keepWant = (room, want) => JSON.stringify({ room, audio: !!want.audio, video: !!want.video });
  Rules.keptWant = (raw, room, phone) => {
    let k = null;
    try { k = JSON.parse(raw); } catch (_) {}
    // A phone is likely in the same room as the Mac, so it starts muted.
    return k && k.room === room ? { audio: k.audio === true, video: k.video === true } : { audio: !phone, video: true };
  };
  Rules.OFFLINE = "You\u2019re offline. Check your internet connection, then press again.";
  Rules.NOT_REACHED = "Can\u2019t reach Greenroom. Try again in a moment.";
  // Said while the page leaves for the call the others are in.
  Rules.MOVING = "Moving everyone to the same call\u2026";
  // The host's first name, only from what the page was already sent: the name the Mac gives for private lines, or a
  // room still named after them ("Asha\u2019s room"). "" when neither says.
  Rules.first = (title, host) => {
    const given = host && host !== "Host" && !host.includes("@") ? cut(host, 40).split(" ")[0] : "";
    return given || (/^([^\s@]{1,40})[\u2019']s room$/.exec(String(title || "").trim()) || [])[1] || "";
  };
  Rules.named = (text, first) => (first ? String(text).replace(/\b[Tt]he host\b/g, () => first) : text);
  // The service no longer knows this page (403), or the room (404). With the connection up that changes nothing.
  Rules.thrownOut = (status, connected) => (status === 403 || status === 404) && !connected;
  // Closed for this long with no connection: the Mac has gone.
  Rules.hostGone = (closedSince, now, connected) => !connected && !!closedSince && now - closedSince > Rules.GONE_MS;
  // Busy, broken or out of reach: send it again. A clear refusal is final.
  Rules.retryable = (status) => !status || status === 429 || status >= 500;
  // Only an https address is ever followed.
  Rules.safeURL = (url) => /^https:\/\/[^\s]+$/.test(String(url || "")) ? String(url) : "";
  // A connection that dropped: wait, make it again, or give up.
  Rules.recovery = (msDown, restarted) => {
    if (msDown >= Rules.GIVE_UP_MS) return "giveUp";
    return msDown >= Rules.RESTART_MS && !restarted ? "restart" : "wait";
  };
  Rules.isPhone = (nav) => /Android|iPhone|iPad|Mobile/.test((nav && nav.userAgent) || "");
  // Phones cannot share a screen: the button is not there at all.
  Rules.canShare = (nav) => !!(nav && nav.mediaDevices && nav.mediaDevices.getDisplayMedia) && !Rules.isPhone(nav);
  // ---- what the page says (one place, so a test reads it all) ----
  // title and body say what happens next; `press` is the button that goes on from there ("" when none is needed).
  Rules.STATES = {
    looking:   { title: "Join the room", body: "Looking for the room\u2026", press: "" },
    incomplete:{ title: "This link isn\u2019t complete", body: "Ask the host to send it again.", press: "" },
    gone:      { title: "This link no longer works", body: "Ask the host for their new link.", press: "" },
    closed:    { title: "", body: "The room isn\u2019t open. Keep this page open: you can join as soon as it is.", press: "" },
    open:      { title: "", body: "The host will let you in.", press: "" },
    offline:   { title: "Can\u2019t reach Greenroom", body: "Check your internet connection. It will try again by itself.", press: "now" },
    trying:    { title: "Getting you in", body: "One moment.", press: "cancel" },
    waiting:   { title: "Waiting for the host", body: "You\u2019ll go in as soon as they say yes.", press: "cancel" },
    waitingAway: { title: "Waiting for the host", body: "Your network can\u2019t reach them directly. When they let you in, you\u2019ll join their call.", press: "cancel" },
    waitingCall: { title: "Waiting for the host", body: "They\u2019re on a call. When they let you in, you\u2019ll join it.", press: "cancel" },
    expired:   { title: "You waited too long", body: "Ask again.", press: "again", label: "Ask again" },
    nocall:    { title: "Waiting for the host", body: "The call couldn\u2019t start. Still waiting for the host.", press: "cancel" },
    declined:  { title: "The host didn\u2019t let you in", body: "If that\u2019s a mistake, tell them, then ask again.", press: "again", label: "Ask again" },
    removed:   { title: "The host removed you", body: "If that\u2019s a mistake, tell them, then ask again.", press: "again", label: "Ask again" },
    busy:      { title: "Waiting for the host", body: "The room is busy. Trying again.", press: "cancel" },
    full:      { title: "The room is full", body: "Wait for someone to leave, then try again.", press: "again", label: "Try again" },
    moving:    { title: "Moving to the call", body: "Moving everyone to the same call\u2026 If the call doesn\u2019t open, press the button.", press: "open" },
    toCall:    { title: "Opening the call", body: "You\u2019ll join the others there. If nothing happens, press the button.", press: "open" },
    lost:      { title: "The connection was lost", body: "Check your Wi-Fi, then join again.", press: "again", label: "Join again" },
    hostGone:  { title: "Waiting for the host", body: "Their Mac lost its connection. Join again when they are back.", press: "again", label: "Join again" },
    turnedAway:{ title: "The host isn\u2019t letting you in", body: "Speak to the host.", press: "" },
    ended:     { title: "The room closed", body: "If the host opens it again, you can join again.", press: "again", label: "Join again" },
    away:      { title: "You\u2019re no longer in the room", body: "It isn\u2019t open right now. Join again when it is.", press: "again", label: "Join again" },
    newLink:   { title: "The room has a new link", body: "Ask the host for it.", press: "" },
    reopened:  { title: "The room is open again", body: "You can join again.", press: "again", label: "Join again" },
    left:      { title: "You left the room", body: "Your camera and microphone are off.", press: "again", label: "Join again" },
    noWifi:    { title: "This phone can\u2019t reach the Mac", body: "Check it is on the same Wi-Fi as the Mac, then try again.", press: "again", label: "Try again" },
    failed:    { title: "Couldn\u2019t join", body: "Try again in a moment.", press: "again", label: "Try again" },
  };

  // The same states on a phone that is the host's second camera (phone.js): the person holding it is at the Mac.
  const CAMERA = "Second camera", SCAN = "Scan the code on your Mac to use it again.", ON = "Start the camera";
  Rules.PHONE_STATES = {
    looking:   { title: CAMERA, body: "Looking for the room\u2026", press: "" },
    open:      { title: CAMERA, body: "Allow the camera and microphone when your browser asks.", press: "" },
    closed:    { title: CAMERA, body: "The room isn\u2019t open. Keep this page open: it connects as soon as it is.", press: "" },
    trying:    { title: "Connecting to your Mac", body: "One moment.", press: "" },
    waiting:   { title: "Connecting to your Mac", body: "One moment.", press: "" },
    busy:      { title: "Connecting to your Mac", body: "The room is busy. Trying again.", press: "" },
    offline:   { title: "Can\u2019t reach Greenroom", body: "Check your internet connection. It will try again by itself.", press: "now" },
    noCamera:  { title: "The camera is needed", body: "Allow the camera for this page.", press: "again", label: "Try again" },
    noWifi:    { title: "This phone can\u2019t reach the Mac", body: "Check it is on the same Wi-Fi as the Mac, then try again.", press: "again", label: "Try again" },
    rescan:    { title: "Scan the code on your Mac again", body: "This code was used, or is too old.", press: "" },
    stopped:   { title: "This phone is no longer the camera", body: SCAN, press: "" },
    left:      { title: "The camera is off", body: "This phone is no longer sending its picture.", press: "again", label: ON },
    lost:      { title: "The connection was lost", body: "Coming back by itself. Keep this page open.", press: "again", label: "Try now" },
    hostGone:  { title: "Your Mac lost its connection", body: "Keep this page open.", press: "again", label: "Try again" },
    ended:     { title: "The room closed", body: "Open it again on your Mac to use this camera.", press: "again", label: ON },
    away:      { title: "The room isn\u2019t open", body: "Open it on your Mac to use this camera.", press: "again", label: ON },
    reopened:  { title: "The room is open again", body: "This phone can be its camera again.", press: "again", label: ON },
    removed:   { title: "This phone was removed", body: SCAN, press: "" },
    gone:      { title: "This link no longer works", body: "Scan the code on your Mac again.", press: "" },
    newLink:   { title: "The room has a new link", body: "Scan the code on your Mac again.", press: "" },
    full:      { title: "The room is full", body: "Wait for someone to leave, then try again.", press: "again", label: "Try again" },
    failed:    { title: "Couldn\u2019t connect", body: "Try again in a moment.", press: "again", label: "Try again" },
  };
  // The phone's own name, from the browser's words for itself. Never asked.
  Rules.device = (nav) => {
    const ua = (nav && nav.userAgent) || "";
    if (/iPhone|iPod/.test(ua)) return "iPhone";
    // An iPad may call itself a Mac: it is the one with fingers.
    if (/iPad/.test(ua) || (/Macintosh/.test(ua) && nav.maxTouchPoints > 1)) return "iPad";
    return /Android/.test(ua) && /Mobile/.test(ua) ? "Android phone" : "Phone";
  };
  // Why there is no camera, without the offer to go on without one.
  Rules.cameraNeeded = (trouble) => String(trouble || "").replace(" You can join without one.", "");

  // What the host may ask of a guest, and the card that asks it. Anything else is no ask.
  Rules.ASKS = {
    audio: { title: "The host asks you to unmute", yes: "Unmute" },
    video: { title: "The host asks you to turn on your camera", yes: "Turn on camera" },
  };
  Rules.asked = (what) => (what === "mic" ? "audio" : what === "camera" ? "video" : "");
  // There is one to be asked about: on already, or listed and not refused or gone wrong.
  Rules.has = (track, trouble, listed) => !!track || (!trouble && !!listed);

  Rules.browser = (ua) => {
    ua = String(ua || "");
    if (/iPhone|iPad|iPod/.test(ua)) return "ios";
    if (/Firefox\//.test(ua)) return /Android|Mobile/.test(ua) ? "androidFirefox" : "firefox";
    if (/Android/.test(ua)) return "android";
    if (/Chrome\/|Chromium\/|Edg\//.test(ua)) return "chrome";
    return /Safari\//.test(ua) ? "safari" : "other";
  };
  const ALLOW = {
    ios: "Tap the page menu in the address bar, then Website Settings, and allow it. If it isn\u2019t there: Settings, Apps, Safari.",
    safari: "In the menu bar choose Safari, then Settings for This Website, and allow it.",
    chrome: "Click the icon left of the address, allow it, then press Try again.",
    firefox: "Click the crossed-out icon left of the address and remove the block, then press Try again.",
    android: "Tap the icon left of the address, then Permissions, and allow it.",
    androidFirefox: "Tap the lock left of the address and allow it.",
    other: "Allow it in your browser\u2019s settings for this page.",
  };
  // Why the camera or microphone (`what`) didn't come, by the error's name, and what to do in this browser.
  Rules.mediaProblem = (what, error, ua) => {
    if (error === "NotFoundError" || error === "OverconstrainedError") return "No " + what + " was found. You can join without one.";
    if (error === "NotReadableError" || error === "AbortError") return "Your " + what + " is in use by another app. Close it, then press Try again.";
    if (error === "Unsupported") return "This browser can\u2019t use a " + what + " here. You can join without one.";
    return "Your browser is blocking the " + what + ". " + ALLOW[Rules.browser(ua)];
  };

  // In the room there is no room for the whole of it, and no Try again: one short line, and how to allow it once
  // Mic or Camera has been pressed (`how`).
  Rules.roomTrouble = (mic, cam, how) => {
    const both = !!cam && cam.replace("camera", "microphone") === mic;
    const blockedBoth = both && /^Your browser is blocking/.test(cam);
    const press = both ? "Mic or Camera" : "";
    const line = (text, button) => {
      const end = text.indexOf(". ") + 1 || text.length;
      const blocked = /^Your browser is blocking the (\w+)\./.exec(text);
      const short = blocked ? (both ? "Camera and microphone are" : blocked[1].replace(/^./, (c) => c.toUpperCase()) + " is") + " blocked." : text.slice(0, end);
      const rest = text.slice(end).trim().replace("You can join without one.", "").replace("press Try again", "press " + (press || button));
      return how && rest ? short + " " + rest : short;
    };
    // One sentence for the two of them.
    const pair = cam && cam.replace("No camera was", "No camera or microphone was").replace("Your camera is", "Your camera and microphone are")
      .replace("Close it,", "Close that app,").replace("use a camera", "use a camera or microphone");
    return (both ? [line(blockedBoth ? cam : pair, "")] : [mic && line(mic, "Mic"), cam && line(cam, "Camera")]).filter(Boolean).join(" ");
  };

  // A message cut into words and links. Only http and https become links.
  Rules.links = (text) => {
    const out = [];
    let from = 0;
    String(text).replace(/https?:\/\/[^\s<>"]+[^\s<>".,;:!?)\]}'\u2019]/g, (url, at) => {
      if (at > from) out.push({ text: text.slice(from, at) });
      out.push({ text: url, href: url });
      from = at + url.length;
      return url;
    });
    if (from < text.length) out.push({ text: String(text).slice(from) });
    return out;
  };
  Rules.snippet = (text) => cut(text, 120);
  // What a reply answers, or nothing: two short lines of text and no more.
  Rules.reply = (r) => (r && typeof r.name === "string" && typeof r.text === "string" && r.text
    ? { name: Rules.name(r.name), text: Rules.snippet(r.text) } : null);
  // What is sent for a line typed. An answer to a private line is private, and a kind of its own so that nothing
  // which doesn't know it can pass it on.
  Rules.outgoing = (text, to, alone) => {
    const words = { type: alone || (to && to.secret) ? "private" : "chat", text };
    if (to) words.reply = { name: to.name, text: to.text };
    return words;
  };
  Rules.heading = (name, mine, secret, host) => (!secret ? name : mine ? "You, to " + (host || "the host") : name + ", to you");
  // Who will read what is being typed.
  Rules.readers = (alone, host) => (alone ? "Only " + (host || "the host") + " will read this." : "Everyone in the room will read this.");
  // The questions code the host's Mac sends, or none.
  Rules.code = (value) => (/^[0-9]{6}$/.test(String(value || "")) ? String(value) : "");

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.RoomRules = Rules;
})(this);
