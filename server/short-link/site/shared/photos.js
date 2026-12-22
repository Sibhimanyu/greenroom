// Real photos on every avatar (plan .context/plans/photos-everywhere.md P3). The avatar keeps its initials; a photo is laid over them
// when there is one.   GreenroomPhotos.decorate(avatarEl, email, zuid?)   GreenroomPhotos.remember(email, zuid, photoHost)
// The server only maps email -> Zoho user id (GET /api/directory/people?emails=a,b -> {photoHost, people:{email:{zuid,name}}}).
// The picture itself loads from Zoho in the reader's own browser, with the reader's own Zoho sign-in; nps=404 makes "no photo" a failed
// load, so the initials stay (never Zoho's grey default). Unknown emails are asked for in one batch every 30 ms; answers, misses too,
// are kept for the page and in sessionStorage for an hour. Demo mode (#demo on localhost) asks nothing. Needs no other script.
"use strict";
(function (root) {
  const KEY = "gr.photos.v2", KEEP_MS = 60 * 60 * 1000, BATCH_MS = 30, BATCH_MAX = 50;
  const norm = (v) => String(v || "").trim().toLowerCase();
  const emailOk = (v) => /^[^\s@,;<>()]+@[^\s@,;<>()]+\.[^\s@,;<>()]+$/.test(v) && v.length <= 254;
  const zuidOk = (v) => (/^[0-9]{3,24}$/.test(String(v || "")) ? String(v) : "");
  // The picture address; "" unless the zuid is digits and the host is one of Zoho's contacts hosts.
  const photoUrl = (zuid, host) => (zuidOk(zuid) && /^contacts\.zoho(cloud)?\.[a-z.]{2,8}$/.test(String(host || "")) ? "https://" + host + "/file?t=user&ID=" + zuid + "&fs=thumb&nps=404" : "");
  // What sessionStorage held -> {host, map} (empty when old, damaged or from another version).
  function readStore(text, now) {
    try { const j = JSON.parse(text); if (j && j.v === 1 && now - Number(j.at) < KEEP_MS && j.map && typeof j.map === "object") return { host: String(j.host || ""), map: j.map, at: Number(j.at) }; } catch (_) { /* empty */ }
    return { host: "", map: {}, at: now };
  }
  // The emails worth asking for: valid, lower-case, once, not known yet; in batches of at most 50.
  function batches(emails, known) {
    const seen = new Set(), list = [];
    for (const e of emails) { const n = norm(e); if (emailOk(n) && !seen.has(n) && !(n in known)) { seen.add(n); list.push(n); } }
    const out = [];
    for (let i = 0; i < list.length; i += BATCH_MAX) out.push(list.slice(i, i + BATCH_MAX));
    return out;
  }
  const rules = { photoUrl, readStore, batches, zuidOk, KEEP_MS, BATCH_MS, BATCH_MAX };
  if (typeof window === "undefined") { if (typeof module !== "undefined" && module.exports) module.exports = rules; return; }

  const demo = () => /^(localhost|127\.0\.0\.1)$/.test(location.hostname) && /#demo/.test(location.hash) || (() => { try { return sessionStorage.getItem("gr.app.demo") === "1" && /^(localhost|127\.0\.0\.1)$/.test(location.hostname); } catch (_) { return false; } })();
  let store = { host: "", map: {}, at: Date.now() };   // map: email -> zuid ("" = asked, no photo)
  try { store = readStore(sessionStorage.getItem(KEY), Date.now()); } catch (_) { /* no storage */ }
  const waiting = new Map();   // email -> [avatar elements]
  let timer = 0, saveTimer = 0;

  function save() {
    clearTimeout(saveTimer);
    saveTimer = setTimeout(() => { try { sessionStorage.setItem(KEY, JSON.stringify({ v: 1, at: store.at, host: store.host, map: store.map })); } catch (_) { /* full or off */ } }, 200);
  }
  // The photo over the initials. Same rules as ever: no referrer, gone when it fails or is a 1-pixel stand-in.
  function lay(av, zuid) {
    const url = photoUrl(zuid, store.host);
    if (!url) return;
    for (const old of av.querySelectorAll(":scope > img.photo")) old.remove();
    const img = document.createElement("img");
    img.className = "photo"; img.alt = ""; img.loading = "lazy"; img.decoding = "async"; img.referrerPolicy = "no-referrer"; img.setAttribute("referrerpolicy", "no-referrer");
    img.addEventListener("load", () => { if (img.naturalWidth < 8) img.remove(); });
    img.addEventListener("error", () => img.remove());
    img.src = url;
    av.append(img);
  }
  function settle(email) {
    const els = waiting.get(email);
    if (!els) return;
    waiting.delete(email);
    const z = store.map[email];
    if (z) for (const el of els) lay(el, z);
  }
  async function ask(list) {
    let body = null;
    try {
      const S = window.GreenroomSignin;
      const path = "/api/directory/people?emails=" + encodeURIComponent(list.join(","));
      if (S && S.api) { const r = await S.api(path); body = r.status === 200 ? r.body : null; }
      else { const r = await fetch(path, { cache: "no-store", credentials: "include", headers: { "X-Greenroom": "1" } }); body = r.ok ? await r.json() : null; }
    } catch (_) { body = null; }
    if (!body || typeof body.people !== "object" || !body.people) { for (const e of list) waiting.delete(e); return; }   // no answer: not remembered, asked again later
    if (body.photoHost) store.host = String(body.photoHost);
    for (const e of list) { const p = body.people[e]; store.map[e] = p ? zuidOk(p.zuid) : ""; }
    save();
    for (const e of list) settle(e);
  }
  function flush() {
    timer = 0;
    const todo = batches([...waiting.keys()], store.host ? store.map : Object.fromEntries(Object.entries(store.map).filter(([, z]) => !z)));
    for (const e of [...waiting.keys()]) if (e in store.map && (store.host || !store.map[e])) settle(e);
    for (const b of todo) ask(b);
  }
  function decorate(av, email, zuid) {
    if (!av || typeof av.append !== "function") return av;
    const e = norm(email);
    if (e && zuidOk(zuid) && !store.map[e]) { store.map[e] = zuidOk(zuid); save(); }
    if (!emailOk(e)) return av;
    if (demo()) return av;
    if (e in store.map && (store.host || !store.map[e])) { if (store.map[e]) lay(av, store.map[e]); return av; }   // a known id with no picture host yet: ask, the answer carries the host
    if (!waiting.has(e)) waiting.set(e, []);
    waiting.get(e).push(av);
    if (!timer) timer = setTimeout(flush, BATCH_MS);
    return av;
  }
  // What a search answer told: this person has this Zoho user id; the host is where pictures live.
  function remember(email, zuid, host) {
    if (host && /^contacts\./.test(String(host))) store.host = String(host);
    const e = norm(email), z = zuidOk(zuid);
    if (!emailOk(e) || !z) return;
    store.map[e] = z; save();
    if (waiting.has(e)) settle(e);
  }

  root.GreenroomPhotos = { decorate, remember, photoUrl, rules };
})(typeof window !== "undefined" ? window : globalThis);
