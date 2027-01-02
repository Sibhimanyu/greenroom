// Sections of the recording being made (docs/specs/lab-web.md LW9), beside Record and outside the tester's picture: Add section, the current
// one's name and time, and the menu of this recording's sections. The node is made once and only its parts change, so that a name being typed
// stays, with the focus, however often the page is drawn. What is typed goes to the server's log alone, never to a laptop.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, U = window.LabUI, R = window.LiveRules, P = window.LiveParts, el = S.el;
  const AGO_MAX = 10000;

  // o: {call(body) -> {status, body}, serverNow(), lap(laptop) -> the snapshot's laptop, laptops(), mayOperate(), changed()}
  window.LiveSections = (o) => {
    let here = null;             // the laptop on screen, as last drawn
    let edit = null;             // the name being typed: {laptop, take, since, was, adding, made: Promise<[{laptop, take, id}] | null>}
    let said = null;             // the current section last announced
    const items = [];            // the menu's, rebuilt in place: it reads them when it opens

    const nameButton = el("button", { class: "btn ghost lv-secname", type: "button", "data-k": "secname" });
    const nameText = el("span", { class: "lv-secname" });
    const time = el("span", { class: "lv-sectime" });
    const input = el("input", { class: "field lv-secin", type: "text", maxlength: "200", autocomplete: "off", spellcheck: "false", enterkeyhint: "done" });
    const add = P.btn([P.icon("plus"), el("span", null, "Add section")], "soft", "secadd", () => addNow(false), { "aria-label": "Add section", "aria-keyshortcuts": "Meta+Enter Control+Enter", title: "Add a section (⌘↩)" });
    const menu = Sh.choiceMenu({ label: "Sections of this recording", items, current: null, onPick: (it) => pick(it) });
    menu.host.classList.add("lv-secmenu");
    const menuButton = menu.host.querySelector("button");
    // The house menu says a word an item; "Remove" alone does not say which.
    menuButton.addEventListener("click", () => [...menu.host.querySelectorAll('[role="menuitem"]')].forEach((b, i) => { const it = items.filter((x) => !x.sep)[i]; if (it.aria) b.setAttribute("aria-label", it.aria); }));
    const status = el("span", { class: "sr", role: "status" });
    const node = el("div", { class: "lv-sec", role: "group", "aria-label": "Section" }, nameButton, nameText, input, time, menu.host, add, status);
    for (const part of [nameButton, nameText, input, time, menu.host, add]) part.hidden = true;

    const listOf = (l) => (l && l.sections) || [];
    const recording = (l) => !!l && l.rec.state === "on";
    const operate = (l) => !!l && o.mayOperate() && l.finishing !== "freed";
    const others = () => o.laptops().filter(recording);

    async function send(body) {
      const r = await o.call(body);
      o.changed();
      return r.status === 200 ? r : { ...r, words: U.why(r, "That didn’t work. Try again.") };
    }

    // The time is the press: it is sent at once, with how long ago that was when it has to be tried again.
    async function sendAdd(body, pressed) {
      for (let attempt = 0; ; attempt++) {
        const ago = Math.round(performance.now() - pressed);
        const r = await send({ do: "add", ...body, ago });
        if (r.status === 200) return r.body.sections;
        if ((r.status !== 0 && r.status !== 503) || attempt >= 2 || ago >= AGO_MAX) { Sh.toast(r.words, true); return null; }
        await new Promise((done) => setTimeout(done, 1000));
      }
    }

    function addNow(all) {
      const l = here;
      if (!recording(l) || !operate(l)) return;
      finish();
      const mine = { laptop: l.laptop, take: l.rec.take, since: o.serverNow(), was: "", adding: true, made: null };
      mine.made = sendAdd(all ? { all: true } : { laptop: l.laptop }, performance.now());
      open(mine, "", "Name this section");
      mine.made.then((sections) => {
        if (edit !== mine) return;
        const made = sections && sections.find((x) => x.laptop === mine.laptop);
        if (made) { input.placeholder = "Section " + made.n; input.setAttribute("aria-label", "Name of section " + made.n); }
        else if (!sections) close();
      });
    }

    function rename(section) {
      const l = here;
      if (!operate(l)) return;
      finish();
      const since = l.rec.since + section.from * 1000;
      open({ laptop: l.laptop, take: l.rec.take, since, was: section.name, adding: false, made: Promise.resolve([{ laptop: l.laptop, take: l.rec.take, id: section.id }]) }, section.name, "Section " + section.n);
      input.select();
    }

    function open(what, value, placeholder) {
      edit = what;
      input.value = value;
      input.placeholder = placeholder;
      input.setAttribute("aria-label", what.adding ? "Name of the new section" : "Name of section “" + value + "”");
      input.hidden = false;
      draw(here);
      input.focus();
    }
    function close() {
      edit = null;
      input.hidden = true;
      draw(here);
    }
    // Return, or clicking away, keeps the name. An empty one for a new section stays "Section n".
    function finish(keep = true) {
      const was = edit;
      if (!was) return;
      const name = input.value.trim();
      close();
      if (!keep || name === was.was || (was.adding && !name)) return;
      was.made.then(async (sections) => {
        if (!sections) return;
        const r = await send({ do: "rename", sections: sections.map(({ laptop, take, id }) => ({ laptop, take, id })), name });
        if (r.status !== 200) Sh.toast(r.body.code === "not_recording" ? "The recording had stopped: the name was not kept." : r.words, true);
      });
    }
    const focusBack = () => { const to = [nameButton, add].find((b) => !b.hidden); if (to) to.focus(); };
    input.addEventListener("keydown", (e) => {
      if (e.isComposing || (e.key !== "Enter" && e.key !== "Escape")) return;
      e.preventDefault(); e.stopPropagation();
      finish(e.key === "Enter");
      focusBack();
    });
    // Another window or tab in front is not clicking away: the box keeps the focus, and what is in it.
    input.addEventListener("blur", () => { if (document.activeElement !== input) finish(); });
    nameButton.addEventListener("click", () => { const cur = listOf(here).at(-1); if (cur) rename(cur); });

    function pick(it) {
      const l = here;
      if (it.value === "all") return addNow(true);
      const list = listOf(l), i = list.findIndex((x) => x.id === it.section), section = list[i];
      if (!section) return Sh.toast("That section was removed.", true);
      if (it.value === "rename") return rename(section);
      const at = { laptop: l.laptop, take: l.rec.take, id: section.id };
      U.confirm({ title: "Remove “" + section.name + "”?", words: (i ? "Its time then belongs to “" + list[i - 1].name + "”." : "Its time then belongs to no section.") + " The recording itself stays as it is.",
        yes: "Remove section", opener: menuButton, run: async () => { const r = await send({ do: "remove", sections: [at] }); return r.status === 200 ? "" : r.words; } });
    }

    const set = (n, words) => { if (n.textContent !== words) n.textContent = words; };
    // Draws for the laptop on screen. -> whether there is anything to show
    function draw(l) {
      here = l;
      if (edit) {
        const theirs = o.lap(edit.laptop);
        // Another laptop on screen, or the recording is ending: what was typed is kept now, while it can be.
        if (!l || edit.laptop !== l.laptop || !recording(theirs) || theirs.rec.take !== edit.take) { finish(); return draw(here); }
      }
      const on = recording(l), may = on && operate(l), list = on ? listOf(l) : [], cur = list.at(-1), all = may && others().length > 1;
      const shown = on && (may || !!cur);

      input.hidden = !edit;
      nameButton.hidden = !(may && cur && !edit);
      nameText.hidden = !(!may && cur);
      if (cur) {
        set(nameButton, cur.name); set(nameText, cur.name);
        nameButton.setAttribute("aria-label", "Rename section “" + cur.name + "”");
        nameButton.title = nameText.title = cur.name;
      }
      const since = edit ? edit.since : cur ? l.rec.since + cur.from * 1000 : 0;
      time.hidden = !since;
      if (since && time.dataset.since !== String(since)) { time.dataset.since = String(since); time.textContent = R.clock((o.serverNow() - since) / 1000); }
      if (!since) delete time.dataset.since;
      add.hidden = !may;

      items.length = 0;
      if (all) items.push({ value: "all", label: "Add to all recordings" });
      if (all && list.length) items.push({ sep: true });
      for (const x of list) {
        items.push({ value: "rename", section: x.id, label: x.name, hint: "From " + R.clock(x.from), aria: "Rename section “" + x.name + "”, from " + R.clock(x.from) });
        items.push({ value: "remove", section: x.id, label: "Remove", danger: true, aria: "Remove section “" + x.name + "”" });
      }
      menu.host.hidden = !(may && items.length);

      const key = l && cur ? l.laptop + " " + cur.id + " " + cur.name : "";
      if (said !== key) { if (said !== null) set(status, cur ? "Section: " + cur.name : ""); said = key; }
      node.hidden = !shown;
      return shown;
    }

    return {
      node, draw,
      add: () => addNow(false),
      stop() { edit = null; },
    };
  };
})();
