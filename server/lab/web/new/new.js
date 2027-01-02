// /new/ creating a lab in three steps: name it, add a laptop, add people (screens 2a to 2d). The third adds admins and can be skipped.
// Reached by a create link only (LA11), /new/#<link>; no other page leads here. Closed half-way, what is left is done in Admin.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, U = window.LabUI, L = window.LabRules, el = S.el;
  const STEPS = ["Name it", "Add a laptop", "Add admins"];
  const FAILS = "This link does not work. Ask for a new one.";

  // The link leaves the address at once, before anything is asked of anyone, and is kept in this tab for the way through signing in.
  const KEEP = "lab.create";
  const store = (value) => { try { if (value === undefined) return sessionStorage.getItem(KEEP) || ""; if (value) sessionStorage.setItem(KEEP, value); else sessionStorage.removeItem(KEEP); } catch (_) {} return ""; };
  let link = location.hash.slice(1);
  if (link) store(link);
  if (location.hash || location.search) history.replaceState(null, "", "/new/");
  link = link || store();

  async function start() {
    const ctx = await Sh.boot({ page: "new", title: "Create a lab", nav: "", lab: () => "" });
    const c = ctx.content;
    c.classList.add("lb-page", "lb-new");
    let lab = null, joining = null;
    const fails = () => { ctx.setTitle("This link does not work"); c.replaceChildren(U.empty("laptop", FAILS, "", U.link("Back to the labs", "/", "soft"))); };

    const steps = (n) => el("ol", { class: "lb-steps", "aria-label": "Steps" }, ...STEPS.map((t, i) => el("li", { class: i === n ? "cur" : i < n ? "done" : "", "aria-current": i === n ? "step" : null },
      el("b", { "aria-hidden": "true" }, i < n ? U.icon("check") : String(i + 1)), el("span", null, t), i < n ? el("span", { class: "sr" }, ", done") : null)));
    function show(n, body) {
      if (joining) { joining.stop(); joining = null; }
      c.replaceChildren(steps(n), body);
    }

    function name() {
      const input = el("input", { class: "field", type: "text", maxlength: "80", id: "labname", autocomplete: "off", value: lab ? lab.name : "" });
      const msg = el("p", { class: "msg", role: "alert" });
      const go = el("button", { class: "btn primary", type: "submit" }, lab ? "Continue" : "Create lab");
      const f = el("form", { novalidate: true, class: "lb-narrow" }, el("label", { class: "label", for: "labname" }, "Lab name"), input, el("p", { class: "lb-sub" }, "You will be its owner."), msg,
        el("div", { class: "lb-foot" }, U.link("Back", "/", "ghost"), go));
      f.addEventListener("submit", async (e) => {
        e.preventDefault();
        const value = input.value.trim();
        msg.className = "msg err";
        if (!value) { msg.textContent = "Give the lab a name."; input.focus(); return; }
        go.disabled = true;
        const r = lab && value === lab.name ? { status: 200, body: lab } : await U.call(ctx.me, lab ? "/" + U.enc(lab.place) : "", lab ? "PATCH" : "POST", lab ? { name: value } : { name: value, link });
        go.disabled = false;
        if (r.status === 403 && r.body.code === "link") return fails();
        if (r.status !== 200) { msg.textContent = r.status === 429 && r.body.code === "too_many" ? r.body.error : U.why(r, "Couldn’t save the lab."); return; }
        lab = { place: r.body.place, name: r.body.name, role: "owner" };
        store("");
        laptop();
      });
      show(0, el("div", null, el("div", { class: "lb-mid-head spaced" }, el("h1", null, "Name your lab"), el("p", { class: "lb-muted" }, "People you invite, and people who ask to use it, see this name.")), f));
      input.focus();
    }

    function laptop() {
      joining = null;
      const body = el("div", { class: "lb-narrow wide" });
      show(1, body);
      joining = window.LabJoin.create({
        me: ctx.me, lab, first: true,
        foot: () => el("div", { class: "lb-foot" }, U.btn("Back", "ghost", name), U.btn("Add a laptop later", "ghost", people)),
        done: () => [U.btn("Continue", "primary", people)],
      });
      body.append(joining.node);
    }

    async function people() {
      const list = el("ul", { class: "lb-rows" });
      const done = U.link("Skip", "/admin/?place=" + U.enc(lab.place) + "&tab=laptops", "primary");
      const adder = window.LabPeople.adder({ me: ctx.me, place: lab.place, added: (p, mail, words) => { Sh.toast(words, mail === "not_sent"); load(); adder.field.focus(); } });
      show(2, el("div", null, el("div", { class: "lb-mid-head" }, el("h1", null, "Add admins"),
        el("p", { class: "lb-muted" }, "An admin can manage the lab’s laptops, people and bookings, and use any free laptop."),
        el("p", { class: "lb-muted" }, "People who want to use the laptops ask for a time, or an admin schedules one for them.")),
        el("div", { class: "lb-narrow mid" }, adder.form, list, el("div", { class: "lb-foot" }, U.btn("Back", "ghost", laptop), done))));
      async function load() {
        const r = await U.call(ctx.me, "/" + U.enc(lab.place) + "/people");
        if (r.status !== 200) return list.replaceChildren(el("li", null, U.notice(U.why(r, "Couldn’t load the people."), true)));
        const admins = (r.body.people || []).filter((p) => p.role === "admin" || p.offered === "admin");
        done.textContent = admins.length ? "Done" : "Skip";
        list.replaceChildren(...admins.map((p) => el("li", { class: "lb-row lb-person short" }, U.avatar(p.name, p.email), U.named(L.person(p), p.name ? p.email : ""),
          U.tag(p.offered === "admin" ? "Asked to be admin" : "Admin"),
          U.btn("Remove", "white small", (b) => U.confirm({
            title: "Remove this person?", words: L.person(p) + " loses access at once.", yes: "Remove", opener: b,
            run: async () => {
              const x = await U.call(ctx.me, "/" + U.enc(lab.place) + "/people/" + U.enc(p.email), "DELETE");
              if (x.status !== 200 && x.status !== 404) return U.why(x, "Couldn’t remove them.");
              await load(); return "";
            },
          }), { "aria-label": "Remove " + L.person(p) }))));
      }
      load();
    }

    async function check() {
      if (!link) return fails();
      const r = await U.call(ctx.me, "/link", "POST", { link });
      if (r.status !== 200) return c.replaceChildren(U.failed(r, "the link", check));
      if (!r.body.good) return fails();
      name();
    }
    check();
  }
  start();
})();
