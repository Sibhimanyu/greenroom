// The panel beside the picture: Chat or Questions, one at a time. Open, close, Escape, and the questions page in its
// frame. room.js passes on the questions code the host's Mac sends.
"use strict";
(function (root) {
  root.RoomPanel = { make({ document, rules: R, chatOpened }) {
    const $ = (id) => document.getElementById(id);
    let showing = "", opener = null, code = "";

    function open(which) {
      showing = which;
      $("panel").hidden = false; $("room").classList.add("panelled");
      $("chatPane").hidden = which !== "chat"; $("ask").hidden = which !== "ask";
      $("panelTitle").textContent = which === "chat" ? "Chat" : "Questions";
      $("chatButton").setAttribute("aria-expanded", String(which === "chat"));
      $("askButton").setAttribute("aria-expanded", String(which === "ask"));
      if (which === "chat") chatOpened();
      // The questions are the site's own page, with its rules.
      else if ($("ask").getAttribute("src") !== "/ask/#" + code) $("ask").src = "/ask/#" + code;
      // Not the box: on a phone that would raise the keyboard over everything.
      $("panelTitle").focus();
      step({ room: true, panel: true });
    }
    // ---- the phone's Back: from the panel to the room, and never out of the room without asking ----
    const state = () => (root.history && root.history.state) || {};
    function step(next) { if (!root.history || !root.history.pushState || (state().room && (!next.panel || state().panel))) return; root.history.pushState(next, ""); }
    function back() {
      if (showing && !state().panel) return shut(true);
      if ($("room").hidden || state().room) return;
      step({ room: true });
      if (root.GrMenu) root.GrMenu.open({ anchor: $("leave"), label: "Leave the room?", items: [{ id: "leave", name: "Leave", danger: true, face: false }], onPick: () => $("leave").click() });
    }
    if (root.addEventListener && root.history) root.addEventListener("popstate", back);
    function close() {
      showing = "";
      $("panel").hidden = true; $("room").classList.remove("panelled");
      $("chatButton").setAttribute("aria-expanded", "false"); $("askButton").setAttribute("aria-expanded", "false");
    }
    function toggle(which, button) {
      if (showing === which) return shut();
      opener = button;
      open(which);
    }
    // Closed by the person: the keyboard goes back to the button that opened it.
    function shut(popped) { close(); if (popped !== true && state().panel) root.history.back(); if (opener) opener.focus(); }

    // True when questions have just begun.
    function questions(value) {
      const next = R.code(value);
      if (next === code) return false;
      const fresh = !code && !!next;
      code = next;
      $("askButton").hidden = !code;
      if (!code) { $("ask").removeAttribute("src"); if (showing === "ask") shut(); return false; }
      // The name you gave here, unless the questions page already knows one.
      try { if (!localStorage.getItem("gr.name")) localStorage.setItem("gr.name", R.name($("name").value)); } catch (_) {}
      if (showing === "ask") { open("ask"); return false; }
      return fresh;
    }

    // The questions page stands in a panel that has its own heading: its header is not shown a second time.
    $("ask").addEventListener("load", () => {
      const doc = $("ask").contentDocument;
      if (!doc || !doc.adoptedStyleSheets) return;
      const sheet = new (doc.defaultView.CSSStyleSheet)();
      // One heading (the panel's), the room's name and the box's label kept for a screen reader; Send stays in a short panel.
      sheet.replaceSync(".gj-bar, .fbkrow { display: none !important } body { padding-bottom: 0 !important } #title, label[for=text] { position: absolute !important; width: 1px; height: 1px; margin: 0; overflow: hidden; clip-path: inset(50%) } @media (max-height: 420px) { textarea.gj-field { min-height: 80px !important; height: 80px; padding-top: 12px !important; padding-bottom: 12px !important } #send { position: sticky; bottom: 4px; z-index: 1 } }");
      doc.adoptedStyleSheets = [sheet];
      // Escape inside this document closes the panel too, unless a sheet of the page's own is open: that closes first.
      // Heard before the page's own handler, which would already have hidden the sheet.
      doc.addEventListener("keydown", (e) => { if (e.key === "Escape" && showing && !doc.querySelector("#react-sheet:not([hidden]), #invite-card:not([hidden]), #sheet:not([hidden])")) shut(); }, true);
    });
    // A ring only for the keyboard: focus handed back after a touch or a press shows none.
    document.addEventListener("pointerdown", () => document.body.classList.add("touched"), true);
    document.addEventListener("keydown", () => document.body.classList.remove("touched"), true);
    $("chatButton").addEventListener("click", (e) => toggle("chat", e.currentTarget));
    $("askButton").addEventListener("click", (e) => toggle("ask", e.currentTarget));
    $("close").addEventListener("click", shut);
    document.addEventListener("keydown", (e) => { if (e.key === "Escape" && showing) shut(); });

    return { close, questions, showing: () => showing, entered: () => step({ room: true }) };
  } };
})(window);
