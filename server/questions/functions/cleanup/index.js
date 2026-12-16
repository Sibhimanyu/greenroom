'use strict';
// Catalyst Job function: deletes sessions that expired more than 7 days ago, with their Question and QVote rows.
// Runs from a daily Calendar cron (server/questions/README.md, "Cleanup job"). Job runtime has no user token: admin scope.
const catalyst = require('zcatalyst-sdk-node');
const { sweep } = require('./sweep');

module.exports = async (jobRequest, context) => {
  try {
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
    context.closeWithSuccess();
  } catch (e) {
    console.log('cleanup failed', e && e.message ? e.message : String(e));
    context.closeWithFailure();
  }
};
