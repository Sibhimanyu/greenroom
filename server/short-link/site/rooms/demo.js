// The demo of the rooms pages: a made-up service and Mac, loaded only on this computer at #demo (net.js asks rules.js first).
// /rooms/#demo=open|recording|helping|empty|signedout|error
// /rooms/control/#demo=atdoor|fulldoor|ready|recording|paused|counting|saving|quiet|reconnecting|moderator|ended|refused|connecting|noanswer|failed, then &panel=controls|chat|questions|people|feedback
// (several on a laptop, run together: &panel=chatpeople; &panel=none),
// &sheet=stop, &press=record.
// Your rooms: /rooms/setup/#demo=edit|new|shared|link|offline|gone|signedout (&sheet=stop, &press=change),
// /rooms/get/#demo=share|stopped|signedout|busy (&press=add). Made-up rooms. The Mac's own: #demo=asking (its waiting card), problem (its problem line), saved, notsaved.
// No network, no people: plain shapes and made-up first names.
"use strict";
(function (root) {
  const shape = (a, b, c) => "data:image/svg+xml;utf8," + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 180"><rect width="320" height="180" fill="' + a + '"/><circle cx="216" cy="78" r="34" fill="' + b + '"/><path d="M150 180a66 66 0 0 1 132 0z" fill="' + b + '"/><rect x="28" y="40" width="96" height="64" rx="10" fill="' + c + '"/></svg>');
  const PICTURE = shape("#EDE6D8", "#2F6118", "#EBC183");
  // The drawings, as the Mac sends them (tiles).
  const t = (x, y, w, h, k) => ({ x, y, w, h, k: k || "person" });
  const ACTIVE = [t(0.03, 0.08, 0.7, 0.84), t(0.76, 0.08, 0.21, 0.26), t(0.76, 0.37, 0.21, 0.26), t(0.76, 0.66, 0.21, 0.26)];
  const NINE = [0, 1, 2, 3, 4, 5, 6, 7, 8].map((i) => t(0.03 + (i % 3) * 0.318, 0.06 + Math.floor(i / 3) * 0.3, 0.304, 0.28));
  const PAIR = [t(0.03, 0.08, 0.46, 0.58), t(0.51, 0.08, 0.46, 0.58), t(0.27, 0.7, 0.14, 0.22), t(0.43, 0.7, 0.14, 0.22), t(0.59, 0.7, 0.14, 0.22)];
  const SLIDE = [t(0.03, 0.08, 0.65, 0.84, "screen"), t(0.71, 0.31, 0.26, 0.38)];
  const lay = (id, title, tiles, group) => ({ id, title, group: group || "main", tiles });
  const LAYOUTS = [lay("same", "Same as my view", [t(0.03, 0.06, 0.94, 0.66, "screen"), t(0.34, 0.75, 0.15, 0.2, "you"), t(0.51, 0.75, 0.15, 0.2)]),
    lay("auto", "Auto", SLIDE), lay("activeSpeaker", "Active speaker", ACTIVE), lay("screenAndSpeaker", "Screen + speaker", SLIDE), lay("sideBySide", "Side by side", PAIR), lay("everyone", "Gallery", NINE),
    lay("screenOnly", "Screen only", [t(0.03, 0.06, 0.94, 0.88, "screen")]), lay("justMe", "Just me", [t(0.03, 0.06, 0.94, 0.88, "you")]),
    lay("person.u2", "Omar", [t(0.25, 0.12, 0.5, 0.76)], "more"), lay("person.u3", "Maya", [t(0.25, 0.12, 0.5, 0.76)], "more")];
  const CHOICES = [{ id: "audience:room", title: "Your room", kind: "audience", tiles: [t(0.03, 0.06, 0.94, 0.88)] },
    { id: "audience:chat", title: "Screen + chat", kind: "audience", tiles: [t(0.03, 0.06, 0.66, 0.88, "screen"), t(0.72, 0.06, 0.25, 0.88, "chat")] },
    { id: "mine:everyone", title: "Gallery + chat", kind: "mine", tiles: [t(0.03, 0.06, 0.32, 0.43), t(0.37, 0.06, 0.32, 0.43), t(0.03, 0.51, 0.32, 0.43), t(0.37, 0.51, 0.32, 0.43), t(0.72, 0.06, 0.25, 0.88, "chat")] },
    { id: "nothing", title: "Nothing", kind: "nothing", tiles: [] }];
  root.RoomsDemo = (demo) => {
    const s = demo.state, mod = s === "moderator" || demo.role === "moderator";
    const now = () => Date.now();
    // "older": a Mac that says nothing of these controls. "helper": an operator who is not the owner.
    const all = ["display", "sharePick", "countdown", "micPick", "cameraPick", "secondCamera", "background", "pause", "mic", "door", "muteEveryone", "lock", "whoShares", "remove", "personMedia", "stopSecondCamera", "shareStart", "shareStop", "layout", "audience", "audiencePart", "chat", "questions", "cancelCountdown", "mark", "close", "shareAsk"];
    const rolling = ["reacting", "recording", "paused", "quiet", "reconnecting", "moderator", "saving", "helper", "older"].indexOf(s) >= 0 || /^(stop|close)$/.test(demo.sheet || "");
    const started = now() - 724000;
    let on = () => {}, rev = 1, noteSeq = 2;
    // Somebody came with the room's helper code. "fulldoor": both operator places are taken.
    let asking = s === "atdoor" || s === "fulldoor" ? [{ person: "2001", name: "Asha Rao", email: "asha@example.com", ask: "a1", want: "operator" }] : [];
    let st = {
      macNow: now(), sessionName: "Design weekly", hostName: "Ada", recording: rolling && s !== "saving", paused: s === "paused", countingDown: s === "counting", saving: s === "saving", takeBusy: false,
      room: true, roomShown: true, questionsAnytime: true, questionsLink: "http://localhost/ask/#000000", everyoneSees: true,
      presenter: { phase: "streaming", text: "Lee\u2019s laptop \u00B7 Presenting", connected: true, knock: { id: "k1", label: "Sam\u2019s laptop" } },
      slideCards: [{ id: "presenter", title: "Lee\u2019s laptop", name: "Lee\u2019s laptop", isPresenter: true, onAir: true, slot: 1 }, { id: "presenter2", title: "Kim\u2019s laptop", name: "Kim\u2019s laptop", isPresenter: true, onAir: false, slot: 2 }],
      questions: [{ id: "1", text: "Can you show the last slide again?", name: "Maya", votes: 3, status: "new", created: "2" }, { id: "2", text: "Will this be shared later?", name: "Omar", votes: 0, status: "new", created: "1" }],
      cameras: [{ id: "c1", name: "Built-in camera", on: true }], microphones: [{ id: "", name: "Same as the Mac" }, { id: "m1", name: "Desk microphone" }], micSelection: "",
      clip: { available: rolling, reason: null }, roomMicSafe: true,
    };
    if (s !== "older") Object.assign(st, {
      can: all.filter((x) => x !== (s === "sharing" ? "shareStart" : "shareStop")), micOn: s !== "muted",
      door: [{ id: "d1", name: "Noor" }, { id: "d2", name: "Ravi" }, { id: "d3", name: "Elif", waiting: true }],
      people: [{ id: "me", name: "Ada", you: true, micOn: true }, { id: "crew:p", name: "Priya", role: "operator", micOn: true, remove: true, tier: "team" }, { id: "second-camera", name: "iPhone", role: "", micOn: false, tier: "team", device: "camera", stop: true }, { id: "phone.1", name: "Hall phone", role: "", micOn: false, tier: "team", device: "phone" }, { id: "u2", name: "Omar", role: "", micOn: false, remove: true, sound: "ask", video: "ask" }, { id: "u3", name: "Maya", role: "", micOn: true, remove: true, sound: "mute", video: "stop" }],
      share: { id: "s1", name: "Keynote", on: s === "sharing" },
      layouts: LAYOUTS, layout: "auto",
      audience: { on: false, parts: [{ id: "room", title: "Same as the room", on: true }, { id: "questions", title: "Questions", on: false }, { id: "chat", title: "Chat", on: false }] },
      chat: [{ id: "l1", name: "Maya", text: "Can everyone hear at the back?", at: 1, mine: false }, { id: "l2", name: "You", text: "Yes, we can.", at: 2, mine: true }, { id: "l3", name: "Omar", text: "The link to the slides would be great afterwards.", at: 3, mine: false }],
      close: { token: "t1", title: "End the room?", text: (rolling ? "The recording is saved first. " : "") + "Priya, Omar and Maya will be disconnected. The room keeps its setup for next time.", button: "End" },
    });
    if (s !== "older") Object.assign(st, {
      displays: [{ id: "tv", name: "LG TV", at: "display", show: { kind: "new", title: "What should it show?", tiles: [] }, choices: ["audience:room", "audience:chat", "mine:everyone", "nothing"] },
        { id: "laptop.1", name: "Lee\u2019s laptop screen", at: "laptop", show: { kind: "audience", layout: "audience:chat", title: "Screen + chat", tiles: CHOICES[1].tiles }, choices: ["audience:room", "audience:chat", "nothing"] }],
      displayChoices: CHOICES,
      shares: [{ id: "screen.1", name: "Built-in Display", kind: "screen", on: s === "sharing" }, { id: "app.1", name: "Keynote", kind: "window", on: false }, { id: "app.2", name: "Safari", kind: "window", on: false },
        { id: "whiteboard", name: "Whiteboard", kind: "whiteboard", on: false }, { id: "laptop:1", name: "Lee", kind: "laptop", on: false }],
      countdown: { seconds: 3, choices: [0, 3, 5, 10] },
      roomCameras: [{ id: "c1", name: "Built-in camera", on: true }, { id: "c2", name: "Wide camera", on: false }], cameras: [{ id: "c1", name: "Built-in camera", on: true }],
      secondCameras: [{ id: "", name: "Off", on: true }, { id: "c3", name: "Document camera", on: false }],
      background: [{ id: "none", name: "None", on: true }, { id: "blur", name: "Blur", on: false }],
      previews: ["recording"],
    });
    // "reacting": two hands up, an emoji on two people, the questions page\u2019s taps at the edge, and both Reactions switches.
    if (s === "reacting") {
      const who = (id, more) => st.people.map((p) => (p.id === id ? Object.assign({}, p, more) : p));
      st.people = who("u3", { hand: 1, lowerHand: true, reaction: "\u{1F44F}" });
      st.people = who("u2", { hand: 2, lowerHand: true });
      st.people = who("me", { reaction: "\u{1F389}" });
      st.crowd = [{ emoji: "\u{1F44F}", count: 12 }, { emoji: "\u2764\uFE0F", count: 4 }, { emoji: "\u{1F389}", count: 1 }];
      st.can = st.can.concat("lowerHand", "audienceReactions", "recordingReactions", "shownReactions");
      st.audienceReactions = false; st.recordingReactions = false;
      st.shownReactions = { list: ["\u{1F44F}", "\u{1F44D}", "\u2764\uFE0F", "\u{1F602}", "\u{1F389}"], everything: false, came: [{ emoji: "\u{1F44F}", count: 12 }, { emoji: "\u{1F525}", count: 7 }, { emoji: "\u{1F62E}", count: 2 }] };
    }
    // What the Mac adds of its own: the card waiting for an answer, its one problem line, and what became of a recording.
    if (s === "asking") st.ask = { id: "q1", title: "Share your screen and start recording?", what: "Keynote", record: true,
      buttons: [{ id: "start", title: "Start", main: true }, { id: "recordWithout", title: "Record without sharing" }, { id: "notNow", title: "Not now" }] };
    if (s === "problem") st.alert = "Greenroom can\u2019t hear you.";
    if (s === "saved") st.saved = { id: "s.1", seconds: 754 };
    if (s === "notsaved") st.saved = { id: "none", seconds: 0, failed: true };
    const room = () => ({ host: s === "quiet" ? "lost" : "live", recording: st.recording ? (st.paused ? "paused" : "on") : "off", takeNo: st.recording ? 1 : null, startedAt: st.recording ? started : null, pausedAt: st.paused ? now() - 30000 : null, pausedTotalMs: 0, now: now() });
    const push = () => { on("room", room()); on("state", { rev: ++rev, state: st }); };
    const ok = (body) => Promise.resolve({ status: 200, body: body || { ok: true } });
    const openRow = (recording) => ({ id: "1", saved: "00000000-0000-4000-8000-000000000001", title: "Design weekly", people: 3, room: { recording: recording ? "on" : "off", startedAt: recording ? started : null, takeNo: recording ? 1 : null, pausedTotalMs: 0, now: now() } });
    const day = 86400000;
    // ---------- your rooms (/rooms/, /rooms/setup/, /rooms/get/)
    const ROOM = (n) => "00000000-0000-4000-8000-00000000000" + n;
    demo.room = s === "gone" ? ROOM(9) : ROOM(1);
    const card = (name, fields) => ({ v: 1, name, fields });
    const own = [{ id: "o1", name: "Slides and me", parts: [{ id: "a", role: "screen", rect: { x: 0.03, y: 0.08, w: 0.7, h: 0.84 }, shape: "rounded" }, { id: "b", role: "me", rect: { x: 0.76, y: 0.55, w: 0.2, h: 0.35 }, shape: "circle" }] }];
    let cards = [
      card("Design weekly", { guests: true, questions: true, audienceScreen: true, audienceLayout: "parts:chat,sharedScreen", secondDisplay: true, callCameras: "corner", separateRecording: true, recordingLayout: "screenAndSpeaker", ownLayouts: own, background: "blur", countdown: 3 }),
      card("Thursday interviews", { guests: true, separateRecording: true, recordingLayout: "sideBySide" }),
      card("Product demo booth", { shareOnOpen: true, separateRecording: true, recordingLayout: "screenOnly" }),
      card("Quarterly walkthrough for the whole support team", {}),
    ].map((c, i) => ({ room: ROOM(i + 1), card: c, rev: 3, updated: now() - i * day, shared: i === 0 && (s === "shared" || s === "link" || demo.sheet === "stop") }));
    if (s === "link") { try { sessionStorage.setItem("greenroom.rooms.link." + ROOM(1), location.origin + "/rooms/get/#4f9c0d1e7a2b4c6d8e9f0a1b2c3d4e5f"); } catch (_) {} }
    const saveCard = (body) => {
      if (s === "offline") return Promise.resolve({ status: 0, body: {} });
      let e = cards.find((c) => c.room === body.room);
      if (!e) cards.push(e = { room: body.room, card: card(body.name, {}), rev: 0, updated: now(), shared: false });
      const fields = Object.assign({}, e.card.fields, body.set);
      for (const k of Object.keys(fields)) if (fields[k] === null) delete fields[k];
      e.card = card(body.name || e.card.name, fields);
      e.rev += 1;
      return ok({ rev: e.rev, card: e.card });
    };
    let names = s === "shared" || s === "link" || s === "recording" ? [{ name: "design-weekly", room: ROOM(1), current: true }, { name: "design-crit", room: ROOM(1), current: false }] : [];
    const yourRooms = {
      names: () => ok({ base: location.origin + "/go/#", names }),
      checkName: (name) => ok(s === "taken" && name === "design-weekly" ? { ok: true, name, free: false, why: "taken", offers: ["ada-design-weekly", "design-weekly-ada"] }
        : name.length < 3 ? { ok: true, name, free: false, why: "short", offers: [] } : { ok: true, name, free: true, offers: [] }),
      makeName: (name, room) => { names = [{ name, room, current: true }].concat(names.filter((n) => n.name !== name).map((n) => Object.assign({}, n, { current: false }))); return ok({ name, room, current: true }); },
      removeName: (name) => { names = names.filter((n) => n.name !== name); return ok({ ok: true }); },
      library: () => ok({ sessions: s === "empty" ? [] : recordings }),
      trashed: () => ok({ sessions: s === "empty" ? [] : recordings.slice(0, 1) }),
      cards: () => ok({ cards: s === "empty" ? [] : cards, gone: s === "gone" ? [ROOM(9)] : [] }),
      save: saveCard,
      share: (room, on) => ok(on ? { link: location.origin + "/rooms/get/#4f9c0d1e7a2b4c6d8e9f0a1b2c3d4e5f" } : { ok: true }),
      shared: () => Promise.resolve(s === "stopped" ? { status: 404, body: {} } : { status: 200, body: { name: "Design weekly", by: "Grace Hopper", card: cards[0].card } }),
      add: () => Promise.resolve(s === "busy" ? { status: 503, body: { retryMs: 2000 } } : { status: 200, body: { room: ROOM(5) } }),
    };
    const recordings = [
        { id: "11", title: "Design weekly", started: now() - day, ended: now() - day + 42 * 60000, youtubeId: "", hasPackage: true, cloud: { thumb: "/shared/pictures/raised-hand.webp" } },
        { id: "12", title: "Product demo", started: now() - 4 * day, ended: now() - 4 * day + 18 * 60000, hasPackage: true, cloud: { thumb: "/shared/pictures/small-meeting.webp" } },
        { id: "13", title: "Interview practice", started: now() - 6 * day, ended: now() - 6 * day + 35 * 60000, hasPackage: true },
      ];
    return Object.assign(yourRooms, {
      me: () => Promise.resolve(s === "signedout" ? { signedIn: false } : { signedIn: true, name: "Ada Lane", email: "ada@example.com" }),
      signin: (boxId) => { const b = document.getElementById(boxId); b.append(Object.assign(document.createElement("button"), { type: "button", className: "quiet", textContent: "Continue with Zoho" })); return Promise.resolve(); },
      signOut: () => {}, changes: () => {},
      home: () => (s === "error" ? Promise.resolve({ status: 0, body: {} }) : ok({
        open: s === "empty" || s === "helping" ? [] : [openRow(s === "recording")],
        recordings: s === "empty" ? [] : recordings,
        helping: s === "helping" ? [{ invite: "7", title: "Product demo", ownerName: "Grace", role: "moderator", room: openRow(true).room }] : [],
      })),
      look: () => ok({ open: [{ id: "1", here: "demo-opening-000001" }] }),
      helpers: (body) => { if (body.answer) asking = []; return ok({ ok: true, asks: asking, operatorFree: s !== "fulldoor", seen: String(asking.length) }); },
      control: () => ok(s === "failed" ? { state: "failed", error: "Greenroom on the Mac could not reach the service." } : { state: "connecting" }),
      seat: () => (s === "refused" ? Promise.resolve({ status: 409, body: { error: "This session is not live." } }) : ok({ code: "000000", id: "me", cohostToken: "demo", role: mod ? "moderator" : "operator", owner: !mod && s !== "helper" })),
      connect: (seat, handler) => {
        on = handler;
        setTimeout(() => {
          if (s === "ended") return on("bye", { reason: "closed" });
          on("live", { up: true }); push();
          on("mac", { online: s !== "quiet" });
          on("cohosts", { cohosts: [{ id: "me", name: seat.owner ? "Ada" : "Lee", role: seat.role, owner: seat.owner, signedIn: true }, { id: "p", name: "Priya", role: "operator", connected: true, signedIn: true }, { id: "s", name: "Sam", role: "moderator", connected: true, signedIn: false }] });
          on("preview", { n: 1, pic: "recording" });
          if (s === "reconnecting") on("live", { up: false });
        }, 30);
        return { close() {} };
      },
      picture: () => PICTURE,
      leave: () => ok(),
      records: (seat, after) => ok({ records: after !== "0" ? [] : (rolling ? [{ kind: "note", id: "n1", seq: 1, by: { name: "Priya" }, text: "Good example of the new flow here.", at: now() - 60000, take: 640 }] : []).concat(seat.owner ? [] : [
        { kind: "message", id: "m1", seq: 2, from: { id: "host", name: "Ada" }, to: "me", text: "Can you watch the door?", at: now() - 90000 },
        { kind: "message", id: "m2", seq: 3, from: { id: "me", name: "Lee" }, to: "host", text: "Yes, I have it.", at: now() - 80000 },
        { kind: "message", id: "m3", seq: 4, from: { id: "p", name: "Priya" }, to: "me", text: "Who takes the questions?", at: now() - 70000 }]), last: "4" }),
      note: (seat, body, id) => ok({ record: { kind: "note", id: id || "n" + ++noteSeq, seq: ++noteSeq, by: { id: "me", name: "Ada" }, text: body.text || "", deleted: body.deleted === true, at: now(), take: 724 } }),
      question: () => ok(),
      message: (seat, body) => ok({ record: { kind: "message", id: "m" + ++noteSeq, seq: noteSeq, from: { id: "me", name: "Lee" }, to: body.to, text: body.text, at: now() } }),
      action: (seat, body) => {
        if (demo.press) return ok();   // nothing answers: the button stays waiting
        setTimeout(() => on("ack", { id: body.id, received: true }), 250);
        setTimeout(() => {
          const t = body.type;
          if (t === "record") st = Object.assign({}, st, { recording: true });
          if (t === "stopRecording") st = Object.assign({}, st, { recording: false, paused: false });
          if (t === "setPaused") st = Object.assign({}, st, { paused: body.on });
          if (t === "setCamera") st = Object.assign({}, st, { cameras: st.cameras.map((c) => Object.assign({}, c, { on: c.id === body.cameraId ? body.on : false })) });
          if (t === "pickMic") st = Object.assign({}, st, { micSelection: body.micId });
          if (t === "allowKnock" || t === "declineKnock") st = Object.assign({}, st, { presenter: Object.assign({}, st.presenter, { knock: null }) });
          if (t === "pickSlide") st = Object.assign({}, st, { slideCards: st.slideCards.map((c) => Object.assign({}, c, { onAir: c.id === body.slideId })) });
          if (t === "stopPresenting") st = Object.assign({}, st, { slideCards: st.slideCards.map((c) => Object.assign({}, c, { onAir: false })) });
          if (t === "removePresenter") st = Object.assign({}, st, { slideCards: st.slideCards.filter((c) => c.slot !== body.slot) });
          if (t === "stopSecondCamera") st = Object.assign({}, st, { people: st.people.filter((p) => p.device !== "camera") });
          if (t === "lowerHand") st = Object.assign({}, st, { people: st.people.map((p) => { if (p.id !== body.personId) return p; const q = Object.assign({}, p); delete q.hand; delete q.lowerHand; return q; }) });
          if (t === "setAudienceReactions") st = Object.assign({}, st, { audienceReactions: body.on });
          if (t === "setRecordingReactions") st = Object.assign({}, st, { recordingReactions: body.on });
          if (t === "setShownReactions") st = Object.assign({}, st, { shownReactions: Object.assign({}, st.shownReactions, { list: body.list, everything: body.everything }) });
          if (t === "setRoomMic") st = Object.assign({}, st, { micOn: body.on });
          if (t === "shareStart" || t === "shareStop") st = Object.assign({}, st, { share: Object.assign({}, st.share, { on: t === "shareStart" }), can: all.filter((x) => x !== (t === "shareStart" ? "shareStart" : "shareStop")) });
          if (t === "chatSend") st = Object.assign({}, st, { chat: st.chat.concat({ id: body.id, name: "You", text: body.text, at: now(), mine: true }) });
          if (t === "setRoomLayout") st = Object.assign({}, st, { layout: body.layout });
          if (t === "roomDisplay") st = Object.assign({}, st, { displays: st.displays.map((d) => { const c = CHOICES.find((x) => x.id === body.choice); return d.id === body.displayId && c ? Object.assign({}, d, { show: { kind: c.kind, layout: c.id, title: c.title, tiles: c.tiles } }) : d; }) });
          if (t === "roomShare") st = Object.assign({}, st, { shares: st.shares.map((x) => Object.assign({}, x, { on: x.id === body.targetId })), can: all.filter((x) => x !== "shareStart") });
          if (t === "shareStop" && st.shares) st = Object.assign({}, st, { shares: st.shares.map((x) => Object.assign({}, x, { on: false })) });
          if (t === "roomCountdown") st = Object.assign({}, st, { countdown: Object.assign({}, st.countdown, { seconds: body.seconds }) });
          if (t === "roomMicPick") st = Object.assign({}, st, { micSelection: body.micId });
          if (t === "shareAnswer") st = Object.assign({}, st, { ask: null, recording: body.choice === "start" || body.choice === "recordWithout" });
          push(); on("ack", { id: body.id, ok: true, seq: rev });
        }, 500);
        return ok();
      },
    });
  };
})(window);
