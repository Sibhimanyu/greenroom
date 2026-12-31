// "Hide my screen" (plans/rooms/briefs/day-29-hide-screen.md): the card that goes out in the picture's place. White, the logo in the
// middle, drawn here from nothing: no frame of the screen is ever on this canvas. Its own captured track, so it needs nothing a
// browser may lack; null where even that is missing (the screen's track is then only switched off, and is black).
"use strict";
(function (root) {
  const LOGO = "/logo.svg", BEAT_MS = 200;
  function create(doc) {
    let timer = 0, track = null;
    const logo = root.Image ? new root.Image() : null;
    if (logo) logo.src = LOGO;
    function stop() {
      clearInterval(timer); timer = 0;
      if (track) { try { track.stop(); } catch (_) {} track = null; }
    }
    // `like`: the screen's track, for its size only.
    function card(like) {
      if (track) return track;
      try {
        const s = like && like.getSettings ? like.getSettings() : {}, k = Math.min(1, 1920 / (s.width || 1920), 1080 / (s.height || 1080));
        const c = doc.createElement("canvas");
        c.width = Math.round((s.width || 1920) * k / 2) * 2; c.height = Math.round((s.height || 1080) * k / 2) * 2;
        const x = c.getContext("2d", { alpha: false });
        const draw = () => {
          x.fillStyle = "#fff"; x.fillRect(0, 0, c.width, c.height);
          if (logo && logo.complete && logo.naturalWidth) { const w = c.width * 0.28, h = w * logo.naturalHeight / logo.naturalWidth; x.drawImage(logo, (c.width - w) / 2, (c.height - h) / 2, w, h); }
        };
        draw();
        track = c.captureStream(5).getVideoTracks()[0];
        // a canvas sends a frame when it is drawn on: the same card again, so the picture is never taken for a stuck one
        timer = setInterval(draw, BEAT_MS);
      } catch (_) { stop(); }
      return track;
    }
    return { card, stop };
  }
  root.GreenroomHide = { create };
})(window);
