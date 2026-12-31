// The players of one take on one clock: the screen leads, the camera and each voice follow it (LW4: a voice starts `offset` seconds after the
// take's zero), and small drifts are corrected. When a signed address stops working the page is told, and hands back new ones.
"use strict";
(function () {
  const P = window.LabPlayerRules;
  const TICK = 200;

  // tracks: [{key, kind: "video" | "audio", url, offset}], the first one leads. hooks: {time(), state(), expired() -> Promise<{key: url} | null>, failed(key)}
  window.LabPlayer = function (tracks, seconds, hooks) {
    const items = tracks.map((t) => {
      const node = document.createElement(t.kind);
      node.preload = "metadata"; node.playsInline = true; node.setAttribute("playsinline", "");
      const item = { key: t.key, node, offset: t.offset || 0, url: t.url, off: false, dead: false, retried: false, at: 0 };
      node.addEventListener("error", () => broke(item));
      node.addEventListener("playing", () => { item.retried = false; });
      node.src = t.url;
      return item;
    });
    const lead = items[0];
    let playing = false, rate = 1, timer = 0, frame = 0, refreshing = null, gone = false, wanted = null, last = 0;

    const total = () => (seconds > 0 ? seconds : Number.isFinite(lead.node.duration) ? lead.node.duration + lead.offset : 0);
    const time = () => (wanted !== null ? wanted : lead.node.currentTime + lead.offset);
    // The last place known to be good: a player that has failed may answer 0.
    const keep = () => { if (lead.node.readyState > 0 && !lead.node.error && !refreshing) last = time(); };
    const play = (node) => { const p = node.play(); if (p) p.catch((e) => { if (e && e.name === "NotAllowedError" && node === lead.node) pause(); }); };

    function sync() {
      if (gone) return;
      const t = time(), waiting = lead.node.seeking || lead.node.readyState < 3;
      for (const f of items.slice(1)) {
        if (f.dead || f.node.readyState < 1) continue;
        if (f.off) { if (!f.node.paused) f.node.pause(); continue; }
        const want = P.follow({ t, offset: f.offset, duration: f.node.duration, time: f.node.currentTime, rate, playing: playing && !waiting });
        if (want.seek !== null && !f.node.seeking) f.node.currentTime = want.seek;
        if (f.node.playbackRate !== want.rate) f.node.playbackRate = want.rate;
        if (want.play && f.node.paused) play(f.node); else if (!want.play && !f.node.paused) f.node.pause();
      }
    }
    function paint() {
      cancelAnimationFrame(frame);
      keep();
      hooks.time(time());
      if (playing && !gone) frame = requestAnimationFrame(paint);
    }
    function start() {
      if (gone || lead.dead) return;
      if (lead.node.ended || (total() > 0 && time() >= total() - 0.05)) seek(0);
      playing = true;
      play(lead.node);
      // Started inside the press, so a browser that asks for one allows each of them.
      for (const f of items.slice(1)) if (!f.off && !f.dead && time() >= f.offset) play(f.node);
      sync(); paint(); hooks.state();
    }
    function pause() {
      playing = false;
      for (const i of items) i.node.pause();
      sync(); paint(); hooks.state();
    }
    function seek(to) {
      const t = P.clamp(to, 0, total() || to);
      if (lead.node.readyState < 1) wanted = t; else lead.node.currentTime = Math.max(0, t - lead.offset);
      last = t;
      hooks.time(t); sync();
    }
    lead.node.addEventListener("loadedmetadata", () => { if (wanted !== null) { const t = wanted; wanted = null; seek(t); } hooks.time(time()); });
    lead.node.addEventListener("seeked", () => { sync(); paint(); });
    lead.node.addEventListener("playing", () => { sync(); });
    lead.node.addEventListener("waiting", () => sync());
    lead.node.addEventListener("ended", () => pause());
    lead.node.addEventListener("pause", () => { if (playing && !lead.node.ended && !lead.node.error && !refreshing) { playing = false; sync(); hooks.state(); } });
    lead.node.addEventListener("play", () => { if (!playing) { playing = true; sync(); paint(); hooks.state(); } });
    for (const i of items) i.node.addEventListener("timeupdate", () => { if (i === lead && !playing) { keep(); hooks.time(time()); } });
    timer = setInterval(sync, TICK);

    // A signed address works for an hour. New ones are asked for once, and each player carries on where it was.
    async function broke(item) {
      if (gone) return;
      // New addresses are asked for again an hour later; twice within a minute means the file itself is the trouble.
      if (item.retried && Date.now() - item.retried < 60000) { item.dead = true; if (item === lead) pause(); hooks.failed(item.key); return; }
      item.retried = Date.now();
      if (!refreshing) {
        const at = wanted !== null || (lead.node.readyState > 0 && !lead.node.error && time() > 0) ? time() : last, was = playing;
        playing = false;
        for (const i of items) i.node.pause();
        refreshing = Promise.resolve(hooks.expired()).then((urls) => {
          refreshing = null;
          if (gone) return;
          if (!urls) { lead.dead = true; hooks.state(); return hooks.failed(lead.key); }
          wanted = at;
          for (const i of items) {
            if (!urls[i.key]) continue;
            i.url = urls[i.key]; i.dead = false; i.node.src = i.url; i.node.playbackRate = rate; i.node.load();
          }
          if (was) start(); else hooks.state();
        });
      }
    }

    return {
      items, total, time, seek, pause,
      get playing() { return playing; },
      get rate() { return rate; },
      find: (key) => items.find((i) => i.key === key) || null,
      toggle: () => (playing ? pause() : start()),
      skip: (s) => seek(time() + s),
      setRate(r) { rate = r; for (const i of items) i.node.playbackRate = r; sync(); },
      // A follower that is not wanted stops loading its time; the leader can only be silenced.
      setOff(key, off) { const i = items.find((x) => x.key === key); if (!i) return; i.off = off; if (i !== lead) sync(); },
      retry() { for (const i of items) { i.retried = false; i.dead = false; } broke(items[0]); },
      destroy() {
        gone = true; playing = false;
        clearInterval(timer); cancelAnimationFrame(frame);
        for (const i of items) { i.node.pause(); i.node.removeAttribute("src"); i.node.load(); i.node.remove(); }
      },
    };
  };
})();
