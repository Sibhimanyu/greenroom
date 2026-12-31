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
  L.time = (ms) => { const d = new Date(ms); return d.getHours() + ":" + two(d.getMinutes()); };
  L.minutes = (ms) => { const d = new Date(ms); return d.getHours() * 60 + d.getMinutes(); };
  L.clock = (mins) => Math.floor(mins / 60) + ":" + two(mins % 60);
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
  // "28 Dec 2026 to 3 Jan 2027"
  L.weekLabel = (from) => {
    const a = new Date(from), b = new Date(L.addDays(from, 6));
    const one = (d, year) => d.getDate() + " " + MO[d.getMonth()] + (year ? " " + d.getFullYear() : "");
    return one(a, a.getFullYear() !== b.getFullYear()) + " to " + one(b, true);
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
    const all = uniq((rows || []).map((r) => L.time(r.starts) + " to " + L.time(r.ends)));
    return all.length > 1 ? "Different each day" : all[0] || "";
  };
  L.list = (names) => (names.length < 2 ? names.join("") : names.slice(0, -1).join(", ") + " and " + names[names.length - 1]);

  // ---- laptops
  const STATES = { free: { word: "Free now", dot: "g" }, in_use: { word: "In use", dot: "r" }, not_ready: { word: "Not ready", dot: "off" } };
  L.state = (state) => STATES[state] || STATES.not_ready;
  const until = (ms, now) => (L.dayStart(ms) === L.dayStart(now) ? L.time(ms) + " today" : L.time(ms) + " on " + L.day(ms));
  // The line under "Free now / In use / Not ready" for somebody asking: never a name.
  L.freeLine = (lap, now) => {
    if (lap.state === "in_use") return lap.freeAt > now ? "Free from " + until(lap.freeAt, now) + "." : "Being used now.";
    if (lap.state === "not_ready") return "Switched off or offline. You can still ask for a later day.";
    return "Nobody has it right now.";
  };
  L.ago = (ms, now) => {
    const m = Math.floor((now - ms) / 60000);
    const n = (k, w) => k + " " + w + (k === 1 ? "" : "s") + " ago";
    if (m < 1) return "just now";
    if (m < 60) return n(m, "minute");
    if (m < 60 * 24) return n(Math.floor(m / 60), "hour");
    return n(Math.floor(m / 1440), "day");
  };
  // An admin's row: who has it and until when. `week`: this week's held bookings, or null when they could not be read.
  L.adminLaptop = (lap, week, now) => {
    const tag = lap.state === "in_use" ? { word: "In use", dot: "r" } : lap.online ? { word: "Online", dot: "g" } : { word: "Offline", dot: "off" };
    const parts = [];
    if (lap.state === "in_use" && lap.now) parts.push((lap.now.name || lap.now.email) + ", until " + until(lap.now.ends, now).replace(/ today$/, "") + ".");
    if (!lap.online) parts.push(lap.seen > 0 ? "Last seen " + L.ago(lap.seen, now) + "." : "Not seen yet.");
    if (lap.state !== "in_use" && lap.online) {
      const next = week && week.filter((b) => b.laptop === lap.laptop && b.state === "held" && b.starts > now).sort((a, b) => a.starts - b.starts)[0];
      parts.push(!week ? "Free now." : next ? "Free. Next booking " + L.day(next.starts) + ", " + L.time(next.starts) + "." : "Free. No more bookings this week.");
    }
    return { tag, line: parts.join(" ") };
  };

  // ---- people
  L.ROLE = { owner: "Owner", admin: "Admin", host: "Host" };
  // names: laptop id -> name
  L.access = (p, names, now) => {
    if (p.role === "owner" || p.role === "admin") return "No end date";
    if (p.active === false) return "Access ended";
    const laps = (p.laptops || []).map((id) => names[id]).filter(Boolean);
    const what = !(p.laptops || []).length ? "All laptops" : laps.length ? L.list(laps) : "No laptops";
    return what + (p.until > 0 ? ", until " + L.day(p.until, now) : ", no end date");
  };
  L.person = (p) => p.name || p.email;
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
    const when = laptop + ", " + L.day(b.starts) + ", " + L.time(b.starts) + " to " + L.time(b.ends) + ".";
    return !!me && String(b.email || "").toLowerCase() === String(me).toLowerCase()
      ? "Your booking: " + when + " Only this one time is cancelled. Your other times stay."
      : (b.name || b.email) + ": " + when + " They get an email, and somebody else can then book the time.";
  };

  // ---- History: what an admin did, after their name
  L.history = (item) => {
    const a = item.about || {};
    const who = a.name || a.person || "someone";
    const laps = L.list((a.laptops || []).filter(Boolean));
    const on = laps ? " on " + laps : "";
    const lap = a.name || "a laptop";
    const role = a.role === "owner" ? "the owner" : a.role === "admin" ? "an admin" : "a host";
    switch (item.what) {
      case "lab_created": return "created the lab";
      case "lab_renamed": return "renamed the lab" + (a.from ? " from " + a.from : "") + (a.lab ? " to " + a.lab : "");
      case "lab_deleted": return "deleted the lab";
      case "asked": return "asked to use " + (laps || "laptops");
      case "booked": return "booked " + (laps || "laptops");
      case "cancelled": return a.person ? "cancelled a booking of " + who + on : "cancelled a booking" + on;
      case "approved": return "approved " + who + on;
      case "declined": return "declined " + who + on;
      case "laptop_added": return "added laptop " + lap;
      case "laptop_removed": return "removed laptop " + lap;
      case "laptop_left": return "Laptop " + lap + " left the lab";
      case "laptop_renamed": return "renamed " + (a.from ? "laptop " + a.from : "a laptop") + " to " + lap;
      case "laptop_freed": return "freed up " + lap;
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

  if (typeof module !== "undefined" && module.exports) module.exports = L;
  else root.LabRules = L;
})(typeof window !== "undefined" ? window : globalThis);
