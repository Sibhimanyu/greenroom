'use strict';
// Pure rules for a laptop's upload of one recording (API-live.md "Uploading"): what may be in it, its names, and the two files the server
// writes itself (lab-web.json, greenroom-share.json).
const crypto = require('node:crypto');
const R = require('./packages-rules');

const MAX_FILES = 40;
const MAX_FILE_BYTES = 50 * 1024 * 1024 * 1024;
const BIG = 64 * 1024 * 1024;               // CR40: Zoho makes no upload session for less
const MANIFEST = 'greenroom-share.json';
const WEB = 'lab-web.json';
const DATA_KEYS = ['pointer', 'events', 'web', 'activity'];

// One recording's own key: LabPackage.pkg_key.
const keyOf = (session, laptop, take) => `w-${session}-${laptop}-${take}`;

const dirOf = (p) => (p.includes('/') ? p.slice(0, p.lastIndexOf('/')) : '');
const baseOf = (p) => p.slice(p.lastIndexOf('/') + 1);

// May this be a file of take N? The layout the recorder makes (Lab/Agent/src/record/finish.rs).
function allowed(path, take) {
  if (!R.safePath(path) || baseOf(path).length > 200 || /["]/.test(path)) return false;
  if (path === 'thumbnail.jpg') return true;
  const dir = dirOf(path), base = baseOf(path);
  if (base === MANIFEST || base === WEB) return false;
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

// lab-web.json (docs/specs/lab-web.md LW4) of one recording: the laptop's entry, keeping only paths that are among its files, with the
// server's own sections (LW9) on each device. null: the entry is not this take's.
function labWeb(entry, take, files, tasks) {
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
  const seconds = typeof entry.seconds === 'number' && entry.seconds >= 0 && entry.seconds <= 7 * 24 * 3600 ? entry.seconds : 0;
  return JSON.stringify({ v: 1, takes: [{ no: take, name: text(entry.name, 'Take ' + take), seconds, log: path(entry.log), devices }] });
}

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

module.exports = { MAX_FILES, BIG, MANIFEST, WEB, keyOf, dirOf, baseOf, allowed, fileList, partName, title, folderName, labWeb, manifest, hashOf, mainVideo };
