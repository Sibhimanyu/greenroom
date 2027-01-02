'use strict';
// Lab's app as served, for /api/labs: the real store over a fake Data Store (which two "servers" can share), made-up people of example.com,
// and a laptop with a real P-256 key that signs as the agent does.
const crypto = require('node:crypto');
const http = require('node:http');
const { makeLabApp } = require('../appsail/lab-app');
const { makeStore } = require('../appsail/store');
const { makeTables } = require('../appsail/tables');
const { makeAuth } = require('../appsail/auth');
const { signedText, fingerprintOf } = require('../appsail/labs-rules');
const { makeFakeDatastore } = require('../../questions/test/fake-datastore');
const { makeLinks } = require('../appsail/labs-links');
const { makePermits } = require('../appsail/live-permit');

const PEOPLE = { ada: '1', grace: '2', lin: '3', sam: '4', out: '5' };
const emailOf = (who) => (who === 'out' ? 'out@elsewhere.org' : who + '@example.com');
// The key that signs live sessions' permissions, and create links (LA11).
const KEY = crypto.generateKeyPairSync('ed25519').privateKey.export({ format: 'der', type: 'pkcs8' }).toString('base64');
const ENV = { LAB_PERMIT_KEY: KEY, ZOHO_CLIENT_SECRET: 'test-secret', LAB_EMAIL_DOMAINS: 'example.com', LAB_ORIGIN: 'https://lab.example.com', GREENROOM_ORIGIN: 'https://greenroom.example.com' };
const T0 = 1_798_700_000_000;
const HOUR = 3600000, DAY = 24 * HOUR;

// `app`: more for makeLabApp (a pretend Zoho).
async function world({ env = ENV, missing = [], missingColumns = {}, ordered = true, unique = true, app = {} } = {}) {
  // As the console must have them: the unique columns that decide races between servers (API-live.md).
  const fake = makeFakeDatastore({ missing, missingColumns, unique: unique ? { LabLive: ['live_id'], LabLiveEvent: ['slot'], LabLiveSlot: ['slot'] } : {} });
  const clock = { now: T0 };
  const mails = [];
  const servers = [];
  // The published newest version, as the server reads it. '' : it cannot be read. Nothing here reaches the network.
  const published = { version: '0.1.0', reads: 0 };
  const publicFetch = async (url) => {
    published.reads++;
    if (!published.version || !String(url).endsWith('/lab/latest')) throw new Error('no network in tests');
    return { ok: true, text: async () => published.version + '\n' };
  };
  // One more server over the same tables. `skew`: how far its clock is off.
  async function server({ skew = 0, env: own = env } = {}) {
    const tables = makeTables({ zcql: fake.zcql, ds: fake.ds, warn: () => {} });
    const store = makeStore(tables);
    const lookup = async (req) => {
      const who = req.headers['x-test-user'];
      return PEOPLE[who] ? { user_id: PEOPLE[who], email_id: emailOf(who), first_name: who[0].toUpperCase() + who.slice(1) } : null;
    };
    let made = null;   // a linked Mac's token is read and written in the same store as the app's
    const auth = makeAuth({ lookup, libFor: (req) => made.modules.libFor(req), clock: () => clock.now + skew });
    made = makeLabApp({ storeFor: () => store, tablesFor: ordered ? () => tables : null, auth, env: own, clock: () => clock.now + skew, fetch: publicFetch, ...app });
    made.modules.sessions.deliver = async ({ to, content }) => { mails.push({ to, ...content }); return mails.down ? { mail: 'failed' } : { mail: 'sent' }; };
    const s = http.createServer(made.handler);
    await new Promise((r) => s.listen(0, '127.0.0.1', r));
    s.unref();   // a test that fails before it closes this must not keep its file running
    servers.push(s);
    const base = 'http://127.0.0.1:' + s.address().port;
    const send = async (method, path, headers, body) => {
      const res = await fetch(base + path, { method, headers, body });
      const text = await res.text();
      let json = null; try { json = JSON.parse(text); } catch (_) { /* not JSON */ }
      return { status: res.status, body: json, text };
    };
    const call = (who, method, path, body, headers = { 'x-greenroom': '1' }, extra = {}) =>
      send(method, path, { ...headers, ...(who ? { 'x-test-user': who } : {}), ...extra }, body === undefined ? undefined : JSON.stringify(body));
    return { call, send, made, base };
  }
  const first = await server();
  const w = { env, fake, clock, mails, published, server, ...first };
  w.data = (t) => fake.data[t] || [];
  // A Mac linked to `who`'s account -> call(method, path, body) with its device token.
  w.mac = (who) => {
    const token = crypto.createHash('sha256').update(who + ':' + (fake.data.DeviceLink ||= []).length).digest('hex');
    fake.data.DeviceLink.push({ ROWID: 'dev' + fake.data.DeviceLink.length + '9', user_id: PEOPLE[who], email: emailOf(who), user_name: who, token_hash: crypto.createHash('sha256').update(token).digest('hex'), name: 'Mac', created: clock.now, last_seen: clock.now });
    return (method, path, body) => w.call(null, method, path, body, { authorization: 'Bearer ' + token });
  };
  w.tick = (ms = 61000) => { clock.now += ms; };
  w.close = async () => { for (const s of servers) { s.closeAllConnections(); await new Promise((r) => s.close(r)); } };
  return w;
}

// A laptop: its key, and the agent's calls signed with it. `change` spoils one thing.
function laptop(w, name = 'Lins-ThinkPad', on = w) {
  const { publicKey, privateKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const der = publicKey.export({ format: 'der', type: 'spki' });
  const l = { name, key: der.toString('base64'), fingerprint: fingerprintOf(der), privateKey };
  l.sign = (what, body, { time = w.clock.now, nonce = crypto.randomBytes(16).toString('hex'), signer = privateKey, signed = null, host = 'lab.example.com' } = {}) => {
    const text = JSON.stringify(body), path = '/api/labs/agent/' + what;
    const signature = crypto.sign('sha256', Buffer.from(signedText({ host, method: 'POST', path, time: String(time), nonce, body: signed === null ? text : signed })), signer).toString('base64');
    return { path, text, headers: { 'x-lab-time': String(time), 'x-lab-nonce': nonce, 'x-lab-signature': signature } };
  };
  l.post = (r, server = on) => server.send('POST', r.path, r.headers, r.text);
  l.call = (what, body, opts) => l.post(l.sign(what, body, opts));
  l.join = (more = {}) => l.call('join', { key: l.key, fingerprint: l.fingerprint, name, kind: 'ThinkPad', os: 'Windows 11', version: '0.1.0', ...more });
  return l;
}

const must = (r) => { if (r.status !== 200) throw new Error(r.status + ' ' + r.text); return r.body; };

// A create link for `who` (LA11), as create-link.sh would give it: the part after the #.
const links = makeLinks({ permits: makePermits({ env: { LAB_PERMIT_KEY: KEY } }) });
const linkFor = (w, who = 'ada') => links.make(emailOf(who), w.clock.now).link;

// A lab of Ada's. A world whose key signs nothing gets it from a server beside it that has the key.
async function lab(w, name = 'Design lab') {
  const on = w.env.LAB_PERMIT_KEY === KEY ? w : await w.server({ env: { ...w.env, LAB_PERMIT_KEY: KEY } });
  return must(await on.call('ada', 'POST', '/api/labs', { name, link: linkFor(w) })).place;
}

// A laptop taken all the way in by `who`.
async function joined(w, place, name, who = 'ada') {
  const l = laptop(w, name);
  const { code } = must(await l.join());
  must(await w.call(who, 'POST', `/api/labs/${place}/laptops/claim`, { code }));
  l.id = must(await l.call('confirm', { fingerprint: l.fingerprint, yes: true })).laptop;
  return l;
}
const slot = (w, from, hours = 1) => ({ starts: w.clock.now + from * HOUR, ends: w.clock.now + (from + hours) * HOUR });

module.exports = { world, laptop, lab, joined, slot, must, emailOf, linkFor, PEOPLE, ENV, KEY, T0, HOUR, DAY };
