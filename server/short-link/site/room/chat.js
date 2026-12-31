// The room's chat: the lines, replies, who reads what you type, and "Not sent". room.js says when a line arrives and
// sends what is typed. Everything another person wrote is put on the page as text, never as HTML.
"use strict";
(function (root) {
  // `first()` is the host's first name or "", `isOpen()` whether the chat is on the screen.
  // `arrived(who, text)` hears a line that came while the chat was out of sight. `alone`: every line is for the host
  // and nobody else (the second camera's page), so there is no choosing who reads it.
  root.RoomChat = { make({ document, rules: R, tell, first, isOpen, arrived, alone: only }) {
    const $ = (id) => document.getElementById(id);
    let unread = 0, answering = null, attached = null, hostLabel = "To the host";
    const kept = [];    // the lines a quote can go back to

    function count() {
      $("unread").hidden = !unread;
      $("unread").textContent = unread > 99 ? "99+" : String(unread);
      $("chatButton").setAttribute("aria-label", unread ? "Chat, " + unread + " unread" : "Chat");
    }

    function element(tag, className, text) {
      const made = document.createElement(tag);
      if (className) made.className = className;
      if (text !== undefined) made.textContent = text;
      return made;
    }
    // `media`: a picture or video's own element, with or without words.
    function line(name, text, at, reply, mine, secret, media) {
      text = String(text || "").slice(0, 2000);
      if (!text && !media) return;
      name = mine ? "You" : R.name(name) || "Guest";
      const list = $("chat"), bottom = list.scrollHeight - list.scrollTop - list.clientHeight < 40;
      const li = element("li", mine ? "mine" : "");
      const who = element("span", secret ? "who secret" : "who", R.heading(name, mine, secret, first()));
      const time = new Date(Number(at) || Date.now());
      const stamp = element("time", "", time.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }));
      stamp.dateTime = time.toISOString();
      who.append(" ", stamp);
      li.append(who);
      const answered = R.reply(reply);
      if (answered) li.append(quoted(answered, secret));
      const said = element("div", "said"), words = element("p", "text");
      words.hidden = !text;
      for (const part of R.links(text)) {
        if (!part.href) { words.append(part.text); continue; }
        const a = element("a", "", part.text);
        a.href = part.href; a.target = "_blank"; a.rel = "noopener noreferrer";
        words.append(a);
      }
      const back = element("button", "reply");
      back.type = "button";
      back.setAttribute("aria-label", "Reply to " + (mine ? "your message" : name));
      back.append(replyArrow());
      // An answer goes where its line went.
      back.addEventListener("click", () => answer({ name: known, text: R.snippet(text) || (media.kind === "video" ? "a video" : media.kind === "picture" ? "a picture" : "a file"), secret: !!secret }));
      if (media) {
        const both = element("div", "with");
        both.append(media.element, words);
        said.append(both, back);
      } else said.append(words, back);
      li.append(said);
      list.append(li);
      // The person who wrote it is named as others know them.
      const known = mine ? R.name($("name").value) : name;
      kept.push({ li, name: known, mine, text, secret: !!secret, media });
      if (kept.length > 200) kept.shift();
      // A picture takes its height once it is read: the newest stays in sight.
      if (media && (bottom || mine)) for (const read of ["load", "loadedmetadata"]) media.element.addEventListener(read, () => { list.scrollTop = list.scrollHeight; }, true);
      while (list.children.length > 200) list.firstChild.remove();
      $("chatEmpty").hidden = true;
      if (bottom || mine) list.scrollTop = list.scrollHeight;
      // Reading older lines: the new one waits below, and says so.
      else if (isOpen()) $("newer").hidden = false;
      if (!mine && !isOpen()) {
        unread += 1; count();
        if (arrived) arrived(R.heading(name, mine, secret, first()), text || (media.kind === "video" ? "Sent a video" : "Sent a picture"));
      }
      return li;
    }
    // What is answered: the name and the line, a small picture for a picture, and a press goes to it. A private line
    // is found only by a private answer.
    function quoted(to, secret) {
      const words = to.name ? to.name + ": " + to.text : to.text;
      const found = kept.slice().reverse().find((k) => (secret || !k.secret)
        && (k.name === to.name || (k.mine && to.name === "You"))
        && (k.text ? R.snippet(k.text) === to.text : !!k.media && to.text === "a " + k.media.kind));
      if (!found || !found.li.scrollIntoView) return element("span", "quote", words);
      const go = element("button", "quote");
      go.type = "button";
      go.setAttribute("aria-label", "In answer to " + words + ". Go to it");
      const picture = found.media && found.media.kind === "picture" && found.media.element.querySelector("img");
      if (picture) {
        const small = element("img");
        small.src = picture.src; small.alt = "";
        go.append(small);
      }
      go.append(element("span", "", words));
      go.addEventListener("click", () => {
        found.li.scrollIntoView({ block: "center" });
        found.li.classList.add("marked");
        setTimeout(() => found.li.classList.remove("marked"), 1600);
      });
      return go;
    }
    function replyArrow() {
      const ns = "http://www.w3.org/2000/svg";
      const svg = document.createElementNS(ns, "svg"), path = document.createElementNS(ns, "path");
      svg.setAttribute("viewBox", "0 0 24 24"); svg.setAttribute("aria-hidden", "true");
      path.setAttribute("d", "M10 8L5 12.5 10 17M5.5 12.5H13c4 0 6 2 6 5.5");
      svg.append(path);
      return svg;
    }
    // ---- who reads it: everyone, or the host alone ----

    // Only a Mac that takes private lines says its host's name.
    function hostNamed(name) {
      $("who").hidden = !name && !only;
      hostLabel = "To " + (first() || "the host");
      readers($("to").value === "host");
    }
    function readers(wanted) {
      const alone = only || wanted;
      $("to").value = alone ? "host" : "";
      $("to").textContent = alone ? hostLabel : "To everyone";
      $("readers").textContent = R.readers(alone, first());
      $("line").setAttribute("aria-label", alone ? "Message only " + (first() || "the host") : "Message everyone");
      $("line").placeholder = $("line").getAttribute("aria-label");
      redo();
    }
    // The box and its button, again: the page changed what is in it.
    function redo() { if (composer) composer.update(); }
    function failed(yes) { $("sayTrouble").hidden = !yes; $("sayAgain").hidden = !yes; $("sayTrouble").textContent = yes ? "Not sent." : ""; }
    // Turning back to everyone lets go of a private line being answered: its words must not go with it.
    function chose() {
      const alone = $("to").value === "host";
      if (!alone && answering && answering.secret) answer(null);
      else readers(alone);
      $("line").focus();
    }

    // Our own menu of the two, never the browser's.
    function pickReader() {
      if (!window.GrMenu) return;
      const alone = $("to").value === "host";
      window.GrMenu.open({ anchor: $("to"), label: "Send to", onPick: (id) => { $("to").value = id === "host" ? "host" : ""; chose(); },
        items: [{ id: "everyone", name: "To everyone", face: false, chosen: !alone }, { id: "host", name: hostLabel, face: false, chosen: alone }] });
    }
    function answer(to) {
      answering = to;
      $("replying").hidden = !to;
      $("replyingTo").textContent = to ? (to.secret ? "Replying privately: " : "Replying to " + to.name + ": ") + to.text : "";
      readers(!!(to && to.secret));
      $("line").focus();
    }
    function send(event) {
      event.preventDefault();
      const text = $("line").value.trim();
      const alone = $("to").value === "host";
      if (attached && attached.waiting()) {
        const went = attached.send(text, alone, answering);
        if (!went) return;
        failed(false);
        $("line").value = ""; redo();
        return answer(null);
      }
      if (!text) return;
      const words = R.outgoing(text, answering, alone);
      const sent = tell(words);
      failed(!sent);
      if (!sent) return;
      line("You", text, Date.now(), answering, true, words.type === "private");
      $("line").value = ""; redo();
      answer(null);
    }

    const composer = root.GrComposer ? root.GrComposer.make({ field: $("line"), send: $("sendLine"), submit: () => $("say").requestSubmit(), has: () => !!attached && !!attached.waiting() }) : null;
    if (root.GrComposer) {
      root.GrComposer.phone();
      root.GrComposer.keepEnd($("chat"));
      // A picture chosen or dropped from what waits to go: the button knows.
      if (root.MutationObserver) new root.MutationObserver(redo).observe($("tray"), { childList: true, attributes: true });
      $("chat").addEventListener("scroll", () => { if ($("chat").scrollHeight - $("chat").scrollTop - $("chat").clientHeight < 40) $("newer").hidden = true; });
    }
    $("newer").addEventListener("pointerdown", (e) => e.preventDefault());
    $("newer").addEventListener("click", () => { $("chat").scrollTop = $("chat").scrollHeight; $("newer").hidden = true; });
    $("sayAgain").addEventListener("click", () => $("say").requestSubmit());

    if (only) { $("to").hidden = true; $("who").hidden = false; readers(true); }

    $("noReply").addEventListener("click", () => answer(null));
    $("say").addEventListener("submit", send);
    // Escape lets go of what is being answered.
    $("line").addEventListener("keydown", (e) => { if (e.key === "Escape" && answering) { e.preventDefault(); e.stopPropagation(); answer(null); } });
    $("to").addEventListener("click", pickReader);

    return {
      line,
      hostNamed,
      attach(files) { attached = files; },
      // Looked at: nothing is unread, and the newest is in sight.
      opened() { unread = 0; count(); $("chat").scrollTop = $("chat").scrollHeight; $("newer").hidden = true; redo(); },
      // The connection is back: "Not sent" is no longer so.
      connected() { failed(false); },
      // A new visit starts with no lines, nothing unread and nothing being answered. What was typed and not sent stays,
      // still for the host alone if it was.
      clear() {
        const alone = $("to").value === "host";
        if (attached) attached.end();
        answer(null);
        kept.length = 0;
        failed(false); $("newer").hidden = true;
        if (alone) readers(true);
        $("chat").replaceChildren(); $("chatEmpty").hidden = false; unread = 0; count();
      },
      count,
    };
  } };
})(window);
