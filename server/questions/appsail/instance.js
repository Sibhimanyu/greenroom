'use strict';
// This process's identity among AppSail instances (resilient-cloud-design.md section 2) and whether it is draining.
// instanceId: random per process, at most 20 characters, no '.' or ':' (it is used inside cache keys and stream names).
const crypto = require('node:crypto');

const instanceId = crypto.randomBytes(6).toString('hex');   // 12 characters
let draining = false;

module.exports = {
  instanceId,
  isDraining: () => draining,
  setDraining: (v = true) => { draining = !!v; },
  get draining() { return draining; },
  set draining(v) { draining = !!v; },
};
