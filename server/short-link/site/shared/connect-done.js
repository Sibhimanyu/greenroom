// The script of the pages Zoho and Google land on after a connect (docs/specs/connect-when-needed.md CW3, CW8). It is loaded from our own
// address (the page's policy allows scripts from 'self' only) and reads everything from the page's data attributes.
//   body[data-done]   the connect worked in a tab Greenroom opened: tell the page that opened it (BroadcastChannel "greenroom-connect"), then close
//   [data-copy]       a button that copies its text (the note for an IT admin)
//   [data-confirm]    the "Connect this to <name>'s account?" question: Connect and Cancel post the sealed value, the answer replaces the card
"use strict";
(function () {
  var ask = document.querySelector("[data-confirm]");
  if (ask) {
    var buttons = ask.querySelectorAll("button"), card = document.querySelector(".card");
    var busy = function (on) { buttons.forEach(function (b) { b.disabled = on; }); };
    var say = function (text) { var line = card.querySelector("p"); if (line) line.textContent = text; };
    ask.addEventListener("click", function (e) {
      var act = e.target.getAttribute("data-act");
      if (!act) return;
      busy(true);
      fetch(ask.getAttribute("data-confirm"), { method: "POST", credentials: "same-origin", headers: { "Content-Type": "application/json", "X-Greenroom": "1" }, body: JSON.stringify({ value: ask.getAttribute("data-sealed"), cancel: act === "cancel" }) })
        .then(function (r) { return r.json(); })
        .then(function (a) {
          if (!a.card) { say(a.error || "That did not work. Try again."); busy(a.code === "expired"); return; }
          // Made by our own server (escaped there), the same card as the result page. Parsed, not assigned: nothing in it can run.
          card.replaceChildren.apply(card, Array.prototype.slice.call(new DOMParser().parseFromString(a.card, "text/html").body.childNodes));
          card.className = "card " + (a.ok ? "ok" : "no");
          if (a.ok && a.tab) done(a.kind); else if (a.ok && a.next) setTimeout(function () { location.assign(a.next); }, 1000);
        })
        .catch(function () { say("That did not work. Check your connection and try again."); busy(false); });
    });
  }
  var kind = document.body.getAttribute("data-done");
  if (kind) done(kind);
  function done(kind) {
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
