// Demo mode of the web app (localhost only, open /app/#demo): a pretend account with sample sessions, so every page can be looked at without a server.
// Session 302 plays the sample clip (demo-clip.mp4, a generated test pattern; no footage of anyone) in the cloud video player. It replaces S.me, S.api and S.signOut; nothing here is ever loaded on a real address (shell.js asks AppRules.demoMode first).
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const H = 3600000, D = 24 * H, now = Date.now();
  const ME = { signedIn: true, userId: "1", email: "ada@example.org", name: "Ada Lovelace" };
  const VIDEO = "M7lc1UVf-VE";   // YouTube's own IFrame API demo video

  const sessions = [
    { id: "101", title: "Quarterly product review", started: now - 2 * H, ended: now - 1 * H + 12 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: VIDEO, crew: [{ name: "Meera Iyer", role: "operator" }, { name: "Tomas Berg", role: "moderator" }], crewCount: 2, noteCount: 6, questionCount: 9, hasPackage: true, canEdit: true, sharedCount: 3, cloud: { key: "quarterly-review", folderId: "DEMOFOLDER0", ready: true, state: "canceled", percent: null, updating: true, size: 8100000000, lengthSeconds: 4320, updated: now - 40 * 60000, versions: 3 } },
    { id: "102", title: "Onboarding workshop: week 3", started: now - 1 * D - 3 * H, ended: now - 1 * D - 2 * H + 20 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [{ name: "Tomas Berg", role: "moderator" }], crewCount: 1, noteCount: 3, questionCount: 4 },
    { id: "103", title: "All-hands, December", started: now - 6 * D, ended: now - 6 * D + 95 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: VIDEO, crew: [{ name: "Meera Iyer", role: "operator" }, { name: "Priya Nair", role: "moderator" }, { name: "Jon Ames", role: "moderator" }], crewCount: 3, noteCount: 12, questionCount: 21 },
    { id: "104", title: "Customer panel: retail", started: now - 12 * D, ended: now - 12 * D + 48 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0 },
    { id: "201", title: "Design critique with the Lisbon team", started: now - 3 * D, ended: now - 3 * D + 62 * 60000, owner: { name: "Meera Iyer" }, mine: false, role: "editor", youtubeId: VIDEO, crew: [{ name: "Ada Lovelace", role: "moderator" }], crewCount: 1, hasPackage: true, canEdit: true, cloud: { key: "", folderId: "", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/critique.svg", size: 4800000000, lengthSeconds: 3720, updated: now - 2 * D, versions: 2 } },
    { id: "301", title: "Studio rehearsal: take 2 (saved from the Mac)", started: now - 4 * D, ended: now - 4 * D + 41 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: true, canEdit: true, sharedCount: 0, cloud: { key: "studio-take-2", folderId: "DEMOFOLDER1", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/studio.svg", size: 3400000000, lengthSeconds: 2460, updated: now - 4 * D + 2 * H, versions: 0 } },
    { id: "302", title: "Launch keynote edit", started: now - 8 * D, ended: now - 8 * D + 58 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [{ name: "Meera Iyer", role: "operator" }], crewCount: 1, noteCount: 6, questionCount: 4, hasPackage: true, canEdit: true, sharedCount: 2, cloud: { key: "launch-keynote", folderId: "DEMOFOLDER2", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/keynote.svg", size: 5200000000, lengthSeconds: 3480, updated: now - 40 * 60000, versions: 3 } },
    { id: "303", title: "Workshop recording: Lisbon", started: now - 9 * D, ended: now - 9 * D + 75 * 60000, owner: { name: "Meera Iyer" }, mine: false, role: "invited", youtubeId: "", crew: [], crewCount: 0, hasPackage: true, canEdit: false, cloud: { key: "", folderId: "", ready: true, state: "ready", percent: null, thumb: "/app/demo-thumbs/workshop.svg", size: 2100000000, lengthSeconds: 4500, updated: now - 2 * D, versions: 1 } },
    { id: "401", title: "Weekly standup (uploading from the Mac)", started: now - 30 * 60000, ended: now - 5 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true, sharedCount: 0, cloud: { key: "standup", folderId: "DEMOFOLDER4", ready: false, state: "uploading", percent: 42, size: 0, lengthSeconds: 1500, updated: now - 60000, versions: 0 } },
    { id: "402", title: "Workshop dry run (upload canceled)", started: now - 2 * D, ended: now - 2 * D + 52 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true, sharedCount: 0, cloud: { key: "dry-run", folderId: "DEMOFOLDER5", ready: false, state: "canceled", percent: null, size: 0, lengthSeconds: 3120, updated: now - 2 * D, versions: 0 } },
    { id: "403", title: "Interview recording (upload did not finish)", started: now - 5 * D, ended: now - 5 * D + 33 * 60000, owner: { name: "Ada Lovelace" }, mine: true, role: "owner", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: true, sharedCount: 0, cloud: { key: "interview", folderId: "DEMOFOLDER6", ready: false, state: "stale", percent: null, size: 0, lengthSeconds: 1980, updated: now - 5 * D, versions: 0 } },
    { id: "202", title: "Security briefing", started: now - 20 * D, ended: now - 20 * D + 35 * 60000, owner: { name: "Jon Ames" }, mine: false, role: "invited", youtubeId: "", crew: [], crewCount: 0, hasPackage: false, canEdit: false },
  ];
  const people = { 101: [{ email: "ada@example.org", role: "owner", canEdit: true }, { email: "meera@example.org", role: "crew", canEdit: false }, { email: "tomas@example.org", role: "editor", canEdit: true }, { email: "ines@example.org", role: "invited", canEdit: false }] };
  people[301] = [{ email: "ada@example.org", role: "owner", canEdit: true }];
  people[302] = [{ email: "ada@example.org", role: "owner", canEdit: true }, { email: "meera@example.org", role: "editor", canEdit: true }, { email: "ines@example.org", role: "invited", canEdit: false }];
  const devices = [{ id: "d1", name: "Ada’s MacBook Pro", created: now - 40 * D, lastSeen: now - 2 * H, current: false }, { id: "d2", name: "Studio Mac mini", created: now - 12 * D, lastSeen: now - 5 * D, current: false }];
  let wd = { configured: true, connected: true };

  const NOTES = [["Meera Iyer", "operator", "Intro landed well. Slides in sync.", 22, { "👍": 2 }], ["Tomas Berg", "moderator", "Question about pricing tiers, pick up after the demo.", 140, { "👍": 1 }], ["Meera Iyer", "operator", "Camera two is soft here, fix before the recording is shared.", 305, {}], ["Tomas Berg", "moderator", "Great answer on the roadmap.", 612, { "❤️": 3 }], ["Meera Iyer", "operator", "Cut this part from the highlights.", 905, {}], ["Tomas Berg", "moderator", "Wrap-up: three action items, owners named.", 1480, { "👍": 4 }]];
  const QS = [["Sam", "Will the new tier include audience polls?", 3, "answered"], ["", "Is the recording available afterwards?", 5, "answered"], ["Priya", "How do crew members get in?", 2, "new"], ["", "Can we use our own logo on the stage?", 1, "new"], ["Jon", "What happens if the Wi-Fi drops mid-session?", 4, "answered"], ["", "Does it work with Teams?", 0, "new"], ["Lena", "Any plan for Windows?", 6, "new"], ["", "Where do the notes go?", 1, "answered"], ["Ravi", "Can viewers react with emoji?", 2, "answered"]];
  function detail(s) {
    const t0 = s.started;
    const bare = ["104", "202", "301", "303", "401", "402", "403"].includes(s.id);
    const notes = bare ? [] : NOTES.slice(0, s.noteCount || 4).map((n, i) => ({ id: "n" + i, by: n[0], role: n[1], text: n[2], at: t0 + n[3] * 1000, take: s.youtubeId || s.id === "102" ? n[3] : s.id === "302" ? Math.round(n[3] / 18) : null, reactions: n[4] }));
    const questions = bare ? [] : QS.slice(0, s.questionCount || 5).map((q, i) => ({ id: "q" + i, text: q[1], name: q[0], votes: q[2], status: q[3], at: t0 + (90 + i * 160) * 1000 }));
    const len = Math.round((s.ended - s.started) / 10000), buckets = [];
    if (!bare) for (let i = 3; i < len; i += 1 + (i * 7) % 5) buckets.push({ t: t0 + i * 10000, take: i * 10, n: 1 + ((i * 13) % 9) + (i > len / 2 && i < len / 2 + 6 ? 14 : 0) });
    const total = buckets.reduce((a, b) => a + b.n, 0);
    const you = s.mine ? "owner" : s.role;
    return {
      session: { ...s, crew: s.crew, you: { role: you } }, notes, questions, canShare: s.mine || s.id === "201",
      messages: s.id === "101" ? [{ id: "m1", from: "Meera Iyer", to: "Ada Lovelace", text: "Ready when you are. Chat is quiet so far.", at: t0 - 120000 }, { id: "m2", from: "Ada Lovelace", to: "Meera Iyer", text: "Go ahead and start the stage.", at: t0 - 90000 }] : [],
      reactions: { total, byEmoji: total ? { "👏": Math.round(total * 0.5), "❤️": Math.round(total * 0.3), "👍": Math.round(total * 0.2) } : {}, buckets },
      people: s.mine || s.id === "201" ? (people[s.id] || people[s.id === "301" ? 301 : 101]).map((p) => ({ ...p })) : undefined,
    };
  }
  const versions = [{ id: "v3", name: "Trim intro, fix camera two", by: "Meera Iyer", at: now - 40 * 60000, size: 5200 }, { id: "v2", name: "Captions added", by: "Tomas Berg", at: now - 1 * H - 20 * 60000, size: 4800 }, { id: "v1", name: "First cut", by: "Ada Lovelace", at: now - 90 * 60000, size: 4100 }];

  const ok = (body) => ({ status: 200, body });
  S.me = async () => ({ ...ME });
  S.signOut = async () => { location.href = "/app/signin/"; };
  S.api = async (path, method, data) => {
    await new Promise((r) => setTimeout(r, 60));
    const p = path.split("?")[0];
    if (p === "/api/library/sessions") return ok({ sessions: sessions.map((s) => ({ ...s })) });
    let m = /^\/api\/library\/sessions\/(\d+)(?:\/(\w+))?$/.exec(p);
    const rm = /^\/api\/library\/sessions\/(\d+)\/package\/remove$/.exec(p);
    if (rm) { const i = sessions.findIndex((x) => x.id === rm[1]); if (i >= 0) { if (sessions[i].hasPackage && sessions[i].youtubeId) { delete sessions[i].cloud; sessions[i].hasPackage = false; } else sessions.splice(i, 1); } return ok({ ok: true }); }
    if (m) {
      const s = sessions.find((x) => x.id === m[1]); if (!s) return { status: 404, body: { error: "not found" } };
      if (!m[2]) return ok(detail(s));
      if (m[2] === "preview") return s.cloud && s.cloud.ready ? ok({ kind: "recording", name: "Demo clip.mp4", type: "video/mp4", size: 150156, url: "/app/demo-clip.mp4", expiresAt: Date.now() + 3600000, maybeUnplayable: false }) : { status: 404, body: { error: "no", code: "no_package" } };
      if (m[2] === "package") return ok({ package: s.cloud ? { title: s.title, ready: s.cloud.ready, state: s.cloud.state, canEdit: s.canEdit } : null, versions: s.cloud ? versions.slice(0, s.cloud.versions || (s.id === "101" ? 3 : 0)) : [] });
      if (m[2] === "share") { const list = people[s.id] || (people[s.id] = []); if (!list.some((x) => x.email === data.email)) list.push({ email: data.email, role: data.role === "edit" ? "editor" : "invited", canEdit: data.role === "edit" }); return ok({ ok: true }); }
      if (m[2] === "unshare") { people[s.id] = (people[s.id] || []).filter((x) => x.email !== data.email); return ok({ ok: true }); }
      if (m[2] === "video") { s.youtubeId = data.youtube ? VIDEO : ""; return ok({ ok: true, youtubeId: s.youtubeId }); }
    }
    if (p === "/api/account/devices") return ok({ devices: devices.map((d) => ({ ...d })) });
    m = /^\/api\/account\/devices\/(\w+)\/revoke$/.exec(p);
    if (m) { const i = devices.findIndex((d) => d.id === m[1]); if (i >= 0) devices.splice(i, 1); return ok({ ok: true }); }
    if (p === "/api/workdrive/status") return ok(wd);
    if (p === "/api/workdrive/disconnect") { wd = { configured: true, connected: false }; return ok({ ok: true }); }
    if (p === "/api/workdrive/connect") { wd = { configured: true, connected: true }; return ok({ url: "about:blank" }); }
    return { status: 404, body: { error: "not found" } };
  };
})();
