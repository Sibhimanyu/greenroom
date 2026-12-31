// /rooms/setup/#<room> and #new: one room's setup, the sections as the Mac has them. Each change is sent at once; a lost
// connection is said and tried again, and what is not yet saved is kept in this browser until it is.
"use strict";
(function () {
  const C = window.RoomsCards, D = window.RoomsDraw, S = window.RoomsShell, app = document.getElementById("app");
  window.RoomsNet.start((net, demo) => {
    const el = net.el, V = window.RoomsSetupView(el, S);
    const opened = { audienceLayout: false, recordingLayout: false, settings: false, link: false, share: false };
    let roomLink = "", copiedName = false;
    S.boot(el, app, "rooms", location.hash === "#new" ? "list" : "setup");
    const target = demo ? (demo.state === "new" ? { kind: "new" } : { kind: "room", id: demo.room }) : C.setupTarget(location.hash);
    let me = null, cat = null, s = null, shared = false, link = "", busy = "", shareProblem = "", copied = false;
    let timer = 0, waiting = false, drawn = "", page = null, nameTimer = 0, linkPart = null;

    const store = {
      get: (area, key) => { try { return window[area].getItem(key); } catch (_) { return null; } },
      set: (area, key, value) => { try { if (value) window[area].setItem(key, value); else window[area].removeItem(key); } catch (_) {} },
    };
    const keptKey = (id) => "greenroom.rooms.unsaved." + id, linkKey = (id) => "greenroom.rooms.link." + id;
    const persist = () => {
      if (!s || demo) return;
      const p = C.kept(s);
      store.set("localStorage", keptKey(s.room), C.unsaved(s) ? JSON.stringify({ owner: me.email, rev: s.rev, card: s.card, set: p.set, name: p.name }) : "");
    };
    const kept = (id) => {
      try { const k = JSON.parse(store.get("localStorage", keptKey(id))); return k && k.owner === me.email ? k : null; } catch (_) { return null; }
    };

    // ---------- the page's whole states
    const only = (picture, title, text, ...acts) => {
      page = null;
      S.arrived();
      app.replaceChildren(S.full(el, picture, el("h1", {}, title), text && el("p", {}, text), acts.length > 0 && el("div", { class: "row" }, acts)));
    };
    const yours = () => el("a", { class: "pill white", href: "/rooms/" }, "Your rooms");
    async function signin() {
      only("speaker", "Sign in", "Use the account that is on your Mac.");
      app.querySelector("main").append(el("div", { class: "box" }, el("div", { id: "signinBox", class: "signin" })));
      try { await net.signin("signinBox", "/rooms/setup/" + location.hash); }
      catch (_) { app.querySelector("main").append(el("p", {}, "Couldn\u2019t load the sign-in form. Check your connection.")); }
    }
    const unreachable = () => {
      only("empty-room", "Can\u2019t reach Greenroom", "Check your connection. This page tries again by itself.");
      clearTimeout(timer);
      timer = setTimeout(start, 6000);
    };

    async function start() {
      if (!target) return only("empty-chair", "There is no room at this address", "", yours());
      me = await net.me();
      if (me.error) return unreachable();
      if (!me.signedIn) return signin();
      cat = await net.catalogue();
      if (!cat) return unreachable();
      const list = await net.cards();
      if (list.status === 401) return signin();
      if (list.status !== 200) return unreachable();
      if (target.kind === "new") return presets(list.body.cards || []);
      open(target.id, list.body);
    }

    function open(id, list) {
      const entry = (list.cards || []).find((c) => c.room === id), was = kept(id);
      if ((list.gone || []).includes(id) || (!entry && !(was && was.rev === 0))) {
        store.set("localStorage", keptKey(id), "");
        return gone();
      }
      s = C.saver(id, entry ? entry.card : was.card, entry ? entry.rev : 0);
      if (was) s = C.edit(s, was.set, was.name);
      shared = !!(entry && entry.shared);
      link = shared ? store.get("sessionStorage", linkKey(id)) || "" : "";
      room();
      if (was) pump();
    }

    const gone = () => only("empty-chair", C.GONE.title, C.GONE.text, yours());

    const shell = (on) => S.header(el, { on, who: me, signOut: () => net.signOut() });

    // ---------- a new room: a tile, then the same page with the room made
    // `cards`: the rooms there are, so that the new one gets a picture the fewest of them have.
    function presets(cards) {
      const R = window.RoomsRules, picture = R.next(cards.map((c) => R.photo(c.room, (c.card || {}).fields)));
      let made = false;
      const press = (p) => () => {
        if (made) return;
        made = true;
        const id = demo ? demo.room : crypto.randomUUID().toUpperCase();
        s = C.edit(C.saver(id, { name: p.name, fields: {} }, 0), Object.assign({ picture }, p.fields), p.name);
        history.replaceState(null, "", "#" + id);
        target.kind = "room"; target.id = id;
        room();
        persist();
        pump();
      };
      const tile = (p) => (p.picture && p.id !== "empty"
        ? S.photo(el, "button", p.picture, { type: "button", class: "room", onclick: press(p) }, el("h3", {}, p.title), p.line && el("p", {}, p.line))
        : el("button", { type: "button", class: "room new", onclick: press(p) }, el("span", { class: "plus" }, S.icon("plus")), el("div", {}, el("h3", {}, p.title), p.line && el("p", {}, p.line))));
      S.arrived();
      app.replaceChildren(shell("rooms"), el("main", { class: "page" }, el("h1", { class: "title" }, "New room"), el("p", { class: "lede" }, "Start from one of these. Everything can be changed."),
        el("div", { class: "rooms" }, C.presets(cat).map(tile))));
      scrollTo(0, 0);
    }

    // ---------- the room: its photo and name, the four switches, the two pictures, the background, the rest
    function room() {
      const name = el("textarea", { class: "roomname", id: "roomname", rows: 1, maxlength: 80, autocomplete: "off", "aria-label": "Room name", enterkeyhint: "done" });
      const named = () => {
        clearTimeout(nameTimer);
        const typed = C.name(name.value);
        if (typed && typed !== C.view(s).name) change({}, typed);
      };
      name.addEventListener("input", () => { clearTimeout(nameTimer); nameTimer = setTimeout(named, 900); });
      name.addEventListener("keydown", (e) => { if (e.key === "Enter") { e.preventDefault(); name.blur(); } });
      name.addEventListener("blur", () => { named(); name.value = C.view(s).name; });
      page = { name, status: el("span", { class: "status glass", role: "status" }), address: el("div", { class: "address" }), acts: el("div", { class: "row acts" }),
        panels: el("div", { class: "panels" }), body: el("div", { class: "sections" }), photo: el("img", { class: "back", alt: "" }) };
      drawn = "";
      S.arrived();
      app.replaceChildren(shell("rooms"), el("main", { class: "page" },
        el("section", { class: "photo head" }, page.photo, el("a", { class: "pill back-pill", href: "/rooms/#rooms" }, "All rooms"), page.status,
          el("div", { class: "who" }, el("h1", { class: "visually" }, "Room setup"), name, page.address), page.acts),
        page.panels, page.body, el("p", { class: "footline" }, C.FOOT)));
      scrollTo(0, 0);
      draw();
    }

    function change(set, name) {
      s = C.edit(s, set, name);
      persist();
      draw();
      pump();
    }

    async function pump() {
      if (!s || waiting) return;
      const n = C.next(s);
      if (!n.body) return;
      s = n.state;
      draw();
      const a = await net.save(n.body);
      const r = C.answered(s, a.status, a.body);
      s = r.state;
      persist();
      if (s.note === "gone") return gone();
      if (s.note === "signin") return signin();
      draw();
      if (r.wait === null) return;
      waiting = true;
      clearTimeout(timer);
      timer = setTimeout(again, r.wait);
    }
    const again = () => { clearTimeout(timer); waiting = false; pump(); };

    async function refresh() {
      if (!page || !s || s.rev === 0 || document.hidden) return;
      const before = s.rev;
      const a = await net.cards();
      if (a.status === 401) return signin();
      if (a.status !== 200 || !page || s.rev !== before) return;
      s = C.refresh(s, a.body);
      if (s.note === "gone") { persist(); return gone(); }
      const entry = (a.body.cards || []).find((c) => c.room === s.room);
      if (entry && !busy) { shared = !!entry.shared; if (!shared) link = ""; }
      draw();
    }

    // ---------- the settings
    const rowsNow = () => ((cat.sections || []).flatMap((x) => x.rows || []));
    const rowFor = (field) => rowsNow().find((r) => r.field === field);
    const ICON = { guests: "people", autoAdmit: "people", saysRunsOn: "people", questions: "question", recordOnOpen: "record", shareOnOpen: "share" };
    const tileSwitch = (row, fields) => {
      const on = C.on(row, fields);
      return el("button", { type: "button", role: "switch", class: "tog" + (on ? " on" : ""), "aria-checked": String(on), "data-key": row.field, onclick: () => change({ [row.field]: !on }) },
        el("span", { class: "tophalf" }, S.icon(ICON[row.field] || "record"), el("small", { "aria-hidden": "true" }, on ? "On" : "Off")), el("span", {}, row.title));
    };

    function audiencePanel(fields) {
      const toggle = rowFor("audienceScreen"), layout = rowFor("audienceLayout");
      if (!toggle || !layout) return null;
      const on = C.on(toggle, fields), would = Object.assign({}, fields, { audienceScreen: true });
      const choices = C.choices(layout, would), chosen = C.value(layout, fields);
      return el("section", { class: "panel aud" },
        el("div", { class: "panelhead" }, el("h2", {}, "Audience screen"),
          el("button", { type: "button", role: "switch", class: "onoff" + (on ? " on" : ""), "aria-checked": String(on), "aria-label": toggle.title, "data-key": "audienceScreen", onclick: () => change({ audienceScreen: !on }) }, on ? "On" : "Off")),
        el("p", {}, (toggle.line || "") + "."),
        V.scene(choices.find((c) => C.same(c.value, chosen)), C.view(s).name, !on),
        V.strip({ name: "audienceLayout", field: "audienceLayout", choices, chosen: on ? chosen : null, open: opened.audienceLayout,
          key: (v) => "audienceLayout:" + v, more: () => unfold("audienceLayout"), pick: (v) => change(Object.assign({ audienceScreen: true }, C.choose(layout, v))) }));
    }

    function recordingPanel(fields) {
      const separate = rowFor("separateRecording"), layout = rowFor("recordingLayout");
      if (!separate || !layout) return null;
      const own = C.on(Object.assign({}, separate, { kind: "switch" }), fields);
      const mine = { value: "__mine", title: separate.choices[0].title };
      const real = C.choices(layout, Object.assign({}, fields, { separateRecording: true }));
      const chosen = own ? C.value(layout, fields) : "__mine";
      // My own view is one more layout here: behind More, or among the four while it is the choice.
      const choices = real.concat(mine);
      return el("section", { class: "panel video" }, el("div", { class: "panelhead" }, el("h2", {}, "Recording")), el("p", {}, "What the saved video looks like."),
        V.scene(choices.find((c) => C.same(c.value, chosen)), C.view(s).name),
        V.strip({ name: "recordingLayout", field: "recordingLayout", choices, chosen, open: opened.recordingLayout,
          key: (v) => (v === "__mine" ? "separateRecording:false" : "recordingLayout:" + v), more: () => unfold("recordingLayout"),
          pick: (v) => change(v === "__mine" ? { separateRecording: false } : Object.assign({ separateRecording: true }, C.choose(layout, v))) }));
    }

    // Everything used less, as small choices.
    function rest(fields) {
      const rows = C.sections(cat, fields).filter((x) => x.id !== "open").flatMap((x) => x.rows).filter((r) => !C.PLACED.includes(r.field));
      const opens = C.sections(cat, fields).filter((x) => x.id === "open").flatMap((x) => x.rows).filter((r) => r.kind !== "switch");
      const pill = (type, row, value, title, on, press) => {
        const input = el("input", { type, name: row.field, value: String(value), "data-key": row.field + ":" + value });
        input.checked = on;
        input.addEventListener("change", press);
        return el("label", { class: "choice" }, input, el("span", {}, title));
      };
      const group = (row) => {
        if (row.kind === "switch") {
          const on = C.on(row, fields);
          return el("div", { class: "group" }, el("div", {}, el("b", {}, row.title), C.under(row, on) && el("small", {}, C.under(row, on))),
            el("button", { type: "button", role: "switch", class: "onoff" + (on ? " on" : ""), "aria-checked": String(on), "aria-label": row.title, "data-key": row.field, onclick: () => change({ [row.field]: !on }) }, on ? "On" : "Off"));
        }
        const many = row.kind === "many";
        return el("fieldset", { class: "group" }, el("legend", {}, row.title), el("div", { class: "choices" }, C.choices(row, fields).map((c) => pill(many ? "checkbox" : "radio", row, c.value, C.segTitle(row, c),
          many ? C.list(row, fields).includes(c.value) : C.same(c.value, C.value(row, fields)),
          () => change(many ? { [row.field]: C.toggled(row, C.view(s).fields, c.value) } : C.choose(row, c.value))))));
      };
      const all = opens.concat(rows);
      if (!all.length) return null;
      return [el("button", { type: "button", class: "pill sand moresettings", "data-key": "more:settings", "aria-expanded": String(opened.settings), onclick: () => unfold("settings") }, opened.settings ? "Fewer settings" : "More settings"),
        el("section", { class: "settings", hidden: !opened.settings, "aria-label": "More settings" }, all.map(group))];
    }
    const unfold = (what) => { opened[what] = !opened[what]; drawn = ""; draw(); };

    // ---------- sharing
    async function share(on) {
      if (busy) return;
      busy = on ? "share" : "stop";
      shareProblem = ""; copied = false;
      draw();
      const a = await net.share(s.room, on);
      busy = "";
      if (a.status === 401) return signin();
      if (a.status === 200 && on && a.body.link) { link = a.body.link; shared = true; }
      else if (a.status === 200 && !on) { link = ""; shared = false; }
      else shareProblem = a.status === 0 ? "Can\u2019t reach Greenroom. Try again." : a.body.error || "That did not work. Try again.";
      store.set("sessionStorage", linkKey(s.room), link);
      draw();
    }
    async function copy() {
      try { await navigator.clipboard.writeText(link); copied = true; }
      catch (_) { const box = app.querySelector(".linkbox"); if (box) { box.focus(); box.select(); } }
      draw();
    }
    function sharing() {
      const button = (cls, words, press, working) => el("button", { type: "button", class: "pill " + cls + (working ? " busy" : ""), "data-key": "share:" + words, disabled: !!busy, onclick: press }, words);
      const stop = button("card", "Stop sharing", () => D.ask(el, C.PROMPTS.stopSharing(), () => share(false)), busy === "stop");
      let inside;
      if (link) {
        const box = el("input", { type: "text", class: "linkbox", readonly: true, "aria-label": "Link to this room", "data-key": "share:link" });
        box.value = link;
        box.addEventListener("focus", () => box.select());
        inside = [box, el("p", {}, C.SHARE_LINE), el("div", { class: "row" }, button("deep", copied ? "Copied" : "Copy", copy), stop)];
      } else if (shared) {
        inside = [el("p", {}, C.SHARED_LINE), el("div", { class: "row" }, button("card", "Make a new link", () => D.ask(el, C.PROMPTS.newLink(), () => share(true)), busy === "share"), stop)];
      } else {
        inside = [el("p", {}, C.SHARE_LINE), el("div", { class: "row" }, button("deep", "Share this room", () => share(true), busy === "share"))];
      }
      return el("section", { class: "drop share" }, el("h2", {}, "Share"), inside, shareProblem && el("p", { class: "bad", role: "alert" }, shareProblem));
    }

    // The head: the address this room gives out, and the two presses.
    const openShare = () => {
      opened.share = true; opened.link = false; drawn = "";
      if (!shared && !link) return share(true);
      draw();
    };
    async function copyName() {
      try { await navigator.clipboard.writeText(roomLink); copiedName = true; } catch (_) { window.GrMenu.copy(roomLink); }
      drawn = ""; draw();
      setTimeout(() => { copiedName = false; drawn = ""; draw(); }, 2500);
    }

    function draw() {
      if (!page) return;
      const v = C.view(s), fields = v.fields;
      if (document.activeElement !== page.name && page.name.value !== v.name) page.name.value = v.name;
      const words = C.statusWords(s);
      if (page.status.textContent !== words) page.status.textContent = words;
      page.status.hidden = !words;
      page.status.dataset.tone = s.note === "offline" || s.note === "refused" ? "bad" : "";
      const picture = window.RoomsRules.picture(window.RoomsRules.photo(s.room, fields));
      if (page.photo.getAttribute("src") !== picture) page.photo.setAttribute("src", picture);
      const sig = JSON.stringify([fields, v.name, s.rev > 0, shared, link, busy, shareProblem, copied, roomLink, copiedName, opened]);
      if (sig === drawn) return;
      drawn = sig;
      // The room's own link, once the room is made; the same node each time.
      if (s.rev > 0 && !linkPart) linkPart = window.RoomsLink(net, s.room, () => C.view(s).name, (current, base) => { roomLink = current ? base + current : ""; draw(); });
      const active = document.activeElement, key = active && active.getAttribute("data-key");
      page.address.replaceChildren(...(s.rev > 0 ? [el("button", { type: "button", class: "addr", "data-key": "head:link", "aria-expanded": String(opened.link), onclick: () => { opened.link = !opened.link; opened.share = false; draw(); } },
        roomLink ? window.RoomsLinkRules.shown(roomLink) : "Add a link")] : []));
      page.acts.replaceChildren(...(s.rev > 0 ? [roomLink && el("button", { type: "button", class: "pill glass", "data-key": "head:copy", onclick: copyName }, copiedName ? "Copied" : "Copy link"),
        el("button", { type: "button", class: "pill white", "data-key": "head:share", "aria-expanded": String(opened.share), onclick: openShare }, "Share this room")].filter(Boolean) : []));
      // The link part keeps its own node, so typing is never rebuilt under the hand.
      if (linkPart && !page.linkBox) { page.linkBox = el("div", { class: "drop" }, linkPart); page.shareBox = el("div"); page.panels.replaceChildren(page.linkBox, page.shareBox); }
      if (page.linkBox) { page.linkBox.hidden = !opened.link; page.shareBox.replaceChildren(...(opened.share ? [sharing()] : [])); }
      const open = C.sections(cat, fields).find((x) => x.id === "open");
      page.body.replaceChildren(...[
        open && el("div", { class: "four" }, open.rows.filter((r) => r.kind === "switch").map((r) => tileSwitch(r, fields))),
        el("div", { class: "two" }, audiencePanel(fields), recordingPanel(fields)),
        rowFor("background") && V.backgrounds(rowFor("background"), fields, (set) => change(set)),
        V.pictures(window.RoomsRules.photo(s.room, fields), fields.ownPicture === true,
          (picture) => change(fields.ownPicture === undefined ? { picture } : { picture, ownPicture: false })),
        rest(fields),
      ].flat().filter(Boolean));
      if (key) { const again = app.querySelector('[data-key="' + CSS.escape(key) + '"]'); if (again && again !== document.activeElement) again.focus({ preventScroll: true }); }
    }

    // The demo's own presses, then the usual start.
    if (demo && (demo.state === "shared" || demo.state === "link")) opened.share = true;
    const began = start();
    if (demo && demo.sheet === "stop") began.then(() => D.ask(el, C.PROMPTS.stopSharing(), () => share(false)));
    if (demo && demo.press === "change") began.then(() => change({ questions: true }));
    addEventListener("online", () => { if (waiting) again(); });
    addEventListener("beforeunload", (e) => { if (s && C.unsaved(s) && !demo) e.preventDefault(); });
    addEventListener("hashchange", () => location.reload());
    document.addEventListener("visibilitychange", refresh);
    setInterval(refresh, 20000);
  });
})();
