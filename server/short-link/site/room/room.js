// One link for a room: the page. It tries a direct connection to the host's Mac first, with no camera and no
// microphone in it. Connected: it knocks, and once let in sends what the guest has on and shows the room's picture.
// Not connected: it goes to the room's meeting link. The decisions and the words are in rules.js, the guest's own
// camera and microphone in media.js. Everything another person wrote is put on the page as text, never as HTML.
"use strict";
(function () {
  const R = window.RoomRules, M = window.RoomMedia, $ = (id) => document.getElementById(id);
  const id = R.roomId(location.hash);
  // Where this visit stands (flow.js): every late answer is held against it.
  const flow = window.RoomFlow.make();
  let closedSince = 0, retry = 0;
  let was = "";   // the ticket of a visit whose connection was lost: shown on the next knock, to be let straight in
  let checking = false;
  let roomName = "", muteNote = 0, hostName = "", asking = "";

  // ---- what the page is showing before and after the room ----

  const first = () => R.first(roomName, hostName);
  // A phone that scanned the code on the Mac has a page of its own (phone.js); for anyone else it does nothing.
  const phone = window.RoomPhone.make({ document, window, navigator, rules: R, media: M,
    openChat: () => { if (panel.showing() !== "chat") $("chatButton").click(); }, hash: location.hash, goTo: (url) => location.assign(url) });
  const chat = window.RoomChat.make({ document, rules: R, tell: (words) => link.tell(words), first, isOpen: () => panel.showing() === "chat",
    arrived: phone.arrived, alone: phone.on });
  const panel = window.RoomPanel.make({ document, rules: R, chatOpened: chat.opened });
  const preview = window.RoomPreview.make({ document, rules: R, media: M, inRoom: () => flow.joined || flow.over, changed: publish });
  const { show, inRoom, headphones } = window.RoomGate.make({ document, rules: R, roomName: () => roomName, first, phone: phone.on,
    preparing: () => M.start(), outside: panel.close, within: panel.entered });
  const files = window.RoomFiles.make({ document, window, rules: R, files: window.RoomFileRules, wire: window.RoomFileWire, chat,
    link: { files: () => link.files() }, first });
  chat.attach(files);
  const desk = window.RoomDesk.make({ rules: R, room: id, ticket: () => flow.ticket, attempt: () => flow.visit, over: () => flow.over });
  const { call, signal } = desk;
  const link = window.RoomLink.make({ rules: R, signal, joined: () => flow.joined, over: () => flow.over, on: {
    message,
    track(track) {
      if (phone.on) return;           // the second camera is sent silence and no picture
      const v = $("picture");
      if (!v.srcObject) v.srcObject = new MediaStream();
      v.srcObject.addTrack(track);
      hear();
    },
    connected(wasDown) { chat.connected(); if (wasDown && flow.joined) banner("You\u2019re back.", 3000); },
    down() { banner("Connection lost. Getting you back\u2026"); },
    lost() { end("lost"); },
  } });

  let looking = 0, looks = 0;
  async function look() {
    clearTimeout(looking);
    // Only the newest look counts, and only while there is no try to get in: an older answer changes nothing.
    const mine = ++looks, stale = () => mine !== looks || flow.state !== "form";
    if (!id) return show("incomplete");
    if (flow.state !== "form") return;
    try {
      const room = await call("GET", "");
      if (stale()) return;
      roomName = room.open && room.title ? String(room.title) : roomName;
      keeping(room.open && room.keeps === true);
      show(room.open ? "open" : "closed");
      if (room.open && phone.on) return beTheCamera(stale);
    } catch (e) {
      if (stale()) return;
      if (e.status === 404) { M.stop(); return show("gone"); }
      show("offline");
      phone.lost();
    }
    // Asked again either way, so a room that opens or shuts is seen.
    looking = setTimeout(look, R.CLOSED_POLL_MS);
  }

  // The second camera has nothing to fill in: once the browser gives the camera, it goes.
  async function beTheCamera(stale) {
    const has = await phone.camera();
    if (stale()) return;
    if (has) return enterDoor(phone.name);
    const why = R.cameraNeeded(M.trouble.video);
    M.stop();
    show("noCamera", why || undefined);
  }

  const read = desk.listen({
    take,
    async heard(open) {
      closedSince = open || link.connected() ? 0 : (closedSince || Date.now());
      if (R.hostGone(closedSince, Date.now(), link.connected())) end("hostGone");
      if (flow.away) await toTheCall("moving");
    },
    // The desk forgot us. With the connection up that changes nothing.
    refused(status) {
      // Waiting, and the desk has forgotten this page: it stopped asking for too long (a locked phone).
      if (status === 403 && flow.waiting) return void waitedTooLong();
      if (R.thrownOut(status, link.connected())) void forgotten(status);
    },
    pace: () => (link.open() ? R.SLOW_POLL_MS : flow.away ? R.AWAY_POLL_MS : R.POLL_MS),
  });

  // "Ask again" only while the room is still open; no answer and the next refusal asks again.
  async function waitedTooLong() {
    if (checking) return;
    checking = true;
    const mine = flow.visit;
    try {
      const room = await call("GET", "", null, false, "");
      if (flow.is(mine)) end(room.open ? "expired" : "away");
    } catch (e) {
      if (flow.is(mine) && e.status === 404) end("gone");
    } finally { checking = false; }
  }

  // The service no longer knows this page and no goodbye came (a phone that slept, a restart): never "closed", only what
  // can be seen now.
  async function forgotten(status) {
    if (status === 404) return end("gone");
    if (checking) return;
    checking = true;
    const mine = flow.visit;
    try {
      const room = await call("GET", "", null, false, "");
      if (flow.is(mine)) end(room.open ? "lost" : "away");
    } catch (e) {
      if (flow.is(mine)) end(e.status === 404 ? "gone" : "lost");
    } finally { checking = false; }
  }

  // Leaves this page for the call: camera, voice and the connection stop first, so there are never two of one person.
  function goToCall(url, state) {
    leave();
    inRoom(false);
    $("open").href = url;
    show(state);
    setTimeout(() => location.assign(url), 1500);
  }
  const meetingURL = async () => R.safeURL((await call("GET", "/meeting").catch(() => ({}))).url);
  // The call, once it is on. An address that comes after the visit it was asked for moves nothing.
  async function toTheCall(state) {
    if (phone.on) return false;       // beside the Mac: never sent to the call
    const mine = flow.visit, url = await meetingURL();
    if (!flow.is(mine)) return true;
    if (url) goToCall(url, state);
    return !!url;
  }
  async function moveToCall(url) {
    if (flow.over || phone.on) return;
    const mine = flow.visit, to = R.safeURL(url) || (await meetingURL());
    if (to && flow.is(mine)) goToCall(to, "moving");
  }

  async function take(type, data) {
    if (flow.over) return;
    if (type === "answer") await link.answer(data.sdp);
    else if (type === "ice") { if (!flow.away) await link.ice(data); }
    // Not waited for: the poll goes on meanwhile.
    else if (type === "allowed") { const mine = flow.visit; enter().catch(() => { if (flow.is(mine)) end("failed"); }); }
    else if (type === "move") await moveToCall(data && data.url);
    else if (type === "nocall") show("nocall");
    else if (type === "removed") end("removed");
    else if (type === "rescan" && phone.on) rescan();
    else if (type === "busy") busy();
    // The Mac lost us. Not in yet: asked for again by itself.
    else if (type === "lost") { if (flow.joined) end("lost"); else busy(); }
    else if (type === "full") { if (!(await toTheCall("toCall"))) end("full"); }
    else if (type === "declined") end("declined");
    else if (type === "bye") end("ended");
  }

  // A phone may refuse to make sound until the page is touched.
  function hear() {
    const v = $("picture");
    const playing = v.play();
    if (playing) playing.then(() => { $("sound").hidden = true; }, (e) => { if (e && e.name === "NotAllowedError") $("sound").hidden = false; });
  }

  // The code was used or is too old: said, and the key this page brought is dropped. In the room it is how the service
  // hears that the camera was stopped, so the Mac's own word for that is given a moment to come first.
  function rescan() {
    const mine = flow.visit;
    const over = () => { if (flow.is(mine)) { phone.forget(); end("rescan"); } };
    if (flow.joined) setTimeout(over, 1500); else over();
  }

  async function message(m) {
    if (!m || flow.over) return;
    if (m.type === "answer") await take("answer", m);
    else if (m.type === "chat") chat.line(m.host === true ? "Host" : m.name, m.text, m.at, m.reply, false);
    // From the host to you alone. A kind of its own: a page that doesn't know it shows nothing.
    else if (m.type === "private") chat.line((phone.on && first()) || "Host", m.text, m.at, m.reply, false, true);
    // Your own Mac, on your own phone: done at once, with no card. With no microphone it is told the truth.
    else if (m.type === "mic" && phone.on) { if (M.audio) M.set("audio", m.on === true); else publish(); }
    else if (m.type === "camera" && phone.on) phone.keep(m.key);
    else if (m.type === "rescan" && phone.on) rescan();
    else if (m.type === "room") { host(m.host); files.offer(m.files === true); $("recording").hidden = m.recording !== true; keeping(m.keeps === true); if (phone.on) return; const asked = !!R.code(asking); asking = m.questions; if (asked && !R.code(asking) && flow.joined) banner("Questions are off now.", 5000); if (panel.questions(m.questions) && flow.joined) banner(R.named("The host is taking questions.", first()), 5000); }
    // Said to someone still waiting to be let in, who is told nothing else.
    else if (m.type === "keeps") keeping(m.on === true);
    // Said on the channel too, so nobody waits for the next look at the service.
    else if (m.type === "allowed") await take("allowed");
    else if (m.type === "declined") end("declined");
    // Whether the room shows the screen you share.
    else if (m.type === "screen") shownByHost(m.shown === true);
    else if (m.type === "stopshare") { if (shared) { await stopShare(); banner(R.named("The host stopped your screen.", first()), 8000); } }
    else if (m.type === "muted") { M.set("audio", false); unask("audio"); banner(R.named("The host muted you. Press Mic to speak.", first()), 8000); }
    else if (m.type === "stopvideo") { M.set("video", false); unask("video"); banner(R.named("The host turned your camera off. Press Camera to turn it on.", first()), 8000); }
    // Only a card: nothing of yours comes on until you press.
    else if (m.type === "ask") { const kind = R.asked(m.what); if (kind && flow.joined && !isOn(kind) && M.has(kind)) { asks[kind] = true; card(); } }
    else if (m.type === "full") await take("full");
    else if (m.type === "move") await moveToCall(m.url);
    else if (m.type === "bye") {
      if (phone.on && m.stopped === true) { phone.forget(); return end("stopped"); }
      end(m.removed ? "removed" : m.newLink ? "newLink" : "ended");
    }
  }

  // ---- the host's asks: a small card, one at a time ----

  const asks = { audio: false, video: false };
  const isOn = (kind) => (kind === "audio" ? !!(M.audio && M.audio.enabled && M.want.audio) : !!M.video);
  const wanted = () => (asks.audio ? "audio" : asks.video ? "video" : "");
  function card() {
    const kind = wanted();
    $("ask-card").hidden = !kind;
    if (!kind) return;
    const words = R.ASKS[kind];
    $("askWords").textContent = R.named(words.title, first());
    $("askYes").textContent = words.yes;
  }
  function unask(kind) { if (asks[kind]) { asks[kind] = false; card(); } }
  function answerAsk(yes) {
    const kind = wanted();
    if (!kind) return;
    unask(kind);
    if (yes) press(kind, true);
  }

  // The room keeps its last minutes. While it records, "Recording" says it.
  function keeping(on) {
    $("keepsBefore").hidden = !on;
    $("keeps").hidden = !on || !$("recording").hidden;
  }

  function host(name) {
    hostName = R.name(name) || "";
    headphones();
    chat.hostNamed(hostName);
  }

  function banner(text, ms) {
    clearTimeout(muteNote);
    $("banner").textContent = text || "";
    $("banner").hidden = !text;
    if (text && ms) muteNote = setTimeout(() => banner(""), ms);
  }

  // ---- joining ----

  async function join(event) {
    event.preventDefault();
    const name = R.name($("name").value);
    if (!name) return $("name").focus();
    try { localStorage.setItem("gr.name", name); } catch (_) {}
    clearTimeout(looking);
    await enterDoor(name);
  }

  async function enterDoor(name) {
    if (!flow.go("try")) return;        // no more looking from here on
    const mine = flow.visit, stale = () => !flow.is(mine);
    show("trying", phone.on ? undefined : "One moment, " + name + ".");
    try {
      // A call is on: no direct way to try. The host lets them in, and then they have its address.
      const room = await call("GET", "");
      if (stale()) return;
      const given = (await call("POST", "/probe", { device: deviceId() })).ticket;
      // Stopped meanwhile: it goes back, and is never this page's ticket.
      if (stale()) return void signal("bye", undefined, given);
      flow.ticket = given;
      // A phone beside the Mac goes straight to it, call or no call.
      const byCall = !!room.call && !phone.on;
      if (byCall) flow.go("byCall");
      else {
        const through = await link.probe(read);
        if (stale()) return;
        if (!through && phone.on) { end("noWifi"); return phone.lost(); }
        if (!through) { flow.go("byCall"); link.close(); }
      }
      await call("POST", "/knock", phone.on ? { name, here: phone.code, again: phone.again(), was: was || undefined }
        : { name, away: flow.away, was: was || undefined });
      if (stale()) return;
      was = "";
      if (byCall) read();
      const away = flow.away;
      if (flow.go("asked")) show(byCall ? "waitingCall" : away ? "waitingAway" : "waiting");
    } catch (e) {
      if (stale()) return;
      // Too many at once: said, and tried again. Only the host's Mac says the room is full.
      if (e.status === 429) return busy();
      if (e.status === 404) return end("ended");
      if (e.status === 403 && /turned away/.test(e.message)) return end("turnedAway");
      end("failed");
    }
  }

  function busy() {
    const held = flow.ticket;
    const name = whoAmI();
    if (!flow.go("busy")) return;
    desk.restart(); clearTimeout(retry);
    link.close();
    if (held) signal("bye", undefined, held);
    link.drop(); closedSince = 0;
    show("busy");
    retry = setTimeout(() => enterDoor(name), R.BUSY_MS * (1 + Math.random() / 2));
  }

  const whoAmI = () => (phone.on ? phone.name : R.name($("name").value));

  // This browser's own random name, so someone the host has turned away twice is not let ask again.
  function deviceId() {
    let mine = "";
    try { mine = localStorage.getItem("gr.device") || ""; } catch (_) {}
    if (/^[a-f0-9]{32}$/.test(mine)) return mine;
    mine = Array.from(crypto.getRandomValues(new Uint8Array(16)), (b) => b.toString(16).padStart(2, "0")).join("");
    try { localStorage.setItem("gr.device", mine); } catch (_) {}
    return mine;
  }

  async function enter() {
    if (!flow.go("allowed")) return;
    const mine = flow.visit;
    await link.seat(M.audio, M.video);
    if (!flow.is(mine)) return;         // left, or another try, while the line was being made
    flow.go("seated");
    preview.meterOff();
    inRoom(true);
    $("share").hidden = phone.on || !R.canShare(navigator);
    phone.entered();
    publish();
  }

  // Refused: how to allow it is said once Mic or Camera is pressed.
  let allowHow = false;
  function press(kind, on) {
    if (M.trouble[kind]) allowHow = true;
    M.set(kind, on);   // it publishes, once the device is on or off
  }
  // What you have on goes to the room, and the room is told.
  function publish() {
    const mic = !!(M.audio && M.audio.enabled && M.want.audio), cam = !!M.video;
    $("mic").setAttribute("aria-pressed", String(!mic)); $("mic").setAttribute("aria-label", mic ? "Microphone on. Mute" : "Microphone off. Unmute");
    $("cam").setAttribute("aria-pressed", String(!cam)); $("cam").setAttribute("aria-label", cam ? "Camera on. Turn it off" : "Camera off. Turn it on");
    $("mic").title = mic ? "Mute" : "Unmute"; $("cam").title = cam ? "Turn camera off" : "Turn camera on";
    if (!M.trouble.audio && !M.trouble.video) allowHow = false;
    const trouble = R.roomTrouble(M.trouble.audio, M.trouble.video, allowHow);
    $("roomTrouble").textContent = trouble;
    $("roomTrouble").hidden = !trouble || !flow.joined;
    // Turned on by your own button, or no longer there to turn on: the ask is done with.
    for (const kind of ["audio", "video"]) if (asks[kind] && (isOn(kind) || !M.has(kind))) unask(kind);
    phone.publish();
    if (!link.seated() || flow.over) return;
    link.send(M.audio, M.video);
    link.tell({ type: "media", mic, camera: cam, hasMic: M.has("audio"), hasCamera: M.has("video") });
  }

  // ---- screen ----

  // The screen picked is held here from the moment it is picked, so leaving stops it whatever is still being done with it.
  let shared = null, picking = -1;      // the visit whose picker is up
  async function share() {
    if (shared) return stopShare();
    const mine = flow.visit;
    if (picking === mine) return;      // one picker at a time, never two captures
    let track = null;
    picking = mine;
    try {
      const media = await navigator.mediaDevices.getDisplayMedia({ video: { frameRate: 30 }, audio: false });
      track = media.getVideoTracks()[0];
      if (!flow.is(mine)) return track.stop();
      shared = track;
      track.onended = stopShare;
      sharing(true);
      await link.setScreen(track);
      if (shared === track) link.tell({ type: "screen", on: true });
    } catch (_) {                       // cancelled, or it could not be sent
      if (track) track.stop();
      if (shared === track) { shared = null; sharing(false); }
    } finally { if (picking === mine) picking = -1; }
  }
  async function stopShare() {
    if (shared) shared.stop();
    shared = null;
    sharing(false);
    link.tell({ type: "screen", on: false });
    await link.setScreen(null).catch(() => {});
  }
  // Never "You're sharing" until the host's Mac says it is seen.
  function shownByHost(shown) {
    $("sharing").textContent = shown ? "You\u2019re sharing your screen." : R.named("Waiting for the host to show your screen.", first());
  }
  function sharing(on) {
    shownByHost(false);
    $("share").setAttribute("aria-pressed", String(on));
    $("share").querySelector("span").textContent = on ? "Stop sharing" : "Share";
    $("sharing").hidden = !on;
    $("share").setAttribute("aria-label", on ? "Stop sharing your screen" : "Share your screen");
    $("share").title = on ? "Stop sharing" : "Share your screen";
  }

  // ---- leaving ----

  // `cut`: the connection was lost. Nothing is said, so the desk keeps their place.
  function leave(cut) {
    flow.go("end"); desk.stop(); clearTimeout(looking); clearTimeout(retry);
    if (shared) shared.stop();
    shared = null;
    sharing(false); $("recording").hidden = true; keeping(false);
    unask("audio"); unask("video");
    if (window.GrMenu) window.GrMenu.close();
    M.stop(); preview.meterOff();
    phone.left();
    files.end();
    link.close();
    $("picture").srcObject = null; $("sound").hidden = true; banner("");
    if (flow.ticket && !cut) signal("bye");
  }
  // Back to the start without loading the page again, so nothing chosen is lost and a lost network shows no error page.
  function reset() {
    flow.go("again");
    desk.restart(); clearTimeout(looking); clearTimeout(retry);
    link.drop();
    allowHow = false; closedSince = 0;
    $("open").removeAttribute("href"); $("roomTrouble").hidden = true;
    phone.left();
    panel.close(); panel.questions(""); asking = ""; host(""); chat.clear();
  }
  // "Join again", "Ask again", "Try again": one press. A room that is shut is waited for at the form.
  let rejoining = false;
  async function rejoin() {
    if (rejoining) return;
    if (navigator.onLine === false) return void ($("status").textContent = R.OFFLINE);
    rejoining = true;
    try {
      let room = null;
      try { room = await call("GET", "", null, false, ""); }
      catch (e) {
        if (e.status === 404) { reset(); return show("gone"); }
        return void ($("status").textContent = e.status ? R.NOT_REACHED : R.OFFLINE);
      }
      reset();
      const name = whoAmI();
      // The second camera asks the browser again on its way.
      if (!room.open || !name || phone.on) return look();
      roomName = room.title ? String(room.title) : roomName;
      await enterDoor(name);
    } finally { rejoining = false; }
  }
  // "Stop waiting": the form again, as it was left.
  function stopWaiting() {
    if (was) signal("bye", undefined, was);
    was = "";
    leave();
    reset();
    show("looking");
    look();
  }

  // Never a dead end: every way out says what happens next.
  function end(state, extra) {
    if (flow.over) return;
    const cut = state === "lost";
    // A try that failed keeps the pass for the next one; every other way out gives it up.
    if (cut) was = flow.ticket;
    else if (state !== "failed") was = "";
    leave(cut);
    inRoom(false);
    show(state, extra);
    phone.ended(state, rejoin);
    if (state === "ended" || state === "hostGone" || state === "away") watchShut(state);
  }
  // The room shut, or the Mac went: "Join again" only when it can work, and the room opening again is said.
  function watchShut(state) {
    const mine = flow.visit;
    let wasShut = false;
    const stale = () => mine !== flow.visit || !flow.over;
    $("again").hidden = true;
    const ask = async () => {
      let open;
      try { open = !!(await call("GET", "", null, false, "")).open; }
      catch (e) {
        if (stale()) return;
        if (e.status === 404) return show("gone");
        // No answer says nothing about the room: what is shown stays, and it is asked again.
        looking = setTimeout(ask, R.CLOSED_POLL_MS);
        return;
      }
      if (stale()) return;
      wasShut = wasShut || !open;
      show(open && wasShut ? "reopened" : state);
      $("again").hidden = !open;
      looking = setTimeout(ask, R.CLOSED_POLL_MS);
    };
    ask();
  }

  // The picture's own shape, so its corners are the ones rounded and no bars are drawn round it.
  for (const event of ["loadedmetadata", "resize"]) $("picture").addEventListener(event, (e) => {
    const v = e.target;
    if (v.videoWidth && v.videoHeight) v.style.setProperty("--ar", String(v.videoWidth / v.videoHeight));
  });
  $("join").addEventListener("submit", join);
  $("again").addEventListener("click", rejoin);
  $("now").addEventListener("click", look);
  $("cancel").addEventListener("click", stopWaiting);
  $("mic").addEventListener("click", () => press("audio", !(M.audio && M.want.audio)));
  $("cam").addEventListener("click", () => press("video", !M.video));
  $("share").addEventListener("click", share);
  $("askYes").addEventListener("click", () => answerAsk(true));
  $("askNo").addEventListener("click", () => answerAsk(false));
  $("leave").addEventListener("click", () => end("left"));
  $("sound").addEventListener("click", hear);
  window.addEventListener("pagehide", () => { if (!flow.over) leave(); });
  window.addEventListener("pageshow", (e) => { if (e.persisted) location.reload(); });
  window.addEventListener("hashchange", () => location.reload());
  try { $("name").value = localStorage.getItem("gr.name") || ""; } catch (_) {}
  sharing(false); chat.count();
  phone.start();
  look();
})();
