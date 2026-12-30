// "Chat with the team": the panel itself (hostchat.js says what it shows, and when it may hold words).
"use strict";
(function (root) {
  let R = null;
  // ---------- the panel
  function el(doc, tag, cls, text) { const e = doc.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; }
  function panel(doc, acts, media) {
    const box = el(doc, "aside", "hc hc-panel"), head = el(doc, "div", "hc-head"), title = el(doc, "h2", "hc-title", "Chat with the team"), under = el(doc, "p", "hc-under"), held = el(doc, "p", "hc-under hc-tip"), ask = el(doc, "button", "hc-ask", "Turn on notifications"), again = el(doc, "button", "hc-ask", "Show my screen again");
    const shut = el(doc, "button", "hc-x", "\u00d7"); shut.type = "button"; shut.setAttribute("aria-label", "Close chat");
    const list = el(doc, "div", "hc-lines"), wait = el(doc, "p", "hc-wait", "Messages show once this whole page is in view.");
    const form = el(doc, "form", "hc-form"), field = el(doc, "textarea", "hc-field"), go = el(doc, "button", "hc-send", "Send");
    // nothing the browser draws over the field: a list of suggestions would be outside the panel
    field.rows = 1; field.maxLength = R.MAX_TEXT; field.setAttribute("aria-label", "Message the team"); field.placeholder = "Message the team"; go.type = "submit";
    field.spellcheck = false; field.autocomplete = "off"; field.setAttribute("autocorrect", "off");
    box.setAttribute("aria-label", "Chat with the team"); list.setAttribute("role", "log"); under.setAttribute("role", "status");
    ask.type = "button"; again.type = "button";
    again.addEventListener("click", () => acts.showAgain());
    head.append(title, shut, under, held, again, ask); form.append(field, go); box.append(head, list, wait, form);
    list.hidden = form.hidden = held.hidden = under.hidden = ask.hidden = again.hidden = true;
    ask.addEventListener("click", () => acts.notifications());
    const extra = media ? media.panel({ box, form, field }) : null;
    const newer = el(doc, "button", "grc-new", "New messages"); newer.type = "button"; newer.hidden = true;
    box.insertBefore(newer, form);
    let composer = null;
    // What is half written stays when the panel is closed (`acts` outlives it).
    field.value = acts.drafted || "";
    field.addEventListener("input", () => { acts.drafted = field.value; });
    const submit = () => { if (acts.send(field.value)) { field.value = ""; acts.drafted = ""; } field.focus(); if (composer) composer.update(); };
    form.addEventListener("submit", (e) => { e.preventDefault(); submit(); });
    if (root.GrComposer) {
      composer = root.GrComposer.make({ field, send: go, submit, has: () => !!form.querySelector(".hc-thumb") });
      root.GrComposer.phone();
      root.GrComposer.keepEnd(list);
      if (root.MutationObserver) new root.MutationObserver(() => composer.update()).observe(form, { childList: true, subtree: true });
    } else field.addEventListener("keydown", (e) => { if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); submit(); } });
    const atEnd = () => !(list.scrollHeight - list.scrollTop - list.clientHeight >= 40);
    list.addEventListener("scroll", () => { if (atEnd()) newer.hidden = true; });
    newer.addEventListener("click", () => { list.scrollTop = list.scrollHeight; newer.hidden = true; });
    shut.addEventListener("click", () => acts.close());
    let drawn = null;
    return {
      box,
      // words are on the page only while `show`
      draw(lines, show, note, tip, offer, stuck) {
        ask.hidden = !offer; again.hidden = !stuck;
        under.textContent = note; under.hidden = !note;
        held.textContent = tip; held.hidden = !tip;
        wait.hidden = show || !!note; list.hidden = !show; form.hidden = !show;
        if (extra) { if (show) extra.draw(); else media.hide(); }
        const key = show ? JSON.stringify(lines, (k, v) => (k === "blob" ? undefined : v)) : "";
        if (key === drawn) { if (show && media) lines.forEach((l) => { if (l.file) media.body(l); }); return; }
        const follow = drawn === null || drawn === "" || atEnd() || (lines.length && lines[lines.length - 1].mine), was = list.scrollTop;
        drawn = key; list.textContent = "";
        if (!show) { newer.hidden = true; return; }
        if (!lines.length) list.appendChild(el(doc, "p", "hc-empty", "No messages yet."));
        lines.forEach((l) => {
          const item = el(doc, "div", "hc-line" + (l.mine ? " mine" : ""));
          if (l.who) item.appendChild(el(doc, "b", "hc-who", l.who));
          if (l.quote) item.appendChild(el(doc, "p", "hc-quote", l.quote.name + ": " + l.quote.text));
          if (l.file && media) item.appendChild(media.body(l));
          if (l.text) item.appendChild(el(doc, "p", "hc-text", l.text));
          if (l.mine && l.state === "failed") { const again = el(doc, "button", "hc-failed", "Not sent. Press to try again"); again.type = "button"; again.addEventListener("click", () => acts.retry(l.id)); item.appendChild(again); }
          list.appendChild(item);
        });
        if (follow) list.scrollTop = list.scrollHeight;
        else list.scrollTop = was;
        newer.hidden = follow || !lines.length || lines[lines.length - 1].mine;
      },
    };
  }

  root.GreenroomHostChatPanel = { create(doc, acts, rules, media) { R = rules; return panel(doc, acts, media); } };
})(window);
