'use strict';
// The fakes' guard: a write of a column that appsail/schema.js does not declare fails the run, even when the server swallows the error.
const { SCHEMA } = require('../appsail/schema');

function guard(table, row) {
  const known = SCHEMA[table];
  if (!known) return;
  const unknown = Object.keys(row || {}).filter((k) => k !== 'ROWID' && k !== 'id' && !known.includes(k));
  if (!unknown.length) return;
  process.exitCode = 1;
  const message = `appsail/schema.js does not declare ${table}.${unknown.join(', ')}`;
  console.error(message);
  throw new Error(message);
}

module.exports = { guard };
