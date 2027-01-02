// The heatmap's picture: a frame of the screen video with the map over it, the small frames of the pages, and Save picture.
"use strict";
(function () {
  const P = window.LabPlayerRules;
  const H = {};

  // Frames of one video, one at a time, on a player of their own that is let go when idle (each open one holds a stream).
  H.frames = (url) => {
    let video = null, idle = 0, chain = Promise.resolve();
    const cache = new Map();
    const release = () => { if (!video) return; video.removeAttribute("src"); video.load(); video = null; };
    const once = (node, ok) => new Promise((done, fail) => {
      const t = setTimeout(() => end(false), 20000);
      const yes = () => end(true), no = () => end(false);
      function end(good) { clearTimeout(t); node.removeEventListener(ok, yes); node.removeEventListener("error", no); good ? done() : fail(new Error("frame")); }
      node.addEventListener(ok, yes); node.addEventListener("error", no);
    });
    async function grab(ms) {
      clearTimeout(idle);
      try {
        if (!video) {
          video = document.createElement("video"); video.muted = true; video.preload = "auto"; video.playsInline = true;
          video.src = url();
          await once(video, "loadeddata");
        }
        const at = P.clamp(ms / 1000, 0, Math.max(0, (video.duration || 0) - 0.05));
        if (Math.abs(video.currentTime - at) > 0.01) { const seeked = once(video, "seeked"); video.currentTime = at; await seeked; }
        const c = document.createElement("canvas");
        c.width = video.videoWidth; c.height = video.videoHeight;
        c.getContext("2d").drawImage(video, 0, 0);
        return c;
      } catch (e) { release(); throw e; }
      finally { idle = setTimeout(release, 4000); }
    }
    return {
      at(ms) {
        const key = Math.round(ms);
        if (!cache.has(key)) {
          const p = chain.then(() => grab(key));
          chain = p.catch(() => {});
          cache.set(key, p);
          p.catch(() => cache.delete(key));
        }
        return cache.get(key);
      },
      release() { clearTimeout(idle); release(); cache.clear(); },
    };
  };

  // The map as a small picture, one pixel a cell.
  // `tint`: a colour of its own instead of the heat ramp, so that maps drawn together can be told apart.
  function mapImage(grid, tint) {
    const c = document.createElement("canvas");
    c.width = grid.columns; c.height = grid.rows;
    const x = c.getContext("2d"), data = x.createImageData(grid.columns, grid.rows);
    grid.values.forEach((v, i) => { const rgba = tint ? [tint[0] / 255, tint[1] / 255, tint[2] / 255, Math.min(0.85, v)] : P.color(v); for (let k = 0; k < 4; k++) data.data[i * 4 + k] = Math.round(rgba[k] * 255); });
    x.putImageData(data, 0, 0);
    return c;
  }

  // The maps of `layers` ([{mode, points}]) over what is on `x`, each `scale` times its grid. -> whether anything was drawn
  function paint(x, layers, aspect, w, h, scale) {
    let any = false;
    for (const layer of layers) {
      const grid = P.grid(layer.points, aspect, P.SIGMA[layer.mode]);
      if (grid.empty) continue;
      any = true;
      const big = P.upsample(grid, scale);
      x.drawImage(mapImage(big, layers.length > 1 ? P.TINT[layer.mode] : null), 0, 0, w || big.columns, h || big.rows);
    }
    return any;
  }

  // Draws `frame` and the maps into `canvas`. opts: {caption?} (a saved picture is dimmed a little and says what it is).
  H.draw = (canvas, frame, layers, opts) => {
    const w = frame.width || 1280, h = frame.height || 720;
    canvas.width = w; canvas.height = h;
    const x = canvas.getContext("2d");
    x.drawImage(frame, 0, 0, w, h);
    if (opts && opts.caption) { x.fillStyle = "rgba(0,0,0,.28)"; x.fillRect(0, 0, w, h); }
    x.imageSmoothingEnabled = true; x.imageSmoothingQuality = "high";
    const any = paint(x, layers, w / h, w, h, 6);
    if (opts && opts.caption) {
      const size = Math.max(14, w * 0.012), band = size * 2.4;
      x.fillStyle = "rgba(14,36,22,.9)"; x.fillRect(0, h - band, w, band);
      x.fillStyle = "#fff"; x.font = "600 " + size + "px \"Mona Sans\", system-ui, sans-serif"; x.textBaseline = "middle";
      x.fillText(opts.caption, size, h - band / 2, w - size * 2);
    }
    return any;
  };

  // The maps alone, small and see-through, to lie over the video that is playing (LW12): the browser stretches it. -> whether anything is drawn
  H.map = (canvas, layers, aspect) => {
    const probe = P.upsample(P.grid([], aspect, 1), 4);
    canvas.width = probe.columns; canvas.height = probe.rows;
    return paint(canvas.getContext("2d"), layers, aspect, 0, 0, 4);
  };
  // The frame a video is showing now, or null before it has one.
  H.frameOf = (video) => {
    if (!video || video.readyState < 2 || !video.videoWidth) return null;
    const c = document.createElement("canvas");
    c.width = video.videoWidth; c.height = video.videoHeight;
    c.getContext("2d").drawImage(video, 0, 0);
    return c;
  };

  H.save = (frame, layers, caption, name) => new Promise((done) => {
    const canvas = document.createElement("canvas");
    H.draw(canvas, frame, layers, { caption });
    canvas.toBlob((blob) => {
      if (!blob) return done(false);
      const a = document.createElement("a");
      a.href = URL.createObjectURL(blob); a.download = name;
      document.body.append(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 10000);
      done(true);
    }, "image/png");
  });

  window.LabHeat = H;
})();
