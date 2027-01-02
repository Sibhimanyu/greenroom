'use strict';
// The oldest Lab Mac app the server still works with (docs/specs/lab-web.md LW13). Set MIN_LAB_APP_VERSION only when older apps really stop
// working, and only after the newer one is released. Unset, nothing is refused. The app says its version in `x-greenroom-lab`.
const parts = (v) => (typeof v === 'string' && /^\d+(\.\d+){0,2}$/.test(v) ? [...v.split('.').map(Number), 0, 0].slice(0, 3) : null);

// null when the request may go on; else the 426 body.
function refusal(headers, minimum) {
  const min = parts(minimum), got = headers['x-greenroom-lab'];
  if (!min || got === undefined) return null;
  const v = parts(got);
  const differs = v ? [0, 1, 2].find((i) => v[i] !== min[i]) : 0;
  if (v && (differs === undefined || v[differs] > min[differs])) return null;
  return { error: 'lab_update_required', minVersion: minimum, message: 'Update Greenroom Lab to go on.' };
}
// The routes of the Mac app's own sessions (`/api/labs/live/mac`) are gone: only a build from before it shared the website's sessions still
// calls them. It is told to update whatever it says its version is, and whether or not a minimum is set.
const REMOVED = /^\/api\/labs\/live\/mac(\/|$)/;
const removed = (path, minimum) => (REMOVED.test(path) ? { error: 'lab_update_required', minVersion: minimum || '', message: 'Update Greenroom Lab to go on.' } : null);
module.exports = { refusal, removed };
