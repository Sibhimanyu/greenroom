// What the setup page draws: the two big pictures, the strips of layouts, the backgrounds. Each is a picture of its result.
"use strict";
(function (root) {
  root.RoomsSetupView = (el, S) => {
    const C = root.RoomsCards, R = root.RoomsRules;
    const at = (p) => "left:" + p.x * 100 + "%;top:" + p.y * 100 + "%;width:" + p.w * 100 + "%;height:" + p.h * 100 + "%";
    const FACES = ["home-recording", "raised-hand", "small-meeting", "speaker", "microphone"];
    const WHOLE = { x: 0.025, y: 0.045, w: 0.95, h: 0.91 }, CORNER = { x: 0.64, y: 0.47, w: 0.32, h: 0.45 };

    const slide = (rect, title) => el("div", { class: "slide", style: at(rect) }, el("b", {}, title), el("u", {}), el("u", {}), el("u", {}));
    const face = (rect, i, round) => el("div", { class: "face" + (round ? " round" : ""), style: at(rect) }, el("img", { src: R.picture(FACES[i % FACES.length]), alt: "", loading: "lazy", width: 1200, height: 671 }));
    const lines = (rect, words) => el("div", { class: "chat", style: at(rect) }, words.map((w) => el("span", {}, w)));

    // The big picture for one choice. "room", "recording", "audience", "auto" and "my view": the screen with you in a corner.
    function scene(choice, title, off) {
      const value = choice ? String(choice.value) : "", box = el("div", { class: "scr" + (off ? " off" : ""), "aria-hidden": "true" });
      const parts = (choice && choice.parts) || [];
      if (!choice || /^(room|recording|audience|auto|__mine)$/.test(value)) box.append(slide(WHOLE, title), face(CORNER, 0));
      else {
        let n = 0;
        for (const p of parts) {
          if (p.kind === "screen" || p.screen) box.append(slide(p, title));
          else if (/chat/.test(value)) box.append(lines(p, ["I loved the ending", "Page 62?", "Can we read that again?"]));
          else if (/questions/.test(value)) box.append(lines(p, ["Will this be shared?", "Can you go back one?"]));
          else if (/picture/.test(value)) box.append(face(p, 2));
          else box.append(face(p, n++, p.round));
        }
      }
      if (off) box.append(el("b", { class: "offmark" }, "Off"));
      return box;
    }

    // The small picture: blocks of colour where the parts are.
    function mini(choice) {
      const value = String(choice.value), box = el("span", { class: "m", "aria-hidden": "true" });
      if (value === "auto") { box.append(S.icon("auto")); return box; }
      if (value === "__mine" || value === "room") { box.append(S.icon("person")); return box; }
      const blocks = el("span", { class: "blocks" });
      let n = 0;
      for (const p of choice.parts || []) {
        const screen = p.kind === "screen" || p.screen;
        const tone = screen ? "d" : /chat/.test(value) ? "g" : ["h", "g", "s"][n++ % 3];
        blocks.append(el("i", { class: tone, style: at(p) }));
      }
      if (!(choice.parts || []).length || value === "recording" || value === "audience") blocks.replaceChildren(el("i", { class: "d", style: at({ x: 0, y: 0, w: 1, h: 1 }) }));
      box.append(blocks);
      return box;
    }

    // Four layouts and More; More opens the rest in place. A radio each, so arrows work.
    function strip({ name, choices, field, chosen, open, pick, more, key }) {
      const { shown, rest } = C.strip(choices, field, chosen);
      const tile = (c) => {
        const input = el("input", { type: "radio", name, value: String(c.value), "data-key": key(c.value) });
        input.checked = C.same(c.value, chosen);
        input.addEventListener("change", () => pick(c.value));
        return el("label", { class: "tile" }, input, mini(c), el("span", { class: "words" }, c.title, c.own && el("small", {}, "Yours")));
      };
      return el("div", { class: "strip" }, shown.map(tile), open && rest.map(tile),
        rest.length > 0 && el("button", { type: "button", class: "tile", "data-key": "more:" + field, "aria-expanded": String(open), onclick: more },
          el("span", { class: "m", "aria-hidden": "true" }, S.icon("plus")), el("span", { class: "words" }, open ? "Less" : "More")));
    }

    // Backgrounds are picked by looking. One this page does not know stays chosen and is said.
    function backgrounds(row, fields, pick) {
      const now = C.value(row, fields), all = now !== undefined && !C.chosen(row, fields) ? C.choices(row, fields).concat({ value: now, title: "Another one" }) : C.choices(row, fields);
      const picture = (value, cls) => {
        if (C.background(value)) return el("img", { class: cls, src: C.background(value), alt: "", loading: "lazy", width: 480, height: 270 });
        if (value === "blur") return el("span", { class: cls + " blurred" }, el("img", { src: R.picture("bg-meeting"), alt: "", loading: "lazy", width: 480, height: 270 }));
        return el("span", { class: cls + " plain", "data-look": String(value), "aria-hidden": "true" }, S.icon("person"));
      };
      const tiles = all.map((c) => {
        const input = el("input", { type: "radio", name: row.field, value: String(c.value), "data-key": row.field + ":" + c.value });
        input.checked = C.same(c.value, now);
        input.addEventListener("change", () => pick(C.choose(row, c.value)));
        return el("label", { class: "bg" }, input, picture(c.value, "pic"), el("span", { class: "words" }, c.title));
      });
      return el("section", { class: "look", "aria-label": row.title }, el("div", {}, el("h2", {}, "Your background"), el("p", {}, "Everyone sees this behind you."),
        el("div", { class: "big" }, picture(now === undefined ? "none" : now, "shown"))), el("div", { class: "bgs" }, tiles));
    }

    // The room\u2019s picture: the ten to look at. `own`: the Mac shows one of its own, which never leaves it.
    function pictures(now, own, pick) {
      const tiles = R.PHOTOS.map((p) => {
        const input = el("input", { type: "radio", name: "picture", value: p, "data-key": "picture:" + p });
        input.checked = !own && p === now;
        input.addEventListener("change", () => pick(p));
        return el("label", { class: "bg" }, input, el("img", { class: "pic", src: R.picture(p), alt: "", loading: "lazy", width: 1200, height: 671 }), el("span", { class: "words" }, R.photoName(p)));
      });
      return el("section", { class: "look pictures", "aria-label": "Picture" }, el("div", {}, el("h2", {}, "Picture"),
        el("p", {}, own ? "Your Mac shows your own picture. Pick one here to use it instead." : "What this room shows in your rooms.")), el("div", { class: "bgs" }, tiles));
    }

    return { scene, strip, backgrounds, pictures };
  };
})(window);
