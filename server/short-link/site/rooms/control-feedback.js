// The Feedback panel of the control page: the lines, the box while a take runs, and editing or deleting a line.
(function () {
  "use strict";
  window.RoomsFeedback = ({ el, net, R, m, uid, app, draw, say, seat, gone }) => {
    let draft = "", noteBusy = false, editing = null;
    // The service calls a line a note; a person reads Feedback.
    const words = (e) => String(e || "That did not go through.").replace("A note is", "Feedback is").replace("Type the note first.", "Write something first.").replace("600 notes", "600 pieces of feedback").replace(/(That|this) note/, "$1 line");

    // A line of feedback. Its writer and the owner can edit it where it stands, or delete it (asked first).
    function noteRow(n) {
      const button = (words, cls, onclick, key, off) => el("button", { type: "button", class: cls, "data-key": key + n.id, disabled: !!off, onclick }, words);
      if (editing && editing.id === n.id) {
        const box = el("input", { type: "text", maxlength: "2000", "aria-label": "Edit feedback", "data-key": "edit" + n.id, enterkeyhint: "done" });
        box.value = editing.text; box.disabled = editing.busy;
        box.oninput = (ev) => { editing.text = ev.target.value; };
        box.onkeydown = (ev) => { if (ev.key === "Enter" && !ev.isComposing) { ev.preventDefault(); saveEdit(); } else if (ev.key === "Escape") { ev.stopPropagation(); editing = null; draw(); } };
        return el("div", { class: "box" }, el("div", { class: "noterow edit" }, box),
          el("div", { class: "acts" }, button("Save", "primary", saveEdit, "save", editing.busy), button("Cancel", "text", () => { editing = null; draw(); }, "keep")));
      }
      return el("div", { class: "box note" }, el("p", {}, n.text), el("p", { class: "faint" }, n.by), n.can && el("div", { class: "acts" },
        button("Edit", "text", () => { editing = { id: n.id, text: n.text, base: n.base, busy: false }; draw(); const box = app.querySelector(".noterow.edit input"); if (box) box.focus(); }, "change"),
        button("Delete", "text", () => askDelete(n), "delete")));
    }
    const changed = (r) => {
      if (r.status === 200 && r.body.record) { m.notes = R.note(m.notes, r.body.record); return true; }
      if (r.status === 409 && r.body.current) m.notes = R.note(m.notes, r.body.current);
      if (!gone(r)) say(words(r.body.error));
      return false;
    };
    async function saveEdit() {
      const was = editing, text = was && was.text.trim();
      if (!was || was.busy || !text) return;
      was.busy = true; draw();
      const r = await net.note(seat(), { cid: uid(), text, base: was.base }, was.id);
      was.busy = false;
      // Somebody changed it meanwhile: what was typed stays, and the next Save goes over theirs.
      if (changed(r)) editing = null; else if (r.status === 409 && r.body.current) was.base = r.body.current.editedAt || null;
      draw();
    }
    function askDelete(n) {
      window.RoomsDraw.ask(el, { title: "Delete this feedback?", text: n.text.length > 120 ? n.text.slice(0, 119) + "\u2026" : n.text, presses: [{ words: "Delete", kind: "destructive" }, { words: "Cancel", kind: "wayOut" }] },
        async () => { changed(await net.note(seat(), { cid: uid(), deleted: true }, n.id)); draw(); });
    }

    async function sendNote() {
      const text = draft.trim();
      if (!text || noteBusy) return;
      // The box empties at once and keeps the typing; a line that did not go is put back.
      noteBusy = true; draft = ""; draw();
      const r = await net.note(seat(), { cid: uid(), text });
      noteBusy = false;
      if (gone(r)) return;
      if ((r.status === 200 || r.status === 201) && r.body.record) m.notes = R.note(m.notes, r.body.record);
      else { draft = draft ? text + "\n" + draft : text; say("Not sent. " + (r.body.error === "not_recording" ? "The recording isn\u2019t running, so that wasn\u2019t kept." : words(r.body.error))); }
      draw();
    }

    function body(p) {
      const input = p.canWrite && el("textarea", { maxlength: "2000", placeholder: "Write feedback", "aria-label": "Feedback at this moment", "data-key": "note" });
      const send = input && el("button", { type: "button", "data-key": "sendnote" });
      if (input) { input.value = draft; window.GrComposer.make({ field: input, send, submit: sendNote, typed: (text) => { draft = text; } }); }
      // The box stays at the foot of the card; the lines scroll above it.
      return { body: [p.empty && el("p", { class: "said" }, p.empty), p.hint && el("p", { class: "faint" }, p.hint), p.rows.map(noteRow)], foot: input && el("div", { class: "noterow say grc-row" }, input, send) };
    }
    // What makes the panel worth drawing again, besides the lines.
    const sig = () => [noteBusy, editing && [editing.id, editing.busy]];
    return { body, sig };
  };
})();
