// /app/session/?id=<id>: one saved session (docs/specs/accounts.md A7, v0): the video if there is one, what the audience reacted with,
// the notes and questions in order, the chats the reader was in, and (owner, operators) who it is shared with.
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const $ = (id) => document.getElementById(id);
  const el = S.el;
  const id = new URLSearchParams(location.search).get("id") || "";
  const say = (text, bad) => { $("msg").textContent = text; $("msg").className = "msg" + (bad ? " err" : ""); };

  function heading(text) { return el("h2", { class: "sec" }, text); }

  function videoSection(d) {
    const box = $("video"); box.replaceChildren(heading("Video"));
    if (d.session.youtubeId) {
      box.append(el("div", { class: "frame" }, el("iframe", { src: "https://www.youtube-nocookie.com/embed/" + encodeURIComponent(d.session.youtubeId), title: "Session video", allow: "encrypted-media; picture-in-picture", allowfullscreen: true, referrerpolicy: "strict-origin-when-cross-origin" })));
    } else box.append(el("p", { class: "fine" }, "Video not uploaded yet."));
    if (d.session.you.role === "owner") {
      const input = el("input", { type: "text", class: "field", placeholder: "Paste a YouTube link", "aria-label": "YouTube link" });
      const save = el("button", { type: "button", class: "btn" }, d.session.youtubeId ? "Change" : "Add video");
      save.addEventListener("click", async () => {
        save.disabled = true;
        const r = await S.api("/api/library/sessions/" + id + "/video", "POST", { youtube: input.value });
        save.disabled = false;
        if (r.status === 200) load(); else say(r.body.error || "Couldn’t save. Try again.", true);
      });
      box.append(el("div", { class: "row left" }, input, save));
    }
  }

  function timelineSection(d) {
    const box = $("timeline"); box.replaceChildren(heading("Notes and questions"));
    const items = d.notes.map((n) => ({ at: n.at, kind: "Note", who: n.by + (n.role ? " (" + n.role + ")" : ""), text: n.text, take: n.take, extra: Object.entries(n.reactions || {}).map(([k, v]) => k + " " + v).join("  ") }))
      .concat(d.questions.map((q) => ({ at: q.at, kind: "Question", who: q.name || "Audience", text: q.text, take: null, extra: (q.votes ? q.votes + (q.votes === 1 ? " vote" : " votes") : "") + (q.status === "answered" ? (q.votes ? ", " : "") + "answered" : "") })))
      .sort((a, b) => a.at - b.at);
    if (!items.length) { box.append(el("p", { class: "fine" }, "No notes or questions were saved for this session.")); return; }
    const list = el("ol", { class: "tl" });
    for (const it of items) {
      list.append(el("li", null,
        el("span", { class: "tm" }, it.take !== null && it.take !== undefined ? S.clock(it.take) : S.when(it.at).split(", ").pop()),
        el("span", { class: "kind" }, it.kind),
        el("span", { class: "txt" }, it.text),
        el("span", { class: "meta" }, it.who + (it.extra ? " · " + it.extra : ""))));
    }
    box.append(list);
  }

  function reactionsSection(d) {
    const box = $("reactions");
    if (!d.reactions.total) { box.hidden = true; return; }
    box.hidden = false; box.replaceChildren(heading("Audience reactions"));
    box.append(el("p", { class: "react" }, ...Object.entries(d.reactions.byEmoji).sort((a, b) => b[1] - a[1]).map(([k, v]) => el("span", { class: "chip" }, k + " " + v))));
  }

  function chatsSection(d) {
    const box = $("chats");
    if (!d.messages.length) { box.hidden = true; return; }
    box.hidden = false; box.replaceChildren(heading("Your chats"), el("p", { class: "fine" }, "Only the chats you were in."));
    const list = el("ol", { class: "tl" });
    for (const m of d.messages) list.append(el("li", null, el("span", { class: "tm" }, S.when(m.at).split(", ").pop()), el("span", { class: "kind" }, m.from + " to " + m.to), el("span", { class: "txt" }, m.text)));
    box.append(list);
  }

  function peopleSection(d) {
    const box = $("people");
    if (!d.canShare) { box.hidden = true; return; }
    box.hidden = false; box.replaceChildren(heading("Shared with"));
    const list = el("ul", { class: "plain" });
    for (const p of d.people || []) {
      const li = el("li", null, el("span", { class: "txt" }, p.email), el("span", { class: "meta" }, p.role));
      if (p.role !== "owner" && d.session.you.role === "owner") {
        const rm = el("button", { type: "button", class: "btn small" }, "Remove");
        rm.addEventListener("click", async () => { rm.disabled = true; const r = await S.api("/api/library/sessions/" + id + "/unshare", "POST", { email: p.email }); if (r.status === 200) load(); else { rm.disabled = false; say(r.body.error || "Couldn’t remove.", true); } });
        li.append(rm);
      }
      list.append(li);
    }
    const input = el("input", { type: "email", class: "field", placeholder: "Email address", "aria-label": "Email address to share with", autocomplete: "off" });
    const add = el("button", { type: "button", class: "btn" }, "Share");
    add.addEventListener("click", async () => {
      add.disabled = true;
      const r = await S.api("/api/library/sessions/" + id + "/share", "POST", { email: input.value });
      add.disabled = false;
      if (r.status === 200) load(); else say(r.body.error || "Couldn’t share. Try again.", true);
    });
    box.append(list, el("div", { class: "row left" }, input, add), el("p", { class: "fine" }, "They see it when they sign in with this email."));
  }

  async function load() {
    say("");
    const r = await S.api("/api/library/sessions/" + encodeURIComponent(id));
    if (r.status === 401) { location.replace(S.signinUrl("/app/session/?id=" + encodeURIComponent(id))); return; }
    if (r.status === 404) { $("lede").textContent = "That session isn’t shared with this account."; $("body").hidden = true; return; }
    if (r.status !== 200) { $("lede").textContent = "Couldn’t load the session. Check your connection and reload."; return; }
    const d = r.body;
    document.title = d.session.title + " - Greenroom";
    $("title").textContent = d.session.title;
    $("lede").textContent = [S.when(d.session.started), d.session.owner.name ? "by " + d.session.owner.name : ""].filter(Boolean).join(" · ");
    $("body").hidden = false;
    videoSection(d); reactionsSection(d); timelineSection(d); chatsSection(d); peopleSection(d);
  }
  if (!id || !/^m?[0-9]{1,24}$/.test(id)) { $("lede").textContent = "That session link is not complete."; } else load();
})();
