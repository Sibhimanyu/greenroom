// The timeline under the picture: Tasks (only when the take has them), Marks and Voices, one playhead, pointer and keyboard.
"use strict";
(function () {
  const S = window.GreenroomSignin, P = window.LabPlayerRules, el = S.el;
  const pct = (f) => (f * 100).toFixed(3) + "%";

  // o: {total, tasks, notes, voices, seek(ms)} -> {node, update(ms)}
  window.LabTimeline = (o) => {
    const total = o.total;
    const heads = [];
    const head = () => { const h = el("span", { class: "rp-head", "aria-hidden": "true" }); heads.push(h); return h; };
    const lane = (name, cls, ...kids) => el("div", { class: "rp-lane " + cls }, el("span", { class: "rp-lname" }, name), el("div", { class: "rp-trk" }, ...kids, head()));
    const press = (b, ms) => { b.addEventListener("click", (e) => { e.stopPropagation(); o.seek(ms); }); b.addEventListener("pointerdown", (e) => e.stopPropagation()); return b; };

    const node = el("div", { class: "rp-lanes" });
    let taskNodes = [];
    if (o.tasks.length) {
      taskNodes = o.tasks.map((t) => {
        const b = el("button", { type: "button", class: "rp-task", "aria-label": "Task " + t.no + ", " + t.name + ", from " + P.clock(t.ms) },
          el("span", { class: "full", "aria-hidden": "true" }, t.no + ". " + t.name), el("span", { class: "short", "aria-hidden": "true" }, "Task " + t.no));
        b.style.left = pct(P.fraction(t.ms, total));
        b.style.width = "calc(" + pct(P.fraction(t.end - t.ms, total)) + " - 4px)";
        return press(b, t.ms);
      });
      node.append(lane("Tasks", "tasks", ...taskNodes));
    }
    if (o.notes.length) {
      node.append(lane("Marks", "marks", el("span", { class: "rp-line", "aria-hidden": "true" }), ...o.notes.map((n) => {
        const b = el("button", { type: "button", class: "rp-mark tag-" + n.tag, "aria-label": n.name + " at " + P.clock(n.ms) + (n.text ? ": " + n.text : ""), title: P.clock(n.ms) + " " + n.name });
        b.style.left = pct(P.fraction(n.ms, total));
        return press(b, P.jumpTo(n.ms));
      })));
    } else node.append(lane("Time", "marks", el("span", { class: "rp-line", "aria-hidden": "true" })));
    if (o.voices.length) {
      node.append(lane("Voices", "voices", ...o.voices.map((v) => {
        const s = el("span", { class: "rp-voice", "aria-hidden": "true" });
        s.style.left = pct(P.fraction(v.ms, total));
        s.style.width = pct(Math.max(0.004, P.fraction(Math.min(v.end, total) - v.ms, total)));
        return s;
      })));
    }

    // The place in the recording as one slider over the tracks, for the keyboard and a screen reader.
    const slider = el("div", { class: "rp-slider", role: "slider", tabindex: "0", "aria-label": "Position in the recording", "aria-valuemin": "0", "aria-valuemax": String(Math.round(total / 1000)) });
    node.append(slider);
    let now = 0;
    slider.addEventListener("keydown", (e) => {
      const to = { ArrowLeft: now - 5000, ArrowDown: now - 5000, ArrowRight: now + 5000, ArrowUp: now + 5000, PageDown: now - 30000, PageUp: now + 30000, Home: 0, End: total }[e.key];
      if (to === undefined || e.metaKey || e.ctrlKey || e.altKey) return;
      e.preventDefault(); e.stopPropagation(); o.seek(P.clamp(to, 0, total));
    });

    const at = (x) => { const r = slider.getBoundingClientRect(); return P.clamp((x - r.left) / (r.width || 1), 0, 1) * total; };
    let drag = false;
    node.addEventListener("pointerdown", (e) => {
      const r = slider.getBoundingClientRect();
      if (e.button !== 0 || e.clientX < r.left - 6) return;
      drag = true; node.setPointerCapture(e.pointerId); o.seek(at(e.clientX)); e.preventDefault();
    });
    node.addEventListener("pointermove", (e) => { if (drag) o.seek(at(e.clientX)); });
    const done = () => { drag = false; };
    node.addEventListener("pointerup", done); node.addEventListener("pointercancel", done);

    let task = -1;
    return {
      node,
      update(ms) {
        now = ms;
        const left = pct(P.fraction(ms, total));
        for (const h of heads) h.style.left = left;
        const sec = String(Math.round(ms / 1000));
        if (slider.getAttribute("aria-valuenow") !== sec) { slider.setAttribute("aria-valuenow", sec); slider.setAttribute("aria-valuetext", P.clock(ms) + " of " + P.clock(total)); }
        // By its place in the list, not its number: numbers can have gaps or repeat (LW9).
        const i = o.tasks.indexOf(P.taskAt(o.tasks, ms));
        if (i !== task) {
          task = i;
          taskNodes.forEach((n, k) => { n.classList.toggle("now", k === i); if (k === i) n.setAttribute("aria-current", "step"); else n.removeAttribute("aria-current"); });
        }
      },
    };
  };
})();
