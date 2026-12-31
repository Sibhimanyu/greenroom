// What the control page draws from rules-view.js: the icons, the dock's panel switches, and each panel's page (its list and what
// stays at its foot). It sends nothing itself; control.js hands it the presses.
"use strict";
(function (root) {
  const ICONS = {
    leave: '<path d="M10 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h4M10 12h10M16 8l4 4-4 4"/>', close: '<path d="M6 6l12 12M18 6L6 18"/>',
    controls: '<path d="M4 8h9M19 8h1M4 16h1M11 16h9"/><circle cx="16" cy="8" r="2.6"/><circle cx="8" cy="16" r="2.6"/>',
    chat: '<path d="M4 6a2 2 0 0 1 2-2h12a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H9l-5 4z"/>', people: '<circle cx="12" cy="8" r="3.5"/><path d="M5 20a7 7 0 0 1 14 0"/>',
    questions: '<path d="M5 5h14v11H10l-5 4z"/><path d="M10 9.5a2 2 0 1 1 2 2v1"/>', feedback: '<path d="M5 4h14v16H5z"/><path d="M8.5 9h7M8.5 13h7"/>',
    mic: '<rect x="9" y="4" width="6" height="10" rx="3"/><path d="M6 11a6 6 0 0 0 12 0M12 17v3"/>', camera: '<rect x="3" y="7" width="12" height="10" rx="2.5"/><path d="M15 11l6-3v8l-6-3"/>',
    share: '<rect x="3" y="5" width="18" height="12" rx="2"/><path d="M12 14V8M9 11l3-3 3 3M9 20h6"/>',
    record: '<circle cx="12" cy="12" r="6" fill="currentColor"/>', stop: '<rect x="7" y="7" width="10" height="10" rx="2" fill="currentColor"/>',
    recording: '<rect x="3" y="5" width="18" height="14" rx="2.5"/><rect x="5.5" y="7.5" width="8" height="9" rx="1"/><rect x="15" y="12" width="3.5" height="4.5" rx="1"/>',
    displays: '<rect x="3" y="4" width="18" height="12" rx="2"/><path d="M9 20h6M12 16v4"/>', pause: '<path d="M9 6v12M15 6v12"/>', arrow: '<path d="M7 14l5-5 5 5"/>',
    clip: '<path d="M19 11l-7.5 7.5a4.5 4.5 0 0 1-6.4-6.4l8-8a3 3 0 0 1 4.300 4.300l-8 8a1.500 1.500 0 0 1-2.100-2.100L14.500 7"/>',
    lock: '<rect x="6" y="11" width="12" height="9" rx="2"/><path d="M9 11V8a3 3 0 0 1 6 0v3"/>',
  };
  const SVG = "http://www.w3.org/2000/svg";
  function icon(name) {
    const s = document.createElementNS(SVG, "svg");
    s.setAttribute("viewBox", "0 0 24 24"); s.setAttribute("class", "ic"); s.setAttribute("aria-hidden", "true"); s.innerHTML = ICONS[name] || "";
    return s;
  }

  // A layout\u2019s tiles come from the Mac. These are for an older Mac, which sends none: its ready-made ones, and one full tile.
  const person = (x, y, w, h) => ({ x, y, w, h, k: "person" });
  const FULL = [person(0.03, 0.06, 0.94, 0.88)];
  const OLDER = {
    screenOnly: [{ x: 0.03, y: 0.06, w: 0.94, h: 0.88, k: "screen" }],
    screenAndSpeaker: [{ x: 0.03, y: 0.08, w: 0.65, h: 0.84, k: "screen" }, person(0.71, 0.31, 0.26, 0.38)],
    sideBySide: [person(0.03, 0.14, 0.46, 0.72), person(0.51, 0.14, 0.46, 0.72)],
    everyone: [person(0.03, 0.06, 0.46, 0.43), person(0.51, 0.06, 0.46, 0.43), person(0.03, 0.51, 0.46, 0.43), person(0.51, 0.51, 0.46, 0.43)],
    activeSpeaker: [person(0.03, 0.08, 0.7, 0.84), person(0.76, 0.08, 0.21, 0.26), person(0.76, 0.37, 0.21, 0.26), person(0.76, 0.66, 0.21, 0.26)],
  };
  const drawn = (tiles, id) => root.RoomsDraw.tiles(tiles && tiles.some((t) => t.k !== "auto") ? tiles : OLDER[id] || FULL);

  // ctx: {el, feedback, asking, press, choose, openTalk, pick, draft, setDraft, sendChat}
  root.RoomsCard = (ctx) => {
    const el = ctx.el;
    const action = (p, cls) => el("button", { type: "button", class: (cls || "pill") + (p.busy ? " busy" : "") + (p.chosen ? " chosen" : "") + (p.danger ? " bad" : ""), "data-key": p.key, disabled: !!p.disabled, "aria-busy": p.busy ? "true" : null,
      "aria-haspopup": p.menu ? "menu" : null, onclick: (ev) => (p.menu ? choices(p, ev.currentTarget) : p.talk ? ctx.openTalk(p.talk) : ctx.press(p)) }, p.label);
    // The presses of a question drawn where it stands: the colour from what each does.
    const answers = (presses) => el("div", { class: "acts" }, presses.map((x) => action(x, "pill " + root.RoomsRules.cls(x.kind))));

    // The dock's switches, one a panel: pressed while it is open. A count sits on the icon only while it is closed.
    const tabs = (list) => list.map((t) => el("button", { type: "button", class: "tab", "data-key": "tab:" + t.id, "aria-pressed": String(t.pressed), onclick: () => ctx.choose(t.id) },
      icon(t.id), el("span", {}, t.label), t.count > 0 && !t.pressed && el("em", { "aria-label": t.count + " new" }, t.count),
      t.hands > 0 && el("b", { class: "hands", "aria-label": t.hands === 1 ? "1 hand up" : t.hands + " hands up" }, "\u270B " + t.hands)));

    const flip = (p) => el("button", { type: "button", role: "switch", class: "row switch" + (p.part ? " part" : "") + (p.busy ? " busy" : ""), "aria-checked": String(!!p.chosen), "data-key": p.key, disabled: !!p.disabled, "aria-busy": p.busy ? "true" : null, onclick: () => ctx.press(p) },
      el("span", {}, p.label), el("i", { class: "sw", "aria-hidden": "true" }));
    // "Which reactions", under its switch: what is chosen now; opened, one round button an emoji, "+" for more, and "Everything".
    const which = (p) => {
      const at = "shown:" + p.place, dot = (x) => el("button", { type: "button", class: "dot-emoji", "data-key": x.press.key, "aria-pressed": String(x.on), "aria-label": x.say, disabled: !!x.press.disabled, onclick: () => ctx.press(x.press) },
        x.emoji, x.on && el("i", { class: "tick", "aria-hidden": "true" }, "\u2713"), x.count > 0 && el("em", { "aria-hidden": "true" }, x.count));
      return [el("button", { type: "button", class: "row pick", "data-key": at, "aria-expanded": String(p.open), onclick: () => ctx.pick(p.open ? "" : at) }, el("span", {}, "Which reactions"), el("em", {}, el("b", {}, p.now), " \u203A")),
        p.open && el("div", { class: "which", role: "group", "aria-label": "Which reactions show" },
          p.dots.length > 0 && el("div", { class: "dots" }, p.dots.map(dot),
            p.more.length > 0 && el("button", { type: "button", class: "dot-emoji add", "data-key": "add:" + p.place, "aria-label": "Add a reaction", "aria-expanded": String(p.adding), onclick: () => ctx.pick(p.adding ? at : "shown+:" + p.place) }, p.adding ? "\u2212" : "+")),
          p.adding && el("div", { class: "dots grid", role: "group", "aria-label": "Add a reaction" }, p.more.map(dot)),
          p.none && el("p", { class: "faint" }, p.none),
          flip(p.all))];
    };
    const switches = (rows) => el("div", { class: "rows" }, rows.map((x) => (x.which ? which(x) : flip(x))));
    // One choice as a card: its drawing, its name, and a tick on the chosen one.
    const tile = (x) => {
      const b = action(x, "layout");
      b.setAttribute("aria-pressed", String(!!x.chosen));
      // A display's choice is drawn as it is: Nothing is an empty screen.
      // A long name takes three lines at most, and is whole in our tip.
      b.setAttribute("data-tip", x.label);
      b.replaceChildren(x.args.choice === undefined ? drawn(x.tiles, x.id) : root.RoomsDraw.tiles(x.tiles), el("span", { class: "name" }, x.label));
      if (x.chosen) b.append(el("i", { class: "tick", "aria-hidden": "true" }, "\u2713"));
      return b;
    };
    const tiles = (rows) => el("div", { class: "layouts" }, rows.map(tile));
    function recording(p) {
      const main = p.cards.filter((c) => c.group !== "more"), more = p.cards.filter((c) => c.group === "more");
      return { body: [tiles(main), more.length > 0 && [el("h3", { class: "sub" }, "One person"), tiles(more)], p.rows.length > 0 && switches(p.rows)] };
    }

    // One card a screen: what is on it, drawn, who sees it, and its choices once opened. A screen just plugged in is open.
    const display = (d) => el("section", { class: "disp" + (d.fresh ? " fresh" : ""), "data-display": d.id },
      el("h3", {}, d.title),
      el("div", { class: "now" }, root.RoomsDraw.tiles(d.tiles), el("div", { class: "says" }, d.what && el("b", {}, d.what), d.who && el("span", { class: "faint" }, d.who),
        !d.fresh && d.choices.length > 0 && el("button", { type: "button", class: "pill change", "data-key": "display:" + d.id, "aria-expanded": String(d.open), onclick: () => ctx.pick(d.open ? "" : "display:" + d.id) }, d.open ? "Done" : "Change"))),
      d.open && [["audience", "Everyone sees this"], ["mine", "Only the host sees it"], ["nothing", ""]].map(([kind, head]) => {
        const rows = d.choices.filter((c) => c.group === kind);
        return rows.length > 0 && [head && el("h4", { class: "sub" }, head), tiles(rows)];
      }));
    const displays = (p) => ({ body: [p.displays.map(display), p.head && el("h3", { class: "sub" }, p.head), p.rows.length > 0 && switches(p.rows)] });

    function controls(p) {
      const out = [p.empty && el("p", { class: "said" }, p.empty)];
      let devices = false;
      for (const g of p.groups) {
        if (g.displays) { out.push(el("h3", { class: "sub" }, g.head), ...g.displays.map(display)); continue; }
        if (g.pick) {
          if (!devices) out.push(el("h3", { class: "sub" }, "Devices"));
          devices = true;
          out.push(el("button", { type: "button", class: "row pick", "data-key": "pick:" + g.pick, "aria-expanded": String(g.open), onclick: () => ctx.pick(g.open ? "" : g.pick) }, el("span", {}, g.head), el("em", {}, el("b", {}, g.now), " \u203A")),
            g.open && el("div", { class: "choices", role: "group", "aria-label": g.head }, g.rows.map((x) => action(x, "row choice"))));
          continue;
        }
        if (g.head) out.push(el("h3", { class: "sub" }, g.head));
        if (g.layouts) out.push(tiles(g.rows));
        else out.push(el("div", { class: "rows" }, g.rows.map((x) => (x.which ? which(x) : x.toggle ? flip(x) : action(x, "row act")))));
      }
      return { body: out };
    }

    function people(p) {
      const person = (x) => el("div", { class: "person" + (x.presses.length ? " acting" : "") },
        el("span", { class: "who" }, el("b", {}, x.name),
          (x.hand > 0 || x.reaction) && el("span", { class: "marks" }, x.hand > 0 && el("span", { class: "hand", role: "img", "aria-label": "Hand raised, number " + x.hand }, "\u270B " + x.hand),
            x.reaction && el("span", { class: "reaction", role: "img", "aria-label": x.name + " reacted " + x.reaction }, x.reaction)),
          x.line && el("span", { class: "faint" }, x.line)), x.presses.length > 0 && el("span", { class: "acts" }, x.presses.map((y) => action(y, "text"))));
      const knock = (title, sub, presses, cls) => el("div", { class: "box knock" + (cls || "") }, el("p", {}, title), sub && el("p", { class: "faint" }, sub), answers(presses));
      return { body: [
        p.wanting.map((d) => knock([el("b", {}, d.name), " ", d.line], d.email, d.presses, " wanting")),
        p.knock && knock([el("b", {}, p.knock.label), " ", p.knock.line], "", p.knock.presses),
        p.door.map((d) => knock([el("b", {}, d.name), " ", d.line], "", d.presses)),
        p.doorAll.length > 0 && el("div", { class: "acts" }, p.doorAll.map((x) => action(x))),
        p.note && el("p", { class: "faint" }, p.note),
        p.people.map(person),
        (p.team.length > 0 || p.laptops.length > 0) && el("h3", { class: "sub" }, "Team"),
        p.laptops.map((l) => el("div", { class: "box" }, el("p", {}, el("b", {}, l.name)), el("p", { class: "faint" }, l.line), el("div", { class: "acts" }, l.presses.map((x) => action(x))))),
        p.team.map(person),
        p.empty && el("p", { class: "said" }, p.empty),
        p.muteAll && action(p.muteAll, "pill wide"),
        p.security.map((x) => action(x, "pill wide")),
      ] };
    }

    // Everyone, then each private conversation, then "Message someone": our own menu of everybody here.
    function chips(p) {
      const find = () => document.querySelector('#app [data-key="pick"]');
      const pick = el("button", { type: "button", class: "add", "data-key": "pick", "aria-label": "Message someone", "aria-haspopup": "menu", onclick: (ev) => root.GrMenu.open({
        anchor: ev.currentTarget, again: find, label: "Message someone", onPick: (id) => ctx.openTalk(id),
        items: p.menu.map((w) => (w.head ? w : { id: w.id, name: w.name, line: w.id === "host" && w.name === "Host" ? "" : w.role })),
      }) }, el("i", { "aria-hidden": "true" }, "+"), p.chips.length < 2 && el("span", {}, "Message someone"));
      return el("div", { class: "chips", role: "group", "aria-label": "Conversations" },
        p.chips.map((c) => el("button", { type: "button", class: "chip", "aria-pressed": String(c.id === p.talk), "data-key": "talk:" + c.id, "data-tip": c.label, onclick: () => ctx.openTalk(c.id) }, el("span", {}, c.label), c.count > 0 && el("em", {}, c.count))),
        p.menu.length > 0 && pick);
    }
    function chat(p) {
      const input = !p.none && el("textarea", { maxlength: p.presenter ? "2000" : p.talk ? "1000" : "500", placeholder: p.place, "aria-label": p.place, "data-key": "say", "data-talk": p.talk });
      const send = input && el("button", { type: "button", "data-key": "sendsay" });
      if (input) {
        input.value = ctx.draft(p.talk); input.disabled = !p.canWrite;
        root.GrComposer.make({ field: input, send, submit: () => ctx.sendChat(), typed: (text) => ctx.setDraft(p.talk, text), has: () => ctx.media.chosen(p.talk) });
      }
      // Who reads it, plain above the box.
      const chosen = p.chips.find((c) => c.id === p.talk);
      const to = input && el("p", { class: "to" + (p.talk ? " secret" : "") }, p.talk && icon("lock"), el("span", {}, !p.talk ? "To everyone" : "Only you and " + (chosen ? (p.talk === "host" && chosen.label === "Host" ? "the host" : chosen.label) : "this person") + " see this"));
      const unsent = ctx.outbox(p.talk).map((o) => el("div", { class: "line mine", "data-id": o.id }, el("p", { class: "faint who" }, "You"), el("p", {}, o.text),
        o.failed ? el("p", { class: "faint unsent" }, "Not sent" + (o.why ? ". " + o.why : "") + " ", el("button", { type: "button", class: "text", "data-key": "again:" + o.id, onclick: () => ctx.again(o.id) }, "Try again")) : el("p", { class: "faint" }, "Sending\u2026")));
      return {
        top: p.chips.length > 0 && chips(p),
        body: [p.note && el("p", { class: "sub" }, p.note), p.empty && el("p", { class: "said" }, p.private ? "Nothing written yet." : p.empty),
          el("div", { class: "chatlines", "data-last": p.rows.length ? p.rows[p.rows.length - 1].id : "" }, p.rows.map((l) => el("div", { class: "line" + (l.mine ? " mine" : "") }, el("p", { class: "faint who", "data-tip": l.name }, l.name), ctx.media.line(l), l.text && el("p", {}, l.text), l.zoom && el("p", { class: "faint sent" }, "Sent in Zoom"))), ctx.media.pending(p.talk), unsent)],
        foot: input && [to, ctx.media.foot(p, el("div", { class: "noterow say grc-row" + (p.talk ? " secret" : "") }, input, send), input)],
      };
    }

    // What is on screen first and alone on its deep ground; then what waits, each with Hide, Answered and Show.
    function questions(p) {
      // The three presses weigh the same: nothing says which to take.
      const row = (q) => el("div", { class: "q" + (q.on ? " onair" : "") },
        el("div", { class: "words" }, q.on && el("span", { class: "faint" }, "On screen now"), el("p", {}, q.text), el("span", { class: "faint" }, q.by)),
        el("div", { class: "acts" }, q.presses.slice().reverse().map((x) => action(x, q.on || x.args.action === "show" ? "pill" : "text"))));
      const on = p.rows.filter((q) => q.on), waiting = p.rows.filter((q) => !q.on);
      return { body: [p.flip && flip(p.flip), p.join && action(p.join, "pill wide"), p.joinBy && el("p", { class: "faint" }, p.joinBy), p.empty && el("p", { class: "said" }, p.empty), p.turnOn && action(p.turnOn, "pill deep wide"), on.map(row), waiting.length > 0 && el("h3", { class: "sub" }, "Waiting, " + waiting.length), waiting.map(row)], foot: ctx.asking.foot(p) };
    }

    const PAGES = { controls, recording, displays, people, chat, questions, feedback: (p) => ctx.feedback.body(p) };
    // One of the room\u2019s own buttons, with its arrow where there is a choice about that thing: our menu.
    const find = (key) => document.querySelector('#app [data-key="' + key + '"]');
    function choices(b, anchor) {
      const rows = b.menu.items;
      root.GrMenu.open({ anchor, again: () => find(anchor.getAttribute("data-key")), label: b.menu.title, items: rows, onPick: (id) => { const x = rows.find((r) => r.id === id); if (x) ctx.press(x.press); } });
    }
    function tool(b) {
      if (b.status) return el("p", { class: "status t-" + b.id, role: "status" }, b.label);
      const main = el("button", {
        type: "button", class: "tool t-" + b.id + (b.tone ? " " + b.tone : "") + (b.busy ? " busy" : ""), "data-key": b.id, disabled: !!b.disabled,
        "aria-pressed": b.pressed ? "true" : null, "aria-busy": b.busy ? "true" : null, "aria-haspopup": b.choose ? "menu" : null, title: b.hint || null,
        onclick: (ev) => (b.choose ? b.menu && choices(b, ev.currentTarget) : ctx.press(b)),
      }, icon(b.tone === "stop" ? "stop" : b.tone === "record" ? "record" : b.id), el("span", {}, b.label));
      if (!b.menu || b.choose) return main;
      const arrow = el("button", { type: "button", class: "arrow" + (b.tone === "record" || b.tone === "stop" ? " " + b.tone : ""), "data-key": "arrow:" + b.id, "aria-label": b.menu.title + " choices", "aria-haspopup": "menu", disabled: !!b.disabled && b.tone !== "stop",
        onclick: (ev) => choices(b, ev.currentTarget) }, icon("arrow"));
      return el("span", { class: "split" }, main, arrow);
    }

    // The page of a panel: {top, body, foot}.
    const page = (p) => PAGES[p.id](p);
    return { icon, tabs, page, action, answers, tool };
  };
  root.RoomsCard.icon = icon;

  // The questions page\u2019s emoji, grouped with a count. One node a kind, so a number counts up where it is; only a kind that
  // is new pops in (and with Reduce Motion only fades). Nothing runs while nothing is up.
  root.RoomsCard.crowd = (el, where) => {
    const node = el("div", { class: "crowd " + where }), shown = new Map();
    const still = () => root.matchMedia("(prefers-reduced-motion: reduce)").matches;
    const move = (e, frames, ms) => (e.animate ? e.animate(still() ? frames.map((f) => ({ opacity: f.opacity })) : frames, { duration: ms, easing: "cubic-bezier(.34, 1.4, .64, 1)", fill: "both" }) : null);
    function set(list) {
      for (const [emoji, e] of shown) {
        if ((list || []).some((g) => g.emoji === emoji)) continue;
        shown.delete(emoji);
        const gone = move(e, [{ opacity: 1 }, { opacity: 0 }], 300);
        if (gone) gone.onfinish = () => e.remove(); else e.remove();
      }
      for (const g of list || []) {
        let e = shown.get(g.emoji);
        if (!e) {
          e = el("span", { role: "img" });
          shown.set(g.emoji, e); node.append(e);
          move(e, [{ opacity: 0, transform: "translateY(10px) scale(.6)" }, { opacity: 1, transform: "none" }], 250);
        }
        if (e.textContent !== g.text) { e.textContent = g.text; e.setAttribute("aria-label", g.spoken); }
      }
    }
    return { node, set };
  };
})(window);
