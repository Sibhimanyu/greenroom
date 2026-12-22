// The web side of the account's change feed (docs/plans one-truth B1, rules B2 2 and 4): ONE place that learns "something you draw has changed".
//   Changes.on(topic, fn)   fn(ids) runs only when that topic's version moved (ids: the changed ids, or null for "the whole list"). Returns an off() function.
//                           Topics: sessions, trash, plans, connections, devices (GET /api/account/changes).
// One EventSource per visible tab (closed when hidden); a JSON version check on visibilitychange, online and focus; a JSON poll every 30 s only while the
// stream is down; a safety refresh of every topic every 10 min; a new epoch (the server restarted) fires every topic. No page polls a list by itself.
// The pure part (the reducer: held versions + an event -> which topics fire) is Changes.reduce, tested from node (server/questions/test/changes-web.test.js).
"use strict";
(function (root) {
  const TOPICS = ["sessions", "trash", "plans", "connections", "devices"];
  const PATH = "/api/account/changes", POLL_MS = 30000, SAFETY_MS = 10 * 60 * 1000;

  // ---- the pure reducer. state = {epoch, v:{topic: version}}; every function returns {state, fire:[{topic, ids}]} and never mutates its input.
  const fresh = () => ({ epoch: null, v: {} });
  // A snapshot {epoch, topics}: the first one only sets the baseline (the page has just loaded its own data); a new epoch fires every topic; the same epoch fires the topics whose version differs.
  function snapshot(state, snap) {
    if (!snap || typeof snap !== "object" || !snap.topics || typeof snap.topics !== "object") return { state, fire: [] };
    const v = {}, fire = [];
    const first = state.epoch === null, newEpoch = !first && snap.epoch !== state.epoch;
    for (const t of TOPICS) {
      if (snap.topics[t] === undefined) { if (state.v[t] !== undefined) v[t] = state.v[t]; continue; }
      v[t] = snap.topics[t];
      if (newEpoch || (!first && state.v[t] !== snap.topics[t])) fire.push({ topic: t, ids: null });
    }
    return { state: { epoch: snap.epoch === undefined ? state.epoch : snap.epoch, v }, fire };
  }
  // One pushed change {topic, v, ids?}: fires only if v differs from the version held (a repeat of what a snapshot already told is silent).
  function change(state, ev) {
    if (!ev || !TOPICS.includes(ev.topic) || ev.v === undefined) return { state, fire: [] };
    if (state.v[ev.topic] === ev.v) return { state, fire: [] };
    return { state: { epoch: state.epoch, v: { ...state.v, [ev.topic]: ev.v } }, fire: [{ topic: ev.topic, ids: Array.isArray(ev.ids) && ev.ids.length ? ev.ids.map(String) : null }] };
  }
  // The safety refresh: every topic, whole list.
  const everything = (state) => ({ state, fire: TOPICS.map((t) => ({ topic: t, ids: null })) });
  const reduce = { fresh, snapshot, change, everything, TOPICS };

  const Changes = { reduce, TOPICS, PATH, POLL_MS, SAFETY_MS, noStream: false };
  if (typeof module !== "undefined" && module.exports) module.exports = Changes;
  if (!root || !root.document) return;   // node: only the reducer

  // ---- the browser engine
  const handlers = new Map(TOPICS.map((t) => [t, new Set()]));
  let state = fresh(), es = null, esOpen = false, pollTimer = 0, safetyTimer = 0, started = false, lastFull = Date.now(), blocked = false;
  const visible = () => root.document.visibilityState === "visible";

  function fire(list) {
    for (const f of list) for (const fn of [...handlers.get(f.topic)]) { try { fn(f.ids); } catch (e) { if (root.console) root.console.error(e); } }
  }
  const apply = (r) => { state = r.state; fire(r.fire); };

  async function checkJson() {
    try {
      const S = root.GreenroomSignin;
      let status = 0, body = null;
      if (S && S.api) { const r = await S.api(PATH, "GET"); status = r.status; body = r.body; }
      else { const r = await root.fetch(PATH, { cache: "no-store", credentials: "include", headers: { Accept: "application/json" } }); status = r.status; body = status === 200 ? await r.json() : null; }
      if (status === 401 || status === 403) { blocked = true; closeStream(); stopPoll(); return; }   // not signed in: nothing to learn until the next focus
      blocked = false;
      if (status === 200 && body) apply(snapshot(state, body));
    } catch (_) { /* offline: the next check tries again */ }
  }
  function startPoll() { if (pollTimer || !visible() || blocked) return; pollTimer = root.setInterval(() => { checkJson(); if (!es && !Changes.noStream) openStream(); }, POLL_MS); }
  function stopPoll() { root.clearInterval(pollTimer); pollTimer = 0; }
  function closeStream() { if (es) { try { es.close(); } catch (_) { /* gone */ } } es = null; esOpen = false; }
  function openStream() {
    if (es || Changes.noStream || blocked || !visible() || typeof root.EventSource === "undefined") { if (!es) startPoll(); return; }
    let src;
    try { src = new root.EventSource(PATH, { withCredentials: true }); } catch (_) { startPoll(); return; }
    es = src;
    const parse = (m) => { try { return JSON.parse(m.data); } catch (_) { return null; } };
    src.onopen = () => { esOpen = true; stopPoll(); };
    src.addEventListener("v", (m) => { const d = parse(m); if (d) apply(snapshot(state, d)); });
    src.addEventListener("change", (m) => { const d = parse(m); if (d) apply(change(state, d)); });
    src.onerror = () => {
      esOpen = false;
      startPoll();   // while it reconnects (the server closes a stream every 15 min), the JSON check covers the gap
      if (src.readyState === 2) { if (es === src) es = null; }   // CLOSED: the browser will not retry (a 401 or 429); the poll tries a fresh one
    };
  }
  function safety() { lastFull = Date.now(); apply(everything(state)); }
  function wake() {
    if (!started) return;
    if (!visible()) { closeStream(); stopPoll(); root.clearInterval(safetyTimer); safetyTimer = 0; return; }
    blocked = false;
    checkJson(); openStream();
    if (!safetyTimer) safetyTimer = root.setInterval(safety, SAFETY_MS);
    if (Date.now() - lastFull >= SAFETY_MS) safety();
  }
  function start() {
    if (started) return;
    started = true; lastFull = Date.now();
    root.document.addEventListener("visibilitychange", wake);
    root.addEventListener("online", wake);
    root.addEventListener("focus", () => { if (visible()) checkJson(); });
    if (visible()) { checkJson(); openStream(); safetyTimer = root.setInterval(safety, SAFETY_MS); }
  }

  Changes.on = (topic, fn) => {
    const set = handlers.get(topic);
    if (!set || typeof fn !== "function") return () => {};
    set.add(fn);
    start();
    return () => set.delete(fn);
  };
  root.Changes = Changes;
})(typeof window !== "undefined" ? window : null);
