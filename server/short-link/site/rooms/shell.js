// What every signed-in page wears: the logo, the pill nav (Home, Rooms, Recordings), search, App feedback and the person.
// And the small things they draw alike: icons, a photo, and a full-height photo with words and one press.
"use strict";
(function (root) {
  const R = root.RoomsRules;
  const SVG = "http://www.w3.org/2000/svg";
  const ICONS = {
    search: "M11 4.500a6.500 6.500 0 1 0 .01 0zM16 16l4 4", plus: "M12 5v14M5 12h14", person: "M12 5.500a3.500 3.500 0 1 0 .01 0zM5 20c.8-4 3.500-6 7-6s6.200 2 7 6",
    people: "M9 5.500a3.500 3.500 0 1 0 .01 0zM3 19c.6-3.600 3-5 6-5s5.400 1.400 6 5M16 6a3.500 3.500 0 0 1 0 6.500M18 14.500c1.800.7 2.800 2.200 3 4.500",
    question: "M4 5h16v11H10l-4 4v-4H4zM10 9a2 2 0 1 1 2.500 2v1", record: "M12 4a8 8 0 1 0 .01 0zM12 9a3 3 0 1 0 .01 0z",
    share: "M5 4h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2zM12 14V8M9.500 10.500 12 8l2.500 2.500M8 21h8",
    auto: "M12 3c.8 5 3 7.500 8 9-5 1.500-7.200 4-8 9-.8-5-3-7.500-8-9 5-1.500 7.200-4 8-9z",
    // The services on the account page, and its "Connected" tick.
    youtube: "M6 6h12a3 3 0 0 1 3 3v6a3 3 0 0 1-3 3H6a3 3 0 0 1-3-3V9a3 3 0 0 1 3-3zM10.500 9.500v5l4.200-2.500z", workdrive: "M3 7.500A2.500 2.500 0 0 1 5.500 5h4l2 2h7A2.500 2.500 0 0 1 21 9.500v7a2.500 2.500 0 0 1-2.500 2.500h-13A2.500 2.500 0 0 1 3 16.500z",
    zoom: "M5 7h8a2 2 0 0 1 2 2v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2zM15 10.500l6-3v9l-6-3", tick: "M5 12.500l4.500 4.500L19 7.500",
  };
  const icon = (name) => {
    const s = document.createElementNS(SVG, "svg"), p = document.createElementNS(SVG, "path");
    s.setAttribute("viewBox", "0 0 24 24"); s.setAttribute("class", "i"); s.setAttribute("aria-hidden", "true"); s.setAttribute("focusable", "false");
    p.setAttribute("d", ICONS[name]);
    s.append(p);
    return s;
  };

  // The app's Report button (Heresay). Not on this computer, where the walks and the demo run.
  const feedback = () => {
    if (/^(localhost|127\.0\.0\.1)$/.test(location.hostname) || document.getElementById("heresay")) return;
    const s = document.createElement("script");
    s.id = "heresay"; s.src = "https://heresay-sibhi.web.app/sdk/v1.js";
    s.setAttribute("data-key", "pk_8Y6s_bRTEb7alKdqgXUzpnrL"); s.setAttribute("data-position", "none"); s.setAttribute("data-label", "App feedback");
    document.body.appendChild(s);
  };

  const brand = (el, href) => el("a", { class: "brand", href: href || "/", "aria-label": "Greenroom" }, el("img", { src: "/logo.svg", alt: "Greenroom", width: 108, height: 26 }));
  const photo = (el, tag, name, attrs, ...kids) => el(tag, Object.assign({}, attrs, { class: "photo " + ((attrs && attrs.class) || "") }),
    el("img", { class: "back", src: R.picture(name), alt: "", width: 1200, height: 671 }), kids);
  // A whole page that is one photo: a shared room, signing in, a room that is gone.
  const full = (el, name, ...kids) => photo(el, "main", name, { class: "full" }, brand(el, "/rooms/"), kids);

  // The header. `make` is called once; `on` marks the page, `who` is the signed-in person, `find` hears the search.
  function header(el, { on, who, signOut, find, term }) {
    const nav = el("nav", { class: "nav", "aria-label": "Pages" }, [["home", "Home", "/rooms/"], ["rooms", "Rooms", "/rooms/#rooms"], ["recordings", "Recordings", "/rooms/#recordings"]]
      .map(([id, words, href]) => el("a", { href, class: id === on ? "on" : null, "data-nav": id, "aria-current": id === on ? "page" : null }, words)));
    const input = el("input", { type: "search", "data-key": "find", placeholder: "Search", "aria-label": "Search rooms and recordings", enterkeyhint: "search", autocomplete: "off" });
    input.value = term || "";
    const form = el("form", { class: "search", role: "search" }, icon("search"), input, el("kbd", { "aria-hidden": "true" }, "/"));
    form.addEventListener("submit", (e) => { e.preventDefault(); if (!find) location.assign("/rooms/#find=" + encodeURIComponent(input.value)); });
    if (find) input.addEventListener("input", () => find(input.value));
    const right = el("div", { class: "right" }, form, el("button", { type: "button", class: "fbk", "data-heresay-open": true }, "App feedback"));
    if (who) {
      const menu = el("div", { class: "menu", hidden: true }, el("p", {}, who.email || who.name || "Signed in"), el("a", { class: "pill sand", href: "/rooms/account/" }, "Your account"), el("button", { type: "button", class: "pill sand", onclick: signOut }, "Sign out"));
      const av = el("button", { type: "button", class: "av", "aria-label": "Your account", "aria-expanded": "false" }, R.initials(who));
      const show = (open) => { menu.hidden = !open; av.setAttribute("aria-expanded", String(open)); };
      av.addEventListener("click", () => show(menu.hidden));
      document.addEventListener("click", (e) => { if (!right.contains(e.target)) show(false); });
      document.addEventListener("keydown", (e) => { if (e.key === "Escape" && !menu.hidden) { show(false); av.focus(); } });
      right.append(av, menu);
    }
    document.addEventListener("keydown", (e) => { if (e.key === "/" && !/^(INPUT|TEXTAREA)$/.test(document.activeElement.tagName) && input.getClientRects().length) { e.preventDefault(); input.focus(); } });
    feedback();
    const bar = el("header", { class: "top" }, el("a", { class: "logo", href: "/rooms/", "aria-label": "Greenroom Rooms home" }, el("img", { src: "/logo.svg", alt: "Greenroom", width: 108, height: 26 })), nav, right);
    // Written only when the page changes: home.js calls this on every look.
    let marked;
    bar.on = (page) => { if (page === marked) return; marked = page; nav.querySelectorAll("a").forEach((a) => { const is = a.getAttribute("data-nav") === page; a.className = is ? "on" : ""; if (is) a.setAttribute("aria-current", "page"); else a.removeAttribute("aria-current"); }); };
    return bar;
  }

  // Once somebody has seen a page here, the next one opens as its shapes, not as the mark.
  const IN = "gr.rooms.in";
  const arrived = () => { root.GrLoad.ready(); try { sessionStorage.setItem(IN, "1"); } catch (_) {} };
  // Home's shapes are as tall as what was last here: a greeting or a room's name may take one line or three.
  const SIZE = "gr.rooms.hero";
  function measure(main) {
    const a = main.querySelector(".hero > .live"), b = main.querySelector(".hero > .join");
    if (a && b && a.offsetHeight) try { sessionStorage.setItem(SIZE, [root.innerWidth, a.offsetHeight, b.offsetHeight].join(" ")); } catch (_) {}
  }
  function ghost(el, kind) {
    const page = root.GrLoad.ghost(kind);
    let size = [];
    try { size = (sessionStorage.getItem(SIZE) || "").split(" ").map(Number); } catch (_) {}
    if (kind === "home" && size[0] === root.innerWidth) [".gh-hero", ".gh-join"].forEach((q, i) => { page.querySelector(q).style.minHeight = size[i + 1] + "px"; });
    return page;
  }

  function boot(el, app, on, kind) {
    let seen = false;
    try { seen = sessionStorage.getItem(IN) === "1"; } catch (_) {}
    if (seen) app.replaceChildren(header(el, { on }), el("main", { class: "page" }, ghost(el, kind)));
  }

  root.RoomsShell = { header, icon, photo, full, brand, arrived, boot, ghost, measure };
})(window);
