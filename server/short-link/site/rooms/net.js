// What the rooms pages say to the service, and nothing else. The pages take this as one object, so the demo (demo.js, this
// computer only) can stand in for it. Same origin and the signed-in cookie; a seat in a room has its own token.
"use strict";
(function (root) {
  const Si = root.GreenroomSignin;
  const enc = encodeURIComponent;
  const net = {};

  net.me = () => Si.me();
  // Catalyst's form, sent back to /rooms/ (never through another page of the site).
  net.signin = async (boxId, next) => {
    const box = document.getElementById(boxId);
    if (box) box.dataset.state = "loading";   // the dot in look.css, until the form is there
    let c;
    try { c = await Si.loadSdk(); } catch (e) { if (box) box.dataset.state = "error"; throw e; }
    if (box) Si.tune(box);
    const safe = Si.safeNext(next);
    Si.keep(safe);   // Catalyst sometimes drops the query on its way back
    c.auth.signIn(boxId, { signin_providers_only: true, css_url: Si.CSS, service_url: "/rooms/index.html?next=" + enc(Si.outward(safe)) });
  };
  net.library = () => Si.api("/api/library/sessions");   // every recording you may open, your own and shared with you
  net.trashed = () => Si.api("/api/library/sessions?trashed=1");   // your own in Recently deleted
  net.signOut = () => Si.signOut("/rooms/");
  net.home = () => Si.api("/api/rooms/open");
  net.look = () => Si.api("/api/rooms/open?light=1");
  net.helpers = (body) => Si.api("/api/rooms/helpers", "POST", body);
  net.control = (id, body) => Si.api("/api/rooms/" + enc(id) + "/control", "POST", body);
  // Your rooms: their cards, one change at a time, the share link, and a copy taken from somebody's link.
  net.cards = () => Si.api("/api/rooms/cards");
  net.save = (body) => Si.api("/api/rooms/cards", "POST", body);
  net.share = (room, on) => Si.api("/api/rooms/share", "POST", { room, on });
  net.shared = (token) => Si.api("/api/rooms/shared/" + enc(token));
  net.add = (token) => Si.api("/api/rooms/shared/" + enc(token) + "/add", "POST", {});
  net.catalogue = async () => {
    try { const r = await fetch("/rooms/catalogue.json", { cache: "no-store" }); return r.ok ? await r.json() : null; } catch (_) { return null; }
  };
  net.changes = (fn) => { if (root.Changes) { root.Changes.on("sessions", fn); root.Changes.on("plans", fn); } };

  // Your own room, or one you were invited to help in: {code, id, cohostToken, role}.
  // With a helper code, the seat is the host's yes; anything else goes back to the asking page.
  // Somebody with no account is known by a secret this browser keeps (a Moderator only). Leave forgets it.
  const GUEST = "gr.rooms.guest", NAME = "gr.rooms.guestName";
  const kept = (k) => { try { return localStorage.getItem(k) || ""; } catch (_) { return ""; } };
  net.guest = () => ({ secret: kept(GUEST), name: kept(NAME) });
  net.makeGuest = (name) => {
    const secret = kept(GUEST) || Array.from(root.crypto.getRandomValues(new Uint8Array(32)), (b) => b.toString(16).padStart(2, "0")).join("");
    try { localStorage.setItem(GUEST, secret); localStorage.setItem(NAME, name); } catch (_) {}
    return secret;
  };
  net.forgetGuest = () => { try { localStorage.removeItem(GUEST); localStorage.removeItem(NAME); } catch (_) {} };
  const helperSeat = async (code) => {
    const secret = kept(GUEST);
    const r = await Si.api("/api/rooms/helper/" + enc(code), "POST", Object.assign({ sit: true }, secret ? { guest: secret } : {}));
    // No account and no secret: back to the asking page.
    if (r.status === 401) { root.history.replaceState(null, "", "#helper=" + code); root.location.reload(); return new Promise(() => {}); }
    if (r.status !== 200) return r;
    if (r.body.state === "in") return { status: 200, body: r.body.seat };
    // A full room is said as that: back at the asking page it would only be sent here again, for ever.
    if (r.body.state === "connecting" || r.body.state === "full") return { status: 409, body: { state: r.body.state } };
    root.history.replaceState(null, "", "#helper=" + code);
    root.location.reload();
    return new Promise(() => {});
  };
  // The host's own link to one person: this browser's secret (or its account) is who pressed Join.
  net.pick = (link, join) => Si.api("/api/rooms/pick", "POST", Object.assign({ link }, join ? { join: true } : {}, kept(GUEST) ? { guest: kept(GUEST) } : {}));
  const pickSeat = async (link) => {
    const r = await net.pick(link, true);
    if (r.status !== 200) return r;
    if (r.body.state === "in") return { status: 200, body: r.body.seat };
    return { status: r.body.state === "connecting" || r.body.state === "full" ? 409 : 403, body: { state: r.body.state } };
  };
  net.seat = (target) => (target.kind === "pick" ? pickSeat(target.id) : target.kind === "helper" ? helperSeat(target.id) : target.kind === "own"
    ? Si.api("/api/library/sessions/" + enc(target.id) + "/console", "POST", {})
    : Si.api("/api/invites/" + enc(target.id) + "/join", "POST", {}));

  const url = (seat, path, more) => "/api/cohost/" + enc(seat.code) + path + "?t=" + enc(seat.cohostToken) + (more || "");
  const call = async (seat, method, path, body, more) => {
    try {
      const init = { method, cache: "no-store" };
      if (body !== undefined) { init.headers = { "Content-Type": "text/plain;charset=UTF-8" }; init.body = JSON.stringify(body); }
      const r = await fetch(url(seat, path, more), init);
      let j = null; try { j = await r.json(); } catch (_) {}
      return { status: r.status, body: j || {} };
    } catch (_) { return { status: 0, body: {} }; }
  };
  net.action = (seat, body) => call(seat, "POST", "/action", body);
  net.question = (seat, body) => call(seat, "POST", "/question", body);
  net.note = (seat, body, id) => call(seat, "POST", "/note" + (id ? "/" + enc(id) : ""), body);
  net.message = (seat, body) => call(seat, "POST", "/message", body);   // private: {cid, to: "host" | a helper's id, text}
  // Pictures and videos (chat-media.js). The bytes are never cached.
  net.fileStart = (seat, body) => call(seat, "POST", "/file", body);
  net.fileFinish = (seat, id, body) => call(seat, "POST", "/file/" + enc(id) + "/finish", body);
  net.fileState = (seat, id) => call(seat, "GET", "/file/" + enc(id) + "/state");
  net.fileGot = (seat, id) => call(seat, "POST", "/file/" + enc(id) + "/got", {});
  net.fileDelete = (seat, id) => call(seat, "POST", "/file/" + enc(id) + "/delete", {});
  net.fileChunk = async (seat, id, n, part) => {
    try {
      const r = await fetch(url(seat, "/file/" + enc(id) + "/chunk", "&n=" + n), { method: "POST", cache: "no-store", body: part, headers: { "Content-Type": "text/plain;charset=UTF-8" } });
      let j = null; try { j = await r.json(); } catch (_) {}
      return { status: r.status, body: j || {} };
    } catch (_) { return { status: 0, body: {} }; }
  };
  net.fileGet = async (seat, id) => {
    try {
      const r = await fetch(url(seat, "/file/" + enc(id)), { cache: "no-store" });
      if (!r.ok) return { status: r.status };
      let name = ""; try { name = decodeURIComponent(r.headers.get("X-File-Name") || ""); } catch (_) {}
      let quote = null; try { quote = JSON.parse(decodeURIComponent(r.headers.get("X-File-Quote") || "null")); } catch (_) {}
      return { status: r.status, blob: await r.blob(), name, quote };
    } catch (_) { return { status: 0 }; }
  };
  net.leave = (seat) => call(seat, "POST", "/leave", {});   // the helper's place is freed; safe to call twice
  net.records = (seat, after) => call(seat, "GET", "/records", undefined, "&after=" + enc(after));
  net.picture = (seat, n, pic) => url(seat, "/preview", "&n=" + n + (pic === "audience" ? "&pic=audience" : ""));

  // The live connection: the stream, a poll while it is down, and a watchdog for one that went quiet (the service pings).
  // on(name, data) for room, state, preview, cohosts, ack, mac, question, record, title, bye; plus "live" {up} and "fail" {status}.
  const NAMES = ["room", "state", "preview", "cohosts", "ack", "mac", "question", "record", "title", "bye"];
  net.connect = (seat, on) => {
    let es = null, up = false, closed = false, lastEvent = Date.now(), attempt = 0, reopen = 0, lastAck = 0, rev = 0;
    const say = (name, data) => {
      if (closed) return;
      lastEvent = Date.now();
      if (name === "ack" && Number.isInteger(data.seq) && data.seq > lastAck) lastAck = data.seq;
      if (name === "state") rev = data.rev;
      on(name, data);
    };
    const setUp = (v) => { if (closed) return; up = v; on("live", { up: v }); };
    const drop = () => { if (es) { es.onopen = es.onerror = null; es.close(); es = null; } };
    const later = () => { clearTimeout(reopen); reopen = setTimeout(open, Math.min(15000, 1000 * Math.pow(2, attempt++))); };
    function open() {
      drop(); lastEvent = Date.now();
      es = new EventSource(url(seat, "/stream", "&files=1&after=" + lastAck));
      es.onopen = () => { attempt = 0; lastEvent = Date.now(); setUp(true); };
      es.onerror = () => { drop(); setUp(false); later(); poll(); };
      es.addEventListener("ping", () => { lastEvent = Date.now(); });
      for (const name of NAMES) es.addEventListener(name, (ev) => { let d; try { d = JSON.parse(ev.data); } catch (_) { return; } say(name, d); });
    }
    async function poll() {
      if (closed || up) return;
      const r = await call(seat, "GET", "/poll", undefined, "&files=1&rev=" + rev + "&ack=" + lastAck);
      if (closed || up) return;
      if (r.status === 410 || r.status === 404 || r.status === 403) return on("fail", { status: r.status, body: r.body });
      if (r.status !== 200) return;
      const j = r.body;
      if (j.room) say("room", j.room);
      if (j.mac) say("mac", j.mac);
      if (j.state) say("state", { rev: j.rev, state: j.state });
      if (j.cohosts) say("cohosts", { cohosts: j.cohosts });
      if (j.previewN) say("preview", { n: j.previewN, pic: j.previewPic });
          if (j.audienceN) say("preview", { n: j.audienceN, pic: "audience" });
      (j.acks || []).forEach((a) => say("ack", a));
      on("live", { up: true });   // the slow way is still a way
    }
    const tick = setInterval(() => {
      if (up && Date.now() - lastEvent > 12000) { setUp(false); attempt = 0; open(); }
      else if (!up) poll();
    }, 2000);
    const wake = () => { if (!closed && !document.hidden && Date.now() - lastEvent > 6000) { attempt = 0; setUp(false); open(); } };
    document.addEventListener("visibilitychange", wake);
    // Whether this page is on screen, for where the host's line goes (crew-view.js): said at once on a change and every 10 s
    // while it is. Silence is read as "not on screen", so a phone locked without a word is covered. Focus only says it again.
    // `picture`: which live picture is on this page (a room has two), so the Mac sends only what is looked at.
    let picture = "recording";
    const view = (shown) => { fetch(url(seat, "/view"), { method: "POST", cache: "no-store", keepalive: true, headers: { "Content-Type": "text/plain;charset=UTF-8" }, body: JSON.stringify({ shown, picture }) }).catch(() => {}); };
    const seen = () => view(!document.hidden), gone = () => view(false);
    const looks = setInterval(() => { if (!document.hidden) view(true); }, 10000);
    const WATCH = [[document, "visibilitychange", seen], [root, "pageshow", seen], [root, "focus", seen], [root, "pagehide", gone]];
    for (const [at, name, fn] of WATCH) at.addEventListener(name, fn);
    seen();
    open();
    return { look(pic) { if (pic === picture || closed) return; picture = pic; seen(); }, close() { closed = true; clearInterval(tick); clearInterval(looks); clearTimeout(reopen); document.removeEventListener("visibilitychange", wake); for (const [at, name, fn] of WATCH) at.removeEventListener(name, fn); drop(); } };
  };

  // Small drawing helpers the two pages share: text only, never HTML from the service.
  net.el = (tag, attrs, ...kids) => {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs || {})) {
      if (v === null || v === undefined || v === false) continue;
      if (k.startsWith("on")) e[k] = v; else e.setAttribute(k, v === true ? "" : v);
    }
    for (const k of kids.flat(Infinity)) if (k !== null && k !== undefined && k !== false && k !== "") e.append(k.nodeType ? k : document.createTextNode(String(k)));
    return e;
  };

  // A brand picture (/shared/pictures/): it says nothing the words do not, so it has no description.
  const TALL = { "empty-chair": 800, "empty-tray": 800, speaker: 600, "small-meeting": 600, "home-recording": 600, "helper-at-the-back": 600, "raised-hand": 678, "coffee-break": 678, "empty-stage": 678, "after-the-talk": 678 };
  net.art = (name) => name && net.el("img", { class: "pic", loading: "lazy", width: 1200, height: TALL[name] || 671, alt: "", src: "/shared/pictures/" + name + ".webp" });

  // The room's own link (/api/rooms/names).
  net.names = () => Si.api("/api/rooms/names");
  net.checkName = (name, room) => Si.api("/api/rooms/names/check", "POST", { name, room });
  net.makeName = (name, room, title) => Si.api("/api/rooms/names", "POST", { name, room, title });
  net.removeName = (name) => Si.api("/api/rooms/names/remove", "POST", { name });

  // The page's own start: the demo on this computer, else the service.
  net.start = (run) => {
    const demo = root.RoomsRules.demo(location.hostname, location.hash);
    if (!demo) return run(net, null);
    const s = document.createElement("script");
    s.src = "/rooms/demo.js";
    s.onload = () => run(Object.assign({}, net, root.RoomsDemo(demo)), demo);
    document.body.appendChild(s);
  };
  root.RoomsNet = net;
})(window);
