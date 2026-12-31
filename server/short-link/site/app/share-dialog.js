// The Share dialog of a session page, used by the session page (session/session.js) and the Lab page (lab/session/session.js).
//   GreenroomShare.dialog({id, ctx, data, reload, next, api?, link?, resumeId?}) -> shareDialog(opener, pre)
//     data()      the page's latest detail answer {session, people, canShare}; reload() reads it again
//     next()      the page's own address, where a Zoho connect returns
//     api         where the sharing calls go; link() what Copy link copies; resumeId keys what is kept across a connect
//   The page needs rules.js, shell.js, signin.js and shared/people-field.js (and session/sections.js when a session has sections).
"use strict";
(function () {
  const S = window.GreenroomSignin, R = window.AppRules, Sh = window.GreenroomShell, el = S.el;

  function dialog(o) {
    const id = o.id, ctx = o.ctx, data = o.data, reload = o.reload, sessionNext = o.next;
    const api = o.api || "/api/library", resumeId = o.resumeId || o.id;

    // The Share dialog (owner, 2026-12-20: it must say whether the invitation went). One line under the title, the people field across the full width, the access
    // choice and Share under it, the people with a status line each (how the invite email went, or when they were invited), Copy link and Done at the foot.
    let mailState = "";   // the sender\u2019s own Zoho Mail, once the share form has asked ("on" = invites can leave from their address)
    const known = {};   // email -> name, from what the people field knew when someone was picked
    function shareDialog(opener, pre) {
      let stopDoneOf = null;
      const dlg = Sh.dialog("Share “" + data().session.title + "”", (body, close) => {
        const plan = R.sharePlan(data().session.you.role, data().canShare);
        const msg = el("p", { class: "msg", role: "status" });
        const list = el("ul", { class: "list people", "aria-label": "People with access" });
        const fresh = { ...((pre && pre.fresh) || {}) };   // email -> the server's delivery answer for people added or re-sent while this dialog is open
        // CW4: after "Allow Zoho Mail" connects, the invites that left from the fallback address go again from the sender's own. `waiting` = a connect was started
        // here (or the page came back from one with a list saved); `again` = who to send to when the page came back (their delivery answers are gone with the old page).
        let waiting = !!(pre && pre.resend), again = pre && pre.resend ? pre.resend : null;
        async function resendFallbacks() {
          const list = again || R.fallbackResend(fresh, data().people); again = null;
          if (!list.length) return;
          const done = [];
          for (const x of list) {
            const r = await S.api(api + "/sessions/" + encodeURIComponent(id) + "/share", "POST", { email: x.email, role: x.role, resend: true });
            if (r.status === 200 && r.body.delivery) { fresh[x.email] = r.body.delivery; done.push({ email: x.email, delivery: r.body.delivery }); }
          }
          drawPeople();
          if (done.length) { const t = R.shareToast(done); Sh.toast(t.text, t.bad); }
        }
        stopDoneOf = Sh.connect.onDone(async () => { await reload(); drawPeople(); });   // the owner's own reconnect, from a line under an editor
        const link = () => (o.link ? o.link() : R.sessionLink(location.origin, id));
        const copyLink = async () => {
          try { await navigator.clipboard.writeText(link()); Sh.toast("Link copied. It opens only for people with access."); }
          catch (_) { Sh.toast("Couldn’t copy. Select the address in the bar instead.", true); }
        };
        const nameOf = (p) => (p.role === "owner" ? (data().session.owner && data().session.owner.name) : "") || known[p.email] || (ctx.me && ctx.me.email === p.email ? ctx.me.name : "") || R.nameFromEmail(p.email);
        const statusFor = (p) => {
          const dv = fresh[p.email];
          if (dv) {
            const l = R.deliveryLine(dv, mailState);
            const line = el("span", { class: "dline " + l.tone }, l.tone === "ok" ? Sh.icon("check") : null, el("span", null, l.text));
            if (l.action) {
              const b = el("button", { class: "linkbtn", type: "button" }, l.action === "copy" ? "Copy link" : l.action === "resend" ? "Resend from my address" : "Try again");
              b.addEventListener("click", () => (l.action === "copy" ? copyLink() : resend(p, b)));
              line.append(b);
            }
            return line;
          }
          const when = R.invitedLine(p.invitedAt);
          return when && p.role !== "owner" ? el("span", { class: "dline" }, when) : null;
        };
        async function resend(p, b) {
          b.disabled = true;
          const r = await S.api(api + "/sessions/" + encodeURIComponent(id) + "/share", "POST", { email: p.email, role: p.canEdit ? "edit" : "view", resend: true });
          if (r.status === 200 && r.body.delivery) { fresh[p.email] = r.body.delivery; const t = R.shareToast([{ email: p.email, delivery: r.body.delivery }]); Sh.toast(t.text, t.bad); }
          else { Sh.toast((r.body && r.body.error) || "Couldn’t send. Try again.", true); }
          drawPeople();
        }
        async function setAccess(p, value) {
          const r = await S.api(api + "/sessions/" + encodeURIComponent(id) + "/share", "POST", { email: p.email, role: value });
          if (r.status === 200) { await reload(); drawPeople(); Sh.toast(nameOf(p) + " now has " + R.accessLabel(value).toLowerCase() + "."); }
          else { drawPeople(); Sh.toast((r.body && r.body.error) || "Couldn’t change access. Try again.", true); }
        }
        async function removePerson(p) {
          const r = await S.api(api + "/sessions/" + encodeURIComponent(id) + "/unshare", "POST", { email: p.email });
          if (r.status === 200) { delete fresh[p.email]; await reload(); drawPeople(); Sh.toast(nameOf(p) + " no longer has access."); }
          else Sh.toast((r.body && r.body.error) || "Couldn’t remove. Try again.", true);
        }
        // CW4: what is not finished under an editor (their WorkDrive, or the owner's own), in plain words, with the owner's Reconnect when it is theirs.
        const editLine = (p) => {
          if (data().session.you.role !== "owner") return null;
          const l = R.editorLine(p, nameOf(p).split(" ")[0]);
          if (!l) return null;
          const line = el("span", { class: "dline warn" }, el("span", null, l.text));
          if (l.action) line.append(Sh.connectButton(l.action, "workdrive", { next: sessionNext() }, "linkbtn"));
          return line;
        };
        const drawPeople = () => {
          list.replaceChildren();
          const rows = (data().people || []).slice().sort((x, y) => (x.role === "owner" ? -1 : 0) - (y.role === "owner" ? -1 : 0) || (fresh[y.email] ? 1 : 0) - (fresh[x.email] ? 1 : 0));
          for (const p of rows) {
            const scopeLine = R.scopeLine(p, R.sectionList(data()));
            const li = el("li", null, Sh.avatar(nameOf(p), p.email, "md"), el("div", { class: "grow" }, el("b", null, nameOf(p)), el("span", { class: "em" }, p.email), statusFor(p), editLine(p), scopeLine ? el("span", { class: "scopeline" }, scopeLine) : null));
            const cur = p.role === "invited" && p.canEdit ? "editor" : p.role;
            if (p.role === "owner" || !plan.canRemove) li.append(el("span", { class: "rolelabel" }, R.roleLabel(cur)));
            else {
              const items = R.ACCESS_CHOICES.map((c) => ({ ...c }));
              if (plan.canChangeScope && p.role === "invited" && !p.canEdit && R.sectionList(data()).length) items.push({ sep: true }, { value: undefined, label: "Choose what they see…", hint: "Only some sections", scope: true });
              items.push({ sep: true }, { value: undefined, label: "Remove", hint: "They lose access", danger: true, remove: true });
              const m = Sh.choiceMenu({ label: "Access for " + nameOf(p), items, current: p.canEdit ? "edit" : "view", onPick: (it) => { if (it.remove) removePerson(p); else if (it.scope) scopeChange(p, null); else if (it.value !== (p.canEdit ? "edit" : "view")) setAccess(p, it.value); } });
              li.append(m.host);
            }
            list.append(li);
          }
          if (!list.children.length) list.append(el("li", null, el("span", { class: "muted" }, "Only you so far.")));
        };
        body.append(el("p", { class: "sharehint" }, plan.canInvite ? R.SHARE_LINE + (plan.canRemove ? "" : " Only the host removes people or changes what they can do.") : "Only the host and people who can edit can add people."));
        if (plan.canInvite) {
          let mode = "view";
          const emails = window.GreenroomPeopleField.create({ label: "Add people by name or email", placeholder: "Add people by name or email", multi: true, onChange: () => sync() });   // people-picker.md P13: suggestions and chips
          const add = el("button", { class: "btn primary", type: "submit", disabled: true }, R.shareButtonLabel(0));
          const count = () => R.parseEmails(emails.value()).valid.length;
          const sync = () => { const n = count(); add.disabled = !R.shareButtonEnabled(n); add.textContent = R.shareButtonLabel(n); };
          const access = Sh.choiceMenu({ label: "Access for the people you add", items: R.ACCESS_CHOICES, current: mode, alignRight: false, onPick: (it) => { mode = it.value; access.setCurrent(mode); drawSee(); } });
          const secList = R.sectionList(data());
          let draft = R.scopeDraft(null);
          if (pre && pre.section) draft = { mode: "sections", ids: [pre.section], video: "part" };
          if (pre && pre.email) emails.setValue(pre.email);
          const seeBox = el("div", { class: "seebox" });
          const drawSee = () => {
            seeBox.replaceChildren();
            if (!plan.canScope || !secList.length || mode === "edit") return;
            seeBox.append(window.GreenroomSections.scopeEditor({ sections: secList, draft, role: mode, onChange: (nd) => { draft = nd; } }));
          };
          drawSee();
          const mailNote = Sh.mailNote((m) => {
            const was = mailState; mailState = m; drawPeople();
            if (m === "on" && was !== "on" && waiting) { waiting = false; R.resumeTake(sessionStorage, resumeId, "share-resend", Date.now()); resendFallbacks(); }
          }, { next: sessionNext(), before: () => R.resumeSave(sessionStorage, resumeId, "share-resend", { people: R.fallbackResend(fresh, data().people) }, Date.now()), started: () => { waiting = true; } }).node;   // I12
          const form = el("form", { class: "shareform", novalidate: true }, emails.root, el("div", { class: "shareact" }, access.host, add), mailNote);
          form.addEventListener("submit", async (e) => {
            e.preventDefault();
            const p = R.parseEmails(emails.value());
            if (!p.valid.length) { msg.textContent = p.invalid.length ? p.invalid[0] + " is not an email address." : "Type a name or an email address."; msg.className = "msg err"; return; }
            const bad = R.scopeError(draft, mode);
            if (bad && plan.canScope && secList.length) { msg.textContent = bad; msg.className = "msg err"; return; }
            add.disabled = true; add.textContent = "Sharing…"; msg.textContent = ""; msg.className = "msg";
            for (const c of emails.chips()) if (c.name) known[c.email] = c.name;
            const scope = plan.canScope && secList.length ? R.scopeBody(draft, mode) : null;
            const results = [];
            for (const email of p.valid) {
              const r = await S.api(api + "/sessions/" + encodeURIComponent(id) + "/share", "POST", { email, role: mode, ...(scope ? { scope } : {}) });
              if (r.status === 200) { results.push({ email, delivery: r.body.delivery || null }); if (r.body.delivery) fresh[email] = r.body.delivery; } else results.push({ email, error: (r.body && r.body.error) || "Couldn’t share with " + email + "." });
            }
            await reload();
            const ok = results.filter((r) => !r.error);
            if (ok.length) emails.clear();
            if (results.some((r) => r.error)) { msg.textContent = results.find((r) => r.error).error + (p.invalid.length ? " Skipped " + p.invalid.join(", ") + "." : ""); msg.className = "msg err"; }
            else if (p.invalid.length) { msg.textContent = "Skipped " + p.invalid.join(", ") + ": not an email address."; msg.className = "msg err"; }
            const t = R.shareToast(results); Sh.toast(t.text, t.bad);
            sync(); drawPeople();
            emails.focus();
          });
          body.append(form, seeBox);
          setTimeout(() => emails.focus(), 0);
        }
        // The owner changes what an existing Can view person sees (SC14): a small dialog on top of this one, then the list is read again.
        function scopeChange(p, opener2) {
          Sh.dialog("What " + nameOf(p) + " sees", (b2, close2) => {
            let dr = R.scopeDraft(p); const m2 = el("p", { class: "msg", role: "status" });
            b2.append(window.GreenroomSections.scopeEditor({ sections: R.sectionList(data()), draft: dr, role: "view", onChange: (nd) => { dr = nd; } }), m2);
            const save = el("button", { class: "btn primary", type: "button" }, "Save");
            save.addEventListener("click", async () => {
              const bad = R.scopeError(dr, "view"); if (bad) { m2.textContent = bad; m2.className = "msg err"; return; }
              save.disabled = true;
              const r = await S.api(api + "/sessions/" + encodeURIComponent(id) + "/share", "POST", { email: p.email, role: "view", scope: R.scopeBody(dr, "view", true) });
              if (r.status === 200) { await reload(); close2(); drawPeople(); } else { save.disabled = false; m2.textContent = (r.body && r.body.error) || "Couldn’t save. Try again."; m2.className = "msg err"; }
            });
            b2.append(el("div", { class: "row" }, save));
          }, opener2);
        }
        const copy = el("button", { class: "btn ghost small", type: "button" }, "Copy link");
        copy.addEventListener("click", copyLink);
        const done = el("button", { class: "btn", type: "button" }, "Done");
        done.addEventListener("click", close);
        body.append(msg, el("div", { class: "sharelabel" }, "People with access"), list, el("div", { class: "sharefoot" }, el("span", { class: "copywrap" }, copy, el("span", { class: "fine" }, "Works only for people with access")), done));
        drawPeople();
      }, opener);
      dlg.classList.add("sharedlg");
      dlg.addEventListener("close", () => { if (stopDoneOf) stopDoneOf(); });
    }

    return shareDialog;
  }
  window.GreenroomShare = { dialog };
})();
