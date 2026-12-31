// /join/ (docs/specs/crew-invites.md I14 to I24): the pure part. Plain JS; it runs under node too (server/questions/test/join-rules.test.js).
//   parseHash('#i=<64 hex>')            -> the token, or null
//   plain(state)                        -> the words for a state of the invite page: {title, lede, tone, wait?}
//   roleWords(role)                     -> 'an operator' | 'a moderator' | 'a presenter'
//   whenWords(ms, now?)                 -> '21 Dec 2026, 14:00' in the browser's own locale (empty for nothing)
//   next(info, me)                      -> what the page does now: 'show' (a closed state), 'wait' (not started), 'signin', 'join'
//   savedCohost({code, id, cohostToken, role, invite?, session?}) -> the JSON the crew page keeps in sessionStorage under 'gr.cohost' (cohost.js persist)
//   knockHref(code, path)               -> '/present/#123456' or '' (a six digit code, and only when the server said the presenter page)
//   demoState(hostname, hash)           -> a state to draw on localhost (#demo=planned ...), else ''
"use strict";
(function (root) {
  const R = {};
  R.POLL_MS = 15000;
  R.SAVED = "gr.cohost";
  R.parseHash = (hash) => { const m = /^#?(?:.*&)?i=([0-9a-f]{64})(?:&.*)?$/.exec(String(hash || "")); return m ? m[1] : null; };
  R.isRoom = (hash) => /(?:^#?|&)room=1(?:&|$)/.test(String(hash || ""));
  R.roleWords = (role) => (role === "operator" ? "an operator" : role === "presenter" ? "a presenter" : "a moderator");
  R.roleName = (role) => (role === "operator" ? "Operator" : role === "presenter" ? "Presenter" : "Moderator");
  R.whenWords = (ms) => { const n = Number(ms); return n > 0 ? new Date(n).toLocaleString(undefined, { weekday: "short", day: "numeric", month: "short", year: "numeric", hour: "numeric", minute: "2-digit" }) : ""; };
  // No em dashes in any of these words (DESIGN.md).
  // `info.joined`: a room's answer to somebody who had joined before it closed. `info.room`: a room's invite (the page knows from its link).
  R.plain = (state, info) => (state === "ended" && info && info.joined ? { title: "This room has closed.", lede: "", tone: "closed" } : {
    planned: { title: "Not started yet", lede: "This page opens by itself when the host starts the session. You can leave it open.", tone: "wait", wait: true },
    live: { title: "You are invited", lede: "", tone: "ok" },
    ended: { title: info && info.room ? "This room has ended." : "This session ended before you joined.", lede: info && info.room ? "This invite is used up." : "The host ended it, so this invite is used up.", tone: "closed" },
    canceled: { title: "This session was cancelled", lede: "The host cancelled it, so it never took place and this invite no longer works.", tone: "closed" },
    expired: { title: "This session never took place", lede: "It was not started within 7 days of its date, so this invite no longer works. Ask the host for a new one.", tone: "closed" },
    revoked: { title: "This invite was withdrawn", lede: "The host took it back. Ask the host if you should have one.", tone: "closed" },
    missing: { title: "This link does not work", lede: "It may be mistyped or an older link. Ask the host to send it again.", tone: "closed" },
  }[state] || { title: "This link does not work", lede: "Ask the host to send it again.", tone: "closed" });
  R.CLOSED = ["ended", "canceled", "expired", "revoked", "missing"];
  // After the end: the way to the recording when the owner shared it with this signed-in email, else who to ask (I49).
  R.afterEnd = (info) => (info && info.state === "ended" ? (info.recordingLink ? { href: info.recordingLink, text: "Open the recording" } : { text: info.ownerName ? "Ask " + info.ownerName + " for the recording." : "Ask the host for the recording." }) : null);
  R.next = (info, me) => {
    if (info && info.state === "ended" && !info.recordingLink && !info.checked && me && me.signedIn) return "join";   // signed in: the join answer says whether the recording was shared
    if (!info || R.CLOSED.includes(info.state)) return "show";
    if (info.state === "planned") return "wait";
    return me && me.signedIn ? "join" : "signin";
  };
  R.savedCohost = (a) => JSON.stringify({ code: String(a.code), token: String(a.cohostToken), id: String(a.id), role: a.role || null, ...(a.invite ? { inv: String(a.invite) } : {}), ...(a.session ? { sid: String(a.session) } : {}), ...(a.room ? { room: 1 } : {}) });
  // Where a helper goes once in: a room's to its own page, which takes the seat again by the invite's id; else the crew page.
  R.helperPage = (room, invite) => (room && /^m?[0-9]{1,24}$/.test(String(invite || "")) ? "/rooms/control/#i=" + invite : "/cohost/");
  // Only a presenter invite is ever offered a knock (the server sends knockPath '/present/' then); the crew joins by invite alone.
  R.knockHref = (code, path) => (path === "/present/" && /^[0-9]{6}$/.test(String(code || "")) ? "/present/#" + code : "");
  R.demoState = (hostname, hash) => {
    if (!/^(localhost|127\.0\.0\.1|\[::1\])$/.test(String(hostname || ""))) return "";
    const m = /(?:^#|&)demo=([a-z]+)/.exec(String(hash || ""));
    return m && ["planned", "live", "signin", "wrong", "joining", "full", "ended", "canceled", "expired", "revoked", "missing"].includes(m[1]) ? m[1] : "";
  };
  if (typeof module !== "undefined" && module.exports) module.exports = R;
  else root.JoinRules = R;
})(typeof window !== "undefined" ? window : globalThis);
