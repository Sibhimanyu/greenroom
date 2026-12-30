// The pictures of the set-up guide: one rendered picture (or an A/B pair that crossfades) under the words of every step.
// They are WebP files rendered once, offline (scripts/render/presenter-guide/), so nothing is drawn or lit at run time.
// Each comes twice, <name>-light.webp and <name>-dark.webp, opaque, on the page's own background colour, and the frame's edge is feathered into it.
//   browser  the open laptop, the page in Chrome          extend   HDMI plug short of the port, then seated
//   allow    Chrome's prompt, then Allow lit              share    the picker, then the laptop screen picked and Share lit
//   go       the page on the laptop, then on the big one  confirm  both screens lit, a question mark
//   lost     the plug pulled out, an amber dot at the port  live   a slide on the big screen, the small controls window on the laptop
// Pairs: first name is state A, second is state B. Reduced motion shows B only (present.css `.ss-`).
// "Show me where" (extend): present.js toggles `data-fix="1"` on the host; the extend picture is then swapped for a short walk-through that zooms into the
// Mac's screen, top right (fix-1..3, 1.8 s each, looping, a caption under each; reduced motion: the last frame and all captions as a list), or, on Windows, one frame (fix-win).
// Allow, once the presenter has pressed "Allow screens" (the page sets data-asking="1" on the host while Chrome's prompt is expected; ?zoom=1 previews it): the picture zooms (~600 ms) into the
// laptop screen's top left, Chrome's bubble large with the pointer on Allow (allow-zoom), with a caption under it. Reduced motion: a cut.
// Preview aids for screenshots: ?pose=a|b pins a pair, ?pose=1|2|3 pins a walk-through frame, ?fix=1 opens the walk-through, ?platform=windows picks the Windows one.
const PICS = {
  browser: ["browser"], extend: ["extend-out", "extend-in"], allow: ["allow-a", "allow-b"], share: ["share-a", "share-b"],
  go: ["go-a", "go-b"], confirm: ["confirm"], lost: ["lost"], live: ["live"],
  // the share flow (the Mac's Projector draws the room screen; S27) reuses the share and live pictures
  pshare: ["share-a", "share-b"], plive: ["live"], hidden: ["live"],
};
// The guide shown when the host asks for the audience screen on this laptop (rules.js bigMoment); plans/rooms/briefs/day-14.
export const PICS_BIG = {
  plug: ["extend-out", "extend-in"], "keys-mac": ["keys-mac"], "keys-win": ["keys-win"], ready: ["go-a"], asking: ["allow-zoom"],
  blocked: ["allow-zoom"], reshare: ["share-b"], live: ["live"], left: ["lost"], browser: ["browser"], hidden: ["live"],
};
const ICON = { x: 0.321, y: 0.258 };   // the address bar's site icon in allow-zoom.webp
const FIX = {
  mac: { frames: ["fix-1", "fix-2", "fix-3"], caps: ["1  Click Control Center", "2  Screen Mirroring", "3  Use As Separate Display (or Display Settings… › Extended)"] },
  windows: { frames: ["fix-win"], caps: ["Press Win + P, then choose Extend"] },
};
const PORT = { x: 0.4958, y: 0.6462 };   // the HDMI port in lost.webp, from the top left (printed by render.mjs)

export function createPictures(host, map = PICS) {
  const q = location.search, pose = (/[?&]pose=(a|b|1|2|3)(&|$)/.exec(q) || [])[1] || "";
  const plat = /[?&]platform=windows/.test(q) || (!/[?&]platform=/.test(q) && /Windows/.test(navigator.userAgent)) ? "windows" : "mac";
  const root = document.createElement("div");
  root.className = "ss"; root.hidden = true; root.setAttribute("aria-hidden", "true");
  if (pose) root.dataset.pose = pose;
  const slot = document.createElement("div"); slot.className = "ss-pic";
  root.appendChild(slot); host.appendChild(root);
  const sets = {};
  // two opaque renders per picture, each on the exact page colour (no transparency, so no halo): the dark one for a dark page
  const picture = (name, cls) => {
    const pic = document.createElement("picture"), src = document.createElement("source"), im = document.createElement("img");
    src.media = "(prefers-color-scheme: dark)"; src.srcset = "/present/img/" + name + "-light.webp";   // the page is light in every mode (present.css), so the light picture always
    im.className = "ss-i " + cls; im.src = "/present/img/" + name + "-light.webp"; im.alt = ""; im.decoding = "async"; im.draggable = false;
    pic.append(src, im); return pic;
  };
  const build = (step) => {
    if (sets[step]) return sets[step];
    const wrap = document.createElement("div"); wrap.className = "ss-set"; wrap.dataset.step = step; wrap.hidden = true;
    if (step === "zoom") {
      wrap.className = "ss-set ss-zoom"; wrap.dataset.pair = "0"; wrap.appendChild(picture("allow-zoom", "ss-b"));
      const caps = document.createElement("div"); caps.className = "ss-caps ss-zcaps"; const p = document.createElement("p"); p.className = "ss-zc"; p.textContent = "Click Allow in your browser\u2019s box, at the top left of this window."; caps.appendChild(p);
      slot.appendChild(wrap); slot.appendChild(caps); wrap._caps = caps; sets[step] = wrap; return wrap;
    }
    if (step === "fix") {
      const f = FIX[plat]; wrap.dataset.pair = "0"; wrap.dataset.frames = String(f.frames.length);
      f.frames.forEach((n, i) => wrap.appendChild(picture(n, "ss-f ss-f" + (i + 1))));
      const caps = document.createElement("div"); caps.className = "ss-caps";
      f.caps.forEach((t, i) => { const p = document.createElement("p"); p.className = "ss-c ss-c" + (i + 1); p.textContent = t; caps.appendChild(p); });
      slot.appendChild(wrap); slot.appendChild(caps); wrap._caps = caps; sets[step] = wrap; return wrap;
    }
    const list = map[step];
    list.forEach((name, i) => wrap.appendChild(picture(name, list.length > 1 && i === 0 ? "ss-a" : "ss-b")));
    wrap.dataset.pair = list.length > 1 ? "1" : "0";
    const at = step === "lost" || step === "left" ? PORT : step === "blocked" ? ICON : null;
    if (at) { const dot = document.createElement("i"); dot.className = "ss-dot"; dot.style.left = at.x * 100 + "%"; dot.style.top = at.y * 100 + "%"; wrap.appendChild(dot); }
    if (step === "hidden") {   // "Hide my screen": the drawn audience display shows the logo, as the real one does
      const card = document.createElement("div"), logo = document.createElement("img");
      card.className = "ss-logo"; logo.src = "/logo.svg"; logo.alt = ""; card.appendChild(logo); wrap.appendChild(card);
    }
    slot.appendChild(wrap); return (sets[step] = wrap);
  };
  let step = "";
  const fixOn = () => step === "extend" && (host.dataset.fix === "1" || /[?&]fix=1(&|$)/.test(q));
  const zoomOn = () => step === "allow" && (host.dataset.asking === "1" || /[?&]zoom=1(&|$)/.test(q));
  const refresh = () => {
    const has = !!map[step], fix = fixOn(), zoom = zoomOn();
    root.hidden = !has; root.dataset.step = step; root.dataset.fix = fix ? "1" : "0"; root.dataset.zoom = zoom ? "1" : "0";
    if (!has) return;
    const cur = build(fix ? "fix" : step), zs = step === "allow" ? build("zoom") : null;
    Object.values(sets).forEach((w) => { const on = w === cur || w === zs; w.hidden = !on; if (w._caps) w._caps.hidden = !on; });
  };
  new MutationObserver(refresh).observe(host, { attributes: true, attributeFilter: ["data-fix", "data-asking"] });
  // the rest load quietly once the page is idle, so a step never waits for its picture
  (window.requestIdleCallback || ((f) => setTimeout(f, 1500)))(() => { Object.keys(map).forEach(build); if (map === PICS) build("zoom"); });
  return {
    setState(s) { step = s; refresh(); },
    destroy() { root.remove(); },
  };
}
