// The page's line to the service (server/questions/appsail/guests.js): a request, a signal that is sent again when it
// was refused for now, and the one loop that fetches what the Mac has said.
"use strict";
(function (root) {
  // `ticket()` is this visit's, `attempt()` counts the tries to get in, `over()` says the page has left.
  root.RoomDesk = { make({ rules: R, room: id, ticket, attempt, over }) {
    // The room's id goes in a header, never in a request's path.
    const base = "/api/guests/desk";
    let after = 0, poll = 0, reading = false, on = null;

    async function call(method, path, body, keepalive, as = ticket()) {
      const headers = { "x-room": id };
      if (as) headers["x-guest-ticket"] = as;
      if (body) headers["content-type"] = "application/json";
      const res = await fetch(base + path, { method, headers, body: body ? JSON.stringify(body) : undefined, cache: "no-store", keepalive: !!keepalive });
      if (!res.ok) { const e = new Error((await res.json().catch(() => ({}))).error || res.status); e.status = res.status; throw e; }
      return res.json();
    }
    // An offer or an address that was refused for now is sent again, not dropped. So is a "bye": the ticket is handed
    // back even after the page has left, or a waiting class fills the room with them (scripts/guest-link/class-load.js).
    async function signal(type, data, mine = ticket()) {      // sent again it is still this ticket's, never a later one's
      for (const wait of [1000, 2000, 3000, 0]) {
        try { return await call("POST", "/signal", { type, data }, type === "bye", mine); }
        catch (e) { if (!wait || !R.retryable(e.status) || (type !== "bye" && (over() || mine !== ticket()))) return; }
        await new Promise((r) => setTimeout(r, wait));
      }
    }

    // Signals from the Mac, through the service, until the direct channel carries them. One loop, never two.
    async function read() {
      if (over() || reading) return;
      reading = true;
      const mine = attempt();
      try {
        const got = await call("GET", "/signals?after=" + after);
        for (const s of got.signals) { if (mine !== attempt()) return; after = s.seq; await on.take(s.type, s.data).catch(() => {}); }
        if (mine !== attempt()) return;
        await on.heard(got.open);
        if (mine !== attempt()) return;   // another try began meanwhile: its loop is its own
      } catch (e) {
        if (mine !== attempt()) return;
        on.refused(e.status);
      }
      reading = false;
      if (!over()) poll = setTimeout(read, on.pace());
    }

    return {
      call, signal,
      // `to`: take(type, data), heard(roomOpen), refused(status), pace() in milliseconds.
      listen(to) { on = to; return read; },
      stop() { clearTimeout(poll); },
      // Another try: from the first signal again.
      restart() { clearTimeout(poll); after = 0; reading = false; },
    };
  } };
})(window);
