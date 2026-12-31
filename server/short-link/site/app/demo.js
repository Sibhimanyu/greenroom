// Demo mode of the web app (localhost only, open /app/#demo): a pretend account with sample sessions, so every page can be looked at without a server.
// Session 302 plays the sample clip (demo-clip.mp4, a generated test pattern; no footage of anyone) in the cloud video player. It replaces S.me, S.api and S.signOut; nothing here is ever loaded on a real address (shell.js asks AppRules.demoMode first).
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const H = 3600000, D = 24 * H, now = Date.now();
  const ME = { signedIn: true, userId: "1", email: "ada@example.org", name: "Ada Lovelace" };
  const VIDEO = "M7lc1UVf-VE";   // YouTube's own IFrame API demo video

  const sessions = [
    { id: "501", title: "Studio session: launch Q&A", started: now - 42 * 60000, ended: 0, open: true, canConsole: true, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [{ name: "Meera Iyer", role: "operator" }, { name: "Tomas Berg", role: "moderator" }], crewCount: 2, hasPackage: false, canEdit: true },
    { id: "502", title: "Rehearsal (recording on this Mac only)", started: now - 6 * 60000, ended: 0, open: true, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true },
    { id: "503", title: "Design critique: week 4", started: now - 75 * 60000, ended: 0, open: true, owner: { name: "Meera Iyer" }, mine: false, role: "crew", youtubeId: "", crew: [{ name: "Ada Lovelace", role: "moderator" }], crewCount: 1, hasPackage: false, canEdit: false },
    { id: "101", title: "Quarterly product review", started: now - 2 * H, ended: now - 1 * H + 12 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: VIDEO, crew: [{ name: "Meera Iyer", role: "operator" }, { name: "Tomas Berg", role: "moderator" }], crewCount: 2, noteCount: 6, questionCount: 9, hasPackage: true, canEdit: true, sharedCount: 3, cloud: { key: "quarterly-review", folderId: "DEMOFOLDER0", ready: true, state: "canceled", percent: null, updating: true, size: 8100000000, lengthSeconds: 4320, updated: now - 40 * 60000, versions: 3 } },
    { id: "102", title: "Onboarding workshop: week 3", started: now - 1 * D - 3 * H, ended: now - 1 * D - 2 * H + 20 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [{ name: "Tomas Berg", role: "moderator" }], crewCount: 1, noteCount: 3, questionCount: 4 },
    { id: "103", title: "All-hands, December", started: now - 6 * D, ended: now - 6 * D + 95 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: VIDEO, crew: [{ name: "Meera Iyer", role: "operator" }, { name: "Priya Nair", role: "moderator" }, { name: "Jon Ames", role: "moderator" }], crewCount: 3, noteCount: 12, questionCount: 21 },
    { id: "104", title: "Customer panel: retail", started: now - 12 * D, ended: now - 12 * D + 48 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0 },
    { id: "201", title: "Design critique with the Lisbon team", started: now - 3 * D, ended: now - 3 * D + 62 * 60000, owner: { name: "Meera Iyer" }, mine: false, role: "editor", youtubeId: VIDEO, crew: [{ name: "Ada Lovelace", role: "moderator" }], crewCount: 1, hasPackage: true, canEdit: true, cloud: { key: "", folderId: "", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/critique.svg", size: 4800000000, lengthSeconds: 3720, updated: now - 2 * D, versions: 2 } },
    { id: "301", title: "Studio rehearsal: take 2 (saved from the Mac)", started: now - 4 * D, ended: now - 4 * D + 41 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: true, canEdit: true, sharedCount: 0, cloud: { key: "studio-take-2", folderId: "DEMOFOLDER1", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/studio.svg", size: 3400000000, lengthSeconds: 2460, updated: now - 4 * D + 2 * H, versions: 0 } },
    { id: "302", title: "Launch keynote edit", started: now - 8 * D, ended: now - 8 * D + 58 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [{ name: "Meera Iyer", role: "operator" }], crewCount: 1, noteCount: 6, questionCount: 4, hasPackage: true, canEdit: true, sharedCount: 2, cloud: { key: "launch-keynote", folderId: "DEMOFOLDER2", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/keynote.svg", size: 5200000000, lengthSeconds: 3480, updated: now - 40 * 60000, versions: 3 } },
    { id: "303", title: "Workshop recording: Lisbon", started: now - 9 * D, ended: now - 9 * D + 75 * 60000, owner: { name: "Meera Iyer" }, mine: false, role: "invited", youtubeId: "", crew: [], crewCount: 0, hasPackage: true, canEdit: false, cloud: { key: "", folderId: "", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/workshop.svg", size: 2100000000, lengthSeconds: 4500, updated: now - 2 * D, versions: 1 } },
    { id: "401", title: "Weekly standup (uploading from the Mac)", started: now - 30 * 60000, ended: now - 5 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true, sharedCount: 0, cloud: { key: "standup", folderId: "DEMOFOLDER4", ready: false, state: "uploading", percent: 42, size: 0, lengthSeconds: 1500, updated: now - 60000, versions: 0 } },
    { id: "402", title: "Workshop dry run (upload cancelled)", started: now - 2 * D, ended: now - 2 * D + 52 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true, sharedCount: 0, cloud: { key: "dry-run", folderId: "DEMOFOLDER5", ready: false, state: "canceled", percent: null, size: 0, lengthSeconds: 3120, updated: now - 2 * D, versions: 0 } },
    { id: "403", title: "Interview recording (upload did not finish)", started: now - 5 * D, ended: now - 5 * D + 33 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true, sharedCount: 0, cloud: { key: "interview", folderId: "DEMOFOLDER6", ready: false, state: "stale", percent: null, size: 0, lengthSeconds: 1980, updated: now - 5 * D, versions: 0 } },
    // Sections (docs/specs/sections.md): two people who were given only part of "Launch keynote edit", and one whose part is not cut yet.
    { id: "501", title: "Launch keynote: Asha’s talk", started: now - 7 * D, ended: now - 7 * D + 90000, owner: { name: "Ada Lovelace" }, mine: false, role: "invited", youtubeId: "", crew: [], crewCount: 0, hasPackage: true, canEdit: false, scoped: true, scopeVideo: "part", cloud: { key: "", folderId: "", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/workshop.svg", size: 150156, lengthSeconds: 90, updated: now - 2 * D, versions: 0 } },
    { id: "502", title: "Launch keynote: the middle talks", started: now - 7 * D, ended: now - 7 * D + 90000, owner: { name: "Ada Lovelace" }, mine: false, role: "invited", youtubeId: "", crew: [], crewCount: 0, hasPackage: true, canEdit: false, scoped: true, scopeVideo: "whole", cloud: { key: "", folderId: "", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/workshop.svg", size: 150156, lengthSeconds: 90, updated: now - 2 * D, versions: 0 } },
    { id: "503", title: "Launch keynote: Ben’s talk (not cut yet)", started: now - 7 * D, ended: now - 7 * D + 90000, owner: { name: "Ada Lovelace" }, mine: false, role: "invited", youtubeId: "", crew: [], crewCount: 0, hasPackage: true, canEdit: false, scoped: true, scopeVideo: "part", cloud: { key: "", folderId: "", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/workshop.svg", size: 150156, lengthSeconds: 90, updated: now - 2 * D, versions: 0 } },
    { id: "601", title: "Offsite recap: draft cut", started: now - 15 * D, ended: now - 15 * D + 44 * 60000, trashed: now - 3 * D, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true },
    { id: "602", title: "Interview: second take", started: now - 28 * D, ended: now - 28 * D + 31 * 60000, trashed: now - 26 * D, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [{ name: "Tomas Berg", role: "moderator" }], crewCount: 1, hasPackage: false, canEdit: true },
    { id: "202", title: "Security briefing", started: now - 20 * D, ended: now - 20 * D + 35 * 60000, owner: { name: "Jon Ames" }, mine: false, role: "invited", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: false },
  ];
  const people = { 101: [{ email: "ada@example.org", role: "owner", canEdit: true }, { email: "meera@example.org", role: "crew", canEdit: false, invitedAt: now - 9 * D }, { email: "tomas@example.org", role: "editor", canEdit: true, invitedAt: now - 60000 }, { email: "ines@example.org", role: "invited", canEdit: false, invitedAt: now - 60000 }, { email: "abhinaya.k@example.org", role: "invited", canEdit: false, invitedAt: now - 60000 }, { email: "sam@example.org", role: "invited", canEdit: false, invitedAt: now - 2 * D }] };
  people[301] = [{ email: "ada@example.org", role: "owner", canEdit: true }];
  people[302] = [{ email: "ada@example.org", role: "owner", canEdit: true }, { email: "meera@example.org", role: "editor", canEdit: true }, { email: "asha@example.org", role: "invited", canEdit: false, scope: { mode: "sections", sections: ["s2"], video: "part" } }, { email: "ben@example.org", role: "invited", canEdit: false, scope: { mode: "sections", sections: ["s3"], video: "whole" } }, { email: "ines@example.org", role: "invited", canEdit: false }];
  const devices = [{ id: "d1", name: "Ada’s MacBook Pro", created: now - 40 * D, lastSeen: now - 2 * H, current: false }, { id: "d2", name: "Studio Mac mini", created: now - 12 * D, lastSeen: now - 5 * D, current: false }];
  let wd = { configured: true, connected: true };
  // Connections: own-app fields kept in memory (secrets are write-only, as on the real server).
  const own = { zoom: { sdkClientId: "demo-sdk-id", sdkClientSecret: "x" }, youtube: {} };
  const DEFS = { zoom: [["sdkClientId", 0], ["sdkClientSecret", 1], ["s2sAccountId", 0], ["s2sClientId", 0], ["s2sClientSecret", 1]], youtube: [["clientId", 0], ["clientSecret", 1]] };
  const ownView = (id) => { const f = {}; let set = false; for (const [k, sec] of DEFS[id]) { const v = own[id][k] || ""; if (v) set = true; f[k] = sec ? { secret: true, set: !!v } : { secret: false, set: !!v, ...(v ? { value: v } : {}) }; } return { set, broken: false, fields: f, updated: now - D, lastUsed: now - 2 * H }; };

  const NOTES = [["Meera Iyer", "operator", "Intro landed well. Slides in sync.", 22, { "👍": 2 }], ["Tomas Berg", "moderator", "Question about pricing tiers, pick up after the demo.", 140, { "👍": 1 }], ["Meera Iyer", "operator", "Camera two is soft here, fix before the recording is shared.", 305, {}], ["Tomas Berg", "moderator", "Great answer on the roadmap.", 612, { "❤️": 3 }], ["Meera Iyer", "operator", "Cut this part from the highlights.", 905, {}], ["Tomas Berg", "moderator", "Wrap-up: three action items, owners named.", 1480, { "👍": 4 }]];
  const QS = [["Sam", "Will the new tier include audience polls?", 3, "answered"], ["", "Is the recording available afterwards?", 5, "answered"], ["Priya", "How do crew members get in?", 2, "new"], ["", "Can we use our own logo on the stage?", 1, "new"], ["Jon", "What happens if the Wi-Fi drops mid-session?", 4, "answered"], ["", "Does it work with Teams?", 0, "new"], ["Lena", "Any plan for Windows?", 6, "new"], ["", "Where does the feedback go?", 1, "answered"], ["Ravi", "Can viewers react with emoji?", 2, "answered"]];
  // The two rich sessions (docs/specs/session-timeline.md T8): 302 on the 90 second sample clip, 101 on a long YouTube video. Seconds are on the recording's own clock.
  //   Between them: overlapping clips, a question inside a clip, a note section spanning a question, point notes, a question that was on screen twice,
  //   reactions, an item written when nothing recorded, a question asked before the recording began.
  const N = (id, by, role, text, take, takeEnd, at) => ({ id, by, role, text, take, ...(takeEnd ? { takeEnd } : {}), at, reactions: id === "n1" ? { "👍": 2 } : id === "n3" ? { "❤️": 3 } : {} });
  function rich(s) {
    const t0 = s.started, short = s.id === "302", k = short ? 1 : 48;   // the long one is the same shape, 48 times slower
    const T = (x) => Math.round(x * k);
    const notes = [
      N("n0", "Meera Iyer", "operator", "Intro landed well. Slides in sync.", T(4), 0, t0 + T(4) * 1000),
      N("n1", "Tomas Berg", "moderator", "Pricing section: pause on the tiers slide until the questions are done.", T(22), T(48), t0 + T(22) * 1000),
      N("n2", "Meera Iyer", "operator", "Camera two is soft here.", T(40), 0, t0 + T(40) * 1000),
      N("n3", "Tomas Berg", "moderator", "Roadmap answer, reuse for the highlights.", T(66), T(80), t0 + T(66) * 1000),
      N("n4", "Meera Iyer", "operator", "Checking the lights before we start (not recording yet).", null, 0, t0 - 40000),
      N("n5", "Tomas Berg", "moderator", "Wrap-up: three action items, owners named.", T(86), 0, t0 + T(86) * 1000),
    ];
    const questions = [
      { id: "q0", text: "Will the new tier include audience polls?", name: "Sam", votes: 3, status: "answered", at: t0 + T(12) * 1000 },
      { id: "q1", text: "Is the recording available afterwards?", name: "", votes: 5, status: "answered", at: t0 + T(30) * 1000 },
      { id: "q2", text: "How do crew members get in?", name: "Priya", votes: 2, status: "answered", at: t0 + T(44) * 1000 },
      { id: "q3", text: "Can we use our own logo on the stage?", name: "", votes: 1, status: "new", at: t0 - 90000 },
    ];
    const recording = {
      v: 1, startedAt: t0, length: T(90), pauses: [],
      clips: [{ id: "c1", start: T(8), end: T(30) }, { id: "c2", start: T(20), end: T(50) }, { id: "c3", start: T(62), end: T(84) }],
      questions: [
        { id: "q0", asked: T(12), shows: [[T(24), T(38)]], answered: T(39) },
        { id: "q1", asked: T(30), shows: [], answered: null },
        { id: "q2", asked: T(44), shows: [[T(55), T(72)], [T(76), null]], answered: T(73) },
        { id: "q3", asked: null, shows: [], answered: null },
      ],
    };
    const buckets = [];
    for (let i = 0; i < 18; i++) buckets.push({ t: t0 + T(i * 5) * 1000, take: T(i * 5), n: 1 + ((i * 7) % 5) + (i > 6 && i < 10 ? 12 : 0) });
    buckets.push({ t: t0 - 20000, take: null, n: 3 });
    return { notes, questions, recording, buckets };
  }
  // Sections: 302 (the 90 second sample) and 101 (48 times longer) have them; 501 to 503 are scoped views of 302's data.
  const BASE = { 302: 302, 101: 101, 501: 302, 502: 302, 503: 302 };
  const SCOPES = { 501: { mode: "sections", video: "part", sections: ["s2"] }, 502: { mode: "sections", video: "whole", sections: ["s2", "s3"] }, 503: { mode: "sections", video: "part", sections: ["s3"] } };
  const secStore = {};
  function sectionsOf(sid) {
    const base = String(BASE[sid] || "");
    if (!base) return null;
    const key = base === "101" ? "101" : "302";
    if (!secStore[key]) {
      const k = key === "101" ? 48 : 1, T = (x) => Math.round(x * k * 1000);
      secStore[key] = [
        { id: "s1", name: "Opening", takeNo: 1, startMs: 0, endMs: T(20), assignee: null, source: "auto" },
        { id: "s2", name: "Asha’s talk", takeNo: 1, startMs: T(20), endMs: T(52), assignee: { email: "asha@example.org", name: "Asha Rao" }, source: "auto" },
        { id: "s3", name: "Ben’s talk", takeNo: 1, startMs: T(52), endMs: T(80), assignee: { email: "ben@example.org", name: "Ben Ortiz" }, source: "auto" },
        { id: "s4", name: "Wrap-up", takeNo: 1, startMs: T(80), endMs: T(90), assignee: null, source: "manual" },
      ];
    }
    return secStore[key];
  }
  // The section view's clip: ready for 302's sections except 503's (not cut yet), the owner's one being cut, and a stale one after a move.
  const clipView = (x, sid) => { x.clip = sid === "503" || x.id === "s4" ? { state: "none" } : x.id === "s3" && sid !== "501" && sid !== "502" ? { state: "uploading", percent: 40 } : { state: "ready" }; return x; };
  const within = (list, sec) => (take) => take !== null && take !== undefined && list.some((x) => sec.includes(x.id) && take * 1000 >= x.startMs && take * 1000 < x.endMs);
  function detail(s) {
    const t0 = s.started;
    const bare = ["104", "202", "301", "303", "401", "402", "403"].includes(s.id);
    const notes = bare ? [] : NOTES.slice(0, s.noteCount || 4).map((n, i) => ({ id: "n" + i, by: n[0], role: n[1], text: n[2], at: t0 + n[3] * 1000, take: s.youtubeId || s.id === "102" ? n[3] : s.id === "302" ? Math.round(n[3] / 18) : null, reactions: n[4] }));
    const questions = bare ? [] : QS.slice(0, s.questionCount || 5).map((q, i) => ({ id: "q" + i, text: q[1], name: q[0], votes: q[2], status: q[3], at: t0 + (90 + i * 160) * 1000 }));
    const len = Math.round((s.ended - s.started) / 10000), buckets = [];
    if (!bare) for (let i = 3; i < len; i += 1 + (i * 7) % 5) buckets.push({ t: t0 + i * 10000, take: i * 10, n: 1 + ((i * 13) % 9) + (i > len / 2 && i < len / 2 + 6 ? 14 : 0) });
    const R2 = BASE[s.id] ? rich(BASE[s.id] === 101 ? s : { ...s, id: "302" }) : null;
    if (R2) { notes.length = 0; notes.push(...R2.notes); questions.length = 0; questions.push(...R2.questions); buckets.length = 0; buckets.push(...R2.buckets); }
    const secs = sectionsOf(s.id), scope = SCOPES[s.id] || null;
    let recording = R2 ? R2.recording : null, shownSecs = secs;
    if (scope) {   // what the server's scopeDetail leaves: only the sections' own feedback, questions, clips and reactions, and only their names
      const inS = within(secs, scope.sections), recQ = new Map(recording.questions.map((q) => [q.id, q]));
      shownSecs = secs.filter((x) => scope.sections.includes(x.id)).map((x) => ({ ...x, assignee: undefined }));   // never a scoped reader's business
      notes.splice(0, notes.length, ...notes.filter((n) => inS(n.take)));
      questions.splice(0, questions.length, ...questions.filter((q) => { const r = recQ.get(q.id); return r && inS(r.asked); }));
      recording = { ...recording, clips: recording.clips.filter((c) => inS(c.start)), questions: recording.questions.filter((q) => inS(q.asked)) };
      const keep = buckets.filter((b) => inS(b.take)); buckets.length = 0; buckets.push(...keep);
    }
    const total = buckets.reduce((a, b) => a + b.n, 0);
    const you = s.mine ? "owner" : s.role;
    // Session 302 is also a two-take demo (live-truth.md D): the second half of its items is a second recording, on its own clock.
    let takes;
    if (s.id === "302" && !scope) {
      const cut = 45;
      takes = [{ no: 1, clips: 2, questions: 2, lengthMs: cut * 1000 }, { no: 2, clips: 1, questions: 2, lengthMs: (recording.length - cut) * 1000 }];
      for (const n of notes) { n.takeNo = n.take !== null && n.take >= cut ? 2 : 1; if (n.takeNo === 2) { n.take -= cut; if (n.takeEnd) n.takeEnd -= cut; } }
      recording = { ...recording, clips: recording.clips.map((c) => (c.start >= cut ? { ...c, takeNo: 2, start: c.start - cut, end: c.end - cut } : { ...c, takeNo: 1, end: Math.min(c.end, cut) })),
        questions: recording.questions.map((q) => (q.asked !== null && q.asked >= cut ? { ...q, takeNo: 2, asked: q.asked - cut, answered: q.answered === null ? null : q.answered - cut, shows: q.shows.map((x) => [x[0] - cut, x[1] === null ? null : x[1] - cut]) } : { ...q, takeNo: 1 })) };
      for (const q of questions) { const r = recording.questions.find((x) => x.id === q.id); q.takeNo = r ? r.takeNo : 1; q.take = r && r.asked !== null ? r.asked : null; }
      for (const b of buckets) { if (b.take !== null && b.take >= cut) { b.takeNo = 2; b.take -= cut; } else b.takeNo = 1; }
    }
    return {
      ...(takes ? { takes } : {}),
      sections: shownSecs ? shownSecs.map((x) => clipView({ ...x }, s.id)) : undefined, scope: scope || { mode: "whole" },
      recording,
      session: { ...s, crew: s.crew, you: { role: you } }, notes, questions, canShare: s.mine || s.id === "201",
      messages: scope ? [] : s.id === "101" ? [{ id: "m1", from: "Meera Iyer", to: "Ada Lovelace", text: "Ready when you are. Chat is quiet so far.", at: t0 - 120000 }, { id: "m2", from: "Ada Lovelace", to: "Meera Iyer", text: "Go ahead and start the stage.", at: t0 - 90000 }] : [],
      reactions: { total, byEmoji: total ? { "👏": Math.round(total * 0.5), "❤️": Math.round(total * 0.3), "👍": Math.round(total * 0.2) } : {}, buckets },
      people: s.mine || s.id === "201" ? (people[s.id] || people[s.id === "301" ? 301 : 101]).map((p) => ({ ...p })) : undefined,
    };
  }
  const versions = [{ id: "v3", name: "Trim intro, fix camera two", by: "Meera Iyer", at: now - 40 * 60000, size: 5200 }, { id: "v2", name: "Captions added", by: "Tomas Berg", at: now - 1 * H - 20 * 60000, size: 4800 }, { id: "v1", name: "First cut", by: "Ada Lovelace", at: now - 90 * 60000, size: 4100 }];

  // Scheduled sessions on the one session row (one-session S13 to S30), with made-up people. #demo&empty shows a brand new account.
  const MIN = 60000;
  const empty = /[#&]empty\b/.test(location.hash) || sessionStorage.getItem("gr.demo.empty") === "1";
  if (empty) sessionStorage.setItem("gr.demo.empty", "1"); else sessionStorage.removeItem("gr.demo.empty");
  const inv = (id, email, role, state, mail) => ({ id, email, role, state, mail: mail || "sent" });
  const invites = {};
  const sched = (id, title, plannedAt, list, extra) => {
    invites[id] = list || [];
    return Object.assign({ id, title, started: 0, ended: 0, plannedAt, state: "scheduled", stateWord: "", mode: "stage", rev: 0, planner: { name: ME.name }, owner: { name: ME.name }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true }, extra || {});
  };
  sessions.push(
    sched("701", "Optics, week 3", now + 25 * MIN, [inv("i3", "maya@example.org", "operator", "pending"), inv("i4", "raj@example.org", "moderator", "pending", "not_set_up"), inv("i5", "ines@example.org", "presenter", "pending", "failed")], { host: { email: "meera@example.org", name: "Meera" } }),
    sched("702", "Staff briefing", now + 3 * H, [inv("i8", "priya@example.org", "operator", "pending")]),
    sched("703", "Weekly review with the sales team", now + 26 * H, [], { mode: "meeting", zoomMeetingId: "8812345678" }),
    sched("704", "Customer panel: banking", now - 30 * H, [inv("i6", "priya@example.org", "moderator", "pending")], { state: "cancelled", stateWord: "Cancelled" }),
    sched("705", "Rehearsal that did not start", now - 9 * D, [inv("i10", "meera@example.org", "operator", "pending")], { state: "missed", stateWord: "Missed" }),
  );
  // What the server says about each row (the older demo rows had no state word).
  for (const x of sessions) if (!x.state) { x.state = x.open ? "live" : "ended"; x.stateWord = x.open ? "Live now" : "Ended"; x.mode = x.mode || (x.id === "104" || x.id === "202" ? "meeting" : "stage"); }
  sessions.find((x) => x.id === "103").recorded = false;
  invites["101"] = [inv("p1", "meera@example.org", "operator", "joined"), inv("p2", "asha@example.org", "presenter", "joined"), inv("p3", "tomas@example.org", "moderator", "pending"), inv("p4", "ben@example.org", "presenter", "pending")];
  invites["501"] = [inv("l1", "meera@example.org", "operator", "joined"), inv("l2", "tomas@example.org", "moderator", "pending")];
  const hosting = [{ id: "801", title: "Product walkthrough", plannedAt: now + 50 * MIN, state: "scheduled", stateWord: "", mode: "stage", ownerName: "Tomas Berg", canStart: true, invites: [inv("k1", "asha@example.org", "operator", "pending"), inv("k2", "ben@example.org", "moderator", "pending")] }];
  const invitedTo = [
    { id: "j1", session: "802", title: "Panel: design systems", unscheduled: true, plannedAt: now - 75 * MIN, ownerName: "Meera Iyer", role: "operator", state: "live", stateWord: "Live now", inviteState: "pending" },
    { id: "j2", session: "803", title: "Security briefing, Q1", plannedAt: now + 26 * H, ownerName: "Jon Ames", role: "moderator", state: "scheduled", stateWord: "", inviteState: "pending" },
  ];
  const zoomRows = [{ kind: "zoom", id: "zoom-99", title: "Monday check-in", start: now + 2 * D, zoomMeetingId: "9900112233", recurring: true, canSetUp: true }];
  if (empty) { sessions.length = 0; hosting.length = 0; invitedTo.length = 0; zoomRows.length = 0; }
  const isOver = (s) => s.state === "ended" || s.state === "unexpected" || s.state === "notEnded";
  const shownInvites = (s) => (invites[s.id] || []).map((i) => dress({ ...i, state: i.state !== "pending" ? i.state : s.state === "cancelled" ? "cancelled" : isOver(s) || s.state === "missed" ? "missed" : "pending" }));
  const view = (s) => ({ id: s.id, title: s.title, plannedAt: s.plannedAt || 0, state: s.state, stateWord: s.stateWord, mode: s.mode, host: s.host || null, planner: { name: ME.name }, invitedCount: (invites[s.id] || []).length, ...(s.host ? { hostSeenAt: now - 5 * MIN } : {}) });
  const upcomingItems = () => sessions.filter((s) => !s.trashed && s.plannedAt && (s.state === "scheduled" || (s.open && s.plannedAt)))
    .map((s) => ({ ...view(s), kind: "session", relation: "owner", start: s.plannedAt, invites: shownInvites(s) }))
    .concat(hosting.map((x) => ({ ...x, kind: "session", relation: "hosting", start: x.plannedAt, invites: x.invites.map(dress) })), invitedTo.map((x) => ({ ...x, kind: "session", relation: "invited", start: x.plannedAt })), zoomRows)
    .sort((a, b) => a.start - b.start);
  // People picker demo people (staged names, nobody real).
  const DEMO_RECENT = [{ name: "Meera Iyer", email: "meera@example.org" }, { name: "Tomas Berg", email: "tomas@example.org" }, { name: "Ines Duarte", email: "ines@example.org" }, { name: "Asha Rao", email: "asha@example.org" }, { name: "Ben Okafor", email: "ben@example.org" }];
  const DEMO_ORG = [{ name: "Maya Chen", email: "maya.chen@example.org", zuid: "60012345" }, { name: "Mateo Silva", email: "mateo@example.org" }, { name: "Priya Nair", email: "priya@example.org" }, { name: "Jon Ames", email: "jon@example.org" }, { name: "Lena Voss", email: "lena@example.org" }, { name: "Ravi Menon", email: "ravi@example.org" }, { name: "Ines Moreau", email: "ines.moreau@example.org" }];
  const ok = (body) => ({ status: 200, body });
  if (window.Changes) window.Changes.noStream = true;   // no EventSource in demo mode; the JSON check below answers the static snapshot
  S.me = async () => ({ ...ME });
  S.signOut = async () => { location.href = "/app/signin/"; };
  // Sent invites say when and by whom (crew-invites.md I48): a spread of times, so the list reads like a real one.
  const dress = (i, n) => ({ ...i, ...(i.mail === "sent" ? { sentAt: i.sentAt || Date.now() - (5 + (n || 0) * 37) * 60000, by: i.by || "Ada Lovelace" } : {}) });
  S.api = async (path, method, data) => {
    await new Promise((r) => setTimeout(r, 60));
    const p = path.split("?")[0];
    // Local review data for the real YouTube dialog and account card. A demo
    // upload never starts a job or contacts YouTube.
    if (p === "/api/connections/youtube/channels") return ok({ configured: true, app: { own: true, clientIdTail: "demo1234" }, channels: [{ id: "demo-channel", name: "Ada’s channel" }] });
    if (/^\/api\/library\/sessions\/\d+\/youtube$/.test(p)) return (method || "GET") === "GET" ? ok({ job: null }) : { status: 400, body: { error: "Uploads are unavailable in demo mode." } };
    if (/^\/api\/library\/sessions\/\d+\/renders$/.test(p)) return ok({ renders: [] });
    // Rename, Delete, Recently deleted (docs/specs/session-ledger.md L13 to L24): the same answers as the server.
    const live = () => sessions.filter((s) => !s.trashed);
    if (p === "/api/library/sessions" && /trashed=1/.test(path)) return ok({ sessions: sessions.filter((s) => s.trashed && s.mine).sort((x, y) => y.trashed - x.trashed).map((s) => ({ ...s, rev: s.rev || 0, trashed: new Date(s.trashed).toISOString(), purgeAt: new Date(s.trashed + 30 * D).toISOString() })) });
    if (p === "/api/library/sessions") return ok({ sessions: live().map((s) => ({ ...s, rev: s.rev || 0 })) });
    const tm = /^\/api\/library\/sessions\/(\d+)(?:\/(trash|restore))?$/.exec(p);
    if (tm && (method === "PATCH" || method === "DELETE" || (method === "POST" && tm[2]))) {
      const s = sessions.find((x) => x.id === tm[1]);
      if (!s) return { status: 404, body: { error: "not found" } };
      if (method === "PATCH") {
        if (data.plannedAt !== undefined) { Object.assign(s, { title: data.title || s.title, plannedAt: data.plannedAt, host: data.host ? { email: data.host, name: "" } : null }); return ok({ session: view(s) }); }
        if (s.trashed) return { status: 404, body: { error: "not found" } };
        if ((s.rev || 0) !== Number(data.baseRev)) return { status: 409, body: { error: "conflict", title: s.title, rev: s.rev || 0 } };
        s.title = String(data.title || "").trim().slice(0, 80) || s.title; s.rev = (s.rev || 0) + 1;
        return ok({ id: s.id, title: s.title, rev: s.rev });
      }
      if (!s.mine) return { status: 403, body: { error: "Only the owner can do that." } };
      if (method === "DELETE") { if (!s.trashed) return { status: 409, body: { error: "not_trashed" } }; sessions.splice(sessions.indexOf(s), 1); return ok({ ok: true, id: s.id }); }
      if (tm[2] === "trash") { if (!s.trashed) { s.trashed = Date.now(); s.rev = (s.rev || 0) + 1; } return ok({ id: s.id, trashed: new Date(s.trashed).toISOString(), purgeAt: new Date(s.trashed + 30 * D).toISOString(), rev: s.rev || 0 }); }
      if (s.trashed) { delete s.trashed; s.rev = (s.rev || 0) + 1; }
      return ok({ id: s.id, rev: s.rev || 0 });
    }
    // Scheduled sessions, invites and Upcoming: the same answers as the server.
    if (p === "/api/schedule/upcoming") return ok({ items: upcomingItems(), zoom: { status: "ok" } });
    if (/^\/api\/invites\/\w+\/join$/.test(p)) return ok({ code: "205236", id: "x", cohostToken: "t", role: "operator", session: "802" });
    if (p === "/api/library/sessions/schedule" && method === "POST") {
      const id = String(900 + sessions.length), host = String(data.host || "").trim();
      const row = sched(id, String(data.title || "").trim() || "Untitled session", data.plannedAt || now, [], { mode: data.mode || "stage", ...(data.zoomMeetingId ? { zoomMeetingId: data.zoomMeetingId } : {}), ...(host ? { host: { email: host, name: "" } } : {}) });
      sessions.push(row);
      const z = zoomRows.findIndex((r) => r.zoomMeetingId === data.zoomMeetingId); if (z >= 0) zoomRows.splice(z, 1);
      return ok({ session: { ...view(row), invites: [] } });
    }
    const cm = /^\/api\/library\/sessions\/(\d+)\/(cancel|invites)(?:\/(\w+)\/(resend|revoke|share-recording))?$/.exec(p);
    if (cm) {
      const s = sessions.find((x) => x.id === cm[1]); if (!s) return { status: 404, body: { error: "not found" } };
      const list = invites[s.id] || (invites[s.id] = []), at = list.findIndex((i) => i.id === cm[3]);
      if (cm[2] === "cancel") { s.state = "cancelled"; s.stateWord = "Cancelled"; return ok({ ok: true }); }
      if (cm[4] === "revoke") { list.splice(at, 1); return ok({ ok: true }); }
      if (cm[4] === "share-recording") { list[at].recordingShared = true; return ok({ ok: true, shared: true }); }
      if (cm[4] === "resend") { list[at].mail = "sent"; list[at].sentAt = Date.now(); return ok({ invite: { ...list[at], link: "http://localhost/join/#i=" + "e".repeat(64) } }); }
      if ((method || "GET") === "GET") {
        const open = s.state === "scheduled" || s.state === "live";
        return ok({ session: view(s), invites: shownInvites(s), canInvite: open && s.mode !== "meeting" ? ["operator", "moderator", "presenter"] : [], ...(isOver(s) ? { recording: { available: true, canShare: true, sessionId: s.id } } : {}) });
      }
      const email = String(data.email || "").trim().toLowerCase();
      if (!/^[^@\s]+@[^@\s]+\.[a-z]{2,}$/.test(email)) return { status: 400, body: { error: "That does not look like an email address." } };
      const added = inv("i" + Date.now(), email, data.role || "moderator", "pending", "not_set_up");
      list.push(added); return ok({ invite: { ...added, link: "http://localhost/join/#i=" + "a".repeat(64) } });
    }
    let m = /^\/api\/library\/sessions\/(\d+)(?:\/(\w+))?$/.exec(p);
    const sm = /^\/api\/library\/sessions\/(\d+)\/sections$/.exec(p);
    if (sm) {
      const list = sectionsOf(sm[1]); if (!list) return ok({ sections: [] });
      const view = () => list.map((x) => clipView({ ...x }, sm[1]));
      if (method !== "POST") return ok({ sections: view(), scope: { mode: "whole" }, canEdit: true });
      const x = list.find((y) => y.id === data.id), i = x ? list.indexOf(x) : -1;
      let touched = x;
      if (data.action === "add") { touched = { id: "s" + Math.random().toString(16).slice(2, 8), name: data.name, takeNo: data.takeNo || 1, startMs: data.startMs, endMs: null, assignee: null, source: "manual" }; list.push(touched); }
      else if (!x) return { status: 404, body: { error: "No such section." } };
      else if (data.action === "rename") x.name = data.name;
      else if (data.action === "move") { if (data.startMs !== undefined) x.startMs = data.startMs; if (data.endMs !== undefined) x.endMs = data.endMs; }
      else if (data.action === "assign") x.assignee = data.email ? { email: data.email, name: data.name || "" } : null;
      else if (data.action === "remove") list.splice(i, 1);
      list.sort((a, b) => a.startMs - b.startMs);
      list.forEach((y, j) => { const nx = list[j + 1]; if (nx && (y.endMs === null || y.endMs > nx.startMs)) y.endMs = nx.startMs; });
      return { status: data.action === "add" ? 201 : 200, body: { section: data.action === "remove" ? { id: data.id, removed: true } : clipView({ ...touched }, sm[1]), sections: view() } };
    }
    const rm = /^\/api\/library\/sessions\/(\d+)\/package\/remove$/.exec(p);
    if (rm) { const i = sessions.findIndex((x) => x.id === rm[1]); if (i >= 0) { if (sessions[i].hasPackage && sessions[i].youtubeId) { delete sessions[i].cloud; sessions[i].hasPackage = false; } else sessions.splice(i, 1); } return ok({ ok: true }); }
    if (m) {
      const s = sessions.find((x) => x.id === m[1]); if (!s) return { status: 404, body: { error: "not found" } };
      if (!m[2]) return ok(detail(s));
      if (m[2] === "preview" && SCOPES[s.id] && SCOPES[s.id].mode === "part") {
        const want = (/source=section%3A(\w+)/.exec(path) || /source=section:(\w+)/.exec(path) || [])[1], x = (sectionsOf(s.id) || []).find((y) => y.id === want && SCOPES[s.id].sections.includes(y.id));
        if (!x) return { status: 403, body: { error: "This session was shared with you in part.", code: "section_only" } };
        if (s.id === "503") return { status: 404, body: { error: "That part is being prepared.", code: "clip_pending" } };
        return ok({ kind: "section", source: "section:" + x.id, name: x.id + "-1.mp4", type: "video/mp4", size: 150156, url: "/app/demo-clip.mp4", expiresAt: Date.now() + 3600000, maybeUnplayable: false, clipStartMs: Math.max(0, x.startMs - 1200), startMs: x.startMs, endMs: x.endMs, section: { id: x.id, name: x.name } });
      }
      if (m[2] === "preview" && s.id === "302" && /[?&]take=2/.test(path) && /novideo/.test(location.search)) return { status: 404, body: { error: "no", code: "no_take_video", takes: [{ no: 1, inCloud: true }, { no: 2, inCloud: false }] } };
      if (m[2] === "preview" && s.id === "302" && /[?&]take=\d/.test(path)) { const tn = Number((/take=(\d+)/.exec(path) || [])[1]) || 1; return ok({ kind: "recording", takeNo: tn, takes: [{ no: 1, inCloud: true }, { no: 2, inCloud: !/novideo/.test(location.search) }], name: "Demo clip.mp4", type: "video/mp4", size: 150156, url: "/app/demo-clip.mp4", expiresAt: Date.now() + 3600000, maybeUnplayable: false, timeMap: null }); }
      if (m[2] === "preview") return s.cloud && s.cloud.ready ? ok({ kind: "recording", name: "Demo clip.mp4", type: "video/mp4", size: 150156, url: "/app/demo-clip.mp4", expiresAt: Date.now() + 3600000, maybeUnplayable: false }) : { status: 404, body: { error: "no", code: "no_package" } };
      if (m[2] === "package") return ok({ package: s.cloud ? { title: s.title, ready: s.cloud.ready, state: s.cloud.state, canEdit: s.canEdit } : null, versions: s.cloud ? versions.slice(0, s.cloud.versions || (s.id === "101" ? 3 : 0)) : [] });
      if (m[2] === "share") {
        const list = people[s.id] || (people[s.id] = []), at = list.findIndex((x) => x.email === data.email);
        const sc = data.scope && data.scope.mode !== "whole" ? { mode: "sections", video: data.scope.video === "whole" ? "whole" : "part", sections: data.scope.sections || [] } : null;
        if (sc && data.role === "edit") return { status: 400, body: { error: "Section sharing is for Can view." } };
        if (sc && !sc.sections.length) return { status: 400, body: { error: "Pick at least one section." } };
        const row = { email: data.email, role: data.role === "edit" ? "editor" : "invited", canEdit: data.role === "edit", scope: sc || (at >= 0 && !data.scope ? list[at].scope : undefined) || { mode: "whole" } };
        if (at >= 0) list[at] = row; else list.push({ ...row, invitedAt: Date.now() });
        // The invite email: an address with "nomail" in it is not set up, one with "fail" fails, the rest are sent (also on "resend").
        const delivery = at >= 0 && !data.resend ? undefined : /nomail/.test(data.email) ? { email: data.email, mail: "not_set_up" } : /fail/.test(data.email) && !data.resend ? { email: data.email, mail: "failed" } : { email: data.email, mail: "sent", via: ME.email };
        return ok({ ok: true, scope: row.scope, ...(delivery ? { delivery } : {}) });
      }
      if (m[2] === "unshare") { people[s.id] = (people[s.id] || []).filter((x) => x.email !== data.email); return ok({ ok: true }); }
      if (m[2] === "video") { s.youtubeId = data.youtube ? VIDEO : ""; return ok({ ok: true, youtubeId: s.youtubeId }); }
    }
    // People picker (people-picker.md): a few recent people, a pretend organisation, and its state. #demo&org=needs_connect shows the connect row.
    if (p === "/api/directory/people") return ok({ people: {} });   // photos: demo mode keeps the initials (shared/photos.js asks nothing here)
    if (p === "/api/directory/search" || p === "/api/directory/recent") {
      const q = decodeURIComponent((/[?&]q=([^&]*)/.exec(path) || [, ""])[1]).trim().toLowerCase();
      const word = (x) => x.name.toLowerCase().split(/[\s.]+/).some((w) => w.startsWith(q));
      const hit = (x) => !q || x.name.toLowerCase().startsWith(q) || word(x) || x.email.includes(q);
      const recent = DEMO_RECENT.filter(hit).slice(0, q.length < 2 ? 8 : 5).map((x) => ({ ...x, source: "recent" }));
      if (p.endsWith("/recent")) return ok({ people: recent });
      const orgState = (/[#&]org=(\w+)/.exec(location.hash) || [, ""])[1] || (wd.connected ? "ok" : "needs_connect");
      const seen = new Set(recent.map((x) => x.email));
      const org = orgState === "ok" && q.length >= 2 ? DEMO_ORG.filter((x) => hit(x) && !seen.has(x.email)).map((x) => ({ ...x, source: "org" })) : [];
      return ok({ people: recent.concat(org).slice(0, 8), org: orgState });
    }
    if (p === "/api/account/changes") return ok({ epoch: "demo", topics: { sessions: 1, trash: 1, plans: 1, connections: 1, devices: 1 } });   // a static snapshot: nothing changes behind a demo
    if (p === "/api/account/devices") return ok({ devices: devices.map((d) => ({ ...d })) });
    m = /^\/api\/account\/devices\/(\w+)\/revoke$/.exec(p);
    if (m) { const i = devices.findIndex((d) => d.id === m[1]); if (i >= 0) devices.splice(i, 1); return ok({ ok: true }); }
    if (p === "/api/account/connections") return ok({ vaultReady: true, services: [
      { id: "zoom", name: "Zoom", connected: false, configured: true, label: "", since: 0, lastUsed: 0, comingSoon: true, ownApp: ownView("zoom") },
      { id: "youtube", name: "YouTube", connected: false, configured: true, label: "", since: 0, lastUsed: 0, comingSoon: true, ownApp: ownView("youtube") },
      { id: "workdrive", name: "WorkDrive", connected: wd.connected, configured: true, label: wd.connected ? "Zoho WorkDrive · IN" : "", since: wd.connected ? now - 9 * D : 0, lastUsed: 0, comingSoon: false, ownApp: null }] });
    m = /^\/api\/account\/connections\/(zoom|youtube)\/own-app(\/remove)?$/.exec(p);
    if (m) {
      if (m[2]) own[m[1]] = {};
      else for (const [k, v] of Object.entries((data && data.fields) || {})) { if (v) own[m[1]][k] = v; else delete own[m[1]][k]; }
      return ok(m[2] ? { ok: true } : { ownApp: ownView(m[1]) });
    }
    if (p === "/api/workdrive/status") return ok(wd);
    if (p === "/api/workdrive/disconnect") { wd = { configured: true, connected: false }; return ok({ ok: true }); }
    if (p === "/api/workdrive/connect") { wd = { configured: true, connected: true }; return ok({ url: "about:blank" }); }
    return { status: 404, body: { error: "not found" } };
  };
})();
