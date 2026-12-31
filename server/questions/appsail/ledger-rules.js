'use strict';
// The session ledger's pure decisions (docs/specs/session-ledger.md). No I/O, no clock, no randomness.
// An EVENT is one version of a timeline item: {seq, eid, kind, ver, cid, by:{id,name,role}, to, at, take_ms, end_ms, take_no, data, deleted}.
// A RECORD is the page-facing view of the latest version of a note or a message (crew-catalyst-sync.md K2.2): same shapes as before.

const DATA_MAX = 10000;                 // SessionEvent.data and SessionState.value are text(10000)
const SECTION_KINDS = ['section.start', 'section.edit', 'section.assign'];   // sections.md SC2: versions of one eid, each with the full state
const PAGE_KINDS = ['note', 'message', ...SECTION_KINDS]; // what the crew page's record stream and records answers carry
const MAC_KINDS = ['chat', 'zreaction', 'clip', 'reactsum'];   // Phase A (session-ledger.md L12): what the Mac sends beyond rec.*: public Zoom chat, Zoom reactions (counted per second), clips (every take), a room recording's reaction counts
const PRODUCER_KINDS = ['rec.start', 'rec.pause', 'rec.resume', 'rec.stop', ...MAC_KINDS, ...SECTION_KINDS];   // what the Mac may send through POST /event
const SECTION_EID_RE = /^s[0-9a-f]{8}$/;
const SECTION_NAME_MAX = 60;
const QUESTION_KINDS = ['question', 'question.shown', 'question.hidden', 'question.answered'];   // written by the server where the action happens (phase 2)
const STATE_KEYS = ['joinCard', 'question', 'recording', 'title'];
const MAX_EVENT_BODY_DATA = 2000;

const num = (v) => { const n = Number(v); return Number.isFinite(n) ? n : null; };
const posOrNull = (v) => { const n = num(v); return n === null || v === '' || n < 0 ? null : n; };

// ---- the session's key (session-ledger.md "Scale"): the QSession ROWID in base 36 (at most 13 characters, so it fits varchar16), never the
// room code (codes are reused over time). Without a row id (tests, a store with none) the code stands in.
function sessionKey(session) {
  const id = session && session.id != null ? String(session.id) : '';
  if (/^[0-9]{1,20}$/.test(id)) { try { return BigInt(id).toString(36); } catch (_) { /* fall through */ } }
  return session && session.code ? String(session.code) : '';
}
const isKey = (k) => typeof k === 'string' && /^[0-9a-z]{1,16}$/.test(k);
// The cursor is the row's ROWID (a bigint, about 5.3e16 on Development: past 2^53). It is a DECIMAL STRING everywhere (never a Number),
// compared by length then lexicographically (digits only, no leading zeros).
const SEQ_RE = /^[1-9][0-9]{0,19}$/;
const isSeq = (v) => typeof v === 'string' && SEQ_RE.test(v);
// A ROWID (string, number or bigint) as a normalized digit string, or null. A Number past 2^53 has already lost digits, so it is refused.
const toSeq = (rowid) => {
  if (typeof rowid === 'bigint') return rowid > 0n ? rowid.toString() : null;
  if (typeof rowid === 'number') return Number.isSafeInteger(rowid) && rowid > 0 ? String(rowid) : null;
  if (typeof rowid !== 'string' || !/^[0-9]{1,20}$/.test(rowid)) return null;
  const t = rowid.replace(/^0+/, '');
  return t || null;
};
// -1, 0, 1. Anything that is not a seq counts as '0' (before everything).
const seqCmp = (a, b) => {
  const x = toSeq(a) || '0', y = toSeq(b) || '0';
  return x.length !== y.length ? (x.length < y.length ? -1 : 1) : (x === y ? 0 : (x < y ? -1 : 1));
};
const seqGt = (a, b) => seqCmp(a, b) > 0;
const seqMax = (a, b) => (seqCmp(a, b) >= 0 ? (toSeq(a) || '0') : (toSeq(b) || '0'));
// A client-sent cursor (query string, Last-Event-ID, JSON number or string) as a digit string; anything else is '0' (from the start).
const cursorOf = (raw) => {
  if (raw === undefined || raw === null) return '0';
  if (typeof raw === 'number') return Number.isSafeInteger(raw) && raw > 0 ? String(raw) : '0';
  return toSeq(String(raw).trim()) || '0';
};
// The next counter value when this process numbers events itself (memory fallback): a string, +1.
const seqNext = (s) => (BigInt(toSeq(s) || '0') + 1n).toString();

// ---- records <-> events
// `actor` is who made THIS version (an edit by the host is the host's version of someone else's note): it is the event's `by`. A note's own
// author rides in `data.author`.
function eventFromRecord(rec, { ver = 1, cid = '', actor = null } = {}) {
  if (rec.kind === 'message') {
    return { seq: String(rec.seq || 0), eid: rec.id, kind: 'message', ver, cid, by: { ...rec.from }, to: rec.to, at: rec.at, take_ms: null, end_ms: null, take_no: null, data: { text: rec.text, ...(rec.file ? { file: { ...rec.file } } : {}), ...(rec.inZoom ? { inZoom: true } : {}) }, deleted: false };
  }
  return {
    seq: String(rec.seq || 0), eid: rec.id, kind: 'note', ver, cid, by: { ...(actor || rec.by) }, to: '', at: rec.at,
    take_ms: rec.take == null ? null : Math.round(rec.take * 1000), end_ms: rec.takeEnd == null ? null : Math.round(rec.takeEnd * 1000), take_no: rec.takeNo == null ? null : rec.takeNo,
    data: { author: { ...rec.by }, text: rec.text, editedAt: rec.editedAt == null ? null : rec.editedAt, reactions: rec.reactions || {} }, deleted: rec.deleted === true,
  };
}
function recordFromEvent(ev) {
  const d = ev.data || {};
  if (ev.kind === 'message') {
    return { kind: 'message', seq: ev.seq, id: ev.eid, from: { ...ev.by }, to: ev.to, text: d.text || '', at: ev.at, cid: ev.cid || '', ...(d.file ? { file: { ...d.file } } : {}), ...(d.inZoom ? { inZoom: true } : {}) };
  }
  if (ev.kind === 'note') {
    return {
      kind: 'note', seq: ev.seq, id: ev.eid, by: { ...(d.author || ev.by) }, text: d.text || '', at: ev.at,
      take: ev.take_ms == null ? null : ev.take_ms / 1000, takeEnd: ev.end_ms == null ? null : ev.end_ms / 1000, takeNo: ev.take_no == null ? null : ev.take_no,
      editedAt: d.editedAt == null ? null : d.editedAt, deleted: ev.deleted === true, reactions: d.reactions || {}, cid: ev.cid || '',
    };
  }
    if (SECTION_KINDS.includes(ev.kind)) {
    return {
      kind: 'section', seq: ev.seq, id: ev.eid, ver: ev.ver, cid: ev.cid || '', by: { ...ev.by }, at: ev.at, takeNo: ev.take_no == null ? null : ev.take_no,
      startMs: ev.take_ms == null ? null : ev.take_ms, endMs: ev.end_ms == null ? null : ev.end_ms, name: d.name || '', source: d.source === 'manual' ? 'manual' : 'auto',
      ...(d.slot ? { slot: d.slot } : {}), assignee: d.assignee || null, held: d.held === true, deleted: ev.deleted === true, via: ev.kind,
    };
  }
  // Any other kind: the generic form (host only in phase 1).
  return { kind: ev.kind, seq: ev.seq, id: ev.eid, ver: ev.ver, cid: ev.cid || '', by: { ...ev.by }, ...(ev.to ? { to: ev.to } : {}), at: ev.at,
    take: ev.take_ms == null ? null : ev.take_ms / 1000, takeEnd: ev.end_ms == null ? null : ev.end_ms / 1000, take_no: ev.take_no == null ? null : ev.take_no,
    data: ev.data || {}, deleted: ev.deleted === true };
}

// Who may read an event: the host sees all; a private message only its two people; every other kind everybody on the crew.
function visibleTo(ev, personId, isHost) {
  if (isHost) return true;
  if (ev.kind === 'message') return ev.by.id === personId || ev.to === personId;
  return true;
}
const isPageKind = (ev) => PAGE_KINDS.includes(ev.kind);

// ---- the data column
// What is stored must fit 10,000 characters (Data Store Text). Notes can outgrow it through reactions: drop the reactors' names first (ids
// stay), then whole reactions from the end. If the WORDS themselves do not fit they are cut, and `truncated: true` says so (the memory copy,
// which the live crew sees, always keeps the full text). Returns the JSON text; always fits.
function fitData(data) {
  let text = JSON.stringify(data || {});
  if (text.length <= DATA_MAX) return text;
  const d = { ...(data || {}) };
  if (d.reactions) {
    d.reactions = Object.fromEntries(Object.entries(d.reactions).map(([k, v]) => [k, v.map((p) => ({ id: p.id }))]));
    text = JSON.stringify(d);
    const keys = Object.keys(d.reactions);
    while (keys.length && text.length > DATA_MAX) { delete d.reactions[keys.pop()]; text = JSON.stringify(d); }
    if (text.length <= DATA_MAX) return text;
  }
  if (typeof d.text === 'string') {
    d.truncated = true;
    const over = text.length - DATA_MAX + 16;
    d.text = d.text.slice(0, Math.max(0, d.text.length - over));
    text = JSON.stringify(d);
    while (text.length > DATA_MAX && d.text.length) { d.text = d.text.slice(0, Math.floor(d.text.length * 0.9)); text = JSON.stringify(d); }
  }
  return text.length <= DATA_MAX ? text : JSON.stringify({ truncated: true });
}
const parseJson = (t) => { try { const o = typeof t === 'string' && t ? JSON.parse(t) : null; return o && typeof o === 'object' && !Array.isArray(o) ? o : {}; } catch (_) { return {}; } };

// ---- rows <-> events (SessionEvent columns)
function rowFromEvent(code, ev) {
  const data = fitData(ev.data);
  return {
    code, seq: 0, eid: ev.eid, kind: ev.kind, ver: ev.ver, cid: ev.cid || '', by_id: ev.by.id, by_name: ev.by.name || '', by_role: ev.by.role || '',
    to_id: ev.to || '', at: ev.at, ...(ev.take_ms == null ? {} : { take_ms: ev.take_ms }), ...(ev.end_ms == null ? {} : { end_ms: ev.end_ms }),
    ...(ev.take_no == null ? {} : { take_no: ev.take_no }), data, deleted: ev.deleted === true,
  };
}
function eventFromRow(x) {
  return {
    seq: toSeq(x.ROWID) || '0', eid: x.eid, kind: x.kind, ver: Number(x.ver) || 1, cid: x.cid || '', by: { id: x.by_id, name: x.by_name || '', role: x.by_role || '' },
    to: x.to_id || '', at: Number(x.at) || 0, take_ms: posOrNull(x.take_ms), end_ms: posOrNull(x.end_ms), take_no: posOrNull(x.take_no),
    data: parseJson(x.data), deleted: x.deleted === true || x.deleted === 'true',
  };
}

// ---- recording time from the rec.* events (L4). `events` are any events; only rec.* count. Wall clock = the server's `at`.
// Returns ms of recording at `wallMs` (running stretches only), or null when no take had started by then.
function takeMsAt(events, wallMs) {
  const recs = events.filter((e) => e.kind.startsWith('rec.') && e.at <= wallMs).sort((a, b) => (a.at - b.at) || seqCmp(a.seq, b.seq));
  let total = 0, since = null, started = false;
  for (const e of recs) {
    if (e.kind === 'rec.start') { started = true; total = 0; since = e.at; }
    else if (e.kind === 'rec.resume') { if (started && since === null) since = e.at; }
    else if ((e.kind === 'rec.pause' || e.kind === 'rec.stop') && since !== null) { total += e.at - since; since = null; }
  }
  if (!started) return null;
  return since !== null ? total + (wallMs - since) : total;
}

// The take the recording was in at `wallMs`, for stamping an event the Mac did not time: {take_ms, take_no} while a take runs (paused counts: the
// clock stands still at what it was), null before the first rec.start and after a rec.stop (nothing was recording).
function takeAt(events, wallMs) {
  const recs = events.filter((e) => e.kind.startsWith('rec.') && e.at <= wallMs).sort((a, b) => (a.at - b.at) || seqCmp(a.seq, b.seq));
  if (!recs.length || recs[recs.length - 1].kind === 'rec.stop') return null;
  const t = takeMsAt(recs, wallMs);
  if (t === null) return null;
  const start = recs.slice().reverse().find((e) => e.kind === 'rec.start');
  return { take_ms: t, take_no: start && start.take_no != null ? start.take_no : null };
}

// ---- questions on the ledger (phase 2). A question is `question` (asked, eid q<id>); every change of what is on screen or answered is its own
// event with its own eid (insert-only, so a retry that finds the status already changed writes nothing). data: {qid, text, name?, from?, to?, removed?}.
const cleanQText = (t) => (typeof t === 'string' ? t.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, 400) : '');
function questionEvent(kind, { qid, text = '', name = '', from, to, eid, cid, by, at, take_ms = null, take_no = null }) {
  const data = { qid: String(qid), text: cleanQText(text) };
  if (kind === 'question' && name) data.name = String(name).slice(0, 40);
  if (from) data.from = from;
  if (to) data.to = to;
  if (kind === 'question.hidden' && to === 'hidden') data.removed = true;
  return { seq: '0', eid, kind, ver: 1, cid, by: { id: by.id, name: by.name || '', role: by.role || '' }, to: '', at, take_ms, end_ms: null, take_no, data, deleted: false };
}
// The kind a status change is on the ledger, or null when it says nothing a timeline needs (new <- answered, new <- hidden).
function questionKindFor(from, to) {
  if (from === to) return null;
  if (to === 'shown') return 'question.shown';
  if (to === 'answered') return 'question.answered';
  if (to === 'hidden') return 'question.hidden';
  if (to === 'new' && from === 'shown') return 'question.hidden';
  return null;
}

// ---- live state (L7)
// What a state value must look like. Returns the cleaned value or null.
function cleanState(key, v) {
  if (!STATE_KEYS.includes(key) || !v || typeof v !== 'object') return null;
  const t = (s, max) => (typeof s === 'string' ? s.slice(0, max) : '');
  const who = (w) => (w && typeof w === 'object' ? { id: t(w.id, 64), name: t(w.name, 120), ...(w.role ? { role: t(w.role, 16) } : {}) } : null);
  if (key === 'joinCard') return { on: v.on === true, by: who(v.by), at: num(v.at) || 0 };
  if (key === 'question') return { id: v.id == null ? null : String(v.id).slice(0, 64), text: t(v.text, 400), by: who(v.by), at: num(v.at) || 0 };
  if (key === 'title') return { title: t(v.title, 80), by: who(v.by) };
  const state = ['off', 'on', 'paused'].includes(v.state) ? v.state : 'off';
  return { state, takeStartedAt: num(v.takeStartedAt), pausedAt: num(v.pausedAt), pausedTotalMs: num(v.pausedTotalMs) || 0, macNow: num(v.macNow), at: num(v.at) || 0 };
}
// What the audience may see of a state value: no names of crew members.
function publicState(key, v) {
  if (!v) return null;
  if (key === 'question') return { id: v.id, text: v.text, at: v.at };
  if (key === 'joinCard') return { on: v.on, at: v.at };
  if (key === 'title') return { title: v.title };
  if (key === 'recording') return { state: v.state, takeStartedAt: v.takeStartedAt, pausedAt: v.pausedAt, pausedTotalMs: v.pausedTotalMs, macNow: v.macNow };
  return null;
}
// The recording state the Mac's snapshot describes (null when it does not say).
function recordingFromSnapshot(st, now) {
  if (!st || typeof st !== 'object') return null;
  const started = typeof st.takeStartedAt === 'number' ? st.takeStartedAt : null;
  const rec = st.recording !== false && started !== null;
  const paused = rec && typeof st.pausedAt === 'number';
  return cleanState('recording', { state: !rec ? 'off' : paused ? 'paused' : 'on', takeStartedAt: rec ? started : null, pausedAt: paused ? st.pausedAt : null, pausedTotalMs: typeof st.pausedTotalMs === 'number' ? st.pausedTotalMs : 0, macNow: typeof st.macNow === 'number' ? st.macNow : null, at: now });
}
// Same meaning, ignoring `at`/`macNow` (they move on every snapshot): true when a push would tell the page nothing new.
function sameState(key, a, b) {
  if (!a || !b) return a === b;
  const strip = (v) => { const { at, macNow, ...rest } = v; return JSON.stringify(rest); };
  return strip(a) === strip(b);
}

// ---- sections (sections.md SC2): what a section's `data` may hold. Fields left out are left out (an edit merges onto the latest version).
const cleanSectionName = (t) => (typeof t === 'string' ? t.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, SECTION_NAME_MAX) : '');
const SECTION_EMAIL_RE = /^[A-Za-z0-9._+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}$/;
// {ok, data} | {ok:false, error}. `assignee: null` clears it.
function cleanSectionData(d) {
  if (d === undefined || d === null) return { ok: true, data: {} };
  if (typeof d !== 'object' || Array.isArray(d)) return { ok: false, error: 'bad data' };
  const out = {};
  if (d.name !== undefined) { const n = cleanSectionName(d.name); if (!n) return { ok: false, error: 'bad name' }; out.name = n; }
  if (d.source !== undefined) { if (d.source !== 'auto' && d.source !== 'manual') return { ok: false, error: 'bad source' }; out.source = d.source; }
  if (d.slot !== undefined && d.slot !== null) { if (!Number.isInteger(d.slot) || d.slot < 1 || d.slot > 4) return { ok: false, error: 'bad slot' }; out.slot = d.slot; }
  if (d.assignee !== undefined) {
    if (d.assignee === null) out.assignee = null;
    else {
      const email = d.assignee && typeof d.assignee.email === 'string' ? d.assignee.email.trim().toLowerCase() : '';
      if (!SECTION_EMAIL_RE.test(email)) return { ok: false, error: 'bad assignee' };
      out.assignee = { email, name: cleanSectionName(d.assignee.name) || email.split('@')[0] };
    }
  }
  return { ok: true, data: out };
}

// ---- Phase A kinds (L12). chat: data {from, text} (public Zoom chat only; the Mac never sends a private chat). zreaction: one eid per second per emoji,
// data {emoji, n, sec, source:'zoom'}, each send is a newer version carrying the count so far (counted, not one row per tap). clip: eid c<id>, take_ms..end_ms.
// `at` is the Mac's own wall clock (an outbox replay would otherwise say "now"); the caller keeps it only when it is plausible.
const cleanLine = (t, max) => (typeof t === 'string' ? t.replace(/[\u0000-\u0008\u000b-\u001f\u007f]/g, ' ').trim().slice(0, max) : '');
const EMOJI_RE = /^[^\u0000-\u001f\u007f\s]{1,16}$/u;
function emojiKey(e) { return Array.from(e).map((c) => c.codePointAt(0).toString(16)).join('-').slice(0, 40); }
function validateMacEvent(body, take_ms, take_no) {
  const at = body.at === undefined || body.at === null ? null : (Number.isFinite(body.at) && body.at > 0 ? Math.floor(body.at) : undefined);
  if (at === undefined) return { ok: false, error: 'bad at' };
  const d = body.data && typeof body.data === 'object' && !Array.isArray(body.data) ? body.data : null;
  if (!d) return { ok: false, error: 'bad data' };
  const base = { ok: true, cid: body.cid, kind: body.kind, take_ms, take_no, at };
  if (body.kind === 'chat') {
    const text = cleanLine(d.text, 2000), from = cleanLine(d.from, 80);
    if (!text) return { ok: false, error: 'bad text' };
    return { ...base, data: { from: from || 'Someone', text } };
  }
  if (body.kind === 'zreaction') {
    const emoji = typeof d.emoji === 'string' ? d.emoji.trim() : '';
    const sec = Number.isFinite(d.sec) && d.sec > 0 ? Math.floor(d.sec) : 0;
    const n = Number.isFinite(d.n) ? Math.floor(d.n) : 0;
    if (!EMOJI_RE.test(emoji) || !sec || n < 1 || n > 100000) return { ok: false, error: 'bad reaction' };
    return { ...base, eid: 'z' + sec + '.' + emojiKey(emoji), at: sec * 1000, data: { emoji, n, sec, source: 'zoom' } };
  }
  // reactsum: what a room take's reactions add up to, sent after an upload (timeline-rules.js reactionGraph). Counts only, no names.
  // data {rev, part, steps: [[second into the take, {emoji: n}]]}; a later upload (a higher rev) stands for the whole take.
  if (body.kind === 'reactsum') {
    const rev = Number.isFinite(d.rev) && d.rev > 0 ? Math.floor(d.rev) : 0;
    const part = Number.isInteger(d.part) && d.part >= 0 && d.part < 200 ? d.part : null;
    if (!rev || part === null || take_no === null || !Array.isArray(d.steps) || d.steps.length > 100) return { ok: false, error: 'bad counts' };
    const steps = [];
    for (const x of d.steps) {
      if (!Array.isArray(x) || !Number.isInteger(x[0]) || x[0] < 0 || x[0] > 86400 || !x[1] || typeof x[1] !== 'object') return { ok: false, error: 'bad counts' };
      const counts = {};
      for (const [emoji, n] of Object.entries(x[1])) if (EMOJI_RE.test(emoji) && Number.isInteger(n) && n > 0 && n <= 100000) counts[emoji] = n;
      if (Object.keys(counts).length) steps.push([x[0], counts]);
    }
    if (JSON.stringify(steps).length > DATA_MAX - 100) return { ok: false, error: 'bad counts' };
    return { ...base, eid: 'rg' + take_no + '.' + part, data: { rev, part, steps } };
  }
  // clip
  const id = typeof d.id === 'string' && /^[A-Za-z0-9_-]{1,48}$/.test(d.id) ? d.id : '';
  const end_ms = Number.isFinite(body.end_ms) && body.end_ms >= 0 ? Math.floor(body.end_ms) : null;
  if (!id || take_ms === null || end_ms === null || end_ms <= take_ms || take_no === null) return { ok: false, error: 'bad clip' };
  const clipAt = Number.isFinite(d.at) && d.at > 0 ? Math.floor(d.at) : null;
  return { ...base, eid: 'c' + id, end_ms, data: { id, ...(clipAt ? { at: clipAt } : {}) } };
}

// The wall time of a Mac event: its own `at` when it is plausible (not in the future, not older than a day: an outbox replay), else the server's now.
const macAt = (v, now) => (v.at && v.at <= now + 60000 && v.at >= now - 86400000 * 2 ? v.at : now);
const MAC_KIND_CAP = { chat: 5000, zreaction: 20000, clip: 500, reactsum: 2000 };

// ---- POST /event (the Mac as a producer): {cid, kind, eid?, take_ms?, take_no?, data?}
function validateProducerEvent(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'bad request' };
  if (typeof body.cid !== 'string' || !/^[A-Za-z0-9_.:-]{1,64}$/.test(body.cid)) return { ok: false, error: 'bad cid' };
  if (typeof body.kind !== 'string' || !PRODUCER_KINDS.includes(body.kind)) return { ok: false, error: 'unknown kind' };
  const take_ms = body.take_ms === undefined || body.take_ms === null ? null : (Number.isFinite(body.take_ms) && body.take_ms >= 0 ? Math.floor(body.take_ms) : undefined);
  if (take_ms === undefined) return { ok: false, error: 'bad take_ms' };
  const take_no = body.take_no === undefined || body.take_no === null ? null : (Number.isInteger(body.take_no) && body.take_no >= 1 && body.take_no < 1000 ? body.take_no : undefined);
  if (take_no === undefined) return { ok: false, error: 'bad take_no' };
  if (MAC_KINDS.includes(body.kind)) return validateMacEvent(body, take_ms, take_no);
  const isSection = SECTION_KINDS.includes(body.kind);
  let eid, end_ms, deleted = false;
  if (isSection) {
    if (body.eid !== undefined && (typeof body.eid !== 'string' || !SECTION_EID_RE.test(body.eid))) return { ok: false, error: 'bad eid' };
    if (body.kind !== 'section.start' && body.eid === undefined) return { ok: false, error: 'bad eid' };
    eid = body.eid;
    if (body.end_ms !== undefined && body.end_ms !== null && !(Number.isFinite(body.end_ms) && body.end_ms >= 0)) return { ok: false, error: 'bad end_ms' };
    end_ms = body.end_ms === undefined ? undefined : (body.end_ms === null ? null : Math.floor(body.end_ms));
    deleted = body.deleted === true;
    const cd = cleanSectionData(body.data);
    if (!cd.ok) return { ok: false, error: cd.error };
    return { ok: true, cid: body.cid, kind: body.kind, take_ms, take_no, data: cd.data, eid, end_ms, deleted };
  }
  let data = {};
  if (body.data !== undefined) {
    if (!body.data || typeof body.data !== 'object' || Array.isArray(body.data) || JSON.stringify(body.data).length > MAX_EVENT_BODY_DATA) return { ok: false, error: 'bad data' };
    data = body.data;
  }
  const at = body.at === undefined || body.at === null ? null : (Number.isFinite(body.at) && body.at > 0 ? Math.floor(body.at) : undefined);
  if (at === undefined) return { ok: false, error: 'bad at' };
  return { ok: true, cid: body.cid, kind: body.kind, take_ms, take_no, data, ...(at ? { at } : {}) };
}

// ---- SSE frames for state
const stateFrame = (key, value, seq, at) => ({ key, value, seq, at });

module.exports = {
  sessionKey, isKey, MAC_KINDS, MAC_KIND_CAP, macAt, validateMacEvent, SECTION_KINDS, SECTION_EID_RE, SECTION_NAME_MAX, cleanSectionName, cleanSectionData, toSeq, isSeq, seqCmp, seqGt, seqMax, cursorOf, seqNext, DATA_MAX, PAGE_KINDS, PRODUCER_KINDS, QUESTION_KINDS, STATE_KEYS, eventFromRecord, recordFromEvent, visibleTo, isPageKind, fitData, parseJson, rowFromEvent, eventFromRow,
  takeMsAt, takeAt, questionEvent, questionKindFor, cleanQText, cleanState, publicState, recordingFromSnapshot, sameState, validateProducerEvent, stateFrame,
};
