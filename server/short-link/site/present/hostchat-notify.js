// "Chat with the team": telling the presenter a message has come (day-27-host-chat.md). A system notification that never carries
// the words or a name: while a screen is shared the browser may hide them and the Mac may hold the banner back, and where one does
// show it is in the shared picture. Without notifications: the count (hostchat.js), a dot on the button and on the tab's icon.
// Permission is asked inside a press the presenter makes anyway, once, and never where that press is needed for something else.
"use strict";
(function (root) {
  const TAG = "greenroom-chat", ASKED = "gr.chatnotify", ICON = "/present/img/favicon-chat.svg";
  // Presses that are needed for the browser itself (the share, the screens, full screen, a window of its own), or that leave.
  const OWN_PRESS = "#stage,#stepBtn,#stepNo,#bigBtn,#bigStop,#bigSwap,#bigSettings,#roomShare,#roomLeave,#roomStopLeave,#leaveBtn,#connectLeave,#chatBtn,#ctlBtn,#errorAgain,#fixBtn,#checkAgain,#ownwin";
  const REFUSED = "Notifications are off for this page. To turn them on, press the icon beside the address and allow Notifications.";
  const HELD = {
    mac: "Your Mac may hold notifications back while you share. To allow them: System Settings, Notifications, \u201cAllow notifications when mirroring or sharing the display\u201d.",
    other: "While you share, a notification may not reach you, and one that does can be seen in the shared picture.",
  };

  // opts: { button, platform() -> "mac" | "windows" | "linux" | other, sharing() (what is shared may hold this page),
  //         open() (the chat panel), changed() }
  function create(opts) {
    const doc = root.document, button = opts.button;
    const api = () => (typeof root.Notification === "function" ? root.Notification : null);
    const permission = () => { try { const N = api(); return N ? N.permission : ""; } catch (_) { return ""; } };
    let once = null;   // the panel that has the line about held-back notifications: the first one shown while sharing, no other
    let on = false, shown = null, unread = 0, broken = false, iconWas = null, told = false;
    const stored = () => { try { return root.localStorage.getItem(ASKED) === "1"; } catch (_) { return false; } };

    // Only ever called from inside a press. Nothing waits for the answer.
    function ask() {
      if (!on || broken || permission() !== "default" || stored() || told) return;
      request();
    }
    function request() {
      told = true;
      try { root.localStorage.setItem(ASKED, "1"); } catch (_) {}
      const done = () => { if (opts.changed) opts.changed(); };
      try { const p = api().requestPermission(done); if (p && p.then) p.then(done, () => {}); } catch (_) { broken = true; }
    }
    doc.addEventListener("click", (e) => {
      const t = e && e.target;
      if (t && t.closest && t.closest(OWN_PRESS)) return;
      ask();
    });

    const front = () => doc.visibilityState !== "hidden" && !doc.hidden && (!doc.hasFocus || doc.hasFocus());
    function drop() { const n = shown; shown = null; if (n) try { n.close(); } catch (_) {} }
    // the tab comes forward with the panel open: no window of its own, so no press is needed
    function pressed() {
      try { root.focus(); } catch (_) {}
      drop(); opts.open();
    }
    function icon() {
      const link = doc.querySelector('link[rel="icon"]');
      if (!link) return;
      const want = unread > 0 && opts.sharing();
      if (want && iconWas === null) { iconWas = link.getAttribute("href") || ""; link.setAttribute("href", ICON); }
      else if (!want && iconWas !== null) { link.setAttribute("href", iconWas); iconWas = null; }
    }
    return {
      ask,
      granted: () => on && !broken && permission() === "granted",
      // asked once and not answered: the chat panel may ask again, from a press of its own
      offer: () => on && !broken && permission() === "default" && (told || stored()),
      askNow() { if (on && !broken && permission() === "default") request(); },
      // the Mac says chat is on (or not): nothing is asked or shown otherwise
      chat(can) { on = can; if (!can) drop(); },
      // a line from the team has come and the chat is not open
      arrived() {
        if (!on || broken || front() || permission() !== "granted") return;
        try {
          const n = new (api())("Greenroom", { body: "New message from the team", tag: TAG, renotify: true, silent: true });
          n.onclick = pressed;
          shown = n;
        } catch (_) { broken = true; }   // a browser that only notifies from a service worker (Android): quietly off
      },
      // the count of unread lines, every time it is drawn
      count(n) {
        unread = n;
        const dot = n > 0 ? "1" : "";
        if (button.dataset.dot !== dot) button.dataset.dot = dot;
        if (!n) drop();
        icon();
      },
      // the second line under the chat's title, or ""
      tip(panel) {
        if (broken || !api() || !panel) return "";
        const p = permission();
        if (p === "denied") return REFUSED;
        if (p !== "granted" || !opts.sharing() || (once && once !== panel)) return "";
        once = panel;
        return opts.platform() === "mac" ? HELD.mac : HELD.other;
      },
      close() { drop(); },
    };
  }

  root.GreenroomHostChatNotify = { create };
})(window);
