// /app/session/?id=<id>: one saved session (docs/specs/accounts.md A5, A6, A7; workdrive-sharing.md W90 to W92). Header with people and Share; the video on the
// left (YouTube IFrame API, so a note can seek it; with no YouTube video, the cloud copy in an HTML5 <video> through the server's preview stream); on the right Timeline, Clips, Questions, Notes, Messages (only my chats) and Reactions; versions if the session is a package. Under the video sits the timeline (timeline.js, docs/specs/session-timeline.md): clips, questions, notes and reactions on one clock, every item linked both ways with the lists.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;
  const id = new URLSearchParams(location.search).get("id") || "";
  let ctx = null, d = null, full = null, take = 1, vid = null, player = null, playerReady = false, tickTimer = 0, nowItems = [], lastHit = null, passed = false, activeTab = "timeline", versions = null;
  // Sections (docs/specs/sections.md): `sec` is the section helper (sections.js); `partId` the section a part-mode viewer is watching; `span` its start, end and the clip's lead.
  let sec = null, partId = "", span = null, partTimer = 0, shareOpen = null;
  const partOn = () => R.isPart(d);
  const partStartSec = () => (partOn() && span ? span.startMs / 1000 : 0);
  // Takes (live-truth.md D): `full` is the whole detail, `d` what the page shows (one take's items when the session has several recordings and a recording plays).
  const applyTake = () => { d = full && R.perTake(full, preview) ? R.forTake(full, take) : full; };
  let pickerBox = null;
  function drawPicker() {
    if (!pickerBox) return;
    pickerBox.replaceChildren();
    if (!full || !R.perTake(full, preview) || viewSource) return;
    const seg = el("div", { class: "seg takepick", role: "group", "aria-label": "Recording" });
    for (const n of R.takeNos(full)) {
      const b = el("button", { type: "button", "aria-pressed": n === take ? "true" : "false" }, R.takeLabel(n));
      b.addEventListener("click", () => { if (n === take) return; take = n; selected = null; rendersInfo = null; try { const u = new URL(location.href); u.searchParams.set("take", String(n)); history.replaceState(null, "", u); } catch (_) {} applyTake(); render(); });
      seg.append(b);
    }
    pickerBox.append(el("div", { class: "tools" }, seg));
  }
  const canSeekNow = () => partOn() || R.videoSource(d.session) !== "none";
  let preview = null, viewSource = "", mapState = { map: null, mode: "identity" }, noticeBox = null, wdConnected, tl = null, model = null, selected = null, stopAt = null, stopFrom = 0, durTimer = 0, lastDur = 0, tabSelect = null;

  // ---- the YouTube player (IFrame API from www.youtube.com, the frame itself from youtube-nocookie.com). Without the API the plain embed still plays; notes just do not seek.
  let apiPromise = null, notRecorded = false;
  const youtubeApi = () => {
    if (window.YT && window.YT.Player) return Promise.resolve();
    if (!apiPromise) apiPromise = new Promise((ok, no) => {
      const prev = window.onYouTubeIframeAPIReady;
      window.onYouTubeIframeAPIReady = () => { if (prev) prev(); ok(); };
      const s = document.createElement("script"); s.src = "https://www.youtube.com/iframe_api"; s.onerror = () => { apiPromise = null; no(new Error("youtube")); };
      document.head.append(s); setTimeout(() => no(new Error("slow")), 12000);
    });
    return apiPromise;
  };
  function mountPlayer(host, videoId) {
    stopTick(); player = null; playerReady = false;
    // Our own frame: the site sends no referrer anywhere, and YouTube refuses an embed that does not say which site it is on (Error 153).
    // So this one frame sends the origin only (never the path), and the IFrame API attaches to it.
    const src = "https://www.youtube-nocookie.com/embed/" + encodeURIComponent(videoId) + "?enablejsapi=1&rel=0&playsinline=1&modestbranding=1&origin=" + encodeURIComponent(location.origin);
    const slot = el("iframe", { src, title: "Session video", allow: "encrypted-media; picture-in-picture", allowfullscreen: true, referrerpolicy: "strict-origin-when-cross-origin", width: "100%", height: "100%" });
    host.append(slot);
    youtubeApi().then(() => {
      player = new window.YT.Player(slot, {
        events: {
          onReady: () => { playerReady = true; watchDuration(); },
          onStateChange: (e) => { if (e.data === 1) startTick(); else stopTick(); },
        },
      });
    }).catch(() => {});   // without the API the frame still plays; notes just do not seek
  }

  // ---- the cloud copy: an HTML5 <video> on this server's own preview stream (packages.js; W127 to W131). Same timeline behaviour as YouTube.
  let cloudNote = "";   // why the cloud video cannot play, once known
  function mountCloud(host) {
    stopTick(); player = null; playerReady = false; vid = null; cloudNote = ""; preview = null;
    const frame = el("div", { class: "frame" }); host.append(frame);
    const say = (title, text, extra) => { frame.replaceChildren(el("div", { class: "vmsg", role: "status" }, el("b", null, title), text ? el("p", null, text) : null, extra || null)); };
    const macBtn = () => editButton("btn primary");
    const unplayable = () => { vid = null; stopTick(); cloudNote = R.UNPLAYABLE; say("This recording can’t play in the browser", canEditInApp() ? "Open it in Greenroom." : "Ask " + hostName() + " for edit access to open it in Greenroom.", macBtn()); };
    say("Loading the video…", "");
    const ask = () => S.api("/api/library/sessions/" + encodeURIComponent(id) + "/preview" + R.previewQuery(R.hasTakes(full) && !partOn() ? take : 0, viewSource, partOn() ? partId : ""));
    const attach = (p) => {
      if (!R.canPlayHere(p.type, (t) => document.createElement("video").canPlayType(t))) { unplayable(); return; }
      const v = el("video", { controls: true, playsinline: true, preload: "metadata", "aria-label": "Session video" });
      if (p.poster) v.poster = p.poster;
      let expires = p.expiresAt, retried = false;
      preview = p; lastDur = -1; { const before = d; applyTake(); if (d !== before) { drawPicker(); refreshModel(true); } }   // the map of THIS video places the items (time-maps.md TM16)
      if (partOn()) { const x = R.partChoices(d).find((c) => c.id === partId); span = x ? R.partSpan(x, p) : null; v.addEventListener("loadedmetadata", () => { if (span && span.lead > 0 && v.currentTime < span.lead) v.currentTime = span.lead; }, { once: true }); }
      v.src = p.url;
      v.addEventListener("loadedmetadata", refreshModel); v.addEventListener("durationchange", refreshModel); v.addEventListener("play", startTick); v.addEventListener("pause", stopTick); v.addEventListener("ended", stopTick); v.addEventListener("seeked", markNow);
      v.addEventListener("error", async () => {
        const code = v.error ? v.error.code : 0;
        // The address ran out (or the network blinked): ask for a fresh one once and carry on from where it was. Anything else is a file this browser cannot read.
        if (!retried && (code === 2 || code === 4 || R.previewStale(expires, Date.now()))) {
          retried = true; const at = v.currentTime, wasPlaying = !v.paused;
          const r = await ask();
          if (r.status === 200 && r.body.url) { expires = r.body.expiresAt; v.src = r.body.url; v.addEventListener("loadedmetadata", () => { if (at) v.currentTime = at; if (wasPlaying) { const pr = v.play(); if (pr && pr.catch) pr.catch(() => {}); } }, { once: true }); v.load(); return; }
        }
        unplayable();
      });
      frame.replaceChildren(v); vid = v;
    };
    ask().then((r) => {
      if (r.status === 200 && r.body.url) { attach(r.body); return; }
      if (partOn()) {
        const x = R.partChoices(d).find((c) => c.id === partId), st = R.partState(r.status, r.body);
        cloudNote = st === "pending" ? R.partPending(x) : "This part can’t be played right now.";
        say(st === "pending" ? R.partPending(x) : "This part isn’t available", st === "pending" ? "Their feedback is below. The video appears here by itself." : (r.body && r.body.error) || "Reload to try again.");
        if (st === "pending") { clearTimeout(partTimer); partTimer = setTimeout(() => { if (frame.isConnected) { span = null; mountCloudAgain(); } }, R.PART_POLL_MS); }
        return;
      }
      if (r.body && r.body.code === "no_take_video") { preview = null; applyTake(); drawPicker(); cloudNote = R.takeOnMacOnly(take); say(R.takeOnMacOnly(take), "Its feedback and questions are listed here. Open the session in Greenroom to watch it.", d.session.cloud && d.session.cloud.ready ? macBtn() : null); refreshModel(true); return; }
      cloudNote = "There is no video to play yet.";
      // CW5: a connection problem says whose it is. Yours: a Connect button that brings you back here. The owner's: words only, and the owner has been told.
      const need = R.connectPrompt(r.body, hostName());
      if (need) { say("Video not available", need.text, need.action ? el("a", { class: "btn primary", href: connectHref() }, need.action) : (d.session.cloud && d.session.cloud.ready ? macBtn() : null)); return; }
      if (r.body && r.body.code === "not_recorded") { notRecorded = true; cloudNote = "Nothing was recorded."; say("Nothing was recorded", "Recording was never started in this session, so there is no video, feedback or questions.", null); const none = document.getElementById("cloudNone"); if (none) none.textContent = "Nothing was recorded, so there is no feedback or questions."; return; }
      const why = r.body && r.body.code === "no_video" ? "This cloud copy has no video the browser can play." : "Couldn’t load the video. Reload to try again.";
      say("Video not available", why, d.session.cloud && d.session.cloud.ready ? macBtn() : null);
    });
  }
  let partHost = null;
  function mountCloudAgain() { if (partHost && partHost.isConnected) { partHost.replaceChildren(); mountCloud(partHost); } }
  const startTick = () => { stopTick(); tickTimer = setInterval(markNow, 250); };
  const stopTick = () => { clearInterval(tickTimer); tickTimer = 0; };
  const ready = () => !!vid || (!!player && playerReady && !!player.getCurrentTime);
  const nowTime = () => (vid ? (partOn() && span ? R.partNow(vid.currentTime, span) : vid.currentTime) : player.getCurrentTime());
  const videoDuration = () => { try { if (partOn() && span) return span.len; if (vid) return Number.isFinite(vid.duration) ? vid.duration : 0; if (player && playerReady && player.getDuration) return Number(player.getDuration()) || 0; } catch (_) {} return 0; };
  const pauseVideo = () => { if (vid) vid.pause(); else if (player && playerReady) player.pauseVideo(); };
  const playVideo = () => { if (vid) { const p = vid.play(); if (p && p.catch) p.catch(() => {}); } else if (player && playerReady) player.playVideo(); };
  const isPlaying = () => (vid ? !vid.paused : !!(player && playerReady && player.getPlayerState && player.getPlayerState() === 1));
  // YouTube only knows its length a moment after it is ready: look until it does, then draw the timeline on the real length.
  function watchDuration() { clearInterval(durTimer); let n = 0; durTimer = setInterval(() => { refreshModel(); if (videoDuration() > 0 || ++n > 40) clearInterval(durTimer); }, 500); }
  function markNow() {
    if (!ready()) return;
    if (vid && partOn() && span) {   // inside a section: stop at its end, never show what lies before it
      if (R.partAtEnd(vid.currentTime, span) && !vid.paused) { vid.pause(); vid.currentTime = span.lead + span.len; }
      else if (R.partBefore(vid.currentTime, span)) vid.currentTime = span.lead;
    }
    const t = nowTime();
    if (tl) tl.setTime(t);
    // "Play this section": the video stops when it reaches the end of the range (within a quarter second), or when it was taken somewhere else.
    if (stopAt !== null) {
      if (t >= stopAt - 0.05) { const end = stopAt; stopAt = null; pauseVideo(); if (tl) tl.setTime(end); } else if (t < stopFrom - 1 || t > stopAt + 1) stopAt = null;
    }
    // One row is lit at a time: the one picked, until the video plays on to another row; then the one playing.
    const hit = t < 0.05 && !isPlaying() ? null : R.nowRow(nowItems, t, selected), key = hit ? hit.ref || hit.seek : null;
    if (key !== lastHit) { lastHit = key; if (hit && hit.ref !== selected && isPlaying()) { passed = true; markList(false); } }
    const held = !!document.querySelector("#tabpanel .item.sel");
    for (const x of nowItems) x.node.classList.toggle("now", x === hit && !held);
  }
  // `o.scrub`: a drag on the timeline moves the video without starting it. Anything else (an item, a list row) jumps and plays.
  function seek(sec, o) {
    const scrub = !!(o && o.scrub);
    if (!(o && o.keepStop)) stopAt = null;
    if (vid || cloudNote) {
      if (cloudNote) { if (!scrub) Sh.toast(cloudNote); return; }
      if (vid.readyState === 0 && !vid.currentSrc) { if (!scrub) Sh.toast("The video is still loading."); return; }
      vid.currentTime = partOn() && span ? R.partSeek(sec, span) : sec; if (!scrub) playVideo(); markNow(); return;
    }
    if (!player || !playerReady) { if (!scrub) Sh.toast(R.videoSource(d.session) === "none" ? "There is no video to jump in yet." : "The video is still loading."); return; }
    player.seekTo(sec, true); if (!scrub) player.playVideo(); if (tl) tl.setTime(sec);
  }
  function playSection(start, end) { seek(start, { keepStop: true }); stopFrom = start; stopAt = end; playVideo(); }
  function togglePlay() { if (!ready()) { Sh.toast(cloudNote || "The video is still loading."); return; } if (isPlaying()) pauseVideo(); else playVideo(); }

  // ---- the timeline under the video: one model of everything with a place in the video, rebuilt when the real length is known
  // The options every list and the timeline build their items with: the video's duration and its time map (or the faded flag).
  const listOpts = (dur) => ({ ...(dur > 0 ? { duration: dur } : {}), ...(mapState.map ? { map: mapState.map } : {}), ...(mapState.mode === "unknown" ? { unknown: true } : {}) });
  // Under the timeline: what the edit did to the items, and the way to the recording where the clock is the take's own (TM17, TM18).
  function watchSource(src) { viewSource = src; selected = null; if (partHost && partHost.isConnected) { partHost.replaceChildren(); mountCloud(partHost); } }
  function drawNotice() {
    if (!noticeBox) return;
    const lines = [];
    if (viewSource === "recording") lines.push(["You are watching the recording.", "Back to the edited video", ""]);
    else if (model && model.warning) lines.push([model.warning, "Watch the recording", "recording"]);
    else if (model && model.cutCount) lines.push([R.plural(model.cutCount, "item") + (model.cutCount === 1 ? " was" : " were") + " cut from this version.", "Watch in the recording", "recording"]);
    noticeBox.replaceChildren(...lines.map(([text, label, src]) => { const b = el("button", { class: "btn small", type: "button" }, label); b.addEventListener("click", () => watchSource(src)); return el("p", { class: "tl-notice", role: "status" }, el("span", null, text + " "), vid || preview ? b : null); }));
    noticeBox.hidden = !lines.length;
  }
  function refreshModel(force) {
    if (!tl || !d) return;
    const dur = videoDuration();
    if (!force && model && Math.abs(dur - lastDur) < 1 && (dur === 0) === (lastDur === 0)) return;
    lastDur = dur;
    let buckets = d.reactions && d.reactions.buckets;
    if (partOn()) {
      // A part viewer's timeline is the picked section alone: time 0 is its start.
      const x = R.partChoices(d).find((c) => c.id === partId), sp = x ? R.partSpan(x, span ? { startMs: span.startMs, endMs: span.endMs, clipStartMs: span.clipStartMs } : null) : null;
      if (sp && sp.len > 0) { model = R.clipModel(d, R.viewerScope(d), { id: x.id, takeNo: x.takeNo, startMs: sp.startMs, endMs: sp.endMs, lead: span ? span.lead : sp.lead }); buckets = R.clipBuckets(buckets, sp); }
      else model = R.buildModel(d, {});
    } else {
      // The map of the video shown (its own, the recording's, or none for an old edit): every item is looked up in it.
      mapState = R.resolveMap(vid ? preview : null, dur, d.recording && Number(d.recording.length) > 0 ? Number(d.recording.length) : 0);
      model = R.buildModel(d, listOpts(dur));
      buckets = R.mapBuckets(buckets, mapState.map);
    }
    drawNotice();
    tl.setModel(model, d.reactions && d.reactions.total ? R.heat(buckets, model.duration) : null);
    if (selected) tl.select(selected, null);
    tl.setTime(ready() ? nowTime() : 0);
    if (tabSelect) tabSelect(activeTab, false);
  }
  function timelinePanel() {
    const m0 = R.buildModel(d, {});
    if (!m0.items.length && !(sec && sec.plan.canAdd) && !(d.reactions && d.reactions.total)) { tl = null; model = null; return null; }
    const plan = R.sectionEditPlan(d.session.you.role, d.canShare);
    tl = window.GreenroomTimeline.create({ seek, toggle: togglePlay, playSection, onSelect: (ref, mark) => selectRef(ref, mark), canSeek: canSeekNow(),
      canEditSections: plan.canEdit && !partOn() && !!sec, sectionMove: (sid, edge, secs) => sec && sec.move(sid, edge, secs), sectionAct: (k, it) => sec && sec.act(k, it), sectionActions: (it) => (sec ? sec.actions(it) : []),
      barExtra: () => (sec && plan.canAdd && !partOn() ? sec.barExtra() : null) });
    noticeBox = el("div", { class: "tl-notices", hidden: true });
    lastDur = -1; model = null; refreshModel();
    return el("div", { class: "tl-wrap" }, tl.el, noticeBox);
  }
  // Select an item (from the timeline, a list row or a chip): both sides light up and the list scrolls to it. null clears.
  // `fromList`: the row is already under the pointer, so the list stays still.
  function selectRef(ref, mark, fromList) {
    selected = ref; passed = false;
    if (tl) tl.select(ref, mark);
    markList(!fromList);
    markNow();
  }
  function markList(scroll) {
    const panel = document.getElementById("tabpanel"); if (!panel) return;
    let node = selected ? panel.querySelector('[data-ref="' + selected + '"]') : null;
    if (selected && !node && tabSelect) { tabSelect("timeline", false); node = document.getElementById("tabpanel").querySelector('[data-ref="' + selected + '"]'); }
    for (const n of document.querySelectorAll("#tabpanel .item.sel")) n.classList.remove("sel");
    if (node && !passed) { node.classList.add("sel"); if (scroll) node.scrollIntoView({ block: "nearest" }); }
  }

  // A saved cloud session with no live room: no notes, questions or video to show.
  const cloudOnly = () => R.cloudOnly({ ...d.session, noteCount: d.notes.length, questionCount: d.questions.length, crewCount: (d.session.crew || []).length, chatCount: (d.chat || []).length });

  // ---- the header and Share
  const heading = (text) => el("h2", null, text);
  function people() {
    const list = [{ name: d.session.owner.name || "Host", email: "" }].concat((d.session.crew || []).map((c) => ({ name: c.name })));
    return list;
  }
  // ---- Edit in Greenroom (W152 to W155). The page never edits: this opens the Mac app on this session, or says what is missing.
  const hostName = () => (d.session.owner && d.session.owner.name) || "the host";
  // Connect when needed (docs/specs/connect-when-needed.md): every connect from this page comes back to this page (next).
  const sessionNext = () => "/app/session/?id=" + encodeURIComponent(id);
  const connectHref = () => "/api/workdrive/connect?next=" + encodeURIComponent(sessionNext());   // a plain link: same tab, the result page brings the person back
  const canEditInApp = () => ["owner", "editor"].includes(d.session.you.role);
  function editButton(cls) {
    if (!canEditInApp()) return null;   // Can view: no edit button anywhere on the page
    if (d.session.you.role !== "owner" && wdConnected === false) return el("a", { class: cls, href: connectHref() }, "Connect WorkDrive to edit");
    const a = el("a", { class: cls, href: R.openInMacLink(d.session.id), "data-edit": "greenroom" }, "Edit in Greenroom");
    a.addEventListener("click", (e) => { e.preventDefault(); startEdit(a); });
    return a;
  }
  let downloadUrl = R.RELEASES_LATEST, downloadAsked = false;
  function askDownload() {
    if (downloadAsked || !window.fetch) return; downloadAsked = true;
    fetch("https://api.github.com/repos/Sibhimanyu/greenroom/releases?per_page=15", { headers: { Accept: "application/vnd.github+json" } })
      .then((r) => (r.ok ? r.json() : null)).then((rel) => { downloadUrl = R.pickDownload(rel); for (const b of document.querySelectorAll("a[data-download]")) b.href = downloadUrl; }).catch(() => {});
  }
  function startEdit(opener) {
    const platform = R.platformOf(navigator.userAgent, navigator.maxTouchPoints);
    if (R.editRoute(platform) === "needs-mac") { needsMacDialog(opener); return; }
    askDownload();
    const seen = { hidden: false, blurred: false };
    const onHide = () => { if (document.hidden) seen.hidden = true; }, onBlur = () => { seen.blurred = true; }, onFocus = () => { seen.blurred = false; };
    document.addEventListener("visibilitychange", onHide); window.addEventListener("blur", onBlur); window.addEventListener("focus", onFocus);
    Sh.toast("Opening Greenroom…");
    const frame = el("iframe", { src: R.openInMacLink(d.session.id), hidden: true, title: "" });
    document.body.append(frame);
    setTimeout(() => {
      document.removeEventListener("visibilitychange", onHide); window.removeEventListener("blur", onBlur); window.removeEventListener("focus", onFocus);
      frame.remove();
      if (!R.appTookOver(seen)) noAppDialog(opener);
    }, R.APP_WAIT_MS);
  }
  function noAppDialog(opener) {
    Sh.dialog("Don’t have Greenroom yet?", (body, close) => {
      const dl = el("a", { class: "btn primary", href: downloadUrl, "data-download": "1", target: "_blank", rel: "noopener" }, ctx.icon("download"), "Download Greenroom for Mac");
      const again = el("button", { class: "btn", type: "button" }, "Try again");
      again.addEventListener("click", () => { close(); startEdit(opener); });
      const steps = el("ol", { class: "steps" }); for (const t of R.installSteps(ctx.me.email)) steps.append(el("li", null, t));
      body.append(el("p", { class: "muted" }, "We tried to open Greenroom on this Mac and nothing answered."), steps, el("div", { class: "row" }, dl, again));
    }, opener);
  }
  function needsMacDialog(opener) {
    Sh.dialog("Editing needs Greenroom on a Mac", (body) => {
      const link = location.origin + "/app/session/?id=" + encodeURIComponent(d.session.id);
      const msg = el("p", { class: "msg", role: "status" });
      const copy = el("button", { class: "btn primary", type: "button" }, ctx.icon("link"), "Copy link");
      copy.addEventListener("click", async () => {
        try { await navigator.clipboard.writeText(link); msg.textContent = "Link copied. Open it on your Mac and choose Edit in Greenroom."; msg.className = "msg"; }
        catch (_) { msg.textContent = link; msg.className = "msg"; }
      });
      body.append(el("p", { class: "muted" }, "Greenroom’s editor runs on a Mac. You can keep watching and reading here. To edit, open this session on your Mac."), el("div", { class: "row" }, copy), msg);
      setTimeout(() => copy.focus(), 0);
    }, opener);
  }

  let openYouTube = null;   // set by header() when this person may upload; the same-tab return from connecting YouTube reopens it with what they had typed
  function header() {
    const s = d.session, now = Date.now();
    const meta = el("div", { class: "meta" }, el("span", null, R.dateTime(s.started, now)), R.lengthLabel(s.started, s.ended) ? el("span", null, R.lengthLabel(s.started, s.ended)) : null,
      el("span", null, "by " + (s.owner.name || "the host")), Sh.avatars(people(), 5, "People: " + people().map((p) => p.name).join(", ")));
    const acts = el("div", { class: "acts" });
    // The action area (W151): Share, Edit in Greenroom, Open in WorkDrive (owner, and Can edit people with WorkDrive connected), in that order. A future "Upload to YouTube" goes at the end of this group.
    const plan = R.sessionActions(s, d.canShare, wdConnected);
    const group = el("div", { class: "actions", role: "group", "aria-label": "Session actions" });
    const lead = R.liveAction(s) ? "" : plan.actions.some((a) => a.id === "edit") ? "edit" : "share";
    for (const a of plan.actions) {
      const cls = "btn" + (a.id === lead ? " primary" : "") + (a.id === "workdrive" ? " ghost" : "");
      let b;
      if (a.id === "share") { b = el("button", { class: cls, type: "button" }, ctx.icon("share"), a.label); b.addEventListener("click", () => shareDialog(b)); }
      else if (a.id === "edit") b = editButton(cls);
      else if (a.id === "connect") b = el("a", { class: "btn primary", href: connectHref() }, ctx.icon("link"), a.label);
      else b = el("a", { class: cls, href: a.href, target: "_blank", rel: "noopener" }, a.label, ctx.icon("external"));
      group.append(b);
    }
    if (s.you.role !== "owner") acts.append(el("span", { class: "badge" }, s.hasPackage ? R.roleLabel(s.you.role) : "Shared with you"));
    if (s.cloud && !R.viewerScope(d)) acts.prepend(Sh.cloudBadge(s));
    if (R.viewerScope(d)) acts.prepend(el("span", { class: "badge part" }, "Part of this session"));
    let ytSlot = null;
    // Upload to YouTube (docs/specs/youtube-publish.md): the owner and Can edit people, once the cloud copy is ready; the server copies it from WorkDrive.
    if (s.hasPackage && (s.you.role === "owner" || s.canEdit) && typeof window.mountYouTubePublish === "function") {
      const yt = el("button", { class: "btn", type: "button" }, ctx.icon("video"), "Upload to YouTube");
      openYouTube = (draft, opener) => {
        let h = null;
        const dlg = Sh.dialog("Upload to YouTube", (body, close) => {
          const box = el("div"); body.append(box);
          h = window.mountYouTubePublish(box, { sessionId: s.id, title: s.title, draft: draft || null, ownerName: (s.owner && s.owner.name) || "", youAreOwner: s.you.role === "owner", api: S.api, onDone: async () => { await reload(); render(); }, onClose: () => close() });
        }, opener || yt);
        dlg.addEventListener("close", () => { if (h && h.destroy) h.destroy(); });
      };
      yt.addEventListener("click", () => openYouTube(null, yt));
      group.append(yt);
      // A last upload that stopped because the YouTube sign-in ran out: say so here too, with the button (CM5). The click opens the tab; coming back re-checks.
      const slot = el("p", { class: "askedit", hidden: true });
      const checkYt = async () => {
        const r = await S.api("/api/library/sessions/" + encodeURIComponent(s.id) + "/youtube", "GET");
        const note = r.status === 200 ? R.ytReconnectNote(r.body && r.body.job) : null;
        if (!note) { slot.hidden = true; slot.replaceChildren(); return; }
        const go = el("button", { class: "btn small", type: "button" }, note.action);
        go.addEventListener("click", async () => {
          go.disabled = true;
          const x = await Sh.connect.open("youtube", { next: "/app/session/?id=" + encodeURIComponent(s.id) });
          go.disabled = false;
          if (!x.ok) { Sh.toast((x.body && (x.body.message || x.body.error)) || "Couldn’t start. Try again.", true); return; }
          const stop = Sh.connect.onDone(() => { stop(); checkYt(); });
        });
        slot.replaceChildren(note.text + " ", go); slot.hidden = false;
      };
      ytSlot = slot;
      checkYt();
    }
    if (group.children.length) acts.append(group);
    if (ytSlot) acts.append(ytSlot);
    if (plan.askEdit) acts.append(el("p", { class: "askedit" }, plan.askEdit));
    const h1 = el("h1", { id: "sessionTitle", tabindex: "-1" }, s.title);
    const tags = el("div", { class: "rowtags" }, el("span", { class: "badge pl-plain" }, R.modeTag(s.mode)), R.stateWord(s) ? el("span", { class: "badge pl-" + R.stateTone(s) }, R.stateWord(s)) : null);
    // Rename (the owner and people who can edit) and Delete (the owner), L13 to L24.
    const ownerSees = R.canRename({ mine: s.you.role === "owner", canEdit: s.canEdit }) && !R.viewerScope(d);
    if (ownerSees) {
      const rn = el("button", { class: "btn ghost small renamebtn", type: "button", "aria-label": "Rename this session" }, "Rename");
      rn.addEventListener("click", () => renameInline(h1, rn));
      h1.append(rn);
    }
    // Live: the way into the console comes first (the same button as the Live card), and nobody deletes a session that is running.
    const go = R.liveAction(s);
    if (go) acts.prepend(el("a", { class: "btn primary", href: go.href }, go.label));
    if (!R.isLive(s) && R.canDelete({ mine: s.you.role === "owner" })) acts.append(deleteButton());
    return el("div", null,
      el("nav", { class: "crumbs", "aria-label": "Breadcrumb" }, el("a", { href: s.mine ? "/app/sessions/" : "/app/shared/" }, s.mine ? "Sessions" : "Shared with me"), ctx.icon("chev"), el("span", null, "Session")),
      el("div", { class: "shead" }, el("div", { class: "t" }, h1, tags, meta), acts));
  }

  // The Share dialog (owner, 2026-12-20: it must say whether the invitation went). One line under the title, the people field across the full width, the access
  // choice and Share under it, the people with a status line each (how the invite email went, or when they were invited), Copy link and Done at the foot.
  let mailState = "";   // the sender\u2019s own Zoho Mail, once the share form has asked ("on" = invites can leave from their address)
  const known = {};   // email -> name, from what the people field knew when someone was picked
  function shareDialog(opener, pre) {
    let stopDoneOf = null;
    const dlg = Sh.dialog("Share “" + d.session.title + "”", (body, close) => {
      shareOpen = true;
      const plan = R.sharePlan(d.session.you.role, d.canShare);
      const msg = el("p", { class: "msg", role: "status" });
      const list = el("ul", { class: "list people", "aria-label": "People with access" });
      const fresh = { ...((pre && pre.fresh) || {}) };   // email -> the server's delivery answer for people added or re-sent while this dialog is open
      // CW4: after "Allow Zoho Mail" connects, the invites that left from the fallback address go again from the sender's own. `waiting` = a connect was started
      // here (or the page came back from one with a list saved); `again` = who to send to when the page came back (their delivery answers are gone with the old page).
      let waiting = !!(pre && pre.resend), again = pre && pre.resend ? pre.resend : null;
      async function resendFallbacks() {
        const list = again || R.fallbackResend(fresh, d.people); again = null;
        if (!list.length) return;
        const done = [];
        for (const x of list) {
          const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/share", "POST", { email: x.email, role: x.role, resend: true });
          if (r.status === 200 && r.body.delivery) { fresh[x.email] = r.body.delivery; done.push({ email: x.email, delivery: r.body.delivery }); }
        }
        drawPeople();
        if (done.length) { const t = R.shareToast(done); Sh.toast(t.text, t.bad); }
      }
      stopDoneOf = Sh.connect.onDone(async () => { await reload(); drawPeople(); });   // the owner's own reconnect, from a line under an editor
      const link = () => R.sessionLink(location.origin, id);
      const copyLink = async () => {
        try { await navigator.clipboard.writeText(link()); Sh.toast("Link copied. It opens only for people with access."); }
        catch (_) { Sh.toast("Couldn’t copy. Select the address in the bar instead.", true); }
      };
      const nameOf = (p) => (p.role === "owner" ? (d.session.owner && d.session.owner.name) : "") || known[p.email] || (ctx.me && ctx.me.email === p.email ? ctx.me.name : "") || R.nameFromEmail(p.email);
      const statusFor = (p) => {
        const dv = fresh[p.email];
        if (dv) {
          const l = R.deliveryLine(dv, mailState);
          const line = el("span", { class: "dline " + l.tone }, l.tone === "ok" ? Sh.icon("check") : null, el("span", null, l.text));
          if (l.action) {
            const b = el("button", { class: "linkbtn", type: "button" }, l.action === "copy" ? "Copy link" : l.action === "resend" ? "Resend from my address" : "Try again");
            b.addEventListener("click", () => (l.action === "copy" ? copyLink() : resend(p, b)));
            line.append(b);
          }
          return line;
        }
        const when = R.invitedLine(p.invitedAt);
        return when && p.role !== "owner" ? el("span", { class: "dline" }, when) : null;
      };
      async function resend(p, b) {
        b.disabled = true;
        const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/share", "POST", { email: p.email, role: p.canEdit ? "edit" : "view", resend: true });
        if (r.status === 200 && r.body.delivery) { fresh[p.email] = r.body.delivery; const t = R.shareToast([{ email: p.email, delivery: r.body.delivery }]); Sh.toast(t.text, t.bad); }
        else { Sh.toast((r.body && r.body.error) || "Couldn’t send. Try again.", true); }
        drawPeople();
      }
      async function setAccess(p, value) {
        const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/share", "POST", { email: p.email, role: value });
        if (r.status === 200) { await reload(); drawPeople(); Sh.toast(nameOf(p) + " now has " + R.accessLabel(value).toLowerCase() + "."); }
        else { drawPeople(); Sh.toast((r.body && r.body.error) || "Couldn’t change access. Try again.", true); }
      }
      async function removePerson(p) {
        const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/unshare", "POST", { email: p.email });
        if (r.status === 200) { delete fresh[p.email]; await reload(); drawPeople(); Sh.toast(nameOf(p) + " no longer has access."); }
        else Sh.toast((r.body && r.body.error) || "Couldn’t remove. Try again.", true);
      }
      // CW4: what is not finished under an editor (their WorkDrive, or the owner's own), in plain words, with the owner's Reconnect when it is theirs.
      const editLine = (p) => {
        if (d.session.you.role !== "owner") return null;
        const l = R.editorLine(p, nameOf(p).split(" ")[0]);
        if (!l) return null;
        const line = el("span", { class: "dline warn" }, el("span", null, l.text));
        if (l.action) line.append(Sh.connectButton(l.action, "workdrive", { next: sessionNext() }, "linkbtn"));
        return line;
      };
      const drawPeople = () => {
        list.replaceChildren();
        const rows = (d.people || []).slice().sort((x, y) => (x.role === "owner" ? -1 : 0) - (y.role === "owner" ? -1 : 0) || (fresh[y.email] ? 1 : 0) - (fresh[x.email] ? 1 : 0));
        for (const p of rows) {
          const scopeLine = R.scopeLine(p, R.sectionList(d));
          const li = el("li", null, Sh.avatar(nameOf(p), p.email, "md"), el("div", { class: "grow" }, el("b", null, nameOf(p)), el("span", { class: "em" }, p.email), statusFor(p), editLine(p), scopeLine ? el("span", { class: "scopeline" }, scopeLine) : null));
          const cur = p.role === "invited" && p.canEdit ? "editor" : p.role;
          if (p.role === "owner" || !plan.canRemove) li.append(el("span", { class: "rolelabel" }, R.roleLabel(cur)));
          else {
            const items = R.ACCESS_CHOICES.map((c) => ({ ...c }));
            if (plan.canChangeScope && p.role === "invited" && !p.canEdit && R.sectionList(d).length) items.push({ sep: true }, { value: undefined, label: "Choose what they see…", hint: "Only some sections", scope: true });
            items.push({ sep: true }, { value: undefined, label: "Remove", hint: "They lose access", danger: true, remove: true });
            const m = Sh.choiceMenu({ label: "Access for " + nameOf(p), items, current: p.canEdit ? "edit" : "view", onPick: (it) => { if (it.remove) removePerson(p); else if (it.scope) scopeChange(p, null); else if (it.value !== (p.canEdit ? "edit" : "view")) setAccess(p, it.value); } });
            li.append(m.host);
          }
          list.append(li);
        }
        if (!list.children.length) list.append(el("li", null, el("span", { class: "muted" }, "Only you so far.")));
      };
      body.append(el("p", { class: "sharehint" }, plan.canInvite ? R.SHARE_LINE + (plan.canRemove ? "" : " Only the host removes people or changes what they can do.") : "Only the host and people who can edit can add people."));
      if (plan.canInvite) {
        let mode = "view";
        const emails = window.GreenroomPeopleField.create({ label: "Add people by name or email", placeholder: "Add people by name or email", multi: true, onChange: () => sync() });   // people-picker.md P13: suggestions and chips
        const add = el("button", { class: "btn primary", type: "submit", disabled: true }, R.shareButtonLabel(0));
        const count = () => R.parseEmails(emails.value()).valid.length;
        const sync = () => { const n = count(); add.disabled = !R.shareButtonEnabled(n); add.textContent = R.shareButtonLabel(n); };
        const access = Sh.choiceMenu({ label: "Access for the people you add", items: R.ACCESS_CHOICES, current: mode, alignRight: false, onPick: (it) => { mode = it.value; access.setCurrent(mode); drawSee(); } });
        const secList = R.sectionList(d);
        let draft = R.scopeDraft(null);
        if (pre && pre.section) draft = { mode: "sections", ids: [pre.section], video: "part" };
        if (pre && pre.email) emails.setValue(pre.email);
        const seeBox = el("div", { class: "seebox" });
        const drawSee = () => {
          seeBox.replaceChildren();
          if (!plan.canScope || !secList.length || mode === "edit") return;
          seeBox.append(window.GreenroomSections.scopeEditor({ sections: secList, draft, role: mode, onChange: (nd) => { draft = nd; } }));
        };
        drawSee();
        const mailNote = Sh.mailNote((m) => {
          const was = mailState; mailState = m; drawPeople();
          if (m === "on" && was !== "on" && waiting) { waiting = false; R.resumeTake(sessionStorage, id, "share-resend", Date.now()); resendFallbacks(); }
        }, { next: sessionNext(), before: () => R.resumeSave(sessionStorage, id, "share-resend", { people: R.fallbackResend(fresh, d.people) }, Date.now()), started: () => { waiting = true; } }).node;   // I12
        const form = el("form", { class: "shareform", novalidate: true }, emails.root, el("div", { class: "shareact" }, access.host, add), mailNote);
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          const p = R.parseEmails(emails.value());
          if (!p.valid.length) { msg.textContent = p.invalid.length ? p.invalid[0] + " is not an email address." : "Type a name or an email address."; msg.className = "msg err"; return; }
          const bad = R.scopeError(draft, mode);
          if (bad && plan.canScope && secList.length) { msg.textContent = bad; msg.className = "msg err"; return; }
          add.disabled = true; add.textContent = "Sharing…"; msg.textContent = ""; msg.className = "msg";
          for (const c of emails.chips()) if (c.name) known[c.email] = c.name;
          const scope = plan.canScope && secList.length ? R.scopeBody(draft, mode) : null;
          const results = [];
          for (const email of p.valid) {
            const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/share", "POST", { email, role: mode, ...(scope ? { scope } : {}) });
            if (r.status === 200) { results.push({ email, delivery: r.body.delivery || null }); if (r.body.delivery) fresh[email] = r.body.delivery; } else results.push({ email, error: (r.body && r.body.error) || "Couldn’t share with " + email + "." });
          }
          await reload();
          const ok = results.filter((r) => !r.error);
          if (ok.length) emails.clear();
          if (results.some((r) => r.error)) { msg.textContent = results.find((r) => r.error).error + (p.invalid.length ? " Skipped " + p.invalid.join(", ") + "." : ""); msg.className = "msg err"; }
          else if (p.invalid.length) { msg.textContent = "Skipped " + p.invalid.join(", ") + ": not an email address."; msg.className = "msg err"; }
          const t = R.shareToast(results); Sh.toast(t.text, t.bad);
          sync(); drawPeople();
          emails.focus();
        });
        body.append(form, seeBox);
        setTimeout(() => emails.focus(), 0);
      }
      // The owner changes what an existing Can view person sees (SC14): a small dialog on top of this one, then the list is read again.
      function scopeChange(p, opener2) {
        Sh.dialog("What " + nameOf(p) + " sees", (b2, close2) => {
          let dr = R.scopeDraft(p); const m2 = el("p", { class: "msg", role: "status" });
          b2.append(window.GreenroomSections.scopeEditor({ sections: R.sectionList(d), draft: dr, role: "view", onChange: (nd) => { dr = nd; } }), m2);
          const save = el("button", { class: "btn primary", type: "button" }, "Save");
          save.addEventListener("click", async () => {
            const bad = R.scopeError(dr, "view"); if (bad) { m2.textContent = bad; m2.className = "msg err"; return; }
            save.disabled = true;
            const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/share", "POST", { email: p.email, role: "view", scope: R.scopeBody(dr, "view", true) });
            if (r.status === 200) { await reload(); close2(); drawPeople(); } else { save.disabled = false; m2.textContent = (r.body && r.body.error) || "Couldn’t save. Try again."; m2.className = "msg err"; }
          });
          b2.append(el("div", { class: "row" }, save));
        }, opener2);
      }
      const copy = el("button", { class: "btn ghost small", type: "button" }, "Copy link");
      copy.addEventListener("click", copyLink);
      const done = el("button", { class: "btn", type: "button" }, "Done");
      done.addEventListener("click", close);
      body.append(msg, el("div", { class: "sharelabel" }, "People with access"), list, el("div", { class: "sharefoot" }, el("span", { class: "copywrap" }, copy, el("span", { class: "fine" }, "Works only for people with access")), done));
      drawPeople();
    }, opener);
    dlg.classList.add("sharedlg");
    dlg.addEventListener("close", () => { if (stopDoneOf) stopDoneOf(); });
  }

  // ---- the video and versions (left)
  function videoPanel() {
    const s = d.session, owner = d.session.you.role === "owner";
    const box = el("section", { "aria-label": "Video" });
    vid = null; cloudNote = "";
    if (partOn()) {
      // Only their part (SC13, SC17): the section's own clip, never YouTube. Several sections: a picker.
      const ch = R.partChoices(d);
      if (!ch.some((c) => c.id === partId)) partId = ch.length ? ch[0].id : "";
      if (ch.length > 1) {
        const pick = el("select", { class: "field partpick", "aria-label": "Section to watch" }, ...ch.map((c) => el("option", { value: c.id, selected: c.id === partId ? true : null }, c.name)));
        pick.addEventListener("change", () => { partId = pick.value; span = null; selected = null; render(); });
        box.append(el("div", { class: "tools" }, pick));
      }
      const host = el("div"); box.append(host); partHost = host; span = null; mountCloud(host);
      return box;
    }
    if (R.videoSource(s) === "cloud") { pickerBox = el("div", { class: "takes" }); box.append(pickerBox); drawPicker(); const vh = el("div"); box.append(vh); partHost = vh; mountCloud(vh); return box; }
    if (cloudOnly() && !s.youtubeId) {
      const st = R.cloudInfo(s);
      box.append(st.ready
        ? el("div", { class: "novideo mac" }, el("b", null, "A saved, editable session"),
          el("p", { class: "muted" }, canEditInApp() ? "Editing and downloading happen in the Greenroom Mac app." : "Ask " + hostName() + " for edit access to edit it in Greenroom."),
          editButton("btn primary"))
        : el("div", { class: "novideo mac" }, el("b", null, st.label), el("p", { class: "muted" }, st.hint)));
      return box;
    }
    const editRow = (placeholder, label) => {
      const input = el("input", { class: "field", type: "text", placeholder, "aria-label": "YouTube link" });
      const save = el("button", { class: "btn primary", type: "button" }, label);
      const msg = el("p", { class: "msg", role: "status" });
      save.addEventListener("click", async () => {
        save.disabled = true;
        const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/video", "POST", { youtube: input.value });
        save.disabled = false;
        if (r.status === 200) { await reload(); render(); } else { msg.textContent = r.body.error || "Couldn’t save. Try again."; msg.className = "msg err"; }
      });
      input.addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); save.click(); } });
      return [el("div", { class: "row" }, input, save), msg];
    };
    if (s.youtubeId) {
      const frame = el("div", { class: "frame" }); box.append(frame); mountPlayer(frame, s.youtubeId);
      if (owner) {
        const change = el("button", { class: "btn ghost small", type: "button" }, "Change video");
        const holder = el("div"); change.addEventListener("click", () => { change.remove(); holder.append(...editRow("Paste a YouTube link", "Save")); holder.querySelector("input").focus(); });
        box.append(el("div", { class: "tools" }, change), holder);
      }
    } else if (R.isLive(s)) {
      const go = R.liveAction(s);
      box.append(el("div", { class: "novideo" }, el("b", null, "This session is live"), el("p", { class: "muted" }, "If it is recorded, the video shows up here after it ends."),
        go ? el("a", { class: "btn primary", href: go.href }, go.label) : null));
    } else {
      box.append(el("div", { class: "novideo" }, el("b", null, "Video not uploaded yet"),
        owner ? el("p", { class: "muted" }, "Upload the recording to YouTube (Unlisted works), then paste the link here. Feedback with a take time will jump to that moment.") : el("p", { class: "muted" }, "The host has not added the video yet."),
        owner ? el("div", null, ...editRow("Paste a YouTube link", "Add a YouTube link")) : null));
    }
    return box;
  }
  // Inline rename: the title becomes a field; Enter saves (with the rev this page has), Esc cancels. A conflict takes the newer title and says so.
  function renameInline(h1, opener) {
    const s = d.session;
    const input = el("input", { class: "field", type: "text", maxlength: "80", value: s.title, "aria-label": "Session name" });
    const save = el("button", { class: "btn primary small", type: "submit" }, "Save"), cancel = el("button", { class: "btn small", type: "button" }, "Cancel");
    const msg = el("p", { class: "msg", role: "status" });
    const form = el("form", { class: "renameform", novalidate: true }, input, save, cancel, msg);
    const back = () => render();
    cancel.addEventListener("click", back);
    input.addEventListener("keydown", (e) => { if (e.key === "Escape") { e.preventDefault(); back(); } });
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      const t = input.value.trim();
      if (!t) { msg.textContent = "Give the session a name."; msg.className = "msg err"; return; }
      if (t === s.title) { back(); return; }
      save.disabled = true;
      const o = await Sh.rename({ id: s.id, rev: s.rev }, t);
      if (o.kind === "ok" || o.kind === "conflict") { s.title = o.title || s.title; s.rev = o.rev; if (o.kind === "ok") Sh.toast("Renamed."); render(); const h = document.getElementById("sessionTitle"); if (h) h.focus({ preventScroll: true }); return; }
      save.disabled = false; msg.textContent = o.message; msg.className = "msg err";
    });
    h1.replaceChildren(form);
    input.focus(); input.select();
  }
  function removeDialog(opener) {
    const only = cloudOnly();
    Sh.dialog("Remove the cloud video", (body, close) => {
      const msg = el("p", { class: "msg", role: "status" });
      const go = el("button", { class: "btn danger", type: "button" }, "Remove the cloud video");
      const cancel = el("button", { class: "btn", type: "button" }, "Cancel");
      cancel.addEventListener("click", close);
      go.addEventListener("click", async () => {
        go.disabled = true;
        const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/package/remove", "POST", { deleteCopy: true });
        if (r.status !== 200) { go.disabled = false; msg.textContent = (r.body && r.body.error) || "Couldn’t delete. Try again."; msg.className = "msg err"; return; }
        if (only) { location.href = "/app/sessions/"; return; }
        close(); versions = null; await reload(); render(); Sh.toast("The cloud video is removed.");
      });
      body.append(el("p", null, only ? "This removes the saved copy from your WorkDrive and everyone’s access. The session stays in your list without a cloud copy, and on your Mac." : "This removes the video from your WorkDrive and everyone’s access to it. The session, its notes and questions stay here. To delete the whole session, use Delete at the top."), msg, el("div", { class: "row" }, cancel, go));
      setTimeout(() => cancel.focus(), 0);
    }, opener);
  }
  function cloudPanel() {
    const s = d.session, c = s.cloud, info = R.cloudInfo(s), now = Date.now();
    const rows = [];
    // The server's state is the only truth here: a copy that is not committed never reads as stored, and never offers "Open".
    if (info.ready) {
      if (c.size) rows.push(["Size", R.sizeLabel(c.size)]);
      if (c.updated) rows.push(["Last updated", R.dateTime(c.updated, now)]);
      if (info.note) rows.push(["Update", info.note]);
    } else rows.push(["Status", info.label]);
    if (info.ready) rows.push(["Versions", String(c.versions)]);
    if (info.ready && info.sharedLabel) rows.push(["Sharing", info.sharedLabel === "Not shared" ? "Only you" : info.sharedLabel]);
    const dl = el("dl", null);
    for (const [k, v] of rows) dl.append(el("dt", null, k), el("dd", null, v));
    const acts = el("div", { class: "acts" });
    if (info.ready && canEditInApp()) acts.append(editButton("btn primary"));
    else if (!info.ready && s.mine && info.state !== "uploading") acts.append(el("a", { class: "btn primary", href: R.openInMacLink(s.id), "data-edit": "greenroom" }, "Open Greenroom to try again"));
    if (s.mine) {
      const del = el("button", { class: "btn danger", type: "button" }, "Remove the cloud video");
      del.addEventListener("click", () => removeDialog(del)); acts.append(del);
    }
    return el("section", { class: "panel cloudcard", "aria-label": "Cloud copy" }, el("h2", null, info.storedIn), dl, acts,
      el("p", { class: "hint" }, info.ready ? (canEditInApp() ? "Editing and downloading happen in the Greenroom Mac app." : "You can watch and read here. Editing needs edit access.") : info.hint));
  }
  function versionsPanel() {
    const box = el("section", { class: "panel", "aria-label": "Versions" }, heading("Versions"));
    const body = el("div", null, el("p", { class: "muted pad" }, "Loading…")); box.append(body);
    const draw = () => {
      if (!versions || !versions.length) { body.replaceChildren(el("p", { class: "pad muted empty" }, "No one has saved a version yet. When someone with Can edit saves in the Greenroom Mac app, it appears here.")); return; }
      const ul = el("ul", { class: "list" });
      const now = Date.now();
      for (const v of versions) ul.append(el("li", null, Sh.avatar(v.by, ""), el("div", { class: "grow" }, el("b", null, v.name || "Saved version"), el("span", null, (v.by || "Someone") + " saved · " + R.dateTime(v.at, now)))));
      body.replaceChildren(ul);
    };
    if (versions) draw(); else S.api("/api/library/sessions/" + encodeURIComponent(id) + "/package").then((r) => { versions = r.status === 200 ? (r.body.versions || []) : []; draw(); });
    return box;
  }

  // ---- Renders (W169, W170): videos the owner and people who can edit sent from the Mac, and which one plays and goes to YouTube
  let rendersInfo = null, rendersTimer = 0;
  function rendersPanel() {
    const box = el("section", { class: "panel rendersbox", "aria-label": "Renders" }, heading("Renders"));
    const body = el("div", null, el("p", { class: "muted pad" }, "Loading…")); box.append(body);
    const base = "/api/library/sessions/" + encodeURIComponent(id);
    const canChoose = R.canChoosePlay(d.session);
    const choose = async (source, btn) => {
      btn.disabled = true;
      const r = await S.api(base + "/play", "POST", { source });
      if (r.status === 200) { d.play = r.body.play; rendersInfo = null; Sh.toast(source ? "That video now plays here and goes to YouTube." : "Back to the automatic choice."); await reload(); render(); return; }
      btn.disabled = false; Sh.toast((r.body && r.body.error) || "Couldn’t save that choice. Try again.", true);
    };
    const draw = () => {
      clearTimeout(rendersTimer);
      const info = rendersInfo || { renders: d.renders || [], play: d.play || "" };
      const rows = R.renderRows(info.renders, { playing: info.default || info.play, canChoose, now: Date.now() });
      if (!rows.length) { body.replaceChildren(el("p", { class: "pad muted empty" }, canChoose ? "No renders yet. Turn on “Send the render to the session” when you export in Greenroom, and it appears here." : "No one has sent a render yet.")); return; }
      const ul = el("ul", { class: "list renders" });
      for (const r of rows) {
        const act = r.inUse ? el("span", { class: "badge" }, "Plays now")
          : r.canUse ? (() => { const b = el("button", { class: "btn small", type: "button" }, "Use for preview and YouTube"); b.addEventListener("click", () => choose(r.source, b)); return b; })() : null;
        ul.append(el("li", { "data-render": r.id },
          Sh.avatar((info.renders.find((x) => x.id === r.id) || {}).by || "", ""),
          el("div", { class: "grow" }, el("b", null, r.title), el("span", null, r.meta)),
          r.status ? el("span", { class: "badge" + (r.state === "failed" ? " warn" : "") }, r.status) : null, act));
      }
      const newer = R.newerEdit(info.renders, info.play, R.hasTakes(full) ? take : 0);
      const foot = el("div", { class: "hint" }, info.play ? (newer ? "You chose what plays here. A newer edit exists." : "You chose what plays here.") : "By default the newest render plays, then the host’s own export, then the recording.");
      if (canChoose && info.play) { const b = el("button", { class: "btn ghost small", type: "button" }, "Back to automatic"); b.addEventListener("click", () => choose("", b)); foot.append(" ", b); }
      body.replaceChildren(ul, foot);
      if (rows.some((r) => r.state === "uploading")) rendersTimer = setTimeout(() => { if (box.isConnected) load(); }, 5000);
    };
    const load = () => S.api(base + "/renders" + (R.hasTakes(full) ? "?take=" + take : "")).then((r) => { if (r.status === 200) rendersInfo = r.body; if (box.isConnected || !rendersInfo) draw(); });
    draw(); load();
    return box;
  }

  // ---- the tabs (right)
  function itemNode(it, canSeek) {
    const placed = it.seek !== null;
    const by = model ? new Map(model.items.map((x) => [x.ref, x])) : new Map();
    // A placed item shows its place in the video; one with no reliable place shows the time of day, and says why it is not on the timeline.
    const ps = partStartSec(), seekAt = placed ? it.seek - ps : null;
    const time = placed ? R.clock(seekAt) : R.timeOf(it.at);
    const span = placed && it.end !== null && it.end !== undefined ? R.spanLabel(seekAt, it.end - ps) : "";
    const extra = it.kind === "note" ? [R.emoji(it.reactions)].filter(Boolean) : it.kind === "question" ? [it.votes ? R.plural(it.votes, "vote") : "", it.answered ? "answered" : ""].filter(Boolean) : [];
    const kindWord = it.kind === "note" ? (span ? "Feedback section" : "Feedback") : it.kind === "question" ? "Question" : "Clip";
    const kids = [el("span", { class: "tm", title: placed ? null : "Time of day" }, time), el("span", { class: "k" }, kindWord + (span ? " · " + span : "")), el("span", { class: "x" }, it.text),
      el("span", { class: "m" }, (it.kind === "clip" ? [] : [it.who + (it.role ? " (" + it.role + ")" : "")]).concat(extra).filter(Boolean).join(" · "))];
    if (!placed && it.why) kids.push(el("span", { class: "why" }, it.cut ? it.why : "No place in the video: " + it.why));
    const main = el("button", { class: "main", type: "button" }, ...kids);
    const node = el("div", { class: "item" + (placed ? " placed" : " unplaced") + (it.faded ? " faded" : "") + (selected === it.ref && !passed ? " sel" : ""), "data-ref": it.ref }, main);
    if (it.cut && viewSource !== "recording" && (vid || preview)) { const w = el("button", { class: "btn small", type: "button" }, "Watch in the recording"); w.addEventListener("click", () => watchSource("recording")); node.append(w); }
    main.addEventListener("click", () => {
      const x = by.get(it.ref), m = x && x.marks[0] ? x.marks[0] : null;
      selectRef(it.ref, m, true);
      if (placed && canSeek) seek(seekAt);
    });
    // The relations the model found: where it sits inside another item, and what a range holds. Each chip selects the other item.
    if (model && placed) {
      const chips = R.relationChips(it.ref, model.relations, by), all = [].concat(chips.in, chips.has, chips.overlaps).slice(0, 4);
      if (all.length) {
        const row = el("div", { class: "chips" });
        for (const c of all) { const b = el("button", { type: "button", class: "rel" }, c.text); b.addEventListener("click", () => { const x = by.get(c.ref); selectRef(c.ref, x && x.marks[0]); if (x && x.start !== null && canSeek) seek(x.start); }); row.append(b); }
        node.append(row);
      }
    }
    if (placed && canSeek) nowItems.push({ seek: seekAt, ref: it.ref, node });
    return node;
  }
  // A chat line: placed in the video from its time of day (R.wallToVideo); a click jumps the video there, like any other item.
  function msgNode(m, canSeek) {
    let v = R.wallToVideo(m.at, d.recording); const ps = partStartSec();
    if (v !== null && !partOn() && mapState.map) v = R.takeToOut(mapState.map, 1, v * 1000);   // the wall clock gives take time; the video's map turns it into the video's
    const seekAt = v !== null && (!partOn() || !span || R.inPart(v, span)) ? v - ps : null;
    const time = seekAt !== null ? R.clock(seekAt) : R.timeOf(m.at);
    const main = el("button", { class: "main", type: "button", title: seekAt !== null ? null : "Sent while the recording was not running" },
      el("span", { class: "tm", title: seekAt !== null ? null : "Time of day" }, time), el("span", { class: "k" }, "Chat · " + m.from + " to " + m.to), el("span", { class: "x" }, m.text));
    const node = el("div", { class: "item" + (seekAt !== null ? " placed" : " unplaced"), "data-seek": seekAt }, main);
    if (seekAt !== null && canSeek) { main.addEventListener("click", () => { selectRef(null, null, true); seek(seekAt); }); nowItems.push({ seek: seekAt, node }); }
    return node;
  }
  // Public Zoom chat of a Meeting: placed in the video when it was sent during a recording, else the time of day and "Not recorded".
  function chatNode(c, canSeek) {
    const p = R.chatPlace(c, full && R.perTake(full, preview) ? take : (d.takes && d.takes[0] ? d.takes[0].no : 1)), ps = partStartSec();
    const seekAt = p.placed ? c.take - ps : null;
    const main = el("button", { class: "main", type: "button", title: seekAt !== null ? null : p.note || null },
      el("span", { class: "tm", title: p.placed ? null : "Time of day" }, p.label), el("span", { class: "k" }, "Chat · " + c.from + (p.note ? " · " + p.note : "")), el("span", { class: "x" }, c.text));
    const node = el("div", { class: "item" + (seekAt !== null ? " placed" : " unplaced"), "data-seek": seekAt }, main);
    if (seekAt !== null && canSeek) { main.addEventListener("click", () => { selectRef(null, null, true); seek(seekAt); }); nowItems.push({ seek: seekAt, node }); }
    return node;
  }
  function tabBody(tab) {
    nowItems = [];
    const canSeek = canSeekNow();
    const wrap = el("div", { class: "tabbody" });
    const none = (t) => wrap.append(el("p", { class: "none" }, t));
    if (tab === "timeline" || tab === "questions" || tab === "notes" || tab === "clips") {
      const kind = { questions: "question", notes: "note", clips: "clip" }[tab];
      const all = R.timeline(d, partOn() ? {} : listOpts(videoDuration())).filter((x) => (tab === "timeline" || x.kind === kind) && (!partOn() || !span || R.inPart(x.seek, span)));
      if (!all.length && !(tab === "timeline" && ((d.messages || []).length || (d.chat || []).length))) none(R.isLive(d.session) ? "Questions, feedback and clips show up here as the session goes on." : tab === "questions" ? "No questions were asked in this session." : tab === "notes" ? "No feedback was saved for this session." : tab === "clips" ? "No clips were marked in this session." : "No feedback, questions or clips were saved for this session.");
      // "All" also holds the chats, in time order with everything else.
      const rows = all.map((it) => ({ at: it.at, seek: it.seek, node: itemNode(it, canSeek) }));
      const add = (at, node) => rows.push({ at, seek: node.dataset.seek === undefined ? null : Number(node.dataset.seek) + partStartSec(), node });
      if (tab === "timeline") for (const m of d.messages || []) add(m.at, msgNode(m, canSeek));
      if (tab === "timeline") for (const c of d.chat || []) add(c.at, chatNode(c, canSeek));
      for (const r of R.listOrder(rows)) wrap.append(r.node);
      if (canSeek && nowItems.length && all.length) wrap.append(el("p", { class: "hint" }, "Click an item to jump the video to it. Items showing a time of day have no place in the video."));
    } else if (tab === "chat") {
      for (const c of d.chat || []) wrap.append(chatNode(c, canSeek));
      wrap.append(el("p", { class: "hint" }, "Messages sent to everyone in the Zoom meeting. Private chats are never saved here."));
    } else if (tab === "messages") {
      for (const m of d.messages) wrap.append(msgNode(m, canSeek));
      wrap.append(el("p", { class: "hint" }, "Only the chats you were in."));
    } else if (tab === "reactions") {
      const g = R.reactionBars(d.reactions.buckets, d.session.started, d.session.ended);
      const NS = "http://www.w3.org/2000/svg", W = g.bars.length, svg = document.createElementNS(NS, "svg");
      svg.setAttribute("viewBox", "0 0 " + W + " 40"); svg.setAttribute("preserveAspectRatio", "none"); svg.setAttribute("role", "img");
      svg.setAttribute("aria-label", "Reactions over time, " + d.reactions.total + " in all" + (R.peak(g) ? ", busiest at " + R.clock(R.peak(g).at) : ""));
      g.bars.forEach((b, i) => {
        const h = b.n ? Math.max(2, b.h * 38) : 1;
        const r = document.createElementNS(NS, "rect"); r.setAttribute("x", i + 0.12); r.setAttribute("width", 0.76); r.setAttribute("y", 40 - h); r.setAttribute("height", h); if (!b.n) r.setAttribute("class", "zero"); svg.append(r);
        if (b.n && canSeek) { const hit = document.createElementNS(NS, "rect"); hit.setAttribute("class", "hit"); hit.setAttribute("x", i); hit.setAttribute("width", 1); hit.setAttribute("y", 0); hit.setAttribute("height", 40); const t = document.createElementNS(NS, "title"); t.textContent = R.plural(b.n, "reaction") + " at " + R.clock(b.take !== null ? b.take : b.at); hit.append(t); hit.addEventListener("click", () => seek(b.take !== null ? b.take : b.at)); svg.append(hit); }
      });
      const peak = R.peak(g);
      wrap.append(el("div", { class: "graph" }, svg, el("div", { class: "axis" }, el("span", null, "0:00"), el("span", null, R.clock(Math.max(0, (d.session.ended - d.session.started) / 1000)))),
        el("p", { class: "hint flush" }, "One bar for every " + g.seconds + " seconds" + (peak ? ". Busiest at " + R.clock(peak.at) + "." : "."))));
      wrap.append(el("div", { class: "emos" }, ...Object.entries(d.reactions.byEmoji).sort((a, b) => b[1] - a[1]).map(([k, v]) => el("span", { class: "emo" }, k + " " + v))));
    }
    return wrap;
  }
  function tabsPanel() {
    if (cloudOnly()) return el("section", { class: "panel", "aria-label": "Session content" }, el("div", { class: "tabbody" }, el("p", { class: "none", id: "cloudNone" }, notRecorded ? "Nothing was recorded, so there is no feedback or questions." : "This session has no live-room feedback or questions; it is a saved editable session.")));
    const tabs = R.tabs(d).filter((t) => !(partOn() && t.id === "reactions"));
    if (!tabs.some((t) => t.id === activeTab)) activeTab = "timeline";
    const bar = el("div", { class: "tabsbar", role: "tablist", "aria-label": "Session content" });
    const panel = el("div", { role: "tabpanel", id: "tabpanel", tabindex: "0", "aria-labelledby": "tab-" + activeTab });
    const buttons = tabs.map((t) => {
      const b = el("button", { role: "tab", type: "button", id: "tab-" + t.id, "aria-selected": t.id === activeTab ? "true" : "false", "aria-controls": "tabpanel", tabindex: t.id === activeTab ? "0" : "-1" }, t.label, el("span", { class: "n" }, String(t.count)));
      b.addEventListener("click", () => select(t.id, false)); return b;
    });
    bar.append(...buttons);
    const select = (tid, focus) => {
      activeTab = tid;
      tabs.forEach((t, i) => { buttons[i].setAttribute("aria-selected", t.id === tid ? "true" : "false"); buttons[i].tabIndex = t.id === tid ? 0 : -1; if (t.id === tid && focus) buttons[i].focus(); if (t.id === tid && buttons[i].scrollIntoView) buttons[i].scrollIntoView({ block: "nearest", inline: "nearest" }); });
      panel.setAttribute("aria-labelledby", "tab-" + tid); panel.replaceChildren(tabBody(tid)); markNow();
    };
    tabSelect = select;
    bar.addEventListener("keydown", (e) => {
      const i = tabs.findIndex((t) => t.id === activeTab); let n = -1;
      if (e.key === "ArrowRight") n = (i + 1) % tabs.length; else if (e.key === "ArrowLeft") n = (i - 1 + tabs.length) % tabs.length; else if (e.key === "Home") n = 0; else if (e.key === "End") n = tabs.length - 1;
      if (n >= 0) { e.preventDefault(); select(tabs[n].id, true); }
    });
    panel.append(tabBody(activeTab));
    return el("section", { class: "panel", "aria-label": "Session content" }, bar, panel);
  }

  // ---- people: invites on the session itself, at every stage (one-session S21, S26, S27). `inv` is GET /api/library/sessions/<id>/invites:
  // {session, invites, canInvite, recording?}; null while loading or when this person may not see them (404); {error} when it could not be read.
  let inv = null, invSig = "";
  const G = () => window.GreenroomSchedule;
  async function loadInvites() {
    if (!d || d.session.you.role === "invited") return;
    const r = await S.api("/api/library/sessions/" + encodeURIComponent(id) + "/invites");
    inv = r.status === 200 ? r.body : r.status === 404 ? null : { error: true };
    const node = document.getElementById("peopleCard");
    if (!node || node.querySelector(".iu-ask, .iu-say:not(:empty)")) return;   // never over an open "Withdraw?" or a message
    const sig = JSON.stringify([inv, Math.floor(Date.now() / 60000)]);
    if (sig === invSig && node.childElementCount) return;
    fillPeople(node);
  }
  function fillPeople(node) {
    const s = d.session, planOnly = R.isPlanOnly(s), meeting = !R.hasCrew(s);
    invSig = JSON.stringify([inv, Math.floor(Date.now() / 60000)]);
    // A meeting has no crew and no roles: the only thing to give is the recording (S27).
    const share = meeting && planOnly && d.canShare ? el("button", { class: "btn small primary", type: "button" }, ctx.icon("share"), "Share recording with") : null;
    if (share) share.addEventListener("click", () => shareDialog(share));
    const view = inv && !inv.error ? inv : null;
    let add = null;
    if (view && view.canInvite.length) {
      add = el("button", { class: "btn small primary", type: "button" }, ctx.icon("plus"), "Invite");
      add.addEventListener("click", () => G().inviteDialog(s, view.canInvite, add, loadInvites));
    }
    const has = !!view && view.invites.length > 0;
    let body = null;
    if (meeting && planOnly) body = el("p", { class: "muted" }, "A Zoom meeting has no crew. People you add get the recording after the meeting.");
    else if (inv && inv.error) body = el("p", { class: "muted", role: "alert" }, "Couldn’t load the invites. Reload to try again.");
    else if (has) body = G().inviteList(id, view, loadInvites);
    else if (view) body = el("p", { class: "muted" }, R.nobodyWords(view.session, view.canInvite.length > 0));
    else if (planOnly && inv === null && d.session.you.role !== "invited") body = el("div", { class: "skeleton", role: "status", "aria-label": "Loading invites" });
    node.hidden = !(body && (planOnly || has || add || (inv && inv.error) || (view && view.session.invitedCount > 0)));
    node.replaceChildren(el("div", { class: "people-head" }, el("h2", null, meeting ? "Recording" : "People"), add, share), body || "");
  }
  function peopleCard() {
    const node = el("section", { class: "panel peoplecard", id: "peopleCard", "aria-label": "People" });
    fillPeople(node);
    return node;
  }

  // A session that has not started (scheduled, cancelled, missed): its plan and its people, no video.
  function planView() {
    const s = d.session, now = Date.now(), can = R.scheduledActions(s, s.you.role), view = inv && !inv.error ? inv.session : null;
    const host = s.host || (view && view.host) || null, amHost = !!host && host.email === (ctx.me.email || "").toLowerCase();
    const plan = { state: s.state, host, hostSeenAt: view && view.hostSeenAt, hostingFor: amHost };
    const acts = el("div", { class: "acts" });
    if (can.edit) {
      const b = el("button", { class: "btn", type: "button" }, "Edit");
      b.addEventListener("click", () => G().scheduleDialog(s, b, async () => { await reload(); render(); }));
      acts.append(b);
    }
    if (can.cancel) {
      const b = el("button", { class: "btn danger", type: "button" }, "Cancel session");
      b.addEventListener("click", () => G().cancelDialog(s, view ? view.invitedCount : 0, b, async () => { await reload(); render(); }));
      acts.append(b);
    }
    if (s.state !== "scheduled" && R.canDelete({ mine: s.you.role === "owner" })) acts.append(deleteButton());
    const words = s.state === "scheduled" ? "Start it from Greenroom on your Mac." : s.state === "cancelled" ? "This scheduled session was cancelled. Its invite links no longer work." : "It did not start within 7 days of its time.";
    const facts = [amHost ? "Planned by " + ((s.planner && s.planner.name) || (s.owner && s.owner.name) || "someone") : R.hostLine(plan), R.hostSeenLine(plan, now)].filter(Boolean).join(" · ");
    return el("div", null,
      el("nav", { class: "crumbs", "aria-label": "Breadcrumb" }, el("a", { href: "/app/sessions/" }, "Sessions"), ctx.icon("chev"), el("span", null, "Session")),
      el("div", { class: "shead" }, el("div", { class: "t" },
        el("h1", { id: "sessionTitle", tabindex: "-1" }, s.title),
        el("div", { class: "rowtags" }, el("span", { class: "badge pl-" + R.stateTone(s) }, R.stateWord(s)), el("span", { class: "badge pl-plain" }, R.modeTag(s.mode))),
        el("div", { class: "meta" }, s.state === "scheduled" ? window.GreenroomUpcoming.when(s.plannedAt, "scheduled") : el("span", null, R.dateTime(s.plannedAt, now)), facts ? el("span", null, facts) : null)), acts),
      el("p", { class: "muted planline" }, words),
      peopleCard());
  }
  function deleteButton() {
    const s = d.session, del = el("button", { class: "btn danger", type: "button" }, "Delete");
    del.addEventListener("click", () => Sh.deleteDialog({ id: s.id, title: s.title }, del, () => {
      try { sessionStorage.setItem("gr.deleted", JSON.stringify({ id: s.id, title: s.title })); } catch (_) { /* the list just shows no toast */ }
      location.href = "/app/sessions/";
    }));
    return del;
  }

  function render() {
    const c = ctx.content;
    document.title = d.session.title + " - Greenroom";
    tl = null; model = null; tabSelect = null; stopAt = null; clearInterval(durTimer); clearTimeout(rendersTimer); clearTimeout(partTimer); partHost = null;
    if (sec) sec.stop();
    sec = null;
    if (R.isPlanOnly(d.session)) { c.replaceChildren(planView()); return; }
    // The web page is a viewer, not an editor (2026-12-20): sections are made and changed on the Mac, so no section editing here.
    if (false && window.GreenroomSections && !R.viewerScope(d) && R.sectionEditPlan(d.session.you.role, d.canShare).canEdit) {
      sec = window.GreenroomSections.create({ id, role: d.session.you.role, canShare: d.canShare, getList: () => d.sections || [], getTime: () => (ready() ? nowTime() : 0),
        toast: (t, bad) => Sh.toast(t, bad), setList: (list) => { d.sections = list; if (tl) refreshModel(true); else if (list.length) render(); }, onShareWith: (email, sid) => shareDialog(null, { email, section: sid }), limitMs: () => (model ? Math.round(model.duration * 1000) : null) });
      sec.start();
    }
    const left = el("div", { class: "left" }, videoPanel());
    left.append(peopleCard());
    // Sections are authored on the Mac. Show their recording-relative times here
    // without implying that the web viewer can edit or remap them.
    const sectionRows = R.sectionList(d);
    if (sectionRows.length || d.session.open) {
      const strip = el("section", { class: "section-strip", "aria-label": "Sections" }, el("h2", null, "Sections"));
      if (sectionRows.length) strip.append(el("div", { class: "section-strip-list" }, ...sectionRows.map((s) => el("div", { class: "section-tile" }, el("b", null, s.name), el("span", null, "Recording " + s.takeNo + " · " + R.clock(s.startMs / 1000))))));
      else strip.append(el("p", { class: "muted" }, "Starts when recording starts"));
      left.append(strip);
    }
    // No timeline strip under the video (2026-12-20): it read as an editor. The lists on the right still jump the video.
    if (d.session.cloud && !R.viewerScope(d)) left.append(cloudPanel());
    if (d.session.cloud && R.isReady(d.session) && !R.viewerScope(d)) left.append(rendersPanel(), versionsPanel());
    c.replaceChildren(header(), el("div", { class: "split" }, left, tabsPanel()));
  }
  async function reload() { const r = await S.api("/api/library/sessions/" + encodeURIComponent(id)); if (r.status === 200) { full = r.body; preview = null; applyTake(); } return r.status; }

  async function start() {
    ctx = await Sh.boot({ page: "session", titled: true, title: "Session" });
    const c = ctx.content;
    c.classList.add("session-page");
    if (!id || !/^m?[0-9]{1,24}$/.test(id)) { c.append(Sh.empty("link", "That session link is not complete", "Open the session from your list.", el("a", { class: "btn primary", href: "/app/sessions/" }, "Go to Sessions"))); return; }
    c.append(el("div", { class: "skeleton", role: "status", "aria-label": "Loading" }));
    const r = await S.api("/api/library/sessions/" + encodeURIComponent(id));
    if (r.status === 401) { location.replace(S.signinUrl("/app/session/?id=" + encodeURIComponent(id) + (/[?&]room=1(&|$)/.test(location.search) ? "&room=1" : ""))); return; }
    if (r.status === 404) { c.replaceChildren(Sh.empty("people", "That session isn’t shared with this account", "Ask the host to share it with " + (ctx.me.email || "your email address") + ", or sign in with the address they used.", el("a", { class: "btn primary", href: "/app/sessions/" }, "Go to Sessions"))); return; }
    if (r.status !== 200) { c.replaceChildren(Sh.empty("clock", "Couldn’t load the session", "Check your connection and reload.", el("button", { class: "btn", type: "button", id: "again" }, "Reload"))); document.getElementById("again").addEventListener("click", () => location.reload()); return; }
    full = r.body; take = R.pickTake(full, new URLSearchParams(location.search).get("take")); applyTake();
    // Whether this account has WorkDrive connected (a boolean from the server; no token ever reaches the page). A Can edit person needs it.
    if (d.session.you.role === "editor") { const w = await S.api("/api/workdrive/status"); if (w.status === 200) wdConnected = !!(w.body && w.body.connected); }
    render();
    const h = document.getElementById("sessionTitle"); if (h) h.focus({ preventScroll: true });
    loadInvites().then(() => { if (R.isPlanOnly(d.session) && inv && !inv.error && !document.querySelector("dialog[open]")) render(); });   // host and "Opened" come with the invites
    Changes.on("plans", () => { loadInvites(); });   // an invite or the schedule moved
    // Live: the change feed names this session whenever it changes (start, end, the upload after the end, rename, share, delete), so the page keeps listening after it ends. It re-draws only when its signature moves.
    Sh.pollLive({ topic: "sessions", match: (ids) => !ids || ids.includes(String(id)), path: "/api/library/sessions/" + encodeURIComponent(id), read: (b) => (b && b.session ? b : null), first: full, signature: R.sessionSignature, onChange: (v) => { full = v; take = R.pickTake(full, take); preview = null; applyTake(); render(); loadInvites(); } });
    // CW4: a Can edit person's "Connect WorkDrive to edit" is answered when they come back (focus, the tab showing, or the connect tab reporting).
    if (d.session.you.role === "editor") {
      const recheck = async () => {
        const w = await S.api("/api/workdrive/status");
        const now = w.status === 200 ? !!(w.body && w.body.connected) : wdConnected;
        if (now !== wdConnected) { wdConnected = now; const head = ctx.content.firstElementChild; if (head) head.replaceWith(header()); if (now) Sh.toast("WorkDrive is connected."); }
      };
      Changes.on("connections", recheck);   // WorkDrive connected or disconnected (any tab or Mac)
      Sh.connect.onDone(recheck);
    }
    // CW4: back from connecting Zoho Mail in this tab: the share dialog opens and sends again the invites that went from Greenroom's address.
    const ytBack = openYouTube ? R.resumeTake(sessionStorage, id, "youtube", Date.now()) : null;
    if (ytBack) openYouTube(ytBack.data || {}, null);
    const back = d.canShare && !ytBack ? R.resumeTake(sessionStorage, id, "share-resend", Date.now()) : null;
    if (back) shareDialog(null, { resend: (back.data && back.data.people) || [] });
    // #demo&share (localhost demo only): open Share with one invite sent, one not set up and one failed, for a screenshot.
    if (R.demoMode(location.hostname, location.hash, sessionStorage.getItem("gr.app.demo")) && /[#&]share\b/.test(location.hash) && d.canShare) {
      const via = ctx.me.email;
      shareDialog(null, { fresh: { "tomas@example.org": { email: "tomas@example.org", mail: "sent", via }, "ines@example.org": { email: "ines@example.org", mail: "not_set_up" }, "abhinaya.k@example.org": { email: "abhinaya.k@example.org", mail: "failed" } } });
      setTimeout(() => { if (document.activeElement && document.activeElement.blur) document.activeElement.blur(); }, 400);   // the screenshot wants the suggestions closed
    }
  }
  start();
})();
