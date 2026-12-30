// Yourself before joining: your picture, the level of your voice, which camera and microphone, and why one did not come.
// The devices themselves are media.js's; this draws them.
"use strict";
(function (root) {
  // `inRoom()`: joined or gone, so no meter is wanted. `changed()`: what is on has to go to the room.
  root.RoomPreview = { make({ document, rules: R, media: M, inRoom, changed }) {
    const $ = (id) => document.getElementById(id);
    let meter = null, seen = "";

    function meterFor(track) {
      if (meter && meter.track === track) return;
      if (meter) { cancelAnimationFrame(meter.frame); meter.context.close().catch(() => {}); meter = null; }
      const Context = window.AudioContext || window.webkitAudioContext;
      if (!track || !Context) return;
      const context = new Context(), analyser = context.createAnalyser();
      analyser.fftSize = 512;
      context.createMediaStreamSource(new MediaStream([track])).connect(analyser);
      const samples = new Uint8Array(analyser.fftSize);
      meter = { track, context, frame: 0 };
      const mine = meter;
      let last = 0;
      const draw = (at) => {
        if (meter !== mine) return;
        mine.frame = requestAnimationFrame(draw);
        if (at - last < 80) return;
        last = at;
        analyser.getByteTimeDomainData(samples);
        let sum = 0;
        for (const v of samples) sum += (v - 128) * (v - 128);
        const level = Math.min(100, Math.round(Math.sqrt(sum / samples.length) * 3));
        $("level").style.width = level + "%";
        $("meter").setAttribute("aria-valuenow", String(level));
      };
      mine.frame = requestAnimationFrame(draw);
    }

    function devices() {
      const mic = !!M.audio && M.want.audio, cam = !!M.video;
      $("preMic").setAttribute("aria-pressed", String(mic)); $("preMic").lastElementChild.textContent = mic ? "Microphone on" : "Microphone off";
      $("preCam").setAttribute("aria-pressed", String(cam)); $("preCam").lastElementChild.textContent = cam ? "Camera on" : "Camera off";
      $("mirror").hidden = !cam; $("photo").hidden = cam;
      if (cam && (!$("mirror").srcObject || $("mirror").srcObject.getVideoTracks()[0] !== M.video)) $("mirror").srcObject = new MediaStream([M.video]);
      if (!cam) $("mirror").srcObject = null;
      const starting = M.want.video && !M.video && !M.trouble.video;
      $("selfSays").hidden = cam;
      $("selfSays").textContent = starting ? "Allow your camera to see yourself" : "Your camera is off";
      $("meter").hidden = !mic;
      meterFor(inRoom() || !mic ? null : M.audio);
      // Refused for the same reason: said once.
      const both = M.trouble.video && M.trouble.video.replace("camera", "microphone") === M.trouble.audio;
      const camSays = both ? M.trouble.video.replace("camera", "camera and microphone") : M.trouble.video;
      $("camTrouble").textContent = camSays; $("camTrouble").hidden = !camSays;
      $("micTrouble").textContent = both ? "" : M.trouble.audio; $("micTrouble").hidden = both || !M.trouble.audio;
      $("trouble").hidden = !M.trouble.video && !M.trouble.audio;
      $("phoneNote").hidden = !R.isPhone(navigator) || mic;
      const ids = [M.audio && M.audio.id, M.video && M.video.id].join();
      if (ids !== seen) { seen = ids; pickers(); }
      changed();
    }
    // What each picker offers, in our own menu.
    const offered = { cams: null, mics: null };
    async function pickers() {
      const all = await M.list();
      for (const [kind, id, label, word, track] of [["videoinput", "cams", "camPick", "Camera", M.video], ["audioinput", "mics", "micPick", "Microphone", M.audio]]) {
        const some = all.filter((d) => d.kind === kind && d.deviceId).map((d, i) => ({ id: d.deviceId, name: d.label || word + " " + (i + 1), face: false }));
        $(label).hidden = !track || some.length < 2;
        const on = track && track.getSettings().deviceId;
        const now = some.find((d) => d.id === on) || some[0];
        $(id).textContent = now ? now.name : "";
        offered[id] = { some, now: now && now.id };
      }
    }
    function pick(id, label, kind) {
      const o = offered[id];
      if (o && window.GrMenu) window.GrMenu.open({ anchor: $(id), label, items: o.some.map((d) => ({ ...d, chosen: d.id === o.now })), onPick: (device) => M.pick(kind, device) });
    }

    M.changed = devices;
    $("preMic").addEventListener("click", () => M.set("audio", !(M.audio && M.want.audio)));
    $("preCam").addEventListener("click", () => M.set("video", !M.video));
    $("cams").addEventListener("click", () => pick("cams", "Camera", "video"));
    $("mics").addEventListener("click", () => pick("mics", "Microphone", "audio"));
    $("retry").addEventListener("click", () => M.retry());
    // A meter made without a touch may be asleep.
    document.addEventListener("pointerdown", () => { if (meter && meter.context.state === "suspended") meter.context.resume(); });

    return { meterOff: () => meterFor(null) };
  } };
})(window);
