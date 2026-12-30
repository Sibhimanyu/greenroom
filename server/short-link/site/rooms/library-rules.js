// The recording, Recently deleted and account pages: their words and decisions, as data. No DOM, so it runs under node too.
"use strict";
(function (root) {
  const L = {};
  // The service's own messages speak of the old app; said here in this one's words.
  L.said = (text, fallback) => String(text || fallback || "That did not work. Try again.")
    .replace(/\bSessions\b/g, "Recordings").replace(/\bsessions\b/g, "recordings").replace(/\bSession\b/g, "Recording").replace(/\bsession\b/g, "recording");
  L.id = (search) => { const m = /[?&]id=(m?[0-9]{1,24})(&|$)/.exec(search || ""); return m ? m[1] : ""; };
  L.cid = () => "web-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 10);
  L.youtube = (id) => (/^[A-Za-z0-9_-]{6,20}$/.test(id || "") ? "https://www.youtube-nocookie.com/embed/" + id + "?rel=0&playsinline=1" : "");
  // Which player: YouTube, else the copy in the cloud, else nothing to watch.
  // A copy known deleted is passed over (the service says so: youtubeGone, cloud.gone).
  L.video = (s) => (s && !s.youtubeGone && L.youtube(s.youtubeId) ? "youtube" : s && s.hasPackage && s.cloud && s.cloud.ready !== false && !s.cloud.gone ? "cloud" : "none");
  // Why the cloud copy has no picture to show.
  L.noVideo = (body) => (body && body.code === "deleted" ? "This video was deleted."
    : body && body.code === "not_recorded" ? "Nothing was recorded."
    : body && body.code === "no_video" ? "This copy has no video the browser can play." : L.said(body && body.error, "Couldn\u2019t load the video. Reload to try again."));
  L.clock = (sec) => { const n = Math.max(0, Math.floor(Number(sec) || 0)); return Math.floor(n / 60) + ":" + String(n % 60).padStart(2, "0"); };
  // The host first, then by email.
  L.people = (list) => (Array.isArray(list) ? list.slice() : []).sort((a, b) => (b.role === "owner") - (a.role === "owner") || String(a.email).localeCompare(String(b.email)));
  L.access = (p) => (p.role === "owner" ? "Host" : p.canEdit ? "Can edit" : "Can view");
  L.email = (text) => { const e = String(text || "").trim().toLowerCase(); return /^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$/.test(e) ? e : ""; };
  L.invited = (delivery) => (delivery && delivery.mail === "sent" ? "Added. An invite was emailed." : "Added. No email went: copy the link and send it.");
  L.ask = (title, text, words) => ({ title, text, presses: [{ words, kind: "destructive" }, { words: "Cancel", kind: "wayOut" }] });
  // The service names: its meeting service is not named in this app's words.
  L.serviceName = (svc) => (svc.id === "zoom" ? "Meetings" : svc.name || svc.id);
  L.BLURB = { zoom: "Your own meeting app\u2019s details, for calls in your rooms.", youtube: "Your YouTube channel, for uploading recordings.", workdrive: "Where recordings you share with editors are kept." };
  L.FIELDS = {
    zoom: [["sdkClientId", "Meeting app: Client ID"], ["sdkClientSecret", "Meeting app: Client Secret"], ["s2sAccountId", "Hosting app: Account ID"], ["s2sClientId", "Hosting app: Client ID"], ["s2sClientSecret", "Hosting app: Client Secret"]],
    youtube: [["clientId", "Google OAuth client ID"], ["clientSecret", "Google OAuth client secret"]],
  };
  // What a form sends: only what was typed. A blank secret keeps the saved one.
  L.patch = (typed) => Object.fromEntries(Object.entries(typed).filter(([, v]) => String(v).trim() !== "").map(([k, v]) => [k, String(v).trim()]));
  // The Connections rows of the account page: one per service, from what the server says and nothing else.
  //   services: GET /api/account/connections; tube: .../youtube/channels ({} when unread); drive: /api/workdrive/status ({} when unread)
  // A row: {id, name, state: "on"|"off"|"again"|"unset", text, button: ""|"connect"|"disconnect"|"reconnect", lines, more, own}.
  // `lines` are two or more YouTube channels, each {id, name, state: "on"|"again", button}.
  L.NOT_SET_UP = "Not set up on the service yet.";
  L.AGAIN = "Needs signing in again";
  L.connections = (services, tube, drive, vaultReady) => (services || []).map((s) => {
    const row = { id: s.id, name: L.serviceName(s), state: "off", text: L.BLURB[s.id] || "", button: "", lines: [], more: false, own: !!(L.FIELDS[s.id] && vaultReady) };
    if (s.id === "workdrive") {
      if (s.configured === false) return Object.assign(row, { state: "unset", text: L.NOT_SET_UP });
      if (!s.connected) return Object.assign(row, { button: "connect" });
      const again = !!(drive && drive.needsReconnect);
      return Object.assign(row, { state: again ? "again" : "on", text: again ? L.AGAIN : "Connected", button: again ? "reconnect" : "disconnect" });
    }
    if (s.id === "youtube") {
      const unset = !!tube && tube.configured === false;
      const channels = ((tube && tube.channels) || []).map((c) => ({ id: c.id, name: c.name || c.id, state: c.needsReconnect ? "again" : "on", button: c.needsReconnect && !unset ? "reconnect" : "disconnect" }));
      if (!channels.length) return Object.assign(row, unset ? { state: "unset", text: L.NOT_SET_UP } : { button: "connect" });
      const state = channels.some((c) => c.state === "on") ? "on" : "again";
      row.more = !unset;
      if (channels.length === 1) return Object.assign(row, { state, text: state === "on" ? "Connected \u00b7 " + channels[0].name : channels[0].name + " \u00b7 " + L.AGAIN, button: channels[0].button, channel: channels[0] });
      return Object.assign(row, { state, text: state === "on" ? "Connected" : L.AGAIN, lines: channels });
    }
    return row;   // nothing to connect from the web: the Mac app holds that sign-in
  });
  if (typeof module !== "undefined" && module.exports) module.exports = L; else root.RoomsLibrary = L;
})(this);
