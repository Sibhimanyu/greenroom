// Lab's frame (docs/specs/lab-admin.md LA6): the top bar with Today / Recordings / Admin, the account menu, and the page for an account that may
// not use Lab. Loaded after app/shell.js (copied by ../build.sh), whose dialog, toast, empty block and avatar stay; only boot() is Lab's.
"use strict";
(function () {
  const R = window.AppRules, S = window.GreenroomSignin, Sh = window.GreenroomShell, L = window.LabRules, el = S.el;
  R.TITLES = { ...R.TITLES, lab: "Recordings", deleted: "Recently deleted" };

  const never = () => new Promise(() => {});
  const isAdmin = (lab) => lab.role === "owner" || lab.role === "admin";
  const signIn = () => { location.replace(S.signinUrl(location.pathname + location.search)); return never(); };

  const signOut = async () => {
    try { await S.signOut(S.signinUrl(location.pathname + location.search)); } catch (_) { Sh.toast("Couldn’t sign out. Check your connection.", true); }
  };

  // The account menu: arrows move, Esc closes and gives the focus back.
  function account(me, extras) {
    const who = me.name || me.email || "You";
    const btn = el("button", { class: "lb-me", type: "button", "aria-haspopup": "menu", "aria-expanded": "false", "aria-label": "Account menu for " + who }, Sh.avatar(me.name, me.email, "lb-av t-" + L.tone(me.email)));
    const host = el("div", { class: "me" }, btn);
    let menu = null;
    const close = (back) => { if (!menu) return; menu.remove(); menu = null; btn.setAttribute("aria-expanded", "false"); if (back) btn.focus(); };
    btn.addEventListener("click", () => {
      if (menu) return close(true);
      menu = el("div", { class: "menu", role: "menu", "aria-label": "Account menu" },
        el("div", { class: "who" }, el("b", null, who), me.name ? el("span", null, me.email) : null));
      for (const x of extras) menu.append(el("a", { href: x.href, role: "menuitem" }, x.label));
      const fb = el("button", { type: "button", role: "menuitem", "data-heresay-open": "" }, "App feedback");
      const out = el("button", { type: "button", role: "menuitem" }, "Sign out");
      out.addEventListener("click", signOut);
      menu.append(fb, el("div", { class: "sep", role: "separator" }), out);
      host.append(menu); btn.setAttribute("aria-expanded", "true");
      menu.querySelector("[role=menuitem]").focus();
    });
    document.addEventListener("click", (e) => { if (menu && !host.contains(e.target)) close(false); });
    host.addEventListener("keydown", (e) => {
      if (!menu) return;
      const items = [...menu.querySelectorAll("[role=menuitem]")], i = items.indexOf(document.activeElement);
      if (e.key === "Escape") { e.preventDefault(); close(true); }
      else if (e.key === "ArrowDown") { e.preventDefault(); items[(i + 1) % items.length].focus(); }
      else if (e.key === "ArrowUp") { e.preventDefault(); items[(i - 1 + items.length) % items.length].focus(); }
      else if (e.key === "Tab") close(false);
    });
    return host;
  }

  const brand = (lab) => el("a", { class: "lb-brand", href: "/" }, el("img", { src: "/mark.svg", alt: "", width: "24", height: "25" }), el("span", { class: "n" }, "Greenroom Lab"), el("span", { class: "lab", hidden: !lab }, lab || ""));

  // A whole page in the middle: a heading, words and buttons. Used before there is anything else to draw.
  function whole(root, me, heading, words, ...actions) {
    const h = el("h1", { tabindex: "-1" }, heading);
    root.replaceChildren(el("header", { class: "lb-top" }, brand(""), el("div"), el("div", { class: "lb-right" }, me ? account(me, []) : null)),
      el("main", { class: "page lb-center", id: "content" }, h, el("p", { class: "lb-muted" }, words), el("div", { class: "lb-actions" }, ...actions)));
    h.focus({ preventScroll: true });
    document.title = heading + " - Greenroom Lab";
  }
  // Screen 1b: an account outside the company's domain can open nothing in Lab.
  Sh.otherAccount = (me, body) => {
    const b = el("button", { class: "btn primary", type: "button" }, "Use another account");
    b.addEventListener("click", signOut);
    whole(document.getElementById("app"), me, L.domainHeading(body && body.domains), "You are signed in as " + (me.email || me.name) + ".", b);
    return never();
  };

  // The bar over every page. nav: "today" | "recordings" | "admin" | "" (none). lab: the name beside the brand. admin: the lab Admin opens.
  Sh.bar = (me, o) => {
    const admin = (o.labs || []).filter(isAdmin)[0] || null;
    const link = (id, href, label, extra) => el("a", { href, "aria-current": o.nav === id ? "page" : null }, label, extra || null);
    const count = el("span", { class: "lb-count", hidden: true });
    const nav = o.nav ? el("nav", { class: "lb-seg lb-nav", "aria-label": "Main" },
      link("today", "/", "Today"), link("recordings", "/recordings/", "Recordings"),
      admin ? link("admin", "/admin/?place=" + encodeURIComponent((o.adminPlace || admin.place)), "Admin", count) : null) : null;
    const extras = [{ label: "Recordings", href: "/recordings/" }, { label: "Recently deleted", href: "/deleted/" }, { label: "Account", href: "/app/account/" }];
    const top = el("header", { class: "lb-top" }, brand(o.lab), el("div", { class: "lb-navwrap" }, nav), el("div", { class: "lb-right" }, account(me, extras)));
    const setCount = (n) => { count.hidden = !(n > 0); count.textContent = String(n); count.setAttribute("aria-label", n + " waiting"); };
    // The number of requests waiting, over every lab this person runs.
    const counts = async () => {
      let n = 0;
      for (const lab of (o.labs || []).filter(isAdmin)) {
        const r = await S.api("/api/labs/" + encodeURIComponent(lab.place) + "/requests");
        if (r.status === 200) n += (r.body.requests || []).length;
      }
      setCount(n);
      return n;
    };
    if (nav && admin) counts();
    return { top, setCount, counts, setLab(name) { const s = top.querySelector(".lb-brand .lab"); s.textContent = name || ""; s.hidden = !name; } };
  };

  // Sh.boot({page, nav?, lab?(labs) -> name, adminPlace?, title}) -> {me, content, labs, labsError, ...} once someone who may use Lab is signed in.
  // Every page asks for the labs first: that is also where the server says whether this account may use Lab at all.
  Sh.boot = async (o) => {
    const root = document.getElementById("app");
    const me = await S.sure(() => S.me(), (a) => !a.signedIn && !a.error);
    const reload = () => { const b = el("button", { class: "btn primary", type: "button" }, "Try again"); b.addEventListener("click", () => location.reload()); return b; };
    if (me.error) { whole(root, null, "Can’t reach Greenroom Lab", navigator.onLine === false ? "You are offline. Connect, then try again." : "Check your connection, then try again.", reload()); window.addEventListener("online", () => location.reload(), { once: true }); return never(); }
    if (!me.signedIn) return signIn();
    const r = await S.api("/api/labs");
    if (r.status === 401) return signIn();
    if (r.status === 403 && r.body.code === "labs_domain") return Sh.otherAccount(me, r.body);
    const data = r.status === 200 ? r.body : null;
    const labs = (data && data.labs) || [];
    const mine = labs.filter((l) => l.role);
    const nav = o.nav !== undefined ? o.nav : (o.page === "home" ? "today" : "recordings");
    const labName = o.lab ? o.lab(labs) : mine.length === 1 ? mine[0].name : "";
    const bar = Sh.bar(me, { nav, lab: labName, labs, adminPlace: o.adminPlace });
    const content = el("main", { class: "page", id: "content", tabindex: "-1" });
    root.replaceChildren(el("a", { class: "skip", href: "#content" }, "Skip to content"), bar.top, content);
    const setTitle = (t) => { document.title = t + " - Greenroom Lab"; };
    setTitle(o.title || R.TITLES[o.page] || "Greenroom Lab");
    return { me, content, labs, data, labsError: data ? null : r, bar, icon: Sh.icon, toast: Sh.toast, setTitle };
  };
})();
