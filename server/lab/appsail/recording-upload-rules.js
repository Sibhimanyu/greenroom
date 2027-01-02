'use strict';
// Pure rules for a laptop's upload of one recording (API-live.md "Uploading"): what may be in it, its names, and the two files the server
// writes itself (lab-web.json, greenroom-share.json, notes.jsonl, chat.jsonl).
const crypto = require('node:crypto');
const R = require('./packages-rules');
const L = require('./labs-rules');

const MAX_FILES = 40;
const MAX_VOICES = 17;                     // 16 of the crew and the Control room (PROTOCOL.md 6.29)
const MAX_FILE_BYTES = 50 * 1024 * 1024 * 1024;
const BIG = 64 * 1024 * 1024;               // CR40: Zoho makes no upload session for less
const MANIFEST = 'greenroom-share.json';
const WEB = 'lab-web.json';
const NOTES = 'notes.jsonl';
const CHAT = 'chat.jsonl';                   // CR42: what a recording's chat is; since CR52 kept in its own folder (below), and served by no route
const DATA_KEYS = ['pointer', 'events', 'web', 'activity'];

// One recording's own key: LabPackage.pkg_key.
const keyOf = (session, laptop, take) => `w-${session}-${laptop}-${take}`;

const dirOf = (p) => (p.includes('/') ? p.slice(0, p.lastIndexOf('/')) : '');
const baseOf = (p) => p.slice(p.lastIndexOf('/') + 1);

// What the pages are told of the laptop behind an unfinished recording (API-live.md "What the pages are told"). `row`: its LabLaptop row, a
// {state: 'removed'} one when it left the lab, or null when nothing is known of it.
function laptopFacts(row, now) {
  if (!row) return {};
  if (row.state !== 'linked') return { removed: true };
  return L.online(row, now) ? {} : { offline: true, seen: Number(row.seen) || 0 };
}
// A percentage only when a finished piece has been reported: never a made-up 0.
const percentOf = (v) => (Number(v) > 0 ? { percent: Number(v) } : {});

// May this be a file of take N? The layout the recorder makes (Lab/Agent/src/record/finish.rs).
function allowed(path, take) {
  if (!R.safePath(path) || baseOf(path).length > 200 || /["]/.test(path)) return false;
  if (path === 'thumbnail.jpg') return true;
  const dir = dirOf(path), base = baseOf(path);
  if (base === MANIFEST || base === WEB || base === NOTES || base === CHAT) return false;
  const name = `Take ${take}`;
  if (dir === name + ' voices') return true;
  return ['', 'web', 'web/cameras'].includes(dir) && (base.startsWith(name + '.') || base.startsWith(name + ' '));
}

// The laptop's file list: [{path, size, hash}], or null.
function fileList(v, take) {
  if (!Array.isArray(v) || !v.length || v.length > MAX_FILES) return null;
  const out = [], seen = new Set();
  for (const f of v) {
    if (!f || typeof f.path !== 'string' || !allowed(f.path, take) || seen.has(f.path)) return null;
    if (!Number.isSafeInteger(f.size) || f.size < 0 || f.size > MAX_FILE_BYTES) return null;
    if (typeof f.hash !== 'string' || !/^(sha256|sample):[0-9a-f]{64}$/.test(f.hash)) return null;
    seen.add(f.path);
    out.push({ path: f.path, size: f.size, hash: f.hash });
  }
  return out;
}

// What a file is called in the recording's folder while it is being sent: the laptop is given no folder but that one, so the server moves it
// to its place afterwards. Plain ASCII, one name a path.
function partName(path) {
  const ext = (/\.[a-z0-9]{1,5}$/i.exec(path) || [''])[0].toLowerCase();
  return 'part-' + crypto.createHash('sha256').update(path).digest('hex').slice(0, 20) + ext;
}

const clean = (v, max) => String(v || '').replace(/[\u0000-\u001f\u007f\/\\:*?"<>|]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max);
const title = (session, tester) => clean([session, tester].filter(Boolean).join(' - '), 70) || 'Recording';
const folderName = (key, session, tester, take, started) =>
  `${title(session, tester)} ${new Date(started).toISOString().slice(0, 16).replace('T', ' ').replace(':', '.')} take ${take} ${crypto.createHash('sha256').update(key).digest('hex').slice(0, 6)}`;

// CR52: a recording's chat is kept apart from its folder, in "Crew chats" beside the recordings' folders, so that sharing a folder never
// shares it. Its name says which recording it is; the end of it is from the key, so that it is found whatever the session was called then.
const CHATS = 'Crew chats';
const chatTail = (key) => ` ${crypto.createHash('sha256').update(key).digest('hex').slice(0, 12)} chat.jsonl`;
const chatName = (key, session, tester, take, started) => folderName(key, session, tester, take, started).slice(0, -7) + chatTail(key);
const isRecordingFolder = (name) => / \d{4}-\d\d-\d\d \d\d\.\d\d take \d+ [0-9a-f]{6}$/.test(name);

// lab-web.json (docs/specs/lab-web.md LW4) of one recording: the laptop's entry, keeping only paths that are among its files, with the
// server's own sections (LW9) on each device, and the notes file when the server writes one. null: the entry is not this take's.
function labWeb(entry, take, files, tasks, notes = false, nameOf = () => '') {
  if (!entry || typeof entry !== 'object' || entry.no !== take) return null;
  const have = new Set(files.map((f) => f.path));
  const path = (p) => (typeof p === 'string' && have.has(p) ? p : undefined);
  const sound = (v) => (v && path(v.path) ? { path: v.path, offset: Number(v.offset) || 0 } : undefined);
  const text = (v, d) => (typeof v === 'string' && v.trim() ? v.slice(0, 80) : d);
  const devices = (Array.isArray(entry.devices) ? entry.devices : []).slice(0, 4).map((d) => {
    const data = {};
    for (const k of DATA_KEYS) if (d && d.data && path(d.data[k])) data[k] = d.data[k];
    return {
      name: text(d && d.name, 'Device'), screen: path(d && d.screen), camera: path(d && d.camera), mic: sound(d && d.mic), sound: sound(d && d.sound),
      data: Object.keys(data).length ? data : undefined, tasks: tasks.length ? tasks : undefined,
    };
  });
  // CR48: the laptop knows a speaker by id only (CR16): the name they had in the session goes in, and the id does not.
  const voices = (Array.isArray(entry.voices) ? entry.voices : []).slice(0, MAX_VOICES).filter((v) => v && path(v.path))
    .map((v) => ({ name: typeof v.person === 'string' ? clean(nameOf(v.person), 80) || 'Crew' : clean(v.name, 80) || 'Crew', path: v.path, offset: Number(v.offset) || 0 }));
  const seconds = typeof entry.seconds === 'number' && entry.seconds >= 0 && entry.seconds <= 7 * 24 * 3600 ? entry.seconds : 0;
  return JSON.stringify({ v: 1, takes: [{ no: take, name: text(entry.name, 'Take ' + take), seconds, log: path(entry.log), devices, voices: voices.length ? voices : undefined }], notes: notes ? NOTES : undefined });
}

// notes.jsonl (LW4) of one recording, as the Mac app writes it (Lab/Shared/Screenroom/ScreenroomNote.swift; `timedFrom` is the take its files are
// named after), with who wrote each and about whom beside it. '' when there are none. `notes`: live-fold.js takeNotes. The ids depend only on
// the recording and the message, so writing the file again gives the same one.
function linesOf(messages, key, take, more) {
  return messages.map((n) => {
    const h = crypto.createHash('sha256').update(key + ':' + n.n).digest('hex');
    const id = [h.slice(0, 8), h.slice(8, 12), '4' + h.slice(13, 16), '8' + h.slice(17, 20), h.slice(20, 32)].join('-').toUpperCase();
    return JSON.stringify({ v: 2, id, atMs: Math.round(n.ms), text: n.text, markedAt: new Date(n.at).toISOString().slice(0, 19) + 'Z', timedFrom: 'Take ' + take, author: n.author, ...(n.tag ? { tag: n.tag, tagName: n.tagName } : {}), ...more(n) }) + '\n';
  }).join('');
}
const notesFile = (notes, key, take) => linesOf(notes, key, take, (n) => ({ laptop: n.laptop, tester: n.tester }));
// chat.jsonl (CR42): the same lines. `chat`: live-fold.js takeChat.
const chatFile = (chat, key, take) => linesOf(chat, key, take, () => ({}));

// greenroom-share.json, the Mac's format (Lab/Shared/Share/ShareManifestRules.swift).
function manifest({ title: name, owner, zuid, started, seconds, files }) {
  const at = new Date(started).toISOString().slice(0, 19) + 'Z';
  return JSON.stringify({ format: 1, greenroomVersion: '', title: name, sharerName: owner, sharerZuid: zuid, created: at, updated: at, includesChat: false, includesQuestions: false, lengthSeconds: seconds, files });
}
const hashOf = (text) => 'sha256:' + crypto.createHash('sha256').update(text).digest('hex');

// The video a commit is checked by: the biggest directly in web/, else the biggest anywhere.
function mainVideo(files) {
  const mp4 = files.filter((f) => /\.mp4$/i.test(f.path)).sort((a, b) => b.size - a.size);
  return mp4.find((f) => dirOf(f.path) === 'web') || mp4[0] || null;
}

module.exports = { CHATS, chatTail, chatName, isRecordingFolder, laptopFacts, percentOf, MAX_FILES, BIG, MANIFEST, WEB, NOTES, CHAT, notesFile, chatFile, keyOf, dirOf, baseOf, allowed, fileList, partName, title, folderName, labWeb, manifest, hashOf, mainVideo };
