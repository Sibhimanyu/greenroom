// Greenroom Rooms, the web app (/rooms/ and /rooms/control/): every decision, as data. No DOM, no network, no clock of its own
// (times are passed in), so it runs under node too (server/questions/test/rooms-web.test.js).
// The rule of these pages: a control is there only when the Mac says it can be done now; a press waits for the Mac's answer.
"use strict";
(function (root) {
  const R = {};

  // ---------- where the page is
  // Demo only on this computer: #demo, #demo=<state>, and &role=moderator, &panel=people, &sheet=stop.
  R.demo = (host, hash) => {
    if (host !== "localhost" && host !== "127.0.0.1") return null;
    const m = /^#demo(?:=([a-z]+))?((?:&[a-z]+=[a-z]+)*)$/.exec(hash || "");
    if (!m) return null;
    const out = { state: m[1] || "" };
    for (const pair of (m[2] || "").split("&").filter(Boolean)) { const [k, v] = pair.split("="); out[k] = v; }
    return out;
  };
  // /rooms/control/#r=<id> (your own room) or #i=<invite> (a room you help in).
  R.target = (hash) => {
    const m = /^#(r|i)=(m?[0-9]{1,24})$/.exec(hash || "");
    if (m) return { kind: m[1] === "r" ? "own" : "help", id: m[2] };
    const w = /^#w=([A-Za-z0-9-]{16,48})$/.exec(hash || "");   // a room that is open and not connected yet
    if (w) return { kind: "wait", id: w[1] };
    const p = /^#in=([0-9a-f]{32})$/.exec(hash || "");   // the host's own link to one person (helper.js)
    if (p) return { kind: "pick", id: p[1] };
    // A room's helper code (helper.js): #helper= asks to join, #h= is the room once the host has said yes.
    const c = /^#(helper|h)=([0-9]{6})(?:&as=(operator|moderator))?$/.exec(hash || "");
    return c ? (c[1] === "h" ? { kind: "helper", id: c[2] } : { kind: "ask", id: c[2], as: c[3] || "" }) : null;
  };
  R.controlHref = (kind, id) => "/rooms/control/#" + (kind === "own" ? "r=" : kind === "wait" ? "w=" : "i=") + encodeURIComponent(id);

  // ---------- Control this room: waiting for the Mac
  R.WAIT_MS = 20000;
  // answer: what POST /api/rooms/<id>/control said; elapsed: since this press.
  R.waiting = (answer, elapsed) => {
    const b = (answer && answer.body) || {}, status = answer ? answer.status : 0;
    if (status === 200 && b.state === "ready" && b.session) return { view: "ready", session: String(b.session) };
    if (status === 401) return { view: "signin" };
    if (status === 403 && /turned off control/.test(b.error || "")) return { view: "stop", title: "Control from the web is off", text: "It was turned off on the Mac." };
    if (status === 404) return { view: "stop", art: "empty-chair", title: "This room isn\u2019t open", text: "Open it on your Mac, then go back to your rooms." };
    if (status === 200 && b.state === "failed") return { view: "stop", title: "Your Mac couldn\u2019t connect", text: b.error || "Try again.", retry: true };
    if (elapsed >= R.WAIT_MS) return { view: "stop", art: "coffee-break", title: "Your Mac isn\u2019t answering", text: "Check that it is awake and online, with the room open.", retry: true };
    return { view: "wait", art: "coffee-break", title: "Connecting to your Mac\u2026", text: "This takes a few seconds." };
  };

  // ---------- time
  R.clock = (ms) => {
    const s = Math.max(0, Math.floor((ms || 0) / 1000)), h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), r = s % 60;
    const two = (n) => (n < 10 ? "0" : "") + n;
    return h ? h + ":" + two(m) + ":" + two(r) : m + ":" + two(r);
  };
  // The service's room state (its own clock, `now`), as received at `at`: {recording, paused, takeNo, ms(now)} or null when nothing records.
  R.take = (room, at) => {
    if (!room || (room.recording !== "on" && room.recording !== "paused") || !Number.isFinite(room.startedAt)) return null;
    const skew = Number.isFinite(room.now) ? room.now - at : 0, paused = room.recording === "paused";
    return { paused, takeNo: Number.isInteger(room.takeNo) ? room.takeNo : null, ms: (now) => Math.max(0, (paused && Number.isFinite(room.pausedAt) ? room.pausedAt : now + skew) - room.startedAt - (room.pausedTotalMs || 0)) };
  };
  R.takeWords = (take, now) => (take ? (take.paused ? "Paused " : "Recording ") + R.clock(take.ms(now)) : "");

  // ---------- the list of rooms
  R.homeView = (home, recordings, now, at) => {
    const open = ((home && home.open) || []).map((r) => {
      const take = R.take(r.room, at);
      const people = r.people > 0 ? " " + r.people + (r.people === 1 ? " person" : " people") + " in the room." : "";
      return { id: r.id || r.here, title: R.title(r.title, "Your room"), line: "On your Mac." + people, recording: R.takeWords(take, now), href: r.here ? R.controlHref("wait", r.here) : R.controlHref("own", r.id) };
    });
    const helping = ((home && home.helping) || []).map((r) => {
      const take = R.take(r.room, at);
      return { id: r.invite, title: R.title(r.title, "A room"), line: r.ownerName ? "Hosted by " + r.ownerName + "." : "", recording: R.takeWords(take, now), href: R.controlHref("help", r.invite) };
    });
    return { open, helping, recordings: R.recordings(recordings, now), empty: !open.length && !helping.length };
  };
  R.title = (t, fallback) => { const s = String(t || "").trim(); return !s || s === "Untitled session" ? fallback : s; };
  // What the quick look compares: which rooms, and whether each records.
  R.openSig = (open) => (open || []).filter((r) => r.here).map((r) => [r.here, r.id, r.room && r.room.recording, r.people, r.title].join(" ")).sort().join("|");
  // Only what can be watched now: a video that was uploaded, or a copy in the cloud.
  R.recordings = (list, now) => (list || []).filter((s) => s && s.ended > 0 && (s.youtubeId || s.hasPackage))
    .sort((a, b) => b.started - a.started).slice(0, 50)
    .map((s) => ({
      id: String(s.id), title: R.title(s.title, "Recording"), line: R.day(s.started, now) + ", " + R.length(s.ended - s.started),
      thumb: (s.cloud && !s.cloud.gone && s.cloud.thumb) || (!s.youtubeGone && /^[A-Za-z0-9_-]{6,20}$/.test(s.youtubeId || "") ? "https://i.ytimg.com/vi/" + s.youtubeId + "/mqdefault.jpg" : ""),
      href: "/rooms/recording/?id=" + encodeURIComponent(s.id),
    }));
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  R.day = (ms, now) => {
    const d = new Date(ms), t = new Date(now), y = new Date(now); y.setDate(y.getDate() - 1);
    if (d.toDateString() === t.toDateString()) return "Today";
    if (d.toDateString() === y.toDateString()) return "Yesterday";
    return d.getDate() + " " + MONTHS[d.getMonth()] + (d.getFullYear() === t.getFullYear() ? "" : " " + d.getFullYear());
  };
  R.length = (ms) => { const min = Math.max(1, Math.round(ms / 60000)); return min < 60 ? min + " min" : Math.floor(min / 60) + " h " + (min % 60) + " min"; };
  R.initials = (me) => {
    const words = String((me && (me.name || me.email)) || "").trim().split(/[\s.@_]+/).filter(Boolean);
    return ((words[0] || "")[0] || "?").toUpperCase() + (me && me.name && words.length > 1 ? words[words.length - 1][0].toUpperCase() : "");
  };

  // ---------- a press: waiting until the Mac says
  R.RECEIVED_MS = 5000;
  R.ANSWER_MS = 20000;
  R.LOST = "Your Mac did not get that. Try again.";
  R.SILENT = "Your Mac did not answer. Is Greenroom still open on it?";
  R.action = (type, args, rev, id) => Object.assign({}, args || {}, { id, rev: Number.isInteger(rev) ? rev : 0, type });
  R.key = (type, args) => { const a = args || {}; return [type, a.action, a.cameraId, a.slideId, a.questionId, a.knockId, a.micId, a.slot, a.personId, a.what, a.ids && a.ids.join(","), a.choice, a.layout, a.part, a.allow === undefined ? undefined : String(a.allow)].filter((x) => x !== undefined && x !== "").join(":"); };
  // What a press on its way says the room will be, so a switch moves the moment it is pressed. The page draws the Mac\u2019s
  // snapshot with these laid over it; a refusal or no answer drops the press and the Mac\u2019s own word is back. What stops
  // somebody being heard or seen (the microphone or the camera going off) is never said before the Mac says it.
  const listed = (name, test) => (s, a) => s[name] && { [name]: s[name].map((x) => Object.assign({}, x, { on: test(x, a) })) };
  R.AHEAD = {
    setQuestions: (s, a) => ({ questionsOff: !a.on }),
    setJoinCard: (s, a) => ({ showJoinCard: a.on }),
    setPaused: (s, a) => ({ paused: a.on }),
    setRoomMic: (s, a) => a.on && { micOn: true },
    setCamera: (s, a) => a.on && s.cameras && { cameras: s.cameras.map((x) => Object.assign({}, x, { on: x.id === a.cameraId })) },
    setAudienceReactions: (s, a) => ({ audienceReactions: a.on }),
    setRecordingReactions: (s, a) => ({ recordingReactions: a.on }),
    setShownReactions: (s, a) => ({ shownReactions: Object.assign({}, s.shownReactions, { list: a.list, everything: a.everything }) }),
    pickMic: (s, a) => ({ micSelection: a.micId }),
    roomMicPick: (s, a) => ({ micSelection: a.micId }),
    roomCameraPick: listed("roomCameras", (x, a) => x.id === a.cameraId),
    roomSecondCamera: listed("secondCameras", (x, a) => x.id === a.cameraId),
    roomBackground: listed("background", (x, a) => x.id === a.background),
    setRoomLayout: (s, a) => ({ layout: a.layout }),
    roomCountdown: (s, a) => ({ countdown: Object.assign({}, s.countdown, { seconds: a.seconds }) }),
    setAudience: (s, a) => s.audience && { audience: Object.assign({}, s.audience, { on: a.on }) },
    setAudiencePart: (s, a) => s.audience && { audience: Object.assign({}, s.audience, { parts: (s.audience.parts || []).map((x) => (x.id === a.part ? Object.assign({}, x, { on: a.on }) : x)) }) },
  };
  R.ahead = (state, pending) => Object.values(pending || {}).reduce((s, p) => {
    const rule = s && Object.prototype.hasOwnProperty.call(R.AHEAD, p.type) && R.AHEAD[p.type](s, p.args || {});
    return rule ? Object.assign({}, s, rule) : s;
  }, state);
  // Whether the Mac\u2019s snapshot already says what a press asked for.
  R.agrees = (state, p) => JSON.stringify(R.ahead(state, { p })) === JSON.stringify(state);

  // pending: {id: {key, at, received}}. Returns the ids that gave up, with the words.
  // helping: somebody who is not the owner is told of "the host", never of a Mac.
  R.overdue = (pending, now, helping) => Object.keys(pending).filter((id) => !pending[id].done && now - pending[id].at >= (pending[id].received ? R.ANSWER_MS : R.RECEIVED_MS))
    .map((id) => ({ id, text: helping ? (pending[id].received ? "No answer from the host. Try again." : "The host did not get that. Try again.") : pending[id].received ? R.SILENT : R.LOST }));

  // ---------- one way to ask (the Mac's half is Store/RoomPrompts.swift and RoomAskFirstRules.swift)
  // A question is {title, text, presses: [{words, kind}]}. The kind, never the words, says its colour, its place and what Escape
  // presses: main, destructive (ends, removes, hides or turns off), other, wayOut. A question the person\u2019s own press brought up
  // ends with Cancel; one the page asks by itself with Not now; stopping a recording with Keep recording.
  const press2 = (words, kind) => ({ words, kind });
  const own = (title, text, words, kind) => ({ title, text, presses: [press2(words, kind || "destructive"), press2("Cancel", "wayOut")] });
  const offer = (title, words) => ({ title, text: "", presses: [press2(words, "main"), press2("Not now", "wayOut")] });
  R.PROMPTS = {
    stop: () => ({ title: "Stop recording?", text: "It is saved, and Record starts a new one.", presses: [press2("Stop and save", "destructive"), press2("Keep recording", "wayOut")] }),
    share: (theMac, name) => own("Share the screen?", theMac + "\u2019s screen will be shown to everyone." + (name ? " What was shared last: " + name + "." : ""), "Share screen", "main"),
    stopCamera: (name) => own("Stop using " + name + " as the second camera?", "", "Stop using it"),
    removeLaptop: () => own("Remove this laptop?", "Whoever is on it has to ask to join again.", "Remove"),
    removePerson: (name, host) => own("Remove " + name + "?", "They are out right away. To come back, they have to ask " + host + ".", "Remove"),
    questionsOff: (waiting) => own("Turn questions off?", waiting === 1 ? "1 question is waiting. It is cleared." : waiting + " questions are waiting. They are cleared.", "Turn off"),
    hideQuestion: () => own("Hide this question?", "It leaves the list, and this room cannot bring it back.", "Hide"),
    // The Mac\u2019s own words about what is lost.
    closeRoom: (close) => own(close.title, close.text, close.button || "End"),
    door: (name) => offer(name + " is here", "Let in"),
    laptop: (name) => offer(name + " wants to present", "Let in"),
    // Somebody with the helper code: a role is the yes. The two weigh the same, whatever the person asked for.
    helper: (name, roles) => ({ title: name + " wants to help", text: "", presses: roles.map((role) => press2(role === "operator" ? "Operator" : "Moderator", "main")).concat(press2("Not now", "wayOut")) }),
    shareAgain: (line) => offer(line, "Share again"),
  };
  // How a question\u2019s presses are drawn: the main press, the others, the way out.
  const RANK = { main: 0, destructive: 0, other: 1, wayOut: 2 };
  R.order = (presses) => presses.map((x, i) => i).sort((a, b) => RANK[presses[a].kind] - RANK[presses[b].kind] || a - b);
  R.cls = (kind) => (kind === "main" ? "primary" : kind === "destructive" ? "danger" : "quiet");
  R.wayOut = (presses) => presses.findIndex((x) => x.kind === "wayOut");

  // ---------- questions (they go straight to the service; the Mac's picture follows)
  // What the service said changed, laid over the Mac's last list until the Mac's list says the same.
  R.HEARD_MS = 8000;
  R.questions = (snapshot, heard, now) => {
    const list = ((snapshot && snapshot.questions) || []).map((q) => Object.assign({}, q));
    for (const ev of heard || []) {
      if (now - ev.heardAt > R.HEARD_MS) continue;
      const q = list.find((x) => String(x.id) === String(ev.id));
      if (ev.action === "show") { list.forEach((x) => { if (x.status === "shown") x.status = "new"; }); if (q) q.status = "shown"; }
      else if (ev.action === "clear") list.forEach((x) => { if (x.status === "shown") x.status = "new"; });
      else if (!q) continue;
      else if (ev.action === "hide") { if (q.status === "shown") q.status = "new"; }
      else if (ev.action === "answered") q.status = "answered";
      else if (ev.action === "remove") q.status = "hidden";
    }
    return list.filter((q) => q.status === "new" || q.status === "shown")
      .sort((a, b) => (b.status === "shown") - (a.status === "shown") || (b.votes || 0) - (a.votes || 0) || String(b.created).localeCompare(String(a.created)));
  };
  R.shownId = (list) => { const q = (list || []).find((x) => x.status === "shown"); return q ? String(q.id) : "none"; };

  // ---------- feedback (notes on the recording)
  const seqNewer = (a, b) => { const x = String(a), y = String(b); return x.length !== y.length ? x.length > y.length : x > y; };
  R.note = (notes, rec) => {
    if (!rec || rec.kind !== "note" || rec.id == null) return notes;
    const have = notes[rec.id];
    return have && !seqNewer(rec.seq, have.seq) ? notes : Object.assign({}, notes, { [rec.id]: rec });
  };
  // who = {myId, owner}: the writer and the owner may change a line. `base` is the version an edit starts from.
  R.noteLines = (notes, who) => {
    const all = Object.values(notes || {}).filter((n) => !n.deleted).sort((a, b) => a.at - b.at), takes = all.some((n) => n.takeNo > 1), me = who || {};
    return all.map((n) => ({ id: n.id, text: n.text, mine: !!(n.by && n.by.id && n.by.id === me.myId), can: !!(me.owner || (n.by && n.by.id && n.by.id === me.myId)), base: n.editedAt || null,
      by: [n.by && (n.by.id && n.by.id === me.myId ? "You" : n.by.name), Number.isFinite(n.take) ? (takes && n.takeNo ? "recording " + n.takeNo + " " : "") + "at " + R.clock(n.take * 1000) : ""].filter(Boolean).join(", ") }));
  };

  // ---------- what the service says when it says no, in a room's words
  R.refusal = (status, body, own) => {
    if (body && body.error === "host_update_required") return { title: "Update needed", text: own ? "Update Greenroom on the Mac to control this room." : "The host needs to update Greenroom." };
    if (body && body.away) return { art: "coffee-break", title: "Can\u2019t reach the host", text: "Try again in a moment.", retry: true };
    if (status === 401) return { title: "Sign in", text: "Sign in to control this room.", signin: true };
    if (status === 403 && /turned off control/.test((body && body.error) || "")) return { title: "Control from the web is off", text: own ? "It was turned off on the Mac." : "The host turned it off." };
    if (status === 0) return { title: "Can\u2019t reach Greenroom", text: "Check your connection.", retry: true };
    if (status === 403) return { title: "You can\u2019t control this room", text: own ? "Sign in with the account that is on your Mac." : "Ask the host to invite you again." };
    if (status === 409 && body && body.state === "full") return { title: "The room is full", text: "This page tries again by itself.", retry: true, wait: true };
    if (status === 409 && body && body.state === "connecting") return { title: "The host isn\u2019t ready yet", text: "Try again in a moment.", retry: true };
    if (status === 429) return { title: "Too many tries", text: "Wait a little, then try again.", retry: true };
    return { art: "empty-chair", title: "This room isn\u2019t open", text: own ? "Open it on your Mac, then try again." : "It may have closed. Ask the host.", retry: true };
  };
  // Why the page ends. helping: somebody the host let in; else the owner\u2019s own page, where "removed" is the Mac turning
  // control off. "off": the room went from the Mac\u2019s picture and nothing said it ended.
  R.bye = (reason, helping) => {
    const over = (title, text) => ({ art: "after-the-talk", title, text });
    if (reason === "closed") return helping ? over("The meeting has ended", "Thanks for helping.") : over("The room closed", "Nothing more to do here.");
    if (reason === "rotated") return { title: "The host made a new code", text: "Ask them for it." };
    if (reason === "removed" && helping) return over("The host removed you", "To come back, ask to join again.");
    return { title: "The host turned off help from the web", text: helping ? "Thanks for helping." : "It was turned off on your Mac." };
  };

  // The room's own end as the service told it (a `room` event, or a 410's body): "web_off" is the Mac turning control off.
  R.over = (body, helping) => R.bye(body && body.reason === "web_off" ? "off" : "closed", helping);

  R.DOWN_MS = 4000;
  // ---------- the control page, as data
  // A moderator: the door and the people, chat, and questions on or off. The service refuses the rest.
  const MOD = ["questions", "notes", "door", "people", "chat"];
  R.can = (role, what) => (role === "moderator" ? MOD.indexOf(what) >= 0 : true);
  // ---------- chat (to everyone only; private lines never leave the Mac)
  R.chat = (snapshot) => ((snapshot && snapshot.chat) || []).filter((l) => l && typeof l.text === "string");
  // Lines from others since the panel was last open. `seen`: the last line's id then.
  R.unread = (lines, seen) => lines.slice(lines.findIndex((l) => l.id === seen) + 1).filter((l) => !l.mine).length;

  // ---------- private conversations (day-27-one-chat): one with each person, by id, never by name
  R.partner = (rec, me) => (!rec || !rec.from ? "" : rec.from.id === me ? rec.to : rec.to === me ? rec.from.id : "");
  R.message = (messages, rec, me) => (rec && rec.kind === "message" && rec.id != null && rec.to !== "all" && !(rec.file && rec.file.presenter) && R.partner(rec, me) ? Object.assign({}, messages, { [rec.id]: rec }) : messages);
  R.ROLES = { host: "Host", operator: "Operator", moderator: "Moderator" };
  // Everybody here you may write to: the Host and the other moderators and operators. The owner's own page is the Host's, so it has none.
  R.writable = (m) => {
    if (m.own) return [];
    const you = ((m.state && m.state.people) || []).find((p) => p.you);
    return [{ id: "host", name: (you && you.name) || "Host", role: "Host" }].concat((m.cohosts || []).filter((c) => !c.owner && c.id !== m.myId)
      .map((c) => ({ id: c.id, name: c.name || "Someone", role: R.ROLES[c.role] || "Moderator" })));
  };
  // ---------- a presenter's conversation (day-27-host-chat): one each, shared by the Host, the Moderators and the Operators. It comes in the snapshot.
  R.TEAM = "You, Moderators and Operators see this.";
  R.isPresenter = (id) => String(id).indexOf("present:") === 0;
  R.presenters = (snapshot) => (snapshot && (snapshot.can || []).indexOf("presenterChat") >= 0 && snapshot.presenters) || [];
  // Its lines as this page shows them. `owner`: this is the host's own page, so the Mac's "host" lines are yours. seen: {key: true}.
  R.presenterLines = (p, me, owner, seen) => ((p && p.lines) || []).map((l) => {
    const mine = l.by === me || (!!owner && l.by === "host"), role = R.ROLES[l.role], key = p.id + "/" + l.id;
    return { id: key, name: mine ? "You" : [l.name || "Someone", role].filter(Boolean).join(", "), text: l.text, mine, unread: !mine && !(seen || {})[key], file: l.file };
  });
  // The conversations: each partner's lines in order, newest conversation first. seen: {record id: true}.
  R.talks = (messages, me, seen) => {
    const by = {};
    for (const r of Object.values(messages || {}).sort((a, b) => a.at - b.at)) {
      const id = R.partner(r, me);
      if (!id) continue;
      const t = by[id] || (by[id] = { id, name: "", lines: [], unread: 0, at: 0 });
      const mine = r.from.id === me;
      if (!mine) { t.name = r.from.name || t.name; if (!(seen || {})[r.id]) t.unread += 1; }
      t.lines.push({ id: r.id, name: mine ? "You" : r.from.name || "Someone", text: r.text, mine, file: r.file, zoom: !!r.inZoom });
      t.at = r.at;
    }
    return Object.values(by).sort((a, b) => b.at - a.at);
  };

  // ---------- pictures (the Mac repeats this: server/questions/test/room-photos.json is the table of cases both read)
  // A room keeps one of these (`picture` in its card). One without yet shows one by its kind, else one of five kept steady by its
  // id (the sum of the id's characters, "-" left out, upper case).
  R.PHOTOS = ["chalkboard", "two-armchairs", "round-table", "laptop", "microphone", "workshop-table", "lectern", "planner", "small-meeting", "auditorium"];
  R.photo = (id, fields) => {
    const f = fields || {};
    if (R.PHOTOS.includes(f.picture)) return f.picture;
    const kind = { justMe: "microphone", screenOnly: "laptop", sideBySide: "two-armchairs", everyone: "round-table", screenAndSpeaker: "chalkboard" }[f.recordingLayout] || (f.shareOnOpen === true ? "chalkboard" : "");
    if (kind) return kind;
    const sum = Array.from(String(id || "").toUpperCase().replace(/-/g, "")).reduce((n, c) => n + c.charCodeAt(0), 0);
    return R.PHOTOS[5 + (sum % 5)];
  };
  // A new room's: the one the fewest of `taken` are; of equals, the first.
  R.next = (taken) => R.PHOTOS.reduce((best, p) => (taken.filter((t) => t === p).length < taken.filter((t) => t === best).length ? p : best));
  // "Two armchairs" for two-armchairs.
  R.photoName = (p) => p.charAt(0).toUpperCase() + p.slice(1).replace(/-/g, " ");
  R.picture = (name) => "/shared/pictures/" + name + ".webp";   // the light copy of each brand picture
  // The home's greeting when no room is open, on a photo of that time of day.
  R.greeting = (hour) => (hour >= 5 && hour < 12 ? { words: "Good morning", photo: "coffee-break" } : hour >= 12 && hour < 17 ? { words: "Good afternoon", photo: "speaker" }
    : hour >= 17 && hour < 21 ? { words: "Good evening", photo: "after-the-talk" } : { words: "Good evening", photo: "empty-room" });
  R.first = (me) => String((me && me.name) || "").trim().split(/\s+/)[0] || "";

  // The control page's own decisions are in rules-view.js (a second script on that page).
  if (typeof module !== "undefined" && module.exports) { require("./rules-view.js")(R); module.exports = R; }
  else root.RoomsRules = R;
})(typeof window !== "undefined" ? window : globalThis);
