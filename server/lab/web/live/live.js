// The live session pages (docs/specs/lab-crew.md; drawings 9 and 10): /live/?place=<place> starts one (live-start.js), /live/?id=<session> is it.
// The rules are live-rules.js, the connection to a laptop live-link.js, the input to it live-input.js; here is only what is on screen.
// The server and the laptop check who may do what. Nothing typed, said or named here is logged, put in an address or stored.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, U = window.LabUI, R = window.LiveRules, I = window.LiveInput, K = window.LiveLink, P = window.LiveParts, el = S.el;
  const SVG = "http://www.w3.org/2000/svg";

  function session(ctx, id) {
    const me = ctx.me, api = "/live/" + U.enc(id), app = document.getElementById("app");
    const account = ctx.bar.top.querySelector(".lb-right .me");
    const narrowQuery = window.matchMedia("(max-width: 700px)");

    let mode = "first";                    // first | outside | crew | over
    let snap = null, messages = [], since = 0, hash = "", offset = 0, offline = false;
    const CORNERS = ["br", "bl", "tl", "tr"];
    let corner = 0, camHidden = false;
    let open = "", crewShown = true, seg = "crew", to = "", tab = "note", drawing = false, leaving = false, dialogRefresh = null, certificate = null, lastRole = "";
    const got = new Set(), hidden = new Set(), seenChat = { n: 0 };
    const links = new Map();               // laptop -> {link, holder}
    const tiles = new Map();
    const view = {};                       // the persistent nodes of the session

    const serverNow = () => Date.now() + offset;
    const lap = (which) => (snap ? snap.laptops.find((l) => l.laptop === which) : null) || null;
    const openLap = () => lap(open);
    const linkOf = (which) => (links.get(which) || {}).link || null;
    const sections = window.LiveSections({
      call: (body) => U.call(me, api + "/section", "POST", body), serverNow, lap,
      laptops: () => (snap ? snap.laptops : []), mayOperate: () => may("operate"), changed: () => poller.now(),
    });
    const narrow = () => narrowQuery.matches;
    const mine = (l) => !!l && R.control(l, snap.you.email) === "mine";
    const may = (what) => !!snap && R.may(snap.you.role, what);

    // ---- the server
    async function request() {
      if (mode !== "crew") return answerOf(await U.api(api, "GET"));
      const sent = [...got];
      const q = "?since=" + since + "&h=" + hash + (signalling() ? "&signals=1" : "") + (sent.length ? "&got=" + sent.join(",") : "");
      let r = await U.api(api + "/changes" + q, "GET");
      // Not crew any more, or gone: the session itself says which.
      if (r.status === 404) r = await U.api(api, "GET");
      else if (r.status === 200) for (const x of sent) got.delete(x);
      return answerOf(r);
    }
    const answerOf = (r) => ({ status: r.status, body: r.body || {}, every: (r.body || {}).every });
    const signalling = () => [...links.values()].some((x) => x.link.connecting());
    const poller = R.poller({ request, onAnswer, wait: P.wait, hidden: () => document.hidden, signalling });

    function onAnswer(a) {
      const b = a.body;
      if (a.status === 401) { location.replace(S.signinUrl(location.pathname + location.search)); return; }
      if (a.status === 403 && b.code === "labs_domain") { stopEverything(); Sh.otherAccount(me, b); return; }
      const bad = a.status === 0 || a.status === 429 || a.status >= 500;
      const was = offline;
      offline = bad;
      if (bad) { if (mode === "first") message("Couldn’t load the session", U.why({ status: a.status, body: b }, "Try again in a moment."), U.btn("Try again", "primary", () => poller.now())); else if (mode === "crew" && !was) render(); return; }
      if (a.status === 404) return mode === "crew" ? gone() : finish("This session is not open to you", "It may have ended, or you may not be in its crew.");
      if (a.status !== 200) return finish("Couldn’t open the session", U.why({ status: a.status, body: b }, "Try again in a moment."));
      if (b.ended) return showEnded(b.ended);
      if (b.you !== undefined && !b.state && typeof b.n !== "number") return mode === "crew" ? gone() : outside(b);
      if (b.now) offset = b.now - Date.now();
      if (b.state) { snap = b.state; hash = b.h; }
      if (b.items && b.items.length) messages = R.merge(messages, b.items);
      since = b.n || since;
      if (mode !== "crew") { if (!snap) return; mode = "crew"; enter(); }
      follow(b.signals || []);
      render();
    }

    // The button that asks Zoho, for the host who has not yet allowed uploads (CR40).
    function askUploads(opener) {
      U.confirm({ title: "Allow uploads to your WorkDrive?", words: ["Each laptop sends its recordings straight to your WorkDrive.", "Zoho asks you to let them add files there. They cannot see your files."], yes: "Allow uploads", cls: "primary", opener,
        run: () => P.allowUploads(me, "/live/", true) });
    }
    async function send(path, data) {
      const r = await U.call(me, api + path, "POST", data);
      if (r.status !== 200 && r.body && r.body.code === "host_upload" && snap.host.email === snap.you.email) { askUploads(); return ""; }
      if (r.status !== 200) { poller.now(); return U.why(r, "That didn’t work. Try again."); }
      poller.now();
      return "";
    }
    async function press(button, path, data) {
      if (button) button.disabled = true;
      const said = await send(path, data);
      if (said) Sh.toast(said, true);
      if (button && button.isConnected) button.disabled = false;
      return !said;
    }

    // ---- the laptops: one connection each, for as long as the server says it is there
    function follow(signals) {
      if (!certificate) return;
      if (lastRole && lastRole !== snap.you.role) for (const which of [...links.keys()]) unlink(which);   // a laptop drops a role that changed
      lastRole = snap.you.role;
      for (const which of [...links.keys()]) { const l = lap(which); if (!l || !l.connected) unlink(which); }
      for (const l of snap.laptops) if (l.connected && !links.has(l.laptop)) connect(l);
      for (const s of signals) {
        if (got.has(s.id)) continue;
        got.add(s.id);
        const link = linkOf(s.laptop);
        if (link) link.signal(s);
      }
      for (const [which, x] of links) {
        x.link.setOpen(which === open);
        const l = lap(which);
        if (x.holder.held() && !mine(l)) x.holder.releaseAll();
      }
    }
    function connect(l) {
      const which = l.laptop, x = {};
      x.link = K.connect({
        session: id, laptop: which, key: l.key, certificate, open: which === open, listen: listening,
        permit: async (fingerprint) => { const r = await U.api(api + "/permit", "POST", { laptop: which, fingerprint }); return r.status === 200 ? { permit: r.body.permit } : { status: r.status, error: U.why(r, "") }; },
        signal: (kind, conn, data) => U.api(api + "/signal", "POST", { laptop: which, conn, kind, data }),
        stamp: () => I.stamper(() => performance.now()),
        onChange: () => { if (!links.has(which)) return; const k = x.link; if (k.state !== "on") { x.holder.forget(); if (talk.laptop === which) stopTalk(); } else if (k.stalled) x.holder.releaseAll(); if (k.connecting()) poller.replan(); render(); },
        onMessage: (m) => {
          // Kept with the connection it came over: it can arrive before that connection counts as on, and is not said again.
          if (panel.message(x, m)) return;
          if (m.type !== "denied") return;
          if (m.reason !== "late") Sh.toast(m.reason === "control" ? "You do not have control of this laptop." : "The laptop did not allow that.", true);
        },
      });
      x.holder = I.holder((msg, channel, count) => x.link.send(msg, channel, count));
      x.pointer = I.pointer((msg, channel) => x.link.send(msg, channel));
      x.pen = I.marks((msg, channel) => x.link.send(msg, channel), () => K.newId());
      links.set(which, x);
    }
    function unlink(which) {
      const x = links.get(which);
      if (!x) return;
      if (talk.laptop === which) stopTalk();
      x.holder.releaseAll();
      links.delete(which);
      x.link.close();
    }

    function show(which) {
      if (open !== which) {
        letGo();
        stopTalk();
        if (pointing) setPointing(false);
        open = which;
        drawing = false;
      }
      for (const [w, x] of links) x.link.setOpen(w === open);
      render();
    }

    // ---- control: keys and the pointer go to the laptop only while it is mine and the picture has the focus
    const input = { last: 0, sent: 0, wheel: { x: 0, y: 0 }, moveTo: null, frame: 0, down: false, esc: 0 };
    // The draw bar: the chosen tool ("" while paused, and the pointer is the laptop's again) and ink.
    let tool = "arrow", ink = I.COLORS[0].hex, camera = true, recSound = true;
    // CR45: Listen starts off in every session; Point shows where I point; full screen is the whole page with only the picture on it.
    let overPicture = false;
    let listening = false, pointing = false, fullWhy = "", keysHeld = false, hadControl = false;
    const holderNow = () => (links.get(open) || {}).holder || null;
    const canSend = () => !narrow() && mine(openLap()) && document.activeElement === view.pic && linkOf(open) && linkOf(open).state === "on";
    const canDraw = () => !narrow() && !!openLap() && openLap().finishing !== "freed" && may("operate") && linkOf(open) && linkOf(open).state === "on" && linkOf(open).caps.includes("draw");
    const inking = () => drawing && !!tool && canDraw();
    const penNow = () => (links.get(open) || {}).pen || null;
    const panel = window.LivePanel({
      name: () => (openLap() || {}).name || "", lap: () => openLap(), conn: () => links.get(open), redraw: () => render(),
      next: (l, opener) => nextTester(l, opener), rename: (l) => testerDialog(l), delay: (opener) => detailsDialog(open, opener),
    });
    const canPoint = () => !!openLap() && openLap().connected && openLap().finishing !== "freed" && may("operate") && !!linkOf(open) && linkOf(open).state === "on" && linkOf(open).caps.includes("point");
    const pointingNow = () => pointing && canPoint();
    const pointerNow = () => (links.get(open) || {}).pointer || null;
    function setPointing(on) {
      if (on && drawing) stopDrawing();
      pointing = on;
      if (!on && pointerNow()) pointerNow().hide();
      render();
    }
    function setDrawing(on) {
      letGo();
      if (!on) return stopDrawing();
      if (pointing) setPointing(false);
      drawing = true; tool = "arrow"; render();
    }
    function toggleListen() {
      listening = !listening;
      view.blocked = false;
      for (const [, x] of links) x.link.setListen(listening);
      render();
    }

    // ---- full screen: the whole page goes full, so that dialogs, notices and toasts are still seen, and CSS leaves only the picture
    const canFull = () => !narrow() && !!document.documentElement.requestFullscreen;
    const isFull = () => !!fullWhy && !!document.fullscreenElement;
    // Called inside the press itself: browsers give full screen to nothing else.
    function enterFull(why) {
      if (!canFull()) return;
      fullWhy = why;
      if (document.fullscreenElement) return render();
      document.documentElement.requestFullscreen({ navigationUI: "hide" }).then(() => {
        // Chrome and Edge let a page hold the keys, so that Escape and the system's shortcuts reach the laptop.
        if (fullWhy === "control" && navigator.keyboard && navigator.keyboard.lock) navigator.keyboard.lock().then(() => { keysHeld = true; render(); }, () => {});
      }, () => { fullWhy = ""; render(); });
    }
    function exitFull() {
      fullWhy = "";
      if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
    }
    function fullChanged() {
      if (!document.fullscreenElement) {
        fullWhy = ""; keysHeld = false;
        if (navigator.keyboard && navigator.keyboard.unlock) navigator.keyboard.unlock();
      }
      render();
    }
    // The Control half of the switch: take it (full screen at once), ask for it, or go full again when it is mine already.
    function takeControl() {
      const l = openLap();
      if (!l) return;
      if (mine(l)) { enterFull("control"); view.pic.focus(); return; }
      const bar = R.controlBar(l, snap.you), laptop = l.laptop, what = bar.takeDo;
      if (!what || bar.disabled) return;
      letGo();
      if (pointing) setPointing(false);
      if (what === "take") enterFull("control");
      press(null, "/control", { laptop, do: what }).then((ok) => { if (what !== "take") return; if (ok) view.wantFocus = laptop; else exitFull(); });
    }
    const at = (e, clamp) => I.point(e.clientX, e.clientY, view.screen.getBoundingClientRect(), view.screen.videoWidth, view.screen.videoHeight, clamp);
    function letGo() {
      clearTimeout(input.esc); input.esc = 0; input.down = false; input.moveTo = null;
      const h = holderNow();
      if (h) h.releaseAll();
      if (penNow()) penNow().end();
    }
    function release() { letGo(); exitFull(); if (mine(openLap())) press(null, "/control", { laptop: open, do: "release" }); if (view.pic) view.pic.blur(); }
    const used = () => { input.last = Date.now(); };

    // What this page has drawn on the open laptop, over its picture.
    function drawInk() {
      const pen = penNow(), w = view.screen.videoWidth || 16, h = view.screen.videoHeight || 10;
      const shape = (name, attrs) => { const n = document.createElementNS(SVG, name); for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v); return n; };
      const line = (points) => points.map((p) => p.x + "," + p.y).join(" ");
      view.ink.setAttribute("viewBox", "0 0 " + w + " " + h);
      view.ink.replaceChildren(...(pen ? I.picture(pen.strokes(), w, h) : []).flatMap((m) => {
        const stroke = { fill: "none", stroke: m.color, "stroke-width": m.width, "stroke-linecap": m.tool === "highlighter" ? "square" : "round", "stroke-linejoin": "round" };
        if (m.tool === "highlighter") stroke.opacity = 0.35;
        if (m.tool !== "arrow") return [shape("polyline", Object.assign(stroke, { points: line(m.points.length > 1 ? m.points : [m.points[0], m.points[0]]) }))];
        const from = m.points[0], to = m.points[m.points.length - 1], length = Math.hypot(to.x - from.x, to.y - from.y);
        if (length < 1) return [];
        const angle = Math.atan2(to.y - from.y, to.x - from.x), head = Math.min(m.width * 22 / 5, length), side = (turn) => ({ x: to.x - head * Math.cos(angle + turn), y: to.y - head * Math.sin(angle + turn) });
        const base = { x: to.x - head * 0.8 * Math.cos(angle), y: to.y - head * 0.8 * Math.sin(angle) };
        return [shape("polyline", Object.assign(stroke, { points: line([from, base]) })), shape("polygon", { fill: m.color, points: line([to, side(-Math.PI / 7), side(Math.PI / 7)]) })];
      }));
    }
    function pickTool(next) { if (penNow()) penNow().end(); input.down = false; tool = next; render(); }
    function undo() { input.down = false; if (penNow() && penNow().strokes().length && linkOf(open).caps.includes("undo")) penNow().undo(); render(); }
    function clearMarks() { input.down = false; if (penNow() && canDraw()) penNow().clear(); render(); }
    function stopDrawing() { clearMarks(); drawing = false; render(); }
    // The Mac's keys (CR45), while they are not going to the laptop: M Listen, L Point, Space talks while it is held, F or Ctrl Cmd F
    // full screen, and the draw bar's own.
    const typing = (a) => !!a && a.matches("textarea, select, [contenteditable], input:not([type=range])");
    const onButton = (a) => !!a && a.matches("button, a, summary, input");
    function pageKeys(e) {
      if (mode !== "crew" || e.defaultPrevented || e.altKey || document.querySelector("dialog[open]")) return;
      const a = document.activeElement, key = String(e.key).toLowerCase();
      if (typing(a) || (a === view.pic && mine(openLap()))) return;
      const plain = !e.metaKey && !e.ctrlKey;
      if (key === "f" && (plain || (e.metaKey && e.ctrlKey))) { if (e.repeat || !canFull()) return; if (isFull()) exitFull(); else enterFull(mine(openLap()) ? "control" : "view"); }
      else if (key === "escape") { if (drawing) stopDrawing(); else return; }
      else if (drawing && canDraw() && (e.metaKey || e.ctrlKey) && key === "z") undo();
      else if (!plain) return;
      else if (drawing && canDraw() && I.TOOLS.some((t) => t.key === key)) pickTool(I.TOOLS.find((t) => t.key === key).tool);
      else if (/^[1-4]$/.test(key)) { if (!e.repeat) mark(R.TAGS[Number(key) - 1][0]); }
      else if (key === "m") { if (!e.repeat) toggleListen(); }
      else if (key === "l") { if (!e.repeat && canPoint()) setPointing(!pointing); }
      else if (key === " " && !onButton(a) && !mine(openLap())) { if (!e.repeat) startTalk(); }
      else return;
      e.preventDefault();
    }

    function listen(pic) {
      pic.addEventListener("pointerdown", (e) => {
        if (pointingNow()) {
          const p = at(e);
          e.preventDefault();
          if (p && e.button === 0) { used(); pointerNow().click(p); }
          return;
        }
        if (inking()) {
          const p = at(e);
          if (!p || e.button !== 0) return;
          e.preventDefault(); pic.setPointerCapture(e.pointerId); used();
          penNow().begin(p, tool, ink); input.down = true; render(); drawInk();
          return;
        }
        if (narrow() || !mine(openLap())) return;
        e.preventDefault();
        pic.focus();
        const p = at(e), h = holderNow();
        if (!p || !h || !canSend()) return;
        pic.setPointerCapture(e.pointerId); used();
        h.button(["left", "middle", "right"][e.button] || "left", true, p, I.modifiers(e));
      });
      pic.addEventListener("pointerleave", () => { if (pointing && pointerNow()) pointerNow().hide(); });
      pic.addEventListener("pointermove", (e) => {
        if (pointingNow()) { const q = at(e); if (q) pointerNow().move(q); else pointerNow().hide(); return; }
        const p = at(e, input.down || (holderNow() && holderNow().held()));
        if (!p) return;
        if (input.down) { penNow().add(p); drawInk(); } else if (canSend() && !inking()) input.moveTo = p; else return;
        used();
        if (!input.frame) input.frame = requestAnimationFrame(() => {
          input.frame = 0;
          if (input.down && penNow()) penNow().flush();
          if (input.moveTo && canSend()) holderNow().move(input.moveTo);
          input.moveTo = null;
        });
      });
      const up = (e) => {
        if (input.down) { input.down = false; if (penNow()) penNow().end(); return; }
        const h = holderNow();
        if (!h) return;
        // Where the drag ends goes first, on the same channel as the release.
        const end = at(e, true);
        input.moveTo = null;
        if (end && h.held() && canSend()) h.move(end);
        if (h.button(["left", "middle", "right"][e.button] || "left", false, end, I.modifiers(e))) used();
      };
      pic.addEventListener("pointerup", up);
      pic.addEventListener("pointercancel", letGo);
      pic.addEventListener("lostpointercapture", () => { if (holderNow() && holderNow().held() && !input.down) letGo(); });
      pic.addEventListener("contextmenu", (e) => { if (mine(openLap())) e.preventDefault(); });
      pic.addEventListener("wheel", (e) => {
        if (!canSend() || inking()) return;
        e.preventDefault();
        const w = I.wheel(input.wheel, e.deltaX, e.deltaY, e.deltaMode), p = at(e);
        input.wheel = w.left;
        if (p) { used(); holderNow().scroll(p, w.dx, w.dy); }
      }, { passive: false });
      pic.addEventListener("keydown", (e) => {
        if (!canSend()) return;
        e.preventDefault(); e.stopPropagation();
        if (I.isExitChord(e)) return release();
        if (e.key === "Escape" && !e.repeat) input.esc = setTimeout(release, I.ESC_HOLD);
        used();
        holderNow().key(I.keyName(e.code), true, I.modifiers(e));
      });
      pic.addEventListener("keyup", (e) => {
        if (e.key === "Escape") { clearTimeout(input.esc); input.esc = 0; }
        const h = holderNow();
        if (!h) return;
        e.preventDefault();
        h.key(I.keyName(e.code), false, I.modifiers(e));
        // A Mac browser says nothing about the keys let go while Command was down.
        if (e.key === "Meta") h.releaseAll();
      });
      pic.addEventListener("blur", letGo);
    }

    // ---- talk: held down, one laptop. talk.on and the voice go to the laptop from the press, while the server is asked (CR50): the
    // laptop holds what comes and plays it only if the turn is this person's.
    const talk = { laptop: "", timer: 0, said: false, turn: 0 };
    const mic = K.mic(async () => (await navigator.mediaDevices.getUserMedia({ audio: true })).getAudioTracks()[0]);
    function startTalk() {
      const which = open, link = linkOf(which);
      if (talk.laptop || !link || link.state !== "on") return;
      const turn = ++talk.turn;
      talk.laptop = which;
      link.talk(true);
      render();
      mic.take().then((track) => { if (turn === talk.turn) link.voice(track); }, () => {
        if (turn !== talk.turn) return;
        stopTalk();
        Sh.toast("Allow the microphone in your browser to talk.", true);
      });
      send("/talk", { laptop: which, on: true }).then((said) => {
        if (turn !== talk.turn) {   // let go meanwhile: give the turn back if it was given
          if (!said && talk.laptop !== which) send("/talk", { laptop: which, on: false });
          return;
        }
        if (said) { stopTalk(); mic.drop(); return Sh.toast(said, true); }
        talk.said = true;
        talk.timer = setInterval(() => send("/talk", { laptop: which, on: true }).then((w) => { if (w && turn === talk.turn) { stopTalk(); Sh.toast(w, true); } }), R.TALK_EVERY);
      });
    }
    function stopTalk() {
      if (!talk.laptop) return;
      const which = talk.laptop, link = linkOf(which);
      talk.turn++;
      clearInterval(talk.timer);
      if (link) { link.voice(null); link.talk(false); }
      mic.rest();
      if (talk.said) send("/talk", { laptop: which, on: false });
      talk.laptop = ""; talk.said = false;
      render();
    }

    // ---- the whole page when there is no session to show
    function page(...kids) {
      const main = el("main", { class: "page lb-center lv-center", id: "content", tabindex: "-1" }, ...kids);
      app.classList.remove("lv-app", "lb-page");
      app.replaceChildren(el("a", { class: "skip", href: "#content" }, "Skip to content"), ctx.bar.top, main);
      const right = ctx.bar.top.querySelector(".lb-right");
      if (!right.contains(account)) right.append(account);
    }
    function message(heading, words, ...actions) {
      page(el("h1", null, heading), words ? el("p", { class: "lb-muted" }, words) : null, el("div", { class: "lb-actions" }, ...actions));
      ctx.setTitle(heading);
    }
    function stopEverything() {
      exitFull();
      sections.stop();
      panel.stop();
      stopTalk();
      mic.drop();
      for (const which of [...links.keys()]) unlink(which);
      poller.stop();
      clearInterval(ticker);
      document.querySelectorAll("dialog[open]").forEach((d) => d.close());
      mode = "over";
    }
    function finish(heading, words) { stopEverything(); message(heading, words, U.link("Back to Today", "/", "primary")); }
    function gone() { finish(leaving ? "You left the session" : "You are no longer in this session", leaving ? "" : "You were removed from its crew. Ask the host if that was a mistake."); }

    // Each recording with where it is: a line, and its link or button.
    function uploadWords(t) {
      const u = R.upload(t, me.email);
      return [el("span", { class: u.bad ? "lv-up bad" : "lv-up" }, u.words),
        u.link ? U.link("Open recording", u.link, "white small") : null,
        u.allow ? P.btn("Allow uploads", "white small", "allow" + t.take, (b) => askUploads(b)) : null];
    }
    function showEnded(ended) {
      stopEverything();
      if (!ended.session) return message("The session has ended", "The crew no longer has access.", U.link("Done", "/", "primary"));
      const when = window.LabUpload.time(ended.started) + " to " + window.LabUpload.time(ended.ended);
      const day = new Date(ended.started).toDateString() === new Date().toDateString() ? "today" : new Date(ended.started).toLocaleDateString(undefined, { day: "numeric", month: "short" });
      // A row for each recording, as in Recordings (LW12).
      const W = window.LabUpload, rows = window.LabRows("Recordings of this session"), thumbs = new Map();
      let takes = ended.takes || [], timer = 0, failures = 0;
      const ownWords = (t) => t.owner.email === me.email;
      const done = (t) => !!t.upload && t.upload.state === "done";
      const item = (t, now) => {
        const u = t.upload || { state: "waiting" }, mine = ownWords(t), href = u.recording ? "/session/?id=" + encodeURIComponent(u.recording) : null;
        const words = W.words(u, { laptop: t.laptopName, mine, owner: mine ? "" : R.first(t.owner), now });
        const action = mine && words.need === "permission" ? { label: "Allow uploads", run: (button) => askUploads(button) }
          : mine && words.need === "workdrive" ? { label: "Connect", href: "/app/account/#connections" } : null;
        return { key: t.laptop + "/" + t.take, title: t.tester || "Recording", href, sub: [t.laptopName, R.clock((t.ended - t.started) / 1000), mine ? "" : "goes to " + R.first(t.owner)].filter(Boolean).join(" · "),
          thumb: thumbs.get(u.recording) || "", ready: done(t), words, watch: href, action };
      };
      const draw = () => {
        const now = Date.now();
        rows.draw(takes.map((t) => item(t, now)));
        // The picture of a recording of mine that has arrived: asked for once.
        for (const t of takes) {
          const id = t.upload && t.upload.recording;
          if (!id || thumbs.has(id)) continue;
          thumbs.set(id, "");
          S.api("/api/lab/sessions/" + encodeURIComponent(id)).then((r) => {
            const url = r.status === 200 && r.body && r.body.session && r.body.session.cloud && r.body.session.cloud.thumb;
            if (url && rows.node.isConnected) { thumbs.set(id, url); draw(); }
          });
        }
      };
      // Asked again while any is still on its way, and only while the page is looked at.
      const unfinished = () => takes.some((t) => !done(t));
      const again = () => {
        clearTimeout(timer);
        if (!rows.node.isConnected || !unfinished() || document.hidden) return;
        const base = takes.some((t) => !done(t) && W.moving(t.upload)) ? 4000 : 15000;
        timer = setTimeout(ask, Math.min(60000, base * 2 ** failures));
      };
      const ask = async () => {
        if (!rows.node.isConnected || document.hidden) return;
        const r = await U.api(api, "GET");
        const all = r.status === 200 && r.body && r.body.ended && r.body.ended.takes;
        if (all) { takes = all; failures = 0; draw(); } else failures = Math.min(failures + 1, 4);
        again();
      };
      document.addEventListener("visibilitychange", () => { if (!rows.node.isConnected) return; if (document.hidden) clearTimeout(timer); else if (unfinished()) ask(); });
      const count = takes.length, left = takes.filter((t) => !done(t)).length, whose = takes.every(ownWords) ? "your " : "";
      const going = !count ? "" : " " + count + (count === 1 ? " recording " : " recordings ") + (left ? (count === 1 ? "is" : "are") + " going to " : (count === 1 ? "is" : "are") + " in ") + whose + "WorkDrive.";
      page(el("div", { class: "lv-endhead" }, el("div", null, el("h1", null, "Session ended"), el("p", { class: "lb-muted" }, ended.name + ", " + day + " " + when + "." + going)),
          U.link("All recordings", "/recordings/", "soft")),
        R.endedWhy(ended.reason) ? el("p", { class: "lb-muted" }, R.endedWhy(ended.reason)) : null,
        count ? rows.node : el("p", { class: "lb-muted" }, "Nothing was recorded."),
        el("p", { class: "lb-sub" }, (left ? "You can leave this page. The laptops keep uploading, and Recordings shows how far they are. " : "") + "The crew no longer has access."));
      document.getElementById("content").classList.add("lv-ended");
      ctx.setTitle("Session ended");
      draw();
      again();
    }

    // ---- someone with the link who is not crew (10c)
    function outside(b) {
      if (mode === "outside" && view.outside === b.you) return;
      mode = "outside"; view.outside = b.you;
      const nav = ctx.bar.top.querySelector(".lb-nav");
      if (nav) nav.hidden = true;
      poller.replan();
      const ask = async (button) => {
        button.disabled = true;
        const r = await U.call(me, api + "/ask", "POST", {});
        if (r.status !== 200) { button.disabled = false; return Sh.toast(U.why(r, "Couldn’t ask. Try again."), true); }
        poller.now();
      };
      const host = b.host || "the host";
      const card = el("div", { class: "lv-mecard" }, U.avatar(me.name, me.email), U.named(me.name || me.email, me.name ? me.email : ""));
      const what = b.you === "asked" ? [el("p", { class: "lb-notice", role: "status" }, "Waiting for " + host + " to let you in.")]
        : b.you === "declined" ? [el("p", { class: "lb-notice bad", role: "status" }, host + " did not let you in."), el("div", { class: "lb-actions" }, U.btn("Ask again", "primary", ask))]
        : [el("div", { class: "lb-actions" }, U.btn("Ask to join", "primary", ask))];
      page(el("h1", null, "Ask to join this session"),
        el("p", { class: "lb-muted" }, b.name + " at " + b.lab + ", hosted by " + host + ". You were not invited, so " + host + " has to let you in."),
        card, ...what, el("p", { class: "lb-sub" }, "The tester does not see that you asked, or your name."));
      ctx.setTitle("Ask to join");
    }

    // ---- into the session
    function enter() {
      view.head = el("header", { class: "lv-top" });
      view.back = el("a", { class: "btn soft round", href: "/", "aria-label": "Back to Today" }, P.icon("back"));
      view.who = el("div", { class: "lv-who" });
      view.mid = el("div", { class: "lv-headmid", role: "status" });
      view.acts = el("div", { class: "lv-headacts" });
      view.right = el("div", { class: "lv-right" }, view.acts, account);
      view.head.append(el("div", { class: "lv-headleft" }, view.back, view.who), view.mid, view.right);
      view.rail = el("nav", { class: "lv-rail", "aria-label": "Laptops" });
      view.stagehead = el("div", { class: "lv-stagehead" });
      view.screen = P.video("lv-screen");
      view.ink = document.createElementNS(SVG, "svg");
      view.ink.setAttribute("class", "lv-ink"); view.ink.setAttribute("aria-hidden", "true"); view.ink.setAttribute("viewBox", "0 0 16 10");
      view.pic = el("div", { class: "lv-pic", role: "application" }, view.screen);
      view.pic.append(view.ink);
      listen(view.pic);
      view.cam = P.video("lv-cam");
      view.over = el("div", { class: "lv-over" });
      view.cambox = el("div", { class: "lv-camwrap br", hidden: true }, view.cam,
        el("div", { class: "lv-camacts" },
          P.btn(P.icon("move"), "white small", "cammove", () => { corner = (corner + 1) % CORNERS.length; render(); }, { "aria-label": "Move the tester’s camera to another corner", title: "Move" }),
          P.btn(P.icon("x"), "white small", "camhide", () => { camHidden = true; render(); }, { "aria-label": "Hide the tester’s camera", title: "Hide" })));
      view.camshow = P.btn([P.icon("eye"), "Camera"], "white small lv-camshow", "camshow", () => { camHidden = false; render(); }, { "aria-label": "Show the tester’s camera", hidden: true });
      view.frame = el("div", { class: "lv-frame" }, view.pic, view.cambox, view.camshow, view.over);
      view.float = el("div", { class: "lv-float" });
      view.full = el("div", { class: "lv-fullbar", role: "toolbar", "aria-label": "Full screen" });
      view.fullhint = el("p", { class: "lv-fullhint", hidden: true });   // under the picture, so that the bar stays one line
      view.stage = el("section", { class: "lv-stage", "aria-label": "Laptop screen" }, view.full, view.stagehead, el("div", { class: "lv-fit" }, view.frame), view.fullhint, view.float);
      view.controls = el("div", { class: "lv-controls" });
      view.tools = el("div", { class: "lv-bar lv-tools", role: "toolbar", "aria-label": "Drawing", hidden: true });
      document.addEventListener("keydown", pageKeys);
      document.addEventListener("keyup", (e) => { if (e.key === " " && !onButton(document.activeElement) && talk.laptop) { e.preventDefault(); stopTalk(); } });
      document.addEventListener("fullscreenchange", fullChanged);
      view.hint = el("p", { class: "lb-sub lv-hint" });
      view.talk = talkButton();
      view.fulltalk = talkButton();
      // Two parts that are drawn afresh, and between them the sections control, which is moved there whole while the page is full.
      view.fullhead = el("div", { class: "lv-fullpart" });
      view.fullacts = el("div", { class: "lv-fullpart" });
      view.full.append(view.fullhead, view.fullacts);
      view.recbox = el("div", { class: "lv-rec" });
      view.ends = el("div", { class: "lv-ends" }, sections.node, view.recbox);
      view.row = el("div", { class: "lv-bar lv-row" }, view.talk, view.controls, view.ends);
      view.heatmap = el("canvas", { class: "lv-heat", "aria-hidden": "true", hidden: true });
      view.legend = el("div", { class: "lv-legend", hidden: true });
      view.pic.insertBefore(view.heatmap, view.ink);
      view.pic.append(view.legend);
      window.addEventListener("resize", () => fitRow());
      view.stagecol = el("div", { class: "lv-mid" }, view.stage, view.tools, view.row, view.hint);
      view.sound = el("audio", { "aria-hidden": "true" });
      view.sound.autoplay = true;
      // The side panel
      view.sideHead = el("div", { class: "lv-sidehead" });
      view.crew = el("ul", { class: "lv-crew" });
      view.leave = el("div", { class: "lv-leave" });
      view.tabs = el("div", { class: "lv-tabs" });
      view.feed = el("ol", { class: "lv-feed", "aria-live": "polite", tabindex: "0", "aria-label": "Messages" });
      view.tags = el("div", { class: "lv-tags", role: "group", "aria-label": "Mark this moment" }, ...R.TAGS.map(([tag, name], i) =>
        P.btn(name, "white small", "tag" + tag, () => mark(tag), { title: name + " (" + (i + 1) + ")", "aria-keyshortcuts": String(i + 1) })));
      view.say = el("input", { class: "field", type: "text", maxlength: "1000", autocomplete: "off" });
      view.sayForm = el("form", { class: "lv-say2", novalidate: true, autocomplete: "off" }, view.say, el("button", { class: "btn primary round", type: "submit", "aria-label": "Send" }, P.icon("send")));
      view.sayForm.addEventListener("submit", say);
      view.sideNote = el("p", { class: "lb-sub lv-sidenote" });
      view.to = el("div", { class: "lv-to" });
      view.takes = el("div", { class: "lv-lefts" });
      view.segs = el("div", { class: "lv-segs" });
      view.crewbox = el("div", { class: "lv-segbody lv-crewbox" }, view.sideHead, view.crew, view.leave, view.takes, view.tabs, view.feed, view.to, view.tags, view.sayForm, view.sideNote);
      view.testbox = el("div", { class: "lv-segbody", role: "region", "aria-label": "Test" });
      view.heatbox = el("div", { class: "lv-segbody", role: "region", "aria-label": "Heatmap" });
      view.lapbox = el("div", { class: "lv-segbody", role: "region", "aria-label": "Laptop" });
      view.side = el("aside", { class: "lv-side", "aria-label": "Crew, test, heatmap and laptop" }, view.segs, view.crewbox, view.testbox, view.heatbox, view.lapbox);
      view.main = el("main", { class: "lv-main", id: "content", tabindex: "-1" });
      app.replaceChildren(el("a", { class: "skip", href: "#content" }, "Skip to content"), view.head, view.main, view.sound);
      app.classList.add("lv-app", "lb-page");
      open = (snap.laptops.find((l) => mine(l)) || snap.laptops[0] || {}).laptop || "";
      if (window.RTCPeerConnection) RTCPeerConnection.generateCertificate({ name: "ECDSA", namedCurve: "P-256" }).then((c) => { certificate = c; if (mode === "crew") { follow([]); render(); poller.replan(); } });
    }

    function talkButton() {
      const b = el("button", { class: "btn lv-ctl lv-talk", type: "button" }, P.icon("mic"), el("span", null, ""));
      b.addEventListener("pointerdown", (e) => { if (e.button !== 0) return; b.setPointerCapture(e.pointerId); startTalk(); });
      for (const type of ["pointerup", "pointercancel", "lostpointercapture", "blur"]) b.addEventListener(type, stopTalk);
      b.addEventListener("keydown", (e) => { if ((e.key === " " || e.key === "Enter") && !e.repeat) { e.preventDefault(); startTalk(); } });
      b.addEventListener("keyup", (e) => { if (e.key === " " || e.key === "Enter") { e.preventDefault(); stopTalk(); } });
      b.addEventListener("contextmenu", (e) => e.preventDefault());
      return b;
    }

    async function say(e) {
      e.preventDefault();
      const text = view.say.value.trim(), laptop = open || (snap.laptops[0] || {}).laptop, kind = tab;
      if (!text || !laptop) return;
      view.say.value = "";
      const said = await send("/say", Object.assign({ laptop, kind, text }, kind === "chat" && to ? { to } : {}));
      if (said) { if (!view.say.value) view.say.value = text; Sh.toast(said, true); }
    }

    // One of the Mac's tags on a note now, with what is in the box when it is the note box (keys 1 to 4).
    async function mark(tag) {
      const laptop = open || (snap.laptops[0] || {}).laptop, text = tab === "note" ? view.say.value.trim() : "";
      if (!laptop) return;
      if (text) view.say.value = "";
      const said = await send("/say", { laptop, kind: "note", text, tag });
      if (said) { if (text && !view.say.value) view.say.value = text; return Sh.toast(said, true); }
      if (tab !== "note" || seg !== "crew" || !crewShown) Sh.toast("Marked: " + R.tagName(tag) + ".");
    }

    // ---- recording, next tester, ending
    // The card of switches above the arrow. It stays open while they are pressed; a press elsewhere or Escape closes it.
    function recordMenu(hasMic) {
      const host = el("div", { class: "lv-recmenu" });
      const card = el("div", { class: "lv-recpop", role: "group", "aria-label": "Record", hidden: true }, el("p", { class: "lb-sub" }, "Record"));
      const add = (k, label, on, set) => {
        const s = U.check("lb-line switch lv-switch", on, label, el("span", { class: "lv-switchname" }, label));
        s.input.setAttribute("data-k", k);
        s.input.addEventListener("change", () => set(s.input.checked));
        card.append(s.node);
      };
      add("reccamera", "Camera", camera, (v) => { camera = v; });
      if (hasMic) add("recmic", "Microphone", recSound, (v) => { recSound = v; });
      const arrow = el("button", { class: "btn lv-arrow", type: "button", "data-k": "recmore", "aria-label": "What goes into the recording", "aria-expanded": "false" }, Sh.icon("down"));
      const show = (open) => {
        card.hidden = !open;
        arrow.setAttribute("aria-expanded", String(open));
        const way = open ? "addEventListener" : "removeEventListener";
        document[way]("pointerdown", outside, true);
        document[way]("keydown", escape, true);
      };
      const outside = (e) => { if (!host.isConnected || !host.contains(e.target)) show(false); };
      const escape = (e) => { if (e.key === "Escape") { show(false); if (host.isConnected) arrow.focus(); } };
      arrow.addEventListener("click", () => show(card.hidden));
      host.append(arrow, card);
      return host;
    }
    function record(l, button) {
      const r = R.recordButton(l, serverNow());
      if (!r.stop) return press(button, "/record", { laptops: [l.laptop], on: r.on });
      U.confirm({ title: "Stop recording " + l.name + "?", words: l.tester + "’s recording is saved on the laptop.", yes: "Stop recording", opener: button, run: () => send("/record", { laptops: [l.laptop], on: false }) });
    }
    function testerDialog(l) {
      const opener = document.activeElement;
      U.ask({ title: "Tester on " + l.name, label: "Tester’s name", value: l.tester, yes: "Save", cls: "primary", opener,
        run: async (t) => (t ? send("/tester", { laptop: l.laptop, label: t.slice(0, 40) }) : "Give the tester a name.") });
    }
    function nextTester(l, opener) {
      const round = l.round, laptops = snap.laptops;
      U.dialog("Next tester on " + l.name + "?", (body, close) => {
        const box = el("input", { class: "field", type: "text", maxlength: "40", value: R.nextLabel(laptops), autocomplete: "off", "aria-label": "Name for the next tester", spellcheck: "false" });
        const msg = el("p", { class: "msg", role: "status" });
        const go = el("button", { class: "btn primary", type: "submit" }, "Next tester");
        const form = el("form", { class: "lb-form", novalidate: true }, ...R.nextWords(l, laptops, serverNow()).map((w) => el("p", { class: "lb-muted" }, w)),
          el("label", { class: "lb-form" }, el("span", { class: "label" }, "Name for the next tester"), box), msg, el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), go));
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          go.disabled = true;
          const said = await send("/next", { laptop: l.laptop, round, label: box.value.trim() });
          if (!said) return close();
          go.disabled = false; msg.textContent = said; msg.className = "msg err";
        });
        body.append(form);
        setTimeout(() => { box.focus(); box.select(); }, 0);
      }, opener);
    }
    const endSession = (opener) => U.confirm({ title: "End the session?", words: R.endWords(snap), yes: "End session", opener, run: () => send("/end", {}) });

    // ---- crew: invite, change, remove (9f)
    const tz = () => Intl.DateTimeFormat().resolvedOptions().timeZone;
    function crewDialog(opener) {
      const d = U.dialog("Crew", (body) => {
        const domain = String(me.email || "").split("@")[1] || "";
        const email = el("input", { class: "field", type: "email", maxlength: "254", autocomplete: "off", spellcheck: "false", placeholder: "Email", "aria-label": "Email" });
        const role = U.seg("Role", [{ value: "operator", label: "Operator" }, { value: "moderator", label: "Moderator" }], "moderator");
        const msg = el("p", { class: "msg", role: "status" });
        const add = el("button", { class: "btn primary", type: "submit" }, "Add");
        const form = el("form", { class: "lb-form", novalidate: true }, email, el("div", { class: "lv-add" }, role.node, add), msg);
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          const who = email.value.trim().toLowerCase();
          if (!who) return email.focus();
          add.disabled = true;
          const r = await U.call(me, api + "/crew", "POST", { email: who, role: role.value(), tz: tz() });
          add.disabled = false;
          if (r.status !== 200) { msg.textContent = U.why(r, "Couldn’t add them."); msg.className = "msg err"; return; }
          email.value = "";
          msg.textContent = r.body.mail && r.body.mail !== "sent" ? "Added. The invitation mail was not sent, so give them the link." : "Added.";
          msg.className = "msg";
          poller.now();
        });
        const list = el("ul", { class: "lv-members" });
        dialogRefresh = () => {
          if (!list.isConnected && list.childElementCount) return;
          P.patch(list, JSON.stringify(snap.crew.map((c) => [c.email, c.role, c.name])), () => snap.crew.map((c) => {
            const fixed = c.role === "host" || !!c.starter || c.email === snap.you.email;
            const li = el("li", null, U.avatar(c.name, c.email, true), U.named(R.first(c), c.email));
            if (fixed) return li.appendChild(el("span", { class: "lb-sub" }, R.roleName(c.role))), li;
            const menu = Sh.choiceMenu({ label: "Role of " + R.first(c), current: c.role, alignRight: true,
              items: [{ value: "operator", label: "Operator", hint: "Control, record, next tester" }, { value: "moderator", label: "Moderator", hint: "Watch, talk, write" }, { sep: true }, { value: "remove", label: "Remove from session", danger: true }],
              onPick: (it) => {
                if (it.value === "remove") return U.confirm({ title: "Remove " + R.first(c) + " from the session?", words: R.first(c) + " is disconnected at once.", yes: "Remove", run: () => send("/crew/remove", { email: c.email }) });
                if (it.value !== c.role) press(null, "/crew/change", { email: c.email, role: it.value });
              } });
            menu.host.querySelector("button").setAttribute("data-k", "role:" + c.email);
            li.append(menu.host);
            return li;
          }));
        };
        dialogRefresh();
        body.append(form, el("p", { class: "lb-sub" }, "They get an email and can join at once." + (domain ? " Only people at " + domain + "." : "")), list);
        setTimeout(() => email.focus(), 0);
      }, opener);
      d.classList.add("lv-crewdialog");
      d.addEventListener("close", () => { dialogRefresh = null; });
    }

    // ---- drawing the page
    function render() {
      if (mode !== "crew" || !snap) return;
      if (!lap(open)) { letGo(); open = (snap.laptops[0] || {}).laptop || ""; }
      // Control that ends takes the full screen it opened with it.
      const held = mine(openLap());
      if (fullWhy === "control" && hadControl && !held) exitFull();
      hadControl = held;
      app.classList.toggle("lv-full", isFull());
      header();
      // One laptop needs no list of them.
      const one = snap.laptops.length === 1;
      const parts = !snap.laptops.length ? [view.side] : (one ? [view.stagecol] : [view.rail, view.stagecol]).concat(crewShown && !(isFull() && overPicture) ? [view.side] : []);
      if (parts.length !== view.main.children.length || parts.some((p, i) => view.main.children[i] !== p)) view.main.replaceChildren(...parts);
      view.main.className = "lv-main live " + (one ? "one" : "slim") + (crewShown ? "" : " noside");
      if (!one) drawRail();
      drawStage();
      drawSide();
      drawSound();
      if (dialogRefresh) dialogRefresh();
      // A browser pauses a video that was taken out of the page and put back.
      for (const v of app.querySelectorAll("video")) if (v.srcObject && v.paused) v.play().catch(() => {});
      tick();
      fitRow();
      document.title = snap.name + " - Greenroom Lab";
    }

    // The row stays one line: when it does not fit, the buttons keep their pictures and the words are for screen readers and hovering.
    function fitRow() {
      for (const row of [view.row, view.full]) {
        if (!row || !row.isConnected) continue;
        row.classList.remove("short", "tight");
        // The full screen's bar first leaves out the words that are no button's.
        for (const step of row === view.full ? ["short", "tight"] : ["tight"]) if (row.scrollWidth > row.clientWidth + 1) row.classList.add(step);
      }
    }

    function header() {
      P.patch(view.who, JSON.stringify([snap.name, snap.lab, snap.host.name]), () => [el("h1", null, snap.name), el("p", { class: "lb-sub" }, snap.lab + " · hosted by " + R.first(snap.host))]);
      const tag = offline ? [navigator.onLine === false ? "You are offline" : "Can’t reach Greenroom Lab. Trying again.", "amber"]
        : snap.host.away && snap.you.role !== "host" ? [R.first(snap.host) + " is not connected", "amber"]
        : R.roleTag(snap.you) ? [R.roleTag(snap.you), "sand"] : ["", ""];
      P.patch(view.mid, tag.join("|"), () => (tag[0] ? el("span", { class: "lb-tag " + tag[1] }, tag[0] === R.roleTag(snap.you) ? P.icon("eye") : null, tag[0]) : null));
      const all = may("operate") ? R.recordAll(snap.laptops) : null;
      const l = openLap(), bar = l ? R.controlBar(l, snap.you) : null;
      const modes = !!l && !narrow() && l.connected && bar.operate, held = mine(l);
      const asked = !!bar && bar.disabled ? bar.take : "";
      P.patch(view.acts, JSON.stringify([all, may("end"), crewShown, modes, held, asked, bar && bar.takeDo]), () => [
        modes ? el("div", { class: "lb-seg small lv-mode", role: "group", "aria-label": "View or control" },
          P.btn("View", "lv-segbtn" + (held ? "" : " on"), "view", () => { if (mine(openLap())) release(); }, { "aria-pressed": String(!held) }),
          P.btn("Control", "lv-segbtn" + (held ? " on" : ""), "control", takeControl, { "aria-pressed": String(held), disabled: !!asked, title: asked || (bar.takeDo === "ask" ? "Ask for control" : "Control this laptop") })) : null,
        all ? P.btn(all.words, "soft small", "all", (b) => press(b, "/record", { laptops: all.ids, on: true })) : null,
        crewShown ? null : P.btn([Sh.icon("users"), "Panel"], "soft small", "showcrew", () => { crewShown = true; render(); }),
        may("end") ? P.btn("End session", "soft small lv-end", "end", (b) => endSession(b)) : null,
      ]);
    }

    // ---- the laptops in a narrow column, when there are several: a small picture, the name, a dot and the recording's time or "Not heard"
    function drawRail() {
      const want = snap.laptops.map((l) => {
        if (!tiles.has(l.laptop)) {
          const t = { video: P.video("lv-screen"), pic: el("span", { class: "lv-mini" }), meta: el("span", { class: "lv-meta" }), talking: el("span", { class: "lv-talking", "aria-hidden": "true" }, P.icon("sound")) };
          t.pic.append(t.video, t.talking);
          t.node = el("button", { class: "lv-tile", type: "button" }, t.pic, t.meta);
          t.node.addEventListener("click", () => show(l.laptop));
          tiles.set(l.laptop, t);
        }
        const t = tiles.get(l.laptop), link = linkOf(l.laptop), on = link && link.state === "on";
        P.attach(t.video, on ? link.screen : null);
        t.video.hidden = !on;
        t.node.classList.toggle("open", l.laptop === open);
        t.node.classList.toggle("lost", !l.connected);
        t.node.setAttribute("aria-current", l.laptop === open ? "true" : "false");
        const speaking = !!(on && link.laptopState && link.laptopState.speaking);
        const talking = l.talk && l.talk.email !== snap.you.email ? R.first(l.talk) + " is talking" : speaking ? l.tester + " is talking" : "";
        const m = R.tile(l, serverNow());
        t.talking.hidden = !talking;
        const said = [l.name, m.said, l.tester, l.connected ? R.controlWords(l, snap.you.email) : "", talking].filter(Boolean).join(", ");
        t.node.setAttribute("aria-label", said);
        t.node.title = said;
        P.patch(t.meta, JSON.stringify([l.name, m, l.rec.since]), () => [el("span", { class: "lb-dot " + m.dot, "aria-hidden": "true" }), el("span", { class: "lv-name" }, l.name),
          m.since ? el("span", { class: "lv-time", "data-since": String(m.since) }) : m.word ? el("span", { class: "lv-time" }, m.word) : null]);
        return t.node;
      });
      for (const which of [...tiles.keys()]) if (!lap(which)) tiles.delete(which);
      const key = JSON.stringify(snap.laptops.map((l) => l.laptop));
      if (view.railKey !== key || view.rail.childElementCount !== want.length) { view.railKey = key; view.rail.replaceChildren(...want); }
    }
    // Laptops that have left, and where each finished recording is on its way.
    function drawTakes() {
      const lines = () => (snap.left || []).map((x) => el("p", { class: "lb-sub lv-left" }, R.leftWords(x) + "."))
        .concat((snap.recordings || []).map((t) => el("p", { class: "lb-sub lv-left" }, t.tester + " · " + t.laptopName + ": ", ...uploadWords(t))));
      P.patch(view.takes, JSON.stringify([snap.left, snap.recordings]), lines);
    }

    // ---- the open laptop
    function drawStage() {
      const l = openLap();
      if (!l) return;
      const link = linkOf(l.laptop), on = !!link && link.state === "on", you = snap.you.email;
      const controlling = mine(l) && !narrow();
      const silent = R.unanswered(l, serverNow());
      // Only what is wrong is said, with Ask where the laptop takes it.
      const wrong = l.connected ? R.wrong(l, on ? link.laptopState || {} : {}, snap.website) : [];
      const waker = snap.you.role === "host";
      const askable = on && link.caps.includes("ask") && may("operate");
      P.patch(view.stagehead, JSON.stringify([silent, l.name, l.connected, controlling, R.controlTag(l, you), l.rec.state, l.rec.since, wrong, askable, waker, canFull() && on, l.ask && l.ask.email === you]), () => [
        el("span", { class: "lb-tag lv-lapname" }, l.name),
        !l.connected ? el("span", { class: "lb-tag amber" }, l.asleep ? "Asleep" : "Not heard") : el("span", { class: "lb-tag" }, controlling ? el("span", { class: "lb-dot g", "aria-hidden": "true" }) : null, R.controlTag(l, you) + (l.ask && l.ask.email === you ? ". You asked for it." : "")),
        ...wrong.map((w) => el("span", { class: "lv-wrong" }, el("span", { class: "lb-tag amber" }, P.icon("warn"), w.text),
          askable && w.ask ? P.btn("Ask", "white small", "ask" + w.ask, () => link.send({ type: "permission.ask", permission: w.ask }), { "aria-label": "Ask on " + l.name + " for " + w.what }) : null,
          waker && w.wake ? P.btn("Wake screen", "white small", "wakescreen", (b) => press(b, "/screen-on", { laptop: l.laptop })) : null)),
        el("span", { class: "sp" }),
        recTag(l),
        canFull() && on ? P.btn(P.icon("full"), "white small lv-goful", "full", () => enterFull(mine(openLap()) ? "control" : "view"), { "aria-label": "Full screen", title: "Full screen (F)" }) : null,
      ]);

      P.attach(view.screen, on ? link.screen : null);
      view.screen.hidden = !on;
      const camTrack = on && link.camera && link.camera.getVideoTracks ? link.camera.getVideoTracks()[0] : null;
      const cam = !!camTrack && !camTrack.muted;
      P.attach(view.cam, camTrack ? link.camera : null);
      view.cambox.hidden = !cam || camHidden;
      view.cambox.className = "lv-camwrap " + CORNERS[corner];
      view.camshow.hidden = !cam || !camHidden;
      view.pic.classList.toggle("control", controlling && on);
      view.pic.classList.toggle("draw", drawing && !!tool && on);
      view.pic.classList.toggle("point", pointingNow());
      view.pic.setAttribute("tabindex", controlling && on ? "0" : "-1");
      view.pic.setAttribute("aria-label", controlling ? "Screen of " + l.name + ". Keys and pointer go to the laptop while this has the focus. Hold Escape to give control back." : "Screen of " + l.name);

      // What stands in front of the picture while there is none.
      let over = null;
      if (!l.connected) {
        const others = snap.laptops.filter((x) => x.laptop !== l.laptop && x.connected);
        over = { big: true, asleep: !!l.asleep, lost: others.map((x) => [x.laptop, x.name]), title: R.lost(l), text: (l.asleep ? "It stays in the session and comes back when it wakes." : R.CHECK + " The page keeps trying.") + (l.rec.state === "on" ? " The recording goes on, on the laptop." : "") + (others.length === 1 ? " " + others[0].name + " is not affected." : "") };
      } else if (!window.RTCPeerConnection) over = { big: true, title: "This browser cannot show the screen", text: "Use a current Chrome, Edge, Safari or Firefox." };
      else if (!on) over = Object.assign({ big: true, retry: !!(link && link.trouble) }, K.words(link, l.name));
      else if (link.stalled) over = { title: "No picture from " + l.name + " for a moment", text: "" };
      else if (view.blocked) over = { sound: true, title: "", text: "" };
      P.patch(view.over, JSON.stringify(over && [over.title, over.text, over.retry, over.sound, over.lost]), () => {
        if (!over) return null;
        if (over.sound) return P.btn([P.icon("sound"), "Turn sound on"], "white small", "sound", () => { view.sound.play().then(() => { view.blocked = false; render(); }).catch(() => {}); });
        return [over.big ? Sh.icon("laptop") : null, el("h2", null, over.title), over.text ? el("p", null, over.text) : null,
          over.retry || over.lost ? el("div", { class: "lb-actions" }, over.asleep ? null : P.btn("Try again now", "white small", "retry", () => { if (link) link.retry(); poller.now(); }),
            over.lost && over.lost.length ? P.btn("Open " + over.lost[0][1], "white small", "other", () => show(over.lost[0][0])) : null) : null];
      });
      view.over.className = "lv-over" + (over && over.big ? " big" : over ? " small" : "");

      banner(l);
      bars(l, link, on, controlling);
      drawFull(l);
      panel.overlay(view.heatmap, view.legend, view.screen.videoWidth ? view.screen.videoWidth / view.screen.videoHeight : 1.6);
    }

    // Beside the laptop's name, and in the full screen's bar: its recording and for how long.
    function recTag(l) {
      if (l.rec.state === "off") return null;
      const rec = l.rec.state === "on";
      return el("span", { class: "lb-tag bad lv-rectag" }, el("span", { class: "lb-dot", "aria-hidden": "true" }),
        el("span", { class: "lv-recword" }, rec ? "Recording " : R.unanswered(l, serverNow()) ? R.notRecording(l) : l.rec.state === "starting" ? "Starting…" : "Saving…"),
        rec ? el("span", { class: "lv-rectime", "data-since": String(l.rec.since || "") }) : null);
    }

    function banner(l) {
      const b = R.banner(snap, l, hidden, serverNow());
      const role = view.knockRole || "moderator";
      P.patch(view.float, b ? b.kind + b.key + b.title + b.words : "", () => {
        if (!b) return null;
        const acts = el("div", { class: "lb-actions" });
        if (b.kind === "takeover") acts.append(P.btn("Take over as host", "primary small", "takeover", (x) => press(x, "/host", { do: "takeover" })));
        if (b.kind === "takeback") acts.append(P.btn("Take back hosting", "primary small", "takeback", (x) => press(x, "/host", { do: "takeback" })));
        if (b.kind === "ask") acts.append(P.btn("Keep control", "soft small", "keep", (x) => press(x, "/control", { laptop: l.laptop, do: "no" })), P.btn("Give control", "primary small", "give", (x) => { letGo(); press(x, "/control", { laptop: l.laptop, do: "yes" }); }));
        if (b.kind === "knock") {
          view.knockRole = role;
          const seg = U.seg("Role", [{ value: "operator", label: "Operator" }, { value: "moderator", label: "Moderator" }], role, (v) => { view.knockRole = v; });
          seg.node.classList.add("small");
          const answer = (x, yes) => { const chosen = view.knockRole; view.knockRole = ""; press(x, "/answer", { email: b.person.email, yes, role: chosen }); };
          acts.append(seg.node, P.btn("Decline", "soft small", "decline", (x) => answer(x, false)), P.btn("Let in", "primary small", "letin", (x) => answer(x, true)));
        }
        if (b.kind === "note") acts.append(P.btn(P.icon("x"), "soft small", "dismiss", () => { hidden.add(b.key); render(); }, { "aria-label": "Close" }));
        return el("div", { class: "lv-banner", role: b.kind === "note" ? "status" : "alert" }, b.person ? U.avatar(b.person.name, b.person.email) : null, U.named(b.title, b.words), acts);
      });
    }

    function drawTools(show, link) {
      const pen = penNow(), any = !!pen && pen.strokes().length > 0, undoes = !!show && link.caps.includes("undo");
      view.tools.hidden = !show;
      if (show) drawInk(); else view.ink.replaceChildren();
      const round = (icon, name, k, run, attrs, on) => P.btn(P.icon(icon), "soft lv-tool" + (on ? " on" : ""), k, run, Object.assign({ "aria-label": name, title: name }, attrs));
      P.patch(view.tools, JSON.stringify([!!show, tool, ink, any, undoes]), () => (!show ? null : [
        el("div", { class: "lv-group", role: "group", "aria-label": "Tools" }, ...I.TOOLS.map((t) => round(t.tool, t.name + " (" + t.key.toUpperCase() + ")", t.tool, () => pickTool(tool === t.tool ? "" : t.tool), { "aria-pressed": String(tool === t.tool) }, tool === t.tool))),
        el("div", { class: "lv-group", role: "group", "aria-label": "Ink colour" }, ...I.COLORS.map((c) => {
          const dot = el("span", { "aria-hidden": "true" });
          dot.style.background = c.hex;
          return P.btn(dot, "lv-ink-dot" + (ink === c.hex ? " on" : ""), "ink" + c.name, () => { ink = c.hex; pickTool(tool || "pen"); }, { "aria-label": c.name + " ink", title: c.name, "aria-pressed": String(ink === c.hex) });
        })),
        el("div", { class: "lv-group" }, undoes ? round("undo", "Undo (Ctrl or \u2318 Z)", "undo", undo, { disabled: !any }) : null,
          // Not only this page's marks: somebody else in the crew may have drawn.
          round("trash", "Clear the marks", "clear", clearMarks), P.btn("Done", "primary small", "done", stopDrawing, { title: "Stop drawing and clear the marks (Esc)" })),
      ]));
    }

    function drawTalk(button, l, on) {
      const t = R.talkButton(l, snap.you, on), talking = talk.laptop === l.laptop;
      const words = talking ? "Talking to " + l.name : t.words;
      button.lastChild.textContent = words === "Hold to talk to " + l.name ? "Hold to talk" : words;
      button.setAttribute("aria-label", words);
      button.title = words;
      // Never disabled while held: that would lose the press.
      button.disabled = t.disabled && !talking;
      button.classList.toggle("on", talking);
      button.setAttribute("aria-pressed", String(talking));
      button.hidden = !l.connected;
    }

    function bars(l, link, on, controlling) {
      const drawable = on && may("operate") && l.finishing !== "freed" && !narrow() && link.caps.includes("draw");
      if (!drawable) drawing = false;
      if (pointing && !canPoint()) pointing = false;
      drawTools(drawable && drawing, link);
      // Listen, Draw and Point, as the Mac app has them; pressed is soft lime.
      const pointable = canPoint();
      P.patch(view.controls, JSON.stringify([l.connected, listening, drawable, drawing, pointable, pointing]), () => (!l.connected ? [] : [
        control("headphones", listening ? "Listening" : "Listen", "listen", listening, toggleListen, listening ? "Stop listening. It is still recorded. (M)" : "Listen to the tester (M)"),
        drawable ? control("pen", "Draw", "draw", drawing, () => setDrawing(!drawing), "Draw on its screen") : null,
        pointable ? control("point", "Point", "point", pointing, () => setPointing(!pointing), "Show it where you point (L)") : null,
      ]));
      drawTalk(view.talk, l, on);
      view.hint.textContent = controlling && on ? (document.activeElement === view.pic ? "Hold Esc, or press Ctrl and Option, to give control back." : "Click the picture to type.") : "";
      view.hint.hidden = !view.hint.textContent;

      const operate = may("operate") && l.finishing !== "freed" && l.connected;
      const rec = R.recordButton(l, serverNow()), st = (on && link.laptopState) || {};
      // No camera to be had: record without it (the Ask is beside the words on the picture).
      const blind = R.noCamera(l, st) && !rec.cancel;
      // Also for a laptop that is not there: its order to record can be cancelled.
      const recorder = operate || (!!rec.cancel && may("operate"));
      // Before it records, the arrow beside Record says what goes into the recording (controls-look 5). The microphone is offered
      // only for a laptop that says it can leave it out.
      const withMenu = !!recorder && !blind && !rec.stop && !rec.cancel && rec.words === "Record" && !R.noCamera(l, st);
      const hasMic = on && link.caps.includes("microphone");
      P.patch(view.recbox, JSON.stringify([recorder, rec, blind, narrow(), withMenu, hasMic]), () => {
        if (!recorder) return null;
        if (blind) return P.btn("Record without camera", "lv-ctl", "blind", (b) => press(b, "/record", { laptops: [l.laptop], on: true, camera: false }), { disabled: rec.disabled });
        const main = P.btn(rec.stop ? (narrow() ? "Stop" : "Stop recording") : rec.words === "Record" ? [el("span", { class: "lv-recdot", "aria-hidden": "true" }), "Record"] : rec.words,
          "lv-ctl" + (rec.stop ? " stop" : ""), "rec", (b) => {
            const without = withMenu ? { ...(camera ? {} : { camera: false }), ...(hasMic && !recSound ? { microphone: false } : {}) } : {};
            return Object.keys(without).length ? press(b, "/record", { laptops: [l.laptop], on: true, ...without }) : record(lap(l.laptop), b);
          }, { disabled: rec.disabled, "aria-label": rec.words });
        return withMenu ? [main, recordMenu(hasMic)] : main;
      });
      const section = sections.draw(l);
      view.ends.hidden = !recorder && !section;

      // Control just taken: the keys go there without another click (unless a name is being typed).
      if (view.wantFocus === l.laptop && controlling && on) { view.wantFocus = ""; if (!sections.node.contains(document.activeElement)) view.pic.focus(); }
    }

    function control(icon, words, k, pressed, run, title) {
      return P.btn([P.icon(icon), el("span", null, words)], "lv-ctl" + (pressed ? " on" : ""), k, run, { "aria-pressed": String(pressed), "aria-label": words, title });
    }

    // The small bar at the top of the full screen. Without the keys held, Escape is the browser's and leaves full screen.
    function drawFull(l) {
      const full = isFull(), held = mine(l), link = linkOf(l.laptop), on = !!link && link.state === "on";
      view.full.hidden = !full;
      if (full && sections.node.parentNode !== view.full) view.full.insertBefore(sections.node, view.fullacts);
      else if (!full && sections.node.parentNode !== view.ends) view.ends.prepend(sections.node);
      const drawable = on && may("operate") && l.finishing !== "freed" && link.caps.includes("draw"), pointable = canPoint();
      P.patch(view.fullhead, JSON.stringify([full, held, l.name, l.rec.state, l.rec.since, R.unanswered(l, serverNow())]), () => (!full ? [] : [
        held ? el("span", { class: "lv-fullsays" }, "You control " + l.name) : null,
        recTag(l),
      ]));
      P.patch(view.fullacts, JSON.stringify([full, held, pointable, pointing, drawable, drawing, listening, keysHeld, may("operate")]), () => (!full ? [] : [
        view.fulltalk,
        control("headphones", listening ? "Listening" : "Listen", "flisten", listening, toggleListen, "Listen to the tester"),
        drawable ? control("pen", "Draw", "fdraw", drawing, () => setDrawing(!drawing), "Draw on its screen") : null,
        pointable ? control("point", "Point", "fpoint", pointing, () => setPointing(!pointing), "Show it where you point") : null,
        may("operate") ? control("laptop", "Laptop", "flaptop", overPicture, () => { overPicture = !overPicture; render(); }, "What the laptop can do") : null,
        control("unfull", "Exit full screen", "fexit", false, () => { exitFull(); render(); }, "Back to the window"),
        held ? control("x", "End control", "fend", false, release, "Give control back") : null,
      ]));
      if (full) drawTalk(view.fulltalk, l, on);
      view.fullhint.textContent = full && held ? (keysHeld ? "Hold Esc, or Ctrl and Option, to end control." : "Esc leaves full screen.") : "";
      view.fullhint.hidden = !view.fullhint.textContent;
      if (!full) overPicture = false;
    }

    // ---- the side panel
    const chatFromOthers = () => messages.filter((m) => m.kind === "chat" && m.email !== snap.you.email);
    function drawSide() {
      const operate = may("operate"), l = openLap();
      const segs = [["crew", "person", "Crew"], ["test", "flask", "Test"], ["heat", "eye", "Heatmap"], ["laptop", "laptop", "Laptop"]]
        .filter(([v]) => (v === "crew") || (!!l && (v === "heat" || operate)));
      // In full screen the Laptop button puts that part over the picture.
      const over = isFull() && overPicture;
      const now = over ? "laptop" : segs.some(([v]) => v === seg) ? seg : "crew";
      if (over && view.side.parentNode !== view.stage) view.stage.append(view.side);
      view.side.classList.toggle("over", over);
      const chats = chatFromOthers(), newest = chats.length ? chats[chats.length - 1].n : 0;
      if (now === "crew" && tab === "chat") seenChat.n = newest;
      const unread = chats.filter((m) => m.n > seenChat.n).length;
      P.patch(view.segs, JSON.stringify([segs.map((x) => x[0]), now, unread, over]), () => [
        el("div", { class: "lv-segrow", role: "tablist", "aria-label": "Side panel" }, ...segs.map(([v, icon, label]) =>
          P.btn([P.icon(icon), el("span", null, label), v === "crew" && unread ? el("span", { class: "lb-count" }, String(unread)) : null], "lv-seg4" + (now === v ? " on" : ""), "seg" + v,
            () => { seg = v; render(); }, { role: "tab", "aria-selected": String(now === v) }))),
        P.btn(P.icon("x"), "ghost small lv-shut", "hidecrew", () => {
          if (over) { overPicture = false; return render(); }
          crewShown = false; render(); const b = view.acts.querySelector('[data-k="showcrew"]'); if (b) b.focus();
        }, { "aria-label": "Close the panel" }),
      ]);
      view.crewbox.hidden = now !== "crew";
      view.testbox.hidden = now !== "test";
      view.heatbox.hidden = now !== "heat";
      view.lapbox.hidden = now !== "laptop";
      if (now === "test") panel.test(view.testbox);
      if (now === "heat") panel.heat(view.heatbox);
      if (now === "laptop") panel.laptop(view.lapbox);
      drawTakes();
      P.patch(view.sideHead, JSON.stringify([may("crew")]), () => [
        el("h2", null, "Crew"),
        may("crew") ? P.btn([P.icon("person"), "Invite"], "white small", "invite", crewDialog) : null,
      ]);
      P.patch(view.crew, JSON.stringify([snap.host.away, snap.crew.map((c) => [c.email, c.name, c.role, c.here])]), () => snap.crew.map((c) =>
        el("li", null, U.avatar(c.name, c.email, true), el("span", { class: "n" }, R.first(c) + (c.email === snap.you.email ? " (you)" : "")), el("span", { class: "lb-sub" }, R.crewLine(c, snap)))));
      P.patch(view.leave, String(R.mayLeave(snap.you)), () => (R.mayLeave(snap.you) ? P.btn("Leave this session", "ghost small", "leave", (b) =>
        U.confirm({ title: "Leave the session?", words: "You stop watching. The host can invite you again.", yes: "Leave", opener: b, run: async () => { leaving = true; const said = await send("/leave", {}); if (said) leaving = false; return said; } })) : null));
      P.patch(view.tabs, tab + unread, () => {
        const seg = el("div", { class: "lb-seg small", role: "tablist", "aria-label": "Notes or chat" });
        for (const [value, label] of [["note", "Notes"], ["chat", "Chat"]]) {
          seg.append(P.btn([label, value === "chat" && unread ? el("span", { class: "lb-count" }, String(unread)) : null], "lv-segbtn" + (tab === value ? " on" : ""), "tab" + value,
            () => { view.drafts = view.drafts || {}; view.drafts[tab] = view.say.value; tab = value; to = ""; view.say.value = view.drafts[tab] || ""; render(); }, { role: "tab", "aria-selected": String(tab === value) }));
        }
        return seg;
      });
      // CR49: who a chat message is for. Changing who is there, or closing Chat, goes back to Everyone.
      const others = snap.crew.filter((c) => c.email !== snap.you.email);
      if (tab !== "chat" || now !== "crew" || !others.some((c) => c.email === to)) to = "";
      view.to.hidden = tab !== "chat" || !others.length;
      view.tags.hidden = tab !== "note";
      P.patch(view.to, JSON.stringify([tab, to, others.map((c) => [c.email, c.name])]), () => {
        if (tab !== "chat" || !others.length) return null;
        const menu = Sh.choiceMenu({ label: "Send to", current: to, items: [{ value: "", label: "Everyone" }, ...others.map((c) => ({ value: c.email, label: R.first(c) }))], onPick: (it) => { to = it.value; render(); view.say.focus(); } });
        menu.host.querySelector("button").setAttribute("data-k", "to");
        return [el("span", { class: "lb-sub" }, "To"), menu.host];
      });
      const list = messages.filter((m) => m.kind === tab);
      const atEnd = view.feed.scrollHeight - view.feed.scrollTop - view.feed.clientHeight < 40;
      const changed = P.patch(view.feed, tab + ":" + (list.length ? list[list.length - 1].n : 0), () => (list.length ? list.map((m) => {
        const meta = R.meta(m);
        const private_ = R.privateLine(m, snap.you.email);
        return el("li", private_ ? { class: "private" } : null, el("p", { class: "meta" }, el("b", null, private_ ? private_.who : meta.lead), " · " + (private_ ? private_.rest : meta.rest.filter(Boolean).join(" · "))), el("p", null, m.tag ? el("span", { class: "lb-tag sand" }, R.tagName(m.tag)) : null, m.bare ? null : (m.tag ? " " : "") + m.text));
      }) : el("li", { class: "none lb-sub" }, tab === "note" ? "No notes yet." : "No messages yet.")));
      if (changed && atEnd) view.feed.scrollTop = view.feed.scrollHeight;
      view.say.setAttribute("aria-label", tab === "note" ? "Add a note" : to ? "Private message" : "Message the crew");
      view.sideNote.textContent = R.sayNote(tab, to, openLap());
    }

    // The sound's delay in numbers (CR50), as the browser counts it, kept current while the dialog is open.
    function detailsDialog(which, opener) {
      U.dialog("Connection details", (body, close) => {
        const words = (v) => (v === undefined ? "Not measured yet" : v + " ms");
        const buffer = el("dd", null, ""), trip = el("dd", null, "");
        const draw = () => { const d = (linkOf(which) || {}).delay || {}; buffer.textContent = words(d.buffer); trip.textContent = words(d.trip); };
        const note = el("p", { class: "lb-sub" }, "The buffer is measured while you listen. Bluetooth headphones add 100 to 300 ms of their own.");
        body.append(el("dl", { class: "lb-facts plain" }, el("dt", null, "Sound buffer"), buffer, el("dt", null, "Round trip"), trip), note, el("div", { class: "lb-foot end" }, U.btn("Done", "primary", close)));
        draw();
        const every = setInterval(() => { if (buffer.isConnected) draw(); else clearInterval(every); }, 1000);
      }, opener);
    }

    // ---- sound: only the open laptop is heard
    function drawSound() {
      const link = linkOf(open), stream = listening && link && link.state === "on" ? link.sound : null;
      if (view.sound.srcObject === stream) return;
      view.sound.srcObject = stream;
      view.blocked = false;
      if (stream) view.sound.play().catch((e) => { if (e && e.name === "NotAllowedError") { view.blocked = true; render(); } });
    }

    // Clocks move without the page being drawn again.
    function tick() {
      if (mode !== "crew") return;
      const now = serverNow();
      for (const n of app.querySelectorAll("[data-since]")) n.textContent = n.dataset.since ? R.clock((now - Number(n.dataset.since)) / 1000) : "";
      if (view.say) { const c = to && snap.crew.find((p) => p.email === to); view.say.placeholder = c ? "Write to " + R.first(c) : R.notePlaceholder(tab, openLap(), now); }
    }
    const ticker = setInterval(tick, 1000);

    // Held keys are repeated, and control is kept while it is used.
    const beat = setInterval(() => {
      if (mode === "over") return clearInterval(beat);
      const h = holderNow(), now = Date.now();
      if (h) h.beat();
      if (snap && mine(openLap()) && R.useDue(now, input.last, input.sent)) { input.sent = now; U.api(api + "/control", "POST", { laptop: open, do: "use" }); }
    }, 250);

    // ---- leaving, hiding, resizing
    const away = () => { letGo(); stopTalk(); if (pointerNow()) pointerNow().hide(); };
    // Command (or Ctrl) and Return adds a section, unless the keys are the laptop's.
    window.addEventListener("keydown", (e) => {
      if (mode !== "crew" || e.key !== "Enter" || !(e.metaKey || e.ctrlKey) || e.repeat || e.target === view.pic || document.querySelector("dialog[open]")) return;
      e.preventDefault();
      sections.add();
    });
    window.addEventListener("blur", away);
    window.addEventListener("pagehide", away);
    document.addEventListener("visibilitychange", () => { if (document.hidden) { away(); poller.replan(); } else poller.now(); });
    window.addEventListener("online", () => poller.now());
    window.addEventListener("offline", () => { offline = true; render(); });
    document.addEventListener("focusin", (e) => { if (mode === "crew" && e.target === view.pic) render(); });
    document.addEventListener("focusout", (e) => { if (mode === "crew" && e.target === view.pic) setTimeout(render, 0); });
    narrowQuery.addEventListener("change", () => { if (narrow() && mine(openLap())) release(); render(); });

    message("Opening the session", "");
    poller.start(1000);
    poller.now();
  }

  (async () => {
    const ctx = await Sh.boot({ page: "live", nav: "today", title: "Live session" });
    const nav = ctx.bar.top.querySelector(".lb-nav");
    if (nav) nav.hidden = !ctx.labs.some(window.LabRules.usable);
    const q = new URLSearchParams(location.search), id = q.get("id");
    if (id) return session(ctx, id);
    // Back from Zoho's page (upload-permission.js).
    const allow = q.get("allow");
    if (allow) {
      q.delete("allow");
      history.replaceState(null, "", "/live/" + (q.toString() ? "?" + q : ""));
      if (allow === "finish") {
        const r = await U.call(ctx.me, "/upload-permission/finish", "POST", {});
        Sh.toast(r.status === 200 ? "Uploads allowed." : U.why(r, "That didn’t work. Press Allow uploads again."), r.status !== 200);
      } else Sh.toast(allow === "declined" ? "Uploads were not allowed." : allow === "blocked" ? "Your Zoho admin blocks this. Ask them to allow Greenroom Lab." : "That didn’t work. Press Allow uploads again.", true);
    }
    window.LiveStart(ctx, q.get("place") || "", (made, mail) => {
      history.pushState(null, "", "/live/?id=" + encodeURIComponent(made));
      window.addEventListener("popstate", () => location.reload());
      if (mail && mail !== "sent") Sh.toast("The invitation mail was not sent. Give the crew the link to this page.", true);
      session(ctx, made);
    });
  })();
})();
