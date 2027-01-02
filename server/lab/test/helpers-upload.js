'use strict';
// A pretend Zoho (accounts, WorkDrive API, upload and download hosts in one local server) for the upload permission and its trial, and Lab's
// app over it. Tokens: MAIN-… may do everything, NARROW-… only what `zoho.narrow` allows. `zoho.seen` holds every call.
const http = require('node:http');
const crypto = require('node:crypto');
const { makeLabApp } = require('../appsail/lab-app');
const { makeStore } = require('../appsail/store');
const { makeTables } = require('../appsail/tables');
const { makeAuth } = require('../appsail/auth');
const { makeHttp } = require('../appsail/upload-http');
const WR = require('../appsail/workdrive-rules');
const { makeFakeDatastore } = require('../../questions/test/fake-datastore');

const ENV = { ZOHO_CLIENT_ID: 'client-id', ZOHO_CLIENT_SECRET: 'client-secret', LAB_ORIGIN: 'https://lab.example', LAB_EMAIL_DOMAINS: 'example.com', LAB_UPLOAD_TRIAL: '1' };
const UNIT = 1024, CHUNK = 64 * UNIT;
const SECRETS = /MAIN-RT|MAIN-AT|NARROW-RT|NARROW-AT|client-secret|the-code|ada@|ID-OF-|private\.txt/;

async function fakeZoho(options = {}) {
  const z = {
    seen: [], files: new Map(), sessions: new Map(), n: 0, tokens: new Set(),
    narrow: new Set(['upload', 'session', 'chunk', 'commit', 'mkdir']),   // what the narrow token may do
    mainAccount: true, apiDomain: 'https://www.zohoapis.in', mainRefresh: true, tokenLife: Infinity, clock: () => Date.now(),
    ...options,
  };
  const add = (name, parent, data = null, folder = false) => { const id = (z.idPrefix || 'ID-OF-') + (++z.n); z.files.set(id, { id, name, parent, data, folder, status: '1' }); return id; };
  z.files.set('ID-OF-MYFOLDERS', { id: 'ID-OF-MYFOLDERS', name: 'My Folders', parent: '', folder: true, status: '1' });
  add('private.txt', 'ID-OF-MYFOLDERS', Buffer.from('not the trial’s'));
  const children = (id) => [...z.files.values()].filter((f) => f.parent === id && f.status === '1');
  const attrs = (f) => ({ name: f.name, is_folder: f.folder, status: f.status, storage_info: { size_in_bytes: f.data ? f.data.length : 0 }, ...(f.data ? { md5_checksum: crypto.createHash('md5').update(f.data).digest('hex') } : {}) });
  const born = new Map();   // access token -> when it was made

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://x'), p = url.pathname, q = url.searchParams, host = req.headers['x-host'];
    const token = String(req.headers.authorization || '').replace('Zoho-oauthtoken ', '');
    const who = token.startsWith('MAIN-AT') ? 'main' : token.startsWith('NARROW-AT') ? 'narrow' : '';
    z.seen.push({ method: req.method, host, path: p, query: Object.fromEntries(q), who, headers: req.headers });
    const say = (status, body, headers = {}) => { res.writeHead(status, { 'Content-Type': 'application/json', ...headers }); res.end(body === undefined ? '' : JSON.stringify(body)); };
    const no = (status, id) => say(status, { errors: [{ id, title: 'refused for ada@example.com ' + token }] });
    if (req.method === 'OPTIONS') return say(200, undefined, { 'Access-Control-Allow-Origin': '*' });
    // A chunk is refused before its body is read, as a real server may.
    const chunkPath = p === '/workdrive-api/v1/stream/upload';
    if (chunkPath && (!who || (who === 'narrow' && !z.narrow.has('chunk')))) return no(401, 'INVALID_OAUTHSCOPE');
    if (chunkPath && born.has(token) && z.clock() - born.get(token) > z.tokenLife) return no(401, 'INVALID_OAUTHTOKEN');
    const parts = [];
    for await (const c of req) parts.push(c);
    const raw = Buffer.concat(parts);
    let json = null; try { json = JSON.parse(raw.toString()); } catch (_) { /* a form or bytes */ }

    if (p === '/oauth/v2/token') {
      const f = new URLSearchParams(raw.toString());
      if (f.get('client_secret') !== 'client-secret') return say(200, { error: 'invalid_client' });
      const narrow = f.get('grant_type') === 'authorization_code' || f.get('refresh_token') === 'NARROW-RT';
      if (!narrow && (!z.mainRefresh || f.get('refresh_token') !== 'MAIN-RT')) return say(200, { error: 'invalid_code' });
      const at = (narrow ? 'NARROW-AT-' : 'MAIN-AT-') + (++z.n);
      born.set(at, z.clock());
      return say(200, { access_token: at, expires_in: 3600, api_domain: z.apiDomain, scope: narrow ? z.scope || 'WorkDrive.files.CREATE ZohoFiles.files.CREATE' : 'WorkDrive.files.ALL', ...(f.get('grant_type') === 'authorization_code' ? { refresh_token: 'NARROW-RT' } : {}) });
    }
    if (!who) return no(401, 'INVALID_OAUTHTOKEN');
    const may = (what) => who === 'main' || (z.narrow.has(what) && z.mainAccount);
    const scope = () => no(401, 'INVALID_OAUTHSCOPE');

    if (chunkPath && req.headers['x-parent_id']) {
      return say(200, { data: [{ attributes: { resource_id: add(req.headers['x-filename'], req.headers['x-parent_id'], raw) } }] });
    }
    if (chunkPath) {
      const s = z.sessions.get(req.headers['upload-id']);
      if (!s) return no(404, 'R008');
      const m = /^bytes (\d+)-(\d+)\/(\d+)$/.exec(req.headers['content-range']);
      const from = Number(m[1]), to = Number(m[2]) + 1;
      if (Number(req.headers['content-length']) !== to - from || raw.length !== to - from || Number(m[3]) !== s.size) return no(400, 'F000');
      // A refused chunk says which one is wanted (CR40, the trial).
      const wanted = (id) => say(412, { errors: [{ id }], next_chunk: s.got + '-' + (Math.min(s.got + CHUNK, s.size) - 1) });
      if (z.strictChunks && to - from !== CHUNK && to !== s.size) return wanted('D9233');
      if (from < s.got) return wanted('D9238');
      if (from > s.got) return wanted('D9233');
      s.parts.push(raw); s.got = to;
      return say(200, { received_bytes: s.got, chunk_size: CHUNK, next_chunk: s.got + '-' + (Math.min(s.got + CHUNK, s.size) - 1), status: 'D9231' });
    }
    if (p.startsWith('/v1/workdrive/download/')) {
      if (!may('download')) return scope();
      const f = z.files.get(p.split('/').pop());
      res.writeHead(200, { 'Content-Length': f.data.length });
      return res.end(f.data);
    }
    const api = p.replace('/workdrive/api/v1/', '');
    if (api === 'users/me') return who === 'main' ? say(200, { data: { id: 'ID-OF-ADA', attributes: { email_id: 'ada@example.com', preferred_org_info: { privatespace_id: 'ID-OF-MYFOLDERS' } } } }) : scope();
    if (api === 'uploadsession/create') {
      if (!may('session')) return scope();
      const size = Number(q.get('size'));
      if (z.noSmallSessions && size < CHUNK) return no(401, 'F6016');
      if (q.get('name_conflict') === 'fail' && children(q.get('parent_id')).some((f) => f.name === q.get('file_name'))) return no(409, 'D9218');
      const id = 'ID-OF-UPLOAD-' + (++z.n);
      z.sessions.set(id, { size, name: q.get('file_name'), parent: q.get('parent_id'), got: 0, parts: [], done: false });
      return say(200, { upload_id: id, chunk_size: CHUNK, total_chunks: Math.ceil(size / CHUNK), expiry_time_in_millis: z.clock() + 24 * 3600000, next_chunk: '0-' + (CHUNK - 1) });
    }
    if (api === 'uploadsession') {
      if (!may('progress')) return scope();
      const s = z.sessions.get(q.get('upload_id'));
      return say(200, { received_bytes: s.got, total_chunks: Math.ceil(s.size / CHUNK) });
    }
    if (api === 'uploadsession/commit') {
      if (!may('commit')) return scope();
      const s = z.sessions.get(q.get('upload_id'));
      if (!s) return no(404, 'R008');
      if (s.done || s.got !== s.size) return no(412, 'D9240');
      s.done = true;
      return say(200, { data: [{ type: 'files', attributes: { resource_id: add(s.name, s.parent, Buffer.concat(s.parts)), FileName: s.name } }] });
    }
    if (api === 'upload') {
      if (!may('upload')) return scope();
      const form = await new Response(raw, { headers: { 'content-type': req.headers['content-type'] } }).formData();
      const file = form.get('content'), parent = form.get('parent_id'), data = Buffer.from(await file.arrayBuffer());
      const old = children(parent).find((f) => f.name === file.name);
      if (old && form.get('override-name-exist') === 'true') { if (who === 'narrow' && !z.narrow.has('overwrite')) return scope(); old.data = data; return say(200, { data: [{ attributes: { resource_id: old.id } }] }); }
      return say(200, { data: [{ attributes: { resource_id: add(old ? '1 ' + file.name : file.name, parent, data) } }] });
    }
    if (api === 'files' && req.method === 'POST') {
      if (!may('mkdir')) return scope();
      return say(201, { data: { id: add(json.data.attributes.name, json.data.attributes.parent_id, null, true) } });
    }
    if (api === 'links') return may('link') ? say(201, { data: { attributes: { link: 'https://link.example/secret' } } }) : scope();
    let m;
    if ((m = /^files\/([^/]+)\/files$/.exec(api))) return may('list') ? say(200, { data: children(m[1]).map((f) => ({ id: f.id, attributes: attrs(f) })) }) : scope();
    if ((m = /^files\/([^/]+)\/copy$/.exec(api))) { if (!may('copy')) return scope(); add('copy', m[1]); return say(201, { data: {} }); }
    if ((m = /^files\/([^/]+)$/.exec(api))) {
      const f = z.files.get(m[1]);
      if (req.method === 'GET') return may('read') ? say(200, { data: { id: f.id, attributes: attrs(f) } }) : scope();
      if (!may('change')) return scope();
      if (who === 'main' && z.noTrash && json.data.attributes.status === '51') return no(500, 'F000');
      const a = json.data.attributes;
      if (a.status) f.status = a.status; if (a.name) f.name = a.name; if (a.parent_id) f.parent = a.parent_id;
      return say(200, { data: {} });
    }
    return no(404, 'URL_RULE_NOT_CONFIGURED');
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  z.base = 'http://127.0.0.1:' + server.address().port;
  z.rewrite = (u) => { const x = new URL(u); return { url: z.base + x.pathname + x.search, headers: { 'x-host': x.host } }; };
  z.close = async () => { server.closeAllConnections(); await new Promise((r) => server.close(r)); };
  return z;
}

const PEOPLE = { 'ada@example.com': '1', 'vic@example.com': '3', 'out@other.example': '4' };

// What the browser holds after the callback.
const withCode = (cookie, back) => [cookie, (back.headers.get('set-cookie') || '').split(';')[0]].filter(Boolean).join('; ');

async function app({ env = ENV, zoho = {}, trial = {}, connected = ['1'] } = {}) {
  let ahead = 0;
  const clock = () => Date.now() + ahead;
  const z = await fakeZoho({ clock, ...zoho });
  const links = connected.map((user_id) => ({ user_id, dc: 'in', refresh_token: WR.encryptToken('MAIN-RT', env), scopes: WR.SCOPES, email: 'ada@example.com', zoho_email: 'ada@example.com', zuid: 'z', created: 1 }));
  const fake = makeFakeDatastore({ tables: { WorkDriveLink: links } });
  const store = makeStore(makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} }));
  const lookup = async (req) => (PEOPLE[req.headers['x-test-user']] ? { user_id: PEOPLE[req.headers['x-test-user']], email_id: req.headers['x-test-user'], first_name: 'P' } : null);
  let lib = null;
  const auth = makeAuth({ lookup, libFor: (req) => lib(req), clock });
  const sleep = async (ms) => { ahead += ms; await new Promise((r) => setImmediate(r)); };
  const fetch = (url, o) => { const to = z.rewrite(url); return globalThis.fetch(to.url, { ...o, headers: { ...(o && o.headers), ...to.headers } }); };
  const made = makeLabApp({ storeFor: () => store, auth, env, fetch, clock, trialOptions: { send: makeHttp({ rewrite: z.rewrite, headStart: 20 }), unit: UNIT, sleep, ...trial } });
  lib = made.modules.libFor;
  const server = http.createServer(made.handler);
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const h = { z, fake, trial: made.modules.trial, later: (ms) => { ahead += ms; } };
  const others = [];
  // One more server over the same tables and the same pretend Zoho; `on` of call() takes what this answers.
  h.server = async () => {
    const more = http.createServer(makeLabApp({ storeFor: () => store, auth, env, fetch, clock, trialOptions: { send: makeHttp({ rewrite: z.rewrite, headStart: 20 }), unit: UNIT, sleep, ...trial } }).handler);
    await new Promise((r) => more.listen(0, '127.0.0.1', r));
    others.push(more);
    return more;
  };
  h.call = async (method, url, { as = 'ada@example.com', body, cookie, headers = { 'x-greenroom': '1' }, on = server } = {}) => {
    const res = await globalThis.fetch('http://127.0.0.1:' + on.address().port + url, { method, redirect: 'manual', headers: { 'x-test-user': as, ...(cookie ? { cookie } : {}), ...headers }, body: body ? JSON.stringify(body) : undefined });
    const text = await res.text();
    let json = null; try { json = JSON.parse(text); } catch (_) { /* a page */ }
    return { status: res.status, headers: res.headers, body: json, text };
  };
  // Press Allow uploads: start -> (Zoho) -> callback -> finish.
  h.allow = async (as = 'ada@example.com', query = {}, body = undefined) => {
    const s = await h.call('POST', '/api/labs/upload-permission/start', { as, body });
    if (s.status !== 200) return s;
    const state = new URL(s.body.url).searchParams.get('state'), cookie = s.headers.get('set-cookie').split(';')[0];
    const q = new URLSearchParams({ state, code: 'the-code', location: 'in', 'accounts-server': 'https://accounts.zoho.in', ...query });
    const back = await h.call('GET', '/api/labs/upload-permission/callback?' + q, { as, cookie, headers: {} });
    const both = withCode(cookie, back);
    const finish = await h.call('POST', '/api/labs/upload-permission/finish', { as, cookie: both });
    return { ...finish, start: s, state, cookie, back, both };
  };
  h.run = async (body = {}) => {
    const r = await h.call('POST', '/api/labs/upload-trial/run', { body });
    if (r.status !== 200) return r;
    await h.trial.idle();
    return (await h.call('GET', '/api/labs/upload-trial')).body.results;
  };
  h.port = () => server.address().port;
  h.close = async () => { for (const s of [server, ...others]) { s.closeAllConnections(); await new Promise((r) => s.close(r)); } await z.close(); };
  return h;
}

module.exports = { app, withCode, fakeZoho, ENV, UNIT, CHUNK, SECRETS };
