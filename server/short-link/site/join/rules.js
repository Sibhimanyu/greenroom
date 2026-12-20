// /join/ (docs/specs/crew-invites.md I14 to I24): the pure part. Plain JS; it runs under node too (server/questions/test/join-rules.test.js).
//   parseHash('#i=<64 hex>')            -> the token, or null
//   plain(state)                        -> the words for a state of the invite page: {title, lede, tone, wait?}
//   roleWords(role)                     -> 'an operator' | 'a moderator'
//   whenWords(ms, now?)                 -> '21 Dec 2026, 14:00' in the browser's own locale (empty for nothing)
//   next(info, me)                      -> what the page does now: 'show' (a closed state), 'wait' (not started), 'signin', 'join'
//   savedCohost({code, id, cohostToken, role}) -> the JSON the crew page keeps in sessionStorage under 'gr.cohost' (cohost.js persist)
//   knockHref(code)                     -> '/cohost/#123456' or '' (only for a six digit code)
//   demoState(hostname, hash)           -> a state to draw on localhost (#demo=planned ...), else ''
"use strict";
(function (root) {
  const R = {};
  R.POLL_MS = 15000;
  R.SAVED = "gr.cohost";
  R.parseHash = (hash) => { const m = /^#?(?:.*&)?i=([0-9a-f]{64})(?:&.*)?$/.exec(String(hash || "")); return m ? m[1] : null; };
  R.roleWords = (role) => (role === "operator" ? "an operator" : "a moderator");
  R.whenWords = (ms) => { const n = Number(ms); return n > 0 ? new Date(n).toLocaleString(undefined, { weekday: "short", day: "numeric", month: "short", year: "numeric", hour: "2-digit", minute: "2-digit" }) : ""; };
  // No em dashes in any of these words (DESIGN.md).
  R.plain = (state) => ({
    planned: { title: "Not started yet", lede: "This page opens by itself when the host starts the session. You can leave it open.", tone: "wait", wait: true },
    live: { title: "You are invited", lede: "", tone: "ok" },
    ended: { title: "This session has ended", lede: "The host ended it, so this invite is used up. Ask the host to schedule another one.", tone: "closed" },
    canceled: { title: "This scheduled session was cancelled", lede: "The host cancelled it, so this invite no longer works.", tone: "closed" },
    expired: { title: "This invite has expired", lede: "Invites last for 7 days after the day it was scheduled. Ask the host for a new one.", tone: "closed" },
    revoked: { title: "This invite was withdrawn", lede: "The host took it back. Ask the host if you should have one.", tone: "closed" },
    missing: { title: "This link does not work", lede: "It may be mistyped or an older link. Ask the host to send it again.", tone: "closed" },
  }[state] || { title: "This link does not work", lede: "Ask the host to send it again.", tone: "closed" });
  R.CLOSED = ["ended", "canceled", "expired", "revoked", "missing"];
  R.next = (info, me) => {
    if (!info || R.CLOSED.includes(info.state)) return "show";
    if (info.state === "planned") return "wait";
    return me && me.signedIn ? "join" : "signin";
  };
  R.savedCohost = (a) => JSON.stringify({ code: String(a.code), token: String(a.cohostToken), id: String(a.id), role: a.role || null });
  R.knockHref = (code) => (/^[0-9]{6}$/.test(String(code || "")) ? "/cohost/#" + code : "");
  R.demoState = (hostname, hash) => {
    if (!/^(localhost|127\.0\.0\.1|\[::1\])$/.test(String(hostname || ""))) return "";
    const m = /(?:^#|&)demo=([a-z]+)/.exec(String(hash || ""));
    return m && ["planned", "live", "signin", "wrong", "joining", "full", "ended", "canceled", "expired", "revoked", "missing"].includes(m[1]) ? m[1] : "";
  };
  if (typeof module !== "undefined" && module.exports) module.exports = R;
  else root.JoinRules = R;
})(typeof window !== "undefined" ? window : globalThis);
