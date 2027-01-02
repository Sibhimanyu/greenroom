// The words and sums behind the recording page (docs/specs/lab-web.md LW8), without any page or network: times, the notes, transcript, log, web,
// activity and gaze files as Lab writes them (Lab/App), the timeline, keeping several players on one clock, and the heatmap (the same grid,
// blur and colours as Lab/App/LabHeatmapRules.swift). Runs under node too (test/player-rules.test.js).
"use strict";
(function (root) {
  const P = {};
  const isObject = (v) => !!v && typeof v === "object" && !Array.isArray(v);
  const list = (v) => (Array.isArray(v) ? v : []);
  const num = (v) => (typeof v === "number" && Number.isFinite(v) ? v : null);
  const text = (v, max) => (typeof v === "string" ? v.replace(/[\u0000-\u001f\u007f]/g, " ").trim().slice(0, max || 400) : "");
  const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
  const byTime = (a, b) => a.ms - b.ms;
  P.clamp = clamp;

  // ---- times
  const pad = (n) => String(n).padStart(2, "0");
  P.clock = (ms) => { const s = Math.floor(Math.max(0, Number(ms) || 0) / 1000), h = Math.floor(s / 3600); return (h ? h + ":" + pad(Math.floor(s / 60) % 60) : Math.floor(s / 60)) + ":" + pad(s % 60); };
  const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const dayMonth = (d, now) => d.getDate() + " " + MONTHS[d.getMonth()] + (d.getFullYear() === new Date(now).getFullYear() ? "" : " " + d.getFullYear());
  // "Thu 31 Dec, 10:12 AM"; short: "31 Dec". "" for nothing.
  const W = typeof require === "function" ? require("../upload-words") : root.LabUpload;
  P.day = (ms, now, short) => {
    if (!(Number(ms) > 0)) return "";
    const d = new Date(Number(ms));
    return short ? dayMonth(d, now) : DAYS[d.getDay()] + " " + dayMonth(d, now) + ", " + W.time(ms);
  };
  P.speedWord = (r) => String(r) + "\u00d7";
  P.SPEEDS = [0.5, 1, 1.5, 2];

  // ---- files: a JSON value, or one object a line (a log that never finished)
  P.parseLines = (s) => String(s || "").split("\n").map((l) => { try { return JSON.parse(l); } catch (_) { return null; } }).filter(isObject);
  P.parseJson = (s) => { try { return JSON.parse(String(s || "").replace(/^\uFEFF/, "")); } catch (_) { return null; } };
  P.events = (s) => {
    const j = P.parseJson(s);
    if (Array.isArray(j)) return j.filter(isObject);
    if (isObject(j) && Array.isArray(j.events)) return j.events.filter(isObject);
    return P.parseLines(s);
  };

  // ---- notes (notes.jsonl, one a line; the tag keys are LabTagRules.swift's)
  P.TAGS = [["confused", "Confused"], ["bug", "Bug"], ["quote", "Quote"], ["delight", "Delight"], ["moment", "Moment"], ["note", "Note"]];
  const TAG_NAME = Object.fromEntries(P.TAGS);
  // A note says which take it was timed in (`timedFrom`, the name the take's files have, "Take 2", which is also the take's name until somebody
  // gives it another). One that says nothing belongs to the only take there is. `author` is there on a note taken in a web session (CR17).
  P.notes = (s, takeName, takeCount, takeNo) => P.parseLines(s)
    .filter((n) => num(n.atMs) !== null && (n.timedFrom === takeName || n.timedFrom === "Take " + takeNo || (n.timedFrom === undefined && takeCount === 1)))
    .map((n, i) => {
      const tag = Object.hasOwn(TAG_NAME, n.tag) ? n.tag : "note";
      // `real`: it has an id of its own, so it can be asked to be deleted. `addedBy`: the marker of who added it on this page (LW12).
      return { id: text(n.id) || "note" + i, real: !!text(n.id), addedBy: text(n.addedBy, 80), ms: Math.max(0, n.atMs), text: text(n.text, 2000), by: text(n.author, 80), tag, name: (tag !== "note" && tag !== "moment" && text(n.tagName, 40)) || TAG_NAME[tag] };
    }).sort(byTime);
  // LW12: the owner deletes any note, somebody who can edit the ones they added. The server checks again.
  P.mayDeleteNote = (note, { mine, canEdit, you }) => !!note.real && (!!mine || (!!canEdit && !!you && note.addedBy === you));
  P.NOTE_MAX = 1000;
  // [{key, label, count}], "All" first. Empty when there is only one kind: a filter with one choice does nothing.
  P.noteFilters = (notes) => {
    const out = P.TAGS.map(([key]) => { const of = notes.filter((n) => n.tag === key); return of.length ? { key, label: of[of.length - 1].name, count: of.length } : null; }).filter(Boolean);
    return out.length > 1 ? [{ key: "all", label: "All", count: notes.length }, ...out] : [];
  };

  // ---- the transcript (Take N.transcript.json): the chosen tester's lines and the control room's
  P.ROOM = "Control room";
  P.transcript = (s, device, deviceCount) => {
    const j = P.parseJson(s);
    const all = list(j && j.segments).filter((x) => isObject(x) && num(x.startMs) !== null && text(x.text))
      .map((x) => ({ ms: Math.max(0, x.startMs), end: Math.max(x.startMs, num(x.endMs) || 0), who: text(x.speaker, 80), text: text(x.text, 2000) }));
    const mine = all.filter((x) => x.who === device || x.who === P.ROOM);
    // With one screen, a speaker named differently from the file is still that tester.
    return (deviceCount === 1 && !all.some((x) => x.who === device) ? all : mine).sort(byTime);
  };

  // ---- who spoke when: [{ms, end}]. The transcript names the screen; the log names machines by an id the page cannot match to a screen.
  P.voices = (lines, events, totalMs) => {
    const spans = [];
    if (lines.length) for (const l of lines) spans.push({ ms: l.ms, end: l.end });
    else {
      let open = null;
      for (const e of events.filter((x) => num(x.t) !== null).sort((a, b) => a.t - b.t)) {
        const p = isObject(e.payload) ? e.payload : {};
        if (e.kind === "tester.speech") spans.push({ ms: e.t, end: Math.max(e.t, num(p.endMs) || 0) });
        else if (e.kind === "talk.start") open = open === null ? e.t : open;
        else if (e.kind === "talk.end" && open !== null && p.reason !== "dropped") { spans.push({ ms: open, end: Math.max(open, e.t) }); open = null; }
      }
      if (open !== null) spans.push({ ms: open, end: Math.max(open, totalMs) });
    }
    return spans.filter((s) => s.ms < totalMs).sort(byTime);
  };

  // ---- activity: pages visited, clicks and keys, page problems (web.json, activity.json, events.json; LabWebTypes.swift)
  const address = (url, firstHost) => {
    const m = /^[a-z][a-z0-9+.-]*:\/\/([^/?#]*)([^?#]*)(#\/[^?]*)?/i.exec(text(url, 500));
    if (!m) return { host: "", words: "" };
    const host = m[1].replace(/^.*@/, "").replace(/^www\./, ""), path = (m[2] || "") + (m[3] || "");
    return { host, words: !firstHost ? host + (path === "/" ? "" : path) : host === firstHost ? path || "/" : host + path };
  };
  P.activity = ({ web, apps, raw }) => {
    const pages = [], inputs = [], problems = [];
    const events = P.events(web).filter((e) => num(e.t) !== null).sort((a, b) => a.t - b.t);
    let first = "", last = null;
    for (const e of events) {
      const el = isObject(e.el) ? e.el : {};
      if (e.kind === "visit.start") {
        const a = address(e.url, first);
        if (!first) first = a.host;
        const title = text(e.title, 120).replace(/^\(\d+\)\s*/, "");
        if (e.url !== last) pages.push({ ms: e.t, title: title || a.words || "A page", address: a.words });
        last = e.url;
      } else if (e.kind === "click") {
        const name = text(el.name, 80), what = name ? "\u201c" + name + "\u201d" : "";
        if (e.button === "key") inputs.push({ ms: e.t, text: "Used the keyboard on " + (what || "a " + (text(el.role || el.tag, 20) || "control")) });
        else inputs.push({ ms: e.t, text: what ? "Clicked " + what : "Clicked the page", click: true });
      } else if (e.kind === "health") {
        const status = num(e.status);
        if (e.what === "request") problems.push({ ms: e.t, text: "A request failed", detail: status !== null ? String(status) : text(e.error, 40) });
        else if (e.what === "script") problems.push({ ms: e.t, text: "Script error", detail: "" });
        else if (e.what === "load" && status !== null && status >= 400) problems.push({ ms: e.t, text: "A page failed to load", detail: String(status) });
        else if (e.what === "slow" && num(e.ms) !== null) problems.push({ ms: e.t, text: "The page froze", detail: (e.ms / 1000).toFixed(1) + " s" });
      }
    }
    // Clicks in other apps, when the machine said what was clicked.
    for (const a of P.events(apps)) {
      if (a.kind !== "element" || num(a.t) === null) continue;
      const name = text(a.name, 80);
      inputs.push({ ms: a.t, text: "Clicked " + (name ? "\u201c" + name + "\u201d" : "a " + (text(a.role, 20) || "control")) + (text(a.app, 40) ? " in " + text(a.app, 40) : ""), click: true });
    }
    // events.json: times in seconds. Its clicks are listed only when nothing above says what was clicked.
    const j = P.parseJson(raw) || {};
    if (!inputs.some((x) => x.click)) for (const c of list(j.clicks)) if (isObject(c) && num(c.t) !== null) inputs.push({ ms: Math.round(c.t * 1000), text: "Clicked", click: true });
    for (const k of list(j.keys)) if (isObject(k) && num(k.t) !== null && text(k.text, 30)) inputs.push({ ms: Math.round(k.t * 1000), text: "Pressed", key: text(k.text, 30) });
    inputs.sort(byTime);
    return { pages, inputs, problems, hasKeys: inputs.some((x) => x.key), empty: !pages.length && !inputs.length && !problems.length };
  };

  // ---- the row being watched: the last that started by a second from now (a row is jumped to a second early, LabSeekRules)
  P.LEAD = 1000;
  P.currentIndex = (rows, ms) => { let at = -1; for (let i = 0; i < rows.length; i++) if (rows[i].ms <= ms + P.LEAD) at = i; return at; };
  P.jumpTo = (ms) => Math.max(0, ms - P.LEAD);

  // ---- sections (LW8, LW9; `tasks` in the data): the watched device's own, seconds from the take's zero; `n` is the section's number
  P.tasks = (v, totalMs) => list(v).filter((t) => isObject(t) && text(t.name) && num(t.from) !== null && num(t.to) !== null && t.to > t.from && t.from * 1000 < totalMs)
    .map((t, i) => ({ no: Number.isInteger(t.n) && t.n >= 1 ? t.n : i + 1, name: text(t.name, 120), ms: Math.max(0, t.from * 1000), end: Math.min(totalMs, t.to * 1000) }));
  P.taskAt = (tasks, ms) => tasks.find((t) => ms >= t.ms && ms < t.end) || null;
  // One that was never named is "Section 2", said once.
  P.sectionWords = (t, between) => "Section " + t.no + (t.name === "Section " + t.no ? "" : between + t.name);
  P.sectionShort = (t) => (t.name === "Section " + t.no ? t.name : t.no + ". " + t.name);
  P.fraction = (ms, totalMs) => (totalMs > 0 ? clamp(ms / totalMs, 0, 1) : 0);

  // ---- one clock. A follower starts `offset` seconds after the take's zero; `t` is the take's time. What it should do now.
  P.DRIFT_SEEK = 0.3;
  P.DRIFT_NUDGE = 0.06;
  P.follow = ({ t, offset, duration, time, rate, playing }) => {
    const want = t - (offset || 0);
    const inside = want >= 0 && (!(duration > 0) || want < duration - 0.02);
    if (!inside) return { play: false, seek: null, rate };
    const drift = time - want;
    if (Math.abs(drift) > (playing ? P.DRIFT_SEEK : 0.04)) return { play: playing, seek: want, rate };
    return { play: playing, seek: null, rate: !playing || Math.abs(drift) <= P.DRIFT_NUDGE ? rate : rate * (drift > 0 ? 0.95 : 1.05) };
  };

  // ---- the camera box, kept inside the picture's box. x, y, w, h, W, H in pixels.
  P.keepInside = (x, y, w, h, W, H) => ({ x: clamp(x, 0, Math.max(0, W - w)), y: clamp(y, 0, Math.max(0, H - h)) });

  // ---- not uploaded yet (11f): only what the server says. cloud: {state, percent} or nothing.
  P.notReady = (cloud, owner, mine) => {
    const mac = mine ? "Your Mac" : owner ? owner + "\u2019s Mac" : "The owner\u2019s Mac";
    const state = (cloud && cloud.state) || "";
    const again = "This page checks again by itself.";
    if (state === "uploading") {
      const pct = num(cloud.percent);
      return { heading: "Still uploading", tag: "Uploading", percent: pct, words: mac + " is sending this recording" + (pct === null ? "" : ", " + Math.round(pct) + "% so far") + ". It plays here when the upload is done. " + again };
    }
    if (state === "pending") return { heading: "Waiting to upload", tag: "Waiting", percent: null, words: mac + " has not started sending this recording. It plays here when the upload is done. " + again };
    if (state === "failed" || state === "stale") return { heading: "Upload didn\u2019t finish", tag: "Not uploaded", percent: null, words: "Open Greenroom Lab on " + (mine ? "your Mac" : mac) + " to try the upload again. " + again };
    if (state === "canceled") return { heading: "Upload cancelled", tag: "Not uploaded", percent: null, words: "Upload it again from Greenroom Lab on " + (mine ? "your Mac" : mac) + ". " + again };
    return { heading: "Not uploaded yet", tag: "Not uploaded", percent: null, words: "The recording plays here once Greenroom Lab has finished uploading it. " + again };
  };

  // ---- heatmaps (LabHeatmapRules.swift)
  P.HEAT = [["clicks", "Clicks"], ["pointer", "Pointer"], ["gaze", "Gaze"]];
  // Each map's own colour, the live heatmap's (live-heat.js), used when more than one is on.
  P.TINT = { clicks: [228, 85, 59], pointer: [123, 79, 192], gaze: [22, 128, 168] };
  // Switches in any mix (LW12): `on` with `key` added or taken away, in the order of P.HEAT.
  P.heatSwitch = (on, key, yes) => P.HEAT.map((h) => h[0]).filter((k) => (k === key ? yes : on.includes(k)));
  P.heatWords = (on) => P.HEAT.filter((h) => on.includes(h[0])).map((h) => h[1].toLowerCase()).join(" and ");
  P.SIGMA = { clicks: 1.6, pointer: 2.0, gaze: 3.0 };
  P.COLUMNS = 64;
  P.DWELL_CAP = 2000;
  const unit = (v) => num(v) !== null && v >= 0 && v <= 1;
  // The answer of GET .../heat, keeping only what has the shape LW8 says.
  P.heat = (j) => {
    const rows = (v, n) => list(v).filter((r) => Array.isArray(r) && num(r[0]) !== null && unit(r[1]) && unit(r[2]) && (n < 4 || num(r[3]) !== null));
    return {
      places: list(j && j.places).filter((p) => isObject(p) && Array.isArray(p.spans)).map((p, i) => ({
        id: String(p.id), name: text(p.name, 120) || "Page " + (i + 1), stillMs: num(p.stillMs) || 0, clicks: num(p.clicks) || 0,
        spans: p.spans.filter((s) => Array.isArray(s) && num(s[0]) !== null && num(s[1]) !== null && s[1] > s[0]),
      })).filter((p) => p.spans.length),
      clicks: rows(j && j.clicks, 3).map((r) => ({ ms: r[0], x: r[1], y: r[2], w: 1 })),
      pointer: rows(j && j.pointer, 4).map((r) => ({ ms: r[0], x: r[1], y: r[2], w: r[3] })),
      inputOff: !!(j && j.inputOff),
    };
  };
  // LW12: the three maps, always all three; one with nothing to draw says why and cannot be chosen.
  // o: {heat (P.heat() or null), error ("" | "loading" | "large" | "failed"), gaze (P.gaze()), calibrated, web (recorded from the web)}
  // -> [{key, label, ok, hint}]
  P.heatModes = (o) => P.HEAT.map(([key, label]) => {
    const out = (ok, hint) => ({ key, label, ok, hint });
    if (key === "gaze") {
      const g = o.gaze;
      if (g && g.points.length) return out(true, "Where they looked. " + (g.error === null ? "Not calibrated, so not reliable" : "Error about " + Math.round(g.error) + "% of the width"));
      if (o.error === "loading") return out(false, "Loading\u2026");
      if (!o.calibrated) return out(false, "Eyes were not calibrated");
      return out(false, o.web ? "Gaze is not worked out for recordings made on the web yet" : "Gaze has not been worked out for this recording");
    }
    if (o.error === "loading") return out(false, "Loading\u2026");
    if (o.error === "large") return out(false, "Too large to draw here");
    if (o.error || !o.heat) return out(false, o.error ? "Couldn\u2019t be loaded" : key === "clicks" ? "No clicks were recorded" : "The pointer was not recorded");
    const n = o.heat[key].length;
    if (!n) return out(false, key === "clicks" ? "No clicks were recorded" : "The pointer was not recorded");
    return out(true, key === "clicks" ? n + (n === 1 ? " click" : " clicks") : "Where the pointer rested");
  });
  P.calibrated = (events) => events.some((e) => e.kind === "gaze.calibration");
  // The page on screen at `ms` (a website test), or null.
  P.placeAt = (places, ms) => places.find((p) => p.spans.some((s) => ms >= s[0] && ms < s[1])) || null;
  P.stayed = (place) => place.spans.reduce((n, s) => n + s[1] - s[0], 0);
  // Gaze (Take N.<Device>.gaze.json): parallel arrays; each sample weighs the seconds until the next, at most two.
  P.gaze = (s) => {
    const j = P.parseJson(s);
    if (!j || !Array.isArray(j.t) || !Array.isArray(j.x) || !Array.isArray(j.y) || j.t.length !== j.x.length || j.t.length !== j.y.length) return { points: [], error: null, honest: true, basic: false };
    const points = [];
    j.t.forEach((t, i) => {
      if (num(t) === null || !unit(j.x[i]) || !unit(j.y[i])) return;
      const to = Math.min(i + 1 < j.t.length ? j.t[i + 1] : t + 100, t + P.DWELL_CAP);
      if (to > t) points.push({ ms: t, x: j.x[i], y: j.y[i], w: (to - t) / 1000 });
    });
    const c = isObject(j.calibration) ? j.calibration : null;
    return { points, error: c ? num(c.errorPercent) : null, honest: !!c && num(c.honestErrorPercent) !== null, basic: j.method === "vision" };
  };
  P.gazeNote = (g) => {
    if (g.error === null) return { text: "This take was not calibrated, so the gaze map is not reliable.", warn: true };
    let words = "Gaze error about " + Math.round(g.error) + "% of the screen\u2019s width" + (g.honest ? ", checked on calibration dots left out of the fit." : ", measured on the calibration dots themselves. The real error is larger.");
    if (g.basic) words += " Basic method: no gaze model read this take.";
    return g.error > 15 ? { text: words + " That is large: read the map as a rough guide only.", warn: true } : { text: words, warn: false };
  };
  // The points of one map: of one place when there are places, and only up to `upTo` ms when given.
  P.heatPoints = (points, place, upTo) => points.filter((p) => (upTo === null || upTo === undefined || p.ms <= upTo) && (!place || place.spans.some((s) => p.ms >= s[0] && p.ms < s[1])));
  P.gridSize = (aspect) => { const a = Number.isFinite(aspect) && aspect > 0.2 ? aspect : 16 / 9; return { columns: P.COLUMNS, rows: Math.max(1, Math.round(P.COLUMNS / a)) }; };
  P.bin = (points, columns, rows) => {
    const cells = new Float32Array(columns * rows);
    for (const p of points) if (p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1 && p.w > 0) cells[Math.min(rows - 1, Math.floor(p.y * rows)) * columns + Math.min(columns - 1, Math.floor(p.x * columns))] += p.w;
    return cells;
  };
  // A separable Gaussian, `sigma` in cells; nothing leaks in from outside the screen.
  P.blur = (cells, columns, rows, sigma) => {
    const radius = Math.max(1, Math.ceil(sigma * 3));
    const kernel = [];
    for (let k = -radius; k <= radius; k++) kernel.push(Math.exp(-(k * k) / (2 * sigma * sigma)));
    const total = kernel.reduce((a, b) => a + b, 0);
    const pass = (from, dc, dr) => {
      const out = new Float32Array(from.length);
      for (let r = 0; r < rows; r++) for (let c = 0; c < columns; c++) {
        let acc = 0;
        for (let k = -radius; k <= radius; k++) {
          const cc = c + k * dc, rr = r + k * dr;
          if (cc >= 0 && cc < columns && rr >= 0 && rr < rows) acc += from[rr * columns + cc] * kernel[k + radius];
        }
        out[r * columns + c] = acc / total;
      }
      return out;
    };
    return pass(pass(cells, 1, 0), 0, 1);
  };
  P.grid = (points, aspect, sigma) => {
    const { columns, rows } = P.gridSize(aspect);
    const values = P.blur(P.bin(points, columns, rows), columns, rows, sigma);
    let peak = 0;
    for (const v of values) if (v > peak) peak = v;
    for (let i = 0; i < values.length; i++) values[i] = peak > 0 ? values[i] / peak : 0;
    return { columns, rows, values, empty: !(peak > 0) };
  };
  // More cells, each between its neighbours, so a stretched map shows none.
  P.upsample = (grid, factor) => {
    const columns = grid.columns * factor, rows = grid.rows * factor, values = new Float32Array(columns * rows);
    const span = (i, count) => { const at = clamp((i + 0.5) / factor - 0.5, 0, count - 1), low = Math.floor(at); return [low, Math.min(low + 1, count - 1), at - low]; };
    for (let r = 0; r < rows; r++) {
      const [top, bottom, down] = span(r, grid.rows);
      for (let c = 0; c < columns; c++) {
        const [left, right, across] = span(c, grid.columns);
        const a = grid.values[top * grid.columns + left] * (1 - across) + grid.values[top * grid.columns + right] * across;
        const b = grid.values[bottom * grid.columns + left] * (1 - across) + grid.values[bottom * grid.columns + right] * across;
        values[r * columns + c] = a * (1 - down) + b * down;
      }
    }
    return { columns, rows, values, empty: grid.empty };
  };
  // The ramp: clear, violet, rose, coral, cream. [at, r, g, b, a].
  P.STOPS = [[0, 0.357, 0.165, 0.525, 0], [0.25, 0.357, 0.165, 0.525, 0.43], [0.55, 0.839, 0.271, 0.478, 0.67], [0.8, 1, 0.549, 0.353, 0.8], [1, 1, 0.886, 0.698, 0.9]];
  P.color = (value) => {
    const v = clamp(value, 0, 1), S = P.STOPS;
    if (v < 0.03) return [S[0][1], S[0][2], S[0][3], 0];
    for (let i = 1; i < S.length; i++) if (v <= S[i][0]) {
      const a = S[i - 1], b = S[i], f = (v - a[0]) / (b[0] - a[0]);
      return [1, 2, 3, 4].map((k) => a[k] + (b[k] - a[k]) * f);
    }
    return S[S.length - 1].slice(1);
  };
  // The picture's file name and the line printed on it.
  // `mode`: one, or those on together.
  const heatWord = (mode) => (Array.isArray(mode) ? mode : [mode]).map((m) => (P.HEAT.find((h) => h[0] === m) || ["", "Heat"])[1]).join(" and ");
  P.exportName = (take, device, mode, place) => [take, device, heatWord(mode) + ([].concat(mode).includes("gaze") ? " (Experimental)" : ""), "heatmap", place].filter(Boolean).join(" ").replace(/[/:\\\u0000-\u001f\u007f]/g, "-") + ".png";
  P.caption = (take, device, mode, place) => [take, device, heatWord(mode) + " heatmap", place, [].concat(mode).includes("gaze") ? "Experimental" : ""].filter(Boolean).join(" \u00b7 ");

  if (typeof module === "object" && module.exports) module.exports = P;
  else root.LabPlayerRules = P;
})(typeof window === "object" ? window : globalThis);
