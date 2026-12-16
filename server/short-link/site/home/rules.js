// The home page's pure decisions: which ways in a checked code allows, where each goes, and the hand-off note that tells the next
// page "this code was already checked here", so it does not ask for the code again. No DOM, no clock of its own (the time is
// passed in), so they run under node too (server/questions/test/home-rules.test.js).
"use strict";
(function (root) {
  const Rules = {};

  Rules.cleanCode = (s) => String(s == null ? "" : s).replace(/[^0-9]/g, "").slice(0, 6);
  Rules.isCode = (s) => /^[0-9]{6}$/.test(String(s || ""));
  Rules.groupCode = (s) => { const c = Rules.cleanCode(s); return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c; };

  // The ways in. `needsName` is true only where the page cannot go on without one (the co-host page: the host must know who knocks).
  Rules.OPTIONS = {
    ask:    { id: "ask",    title: "Ask a question", line: "Send a question to the speaker from your phone or laptop.", path: "/ask/",    needsName: false },
    present:{ id: "present",title: "Present",        line: "Show a Zoho Show or Google Slides link, or your laptop on the room screen.", path: "/present/", needsName: false },
    cohost: { id: "cohost", title: "Co-host",        line: "Help run the session: layouts, slides, questions and recording.", path: "/cohost/", needsName: true },
  };

  // What the server says a code is for (GET /api/questions/code/:code -> kind) and the ways in it allows: the audience's code
  // opens Ask only; the team's code opens Present and Co-host only. Anything else opens nothing.
  Rules.optionsFor = (kind) => (kind === "audience" ? [Rules.OPTIONS.ask] : kind === "team" ? [Rules.OPTIONS.present, Rules.OPTIONS.cohost] : []);
  Rules.pathFor = (option, code) => option.path + "#" + Rules.cleanCode(code);

  // After a code is checked: exactly one way in goes straight there; more than one shows the choice; none is an error.
  Rules.next = (kind, code) => {
    const options = Rules.optionsFor(kind);
    if (options.length === 0) return { step: "none" };
    if (options.length === 1) return { step: "go", option: options[0], path: Rules.pathFor(options[0], code) };
    return { step: "choose", options };
  };

  // The words under the box for a failed check.
  Rules.errorFor = (status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (body && body.ended) return "That session has ended. Ask the host for the new code.";
    return "That code is not valid. Check it in Greenroom.";
  };

  // A code in the address: /?team=CODE (the console's QR), /?c=CODE and /#CODE. "" when there is none.
  Rules.codeFromAddress = (search, hash) => {
    const m = /[?&](?:team|c)=([0-9+ %-]{6,12})/.exec(String(search || "")) || /^#([0-9 %-]{6,12})$/.exec(String(hash || ""));
    const c = m ? Rules.cleanCode(m[1].replace(/%20/g, "")) : "";
    return c.length === 6 ? c : "";
  };

  // A code arriving in the address is checked with the server (GET /api/questions/code/:code) before the page uses it. `wanted` is the
  // kind this page takes ("team" for Present and Co-host, "audience" for Ask). "" when the code fits; else the short error to show.
  Rules.codeProblem = (wanted, status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (body && body.ended) return "That session has ended. Ask the host for the new code.";
    if (status !== 200 || !body) return "That code is not valid. Check it in Greenroom.";
    if (body.kind === wanted) return "";
    return body.kind === "audience" ? "That code is for asking questions. Use the team code from Greenroom." : "That code is for the team. Use the audience code to ask a question.";
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.HomeRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
