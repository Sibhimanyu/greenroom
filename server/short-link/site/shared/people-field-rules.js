// The pure rules of the people picker's box (docs/specs/people-picker.md P14 to P18): which rows the drop-down shows, what a key does,
// how typed text turns into chips. No DOM, so node tests them (server/questions/test/people-field.test.js). The component is people-field.js.
"use strict";
(function (root) {
  const EMAIL_RE = /^[^\s@,;<>()]+@[^\s@,;<>()]+\.[^\s@,;<>()]+$/;
  const norm = (v) => String(v || "").trim().toLowerCase();
  const isEmail = (v) => EMAIL_RE.test(String(v || "").trim()) && String(v).trim().length <= 254;
  const DEBOUNCE_MS = 200;

  // "Ada Lovelace" -> "AL", "ada" -> "AD", no name -> the first letter of the email.
  const initials = (name, email) => {
    const words = String(name || "").trim().split(/\s+/).filter(Boolean);
    if (words.length >= 2) return (words[0][0] + words[words.length - 1][0]).toUpperCase();
    if (words.length === 1) return words[0].slice(0, 2).toUpperCase();
    const e = String(email || "").trim();
    return e ? e[0].toUpperCase() : "?";
  };
  const tone = (s) => { let h = 0; for (const c of String(s || "")) h = (h * 31 + c.charCodeAt(0)) >>> 0; return h % 3; };

  // P16: typed or pasted text -> {emails: the finished addresses, rest: what stays in the box}. A separator (comma, semicolon, space,
  // new line) finishes the word before it. A finished word that is not an email stays in the box so it can be fixed.
  function chipsFromText(text) {
    const s = String(text || "");
    const parts = s.split(/[,;\s]+/);
    const endsOpen = !/[,;\s]$/.test(s);
    const last = endsOpen ? parts.pop() : "";
    const emails = [], keep = [];
    for (const w of parts) { if (!w) continue; if (isEmail(w)) emails.push(w.toLowerCase()); else keep.push(w); }
    return { emails, rest: keep.concat(last ? [last] : []).join(" ") };
  }

  // P14, P17, P18: the rows under the box, top to bottom.
  //   {kind:'add', email} (a full email nobody suggested), {kind:'person', email, name, recent}, {kind:'connect'}.
  // `chips` are emails already in the box; they are not offered again. `org` is the server's word for the organisation.
  function rowsFor({ text, people, chips, org }) {
    const typed = String(text || "").trim();
    const have = new Set((chips || []).map(norm));
    const rows = [];
    const list = (people || []).filter((p) => p && p.email && !have.has(norm(p.email)));
    if (isEmail(typed) && !have.has(norm(typed)) && !list.some((p) => norm(p.email) === norm(typed))) rows.push({ kind: "add", email: typed.toLowerCase() });
    for (const p of list) rows.push({ kind: "person", email: norm(p.email), name: p.name || "", recent: p.source === "recent", zuid: /^[0-9]{3,24}$/.test(String(p.zuid || "")) ? String(p.zuid) : "" });
    const connect = org === "needs_connect" || org === "needs_reconnect";
    if (connect) rows.push({ kind: "connect", reconnect: org === "needs_reconnect" });
    // P22: focused, nothing typed, nobody recent and nothing to connect: one line that says what to do. It is never picked.
    if (!typed && !rows.length) rows.push({ kind: "hint" });
    return rows;
  }
  const PLACEHOLDER = "Add people by name";
  const CONNECT_TEXT = "Connect WorkDrive to search your organisation";
  const RECONNECT_TEXT = "Reconnect WorkDrive to search your organisation";
  const HINT_TEXT = "Type a name to find someone in your organisation, or paste an email address";
  // The rows a key can land on: a hint row is only text (P22). Hints always come last, so row numbers below this count are the pickable ones.
  const pickableCount = (rows) => (rows || []).filter((r) => r.kind !== "hint").length;
  const rowLabel = (row) => (row.kind === "hint" ? HINT_TEXT : row.kind === "add" ? "Add " + row.email : row.kind === "connect" ? (row.reconnect ? RECONNECT_TEXT : CONNECT_TEXT) : (row.name ? row.name + ", " : "") + row.email + (row.recent ? ", recent" : ""));

  // P15: what a key does. state {open, active (-1 for none), count (pickable rows only, see pickableCount), text, chips (how many), multi}. Returns
  //   {type: 'move', active} | {type: 'pick'} | {type: 'close'} | {type: 'open', active} | {type: 'removeChip'} | {type: 'none'}
  // 'none' means the key keeps its normal job (Enter submits the form, Tab moves on).
  function keyAction(s, key, shift) {
    const n = Number(s.count) || 0, a = Number.isInteger(s.active) ? s.active : -1;
    if (key === "ArrowDown") {
      if (!n) return { type: "none" };
      if (!s.open) return { type: "open", active: 0 };
      return { type: "move", active: a + 1 >= n ? 0 : a + 1 };
    }
    if (key === "ArrowUp") {
      if (!n) return { type: "none" };
      if (!s.open) return { type: "open", active: n - 1 };
      return { type: "move", active: a <= 0 ? n - 1 : a - 1 };
    }
    if (key === "Enter" || (key === "Tab" && !shift)) return s.open && a >= 0 && a < n ? { type: "pick" } : { type: "none" };
    if (key === "Escape") return s.open ? { type: "close" } : { type: "none" };
    if (key === "Backspace") return s.multi && !String(s.text || "") && s.chips > 0 ? { type: "removeChip" } : { type: "none" };
    return { type: "none" };
  }

  // The value the page reads: every chip and the text left in the box, as the comma list the existing parsing expects.
  const valueOf = (chips, text) => (chips || []).concat(String(text || "").trim() ? [String(text).trim()] : []).join(", ");

  // The call for a text (P1, P6): the same route for recent (short text) and search.
  const searchPath = (text) => "/api/directory/search?q=" + encodeURIComponent(String(text || "").trim().slice(0, 60));

  // Safari, Chrome and the password managers read the placeholder, the label and the name for words like "email" and then offer saved
  // logins in the box. The words a caller passes are cleaned of them: "Add people by name or email" -> "Add people by name", "Email" -> "Person".
  const plainText = (t, fallback) => { const s = String(t == null ? "" : t).replace(/\s*\b(?:or\s+)?e-?mail(?:\s+address(?:es)?)?\b/gi, "").replace(/\s+/g, " ").trim(); return s || fallback; };
  const api = { plainText, DEBOUNCE_MS, isEmail, norm, initials, tone, chipsFromText, rowsFor, rowLabel, keyAction, valueOf, searchPath, pickableCount, HINT_TEXT, PLACEHOLDER, CONNECT_TEXT, RECONNECT_TEXT };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.PeopleFieldRules = api;
})(typeof window !== "undefined" ? window : globalThis);
