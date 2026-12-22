'use strict';
// POST /api/internal/migrate-sessions (docs/specs/one-session.md S32): moves the retired CrewPlan rows onto session rows, once. Decisions are in
// migrate-rules.js. `Authorization: Bearer <OPS_TOKEN>`; 404 when OPS_TOKEN is unset. A dry run (the default) reads and writes NOTHING; `?apply=1`
// writes, through libFor so every write reaches the change feed. Safe to run twice. Deletes nothing, never writes CrewPlan, sends no mail and asks
// WorkDrive for nothing. The answer is the report (pretty JSON); addresses are masked and no token is ever in it.
const crypto = require('node:crypto');
const M = require('./migrate-rules');
const LS = require('./library-sync-rules');
const { makeSessionAccess } = require('./session-access');

const num = (v) => Number(v) || 0;
const SELECT_CAP = 2000;   // store.js lib.select stops there
const CLASS_WORDS = { A: 'scheduled, not started', B: 'scheduled, then run', C: 'started without scheduling (the "Stage" card)', D: 'ran, but has no session row', E: 'cannot be placed', done: 'already moved' };
class NotStored extends Error {}

function makeMigration({ libFor, env = process.env, clock = Date.now }) {
  let busy = false;

  async function run({ lib, apply, now = clock() }) {
    const [plans, rows, invites, packages] = await Promise.all(['CrewPlan', 'LibSession', 'CrewInvite', 'LibPackage'].map((t) => lib.select(t, {})));
    const access = makeSessionAccess({ lib });   // no onChange: a move never asks WorkDrive to share (Zoho would mail the person)
    const report = { dry: !apply, counts: { A: 0, B: 0, C: 0, D: 0, E: 0, done: 0 }, plans: [], cannotPlace: [], duplicates: [], warnings: [] };
    for (const [t, list] of [['CrewPlan', plans], ['LibSession', rows], ['CrewInvite', invites]]) if (list.length >= SELECT_CAP) report.warnings.push(t + ' was read up to ' + SELECT_CAP + ' rows only');

    // The writes are read back: the store keeps a row in memory, or drops an update, when a column is missing, and that must not look like success.
    const insert = async (row) => {
      const r = await lib.insert('LibSession', row);
      if (r.stored === 'memory') { await lib.remove('LibSession', r.id); throw new NotStored('LibSession'); }
      return { ...row, id: r.id };
    };
    const update = async (table, id, patch) => {
      await lib.update(table, id, patch);
      const back = (await lib.select(table, { id: String(id) }))[0] || {};
      if (Object.entries(patch).some(([k, v]) => String(back[k] === undefined || back[k] === null ? '' : back[k]) !== String(v))) throw new NotStored(table);
    };

    // Scheduled ones first: when two plans point at one visit, the one somebody actually scheduled gets the row.
    const order = plans.slice().sort((a, b) => (M.classOf(a) === 'C') - (M.classOf(b) === 'C') || num(a.created) - num(b.created));
    for (const plan of order) {
      const theirs = invites.filter((i) => String(i.plan || '') === String(plan.id));
      const c = M.classify(plan, { rows, invites: theirs });
      report.counts[c.class]++;
      const line = { plan: String(plan.id), title: M.maskEmails(plan.title), owner: M.maskEmails(plan.owner_email), class: c.class, what: CLASS_WORDS[c.class], row: c.row ? String(c.row.id) : '', action: '', invites: theirs.length, accessAdded: 0 };
      report.plans.push(line);
      if (c.class === 'done') { line.action = c.why ? 'nothing: ' + c.why : 'nothing'; continue; }
      if (c.class === 'E' || c.skip) { line.action = 'left alone'; report.cannotPlace.push({ plan: line.plan, title: line.title, owner: line.owner, why: c.why, invites: theirs.length }); continue; }
      try {
        let row = c.row || null;
        const todo = theirs.filter((i) => !i.session);
        if (!row) {
          line.action = c.class === 'A' ? 'new scheduled session' : 'new ended session';
          const fresh = M.newRow(plan, c.class, now);
          if (apply) {
            row = await insert(fresh);
            if (c.class === 'D' && !num(plan.ended)) { try { await lib.update('LibSession', row.id, { ended_by: 'lost' }); } catch (_) { report.warnings.push('ended_by was not saved on ' + row.id); } }
          } else row = { ...fresh, id: 'new-' + plan.id };
          rows.push(row);
          line.row = apply ? String(row.id) : '';
        } else if (c.shared && c.shared !== String(plan.id)) {
          line.action = 'its session already belongs to plan ' + c.shared + ': invites only';
        } else {
          const patch = M.patchOf(plan, c.class, row);
          line.action = Object.keys(patch).length ? 'add ' + Object.keys(patch).join(', ') : 'session row already set';
          if (apply && Object.keys(patch).length) await update('LibSession', row.id, patch);
          Object.assign(row, patch);
          // S15: a planner who is not the owner keeps Can edit.
          if (c.class === 'B' && String(row.owner_id) !== String(plan.owner_id)) {
            const email = String(plan.owner_email || '').toLowerCase();
            const has = (await lib.select('LibAccess', { session: String(row.id) })).some((a) => a.email === email && (a.role === 'editor' || a.role === 'owner'));
            if (email && !has) { line.accessAdded++; if (apply) await access.planner({ ...row, planner_email: email }, plan.owner_id); }
          }
        }
        // Access first, then the invite's `session`: a run cut off in between does both again. A presenter gets none (S25).
        const have = new Map((row.id && !String(row.id).startsWith('new-') ? await lib.select('LibAccess', { session: String(row.id) }) : []).map((a) => [a.email, a.role]));
        for (const inv of todo) {
          const role = inv.state === 'joined' ? (inv.role === 'operator' ? 'editor' : inv.role === 'moderator' ? 'crew' : '') : '';
          const email = String(inv.email || '').toLowerCase();
          if (role && email && email !== String(row.owner_email || '').toLowerCase() && (!have.has(email) || (have.get(email) === 'crew' && role === 'editor'))) {
            if (apply) await access.crewJoined(row, { email, userId: plan.owner_id }, inv.role);
            have.set(email, role); line.accessAdded++;
          }
          if (apply) await update('CrewInvite', inv.id, { session: String(row.id) });
        }
      } catch (e) {
        const stored = e instanceof NotStored;
        line.action = 'failed';
        report.cannotPlace.push({ plan: line.plan, title: line.title, owner: line.owner, why: stored ? 'the ' + e.message + ' write was not kept: a column is missing (plan section 3.4)' : M.maskEmails(e && e.message ? e.message : String(e)), invites: theirs.length });
        if (stored) { report.warnings.push('Stopped: add the missing columns, then run again.'); break; }
      }
    }
    const known = new Set(plans.map((p) => String(p.id)));
    for (const i of invites) if (!i.session && !known.has(String(i.plan || ''))) report.cannotPlace.push({ plan: String(i.plan || ''), title: '', owner: M.maskEmails(i.email), why: 'invite ' + i.id + ' belongs to no plan and no session', invites: 1 });
    // Read only: rows the owner's existing "merge duplicates" would join (L18).
    const withPackage = new Set(packages.map((p) => String(p.session)));
    const byOwner = new Map();
    for (const r of rows) { const k = String(r.owner_id); if (!byOwner.has(k)) byOwner.set(k, []); byOwner.get(k).push(r); }
    for (const list of byOwner.values()) {
      const dup = LS.mergePlan(list.map((r) => ({ id: String(r.id), code: r.code || '', session_key: r.session_key || '', started: num(r.started), ended: num(r.ended), hasPackage: withPackage.has(String(r.id)), trashed: r.trashed })));
      if (dup.length) report.duplicates.push({ owner: M.maskEmails(list[0].owner_email), rows: dup });
    }
    const c = report.counts;
    report.summary = [
      (apply ? 'Applied.' : 'Dry run: nothing was written. Add ?apply=1 to write.'),
      plans.length + ' plans: ' + Object.keys(c).filter((k) => c[k]).map((k) => c[k] + ' ' + k + ' (' + CLASS_WORDS[k] + ')').join(', '),
      report.cannotPlace.length + ' cannot be placed, ' + report.plans.reduce((n, l) => n + l.accessAdded, 0) + ' access rows ' + (apply ? 'added' : 'to add'),
    ];
    return report;
  }

  async function route(req, res, url) {
    const answer = (status, body) => { res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }); res.end(JSON.stringify(body, null, 2) + '\n'); };
    const want = env.OPS_TOKEN || '';
    if (!want) return answer(404, { error: 'not found' });
    const hash = (v) => crypto.createHash('sha256').update(String(v)).digest();
    if (!crypto.timingSafeEqual(hash(req.headers.authorization || ''), hash('Bearer ' + want))) return answer(403, { error: 'forbidden' });
    if (req.method !== 'POST') return answer(405, { error: 'method not allowed' });
    if (busy) return answer(409, { error: 'A migration is already running.' });
    busy = true;
    try { return answer(200, await run({ lib: libFor(req), apply: url.searchParams.get('apply') === '1' })); }
    catch (e) { console.error('migrate error', M.maskEmails(e && e.message ? e.message : String(e))); return answer(500, { error: 'internal error' }); }
    finally { busy = false; }
  }
  return { route, run };
}
module.exports = { makeMigration };
