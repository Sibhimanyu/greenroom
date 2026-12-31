'use strict';
// Pure rules for YouTube held by the server (docs/specs/youtube-publish.md): the Google sign-in addresses, what an upload may say,
// the encrypted refresh token (bound to user + service + channel), the resumable-upload arithmetic and the job's public view.
// Node built-ins only; no network. Mirrors the Mac's choices (App/YouTube/YouTubeUploadRules.swift, YouTubeOAuth.swift).
const S = require('./sealing');
const C = require('./connections-rules');

const SCOPE = 'https://www.googleapis.com/auth/youtube.force-ssl';   // the Mac's scope: upload, and rename or delete later
const AUTH_ENDPOINT = 'https://accounts.google.com/o/oauth2/v2/auth';
const TOKEN_ENDPOINT = 'https://oauth2.googleapis.com/token';
const REVOKE_ENDPOINT = 'https://oauth2.googleapis.com/revoke';
const CHANNELS_URL = 'https://www.googleapis.com/youtube/v3/channels?part=snippet&mine=true';
const UPLOAD_START_URL = 'https://www.googleapis.com/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status';
const TICKET_TTL_MS = 10 * 60 * 1000;

const PRIVACY = ['unlisted', 'private', 'public'];
const DEFAULT_PRIVACY = 'unlisted';
const KIB256 = 256 * 1024;
const CHUNK_BYTES = 8 * 1024 * 1024;                 // a multiple of 256 KiB, as the resumable protocol wants for every chunk but the last
const MAX_BYTES = 16 * 1024 * 1024 * 1024;           // 16 GiB: hours of 1080p; YouTube allows far more, AppSail's time is the limit
const LEASE_MS = 45 * 1000;
const STATES = ['pending', 'uploading', 'done', 'failed', 'canceled'];
const ACTIVE = ['pending', 'uploading'];

// ---- Google client: Greenroom's own (env) or the user's own app saved account-wide by phase 1 (own-app fields clientId, clientSecret)
function greenroomClient(env) {
  const clientId = String((env && env.GOOGLE_CLIENT_ID) || '').trim(), clientSecret = String((env && env.GOOGLE_CLIENT_SECRET) || '').trim();
  return clientId && clientSecret ? { clientId, clientSecret, app: 'greenroom' } : null;
}
// ownFields = the decrypted vault fields of the account's YouTube row (or null).
function clientFor(env, ownFields) {
  if (ownFields && ownFields.clientId && ownFields.clientSecret) return { clientId: ownFields.clientId, clientSecret: ownFields.clientSecret, app: 'own' };
  return greenroomClient(env);
}
// ---- one connection per account (docs/specs/youtube-server.md): which client issued a channel's token, and whether that client works
const PROBE_TTL_MS = 10 * 60 * 1000;
const idTail = (clientId) => '…' + String(clientId || '').slice(-6);
// ConnectionToken.app = '<own|greenroom>:<8 hex of sha256(client id)>'. Older rows say just 'own' or 'greenroom' (kind only).
const issuerOf = (client) => client.app + ':' + require('node:crypto').createHash('sha256').update(String(client.clientId)).digest('hex').slice(0, 8);
// A channel needs reconnecting when the client in use is not the one that issued its token.
function needsReconnect(rowApp, client) {
  if (!client) return false;
  const [kind, id] = String(rowApp || 'greenroom').split(':');
  if (kind !== client.app) return true;
  return !!id && id.length === 8 && id !== issuerOf(client).split(':')[1];   // a cut-short id (an old 12-char column) is unknown, not a mismatch
}
// Google's answer to a refresh with a made-up token: invalid_client = the client is deleted or its id/secret is wrong; invalid_grant = the client is fine.
// A deleted client answers deleted_client (or unauthorized_client), not only invalid_client: any *_client error means the client itself is unusable.
const probeVerdict = (json) => (json && /^(invalid|deleted|unauthorized|disabled)_client$/.test(String(json.error || '')) ? 'broken' : json && json.error === 'invalid_grant' ? 'ok' : 'unknown');
const problemFor = (client, verdict) => (!client || verdict !== 'broken' ? null : client.app === 'own' ? 'own_app_broken' : 'greenroom_app_broken');
const PROBLEM_REFUSALS = {
  own_app_broken: { status: 409, message: 'Your own Google app no longer works (it was deleted or its secret changed). Remove it to use Greenroom\'s, or fix it.' },
  greenroom_app_broken: { status: 503, message: 'Greenroom\'s YouTube connection is not working on our side right now. Try again later.' },
};
const redirectUri = (origin) => origin + '/api/connections/youtube/callback';
function authUrl({ clientId, origin, state }) {
  const q = new URLSearchParams({ client_id: clientId, redirect_uri: redirectUri(origin), response_type: 'code', scope: SCOPE, state, access_type: 'offline', prompt: 'select_account consent' });
  return AUTH_ENDPOINT + '?' + q.toString();
}

// ---- tickets (connect link, OAuth state): signed with a key derived from CONNECTIONS_KEY, never the vault key itself
const signKey = (env) => { const raw = C.rawKeyOf(env); return raw ? S.keyFrom(raw, 'greenroom-connections', 'youtube-ticket-hmac') : null; };
const signTicket = (kind, userId, env, now, rand) => S.signer(signKey(env)).sign(kind + ':' + userId, now + TICKET_TTL_MS, rand);
function verifyTicket(kind, ticket, env, now) {
  const p = typeof ticket === 'string' ? ticket.split('.') : [];
  if (p.length !== 4) return null;
  const v = S.signer(signKey(env)).verify(ticket, now);
  return typeof v === 'string' && v.startsWith(kind + ':') ? v.slice(kind.length + 1) : null;
}

// the key of the question page's sealed value (connect-confirm.js): its own label, never the vault key
const confirmKey = (env) => { const raw = C.rawKeyOf(env); return raw ? S.keyFrom(raw, 'greenroom-connections', 'youtube-confirm-aes') : null; };

// ---- the channel's refresh token at rest: AES-256-GCM, bound to user, service and channel so a row cannot move
const tokenAad = (userId, channelId) => `${userId}|youtube|${channelId}`;
const sealToken = (token, userId, channelId, env, rand) => S.box(C.keyOf(env)).seal(token, tokenAad(userId, channelId), rand);
const openToken = (blob, userId, channelId, env) => S.box(C.keyOf(env)).open(blob, tokenAad(userId, channelId));
// The upload session address (it is a bearer address) is sealed too, bound to the job's user and session.
const uploadAad = (userId, session) => `${userId}|yt-upload|${session}`;
const sealUploadUrl = (url, userId, session, env, rand) => S.box(C.keyOf(env)).seal(url, uploadAad(userId, session), rand);
const openUploadUrl = (blob, userId, session, env) => S.box(C.keyOf(env)).open(blob, uploadAad(userId, session));

// ---- what an upload may say (same cleaning as YouTubeUploadRules: no < or >, title 1..100, description up to 5000)
const strip = (t) => String(t == null ? '' : t).replace(/[<>]/g, '').replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, '');
const cleanTitle = (raw, fallback = 'Recording') => { const t = strip(raw).replace(/\s+/g, ' ').trim().slice(0, 100); return t || fallback; };
const cleanDescription = (raw) => strip(raw).slice(0, 5000);
// body -> {details} | {error}. madeForKids must be a real yes/no: YouTube requires the answer, so there is no default.
function parseUpload(body) {
  const b = body && typeof body === 'object' ? body : {};
  const channelId = typeof b.channelId === 'string' ? b.channelId.trim() : '';
  if (!/^[A-Za-z0-9_-]{1,64}$/.test(channelId)) return { error: 'Choose a YouTube channel.' };
  const privacy = b.privacy === undefined || b.privacy === '' ? DEFAULT_PRIVACY : b.privacy;
  if (!PRIVACY.includes(privacy)) return { error: 'Visibility must be unlisted, private or public.' };
  if (typeof b.madeForKids !== 'boolean') return { error: 'Say whether the video is made for kids.' };
  return { details: { channelId, title: cleanTitle(b.title), description: cleanDescription(b.description), privacy, madeForKids: b.madeForKids } };
}
const metadata = (d) => ({
  snippet: { title: d.title, description: d.description, categoryId: '27' },   // Education, as the Mac
  status: { privacyStatus: d.privacy, selfDeclaredMadeForKids: !!d.madeForKids },
});

// ---- Google answers
// channels.list answer -> {id, name, avatar} | null
function channelFromList(json) {
  const it = json && Array.isArray(json.items) ? json.items[0] : null;
  if (!it || typeof it.id !== 'string' || !it.id) return null;
  const sn = it.snippet || {};
  const thumbs = sn.thumbnails || {};
  const avatar = (thumbs.default || thumbs.medium || thumbs.high || {}).url || '';
  return { id: it.id, name: String(sn.title || it.id).slice(0, 100), avatar: /^https:\/\//.test(avatar) ? String(avatar).slice(0, 255) : '' };
}
// A Google API error body -> {reason, message}
function apiError(json) {
  const e = json && json.error;
  if (!e) return { reason: '', message: '' };
  const first = Array.isArray(e.errors) ? e.errors[0] : null;
  return { reason: String((first && first.reason) || e.status || ''), message: String(e.message || '').slice(0, 200) };
}
const KNOWN = {
  quotaExceeded: ["YouTube's daily upload limit for Greenroom has been reached. Try again tomorrow.", 'quota'],
  uploadLimitExceeded: ['This channel has reached its upload limit for now. Try again later.', 'channel_limit'],
  youtubeSignupRequired: ['That Google account has no YouTube channel.', 'channel'],
  forbidden: ['YouTube refused the upload. Check that you own or manage this channel.', 'channel'],
  insufficientPermissions: ['YouTube refused the upload. Check that you own or manage this channel.', 'channel'],
  channelClosed: ['That YouTube channel is closed.', 'channel'], channelSuspended: ['That YouTube channel is suspended.', 'channel'],
  channelNotFound: ['That YouTube channel was not found.', 'channel'], invalidTitle: ['YouTube did not accept that title.', 'invalid'], invalidDescription: ['YouTube did not accept that description.', 'invalid'],
};
function upstreamFailure(status, json) {
  const { reason, message } = apiError(json);
  if (KNOWN[reason]) return { message: KNOWN[reason][0], code: KNOWN[reason][1] };
  if (status === 401) return { message: 'YouTube needs to be connected again.', code: 'reconnect' };
  return { message: message ? 'YouTube said: ' + message : 'YouTube did not accept the upload (HTTP ' + status + ').', code: 'youtube' };
}

// ---- resumable upload arithmetic
// 'bytes=0-524287' -> bytes stored so far (524288); no header means nothing stored; junk -> null.
function committedFromRange(header) {
  if (header === undefined || header === null || header === '') return 0;
  const m = /^bytes=0-(\d{1,15})$/.exec(String(header).trim());
  return m ? Number(m[1]) + 1 : null;
}
// The next chunk to send from `offset`: {start, end (inclusive), length}; null when everything is sent.
function nextChunk(offset, total, chunk = CHUNK_BYTES) {
  if (!(offset < total)) return null;
  const length = Math.min(chunk, total - offset);
  return { start: offset, end: offset + length - 1, length };
}
const contentRange = (start, end, total) => `bytes ${start}-${end}/${total}`;
const statusRange = (total) => `bytes */${total}`;
const backoffMs = (attempt) => Math.min(30000, 1000 * 2 ** attempt);
const leaseFree = (row, owner, now) => !row.lease_owner || row.lease_owner === owner || Number(row.lease_until) <= now;

// ---- the job as a page sees it (never the upload address, never a token)
const percentOf = (done, total) => (Number(total) > 0 ? Math.min(100, Math.floor((Number(done) / Number(total)) * 100)) : 0);
function jobView(row, meId) {
  if (!row) return null;
  return {
    id: row.id, state: row.state, percent: row.state === 'done' ? 100 : percentOf(row.bytes_done, row.total), bytesDone: Number(row.bytes_done) || 0, total: Number(row.total) || 0,
    channelId: row.channel_id, channelName: row.channel_name || '', title: row.title || '', privacy: row.privacy,
    ...(row.source ? { source: row.source } : {}),
    ...(row.video_id ? { videoId: row.video_id, url: 'https://www.youtube.com/watch?v=' + row.video_id } : {}),
    ...(row.error ? { error: row.error, code: row.error_code || '' } : {}), mine: String(row.user_id) === String(meId), updated: Number(row.updated) || 0,
  };
}

module.exports = {
  PROBE_TTL_MS, idTail, issuerOf, needsReconnect, probeVerdict, problemFor, PROBLEM_REFUSALS,
  SCOPE, AUTH_ENDPOINT, TOKEN_ENDPOINT, REVOKE_ENDPOINT, CHANNELS_URL, UPLOAD_START_URL, TICKET_TTL_MS, PRIVACY, DEFAULT_PRIVACY, KIB256, CHUNK_BYTES, MAX_BYTES, LEASE_MS, STATES, ACTIVE,
  greenroomClient, clientFor, redirectUri, authUrl, signTicket, verifyTicket, confirmKey, sealToken, openToken, sealUploadUrl, openUploadUrl, cleanTitle, cleanDescription, parseUpload, metadata,
  channelFromList, apiError, upstreamFailure, committedFromRange, nextChunk, contentRange, statusRange, backoffMs, leaseFree, percentOf, jobView,
};
