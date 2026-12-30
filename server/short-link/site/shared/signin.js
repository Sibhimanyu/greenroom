// Web sign-in (docs/specs/accounts.md A1, A2): Catalyst Authentication, Embedded type, on the AppSail origin that also serves the API.
// Shared by /app/ (landing, sign-in) and the crew page. Plain JS; the pure parts run under node too (server/questions/test/signin.test.js).
// Nothing here knows which providers exist (Zoho, Google, ...): the Catalyst console decides, the form lists them.
// Nothing here is environment-specific: /__catalyst/sdk/init.js (served by the Catalyst gateway of whichever app this page is on) carries the ZAID.
"use strict";
(function (root) {
  const S = {};

  S.SDK = "https://static.zohocdn.com/catalyst/sdk/js/4.6.2/catalystWebSDK.js";
  S.INIT = "/__catalyst/sdk/init.js";
  S.CSS = "/css/embeddediframe.css";
  S.HOME = "/app/";
  S.SIGNIN = "/app/signin/";
  S.NEXT_KEY = "gr.signin.next";
  // The same place for a different tab: kept ten minutes in localStorage, gone once used.
  S.NOTE_KEY = "gr.signin.note";
  S.BACK_KEY = "gr.signin.back";   // this tab has just come back from signing in
  S.KEEP_MS = 10 * 60 * 1000;
  S.BACK_MS = 60 * 1000;
  S.TRIES = 6;
  S.TRY_MS = 500;

  // Where to go after signing in: ONLY a path on this site (never another origin, never a scheme, never "//host"). Anything else -> /app/.
  S.safeNext = (next) => {
    if (typeof next !== "string" || next.length === 0 || next.length > 512) return S.HOME;
    if (next[0] !== "/" || next[1] === "/" || next[1] === "\\" || /[\u0000-\u001f\u007f\\]/.test(next)) return S.HOME;
    let u;
    try { u = new URL(next, "https://x.invalid"); } catch (_) { return S.HOME; }
    if (u.origin !== "https://x.invalid") return S.HOME;
    return u.pathname + u.search + u.hash;
  };

  // A presenter invite's join answer ({presenterCode, presenterToken, ...}, crew-signin-only.md) becomes what /present/ keeps after the host's Allow: the token for
  // this visit, and "carry on in this tab". Returns the page to go to. `storage` is sessionStorage (passed in so this runs under node too).
  S.savePresenter = (storage, a) => {
    storage.setItem("gr.ptoken", JSON.stringify({ code: String(a.presenterCode || a.code), token: String(a.presenterToken) }));
    storage.setItem("gr.intab", "1");
    return "/present/";
  };

  // The address a page asks for sign-in at: /app/signin/?next=<where to come back to>.
  // What a Greenroom Rooms link says on the sign-in page (`room=1`), from where it goes next. null: the page's own words.
  S.words = (next) => {
    const to = String(next || "");
    if (/^\/app\/session\/\?(.*&)?room=1(&|$)/.test(to)) return { title: "Watch the recording", lede: "Sign in with the address this was sent to, to watch it.", photo: "Watch the recording." };
    if (/^\/join\/#(.*&)?room=1(&|$)/.test(to)) return { title: "Sign in to help in this room", lede: "Use the email address your invite was sent to.", photo: "Run the room. Keep the recording." };
    return null;
  };
  S.signinUrl = (next) => S.SIGNIN + "?next=" + encodeURIComponent(S.safeNext(next));
  // What the sign-in service is told: never an invite or a share token. That part stays on this site (keep / takeNext).
  S.outward = (next) => {
    const safe = S.safeNext(next), at = safe.indexOf("#");
    return at >= 0 && /[A-Za-z0-9_-]{24,}/.test(safe.slice(at)) ? safe.slice(0, at) : safe;
  };
  // The Catalyst form's config: the provider-only form, our stylesheet, and where Catalyst sends the browser after sign-in (our landing, which forwards to ?next=).
  S.config = (next) => ({ signin_providers_only: true, css_url: S.CSS, service_url: S.HOME + "index.html?next=" + encodeURIComponent(S.outward(next)) });

  // ---- where to go after signing in: the one owner, for every sign-in on the site
  // The pages that are nowhere in particular: a kept address beats them, and asking to end on one forgets what was kept.
  const nowhere = (path) => /^\/(((app|rooms)\/)?(index\.html)?)([?#]|$)/.test(path);
  const read = (store, key) => { try { return root[store].getItem(key); } catch (_) { return null; } };
  const write = (store, key, value) => { try { if (value === null) root[store].removeItem(key); else root[store].setItem(key, value); } catch (_) {} };
  const note = () => {
    try { const n = JSON.parse(read("localStorage", S.NOTE_KEY)); if (n && Date.now() - n.at < S.KEEP_MS) return String(n.to); } catch (_) {}
    write("localStorage", S.NOTE_KEY, null);
    return null;
  };
  S.keep = (next) => {
    const safe = S.safeNext(next);
    if (nowhere(safe)) return S.forget();
    write("sessionStorage", S.NEXT_KEY, safe);
    write("localStorage", S.NOTE_KEY, JSON.stringify({ to: safe, at: Date.now() }));
  };
  S.forget = () => { write("sessionStorage", S.NEXT_KEY, null); write("localStorage", S.NOTE_KEY, null); };
  // Where this return is headed, from ?next= and what was kept; nothing is used up. `hash`: the address's own #part, which is the
  // end of `next` when the sign-in service decoded the return address once.
  S.peek = (search, hash) => {
    const h = hash === undefined ? (root.location && root.location.hash) || "" : hash;
    let n = null;
    try { n = new URLSearchParams(search || "").get("next"); } catch (_) {}
    if (n && h.length > 1 && n.indexOf("#") < 0 && !nowhere(n)) n += h;
    const kept = read("sessionStorage", S.NEXT_KEY) || note();
    // A shorter `next` never beats a kept address it is the start of.
    const pick = kept && (!n || nowhere(n) || kept.startsWith(n)) ? kept : n;
    return pick ? S.safeNext(pick) : null;
  };
  S.returning = () => Date.now() - Number(read("sessionStorage", S.BACK_KEY) || 0) < S.BACK_MS || !!note();
  // Just back from signing in, the cookie may not be there on the first ask: ask a few times (about 3 s) before saying "sign in".
  S.sure = async (ask, signedOut) => {
    const out = signedOut || ((me) => !me.signedIn);
    let a = await ask();
    for (let i = 0; i < S.TRIES && out(a) && S.returning(); i++) { await new Promise((ok) => setTimeout(ok, S.TRY_MS)); a = await ask(); }
    return a;
  };
  // "Ada Lovelace" -> "Signed in as Ada Lovelace (ada@x.org)"; a name equal to the email's start is not repeated.
  S.signedInAs = (me) => {
    if (!me || !me.signedIn) return "";
    const name = me.name || "", email = me.email || "";
    if (name && email) return "Signed in as " + name + " (" + email + ")";
    return "Signed in as " + (name || email || "you");
  };

  // ---- browser only ----
  const script = (src) => new Promise((ok, no) => {
    const s = document.createElement("script"); s.src = src; s.async = false; s.onload = ok; s.onerror = () => no(new Error("load " + src));
    document.head.appendChild(s);
  });
  let sdk = null;
  // The Catalyst web SDK, then the project's init script (order matters: init.js needs what the SDK sets up). Resolves to window.catalyst.
  S.loadSdk = () => {
    if (!sdk) sdk = script(S.SDK).then(() => script(S.INIT)).then(() => { if (!root.catalyst || !root.catalyst.auth) throw new Error("no catalyst"); return root.catalyst; }).catch((e) => { sdk = null; throw e; });
    return sdk;
  };
  // Who is signed in on this request: {signedIn, userId?, email?, name?}. A network failure reads as signed out with `error: true`.
  // Heresay (the Report button) knows who is reporting from the Greenroom sign-in, never from Zoom. Signed out = anonymous.
  // The tag loads with defer, so a call can come before it is there: try again once it has loaded.
  S.identify = (me) => {
    const go = () => {
      const H = window.Heresay; if (!H || typeof H.identify !== "function") return false;
      if (me && me.signedIn) H.identify({ id: me.userId || undefined, label: me.name || undefined, email: me.email || undefined }); else H.identify();
      return true;
    };
    if (!go()) window.addEventListener("load", go, { once: true });
  };
  S.me = async (base) => {
    try {
      const r = await fetch((base || "") + "/api/account/me", { cache: "no-store", credentials: "include" });
      if (!r.ok) return { signedIn: false, error: true };
      const me = await r.json();
      S.identify(me);
      return me;
    } catch (_) { return { signedIn: false, error: true }; }
  };
  // A call to our own API as the signed-in person (cookie), with the header the server wants on every change. Resolves {status, body}.
  // The person's own IANA time zone, so the emails they trigger say the time in it (server: mail-layout.js whenText).
  const zone = () => { try { return Intl.DateTimeFormat().resolvedOptions().timeZone || ""; } catch (_) { return ""; } };
  S.api = async (path, method, data) => {
    try {
      const r = await fetch(path, { method: method || "GET", cache: "no-store", credentials: "include", headers: { "X-Greenroom": "1", "Content-Type": "text/plain;charset=UTF-8", "X-Time-Zone": zone() }, body: data === undefined ? undefined : JSON.stringify(data) });
      let body = null; try { body = await r.json(); } catch (_) {}
      return { status: r.status, body: body || {} };
    } catch (_) { return { status: 0, body: {} }; }
  };
  // "12 Dec 2026, 14:05" (the browser's own locale); "" for nothing.
  S.when = (ms) => { const n = Number(ms); return n > 0 ? new Date(n).toLocaleString(undefined, { day: "numeric", month: "short", year: "numeric", hour: "numeric", minute: "2-digit" }) : ""; };
  // 75 -> "1:15"
  S.clock = (sec) => { const n = Math.max(0, Math.floor(Number(sec) || 0)); return Math.floor(n / 60) + ":" + String(n % 60).padStart(2, "0"); };
  // A small element: S.el("p", {class: "x"}, "text", child...). Text only, never HTML.
  S.el = (tag, attrs, ...kids) => {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) if (v !== null && v !== undefined && v !== false) e.setAttribute(k, v === true ? "" : v);
    for (const k of kids) if (k !== null && k !== undefined) e.append(k.nodeType ? k : document.createTextNode(String(k)));
    return e;
  };
  // Puts the Catalyst sign-in form into the element. `next` is remembered too, in case Catalyst drops the query on its way back.
  S.mount = async (elementId, next) => {
    const safe = S.safeNext(next);
    S.keep(safe);
    const c = await S.loadSdk();
    const box = document.getElementById(elementId);
    if (box) { box.dataset.state = "loading"; S.tune(box); }
    c.auth.signIn(elementId, S.config(safe));
  };
  // The frame is Catalyst's, but same-origin with this page, so this page can finish what the stylesheet (css/embeddediframe.css) cannot:
  // size the frame to its buttons, keep it transparent in dark mode, and make each provider tile a real keyboard button (Catalyst ships a bare
  // span with tabindex -1). Marks the box data-state="ready" once a provider button is there. Best effort: a frame that is not readable is left as it is.
  S.tune = (box) => {
    let done = false, ro = null;
    const fit = (f) => {
      let d; try { d = f.contentDocument; } catch (_) { return; }
      if (!d || !d.body) return;
      f.style.colorScheme = "light dark"; f.setAttribute("allowtransparency", "true");
      const tiles = d.querySelectorAll(".fed_div");
      for (const t of tiles) {
        if (t.getAttribute("role")) continue;
        const v = (t.getAttribute("value") || "").trim();
        t.setAttribute("role", "button"); t.setAttribute("tabindex", "0");
        t.setAttribute("aria-label", "Continue with " + (v ? v[0].toUpperCase() + v.slice(1) : "this account"));
        t.addEventListener("keydown", (e) => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); t.click(); } });
      }
      const row = d.querySelector(".fed_2show");
      if (row && tiles.length) {
        f.style.height = Math.ceil(row.getBoundingClientRect().height) + "px";
        if (!done) { done = true; box.dataset.state = "ready"; }
        if (!ro && d.defaultView.ResizeObserver) { ro = new d.defaultView.ResizeObserver(() => fit(f)); ro.observe(row); }
      }
    };
    const watch = (f) => { f.addEventListener("load", () => fit(f)); fit(f); const t = setInterval(() => { fit(f); if (done) clearInterval(t); }, 250); setTimeout(() => clearInterval(t), 20000); };
    const have = box.querySelector("iframe");
    if (have) { watch(have); return; }
    const mo = new MutationObserver(() => { const f = box.querySelector("iframe"); if (f) { mo.disconnect(); watch(f); } });
    mo.observe(box, { childList: true });
  };
  // Where the landing page should send a signed-in person (see peek); used once.
  S.takeNext = (search, hash) => {
    const to = S.peek(search, hash);
    S.forget();
    if (to) write("sessionStorage", S.BACK_KEY, String(Date.now()));
    return to;
  };
  // Ends the Catalyst session and comes back to `to` (a path on this site; the SDK needs a redirect argument).
  // A token in `to` is kept here and left out of what the sign-in service is told; /join/ takes it up again.
  S.signOut = async (to) => {
    const c = await S.loadSdk(), safe = S.safeNext(to || S.SIGNIN), out = S.outward(safe);
    if (out !== safe) S.keep(safe);
    c.auth.signOut(location.origin + out);
  };

  // The sign-in service may bring the browser back to the front page itself. Only somebody signed in with an address still
  // kept is sent on; anybody else sees the front page.
  S.arrive = async () => {
    const to = root.location.pathname === "/" && S.peek(root.location.search);
    if (!to || nowhere(to)) return;
    const page = root.document.documentElement;
    page.style.visibility = "hidden";
    let first = true;
    const me = await S.sure(async () => { const a = await S.me(); if (first && !a.signedIn) page.style.visibility = ""; first = false; return a; });
    if (me.signedIn) root.location.replace(S.takeNext(root.location.search) || to);
    else page.style.visibility = "";
  };

  if (typeof module !== "undefined" && module.exports) module.exports = S;
  else { root.GreenroomSignin = S; if (root.document) setTimeout(() => S.arrive(), 0); }
})(typeof window !== "undefined" ? window : globalThis);
