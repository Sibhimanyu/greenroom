'use strict';
// Sections in the library (docs/specs/sections.md): reading the section events of a saved session, the routes under
// /api/library/sessions/<id>/sections, and the cuts library.js makes to the session detail and list for a section-scoped reader.
// library.js only calls the five functions returned by makeLibrarySections; the rules are in section-rules.js.
//   GET  .../sections                         -> {sections:[S], scope, canEdit}
//   POST .../sections {action, cid, ...}      owner or Can edit -> {section, sections}        (add | rename | move | assign | remove)
//   .../sections/clips ...                    section-clips.js (through packages.js)
const crypto = require('node:crypto');
const L = require('./ledger-rules');
const SR = require('./section-rules');
const TL = require('./timeline-rules');
const { makeVisits, eventsOfVisit } = require('./visit-rules');   // a room's events are cut to this visit

const out = (status, body) => ({ status, body });
const err = (status, error, code) => out(status, code ? { error, code } : { error });
const num = (v) => Number(v) || 0;
const NOT_READY = err(503, "Greenroom can't store sections right now. Try again in a moment.", 'not_ready');

// The ledger key of a saved session (SC22): the row's own session_key, else the key of the room it was saved from, else x + the row id in base 36.
async function ledgerKeyOf({ store, row }) {
  if (row.session_key && L.isKey(row.session_key)) return row.session_key;
  if (row.code && store && typeof store.getSession === 'function') { const s = await store.getSession(row.code); const k = s ? L.sessionKey(s) : ''; if (k && L.isKey(k)) return k; }
  const id = String(row.id || '');
  if (/^[0-9]{1,20}$/.test(id)) return 'x' + BigInt(id).toString(36);
  return '';
}
// {key, events (every version of every event of this visit), recEvents, sections (resolved), recordingLength, window}. Throws when the store cannot be read.
// `lib` finds the room's other visits; without it nothing is cut.
async function loadSectionData({ store, row, lib = null, now = Date.now() }) {
  const key = await ledgerKeyOf({ store, row });
  const window = await makeVisits(lib, now)(row);
  const events = eventsOfVisit(key && store && typeof store.listSessionEvents === 'function' ? await store.listSessionEvents(key) : [], window, { capped: false });
  const recEvents = events.filter((e) => e.kind.startsWith('rec.'));
  const rec = TL.parseRecording(row.timeline);
  const recordingLength = rec && typeof rec.length === 'number' ? Math.round(rec.length * 1000) : null;
  return { key, events, recEvents, recordingLength, window, sections: SR.resolveSections(events, recEvents, recordingLength) };
}
const clipRows = async (lib, row) => { try { return await lib.select('LibSectionClip', { session: String(row.id) }); } catch (_) { return []; } };

function makeLibrarySections({ appendSection = null, packages = null, clock = Date.now } = {}) {
  const views = (sections, { grant, rows, now, only = null }) => sections.filter((s) => !only || only.includes(s.id)).map((s) => {
    const st = SR.clipState(rows, s, now);
    const clip = grant.canEdit ? st : { state: st.state };
    return SR.sectionView(s, { assignee: grant.canEdit, clip });
  });

  async function get({ lib, row, grant, store, now }) {
    const data = await loadSectionData({ store, row, lib, now });
    const rows = await clipRows(lib, row);
    const only = grant.scoped ? grant.scope.sections : null;
    return out(200, { sections: views(data.sections, { grant, rows, now, only }), scope: grant.scoped ? grant.scope : { mode: 'whole' }, canEdit: grant.canEdit });
  }

  async function post({ lib, me, row, grant, body, store, now }) {
    if (!grant.canEdit) return err(403, 'Only the owner and people who can edit can change sections.');
    if (!appendSection) return NOT_READY;
    const v = SR.validateSectionBody(body);
    if (!v.ok) return err(400, v.error);
    const p = v.p;
    const data = await loadSectionData({ store, row, lib, now });
    const by = { id: String(me.userId), name: me.name || '', role: grant.isOwner ? 'owner' : 'editor' };
    const rows = await clipRows(lib, row);
    const reply = (status, ev, extra = {}) => {
      const events = [...data.events.filter((e) => !(e.eid === ev.eid && e.ver === ev.ver)), ev];
      const sections = SR.resolveSections(events, data.recEvents, data.recordingLength);
      const mine = sections.find((s) => s.id === ev.eid);
      return out(status, { section: ev.deleted ? { id: ev.eid, removed: true } : (mine ? SR.sectionView(mine, { assignee: true, clip: SR.clipState(rows, mine, now) }) : { id: ev.eid, removed: false, hidden: true }), sections: views(sections, { grant, rows, now }), ...extra });
    };
    const dup = data.events.find((e) => SR.isSectionEvent(e) && e.cid === p.cid && e.by && e.by.id === by.id);
    if (dup) return reply(200, dup, { duplicate: true });
    if (p.action === 'add' && SR.foldSections(data.events).filter((e) => !e.deleted).length >= SR.MAX_SECTIONS) return err(413, 'This session has reached ' + SR.MAX_SECTIONS + ' sections.');
    const eid = p.action === 'add' ? 's' + crypto.randomBytes(4).toString('hex') : p.id;
    const prev = SR.foldSections(data.events).find((e) => e.eid === eid) || null;
    const r = SR.applyAction({ p, prev, sections: data.sections, recEvents: data.recEvents, recordingLength: data.recordingLength, by, now, eid });
    if (!r.ok) return err(r.status, r.error);
    // Added from the session page, after the visit: say which visit it is for (a later one of the same room may have started by now).
    if (p.action === 'add') r.event.data = { ...r.event.data, sid: String(row.id) };
    let done;
    try { done = await appendSection({ key: data.key, store, ev: r.event, legacyCode: row.code || null }); } catch (_) { return NOT_READY; }
    if (done.memory) return NOT_READY;
    return reply(done.duplicate ? 200 : (p.action === 'add' ? 201 : 200), done.event, done.duplicate ? { duplicate: true } : {});
  }

  // parts = what follows ".../sections"
  async function handle(method, parts, ctx) {
    if (parts.length === 0) {
      if (method === 'GET') return await get(ctx);
      if (method === 'POST') return await post(ctx);
      return err(405, 'method not allowed');
    }
    if (parts[0] === 'clips') {
      if (!packages || !packages.sectionClips) return err(404, 'not found');
      return await packages.sectionClips(method, parts.slice(1), { ...ctx, resolve: async () => (await loadSectionData({ store: ctx.store, row: ctx.row, lib: ctx.lib, now: ctx.now })).sections });
    }
    return err(404, 'not found');
  }

  // The scope in a share body, checked against the sections that exist: {scope} (undefined = nothing to change) or {error: {status, body}}.
  async function prepareScope({ lib, row, body, store, now }) {
    const first = SR.parseScope(body && body.scope);
    if (!first.ok) return { error: err(400, first.error) };
    if (!SR.isScoped(first.scope)) return { scope: first.scope };
    let known;
    try { known = (await loadSectionData({ store, row, lib, now })).sections.map((s) => s.id); } catch (_) { return { error: NOT_READY }; }
    const sc = SR.parseScope(body.scope, known);
    return sc.ok ? { scope: sc.scope } : { error: err(400, sc.error) };
  }

  // The detail answer for this reader: adds `sections` and `scope`; for a scoped reader cuts everything to their sections (SC15). Throws for a
  // scoped reader when the sections cannot be read (library.js answers 503); for anyone else a failure only leaves the lane out.
  async function decorateDetail({ lib, body, row, grant, store, now }) {
    let data = null;
    try { data = await loadSectionData({ store, row, lib, now }); } catch (e) { if (grant.scoped) throw e; }
    if (!data) return { ...body, sections: [], scope: { mode: 'whole' } };
    const rows = await clipRows(lib, row);
    if (!grant.scoped) return { ...body, sections: views(data.sections, { grant, rows, now }), scope: { mode: 'whole' } };
    const { from, to } = data.window;
    let buckets = [];
    if (row.code && store && typeof store.listReactionBuckets === 'function') buckets = (await store.listReactionBuckets(row.code, from - 1)).filter((b) => b.t <= to);
    const cut = SR.scopeDetail(body, grant.scope, data.sections, { recEvents: data.recEvents, buckets, questionEvents: data.events.filter((e) => L.QUESTION_KINDS.includes(e.kind)) });
    cut.sections = views(data.sections, { grant, rows, now, only: grant.scope.sections });
    return cut;
  }

  // The list rows of sessions shared in part (scoped: Map of session id -> scope). Counts are within scope; part mode blanks the YouTube id and the picture.
  async function decorateList({ lib, rows, raw, scoped, store, now }) {
    for (const r of rows) {
      const scope = scoped.get(String(r.id));
      if (!scope) continue;
      r.scoped = true; r.scopeVideo = scope.video;
      if (scope.video === 'part') { r.youtubeId = ''; if (r.cloud) { const { thumb, ...rest } = r.cloud; r.cloud = rest; } }
      if (r.questionCount === undefined && r.noteCount === undefined) continue;
      delete r.questionCount; delete r.noteCount;
      const row = raw.get(String(r.id));
      if (!row || !row.code || !store) continue;
      try {
        const data = await loadSectionData({ store, row, lib, now });
        const { from, to } = data.window;
        const qs = typeof store.listQuestions === 'function' ? (await store.listQuestions(row.code, null, from)).filter((q) => q.created <= to && q.status !== 'hidden' && q.kept !== false).map((q) => ({ id: q.id, at: q.created })) : [];
        const byId = new Map();
        if (typeof store.listCrewRecords === 'function') for (const it of await store.listCrewRecords(row.code)) { const x = it && it.record; if (x && (!byId.has(x.id) || L.seqCmp(byId.get(x.id).seq, x.seq) < 0)) byId.set(x.id, x); }
        const notes = [...byId.values()].filter((x) => x.kind === 'note' && !x.deleted && x.at >= from && x.at <= to).map((x) => ({ at: x.at, take: x.take == null ? null : x.take }));
        const cut = SR.scopeDetail({ notes, questions: qs, messages: [], reactions: {}, recording: TL.parseRecording(row.timeline), session: {} }, scope, data.sections, { recEvents: data.recEvents, buckets: [], questionEvents: data.events.filter((e) => L.QUESTION_KINDS.includes(e.kind)) });
        r.questionCount = cut.questions.length; r.noteCount = cut.notes.length;
      } catch (_) { /* a count that cannot be had is left out, never the whole session's */ }
    }
  }

  return { handle, prepareScope, decorateDetail, decorateList, loadSectionData };
}

module.exports = { makeLibrarySections, loadSectionData, ledgerKeyOf };
