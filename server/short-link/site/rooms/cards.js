// Your rooms on the web (/rooms/, /rooms/setup/, /rooms/get/): every decision and word, as data. No DOM, no network, no
// clock of its own, so it runs under node too (server/questions/test/rooms-cards-web.test.js). A room is a "card": what
// means the same on any Mac, `{v, name, fields}`. The sections, rows, choices and presets come from catalogue.json, which
// the Mac writes; nothing here names a setting that is not in it (but `ownLayouts`, which only a Mac can draw).
"use strict";
(function (root) {
  const C = {};

  // ---------- where the page is
  C.ROOM = /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/;
  C.setupTarget = (hash) => {
    if (hash === "#new") return { kind: "new" };
    const id = String(hash || "").slice(1).toUpperCase();
    return C.ROOM.test(id) ? { kind: "room", id } : null;
  };
  C.token = (hash) => { const m = /^#([A-Za-z0-9_-]{16,64})$/.exec(hash || ""); return m ? m[1] : ""; };
  C.setupHref = (id) => "/rooms/setup/#" + id;
  // "Open Greenroom" opens the app that goes with this service: Greenroom Rooms (development builds) for the
  // Development one and a server on this Mac, Greenroom for every other address.
  C.scheme = (host) => (/\.development\.|^(localhost|127\.0\.0\.1|\[::1\])$/.test(host || "") ? "greenroom-rooms" : "greenroom");
  C.openHref = (id, host = root.location && root.location.hostname) => C.scheme(host) + "://room?id=" + encodeURIComponent(id);

  // ---------- a card as it comes (an object, or its JSON)
  C.card = (raw) => {
    let c = raw;
    if (typeof c === "string") { try { c = JSON.parse(c); } catch (_) { c = null; } }
    c = c && typeof c === "object" ? c : {};
    const fields = c.fields && typeof c.fields === "object" ? c.fields : {};
    return { v: 1, name: typeof c.name === "string" ? c.name : "", fields };
  };
  // Your own room: first in every list.
  C.personal = (card) => !!card && card.fields.personal === true;
  C.OWN = "Your own room";
  C.name = (name) => String(name || "").replace(/\s+/g, " ").trim().slice(0, 80);
  C.title = (name) => C.name(name) || "A room";

  // ---------- what is on the page
  const rows = (cat) => ((cat && cat.sections) || []).flatMap((s) => s.rows || []);
  // A switch nobody chose is off.
  const is = (fields, field, want) => (typeof want === "boolean" ? (fields[field] === true) === want : fields[field] === want);
  // Rows and choices alike may wait for another field: then they are there only when they can matter.
  // `ifKept`: only a room that has it is asked.
  C.shown = (row, fields) => (!row.only || is(fields, row.only.field, row.only.is)) && (!row.ifKept || fields[row.field] !== undefined);
  // The card's value, else what the Mac does without one (`default`), else nothing: not chosen.
  C.value = (row, fields) => (fields[row.field] !== undefined ? fields[row.field] : row.default);
  C.on = (row, fields) => C.value(row, fields) === true;
  // The line under a switch: with another one for off, the first is for on.
  C.under = (row, on) => (on || row.offLine === undefined ? row.line || "" : row.offLine);
  C.sections = (cat, fields) => ((cat && cat.sections) || [])
    .map((s) => ({ id: s.id, title: s.title, rows: (s.rows || []).filter((r) => C.shown(r, fields)) }))
    .filter((s) => s.rows.length);

  // The host's own layouts, as the Mac saves them. One with the code to ask on it is for the audience screen alone.
  C.own = (fields) => (Array.isArray(fields.ownLayouts) ? fields.ownLayouts : [])
    .filter((l) => l && typeof l.id === "string" && Array.isArray(l.parts))
    .map((l) => ({
      value: "own:" + l.id, title: String(l.name || "My layout"), own: true,
      code: l.parts.some((p) => p && p.role === "code"),
      parts: l.parts.filter((p) => p && p.rect).map((p) => Object.assign({ kind: p.role === "screen" ? "screen" : undefined, round: p.shape === "circle" }, p.rect)),
    }));
  C.choices = (row, fields) => {
    // A choice marked `ifKept` is offered only to a room that has it already (a Mac's own picture, say).
    const base = (row.choices || []).filter((c) => C.shown({ only: c.only }, fields) && (!c.ifKept || C.same(c.value, fields[row.field])));
    if (!row.own) return base;
    return base.concat(C.own(fields).filter((l) => row.field !== "recordingLayout" || !l.code));
  };
  C.same = (a, b) => a === b || (a !== undefined && b !== undefined && String(a) === String(b));
  // The choice the card has, or null: not chosen, or one this page cannot name.
  C.chosen = (row, fields) => C.choices(row, fields).find((c) => C.same(c.value, C.value(row, fields))) || null;
  C.list = (row, fields) => { const v = C.value(row, fields); return Array.isArray(v) ? v : []; };
  // What a choice sends. The audience layout says it all, so the older list of parts goes with it.
  C.choose = (row, value) => (row.field === "audienceLayout" ? { [row.field]: value, audienceParts: null } : { [row.field]: value });
  // A "many" row with one choice pressed: the catalogue's order, then anything this page does not know, kept.
  C.toggled = (row, fields, value) => {
    const now = C.list(row, fields);
    const on = new Set(now);
    if (on.has(value)) on.delete(value); else on.add(value);
    const known = (row.choices || []).map((c) => c.value);   // every one, shown or not: a hidden one is not lost
    return known.filter((v) => on.has(v)).concat(now.filter((v) => !known.includes(v) && on.has(v)));
  };
  // Layouts of one plain box look alike, so each says what it is with a mark.
  const MARKS = { room: "eye", audience: "eye", recording: "record", justMe: "person", "parts:people": "", "parts:chat": "chat", "parts:questions": "question", "parts:picture": "picture" };
  C.mark = (value) => MARKS[value] || "";
  // A segment is narrow: seconds are short there, as on the Mac.
  C.segTitle = (row, c) => (row.field === "countdown" && Number(c.value) > 0 ? c.value + " s" : c.title);
  // How a choice is asked: two to four short ones side by side, else a list.
  C.segments = (choices) => choices.length <= 4 && choices.reduce((n, c) => n + String(c.title).length, 0) <= 40;

  // A strip shows four layouts; the rest are behind "More". The chosen one is always among the four.
  C.STRIP = { audienceLayout: ["parts:sharedScreen", "parts:chat,sharedScreen", "parts:people,sharedScreen", "parts:people"], recordingLayout: ["auto", "screenAndSpeaker", "sideBySide", "activeSpeaker"] };
  C.strip = (choices, field, chosen) => {
    const first = C.STRIP[field] || [];
    const shown = first.map((v) => choices.find((c) => C.same(c.value, v))).filter(Boolean);
    for (const c of choices) if (shown.length < 4 && !shown.includes(c)) shown.push(c);
    const now = choices.find((c) => C.same(c.value, chosen));
    if (now && !shown.includes(now)) shown[shown.length - 1] = now;
    return { shown, rest: choices.filter((c) => !shown.includes(c)) };
  };
  // Where each row of the catalogue is drawn on the setup page. Anything not named is under "More settings".
  C.PLACED = ["audienceScreen", "audienceLayout", "separateRecording", "recordingLayout", "background"];

  // ---------- what a room has, in words
  C.FOOT = "Cameras, microphones and screens are picked on your Mac.";
  C.NOTHING = "Nothing chosen yet";
  // A switch that is on by itself is said only when somebody turned it off.
  const switchWords = (row, fields) => (row.default === true ? (C.on(row, fields) ? "" : row.offTitle || "") : C.on(row, fields) ? row.title : "");
  const chosenWords = (row, fields) => {
    if (row.kind === "switch") return switchWords(row, fields);
    if (row.kind === "many") {
      const on = (row.choices || []).filter((c) => C.list(row, fields).includes(c.value)).map((c) => c.title);
      return on.length ? row.title + ": " + on.join(", ") : "";
    }
    const c = C.chosen(row, fields);
    // A two-way choice of yes or no: said only when somebody chose "no"; with "yes" the rows it brings say it.
    if (c && typeof c.value === "boolean") return c.value || fields[row.field] === undefined ? "" : c.title;
    // A layout's name says enough by itself.
    return !c ? "" : row.kind === "layout" ? c.title : row.title + ": " + c.title;
  };
  // One line on the room's card in the list: how it records, then what is switched on.
  C.line = (card, cat) => {
    const f = card.fields, out = [];
    const layout = rows(cat).find((r) => r.field === "recordingLayout");
    const picked = layout && C.shown(layout, f) && C.chosen(layout, f);
    if (picked) out.push("Records " + picked.title);
    for (const r of rows(cat)) {
      if (r.kind !== "switch" || r.field === "separateRecording" || r.field === "includeMe" || !C.shown(r, f)) continue;
      if (switchWords(r, f)) out.push(switchWords(r, f));
    }
    return out.slice(0, 4).join(" \u00B7 ") || C.NOTHING;
  };
  // The few words under a room's photo: what it records, and who takes part.
  // A layout is called what the Mac calls it (catalogue.json); without the catalogue, the same words.
  const LAYOUTS = { auto: "Auto", audience: "Same as audience screen", activeSpeaker: "Active speaker", screenAndSpeaker: "Screen + speaker", sideBySide: "Side by side", everyone: "Gallery", screenOnly: "Screen only", justMe: "Just me", screenAndMe: "Screen + me", meCorner: "Me in the corner" };
  const records = (value, cat) => {
    const row = rows(cat).find((r) => r.field === "recordingLayout");
    const c = row && (row.choices || []).find((x) => x.value === value);
    return c ? c.title : LAYOUTS[value];
  };
  C.blurb = (card, cat) => {
    const f = card.fields, first = (f.separateRecording === true && records(f.recordingLayout, cat)) || (f.shareOnOpen === true ? "Shares your screen" : "");
    const also = f.questions === true ? "with questions" : f.guests === true ? "people can join" : f.recordOnOpen === true ? "records on opening" : "";
    if (first) return also ? first + ", " + also : first;
    return also ? also.charAt(0).toUpperCase() + also.slice(1) : C.personal(card) ? C.OWN : C.NOTHING;
  };
  // A few lines for somebody who is about to take a copy: one per section that has something.
  C.summary = (card, cat) => {
    const lines = [];
    for (const s of C.sections(cat, card.fields)) {
      let words = s.rows.map((r) => chosenWords(r, card.fields)).filter(Boolean);
      if (words.length > 1) words = words.filter((w) => w !== s.title);
      if (words.length) lines.push({ title: s.title, text: words.join(" \u00B7 ") });
    }
    const own = C.own(card.fields).length;
    if (own) lines.push({ title: "Your own layouts", text: own === 1 ? "1 layout" : own + " layouts" });
    return lines;
  };

  // ---------- the list: newest change first. An open room shows only in Open now: the Mac says which saved room it is
  // (`saved`). A Mac that does not say is matched by name, one card for each open room of that name.
  C.rooms = (cards, open, cat) => {
    const taken = {}, here = new Set();
    for (const r of open || []) {
      const n = C.name(r.title);
      if (r.saved) here.add(r.saved);
      else if (n) taken[n] = (taken[n] || 0) + 1;
    }
    return (cards || []).filter((c) => c && C.ROOM.test(c.room))
      .sort((a, b) => C.personal(C.card(b.card)) - C.personal(C.card(a.card)) || (b.updated || 0) - (a.updated || 0) || C.name(C.card(a.card).name).localeCompare(C.name(C.card(b.card).name)))
      .map((c) => ({ id: c.room, card: C.card(c.card), shared: !!c.shared }))
      .filter((c) => !here.has(c.id))
      .filter((c) => { const n = C.name(c.card.name); if (!taken[n]) return true; taken[n] -= 1; return false; })
      .map((c) => ({ id: c.id, title: C.title(c.card.name), line: C.personal(c.card) && (!cat || C.line(c.card, cat) === C.NOTHING) ? C.OWN : cat ? C.line(c.card, cat) : "", shared: c.shared, href: C.setupHref(c.id) }));
  };
  C.NO_ROOMS = "Your rooms show here once your Mac is signed in.";

  // ---------- the new room's tiles
  // The photo each ready-made room is chosen by, and what it does. One this page does not know is drawn instead.
  const PRESETS = {
    teaching: ["chalkboard", "Shares your screen and records you with it."],
    interview: ["two-armchairs", "Invites people in and records you side by side."],
    panel: ["round-table", "Invites people in and records everyone."],
    demo: ["laptop", "Shares your screen and records just that."],
    justMe: ["microphone", "You alone, recorded. Nobody joins."],
    empty: ["empty-tray", "Nothing chosen. Set it up yourself."],
  };
  // A background that is a picture has a small copy here (`bg-wood`); any other value has none.
  C.background = (value) => (/^bg-[a-z0-9-]{1,30}$/.test(value) ? "/shared/pictures/" + value + ".webp" : "");
  C.presets = (cat) => ((cat && cat.presets) || []).map((p) => {
    const layout = rows(cat).find((r) => r.field === "recordingLayout");
    const word = p.fields && p.fields.recordingLayout;   // none chosen: nothing to draw but "start here"
    const c = layout && word && C.chosen(layout, p.fields);
    return { id: p.id, title: p.title, name: p.name || p.title, fields: p.fields || {}, parts: (c && c.parts) || [], mark: c ? C.mark(word) : "plus",
      picture: (PRESETS[p.id] || [""])[0], line: (PRESETS[p.id] || ["", ""])[1] };
  });

  // ---------- saving: each change at once, never lost. `rev` 0: the room is not made yet.
  // {room, rev, card (the service's), pending {set, name}, flight, tries, note, error}
  const none = () => ({ set: {}, name: null });
  const has = (p) => !!p && (p.name !== null || Object.keys(p.set).length > 0);
  const merge = (under, over) => ({ set: Object.assign({}, under.set, over.set), name: over.name !== null ? over.name : under.name });
  const lay = (card, p) => {
    if (!p) return card;
    const fields = Object.assign({}, card.fields);
    for (const [k, v] of Object.entries(p.set)) { if (v === null) delete fields[k]; else fields[k] = v; }
    return { v: 1, name: p.name !== null ? p.name : card.name, fields };
  };
  C.saver = (room, card, rev) => ({ room, rev: rev || 0, card: C.card(card), pending: none(), flight: null, tries: 0, note: "", error: "" });
  // What the page shows: the service's card with what is on its way laid over it.
  C.view = (s) => lay(lay(s.card, s.flight), s.pending);
  C.unsaved = (s) => has(s.pending) || has(s.flight);
  C.kept = (s) => merge(s.flight || none(), s.pending);
  C.edit = (s, set, name) => Object.assign({}, s, { pending: merge(s.pending, { set: set || {}, name: name === undefined ? null : name }), error: "", note: s.note === "gone" || s.note === "signin" || s.note === "offline" ? s.note : "saving" });
  // The next thing to send, or null: one at a time.
  C.next = (s) => {
    if (s.flight || s.note === "gone" || s.note === "signin") return { state: s, body: null };
    if (!has(s.pending) && s.rev > 0) return { state: s, body: null };
    if (!has(s.pending) && !C.view(s).name) return { state: s, body: null };
    const flight = s.pending, state = Object.assign({}, s, { flight, pending: none() });
    const body = { room: s.room, base: s.rev, set: Object.assign({}, flight.set) };
    if (s.rev === 0) { const v = C.view(state); body.set = v.fields; body.name = v.name; }
    else if (flight.name !== null) body.name = flight.name;
    return { state, body };
  };
  C.RETRY_MAX = 30000;
  // The answer to what was sent. `wait`: send again after this long.
  C.answered = (s, status, body) => {
    const b = body || {}, back = Object.assign({}, s, { flight: null });
    if (status === 200 && b.rev) {
      back.rev = b.rev;
      back.card = b.card ? C.card(b.card) : lay(s.card, s.flight);
      back.tries = 0;
      back.note = has(back.pending) ? "saving" : "saved";
      back.error = "";
      return { state: back, wait: has(back.pending) ? 0 : null };
    }
    // Deleted, or taken off the web: it is not made again from here.
    if (status === 410 || (status === 404 && s.rev > 0)) return { state: Object.assign(back, { pending: none(), note: "gone" }), wait: null };
    back.pending = merge(s.flight || none(), s.pending);
    if (status === 401) return { state: Object.assign(back, { note: "signin" }), wait: null };
    if (status === 0 || status === 429 || status >= 500) {
      back.tries = s.tries + 1;
      back.note = "offline";
      return { state: back, wait: b.retryMs || Math.min(C.RETRY_MAX, 2000 * Math.pow(2, back.tries - 1)) };
    }
    // Refused: what was sent is dropped and said; what was changed since stays.
    back.pending = s.pending;
    back.note = "refused";
    back.error = String(b.error || "That could not be saved.");
    return { state: back, wait: has(back.pending) ? 0 : null };
  };
  // A fresh list from the service: a newer card is taken, with anything not yet sent still on top.
  C.refresh = (s, list) => {
    if (s.flight || !list) return s;
    const c = (list.cards || []).find((x) => x.room === s.room);
    // Not in the list any more, though it was there: deleted, or Control from the web turned off.
    if ((list.gone || []).includes(s.room) || (!c && s.rev > 0)) return Object.assign({}, s, { note: "gone", pending: none() });
    return c && c.rev > s.rev ? Object.assign({}, s, { card: C.card(c.card), rev: c.rev }) : s;
  };
  C.GONE = { title: "This room is no longer on the web", text: "It was deleted on your Mac, or \u201CControl from the web\u201D was turned off for it." };
  C.statusWords = (s) => (s.note === "saving" ? "Saving\u2026" : s.note === "saved" ? "Saved" : s.note === "offline" ? "Not saved yet. Trying again." : s.note === "refused" ? s.error : "");

  // ---------- sharing
  C.SHARE_LINE = "They get their own copy. Your meeting link, cameras and pictures are not in it.";
  C.SHARED_LINE = "This room has a link. It is shown only when it is made.";
  const ask = (title, text, words) => ({ title, text, presses: [{ words, kind: "destructive" }, { words: "Cancel", kind: "wayOut" }] });
  C.PROMPTS = {
    stopSharing: () => ask("Stop sharing this room?", "The link stops working. Anyone who added the room keeps their copy.", "Stop sharing"),
    newLink: () => ask("Make a new link?", "The link you shared before stops working.", "Make a new link"),
  };

  // ---------- taking a copy
  C.addAnswer = (status, body) => {
    const b = body || {};
    if (status === 200 && b.room) return { view: "added", room: b.room };
    if (status === 401) return { view: "signin" };
    if (status === 404) return { view: "stopped" };
    if (status === 0) return { view: "again", text: "Can\u2019t reach Greenroom. Check your connection." };
    if (status === 429 || status >= 500) return { view: "again", text: "Greenroom is busy. Try again in a moment." };
    return { view: "again", text: String(b.error || "That did not work. Try again.") };
  };
  C.STOPPED = { title: "This link has stopped working", text: "Ask whoever sent it for a new one." };

  if (typeof module !== "undefined" && module.exports) module.exports = C;
  else root.RoomsCards = C;
})(typeof window !== "undefined" ? window : globalThis);
