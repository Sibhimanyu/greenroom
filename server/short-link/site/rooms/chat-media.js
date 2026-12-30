// Pictures and videos in the control page's chat (plans/rooms/briefs/day-28-chat-media.md; the service: appsail/chat-files.js).
// A file lives in this page's memory only: no storage, no database, no cache. Private ones are fetched as they arrive and
// said to be had, so the service drops them; an Everyone file can be fetched again while the room is open.
"use strict";
(function (root) {
  const PICTURE = 20 * 1024 * 1024, VIDEO = 50 * 1024 * 1024, MOST = 10;
  const ACCEPT = "image/jpeg,image/png,image/gif,image/webp,image/heic,image/heif,video/mp4,video/quicktime,video/webm";
  const M = { PICTURE, VIDEO, MOST };

  M.kind = (type) => (/^image\/(jpeg|png|gif|webp|heic|heif)$/.test(type) ? "picture" : /^video\/(mp4|quicktime|webm)$/.test(type) ? "video" : "");
  M.refusal = (type, bytes) => {
    const kind = M.kind(type);
    if (!kind) return "Only pictures and videos can be sent from here.";
    if (kind === "picture" && bytes > PICTURE) return "That picture is over 20 MB.";
    if (kind === "video" && bytes > VIDEO) return "That video is over 50 MB.";
    return "";
  };
  const noun = (kind) => (kind === "video" ? "Video" : "Picture");
  M.said = (name, kind) => name + " sent a " + noun(kind).toLowerCase();
  // Whether a file can go to this conversation now. `talk`: "" Everyone, "host", a helper's id, a presenter's.
  M.canSend = (m, talk, presenter) => {
    const st = m.state || {};
    if (!m.live) return false;
    if (presenter) return st.files === true && ((st.presenters || []).find((p) => p.id === talk) || {}).files === true;
    if (!talk) return st.files === true && !!st.chat;
    if (talk === "host") return st.files === true;
    return ((m.cohosts || []).find((c) => c.id === talk) || {}).files === true;
  };
  if (typeof module === "object" && module.exports) { module.exports = M; return; }

  root.RoomsChatMedia = ({ el, net, m, seat, say, redraw, addLine, dropLine }) => {
    const got = {};      // by file id: {state: "loading" | "ready" | "gone" | "waiting", url, name, kind, s, mine, node}
    let drafts = {};     // by conversation: [{blob, url, kind, type, name, w, h, s}]
    let sends = [];      // under way, or not there: {key, talk, presenter, draft, text, state, done, fileId}
    let version = 0, keys = 0;
    const changed = () => { version += 1; redraw(); };
    const uid = () => "f" + Date.now().toString(36) + (++keys).toString(36) + Math.random().toString(36).slice(2, 8);
    const free = (x) => { if (x && x.url) URL.revokeObjectURL(x.url); };

    // ---------- arriving
    async function fetchIt(file, secret) {
      const f = got[file.id] = Object.assign(got[file.id] || {}, { state: "loading", kind: file.kind, secret });
      const mine = seat();
      const r = mine && await net.fileGet(mine, file.id);
      if (got[file.id] !== f) return;
      if (r && r.blob) {
        Object.assign(f, { state: "ready", url: URL.createObjectURL(r.blob), name: r.name || file.name || noun(file.kind), quote: r.quote, save: true });
        if (secret) net.fileGot(mine, file.id);
      } else f.state = r && r.status !== 404 && r.status !== 403 ? "failed" : "gone";
      changed();
    }
    // A line with a file is here. `secret`: private, so it is fetched at once and then dropped by the service.
    function want(file, secret) {
      if (!file || !file.id || got[file.id]) return;
      if (secret || file.kind === "picture") fetchIt(file, secret); else got[file.id] = { state: "there", kind: file.kind, name: file.name, secret };
    }

    // ---------- choosing
    // A picture is drawn afresh before it goes, which leaves where it was taken behind (and makes a HEIC a JPEG). A GIF keeps its frames.
    async function cleaned(file) {
      const type = file.type || (/\.hei[cf]$/i.test(file.name) ? "image/heic" : "");
      const kind = M.kind(type);
      // Where a video was taken is blanked in its header (shared/video-place.js); nothing is encoded again.
      if (kind === "video" && type !== "video/webm") {
        if (file.size > VIDEO) return { blob: file, type, kind };
        const bytes = new Uint8Array(await file.arrayBuffer());
        root.GreenroomVideoPlace.blank(bytes);
        return { blob: new Blob([bytes], { type }), type, kind };
      }
      if (!kind || kind === "video" || type === "image/gif") return { blob: file, type, kind };
      const bitmap = await root.createImageBitmap(file, { imageOrientation: "from-image" });
      const canvas = document.createElement("canvas");
      canvas.width = bitmap.width; canvas.height = bitmap.height;
      canvas.getContext("2d").drawImage(bitmap, 0, 0);
      const out = type === "image/png" || type === "image/webp" ? type : "image/jpeg";
      const blob = await new Promise((ok, no) => canvas.toBlob((b) => (b ? ok(b) : no(new Error("empty"))), out, 0.9));
      return { blob, type: blob.type, kind, w: canvas.width, h: canvas.height };
    }
    async function add(talk, files) {
      const list = drafts[talk] || (drafts[talk] = []);
      for (const file of Array.from(files || [])) {
        if (list.length >= MOST) { say("Up to " + MOST + " at once."); break; }
        let made = null;
        try { made = await cleaned(file); } catch (_) { say("That picture can\u2019t be read here."); continue; }
        const why = M.refusal(made.type, made.blob.size);
        if (why) { say(why); continue; }
        list.push(Object.assign(made, { name: made.type === "image/jpeg" ? file.name.replace(/\.hei[cf]$/i, ".jpg") : file.name || noun(made.kind), url: URL.createObjectURL(made.blob) }));
        changed();
      }
    }
    const unchoose = (talk, draft) => { free(draft); drafts[talk] = (drafts[talk] || []).filter((x) => x !== draft); changed(); };

    // ---------- sending
    async function upload(x) {
      const mine = seat(), d = x.draft;
      Object.assign(x, { state: "sending", done: 0, fileId: "", why: "" });
      changed();
      const fail = (why) => { if (!sends.includes(x)) return; x.state = "failed"; x.why = why || ""; changed(); };
      const start = await net.fileStart(mine, { cid: uid(), to: x.presenter ? "host" : x.talk || "all", name: d.name, type: d.type, size: d.blob.size, w: d.w, h: d.h, s: d.s, presenter: x.presenter ? x.talk : undefined });
      if (start.status !== 200) return fail(start.body.error);
      const { fileId, chunkBytes, chunks } = start.body;
      x.fileId = fileId;
      for (let n = 0; n < chunks; n++) {
        if (!sends.includes(x)) return net.fileDelete(mine, fileId);
        const part = d.blob.slice(n * chunkBytes, (n + 1) * chunkBytes);
        let r = await net.fileChunk(mine, fileId, n, part);
        if (r.status === 0 || r.status === 503) r = await net.fileChunk(mine, fileId, n, part);
        if (r.status !== 200) return fail(r.body.error);
        x.done = (n + 1) / chunks; changed();
      }
      if (!sends.includes(x)) return net.fileDelete(mine, fileId);
      const end = await net.fileFinish(mine, fileId, { text: x.text });
      if (end.status !== 200) return fail(end.body.error);
      // The line carries the file from here on; this page has the bytes already.
      const secret = !!(x.presenter || x.talk);
      got[fileId] = { state: "ready", url: d.url, name: d.name, kind: d.kind, secret, mine: true, sent: x };
      x.state = "waiting";
      if (secret && !x.presenter && end.body.record) { sends = sends.filter((y) => y !== x); got[fileId].waiting = true; addLine(end.body.record); }
      changed();
      follow(x, secret, mine);
    }
    // Until the other side has it: a private one is asked for; an Everyone one is waited for in the chat (tidy).
    async function follow(x, secret, mine) {
      const id = x.fileId;
      for (let i = 0; i < 70; i++) {
        await new Promise((ok) => setTimeout(ok, 2000));
        if (seat() !== mine || !got[id] || got[id].sent !== x) return;
        if (!secret) { if (!sends.includes(x)) return; if (i < 20) continue; break; }
        const r = await net.fileState(mine, id);
        if (r.status !== 200 || r.body.state === "waiting") continue;
        got[id].waiting = false;
        if (r.body.state === "delivered") sends = sends.filter((y) => y !== x);
        else if (r.body.state === "lost") { x.state = "lost"; got[id].lost = true; }
        return changed();
      }
      if (sends.includes(x)) { x.state = secret ? "lost" : "failed"; changed(); }
    }
    function sendDrafts(talk, presenter, text) {
      const list = drafts[talk] || [];
      drafts[talk] = [];
      list.forEach((draft, i) => { const x = { key: uid(), talk, presenter, draft, text: i ? "" : text }; sends.push(x); upload(x); });
      changed();
    }
    const cancel = (x) => { sends = sends.filter((y) => y !== x); if (x.fileId) net.fileDelete(seat(), x.fileId); changed(); };
    const again = (x) => {
      sends = sends.filter((y) => y !== x);
      if (x.fileId) { delete got[x.fileId]; dropLine(x.fileId); }
      const next = { key: uid(), talk: x.talk, presenter: x.presenter, draft: x.draft, text: x.text };
      sends.push(next); upload(next);
    };

    // ---------- drawing
    const press = (words, act, cls) => el("button", { type: "button", class: cls || "text", "data-key": "media:" + words, onclick: act }, words);
    function open(f) {
      const before = document.activeElement;
      const close = () => { box.remove(); document.removeEventListener("keydown", key, true); if (before && before.focus) before.focus(); };
      const key = (e) => { if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); close(); } else if (e.key === "Tab") { e.preventDefault(); x.focus(); } };
      const x = el("button", { type: "button", class: "pill shut", onclick: close }, "Close");
      const box = el("div", { class: "dialog viewer", role: "dialog", "aria-modal": "true", "aria-label": f.name }, el("img", { src: f.url, alt: f.name }), x);
      box.addEventListener("click", (e) => { if (e.target === box) close(); });
      document.addEventListener("keydown", key, true);
      document.body.append(box);
      x.focus();
    }
    // The same node is handed back on a redraw, so a video keeps its place; one that was playing plays on.
    function shown(f) {
      if (!f.node) {
        if (f.kind === "video") {
          f.node = el("video", { src: f.url + "#t=0.001", controls: true, playsinline: true, preload: "metadata", "aria-label": f.name });
        } else {
          f.node = el("button", { type: "button", class: "shot", "aria-label": "Open " + f.name, onclick: () => open(f) }, el("img", { src: f.url, alt: f.name }));
        }
      } else if (f.kind === "video" && !f.node.paused) setTimeout(() => f.node.play().catch(() => {}), 0);
      f.node.setAttribute("data-live", "file:" + f.url);
      return f.node;
    }
    // What stands in a line for its file.
    function line(l) {
      const file = l.file, f = file && got[file.id];
      if (!file) return null;
      const word = noun(file.kind);
      if (!f || f.state === "loading") return el("p", { class: "faint" }, "Receiving\u2026");
      if (f.state === "there") return press("Play video", () => fetchIt(file, false), "pill");
      if (f.state === "failed") return el("p", { class: "faint" }, word + " did not arrive. ", press("Try again", () => fetchIt(file, f.secret)));
      if (f.state === "gone") return el("p", { class: "faint" }, word + " no longer here");
      return [f.quote && el("p", { class: "faint quote" }, f.quote.name + ": " + f.quote.text),
        shown(f),
        f.waiting && el("p", { class: "faint" }, "Sending\u2026"),
        f.lost && el("p", { class: "faint" }, "Not delivered ", press("Try again", () => again(f.sent))),
        f.save && el("a", { class: "save", href: f.url, download: f.name }, "Save")];
    }
    // What is on its way from here and has no line of its own yet.
    function pending(talk) {
      return sends.filter((x) => x.talk === talk).map((x) => el("div", { class: "line mine" },
        el("p", { class: "faint who" }, "You"),
        x.draft.kind === "picture" ? el("span", { class: "shot" }, el("img", { src: x.draft.url, alt: x.draft.name })) : el("p", {}, x.draft.name),
        x.text && el("p", {}, x.text),
        x.state === "sending" && el("p", { class: "faint" }, "Sending " + Math.round(x.done * 100) + "% ", press("Cancel", () => cancel(x))),
        x.state === "waiting" && el("p", { class: "faint" }, "Sending\u2026"),
        (x.state === "failed" || x.state === "lost") && el("p", { class: "faint" }, (x.state === "lost" ? "Not delivered" : "Not sent") + (x.why ? ". " + x.why : "") + " ", press("Try again", () => again(x)), " ", press("Remove", () => cancel(x)))));
    }
    // The foot of the chat: what is chosen, the paperclip, the box. `input` is the card's own.
    function foot(p, row, input) {
      const talk = p.talk, list = drafts[talk] || [];
      if (!M.canSend(m, talk, !!p.presenter) || input.disabled) return row;
      const choose = el("input", { type: "file", accept: ACCEPT, multiple: true, hidden: true });
      choose.onchange = (ev) => add(talk, ev.target.files);
      const find = () => document.querySelector('#app [data-key="clip"]');
      const clip = el("button", { type: "button", class: "add clip", "data-key": "clip", "aria-label": "Send a picture or video", "aria-haspopup": "menu", onclick: (ev) => root.GrMenu.open({
        anchor: ev.currentTarget, again: find, label: "Send", onPick: () => choose.click(), items: [{ id: "file", name: "Picture or video" }],
      }) }, root.RoomsCard.icon("clip"));
      input.onpaste = (e) => { const files = e.clipboardData && e.clipboardData.files; if (files && files.length) { e.preventDefault(); add(talk, files); } };
      row.insertBefore(clip, input);
      row.append(choose);
      const box = el("div", { class: "compose" }, list.length > 0 && el("div", { class: "chosen" }, list.map((d) => el("div", { class: "pick" },
        d.kind === "picture" ? el("img", { src: d.url, alt: d.name }) : el("video", { src: d.url + "#t=0.001", preload: "metadata", muted: true, "aria-label": d.name }),
        el("button", { type: "button", class: "x", "data-key": "unpick:" + list.indexOf(d), "aria-label": "Remove " + d.name, onclick: () => unchoose(talk, d) }, "\u00D7")))), row);
      box.ondragover = (e) => { if (Array.from(e.dataTransfer.types).includes("Files")) e.preventDefault(); };
      box.ondrop = (e) => { if (e.dataTransfer.files.length) { e.preventDefault(); add(talk, e.dataTransfer.files); } };
      return box;
    }

    return {
      want, line, pending, foot, sendDrafts,
      chosen: (talk) => (drafts[talk] || []).length > 0,
      // An Everyone or team file that has its line in the chat now is not shown twice.
      tidy(ids) { const n = sends.length; sends = sends.filter((x) => !(x.fileId && ids.has(x.fileId) && x.state === "waiting")); if (sends.length !== n) version += 1; },
      sig: () => version,
      // The room is over for this page: every address is given up, and the bytes with it.
      clear() {
        Object.values(got).forEach(free);
        Object.values(drafts).forEach((list) => list.forEach(free));
        sends.forEach((x) => free(x.draft));
        for (const k of Object.keys(got)) delete got[k];
        drafts = {}; sends = []; version += 1;
        document.querySelectorAll(".dialog.viewer").forEach((x) => x.remove());
      },
    };
  };
})(typeof window === "object" ? window : globalThis);
