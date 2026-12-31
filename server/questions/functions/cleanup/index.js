'use strict';
// Catalyst Job function: deletes sessions that expired more than 7 days ago, with their Question and QVote rows.
// Runs from a daily Calendar cron (server/questions/README.md, "Cleanup job"). Job runtime has no user token: admin scope.
const catalyst = require('zcatalyst-sdk-node');
const { sweep, sweepLive } = require('./sweep');

// The 30-day library purge needs the app's own context and the owners' WorkDrive tokens, so it runs inside AppSail: this job only knocks on it.
// Set PURGE_URL (the AppSail origin, no trailing slash) and PURGE_SECRET (the same value AppSail has) on this function. Either unset: skipped.
async function knockPurge() {
  const base = process.env.PURGE_URL, secret = process.env.PURGE_SECRET;
  if (!base || !secret) return 'skipped (PURGE_URL or PURGE_SECRET not set)';
  try {
    const res = await fetch(base.replace(/\/+$/, '') + '/api/internal/library-purge', { method: 'POST', headers: { 'x-purge-secret': secret }, signal: AbortSignal.timeout(60000) });
    return 'status ' + res.status + ' ' + (await res.text()).slice(0, 200);
  } catch (e) { return 'failed ' + (e && e.message ? e.message : String(e)); }
}

module.exports = async (jobRequest, context) => {
  try {
    console.log('library purge', await knockPurge());
    const app = catalyst.initialize(context, { scope: 'admin' });
    const zcql = app.zcql();
    const ds = app.datastore();
    const result = await sweep({
      run: (q) => zcql.executeZCQLQuery(q),
      del: (table, ids) => ds.table(table).deleteRows(ids),
      now: Date.now(),
      remainingMs: () => Number(context.getRemainingExecutionTimeMs()),
    });
    console.log('cleanup', JSON.stringify(result));
    // Stale live bytes (older than 24 h). Guarded: no LIVE_BUCKET, no Stratus call.
    try {
      const bucket = process.env.LIVE_BUCKET ? app.stratus().bucket(process.env.LIVE_BUCKET) : null;
      console.log('cleanup live', JSON.stringify(await sweepLive({ bucket, now: Date.now(), remainingMs: () => Number(context.getRemainingExecutionTimeMs()) })));
    } catch (e) { console.log('cleanup live failed', e && e.message ? e.message : String(e)); }
    context.closeWithSuccess();
  } catch (e) {
    console.log('cleanup failed', e && e.message ? e.message : String(e));
    context.closeWithFailure();
  }
};
