// /join/#i=<token> (docs/specs/crew-invites.md I14 to I24). Looks at the invite, waits while the plan has not started, asks for the Greenroom sign-in,
// and when the signed-in email is the invited one, walks the person into the crew page with the role (no code, no knock).
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.JoinRules, el = S.el;
  const box = document.getElementById("box");
  const token = R.parseHash(location.hash);
  const demo = R.demoState(location.hostname, location.hash);
  const room = R.isRoom(location.hash);   // a Greenroom Rooms invite: a room's words (shared/room-words.js)
  const here = "/join/" + (token ? "#i=" + token + (room ? "&room=1" : "") : "");
  if (room && window.RoomWords) window.RoomWords.use(document);
  let timer = 0, busy = false;

  // The mark turns while a room is opened; the header's way to the front page's code boxes is off while an invite is in hand.
  const spin = box.querySelector(".grload");
  const home = document.querySelector && document.querySelector(".join-header a");
  if (token && home) home.removeAttribute("href");
  const mark = box.querySelector("picture");
  function draw(...kids) { box.replaceChildren(mark, ...kids.filter(Boolean)); const h = box.querySelector("h1"); if (h) h.focus({ preventScroll: true }); }
  const head = (text) => el("h1", { tabindex: "-1" }, text);
  const lede = (text) => el("p", { class: "lede" }, text);
  const what = (info) => el("div", { class: "what" }, el("b", null, info.title), info.plannedAt ? el("span", null, window.PlanCountdown.absolute(info.plannedAt), info.state === "planned" || info.state === "live" ? el("b", { class: "cd" }, " · " + window.PlanCountdown.short(info.plannedAt, Date.now(), info.state)) : null) : null, info.ownerName ? el("span", null, "Hosted by " + info.ownerName) : null, el("span", { class: "role" }, "Your role: " + R.roleName(info.role)));
  const status = (text, kind) => el("p", { class: "status " + kind, role: "status" }, text);
  const button = (text, cls, fn) => { const b = el("button", { class: "btn " + (cls || ""), type: "button" }, text); b.addEventListener("click", fn); return b; };

  async function lookup() {
    if (demo) return demoInfo();
    const r = await S.api("/api/invite/" + token + (room ? "?room=1" : ""));
    if (r.status === 404) return { state: "missing" };
    if (r.status === 429) return { retry: true, text: "Too many tries. Wait a minute, then try again." };
    if (r.status !== 200) return { retry: true, text: "Couldn’t reach Greenroom. Check your connection and try again." };
    return r.body;
  }
  const meNow = async () => (demo ? demoMe() : S.sure(() => S.me(), (a) => !a.signedIn && !a.error));

  function showClosed(info) {
    if (home) home.setAttribute("href", "/");
    const p = R.plain(info.state, room ? { ...info, room: true } : info);
    const after = R.afterEnd(info);
    draw(head(p.title), p.lede ? lede(p.lede) : null, after ? (after.href ? el("div", { class: "acts" }, el("a", { class: "btn primary", href: after.href }, after.text)) : lede(after.text)) : null, info.title ? what(info) : null, status(info.state === "ended" ? "Ended" : "Closed", "closed"));
  }
  function showWaiting(info) {
    const p = R.plain("planned");
    draw(head(p.title), what(info), lede(p.lede), status("Waiting for the host", "wait"));
  }
  function showSignin(info) {
    // For the sign-in page's one line, with nothing more asked of the service (rooms/signin/signin.js).
    try { sessionStorage.setItem("gr.join.who", JSON.stringify({ next: here, host: info.ownerName || "", role: R.roleWords(info.role) })); } catch (_) {}
    const go = el("a", { class: "btn primary", href: S.signinUrl(here) }, "Sign in to join");
    draw(head("Sign in to join"), lede((info.ownerName || "The host") + " invited you as " + R.roleWords(info.role) + ". Sign in with the email this invite was sent to, " + (info.emailHint || "your address") + "."), what(info), el("div", { class: "acts" }, go), el("p", { class: "fine hint" }, "You walk straight in. There is no code to type."));
  }
  function showJoining(info) { if (room) draw(spin, head("Opening the room")); else draw(head("Joining…"), what(info), status("Opening the crew page", "wait")); }
  // The room is there but cannot take them yet: they wait here and go in by themselves.
  function showNotYet(info, text) { draw(head("Waiting for the room"), lede(text), what(info), status("Trying again by itself", "wait")); }
  function showError(text, again) { draw(head("Couldn’t join"), lede(text), el("div", { class: "acts" }, button("Try again", "primary", again))); }
  function showWrong(info, me, body) {
    const signOut = button("Sign out and use another email", "primary", async () => { signOut.disabled = true; if (demo) return; try { await S.signOut(here); } catch (_) { signOut.disabled = false; } });
    const knock = R.knockHref(body.knockCode, body.knockPath);
    draw(head("This invite is for " + (body.emailHint || info.emailHint)), lede("You are signed in as " + (me.email || "another account") + ". Sign in with the invited email to walk straight in."), what(info),
      el("div", { class: "acts" }, signOut, knock ? el("a", { class: "btn", href: knock }, "Ask to present instead") : null),
      el("p", { class: "fine hint" }, knock ? "Knocking asks the host to let you in. You will not need to sign in." : "Crew join by invite. Ask the host to add the email you are signed in with."));
  }
  function showFull(info, a) {
    draw(head("You are in as a moderator"), el("div", { class: "note", role: "status" }, a.notice), what({ ...info, role: "moderator" }), el("div", { class: "acts" }, el("a", { class: "btn primary", href: R.helperPage(room, a.invite) }, "Open the crew page")), el("p", { class: "fine hint" }, "The host can make you an operator when a seat is free."));
  }

  async function join(info) {
    if (busy) return;
    busy = true; showJoining(info);
    let r;
    if (demo) r = demoJoin(); else r = await S.api("/api/invite/" + token + "/join", "POST", room ? { room: true } : {});
    busy = false;
    if (r.status === 200 && (r.body.presenterToken || r.body.cohostToken)) S.forget();
    if (r.status === 200 && r.body.presenterToken) {   // a presenter invite: admitted into the presenter page, no code, no knock
      try { location.replace(S.savePresenter(sessionStorage, r.body)); } catch (_) { location.replace("/present/"); }
      return;
    }
    if (r.status === 200 && r.body.cohostToken) {
      try { sessionStorage.setItem(R.SAVED, R.savedCohost({ ...r.body, room })); } catch (_) {}
      if (r.body.notice) return showFull(info, r.body);
      location.replace(R.helperPage(room, r.body.invite));
      return;
    }
    if (r.status === 403 && r.body.code === "wrong_email") return showWrong(info, await meNow(), r.body);
    if (r.status === 409 && r.body.state && r.body.state !== "live") return step({ ...info, state: r.body.state, checked: true, ...(r.body.recordingLink ? { recordingLink: r.body.recordingLink } : {}), ...(r.body.ownerName ? { ownerName: r.body.ownerName } : {}), ...(r.body.joined ? { joined: true } : {}) });
    if (r.status === 401) return showSignin(info);
    if (r.status === 409 && r.body.state === "live" && r.body.error !== "host_update_required") { showNotYet(info, r.body.error); timer = setTimeout(() => step(), R.POLL_MS); return; }
    showError((r.body.error === "host_update_required" ? r.body.message : r.body.error) || "Couldn’t reach Greenroom. Check your connection and try again.", () => join(info));
  }

  // One look at the invite, then what the page does about it.
  async function step(known) {
    clearTimeout(timer);
    const info = known || await lookup();
    if (info.retry) { draw(head("Couldn’t reach Greenroom"), lede(info.text), el("div", { class: "acts" }, button("Try again", "primary", () => step()))); return; }
    const me = info.state === "live" || info.state === "ended" ? await meNow() : null;
    const what_ = R.next(info, me);
    if (what_ === "show") return showClosed(info);
    if (what_ === "wait") { showWaiting(info); timer = setTimeout(() => step(), R.POLL_MS); return; }
    if (what_ === "signin") return showSignin(info);
    return join(info);
  }

  // ---- localhost only (#demo=planned, live, signin, wrong, joining, full, ended, canceled, expired, revoked, missing): the states, for looking at.
  const DEMO = { title: "Optics, week 3", plannedAt: Date.now() + 26 * 3600000, ownerName: "Ada Lovelace", role: "operator", emailHint: "m***@zoho.com" };
  function demoInfo() { return { ...DEMO, state: demo === "missing" ? "missing" : ["signin", "wrong", "joining", "full"].includes(demo) ? "live" : demo }; }
  function demoMe() { return Promise.resolve(demo === "signin" ? { signedIn: false } : { signedIn: true, email: demo === "wrong" ? "raj@zoho.com" : "maya@zoho.com", name: "Maya" }); }
  function demoJoin() {
    if (demo === "wrong") return { status: 403, body: { code: "wrong_email", emailHint: DEMO.emailHint, knockCode: "205236", error: "This invite is for m***@zoho.com. Sign in with that email, or knock to join." } };
    if (demo === "full") return { status: 200, body: { code: "205236", id: "x", cohostToken: "t", role: "moderator", notice: "Operator seats are full. You joined as a moderator.", requested: "operator" } };
    return { status: 0, body: {} };
  }

  if (!token && !demo) {
    // A bare /join/ after signing in (or out): the invite kept on this site is opened again.
    const kept = S.peek("", "");
    if (kept && /^\/join\/#/.test(kept)) { history.replaceState(null, "", kept); location.reload(); return; }
    showClosed({ state: "missing" });
    if (S.returning()) meNow().then((me) => { if (me.signedIn) draw(head("You are signed in"), lede("Now open the link in your invite email again.")); });
    return;
  }
  if (demo === "joining") { showJoining(demoInfo()); return; }
  step();
})();
