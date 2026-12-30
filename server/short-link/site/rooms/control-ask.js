// "Add a question" at the foot of the Questions panel: an Operator's or a Moderator's own, or one put in for somebody who
// asked out loud. The shared writing box (composer.js), and a second line for who asked it, there while the box has the
// keyboard or words (look-card.css). The words stay until the service says it has the question.
(function () {
  "use strict";
  const LONGEST = 280, NEAR = 40;   // the audience page's (appsail/rules.js)
  window.RoomsAskBox = ({ el, net, R, uid, draw, seat, gone }) => {
    let text = "", name = "", busy = false, problem = "", sent = null;   // sent: the words last tried, and their id

    const left = (value) => { const n = LONGEST - value.trim().length; return n <= NEAR ? n + " left" : ""; };
    const words = (r) => (r.status === 0 ? "Check your connection." : r.body.error === "not_recording" ? "That works while recording." : r.body.error || "That did not go through.");

    async function add(off) {
      const asked = text.trim(), by = name.trim();
      if (!asked || busy || off) return;
      // The same words again are the same question: a lost answer and a second try add one.
      if (!sent || sent.text !== asked || sent.name !== by) sent = { cid: uid(), text: asked, name: by };
      const trying = sent, was = text, wasName = name;
      busy = true; problem = ""; draw();
      const r = await net.question(seat(), Object.assign({ action: "add", cid: trying.cid, text: asked }, by ? { name: by } : {}));
      busy = false;
      if (gone(r)) return;
      if (r.status === 200 || r.status === 201) {
        sent = null;
        if (text === was) text = "";
        if (name === wasName) name = "";
      } else problem = "Not added. " + words(r);
      draw();
    }

    function foot(p) {
      if (!p.ask) return null;
      const off = p.ask.off;
      const field = el("textarea", { maxlength: String(LONGEST), placeholder: "Add a question", "aria-label": "Add a question", "data-key": "ask" });
      const send = el("button", { type: "button", "data-key": "sendask", disabled: busy || off, "aria-busy": busy ? "true" : null });
      const count = el("p", { class: "faint askleft", "data-key": "askleft", role: "status" }, left(text));
      const who = el("input", { type: "text", class: "askname", maxlength: "40", placeholder: "Asked by (optional)", "aria-label": "Asked by (optional)", "data-key": "askname", enterkeyhint: "send", autocomplete: "off" });
      field.value = text; who.value = name;
      // Only the count and the class follow the typing: the box itself is never redrawn under the fingers.
      const typed = (ev) => {
        const box = ev && ev.target && ev.target.closest(".askbox");
        if (!box) return;
        box.classList.toggle("has", !!(text || name));
        box.querySelector(".askleft").textContent = left(text);
      };
      window.GrComposer.make({ field, send, submit: () => add(off), typed: (value) => { text = value; } });
      const plain = field.oninput;
      field.oninput = (ev) => { plain(ev); typed(ev); };
      who.oninput = (ev) => { name = ev.target.value; typed(ev); };
      who.onkeydown = (ev) => { if (ev.key === "Enter" && !ev.isComposing) { ev.preventDefault(); add(off); } };
      return el("div", { class: "askbox" + (text || name ? " has" : "") },
        problem && el("p", { class: "askfail", role: "alert", "data-key": "askfail" }, problem), count,
        el("div", { class: "noterow say grc-row", "data-key": "askrow" }, field, send), who);
    }
    // What makes the panel worth drawing again, besides the list.
    const sig = () => [busy, problem];
    return { foot, sig };
  };
})();
