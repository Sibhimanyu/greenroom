// Joining on the web, the decisions only: code -> what it is for -> present or ask, what a tab may carry from before, and which
// network answer still counts. No DOM, no network. Browser: window.GreenroomFlow. Node: require() (join-page.test.js).
"use strict";
(function (root) {
  const Flow = {};
  const CODE = /^[0-9]{6}$/;

  // What GET /api/questions/code/:code calls it -> the page it opens. "team" is the server's old word for the presenter code.
  Flow.route = (kind) => (kind === "audience" ? "ask" : kind === "presenter" || kind === "team" ? "present" : null);
  Flow.path = (page, code) => "/" + page + "/#" + code;

  // A token kept from an allowed knock (sessionStorage, JSON {code, token}) counts only for the code now in hand.
  Flow.kept = function (raw, code) {
    let k = null;
    try { k = typeof raw === "string" ? JSON.parse(raw) : raw; } catch (_) { return null; }
    return k && CODE.test(String(k.code)) && typeof k.token === "string" && k.token && (!code || k.code === code) ? { code: k.code, token: k.token } : null;
  };
  // The code a page starts from: the address, else the one this tab joined with, else the one its kept token belongs to.
  Flow.startCode = (fromAddress, joined, keptRaw) => fromAddress || joined || (Flow.kept(keptRaw) || { code: "" }).code;

  // Attempts: every press that starts something new takes a number; an answer carrying an older one is ignored.
  Flow.attempts = function () {
    let n = 0;
    return { next: () => ++n, now: () => n, current: (a) => a === n };
  };

  // The code screen. state = { at: "code" | "looking" | "present" | "ask", code, error, attempt }.
  Flow.start = (code) => ({ at: "code", code: code || "", error: "", attempt: 0 });
  Flow.step = function (s, e) {
    if (e.type === "edit") return { at: "code", code: e.code, error: "", attempt: s.attempt + 1 };
    if (e.type === "submit") return s.at === "looking" && s.code === e.code ? s : { at: "looking", code: e.code, error: "", attempt: s.attempt + 1 };
    if (e.attempt !== s.attempt || s.at !== "looking") return s;                       // a late answer changes nothing
    if (e.type === "failed") return { at: "code", code: s.code, error: e.message, attempt: s.attempt };   // what was typed stays
    const page = e.type === "found" ? Flow.route(e.kind) : null;
    return page ? { at: page, code: s.code, error: "", attempt: s.attempt } : s;
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Flow;
  else root.GreenroomFlow = Flow;
})(typeof window !== "undefined" ? window : globalThis);
