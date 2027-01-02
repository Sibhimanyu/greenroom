'use strict';
// The pure rules of a live session (CR11 to CR17, CR21, CR25 to CR27, CR30; ../API-live.md). A session is its log: apply() reads one event into
// the state, and every server reading the same log gets the same state. Whether something MAY happen is decided before the event is written
// (live.js), against the state the log gives at that moment; apply() does not judge again. No store, no clock of its own.
const MINUTE = 60000;
const CONTROL_IDLE = 2 * MINUTE;   // CR12: control is free after this long unused
const ASK_LIFE = 2 * MINUTE;       // an unanswered "may I have control"
const TALK_LEASE = 10000;          // hold to talk lapses unless repeated
const AWAY_MS = 40000;             // not seen for this long: not connected
const LAPTOP_AWAY_MS = 30000;      // a laptop of a web session, which asks every second: sooner
const ORDER_MS = 60000;            // an order to record the laptop has not confirmed in this long is withdrawn, so it never starts by surprise
const UNANSWERED_MS = 20000;       // and after this long, cancelling it does not wait for the laptop
const IDLE_END = 30 * MINUTE;      // CR14: nobody connected
const SILENT_MS = 30 * MINUTE;     // a laptop not heard from this long no longer holds a session open with its recording
const NIGHT_HOUR = 3;

const MAX_LAPTOPS = 10;
const MAX_CREW = 12;               // besides the starter
const MAX_SECTIONS = 100;          // in one recording of one laptop (CR38, LW9; the same numbers as lab-rules.js reads)
const SECTION_NAME_MAX = 200;
const SECTIONS_EVER = 999;         // numbers are not used again, and lab-rules.js keeps 1 to 999
const DOUBLE_MS = 2000;            // two presses this close are one section
const MAX_AGO = 10000;             // how far back a page may date a press that was slow to arrive
const SITE_MAX = 500;
const LABEL_MAX = 40;
const TEXT_MAX = 1000;
const MAX_KNOCKS = 10;
const KNOCKS_EACH = 3;
const MAX_MESSAGES = 3000;
const PROBLEMS = ['disk', 'camera', 'mic', 'screen', 'permission', 'other'];
const ROLES = ['operator', 'moderator'];

const tester = (n) => 'Tester ' + n;
const REC_OFF = () => ({ state: 'off', take: 0, at: 0, since: 0, problem: '' });
const recording = (l) => l.rec.state !== 'off';

const empty = () => ({
  n: 0, at: 0, changedAt: 0, started: 0, ended: 0, reason: '', place: '', lab: '', name: '', site: '', starter: null, host: '', hostAt: 0, nightAt: 0,
  mac: null, macOn: false, names: new Map(), crew: new Map(), knocks: new Map(), laptops: new Map(), left: [], takes: [], takeN: 0, testers: 0, messages: [], private: [], talks: [], filed: new Map(),
});

// ---- sections (LW9). A section belongs to one laptop's one recording; `at` is when it was pressed, by the server's clock.
const takeOf = (s, laptop, take) => s.takes.find((t) => t.take === take && t.laptop === laptop) || null;
const sectionName = (m) => m.name || 'Section ' + m.n;
const inOrder = (a, b) => a.at - b.at || a.id - b.id;
// One recording's sections as LW8 stores them: [{name, n, from, to}], seconds from the recording's start, in order, not overlapping. Each runs
// until the next, the last until `end`; what is before the first belongs to none, and one with no time at all is left out.
function sectionTasks(sections, start, end) {
  if (!(start > 0) || !(end > start)) return [];
  const sec = (at) => Math.round(Math.min(Math.max(0, at - start), end - start)) / 1000;
  const list = [...(sections || [])].sort(inOrder);
  return list.map((m, i) => ({ name: sectionName(m), n: m.n, from: sec(m.at), to: sec(i + 1 < list.length ? list[i + 1].at : end) })).filter((t) => t.to > t.from);
}

const TAGS = { confused: 'Confused', bug: 'Bug', quote: 'Quote', delight: 'Delight' };

// ---- a recording's notes (CR17): the crew's notes on that laptop while that recording ran, not chat. `ms` is counted from the recording's start,
// as a section's time is; `author` is the name shown in the session, never the address.
function takeNotes(s, take, seconds) {
  const length = Math.max(0, (take.ended || take.started + (Number(seconds) || 0) * 1000) - take.started);
  return s.messages.filter((m) => m.kind === 'note' && m.laptop === take.laptop && m.take === take.take)
    .map((m) => ({ n: m.n, at: m.at, ms: Math.min(Math.max(0, m.at - take.started), length), text: m.bare ? '' : m.text, ...(m.tag ? { tag: m.tag, tagName: TAGS[m.tag] } : {}), author: m.name || '', laptop: m.laptopName || '', tester: m.tester || '' }));
}

// ---- CR42: chat goes with the recording too, and the words then leave the log.
const WORDS_WAIT = 24 * 60 * MINUTE;   // chat outside every recording is kept this long after the end
const endOf = (take, seconds) => take.ended || take.started + (Number(seconds) || 0) * 1000;
const during = (take, at) => take.started > 0 && at >= take.started && at <= endOf(take, Infinity);
// A recording's chat: what was written while it ran, whichever laptop it was written about. The same fields as a note's.
function takeChat(s, take, seconds) {
  const end = endOf(take, seconds);
  return s.messages.filter((m) => m.kind === 'chat' && m.at >= take.started && m.at <= end)
    .map((m) => ({ n: m.n, at: m.at, ms: m.at - take.started, text: m.text, author: m.name || '' }));
}
// The recordings a message is part of. One deleted before it was uploaded is none: nothing will ever hold its words.
function recordingsOf(s, m) {
  const takes = m.kind === 'note' ? [takeOf(s, m.laptop, m.take)].filter((t) => t && t.started > 0) : s.takes.filter((t) => during(t, m.at));
  return takes.filter((t) => !t.gone || s.filed.has(t.laptop + ':' + t.take));
}
// The numbers of the messages whose words may go now: never one whose file was not made from it and checked.
function removable(s, now) {
  if (!s.ended) return [];
  return s.messages.filter((m) => {
    const takes = recordingsOf(s, m);
    // In the file of each: there when it was made, and for chat no later than the time it was taken up to.
    if (takes.length) return takes.every((t) => { const f = s.filed.get(t.laptop + ':' + t.take); return !!f && m.n <= f.upto && (m.kind === 'note' || m.at <= f.till); });
    return m.kind === 'chat' && now - s.ended >= WORDS_WAIT;   // a note outside every recording is kept
  }).map((m) => m.n);
}
// Is anything left that could go later?
const wordsLeft = (s) => s.private.length > 0 || s.messages.some((m) => m.kind === 'chat' || recordingsOf(s, m).length > 0);

// ---- the things that lapse with time, asked of the state as it is at `now`
const controlOf = (l, now) => (l.control && now - l.control.at < CONTROL_IDLE ? l.control : null);
const askOf = (l, now) => (l.ask && now - l.ask.at < ASK_LIFE && controlOf(l, now) ? l.ask : null);
const talkOf = (l, now) => (l.talk && now < l.talk.until ? l.talk : null);
// What somebody is in this session now: 'host', 'operator', 'moderator' or ''.
function roleOf(s, email) {
  const c = s.crew.get(email);
  if (!c) return '';
  return email === s.host ? 'host' : c.role;
}
const mayOperate = (role) => role === 'host' || role === 'operator';

// Control, a request for it and the talk button of somebody who may no longer have them go.
function strip(s, email, { talk = true } = {}) {
  for (const l of s.laptops.values()) {
    if (l.control && l.control.email === email) { l.control = null; l.ask = null; }
    if (l.ask && l.ask.email === email) l.ask = null;
    if (talk && l.talk && l.talk.email === email) hush(s, l, s.at);
  }
}
function hush(s, l, now) {
  const span = s.talks[l.talk.span];
  if (span && !span.to) span.to = Math.min(now, l.talk.until);
  l.talk = null;
}
const stopTake = (s, l, at) => {
  const take = s.takes.find((t) => t.take === l.rec.take);
  if (take && !take.ended) take.ended = at;
};
// Where in the recording something happened, for chat, notes and talk (CR17).
function moment(s, l, at) {
  if (!l) return { tester: '', take: 0, t: -1 };
  const take = recording(l) && s.takes.find((x) => x.take === l.rec.take && x.round === l.round);
  return { tester: l.tester, take: take ? take.take : 0, t: take && l.rec.since ? Math.max(0, Math.floor((at - l.rec.since) / 1000)) : -1 };
}

function end(s, e, reason) {
  s.ended = e.at;
  s.reason = reason;
  for (const l of s.laptops.values()) {
    if (recording(l)) stopTake(s, l, e.at);
    if (l.talk) hush(s, l, e.at);
    l.rec = REC_OFF(); l.control = null; l.ask = null;
  }
  s.knocks.clear();
}

const APPLY = {
  start(s, e, a) {
    Object.assign(s, { started: e.at, place: a.place, lab: a.lab, name: a.name, site: a.site, starter: a.host, host: a.host.email, nightAt: a.nightAt });
    s.crew.set(a.host.email, { email: a.host.email, user: a.host.user, name: a.host.name, role: 'operator' });   // what they are when somebody else hosts
    s.names.set(a.host.user, a.host.name);   // kept after somebody is removed: their voice keeps their name (CR48)
    if (a.mac) s.mac = { fp: a.mac.fp, user: a.host.user };   // a session of the Mac app (CR39): no page takes part
    for (const l of a.laptops) s.laptops.set(l.laptop, { ...l, tester: tester(++s.testers), round: 1, rec: REC_OFF(), control: null, ask: null, talk: null, finishing: '', by: '' });
  },
  macOn(s) { s.macOn = true; },                    // the laptop has the order: the Mac may connect
  invite(s, e, a) {
    s.crew.set(a.email, { email: a.email, user: a.user || '', name: a.name || '', role: a.role });
    if (a.user) s.names.set(a.user, a.name || '');
    s.knocks.delete(a.email);
  },
  seen(s, e, a) {                                   // a crew member's account, the first time they open it
    const c = s.crew.get(a.email);
    if (c) { c.user = a.user; c.name = a.name || c.name; s.names.set(c.user, c.name); }
  },
  role(s, e, a) {
    const c = s.crew.get(a.email);
    if (!c) return;
    c.role = a.role;
    if (!mayOperate(roleOf(s, a.email))) strip(s, a.email, { talk: false });
  },
  remove(s, e, a) {
    strip(s, a.email);
    s.crew.delete(a.email);
    // Out until invited again; somebody who left may ask to come back.
    if (!a.left) s.knocks.set(a.email, { email: a.email, name: a.name || '', at: e.at, state: 'removed', times: KNOCKS_EACH });
    if (s.host === a.email) { s.host = s.starter.email; s.hostAt = e.at; }
  },
  knock(s, e, a) {
    const old = s.knocks.get(a.email);
    s.knocks.set(a.email, { email: a.email, user: a.user, name: a.name, at: e.at, state: 'asked', times: (old ? old.times : 0) + 1 });
  },
  decline(s, e, a) {
    const k = s.knocks.get(a.email);
    if (k) k.state = 'declined';
  },
  host(s, e, a) {
    const before = s.host;
    s.host = a.email;
    s.hostAt = e.at;
    const was = s.crew.get(before);
    if (was && before !== s.starter.email) was.role = 'operator';
  },
  tester(s, e, a) {
    const l = s.laptops.get(a.laptop);
    if (!l) return;
    l.tester = a.label;
    const take = recording(l) && s.takes.find((t) => t.take === l.rec.take && t.round === l.round);
    if (take) take.tester = a.label;
  },
  next(s, e, a) {                                   // CR13: the recording closes, and the laptop starts afresh
    const l = s.laptops.get(a.laptop);
    if (!l) return;
    if (recording(l)) { l.rec.state = 'stopping'; l.rec.at = e.at; }
    s.testers++;
    l.tester = a.label || tester(s.testers);
    l.round++;
  },
  rec(s, e, a) {                                    // somebody pressed Record or Stop, on one or more laptops
    for (const id of a.laptops) {
      const l = s.laptops.get(id);
      if (!l) continue;
      // Cancelled before the laptop ever said it was recording: there is nothing to save, and nothing to wait for.
      if (!a.on && (a.unanswered || []).includes(id) && l.rec.state === 'starting') { APPLY.recOff(s, e, { laptop: id, take: l.rec.take, problem: '' }); continue; }
      if (a.on) {
        const take = ++s.takeN;
        l.rec = { state: 'starting', take, at: e.at, since: 0, problem: '', ...(a.camera === false ? { camera: false } : {}), ...(a.microphone === false ? { microphone: false } : {}) };
        // Whose recording it is: the host when it started, whoever hosts later (the owner, 2026-12-31).
        s.takes.push({ take, laptop: id, laptopName: l.name, tester: l.tester, round: l.round, owner: a.owner, started: 0, ended: 0, sections: [], made: 0 });
      } else if (recording(l)) { l.rec.state = 'stopping'; l.rec.at = e.at; }
    }
  },
  secAdd(s, e, a) {                                 // somebody pressed Add section, for one recording or several
    for (const x of a.on) {
      const take = takeOf(s, x.laptop, x.take);
      if (!take) continue;
      take.sections.push({ id: e.n, n: ++take.made, name: a.name || '', at: x.at });
      take.sections.sort(inOrder);
    }
  },
  secName(s, e, a) {
    for (const x of a.on) {
      const take = takeOf(s, x.laptop, x.take);
      const m = take && take.sections.find((y) => y.id === x.id);
      if (m) m.name = a.name;
    }
  },
  secDel(s, e, a) {
    for (const x of a.on) {
      const take = takeOf(s, x.laptop, x.take);
      if (take) take.sections = take.sections.filter((y) => y.id !== x.id);
    }
  },
  recOn(s, e, a) {                                  // the laptop says it is recording
    const l = s.laptops.get(a.laptop);
    if (!l || l.rec.state !== 'starting' || l.rec.take !== a.take) return;
    l.rec.state = 'on';
    l.rec.since = e.at;
    const take = s.takes.find((t) => t.take === a.take);
    if (take) take.started = e.at;
  },
  recOff(s, e, a) {                                 // the laptop has saved it, or could not record
    const l = s.laptops.get(a.laptop);
    if (!l || l.rec.take !== a.take || !recording(l)) return;
    stopTake(s, l, e.at);
    const i = s.takes.findIndex((t) => t.take === a.take);
    if (i >= 0 && !s.takes[i].started) s.takes.splice(i, 1);   // never started: there is no recording
    l.rec = { ...REC_OFF(), take: a.take, problem: a.problem || '' };
  },
  control(s, e, a) {
    const l = s.laptops.get(a.laptop);
    if (!l) return;
    if (a.do === 'take') { l.control = { email: a.email, at: e.at }; l.ask = null; }
    else if (a.do === 'use') { if (l.control) l.control.at = e.at; }
    else if (a.do === 'ask') l.ask = { email: a.email, at: e.at };
    else if (a.do === 'yes') { if (l.ask) l.control = { email: l.ask.email, at: e.at }; l.ask = null; }
    else if (a.do === 'no') l.ask = null;
    else if (a.do === 'release') { l.control = null; l.ask = null; }
  },
  talk(s, e, a) {
    const l = s.laptops.get(a.laptop);
    if (!a.on) { if (l && l.talk && l.talk.email === a.email) hush(s, l, e.at); return; }
    if (!l) return;
    if (l.talk && (l.talk.email !== a.email || e.at >= l.talk.until)) hush(s, l, e.at);
    if (l.talk) { l.talk.until = e.at + TALK_LEASE; return; }
    for (const other of s.laptops.values()) if (other.talk && other.talk.email === a.email) hush(s, other, e.at);
    const c = s.crew.get(a.email) || {};
    const m = moment(s, l, e.at);
    l.talk = { email: a.email, until: e.at + TALK_LEASE, span: s.talks.length };
    s.talks.push({ email: a.email, name: c.name || '', laptop: l.laptop, take: m.take, t: m.t, from: e.at, to: 0 });
  },
  say(s, e, a) {
    if (!a.text) return;                            // its words were removed (CR42): as if never there
    const l = s.laptops.get(a.laptop) || s.left.find((x) => x.laptop === a.laptop);
    const c = s.crew.get(a.email) || {};
    const m = moment(s, s.laptops.get(a.laptop), e.at);
    s.messages.push({ n: e.n, kind: a.kind, text: a.text, ...(a.tag ? { tag: a.tag, ...(a.bare ? { bare: true } : {}) } : {}), email: a.email, name: c.name || '', laptop: a.laptop, laptopName: l ? l.name : '', ...m, at: e.at });
  },
  psay(s, e, a) {                                   // CR49: a private message. Apart from `messages`, so no file, log or export ever holds it
    if (!a.text) return;
    const name = (email) => (s.crew.get(email) || {}).name || '';
    s.private.push({ n: e.n, kind: 'chat', private: true, text: a.text, email: a.email, name: name(a.email), to: { email: a.to, name: name(a.to) }, laptop: '', laptopName: '', tester: '', take: 0, t: -1, at: e.at });
  },
  finishing(s, e, a) {                              // CR14, CR25: leaves once its recording is saved
    const l = s.laptops.get(a.laptop);
    if (!l) return;
    l.finishing = a.why;
    l.by = a.by || '';
    l.access = !!a.access;                          // 'freed' because their access ended, not by Free up
    if (a.why === 'freed') {                        // the person loses it now, and the recording is stopped
      l.control = null; l.ask = null;
      if (l.talk) hush(s, l, e.at);
      if (recording(l)) { l.rec.state = 'stopping'; l.rec.at = e.at; }
    }
  },
  stay(s, e, a) {                                   // the time came back (a new booking) before it left
    const l = s.laptops.get(a.laptop);
    if (l) { l.finishing = ''; l.by = ''; l.access = false; }
  },
  out(s, e, a) {
    const l = s.laptops.get(a.laptop);
    if (!l) return;
    if (recording(l)) stopTake(s, l, e.at);
    if (l.talk) hush(s, l, e.at);
    s.laptops.delete(a.laptop);
    s.left.push({ laptop: l.laptop, name: l.name, reason: a.why, by: a.by || l.by || '', ...(l.access ? { access: true } : {}), at: e.at });
  },
  end(s, e, a) { end(s, e, a.why); },
  filed(s, e, a) {                                  // CR42: this recording's notes and chat files are checked in WorkDrive. They were made from
    const key = a.laptop + ':' + a.take, had = s.filed.get(key) || { upto: 0, till: 0 };   // events up to `upto`, with the chat up to the time `till`
    s.filed.set(key, { upto: Math.max(a.upto, had.upto), till: Math.max(a.till, had.till) });
  },
  blank(s, e, a) {                                  // CR42: these messages' words are no longer in the log
    const gone = new Set(a.ns);
    s.messages = s.messages.filter((m) => !gone.has(m.n));
    s.private = s.private.filter((m) => !gone.has(m.n));
  },
  gone(s, e, a) {                                   // its owner deleted the recording for good: it is not offered or uploaded again
    const take = takeOf(s, a.laptop, a.take);
    if (take) take.gone = true;
  },
};
// These do not count as something happening (the pages may slow down).
const QUIET = new Set(['seen', 'macOn', 'gone', 'filed', 'blank']);
const AFTER_END = new Set(['gone', 'filed', 'blank']);

// One event, in order: {n, at, event, about}. Events after the end change nothing, but for what becomes of a recording and of the words (AFTER_END).
function apply(s, e) {
  s.n = e.n;
  s.at = Math.max(s.at, e.at);
  const fn = Object.hasOwn(APPLY, e.event) ? APPLY[e.event] : null;
  if (fn && (!s.ended || AFTER_END.has(e.event))) {
    fn(s, e, e.about || {});
    if (!QUIET.has(e.event)) s.changedAt = e.at;
  }
  return s;
}

// The next 3 o'clock after `from` in that time zone (CR14 "overnight"). An unknown zone is UTC.
function nightAfter(from, tz) {
  let hourAndMinute;
  try {
    const fmt = new Intl.DateTimeFormat('en-GB', { timeZone: typeof tz === 'string' && tz ? tz : 'UTC', hourCycle: 'h23', hour: '2-digit', minute: '2-digit', second: '2-digit' });
    hourAndMinute = (at) => fmt.formatToParts(at).reduce((o, p) => (p.type === 'literal' ? o : { ...o, [p.type]: Number(p.value) }), {});
    hourAndMinute(from);
  } catch (_) { return nightAfter(from, 'UTC'); }
  const now = hourAndMinute(from);
  const since = ((now.hour - NIGHT_HOUR + 24) % 24) * 3600 + now.minute * 60 + now.second;
  return from - (from % 1000) + (86400 - since) * 1000;
}

// A website to open on a laptop: '' for none, else a plain http(s) address, https:// added to one typed without it. null: not one.
// The same rule as the page's R.address (web/live/live-rules.js) and the Mac app's LabWebLink.check: change them together.
function website(v) {
  if (v === undefined) return '';
  if (typeof v !== 'string') return null;
  let text = v.trim();
  if (!text) return '';
  if (/[\s\u0000-\u001f\u007f\\]/.test(text)) return null;
  // "://" is a scheme's only before any / ? #: further on it belongs to the path or the query.
  const split = /^[^/?#]*:\/\//.exec(text), colon = text.indexOf(':');
  if (split) {
    if (!/^https?:\/\/$/i.test(split[0]) || text[split[0].length] === '/') return null;
  } else {
    // "mailto:someone" and "javascript:..." are other schemes; "localhost:3000" has a port.
    if (colon >= 0 && !/[/.]/.test(text.slice(0, colon)) && !/^[0-9]/.test(text.slice(colon + 1))) return null;
    if (text[0] === '/') return null;
    text = 'https://' + text;
  }
  try {
    const u = new URL(text);
    return u.hostname && !u.username && !u.password && u.href.length <= SITE_MAX ? u.href : null;
  } catch (_) { return null; }
}

module.exports = { TAGS,
  CONTROL_IDLE, ASK_LIFE, TALK_LEASE, AWAY_MS, LAPTOP_AWAY_MS, ORDER_MS, UNANSWERED_MS, IDLE_END, SILENT_MS, MAX_LAPTOPS, MAX_CREW, MAX_SECTIONS, SECTION_NAME_MAX, SECTIONS_EVER, DOUBLE_MS, MAX_AGO, SITE_MAX, LABEL_MAX, TEXT_MAX,
  MAX_KNOCKS, KNOCKS_EACH, MAX_MESSAGES, PROBLEMS, ROLES,
  empty, apply, controlOf, askOf, talkOf, roleOf, mayOperate, recording, takeOf, sectionName, sectionTasks, takeNotes, takeChat, endOf, removable, wordsLeft, WORDS_WAIT, nightAfter, website,
};
