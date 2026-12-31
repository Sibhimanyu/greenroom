// /rooms/account/: who is signed in, the Macs signed in (#macs), the connections (#connections) and Sign out. The same calls
// as the older account page.
"use strict";
(function () {
  const L = window.RoomsLibrary;
  window.RoomsNet.start((net) => window.RoomsPage(net, (p) => {
    const { el, D, api } = p, Si = window.GreenroomSignin, { icon } = window.RoomsShell;
    const unreachable = "Can\u2019t reach Greenroom. Try again.";
    const section = (id, title, ...kids) => el("section", { id }, el("h2", {}, title), kids);
    const macs = section("macs", "Signed-in Macs", window.GrLoad.ghost("rows"));
    const conns = section("connections", "Connections", window.GrLoad.ghost("rows"));
    let said = null;
    const say = (text) => { said.textContent = text; said.scrollIntoView({ block: "nearest" }); };
    const failed = (r) => say(r.status === 0 ? unreachable : L.said(r.body.message || r.body.error, ""));
    const button = (cls, words, press, label) => { const b = el("button", { type: "button", class: cls, "aria-label": label || null, onclick: async () => { b.disabled = true; b.classList.add("busy"); say(""); await press(); b.disabled = false; b.classList.remove("busy"); } }, words); return b; };
    const put = (host, ...kids) => host.replaceChildren(host.firstChild, ...kids.flat().filter(Boolean));
    // A list already shown stays when it cannot be read again: nothing on it to press, one line, asked again by itself.
    const LOST = "Can\u2019t reach Greenroom. Trying again.", waits = new Map();
    const held = (host, redo) => {
      if (!host.querySelector(".setcard, .nothing, .conns")) return false;
      say(LOST);
      for (const b of host.querySelectorAll("button")) b.disabled = true;
      clearTimeout(waits.get(host)); waits.set(host, setTimeout(redo, 4000));
      return true;
    };
    const back = () => { if (said.textContent === LOST) said.textContent = ""; };

    async function drawMacs() {
      const r = await api("/api/account/devices");
      if (r.status === 401) return p.signin();
      if (r.status !== 200) return held(macs, drawMacs) || put(macs, el("p", { class: "faint" }, "Couldn\u2019t load your Macs. Reload to try again."));
      back();
      const list = r.body.devices || [];
      put(macs, list.length ? el("div", { class: "setcard" }, list.map((d) => el("div", { class: "item person" }, el("span", {}, d.name, el("small", { class: "faint" }, d.current ? "This one" : d.lastSeen ? "Last seen " + p.when(d.lastSeen) : "")),
        button("quiet", "Remove", async () => D.ask(el, L.ask("Remove " + d.name + "?", "It is signed out the next time it connects.", "Remove"), async () => {
          const x = await api("/api/account/devices/" + encodeURIComponent(d.id) + "/revoke", "POST", {});
          if (x.status !== 200) return failed(x);
          drawMacs();
        }), "Remove " + d.name))))
        : el("p", { class: "nothing" }, "No Mac is signed in. In Greenroom on your Mac, open Settings, Account, then Sign in."));
    }

    // Connecting leaves for the service's own page in this tab; it comes back here.
    async function connect(path) {
      const r = await api(path, "POST", { next: "/rooms/account/#connections" });
      if (r.status === 200 && r.body.url) return location.assign(r.body.url);
      failed(r);
    }
    const post = async (path, method) => { const r = await api(path, method || "POST", method === "DELETE" ? undefined : {}); if (r.status !== 200) return failed(r); await drawConnections(); };

    function ownApp(svc) {
      const fields = (svc.ownApp && svc.ownApp.fields) || {}, inputs = {};
      const rows = L.FIELDS[svc.id].map(([key, label]) => {
        const f = fields[key] || {};
        inputs[key] = el("input", { class: "linkbox", type: f.secret || /Secret$/.test(key) ? "password" : "text", autocomplete: "off", spellcheck: "false", placeholder: f.set ? (f.secret ? "Saved. Type to replace" : "") : "" });
        if (!f.secret && f.value) inputs[key].value = f.value;
        return el("label", { class: "ownfield" }, el("span", {}, label), inputs[key]);
      });
      const set = !!(svc.ownApp && svc.ownApp.set);
      const form = el("form", { class: "ownform", novalidate: true }, rows, el("div", { class: "acts" }, el("button", { type: "submit", class: "primary" }, "Save"),
        set && button("quiet", "Remove these details", async () => D.ask(el, L.ask("Remove these details?", "Calls and uploads stop using them.", "Remove"), () => post("/api/account/connections/" + svc.id + "/own-app/remove")))));
      form.addEventListener("submit", async (e) => {
        e.preventDefault();
        const patch = L.patch(Object.fromEntries(Object.entries(inputs).map(([k, i]) => [k, i.value])));
        if (!Object.keys(patch).length) return say("Nothing to save.");
        const r = await api("/api/account/connections/" + svc.id + "/own-app", "POST", { fields: patch });
        if (r.status !== 200) return failed(r);
        await drawConnections();
        say("Saved.");
      });
      return el("details", { class: "own", "data-svc": svc.id }, el("summary", {}, set ? "Your own app is saved" : "Use your own app"), form);
    }

    const off = (name, text, path, body, then) => async () => D.ask(el, L.ask("Disconnect" + (name ? " " + name : "") + "?", text, "Disconnect"), async () => {
      const x = await api(path, "POST", body);
      if (x.status !== 200) return failed(x);
      then();
    });
    const WORDS = { connect: "Connect", disconnect: "Disconnect", reconnect: "Reconnect" };
    const START = { workdrive: "/api/workdrive/connect", youtube: "/api/connections/youtube/connect" };
    // The one button of a line, always at its right.
    function act(row, line) {
      const kind = line.button, ch = line.channel || (line === row ? null : line), who = ch ? ch.name : row.name;
      if (!kind) return null;
      const press = kind !== "disconnect" ? () => connect(START[row.id]) : disconnect(row, ch);
      return button(kind === "disconnect" ? "quiet act" : "primary act", WORDS[kind], press, WORDS[kind] + " " + who);
    }
    const disconnect = (row, ch) => (row.id === "workdrive"
      ? off("", "Editors can no longer save to it.", "/api/workdrive/disconnect", {}, drawConnections)
      : off(ch.name, "Recordings can no longer be uploaded to it.", "/api/connections/youtube/disconnect", { channelId: ch.id }, drawConnections));
    // The line under a name. A connection that needs signing in again can still be taken away.
    function under(row, line, text) {
      const ch = line.channel || (line === row ? null : line);
      return el("small", { class: "state " + line.state }, line.state === "on" && icon("tick"), el("span", {}, text),
        line.button === "reconnect" && button("textbtn", "Disconnect", disconnect(row, ch), "Disconnect " + (ch ? ch.name : row.name)));
    }
    const card = (row, svc) => el("div", { class: "item conn", "data-svc": row.id },
      el("div", { class: "connrow" }, el("span", { class: "svcicon" }, icon(row.id)), el("span", { class: "connwords" }, el("h3", {}, row.name), under(row, row, row.text)), act(row, row)),
      row.lines.map((c) => el("div", { class: "connrow chan" }, el("span", { class: "connwords" }, el("b", {}, c.name), c.state === "again" && under(row, c, L.AGAIN)), act(row, c))),
      row.more && el("div", { class: "more-acts" }, button("quiet", "Connect another channel", () => connect(START.youtube))),
      row.own && ownApp(svc));

    async function drawConnections() {
      const r = await api("/api/account/connections");
      if (r.status === 401) return p.signin();
      if (r.status !== 200) return held(conns, drawConnections) || put(conns, el("p", { class: "faint" }, "Couldn\u2019t load your connections. Reload to try again."));
      back();
      const services = r.body.services || [];
      const read = async (path) => { const x = await api(path); return x.status === 200 ? x.body : {}; };
      const [tube, drive] = await Promise.all([
        services.some((s) => s.id === "youtube") ? read("/api/connections/youtube/channels") : {},
        services.some((s) => s.id === "workdrive" && s.connected) ? read("/api/workdrive/status") : {}]);
      const open = [...conns.querySelectorAll("details[open]")].map((d) => d.getAttribute("data-svc"));
      put(conns, el("div", { class: "setcard conns" }, L.connections(services, tube, drive, r.body.vaultReady).map((row) => card(row, services.find((s) => s.id === row.id)))));
      for (const d of conns.querySelectorAll("details")) if (open.includes(d.getAttribute("data-svc"))) d.open = true;
    }

    said = el("p", { class: "status-line said-line", role: "status" });
    p.main(el("h1", { class: "rectitle" }, "Your account"), said,
      el("div", { class: "setcard" }, el("div", { class: "item person", id: "profile" }, el("span", {}, p.me.name || p.me.email || "You", p.me.name && el("small", { class: "faint" }, p.me.email || "")),
        button("quiet", "Sign out", async () => { try { await Si.signOut("/rooms/"); } catch (_) { say("Couldn\u2019t sign out. Check your connection."); } }))),
      macs, conns);
    Promise.all([drawMacs(), drawConnections()]).then(() => { const at = location.hash === "#macs" ? macs : location.hash === "#connections" ? conns : null; if (at) at.scrollIntoView(); });
  }, ""));
})();
