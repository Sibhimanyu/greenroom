'use strict';
// The change feed (changes.js, change-rules.js): versions, coalescing, epoch, caps, the SSE frames, and who is told after a write.
const test = require('node:test');
const assert = require('node:assert/strict');
const { EventEmitter } = require('node:events');
const { makeChanges } = require('../appsail/changes');
const CR = require('../appsail/change-rules');

// A hand-driven clock: setTimeout/setInterval run only when advance() passes their time.
function fakeTime() {
  let t = 1000, id = 0; const tasks = new Map();
  return {
    now: () => t,
    setTimeout: (fn, ms) => { const k = ++id; tasks.set(k, { at: t + ms, fn }); return k; },
    clearTimeout: (k) => tasks.delete(k),
    setInterval: (fn, ms) => { const k = ++id; tasks.set(k, { at: t + ms, fn, every: ms }); return k; },
    clearInterval: (k) => tasks.delete(k),
    advance(ms) { const end = t + ms; for (;;) { const due = [...tasks].filter(([, x]) => x.at <= end).sort((a, b) => a[1].at - b[1].at)[0]; if (!due) break; const [k, x] = due; t = x.at; if (x.every) x.at += x.every; else tasks.delete(k); x.fn(); } t = end; },
  };
}
function fakeRes() { const r = new EventEmitter(); r.out = []; r.head = null; r.ended = false; r.writeHead = (s, h) => { r.head = { s, h }; }; r.write = (c) => { r.out.push(c); return true; }; r.end = () => { r.ended = true; r.emit('close'); }; return r; }
const frames = (res) => res.out.join('').split('\n\n').filter((f) => f.startsWith('event:')).map((f) => { const [e, d] = f.split('\n'); return { event: e.slice(7), data: JSON.parse(d.slice(6)) }; });
const make = (extra = {}) => { const tm = fakeTime(); const c = makeChanges({ ...tm, epoch: 'e1', ...extra }); return { tm, c }; };

test('akOf: sha256 of the normalized email, 16 hex characters', () => {
  assert.equal(CR.akOf(' Ada@X.org '), CR.akOf('ada@x.org'));
  assert.match(CR.akOf('ada@x.org'), /^[0-9a-f]{16}$/);
  assert.notEqual(CR.akOf('ada@x.org'), CR.akOf('bob@x.org'));
});

test('a snapshot has the epoch and every topic; changed moves only the right account and topic, strictly forward', () => {
  const { c } = make();
  const s0 = c.snapshot('ada@x.org');
  assert.equal(s0.epoch, 'e1');
  assert.deepEqual(Object.keys(s0.topics).sort(), ['connections', 'devices', 'plans', 'sessions', 'trash']);
  c.changed(['Ada@x.org'], 'sessions');
  const s1 = c.snapshot('ada@x.org');
  assert.notEqual(s1.topics.sessions, s0.topics.sessions);
  assert.equal(s1.topics.plans, s0.topics.plans);
  assert.deepEqual(c.snapshot('bob@x.org'), s0, 'an unrelated account does not move');
  c.changed(['ada@x.org'], 'sessions');   // same millisecond: still a different version
  assert.ok(c.snapshot('ada@x.org').topics.sessions > s1.topics.sessions);
  c.changed(['ada@x.org'], 'nonsense');   // not a topic: ignored
  assert.equal(Object.keys(c.snapshot('ada@x.org').topics).length, 5);
});

test('pushes are coalesced for 250 ms per account, one frame per topic, ids merged, a list-wide change wins', () => {
  const { tm, c } = make();
  const res = fakeRes(); assert.equal(c.serve({ res, email: 'ada@x.org' }), true);
  assert.equal(res.head.s, 200);
  assert.equal(res.head.h['Content-Type'], 'text/event-stream');
  c.changed(['ada@x.org'], 'sessions', { ids: ['1'] });
  c.changed(['ada@x.org'], 'sessions', { ids: ['2'] });
  c.changed(['ada@x.org'], 'plans');
  c.changed(['bob@x.org'], 'sessions');
  tm.advance(249);
  assert.equal(frames(res).length, 1, 'only the first v frame so far');
  tm.advance(2);
  const f = frames(res);
  assert.equal(f.length, 3);
  assert.deepEqual(f[1], { event: 'change', data: { topic: 'sessions', v: c.snapshot('ada@x.org').topics.sessions, ids: ['1', '2'] } });
  assert.deepEqual(f[2].data, { topic: 'plans', v: c.snapshot('ada@x.org').topics.plans });
  c.changed(['ada@x.org'], 'sessions', { ids: ['3'] });
  c.changed(['ada@x.org'], 'sessions');
  tm.advance(300);
  assert.equal(frames(res).pop().data.ids, undefined, 'a change of the whole list carries no ids');
});

test('SSE framing: retry, a first v frame with epoch and topics, a heartbeat comment every 25 s, closed by the server after 15 minutes', () => {
  const { tm, c } = make();
  const res = fakeRes(); c.serve({ res, email: 'ada@x.org' });
  assert.equal(res.out[0], 'retry: 3000\n\n');
  const first = frames(res)[0];
  assert.equal(first.event, 'v');
  assert.equal(first.data.epoch, 'e1');
  assert.deepEqual(Object.keys(first.data.topics).sort(), ['connections', 'devices', 'plans', 'sessions', 'trash']);
  tm.advance(25000);
  assert.ok(res.out.includes(': hb\n\n'));
  tm.advance(15 * 60 * 1000);
  assert.equal(res.ended, true);
  assert.equal(c.stats().streams, 0);
});

test('caps: 6 streams per account, 20 per address; a closed stream frees its place; closeAll ends them all', () => {
  const { c } = make();
  const open = (email, ip) => { const res = fakeRes(); return c.serve({ res, email, ip }) ? res : null; };
  const mine = Array.from({ length: 6 }, (_, i) => open('ada@x.org', '10.0.0.' + i));
  assert.ok(mine.every(Boolean));
  assert.equal(open('ada@x.org', '10.0.1.1'), null, 'the 7th stream of an account is refused');
  assert.ok(open('bob@x.org', '10.0.1.1'), 'another account is not affected');
  mine[0].end();
  assert.ok(open('ada@x.org', '10.0.1.2'), 'a place is free again');
  const many = Array.from({ length: 20 }, (_, i) => open('u' + i + '@x.org', '9.9.9.9'));
  assert.ok(many.every(Boolean));
  assert.equal(open('late@x.org', '9.9.9.9'), null, 'the 21st stream of one address is refused');
  const res = open('z@x.org', '8.8.8.8');
  c.closeAll();
  assert.equal(res.ended, true);
  assert.equal(c.stats().streams, 0);
});

test('epoch is the boot id: a new feed has another one', () => {
  assert.notEqual(makeChanges().epoch, makeChanges().epoch);
});

// ---- who is told after a write
const rowsDb = () => {
  const t = {
    LibSession: [{ id: '5', owner_id: '7', owner_email: 'ada@x.org', host_email: 'host@x.org', planned_at: 1000, session_key: 'k5', code: '111111', crew: JSON.stringify([{ name: 'Bob', email: 'bob@x.org' }, { name: 'NoMail' }]) }],
    LibAccess: [{ id: '1', session: '5', email: 'shared@x.org' }],
    CrewInvite: [{ id: '3', session: '5', email: 'cy@x.org' }],
    DeviceLink: [{ id: '2', user_id: '7', email: 'ada@x.org' }],
  };
  return { t, select: async (tb, w = {}) => (t[tb] || []).filter((r) => Object.entries(w).every(([k, v]) => String(r[k]) === String(v))).map((r) => ({ ...r })) };
};
async function told(db, job) { const { tm, c } = make({ select: db.select }); c.onWrite(job.table, job.id, job.kind, job.rowOrPatch); await c.idle(); const out = {}; for (const e of ['ada@x.org', 'bob@x.org', 'shared@x.org', 'host@x.org', 'cy@x.org', 'other@x.org']) { const s = c.snapshot(e).topics, base = c.snapshot('nobody@x.org').topics; out[e] = Object.keys(s).filter((t) => s[t] !== base[t]).sort(); } return out; }

test('a LibSession write tells the owner, the sharees, the signed-in crew and the plan invitees, never an unrelated account', async () => {
  const r = await told(rowsDb(), { table: 'LibSession', id: '5', kind: 'update', rowOrPatch: { youtube_id: 'x' } });
  for (const e of ['ada@x.org', 'bob@x.org', 'shared@x.org', 'host@x.org', 'cy@x.org']) assert.deepEqual(r[e], ['sessions'], e);
  assert.deepEqual(r['other@x.org'], []);
});
test('trashing moves sessions and trash; a remove too; a child table (LibRender) moves sessions only', async () => {
  const t = await told(rowsDb(), { table: 'LibSession', id: '5', kind: 'update', rowOrPatch: { trashed: '123' } });
  assert.deepEqual(t['ada@x.org'], ['sessions', 'trash']);
  const rm = await told(rowsDb(), { table: 'LibSession', id: '5', kind: 'remove', rowOrPatch: { id: '5', owner_email: 'ada@x.org', session_key: 'k5' } });
  assert.deepEqual(rm['ada@x.org'], ['sessions', 'trash']);
  const child = await told(rowsDb(), { table: 'LibRender', id: '4', kind: 'insert', rowOrPatch: { id: '4', session: '5' } });
  assert.deepEqual(child['shared@x.org'], ['sessions']);
  assert.deepEqual(child['other@x.org'], []);
});
test('LibAccess add and remove tell the sharee even when the access row is gone', async () => {
  const db = rowsDb();
  const r = await told(db, { table: 'LibAccess', id: '8', kind: 'remove', rowOrPatch: { id: '8', session: '5', email: 'gone@x.org' } });
  const { c } = make({ select: db.select }); c.onWrite('LibAccess', '8', 'remove', { id: '8', session: '5', email: 'gone@x.org' }); await c.idle();
  assert.notEqual(c.snapshot('gone@x.org').topics.sessions, c.snapshot('nobody@x.org').topics.sessions);
  assert.deepEqual(r['ada@x.org'], ['sessions']);
});
test('plans: CrewInvite tells the owner, the host, every invitee (plans only); a session state change adds sessions; a retired CrewPlan write tells nobody', async () => {
  const inv = await told(rowsDb(), { table: 'CrewInvite', id: '3', kind: 'update', rowOrPatch: { state: 'joined' } });
  for (const e of ['ada@x.org', 'host@x.org', 'cy@x.org']) assert.deepEqual(inv[e], ['plans'], e);
  assert.deepEqual(inv['other@x.org'], []);
  const ended = await told(rowsDb(), { table: 'LibSession', id: '5', kind: 'update', rowOrPatch: { ended: 2000 } });
  assert.deepEqual(ended['cy@x.org'], ['plans', 'sessions']);
  const video = await told(rowsDb(), { table: 'LibSession', id: '5', kind: 'update', rowOrPatch: { youtube_id: 'abc' } });
  assert.deepEqual(video['cy@x.org'], ['sessions'], 'a write that changes nothing on Upcoming leaves it alone');
  const old = await told(rowsDb(), { table: 'CrewPlan', id: '9', kind: 'update', rowOrPatch: { state: 'ended' } });
  assert.deepEqual(Object.values(old).flat(), []);
});
test('connections and devices go to the owner only; OwnerNudge moves nothing', async () => {
  const conn = await told(rowsDb(), { table: 'ConnectionToken', id: '1', kind: 'insert', rowOrPatch: { id: '1', user_id: '7' } });
  assert.deepEqual(conn['ada@x.org'], ['connections']);
  assert.deepEqual(conn['bob@x.org'], []);
  const dev = await told(rowsDb(), { table: 'DeviceLink', id: '2', kind: 'remove', rowOrPatch: { id: '2', user_id: '7', email: 'ada@x.org' } });
  assert.deepEqual(dev['ada@x.org'], ['devices']);
  const nudge = await told(rowsDb(), { table: 'OwnerNudge', id: '1', kind: 'insert', rowOrPatch: { id: '1' } });
  assert.deepEqual(Object.values(nudge).flat(), []);
});

test('forKey: the audience of a session key, cached 60 s (a write clears it); forCode: at most once per 30 s, a trailing push for the rest', async () => {
  const db = rowsDb(); let selects = 0;
  const { tm, c } = make({ select: async (...a) => { selects++; return db.select(...a); } });
  await c.forKey('k5', 'sessions');
  for (const e of ['ada@x.org', 'bob@x.org', 'shared@x.org', 'cy@x.org']) assert.notEqual(c.snapshot(e).topics.sessions, c.snapshot('nobody@x.org').topics.sessions, e);
  const n = selects; await c.forKey('k5', 'sessions'); assert.equal(selects, n, 'the second call is served from the cache');
  tm.advance(61000); await c.forKey('k5', 'sessions'); assert.ok(selects > n, 'the cache ran out');
  await c.forKey('unknown-key', 'sessions');   // nobody to tell: no error
  const v0 = c.snapshot('ada@x.org').topics.sessions;
  c.forCode('111111'); await new Promise((r) => setImmediate(r));
  const v1 = c.snapshot('ada@x.org').topics.sessions; assert.notEqual(v1, v0);
  c.forCode('111111'); c.forCode('111111'); await new Promise((r) => setImmediate(r));
  assert.equal(c.snapshot('ada@x.org').topics.sessions, v1, 'inside 30 s: held back');
  tm.advance(30001); await new Promise((r) => setTimeout(r, 5));
  assert.notEqual(c.snapshot('ada@x.org').topics.sessions, v1, 'then one trailing push');
});
