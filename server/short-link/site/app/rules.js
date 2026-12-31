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
  R.TITLES = { home: "Home", sessions: "Sessions", shared: "Shared with me", session: "Session", deleted: "Recently deleted", account: "Account", lab: "Lab" };
  // Greenroom Lab (docs/specs/lab-web.md): in the menu only for someone who has, or was sent, a Lab recording. shell.js asks the server at most
  // every LAB_HAS_MS and remembers the answer for that account, so no page waits for it.
  R.LAB = { id: "lab", label: "Lab", href: "/app/lab/", icon: "video" };
  R.LAB_HAS_MS = 10 * 60 * 1000;
  R.labHasKey = (email) => "gr.lab.has:" + String(email || "").toLowerCase();
  // What was kept (the stored text) -> {has, fresh}.
  R.labHas = (raw, now) => {
    let o = null;
    try { o = JSON.parse(raw); } catch (_) { /* nothing kept */ }
    const at = Number(o && o.at);
    return { has: !!(o && o.has === true), fresh: at > 0 && at <= now && now - at < R.LAB_HAS_MS };
  };
  // Which nav item is lit for a page; a session you own sits under Sessions, one shared with you under Shared with me.
  R.activeNav = (page, mine) => (page === "session" ? (mine === false ? "shared" : "sessions") : page === "deleted" ? "sessions" : page);

  // ---- scheduled sessions and crew invites (docs/specs/one-session.md S1 to S30)
  // The one state word of a session, as the server says it: Scheduled, Live now, Ended, Cancelled, Missed, Not recorded (and Not ended, Ended unexpectedly).
  // A session not started yet has an empty word from the server, so it reads Scheduled; a finished one with nothing recorded (`recorded: false`) reads Not recorded.
  R.stateWord = (s) => (!s ? "" : s.recorded === false && !(s.open === true && !s.endedUnexpectedly) ? "Not recorded" : s.stateWord || (s.state === "scheduled" ? "Scheduled" : ""));
  R.stateTone = (s) => (!s ? "plain" : s.state === "live" ? "live" : s.state === "scheduled" ? "plain" : s.state === "missed" || s.state === "unexpected" ? "warn" : "quiet");
  // The chip in a list: the heading (Upcoming, Past, Live now) already says the usual word, so only the exceptions are shown.
  R.chipWord = (s) => { const w = R.stateWord(s); return w === "Scheduled" || w === "Ended" || w === "Live now" ? "" : w; };
  // The tag on every row: Stage, Meeting · Zoom or Recording. An invite list item with no mode is a Stage (only Stage has crew).
  R.modeTag = (mode) => R.MODE_LABELS[mode || "stage"] || "Stage";
  R.hasCrew = (s) => !!s && (s.mode || "stage") === "stage";
  // A session that has not started: it shows its plan (time, host, people), not a video page.
  R.isPlanOnly = (s) => !!s && (s.state === "scheduled" || s.state === "cancelled" || s.state === "missed") && !(Number(s.started) > 0);
  // Edit and Cancel are the planner's (the owner before start), and only while it has not started.
  R.scheduledActions = (s, role) => ({ edit: !!s && s.state === "scheduled" && role === "owner", cancel: !!s && s.state === "scheduled" && role === "owner" });
  // Live now and Upcoming from the library rows and GET /api/schedule/upcoming. A live item that the library already lists as a live card is shown once.
  // An invited item's own `id` is the invite; its session id is `session`.
  R.sessionIdOf = (i) => String((i && (i.session || i.id)) || "");
  R.splitUpcoming = (items, liveRows) => {
    const shown = new Set((liveRows || []).map((s) => String(s.id)));
    const list = items || [];
    // An unscheduled session (`unscheduled: true`) has no planned time: it is under Live now while it is open and never in Upcoming.
    return { live: list.filter((i) => i.kind !== "zoom" && i.state === "live" && !shown.has(R.sessionIdOf(i))), upcoming: list.filter((i) => !i.unscheduled && (i.kind === "zoom" || i.state !== "live")) };
  };
  // Past: everything of this view that is not still to come and not live.
  R.past = (list, opts) => R.view(list, opts).filter((s) => !R.isLive(s));
  R.when = (s) => Number(s && (s.started || s.plannedAt)) || 0;
  R.roleName = (role) => (role === "operator" ? "Operator" : role === "presenter" ? "Presenter" : "Moderator");
  // One invite, in words: what happened to it, whether the owner needs to copy the link, and the tone for the badge.
  R.inviteLine = (i) => {
    if (i.state === "joined") return { label: "Joined", tone: "ok", copy: false };
    if (i.state === "missed") return { label: "Didn\u2019t join", tone: "plain", copy: false };
    if (i.state === "cancelled") return { label: "Cancelled", tone: "plain", copy: false };
    if (i.state === "expired") return { label: "Expired", tone: "warn", copy: false };
    if (i.mail === "sent") return { label: "Sent", tone: "plain", copy: false };
    if (i.mail === "failed") return { label: "Email did not send", tone: "warn", copy: true };
    if (i.mail === "needs_mail") return { label: "Email not sent", tone: "warn", copy: true };
    return { label: "Email not set up", tone: "warn", copy: true };
  };
  // I12 (owner decisions 2026-12-20): Mail is asked for when it is needed. "Allow Zoho Mail" opens the Mail consent (WorkDrive's too when it is not connected yet).
  R.MAIL_ALLOW_PATH = "/api/workdrive/connect?mail=1";
  R.MAIL_ASK_LINE = "Send from your own address?";
  R.MAIL_ALLOW_LABEL = "Allow Zoho Mail";
  // The small line under an invite or share form: what /api/workdrive/status says about the sender's own mail.
  // st = {configured, connected, mailState: "on" | "blocked" | "off", mailFrom?}. null when invites leave from their own address (or the status is unknown).
  R.mailNotice = (st) => {
    if (!st || st.configured === false) return null;
    if (st.connected && st.mailState === "on") return null;
    if (st.connected && st.mailState === "blocked") return { text: "Your organization doesn\u2019t allow Greenroom to send from your mail. Sharing works; invites come from " + (st.mailFrom || "Greenroom\u2019s address") + ".", action: "", href: "", note: st.adminNote || "" };
    return { text: R.MAIL_ASK_LINE, action: R.MAIL_ALLOW_LABEL, href: R.MAIL_ALLOW_PATH };
  };
  // What a resend button says: from the person's own address once they have allowed Mail.
  R.resendLabel = (mailState, fallback) => (mailState === "on" ? "Resend from my address" : fallback);
  R.mailResult = (i, wanted) => {
    if (i.mail === "sent") return { text: i.mailFrom ? "Sent from " + i.mailFrom + " to " + i.email + "." : "Email sent to " + i.email + ".", allow: false };
    if (i.mail === "failed") return { text: "The email did not go out. Copy the link and send it yourself.", allow: false };
    if (i.mail === "needs_mail") return { text: "Copy the link and send it yourself.", allow: false };
    return { text: wanted ? "Email is not set up on this server yet. Copy the link and send it yourself." : "Not emailed. Copy the link and send it yourself.", allow: false };
  };
  // I44: a presenter is not crew, so a plan's people are shown in two groups: the crew (operators, moderators) and the presenters.
  R.splitInvites = (invites) => ({ crew: (invites || []).filter((i) => i.role !== "presenter"), presenters: (invites || []).filter((i) => i.role === "presenter") });
  // "2 invited, 1 joined" for a plan's people; "Nobody invited yet" for none.
  R.inviteSummary = (invites) => {
    const list = (invites || []).filter((i) => i.state !== "revoked"), joined = list.filter((i) => i.state === "joined").length;
    if (!list.length) return "Nobody invited yet";
    return list.length + " invited" + (joined ? ", " + joined + " joined" : "");
  };
  // The line for a session with nothing to list: `hadInvites` (the server's `invitedCount`) so "Nobody was invited." never shows for one that had some.
  R.nobodyWords = (p, canInvite) => (p && p.invitedCount > 0 ? "The invites for this session were withdrawn." : canInvite ? "Nobody invited yet. Invite the people who will run this with you." : "Nobody was invited.");
  // "Host: Meera" on the planner's card (the name, else the start of the email); "" when the planner hosts.
  R.hostLine = (p) => (p && p.host && p.host.email ? "Host: " + (p.host.name || p.host.email.split("@")[0]) : "");
  // What the planner is told about the host opening it: "Not opened yet" until the named host first opens the scheduled session, then "Opened 5 min ago".
  // "" when there is no other host (the planner hosts), when the reader is the host (`hostingFor`), or the session is neither scheduled nor live.
  R.hostSeenLine = (p, now) => {
    if (!p || !p.host || !p.host.email || p.hostingFor || !(p.state === "scheduled" || p.state === "live")) return "";
    if (!(p.hostSeenAt > 0)) return "Not opened yet";
    const age = Math.max(0, (now === undefined ? Date.now() : now) - p.hostSeenAt), min = Math.floor(age / 60000), h = Math.floor(min / 60), d = Math.floor(h / 24);
    return "Opened " + (min < 1 ? "just now" : min < 60 ? min + " min ago" : h < 24 ? h + (h === 1 ? " hour ago" : " hours ago") : d + (d === 1 ? " day ago" : " days ago"));
  };
  // The value of a <input type="datetime-local"> for a time, and back (both in the browser's own zone).
  R.toLocalInput = (ms) => { const d = new Date(ms), p = (n) => String(n).padStart(2, "0"); return d.getFullYear() + "-" + p(d.getMonth() + 1) + "-" + p(d.getDate()) + "T" + p(d.getHours()) + ":" + p(d.getMinutes()); };
  R.fromLocalInput = (v) => { const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(String(v || "")); return m ? new Date(+m[1], +m[2] - 1, +m[3], +m[4], +m[5]).getTime() : null; };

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
  R.ROLE_LABELS = { owner: "Owner", crew: "Crew", invited: "Can view", editor: "Can edit", operator: "Operator", moderator: "Moderator", presenter: "Presenter" };
  R.roleLabel = (role) => R.ROLE_LABELS[role] || "Can view";
  // What the signed-in reader may do with a session (server rules, W150): the owner and anyone with Can edit invite (the server's canShare says so; this
  // page never decides it), only the owner removes people or changes a role.
  R.sharePlan = (you, canShare) => ({ canInvite: !!canShare, canRemove: you === "owner", canChangeRole: you === "owner", canSetVideo: you === "owner",
    // Sections (SC14): the owner sets any scope; Can edit people set one only when inviting someone new, never on a person already there.
    canScope: !!canShare, canChangeScope: you === "owner" });

  // ---- the actions of a session page (W151): the web page never edits; editing happens in the Mac app.
  // Zoho's web app host per data centre, for the owner's "Open in WorkDrive". The folder path /folder/<id> is the common WorkDrive link shape but is UNVERIFIED
  // against Zoho's docs, and the hosts other than .com/.eu/.in/.com.au/.jp are the same pattern guessed; an unknown data centre shows no button.
  R.WORKDRIVE_WEB = { us: "workdrive.zoho.com", eu: "workdrive.zoho.eu", in: "workdrive.zoho.in", au: "workdrive.zoho.com.au", jp: "workdrive.zoho.jp", cn: "workdrive.zoho.com.cn", ca: "workdrive.zohocloud.ca", sa: "workdrive.zoho.sa", ae: "workdrive.zoho.ae" };
  R.workdriveFolderUrl = (dc, folderId) => {
    const host = R.WORKDRIVE_WEB[String(dc || "").toLowerCase()], id = String(folderId || "");
    return host && /^[A-Za-z0-9]{6,64}$/.test(id) ? "https://" + host + "/folder/" + id : "";
  };
  // The buttons in the session's action area, in order. s = the session (you.role, cloud, owner); canShare = the server's answer. Room for one more
  // (Upload to YouTube) at the end of `actions`.
  //   share: owner and Can edit (server canShare).  edit ("Edit in Greenroom"): owner and Can edit, once the cloud copy is ready.
  //   workdrive: the owner, and a Can edit person whose WorkDrive is connected (the folder is shared to them), with the folder link; never Can view.
  //   connect: a Can edit person with no WorkDrive connected sees "Connect WorkDrive to edit" instead of edit.
  //   Marked slot: the future "Upload to YouTube" button goes at the end of `actions`, in session.js header().  askEdit: a Can view person is told whom to ask; they get no edit button.
  R.sessionActions = (s, canShare, wdConnected) => {
    const role = s && s.you ? s.you.role : "", owner = role === "owner", editor = owner || role === "editor";
    const ready = !!s && R.isReady(s);
    const actions = [];
    if (canShare) actions.push({ id: "share", label: "Share" });
    // Option C (W156): a Can edit person edits through their own WorkDrive, where the host shares the folder. Not connected yet: connect first.
    const needsWd = !owner && editor && wdConnected === false;
    if (needsWd && ready) actions.push({ id: "connect", label: "Connect WorkDrive to edit", href: "/app/account/#connections" });
    else if (editor && ready) actions.push({ id: "edit", label: "Edit in Greenroom", href: R.openInMacLink(s.id) });
    const wd = (owner || (editor && wdConnected === true)) && ready && s.cloud ? R.workdriveFolderUrl(s.cloud.dc, s.cloud.folderId) : "";
    if (wd) actions.push({ id: "workdrive", label: "Open in WorkDrive", href: wd });
    const askEdit = !editor && ready ? "Ask " + ((s.owner && s.owner.name) || "the host") + " for edit access to edit this in Greenroom." : "";
    return { actions, askEdit };
  };
  // Which device the page is on: "mac" | "ios" | "android" | "windows" | "linux" | "other". An iPad reports a Mac user agent but has touch points.
  R.platformOf = (ua, touchPoints) => {
    const u = String(ua || "");
    if (/iPhone|iPad|iPod/.test(u)) return "ios";
    if (/Android/.test(u)) return "android";
    if (/Macintosh|Mac OS X/.test(u)) return Number(touchPoints) > 1 ? "ios" : "mac";
    if (/Windows/.test(u)) return "windows";
    if (/Linux|X11|CrOS/.test(u)) return "linux";
    return "other";
  };
  // What "Edit in Greenroom" does here: only a Mac tries the app; anywhere else says editing needs a Mac (viewing still works).
  R.editRoute = (platform) => (platform === "mac" ? "try-app" : "needs-mac");
  // After the greenroom:// link was opened: did the app take over? The page loses focus or becomes hidden when it does.
  R.APP_WAIT_MS = 1800;
  R.appTookOver = (seen) => !!seen && (seen.hidden === true || seen.blurred === true);
  // The steps in the "Don't have Greenroom yet?" dialog; email is the signed-in account.
  R.installSteps = (email) => [
    "Install Greenroom and open it.",
    "Sign in with " + (email || "the same account you use here") + ".",
    "This session is waiting under Shared with you. It also opens by itself.",
  ];
  // The Download button: the newest released DMG (same rule as docs/download-link.js); with no answer, the Releases page.
  R.RELEASES_LATEST = "https://github.com/Sibhimanyu/greenroom/releases/latest";
  R.pickDownload = (releases) => {
    for (const r of Array.isArray(releases) ? releases : []) {
      if (!r || r.draft || r.prerelease || !Array.isArray(r.assets)) continue;
      const dmg = r.assets.find((a) => a && /\.dmg$/.test(String(a.name)) && /^https:\/\/github\.com\/Sibhimanyu\/greenroom\/releases\/download\//.test(String(a.browser_download_url)));
      if (dmg) return dmg.browser_download_url;
    }
    return R.RELEASES_LATEST;
  };

  // ---- dates and lengths (local time; the month names are fixed so the words do not depend on the browser's locale)
  const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  const dayStart = (ms) => { const d = new Date(ms); return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime(); };
  const pad2 = (n) => String(n).padStart(2, "0");
  // The one clock format of the web app: the reader's locale ("09:05" or "9:05 AM"). `locale` is for tests.
  R.timeOf = (ms, locale) => new Date(Number(ms)).toLocaleTimeString(locale, { hour: "numeric", minute: "2-digit" });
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

  // ---- Live now (session-ledger.md L11): sessions in progress (the library row is open: no end, not "ended unexpectedly"; the server sets `open`)
  R.isLive = (s) => !!s && s.open === true && !s.endedUnexpectedly;
  // The owner's own live sessions and the live ones the person is on the crew list of; newest first. A person who was only given view or edit access does not get a Live card.
  // LT24: a row the server does not call live: "Not ended" (its host has not been heard since the server started, 10 min grace) or "Ended unexpectedly".
  R.endWord = (s) => (!s ? "" : s.endedUnexpectedly ? "Ended unexpectedly" : s.notEnded ? "Not ended" : "");
  R.liveNow = (list) => (list || []).filter((s) => R.isLive(s) && (s.mine || s.canConsole || s.role === "crew")).sort((a, b) => b.started - a.started);
  // The one button of a Live card: the owner, an invited operator and whoever planned it open the console (the crew page, which asks the server; no code), crew join from the crew page (signed in, by invite; no code).
  // The owner of a session that has no room (a plain recording) has no console to open: no button, the card says it is recording on the Mac.
  R.liveAction = (s) => (!R.isLive(s) ? null : s.canConsole ? { kind: "console", label: "Open console", href: "/cohost/#console=" + encodeURIComponent(s.id) } : s.mine ? null : s.role === "crew" ? { kind: "join", label: "Join as crew", href: "/cohost/" } : null);
  // "Running for 12 min", "Running for 1 h 5 min"; "Just started" under a minute.
  R.liveFor = (s, now) => { const l = R.lengthLabel(s.started, now); return l === "under a minute" || !l ? "Just started" : "Running for " + l; };
  R.liveWhere = (s) => (s.mine ? (s.canConsole ? "" : "Recording on your Mac") : "Run by " + ((s.owner && s.owner.name) || "someone"));

  // ---- the lists
  R.matches = (s, q) => {
    const words = String(q || "").toLowerCase().split(/\s+/).filter(Boolean);
    if (!words.length) return true;
    const hay = [s.title, s.owner && s.owner.name, (s.crew || []).map((c) => c.name).join(" ")].join(" ").toLowerCase();
    return words.every((w) => hay.includes(w));
  };
  // view: "mine" (owned), "shared" (not mine), "all". dir: "new" (default) or "old".
  R.view = (list, { view = "all", q = "", dir = "new", cloud = false } = {}) => {
    // A scheduled session that has not started is in Upcoming, never in a list of sessions that happened.
    const keep = (list || []).filter((s) => s.state !== "scheduled" && (view === "mine" ? s.mine : view === "shared" ? !s.mine : true) && (!cloud || R.isReady(s)) && R.matches(s, q));
    return keep.sort((a, b) => (dir === "old" ? R.when(a) - R.when(b) : R.when(b) - R.when(a)));
  };
  R.counts = (list) => ({ mine: (list || []).filter((s) => s.mine).length, shared: (list || []).filter((s) => !s.mine).length, cloud: (list || []).filter((s) => R.isReady(s)).length });
  // ONE reading of the server's cloud state (package-state.js is the source of truth; the web only draws it).
  // `state`: ready | uploading | canceled | failed | stale | pending. `ready` = a committed copy exists; an update that is
  // uploading, canceled or failed leaves it true (the previous version stays live) and says so in `note`.
  R.cloudState = (s) => {
    const c = s && s.cloud;
    if (!c) return null;
    const state = c.state || (c.ready === false ? "pending" : "ready");
    // D5: a state this page does not know (a newer server) is an error word, never "In the cloud".
    if (!["ready", "uploading", "canceled", "failed", "stale", "pending"].includes(state)) return { state, ready: false, percent: null, label: "Can’t tell the state of this copy", note: "", hint: "Open the Mac app to check it.", tone: "warn" };
    const ready = c.ready !== false && (c.state ? c.ready === true : true);
    const pct = Number.isFinite(Number(c.percent)) && c.percent !== null ? Math.max(0, Math.min(100, Math.floor(Number(c.percent)))) : null;
    const words = state === "uploading" ? (pct === null ? "Uploading" : "Uploading " + pct + "%") : state === "canceled" ? "Upload cancelled" : state === "failed" || state === "stale" ? "Upload didn’t finish" : state === "pending" ? "Waiting for the Mac app to start uploading" : "In the cloud";
    const retry = "Open the Mac app to try again.";
    return {
      state, ready, percent: pct,
      label: ready ? "In the cloud" : words,
      note: ready && state !== "ready" ? (state === "uploading" ? (pct === null ? "Updating" : "Updating " + pct + "%") : state === "canceled" ? "Update cancelled" : "Update didn’t finish") : "",
      hint: state === "ready" ? "" : state === "uploading" ? "The Mac app is uploading this session. Keep it open until it finishes." : state === "pending" ? "The Mac app has not started the upload yet." : retry,
      tone: !ready ? (state === "uploading" ? "busy" : state === "pending" ? "busy" : "warn") : state === "ready" ? "ok" : state === "uploading" ? "ok" : "warn",
    };
  };
  // In the cloud for real (a committed copy exists). Counts and the "In the cloud" filter use this, never the mere presence of a row.
  R.isReady = (s) => { const c = R.cloudState(s); return c ? c.ready : !!(s && s.hasPackage); };
  // The cloud facts of a session (a saved editable copy in the owner's WorkDrive); null when it has none.
  // A session that ended with nothing recorded (the server says `recorded: false`): the lists say so in these words, and it never shows as a cloud copy.
  R.NOT_RECORDED = "Not recorded";
  R.notRecorded = (s) => !!s && s.recorded === false && !R.isLive(s);
  R.cloudInfo = (s) => {
    const c = s && s.cloud;
    if (!c || R.notRecorded(s)) return null;
    const v = Number(c.versions) || 0, st = R.cloudState(s);
    return {
      label: st.label, state: st.state, ready: st.ready, note: st.note, hint: st.hint, tone: st.tone,
      versionsLabel: v > 0 ? R.plural(v, "version") : "",
      sharedLabel: s.mine ? (Number(s.sharedCount) > 0 ? "Shared with " + R.plural(Number(s.sharedCount), "person", "people") : "Not shared") : "",
      storedIn: !st.ready ? "Not in the cloud yet" : s.mine ? "Stored in your WorkDrive" : "Saved in Greenroom",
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
  R.cloudOnly = (s) => !!(s && s.cloud) && !(s.crewCount > 0) && !s.youtubeId && !(s.noteCount > 0) && !(s.questionCount > 0) && !(s.chatCount > 0);
  // The mode of a session (one-truth Phase A): the word on the list and the page. A row from a service that does not say reads by its shape (a room is Stage).
  R.MODE_LABELS = { meeting: "Meeting · Zoom", stage: "Stage", record: "Recording" };
  R.modeLabel = (s) => R.MODE_LABELS[s && s.mode] || "";
  // A chat line of a Meeting (public Zoom chat). In a recording: its place (`take` seconds into take `takeNo`); outside one: the time of day, said plainly.
  R.chatPlace = (c, firstTake) => {
    if (!c || c.take === null || c.take === undefined) return { placed: false, label: R.timeOf(c.at), note: "Not recorded" };
    const first = firstTake === null || firstTake === undefined ? 1 : firstTake;
    return { placed: !c.takeNo || c.takeNo === first, label: R.clock(c.take), note: c.takeNo && c.takeNo !== first ? "Recording " + c.takeNo : "" };
  };
  // ---- takes (live-truth.md D). A session with two or more recordings shows one at a time: a picker, that take's video, that take's items.
  // `d.takes` is [{no, clips, questions, lengthMs|null}]; an item with no takeNo belongs to take 1 (an old session).
  R.takeNos = (d) => (d && Array.isArray(d.takes) ? d.takes.map((t) => Number(t.no)).filter((n) => Number.isInteger(n) && n >= 1) : []);
  R.hasTakes = (d) => R.takeNos(d).length >= 2;
  R.takeLabel = (n) => "Recording " + n;
  R.takeOnMacOnly = (n) => "Recording " + n + " is only on the host’s Mac";
  // The take to show: the asked one when the session has it, else the first.
  R.pickTake = (d, asked) => { const nos = R.takeNos(d), n = Number(asked); return nos.includes(n) ? n : (nos[0] || 1); };
  // Whether the picker applies to the video shown: not for an edit or export (their own map places every item) nor a section clip.
  // A take's own automatic video says which take it is (`takeNo`), so the picker stays for it.
  R.perTake = (d, p) => R.hasTakes(d) && !(p && (p.kind === "section" || ((p.kind === "render" || p.kind === "export") && !p.takeNo)));
  // The preview address for a take (and a source, when one was picked).
  R.previewQuery = (take, source, partId) => {
    if (partId) return "?source=" + encodeURIComponent("section:" + partId);
    const q = [];
    if (source) q.push("source=" + encodeURIComponent(source));
    if (take && (!source || source === "recording")) q.push("take=" + Number(take));
    return q.length ? "?" + q.join("&") : "";
  };
  // The detail cut down to one take: its notes, questions, chat, reaction buckets, sections and clips; times stay on that take's own clock.
  R.forTake = (d, n) => {
    if (!d || !R.hasTakes(d)) return d;
    const mine = (x) => (Number(x && x.takeNo) || 1) === n;
    const rec = d.recording && typeof d.recording === "object" ? d.recording : null;
    const recQ = new Map(((rec && rec.questions) || []).map((q) => [String(q.id), q]));
    const t = (d.takes || []).find((x) => Number(x.no) === n);
    const out = { ...d };
    out.notes = (d.notes || []).filter(mine);
    out.questions = (d.questions || []).filter((q) => { const r = recQ.get(String(q.id)); return (Number(q.takeNo) || (r && Number(r.takeNo)) || 1) === n; });
    out.chat = (d.chat || []).filter(mine);
    out.sections = (d.sections || []).filter(mine);
    out.reactions = d.reactions ? { ...d.reactions, buckets: (d.reactions.buckets || []).filter(mine) } : d.reactions;
    if (rec) {
      out.recording = { ...rec, clips: (rec.clips || []).filter(mine), questions: (rec.questions || []).filter((q) => (Number(q.takeNo) || 1) === n) };
      if (t && Number(t.lengthMs) > 0) out.recording.length = Number(t.lengthMs) / 1000;
    }
    return out;
  };
  // Which video the session page shows (W127): a YouTube id wins; else the cloud copy plays in the page; else nothing yet.
  R.videoSource = (s) => (s && s.youtubeId ? "youtube" : s && s.cloud && R.cloudState(s).ready && s.cloud.ready !== false ? "cloud" : "none");
  // Whether this browser can play a preview ({type: "video/mp4"}): canPlay is the <video>'s own canPlayType; "" means no.
  R.canPlayHere = (type, canPlay) => !!type && typeof canPlay === "function" && canPlay(type) !== "";
  // The preview address lasts an hour; the page asks again once a playback error comes after the last five minutes of it, or after it ran out.
  R.previewStale = (expiresAt, now) => !(Number(expiresAt) > now + 5 * 60000);
  R.UNPLAYABLE = "This recording can’t play in the browser. Open it in the Greenroom app.";
  R.recent = (list, view, n) => R.view(list, { view }).slice(0, n);
  // A line of small facts under a title.
  R.facts = (s, now) => [R.dayLabel(R.when(s), now), R.lengthLabel(s.started, s.ended), s.mine ? "" : "by " + ((s.owner && s.owner.name) || "someone")].filter(Boolean).join(" · ");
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
  R.codeHint = (kind) => (kind === "audience" ? "ask" : kind === "presenter" || kind === "team" ? "present" : "none");   // the old word "team" is still read for one release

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
  // The Share dialog's words (the Mac's share sheet says the same). Access choices, with what each one means.
  R.ACCESS_CHOICES = [
    { value: "view", label: "Can view", hint: "Can watch it." },
    { value: "edit", label: "Can edit", hint: "Can also save new versions from the Mac editor and share it onward." },
  ];
  R.accessLabel = (value) => (value === "edit" ? "Can edit" : "Can view");
  R.SHARE_LINE = "People you add can open it after signing in with that email.";
  R.shareButtonLabel = (n) => (Number(n) > 1 ? "Share with " + Number(n) + " people" : "Share");
  R.shareButtonEnabled = (n) => Number(n) > 0;
  // The address of a session page; it opens only for people it is shared with.
  R.sessionLink = (origin, id) => String(origin || "").replace(/\/+$/, "") + "/app/session/?id=" + encodeURIComponent(String(id));
  // A name for someone known only by email: "abhinaya.k@x.org" -> "Abhinaya K".
  R.nameFromEmail = (email) => String(email || "").split("@")[0].split(/[._\-+]+/).filter(Boolean).map((w) => w[0].toUpperCase() + w.slice(1)).join(" ") || String(email || "");
  // What the server said about one invite email ({email, mail, via?}) -> the line under the person: {text, tone: ok | warn | bad, action: null | copy | retry}.
  R.deliveryLine = (d, mailState) => {
    const m = d && d.mail;
    if (m === "sent") return { text: "Invite emailed from your Zoho Mail", tone: "ok", action: null };
    // Once the sender has allowed Zoho Mail, an invite that left from the Greenroom address (or did not leave) can go again from their own.
    const again = mailState === "on" ? "resend" : null;
    if (m === "sent_fallback") return { text: "Invite emailed" + (d.via ? " from " + d.via : ""), tone: "ok", action: again };
    if (m === "failed") return { text: "Email failed. Try again.", tone: "bad", action: "retry" };
    return { text: "Email not set up. Copy the link and send it.", tone: "warn", action: again || "copy" };
  };
  // "Invited 20 Dec" (with the year when it is not this one); "" when the row has no date.
  R.invitedLine = (ms, now) => {
    if (!(Number(ms) > 0)) return "";
    const d = new Date(Number(ms)), n = new Date(now === undefined ? Date.now() : now);
    return "Invited " + d.getDate() + " " + ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][d.getMonth()] + (d.getFullYear() === n.getFullYear() ? "" : " " + d.getFullYear());
  };
  // The toast after Share: who was told, and who needs a hand. `results` = [{email, delivery?, error?}].
  R.shareToast = (results) => {
    const done = results.filter((r) => !r.error), bad = results.filter((r) => r.error);
    if (!done.length) return { text: (bad[0] && bad[0].error) || "Couldn’t share. Try again.", bad: true };
    const told = done.filter((r) => r.delivery && (r.delivery.mail === "sent" || r.delivery.mail === "sent_fallback")).length;
    const head = "Shared with " + R.plural(done.length, "person", "people");
    if (bad.length) return { text: head + ". " + bad.length + " could not be added.", bad: true };
    if (told === done.length) return { text: head + ". Invitation emailed.", bad: false };
    return { text: head + ". " + (told ? told + " emailed, " : "") + (done.length - told) + " need" + (done.length - told === 1 ? "s" : "") + " the link sent by hand.", bad: false };
  };

  // ---- the session page
  // Notes and questions as one list in time order. `seek` is the second of the video a click jumps to (a note's take second; a question's
  // place from the recording facts, T3); null when there is no reliable video time. `end` is where a section ends (null for a point).
  R.timeline = (d, opts) => {
    const m = R.buildModel(d || {}, opts || {});
    const by = new Map(m.items.map((x) => [x.ref, x]));
    const notes = ((d && d.notes) || []).map((n) => { const x = by.get("note:" + n.id); return { kind: "note", id: n.id, ref: "note:" + n.id, at: n.at, text: n.text, who: n.by || "", role: n.role || "", seek: x && x.start !== null ? x.start : null, end: x ? x.end : null, why: x ? x.why : "", cut: !!(x && x.cut), faded: !!(x && x.faded), reactions: n.reactions || {} }; });
    const qs = ((d && d.questions) || []).map((q) => { const x = by.get("question:" + q.id); return { kind: "question", id: q.id, ref: "question:" + q.id, at: q.at, text: q.text, who: q.name || (q.team ? "" : "Audience"), role: "", seek: x && x.start !== null ? x.start : null, end: x ? x.end : null, why: x ? x.why : "", cut: !!(x && x.cut), faded: !!(x && x.faded), votes: q.votes || 0, answered: q.status === "answered" }; });
    const rec = d && d.recording;
    const cl = m.items.filter((x) => x.kind === "clip").map((x) => ({ kind: "clip", id: x.id, ref: x.ref, at: x.at || (rec && rec.startedAt ? rec.startedAt + x.start * 1000 : 0) || (x.start || 0), text: x.label, who: "", role: "", seek: x.start, end: x.end, why: x.why, cut: !!x.cut, faded: !!x.faded }));
    return notes.concat(qs, cl).sort((a, b) => a.at - b.at);
  };

  // The list beside the video: rows with a place run in the video's order. A row without one (time of day only) goes after the last placed row that had happened by then.
  R.listOrder = (rows) => {
    const has = (x) => x.seek !== null && x.seek !== undefined;
    const placed = rows.filter(has).sort((a, b) => a.seek - b.seek || a.at - b.at), rest = rows.filter((x) => !has(x)).sort((a, b) => a.at - b.at);
    const spot = (u) => placed.reduce((n, p, i) => (p.at <= u.at ? i + 1 : n), 0), out = [];
    for (let i = 0; i <= placed.length; i++) { out.push(...rest.filter((u) => spot(u) === i)); if (i < placed.length) out.push(placed[i]); }
    return out;
  };
  // The row the video is at: the latest one begun. Among rows that begin together, the picked one. A player lands a little before where it was sent, hence the slack.
  R.nowRow = (items, t, picked) => {
    let hit = null;
    for (const x of items) if (x.seek <= t + 0.3 && (!hit || x.seek > hit.seek || (x.seek === hit.seek && picked && x.ref === picked))) hit = x;
    return hit;
  };

  // ---- the timeline under the video (docs/specs/session-timeline.md)
  // Where a wall-clock moment falls in the video, in seconds: needs where the recording began and the pauses (an array, empty when it never paused).
  // Null when either is unknown, when the moment was inside a pause, before the start, or after the end: never a guess.
  R.wallToVideo = (at, rec) => {
    const a = Number(at);
    if (!rec || !(Number(rec.startedAt) > 0) || !Array.isArray(rec.pauses) || !(a >= rec.startedAt)) return null;
    let paused = 0;
    for (const p of rec.pauses) { if (a >= p[1]) paused += p[1] - p[0]; else if (a > p[0]) return null; }
    const t = (a - rec.startedAt - paused) / 1000;
    return rec.length > 0 && t > rec.length + 1 ? null : Math.round(t * 1000) / 1000;
  };
  R.snip = (text, n = 48) => { const t = String(text || "").replace(/\s+/g, " ").trim(); return t.length > n ? t.slice(0, n - 1).trimEnd() + "…" : t; };
  R.LANES = [{ id: "sections", label: "Sections" }, { id: "clips", label: "Clips" }, { id: "questions", label: "Questions" }, { id: "notes", label: "Feedback" }, { id: "reactions", label: "Reactions" }];
  const num = (v) => (typeof v === "number" && Number.isFinite(v) && v >= 0 ? v : null);


  // ---- time maps (docs/specs/time-maps.md TM13 to TM20). Items keep their take time (take number + seconds on that take's clock); a video
  // carries a map from the take clock to its own. Placing an item is a lookup in the map of the video shown, never a guess.
  //   map: {v:1, length, segs:[{takeNo, src:[ms,ms], out, rate} | {media, out, len}]}   (out in seconds of the video)
  const isMap = (m) => !!m && typeof m === "object" && m.v === 1 && Array.isArray(m.segs) && m.segs.length > 0;
  R.isTimeMap = isMap;
  const takeSegs = (map, takeNo) => map.segs.filter((g) => g.media === undefined && Number(g.takeNo) === Number(takeNo)).slice().sort((a, b) => a.out - b.out);
  const toOut = (g, ms) => g.out + (ms - g.src[0]) / 1000 / (g.rate || 1);
  // The video second of `ms` on take `takeNo`'s clock; null when that moment is not in this video (cut, or another take).
  R.takeToOut = (map, takeNo, ms) => {
    if (!isMap(map) || !(Number(ms) >= 0)) return null;
    const segs = takeSegs(map, takeNo);
    const g = segs.find((x) => ms >= x.src[0] && ms < x.src[1]) || segs.find((x) => ms === x.src[1]);
    return g ? toOut(g, ms) : null;
  };
  // The other way: {takeNo, ms} of a video second; null inside inserted media, in a gap, or past the end.
  R.outToTake = (map, sec) => {
    if (!isMap(map) || !(Number(sec) >= 0)) return null;
    const t = Number(sec);
    const g = map.segs.find((x) => { const e = x.media !== undefined ? x.out + x.len : x.out + (x.src[1] - x.src[0]) / 1000 / (x.rate || 1); return t >= x.out && t < e; });
    if (!g || g.media !== undefined) return null;
    return { takeNo: Number(g.takeNo), ms: Math.round(g.src[0] + (t - g.out) * (g.rate || 1) * 1000) };
  };
  // A range of a take (seconds on its clock; `e` null for a pin) as the pieces of it that this video keeps: [{start, end|null}] in video seconds.
  // A cut in the middle splits the range; a range that is wholly cut gives [].
  R.mapSpan = (map, takeNo, s, e) => {
    if (e === null || e === undefined) { const t = R.takeToOut(map, takeNo, s * 1000); return t === null ? [] : [{ start: t, end: null }]; }
    const out = [];
    for (const g of takeSegs(map, takeNo)) {
      const lo = Math.max(s * 1000, g.src[0]), hi = Math.min(e * 1000, g.src[1]);
      if (hi - lo < 1) continue;
      const a = toOut(g, lo), b = toOut(g, hi), last = out[out.length - 1];
      if (last && Math.abs(last.end - a) < 1e-6) last.end = b; else out.push({ start: a, end: b });
    }
    return out;
  };
  // Reaction buckets ({take, takeNo?, n}) through a map: a bucket in a cut stretch loses its place.
  R.mapBuckets = (buckets, map) => (!isMap(map) ? buckets : (buckets || []).map((b) => { if (b.take === null || b.take === undefined || !(Number(b.take) >= 0)) return b; const t = R.takeToOut(map, b.takeNo || 1, Number(b.take) * 1000); return { ...b, take: t }; }));
  R.UNKNOWN_MAP = "This version was edited before Greenroom kept edit maps; times may be off.";
  R.CUT_WORD = "Cut from this version.";
  // Which map to place items with, for the video shown. `p`: the preview answer ({kind, source, timeMap}) or null (YouTube, nothing yet);
  // `real`: the video's length once known (0 before); `recLength`: the recording's length in seconds (0 unknown).
  // -> {map|null, mode}: "map" (the video's own), "identity" (the recording, or an uncut copy of it), "unknown" (an old edit with no map: items shown faded).
  R.resolveMap = (p, real, recLength) => {
    if (p && isMap(p.timeMap)) return { map: p.timeMap, mode: "map" };
    if (!p || p.kind === "recording" || p.kind === "section") return { map: null, mode: "identity" };
    if (!(real > 0)) return { map: null, mode: "identity" };   // the length is not known yet: look again when it is
    if (recLength > 0 && Math.abs(real - recLength) <= 0.5) return { map: null, mode: "identity" };
    return { map: null, mode: "unknown" };
  };
  // The map of a section's clip, with time 0 at the section's start (the clip's own lead is the player's business, `partSpan`).
  R.sectionMap = (startMs, endMs, takeNo) => ({ v: 1, length: Math.max(0, (endMs - startMs) / 1000), segs: [{ takeNo: Number(takeNo) || 1, src: [startMs, endMs], out: 0, rate: 1 }] });

  // Every clip, question and note of a session as items placed (or not) on the video's clock.
  //   items: [{ref, kind: clip|question|note, id, label, text, who, at, start, end, marks: [{start, end|null, part}], placed, why}]
  //   `start`/`end` are the item's whole extent (a question: its first mark to its last); `marks` are what the timeline draws:
  //   a clip is one range; a question is a pin where it was asked and a range for each time it was on screen; a note is a pin, or a range when it has an end.
  //   `duration` is the real video's length when `opts.duration` is given (marks past it are unplaced), else the recording's, else the last thing placed.
  R.buildModel = (d, opts = {}) => {
    const rec = d && d.recording && typeof d.recording === "object" ? d.recording : null;
    const map = isMap(opts.map) ? opts.map : null;   // the time map of the video shown; none = the recording's own clock
    const real = Number(opts.duration) > 0 ? Number(opts.duration) : 0;
    const len = real || (map && Number(map.length) > 0 ? Number(map.length) : 0) || (rec && Number(rec.length) > 0 ? Number(rec.length) : 0);
    const recLen = rec && Number(rec.length) > 0 ? Number(rec.length) : Infinity;   // the take's own length, for a range that was still open
    const fits = (t) => !real || t <= real + 1;
    // Where a stretch of a take falls in the video: {marks: [{start, end|null}], cut} (cut: it is in this recording but the video does not keep it).
    const place = (takeNo, s, e) => {
      const pieces = map ? R.mapSpan(map, takeNo, s, e) : [{ start: s, end: e }];
      const marks = pieces.filter((m) => fits(m.start)).map((m) => ({ start: m.start, end: m.end === null ? null : Math.min(m.end, real || m.end) }));
      return { marks, cut: !!map && pieces.length === 0 };
    };
    const cutWhy = () => R.CUT_WORD;
    const items = [];
    const clips = (rec && Array.isArray(rec.clips) ? rec.clips : []).filter((c) => num(c.start) !== null && num(c.end) !== null && c.end > c.start).slice().sort((a, b) => a.start - b.start);
    clips.forEach((c, i) => {
      const pl = place(Number(c.takeNo) || 1, c.start, c.end);
      const ok = pl.marks.length > 0;
      items.push({ ref: "clip:" + c.id, kind: "clip", id: c.id, label: "Clip " + (i + 1), text: "Clip " + (i + 1), who: "", at: Number(c.at) || 0, start: ok ? pl.marks[0].start : null, end: ok ? pl.marks[pl.marks.length - 1].end : null,
        marks: pl.marks.map((m) => ({ ...m, part: "range" })), placed: ok, cut: pl.cut, why: ok ? "" : pl.cut ? cutWhy() : "This clip is past the end of the video." });
    });
    const recQ = new Map((rec && Array.isArray(rec.questions) ? rec.questions : []).map((q) => [String(q.id), q]));
    const qEnd = (ms) => { if (!ms.length) return null; const e = Math.max(...ms.map((m) => (m.end === null ? m.start : m.end))); return e > ms[0].start ? e : null; };
    for (const q of (d && d.questions) || []) {
      const r = recQ.get(String(q.id));
      const marks = [];
      let takeNo = Number(r && r.takeNo) || 1;
      let asked = r && num(r.asked) !== null ? r.asked : null;
      if (!r && num(q.take) !== null) { asked = q.take; takeNo = Number(q.takeNo) || 1; }   // the server's own stamp (live-truth.md C)
      else if (!r) asked = R.wallToVideo(q.at, rec);   // the Mac's own facts win; the wall clock is only for a question it did not log
      let cut = false;
      if (asked !== null) { const pl = place(takeNo, asked, null); cut = cut || pl.cut; for (const m of pl.marks) marks.push({ start: m.start, end: null, part: "ask" }); }
      for (const sh of (r && r.shows) || []) {
        if (num(sh[0]) === null) continue;
        const e = num(sh[1]) !== null ? sh[1] : (map ? (num(r.answered) !== null ? r.answered : recLen) : (len || (num(r.answered) !== null ? r.answered : sh[0])));
        const pl = place(takeNo, sh[0], Math.max(e, sh[0]));
        cut = cut || pl.cut;
        for (const m of pl.marks) marks.push({ start: m.start, end: m.end === null ? m.start : m.end, part: "show" });
      }
      marks.sort((a, b) => a.start - b.start);
      const why = marks.length ? "" : cut ? cutWhy() : !rec ? "This session was saved without the recording’s timing." : asked === null && r && r.asked === null ? "Asked before the recording began." : "Asked outside the recording.";
      items.push({ ref: "question:" + q.id, kind: "question", id: q.id, label: "Question", text: q.text, who: q.name || (q.team ? "" : "Audience"), at: q.at, votes: q.votes || 0, answered: q.status === "answered",
        start: marks.length ? marks[0].start : null, end: qEnd(marks), marks, placed: marks.length > 0, cut: !marks.length && cut, why });
    }
    for (const n of (d && d.notes) || []) {
      const t0 = num(n.take) !== null ? n.take : null;   // a note with no take was written when nothing was recording: never mapped from the wall clock
      const takeNo = Number(n.takeNo) || 1;
      const hasEnd = t0 !== null && num(n.takeEnd) !== null && n.takeEnd > t0;
      const pl = t0 !== null ? place(takeNo, t0, hasEnd ? n.takeEnd : null) : { marks: [], cut: false };
      const ok = pl.marks.length > 0;
      const e = ok && hasEnd ? pl.marks[pl.marks.length - 1].end : null;
      items.push({ ref: "note:" + n.id, kind: "note", id: n.id, label: "Feedback", text: n.text, who: n.by || "", role: n.role || "", at: n.at, reactions: n.reactions || {}, start: ok ? pl.marks[0].start : null, end: e,
        marks: pl.marks.map((m) => ({ start: m.start, end: m.end, part: m.end === null ? "point" : "range" })), placed: ok, cut: pl.cut,
        why: ok ? "" : t0 === null ? "Written when nothing was recording." : pl.cut ? cutWhy() : "This feedback is past the end of the video." });
    }
    // Sections (docs/specs/sections.md SC1): ranges of the take on their own lane. They are not part of `relations` (a section would hold everything).
    R.sectionList(d).forEach((x, i) => {
      const s0 = x.startMs / 1000, open = x.endMs === null, e0 = open ? null : x.endMs / 1000;
      let marks;
      if (map) marks = place(x.takeNo, s0, open ? recLen : e0 > s0 ? e0 : null).marks;
      else { if (!fits(s0)) return; const end = Math.min(open ? (real || len || s0) : e0, real || Infinity); marks = [{ start: s0, end: end > s0 ? end : null }]; }
      if (!marks.length) return;
      const e = marks[marks.length - 1].end;
      items.push({ ref: "section:" + x.id, kind: "section", id: x.id, label: x.name, text: x.name, who: x.assignee ? x.assignee.name || x.assignee.email || "" : "", at: 0, start: marks[0].start, end: e, tone: i % 2,
        assignee: x.assignee, source: x.source, slot: x.slot, takeNo: x.takeNo, clip: x.clip, marks: marks.map((m) => ({ ...m, part: m.end === null ? "point" : "range" })), placed: true, why: "" });
    });
    items.sort((a, b) => (a.start === null) - (b.start === null) || (a.start || 0) - (b.start || 0) || a.at - b.at);
    if (opts.unknown) for (const x of items) x.faded = true;   // an old edit with no map: shown, but not to be trusted (TM18)
    const maxEnd = Math.max(0, ...items.flatMap((x) => x.marks.map((m) => (m.end === null ? m.start : m.end))));
    const fallback = d && d.session && d.session.ended > d.session.started ? (d.session.ended - d.session.started) / 1000 : 0;
    const duration = Math.max(1, real || len || (maxEnd > 0 ? Math.ceil(maxEnd + Math.max(10, maxEnd * 0.05)) : fallback) || 60);
    const unplaced = items.filter((x) => !x.placed).sort((a, b) => a.at - b.at);
    return { duration, real: real > 0, items, placed: items.filter((x) => x.placed), unplaced, relations: R.relations(items.filter((x) => x.kind !== "section")),
      mapped: !!map, warning: opts.unknown ? R.UNKNOWN_MAP : "", cutCount: unplaced.filter((x) => x.cut).length };
  };

  // How the placed items sit against each other, by ref: {in: [refs of ranges holding it], has: [refs it holds], overlaps: [refs partly over it]}.
  // A range holds a pin when the pin is inside it, and another range when that one lies wholly inside it. A clip, a time a question was on screen
  // and a note with an end are the ranges; any of an item's marks counts. Two ranges that only partly cover each other "overlap".
  R.relations = (items) => {
    const rel = new Map();
    const get = (ref) => { if (!rel.has(ref)) rel.set(ref, { in: [], has: [], overlaps: [] }); return rel.get(ref); };
    const add = (list, ref) => { if (!list.includes(ref)) list.push(ref); };
    const placed = (items || []).filter((x) => x.placed);
    for (const x of placed) get(x.ref);
    for (const c of placed) {
      for (const cm of c.marks) {
        if (cm.end === null || cm.part === "ask") continue;
        for (const x of placed) {
          if (x.ref === c.ref) continue;
          for (const m of x.marks) {
            const e = m.end === null ? m.start : m.end;
            if (m.start >= cm.start && e <= cm.end) { add(get(x.ref).in, c.ref); add(get(c.ref).has, x.ref); }
            else if (m.end !== null && m.start < cm.end && e > cm.start && !(cm.start >= m.start && cm.end <= e)) { add(get(x.ref).overlaps, c.ref); add(get(c.ref).overlaps, x.ref); }
          }
        }
      }
    }
    return rel;
  };
  // Words for the chips of one item: "In clip 2", "While “Will it…” was on screen", "During note “Demo”"; and what a range holds ("2 questions, 1 note").
  R.relationChips = (ref, rel, byRef) => {
    const r = rel && rel.get(ref); if (!r) return { in: [], has: [], overlaps: [] };
    const name = (x) => (x.kind === "clip" ? x.label.toLowerCase() : x.kind === "question" ? "question “" + R.snip(x.text, 28) + "”" : "feedback “" + R.snip(x.text, 28) + "”");
    const inWord = (x) => (x.kind === "clip" ? "In " + x.label.toLowerCase() : x.kind === "question" ? "While “" + R.snip(x.text, 28) + "” was on screen" : "During feedback “" + R.snip(x.text, 28) + "”");
    const pick = (refs) => refs.map((k) => byRef.get(k)).filter(Boolean);
    const has = pick(r.has), counts = { clip: 0, question: 0, note: 0 };
    for (const x of has) counts[x.kind]++;
    const hasText = [counts.clip ? R.plural(counts.clip, "clip") : "", counts.question ? R.plural(counts.question, "question") : "", counts.note ? R.plural(counts.note, "piece of feedback", "pieces of feedback") : ""].filter(Boolean).join(", ");
    return { in: pick(r.in).map((x) => ({ ref: x.ref, text: inWord(x) })), has: has.length ? [{ ref: has[0].ref, text: "Holds " + hasText, refs: has.map((x) => x.ref) }] : [], overlaps: pick(r.overlaps).map((x) => ({ ref: x.ref, text: "Overlaps " + name(x) })) };
  };
  // Stack the marks of one lane into rows so none hides another: each mark takes the first row whose last mark has ended. A pin is `minSpan` seconds wide
  // for this purpose (the width of a pin at the current zoom). Returns {rows: n, at: Map(key -> row)}; the key is `ref|start`.
  R.packRows = (marks, minSpan = 0) => {
    const ends = [], at = new Map();
    for (const m of marks.slice().sort((a, b) => a.start - b.start || (b.end === null ? 0 : b.end) - (a.end === null ? 0 : a.end))) {
      const e = Math.max(m.end === null ? m.start : m.end, m.start + (m.end === null ? minSpan : 0));
      let r = ends.findIndex((x) => x <= m.start);
      if (r < 0) { r = ends.length; ends.push(0); }
      ends[r] = e; at.set(m.ref + "|" + m.start, r);
    }
    return { rows: Math.max(1, ends.length), at };
  };
  // The marks of the visible lanes, as the timeline draws them: [{ref, kind, lane, start, end|null, part, text}].
  R.LANE_OF = { section: "sections", clip: "clips", question: "questions", note: "notes" };
  R.laneMarks = (model, hidden = []) => model.placed.filter((x) => !hidden.includes(R.LANE_OF[x.kind] || "notes"))
    .flatMap((x) => x.marks.map((m) => ({ ref: x.ref, kind: x.kind, lane: R.LANE_OF[x.kind] || "notes", start: m.start, end: m.end, part: m.part, text: x.kind === "clip" ? x.label : x.text, tone: x.tone, faded: !!x.faded })));
  // Reaction heat from the buckets that know their take second: bins over the duration. Buckets with no take are counted apart (they cannot be placed).
  R.heat = (buckets, duration, bins = 60) => {
    const len = Math.max(1, Number(duration) || 1), n = Math.max(1, Math.min(bins, Math.ceil(len)));
    const cells = new Array(n).fill(0); let unplaced = 0;
    for (const b of buckets || []) {
      const c = Number(b.n) || 0;
      if (b.take === null || b.take === undefined || !(Number(b.take) >= 0) || Number(b.take) > len) { unplaced += c; continue; }
      cells[Math.min(n - 1, Math.floor(Number(b.take) / len * n))] += c;
    }
    const top = Math.max(0, ...cells);
    return { bins: cells.map((v, i) => ({ start: i * len / n, end: (i + 1) * len / n, n: v, h: top ? v / top : 0 })), unplaced, top };
  };
  // The next or previous mark start from `t` (step 0.5 s so the one you stand on is skipped); null at the ends.
  R.stepTo = (starts, t, dir) => {
    const list = Array.from(new Set(starts)).sort((a, b) => a - b);
    if (dir > 0) { const x = list.find((s) => s > t + 0.5); return x === undefined ? null : x; }
    const back = list.filter((s) => s < t - 0.5); return back.length ? back[back.length - 1] : null;
  };
  // The refs of ranges the playhead is inside (what is "now" on the timeline).
  R.activeAt = (model, t) => model.placed.filter((x) => x.marks.some((m) => m.end !== null && t >= m.start && t <= m.end)).map((x) => x.ref);
  // The view of the ruler: {start, end} in seconds. zoom keeps `center` where it was on screen; fit is the whole video.
  R.MIN_VIEW = 10;
  R.fitView = (duration) => ({ start: 0, end: Math.max(1, duration) });
  R.zoomView = (view, duration, factor, center) => {
    const span = view.end - view.start, min = Math.min(R.MIN_VIEW, duration);
    const next = Math.min(duration, Math.max(min, span / factor));
    const frac = span > 0 ? (center - view.start) / span : 0.5;
    let start = center - frac * next;
    start = Math.max(0, Math.min(duration - next, start));
    return { start, end: start + next };
  };
  R.panView = (view, duration, delta) => { const span = view.end - view.start; const start = Math.max(0, Math.min(duration - span, view.start + delta)); return { start, end: start + span }; };
  // Keep a time on screen: pan the view the least that shows `t`.
  R.revealIn = (view, duration, t) => (t >= view.start && t <= view.end ? view : R.panView(view, duration, t < view.start ? t - view.start - (view.end - view.start) * 0.1 : t - view.end + (view.end - view.start) * 0.1));
  R.timeAt = (frac, view) => view.start + Math.max(0, Math.min(1, frac)) * (view.end - view.start);
  R.fracOf = (t, view) => (t - view.start) / (view.end - view.start);
  // Ruler ticks: a round step so there are at most about `max` of them; label "m:ss" or "h:mm:ss".
  R.rulerTicks = (view, max = 8) => {
    const span = view.end - view.start, steps = [1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200];
    const step = steps.find((x) => span / x <= max) || 7200;
    const out = [];
    for (let t = Math.ceil(view.start / step) * step; t <= view.end + 1e-9; t += step) out.push({ t, label: R.clock(t) });
    return { step, ticks: out };
  };
  // What a selected range plays: from its start to its end, then stops. Null for a pin.
  R.sectionOf = (item) => (item && item.placed && item.end !== null && item.end > item.start ? { start: item.start, end: item.end } : null);
  // The words for a mark's time: "1:05" or "1:05 to 2:10".
  R.spanLabel = (start, end) => (end === null || end === undefined ? R.clock(start) : R.clock(start) + " to " + R.clock(end));


  // ---- Sections (docs/specs/sections.md SC1 to SC24). The server resolves the spans; this page only shapes, clips and words them.
  // d.sections: [{id, name, takeNo, startMs, endMs|null, assignee?: {email, name}, source: "auto"|"manual", slot?}] (a scoped reader gets only theirs).
  // d.scope: {mode: "whole"} (no limit) or {mode: "sections", video: "part"|"whole", sections: [ids]} (a scoped reader). No d.scope means the whole session (SC22).
  // Each section may carry clip: {state: "none"|"uploading"|"ready", percent?, stale?} (percent and stale for the owner and Can edit only).
  const msOf = (v) => (typeof v === "number" && Number.isFinite(v) && v >= 0 ? Math.round(v) : null);
  R.sectionList = (d) => ((d && Array.isArray(d.sections) ? d.sections : []).map((x) => ({
    id: String((x && x.id) || ""), name: String((x && x.name) || "").trim() || "Section", takeNo: Number(x && x.takeNo) || 1, startMs: msOf(x && x.startMs), endMs: msOf(x && x.endMs),
    assignee: x && x.assignee && (x.assignee.email || x.assignee.name) ? { email: x.assignee.email || "", name: x.assignee.name || "" } : null, source: x && x.source === "manual" ? "manual" : "auto", slot: x && x.slot ? x.slot : null,
    clip: x && x.clip && typeof x.clip === "object" ? { state: x.clip.state || "none", percent: Number(x.clip.percent) || 0, stale: !!x.clip.stale } : null,
  })).filter((x) => x.id && x.startMs !== null).sort((a, b) => a.takeNo - b.takeNo || a.startMs - b.startMs));
  // The viewer's limit: null for the owner, crew and Can edit people (and every old session); else {mode, ids}.
  R.viewerScope = (d) => {
    const sc = d && d.scope; if (!sc || typeof sc !== "object") return null;
    const ids = (Array.isArray(sc.sections) ? sc.sections : []).map((x) => String(x && typeof x === "object" ? x.id : x)).filter(Boolean);
    if (sc.mode === "whole" || (sc.mode !== "sections" && !ids.length)) return null;   // {mode:"whole"}: not limited
    return { mode: sc.video === "whole" ? "whole" : "part", ids };
  };
  R.isPart = (d) => { const v = R.viewerScope(d); return !!v && v.mode === "part"; };
  // The sections a part-mode viewer can pick between: their own, in time order.
  R.partChoices = (d) => { const v = R.viewerScope(d); const all = R.sectionList(d); return v && v.ids.length ? all.filter((x) => v.ids.includes(x.id)) : all; };
  // The start and end (ms) of a section as the clip serves it: the clip's own answer when it has one, else the section as listed.
  R.partSpan = (section, preview) => {
    const startMs = preview && msOf(preview.startMs) !== null ? preview.startMs : section.startMs;
    const endMs = preview && msOf(preview.endMs) !== null ? preview.endMs : section.endMs;
    const seg0 = preview && isMap(preview.timeMap) && preview.timeMap.segs[0] && preview.timeMap.segs[0].src ? preview.timeMap.segs[0].src[0] : null;   // the clip's own map says where the file begins
    const clipStartMs = preview && msOf(preview.clipStartMs) !== null ? preview.clipStartMs : msOf(seg0) !== null ? seg0 : startMs;
    return { startMs, endMs, clipStartMs, lead: Math.max(0, (startMs - clipStartMs) / 1000), len: endMs !== null && endMs > startMs ? (endMs - startMs) / 1000 : 0 };
  };
  // The preview answer for a part viewer: ready | pending (404 clip_pending) | denied (403) | failed.
  R.partState = (status, body) => (status === 200 && body && body.url ? "ready" : status === 404 && body && body.code === "clip_pending" ? "pending" : status === 403 ? "denied" : "failed");
  // "Asha’s part is being prepared" (the assignee's first name), else the section's own name: "Opening is being prepared".
  R.partPending = (section) => { const who = section && section.assignee && (section.assignee.name || section.assignee.email || "").split(/[\s@]/)[0]; return who ? who + "’s part is being prepared" : section && section.name ? section.name + " is being prepared" : "This part is being prepared"; };
  R.PART_POLL_MS = 20000;
  // The model of one section as its clip plays it: time 0 is the section's start (the clip may begin a little earlier, `lead`). Marks outside the section drop, the rest
  // shift by -startMs, the duration is the section's length. `scope` (optional {ids}) hides other sections' own blocks.
  R.clipModel = (d, scope, clip) => {
    const len = Math.max(1, (clip.endMs - clip.startMs) / 1000), ids = scope && Array.isArray(scope.ids) && scope.ids.length ? scope.ids : null;
    // The same path as any video: the section's clip is a one-segment time map (time 0 = the section's start), so items outside it drop.
    const m = R.buildModel(d, { map: R.sectionMap(clip.startMs, clip.endMs, clip.takeNo), duration: len });
    const only = m.items.filter((x) => x.placed && (x.kind !== "section" || ((!ids || ids.includes(x.id)) && x.id === (clip.id || x.id))));
    return { duration: len, real: true, items: only, placed: only, unplaced: [], relations: R.relations(only.filter((x) => x.kind !== "section")), mapped: true, warning: "", cutCount: 0, part: { lead: clip.lead || 0, startMs: clip.startMs, endMs: clip.endMs } };
  };
  R.clipBuckets = (buckets, clip) => {
    const s = clip.startMs / 1000, e = clip.endMs / 1000;
    return (buckets || []).filter((b) => b.take !== null && b.take !== undefined && Number(b.take) >= s && Number(b.take) < e).map((b) => ({ ...b, take: Number(b.take) - s }));
  };
  // Playback inside a section: a time on the section's clock -> the file's time, kept inside the section; the end stops it.
  R.partSeek = (sec, span) => Math.max(0, Math.min(span.len, Number(sec) || 0)) + span.lead;
  R.partNow = (fileTime, span) => Number(fileTime) - span.lead;
  R.partAtEnd = (fileTime, span) => span.len > 0 && R.partNow(fileTime, span) >= span.len - 0.05;
  R.partBefore = (fileTime, span) => R.partNow(fileTime, span) < -0.05;
  // A list item of a part viewer: only those inside the picked section show, and their times are the section's.
  R.inPart = (takeSec, span) => takeSec !== null && takeSec !== undefined && takeSec * 1000 >= span.startMs && takeSec * 1000 < span.endMs;

  // Who may edit sections on the page (SC10): the owner and Can edit people; they add, rename, move an edge, assign and remove. Sharing a section follows the share rule.
  R.sectionEditPlan = (role, canShare) => {
    const edit = role === "owner" || role === "editor";
    return { canEdit: edit, canAdd: edit, canRename: edit, canMove: edit, canAssign: edit, canRemove: edit, canShare: edit && !!canShare };
  };
  R.MIN_SECTION_MS = 1000;
  // Where a section sits among its take's others: {prev, next} by start.
  const around = (list, id) => { const mine = list.find((x) => x.id === id); if (!mine) return null; const same = list.filter((x) => x.takeNo === mine.takeNo).sort((a, b) => a.startMs - b.startMs); const i = same.findIndex((x) => x.id === id); return { mine, prev: same[i - 1] || null, next: same[i + 1] || null }; };
  // The call a drag of one edge makes (seconds on the take's clock). The start moves its own start; the end moves its own end, but a shared edge (the next section starts where
  // this one ends) is the LATER section's start (SC10). Null when it would not change or would squeeze a section below one second.
  R.sectionMoveCall = (list, id, edge, sec, limitMs) => {
    const a = around(list, id); if (!a) return null;
    const ms = Math.round(Number(sec) * 1000); if (!Number.isFinite(ms)) return null;
    const endOf = (x, nxt) => (x.endMs !== null ? x.endMs : nxt ? nxt.startMs : limitMs || null);
    if (edge === "start") {
      const lo = a.prev ? a.prev.startMs + R.MIN_SECTION_MS : 0, end = endOf(a.mine, a.next), hi = end !== null ? end - R.MIN_SECTION_MS : Infinity;
      const v = Math.max(lo, Math.min(hi, ms));
      return v === a.mine.startMs ? null : { action: "move", id, startMs: v };
    }
    const shared = a.next && (a.mine.endMs === null || a.mine.endMs >= a.next.startMs);
    if (shared) {
      const lo = a.mine.startMs + R.MIN_SECTION_MS, nn = a.next, nEnd = endOf(nn, list.filter((x) => x.takeNo === nn.takeNo && x.startMs > nn.startMs).sort((p, q) => p.startMs - q.startMs)[0] || null), hi = nEnd !== null ? nEnd - R.MIN_SECTION_MS : Infinity;
      const v = Math.max(lo, Math.min(hi, ms));
      return v === nn.startMs ? null : { action: "move", id: nn.id, startMs: v };
    }
    const lo = a.mine.startMs + R.MIN_SECTION_MS, hi = a.next ? a.next.startMs : limitMs || Infinity, v = Math.max(lo, Math.min(hi, ms));
    return v === a.mine.endMs ? null : { action: "move", id, endMs: v };
  };
  // "New section at the playhead": the body to send, named "Section N" when no name is typed.
  R.sectionAddCall = (list, sec, name, takeNo) => ({ action: "add", name: R.cleanSectionName(name) || "Section " + (list.length + 1), startMs: Math.round(Math.max(0, Number(sec) || 0) * 1000), takeNo: takeNo || 1 });
  R.cleanSectionName = (t) => String(t == null ? "" : t).replace(/\s+/g, " ").trim().slice(0, 60);
  R.sectionLabel = (x) => (x.assignee && (x.assignee.name || x.assignee.email) ? x.name + " · " + (x.assignee.name || x.assignee.email) : x.name);
  // Words for a Can view person's scope (SC24): "Shared: Asha’s talk · only their part". Empty for a whole share.
  R.SCOPE_VIDEO = { part: "Only their part", whole: "Whole video, their feedback" };
  R.personScope = (p) => { const sc = p && p.scope && p.scope.mode !== "whole" ? p.scope : null; const ids = sc && Array.isArray(sc.sections) ? sc.sections.map((x) => String(x && typeof x === "object" ? x.id : x)).filter(Boolean) : []; return ids.length ? { mode: "sections", ids, video: sc.video === "whole" ? "whole" : "part" } : { mode: "whole", ids: [], video: "part" }; };
  R.scopeLine = (p, sections) => {
    const sc = R.personScope(p); if (sc.mode === "whole") return "";
    const names = sc.ids.map((id) => ((sections || []).find((x) => x.id === id) || {}).name).filter(Boolean);
    const who = names.length === 0 ? R.plural(sc.ids.length, "section") : names.length <= 2 ? names.join(", ") : R.plural(names.length, "section");
    return "Shared: " + who + " · " + (sc.video === "part" ? "only their part" : "whole video, their feedback");
  };
  // The share dialog's "What they see" choice: {mode: "whole"|"sections", ids, video}. A section scope needs at least one (SC12); only Can view takes one (SC21).
  R.scopeDraft = (p) => R.personScope(p);
  R.scopeError = (draft, role) => (role === "edit" ? "" : draft && draft.mode === "sections" && !(draft.ids || []).length ? "Pick at least one section." : "");
  // The share body's scope: {mode:"sections", sections, video}. A whole choice is null for a new person (the server's default) and {mode:"whole"} when `explicit` (widening someone already scoped).
  R.scopeBody = (draft, role, explicit) => (role === "edit" || !draft || draft.mode !== "sections" || !(draft.ids || []).length ? (explicit && role !== "edit" ? { mode: "whole" } : null) : { mode: "sections", sections: draft.ids.slice(), video: draft.video === "whole" ? "whole" : "part" });
  // A clip's state in words, for the owner's section panel (the part viewer's own words are R.partPending).
  R.clipLine = (clip) => (!clip || clip.state === "none" ? "" : clip.state === "uploading" ? "Part clip: preparing" + (clip.percent ? " (" + Math.round(clip.percent) + "%)" : "") : clip.stale ? "Part clip: out of date, a new one is needed" : "Part clip: ready");
  R.scopeToggle = (draft, id) => ({ ...draft, ids: draft.ids.includes(id) ? draft.ids.filter((x) => x !== id) : draft.ids.concat(id) });

  // The tabs of the session page, with counts; Messages and Reactions only when there is something to show.
  R.tabs = (d) => {
    const t = R.timeline(d);
    const out = [{ id: "timeline", label: "All", count: t.length + (d.messages || []).length }, { id: "questions", label: "Questions", count: (d.questions || []).length }, { id: "notes", label: "Feedback", count: (d.notes || []).length }];
    // Somebody who may only watch is sent no feedback, so has no place for it.
    const you = d.session && d.session.you;
    if (you && !["owner", "editor"].includes(you.role) && !(d.notes || []).length) out.splice(out.findIndex((x) => x.id === "notes"), 1);
    const nClips = t.filter((x) => x.kind === "clip").length;
    if (nClips) out.splice(1, 0, { id: "clips", label: "Clips", count: nClips });
    if ((d.chat || []).length) { out.push({ id: "chat", label: "Chat", count: d.chat.length }); out[0].count += d.chat.length; }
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


  // ---- Connections (docs/specs/connections.md): the words for one service of GET /api/account/connections.
  R.OWN_APP_LABELS = {
    zoom: [["sdkClientId", "Meeting app: Client ID"], ["sdkClientSecret", "Meeting app: Client Secret"], ["s2sAccountId", "Hosting app: Account ID"], ["s2sClientId", "Hosting app: Client ID"], ["s2sClientSecret", "Hosting app: Client Secret"]],
    youtube: [["clientId", "Google OAuth client ID"], ["clientSecret", "Google OAuth client secret"]],
  };
  // {tone: on|off|soon, text}: what the badge says. WorkDrive is a real connection; Zoom and YouTube are "Coming soon" until phases 2 and 3,
  // and say whether their own app is saved meanwhile.
  R.connectionStatus = (svc) => {
    if (!svc) return { tone: "off", text: "Unknown" };
    if (svc.id === "workdrive") return svc.connected ? { tone: "on", text: "Connected" } : { tone: "off", text: svc.configured === false ? "Not set up on the server" : "Not connected" };
    if (svc.id === "youtube" && svc.channelCount != null) return svc.channelCount > 0 ? { tone: "on", text: "Connected" } : { tone: "off", text: "Not connected" };
    const own = svc.ownApp || {};
    if (own.set) return { tone: "on", text: "Your own app is saved" };
    return { tone: "soon", text: "Coming soon" };
  };
  // The YouTube card's words from GET /api/connections/youtube/channels (docs/specs/youtube-server.md YT6).
  R.youtubeView = (b) => {
    const body = b || {}, chans = body.channels || [];
    const own = !!(body.app && body.app.own), tail = (body.app && body.app.clientIdTail) || "";
    const problem = body.problem === "own_app_broken" ? "Your own Google app no longer works (it was deleted or its secret changed). Remove it to use Greenroom’s, or fix it in the Greenroom Mac app."
      : body.problem === "greenroom_app_broken" ? "Greenroom’s YouTube connection isn’t working on our side right now. Try again later." : "";
    const broken = body.problem === "own_app_broken";
    return { appLine: own ? "Using your own Google app (" + tail + ")" : (body.app ? "Using Greenroom\u2019s Google app" : ""), canRemoveOwn: own, removeIsPrimary: own && broken, problem, blocked: !!body.problem, channels: chans.map((c) => Object.assign({}, c, { reconnect: !!c.needsReconnect })) };
  };
  // The Zoom card's words from the account list entry (docs/specs/connect-when-needed.md CM1 to CM3): what the Mac says about Zoom, and a failed own app.
  //   svc.mac = {connected, name, at} | null; svc.problem = "own_app_broken" | null.
  R.zoomCard = (svc, now) => {
    const s = svc || {}, mac = s.mac, own = !!(s.ownApp && s.ownApp.set);
    const clock = (ms) => { const d = R.dayLabel(ms, now); return (d && d !== "Today" ? d + ", " : "") + R.timeOf(ms); };
    const macLine = mac && mac.connected ? "Zoom: connected on your Mac" + (mac.name ? " (" + mac.name + ")" : "") + (mac.at ? " \u00b7 checked " + clock(mac.at) : "") : "Not connected on your Mac";
    const broken = s.problem === "own_app_broken" && own;
    const problem = broken ? "Zoom turned down your own Zoom app\u2019s details (a key is wrong or the app was deleted). Remove them to start again, or fix them in the Greenroom Mac app." : "";
    return { macLine, connectedOnMac: !!(mac && mac.connected), problem, removeIsPrimary: broken };
  };
  // How many own-app fields are set, as "3 of 5 saved"; "" when none.
  R.ownAppProgress = (own) => {
    const f = own && own.fields ? Object.values(own.fields) : [];
    const n = f.filter((x) => x && x.set).length;
    return n ? n + " of " + f.length + " saved" : "";
  };
  // The patch to send from a form: only fields the person typed in (blank = keep), plus keys listed in `clear` (sent as "").
  R.ownAppPatch = (typed, clear) => {
    const out = {};
    for (const [k, v] of Object.entries(typed || {})) if (typeof v === "string" && v.trim()) out[k] = v.trim();
    for (const k of clear || []) out[k] = "";
    return out;
  };

  // ---- renders and which video plays (docs/specs/workdrive-sharing.md W169, W170; the lists on the session page and the YouTube dialog's Video menu)
  // 16:12 -> "4:12 pm" (12-hour, like the Mac's Sessions list).
  // Owner and people who can edit choose what plays (the server checks again); viewers only watch.
  R.canChoosePlay = (s) => !!s && !!s.you && (s.you.role === "owner" || s.you.role === "editor");
  // "Meera's render · 4:12 pm"; a render from another day says the day too, so two of them are never confused.
  R.renderLabel = (r, now) => {
    const first = R.firstName(r && r.by, "") || "Someone";
    const day = R.dayLabel(r && r.at, now);
    return first + "’s render · " + (day && day !== "Today" ? day + ", " : "") + R.timeOf(r && r.at);
  };
  // The Renders list: newest first; ready ones can be used, the one in use says so. `playing` = the source the server says plays now (its `default`, else the session's `play`).
  R.renderRows = (renders, { playing, canChoose, now } = {}) => (renders || []).slice().sort((a, b) => Number(b.at) - Number(a.at)).map((r) => {
    const ready = r.state === "ready";
    const meta = [r.by || "Someone", R.dateTime(r.at, now), r.size ? R.sizeLabel(r.size) : "", r.lengthSeconds ? R.clock(r.lengthSeconds) : "", r.auto ? "From a saved edit" : ""].filter(Boolean).join(" · ");
    const status = r.state === "uploading" ? "Sending " + (r.percent || 0) + "%" : r.state === "failed" ? "Did not finish" : ready ? "" : "Cancelled";
    const inUse = ready && !!playing && playing === r.source;
    return { id: r.id, source: r.source, title: r.name || "Render", meta, status, state: r.state, inUse, canUse: !!canChoose && ready && !inUse };
  });
  // SV10: whether a saved edit's video is newer than the pinned choice. `take`: the take shown, 0 when the session has one.
  R.newerEdit = (renders, play, take) => {
    if (!play) return false;
    const edits = (renders || []).filter((r) => r.auto && r.state === "ready" && r.source !== play && (!take || Number(r.takeNo) === take));
    if (!/^render:/.test(play)) return edits.length > 0;
    const pinned = (renders || []).find((r) => r.source === play);
    return !!pinned && edits.some((r) => Number(r.at) > Number(pinned.at));
  };
  // The YouTube dialog's Video menu: every ready render, then the owner's export, then the recording (only the ones that exist). `selected` is what the server would pick by default.
  R.videoChoices = ({ renders, sources, ownerName, youAreOwner, selected, now } = {}) => {
    const out = [];
    for (const r of (renders || []).filter((x) => x.state === "ready").sort((a, b) => Number(b.at) - Number(a.at))) out.push({ source: r.source, label: R.renderLabel(r, now), hint: [r.size ? R.sizeLabel(r.size) : "", r.lengthSeconds ? R.clock(r.lengthSeconds) : ""].filter(Boolean).join(" · ") });
    if (sources && sources.export) out.push({ source: "export", label: youAreOwner ? "Your export" : (R.firstName(ownerName, "") || "The host") + "’s export", hint: "" });
    if (sources && sources.recording) out.push({ source: "recording", label: "The recording", hint: "" });
    return out.map((c) => ({ ...c, selected: c.source === selected }));
  };
  // The choice to send: nothing when it is the default the server already picks (the upload then follows what plays, and a menu left alone changes nothing).
  R.videoSourceToSend = (choice, selectedAtStart) => (choice && choice !== selectedAtStart ? choice : "");

  // ---- rename, delete and Recently deleted (docs/specs/session-ledger.md L13 to L24)
  R.DELETE_WORDS = "Delete this session from the cloud? It moves to Recently deleted for 30 days. Copies on your Macs stay there.";
  R.PURGE_WORDS = "Delete this session from the cloud for good? Copies on your Macs stay there. This cannot be undone.";
  R.canRename = (s) => !!s && (s.mine === true || s.canEdit === true);
  R.canDelete = (s) => !!s && s.mine === true;
  // "Deletes on 19 Jan 2027" for a session in Recently deleted; with how long is left once it is close.
  R.deletesOn = (purgeAt, now) => {
    const t = Date.parse(purgeAt);
    if (!(t > 0)) return "";
    const left = Math.ceil((t - now) / 86400000);
    const day = new Date(t).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" });
    return "Deletes on " + day + (left <= 1 ? " (today or tomorrow)" : left <= 7 ? " (in " + left + " days)" : "");
  };
  // What a rename answer means: {ok, title, rev} took it; a conflict takes the other title; anything else is a failure with words.
  R.renameOutcome = (status, body) => {
    const b = body || {};
    if (status === 200) return { kind: "ok", title: b.title || "", rev: Number(b.rev) || 0 };
    if (status === 409 && b.error === "conflict") return { kind: "conflict", title: b.title || "", rev: Number(b.rev) || 0, message: "Renamed elsewhere to \u201c" + (b.title || "") + "\u201d" };
    if (status === 404) return { kind: "gone", message: "This session is no longer here." };
    if (status === 403) return { kind: "denied", message: "Only the owner and people who can edit can rename a session." };
    return { kind: "failed", message: (b.error && status !== 0 && status < 500 ? b.error : "") || "Couldn\u2019t rename. Check your connection and try again." };
  };
  // A client id for one write (the server repeats the answer to a repeated id): at most 40 characters.
  R.cid = () => "w" + Date.now().toString(36) + Math.random().toString(36).slice(2, 10);


  // ---- connect when needed (docs/specs/connect-when-needed.md): a connection is asked for at the moment an action needs it, by the person it belongs to,
  // and they land back on the action. The server checks `next` again; this copy keeps the page from ever sending a bad one.
  R.cleanNext = (v) => {
    if (typeof v !== "string") return "";
    const t = v.trim();
    if (!t || t.length > 300 || t[0] !== "/" || t[1] === "/" || t[1] === "\\" || t.includes("//") || /[\u0000-\u001f\u007f\\]/.test(t) || /^\/api(\/|$)/i.test(t)) return "";
    return t;
  };
  // What a person was doing when they left to connect, kept in sessionStorage by session id: {action, data, at}. Used once, or dropped after 30 minutes.
  R.RESUME_TTL_MS = 30 * 60 * 1000;
  R.resumeKey = (sessionId) => "gr.resume." + String(sessionId);
  R.resumeSave = (store, sessionId, action, data, now) => { try { store.setItem(R.resumeKey(sessionId), JSON.stringify({ action, data: data === undefined ? null : data, at: now })); } catch (_) { /* private mode: nothing to resume */ } };
  // action = "" takes whatever is waiting. Returns {action, data} (and clears it) or null (nothing, another action, too old).
  R.resumeTake = (store, sessionId, action, now) => {
    let raw = null;
    try { raw = store.getItem(R.resumeKey(sessionId)); } catch (_) { return null; }
    if (!raw) return null;
    let o = null;
    try { o = JSON.parse(raw); } catch (_) { /* dropped below */ }
    if (!o || typeof o !== "object" || now - Number(o.at) > R.RESUME_TTL_MS || Number(o.at) > now + 60000) { try { store.removeItem(R.resumeKey(sessionId)); } catch (_) {} return null; }
    if (action && o.action !== action) return null;
    try { store.removeItem(R.resumeKey(sessionId)); } catch (_) {}
    return { action: o.action, data: o.data };
  };
  // The share dialog's line under an editor whose WorkDrive access is not done (4). p = a row of `people` ({edit:{state}}); null when nothing needs saying.
  // needs_connect: theirs to do, nothing for the owner to press. owner_offline: the owner's own connect.
  R.editorLine = (p, name) => {
    const st = p && p.edit && p.edit.state, who = name || "They";
    if (st === "needs_connect") return { text: who + " needs to connect WorkDrive. We\u2019ll set it up when they do.", action: "" };
    if (st === "owner_offline") return { text: "Reconnect your WorkDrive to finish giving " + who + " access.", action: "Reconnect" };
    return null;
  };
  // A structured connection error from the server ({code, who, message}): what to say and which button to show. null = not a connection problem.
  //   who "you":   the person's own connection is the missing one -> a Connect button (the page sends next = here)
  //   who "owner": the owner has to fix theirs; nobody else can, so no button
  R.connectPrompt = (body, ownerName) => {
    const b = body || {};
    if (b.who === "you") return { who: "you", text: b.message || "Connect your WorkDrive to continue.", action: "Connect your WorkDrive" };
    if (b.who === "owner") return { who: "owner", text: b.message || ((ownerName || "The owner") + " needs to reconnect WorkDrive. Greenroom has told them."), action: "" };
    return null;
  };
  // A YouTube job that failed because the token ran out: the dialog and the page offer "Reconnect YouTube".
  R.ytNeedsReconnect = (job) => !!job && job.state === "failed" && (job.code === "reconnect" || job.code === "not_connected");
  // The session page's own line (outside the dialog) when the last YouTube upload failed because the YouTube sign-in ran out: only code "reconnect" (CM5).
  R.ytReconnectNote = (job) => (job && job.state === "failed" && job.code === "reconnect" ? { text: "The last YouTube upload stopped: YouTube needs to be connected again.", action: "Reconnect YouTube" } : null);
  // The people an invite went to from the fallback address (or not at all) who can be re-sent from the sender's own address once Mail is allowed.
  R.fallbackResend = (fresh, people) => {
    const out = [];
    for (const [email, dv] of Object.entries(fresh || {})) {
      if (!dv || !["sent_fallback", "not_set_up", "failed"].includes(dv.mail)) continue;
      const p = (people || []).find((x) => x.email === email);
      if (p && p.role !== "owner") out.push({ email, role: p.canEdit ? "edit" : "view" });
    }
    return out;
  };

  // ---- Live lists: how often a list re-fetches and when it re-draws (2026-12-21).
  // 10 s while any row is live or the list changed in the last 2 min; otherwise 30 s. Never in a hidden tab.
  R.POLL_FAST_MS = 10000; R.POLL_SLOW_MS = 30000; R.POLL_RECENT_MS = 120000;
  R.pollDelay = (list, changedAt, now) => ((list || []).some((s) => R.isLive(s)) || (Number(changedAt) > 0 && now - Number(changedAt) < R.POLL_RECENT_MS) ? R.POLL_FAST_MS : R.POLL_SLOW_MS);
  // One short string per list: ids, rev, open/ended, recorded and cloud state. Equal strings mean nothing on screen would change.
  R.listSignature = (list) => (list || []).map((s) => [s.id, s.rev || 0, s.state || "", s.plannedAt || 0, s.open ? 1 : 0, s.endedUnexpectedly ? 1 : 0, s.notEnded ? 1 : 0, s.ended || 0, s.recorded === false ? 0 : 1, s.cloud ? (s.cloud.state || (s.cloud.ready === false ? "pending" : "ready")) + ":" + (s.cloud.percent == null ? "" : Math.floor(Number(s.cloud.percent) / 10)) + ":" + (s.cloud.versions || 0) : "-", s.youtubeId || "", s.crewCount || 0, s.noteCount === undefined ? "" : s.noteCount, s.questionCount === undefined ? "" : s.questionCount].join(",")).join("|");
  // The same for one session page: its state, takes and recording facts.
  R.sessionSignature = (d) => {
    const s = (d && d.session) || {};
    return [s.id, s.rev || 0, s.state || "", s.plannedAt || 0, (s.host && s.host.email) || "", s.open ? 1 : 0, s.endedUnexpectedly ? 1 : 0, s.ended || 0, s.recorded === false ? 0 : 1, s.youtubeId || "", s.cloud ? (s.cloud.state || "") + ":" + (s.cloud.versions || 0) : "-", R.takeNos(d).join("."), JSON.stringify((d && d.sections) || []), (d && d.people ? d.people.map((x) => (x.email || "") + ":" + (x.role || "")).join("|") : "")].join(",");
  };
  // A page that is live (or whose session is live) keeps asking; one that has ended stops.
  R.sessionPollDelay = (d) => (d && d.session && d.session.open ? R.POLL_FAST_MS : 0);

  if (typeof module !== "undefined" && module.exports) module.exports = R;
  else root.AppRules = R;
})(typeof window !== "undefined" ? window : globalThis);
