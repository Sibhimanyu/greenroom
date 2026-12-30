// Where signing in ends while ROOMS_FRONT is on. No DOM, so it runs under node too.
"use strict";
(function (root) {
  const F = {};
  // `next` is what shared/signin.js kept or was asked for. Its "nowhere in particular" is /app/, which is now Your rooms.
  F.dest = (next) => (next && !/^\/app\/(index\.html)?([?#]|$)/.test(next) ? next : "/rooms/");
  if (typeof module !== "undefined" && module.exports) module.exports = F; else root.RoomsFront = F;
})(this);
