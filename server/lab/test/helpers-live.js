'use strict';
// A lab of Ada's with laptops that can run sessions, a crew, and the calls a page and a laptop make. Made-up people of example.com.
const crypto = require('node:crypto');
const { world, lab, joined, must, emailOf, ENV, HOUR, PEOPLE } = require('./helpers-labs');

const KEY = crypto.generateKeyPairSync('ed25519').privateKey.export({ format: 'der', type: 'pkcs8' }).toString('base64');
const HEALTH = { permissions: { screen: true, camera: true }, session: false };

const here = (l, more = {}) => l.call('here', { laptop: l.id, version: '0.2.0', care: 1, live: 1, health: HEALTH, ...more });

// laptops: how many. hosts: who holds a booking of them all, running now (so Ada cannot use them). admins: who else is an admin.
async function studio({ laptops = 1, hosts = [], admins = [], env = {}, unique = true, ordered = true, app = {} } = {}) {
  const w = await world({ env: { ...ENV, LAB_PERMIT_KEY: KEY, ...env }, unique, ordered, app });
  const place = await lab(w, 'Northside Lab');
  const list = [];
  for (let i = 0; i < laptops; i++) {
    const l = await joined(w, place, 'Lab-0' + (i + 1));
    must(await here(l));
    list.push(l);
  }
  // A host is somebody with a booking (LA9): theirs is every laptop, from now, for most of a day.
  for (const name of hosts) must(await w.call('ada', 'POST', `/api/labs/${place}/schedule`, { email: emailOf(name), laptops: list.map((l) => l.id), days: [{ starts: w.clock.now, ends: w.clock.now + 23 * HOUR }] }));
  for (const name of admins) {
    must(await w.call('ada', 'POST', `/api/labs/${place}/people`, { email: emailOf(name), role: 'admin' }));
    must(await w.call(name, 'POST', `/api/labs/${place}/accept`, {}));
  }
  // Everybody has connected WorkDrive, so that any of them can be a host who records. connect(name, false) takes it away.
  const rows = () => (w.fake.data.WorkDriveLink ||= []);
  const connect = (who, on = true) => {
    const user = PEOPLE[who], all = rows();
    for (let i = all.length - 1; i >= 0; i--) if (all[i].user_id === user) all.splice(i, 1);
    if (on) all.push({ ROWID: 'wd' + user, user_id: user, dc: 'in', email: emailOf(who) });
    allow(who, on);
  };
  // And has allowed uploads (CR40): allow(name, false) takes only that away.
  const allow = (who, on = true) => {
    const user = PEOPLE[who], all = (w.fake.data.LabUploadPermission ||= []);
    for (let i = all.length - 1; i >= 0; i--) if (all[i].user_id === user) all.splice(i, 1);
    if (on) all.push({ ROWID: 'up' + user, user_id: user, dc: 'in', created: 1 });
  };
  for (const who of Object.keys(PEOPLE)) connect(who);
  const L = '/api/labs/live';
  const s = {
    w, place, laptops: list, ids: list.map((l) => l.id), L, connect, allow,
    start: (who = 'ada', more = {}, on = w) => on.call(who, 'POST', L, { place, name: 'Checkout test', website: 'https://shop.example.com', laptops: s.ids, ...more }),
    // Start with Grace as operator and Lin as moderator, who have both opened it.
    async begin(more = {}) {
      s.id = must(await s.start('ada', { crew: [{ email: emailOf('grace'), role: 'operator' }, { email: emailOf('lin'), role: 'moderator' }], ...more })).session;
      for (const who of ['grace', 'lin']) must(await s.get(who));
      await s.beat();
      return s.id;
    },
    get: (who, on = w) => on.call(who, 'GET', `${L}/${s.id}`),
    poll: (who, query = '', on = w) => on.call(who, 'GET', `${L}/${s.id}/changes?since=0&h=${query}`),
    state: async (who = 'ada', on = w) => must(await on.call(who, 'GET', `${L}/${s.id}/changes`)).state,
    laptop: async (i = 0, who = 'ada', on = w) => (await s.state(who, on)).laptops.find((x) => x.laptop === s.ids[i]),
    do: (who, what, body = {}, on = w) => on.call(who, 'POST', `${L}/${s.id}/${what}`, body),
    // What a laptop in a session asks each second.
    agent: async (i = 0, more = {}, on) => must(await list[i].post(list[i].sign('live', { laptop: s.ids[i], live: 1, ...more }), on || w)),
    // Every laptop says it is there: its minute's "here", and the poll of a session.
    async beat() { for (let i = 0; i < list.length; i++) { await here(list[i]); await s.agent(i); } },
    // Time passes with the people and laptops connected (they are away after 40 seconds).
    async pass(ms, people = ['ada', 'grace', 'lin'], laptopsToo = true) {
      for (let left = ms; left > 0;) {
        const step = Math.min(left, 30000);
        w.tick(step); left -= step;
        for (const who of people) await w.call(who, 'GET', `${L}/${s.id}/changes`);
        if (laptopsToo) await s.beat();
      }
    },
    // Press Record on laptop i and have it say it is recording.
    async record(i = 0, who = 'ada') {
      must(await s.do(who, 'record', { laptops: [s.ids[i]], on: true }));
      const a = await s.agent(i);
      await s.agent(i, { rec: { session: s.id, take: a.session.take, state: 'on' } });
      return a.session.take;
    },
    events: () => w.data('LabLiveEvent'),
  };
  return s;
}

const opened = (signed) => JSON.parse(Buffer.from(String(signed).split('.')[0], 'base64url').toString('utf8'));

module.exports = { studio, here, opened, KEY, HEALTH, must, emailOf, HOUR };
