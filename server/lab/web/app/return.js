// /app/ is where sign-in comes back to (shared/signin.js HOME): on to the page that asked for it, else the first page.
"use strict";
(function () {
  const S = window.GreenroomSignin;
  const next = S.takeNext(location.search);
  location.replace(next && next !== S.HOME && !/^\/app\//.test(next) ? next : "/");
})();
