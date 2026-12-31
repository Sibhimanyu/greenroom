// /rooms/recording/ (and, with ROOMS_FRONT on, a sent recording's /app/session/?id=…&room=1): every decision and word, as
// data. No DOM, no network, so it runs under node too (server/questions/test/rooms-recording.test.js).
"use strict";
(function (root) {
  const V = {};
  // The older player, which has what this page does not (only some sections, several takes, a planned session). Without
  // room=1 the service never swaps it for this page.
  V.oldPlayer = (id) => "/app/session/?id=" + encodeURIComponent(id);
  V.sentLink = (origin, id) => origin + V.oldPlayer(id) + "&room=1";
  V.handOff = (data) => {
    const d = data || {}, s = d.session || {};
    return !!((d.scope && d.scope.mode && d.scope.mode !== "whole") || (d.takes || []).length > 1 || s.state === "scheduled" || s.state === "cancelled" || s.state === "missed");
  };

  // What the big picture is: {kind: youtube|cloud|live|uploading|stuck|nothing|none, words, line, percent}.
  V.stage = (s, youtube) => {
    if (youtube && !s.youtubeGone) return { kind: "youtube" };
    const c = s && s.cloud;
    if (s && s.hasPackage && c && c.ready !== false && !c.gone) return { kind: "cloud" };
    // Deleted straight in WorkDrive or on YouTube, with nothing left to play. The owner is told where from, as on the Mac.
    if ((c && c.gone) || (youtube && (!c || c.ready === false) && !(c && c.state === "uploading"))) {
      const owner = s.you && s.you.role === "owner";
      return { kind: "deleted", words: !owner ? "This video was deleted." : c && c.gone ? "Deleted from the cloud" : "Deleted from YouTube", line: "" };
    }
    if (s && s.open) return { kind: "live", words: "Still recording", line: "It shows here after it ends." };
    if (c && c.state === "uploading") {
      const pct = typeof c.percent === "number" ? Math.max(0, Math.min(100, Math.floor(c.percent))) : null;
      return { kind: "uploading", words: "Still uploading", line: "Keep Greenroom open on the Mac. It plays here when it is done.", percent: pct };
    }
    if (c && c.state === "pending") return { kind: "uploading", words: "Waiting to upload", line: "It starts when Greenroom is open on the Mac.", percent: null };
    if (c && /^(failed|canceled|stale)$/.test(c.state || "")) return { kind: "stuck", words: "The upload didn\u2019t finish", line: "Open Greenroom on the Mac to try again.", percent: null };
    if (s && s.recorded === false) return { kind: "nothing", words: "Nothing was recorded", line: "" };
    return { kind: "none", words: "No video here yet", line: "Send it from Greenroom on the Mac and it plays here." };
  };
  // For the owner, when another copy still plays: which one was deleted. Nobody else is told.
  V.gone = (s, stage) => {
    if (!s || !s.you || s.you.role !== "owner" || stage.kind === "deleted") return "";
    if (s.cloud && s.cloud.gone) return "Deleted from the cloud";
    return s.youtubeGone ? "Deleted from YouTube" : "";
  };
  // Worth asking again by itself.
  V.again = (stage) => stage.kind === "uploading" || stage.kind === "live";

  V.name = (email) => String(email || "").split("@")[0].split(/[._-]+/).filter(Boolean).map((w) => w[0].toUpperCase() + w.slice(1)).join(" ") || String(email || "");
  V.initials = (name) => { const w = String(name || "").trim().split(/[\s.@_-]+/).filter(Boolean); return (((w[0] || "?")[0] || "?") + (w.length > 1 ? w[w.length - 1][0] : "")).toUpperCase(); };
  const ROLE = { operator: "Operator", moderator: "Moderator", presenter: "Presenter" };
  V.TEAM = { heading: "Your team in this room", send: "Send", all: "Send to all" };
  // The rows to offer: nobody who has it already, nobody twice, at most 20 (the Mac's RoomSendTeamRules).
  V.team = (answer, people) => {
    const seen = new Set((people || []).map((p) => String(p.email).toLowerCase()));
    return (Array.isArray(answer && answer.team) ? answer.team.slice(0, 20) : []).map((m) => {
      const email = String((m && m.email) || "").trim().toLowerCase();
      if (email.indexOf("@") < 1 || !ROLE[m.role] || m.has === true || seen.has(email)) return null;
      seen.add(email);
      return { email, name: String(m.name || "").trim() || email, role: ROLE[m.role] };
    }).filter(Boolean);
  };
  // The email box's own suggestions, the team first. Nothing until something is typed.
  V.suggest = (team, typed) => {
    const t = String(typed || "").trim().toLowerCase();
    if (!t) return [];
    return team.filter((m) => m.email.startsWith(t) || m.name.toLowerCase().split(/\s+/).some((w) => w.startsWith(t)) || m.name.toLowerCase().startsWith(t));
  };

  // What one or several sends came to. results: [{email, ok, delivery, error}]
  V.sent = (results, label) => {
    const ok = results.filter((r) => r.ok), bad = results.filter((r) => !r.ok), unmailed = ok.filter((r) => !(r.delivery && /^sent/.test(r.delivery.mail)));
    const who = (list) => list.map((r) => label(r.email)).join(", ");
    if (bad.length) return { bad: true, words: (ok.length ? "Added " + who(ok) + ". " : "") + (bad[0].error || "Couldn\u2019t send. Try again.") };
    if (unmailed.length) return { bad: true, words: "Added " + who(unmailed) + ", but no email went. Copy the link and send it yourself." };
    return { bad: false, words: "Sent to " + who(ok) + "." };
  };

  // The questions, chat and feedback, only the lists that have something. Feedback comes only to those who may read it.
  V.lists = (data) => {
    const at = (x) => (typeof x.take === "number" ? x.take : null);
    const d = data || {};
    return [
      { id: "chat", title: "Chat", items: (d.chat || []).map((m) => ({ text: m.text, by: m.from, at: at(m) })) },
      { id: "questions", title: "Questions", items: (d.questions || []).map((q) => ({ text: q.text, by: q.name || (q.team ? "" : "Someone"), at: at(q), votes: q.votes > 0 ? q.votes : 0 })) },
      { id: "notes", title: "Feedback", items: (d.notes || []).map((n) => ({ text: n.text, by: n.by, at: at(n) })).sort((a, b) => (a.at === null) - (b.at === null) || a.at - b.at) },
    ].filter((l) => l.items.length);
  };
  // The chat and questions that have a time, as marks on the player's timeline. Only what the answer holds, so only what
  // this person may see.
  V.marks = (data) => V.lists(data).filter((l) => l.id !== "notes").flatMap((l) => l.items.filter((x) => x.at !== null)
    .map((x) => ({ at: x.at, kind: l.id === "chat" ? "chat" : "question", by: x.by || (l.id === "chat" ? "Someone" : ""), words: x.text })));
  // The quiet line for somebody it was sent to.
  V.sentYou = (owner, email) => (owner || "The host") + " sent you this. It opens for " + (email || "the account you signed in with") + ".";
  // Is there anything the older player shows that this page leaves out, for somebody who may want it?
  V.hasMore = (data) => {
    const d = data || {}, you = (d.session && d.session.you) || {};
    return you.role === "owner" || you.role === "editor" || (d.messages || []).length > 0 || (d.sections || []).length > 0;
  };
  if (typeof module !== "undefined" && module.exports) module.exports = V; else root.RoomsRecording = V;
})(this);
