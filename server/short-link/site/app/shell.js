// The web app's frame (docs/specs/accounts.md A7): top navigation and search (bottom tabs on a phone),
// the user's menu, a toast, the sign-in gate. Every page of /app/ calls Shell.boot({page, ...}) and draws into the content element it gets back.
// Builds elements only (never HTML from text); icons are SVG nodes made with the SVG namespace. The pure rules are in rules.js.
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, el = S.el;
  const SVG = "http://www.w3.org/2000/svg";
  const Shell = {};

  // Paths on a 24 x 24 grid, stroke only; "|" separates paths.
  const ICONS = {
    home: "M3 11.5 12 4l9 7.5|M5.5 10v10h4.5v-6h4v6h4.5V10",
    film: "M4 5h16v14H4z|M4 9.5h16|M8.5 5v4.5|M15.5 5v4.5",
    people: "M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z|M2.5 20c.6-3.4 3.2-5.5 6.5-5.5s5.9 2.1 6.5 5.5|M16 4.4a3.5 3.5 0 0 1 0 6.2|M18 14.8c1.9.7 3.1 2.4 3.5 5.2",
    gear: "M12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z|M19.4 15a1.7 1.7 0 0 0 .3 1.9l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.9-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.9.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.9 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.9l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.9.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.9-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.9V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z",
    search: "M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14z|M20.5 20.5 16 16",
    share: "M12 15V3.5|M7.5 8 12 3.5 16.5 8|M5 13v6.5h14V13",
    play: "M8 5.5v13l10.5-6.5z",
    note: "M4 5.5h16v10H9.5L5 19.5v-4H4z",
    help: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z|M9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.4-1 .9-1 1.7|M12 17h.01",
    heart: "M12 20s-7.5-4.6-7.5-10A4.3 4.3 0 0 1 12 7.4 4.3 4.3 0 0 1 19.5 10c0 5.4-7.5 10-7.5 10z",
    calendar: "M4 6.5h16V20H4z|M4 10.5h16|M8 4v4|M16 4v4",
    clock: "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z|M12 7v5l3 2",
    check: "M5 12.5 10 17.5 19 7",
    logout: "M9 4.5H5v15h4|M15 8l4 4-4 4|M19 12H9",
    laptop: "M5 6h14v9H5z|M3 19h18",
    x: "M6 6l12 12|M18 6 6 18",
    download: "M12 4v11|M7.5 10.5 12 15l4.5-4.5|M5 19.5h14",
    external: "M14 4h6v6|M20 4l-9 9|M18 14v6H4V6h6",
    chev: "M9 6l6 6-6 6",
    down: "M6 9.5l6 6 6-6",
    sort: "M8 5v14|M4.5 15.5 8 19l3.5-3.5|M16 19V5|M12.5 8.5 16 5l3.5 3.5",
    user: "M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8z|M4 20c.8-3.6 3.9-6 8-6s7.2 2.4 8 6",
    plus: "M12 5v14|M5 12h14",
    link: "M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1|M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1",
    cloud: "M7 18a4.5 4.5 0 0 1-.6-8.96A6 6 0 0 1 18 9.5a4.2 4.2 0 0 1-.5 8.5z",
    video: "M4 7h10v10H4z|M14 11l6-3v8l-6-3",
    key: "M14.5 9.5a4 4 0 1 0-3.7 5.5|M11 13l8 8|M17 19l2-2",
    more: "M5 12h.01|M12 12h.01|M19 12h.01",
    mic: "M12 14a3 3 0 0 0 3-3V6a3 3 0 0 0-6 0v5a3 3 0 0 0 3 3z|M6 11a6 6 0 0 0 12 0|M12 17v4",
  };
  Shell.icon = (name) => {
    const s = document.createElementNS(SVG, "svg");
    s.setAttribute("viewBox", "0 0 24 24"); s.setAttribute("class", "icon"); s.setAttribute("aria-hidden", "true"); s.setAttribute("focusable", "false");
    for (const d of (ICONS[name] || "").split("|")) { const p = document.createElementNS(SVG, "path"); p.setAttribute("d", d); s.appendChild(p); }
    return s;
  };
  const icon = Shell.icon;

  // The initials always; a real photo over them when the person is known by email (shared/photos.js, loaded by the page).
  Shell.avatar = (name, email, cls) => {
    const a = el("span", { class: ("av t" + R.tone(name || email) + " " + (cls || "")).trim(), "aria-hidden": "true" }, R.initials(name, email));
    if (email && window.GreenroomPhotos) window.GreenroomPhotos.decorate(a, email);
    return a;
  };
  // A row of overlapping avatars for `people` ([{name, email?}]), at most `max`, then "+n".
  Shell.avatars = (people, max, label) => {
    const list = (people || []).filter(Boolean);
    const box = el("span", { class: "avs", role: "img", "aria-label": label || list.map((p) => p.name || p.email).join(", ") });
    for (const p of list.slice(0, max || 4)) box.append(Shell.avatar(p.name, p.email, "sm"));
    if (list.length > (max || 4)) box.append(el("span", { class: "more" }, "+" + (list.length - (max || 4))));
    return box;
  };

  let toastTimer = 0, toastEl = null;
  // Shell.toast(text, bad, action?) : action = {label, run} adds one button (Undo) and keeps the toast longer.
  Shell.toast = (text, bad, action) => {
    if (!toastEl) { toastEl = el("div", { class: "toast", role: "status", "aria-live": "polite" }); document.body.append(toastEl); }
    toastEl.replaceChildren(text);
    if (action) {
      const b = el("button", { class: "toastbtn", type: "button" }, action.label);
      b.addEventListener("click", () => { toastEl.hidden = true; clearTimeout(toastTimer); action.run(); });
      toastEl.append(b);
    }
    toastEl.className = "toast" + (bad ? " err" : ""); toastEl.hidden = false;
    clearTimeout(toastTimer); toastTimer = setTimeout(() => { toastEl.hidden = true; }, action ? 10000 : bad ? 6000 : 3500);
  };

  const script = (src) => new Promise((ok, no) => { const s = document.createElement("script"); s.src = src; s.onload = ok; s.onerror = () => no(new Error(src)); document.head.append(s); });

  // A menu button: `build(menu)` is called each time it opens. Arrow keys move, Esc closes and gives the focus back.
  function menuFor(trigger, host, fill, label) {
    let menu = null;
    const close = (back) => { if (!menu) return; menu.remove(); menu = null; trigger.setAttribute("aria-expanded", "false"); if (back) trigger.focus(); };
    const open = () => {
      menu = el("div", { class: "menu", role: "menu", "aria-label": label || "Account menu" }); fill(menu);
      for (const i of menu.querySelectorAll("a,button")) i.setAttribute("role", "menuitem");
      host.append(menu); trigger.setAttribute("aria-expanded", "true");
      const first = menu.querySelector("[role=menuitem]"); if (first) first.focus();
    };
    trigger.addEventListener("click", () => (menu ? close(true) : open()));
    document.addEventListener("click", (e) => { if (menu && !host.contains(e.target)) close(false); });
    host.addEventListener("keydown", (e) => {
      if (!menu) return;
      const items = [...menu.querySelectorAll("[role=menuitem]")], i = items.indexOf(document.activeElement);
      if (e.key === "Escape") { e.preventDefault(); close(true); }
      else if (e.key === "ArrowDown") { e.preventDefault(); items[(i + 1) % items.length].focus(); }
      else if (e.key === "ArrowUp") { e.preventDefault(); items[(i - 1 + items.length) % items.length].focus(); }
      else if (e.key === "Tab") close(false);
    });
    return { close };
  }

  // The page: Shell.boot({page, mine?, titled?, search?: {placeholder, value, live(q)}}) -> {me, content, setTitle, ...} once someone is signed in.
  Shell.boot = async (o) => {
    const root = document.getElementById("app");
    try {
      const demo = R.demoMode(location.hostname, location.hash, sessionStorage.getItem("gr.app.demo"));
      if (demo) { try { sessionStorage.setItem("gr.app.demo", "1"); } catch (_) {} await script("/app/demo.js"); }
    } catch (_) { /* no demo */ }
    const me = await S.sure(() => S.me(), (a) => !a.signedIn && !a.error);
    if (me.error) { root.replaceChildren(el("div", { class: "gate solo" }, el("div", { class: "form" }, el("div", { class: "box" }, el("h1", null, "Can’t reach Greenroom"), el("p", { class: "lede" }, "Check your connection and reload."), el("button", { class: "btn primary", type: "button", id: "reload" }, "Reload"))))); document.getElementById("reload").addEventListener("click", () => location.reload()); return new Promise(() => {}); }
    if (!me.signedIn) { location.replace(S.signinUrl(o.page === "home" ? (S.takeNext(location.search) || S.HOME) : location.pathname + location.search)); return new Promise(() => {}); }
    if (o.page === "home") { const next = S.takeNext(location.search); if (next && next !== S.HOME) { location.replace(next); return new Promise(() => {}); } }

    const name = me.name || "", email = me.email || "";
    Shell.myEmail = email;   // the schedule dialog names you as the host
    const who = name || email || "You";
    const active = R.activeNav(o.page, o.mine);
    const navLink = (n) => el("a", { href: n.href, "aria-current": n.id === active ? "page" : null }, icon(n.icon), el("span", null, n.label));

    const signOut = async (btn) => {
      if (btn) btn.disabled = true;
      try { await S.signOut(S.SIGNIN); } catch (_) { if (btn) btn.disabled = false; Shell.toast("Couldn’t sign out. Check your connection.", true); }
    };
    const fillMenu = (menu) => {
      menu.append(el("div", { class: "who" }, el("b", null, who), name && email ? el("span", null, email) : null),
        el("a", { href: "/app/account/" }, icon("user"), "Account"),
        el("a", { href: "/app/account/#macs" }, icon("laptop"), "Signed-in Macs"),
        el("button", { type: "button", "data-heresay-open": "" }, el("span", { "data-heresay-mark": "currentColor" }), "App feedback"),
        el("div", { class: "sep", role: "separator" }));
      const out = el("button", { type: "button" }, icon("logout"), "Sign out");
      out.addEventListener("click", () => signOut(out));
      menu.append(out);
    };
    const meButton = (full) => {
      const b = el("button", { class: "mebtn", type: "button", "aria-haspopup": "menu", "aria-expanded": "false", "aria-label": "Account menu for " + who }, Shell.avatar(name, email),
        full ? el("span", { class: "who" }, el("b", null, who), name && email ? el("span", null, email) : null) : null);
      return b;
    };

    // sidebar
    const sideBtn = meButton(true), side = el("aside", { class: "side", "aria-label": "Greenroom" },
      el("a", { class: "brand", href: "/app/", "aria-label": "Greenroom home" },
        el("picture", { class: "full" }, el("img", { src: "/logo.svg", alt: "Greenroom", width: "120", height: "29" })),
        el("picture", { class: "rail" }, el("source", { media: "(prefers-color-scheme: dark)", srcset: "/mark-dark.svg" }), el("img", { src: "/mark.svg", alt: "", width: "33", height: "34" }))),
      el("nav", { class: "nav", "aria-label": "Main" }, ...R.NAV.map(navLink)),
      el("span", { class: "grow" }),
      el("button", { class: "sidefb", type: "button", "data-heresay-open": "", "aria-label": "App feedback" }, el("span", { "data-heresay-mark": "currentColor" }), el("span", { class: "t" }, "App feedback")));
    const meHost = el("div", { class: "me" }, sideBtn); side.append(meHost);
    menuFor(sideBtn, meHost, fillMenu);

    // top bar
    const title = el("h1", { class: "ptitle", id: "ptitle" }, o.title || R.TITLES[o.page] || "Greenroom");
    const top = el("header", { class: "top" + (o.titled ? " titled" : "") }, title);
    let input = null;
    if (o.search !== false) {
      input = el("input", { class: "field", type: "search", id: "q", placeholder: (o.search && o.search.placeholder) || "Search sessions", "aria-label": "Search sessions", autocomplete: "off", spellcheck: "false", value: (o.search && o.search.value) || "" });
      const box = el("form", { class: "search", role: "search" }, icon("search"), input, el("kbd", { "aria-hidden": "true" }, "/"));
      box.addEventListener("submit", (e) => { e.preventDefault(); if (!(o.search && o.search.live)) location.href = "/app/sessions/" + (input.value.trim() ? "?q=" + encodeURIComponent(input.value.trim()) : ""); });
      if (o.search && o.search.live) input.addEventListener("input", () => o.search.live(input.value));
      top.append(box);
    } else top.append(el("span", { class: "grow" }));
    const miniBtn = meButton(false), mini = el("div", { class: "me mini" }, miniBtn); top.append(mini);
    menuFor(miniBtn, mini, fillMenu);

    const content = el("main", { class: "page" + (o.narrow ? " narrow" : ""), id: "content", tabindex: "-1", "aria-labelledby": "ptitle" });
    const tabs = el("nav", { class: "tabs", "aria-label": "Main" },
      ...R.NAV.concat([R.ACCOUNT]).map((n) => el("a", { href: n.href, "aria-current": n.id === active || (n.id === "account" && o.page === "account") ? "page" : null }, icon(n.icon), n.id === "shared" ? "Shared" : n.label)));

    // Greenroom Lab in the menu (rules.js LAB): from what was kept at once, then asked again in the background when that is old.
    const mainNav = side.querySelector(".nav");
    const labKey = R.labHasKey(email);
    let labShown = false;
    const showLab = () => {
      if (labShown) return;
      labShown = true;
      mainNav.append(navLink(R.LAB));
      tabs.insertBefore(el("a", { href: R.LAB.href, "aria-current": active === R.LAB.id ? "page" : null }, icon(R.LAB.icon), R.LAB.label), tabs.lastChild);
    };
    const keepLab = (has) => { try { localStorage.setItem(labKey, JSON.stringify({ has, at: Date.now() })); } catch (_) { /* private mode: asked again next page */ } if (has) showLab(); };
    let keptLab = null;
    try { keptLab = localStorage.getItem(labKey); } catch (_) { /* nothing kept */ }
    const lab = R.labHas(keptLab, Date.now());
    if (lab.has || o.page === R.LAB.id) showLab();
    if (!lab.fresh && o.page !== R.LAB.id) S.api("/api/lab/has").then((r) => { if (r && r.status === 200) keepLab(r.body.has === true); }).catch(() => { /* asked again on the next page */ });

    // The approved web frame places the existing brand and navigation in the header.
    // Move the actual nodes so their links and account menu keep their behavior.
    top.prepend(side.querySelector(".nav"));
    top.prepend(side.querySelector(".brand"));
    top.insertBefore(side.querySelector(".sidefb"), mini);
    root.replaceChildren(el("a", { class: "skip", href: "#content" }, "Skip to content"), el("div", { class: "app" }, el("div", { class: "col" }, top, content)), tabs);
    document.title = (o.title || R.TITLES[o.page] || "Greenroom") + " - Greenroom";

    // "/" jumps to the search box.
    document.addEventListener("keydown", (e) => {
      if (e.key !== "/" || e.metaKey || e.ctrlKey || e.altKey || !input) return;
      const t = e.target; if (t && (t.tagName === "INPUT" || t.tagName === "TEXTAREA" || t.tagName === "SELECT" || t.isContentEditable)) return;
      e.preventDefault(); input.focus(); input.select();
    });

    return {
      me, content, input, icon, toast: Shell.toast,
      labSeen: keepLab,   // a Lab page knows for itself
      setTitle(t) { title.textContent = t; document.title = t + " - Greenroom"; },
    };
  };

  // A native dialog: Shell.dialog(title, build(body, close)) -> the dialog. Esc and the close button shut it; the focus goes back to `opener`.
  Shell.dialog = (titleText, build, opener) => {
    const dlg = el("dialog", { "aria-labelledby": "dlgTitle" });
    const x = el("button", { class: "btn ghost small", type: "button", "aria-label": "Close" }, icon("x"));
    const body = el("div", { class: "dbody" });
    dlg.append(el("div", { class: "dhead" }, el("h2", { id: "dlgTitle" }, titleText), x), body);
    const close = () => dlg.close();
    x.addEventListener("click", close);
    dlg.addEventListener("click", (e) => { if (e.target === dlg) close(); });
    dlg.addEventListener("close", () => { dlg.remove(); if (opener && opener.focus) opener.focus(); });
    build(body, close);
    document.body.append(dlg); dlg.showModal();
    return dlg;
  };

  // A small menu on a button (a row's "..."): Shell.rowMenu(label, [{label, run, danger?}]) -> the host element to put in a cell.
  Shell.rowMenu = (label, items) => {
    const host = el("div", { class: "rowmenu" });
    const btn = el("button", { class: "btn ghost small", type: "button", "aria-haspopup": "menu", "aria-expanded": "false", "aria-label": label }, icon("more"));
    host.append(btn);
    let m = null;
    m = menuFor(btn, host, (menu) => {
      for (const it of items) {
        const b = el("button", { type: "button", class: it.danger ? "danger" : "" }, it.label);
        b.addEventListener("click", () => { m.close(false); it.run(b, btn); });
        menu.append(b);
      }
    }, label);
    return host;
  };

  // A choice menu on a compact button: Shell.choiceMenu({label, items:[{value, label, hint?, danger?, sep?}], current, onPick(item), bare?}) -> {host, setCurrent(value)}.
  // The button shows the current item's label and a chevron; each item shows its label and a line saying what it means; the current one is ticked. The open menu
  // is placed against the window (position: fixed), so a scrolling list or a dialog edge never clips it.
  Shell.choiceMenu = (o) => {
    let cur = o.current;
    const host = el("div", { class: "rowmenu choice" });
    const text = el("span", null);
    const btn = el("button", { class: "btn small choicebtn", type: "button", "aria-haspopup": "menu", "aria-expanded": "false", "aria-label": o.label }, text, icon("down"));
    const labelOf = () => { const it = o.items.find((i) => i.value === cur); text.textContent = it ? it.label : ""; };
    labelOf(); host.append(btn);
    let m = null;
    m = menuFor(btn, host, (menu) => {
      menu.classList.add("choicemenu");
      for (const it of o.items) {
        if (it.sep) { menu.append(el("div", { class: "sep" })); continue; }
        const b = el("button", { type: "button", class: it.danger ? "danger" : "", role: "menuitem" }, el("span", { class: "tick" }, it.value !== undefined && it.value === cur ? icon("check") : null), el("span", { class: "ct" }, el("b", null, it.label), it.hint ? el("span", null, it.hint) : null));
        if (it.value !== undefined && o.current !== null) b.setAttribute("aria-checked", it.value === cur ? "true" : "false");
        b.addEventListener("click", () => { m.close(true); o.onPick(it); });
        menu.append(b);
      }
    }, o.label);
    btn.addEventListener("click", () => {
      const menu = host.querySelector(".menu"); if (!menu) return;
      const r = btn.getBoundingClientRect(), mh = menu.offsetHeight, mw = menu.offsetWidth;
      menu.style.position = "fixed"; menu.style.right = "auto"; menu.style.bottom = "auto";
      menu.style.left = Math.max(8, Math.min(window.innerWidth - mw - 8, o.alignRight === false ? r.left : r.right - mw)) + "px";
      menu.style.top = (r.bottom + 4 + mh > window.innerHeight - 8 && r.top - 4 - mh > 8 ? r.top - 4 - mh : r.bottom + 4) + "px";
    });
    return { host, setCurrent: (v) => { cur = v; labelOf(); } };
  };

  // Rename: one write with the rev the page last saw and a client id. Resolves R.renameOutcome (+ the toast for a conflict).
  Shell.rename = async (s, title) => {
    const r = await S.api("/api/library/sessions/" + encodeURIComponent(s.id), "PATCH", { title, baseRev: Number(s.rev) || 0, cid: R.cid() });
    const o = R.renameOutcome(r.status, r.body);
    if (o.kind === "conflict") Shell.toast(o.message, true);
    return o;
  };
  Shell.renameDialog = (s, opener, done) => Shell.dialog("Rename session", (body, close) => {
    const input = el("input", { class: "field", type: "text", maxlength: "80", value: s.title || "", "aria-label": "Session name" });
    const msg = el("p", { class: "msg", role: "status" });
    const go = el("button", { class: "btn primary", type: "submit" }, "Rename"), cancel = el("button", { class: "btn", type: "button" }, "Cancel");
    cancel.addEventListener("click", close);
    const form = el("form", { novalidate: true }, el("label", { class: "label" }, "Name"), input, msg, el("div", { class: "row" }, cancel, go));
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      const t = input.value.trim();
      if (!t) { msg.textContent = "Give the session a name."; msg.className = "msg err"; return; }
      if (t === s.title) { close(); return; }
      go.disabled = true;
      const o = await Shell.rename(s, t);
      if (o.kind === "ok" || o.kind === "conflict") { close(); done(o); return; }
      go.disabled = false; msg.textContent = o.message; msg.className = "msg err";
    });
    body.append(form);
    setTimeout(() => { input.focus(); input.select(); }, 0);
  }, opener);

  // Delete (the owner's only delete): confirm in plain words, move it to Recently deleted, then done(). The toast with Undo is Shell.undoToast.
  Shell.deleteDialog = (s, opener, done) => Shell.dialog("Delete this session?", (body, close) => {
    const msg = el("p", { class: "msg", role: "status" });
    const go = el("button", { class: "btn danger", type: "button" }, "Delete"), cancel = el("button", { class: "btn", type: "button" }, "Cancel");
    cancel.addEventListener("click", close);
    go.addEventListener("click", async () => {
      go.disabled = true;
      const r = await S.api("/api/library/sessions/" + encodeURIComponent(s.id) + "/trash", "POST", { cid: R.cid() });
      if (r.status !== 200) { go.disabled = false; msg.textContent = r.status === 403 ? "Only the owner can delete a session." : (r.body && r.body.error) || "Couldn\u2019t delete. Check your connection and try again."; msg.className = "msg err"; return; }
      close(); done();
    });
    body.append(el("p", null, R.DELETE_WORDS), msg, el("div", { class: "row" }, cancel, go));
    setTimeout(() => cancel.focus(), 0);
  }, opener);
  // "Deleted. Undo" after a delete; Undo restores it and calls back.
  Shell.undoToast = (s, restored) => Shell.toast("\u201c" + s.title + "\u201d moved to Recently deleted.", false, { label: "Undo", run: async () => {
    const r = await S.api("/api/library/sessions/" + encodeURIComponent(s.id) + "/restore", "POST", { cid: R.cid() });
    if (r.status === 200) { Shell.toast("Restored."); if (restored) restored(); } else Shell.toast("Couldn\u2019t restore. Open Recently deleted to try again.", true);
  } });

  // The empty-state block: an icon, a line that teaches, optional action elements.
  Shell.empty = (iconName, head, text, ...actions) => el("div", { class: "empty" }, el("div", { class: "art" }, icon(iconName)), el("h3", null, head), el("p", null, text), ...actions);

  // A session card (Home) and the thumbnail it shows: the YouTube picture if there is a video, else a quiet placeholder.
  Shell.thumb = (s, cls) => {
    const box = el("div", { class: cls || "thumb" }, icon("film"));
    const urls = R.thumbSources(s);
    if (urls.length) {
      const img = el("img", { alt: "", loading: "lazy", decoding: "async", referrerpolicy: "no-referrer" });
      let i = 0;
      img.addEventListener("error", () => { if (++i < urls.length) img.src = urls[i]; else img.remove(); });   // a failed picture falls back to the next, then to the icon
      img.src = urls[0]; box.append(img);
    }
    return box;
  };
  // The small cloud badge: the server's state in words and an icon, so colour is never the only signal; null for a session with no cloud copy.
  Shell.cloudBadge = (s) => {
    const info = s && R.cloudInfo(s);
    if (!info) return null;
    const b = el("span", { class: "badge cloud" + (info.tone === "warn" ? " warn" : "") }, icon(info.tone === "warn" ? "clock" : "cloud"), info.label);
    if (info.note) b.append(el("span", { class: "sub" }, " · " + info.note));
    return b;
  };
  Shell.card = (s, now) => {
    const thumb = Shell.thumb(s);
    const len = R.lengthLabel(s.started, s.ended);
    if (len && s.ended) thumb.append(el("span", { class: "len" }, len.replace(" min", "m").replace(" h ", "h ").replace(/ h$/, "h")));
    const chips = el("div", { class: "chips" });
    if (s.noteCount !== undefined) chips.append(el("span", { class: "chip", title: R.plural(s.noteCount, "piece of feedback", "pieces of feedback") }, icon("note"), String(s.noteCount), el("span", { class: "sr" }, s.noteCount === 1 ? " piece of feedback" : " pieces of feedback")));
    if (s.questionCount !== undefined) chips.append(el("span", { class: "chip", title: R.plural(s.questionCount, "question") }, icon("help"), String(s.questionCount), el("span", { class: "sr" }, s.questionCount === 1 ? " question" : " questions")));
    if (R.notRecorded(s)) chips.append(el("span", { class: "chip" }, R.NOT_RECORDED));
    if (s.hasPackage && !R.notRecorded(s)) chips.append(el("span", { class: "badge" }, s.canEdit ? "Can edit" : "Can view"));
    if (s.cloud) chips.append(Shell.cloudBadge(s));
    const people = [{ name: s.owner && s.owner.name }].concat(s.crew || []);
    return el("a", { class: "scard", href: "/app/session/?id=" + encodeURIComponent(s.id) }, thumb,
      el("div", { class: "sbody" }, el("div", { class: "stitle" }, s.title), el("div", { class: "facts" }, R.facts(s, now)), el("div", { class: "chips" }, Shell.avatars(people, 4, "People: " + people.map((p) => p.name).filter(Boolean).join(", ")), chips)));
  };

  // ---- Connect when needed (docs/specs/connect-when-needed.md). Shell.connect.open(kind, opts) is called straight from a click.
  //   kind  "workdrive" | "youtube"     opts {mail?, next?, before?(), api?}
  // The new tab is opened BEFORE the address is known (the click is what lets a browser open it; after an await it would be blocked), then pointed
  // at Zoho or Google once the server answers, and closed on an error. Where the browser refuses a new tab, the same tab goes and the result page
  // brings the person back to `next` (default: this page). `before()` runs first: save what the person typed, so it is there when they are back.
  // When the new tab finishes it says so on BroadcastChannel "greenroom-connect"; Shell.connect.onDone(fn) hears it (returns a stop function).
  const doneListeners = new Set();
  try { const ch = new BroadcastChannel("greenroom-connect"); ch.onmessage = (e) => { if (e.data && e.data.type === "connected") for (const f of [...doneListeners]) { try { f(e.data); } catch (_) { /* one listener's trouble is not another's */ } } }; } catch (_) { /* no BroadcastChannel: the pages also check on focus */ }
  const hereNext = () => R.cleanNext(location.pathname + location.search + location.hash);
  Shell.connect = {
    onDone(fn) { doneListeners.add(fn); return () => doneListeners.delete(fn); },
    here: hereNext,
    async open(kind, opts) {
      const o = opts || {};
      let w = null;
      try { w = window.open("", "_blank"); } catch (_) { w = null; }
      if (w) { try { w.opener = null; w.document.title = "Greenroom"; w.document.body.textContent = "Opening\u2026"; } catch (_) { /* a window we cannot write to still navigates */ } }
      if (o.before) { try { o.before(); } catch (_) { /* never blocks the connect */ } }
      const path = kind === "youtube" ? "/api/connections/youtube/connect" : "/api/workdrive/connect";
      const x = await (o.api || S.api)(path, "POST", { next: R.cleanNext(o.next === undefined ? hereNext() : o.next), tab: !!w, ...(o.mail ? { mail: true } : {}) });
      if (x.status === 200 && x.body && x.body.url) { if (w) w.location.href = x.body.url; else location.href = x.body.url; return { ok: true, tab: !!w }; }
      if (w) { try { w.close(); } catch (_) { /* stays */ } }
      return { ok: false, status: x.status, body: x.body || {} };
    },
  };
  // A small "Connect ..." button wired to Shell.connect.open. `after(result)` runs when the new tab reports back (or on return to this tab).
  Shell.connectButton = (label, kind, opts, cls) => {
    const b = el("button", { class: cls || "btn small", type: "button" }, label);
    b.addEventListener("click", async () => {
      b.disabled = true;
      const r = await Shell.connect.open(kind, opts);
      b.disabled = false;
      if (!r.ok) Shell.toast((r.body && (r.body.message || r.body.error)) || "Couldn\u2019t start. Try again.", true);
      else if (opts && opts.started) opts.started(r);
    });
    return b;
  };

  // I12: the small line under an invite or share form when the sender has no Mail permission: "Send from your own address?" + "Allow Zoho Mail"
  // (opens the Mail consent; WorkDrive too when it is not connected), or the organisation's "doesn't allow" line (with a note to copy for their IT admin).
  // It asks the status again when the person comes back to this tab or the connect tab reports, and tells onChange(state) whether invites now leave
  // from their own address (state "on") so a resend can say so. `opts.before` runs when Allow is pressed (save what was typed); `opts.next` is where to come back to.
  Shell.mailNote = (onChange, opts) => {
    const o = opts || {};
    const node = el("p", { class: "muted small mail-note", hidden: true });
    let last = "";
    async function refresh() {
      const x = await S.api("/api/workdrive/status");
      const st = x.status === 200 ? x.body : null, n = R.mailNotice(st), now = st && st.connected && st.mailState ? st.mailState : "";
      node.hidden = !n; node.replaceChildren();
      if (n) {
        node.append(n.text);
        if (n.action) node.append(" ", Shell.connectButton(n.action, "workdrive", { mail: true, next: o.next, before: o.before, started: () => { if (o.started) o.started(); } }));
        if (n.note) {
          const c = el("button", { class: "btn small ghost", type: "button" }, "Copy a note for your IT admin");
          c.addEventListener("click", async () => { try { await navigator.clipboard.writeText(n.note); Shell.toast("Note copied. Send it to your IT admin."); } catch (_) { Shell.toast("Couldn\u2019t copy. Try again.", true); } });
          node.append(" ", c);
        }
      }
      if (now !== last) { last = now; if (onChange) onChange(now); }
    }
    refresh();
    window.addEventListener("focus", refresh);
    Shell.connect.onDone(refresh);
    return { node, refresh };
  };
  // Live refresh, driven by the change feed (shared/changes.js; one-truth B2 rule 4: no timer polls a list).
  // Shell.pollLive({topic ("sessions"), match(ids) -> bool (optional), path, read(body) -> list or value (null: keep what is shown), signature(value), onChange(value), first}):
  // when Changes says the topic moved (and match(ids) agrees) it reads path again (cache: "no-cache"; the server answers 304) and calls onChange only when the signature moved.
  // Never while a dialog or menu is open or a text field has focus: it waits and tries again in 1.5 s (a wait on the screen, not a poll).
  // Scroll position and the focused link survive the re-draw. Returns {stop, seed}.
  const busyNow = () => { const a = document.activeElement; return !!document.querySelector("dialog[open], .menu, [role=menu]") || !!(a && (a.tagName === "INPUT" || a.tagName === "TEXTAREA" || a.tagName === "SELECT" || a.isContentEditable)); };
  Shell.pollLive = (o) => {
    let sig = null, value = o.first, pending = null, stopped = false, inflight = false, again = false, wait = 0;
    if (o.first !== undefined) sig = o.signature(o.first);
    const apply = (v) => {
      const y = window.scrollY, a = document.activeElement, href = a && a.getAttribute ? a.getAttribute("href") : null;
      o.onChange(v);
      window.scrollTo(window.scrollX, y);
      if (href && document.activeElement === document.body) { const again2 = [...document.querySelectorAll("a[href]")].find((n) => n.getAttribute("href") === href); if (again2) again2.focus({ preventScroll: true }); }
    };
    const flush = () => {
      if (stopped || !pending) return;
      if (busyNow()) { clearTimeout(wait); wait = setTimeout(flush, 1500); return; }
      const v = pending; pending = null; sig = o.signature(v); value = v; apply(v);
    };
    const run = async () => {
      if (stopped) return;
      if (inflight) { again = true; return; }
      inflight = true;
      let r = null;
      try { r = await fetch(o.path, { cache: "no-cache", credentials: "include" }); } catch (_) { r = null; }
      let v = null;
      if (r && r.status === 200) { try { v = o.read(await r.json()); } catch (_) { v = null; } }
      inflight = false;
      if (stopped) return;
      if (v !== null && o.signature(v) !== sig) { pending = v; flush(); }
      if (again) { again = false; run(); }
    };
    const off = window.Changes ? window.Changes.on(o.topic || "sessions", (ids) => { if (!o.match || o.match(ids)) run(); }) : () => {};
    return { stop() { stopped = true; clearTimeout(wait); off(); }, seed(v) { value = v; sig = o.signature(v); } };
  };
  window.GreenroomShell = Shell;
})();
