'use strict';
// Keep in sync with MARKETING_VERSION in project.yml when preparing a release.
const DEFAULT_MIN_MAC_VERSION = '1.17.0';
const MESSAGE = 'Update Greenroom to keep using it.';
// Greenroom Lab is its own app, numbered from 0.1: on the routes it calls, a request that says `X-Greenroom-Lab: <version>` is not held to
// Greenroom's minimum. The header does nothing else: who may do what is decided as for any other request.
const LAB_PATHS = /^\/api\/(?:lab|account|workdrive)\//;

function parts(version) {
  if (typeof version !== 'string' || !/^\d+(?:\.\d+){0,2}$/.test(version)) return null;
  const p = version.split('.').map(Number);
  return p.every(Number.isSafeInteger) ? [...p, 0, 0].slice(0, 3) : null;
}
function atLeast(version, minimum) {
  const a = parts(version), b = parts(minimum);
  if (!a || !b) return false;
  for (let i = 0; i < 3; i++) if (a[i] !== b[i]) return a[i] > b[i];
  return true;
}
function makeMacVersionGate({ minimum = process.env.MIN_MAC_VERSION || DEFAULT_MIN_MAC_VERSION, opsToken = process.env.OPS_TOKEN } = {}) {
  if (!parts(minimum)) throw new Error('Invalid MIN_MAC_VERSION');
  const counts = Object.create(null);
  function check(headers, path = '') {
    if (headers['x-greenroom-lab'] && LAB_PATHS.test(path)) return null;
    const version = headers['x-greenroom-version'];
    const mac = version !== undefined || !!headers['x-host-key'] || /^Bearer\s+\S+$/i.test(headers.authorization || '');
    if (!mac) return null;
    const label = parts(version) ? version : '(missing or invalid)';
    counts[label] = (counts[label] || 0) + 1;
    return atLeast(version, minimum) ? null : { error: 'update_required', minVersion: minimum, message: MESSAGE };
  }
  function admin(method, headers) {
    if (!opsToken) return { status: 404, body: { error: 'not found' } };
    if (method !== 'GET') return { status: 405, body: { error: 'method not allowed' } };
    if (headers.authorization !== 'Bearer ' + opsToken) return { status: 403, body: { error: 'forbidden' } };
    return { status: 200, body: { minVersion: minimum, versions: { ...counts } } };
  }
  return { check, admin };
}
module.exports = { DEFAULT_MIN_MAC_VERSION, atLeast, makeMacVersionGate };
