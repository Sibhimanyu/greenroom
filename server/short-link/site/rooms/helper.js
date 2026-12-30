// /rooms/control/#helper=123456: somebody with a room's helper code asks to join it (appsail/rooms-helpers.js). Only the room's name
// shows before the host's yes. After it, the page becomes the room (#h=123456). `view` decides what is on the screen, so it runs
// under node too.
"use strict";
(function (root) {
  // QUIET_MS: how long a room that stopped answering, or a yes the Mac has not acted on, is waited for.
  const WAIT = 3000, QUIET_MS = 60000;

  // The words and the one button for where this person stands. s: {name, me, state, retryInMs, ready, quiet, closed, offline}
  // guest: no account and not signing in, so somebody who types a name ({typed}). The host says whether they moderate or operate.
  function view(s) {
    if (s.closed) return { title: "This room has closed", text: "Or the host made a new code. Ask them for it.", home: true };
    if (s.bad) return { title: "That code isn’t valid", text: "Check the code on the host’s screen.", home: true };
    if (!s.name) return { title: "Looking for the room…", text: s.offline ? "Can’t reach Greenroom. Trying again." : "" };
    const v = { title: s.name, text: "" };
    if (s.me === null && !s.guest) return Object.assign(v, { text: "Sign in to ask to join. The host sees your name and email.", signin: true });
    const who = s.me && (s.me.name && s.me.email ? s.me.name + " (" + s.me.email + ")" : s.me.email || s.me.name);
    if (s.guest && (!s.state || s.state === "none") && !s.quiet && !s.offline && !s.away) return { title: s.name, text: "Type your name and ask. The host lets you in.", press: "Ask to join", nameField: true, signinInstead: true };
    if (s.state === "none") Object.assign(v, { text: "The host sees your name and email.", press: "Ask to join", who });
    else if (s.state === "waiting") Object.assign(v, { text: "Asking to join… Keep this page open.", who });
    else if (s.state === "expired") Object.assign(v, { text: "Nobody answered.", press: "Ask again", who });
    else if (s.state === "declined") Object.assign(v, { text: "The host said not now." + (s.retryInMs > 0 ? " You can ask again in a moment." : ""), press: s.retryInMs > 0 ? "" : "Ask again", who });
    else if (s.state === "barred") Object.assign(v, { text: "The host said not now. You can ask again when the room is opened again.", home: true });
    else if (s.state === "removed") Object.assign(v, { text: "The host removed you from this room.", home: true });
    else if (s.state === "busy") Object.assign(v, { text: "Too many people are waiting. Try again in a minute.", press: "Ask to join", who });
    else if (s.state === "own") Object.assign(v, { text: "This is your room.", yours: true });
    else if (s.state === "full") Object.assign(v, { text: "The room is full. This page tries again by itself.", home: true });
    else if (s.slow && !s.ready) Object.assign(v, { text: "The host couldn’t let you in yet.", press: "Ask again", again: true, who });
    else Object.assign(v, { text: s.ready ? "You’re in." : "You’re in. Opening the room…" });
    if (s.quiet) v.text = "The room isn’t answering. Trying again.";
    else if (s.away) v.text = "The host lost their connection. Trying again.";
    else if (s.offline) v.text = "Can’t reach Greenroom. Trying again.";
    if (s.quiet || s.offline || s.away) v.press = "";
    return v;
  }

  // The one picture for where they stand (after `view`, same s): none until the room is known.
  function picture(s) {
    if (s.closed) return "after-the-talk";
    if (s.bad) return "empty-chair";
    if (!s.name) return "";
    return s.state === "waiting" || view(s).text.startsWith("You’re in") ? "coffee-break" : "helper-at-the-back";
  }

  // Where "Enter" and the button lead for a guest: the name is needed first.
  const nameProblem = (name) => (!name ? "Type your name first." : name.length > 40 ? "Use 40 letters or fewer." : "");

  function run(net, target) {
    const Si = root.GreenroomSignin, el = net.el, app = document.getElementById("app");
    const code = target.id, path = "/api/rooms/helper/" + code, back = "/rooms/control/#helper=" + code + (target.as ? "&as=" + target.as : "");
    const s = { name: "", me: undefined, state: "", retryInMs: 0, ready: false, quiet: false, offline: false, away: false, bad: false, closed: false, slow: false, guest: false, typed: net.guest().name, problem: "" };
    let timer = 0, gone = 0, yes = 0, drawn = "", busy = false, run_ = 0, held = false;
    document.body.className = "control words";   // a page of words scrolls
    document.title = "Join a room - Greenroom Rooms";

    function draw() {
      const v = view(s), sig = JSON.stringify([v, busy, s.problem]);
      if (sig === drawn) return;
      drawn = sig;
      // The first look for the room: the mark, its words read out.
      if (!s.name && !v.text) {
        if (!app.querySelector(".grload")) app.replaceChildren(window.GrLoad.mark());
        return;
      }
      window.GrLoad.ready();
      // The whole page is drawn again: whoever has the keyboard in it keeps it, in the same box with the same words.
      const at = document.activeElement;
      held = app.contains(at) || (held && at === document.body);
      const caret = app.contains(at) && at.tagName === "INPUT" ? [at.selectionStart, at.selectionEnd] : null;
      const press = () => (s.guest && v.nameField ? askAsGuest() : send(v.again ? { ask: true, again: true, as: target.as } : { ask: true, as: target.as }));
      let field = null;
      if (v.nameField) {
        field = el("input", { type: "text", maxlength: "40", autocomplete: "name", placeholder: "Your name", "aria-label": "Your name", enterkeyhint: "go" });
        field.value = s.typed;
        field.addEventListener("input", () => { s.typed = field.value; });
        field.addEventListener("keydown", (ev) => { if (ev.key === "Enter" && !ev.isComposing) { ev.preventDefault(); askAsGuest(); } });
      }
      const button = v.press && el("button", { type: "button", class: "pill " + (v.nameField ? "deep" : "white") + (busy ? " busy" : ""), disabled: busy, onclick: press }, v.press);
      const main = window.RoomsShell.full(el, picture(s) || "helper-at-the-back",
        el("h1", {}, v.title),
        v.text && el("p", {}, v.text),
        v.who && el("p", { class: "fine" }, "Signed in as " + v.who),
        s.guest && !v.nameField && s.typed && el("p", { class: "fine" }, "As " + s.typed.trim()),
        v.signin && el("div", { class: "box" }, el("div", { id: "signinBox", class: "signin" })),
        v.nameField && el("div", { class: "box askbox" }, field, button),
        s.problem && el("p", { class: "problem", role: "alert" }, s.problem),
        el("div", { class: "row" },
          !v.nameField && button,
          v.signinInstead && el("button", { type: "button", class: "pill glass", onclick: () => { s.guest = false; s.problem = ""; draw(); } }, "Sign in instead"),
          v.who && el("button", { type: "button", class: "pill glass", onclick: () => net.signOut() }, "Use another account"),
          v.home && el("a", { class: "button pill white", href: "/" }, "Enter another code"),
          v.yours && el("a", { class: "button pill white", href: "/rooms/" }, "Your rooms")));
      main.setAttribute("role", "status");
      app.replaceChildren(main);
      if (held) {
        const title = main.querySelector("h1"), to = field || main.querySelector("button:not([disabled]), a.button") || title;
        if (to === title) title.setAttribute("tabindex", "-1");
        to.focus();
        if (to === field && caret) field.setSelectionRange(caret[0], caret[1]);
      }
      if (v.signin) net.signin("signinBox", back).catch(() => { const box = document.getElementById("signinBox"); if (box) box.textContent = "Couldn’t load the sign-in form. Check your connection."; });
    }
    const later = (ms) => { clearTimeout(timer); timer = setTimeout(() => send({}), ms); };
    function enter() {
      clearTimeout(timer);
      history.replaceState(null, "", "#h=" + code);
      location.reload();
    }
    // The answer for a code that is wrong, or whose room closed: after we knew the room it may only be a quiet Mac.
    function notThere() {
      if (!s.name) { s.bad = true; return draw(); }
      gone = gone || Date.now();
      if (Date.now() - gone > QUIET_MS) s.closed = true; else { s.quiet = true; later(10000); }
      draw();
    }
    function askAsGuest() {
      const name = s.typed.replace(/\s+/g, " ").trim();
      s.problem = nameProblem(name);
      if (s.problem) return draw();
      net.makeGuest(name);
      send({ ask: true, as: target.as });
    }
    async function send(body) {
      const mine = ++run_;
      clearTimeout(timer);
      busy = body.ask === true; if (busy) draw();
      // A guest who has not asked yet has no secret, and only looks.
      const g = s.guest ? net.guest() : null;
      const r = s.me ? await Si.api(path, "POST", body) : g && g.secret ? await Si.api(path, "POST", Object.assign({ guest: g.secret, name: g.name }, body)) : await Si.api(path);
      if (mine !== run_) return;
      busy = false;
      if (r.status === 404) return notThere();
      if (r.status === 401) { s.me = null; s.guest = false; return draw(); }
      if (r.status === 400 && s.guest) { s.problem = r.body.error || "That did not go through."; return draw(); }
      if (r.status !== 200) { s.away = !!(r.body && r.body.away); s.offline = r.status !== 429 && !s.away; draw(); return later(r.status === 429 ? 30000 : 5000); }
      gone = 0; s.quiet = s.offline = s.away = false;
      Object.assign(s, { retryInMs: 0, ready: false, problem: "" }, r.body);
      yes = s.state === "allowed" && !s.ready ? yes || Date.now() : 0;
      s.slow = !!yes && Date.now() - yes > QUIET_MS;
      draw();
      if (!s.me && !s.guest) return;
      if (s.state === "allowed" && s.ready) return enter();
      if (s.state === "waiting" || s.state === "allowed") later(WAIT);
      else if (s.state === "declined" && s.retryInMs > 0) later(s.retryInMs + 500);
    }
    (async () => {
      draw();
      const me = await net.me();
      if (me.error) { s.offline = true; draw(); return setTimeout(() => run(net, target), 8000); }
      s.me = me.signedIn ? me : null;
      s.guest = !s.me;
      send({});
    })();
    document.addEventListener("visibilitychange", () => { if (!document.hidden && (s.me || s.guest) && !s.closed && !s.bad && s.state && s.state !== "none") send({}); });
  }

  // ---------- the host's own link to one person (/rooms/helper/#in=). s: {state, room, host, name, role, offline, away}
  const A = { moderator: "a Moderator", operator: "an Operator" };
  function pickView(s) {
    const lost = s.away ? "The host lost their connection. Trying again." : s.offline ? "Can’t reach Greenroom. Trying again." : "";
    if (s.state === "used") return { title: "This link has been used", text: "Ask the host for a new one." };
    if (s.state === "gone") return { title: "This link has stopped working", text: "Ask the host for a new one." };
    if (s.state === "own") return { title: "This is your room", text: "The link is for the person you sent it to." };
    if (!s.room) return { title: "Looking for the room…", text: lost };
    const v = { title: "Help in " + s.room, text: s.host + " made you " + (A[s.role] || A.moderator) + ".", who: "This link is for " + s.name + "." };
    if (s.state === "ready") v.press = "Join as " + (s.role === "operator" ? "Operator" : "Moderator");
    else v.note = s.state === "full" ? "The room is full. This page tries again by itself." : "Opening the room…";
    if (lost) v.note = lost;
    return v;
  }

  // enter(seat): the room, in this same page. A press joins, never the page by itself, until this browser owns the link.
  function pick(net, target, enter) {
    const el = net.el, app = document.getElementById("app");
    const s = { state: "", room: "", host: "", name: "", role: "", offline: false, away: false };
    let timer = 0, drawn = "", busy = false, done = false;
    document.body.className = "control words";
    document.title = "Help in a room - Greenroom Rooms";
    function draw() {
      const v = pickView(s), sig = JSON.stringify([v, busy]);
      if (sig === drawn) return;
      drawn = sig;
      if (!s.room && !s.state && !v.text) { if (!app.querySelector(".grload")) app.replaceChildren(window.GrLoad.mark()); return; }
      window.GrLoad.ready();
      const art = s.state === "gone" || s.state === "used" || s.state === "own" ? "empty-chair" : s.state === "ready" ? "helper-at-the-back" : "coffee-break";
      const main = window.RoomsShell.full(el, art, el("h1", {}, v.title), v.text && el("p", {}, v.text), v.note && el("p", {}, v.note),
        v.who && el("p", { class: "fine" }, v.who),
        v.press && el("div", { class: "row" }, el("button", { type: "button", class: "pill white" + (busy ? " busy" : ""), disabled: busy, onclick: join }, v.press)));
      main.setAttribute("role", "status");
      app.replaceChildren(main);
    }
    const later = (ms, join_) => { clearTimeout(timer); timer = setTimeout(() => ask(join_), ms); };
    function join() {
      // The browser's secret is made at the press: it is who the link belongs to from now on.
      net.makeGuest(net.guest().name || s.name);
      busy = true; draw();
      ask(true);
    }
    async function ask(joining) {
      clearTimeout(timer);
      const r = await net.pick(target.id, joining);
      if (done) return;
      busy = false;
      if (r.status === 404) { s.state = "gone"; return draw(); }
      if (r.status !== 200) {
        s.away = !!(r.body && r.body.away); s.offline = r.status !== 429 && !s.away;
        draw();
        return later(r.status === 429 ? 30000 : 5000, joining);
      }
      s.offline = s.away = false;
      Object.assign(s, r.body);
      if (s.state === "in" && r.body.seat) { done = true; clearTimeout(timer); return enter(r.body.seat); }
      if (s.state === "removed") s.state = "gone";
      draw();
      // Yours already: straight in. Waiting for the host, or for a place: asked again.
      if (s.state === "in") return ask(true);
      if (s.state === "connecting") later(WAIT, true);
      else if (s.state === "full") later(10000, true);
      else if (s.state === "ready") later(10000, false);   // the host may take it back while it is being read
    }
    // No link to ask about (a broken address): said as a link that stopped working.
    if (!target) { s.state = "gone"; return draw(); }
    draw();
    ask(false);
  }

  if (typeof module !== "undefined" && module.exports) module.exports = { view, picture, pickView };
  else { root.RoomsAsk = run; root.RoomsPick = pick; }
})(typeof window !== "undefined" ? window : globalThis);
