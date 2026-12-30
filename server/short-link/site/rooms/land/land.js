// Where Catalyst brings the browser back after signing in (/app/index.html?next=…, sometimes with the query dropped), and
// bare /app/, while ROOMS_FRONT is on. It goes where was asked, else to Your rooms.
"use strict";
(function () {
  const S = window.GreenroomSignin, F = window.RoomsFront;
  const next = S.takeNext(location.search), to = F.dest(next);
  // On the way into a room, say so: one calm page from sign-in to the room.
  if (/^\/(join|present|rooms\/control)\//.test(to)) {
    document.title = "Opening the room - Greenroom Rooms";
    document.getElementById("title").textContent = "Opening the room";
    document.getElementById("title").className = "";
    const brand = document.querySelector(".brand");
    if (brand) brand.removeAttribute("href");
  }
  async function start() {
    const me = await S.sure(() => S.me(), (a) => !a.signedIn && !a.error);
    if (me.error) {
      document.getElementById("msg").textContent = "Can\u2019t reach Greenroom. Check your connection.";
      const again = document.getElementById("again");
      window.GrLoad.ready();
      document.getElementById("title").className = "";
      document.getElementById("title").textContent = "Not signed in yet";
      again.hidden = false;
      again.onclick = () => { again.hidden = true; document.getElementById("msg").textContent = ""; start(); };
      return;
    }
    // Signed out with somewhere to be: sign in first, and come back. /rooms/ asks by itself.
    location.replace(me.signedIn || to === "/rooms/" ? to : S.signinUrl(to));
  }
  start();
})();
