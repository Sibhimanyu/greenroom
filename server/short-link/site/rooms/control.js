// /rooms/control/: one room, shaped like the Mac app. What is on the screen is decided in rules.js (view); this draws it and
// sends the presses. Parts are redrawn only when they change, so a finger or a half-typed line is left alone.
"use strict";
(function () {
  const R = window.RoomsRules, app = document.getElementById("app");
  window.RoomsNet.start((net, demo) => {
    const el = net.el;
    let target = !demo ? R.target(location.hash) : /^(connecting|noanswer|failed)$/.test(demo.state) ? { kind: "wait", id: "demo-room-00000001" } : { kind: demo.state === "moderator" || demo.role === "moderator" || demo.state === "helper" ? "help" : "own", id: "1" };
    let seat = null, conn = null, dead = false, joinedAt = 0, silent = 0;
    const m = { state: null, room: null, roomAt: 0, role: "operator", own: true, owner: false, narrow: false, chatSeen: null, mac: null, live: false, cohosts: [], myId: "", pending: {}, heard: [], notes: {}, noteSeen: {}, messages: {}, seen: {}, talk: "", names: {}, sendingTo: "", open: undefined, panel: demo && demo.panel || null, pick: "", lastCamera: "", picture: "recording" };
    let rev = 0, ask = null, asker = "", notice = null, idN = 0;
    const drafts = {};   // one per conversation, so half a private line never reaches everyone
    let outbox = [];   // lines on their way, or that did not get there: in this page only
    let cursor = "0", told = false, reading = false, readAt = 0;
    // A phone: one panel at a time, and the dock is its tab row.
    const phone = window.matchMedia("(max-width: 700px), (max-height: 500px)");
    let shown = "";   // the tab on screen
    let guest = false;   // came with the code and no account
    const drawn = {};
    const care = window.RoomsCare(app);
    const media = window.RoomsChatMedia({ el, net, m, seat: () => seat, say: (words) => say(words), redraw: () => draw(),
      addLine: (rec) => { m.messages = R.message(m.messages, rec, m.myId); },
      dropLine: (file) => { m.messages = Object.fromEntries(Object.entries(m.messages).filter(([, r]) => !(r.file && r.file.id === file))); } });
    const uid = () => "r" + Date.now().toString(36) + (++idN).toString(36) + Math.random().toString(36).slice(2, 6);
    const feedback = window.RoomsFeedback({ el, net, R, m, uid, app, draw: () => draw(), say: (text) => say(text), seat: () => seat, gone: (r) => gone(r) });

    const asking = window.RoomsAskBox({ el, net, R, uid, draw: () => draw(), seat: () => seat, gone: (r) => gone(r) });

    let parts = {}, keptFor = null;   // whose open panels are in m.open
    const card = window.RoomsCard({ el, feedback, asking, press: (p) => press(p), openTalk: (id) => openTalk(id), choose: (id) => choose(id),
      pick: (id) => { m.pick = id; draw(); }, media: { line: (l) => media.line(l), pending: (t) => media.pending(t), foot: (...a) => media.foot(...a), chosen: (t) => media.chosen(t) }, draft: (talk) => drafts[talk] || "", setDraft: (talk, text) => { drafts[talk] = text; }, sendChat: () => sendChat(), outbox: (talk) => outbox.filter((o) => o.talk === talk), again: (id) => again(id) });
    const icon = window.RoomsCard.icon;
    const panels = window.RoomsPanels({ el, icon, R, demo });
    const picture = window.RoomsPicture({ net, seat: () => seat, slot: () => parts.show && parts.show.querySelector(".frame img"), first: () => draw() });
    const edge = window.RoomsCard.crowd(el, "edge"), beside = window.RoomsCard.crowd(el, "beside");
    edge.node.stays = beside.node.stays = true;
    const isOp = () => R.can(m.role, "record");
    const loadOpen = () => { if (keptFor !== isOp()) { keptFor = isOp(); m.open = panels.load(keptFor); } };
    function shell() {
      document.body.className = "control"; parts = panels.frame(app, { own: m.own, leave: askLeave }); for (const k of Object.keys(drawn)) delete drawn[k];
      parts.lead.addEventListener("click", () => { if (app.classList.contains("paged")) choose("controls"); });
      parts.take.addEventListener("click", () => { const stop = view().bar.find((b) => b.tone === "stop"); if (stop) press(stop); });
      window.GrComposer.keepEnd(parts.chatBody);
      parts.newer.addEventListener("pointerdown", (ev) => ev.preventDefault());
      parts.newer.addEventListener("click", () => { parts.chatBody.scrollTop = parts.chatBody.scrollHeight; parts.newer.hidden = true; });
      parts.chatBody.addEventListener("scroll", () => { const x = parts.chatBody; if (x.scrollHeight - x.scrollTop - x.clientHeight < 40) parts.newer.hidden = true; });
    }

    // A part is drawn again only when what it shows changed.
    function part(name, value, make) {
      const sig = JSON.stringify(value);
      if (drawn[name] === sig) return;
      drawn[name] = sig;
      const node = parts[name], had = node.contains(document.activeElement) && document.activeElement.getAttribute("data-key");
      window.RoomsPatch(node, [make(value)].flat(Infinity).filter(Boolean));
      if (had && !node.contains(document.activeElement)) { const again = node.querySelector('[data-key="' + had.replace(/["\\]/g, "") + '"]'); if (again && !again.disabled) again.focus(); }
    }

    const view = (at = Date.now()) => R.view(Object.assign({}, m, { picNamed: picture.named(), now: at, narrow: phone.matches, offline: navigator.onLine === false, away: document.hidden }));

    function draw() {
      if (dead || !parts.bar) return;
      const had = care.spot();
      loadOpen();
      const seen = Date.now(), v = view(seen);   // drawing takes time: what later() still has to draw is reckoned from here
      shown = v.cards ? (v.cards.some((p) => p.id === "chat") ? "chat" : "") : v.tab;
      // What is open in Chat or Feedback has been read, unless the tab is behind another.
      for (const p of document.hidden ? [] : v.cards || [v.panel]) {
        if (p && p.id === "chat") { if (p.talk) { for (const l of p.rows) m.seen[l.id] = true; } else { const lines = R.chat(m.state); if (lines.length) m.chatSeen = lines[lines.length - 1].id; } }
        if (p && p.id === "feedback") for (const l of p.rows) m.noteSeen[l.id] = true;
      }
      app.dataset.role = v.op ? "op" : "mod";
      app.classList.toggle("isoff", v.off);
      app.classList.toggle("wide", v.wide);
      // A phone off its Controls tab: that tab fills the screen under a slim strip (look-phone.css).
      // (A Moderator has no Controls page, so no picture to keep small: their header keeps the room's name.)
      const paged = !v.wide && !!v.tab && v.tab !== "controls" && v.tabs.some((t) => t.id === "controls");
      app.classList.toggle("paged", paged);
      care.text(parts.where, paged ? ((v.tabs.find((t) => t.id === v.tab) || {}).label || "") : "");
      care.text(parts.title, v.title); care.text(parts.role, v.tag); care.text(parts.link, v.link.text); parts.link.dataset.tone = v.link.tone;
      // The count of what is new, as the presenter\u2019s page does it: a number, never a name or a word of a message.
      document.title = (v.unread > 0 ? "(" + v.unread + ") " : "") + (v.title ? v.title + " - " : "") + "Greenroom Rooms";
      parts.quiet.hidden = !v.notice; care.text(parts.quiet, v.notice);
      parts.alert.hidden = !v.alert; care.text(parts.alert, v.alert || "");
      parts.saved.hidden = !v.saved; care.text(parts.saved, v.saved || "");
      const headSays = () => {
      const s = care.door(parts, v), was = parts.waits.offsetHeight;
      parts.waits.hidden = !s;
      part("waits", s, () => (s ? [el("div", { class: "what" }, care.title(el, s), s.what && el("p", {}, s.what), s.note && el("p", { class: "faint" }, s.note), s.more > 0 && el("p", { class: "faint" }, s.more + " more in Participants")),
        el("div", { class: "acts" }, R.order(s.presses).map((i) => card.action(s.presses[i], "pill " + R.cls(s.presses[i].kind))))] : null));
      app.classList.toggle("asking", !!s);
      return was !== parts.waits.offsetHeight;
      };
      // The pill is there while there is a take. A phone keeps the time and drops the word.
      parts.take.hidden = !v.take;
      const canStop = paged && v.bar.some((b) => b.tone === "stop" && !b.disabled);
      parts.take.disabled = !canStop;
      if (canStop) parts.take.setAttribute("aria-label", "Stop recording, " + v.take); else parts.take.removeAttribute("aria-label");
      takeSays(v.take, v.paused);
      parts.lead.hidden = !v.op;
      // The room's buttons are in the dock on a laptop, under the picture on a phone.
      if (parts.bar.parentNode !== (v.wide ? parts.dock : parts.lead)) { if (v.wide) parts.dock.prepend(parts.bar); else parts.lead.append(parts.bar); }
      parts.bar.hidden = !v.op || !v.bar.length;
      parts.rule.hidden = !v.wide || parts.bar.hidden;
      // The audience screen went: back to the recording\u2019s, which stays chosen when the screen comes back.
      const pics = v.pics || { pick: m.picture, names: {} };
      if (m.state && v.ready) look(pics.pick);
      // Named for the picture that is on the page, not the one asked for, until that one is here.
      const on = picture.pic() || pics.pick, name = pics.names[on];
      const plate = () => (pics.two
        ? el("span", { class: "pics", role: "group", "aria-label": "Which picture" }, ["recording", "audience"].map((id) => el("button", { type: "button", "data-key": "pic:" + id, "aria-pressed": String(id === on), "aria-busy": id === pics.pick && id !== on ? "true" : null, onclick: () => { look(id); draw(); } }, el("span", {}, id === "recording" && pics.rolling && el("i", { class: "recdot" }), pics.names[id]))))
        : el("span", { class: "shows" }, on === "recording" && pics.rolling && el("i", { class: "recdot" }), name));
      part("show", [v.ready, v.picture, v.pics, on, picture.here()], () => (!v.ready ? window.GrLoad.mark(true) : !v.picture ? null : [el("div", { class: "frame" }, picture.here() ? el("img", { "data-live": "picture" }) : el("p", {}, "The picture is on its way"), plate())]));
      picture.show(name);
      part("bar", v.bar.map((b) => [b.id, b.label, b.tone, b.disabled, b.busy, b.status, b.key, b.args, b.pressed, b.menu]), () => v.bar.map(card.tool));
      if (parts.shut) part("shut", v.closeRoom && [v.closeRoom.disabled, v.closeRoom.args], () => v.closeRoom && el("button", { type: "button", class: "leave", "data-key": "closeRoom", disabled: v.closeRoom.disabled, onclick: () => press(v.closeRoom) }, icon("leave"), el("span", {}, "End")));
      part("tabs", v.tabs, () => card.tabs(v.tabs));
      const open = !v.wide ? [v.tab] : v.ready ? v.cards.map((p) => p.id) : R.opened(v.op, m.open);
      parts.nothing.hidden = !(v.wide && !v.op && !open.length);
      const arrange = () => panels.arrange({ op: v.op, wide: v.wide, open }, () => { for (const id of open) place(id, v.wide ? v.cards.find((p) => p.id === id) || null : v.panel, v.wide); }, drawSoon);
      arrange();
      if (headSays()) { arrange(); care.inView(); }   // after the panels: what People shows decides it, and it changes their height
      // The questions page\u2019s emoji: along the picture\u2019s right edge, or (a Moderator has no picture) beside "Questions".
      const frame = v.op && parts.show.querySelector(".frame"), head = !v.op && parts.questionsTop && parts.questionsTop.querySelector(".phead h2");
      if (frame && edge.node.parentNode !== frame) frame.append(edge.node);
      if (head && head.nextSibling !== beside.node) head.after(beside.node);
      edge.set(frame ? v.crowd : []); beside.set(head ? v.crowd : []);
      care.keepEnd(parts.chatBody);
      care.tell(parts.heard, v, m.state && R.chat(m.state));
      if (!ask && !asker) care.land(had);
      // The boxes after a redraw: as tall as their words, their Send lit when there is something to send.
      for (const row of app.querySelectorAll(".grc-row")) { const f = row.querySelector(".grc-field"); if (f) window.GrComposer.refresh(f, row.querySelector(".grc-send"), () => f.getAttribute("data-key") === "say" && media.chosen(f.getAttribute("data-talk"))); }
      // The box says the moment its line would be kept at; only the words change, so what is typed stays.
      noteSays(v.clock);
      // A question is about what was on the screen when it was asked: when its button goes, or would now do something else, the question goes.
      const asked = ask && (v.asks || {})[ask.key];
      if (ask && (!asked || asked.busy || JSON.stringify(asked.args) !== ask.args)) ask = null;
      parts.ask.hidden = !ask;
      part("ask", ask && [ask.key, asked.confirm, v.off], () => (ask ? dialog(v, asked) : null));
      if (ask) asker = ask.from; else if (asker) { window.RoomsDraw.giveBack(app, asker); asker = ""; }
      parts.toast.hidden = !notice;
      if (notice) part("toast", [notice.text, notice.talk], () => (notice.talk ? el("button", { type: "button", "data-key": "toast", onclick: () => { const id = notice.talk; notice = null; openTalk(id); } }, notice.text) : el("span", {}, notice.text)));
      else drawn.toast = "";
      later(v, seen);
    }

    function takeSays(words, paused) {
      part("take", [words, paused], () => {
        const word = /^(Recording) (.+)$/.exec(words);
        return words ? [el("i", { class: "dot" + (paused ? " paused" : ""), "aria-hidden": "true" }), word ? [el("span", { class: "word" }, word[1] + " "), word[2]] : words] : null;
      });
    }
    function noteSays(clock) {
      const note = clock && app.querySelector('[data-key="note"]');
      if (note && note.placeholder !== "Write feedback at " + clock) note.placeholder = "Write feedback at " + clock;
    }

    // Nothing is drawn on a beat. What changes with the clock alone is set for its moment: a press the Mac never answered, a
    // line that goes away, the link counting as down, a question change the Mac has not said yet. Only the recording's time
    // ticks, and only its words. A page that is hidden has neither; coming back draws, which sets them again.
    let beat = 0, soon = 0;
    function later(v, seen) {
      clearTimeout(soon); soon = 0;
      const take = !dead && parts.bar && !document.hidden && v && v.clock && R.take(m.room, m.roomAt);
      const runs = !!take && !take.paused && /^Recording /.test(v.take);   // not "Starting\u2026"
      if (!runs) { clearInterval(beat); beat = 0; }
      else if (!beat) beat = setInterval(tick, 500);
      if (dead || !parts.bar || document.hidden) return;
      const now = Date.now(), due = [];
      for (const id in m.pending) { const p = m.pending[id]; if (p.done) due.push(p.done + 3000); else if (!/^(question|helperAnswer)$/.test(p.type)) due.push(p.at + (p.received ? R.ANSWER_MS : R.RECEIVED_MS)); }
      if (notice) due.push(notice.until);
      // These two only change what is drawn: one already past when this was drawn is on screen; one passed since is due at once.
      for (const at of [!m.live && m.downAt ? m.downAt + R.DOWN_MS : 0, ...m.heard.map((ev) => ev.heardAt + R.HEARD_MS)]) if (at >= seen) due.push(at);
      if (due.length) soon = setTimeout(sweep, Math.max(0, Math.min(...due) - now) + 20);
    }
    function tick() {
      const take = !dead && parts.bar && !document.hidden && R.take(m.room, m.roomAt);
      if (!take) { clearInterval(beat); beat = 0; return; }
      const now = Date.now(), words = R.takeWords(take, now);
      takeSays(words, false);
      if (parts.take.hasAttribute("aria-label")) parts.take.setAttribute("aria-label", "Stop recording, " + words);
      noteSays(R.clock(take.ms(now)));
    }
    function sweep() {
      if (dead || !parts.bar || document.hidden) return;
      const now = Date.now();
      for (const late of R.overdue(m.pending, now, !m.own)) if (m.pending[late.id] && !/^(question|helperAnswer)$/.test(m.pending[late.id].type)) { const out = m.pending[late.id].out; delete m.pending[late.id]; if (out) unsent(out); else if (m.mac !== false) say(late.text); }
      if (notice && now > notice.until) notice = null;
      for (const id in m.pending) if (m.pending[id].done && now - m.pending[id].done > 3000) delete m.pending[id];   // the Mac says something else
      draw();
    }

    function look(pic) {
      m.picture = pic;
      picture.choose(pic);
      if (conn && conn.look) conn.look(pic);
    }

    // One page in its place: the head, the chips, the list and the foot. A redraw keeps the list where it was read to; a chat
    // read to its end stays at the end.
    function place(name, p, wide) {
      const body = parts[name + "Body"], was = drawn[name + "Id"];
      const atEnd = !was || (p && p.id === "chat" && drawn[name + "Talk"] !== p.talk) || body.scrollHeight - body.scrollTop - body.clientHeight < 24, top = body.scrollTop;
      const sig = p && [wide, p, p.id === "feedback" && feedback.sig(), p.id === "questions" && asking.sig(), p.id === "chat" && media.sig(), p.id === "chat" && JSON.stringify(outbox)];
      // The row of conversations stays where it was swiped to; only opening another brings that one into view.
      const chips = () => parts[name + "Top"].querySelector(".chips"), left = chips() ? chips().scrollLeft : 0, moved = !p || was !== p.id || drawn[name + "Talk"] !== p.talk;
      let made = null;
      const make = () => made || (made = p ? card.page(p) : {});
      part(name + "Top", sig, () => [p && el("div", { class: "phead" }, el("h2", {}, p.title), p.count && el("span", { class: "faint" }, p.count),
        wide && el("button", { type: "button", class: "x", "data-key": "x:" + p.id, "aria-label": "Close " + p.title, onclick: () => shut(p.id) }, icon("close"))), make().top]);
      const before = drawn[name + "Body"];
      const last = () => { const all = body.querySelectorAll(".chatlines .line:not(.mine)"); return all.length ? all[all.length - 1].textContent : ""; };
      const lastWas = p && p.id === "chat" ? last() : "";
      part(name + "Body", sig, () => make().body);
      part(name + "Foot", sig, () => make().foot);
      drawn[name + "Id"] = p ? p.id : ""; drawn[name + "Talk"] = p ? p.talk : "";
      const on = parts[name + "Top"].querySelector('.chip[aria-pressed="true"]');
      if (chips()) chips().scrollLeft = left;
      if (on && moved) { const row = on.parentNode; if (on.offsetLeft < row.scrollLeft || on.offsetLeft + on.offsetWidth > row.scrollLeft + row.clientWidth) row.scrollLeft = on.offsetLeft - 16; }
      if (name === "chat" && parts.newer) { if (atEnd || !p) parts.newer.hidden = true; else if (last() !== lastWas) parts.newer.hidden = false; }
      if (p && before !== drawn[name + "Body"]) body.scrollTop = p.id === "chat" && (atEnd || was !== "chat") ? body.scrollHeight : was === p.id ? top : 0;
    }

    function openTalk(id) {
      m.talk = id;
      reveal("chat");
      const chat = app.querySelector('[data-key="say"]');
      if (chat && !chat.disabled && !phone.matches) chat.focus();
    }

    function dialog(v, asked) {
      const words = asked.confirm;
      const buttons = R.order(words.presses).map((i) => {
        const x = words.presses[i], out = x.kind === "wayOut";
        return el("button", { type: "button", class: R.cls(x.kind), "data-key": out ? "no" : "yes", disabled: !out && v.off, onclick: () => { ask = null; if (out) draw(); else send(asked); } }, x.words);
      });
      // Return never stops or removes: the way out has the keys.
      setTimeout(() => { const no = parts.ask.querySelector('[data-key="no"]'); if (no) no.focus(); }, 0);
      return el("div", { class: "card", role: "alertdialog", "aria-labelledby": "askHead" },
        el("h2", { id: "askHead" }, words.title),
        el("p", {}, words.text),
        el("div", { class: "acts" }, buttons));
    }
    // Leaving is leaving the room: asked first, the place given back, and a page that says so.
    function askLeave() {
      const picked = target.kind === "pick";   // their own link brings them back
      const back = picked ? "To come back, open your link again." : guest ? "To come back, enter the code again. The host lets you in." : "To come back, open your link again, or ask the host.";
      window.RoomsDraw.ask(el, { title: "Leave the room?", text: back, presses: [{ words: "Leave", kind: "destructive" }, { words: "Cancel", kind: "wayOut" }] },
        async () => {
          dead = true; if (conn) conn.close();
          // The place is freed for somebody else; the page goes whether or not that got through.
          await Promise.race([net.leave(seat), sleep(3000)]).catch(() => {});
          if (!picked) net.forgetGuest();
          conn = null; seat = null; ask = null; notice = null;
          words("empty-chair", { title: "You left the room.", text: back });
        });
    }
    // Open a panel (and leave it open); the dock's switch closes it again.
    function reveal(id) {
      if (phone.matches) { m.panel = id; remember(id); }
      else { loadOpen(); const open = R.opened(isOp(), m.open); if (open.indexOf(id) < 0) return setOpen(open.concat(id)); }
      draw();
    }
    function setOpen(list) { m.open = R.opened(isOp(), list); panels.keep(isOp(), m.open); draw(); }
    function shut(id) {
      setOpen(R.opened(isOp(), m.open).filter((x) => x !== id));
      const switched = app.querySelector('[data-key="tab:' + id + '"]');
      if (switched) switched.focus({ preventScroll: true });
    }
    function choose(id) { if (!phone.matches && R.opened(isOp(), m.open).indexOf(id) >= 0) shut(id); else reveal(id); }
    // ---------- the phone's Back: from a tab to Controls (a Moderator's Chat), and never out of the room without asking.
    // The steps are taken on a press, so a browser does not skip them.
    const home = () => (isOp() ? "controls" : "chat");
    const at = () => history.state || {};
    function guard() { if (seat && phone.matches && !at().rm) history.pushState({ rm: true }, ""); }
    function remember(id) {
      if (!seat) return;
      guard();
      if ((at().tab || home()) === id) return;   // also while our own menu holds a step of its own
      if (id === home()) { if (at().tab) history.back(); } else if (at().tab) history.replaceState({ rm: true, tab: id }, ""); else history.pushState({ rm: true, tab: id }, "");
    }
    function stepped() {
      if (dead || !seat || !phone.matches || at().grm) return;
      if (at().rm) { const to = at().tab || home(); ask = null; if (m.panel !== to && !(to === home() && !m.panel)) m.panel = to; return draw(); }
      history.pushState({ rm: true }, "");
      if (ask) { ask = null; return draw(); }
      if (!m.own) return askLeave();
      window.RoomsDraw.ask(el, { title: "Go to All rooms?", text: "The room stays open.", presses: [{ words: "All rooms", kind: "main" }, { words: "Cancel", kind: "wayOut" }] }, () => location.assign("/rooms/"));
    }
    window.addEventListener("popstate", stepped);
    app.addEventListener("click", guard, true);
    function say(text) { notice = { text, until: Date.now() + 6000 }; draw(); }

    function press(p) {
      if (p.disabled) return;
      if (p.confirm) { ask = { key: p.key, args: JSON.stringify(p.args), from: document.activeElement.getAttribute("data-key") }; return draw(); }
      send(p);
    }
    // An answer that means the room is over (410) or the seat is gone (403): the page says so, never the service's word for it.
    function gone(r) {
      if (r.status === 410) end(R.over(r.body, !m.own));
      else if (r.status === 403) rejoin(403);
      else return false;
      return true;
    }
    async function send(p) {
      if (/^(setCamera|pickMic|roomDisplay)$/.test(p.type)) m.pick = "";
      const id = uid(), waiting = { key: p.key, at: Date.now(), received: false, type: p.type, args: p.args, out: p.out };
      m.pending[id] = waiting; draw();
      if (p.type === "helperAnswer") {
        const room = m.door && m.door.room, r = room ? await net.helpers({ room, answer: p.args }) : { status: 404, body: {} };
        delete m.pending[id];
        if (r.status === 410) return gone(r);
        if (r.status === 200) m.door = doorFrom(room, r.body);
        else say(r.body.error || "That did not go through. Check your connection.");
        return draw();
      }
      if (p.type === "question") {
        const { action: act, questionId, expect } = p.args;
        const r = await net.question(seat, Object.assign({ action: act, questionId: String(questionId) }, expect ? { expect } : {}));
        delete m.pending[id];
        if (gone(r)) return;
        if (r.status === 200) m.heard.push({ action: act, id: questionId, heardAt: Date.now() });
        else say(r.status === 409 && r.body.current ? "Someone changed what is shown. Press again." : r.status === 409 && r.body.error === "not_recording" ? "That works while recording." : r.body.error || "That did not go through.");
        return draw();
      }
      const body = R.action(p.type, p.args, rev, id);
      let r = await net.action(seat, body);
      if (r.status === 0) r = await net.action(seat, body);   // the same id: the service queues it once
      if (!m.pending[id]) return;
      if (r.status !== 200) {
        delete m.pending[id];
        if (gone(r)) return;
        if (r.status === 404) return rejoin(r.status);
        if (p.out) return unsent(p.out, r.body.error);
        return say(r.body.error || "That did not go through. Check your connection.");
      }
      waiting.at = Date.now();
      draw();
    }
    // The box empties at once and keeps the typing; the line waits under the others until it is there, or says "Not sent".
    function sendChat() {
      const now = view(), p = (now.cards || [now.panel]).find((x) => x && x.id === "chat");
      if (!p || p.id !== "chat" || !p.canWrite) return;
      const text = (drafts[p.talk] || "").trim(), files = media.chosen(p.talk);
      if (!text && !files) return;
      drafts[p.talk] = "";
      const box = app.querySelector('[data-key="say"]');
      if (box) box.value = "";
      if (files) { media.sendDrafts(p.talk, !!p.presenter, text); return draw(); }
      const line = { id: uid(), talk: p.talk, kind: p.presenter ? "presenter" : p.talk ? "private" : "everyone", text };
      outbox.push(line);
      deliver(line);
      const list = parts.chatBody;
      list.scrollTop = list.scrollHeight;
    }
    function deliver(line) {
      line.failed = false; line.why = "";
      if (line.kind === "private") return sendPrivate(line);
      send(line.kind === "presenter" ? { type: "presenterChat", key: "presenterChat", out: line.id, args: { presenter: line.talk, text: line.text } }
        : { type: "chatSend", key: "chatSend", out: line.id, args: { text: line.text } });
    }
    function again(id) { const line = outbox.find((o) => o.id === id); if (line) deliver(line); }
    function arrived(id) { outbox = outbox.filter((o) => o.id !== id); }
    function unsent(id, why) { const line = outbox.find((o) => o.id === id); if (line) { line.failed = true; line.why = why || ""; } draw(); }
    async function sendPrivate(line) {
      const to = line.talk, body = { cid: line.id, to, text: line.text }, mine = seat;
      draw();
      let r = await net.message(mine, body);
      if (r.status === 0) r = await net.message(mine, body);   // the same id never makes two
      if (seat !== mine) return;
      if ((r.status === 200 || r.status === 201) && r.body.record) { arrived(line.id); m.messages = R.message(m.messages, r.body.record, m.myId); }
      else if (gone(r)) return;
      else return unsent(line.id, r.body.error || "Check your connection.");
      draw();
    }
    // A record as it arrives: a note, or a private line. A new one elsewhere says who, and opens that conversation.
    function hear(rec, fresh) {
      // What was there when the page came in is not news.
      if (rec && rec.kind === "note" && !fresh) m.noteSeen[rec.id] = true;
      m.notes = R.note(m.notes, rec);
      const had = rec && m.messages[rec.id];
      m.messages = R.message(m.messages, rec, m.myId);
      // A private picture or video is fetched as it arrives: the service keeps it two minutes.
      if (rec && rec.file && !had && m.messages[rec.id]) media.want(rec.file, true);
      if (!rec || rec.kind !== "message" || had || rec.from.id === m.myId || !m.messages[rec.id]) return;
      // One that also went by the call was read there: no second alert.
      if (!fresh || rec.inZoom) { m.seen[rec.id] = true; return; }
      const open = shown === "chat" && m.talk === rec.from.id;
      if (rec.file && !rec.text) rec = Object.assign({}, rec, { text: "sent a " + rec.file.kind });
      if (open) care.say(parts.heard, rec.from.name + ", to you: " + rec.text);
      else notice = { text: rec.from.name + ", to you: " + (rec.text.length > 60 ? rec.text.slice(0, 59) + "\u2026" : rec.text), talk: rec.from.id, until: Date.now() + 8000 };
    }
    // Files named in the snapshot’s lines: Everyone’s, and a presenter’s team chat (private).
    function seeFiles(state) {
      const ids = new Set(), see = (lines, secret) => { for (const l of lines || []) if (l.file) { ids.add(l.file.id); media.want(l.file, secret); } };
      see(state.chat, false);
      for (const t of R.presenters(state)) see(t.lines, true);
      media.tidy(ids);
    }
    function on(name, d) {
      if (dead) return;
      // What was written while the line was down is fetched when it is back (and as it goes, on the slow way).
      if (name === "live") { m.live = d.up; m.downAt = d.up ? 0 : m.downAt || Date.now(); if (d.up && Date.now() - readAt > 3000) records(); }
      else if (name === "room") { if (d.ended) return end(R.over(d, !m.own)); m.room = d; m.roomAt = Date.now(); }
      else if (name === "state") {
        if (!d.state) return;
        if (!d.state.room) {
          if (!m.state) return end({ title: "This meeting isn\u2019t open", text: m.own ? "Open it on your Mac, then try again." : "Ask the host.", retry: true }, { retry: true });
          // The room has gone from the picture. The reason follows at once when it ended; when none does, help from the web was turned off.
          if (!silent) silent = setTimeout(() => end(R.bye("off", !m.own)), 6000);
          return;
        }
        clearTimeout(silent); silent = 0;
        // What was written before this page came is not news.
        if (m.chatSeen === null && d.state.chat) { const l = R.chat(d.state); m.chatSeen = l.length ? l[l.length - 1].id : ""; }
        for (const t of R.presenters(d.state)) { m.names[t.id] = t.name; if (!m.state) for (const l of R.presenterLines(t, m.myId, m.own)) m.seen[l.id] = true; }
        rev = d.rev; m.state = d.state;
        for (const id in m.pending) if (m.pending[id].done && R.agrees(m.state, m.pending[id])) delete m.pending[id];
        seeFiles(d.state);
        if (d.state.recording) m.rolled = true;
        const cam = (d.state.cameras || []).find((c) => c.on); if (cam) m.lastCamera = cam.id;
      } else if (name === "preview") { if (view().picture !== false) { const had = picture.named(); picture.heard(d.n, d.pic); if (!had && picture.named()) draw(); } return; }   // a picture's number redraws nothing
      else if (name === "cohosts") { m.cohosts = d.cohosts || []; for (const c of m.cohosts) if (c.name) m.names[c.id] = c.name; const mine = m.cohosts.find((c) => c.id === m.myId); if (mine && mine.role && mine.role !== m.role) newRole(mine.role); }
      else if (name === "mac") m.mac = d.online !== false;
      else if (name === "question") m.heard.push({ action: d.action, id: d.id, heardAt: Date.now() });
      else if (name === "record") hear(d.record, true);
      else if (name === "title") { if (m.state && d.title) m.state = Object.assign({}, m.state, { sessionName: d.title }); }
      else if (name === "ack") {
        const p = m.pending[d.id];
        if (!p) return;
        if (d.received) { p.received = true; p.at = Date.now(); }
        else {
          // A switch holds where it was put until the Mac\u2019s snapshot says so too: the answer can get here first.
          if (d.ok && R.AHEAD[p.type] && !R.agrees(m.state, p)) p.done = Date.now(); else delete m.pending[d.id];
          if (p.out) { if (d.ok) arrived(p.out); else unsent(p.out, d.error); }
          if (!d.ok && !p.out) say(d.error || (m.own ? "Your Mac could not do that." : "The host could not do that.")); else if (d.message) say(d.message);
        }
      } else if (name === "bye") return target.kind === "pick" && d.reason === "removed" ? repick() : end(R.bye(d.reason, !m.own));
      else if (name === "fail") return d.status === 410 ? end(R.over(d.body, !m.own)) : rejoin(d.status);
      draw();
    }
    // The page changes under them; whoever is typing keeps their line, their place in it and the keyboard.
    function newRole(role) {
      const at = document.activeElement, key = at && /^(say|note)$/.test(at.getAttribute("data-key")) ? at.getAttribute("data-key") : "";
      const from = key && at.selectionStart, to = key && at.selectionEnd;
      m.role = role; ask = null;
      if (key) reveal(key === "say" ? "chat" : "feedback");
      say(role === "operator" ? "You\u2019re now an Operator." : "You\u2019re now a Moderator.");
      const box = key && [...app.querySelectorAll('[data-key="' + key + '"]')].find((x) => x.offsetParent);
      if (box) { box.focus(); box.setSelectionRange(from, to); }
    }
    // Words instead of the room: a photo with the words and one press on it, as every such page here (shell.js).
    function words(photo, w, again, mark) {
      parts.bar = null; app.className = ""; delete app.dataset.role;
      document.body.className = "control words";
      document.title = "Greenroom Rooms";
      // Somebody who came with a code or their own link has no rooms of their own here: the code box.
      const helper = guest || target.kind === "helper" || target.kind === "pick";
      window.GrLoad.ready();
      app.replaceChildren(window.RoomsShell.full(el, photo, mark && window.GrLoad.mark(true), el("h1", {}, w.title), el("p", {}, w.text),
        el("div", { class: "row" }, again && el("button", { type: "button", class: "pill white", onclick: again }, "Try again"), el("a", { class: "button pill " + (again ? "glass" : "white"), href: helper ? "/" : "/rooms/" }, helper ? "Enter another code" : "All rooms"))));
      app.querySelector("main").setAttribute("role", "status");
    }
    function end(w, more) {
      dead = !(more && more.retry);
      clearTimeout(silent); silent = 0; ask = null; notice = null;
      if (conn) conn.close(); conn = null; seat = null; media.clear();
      words(w.art || "empty-room", w, more && more.retry && (() => join(0)));
      if (w.wait) care.again(() => net.seat(target), enter, (r) => { const n = R.refusal(r.status, r.body, m.own); end(n, { retry: n.retry }); });
    }
    // The service forgot us (it restarted, or the seat was taken away): ask for the seat again, for a minute and a half.
    let rejoining = false;
    // Their own link: whether it still works is what says why they are out, so the link's page is asked again.
    let repickedAt = 0;
    function repick() {
      if (conn) conn.close();
      conn = null; seat = null; parts.bar = null; rejoining = false; m.pending = {}; m.live = false; ask = null; notice = null;
      app.className = ""; delete app.dataset.role;
      const wait = Date.now() - repickedAt < 5000 ? 5000 : 0;
      repickedAt = Date.now();
      setTimeout(() => window.RoomsPick(net, target, enter), wait);
    }
    async function rejoin(status) {
      if (rejoining || dead) return;
      if (target.kind === "pick") return repick();
      if (status === 403 && Date.now() - joinedAt < 60000) return end(R.bye("removed", !m.own));
      rejoining = true; m.live = false; m.pending = {}; if (conn) conn.close(); conn = null; draw();
      const until = Date.now() + 90000;
      let last = { status: 0 };
      for (;;) {
        const r = await net.seat(target);
        if (r.status === 200 && r.body.cohostToken) { rejoining = false; return enter(r.body); }
        last = r;
        if (Date.now() > until || (r.status !== 404 && r.status !== 409 && r.status !== 429 && r.status !== 0 && r.status < 500)) break;
        await new Promise((ok) => setTimeout(ok, 3000));
      }
      rejoining = false;
      if (last.status === 410) return end(R.over(last.body, !m.own));
      if (last.status === 401) return toSignIn();
      const why = last.status === 0 || last.status === 429 || last.status >= 500 ? { title: "Can\u2019t reach the room", text: "Check your connection.", retry: true } : R.refusal(last.status, last.body, m.own);
      end(why, { retry: why.retry });
    }

    // Everything after the last one heard. The first answer is what was written before this page came: none of it is news.
    async function records() {
      if (reading || !seat) return;
      reading = true; readAt = Date.now();
      const mine = seat;
      for (let i = 0; i < 20; i++) {
        const r = await net.records(mine, cursor);
        if (seat !== mine || r.status !== 200) break;
        for (const rec of r.body.records || []) hear(rec, told);
        const last = String(r.body.last || cursor), more = (r.body.records || []).length > 0 && last !== cursor;
        cursor = last;
        if (!more) break;
      }
      if (seat === mine) { told = true; draw(); }
      reading = false;
    }
    // Your own room: who is asking to help, from the service (the Mac's picture does not carry it). The call is held until
    // that changes. Only the owner's own page asks; the service answers nobody else.
    const doorFrom = (room, b) => ({ room, asks: b.asks || [], operatorFree: !!b.operatorFree });
    async function watchDoor() {
      const mine = seat, session = target.id;
      let room = "", seen = "";
      while (!dead && seat === mine) {
        if (!room) {
          const r = await net.look();
          const row = ((r.body && r.body.open) || []).find((o) => String(o.id) === String(session));
          room = row ? row.here : "";
          if (!room) { await sleep(5000); continue; }
        }
        const r = await net.helpers({ room, peek: true, seen });
        if (seat !== mine) return;
        const ok = r.status === 200;
        // An answer on its way has the newer list: this one may be from before it.
        if (ok && Object.values(m.pending).some((p) => p.type === "helperAnswer")) { await sleep(500); continue; }
        const was = JSON.stringify(m.door);
        m.door = ok ? doorFrom(room, r.body) : null;
        seen = ok ? r.body.seen : "";
        if (!ok) room = "";
        if (JSON.stringify(m.door) !== was) draw();
        await sleep(ok ? 2000 : 5000);
      }
    }
    function enter(a) {
      seat = a; guest = a.signedIn === false; joinedAt = Date.now(); m.myId = a.id; m.role = a.role || "operator"; m.owner = a.owner === true; m.door = null; m.state = null; m.downAt = Date.now(); picture.clear(); m.messages = {}; outbox = []; cursor = "0"; told = false; reading = false; readAt = 0;
      clearTimeout(silent); silent = 0; shell(); draw();
      if (a.notice) say(a.notice);   // as a Moderator after all, because both Operator places are taken
      conn = net.connect(seat, on);
      if (conn.look) conn.look(m.picture || "recording");
      records();
      if (m.own && m.owner) watchDoor();
    }
    const screen = (w, retry) => words(w.art || (w.view === "wait" ? "coffee-break" : "empty-chair"), w, retry, w.view === "wait");
    const toSignIn = () => location.replace("/rooms/?next=" + encodeURIComponent("/rooms/control/" + location.hash));
    const sleep = (ms) => new Promise((ok) => setTimeout(ok, ms));

    // Control this room, for a room that is open and not connected: ask the Mac, then wait for it.
    let press_ = 0;
    async function connectMac() {
      const mine = ++press_, started = Date.now() - (demo && demo.state === "noanswer" ? R.WAIT_MS : 0);
      let body = { again: true };
      screen(R.waiting(null, 0));
      for (;;) {
        const r = await net.control(target.id, body);
        if (mine !== press_) return;
        const w = R.waiting(r, Date.now() - started);
        if (w.view === "signin") return toSignIn();
        if (w.view === "ready") {
          target = { kind: "own", id: w.session };
          if (!demo) history.replaceState(null, "", "#r=" + encodeURIComponent(w.session));
          return join(R.WAIT_MS);
        }
        if (w.view === "stop") return screen(w, w.retry ? connectMac : null);
        body = r.status === 200 ? {} : body;   // a press that did not arrive is sent again
        await sleep(1500);
      }
    }

    // patience: just connected, the room may take a moment to answer.
    async function join(patience) {
      if (!target) return location.pathname === "/rooms/helper/" ? window.RoomsPick(net, null, enter) : location.replace("/rooms/");
      dead = false;
      if (target.kind === "wait") return connectMac();
      if (target.kind === "ask") return window.RoomsAsk(net, target);   // helper.js
      if (target.kind === "pick") { m.own = false; return window.RoomsPick(net, target, enter); }
      m.own = target.kind === "own";
      shell(); draw();
      const until = Date.now() + (patience || 0);
      const Si = window.GreenroomSignin;
      let r = await Si.sure(() => net.seat(target), (a) => a.status === 401);   // just signed in: the cookie may be a moment behind
      while (r.status !== 200 && r.status !== 401 && r.status !== 403 && Date.now() < until) { await sleep(1500); r = await net.seat(target); }
      if (r.status === 200 && r.body.cohostToken) return enter(r.body);
      if (r.status === 401) return toSignIn();
      const words = R.refusal(r.status, r.body, m.own);
      end(words, { retry: words.retry });
      dead = false;
    }

    // Return never stops or removes, and Escape never turns a person away: it answers only the Mac's own question.
    document.addEventListener("keydown", (ev) => { if (ask) window.RoomsDraw.trap(parts.ask, ev); if (ev.key !== "Escape" || document.querySelector('.dialog[aria-modal]')) return;
      if (ask) { ask = null; return draw(); }
      if (m.pick) { m.pick = ""; return draw(); }
      // Then it closes the panel the keyboard is in, never one that is being typed in.
      const at = document.activeElement, panel = !phone.matches && at && at.closest(".panels > .card");
      if (panel && !/^(INPUT|TEXTAREA)$/.test(at.tagName)) return shut(panel.getAttribute("data-id"));
      const q = view().ask, out = q ? R.wayOut(q.presses) : -1; if (out >= 0) press(q.presses[out]);
    });
    document.addEventListener("visibilitychange", () => { if (document.hidden) later(); draw(); if (!document.hidden) picture.again(); });
    window.addEventListener("online", () => draw());
    window.addEventListener("offline", () => draw());
    window.addEventListener("hashchange", () => location.reload());
    phone.addEventListener("change", () => draw());
    window.addEventListener("resize", () => draw());
    let frame = 0;   // somebody waiting may be scrolled in or out of People’s view
    function drawSoon() { if (!frame) frame = requestAnimationFrame(() => { frame = 0; draw(); }); }
    app.addEventListener("scroll", drawSoon, true);
    // The demo's question: stop (in the bar), share, or one in an open panel.
    if (demo && demo.sheet) setTimeout(() => { const b = Object.values(view().asks || {}).find((x) => x.type === { stop: "stopRecording", share: "shareStart", remove: "removePerson", close: "closeRoom", questions: "setQuestions", hide: "question", camera: "stopSecondCamera" }[demo.sheet]); if (b) press(b); }, 300);
    if (demo && demo.press) setTimeout(() => { const b = view().bar.find((x) => x.id === demo.press); if (b) press(b); }, 300);
    join(0);
  });
})();
