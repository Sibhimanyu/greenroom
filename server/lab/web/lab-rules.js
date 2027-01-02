// The words and sums of the labs pages (docs/specs/lab-admin.md LA6): no page, no network, so node tests them (test/pages-rules.test.js).
// All times are milliseconds; they are read and written in the viewer's own time zone.
"use strict";
(function (root) {
  const L = {};
  const WD = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const WEEKDAY = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
  const MO = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const MONTH = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
  const two = (n) => String(n).padStart(2, "0");

  // ---- days and hours
  L.dayStart = (ms) => { const d = new Date(ms); return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime(); };
  // By the calendar, so a day with a clock change still moves one day.
  L.addDays = (ms, n) => { const d = new Date(ms); return new Date(d.getFullYear(), d.getMonth(), d.getDate() + n, d.getHours(), d.getMinutes()).getTime(); };
  L.weekStart = (ms) => { const d = new Date(L.dayStart(ms)); return L.addDays(d.getTime(), -((d.getDay() + 6) % 7)); };   // Monday
  L.monthName = (ms) => MONTH[new Date(ms).getMonth()] + " " + new Date(ms).getFullYear();
  // "Times of day" (docs/specs/lab-same.md): 12-hour with AM or PM, never broken over two lines. The one function for a time of day.
  L.time = (ms) => { const d = new Date(ms), h = d.getHours(); return (h % 12 || 12) + ":" + two(d.getMinutes()) + "\u00a0" + (h < 12 ? "AM" : "PM"); };
  // "midnight" is said only of a day's end: of the end of a booking, and in the hours list, whose last choice is 23:59.
  L.clock = (mins) => (mins >= 1439 ? "midnight" : L.time(new Date(2000, 0, 2, Math.floor(mins / 60), mins % 60)));
  L.end = (ms) => { const d = new Date(ms), m = d.getHours() * 60 + d.getMinutes(); return m === 0 || m === 1439 ? "midnight" : L.time(ms); };
  L.minutes = (ms) => { const d = new Date(ms); return d.getHours() * 60 + d.getMinutes(); };
  // "Mon 4 Jan"; the year is added when it is not this one and `now` is given.
  L.day = (ms, now) => { const d = new Date(ms); return WD[d.getDay()] + " " + d.getDate() + " " + MO[d.getMonth()] + (now && Math.abs(ms - now) > 300 * 864e5 ? " " + d.getFullYear() : ""); };
  L.longDay = (ms) => { const d = new Date(ms); return WEEKDAY[d.getDay()] + " " + d.getDate() + " " + MONTH[d.getMonth()]; };
  L.shortDate = (ms) => { const d = new Date(ms); return d.getDate() + " " + MO[d.getMonth()]; };
  L.fullDay = (ms) => L.longDay(ms) + " " + new Date(ms).getFullYear();
  // "today, 9:12", "yesterday, 17:05", "28 Dec, 11:20"
  L.when = (ms, now) => {
    const diff = Math.round((L.dayStart(now) - L.dayStart(ms)) / 864e5);
    return (diff === 0 ? "today" : diff === 1 ? "yesterday" : L.shortDate(ms)) + ", " + L.time(ms);
  };
  L.cap = (s) => (s ? s[0].toUpperCase() + s.slice(1) : "");
  // "4 Jan to 10 Jan"; "28 Dec 2026 to 3 Jan 2027". The year only for a week of another year, or one that runs over New Year.
  L.weekLabel = (from, now = Date.now()) => {
    const a = new Date(from), b = new Date(L.addDays(from, 6));
    const one = (d, year) => d.getDate() + " " + MO[d.getMonth()] + (year ? " " + d.getFullYear() : "");
    const crosses = a.getFullYear() !== b.getFullYear();
    return one(a, crosses) + " to " + one(b, crosses || b.getFullYear() !== new Date(now).getFullYear());
  };

  // ---- a request's days: one {starts, ends} for each day from..to, at the same hours.
  // from, to: any time on those days; startMin, endMin: minutes after midnight. {days} or {error}.
  L.days = (from, to, startMin, endMin, now) => {
    if (!(from > 0) || !(to > 0)) return { error: "Choose the first and the last day." };
    const a = L.dayStart(from), b = L.dayStart(to);
    if (b < a) return { error: "The last day is before the first day." };
    if (!(endMin > startMin)) return { error: "The end time must be after the start time." };
    const days = [];
    for (let t = a; t <= b; t = L.addDays(t, 1)) {
      const d = new Date(t), at = (m) => new Date(d.getFullYear(), d.getMonth(), d.getDate(), Math.floor(m / 60), m % 60).getTime();
      const day = { starts: at(startMin), ends: at(endMin) };
      if (day.ends > now) days.push(day);
      if (days.length > 31) return { error: "Ask for 31 days at most." };
    }
    if (!days.length) return { error: "That time has already passed." };
    if (days[0].starts > L.addDays(now, 366)) return { error: "Choose a day within a year from now." };
    return { days };
  };

  // ---- reading the rows of a request back
  const uniq = (list) => [...new Set(list)];
  L.laptopNames = (rows) => uniq((rows || []).map((r) => r.laptopName || "")).filter(Boolean);
  // "Mon 4 to Fri 8 Jan", "Mon 4 Jan", "Mon 4, Wed 6 Jan", "Wed 30 Dec to Fri 1 Jan"
  L.dateRange = (starts) => {
    const days = uniq((starts || []).map(L.dayStart)).sort((a, b) => a - b);
    if (!days.length) return "";
    const short = (t) => WD[new Date(t).getDay()] + " " + new Date(t).getDate();
    const month = (t) => MO[new Date(t).getMonth()];
    const first = days[0], last = days[days.length - 1];
    if (days.length === 1) return short(first) + " " + month(first);
    const inARow = days.every((t, i) => i === 0 || L.addDays(days[i - 1], 1) === t);
    if (inARow) return short(first) + (month(first) === month(last) ? "" : " " + month(first)) + " to " + short(last) + " " + month(last);
    if (days.length > 5) return days.length + " days between " + short(first) + " " + month(first) + " and " + short(last) + " " + month(last);
    return days.map((t, i) => short(t) + (i === days.length - 1 || month(days[i + 1]) !== month(t) ? " " + month(t) : "")).join(", ");
  };
  L.hoursLabel = (rows) => {
    const all = uniq((rows || []).map((r) => L.time(r.starts) + " to " + L.end(r.ends)));
    return all.length > 1 ? "different each day" : all[0] || "";
  };
  // What a new booking starts with, as the Mac app has it: two hours from the next half hour; late in the day, tomorrow from 10.
  L.firstHours = (now) => {
    const d = new Date(now), from = (Math.floor((d.getHours() * 60 + d.getMinutes()) / 30) + 1) * 30;
    return from > 21 * 60 ? { day: L.addDays(L.dayStart(now), 1), from: 10 * 60, to: 12 * 60 } : { day: L.dayStart(now), from, to: from + 120 };
  };
  L.list = (names) => (names.length < 2 ? names.join("") : names.slice(0, -1).join(", ") + " and " + names[names.length - 1]);

  // ---- laptops
  const STATES = { free: { word: "Free now", dot: "g" }, in_use: { word: "In use", dot: "r" }, not_ready: { word: "Not ready", dot: "off" } };
  L.state = (state) => STATES[state] || STATES.not_ready;
  // LA10: every permission is named as macOS names it (docs/specs/lab-words.md). This is the one place they are spelt.
  const PERMISSION = { screen: "Screen Recording", camera: "Camera", mic: "Microphone", accessibility: "Accessibility", input: "Input Monitoring" };
  L.permission = (k) => PERMISSION[k] || "";
  L.needs = (missing) => { const names = (missing || []).map(L.permission).filter(Boolean); return names.length ? "Needs " + L.list(names) + " on that laptop" : ""; };
  const until = (ms, now) => (L.dayStart(ms) === L.dayStart(now) ? L.end(ms) + " today" : L.end(ms) + " on " + L.day(ms));
  // LA15, the same words everywhere (docs/specs/lab-words.md). No full stop: the sentence around them ends.
  L.asleep = (name) => name + " is asleep. Open its lid or press a key";
  L.locked = (name) => name + " is locked. Someone there has to unlock it.";
  L.screenOff = (name) => name + "’s screen is off.";
  L.endsSoon = (name, minutes) => "The booking of " + name + " ends in " + minutes + " minutes.";
  L.ON_BATTERY = "On battery. Plug it in to keep it online.";
  L.waking = (name, state) => (state === "trying" ? "Trying to wake " + name + "…" : state === "failed" ? "Nothing happened. The wake signal often does not get through on Wi-Fi. Open its lid or press a key." : "");
  L.WINDOWS_REACH = "A Windows laptop stays on when plugged in. Its screen cannot be turned on from here, and it sets no wake-up before a booking.";
  // What an online laptop says of itself that somebody should know.
  L.reachLines = (lap) => [lap.locked ? L.locked(lap.name) : "", lap.screenOff ? L.screenOff(lap.name) : "", lap.onBattery ? L.ON_BATTERY : ""].filter(Boolean);
  L.ago = (ms, now) => {
    const m = Math.floor((now - ms) / 60000);
    const n = (k, w) => k + " " + w + (k === 1 ? "" : "s") + " ago";
    if (m < 1) return "just now";
    if (m < 60) return n(m, "minute");
    if (m < 60 * 24) return n(Math.floor(m / 60), "hour");
    return n(Math.floor(m / 1440), "day");
  };
  // LA13: "Lin has it from 16:00." for a booking later today, else "".
  L.fromToday = (next, now) => (next && next.starts > now && L.dayStart(next.starts) === L.dayStart(now) ? (next.name || next.email || "Somebody") + " has it from " + L.time(next.starts) + "." : "");
  // An admin's row under Laptops: what it is, who has it or who comes next, and whether they may start on it directly (LA13).
  L.adminLaptop = (lap, now) => {
    const needs = L.needs(lap.missing), held = lap.now, ready = lap.online && !needs && !lap.asleep;
    const taken = !!lap.session || (!held && lap.state === "in_use");
    const tag = lap.asleep ? { word: "Asleep", dot: "off" } : needs ? { word: "Not ready", dot: "off" } : taken ? { word: "In use", dot: "r" } : held ? { word: "Booked", dot: "a" } : lap.online ? { word: "Free", dot: "g" } : { word: "Offline", dot: "off" };
    const parts = [];
    // An offline laptop's battery is old news: neither the figure nor "low" is said.
    // A missing permission is said in the line, with the others.
    const warn = (!lap.online && lap.problem === "battery") || (lap.missing || []).includes(lap.problem) ? "" : L.problem(lap.problem);
    const battery = lap.online && typeof lap.battery === "number" ? "Battery " + lap.battery + "%" + (lap.charging === true ? ", charging" : "") : "";
    const open = (lap.requests || []).find((r) => r.state === "started") || (lap.requests || [])[0];
    if (held) parts.push((held.name || held.email) + ", until " + until(held.ends, now).replace(/ today$/, "") + ".");
    if (needs) parts.push(needs + ".");
    if (lap.using) parts.push("In use by " + (lap.using.name || lap.using.email) + ".");
    else if (lap.session) parts.push("In a session now.");
    parts.push(...L.reachLines(lap));
    if (lap.asleep) parts.push(L.asleep(lap.name) + ".");
    else if (!lap.online) parts.push(lap.seen > 0 ? "Last seen " + L.ago(lap.seen, now) + "." : "Not seen yet.");
    const next = lap.next;
    if (next && next.starts > now && (ready || taken)) parts.push(L.fromToday(next, now) || "Next: " + (next.name || next.email) + ", " + L.day(next.starts, now) + ", " + L.time(next.starts) + ".");
    else if (ready && !held && !taken) parts.push("No bookings coming up.");
    // What is being done is said too.
    if (open) parts.push(open.state === "started" ? VERB(open.verb).doing + " now." : VERB(open.verb).cap + " waiting.");
    const start = ready && !lap.session && (held ? !!held.mine : lap.state !== "in_use");
    return { tag, line: parts.join(" "), warn, battery, start };
  };

  // LA14, Today for somebody who books: one card for each laptop of mine today, with its earliest hours that are not over,
  // and when the next booking after today is. rows: the held rows of my requests.
  const endOfToday = (now) => L.addDays(L.dayStart(now), 1);
  L.today = (rows, now) => {
    const left = (rows || []).filter((r) => r.ends > now).sort((a, b) => a.starts - b.starts), end = endOfToday(now);
    const cards = new Map();
    for (const r of left) if (r.starts < end && !cards.has(r.laptop)) cards.set(r.laptop, { row: r, running: r.starts <= now });
    return { cards: [...cards.values()], next: left.find((r) => r.starts >= end) || null };
  };
  // Today for the owner and admins: who has booked which laptop today. bookings: the calendar's.
  L.bookedToday = (bookings, now) => {
    const end = endOfToday(now);
    return (bookings || []).filter((b) => b.state === "held" && b.starts < end && b.ends > now).sort((a, b) => a.starts - b.starts);
  };

  // ---- looking after a laptop (LA7)
  // For each request: how it is named, what is happening while it runs, and what was done.
  const VERBS = {
    update: { a: "an update", the: "the update", cap: "Update", doing: "Updating", did: "updated it" },
    restart_agent: { a: "an agent restart", the: "the agent restart", cap: "Agent restart", doing: "Restarting the agent", did: "restarted the agent" },
    restart: { a: "a restart", the: "the restart", cap: "Restart", doing: "Restarting", did: "restarted it" },
    lock: { a: "a lock", the: "the lock", cap: "Lock", doing: "Locking", did: "locked it" },
    sleep: { a: "sleep", the: "sleep", cap: "Sleep", doing: "Going to sleep", did: "put it to sleep" },
    reset: { a: "a reset", the: "the reset", cap: "Reset", doing: "Resetting", did: "reset it" },
  };
  // LA15: only that they were asked for is in History.
  const REACHED = { screen_on: "turned on the screen of ", wake: "tried to wake " };
  const VERB = (v) => VERBS[v] || { a: "a request", the: "the request", cap: "Request", doing: "Working", did: "did it" };
  L.verb = VERB;

  const PROBLEMS = {
    ...Object.fromEntries(Object.keys(PERMISSION).map((k) => [k, PERMISSION[k] + " is off."])),
    update: "The last update did not work.", disk: "The disk is almost full.", battery: "The battery is low.",
  };
  L.problem = (code) => PROBLEMS[code] || "";

  // Disk (CR33): little room left from 10 GB free, and the recordings that still wait on the laptop to upload.
  const gb = (bytes) => (bytes >= 1e9 ? Math.floor(bytes / 1e9) : "under 1") + " GB";
  L.LOW_DISK = 10e9;
  L.left = (bytes) => gb(bytes) + " left";
  L.lowDisk = (name, bytes) => name + " has " + L.left(bytes);
  L.waitingUpload = (w) => (w && w.count >= 1 ? (w.count === 1 ? "1 recording is" : w.count + " recordings are") + " waiting to upload (" + gb(w.bytes) + ")." : "");

  // Only what the laptop reports is shown: a PC has other permissions.
  L.health = (h) => {
    const p = (h && h.permissions) || {};
    const items = Object.keys(PERMISSION).filter((k) => typeof p[k] === "boolean").map((k) => ({ label: PERMISSION[k], on: p[k] }));
    const lines = [];
    if (h && typeof h.battery === "number") lines.push(h.battery + "% battery" + (h.charging === true ? ", charging" : h.charging === false ? ", not charging" : "") + ".");
    if (h && typeof h.disk_free === "number") lines.push(Math.floor(h.disk_free / 1e9) + " GB free disk space.");
    if (h && h.session) lines.push("A session is running.");
    if (h && h.waiting) lines.push(L.waitingUpload(h.waiting));
    return { items, summary: lines.join(" ") };
  };

  // "today at 11:04", "yesterday at 17:05", "28 Dec at 11:20"
  const at = (ms, now) => L.when(ms, now).replace(", ", " at ");
  const by = (ms, now) => (L.dayStart(ms) === L.dayStart(now) ? L.time(ms) : L.day(ms, now) + ", " + L.time(ms));

  // LA16.
  L.UNSIGNED = "This update is not signed by Greenroom Lab, so it was not installed.";
  const WHY = {
    signature: L.UNSIGNED,
    download: "The laptop could not download the new version. Check its internet connection.",
    checksum: "The download did not match the official release, so it was not installed.",
    start: "The new version did not start. It went back to the old one by itself and works as before.",
    newest: "The laptop found nothing newer to install.",
    not_installed: "The agent on the laptop is not installed as a service. Run the install command there.",
    no_helper: "The helper app is not running on the laptop. Restart the laptop, or open Greenroom Lab Helper there.",
    unknown: "The agent does not know this request yet. Update it first.",
  };
  // What to say about the last thing that did not go as asked, or null. A failed update stays said while the laptop is still behind.
  L.careNotes = (page, now) => {
    const reqs = page.requests || [], lap = page.laptop, notes = [];
    const openUpdate = reqs.some((r) => r.verb === "update" && (r.state === "waiting" || r.state === "started"));
    const finished = reqs.filter((r) => r.done > 0 && r.state !== "cancelled" && r.state !== "waiting" && r.state !== "started").sort((a, b) => b.done - a.done);
    const update = finished.find((r) => r.verb === "update");
    const selfSaid = page.health && page.health.update_failed;
    if (!openUpdate && lap.behind && ((update && update.state === "failed") || (!update && selfSaid))) {
      const why = update ? update.reason : selfSaid;
      notes.push({ update: true, bad: true, title: "The update to " + page.newest + " did not work", text: why === "no_answer" ? "The laptop did not say how it went for 15 minutes. Check that it is on, then try again." : WHY[why] || "It stays on " + lap.version + " and works as before." });
    }
    const last = finished[0];
    if (!last || now - last.done > 864e5 || reqs.some((r) => r.state === "started" || (r.state === "waiting" && r.verb !== "update"))) return notes;
    const v = VERB(last.verb);
    if (last.state === "dropped") {
      if (last.reason === "busy") notes.push({ title: "The laptop was busy", text: v.cap + " was not done. Try again." });
      else notes.push({ update: last.verb === "update", title: v.cap + " ran out of time", text: (last.verb === "update" ? "The laptop was not free within 7 days." : "The laptop did not take it within 10 minutes.") + " Nothing was done." });
    } else if (last.state === "failed" && last.verb !== "update") {
      if (last.reason === "no_answer") notes.push({ bad: true, title: "No answer about " + v.the, text: "The laptop took it and said nothing for 15 minutes. Check the laptop, then try again." });
      else notes.push({ bad: true, title: v.cap + " did not work", text: WHY[last.reason] || "The laptop could not do it." });
    } else if (last.state === "done" && last.leftOpen && last.leftOpen.length) {
      notes.push({ title: "Left open after the reset: " + L.list(last.leftOpen), text: "An app with unsaved work is not quit. Save or close it on the laptop." });
    }
    return notes;
  };

  // Everything the laptop's own page shows, from the server's answer. A button that cannot work is not there.
  L.laptopPage = (page, now) => {
    const lap = page.laptop, reqs = page.requests || [];
    const started = reqs.find((r) => r.state === "started") || null;
    const waitingUpdate = reqs.find((r) => r.state === "waiting" && r.verb === "update") || null;
    const waiting = reqs.find((r) => r.state === "waiting" && r.verb !== "update") || null;
    const booked = lap.now && !lap.now.mine;   // somebody else's booking: the admin's own does not stop anything
    const agent = lap.care === true;

    const tag = started ? { word: VERB(started.verb).doing, dot: "a", cls: "amber" } : lap.state === "in_use" ? { word: "In use", dot: "r" } : lap.asleep ? { word: "Asleep", dot: "off" } : L.needs(lap.missing) ? { word: "Not ready", dot: "off" } : lap.online ? { word: "Online", dot: "g" } : { word: "Offline", dot: "off" };
    const when = lap.asleep ? L.asleep(lap.name)
      : lap.now ? "Booked until " + until(lap.now.ends, now)
      : !lap.online ? (lap.seen > 0 ? "Last seen " + at(lap.seen, now) + ", " + L.ago(lap.seen, now) : "Not seen yet")
      : page.next ? "Next booking: " + (page.next.name || page.next.email) + ", " + L.day(page.next.starts, now) + ", " + L.time(page.next.starts) : "No bookings coming up";
    const sub = [lap.kind, lap.os, when].filter(Boolean).join(" · ");

    const using = lap.now ? { title: lap.now.mine ? "You have it booked" : (lap.now.name || lap.now.email) + " is using it", line: "Today, until " + L.end(lap.now.ends) + "." + (lap.session ? " A session is running." : ""), name: lap.now.name || lap.now.email } : null;

    const waits = booked ? "the booking ends" : lap.session ? "the session ends" : !lap.online ? "it is back" : "";
    let update = null;
    if (agent && lap.behind && !started && !waitingUpdate) {
      const failed = L.careNotes(page, now).some((n) => /^The update to /.test(n.title));
      update = booked || lap.session ? "Update when it is free" : !lap.online ? "Update when it is back" : failed ? "Try again" : "Update";
    }

    const words = !agent ? "" : !page.newest ? "The newest version cannot be checked just now."
      : !lap.behind ? "This is the newest version."
      : booked || lap.session ? "It can update by itself when " + waits + "."
      : !lap.online ? "The update can wait for this laptop, for up to 7 days." : "The agent is the Lab program on this laptop.";

    // Why the other requests cannot be asked for now, or "" when they can.
    const rest = "Reset, lock, sleep, restart and Restart agent";
    const blocked = !agent ? (lap.care === false ? "They need the newer agent." : "They show once the laptop has checked in.")
      : started ? rest + " come back when " + VERB(started.verb).the + " is done."
      : booked ? rest + " are not available during a booking, so a test is never interrupted."
      : lap.session ? rest + " are not available during a session, so a test is never interrupted."
      : !lap.online ? rest + " need the laptop to be online."
      : waiting ? rest + " come back when " + VERB(waiting.verb).the + " is done or cancelled." : "";

    let progress = null;
    if (started) {
      const u = started.verb === "update";
      progress = {
        title: u ? "Updating" + (page.newest ? " to " + page.newest : "") : VERB(started.verb).doing,
        line: "Started " + at(started.started, now) + ". " + (u ? "Usually a few minutes." : "Usually under a minute."),
        steps: u ? ["Downloads the new version", "Checks that it is the official release", "Installs it and starts again", "Goes back to " + lap.version + " if anything goes wrong"] : [],
      };
    }
    const queued = [];
    if (waiting) {
      queued.push({ id: waiting.id, title: VERB(waiting.verb).cap + " is waiting", button: "Cancel " + VERB(waiting.verb).the,
        text: (lap.online ? "The laptop takes it the next time it checks in, within a minute." : "The laptop is offline.") + " It is given up at " + by(waiting.expires, now) + "." });
    }
    if (waitingUpdate) {
      queued.push({ id: waitingUpdate.id, title: "Update waiting", button: "Cancel the update",
        text: (waits ? "It installs when " + waits + "." : "It installs the next time the laptop checks in.") + " It is given up on " + L.day(waitingUpdate.expires, now) + " at " + L.time(waitingUpdate.expires) + "." });
    }

    const windows = /^windows/i.test(lap.os || "");
    return {
      states: L.reachLines(lap),
      wakeScreen: !!lap.screenOff && !windows,
      // The server says when another laptop can send the signal (canWake).
      tryWake: !!lap.canWake && lap.waking !== "trying",
      waking: L.waking(lap.name, lap.waking),
      windows: windows ? L.WINDOWS_REACH : "",
      stayOnline: typeof lap.stayOnline === "boolean" ? lap.stayOnline : null,
      tag, sub, using, progress, queued, update, words, blocked, needs: L.needs(lap.missing),
      blockedTitle: started ? "Actions wait" : "Actions",
      restartAgent: agent && !blocked,
      actions: blocked ? [] : ["reset", "lock", "sleep", "restart"],
      install: lap.care === false, unknown: lap.care === null,
      behind: lap.behind ? "Update available: " + page.newest : "",
      notes: L.careNotes(page, now),
      health: L.health(page.health),
      // Only while it is online: an older figure says nothing about now.
      lowDisk: lap.online && page.health && page.health.disk_free <= L.LOW_DISK ? L.lowDisk(lap.name, page.health.disk_free) + "." : "",
      healthOld: page.health && !lap.online ? "Old: from " + by(page.healthAt, now) : "",
    };
  };

  // One line of a laptop's recent history, after the name of who asked.
  L.careSaid = (r) => {
    const v = VERB(r.verb);
    if (r.state === "done") return v.did + ". Done.";
    const how = { waiting: "Waiting.", started: "Started.", failed: "Failed.", cancelled: "Cancelled.", dropped: r.reason === "busy" ? "Not done: it was busy." : "Ran out of time." }[r.state] || "";
    return "asked for " + v.a + ". " + how;
  };

  // The words of "Update all": which laptops go now and which wait.
  L.updatable = (laptops) => (laptops || []).filter((p) => p.behind && p.care === true && !(p.requests || []).some((r) => r.verb === "update" || r.state === "started"));
  L.updateAllWords = (list) => {
    const say = (laps, one, many) => (laps.length ? [L.list(laps.map((p) => p.name)) + " " + (laps.length === 1 ? one : many)] : []);
    const later = list.filter((p) => !p.online), busy = list.filter((p) => p.online && ((p.now && !p.now.mine) || p.session)), now = list.filter((p) => !later.includes(p) && !busy.includes(p));
    return [
      ...say(now, "updates now.", "update now."),
      ...say(busy, "is in use, so it updates when it is free.", "are in use, so they update when they are free."),
      ...say(later, "is offline, so it updates when it is back, within 7 days.", "are offline, so they update when they are back, within 7 days."),
    ].join(" ");
  };

  // ---- people
  L.ROLE = { owner: "Owner", admin: "Admin", host: "Host" };
  L.adminLine = (p) => (p.offered === "admin" ? "Manages the lab once they accept." : "Manages the lab and can use any free laptop.");
  // A host is their bookings (LA9): the laptops, and the one running or next with its end. names: laptop id -> name
  L.hostLine = (p, names, now) => {
    const laps = (p.laptops || []).map((id) => names[id]).filter(Boolean), n = p.next;
    const today = (ms) => new Date(ms).toDateString() === new Date(now).toDateString();
    const when = !n ? "" : n.running ? "Booked now, until " + (today(n.ends) ? "" : L.day(n.ends, now) + ", ") + L.end(n.ends)
      : "Next: " + L.day(n.starts, now) + ", " + L.time(n.starts) + " to " + L.end(n.ends);
    return [laps.length ? L.list(laps) : "", when].filter(Boolean).map((x) => x + ".").join(" ");
  };
  L.person = (p) => p.name || p.email;
  // M3: said before a laptop is removed (`name`) or the lab deleted, when finished recordings are still on it. '' for none.
  L.unsentWords = (n, name) => {
    if (!(n > 0)) return "";
    const one = n === 1;
    return n + " finished recording" + (one ? "" : "s") + (name ? " on " + name : " on this lab’s laptops") + (one ? " is" : " are") + " not uploaded yet. "
      + (name ? "Removing it" : "Deleting") + " now leaves " + (one ? "it" : "them") + (name ? " on that laptop" : " on those laptops") + ", and " + (one ? "it will not reach its host" : "they will not reach their hosts") + ". "
      + "Leave " + (name ? "it" : "the laptops") + " on until " + (one ? "it is" : "they are") + " uploaded.";
  };
  // A lab whose laptops I have something to do with: a role there, or a laptop I may use now (a booking that outlived the role).
  L.usable = (lab) => !!lab.role || (lab.laptops || []).some((p) => p.allowed === true);
  L.tone = (s) => { let h = 0; for (const c of String(s || "")) h = (h * 31 + c.charCodeAt(0)) >>> 0; return ["sage", "terra", "oat", "wheat"][h % 4]; };
  // An account that may use nothing here: the server says which domains may.
  L.domainHeading = (domains) => {
    const list = (Array.isArray(domains) ? domains : []).filter((d) => typeof d === "string" && /^[a-z0-9.-]{3,190}$/i.test(d)).map((d) => "@" + d);
    return list.length ? "Labs are only for " + L.list(list) + " accounts" : "Labs are only for company accounts";
  };

  // ---- cancelling one approved booking from the calendar: only one that is held and has not started. A running one is for Free up,
  // a waiting one for Decline.
  L.canCancel = (b, now) => b.state === "held" && b.starts > now;
  L.cancelWords = (b, laptop, me) => {
    const when = laptop + ", " + L.day(b.starts) + ", " + L.time(b.starts) + " to " + L.end(b.ends) + ".";
    return !!me && String(b.email || "").toLowerCase() === String(me).toLowerCase()
      ? "Your booking: " + when + " Only this one time is cancelled. Your other times stay."
      : (b.name || b.email) + ": " + when + " They get an email, and somebody else can then book the time.";
  };

  // ---- scheduling for somebody (LA8)
  // "Scheduled by Ada" for a booking an owner or admin made for somebody, else "".
  L.scheduledBy = (b) => (b && b.scheduledBy ? "Scheduled by " + (b.scheduledByName || b.scheduledBy) : "");
  // Why nothing was scheduled: who has what when. `taken`: the server's list.
  L.scheduleTaken = (taken, nameOf, done = "scheduled") => {
    const t = (taken || [])[0];
    if (!t) return "Nothing was " + done + ": some of that time is taken. Change the laptops, days or hours.";
    const at = t.held || t, who = t.held ? t.held.name || t.held.email : "";
    const when = L.day(at.starts) + ", " + L.time(at.starts) + " to " + L.end(at.ends);
    const more = taken.length - 1;
    return "Nothing was " + done + ". " + (who ? who + " has " + nameOf(t.laptop) + " on " + when : nameOf(t.laptop) + " is taken on " + when) + "." +
      (more ? " " + more + (more === 1 ? " more time is" : " more times are") + " taken too." : "") + " Change the laptops, days or hours.";
  };

  // ---- History: what an admin did, after their name
  L.history = (item) => {
    const a = item.about || {};
    const who = a.name || a.person || "someone";
    const laps = L.list((a.laptops || []).filter(Boolean));
    const on = laps ? " on " + laps : "";
    const lap = a.name || "a laptop";
    const role = a.role === "owner" ? "the owner" : a.role === "admin" ? "an admin" : "a host";
    const when = (days) => (days && days.length ? ", " + L.dateRange(days.map((d) => d.starts)) + ", " + L.hoursLabel(days) : "");
    switch (item.what) {
      case "lab_created": return "created the lab";
      case "lab_renamed": return "renamed the lab" + (a.from ? " from " + a.from : "") + (a.lab ? " to " + a.lab : "");
      case "lab_deleted": return "deleted the lab";
      case "asked": return "asked to use " + (laps || "laptops");
      case "booked": return "booked " + (laps || "laptops");
      case "scheduled": return "scheduled " + (laps || "laptops") + " for " + who + when(a.days);
      case "given": return "gave a booking" + on + " from " + (a.fromName || a.from || "someone") + " to " + who + when(a.days);
      case "changed": return "changed a booking of " + who + ": now " + laps + when(a.days) + " (was " + L.list((a.wasLaptops || []).filter(Boolean)) + when(a.wasDays) + ")";
      case "cancelled": return a.person ? "cancelled a booking of " + who + on : "cancelled a booking" + on;
      case "approved": return "approved " + who + on;
      case "declined": return "declined " + who + on;
      case "laptop_claimed": return "entered the code for " + lap;
      case "laptop_added": return "added laptop " + lap;
      case "laptop_removed": return "removed laptop " + lap;
      case "laptop_left": return "Laptop " + lap + " left the lab";
      case "laptop_renamed": return "renamed " + (a.from ? "laptop " + a.from : "a laptop") + " to " + lap;
      case "laptop_freed": return "freed up " + lap;
      case "care": {
        if (REACHED[a.verb]) return REACHED[a.verb] + lap;
        const v = VERB(a.verb);
        if (a.result === "asked") return "asked for " + v.a + " of " + lap;
        if (a.result === "done") return v.did.replace(/\bit\b/, lap) + (a.verb === "restart_agent" ? " on " + lap : "") + ". Done.";
        if (a.result === "cancelled") return "cancelled " + v.a + " of " + lap;
        const how = a.result === "failed" ? "Failed." : a.reason === "busy" ? "Not done: it was busy." : "Ran out of time.";
        return "asked for " + v.a + " of " + lap + ". " + how;
      }
      case "person_added": return "added " + who + " as " + role;
      case "person_changed": return "changed access for " + who;
      case "person_removed": return "removed " + who;
      case "person_left": return "left the lab";
      case "role_offered": return "asked " + who + " to be " + role;
      case "role_accepted": return "accepted being " + role;
      case "role_refused": return "said no to being " + role;
      default: return "changed something";
    }
  };

  // ---- what to say when a call did not work
  L.why = (r, fallback, online) => {
    if (r && r.status === 0 && r.body && r.body.sent === false) return "You are offline. Nothing was changed.";
    if (r && r.status === 0 && r.body && r.body.sent) return "Couldn’t reach Greenroom Lab, so it is not known whether that was done. Check, then try again.";
    if (!r || r.status === 0) return online === false ? "You are offline. Try again when you are connected." : "Couldn’t reach Greenroom Lab. Check your connection and try again.";
    if (r.status === 503) return "Greenroom Lab is not ready. Try again in a moment.";
    return (r.body && typeof r.body.error === "string" && r.body.error !== "not found" && r.body.error) || fallback || "That did not work. Try again.";
  };
  L.thumb = (s) => {
    const u = s && s.cloud && s.cloud.thumb;
    return typeof u === "string" && /^\/api\/lab\/sessions\/[0-9m]{1,24}\/thumb\?t=[\w.-]+$/.test(u) ? u : "";
  };
  L.length = (s) => {
    const sec = Math.round((Number(s.ended) - Number(s.started)) / 1000);
    if (!(sec > 0)) return "";
    const h = Math.floor(sec / 3600), m = Math.floor((sec % 3600) / 60);
    return (h ? h + ":" + two(m) : m) + ":" + two(sec % 60);
  };

  // Under a recording on Today: "Lab-01 \u00b7 Thu 31 Dec \u00b7 3 sections", as on the Mac.
  L.recLine = (s, now) => [s.device, L.day(s.started, now), s.sections ? s.sections + (s.sections === 1 ? " section" : " sections") : ""].filter(Boolean).join(" \u00b7 ");

  // Recordings' All / Mine / Shared with me and its search, as the Mac app's: every typed word, in the name, the laptop, who shared it,
  // or the notes (which the server sends for one's own only). It only narrows what the server listed.
  L.recMatches = (x, scope, query) => {
    const mine = x.mine !== false;
    if (scope === "mine" && !mine) return false;
    if (scope === "shared" && mine) return false;
    const hay = [x.title, x.device, mine ? "" : x.owner && x.owner.name, x.notes].filter(Boolean).join("\n").toLowerCase();
    return String(query || "").toLowerCase().split(/\s+/).filter(Boolean).every((w) => hay.includes(w));
  };
  L.recNone = (scope, query) => (String(query || "").trim()
    ? ["No recording matches \u201c" + String(query).trim() + "\u201d.", "Search looks in names, laptops, people and the notes written during your sessions."]
    : ["Nothing here yet", scope === "shared" ? "What people share with you shows up here." : "Your recordings show up here."]);

  if (typeof module !== "undefined" && module.exports) module.exports = L;
  else root.LabRules = L;
})(typeof window !== "undefined" ? window : globalThis);
