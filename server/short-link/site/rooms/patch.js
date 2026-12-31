// The one owner of how the control page's nodes change. A part is made anew as a tree of nodes, and laid over what is on the
// screen: a node that is still there stays, and only its words, its attributes and its handlers change. So nothing flashes,
// no animation plays again, what is typed or scrolled stays, and a switch slides.
//   A node is known by data-key, data-id, data-display or data-live among its sisters; without one, by its place and tag.
//   data-live: somebody else owns what is inside and on it (the live picture, a video), so it is never written to.
//   node.stays = true: put there by the page beside what a part makes (the emoji), so it is never taken out.
"use strict";
(function (root) {
  const HANDLERS = ["onclick", "oninput", "onkeydown", "onchange", "onpaste", "ondragover", "ondrop"];
  const keyOf = (n) => (n.nodeType === 1 ? n.getAttribute("data-live") || n.getAttribute("data-key") || n.getAttribute("data-id") || n.getAttribute("data-display") || "" : "");
  const same = (a, b) => a.nodeType === b.nodeType && a.nodeName === b.nodeName && keyOf(a) === keyOf(b);

  function merge(old, next) {
    if (old === next) return old;
    if (old.nodeType === 3) { if (old.nodeValue !== next.nodeValue) old.nodeValue = next.nodeValue; return old; }
    if (old.hasAttribute("data-live")) return old;
    // A button that goes off lets go of the keyboard now, not at the next frame, so the page can put it somewhere.
    if (next.hasAttribute("disabled") && old === old.ownerDocument.activeElement) old.blur();
    for (const a of [...old.attributes]) if (!next.hasAttribute(a.name)) old.removeAttribute(a.name);
    for (const a of next.attributes) if (old.getAttribute(a.name) !== a.value) old.setAttribute(a.name, a.value);
    for (const h of HANDLERS) if (old[h] || next[h]) old[h] = next[h] || null;
    if ((old.nodeName === "TEXTAREA" || (old.nodeName === "INPUT" && old.type !== "file")) && old.value !== next.value) old.value = next.value;
    patch(old, [...next.childNodes]);
    return old;
  }

  // Makes `parent`\u2019s children say what `kids` (nodes and strings) say.
  function patch(parent, kids) {
    const doc = parent.ownerDocument, used = new Set(), keyed = new Map();
    kids = kids.map((k) => (k.nodeType ? k : doc.createTextNode(String(k))));
    // What is no longer wanted by name goes first, so that nothing that stays has to be moved past it.
    const wanted = new Set(kids.map(keyOf).filter(Boolean));
    for (const c of [...parent.childNodes]) {
      const k = keyOf(c);
      if (!k || c.stays) continue;
      if (!wanted.has(k) || keyed.has(k)) c.remove(); else keyed.set(k, c);
    }
    let at = parent.firstChild;
    for (const kid of kids) {
      const k = keyOf(kid);
      let old = k ? keyed.get(k) : at;
      if (!k) while (old && (old.stays || keyOf(old) || used.has(old))) old = old.nextSibling;
      const node = old && !used.has(old) && same(old, kid) ? merge(old, kid) : kid;
      while (at && (at.stays || used.has(at))) at = at.nextSibling;
      if (node === at) at = at.nextSibling; else parent.insertBefore(node, at);
      used.add(node);
    }
    for (const c of [...parent.childNodes]) if (!used.has(c) && !c.stays) c.remove();
  }

  root.RoomsPatch = patch;
})(window);
