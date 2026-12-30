'use strict';
// The web app shows light only for now. The dark styles stay in the pages; this makes them match nothing as a page is sent,
// so they come back with one setting: WEB_DARK=1. It goes with ROOMS_FRONT, so the old site is sent exactly as before.
const isOn = (env = process.env) => env.ROOMS_FRONT === '1' && env.WEB_DARK !== '1';
const FILES = /\.(html|css|js)$/;
const text = (s) => s
  .replace(/\(\s*prefers-color-scheme\s*:\s*dark\s*\)/g, 'not all')
  .replace(/\(\s*prefers-color-scheme\s*:\s*light\s*\)/g, 'all')
  .replace(/(color-scheme"\s+content=")light dark(")/g, '$1light$2')
  .replace(/(color-scheme\s*:\s*)light dark\b/g, '$1light')
  .replace(/(colorScheme\s*=\s*")light dark(")/g, '$1light$2');
module.exports = { isOn, text, handles: (file) => FILES.test(file) };
