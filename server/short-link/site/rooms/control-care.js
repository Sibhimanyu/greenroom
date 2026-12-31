// What the control page looks after while it redraws: whether somebody waiting is already in view in People or has to be said
// under the head, where the keyboard goes when what held it is gone, what a screen reader is told (once), our own tip for a
// name cut short, and the phone's keyboard. It sends nothing.
"use strict";
(function (root) {
  const doc = root.document;
  const typing = () => !!doc.activeElement && doc.activeElement.matches('input[type="text"], textarea');

  root.RoomsCare = (app) => {
    const known = new Set();   // who was already asking, so only somebody new moves People
    const read = new Set();    // the chat lines already told or there before us
    let began = false, last = "";

    // The one question under the head. `v.visitors` is everyone waiting; `v.strip` what an Operator's head would say with
    // People out of sight. With People on the screen it says only the first of them whose card is not wholly in view.
    function door(parts, v) {
      if (v.strip && v.strip.kind === "ask") return v.strip;
      const list = parts.peopleBody, all = v.visitors || [];
      const open = list && !list.closest(".card").hidden;
      const fresh = all.some((x) => !known.has(x.key));
      known.clear(); for (const x of all) known.add(x.key);
      if (!open) return v.strip;
      const card = (x) => { const b = [...list.querySelectorAll("button")].find((n) => n.getAttribute("data-key") === x.key); return b && b.closest(".box"); };
      // Somebody new: bring their card in, unless a line is being typed or the list was read further down.
      if (fresh && !typing() && all.length && card(all[0]) && list.scrollTop < card(all[0]).offsetHeight) list.scrollTop = 0;
      const clip = (n) => n.getBoundingClientRect(), a = clip(list), b = clip(list.closest(".panels"));
      const top = Math.max(a.top, b.top, 0) - 1, bottom = Math.min(a.bottom, b.bottom, root.innerHeight) + 1;
      const hidden = all.find((x) => { const c = card(x); if (!c) return true; const r = clip(c); return r.top < top || r.bottom > bottom; });
      return hidden ? Object.assign({}, hidden, { more: all.length - 1 }) : null;
    }
    // "Maya wants to come in", the name on one line however long, and the rest whole.
    function title(el, s) {
      if (!s.who || s.title.indexOf(s.who) !== 0) return el("h2", {}, s.title);
      return el("h2", { class: "asks" }, el("span", { class: "nm", "data-tip": s.who, tabindex: "0" }, s.who), el("span", {}, s.title.slice(s.who.length)));
    }

    // Words are written only when they change: a status written again is read out again.
    const text = (node, words) => { if (node.textContent !== words) node.textContent = words; };

    // Where the keyboard is, before a redraw; and, after it, somewhere safe if what held it is gone: the same panel's list
    // (where Return does nothing), else People's, else that panel's switch.
    const spot = () => { const a = doc.activeElement; return a && a !== doc.body && app.contains(a) ? { a, card: a.closest(".card[data-id]"), strip: !!a.closest(".waits") } : null; };
    function land(was) {
      if (!was || (doc.activeElement && doc.activeElement !== doc.body) || doc.querySelector(".grm")) return;
      const shown = (n) => n && n.offsetParent !== null;
      const card = was.strip ? app.querySelector('.card[data-id="people"]') : was.card;
      const id = card && card.getAttribute("data-id");
      const to = shown(card) ? card.querySelector(".pbody") : [id && app.querySelector('[data-key="tab:' + id + '"]'), ...app.querySelectorAll(".dock .tab")].find(shown);
      if (!to) return;
      if (to.classList.contains("pbody")) to.tabIndex = -1;
      to.focus({ preventScroll: true });
    }

    // Said once, politely: new chat lines and new requests. A private line that shows its own toast is left to the toast.
    function say(node, words) { if (!words) return; node.textContent = words === last ? words + "\u00a0" : words; last = node.textContent; }
    function tell(node, v, lines) {
      const out = [];
      for (const x of v.visitors || []) if (!read.has("door " + x.key)) { read.add("door " + x.key); out.push(x.title); }
      const fresh = (lines || []).filter((l) => !read.has(l.id));
      for (const l of fresh) read.add(l.id);
      const theirs = began ? fresh.filter((l) => !l.mine && !l.zoom) : [];
      if (theirs.length > 2) out.push(theirs.length + " new messages");
      else for (const l of theirs) out.push(l.name + ": " + l.text);
      if (lines) began = true;
      say(node, out.join(". "));
    }

    // While somebody types on a phone, the page is as tall as what the keyboard leaves (shared/composer.js).
    root.GrComposer.phone();

    // Our own tip: the whole of a name that was cut, under the pointer, the finger or the keyboard.
    let tip = null;
    const drop = () => { if (tip) tip.remove(); tip = null; };
    const raise = (ev) => {
      const x = ev.target.closest && ev.target.closest("[data-tip]");
      drop();
      if (!x) return;
      const part = x.querySelector(".name") || x.querySelector("span") || x;
      if (part.scrollWidth <= part.clientWidth + 1 && part.scrollHeight <= part.clientHeight + 1) return;
      tip = doc.createElement("div"); tip.className = "tip"; tip.setAttribute("role", "tooltip"); tip.dir = "auto"; tip.textContent = x.getAttribute("data-tip");
      doc.body.append(tip);
      const r = x.getBoundingClientRect(), t = tip.getBoundingClientRect();
      tip.style.left = Math.max(8, Math.min(r.left, root.innerWidth - t.width - 8)) + "px";
      tip.style.top = (r.top - t.height - 6 >= 8 ? r.top - t.height - 6 : r.bottom + 6) + "px";
    };
    doc.addEventListener("pointerover", raise);
    doc.addEventListener("focusin", raise);
    doc.addEventListener("focusout", drop);
    doc.addEventListener("keydown", (ev) => { if (ev.key === "Escape") drop(); });
    doc.addEventListener("scroll", drop, true);

    // A chat read to its end stays at its end when its panel changes height (the head said something, a panel opened).
    app.addEventListener("scroll", (ev) => { const x = ev.target; if (x.closest('.card[data-id="chat"]') && x.matches(".pbody")) x.atEnd = x.scrollHeight - x.scrollTop - x.clientHeight < 24; }, true);
    function keepEnd(list) {
      if (!list || !list.clientHeight || list.tall === list.clientHeight) return;
      list.tall = list.clientHeight;
      if (list.atEnd !== false) list.scrollTop = list.scrollHeight;
    }

    // The head taking or giving back room never leaves what has the keys out of sight.
    const inView = () => { const a = doc.activeElement; if (a && a.closest(".pbody") && a.matches(":focus-visible")) a.scrollIntoView({ block: "nearest", inline: "nearest" }); };

    // A full room is asked again, quietly, while its words are on the page (10 s, as a one-person link does).
    let next = 0;
    function again(seat, enter, other) {
      const page = app.querySelector("main");
      if (page) page.setAttribute("data-again", "");
      clearTimeout(next);
      next = setTimeout(async () => {
        if (!app.querySelector("main[data-again]")) return;   // in by Try again, or gone
        const r = await seat();
        if (!app.querySelector("main[data-again]")) return;
        if (r.status === 200 && r.body.cohostToken) return enter(r.body);
        if ((r.status === 409 && r.body.state === "full") || r.status === 0 || r.status === 429 || r.status >= 500) return again(seat, enter, other);
        other(r);
      }, 10000);
    }

    // A phone in a room keeps its screen on while the page is seen, where the browser can.
    const touch = root.matchMedia("(pointer: coarse)");
    let lock = null, asking = false;
    async function awake() {
      const want = !doc.hidden && !!app.dataset.role && touch.matches, can = root.navigator.wakeLock;
      if (!want && lock) { const held = lock; lock = null; return held.release().catch(() => {}); }
      if (!want || lock || asking || !can) return;
      asking = true;
      try { lock = await can.request("screen"); lock.addEventListener("release", () => { lock = null; }); } catch (_) {}   // refused (low battery): asked again later
      asking = false;
    }
    setInterval(awake, 1000);
    doc.addEventListener("visibilitychange", awake);

    return { door, title, text, spot, land, tell, say, keepEnd, inView, again };
  };
})(window);
