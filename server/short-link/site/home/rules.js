// The home page's pure decisions: which ways in a checked code allows, where each goes, and the hand-off note that tells the next
// page "this code was already checked here", so it does not ask for the code again. No DOM, no clock of its own (the time is
// passed in), so they run under node too (server/questions/test/home-rules.test.js).
"use strict";
(function (root) {
  const Rules = {};

  Rules.cleanCode = (s) => String(s == null ? "" : s).replace(/[^0-9]/g, "").slice(0, 6);
  Rules.isCode = (s) => /^[0-9]{6}$/.test(String(s || ""));
  // "Ada Lovelace" -> "AL"; one word -> its first two letters; nothing -> the email's first letter.
  Rules.initials = (name, email) => {
    const w = String(name || "").trim().split(/\s+/).filter(Boolean);
    if (w.length >= 2) return (w[0][0] + w[w.length - 1][0]).toUpperCase();
    if (w.length === 1) return w[0].slice(0, 2).toUpperCase();
    const e = String(email || "").trim();
    return e ? e[0].toUpperCase() : "?";
  };
  Rules.groupCode = (s) => { const c = Rules.cleanCode(s); return c.length > 3 ? c.slice(0, 3) + " " + c.slice(3) : c; };

  // The ways in a code opens (crew-signin-only.md): Ask for the audience code, Present for the presenter code (the old team code). The crew has no code:
  // it joins by invite, signed in, at /cohost/ (CREW_PATH).
  Rules.OPTIONS = {
    ask:    { id: "ask",    title: "Ask a question", line: "Send a question to the speaker from your phone or laptop.", path: "/ask/" },
    present:{ id: "present",title: "Present",        line: "Show your laptop on the audience screen, with audience questions on top.", path: "/present/" },
  };
  Rules.CREW_PATH = "/cohost/";

  // What the server says a code is for (GET /api/questions/code/:code -> kind) and the way in it allows: the audience's code opens Ask; the presenter's
  // code goes straight to Present (the server's old word for it, "team", is still read for one release). Anything else opens nothing.
  Rules.optionsFor = (kind) => (kind === "audience" ? [Rules.OPTIONS.ask] : kind === "presenter" || kind === "team" ? [Rules.OPTIONS.present] : []);
  Rules.pathFor = (option, code) => option.path + "#" + Rules.cleanCode(code);

  // After a code is checked: its one way in goes straight there; none is an error. (No choice screen any more.)
  Rules.next = (kind, code) => {
    const options = Rules.optionsFor(kind);
    if (options.length === 0) return { step: "none" };
    return { step: "go", option: options[0], path: Rules.pathFor(options[0], code) };
  };

  // The words under the box for a failed check.
  Rules.errorFor = (status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (body && body.ended) return body.room ? "That code has ended." : "That session has ended. Ask the host for the new code.";
    return "That code is not valid. Check it in Greenroom.";
  };

  // A code in the address: /?team=CODE (the console's QR), /?c=CODE and /#CODE. "" when there is none.
  Rules.codeFromAddress = (search, hash) => {
    const m = /[?&](?:team|c)=([0-9+ %-]{6,12})/.exec(String(search || "")) || /^#([0-9 %-]{6,12})$/.exec(String(hash || ""));
    const c = m ? Rules.cleanCode(m[1].replace(/%20/g, "")) : "";
    return c.length === 6 ? c : "";
  };

  // What a scanned QR (or pasted link) holds -> a six-digit code, or "". Any Greenroom link: /ask/#CODE, /present/#CODE, /cohost/#CODE,
  // /?team=CODE, /?c=CODE, /#CODE, the old /<CODE>; or a bare code. `hosts` are the extra hosts that count as ours (the page's own host
  // and the app servers); both AppSail apps always do, and so does the retired Slate address (old printed QR codes still resolve). A URL on any other host is not ours.
  Rules.HOSTS = ["greenroom.catalystappsail.in", "greenroom-50047860247.development.catalystappsail.in", "greenroom.onslate.in" /* retired: read only, never produced */];
  Rules.codeFromScan = (text, hosts) => {
    const t = String(text == null ? "" : text).trim();
    if (!t || t.length > 2048) return "";
    if (/^[0-9][0-9 .-]*$/.test(t)) { const d = t.replace(/[ .-]/g, ""); return /^[0-9]{6}$/.test(d) ? d : ""; }
    let u;
    try { u = new URL(t); } catch (e) { return ""; }
    if (u.protocol !== "https:" && u.protocol !== "http:") return "";
    const ok = Rules.HOSTS.concat(hosts || []).map((h) => String(h).toLowerCase());
    if (ok.indexOf(u.host.toLowerCase()) < 0) return "";
    const six = (v) => { let d = String(v == null ? "" : v); try { d = decodeURIComponent(d); } catch (e) { /* keep as is */ } d = d.replace(/[ .-]/g, ""); return /^[0-9]{6}$/.test(d) ? d : ""; };
    const m = /^\/(?:(?:ask|present|cohost)\/?)?([0-9]{6})?\/?$/.exec(u.pathname);
    if (!m) return "";
    return six(u.hash.replace(/^#/, "")) || six(u.searchParams.get("team")) || six(u.searchParams.get("c")) || six(m[1]);
  };

  // What a scan means for the page: the code, and `path` when the link names a page that takes the presenter code (/present/#CODE) or is an old crew link
  // (/cohost/: the crew page takes no code now, so the path carries none), so the home page goes there after the usual check. null path: the usual flow.
  Rules.scanTarget = (text, hosts) => {
    const code = Rules.codeFromScan(text, hosts);
    if (!code) return { code: "", path: null };
    let page = null;
    try { const m = /^\/(present|cohost)\/?$/.exec(new URL(String(text).trim()).pathname); page = m ? m[1] : null; } catch (e) { /* a bare code */ }
    return { code, path: page === "present" ? Rules.pathFor(Rules.OPTIONS.present, code) : page === "cohost" ? Rules.CREW_PATH : null };
  };

  // A Greenroom Rooms helper code (a moderator or operator asks to join with it): its page, and what such a page's QR holds.
  Rules.helperPath = (code, as) => "/rooms/control/#helper=" + Rules.cleanCode(code) + (as === "operator" || as === "moderator" ? "&as=" + as : "");
  Rules.helperScan = (text, hosts) => {
    let u;
    try { u = new URL(String(text == null ? "" : text).trim()); } catch (e) { return ""; }
    const ok = Rules.HOSTS.concat(hosts || []).map((h) => String(h).toLowerCase());
    const m = /^#helper=([0-9]{6})(?:&as=(operator|moderator))?$/.exec(u.hash);
    return m && /^https?:$/.test(u.protocol) && ok.indexOf(u.host.toLowerCase()) >= 0 && u.pathname === "/rooms/control/" ? Rules.helperPath(m[1], m[2]) : "";
  };

  // A code arriving in the address is checked with the server (GET /api/questions/code/:code) before the page uses it. `wanted` is the
  // kind this page takes ("presenter" for Present, "audience" for Ask; the server's old word "team" counts as "presenter" for one release). "" when the code fits; else the short error to show.
  Rules.codeProblem = (wanted, status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (body && body.ended) return body.room ? "That code has ended." : "That session has ended. Ask the host for the new code.";
    if (status !== 200 || !body) return "That code is not valid. Check it in Greenroom.";
    const kind = body.kind === "team" ? "presenter" : body.kind, want = wanted === "team" ? "presenter" : wanted;
    if (kind === want) return "";
    return kind === "audience" ? "That code is for asking questions. Use the presenter code from Greenroom." : "That code is for presenters. Use the audience code to ask a question.";
  };

  if (typeof module !== "undefined" && module.exports) module.exports = Rules;
  else root.HomeRules = Rules;
})(typeof window !== "undefined" ? window : globalThis);
