// The web app's pure decisions (docs/specs/accounts.md A7): what the sidebar lists, how a list of sessions is filtered and sorted, the words for
// dates, lengths and roles, the timeline of a session, the reaction bars, who may share, and when the localhost demo is on.
// No DOM, no clock of its own (the time is passed in), so it runs under node too (server/questions/test/app-rules.test.js).
"use strict";
(function (root) {
  const R = {};

  // ---- places
  // The sidebar, in order. `match` is the page ids that light the item (a session page lights "Sessions" or "Shared with me" by who owns it).
  R.NAV = [
    { id: "home", label: "Home", href: "/app/", icon: "home" },
    { id: "sessions", label: "Sessions", href: "/app/sessions/", icon: "film" },
    { id: "shared", label: "Shared with me", href: "/app/shared/", icon: "people" },
  ];
  R.ACCOUNT = { id: "account", label: "Account", href: "/app/account/", icon: "gear" };
  R.TITLES = { home: "Home", sessions: "Sessions", shared: "Shared with me", session: "Session", account: "Account" };
  // Which nav item is lit for a page; a session you own sits under Sessions, one shared with you under Shared with me.
  R.activeNav = (page, mine) => (page === "session" ? (mine === false ? "shared" : "sessions") : page);

  // ---- the demo (localhost only, like the crew page's #demo)
  R.isLocal = (hostname) => /^(localhost|127\.0\.0\.1|\[::1\])$/.test(String(hostname || ""));
  R.demoMode = (hostname, hash, stored) => R.isLocal(hostname) && (/(^|[#&])demo(=|&|$)/.test(String(hash || "")) || stored === "1");

  // ---- people
  R.initials = (name, email) => {
    const words = String(name || "").trim().split(/\s+/).filter(Boolean);
    if (words.length >= 2) return (words[0][0] + words[words.length - 1][0]).toUpperCase();
    if (words.length === 1) return words[0].slice(0, 2).toUpperCase();
    const e = String(email || "").trim();
    return e ? e[0].toUpperCase() : "?";
  };
  R.firstName = (name, email) => {
    const w = String(name || "").trim().split(/\s+/)[0];
    if (w) return w;
    const e = String(email || "").split("@")[0];
    return e ? e[0].toUpperCase() + e.slice(1) : "";
  };
  // One of three tints (all design tokens) so a row of avatars reads as different people.
  R.tone = (name) => { let h = 0; for (const c of String(name || "")) h = (h * 31 + c.charCodeAt(0)) >>> 0; return h % 3; };
  R.greeting = (hour, name) => {
    const h = Number(hour);
    const part = h >= 5 && h < 12 ? "Good morning" : h >= 12 && h < 18 ? "Good afternoon" : "Good evening";
    return name ? part + ", " + name : part;
  };
  R.ROLE_LABELS = { owner: "Owner", crew: "Crew", invited: "Can view", editor: "Can edit", operator: "Operator", moderator: "Moderator" };
  R.roleLabel = (role) => R.ROLE_LABELS[role] || "Can view";
  // What the signed-in reader may do with a session (server rules, A5 and W71): the host and operators invite, only the host removes.
  R.sharePlan = (you, canShare) => ({ canInvite: !!canShare, canRemove: you === "owner", canSetVideo: you === "owner" });

  // ---- dates and lengths (local time; the month names are fixed so the words do not depend on the browser's locale)
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const dayStart = (ms) => { const d = new Date(ms); return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime(); };
  const pad2 = (n) => String(n).padStart(2, "0");
  R.timeOf = (ms) => { const d = new Date(Number(ms)); return pad2(d.getHours()) + ":" + pad2(d.getMinutes()); };
  // "Today", "Yesterday", "12 Dec", "12 Dec 2025"; "" for nothing.
  R.dayLabel = (ms, now) => {
    const t = Number(ms);
    if (!(t > 0)) return "";
    const diff = Math.round((dayStart(now) - dayStart(t)) / 86400000);
    if (diff === 0) return "Today";
    if (diff === 1) return "Yesterday";
    const d = new Date(t), n = new Date(now);
    return d.getDate() + " " + MONTHS[d.getMonth()] + (d.getFullYear() === n.getFullYear() ? "" : " " + d.getFullYear());
  };
  R.dateTime = (ms, now) => (Number(ms) > 0 ? R.dayLabel(ms, now) + ", " + R.timeOf(ms) : "");
  // 4_320_000 -> "1 h 12 min"; under a minute -> "under a minute"; no end -> "".
  R.lengthLabel = (started, ended) => {
    const s = Number(started), e = Number(ended);
    if (!(s > 0) || !(e > s)) return "";
    const min = Math.round((e - s) / 60000);
    if (min < 1) return "under a minute";
    return min >= 60 ? Math.floor(min / 60) + " h" + (min % 60 ? " " + (min % 60) + " min" : "") : min + " min";
  };
  R.lastSeenLabel = (ms, now) => {
    if (!(Number(ms) > 0)) return "Never used";
    const d = R.dayLabel(ms, now);
    return "Last used " + (d === "Today" || d === "Yesterday" ? d.toLowerCase() : d);
  };
  R.plural = (n, one, many) => n + " " + (n === 1 ? one : many || one + "s");

  // ---- the lists
  R.matches = (s, q) => {
    const words = String(q || "").toLowerCase().split(/\s+/).filter(Boolean);
    if (!words.length) return true;
    const hay = [s.title, s.owner && s.owner.name, (s.crew || []).map((c) => c.name).join(" ")].join(" ").toLowerCase();
    return words.every((w) => hay.includes(w));
  };
  // view: "mine" (owned), "shared" (not mine), "all". dir: "new" (default) or "old".
  R.view = (list, { view = "all", q = "", dir = "new", cloud = false } = {}) => {
    const keep = (list || []).filter((s) => (view === "mine" ? s.mine : view === "shared" ? !s.mine : true) && (!cloud || R.isReady(s)) && R.matches(s, q));
    return keep.sort((a, b) => (dir === "old" ? a.started - b.started : b.started - a.started));
  };
  R.counts = (list) => ({ mine: (list || []).filter((s) => s.mine).length, shared: (list || []).filter((s) => !s.mine).length, cloud: (list || []).filter((s) => R.isReady(s)).length });
  // ONE reading of the server's cloud state (package-state.js is the source of truth; the web only draws it).
  // `state`: ready | uploading | canceled | failed | stale | pending. `ready` = a committed copy exists; an update that is
  // uploading, canceled or failed leaves it true (the previous version stays live) and says so in `note`.
  R.cloudState = (s) => {
    const c = s && s.cloud;
    if (!c) return null;
    const state = c.state || (c.ready === false ? "pending" : "ready");
    const ready = c.ready !== false && (c.state ? c.ready === true : true);
    const pct = Number.isFinite(Number(c.percent)) && c.percent !== null ? Math.max(0, Math.min(100, Math.floor(Number(c.percent)))) : null;
    const words = state === "uploading" ? (pct === null ? "Uploading" : "Uploading " + pct + "%") : state === "canceled" ? "Upload canceled" : state === "failed" || state === "stale" ? "Upload didn’t finish" : state === "pending" ? "Waiting for the Mac app to start uploading" : "In the cloud";
    const retry = "Open the Mac app to try again.";
    return {
      state, ready, percent: pct,
      label: ready ? "In the cloud" : words,
      note: ready && state !== "ready" ? (state === "uploading" ? (pct === null ? "Updating" : "Updating " + pct + "%") : state === "canceled" ? "Update canceled" : "Update didn’t finish") : "",
      hint: state === "ready" ? "" : state === "uploading" ? "The Mac app is uploading this session. Keep it open until it finishes." : state === "pending" ? "The Mac app has not started the upload yet." : retry,
      tone: !ready ? (state === "uploading" ? "busy" : state === "pending" ? "busy" : "warn") : state === "ready" ? "ok" : state === "uploading" ? "ok" : "warn",
    };
  };
  // In the cloud for real (a committed copy exists). Counts and the "In the cloud" filter use this, never the mere presence of a row.
  R.isReady = (s) => { const c = R.cloudState(s); return c ? c.ready : !!(s && s.hasPackage); };
  // The cloud facts of a session (a saved editable copy in the owner's WorkDrive); null when it has none.
  R.cloudInfo = (s) => {
    const c = s && s.cloud;
    if (!c) return null;
    const v = Number(c.versions) || 0, st = R.cloudState(s);
    return {
      label: st.label, state: st.state, ready: st.ready, note: st.note, hint: st.hint, tone: st.tone,
      versionsLabel: v > 0 ? R.plural(v, "version") : "",
      sharedLabel: s.mine ? (Number(s.sharedCount) > 0 ? "Shared with " + R.plural(Number(s.sharedCount), "person", "people") : "Not shared") : "",
      storedIn: !st.ready ? "Not in the cloud yet" : s.mine ? "Stored in your WorkDrive" : "Stored in " + ((s.owner && s.owner.name) || "the owner") + "’s WorkDrive",
    };
  };
  R.openInMacLink = (id) => "greenroom://session?id=" + encodeURIComponent(id);
  // A file size in words: 12345 -> "12 KB", 5200000 -> "5.2 MB".
  R.sizeLabel = (n) => {
    const b = Number(n) || 0;
    if (b < 1000) return b + " B";
    if (b < 1e6) return Math.round(b / 1e3) + " KB";
    if (b < 1e9) return (Math.round(b / 1e5) / 10) + " MB";
    return (Math.round(b / 1e8) / 10) + " GB";
  };
  // A saved cloud session has no live room: nothing to show in the notes and questions tabs.
  R.cloudOnly = (s) => !!(s && s.cloud) && !(s.crewCount > 0) && !s.youtubeId && !(s.noteCount > 0) && !(s.questionCount > 0);
  // Which video the session page shows (W127): a YouTube id wins; else the cloud copy plays in the page; else nothing yet.
  R.videoSource = (s) => (s && s.youtubeId ? "youtube" : s && s.cloud && R.cloudState(s).ready && s.cloud.ready !== false ? "cloud" : "none");
  // Whether this browser can play a preview ({type: "video/mp4"}): canPlay is the <video>'s own canPlayType; "" means no.
  R.canPlayHere = (type, canPlay) => !!type && typeof canPlay === "function" && canPlay(type) !== "";
  // The preview address lasts an hour; the page asks again once a playback error comes after the last five minutes of it, or after it ran out.
  R.previewStale = (expiresAt, now) => !(Number(expiresAt) > now + 5 * 60000);
  R.UNPLAYABLE = "This recording can’t play in the browser. Open it in the Greenroom app.";
  R.recent = (list, view, n) => R.view(list, { view }).slice(0, n);
  // A line of small facts under a title.
  R.facts = (s, now) => [R.dayLabel(s.started, now), R.lengthLabel(s.started, s.ended), s.mine ? "" : "by " + ((s.owner && s.owner.name) || "someone")].filter(Boolean).join(" · ");
  R.YT = /^[A-Za-z0-9_-]{6,20}$/;
  R.thumb = (id) => (R.YT.test(String(id || "")) ? "https://i.ytimg.com/vi/" + id + "/mqdefault.jpg" : "");
  // The pictures a session can show, best first: its YouTube thumbnail, then the cloud copy's poster (a signed, short-lived address from
  // the list). Each is tried in turn; with none left the card keeps its icon.
  R.thumbSources = (s) => {
    const out = [], yt = R.thumb(s && s.youtubeId);
    if (yt) out.push(yt);
    const c = s && s.cloud, u = c && c.thumb;
    if (typeof u === "string" && /^(\/api\/library\/sessions\/[0-9m]{1,24}\/thumb\?t=[\w.-]+|\/app\/demo-thumbs\/[a-z0-9-]+\.svg)$/.test(u) && R.isReady(s)) out.push(u);
    return out;
  };

  // ---- a code typed on Home: what the server says it is -> what to offer (the same rules as the site home, home/rules.js)
  R.codeHint = (kind) => (kind === "audience" ? "ask" : kind === "team" ? "team" : "none");

  // ---- sharing
  // "ada@x.org, bo@x.org\ncy@x.org" -> {valid: [...unique, lower case], invalid: [...]}.
  const EMAIL = /^[A-Za-z0-9._+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}$/;
  R.parseEmails = (text) => {
    const valid = [], invalid = [];
    for (const raw of String(text || "").split(/[\s,;]+/).filter(Boolean)) {
      if (EMAIL.test(raw)) { const e = raw.toLowerCase(); if (!valid.includes(e)) valid.push(e); } else invalid.push(raw);
    }
    return { valid, invalid };
  };
  R.accessWord = (canEdit) => (canEdit ? "edit" : "view");

  // ---- the session page
  // Notes and questions as one list in time order. `seek` is the take second a click jumps the video to (notes carry it; a question does not).
  R.timeline = (d) => {
    const notes = (d.notes || []).map((n) => ({ kind: "note", id: n.id, at: n.at, text: n.text, who: n.by || "", role: n.role || "", seek: n.take === null || n.take === undefined ? null : Math.max(0, Number(n.take)), reactions: n.reactions || {} }));
    const qs = (d.questions || []).map((q) => ({ kind: "question", id: q.id, at: q.at, text: q.text, who: q.name || "Audience", role: "", seek: null, votes: q.votes || 0, answered: q.status === "answered" }));
    return notes.concat(qs).sort((a, b) => a.at - b.at);
  };
  // The tabs of the session page, with counts; Messages and Reactions only when there is something to show.
  R.tabs = (d) => {
    const t = R.timeline(d);
    const out = [{ id: "timeline", label: "Timeline", count: t.length }, { id: "questions", label: "Questions", count: (d.questions || []).length }, { id: "notes", label: "Notes", count: (d.notes || []).length }];
    if ((d.messages || []).length) out.push({ id: "messages", label: "Messages", count: d.messages.length });
    if (d.reactions && d.reactions.total) out.push({ id: "reactions", label: "Reactions", count: d.reactions.total });
    return out;
  };
  R.emoji = (map) => Object.entries(map || {}).filter(([, n]) => n > 0).sort((a, b) => b[1] - a[1]).map(([k, n]) => k + " " + n).join("  ");
  // The reaction graph: one bar per 10 s bucket from the start. A long session is folded so there are at most `max` bars (each then covers `step` buckets).
  R.BUCKET_MS = 10000;
  R.reactionBars = (buckets, started, ended, max = 120) => {
    const s = Number(started), e = Math.max(Number(ended) || 0, s);
    const len = Math.max(1, Math.ceil((e - s) / R.BUCKET_MS));
    const step = Math.max(1, Math.ceil(len / max));
    const cells = Math.ceil(len / step);
    const n = new Array(cells).fill(0), takes = new Array(cells).fill(null);
    for (const b of buckets || []) {
      const i = Math.floor((Number(b.t) - s) / R.BUCKET_MS);
      if (i < 0 || i >= len) continue;
      const c = Math.floor(i / step);
      n[c] += Number(b.n) || 0;
      if (takes[c] === null && b.take !== null && b.take !== undefined) takes[c] = Number(b.take);
    }
    const top = Math.max(0, ...n);
    return { step, seconds: step * R.BUCKET_MS / 1000, max: top, bars: n.map((v, i) => ({ i, at: i * step * R.BUCKET_MS / 1000, take: takes[i], n: v, h: top ? v / top : 0 })) };
  };
  // The busiest moment, as seconds into the take; null when nothing.
  R.peak = (graph) => { const b = graph.bars.reduce((m, x) => (x.n > m.n ? x : m), { n: 0, at: 0 }); return b.n > 0 ? b : null; };
  R.clock = (sec) => { const n = Math.max(0, Math.floor(Number(sec) || 0)); const h = Math.floor(n / 3600); return (h ? h + ":" + pad2(Math.floor(n / 60) % 60) : Math.floor(n / 60)) + ":" + pad2(n % 60); };

  if (typeof module !== "undefined" && module.exports) module.exports = R;
  else root.AppRules = R;
})(typeof window !== "undefined" ? window : globalThis);
