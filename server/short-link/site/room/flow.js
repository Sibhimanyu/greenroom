// Where one visit stands, from the form to the end of it, in one table: what is so, and which word leads where. A word
// a state doesn't list changes nothing. `visit` counts the tries to get in: whatever was started for one asks `is(it)`
// when its answer comes, and lets go when that is no longer the try.
"use strict";
(function (root) {
  const TABLE = {
    form:        { try: "trying" },                   // looking for the room, or at the form
    trying:      { byCall: "tryingAway", asked: "waiting", allowed: "entering", busy: "busy" },
    tryingAway:  { asked: "waitingAway", busy: "busy" },      // will come by the call: never let in here
    waiting:     { allowed: "entering", busy: "busy" },
    waitingAway: { busy: "busy" },
    entering:    { seated: "in", busy: "busy" },
    in:          {},
    busy:        { try: "trying" },
    over:        {},                                  // left, refused or closed: nothing more is done for it
  };
  const FROM_ANYWHERE = { end: "over", again: "form" };
  const NEW_VISIT = ["try", "busy", "again"];         // these start with no ticket

  root.RoomFlow = { make() {
    const flow = {
      state: "form",
      visit: 0,
      ticket: "",                                     // this visit's, once the desk has given one
      // True when the word led somewhere.
      go(word) {
        const next = FROM_ANYWHERE[word] || TABLE[flow.state][word];
        if (!next) return false;
        flow.state = next;
        if (NEW_VISIT.includes(word)) { flow.visit += 1; flow.ticket = ""; }
        return true;
      },
      is: (visit) => visit === flow.visit && flow.state !== "over",
      get over() { return flow.state === "over"; },
      get joined() { return flow.state === "in"; },
      get waiting() { return flow.state === "waiting" || flow.state === "waitingAway"; },
      get away() { return flow.state === "tryingAway" || flow.state === "waitingAway"; },
    };
    return flow;
  } };
})(window);
