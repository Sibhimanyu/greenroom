// The parts the labs pages share: rows, tags, dialogs, the date and time pickers, and loading and error states. Text is only ever set as text.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, L = window.LabRules, el = S.el;
  const U = {};

  U.enc = encodeURIComponent;
  U.api = (path, method, data) => S.api("/api/labs" + path, method, data);
  // A call a press made: signed out or the wrong account ends the page; anything else comes back to the caller.
  U.call = async (me, path, method, data) => {
    const r = await U.api(path, method, data);
    if (r.status === 401) { location.replace(S.signinUrl(location.pathname + location.search)); return new Promise(() => {}); }
    if (r.status === 403 && r.body.code === "labs_domain") return Sh.otherAccount(me, r.body);
    return r;
  };
  U.why = (r, fallback) => L.why(r, fallback, navigator.onLine);

  U.btn = (label, cls, run, attrs) => {
    const b = el("button", Object.assign({ class: "btn " + (cls || "soft"), type: "button" }, attrs || {}), label);
    if (run) b.addEventListener("click", () => run(b));
    return b;
  };
  U.link = (label, href, cls) => el("a", { class: "btn " + (cls || "soft"), href }, label);
  // The shell's icons, and the two the admin side list adds.
  const MORE = {
    personplus: "M9 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7z|M3 20a6 6 0 0 1 12 0|M18 8v6|M15 11h6", inbox: "M4 13l2.5-7.5h11L20 13v6H4z|M4 13h5l1 2.5h4l1-2.5h5", pencil: "M4 20l1-4L16 5l3 3L8 19z|M14 7l3 3" };
  U.icon = (name) => {
    const s = Sh.icon(name);
    if (!MORE[name]) return s;
    s.replaceChildren(...MORE[name].split("|").map((d) => { const p = document.createElementNS("http://www.w3.org/2000/svg", "path"); p.setAttribute("d", d); return p; }));
    return s;
  };
  U.laptopBox = () => el("span", { class: "lb-box" }, Sh.icon("laptop"));
  U.tag = (word, dot, cls) => el("span", { class: "lb-tag " + (cls || "") }, dot ? el("span", { class: "lb-dot " + dot, "aria-hidden": "true" }) : null, word);
  U.named = (name, under, extra) => el("div", { class: "lb-named" }, el("p", { class: "lb-name" }, name, extra || null), under ? el("p", { class: "lb-sub" }, under) : null);
  U.avatar = (name, email, small) => Sh.avatar(name, email, "lb-av" + (small ? " s" : "") + " t-" + L.tone(email || name));
  U.head = (title, under, ...actions) => el("div", { class: "lb-head" }, el("div", { class: "t" }, el("h1", null, title), under ? el("p", null, under) : null), ...actions);
  U.notice = (text, bad) => el("p", { class: "lb-notice" + (bad ? " bad" : ""), role: bad ? "alert" : "status" }, text);

  // ---- loading, empty, error, offline
  U.loading = () => el("div", { class: "lb-loading", role: "status", "aria-label": "Loading" }, el("div", { class: "skeleton" }), el("div", { class: "skeleton" }), el("div", { class: "skeleton" }));
  U.failed = (r, what, again) => Sh.empty(r && r.status === 0 ? "cloud" : "help", r && r.status === 0 && navigator.onLine === false ? "You are offline" : "Couldn’t load " + what, U.why(r, "Try again in a moment."), U.btn("Try again", "primary", again));
  U.empty = (icon, head, text, ...actions) => Sh.empty(icon, head, text, ...actions);

  // The page is read again when it is looked at again or the connection is back, unless somebody is in the middle of something.
  U.onReturn = (load) => {
    const busy = () => { const a = document.activeElement; return !!document.querySelector("dialog[open], [role=menu], .lb-pop") || !!(a && (a.tagName === "INPUT" || a.tagName === "TEXTAREA" || a.isContentEditable)); };
    const go = () => { if (!document.hidden && !busy()) load(); };
    document.addEventListener("visibilitychange", go);
    window.addEventListener("online", go);
    window.addEventListener("offline", () => Sh.toast("You are offline.", true));
  };

  // ---- dialogs
  U.dialog = (title, build, opener) => { const d = Sh.dialog(title, build, opener); d.classList.add("lb"); return d; };
  // Confirm something that cannot simply be pressed back. o: {title, words, yes, cls, opener, run() -> "" (done) or words to show}
  U.confirm = (o) => U.dialog(o.title, (body, close) => {
    const msg = el("p", { class: "msg", role: "status" });
    const cancel = U.btn(/^Cancel /.test(o.yes || "") ? o.yes.replace("Cancel", "Keep") : "Cancel", "soft", close);
    const go = U.btn(o.yes, o.cls || "stop", async () => {
      go.disabled = true;
      let said;
      try { said = await o.run(); } catch (_) { said = "That didn’t work. Try again."; }
      if (!said) return close();
      go.disabled = false; msg.textContent = said; msg.className = "msg err";
    });
    // `words`: a sentence, or several, each a paragraph of its own.
    body.append(...[].concat(o.words).map((w) => el("p", { class: "lb-muted" }, w)), ...(o.more ? [o.more] : []), msg, el("div", { class: "lb-foot end" }, cancel, go));
    setTimeout(() => cancel.focus(), 0);
  }, o.opener);
  // One text box and a button. o: {title, label, value, yes, opener, hint?, run(text) -> "" or words}
  U.ask = (o) => U.dialog(o.title, (body, close) => {
    const input = el("input", { class: "field", type: "text", maxlength: String(o.max || 80), value: o.value || "", "aria-label": o.label, autocomplete: "off", spellcheck: "false" });
    const msg = el("p", { class: "msg", role: "status" });
    const go = el("button", { class: "btn " + (o.cls || "primary"), type: "submit" }, o.yes);
    const form = el("form", { novalidate: true, class: "lb-form" }, ...[].concat(o.hint || []).map((h) => el("p", { class: "lb-muted" }, h)), input, msg, el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), go));
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      go.disabled = true;
      let said;
      try { said = await o.run(input.value.trim()); } catch (_) { said = "That didn’t work. Try again."; }
      if (!said) return close();
      go.disabled = false; msg.textContent = said; msg.className = "msg err";
    });
    body.append(form);
    setTimeout(() => { input.focus(); input.select(); }, 0);
  }, o.opener);

  // ---- a segment of choices (radio buttons to a screen reader and the keyboard). items: [{value, label}]
  U.seg = (label, items, value, onPick) => {
    const box = el("div", { class: "lb-seg", role: "radiogroup", "aria-label": label });
    let cur = value;
    const buttons = items.map((it) => {
      const b = el("button", { type: "button", role: "radio" }, it.label);
      b.addEventListener("click", () => set(it.value, false));
      box.append(b);
      return b;
    });
    function set(v, focus) {
      cur = v;
      buttons.forEach((b, i) => { const on = items[i].value === v; b.setAttribute("aria-checked", String(on)); b.setAttribute("tabindex", on ? "0" : "-1"); if (on && focus) b.focus(); });
      if (onPick) onPick(v);
    }
    box.addEventListener("keydown", (e) => {
      const step = e.key === "ArrowRight" || e.key === "ArrowDown" ? 1 : e.key === "ArrowLeft" || e.key === "ArrowUp" ? -1 : 0;
      if (!step) return;
      e.preventDefault();
      set(items[(items.findIndex((i) => i.value === cur) + step + items.length) % items.length].value, true);
    });
    set(value, false);
    return { node: box, value: () => cur };
  };

  // A tick box that is a whole card or line. Returns {node, input}.
  U.check = (cls, checked, label, ...kids) => {
    const input = el("input", { type: "checkbox", class: "sr", "aria-label": label });
    input.checked = !!checked;
    const node = el("label", { class: cls }, ...kids, input, el("span", { class: "lb-tick", "aria-hidden": "true" }, Sh.icon("check")));
    return { node, input };
  };

  // ---- the date field: our own small month, never the browser's. value: a time on the day. Returns {node, value(), set(ms)}.
  U.dateField = (label, value, o) => {
    const opts = o || {};
    let cur = L.dayStart(value), pop = null;
    const text = el("span", null, L.day(cur, Date.now()));
    const btn = el("button", { class: "lb-field", type: "button", "aria-haspopup": "dialog", "aria-expanded": "false" }, Sh.icon("calendar"), text);
    const node = el("div", { class: "lb-datef" }, el("span", { class: "label" }, label), btn);
    const name = () => btn.setAttribute("aria-label", label + ": " + L.fullDay(cur) + ". Change");
    name();
    const set = (ms) => { cur = L.dayStart(ms); text.textContent = L.day(cur, Date.now()); name(); if (opts.onChange) opts.onChange(cur); };
    const close = (back) => { if (!pop) return; pop.remove(); pop = null; btn.setAttribute("aria-expanded", "false"); document.removeEventListener("pointerdown", outside, true); if (back) btn.focus(); };
    const outside = (e) => { if (!node.contains(e.target)) close(false); };
    function month(at) {
      const min = L.dayStart(Date.now()), first = new Date(new Date(at).getFullYear(), new Date(at).getMonth(), 1);
      const lead = (first.getDay() + 6) % 7, count = new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate();
      const grid = el("div", { class: "grid7" }, ...["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"].map((d) => el("span", { class: "wd", "aria-hidden": "true" }, d)));
      for (let i = 0; i < lead; i++) grid.append(el("span"));
      for (let n = 1; n <= count; n++) {
        const t = new Date(first.getFullYear(), first.getMonth(), n).getTime();
        const b = el("button", { type: "button", tabindex: t === at ? "0" : "-1", "aria-label": L.fullDay(t), "aria-pressed": t === cur ? "true" : "false", "data-t": String(t) }, String(n));
        b.disabled = t < min;
        b.addEventListener("click", () => { close(true); set(t); });
        grid.append(b);
      }
      const move = (by) => { const d = new Date(first.getFullYear(), first.getMonth() + by, 1).getTime(); month(Math.max(d, min)); pop.querySelector("button[data-t][tabindex='0']").focus(); };
      const back = U.btn(Sh.icon("chev"), "ghost small prev", () => move(-1), { "aria-label": "Month before" });
      back.disabled = first.getTime() <= min;
      pop.replaceChildren(el("div", { class: "mh" }, back, el("b", { "aria-live": "polite" }, L.monthName(first.getTime())), U.btn(Sh.icon("chev"), "ghost small", () => move(1), { "aria-label": "Month after" })), grid);
    }
    btn.addEventListener("click", () => {
      if (pop) return close(true);
      const at = Math.max(cur, L.dayStart(Date.now()));
      pop = el("div", { class: "lb-pop", role: "dialog", "aria-label": label });
      month(at);
      node.append(pop); btn.setAttribute("aria-expanded", "true");
      document.addEventListener("pointerdown", outside, true);
      const r = btn.getBoundingClientRect(), h = pop.offsetHeight, w = pop.offsetWidth;
      pop.style.left = Math.max(8, Math.min(window.innerWidth - w - 8, r.left)) + "px";
      pop.style.top = (r.bottom + 4 + h > window.innerHeight - 8 && r.top - 4 - h > 8 ? r.top - 4 - h : r.bottom + 4) + "px";
      pop.querySelector("button[data-t][tabindex='0']").focus();
    });
    node.addEventListener("keydown", (e) => {
      if (!pop) return;
      if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); return close(true); }
      const at = e.target.getAttribute("data-t");
      const step = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 }[e.key];
      if (!at || !step) return;
      e.preventDefault();
      const t = L.addDays(Number(at), step);
      if (t < L.dayStart(Date.now())) return;
      if (!pop.querySelector("button[data-t='" + t + "']")) month(t);
      for (const b of pop.querySelectorAll("button[data-t]")) b.setAttribute("tabindex", b.getAttribute("data-t") === String(t) ? "0" : "-1");
      pop.querySelector("button[data-t='" + t + "']").focus();
    });
    node.addEventListener("focusout", (e) => { if (pop && e.relatedTarget && !node.contains(e.relatedTarget)) close(false); });
    return { node, value: () => cur, set };
  };

  // ---- hours each day: two of the house choice menus, every half hour. Returns {node, start(), end()}.
  U.hoursField = (label, start, end, onChange) => {
    let a = start, b = end;
    const items = (from, to) => { const out = []; for (let m = from; m <= to; m += 30) out.push({ value: m, label: L.clock(m) }); return out; };
    const one = (what, list, value, pick) => {
      const c = Sh.choiceMenu({ label: what, items: list, current: value, alignRight: false, onPick: (it) => { c.setCurrent(it.value); c.host.querySelector("button").setAttribute("aria-label", what + ": " + it.label); pick(it.value); if (onChange) onChange(); } });
      c.host.querySelector("button").setAttribute("aria-label", what + ": " + L.clock(value));
      return c.host;
    };
    const node = el("div", { class: "lb-hours" }, el("span", { class: "label" }, label),
      el("div", { class: "lb-field" }, Sh.icon("clock"), one("Start time", items(0, 23 * 60 + 30), a, (v) => (a = v)), el("span", null, "to"), one("End time", items(30, 23 * 60 + 30).concat({ value: 24 * 60 - 1, label: L.clock(24 * 60 - 1) }), b, (v) => (b = v))));
    return { node, start: () => a, end: () => b };
  };

  // Copies a command; says what happened on the button itself.
  U.copy = (text, what) => U.btn("Copy", "soft small", async (b) => {
    let ok = false;
    try { await navigator.clipboard.writeText(text); ok = true; } catch (_) { ok = false; }
    Sh.toast(ok ? what + " copied." : "Couldn’t copy. Select the command and copy it.", !ok);
    b.textContent = ok ? "Copied" : "Copy";
    if (ok) setTimeout(() => { b.textContent = "Copy"; }, 2000);
  }, { "aria-label": "Copy the " + what });

  window.LabUI = U;
})();
