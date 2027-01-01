// /app/ is where sign-in comes back to (shared/signin.js HOME): on to the page that asked for it, else the first page. Of the /app/ pages only
// the Mac's sign-in (/app/link) asks.
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const next = S.takeNext(location.search);
  location.replace(next && next !== S.HOME && (!/^\/app\//.test(next) || /^\/app\/link\/?\?d=[0-9a-f]{40}$/.test(next)) ? next : "/");
})();
