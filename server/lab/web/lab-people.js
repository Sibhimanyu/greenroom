// The email box and Add, which asks somebody to be an admin: the third step of a new lab, and "Add admin". Only the owner has it (CR28).
// Nobody is added as a host: a booking makes one (LA9).
// LabPeople.adder({me, place, added(person, mail, words)}) -> {form, field, msg}
"use strict";
(function () {
  const S = window.GreenroomSignin, U = window.LabUI, el = S.el;
  const sent = (mail) => (mail === "not_sent" ? " The email to them could not be sent." : "");

  function adder(o) {
    const field = window.GreenroomPeopleField.create({ id: "lb-email", label: "Email", placeholder: "Name or address" });
    const msg = el("p", { class: "msg", role: "alert" });
    const add = el("button", { class: "btn primary", type: "submit" }, "Add");
    const form = el("form", { novalidate: true, class: "lb-adder" }, el("label", { class: "label", for: "lb-email" }, "Email"), el("div", { class: "line" }, field.root, add), msg);
    form.addEventListener("submit", async (e) => {
      e.preventDefault();
      const email = field.value().trim();
      msg.className = "msg err";
      if (!/^[^\s@,]+@[^\s@,]+\.[^\s@,]+$/.test(email)) { msg.textContent = "Type one email address."; return; }
      msg.textContent = ""; add.disabled = true;
      const r = await U.call(o.me, "/" + U.enc(o.place) + "/people", "POST", { email, role: "admin" });
      add.disabled = false;
      if (r.status !== 200) { msg.textContent = r.status === 409 && r.body.code === "already" ? email + " is already an admin, or has been asked." : U.why(r, "Couldn’t add them."); return; }
      field.clear();
      const p = r.body.person || { email };
      o.added(p, r.body.mail, (p.name || p.email) + " is asked to be an admin." + sent(r.body.mail));
    });
    return { form, field, msg };
  }
  window.LabPeople = { adder, sent };
})();
