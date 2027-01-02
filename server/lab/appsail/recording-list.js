'use strict';
// What the Recordings list says beyond the cloud copy itself (../API-live.md "The list of recordings"): the laptop's name, how many
// sections, the state of an upload that is not finished, and recordings still on a laptop with nothing in WorkDrive yet. All of it comes from
// the package rows and the live session's log, which is kept for good: no column of its own.
//   makeRecordingList({live, clock}) -> {about(req, pkg), upload(req, pkg), waiting({lib, req, me}), unsent({lib, req, place}), forget(req, pkg), drop({lib, req, me}, key)}
//   live = live.js's `recordings`: {session(req, id, {fresh}), recent(req, me, since, max), ofPlace(req, place, since, max), gone(req, id, laptop, take),
//   laptop(req, id), needs(req, owner)} (the last two say why an upload is not moving; without them nothing is said of it)
const S = require('./package-state');
const U = require('./recording-upload-rules');
const W = require('./recording-where');
const F = require('./live-fold');

const KEY = /^w-([0-9a-f]{32})-([0-9a-f]{32})-([0-9]{1,6})$/;
const WAITING_MS = 30 * 24 * 3600 * 1000;   // a laptop that has not uploaded for this long is no longer promised
const WAITING_SESSIONS = 40;
const UNSENT_SESSIONS = 200;
const num = (v) => Number(v) || 0;
const NOTE_CHARS = 2000;
// What a search can find a recording's notes by: those written while it was recorded, from the session's log. Notes added or deleted on
// the recording's page afterwards are only in WorkDrive, which a list never reads.
const notesOf = (log, take, now) => { const text = F.takeNotes(log, take, (now - take.started) / 1000).map((n) => n.text).filter(Boolean).join(' ').slice(0, NOTE_CHARS); return text ? { notes: text } : {}; };

// The take a package was made for, if that person owns it. The key of a Mac's own upload is not of this shape.
async function takeOfPackage(live, req, pkg) {
  const m = KEY.exec(String((pkg && pkg.pkg_key) || ''));
  if (!m) return null;
  const s = await live.session(req, m[1]);
  const take = s && F.takeOf(s, m[2], Number(m[3]));
  return take && take.owner && String(take.owner.user) === String(pkg.owner_id) ? { session: m[1], take, log: s } : null;
}

function makeRecordingList({ live = null, clock = Date.now } = {}) {
  const partsOf = (take, now) => F.sectionTasks(take.sections, take.started, take.ended || now);
  // The count, and, while there is no copy to play (so nothing else can say them), the sections themselves.
  const sectionsOf = (take, now, named) => { const parts = partsOf(take, now); return named ? { sections: parts.length, parts } : { sections: parts.length }; };

  // {device, sections, parts?, notes?} of the laptop's recording behind a package, or {}. `search`: also the notes' words, for its owner.
  async function about(req, pkg, { search = false } = {}) {
    if (!live || !pkg) return {};
    try {
      const found = await takeOfPackage(live, req, pkg);
      return found ? { device: found.take.laptopName, ...sectionsOf(found.take, clock(), !S.isLive(pkg)), ...(search ? notesOf(found.log, found.take, clock()) : {}) } : {};
    } catch (_) { return {}; }
  }

  // Why nothing is moving: what the owner has to do, and whether the laptop is there. `once` keeps each answer for one request.
  async function why(req, owner, laptop, once) {
    const ask = async (key, fn) => { if (!once.has(key)) once.set(key, await fn()); return once.get(key); };
    try {
      const need = live.needs ? await ask('n' + owner, () => live.needs(req, owner)) : '';
      const facts = live.laptop ? U.laptopFacts(await ask('l' + laptop, () => live.laptop(req, laptop)), clock()) : {};
      return { ...(need ? { need } : {}), ...facts };
    } catch (_) { return {}; }
  }

  // An upload that has made no live copy yet. A percentage only when the server was told one.
  async function upload(req, pkg) {
    if (!pkg || S.isLive(pkg)) return null;
    const found = live ? await takeOfPackage(live, req, pkg).catch(() => null) : null;
    return { ...W.forList(W.where(pkg, clock())), ...(found ? await why(req, String(pkg.owner_id), found.take.laptop, new Map()) : {}) };
  }

  // Finished recordings this person owns that have nothing in the cloud yet: they are on the laptop that made them.
  async function waiting({ lib, req, me }) {
    if (!live) return [];
    const now = clock(), out = [], once = new Map();
    const mine = (t) => !t.gone && t.started && t.owner && String(t.owner.user) === String(me.userId);
    let have = null;
    for (const id of await live.recent(req, me, now - WAITING_MS, WAITING_SESSIONS)) {
      let s;
      try { s = await live.session(req, id); } catch (_) { continue; }
      const theirs = ((s && s.takes) || []).filter(mine);
      if (!theirs.length) continue;
      have = have || new Set((await lib.select('LibPackage', { owner_id: me.userId })).map((p) => p.pkg_key));
      const without = (t) => !t.ended || !have.has(U.keyOf(id, t.laptop, t.take));
      // The log is read afresh only where something may be waiting: this list is asked every few seconds while it is.
      if (!theirs.some(without)) continue;
      try { s = await live.session(req, id, { fresh: true }); } catch (_) { continue; }
      for (const t of ((s && s.takes) || []).filter(mine)) {
        const key = U.keyOf(id, t.laptop, t.take);
        if (!t.ended || have.has(key)) continue;
        out.push({
          id: key, title: U.title(s.name, t.tester), started: t.started, ended: t.ended, length: Math.max(0, Math.round((t.ended - t.started) / 1000)),
          device: t.laptopName, ...sectionsOf(t, now, true), ...notesOf(s, t, now), upload: { state: 'waiting', ...await why(req, String(me.userId), t.laptop, once) },
        });
      }
    }
    return out.sort((a, b) => b.started - a.started);
  }

  // M3: how many finished recordings of each laptop in this lab have no live copy, so are still on it. -> Map laptop -> count
  async function unsent({ lib, req, place }) {
    const count = new Map(), owners = new Map();
    for (const [id, s] of live ? await live.ofPlace(req, place, clock() - WAITING_MS, UNSENT_SESSIONS) : []) {
      for (const t of s.takes) {
        if (t.gone || !t.started || !t.ended || !t.owner) continue;
        const owner = String(t.owner.user);
        if (!owners.has(owner)) owners.set(owner, new Map((await lib.select('LibPackage', { owner_id: owner })).map((p) => [p.pkg_key, p])));
        const pkg = owners.get(owner).get(U.keyOf(id, t.laptop, t.take));
        if (!pkg || !S.isLive(pkg)) count.set(t.laptop, (count.get(t.laptop) || 0) + 1);
      }
    }
    return count;
  }

  // Deleted for good: the laptop's recording is not listed as waiting again, and not uploaded again.
  async function forget(req, pkg) {
    if (!live || !pkg) return;
    const found = await takeOfPackage(live, req, pkg);
    if (found && !found.take.gone) await live.gone(req, found.session, found.take.laptop, found.take.take);
  }

  // CR33: the owner deletes a recording that is still only on its laptop. The laptop removes its copy when it next asks to upload it
  // (`deleted_for_good`). -> 'ok' | 'uploading' (it has a package: it is a row of the list, deleted there) | 'none' (not theirs, or not there).
  async function drop({ lib, req, me }, key) {
    const m = KEY.exec(String(key));
    if (!m || !live) return 'none';
    const s = await live.session(req, m[1], { fresh: true });
    const take = s && F.takeOf(s, m[2], Number(m[3]));
    if (!take || !take.ended || !take.owner || String(take.owner.user) !== String(me.userId)) return 'none';
    if ((await lib.select('LibPackage', { owner_id: me.userId, pkg_key: key }))[0]) return 'uploading';
    if (!take.gone) await live.gone(req, m[1], m[2], Number(m[3]));
    return 'ok';
  }

  return { about, upload, waiting, unsent, forget, drop };
}

module.exports = { makeRecordingList };
