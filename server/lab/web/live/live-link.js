// One connection to one laptop (Lab/Agent/PROTOCOL-live.md), apart from the interface: this module knows nothing of the page. WebRTC straight
// to the laptop; the server only carries the offer and the answer. Nothing here is logged or stored. Runs in the browser (window.LiveLink); the
// pure parts run under node too.
"use strict";
(function (root) {
  const L = {};
  const ANSWER_TAG = "greenroom-lab-answer-v1";

  L.OFFER_MAX = 8000;          // what /signal takes
  L.RENEW_EVERY = 60000;       // a permit lasts two minutes
  L.NO_ANSWER = 20000;
  L.NO_ROUTE = 15000;
  L.WOBBLE = 5000;             // "disconnected" for this long: start again
  L.STALL = 3000;              // nothing from the laptop for this long: let go of everything
  L.STATS_EVERY = 2000;
  L.BUFFER_MAX = 200;
  // The sound's buffer, ms (CR50): small, a little more while its packets are lost. The sound is not held to the picture: the laptop
  // gives each line a stream of its own, and the page plays the sound in an element of its own.
  L.SOUND_BUFFER = 60;
  L.SOUND_MAX = 120;
  L.MIC_KEEP = 10000;          // the microphone stays ready this long after a talk
  L.UNREACHABLE = "This browser and the laptop can't reach each other on this network";

  L.backoff = (failures) => [1000, 2000, 4000, 8000, 15000][Math.min(4, Math.max(0, failures - 1))];

  // The receiver's buffer: 0, growing to 200 ms while frames are lost, back down after 20 quiet seconds.
  L.nextBuffer = (was, sample) => {
    if (sample.lost > 0 || sample.freezes > 0) return { target: Math.min(L.BUFFER_MAX, was.target + 50), quiet: 0 };
    const quiet = was.quiet + 1;
    if (quiet >= 10 && was.target > 0) return { target: was.target - 50, quiet: 0 };
    return { target: was.target, quiet };
  };

  L.nextSound = (was, sample) => {
    if (sample.lost > 0) return { target: L.SOUND_MAX, quiet: 0 };
    const quiet = was.quiet + 1;
    return was.target > L.SOUND_BUFFER && quiet >= 10 ? { target: L.SOUND_BUFFER, quiet: 0 } : { target: was.target, quiet };
  };
  // How late the sound is, out of getStats: {buffer, trip} in whole ms, each only when the browser says it. `was`: the sound's last counts.
  L.delayOf = (sound, pair, was) => {
    const out = {};
    if (sound && sound.jitterBufferEmittedCount > (was.count || 0)) out.buffer = Math.round((1000 * (sound.jitterBufferDelay - (was.delay || 0))) / (sound.jitterBufferEmittedCount - (was.count || 0)));
    if (pair && typeof pair.currentRoundTripTime === "number") out.trip = Math.round(1000 * pair.currentRoundTripTime);
    return out;
  };

  // The microphone, asked for once and kept ready for L.MIC_KEEP after each talk, so the next press is quick and its light does not
  // stay on all session. get() -> Promise of a track.
  L.mic = (get, { later = (fn, ms) => setTimeout(fn, ms), cancel = (t) => clearTimeout(t) } = {}) => {
    let track = null, pending = null, timer = null, turn = 0;
    const still = () => { if (timer) cancel(timer); timer = null; };
    const drop = () => { still(); turn++; pending = null; if (track) track.stop(); track = null; };
    return {
      drop,
      rest() { still(); timer = later(drop, L.MIC_KEEP); },
      take() {
        still();
        if (track && track.readyState !== "ended") return Promise.resolve(track);
        if (!pending) {
          const mine = turn;
          pending = get().then((t) => { if (mine !== turn) { t.stop(); return null; } pending = null; track = t; return t; }, (e) => { if (mine === turn) pending = null; throw e; });
        }
        return pending;
      },
    };
  };

  L.newId = (crypto) => [...(crypto || root.crypto).getRandomValues(new Uint8Array(16))].map((b) => b.toString(16).padStart(2, "0")).join("");
  L.fingerprint = (sdp) => ((/^a=fingerprint:sha-256 ([0-9A-Fa-f:]{95})\s*$/m.exec(sdp) || [])[1] || "").replace(/:/g, "").toLowerCase();

  // Few codecs keep the offer under the server's 8000 characters, and they are the only ones a laptop sends.
  L.videoCodecs = (all) => {
    const h264 = all.filter((c) => /\/h264$/i.test(c.mimeType) && /packetization-mode=1/.test(c.sdpFmtpLine || ""));
    const pick = (re) => h264.find((c) => re.test(c.sdpFmtpLine));
    const out = [pick(/profile-level-id=64/i), pick(/profile-level-id=42e0/i)].filter(Boolean);
    return (out.length ? out : h264.slice(0, 2)).concat(all.filter((c) => /\/rtx$/i.test(c.mimeType)).slice(0, 1));
  };
  L.audioCodecs = (all) => all.filter((c) => /\/opus$/i.test(c.mimeType));

  L.parse = (data) => { try { const v = JSON.parse(data); return v && typeof v === "object" ? v : null; } catch (_) { return null; } };

  // ---- the laptop's signature over its answer
  L.answerText = (session, laptop, conn, sdp) => [ANSWER_TAG, session, laptop, conn, sdp].join("\n");
  const bytes = (b64) => Uint8Array.from(atob(String(b64)), (c) => c.charCodeAt(0));
  // ECDSA signatures travel as DER (as the agent signs its other calls); WebCrypto wants r and s side by side.
  L.derToRaw = (der) => {
    const out = new Uint8Array(64);
    let i = 2 + (der[1] & 0x80 ? der[1] & 0x7f : 0);
    for (const at of [0, 32]) {
      if (der[i] !== 0x02) throw new Error("not a signature");
      const n = der[i + 1];
      let v = der.slice(i + 2, i + 2 + n);
      while (v.length > 32 && v[0] === 0) v = v.slice(1);
      if (!v.length || v.length > 32) throw new Error("not a signature");
      out.set(v, at + 32 - v.length);
      i += 2 + n;
    }
    return out;
  };
  // key: the laptop's public key, SPKI DER in base64 (P-256, the one it joined with).
  L.verifyAnswer = async (subtle, key, signature, text) => {
    try {
      const k = await subtle.importKey("spki", bytes(key), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]);
      return await subtle.verify({ name: "ECDSA", hash: "SHA-256" }, k, L.derToRaw(bytes(signature)), new TextEncoder().encode(text));
    } catch (_) { return false; }
  };

  // o: {session, laptop, key? (the laptop's public key), certificate, open (on screen), permit(fingerprint) -> {permit} | {error, status},
  //     signal(kind, conn, data) -> {status, body}, onChange(), onMessage(msg), stamp(clock) -> stamper,
  //     RTCPeerConnection?, subtle?, capabilities?(kind), MediaStream?, now?, later?(fn, ms), cancel?(t)}
  L.connect = (o) => {
    const PC = o.RTCPeerConnection || root.RTCPeerConnection;
    const Stream = o.MediaStream || root.MediaStream;
    const caps = o.capabilities || ((kind) => (root.RTCRtpReceiver && root.RTCRtpReceiver.getCapabilities ? root.RTCRtpReceiver.getCapabilities(kind).codecs : []));
    const subtle = o.subtle || (root.crypto && root.crypto.subtle);
    const now = o.now || (() => Date.now());
    const later = o.later || ((fn, ms) => setTimeout(fn, ms));
    const cancel = o.cancel || ((t) => clearTimeout(t));

    // state: connecting | on | waiting (to try again) | closed. trouble: why it is not on, kept until it is.
    const link = { state: "connecting", trouble: "", words: "", conn: "", verified: false, caps: [], commands: [], laptopState: null, screen: null, camera: null, sound: null, stalled: false, delay: {} };
    let pc = null, channels = {}, stamp = {}, senders = {}, receivers = {}, timers = {}, failures = 0, fingerprint = "", everOn = false, open = !!o.open, listen = !!o.listen;
    let sound = { target: L.SOUND_BUFFER, quiet: 0 }, heardSound = { lost: 0, count: 0, delay: 0 };
    let buffer = { target: 0, quiet: 0 }, last = { lost: 0, freezes: 0, frames: 0 }, heard = 0, answered = false, track = null, talking = false;

    const changed = () => { if (link.state !== "closed") o.onChange(link); };
    const timer = (name, fn, ms) => { if (timers[name]) cancel(timers[name]); timers[name] = later(() => { timers[name] = null; fn(); }, ms); };
    const clear = () => { for (const t of Object.values(timers)) if (t) cancel(t); timers = {}; };
    function drop() {
      clear();
      const old = pc;
      pc = null; channels = {}; senders = {}; receivers = {};
      link.screen = link.camera = link.sound = null; link.delay = {}; link.caps = []; link.commands = []; link.laptopState = null; link.stalled = false; link.verified = false;
      if (old) { try { old.close(); } catch (_) { /* gone already */ } }
    }
    function fail(trouble, words) {
      if (link.state === "closed") return;
      drop();
      failures++;
      Object.assign(link, { state: "waiting", trouble, words: words || "" });
      timer("retry", attempt, L.backoff(failures));
      changed();
    }

    // `count`: whose numbering the message takes, when it is not the channel's it goes on. The laptop drops a control.move numbered under the
    // newest it saw, so a move keeps the pointer channel's numbers also on the ordered one.
    link.send = (msg, name, count) => {
      const c = channels[name || "keys"];
      if (!c || c.readyState !== "open") return false;
      if (name === "pointer" && c.bufferedAmount > 16384) return false;
      try { c.send(JSON.stringify(stamp[count || name || "keys"](msg))); return true; } catch (_) { return false; }
    };
    const choose = () => link.send({ type: "streams", screen: true, camera: open, sound: open && listen, max: open ? 1920 : 640 });
    link.setOpen = (yes) => {
      if (open === !!yes) return;
      open = !!yes;
      if (choose() && open) link.send({ type: "keyframe", stream: "screen" });
    };
    // The laptop's sound is sent only while it is listened to (CR45).
    link.setListen = (yes) => { if (listen === !!yes) return; listen = !!yes; choose(); };
    // Said at the press, so the laptop opens its speaker and holds what comes until the server says whose turn it is (CR50).
    link.talk = (yes) => { talking = !!yes; link.send({ type: talking ? "talk.on" : "talk.off" }); };
    // The voice of this person, or null.
    link.voice = (next) => {
      track = next;
      if (senders.talk) senders.talk.replaceTrack(next).catch(() => {});
    };

    async function renew() {
      const mine = pc;
      const r = await o.permit(fingerprint);
      if (pc !== mine) return;
      if (r.permit) { link.send({ type: "permit", permit: r.permit }); return timer("renew", renew, L.RENEW_EVERY); }
      if (!r.status || r.status >= 429) return timer("renew", renew, 10000);
      fail("refused", r.error);
    }
    async function stats() {
      const mine = pc;
      if (!mine) return;
      let sample = null, audio = null, pair = null;
      try {
        (await mine.getStats()).forEach((s) => {
          if (s.type === "inbound-rtp" && s.kind === "video" && (!sample || s.framesDecoded > sample.framesDecoded)) sample = s;
          if (s.type === "inbound-rtp" && s.kind === "audio") audio = s;
          if (s.type === "candidate-pair" && s.nominated) pair = s;
        });
      } catch (_) { sample = audio = pair = null; }
      if (pc !== mine) return;
      link.delay = L.delayOf(audio, pair, heardSound);
      if (audio) {
        const lost = audio.packetsLost || 0, before = sound.target;
        sound = L.nextSound(sound, { lost: lost - heardSound.lost });
        if (sound.target !== before) setBuffer();
        heardSound = { lost, count: audio.jitterBufferEmittedCount || 0, delay: audio.jitterBufferDelay || 0 };
      }
      if (sample) {
        const lost = sample.packetsLost || 0, freezes = sample.freezeCount || 0, frames = sample.framesDecoded || 0;
        const before = buffer.target;
        buffer = L.nextBuffer(buffer, { lost: lost - last.lost, freezes: freezes - last.freezes });
        if (buffer.target !== before) setBuffer();
        if (last.frames && frames === last.frames) link.send({ type: "keyframe", stream: "screen" });
        last = { lost, freezes, frames };
      }
      const stalled = now() - heard > L.STALL;
      if (stalled !== link.stalled) { link.stalled = stalled; changed(); }
      timer("stats", stats, L.STATS_EVERY);
    }
    function setBuffer() {
      for (const [r, ms] of [[receivers.screen, buffer.target], [receivers.camera, buffer.target], [receivers.sound, sound.target]]) if (r) try { r.jitterBufferTarget = ms; } catch (_) { /* not in this browser */ }
    }

    function received(raw) {
      heard = now();
      if (link.stalled) { link.stalled = false; changed(); }
      const m = L.parse(raw);
      if (!m || typeof m.type !== "string") return;
      if (m.type === "ready") { link.caps = Array.isArray(m.caps) ? m.caps.filter((c) => typeof c === "string") : []; link.commands = Array.isArray(m.commands) ? m.commands.filter((c) => typeof c === "string") : []; changed(); }
      else if (m.type === "state") { link.laptopState = m; changed(); }
      else if (m.type === "bye") fail(m.reason === "role" || m.reason === "permit_expired" ? "lost" : "refused", "");
      else if (o.onMessage) o.onMessage(m);
    }

    function on() {
      if (!pc || pc.connectionState !== "connected" || !channels.keys || channels.keys.readyState !== "open" || link.state === "on") return;
      cancel(timers.route); cancel(timers.answer); cancel(timers.wobble);
      failures = 0; everOn = true; heard = now();
      Object.assign(link, { state: "on", trouble: "", words: "" });
      choose();
      setBuffer();
      if (talking) link.talk(true);
      if (track) link.voice(track);
      timer("renew", renew, L.RENEW_EVERY);
      timer("stats", stats, L.STATS_EVERY);
      changed();
    }

    async function attempt() {
      if (link.state === "closed") return;
      drop();
      link.state = "connecting"; link.conn = L.newId(o.crypto); answered = false; buffer = { target: 0, quiet: 0 }; last = { lost: 0, freezes: 0, frames: 0 };
      sound = { target: L.SOUND_BUFFER, quiet: 0 }; heardSound = { lost: 0, count: 0, delay: 0 };
      changed();
      try {
        // One bundle: Chrome otherwise repeats every address on all five lines, and with Wi-Fi and a VPN the offer passes OFFER_MAX.
        const mine = (pc = new PC({ certificates: [o.certificate], iceServers: [], bundlePolicy: "max-bundle" }));
        // In this order the lines are mid 0 to 3 (PROTOCOL-live.md "Media").
        const add = (kind, direction, codecs) => {
          const t = mine.addTransceiver(kind, { direction });
          const list = codecs(caps(kind));
          if (list.length && t.setCodecPreferences) try { t.setCodecPreferences(list); } catch (_) { /* the browser's own order */ }
          return t;
        };
        const screen = add("video", "recvonly", L.videoCodecs), camera = add("video", "recvonly", L.videoCodecs);
        const voice = add("audio", "recvonly", L.audioCodecs), talk = add("audio", "sendonly", L.audioCodecs);
        senders.talk = talk.sender;
        receivers = { screen: screen.receiver, camera: camera.receiver, sound: voice.receiver };
        mine.ontrack = (e) => {
          if (pc !== mine) return;
          const name = e.transceiver === screen ? "screen" : e.transceiver === camera ? "camera" : e.transceiver === voice ? "sound" : "";
          if (!name) return;
          link[name] = new Stream([e.track]);
          // A line the laptop sends nothing on stays muted: the camera picture is shown only once there is one.
          if (e.track.addEventListener) { e.track.addEventListener("unmute", changed); e.track.addEventListener("mute", changed); }
          changed();
        };
        mine.onconnectionstatechange = () => {
          if (pc !== mine) return;
          const s = mine.connectionState;
          if (s === "connected") { cancel(timers.wobble); on(); }
          else if (s === "disconnected") timer("wobble", () => fail("lost"), L.WOBBLE);
          else if (s === "failed") fail(everOn ? "lost" : "unreachable");
        };
        channels.pointer = mine.createDataChannel("pointer", { ordered: false, maxRetransmits: 0 });
        channels.keys = mine.createDataChannel("keys", { ordered: true });
        stamp = { pointer: o.stamp(), keys: o.stamp() };
        for (const c of [channels.pointer, channels.keys]) {
          c.onopen = () => { if (pc === mine) on(); };
          c.onmessage = (e) => { if (pc === mine) received(e.data); };
        }
        channels.keys.onclose = () => { if (pc === mine) fail("lost"); };

        await mine.setLocalDescription(await mine.createOffer());
        if (mine.iceGatheringState !== "complete") {
          await new Promise((done) => {
            const t = later(done, 1500);
            mine.onicegatheringstatechange = () => { if (mine.iceGatheringState === "complete") { cancel(t); done(); } };
          });
        }
        if (pc !== mine) return;
        const sdp = mine.localDescription.sdp;
        fingerprint = L.fingerprint(sdp);
        const p = await o.permit(fingerprint);
        if (pc !== mine) return;
        if (!p.permit) return fail("refused", p.error);
        const data = JSON.stringify({ v: 1, permit: p.permit, sdp });
        if (data.length > L.OFFER_MAX) return fail("refused", "This browser's connection offer is too long to send.");
        const sent = await o.signal("offer", link.conn, data);
        if (pc !== mine) return;
        if (sent.status !== 200) return fail("refused", sent.body && sent.body.error);
        timer("answer", () => fail("noanswer"), L.NO_ANSWER);
      } catch (_) { fail("broken"); }
    }

    // A message of this connection from the laptop, out of the poll.
    link.signal = async (s) => {
      if (!pc || s.conn !== link.conn) return;
      const mine = pc, m = L.parse(s.data);
      if (!m) return;
      if (s.kind === "address") { try { await mine.addIceCandidate(m); } catch (_) { /* a late or unusable address */ } return; }
      if (s.kind !== "answer" || answered) return;
      answered = true;
      cancel(timers.answer);
      if (m.refused) return fail("refused", "The laptop refused the connection.");
      if (typeof m.sdp !== "string") return fail("broken");
      // With the laptop's key in hand, an answer that it did not sign is nobody's (CR31).
      if (o.key) {
        const good = typeof m.sig === "string" && await L.verifyAnswer(subtle, o.key, m.sig, L.answerText(o.session, o.laptop, link.conn, m.sdp));
        if (pc !== mine) return;
        if (!good) return fail("refused", "The answer did not come from this laptop.");
        link.verified = true;
      }
      try { await mine.setRemoteDescription({ type: "answer", sdp: m.sdp }); } catch (_) { return fail("broken"); }
      if (pc === mine && link.state !== "on") timer("route", () => fail("unreachable"), L.NO_ROUTE);
    };

    link.connecting = () => link.state === "connecting";
    link.retry = () => { if (link.state === "closed") return; failures = 0; attempt(); };
    link.close = () => { link.state = "closed"; drop(); };
    attempt();
    return link;
  };

  // What to say while there is no picture.
  L.words = (link, name) => {
    if (!link) return { title: "Connecting to " + name, text: "" };
    if (link.trouble === "unreachable") return { title: L.UNREACHABLE, text: "The page keeps trying." };
    if (link.trouble === "noanswer") return { title: name + " has not answered", text: "Its agent may not support watching from the web yet. The page keeps trying." };
    if (link.trouble === "refused") return { title: "Couldn’t connect to " + name, text: (link.words ? link.words + " " : "") + "The page keeps trying." };
    if (link.trouble) return { title: "The connection to " + name + " was lost", text: "The page keeps trying." };
    return { title: "Connecting to " + name, text: "" };
  };

  root.LiveLink = L;
  if (typeof module !== "undefined") module.exports = L;
})(typeof window !== "undefined" ? window : globalThis);
