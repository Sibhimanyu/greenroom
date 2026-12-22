// The timeline under the session video (docs/specs/session-timeline.md). Draws a ruler, a playhead and lanes (Clips, Questions, Notes, Reactions) from the
// model AppRules.buildModel makes; every decision (where an item sits, stacking, relations, zoom, stepping) is in rules.js, tested under node.
// This file only draws and listens. It never talks to the player: the page gives it callbacks.
//   const tl = GreenroomTimeline.create({ seek(sec), toggle(), playSection(start, end), onSelect(ref, mark), onUnplacedClick?, canSeek })
//   Sections (docs/specs/sections.md): a first lane of named blocks. With cb.canEditSections the blocks have drag handles on both edges (cb.sectionMove(id, edge, sec)),
//   a double click renames (cb.sectionAct("rename", item)) and the detail panel under the lanes carries cb.sectionActions(item) (Rename, Assign, Remove, Share).
//   cb.barExtra() may return a node for the toolbar ("New section at the playhead").
//   tl.el  tl.setModel(model, reactions)  tl.setTime(sec)  tl.select(ref, mark)  tl.selected()
"use strict";
(function () {
  const R = window.AppRules, el = window.GreenroomSignin.el;
  const LANE_KIND = { sections: "section", clips: "clip", questions: "question", notes: "note" };

  function create(cb) {
    let model = null, reactions = null, t = 0, sel = null, selMark = null, hidden = [], zoom = 1, dragging = false, hoverT = null, lastSeek = 0;
    const root = el("section", { class: "panel tl", "aria-label": "Timeline of the session" });
    const bar = el("div", { class: "tl-bar" });
    const body = el("div", { class: "tl-body" });
    const labels = el("div", { class: "tl-labels", "aria-hidden": "true" });
    const scroller = el("div", { class: "tl-scroll", tabindex: "0", role: "group", "aria-label": "Timeline. Left and right arrows or J and L step between items, Space or K plays and pauses, plus and minus zoom, zero fits." });
    const track = el("div", { class: "tl-track" });
    const detail = el("div", { class: "tl-detail", "aria-live": "polite" });
    const foot = el("p", { class: "tl-foot" });
    const say = el("p", { class: "sr", role: "status", "aria-live": "polite" });
    scroller.append(track);
    body.append(labels, scroller);
    root.append(bar, body, detail, foot, say);

    const dur = () => (model ? model.duration : 60);
    const px = () => track.clientWidth || scroller.clientWidth || 600;
    const pct = (sec) => (sec / dur()) * 100;
    const timeFromEvent = (e) => { const r = track.getBoundingClientRect(); return Math.max(0, Math.min(dur(), ((e.clientX - r.left) / r.width) * dur())); };
    const view = () => { const w = px(), vis = scroller.clientWidth / w; const start = (scroller.scrollLeft / w) * dur(); return { start, end: start + vis * dur() }; };
    const applyZoom = (v) => {
      zoom = Math.max(1, dur() / (v.end - v.start));
      track.style.width = zoom * 100 + "%";
      render();
      scroller.scrollLeft = (v.start / dur()) * px();
    };
    const zoomBy = (factor, center) => applyZoom(R.zoomView(view(), dur(), factor, center === undefined ? t : center));

    // ---- the toolbar: lane switches, zoom, the time
    function drawBar() {
      const hasSections = model.items.some((x) => x.kind === "section");
      const sw = R.LANES.filter((l) => l.id === "reactions" ? reactions && reactions.top > 0 : l.id === "sections" ? hasSections : true).map((l) => {
        const count = l.id === "reactions" ? reactions.bins.reduce((a, b) => a + b.n, 0) : model.placed.filter((x) => x.kind === LANE_KIND[l.id]).length;
        const on = !hidden.includes(l.id);
        const b = el("button", { type: "button", class: "chip lane-" + l.id + (on ? " on" : ""), "aria-pressed": on ? "true" : "false", title: (on ? "Hide " : "Show ") + l.label.toLowerCase() }, el("i", { class: "sw", "aria-hidden": "true" }), l.label, el("span", { class: "n" }, String(count)));
        b.addEventListener("click", () => { hidden = on ? hidden.concat(l.id) : hidden.filter((x) => x !== l.id); render(); });
        return b;
      });
      const mk = (label, text, fn, disabled) => { const b = el("button", { type: "button", class: "zbtn", "aria-label": label, title: label, disabled: disabled ? true : null }, text); b.addEventListener("click", fn); return b; };
      const z = el("div", { class: "zoom", role: "group", "aria-label": "Zoom" },
        mk("Zoom out", "−", () => zoomBy(1 / 2), zoom <= 1), mk("Fit the whole video", "Fit", () => applyZoom(R.fitView(dur())), zoom <= 1), mk("Zoom in around the playhead", "+", () => zoomBy(2), dur() / zoom <= R.MIN_VIEW + 0.01));
      const extra = cb.barExtra ? cb.barExtra() : null;
      bar.replaceChildren(el("div", { class: "lanes-on", role: "group", "aria-label": "Show lanes" }, ...sw), ...(extra ? [extra] : []), z, el("span", { class: "tl-time mono", "aria-hidden": "true" }, R.clock(t) + " / " + R.clock(dur())));
    }

    // ---- the ruler, the lanes, the playhead
    function render() {
      if (!model) return;
      drawBar();
      const v = R.fitView(dur());
      const pinSec = (16 / px()) * dur();
      track.replaceChildren();
      labels.replaceChildren();
      // the ruler
      const ruler = el("div", { class: "tl-ruler", "data-scrub": "1" });
      const { ticks } = R.rulerTicks({ start: 0, end: dur() }, Math.max(4, Math.floor(px() / 90)));
      for (const k of ticks) ruler.append(el("span", { class: "tick", style: "left:" + pct(k.t) + "%" }, k.label));
      track.append(ruler);
      labels.append(el("div", { class: "tl-lab ruler" }, ""));
      const marks = R.laneMarks(model, hidden);
      const active = new Set(R.activeAt(model, t));
      for (const lane of R.LANES) {
        if (hidden.includes(lane.id)) continue;
        if (lane.id === "reactions") {
          if (!reactions || !(reactions.top > 0)) continue;
          const row = el("div", { class: "tl-lane heat", "data-scrub": "1" });
          for (const b of reactions.bins) {
            if (!b.n) continue;
            const c = el("button", { type: "button", class: "bin", style: "left:" + pct(b.start) + "%;width:" + (pct(b.end) - pct(b.start)) + "%;--h:" + Math.round(18 + b.h * 82) + "%", title: R.plural(b.n, "reaction") + " around " + R.clock(b.start), "aria-label": R.plural(b.n, "reaction") + " around " + R.clock(b.start) });
            c.addEventListener("click", (e) => { e.stopPropagation(); go(b.start, null); });
            row.append(c);
          }
          track.append(row); labels.append(el("div", { class: "tl-lab", style: "height:var(--lane-h,40px)" }, lane.label));
          continue;
        }
        const mine = marks.filter((m) => m.lane === lane.id);
        const pack = R.packRows(mine, pinSec);
        const row = el("div", { class: "tl-lane lane-" + lane.id, "data-scrub": "1", style: "--rows:" + pack.rows });
        for (const m of mine) {
          const isRange = m.end !== null;
          const sec = isRange ? R.spanLabel(m.start, m.end) : R.clock(m.start);
          const what = m.kind === "clip" ? m.text : m.kind === "section" ? "Section: " + m.text : (m.kind === "question" ? (m.part === "ask" ? "Question asked: " : "Question on screen: ") : isRange ? "Feedback section: " : "Feedback: ") + R.snip(m.text, 60);
          const b = el("button", { type: "button", class: "mk " + m.kind + " " + m.part + (m.faded ? " faded" : "") + (m.ref === sel ? " sel" : "") + (active.has(m.ref) ? " act" : ""), "data-ref": m.ref,
            style: "left:" + pct(m.start) + "%;" + (isRange ? "width:" + (pct(m.end) - pct(m.start)) + "%;" : "") + "--r:" + pack.at.get(m.ref + "|" + m.start), title: what + " (" + sec + ")", "aria-label": what + ", " + sec, "aria-pressed": m.ref === sel ? "true" : "false" },
            isRange ? el("span", { class: "tx" }, m.kind === "question" ? R.snip(m.text, 40) : m.text) : null);
          if (m.kind === "section") {
            b.classList.add("tone" + (m.tone || 0));
            if (cb.canEditSections && isRange) { for (const edge of ["start", "end"]) { const hd = el("span", { class: "h " + edge, "aria-hidden": "true", title: "Drag to move the " + edge }); hd.addEventListener("pointerdown", (e) => startEdge(e, m, edge, b, hd)); b.append(hd); } }
            if (cb.canEditSections) b.addEventListener("dblclick", (e) => { e.stopPropagation(); const it = model.items.find((x) => x.ref === m.ref); if (it && cb.sectionAct) cb.sectionAct("rename", it); });
          }
          b.addEventListener("click", (e) => { e.stopPropagation(); pick(m.ref, { start: m.start, end: m.end, part: m.part }); });
          // a pointer drag that starts on a bar still scrubs (pointerdown on the lane, not the mark, starts a scrub)
          row.append(b);
        }
        track.append(row); labels.append(el("div", { class: "tl-lab", style: "height:calc(var(--row,28px) * " + pack.rows + " + 12px)" }, lane.label));
      }
      track.append(el("div", { class: "tl-head", style: "left:" + pct(t) + "%" }, el("i", { class: "knob" })), el("div", { class: "tl-hover", hidden: true }, el("span", null)));
      const none = !model.placed.length && !(reactions && reactions.top > 0);
      if (none) track.append(el("p", { class: "tl-none" }, "Nothing in this session has a place in the video yet."));
      const n = model.unplaced.length + (reactions && reactions.unplaced ? 1 : 0);
      foot.textContent = n ? (model.unplaced.length ? R.plural(model.unplaced.length, "item") + " can’t be placed on the video; " + (model.unplaced.length === 1 ? "it is" : "they are") + " in the lists with the time of day. " : "") + (reactions && reactions.unplaced ? R.plural(reactions.unplaced, "reaction") + " came when nothing was recording." : "") : "";
      foot.hidden = !n;
      drawDetail();
    }
    function moveHead() {
      const h = track.querySelector(".tl-head"); if (h) h.style.left = pct(t) + "%";
      const a = new Set(R.activeAt(model, t));
      for (const m of track.querySelectorAll(".mk")) m.classList.toggle("act", a.has(m.dataset.ref));
      const tm = bar.querySelector(".tl-time"); if (tm) tm.textContent = R.clock(t) + " / " + R.clock(dur());
    }
    function follow() {
      if (zoom <= 1 || dragging) return;
      const v = view(), pad = (v.end - v.start) * 0.08;
      if (t < v.start || t > v.end - pad) scroller.scrollLeft = (Math.max(0, t - (v.end - v.start) * 0.15) / dur()) * px();
    }

    // ---- what is selected
    function drawDetail() {
      detail.replaceChildren();
      const it = model && sel ? model.items.find((x) => x.ref === sel) : null;
      detail.hidden = !it;
      if (!it) return;
      const by = new Map(model.items.map((x) => [x.ref, x]));
      const chips = R.relationChips(it.ref, model.relations, by);
      const m = selMark || (it.marks[0] || null);
      const sectionRange = m && m.end !== null ? { start: m.start, end: m.end } : R.sectionOf(it);
      const kind = it.kind === "section" ? "Section" : it.kind === "clip" ? "Clip" : it.kind === "question" ? (m && m.part === "show" ? "Question on screen" : "Question") : it.end !== null ? "Feedback section" : "Feedback";
      const head = el("div", { class: "d-head" }, el("span", { class: "k" }, kind), el("b", { class: "d-title" }, it.kind === "clip" || it.kind === "section" ? it.label : R.snip(it.text, 140)),
        m ? el("span", { class: "d-time mono" }, R.spanLabel(m.start, m.end)) : null);
      const meta = it.kind === "clip" ? null : it.kind === "section" ? el("p", { class: "d-meta" }, (it.assignee ? "Assigned to " + (it.assignee.name || it.assignee.email) + (it.assignee.name && it.assignee.email ? " (" + it.assignee.email + ")" : "") : "Not assigned to anyone") + (it.clip && R.clipLine(it.clip) ? " · " + R.clipLine(it.clip) : "")) : el("p", { class: "d-meta" }, [it.who ? it.who + (it.role ? " (" + it.role + ")" : "") : "", it.kind === "question" && it.votes ? R.plural(it.votes, "vote") : "", it.answered ? "answered" : ""].filter(Boolean).join(" · "));
      const acts = el("div", { class: "d-acts" });
      if (sectionRange) {
        const p = el("button", { type: "button", class: "btn small primary", disabled: cb.canSeek ? null : true }, "Play this section");
        p.addEventListener("click", () => cb.playSection(sectionRange.start, sectionRange.end)); acts.append(p);
      }
      if (m) { const j = el("button", { type: "button", class: "btn small", disabled: cb.canSeek ? null : true }, "Jump to " + R.clock(m.start)); j.addEventListener("click", () => cb.seek(m.start)); acts.append(j); }
      if (it.kind === "section" && cb.sectionActions) for (const n of cb.sectionActions(it) || []) acts.append(n);
      const x = el("button", { type: "button", class: "btn small ghost", "aria-label": "Clear the selection" }, "Clear"); x.addEventListener("click", () => { cb.onSelect(null, null); }); acts.append(x);
      const chipRow = el("div", { class: "d-chips" });
      for (const c of [].concat(chips.in, chips.overlaps, chips.has)) {
        const b = el("button", { type: "button", class: "rel" }, c.text);
        b.addEventListener("click", () => pick(c.ref, null)); chipRow.append(b);
      }
      detail.append(head, meta, chipRow.children.length ? chipRow : null, acts);
    }
    // A click on an item: select it and take the video there (the page also scrolls the list to it).
    function pick(ref, mark) {
      const it = model.items.find((x) => x.ref === ref);
      const m = mark || (it && it.marks[0]) || null;
      cb.onSelect(ref, m);
      if (m) cb.seek(m.start);
    }
    function go(sec) { cb.seek(sec); }
    // Dragging a section's edge: the block follows the pointer (0.1 s steps); on release the page sends one change and the server's answer redraws.
    function startEdge(e, m, edge, node, handle) {
      if (e.button !== 0) return;
      e.preventDefault(); e.stopPropagation();
      try { handle.setPointerCapture(e.pointerId); } catch (_) {}
      let sec = edge === "start" ? m.start : m.end;
      const show = () => { const a = edge === "start" ? sec : m.start, b = edge === "start" ? m.end : sec; if (b > a) { node.style.left = pct(a) + "%"; node.style.width = pct(b) - pct(a) + "%"; } const hv = track.querySelector(".tl-hover"); if (hv) { hv.hidden = false; hv.style.left = pct(sec) + "%"; hv.firstChild.textContent = R.clock(sec); } };
      const move = (ev) => { sec = Math.round(timeFromEvent(ev) * 10) / 10; show(); };
      const up = (ev) => {
        handle.removeEventListener("pointermove", move); handle.removeEventListener("pointerup", up); handle.removeEventListener("pointercancel", up);
        try { handle.releasePointerCapture(ev.pointerId); } catch (_) {}
        const id = m.ref.slice("section:".length);
        if (ev.type === "pointerup" && Math.abs(sec - (edge === "start" ? m.start : m.end)) >= 0.05 && cb.sectionMove) cb.sectionMove(id, edge, sec);
        render();
      };
      handle.addEventListener("pointermove", move); handle.addEventListener("pointerup", up); handle.addEventListener("pointercancel", up);
    }

    // ---- scrubbing: press on the ruler or an empty stretch of a lane, drag, release
    scroller.addEventListener("pointerdown", (e) => {
      if (e.button !== 0 || !model || e.target.closest(".mk, .bin")) return;
      if (!e.target.closest("[data-scrub]") && !e.target.closest(".tl-head")) return;
      dragging = true; scroller.setPointerCapture(e.pointerId); scroller.focus({ preventScroll: true });
      scrubTo(e, true);
    });
    scroller.addEventListener("pointermove", (e) => {
      if (!model) return;
      if (dragging) scrubTo(e, false);
      const hv = track.querySelector(".tl-hover");
      if (hv && (e.target.closest(".tl-ruler, .tl-lane, .tl-head") || dragging)) { hoverT = timeFromEvent(e); hv.hidden = false; hv.style.left = pct(hoverT) + "%"; hv.firstChild.textContent = R.clock(hoverT); } else if (hv) hv.hidden = true;
    });
    scroller.addEventListener("pointerleave", () => { const hv = track.querySelector(".tl-hover"); if (hv && !dragging) hv.hidden = true; });
    const endDrag = (e) => { if (!dragging) return; dragging = false; try { scroller.releasePointerCapture(e.pointerId); } catch (_) {} scrubTo(e, true); };
    scroller.addEventListener("pointerup", endDrag); scroller.addEventListener("pointercancel", () => { dragging = false; });
    function scrubTo(e, final) {
      const sec = timeFromEvent(e); t = sec; moveHead();
      const now = Date.now();
      if (final || now - lastSeek > 120) { lastSeek = now; cb.seek(sec, { scrub: true }); }
    }

    // ---- the keyboard (focus is on the timeline)
    scroller.addEventListener("keydown", (e) => {
      if (!model || e.altKey || e.ctrlKey || e.metaKey) return;
      const k = e.key;
      const step = (dir) => {
        const marks = R.laneMarks(model, hidden), to = R.stepTo(marks.map((m) => m.start), t, dir);
        if (to === null) { say.textContent = dir > 0 ? "No later item." : "No earlier item."; return; }
        const hit = marks.filter((m) => m.start === to).sort((a, b) => a.lane.localeCompare(b.lane))[0];
        pick(hit.ref, { start: hit.start, end: hit.end, part: hit.part });
        const it = model.items.find((x) => x.ref === hit.ref);
        say.textContent = (it.kind === "clip" ? it.label : it.kind + ": " + R.snip(it.text, 60)) + ", " + R.clock(hit.start);
      };
      if (k === "ArrowRight" || k === "l" || k === "L") { e.preventDefault(); step(1); }
      else if (k === "ArrowLeft" || k === "j" || k === "J") { e.preventDefault(); step(-1); }
      else if (k === " " || k === "k" || k === "K") { e.preventDefault(); cb.toggle(); }
      else if (k === "+" || k === "=") { e.preventDefault(); zoomBy(2); }
      else if (k === "-" || k === "_") { e.preventDefault(); zoomBy(1 / 2); }
      else if (k === "0") { e.preventDefault(); applyZoom(R.fitView(dur())); }
      else if (k === "Escape" && sel) { e.preventDefault(); cb.onSelect(null, null); }
    });
    if (window.ResizeObserver) new ResizeObserver(() => { if (model) render(); }).observe(scroller);

    return {
      el: root,
      setModel(m, r) { model = m; reactions = r || null; if (zoom > 1 && dur() / zoom < R.MIN_VIEW) zoom = 1; track.style.width = zoom * 100 + "%"; render(); },
      setTime(sec) { t = Math.max(0, Math.min(dur(), sec || 0)); if (model) { moveHead(); follow(); } },
      select(ref, mark) {
        sel = ref; selMark = mark || null;
        if (model) { for (const m of track.querySelectorAll(".mk")) { const on = m.dataset.ref === ref; m.classList.toggle("sel", on); m.setAttribute("aria-pressed", on ? "true" : "false"); } drawDetail(); }
        if (model && ref) { const it = model.items.find((x) => x.ref === ref); if (it && it.start !== null && zoom > 1) { const v = R.revealIn(view(), dur(), it.start); scroller.scrollLeft = (v.start / dur()) * px(); } }
      },
      selected: () => sel,
    };
  }
  window.GreenroomTimeline = { create };
})();
