// The stage line drawing of the presenter set-up guide (loaded by present.js): a true isometric line illustration, one stroke weight,
// two-tone fills from the page tokens (lit, shade), lime only for what acts, amber only for the lost mark.
// window.GreenroomStageLine = { build(g), setState(pic, step) }.
// Everything is placed from a few named surface heights, so nothing floats: FLOOR (the room), ST (the stage top), PLT (the stand's plate),
// SEAT (a chair's seat) and the lectern's slanted top (the laptop is placed on that plane).
"use strict";
(function () {
  const FLOOR = 0, ST = 0.7, PLT = 0.84, SEAT = 0.98;
  const r = (n) => Math.round(n * 10) / 10;
  const sgn = (v) => (v < 0 ? -1 : 1);

  // One isometric kit per scale: the 30 degree projection I(x, y, z), polygons, lofts (a ring or outline extruded between two heights),
  // profile extrusions, capsules. Shaded faces get no stroke of their own; the silhouette is one convex-hull outline.
  function kit(S, ox, oy) {
    const CX = 0.866 * S, SY = S / 2;
    const I = (x, y, z) => [ox + (x - y) * CX, oy + (x + y) * SY - z * S];
    const f = (q) => r(q[0]) + "," + r(q[1]);
    const pts = (a) => a.map((p) => f(I(p[0], p[1], p[2]))).join(" ");
    const poly = (c, a) => '<polygon class="' + c + '" points="' + pts(a) + '"/>';
    const hull = (P) => {
      P = P.slice().sort((a, b) => a[0] - b[0] || a[1] - b[1]);
      const cr = (o, a, b) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
      const lo = [], up = [];
      P.forEach((p) => { while (lo.length >= 2 && cr(lo[lo.length - 2], lo[lo.length - 1], p) <= 0) lo.pop(); lo.push(p); });
      for (let i = P.length - 1; i >= 0; i--) { const p = P[i]; while (up.length >= 2 && cr(up[up.length - 2], up[up.length - 1], p) <= 0) up.pop(); up.push(p); }
      up.pop(); lo.pop(); return lo.concat(up);
    };
    const outline = (P3) => '<polygon class="sl-o" points="' + hull(P3.map((p) => I(p[0], p[1], p[2]))).map(f).join(" ") + '"/>';
    // a loft along z between outline B (at zb) and outline T (at zt: a number or a function of x, y); B and T have the same point count
    const loft = (B, zb, T, zt, cap, tones) => {
      tones = tones || ["sl-lit", "sl-shd"];
      const area = B.reduce((s, p, i) => { const q = B[(i + 1) % B.length]; return s + p[0] * q[1] - q[0] * p[1]; }, 0);
      if (area < 0) { B = B.slice().reverse(); T = T.slice().reverse(); }
      const n = B.length, zT = (p) => (typeof zt === "function" ? zt(p[0], p[1]) : zt);
      let q = "", all = [];
      for (let i = 0; i < n; i++) {
        const a = B[i], b = B[(i + 1) % n], ta = T[i], tb = T[(i + 1) % n];
        const dx = b[0] - a[0], dy = b[1] - a[1], len = Math.hypot(dx, dy) || 1, nx = dy / len, ny = -dx / len;
        all.push([a[0], a[1], zb], [ta[0], ta[1], zT(ta)]);
        if (nx + ny > -0.02) q += poly("sl-f " + (ny - nx > 0 ? tones[0] : tones[1]), [[a[0], a[1], zb], [b[0], b[1], zb], [tb[0], tb[1], zT(tb)], [ta[0], ta[1], zT(ta)]]);
      }
      const top = T.map((p) => [p[0], p[1], zT(p)]);
      return q + (cap ? poly("sl-k " + cap, top) : "") + outline(all);
    };
    // an extrusion along y of a profile in x, z (counter-clockwise): the front face (y1) is lit, right edges shade, upward edges top
    const prof = (P, y0, y1, face) => {
      const n = P.length;
      let q = "", all = [];
      for (let i = 0; i < n; i++) {
        const a = P[i], b = P[(i + 1) % n], dx = b[0] - a[0], dz = b[1] - a[1], len = Math.hypot(dx, dz) || 1, nx = dz / len, nz = -dx / len;
        all.push([a[0], y0, a[1]], [a[0], y1, a[1]]);
        if (nx > 0.05 || nz > 0.05) q += poly("sl-f " + (nz > 0.3 ? "sl-top" : "sl-shd"), [[a[0], y1, a[1]], [b[0], y1, b[1]], [b[0], y0, b[1]], [a[0], y0, a[1]]]);
      }
      return q + poly("sl-k " + (face || "sl-lit"), P.map((p) => [p[0], y1, p[1]])) + outline(all);
    };
    const box = (x0, y0, z0, x1, y1, z1, top, fr, rt) => poly("sl-k " + (top || "sl-top"), [[x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1]]) +
      poly("sl-k " + (fr || "sl-lit"), [[x0, y1, z1], [x1, y1, z1], [x1, y1, z0], [x0, y1, z0]]) + poly("sl-k " + (rt || "sl-shd"), [[x1, y0, z1], [x1, y1, z1], [x1, y1, z0], [x1, y0, z0]]);
    const ell = (cx, cy, hw, hd, n, pw) => { const o = []; for (let i = 0; i < n; i++) { const t = (i / n) * 2 * Math.PI, c = Math.cos(t), s = Math.sin(t); o.push([cx + hw * sgn(c) * Math.pow(Math.abs(c), 2 / pw), cy + hd * sgn(s) * Math.pow(Math.abs(s), 2 / pw)]); } return o; };
    const line = (a, b, cls) => { const p = I(a[0], a[1], a[2]), q = I(b[0], b[1], b[2]); return '<path class="' + (cls || "sl-ln") + '" d="M' + f(p) + "L" + f(q) + '"/>'; };
    // a stadium between two world points, radius in world units
    const capsule = (a, b, rad, cls) => {
      const p = I(a[0], a[1], a[2]), q = I(b[0], b[1], b[2]), R = rad * S, dx = q[0] - p[0], dy = q[1] - p[1], L = Math.hypot(dx, dy) || 1, ux = dx / L, uy = dy / L, nx = -uy * R, ny = ux * R;
      return '<path class="sl-k ' + cls + '" d="M' + r(p[0] + nx) + " " + r(p[1] + ny) + "L" + r(q[0] + nx) + " " + r(q[1] + ny) + "A" + r(R) + " " + r(R) + " 0 0 0 " + r(q[0] - nx) + " " + r(q[1] - ny) + "L" + r(p[0] - nx) + " " + r(p[1] - ny) + "A" + r(R) + " " + r(R) + " 0 0 0 " + r(p[0] + nx) + " " + r(p[1] + ny) + 'Z"/>';
    };
    // the matrix that lays a flat drawing (u right, v down, in world units) on a plane: front (faces +y), right (faces +x)
    const plane = (kind, x, y, z) => { const o = I(x, y, z), u = kind === "right" ? [-CX, SY] : [CX, SY]; return "matrix(" + [u[0], u[1], 0, S, r(o[0]), r(o[1])].join(" ") + ")"; };
    // a smooth path through projected points (Catmull-Rom to cubic)
    const smooth = (P3) => {
      const P = P3.map((p) => I(p[0], p[1], p[2])); let d = "M" + f(P[0]);
      for (let i = 0; i < P.length - 1; i++) {
        const p0 = P[Math.max(0, i - 1)], p1 = P[i], p2 = P[i + 1], p3 = P[Math.min(P.length - 1, i + 2)];
        d += "C" + f([p1[0] + (p2[0] - p0[0]) / 6, p1[1] + (p2[1] - p0[1]) / 6]) + " " + f([p2[0] - (p3[0] - p1[0]) / 6, p2[1] - (p3[1] - p1[1]) / 6]) + " " + f(p2);
      }
      return d;
    };
    return { S, CX, SY, I, f, poly, loft, prof, box, ell, line, capsule, plane, smooth, outline };
  }

  // a rounded-top slab outline in (x, z), counter-clockwise
  function roundTop(cx, w, z0, z1, rad) {
    const o = [[cx - w, z0], [cx + w, z0]];
    for (let i = 0; i <= 5; i++) { const t = (i / 5) * Math.PI / 2; o.push([cx + w - rad + rad * Math.cos(t), z1 - rad + rad * Math.sin(t)]); }
    for (let i = 0; i <= 5; i++) { const t = Math.PI / 2 + (i / 5) * Math.PI / 2; o.push([cx - w + rad + rad * Math.cos(t), z1 - rad + rad * Math.sin(t)]); }
    return o;
  }

  function build(g) {
    if (!g || g.firstChild) return;
    const svg = g.ownerSVGElement;
    // the old inset and its clip live in shell.html; this drawing brings its own
    if (svg) { svg.querySelectorAll('[data-p="call"], defs').forEach((n) => n.remove()); svg.setAttribute("viewBox", "-300 -150 690 540"); }
    const K = kit(28, 0, 0), { I, f, poly, loft, prof, box, ell, line, capsule, plane, smooth } = K;
    let h = '<defs><radialGradient id="slFadeG" gradientUnits="userSpaceOnUse" cx="40" cy="215" r="330" gradientTransform="translate(40 215) scale(1 .78) translate(-40 -215)"><stop offset="0" stop-color="#fff"/><stop offset=".55" stop-color="#fff" stop-opacity=".7"/><stop offset="1" stop-color="#fff" stop-opacity="0"/></radialGradient>' +
      '<mask id="slFade" maskUnits="userSpaceOnUse" x="-420" y="-200" width="900" height="700"><rect x="-420" y="-200" width="900" height="700" fill="url(#slFadeG)"/></mask></defs>';

    // ---- the floor: a soft grid that fades out with distance from the middle (a mask, so no hard line ever meets the words)
    let grid = "";
    for (let k = 0; k <= 16; k += 2) grid += K.line([0, k, FLOOR], [16, k, FLOOR], "sl-fl") + K.line([k, 0, FLOOR], [k, 16, FLOOR], "sl-fl");
    h += '<g mask="url(#slFade)">' + grid + "</g>";

    // ---- the stage: straight back and sides, a gently curved front, ST high
    const arc = []; for (let i = 0; i <= 18; i++) { const t = i / 18; arc.push([14.4 - 13.6 * t, 5 + 1.0 * Math.sin(Math.PI * t)]); }
    const plat = [[0.8, 0], [14.4, 0], [14.4, 5]].concat(arc.slice(1, -1), [[0.8, 5]]);
    h += loft(plat, FLOOR, plat, ST, "sl-top");

    // ---- the big screen: a display on a plate-and-neck stand; its plate stands on the stage top
    const SX0 = 4, SX1 = 12, SY0 = 0.62, SY1 = 0.88, SZ0 = 2.3, SZ1 = 6.8, SCX = 8;
    h += box(SCX - 1.4, 0.15, ST, SCX + 1.4, 1.75, PLT);                                  // plate
    h += box(SCX - 0.3, 0.55, PLT, SCX + 0.3, 1.0, SZ0 + 0.05);                           // neck
    h += box(SX0, SY0, SZ0, SX1, SY1, SZ1);                                               // the panel
    const sw = SX1 - SX0, sh = SZ1 - SZ0, B = 0.16, ix = B, iy = B, iw = sw - 2 * B, ih = sh - 2 * B;
    const tile = (x, y, w, hh, c, rx) => '<rect class="' + c + '" x="' + x + '" y="' + y + '" width="' + w + '" height="' + hh + '" rx="' + (rx == null ? 0.08 : rx) + '"/>';
    const bar = tile(ix, iy, iw, 0.34, "sl-bar", 0.05) + '<circle class="ink" cx="' + (ix + 0.3) + '" cy="' + (iy + 0.17) + '" r="0.09"/>' + tile(ix + 0.6, iy + 0.1, 0.9, 0.14, "sl-t", 0.07) + tile(ix + 1.6, iy + 0.1, 0.7, 0.14, "sl-t", 0.07);
    const scr = '<g transform="' + plane("front", SX0, SY1, SZ1) + '">' +
      tile(0, 0, sw, sh, "sl-k sl-lit", 0.22) + tile(ix, iy, iw, ih, "sl-dk", 0.08) +
      '<path class="sl-sheen" d="M' + (ix + 0.1) + " " + (iy + ih - 0.1) + "L" + (ix + 2.3) + " " + (iy + 0.1) + "L" + (ix + 3.4) + " " + (iy + 0.1) + "L" + (ix + 1.2) + " " + (iy + ih - 0.1) + 'Z"/>' +
      // desktop: a tinted wallpaper, two windows and a dock
      '<g data-p="desk">' + tile(ix, iy, iw, ih, "sl-wall", 0.08) + bar + tile(ix + 0.6, iy + 0.75, 3.0, 2.2, "sl-win") + tile(ix + 0.6, iy + 0.75, 3.0, 0.3, "sl-bar", 0.05) + tile(ix + 0.9, iy + 1.3, 1.8, 0.16, "sl-t", 0.08) + tile(ix + 0.9, iy + 1.65, 2.4, 0.16, "sl-t", 0.08) +
        tile(ix + 3.9, iy + 1.15, 2.6, 2.0, "sl-win") + tile(ix + 3.9, iy + 1.15, 2.6, 0.3, "sl-bar", 0.05) + tile(ix + 4.2, iy + 1.7, 1.6, 0.16, "sl-t", 0.08) +
        tile(ix + iw / 2 - 1.5, iy + ih - 0.62, 3, 0.44, "sl-win", 0.2) + [0, 1, 2, 3].map((i) => '<circle class="sl-t" cx="' + (ix + iw / 2 - 1.05 + i * 0.7) + '" cy="' + (iy + ih - 0.4) + '" r="0.14"/>').join("") + "</g>" +
      '<g data-p="check"><circle class="g" cx="' + sw / 2 + '" cy="' + (sh / 2 + 0.1) + '" r="1.05"/><path class="sl-chk" d="M' + (sw / 2 - 0.5) + " " + (sh / 2 + 0.1) + "l.4 .45l.85 -.95" + '"/></g>' +
      // the Greenroom page arriving: a page card with the lime button
      '<g data-p="page">' + tile(ix, iy, iw, ih, "sl-wall", 0.08) + bar + tile(ix + 1.2, iy + 0.75, iw - 2.4, ih - 1.3, "sl-win") + tile(ix + 1.2, iy + 0.75, iw - 2.4, 0.4, "sl-bar", 0.05) +
        '<circle class="sl-t" cx="' + (ix + 1.5) + '" cy="' + (iy + 0.95) + '" r="0.1"/><circle class="sl-t" cx="' + (ix + 1.85) + '" cy="' + (iy + 0.95) + '" r="0.1"/>' +
        tile(ix + 1.7, iy + 1.5, 2.8, 0.26, "sl-ti", 0.1) + tile(ix + 1.7, iy + 2.0, 4.8, 0.18, "sl-t", 0.09) + tile(ix + 1.7, iy + 2.35, 3.8, 0.18, "sl-t", 0.09) + tile(ix + 1.7, iy + 2.95, 2.1, 0.55, "g", 0.27) + "</g>" +
      // a slide on air: title, bullets, a small chart
      '<g data-p="slide">' + tile(ix, iy, iw, ih, "sl-slide", 0.08) + tile(ix, iy, 0.22, ih, "g", 0) + tile(ix + 0.8, iy + 0.7, 3.6, 0.44, "sl-ti", 0.12) +
        [0, 1, 2].map((i) => '<circle class="g" cx="' + (ix + 0.95) + '" cy="' + (iy + 1.75 + i * 0.6) + '" r="0.1"/>' + tile(ix + 1.2, iy + 1.67 + i * 0.6, 2.4 - i * 0.3, 0.16, "sl-t", 0.08)).join("") +
        [1.2, 2.0, 1.6, 2.6].map((v, i) => tile(ix + 4.8 + i * 0.62, iy + 3.5 - v, 0.44, v, i === 3 ? "g" : "sl-t", 0.05)).join("") + "</g>" +
      '<g data-p="amber"><circle class="sl-amb" cx="' + sw / 2 + '" cy="' + (sh / 2 + 0.1) + '" r="0.95"/><path class="sl-amb" d="M' + sw / 2 + " " + (sh / 2 - 0.35) + "V" + (sh / 2 + 0.2) + '"/><circle class="amber" cx="' + sw / 2 + '" cy="' + (sh / 2 + 0.55) + '" r="0.1"/></g>' +
      '<g data-p="q"><circle class="g" cx="' + (sw - 0.1) + '" cy="0.1" r="0.6"/><text class="qt" x="' + (sw - 0.1) + '" y="0.42" style="font-size:.95px">?</text></g></g>';
    h += scr;

    // ---- the presenter, behind the lectern, facing the audience
    const LCX = 4.6, LCY = 4.2, ZT0 = 3.0, K1 = 0.22, ALPHA = Math.atan(K1);
    const px = LCX - 1.6, py = 2.35;
    const ztop = (x, y) => ZT0 + K1 * (y - LCY);
    {
      const hip = 2.3, sh0 = 3.45;
      h += capsule([px - 0.22, py, hip], [px - 0.22, py, ST + 0.12], 0.17, "sl-trs") + capsule([px + 0.22, py, hip], [px + 0.22, py, ST + 0.12], 0.17, "sl-trs");
      h += '<ellipse class="sl-k sl-shoe" cx="' + f(I(px - 0.22, py + 0.12, ST + 0.05)) .split(",")[0] + '" cy="' + f(I(px - 0.22, py + 0.12, ST + 0.05)).split(",")[1] + '" rx="9" ry="4.5"/>' +
        '<ellipse class="sl-k sl-shoe" cx="' + f(I(px + 0.22, py + 0.12, ST + 0.05)).split(",")[0] + '" cy="' + f(I(px + 0.22, py + 0.12, ST + 0.05)).split(",")[1] + '" rx="9" ry="4.5"/>';
      h += loft(ell(px, py, 0.5, 0.28, 20, 2.4), hip, ell(px, py, 0.62, 0.3, 20, 2.4), sh0, null);
      h += loft(ell(px, py, 0.62, 0.3, 20, 2.4), sh0, ell(px, py, 0.17, 0.13, 20, 2), sh0 + 0.34, "sl-top");
      // arms: the far arm (their right) rests on the lectern, the near arm (their left, towards us) reaches for the keys
      h += capsule([px - 0.62, py, sh0 - 0.05], [px - 0.6, py + 0.1, 2.7], 0.1, "sl-lit") + capsule([px - 0.6, py + 0.1, 2.7], [px - 0.4, py + 0.9, 3.0], 0.09, "sl-lit");
      h += capsule([px + 0.62, py, sh0 - 0.05], [px + 0.64, py + 0.1, 2.7], 0.1, "sl-shd") + capsule([px + 0.64, py + 0.1, 2.7], [px + 0.6, py + 1.0, 3.02], 0.09, "sl-lit");
      const hc = I(px, py, sh0 + 0.34 + 0.42), hr = 0.36 * 28, cx = hc[0], cy = hc[1];
      h += '<path class="sl-k sl-lit" d="M' + r(cx - 3) + " " + r(cy + hr - 2) + "l0 " + 10 + 'h6l0 -10Z"/>';
      h += '<circle class="sl-k sl-lit" cx="' + r(cx) + '" cy="' + r(cy) + '" r="' + r(hr) + '"/>' +
        '<path class="sl-crs" d="M' + r(cx) + " " + r(cy - hr) + "A" + r(hr) + " " + r(hr) + " 0 0 1 " + r(cx) + " " + r(cy + hr) + "A" + r(hr * 0.55) + " " + r(hr) + " 0 0 0 " + r(cx) + " " + r(cy - hr) + 'Z"/>' +
        '<path class="sl-h0" d="M' + r(cx - hr * 0.98) + " " + r(cy - hr * 0.1) + "A" + r(hr) + " " + r(hr) + " 0 0 1 " + r(cx + hr * 0.98) + " " + r(cy - hr * 0.1) + "Q" + r(cx + hr * 0.2) + " " + r(cy - hr * 0.5) + " " + r(cx - hr * 0.98) + " " + r(cy - hr * 0.1) + 'Z"/>' +
        '<circle class="sl-o" cx="' + r(cx) + '" cy="' + r(cy) + '" r="' + r(hr) + '"/>';
    }

    // ---- the lectern: a slim, tapered column with a curved front and a slanted top
    const lring = (hw, hdF, hdB) => { const o = [], n = 32; for (let i = 0; i < n; i++) { const t = (i / n) * 2 * Math.PI, c = Math.cos(t), s = Math.sin(t); o.push([LCX + hw * sgn(c) * Math.pow(Math.abs(c), 2 / 3), LCY + (s >= 0 ? hdF : hdB) * sgn(s) * Math.pow(Math.abs(s), 2 / 3)]); } return o; };
    const LB = lring(0.78, 0.66, 0.55), LT = lring(1.12, 0.98, 0.84);
    h += loft(LB, ST, LT, ztop, "sl-top");

    // ---- the laptop, on the slanted top, screen towards the presenter; we see the plain back of its lid and its left side
    const cA = Math.cos(ALPHA), sA = Math.sin(ALPHA);
    const L = (lx, ly, lz) => [LCX + lx, LCY + ly * cA - lz * sA, ZT0 + ly * sA + lz * cA];
    const BW = 0.7, BD = 0.5, BT = 0.07;
    h += poly("sl-k sl-top", [L(-BW, -BD, BT), L(BW, -BD, BT), L(BW, BD, BT), L(-BW, BD, BT)]);
    h += poly("sl-k sl-lit", [L(-BW, BD, BT), L(BW, BD, BT), L(BW, BD, 0), L(-BW, BD, 0)]);
    h += poly("sl-k sl-shd", [L(BW, -BD, BT), L(BW, BD, BT), L(BW, BD, 0), L(BW, -BD, 0)]);
    {
      const d = [0.34, 0.94], n = [0.94, -0.34], hing = [BD, BT], LH = 1.0, T = 0.05;
      const pIn = (t) => [hing[0] + d[0] * t, hing[1] + d[1] * t], pOut = (t) => [pIn(t)[0] + n[0] * T, pIn(t)[1] + n[1] * T];
      const Q = (lx, p) => L(lx, p[0], p[1]);
      h += poly("sl-k sl-shd", [Q(BW, pIn(0)), Q(BW, pOut(0)), Q(BW, pOut(LH)), Q(BW, pIn(LH))]);
      h += poly("sl-k sl-lid", [Q(-BW, pOut(0)), Q(BW, pOut(0)), Q(BW, pOut(LH)), Q(-BW, pOut(LH))]);
      h += poly("sl-k sl-top", [Q(-BW, pIn(LH)), Q(BW, pIn(LH)), Q(BW, pOut(LH)), Q(-BW, pOut(LH))]);
    }

    // ---- the cable: from the left side's first USB-C, over the lectern's top, down its side, along the stage with slack, to the stand
    const PORT = L(BW, 0.12, 0.035), yp = PORT[1];
    const xext = (z) => { const k = (z - ST) / (ZT0 - ST + 0.2); const hw = 0.78 + (1.12 - 0.78) * Math.min(1, k), hd = 0.66 + (0.98 - 0.66) * Math.min(1, k), dy = Math.abs(yp - LCY) / hd; return hw * Math.pow(Math.max(0, 1 - Math.pow(dy, 3)), 1 / 3); };
    const YE = yp + 0.3, EZ = ztop(0, YE) + 0.02, EX = LCX + xext(EZ);
    const down = []; for (let i = 0; i <= 6; i++) { const t = i / 6, z = EZ + (ST + 0.05 - EZ) * t; down.push([LCX + xext(z) + 0.04 + 0.05 * Math.sin(Math.PI * t), YE, z]); }
    const G = [[down[down.length - 1][0], YE], [LCX + 1.9, YE + 0.1], [SCX - 0.9, 3.0], [SCX - 0.2, 1.8]], run = [];
    for (let i = 1; i <= 14; i++) {
      const t = i / 14, m = 1 - t, x = m * m * m * G[0][0] + 3 * m * m * t * G[1][0] + 3 * m * t * t * G[2][0] + t * t * t * G[3][0], y = m * m * m * G[0][1] + 3 * m * m * t * G[1][1] + 3 * m * t * t * G[2][1] + t * t * t * G[3][1];
      const up = Math.max(0, Math.min(1, (1.95 - y) / 0.3)), z = ST + 0.05 + up * (PLT - ST);
      run.push([x, y, z]);
    }
    const tail = [[SCX - 0.15, 1.45, PLT + 0.04], [SCX - 0.05, 1.04, PLT + 0.07]];
    const shared = down.concat(run, tail);
    h += '<path class="sl-cab" d="' + smooth(shared) + '"/>';
    h += '<path data-p="cabin" class="sl-cab" d="' + smooth([PORT, [PORT[0] + 0.14, PORT[1], PORT[2] + 0.02], [EX - 0.5, yp + 0.12, ztop(0, yp + 0.12) + 0.03], [EX - 0.2, YE, EZ]].concat([down[0]])) + '"/><path data-p="cabin" class="sl-plug" d="M' + f(I(PORT[0] + 0.02, PORT[1], PORT[2])) + "L" + f(I(PORT[0] + 0.26, PORT[1], PORT[2] + 0.02)) + '"/>';
    h += '<path data-p="cabout" class="sl-cab" d="' + smooth([[EX - 0.3, YE, EZ], [EX - 0.12, YE, EZ], down[0]]) + '"/><path data-p="cabout" class="sl-plug" d="M' + f(I(EX - 0.56, YE, EZ)) + "L" + f(I(EX - 0.3, YE, EZ)) + '"/>';
    h += '<path class="sl-plug" d="M' + f(I(SCX - 0.05, 1.04, PLT + 0.07)) + "L" + f(I(SCX - 0.05, 0.92, PLT + 0.07)) + '"/>';

    // ---- the audience: three staggered rows of seated people, seen from behind, all facing the big screen
    const rowsDef = [[8.5, [2.7, 4.5, 6.3, 8.7, 10.5, 12.3]], [10.5, [1.8, 3.6, 5.4, 9.6, 11.4, 13.2]], [12.5, [2.7, 4.5, 6.3, 8.7, 10.5, 12.3]]];
    const seats = []; rowsDef.forEach((row, k) => row[1].forEach((x, i) => seats.push({ x: x, y: row[0], v: (i * 3 + k * 5) % 7, empty: k === 1 && i === 4 })));
    seats.sort((a, b) => a.x + a.y - (b.x + b.y));
    const hairs = ["sl-h0", "sl-h1", "sl-h2", "sl-lit", "sl-h1", "sl-h0", "sl-h2"];
    seats.forEach((s) => {
      const x = s.x, y = s.y;
      h += line([x - 0.52, y - 0.48, FLOOR], [x - 0.52, y - 0.48, SEAT - 0.1]) + line([x + 0.52, y - 0.48, FLOOR], [x + 0.52, y - 0.48, SEAT - 0.1]);
      h += loft(ell(x, y, 0.66, 0.6, 16, 5), SEAT - 0.14, ell(x, y, 0.66, 0.6, 16, 5), SEAT, "sl-top");
      h += line([x - 0.52, y + 0.48, FLOOR], [x - 0.52, y + 0.48, SEAT - 0.12]) + line([x + 0.52, y + 0.48, FLOOR], [x + 0.52, y + 0.48, SEAT - 0.12]);
      if (!s.empty) {
        const sw2 = [0.56, 0.62, 0.58, 0.66, 0.54, 0.6, 0.64][s.v], hr = [0.31, 0.34, 0.32, 0.36, 0.3, 0.33, 0.35][s.v], yt = y + 0.14, zs = 2.1 + (s.v % 3) * 0.04;
        h += loft(ell(x, yt, sw2 - 0.1, 0.27, 16, 2.4), SEAT, ell(x, yt, sw2, 0.29, 16, 2.4), zs, null);
        h += loft(ell(x, yt, sw2, 0.29, 16, 2.4), zs, ell(x, yt, 0.17, 0.13, 16, 2), zs + 0.3, "sl-top");
        h += capsule([x - sw2 + 0.04, yt, zs - 0.04], [x - sw2 - 0.03, yt - 0.18, SEAT + 0.4], 0.11, "sl-lit") + capsule([x + sw2 - 0.04, yt, zs - 0.04], [x + sw2 + 0.03, yt - 0.18, SEAT + 0.4], 0.11, "sl-shd");
        h += capsule([x, yt, zs + 0.25], [x, yt, zs + 0.4], 0.1, "sl-lit");
        const hc = I(x + (s.v % 2 ? 0.03 : -0.03), yt - 0.02, zs + 0.38 + hr), R = hr * 28, cx = hc[0], cy = hc[1];
        h += '<circle class="sl-k ' + hairs[s.v] + '" cx="' + r(cx) + '" cy="' + r(cy) + '" r="' + r(R) + '"/><path class="sl-crs" d="M' + r(cx) + " " + r(cy - R) + "A" + r(R) + " " + r(R) + " 0 0 1 " + r(cx) + " " + r(cy + R) + "A" + r(R * 0.55) + " " + r(R) + " 0 0 0 " + r(cx) + " " + r(cy - R) + 'Z"/><circle class="sl-o" cx="' + r(cx) + '" cy="' + r(cy) + '" r="' + r(R) + '"/>';
      }
      h += prof(roundTop(x, 0.62, SEAT + 0.04, 1.92, 0.24), y + 0.5, y + 0.62);
    });

    // ---- the ports inset: a round magnifier on the laptop's left side (from the back: MagSafe, USB-C, USB-C, headphone)
    h += inset(I(PORT[0], PORT[1], PORT[2]));
    g.innerHTML = h;
  }

  function inset(PS) {
    const K = kit(135, 0, 0), { I, poly, box, plane } = K;
    const CXc = 224, CYc = 272, R = 80;                                     // where the magnifier sits (scene units), its radius
    const yc = [0.86, 0.62, 0.42, 0.2];                            // port centres along the side, from the back (y runs front 0 to back 1)
    const zc = -0.0725;
    const o = I(0, yc[1], zc), tx = CXc - 8 - o[0], ty = CYc - 4 - o[1];      // put the plugged USB-C at the lens centre
    const T = (x, y, z) => { const p = I(x, y, z); return [p[0] + tx, p[1] + ty]; };
    const P = (a) => a.map((p) => T(p[0], p[1], p[2]).map(r).join(",")).join(" ");
    const pl = (c, a) => '<polygon class="' + c + '" points="' + P(a) + '"/>';
    const bx = (x0, y0, z0, x1, y1, z1, top, fr, rt) => pl("sl-k " + top, [[x0, y0, z1], [x1, y0, z1], [x1, y1, z1], [x0, y1, z1]]) + pl("sl-k " + fr, [[x0, y1, z1], [x1, y1, z1], [x1, y1, z0], [x0, y1, z0]]) + pl("sl-k " + rt, [[x1, y0, z1], [x1, y1, z1], [x1, y1, z0], [x1, y0, z0]]);
    // the laptop's base, face to the side (x = 0), cut off by the lens
    const fm = "matrix(" + [-K.CX, K.SY, 0, K.S, r(T(0, 0, 0)[0]), r(T(0, 0, 0)[1])].join(" ") + ")";
    let s = '<g data-p="call"><defs><clipPath id="slLens"><circle cx="' + CXc + '" cy="' + CYc + '" r="' + R + '"/></clipPath>' +
      '<clipPath id="slOut" clip-rule="evenodd"><path d="M' + (CXc - 400) + " " + (CYc - 400) + "h800v800h-800Z M" + T(-3, 1.2, 0.02).map(r).join(" ") + "L" + T(0, 1.2, 0.02).map(r).join(" ") + "L" + T(0, 1.2, -0.18).map(r).join(" ") + "L" + T(0, -0.2, -0.18).map(r).join(" ") + "L" + T(0, -0.2, 0.02).map(r).join(" ") + "L" + T(-3, -0.2, 0.02).map(r).join(" ") + 'Z"/></clipPath></defs>';
    // the leader from the laptop's side to the lens, and its dot on the real port
    const lens = CXc, ang = Math.atan2(CYc - PS[1], CXc - PS[0]);
    s += '<path class="sl-lead" d="M' + r(PS[0]) + " " + r(PS[1]) + "L" + r(CXc - R * Math.cos(ang)) + " " + r(CYc - R * Math.sin(ang)) + '"/><circle class="sl-ldot" cx="' + r(PS[0]) + '" cy="' + r(PS[1]) + '" r="4"/>';
    s += '<circle class="sl-lensbg" cx="' + CXc + '" cy="' + CYc + '" r="' + R + '"/><g clip-path="url(#slLens)">';
    s += bx(-3, 0, -0.18, 0, 1.2, 0, "sl-top", "sl-lit", "sl-shd");
    s += '<g transform="' + fm + '">';
    const slot = (c, w, cls) => '<rect class="' + cls + '" x="' + (c - w / 2) + '" y="0.04" width="' + w + '" height="0.065" rx="0.0325"/>';
    s += slot(yc[0], 0.26, "sl-port") + slot(yc[1], 0.13, "sl-port") + slot(yc[2], 0.13, "sl-port") + '<circle class="sl-port" cx="' + yc[3] + '" cy="0.0725" r="0.04"/>';
    s += "</g>";
    // the plug: slides out along x; the part inside the base is hidden by the outside clip
    const zp = zc + 0.0, yp = yc[1];
    s += '<g clip-path="url(#slOut)"><g data-p="plug" style="--dx:' + r(0.45 * K.CX) + "px;--dy:" + r(0.45 * K.SY) + 'px">';
    s += bx(-0.2, yp - 0.05, zp - 0.02, 0.0, yp + 0.05, zp + 0.02, "sl-metal", "sl-metal", "sl-metal");
    const cab = []; for (let i = 0; i <= 8; i++) { const t = i / 8; cab.push([0.3 + 0.6 * t, yp, zp - 0.02 - 0.7 * t * t]); }
    s += '<path class="sl-tube" d="' + "M" + cab.map((p) => T(p[0], p[1], p[2]).map(r).join(" ")).join("L") + '"/><path class="sl-tube2" d="' + "M" + cab.map((p) => T(p[0], p[1], p[2]).map(r).join(" ")).join("L") + '"/>';
    s += bx(0.0, yp - 0.075, zp - 0.04, 0.3, yp + 0.075, zp + 0.04, "sl-lit", "sl-lit", "sl-shd");
    s += "</g></g>";
    const pr = T(0, yp, zp);
    s += '<circle data-p="ring" class="sl-ring" cx="' + r(pr[0]) + '" cy="' + r(pr[1]) + '" r="16"/>';
    s += '</g><circle class="sl-lensrim" cx="' + CXc + '" cy="' + CYc + '" r="' + R + '"/></g>';
    return s;
  }

  // hide: not drawn; on: always; a / b: only in that state; mv: slides in from its A place; mvr: is pulled out
  const STAGE_PARTS = {
    extend: { call: "on", plug: "mv", ring: "ring", cabin: "b", cabout: "a", desk: "b", check: "b" },
    go: { cabin: "on", desk: "a", page: "b" },
    lost: { call: "on", plug: "mvr", cabin: "a", cabout: "b", desk: "a", amber: "b" },
    confirm: { cabin: "on", page: "on", q: "on" },
    live: { cabin: "on", slide: "on" },
  };
  function setState(pic, step) {
    const t = STAGE_PARTS[step] || {};
    pic.querySelectorAll("[data-p]").forEach((n) => {
      const v = t[n.dataset.p] || "hide", c = n.classList;
      c.remove("hide", "on-a", "on-b", "mv", "mv-r", "ringon");
      if (v === "hide") c.add("hide"); else if (v === "a") c.add("on-a"); else if (v === "b") c.add("on-b"); else if (v === "mv") c.add("mv"); else if (v === "mvr") c.add("mv-r"); else if (v === "ring") c.add("ringon");
    });
  }
  window.GreenroomStageLine = { build: build, setState: setState };
})();
