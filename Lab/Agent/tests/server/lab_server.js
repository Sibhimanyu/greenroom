'use strict';
// The real server/lab app for tests/care.rs: its test world (in-memory Data Store, made-up people of example.com, no
// mail, no network) listening on 127.0.0.1. Prints "PORT <n>" and stops when its input closes.
const http = require('node:http');
const path = require('node:path');
const { world, linkFor, ENV } = require(path.join(__dirname, '../../../../server/lab/test/helpers-labs'));

(async () => {
  let app = null, w = null;
  // A lab is made from a create link only (LA11): GET /test/link is one for Ada, as whoever runs the server would send it.
  const server = http.createServer((req, res) => (req.url === '/test/link' ? res.end(JSON.stringify({ link: linkFor(w, 'ada') })) : app(req, res)));
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const port = server.address().port;
  // What the laptops' signatures are for: the address they are sent to.
  w = await world({ env: { ...ENV, LAB_ORIGIN: 'http://127.0.0.1:' + port } });
  Object.defineProperty(w.clock, 'now', { get: () => Date.now() });   // the agent signs with the real time
  w.published.version = process.env.LAB_NEWEST;
  app = w.made.handler;
  process.stdin.resume();
  process.stdin.on('end', () => process.exit(0));
  console.log('PORT ' + port);
})();
