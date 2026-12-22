'use strict';
// Pure rules for sections (docs/specs/sections.md SC1 to SC24). No I/O, no clock, no randomness.
// A section is a named stretch of one take, kept as ledger events (section.start / section.edit / section.assign): every version of one eid
// carries the full state. This file turns those events into time spans, says which section an item falls in, cuts a session detail down to a
// scope (scopeDetail), and holds the rules for section clips (the part-only video) and the share scope columns.
const L = require('./ledger-rules');

const MAX_SECTIONS = 100;
const MAX_SCOPE_SECTIONS = 24;          // LibAccess.section_ids is varchar(255): 24 ids of 9 characters and 23 commas fit
const AUTO_WINDOW_MS = 8000;
const CLIP_STALE_MS = 30 * 60 * 1000;
const CLIP_LEAD_MAX_MS = 20000;         // a passthrough clip starts at a keyframe at or before the start, never more than this much earlier
const CLIP_MAX_BYTES = 8 * 1073741824;
const num = (v) => Number(v) || 0;
const clean = L.cleanSectionName;
const CID_RE = /^[A-Za-z0-9_.:-]{1,64}$/;
const SECTION_SOURCE_RE = /^section:(s[0-9a-f]{8})$/;
const parseSectionSource = (s) => { const m = typeof s === 'string' ? SECTION_SOURCE_RE.exec(s) : null; return m ? m[1] : null; };
const sectionSource = (id) => 'section:' + id;
const isSectionEvent = (e) => !!e && L.SECTION_KINDS.includes(e.kind);

// ---- takes, from the rec.* events. [{no, startAt, stopAt, lengthMs}] in the order they began; `no` is the Mac's take_no, else the order (1, 2, ...).
function takeTable(recEvents) {
  // The latest version of each event only: a real stop, or a voided one (rec.void), replaces the synthetic stop under the same eid.
  const latest = new Map();
  for (const e of recEvents || []) {
    if (!e || typeof e.kind !== 'string' || !e.kind.startsWith('rec.')) continue;
    const have = latest.get(e.eid || e);
    if (!have || (e.ver || 1) > (have.ver || 1) || ((e.ver || 1) === (have.ver || 1) && L.seqCmp(e.seq, have.seq) > 0)) latest.set(e.eid || e, e);
  }
  const recs = [...latest.values()].sort((a, b) => (a.at - b.at) || L.seqCmp(a.seq, b.seq));
  const takes = [];
  for (const e of recs) {
    if (e.kind === 'rec.start') takes.push({ no: e.take_no != null ? e.take_no : takes.length + 1, startAt: e.at, stopAt: null, lengthMs: null });
    else if (e.kind === 'rec.stop' && takes.length && takes[takes.length - 1].stopAt === null) takes[takes.length - 1].stopAt = e.at;
  }
  for (let i = 0; i < takes.length; i++) {
    const t = takes[i], next = takes[i + 1];
    if (t.stopAt !== null) t.lengthMs = L.takeMsAt(recs, t.stopAt);
    else if (next) t.lengthMs = L.takeMsAt(recs, Math.max(t.startAt, next.startAt - 1));
  }
  return takes;
}
// The take a moment of wall time falls in: the one running then, or null (nothing was recording).
function takeAtWall(takes, at) {
  for (let i = takes.length - 1; i >= 0; i--) {
    const t = takes[i];
    if (t.startAt <= at) return t.stopAt === null || at <= t.stopAt ? t : null;
  }
  return null;
}
// {take_ms, take_no} for a section made at `now`, or null when no take is running (the section is held, SC8).
function takeStamp(recEvents, now) {
  const at = L.takeAt(recEvents, now);
  if (!at) return null;
  const t = takeAtWall(takeTable(recEvents), now);
  return { take_ms: at.take_ms, take_no: at.take_no != null ? at.take_no : (t ? t.no : null) };
}
// The take an item belongs to (SC9). item: {takeNo?, at?, take? (ms on the take clock)}.
function takeOf(item, recEvents) {
  if (item.takeNo != null) return item.takeNo;
  const takes = takeTable(recEvents);
  if (!takes.length) return item.take != null ? 1 : null;
  if (item.at != null) {
    const t = takeAtWall(takes, item.at);
    if (t) return t.no;
    if (item.take != null) { const before = takes.filter((x) => x.startAt <= item.at); if (before.length) return before[before.length - 1].no; }
    return null;
  }
  return item.take != null ? takes[0].no : null;
}

// ---- events -> sections
// The latest version of each section eid. events: any ledger events (other kinds are ignored). Highest ver wins, then the later seq.
function foldSections(events) {
  const by = new Map();
  for (const e of events || []) {
    if (!isSectionEvent(e)) continue;
    const have = by.get(e.eid);
    if (!have || e.ver > have.ver || (e.ver === have.ver && L.seqCmp(e.seq, have.seq) > 0)) by.set(e.eid, e);
  }
  return [...by.values()];
}
// recordingLength: ms of the last take when it has no rec.stop (the Mac's saved length); null when unknown.
function resolveSections(events, recEvents, recordingLength = null) {
  const takes = takeTable(recEvents);
  const lengthOf = (no) => {
    const i = takes.findIndex((t) => t.no === no);
    if (i < 0) return takes.length ? null : (typeof recordingLength === 'number' ? recordingLength : null);
    const t = takes[i];
    if (t.lengthMs !== null) return t.lengthMs;
    return i === takes.length - 1 && typeof recordingLength === 'number' ? recordingLength : null;
  };
  const items = [];
  for (const e of foldSections(events)) {
    if (e.deleted) continue;
    const d = e.data || {};
    let takeNo = e.take_no, start = e.take_ms;
    if (start == null) {
      if (d.held !== true) continue;
      const t = takes.find((x) => x.startAt >= e.at);   // held: it starts with the first take that began after it was made
      if (!t) continue;
      takeNo = t.no; start = 0;
    }
    if (takeNo == null) continue;
    items.push({ e, id: e.eid, takeNo, start, manualEnd: e.end_ms == null ? null : e.end_ms, name: d.name || '', source: d.source === 'manual' ? 'manual' : 'auto', slot: d.slot || null, assignee: d.assignee || null });
  }
  const out = [];
  const nos = [...new Set(items.map((i) => i.takeNo))].sort((a, b) => a - b);
  for (const no of nos) {
    const takeEnd = lengthOf(no);
    // same start: the manual one wins, else the later version; the other is dropped
    const best = new Map();
    for (const it of items.filter((i) => i.takeNo === no && (takeEnd === null || i.start < takeEnd))) {
      const have = best.get(it.start);
      const wins = !have || (it.source === 'manual' && have.source !== 'manual') || (it.source === have.source && L.seqCmp(it.e.seq, have.e.seq) > 0);
      if (wins) best.set(it.start, it);
    }
    const list = [...best.values()].sort((a, b) => a.start - b.start);
    for (let i = 0; i < list.length; i++) {
      const it = list[i];
      let end = i + 1 < list.length ? list[i + 1].start : takeEnd;
      if (it.manualEnd !== null && (end === null || it.manualEnd < end)) end = it.manualEnd;
      if (end !== null && end <= it.start) continue;
      out.push({ id: it.id, name: it.name, takeNo: no, startMs: it.start, endMs: end, source: it.source, ...(it.slot ? { slot: it.slot } : {}), assignee: it.assignee });
    }
  }
  return out;
}
// The section holding a take time ([start, end)); null when none.
function sectionOf(sections, takeNo, ms) {
  if (takeNo == null || ms == null) return null;
  return (sections || []).find((s) => s.takeNo === takeNo && ms >= s.startMs && (s.endMs === null || ms < s.endMs)) || null;
}

// The queued section (sections.md SC26): the latest version of an eid that is still held (no time, `data.held`), not removed. null when none.
function pendingQueued(events) {
  const held = foldSections(events).filter((e) => !e.deleted && e.take_ms == null && e.data && e.data.held === true);
  held.sort((a, b) => L.seqCmp(b.seq, a.seq));
  return held[0] || null;
}

// ---- the views people get
function sectionView(s, { assignee = false, clip = null } = {}) {
  return { id: s.id, name: s.name, takeNo: s.takeNo, startMs: s.startMs, endMs: s.endMs, source: s.source, ...(s.slot ? { slot: s.slot } : {}), ...(assignee && s.assignee ? { assignee: s.assignee } : {}), ...(clip ? { clip } : {}) };
}

// ---- section events made by a person or the Mac
const newEvent = ({ eid, kind, cid, by, at, take_ms = null, end_ms = null, take_no = null, data = {}, deleted = false }) => ({
  seq: '0', eid, kind, ver: 1, cid, by: { id: by.id, name: by.name || '', role: by.role || '' }, to: '', at, take_ms, end_ms, take_no, data, deleted,
});
const defaultName = (sections) => 'Section ' + ((sections || []).length + 1);
// The next version of an edited section from a producer event (the Mac's /event): fields left out keep their value. `prev` is the latest event, `resolved` the section as resolved.
function mergeEdit(prev, resolved, v) {
  const base = prev.data || {};
  return {
    take_ms: v.take_ms != null ? v.take_ms : (resolved ? resolved.startMs : prev.take_ms),
    take_no: v.take_no != null ? v.take_no : (resolved ? resolved.takeNo : prev.take_no),
    end_ms: v.end_ms === undefined ? prev.end_ms : v.end_ms,
    data: { ...base, ...v.data, held: false },
    deleted: v.deleted === true,
  };
}

// POST /sections body (library): {ok, p} | {ok:false, error}
function validateSectionBody(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'Send an action.' };
  if (typeof body.cid !== 'string' || !CID_RE.test(body.cid)) return { ok: false, error: 'bad cid' };
  const action = body.action;
  const p = { action, cid: body.cid };
  const id = () => (typeof body.id === 'string' && L.SECTION_EID_RE.test(body.id) ? body.id : null);
  const ms = (v) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 && v < 1e9 ? Math.floor(v) : null);
  if (action === 'add') {
    if (!Number.isInteger(body.takeNo) || body.takeNo < 1 || body.takeNo > 999) return { ok: false, error: 'Say which take.' };
    p.takeNo = body.takeNo; p.startMs = ms(body.startMs);
    if (p.startMs === null) return { ok: false, error: 'Say where the section starts.' };
    if (body.name !== undefined) { p.name = clean(body.name); if (!p.name) return { ok: false, error: 'Give the section a name.' }; }
    return { ok: true, p };
  }
  if (!['rename', 'move', 'assign', 'remove'].includes(action)) return { ok: false, error: 'Unknown action.' };
  p.id = id();
  if (!p.id) return { ok: false, error: 'bad id' };
  if (action === 'rename') { p.name = clean(body.name); if (!p.name) return { ok: false, error: 'Give the section a name.' }; }
  if (action === 'move') {
    if (body.startMs !== undefined) { p.startMs = ms(body.startMs); if (p.startMs === null) return { ok: false, error: 'bad startMs' }; }
    if (body.endMs !== undefined) { if (body.endMs === null) p.endMs = null; else { p.endMs = ms(body.endMs); if (p.endMs === null) return { ok: false, error: 'bad endMs' }; } }
    if (p.startMs === undefined && p.endMs === undefined) return { ok: false, error: 'Say what to move.' };
  }
  if (action === 'assign') {
    if (body.email === undefined || body.email === null || body.email === '') p.assignee = null;
    else { const cd = L.cleanSectionData({ assignee: { email: body.email, name: body.name } }); if (!cd.ok) return { ok: false, error: 'Give an email address.' }; p.assignee = cd.data.assignee; }
  }
  return { ok: true, p };
}
// The event a validated library action makes. {ok, event} | {ok:false, status, error}.
//   prev: the latest event of that eid (or null); sections: resolved sections now; recEvents; recordingLength (ms|null).
function applyAction({ p, prev, sections, recEvents, recordingLength = null, by, now, eid }) {
  const takes = takeTable(recEvents);
  const takeLen = (no) => { const t = takes.find((x) => x.no === no); if (t && t.lengthMs !== null) return t.lengthMs; return !takes.length || (t && t === takes[takes.length - 1]) ? recordingLength : null; };
  const bad = (status, error) => ({ ok: false, status, error });
  if (p.action === 'add') {
    if (takes.length && !takes.some((t) => t.no === p.takeNo)) return bad(400, 'There is no such take.');
    const len = takeLen(p.takeNo);
    if (len !== null && len !== undefined && p.startMs >= len) return bad(400, 'That is past the end of the take.');
    return { ok: true, event: newEvent({ eid, kind: 'section.start', cid: p.cid, by, at: now, take_ms: p.startMs, take_no: p.takeNo, data: { name: p.name || defaultName(sections), source: 'manual' } }) };
  }
  const cur = sections.find((s) => s.id === p.id);
  if (!cur || !prev || prev.deleted) return bad(404, 'section not found');
  let take_ms = cur.startMs, end_ms = prev.end_ms == null ? null : prev.end_ms;
  const data = { ...(prev.data || {}), held: false };
  let kind = 'section.edit', deleted = false;
  if (p.action === 'rename') data.name = p.name;
  else if (p.action === 'assign') { kind = 'section.assign'; data.assignee = p.assignee; }
  else if (p.action === 'remove') deleted = true;
  else {
    if (p.startMs !== undefined) {
      const len = takeLen(cur.takeNo);
      if (len !== null && len !== undefined && p.startMs >= len) return bad(400, 'That is past the end of the take.');
      take_ms = p.startMs;
    }
    if (p.endMs !== undefined) end_ms = p.endMs;
    if (end_ms !== null && end_ms <= take_ms) return bad(400, 'A section has to end after it starts.');
  }
  if (!deleted && p.action !== 'rename' && p.action !== 'assign' && p.startMs !== undefined && p.startMs !== cur.startMs) data.source = 'manual';
  return { ok: true, event: newEvent({ eid: p.id, kind, cid: p.cid, by, at: now, take_ms, end_ms, take_no: cur.takeNo, data, deleted }) };
}

// ---- Auto start (SC5). Mirrored in Swift (SectionRules.autoAction); both pass test/section-fixtures.json.
// {enabled, recording, next: presenter name | null, lastAutoAt: ms | null, now} -> {kind:'none'} | {kind:'start', name} | {kind:'rename', name}
function autoAction({ enabled = true, recording = false, next = null, lastAutoAt = null, now = 0 } = {}) {
  if (!enabled || !recording) return { kind: 'none' };
  const name = clean(next);
  if (!name) return { kind: 'none' };
  if (typeof lastAutoAt === 'number' && now - lastAutoAt >= 0 && now - lastAutoAt < AUTO_WINDOW_MS) return { kind: 'rename', name };
  return { kind: 'start', name };
}

// ---- scope (the LibAccess columns: scope, section_ids, video_mode)
const WHOLE = Object.freeze({ mode: 'whole' });
// Reading a row: anything that is not empty is a sections scope (a value we do not know shows less, never more).
function scopeOfRow(a) {
  const s = a && a.scope != null ? String(a.scope).trim() : '';
  if (!s || s === 'null') return { mode: 'whole' };
  const ids = String(a.section_ids || '').split(',').map((x) => x.trim()).filter((x) => L.SECTION_EID_RE.test(x));
  return { mode: 'sections', video: a.video_mode === 'whole' ? 'whole' : 'part', sections: [...new Set(ids)] };
}
const isScoped = (scope) => !!scope && scope.mode === 'sections';
const columnsOfScope = (scope) => (isScoped(scope) ? { scope: 'sections', section_ids: scope.sections.join(','), video_mode: scope.video } : { scope: '', section_ids: '', video_mode: '' });
const sameScope = (a, b) => JSON.stringify(columnsOfScope(a)) === JSON.stringify(columnsOfScope(b));
// The body's `scope` -> {ok, scope} | {ok:false, error}; `undefined` stays undefined (no change). known = ids of sections that exist (null: not checked).
function parseScope(raw, known = null) {
  if (raw === undefined) return { ok: true, scope: undefined };
  if (raw === null || (typeof raw === 'object' && raw.mode === 'whole')) return { ok: true, scope: { mode: 'whole' } };
  if (typeof raw !== 'object' || Array.isArray(raw) || !(raw.mode === 'sections' || (raw.mode === undefined && Array.isArray(raw.sections)))) return { ok: false, error: 'bad scope' };
  const ids = Array.isArray(raw.sections) ? [...new Set(raw.sections)] : [];
  if (!ids.length) return { ok: false, error: 'Pick at least one section.' };
  if (ids.length > MAX_SCOPE_SECTIONS || !ids.every((x) => typeof x === 'string' && L.SECTION_EID_RE.test(x))) return { ok: false, error: 'bad scope' };
  if (known && !ids.every((x) => known.includes(x))) return { ok: false, error: 'That section is not in this session.' };
  const video = raw.video === undefined ? 'part' : raw.video;
  if (video !== 'part' && video !== 'whole') return { ok: false, error: 'bad scope' };
  return { ok: true, scope: { mode: 'sections', video, sections: ids } };
}

// ---- scopeDetail (SC15): the session detail cut down to a scoped reader's sections. Pure.
//   body: library.js detail's answer; scope: {mode:'sections', video, sections:[ids]}; sections: ALL resolved sections;
//   ctx: {recEvents, buckets (store.listReactionBuckets), questionEvents (the question events of the ledger)}
function scopeDetail(body, scope, sections, ctx = {}) {
  if (!isScoped(scope)) return body;
  const rec = ctx.recEvents || [];
  const mine = (sections || []).filter((s) => scope.sections.includes(s.id));
  const part = scope.video === 'part';
  const inMine = (takeNo, ms) => !!sectionOf(mine, takeNo, ms);
  const firstTake = (takeTable(rec)[0] || { no: 1 }).no;
  const out = { ...body };
  out.notes = (body.notes || []).filter((n) => n.take != null && inMine(takeOf({ at: n.at, take: n.take * 1000 }, rec), n.take * 1000));
  const qev = new Map();
  for (const e of ctx.questionEvents || []) if (e.kind === 'question' && e.data && e.data.qid != null) qev.set(String(e.data.qid), e);
  const spans = new Map(((body.recording && body.recording.questions) || []).map((q) => [String(q.id), q]));
  const questionTime = (q) => {
    const e = qev.get(String(q.id));
    if (e && e.take_ms != null) return { takeNo: takeOf({ takeNo: e.take_no, at: e.at, take: e.take_ms }, rec), ms: e.take_ms };
    const sp = spans.get(String(q.id));
    if (sp && typeof sp.asked === 'number') return { takeNo: firstTake, ms: sp.asked * 1000 };
    const ms = L.takeMsAt(rec, q.at);
    return ms === null ? null : { takeNo: takeOf({ at: q.at, take: ms }, rec), ms };
  };
  out.questions = (body.questions || []).filter((q) => { const t = questionTime(q); return !!t && inMine(t.takeNo, t.ms); });
  const totals = {}, series = [];
  let total = 0;
  for (const b of ctx.buckets || []) {
    if (b.take == null) continue;
    const ms = b.take * 1000;
    if (!inMine(takeOf({ at: b.t, take: ms }, rec), ms)) continue;
    let here = 0;
    for (const [k, n] of Object.entries(b.counts || {})) { totals[k] = (totals[k] || 0) + num(n); total += num(n); here += num(n); }
    if (here > 0 && series.length < 600) series.push({ t: b.t, take: b.take, n: here });
  }
  out.reactions = { total, byEmoji: totals, buckets: series };
  out.messages = [];
  if (body.recording) {
    const r = { ...body.recording };
    delete r.pauses;
    r.clips = (r.clips || []).filter((c) => inMine(firstTake, c.start * 1000));
    r.questions = (r.questions || []).filter((q) => { const t = typeof q.asked === 'number' ? q.asked : (q.shows && q.shows[0] ? q.shows[0][0] : null); return t !== null && inMine(firstTake, t * 1000); });
    if (part) {
      const known = typeof r.length === 'number' ? r.length * 1000 : null;
      r.length = mine.reduce((sum, s) => sum + (s.endMs !== null ? s.endMs - s.startMs : (known !== null ? Math.max(0, known - s.startMs) : 0)), 0) / 1000;
    }
    out.recording = r;
  }
  out.sections = mine.map((s) => sectionView(s));
  out.scope = { mode: 'sections', video: scope.video, sections: mine.map((s) => s.id) };
  out.session = { ...body.session, scoped: true };
  if (part) {
    out.session.youtubeId = '';
    if (out.session.cloud) { const { thumb, ...rest } = out.session.cloud; out.session.cloud = rest; }
    delete out.renders; delete out.play;
  }
  delete out.people;
  return out;
}

// ---- section clips (LibSectionClip): a passthrough cut of one section, uploaded to the package's sections/ folder
// Columns: session, section, take_no, start_ms, end_ms, clip_start_ms, folder_id, file_id, name, size, length_ms, state, by_user, by_name, made, updated, done_bytes.
const CLIP_STATES = ['uploading', 'ready', 'failed', 'canceled'];
function clipDerive(row, now) {
  if (!row) return 'failed';
  const s = CLIP_STATES.includes(row.state) ? row.state : 'failed';
  return s === 'uploading' && now - num(row.updated || row.made) > CLIP_STALE_MS ? 'failed' : s;
}
// Is this clip the cut of the section as it is now (SC18)?
const clipFresh = (row, s) => !!row && !!s && String(row.section) === s.id && num(row.take_no) === s.takeNo && num(row.start_ms) === s.startMs && s.endMs !== null && num(row.end_ms) === s.endMs;
const freshReady = (rows, s, now) => (rows || []).filter((r) => clipFresh(r, s) && clipDerive(r, now) === 'ready').sort((a, b) => num(b.made) - num(a.made))[0] || null;
const freshOngoing = (rows, s, now) => (rows || []).find((r) => clipFresh(r, s) && clipDerive(r, now) === 'uploading') || null;
function clipState(rows, s, now) {
  const mineRows = (rows || []).filter((r) => String(r.section) === s.id);
  if (freshReady(mineRows, s, now)) return { state: 'ready', percent: 100 };
  const up = freshOngoing(mineRows, s, now);
  if (up) return { state: 'uploading', percent: clipPercent(up) };
  const stale = mineRows.some((r) => ['ready', 'uploading'].includes(clipDerive(r, now)));
  return { state: 'none', percent: 0, ...(stale ? { stale: true } : {}) };
}
const clipPercent = (row) => (num(row.size) > 0 ? Math.max(0, Math.min(100, Math.floor((num(row.done_bytes) / num(row.size)) * 100))) : 0);
const clipName = (sid, n, ext = 'mp4') => `${sid}-${n}.${ext}`;
function parseClipCreate(b) {
  b = b && typeof b === 'object' ? b : {};
  const section = typeof b.section === 'string' && L.SECTION_EID_RE.test(b.section) ? b.section : '';
  if (!section) return { error: 'Say which section.' };
  const ms = (v) => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? Math.floor(v) : null);
  const startMs = ms(b.startMs), endMs = ms(b.endMs);
  if (startMs === null || endMs === null || endMs <= startMs) return { error: 'Say where the part starts and ends.' };
  const name = clean(b.name);
  const nm = new RegExp('^' + section + '-[0-9]{1,4}\\.(mp4|m4v|mov)$').test(name);
  if (!nm) return { error: 'A section clip is named <section>-<number>.mp4.' };
  const size = Math.floor(num(b.size));
  if (!(size > 0)) return { error: 'Say how big the clip is.' };
  if (size > CLIP_MAX_BYTES) return { error: 'That clip is bigger than Greenroom sends (8 GB).' };
  return { section, startMs, endMs, name, size, lengthMs: Math.max(0, Math.floor(num(b.lengthMs))) };
}
function clipApply(row, event, now, data = {}) {
  const st = clipDerive(row, now);
  if (event === 'progress') return st === 'uploading' ? { ok: true, patch: { done_bytes: Math.max(0, Math.min(num(row.size), Math.floor(num(data.doneBytes)))), updated: now, ...(data.fileId ? { file_id: String(data.fileId) } : {}) } } : { ok: false };
  if (event === 'commit') return st === 'uploading' ? { ok: true, patch: { state: 'ready', file_id: String(data.fileId), done_bytes: num(row.size), updated: now, clip_start_ms: data.clipStartMs, ...(data.lengthMs > 0 ? { length_ms: data.lengthMs } : {}) } } : { ok: false };
  if (event === 'cancel') return st === 'uploading' || st === 'failed' ? { ok: true, patch: { state: 'canceled', updated: now } } : { ok: false };
  return { ok: false };
}
function clipView(row, s, now, meId) {
  const state = clipDerive(row, now);
  return { id: String(row.id), section: String(row.section), name: row.name || '', size: num(row.size), lengthMs: num(row.length_ms), startMs: num(row.start_ms), endMs: num(row.end_ms), clipStartMs: num(row.clip_start_ms), takeNo: num(row.take_no), by: row.by_name || '', at: num(row.made), state, percent: state === 'ready' ? 100 : clipPercent(row), fresh: clipFresh(row, s), mine: String(row.by_user) === String(meId) };
}

module.exports = {
  MAX_SECTIONS, MAX_SCOPE_SECTIONS, AUTO_WINDOW_MS, CLIP_STALE_MS, CLIP_LEAD_MAX_MS, WHOLE, CID_RE,
  parseSectionSource, sectionSource, isSectionEvent, takeTable, takeStamp, takeOf, foldSections, resolveSections, sectionOf, sectionView,
  newEvent, defaultName, pendingQueued, mergeEdit, validateSectionBody, applyAction, autoAction,
  scopeOfRow, isScoped, columnsOfScope, sameScope, parseScope, scopeDetail,
  clipDerive, clipFresh, freshReady, freshOngoing, clipState, clipPercent, clipName, parseClipCreate, clipApply, clipView,
};
