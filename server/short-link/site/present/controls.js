// The laptop controls window (docs/specs/stage-webrtc.md S13.8). It carries no video: it only talks to the presenter tab over a
// BroadcastChannel named for that page load (the id is in this address's #hash) and shows what rules.js controlsView says.
// Localhost only: /present/controls.html?demo=live|off|lost|stopped|closed|starting (&conn=ok|connecting|lost) shows one state.
(function () {
  "use strict";
  const R = window.GreenroomRules, C = R.CONTROLS;
  const app = document.getElementById("app");
  const demo = /^(localhost|127\.0\.0\.1)$/.test(location.hostname) ? new URLSearchParams(location.search).get("demo") : null;
  const id = location.hash.replace(/^#/, "");
  const ch = !demo && window.BroadcastChannel ? new BroadcastChannel(R.controlsChannel(id)) : null;

  app.innerHTML =
    '<picture><source media="(prefers-color-scheme: dark)" srcset="/logo-dark.svg"><img class="logo" src="/logo.svg" alt="Greenroom" width="108" height="26"></picture>' +
    '<div class="body" role="status" aria-live="polite"><h1 id="t"></h1><p class="line" id="l"></p><p class="conn" id="c" data-dot="wait"><span class="dot"></span><span id="ct"></span></p>' +
    '<div class="actions"><button class="btn" id="hide" type="button" hidden></button><button class="btn stop" id="stop" type="button">Stop presenting</button>' +
    '<button class="btn" id="back" type="button">Put it back on the audience screen</button>' +
    '<button class="btn" id="close" type="button">Close</button></div></div>' +
    '<p class="note" id="n">Audience questions show on the audience screen.</p>';
  const $ = (k) => document.getElementById(k);

  let st = null, seenLive = false, lastSeen = Date.now(), closed = false, stopping = false, closeTimer = 0, shown = "";
  function post(m) { try { if (ch) ch.postMessage(m); } catch (_) {} }
  function draw() {
    const v = R.controlsView(st, seenLive, closed);
    const hidden = !!(st && st.hidden), sig = JSON.stringify([v, stopping, hidden, !!(st && st.canHide)]); if (sig === shown) return; shown = sig;
    document.title = (v.key === "live" ? "Live · " : "") + "Greenroom controls";
    $("t").textContent = hidden && v.stop ? R.BIG.hiddenTitle : v.title; $("l").textContent = hidden && v.stop ? R.BIG.hiddenLine : v.line;
    $("hide").hidden = !(v.stop && st && st.live && (st.canHide || hidden)); $("hide").textContent = hidden ? R.HIDE.show : R.HIDE.hide;
    $("c").hidden = !v.conn; $("c").dataset.dot = v.dot; $("ct").textContent = v.conn;
    $("stop").hidden = !v.stop; $("stop").disabled = stopping; $("stop").textContent = stopping ? "Stopping…" : "Stop presenting";
    $("back").hidden = !v.back;
    $("close").hidden = !(v.close || v.key === "stopped");
    $("n").hidden = !(v.key === "live" || v.key === "off");
    if (v.key === "stopped" && !closeTimer && !demo) closeTimer = setTimeout(() => { try { window.close(); } catch (_) {} }, C.closeAfterStopMs);
  }
  function onMessage(e) {
    const m = R.controlsMessage(e.data); if (!m) return;
    if (m.t === "bye") { lastSeen = -Infinity; tick(); return; }
    lastSeen = Date.now();
    if (m.t === "state") { st = m; if (m.live) seenLive = true; stopping = stopping && m.live; }
    closed = false; draw();
  }
  function tick() { closed = R.controlsClosed(lastSeen, Date.now()); draw(); }

  $("hide").addEventListener("click", () => post({ t: st && st.hidden ? "show" : "hide" }));
  $("stop").addEventListener("click", () => { stopping = true; draw(); post({ t: "stop" }); });
  $("back").addEventListener("click", () => { try { if (window.opener) window.opener.focus(); } catch (_) {} post({ t: "back" }); });
  $("close").addEventListener("click", () => { try { window.close(); } catch (_) {} });

  if (demo) {
    const q = new URLSearchParams(location.search), conn = q.get("conn") || "ok";
    if (demo === "closed") closed = true;
    else if (demo !== "starting") {
      st = R.controlsState({ live: demo !== "stopped", roomState: demo === "live" ? "ok" : demo === "lost" ? "lost" : "left", conn, step: demo });
      seenLive = true;
    }
    if (demo === "off") st = R.controlsState({ live: true, roomState: "left", conn, step: "go" });
    draw();
  } else if (ch) {
    ch.onmessage = onMessage;
    draw(); post({ t: "hello" });
    const hello = setInterval(() => { if (st) clearInterval(hello); else post({ t: "hello" }); }, C.beatMs);
    setInterval(tick, 1000);
  } else { closed = true; draw(); }
})();
