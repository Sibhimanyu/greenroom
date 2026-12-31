// The polling timer, in a worker: a browser slows a hidden tab's own timers to once a minute, and the server counts 40 quiet seconds as away.
"use strict";
const timers = new Map();
onmessage = (e) => {
  const { id, ms, stop } = e.data;
  clearTimeout(timers.get(id)); timers.delete(id);
  if (!stop) timers.set(id, setTimeout(() => { timers.delete(id); postMessage(id); }, ms));
};
