'use strict';
// What is read of sessions' recordings: by the list of recordings (recording-list.js) and by a laptop's upload (recording-upload.js).
// live.js makes it and hands these on. `system(v, id, decide)` writes the one line that is not a read: a recording deleted for good.
const F = require('./live-fold');
const L = require('./labs-rules');

function makeLiveRecordings({ store, log, clock, system }) {
  // One laptop's own recording of a session, open or over, for its upload: {name, take, tasks, notes, chat (take, seconds), upto, till(seconds), filed} | null.
  async function takeFor(v, id, laptop, take) {
    const s = (await log.refresh(v, id, { fresh: true })).state;
    const found = s.n ? F.takeOf(s, laptop, take) : null;
    if (!found || !found.started) return null;
    const tasks = (t, seconds) => F.sectionTasks(t.sections, t.started, t.ended || t.started + (Number(seconds) || 0) * 1000);
    return { name: s.name, take: found, tasks, nameOf: (person) => s.names.get(person) || '', notes: (t, seconds) => F.takeNotes(s, t, seconds), chat: (t, seconds) => F.takeChat(s, t, seconds), upto: s.n, till: (seconds) => F.endOf(found, seconds), filed: s.filed.has(laptop + ':' + take) };
  }

  // ---- what the list of recordings reads (recording-list.js). An ended session's log only changes when a recording is deleted.
  const recordings = {
    async session(req, id, { fresh = false } = {}) {
      let c = log.entry(id, clock());
      if (fresh || !c.state.ended) c = await log.refresh(store(req), id);
      return c.state.n ? c.state : null;
    },
    // Sessions since `since` that this person was the owner of: newest first, at most `max`.
    async recent(req, me, since, max) {
      const v = store(req);
      const rows = await v.lives({ since });
      const mine = [];
      for (const r of rows) {
        if (mine.length >= max) break;
        const s = await recordings.session(req, r.live_id);
        if (s && s.takes.some((t) => t.owner && String(t.owner.user) === String(me.userId))) mine.push(r.live_id);
      }
      return mine;
    },
    // A laptop's row, to say whether it is there. Asked again before it is called offline. One that left the lab: {state: 'removed'}.
    async laptop(req, id) {
      const v = store(req);
      const rows = await v.lib.select('LabLaptop', { laptop: id });
      const row = rows.find((r) => r.state === 'linked');
      if (row && !L.online(row, clock())) await v.freshen([row]);
      return row || (rows.length ? { state: 'removed' } : null);
    },
    // The sessions of one lab since `since`, newest first, at most `max`.
    async ofPlace(req, place, since, max) {
      const states = [];
      for (const r of await store(req).lives({ place, since }, max)) { const s = await recordings.session(req, r.live_id); if (s) states.push([r.live_id, s]); }
      return states;
    },
    async gone(req, id, laptop, take) {
      await system(store(req), id, (s) => { const t = F.takeOf(s, laptop, take); return t && !t.gone ? { event: 'gone', about: { laptop, take } } : null; });
    },
  };

  return { takeFor, recordings };
}

module.exports = { makeLiveRecordings };
