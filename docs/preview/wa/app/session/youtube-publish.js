// "Upload to YouTube" for a cloud session (docs/specs/youtube-publish.md Y40 to Y49). Self-contained: renders the whole dialog body into a
// container and drives the server's routes; the session page only gives it a place and a button.
//   mountYouTubePublish(container, {sessionId, title, api, ownerName?, youAreOwner?, onDone?, onClose?})  -> {destroy()}
//     api(path, method, body) -> Promise<{status, body}>   (shared/signin.js S.api; the session page passes it in)
// States: loading -> form (channel, title, description, visibility, made for kids, the certify line) -> progress (percent, Cancel) -> done
// (link) | failed (message, Try again). A job already running for the session resumes straight into progress, so a reload or a second
// person opening the dialog sees the same bar. The video never reaches the browser: the server copies it from the owner's WorkDrive.
// A Video menu (W170) says which video goes: a ready render ("Meera's render · 4:12 pm"), "Your export", "The recording". It starts on what the server would pick;
// the choice is sent as `source` only when it was changed (docs/specs/youtube-publish.md Y41).
"use strict";
(function () {
  const POLL_MS = 2000;
  const CERTIFY = "By clicking \u2018Upload,\u2019 you certify that the content you are uploading complies with the YouTube Terms of Service (including the YouTube Community Guidelines) at https://www.youtube.com/t/terms. Please be sure not to violate others\u2019 copyright or privacy rights.";
  const PRIVACY = [["unlisted", "Unlisted", "Anyone with the link can watch."], ["private", "Private", "Only you can watch."], ["public", "Public", "Anyone can find and watch it."]];

  function el(tag, attrs, ...kids) {
    const n = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) { if (v === null || v === undefined || v === false) continue; if (k === "class") n.className = v; else n.setAttribute(k, v === true ? "" : v); }
    for (const kid of kids) if (kid !== null && kid !== undefined && kid !== false) n.append(kid.nodeType ? kid : document.createTextNode(String(kid)));
    return n;
  }
  const fileSize = (b) => (b >= 1073741824 ? (b / 1073741824).toFixed(1) + " GB" : Math.max(1, Math.round(b / 1048576)) + " MB");

  function mountYouTubePublish(container, opts) {
    const { sessionId, api } = opts;
    const base = "/api/library/sessions/" + encodeURIComponent(sessionId) + "/youtube";
    let timer = null, dead = false, connectTimer = null, videos = null;
    const root = el("div", { class: "ytp", "aria-live": "polite" });
    container.replaceChildren(root);
    const show = (...kids) => { if (!dead) root.replaceChildren(...kids); };
    const msg = (text, tone) => el("p", { class: "ytp-msg" + (tone ? " " + tone : ""), role: tone === "bad" ? "alert" : null }, text);
    const close = () => { if (opts.onClose) opts.onClose(); };

    async function load() {
      show(el("div", { class: "skeleton", style: "height:160px" }));
      const [job, ch, rd] = await Promise.all([api(base, "GET"), api("/api/connections/youtube/channels", "GET"), api("/api/library/sessions/" + encodeURIComponent(sessionId) + "/renders", "GET")]);
      if (dead) return;
      videos = rd.status === 200 ? rd.body : null;
      if (job.status === 403) return show(msg("Only the owner and people who can edit can upload this session to YouTube."), closeRow());
      if (job.status !== 200) return show(msg("Couldn\u2019t reach Greenroom. Try again.", "bad"), el("div", { class: "ytp-row" }, button("Try again", load, "btn small")));
      const j = job.body.job;
      if (j && (j.state === "pending" || j.state === "uploading")) return progress(j);
      if (j && j.state === "done" && !opts.again) return finished(j);
      if (ch.status !== 200) return show(msg("Couldn\u2019t read your YouTube connections. Try again.", "bad"), el("div", { class: "ytp-row" }, button("Try again", load, "btn small")));
      if (!ch.body.configured) return show(msg("YouTube isn\u2019t set up on this Greenroom server yet. Ask whoever runs it.", "warn"), closeRow());
      form(ch.body.channels || [], j && j.state === "failed" ? j : null, videos);
    }
    const closeRow = () => el("div", { class: "ytp-row" }, button("Close", close, "btn small"));
    function button(label, fn, cls, type) { const b = el("button", { class: cls || "btn", type: type || "button" }, label); b.addEventListener("click", fn); return b; }

    function connectCard(reason) {
      const go = button("Connect YouTube", async () => {
        go.disabled = true;
        const r = await api("/api/connections/youtube/connect", "POST", {});
        if (r.status === 200 && r.body.url) {
          window.open(r.body.url, "_blank", "noopener");
          note.textContent = "Finish in the new tab. This updates when you\u2019re back.";
          go.disabled = false;
          const stop = () => { clearInterval(connectTimer); document.removeEventListener("visibilitychange", onVis); };
          const onVis = () => { if (!document.hidden) { stop(); load(); } };
          document.addEventListener("visibilitychange", onVis);
          connectTimer = setInterval(async () => { const c = await api("/api/connections/youtube/channels", "GET"); if (!dead && c.status === 200 && (c.body.channels || []).length) { stop(); load(); } }, 4000);
        } else { go.disabled = false; note.textContent = r.status === 503 && r.body.code === "youtube_not_configured" ? "YouTube isn\u2019t set up on this server yet." : "Couldn\u2019t start the connection. Try again."; note.className = "ytp-note bad"; }
      }, "btn primary");
      const note = el("p", { class: "ytp-note" });
      return el("div", { class: "ytp-connect" }, el("p", null, reason || "Connect the YouTube channel this video should go to. Greenroom keeps the sign-in encrypted and can only upload."), go, note);
    }

    function form(channels, failed, videos) {
      const f = el("form", { class: "ytp-form", novalidate: true });
      const chId = "ytp-ch-" + sessionId;
      let channel = channels[0] ? channels[0].id : "";
      const chField = channels.length
        ? el("div", { class: "ytp-f" }, el("label", { for: chId }, "Channel"), (() => {
          const s = el("select", { class: "field", id: chId }, ...channels.map((c) => el("option", { value: c.id }, c.name)));
          s.addEventListener("change", () => { channel = s.value; });
          return s;
        })(), el("p", { class: "ytp-hint" }, "Need another channel? ", (() => { const a = button("Connect another", async () => { const r = await api("/api/connections/youtube/connect", "POST", {}); if (r.status === 200 && r.body.url) window.open(r.body.url, "_blank", "noopener"); }, "ytp-link"); return a; })()))
        : connectCard();
      const title = el("input", { class: "field", id: "ytp-title-" + sessionId, type: "text", maxlength: "100", value: opts.title || "" });
      const desc = el("textarea", { class: "field", id: "ytp-desc-" + sessionId, maxlength: "5000", rows: "3" });
      let privacy = "unlisted", kids = null;
      const seg = (name, items, get, set) => {
        const wrap = el("div", { class: "ytp-opts", role: "radiogroup", "aria-label": name });
        const draw = () => wrap.replaceChildren(...items.map(([val, label, hint]) => {
          const on = get() === val;
          const b = el("button", { class: "ytp-opt" + (on ? " on" : ""), type: "button", role: "radio", "aria-checked": on ? "true" : "false" }, el("b", null, label), hint ? el("span", null, hint) : null);
          b.addEventListener("click", () => { set(val); draw(); err.textContent = ""; });
          return b;
        }));
        draw();
        return wrap;
      };
      // Which video goes. Only when the page knows the choices (the renders answer came); the default is what the server would pick.
      const R = window.AppRules;
      const choices = videos && R && R.videoChoices ? R.videoChoices({ renders: videos.renders, sources: videos.sources, ownerName: opts.ownerName, youAreOwner: !!opts.youAreOwner, selected: videos.default, now: Date.now() }) : [];
      const atStart = videos ? videos.default || "" : "";
      let video = atStart;
      const videoField = choices.length
        ? el("div", { class: "ytp-f" }, el("label", { for: "ytp-video-" + sessionId }, "Video"), (() => {
          const s = el("select", { class: "field", id: "ytp-video-" + sessionId }, ...choices.map((c) => el("option", { value: c.source, selected: c.selected }, c.label + (c.hint ? " (" + c.hint + ")" : ""))));
          s.addEventListener("change", () => { video = s.value; });
          return s;
        })(), el("p", { class: "ytp-hint" }, "The one that plays on the session page is already chosen."))
        : null;
      const err = el("p", { class: "ytp-msg bad", role: "alert" });
      const up = el("button", { class: "btn primary", type: "submit" }, "Upload");
      const kidsHelp = el("a", { href: "https://support.google.com/youtube/answer/9528076", target: "_blank", rel: "noopener" }, "What does made for kids mean?");
      f.append(
        ...(failed ? [msg(failed.error || "The last upload did not finish.", "bad")] : []),   // append(null) would print "null"
        chField,
        ...(videoField ? [videoField] : []),
        el("div", { class: "ytp-f" }, el("label", { for: title.id }, "Title"), title),
        el("div", { class: "ytp-f" }, el("label", { for: desc.id }, "Description"), desc),
        el("div", { class: "ytp-f" }, el("span", { class: "ytp-label" }, "Visibility"), seg("Visibility", PRIVACY, () => privacy, (v) => { privacy = v; })),
        el("div", { class: "ytp-f" }, el("span", { class: "ytp-label" }, "Is this video made for kids?"), seg("Made for kids", [["no", "No, it\u2019s not made for kids"], ["yes", "Yes, it\u2019s made for kids"]], () => (kids === null ? "" : kids ? "yes" : "no"), (v) => { kids = v === "yes"; }), el("p", { class: "ytp-hint" }, "YouTube requires this answer. ", kidsHelp)),
        el("p", { class: "ytp-fine" }, CERTIFY),
        err,
        el("div", { class: "ytp-row" }, button("Cancel", close, "btn ghost"), up),
      );
      f.addEventListener("submit", async (e) => {
        e.preventDefault();
        if (!channel) { err.textContent = "Connect a YouTube channel first."; return; }
        if (kids === null) { err.textContent = "Choose whether the video is made for kids. YouTube needs an answer."; return; }
        up.disabled = true;
        const source = R && R.videoSourceToSend ? R.videoSourceToSend(video, atStart) : "";
        const r = await api(base, "POST", { channelId: channel, title: title.value, description: desc.value, privacy, madeForKids: kids, ...(source ? { source } : {}) });
        if (r.status === 202 || r.status === 200) return progress(r.body.job);
        up.disabled = false;
        err.textContent = r.body.error || (r.status === 0 ? "Couldn\u2019t reach Greenroom. Try again." : "That didn\u2019t work. Try again.");
      });
      show(f);
    }

    function progress(job) {
      clearTimeout(timer);
      const pct = Math.max(0, Math.min(100, job.percent || 0));
      const bar = el("div", { class: "ytp-bar", role: "progressbar", "aria-valuemin": "0", "aria-valuemax": "100", "aria-valuenow": String(pct), "aria-label": "Upload progress" }, el("i", { style: "width:" + pct + "%" }));
      const cancel = button("Cancel upload", async () => { cancel.disabled = true; clearTimeout(timer); const r = await api(base, "DELETE"); if (r.status === 200 && r.body.job) return after(r.body.job); cancel.disabled = false; poll(); }, "btn small");
      show(
        el("p", { class: "ytp-lead" }, job.state === "pending" ? "Starting\u2026" : "Uploading to " + (job.channelName || "YouTube") + "\u2026"),
        bar,
        el("p", { class: "ytp-hint" }, pct + "%" + (job.total ? " of " + fileSize(job.total) : ""), job.mine === false ? " \u00b7 started by someone else" : ""),
        el("p", { class: "ytp-hint" }, "It goes straight from the cloud copy to YouTube. You can close this: it keeps going."),
        el("div", { class: "ytp-row" }, button("Close", close, "btn ghost"), cancel),
      );
      poll();
    }
    function poll() { clearTimeout(timer); timer = setTimeout(async () => { if (dead) return; const r = await api(base, "GET"); if (dead) return; if (r.status === 200 && r.body.job) return after(r.body.job); poll(); }, POLL_MS); }
    function after(job) { if (job.state === "pending" || job.state === "uploading") return progress(job); if (job.state === "done") return finished(job); if (job.state === "canceled") return show(msg("Upload canceled."), el("div", { class: "ytp-row" }, button("Close", close, "btn ghost"), button("Start again", load, "btn small"))); failed(job); }
    function failed(job) { show(msg(job.error || "The upload did not finish.", "bad"), el("div", { class: "ytp-row" }, button("Close", close, "btn ghost"), button("Try again", load, "btn small"))); }
    function finished(job) {
      if (opts.onDone) opts.onDone(job);
      show(el("p", { class: "ytp-lead" }, "It\u2019s on YouTube."), el("p", null, el("a", { class: "ytp-watch", href: job.url, target: "_blank", rel: "noopener" }, job.url)), el("p", { class: "ytp-hint" }, "Everyone with this session can now see the link."), el("div", { class: "ytp-row" }, button("Close", close, "btn small")));
    }

    load();
    return { destroy() { dead = true; clearTimeout(timer); clearInterval(connectTimer); root.remove(); } };
  }

  window.mountYouTubePublish = mountYouTubePublish;
})();
