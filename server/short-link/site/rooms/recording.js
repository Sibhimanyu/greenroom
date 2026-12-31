// /rooms/recording/?id=<id>: one recording. The video first (shared/player.js), under it the chat, questions and notes.
// For who may, "Send" opens sending at the side (a sheet on a phone), closed when the page opens. The same calls as the
// older page. Nothing is sent to anybody except by a press.
"use strict";
(function () {
  const L = window.RoomsLibrary, R = window.RoomsRules, V = window.RoomsRecording, S = window.RoomsShell, D = window.RoomsDraw;
  const id = L.id(location.search), path = "/api/library/sessions/" + encodeURIComponent(id), anyPath = "/api/anylink/owner/" + encodeURIComponent(id);
  window.RoomsNet.start((net) => {
    const el = net.el, app = document.getElementById("app"), Si = window.GreenroomSignin, api = Si.api;
    let me = null, data = null, team = [], anyone = null, page = "", renaming = false, busy = false, said = { words: "", bad: false };
    const known = new Map();   // email -> name, from the team, so somebody just sent to keeps their name
    let parts = null, stageKey = "", player = null, timer = 0, typed = "", sending = false;

    const noPlayer = () => { if (player) player.destroy(); player = null; };
    // ---------- the states that are one photo
    const full = (photo, title, text, ...acts) => { noPlayer(); document.documentElement.classList.remove("sheet-up"); app.replaceChildren(S.full(el, photo, el("h1", {}, title), text && el("p", {}, text), el("div", { class: "row" }, acts))); };
    const home = () => el("a", { class: "pill white", href: "/rooms/" }, "Your rooms");
    const retry = () => full("empty-room", "Can\u2019t reach Greenroom", "Check your connection.", el("button", { type: "button", class: "pill white", onclick: () => location.reload() }, "Try again"));
    const gone = () => full("empty-chair", "That recording isn\u2019t here",
      "It may be deleted, or it was not sent to " + ((me && me.email) || "this account") + ".", home(),
      el("button", { type: "button", class: "pill glass", onclick: () => Si.signOut(location.pathname + location.search) }, "Use another account"));
    async function signin() {
      // An emailed link lives under /app/, which the Rooms sign-in does not come back to: the site's own sign-in page does.
      if (location.pathname.startsWith("/app/session/")) return location.replace(Si.signinUrl(location.pathname + location.search));
      full("home-recording", "Watch the recording", "Sign in with the address this was sent to.");
      app.firstChild.append(el("div", { class: "box" }, el("div", { id: "signinBox", class: "signin" })));
      try { await net.signin("signinBox", location.pathname + location.search); }
      catch (_) { app.firstChild.append(el("p", {}, "Couldn\u2019t load the sign-in form. Check your connection.")); }
    }
    const header = () => S.header(el, { on: "recordings", who: me, signOut: () => net.signOut() });
    const ghost = () => el("main", { class: "page watch" }, el("div", { class: "ghosts", role: "status", "aria-label": "Loading" }, el("div", { class: "cols" },
      el("div", {}, el("div", { class: "ghost screen" }), el("div", { class: "ghost words d1" })))));

    // ---------- reading
    async function load(quiet) {
      clearTimeout(timer);
      const r = id ? await api(path) : { status: 404, body: {} };
      if (r.status === 401) return signin();
      if (r.status === 404) return gone();
      if (r.status !== 200) return quiet ? later() : retry();
      if (V.handOff(r.body)) return location.replace(V.oldPlayer(id));
      data = r.body;
      draw();
      later();
      extras();
    }
    function later() {
      clearTimeout(timer);
      if (data && V.again(stageOf())) timer = setTimeout(() => (document.hidden || busy ? later() : load(true)), 8000);
    }
    // The team to offer and the link for anyone: the owner's only, and nothing at all is drawn until they answer.
    async function extras() {
      if (data.session.you.role !== "owner") return;
      const [t, a] = await Promise.all([api(path + "/team"), /^(cloud|deleted)$/.test(stageOf().kind) ? api(anyPath) : null]);
      team = t.status === 200 ? V.team(t.body, data.people) : [];
      if (t.status === 200) for (const m of t.body.team || []) if (m.name) known.set(String(m.email).toLowerCase(), m.name);
      anyone = a && a.status === 200 ? { on: a.body.on === true } : null;
      drawSide();
    }
    const stageOf = () => V.stage(data.session, L.youtube(data.session.youtubeId));

    // ---------- the picture. Made again only when what it shows changes, so a redraw never stops the video.
    function photoWords(st) {
      const name = st.kind === "uploading" || st.kind === "live" ? R.photo(id) : "empty-stage";
      return S.photo(el, "div", name, { class: "wait" }, el("h2", {}, st.words), st.line && el("p", {}, st.line),
        st.percent !== null && st.percent !== undefined && el("div", { class: "upload" },
          el("progress", { max: 100, value: st.percent, "aria-label": "Uploaded" }), el("b", {}, st.percent + "%")));
    }
    function screen() {
      const s = data.session, st = stageOf(), key = st.kind + " " + (st.percent || "") + " " + (st.kind === "youtube" ? s.youtubeId : "");
      if (key === stageKey) return;
      stageKey = key; noPlayer();
      const box = parts.screen;
      parts.main.style.removeProperty("--grp-ratio");
      if (st.kind === "youtube") return box.replaceChildren(el("iframe", { src: L.youtube(s.youtubeId), title: "Video", allow: "encrypted-media; picture-in-picture; fullscreen", allowfullscreen: true, referrerpolicy: "strict-origin-when-cross-origin" }));
      if (st.kind !== "cloud") return box.replaceChildren(photoWords(st));
      // The title under the picture keeps the picture's width, whatever its shape.
      player = window.GrPlayer.make({ label: "Video", source, shape: (ratio) => parts.main.style.setProperty("--grp-ratio", String(ratio)) });
      box.replaceChildren(player.el);
      player.start();
    }
    // Asked at the start, and again by the player when the signed address fails or has run out (it lasts an hour).
    async function source() {
      const r = await api(path + "/preview");
      if (r.status === 401) { signin(); return null; }
      if (r.status === 200 && r.body.url) return { url: r.body.url, poster: r.body.poster, expiresAt: r.body.expiresAt };
      // Deleted since the page was read: the page's own words take the player's place.
      if (r.body.code === "deleted") { setTimeout(() => load(true), 0); }
      const away = r.status === 0 || r.status >= 500;
      return { words: "Can\u2019t play it here", line: away ? "Check your connection." : L.noVideo(r.body), retry: away };
    }
    const jump = (sec) => { if (!player) return; player.seek(sec, true); parts.screen.scrollIntoView({ block: "nearest" }); };
    // What goes on the timeline: the marks, and for the owner the reactions.
    function onPlayer() {
      if (!player) return;
      player.setMarks(V.marks(data));
      player.setReactions(data.session.you.role === "owner" ? data.reactionGraph : null);
    }

    // ---------- doing
    function say(words, bad) { said = { words, bad: !!bad }; drawSide(); }
    // Sending, opened and closed by its button, its X or Escape. Opening it sends nothing.
    function showSend(open) {
      sending = open && !!data.canShare;
      parts.page.classList.toggle("sending", sending);
      parts.side.hidden = parts.veil.hidden = !sending;
      document.documentElement.classList.toggle("sheet-up", sending);
      const b = parts.words.querySelector('[data-key="send"]');
      if (b) b.setAttribute("aria-expanded", String(sending));
      drawSaid();
      if (sending) parts.side.querySelector('[data-key="close"]').focus({ preventScroll: true });
      else { window.GrMenu.close(); if (b) b.focus({ preventScroll: true }); }
    }
    document.addEventListener("keydown", (e) => {
      if (e.key !== "Escape" || !sending || e.defaultPrevented || document.fullscreenElement || document.querySelector(".dialog, .grm, .grm-ask")) return;
      showSend(false);
    });
    // What the last press came to is said in the panel, or under the title while that is closed.
    function drawSaid() {
      const line = parts && parts.words.querySelector(".said");
      if (!line) return;
      line.textContent = sending ? "" : said.words;
      line.className = "said" + (said.bad ? " bad" : "");
    }
    async function act(press, after) {
      if (busy) return;
      busy = true; said = { words: "", bad: false }; drawSide();
      const r = await press();
      busy = false;
      if (r.status === 401) return signin();
      if (r.status !== 200) return say(L.said(r.body.message || r.body.error, r.status === 0 ? "Can\u2019t reach Greenroom. Try again." : ""), true);
      await after(r.body);
    }
    async function send(emails) {
      if (busy || !emails.length) return;
      busy = true; said = { words: emails.length > 1 ? "Sending\u2026" : "Sending to " + emails[0] + "\u2026", bad: false }; drawSide();
      const results = [], names = new Map(team.map((m) => [m.email, m.name]));
      for (const email of emails) {
        const r = await api(path + "/share", "POST", { email, role: "view", room: true });
        if (r.status === 401) { busy = false; return signin(); }
        results.push({ email, ok: r.status === 200, delivery: r.body.delivery, error: r.status === 200 ? "" : L.said(r.body.error) });
      }
      if (results.every((x) => x.ok)) typed = "";
      const r = await api(path);
      if (r.status === 200) data = r.body;
      team = V.team({ team: team.map((m) => ({ email: m.email, name: m.name, role: m.role.toLowerCase() })) }, data.people);
      busy = false;
      const out = V.sent(results, (e) => names.get(e) || e);
      say(out.words, out.bad);
    }
    async function copy(link, words) {
      try { await navigator.clipboard.writeText(link); say(words); } catch (_) { window.GrMenu.copy(link); }
    }
    const ask = (title, text, words, yes) => D.ask(el, L.ask(title, text, words), yes);
    const setAnyone = (on) => act(() => api(anyPath, "POST", { on }), async (b) => { anyone = { on }; page = on ? b.page || "" : ""; say(on ? "Anyone with this link can watch." : "The link is off."); });

    // ---------- the panel beside the video
    const face = (name) => el("span", { class: "face", "aria-hidden": "true" }, V.initials(name));
    const person = (name, line, press) => el("li", {}, face(name), el("span", { class: "who" }, el("b", {}, name), el("small", {}, line)), press);
    function linkChoices() {
      if (!anyone) return null;
      const choice = (on, title, line) => el("button", { type: "button", class: "choice", "aria-pressed": String(anyone.on === on), "data-key": on ? "anyone" : "chosen", disabled: busy,
        onclick: () => {
          if (anyone.on === on) return;
          if (on) return setAnyone(true);
          ask("Turn off the link?", "People who only have the link can no longer watch it.", "Turn off", () => setAnyone(false));
        } }, el("b", {}, title), el("small", {}, line));
      const link = page && location.origin + page;
      return el("div", {}, el("div", { class: "choices" },
        choice(true, "Anyone with the link", "No sign-in. They see the recording, its name and length."),
        choice(false, "Only people you choose", "Add them by email")),
        anyone.on && el("div", { class: "row anyrow" }, link
          ? el("button", { type: "button", class: "pill deep", "data-key": "copy-any", onclick: () => copy(link, "Link copied. Anyone with it can watch.") }, "Copy the link for anyone")
          : el("button", { type: "button", class: "pill white", "data-key": "new-any", disabled: busy, onclick: () => ask("Make a new link?", "The link you sent before stops working.", "Make a new link", () => setAnyone(true)) }, "Make a new link")));
    }
    function sendPanel() {
      const owner = data.session.you.role === "owner";
      const box = el("input", { type: "email", "data-key": "email", "aria-label": "Email address", placeholder: "Email address", autocomplete: "off" });
      box.value = typed;
      box.addEventListener("input", () => { typed = box.value; });
      // Our own list of the people you work with, under the box as you type.
      window.GrMenu.suggest(box, (words) => V.suggest(team, words).filter((m) => m.email !== words).map((m) => ({ id: m.email, name: m.name, line: m.role + " \u00b7 " + m.email })),
        (m) => { typed = box.value = m.id; });
      const form = el("form", { class: "add", novalidate: true }, box, el("button", { type: "submit", class: "pill deep", disabled: busy }, "Send"));
      form.addEventListener("submit", (e) => {
        e.preventDefault();
        const email = L.email(box.value);
        if (!email) return say("Type an email address.", true);
        send([email]);
      });
      const people = L.people(data.people);
      return el("aside", { class: "side send", id: "sendPanel", "aria-label": "Send" },
        el("div", { class: "sidehead" }, el("h2", {}, "Send it"), el("button", { type: "button", class: "x", "data-key": "close", "aria-label": "Close", onclick: () => showSend(false) }, "\u00d7")),
        el("p", { class: "lede" }, "Nobody gets it until you press."),
        linkChoices(), form,
        el("p", { class: "said" + (said.bad ? " bad" : ""), role: "status" }, said.words),
        team.length > 0 && el("div", { class: "group team" },
          el("div", { class: "head" }, el("h3", {}, V.TEAM.heading), team.length > 1 && el("button", { type: "button", class: "text", disabled: busy, onclick: () => send(team.map((m) => m.email)) }, V.TEAM.all)),
          el("ul", {}, team.map((m) => person(m.name, m.role, el("button", { type: "button", class: "pill white small", disabled: busy, "aria-label": "Send to " + m.name, onclick: () => send([m.email]) }, V.TEAM.send))))),
        el("div", { class: "group" }, el("div", { class: "head" }, el("h3", {}, "Who can watch")),
          el("ul", {}, people.map((x) => {
            const name = x.role === "owner" ? (data.session.owner.name || V.name(x.email)) : known.get(x.email) || V.name(x.email);
            return person(name, x.email + " \u00b7 " + (x.email === me.email ? "You" : L.access(x)), owner && x.role !== "owner" &&
              el("button", { type: "button", class: "text", disabled: busy, "aria-label": "Remove " + x.email, onclick: () => ask("Remove " + x.email + "?", "They can no longer watch it.", "Remove", () => act(() => api(path + "/unshare", "POST", { email: x.email }), async () => { await load(true); say("Removed " + x.email + "."); })) }, "Remove"));
          }))),
        el("button", { type: "button", class: "pill card wide", onclick: () => copy(V.sentLink(location.origin, id), "Link copied. It opens for the people listed here.") }, "Copy link"),
        el("p", { class: "fine" }, /^(cloud|youtube|deleted)$/.test(stageOf().kind) ? "This link opens only for the people listed here." : "They can watch once it has uploaded."));
    }
    function drawSide() {
      if (!parts || !data) return;
      const held = document.activeElement && parts.side.contains(document.activeElement) ? document.activeElement : null;
      const key = held && (held.getAttribute("data-key") || held.getAttribute("aria-label"));
      drawSaid();
      if (!data.canShare) { if (sending) showSend(false); return parts.side.replaceChildren(); }
      parts.side.replaceChildren(sendPanel());
      if (key) { const again = [...parts.side.querySelectorAll("[data-key], [aria-label]")].find((e) => (e.getAttribute("data-key") || e.getAttribute("aria-label")) === key); if (again) again.focus({ preventScroll: true }); }
    }

    // ---------- under the video
    function words() {
      const s = data.session, owner = s.you.role === "owner", title = R.title(s.title, "Recording");
      document.title = title + " - Greenroom Rooms";
      const length = s.ended > s.started ? R.length(s.ended - s.started) : "";
      const facts = [s.started > 0 ? Si.when(s.started) : "", length].filter(Boolean);
      let head = el("h1", {}, title);
      // Out of the rename, the keys are back on Rename, not nowhere.
      const left = () => { renaming = false; words(); const b = parts.words.querySelector('[data-key="rename"]'); if (b) b.focus(); };
      if (renaming) {
        const field = el("input", { type: "text", maxlength: 80, "aria-label": "Name" });
        field.value = title;
        head = el("form", { class: "rename" }, field, el("button", { type: "submit", class: "pill deep" }, "Save"), el("button", { type: "button", class: "pill sand", onclick: left }, "Cancel"));
        head.addEventListener("submit", (e) => {
          e.preventDefault();
          const next = field.value.trim();
          if (!next || next === title) return left();
          act(() => api(path, "PATCH", { title: next, baseRev: s.rev }), async () => { renaming = false; await load(true); left(); });
        });
        head.addEventListener("keydown", (e) => { if (e.key === "Escape") left(); });
      }
      const rename = owner || s.canEdit;
      parts.words.replaceChildren(...[el("div", { class: "title" }, head, !owner && el("p", { class: "sentyou" }, V.sentYou(s.owner.name, me.email)),
        el("p", { class: "facts" }, facts.map((f) => el("span", {}, f))), V.gone(s, stageOf()) && el("p", { class: "facts" }, V.gone(s, stageOf()))),
        !renaming && el("div", { class: "row acts" },
          rename && el("button", { type: "button", class: "pill sand", "data-key": "rename", onclick: () => { renaming = true; words(); parts.words.querySelector("input").select(); } }, "Rename"),
          owner && el("button", { type: "button", class: "pill sand", onclick: () => ask("Delete this recording?", "It goes to Recently deleted for 30 days, for everyone it was sent to.", "Delete",
            () => act(() => api(path + "/trash", "POST", { cid: L.cid() }), () => location.assign("/rooms/#recordings"))) }, "Delete"),
          data.canShare && el("button", { type: "button", class: "pill deep", "data-key": "send", "aria-expanded": String(sending), "aria-controls": "sendPanel", onclick: () => showSend(!sending) }, "Send")),
        el("p", { class: "said", role: "status" })].filter(Boolean));
      drawSaid();
    }
    function lists() {
      const playable = stageOf().kind === "cloud";
      const item = (x) => el("li", {}, el("span", { class: "meta" }, x.by !== "" && el("b", {}, x.by || "Someone"),
        x.at !== null && (playable ? el("button", { type: "button", class: "at", "aria-label": "Play from " + L.clock(x.at), onclick: () => jump(x.at) }, L.clock(x.at)) : el("span", { class: "at" }, L.clock(x.at))),
        x.votes > 0 && el("span", { class: "votes" }, x.votes + (x.votes === 1 ? " vote" : " votes"))), el("p", {}, x.text));
      parts.lists.replaceChildren(...V.lists(data).map((l) => el("section", { class: "said-card " + l.id },
        el("h2", {}, l.title, el("small", {}, String(l.items.length))), el("ul", { tabindex: 0, "aria-label": l.title }, l.items.map(item)))));
      // Only what there is: replaceChildren would write "false".
      parts.foot.replaceChildren(...[data.session.you.role !== "view" && el("p", {}, "Trim and download in Greenroom on your Mac."),
        V.hasMore(data) && el("a", { class: "more", href: V.oldPlayer(id) }, "Sections, clips and uploads")].filter(Boolean));
    }

    function draw() {
      if (!parts || !parts.page.isConnected) {
        parts = { screen: el("div", { class: "screen" }), words: el("div", { class: "below" }), side: el("div", { class: "sidebox", hidden: true }), lists: el("div", { class: "lists" }), foot: el("footer", {}), veil: el("div", { class: "veil", hidden: true, onclick: () => showSend(false) }) };
        parts.main = el("div", { class: "main" }, parts.screen, parts.words);
        parts.page = el("main", { class: "page watch" }, el("div", { class: "cols" }, parts.main, parts.side, parts.lists), parts.foot, parts.veil);
        stageKey = ""; sending = false;
        app.replaceChildren(header(), parts.page);
      }
      screen();
      onPlayer();
      if (!renaming) words();
      drawSide();
      const sig = JSON.stringify([V.lists(data), stageOf().kind, V.hasMore(data)]);
      if (sig !== parts.sig) { parts.sig = sig; lists(); }
    }

    app.replaceChildren(S.header(el, { on: "recordings" }), ghost());
    net.me().then((who) => {
      if (who.error) return retry();
      if (!who.signedIn) return signin();
      me = who;
      load();
    });
  });
})();
