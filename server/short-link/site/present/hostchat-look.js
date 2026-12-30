// What the chat's card needs to know of this page itself (hostchat.js, day-27-chat-in-tab.md): the marks it draws in its
// corners, whether something recolours it, and which points of it are bare background.
"use strict";
(function (root) {
  const GRID = 64, PAGE_MS = 150, PAGE_MAX_MS = 1000;
  const now = () => performance.now();
  // taken when used: the two scripts may arrive in either order

  // Drawn on a canvas: extensions that recolour a page restyle its elements and leave what a canvas holds.
  function mark(doc, corner) {
    const M = root.GreenroomHostChatRules.MARK, c = doc.createElement("canvas"), k = 4;
    c.width = c.height = M.size * k;
    const x = c.getContext && c.getContext("2d");
    if (x) [M.deep, M.honey, M.deep].forEach((colour, i) => { const at = i * M.module * k; x.fillStyle = colour; x.fillRect(at, at, c.width - 2 * at, c.height - 2 * at); });
    c.className = "hc-mark"; c.setAttribute("aria-hidden", "true");
    c.style.cssText = "position:fixed;z-index:2147483000;pointer-events:none;margin:0;forced-color-adjust:none;width:" + M.size + "px;height:" + M.size + "px;" + (corner[1] === "l" ? "left:" : "right:") + M.inset + "px;" + (corner[0] === "t" ? "top:" : "bottom:") + M.inset + "px";
    return c;
  }
  function create(doc, told) {
    // Signs that an extension or a setting recolours this page, which is white with dark words. In doubt the chat's words are not
    // taken to be safe.
    let tone = null;
    function recoloured() {
      if (tone && now() - tone.at < PAGE_MS) return tone.on;
      let on = false;
      try {
        const h = doc.documentElement, b = doc.body, style = (e) => root.getComputedStyle(e), white = /^(transparent|rgba\(.*, 0\)|rgb\(255, 255, 255\))$/;
        const ink = (style(b).color.match(/\d+/g) || [0, 0, 0]).map(Number);
        on = [h, b].some((e) => style(e).filter !== "none" || style(e).mixBlendMode !== "normal" || !white.test(style(e).backgroundColor))
          || ink[0] * 3 + ink[1] * 6 + ink[2] > 1280
          || h.getAttributeNames().some((n) => /dark|night|invert/i.test(n + " " + (n === "class" ? h.className : "")))
          || !!doc.querySelector('style.darkreader, meta[name="darkreader"], [id*="darkreader" i], [id*="nighteye" i], style[id*="dark" i], link[id*="dark" i]');
      } catch (_) {}
      tone = { at: now(), on };
      return on;
    }
    // The page's bare background, on a grid: where nothing of ours is, so that anything seen there lies over the page.
    let bare = null, dirty = false, watch = null;
    function points() {
      if (!doc.elementsFromPoint) return null;
      if (!watch && root.MutationObserver) { watch = new root.MutationObserver(() => { dirty = true; }); watch.observe(doc.body, { subtree: true, childList: true, attributes: true, characterData: true }); }
      if (bare && now() - bare.at < (dirty ? PAGE_MS : PAGE_MAX_MS)) return bare;
      dirty = false;
      const W = root.innerWidth, H = root.innerHeight, list = [], texts = new Map(), styles = new Map(), range = doc.createRange();
      const written = (e) => {   // the boxes of the words written straight into `e`
        if (!texts.has(e)) texts.set(e, Array.from(e.childNodes).filter((n) => n.nodeType === 3 && n.textContent.trim()).flatMap((n) => { range.selectNodeContents(n); return Array.from(range.getClientRects()); }));
        return texts.get(e);
      };
      const plain = (e) => {
        if (!styles.has(e)) {
          const c = root.getComputedStyle(e);
          styles.set(e, !/^(img|svg|path|video|canvas|button|input|textarea|select|iframe|a|hr)$/i.test(e.tagName) && c.backgroundImage === "none" && /^(transparent|rgba\(.*, 0\)|rgb\(255, 255, 255\))$/.test(c.backgroundColor));
        }
        return styles.get(e);
      };
      const unseen = (e) => { for (let k = e; k && k !== doc.body; k = k.parentElement) if (root.getComputedStyle(k).opacity === "0") return true; return false; };
      const free = (x, y) => doc.elementsFromPoint(x, y).every((e) => e.classList.contains("hc-mark") || (!plain(e) && unseen(e)) || (!e.closest(".hc-lines, .hc-form") && plain(e) && !written(e).some((r) => x > r.left - 8 && x < r.right + 8 && y > r.top - 8 && y < r.bottom + 8)));
      // Pictures that let presses through are not named at a point: for this moment everything is. (The guide's drawing was once
      // taken for a window lying over the page, and the card gave way to it.)
      const all = doc.createElement("style"); all.textContent = "*{pointer-events:auto!important}"; doc.head.appendChild(all);
      for (let y = GRID / 2; y < H - 8; y += GRID) for (let x = GRID / 2; x < W - 8; x += GRID) {
        const top = doc.elementFromPoint(x, y);
        // clear of any edge too: the same thing all round it
        if ([[-5, -5], [5, 5]].every(([dx, dy]) => doc.elementFromPoint(x + dx, y + dy) === top) && free(x, y)) list.push([x, y]);
      }
      all.remove();
      bare = { at: now(), w: W, h: H, list };
      told(list);
      return bare;
    }
    const stale = () => { bare = null; };
    if (root.addEventListener) { root.addEventListener("scroll", stale, true); root.addEventListener("resize", stale); }

    return { recoloured, points, stale };
  }

  root.GreenroomHostChatLook = { mark, create };
})(window);
