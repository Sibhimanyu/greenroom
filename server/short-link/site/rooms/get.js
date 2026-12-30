// /rooms/get/#<token>: a room somebody shared. What it has, then Add to my rooms (signing in first if needed, and going
// on by itself afterwards).
"use strict";
(function () {
  const C = window.RoomsCards, S = window.RoomsShell, app = document.getElementById("app");
  window.RoomsNet.start((net, demo) => {
    const el = net.el;
    const token = demo ? "demo-token-0000000000" : C.token(location.hash);
    const WANT = "greenroom.rooms.add";
    const store = (value) => {
      try { if (value === undefined) return sessionStorage.getItem(WANT); if (value) sessionStorage.setItem(WANT, value); else sessionStorage.removeItem(WANT); } catch (_) {}
      return null;
    };
    let me = null, room = null, cat = null, adding = false, problem = "";

    const page = (picture, ...kids) => { window.GrLoad.ready(); app.replaceChildren(S.full(el, picture, ...kids)); };
    const yours = () => el("a", { class: "pill glass", href: "/rooms/" }, "Your rooms");
    const stopped = () => page("empty-chair", el("h1", {}, C.STOPPED.title), el("p", {}, C.STOPPED.text), el("div", { class: "row" }, yours()));

    async function start() {
      if (!token) return stopped();
      if (!app.querySelector(".grload")) app.replaceChildren(window.GrLoad.mark());
      const [a, who, k] = await Promise.all([net.shared(token), net.me(), net.catalogue()]);
      if (a.status === 404) return stopped();
      if (a.status !== 200 || !k) {
        return page("empty-room", el("h1", {}, "Can\u2019t reach Greenroom"), el("p", {}, a.status === 429 ? "Too many tries. Wait a moment." : "Check your connection."),
          el("div", { class: "row" }, el("button", { type: "button", class: "pill white", onclick: start }, "Try again")));
      }
      room = a.body; me = who; cat = k;
      show();
      if (me.signedIn && store() === token) { store(""); add(); }
    }

    function show() {
      const card = C.card(room.card), lines = C.summary(card, cat);
      const what = lines.length ? el("dl", {}, lines.map((l) => [el("dt", {}, l.title), el("dd", {}, l.text)])) : el("p", {}, C.NOTHING + ".");
      page("small-meeting", el("p", {}, "A room for you"), el("h1", {}, C.title(room.name)), room.by && el("p", {}, "Shared by " + room.by), what,
        problem && el("p", { class: "problem", role: "alert" }, problem),
        el("div", { class: "row" }, el("button", { type: "button", class: "pill white" + (adding ? " busy" : ""), disabled: adding, onclick: add }, "Add to my rooms")),
        el("p", { class: "fine" }, "You get your own copy. Changes to yours stay with you."));
    }

    async function signin() {
      store(token);
      page("speaker", el("h1", {}, "Sign in to add it"), el("p", {}, "Use the account that is on your Mac. The room is added when you are in."), el("div", { class: "box" }, el("div", { id: "signinBox", class: "signin" })));
      try { await net.signin("signinBox", "/rooms/get/#" + token); }
      catch (_) { app.querySelector("main").append(el("p", {}, "Couldn\u2019t load the sign-in form. Check your connection.")); }
    }

    async function add() {
      if (adding) return;
      if (!me.signedIn) return signin();
      adding = true; problem = "";
      show();
      const a = await net.add(token);
      adding = false;
      const v = C.addAnswer(a.status, a.body);
      if (v.view === "signin") { me = { signedIn: false }; return signin(); }
      if (v.view === "stopped") return stopped();
      if (v.view === "again") { problem = v.text; return show(); }
      const head = el("h1", { tabindex: "-1" }, "It is in your rooms");
      page("small-meeting", head, el("p", {}, C.title(room.name)), el("p", {}, "Open Greenroom on your Mac to use it."),
        el("div", { class: "row" }, el("a", { class: "pill white", href: C.openHref(v.room) }, "Open Greenroom"), yours()));
      head.focus();
    }

    const began = start();
    if (demo && demo.press === "add") began.then(() => add());
    addEventListener("hashchange", () => location.reload());
  });
})();
