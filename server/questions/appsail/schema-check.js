'use strict';
// GET /api/internal/schema: what the Data Store of this environment is missing, compared with schema.js. Run it against Production before anyone
// uses Production (server/questions/README.md). `Authorization: Bearer <OPS_TOKEN>`; 404 when OPS_TOKEN is unset. Reads the tables' columns only.
const crypto = require('node:crypto');
const { SCHEMA } = require('./schema');
const { isProduction } = require('./environment');

// A table whose feature is switched off is not missing: nothing reads or writes it.
const BEHIND = { GuestRoom: 'GUEST_ROOMS', LibAnyLink: 'ANYONE_LINK' };

// An add-on few people use: missing tables are listed apart and never make Greenroom's answer not ok (docs/specs/lab-web.md).
const OPTIONAL = new Set(['LabSession', 'LabPackage', 'LabAccess', 'LabGrant']);

function makeSchemaCheck({ storeFor, env = process.env }) {
  async function run(lib) {
    const missingTables = [], missingColumns = {}, unchecked = [], optionalTables = [], optionalColumns = {};
    for (const [table, want] of Object.entries(SCHEMA)) {
      if (BEHIND[table] && env[BEHIND[table]] !== '1') continue;
      let have;
      const optional = OPTIONAL.has(table);
      try { have = await lib.columns(table); } catch (e) { console.error('schema check', table, e && e.message ? e.message : String(e)); (optional ? optionalTables : unchecked).push(table); continue; }
      if (have === null) { (optional ? optionalTables : missingTables).push(table); continue; }
      const names = new Set(have.map((c) => c.toLowerCase()));
      if (!names.size) { (optional ? optionalTables : unchecked).push(table); continue; }
      const gone = want.filter((c) => !names.has(c));
      if (gone.length) (optional ? optionalColumns : missingColumns)[table] = gone;
    }
    return { ok: !missingTables.length && !unchecked.length && !Object.keys(missingColumns).length, missingTables, missingColumns, unchecked, ...(optionalTables.length ? { optionalTables } : {}), ...(Object.keys(optionalColumns).length ? { optionalColumns } : {}) };
  }
  async function route(req, res) {
    const answer = (status, body) => { res.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }); res.end(JSON.stringify(body, null, 2) + '\n'); };
    const want = env.OPS_TOKEN || '';
    if (!want) return answer(404, { error: 'not found' });
    const hash = (v) => crypto.createHash('sha256').update(String(v)).digest();
    if (!crypto.timingSafeEqual(hash(req.headers.authorization || ''), hash('Bearer ' + want))) return answer(403, { error: 'forbidden' });
    if (req.method !== 'GET') return answer(405, { error: 'method not allowed' });
    try { return answer(200, { production: isProduction(req), ...(await run(storeFor(req).lib)) }); }
    catch (e) { console.error('schema check', e && e.message ? e.message : String(e)); return answer(500, { error: 'internal error' }); }
  }
  return { route, run };
}

module.exports = { makeSchemaCheck };
