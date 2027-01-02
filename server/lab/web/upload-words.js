// The words for a recording on its way to WorkDrive (docs/specs/lab-web.md LW12), the same on the ended page and in Recordings. From the
// `upload` of either answer (../API-live.md "What the pages are told", "The list of recordings"). Nothing is said that the server did not say:
// no number without a finished piece, no time left. Runs under node too (test/upload-words.test.js).
"use strict";
(function (root) {
  const W = {};
  const pad = (n) => String(n).padStart(2, "0");
  // A time of day, 12-hour whatever the computer is set to: "4:05 PM", never broken over two lines (docs/specs/lab-same.md "Times of day").
  // The one place for it here and on the recording and ended pages: to become lab-rules.js's function when the two are merged.
  W.time = (ms) => { const d = new Date(Number(ms)); return (d.getHours() % 12 || 12) + ":" + pad(d.getMinutes()) + "\u00a0" + (d.getHours() < 12 ? "AM" : "PM"); };
  const DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const date = (d, now) => d.getDate() + " " + MONTHS[d.getMonth()] + (d.getFullYear() === new Date(now).getFullYear() ? "" : " " + d.getFullYear());
  const sameDay = (d, now) => d.toDateString() === new Date(now).toDateString();
  // "today, 3:20 PM", "Wed 30 Dec, 11:10 AM"; "" for nothing.
  W.when = (ms, now) => {
    if (!(Number(ms) > 0)) return "";
    const d = new Date(Number(ms));
    return (sameDay(d, now) ? "today" : DAYS[d.getDay()] + " " + date(d, now)) + ", " + W.time(d);
  };
  const heard = (ms, now) => { const d = new Date(Number(ms)); return sameDay(d, now) ? "at " + W.time(d) : "on " + date(d, now) + " at " + W.time(d); };

  // The owner's step, when there is one: "workdrive", "permission" or "".
  W.need = (u) => (!u ? "" : u.need || (u.state === "problem" && (u.why === "workdrive" || u.why === "permission") ? u.why : ""));
  // Worth asking again often: something is moving, or may start by itself.
  W.moving = (u) => !u || (u.state !== "done" && !W.need(u) && !u.offline && !u.removed && (u.state === "waiting" || u.state === "uploading"));

  // o: {laptop (its name, "" for a Mac's own upload), mine, owner (first name), now}
  // -> {title, line, percent (a number or null), warn, need}
  W.words = (u, o) => {
    u = u || { state: "waiting" };
    const laptop = o.laptop || (o.mine ? "your Mac" : (o.owner || "the owner") + "’s Mac");
    const Laptop = laptop.charAt(0).toUpperCase() + laptop.slice(1);
    const percent = Number(u.percent) > 0 ? Math.min(100, Math.round(u.percent)) : null;
    const out = (title, line, warn) => ({ title, line: line || "", percent: null, warn: !!warn, need: W.need(u) });
    if (u.state === "done") return out("In WorkDrive");
    const need = W.need(u), kept = "It stays on " + laptop + " until then.", who = o.owner || "The owner";
    if (need === "workdrive") return out(o.mine ? "Connect WorkDrive again" : who + " must connect WorkDrive again", kept, true);
    if (need === "permission") return out(o.mine ? "Allow uploads" : who + " must allow uploads", kept, true);
    if (u.removed) return out(Laptop + " was removed from the lab", "Its recording is still on that laptop.", true);
    if (u.offline) {
      const last = Number(u.seen) > 0 ? "Last heard " + heard(u.seen, o.now) + ". " : "";
      const next = percent !== null ? "Wake it and it carries on from " + percent + "%."
        : u.state === "waiting" ? "Wake it and the upload starts." : "Wake it and the upload carries on.";
      return out(Laptop + " is offline", last + next, true);
    }
    const state = u.state === "problem" ? u.why : u.state;
    if (state === "uploading") return Object.assign(out(percent === null ? "Uploading" : "Uploading " + percent + "%"), { percent });
    if (state === "stalled") return out("Upload paused", Laptop + " has sent nothing for a while. It tries again by itself.", true);
    if (state === "failed") return out("The upload did not finish", o.laptop ? Laptop + " tries again by itself." : "Open Greenroom Lab on " + laptop + " to try again.", true);
    return out("Getting ready on " + laptop, "The upload starts by itself.");
  };
  // In one line, where there is no room for a row.
  W.line = (u, o) => { const w = W.words(u, o); return w.line ? w.title + ". " + w.line : w.title; };

  if (typeof module === "object" && module.exports) module.exports = W;
  else root.LabUpload = W;
})(typeof window === "object" ? window : globalThis);
