// The people picker's email box (docs/specs/people-picker.md P13 to P20): type a name or an address, pick someone from the drop-down.
// (Never a login look: type search, autocomplete off, role combobox, a name with no mail/user/login word, no "email" in the placeholder or label, the 1Password/LastPass/Bitwarden ignore flags.)
//   const f = GreenroomPeopleField.create({ id, label, placeholder, multi, value, orgHref });
//   f.root   the element to put in the page     f.input   the text box     f.value()  "a@x.org, b@y.org" (chips, then the text left in the box)
//   f.clear()   f.focus()   f.setValue(text)   f.chips() [{email, name}]   o.onChange() runs when the chips or the typed text change
// Several-email boxes (multi) turn each pick into a chip; one-email boxes put the address in the box. Suggestions come from
// /api/directory/search through GreenroomSignin.api (the cookie, or the demo's pretend server). Builds elements only, never HTML from text.
// The pure rules (rows, keys, chips) are in people-field-rules.js.
"use strict";
(function () {
  const S = window.GreenroomSignin, P = window.PeopleFieldRules, el = S.el;
  let seq = 0;

  // P22: the box is NOT an <input>. Safari lays its own Contacts list over any form field it takes for a name or an email, whatever autocomplete says, and
  // it only ever does that to form fields. So this is an editable line that answers to the few things an input does: value, select(), focus(), Enter submits.
  function textBox(attrs) {
    const b = el("div", Object.assign({ contenteditable: "plaintext-only", tabindex: "0", spellcheck: "false", autocapitalize: "off", autocorrect: "off", inputmode: "email", enterkeyhint: "done" }, attrs));
    if (b.contentEditable !== "plaintext-only") b.setAttribute("contenteditable", "true");   // an older browser: the paste handler below keeps it plain
    const caret = (all) => { const g = window.getSelection(), n = document.createRange(); n.selectNodeContents(b); if (!all) n.collapse(false); g.removeAllRanges(); g.addRange(n); };
    Object.defineProperty(b, "value", {
      get: () => b.textContent.replace(/[\u00a0\r\n]/g, " "),
      set: (t) => { b.textContent = t || ""; if (document.activeElement === b) caret(false); },
    });
    b.select = () => caret(true);
    b.addEventListener("input", () => { if (!b.textContent) b.replaceChildren(); });   // a leftover <br> would hide the placeholder
    b.addEventListener("beforeinput", (e) => { if (e.inputType === "insertParagraph" || e.inputType === "insertLineBreak") e.preventDefault(); });
    b.addEventListener("paste", (e) => {
      const t = e.clipboardData && e.clipboardData.getData("text/plain");
      if (!t) return;
      e.preventDefault(); document.execCommand("insertText", false, t.replace(/\s+/g, " "));
    });
    b.addEventListener("drop", (e) => e.preventDefault());
    return b;
  }
  // <label for> does not reach an element that is not a form field.
  document.addEventListener("click", (e) => {
    const l = e.target.closest && e.target.closest("label[for]"), b = l && document.getElementById(l.getAttribute("for"));
    if (b && b.classList.contains("pf-input")) b.focus();
  });

  function create(o) {
    o = o || {};
    const uid = "pf" + (++seq);
    const multi = !!o.multi;
    const chips = [];            // [{email, name}]
    let people = [], org = "ok", rows = [], active = -1, open = false, focused = false, timer = 0, ask = 0, fetchedFor = null;

    const input = textBox({ class: multi ? "pf-input" : "field pf-input", id: o.id || null, role: "combobox", "aria-autocomplete": "list", "aria-haspopup": "listbox", "aria-expanded": "false", "aria-controls": uid + "-list", "aria-label": P.plainText(o.label, "Person"), "data-ph": P.plainText(o.placeholder || P.PLACEHOLDER, P.PLACEHOLDER) });
    const list = el("ul", { class: "pf-list", id: uid + "-list", role: "listbox", "aria-label": "People", hidden: true });
    const box = multi ? el("div", { class: "pf-box" }, input) : input;
    const root = el("div", { class: "pf" + (multi ? " multi" : "") }, box, list);
    if (o.value) input.value = o.value;

    const rowId = (i) => uid + "-r" + i;
    const textNow = () => input.value;

    function drawChips() {
      for (const c of box.querySelectorAll(".pf-chip")) c.remove();
      for (const c of chips) {
        const x = el("button", { class: "pf-x", type: "button", tabindex: "-1", "aria-label": "Remove " + c.email }, "\u00d7");
        x.addEventListener("click", () => { const i = chips.findIndex((y) => y.email === c.email); if (i >= 0) chips.splice(i, 1); drawChips(); render(); input.focus(); });
        box.insertBefore(el("span", { class: "pf-chip", title: c.email }, el("span", null, c.name || c.email), x), input);
      }
      if (o.onChange) o.onChange();
    }
    function addChip(email, name) {
      if (!chips.some((c) => P.norm(c.email) === P.norm(email))) chips.push({ email: P.norm(email), name: name || "" });
      drawChips();
    }

    // P21: the initials always; shared/photos.js lays the real photo over them (a search answer already knows the zuid).
    let photoHost = "";
    function avatar(name, email, zuid) {
      const a = el("span", { class: "pf-av t" + P.tone(name || email), "aria-hidden": "true" }, P.initials(name, email));
      if (window.GreenroomPhotos) window.GreenroomPhotos.decorate(a, email, zuid);
      return a;
    }
    function setOpen(v, keep) {
      open = v && rows.length > 0;
      if (!open && !keep) active = -1;
      list.hidden = !open;
      input.setAttribute("aria-expanded", open ? "true" : "false");
      if (open && active >= 0) input.setAttribute("aria-activedescendant", rowId(active)); else input.removeAttribute("aria-activedescendant");
    }
    function render() {
      rows = P.rowsFor({ text: textNow(), people, chips: chips.map((c) => c.email), org });
      if (active >= P.pickableCount(rows)) active = -1;
      list.replaceChildren();
      let sawRecent = false;
      rows.forEach((r, i) => {
        const li = el("li", { class: "pf-row " + r.kind + (i === active ? " on" : ""), id: rowId(i), role: "option", "aria-selected": i === active ? "true" : "false", "aria-disabled": r.kind === "hint" ? "true" : null, "aria-label": P.rowLabel(r) });
        if (r.kind === "hint") li.append(el("span", { class: "pf-main" }, el("span", null, P.HINT_TEXT)));
        else if (r.kind === "add") li.append(el("span", { class: "pf-plus", "aria-hidden": "true" }, "+"), el("span", { class: "pf-main" }, el("b", null, "Add " + r.email)));
        else if (r.kind === "connect") li.append(el("span", { class: "pf-main" }, connectLink(r)));
        else {
          sawRecent = sawRecent || r.recent;
          li.append(avatar(r.name, r.email, r.zuid), el("span", { class: "pf-main" }, ...[el("b", null, r.name || r.email), r.name ? el("span", null, r.email) : null].filter(Boolean)), ...(r.recent ? [el("span", { class: "pf-tag" }, "Recent")] : []));   // (append(null) would write the word "null")
        }
        li.addEventListener("mousedown", (e) => e.preventDefault());   // keep the focus in the box
        li.addEventListener("click", (e) => { if (r.kind === "connect" || r.kind === "hint") return; e.preventDefault(); active = i; pick(); });
        list.append(li);
      });
      setOpen(focused);
    }
    function pick() {
      const r = rows[active];
      if (!r) return;
      if (r.kind === "connect") { startConnect(); return; }
      if (multi) { addChip(r.email, r.kind === "person" ? r.name : ""); input.value = ""; } else input.value = r.email;
      active = -1;
      render(); setOpen(false);
      input.dispatchEvent(new Event("change", { bubbles: true }));
    }

    // Connect when needed (docs/specs/connect-when-needed.md CW4): the row is a link that works on its own (same tab, comes back here); where the page has
    // GreenroomShell it opens the consent in a new tab from the click and asks the organisation again as soon as that tab reports, so results appear.
    const here = () => { const R = window.AppRules; return R && R.cleanNext ? R.cleanNext(location.pathname + location.search + location.hash) : ""; };
    function startConnect() {
      const C = window.GreenroomShell && window.GreenroomShell.connect;
      if (!C) { location.href = o.orgHref || "/app/account/#connections"; return; }
      if (!stopWatch) stopWatch = C.onDone(() => { fetchedFor = null; if (root.isConnected) fetchNow(); });
      C.open("workdrive", { next: here() }).then((x) => { if (!x.ok) location.href = o.orgHref || "/app/account/#connections"; });
    }
    function connectLink(r) {
      const a = el("a", { href: o.orgHref || (here() ? "/api/workdrive/connect?next=" + encodeURIComponent(here()) : "/app/account/#connections") }, r.reconnect ? P.RECONNECT_TEXT : P.CONNECT_TEXT);
      a.addEventListener("click", (e) => { if (window.GreenroomShell && window.GreenroomShell.connect) { e.preventDefault(); startConnect(); } });
      return a;
    }
    let stopWatch = null;
    window.addEventListener("focus", () => { if (stopWatch && root.isConnected) { fetchedFor = null; fetchNow(); } });   // came back from the connect tab by hand

    async function fetchNow() {
      const text = textNow().trim(), mine = ++ask;
      const r = await S.api(P.searchPath(text));
      if (mine !== ask) return;   // a newer question is on its way
      if (r.status === 200 && r.body && Array.isArray(r.body.people)) { people = r.body.people; org = r.body.org || "ok"; if (r.body.photoHost) photoHost = r.body.photoHost; if (window.GreenroomPhotos) for (const p of people) if (p && p.zuid) window.GreenroomPhotos.remember(p.email, p.zuid, photoHost); } else { people = []; org = "ok"; }
      fetchedFor = text;
      render();
    }
    function later() { clearTimeout(timer); timer = setTimeout(fetchNow, P.DEBOUNCE_MS); }

    input.addEventListener("input", () => {
      if (multi) { const c = P.chipsFromText(input.value); if (c.emails.length) { for (const e of c.emails) addChip(e, ""); input.value = c.rest; } }
      active = -1; render(); later();
      if (o.onChange) o.onChange();
    });
    input.addEventListener("focus", () => { focused = true; if (fetchedFor === null) fetchNow(); else render(); });
    input.addEventListener("blur", () => { focused = false; clearTimeout(timer); setOpen(false); });
    input.addEventListener("keydown", (e) => {
      if (e.isComposing) return;
      const a = P.keyAction({ open, active, count: P.pickableCount(rows), text: textNow(), chips: chips.length, multi }, e.key, e.shiftKey);
      if (a.type === "none") {
        if (e.key !== "Enter") return;
        e.preventDefault();   // one line: Enter sends the form, as it does from an input
        const f = input.closest("form"); if (f) f.requestSubmit();
        return;
      }
      if (a.type === "move" || a.type === "open") { e.preventDefault(); active = a.active; if (a.type === "open") setOpen(true, true); render(); list.querySelector(".on") && list.querySelector(".on").scrollIntoView({ block: "nearest" }); }
      else if (a.type === "pick") { e.preventDefault(); pick(); }
      else if (a.type === "close") { e.preventDefault(); e.stopPropagation(); setOpen(false); }
      else if (a.type === "removeChip") { e.preventDefault(); chips.pop(); drawChips(); render(); }
    });
    if (multi) box.addEventListener("click", (e) => { if (e.target === box) input.focus(); });
    render();

    return {
      root, input,
      value: () => P.valueOf(chips.map((c) => c.email), input.value),
      clear: () => { chips.length = 0; input.value = ""; drawChips(); active = -1; render(); },
      setValue: (t) => {
        const c = multi ? P.chipsFromText(String(t || "") + " ") : { emails: [], rest: t || "" };   // whole addresses become chips
        for (const e of c.emails) addChip(e, "");
        input.value = c.rest; render(); if (o.onChange) o.onChange();
      },
      focus: () => input.focus(),
      chips: () => chips.map((c) => ({ ...c })),
    };
  }

  window.GreenroomPeopleField = { create };
})();
