// Everything before and after the room: the words for each state, the name form, the buttons, and the change between
// that screen and the room. The words themselves are in rules.js.
"use strict";
(function (root) {
  // `roomName()` and `first()` say whose room it is; `preparing()` is called while you can still set yourself up,
  // `outside()` when the room is left. `phone`: the second camera's page, with no name to give and nothing to set.
  root.RoomGate = { make({ document, rules: R, roomName, first, preparing: prepare, outside, within, phone }) {
    const $ = (id) => document.getElementById(id);

    function show(state, extra) {
      const s = (phone && R.PHONE_STATES[state]) || R.STATES[state], body = extra || R.named(s.body, first()), room = roomName();
      const joining = state === "open" || state === "closed";
      const title = phone ? s.title : joining ? (room ? "Join " + room : "Join the room") : R.named(s.title, first());
      const moved = $("title").textContent !== title;
      $("title").textContent = title;
      if ($("status").textContent !== body) $("status").textContent = body;   // said once, not on every look
      $("dots").hidden = state !== "trying" && !state.startsWith("waiting") && state !== "nocall" && state !== "busy";
      const formCame = joining && $("join").hidden;
      $("join").hidden = !joining || phone;
      $("go").disabled = state !== "open";
      $("go").hidden = state !== "open";   // a shut room has no Join to press
      $("again").hidden = s.press !== "again";
      if (s.label) $("again").textContent = s.label;
      $("now").hidden = s.press !== "now";
      $("cancel").hidden = s.press !== "cancel";
      $("open").hidden = s.press !== "open" || !$("open").getAttribute("href");
      // Yourself stays in sight while you can still change it.
      const preparing = !phone && (joining || state === "trying" || state.startsWith("waiting") || state === "nocall" || state === "busy");
      $("ready").hidden = !preparing;
      $("toggles").hidden = !preparing;
      $("mayRecord").hidden = !preparing;
      // A state with nothing of yours to set keeps a picture beside its words.
      $("place").hidden = preparing || state === "looking";
      $("gate").classList.toggle("alone", !preparing);
      if (preparing) prepare();
      document.title = (title || "Join the room") + " - Greenroom";
      if (moved && !joining && state !== "looking") $("title").focus();
      // With a keyboard, typing goes straight into the name. Not on touch, where it would raise the keyboard.
      if (formCame && !window.matchMedia("(pointer: coarse)").matches) $("name").focus({ preventScroll: true });
    }

    function headphones() { $("hint").textContent = R.named("Sitting near the host? Use headphones, or stay muted.", first()); }

    function inRoom(on) {
      document.body.classList.toggle("in", on);
      $("gate").hidden = on; $("top").hidden = on; $("room").hidden = !on;
      if (!on) return outside();
      $("roomTitle").textContent = roomName() || "The room";
      headphones();
      if (within) within();
      document.title = (roomName() || "The room") + " - Greenroom";
      $("roomTitle").focus();
    }

    return { show, inRoom, headphones };
  } };
})(window);
