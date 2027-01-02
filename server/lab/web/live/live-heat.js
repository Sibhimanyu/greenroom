// The live heatmap (CR47, PROTOCOL-live.md "Live heatmap"): what the laptop sends of the tester's clicks and pointer, and how it lies
// over the picture. Only positions and times come, are kept in memory for this page, and are drawn for the crew alone.
"use strict";
(function () {
  const H = {};
  H.RECENT = 30000;
  H.COLORS = { clicks: "#E4553B", pointer: "#7B4FC0", gaze: "#1680A8" };
  const CLICKS_MAX = 500, POINTS_MAX = 400;

  H.state = () => ({ input: "", t: 0, at: 0, columns: 48, rows: 27, cells: new Map(), points: [], clicks: [] });
  const on = (v) => typeof v === "number" && v >= 0 && v <= 1;
  const cell = (s, x, y) => Math.min(s.rows - 1, Math.floor(y * s.rows)) * s.columns + Math.min(s.columns - 1, Math.floor(x * s.columns));

  // Takes one message of the laptop; `now` is this page's clock. -> whether what is drawn may have changed.
  H.take = (s, m, now) => {
    if (typeof m.t === "number") { s.t = m.t; s.at = now; }
    if (m.type === "heat.state") s.input = m.input === "blocked" ? "blocked" : "ok";
    else if (m.type === "heat.reset") Object.assign(s, { cells: new Map(), points: [], clicks: [], t: 0, at: now });
    else if (m.type === "heat.sum") {
      if (Array.isArray(m.grid) && m.grid[0] > 0 && m.grid[1] > 0) [s.columns, s.rows] = m.grid;
      s.cells = new Map((Array.isArray(m.pointer) ? m.pointer : []).filter((p) => Array.isArray(p) && p[0] >= 0 && p[0] < s.columns * s.rows && p[1] > 0));
      s.points = [];
    } else if (m.type === "heat.sum.clicks") {
      s.clicks = (Array.isArray(m.clicks) ? m.clicks : []).filter((c) => Array.isArray(c) && on(c[0]) && on(c[1])).slice(-CLICKS_MAX);
    } else if (m.type === "heat.point" && on(m.x) && on(m.y)) {
      const c = cell(s, m.x, m.y);
      s.cells.set(c, (s.cells.get(c) || 0) + 1);
      s.points.push([m.x, m.y, m.t]);
      if (s.points.length > POINTS_MAX) s.points.shift();
    } else if (m.type === "heat.click" && on(m.x) && on(m.y)) {
      s.clicks.push([m.x, m.y, m.t]);
      if (s.clicks.length > CLICKS_MAX) s.clicks.shift();
    } else return false;
    return true;
  };

  // What to draw: clicks [x, y] and pointer [x, y, weight 0 to 1]. from: "recent" (the last 30 seconds) or "all" (since the start).
  H.layers = (s, from, now) => {
    const since = from === "recent" ? s.t + (now - s.at) - H.RECENT : -Infinity;
    const clicks = s.clicks.filter((c) => c[2] >= since).map((c) => [c[0], c[1]]);
    let cells = s.cells;
    if (from === "recent") {
      cells = new Map();
      for (const [x, y, t] of s.points) if (t >= since) { const c = cell(s, x, y); cells.set(c, (cells.get(c) || 0) + 1); }
    }
    const most = Math.max(1, ...cells.values());
    const pointer = [...cells].map(([c, n]) => [((c % s.columns) + 0.5) / s.columns, (Math.floor(c / s.columns) + 0.5) / s.rows, Math.sqrt(n / most)]);
    return { clicks, pointer };
  };

  // Soft dots on a canvas of the picture's shape; the browser stretches it over the video.
  H.draw = (canvas, layers, show, aspect) => {
    const w = 640, h = Math.max(1, Math.round(w / (aspect || 1.6)));
    if (canvas.width !== w) canvas.width = w;
    if (canvas.height !== h) canvas.height = h;
    const g = canvas.getContext("2d");
    g.clearRect(0, 0, w, h);
    const dot = (x, y, r, color, alpha) => {
      const fill = g.createRadialGradient(x * w, y * h, 0, x * w, y * h, r);
      const hex = (a) => color + Math.round(a * 255).toString(16).padStart(2, "0");
      fill.addColorStop(0, hex(alpha)); fill.addColorStop(1, hex(0));
      g.fillStyle = fill;
      g.beginPath(); g.arc(x * w, y * h, r, 0, 2 * Math.PI); g.fill();
    };
    if (show.pointer) for (const [x, y, n] of layers.pointer) dot(x, y, 34, H.COLORS.pointer, 0.25 + 0.5 * n);
    if (show.clicks) for (const [x, y] of layers.clicks) dot(x, y, 18, H.COLORS.clicks, 0.85);
  };

  if (typeof module === "object" && module.exports) module.exports = H;
  else window.LiveHeat = H;
})();
