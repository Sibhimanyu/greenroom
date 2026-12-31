// The page of a phone that scanned the code on the Mac: your second camera, and nothing else (wire:
// plans/rooms/briefs/day-28-phone-person-wire.md). No name and no choice: the browser asks for the camera, and then
// it is the camera. Its own picture fills the screen, a small private chat with the host, and the screen kept awake.
// For the link that was sent, all of it does nothing.
"use strict";
(function (root) {
  const PEEK_MS = 5000, BACK_MS = 3000;
  // Ways out after which a phone that was cut off stops trying by itself.
  const RETRY = ["lost", "noWifi", "failed", "hostGone"];

  root.RoomPhone = { make({ document, window, navigator, rules: R, media: M, openChat, hash, goTo }) {
    const scan = R.scan(hash), room = R.roomId(hash);
    const nothing = () => {};
    if (!scan) return { on: false, code: undefined, name: "", again: nothing, keep: nothing, forget: nothing, start: nothing, camera: nothing, entered: nothing, ended: nothing, publish: nothing, left: nothing, lost: nothing, arrived: nothing };

    const $ = (id) => document.getElementById(id);
    const KEPT = "gr.camera." + room;      // the key that makes this the same camera another day
    let peeking = 0, back = 0, awake = null, inside = false, dropped = false, mine = "";

    const kept = () => { try { const k = localStorage.getItem(KEPT) || ""; return /^[a-f0-9]{32}$/.test(k) ? k : ""; } catch (_) { return ""; } };
    function again() { mine = kept() || mine; return mine || undefined; }
    function keep(key) {
      if (!/^[a-f0-9]{32}$/.test(String(key || ""))) return;
      mine = key;
      try { localStorage.setItem(KEPT, key); } catch (_) {}
    }
    // Only the key this page had: another tab may have been given a newer one.
    function forget() {
      try { if (kept() === mine) localStorage.removeItem(KEPT); } catch (_) {}
      mine = "";
    }

    // ---- before the room ----

    function start() {
      document.body.classList.add("phone");
      $("leave").title = "Stop being the camera";
      $("leave").querySelector("span").textContent = "Stop";
      M.facing = "environment";       // a second camera looks away from its screen; Turn gives the other
    }
    // The browser's own permission: true once there is a picture. The microphone starts off, and may be refused.
    async function camera() {
      $("camAlso").hidden = true;
      if (M.video) return true;
      M.stop();
      M.want.audio = false; M.want.video = true;
      M.trouble.audio = ""; M.trouble.video = "";
      await M.start();
      return !!M.video;
    }
    // The Mac is out of reach: its older camera page may still be.
    function lost() { $("camAlso").hidden = !scan.camera; }

    // ---- the newest message, over the picture ----

    function unpeek() { clearTimeout(peeking); $("peek").hidden = true; }
    function arrived(who, text) {
      if (!inside) return;
      unpeek();
      $("peekWho").textContent = who;
      $("peekWhat").textContent = text;
      $("peek").hidden = false;
      peeking = setTimeout(unpeek, PEEK_MS);
    }

    // ---- in the room ----

    // The screen does not sleep on somebody who is the camera. A page put away loses it and asks again.
    async function wake() {
      if (!inside || awake || !navigator.wakeLock || document.visibilityState === "hidden") return;
      try {
        const lock = await navigator.wakeLock.request("screen");
        if (!inside) return void lock.release().catch(() => {});
        awake = lock;
        lock.addEventListener("release", () => { if (awake === lock) awake = null; });
      } catch (_) {}
    }
    function publish() {
      const track = M.video, me = $("me");
      me.hidden = !track;
      $("meOff").hidden = !!track;
      if (!track) me.srcObject = null;
      else if (!me.srcObject || me.srcObject.getVideoTracks()[0] !== track) me.srcObject = new MediaStream([track]);
      const faces = (track && track.getSettings && track.getSettings().facingMode) || M.facing;
      me.classList.toggle("mirrored", faces !== "environment");
      $("flip").hidden = !track || M.cameras < 2;
    }
    function entered() {
      inside = true; dropped = false;
      $("foot").hidden = false;
      wake();
      publish();
    }
    function left() {
      inside = false;
      clearTimeout(back);
      unpeek();
      $("foot").hidden = true; $("camAlso").hidden = true;
      $("me").srcObject = null;
      if (awake) awake.release().catch(() => {});
      awake = null;
    }
    // Cut off, it comes back by itself: `rejoin` is the press it would have taken.
    function ended(state, rejoin) {
      if (state === "lost") dropped = true;
      else if (!RETRY.includes(state)) dropped = false;
      clearTimeout(back);
      if (!dropped || !RETRY.includes(state)) return;
      // Asked until it gets somewhere: with the Wi-Fi still off a try changes nothing and schedules no other. Not while
      // the phone is locked, when the browser gives no camera. A try that starts again stops this (`left`).
      const retry = () => {
        back = setTimeout(retry, BACK_MS);
        if (document.visibilityState !== "hidden") rejoin();
      };
      back = setTimeout(retry, BACK_MS);
    }

    $("flip").addEventListener("click", () => M.flip());
    $("meOff").addEventListener("click", () => M.set("video", true));
    $("camAlso").addEventListener("click", () => { if (scan.camera) goTo(scan.camera); });
    $("peek").addEventListener("click", () => { unpeek(); openChat(); });
    $("chatButton").addEventListener("click", unpeek);
    // Seen again: the screen is held awake once more, and a camera the phone took away is asked for.
    document.addEventListener("visibilitychange", () => {
      if (inside && document.visibilityState !== "hidden" && !M.video) M.set("video", true);
      wake();
    });
    return { on: true, code: scan.code, name: R.device(navigator), again, keep, forget, start, camera, entered, ended, publish, left, lost, arrived };
  } };
})(window);
