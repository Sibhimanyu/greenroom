'use strict';
// Greenroom Lab's AppSail app: the real backends, then listen. Everything is wired in lab-app.js, which tests load with fakes.
const http = require('node:http');
const { storeFor } = require('./store');
const { makeTables } = require('./tables');
const { makeLabApp } = require('./lab-app');

const PORT = process.env.X_ZOHO_CATALYST_LISTEN_PORT || 9000;
// For the one ordered read (the history of a lab), which the store has no question for.
const tablesFor = (req) => {
  const app = require('zcatalyst-sdk-node').initialize(req, { scope: 'admin' });
  return makeTables({ zcql: app.zcql(), ds: app.datastore() });
};
const server = http.createServer(makeLabApp({ storeFor, tablesFor }).handler);
process.on('SIGTERM', () => { server.close(); setTimeout(() => process.exit(0), 5000).unref(); });   // no new requests; open videos get 5 s
server.listen(PORT, () => console.log(`lab listening on ${PORT}`));
