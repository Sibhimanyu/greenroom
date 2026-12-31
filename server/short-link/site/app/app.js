// /app/ Home (docs/specs/accounts.md A7): a greeting, "Join a session" (a six-digit code, same checks as the site home), recent sessions,
// what is shared with me, and a getting-started card while there is nothing yet. Signed out -> sign-in (shell.js).
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;
  const RELEASES = "https://github.com/Sibhimanyu/greenroom/releases/latest";
  const HomeRules = () => window.HomeRules;

  // ---- Join a session: six boxes; the server says what the code is for.
  function joinCard() {
    const boxes = el("div", { class: "boxes", role: "group", "aria-label": "Session code, six digits" });
    const inputs = [];
    for (let i = 0; i < 6; i++) {
      const b = el("input", { type: "text", inputmode: "numeric", pattern: "[0-9]*", maxlength: "1", autocomplete: i === 0 ? "one-time-code" : "off", "aria-label": "Digit " + (i + 1), spellcheck: "false" });
      inputs.push(b); boxes.append(b);
    }
    const go = el("button", { class: "btn primary", type: "submit" }, "Continue");
    const msg = el("p", { class: "msg joinmsg", role: "status" });
    const form = el("form", { class: "joinform", novalidate: true, autocomplete: "off" }, boxes, go);
    const card = el("section", { class: "card join", "aria-labelledby": "joinTitle" },
      el("div", { class: "copy" }, el("h2", { id: "joinTitle" }, "Join a session"), el("p", null, "Type the six-digit code shown in Greenroom. No account needed. The crew joins from Live now, with an invite.")), form, msg);
    const value = () => inputs.map((i) => i.value).join("");
    const fill = (text, from) => { const d = String(text || "").replace(/[^0-9]/g, ""); let k = from; for (const c of d) { if (k > 5) break; inputs[k++].value = c; } inputs[Math.min(k, 5)].focus(); };
    inputs.forEach((b, i) => {
      b.addEventListener("input", () => { boxes.classList.remove("bad"); msg.textContent = ""; const d = b.value.replace(/[^0-9]/g, ""); b.value = ""; if (d) fill(d, i); });
      b.addEventListener("keydown", (e) => {
        if (e.key === "Backspace" && !b.value && i > 0) { e.preventDefault(); inputs[i - 1].value = ""; inputs[i - 1].focus(); }
        else if (e.key === "ArrowLeft" && i > 0) { e.preventDefault(); inputs[i - 1].focus(); }
        else if (e.key === "ArrowRight" && i < 5) { e.preventDefault(); inputs[i + 1].focus(); }
      });
      b.addEventListener("focus", () => b.select());
      b.addEventListener("paste", (e) => { e.preventDefault(); fill((e.clipboardData || window.clipboardData).getData("text"), 0); });
    });
    const say = (t, bad) => { msg.textContent = t; msg.className = "msg joinmsg" + (bad ? " err" : ""); };
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      const H = HomeRules(), code = value();
      if (!H || !H.isCode(code)) { say("The code has six digits. It is on the host’s screen in Greenroom.", true); boxes.classList.add("bad"); inputs[Math.min(code.length, 5)].focus(); return; }
      go.disabled = true; say("Checking…");
      let status = 0, body = {};
      try { const r = await fetch("/api/questions/code/" + code, { cache: "no-store" }); status = r.status; body = await r.json().catch(() => ({})); } catch (_) { say("Can’t reach Greenroom. Check your connection.", true); go.disabled = false; return; }
      go.disabled = false;
      const n = status === 200 ? H.next(body.kind, code) : { step: "none" };
      if (n.step === "go") { say("Opening…"); location.href = n.path; return; }
      say(H.errorFor(status, body), true); boxes.classList.add("bad");
    });
    return card;
  }

  function section(title, href, linkText) { return el("div", { class: "sec" }, el("h2", null, title), href ? el("a", { href }, linkText) : null); }

  async function start() {
    const ctx = await Sh.boot({ page: "home", search: { placeholder: "Search sessions" } });
    const now = Date.now(), me = ctx.me, c = ctx.content;
    const first = R.firstName(me.name, me.email);
    const greeting = R.greeting(new Date(now).getHours(), first);
    const lives = el("section", { class: "home-lives", "aria-label": "Live now" });
    const hero = el("div", { class: "home-hero" }, el("div", { class: "home-welcome" }, el("img", { src: "/app/img/p1-hero.webp", alt: "" }), el("div", null, el("span", { class: "home-eyebrow" }, "Your Greenroom"), el("h2", { class: "hello" }, greeting), el("p", null, "Here is what is happening in your Greenroom."))), joinCard());
    c.classList.add("home-page");
    c.append(el("h2", { class: "home-mobile-hello" }, greeting), lives, hero);
    const body = el("div", null, el("div", { class: "skeleton", role: "status", "aria-label": "Loading sessions" }));
    c.append(body);
    c.focus({ preventScroll: true });

    const U = window.GreenroomUpcoming;
    const [r, first_] = await Promise.all([S.api("/api/library/sessions"), U.load()]);
    let upData = first_, liveRows = [];
    const upSlot = el("div", { class: "upslot" });   // Upcoming's place; kept true while the page is open
    const drawUp = () => { const s = U.section(upData, liveRows, reUp); upSlot.replaceChildren(...(s ? [s] : [])); };
    let drawLives = () => {};
    const reUp = async () => { upData = await U.load(); drawUp(); drawLives(); };
    drawUp();
    const upcoming = upSlot;   // always in the page, so a session that turns up later has a place
    Changes.on("plans", () => { if (upSlot.isConnected) reUp(); });   // a scheduled session or an invite moved
    if (r.status !== 200) { body.replaceChildren(Sh.empty("clock", "Couldn’t load your sessions", "Check your connection, then try again.", el("button", { class: "btn", type: "button", id: "again" }, "Reload"))); document.getElementById("again").addEventListener("click", () => location.reload()); return; }
    const paint = (list) => {
    const now = Date.now();
    const live = R.liveNow(list);
    liveRows = live; drawUp();
    // Live now: the library's live sessions, then the ones that are live for me through an invite or a plan.
    drawLives = () => {
      const tag = () => el("span", { class: "livetag" }, el("i", { class: "pulse", "aria-hidden": "true" }), "Live");
      const row = (title, facts, action) => el("div", { class: "home-live" }, tag(), el("div", { class: "home-live-copy" }, title, el("div", { class: "facts" }, facts)), action);
      const link = (title, sid) => el("a", { href: "/app/session/?id=" + encodeURIComponent(sid) }, title);
      lives.replaceChildren(...live.map((s) => {
        const action = R.liveAction(s);
        return row(link(s.title, s.id), [R.liveFor(s, now), R.liveWhere(s)].filter(Boolean).join(" · "), action ? el("a", { class: "btn primary small", href: action.href }, action.label) : null);
      }), ...R.splitUpcoming(upData.items, live).live.map((i) => (i.relation === "invited"
        ? row(el("b", null, i.title), "You’re invited as " + R.roleName(i.role) + (i.ownerName ? ", hosted by " + i.ownerName : ""), U.joinButton(i))
        : row(link(i.title, i.id), i.relation === "hosting" ? "Planned by " + (i.ownerName || "someone") : "", null))));
    };
    drawLives();
    const mine = R.recent(list, "mine", 6), shared = R.recent(list, "shared", 3), n = R.counts(list);
    body.replaceChildren();
    if (!list.filter((s) => s.state !== "scheduled").length) {
      if (upcoming) body.append(upcoming);
      body.append(section("Getting started"), el("div", { class: "card dashed" }, Sh.empty("film", "Your sessions will appear here",
        "Run a session in the Greenroom Mac app while you are signed in, and when it ends it shows up here with its video link, notes, questions and reactions.",
        el("a", { class: "btn primary", href: RELEASES, target: "_blank", rel: "noopener" }, "Download Greenroom for Mac"))));
      return;
    }
    if (upcoming) body.append(upcoming);
    body.append(section("Recent sessions", n.mine ? "/app/sessions/" : null, "See all " + n.mine));
    body.append(mine.length ? el("div", { class: "grid" }, ...mine.map((s) => Sh.card(s, now))) : el("div", { class: "card dashed" }, Sh.empty("film", "Nothing of yours yet", "A session you run in the Mac app while signed in appears here.")));
    if (shared.length) { body.append(section("Shared with me", "/app/shared/", "See all " + n.shared), el("div", { class: "grid" }, ...shared.map((s) => Sh.card(s, now)))); }
    };
    const firstList = r.body.sessions || [];
    paint(firstList);
    // Live: Home reads the list again when the change feed says "sessions" moved, and re-draws only when the list differs.
    Sh.pollLive({ topic: "sessions", path: "/api/library/sessions", read: (b) => (b && Array.isArray(b.sessions) ? b.sessions : null), first: firstList, signature: R.listSignature, onChange: paint });
  }
  start();
})();
