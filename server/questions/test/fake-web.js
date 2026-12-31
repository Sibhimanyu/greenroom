'use strict';
// For the walks (page-walk.test.js): a clock that is moved by hand, answers that can be held back and given late or out
// of order, and the browser parts a page captures and connects with. Nothing here waits in real time.
const tick = () => new Promise((r) => setImmediate(r));
// The same seed, the same walk.
const random = (seed) => { let s = seed >>> 0; return () => { s = (s + 0x6D2B79F5) >>> 0; let t = Math.imul(s ^ (s >>> 15), 1 | s); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296; }; };

function world(seed) {
  const rnd = random(seed);
  let now = 1000000, seq = 0;
  const timers = new Map(), held = [], errors = [], tracks = [], peers = [];
  let coming = 0;   // answers on their way
  const add = (f, ms, every) => { const id = ++seq; timers.set(id, { id, at: now + (ms || 0), f, every }); return id; };
  const caught = (f) => { try { const r = f(); if (r && r.then) r.then(null, (e) => errors.push(e)); } catch (e) { errors.push(e); } };
  const w = {
    rnd, errors, tracks, peers, held, timers,
    hold: 0,   // how likely an answer is kept back until the walk lets it go
    clock: {
      setTimeout: (f, ms) => add(f, ms), setInterval: (f, ms) => add(f, ms, Math.max(1, ms)),
      clearTimeout: (id) => timers.delete(id), clearInterval: (id) => timers.delete(id),
      Date: class extends Date { static now() { return now; } },
      requestAnimationFrame: () => 0, cancelAnimationFrame() {},
    },
    // Something the browser answers later: `make()` is its answer, or its failure when it throws.
    later(label, make) {
      return new Promise((resolve, reject) => {
        const give = () => { try { resolve(make()); } catch (e) { reject(e); } };
        const soon = () => { coming += 1; setImmediate(() => { coming -= 1; give(); }); };
        if (rnd() < w.hold) held.push({ label, give: soon }); else soon();
      });
    },
    // Until everything on its way has arrived and been acted on (one turn runs every promise waiting).
    async flush() { do { await tick(); } while (coming); },
    async give(label) {
      const i = held.findIndex((h) => h.label.startsWith(label));
      if (i >= 0) held.splice(i, 1)[0].give();
      await w.flush();
    },
    async release(all) {
      if (all) { while (held.length) { held.shift().give(); await w.flush(); } return; }
      if (held.length) held.splice(Math.floor(rnd() * held.length), 1)[0].give();
      await w.flush();
    },
    async advance(ms) {
      const end = now + ms;
      await w.flush();
      for (;;) {
        let due = null;
        for (const t of timers.values()) if (t.at <= end && (!due || t.at < due.at || (t.at === due.at && t.id < due.id))) due = t;
        if (!due) break;
        now = due.at;
        if (due.every) due.at += due.every; else timers.delete(due.id);
        caught(due.f);
        await w.flush();
      }
      now = end;
    },
    // Timers of the function called `name` that are waiting.
    waiting: (name) => [...timers.values()].filter((t) => t.f.name === name).length,
    live: () => tracks.filter((t) => t.readyState === 'live'),
    track(kind, what) {
      const on = {};
      const t = { kind, what, id: what + tracks.length, enabled: true, readyState: 'live', muted: false, onended: null,
        stop() { t.readyState = 'ended'; },
        // The browser's own "Stop sharing", or the device pulled out.
        end() { if (t.readyState !== 'live') return; t.readyState = 'ended'; if (t.onended) caught(() => t.onended()); (on.ended || []).forEach(caught); },
        addEventListener: (type, f) => (on[type] = on[type] || []).push(f), removeEventListener() {}, applyConstraints: async () => {}, clone: () => w.track(kind, what),
        getSettings: () => (what === 'screen' ? { displaySurface: 'monitor', width: 1512, height: 982 } : {}) };
      tracks.push(t);
      return t;
    },
    stream: (list) => ({ getTracks: () => list, getVideoTracks: () => list.filter((t) => t.kind === 'video'), getAudioTracks: () => list.filter((t) => t.kind === 'audio'), addTrack: (t) => list.push(t) }),
  };
  const gone = () => Object.assign(new Error('closed'), { name: 'InvalidStateError' });
  // A connection that does nothing by itself; a closed one refuses what a real one refuses.
  w.RTCPeerConnection = class {
    constructor() { this.closed = false; this.signalingState = 'stable'; this.iceConnectionState = 'new'; this.connectionState = 'new'; this.remoteDescription = null; this.channels = {}; this.senders = []; peers.push(this); }
    step(label, then) { if (this.closed) return Promise.reject(gone()); return w.later(label, () => { if (this.closed) throw gone(); return then(); }); }
    createDataChannel(label) { const c = { label, readyState: 'connecting', bufferedAmount: 0, sent: [], send(d) { if (c.readyState !== 'open') throw gone(); c.sent.push(d); }, close() { c.readyState = 'closed'; } }; this.channels[label] = c; return c; }
    addTransceiver(what) { const pc = this; const sender = { track: typeof what === 'string' ? null : what, replaceTrack: (x) => { const r = (pc.chain || Promise.resolve()).then(() => pc.step('replaceTrack', () => { sender.track = x; })); pc.chain = r.catch(() => {}); return r; }, getParameters: () => ({ encodings: [{}] }), setParameters: async () => {}, getStats: async () => new Map() }; this.senders.push(sender); return { sender, setCodecPreferences() {} }; }
    getSenders() { return this.senders; }
    async getStats() { return new Map(); }
    createOffer() { return this.step('createOffer', () => ({ type: 'offer', sdp: 'v=0' })); }
    setLocalDescription(d) { return this.step('setLocal', () => { this.localDescription = d; this.signalingState = 'have-local-offer'; }); }
    setRemoteDescription(d) { return this.step('setRemote', () => { this.signalingState = 'stable'; this.remoteDescription = d; }); }
    addIceCandidate() { return this.step('ice', () => {}); }
    close() { this.closed = true; this.signalingState = 'closed'; Object.values(this.channels).forEach((c) => { c.readyState = 'closed'; }); }
  };
  w.peer = () => peers[peers.length - 1];
  w.open = () => peers.filter((p) => !p.closed).length;
  return w;
}
module.exports = { world, random };
