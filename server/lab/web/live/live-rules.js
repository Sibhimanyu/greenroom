// The rules of the live pages (../../API-live.md), with no page and no network: what a snapshot shows to whom, the words, and when to poll.
// Runs in the browser (window.LiveRules) and under node.
"use strict";
(function (root) {
  const R = {};

  // ---- who may do what (the server and the laptop check again: a page only leaves out what would be refused)
  const MAY = {
    host: ["watch", "write", "talk", "operate", "crew", "end"],
    operator: ["watch", "write", "talk", "operate", "leave"],
    moderator: ["watch", "write", "talk", "leave"],
  };
  R.may = (role, what) => (MAY[role] || []).includes(what);
  R.roleName = (role) => ({ host: "Host", operator: "Operator", moderator: "Moderator" })[role] || "";
  // You who started the session cannot leave it: the laptops are yours.
  R.mayLeave = (you) => !!you && R.may(you.role, "leave") && !you.starter;

  R.first = (p) => (p && (p.name || String(p.email || "").split("@")[0])) || "Somebody";
  R.list = (names) => (names.length <= 1 ? names[0] || "" : names.slice(0, -1).join(", ") + " and " + names[names.length - 1]);

  // ---- time
  R.clock = (sec) => {
    const n = Math.max(0, Math.floor(Number(sec) || 0)), h = Math.floor(n / 3600), m = Math.floor(n / 60) % 60, s = String(n % 60).padStart(2, "0");
    return h ? h + ":" + String(m).padStart(2, "0") + ":" + s : m + ":" + s;
  };
  R.timeOfDay = (ms) => (root.LabRules || require("../lab-rules.js")).time(ms);
  R.recordedFor = (rec, now) => (rec.state === "on" && rec.since ? R.clock((now - rec.since) / 1000) : "");

  // ---- one laptop as this person sees it
  const PROBLEM = {
    disk: "its disk is nearly full", camera: "the camera is not allowed or not found", mic: "the microphone is not allowed or not found",
    screen: "Screen Recording is not allowed", permission: "a permission is missing on the laptop", no_answer: "the laptop did not answer", other: "something went wrong on the laptop",
  };
  R.problem = (laptop) => (laptop.rec.problem ? "The recording on " + laptop.name + " stopped or did not start: " + (PROBLEM[laptop.rec.problem] || PROBLEM.other) + "." : "");
  R.finishing = (l) => (l.finishing === "freed" && l.access ? "Access to " + l.name + " has ended. Its recording is saved first, then it leaves."
    : l.finishing === "freed" ? "An admin is freeing " + l.name + " up. Its recording is saved first, then it leaves."
    : l.finishing === "time" ? "The time on " + l.name + " has run out. Nothing new starts; it leaves when its recording is saved."
    : l.finishing === "removed" ? l.name + " was removed from the lab." : "");
  R.leftWords = (x) => x.name + (x.access ? " left: access to it ended" : x.reason === "freed" ? " was freed up" + (x.by ? " by " + x.by : " by an admin") : x.reason === "time" ? " left: its time ran out" : " was removed from the lab");

  // Where a finished recording is on its way to WorkDrive (CR40), in one line; the words are upload-words.js's, as on the ended page.
  // take: {owner: {email, name}, laptopName, upload: {state, percent?, why?, offline?, seen?, removed?, recording?}}.
  // -> {words, bad?, link? (the recording page), allow? (offer the button)}
  R.upload = (take, email) => {
    const u = take.upload || { state: "waiting" }, mine = take.owner.email === email;
    const whose = mine ? "your" : R.first(take.owner) + "’s";
    if (u.state === "done") return u.recording ? { words: "Uploaded", link: "/session/?id=" + encodeURIComponent(u.recording) } : { words: "Uploaded to " + whose + " WorkDrive" };
    const W = typeof require === "function" ? require("../upload-words") : root.LabUpload;
    const o = { laptop: take.laptopName || "", mine, owner: mine ? "" : R.first(take.owner), now: Date.now() };
    const w = W.words(u, o);
    return { words: W.line(u, o), ...(w.warn ? { bad: true } : {}), ...(mine && w.need === "permission" ? { allow: true } : {}) };
  };

  // control: "mine" | "theirs" | "none"
  R.control = (l, email) => (!l.control ? "none" : l.control.email === email ? "mine" : "theirs");
  R.controlWords = (l, email) => { const c = R.control(l, email); return c === "mine" ? "You control" : c === "theirs" ? R.first(l.control) + " controls" : "No one controls"; };
  R.controlTag = (l, email) => { const c = R.control(l, email); return c === "mine" ? "You are in control · freed after 2 min unused" : c === "theirs" ? R.first(l.control) + " has control" : "No one has control"; };

  // The buttons under the picture. seg: View and Control, when it is mine. take: the words of the one button, or "".
  R.controlBar = (l, you) => {
    const bar = { operate: R.may(you.role, "operate") && l.finishing !== "freed", seg: false, take: "", takeDo: "", disabled: false };
    if (!bar.operate) return bar;
    const c = R.control(l, you.email);
    if (c === "mine") bar.seg = true;
    else if (c === "none" || you.role === "host") Object.assign(bar, { take: "Take control", takeDo: "take" });
    else if (l.ask) Object.assign(bar, { take: l.ask.email === you.email ? "Asked " + R.first(l.control) + "…" : R.first(l.ask) + " is asking", disabled: true });
    else Object.assign(bar, { take: "Ask for control", takeDo: "ask" });
    return bar;
  };

  // A laptop of a running session that has not been heard from, and an order to record it has not confirmed.
  R.UNANSWERED = 20000;
  R.CHECK = "Check that it is awake and has internet.";
  R.lost = (l) => (l.asleep ? (root.LabRules || require("../lab-rules.js")).asleep(l.name)
    : l.name + " has not been heard" + (l.lostAt ? " since " + R.timeOfDay(l.lostAt) : ""));
  R.unanswered = (l, now) => l.rec.state === "starting" && now - l.rec.asked >= R.UNANSWERED;
  R.notRecording = (l) => "Not recording: " + l.name + " has not answered";

  // The Record button: {words, on (what a press sends), disabled, stop, cancel (an order nothing answered)}. now: the server's time
  R.recordButton = (l, now) => {
    const s = l.rec.state;
    if (R.unanswered(l, now)) return { words: "Cancel recording", disabled: false, stop: false, on: false, cancel: true };
    if (s === "starting") return { words: "Starting…", disabled: true, stop: false, on: true };
    if (s === "stopping") return { words: "Saving…", disabled: true, stop: false, on: false };
    if (s === "on") return { words: "Stop recording", disabled: false, stop: true, on: false };
    return { words: "Record", disabled: !l.connected || !!l.finishing, stop: false, on: true };
  };
  // Its camera is refused or not there, and nothing records yet: Record without camera is offered instead of Record.
  R.noCamera = (l, state) => l.rec.state === "off" && (state.camera === "denied" || state.camera === "missing");
  // "Record both" (CR21): the laptops that could start now, when there is more than one.
  R.recordAll = (laptops) => {
    const list = laptops.filter((l) => l.rec.state === "off" && !R.recordButton(l).disabled);
    return list.length > 1 ? { ids: list.map((l) => l.laptop), words: list.length === 2 ? "Record both" : "Record all " + list.length } : null;
  };

  // The talk button. online: the page is connected to the laptop.
  R.talkButton = (l, you, online) => {
    if (l.talk && l.talk.email !== you.email) return { words: R.first(l.talk) + " is talking", disabled: true };
    if (l.finishing === "freed") return { words: "Talking is off on " + l.name, disabled: true };
    if (!online) return { words: "Talk when " + l.name + " is connected", disabled: true };
    return { words: "Hold to talk to " + l.name, disabled: false };
  };

  // CR44: only what is wrong with a laptop is said, beside its name on the picture. state: what the laptop says of itself over its connection.
  // -> [{text, ask: the permission to ask for on it, or "", what: words for the Ask button's name}]
  R.wrong = (l, state, website) => {
    const out = [], say = (text, ask, what) => out.push({ text, ask: ask || "", what: what || "" });
    // LA15: the host may turn the screen on from here; only somebody there can unlock it.
    const L = root.LabRules || require("../lab-rules.js");
    if (l.locked) say(L.locked(l.name).replace(/\.$/, ""));
    if (l.screenOff) { say("Screen is off"); out[out.length - 1].wake = true; }
    // The laptop's connection says nothing of these two, so the server's word is shown. `askable` is empty for an agent before 0.1.15.
    for (const key of ["accessibility", "input"]) if ((l.missing || []).includes(key)) say(L.permission(key) + " is not allowed", (l.askable || []).includes(key) ? key : "", L.permission(key));
    const bad = (key) => state[key] !== undefined && state[key] !== "ok" && state[key] !== true;
    const denied = (key) => (state[key] === "denied" ? key : "");
    if (bad("screen")) say(L.permission("screen") + " is not allowed", denied("screen"), L.permission("screen"));
    if (website && bad("browser")) say("Test website is not open");
    if (bad("camera")) say(state.camera === "denied" ? "Camera is not allowed" : state.camera === "missing" ? "No camera found" : "Camera is not ready", denied("camera"), "the camera");
    if (bad("mic")) say(state.mic === "denied" ? "Microphone is not allowed" : "Microphone is not ready", denied("mic"), "the microphone");
    return out;
  };
  // A laptop in the narrow column: its dot (ready, recording, lost), what is said beside its name, and that in words.
  R.tile = (l, now) => {
    if (l.asleep) return { dot: "off", since: 0, word: "Asleep", said: R.lost(l) };
    if (!l.connected) return { dot: "off", since: 0, word: "Not heard", said: R.lost(l) };
    if (l.rec.state === "off") return { dot: "g", since: 0, word: "", said: "Not recording" };
    if (l.rec.state === "on") return { dot: "r", since: l.rec.since || 0, word: "", said: "Recording" };
    const word = R.unanswered(l, now) ? "No answer" : l.rec.state === "starting" ? "Starting…" : "Saving…";
    return { dot: "r", since: 0, word, said: word };
  };

  // CR49: the head of a private message's card, or null for one everybody sees.
  R.privateLine = (m, me) => (m.private ? { who: (m.email === me ? "You" : R.first(m)) + " to " + (m.to.email === me ? "you" : R.first(m.to)), rest: R.timeOfDay(m.at) + ", private" } : null);
  // The line under the message box (controls-look 7 and 8).
  R.sayNote = (tab, to, l) => (tab === "chat" && to ? "Private. Not saved, gone when the session ends."
    : tab === "chat" && l && l.rec.state === "on" ? "The crew sees this. Saved with the recording. The tester never sees it."
    : l && l.rec.state === "on" ? "The tester never sees it."
    : tab === "note" ? "Notes written now are not saved with a recording. The tester never sees them."
    : "The crew sees this. Not recording, so it is not saved. The tester never sees it.");

  R.roleTag = (you) => (you.role === "moderator" ? "You are a moderator: watch, talk, write" : you.role === "operator" ? "You are an operator" : "");

  // The one notice over the picture, most pressing first. open: the laptop on screen.
  R.banner = (snap, open, hidden, now) => {
    const you = snap.you, skip = hidden || new Set();
    if (you.mayTakeOver) return { kind: "takeover", key: "takeover", person: snap.host, title: R.first(snap.host) + " lost the connection", words: "The session" + (snap.laptops.some((l) => l.rec.state !== "off") ? " and the recording go on." : " goes on.") };
    if (you.mayTakeBack) return { kind: "takeback", key: "takeback", person: snap.host, title: R.first(snap.host) + " is host now", words: "You can take hosting back." };
    const knock = (snap.knocks || [])[0];
    if (knock) return { kind: "knock", key: "knock:" + knock.email, person: knock, title: R.first(knock) + " asks to join", words: knock.email };
    if (open && open.ask && R.control(open, you.email) === "mine") return { kind: "ask", key: "ask:" + open.laptop + open.ask.email, person: open.ask, title: R.first(open.ask) + " asks for control of " + open.name, words: "You have it now. Nothing changes until you answer." };
    // Ending soon: the booking's last 10 and last 2 minutes, once each.
    for (const l of snap.laptops || []) {
      const left = l.until ? l.until - (now || Date.now()) : 0;
      if (left <= 0 || left > 10 * 60000) continue;
      const mins = left <= 2 * 60000 ? 2 : 10, key = "ends:" + l.laptop + ":" + mins + ":" + l.until;
      if (!skip.has(key)) return { kind: "note", key, title: (root.LabRules || require("../lab-rules.js")).endsSoon(l.name, mins), words: "" };
    }
    const words = open ? R.finishing(open) || R.problem(open) : "";
    if (words && !skip.has(words)) return { kind: "note", key: words, title: words, words: "" };
    // A laptop with little room left, whichever is open. Closed once, it stays closed however the figure moves.
    const full = (snap.laptops || []).find((l) => l.freeBytes !== undefined && !skip.has("disk:" + l.laptop));
    if (full) return { kind: "note", key: "disk:" + full.laptop, title: R.lowDisk(full), words: "" };
    return null;
  };

  const Lab = () => root.LabRules || require("../lab-rules.js");
  R.left = (l) => Lab().left(l.freeBytes);
  R.lowDisk = (l) => Lab().lowDisk(l.name, l.freeBytes);

  R.nextLabel = (laptops) => "Tester " + (Math.max(0, ...laptops.map((l) => Number((/^Tester (\d+)$/.exec(l.tester) || [])[1]) || 0)) + 1);

  R.nextWords = (l, laptops, now) => {
    const out = [];
    if (l.rec.state !== "off") out.push(l.tester + "'s recording is closed and saved." + (R.recordedFor(l.rec, now) ? " It was " + R.recordedFor(l.rec, now) + "." : ""));
    out.push("The test browser on " + l.name + " is cleared and calibration starts again.");
    const others = laptops.filter((x) => x.laptop !== l.laptop).map((x) => x.name);
    if (others.length) out.push(R.list(others) + (others.length === 1 ? " goes on as it is." : " go on as they are."));
    return out;
  };
  R.endWords = (snap) => {
    // Only what has begun to record is saved; a laptop not heard from stops and saves when it is back.
    const begun = snap.laptops.filter((l) => l.rec.state !== "off" && l.rec.since), rec = begun.filter((l) => l.connected !== false), out = [];
    const going = "Then " + (rec.length === 1 ? "it uploads" : "they upload") + " to the host’s WorkDrive.";
    if (rec.length) out.push((rec.length === 1 ? "The recording is" : rec.length === 2 ? "Both recordings are" : "All " + rec.length + " recordings are") + " stopped and saved: " + R.list(rec.map((l) => l.tester + " on " + l.name)) + ".", going);
    const never = snap.laptops.filter((l) => l.rec.state !== "off" && !l.rec.since);
    for (const l of begun.filter((x) => x.connected === false)) out.push(R.lost(l) + ". Its recording stops and is saved when it is back.");
    if (never.length) out.push("Nothing was recorded on " + R.list(never.map((l) => l.name)) + ": " + (never.length === 1 ? "it has" : "they have") + " not begun to record.");
    else if (!begun.length) out.push("Nothing is being recorded now.");
    const crew = snap.crew.filter((c) => c.email !== snap.you.email).map(R.first);
    if (crew.length) out.push(R.list(crew) + (crew.length === 1 ? " is disconnected." : " are disconnected."));
    return out;
  };

  R.crewLine = (c, snap) => {
    const role = R.roleName(c.role);
    if (c.role === "host") return snap.host.away ? role + ", away" : role;
    return c.here ? role : role + ", not here";
  };

  // ---- chat and notes (CR17)
  R.meta = (m) => (m.kind === "note"
    ? { lead: m.t >= 0 ? R.clock(m.t) : R.timeOfDay(m.at), rest: [m.laptopName, m.tester, R.first(m)] }
    : { lead: R.first(m), rest: [R.timeOfDay(m.at), m.laptopName] });
  R.merge = (list, items) => {
    const have = new Set(list.map((m) => m.n));
    const fresh = (items || []).filter((m) => !have.has(m.n));
    return fresh.length ? list.concat(fresh).sort((a, b) => a.n - b.n) : list;
  };
  R.notePlaceholder = (kind, l, now) => (kind === "chat" ? "Message the crew" : l && R.recordedFor(l.rec, now) ? "Add a note at " + R.recordedFor(l.rec, now) : "Add a note");
  R.TAGS = [["confused", "Confused"], ["bug", "Bug"], ["quote", "Quote"], ["delight", "Delight"]];
  R.tagName = (tag) => (R.TAGS.find((t) => t[0] === tag) || ["", ""])[1];

  // ---- the start page
  R.why = (why) => ({ asleep: "Asleep", busy: "In another session", offline: "Not heard", old_agent: "Needs a newer agent", permissions: "Missing a permission" })[why] || "";
  R.laptopLine = (l, now = Date.now()) => [l.kind, l.until ? "yours until " + (root.LabRules || require("../lab-rules.js")).end(l.until) : "",
    l.next && new Date(l.next.starts).toDateString() === new Date(now).toDateString() ? l.next.name + " has it from " + R.timeOfDay(l.next.starts) : ""].filter(Boolean).join(" · ");
  R.startProblem = (o) => {
    if (!o.laptops.length) return "Choose at least one laptop.";
    if (o.laptops.length > 10) return "At most 10 laptops.";
    if (!o.name.trim()) return "Give the session a name.";
    const site = o.website.trim();
    if (site && R.address(site, 500) === null) return "The website must be a web address (http or https), with no user name or password in it.";
    return "";
  };
  // A typed web address as it is sent: https:// added to one typed without it; another scheme, a user name or a password is
  // refused. "" for nothing typed, null for not one. The same rule as the server's (appsail/live-fold.js) and the Mac app's.
  R.address = (typed, max = 2000) => {
    let text = String(typed || "").trim();
    if (!text) return "";
    if (/[\s\u0000-\u001f\u007f\\]/.test(text)) return null;
    // "://" is a scheme's only before any / ? #: further on it belongs to the path or the query.
    const split = /^[^/?#]*:\/\//.exec(text), colon = text.indexOf(":");
    if (split) {
      if (!/^https?:\/\/$/i.test(split[0]) || text[split[0].length] === "/") return null;
      text = split[0].toLowerCase() + text.slice(split[0].length);
    } else {
      if (colon >= 0 && !/[/.]/.test(text.slice(0, colon)) && !/^[0-9]/.test(text.slice(colon + 1))) return null;
      if (text[0] === "/") return null;
      text = "https://" + text;
    }
    try { const u = new URL(text); return u.hostname && !u.username && !u.password && text.length <= max ? text : null; } catch (_) { return null; }
  };
  R.startError = (body, laptops) => {
    const names = (body.laptops || []).map((id) => (laptops.find((l) => l.laptop === id) || {}).name || "A laptop");
    const who = R.list(names), one = names.length === 1;
    if (body.code === "busy") return who + (one ? " is" : " are") + " in another session.";
    if (body.code === "asleep") return one ? (root.LabRules || require("../lab-rules.js")).asleep(who) + "." : who + " are asleep. Open their lids or press a key on each.";
    if (body.code === "offline") return who + (one ? " has not been heard. " + R.CHECK : " have not been heard. Check that they are awake and have internet.");
    if (body.code === "old_agent") return who + (one ? " needs" : " need") + " a newer agent for live sessions. An admin can update it under Laptops.";
    if (body.code === "permissions") return who + (one ? " is" : " are") + " missing a permission. See what under Laptops.";
    if (body.code === "no_access") return "You may not use " + who + " now.";
    return "";
  };

  R.endedWhy = (reason) => ({ idle: "It ended because nobody was connected for 30 minutes.", night: "It ended overnight.", laptops: "It ended because no laptop was left in it.", lab: "It ended because the lab was deleted." })[reason] || "";

  // ---- polling: what the next wait is. s: {every, hidden, failures, signalling, ok}
  R.pollDelay = (s) => {
    if (s.failures) return Math.min(15000, 1000 * 2 ** (s.failures - 1));
    const every = Math.max(500, Number(s.every) || 3000);
    // Hidden: the server counts a person as away after 40 seconds, and asks for one poll every 20.
    if (s.hidden) return s.signalling ? every : 15000;
    return s.signalling ? Math.min(every, 500) : every;
  };

  // One request at a time. request() -> {status, body, every}; onAnswer(answer); wait(ms, fn) -> cancel(). ask() asks again at once.
  R.poller = ({ request, onAnswer, wait, hidden, signalling }) => {
    let busy = false, again = false, cancel = null, stopped = true, failures = 0, every = 1000;
    const plan = () => {
      if (cancel) cancel();
      cancel = wait(R.pollDelay({ every, failures, hidden: hidden(), signalling: signalling() }), run);
    };
    async function run() {
      if (stopped) return;
      if (busy) { again = true; return; }
      busy = true;
      if (cancel) { cancel(); cancel = null; }
      let a;
      try { a = await request(); } catch (_) { a = { status: 0, body: {} }; }
      busy = false;
      if (stopped) return;
      const bad = a.status === 0 || a.status === 429 || a.status >= 500;
      failures = bad ? failures + 1 : 0;
      if (a.body && a.body.every) every = a.body.every;
      onAnswer(a);
      if (stopped) return;
      if (again && !bad) { again = false; run(); } else { again = false; plan(); }
    }
    return {
      start(ms) { stopped = false; every = ms || every; plan(); },
      now() { if (!stopped) run(); },
      replan() { if (!stopped && !busy) plan(); },
      stop() { stopped = true; if (cancel) cancel(); cancel = null; },
      failing: () => failures,
    };
  };

  // Hold to talk repeats every 4 seconds (it lapses after 10); control is kept with `use` about every 30 seconds of real use.
  R.TALK_EVERY = 4000;
  R.USE_EVERY = 30000;
  R.useDue = (now, lastInput, lastSent) => lastInput > 0 && now - lastInput < R.USE_EVERY && now - lastSent >= R.USE_EVERY;

  // The Mac's "Send keys" (LabControlModeRules.swift LabSendKey), in its order and words. `other`: a Windows or Linux laptop.
  const MAC_KEYS = [["App switcher", "\u2318Tab", "Tab", ["command"]], ["Spotlight", "\u2318Space", "Space", ["command"]], ["Force Quit", "\u2325\u2318Esc", "Escape", ["alt", "command"]],
    ["Mission Control", "\u2303\u2191", "ArrowUp", ["control"]], ["Lock screen", "\u2303\u2318Q", "q", ["control", "command"]], ["Screenshot", "\u2318\u21e73", "3", ["command", "shift"]], ["Screenshot a selection", "\u2318\u21e74", "4", ["command", "shift"]]];
  const PC_KEYS = [["Switch windows", "Alt+Tab", "Tab", ["alt"]], ["Start menu", "Ctrl+Esc", "Escape", ["control"]], ["Task Manager", "Ctrl+Shift+Esc", "Escape", ["control", "shift"]], ["Close window", "Alt+F4", "F4", ["alt"]]];
  R.keys = (other) => (other ? PC_KEYS : MAC_KEYS).map(([title, symbols, key, modifiers]) => ({ title, symbols, key, modifiers }));
  // The Mac's "Type text" as key presses of a US keyboard (LabTypeRules), for a laptop that takes keys and not characters.
  // -> {strokes: [{key, modifiers}], why: "" or what stops it}. The text is never kept or logged.
  const PLAIN = "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./`";
  const SHIFTED = { "!": "1", "@": "2", "#": "3", $: "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9", ")": "0", _: "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", '"': "'", "<": ",", ">": ".", "?": "/", "~": "`" };
  // Why this cannot be sent as a clipboard, or "" (the agent takes 64 KB).
  R.clipboard = (text) => (!text ? "Your clipboard has no text to send." : new TextEncoder().encode(text).length > 65536 ? "Your clipboard is over 64 KB, too large to send." : "");
  R.typed = (text) => {
    const strokes = [], cannot = [], chars = Array.from(String(text || "").replace(/\r\n?/g, "\n"));
    for (const c of chars) {
      const named = c === " " ? "Space" : c === "\n" ? "Return" : c === "\t" ? "Tab" : PLAIN.includes(c) ? c : "";
      if (named) strokes.push({ key: named, modifiers: [] });
      else if (/^[A-Z]$/.test(c)) strokes.push({ key: c.toLowerCase(), modifiers: ["shift"] });
      else if (Object.prototype.hasOwnProperty.call(SHIFTED, c)) strokes.push({ key: SHIFTED[c], modifiers: ["shift"] });
      else if (!cannot.includes(c)) cannot.push(c);
    }
    const why = !chars.length ? "Type something first." : chars.length > 2000 ? "Use 2000 characters or fewer." : cannot.length ? "These cannot be typed as keys: " + cannot.join(" ") : "";
    return { strokes, why };
  };
  root.LiveRules = R;
  if (typeof module !== "undefined") module.exports = R;
})(typeof window !== "undefined" ? window : globalThis);
