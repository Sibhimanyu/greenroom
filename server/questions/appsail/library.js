'use strict';
// The session library (docs/specs/accounts.md A4 to A7, minimum): sessions a signed-in Mac saved when a Stage session ended, owned by
// the account and shared with people by email. Everything needs a signed-in user (the web cookie or a Mac's device token, auth.js).
//   POST   /api/library/sessions                     {code, title, started, ended, youtubeId?, crew?: [{name, role}], recording?: {...}}   (the Mac; proves the room with X-Host-Key; `recording` is the clips, question spans and start of the take, timeline-rules.js)
//   GET    /api/library/sessions                     -> {sessions: [...]}   mine plus shared with my email
//   GET    /api/library/sessions/<id>                -> {session, notes, questions, reactions, messages, people?}
//   POST   /api/library/sessions/<id>/share          {email}   the host (owner) and the session's operators
//   POST   /api/library/sessions/<id>/unshare        {email}   the host only (also DELETE /api/library/sessions/<id>/share/<email>)
//   POST   /api/library/sessions/<id>/video          {youtube}  owner: a YouTube id or link
//   share takes an optional role: 'view' (default) or 'edit' (LibAccess.role 'invited' or 'editor'); rows say hasPackage and canEdit.
//   GET    /api/library/sessions/<id>/preview        -> a signed, short-lived address to play the cloud video in the browser (packages.js; the bytes come from .../preview/stream)
//   GET    /api/library/packages                     -> {packages: [...]}   the caller's own cloud packages
//   POST   /api/library/packages and /api/library/sessions/<id>/package/...   a full session carried in the owner's WorkDrive (packages.js)
// Tables (Data Store, made by hand; libstore.js keeps rows in memory until they exist):
//   LibSession (code, owner_id, owner_name, owner_email, title, started, ended, youtube_id, crew, timeline Long Text, optional until made)
//   LibAccess  (session, email, role owner|crew|invited, invited_by)
// Notes, questions and reactions are read from the questions tables by the session's code and its time window when the page asks;
// private messages are cut down to the chats the reader was in (A6).
const crypto = require('node:crypto');
const { fromOurPage } = require('./auth');
const PR = require('./packages-rules');
const TL = require('./timeline-rules');
const PS = require('./package-state');
const { seqCmp } = require('./ledger-rules');   // a seq is a decimal string (a ROWID is past 2^53)

const MAX_PEOPLE = 50;
const MAX_CREW = 30;
const GRACE_MS = 10 * 60 * 1000;
const COUNT_ROWS = 12;
const EMAIL_RE = /^[A-Za-z0-9._+\-]{1,64}@[A-Za-z0-9.\-]{1,190}\.[A-Za-z]{2,24}$/;
const ID_RE = /^m?[0-9]{1,24}$/;
const YT_RE = /^[A-Za-z0-9_-]{6,20}$/;
const out = (status, body) => ({ status, body });
const err = (status, error) => out(status, { error });
const clean = (v, max) => (typeof v === 'string' ? v.replace(/[\u0000-\u001f\u007f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max) : '');
const hashKey = (k) => crypto.createHash('sha256').update(String(k)).digest('hex');
const sameHash = (a, b) => { const x = Buffer.from(String(a)); const y = Buffer.from(String(b)); return x.length === y.length && crypto.timingSafeEqual(x, y); };
const normEmail = (e) => (typeof e === 'string' && EMAIL_RE.test(e.trim()) ? e.trim().toLowerCase() : '');
const num = (v) => Number(v) || 0;

// A YouTube id from an id or a pasted link (watch?v=, youtu.be/, embed/, shorts/); '' when it is none of those.
function youtubeId(v) {
  const s = typeof v === 'string' ? v.trim() : '';
  if (!s) return '';
  if (YT_RE.test(s)) return s;
  let u;
  try { u = new URL(/^https?:\/\//i.test(s) ? s : 'https://' + s); } catch (_) { return ''; }
  const host = u.hostname.replace(/^www\.|^m\./, '');
  let id = '';
  if (host === 'youtu.be') id = u.pathname.split('/')[1] || '';
  else if (host === 'youtube.com' || host === 'youtube-nocookie.com') id = u.searchParams.get('v') || (/^\/(embed|shorts|live)\/([^/]+)/.exec(u.pathname) || [])[2] || '';
  return YT_RE.test(id) ? id : '';
}

const parseCrew = (v) => { try { const a = JSON.parse(v); return Array.isArray(a) ? a : []; } catch (_) { return []; } };
const roleOf = (r) => (r === 'operator' ? 'operator' : 'moderator');

function summary(row, mine, role) {
  return {
    id: row.id, title: row.title || 'Untitled session', started: num(row.started), ended: num(row.ended),
    owner: { name: row.owner_name || row.owner_email || '' }, mine, role, youtubeId: row.youtube_id || '',
    crewCount: parseCrew(row.crew).length, crew: parseCrew(row.crew).slice(0, 6).map((c) => ({ name: clean(c && c.name, 40), role: roleOf(c && c.role) })).filter((c) => c.name),
  };
}

// libFor(req) -> lib (libstore.js); crewFor(code) -> [{id, name, role, userId?, email?}] (cohost.crewOf).
function makeLibrary({ auth, libFor, crewFor = () => [], packages = null, clock = Date.now }) {
  async function access(lib, row, me) {
    if (String(row.owner_id) === me.userId) return 'owner';
    const email = normEmail(me.email);
    if (!email) return null;
    const a = (await lib.select('LibAccess', { session: row.id, email }))[0];
    return a ? a.role : null;
  }
  const crewRole = (row, me) => {
    const email = normEmail(me.email);
    const c = parseCrew(row.crew).find((x) => email && normEmail(x.email) === email);
    return c ? roleOf(c.role) : null;
  };

  async function save({ lib, me, body, headers, store, now }) {
    const code = typeof body.code === 'string' ? body.code.replace(/[\s-]/g, '') : '';
    if (!/^[0-9]{6}$/.test(code)) return err(400, 'bad code');
    const session = store && await store.getSession(code);
    const key = headers['x-host-key'];
    if (!session || typeof key !== 'string' || !key || !sameHash(hashKey(key), session.host_key_hash)) return err(403, 'forbidden');
    const started = Math.floor(num(body.started)), ended = Math.floor(num(body.ended));
    if (!(started > 0) || !(ended >= started) || ended > now + 3600000) return err(400, 'bad times');
    const yt = body.youtubeId ? youtubeId(String(body.youtubeId)) : '';
    // Who was on the crew: the service's own list knows who signed in (and their email); the Mac adds the names it saw.
    const known = crewFor(session.team_code || code, code) || [];
    const crew = known.slice(0, MAX_CREW).map((c) => ({ id: String(c.id || ''), name: clean(c.name, 40), role: roleOf(c.role), ...(c.email ? { email: normEmail(c.email), userId: String(c.userId || '') } : {}) }));
    for (const c of Array.isArray(body.crew) ? body.crew.slice(0, MAX_CREW) : []) {
      const name = clean(c && c.name, 40);
      if (name && crew.length < MAX_CREW && !crew.some((x) => x.name === name)) crew.push({ id: '', name, role: roleOf(c.role) });
    }
    const row = {
      code, owner_id: me.userId, owner_name: clean(me.name, 80), owner_email: normEmail(me.email) || '', title: clean(body.title, 80) || session.title || 'Untitled session',
      started, ended, youtube_id: yt, crew: JSON.stringify(crew),
    };
    const have = (await lib.select('LibSession', { code, owner_id: me.userId })).find((r) => num(r.started) === started);
    let id, stored = 'datastore';
    if (have) { id = have.id; await lib.update('LibSession', id, { ...row, youtube_id: yt || have.youtube_id || '' }); } else { const r = await lib.insert('LibSession', row); id = r.id; stored = r.stored; }
    // Access: the owner and every signed-in crew member. Invited people stay; nobody is added twice.
    // Operators get Can edit (their Saves come back as versions); moderators can view. The host can still change either.
    const wanted = [[row.owner_email, 'owner'], ...crew.filter((c) => c.email).map((c) => [c.email, c.role === 'operator' ? 'editor' : 'crew'])].filter(([e]) => e);
    const existing = await lib.select('LibAccess', { session: id });
    for (const [email, role] of wanted) {
      const was = existing.find((a) => a.email === email);
      if (!was) await lib.insert('LibAccess', { session: id, email, role, invited_by: me.userId });
      else if (was.role === 'crew' && role === 'editor' && was.id) await lib.update('LibAccess', was.id, { role });
    }
    // The recording's clips and question spans (T3): a separate write, so a Data Store without the `timeline` column never stops the save above.
    const rec = TL.cleanRecording(body.recording);
    if (rec) { try { await lib.update('LibSession', id, { timeline: JSON.stringify(rec) }); } catch (e) { console.error('library timeline not saved', e && e.message ? e.message : String(e)); } }
    return out(200, { id, ...(stored === 'memory' ? { stored: 'memory' } : {}) });
  }

  // The cloud facts a row carries: the key only for the owner (it names the WorkDrive folder's package), never for anyone else.
  async function cloudOf(lib, p, mine, now, row, me) {
    const versions = (await lib.select('LibVersion', { session: String(p.session) })).length;
    const thumb = packages && packages.thumbFor && row ? packages.thumbFor({ me, row, pkg: p, now }) : '';
    return { ...PS.cloudView(p, now, mine), versions, ...(thumb ? { thumb } : {}) };
  }
  // How many people besides the owner can open a session.
  async function sharedCountOf(lib, id, me) {
    const own = normEmail(me.email);
    return (await lib.select('LibAccess', { session: String(id) })).filter((a) => a.role !== 'owner' && a.email !== own).length;
  }

  async function list({ lib, me, store, now }) {
    const mine = await lib.select('LibSession', { owner_id: me.userId });
    const rows = mine.map((r) => summary(r, true, 'owner'));
    const raw = new Map(mine.map((r) => [String(r.id), r]));
    const email = normEmail(me.email);
    if (email) {
      const grants = await lib.select('LibAccess', { email });
      for (const g of grants) {
        if (rows.some((r) => r.id === String(g.session)) || !ID_RE.test(String(g.session))) continue;
        const r = (await lib.select('LibSession', { id: g.session }))[0];
        if (r) { rows.push(summary(r, false, g.role)); raw.set(String(r.id), r); }
      }
    }
    for (const r of rows) {
      const p = (await lib.select('LibPackage', { session: r.id }))[0];
      r.hasPackage = !!(p && PS.isLive(p));
      r.canEdit = PR.canEdit(r.role);
      if (p) r.cloud = await cloudOf(lib, p, r.mine, now, raw.get(String(r.id)), me);
      if (r.mine) r.sharedCount = await sharedCountOf(lib, r.id, me);
    }
    rows.sort((a, b) => b.started - a.started);
    // The web app's cards show how many notes and questions a session has: counted for the newest few only (each count is a lookup).
    for (const r of rows.slice(0, COUNT_ROWS)) {
      const row = raw.get(String(r.id));
      if (!row || !row.code || !store) continue;
      const from = num(row.started), to = num(row.ended) + GRACE_MS;
      try {
        if (typeof store.listQuestions === 'function') r.questionCount = (await store.listQuestions(row.code, null, from)).filter((q) => q.created <= to && q.status !== 'hidden').length;
        if (typeof store.listCrewRecords === 'function') r.noteCount = latest(await store.listCrewRecords(row.code)).filter((x) => x.kind === 'note' && !x.deleted && x.at >= from && x.at <= to).length;
      } catch (_) { /* a count that cannot be had is left out */ }
    }
    return out(200, { sessions: rows });
  }

  // Latest version of every crew record (one row per version, highest seq wins); deleted notes drop out.
  function latest(items) {
    const byId = new Map();
    for (const it of items || []) { const r = it && it.record; if (r && (!byId.has(r.id) || seqCmp(byId.get(r.id).seq, r.seq) < 0)) byId.set(r.id, r); }
    return [...byId.values()].sort((a, b) => a.at - b.at);
  }

  async function detail({ lib, me, row, role, store, now }) {
    const from = num(row.started), to = num(row.ended) + GRACE_MS, code = row.code;
    const crew = parseCrew(row.crew);
    const email = normEmail(me.email);
    // The chat ids the reader had: the host's is 'host'; a crew member's is the id the service gave them.
    const mine = new Set(role === 'owner' ? ['host'] : []);
    for (const c of crew) if (c.id && email && normEmail(c.email) === email) mine.add(c.id);
    const nameOf = (id) => (id === 'host' ? (row.owner_name || 'Host') : (crew.find((c) => c.id === id) || {}).name || 'Someone');
    const safe = async (fn, fallback) => { try { return await fn(); } catch (_) { return fallback; } };
    const noRoom = !code;   // a package-only session has no live room, so no questions, notes or reactions to look up
    const questions = noRoom ? [] : (await safe(() => store.listQuestions(code, null, from), [])).filter((q) => q.created <= to && q.status !== 'hidden')
      .sort((a, b) => a.created - b.created).map((q) => ({ id: q.id, text: q.text, name: q.name, votes: q.votes, status: q.status, at: q.created }));
    const recs = noRoom ? [] : latest(typeof store.listCrewRecords === 'function' ? await safe(() => store.listCrewRecords(code), []) : []).filter((r) => r.at >= from && r.at <= to);
    const notes = recs.filter((r) => r.kind === 'note' && !r.deleted).map((r) => ({
      id: r.id, by: r.by && r.by.name || '', role: r.by && r.by.role || '', text: r.text, at: r.at, take: r.take == null ? null : r.take, takeEnd: r.takeEnd == null ? null : r.takeEnd,
      reactions: Object.fromEntries(Object.entries(r.reactions || {}).map(([k, v]) => [k, Array.isArray(v) ? v.length : 0]).filter(([, n]) => n > 0)),
    }));
    const messages = recs.filter((r) => r.kind === 'message' && ((r.from && mine.has(r.from.id)) || mine.has(r.to)))
      .map((r) => ({ id: r.id, from: r.from.name, to: nameOf(r.to), text: r.text, at: r.at }));
    const buckets = !noRoom && typeof store.listReactionBuckets === 'function' ? await safe(() => store.listReactionBuckets(code, from - 1), []) : [];
    const totals = {};
    const series = [];
    let total = 0;
    for (const b of buckets) {
      if (b.t > to) continue;
      let here = 0;
      for (const [k, n] of Object.entries(b.counts || {})) { totals[k] = (totals[k] || 0) + num(n); total += num(n); here += num(n); }
      if (here > 0 && series.length < 600) series.push({ t: b.t, take: b.take == null ? null : b.take, n: here });
    }
    const canShare = role === 'owner' || crewRole(row, me) === 'operator';
    const body = {
      session: { ...summary(row, role === 'owner', role), crew: crew.map((c) => ({ name: c.name, role: c.role })), you: { role } },
      notes, questions, messages, reactions: { total, byEmoji: totals, buckets: series }, canShare,
      recording: TL.parseRecording(row.timeline),
    };
    const pk = (await lib.select('LibPackage', { session: String(row.id) }))[0];
    body.session.hasPackage = !!(pk && PS.isLive(pk)); body.session.canEdit = PR.canEdit(role);
    if (pk) body.session.cloud = await cloudOf(lib, pk, role === 'owner', now, row, me);
    if (role === 'owner') body.session.sharedCount = await sharedCountOf(lib, row.id, me);
    if (canShare) body.people = (await lib.select('LibAccess', { session: row.id })).map((a) => ({ email: a.email, role: a.role, canEdit: PR.canEdit(a.role), mine: String(a.invited_by) === me.userId }));
    return out(200, body);
  }

  async function writeGate(me, headers) { return me.deviceId || fromOurPage(headers) ? null : err(403, 'forbidden'); }

  async function handle({ method, path, req, headers = (req && req.headers) || {}, body = {}, store, now = clock() }) {
    const isPk = /^\/api\/library\/packages\/?$/.test(path || '');
    const m = isPk ? [null, ''] : /^\/api\/library\/sessions(?:\/(.*?))?\/?$/.exec(path || '');
    if (!m) return null;
    const me = await auth.userFor(req);
    if (!me) return err(401, 'Sign in first.');
    const lib = libFor(req);
    if (isPk) {
      if (!packages) return err(404, 'not found');
      if (method === 'POST') return await packages.create({ lib, me, body: body || {}, headers, now });
      if (method === 'GET') { try { return await packages.mine({ lib, me, now }); } catch (e) { console.error('library error', e && e.message ? e.message : String(e)); return err(503, 'That did not work. Try again.'); } }
      return err(405, 'method not allowed');
    }
    const parts = (m[1] || '').split('/').filter(Boolean);
    try {
      if (parts.length === 0) {
        if (method === 'GET') return await list({ lib, me, store, now });
        if (method === 'POST') { const g = await writeGate(me, headers); return g || await save({ lib, me, body: body || {}, headers, store, now }); }
        return err(405, 'method not allowed');
      }
      const id = parts[0];
      if (!ID_RE.test(id)) return err(404, 'not found');
      const row = (await lib.select('LibSession', { id }))[0];
      const role = row ? await access(lib, row, me) : null;
      // A session the reader may not see is the same answer as one that is not there.
      if (!row || !role) return err(404, 'not found');
      if (parts.length === 1) return method === 'GET' ? await detail({ lib, me, row, role, store, now }) : err(405, 'method not allowed');
      const isOwner = role === 'owner';
      const canShare = isOwner || crewRole(row, me) === 'operator';
      if (parts[1] === 'preview' && parts.length === 2) return method === 'GET' && packages ? await packages.preview({ lib, me, row, req, now }) : err(405, 'method not allowed');
      if (parts[1] === 'package') return packages ? await packages.handle(method, parts.slice(2), { lib, me, row, role, body: body || {}, headers, req, now }) : err(404, 'not found');
      if (parts[1] === 'share' || parts[1] === 'unshare') {
        const del = method === 'DELETE' && parts[1] === 'share';
        if (!del && method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        if (parts[1] === 'unshare' || del) { if (!isOwner) return err(403, 'Only the host can remove people.'); } else if (!canShare) return err(403, 'Only the host and the session’s operators can share.');
        const email = normEmail(del ? decodeURIComponent(parts[2] || '') : (body || {}).email);
        if (!email) return err(400, 'Give an email address.');
        const wantRole = (body || {}).role === 'edit' ? 'edit' : 'view';
        const people = await lib.select('LibAccess', { session: row.id });
        const have = people.find((a) => a.email === email);
        if (parts[1] === 'share' && !del) {
          if (!have) {
            if (people.length >= MAX_PEOPLE) return err(409, 'This session is shared with the most people it can be (' + MAX_PEOPLE + ').');
            await lib.insert('LibAccess', { session: row.id, email, role: PR.accessRole(wantRole), invited_by: me.userId });
          } else if ((have.role === 'invited' || have.role === 'editor') && have.role !== PR.accessRole(wantRole)) {
            await lib.update('LibAccess', have.id, { role: PR.accessRole(wantRole) });
          }
          return out(200, { ok: true });
        }
        if (!have) return out(200, { ok: true });
        if (have.role === 'owner') return err(400, 'The owner stays.');
        await lib.remove('LibAccess', have.id);
        return out(200, { ok: true });
      }
      if (parts[1] === 'video' && parts.length === 2) {
        if (method !== 'POST') return err(405, 'method not allowed');
        const g = await writeGate(me, headers); if (g) return g;
        if (!isOwner) return err(403, 'Only the owner can set the video.');
        const raw = (body || {}).youtube;
        const yt = raw === '' ? '' : youtubeId(String(raw || ''));
        if (raw !== '' && !yt) return err(400, 'That is not a YouTube link.');
        await lib.update('LibSession', row.id, { youtube_id: yt });
        return out(200, { ok: true, youtubeId: yt });
      }
      return err(404, 'not found');
    } catch (e) {
      console.error('library error', e && e.message ? e.message : String(e));
      return err(503, 'That did not work. Try again.');
    }
  }
  return { handle };
}

module.exports = { makeLibrary, youtubeId, normEmail, EMAIL_RE };
