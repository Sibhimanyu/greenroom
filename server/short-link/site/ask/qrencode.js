/*! Greenroom minimal QR encoder | MIT License | Copyright (c) 2026 Greenroom
 * Byte mode, error correction level M, versions 1 to 6 (up to 106 bytes): enough for the join link. Written from the QR Code
 * Model 2 specification (ISO/IEC 18004); no code copied from other libraries. Loaded by the Ask page (window.GRQR) and the tests.
 *   GRQR.encode(text) -> { size, get(x, y) -> boolean }   (throws when the text is too long)
 *   GRQR.svgPath(qr, quiet = 4) -> { d, size }             an SVG path for the dark modules (viewBox 0 0 size size)
 */
'use strict';
(function (root) {
  // Level M per version: [data codewords per block..., ec codewords per block]. Alignment centres.
  var V = [null,
    { blocks: [16], ec: 10, align: [] },
    { blocks: [28], ec: 16, align: [6, 18] },
    { blocks: [44], ec: 26, align: [6, 22] },
    { blocks: [32, 32], ec: 18, align: [6, 26] },
    { blocks: [43, 43], ec: 24, align: [6, 30] },
    { blocks: [27, 27, 27, 27], ec: 16, align: [6, 34] },
  ];
  function dataCapacity(v) { return V[v].blocks.reduce(function (a, b) { return a + b; }, 0); }

  // GF(256), polynomial 0x11D.
  var EXP = new Array(512), LOG = new Array(256);
  (function () { var x = 1; for (var i = 0; i < 255; i++) { EXP[i] = x; LOG[x] = i; x <<= 1; if (x & 256) x ^= 0x11D; } for (i = 255; i < 512; i++) EXP[i] = EXP[i - 255]; })();
  function mul(a, b) { return a && b ? EXP[LOG[a] + LOG[b]] : 0; }
  function rsGenerator(n) {
    var g = [1];
    for (var i = 0; i < n; i++) {
      var next = new Array(g.length + 1).fill(0);
      for (var j = 0; j < g.length; j++) { next[j] ^= g[j]; next[j + 1] ^= mul(g[j], EXP[i]); }
      g = next;
    }
    return g;   // highest degree first, leading 1
  }
  function rsRemainder(data, n) {
    var g = rsGenerator(n), rem = new Array(n).fill(0);
    data.forEach(function (b) {
      var f = b ^ rem.shift(); rem.push(0);
      for (var i = 0; i < n; i++) rem[i] ^= mul(g[i + 1], f);
    });
    return rem;
  }

  function utf8(text) {
    var s = unescape(encodeURIComponent(String(text))), out = [];
    for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i));
    return out;
  }

  function codewords(bytes, v) {
    var bits = [];
    function put(val, len) { for (var i = len - 1; i >= 0; i--) bits.push((val >>> i) & 1); }
    put(4, 4); put(bytes.length, 8);
    bytes.forEach(function (b) { put(b, 8); });
    var cap = dataCapacity(v) * 8;
    put(0, Math.min(4, cap - bits.length));
    while (bits.length % 8) bits.push(0);
    var data = [];
    for (var i = 0; i < bits.length; i += 8) { var b = 0; for (var k = 0; k < 8; k++) b = (b << 1) | bits[i + k]; data.push(b); }
    for (var pad = 0xEC; data.length < dataCapacity(v); pad ^= 0xEC ^ 0x11) data.push(pad);
    // split into blocks, add EC, interleave
    var info = V[v], blocks = [], pos = 0;
    info.blocks.forEach(function (n) { var d = data.slice(pos, pos + n); pos += n; blocks.push({ d: d, e: rsRemainder(d, info.ec) }); });
    var out = [], max = Math.max.apply(null, info.blocks);
    for (i = 0; i < max; i++) blocks.forEach(function (b) { if (i < b.d.length) out.push(b.d[i]); });
    for (i = 0; i < info.ec; i++) blocks.forEach(function (b) { out.push(b.e[i]); });
    return out;
  }

  function bchFormat(data) {   // 5 data bits -> 15 bits, masked
    var r = data << 10;
    for (var i = 14; i >= 10; i--) if ((r >>> i) & 1) r ^= 0x537 << (i - 10);
    return ((data << 10) | r) ^ 0x5412;
  }

  var MASKS = [
    function (x, y) { return (x + y) % 2 === 0; },
    function (x, y) { return y % 2 === 0; },
    function (x, y) { return x % 3 === 0; },
    function (x, y) { return (x + y) % 3 === 0; },
    function (x, y) { return (Math.floor(y / 2) + Math.floor(x / 3)) % 2 === 0; },
    function (x, y) { return (x * y) % 2 + (x * y) % 3 === 0; },
    function (x, y) { return ((x * y) % 2 + (x * y) % 3) % 2 === 0; },
    function (x, y) { return ((x + y) % 2 + (x * y) % 3) % 2 === 0; },
  ];

  function build(cw, v, mask) {
    var n = 17 + 4 * v, m = [], fn = [];
    for (var y = 0; y < n; y++) { m.push(new Array(n).fill(false)); fn.push(new Array(n).fill(false)); }
    function set(x, y, dark) { m[y][x] = !!dark; fn[y][x] = true; }
    function finder(cx, cy) {
      for (var dy = -4; dy <= 4; dy++) for (var dx = -4; dx <= 4; dx++) {
        var x = cx + dx, y = cy + dy; if (x < 0 || y < 0 || x >= n || y >= n) continue;
        var d = Math.max(Math.abs(dx), Math.abs(dy));
        set(x, y, d !== 2 && d !== 4);
      }
    }
    finder(3, 3); finder(n - 4, 3); finder(3, n - 4);
    for (var i = 8; i < n - 8; i++) { set(i, 6, i % 2 === 0); set(6, i, i % 2 === 0); }
    var al = V[v].align;
    al.forEach(function (ay) { al.forEach(function (ax) {
      if ((ax === 6 && ay === 6) || (ax === 6 && ay === al[al.length - 1]) || (ay === 6 && ax === al[al.length - 1])) return;
      for (var dy = -2; dy <= 2; dy++) for (var dx = -2; dx <= 2; dx++) set(ax + dx, ay + dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1);
    }); });
    // format areas (reserve; filled below) and the dark module
    var fmt = bchFormat((0 << 3) | mask);   // level M = 00
    function fbit(k) { return (fmt >>> k) & 1; }
    for (i = 0; i <= 5; i++) set(8, i, fbit(i));
    set(8, 7, fbit(6)); set(8, 8, fbit(7)); set(7, 8, fbit(8));
    for (i = 9; i < 15; i++) set(14 - i, 8, fbit(i));
    for (i = 0; i < 8; i++) set(n - 1 - i, 8, fbit(i));
    for (i = 8; i < 15; i++) set(8, n - 15 + i, fbit(i));
    set(8, n - 8, true);
    // data, zig-zag from the bottom right
    var bit = 0, total = cw.length * 8;
    for (var right = n - 1; right >= 1; right -= 2) {
      if (right === 6) right = 5;
      for (var vert = 0; vert < n; vert++) for (var j = 0; j < 2; j++) {
        var x = right - j, up = ((right + 1) & 2) === 0, yy = up ? n - 1 - vert : vert;
        if (fn[yy][x]) continue;
        var dark = bit < total && ((cw[bit >>> 3] >>> (7 - (bit & 7))) & 1) === 1;
        bit++;
        m[yy][x] = dark !== MASKS[mask](x, yy);
      }
    }
    return m;
  }

  function penalty(m) {
    var n = m.length, p = 0, x, y, run, k;
    function line(get) {
      run = 1;
      for (k = 1; k < n; k++) { if (get(k) === get(k - 1)) { run++; if (run === 5) p += 3; else if (run > 5) p++; } else run = 1; }
    }
    for (y = 0; y < n; y++) line(function (i) { return m[y][i]; });
    for (x = 0; x < n; x++) line(function (i) { return m[i][x]; });
    for (y = 0; y < n - 1; y++) for (x = 0; x < n - 1; x++) { var c = m[y][x]; if (c === m[y][x + 1] && c === m[y + 1][x] && c === m[y + 1][x + 1]) p += 3; }
    var pat = [1, 0, 1, 1, 1, 0, 1], dark = 0;
    function has(get, i) { for (var q = 0; q < 7; q++) if ((get(i + q) ? 1 : 0) !== pat[q]) return false; return true; }
    function white(get, a, b) { for (var q = a; q < b; q++) if (q >= 0 && q < n && get(q)) return false; return true; }
    for (y = 0; y < n; y++) for (x = 0; x + 7 <= n; x++) { var g = function (i) { return m[y][i]; }; if (has(g, x) && (white(g, x - 4, x) || white(g, x + 7, x + 11))) p += 40; }
    for (x = 0; x < n; x++) for (y = 0; y + 7 <= n; y++) { var h = function (i) { return m[i][x]; }; if (has(h, y) && (white(h, y - 4, y) || white(h, y + 7, y + 11))) p += 40; }
    m.forEach(function (r) { r.forEach(function (c) { if (c) dark++; }); });
    p += Math.floor(Math.abs(dark * 20 - n * n * 10) / (n * n)) * 10;
    return p;
  }

  function encode(text) {
    var bytes = utf8(text), v = 1;
    while (v < V.length && dataCapacity(v) < bytes.length + 2) v++;
    if (v >= V.length) throw new Error('too long for this QR encoder');
    var cw = codewords(bytes, v), best = null, bestP = Infinity;
    for (var mask = 0; mask < 8; mask++) { var m = build(cw, v, mask), p = penalty(m); if (p < bestP) { bestP = p; best = m; } }
    return { size: best.length, get: function (x, y) { return !!(best[y] && best[y][x]); } };
  }

  function svgPath(qr, quiet) {
    var q = quiet == null ? 4 : quiet, d = '';
    for (var y = 0; y < qr.size; y++) {
      var x = 0;
      while (x < qr.size) {
        if (!qr.get(x, y)) { x++; continue; }
        var s = x; while (x < qr.size && qr.get(x, y)) x++;
        d += 'M' + (s + q) + ' ' + (y + q) + 'h' + (x - s) + 'v1h-' + (x - s) + 'z';
      }
    }
    return { d: d, size: qr.size + 2 * q };
  }

  var api = { encode: encode, svgPath: svgPath };
  if (typeof module === 'object' && module.exports) module.exports = api; else root.GRQR = api;
})(typeof self !== 'undefined' ? self : this);
