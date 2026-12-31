// The "Room link" part of /rooms/setup/. One node that outlives the page's redraws, so typing is never rebuilt under the
// hand. Every change is asked of the service first; nothing is shown as done before it says so.
"use strict";
(function () {
  const L = window.RoomsLinkRules, D = window.RoomsDraw;
  window.RoomsLink = (net, room, roomName, changed) => {
    const el = net.el, W = L.WORDS;
    const node = el("section", { class: "roomlink" });
    let base = "", names = null, answer = null, problem = "", busy = false, copied = "", timer = 0, asked = 0;

    const input = el("input", { type: "text", id: "linkname", "data-key": "link:name", maxlength: 80, autocomplete: "off", autocapitalize: "none", autocorrect: "off", spellcheck: "false", "aria-label": "Name in the link", "aria-describedby": "linkanswer", enterkeyhint: "done" });
    const prefix = el("span", { class: "linkbase" }), said = el("p", { id: "linkanswer", class: "linkanswer", role: "status" });
    const below = el("div", { class: "linkbelow" });
    const box = el("div", { class: "box" }, el("p", { class: "faint" }, W.hint), el("label", { class: "linkfield", for: "linkname" }, prefix, input), said, below);
    node.append(el("h2", {}, W.title), box);
    node.hidden = true;

    const has = () => L.mine(names, room);
    const address = (name) => L.shown(base) + name;

    async function load() {
      const a = await net.names();
      if (a.status !== 200 || !Array.isArray(a.body.names)) { if (names === null) setTimeout(load, 8000); return; }
      base = a.body.base; names = a.body.names;
      prefix.textContent = L.shown(base);
      node.hidden = false;
      if (changed) changed(has().current, base);
      if (document.activeElement !== input) { input.value = has().current || L.name(roomName()); check(0); }
      draw();
    }

    // The answer for what is typed, a moment after the typing stops. A later key makes an earlier answer worthless.
    function check(wait) {
      clearTimeout(timer);
      const mine = ++asked, name = L.name(input.value);
      answer = null; problem = "";
      draw();
      if (!name || name === has().current) return;
      timer = setTimeout(async () => {
        const a = await net.checkName(name, room);
        if (mine !== asked) return;
        if (a.status === 200) answer = a.body;
        else problem = L.failed(a.status, a.body);
        draw();
      }, wait);
    }

    async function send(press) {
      if (busy) return;
      busy = true; problem = "";
      draw();
      const a = await press();
      busy = false;
      if (a.status === 200) { answer = null; await load(); return; }
      if (a.body && a.body.error === "taken") answer = { free: false, why: "taken", offers: a.body.offers || [] };
      else problem = L.failed(a.status, a.body);
      draw();
    }
    const make = () => { const name = L.name(input.value); send(() => net.makeName(name, room, roomName())); };
    const remove = (name) => D.ask(el, L.removing(address(name)), () => send(async () => {
      const a = await net.removeName(name);
      if (a.status === 200 && name === has().current) input.value = L.name(roomName());
      return a;
    }));
    async function copy(name) {
      try { await navigator.clipboard.writeText(base + name); copied = name; }
      catch (_) { problem = base + name; }
      draw();
    }

    input.addEventListener("input", () => {
      const typed = L.typed(input.value);
      if (typed !== input.value) input.value = typed;
      copied = "";
      check(400);
    });
    input.addEventListener("keydown", (e) => { if (e.key === "Enter" && answer && answer.free) make(); });

    const button = (cls, words, press, key) => el("button", { type: "button", class: cls, "data-key": "link:" + key, disabled: busy, onclick: async (e) => { const b = e.currentTarget; b.classList.add("busy"); try { await press(); } finally { b.classList.remove("busy"); } } }, words);

    let drawn = "";
    function draw() {
      if (names === null) return;
      const { current, older } = has(), name = L.name(input.value), same = !!current && name === current;
      const words = problem ? { text: problem, tone: "bad" } : same || !name ? { text: "", tone: "" } : answer ? L.answer(answer) : { text: W.wait, tone: "" };
      if (said.textContent !== words.text) said.textContent = words.text;
      said.dataset.tone = words.text === W.wait ? "wait" : words.tone;
      const offers = !same && answer && !answer.free ? answer.offers || [] : [];
      const sig = JSON.stringify([current, older, name, same, !!(answer && answer.free), offers, busy, copied]);
      if (sig === drawn) return;
      drawn = sig;
      const key = document.activeElement && below.contains(document.activeElement) && document.activeElement.getAttribute("data-key");
      below.replaceChildren(...[
        offers.length && el("div", { class: "offers" }, offers.map((o) => button("quiet offer", o, () => { input.value = o; check(0); input.focus(); }, "offer:" + o))),
        el("div", { class: "acts" },
          !same && answer && answer.free && button("primary", current ? W.change : W.create, make, "make"),
          current && button(same ? "primary" : "quiet", copied === current ? W.copied : W.copy, () => copy(current), "copy"),
          same && button("quiet", W.remove, () => remove(current), "remove")),
        current && !same && el("p", { class: "faint" }, address(current) + " is the link now."),
        older.length && el("div", { class: "older" }, el("p", { class: "faint" }, W.older), older.map((n) => el("div", { class: "oldname" }, el("span", {}, L.shown(base), el("wbr"), n), button("quiet", "Remove", () => remove(n), "remove:" + n)))),
      ].filter(Boolean));
      if (key) { const again = below.querySelector('[data-key="' + CSS.escape(key) + '"]'); if (again) again.focus({ preventScroll: true }); }
    }

    load();
    return node;
  };
})();
