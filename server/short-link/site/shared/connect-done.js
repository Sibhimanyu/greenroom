// The script of the pages Zoho and Google land on after a connect (docs/specs/connect-when-needed.md CW3, CW8). It is loaded from our own
// address (the page's policy allows scripts from 'self' only) and reads everything from the page's data attributes.
//   body[data-done]   the connect worked in a tab Greenroom opened: tell the page that opened it (BroadcastChannel "greenroom-connect"), then close
//   [data-copy]       a button that copies its text (the note for an IT admin)
"use strict";
(function () {
  var kind = document.body.getAttribute("data-done");
  if (kind) {
    try { var ch = new BroadcastChannel("greenroom-connect"); ch.postMessage({ type: "connected", kind: kind, at: Date.now() }); setTimeout(function () { ch.close(); }, 500); } catch (_) { /* the opener's own check still notices */ }
    // A tab that Greenroom opened can close itself; when the browser says no, the button and the line stay.
    setTimeout(function () { try { window.close(); } catch (_) { /* stays open */ } }, 700);
  }
  var copy = document.querySelector("[data-copy]");
  if (copy) copy.addEventListener("click", function () {
    var text = copy.getAttribute("data-copy") || "", done = function () { copy.textContent = "Copied"; }, area = null;
    if (navigator.clipboard && navigator.clipboard.writeText) { navigator.clipboard.writeText(text).then(done, fallback); return; }
    fallback();
    function fallback() {
      area = document.createElement("textarea"); area.value = text; area.setAttribute("readonly", ""); area.style.position = "fixed"; area.style.opacity = "0";
      document.body.append(area); area.select();
      try { document.execCommand("copy"); done(); } catch (_) { copy.textContent = "Select and copy the note"; }
      area.remove();
    }
  });
})();
