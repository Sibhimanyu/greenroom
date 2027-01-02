'use strict';
// The pure rules of looking after a laptop (docs/specs/lab-admin.md LA7): the list of requests, how long each waits, what a laptop may report
// about itself, and when it is behind. No store, no clock of its own.
const L = require('./labs-rules');

// LA15: what helps to reach a laptop: its screen turned on, and a wake signal another laptop of the lab sends. Carried out during a
// session or a recording too, and never in the way of the others.
const REACH = ['screen_on', 'wake'];
const VERBS = ['update', 'restart_agent', 'restart', 'lock', 'sleep', 'reset'];   // with REACH, the whole list: nothing else is ever sent to a laptop
const { PERMISSIONS } = L;
const REASONS = ['download', 'checksum', 'start', 'newest', 'not_installed', 'no_helper', 'unknown', 'signature', 'other'];   // what a laptop may say
const ANSWERS = ['started', 'done', 'failed', 'busy'];
const UPDATE_WAITS = 7 * L.DAY;
const OTHER_WAITS = 10 * L.MINUTE;
const REACH_WAITS = 90000;             // a laptop asks once a minute
const WAKE_WATCH = 30000;              // after the signal was sent, how long the sleeping laptop is watched for
const NO_ANSWER_MS = 15 * L.MINUTE;    // after `started`
const PER_HOUR = 20;                   // requests for one laptop
const LEFT_OPEN_MS = 60 * L.MINUTE;    // how long the names of apps left open are held, in memory only
const LEFT_OPEN_MAX = 5;
const APP_NAME_MAX = 60;
const KEEP_CARE = 30 * L.DAY;          // finished rows are removed after this; History keeps what happened
const LATEST_EVERY = 10 * L.MINUTE;
const LATEST_WAIT = 5000;
const LOW_DISK = 5e9;                  // bytes
const LOW_BATTERY = 20;                // percent, while not charging

const waitsFor = (verb) => (verb === 'update' ? UPDATE_WAITS : REACH.includes(verb) ? REACH_WAITS : OTHER_WAITS);
const open = (row) => row.state === 'waiting' || row.state === 'started';

// What time does to a request: the patch to write, or null. A request nobody took is dropped; one taken and never answered failed.
function lapsed(row, now) {
  if (row.state === 'waiting' && L.num(row.expires_ms) <= now) return { state: 'dropped', done_ms: now, reason: '' };
  if (row.state === 'started' && L.num(row.started_ms) + NO_ANSWER_MS <= now) return { state: 'failed', done_ms: now, reason: 'no_answer' };
  return null;
}

// What a `here` says about the laptop. An agent that does not say `care: 1` takes no requests. Only what is named here is ever kept:
// no app names, window titles, network names, addresses or error texts.
function parseHealth(body) {
  if (!body || body.care !== 1) return { care: 0 };
  const h = body.health && typeof body.health === 'object' ? body.health : {};
  const out = { care: 1 };
  if (body.live === 1) out.live = 1;               // this agent can run live sessions (API-live.md)
  if (body.mac === 1 || body.mac === 2) out.mac = body.mac;   // and let the Lab Mac app in by a permit (CR39); 2: into any session
  if (body.microphone === 1) out.microphone = 1;   // this agent can record without the microphone (PROTOCOL-live.md)
  const given = h.permissions && typeof h.permissions === 'object' ? h.permissions : {};
  const permissions = {};
  for (const k of PERMISSIONS) if (typeof given[k] === 'boolean') permissions[k] = given[k];
  if (Object.keys(permissions).length) out.permissions = permissions;
  if (Number.isInteger(h.battery) && h.battery >= 0 && h.battery <= 100) out.battery = h.battery;
  if (typeof h.charging === 'boolean') out.charging = h.charging;
  if (Number.isSafeInteger(h.disk_free) && h.disk_free >= 0) out.disk_free = h.disk_free;
  if (typeof h.session === 'boolean') out.session = h.session;
  // CR33: recordings not up yet. Left out when there are none.
  const w = h.waiting && typeof h.waiting === 'object' ? h.waiting : {};
  if (Number.isInteger(w.count) && w.count >= 1 && w.count <= 10000 && Number.isSafeInteger(w.bytes) && w.bytes >= 0 && w.bytes <= 1e14) out.waiting = { count: w.count, bytes: w.bytes };
  if (h.screen === 'on' || h.screen === 'off') out.screen = h.screen;   // LA15. Its wake address is not health: nothing shows it
  if (typeof h.locked === 'boolean') out.locked = h.locked;
  if (typeof h.on_battery === 'boolean') out.on_battery = h.on_battery;
  if (REASONS.includes(h.update_failed)) out.update_failed = h.update_failed;
  return out;
}
// The stored JSON -> what it says, or null when nothing was ever said.
function readHealth(text) {
  try { const h = JSON.parse(text || 'null'); return h && typeof h === 'object' ? h : null; } catch (_) { return null; }
}

const VERSION_RE = /^(\d{1,5})\.(\d{1,5})\.(\d{1,5})$/;
const version = (v) => { const m = VERSION_RE.exec(String(v || '').trim()); return m ? [Number(m[1]), Number(m[2]), Number(m[3])] : null; };
// Is `have` older than `newest`? Never when either is not a version.
function behind(have, newest) {
  const a = version(have), b = version(newest);
  if (!a || !b) return false;
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] < b[i];
  return false;
}
// The first thing wrong with a laptop, as a code the pages word: a permission that is off, a failed update it is still behind on, little
// disk, low battery. '' when nothing is.
function problemOf(health, isBehind) {
  if (!health) return '';
  const off = PERMISSIONS.find((k) => health.permissions && health.permissions[k] === false);
  if (off) return off;
  if (health.update_failed && isBehind) return 'update';
  if (health.disk_free !== undefined && health.disk_free < LOW_DISK) return 'disk';
  if (health.battery !== undefined && health.battery < LOW_BATTERY && health.charging === false) return 'battery';
  return '';
}
// The names a reset left open, cleaned and cut short.
const leftOpen = (v) => (Array.isArray(v) ? v.map((n) => L.clean(n, APP_NAME_MAX)).filter(Boolean).slice(0, LEFT_OPEN_MAX) : []);

module.exports = {
  VERBS, REACH, WAKE_WATCH, PERMISSIONS, REASONS, ANSWERS, UPDATE_WAITS, OTHER_WAITS, NO_ANSWER_MS, PER_HOUR, LEFT_OPEN_MS, KEEP_CARE, LATEST_EVERY, LATEST_WAIT,
  waitsFor, open, lapsed, parseHealth, readHealth, behind, problemOf, leftOpen,
};
