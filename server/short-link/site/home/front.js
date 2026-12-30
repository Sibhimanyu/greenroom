// The front page's corner while ROOMS_FRONT is on: "Sign in", or "Your rooms" for somebody signed in. The code boxes
// above are home.js, which needs no account.
"use strict";
(function () {
  window.GreenroomSignin.me().then((me) => {
    const link = document.getElementById("roomsLink");   // gone once Present or Ask was drawn over this page
    if (!link || !me.signedIn) return;
    link.textContent = "Your rooms";
    link.href = "/rooms/";
  });
})();
