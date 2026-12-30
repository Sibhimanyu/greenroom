// /app/signin/ while ROOMS_FRONT is on: the same sign-in as the old page, in the Rooms look. With nowhere else to go it
// ends on Your rooms.
"use strict";
(function () {
  const S = window.GreenroomSignin, msg = document.getElementById("msg");
  const asked = new URLSearchParams(location.search).get("next");
  const next = window.RoomsFront.dest(asked && S.safeNext(asked));
  // A helper's invite. Who invited them, when the join page (which has already asked) left it for this one.
  const invite = /^\/join\//.test(next);
  let from = "";
  try {
    const w = JSON.parse(sessionStorage.getItem("gr.join.who"));
    if (w && w.next === next && w.host && w.role) from = w.host + " invited you as " + w.role + ". ";
  } catch (_) {}
  const words = invite ? { title: "Sign in to join the room", lede: from + "Use the email address your invite was sent to." } : S.words(next);
  if (words) {
    document.getElementById("title").textContent = words.title;
    document.getElementById("lede").textContent = words.lede;
  }
  // The code boxes are offered only to somebody who came with nothing: an invite or a sent recording has no way to them.
  if (words) document.getElementById("code").remove();
  if (invite) document.querySelector(".brand").removeAttribute("href");
  async function start() {
    msg.textContent = "";
    const me = await S.me();
    if (me.signedIn) { location.replace(next); return; }
    try { await S.mount("signinBox", next); }
    catch (_) {
      document.getElementById("signinBox").dataset.state = "error";
      msg.textContent = "Couldn\u2019t load the sign-in form. Check your connection.";
      msg.className = "problem";
      const again = S.el("button", { type: "button", class: "pill white" }, "Try again");
      again.addEventListener("click", () => { again.remove(); msg.className = ""; document.getElementById("signinBox").dataset.state = "loading"; start(); });
      msg.after(again);
    }
  }
  document.getElementById("title").focus({ preventScroll: true });
  start();
})();
