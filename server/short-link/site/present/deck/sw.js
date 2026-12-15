// Serves an unpacked HTML deck to the presenter page's frame. The page writes every file into Cache Storage under
// /present/deck/<id>/<path>; this worker only answers those addresses from there (scope: /present/deck/). Nothing here
// ever goes to the network, and nothing is kept in the worker itself (a worker can be stopped at any time).
"use strict";
const CACHE = "gr-deck";
self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (e) => e.waitUntil(self.clients.claim()));
self.addEventListener("fetch", (e) => {
  const url = new URL(e.request.url);
  if (url.origin !== self.location.origin || url.pathname.indexOf("/present/deck/") !== 0 || url.pathname === "/present/deck/sw.js") return;
  if (e.request.method !== "GET" && e.request.method !== "HEAD") { e.respondWith(new Response("Not allowed.", { status: 405 })); return; }
  e.respondWith((async () => {
    const cache = await caches.open(CACHE);
    const enc = (x) => encodeURI(x).replace(/[?#]/g, (c) => encodeURIComponent(c));   // the same spelling the page stored under
    let p;
    try { p = decodeURIComponent(url.pathname); } catch (_) { return new Response("Bad address.", { status: 400 }); }
    const find = (path) => cache.match(new Request(url.origin + enc(path)), { ignoreSearch: true });
    let hit = await find(p);
    if (!hit && p.charAt(p.length - 1) === "/") hit = await find(p + "index.html");
    if (!hit) hit = await find(p + "/index.html");
    return hit || new Response("Not found.", { status: 404, headers: { "Content-Type": "text/plain" } });
  })());
});
