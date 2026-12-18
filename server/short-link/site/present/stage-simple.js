// The third look of the presenter set-up guide (?scene=simple): no scene, no grid. Pictures only where they help, and they are
// photographs of a real laptop's right side, rendered once offline (render-simple.html), so nothing is drawn or lit at run time:
//   extend  the HDMI plug short of the port, then seated (two pictures, crossfaded gently; reduced motion: seated)
//   lost    the plug pulled out, with an amber dot on the port
// Every other step shows no picture, only the big words (present.css, the `.ss-` rules at the end).
// ?pose=in|out pins the extend picture (a preview aid for screenshots; it does nothing else).
const PORT = { x: 0.6815, y: 0.5767 };   // the HDMI port in the picture, from the top left (printed by render-simple.html)

export function createSimple(host) {
  const pose = (/[?&]pose=(in|out)(&|$)/.exec(location.search) || [])[1] || "";
  const root = document.createElement("div");
  root.className = "ss"; root.hidden = true; root.setAttribute("aria-hidden", "true");
  if (pose) root.dataset.pose = pose;
  const pic = document.createElement("div"); pic.className = "ss-pic";
  const img = (cls, name) => { const i = document.createElement("img"); i.className = cls; i.src = "/present/img/" + name + ".webp"; i.alt = ""; i.decoding = "async"; i.draggable = false; return i; };
  const dot = document.createElement("i"); dot.className = "ss-dot"; dot.style.left = PORT.x * 100 + "%"; dot.style.top = PORT.y * 100 + "%";
  pic.append(img("ss-out", "extend-out"), img("ss-in", "extend-in"), img("ss-lost", "lost"), dot);
  root.appendChild(pic); host.appendChild(root);
  return {
    setState(step) {
      const s = step === "extend" ? "extend" : step === "lost" ? "lost" : "";
      root.hidden = !s; root.dataset.state = s;
    },
    destroy() { root.remove(); },
  };
}
