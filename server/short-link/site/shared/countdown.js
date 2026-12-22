// The countdown words of a scheduled session, the browser's copy of countdown() in server/questions/appsail/session-rules.js (docs/specs/crew-invites.md I31).
// Both run the same cases in server/questions/test/session-countdown-fixtures.json, so they cannot drift apart.
"use strict";
(function (root) {
  const DAY = 86400000, MIN = 60000, HOUR = 3600000;
  // `expired` is the server's flag on the plan (one-truth D4): only it makes "Missed"; this file never counts hours itself.
  function countdown(plannedAt, now, state, tzOffsetMin, expired) {
    if (state === "live") return "Live now";
    if (state === "notEnded") return "Not ended";
    if (state === "ended") return "Ended";
    if (state === "canceled" || state === "cancelled") return "Cancelled";
    if (state === "unexpected") return "Ended unexpectedly";
    if (state === "missed") return "Missed";
    if (expired === true) return "Missed";
    const off = Number.isFinite(tzOffsetMin) ? tzOffsetMin : new Date(now).getTimezoneOffset();
    const at = Number(plannedAt) || 0, diff = at - now;
    const dayOf = (ms) => Math.floor((ms - off * MIN) / DAY);
    if (diff < 0) {
      const age = -diff;
      if (age < MIN) return "Due now";
      if (age < HOUR) return "Due " + Math.floor(age / MIN) + " min ago";
      const h = Math.floor(age / HOUR);
      return "Due " + h + (h === 1 ? " hour ago" : " hours ago");
    }
    if (diff <= 10 * MIN) return "Starting soon";
    if (diff < HOUR) return "In " + Math.ceil(diff / MIN) + " min";
    const days = dayOf(at) - dayOf(now);
    if (days === 0) { const h = Math.round(diff / HOUR); return "In " + h + (h === 1 ? " hour" : " hours"); }
    if (days === 1) {
      const l = new Date(at - off * MIN), h = l.getUTCHours(), m = l.getUTCMinutes();
      return "Tomorrow, " + (h % 12 || 12) + ":" + String(m).padStart(2, "0") + " " + (h < 12 ? "AM" : "PM");
    }
    return "In " + days + " days";
  }
  // "Mon 21 Dec, 4:00 PM" in the reader's own zone: the absolute time shown next to the countdown.
  const absolute = (ms) => (Number(ms) > 0 ? new Date(ms).toLocaleString(undefined, { weekday: "short", day: "numeric", month: "short", hour: "numeric", minute: "2-digit" }) : "");
  // The words where the absolute time stands beside them: "Tomorrow" without its own clock time, so a row never says the time twice.
  const short = (...args) => countdown(...args).replace(/^Tomorrow, .*/, "Tomorrow");
  const api = { countdown, short, absolute, TICK_MS: 30000 };
  if (typeof module !== "undefined" && module.exports) module.exports = api;
  else root.PlanCountdown = api;
})(typeof window !== "undefined" ? window : globalThis);
