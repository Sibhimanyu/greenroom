// Lab's places in Greenroom's frame (app/shell.js, copied by ../build.sh): loaded after app/rules.js and before shell.js. Account is Greenroom's
// (this app sends /app/account/ on to it).
"use strict";
(function () {
  const R = window.AppRules;
  R.NAV = [
    { id: "lab", label: "Recordings", href: "/", icon: "video" },
    { id: "deleted", label: "Recently deleted", href: "/deleted/", icon: "clock" },
  ];
  R.TITLES = { ...R.TITLES, lab: "Recordings", deleted: "Recently deleted" };
  R.activeNav = (page) => (page === "deleted" ? "deleted" : page === "account" ? "account" : "lab");
})();
