// The side panel's Test, Heatmap and Laptop (CR47, controls-look 2 to 4), about the laptop in the big picture. Only what that laptop
// says it can do is shown. Everything goes to the laptop over the live connection; nothing typed or read here is logged or stored.
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, U = window.LabUI, K = window.LiveLink, P = window.LiveParts, H = window.LiveHeat, el = S.el;
  // The Mac app's standard preset (LabPresets.swift), and what "Put the laptop back" undoes of it.
  const PREPARE = { quit_apps: true, skip_unsaved: true, dnd: true, volume: 0.5, brightness: 0.8, hide_desktop_icons: true, keep_awake: true };
  const PUT_BACK = { dnd_off: true, release_keep_awake: true, show_desktop_icons: true };
  // Behind the arrow beside Restart, in the Mac's order.
  const MORE = [["power.display_wake", "Wake screen"], ["power.display_sleep", "Sleep display"], ["power.log_out", "Log out\u2026"], ["power.shutdown", "Shut down\u2026"], ["power.keep_awake", "Keep awake during session"]];
  const POWER = [["low", "Low power"], ["auto", "Automatic"], ["high", "High power"]];

  // o: {name(), lap(), conn() -> the link's record or undefined, role(), redraw(), next(lap, opener), rename(lap), delay(opener)}
  window.LivePanel = (o) => {
    const show = { clicks: false, pointer: false };
    let from = "recent", frame = 0;
    const x = () => o.conn();
    const live = () => { const c = x(); return c && c.link.state === "on" ? c : null; };
    const has = (name) => { const c = live(); return !!c && c.link.commands.includes(name); };
    const cap = (name) => { const c = live(); return !!c && c.link.caps.includes(name); };
    // What the laptop said over this connection, else nothing: an old connection's word is not shown.
    const said = (key) => { const c = live(); return c && c[key] && c[key + "Conn"] === c.link.conn ? c[key] : null; };
    const send = (msg) => { const c = live(); if (c) c.link.send(msg, "keys"); };

    // ---- what the laptop says
    function message(c, m) {
      if (m.type === "device.levels") { c.levels = m; c.levelsConn = c.link.conn; } else if (m.type === "device.info") { c.info = m; c.infoConn = c.link.conn; }
      else if (m.type === "test.progress") c.progress = (m.app ? m.app + ": " : "") + (m.reason || String(m.step || "").replace(/_/g, " ")) + (m.total ? " (" + m.index + " of " + m.total + ")" : "");
      else if (m.type === "command.result") { const done = (c.pending || {})[m.request_id]; if (done) { delete c.pending[m.request_id]; done(m); } }
      else if (m.type.startsWith("heat.")) { if (H.take(c.heat || (c.heat = H.state()), m, performance.now())) { later(); if (!/^heat\.(point|sum)$/.test(m.type)) o.redraw(); } return true; }
      else return false;
      o.redraw();
      return true;
    }
    // One command; what went wrong is said in the laptop's own sentence.
    function command(name, args, then) {
      const c = live();
      if (!c) return;
      const id = K.newId();
      (c.pending || (c.pending = {}))[id] = (r) => { if (!r.ok) Sh.toast(r.reason || "The laptop could not do that.", true); if (then) then(r, c); };
      c.link.send(Object.assign({ type: "command", request_id: id, name }, args), "keys");
    }

    // ---- the heatmap: asked of the open laptop only, and again after a new connection
    let asked = null;
    function ask() {
      const c = live(), want = (show.clicks || show.pointer) && cap("heat") ? c : null;
      const key = want ? want.link.conn : "";
      if (asked && (!want || asked.key !== key)) { if (asked.c.link.conn === asked.key) asked.c.link.send({ type: "heat", on: false }, "keys"); asked = null; }
      if (want && !asked) { want.heat = H.state(); want.link.send({ type: "heat", on: true }, "keys"); asked = { c: want, key }; }
    }
    let lastCanvas = null, lastLegend = null;
    function later() { if (!frame) frame = requestAnimationFrame(() => { frame = 0; paint(); }); }
    function paint(canvas, legend, aspect) {
      if (canvas) { lastCanvas = canvas; lastLegend = legend; canvas.dataset.aspect = aspect || 1.6; }
      if (!lastCanvas) return;
      const c = asked && asked.c === live() ? asked.c : null, on = !!c && !!c.heat;
      lastCanvas.hidden = !on;
      lastLegend.hidden = !on;
      if (on) H.draw(lastCanvas, H.layers(c.heat, from, performance.now()), show, Number(lastCanvas.dataset.aspect));
      P.patch(lastLegend, JSON.stringify([on, show]), () => (!on ? null : ["clicks", "pointer"].filter((k) => show[k]).map((k) => el("span", null, swatch(k), k === "clicks" ? "Clicks" : "Pointer"))));
    }
    const ageing = setInterval(() => { if (from === "recent") paint(); }, 1000);

    function swatch(kind) {
      const s = el("span", { class: "lv-swatch", "aria-hidden": "true" });
      s.style.background = H.COLORS[kind];
      return s;
    }
    const card = (title, ...kids) => el("section", { class: "lv-card" }, title ? el("h3", null, title) : null, ...kids);
    const toggle = (k, label, on, change, ...before) => {
      const s = U.check("lb-line switch lv-switch", on, label, ...before, el("span", { class: "lv-switchname" }, label));
      s.input.setAttribute("data-k", k);
      s.input.disabled = change === null;
      if (change) s.input.addEventListener("change", () => change(s.input.checked));
      return s.node;
    };
    const line = (k, label, run, value) => { const b = P.btn([el("span", null, label), value ? el("span", { class: "lb-sub" }, value) : null, Sh.icon("chev")], "lv-line", k, run); return b; };

    function heat(node) {
      const c = live(), h = c && c.heat, layers = h ? H.layers(h, from, performance.now()) : null, blocked = !!h && h.input === "blocked", can = cap("heat");
      const count = show.clicks && layers ? layers.clicks.length + (layers.clicks.length === 1 ? " click" : " clicks") : "Where they click";
      P.patch(node, JSON.stringify([!!c, can, show, from, blocked, count]), () => {
        if (!can) return el("p", { class: "lb-sub" }, c ? "This laptop’s agent is too old to send a live heatmap." : "The heatmap shows once " + o.name() + " is connected.");
        const row = (kind, label, hint, change) => el("div", { class: "lv-layer" + (kind === "gaze" ? " off" : "") }, swatch(kind), el("div", null, el("p", { class: "b" }, label, kind === "gaze" ? el("span", { class: "lb-tag sand" }, "Experimental") : null), el("p", { class: "lb-sub" }, hint)),
          toggle("heat" + kind, label, !!show[kind], change));
        const set = (kind) => (on) => { show[kind] = on; ask(); o.redraw(); };
        const seg = el("div", { class: "lb-seg small", role: "group", "aria-label": "From" }, ...[["recent", "Last 30 seconds"], ["all", "Since the start"]].map(([v, label]) =>
          P.btn(label, "lv-segbtn" + (from === v ? " on" : ""), "from" + v, () => { from = v; o.redraw(); }, { "aria-pressed": String(from === v) })));
        return [card("Show on the picture", row("clicks", "Clicks", count, blocked ? null : set("clicks")), row("pointer", "Pointer", "Where it rests", blocked ? null : set("pointer")), row("gaze", "Gaze", "Live gaze does not work on a lab\u2019s laptop yet.", null)),
          card("From", seg),
          blocked ? el("p", { class: "lb-notice bad", role: "status" }, o.name() + " may not read its pointer and clicks. Input Monitoring is off there.") : null,
          el("p", { class: "lb-sub" }, "Only the crew sees this. The tester does not.")];
      });
    }

    function test(node) {
      const l = o.lap(), c = live(), calibrate = cap("calibrate") && !window.LiveRules.noCamera(l, (c && c.link.laptopState) || {}), freed = l.finishing === "freed";
      P.patch(node, JSON.stringify([l.laptop, l.tester, !!l.finishing, freed, l.connected, has("test.prepare"), has("test.finish"), calibrate, c && c.progress]), () => [
        card("Tester", el("div", { class: "lb-split" }, el("p", { class: "b lv-testername" }, l.tester), freed ? null : P.btn("Rename", "soft small", "rename", () => o.rename(o.lap()))),
          l.finishing || !l.connected ? null : P.btn("Next tester", "soft", "next", (b) => o.next(o.lap(), b))),
        has("test.prepare") || calibrate ? card("Before the test",
          has("test.prepare") ? P.btn("Prepare the laptop", "soft", "prepare", (b) => U.confirm({ title: "Prepare " + o.name() + " for the test?", words: "Open apps are quit (unsaved ones are skipped), Do Not Disturb goes on, volume goes to 50% and brightness to 80%, desktop icons are hidden and it stays awake.", yes: "Prepare", cls: "primary", opener: b,
            run: () => { command("test.prepare", { preset: PREPARE }, (r, x2) => { x2.progress = r.ok ? "Ready for the test." : "Not ready. Something could not be done."; o.redraw(); }); return ""; } })) : null,
          calibrate ? P.btn(["Calibrate gaze", el("span", { class: "lb-tag sand" }, "Experimental")], "soft", "calibrate", () => send({ type: "calibrate" })) : null) : null,
        has("test.finish") ? card("After the test", P.btn("Put the laptop back", "soft", "putback", () => command("test.finish", { after: PUT_BACK }, (r, x2) => { x2.progress = r.ok ? "Put back." : "Some of it could not be put back."; o.redraw(); }))) : null,
        c && c.progress ? el("p", { class: "lb-sub", role: "status" }, c.progress) : null,
      ]);
    }

    // ---- volume and brightness. At most five a second while dragged; the last value always goes.
    const sliding = { at: 0, timer: 0 };
    function slide(key, value, make, now) {
      const go = () => { sliding.timer = 0; sliding.at = Date.now(); make(value); };
      clearTimeout(sliding.timer);
      if (now || Date.now() - sliding.at >= 200) go(); else sliding.timer = setTimeout(go, 200);
    }
    function slider(k, icon, label, make) {
      const input = el("input", { type: "range", min: "0", max: "100", step: "1", "data-k": k, "aria-label": label }), out = el("output", null);
      const move = (now) => { out.textContent = input.value + "%"; input.style.setProperty("--p", input.value + "%"); slide(k, Number(input.value) / 100, make, now); };
      input.addEventListener("input", () => move(false));
      input.addEventListener("change", () => move(true));
      return el("label", { class: "lv-level" }, P.icon(icon), el("span", null, label), input, out);
    }
    const setVolume = (level, muted) => { const c = live(); if (c && c.levels) c.levels = Object.assign({}, c.levels, { volume: level, muted }); send({ type: "device.set_volume", level, muted }); };

    function laptop(node) {
      const l = o.lap(), c = live();
      if (!c) { P.patch(node, "off" + l.name, () => el("p", { class: "lb-sub" }, "What " + l.name + " can do shows once it is connected.")); return; }
      const m = said("levels") || {}, info = said("info") || {}, outputs = c.outputs || [];
      if (has("audio.list_outputs") && c.outputsConn !== c.link.conn) { c.outputsConn = c.link.conn; command("audio.list_outputs", {}, (r, x2) => { x2.outputs = Array.isArray(r.outputs) ? r.outputs : []; o.redraw(); }); }
      const output = outputs.find((d) => d.current);
      const vol = m.volume !== undefined, bright = m.brightness !== undefined, mic = has("audio.set_input_volume") && info.input_volume !== undefined;
      const dark = has("display.appearance") && !!info.appearance, night = has("display.night_shift") && info.night_shift !== undefined, bt = m.bluetooth !== undefined;
      const modes = has("power.mode") && Array.isArray(info.power_modes) ? POWER.filter(([v]) => info.power_modes.includes(v)) : [];
      const power = ["lock", "sleep", "restart"].filter((v) => has("power." + v));
      const extra = MORE.filter(([name]) => has(name)).map(([name]) => name), keys = !!o.keys(), clip = has("clipboard.set") || has("clipboard.get");
      const key = JSON.stringify([l.laptop, vol, !!m.muted, bright, mic, dark && info.appearance, night && info.night_shift, bt && m.bluetooth, has("focus.dnd"), info.wifi && info.wifi.ssid, info.battery_percent, info.charging, info.os_version, modes.map((x2) => x2[0]), info.power_mode, output && output.id, outputs.length, power, extra, keys, clip, has("clipboard.set"), has("clipboard.get"), info.keep_awake, has("apps.open_url"), has("apps.open")]);
      P.patch(node, key, () => {
        const sound = [
          vol ? slider("volume", "sound", "Volume", (v) => setVolume(v, false)) : null,
          vol ? toggle("mute", "Mute", !!m.muted, (on) => { setVolume(live().levels.volume, on); o.redraw(); }) : null,
          mic ? slider("input", "mic", "Microphone", (v) => command("audio.set_input_volume", { level: v })) : null,
        ];
        if (outputs.length && has("audio.set_output")) {
          const menu = Sh.choiceMenu({ label: "Play through", current: output && output.id, alignRight: true, items: outputs.map((d) => ({ value: d.id, label: d.name })),
            onPick: (it) => command("audio.set_output", { device: it.value }, (r, x2) => { x2.outputsConn = ""; o.redraw(); }) });
          menu.host.querySelector("button").setAttribute("data-k", "output");
          sound.push(el("div", { class: "lb-split" }, el("span", null, "Play through"), menu.host));
        }
        const screen = [
          bright ? slider("brightness", "sun", "Brightness", (v) => { const c2 = live(); if (c2 && c2.levels) c2.levels = Object.assign({}, c2.levels, { brightness: v }); send({ type: "device.set_brightness", level: v }); }) : null,
          dark ? toggle("dark", "Dark mode", info.appearance === "dark", (on) => command("display.appearance", { mode: on ? "dark" : "light" })) : null,
          night ? toggle("night", /windows/i.test(info.os_version || "") ? "Night light" : "Night Shift", !!info.night_shift, (on) => command("display.night_shift", { on })) : null,
        ];
        const links = [
          bt ? toggle("bluetooth", "Bluetooth", !!m.bluetooth, (on) => {
            if (on) return send({ type: "device.set_bluetooth", on });
            o.redraw();
            U.confirm({ title: "Turn Bluetooth off on " + l.name + "?", words: "Its Bluetooth keyboard, mouse and headphones stop working.", yes: "Turn off", run: () => { send({ type: "device.set_bluetooth", on: false }); return ""; } });
          }) : null,
          // Do Not Disturb cannot be read, so it is two buttons and not a switch.
          has("focus.dnd") ? el("div", { class: "lb-split" }, el("span", null, "Do Not Disturb"), el("span", { class: "lv-pair" }, P.btn("On", "white small", "dndon", () => command("focus.dnd", { on: true })), P.btn("Off", "white small", "dndoff", () => command("focus.dnd", { on: false })))) : null,
          info.wifi && info.wifi.ssid ? el("div", { class: "lb-split" }, el("span", null, "Wi-Fi"), el("span", { class: "lb-sub" }, info.wifi.ssid)) : null,
        ];
        const battery = info.battery_percent === undefined ? "" : "Battery " + info.battery_percent + "%" + (info.charging ? ", charging" : "");
        const some = (list) => list.filter(Boolean).length > 0;
        return [
          some(sound) ? card("Sound", ...sound) : null,
          some(screen) ? card("Screen", ...screen) : null,
          some(links) ? card("Connections", ...links) : null,
          battery || modes.length ? card(battery || "Power", modes.length ? el("div", { class: "lb-seg small", role: "group", "aria-label": "Power mode" }, ...modes.map(([v, label]) =>
            P.btn(label, "lv-segbtn" + (info.power_mode === v ? " on" : ""), "power" + v, () => command("power.mode", { mode: v }), { "aria-pressed": String(info.power_mode === v) }))) : null) : null,
          card("", has("apps.open_url") || has("apps.open") ? line("open", "Open a website or app", (b) => openDialog(b)) : null, keys ? line("keys", keysTitle(), (b) => keysDialog(b)) : null, line("details", "Details and permissions", (b) => details(b))),
          power.length || extra.length ? el("div", { class: "lv-power" }, ...power.map((v) => P.btn(v === "lock" ? "Lock" : v === "sleep" ? "Sleep" : "Restart", "white", v, (b) => {
            if (v === "lock") return command("power.lock", {});
            askPower("power." + v, b);
          })), extra.length ? more(extra, !!info.keep_awake) : null) : null,
        ];
      });
      // Values move without the sliders being made again.
      for (const [k, v] of [["volume", m.volume], ["brightness", m.brightness], ["input", info.input_volume]]) {
        const input = node.querySelector('input[data-k="' + k + '"]');
        if (!input || v === undefined) continue;
        if (document.activeElement !== input) input.value = Math.round(v * 100);
        input.style.setProperty("--p", input.value + "%");
        input.parentNode.querySelector("output").textContent = k === "volume" && m.muted ? "Muted" : input.value + "%";
      }
    }

    // The Mac's questions (LabConfirmRules), asked before anything that ends what the tester is doing.
    function askPower(name, opener) {
      const n = o.name(), recording = o.lap().rec.state !== "off";
      const [title, words, yes] = {
        "power.sleep": ["Put " + n + " to sleep?", "Its picture and sound stop until it wakes.", "Sleep"],
        "power.restart": ["Restart " + n + "?", "Unsaved work on it may be lost.", "Restart " + n],
        "power.shutdown": ["Shut down " + n + "?", "Unsaved work on it may be lost. It then cannot be reached from here until somebody turns it on.", "Shut down " + n],
        "power.log_out": ["Log out of " + n + "?", "Apps with unsaved work may hold it up. It then cannot be reached from here until somebody logs in.", "Log out " + n],
      }[name];
      U.confirm({ title, words: recording ? "It is recording. Stop the recording first; the laptop refuses until then." : words, yes, opener,
        run: () => { command(name, name === "power.sleep" ? {} : { confirm: K.newId() }); return ""; } });
    }
    // The Mac's small arrow beside Restart.
    function more(offered, awake) {
      const menu = Sh.choiceMenu({ label: "More power choices", current: awake ? "power.keep_awake" : null, alignRight: true,
        items: MORE.filter(([name]) => offered.includes(name)).map(([value, label]) => ({ value, label })),
        onPick: (it) => {
          if (it.value === "power.shutdown" || it.value === "power.log_out") return askPower(it.value, menu.host.querySelector("button"));
          if (it.value !== "power.keep_awake") return command(it.value, {});
          const c = live(), info = said("info");
          if (!c || !info) return command(it.value, { on: !awake });
          c.info = Object.assign({}, info, { keep_awake: !awake }); o.redraw();
          command(it.value, { on: !awake }, (r, x2) => { if (!r.ok && x2.info) { x2.info = Object.assign({}, x2.info, { keep_awake: awake }); o.redraw(); } });
        } });
      menu.host.classList.add("lv-powermore");
      menu.host.querySelector("button").setAttribute("data-k", "powermore");
      return menu.host;
    }

    // ---- the clipboard. Its words are handed straight on: never kept, shown or logged.
    const keysTitle = () => (has("clipboard.set") || has("clipboard.get") ? "Keys, text and clipboard" : "Keys and text");
    function sendText(text) {
      const why = window.LiveRules.clipboard(text), n = o.name();
      if (why) return Sh.toast(why, true);
      command("clipboard.set", { text }, (r) => { if (r.ok) Sh.toast("Your clipboard is now on " + n + "."); });
    }
    function sendClipboard(opener) {
      // A browser may not let the page read it: then it is pasted in.
      const paste = () => U.dialog("Send clipboard", (body, close) => {
        const box = el("textarea", { class: "field", rows: "4", autocomplete: "off", spellcheck: "false", "aria-label": "What to send" });
        body.append(el("p", null, "Your browser did not let Lab read your clipboard. Paste it here."), box,
          el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), U.btn("Send", "primary", () => { const text = box.value; close(); sendText(text); })));
        setTimeout(() => box.focus(), 0);
      }, opener);
      if (!navigator.clipboard || !navigator.clipboard.readText) return paste();
      navigator.clipboard.readText().then(sendText, paste);
    }
    function getClipboard(opener) {
      const n = o.name();
      command("clipboard.get", {}, (r) => {
        if (!r.ok) return;
        const text = typeof r.text === "string" ? r.text : "";
        if (!text) return Sh.toast(n + "\u2019s clipboard has no text.");
        const done = () => Sh.toast("Copied " + n + "\u2019s clipboard to this computer.");
        // Some browsers copy only on a press, and the answer comes after one.
        const press = () => U.dialog("Get clipboard", (body, close) => {
          body.append(el("p", null, n + "\u2019s clipboard is here. Press Copy to put it on this computer."),
            el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), U.btn("Copy", "primary", () => {
              close();
              navigator.clipboard.writeText(text).then(done, () => Sh.toast("Your browser did not let Lab copy it.", true));
            })));
        }, opener);
        if (!navigator.clipboard || !navigator.clipboard.writeText) return Sh.toast("Your browser does not let Lab copy.", true);
        navigator.clipboard.writeText(text).then(done, press);
      });
    }

    // Keys a browser cannot send by being pressed, to the laptop one has control of. Nothing of it is logged here.
    // Keys go only while this page still has control.
    function press(strokes) {
      const h = o.keys();
      if (!h) return Sh.toast("You no longer have control.", true);
      for (const k of strokes) { h.key(k.key, true, k.modifiers); h.key(k.key, false, k.modifiers); }
    }
    function typeDialog(opener) {
      U.dialog("Type text on " + o.name(), (body, close) => {
        const box = el("textarea", { class: "field", rows: "4", autocomplete: "off", spellcheck: "false", "aria-label": "Text to type" });
        const wrong = el("p", { class: "msg err", role: "alert" });
        body.append(el("p", null, "Sent as key presses of a US keyboard, into whatever has the cursor there. Another layout may change some symbols."), box, wrong,
          el("div", { class: "lb-foot end" }, U.btn("Cancel", "soft", close), U.btn("Type it", "primary", () => {
            const t = window.LiveRules.typed(box.value);
            wrong.textContent = t.why;
            if (t.why) return box.focus();
            close();
            press(t.strokes);
          })));
        setTimeout(() => box.focus(), 0);
      }, opener);
    }
    function keysDialog(opener) {
      const info = said("info") || {};
      U.dialog(keysTitle(), (body, close) => {
        body.append(el("ul", { class: "lv-apps" }, ...window.LiveRules.keys(/windows|linux/i.test(info.os_version || "")).map((k) => el("li", null,
          P.btn([el("span", null, k.title), el("span", { class: "lb-sub" }, k.symbols)], "white lv-key", "key", () => { close(); press([k]); }, { "aria-label": k.title })))),
          el("div", { class: "lb-actions" }, U.btn("Type text\u2026", "soft", () => { close(); typeDialog(opener); }),
            has("clipboard.set") ? U.btn("Send clipboard", "soft", () => { close(); sendClipboard(opener); }) : null,
            has("clipboard.get") ? U.btn("Get clipboard", "soft", () => { close(); getClipboard(opener); }) : null));
      }, opener);
    }

    function openDialog(opener) {
      U.dialog("Open a website or app on " + o.name(), (body, close) => {
        if (has("apps.open_url")) {
          const box = el("input", { class: "field", type: "text", maxlength: "2000", autocomplete: "off", spellcheck: "false", placeholder: "example.com", "aria-label": "Web address" });
          const form = el("form", { class: "lv-add", novalidate: true }, box, el("button", { class: "btn primary", type: "submit" }, "Open"));
          const wrong = el("p", { class: "msg err", role: "alert" });
          form.addEventListener("submit", (e) => {
            e.preventDefault();
            const url = window.LiveRules.address(box.value);
            wrong.textContent = url === null ? "That is not a web address. Use http or https, with no user name or password." : "";
            if (!url) return box.focus();
            command("apps.open_url", { url });
            close();
          });
          body.append(form, wrong);
          setTimeout(() => box.focus(), 0);
        }
        if (has("apps.open") && has("apps.list")) {
          const list = el("ul", { class: "lv-apps" }, el("li", { class: "lb-sub" }, "Asking " + o.name() + " for its apps…"));
          body.append(el("p", { class: "label" }, "Apps that are open"), list);
          command("apps.list", {}, (r) => list.replaceChildren(...(Array.isArray(r.apps) && r.apps.length
            ? r.apps.map((a) => el("li", null, U.btn(a.name, "white", () => { command("apps.open", { bundle_id: a.bundle_id }); close(); })))
            : [el("li", { class: "lb-sub" }, "None to show.")])));
        }
        body.append(el("div", { class: "lb-foot end" }, U.btn("Close", "soft", close)));
      }, opener);
    }

    function details(opener) {
      const info = said("info") || {}, c = live(), l = o.lap();
      U.dialog(l.name, (body, close) => {
        const fact = (k, v) => (v ? [el("dt", null, k), el("dd", null, v)] : []);
        const gb = (n) => (typeof n === "number" ? Math.floor(n / 1e9) + " GB free" : "");
        body.append(el("dl", { class: "lb-facts plain" }, ...fact("Model", info.model_name || l.kind), ...fact("System", info.os_version), ...fact("Chip", info.chip), ...fact("Disk", gb(info.disk_free_bytes))));
        const st = (c && c.link.laptopState) || {};
        const rows = ["screen", "camera", "mic", "accessibility", "input"].map((k) => {
          const name = window.LabRules.permission(k);
          const missing = (l.missing || []).includes(k) || st[k] === "denied";
          if (!missing && st[k] === undefined) return null;
          return el("li", { class: "lb-split" }, el("span", null, name), el("span", { class: "lv-pair" }, el("span", { class: "lb-sub" }, missing ? "Off" : "On"),
            missing && cap("ask") ? U.btn("Ask", "white small", () => send({ type: "permission.ask", permission: k }), { "aria-label": "Ask on " + l.name + " for " + name }) : null));
        }).filter(Boolean);
        if (rows.length) body.append(el("p", { class: "label" }, "Permissions"), el("ul", { class: "lv-apps" }, ...rows));
        body.append(el("div", { class: "lb-actions" },
          cap("identify") ? U.btn("Show which laptop this is", "soft", () => send({ type: "identify" })) : null,
          U.btn("Connection details", "soft", () => { close(); o.delay(opener); })),
          el("div", { class: "lb-foot end" }, U.btn("Done", "primary", close)));
      }, opener);
    }

    return {
      message, test, heat, laptop,
      // After each drawing of the page: the heatmap follows the open laptop and lies on its picture.
      overlay(canvas, legend, aspect) { ask(); paint(canvas, legend, aspect); },
      stop() { clearInterval(ageing); },
    };
  };
})();
