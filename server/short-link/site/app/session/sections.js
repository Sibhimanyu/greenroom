// Sections on the session page (docs/specs/sections.md SC10, SC11, SC12, SC20). The API calls, the 20 second re-read, "New section at the playhead", the section
// actions (Rename, Assign, Remove, Share), and the "What they see" choice of the Share dialog. Every decision (spans, clamps, words, the body to send) is in rules.js.
//   const sec = GreenroomSections.create({ id, role, canShare, getList(), setList(list), getTime(), toast, onShareWith(email, sectionId) })
//   sec.start() / sec.stop()      the 20 s refresh while the page is visible
//   sec.barExtra()  sec.actions(item)  sec.move(id, edge, sec)  sec.act(kind, item)
//   GreenroomSections.scopeEditor({ sections, draft, role, onChange }) -> node
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;
  const cid = () => "w" + Math.random().toString(36).slice(2, 10) + Date.now().toString(36);

  function create(o) {
    const base = "/api/library/sessions/" + encodeURIComponent(o.id) + "/sections";
    const plan = R.sectionEditPlan(o.role, o.canShare);
    let timer = 0, busy = false;

    async function load() {
      const r = await S.api(base);
      if (r.status === 200 && r.body && Array.isArray(r.body.sections)) { o.setList(r.body.sections); return true; }
      return false;
    }
    async function post(body) {
      if (busy) return { status: 0, body: { error: "One change at a time." } };
      busy = true;
      try {
        const r = await S.api(base, "POST", { ...body, cid: cid() });
        if (r.status === 200 || r.status === 201) { if (r.body && Array.isArray(r.body.sections)) o.setList(r.body.sections); else await load(); }
        else o.toast((r.body && r.body.error) || "Couldn’t save that change. Try again.", true);
        return r;
      } finally { busy = false; }
    }
    // The page re-reads every 20 s while it is visible (SC20), and at once when it comes back.
    function tick() { if (document.visibilityState === "visible") load(); }
    const onVis = () => { if (document.visibilityState === "visible") load(); };

    // ---- the toolbar button
    function barExtra() {
      if (!plan.canAdd) return null;
      const b = el("button", { type: "button", class: "btn small", title: "Start a new section where the video is now" }, "New section");
      b.addEventListener("click", async () => {
        const t = o.getTime(), list = R.sectionList({ sections: o.getList() });
        const r = await post(R.sectionAddCall(list, t, "", 1));
        if (r.status === 200 || r.status === 201) o.toast("Section added at " + R.clock(t) + ". Double-click it to rename.");
      });
      return b;
    }

    // ---- dialogs
    function nameDialog(it, opener) {
      Sh.dialog("Rename the section", (body, close) => {
        const input = el("input", { class: "field", type: "text", maxlength: "60", value: it.label, "aria-label": "Section name", autocomplete: "off" });
        const save = el("button", { type: "submit", class: "btn primary" }, "Save");
        const form = el("form", { class: "row", novalidate: true }, input, save);
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          const name = R.cleanSectionName(input.value); if (!name) { input.focus(); return; }
          save.disabled = true; const r = await post({ action: "rename", id: it.id, name }); save.disabled = false;
          if (r.status === 200) close();
        });
        body.append(form); setTimeout(() => { input.focus(); input.select(); }, 0);
      }, opener);
    }
    function assignDialog(it, opener) {
      Sh.dialog("Assign “" + it.label + "”", (body, close) => {
        const email = el("input", { class: "field", type: "text", inputmode: "email", placeholder: "Email of the person", "aria-label": "Email", value: it.assignee ? it.assignee.email : "", autocomplete: "off", spellcheck: "false" });
        const name = el("input", { class: "field", type: "text", placeholder: "Name (optional)", "aria-label": "Name", value: it.assignee ? it.assignee.name : "", autocomplete: "off" });
        const msg = el("p", { class: "msg", role: "status" });
        const save = el("button", { type: "submit", class: "btn primary" }, "Assign");
        const form = el("form", { class: "stack", novalidate: true }, email, name, el("div", { class: "row" }, save));
        form.addEventListener("submit", async (e) => {
          e.preventDefault();
          const p = R.parseEmails(email.value);
          if (p.valid.length !== 1) { msg.textContent = p.invalid.length ? p.invalid[0] + " is not an email address." : "Type one email address."; msg.className = "msg err"; return; }
          save.disabled = true; const r = await post({ action: "assign", id: it.id, email: p.valid[0], name: name.value.trim() }); save.disabled = false;
          if (r.status !== 200) return;
          close();
          if (plan.canShare && o.onShareWith) o.onShareWith(p.valid[0], it.id);
        });
        body.append(el("p", { class: "muted" }, "Assigning does not give anyone access. You choose that when you share."), form, msg);
        if (it.assignee) {
          const clear = el("button", { type: "button", class: "btn small ghost" }, "Clear the assignment");
          clear.addEventListener("click", async () => { clear.disabled = true; const r = await post({ action: "assign", id: it.id, email: "" }); if (r.status === 200) close(); else clear.disabled = false; });
          body.append(el("div", { class: "row" }, clear));
        }
        setTimeout(() => email.focus(), 0);
      }, opener);
    }
    function removeDialog(it, opener) {
      Sh.dialog("Remove the section", (body, close) => {
        const go = el("button", { type: "button", class: "btn danger" }, "Remove the section"), cancel = el("button", { type: "button", class: "btn" }, "Cancel");
        cancel.addEventListener("click", close);
        go.addEventListener("click", async () => { go.disabled = true; const r = await post({ action: "remove", id: it.id }); if (r.status === 200) close(); else go.disabled = false; });
        body.append(el("p", null, "“" + it.label + "” goes from the timeline. Its feedback and questions stay; they just belong to no section."), el("div", { class: "row" }, cancel, go));
        setTimeout(() => cancel.focus(), 0);
      }, opener);
    }

    // ---- what the detail panel offers for the selected section
    function actions(it) {
      const out = [];
      const mk = (label, fn, cls) => { const b = el("button", { type: "button", class: "btn small" + (cls ? " " + cls : "") }, label); b.addEventListener("click", () => fn(b)); out.push(b); };
      if (plan.canRename) mk("Rename", (b) => nameDialog(it, b));
      if (plan.canAssign) mk(it.assignee ? "Change who" : "Assign", (b) => assignDialog(it, b));
      if (plan.canShare) mk(it.assignee && it.assignee.email ? "Share with " + (it.assignee.name || it.assignee.email) : "Share this section", () => o.onShareWith && o.onShareWith(it.assignee ? it.assignee.email : "", it.id));
      if (plan.canRemove) mk("Remove", (b) => removeDialog(it, b), "danger-link");
      return out;
    }
    function act(kind, it) { if (kind === "rename" && plan.canRename) nameDialog(it, null); }
    async function move(id, edge, secs) {
      const list = R.sectionList({ sections: o.getList() });
      const call = R.sectionMoveCall(list, id, edge, secs, o.limitMs ? o.limitMs() : null);
      if (!call) return false;
      const r = await post(call); return r.status === 200 || r.status === 201;
    }

    return {
      plan, load, post, barExtra, actions, act, move,
      start() { stop(); timer = setInterval(tick, R.PART_POLL_MS); document.addEventListener("visibilitychange", onVis); },
      stop,
    };
    function stop() { clearInterval(timer); timer = 0; document.removeEventListener("visibilitychange", onVis); }
  }

  // ---- the Share dialog's "What they see" (SC12, SC13, SC24): Whole session, or ticked sections plus Only their part / Whole video, their feedback.
  //   draft = {mode: "whole"|"sections", ids, video}; onChange(draft) is called on every change; the caller keeps the draft and sends R.scopeBody(draft, role).
  function scopeEditor(o) {
    const wrap = el("fieldset", { class: "seewhat" }), draw = () => {
      const d = o.draft, name = "see-" + Math.random().toString(36).slice(2, 7);
      wrap.replaceChildren(el("legend", null, "What they see"));
      const radio = (value, label, checked, fn, extra) => { const i = el("input", { type: "radio", name, value, checked: checked ? true : null }); i.addEventListener("change", fn); return el("label", { class: "opt" }, i, el("span", null, label), extra || null); };
      wrap.append(radio("whole", "Whole session", d.mode === "whole", () => { o.draft = { ...d, mode: "whole" }; o.onChange(o.draft); draw(); }));
      wrap.append(radio("sections", "Only some sections", d.mode === "sections", () => { o.draft = { ...d, mode: "sections" }; o.onChange(o.draft); draw(); }));
      if (d.mode === "sections") {
        const list = el("div", { class: "secs", role: "group", "aria-label": "Sections they can see" });
        for (const x of o.sections) {
          const c = el("input", { type: "checkbox", checked: d.ids.includes(x.id) ? true : null });
          c.addEventListener("change", () => { o.draft = R.scopeToggle(o.draft, x.id); o.onChange(o.draft); draw(); });
          list.append(el("label", { class: "opt" }, c, el("span", null, x.name), el("span", { class: "when mono" }, R.clock(x.startMs / 1000))));
        }
        wrap.append(list);
        const vname = "vid-" + name, vopt = (v) => { const i = el("input", { type: "radio", name: vname, value: v, checked: d.video === v ? true : null }); i.addEventListener("change", () => { o.draft = { ...o.draft, video: v }; o.onChange(o.draft); }); return el("label", { class: "opt" }, i, el("span", null, R.SCOPE_VIDEO[v])); };
        wrap.append(el("div", { class: "vmode", role: "group", "aria-label": "What plays" }, vopt("part"), vopt("whole")));
        const err = R.scopeError(o.draft, o.role);
        if (err) wrap.append(el("p", { class: "msg err" }, err));
      }
    };
    draw();
    wrap.redraw = draw;
    return wrap;
  }

  window.GreenroomSections = { create, scopeEditor };
})();
