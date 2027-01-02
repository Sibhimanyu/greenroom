'use strict';
// lab-web.json and the files it names (docs/specs/lab-web.md LW4, LW6), decided without any I/O. The file comes from the owner's WorkDrive and
// is read as untrusted input: only the shapes below survive, and only paths that name a file really in the package.
//   parse(json, files)      -> {takes, notes} with every path resolved to its file, or null when this is not a lab-web.json. A device's
//                             `tasks` (LW8, LW9: each tester their own times) are kept when they are in order and do not overlap; a bad
//                             one is left out. `n`, the task's number in the list, is kept when it is a whole number from 1 to 999.
//   named(plan)             -> Map(path -> file) of the data files the `file` route may serve
//   restricted(json)        -> (path) => true for a file that is for the owner and Can edit people only
//   logs(json)              -> (path) => true for an event log (Can view gets it without typed or clicked detail)
//   viewerFiles(files, json)-> what `package/access` may name to a Can view person
//   cleanLog(text, lines)   -> the log without that detail, or null when it cannot be read
const R = require('./packages-rules');

const MANIFEST = 'lab-web.json';
const MAX_MANIFEST_BYTES = 1024 * 1024;
const MAX_TAKES = 50;
const MAX_VOICES = 17, MAX_DEVICES = 16;
const MAX_TASKS = 100;
const MAX_TASK_NAME = 200;
const MAX_FILE_BYTES = 25 * 1024 * 1024;   // LW5: the most one data file may weigh
const MAX_LOG_BYTES = 8 * 1024 * 1024;     // a log is held in memory to be cleaned
const DATA_KEYS = ['pointer', 'events', 'web', 'gaze', 'screens', 'activity', 'newbie'];
const RESTRICTED_KEYS = ['pointer', 'events', 'web', 'activity'];
const RESTRICTED_NAME = /\.(pointer|events|web|activity)(\s*\(\d+\))?\.jsonl?$/i;   // by name too: the file need not be listed to be private
const LOG_NAME = /\.lab(\s*\(\d+\))?\.jsonl?$/i;
const HIDDEN_NAME = /(^|\/)chat(\s*\(\d+\))?\.jsonl?$/i;   // CR42: a recording's chat is in its folder for the owner alone, and no route hands it out
const hidden = (path) => HIDDEN_NAME.test(path);
const EXT = { video: /\.mp4$/i, audio: /\.m4a$/i, data: /\.jsonl?$/i };

const isObject = (v) => !!v && typeof v === 'object' && !Array.isArray(v);
const list = (v) => (Array.isArray(v) ? v : []);
const name = (v) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, 80) : '');
const fold = (p) => String(p).normalize('NFC').toLowerCase();
const seconds = (v, min) => (typeof v === 'number' && Number.isFinite(v) && v >= min && v <= 7 * 24 * 3600 ? v : null);

function tasksOf(raw) {
  const out = [];
  let after = 0;
  for (const t of list(raw)) {
    if (out.length >= MAX_TASKS) break;
    if (!isObject(t) || typeof t.name !== 'string') continue;
    const text = t.name.replace(/[\u0000-\u001f\u007f]/g, ' ').trim();
    const from = seconds(t.from, 0), to = seconds(t.to, 0);
    if (!text || text.length > MAX_TASK_NAME || from === null || to === null || !(from < to) || from < after) continue;
    const n = Number.isInteger(t.n) && t.n >= 1 && t.n <= 999 ? { n: t.n } : null;
    out.push({ name: text, from, to, ...n });
    after = to;
  }
  return out;
}

function parse(json, files) {
  if (!isObject(json) || json.v !== 1 || !Array.isArray(json.takes)) return null;
  const have = new Map();
  for (const f of files || []) { const k = f.path.normalize('NFC'); if (!have.has(k)) have.set(k, f); }
  const file = (p, kind) => (typeof p === 'string' && R.safePath(p) && !hidden(p) && EXT[kind].test(p) && have.get(p.normalize('NFC'))) || null;
  // {path, offset}; a bare path is offset 0.
  const sound = (v) => {
    const at = typeof v === 'string' ? { path: v } : v;
    const f = isObject(at) ? file(at.path, 'audio') : null;
    return f ? { file: f, offset: seconds(at.offset, -7 * 24 * 3600) || 0 } : null;
  };
  const put = (into, key, value) => { if (value) into[key] = value; };
  const takes = [];
  for (const t of json.takes.slice(0, MAX_TAKES)) {
    if (!isObject(t) || !Number.isInteger(t.no) || t.no < 1 || t.no > 999 || takes.some((x) => x.no === t.no)) continue;
    const take = { no: t.no, name: name(t.name) || 'Take ' + t.no };
    const long = seconds(t.seconds, 0);
    if (long !== null) take.seconds = long;
    put(take, 'log', file(t.log, 'data'));
    put(take, 'transcript', file(t.transcript, 'data'));
    put(take, 'controlRoom', sound(t.controlRoom));
    const voices = list(t.voices).slice(0, MAX_VOICES).map((v) => { const s = sound(v); return s && { ...s, name: name(v.name) || 'Crew' }; }).filter(Boolean);
    if (voices.length) take.voices = voices;
    take.devices = [];
    for (const d of list(t.devices).slice(0, MAX_DEVICES)) {
      if (!isObject(d)) continue;
      const device = { name: name(d.name) || 'Device' };
      put(device, 'screen', file(d.screen, 'video'));
      put(device, 'camera', file(d.camera, 'video'));
      put(device, 'mic', sound(d.mic));
      put(device, 'sound', sound(d.sound));
      const data = {};
      if (isObject(d.data)) for (const k of DATA_KEYS) put(data, k, file(d.data[k], 'data'));
      if (Object.keys(data).length) device.data = data;
      const tasks = tasksOf(d.tasks);
      if (tasks.length) device.tasks = tasks;
      take.devices.push(device);
    }
    takes.push(take);
  }
  const notes = file(json.notes, 'data');
  return { takes, ...(notes ? { notes } : {}) };
}

function named(plan) {
  const out = new Map();
  const add = (f) => { if (f) out.set(f.path.normalize('NFC'), f); };
  for (const t of plan.takes) {
    add(t.log); add(t.transcript);
    for (const d of t.devices) for (const f of Object.values(d.data || {})) add(f);
  }
  add(plan.notes);
  return out;
}

// The paths the raw JSON names under some keys, taken from it as written: what a bad or half-read entry names is still private.
function pathsUnder(json, take) {
  const out = new Set();
  for (const t of list(isObject(json) ? json.takes : null)) if (isObject(t)) for (const p of take(t)) if (typeof p === 'string') out.add(fold(p));
  return out;
}
function restricted(json) {
  const listed = pathsUnder(json, (t) => list(t.devices).flatMap((d) => (isObject(d) && isObject(d.data) ? RESTRICTED_KEYS.map((k) => d.data[k]) : [])));
  return (path) => RESTRICTED_NAME.test(path) || listed.has(fold(path));
}
function logs(json) {
  const listed = pathsUnder(json, (t) => [t.log]);
  return (path) => LOG_NAME.test(path) || listed.has(fold(path));
}
// The raw logs are withheld whole: a download cannot be cleaned on the way, and `file` hands the cleaned one out.
function viewerFiles(files, json) {
  const isPrivate = restricted(json), isLog = logs(json);
  return (files || []).filter((f) => !hidden(f.path) && !isPrivate(f.path) && !isLog(f.path));
}

// ---- the log without typed or clicked detail (LW6). An allow list: a field this server does not know is left out.
const EVENT_KEYS = ['v', 'id', 't', 'kind', 'device', 'actor'];
const INPUT_KIND = /^(control|keys|keyboard|pointer)\.|^(command|test\.step)$/;   // what was typed, clicked, opened or pointed at
const INPUT_PAYLOAD = ['ok', 'status', 'command', 'step', 'endMs', 'wall', 'noteID'];
const PAYLOAD = ['tool', 'color', 'points', 'marks', 'target', 'targets', 'noteID', 'x', 'y', 'reason', 'source', 'offSeconds', 'level', 'muted', 'on', 'endMs', 'command', 'ok', 'code', 'detail', 'step', 'status', 'wall'];
const pick = (from, keys) => Object.fromEntries(keys.filter((k) => Object.hasOwn(from, k)).map((k) => [k, from[k]]));

function cleanEvent(e) {
  if (!isObject(e) || typeof e.kind !== 'string') return null;
  const out = pick(e, EVENT_KEYS);
  if (isObject(e.payload)) {
    let keys = INPUT_KIND.test(e.kind) ? INPUT_PAYLOAD : PAYLOAD;
    if (e.kind !== 'gaze.calibration') keys = keys.filter((k) => k !== 'x' && k !== 'y');   // a calibration dot is not anyone's click
    if (e.kind.startsWith('network.')) keys = keys.filter((k) => k !== 'detail');           // the Wi-Fi network's name
    out.payload = pick(e.payload, keys);
  }
  return out;
}
const tryJson = (s) => { try { return JSON.parse(s); } catch (_) { return undefined; } };
function cleanLog(text, lines) {
  const s = String(text).replace(/^\uFEFF/, '');
  if (lines) return s.split('\n').map((l) => cleanEvent(tryJson(l))).filter(Boolean).map((e) => JSON.stringify(e) + '\n').join('');
  const j = tryJson(s);
  const events = Array.isArray(j) ? j : isObject(j) && Array.isArray(j.events) ? j.events : null;
  if (!events) return null;
  const clean = events.map(cleanEvent).filter(Boolean);
  return JSON.stringify(Array.isArray(j) ? clean : { ...(typeof j.v === 'number' ? { v: j.v } : {}), events: clean });
}

module.exports = { MANIFEST, MAX_MANIFEST_BYTES, MAX_FILE_BYTES, MAX_LOG_BYTES, parse, named, restricted, logs, viewerFiles, cleanLog, hidden };
