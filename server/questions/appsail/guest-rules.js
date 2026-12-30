'use strict';
// One link for a room (plans/rooms/briefs/step20-L-design.md): the pure rules of the introduction desk. A room's page asks
// whether it is open, tries a direct connection to the Mac (a ticket and signals, no media), knocks with a name, or is sent
// on to the room's meeting link. Nothing here is media.

const ROOM_ID = /^[a-f0-9]{32}$/;                 // 128 random bits: the address cannot be guessed
const TICKET = /^[a-f0-9]{32}$/;
const HOST_TYPES = ['offer', 'answer', 'ice', 'bye', 'allowed', 'declined', 'move', 'nocall', 'busy', 'lost', 'rescan'];
const GUEST_TYPES = ['offer', 'answer', 'ice', 'bye'];
const DEVICE = /^[a-f0-9]{32}$/;                  // the page's own random id, kept in the browser
const MAX_TICKETS = 80;                           // pages trying or in, per room
const TICKETS_PER_ADDRESS = 60;                   // a class of 40 behind one address, with a few in and a few retrying
const PROBES_PER_ADDRESS = 120;                   // new pages a minute: 40 joining, and each trying twice more
const TURNED_AWAY_TIMES = 2;                      // refused or removed this often: not again while the room lasts
const TURNED_AWAY_MAX = 400;
const MAX_PENDING_KNOCKS = 40;                    // waiting for the host: a class at once (the Mac reads 48, in or waiting)
const PENDING_PER_ADDRESS = 40;                   // and that class is usually one address
const TICKET_IDLE_MS = 2 * 60 * 1000;             // a page that stopped asking is gone
const OPEN_MS = 60 * 1000;                        // the Mac says it is open every 20 s
const MAIL_CAP = 200;
const HOST_MAIL_CAP = 400;                         // 40 arriving in one second: a knock, an offer and a few addresses each
const MAX_SDP_BYTES = 32 * 1024;                   // an offer or an answer
const MAX_CANDIDATE = 1024;
const MAIL_ITEM_BYTES = 200;
const MAX_NAME = 40;
const MAX_ROOMS_LIVE = 2000;

// Half an emoji (a lone surrogate) is JSON the Mac cannot read at all, and it would sit in its box for good.
const whole = (v) => v.toWellFormed();
function cleanName(v) {
  if (typeof v !== 'string') return '';
  // Cut by characters, so the cut itself never leaves half of one.
  return Array.from(whole(v).replace(/[\u0000-\u001f\u007f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/g, ' ').replace(/\s+/g, ' ').trim()).slice(0, MAX_NAME).join('');
}

// The one place a guest may be sent elsewhere: an https address of the meeting service, never anything a page chose.
function cleanMeetingURL(v) {
  if (typeof v !== 'string' || v.length > 500) return '';
  let u;
  try { u = new URL(v); } catch (_) { return ''; }
  const host = u.hostname.toLowerCase();
  if (u.protocol !== 'https:' || u.username || u.password) return '';
  return host === 'zoom.us' || host.endsWith('.zoom.us') || host === 'zoom.com' || host.endsWith('.zoom.com') ? u.toString() : '';
}

// Only the named text fields, each with a length, are kept: nothing else a page puts in is held. Null: a type that
// carries nothing. Undefined: refused.
const text = (v, most) => (typeof v === 'string' && v.length <= most ? whole(v) : undefined);
function signalData(data, type) {
  if (type !== 'offer' && type !== 'answer' && type !== 'ice' && type !== 'move') return null;
  if (!data || typeof data !== 'object' || Array.isArray(data)) return undefined;
  if (type === 'move') { const url = cleanMeetingURL(data.url); return url ? { url } : undefined; }
  if (type !== 'ice') { const sdp = text(data.sdp, MAX_SDP_BYTES); return sdp ? { sdp } : undefined; }
  if (text(data.candidate, MAX_CANDIDATE) === undefined) return undefined;
  const kept = { candidate: whole(data.candidate) };
  for (const [name, most] of [['sdpMid', 32], ['usernameFragment', 256]]) {
    if (data[name] === undefined || data[name] === null) continue;
    if (text(data[name], most) === undefined) return undefined;
    kept[name] = whole(data[name]);
  }
  const line = data.sdpMLineIndex;
  if (line !== undefined && line !== null) {
    if (!Number.isInteger(line) || line < 0 || line > 99) return undefined;
    kept.sdpMLineIndex = line;
  }
  return kept;
}

// What one waiting message holds, in bytes of heap: V8 keeps a string at one byte a character, two once any is past
// Latin-1. MAIL_ITEM_BYTES is the item around it (its object, its number, its place in the box), measured by
// test/guests.test.js.
const heapSize = (json) => MAIL_ITEM_BYTES + (json ? json.length * (/[^\u0000-\u00ff]/.test(json) ? 2 : 1) : 0);

// Memory: this server also holds the everyday app's live rooms, so a room's mail has a ceiling, and so does all of it.
const BOX_BYTES = 64 * 1024;                       // waiting for one page
const HOST_BOX_BYTES = 256 * 1024;                 // waiting for the Mac, which reads every second
const ROOM_BYTES = 512 * 1024;
const TOTAL_BYTES = 16 * 1024 * 1024;

// Requests a minute. Its own counts, never the everyday app's: a whole room of guests comes from one network address.
// One guest at their busiest: 60 polls, 2 offers, about 12 addresses, a probe and a knock, under 80. Eight such and
// the Mac share an address, which is why a ticket is counted by itself and the Mac by its room.
const PER_TICKET = 150;
// The Mac: 60 polls, 3 opens, then at its busiest 40 pages' answers and addresses (about 5 each, 200) and one press
// that lets 40 in at once: under 310.
const PER_HOST = 600;
// Without a ticket, by address. A class of 40 behind one address: waiting for a closed room each asks every 8 s
// (rules.js CLOSED_POLL_MS), 40 x 7.5 = 300 a minute; the room opening, each asks once more and probes, 80. So 380,
// with a third to spare. With a ticket a page is counted by its ticket alone (PER_TICKET): a class that is waiting
// at the door never adds to the address's count.
const PER_ADDRESS = 600;
const ROOMS_PER_ADDRESS_HOUR = 30;
const ROOMS_PER_DAY = 500;

// A room's row not opened for a year is finished: its link answers like one that never was, and the Mac makes another.
const UNUSED_MS = 365 * 24 * 60 * 60 * 1000;

module.exports = { BOX_BYTES, HOST_BOX_BYTES, ROOM_BYTES, TOTAL_BYTES, PER_TICKET, PER_HOST, PER_ADDRESS, ROOMS_PER_ADDRESS_HOUR, ROOMS_PER_DAY, UNUSED_MS, ROOM_ID, TICKET, HOST_TYPES, GUEST_TYPES, MAX_TICKETS, MAX_PENDING_KNOCKS, TICKET_IDLE_MS, OPEN_MS, MAIL_CAP, HOST_MAIL_CAP, MAX_ROOMS_LIVE, MAX_SDP_BYTES, MAX_CANDIDATE, MAIL_ITEM_BYTES, DEVICE, TICKETS_PER_ADDRESS, PROBES_PER_ADDRESS, PENDING_PER_ADDRESS, TURNED_AWAY_TIMES, TURNED_AWAY_MAX, heapSize, cleanName, cleanMeetingURL, signalData };
