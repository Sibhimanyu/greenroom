// The guest's own camera and microphone: before joining and in the room. Nothing here talks to anyone; the page reads
// `audio` and `video` and is told when they change.
"use strict";
(function (root) {
  const R = window.RoomRules;
  // A phone that scanned the code is beside the Mac whatever its browser calls itself: muted until pressed.
  const phone = R.isPhone(navigator) || !!R.scan(location.hash);
  const KEPT = "gr.room.media", room = R.roomId(location.hash);
  let kept = null;
  try { kept = sessionStorage.getItem(KEPT); } catch (_) {}
  const media = {
    audio: null, video: null,
    want: R.keptWant(kept, room, phone),
    trouble: { audio: "", video: "" },
    changed() {},
    started: false,
    listed: { audio: false, video: false },   // whether the browser lists one at all (`look`)
    cameras: 0,
    facing: "user",   // which way a phone's camera looks
  };
  const why = { audio: "", video: "" };       // the last failure's name
  const turn = { audio: 0, video: 0 };      // only the newest ask for each is kept
  const word = { audio: "microphone", video: "camera" };
  const constraints = (kind, id) => kind === "audio"
    ? { echoCancellation: true, noiseSuppression: true, ...(id ? { deviceId: { exact: id } } : {}) }
    : { width: { ideal: 1280 }, height: { ideal: 720 }, ...(id ? { deviceId: { exact: id } } : phone ? { facingMode: media.facing } : {}) };
  let closed = false;

  function drop(kind) { if (media[kind]) { media[kind].onended = null; media[kind].stop(); media[kind] = null; } }
  function keep(kind, track) {
    drop(kind);
    media[kind] = track;
    media.trouble[kind] = "";
    why[kind] = "";
    if (kind === "audio") track.enabled = media.want.audio;
    // Unplugged, or taken away in the browser's own settings.
    track.onended = () => { media[kind] = null; media.want[kind] = false; media.trouble[kind] = R.mediaProblem(word[kind], "NotFoundError", navigator.userAgent); why[kind] = "NotFoundError"; media.changed(); media.look(); };
  }
  const failed = (kind, name) => { media.trouble[kind] = R.mediaProblem(word[kind], name, navigator.userAgent); media.want[kind] = false; why[kind] = name; };

  async function get(kinds, id) {
    const devices = navigator.mediaDevices;
    if (!devices || !devices.getUserMedia) { for (const k of kinds) failed(k, "Unsupported"); return media.changed(); }
    const mine = kinds.map((k) => ++turn[k]);
    const ask = {};
    for (const k of kinds) ask[k] = constraints(k, id);
    let stream;
    try { stream = await devices.getUserMedia(ask); }
    catch (e) {
      // One of the two may be fine: asked for by itself, unless stopped or asked anew meanwhile.
      if (kinds.length > 1) { for (const [i, k] of kinds.entries()) if (!closed && turn[k] === mine[i]) await get([k]); return; }
      if (turn[kinds[0]] === mine[0]) { failed(kinds[0], e && e.name); media.changed(); }
      return;
    }
    for (const track of stream.getTracks()) {
      const i = kinds.indexOf(track.kind);
      if (closed || i < 0 || turn[track.kind] !== mine[i] || (track.kind === "video" && !media.want.video)) track.stop();
      else keep(track.kind, track);
    }
    media.changed();
    media.look();
  }

  media.has = (kind) => R.has(media[kind], media.trouble[kind], media.listed[kind]);
  // What is plugged in now. One that has appeared takes back "No camera was found".
  media.look = async () => {
    const all = await media.list();
    media.cameras = all.filter((d) => d.kind === "videoinput").length;
    for (const kind of ["audio", "video"]) {
      const there = all.some((d) => d.kind === kind + "input");
      if (there && !media.listed[kind] && why[kind] === "NotFoundError" && !media[kind]) { media.trouble[kind] = ""; why[kind] = ""; }
      media.listed[kind] = there;
    }
    media.changed();
  };
  if (navigator.mediaDevices && navigator.mediaDevices.addEventListener) navigator.mediaDevices.addEventListener("devicechange", () => media.look());

  // What it returns is done when what was asked for has come, or has not.
  media.start = () => {
    if (media.started) return media.starting;
    media.started = true; closed = false;
    // A phone's microphone is asked for too, so that turning it on later needs no second question. A camera left off is not.
    media.look();
    return (media.starting = get(media.want.video ? ["audio", "video"] : ["audio"]));
  };
  // On: asked for again if there is none. Off: the camera's light goes out; the microphone stays, silent.
  // Only what the guest chose is kept: a refused or unplugged device is not a choice.
  const keepChoice = (kind, on) => {
    try {
      const was = R.keptWant(sessionStorage.getItem(KEPT), room, phone);
      was[kind] = on;
      sessionStorage.setItem(KEPT, R.keepWant(room, was));
    } catch (_) {}
  };
  media.set = (kind, on) => {
    media.want[kind] = on;
    keepChoice(kind, on);
    if (kind === "audio" && media.audio) media.audio.enabled = on;
    else if (kind === "video" && !on) { turn.video++; drop("video"); }
    else if (on) return get([kind]);
    media.changed();
  };
  // The other camera. The first is let go of before: some phones give only one at a time.
  media.flip = async () => {
    if (!media.video) return;
    const was = media.facing;
    media.facing = was === "user" ? "environment" : "user";
    drop("video");
    await get(["video"]);
    if (media.video || closed) return;
    media.facing = was;
    media.trouble.video = ""; media.want.video = true;
    await get(["video"]);
  };
  media.pick = (kind, id) => { media.want[kind] = true; keepChoice(kind, true); return get([kind], id); };
  media.retry = () => {
    const kinds = ["audio", "video"].filter((k) => media.trouble[k]);
    let again = null;
    try { again = sessionStorage.getItem(KEPT); } catch (_) {}
    const choice = R.keptWant(again, room, phone);
    for (const k of kinds) { media.want[k] = choice[k]; media.trouble[k] = ""; }
    media.changed();
    return Promise.all(kinds.map((k) => get([k])));
  };
  media.list = async () => {
    try { return await navigator.mediaDevices.enumerateDevices(); } catch (_) { return []; }
  };
  media.stop = () => { closed = true; media.started = false; drop("audio"); drop("video"); };

  root.RoomMedia = media;
})(window);
