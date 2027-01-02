// Every call from Lab's pages to its own server has a limit, so that no button or dialog waits for ever on a network that is down. A call that
// changes something and gets no answer says whether it left at all: `body.sent` false (offline, nothing changed) or true (not known).
// Loaded right after the shared sign-in script, whose `api` this goes round.
"use strict";
(function () {
  const S = window.GreenroomSignin, raw = window.fetch.bind(window), api = S.api;
  S.LIMIT = 15000;
  window.fetch = (input, init) => (typeof input === "string" && input.startsWith("/api/") && !(init && init.signal)
    ? raw(input, Object.assign({}, init, { signal: AbortSignal.timeout(S.LIMIT) })) : raw(input, init));
  S.api = async (path, method, data) => {
    const changes = !!method && method !== "GET";
    if (changes && navigator.onLine === false) return { status: 0, body: { sent: false } };
    // LA4: a removal may cancel bookings, and the mail says their times in the zone of whoever removed.
    if (method === "DELETE" && path.startsWith("/api/labs/")) data = Object.assign({ tz: Intl.DateTimeFormat().resolvedOptions().timeZone }, data);
    const r = await api(path, method, data);
    return changes && r.status === 0 ? { status: 0, body: { sent: true } } : r;
  };
})();
