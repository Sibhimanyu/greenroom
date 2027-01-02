// Adding a laptop (CR8, LA5): the commands, the six-digit code, the wait for the laptop's own yes, then "Laptop added".
// LabJoin.create({me, lab: {place, name}, first, foot(), done(laptop) -> [nodes]}) -> {node, stop()}
"use strict";
(function () {
  const S = window.GreenroomSignin, Sh = window.GreenroomShell, U = window.LabUI, el = S.el;
  const BASE = "https://sibhimanyu.github.io/greenroom/lab/";
  const COMMANDS = [["Mac", ["curl -fsSL " + BASE + "install.sh | sudo sh", "sudo grlab join"]], ["Windows", ["irm " + BASE + "install.ps1 | iex", "grlab join"]]];
  const EVERY = 3000;

  const command = (os, text, what) => el("div", { class: "lb-cmd" }, el("code", null, text), U.copy(text, os + what));
  // Only the install command: for a laptop that is already in a lab and has an old agent. `os`: what the laptop says it runs.
  function install(os) {
    const wanted = /^windows/i.test(os || "") ? ["Windows"] : /^mac/i.test(os || "") ? ["Mac"] : ["Mac", "Windows"];
    return COMMANDS.filter(([name]) => wanted.includes(name)).map(([name, list]) => el("div", { class: "lb-os" },
      el("h3", null, name === "Mac" ? "Mac, in Terminal" : "Windows, in PowerShell as administrator"), command(name, list[0], " install command")));
  }

  function create(o) {
    const node = el("div", { class: "lb-join" });
    let timer = 0, alive = true, turn = 0;   // turn: a newer wait, or Start again, ends the older one
    const stop = () => { alive = false; clearTimeout(timer); };
    const path = "/" + U.enc(o.lab.place) + "/laptops";
    const step = (n, title, sub, ...kids) => el("section", { class: "lb-card pad", "aria-label": title }, el("h2", { class: "lb-step" }, el("span", { "aria-hidden": "true" }, String(n)), title), el("p", { class: "lb-sub in" }, sub), ...kids);

    function form(said) {
      const cmds = COMMANDS.map(([os, list]) => el("div", { class: "lb-os" }, el("h3", null, os),
        ...list.map((text, i) => command(os, text, i ? " join command" : " install command"))));
      const boxes = el("div", { class: "boxes", role: "group", "aria-label": "Six digit code" });
      const inputs = [0, 1, 2, 3, 4, 5].map((i) => el("input", { type: "text", inputmode: "numeric", pattern: "[0-9]*", autocomplete: i ? "off" : "one-time-code", "aria-label": "Digit " + (i + 1) + " of 6" }));
      boxes.append(...inputs);
      const msg = el("p", { class: "msg" + (said ? " err" : ""), role: "alert" }, said || "");
      const add = el("button", { class: "btn primary", type: "submit" }, "Add laptop");
      const put = (from, text) => {
        const digits = text.replace(/\D/g, "").split("");
        if (!digits.length) return false;
        if (digits.length >= 6) from = 0;
        for (let i = from; i < 6 && digits.length; i++) { inputs[i].value = digits.shift(); inputs[Math.min(5, i + 1)].focus(); }
        return true;
      };
      inputs.forEach((x, i) => {
        x.addEventListener("input", () => { const v = x.value; x.value = ""; put(i, v); });
        x.addEventListener("paste", (e) => { e.preventDefault(); put(i, (e.clipboardData && e.clipboardData.getData("text")) || ""); });
        x.addEventListener("keydown", (e) => {
          if (e.key === "Backspace" && !x.value && i) { e.preventDefault(); inputs[i - 1].value = ""; inputs[i - 1].focus(); }
          else if (e.key === "ArrowLeft" && i) { e.preventDefault(); inputs[i - 1].focus(); }
          else if (e.key === "ArrowRight" && i < 5) { e.preventDefault(); inputs[i + 1].focus(); }
        });
      });
      const f = el("form", { novalidate: true, class: "lb-code" }, boxes, add);
      f.addEventListener("submit", async (e) => {
        e.preventDefault();
        const code = inputs.map((x) => x.value).join("");
        if (code.length !== 6) { msg.textContent = "Type all six digits."; msg.className = "msg err"; return; }
        add.disabled = true;
        const r = await U.call(o.me, path + "/claim", "POST", { code });
        if (r.status === 200) return wait(r.body);
        add.disabled = false; msg.className = "msg err";
        msg.textContent = r.status === 404 ? "That code is not waiting. Check the code on the laptop, or run the join command again for a new one." : U.why(r, "Couldn’t add the laptop.");
      });
      node.replaceChildren(
        el("div", { class: "lb-mid-head" }, el("h1", null, o.first ? "Add your first laptop" : "Add a laptop"), el("p", { class: "lb-muted" }, "Do this with the laptop next to you. Its administrator password is needed.")),
        step(1, "On the laptop, run", "A set-up window then opens on the laptop. Allow what it asks for, then press Get a code. Mac: in Terminal. Windows: in PowerShell, as administrator.", ...cmds),
        step(2, "Type the code the laptop shows", "It works once, and is good for 10 minutes. Then say yes on the laptop. A Mac also asks for an administrator’s password.", f, msg),
        o.foot());
    }

    function wait(claim) {
      let misses = 0;
      node.replaceChildren(el("div", { class: "lb-mid lb-answer wait" }, el("span", { class: "lb-circle", "aria-hidden": "true" }, U.icon("laptop")),
        el("h1", null, "Now answer on the laptop"), el("p", { class: "lb-muted", role: "status" }, claim.name + " asks whether to join " + o.lab.name + ". Say yes there."),
        el("div", { class: "lb-actions" }, U.btn("Start again", "soft", () => { clearTimeout(timer); turn++; form(); }))), o.foot());
      const mine = ++turn;
      const poll = async () => {
        if (!alive || mine !== turn) return;
        const r = await U.call(o.me, path, "GET");
        if (!alive || mine !== turn) return;
        if (r.status === 200) {
          const added = (r.body.laptops || []).find((l) => l.join === claim.join);
          if (added) return done(added);
          const j = (r.body.joining || []).find((x) => x.join === claim.join);
          if (j && j.state === "refused") return form("The laptop said no. Run the join command again to get a new code.");
          misses = j ? 0 : misses + 1;
          if (misses > 1) return form("The code ran out. Run the join command again to get a new one.");
        }
        timer = setTimeout(poll, EVERY);
      };
      timer = setTimeout(poll, EVERY);
    }

    function done(laptop) {
      const name = el("p", { class: "lb-name" }, laptop.name);
      const rename = U.btn("Rename", "white small", (b) => U.ask({
        title: "Rename laptop", label: "Laptop name", value: name.textContent, yes: "Rename", opener: b,
        run: async (t) => {
          if (!t) return "Give the laptop a name.";
          const r = await U.call(o.me, path + "/" + U.enc(laptop.laptop), "PATCH", { name: t });
          if (r.status === 404) return "Someone removed this laptop.";
          if (r.status !== 200) return U.why(r, "Couldn’t rename.");
          name.textContent = r.body.name; return "";
        },
      }));
      const h = el("h1", { tabindex: "-1" }, "Laptop added");
      node.replaceChildren(el("div", { class: "lb-mid lb-answer yes" }, el("span", { class: "lb-circle", "aria-hidden": "true" }, U.icon("check")), h,
        el("p", { class: "lb-muted" }, "The laptop confirmed that it joins " + o.lab.name + "."),
        el("div", { class: "lb-row lb-added" }, U.laptopBox(), el("div", { class: "lb-named" }, name, el("p", { class: "lb-sub" }, laptop.kind)), U.tag(laptop.online ? "Online" : "Offline", laptop.online ? "g" : "off"), rename),
        el("div", { class: "lb-actions" }, U.btn("Add another laptop", "soft", () => form()), ...o.done(laptop))));
      h.focus({ preventScroll: true });
    }

    form();
    return { node, stop };
  }
  window.LabJoin = { create, install };
})();
