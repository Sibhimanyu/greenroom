// The live picture of the room has one owner. A new one is fetched and decoded while the old one stays, and then only its
// pixels change: nothing else on the page is drawn for it, so no number of it belongs in any part\u2019s signature.
// A room has two, the recording's and the audience screen's. `pic()` is whose the one on the page is, so it is never named
// as the other: after `choose` the old one stays under its own name until a new one of the chosen picture has come.
"use strict";
(function (root) {
  // net.picture(seat, n) is its address. slot(): the image it stands in, or null. first(): the first one has come.
  root.RoomsPicture = ({ net, seat, slot, first }) => {
    let picture = null, pulling = false, want = "recording", shown = "", key = "", latest = {}, named = false;
    function show(alt) {
      const at = picture && slot();
      if (!at) return;
      picture.alt = alt === undefined ? at.alt : alt;
      if (at !== picture) at.replaceWith(picture);
    }
    async function pull() {
      const which = want, n = latest[which];
      if (pulling || n === undefined || key === which + ":" + n || root.document.hidden || !seat()) return;
      pulling = true;
      const img = new Image(), mine = seat();
      img.setAttribute("data-live", "picture");
      img.src = net.picture(mine, n, which);
      try { await img.decode(); } catch (_) { pulling = false; return; }
      pulling = false;
      if (seat() !== mine) return;
      if (which !== want) return pull();   // another was chosen meanwhile
      const was = picture, moved = shown !== which;
      if (was) img.alt = was.alt;
      picture = img; shown = which; key = which + ":" + n;
      if (was) show();
      if (!was || moved) first();
      pull();
    }
    return {
      here: () => !!picture,
      pic: () => shown,
      // The service says which picture each number is of. An older one does not, and then there is only one.
      named: () => named,
      show,
      // The service says there is picture number `n`.
      heard: (n, pic) => { if (pic) named = true; latest[pic || "recording"] = n; pull(); },
      // The one to show from now on. What was heard of it before is old: the next number is waited for.
      choose: (pic) => { if (pic === want) return; want = pic; if (pic !== shown) delete latest[pic]; pull(); },
      // Back on the screen: what came while it was away.
      again: () => pull(),
      clear: () => { picture = null; shown = ""; key = ""; latest = {}; },
    };
  };
})(window);
