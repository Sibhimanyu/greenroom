'use strict';
// Is a helper's page on their screen (plans/rooms/briefs/day-29-where-a-line-goes.md)? The page says so at once on a change and with its
// own beat: POST /api/cohost/<code>/view {shown}. Kept with the seat only, the last word and when: no history, no log. A page that goes
// quiet (a locked phone stops without a word) is not in view. A page that has never said (an older build) has no answer at all, and the
// Mac takes it as in view while connected. The host's list carries `inView`; the Mac is told to read it again when the answer changes.

const STALE_MS = 15000;   // the page's beat is 10 s (site/rooms/net.js)
const READ_MS = 4000;     // how often another instance's word is looked up
const TTL = { ttlHours: 1 };

// deps: `cache` shared by every instance when `shared`; `key(room, id)`; `told(room)` makes the Mac read the list again.
function makeCrewView({ cache, shared, clock, key, told }) {
  const inView = (k) => (k.view ? k.view.shown && clock() - k.view.at < STALE_MS : undefined);
  function tell(room, k) {
    const now = inView(k);
    if (now === undefined) return;
    const pic = k.view.pic || 'recording';
    if (now === (k.toldView === undefined ? true : k.toldView) && pic === (k.toldPic || 'recording')) return;
    k.toldView = now; k.toldPic = pic;
    told(room);
  }
  // `pic`: which live picture their page shows, in a Rooms room.
  async function said(room, k, shown, pic) {
    k.view = { shown: shown === true, at: clock(), ...(pic === 'audience' ? { pic } : {}) };
    if (shared) await cache.put(key(room, k.id), k.view, TTL).catch(() => {});
    tell(room, k);
  }
  async function read(room) {
    if (!shared) return;
    for (const k of [...room.cohosts.values()]) {
      const word = await cache.get(key(room, k.id)).catch(() => null);
      if (word && (!k.view || word.at > k.view.at)) k.view = word;
    }
  }
  // The clock step: somebody who went quiet, or a word another instance heard.
  async function check(room) {
    if (shared && clock() - (room.viewsReadAt || 0) >= READ_MS) { room.viewsReadAt = clock(); await read(room); }
    for (const k of [...room.cohosts.values()]) tell(room, k);
  }
  return { said, read, check, inView };
}

module.exports = { makeCrewView, STALE_MS };
