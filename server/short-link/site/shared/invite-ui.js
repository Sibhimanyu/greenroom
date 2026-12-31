// The one invite dialog and the one pending-invites list (docs/specs/crew-invites.md I47, I48). The web recording console (cohost/cohost.js) the session page
// and the schedule dialog (app/session/session.js, app/schedule.js) all build them from here, so they cannot drift. Pure words first (node tests them: server/questions/test/invite-ui.test.js),
// then the DOM. Tokens only (shared/invite-ui.css); the email box is the shared people picker (shared/people-field.js) when it is loaded.
"use strict";
(function (root) {
  const ROLE_NAME = { operator: "Operator", moderator: "Moderator", presenter: "Presenter" };
  // One short line under the role choice; it changes with the role.
  const ROLE_HELP = { operator: "Runs the show with you. Two at most.", moderator: "Looks after questions and notes.", presenter: "Shows their screen. Not part of the crew." };
  const roleName = (r) => ROLE_NAME[r] || "Moderator";
  const roleHelp = (r) => ROLE_HELP[r] || "";
  const defaultRole = (roles) => ((roles || []).indexOf("moderator") >= 0 ? "moderator" : (roles || [])[0] || "");
  // After Send: { ok, text }. "Invite sent to <email>" only when the mail really went.
  const resultLine = (i, wanted) => {
    const email = (i && i.email) || "";
    if (i && i.mail === "sent") return { ok: true, text: "Invite sent to " + email };
    const why = !wanted ? "you chose not to send it" : i && i.mail === "failed" ? "the email did not go out" : i && i.mail === "needs_mail" ? "your Zoho Mail is not allowed yet" : "email is not set up on this server";
    return { ok: false, text: "Invite added. Email not sent: " + why };
  };
  // Send for several people at once: `done` = [{invite}], `failed` = [{email, error}]. One person reads exactly as resultLine.
  const resultLines = (done, failed, wanted) => {
    const sent = done.filter((i) => i.mail === "sent"), not = done.filter((i) => i.mail !== "sent"), out = [];
    if (sent.length) out.push(sent.length === 1 ? resultLine(sent[0], wanted).text : sent.length + " invites sent");
    if (not.length) out.push(not.length === 1 ? resultLine(not[0], wanted).text : not.length + " invites added. Emails not sent: " + resultLine(not[0], wanted).text.split("Email not sent: ")[1]);
    for (const f of failed) out.push(f.email + ": " + (f.error || "Couldn\u2019t invite. Try again."));
    return { tone: failed.length ? "err" : not.length ? "warn" : "ok", text: out.join("\n") };
  };
  const sendLabel = (n) => (n > 1 ? "Send " + n + " invites" : "Send invite");
  // What was typed or picked, as addresses; `bad` are the bits that are not one.
  const addresses = (text) => {
    const all = String(text || "").split(/[,;\s]+/).filter(Boolean), ok = (w) => /^[^@\s]+@[^@\s]+\.[^@\s.]+$/.test(w);
    return { emails: [...new Set(all.filter(ok).map((w) => w.toLowerCase()))], bad: all.filter((w) => !ok(w)) };
  };
  // "just now", "5 min ago", "2 hours ago", "3 days ago".
  const sentAgo = (at, now) => {
    const s = Math.max(0, Math.floor((now - at) / 1000));
    if (s < 45) return "just now";
    const m = Math.round(s / 60); if (m < 60) return m + " min ago";
    const h = Math.round(m / 60); if (h < 24) return h + (h === 1 ? " hour ago" : " hours ago");
    const d = Math.round(h / 24); return d + (d === 1 ? " day ago" : " days ago");
  };
  // The status of one invite: { label, tone: ok | plain | warn }.
  // `sessionState` is the server's: a pending invite of a session that never started (missed) reads Missed, of one that ran it reads Didn't join.
  const statusOf = (i, sessionState) => {
    if (i.state === "joined") return { label: i.recordingShared ? "Joined \u00B7 recording shared" : "Joined", tone: "ok" };
    if (i.state === "cancelled") return { label: "Cancelled", tone: "plain" };
    if (i.state === "missed") return i.recordingShared ? { label: "Recording shared", tone: "ok" } : { label: sessionState === "missed" ? "Missed" : "Didn\u2019t join", tone: "plain" };   // I49: the server says missed
    if (i.state === "expired") return { label: "Expired", tone: "warn" };
    if (i.mail === "sent") return { label: "Invited \u00B7 not joined yet", tone: "plain" };
    return { label: "Email not sent", tone: "warn" };
  };
  // "sent 5 min ago · by Ravi"
  const metaLine = (i, now) => [i.sentAt > 0 ? "sent " + sentAgo(i.sentAt, now) : "", i.by ? "by " + i.by : ""].filter(Boolean).join(" \u00B7 ");
  // Pending (not joined yet, still usable) apart from joined and from "Didn't join" (the session is over, nobody used the invite); revoked never come.
  const split = (list) => ({ pending: (list || []).filter((i) => i && (i.state === "pending" || i.state === "expired")), joined: (list || []).filter((i) => i && i.state === "joined"), missed: (list || []).filter((i) => i && i.state === "missed"), cancelled: (list || []).filter((i) => i && i.state === "cancelled") });
  // The actions a "Didn't join" row may offer: Share recording (the owner, a recording exists, not shared yet) and Remove. Never Resend.
  const missedActions = (i, rec) => ({ share: !!(rec && rec.available && rec.canShare) && !i.recordingShared, remove: true });
  // A presenter who joined gets no access by itself (S25): the owner may share the recording with them too.
  const joinedShare = (i, rec) => !!(i && i.state === "joined" && i.role === "presenter" && !i.recordingShared && rec && rec.available && rec.canShare);
  const initialsOf = (email) => { const t = String(email || "").split("@")[0].split(/[._\-+]+/).filter(Boolean); return (t[1] ? t[0][0] + t[1][0] : (t[0] || "?").slice(0, 2)).toUpperCase(); };
  const RESENT_MS = 3000;   // "Sent again" stays this long
  const words = { missedActions, joinedShare, ROLE_NAME, ROLE_HELP, roleName, roleHelp, defaultRole, resultLine, resultLines, sendLabel, addresses, sentAgo, statusOf, metaLine, split, initialsOf, RESENT_MS };

  const api = { words };
  if (typeof document !== "undefined") {
    const h = (tag, attrs, ...kids) => {
      const n = document.createElement(tag);
      for (const k in attrs || {}) { const v = attrs[k]; if (v === false || v == null) continue; if (k === "class") n.className = v; else if (v === true) n.setAttribute(k, ""); else n.setAttribute(k, v); }
      for (const c of kids.flat()) if (c != null && c !== false) n.append(c.nodeType ? c : document.createTextNode(String(c)));
      return n;
    };
    const DEF = { base: "btn", primary: "primary", ghost: "ghost", small: "small", danger: "danger" };
    const cls = (c, ...more) => [c.base, ...more].filter(Boolean).join(" ");

    // ---- The dialog form. opts: { roles: ["operator","moderator"] | ["presenter"] | all three, send(email, role, wanted) -> {status, body}, onSent(invite, wanted),
    //   onCancel(), copy(text), buttons? (class names), mailNote? (node), id? }. Returns { form, focus() }.
    // Crew roles sit in one segmented control; Presenter (not crew) sits after a divider in the same control, with its own help line.
    api.inviteForm = (opts) => {
      const c = Object.assign({}, DEF, opts.buttons || {}), roles = opts.roles || [], id = opts.id || "iu" + Math.random().toString(36).slice(2, 7);
      let role = defaultRole(roles), field = null, input = null;
      const slot = h("div");
      const help = h("p", { class: "iu-help", id: id + "H" });
      const msg = h("p", { class: "iu-msg", role: "status", "aria-live": "polite" });
      const res = h("div", { class: "iu-res", hidden: true });
      const chk = h("input", { type: "checkbox", id: id + "S", checked: true });
      const go = h("button", { type: "submit", class: cls(c, c.primary) }, "Send invite");
      const cancel = h("button", { type: "button", class: cls(c, c.ghost) }, "Cancel");
      cancel.addEventListener("click", () => opts.onCancel && opts.onCancel());
      let seg = null;
      const sync = () => { help.textContent = roleHelp(role); if (seg) seg.querySelectorAll(".iu-opt").forEach((b) => b.setAttribute("aria-checked", b.dataset.role === role ? "true" : "false")); };
      if (roles.length > 1) {
        const crew = roles.filter((r) => r !== "presenter"), pres = roles.filter((r) => r === "presenter");
        const btn = (r) => { const b = h("button", { type: "button", role: "radio", class: "iu-opt", "data-role": r, "aria-checked": "false" }, roleName(r)); b.addEventListener("click", () => { role = r; sync(); }); return b; };
        seg = h("div", { class: "iu-seg", role: "radiogroup", "aria-labelledby": id + "R" }, crew.map(btn), pres.length && crew.length ? h("span", { class: "iu-div", "aria-hidden": "true" }) : null, pres.map(btn));
      }
      const form = h("form", { class: "iu-form", novalidate: true },
        h("div", { class: "iu-f" }, h("label", { class: "iu-lab", for: id + "E" }, "People"), slot),
        seg ? h("div", { class: "iu-f" }, h("span", { class: "iu-lab", id: id + "R" }, "Role"), seg) : null,
        help, opts.mailNote || null,
        h("label", { class: "iu-chk" }, chk, " Email them the link"),
        msg, res, h("div", { class: "iu-btns" }, cancel, go));
      if (root.GreenroomPeopleField) { field = root.GreenroomPeopleField.create({ id: id + "E", label: "People", placeholder: "Add people by name or email", multi: true, onChange: () => { go.textContent = sendLabel(addresses(field ? field.value() : "").emails.length); } }); input = field.input; slot.append(field.root); }
      else { input = h("input", { class: "iu-input", id: id + "E", type: "email", autocomplete: "off", placeholder: "name@example.com" }); slot.append(input); }
      sync();
      form.addEventListener("submit", async (e) => {
        e.preventDefault();
        const a = addresses(field ? field.value() : input.value), wanted = chk.checked, done = [], failed = [];
        const err = (t) => { msg.textContent = t; msg.className = "iu-msg err"; input.focus(); };
        if (a.bad.length) return err("Pick " + a.bad.join(" ") + " from the list, or type the full email address.");
        if (!a.emails.length) return err("Type a name or an email address.");
        go.disabled = true; msg.textContent = "Sending\u2026"; msg.className = "iu-msg"; res.hidden = true;
        for (const email of a.emails) {   // one at a time: each is its own invite and its own mail
          const r = await opts.send(email, role, wanted);
          if (r && r.status === 200 && r.body && r.body.invite) done.push(r.body.invite); else failed.push({ email, error: r && r.body && r.body.error });
        }
        go.disabled = false;
        const out = resultLines(done, failed, wanted);
        msg.textContent = out.text; msg.className = "iu-msg " + out.tone;
        res.replaceChildren();
        const links = done.filter((i) => i.mail !== "sent" && i.link);   // not emailed: the link is the way to still get them in
        for (const i of links) {
          const link = h("input", { class: "iu-input mono", readonly: true, value: i.link, "aria-label": "Invite link for " + i.email });
          const cp = h("button", { type: "button", class: cls(c) }, "Copy link");
          cp.addEventListener("click", async () => { try { await (opts.copy ? opts.copy(i.link) : navigator.clipboard.writeText(i.link)); cp.textContent = "Copied"; } catch (_) { link.select(); } });
          res.append(h("div", { class: "iu-link" }, links.length > 1 ? h("b", null, i.email) : null, link, cp));
        }
        res.hidden = !links.length;
        const again = failed.map((f) => f.email).join(", ");   // who did not go through stays in the box
        if (field) { field.clear(); if (again) field.setValue(again); } else input.value = again;
        input.focus();
        if (done.length && opts.onSent) opts.onSent(done[done.length - 1], wanted);
      });
      return { form, focus: () => input.focus() };
    };

    // ---- The pending list: one row per invite. opts: { invites, sessionState?, recording ({available, canShare}), shareRecording(i), now(), canAct(i), resend(i) -> {status, body}, revoke(i) -> {status, body}, onChange(), buttons?, empty? }.
    // Pending first (Resend, Revoke with a confirm), then Joined (no actions). Joined people leave Pending by themselves: the same list, read again.
    api.inviteRows = (opts) => {
      const c = Object.assign({}, DEF, opts.buttons || {}), now = opts.now ? opts.now() : Date.now(), g = split(opts.invites), only = opts.only || "";
      const row = (i) => {
        const st = statusOf(i, opts.sessionState), acts = h("div", { class: "iu-acts" }), meta = metaLine(i, now);
        const say = h("span", { class: "iu-say", role: "status", "aria-live": "polite" });
        const li = h("li", { class: "iu-row", "data-state": i.state },
          h("span", { class: "iu-av", "aria-hidden": "true" }, initialsOf(i.email)),
          h("div", { class: "iu-who" }, h("b", null, i.email), h("span", { class: "iu-meta" }, h("span", { class: "iu-chip" }, roleName(i.role)), h("span", { class: "iu-st " + st.tone }, st.label), meta ? h("span", { class: "iu-ago" }, meta) : null)),
          acts, say);
        const shareBtn = () => {
          const sh = h("button", { type: "button", class: cls(c, c.small, c.primary) }, "Share recording");
          sh.addEventListener("click", async () => {
            sh.disabled = true; sh.textContent = "Sharing\u2026"; say.textContent = "";
            const r = await opts.shareRecording(i);
            if (r && r.status === 200) { if (opts.onChange) opts.onChange(); return; }
            sh.disabled = false; sh.textContent = "Share recording"; say.textContent = (r && r.body && r.body.error) || "Couldn\u2019t share it."; say.className = "iu-say err";
          });
          acts.append(sh);
        };
        if (i.state === "joined") {
          if ((!opts.canAct || opts.canAct(i)) && joinedShare(i, opts.recording) && opts.shareRecording) shareBtn();
          return li;
        }
        if (i.state === "missed" || i.state === "cancelled") {
          if (opts.canAct && !opts.canAct(i)) return li;
          if (i.state === "missed" && missedActions(i, opts.recording).share && opts.shareRecording) shareBtn();
          const rm = h("button", { type: "button", class: cls(c, c.small, c.ghost, "iu-revoke"), "aria-label": "Remove " + i.email + " from the list" }, "Remove");
          rm.addEventListener("click", async () => {
            rm.disabled = true; const r = await opts.revoke(i);
            if (r && r.status === 200) { if (opts.onChange) opts.onChange(); return; }
            rm.disabled = false; say.textContent = (r && r.body && r.body.error) || "Couldn\u2019t remove it."; say.className = "iu-say err";
          });
          acts.append(rm);
          return li;
        }
        if (!opts.canAct || opts.canAct(i)) {
          const again = h("button", { type: "button", class: cls(c, c.small, c.ghost) }, "Resend");
          const out = h("button", { type: "button", class: cls(c, c.small, c.ghost, "iu-revoke"), "aria-label": "Withdraw the invite for " + i.email }, "Revoke");
          again.addEventListener("click", async () => {
            again.disabled = true; again.textContent = "Sending\u2026"; say.textContent = ""; say.className = "iu-say";
            const r = await opts.resend(i);
            if (r && r.status === 200) { again.textContent = "Sent again"; again.classList.add("done"); say.textContent = ""; setTimeout(() => opts.onChange && opts.onChange(), RESENT_MS); return; }
            again.disabled = false; again.textContent = "Resend"; say.textContent = (r && r.body && r.body.error) || "Couldn\u2019t send it again."; say.className = "iu-say err";
            if (r && r.status === 429 && r.body && r.body.retryAfter) { again.disabled = true; setTimeout(() => { again.disabled = false; say.textContent = ""; }, r.body.retryAfter * 1000); }
          });
          out.addEventListener("click", () => {
            const keep = h("button", { type: "button", class: cls(c, c.small, c.ghost) }, "Keep");
            const yes = h("button", { type: "button", class: cls(c, c.small, c.danger) }, "Withdraw");
            const ask = h("span", { class: "iu-ask" }, "Withdraw this invite?", keep, yes);
            acts.replaceChildren(ask); yes.focus();
            keep.addEventListener("click", () => { acts.replaceChildren(again, out); out.focus(); });
            yes.addEventListener("click", async () => {
              yes.disabled = true; const r = await opts.revoke(i);
              if (r && r.status === 200) { if (opts.onChange) opts.onChange(); return; }
              yes.disabled = false; say.textContent = (r && r.body && r.body.error) || "Couldn\u2019t withdraw it."; say.className = "iu-say err";
            });
          });
          acts.append(again, out);
        }
        return li;
      };
      const group = (title, list) => list.length ? [h("h4", { class: "iu-grp" }, title + " (" + list.length + ")"), h("ul", { class: "iu-list" }, list.map(row))] : [];
      const box = h("div", { class: "iu-rows" }, group("Pending", g.pending), only === "pending" ? [] : group("Joined", g.joined), group(opts.sessionState === "missed" ? "Missed" : "Didn\u2019t join", g.missed), group("Cancelled", g.cancelled));
      if (!g.pending.length && !g.missed.length && !g.cancelled.length && (only === "pending" || !g.joined.length) && opts.empty) box.append(h("p", { class: "iu-none" }, opts.empty));
      return box;
    };
  }
  if (typeof module !== "undefined" && module.exports) module.exports = api; else root.GreenroomInviteUI = api;
})(typeof window !== "undefined" ? window : globalThis);
