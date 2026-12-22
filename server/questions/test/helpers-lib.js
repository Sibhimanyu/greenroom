'use strict';
// A fake Data Store backend for libstore.js (what store.js `lib` is in production), and a makeLib on top of it.
const { makeLib, makeMemory } = require('../appsail/libstore');
const { guard } = require('./schema-guard');

function fakeBackend({ missing = [] } = {}) {
  const tables = {};
  let n = 100;
  const gone = (t) => { if (missing.includes(t)) throw Object.assign(new Error('INVALID_TABLE ' + t), { missingTable: true }); };
  const rows = (t) => (tables[t] = tables[t] || []);
  return {
    tables,
    async insert(t, row) { gone(t); guard(t, row); const id = String(++n); rows(t).push({ ...row, id }); return id; },
    async select(t, where = {}) { gone(t); return rows(t).filter((r) => Object.entries(where).every(([k, v]) => String(r[k]) === String(v))).map((r) => ({ ...r })); },
    async update(t, id, patch) { gone(t); guard(t, patch); Object.assign(rows(t).find((r) => r.id === id) || {}, patch); },
    async remove(t, id) { gone(t); tables[t] = rows(t).filter((r) => r.id !== id); },
  };
}
function fakeLib(opts) { const backend = fakeBackend(opts); return { backend, lib: makeLib({ backend, memory: makeMemory(), warn: () => {} }) }; }

module.exports = { fakeBackend, fakeLib };
