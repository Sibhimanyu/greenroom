// The email box with the Admin / Host choice and Add: the third step of a new lab, and "Add person".
// LabPeople.adder({me, place, owner, added(person, mail)}) -> {form, field, submit}
"use strict";
(function () {
  const S = window.GreenroomSignin, U = window.LabUI, el = S.el;
  const sent = (mail) => (mail === "not_sent" ? " The email to them could not be sent." : "");

  function adder(o) {
    const field = window.GreenroomPeopleField.create({ id: "lb-email", label: "Email", placeholder: "Name or address" });
    // Only the owner chooses admins (CR28).
    const role = U.seg("Role", o.owner ? [{ value: "admin", label: "Admin" }, { value: "host", label: "Host" }] : [{ value: "host", label: "Host" }], "host");
    const msg = el("p", { class: "msg", role: "alert" });
    const add = el("button", { class: "btn primary", type: "submit" }, "Add");
    const form = el("form", { novalidate: true, class: "lb-adder" }, el("label", { class: "label", for: "lb-email" }, "Email"), el("div", { class: "line" }, field.root, role.node, add), msg);
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      const email = field.value().trim();
      msg.className = "msg err";
      if (!/^[^\s@,]+@[^\s@,]+\.[^\s@,]+$/.test(email)) { msg.textContent = "Type one email address."; return; }
      msg.textContent = ""; add.disabled = true;
      const r = await U.call(o.me, "/" + U.enc(o.place) + "/people", "POST", { email, role: role.value(), laptops: [], until: 0 });
      add.disabled = false;
      if (r.status !== 200) { msg.textContent = r.status === 409 && r.body.code === "already" ? email + " already has access." : U.why(r, "Couldn’t add them."); return; }
      field.clear();
      const p = r.body.person || { email };
      o.added(p, r.body.mail, (p.name || p.email) + (p.offered === "admin" ? " is asked to be an admin." : " is added.") + sent(r.body.mail));
    });
    return { form, field, msg };
  }
  window.LabPeople = { adder, sent };
})();
