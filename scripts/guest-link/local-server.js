'use strict';
// The room page and its introduction desk on 127.0.0.1, with an in-memory table: for scripts/guest-link-page-check.sh
// and for trying the page without deploying. Usage: node scripts/guest-link/local-server.js [port]
const http = require('node:http');
const path = require('node:path');
const root = path.join(__dirname, '../..');
const { makeApp } = require(path.join(root, 'server/questions/appsail/server-app'));
const { serveStatic } = require(path.join(root, 'server/questions/appsail/static'));
const site = path.join(root, 'server/short-link/site');
const rooms = {};
const store = {
  async createGuestRoom(r) { rooms[r.room_id] = { ...r }; },
  async getGuestRoom(id) { return rooms[id] || null; },
  async touchGuestRoom(id, now) { rooms[id].used_ms = now; },
  async retireGuestRoom(id) { rooms[id].retired = true; },
};
// The real app with all its checks (the Mac's version, the switch, sizes), so nothing it would refuse passes here.
// Only the table and the Mac's sign-in are stood in for.
const app = makeApp({ storeFor: () => store, env: { GUEST_ROOMS: '1' }, libFor: () => ({ select: async () => [] }),
  auth: { userFor: async () => ({ userId: 'local', deviceId: 'mac' }), handle: async () => null } });

http.createServer((req, res) => {
  const url = new URL(req.url, 'http://127.0.0.1');
  if (url.pathname.startsWith('/api/')) return app.handler(req, res);
  serveStatic(req, res, url, site);   // the site as it is, not the copy a deploy makes
}).listen(process.argv[2] === undefined ? 8787 : Number(process.argv[2]), '127.0.0.1', function () { console.log('PORT ' + this.address().port); });
