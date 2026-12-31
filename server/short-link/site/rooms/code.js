// The one way from six digits to what they are for, with the words for a code that does not get there. The front page
// (home/home.js, while Rooms is the front) and the boxes on Your rooms both use it. No DOM, so it runs under node too.
"use strict";
(function (root) {
  const C = {};
  C.SHORT = "The code has six digits. It is on the host\u2019s screen.";
  C.OFFLINE = "Can\u2019t reach Greenroom. Check your connection.";

  C.words = (status, body) => {
    if (status === 429) return "Too many tries. Wait a minute, then try again.";
    if (!status || status >= 500) return C.OFFLINE;
    return body && body.ended ? "That code has ended. Ask the host for the new code." : "That code isn\u2019t valid. Check the code on the host\u2019s screen.";
  };

  const get = async (path) => {
    const r = await root.fetch(path, { cache: "no-store" });
    return { ok: r.ok, status: r.status, body: await r.json().catch(() => ({})) };
  };

  // {kind} a session's code (the audience's or the presenter's), {helper} a room's helper code, or {error} to say.
  // `find(code)`: what the service says a code is for; a page that looks on two servers passes its own.
  C.check = async (code, find) => {
    try {
      const r = await (find || ((c) => get("/api/questions/code/" + c)))(code), b = r.body || {};
      if (r.status === 200 && /^(audience|presenter|team)$/.test(b.kind)) return { kind: b.kind };
      if (r.status !== 404 || b.ended) return { error: C.words(r.status, b) };
      // Not a code anybody asks or presents with: it may be a helper code.
      const h = await get("/api/rooms/helper/" + code);
      return h.ok ? { helper: true } : { error: C.words(h.status >= 500 ? h.status : 404, b) };
    } catch (_) { return { error: C.OFFLINE }; }
  };

  if (typeof module !== "undefined" && module.exports) module.exports = C;
  else root.RoomsCode = C;
})(typeof window !== "undefined" ? window : globalThis);
