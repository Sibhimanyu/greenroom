'use strict';
// Pure decisions for the co-host path (docs/specs/stage-cohost.md C7): limits, action validation, file sniffing,
// SSE frames. No I/O, no clock, no randomness.
const { singleEmoji } = require('./rules');

const MAX_OPERATORS = 2;               // C10: at most 2 operators at once
const MAX_MODERATORS = 200;            // not a product limit: a safety ceiling per session (owner, 2026-12-18)
const MAX_COHOSTS = MAX_OPERATORS + MAX_MODERATORS;   // admitted at once, both roles together
const MAX_PENDING_KNOCKS = 5;
const KNOCK_TTL_MS = 2 * 60 * 1000;
const KNOCK_KEEP_MS = 10 * 60 * 1000;
const MAX_NAME = 40;
const ID_RE = /^[A-Za-z0-9_.:-]{1,64}$/;

const MAX_STATE_JSON = 64 * 1024;      // a full snapshot
const MAX_PREVIEW_BYTES = 150 * 1024;
const MAX_THUMB_BYTES = 20 * 1024;
const MAX_THUMBS = 48;
const THUMB_KEY_RE = /^[A-Za-z0-9_-]{1,64}$/;
const CHUNK_BYTES = 256 * 1024;        // upload chunk; every chunk but the last is exactly this long
const MAX_UPLOAD_BYTES = 25 * 1024 * 1024;
const UPLOAD_OPEN_TTL_MS = 10 * 60 * 1000;
const UPLOAD_READY_TTL_MS = 10 * 60 * 1000;
const MAX_NOTE = 2000;
const MAX_REPLY = 500;      // rules.js
const MAX_QUESTION = 280;   // the audience limit (rules.js)

const RATE = {
  titlesPerMinute: 10, reactionSetsPerMinute: 30, actionsPerMinute: 120, chunksPerMinute: 400, pollsPerMinute: 120, uploadsPerHour: 12,
  previewMinGapMs: 250, levelsMinGapMs: 250, stateMinGapMs: 50,
};
const MAX_STREAMS_PER_COHOST = 2;
const MAX_HOST_STREAMS = 2;
const MAX_STREAMS_TOTAL = 600;        // a moderator holds one stream; 200 of them plus operators fit with room to spare
const MAX_STREAMS_PER_IP = 50;        // a classroom behind one Wi-Fi shares one address; the total and per-co-host caps still guard memory
const MAX_ROOMS = 2000;
const ACK_KEEP = 50;
const ACTION_STALE_MS = 30 * 1000;     // the Mac refuses actions older than this (spec C7)

// One entry per action type a co-host may send. Each validates the arguments and returns the cleaned ones or null.
const str = (v, max = 64) => (typeof v === 'string' && v.length >= 1 && v.length <= max ? v : null);
const idv = (v) => (typeof v === 'string' && ID_RE.test(v) ? v : null);
const bool = (v) => (typeof v === 'boolean' ? v : null);
const none = () => ({});
const ACTIONS = {
  record: none, togglePause: none, keepRecording: none,
  stopRecording: (a) => (Number.isInteger(a.take) && a.take >= 1 ? { take: a.take } : {}),   // which take the page means; an older page says nothing
  pickLayout: (a) => { const preset = idv(a.preset); return preset ? { preset } : null; },
  toggleCamera: (a) => { const cameraId = str(a.cameraId, 200); return cameraId ? { cameraId } : null; },   // old pages; new ones send setCamera
  setCamera: (a) => { const cameraId = str(a.cameraId, 200), on = bool(a.on); return cameraId && on !== null ? { cameraId, on } : null; },
  setPaused: (a) => { const on = bool(a.on); return on === null ? null : { on }; },          // on = paused: two people pressing Pause both mean "paused"
  setProjector: (a) => { const on = bool(a.on); return on === null ? null : { on }; },
  usePresentation: none, stopPresenting: none,
  removePresenter: (a) => (a.slot === undefined ? {} : Number.isInteger(a.slot) && a.slot >= 1 && a.slot <= 4 ? { slot: a.slot } : null),   // which presenter slot (1..4); none = slot 1
  goToSlide: (a) => (Number.isInteger(a.to) && a.to >= 0 && a.to <= 100000 ? { to: a.to } : null),
  setJoinCard: (a) => { const on = bool(a.on); return on === null ? null : { on }; },
  clearQuestion: none,
  question: (a) => { const questionId = idv(a.questionId); return questionId && ['show', 'hide', 'answered', 'remove', 'reopen', 'restore'].includes(a.action) ? { action: a.action, questionId } : null; },
  startFresh: none,
  setEveryoneSees: (a) => { const on = bool(a.on); return on === null ? null : { on }; },
  replyQuestion: (a) => {
    const questionId = idv(a.questionId);
    if (!questionId || typeof a.text !== 'string') return null;
    const text = a.text.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
    return text.length <= MAX_REPLY ? { questionId, text } : null;   // empty takes the reply back
  },
  editQuestion: (a) => {
    const questionId = idv(a.questionId);
    if (!questionId || typeof a.text !== 'string') return null;
    const text = a.text.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
    return text && text.length <= MAX_QUESTION ? { questionId, text } : null;
  },
  addQuestion: (a) => {
    if (typeof a.text !== 'string') return null;
    const text = a.text.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
    return text && text.length <= MAX_QUESTION ? { text } : null;
  },
  allowKnock: (a) => { const knockId = idv(a.knockId); return knockId ? { knockId } : null; },
  declineKnock: (a) => { const knockId = idv(a.knockId); return knockId ? { knockId } : null; },
  pickMic: (a) => (typeof a.micId === 'string' && a.micId.length <= 200 ? { micId: a.micId } : null),
  setMacSound: (a) => { const on = bool(a.on); return on === null ? null : { on }; },
  toggleProjector: none,
  clip: (a) => ([1, 2, 3, 4, 5].includes(a.minutes) ? { minutes: a.minutes } : null),   // clipping: the last 1 to 5 whole minutes (the everyday Mac takes 1, 2 and 5; a room all five)
  pickSlide: (a) => { const slideId = idv(a.slideId); return slideId ? { slideId } : null; },
  removeSlide: (a) => { const slideId = idv(a.slideId); return slideId ? { slideId } : null; },
  note: (a) => {
    if (typeof a.text !== 'string') return null;
    const text = a.text.replace(/\u0000/g, '').trim();
    return text && text.length <= MAX_NOTE ? { text } : null;
  },
};
const ACTION_TYPES = Object.keys(ACTIONS);

// ---- A room's own controls (Greenroom Rooms, /rooms/control/). Apart from ACTIONS on purpose: these exist only for a session whose snapshot says
// `room: true`, and only while its `can` list names them (absent = none, so an older Mac is offered nothing). An everyday session still answers
// "unknown action". `who`: 'mod' every helper, 'op' operators and the owner, 'owner' the person whose room it is.
const MAX_DOOR_IDS = 50;
const MAX_CHAT_TEXT = 500;
const CHAT_KEEP = 40;
const oneLine = (v, max) => {
  if (typeof v !== 'string') return null;
  const t = v.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
  return t && t.length <= max ? t : null;
};
const onOff = (a) => { const on = bool(a.on); return on === null ? null : { on }; };
const list = (v) => (Array.isArray(v) ? v : []);
const byId = (v, id) => list(v).find((x) => x && x.id === id);
const CHANGED = 'That changed. Press again.';
const MAX_PRESENTER_TEXT = 2000;
// The buttons of the Mac's card "Share your screen and start recording?" that need nothing at the Mac.
const SHARE_CHOICES = ['share', 'start', 'recordWithout', 'notNow', 'wholeScreen'];
// The Mac's line "LG TV is back." (Share again): an answer names the line it saw, so a newer one takes nothing.
const MAX_AGAIN = 200;
const PERSON_MEDIA = { mute: ['sound', 'mute'], askUnmute: ['sound', 'ask'], stopVideo: ['video', 'stop'], askVideo: ['video', 'ask'] };
const again = {
  can: 'shareAgain', who: 'op', args: (a) => (typeof a.words === 'string' && a.words && a.words.length <= MAX_AGAIN ? { words: a.words } : null),
  check: (c, st) => (st.again === c.words ? null : { status: 409, error: CHANGED }),
};
// An operator's picks: what the Mac's snapshot lists is what may be pressed.
const listed = (field, key) => (c, st) => (byId(st[field], c[key]) ? null : { status: 409, error: CHANGED });
// One argument that is an id; `none` allows "" too (the Mac's own microphone, no second camera).
const pick = (can, field, key, none = false) => ({
  can, who: 'op',
  args: (a) => { const v = none && a[key] === '' ? '' : idv(a[key]); return v === null ? null : { [key]: v }; },
  check: listed(field, key),
});
// The list in order, each one emoji (`singleEmoji`, the questions page's own check), none twice.
const MAX_SHOWN_REACTIONS = 24;
function shownReactions(a) {
  const everything = bool(a.everything);
  if (everything === null || !Array.isArray(a.list) || a.list.length > MAX_SHOWN_REACTIONS) return null;
  const out = a.list.map((e) => (typeof e === 'string' && e.length <= 16 ? singleEmoji(e) : null));
  return out.every(Boolean) ? { list: [...new Set(out)], everything } : null;
}
const ROOM_ACTIONS = {
  setRoomMic: { can: 'mic', who: 'op', args: onOff },
  // One person or all: the ids are the people the page showed, so "all" never lets in somebody who came after the press.
  door: {
    can: 'door', who: 'mod',
    args: (a) => (bool(a.allow) !== null && Array.isArray(a.ids) && a.ids.length >= 1 && a.ids.length <= MAX_DOOR_IDS && a.ids.every((x) => idv(x))
      ? { allow: a.allow, ids: [...new Set(a.ids)] } : null),
    check: (c, st) => { c.ids = c.ids.filter((id) => byId(st.door, id)); return c.ids.length ? null : { status: 409, error: 'Nobody is waiting any more.' }; },
  },
  muteEveryone: { can: 'muteEveryone', who: 'op', args: none },
  // Lock the room, and who may share their screen: the owner\u2019s and an Operator\u2019s, never a Moderator\u2019s.
  lockRoom: { can: 'lock', who: 'op', args: onOff },
  setOnlyHostShares: { can: 'whoShares', who: 'op', args: onOff },
  removePerson: {
    can: 'remove', who: 'mod', args: (a) => { const personId = idv(a.personId); return personId ? { personId } : null; },
    check: (c, st, who) => {
      const p = byId(st.people, c.personId);
      if (!p || p.remove !== true) return { status: 409, error: 'They are not in the room any more.' };
      return p.role === 'operator' && !who.owner ? { status: 403, error: 'Only the host can remove an operator.' } : null;
    },
  },
  // One person's sound or camera, by what the Mac says can be done to them now (`sound`, `video` beside their name).
  personMedia: {
    can: 'personMedia', who: 'op',
    args: (a) => { const personId = idv(a.personId); return personId && Object.prototype.hasOwnProperty.call(PERSON_MEDIA, a.what) ? { personId, what: a.what } : null; },
    check: (c, st) => {
      const p = byId(st.people, c.personId), [field, value] = PERSON_MEDIA[c.what];
      if (!p) return { status: 409, error: 'They are not in the room any more.' };
      return p[field] === value ? null : { status: 409, error: CHANGED };
    },
  },
  shareStart: {
    can: 'shareStart', who: 'op', args: (a) => { const shareId = idv(a.shareId); return shareId ? { shareId } : null; },
    check: (c, st) => (st.share && st.share.id === c.shareId ? null : { status: 409, error: CHANGED }),
  },
  shareStop: { can: 'shareStop', who: 'op', args: none },
  setRoomLayout: {
    can: 'layout', who: 'op', args: (a) => { const layout = idv(a.layout); return layout ? { layout } : null; },
    check: (c, st) => (byId(st.layouts, c.layout) ? null : { status: 409, error: CHANGED }),
  },
  roomDisplay: {
    can: 'display', who: 'op', args: (a) => { const displayId = idv(a.displayId), choice = idv(a.choice); return displayId && choice ? { displayId, choice } : null; },
    check: (c, st) => { const d = byId(st.displays, c.displayId); return d && list(d.choices).includes(c.choice) ? null : { status: 409, error: CHANGED }; },
  },
  roomShare: pick('sharePick', 'shares', 'targetId'),
  roomCountdown: {
    can: 'countdown', who: 'op', args: (a) => (Number.isInteger(a.seconds) && a.seconds >= 0 && a.seconds <= 60 ? { seconds: a.seconds } : null),
    check: (c, st) => (st.countdown && list(st.countdown.choices).includes(c.seconds) ? null : { status: 409, error: CHANGED }),
  },
  roomMicPick: {
    // A microphone's own id, from the console's list (`microphones`); "" is "Same as the Mac".
    can: 'micPick', who: 'op', args: (a) => (typeof a.micId === 'string' && a.micId.length <= 200 ? { micId: a.micId } : null),
    check: (c, st) => (c.micId === '' || byId(st.microphones, c.micId) ? null : { status: 409, error: CHANGED }),
  },
  roomCameraPick: pick('cameraPick', 'roomCameras', 'cameraId'),
  roomSecondCamera: pick('secondCamera', 'secondCameras', 'cameraId', true),
  stopSecondCamera: {
    can: 'stopSecondCamera', who: 'op', args: none,
    check: (c, st) => (list(st.people).some((p) => p && p.stop === true) ? null : { status: 409, error: CHANGED }),
  },
  roomBackground: pick('background', 'background', 'background'),
  // A raised hand, by the person's row: looking after people, so a Moderator's too.
  lowerHand: {
    can: 'lowerHand', who: 'mod', args: (a) => { const personId = idv(a.personId); return personId ? { personId } : null; },
    check: (c, st) => { const p = byId(st.people, c.personId); return !p ? { status: 409, error: 'They are not in the room any more.' } : p.lowerHand === true ? null : { status: 409, error: CHANGED }; },
  },
  setAudienceReactions: { can: 'audienceReactions', who: 'op', args: onOff },
  setRecordingReactions: { can: 'recordingReactions', who: 'op', args: onOff },
  // Which reactions the audience screen and the recording draw: always the whole choice, never one change to it.
  setShownReactions: { can: 'shownReactions', who: 'op', args: shownReactions },
  setAudience: { can: 'audience', who: 'op', args: onOff },
  setAudiencePart: {
    can: 'audiencePart', who: 'op', args: (a) => { const part = idv(a.part), on = bool(a.on); return part && on !== null ? { part, on } : null; },
    check: (c, st) => (st.audience && byId(st.audience.parts, c.part) ? null : { status: 409, error: CHANGED }),
  },
  chatSend: { can: 'chat', who: 'mod', args: (a) => { const text = oneLine(a.text, MAX_CHAT_TEXT); return text ? { text } : null; } },
  // A line to a presenter's conversation, which the Moderators and Operators share with the host. The Mac passes it on with the sender's name.
  presenterChat: {
    can: 'presenterChat', who: 'mod', args: (a) => { const presenter = idv(a.presenter), text = oneLine(a.text, MAX_PRESENTER_TEXT); return presenter && text ? { presenter, text } : null; },
    check: (c, st) => (byId(st.presenters, c.presenter) ? null : { status: 409, error: 'Not sent. They have left.' }),
  },
  setQuestions: { can: 'questions', who: 'op', args: onOff },
  cancelCountdown: { can: 'cancelCountdown', who: 'op', args: none },
  roomMark: { can: 'mark', who: 'op', args: none },
  // The answer to the card that is up, by its own id: a card since changed or answered takes nothing.
  shareAnswer: {
    can: 'shareAsk', who: 'op',
    args: (a) => { const askId = idv(a.askId); return askId && SHARE_CHOICES.includes(a.choice) ? { askId, choice: a.choice } : null; },
    check: (c, st) => (st.ask && st.ask.id === c.askId && list(st.ask.buttons).some((b) => b && b.id === c.choice) ? null : { status: 409, error: CHANGED }),
  },
  shareAgain: again,
  shareAgainNotNow: again,
  closeRoom: {
    can: 'close', who: 'owner', args: (a) => { const token = idv(a.token); return token ? { token } : null; },
    check: (c, st) => (st.close && st.close.token === c.token ? null : { status: 409, error: CHANGED }),
  },
};
// The everyday actions that are switches: in a room, not a Moderator's (the service asks whether it is a room).
// `setJoinCard` is not one: a Moderator puts the join card on the audience screen too.
const ROOM_SWITCHES = ['setEveryoneSees'];
// state: the Mac's latest snapshot. who: {role, owner} as the service knows the sender. {ok, action} or {ok:false, status, error}.
function validateRoomAction(body, state, who) {
  const def = ROOM_ACTIONS[body.type];
  const no = (status, error) => ({ ok: false, status, error });
  const id = idv(body.id);
  if (!id) return no(400, 'bad id');
  if (def.who === 'owner' && !who.owner) return no(403, 'Only the host can do that.');
  if (def.who === 'op' && who.role === 'moderator') return no(403, NEEDS_OPERATOR);
  if (!list(state.can).includes(def.can)) return no(409, 'The Mac can\u2019t do that right now.');
  const { id: _i, rev: r, type, ...args } = body;
  const clean = def.args(args);
  if (clean === null) return no(400, 'bad arguments');
  const bad = def.check ? def.check(clean, state, who) : null;
  if (bad) return no(bad.status, bad.error);
  return { ok: true, action: { id, rev: Number.isInteger(r) && r >= 0 ? r : 0, type, ...clean } };
}
const isRoomAction = (type) => typeof type === 'string' && Object.prototype.hasOwnProperty.call(ROOM_ACTIONS, type);
// A room's chat as the service keeps it: the latest lines written to everyone, and nothing marked as private (the Mac never sends one; this is
// the second lock).
// A picture or video of an Everyone line, named by its id on this service.
function fileRef(f) {
  if (!f || typeof f !== 'object' || !/^[0-9a-f]{32}$/.test(f.id) || (f.kind !== 'picture' && f.kind !== 'video')) return null;
  const n = (v) => (typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : 0);
  return { id: f.id, kind: f.kind, name: String(f.name || '').slice(0, 80), bytes: n(f.bytes), w: n(f.w), h: n(f.h), s: n(f.s) };
}
function roomChat(lines) {
  return list(lines).filter((l) => l && typeof l === 'object' && !l.private && !l.privateWith && !l.to && typeof l.text === 'string').slice(-CHAT_KEEP)
    .map((l) => ({ id: String(l.id).slice(0, 64), name: String(l.name || '').slice(0, 80), text: l.text.slice(0, MAX_CHAT_TEXT), at: Number(l.at) || 0, mine: l.mine === true, ...(fileRef(l.file) ? { file: fileRef(l.file) } : {}) }));
}
// `end` is deliberately not here (owner, 2026-12-16: only the host ends the session). The retired slide camera actions are not either:
// the Mac refuses all of them, so accepting one would tell the page it worked.
const HOST_ONLY_END = 'Only the host can end the session.';
// Made by the server when an upload finishes; a co-host may not send it.
const SERVER_ACTIONS = ['addSlide'];

// Body of POST .../action: {id, rev, type, ...args}. Returns {ok, action:{id, rev, type, ...args}} or {ok:false, error}.
function validateAction(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'bad request' };
  const id = idv(body.id);
  if (!id) return { ok: false, error: 'bad id' };
  if (body.type === 'end') return { ok: false, error: HOST_ONLY_END };
  if (typeof body.type !== 'string' || !Object.prototype.hasOwnProperty.call(ACTIONS, body.type)) return { ok: false, error: 'unknown action' };
  const rev = Number.isInteger(body.rev) && body.rev >= 0 ? body.rev : 0;
  const args = {};
  for (const k of Object.keys(body)) if (!['id', 'rev', 'type'].includes(k)) args[k] = body[k];
  const clean = ACTIONS[body.type](args);
  if (clean === null) return { ok: false, error: 'bad arguments' };
  return { ok: true, action: { id, rev, type: body.type, ...clean } };
}

// POST /question {cid?, action, questionId?, text?, on?}: crew question moderation straight to the server (never through the Mac).
const Q_ID_ACTIONS = ['edit', 'reply', 'show', 'hide', 'answered', 'remove', 'reopen', 'restore', 'editing'];
const Q_ACTIONS = ['add', 'clear', 'everyoneSees', 'startFresh'].concat(Q_ID_ACTIONS);
const SLOT_NONE = 'none';
const Q_STATUS = { show: 'shown', hide: 'new', answered: 'answered', remove: 'hidden', reopen: 'new', restore: 'new' };
const Q_FROM = { hide: ['shown'], reopen: ['answered'], restore: ['hidden'] };   // what a status must be to change (others: nothing to do)
function validateQuestionCall(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return { ok: false, error: 'bad request' };
  if (typeof body.action !== 'string' || !Q_ACTIONS.includes(body.action)) return { ok: false, error: 'unknown action' };
  const call = { action: body.action };
  if (body.action === 'add') { call.cid = cidOf(body.cid); if (!call.cid) return { ok: false, error: 'bad cid' }; }
  else if (body.cid !== undefined) { call.cid = cidOf(body.cid); if (!call.cid) return { ok: false, error: 'bad cid' }; }
  if (Q_ID_ACTIONS.includes(body.action)) { call.questionId = typeof body.questionId === 'string' && /^[0-9]{6,24}$/.test(body.questionId) ? body.questionId : null; if (!call.questionId) return { ok: false, error: 'bad question' }; }
  if (['add', 'edit', 'reply'].includes(body.action)) { if (typeof body.text !== 'string' || body.text.length > 2000) return { ok: false, error: 'bad request' }; call.text = body.text; }
  // Who asked, when the helper typed one (rules.js cleans and limits it, as the audience's). Older pages send none.
  if (body.action === 'add' && body.name !== undefined && body.name !== null) { if (typeof body.name !== 'string' || body.name.length > 200) return { ok: false, error: 'bad request' }; call.name = body.name; }
  if (body.action === 'everyoneSees') { if (typeof body.on !== 'boolean') return { ok: false, error: 'bad request' }; call.on = body.on; }
  if (body.action === 'editing') { if (typeof body.on !== 'boolean') return { ok: false, error: 'bad request' }; call.on = body.on; }
  // Two people at once: what the page saw on screen (show/hide), the words it edited from (edit), and "do it anyway".
  if ('expect' in body && (body.action === 'show' || body.action === 'hide')) {
    const e = body.expect === null || body.expect === SLOT_NONE ? SLOT_NONE : (typeof body.expect === 'string' && /^[0-9]{6,24}$/.test(body.expect) ? body.expect : undefined);
    if (e === undefined) return { ok: false, error: 'bad request' };
    call.expect = e;
  }
  if (body.force === true) call.force = true;
  if (body.action === 'edit' && typeof body.base === 'string' && body.base.length <= 2000) call.base = body.base;
  return { ok: true, call };
}
const cleanQuestionText = (t) => String(t).replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim();
const questionCap = (action) => (action === 'startFresh' ? 'startFresh' : 'questions');

// ---- Two people at once (stage-cohost.md, "Two people at once"). Pure: the caller passes the clock.
// The one on-screen question slot is compare-and-set. `expect` is the id the person saw on screen (or SLOT_NONE); `shownIds` is what is on
// screen now. Showing what is already on screen is the same effect, never a conflict. Returns null (go ahead) or {currentId}.
function slotConflict({ expect, force, shownIds, targetId }) {
  if (force === true || expect === undefined) return null;
  if (targetId != null && shownIds.length === 1 && shownIds[0] === targetId) return null;
  const saw = expect === SLOT_NONE ? [] : [expect];
  if (saw.length === shownIds.length && saw.every((id) => shownIds.includes(id))) return null;
  return { currentId: shownIds.length ? shownIds[0] : null };
}
// Editing a question: the page sends the words it started from. Different now (and not forced) = a conflict with the current words.
const normText = (t) => String(t == null ? '' : t).replace(/\s+/g, ' ').trim();
function editConflict({ base, force, current }) {
  if (force === true || base === undefined) return null;
  return normText(base) === normText(current) ? null : { current: normText(current) };
}
// A note's version is its `editedAt` (null until the first edit or delete; a reaction does not change it).
function noteConflict({ base, force, prev }) {
  if (force === true || base === undefined) return null;
  const have = prev.editedAt == null ? null : prev.editedAt;
  return (base === null ? null : base) === have ? null : { current: prev };
}
// Presence: who has a question's edit box open. map: {questionId: {personId: {name, at}}}. A heartbeat every few seconds keeps it; 20 s without one and it is gone.
const PRESENCE_TTL_MS = 20 * 1000;
function presenceSet(map, questionId, person, on, now) {
  const m = map[questionId] || (map[questionId] = {});
  if (on) m[person.id] = { name: person.name, at: now }; else delete m[person.id];
  if (!Object.keys(m).length) delete map[questionId];
  return map;
}
function presenceActive(map, questionId, now) {
  const m = map[questionId] || {};
  return Object.keys(m).filter((id) => now - m[id].at < PRESENCE_TTL_MS).map((id) => ({ id, name: m[id].name })).sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
}
// Drops what expired; returns the question ids whose list changed.
function presenceSweep(map, now) {
  const changed = [];
  for (const q of Object.keys(map)) {
    const before = Object.keys(map[q]).length;
    for (const id of Object.keys(map[q])) if (now - map[q][id].at >= PRESENCE_TTL_MS) delete map[q][id];
    if (Object.keys(map[q]).length !== before) changed.push(q);
    if (!Object.keys(map[q]).length) delete map[q];
  }
  return changed;
}
const presenceAll = (map, now) => Object.keys(map).map((q) => ({ questionId: q, editors: presenceActive(map, q, now) })).filter((x) => x.editors.length);
// Who did it, kept for the on-screen question and the join card, and the last few things anyone did.
const HOST_WHO = { id: 'host', name: 'Host', role: 'host' };
const SLOT_GUARD_MS = 6000;       // a crew change not yet in the Mac's snapshot is not mistaken for the host's own change
const ACTIVITY_KEEP = 20, ACTIVITY_SHOWN = 5;
// What the Mac's snapshot says is on screen / on, against what the server last attributed. Same = no change; different within the guard = a crew
// change still travelling; otherwise the host (or something on the Mac) changed it.
function reconcileSlot(slot, seen, now, who = HOST_WHO) {
  if (slot.value === seen) return slot;
  if (slot.at && now - slot.at < SLOT_GUARD_MS) return slot;
  return { value: seen, by: who, at: now, fromMac: true };
}
function activityPush(list, entry) { list.push(entry); while (list.length > ACTIVITY_KEEP) list.shift(); return list; }
const activityRecent = (list) => list.slice(-ACTIVITY_SHOWN);
const ACTIVITY_TEXT = { 'question.show': 'showed a question', 'question.hide': 'hid the question', 'question.clear': 'cleared the question', 'joinCard.on': 'showed the join card', 'joinCard.off': 'hid the join card' };
const activityText = (kind) => ACTIVITY_TEXT[kind] || null;
const slotView = (slot) => ({ value: slot.value == null ? null : slot.value, by: slot.by ? { id: slot.by.id, name: slot.by.name, role: slot.by.role } : null, at: slot.at || 0 });

// ---- Roles (docs/specs/stage-cohost.md C10). The host is "host"; everyone admitted is "operator" or "moderator".
const ROLES = ['operator', 'moderator'];
const DEFAULT_ROLE = 'moderator';
const SEATS_FULL_NOTICE = 'Operator seats are full. You joined as a moderator.';   // crew-invites.md I21
const NEEDS_OPERATOR = 'That needs an operator.';
const NEEDS_SIGNIN = 'Sign in to run the show.';   // an operator whose crew session is not bound to a signed-in user (accounts.md A1)
const SIGNIN_CODE = 'signin_required';
const OPERATORS_SEE_PICTURE = 'Only operators see the live picture.';   // moderators never get the preview, thumbnails or levels
// Capabilities. Most name an /action type's gate (ACTION_CAP below); `questionShow`, `audience`, `rename` and `addPresenter` gate buttons on the
// crew page only (no server action behind them), listed here so the page's table (site/cohost/rules.js) and this one are the same list:
// test/cohost-page.test.js loads both and compares them per role. A moderator never has `preview` or `levels` (the live picture is operators only).
const MOD_CAPS = ['questions', 'questionShow', 'notes', 'messages', 'audience', 'joinCard'];   // a moderator shows questions and the join card too (stage-cohost.md C10, Two people at once)
const OP_CAPS = MOD_CAPS.concat(['rename', 'preview', 'record', 'layout', 'screen', 'slides', 'presenter', 'addPresenter', 'projector', 'clip', 'cameras', 'sound', 'startFresh', 'levels', 'fullPreview']);
const CAPS = { host: OP_CAPS, operator: OP_CAPS, moderator: MOD_CAPS };
const can = (role, cap) => (CAPS[role] || []).includes(cap);
// The capability each /action type needs (every type in ACTIONS has one: tested). `addSlide` is the server's own upload action.
const ACTION_CAP = {
  record: 'record', togglePause: 'record', setPaused: 'record', stopRecording: 'record', keepRecording: 'record',
  pickLayout: 'layout',
  toggleCamera: 'cameras', setCamera: 'cameras', pickMic: 'sound', setMacSound: 'sound',
  usePresentation: 'screen', goToSlide: 'screen', pickSlide: 'slides', removeSlide: 'slides', addSlide: 'slides',
  stopPresenting: 'presenter', removePresenter: 'presenter', allowKnock: 'presenter', declineKnock: 'presenter',
  setJoinCard: 'joinCard', toggleProjector: 'projector', setProjector: 'projector', clip: 'clip', startFresh: 'startFresh',
  clearQuestion: 'questions', question: 'questions', setEveryoneSees: 'questions', replyQuestion: 'questions', editQuestion: 'questions', addQuestion: 'questions',
  note: 'notes',
};
const actionAllowed = (role, type) => !!ACTION_CAP[type] && can(role, ACTION_CAP[type]);
const isRole = (r) => ROLES.includes(r);
// null when one more person can take `role` given the people already in (`except` is the one whose role is changing), else the words.
function seatFree(list, role, exceptId = null) {
  // L11: the session owner's console from the web is not an invited seat; the 2-operator cap counts invited operators only.
  const others = list.filter((c) => c.id !== exceptId && c.role === role && c.owner !== true);
  if (role === 'operator') return others.length < MAX_OPERATORS ? null : 'Two operators are already in.';
  return others.length < MAX_MODERATORS ? null : 'This session is full.';
}

// ---- Crew records (docs/specs/crew-catalyst-sync.md K2): notes and private messages
const MAX_MESSAGE = 1000;
const MAX_NOTES_PER_SESSION = 600;
const MAX_MESSAGES_PER_SESSION = 2000;
const RECORD_WRITES_PER_MINUTE = 60;
const RECORDS_PER_CALL = 500;
const MAC_ONLINE_MS = 8000;            // K5.1: the Mac is online while its host stream is open or it called within this long
const cleanBody = (v, max) => {
  if (typeof v !== 'string') return null;
  const t = v.replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f\u2028\u2029]+/g, '').trim();
  return t.length >= 1 && t.length <= max ? t : null;
};
const cidOf = (v) => (typeof v === 'string' && ID_RE.test(v) ? v : null);
const tooLong = (v, max) => typeof v === 'string' && v.trim().length > max;
// POST /note {cid, text}
function validateNoteCreate(body) {
  if (!body || typeof body !== 'object') return { ok: false, error: 'bad request' };
  const cid = cidOf(body.cid);
  if (!cid) return { ok: false, error: 'bad cid' };
  const text = cleanBody(body.text, MAX_NOTE);
  if (!text) return { ok: false, error: tooLong(body.text, MAX_NOTE) ? 'A note is at most 2000 characters.' : 'Type the note first.' };
  return { ok: true, cid, text };
}
// POST /note/<id> {cid, text} (edit), {cid, deleted: true|false} or {cid, end: true|false} (a section: the note ends now)
function validateNoteChange(body) {
  if (!body || typeof body !== 'object') return { ok: false, error: 'bad request' };
  const cid = cidOf(body.cid);
  if (!cid) return { ok: false, error: 'bad cid' };
  if (typeof body.deleted === 'boolean') return { ok: true, cid, deleted: body.deleted };
  // {end: true} makes the note a section that ends now (the take's clock); {end: false} takes the end back. Not an edit of the words.
  if (typeof body.end === 'boolean') return { ok: true, cid, end: body.end };
  const text = cleanBody(body.text, MAX_NOTE);
  if (!text) return { ok: false, error: tooLong(body.text, MAX_NOTE) ? 'A note is at most 2000 characters.' : 'Type the note first.' };
  const v = { ok: true, cid, text };
  // The version the writer edited from (the note's `editedAt`, null when never edited) and "use mine anyway".
  if ('base' in body && (body.base === null || Number.isFinite(body.base))) v.base = body.base;
  if (body.force === true) v.force = true;
  return v;
}
// A reaction on a note: a fixed set (shown as thumbs up, check mark, eyes, exclamation mark).
const REACTIONS = ['+1', 'done', 'on-it', 'important'];
const isReaction = (r) => typeof r === 'string' && REACTIONS.includes(r);
// POST /note/<id>/react {cid, reaction, on: true|false}
function validateReaction(body) {
  if (!body || typeof body !== 'object') return { ok: false, error: 'bad request' };
  const cid = cidOf(body.cid);
  if (!cid) return { ok: false, error: 'bad cid' };
  if (!isReaction(body.reaction)) return { ok: false, error: 'bad reaction' };
  if (typeof body.on !== 'boolean') return { ok: false, error: 'bad request' };
  return { ok: true, cid, reaction: body.reaction, on: body.on };
}
// POST /message {cid, to, text}; `to` is a crew id or "host"
function validateMessage(body) {
  if (!body || typeof body !== 'object') return { ok: false, error: 'bad request' };
  const cid = cidOf(body.cid);
  if (!cid) return { ok: false, error: 'bad cid' };
  const to = cidOf(body.to);
  if (!to) return { ok: false, error: 'bad recipient' };
  const text = cleanBody(body.text, MAX_MESSAGE);
  if (!text) return { ok: false, error: tooLong(body.text, MAX_MESSAGE) ? 'A message is at most 1000 characters.' : 'Type the message first.' };
  // The host's line also went by the call's private chat: their page says so and does not alert (kept only for the host's).
  return { ok: true, cid, to, text, ...(body.inZoom === true ? { inZoom: true } : {}) };
}
// The line a picture or video leaves (chat-files.js): the words may be empty.
function validateFileMessage(body) {
  const cid = cidOf(body.cid), to = cidOf(body.to);
  if (!cid || !to) return { ok: false, error: 'bad request' };
  if (tooLong(body.text, MAX_MESSAGE)) return { ok: false, error: 'A message is at most 1000 characters.' };
  return { ok: true, cid, to, text: cleanBody(body.text, MAX_MESSAGE) || '', ...(body.inZoom === true ? { inZoom: true } : {}) };
}
// The host is the Mac, or the owner's own seat on the web (`owner`).
const canChangeNote = (note, actor) => !!note && !!actor && (actor.role === 'host' || actor.owner === true || note.by.id === actor.id);
// Notes are for everyone in the crew; a message only for the two people it is between. The host (the Mac) sees everything.
function visibleTo(rec, personId, isHost) {
  if (isHost || rec.kind === 'note') return true;
  return rec.from.id === personId || rec.to === personId;
}
// Seconds into the take at `now` (server clock), from the latest snapshot received at `stateAt`; null when not recording.
function takeSeconds(state, stateAt, now) {
  if (!state || typeof state !== 'object' || state.recording === false) return null;
  const started = state.takeStartedAt;
  if (typeof started !== 'number' || !Number.isFinite(started)) return null;
  const macNow = typeof state.macNow === 'number' ? state.macNow : null;
  const ref = typeof state.pausedAt === 'number' ? state.pausedAt : (macNow === null ? null : macNow + Math.max(0, now - stateAt));
  if (ref === null) return null;
  const paused = typeof state.pausedTotalMs === 'number' ? state.pausedTotalMs : 0;
  return Math.max(0, Math.floor((ref - started - paused) / 1000));
}
function parseDoneSeq(body) {
  // A cursor is a decimal string (a ROWID is past 2^53); a small whole number is taken too. Returns the digit string, or null.
  const n = body && body.seq;
  if (Number.isSafeInteger(n) && n >= 0) return String(n);
  if (typeof n === 'string' && /^[0-9]{1,20}$/.test(n)) return n.replace(/^0+(?=[0-9])/, '');
  return null;
}

function cleanName(name) {
  if (typeof name !== 'string') return '';
  return name.replace(/[\u0000-\u001f\u007f\u2028\u2029]+/g, ' ').replace(/\s+/g, ' ').trim().slice(0, MAX_NAME).trim();
}
function deviceKind(ua) { return /iPhone|Android.*Mobile|Mobile/.test(typeof ua === 'string' ? ua : '') ? 'phone' : 'desktop'; }
const label = (name, kind) => name + ' \u00B7 ' + kind;

// The state snapshot: {rev: integer >= 1, state: object}.
function validateState(body) {
  if (!body || typeof body !== 'object') return { ok: false, error: 'bad request' };
  if (!Number.isInteger(body.rev) || body.rev < 1) return { ok: false, error: 'bad rev' };
  if (!body.state || typeof body.state !== 'object' || Array.isArray(body.state)) return { ok: false, error: 'bad state' };
  return { ok: true, rev: body.rev, state: body.state };
}
function validateLevels(body) {
  const l = body && body.levels;
  if (!l || typeof l !== 'object' || Array.isArray(l)) return null;
  const out = {};
  for (const k of Object.keys(l).slice(0, 8)) {
    const v = l[k];
    if (typeof v !== 'number' || !Number.isFinite(v)) return null;
    out[k.slice(0, 32)] = Math.max(0, Math.min(1, v));
  }
  return out;
}

const isJpeg = (b) => Buffer.isBuffer(b) && b.length > 4 && b[0] === 0xff && b[1] === 0xd8 && b[2] === 0xff;

// Upload start: {name, size, type}. type is the mime the browser says; sniff() checks the bytes at the end.
const MIME_OK = ['image/jpeg', 'image/png', 'image/gif', 'image/webp', 'image/heic', 'image/heif', 'application/pdf'];
function validateUploadStart(body) {
  if (!body || typeof body !== 'object') return { ok: false, status: 400, error: 'bad request' };
  const size = body.size;
  if (!Number.isInteger(size) || size < 1) return { ok: false, status: 400, error: 'bad size' };
  if (size > MAX_UPLOAD_BYTES) return { ok: false, status: 413, error: 'That file is bigger than 25 MB.' };
  const type = typeof body.type === 'string' ? body.type.toLowerCase() : '';
  if (!MIME_OK.includes(type)) return { ok: false, status: 415, error: 'Use an image or a PDF.' };
  const name = cleanName(typeof body.name === 'string' ? body.name.replace(/[\\/]/g, '_') : '') || 'slide';
  return { ok: true, name, size, type, chunks: Math.ceil(size / CHUNK_BYTES) };
}
function chunkLength(size, n) { const full = Math.floor(size / CHUNK_BYTES); return n < full ? CHUNK_BYTES : size - full * CHUNK_BYTES; }
// What the bytes really are, or null.
function sniff(b) {
  if (!Buffer.isBuffer(b) || b.length < 12) return null;
  if (isJpeg(b)) return 'image/jpeg';
  if (b.slice(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) return 'image/png';
  if (b.slice(0, 4).toString('latin1') === 'GIF8') return 'image/gif';
  if (b.slice(0, 4).toString('latin1') === 'RIFF' && b.slice(8, 12).toString('latin1') === 'WEBP') return 'image/webp';
  if (b.slice(4, 8).toString('latin1') === 'ftyp' && /^(heic|heix|hevc|mif1|msf1|heim|heis)/.test(b.slice(8, 12).toString('latin1'))) return 'image/heic';
  if (b.slice(0, 5).toString('latin1') === '%PDF-') return 'application/pdf';
  return null;
}
const sameFamily = (declared, real) => declared === real || (/^image\/hei[cf]$/.test(declared) && real === 'image/heic');

// A sliding window of ms timestamps; records and returns true when under the limit.
function rateOk(arr, now, limit, windowMs = 60 * 1000) {
  while (arr.length && now - arr[0] >= windowMs) arr.shift();
  if (arr.length >= limit) return false;
  arr.push(now);
  return true;
}

function frame(event, data, id) {
  return (id != null ? 'id: ' + id + '\n' : '') + 'event: ' + event + '\ndata: ' + JSON.stringify(data) + '\n\n';
}
function parseAfter(query, headers, cap = 1e12) {
  const raw = (query && query.after) != null ? query.after : headers && headers['last-event-id'];
  const n = parseInt(raw, 10);
  // Action and ack numbers are small counters; a ledger cursor (a ROWID, 1e15 and up) is never one of them: a Last-Event-ID that came from a
  // record frame must not skip actions. `cap` is raised when the mailbox is shared (mail-store seqs are time-based, about 1.8e15).
  return Number.isSafeInteger(n) && n > 0 && n < cap ? n : 0;
}

module.exports = {
  ROOM_ACTIONS, ROOM_SWITCHES, validateRoomAction, isRoomAction, roomChat, MAX_CHAT_TEXT, CHAT_KEEP,
  MAX_COHOSTS, MAX_OPERATORS, MAX_MODERATORS, ROLES, DEFAULT_ROLE, SEATS_FULL_NOTICE, NEEDS_OPERATOR, NEEDS_SIGNIN, SIGNIN_CODE, OPERATORS_SEE_PICTURE, CAPS, ACTION_CAP, can, actionAllowed, isRole, seatFree,
  MAX_MESSAGE, MAX_NOTES_PER_SESSION, MAX_MESSAGES_PER_SESSION, RECORD_WRITES_PER_MINUTE, RECORDS_PER_CALL, MAC_ONLINE_MS,
  SLOT_NONE, slotConflict, editConflict, noteConflict, PRESENCE_TTL_MS, presenceSet, presenceActive, presenceSweep, presenceAll, HOST_WHO, SLOT_GUARD_MS, ACTIVITY_KEEP, ACTIVITY_SHOWN, reconcileSlot, activityPush, activityRecent, activityText, slotView,
  Q_ACTIONS, Q_STATUS, Q_FROM, validateQuestionCall, questionCap, cleanQuestionText, REACTIONS, isReaction, validateReaction, validateNoteCreate, validateNoteChange, validateMessage, validateFileMessage, canChangeNote, visibleTo, takeSeconds, parseDoneSeq,
  MAX_PENDING_KNOCKS, KNOCK_TTL_MS, KNOCK_KEEP_MS, MAX_NAME, MAX_STATE_JSON, MAX_PREVIEW_BYTES, MAX_THUMB_BYTES, MAX_THUMBS,
  CHUNK_BYTES, MAX_UPLOAD_BYTES, UPLOAD_OPEN_TTL_MS, UPLOAD_READY_TTL_MS, MAX_NOTE, RATE, MAX_STREAMS_PER_COHOST,
  MAX_HOST_STREAMS, MAX_STREAMS_TOTAL, MAX_STREAMS_PER_IP, MAX_ROOMS, ACK_KEEP, ACTION_STALE_MS, ACTION_TYPES, SERVER_ACTIONS,
  THUMB_KEY_RE, ID_RE, validateAction, cleanName, deviceKind, label, validateState, validateLevels, isJpeg,
  validateUploadStart, chunkLength, sniff, sameFamily, rateOk, frame, parseAfter,
};
