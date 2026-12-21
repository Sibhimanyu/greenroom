'use strict';
// The ask page's pure parts (docs/specs: live-truth). No DOM, no network. Browser: window.AskRules. Node: require().
(function (root) {
  var Rules = {};
  Rules.STALE_MS = 12000;   // the server pings every 5 s: 12 s of silence means the stream is dead
  Rules.ENDED = 'This session has ended.';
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
  Rules.DEMOS = {
    open: { host: 'live', ended: false, recording: 'on', takeNo: 1, takes: 1 },
    before: { host: 'live', ended: false, recording: 'off', takeNo: null, takes: 0 },
    between: { host: 'live', ended: false, recording: 'off', takeNo: null, takes: 1 },
    lost: { host: 'lost', ended: false, recording: 'on', takeNo: 1, takes: 1 },
    ended: { host: 'live', ended: true, recording: 'off', takeNo: null, takes: 1 },
  };
  if (typeof module !== 'undefined' && module.exports) module.exports = Rules; else root.AskRules = Rules;
})(typeof window !== 'undefined' ? window : this);
