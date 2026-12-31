// The one box people write a message in, with its round Send button: the guest's chat, the presenter's team chat and
// the room's control page. Send is always there, dim until there is something to send. The box grows to five lines. On a
// phone Return makes a new line and Send sends; with a real keyboard Return sends and Shift-Return makes a line. Pressing
// Send leaves the keyboard up. Also here: `phone()`, the one reading of how much of the screen the keyboard covers.
// Looks: composer.css. Nothing here talks to a server or keeps what was written.
"use strict";
(function (root) {
  const ARROW = '<svg viewBox="0 0 24 24" aria-hidden="true" focusable="false"><path d="M12 19V6M6.5 11.5 12 6l5.5 5.5"/></svg>';
  const touch = () => !!(root.matchMedia && root.matchMedia("(pointer: coarse)").matches);

  // As tall as its words, one line to five (composer.css says how tall five are).
  function fit(field) {
    if (!field.style || !field.scrollHeight) return;
    field.style.height = "auto";
    field.style.height = field.scrollHeight + (field.offsetHeight - field.clientHeight) + "px";
  }
  // `has()`: something besides words is waiting to go (a picture).
  function ready(field, send, has) {
    const some = !!field.value.trim() || !!(has && has());
    send.classList.toggle("empty", !some || field.disabled);
    send.setAttribute("aria-disabled", String(!some || field.disabled));
  }

  // {field: textarea, send: button, submit(), has?(), typed?(text)} -> {update()}: call it after the page sets the value.
  // The handlers are properties that read `ev.target`, so a page that lays a redraw over the old nodes (the control
  // page's patch.js) keeps them right; such a page calls `refresh` after it draws.
  function make({ field, send, submit, has, typed }) {
    field.classList.add("grc-field");
    field.setAttribute("rows", "1");
    field.setAttribute("enterkeyhint", touch() ? "enter" : "send");
    send.classList.add("grc-send");
    send.setAttribute("aria-label", "Send");
    send.setAttribute("title", "Send");
    send.innerHTML = ARROW;
    const beside = (node, cls) => (node.closest ? node.closest(".grc-row") : null) || node.parentNode;
    field.oninput = (e) => { const f = (e && e.target) || field; if (typed) typed(f.value); refresh(f, (beside(f) && beside(f).querySelector && beside(f).querySelector(".grc-send")) || send, has); };
    field.onkeydown = (e) => {
      if (e.key !== "Enter" || e.shiftKey || e.isComposing || touch()) return;
      e.preventDefault();
      submit();
    };
    if (send.getAttribute("type") !== "submit") send.onclick = () => submit();
    // The press never takes the typing away, so the keyboard stays.
    send.addEventListener("pointerdown", (e) => e.preventDefault());
    send.addEventListener("mousedown", (e) => e.preventDefault());
    refresh(field, send, has);
    return { update: () => refresh(field, send, has) };
  }
  function refresh(field, send, has) { fit(field); ready(field, send, has); }

  // Marks the page while somebody types on a touch screen (`html.typing`), and says what is left of the screen:
  // --seen (its height) and --kb (what the keyboard covers from the bottom). Android may shrink the page itself, iPhone
  // only the part seen: both end in the same two numbers. `changed()` hears every change.
  let watching = null;
  function phone(changed) {
    if (watching) { if (changed) watching.add(changed); return; }
    watching = new Set(changed ? [changed] : []);
    const doc = root.document, at = doc.documentElement, view = root.visualViewport;
    let leaving = 0, typing = false;
    const writes = (n) => !!n && !!n.matches && n.matches('textarea, input:not([type]), input[type="text"], input[type="search"]') && !n.readOnly;
    function say() {
      if (view) {
        at.style.setProperty("--seen", view.height + "px");
        at.style.setProperty("--kb", Math.max(0, root.innerHeight - view.height - view.offsetTop) + "px");
      }
      at.classList.toggle("typing", typing);
      // Little left to show: a page on its side, or a small phone. No media query sees an iPhone's keyboard.
      at.classList.toggle("tight", typing && (view ? view.height : root.innerHeight) < 420);
      // iPhone slides the page up under the keyboard: it is put back, the page being as tall as what is seen.
      if (typing && view && view.offsetTop) root.scrollTo(0, 0);
      watching.forEach((fn) => fn(typing));
    }
    doc.addEventListener("focusin", (e) => { if (!touch() || !writes(e.target)) return; root.clearTimeout(leaving); typing = true; say(); });
    // A short wait on leaving, so a press beside the box lands where it was aimed.
    doc.addEventListener("focusout", () => { root.clearTimeout(leaving); leaving = root.setTimeout(() => { if (!writes(doc.activeElement)) { typing = false; say(); } }, 200); });
    if (view) for (const name of ["resize", "scroll"]) view.addEventListener(name, say);
    say();
  }

  // A list read at its end stays at its end when it changes height (the keyboard, the box growing, a turn of the phone).
  function keepEnd(list) {
    if (!root.ResizeObserver || !list || !list.addEventListener) return;
    let end = true, tall = 0;
    list.addEventListener("scroll", () => { if (list.clientHeight === tall) end = list.scrollHeight - list.scrollTop - list.clientHeight < 40; });
    new root.ResizeObserver(() => { tall = list.clientHeight; if (end) list.scrollTop = list.scrollHeight; }).observe(list);
  }

  root.GrComposer = { make, refresh, ready, fit, phone, touch, keepEnd };
})(window);
