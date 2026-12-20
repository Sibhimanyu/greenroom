// Which Greenroom server a code lives on. The release app talks to the Catalyst PRODUCTION AppSail app and test builds to the
// DEVELOPMENT one, and this one website serves both, so a page looks its code up on production first and, only when production
// does not know it (404) or cannot be reached, on development. The server that knows the code is used for everything else the
// page does with that code. Plain JS, no DOM: it runs under node too (server/questions/test/api-rules.test.js).
// A page served by one of the two AppSail apps (its own address is Api.PROD or Api.DEV) uses ONLY that app: no fallback.
// Pages on localhost keep the production-first lookup above. (greenroom.onslate.in is retired: it only redirects here.)
// Pages load this file themselves with a fresh ?t= (the bootstraps never change; browsers cache them for a year).
"use strict";
(function (root) {
  const Api = {};

  Api.PROD = "https://greenroom.catalystappsail.in";
  Api.DEV = "https://greenroom-50047860247.development.catalystappsail.in";

  // The app a page must stick to: its own origin when that is one of the two AppSail apps, else null (pure: takes the origin).
  Api.pin = (origin) => (origin === Api.PROD || origin === Api.DEV ? origin : null);
  Api.PINNED = Api.pin(root.location && root.location.origin);
  // The address links and shown text in a page use for the site itself: the page's own origin when it is served by one of the
  // AppSail apps (or by localhost, for development), else production (pure: takes the origin).
  Api.siteOrigin = (origin) => Api.pin(origin) || (/^http:\/\/(localhost|127\.0\.0\.1)(:[0-9]+)?$/.test(String(origin || "")) ? origin : Api.PROD);
  Api.siteHost = (origin) => Api.siteOrigin(origin).replace(/^https?:\/\//, "");
  Api.SITE = Api.siteOrigin(root.location && root.location.origin);

  // Where a page's calls go before a code is known: its own app, else production.
  Api.DEFAULT = Api.PINNED || Api.PROD;

  // Does an answer from production settle it? 200 (found), 429 (production knows it is being guessed at), and a 404 that says the
  // session ended (production knew the code) stay on production. A plain 404, a server error, or no answer at all go on to development.
  Api.settled = (r) => {
    if (!r) return false;
    if (r.status === 200 || r.status === 429) return true;
    if (r.status === 404 && r.body && r.body.ended) return true;
    return false;
  };

  const ask = (doFetch, origin, code) =>
    doFetch(origin + "/api/questions/code/" + code, { cache: "no-store" })
      .then((x) => Promise.resolve(x.json()).catch(() => ({})).then((body) => ({ origin, status: x.status, body })))
      .catch(() => ({ origin, status: 0, body: null }));

  // -> { origin, status, body }: the server that knows `code` (status 200), else the answer worth showing as the error (production's
  // when production answered, otherwise development's). `origin` is then production's, the default.
  Api.lookup = async (code, doFetch, o) => {
    const pin = o && "pin" in o ? o.pin : Api.PINNED;
    if (pin) return ask(doFetch, pin, code);
    const prod = (o && o.prod) || Api.PROD, dev = (o && o.dev) || Api.DEV;
    const p = await ask(doFetch, prod, code);
    if (Api.settled(p)) return p;
    const d = await ask(doFetch, dev, code);
    if (d.status === 200 || d.status === 429 || (d.status === 404 && d.body && d.body.ended)) return d;
    return p.status ? { ...p, origin: prod } : { ...d, origin: prod };
  };

  // What a page has learned this tab: code -> origin (sessionStorage when there is one), so the next page does not look again.
  const KEY = (code) => "gr.api." + code;
  const mem = {};
  const disk = () => { try { return root.sessionStorage || null; } catch (_) { return null; } };
  Api.remember = (code, origin) => { mem[code] = origin; try { const d = disk(); if (d) d.setItem(KEY(code), origin); } catch (_) {} };
  Api.recall = (code) => {
    if (mem[code]) return mem[code];
    try { const d = disk(); const v = d && d.getItem(KEY(code)); if (v === Api.PROD || v === Api.DEV) return v; } catch (_) {}
    return null;
  };

  // The lookup a page makes when a code arrives: remembers where it was found.
  Api.find = async (code, doFetch) => {
    const r = await Api.lookup(code, doFetch || root.fetch.bind(root));
    if (r.status === 200) Api.remember(code, r.origin);
    return r;
  };

  // Just the origin, for a code already accepted before (a saved session): remembered, else looked up, else production.
  Api.originFor = async (code, doFetch) => Api.PINNED || Api.recall(code) || (await Api.find(code, doFetch)).origin;

  if (typeof module !== "undefined" && module.exports) module.exports = Api;
  else root.GreenroomApi = Api;
})(typeof window !== "undefined" ? window : globalThis);
