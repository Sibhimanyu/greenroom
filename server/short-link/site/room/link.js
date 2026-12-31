// The direct connection to the host's Mac: the try, the offer and its answer, the three tracks a guest sends (voice,
// camera, screen) and the channel words go by. A connection that drops is made again, or given up.
"use strict";
(function (root) {
  // `signal` goes by the service until the channel is open. `on`: message(m), track(t), connected(wasDown), down(),
  // lost(). `joined()` and `over()` say whether a drop still matters.
  root.RoomLink = { make({ rules: R, signal, joined, over, on }) {
    let pc = null, channel = null, held = [], voice = null, camera = null, screen = null;
    let downSince = 0, restarted = false, filing = null;

    const connected = () => !!pc && (pc.iceConnectionState === "connected" || pc.iceConnectionState === "completed");

    function tell(words) {
      if (!channel || channel.readyState !== "open") return false;
      channel.send(JSON.stringify(words));
      return true;
    }

    async function offer(restart) {
      const mine = pc;                  // let go meanwhile: nothing more is said for it
      const made = await mine.createOffer(restart ? { iceRestart: true } : undefined);
      await mine.setLocalDescription(made);
      if (mine !== pc) return;
      if (channel && channel.readyState === "open" && !restart) channel.send(JSON.stringify({ type: "offer", sdp: made.sdp }));
      else await signal("offer", { sdp: made.sdp });
    }

    // True when the Mac can be reached directly. `sent()` is called once the offer is on its way.
    function probe(sent) {
      return new Promise((resolve) => {
        pc = new RTCPeerConnection({ iceServers: [] });   // this network only: no help from outside to get through
        channel = pc.createDataChannel("room");
        const late = setTimeout(() => resolve(false), R.PROBE_MS);
        channel.onopen = () => { clearTimeout(late); tell({ type: "hello", private: true }); tell({ type: "hello", asks: true }); tell({ type: "hello", files: true }); if (on.opened) on.opened(); resolve(true); };
        channel.onmessage = (e) => { let m; try { m = JSON.parse(e.data); } catch (_) { return; } on.message(m); };
        pc.onicecandidate = (e) => { if (e.candidate) signal("ice", e.candidate.toJSON()); };
        pc.ontrack = (e) => on.track(e.track);
        pc.oniceconnectionstatechange = watch;
        offer(false).catch(() => {});   // left meanwhile: a closed connection refuses
        sent();
      });
    }

    // Let in. In this order: the Mac reads voice, camera and screen by it. One with nothing to send still has its place.
    async function seat(audio, video) {
      voice = pc.addTransceiver(audio || "audio", { direction: "sendrecv" });
      camera = pc.addTransceiver(video || "video", { direction: "sendrecv" });
      screen = pc.addTransceiver("video", { direction: "sendonly" });
      await offer(false);
    }

    async function answer(sdp) {
      // The same answer can come twice, by the channel and by the service.
      if (!pc || pc.signalingState !== "have-local-offer") return;
      await pc.setRemoteDescription({ type: "answer", sdp });
      for (const c of held) await pc.addIceCandidate(c).catch(() => {});
      held = [];
    }
    // An address that comes before the answer waits for it.
    async function ice(data) {
      if (pc.remoteDescription) await pc.addIceCandidate(data).catch(() => {});
      else held.push(data);
    }

    function watch() {
      const state = pc.iceConnectionState;
      if (state === "connected" || state === "completed") {
        on.connected(!!downSince);
        downSince = 0; restarted = false;
        return;
      }
      if (!joined() || over() || downSince || (state !== "disconnected" && state !== "failed")) return;
      downSince = Date.now();
      on.down();
      const tick = () => {
        if (!downSince || over()) return;
        const next = R.recovery(Date.now() - downSince, restarted);
        if (next === "giveUp") return on.lost();
        if (next === "restart") { restarted = true; offer(true).catch(() => {}); }
        setTimeout(tick, 1000);
      };
      tick();
    }

    return {
      probe, seat, answer, ice, tell, connected,
      open: () => !!channel && channel.readyState === "open",
      seated: () => !!voice,
      // The channel pictures and videos go by, made only once the Mac has said it takes them.
      files() { return pc && this.open() ? filing || (filing = pc.createDataChannel("files")) : null; },
      // What you have on goes on its way.
      send(audio, video) {
        if (voice.sender.track !== audio) voice.sender.replaceTrack(audio).catch(() => {});
        if (camera.sender.track !== video) camera.sender.replaceTrack(video).catch(() => {});
      },
      setScreen: async (track) => { if (screen) await screen.sender.replaceTrack(track); },
      close() { if (pc) pc.close(); },
      // Another try starts with nothing of this one.
      drop() { pc = null; channel = null; filing = null; voice = null; camera = null; screen = null; held = []; downSince = 0; restarted = false; },
    };
  } };
})(window);
