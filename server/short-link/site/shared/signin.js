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

  // Where to go after signing in: ONLY a path on this site (never another origin, never a scheme, never "//host"). Anything else -> /app/.
  S.safeNext = (next) => {
    if (typeof next !== "string" || next.length === 0 || next.length > 512) return S.HOME;
    if (next[0] !== "/" || next[1] === "/" || next[1] === "\\" || /[\u0000-\u001f\u007f\\]/.test(next)) return S.HOME;
    let u;
    try { u = new URL(next, "https://x.invalid"); } catch (_) { return S.HOME; }
    if (u.origin !== "https://x.invalid") return S.HOME;
    return u.pathname + u.search + u.hash;
  };

  // The address a page asks for sign-in at: /app/signin/?next=<where to come back to>.
  S.signinUrl = (next) => S.SIGNIN + "?next=" + encodeURIComponent(S.safeNext(next));
  // The Catalyst form's config: the provider-only form, our stylesheet, and where Catalyst sends the browser after sign-in (our landing, which forwards to ?next=).
  S.config = (next) => ({ signin_providers_only: true, css_url: S.CSS, service_url: S.HOME + "index.html?next=" + encodeURIComponent(S.safeNext(next)) });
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
  S.me = async (base) => {
    try {
      const r = await fetch((base || "") + "/api/account/me", { cache: "no-store", credentials: "include" });
      if (!r.ok) return { signedIn: false, error: true };
      return await r.json();
    } catch (_) { return { signedIn: false, error: true }; }
  };
  // Puts the Catalyst sign-in form into the element. `next` is remembered too, in case Catalyst drops the query on its way back.
  S.mount = async (elementId, next) => {
    const safe = S.safeNext(next);
    try { sessionStorage.setItem(S.NEXT_KEY, safe); } catch (_) {}
    const c = await S.loadSdk();
    c.auth.signIn(elementId, S.config(safe));
  };
  // Where the landing page should send a signed-in person: ?next=, else what mount() remembered; consumed once.
  S.takeNext = (search) => {
    let n = null;
    try { n = new URLSearchParams(search || "").get("next"); } catch (_) {}
    let kept = null;
    try { kept = sessionStorage.getItem(S.NEXT_KEY); sessionStorage.removeItem(S.NEXT_KEY); } catch (_) {}
    const pick = n || kept;
    return pick ? S.safeNext(pick) : null;
  };
  // Ends the Catalyst session and comes back to `to` (a path on this site; the SDK needs a redirect argument).
  S.signOut = async (to) => {
    const c = await S.loadSdk();
    c.auth.signOut(location.origin + S.safeNext(to || S.SIGNIN));
  };

  if (typeof module !== "undefined" && module.exports) module.exports = S;
  else root.GreenroomSignin = S;
})(typeof window !== "undefined" ? window : globalThis);
