'use strict';
// The ask page's pure parts (docs/specs: live-truth). No DOM, no network. Browser: window.AskRules. Node: require().
(function (root) {
  var Rules = {};
  Rules.STALE_MS = 12000;   // the server pings every 5 s: 12 s of silence means the stream is dead
  Rules.ENDED = 'This session has ended.';
  Rules.CODE_ENDED = 'That code has ended.';   // a room's code, typed or kept after it ended
  // The page's fixed words. `room`: a Greenroom Rooms room (the service's `anytime`), which says room and host.
  Rules.words = function (room) {
    return room ? {
      ended: 'This room has closed.', waiting: 'Waiting for the room to open', waitingLine: 'You can ask questions here as soon as it does.',
      placeholder: 'Type your question for the host', first: 'Be the first to ask. Type your question for the host', thanks: 'Thank you. The host can see it.', inviteLabel: 'Invite someone: show the code and QR code for this room', qrLabel: 'QR code for this room',
      mine: 'The host sees your question straight away.',
    } : {
      ended: Rules.ENDED, waiting: 'Waiting for the session to start', waitingLine: 'You can ask questions here as soon as it begins.',
      placeholder: 'Ask a question\u2026', thanks: 'Thank you. The speaker can see it.', inviteLabel: "Invite someone: show this session's code and QR code", qrLabel: 'QR code for this session',
    };
  };
  Rules.WORDS = {
    before: { title: 'Questions are closed for now', line: 'Questions open when the recording starts.' },
    between: { title: 'Questions are closed for now', line: 'Questions open again when recording restarts.' },
    lost: { title: 'Questions are paused', line: 'The host\u2019s Mac stopped responding. Questions open again when it comes back.' },
  };
  // room: {host, ended, recording, takes, ...} or null (an older server says nothing: stay open).
  // -> {kind: 'open'|'before'|'between'|'lost'|'ended', closed: bool, title, line}
  Rules.gate = function (room) {
    if (!room || typeof room !== 'object') return { kind: 'open', closed: false, title: '', line: '' };
    if (room.hostUpdateRequired === true) return { kind: 'update', closed: true, title: 'Session unavailable', line: "The host's Greenroom app needs updating before this session can run." };
    if (room.ended === true) return { kind: 'ended', closed: true, title: Rules.ENDED, line: '' };
    var kind = 'open';
    if (room.host === 'lost') kind = 'lost';
    else if (room.recording === 'off') kind = room.takes > 0 ? 'between' : 'before';
    if (kind === 'open') return { kind: 'open', closed: false, title: '', line: '' };
    return { kind: kind, closed: true, title: Rules.WORDS[kind].title, line: Rules.WORDS[kind].line };
  };
  // What shuts the question box, and in such a room the reactions with it. A room that takes questions any time (`anytime`, from the service) is not shut by the recording:
  // only by its Questions being off. asks: {anytime, off}.
  Rules.OFF = 'Questions are off.';
  Rules.OFF_LINE = 'This page opens up when the host turns them on.';
  Rules.questionGate = function (room, asks) {
    var g = Rules.gate(room);
    if (!asks || !asks.anytime || g.kind === 'ended' || g.kind === 'update') return g;
    if (asks.off) return { kind: 'off', closed: true, title: Rules.OFF, line: Rules.OFF_LINE };
    // Rooms: the box stays open (the question is kept), and the page says the host is not there.
    if (g.kind === 'lost') return { kind: 'lost', closed: false, title: 'Waiting for the host', line: 'Their Mac lost its connection. They see your question when it is back.' };
    return { kind: 'open', closed: false, title: '', line: '' };
  };
  // Reactions: whenever a question can be asked in an `anytime` room; only while recording everywhere else.
  Rules.reactionGate = function (room, asks) { return asks && asks.anytime ? Rules.questionGate(room, asks) : Rules.gate(room); };
  // The room a 409 {error:"not_recording", phase} stands for (the page switches to those words and keeps the typed text).
  Rules.roomFromRefusal = function (body) {
    if (!body || body.error !== 'not_recording') return null;
    if (body.phase === 'lost') return { host: 'lost', ended: false, recording: 'off', takes: 1 };
    if (body.phase === 'between') return { host: 'live', ended: false, recording: 'off', takes: 1 };
    return { host: 'live', ended: false, recording: 'off', takes: 0 };
  };
  // Recording time in ms, standing still while paused. `room.now` is the server's clock when it was sent, `receivedAt` the page's own then.
  Rules.clockMs = function (room, localNow, receivedAt) {
    if (!room || room.recording === 'off' || typeof room.startedAt !== 'number') return null;
    var est = typeof room.now === 'number' ? localNow + (room.now - receivedAt) : localNow;
    var ref = room.recording === 'paused' && typeof room.pausedAt === 'number' ? room.pausedAt : est;
    return Math.max(0, ref - room.startedAt - (room.pausedTotalMs || 0));
  };
  // A Rooms page on a phone with no questions: the ask card fills the screen (day 30). Never resized under somebody writing.
  // s: {big (now), phone, open (the box can be used), listed (a list has been read), count, writing}. -> big or not.
  Rules.askCard = function (s) {
    if (!s.phone || !s.open) return false;
    if (!s.listed) return !!s.big;
    var want = s.count === 0;
    return want !== !!s.big && s.writing ? !!s.big : want;
  };
  // The big card's height limit, by the page's width: a tablet does not get a giant box; a phone's always reaches the row.
  Rules.bigCap = function (width) { return width >= 600 ? 560 : Infinity; };
  // Is the on-screen keyboard up? Told by the height seen, against the tallest seen at this width (Android shrinks the page
  // itself, an iPhone only what is seen). Turning the phone forgets it. It starts only under somebody typing, so a window
  // made shorter is not a keyboard, and ends only when the height is really back.
  // was: the last answer or null. m: {inner, seen (visual height x pinch scale), width, typing}. -> {width, tall, up}
  Rules.keyboard = function (was, m) {
    var same = !!was && was.width === m.width;
    var tall = Math.max(same ? was.tall : 0, m.inner, m.seen), gone = tall - m.seen;
    return { width: m.width, tall: tall, up: same && was.up ? gone > 80 : gone > 120 && !!m.typing };
  };
  Rules.DEMOS = {
    open: { host: 'live', ended: false, recording: 'on', takeNo: 1, takes: 1 },
    before: { host: 'live', ended: false, recording: 'off', takeNo: null, takes: 0 },
    between: { host: 'live', ended: false, recording: 'off', takeNo: null, takes: 1 },
    lost: { host: 'lost', ended: false, recording: 'on', takeNo: 1, takes: 1 },
    ended: { host: 'live', ended: true, recording: 'off', takeNo: null, takes: 1 },
  };
  if (typeof module !== 'undefined' && module.exports) module.exports = Rules; else root.AskRules = Rules;
})(typeof window !== 'undefined' ? window : this);
